val trace : bool -> unit
(** [trace true] starts the trace and [trace false] stops it. The trace is
    off at the start. In a dev build, while the trace is on, [console.log]
    gets a line before each run of an effect, with the State whose write
    made it run, and a line when an island starts and stops:
    {v
[yuka] island Counter #y1 starts
[yuka] effect `save` in `Page` runs for the first time
[yuka] effect `save` in `Page` runs: State `count` changed
[yuka] effect #42 runs: State #7 changed
[yuka] island Counter #y1 stops
    v}
    The names come from {!State.debug_name}, {!Effect.debug_name} and
    {!Yuka.owner_debug_name}. A State or effect with no name shows as
    [State #n] or [effect #n], where [n] is a number that Yuka gives each
    one; the holes, attributes and lists of the markup also show as
    [effect #n]. When one batch writes more than one State, the line gives
    the first write. A change of a memo gives the State that made the memo
    change. In a production bundle (see {!Yuka.render}) it does nothing. *)

val keep : 'a Codec.t -> 'a State.t -> 'a State.t
(** [keep codec state] is [state]. Use it for a State of an island:
    [let open_ = State.make false |> Dev.keep Codec.bool].

    Under [yuka dev], a client build that changes the module of an island
    starts its islands again with the new code. The kept States of the new
    island get the values of the kept States of the old island, in the
    order of their [keep] calls: the n-th kept State gets the value of the
    n-th old one, encoded with the old codec and decoded with the new
    codec. When the decode fails, for example because the type changed,
    the State starts with its initial value, and a warning goes to the
    console. A State without [keep] always starts with its initial value.

    Call [keep] where the island or a component that it shows makes the
    State, not in an effect or a hole that runs again. In other cases, and
    in a production bundle (see {!Yuka.render}), it does nothing. *)
