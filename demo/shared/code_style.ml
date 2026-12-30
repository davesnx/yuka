let ok_exn = function Ok value -> value | Error error -> failwith (Ochre.Error.to_string error)

let theme_json = function
  | Theme.Code.Dark_plus -> Tm_theme_dark_plus.json
  | One_dark -> Tm_theme_one_dark_pro.json
  | Nord -> Tm_theme_nord.json
  | Tokyo_night -> Tm_theme_tokyo_night.json
  | Gruvbox -> Tm_theme_gruvbox_dark_medium.json
  | Light_plus -> Tm_theme_light_plus.json

let themes = List.map (fun code -> (Theme.Code.slug code, fst (ok_exn (Ochre.Theme.load (theme_json code))))) Theme.Code.all
let default_label, default_theme = List.hd themes

let highlighter =
  ok_exn
    (Ochre.load
       [
         (Tm_grammar_ocaml.lang_id, Tm_grammar_ocaml.json);
         (Tm_grammar_ocaml_interface.lang_id, Tm_grammar_ocaml_interface.json);
         (Tm_grammar_mlx.lang_id, Tm_grammar_mlx.json);
         (Tm_grammar_javascript.lang_id, Tm_grammar_javascript.json);
         (Tm_grammar_typescript.lang_id, Tm_grammar_typescript.json);
         (Tm_grammar_tsx.lang_id, Tm_grammar_tsx.json);
         (Tm_grammar_shellscript.lang_id, Tm_grammar_shellscript.json);
         (Tm_grammar_shellsession.lang_id, Tm_grammar_shellsession.json);
         (Tm_grammar_json.lang_id, Tm_grammar_json.json);
         (Tm_grammar_less.lang_id, Tm_grammar_less.json);
         (Tm_grammar_diff.lang_id, Tm_grammar_diff.json);
       ])

let lang_of_language language =
  let name =
    match String.lowercase_ascii language with
    | "ocaml" | "ml" | "mli" -> Some "ocaml"
    | "mlx" -> Some "mlx"
    | "javascript" | "js" | "jsx" | "mjs" -> Some "javascript"
    | "typescript" | "ts" -> Some "typescript"
    | "tsx" -> Some "tsx"
    | "shellscript" | "shell" | "sh" | "bash" | "zsh" -> Some "shellscript"
    | "console" | "shellsession" | "shell-session" -> Some "shellsession"
    | "json" -> Some "json"
    | "css" | "less" -> Some "less"
    | "diff" | "patch" -> Some "diff"
    | _ -> None
  in
  Option.map (fun name -> ok_exn (Ochre.lang highlighter name)) name

let transforms lang =
  if Ochre.Lang.name lang = "diff" then [ Ochre.Transform_builtin.diff_markers ]
  else Ochre.Transform_builtin.[ notation_diff (); notation_highlight (); notation_word_highlight () ]

let declarations index (theme : Ochre.Theme.theme) ~word (style : Ochre.Style.t) =
  let color =
    if word || Ochre.Color.equal style.foreground theme.fg then []
    else [ Printf.sprintf "--c%d:%s" index (Ochre.Color.to_hex style.foreground) ]
  in
  let italic = if style.font_style.italic then [ Printf.sprintf "--i%d:italic" index ] else [] in
  let bold = if style.font_style.bold then [ Printf.sprintf "--b%d:bold" index ] else [] in
  color @ italic @ bold

let class_names hooks select =
  List.fold_left (fun attributes hooks -> match select hooks with Some hook -> hook attributes | None -> attributes) [] hooks
  |> List.concat_map (function "class", `String value -> String.split_on_char ' ' value | _ -> [])
  |> List.filter (fun name -> name <> "")

let class_attribute = function [] -> [] | names -> [ ("class", String.concat " " names) ]

let token_node hooks ~line_index ~column (token : Ochre.Token.t) =
  let names = class_names hooks (fun (hooks : Ochre.Transform.attribute_hooks) -> Option.map (fun span -> span ~line_index ~column token) hooks.span) in
  let word = List.mem "highlighted-word" names in
  let styles =
    if String.trim token.text = "" then []
    else List.concat (List.mapi (fun index ((_, theme), style) -> declarations index theme ~word style) (List.combine themes (Ochre.Token.all_styles token)))
  in
  match (styles, names) with
  | [], [] -> Markup.Text token.text
  | styles, names ->
      let style = if styles = [] then [] else [ ("style", String.concat ";" styles) ] in
      Markup.Element { tag = "span"; attributes = class_attribute names @ style; children = [ Text token.text ] }

let rec merge_spans = function
  | Markup.Element { tag = "span"; attributes; children = [ Text first ] }
    :: Markup.Element { tag = "span"; attributes = next_attributes; children = [ Text second ] }
    :: rest
    when attributes = next_attributes ->
      merge_spans (Markup.Element { tag = "span"; attributes; children = [ Text (first ^ second) ] } :: rest)
  | node :: rest -> node :: merge_spans rest
  | [] -> []

let without_newline (line : Ochre.Token.line) =
  match List.rev line with
  | last :: rest when String.ends_with ~suffix:"\n" last.text ->
      let text = String.sub last.text 0 (String.length last.text - 1) in
      (List.rev (if text = "" then rest else { last with text } :: rest), [ Markup.Text "\n" ])
  | _ -> (line, [])

let line_nodes hooks line_index (line : Ochre.Token.line) =
  let tokens line =
    List.rev
      (snd
         (List.fold_left
            (fun (column, nodes) (token : Ochre.Token.t) -> (column + String.length token.text, token_node hooks ~line_index ~column token :: nodes))
            (0, []) line))
  in
  match class_names hooks (fun (hooks : Ochre.Transform.attribute_hooks) -> Option.map (fun hook -> hook ~line_index line) hooks.line) with
  | [] -> tokens line
  | names ->
      let line, newline = without_newline line in
      Markup.Element { tag = "span"; attributes = class_attribute ("line" :: names); children = merge_spans (tokens line) } :: newline

let highlight lang source =
  let themed =
    ok_exn (Ochre.highlight_themes ~transforms:(transforms lang) ~label:default_label ~theme:default_theme ~extra_themes:(List.tl themes) ~lang source)
  in
  let pre_classes = class_names themed.hooks (fun (hooks : Ochre.Transform.attribute_hooks) -> Option.map (fun pre -> pre themed.lines) hooks.pre) in
  (pre_classes, merge_spans (List.concat (List.mapi (line_nodes themed.hooks) themed.lines)))

let cache : (string * string, Markup.node) Hashtbl.t = Hashtbl.create 64

let block ~language source =
  let key = (language, source) in
  match Hashtbl.find_opt cache key with
  | Some node -> node
  | None ->
      let pre_classes, children = match lang_of_language language with Some lang -> highlight lang source | None -> ([], [ Markup.Text source ]) in
      let attributes =
        class_attribute ("code-block" :: pre_classes) @ (("tabindex", "0") :: (if language = "" then [] else [ ("data-language", language) ]))
      in
      let node = Markup.Element { tag = "pre"; attributes; children = [ Element { tag = "code"; attributes = []; children } ] } in
      Hashtbl.replace cache key node;
      node

let index_of code = Option.value (List.find_index (fun candidate -> candidate = code) Theme.Code.all) ~default:0
let token_style index = Printf.sprintf "color:var(--c%d);font-style:var(--i%d);font-weight:var(--b%d)" index index index

let keyword theme =
  match List.concat (Ochre.highlight ~theme ~lang:(Option.get (lang_of_language "ocaml")) "let").lines with
  | token :: _ -> (Ochre.Token.style token).foreground
  | [] -> theme.fg

let style_sheet =
  let auto theme =
    Printf.sprintf "[data-theme=%s]:not([data-code-theme]) .code-block span{%s}" (Theme.slug theme)
      (token_style (index_of (Theme.Code.auto theme)))
  in
  let explicit index (slug, (theme : Ochre.Theme.theme)) =
    let hex = Ochre.Color.to_hex in
    Printf.sprintf "[data-code-theme=%s] .code-block{background:%s;color:%s}[data-code-theme=%s] .code-block span{%s}[data-code=%s]{--swatch-bg:%s;--swatch-key:%s}"
      slug (hex theme.bg) (hex theme.fg) slug (token_style index) slug (hex theme.bg) (hex (keyword theme))
  in
  Printf.sprintf ".code-block{background:var(--bg-sidebar);color:var(--text)}.code-block span{%s}%s%s"
    (token_style (index_of (Theme.Code.auto Theme.Dark)))
    (String.concat "" (List.map auto Theme.all))
    (String.concat "" (List.mapi explicit themes))

let head = "<style>" ^ style_sheet ^ "</style>"
