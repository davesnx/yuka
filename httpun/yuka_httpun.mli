(** Runs a Yuka app on httpun, with Lwt. One process, one thread. *)

type request
(** One HTTP request. The loaders, guards and handlers of the app get it. *)

val meth : request -> Yuka.Router.meth
(** The request method. *)

val target : request -> string
(** The path and query, as sent. *)

val header : request -> string -> string option
(** Case-insensitive. A name sent more than once gives its values joined
    with [", "] ([cookie]: ["; "]). *)

val client : request -> Unix.sockaddr
(** The address of the peer. *)

type request_handler = Unix.sockaddr -> Httpun.Reqd.t Gluten.reqd -> unit
(** What [Httpun_lwt_unix.Server.create_connection_handler] takes. *)

val handler : ?node:Yuka.Server.Live.node -> Yuka.Server.config -> request Yuka.Server.app -> request_handler
(** Answers every request with the request cycle
    ([Yuka.Server.Adapter.Make]). For your own routes, write a
    [request_handler] that answers them and calls this one for the rest.
    This version has no sessions: [/_yuka/csrf] and [/_yuka/live] answer
    500. A config without [log] uses the default sink of Yuka (stderr); a
    failure after the head of an answer was sent goes to the log at
    [`Error], a client that left at [`Debug].

    A request with both [Transfer-Encoding] and [Content-Length], or a
    [Content-Length] that is not a decimal number, gets 400 with
    [connection: close] before the cycle runs. A body that ends in a framing
    error never reaches an action. A request body that the cycle did not
    read is dropped, never parsed as a next request.

    The adapter sets the framing: a string answer gets its
    [content-length], a stream [transfer-encoding: chunked] ([connection:
    close] for HTTP/1.0); the [content-length] and [transfer-encoding] of the
    app are dropped. An answer to [HEAD], and a 1xx, 204 or 304 answer, has
    no body bytes; an answer to [HEAD] keeps the framing headers the cycle
    gave. During a stream the server does not read the socket, so a client
    that left is seen only when the next write fails. *)

val error_handler : Unix.sockaddr -> Httpun.Server_connection.error_handler
(** Answers a request that httpun could not parse (400) or a leaked exception
    (500) with a fixed plain text and [connection: close], and logs it to the
    default sink of Yuka. The exception text is never sent. *)

val connection : request_handler -> Unix.sockaddr -> Lwt_unix.file_descr -> unit Lwt.t
(** Serves one accepted socket with {!error_handler}. Ignore [SIGPIPE]
    first. An exception that the request handler raises is answered 500 by
    {!error_handler}. A request line or a header line longer than about
    16 KiB closes the connection with no answer. The promise resolves when
    the server ends the connection. When the client ends it first, the
    socket is closed but the promise stays pending: gluten-lwt 0.5.2 drops
    the end of file of a read ([Gluten_lwt.IO_loop.read] waits with
    [Lwt.on_success]). *)

val serve :
  ?interface:string -> ?stop:unit Lwt.t -> ?listening:(int -> unit) -> port:int -> request_handler -> unit Lwt.t
(** Listens on [interface] (an IP address; default ["127.0.0.1"]) and [port]
    until [stop] resolves (default: never), then closes the listening
    socket; when [stop] fails, it closes the socket and fails with that
    exception. Port 0 lets the system choose; [listening] gets the real
    port. A failed bind (a port in use) closes the socket and fails. An
    accept that fails (no file descriptor left) is logged to the default
    sink of Yuka and retried after 0.1 s. Ignores [SIGPIPE]. Raises
    [Invalid_argument] when [interface] is not an IP address or [port] is
    not in 0-65535. There is no header, idle or body timeout and no
    connection limit: put a proxy in front. *)

val run : ?interface:string -> ?port:int -> request_handler -> unit
(** [serve] under [Lwt_main.run] (default port: 8080), until SIGINT or
    SIGTERM. *)

val tree_digest : string -> string
(** A digest of the paths and contents of every file under a directory
    (symbolic links followed), for the [digest] of [Yuka.Server.modules].
    Compute it once at start. *)

val to_async : 'a Lwt.t -> 'a Yuka.Async.t
(** A failed promise gives a failed [Async] with the exception text. *)

val to_lwt : 'a Yuka.Async.t -> 'a Lwt.t
(** A failed [Async] gives a promise failed with [Failure]. *)
