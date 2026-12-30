type reqd = Httpun.Reqd.t Gluten.reqd
type request_handler = Unix.sockaddr -> reqd -> unit
type writer = Httpun.Body.Writer.t

let request (r : reqd) = Httpun.Reqd.request r.reqd

let meth r : Yuka.Router.meth =
  match (request r).meth with
  | (`GET | `HEAD | `POST | `PUT | `DELETE | `OPTIONS) as m -> m
  | `CONNECT -> `Other "CONNECT"
  | `TRACE -> `Other "TRACE"
  | `Other "PATCH" -> `PATCH
  | `Other m -> `Other m

let target r = (request r).target

let header r name =
  match Httpun.Headers.get_multi (request r).headers name with
  | [] -> None
  | values -> Some (String.concat (if String.lowercase_ascii name = "cookie" then "; " else ", ") values)

let http_1_0 r = Httpun.Version.compare (request r).version Httpun.Version.v1_0 <= 0
let failed (r : reqd) = Httpun.Reqd.error_code r.reqd <> None

let framing_error r =
  let headers = (request r).headers in
  let lengths = Httpun.Headers.get_multi headers "content-length" in
  let digits value = value <> "" && String.for_all (function '0' .. '9' -> true | _ -> false) value in
  if lengths <> [] && Httpun.Headers.mem headers "transfer-encoding" then
    Some "a request with both Transfer-Encoding and Content-Length"
  else if not (List.for_all digits lengths) then Some "a Content-Length that is not a decimal number"
  else None

let client_closed = "the client closed the connection"

let body (r : reqd) ~limit =
  let reader = Httpun.Reqd.request_body r.reqd in
  let refuse () =
    Httpun.Body.Reader.close reader;
    Yuka.Async.return None
  in
  match Httpun.Request.body_length (request r) with
  | `Error `Bad_request -> Yuka.Async.failed "the request body has no valid length"
  | `Fixed n when n > Int64.of_int limit -> refuse ()
  | (`Fixed _ | `Chunked) as length ->
      let result, ok, fail = Yuka.Async.make () in
      let buffer = Buffer.create 1024 in
      let rec next () = Httpun.Body.Reader.schedule_read reader ~on_eof ~on_read
      and on_eof () =
        if failed r then fail "the request body is not valid HTTP"
        else
          match length with
          | `Fixed n when Int64.of_int (Buffer.length buffer) <> n ->
              fail (Printf.sprintf "the request body ended after %d of %Ld bytes" (Buffer.length buffer) n)
          | _ -> ok (Some (Buffer.contents buffer))
      and on_read data ~off ~len =
        if Buffer.length buffer + len > limit then begin
          Httpun.Body.Reader.close reader;
          ok None
        end
        else begin
          Buffer.add_string buffer (Bigstringaf.substring data ~off ~len);
          next ()
        end
      in
      next ();
      result

let drop_body (r : reqd) = Httpun.Body.Reader.close (Httpun.Reqd.request_body r.reqd)

let response ~status ~headers =
  Httpun.Response.create ~headers:(Httpun.Headers.of_list headers) (Httpun.Status.of_code status)

let respond_string (r : reqd) ~status ~headers text =
  Httpun.Reqd.respond_with_string r.reqd (response ~status ~headers) text

let respond_stream (r : reqd) ~status ~headers = Httpun.Reqd.respond_with_streaming r.reqd (response ~status ~headers)
let write_string = Httpun.Body.Writer.write_string
let write_bigstring w data ~len = Httpun.Body.Writer.write_bigstring w ~off:0 ~len data

let flush w =
  let result, ok, fail = Yuka.Async.make () in
  Httpun.Body.Writer.flush w (function `Written -> ok () | `Closed -> fail client_closed);
  result

let close = Httpun.Body.Writer.close
let fail (r : reqd) e = Httpun.Reqd.report_exn r.reqd e

let peer = function
  | Unix.ADDR_INET (address, port) -> Printf.sprintf "%s:%d" (Unix.string_of_inet_addr address) port
  | Unix.ADDR_UNIX path -> if path = "" then "a local socket" else path

let error_handler client ?request error start =
  let text, log =
    match error with
    | `Bad_request -> ("Bad Request", fun () -> Yuka.Console.warn ("Yuka_httpun: a request that is not valid HTTP from " ^ peer client))
    | `Bad_gateway -> ("Bad Gateway", fun () -> Yuka.Console.error ("Yuka_httpun: bad gateway for " ^ peer client))
    | `Internal_server_error ->
        ("Internal Server Error", fun () -> Yuka.Console.error ("Yuka_httpun: internal server error for " ^ peer client))
    | `Exn e ->
        ( "Internal Server Error",
          fun () -> Yuka.Console.error ("Yuka_httpun: " ^ Printexc.to_string e ^ " for " ^ peer client) )
  in
  let body =
    start
      (Httpun.Headers.of_list
         [
           ("content-type", "text/plain; charset=utf-8");
           ("content-length", string_of_int (String.length text));
           ("connection", "close");
         ])
  in
  (match request with Some { Httpun.Request.meth = `HEAD; _ } -> () | _ -> Httpun.Body.Writer.write_string body text);
  Httpun.Body.Writer.close body;
  try log () with _ -> ()

(* gluten-lwt-unix 0.5.2 gives [`Closed] only for EPIPE and EBADF and raises
   any other write error (ECONNRESET), which stops the write loop without
   draining the writer, so pending flushes never settle and the socket is never
   closed. Its [close] also skips [Lwt_unix.close] when [shutdown] fails
   (ENOTCONN after a reset). *)
module Io = struct
  type socket = Lwt_unix.file_descr
  type addr = Unix.sockaddr

  let close socket =
    match Lwt_unix.state socket with
    | Lwt_unix.Closed -> Lwt.return_unit
    | Lwt_unix.Opened | Lwt_unix.Aborted _ ->
        (try Lwt_unix.shutdown socket Unix.SHUTDOWN_ALL with Unix.Unix_error _ -> ());
        Lwt_unix.close socket

  let read socket buffer ~off ~len =
    Lwt.catch
      (fun () -> Lwt.map (function 0 -> raise End_of_file | n -> n) (Lwt_bytes.read socket buffer off len))
      (fun e -> Lwt.bind (close socket) (fun () -> Lwt.fail e))

  let writev socket iovecs =
    let vectors = Lwt_unix.IO_vectors.create () in
    List.iter
      (fun { Faraday.buffer; off; len } -> Lwt_unix.IO_vectors.append_bigarray vectors buffer off len)
      iovecs;
    Lwt.catch
      (fun () -> Lwt.map (fun n -> `Ok n) (Lwt_unix.writev socket vectors))
      (function Unix.Unix_error _ -> Lwt.return `Closed | e -> Lwt.fail e)

  let shutdown_receive socket =
    if Lwt_unix.state socket = Lwt_unix.Opened then
      try Lwt_unix.shutdown socket Unix.SHUTDOWN_RECEIVE with Unix.Unix_error _ -> ()
end

module Server = Gluten_lwt.Server (Io)

let config = { Httpun.Config.default with read_buffer_size = 0x4000 }

let connection (handler : request_handler) client socket =
  Server.create_upgradable_connection_handler ~read_buffer_size:config.read_buffer_size
    ~protocol:(module Httpun.Server_connection)
    ~create_protocol:(Httpun.Server_connection.create ~config ~error_handler:(error_handler client))
    ~request_handler:(fun client (r : reqd) -> try handler client r with e -> fail r e)
    client socket

let serve_client handler client fd =
  Lwt.catch
    (fun () ->
      Lwt_unix.setsockopt fd Unix.TCP_NODELAY true;
      connection handler client fd)
    (fun e ->
      (try Yuka.Console.error ("Yuka_httpun: connection of " ^ peer client ^ ": " ^ Printexc.to_string e)
       with _ -> ());
      Io.close fd)

let serve ~address ~stop ~listening handler =
  let socket = Lwt_unix.socket (Unix.domain_of_sockaddr address) Unix.SOCK_STREAM 0 in
  let rec accept failing =
    match Lwt.state stop with
    | Lwt.Return () -> Lwt.return_unit
    | Lwt.Fail e -> Lwt.fail e
    | Lwt.Sleep ->
        Lwt.bind
          (Lwt.pick
             [
               Lwt.map (fun () -> `Stop) (Lwt.protected stop);
               Lwt.catch
                 (fun () -> Lwt.map (fun c -> `Accepted c) (Lwt_unix.accept ~cloexec:true socket))
                 (function Unix.Unix_error (e, _, _) -> Lwt.return (`Failed e) | e -> Lwt.fail e);
             ])
          (function
            | `Stop -> Lwt.return_unit
            | `Accepted (fd, client) ->
                Lwt.async (fun () -> serve_client handler client fd);
                accept false
            | `Failed e ->
                if not failing then (
                  try Yuka.Console.error ("Yuka_httpun: accept failed, retrying: " ^ Unix.error_message e)
                  with _ -> ());
                Lwt.bind (Lwt.pick [ Lwt_unix.sleep 0.1; Lwt.protected stop ]) (fun () -> accept true))
  in
  Lwt.finalize
    (fun () ->
      Lwt_unix.setsockopt socket Unix.SO_REUSEADDR true;
      Lwt.bind (Lwt_unix.bind socket address) (fun () ->
          Lwt_unix.listen socket 1024;
          (match Lwt_unix.getsockname socket with Unix.ADDR_INET (_, port) -> listening port | Unix.ADDR_UNIX _ -> ());
          accept false))
    (fun () -> Lwt_unix.close socket)
