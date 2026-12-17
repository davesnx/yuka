let to_async p =
  let async, resolve, fail = Yuka.Async.make () in
  Lwt.on_any p resolve (fun e -> fail (Printexc.to_string e));
  async

let to_lwt async =
  let p, w = Lwt.wait () in
  Yuka.Async.on_result async (function
    | Ok v -> Lwt.wakeup w v
    | Error m -> Lwt.wakeup_exn w (Failure m));
  p

module Adapter = struct
  type request = Dream.request
  type reply = Dream.response

  let meth request : Yuka.Router.meth =
    match Dream.method_ request with
    | `GET -> `GET
    | `HEAD -> `HEAD
    | `POST -> `POST
    | `PUT -> `PUT
    | `PATCH -> `PATCH
    | `DELETE -> `DELETE
    | `OPTIONS -> `OPTIONS
    | `CONNECT -> `Other "CONNECT"
    | `TRACE -> `Other "TRACE"
    | `Method m -> `Other m

  let target = Dream.target
  let header = Dream.header
  let body request ~limit =
    let stream = Dream.body_stream request in
    let refuse () = Lwt.map (fun () -> None) (Dream.close stream) in
    let buffer = Buffer.create 1024 in
    let rec read () =
      Lwt.bind (Dream.read stream) (function
        | None -> Lwt.return_some (Buffer.contents buffer)
        | Some chunk ->
            Buffer.add_string buffer chunk;
            if Buffer.length buffer > limit then refuse () else read ())
    in
    match Dream.header request "Content-Length" with
    | Some length -> (
        match int_of_string_opt length with
        | Some n when n > limit -> to_async (refuse ())
        | _ -> to_async (read ()))
    | None -> to_async (read ())

  let without_session f request =
    match f request with v -> Some v | exception Failure m when m = "Missing session middleware" -> None

  let session = without_session Dream.session_id
  let csrf_token = without_session (fun request -> Dream.csrf_token request)

  let verify_csrf request token =
    to_async (Lwt.map (function `Ok -> true | _ -> false) (Dream.verify_csrf_token request token))

  let respond ({ status; headers; body } : Yuka.Server.response) =
    to_async
      (match body with
      | Yuka.Server.String text -> Dream.respond ~code:status ~headers text
      | Yuka.Server.Fixed { length; write } ->
          Dream.respond ~code:status ~headers (Yuka.Server.fixed_to_string ~length write)
      | Yuka.Server.Stream f ->
          Dream.stream ~code:status ~headers (fun stream ->
              to_lwt
                (f (fun text ->
                     to_async (Lwt.bind (Dream.write stream text) (fun () -> Dream.flush stream))))))

  let file request ~root ~path ~headers =
    to_async
      (Lwt.map
         (fun response ->
           (match Dream.status response with
           | `Not_Found -> Dream.set_header response "cache-control" "no-store"
           | _ ->
               List.iter (fun (name, _) -> Dream.drop_header response name) headers;
               List.iter (fun (name, value) -> Dream.add_header response name value) headers);
           response)
         (Dream.from_filesystem root path request))

  let exists ~root ~path =
    let file = Filename.concat root path in
    Sys.file_exists file && not (Sys.is_directory file)

  let upgrade _request run =
    to_async
      (Dream.websocket ~close:false (fun ws ->
           to_lwt
             (run
                (Yuka.Server.Live.connection
                   ~send:(fun text -> to_async (Dream.send ws text))
                   ~receive:(fun () -> to_async (Dream.receive ws))
                   ~close:(fun code ->
                     if code = 4408 || code = 1011 then Yuka.Async.return ()
                     else to_async (Dream.close_websocket ~code ws))))))

  let sleep seconds = to_async (Lwt_unix.sleep seconds)
end

module Cycle = Yuka.Server.Adapter.Make (Adapter)

module Fresh = Yuka.Server.Adapter.Make (struct
  include Adapter

  let exists ~root:_ ~path:_ = false
end)

let request r = match Cycle.backend_request r with None -> Fresh.backend_request r | found -> found

let dream_log = Dream.sub_log "yuka"

let log level message =
  match level with
  | `Error -> dream_log.error (fun k -> k "%s" message)
  | `Warn -> dream_log.warning (fun k -> k "%s" message)
  | `Info -> dream_log.info (fun k -> k "%s" message)
  | `Debug -> dream_log.debug (fun k -> k "%s" message)

let handler ?node config app =
  if Sys.unix then Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let config = Yuka.Server.Adapter.default_log log config in
  fun request -> to_lwt (Cycle.handler ?node config app request)

let rec make_dirs dir =
  if not (Sys.file_exists dir) then begin
    make_dirs (Filename.dirname dir);
    Sys.mkdir dir 0o755
  end

let write_file path text =
  make_dirs (Filename.dirname path);
  Out_channel.with_open_bin path (fun oc -> Out_channel.output_string oc text)

let rec copy source target =
  if Sys.is_directory source then
    Array.iter
      (fun name -> copy (Filename.concat source name) (Filename.concat target name))
      (Sys.readdir source)
  else write_file target (In_channel.with_open_bin source In_channel.input_all)

let is_html response =
  match Dream.header response "content-type" with
  | Some t -> String.starts_with ~prefix:"text/html" t
  | None -> false

let drain (r : Yuka.Server.response) =
  match r.body with
  | Yuka.Server.String text -> Yuka.Async.return text
  | Yuka.Server.Fixed { length; write } -> Yuka.Async.return (Yuka.Server.fixed_to_string ~length write)
  | Yuka.Server.Stream f ->
      let b = Buffer.create 4096 in
      Yuka.Async.map
        (fun () -> Buffer.contents b)
        (f (fun text ->
             Buffer.add_string b text;
             Yuka.Async.return ()))

let absolute path =
  let path = if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path else path in
  List.fold_left
    (fun acc part ->
      match (part, acc) with
      | ("" | "."), _ -> acc
      | "..", _ :: rest -> rest
      | "..", [] -> []
      | part, _ -> part :: acc)
    [] (String.split_on_char '/' path)
  |> List.rev

let rec inside ~dir path =
  match (dir, path) with
  | [], _ -> true
  | d :: dir, p :: path -> String.equal d p && inside ~dir path
  | _ :: _, [] -> false

let check_out out config =
  let target = absolute out in
  match List.find_opt (fun (_, dir) -> inside ~dir:(absolute dir) target) (Yuka.Server.Prerender.served_dirs config) with
  | Some (_, dir) -> Error (Printf.sprintf "Yuka_dream.prerender: out %S is inside the served directory %S" out dir)
  | None -> Ok ()

let write_pages ~sitemap ~out config app =
  let ( let* ) = Lwt.bind in
  let seen = Hashtbl.create 64 and queue = Queue.create () and pages = ref [] and written = ref [ "404.html" ] in
  let add path =
    if not (Hashtbl.mem seen path) then begin
      Hashtbl.add seen path ();
      Queue.add path queue
    end
  in
  let warn path fmt = Printf.eprintf ("yuka-dream prerender: %s " ^^ fmt ^^ "\n%!") path in
  let clash a b = String.starts_with ~prefix:(a ^ "/") b || String.starts_with ~prefix:(b ^ "/") a in
  let rec visit () =
    match Queue.take_opt queue with
    | None -> Lwt.return_unit
    | Some path -> (
        let* response = to_lwt (Fresh.handler config app (Dream.request ~method_:`GET ~target:(Yuka.Server.Prerender.target config path) "")) in
        let status = Dream.status_to_int (Dream.status response) in
        let* body = Dream.body response in
        let ok = status >= 200 && status < 300 in
        match Yuka.Server.Prerender.file path with
        | Some file when ok && List.exists (clash file) !written ->
            warn path "and another page need the same name for a file and a directory, not written";
            visit ()
        | Some file when ok ->
            write_file (Filename.concat out file) body;
            written := file :: !written;
            if is_html response then begin
              if file <> "404.html" then pages := path :: !pages;
              List.iter
                (fun link ->
                  match Yuka.Server.Prerender.path config link with
                  | Some link when (not (Hashtbl.mem seen link)) && Yuka.Server.Prerender.prerenderable config app link ->
                      add link
                  | _ -> ())
                (Yuka.Server.Prerender.links body)
            end;
            visit ()
        | None when ok ->
            warn path "answered %d but cannot be a file name, not written" status;
            visit ()
        | _ ->
            warn path "answered %d, not written" status;
            visit ())
  in
  List.iter add (Yuka.Server.Prerender.seeds app);
  let* () = visit () in
  let* page = to_lwt (Yuka.Server.Prerender.missing_page config app ~sleep:Adapter.sleep) in
  let* text = to_lwt (drain page) in
  write_file (Filename.concat out "404.html") text;
  List.iter (fun (path, css) -> write_file (Filename.concat out path) css) (Yuka.Server.Prerender.css_files config);
  List.iter
    (fun (prefix, dir) -> copy dir (Filename.concat out (String.sub prefix 1 (String.length prefix - 1))))
    (Yuka.Server.Prerender.served_dirs config);
  Option.iter
    (fun sitemap ->
      let file = Filename.concat out "sitemap.xml" in
      if List.mem "sitemap.xml" !written then warn "/sitemap.xml" "is a page of the app, no sitemap written"
      else if Sys.file_exists file && Sys.is_directory file then
        warn "/sitemap.xml" "is a directory, no sitemap written"
      else write_file file (sitemap (List.rev_map (Yuka.Server.Prerender.target config) !pages)))
    sitemap;
  Lwt.return_unit

let prerender ?site ~out config app =
  let config =
    Yuka.Server.Prerender.config ~sha256:(fun s -> Digestif.SHA256.(to_raw_string (digest_string s))) config
  in
  let sitemap =
    match site with
    | Some site -> Result.map Option.some (Yuka.Server.Prerender.sitemap ~site)
    | None -> Ok None
  in
  match Result.bind sitemap (fun sitemap -> Result.map (fun () -> sitemap) (check_out out config)) with
  | Error _ as e -> Lwt.return e
  | Ok sitemap -> Lwt.map Result.ok (write_pages ~sitemap ~out config app)
