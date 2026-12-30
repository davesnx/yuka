let ( let* ) = Lwt.bind

let contains text part =
  let n = String.length part in
  let rec at i = i + n <= String.length text && (String.sub text i n = part || at (i + 1)) in
  at 0

let check_true msg b = Alcotest.(check bool) msg true b
let bound = 30.

let bounded what p =
  Lwt.pick
    [
      p;
      Lwt.bind (Lwt_unix.sleep bound) (fun () -> Lwt.fail (Failure (Printf.sprintf "%s: nothing after %.0f s" what bound)));
    ]

let rec wait_for what f = if f () then Lwt.return_unit else Lwt.bind (Lwt_unix.sleep 0.01) (fun () -> wait_for what f)
let wait_for what f = bounded what (wait_for what f)

let write_all fd text =
  let rec from off =
    if off = String.length text then Lwt.return_unit
    else Lwt.bind (Lwt_unix.write_string fd text off (String.length text - off)) (fun n -> from (off + n))
  in
  Lwt.catch (fun () -> from 0) (function
    | Unix.Unix_error ((Unix.EPIPE | Unix.ECONNRESET), _, _) -> Lwt.return_unit
    | e -> Lwt.fail e)

let read_all fd =
  let buffer = Buffer.create 4096 and chunk = Bytes.create 65536 in
  let rec next () =
    Lwt.bind (Lwt_unix.read fd chunk 0 (Bytes.length chunk)) (function
      | 0 -> Lwt.return (Buffer.contents buffer)
      | n ->
          Buffer.add_subbytes buffer chunk 0 n;
          next ())
  in
  Lwt.catch next (function
    | Unix.Unix_error (Unix.ECONNRESET, _, _) -> Lwt.return (Buffer.contents buffer)
    | e -> Lwt.fail e)

let pair handler =
  let client, server = Lwt_unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  (client, Yuka_httpun.connection handler (Unix.ADDR_UNIX "") server)

let read_until fd buffer part =
  let chunk = Bytes.create 65536 in
  let rec next () =
    if contains (Buffer.contents buffer) part then Lwt.return_unit
    else
      Lwt.bind (Lwt_unix.read fd chunk 0 (Bytes.length chunk)) (function
        | 0 -> Lwt.fail (Failure (Printf.sprintf "the connection ended before %S: %S" part (Buffer.contents buffer)))
        | n ->
            Buffer.add_subbytes buffer chunk 0 n;
            next ())
  in
  bounded ("waiting for " ^ part) (next ())

let read_at_least fd n =
  let chunk = Bytes.create 65536 in
  let rec next got =
    if got >= n then Lwt.return_unit
    else
      Lwt.bind (Lwt_unix.read fd chunk 0 (Bytes.length chunk)) (function
        | 0 -> Lwt.fail (Failure "the connection ended")
        | k -> next (got + k))
  in
  bounded "the first bytes" (next 0)

let open_fds () = Array.length (Sys.readdir "/dev/fd")

let exchange ?(ended = true) handler text =
  let client, served = pair handler in
  let sent = write_all client text in
  let* output = bounded "the answer" (read_all client) in
  let* () = bounded "the request" sent in
  let* () = if ended then bounded "the end of the connection" served else Lwt.return_unit in
  let* () = Lwt_unix.close client in
  Lwt.return output

type response = { status : int; headers : (string * string) list; body : string }

let header name r = List.assoc_opt name r.headers
let headers name r = List.filter_map (fun (n, v) -> if n = name then Some v else None) r.headers

let find text part from =
  let n = String.length part in
  let rec at i = if i + n > String.length text then None else if String.sub text i n = part then Some i else at (i + 1) in
  at from

let dechunk text pos =
  let rec chunks pos acc =
    match find text "\r\n" pos with
    | None -> Alcotest.failf "no chunk size at %d in %S" pos text
    | Some eol ->
        let size = int_of_string ("0x" ^ String.sub text pos (eol - pos)) in
        if size = 0 then begin
          Alcotest.(check string) "the end of the chunks" "\r\n" (String.sub text (eol + 2) 2);
          (String.concat "" (List.rev acc), eol + 4)
        end
        else chunks (eol + 2 + size + 2) (String.sub text (eol + 2) size :: acc)
  in
  chunks pos []

let parse_one ~head text pos =
  match find text "\r\n\r\n" pos with
  | None -> Alcotest.failf "no response head at %d in %S" pos text
  | Some stop -> (
      let lines =
        String.split_on_char '\n' (String.sub text pos (stop - pos))
        |> List.map (fun l -> if String.ends_with ~suffix:"\r" l then String.sub l 0 (String.length l - 1) else l)
      in
      let status_line, header_lines = (List.hd lines, List.tl lines) in
      if not (String.starts_with ~prefix:"HTTP/1.1 " status_line) then
        Alcotest.failf "not a status line at %d: %S" pos status_line;
      let status = int_of_string (String.sub status_line 9 3) in
      let headers =
        List.map
          (fun line ->
            let colon = String.index line ':' in
            ( String.lowercase_ascii (String.sub line 0 colon),
              String.trim (String.sub line (colon + 1) (String.length line - colon - 1)) ))
          header_lines
      in
      let start = stop + 4 in
      let r = { status; headers; body = "" } in
      if head || status < 200 || status = 204 || status = 304 then (r, start)
      else
        match (List.assoc_opt "transfer-encoding" headers, List.assoc_opt "content-length" headers) with
        | Some "chunked", _ ->
            let body, next = dechunk text start in
            ({ r with body }, next)
        | None, Some n ->
            let n = int_of_string n in
            ({ r with body = String.sub text start n }, start + n)
        | _ -> ({ r with body = String.sub text start (String.length text - start) }, String.length text))

let responses ~heads text =
  let rec go pos heads acc =
    match heads with
    | [] ->
        if pos <> String.length text then
          Alcotest.failf "bytes after the last response: %S" (String.sub text pos (String.length text - pos));
        List.rev acc
    | head :: heads ->
        let r, next = parse_one ~head text pos in
        go next heads (r :: acc)
  in
  go 0 heads []

let request_text ?(meth = "GET") ?(version = "HTTP/1.1") ?(headers = []) ?(body = "") target =
  String.concat ""
    ((meth ^ " " ^ target ^ " " ^ version ^ "\r\n") :: List.map (fun (n, v) -> n ^ ": " ^ v ^ "\r\n") headers)
  ^ "\r\n" ^ body

let chunked body = Printf.sprintf "%x\r\n%s\r\n0\r\n\r\n" (String.length body) body

let call ?(meth = "GET") ?(headers = []) ?(body = "") ?length ?(chunks = false) ?framing handler target =
  let framing, body =
    match (framing, length, chunks) with
    | Some framing, _, _ -> (framing, body)
    | None, _, true -> ([ ("Transfer-Encoding", "chunked") ], chunked body)
    | None, Some n, false -> ([ ("Content-Length", string_of_int n) ], body)
    | None, None, false -> ((if body = "" then [] else [ ("Content-Length", string_of_int (String.length body)) ]), body)
  in
  let host = if List.mem_assoc "Host" headers then [] else [ ("Host", "app.test") ] in
  let text = request_text ~meth ~headers:(host @ headers @ framing @ [ ("Connection", "close") ]) ~body target in
  match responses ~heads:[ meth = "HEAD" ] (Lwt_main.run (exchange handler text)) with
  | [ r ] -> r
  | _ -> assert false

let same_origin = [ ("Origin", "http://app.test"); ("Host", "app.test") ]

let static =
  let dir = Filename.temp_dir "yuka_static" "" in
  let write name text = Out_channel.with_open_bin (Filename.concat dir name) (fun oc -> output_string oc text) in
  write "s.css" "body{}";
  write "a.js" "export {}";
  write "c.html" "<p>c</p>";
  write "big.bin" (String.init (200 * 1024) (fun i -> Char.chr ((i * 7 + i / 251) land 255)));
  dir

let config = Yuka.Server.config ~public:[ ("/static", static) ] ()
let make config = Yuka_httpun.handler config Yuka_routes.app

let with_stderr f =
  let file = Filename.temp_file "yuka_stderr" "" in
  let saved = Unix.dup Unix.stderr in
  let fd = Unix.openfile file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600 in
  Unix.dup2 fd Unix.stderr;
  Fun.protect
    ~finally:(fun () ->
      Unix.dup2 saved Unix.stderr;
      Unix.close saved;
      Unix.close fd)
    f;
  In_channel.with_open_bin file In_channel.input_all

let serve () =
  let out = Filename.temp_dir "yuka_out" "" in
  Sys.mkdir (Filename.concat out "docs") 0o755;
  Out_channel.with_open_bin (Filename.concat out "docs/index.html") (fun oc -> output_string oc "from disk");
  let handler = make (Yuka.Server.config ~prerendered:out ()) in
  let r = call handler "/docs" in
  Alcotest.(check string) "file" "from disk" r.body;
  Alcotest.(check (option string)) "rule header" (Some "test") (header "x-site" r);
  Alcotest.(check (list string)) "a repeated rule header, both values" [ "a"; "b" ] (headers "x-twice" r);
  Alcotest.(check (option string)) "type" (Some "text/html; charset=utf-8") (header "content-type" r);
  Alcotest.(check (option string)) "length" (Some "9") (header "content-length" r);
  check_true "a query renders" (contains (call handler "/docs?x=1").body "<p>docs</p>");
  check_true "not prerendered" (contains (call handler "/secret").body "secret");
  let r = call handler "/post/nope" in
  Alcotest.(check int) "missing file renders" 404 r.status;
  check_true "not found" (contains r.body "missing /post/nope")

let head () =
  let handler = make config in
  List.iter
    (fun target ->
      let get = call handler target and head = call ~meth:"HEAD" handler target in
      Alcotest.(check (pair int int)) (target ^ ": status of GET and HEAD") (200, 200) (get.status, head.status);
      Alcotest.(check string) (target ^ ": no body") "" head.body;
      List.iter
        (fun name -> Alcotest.(check (option string)) (target ^ ": " ^ name) (header name get) (header name head))
        (if target = "/static/s.css" then [ "transfer-encoding" ] else [ "transfer-encoding"; "content-type" ]);
      match header "content-length" head with
      | None -> ()
      | length -> Alcotest.(check (option string)) (target ^ ": a length is the GET length") (header "content-length" get) length)
    [ "/feed.xml"; "/docs"; "/slow"; "/static/s.css" ];
  Alcotest.(check (option string)) "a string answer has its length" (Some "6")
    (header "content-length" (call ~meth:"HEAD" handler "/feed.xml"))

let one_connection () =
  let handler = make config in
  let run text heads = responses ~heads (Lwt_main.run (exchange handler text)) in
  (match
     run "HEAD /slow HTTP/1.1\r\nHost: x\r\n\r\nGET /docs HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n"
       [ true; false ]
   with
  | [ h; g ] ->
      Alcotest.(check (pair int int)) "HEAD then GET" (200, 200) (h.status, g.status);
      Alcotest.(check (option string)) "the HEAD of a stream" (Some "chunked") (header "transfer-encoding" h);
      check_true "the GET body" (contains g.body "<p>docs</p>")
  | _ -> assert false);
  match
    run "GET /docs HTTP/1.1\r\nHost: x\r\n\r\nGET /feed.xml HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n"
      [ false; false ]
  with
  | [ a; b ] ->
      check_true "the first GET" (a.status = 200 && contains a.body "<p>docs</p>");
      Alcotest.(check (pair int string)) "the second GET" (200, "<rss/>") (b.status, b.body)
  | _ -> assert false

let patch () =
  let r = call ~meth:"PATCH" ~headers:same_origin (make config) "/patched" in
  Alcotest.(check (pair int string)) "a PATCH endpoint" (200, "patched") (r.status, r.body)

let echo = Yuka.Action.mutation ~name:"echo" ~input:Yuka.Codec.string ~output:Yuka.Codec.int
let () = Yuka.Server.Action.make echo (fun _ s -> Yuka.Async.return (String.length s))
let quoted size = "\"" ^ String.make (size - 2) 'x' ^ "\""

let body_limit () =
  let handler = make config in
  let post ?length ?chunks body =
    let r =
      call ~meth:"POST" ~headers:(("Content-Type", "application/json") :: same_origin) ?length ?chunks ~body handler
        "/_yuka/action/echo"
    in
    (r.status, r.body)
  in
  Alcotest.(check int) "at the limit" 200 (fst (post ~chunks:true (quoted 1_048_576)));
  Alcotest.(check (pair int string)) "over the limit"
    (413, {|{"error":"request too large"}|})
    (post ~chunks:true (quoted 1_048_577));
  Alcotest.(check int) "a declared length over the limit is refused before reading" 413
    (fst (post ~length:2_000_000 (quoted 4)));
  Alcotest.(check (pair int string)) "a small declared length" (200, {|{"ok":2}|}) (post ~length:4 (quoted 4))

let smuggled = request_text ~headers:[ ("Host", "app.test") ] "/docs"

let refused_body_framing () =
  let output =
    Lwt_main.run
      (exchange (make config)
         (request_text ~meth:"POST"
            ~headers:
              (same_origin
              @ [ ("Content-Type", "text/plain"); ("Content-Length", string_of_int (String.length smuggled)) ])
            ~body:smuggled "/_yuka/action/echo"
         ^ request_text ~headers:[ ("Host", "app.test"); ("Connection", "close") ] "/feed.xml"))
  in
  match responses ~heads:[ false; false ] output with
  | [ refused; next ] ->
      Alcotest.(check int) "refused before reading" 415 refused.status;
      Alcotest.(check (pair int string)) "the next request" (200, "<rss/>") (next.status, next.body)
  | _ -> assert false

let unread_body () =
  let closed = ref None in
  let answered, answer = Lwt.wait () in
  let inner = make config in
  let handler client (reqd : Httpun.Reqd.t Gluten.reqd) =
    inner client reqd;
    Lwt.async (fun () ->
        let* () = wait_for "the answer" (fun () -> Httpun.Reqd.response reqd.reqd <> None) in
        closed := Some (Httpun.Body.Reader.is_closed (Httpun.Reqd.request_body reqd.reqd));
        Lwt.wakeup answer ();
        Lwt.return_unit)
  in
  let output =
    Lwt_main.run
      (let client, _ = pair handler in
       let* () =
         write_all client
           (request_text ~meth:"POST"
              ~headers:(same_origin @ [ ("Content-Type", "text/plain"); ("Content-Length", "2000000") ])
              ~body:smuggled "/_yuka/action/echo")
       in
       let* () = bounded "the answer" answered in
       Lwt_unix.shutdown client Unix.SHUTDOWN_SEND;
       let* output = bounded "the end of the connection" (read_all client) in
       let* () = Lwt_unix.close client in
       Lwt.return output)
  in
  Alcotest.(check (option bool)) "the unread body is closed when the answer starts" (Some true) !closed;
  match responses ~heads:[ false ] output with
  | [ r ] -> Alcotest.(check int) "only the 415" 415 r.status
  | _ -> assert false

let streamed () =
  let gate, open_gate, _ = Yuka.Async.make () in
  App.gate := gate;
  let shell, output =
    Lwt_main.run
      (let client, served = pair (make config) in
       let* () = write_all client "GET /gated HTTP/1.1\r\nHost: app.test\r\nConnection: close\r\n\r\n" in
       let seen = Buffer.create 4096 in
       let* () = read_until client seen "loading" in
       let shell = Buffer.contents seen in
       open_gate ();
       let* rest = bounded "the rest" (read_all client) in
       let* () = bounded "the end of the connection" served in
       let* () = Lwt_unix.close client in
       Lwt.return (shell, shell ^ rest))
  in
  check_true "the shell arrives before the await settles" (not (contains shell "gated data"));
  match responses ~heads:[ false ] output with
  | [ r ] ->
      Alcotest.(check int) "status" 200 r.status;
      Alcotest.(check (option string)) "chunked" (Some "chunked") (header "transfer-encoding" r);
      check_true "the shell" (contains r.body "before");
      check_true "the fill" (contains r.body "<p>gated data</p>");
      check_true "the end" (String.ends_with ~suffix:"</body></html>" r.body)
  | _ -> assert false

let http_1_0 () =
  let output =
    Lwt_main.run (exchange (make config) (request_text ~version:"HTTP/1.0" ~headers:[ ("Host", "app.test") ] "/slow"))
  in
  match responses ~heads:[ false ] output with
  | [ r ] ->
      Alcotest.(check int) "status" 200 r.status;
      Alcotest.(check (option string)) "not chunked" None (header "transfer-encoding" r);
      Alcotest.(check (option string)) "closed" (Some "close") (header "connection" r);
      check_true "the fill" (contains r.body "<p>slow data</p>");
      check_true "the end" (String.ends_with ~suffix:"</body></html>" r.body)
  | _ -> assert false

let timeout () =
  let r = call (make (Yuka.Server.config ~timeout:0.05 ())) "/stuck" in
  Alcotest.(check int) "status" 200 r.status;
  check_true "the failed fill after the timeout" (contains r.body "failed");
  check_true "the end" (contains r.body "</body></html>")

let files () =
  let handler = make config in
  let r = call handler "/static/s.css" in
  Alcotest.(check (pair int string)) "the file" (200, "body{}") (r.status, r.body);
  let r = call handler "/static/none.css" in
  Alcotest.(check (pair int (option string))) "a missing file" (404, Some "no-store") (r.status, header "cache-control" r);
  let r = call handler "/static/big.bin" in
  let big = In_channel.with_open_bin (Filename.concat static "big.bin") In_channel.input_all in
  Alcotest.(check int) "200 KiB" 204_800 (String.length big);
  Alcotest.(check (option string)) "its length" (Some "204800") (header "content-length" r);
  check_true "the whole file" (r.status = 200 && r.body = big);
  List.iter
    (fun (file, t) ->
      Alcotest.(check (option string)) file (Some t) (header "content-type" (call handler ("/static/" ^ file))))
    [
      ("a.js", "application/javascript");
      ("s.css", "text/css");
      ("c.html", "text/html; charset=utf-8");
      ("big.bin", "application/octet-stream");
    ]

let dev_env_ignored () =
  Unix.putenv "YUKA_DEV" "1";
  let config = Fun.protect ~finally:(fun () -> Unix.putenv "YUKA_DEV" "") (fun () -> Yuka.Server.config ()) in
  let handler = make config in
  let index = (call handler "/").body in
  check_true "a page" (contains index "<title>Home</title>");
  check_true "no dev script" (not (contains index "EventSource"));
  Alcotest.(check int) "no dev events" 404 (call handler "/_yuka/dev").status

let log () =
  let output = with_stderr (fun () -> ignore (call (make (Yuka.Server.config ())) "/warned")) in
  check_true ("the default sink: " ^ output) (contains output "yuka: warn warned page");
  let kept = ref [] in
  let output =
    with_stderr (fun () ->
        ignore (call (make (Yuka.Server.config ~log:(fun _ m -> kept := m :: !kept) ())) "/warned"))
  in
  Alcotest.(check (list string)) "a config log is kept" [ "warned page" ] !kept;
  check_true "not on stderr" (not (contains output "warned page"))

let leave_ticks handler =
  let left, leave, _ = Yuka.Async.make () in
  App.client_left := left;
  App.second_write := None;
  Lwt_main.run
    (let client, _ = pair handler in
     let* () = write_all client "GET /ticks HTTP/1.1\r\nHost: app.test\r\n\r\n" in
     let* () = read_until client (Buffer.create 256) "first" in
     let* () = Lwt_unix.close client in
     leave ();
     wait_for "the second write" (fun () -> !App.second_write <> None))

let client_leaves () =
  leave_ticks (make config);
  match !App.second_write with
  | Some (Error _) -> ()
  | Some (Ok ()) -> Alcotest.fail "the write after the client left succeeded"
  | None -> assert false

let error_handler () =
  let bad = Lwt_main.run (exchange (make config) "GET / HTTP/1.1\r\nbad header\r\n\r\n") in
  (match responses ~heads:[ false ] bad with
  | [ r ] ->
      Alcotest.(check (pair int string)) "not HTTP" (400, "Bad Request") (r.status, r.body);
      Alcotest.(check (option string)) "closed" (Some "close") (header "connection" r)
  | _ -> assert false);
  let secret = "secret detail 4711" in
  let output = ref "" in
  let log =
    with_stderr (fun () ->
        output :=
          Lwt_main.run (exchange (fun _ _ -> failwith secret) "GET / HTTP/1.1\r\nHost: app.test\r\n\r\n"))
  in
  (match responses ~heads:[ false ] !output with
  | [ r ] ->
      Alcotest.(check (pair int string)) "a leaked exception" (500, "Internal Server Error") (r.status, r.body);
      Alcotest.(check (option string)) "closed" (Some "close") (header "connection" r)
  | _ -> assert false);
  check_true "no exception text sent" (not (contains !output secret));
  check_true ("the exception in the log: " ^ log) (contains log secret)

let serve_port_0 () =
  Lwt_main.run
    (let stop, stopping = Lwt.wait () and ready, listening = Lwt.wait () in
     let server = Yuka_httpun.serve ~stop ~listening:(Lwt.wakeup listening) ~port:0 (make config) in
     let* port = bounded "listening" ready in
     check_true "a real port" (port > 0);
     let address = Unix.ADDR_INET (Unix.inet_addr_loopback, port) in
     let socket = Lwt_unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
     let* () = bounded "connect" (Lwt_unix.connect socket address) in
     let* () = write_all socket "GET /feed.xml HTTP/1.1\r\nHost: app.test\r\nConnection: close\r\n\r\n" in
     let* output = bounded "the answer" (read_all socket) in
     let* () = Lwt_unix.close socket in
     (match responses ~heads:[ false ] output with
     | [ r ] -> Alcotest.(check (pair int string)) "over TCP" (200, "<rss/>") (r.status, r.body)
     | _ -> assert false);
     Lwt.wakeup stopping ();
     let* () = bounded "the end of serve" server in
     let socket = Lwt_unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
     let* refused =
       Lwt.catch
         (fun () -> Lwt.map (fun () -> false) (bounded "connect" (Lwt_unix.connect socket address)))
         (function Unix.Unix_error (Unix.ECONNREFUSED, _, _) -> Lwt.return true | e -> Lwt.fail e)
     in
     let* () = Lwt_unix.close socket in
     check_true "stop closes the listening socket" refused;
     Lwt.return_unit)

let with_server ?(handler = make config) f =
  Lwt_main.run
    (let stop, stopping = Lwt.wait () and ready, listening = Lwt.wait () in
     let server = Yuka_httpun.serve ~stop ~listening:(Lwt.wakeup listening) ~port:0 handler in
     let* port = bounded "listening" ready in
     Lwt.finalize
       (fun () -> f port)
       (fun () ->
         Lwt.wakeup stopping ();
         bounded "the end of serve" server))

let connect port =
  let socket = Lwt_unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  let* () = bounded "connect" (Lwt_unix.connect socket (Unix.ADDR_INET (Unix.inet_addr_loopback, port))) in
  Lwt.return socket

let reset socket =
  Lwt_unix.setsockopt_optint socket Unix.SO_LINGER (Some 0);
  Lwt_unix.close socket

let get_over_tcp port target =
  let* socket = connect port in
  let* () = write_all socket ("GET " ^ target ^ " HTTP/1.1\r\nHost: app.test\r\nConnection: close\r\n\r\n") in
  let* output = bounded "the answer" (read_all socket) in
  let* () = Lwt_unix.close socket in
  Lwt.return output

let reset_mid_answer () =
  let dir = Filename.temp_dir "yuka_huge" "" in
  Out_channel.with_open_bin (Filename.concat dir "huge.bin") (fun oc -> output_string oc (String.make (16 * 1024 * 1024) 'h'));
  let handler = make (Yuka.Server.config ~public:[ ("/huge", dir) ] ()) in
  App.flood_result := None;
  with_server ~handler (fun port ->
      let baseline = open_fds () in
      let reset_after target =
        let* socket = connect port in
        let* () = write_all socket ("GET " ^ target ^ " HTTP/1.1\r\nHost: app.test\r\n\r\n") in
        let* () = read_at_least socket 65536 in
        reset socket
      in
      let* () = reset_after "/huge/huge.bin" in
      let* () = reset_after "/flood" in
      let* () = wait_for "the stream producer sees the failed write" (fun () -> !App.flood_result <> None) in
      let* () = wait_for "the file and the sockets are closed" (fun () -> open_fds () <= baseline) in
      let* output = get_over_tcp port "/feed.xml" in
      check_true "still answers" (String.starts_with ~prefix:"HTTP/1.1 200" output);
      Lwt.return_unit)

let client_closes_first () =
  with_server (fun port ->
      let baseline = open_fds () in
      let rec many n =
        if n = 0 then Lwt.return_unit
        else
          let* socket = connect port in
          let* () =
            if n mod 2 = 0 then
              let* () = write_all socket "GET /feed.xml HTTP/1.1\r\nHost: app.test\r\n\r\n" in
              read_until socket (Buffer.create 256) "<rss/>"
            else Lwt.return_unit
          in
          let* () = Lwt_unix.close socket in
          many (n - 1)
      in
      let* () = many 100 in
      let* () = wait_for "the server closes the sockets" (fun () -> open_fds () <= baseline) in
      let* output = get_over_tcp port "/feed.xml" in
      check_true "still answers" (String.starts_with ~prefix:"HTTP/1.1 200" output);
      Lwt.return_unit)

let emfile_child () =
  let ok =
    Lwt_main.run
      (let ready, listening = Lwt.wait () in
       let _server = Yuka_httpun.serve ~listening:(Lwt.wakeup listening) ~port:0 (make config) in
       let* port = bounded "listening" ready in
       let rec fill acc =
         match Unix.openfile "/dev/null" [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0 with
         | fd -> fill (fd :: acc)
         | exception Unix.Unix_error (Unix.EMFILE, _, _) -> acc
       in
       let spare = fill [] in
       Unix.close (List.hd spare);
       let* socket = connect port in
       let* () = Lwt_unix.sleep 0.5 in
       List.iter Unix.close (List.tl spare);
       let* () = write_all socket "GET /feed.xml HTTP/1.1\r\nHost: app.test\r\nConnection: close\r\n\r\n" in
       let* output = bounded "the answer" (read_all socket) in
       Lwt.return (String.starts_with ~prefix:"HTTP/1.1 200" output))
  in
  exit (if ok then 0 else 1)

let out_of_descriptors () =
  let pid =
    Unix.create_process "/bin/sh"
      [| "/bin/sh"; "-c"; "ulimit -n 64 && exec \"$0\" emfile-child"; Sys.executable_name |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  let deadline = Unix.gettimeofday () +. bound in
  let rec wait () =
    match Unix.waitpid [ Unix.WNOHANG ] pid with
    | 0, _ when Unix.gettimeofday () < deadline ->
        Unix.sleepf 0.05;
        wait ()
    | 0, _ ->
        Unix.kill pid Sys.sigkill;
        ignore (Unix.waitpid [] pid);
        Alcotest.fail "the server process did not answer"
    | _, status -> status
  in
  match wait () with
  | Unix.WEXITED 0 -> ()
  | Unix.WEXITED n -> Alcotest.failf "the server process exited with %d" n
  | Unix.WSIGNALED n | Unix.WSTOPPED n -> Alcotest.failf "the server process got signal %d" n

exception Stop_failed

let serve_failures () =
  Lwt_main.run
    (let taken = Lwt_unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
     let* () = Lwt_unix.bind taken (Unix.ADDR_INET (Unix.inet_addr_loopback, 0)) in
     Lwt_unix.listen taken 1;
     let port = match Lwt_unix.getsockname taken with Unix.ADDR_INET (_, p) -> p | _ -> assert false in
     let before = open_fds () in
     let* result =
       Lwt.catch
         (fun () -> Lwt.map (fun () -> None) (bounded "serve" (Yuka_httpun.serve ~port (make config))))
         (fun e -> Lwt.return (Some e))
     in
     (match result with
     | Some (Unix.Unix_error (Unix.EADDRINUSE, _, _)) -> ()
     | Some e -> Alcotest.failf "serve on a taken port: %s" (Printexc.to_string e)
     | None -> Alcotest.fail "serve on a taken port returned");
     Alcotest.(check int) "a port in use leaves no descriptor" before (open_fds ());
     let* () = Lwt_unix.close taken in
     let before = open_fds () in
     let ready, listening = Lwt.wait () in
     let* result =
       Lwt.catch
         (fun () ->
           Lwt.map
             (fun () -> None)
             (bounded "serve"
                (Yuka_httpun.serve ~stop:(Lwt.fail Stop_failed) ~listening:(Lwt.wakeup listening) ~port:0
                   (make config))))
         (fun e -> Lwt.return (Some e))
     in
     (match result with
     | Some Stop_failed -> ()
     | Some e -> Alcotest.failf "a failed stop: %s" (Printexc.to_string e)
     | None -> Alcotest.fail "a failed stop: serve returned");
     let* port = ready in
     let socket = Lwt_unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
     let* refused =
       Lwt.catch
         (fun () ->
           Lwt.map (fun () -> false) (bounded "connect" (Lwt_unix.connect socket (Unix.ADDR_INET (Unix.inet_addr_loopback, port)))))
         (function Unix.Unix_error (Unix.ECONNREFUSED, _, _) -> Lwt.return true | e -> Lwt.fail e)
     in
     let* () = Lwt_unix.close socket in
     check_true "a failed stop closes the listening socket" refused;
     Alcotest.(check int) "a failed stop leaves no descriptor" before (open_fds ());
     Lwt.return_unit)

let long_header () =
  let handler = make config in
  let r = call ~headers:[ ("Cookie", "a=" ^ String.make 10_000 'c') ] handler "/feed.xml" in
  Alcotest.(check (pair int string)) "a 10 KB cookie" (200, "<rss/>") (r.status, r.body);
  let output =
    Lwt_main.run
      (exchange ~ended:false handler
         (request_text ~headers:[ ("Host", "app.test"); ("Cookie", "a=" ^ String.make 40_000 'c') ] "/feed.xml"))
  in
  Alcotest.(check string) "a 40 KB cookie: the connection closes with no answer" "" output

let counted = Yuka.Action.mutation ~name:"counted" ~input:Yuka.Codec.string ~output:Yuka.Codec.int
let runs = ref 0

let () =
  Yuka.Server.Action.make counted (fun _ s ->
      incr runs;
      Yuka.Async.return (String.length s))

let smuggling () =
  let handler = make config in
  let post framing body =
    call ~meth:"POST" ~headers:(("Content-Type", "application/json") :: same_origin) ~framing ~body handler
      "/_yuka/action/counted"
  in
  List.iter
    (fun (label, framing, body) ->
      let before = !runs in
      let r = post framing body in
      Alcotest.(check int) (label ^ ": 400") 400 r.status;
      Alcotest.(check (option string)) (label ^ ": closed") (Some "close") (header "connection" r);
      Alcotest.(check int) (label ^ ": the action did not run") before !runs)
    [
      ("chunked and a length", [ ("Transfer-Encoding", "chunked"); ("Content-Length", "4") ], chunked {|"ab"|});
      ("a hexadecimal length", [ ("Content-Length", "0x4") ], {|"ab"|});
      ("a signed length", [ ("Content-Length", "+4") ], {|"ab"|});
      ("an underscore in the length", [ ("Content-Length", "1_0") ], {|"abcdefgh"|});
      ("two lengths", [ ("Content-Length", "4"); ("Content-Length", "5") ], {|"ab"|});
    ]

let cut_chunked_body () =
  let before = !runs in
  let output =
    Lwt_main.run
      (exchange ~ended:false (make config)
         (request_text ~meth:"POST"
            ~headers:(same_origin @ [ ("Content-Type", "application/json"); ("Transfer-Encoding", "chunked") ])
            ~body:"4\r\n\"ab\"\r\nZZ\r\n" "/_yuka/action/counted"))
  in
  check_true ("a 400: " ^ output) (String.starts_with ~prefix:"HTTP/1.1 400" output);
  Alcotest.(check int) "the action did not run" before !runs

let bodyless () =
  let handler = make config in
  List.iter
    (fun (query, status) ->
      match
        responses ~heads:[ false; false ]
          (Lwt_main.run
             (exchange handler
                ("GET /framing?" ^ query
               ^ " HTTP/1.1\r\nHost: app.test\r\n\r\nGET /feed.xml HTTP/1.1\r\nHost: app.test\r\nConnection: close\r\n\r\n")))
      with
      | [ a; b ] ->
          Alcotest.(check int) (query ^ ": status") status a.status;
          Alcotest.(check (pair int string)) (query ^ ": the next answer") (200, "<rss/>") (b.status, b.body)
      | _ -> assert false)
    [ ("204", 204); ("304", 304); ("204-stream", 204); ("304-stream", 304) ];
  let output = Lwt_main.run (exchange (fun _ _ -> failwith "broken") "HEAD / HTTP/1.1\r\nHost: app.test\r\n\r\n") in
  match responses ~heads:[ true ] output with
  | [ r ] -> Alcotest.(check int) "the error answer to HEAD has no body" 500 r.status
  | _ -> assert false

let framing_headers () =
  let handler = make config in
  List.iter
    (fun query ->
      match
        responses ~heads:[ false; false ]
          (Lwt_main.run
             (exchange handler
                ("GET /framing?" ^ query
               ^ " HTTP/1.1\r\nHost: app.test\r\n\r\nGET /feed.xml HTTP/1.1\r\nHost: app.test\r\nConnection: close\r\n\r\n")))
      with
      | [ a; b ] ->
          Alcotest.(check (pair int string)) (query ^ ": the answer") (200, "hello") (a.status, a.body);
          Alcotest.(check (pair int string)) (query ^ ": the next answer") (200, "<rss/>") (b.status, b.body)
      | _ -> assert false)
    [ "length"; "chunked-string"; "stream-te" ]

let failure_logs () =
  let got = ref [] in
  let shrink = Filename.temp_dir "yuka_shrink" "" in
  let file = Filename.concat shrink "s.bin" in
  Out_channel.with_open_bin file (fun oc -> output_string oc (String.make (16 * 1024 * 1024) 's'));
  let handler =
    make (Yuka.Server.config ~public:[ ("/shrink", shrink) ] ~log:(fun level m -> got := (level, m) :: !got) ())
  in
  let logged part = List.exists (fun (level, m) -> level = `Error && contains m part) !got in
  ignore (Lwt_main.run (exchange ~ended:false handler "GET /framing?fail HTTP/1.1\r\nHost: app.test\r\nConnection: close\r\n\r\n"));
  check_true "a failed producer" (logged "producer broke");
  ignore (Lwt_main.run (exchange ~ended:false handler "GET /framing?raise HTTP/1.1\r\nHost: app.test\r\nConnection: close\r\n\r\n"));
  check_true "a raising producer" (logged "producer raised");
  Lwt_main.run
    (let client, _ = pair handler in
     let* () = write_all client "GET /shrink/s.bin HTTP/1.1\r\nHost: app.test\r\nConnection: close\r\n\r\n" in
     let* () = read_at_least client 65536 in
     Unix.truncate file 0;
     let* _ = bounded "the end of the answer" (read_all client) in
     Lwt_unix.close client);
  check_true "a file that changed size" (logged "before its size");
  got := [];
  leave_ticks handler;
  Alcotest.(check (list string)) "a client that left is not an error" []
    (List.filter_map (fun (level, m) -> if level = `Error then Some m else None) !got)

let default_sink level message =
  if level <> `Debug then
    prerr_endline
      ("yuka: " ^ (match level with `Error -> "error" | `Warn -> "warn" | `Info -> "info" | `Debug -> "debug") ^ " " ^ message)

let raising_log () =
  Yuka.Server.Testing.set_log (fun _ _ -> failwith "the log broke");
  let output =
    Fun.protect
      ~finally:(fun () -> Yuka.Server.Testing.set_log default_sink)
      (fun () -> Lwt_main.run (exchange ~ended:false (make config) "GET / HTTP/1.1\r\nbad header\r\n\r\n"))
  in
  match responses ~heads:[ false ] output with
  | [ r ] -> Alcotest.(check int) "answered" 400 r.status
  | _ -> assert false

let tree_digest () =
  let dir = Filename.temp_dir "yuka_tree" "" in
  let write name text = Out_channel.with_open_bin (Filename.concat dir name) (fun oc -> output_string oc text) in
  Sys.mkdir (Filename.concat dir "a") 0o755;
  write "a/x.js" "one";
  write "y.js" "two";
  let first = Yuka_httpun.tree_digest dir in
  Alcotest.(check string) "stable" first (Yuka_httpun.tree_digest dir);
  write "a/x.js" "ONE";
  let changed = Yuka_httpun.tree_digest dir in
  check_true "content changes it" (changed <> first);
  write "z.js" "";
  check_true "a new file changes it" (Yuka_httpun.tree_digest dir <> changed)

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  if Array.length Sys.argv > 1 && Sys.argv.(1) = "emfile-child" then emfile_child ();
  Alcotest.run "yuka-httpun"
    [
      ( "cycle",
        [
          Alcotest.test_case "prerendered files, a query, the 404 page" `Quick serve;
          Alcotest.test_case "HEAD" `Quick head;
          Alcotest.test_case "HEAD then GET, two GETs on one connection" `Quick one_connection;
          Alcotest.test_case "a PATCH endpoint" `Quick patch;
          Alcotest.test_case "YUKA_DEV=1 does not turn on dev mode" `Quick dev_env_ignored;
          Alcotest.test_case "the shell is sent before the await settles" `Quick streamed;
          Alcotest.test_case "a stream to HTTP/1.0" `Quick http_1_0;
          Alcotest.test_case "the timeout fills a stuck await" `Quick timeout;
          Alcotest.test_case "a client that leaves fails the next write" `Quick client_leaves;
        ] );
      ("files", [ Alcotest.test_case "public files" `Quick files; Alcotest.test_case "tree digest" `Quick tree_digest ]);
      ( "body",
        [
          Alcotest.test_case "the body limit" `Quick body_limit;
          Alcotest.test_case "a refused body is skipped by its framing" `Quick refused_body_framing;
          Alcotest.test_case "an unread body is closed when the answer starts" `Quick unread_body;
          Alcotest.test_case "a cut chunked body does not run the action" `Quick cut_chunked_body;
          Alcotest.test_case "ambiguous body lengths are refused" `Quick smuggling;
          Alcotest.test_case "a long header" `Quick long_header;
        ] );
      ( "framing",
        [
          Alcotest.test_case "no body bytes for HEAD, 204 and 304" `Quick bodyless;
          Alcotest.test_case "the adapter sets the framing headers" `Quick framing_headers;
        ] );
      ( "log",
        [
          Alcotest.test_case "Console reaches the log" `Quick log;
          Alcotest.test_case "failures after the head reach the config log" `Quick failure_logs;
          Alcotest.test_case "a log that raises" `Quick raising_log;
        ] );
      ( "server",
        [
          Alcotest.test_case "the error handler sends no exception text" `Quick error_handler;
          Alcotest.test_case "serve on port 0" `Quick serve_port_0;
          Alcotest.test_case "serve fails without leaks" `Quick serve_failures;
          Alcotest.test_case "out of file descriptors" `Quick out_of_descriptors;
          Alcotest.test_case "a reset during an answer" `Quick reset_mid_answer;
          Alcotest.test_case "clients that close first" `Quick client_closes_first;
        ] );
    ]
