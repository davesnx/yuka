type token = { token : Parser.token; line_start : bool }

let tokens path text =
  let lexbuf = Lexing.from_string text in
  let rec go acc =
    match Lexer.token lexbuf with
    | EOF -> List.rev acc
    | token ->
        let start = Lexing.lexeme_start_p lexbuf in
        go ({ token; line_start = start.pos_cnum = start.pos_bol } :: acc)
  in
  Lexer.init ();
  try go []
  with Lexer.Error (_, loc) -> Cli.fail "%s: OCaml cannot read line %d" path loc.loc_start.pos_lnum

let json_string s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (fun c ->
      match c with
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | c when Char.code c < 0x20 ->
          Buffer.add_string b (Printf.sprintf "\\u%04x" (Char.code c))
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"';
  Buffer.contents b
