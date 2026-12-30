open Ppxlib
open Ast_builder.Default

exception Fail of Location.t * string

let fail loc fmt = Printf.ksprintf (fun s -> raise (Fail (loc, s))) fmt
let sprintf = Printf.sprintf

type ty = Int | String | Bool | Custom of { ty : string; param : string }
type seg = Static of string | Param of string * ty | Rest of string
type search_kind = Optional | Default of expression | Many
type field = { fname : string; fty : ty; fkind : search_kind }

type meth = Get | Post | Put | Patch | Delete

type endpoint =
  | Page of { page : expression; overlay : expression option }
  | Handler of { meth : meth; handler : expression; cross_origin : bool }

type kind =
  | Named of { name : string; search : field list; endpoint : endpoint }
  | Redirect of { permanent : bool; target : string }

type level = {
  scope : seg list;
  layout : (int * expression) option;
  loader : expression option;
  guard : expression option;
  not_found : expression option;
  error : expression option;
  headers : expression option;
  cache : expression option;
  prefetch : expression option;
  prerender : bool option;
  lloc : Location.t;
}

type node = { kind : kind; segs : seg list; path : string; loc : Location.t; levels : level list }
type layer = { index : int; wrap : expression; level : level; loaders : string list }

type ctx = {
  prefix : seg list;
  text : string;
  search : field list;
  labels : string list;
  levels : level list;
}

let rules = [ "headers"; "cache"; "prerender" ]
let reserved = [ "href"; "fragment"; "req"; "children" ]
let generated_values = [ "href"; "find"; "current"; "pending"; "replace"; "push" ]

let encode text =
  let b = Buffer.create (String.length text) in
  String.iter
    (function
      | ('A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '.' | '_' | '~') as c ->
          Buffer.add_char b c
      | c -> Buffer.add_string b (sprintf "%%%02X" (Char.code c)))
    text;
  Buffer.contents b

let is_ident_char = function
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '\'' -> true
  | _ -> false

let is_keyword s = Keyword.is_keyword s || s = "effect"

let is_label s =
  s <> "" && s <> "_"
  && (match s.[0] with 'a' .. 'z' | '_' -> true | _ -> false)
  && String.for_all is_ident_char s
  && not (is_keyword s)

let is_module_path s =
  List.for_all
    (fun c ->
      c <> ""
      && (match c.[0] with 'A' .. 'Z' -> true | _ -> false)
      && String.for_all is_ident_char c)
    (String.split_on_char '.' s)

let custom loc ~what ~fix ~types ty =
  match List.rev (String.split_on_char '.' ty) with
  | last :: (_ :: _ as m) when is_module_path (String.concat "." (List.rev m)) && is_label last ->
      let value = if last = "t" then "param" else last ^ "_param" in
      Custom { ty; param = String.concat "." (List.rev (value :: m)) }
  | _ when is_module_path ty ->
      fail loc "%s names the module %s; write its type: %s" what ty (fix (ty ^ ".t"))
  | _ ->
      fail loc "%s has type %S; the types are %s and a type with its module path, such as \
         Model.issue_id"
        what ty types

let line (loc : Location.t) = loc.loc_start.pos_lnum
let has_rest = List.exists (function Rest _ -> true | _ -> false)

let seg_labels =
  List.filter_map (function Static _ -> None | Param (n, _) | Rest n -> Some n)

let segment loc path part =
  if part = "" then fail loc "path %S has an empty segment or a trailing slash" path
  else if part = "." || part = ".." then fail loc "path %S has a %S segment" path part
  else if part.[0] = ':' then
    match String.index_opt part '<' with
    | Some i when part.[String.length part - 1] = '>' -> (
        let name = String.sub part 1 (i - 1) in
        let ty = String.sub part (i + 1) (String.length part - i - 2) in
        if not (is_label name) then
          fail loc "param %S in path %S is not a lowercase OCaml label" name path;
        match ty with
        | "int" -> Param (name, Int)
        | "string" -> Param (name, String)
        | "string..." -> Rest name
        | _ ->
            Param
              ( name,
                custom loc
                  ~what:(sprintf "param :%s in path %S" name path)
                  ~fix:(sprintf ":%s<%s>" name) ~types:"int, string, string..." ty ))
    | _ -> fail loc "param %S in path %S must be written :name<type>" part path
  else if String.exists (fun c -> c = '%' || c = '?' || c = '#') part then
    fail loc "segment %S in path %S holds %% ? or #; write segments decoded" part
      path
  else Static part

let parse_path loc path =
  if path = "/" then []
  else if path = "" || path.[0] <> '/' then fail loc "path %S must start with /" path
  else
    let parts = String.split_on_char '/' (String.sub path 1 (String.length path - 1)) in
    let segs = List.map (segment loc path) parts in
    let n = List.length segs in
    List.iteri
      (fun i s ->
        match s with
        | Rest name when i < n - 1 ->
            fail loc "catch-all :%s in path %S must be the last segment" name path
        | _ -> ())
      segs;
    segs

let join parent child =
  if child = "/" then parent else if parent = "/" then child else parent ^ child

let rec list_items e =
  match e.pexp_desc with
  | Pexp_construct ({ txt = Lident "[]"; _ }, None) -> []
  | Pexp_construct ({ txt = Lident "::"; _ }, Some { pexp_desc = Pexp_tuple [ hd; tl ]; _ })
    ->
      hd :: list_items tl
  | _ ->
      fail e.pexp_loc
        "the child nodes must be a list such as [ Router.route A ~path:\"/a\" ~page:Pages.a ]"

let arg l = (if l = "overlay" then "?" else "~") ^ l

let element e =
  match e.pexp_desc with
  | Pexp_apply ({ pexp_desc = Pexp_ident { txt = Ldot (Lident "Router", tag); _ }; _ }, args) ->
      let props =
        List.filter_map
          (fun (label, v) ->
            match label with
            | Nolabel -> None
            | Labelled "overlay" -> fail v.pexp_loc "the overlay page is an optional argument: write ?overlay:%s" (Pprintast.string_of_expression v)
            | Labelled l | Optional ("overlay" as l) -> Some (l, v)
            | Optional l -> fail v.pexp_loc "?%s: optional arguments are not supported" l)
          args
      in
      let rec no_dups = function
        | [] -> ()
        | (l, _) :: rest ->
            (match List.assoc_opt l rest with
            | Some v -> fail v.pexp_loc "argument %s is given twice" (arg l)
            | None -> ());
            no_dups rest
      in
      no_dups props;
      let unlabelled = List.filter_map (fun (l, v) -> if l = Nolabel then Some v else None) args in
      (tag, unlabelled, props, e.pexp_loc)
  | _ ->
      fail e.pexp_loc
        "expected a route node such as Router.route Home ~path:\"/\" ~page:Pages.home"

let unlabelled tag loc what = function
  | [ v ] -> v
  | _ -> fail loc "Router.%s takes %s as its one unlabelled argument" tag what

let attachments = [ "page"; "overlay"; "layout"; "handler"; "guard"; "not_found"; "error" ]

let check_props tag loc props ~required ~optional =
  List.iter
    (fun (l, v) ->
      if not (List.mem l required || List.mem l optional) then
        fail v.pexp_loc "Router.%s has no argument %s; its labelled arguments are %s" tag (arg l)
          (String.concat ", " (List.map arg (required @ optional)));
      match v.pexp_desc with
      | Pexp_ident { txt = Lident name; _ } when String.starts_with ~prefix:"yuka_" name ->
          fail v.pexp_loc "%s:%s: names that start with yuka_ are for the generated code" (arg l) name
      | Pexp_ident _ -> ()
      | _ when List.mem l attachments ->
          fail v.pexp_loc "%s must be a value path such as Pages.home" (arg l)
      | _ -> ())
    props;
  List.iter
    (fun r ->
      if not (List.mem_assoc r props) then fail loc "Router.%s needs the argument ~%s" tag r)
    required

let string_lit name v =
  match v.pexp_desc with
  | Pexp_constant (Pconst_string (s, _, _)) -> s
  | _ -> fail v.pexp_loc "%s must be a string literal" name

let parse_ty fname kind e =
  match e.pexp_desc with
  | Pexp_ident { txt = Lident "int"; _ } -> Int
  | Pexp_ident { txt = Lident "string"; _ } -> String
  | Pexp_ident { txt = Lident "bool"; _ } -> Bool
  | _ ->
      let ty =
        match e.pexp_desc with
        | Pexp_ident { txt; _ } | Pexp_construct ({ txt; _ }, None) ->
            String.concat "." (Longident.flatten_exn txt)
        | _ -> Pprintast.string_of_expression e
      in
      custom e.pexp_loc
        ~what:(sprintf "search field %s" fname)
        ~fix:(sprintf "%s %s" kind) ~types:"int, string, bool" ty

let check_default ~items d =
  (object
     inherit Ast_traverse.iter as super

     method! expression e =
       (match e.pexp_desc with
       | Pexp_ident { txt = Lident n; loc } when List.mem n items ->
           fail loc
             "%s is defined before the tree; the shared module holds this default and does not \
              see the items before the tree, so write the value with its module path"
             n
       | _ -> ());
       super#expression e
  end)
    #expression d

let parse_search ~items v =
  match v.pexp_desc with
  | Pexp_record (fields, None) ->
      List.map
        (fun ({ txt; loc }, e) ->
          let fname =
            match txt with
            | Lident n when is_label n -> n
            | _ -> fail loc "a search field is a lowercase OCaml label"
          in
          let bad () =
            fail e.pexp_loc "search field %s must be optional T, default T value or many T"
              fname
          in
          match e.pexp_desc with
          | Pexp_apply ({ pexp_desc = Pexp_ident { txt = Lident kind; _ }; _ }, args)
            when List.for_all (fun (l, _) -> l = Nolabel) args -> (
              match (kind, List.map snd args) with
              | "optional", [ t ] -> { fname; fty = parse_ty fname kind t; fkind = Optional }
              | "many", [ t ] -> { fname; fty = parse_ty fname kind t; fkind = Many }
              | "default", [ t; d ] ->
                  check_default ~items d;
                  { fname; fty = parse_ty fname kind t; fkind = Default d }
              | _ -> bad ())
          | _ -> bad ())
        fields
  | _ -> fail v.pexp_loc "~search must be a record such as { tag = optional string }"

let loader_label v =
  match v.pexp_desc with
  | Pexp_ident { txt; _ } -> Longident.last_exn txt
  | _ ->
      fail v.pexp_loc
        "~loader must be a value path such as Loaders.issue; its last name labels \
         the result"

let add_labels loc labels names =
  List.fold_left
    (fun labels l ->
      if List.mem l reserved then fail loc "label %s is reserved by the generated code" l;
      if List.mem l labels then
        fail loc
          "label %s is used twice in this branch (params, search fields and loader \
           results share one set of labels)"
          l;
      l :: labels)
    labels names

let parse_name names v =
  match v.pexp_desc with
  | Pexp_construct ({ txt = Lident (("Some" | "None" | "true" | "false" | "()" | "[]" | "::") as n); _ }, None) ->
      fail v.pexp_loc "name %s is a predefined constructor that the generated code uses; choose another name" n
  | Pexp_construct ({ txt = Lident n; _ }, None) ->
      (match Hashtbl.find_opt names n with
      | Some first -> fail v.pexp_loc "name %s is used twice (first at line %d)" n (line first)
      | None -> Hashtbl.add names n v.pexp_loc);
      let helper = String.uncapitalize_ascii n in
      if is_keyword helper then
        fail v.pexp_loc "name %s makes the helper Routes.%s, which is an OCaml keyword; choose another name" n helper;
      if List.mem helper generated_values then
        fail v.pexp_loc "name %s makes the helper Routes.%s, which the generated code already defines; choose another name" n helper;
      n
  | _ -> fail v.pexp_loc "the route name must be a constructor such as Issue"

let parse_redirect segs v =
  let permanent, tv =
    match v.pexp_desc with
    | Pexp_construct ({ txt = Lident "Permanent"; _ }, Some t) -> (true, t)
    | Pexp_construct ({ txt = Lident "Temporary"; _ }, Some t) -> (false, t)
    | _ -> fail v.pexp_loc "~to_ must be (Permanent \"/path\") or (Temporary \"/path\")"
  in
  let target = string_lit "a redirect target" tv in
  List.iter
    (fun p ->
      if String.length p > 1 && p.[0] = ':' then
        let name = String.sub p 1 (String.length p - 1) in
        if not (List.mem name (seg_labels segs)) then
          fail tv.pexp_loc "redirect target %S names :%s, which is not a param of the path"
            target name)
    (String.split_on_char '/' target);
  Redirect { permanent; target }

let bool_prop l props =
  Option.map
    (fun v ->
      match v.pexp_desc with
      | Pexp_construct ({ txt = Lident "true"; _ }, None) -> true
      | Pexp_construct ({ txt = Lident "false"; _ }, None) -> false
      | _ -> fail v.pexp_loc "~%s must be true or false" l)
    (List.assoc_opt l props)

let check_prefetch v =
  match v.pexp_desc with
  | Pexp_variant (("Off" | "Hover" | "Trajectory" | "Visible" | "Idle"), None) -> ()
  | _ -> fail v.pexp_loc "~prefetch must be `Off, `Hover, `Trajectory, `Visible or `Idle"

let last field levels =
  List.fold_left (fun acc level -> match field level with Some _ as v -> v | None -> acc) None levels

let check_idle name levels =
  match last (fun l -> l.prefetch) levels with
  | Some { pexp_desc = Pexp_variant ("Idle", None); pexp_loc; _ } -> (
      let need what = fail pexp_loc "~prefetch:`Idle needs a ~cache with a max-age; %s" what in
      match last (fun l -> l.cache) levels with
      | None -> need (sprintf "route %s has no ~cache" name)
      | Some { pexp_desc = Pexp_ident { txt = Lident (("no_store" | "no_cache") as c); _ }; pexp_loc; _ } ->
          need (sprintf "the ~cache of route %s is %s (line %d)" name c (line pexp_loc))
      | Some _ -> ())
  | _ -> ()

let layers levels =
  let add (loaders, layers) level =
    let loaders = loaders @ Option.to_list (Option.map loader_label level.loader) in
    let layer = Option.map (fun (index, wrap) -> { index; wrap; level; loaders }) level.layout in
    (loaders, layers @ Option.to_list layer)
  in
  snd (List.fold_left add ([], []) levels)

let check_fallback levels here =
  let check layer prop v =
    fail v.pexp_loc
      "%s here renders inside the layout at line %d, which takes a loader result; declare %s on a node above the loader"
      prop (line layer.level.lloc) prop
  in
  Option.iter
    (fun layer ->
      Option.iter (check layer "not_found") here.not_found;
      Option.iter (check layer "error") here.error)
    (List.find_opt (fun l -> l.loaders <> []) (layers levels))

let read ~server ~items names e =
  let nodes = ref [] in
  let layouts = ref 0 in
  let level props scope lloc =
    let prop l = List.assoc_opt l props in
    let numbered v =
      let i = !layouts in
      incr layouts;
      (i, v)
    in
    Option.iter check_prefetch (prop "prefetch");
    {
      scope;
      layout = Option.map numbered (prop "layout");
      loader = prop "loader";
      guard = prop "guard";
      not_found = prop "not_found";
      error = prop "error";
      headers = prop "headers";
      cache = prop "cache";
      prefetch = prop "prefetch";
      prerender = bool_prop "prerender" props;
      lloc;
    }
  in
  let add n = nodes := n :: !nodes in
  let rec walk ctx e =
    let tag, args, props, loc = element e in
    let prop l = List.assoc_opt l props in
    let name () =
      parse_name names (unlabelled tag loc "the route name (such as Issue)" args)
    in
    let own_path () =
      let v = List.assoc "path" props in
      let text = string_lit "path" v in
      (text, v.pexp_loc, parse_path v.pexp_loc text)
    in
    let with_loader labels =
      match prop "loader" with
      | Some v -> add_labels v.pexp_loc labels [ loader_label v ]
      | None -> labels
    in
    let with_search labels =
      match prop "search" with
      | Some v ->
          let fields = parse_search ~items v in
          (fields, add_labels v.pexp_loc labels (List.map (fun f -> f.fname) fields))
      | None -> ([], labels)
    in
    let node kind segs text levels = add { kind; segs; path = join ctx.text text; loc; levels } in
    let named ~required ~optional endpoint =
      check_props tag loc props ~required:[ "path"; required ] ~optional;
      let name = name () in
      let text, ploc, segs = own_path () in
      let search, _ = with_search (with_loader (add_labels ploc ctx.labels (seg_labels segs))) in
      let segs = ctx.prefix @ segs in
      let levels = ctx.levels @ [ level props segs loc ] in
      let endpoint = endpoint (List.assoc required props) in
      (match endpoint with Page _ -> check_idle name levels | Handler _ -> ());
      node (Named { name; search = ctx.search @ search; endpoint }) segs text levels
    in
    let handler meth optional =
      named ~required:"handler" ~optional:([ "guard"; "search" ] @ optional) (fun handler ->
          Handler { meth; handler; cross_origin = bool_prop "cross_origin" props = Some true })
    in
    let action meth = handler meth [ "cross_origin"; "headers" ] in
    match tag with
    | "group" ->
        check_props tag loc props ~required:[ "path" ]
          ~optional:([ "layout"; "loader"; "guard"; "not_found"; "error"; "search"; "prefetch" ] @ rules);
        let children = list_items (unlabelled tag loc "a list of child nodes" args) in
        let text, ploc, segs = own_path () in
        if has_rest segs then fail ploc "a Router.group path cannot hold a catch-all";
        let search, labels = with_search (with_loader (add_labels ploc ctx.labels (seg_labels segs))) in
        let prefix = ctx.prefix @ segs in
        let here = level props prefix loc in
        let levels = ctx.levels @ [ here ] in
        if server then check_fallback levels here;
        List.iter (walk { prefix; text = join ctx.text text; search = ctx.search @ search; labels; levels }) children
    | "redirect" ->
        (match args with
        | [] -> ()
        | v :: _ -> fail v.pexp_loc "Router.redirect takes no unlabelled argument");
        check_props tag loc props ~required:[ "path"; "to_" ] ~optional:[];
        let text, ploc, segs = own_path () in
        ignore (add_labels ploc ctx.labels (seg_labels segs));
        let segs = ctx.prefix @ segs in
        node (parse_redirect segs (List.assoc "to_" props)) segs text ctx.levels
    | "route" ->
        named ~required:"page"
          ~optional:([ "overlay"; "loader"; "guard"; "search"; "prefetch" ] @ rules)
          (fun page -> Page { page; overlay = prop "overlay" })
    | "get" -> handler Get rules
    | "post" -> action Post
    | "put" -> action Put
    | "patch" -> action Patch
    | "delete" -> action Delete
    | "endpoint" ->
        fail loc "Router.endpoint was removed: use Router.get, Router.post, Router.put, Router.patch or Router.delete"
    | "action" -> fail loc "Router.action was removed: use Router.post, Router.put, Router.patch or Router.delete"
    | "make" -> fail loc "Router.make can only be the root"
    | _ ->
        fail loc
          "unknown node Router.%s; the nodes are Router.make, Router.group, Router.route, \
           Router.get, Router.post, Router.put, Router.patch, Router.delete and Router.redirect \
           (names of the route file syntax, not OCaml values)"
          tag
  in
  let tag, args, props, loc = element e in
  if tag <> "make" then fail loc "the root must be Router.make";
  check_props tag loc props ~required:[]
    ~optional:([ "layout"; "not_found"; "error"; "guard"; "prefetch" ] @ rules);
  let children = list_items (unlabelled tag loc "a list of child nodes" args) in
  let root = level props [] loc in
  if server then check_fallback [ root ] root;
  List.iter (walk { prefix = []; text = "/"; search = []; labels = []; levels = [ root ] }) children;
  (List.rev !nodes, root)

let meth = function Page _ -> Get | Handler { meth; _ } -> meth

let meth_name = function Get -> "GET" | Post -> "POST" | Put -> "PUT" | Patch -> "PATCH" | Delete -> "DELETE"

type shape = S of string | P | R

let shape = List.map (function Static s -> S s | Param _ -> P | Rest _ -> R)
let rank = function S _ -> 0 | P -> 1 | R -> 2

let rec specificity a b =
  match (a, b) with
  | [], [] -> 0
  | [], _ -> -1
  | _, [] -> 1
  | x :: a, y :: b ->
      let c = compare (rank x) (rank y) in
      if c <> 0 then c else specificity a b

let groups nodes =
  let groups =
    List.fold_left
      (fun groups n ->
        let k = shape n.segs in
        match List.assoc_opt k groups with
        | Some g ->
            List.iter
              (fun m ->
                let clash =
                  match (m.kind, n.kind) with
                  | Redirect _, _ | _, Redirect _ -> Some "every method (a redirect)"
                  | Named a, Named b ->
                      let m = meth a.endpoint in
                      if m = meth b.endpoint then Some ("`" ^ meth_name m) else None
                in
                match clash with
                | Some what ->
                    fail n.loc "path %S has the same shape as %S (line %d); both answer %s"
                      n.path m.path (line m.loc) what
                | None -> ())
              !g;
            g := !g @ [ n ];
            groups
        | None -> groups @ [ (k, ref [ n ]) ])
      [] nodes
  in
  List.stable_sort (fun (a, _) (b, _) -> specificity a b) groups
  |> List.map (fun (_, g) -> !g)

let loc = Location.none
let path s = { loc; txt = Longident.parse s }
let var = evar ~loc
let construct name = pexp_construct ~loc (path name)
let meth_expr m = pexp_variant ~loc (meth_name m) None

let type_of = function
  | Int -> [%type: int]
  | String -> [%type: string]
  | Bool -> [%type: bool]
  | Custom { ty; _ } -> ptyp_constr ~loc (path ty) []

let fields segs search =
  List.filter_map
    (function
      | Static _ -> None
      | Param (n, ty) -> Some (n, type_of ty)
      | Rest n -> Some (n, [%type: string list]))
    segs
  @ List.map
      (fun f ->
        let ty = type_of f.fty in
        ( f.fname,
          match f.fkind with
          | Optional -> [%type: [%t ty] option]
          | Default _ -> ty
          | Many -> [%type: [%t ty] list] ))
      search

let value name = function
  | [] -> construct name None
  | fields -> construct name (Some (pexp_record ~loc (List.map (fun (f, e) -> (path f, e)) fields) None))

let pattern name ~var fields =
  ppat_construct ~loc (path name)
    (match fields with
    | [] -> None
    | _ -> Some (ppat_record ~loc (List.map (fun (f, _) -> (path f, pvar ~loc (var f))) fields) Closed))

let named nodes =
  List.filter_map
    (fun n ->
      match n.kind with
      | Named { name; search; _ } -> Some (name, n.segs, search)
      | Redirect _ -> None)
    nodes

let type_t nodes =
  let constructor (name, segs, search) =
    let args =
      match fields segs search with
      | [] -> Pcstr_tuple []
      | fields ->
          Pcstr_record
            (List.map
               (fun (f, type_) -> label_declaration ~loc ~name:{ loc; txt = f } ~mutable_:Immutable ~type_)
               fields)
    in
    constructor_declaration ~loc ~name:{ loc; txt = name } ~args ~res:None
  in
  pstr_type ~loc Recursive
    [
      type_declaration ~loc ~name:{ loc; txt = "t" } ~params:[] ~cstrs:[] ~private_:Public ~manifest:None
        ~kind:(Ptype_variant (List.map constructor (named nodes)));
    ]

let rec concat = function
  | [] -> [%expr ""]
  | [ e ] -> e
  | { pexp_desc = Pexp_constant (Pconst_string (a, _, _)); _ }
    :: { pexp_desc = Pexp_constant (Pconst_string (b, _, _)); _ }
    :: rest ->
      concat (estring ~loc (a ^ b) :: rest)
  | e :: rest -> [%expr Stdlib.( ^ ) [%e e] [%e concat rest]]

let param_encode param v = [%expr Yuka.Router.Param.encode [%e var param] [%e v]]
let param_decode param v = [%expr Yuka.Router.Param.decode [%e var param] [%e v]]

let to_url ty v =
  match ty with
  | Int -> [%expr Stdlib.string_of_int [%e v]]
  | Bool -> [%expr Stdlib.string_of_bool [%e v]]
  | String -> [%expr Yuka.Router.encode [%e v]]
  | Custom { param; _ } -> [%expr Yuka.Router.encode [%e param_encode param v]]

let to_segment ty v =
  match ty with
  | Int | Bool -> to_url ty v
  | String -> [%expr Yuka.Router.segment [%e v]]
  | Custom { param; _ } -> [%expr Yuka.Router.segment [%e param_encode param v]]

let path_expr = function
  | [] -> [%expr "/"]
  | segs ->
      concat
        (List.concat_map
           (function
             | Static s -> [ estring ~loc ("/" ^ encode s) ]
             | Param (n, ty) -> [ [%expr "/"]; to_segment ty (var n) ]
             | Rest n -> [ [%expr Yuka.Router.segments [%e var n]] ])
           segs)

let search_pairs f =
  let v = var f.fname in
  let pair v = [%expr [%e estring ~loc (encode f.fname)], [%e to_url f.fty v]] in
  match f.fkind with
  | Optional -> [%expr match [%e v] with Some v -> [ [%e pair [%expr v]] ] | None -> []]
  | Default d ->
      let text e = match f.fty with Custom { param; _ } -> param_encode param e | Int | String | Bool -> e in
      [%expr if Stdlib.( = ) [%e text v] [%e text d] then [] else [ [%e pair v] ]]
  | Many -> [%expr Stdlib.List.map (fun v -> [%e pair [%expr v]]) [%e v]]

let href nodes =
  let arm (name, segs, search) =
    let path = path_expr segs in
    let rhs =
      match List.map search_pairs search with
      | [] -> path
      | [ pairs ] -> [%expr Yuka.Router.with_query [%e path] [%e pairs]]
      | pairs -> [%expr Yuka.Router.with_query [%e path] (Stdlib.List.concat [%e elist ~loc pairs])]
    in
    case ~lhs:(pattern name ~var:Fun.id (fields segs search)) ~guard:None ~rhs
  in
  [%stri
    let href =
      let path = [%e pexp_function_cases ~loc (List.map arm (named nodes))] in
      fun route -> Yuka.Router.url (path route)]

let helper (name, segs, search) =
  let optional f =
    ((Optional f.fname : arg_label), (match f.fkind with Optional -> None | Default d -> Some d | Many -> Some [%expr []]), f.fname)
  in
  let route = value name (List.map (fun (f, _) -> (f, var f)) (fields segs search)) in
  let body = [%expr fun () -> Yuka.Router.with_fragment (href [%e route]) fragment] in
  let expr =
    List.fold_right
      (fun (label, default, name) body -> pexp_fun ~loc label default (pvar ~loc name) body)
      (List.map (fun n -> (Labelled n, None, n)) (seg_labels segs)
      @ List.map optional search
      @ [ ((Optional "fragment" : arg_label), None, "fragment") ])
      body
  in
  [%stri let [%p pvar ~loc (String.uncapitalize_ascii name)] = [%e expr]]

let decode_search f =
  let values = [%expr Yuka.Router.search query [%e estring ~loc f.fname]] in
  let decoded =
    match f.fty with
    | String -> None
    | Int -> Some [%expr Yuka.Router.int_param v]
    | Bool -> Some [%expr match v with "true" -> Some true | "false" -> Some false | _ -> None]
    | Custom { param; _ } -> Some (param_decode param [%expr v])
  in
  match (f.fkind, decoded) with
  | Optional, _ ->
      [%expr match [%e values] with v :: _ -> [%e Option.value decoded ~default:[%expr Some v]] | [] -> None]
  | Default d, None -> [%expr match [%e values] with v :: _ -> v | [] -> [%e d]]
  | Default d, Some decoded ->
      [%expr
        match [%e values] with v :: _ -> ( match [%e decoded] with Some v -> v | None -> [%e d]) | [] -> [%e d]]
  | Many, None -> values
  | Many, Some decoded -> [%expr Stdlib.List.filter_map (fun v -> [%e decoded]) [%e values]]

let part i = "p" ^ string_of_int i
let parts segs = List.mapi (fun i s -> (var (part i), pvar ~loc (part i), s)) segs

let decode_params segs found =
  List.fold_right
    (fun (v, p, seg) found ->
      let decode call = [%expr match [%e call] with None -> Yuka.Router.Missing | Some [%p p] -> [%e found]] in
      match seg with
      | Param (_, Int) -> decode [%expr Yuka.Router.int_param [%e v]]
      | Param (_, Custom { param; _ }) -> decode (param_decode param [%expr Yuka.Router.of_segment [%e v]])
      | Param (_, (String | Bool)) | Rest _ | Static _ -> found)
    (parts segs) found

let found name segs search =
  let param (v, _, seg) =
    match seg with
    | Param (n, String) -> Some (n, [%expr Yuka.Router.of_segment [%e v]])
    | Param (n, (Int | Bool | Custom _)) -> Some (n, v)
    | Rest n -> Some (n, [%expr Stdlib.List.map Yuka.Router.of_segment [%e v]])
    | Static _ -> None
  in
  let values = List.filter_map param (parts segs) @ List.map (fun f -> (f.fname, decode_search f)) search in
  [%expr Yuka.Router.Found [%e value name values]]

let redirect segs permanent target =
  let piece text =
    let param (v, _, seg) =
      match seg with
      | Param (n, ty) when text = ":" ^ n ->
          Some (match ty with Custom _ -> to_segment ty v | Int | String | Bool -> to_url ty v)
      | Rest n when text = ":" ^ n ->
          Some [%expr Stdlib.String.concat "/" (Stdlib.List.map Yuka.Router.encode [%e v])]
      | Param _ | Rest _ | Static _ -> None
    in
    Option.value (List.find_map param (parts segs)) ~default:(estring ~loc text)
  in
  let pieces = List.concat_map (fun p -> [ [%expr "/"]; piece p ]) (String.split_on_char '/' target) in
  let kind = if permanent then [%expr `Permanent] else [%expr `Temporary] in
  [%expr Yuka.Router.Redirect { location = [%e concat (List.tl pieces)]; kind = [%e kind] }]

let path_pattern segs =
  List.fold_right
    (fun (_, p, seg) rest ->
      match seg with
      | Static s -> [%pat? [%p pstring ~loc s] :: [%p rest]]
      | Param _ -> [%pat? [%p p] :: [%p rest]]
      | Rest _ -> ppat_alias ~loc [%pat? _ :: _] { loc; txt = part (List.length segs - 1) })
    (parts segs) [%pat? []]

let find nodes =
  let groups = groups nodes in
  let method_case n =
    match n.kind with
    | Redirect _ -> None
    | Named { name; search; endpoint } ->
        let m = meth endpoint in
        let lhs = if m = Get then [%pat? `GET | `HEAD] else ppat_variant ~loc (meth_name m) None in
        Some (meth_expr m, case ~lhs ~guard:None ~rhs:(decode_params n.segs (found name n.segs search)))
  in
  let arm group =
    let segs = (List.hd group).segs in
    let rhs =
      match group with
      | [ { kind = Redirect { permanent; target }; _ } ] -> decode_params segs (redirect segs permanent target)
      | _ ->
          let methods, cases = List.split (List.filter_map method_case group) in
          let wrong = [%expr Yuka.Router.Wrong_method [%e elist ~loc methods]] in
          pexp_match ~loc [%expr meth] (cases @ [ case ~lhs:[%pat? _] ~guard:None ~rhs:wrong ])
    in
    case ~lhs:(path_pattern segs) ~guard:None ~rhs
  in
  let shapes = List.map (fun group -> shape (List.hd group).segs) groups in
  let missing =
    if List.mem [] shapes && List.mem [ R ] shapes then []
    else [ case ~lhs:[%pat? _] ~guard:None ~rhs:[%expr Yuka.Router.Missing] ]
  in
  let uses_query = List.exists (fun (_, _, search) -> search <> []) (named nodes) in
  [%stri
    let find (meth : Yuka.Router.meth) (path : string list)
        ([%p pvar ~loc (if uses_query then "query" else "_query")] : (string * string) list) : t Yuka.Router.lookup =
      [%e pexp_match ~loc [%expr path] (List.map arm groups @ missing)]]

let print structure = Pprintast.string_of_structure structure ^ "\n"

let generate input nodes =
  if named nodes = [] then fail (Location.in_file input) "the route tree has no named node";
  print
    ([ type_t nodes; href nodes ]
    @ List.map helper (named nodes)
    @ [ find nodes ]
    @ [%str
        let current () = Yuka.runtime_route_current find
        let pending () = Yuka.runtime_route_pending find
        let replace route = Yuka.runtime_route_replace (href route)
        let push route = Yuka.runtime_route_push (href route)])

let arg_name label = "yuka_arg_" ^ label
let arg_var label = var (arg_name label)
let call f labels rest = pexp_apply ~loc f (List.map (fun l -> (Labelled l, arg_var l)) labels @ rest)
let unit = (Nolabel, [%expr ()])

let request_call f labels =
  pexp_apply ~loc f ((Nolabel, [%expr yuka_req]) :: List.map (fun l -> (Labelled l, arg_var l)) labels)

let layer_key layer =
  let base = estring ~loc (sprintf "L%d" layer.index) in
  let param = function
    | Param (n, Int) -> Some (to_url Int (arg_var n))
    | Param (n, ((String | Custom _) as ty)) -> Some (to_url ty (arg_var n))
    | Param (_, Bool) | Rest _ | Static _ -> None
  in
  let key =
    match List.filter_map param layer.level.scope with
    | [] -> base
    | params -> [%expr Stdlib.String.concat "/" [%e elist ~loc (base :: params)]]
  in
  match layer.loaders with
  | [] -> key
  | loaders -> [%expr Yuka.Server.Generated.data_key [%e key] [%e pexp_tuple ~loc (List.map arg_var loaders)]]

let layer_expr layer =
  let labels = seg_labels layer.level.scope @ layer.loaders in
  [%expr
    {
      Yuka.Server.Generated.key = [%e layer_key layer];
      wrap = (fun yuka_children -> [%e call layer.wrap labels [ (Labelled "children", [%expr yuka_children]); unit ]]);
    }]

let layer_name layer = sprintf "yuka_layer_%d" layer.index
let loader_free levels = List.filter (fun l -> l.loaders = []) (layers levels)
let static_key layer = not (List.exists (function Param _ -> true | Static _ | Rest _ -> false) layer.level.scope)

let layers_expr levels =
  elist ~loc (List.map (fun l -> if l.loaders = [] then var (layer_name l) else layer_expr l) (layers levels))

let prerendered levels = last (fun l -> l.prerender) levels = Some true

let seed n =
  match n.kind with
  | Named { endpoint; _ } when meth endpoint = Get && prerendered n.levels && seg_labels n.segs = [] ->
      Some (path_expr n.segs)
  | Named _ | Redirect _ -> None

let rules_expr levels =
  let labelled label = Option.map (fun v -> (Labelled label, v)) in
  let cache = Option.map (fun c -> [%expr Yuka.Server.([%e c]) [@warning "-33"]]) (last (fun l -> l.cache) levels) in
  pexp_apply ~loc [%expr Yuka.Server.Generated.rules]
    (((Labelled "headers", elist ~loc (List.filter_map (fun l -> l.headers) levels))
     :: List.filter_map Fun.id [ labelled "cache" cache; labelled "prefetch" (last (fun l -> l.prefetch) levels) ])
    @ [ (Labelled "prerender", ebool ~loc (prerendered levels)); unit ])

let fallback_levels levels =
  let declares l = Option.is_some l.not_found || Option.is_some l.error in
  let depth =
    snd (List.fold_left (fun (i, best) l -> (i + 1, if declares l then i else best)) (0, 0) levels)
  in
  List.filteri (fun i _ -> i <= depth) levels

let nearest_fallback field = last (fun l -> Option.map (fun v -> (v, seg_labels l.scope)) (field l))
let not_found levels = nearest_fallback (fun l -> l.not_found) levels
let error levels = nearest_fallback (fun l -> l.error) levels

let fallback_uses_params levels =
  List.exists (fun l -> seg_labels l.level.scope <> []) (layers (fallback_levels levels))
  || List.exists (function Some (_, labels) -> labels <> [] | None -> false) [ not_found levels; error levels ]

let fallback_expr levels =
  let not_found =
    match not_found levels with
    | None -> [%expr Yuka.Server.Generated.default_not_found]
    | Some (f, labels) when List.mem "path" labels ->
        fail f.pexp_loc "not_found takes ~path, so no param of its path can be named path"
    | Some (f, labels) -> [%expr fun yuka_path -> [%e call f labels [ (Labelled "path", [%expr yuka_path]); unit ]]]
  in
  let error =
    match error levels with
    | None -> [%expr Yuka.Server.Generated.default_error]
    | Some (f, labels) -> [%expr fun () -> [%e call f labels [ unit ]]]
  in
  [%expr
    {
      Yuka.Server.Generated.layers = [%e layers_expr (fallback_levels levels)];
      not_found = [%e not_found];
      error = [%e error];
    }]

let uses_req n =
  match n.kind with
  | Redirect _ -> false
  | Named { endpoint = Handler _; _ } -> true
  | Named { endpoint = Page _; _ } -> List.exists (fun l -> Option.is_some l.loader || Option.is_some l.guard) n.levels

let interned prefix =
  let table = ref [] in
  let name e =
    let text = Pprintast.string_of_expression e in
    let name =
      match List.find_opt (fun (t, _, _) -> t = text) !table with
      | Some (_, name, _) -> name
      | None ->
          let name = sprintf "yuka_%s_%d" prefix (List.length !table) in
          table := !table @ [ (text, name, e) ];
          name
    in
    var name
  in
  (name, fun () -> List.map (fun (_, name, e) -> (pvar ~loc name, e)) !table)

let page_expr ~rules ~guards ~fallback ~labels levels page overlay =
  let parents = List.filteri (fun i _ -> i < List.length levels - 1) levels in
  let fb = fallback_expr parents in
  let fb = if fallback_uses_params parents then fb else fallback fb in
  let loaders =
    List.filter_map
      (fun l -> Option.map (fun v -> (loader_label v, request_call v (seg_labels l.scope))) l.loader)
      levels
  in
  let view v = call v (labels @ List.map fst loaders) [ unit ] in
  let overlay = match overlay with Some v -> [%expr Some [%e view v]] | None -> [%expr None] in
  let plan =
    [%expr
      Yuka.Async.return
        (Stdlib.Ok
           {
             Yuka.Server.Generated.layers = [%e layers_expr levels];
             page = [%e view page];
             overlay = [%e overlay];
           })]
  in
  let wait (l, _) rest =
    [%expr Yuka.Server.Generated.loaded [%e arg_var l] (fun [%p pvar ~loc (arg_name l)] -> [%e rest])]
  in
  let start (l, call) rest = [%expr let [%p pvar ~loc (arg_name l)] = [%e call] in [%e rest]] in
  let load = List.fold_right start loaders (List.fold_right wait loaders plan) in
  List.fold_right
    (fun l rest -> [%expr let [%p pvar ~loc (layer_name l)] = [%e layer_expr l] in [%e rest]])
    (List.filter (fun l -> not (static_key l)) (loader_free levels))
    [%expr
      Yuka.Server.Generated.Page
        { rules = [%e rules]; guards = [%e guards]; fallback = [%e fb]; load = (fun () -> [%e load]) }]

let server_case ~shared ~rule ~fallback n =
  match n.kind with
  | Redirect _ -> None
  | Named { name; search; endpoint } ->
      let fields = fields n.segs search in
      let labels = List.map fst fields in
      let rules = rule (rules_expr n.levels) in
      let guard l = Option.map (fun g -> [%expr fun () -> [%e request_call g (seg_labels l.scope)]]) l.guard in
      let guards = elist ~loc (List.filter_map guard n.levels) in
      let rhs =
        match endpoint with
        | Page { page; overlay } -> page_expr ~rules ~guards ~fallback ~labels n.levels page overlay
        | Handler { meth; handler; cross_origin } ->
            [%expr
              Yuka.Server.Generated.Handler
                {
                  rules = [%e rules];
                  action = [%e ebool ~loc (meth <> Get)];
                  cross_origin = [%e ebool ~loc cross_origin];
                  guards = [%e guards];
                  run = (fun () -> [%e request_call handler labels]);
                }]
      in
      Some (case ~lhs:(pattern (shared ^ "." ^ name) ~var:arg_name fields) ~guard:None ~rhs)

let generate_server ~shared ~digest (nodes, root) =
  let rule, rules = interned "rules" in
  let fallback, fallbacks = interned "fallback" in
  let pages =
    List.filter_map
      (fun n ->
        match n.kind with
        | Named { endpoint = Page _; _ } -> Some n.levels
        | Named { endpoint = Handler _; _ } | Redirect _ -> None)
      nodes
  in
  let static_layers =
    List.sort_uniq
      (fun a b -> compare a.index b.index)
      (List.filter static_key (List.concat_map loader_free ([ root ] :: pages)))
  in
  let missing = fallback (fallback_expr [ root ]) in
  let cases = List.filter_map (server_case ~shared ~rule ~fallback) nodes in
  let pages =
    List.fold_left
      (fun acc levels ->
        let r = rule (rules_expr levels) in
        if List.mem r acc then acc else acc @ [ r ])
      [] pages
  in
  let req = pvar ~loc (if List.exists uses_req nodes then "yuka_req" else "_yuka_req") in
  print
    (List.map (fun (p, e) -> [%stri let [%p p] = [%e e]]) (rules ())
    @ List.map
        (fun l -> [%stri let [%p pvar ~loc (layer_name l)] : Yuka.Server.Generated.layer = [%e layer_expr l]])
        static_layers
    @ List.map (fun (p, e) -> [%stri let [%p p] : Yuka.Server.Generated.fallback = [%e e]]) (fallbacks ())
    @ [%str
        let resolve ([%p req] : Yuka.Server.request) (route : [%t ptyp_constr ~loc (path (shared ^ ".t")) []]) :
            Yuka.Server.Generated.target =
          [%e pexp_match ~loc [%expr route] cases]

        let app =
          Yuka.Server.Generated.app ~build:[%e estring ~loc digest]
            ~headers:[%e Option.value root.headers ~default:[%expr []]]
            ~prerender:[%e elist ~loc (List.filter_map seed nodes)]
            ~pages:[%e elist ~loc pages]
            ~find:[%e var (shared ^ ".find")]
            ~resolve ~missing:[%e missing]])

let router_make e =
  match e.pexp_desc with
  | Pexp_ident { txt = Ldot (Lident "Router", "make"); _ } -> true
  | _ -> false

let mentions_router_make si =
  (object
     inherit [bool] Ast_traverse.fold as super

     method! expression e found = found || router_make e || super#expression e found
  end)
    #structure_item si false

let manifest source text structure =
  let tree = "the route tree, Router.make ... or let routes = Router.make ..." in
  let e, before =
    match List.rev structure with
    | [] -> fail (Location.in_file source) "the route file is empty; it must end with %s" tree
    | { pstr_desc = Pstr_eval (e, _); _ } :: before -> (e, before)
    | {
        pstr_desc =
          Pstr_value
            ( Nonrecursive,
              [
                {
                  pvb_pat = { ppat_desc = Ppat_var { txt = "routes"; _ }; ppat_attributes = []; _ };
                  pvb_expr = e;
                  pvb_constraint = None;
                  pvb_attributes = [];
                  _;
                };
              ] );
        _;
      }
      :: before
      when match e.pexp_desc with Pexp_function _ -> false | _ -> true ->
        (e, before)
    | ({ pstr_desc = Pstr_value (_, vbs); _ } as si) :: _ -> (
        let swallowed =
          List.find_map
            (fun vb ->
              match vb.pvb_expr.pexp_desc with
              | Pexp_apply (_, args) ->
                  List.find_map (fun (l, a) -> if l = Nolabel && router_make a then Some a.pexp_loc else None) args
              | _ -> None)
            vbs
        in
        match swallowed with
        | Some loc ->
            fail loc "Router.make is read as an argument of the let before it; write let routes = Router.make ..."
        | None when mentions_router_make si ->
            fail si.pstr_loc
              "write the tree as let routes = Router.make ...: one binding named routes, with no rec, \
               no parameter, no type and no attribute"
        | None ->
            fail si.pstr_loc "the route file must end with %s; open, let, module and type items go before it"
              tree)
    | si :: _ ->
        fail si.pstr_loc "the route file must end with %s; open, let, module and type items go before it" tree
  in
  let items = List.rev before in
  List.iter
    (fun si ->
      match si.pstr_desc with
      | Pstr_eval _ ->
          fail si.pstr_loc "the route file holds one route tree, as its last item; this is another expression"
      | _ -> ())
    items;
  let text = match before with [] -> "" | si :: _ -> String.sub text 0 si.pstr_loc.loc_end.pos_cnum in
  (text, items, e)

let item_values items =
  List.concat_map
    (fun si ->
      match si.pstr_desc with
      | Pstr_value (_, vbs) ->
          List.concat_map
            (fun vb ->
              (object
                 inherit [string list] Ast_traverse.fold as super

                 method! pattern p acc =
                   match p.ppat_desc with
                   | Ppat_var { txt; _ } | Ppat_alias (_, { txt; _ }) -> super#pattern p (txt :: acc)
                   | _ -> super#pattern p acc
              end)
                #pattern vb.pvb_pat [])
            vbs
      | _ -> [])
    items

let report (loc : Location.t) msg =
  let s = loc.loc_start and e = loc.loc_end in
  if s.pos_lnum <= 0 then Printf.eprintf "File %S, line 1:\n" s.pos_fname
  else if s.pos_lnum = e.pos_lnum then
      Printf.eprintf "File %S, line %d, characters %d-%d:\n" s.pos_fname s.pos_lnum
        (s.pos_cnum - s.pos_bol) (e.pos_cnum - s.pos_bol)
    else
      Printf.eprintf "File %S, lines %d-%d, characters %d-%d:\n" s.pos_fname s.pos_lnum
        e.pos_lnum (s.pos_cnum - s.pos_bol) (e.pos_cnum - e.pos_bol);
  Printf.eprintf "Error: %s\n" msg

let run ~server source output =
  match In_channel.with_open_bin source In_channel.input_all with
  | exception Sys_error m ->
      prerr_endline ("yuka routes: " ^ m);
      exit 1
  | text -> (
      let lexbuf = Lexing.from_string text in
      Location.init lexbuf source;
      try
        let text_before, items, e = manifest source text (Parse.implementation lexbuf) in
        print_string
          (output text_before e (read ~server ~items:(item_values items) (Hashtbl.create 16) e))
      with
      | Fail (loc, msg) ->
          report loc msg;
          exit 1
      | exn when Option.is_some (Location.Error.of_exn exn) ->
          Location.report_exception Format.err_formatter exn;
          exit 1)

let shared source = run ~server:false source (fun _ _ (nodes, _) -> generate source nodes)

let server ~shared_module source =
  run ~server:true source (fun before e tree ->
      let server =
        generate_server ~shared:shared_module
          ~digest:(Digest.to_hex (Digest.string (before ^ Pprintast.string_of_expression e)))
          tree
      in
      if before = "" then server else before ^ "\n\n" ^ server)
