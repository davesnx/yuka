type entry = Island.entry = {
  name : string;
  decode : Json.t -> (unit -> Types.node, string) result;
}

val island :
  ?start:Types.start ->
  ?persist:string ->
  name:string ->
  props:Json.t ->
  (unit -> Types.client Kind.element) ->
  Types.server Kind.element

val entry : name:string -> (Json.t -> (unit -> Types.client Kind.element, string) result) -> entry

type container = Host.node

val container : string -> container option
type 'a promise = 'a Host.promise

val promise_map : ('a -> 'b) -> 'a promise -> 'b promise

type lazy_entry

val lazy_entry : name:string -> (unit -> entry promise) -> lazy_entry

val acting : Base.owner option ref
val in_flight : ((unit -> unit) -> unit -> unit) -> unit -> unit
val own_call : 'a Async.t -> (unit -> unit) -> unit

val render : container -> (unit -> 'k Kind.element) -> unit -> unit
val hydrate : container -> (unit -> 'k Kind.element) -> unit -> unit
val render_root : container * (unit -> 'k Kind.element) -> unit
val stop_roots : unit -> unit
val start : ?lazy_entries:lazy_entry list -> entry list -> unit
val stop : ?keep:Host.node list -> unit -> unit
val abort_calls : unit -> unit
val stop_within : ?keep:Host.node list -> Host.node -> unit
val persisted : Host.node -> Host.node list
val place : Host.node -> Host.node list -> unit
val has_handler : Host.node -> string -> (Host.event -> unit) -> bool
val on_error : (string -> unit) ref

val use_element : unit -> unit
val use_await : unit -> unit
val use_slot : unit -> unit
val use_catch : unit -> unit
val at : Obj.t -> Obj.t option
val mount_at : Obj.t -> bool ref -> Types.node -> unit
val hole_start_at : Obj.t -> Host.node
val comment_at : Obj.t -> string -> Host.node
val drop_rest_at : Obj.t -> unit
val skip_region : Obj.t -> unit
val off_page_at : Obj.t -> Host.node -> Host.node -> Obj.t
val use_actions : unit -> unit

val use_url_check : unit -> unit
val use_props : unit -> unit
