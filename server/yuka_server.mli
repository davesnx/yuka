(** Runs a Yuka app on its own HTTP/1.1 server: the
    {{:https://github.com/davesnx/ache} ache} library on Lwt, one process,
    one thread. No TLS and no HTTP/2: put a proxy in front for those. *)

type sessions
(** How the server makes session ids and CSRF tokens. *)

val sessions : ?secure:bool -> ?lifetime:float -> ?max_lifetime:float -> secret:string -> unit -> sessions
(** Signed cookie sessions, with no store on the server. [secret] signs the
    session cookie and the CSRF tokens: give every process the same one,
    keep it across restarts and keep it out of the source code. A new
    secret ends every session. Raises [Invalid_argument] when [secret] is
    shorter than 32 bytes, when [lifetime] is not a number from 1 to
    10{^12} seconds, or when [max_lifetime] is not a number from
    [lifetime] to 10{^12} seconds.

    - The cookie is [yuka-session], with [Path=/], [HttpOnly] and
      [SameSite=Lax]. Its value holds a random id of 18 bytes, the time the
      session started, the time the cookie expires and an HMAC-SHA256 of
      the three. Both times are whole seconds, rounded down, so a cookie
      never outlives [max_lifetime] from the real start.
    - [lifetime] (default: 14 days) is the life of a cookie in seconds. A
      session with less than half of it left gets a new cookie with the same
      id and the same start time.
    - [max_lifetime] (default: 30 days, or [lifetime] when it is longer) is
      the absolute life of a session in seconds from its start. A new cookie
      never expires after it, and a request after it gets a new session id.
    - [secure] (default: [false]) adds [Secure] and names the cookie
      [__Host-yuka-session]. Set it when the site is on HTTPS.
    - A CSRF token is bound to the session id and is valid for one hour,
      or for [lifetime] when it is shorter.
    - The cookie is read, checked and made only when the cycle or the app
      asks for the session or a CSRF token, so a page that does not ask gets
      no [set-cookie] and can be cached. A cookie that is absent, expired or
      not signed with [secret] gives a new session.
    - The [set-cookie] goes in the head of the answer. A stream that asks
      for the session or a CSRF token for the first time after its head was
      sent gets a new id that the client never receives (the server logs a
      warning), so the next request has another session: ask before the
      head, in a loader or a guard, when the client must keep the session.

    There is no store, so one session cannot be ended before it expires: a
    stolen cookie is valid until then, and a holder who uses it at least
    once in each half [lifetime] keeps the session until [max_lifetime]
    from its start. *)

(** Cookies signed with the secret of {!sessions}, so a client cannot
    change their value: the value stays readable, it is not encrypted.
    The signature is an HMAC-SHA256 of the name and the value; it is
    separate from those of the session cookie and the CSRF tokens. A
    signed value has no time limit of its own: [max_age] limits only how
    long the browser keeps it, and a copy of the cookie stays valid until
    the secret changes. *)
module Signed_cookie : sig
  val set :
    sessions ->
    ?max_age:int ->
    ?path:string ->
    ?domain:string ->
    ?same_site:[ `Lax | `Strict | `None ] ->
    ?secure:bool ->
    ?http_only:bool ->
    string ->
    string ->
    (string * string, string) result
  (** As {!Yuka.Server.Cookie.set}, with the signature after the value. *)

  val get : sessions -> Yuka.Server.request -> string -> string option
  (** The value of a cookie that {!set} wrote with the same secret and
      the same name. [None] when the request has no cookie of this name, or
      when its signature is not valid. *)
end

(** A message for the next page that a person sees, such as "Saved" after a
    form: an action sets it, and the loader of the page after the redirect
    takes it. It is in a signed cookie ([yuka-flash], with [HttpOnly], and
    [Secure] when the sessions have it) that lives one hour. The browser can
    read the value in its tools: do not put a secret in it. *)
module Flash : sig
  val set : sessions -> Yuka.Server.request -> string -> (unit, string) result
  (** Sets the message, with {!Yuka.Server.Request.add_header}: call it in
      a guard, a loader, an action, a form action or a handler. A second
      message replaces the first. [Error] when the cookie is longer than
      4096 bytes or the message is not valid UTF-8. For more than a text,
      encode a value with a codec. *)

  val take : sessions -> Yuka.Server.request -> string option
  (** The message of an earlier request, and removes it, so the next page
      does not show it again. Call it in a loader or a guard. [None]
      without a message, when its signature is not valid, and for a
      prefetch, which leaves the message for the page that the person
      opens. *)
end

(** The variables of the process environment that the app reads, as one
    typed value that is checked when the server starts:

    {[
      type t = { secret : string; port : int; sentry : string option }

      let env =
        Yuka_server.Env.(
          read
            (let+ secret = required "YUKA_SECRET" string
             and+ port = default "PORT" int 8080
             and+ sentry = optional "SENTRY_DSN" string in
             { secret; port; sentry }))
    ]}

    A variable with an empty value counts as not set. *)
module Env : sig
  type 'a t
  (** How to read a value from one or more variables. *)

  val required : string -> 'a Yuka.Router.Param.t -> 'a t
  (** An error when the variable is not set or does not decode. *)

  val optional : string -> 'a Yuka.Router.Param.t -> 'a option t
  (** [None] when the variable is not set; an error when it does not
      decode. *)

  val default : string -> 'a Yuka.Router.Param.t -> 'a -> 'a t
  (** The given value when the variable is not set; an error when it does
      not decode. *)

  val string : string Yuka.Router.Param.t
  val int : int Yuka.Router.Param.t

  val bool : bool Yuka.Router.Param.t
  (** ["true"] and ["false"]. For another type, write a
      {!Yuka.Router.Param.make}. *)

  val ( let+ ) : 'a t -> ('a -> 'b) -> 'b t
  val ( and+ ) : 'a t -> 'b t -> ('a * 'b) t

  val read : 'a t -> ('a, string) result
  (** Reads the variables. [Error] has one line for each variable that is
      wrong, not only the first. It names the variable and does not show
      its value, which can be a secret. *)

  val read_exn : 'a t -> 'a
  (** As {!read}, but raises [Invalid_argument] with the message. *)
end

type connection
(** One accepted socket. *)

val peer : connection -> Unix.sockaddr
(** The address of the client. *)

type handler = connection -> Ache.Request_descriptor.t -> unit
(** What answers each request of a connection. *)

val handler :
  ?node:Yuka.Server.Live.node ->
  ?sessions:sessions ->
  ?log_requests:bool ->
  ?trust_proxy:bool ->
  Yuka.Server.config ->
  Yuka.Server.app ->
  handler
(** Answers every request with the request cycle
    ([Yuka.Server.Adapter.Make]), the WebSocket of {!Yuka.Live} at
    [/_yuka/live] included. For your own routes, write a {!type-handler}
    that answers them and calls this one for the rest. Without [~sessions],
    a request has no session: [/_yuka/csrf] and [/_yuka/live] answer 500.

    Log: messages go to the [log] of the config, else to the default sink
    of Yuka ({!Yuka.Server.set_default_log}). With [log_requests] (default:
    [true]), each request gives one line at [`Info] when its answer ends:
    the method, the path without the query, the status, the time in
    milliseconds and the request id. A failure after the head of an answer was sent goes to
    the log at [`Error]; a client that left during an answer at [`Debug].

    Request id: each answer of the cycle has an [x-request-id] header (the
    101 of a live socket has none), and {!request_id}
    gives the id to the app. It is 32 random hex digits. With [trust_proxy]
    (default: [false]), the [x-request-id] of the request is used when it
    has 1 to 128 characters of [A-Z a-z 0-9 - _ . ~ + / =]: set it only
    behind a proxy that writes or removes this header.

    Framing: ache reads the request. A request with both
    [Transfer-Encoding] and [Content-Length], or with a [Content-Length]
    that is not a number, gets 400 with [connection: close] before the
    cycle runs. A body that ends before its framing ends fails, so it never
    reaches an action. A body that the cycle did not read is dropped by its
    framing, never parsed as a next request. A request with
    [Expect: 100-continue] gets [100 Continue] when the cycle starts to read
    its body; one refused before that (a declared length over the limit)
    gets its final answer without it. The server sets the framing of
    each answer: the [content-length] and [transfer-encoding] of the app are
    dropped (an answer to [HEAD] keeps the headers that the cycle gave). An
    answer to [HEAD], and a 1xx, 204 or 304 answer, has no body bytes. An
    answer that ache cannot send (a status out of 200-599, a header name
    that is not a token) becomes a plain 500 and a log message.

    Files (a [public] file, and a page of the [prerendered] directory that
    {!prerender} wrote): [content-type] from the file name ([text/html] gets
    [charset=utf-8]) unless the cycle gave one, [content-length] from the
    file, sent in parts of 64 KiB. The file is closed when the answer ends,
    also when the client leaves.

    Live socket: when the protocol ends, or when it closes the socket and
    the client does not answer, the server closes the connection after
    5 seconds. *)

val error_handler : connection -> Ache.Server_connection.error_handler
(** Answers a request that ache cannot read (400, or 408, 414, 431, 501,
    505 as ache says) and an exception that escapes a request (500) with a
    fixed plain text and [connection: close]. The exception text is never
    sent. Each error goes to the default sink of Yuka. *)

val connection :
  ?write_timeout:float -> ?live_timeout:float -> handler -> Unix.sockaddr -> Lwt_unix.file_descr -> unit Lwt.t
(** Serves one accepted socket with the handler and {!error_handler}, for
    example from [Lwt_io.establish_server_with_client_socket]. Ignore
    [SIGPIPE] first. The promise resolves when the connection is closed.
    Raises [Invalid_argument] when a timeout is not a positive number.

    Time limits, in seconds:
    - A request head must be complete 10 seconds after its first byte (else
      408).
    - A connection with no request for 60 seconds (or [live_timeout], when
      longer) is closed, and so is a request body that sends less than 2048
      bytes in 60 seconds of waiting.
    - [write_timeout] (default: 30): a write of an answer (its head, a part
      of a file, a part of a stream or a live message) that sends no byte
      for that long closes the connection; the file of the answer is closed
      and the stream gets a failed write. A slow client that reads keeps
      going: only a write with no progress counts, not the whole answer.
    - [live_timeout] (default: 60): a live socket that receives no byte for
      that long is closed. The browser client of {!Yuka.Live} sends a ping
      every 25 seconds, so a client that is gone without closing the socket
      is closed after at most this time. The server sends no WebSocket
      ping. *)

val serve :
  ?interface:string ->
  ?port:int ->
  ?stop:unit Lwt.t ->
  ?listening:(int -> unit) ->
  ?write_timeout:float ->
  ?live_timeout:float ->
  ?max_connections:int ->
  ?drain_timeout:float ->
  handler ->
  unit Lwt.t
(** Listens on [interface] (an IP address, default ["127.0.0.1"]) and
    [port] (default 8080) until [stop] resolves (default: never). Port 0
    lets the system choose; [listening] gets the real port. Ignores
    [SIGPIPE] for the whole process. Each connection is served by
    {!connection} with [write_timeout] and [live_timeout].

    - At most [max_connections] (default: 1024) connections are open at a
      time. At the limit, the server accepts no connection until one
      closes; the system queues the next ones (up to 1024) and answers
      nothing. Keep it under the file descriptor limit of the process
      ([ulimit -n]).
    - An accept that fails (no file descriptor left) goes to the default
      sink once and is tried again after 0.1 seconds, so the process does
      not stop.
    - Drain: when [stop] resolves, the server closes the listening socket,
      closes the connections that wait for a next request, sends close code
      1001 on each live socket, and lets the answers in progress end, then
      resolves. A connection still open [drain_timeout] (default: 10)
      seconds after [stop] is closed.
    - A bind that fails (a port in use) closes the socket and fails. When
      [stop] fails, [serve] drains and fails with that exception.

    Raises [Invalid_argument] when [interface] is not an IP address, [port]
    is not in 0-65535, a timeout is not a positive number or
    [max_connections] is less than 1. *)

val run :
  ?interface:string ->
  ?port:int ->
  ?listening:(int -> unit) ->
  ?workers:int ->
  ?sessions:sessions ->
  ?node:Yuka.Server.Live.node ->
  ?log_requests:bool ->
  ?trust_proxy:bool ->
  ?write_timeout:float ->
  ?live_timeout:float ->
  ?max_connections:int ->
  ?drain_timeout:float ->
  Yuka.Server.config ->
  Yuka.Server.app ->
  unit
(** [serve] of {!handler} under [Lwt_main.run], until SIGINT or SIGTERM.
    The first signal starts the drain of {!serve} and returns when it ends;
    a second signal exits the process at once with code 1. [listening] is
    called once with the real port, when the server accepts connections.

    [workers] (default: 1) is the number of server processes. With 1, the
    server runs in this process as above. With more, [run] binds the port
    (so port 0 gets one real port), then starts [workers] processes with
    [Lwt_unix.fork], before any Lwt loop of theirs. Each one listens on the
    same port with [SO_REUSEPORT], so Linux spreads the new connections
    evenly over them, and serves as {!serve}. On macOS and the BSDs,
    [SO_REUSEPORT] does not balance: the connections may all go to one
    worker. [SO_REUSEPORT] also lets another process of the same user (a
    second instance started by mistake, for example) bind the same port
    and share its connections, where [workers = 1] fails with
    [EADDRINUSE]. [listening] is called in this
    process once all workers listen. This process serves nothing and
    supervises:
    - SIGINT or SIGTERM is sent to each worker as SIGTERM (a worker ignores
      SIGINT, so a Ctrl-C to the process group counts once); each worker
      drains as above; [run] returns when all have ended. A second signal
      is sent on too, and exits at once with code 1 (a worker that gets a
      second SIGTERM leaves at once with code 1 too).
    - A worker that ends without a signal is logged at [`Error] and
      replaced by a new one. A worker that ends less than 1 second after
      its start (a bind that fails, an exception at start), or a 11th
      worker end within 60 seconds, stops the others, and [run] fails
      with [Failure] once they have ended.
    - A worker leaves with [Unix._exit] after flushing the standard
      channels: functions of [at_exit] run in this process only.
    - When this process ends without stopping them (SIGKILL), each worker
      sees it and drains as on SIGTERM.

    Per worker: [max_connections] is the limit of each worker (the server
    holds up to [workers * max_connections] connections), and so is the
    [ulimit -n] that it must stay under. When a worker ends, the
    connections still in its accept queue are reset. Sessions are signed
    cookies, so any worker reads them. The Live [node] is per process: the
    default in-process node only reaches the live clients of the same
    worker; a publish that must reach every client needs a node with a bus
    ({!Yuka.Server.Live.use_bus}), such as the Postgres bus of
    [yuka-live-pg].

    The handler, and the [node] and any bus, are built in this process
    before the fork, and each worker gets a copy. So with more than one
    worker, an app must not open connections (a database, a bus) or start
    threads or domains before [run]: a forked connection is shared by every
    worker, and a forked process has no copy of the other threads.
    [Lwt_unix.fork] fails after a [Domain.spawn]. Raises [Invalid_argument] as {!serve}
    does, and when [workers] is less than 1. *)

val prerender :
  ?site:string -> out:string -> Yuka.Server.config -> Yuka.Server.app -> (unit, string) result Lwt.t
(** Writes the pages of the app to the directory [out], with no socket:

    - It starts from [Yuka.Server.Prerender.seeds] and renders each path
      with a [GET] through the request cycle. A 2xx answer is written to
      [Yuka.Server.Prerender.file]; any other status prints a warning on
      stderr and is skipped.
    - In each HTML answer it follows [Yuka.Server.Prerender.links]: a path
      is added when [Yuka.Server.Prerender.prerenderable] says so. Each path
      is rendered once.
    - It writes [404.html] ([Yuka.Server.Prerender.missing_page]) and the
      sheets of [Yuka.Server.Prerender.css_files], and copies
      [Yuka.Server.Prerender.served_dirs] under their prefixes.
    - With a [base] in the config, it requests each path under the base
      ([Yuka.Server.Prerender.target]) and follows only links under it
      ([Yuka.Server.Prerender.path]); file names do not have the base, so
      [out] is the site to serve at the base.
    - With [site], the origin of the site such as [https://example.com],
      it writes [sitemap.xml] ([Yuka.Server.Prerender.sitemap]) with each
      HTML page that it wrote, in the order of the crawl. Files that are
      not HTML ([feed.xml]) and [404.html] are not in it. When a page of
      the app is [/sitemap.xml], that page stays, and a warning is printed.

    A request of a prerender has no headers, no session and no CSRF token.
    It renders with [Yuka.Server.Prerender.config]: dev mode is off, and a
    page that renders a [Yuka.Live.make] is a 500 with a log message, so it
    is not written. With [~csp:`Hash], each page has the policy with the
    hashes of its inline scripts. A file in the [prerendered] directory of the config is
    not read. Files already in [out] are replaced; running it twice gives
    the same files. Gives [Error] with a message that names the directory,
    and writes nothing, when [out] is inside a directory of
    [Yuka.Server.Prerender.served_dirs], or when [site] is not an origin.

    {!handler} with [prerendered] set to [out] serves the pages it wrote. *)

val request : Yuka.Server.request -> Ache.Request_descriptor.t option
(** The ache request of a request that {!handler} made, for a loader,
    guard, handler or action that needs it. [None] for a request of
    {!prerender}, from another adapter or from
    [Yuka.Server.Testing.request]. *)

val request_id : Yuka.Server.request -> string option
(** The id of a request that {!handler} made, as in its log line and in the
    [x-request-id] header of its answer. [None] as for {!request}. *)

val to_async : 'a Lwt.t -> 'a Yuka.Async.t
(** A failed promise gives a failed [Async] with the exception text. *)

val to_lwt : 'a Yuka.Async.t -> 'a Lwt.t
(** A failed [Async] gives a promise failed with [Failure]. *)
