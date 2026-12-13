val default_zone : unit -> string
val valid_zone : string -> bool
val cookie : string -> string option
val short : zone:string -> int -> string
val day : zone:string -> int -> string
val weekday : zone:string -> int -> string
val day_key : zone:string -> int -> string
val clock : zone:string -> int -> string
val long : zone:string -> int -> string
val to_time : zone:string -> string -> int option
val prefers_dark : unit -> bool
val sync_embed_theme : string -> unit
