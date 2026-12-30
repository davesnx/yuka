open Ppxlib

let fail ~loc fmt = Location.raise_errorf ~loc ("[yuka] " ^^ fmt)
let is_jsx_attr (a : attribute) = a.attr_name.txt = "JSX"
let is_jsx e = List.exists is_jsx_attr e.pexp_attributes

let with_ref r v f =
  let saved = !r in
  r := v;
  Fun.protect ~finally:(fun () -> r := saved) f
