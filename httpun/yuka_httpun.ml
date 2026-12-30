type request = { reqd : Wire.reqd; client : Unix.sockaddr }
type request_handler = Wire.request_handler

let meth r = Wire.meth r.reqd
let target r = Wire.target r.reqd
let header r name = Wire.header r.reqd name
let client r = r.client

let to_async p =
  let async, resolve, fail = Yuka.Async.make () in
  Lwt.on_any p resolve (fun e -> fail (Printexc.to_string e));
  async

let to_lwt async =
  let p, w = Lwt.wait () in
  Yuka.Async.on_result async (function Ok v -> Lwt.wakeup w v | Error m -> Lwt.wakeup_exn w (Failure m));
  p

type reply = Respond of Yuka.Server.response | File of { path : string; headers : (string * string) list }

let plain_headers = [ ("content-type", "text/plain; charset=utf-8"); ("cache-control", "no-store") ]
let plain status text = Yuka.Server.response ~status ~headers:plain_headers (Yuka.Server.String text)

let no_sessions () = failwith "Yuka_httpun: this handler has no sessions"

module Backend = struct
  type nonrec request = request
  type nonrec reply = reply

  let meth = meth
  let target = target
  let header = header
  let body r ~limit = Wire.body r.reqd ~limit
  let session _ = no_sessions ()
  let csrf_token _ = no_sessions ()
  let verify_csrf _ _ = Yuka.Async.return false
  let respond response = Yuka.Async.return (Respond response)
  let file _ ~root ~path ~headers = Yuka.Async.return (File { path = Filename.concat root path; headers })

  let exists ~root ~path =
    let file = Filename.concat root path in
    Sys.file_exists file && not (Sys.is_directory file)

  let upgrade _ _ = Yuka.Async.return (Respond (plain 501 "Not Implemented"))

  let sleep seconds =
    let slept, ok, _ = Yuka.Async.make () in
    Lwt.on_success (Lwt_unix.sleep seconds) (fun () ->
        try ok () with e -> Yuka.Console.error ("Yuka_httpun: after a sleep: " ^ Printexc.to_string e));
    slept
end

module Cycle = Yuka.Server.Adapter.Make (Backend)

let has name headers = List.exists (fun (n, _) -> String.lowercase_ascii n = name) headers
let without names headers = List.filter (fun (n, _) -> not (List.mem (String.lowercase_ascii n) names)) headers
let framing = [ "content-length"; "transfer-encoding" ]
let bodyless status = status < 200 || status = 204 || status = 304
let head request = Wire.meth request.reqd = `HEAD
let sends_body request status = not (head request || bodyless status)

let content_type path =
  match Magic_mime.lookup path with "text/html" -> "text/html; charset=utf-8" | t -> t

let chunk_size = 65536

let open_file path =
  Lwt.catch
    (fun () ->
      Lwt.bind (Lwt_unix.openfile path [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0) (fun fd ->
          Lwt.try_bind
            (fun () -> Lwt_unix.fstat fd)
            (fun stat ->
              if stat.Unix.st_kind = Unix.S_REG then Lwt.return_some (fd, stat.Unix.st_size)
              else Lwt.map (fun () -> None) (Lwt_unix.close fd))
            (fun e -> Lwt.bind (Lwt_unix.close fd) (fun () -> Lwt.fail e))))
    (function Unix.Unix_error _ -> Lwt.return_none | e -> Lwt.fail e)

let respond_string request status headers text =
  if head request then Wire.respond_string request.reqd ~status ~headers ""
  else if bodyless status then Wire.respond_string request.reqd ~status ~headers:(without framing headers) ""
  else
    Wire.respond_string request.reqd ~status
      ~headers:(without framing headers @ [ ("content-length", string_of_int (String.length text)) ])
      text

let stream_framing request headers =
  if Wire.http_1_0 request.reqd then headers @ [ ("connection", "close") ]
  else headers @ [ ("transfer-encoding", "chunked") ]

let stream_headers request status headers =
  if head request then
    if has "content-length" headers || has "transfer-encoding" headers then headers else stream_framing request headers
  else if bodyless status then without framing headers
  else stream_framing request (without framing headers)

let failure log request what = function
  | Failure m when m = Wire.client_closed -> log `Debug ("Yuka_httpun: " ^ Wire.target request.reqd ^ ": " ^ m)
  | e -> log `Error ("Yuka_httpun: " ^ what ^ " of " ^ Wire.target request.reqd ^ " failed: " ^ Printexc.to_string e)

let send_file log request ~path ~headers =
  Lwt.catch
    (fun () ->
      Lwt.bind (open_file path) (function
        | None ->
            respond_string request 404 plain_headers "Not Found";
            Lwt.return_unit
        | Some (fd, size) ->
            let headers =
              (if has "content-type" headers then [] else [ ("content-type", content_type path) ])
              @ without framing headers
              @ [ ("content-length", string_of_int size) ]
            in
            let writer = Wire.respond_stream request.reqd ~status:200 ~headers in
            let buffer = Lwt_bytes.create chunk_size in
            let rec copy left =
              if left = 0 then Lwt.return_unit
              else
                Lwt.bind (Lwt_bytes.read fd buffer 0 (min chunk_size left)) (function
                  | 0 -> Lwt.fail (Failure (Printf.sprintf "%s ended %d bytes before its size" path left))
                  | n ->
                      Wire.write_bigstring writer buffer ~len:n;
                      Lwt.bind (to_lwt (Wire.flush writer)) (fun () -> copy (left - n)))
            in
            Lwt.finalize (fun () -> Lwt.map (fun () -> Wire.close writer) (copy size)) (fun () -> Lwt_unix.close fd)))
    (fun e ->
      failure log request "the file answer" e;
      Wire.fail request.reqd e;
      Lwt.return_unit)

let send log request reply =
  Wire.drop_body request.reqd;
  match reply with
  | Respond { status; headers; body = Yuka.Server.String text } -> respond_string request status headers text
  | Respond { status; headers; body = Yuka.Server.Stream produce } ->
      let writer = Wire.respond_stream request.reqd ~status ~headers:(stream_headers request status headers) in
      let write =
        if sends_body request status then fun text ->
          Wire.write_string writer text;
          Wire.flush writer
        else fun _ -> Yuka.Async.return ()
      in
      let written = try produce write with e -> Yuka.Async.failed (Printexc.to_string e) in
      Yuka.Async.on_result written (function
        | Ok () -> Wire.close writer
        | Error m ->
            failure log request "the stream" (Failure m);
            Wire.fail request.reqd (Failure m))
  | File { path; headers } -> Lwt.async (fun () -> send_file log request ~path ~headers)

let handler ?node config app : request_handler =
  let log level message = try Yuka.Server.Adapter.log config level message with _ -> () in
  fun client reqd ->
    let request = { reqd; client } in
    match Wire.framing_error reqd with
    | Some reason ->
        log `Warn ("Yuka_httpun: refused " ^ reason ^ " from " ^ Wire.peer client);
        Wire.drop_body reqd;
        respond_string request 400 (("connection", "close") :: plain_headers) "Bad Request"
    | None -> (
        match Cycle.handler ?node config app request with
        | exception e -> Wire.fail reqd e
        | answer ->
            Yuka.Async.on_result answer (fun result ->
                if not (Wire.failed reqd) then
                  match result with
                  | Ok reply -> ( try send log request reply with e -> Wire.fail reqd e)
                  | Error m -> Wire.fail reqd (Failure m)))

let error_handler = Wire.error_handler
let connection = Wire.connection

let serve ?(interface = "127.0.0.1") ?(stop = fst (Lwt.wait ())) ?(listening = ignore) ~port handler =
  let address =
    match Unix.inet_addr_of_string interface with
    | address -> address
    | exception Failure _ -> invalid_arg (Printf.sprintf "Yuka_httpun.serve: %S is not an IP address" interface)
  in
  if port < 0 || port > 65535 then invalid_arg (Printf.sprintf "Yuka_httpun.serve: port %d is not in 0-65535" port);
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  Wire.serve ~address:(Unix.ADDR_INET (address, port)) ~stop ~listening handler

let run ?interface ?(port = 8080) handler =
  let stop, stopping = Lwt.wait () in
  let quit _ = if Lwt.is_sleeping stop then Lwt.wakeup_later stopping () in
  let signals = List.map (fun signal -> Lwt_unix.on_signal signal quit) [ Sys.sigint; Sys.sigterm ] in
  Fun.protect
    ~finally:(fun () -> List.iter Lwt_unix.disable_signal_handler signals)
    (fun () -> Lwt_main.run (serve ?interface ~stop ~port handler))

let tree_digest dir =
  let rec files rel =
    let path = if rel = "" then dir else Filename.concat dir rel in
    if Sys.is_directory path then
      Sys.readdir path |> Array.to_list |> List.sort compare
      |> List.concat_map (fun name -> files (if rel = "" then name else Filename.concat rel name))
    else [ rel ^ "\000" ^ Digest.to_hex (Digest.file path) ]
  in
  Digest.to_hex (Digest.string (String.concat "\n" (files "")))
