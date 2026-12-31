val after : ?cleanup:('r -> unit) -> (unit -> 'r) -> unit
(** Runs the body after the DOM is up to date, and again after each change
    of a State it read with [State.get]. Use it for code that reads or
    changes the DOM, and for most other effects. The first run waits for the
    end of the current {!Yuka.batch} or update; {!Yuka.render}, hydration and the
    creation of a list row run in one, so the first run of an effect created
    in a component finds the elements of the component in the document.
    Outside a batch or an update, as at the top level of {!Yuka.with_owner}, the first
    run is at once. A later run comes after the holes, the attributes, the
    lists and the {!before} effects that the same change runs. An effect
    whose owner is disposed before its first run never runs.

    During a server render it does nothing: the body and [cleanup] do not
    run. Before each re-run and when its owner is disposed, [cleanup]
    receives the result of the previous run, and effects created inside the
    previous run are disposed. [cleanup] is not tracked: [State.get] in it
    gives the current value, and a change of that State runs nothing
    again. Inside a {!Yuka.Catch} or an island, an exception
    in the body, or in a cleanup that runs during a State change or an
    event handler, goes to that boundary. A cleanup that raises when its
    owner is disposed by a direct call (the function returned by {!Yuka.with_owner},
    or {!Yuka.stop}) raises to that caller. Elsewhere, an exception in one
    effect does not stop other effects; the first one is raised again after
    all pending effects ran. If effects and memos keep changing States they
    read for more than 100 update rounds, the pending work is dropped and
    [Failure] is raised.

    An effect whose run raised is not stopped: it runs again at the next
    change of a State or a memo that it read, also one that it read in an
    earlier run and did not reach in the run that raised.

    An effect belongs to the component, the effect or the {!Yuka.with_owner}
    that creates it. One created in an event handler or a {!Yuka.batch} with no
    owner never stops: in a dev build, the browser console shows a warning
    when it reads a State or has a [cleanup]. An effect with no owner
    outside a batch, as at the top level of a module or in a timer, also
    never stops, with no warning. *)

val before : ?cleanup:('r -> unit) -> (unit -> 'r) -> unit
(** As {!after}, with other timing. The first run is at once, in the
    component body, before the elements of the component exist. A later run
    comes in the same round as the holes, attributes and lists of the same
    change, before the {!after} effects. Use it to compute a value that
    the markup of the component needs.

    The order in that round: an effect or a hole created inside another
    effect or hole runs after it. Among the others, one that reads a memo
    runs after one that reads only States, and then the one created last
    runs first. The holes of a component are created after the effects of
    its body, and the effects of a child component after those of its
    parent. So a later run can come after a hole of the same component,
    and after a [before] effect of a child component: do not use it to
    read the DOM before a change.

    An exception in the first run, outside a {!Yuka.Catch} or an island, stops
    the effect and is raised to the caller. *)

val on_change :
  ?equal:('a -> 'a -> bool) -> ('a, _) State.signal -> (prev:'a -> next:'a -> unit) -> unit
(** Calls the function when the value changes, with the previous and the
    next value, with the timing of {!after}: the DOM is up to date. Not
    called for the value at creation, and never during a server render.
    Default [equal]: as in {!State.make}. *)

val debug_name : string -> (unit -> 'r) -> unit -> 'r
(** [debug_name name body] is [body], with a name for dev messages.
    Give it to {!after} or {!before}:
    [Effect.after (Effect.debug_name "save" (fun () -> ...))]. In a dev
    build, when the body raises, [console.error] gets
    [[yuka] effect `save` raised an exception] and the exception; when the
    effect keeps changing a State it reads for more than 100 update rounds,
    it gets [[yuka] effect `save` keeps changing a State it reads]. The
    message also gives the names of its owners (see {!Yuka.owner_debug_name}).
    The exception goes on as before. In a production bundle (see {!Yuka.render})
    the name is not kept. *)
