include module type of struct
  include Async
end

val memo : ?equal:('a -> 'a -> bool) -> (unit -> ('a, Status.error) result t) -> 'a Status.t State.read
(** A derived value from an [Async], as {!State.memo} is for a sync value.
    [Async.memo (fun () -> Action.call search (State.get filter))] gives
    the status of the latest search.

    - The function runs at once, and again when a State that it reads
      changes.
    - Only the latest run writes the status. The next run, or the disposal
      of the owner of the memo, aborts a query {!Action.call} of an older
      run.
    - The status starts as [Loading None]. [Ok data] gives
      [Ready { data; stale = false }]. [Error error] gives
      [Failed { error; last }]. A failed [Async], or an exception in the
      function, gives [Failed { error = Server; last }], and its message
      goes to the log. A new run that is pending gives
      [Loading (Some last)], where [last] is the last data.
    - [equal] compares the data of two [Ready] values: equal data is not a
      change. Default: every new status is a change.
    - On the server, the function runs one time. In an island, the answer
      of a query {!Action.call} is written in the page, and the first run
      in the browser reads it and sends no request. When the server still
      streams that answer, the run waits for it, and sends the request
      only if the page ends with no answer.
    - The abort and the answer in the page are for an {!Action.call} that
      the function starts before it returns, not for one that a callback
      of {!bind} starts later.
    - {!Remote.invalidate} and {!Server.Action.invalidate} do not run the
      function again: use {!Remote.make} for a query that they name. *)
