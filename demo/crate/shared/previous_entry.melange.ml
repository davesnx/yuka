type navigation
type entry
type url

external navigation : navigation Js.undefined = "navigation" [@@mel.scope "window"]
external entries : navigation -> entry array = "entries" [@@mel.send]
external current : navigation -> entry Js.nullable = "currentEntry" [@@mel.get]
external index : entry -> int = "index" [@@mel.get]
external entry_url : entry -> string Js.nullable = "url" [@@mel.get]
external parse : string -> url = "URL" [@@mel.new]
external pathname : url -> string = "pathname" [@@mel.get]

let path () =
  match Js.Undefined.toOption navigation with
  | None -> None
  | Some navigation -> (
      match Js.Nullable.toOption (current navigation) with
      | Some entry when index entry > 0 ->
          Option.map
            (fun url -> pathname (parse url))
            (Js.Nullable.toOption (entry_url (entries navigation).(index entry - 1)))
      | Some _ | None -> None)
