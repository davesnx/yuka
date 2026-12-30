val on : bool
val mismatch : Host.node -> string -> Host.node option -> unit
val untracked_get : string option -> unit
val name : 'a -> string -> unit
val name_of : 'a -> string option
val error : string -> Obj.t -> unit
val guard : (unit -> Obj.t[@u]) -> (Obj.t -> unit[@u]) -> Obj.t
val set_trace : bool -> unit
val tracing : unit -> bool
val cause : 'a -> string -> unit
val take_cause : 'a -> string option
val trace : string -> unit
val island : string -> string -> 'a -> unit
val state : 'a -> (unit -> Obj.t[@u]) -> unit
val owners : (unit -> 'a option[@u]) -> unit
val keep : (unit -> Obj.t[@u]) -> (Obj.t -> string option[@u]) -> unit
val on_swap : ('entry -> 'entry Host.promise -> bool[@u]) -> unit

type error
val ownerless_effect : unit -> error
val warn_ownerless : error -> unit
