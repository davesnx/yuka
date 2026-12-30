let describe n =
  match Web.node_type n with
  | 1 -> "<" ^ Web.local_name n ^ ">"
  | 3 -> "text \"" ^ Web.data n ^ "\""
  | 8 -> "<!--" ^ Web.data n ^ "-->"
  | _ -> "node"

let last = ref None

let rec up n path =
  match Web.parent_node n with
  | Some p when Web.local_name n <> "yuka-island" && Web.node_type p = 1 ->
      up p (Web.local_name n :: path)
  | _ -> (n, path)

let log parent found expected =
  let at = match found with Some n -> n | None -> parent in
  if not (match !last with Some n -> n == at | None -> false) then begin
    last := Some at;
    let root, path = up parent [] in
    Web.console_error
      ("yuka hydration mismatch in island "
      ^ Option.value (Web.get_attribute root "data-name") ~default:"(none)"
      ^ " at "
      ^ (if path = [] then "the island root" else String.concat " > " path)
      ^ ": expected " ^ expected ^ ", found "
      ^ match found with Some n -> describe n | None -> "nothing")
  end
