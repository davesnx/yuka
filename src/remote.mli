(** Server data read through a query ({!Action.query}). *)

type 'o t

type retry

val retry : attempts:int -> delay_ms:(int -> int) -> retry
(** [attempts] more tries after the first; [delay_ms attempt] waits before try
    [attempt + 1]. *)

val default_retry : retry
(** Two more tries, after 500 ms and 1500 ms. *)

val no_retry : retry

val make :
  ?retry:retry -> ?enabled:(unit -> bool) -> ('i, 'o, [ `Query ]) Action.t -> (unit -> 'i) -> 'o t
(** Runs the query for the input that the function returns, and again
    when a State that the function or [enabled] reads changes. Call it in
    a component body: when its owner is disposed, the request in flight
    is aborted.

    - The key of a request is the query name and the JSON of the input;
      the query runs again only when the key changes. A new key,
      {!refetch} or {!invalidate} aborts the request in flight, and only
      the latest request writes the status.
    - [enabled ()] false gives [Idle] and aborts the request.
    - [Network] and [Server] errors are tried again by [retry] (default
      {!default_retry}); the others fail at once.
    - In a server render it runs the implementation at most once. If it
      settles during the render, the status is [Ready] or [Failed]; else
      [Loading None]. Inside an island the answer is written in the page
      ([<script data-yuka-answer>], after the island), and the client
      reads it on the first enabled run instead of sending a request; a
      pending answer is streamed later.
    - A use inside an island that is not enabled in a streamed server
      render is checked again each time a streamed answer of the page
      arrives, until the stream ends (its [timeout]). When it is then
      enabled, it runs, and its answer goes in the stream before the answer
      that enabled it. So a query that reads another query with
      {!Status.ready} in [enabled] gets both answers from one server
      render. The island HTML still shows it as [Idle].
    - Outside the browser and outside a render (tests), it calls the
      implementation directly. *)

val status : 'o t -> 'o Status.t
(** Tracked read, with the pending {!optimistic} changes applied to the data. *)

val refetch : 'o t -> unit
(** Sends the request again (the manual retry after [Failed]). *)

val invalidate : (_, _, [ `Query ]) Action.t -> unit
(** {!refetch} every mounted use of this query, for every input. *)

val optimistic :
  ?commit:('r -> 'o -> 'o) ->
  'o t ->
  change:('o -> 'o) ->
  (unit -> ('r, Status.error) result Async.t) ->
  ('r, Status.error) result Async.t
(** [optimistic remote ~change run] shows [change] on the data at once, then calls
    [run ()], for example an {!Action.call}. On [Ok result] the change is
    removed and the data becomes [commit result data] (default
    [change data]); on [Error] or a failed [Async] the change is removed
    (rollback). A new answer while the change is pending gets the change
    on top. The result is the [Async] of [run ()]. *)
