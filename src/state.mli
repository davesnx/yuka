type ('a, 'access) signal
(** A value that tracks its readers. ['access] is [[ `Write ]] for a State
    made with {!make} and [[ `Read ]] for a {!memo}. A function that only
    reads takes [('a, _) signal] and accepts both. *)

type 'a t = ('a, [ `Write ]) signal
(** A State that {!set} and {!update} can write. *)

type 'a read = ('a, [ `Read ]) signal
(** A read-only State: {!set} and {!update} on it do not compile. *)

val make : ?equal:('a -> 'a -> bool) -> 'a -> 'a t
(** [equal] decides whether a write is a change. Default: identity, as
    JavaScript [===]: the same value ([==]), or two ints, chars, bools,
    constant constructors, strings or floats with the same value. A new
    record, tuple, list, array or constructor with arguments is a change
    even when its contents are equal; pass [~equal:( = )] for structural
    equality. The default never raises, also for functional values. In the
    browser, [Some value] is [value] itself, so a new [Some value] that wraps the same
    [value] is not a change there; on native it is. An exception raised by
    [equal] counts as a change. *)

val get : ('a, _) signal -> 'a
(** Reads the value. Inside an effect or a memo, the read is tracked, also
    when it raises. Outside a {!Yuka.batch}, an effect and a memo, a read that
    makes a memo compute again runs the effects that the new value makes
    pending before it returns, and raises their exception. *)

val peek : ('a, _) signal -> 'a
(** Reads the value without tracking. Outside a {!Yuka.batch}, an effect and a
    memo it runs pending effects as {!get} does. *)

val set : 'a t -> 'a -> unit
(** Writes the value. On the server, raises [Invalid_argument] for a
    State made before the first server render or request of the process
    (a module-level State): the process has one copy for every request. *)

val update : 'a t -> ('a -> 'a) -> unit
(** Like [set], with a function of the current value. *)

val memo : ?equal:('a -> 'a -> bool) -> (unit -> 'a) -> 'a read
(** A derived value. It recomputes when a State it read changes. A
    recompute is a change only if [equal] says the new value differs.
    Default: the same equality as {!make}.

    When the function raises, the read of the memo raises that exception,
    and the next read computes again. A memo that raises counts as changed:
    an effect or a memo that read it runs again and gets the exception at
    its read. The exception of a memo that nothing reads in that update is
    not raised.

    A memo that writes a State it reads computes again until its value
    settles; a reader sees only the settled value. After 100 computes
    without an end, the read raises the [Failure] of {!Yuka.Effect.after}. *)

val deferred : ?equal:('a -> 'a -> bool) -> ('a, _) signal -> 'a read
(** A copy of a State that changes after the next paint. It starts with the
    value of the source. In the browser, after a change of the source, it
    takes the latest value of the source after the browser paints the next
    frame; values in between are skipped. A change made in a
    {!Yuka.Browser.on_frame} handler waits for the paint of that frame. All
    deferred States that wait change in one {!Yuka.batch}. Read it for a slow
    part of the page, and read the source for a fast part: the fast part
    paints first. The slow update is not shorter and not interruptible; it
    only comes later. When its owner is disposed, a waiting change is
    dropped. On the server and on native it always has the value of the
    source. [equal] is as in {!make}. *)

val select : ('a, _) signal -> 'a -> bool
(** [let is_selected = select source] makes a selector, in the style of
    Solid's [createSelector]. [is_selected key] is [true] when the value of
    [source] is [key], by identity as the default [equal] of {!make}: two
    equal records are two keys. Use ints, chars, bools, strings, constant
    constructors or records as keys. Do not use an option: in the browser
    [Some id] is [id], so [is_selected (Some id)] is [true] there and
    [false] on native. A [nan] key is never selected.

    Read in an effect, a memo or a hole, [is_selected key] is tracked for
    [key] only. A change of [source] from [a] to [b] runs the readers of
    [a] and of [b], not the readers of other keys, so a selection in a list
    of [n] rows costs O(1), not O(n). Its readers see the answer for the
    new value of [source] in the same update as the readers of [source].
    Outside a tracked read, and on the server, it reads [source] and
    records nothing.

    Make it where you make a State: at the top of a component, an island or
    a module, not in a hole. Each key read in a tracked read has an entry
    while it has a reader; entries with no reader are removed as the table
    grows. When the owner of the selector is disposed, it stops: its table
    is cleared, a change of [source] runs none of its readers, and a read
    gives the answer for the last value it saw. *)

external read_only : 'a t -> 'a read = "%identity"
(** The same State, typed so that {!set} and {!update} on it do not
    compile. *)

val reducer : ?equal:('a -> 'a -> bool) -> ('a -> 'action -> 'a) -> 'a -> 'a read * ('action -> unit)
(** [reducer reduce initial] is a State that holds [initial], and a
    [dispatch] function. [dispatch action] writes [reduce value action] of
    the current value. The State is read-only, so only [dispatch] writes it.
    It is {!make} and {!update}: a component runs one time, so [dispatch]
    stays the same function. [equal] is as in {!make}. *)

module List : sig
  (** An ordered list of writable States. Use [Yuka.each] to render it.
      Writes to a module-level list or its items are refused on the server
      after the first render or request. *)

  type 'a item = 'a t
  type 'a t

  val make : ?equal:('a -> 'a -> bool) -> key:('a -> string) -> 'a list -> 'a t
  (** Keys must be unique and stable. [State.set] and [State.update] on
      an item reject a change of key with [Invalid_argument]. [equal]
      compares item values as in [State.make]. *)

  val items : 'a t -> 'a item list read
  (** [State.get (items list)] tracks membership and order. Read each
      item's value with [State.get] to track edits to it. *)

  val find : 'a t -> string -> 'a item option
  (** Looks up the State by key. Tracks membership and order, not the value. *)

  val insert : ?before:string -> 'a t -> 'a -> unit
  (** Inserts before a key, or appends by default. *)

  val remove : 'a t -> string -> unit
  (** Detaches the State. Inserting the same key again creates a new State. *)

  val move_before : 'a t -> string -> before:string -> unit
  (** Moves the item without changing its State. Moving before itself does nothing. *)

  val reset : 'a t -> 'a list -> unit
  (** Replaces the list in one batch, keeping States whose keys remain.
      Structural edits reject duplicate or missing keys with [Invalid_argument]
      before applying the edit. *)
end

val debug_name : string -> ('a, 'access) signal -> ('a, 'access) signal
(** [debug_name name state] is [state], with a name for dev messages:
    [let room = State.make "" |> State.debug_name "room"]. In a dev build,
    a {!get} of it that nothing tracks in a component body writes
    [[yuka] State `room`: State.get with nothing tracking it, ...]. For a
    {!memo}, when its function raises, [console.error] gets
    [[yuka] State `room` raised an exception] and the exception, and when it
    keeps changing a State it reads, [[yuka] State `room` keeps changing a
    State it reads]. A memo gets its name after its first compute, so that
    compute has no name. In a production bundle (see {!Yuka.render}) the
    name is not kept. *)

val untrack : (unit -> 'a) -> 'a
(** Runs the function and returns its result. Its {!get} reads are not
    tracked: inside an effect or a memo, a change of such a State does not
    run it again. *)

(**/**)

val after_paint : (unit -> unit) -> unit
val after_paint_running : bool ref

val runtime_untrack : (unit -> 'a) -> 'a
(** {!untrack} for a component tag inside a hole. In a dev build, a {!get}
    in the body of that component writes a console error. *)

val select_with_size : ('a, _) signal -> ('a -> bool) * (unit -> int)

val on_change : ?equal:('a -> 'a -> bool) -> ('a, _) signal -> (prev:'a -> next:'a -> unit) -> unit
external signal : ('a, _) signal -> 'a Signal.t = "%identity"
external of_signal : 'a Signal.t -> ('a, _) signal = "%identity"
