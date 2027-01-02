val persisted : Host.node -> Host.node list
(** The started islands with [persist] under a node, in document order. *)

val graft : Host.node -> Host.node -> Host.node list -> unit
(** [graft root fresh kept] takes [kept] in document order, as {!persisted} gives it. *)
