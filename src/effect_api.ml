include Base.Effect

let on_change = State.on_change

let debug_name name body =
  if Dev.on then Dev.name body ("effect `" ^ name ^ "`");
  body
