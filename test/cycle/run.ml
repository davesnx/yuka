module Async = Yuka.Async
module Server = Yuka.Server
module App = Cycle_server.App

type reply = { status : int; headers : (string * string) list; body : string }

let files = [ ("pre/plain/index.html", "prerendered plain"); ("js/app/main.js", "main"); ("pub/s.css", "css"); ("b/bundle/chunk-X1.js", "c"); ("b/bundle/main.js", "m"); ("img/a-1234.png", "png") ]
let file_calls = ref []
let body_read = ref 0
let body_calls = ref 0

module Test_adapter = struct
  type request = App.req
  type nonrec reply = reply

  let meth (r : request) = r.meth
  let target (r : request) = r.target
  let header = App.header
  let body (r : request) ~limit =
    incr body_calls;
    let n = String.length r.body in
    let rec read at =
      if at >= n then Some r.body
      else
        let chunk = min 4096 (n - at) in
        body_read := !body_read + chunk;
        if at + chunk > limit then None else read (at + chunk)
    in
    Async.return (read 0)

  let session (r : request) =
    if App.header r "x-no-session" <> None then None else Some "cycle-session"
  let csrf_token (r : request) =
    if App.header r "x-no-session" <> None then None else Some "cycle-token"
  let verify_csrf (_ : request) token = Async.return (token = "cycle-token")
  let upgrade (_ : request) _ = Async.return { status = 101; headers = []; body = "upgraded" }

  let respond (r : Server.response) =
    match r.body with
    | Server.String s -> Async.return { status = r.status; headers = r.headers; body = s }
    | Server.Fixed { length; write } ->
        Async.return { status = r.status; headers = r.headers; body = Server.fixed_to_string ~length write }
    | Server.Stream f ->
        let b = Buffer.create 64 in
        Async.map
          (fun () -> { status = r.status; headers = r.headers; body = Buffer.contents b })
          (f (fun s ->
               Buffer.add_string b s;
               Async.return ()))

  let exists ~root ~path = List.mem_assoc (root ^ "/" ^ path) files

  let file _ ~root ~path ~headers =
    let name = root ^ "/" ^ path in
    file_calls := name :: !file_calls;
    Async.return
      (match List.assoc_opt name files with
      | Some body -> { status = 200; headers; body }
      | None -> { status = 404; headers = [ ("cache-control", "no-store") ]; body = "" })

  let later = ref []

  let sleep s =
    let a, resolve, _ = Async.make () in
    if s = 0. then later := resolve :: !later;
    a
end

let run_later () =
  let waiting = List.rev !Test_adapter.later in
  Test_adapter.later := [];
  List.iter (fun resolve -> resolve ()) waiting

module Cycle = Server.Adapter.Make (Test_adapter)

let raw_sleep = ref Test_adapter.sleep
let held_writes : (string * (unit -> unit)) list ref = ref []
let stream_ended = ref false
let late_writes = ref 0

module Held_adapter = struct
  include Test_adapter

  type nonrec reply = { reply : reply; ended : unit Async.t }

  let respond (r : Server.response) =
    match r.body with
    | Server.String s ->
        Async.return
          { reply = { status = r.status; headers = r.headers; body = s }; ended = Async.return () }
    | Server.Fixed { length; write } ->
        let s = Server.fixed_to_string ~length write in
        Async.return
          { reply = { status = r.status; headers = r.headers; body = s }; ended = Async.return () }
    | Server.Stream f ->
        let ended =
          f (fun s ->
              if !stream_ended then incr late_writes;
              let a, resolve, _ = Async.make () in
              held_writes := !held_writes @ [ (s, fun () -> resolve ()) ];
              a)
        in
        Async.on_settled ended (fun _ -> stream_ended := true);
        Async.return { reply = { status = r.status; headers = r.headers; body = "" }; ended }

  let file _ ~root:_ ~path:_ ~headers:_ = assert false
  let upgrade _ _ = assert false
  let sleep s = !raw_sleep s
end

module Held = Server.Adapter.Make (Held_adapter)

module Raw = Server.Adapter.Make (struct
  include Test_adapter

  type reply = Server.response

  let respond r = Async.return r
  let exists ~root:_ ~path:_ = false
  let file _ ~root:_ ~path:_ ~headers:_ = assert false
  let upgrade _ _ = assert false
  let sleep s = !raw_sleep s
end)

let logged = ref []
let log_hook = ref (fun (_ : Server.log_level) m -> logged := m :: !logged)
let config_with = Server.config ~log:(fun level m -> !log_hook level m)

let ok = function Ok v -> v | Error m -> Alcotest.fail m

let modules =
  ok
    (Server.modules ~dir:"js" ~entry:"./app/main.js" ~manifest:{|{"Counter":"./counter.js"}|} ~digest:"d1"
       ~packages:[ "pkg" ])

let config =
  config_with ~assets:modules ~public:[ ("/static", "pub") ] ~styles:[ "/static/s.css" ] ()

let request ?(meth = `GET) ?(headers = []) ?(body = "") target =
  App.reset ();
  logged := [];
  file_calls := [];
  log_hook := (fun _ m -> logged := m :: !logged);
  { App.meth; target; headers; body }

let fst3 (a, _, _) = a
let past_limit () = raw_sleep := fun s -> if s < 1. then Async.return () else fst3 (Async.make ())

module Past = Server.Adapter.Make (struct
  include Test_adapter

  let sleep s = if s < 1. then Async.return () else Test_adapter.sleep s
end)

let call ?(config = config) r = Cycle.handler config Cycle_server.Yuka_routes.app r

let get ?config ?meth ?headers ?body target =
  let a = call ?config (request ?meth ?headers ?body target) in
  match Async.status a with
  | Async.Done v -> v
  | Async.Failed m -> Alcotest.failf "%s failed: %s" target m
  | Async.Pending -> Alcotest.failf "%s is pending" target

let typed config target =
  let r = request target in
  App.typed_links := true;
  match Async.status (call ~config r) with Async.Done v -> v | _ -> Alcotest.failf "%s not done" target

let contains text part =
  let n = String.length part in
  let rec at i = i + n <= String.length text && (String.sub text i n = part || at (i + 1)) in
  at 0

let render_logs () = List.filter (fun m -> not (contains m "failed view failed")) !logged

let index text part =
  let n = String.length part in
  let rec at i =
    if i + n > String.length text then -1 else if String.sub text i n = part then i else at (i + 1)
  in
  at 0

let count text part =
  let n = String.length part in
  let rec at i acc =
    if i + n > String.length text then acc
    else if String.sub text i n = part then at (i + n) (acc + 1)
    else at (i + 1) acc
  in
  at 0 0

let header r name =
  List.filter_map
    (fun (k, v) -> if String.lowercase_ascii k = name then Some v else None)
    r.headers

let check_status r expected = Alcotest.(check int) "status" expected r.status
let check_header r name expected = Alcotest.(check (list string)) name expected (header r name)
let check_events expected = Alcotest.(check (list string)) "events" expected (List.rev !App.events)
let check_true msg b = Alcotest.(check bool) msg true b

let assets =
  [
    ( "tree digest follows file contents",
      fun () ->
        let dir = Filename.temp_dir "yuka_tree" "" in
        let write name text =
          Out_channel.with_open_bin (Filename.concat dir name) (fun oc -> output_string oc text)
        in
        Sys.mkdir (Filename.concat dir "a") 0o755;
        write "a/x.js" "one";
        write "y.js" "two";
        let first = Server.tree_digest dir in
        Alcotest.(check string) "stable" first (Server.tree_digest dir);
        write "a/x.js" "ONE";
        let changed = Server.tree_digest dir in
        check_true "content changes it" (changed <> first);
        write "z.js" "";
        check_true "a new file changes it" (Server.tree_digest dir <> changed) );
    ( "HEAD answers have no body",
      fun () ->
        List.iter
          (fun (target, status) ->
            let r = get ~meth:`HEAD target in
            check_status r status;
            Alcotest.(check string) ("no body for " ^ target) "" r.body)
          [ ("/_yuka/%2e%2e/x", 404); ("/_yuka/action/x", 405); ("/team/a/rename", 405); ("/nowhere", 404) ] );
    ( "a public prefix with no segment is rejected",
      fun () ->
        List.iter
          (fun prefix ->
            match config_with ~public:[ (prefix, "pub") ] () with
            | _ -> Alcotest.failf "prefix %S accepted" prefix
            | exception Invalid_argument _ -> ())
          [ "/"; ""; "//" ] );
    ( "a bad manifest is an Error that names Yuka.Server.modules",
      fun () ->
        let error manifest =
          match Server.modules ~dir:"js" ~entry:"main.js" ~manifest ~packages:[] ~digest:"" with
          | Ok _ -> Alcotest.failf "manifest %S accepted" manifest
          | Error m -> m
        in
        Alcotest.(check string) "not an object" "Yuka.Server.modules: manifest is not an object" (error "[]");
        Alcotest.(check string) "entry not a string" "Yuka.Server.modules: manifest entry A is not a string"
          (error {|{"A":1}|});
        let m = error {|{"A":"a.js"|} in
        check_true m (String.starts_with ~prefix:"Yuka.Server.modules: bad manifest JSON: " m) );
    ( "a bad metafile or manifest is an Error that names Yuka.Server.bundle",
      fun () ->
        let error ?(manifest = "{}") metafile =
          match Server.bundle ~dir:"b" ~entry:"main.js" ~manifest ~metafile with
          | Ok _ -> Alcotest.failf "metafile %S accepted" metafile
          | Error m -> m
        in
        Alcotest.(check string) "no outputs" "Yuka.Server.bundle: metafile has no outputs object" (error "{}");
        Alcotest.(check string) "not an object" "Yuka.Server.bundle: metafile is not an object" (error "[]");
        let m = error {|{"outputs":{"main.js":{}|} in
        check_true m (String.starts_with ~prefix:"Yuka.Server.bundle: bad metafile JSON: " m);
        Alcotest.(check string) "bad manifest" "Yuka.Server.bundle: manifest is not an object"
          (error ~manifest:"[]" {|{"outputs":{}}|}) );
    ( "asset miss is 404 no-store and never routed",
      fun () ->
        let r = get "/_yuka/app/nope.js" in
        check_status r 404;
        check_header r "cache-control" [ "no-store" ];
        check_events [];
        Alcotest.(check (list string)) "file asked" [ "js/nope.js" ] !file_calls );
    ( "css sheets are served immutable, a missing one is 404 no-store",
      fun () ->
        let config =
          config_with ~assets:modules ~css:[ ("a-1234.css", ".a_1234{}") ] ()
        in
        let r = get ~config "/_yuka/css/a-1234.css" in
        check_status r 200;
        Alcotest.(check string) "body" ".a_1234{}" r.body;
        check_header r "content-type" [ "text/css; charset=utf-8" ];
        check_header r "cache-control" [ "public, max-age=31536000, immutable" ];
        let r = get ~config ~meth:`HEAD "/_yuka/css/a-1234.css" in
        check_status r 200;
        Alcotest.(check string) "HEAD has no body" "" r.body;
        let r = get ~config "/_yuka/css/b-1234.css" in
        check_status r 404;
        check_header r "cache-control" [ "no-store" ];
        Alcotest.(check (list string)) "no file asked" [] !file_calls;
        Alcotest.(check (list (pair string string)))
          "css_files" [ ("_yuka/css/a-1234.css", ".a_1234{}") ] (Server.Prerender.css_files config) );
    ( "images are served immutable, a missing one is 404 no-store",
      fun () ->
        let config = config_with ~assets:modules ~images:"img" () in
        let r = get ~config "/_yuka/img/a-1234.png" in
        check_status r 200;
        Alcotest.(check string) "body" "png" r.body;
        check_header r "cache-control" [ "public, max-age=31536000, immutable" ];
        let r = get ~config "/_yuka/img/b-1234.png" in
        check_status r 404;
        check_header r "cache-control" [ "no-store" ];
        let r = get ~config "/_yuka/img/%2e%2e/secret" in
        check_status r 404;
        let r = get ~config:(config_with ()) "/_yuka/img/a-1234.png" in
        check_status r 404;
        Alcotest.(check (list (pair string string)))
          "served_dirs" [ ("/_yuka/app", "js"); ("/_yuka/img", "img") ] (Server.Prerender.served_dirs config) );
    ( "fonts are preloaded under the base and do not move the text",
      fun () ->
        let src = "/_yuka/img/inter-1234.woff2" in
        let fonts =
          [ Server.font ~family:"Inter" ~weight:"100 900" src; Server.font ~family:"Mono" ~style:`Italic ~display:`Swap ~preload:false src ]
        in
        let r = get ~config:(config_with ~base:"/app" ~fonts ()) "/app/kept/1" in
        check_status r 200;
        check_true "preload"
          (contains r.body {|<link rel="preload" as="font" type="font/woff2" href="/app/_yuka/img/inter-1234.woff2" crossorigin><style>|});
        check_true "variable weight"
          (contains r.body
             {|@font-face{font-family:"Inter";font-weight:100 900;font-style:normal;font-display:optional;src:url("/app/_yuka/img/inter-1234.woff2") format("woff2")}|});
        check_true "swap" (contains r.body {|font-family:"Mono";font-weight:400;font-style:italic;font-display:swap|});
        Alcotest.(check int) "one preload" 1 (count r.body {|as="font"|});
        let refused f = match f () with _ -> false | exception Invalid_argument _ -> true in
        check_true "family" (refused (fun () -> Server.font ~family:{|a"}</style>|} src));
        check_true "weight" (refused (fun () -> Server.font ~family:"a" ~weight:"1;" src));
        check_true "URL" (refused (fun () -> Server.font ~family:"a" {|/x")|})) );
    ( "css names are decoded, other methods are 405, bad names are refused",
      fun () ->
        let config = config_with ~css:[ ("a b.css", "x") ] () in
        let r = get ~config "/_yuka/css/a%20b.css" in
        check_status r 200;
        Alcotest.(check string) "body" "x" r.body;
        let r = get ~config ~meth:`POST "/_yuka/css/a%20b.css" in
        check_status r 405;
        check_header r "allow" [ "GET, HEAD" ];
        List.iter
          (fun name ->
            match config_with ~css:[ (name, "x") ] () with
            | _ -> Alcotest.failf "css name %S accepted" name
            | exception Invalid_argument _ -> ())
          [ "../../x.css"; "a/b.css"; ""; ".."; "a\\b.css" ] );
    ( "asset file with no-cache",
      fun () ->
        let r = get "/_yuka/app/app/main.js" in
        check_status r 200;
        Alcotest.(check string) "body" "main" r.body;
        check_header r "cache-control" [ "no-cache" ] );
    ( "dot segments are rejected before the file system",
      fun () ->
        List.iter
          (fun target ->
            let r = get target in
            check_status r 404;
            check_header r "cache-control" [ "no-store" ];
            Alcotest.(check (list string)) ("no file for " ^ target) [] !file_calls)
          [ "/_yuka/../secret"; "/_yuka/app/%2e%2e/secret"; "/_yuka/app/a/%2F..%2Fx"; "/static/./s.css"; "/_yuka"; "/_yuka/main.js" ] );
    ( "asset methods",
      fun () ->
        let r = get ~meth:`POST "/_yuka/app/app/main.js" in
        check_status r 405;
        check_header r "allow" [ "GET, HEAD" ];
        let r = get ~meth:`HEAD "/static/s.css" in
        check_status r 200 );
    ( "public prefix",
      fun () ->
        let r = get "/static/s.css" in
        check_status r 200;
        Alcotest.(check string) "body" "css" r.body;
        let r = get "/static/none.css" in
        check_status r 404;
        check_events [] );
    ( "no assets configured",
      fun () ->
        let r = get ~config:(config_with ()) "/_yuka/app/app/main.js" in
        check_status r 404;
        Alcotest.(check (list string)) "no file" [] !file_calls );
    ( "bundle outputs other than the entry are immutable",
      fun () ->
        let bundle =
          ok
            (Server.bundle ~dir:"b" ~entry:"bundle/main.js" ~manifest:"{}"
               ~metafile:{|{"outputs":{"bundle/main.js":{"entryPoint":"main.js"},"bundle/chunk-X1.js":{}}}|})
        in
        let config = config_with ~assets:bundle () in
        let r = get ~config "/_yuka/app/bundle/chunk-X1.js" in
        check_header r "cache-control" [ "public, max-age=31536000, immutable" ];
        let r = get ~config "/_yuka/app/bundle/main.js" in
        check_header r "cache-control" [ "no-cache" ] );
    ( "a bundle preloads the static imports of each island and of the entry once",
      fun () ->
        let bundle =
          ok @@ Server.bundle ~dir:"b" ~entry:"bundle/main.js" ~manifest:{|{"Counter":"counter.js","Related":"related.js"}|}
            ~metafile:
              {|{"outputs":{
                "bundle/main.js":{"entryPoint":"main.js","imports":[{"path":"bundle/chunk-E.js","kind":"import-statement"},{"path":"bundle/counter-1.js","kind":"dynamic-import"},{"path":"bundle/related-1.js","kind":"dynamic-import"}]},
                "bundle/chunk-E.js":{"imports":[{"path":"bundle/chunk-C.js","kind":"import-statement"}]},
                "bundle/counter-1.js":{"entryPoint":"counter.js","imports":[{"path":"bundle/chunk-A.js","kind":"import-statement"},{"path":"bundle/dyn-1.js","kind":"dynamic-import"}]},
                "bundle/chunk-A.js":{"imports":[{"path":"bundle/chunk-B.js","kind":"import-statement"}]},
                "bundle/chunk-B.js":{"imports":[{"path":"bundle/chunk-C.js","kind":"import-statement"}]},
                "bundle/chunk-C.js":{"imports":[]},
                "bundle/dyn-1.js":{"entryPoint":"dyn.js","imports":[]},
                "bundle/related-1.js":{"entryPoint":"related.js","imports":[{"path":"bundle/chunk-C.js","kind":"import-statement"}]}}}|}
        in
        let r = get ~config:(config_with ~assets:bundle ()) "/islands" in
        let link file = {|<link rel="modulepreload" href="/_yuka/app/bundle/|} ^ file ^ {|">|} in
        List.iter
          (fun file -> Alcotest.(check int) file 1 (count r.body (link file)))
          [ "counter-1.js"; "chunk-A.js"; "chunk-B.js"; "chunk-C.js"; "chunk-E.js"; "related-1.js" ];
        check_true "no dynamic import" (not (contains r.body "dyn-1.js"));
        check_true "the entry is a script, not a preload" (not (contains r.body (link "main.js"))) );
    ( "GET /_yuka/csrf gives a fresh token to the same origin only",
      fun () ->
        let r = get ~headers:[ ("sec-fetch-site", "same-origin") ] "/_yuka/csrf" in
        check_status r 200;
        check_header r "cache-control" [ "no-store" ];
        Alcotest.(check string) "body" {|{"csrf":"cycle-token"}|} r.body;
        let r = get ~headers:[ ("origin", "https://evil.example"); ("host", "app.example") ] "/_yuka/csrf" in
        check_status r 403;
        let r = get ~headers:[ ("sec-fetch-site", "cross-site") ] "/_yuka/csrf" in
        check_status r 403;
        let r = get ~meth:`POST ~headers:[ ("sec-fetch-site", "same-origin") ] "/_yuka/csrf" in
        check_status r 405 );
    ( "action RPC",
      fun () ->
        let r = get ~meth:`GET "/_yuka/action/x" in
        check_status r 405;
        check_header r "allow" [ "POST" ];
        let r =
          get ~meth:`POST
            ~headers:[ ("content-type", "application/json"); ("origin", "http://app.example"); ("host", "app.example") ]
            ~body:"1" "/_yuka/action/x"
        in
        check_status r 404;
        Alcotest.(check string) "body" {|{"error":"unknown action x"}|} r.body );
  ]

let prerender =
  let prerendered = config_with ~assets:modules ~public:[ ("/static", "pub") ] ~prerendered:"pre" () in
  let app = Cycle_server.Yuka_routes.app in
  [
    ( "a prerendered page is its file, after the guards",
      fun () ->
        let r = get ~config:prerendered "/plain" in
        check_status r 200;
        Alcotest.(check string) "file" "prerendered plain" r.body;
        check_header r "content-type" [ "text/html; charset=utf-8" ];
        check_header r "x-frame-options" [ "DENY" ];
        check_header r "cache-control" [ "no-store" ];
        Alcotest.(check (list string)) "asked" [ "pre/plain/index.html" ] !file_calls );
    ( "HEAD on a file has no body",
      fun () ->
        List.iter
          (fun (config, target, status) ->
            let r = get ~config ~meth:`HEAD target in
            check_status r status;
            Alcotest.(check string) ("no body for " ^ target) "" r.body)
          [ (prerendered, "/plain", 200); (config, "/_yuka/app/app/main.js", 200);
            (config, "/static/s.css", 200); (config, "/_yuka/app/nope.js", 404) ];
        let r = get ~config:prerendered ~meth:`HEAD "/plain" in
        check_header r "content-type" [ "text/html; charset=utf-8" ] );
    ( "a prerendered page is rendered with a query, Yuka-Navigate or no file",
      fun () ->
        let rendered r = check_true "rendered" (contains r.body "<p>plain</p>") in
        rendered (get ~config:prerendered "/plain?x=1");
        rendered (get ~config:prerendered ~headers:[ ("Yuka-Navigate", "1") ] "/plain");
        rendered (get "/plain");
        Alcotest.(check (list string)) "no file" [] !file_calls;
        let r = get ~config:prerendered "/feed.xml" in
        Alcotest.(check string) "endpoints are not served from files" "feed" r.body );
    ( "seeds and prerenderable paths",
      fun () ->
        Alcotest.(check (list string)) "seeds" [ "/plain"; "/feed.xml" ] (Server.Prerender.seeds app);
        List.iter
          (fun (path, expected) -> Alcotest.(check bool) path expected (Server.Prerender.prerenderable config app path))
          [ ("/plain", true); ("/plain?x=1#y", true); ("/feed.xml", true); ("/", false); ("/nowhere", false);
            ("/team/a/1", false); ("/_yuka/app/app/main.js", false); ("/static/s.css", false) ] );
    ( "links of a page",
      fun () ->
        Alcotest.(check (list string)) "links"
          [ "/a"; "/b&c"; "/"; "/caf%C3%A9"; "/c/d"; "/eA"; "/f\xc3\xa9&bogus;&amp" ]
          (Server.Prerender.links
             {|<a href="/a?x=1#y"></a><a href="//evil.com/x"></a><a href="https://e.com/"></a><a href="/b&amp;c"></a><link href="/"><a href="/a"><a href="#top"><a href="/caf%C3%A9"><a href="&#x2F;c&#47;d"><a href="/e&#X41;"><a href="/f&#233;&bogus;&amp;amp">|}) );
    ( "sitemap of paths",
      fun () ->
        let printed site paths = Result.get_ok (Server.Prerender.sitemap ~site) paths in
        Alcotest.(check string) "sitemap"
          "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
           <urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n\
           <url><loc>https://e.com/</loc></url>\n\
           <url><loc>https://e.com/b&amp;c</loc></url>\n\
           <url><loc>https://e.com/caf%C3%A9</loc></url>\n\
           <url><loc>https://e.com/a%20b&apos;&lt;&gt;&quot;</loc></url>\n\
           </urlset>\n"
          (printed "https://e.com/" [ "/"; "/b&c"; "/caf\xc3\xa9"; "/a b'<>\"" ]);
        Alcotest.(check string) "no paths"
          "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
           <urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n\
           </urlset>\n"
          (printed "https://e.com" []);
        List.iter
          (fun site -> check_true site (Result.is_error (Server.Prerender.sitemap ~site)))
          [ "example.com"; "https://"; "ftp://example.com"; "https://example.com/?a"; "https://example.com/a"; "https://exa mple.com";
            "https://example.com:abc"; "https://example.com:"; "https://example.com:0"; "https://example.com:65536"; "https://example.com:80:80";
            "https://example.com:0x50"; "https://:80"; "https://me@example.com"; "https://[::1"; "https://[]"; "https://[::1]x"; "https://[::1]:abc" ];
        List.iter
          (fun site -> check_true site (Result.is_ok (Server.Prerender.sitemap ~site)))
          [ "https://example.com:8443"; "http://localhost:80/"; "https://[::1]"; "https://[2001:db8::1]:8443" ] );
    ( "file of a path",
      fun () ->
        List.iter
          (fun (path, expected) -> Alcotest.(check (option string)) path expected (Server.Prerender.file path))
          [ ("/", Some "index.html"); ("/a/b", Some "a/b/index.html"); ("/feed.xml", Some "feed.xml");
            ("/caf%C3%A9", Some "caf\xc3\xa9/index.html"); ("/%2e%2e/x", None); ("/a%2Fb", None);
            ("/a?q=1", Some "a/index.html") ] );
    ( "the 404 page of the app",
      fun () ->
        match Async.status (Server.Prerender.missing_page config app ~sleep:Test_adapter.sleep) with
        | Async.Done resp -> (
            match Async.status (Test_adapter.respond resp) with
            | Async.Done r ->
                check_status r 404;
                check_true "page" (contains r.body "missing /404.html");
                check_true "layout" (contains r.body {|class="root"|})
            | _ -> Alcotest.fail "no body")
        | _ -> Alcotest.fail "no page" );
    ( "served directories",
      fun () ->
        Alcotest.(check (list (pair string string))) "dirs"
          [ ("/_yuka/app", "js"); ("/static", "pub") ]
          (Server.Prerender.served_dirs prerendered) );
    ( "query pairs are decoded",
      fun () ->
        let r = get "/find?q=a+b%26&tag=x%2By&tag=&other=1" in
        check_true "decoded" (contains r.body "a b&amp;|x+y,") );
  ]

let normalize =
  [
    ( "trailing slash is 308 with the query kept",
      fun () ->
        let r = get "/team/a/1/?q=1&r" in
        check_status r 308;
        check_header r "location" [ "/team/a/1?q=1&r" ];
        check_events [] );
    ( "empty segments are 308",
      fun () ->
        let r = get "//plain" in
        check_status r 308;
        check_header r "location" [ "/plain" ];
        let r = get "/team//a/1" in
        check_header r "location" [ "/team/a/1" ] );
    ( "segments are percent-decoded",
      fun () ->
        let r = get "/team/a%20b/1" in
        check_status r 200;
        check_true "decoded" (contains r.body "a b 1") );
    ( "a backslash in the path is 404, never a redirect",
      fun () ->
        List.iter
          (fun target ->
            let r = get target in
            check_status r 404;
            check_header r "location" [])
          [ "/\\evil.com/"; "/\\evil.com"; "/a/\\b/" ] );
    ( "a target without a leading slash is 404",
      fun () ->
        let r = get "*" in
        check_status r 404 );
  ]

let matching =
  [
    ( "permanent redirect node for any method",
      fun () ->
        List.iter
          (fun meth ->
            let r = get ~meth "/old" in
            check_status r 308;
            check_header r "location" [ "/" ];
            Alcotest.(check string) "no body" "" r.body)
          [ `GET; `POST; `DELETE ] );
    ( "temporary redirect keeps the query",
      fun () ->
        let r = get ~meth:`PUT "/tmp/x?y=1" in
        check_status r 307;
        check_header r "location" [ "/team/x/json?y=1" ];
        check_header (get "/tmp/@x%2F%0D") "location" [ "/team/@x%2F%0D/json" ] );
    ( "405 with the exact Allow",
      fun () ->
        let r = get ~meth:`POST "/feed.xml" in
        check_status r 405;
        check_header r "allow" [ "GET, HEAD, DELETE, OPTIONS" ];
        check_header r "cache-control" [ "no-store" ];
        Alcotest.(check string) "body" "Method Not Allowed" r.body;
        let r = get ~meth:`PUT "/plain" in
        check_header r "allow" [ "GET, HEAD, OPTIONS" ];
        let r = get ~meth:`GET "/team/a/rename" in
        check_header r "allow" [ "POST, OPTIONS" ];
        check_events [] );
    ( "OPTIONS is 204 with Allow",
      fun () ->
        let r = get ~meth:`OPTIONS "/feed.xml" in
        check_status r 204;
        check_header r "allow" [ "GET, HEAD, DELETE, OPTIONS" ];
        Alcotest.(check string) "no body" "" r.body;
        let r = get ~meth:`OPTIONS "/nowhere" in
        check_status r 404 );
    ( "no match is the not-found page in the root layout",
      fun () ->
        let r = get "/nowhere?x" in
        check_status r 404;
        check_header r "cache-control" [ "no-store" ];
        check_header r "x-frame-options" [ "DENY" ];
        check_true "page" (contains r.body "missing /nowhere");
        check_true "layout" (contains r.body {|class="root"|}) );
    ( "a fallback inside a param group with a layout",
      fun () ->
        let r = get "/org/acme/x/404" in
        check_status r 404;
        check_true "org layout with the param" (contains r.body {|<section class="org" data-org="acme">|});
        check_true "org outlet" (contains r.body {|data-k="L2/acme"|});
        check_true "page with the param" (contains r.body "no org page /org/acme/x/404 in acme");
        let r = get "/org/acme/x/1" in
        check_true "item" (contains r.body "acme 1 item") );
    ( "a method node gets its search fields and those of its groups",
      fun () ->
        let r = get "/echo?q=a%20b&n=3&tag=x&tag=y&lang=fr" in
        check_status r 200;
        Alcotest.(check string) "fields" "fr a b 3 x,y" r.body;
        let r = get "/echo?n=no" in
        Alcotest.(check string) "defaults" "en - 1 " r.body;
        let r = get ~meth:`POST ~headers:[ ("sec-fetch-site", "same-origin") ] "/echo?lang=de" in
        Alcotest.(check string) "group field on a post" "posted de" r.body;
        Alcotest.(check string) "typed link" "/echo?lang=fr&q=a%20b&tag=x&tag=y"
          (Cycle_shared.Routes.echo ~lang:"fr" ~q:"a b" ~tag:[ "x"; "y" ] ()) );
    ( "a param that does not decode is 404",
      fun () ->
        let r = get "/team/BAD/1" in
        check_status r 404;
        check_events [] );
  ]

let head_and_rules =
  let security r =
    check_header r "x-content-type-options" [ "nosniff" ];
    check_header r "referrer-policy" [ "strict-origin-when-cross-origin" ]
  in
  [
    ( "pages, handlers, actions and error pages send the security headers",
      fun () ->
        let origin = [ ("origin", "http://app.example"); ("host", "app.example") ] in
        List.iter
          (fun (meth, headers, body, target, status) ->
            let r = get ~meth ~headers ~body target in
            check_status r status;
            security r;
            check_header r "x-frame-options" [ "DENY" ])
          [
            (`GET, [], "", "/", 200);
            (`GET, [], "", "/asset.txt", 200);
            (`GET, [], "", "/nowhere", 404);
            (`POST, ("content-type", "application/json") :: origin, "[1]", "/sum", 201);
            (`POST, ("content-type", "application/json") :: origin, "null", "/_yuka/action/whoami", 200);
            (`POST, ("content-type", "application/json") :: origin, "1", "/_yuka/action/x", 404);
          ] );
    ( "a route turns each security header off with an empty value",
      fun () ->
        let r = get "/framed" in
        check_status r 200;
        List.iter
          (fun name -> check_header r name [])
          [ "x-content-type-options"; "referrer-policy"; "x-frame-options" ];
        check_header r "x-a" [ "root" ] );
    ( "HEAD on a page: GET status and headers with the GET length, no body",
      fun () ->
        let g = get "/" in
        check_events [ "home body" ];
        let h = get ~meth:`HEAD "/" in
        check_status h g.status;
        Alcotest.(check (list (pair string string)))
          "headers" (g.headers @ [ ("content-length", string_of_int (String.length g.body)) ]) h.headers;
        Alcotest.(check string) "no body" "" h.body;
        check_events [ "home body" ] );
    ( "HEAD on an endpoint has no body",
      fun () ->
        let h = get ~meth:`HEAD "/feed.xml" in
        check_status h 200;
        Alcotest.(check string) "no body" "" h.body;
        check_header h "content-type" [ "text/plain; charset=utf-8" ] );
    ( "page headers",
      fun () ->
        let r = get "/plain" in
        check_status r 200;
        check_header r "content-type" [ "text/html; charset=utf-8" ];
        check_header r "vary" [ "Yuka-Navigate, Yuka-Prefetch, Yuka-Overlay" ];
        check_header r "cache-control" [ "no-store" ];
        check_header r "x-frame-options" [ "DENY" ] );
    ( "header inheritance and override by name",
      fun () ->
        let r = get "/team/a/1" in
        check_header r "x-a" [ "team" ];
        check_header r "x-frame-options" [ "DENY" ];
        check_header r "cache-control" [ "private, max-age=5" ] );
    ( "handler headers win over rule headers",
      fun () ->
        let r = get "/feed.xml" in
        check_header r "cache-control" [ "no-cache" ];
        check_header r "x-frame-options" [ "SAMEORIGIN" ];
        check_header r "x-a" [ "root" ] );
    ( "cache strings",
      fun () ->
        let r = get "/team/a/json" in
        check_header r "cache-control" [ "public, max-age=60, s-maxage=600" ];
        let r = get "/asset.txt" in
        check_header r "cache-control" [ "public, max-age=3600" ] );
    ( "vary values are joined",
      fun () ->
        let r = get "/varied" in
        check_header r "vary" [ "Cookie, Yuka-Navigate, Yuka-Prefetch, Yuka-Overlay" ];
        let r = get "/plain" in
        check_header r "vary" [ "Yuka-Navigate, Yuka-Prefetch, Yuka-Overlay" ] );
    ( "an Action is always no-store",
      fun () ->
        let r = get ~meth:`DELETE ~headers:[ ("sec-fetch-site", "same-origin") ] "/feed.xml" in
        check_status r 200;
        check_header r "cache-control" [ "no-store" ];
        let r = get ~meth:`POST "/team/a/rename" in
        check_header r "cache-control" [ "no-store" ] );
    ( "a handler error status does not get the rule cache",
      fun () ->
        let r = get "/team/gone/json" in
        check_status r 404;
        check_header r "cache-control" [ "no-store" ] );
  ]

let guards =
  [
    ( "guards run parent first, then loaders",
      fun () ->
        let r = get "/team/a/1" in
        check_status r 200;
        check_events [ "outer"; "inner"; "squad start"; "profile start" ] );
    ( "a guard stop skips loaders",
      fun () ->
        let r = get "/team/nobody/1" in
        check_status r 404;
        check_events [ "outer" ];
        let r = get "/team/away/1" in
        check_status r 303;
        check_header r "location" [ "/" ];
        check_header r "cache-control" [ "no-store" ];
        check_header r "x-frame-options" [ "DENY" ];
        check_events [ "outer" ] );
    ( "a prefetch allowed by the route gets the same answer as a navigation",
      fun () ->
        let plain = get ~headers:[ ("yuka-navigate", "-") ] "/team/a/1" in
        let pre = get ~headers:[ ("yuka-navigate", "-"); ("yuka-prefetch", "hover") ] "/team/a/1" in
        check_status pre plain.status;
        Alcotest.(check string) "same body" plain.body pre.body );
    ( "a stop Redirect stays on the site and needs a clean location",
      fun () ->
        List.iter
          (fun team ->
            let r = get ~headers:[ ("host", "app.example") ] ("/team/" ^ team ^ "/1") in
            check_status r 500;
            check_header r "location" [];
            Alcotest.(check int) "one log" 1 (List.length !logged))
          [ "offsite"; "crlf"; "badelsewhere" ] );
    ( "Redirect_off_site leaves the site, Forbidden is 403",
      fun () ->
        let r = get "/team/elsewhere/1" in
        check_status r 307;
        check_header r "location" [ "https://login.example/" ];
        check_header r "cache-control" [ "no-store" ];
        let r = get "/team/denied/1" in
        check_status r 403;
        check_header r "cache-control" [ "no-store" ];
        check_header r "x-frame-options" [ "DENY" ];
        check_events [ "outer" ] );
    ( "a guard Fail is 500 and logged",
      fun () ->
        let r = get "/team/a/0" in
        check_status r 500;
        check_true "no message" (not (contains r.body "guard secret"));
        Alcotest.(check (list string)) "log" [ "guard secret" ] !logged );
    ( "handlers get the request",
      fun () ->
        let r = get ~headers:[ ("X-User", "ana") ] "/team/a/json" in
        Alcotest.(check string) "body" {|{"team":"a","user":"ana"}|} r.body;
        let r = get ~headers:[ ("x-user", "ana") ] "/team/a/1" in
        check_true "loader read the header" (contains r.body "a 1 of a ana") );
    ( "Action from another origin is 403",
      fun () ->
        let r =
          get ~meth:`POST ~headers:[ ("Origin", "https://evil.example"); ("Host", "app.example") ]
            "/team/a/rename"
        in
        check_status r 403;
        check_events [];
        let r =
          get ~meth:`POST ~headers:[ ("Origin", "https://app.example"); ("Host", "app.example") ]
            "/team/a/rename"
        in
        check_status r 200;
        check_events [ "outer"; "rename" ];
        let r = get ~meth:`POST "/team/a/rename" in
        check_status r 403;
        let r = get ~meth:`POST ~headers:[ ("Sec-Fetch-Site", "same-origin") ] "/team/a/rename" in
        check_status r 200 );
    ( "an Endpoint with a safe method skips the origin check",
      fun () ->
        let r =
          get ~headers:[ ("Origin", "https://evil.example"); ("Host", "app.example") ] "/team/a/json"
        in
        check_status r 200 );
    ( "an Endpoint with an unsafe method checks the origin before its guards",
      fun () ->
        let r = get ~meth:`PUT ~headers:[ ("Origin", "https://evil.example"); ("Host", "app.example") ] "/thing" in
        check_status r 403;
        check_events [];
        let r = get ~meth:`PUT ~headers:[ ("Origin", "https://app.example"); ("Host", "app.example") ] "/thing" in
        check_status r 200;
        check_events [ "thing guard"; "thing" ] );
    ( "~cross_origin:true lets a webhook in",
      fun () ->
        let r = get ~meth:`POST ~headers:[ ("Origin", "https://hooks.example"); ("Host", "app.example") ] "/hook" in
        check_status r 200;
        let r = get ~meth:`POST "/hook" in
        check_status r 200 );
    ( "config ~origins accepts the public origin behind a proxy",
      fun () ->
        let headers = [ ("Origin", "https://app.example"); ("Host", "internal:8080") ] in
        let r = get ~meth:`PUT ~headers "/thing" in
        check_status r 403;
        let config = config_with ~origins:[ "https://App.Example" ] () in
        let r = get ~config ~meth:`PUT ~headers "/thing" in
        check_status r 200;
        let r = get ~config ~meth:`PUT ~headers:[ ("Origin", "https://internal:8080"); ("Host", "internal:8080") ] "/thing" in
        check_status r 403 );
  ]

let reviewed =
  [
    ( "a handler may send a header name twice",
      fun () ->
        let r = get "/cookies" in
        check_status r 200;
        check_header r "set-cookie" [ "a=1"; "b=2" ];
        check_header r "x-a" [ "mine" ] );
    ( "a header with CR or LF is a 500, not sent",
      fun () ->
        let r = get "/bad-header" in
        check_status r 500;
        check_header r "x-bad" [];
        check_header r "set-cookie" [];
        Alcotest.(check int) "one log" 1 (List.length !logged) );
    ( "a server render of Live.make runs allow with the request",
      fun () ->
        let loads = !App.mine_loads in
        let r = get ~headers:[ ("x-user", "ann") ] "/live" in
        check_true "allowed" (contains r.body "data secret of ann");
        let r = get ~headers:[ ("x-user", "bob") ] "/live" in
        check_true "refused" (contains r.body "forbidden");
        check_true "no state" (not (contains r.body "secret of ann"));
        Alcotest.(check int) "loaded once" (loads + 1) !App.mine_loads );
    ( "actions get the request context",
      fun () ->
        let r =
          get ~meth:`POST
            ~headers:
              [ ("content-type", "application/json"); ("origin", "http://app.example"); ("host", "app.example"); ("x-user", "ana") ]
            ~body:"null" "/_yuka/action/whoami"
        in
        check_status r 200;
        Alcotest.(check string) "body" {|{"ok":"ana cycle-session POST /_yuka/action/whoami"}|} r.body );
    ( "form actions get the request context",
      fun () ->
        let r =
          get ~meth:`POST
            ~headers:
              [ ("content-type", "application/x-www-form-urlencoded"); ("origin", "http://app.example");
                ("host", "app.example"); ("x-user", "ana") ]
            ~body:"_yuka_action=save_entry&title=who&count=1&level=low" "/entry"
        in
        check_status r 303;
        check_header r "location" [ "/entry?saved=ana" ] );
    ( "the handler answers /_yuka/live",
      fun () ->
        let same = [ ("origin", "https://app.example"); ("host", "app.example") ] in
        let r = get ~headers:(("upgrade", "websocket") :: same) "/_yuka/live" in
        check_status r 101;
        let r = get ~headers:[ ("upgrade", "websocket"); ("origin", "https://evil.example"); ("host", "app.example") ] "/_yuka/live" in
        check_status r 403;
        let r = get ~headers:same "/_yuka/live" in
        check_status r 426;
        let r = get ~meth:`POST ~headers:(("upgrade", "websocket") :: same) "/_yuka/live" in
        check_status r 405;
        Alcotest.(check (list string)) "no file" [] !file_calls );
    ( "a server render of Live.make reads the state of the handler's node",
      fun () ->
        let node = Server.Live.node () in
        let inbox = ref [ Some {|{"t":"hello","v":1,"csrf":"t"}|}; Some {|{"t":"sub","id":1,"topic":"cycle-mine","key":"ann"}|} ] in
        let connection =
          Server.Live.connection
            ~send:(fun _ -> Async.return ())
            ~receive:(fun () ->
              match !inbox with
              | x :: rest ->
                  inbox := rest;
                  Async.return x
              | [] -> fst3 (Async.make ()))
            ~close:(fun _ -> Async.return ())
        in
        let ann = Server.Testing.request ~header:(function "x-user" -> Some "ann" | _ -> None) ~session:"s" () in
        ignore
          (Server.Testing.live_run ~node ~sleep:(fun _ -> fst3 (Async.make ())) ann
             ~verify_csrf:(fun _ -> Async.return true) ~token:(fun () -> Some "t") connection);
        Server.Live.publish ~node App.mine "ann" "published on the node";
        let page handler =
          match Async.status handler with Async.Done (r : reply) -> r.body | _ -> Alcotest.fail "pending"
        in
        let r = request ~headers:[ ("x-user", "ann") ] "/live" in
        check_true "the node's state"
          (contains (page (Cycle.handler ~node config Cycle_server.Yuka_routes.app r)) "data published on the node");
        let r = request ~headers:[ ("x-user", "ann") ] "/live" in
        check_true "the default node loads"
          (contains (page (Cycle.handler config Cycle_server.Yuka_routes.app r)) "data secret of ann") );
    ( "a live upgrade without a session is a 500 and a log, before the upgrade",
      fun () ->
        let r =
          get ~headers:[ ("upgrade", "websocket"); ("origin", "https://app.example"); ("host", "app.example"); ("x-no-session", "1") ]
            "/_yuka/live"
        in
        check_status r 500;
        Alcotest.(check int) "one log" 1 (List.length !logged);
        check_true "names the session" (contains (List.hd !logged) "no session");
        check_true "names the middleware" (contains (List.hd !logged) "the live socket needs session middleware") );
    ( "an action reads no session as None",
      fun () ->
        let r =
          get ~meth:`POST
            ~headers:
              [ ("content-type", "application/json"); ("origin", "http://app.example"); ("host", "app.example");
                ("x-user", "ana"); ("x-no-session", "1") ]
            ~body:"null" "/_yuka/action/whoami"
        in
        check_status r 200;
        Alcotest.(check string) "body" {|{"ok":"ana - POST /_yuka/action/whoami"}|} r.body;
        Alcotest.(check (list string)) "no log" [] !logged );
    ( "GET /_yuka/csrf without a session is a 500 and a log",
      fun () ->
        let r = get ~headers:[ ("sec-fetch-site", "same-origin"); ("x-no-session", "1") ] "/_yuka/csrf" in
        check_status r 500;
        Alcotest.(check string) "body" "Internal Server Error" r.body;
        Alcotest.(check int) "one log" 1 (List.length !logged);
        check_true "names the path and the middleware"
          (contains (List.hd !logged) "/_yuka/csrf" && contains (List.hd !logged) "session middleware") );
    ( "a page with Live.make and no session writes the token as an error",
      fun () ->
        let r = get ~headers:[ ("x-user", "ann"); ("x-no-session", "1") ] "/live" in
        check_status r 200;
        check_true "the state" (contains r.body "data secret of ann");
        check_true "no token"
          (contains r.body {|data-yuka-answer="l:csrf">{"error":{"kind":"forbidden"}}</script>|});
        Alcotest.(check (list string)) "one log"
          [ "page with a Live.make: the request has no session; live data needs session middleware" ] !logged );
    ( "a page with live state under a shared cache rule is sent private, no-store",
      fun () ->
        let r = get ~headers:[ ("x-user", "ann") ] "/live-public" in
        check_status r 200;
        check_header r "cache-control" [ "private, no-store" ];
        Alcotest.(check int) "one log" 1 (List.length !logged);
        let r = get ~headers:[ ("x-user", "ann") ] "/live-public" in
        check_header r "cache-control" [ "private, no-store" ];
        Alcotest.(check int) "logged once per path" 0 (List.length !logged);
        let r = get "/plain-public" in
        check_header r "cache-control" [ "public, max-age=60" ];
        let r = get ~headers:[ ("x-user", "ann") ] "/live" in
        check_header r "cache-control" [ "no-store" ] );
    ( "a prerender refuses a page with live state and has no dev script",
      fun () ->
        let pre = Server.Prerender.config ~sha256:Fun.id (config_with ~dev:true ~assets:modules ()) in
        let r = get ~config:pre ~headers:[ ("x-user", "ann") ] "/live" in
        check_status r 500;
        check_true "no state" (not (contains r.body "secret of ann"));
        check_true "logged" (List.exists (fun m -> contains m "cannot be prerendered") !logged);
        let r = get ~config:pre "/plain" in
        check_status r 200;
        check_true "no dev script" (not (contains r.body "EventSource")) );
    ( "the default live node logs to the config of the handler",
      fun () ->
        ignore (get "/plain");
        let inbox = ref [ Some {|{"t":"hello","v":1,"csrf":"t"}|}; Some {|{"t":"sub","id":1,"topic":"cycle-boom","key":"k"}|} ] in
        let connection =
          Server.Live.connection
            ~send:(fun _ -> Async.return ())
            ~receive:(fun () ->
              match !inbox with
              | x :: rest ->
                  inbox := rest;
                  Async.return x
              | [] -> fst3 (Async.make ()))
            ~close:(fun _ -> Async.return ())
        in
        ignore
          (Server.Testing.live_run ~sleep:(fun _ -> fst3 (Async.make ())) (Server.Testing.request ~session:"s" ())
             ~verify_csrf:(fun _ -> Async.return true) ~token:(fun () -> Some "t") connection);
        check_true "in the config log" (List.exists (fun m -> contains m "boom secret") !logged) );
    ( "the handler's live node marks its action answers",
      fun () ->
        let node = Server.Live.node () in
        ignore (Server.Live.use_bus ~node ~name:"second" (Server.Live.memory_bus (Server.Live.memory ())));
        let headers = [ ("content-type", "application/json"); ("origin", "http://app.example"); ("host", "app.example") ] in
        let r = request ~meth:`POST ~headers ~body:"null" "/_yuka/action/whoami" in
        match Async.status (Cycle.handler ~node config Cycle_server.Yuka_routes.app r) with
        | Async.Done r -> check_true "mark" (contains r.body {|"live":["second",0]|})
        | _ -> Alcotest.fail "pending" );
  ]

let loaders =
  [
    ( "a fallback that fails still answers 500",
      fun () ->
        let a = call (request "/later") in
        log_hook := (fun _ _ -> failwith "log down");
        App.finish_slow "explode";
        match Async.status a with
        | Async.Done r ->
            check_status r 500;
            Alcotest.(check string) "plain" "Internal Server Error" r.body
        | _ -> Alcotest.fail "the request hangs" );
    ( "loader-free layers are built once",
      fun () ->
        let first_layer route =
          match Cycle_server.Yuka_routes.resolve (Server.Testing.request ()) route with
          | Server.Generated.Page { load; _ } -> (
              match Async.status (load ()) with
              | Async.Done (Ok plan) -> List.hd plan.layers
              | _ -> Alcotest.fail "no plan")
          | Server.Generated.Handler _ -> Alcotest.fail "not a page"
        in
        let a = first_layer (`Page Cycle_shared.Routes.Plain) in
        let b = first_layer (`Page Cycle_shared.Routes.Home) in
        check_true "same value" (a == b) );
    ( "loaders start before either resolves",
      fun () ->
        let a = call (request "/team/wait/1") in
        check_true "pending" (Async.status a = Async.Pending);
        check_events [ "outer"; "inner"; "squad start"; "profile start" ];
        Alcotest.(check int) "two waiting" 2 (List.length !App.waiting);
        List.iter (fun resolve -> resolve ()) !App.waiting;
        match Async.status a with
        | Async.Done r ->
            check_status r 200;
            check_true "both results" (contains r.body "squad late")
        | _ -> Alcotest.fail "not done" );
    ( "loader Not_found is 404 inside the fallback layers",
      fun () ->
        let r = get "/team/a/404" in
        check_status r 404;
        check_header r "cache-control" [ "no-store" ];
        check_header r "x-a" [ "root" ];
        check_true "root layout" (contains r.body {|class="root"|});
        check_true "no team layout" (not (contains r.body {|class="team"|}));
        check_true "page" (contains r.body "missing /team/a/404") );
    ( "loader exception is 500 with no message and one log",
      fun () ->
        let r = get "/boom" in
        check_status r 500;
        check_header r "cache-control" [ "no-store" ];
        check_true "error page" (contains r.body "error page");
        check_true "no message" (not (contains r.body "secret"));
        Alcotest.(check int) "one log" 1 (List.length !logged) );
    ( "failed loader Async is 500",
      fun () ->
        let r = get "/team/a/500" in
        check_status r 500;
        Alcotest.(check (list string)) "log" [ "loader secret" ] !logged );
  ]

let console_calls () =
  Yuka.Console.log "l";
  Yuka.Console.info "i";
  Yuka.Console.warn "w";
  Yuka.Console.error "e";
  Yuka.Console.debug "d"

let leveled got level m =
  let name = match level with `Error -> "error" | `Warn -> "warn" | `Info -> "info" | `Debug -> "debug" in
  got := (name ^ " " ^ m) :: !got

let console_levels = [ "info l"; "info i"; "warn w"; "error e"; "debug d" ]

let render =
  [
    ( "Console during a request goes to the log of the config",
      fun () ->
        let r = request "/" in
        let got = ref [] in
        log_hook := leveled got;
        App.in_home := console_calls;
        (match Async.status (call r) with
        | Async.Done r -> check_status r 200
        | _ -> Alcotest.fail "no response");
        Alcotest.(check (list string)) "levels" console_levels (List.rev !got) );
    ( "Console outside a request goes to the default sink",
      fun () ->
        let got = ref [] in
        Server.set_default_log (leveled got);
        console_calls ();
        Server.set_default_log (fun _ m -> prerr_endline m);
        Alcotest.(check (list string)) "levels" console_levels (List.rev !got) );
    ( "a failed render waits for the writes in flight",
      fun () ->
        past_limit ();
        held_writes := [];
        let a = Held.handler config Cycle_server.Yuka_routes.app (request "/slow") in
        let ended =
          match Async.status a with
          | Async.Done r ->
              check_status r.Held_adapter.reply 200;
              r.ended
          | _ -> Alcotest.fail "no response"
        in
        App.finish_slow "explode";
        Alcotest.(check int) "one write held" 1 (List.length !held_writes);
        check_true "not ended while a write is held" (Async.status ended = Async.Pending);
        List.iter (fun (_, resolve) -> resolve ()) !held_writes;
        check_true "ended" (Async.status ended = Async.Done ());
        Alcotest.(check int) "one log" 1 (List.length (render_logs ())) );
    ( "a failed render writes nothing after the stream ended",
      fun () ->
        past_limit ();
        held_writes := [];
        stream_ended := false;
        late_writes := 0;
        let a = Held.handler config Cycle_server.Yuka_routes.app (request "/twice") in
        let ended =
          match Async.status a with
          | Async.Done r -> r.Held_adapter.ended
          | _ -> Alcotest.fail "no response"
        in
        App.finish_slow "ready";
        App.finish_second "explode";
        let rec release n =
          match !held_writes with
          | [] -> n
          | (_, resolve) :: rest ->
              held_writes := rest;
              resolve ();
              if !held_writes <> [] then
                check_true "not ended while a write is held" (Async.status ended = Async.Pending);
              release (n + 1)
        in
        let written = release 0 in
        Alcotest.(check int) "shell and the first fill" 2 written;
        Alcotest.(check int) "no write after the end" 0 !late_writes;
        check_true "ended" (Async.status ended = Async.Done ()) );
    ( "no aria-current inside an island",
      fun () ->
        let r = get "/islands" in
        Alcotest.(check int) "only the layout link" 1 (count r.body "aria-current");
        check_true "outside the island" (index r.body "aria-current" < index r.body "<yuka-island") );
    ( "no module script without islands",
      fun () ->
        let r = get "/plain" in
        check_true "no script" (not (contains r.body "<script type=\"module\""));
        check_true "import map stays" (contains r.body "importmap") );
    ( "0 bytes of JavaScript without islands or fills",
      fun () ->
        let r = get "/plain" in
        Alcotest.(check int) "no script but the import map and the speculation rules" 0
          (count r.body "<script" - count r.body {|<script type="importmap">|}
          - count r.body {|<script type="speculationrules">|});
        check_true "import map" (contains r.body {|<script type="importmap">|});
        check_true "no fill script" (not (contains r.body "__yukaFill"));
        check_true "no preload" (not (contains r.body "modulepreload")) );
    ( "the fill script is sent when a fill is pending",
      fun () ->
        let a = Past.handler config Cycle_server.Yuka_routes.app (request "/slow") in
        App.finish_slow "ready";
        match Async.status a with
        | Async.Done r ->
            check_true "fill script" (contains r.body Yuka.Private.fill_script);
            check_true "before the shell" (index r.body Yuka.Private.fill_script < index r.body "wait")
        | _ -> Alcotest.fail "not done" );
    ( "one module script, before the first island",
      fun () ->
        let r = get "/islands" in
        Alcotest.(check int) "one" 1 (count r.body "<script type=\"module\"");
        let script = index r.body {|<script type="module" async src="/_yuka/app/app/main.js"></script>|} in
        check_true "found" (script >= 0);
        check_true "before the island" (script < index r.body "<yuka-island");
        check_true "after the content before it" (script > index r.body "before");
        check_true "preload" (contains r.body {|<link rel="modulepreload" href="/_yuka/app/app/counter.js">|}) );
    ( "the module script stays when a Catch drops the first island",
      fun () ->
        let req = request "/islands" in
        App.fail_first := true;
        let r = match Async.status (call req) with Async.Done v -> v | _ -> Alcotest.fail "pending" in
        check_true "fallback" (contains r.body "lost server error");
        check_true "island Counter dropped" (not (contains r.body {|data-name="Counter"|}));
        Alcotest.(check int) "one module script" 1 (count r.body "<script type=\"module\"");
        check_true "before the island" (index r.body "<script type=\"module\"" < index r.body "<yuka-island");
        Alcotest.(check int) "logged" 1 (List.length !logged) );
    ( "outlets nest in layer order",
      fun () ->
        let r = get "/team/a/1" in
        let l0 = index r.body {|<yuka-outlet data-k="L0" style="display:contents">|} in
        let team = index r.body {|class="team"|} in
        let l1 = index r.body {|<yuka-outlet data-k="L1/a#|} in
        let page = index r.body "a 1 of a" in
        check_true "order" (0 <= l0 && l0 < team && team < l1 && l1 < page);
        let r = get "/team/a%2Fb/1" in
        check_true "key is encoded" (contains r.body {|data-k="L1/a%2Fb#|}) );
    ( "aria-current only on the exact path",
      fun () ->
        let r = get "/plain?x=1" in
        check_true "exact" (contains r.body {|<a href="/plain" aria-current="page">|});
        Alcotest.(check int) "once" 1 (count r.body "aria-current");
        let r = get "/" in
        check_true "home" (contains r.body {|<a href="/" aria-current="page">|});
        Alcotest.(check int) "once" 1 (count r.body "aria-current") );
    ( "aria-current on a typed link whose param has path characters",
      fun () ->
        let r = typed config "/org/@david/x/1" in
        check_status r 200;
        check_true "at sign" (contains r.body {|<a href="/org/@david/x/1" aria-current="page">self</a>|});
        let r = typed config "/org/a&b'c=d/x/1" in
        check_status r 200;
        check_true "ampersand" (contains r.body {|<a href="/org/a&amp;b'c=d/x/1" aria-current="page">self</a>|}) );
    ( "title, styles and the document",
      fun () ->
        let r = get "/plain" in
        check_true "doctype" (String.starts_with ~prefix:"<!DOCTYPE html>" r.body);
        check_true "title" (contains r.body "<title>Plain</title>");
        check_true "style" (contains r.body {|<link rel="stylesheet" href="/static/s.css">|});
        check_true "end" (String.ends_with ~suffix:"</body></html>" r.body) );
    ( "streamed fill",
      fun () ->
        let a = Past.handler config Cycle_server.Yuka_routes.app (request "/slow") in
        check_true "pending" (Async.status a = Async.Pending);
        App.finish_slow "ready";
        match Async.status a with
        | Async.Done r ->
            check_status r 200;
            check_true "loading first" (index r.body "wait" < index r.body "<template data-yuka-fill");
            check_true "filled" (contains r.body "ready</template>");
            check_true "end" (String.ends_with ~suffix:"</body></html>" r.body)
        | _ -> Alcotest.fail "not done" );
    ( "error after the first write ends the stream and logs",
      fun () ->
        let a = Past.handler config Cycle_server.Yuka_routes.app (request "/slow") in
        App.finish_slow "explode";
        match Async.status a with
        | Async.Done r ->
            check_status r 200;
            check_true "shell sent" (contains r.body "wait");
            check_true "no end" (not (String.ends_with ~suffix:"</body></html>" r.body));
            Alcotest.(check int) "one log" 1 (List.length (render_logs ()))
        | _ -> Alcotest.fail "not done" );
    ( "a settled page is one string, a page with a pending Await streams",
      fun () ->
        let kind target =
          past_limit ();
          match Async.status (Raw.handler config Cycle_server.Yuka_routes.app (request target)) with
          | Async.Done { body = Server.String text; status; _ } ->
              Printf.sprintf "string %d %b" status (String.ends_with ~suffix:"</body></html>" text)
          | Async.Done { body = Server.Fixed { length; write }; status; _ } ->
              let text = Server.fixed_to_string ~length write in
              Printf.sprintf "string %d %b" status (String.ends_with ~suffix:"</body></html>" text)
          | Async.Done { body = Server.Stream _; status; _ } -> Printf.sprintf "stream %d" status
          | _ -> "other"
        in
        Alcotest.(check string) "settled" "string 200 true" (kind "/plain");
        Alcotest.(check string) "pending" "stream 200" (kind "/slow") );
    ( "a render failure before the shell is written is the 500 page",
      fun () ->
        raw_sleep := (fun _ -> Async.return ());
        let a = Raw.handler config Cycle_server.Yuka_routes.app (request "/slow") in
        match Async.status a with
        | Async.Done r ->
            check_status { status = r.status; headers = r.headers; body = "" } 500;
            check_header { status = r.status; headers = r.headers; body = "" } "cache-control" [ "no-store" ];
            Alcotest.(check int) "one log" 1 (List.length !logged)
        | _ -> Alcotest.fail "no response" );
    ( "shell exception is the 500 page",
      fun () ->
        let r = get "/broken" in
        check_status r 500;
        check_true "error page" (contains r.body "error page");
        check_true "no message" (not (contains r.body "secret"));
        Alcotest.(check (list string)) "log" [ "Failure(\"shell secret\")" ] !logged );
    ( "a bot gets the settled page, a person gets the stream",
      fun () ->
        let settled agent =
          let a = Past.handler config Cycle_server.Yuka_routes.app (request ~headers:[ ("User-Agent", agent) ] "/slow") in
          let pending = Async.status a = Async.Pending in
          App.finish_slow "ready";
          match Async.status a with
          | Async.Done r ->
              check_status r 200;
              check_true "doctype" (String.starts_with ~prefix:"<!DOCTYPE html>" r.body);
              check_true "end" (String.ends_with ~suffix:"</body></html>" r.body);
              check_true "filled" (contains r.body "ready");
              pending && (not (contains r.body "wait")) && (not (contains r.body "__yukaFill"))
              && not (contains r.body "data-yuka-fill")
          | _ -> Alcotest.fail "not done"
        in
        check_true "googlebot" (settled "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)");
        check_true "bingbot" (settled "Mozilla/5.0 (compatible; bingbot/2.0)");
        check_true "browser streams"
          (not (settled "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/120.0 Safari/537.36"));
        let a = Past.handler config Cycle_server.Yuka_routes.app (request "/slow") in
        App.finish_slow "ready";
        match Async.status a with
        | Async.Done r -> check_true "no agent streams" (contains r.body "<template data-yuka-fill")
        | _ -> Alcotest.fail "not done" );
    ( "bots of the config replace the default list",
      fun () ->
        let config = config_with ~assets:modules ~bots:[ "MyCrawler" ] () in
        let body agent =
          let a = Past.handler config Cycle_server.Yuka_routes.app (request ~headers:[ ("User-Agent", agent) ] "/slow") in
          App.finish_slow "ready";
          match Async.status a with Async.Done r -> r.body | _ -> Alcotest.fail "not done"
        in
        check_true "own pattern, any case" (not (contains (body "mycrawler/1.0") "data-yuka-fill"));
        check_true "default pattern off" (contains (body "Googlebot/2.1") "data-yuka-fill");
        let config = config_with ~assets:modules ~bots:[] () in
        let a = Past.handler config Cycle_server.Yuka_routes.app (request ~headers:[ ("User-Agent", "Googlebot/2.1") ] "/slow") in
        App.finish_slow "ready";
        match Async.status a with
        | Async.Done r -> check_true "empty list streams" (contains r.body "data-yuka-fill")
        | _ -> Alcotest.fail "not done" );
    ( "Yuka-Navigate gives the settled document",
      fun () ->
        let a = call (request ~headers:[ ("Yuka-Navigate", "1") ] "/slow") in
        check_true "waits for the fill" (Async.status a = Async.Pending);
        App.finish_slow "ready";
        match Async.status a with
        | Async.Done r ->
            check_true "doctype" (String.starts_with ~prefix:"<!DOCTYPE html>" r.body);
            check_true "settled" (contains r.body "ready");
            check_true "no fill script" (not (contains r.body "__yukaFill"))
        | _ -> Alcotest.fail "not done" );
    ( "Yuka-Navigate: an await that settles within the budget gives one settled answer",
      fun () ->
        let timers = ref [] in
        (raw_sleep :=
           fun s ->
             let a, resolve, _ = Async.make () in
             timers := (s, resolve) :: !timers;
             a);
        let a = Raw.handler config Cycle_server.Yuka_routes.app (request ~headers:[ ("Yuka-Navigate", "L0") ] "/slow") in
        Alcotest.(check (list (float 0.))) "a short budget and the timeout" [ 0.1; 10. ]
          (List.sort compare (List.map fst !timers));
        App.finish_slow "ready";
        match Async.status a with
        | Async.Done { body = Server.String text; headers; _ } ->
            let r = { status = 200; headers; body = text } in
            check_header r "yuka-stream" [];
            check_header r "content-type" [ "text/html; charset=utf-8" ];
            check_true "settled" (contains text "ready");
            check_true "no loading" (not (contains text "wait"))
        | _ -> Alcotest.fail "not one string" );
    ( "Yuka-Navigate: an await past the budget streams the shell, then each fill",
      fun () ->
        let budget = ref ignore in
        (raw_sleep :=
           fun s ->
             let a, resolve, _ = Async.make () in
             if s < 1. then budget := (let earlier = !budget in fun () -> earlier (); resolve ());
             a);
        let streamed keys =
          let a = Raw.handler config Cycle_server.Yuka_routes.app (request ~headers:[ ("Yuka-Navigate", keys) ] "/slow") in
          check_true "waits for the budget" (Async.status a = Async.Pending);
          !budget ();
          match Async.status a with
          | Async.Done { body = Server.Stream f; headers; status } ->
              let b = Buffer.create 64 in
              let ended = f (fun s -> Buffer.add_string b s; Async.return ()) in
              let shell = Buffer.contents b in
              App.finish_slow "ready";
              check_true "ended" (Async.status ended = Async.Done ());
              ({ status; headers; body = "" }, shell, Buffer.contents b)
          | _ -> Alcotest.fail "not a stream"
        in
        let r, shell, body = streamed "L0" in
        check_status r 200;
        check_header r "yuka-stream" [ "1" ];
        check_header r "content-type" [ "application/x-ndjson; charset=utf-8" ];
        check_header r "yuka-outlet" [ "L0" ];
        Alcotest.(check string) "shell line"
          ({|"\u003c!--[L0-s1-->wait\u003c!--]-->\u003ctemplate data-yuka-failed=\"L0-s1\">\u003c/template>"|} ^ "\n")
          shell;
        Alcotest.(check string) "then the fill and the end" (shell ^ {|["L0-s1","ready"]|} ^ "\n[]\n") body;
        check_true "the failed view that raised is logged"
          (List.exists (fun m -> contains m "await L0-s1 failed view failed") !logged);
        let r, shell, body = streamed "-" in
        check_header r "yuka-outlet" [];
        check_true "full document" (String.starts_with ~prefix:{|"\u003c!DOCTYPE html>|} shell);
        check_true "no fill script" (not (contains body "__yukaFill"));
        check_true "fill" (String.ends_with ~suffix:("\n" ^ {|["s1","ready"]|} ^ "\n[]\n") body) );
    ( "Yuka-Navigate: an island that first comes in a streamed fill does not repeat the route script",
      fun () ->
        let budget = ref ignore in
        (raw_sleep :=
           fun s ->
             let a, resolve, _ = Async.make () in
             if s < 1. then budget := (let earlier = !budget in fun () -> earlier (); resolve ());
             a);
        let a = Raw.handler config Cycle_server.Yuka_routes.app (request ~headers:[ ("Yuka-Navigate", "L0") ] "/slow") in
        !budget ();
        match Async.status a with
        | Async.Done { body = Server.Stream f; _ } ->
            let b = Buffer.create 64 in
            let ended = f (fun s -> Buffer.add_string b s; Async.return ()) in
            App.finish_slow "island";
            check_true "ended" (Async.status ended = Async.Done ());
            let body = Buffer.contents b in
            check_true "the fill has the island" (contains body {|data-name=\"Late\"|});
            Alcotest.(check int) "no route script" 0 (count body {|data-yuka-context=\"route\"|})
        | _ -> Alcotest.fail "not a stream" );
    ( "Yuka-Navigate: a fill that fails after the shell ends the stream without the end line",
      fun () ->
        let budget = ref ignore in
        (raw_sleep :=
           fun s ->
             let a, resolve, _ = Async.make () in
             if s < 1. then budget := (let earlier = !budget in fun () -> earlier (); resolve ());
             a);
        let a = Raw.handler config Cycle_server.Yuka_routes.app (request ~headers:[ ("Yuka-Navigate", "L0") ] "/slow") in
        !budget ();
        match Async.status a with
        | Async.Done { body = Server.Stream f; _ } ->
            let b = Buffer.create 64 in
            let ended = f (fun s -> Buffer.add_string b s; Async.return ()) in
            App.finish_slow "explode";
            check_true "ended" (Async.status ended = Async.Done ());
            Alcotest.(check int) "only the shell line" 1 (count (Buffer.contents b) "\n");
            Alcotest.(check int) "one log" 1 (List.length (render_logs ()))
        | _ -> Alcotest.fail "not a stream" );
  ]

let blocking =
  let timers () =
    let started = ref [] in
    (raw_sleep :=
       fun s ->
         let a, resolve, _ = Async.make () in
         started := (s, resolve) :: !started;
         a);
    started
  in
  let fire started limit = List.iter (fun (s, resolve) -> if s = limit then resolve ()) !started in
  let open_stream (a : Server.response Async.t) =
    match Async.status a with
    | Async.Done { body = Server.Stream f; headers; status } ->
        let b = Buffer.create 64 in
        let ended = f (fun s -> Buffer.add_string b s; Async.return ()) in
        ({ status; headers; body = "" }, b, ended)
    | Async.Done { body = Server.String _; _ } -> Alcotest.fail "one string, not a stream"
    | _ -> Alcotest.fail "no response"
  in
  let one_string (a : Server.response Async.t) =
    match Async.status a with
    | Async.Done { body = Server.String text; headers; status } -> { status; headers; body = text }
    | Async.Done { body = Server.Fixed { length; write }; headers; status } ->
        { status; headers; body = Server.fixed_to_string ~length write }
    | Async.Done { body = Server.Stream _; _ } -> Alcotest.fail "a stream, not one string"
    | _ -> Alcotest.fail "no response"
  in
  let navigate target = Raw.handler config Cycle_server.Yuka_routes.app (request ~headers:[ ("Yuka-Navigate", "L0") ] target) in
  let load target = Raw.handler config Cycle_server.Yuka_routes.app (request target) in
  [
    ( "a first load waits for a value that settles within its limit and sends it in the page",
      fun () ->
        let started = timers () in
        let a = load "/slow" in
        check_true "waits" (Async.status a = Async.Pending);
        Alcotest.(check (list (float 0.))) "the default limit and the timeout" [ 0.1; 10. ]
          (List.sort compare (List.map fst !started));
        App.finish_slow "ready";
        let r = one_string a in
        check_true "value in the page" (contains r.body "ready");
        check_true "no loading" (not (contains r.body "wait"));
        check_true "no fill" (not (contains r.body "data-yuka-fill"));
        check_true "no fill script" (not (contains r.body "__yukaFill")) );
    ( "a first load past the limit sends the page with loading, then the fill",
      fun () ->
        let started = timers () in
        let a = load "/slow" in
        fire started 0.1;
        let _, b, ended = open_stream a in
        check_true "loading" (contains (Buffer.contents b) "<!--[s1-->wait<!--]-->");
        check_true "fill script" (contains (Buffer.contents b) "__yukaFill");
        App.finish_slow "ready";
        check_true "ended" (Async.status ended = Async.Done ());
        check_true "fill" (contains (Buffer.contents b) {|<template data-yuka-fill="s1">ready</template>|}) );
    ( "Yuka-Navigate: Yes and a fast Timeout are in the page, No is loading, and the page does not wait for No",
      fun () ->
        let started = timers () in
        let a = navigate "/blocking" in
        Alcotest.(check (list (float 0.))) "one limit for the Timeout value and the timeout" [ 0.5; 10. ]
          (List.sort compare (List.map fst !started));
        App.finish_fast "fast";
        check_true "waits for Yes" (Async.status a = Async.Pending);
        App.finish_slow "first";
        let r, b, ended = open_stream a in
        check_header r "yuka-stream" [ "1" ];
        Alcotest.(check string) "shell line"
          ({|"\u003cmain>first\u003c!--[L0-s2-->wait\u003c!--]-->fast\u003c/main>\u003ctemplate data-yuka-failed=\"L0-s2\">failed\u003c/template>"|} ^ "\n")
          (Buffer.contents b);
        App.finish_second "second";
        check_true "ended" (Async.status ended = Async.Done ());
        check_true "then the No value"
          (String.ends_with ~suffix:("\n" ^ {|["L0-s2","second"]|} ^ "\n[]\n") (Buffer.contents b)) );
    ( "a first load follows the same rule as a navigation",
      fun () ->
        ignore (timers ());
        let a = load "/blocking" in
        App.finish_fast "fast";
        check_true "waits for Yes" (Async.status a = Async.Pending);
        App.finish_slow "first";
        let _, b, ended = open_stream a in
        check_true "shell" (contains (Buffer.contents b) "<main>first<!--[s2-->wait<!--]-->fast</main>");
        check_true "fill script" (contains (Buffer.contents b) "__yukaFill");
        App.finish_second "second";
        check_true "ended" (Async.status ended = Async.Done ());
        check_true "then the No value" (contains (Buffer.contents b) {|<template data-yuka-fill="s2">second</template>|}) );
    ( "a failed Yes value shows failed in the page, on a first load and a navigation",
      fun () ->
        let shell target headers =
          ignore (timers ());
          let a = Raw.handler config Cycle_server.Yuka_routes.app (request ~headers target) in
          App.finish_fast "fast";
          App.fail_slow "down";
          let _, b, _ = open_stream a in
          Buffer.contents b
        in
        check_true "first load" (contains (shell "/blocking" []) "<main>failed<!--[s2-->wait<!--]-->fast</main>");
        check_true "navigation"
          (contains (shell "/blocking" [ ("Yuka-Navigate", "L0") ]) {|\u003cmain>failed\u003c!--[L0-s2-->wait\u003c!--]-->fast\u003c/main>|}) );
    ( "a Timeout value past its limit is loading; the page waits for the largest limit",
      fun () ->
        let started = timers () in
        let a = navigate "/blocking" in
        App.finish_slow "first";
        check_true "waits for the Timeout value" (Async.status a = Async.Pending);
        fire started 0.5;
        let _, b, _ = open_stream a in
        check_true "Timeout value loading" (contains (Buffer.contents b) {|\u003cmain>first\u003c!--[L0-s2-->wait\u003c!--]-->\u003c!--[L0-s3-->wait\u003c!--]-->\u003c/main>|}) );
    ( "a No value that settles before the page is sent is in the page",
      fun () ->
        ignore (timers ());
        let a = load "/blocking" in
        App.finish_second "second";
        App.finish_fast "fast";
        App.finish_slow "first";
        let r = one_string a in
        check_true "all in the page" (contains r.body "<main>firstsecondfast</main>");
        check_true "no fill script" (not (contains r.body "__yukaFill")) );
    ( "a shared page waits for every value, whatever blocking says",
      fun () ->
        let settled headers =
          let started = timers () in
          let a = Raw.handler config Cycle_server.Yuka_routes.app (request ~headers "/blocking-public") in
          App.finish_slow "first";
          fire started 0.5;
          check_true "waits for No" (Async.status a = Async.Pending);
          App.finish_second "second";
          check_true "waits for the Timeout value" (Async.status a = Async.Pending);
          App.finish_fast "fast";
          let r = one_string a in
          check_header r "yuka-stream" [];
          check_true "all values" (contains r.body "first" && contains r.body "second" && contains r.body "fast")
        in
        settled [];
        settled [ ("Yuka-Navigate", "L0") ] );
  ]

let late_and_shared =
  let with_budget () =
    let budget = ref ignore in
    (raw_sleep :=
       fun s ->
         let a, resolve, _ = Async.make () in
         if s < 1. then budget := (let earlier = !budget in fun () -> earlier (); resolve ());
         a);
    budget
  in
  let stream_end (a : Server.response Async.t) =
    match Async.status a with
    | Async.Done { body = Server.Stream f; _ } -> f (fun _ -> Async.return ())
    | _ -> Alcotest.fail "not a stream"
  in
  [
    ( "a public page with a Live.make in a late fill waits and is sent private, no-store",
      fun () ->
        let settled headers target =
          let budget = with_budget () in
          let a =
            Raw.handler config Cycle_server.Yuka_routes.app
              (request ~headers:(("x-user", "ann") :: headers) target)
          in
          !budget ();
          check_true "waits for the fill" (Async.status a = Async.Pending);
          App.finish_slow "live";
          match Async.status a with
          | Async.Done { body = Server.String text; headers; status } ->
              let r = { status; headers; body = text } in
              check_header r "cache-control" [ "private, no-store" ];
              check_header r "yuka-stream" [];
              check_true "live data" (contains text "data secret of ann")
          | _ -> Alcotest.fail "not one string"
        in
        settled [ ("Yuka-Navigate", "L0") ] "/slow-public";
        settled [] "/slow-public" );
    ( "a page without a shared cache rule still streams",
      fun () ->
        let streams headers =
          let budget = with_budget () in
          let a = Raw.handler config Cycle_server.Yuka_routes.app (request ~headers "/slow") in
          !budget ();
          match Async.status a with
          | Async.Done { body = Server.Stream _; _ } -> ()
          | _ -> Alcotest.fail "not a stream"
        in
        streams [ ("Yuka-Navigate", "L0") ];
        streams [] );
    ( "a logger that raises still ends the stream",
      fun () ->
        let ended headers =
          let budget = with_budget () in
          let a = Raw.handler config Cycle_server.Yuka_routes.app (request ~headers "/slow") in
          log_hook := (fun _ _ -> failwith "log down");
          !budget ();
          let ended = stream_end a in
          App.finish_slow "explode";
          check_true "ended" (Async.status ended = Async.Done ())
        in
        ended [ ("Yuka-Navigate", "L0") ];
        ended [] );
    ( "Yuka-Navigate: a failed render waits for the writes in flight",
      fun () ->
        let budget = with_budget () in
        held_writes := [];
        stream_ended := false;
        late_writes := 0;
        let a =
          Held.handler config Cycle_server.Yuka_routes.app (request ~headers:[ ("Yuka-Navigate", "L0") ] "/twice")
        in
        !budget ();
        let ended =
          match Async.status a with
          | Async.Done r -> r.Held_adapter.ended
          | _ -> Alcotest.fail "no response"
        in
        App.finish_slow "ready";
        App.finish_second "explode";
        let rec release n =
          match !held_writes with
          | [] -> n
          | (_, resolve) :: rest ->
              check_true "not ended while a write is held" (Async.status ended = Async.Pending);
              held_writes := rest;
              resolve ();
              release (n + 1)
        in
        let written = release 0 in
        Alcotest.(check int) "the shell line and the first fill" 2 written;
        Alcotest.(check int) "no write after the end" 0 !late_writes;
        check_true "ended" (Async.status ended = Async.Done ()) );
  ]

let navigation =
  let nav keys target = get ~headers:[ ("Yuka-Navigate", keys) ] target in
  let build = Server.Adapter.build_id config Cycle_server.Yuka_routes.app in
  [
    ( "shared root layout: partial with the page body",
      fun () ->
        let r = nav "L0" "/plain" in
        check_status r 200;
        check_header r "yuka-outlet" [ "L0" ];
        check_header r "yuka-build" [ build ];
        check_header r "yuka-title" [ "Plain" ];
        check_header r "content-type" [ "text/html; charset=utf-8" ];
        check_header r "vary" [ "Yuka-Navigate, Yuka-Prefetch, Yuka-Overlay" ];
        check_header r "x-frame-options" [ "DENY" ];
        Alcotest.(check string) "body"
          "<p>plain</p>"
          r.body );
    ( "the deepest shared layout is the outlet",
      fun () ->
        let r = nav "L0 L2/acme" "/org/acme/x/2" in
        check_header r "yuka-outlet" [ "L2/acme" ];
        check_true "no org layout" (not (contains r.body {|class="org"|}));
        check_true "page" (contains r.body "acme 2 item") );
    ( "a layout that takes a loader result is kept while the result stays the same",
      fun () ->
        let key body =
          let start = index body {|data-k="L1/|} + String.length {|data-k="|} in
          String.sub body start (String.index_from body start '"' - start)
        in
        let a = key (get "/team/a/1").body in
        check_true "the key has a digest of the result" (String.starts_with ~prefix:"L1/a#" a && String.length a = 37);
        let r = nav ("L0 " ^ a) "/team/a/2" in
        check_header r "yuka-outlet" [ a ];
        check_true "no team layout" (not (contains r.body {|class="team"|}));
        check_true "page" (contains r.body "a 2 of a");
        App.Loaders.squad_version := " v2";
        let r = nav ("L0 " ^ a) "/team/a/2" in
        App.Loaders.squad_version := "";
        check_header r "yuka-outlet" [ "L0" ];
        check_true "team layout with the new result" (contains r.body {|<section class="team">squad of a v2|});
        check_true "a new key" (not (contains r.body a));
        let r = nav ("L0 " ^ a) "/team/b/1" in
        check_header r "yuka-outlet" [ "L0" ];
        check_true "team layout of another team" (contains r.body {|<yuka-outlet data-k="L1/b#|}) );
    ( "data_key: a digest of equal data is equal, and data that Marshal refuses never matches",
      fun () ->
        let k = Server.Generated.data_key in
        Alcotest.(check string) "equal data" (k "L0" ("a", [ 1 ])) (k "L0" ("a", [ 1 ]));
        check_true "other data" (k "L0" ("a", [ 1 ]) <> k "L0" ("a", [ 2 ]));
        check_true "not a plain digest"
          (k "L0" ("a", [ 1 ]) <> "L0#" ^ Digest.to_hex (Digest.string (Marshal.to_string ("a", [ 1 ]) [ Marshal.Closures ])));
        Alcotest.(check string) "a custom block" "L0#-" (k "L0" (Mutex.create ())) );
    ( "unknown, empty or old keys give a full document with the build",
      fun () ->
        List.iter
          (fun keys ->
            let r = nav keys "/plain" in
            check_header r "yuka-outlet" [];
            check_header r "yuka-build" [ build ];
            check_true "document" (String.starts_with ~prefix:"<!DOCTYPE html>" r.body);
            check_true "meta" (contains r.body ({|<meta name="yuka-build" content="|} ^ build ^ {|">|})))
          [ "X0"; ""; "-"; "1"; "L1/a" ] );
    ( "Yuka-Overlay and a shared layer: the overlay page cut out of the innermost outlet",
      fun () ->
        let r = get ~headers:[ ("Yuka-Navigate", "L0"); ("Yuka-Overlay", "1") ] "/org/acme/x/2" in
        check_status r 200;
        check_header r "yuka-layer" [ "overlay" ];
        check_header r "yuka-outlet" [];
        check_header r "yuka-title" [ "Dialog" ];
        check_header r "yuka-build" [ build ];
        check_true "overlay page" (contains r.body "<dialog>dialog acme 2 item");
        check_true "no layout" (not (contains r.body {|class="org"|} || contains r.body {|class="root"|}));
        check_true "no route script" (not (contains r.body {|data-yuka-context="route"|}));
        check_true "ids start with overlay-" (contains r.body {|data-id="overlay-i1"|}) );
    ( "without Yuka-Overlay, or with no shared layer, an overlay route gives the page",
      fun () ->
        let r = nav "L0" "/org/acme/x/2" in
        check_header r "yuka-layer" [];
        check_header r "yuka-outlet" [ "L0" ];
        check_true "page in its layout" (contains r.body {|class="org"|} && contains r.body "acme 2 item");
        check_true "no dialog" (not (contains r.body "dialog"));
        let r = get ~headers:[ ("Yuka-Navigate", "X0"); ("Yuka-Overlay", "1") ] "/org/acme/x/2" in
        check_header r "yuka-layer" [];
        check_true "full document" (String.starts_with ~prefix:"<!DOCTYPE html>" r.body);
        check_true "no dialog in the document" (not (contains r.body "dialog"));
        let r = get ~headers:[ ("Yuka-Overlay", "1") ] "/org/acme/x/2" in
        check_header r "yuka-layer" [];
        check_true "a direct load is the full page" (contains r.body {|class="org"|} && not (contains r.body "dialog"));
        let r = get ~headers:[ ("Yuka-Navigate", "L0"); ("Yuka-Overlay", "1") ] "/plain" in
        check_header r "yuka-layer" [];
        check_header r "yuka-outlet" [ "L0" ] );
    ( "ids in a partial start with the outlet key",
      fun () ->
        let r = nav "L0" "/islands" in
        check_true "island id" (contains r.body {|data-id="L0-i1"|});
        check_true "props id" (contains r.body {|data-yuka-props="L0-i2"|});
        check_true "no module script" (not (contains r.body "<script type=\"module\""));
        check_true "no bare id" (not (contains r.body {|data-id="i1"|})) );
    ( "a 404 partial keeps its status",
      fun () ->
        let r = nav "L0" "/nowhere" in
        check_status r 404;
        check_header r "yuka-outlet" [ "L0" ];
        check_header r "cache-control" [ "no-store" ];
        check_true "page" (contains r.body "missing /nowhere") );
    ( "the title header is percent-encoded UTF-8",
      fun () ->
        let r = nav "L0" "/find" in
        check_header r "yuka-title" [ "Caf%C3%A9%20%E2%9C%93" ] );
    ( "lang and html attributes: on <html> in a document, in Yuka-Html in an outlet answer",
      fun () ->
        let shell = {|<!DOCTYPE html><html lang="es" data-theme="a&quot;b"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>|} in
        check_true "streamed document" (String.starts_with ~prefix:shell (get "/find").body);
        let r = nav "X0" "/find" in
        check_true "full-document navigation answer" (String.starts_with ~prefix:shell r.body);
        check_header r "yuka-html" [];
        check_header (nav "L0" "/find") "yuka-html" [ "%20lang%3D%22es%22%20data-theme%3D%22a%26quot%3Bb%22" ];
        check_header (nav "L0" "/plain") "yuka-html" [];
        check_true "no attributes"
          (String.starts_with
             ~prefix:{|<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Plain</title>|}
             (get "/plain").body) );
    ( "typed head: the ~head of the groups merged below the page, escaped, in the document and in an outlet answer",
      fun () ->
        let tags =
          {|<meta name="description" content="Item" data-yuka-head><meta name="robots" content="noindex" data-yuka-head><link rel="canonical" href="https://example.com/x?a=1&amp;b=&quot;2&quot;" data-yuka-head><link rel="alternate" hreflang="es" href="/es/x" data-yuka-head><meta property="og:image" content="/a.png" data-yuka-head><meta property="og:image" content="/b.png" data-yuka-head><meta property="og:title" content="Item &quot;2&quot;" data-yuka-head><meta name="twitter:card" content="summary" data-yuka-head><script type="application/ld+json" data-yuka-head>{"@type":"Organization","name":"\u003c/script>\u003cb>"}</script><script type="application/ld+json" data-yuka-head>{"@type":"Article"}</script>|}
        in
        let r = get "/org/acme/x/2" in
        check_true "layout title" (contains r.body "<title>Org acme</title>");
        check_true "merged tags in the head" (contains r.body ({|<meta name="yuka-prefetch" content="idle">|} ^ tags ^ {|<link rel="stylesheet"|}));
        let r = nav "L0" "/org/acme/x/2" in
        check_header r "yuka-title" [ "Org%20acme" ];
        check_true "outlet answer starts with the tags" (String.starts_with ~prefix:("<template data-yuka-head>" ^ tags ^ "</template>") r.body);
        let r = get ~headers:[ ("Yuka-Navigate", "L0"); ("Yuka-Overlay", "1") ] "/org/acme/x/2" in
        check_true "no tags in an overlay answer" (not (contains r.body "data-yuka-head"));
        let r = get "/org/acme/x/404" in
        check_true "not found: own title" (contains r.body "<title>Org missing</title>");
        check_true "not found: group tags"
          (contains r.body {|<meta name="description" content="Org &lt;acme> &amp; co" data-yuka-head><meta name="robots" content="noindex" data-yuka-head>|});
        check_true "no tags outside the group" (not (contains (get "/plain").body "data-yuka-head"));
        check_true "no template outside the group" (not (contains (nav "L0" "/plain").body "data-yuka-head")) );
    ( "a streamed document has the build meta",
      fun () ->
        let r = get "/plain" in
        check_true "meta" (contains r.body ({|<meta name="yuka-build" content="|} ^ build ^ {|">|}));
        check_header r "yuka-build" [] );
    ( "the build id follows the assets",
      fun () ->
        let app = Cycle_server.Yuka_routes.app in
        let with_assets ~manifest ~digest =
          config_with
            ~assets:(ok (Server.modules ~dir:"js" ~entry:"./app/main.js" ~manifest ~packages:[ "pkg" ] ~digest))
            ()
        in
        let other = with_assets ~manifest:{|{"Counter":"./related.js"}|} ~digest:"d1" in
        check_true "differs" (Server.Adapter.build_id other app <> build);
        let new_code = with_assets ~manifest:{|{"Counter":"./counter.js"}|} ~digest:"d2" in
        check_true "new file content, new id" (Server.Adapter.build_id new_code app <> build);
        check_true "stable" (Server.Adapter.build_id config app = build) );
  ]

let forms =
  let form_type = ("content-type", "application/x-www-form-urlencoded") in
  let json_headers = [ ("content-type", "application/json"); ("origin", "http://app.example"); ("host", "app.example") ] in
  let post ?(headers = [ form_type; ("origin", "http://app.example"); ("host", "app.example") ]) ?(target = "/entry") body =
    App.saved := [];
    get ~meth:`POST ~headers ~body target
  in
  let multipart_post ?(headers = [ ("origin", "http://app.example"); ("host", "app.example") ]) ?(target = "/entry") parts =
    let headers = ("content-type", "multipart/form-data; boundary=\"XyZ-b0undary\"") :: headers in
    let part (name, file, content) =
      "--XyZ-b0undary\r\nContent-Disposition: form-data; name=\"" ^ name ^ "\""
      ^ (match file with Some f -> "; filename=\"" ^ f ^ "\"\r\nContent-Type: text/plain" | None -> "")
      ^ "\r\n\r\n" ^ content ^ "\r\n"
    in
    App.saved := [];
    get ~meth:`POST ~headers ~body:(String.concat "" (List.map part parts) ^ "--XyZ-b0undary--\r\n") target
  in
  [
    ( "a valid post is 303 to the redirect",
      fun () ->
        let r = post "_yuka_action=save_entry&title=hello+there&count=2&level=low" in
        check_status r 303;
        check_header r "location" [ "/entry?saved=hello there" ];
        check_header r "cache-control" [ "no-store" ];
        Alcotest.(check (list string)) "called" [ "hello there" ] !App.saved );
    ( "without a redirect it is 303 to the page URL",
      fun () ->
        let r = post ~target:"/entry?x=1" "_yuka_action=jot&body=hi" in
        check_status r 303;
        check_header r "location" [ "/entry?x=1" ] );
    ( "a bad field is 422 with the values and errors, and no call",
      fun () ->
        let r = post "_yuka_action=save_entry&title=keep+me&count=abc&level=low" in
        check_status r 422;
        check_header r "cache-control" [ "no-store" ];
        Alcotest.(check (list string)) "not called" [] !App.saved;
        check_true "value kept" (contains r.body {|name="title" value="keep me"|});
        check_true "bad value kept" (contains r.body {|name="count" value="abc"|});
        check_true "error" (contains r.body "count error: Not a whole number");
        check_true "the jot forms are empty" (contains r.body {|name="body" value=""|});
        check_true "no JavaScript" (not (contains r.body "<script type=\"module\"" || contains r.body "__yukaFill")) );
    ( "a field check is 422 with its message, and no call",
      fun () ->
        let r = post "_yuka_action=sign_up&email=nope&name=n" in
        check_status r 422;
        Alcotest.(check (list string)) "not called" [] !App.saved;
        check_true "error" (contains r.body "email error: Email is not valid");
        check_true "value kept" (contains r.body {|name="email" value="nope"|});
        let r = post "_yuka_action=sign_up&email=a%40b&name=n" in
        check_status r 303;
        Alcotest.(check (list string)) "called" [ "sign up a@b" ] !App.saved;
        App.saved := [];
        let r = get ~meth:`POST ~headers:json_headers ~body:{|[["email","nope"],["name","n"]]|} "/_yuka/action/sign_up" in
        check_status r 200;
        Alcotest.(check string) "the action RPC answers the field error" {|{"ok":{"errors":[["email","Email is not valid"]]}}|} r.body;
        Alcotest.(check (list string)) "not called over RPC" [] !App.saved );
    ( "Error and reject show their messages",
      fun () ->
        let r = post "_yuka_action=save_entry&title=taken&count=1&level=low" in
        check_status r 422;
        check_true "field error" (contains r.body "title error: Taken");
        let r = post "_yuka_action=save_entry&title=nope&count=1&level=low" in
        check_status r 422;
        check_true "form error" (contains r.body "form error: Refused") );
    ( "a failure is the 500 page",
      fun () ->
        let r = post "_yuka_action=save_entry&title=boom&count=1&level=low" in
        check_status r 500;
        check_true "no detail" (not (contains r.body "secret boom")) );
    ( "origin checks",
      fun () ->
        let r = post ~headers:[ form_type; ("origin", "https://evil.example"); ("host", "app.example") ] "_yuka_action=jot&body=x" in
        check_status r 403;
        let r = post ~headers:[ form_type; ("host", "app.example") ] "_yuka_action=jot&body=x" in
        check_status r 403;
        let r = post ~headers:[ form_type; ("sec-fetch-site", "same-origin") ] "_yuka_action=jot&body=y" in
        check_status r 303 );
    ( "a foreign origin is refused without reading the body",
      fun () ->
        body_read := 0;
        let r =
          post ~headers:[ form_type; ("origin", "https://evil.example"); ("host", "app.example") ] (String.make 10_000 'a')
        in
        check_status r 403;
        Alcotest.(check int) "body not read" 0 !body_read;
        check_header r "x-frame-options" [ "DENY" ] );
    ( "an oversize body is 413 without reading past the limit",
      fun () ->
        body_read := 0;
        let r = post ("_yuka_action=jot&body=" ^ String.make (3 * 1024 * 1024) 'a') in
        check_status r 413;
        check_true "stopped near the limit" (!body_read <= (1024 * 1024) + 4096) );
    ( "the action RPC reads a bounded body too",
      fun () ->
        body_read := 0;
        let r =
          get ~meth:`POST ~headers:json_headers ~body:(String.make (3 * 1024 * 1024) ' ') "/_yuka/action/jot"
        in
        check_status r 413;
        check_true "stopped near the limit" (!body_read <= (1024 * 1024) + 4096);
        let r = get ~meth:`POST ~headers:json_headers ~body:{|[["body","hello"]]|} "/_yuka/action/jot" in
        check_status r 200;
        Alcotest.(check string) "answer" {|{"ok":{"value":5}}|} r.body );
    ( "a multipart post with a file is 303, and the function gets the bytes",
      fun () ->
        let content = "line one\r\n--not the end\r\n\000\255" in
        let r =
          multipart_post [ ("_yuka_action", None, "upload"); ("caption", None, "Cat"); ("photo", Some "C:\\pics\\cat.txt", content) ]
        in
        check_status r 303;
        check_header r "location" [ "/entry" ];
        Alcotest.(check (list string)) "called with the file" [ "Cat|cat.txt|text/plain|" ^ content ] !App.saved );
    ( "a file over its limit is 422 with the field error, and the text values stay",
      fun () ->
        let r =
          multipart_post
            [ ("_yuka_action", None, "upload"); ("caption", None, "Big"); ("photo", Some "big.txt", String.make 101 'x') ]
        in
        check_status r 422;
        Alcotest.(check (list string)) "not called" [] !App.saved;
        check_true "field error" (contains r.body "photo error: File is too large (at most 100 bytes)");
        check_true "caption kept" (contains r.body {|name="caption" value="Big"|});
        check_true "multipart form" (contains r.body {|enctype="multipart/form-data"|}) );
    ( "no file chosen is a Missing field error",
      fun () ->
        let r = multipart_post [ ("_yuka_action", None, "upload"); ("caption", None, "c"); ("photo", Some "", "") ] in
        check_status r 422;
        check_true "missing" (contains r.body "photo error: Missing") );
    ( "a multipart body over the upload limit is 413 without reading past the limit",
      fun () ->
        body_read := 0;
        let limit = (1024 * 1024) + 100 in
        let r =
          multipart_post [ ("_yuka_action", None, "upload"); ("photo", Some "huge.bin", String.make (3 * 1024 * 1024) 'x') ]
        in
        check_status r 413;
        check_true "stopped near the limit" (!body_read <= limit + 4096);
        body_read := 0;
        let r =
          multipart_post ~target:"/_yuka/action/upload"
            [ ("photo", Some "huge.bin", String.make (3 * 1024 * 1024) 'x') ]
        in
        check_status r 413;
        check_true "the action endpoint stops near the limit too" (!body_read <= limit + 4096) );
    ( "a bad multipart body is 400",
      fun () ->
        let r =
          get ~meth:`POST
            ~headers:[ ("content-type", "multipart/form-data; boundary=b"); ("origin", "http://app.example"); ("host", "app.example") ]
            ~body:"--b\r\nContent-Disposition: form-data; name=\"x\"\r\n\r\nno end" "/entry"
        in
        check_status r 400;
        let r =
          get ~meth:`POST
            ~headers:[ ("content-type", "multipart/form-data; boundary=b"); ("origin", "http://app.example"); ("host", "app.example") ]
            ~body:"--b\r\n\r\nx\r\n--b--\r\n" "/entry"
        in
        check_status r 400 );
    ( "the action endpoint answers a multipart post of a form with JSON",
      fun () ->
        let r =
          multipart_post ~target:"/_yuka/action/upload"
            [ ("_yuka_action", None, "upload"); ("caption", None, "Cat"); ("photo", Some "cat.txt", "meow") ]
        in
        check_status r 200;
        Alcotest.(check string) "answer" {|{"ok":{"value":"cat.txt"}}|} r.body;
        Alcotest.(check (list string)) "called" [ "Cat|cat.txt|text/plain|meow" ] !App.saved;
        let r =
          multipart_post ~target:"/_yuka/action/upload" [ ("caption", None, "c"); ("photo", Some "b.txt", String.make 101 'x') ]
        in
        Alcotest.(check string) "field error" {|{"ok":{"errors":[["photo","File is too large (at most 100 bytes)"]]}}|} r.body;
        body_read := 0;
        let r =
          multipart_post ~target:"/_yuka/action/upload"
            ~headers:[ ("origin", "https://evil.example"); ("host", "app.example") ]
            [ ("photo", Some "cat.txt", "meow") ]
        in
        check_status r 403;
        Alcotest.(check int) "foreign origin: body not read" 0 !body_read;
        let r = multipart_post ~target:"/_yuka/action/whoami" [ ("photo", Some "cat.txt", "meow") ] in
        check_status r 415 );
    ( "foreign origin to the action endpoint reads 0 bytes",
      fun () ->
        let refused name headers status =
          body_read := 0;
          let r = get ~meth:`POST ~headers ~body:(String.make 10_000 ' ') ("/_yuka/action/" ^ name) in
          check_status r status;
          Alcotest.(check int) (name ^ " body not read") 0 !body_read
        in
        refused "jot" [ ("content-type", "application/json"); ("origin", "https://evil.example"); ("host", "app.example") ] 403;
        refused "jot" [ ("content-type", "application/json"); ("host", "app.example") ] 403;
        refused "nobody" json_headers 404;
        refused "jot" [ form_type; ("origin", "http://app.example"); ("host", "app.example") ] 415 );
    ( "a redirect that is not a path on this site is 500 and logged",
      fun () ->
        let r = post "_yuka_action=save_entry&title=http%3A%2F%2Fapp.example%2Fdone&count=1&level=low" in
        check_status r 303;
        check_header r "location" [ "http://app.example/done" ];
        let r = post "_yuka_action=save_entry&title=HTTPS%3A%2F%2Fapp.example%2Fdone&count=1&level=low" in
        check_status r 303;
        check_header r "location" [ "HTTPS://app.example/done" ];
        List.iter
          (fun title ->
            let r = post ("_yuka_action=save_entry&count=1&level=low&title=" ^ title) in
            check_status r 500;
            check_true "no location" (not (List.mem_assoc "location" r.headers));
            Alcotest.(check int) "logged" 1 (List.length !logged))
          [
            "a%0D%0ASet-Cookie%3A+x%3D1";
            "https%3A%2F%2Fevil.example%2Fx";
            "http%3A%2F%2Fapp.example.evil%2F";
            "%2F%09%2Fevil.com";
            "%2F%0A%2Fevil.com";
            "%2F%0D%2Fevil.com";
            "%2F%7F%2Fevil.com";
            "%2Fok%00";
            "%09%2F%2Fevil.com";
            "javascript%3A%2F%2Fapp.example%2F%250aalert(1)";
            "JavaScript%3A%2F%2Fapp.example%2F%250aalert(1)";
            "data%3A%2F%2Fapp.example%2Fx";
            "ftp%3A%2F%2Fapp.example%2Fx";
          ] );
    ( "the action RPC answer of a form refuses a redirect that is not a path on this site",
      fun () ->
        let call title =
          logged := [];
          get ~meth:`POST ~headers:json_headers
            ~body:(Printf.sprintf {|[["title",%S],["count","1"],["level","low"]]|} title)
            "/_yuka/action/save_entry"
        in
        let r = call "http://app.example/done" in
        check_status r 200;
        Alcotest.(check string) "same site" {|{"ok":{"value":"http://app.example/done","redirect":"http://app.example/done"}}|} r.body;
        List.iter
          (fun title ->
            let r = call title in
            check_status r 500;
            Alcotest.(check string) ("answer " ^ String.escaped title) {|{"error":"action failed"}|} r.body;
            Alcotest.(check int) "logged" 1 (List.length !logged))
          [
            "javascript:alert(1)";
            " javascript:alert(1)";
            "https://evil.example/x";
            "//evil.example";
            "/\\evil.example";
            "javascript://app.example/%0aalert(1)";
            "JAVASCRIPT://app.example/%0aalert(1)";
            "data://app.example/x";
          ] );
    ( "page guards run before the action",
      fun () ->
        let r = post ~target:"/team/nobody/form" "_yuka_action=jot&body=hi" in
        check_status r 404;
        Alcotest.(check (list string)) "not called" [] !App.saved;
        let r = post ~target:"/team/away/form" "_yuka_action=jot&body=hi" in
        check_status r 303;
        check_header r "location" [ "/" ];
        Alcotest.(check (list string)) "not called" [] !App.saved;
        let r = post ~target:"/team/a/form" "_yuka_action=jot&body=hi" in
        check_status r 303;
        check_header r "location" [ "/team/a/form" ];
        Alcotest.(check (list string)) "called" [ "jot hi" ] !App.saved );
    ( "the rule headers are on the 303",
      fun () ->
        let r = post "_yuka_action=jot&body=hi" in
        check_header r "x-frame-options" [ "DENY" ];
        check_header r "x-a" [ "root" ] );
    ( "only the posted form gets the 422 state",
      fun () ->
        let r = post "_yuka_action=jot&_yuka_key=two&body=x" in
        check_status r 422;
        check_true "form two" (contains r.body "jot two error: Too short");
        check_true "form two value" (contains r.body {|value="x"|});
        check_true "not form one" (not (contains r.body "jot one error")) );
    ( "unknown form action is 404",
      fun () ->
        let r = post "_yuka_action=nobody&x=1" in
        check_status r 404 );
    ( "a post that is not a form post stays 405",
      fun () ->
        let r = post "title=x" in
        check_status r 405;
        check_header r "allow" [ "GET, HEAD, OPTIONS" ];
        let r = post ~headers:[ ("content-type", "application/json") ] "{}" in
        check_status r 405;
        let r = post ~target:"/team/nobody/form" ~headers:[ ("content-type", "text/plain") ] "_yuka_action=jot&body=x" in
        check_status r 405;
        check_events [];
        let r = post ~target:"/feed.xml" "_yuka_action=jot&body=x" in
        check_status r 405 );
    ( "GET and HEAD of the form page are unchanged",
      fun () ->
        let r = get "/entry" in
        check_status r 200;
        check_true "form" (contains r.body {|<form method="post" data-yuka-action="save_entry" data-yuka-key=""><input type="hidden" name="_yuka_action" value="save_entry">|});
        check_true "no action attribute" (not (contains r.body "<form action"));
        let h = get ~meth:`HEAD "/entry" in
        check_status h 200;
        Alcotest.(check string) "no body" "" h.body );
  ]

let dev =
  let with_dev ?file ?(make = fun () -> config_with ~dev:true ()) f =
    Unix.putenv "YUKA_DEV_FILE" (Option.value file ~default:"/nonexistent/yuka-dev");
    f (make ())
  in
  let state_file text =
    let f = Filename.temp_file "yuka_dev" "" in
    Out_channel.with_open_bin f (fun oc -> output_string oc text);
    f
  in
  let timers = ref [] in
  let sleep _ =
    let a, resolve, _ = Async.make () in
    timers := !timers @ [ resolve ];
    a
  in
  let tick () =
    let due = !timers in
    timers := [];
    List.iter (fun resolve -> resolve ()) due
  in
  let stream ?(meth = `GET) ?(write = fun _ -> Async.return ()) config target =
    raw_sleep := sleep;
    match Async.status (Raw.handler config Cycle_server.Yuka_routes.app (request ~meth target)) with
    | Async.Done { status; headers; body = Server.Stream f } ->
        let written = ref [] in
        ignore (f (fun s -> written := !written @ [ s ]; write s));
        (status, headers, written)
    | Async.Done { status; headers; body = Server.String s } -> (status, headers, ref [ s ])
    | Async.Done { status; headers; body = Server.Fixed { length; write } } ->
        (status, headers, ref [ Server.fixed_to_string ~length write ])
    | _ -> Alcotest.fail "no response"
  in
  [
    ( "without ~dev: no /_yuka/dev and no script, even with YUKA_DEV=1",
      fun () ->
        Unix.putenv "YUKA_DEV" "1";
        let config = Fun.protect ~finally:(fun () -> Unix.putenv "YUKA_DEV" "") (fun () -> config_with ()) in
        let r = get ~config "/_yuka/dev" in
        check_status r 404;
        check_true "no script" (not (contains (get ~config "/plain").body "/_yuka/dev")) );
    ( "with ~dev: the events of the state file",
      fun () ->
        let file = state_file {|{"build":1,"page":1,"error":null}|} in
        with_dev ~file (fun config ->
            timers := [];
            let status, headers, written = stream config "/_yuka/dev" in
            Alcotest.(check int) "status" 200 status;
            Alcotest.(check (option string)) "type" (Some "text/event-stream") (List.assoc_opt "content-type" headers);
            Alcotest.(check (list string)) "first event" [ {|data: {"build":1,"page":1,"error":null}|} ^ "\n\n" ] !written;
            tick ();
            Alcotest.(check int) "no event without a change" 1 (List.length !written);
            Out_channel.with_open_bin file (fun oc -> output_string oc {|{"build":2,"page":1,"error":null}|});
            tick ();
            Alcotest.(check string) "css change" ({|data: {"build":2,"page":1,"error":null}|} ^ "\n\n") (List.nth !written 1);
            Out_channel.with_open_bin file (fun oc -> output_string oc "{\"build\":2,\"page\":1,\n\"error\":\"boom\"}");
            tick ();
            Alcotest.(check string) "error, on one line" ({|data: {"build":2,"page":1, "error":"boom"}|} ^ "\n\n") (List.nth !written 2);
            let r = get ~config ~meth:`POST "/_yuka/dev" in
            check_status r 405) );
    ( "with ~dev: a heartbeat, an end on a failed write, HEAD without a loop",
      fun () ->
        let file = state_file {|{"build":1}|} in
        with_dev ~file (fun config ->
            timers := [];
            let _, _, written = stream config "/_yuka/dev" in
            for _ = 1 to 60 do tick () done;
            Alcotest.(check (list string)) "a comment after 15 s without a change"
              [ {|data: {"build":1}|} ^ "\n\n"; ": ping\n\n" ] !written;
            timers := [];
            let failing, _, fail = Async.make () in
            let _, _, written = stream ~write:(fun _ -> failing) config "/_yuka/dev" in
            Alcotest.(check int) "one write in flight" 1 (List.length !written);
            fail "closed";
            Alcotest.(check int) "no timer after a failed write" 0 (List.length !timers);
            timers := [];
            let status, headers, body = stream ~meth:`HEAD config "/_yuka/dev" in
            Alcotest.(check int) "HEAD status" 200 status;
            Alcotest.(check (option string)) "HEAD type" (Some "text/event-stream") (List.assoc_opt "content-type" headers);
            Alcotest.(check (list string)) "HEAD body" [ "" ] !body;
            Alcotest.(check int) "HEAD starts no loop" 0 (List.length !timers)) );
    ( "the dev stream ends when the state cannot be read",
      fun () ->
        timers := [];
        let calls = ref 0 in
        let state () =
          incr calls;
          if !calls = 1 then {|{"build":1}|} else failwith "state gone"
        in
        let logged = ref [] in
        Server.set_default_log (fun _ m -> logged := m :: !logged);
        let ended = Yuka.Private.dev_events ~state ~sleep (fun _ -> Async.return ()) in
        (try tick () with _ -> ());
        Server.set_default_log (fun _ m -> prerr_endline m);
        check_true "ended" (Async.status ended = Async.Done ());
        Alcotest.(check int) "logged once" 1 (List.length !logged);
        Alcotest.(check int) "no timer left" 0 (List.length !timers) );
    ( "with ~dev: prerendered pages render live; without it, the file",
      fun () ->
        with_dev
          ~make:(fun () -> config_with ~dev:true ~assets:modules ~prerendered:"pre" ())
          (fun config ->
            let r = get ~config "/plain" in
            check_true "rendered, not the file" (not (String.equal r.body "prerendered plain"));
            check_true "with the script" (contains r.body "EventSource");
            let r = get ~config:(config_with ~assets:modules ~prerendered:"pre" ()) "/plain" in
            check_true "without dev: the file" (String.equal r.body "prerendered plain")) );
    ( "with ~dev: the script lists the island modules of the assets",
      fun () ->
        with_dev
          ~make:(fun () -> config_with ~dev:true ~assets:modules ())
          (fun config ->
            check_true "the island module URL" (contains (get ~config "/plain").body {|,I=["/_yuka/app/app/counter.js"].map(|}));
        with_dev (fun config ->
            check_true "no assets: no island" (contains (get ~config "/plain").body {|,I=[].map(|})) );
    ( "with ~dev: the script in full pages only",
      fun () ->
        let file = state_file {|{"build":3,"page":2,"error":"<\/script>"}|} in
        with_dev ~file (fun config ->
            let page = (get ~config "/plain").body in
            check_true "script in the head" (index page "new EventSource(\"/_yuka/dev\")" < index page "</head>");
            check_true "state in the script, < escaped" (contains page {|var s={"build":3,"page":2,"error":"\u003c\/script>"}|});
            check_true "the panel reads the islands from the runtime" (contains page "window.__yuka_dev");
            check_true "the panel toggle" (contains page {|b.id="yuka-dev-toggle"|});
            let partial = get ~config ~headers:[ ("Yuka-Navigate", "L0") ] "/plain" in
            check_header partial "yuka-outlet" [ "L0" ];
            check_true "no script in a partial answer" (not (contains partial.body "EventSource"));
            let full = get ~config ~headers:[ ("Yuka-Navigate", "") ] "/plain" in
            check_true "no script in a navigation answer" (not (contains full.body "EventSource"))) );
  ]

let prefetch =
  let nav ?(trigger = []) target = get ~headers:([ ("yuka-navigate", "-") ] @ trigger) target in
  let trigger v = [ ("yuka-prefetch", v) ] in
  let refused r level =
    check_status r 204;
    check_header r "yuka-prefetch" [ level ];
    Alcotest.(check string) "no body" "" r.body;
    check_header r "cache-control" [ "no-store" ];
    check_header r "vary" [ "Yuka-Navigate, Yuka-Prefetch" ];
    check_events []
  in
  let highest ?cache ?(headers = []) pages =
    let app =
      Server.Generated.app ~build:"b" ~headers:[] ~prerender:[]
        ~pages:(List.map (fun prefetch -> Server.Generated.rules ~headers:[ headers ] ?cache ?prefetch ~prerender:false ()) pages)
        ~find:Cycle_shared.Routes.find_any ~resolve:Cycle_server.Yuka_routes.resolve
        ~missing:{ layers = []; not_found = Server.Generated.default_not_found; error = Server.Generated.default_error }
    in
    let page = Cycle.handler config app (request "/plain") in
    match Async.status page with Async.Done r -> r.body | _ -> Alcotest.fail "no page"
  in
  [
    ( "a visible trigger on a Hover route: 204 with the level, before guards and loaders",
      fun () -> refused (nav ~trigger:(trigger "visible") "/team/a/1") "hover" );
    ( "a trajectory trigger on a Hover route: 204 hover, no guard or loader",
      fun () -> refused (nav ~trigger:(trigger "trajectory") "/team/a/1") "hover" );
    ( "a trajectory trigger on a Trajectory or a Visible route is answered",
      fun () ->
        check_status (nav ~trigger:(trigger "trajectory") "/plain") 200;
        check_status (nav ~trigger:(trigger "trajectory") "/plain-public") 200 );
    ( "a route with no ~prefetch in the tree has level Trajectory",
      fun () -> refused (nav ~trigger:(trigger "visible") "/plain") "trajectory" );
    ( "a hover trigger on a Hover route is answered",
      fun () ->
        let r = nav ~trigger:(trigger "hover") "/team/a/1" in
        check_status r 200;
        check_events [ "outer"; "inner"; "squad start"; "profile start" ] );
    ( "any trigger on an Off route: 204 off",
      fun () ->
        refused (nav ~trigger:(trigger "hover") "/team/a/form") "off";
        refused (nav ~trigger:(trigger "visible") "/team/a/form") "off" );
    ( "no Yuka-Prefetch is never refused",
      fun () ->
        check_status (nav "/team/a/form") 200;
        check_status (get "/team/a/form") 200 );
    ( "an unknown trigger counts as visible",
      fun () ->
        List.iter (fun v -> refused (nav ~trigger:(trigger v) "/team/a/1") "hover") [ "1"; ""; "off"; "Hover"; "idle" ];
        check_status (nav ~trigger:(trigger "1") "/plain-public") 200;
        check_status (nav ~trigger:(trigger "visible") "/plain-public") 200 );
    ( "a prefetch of an endpoint or an action: 204 off, no guard or handler",
      fun () ->
        List.iter (fun v -> refused (nav ~trigger:(trigger v) "/team/a/json") "off") [ "hover"; "trajectory"; "visible" ];
        refused (get ~meth:`POST ~headers:(trigger "hover") "/team/a/rename") "off" );
    ( "an endpoint with no Yuka-Prefetch is answered",
      fun () ->
        check_status (nav "/team/a/json") 200;
        check_events [ "outer"; "team json" ] );
    ( "a redirect and a 404 are answered as today",
      fun () ->
        check_status (nav ~trigger:(trigger "visible") "/old") 308;
        check_status (nav ~trigger:(trigger "visible") "/nowhere") 404 );
    ( "a page answer varies on Yuka-Prefetch",
      fun () ->
        check_header (nav ~trigger:(trigger "hover") "/team/a/1") "vary" [ "Yuka-Navigate, Yuka-Prefetch, Yuka-Overlay" ];
        check_header (get "/plain") "vary" [ "Yuka-Navigate, Yuka-Prefetch, Yuka-Overlay" ] );
    ( "a prerendered file: a refused trigger gets 204, an allowed one the file",
      fun () ->
        let prerendered = config_with ~assets:modules ~prerendered:"pre" () in
        let r = get ~config:prerendered ~headers:(trigger "visible") "/plain" in
        check_status r 204;
        Alcotest.(check (list string)) "no file" [] !file_calls;
        let r = get ~config:prerendered ~headers:(trigger "hover") "/plain" in
        Alcotest.(check string) "the file" "prerendered plain" r.body;
        check_header r "vary" [ "Yuka-Navigate, Yuka-Prefetch, Yuka-Overlay" ] );
    ( "the page prints the highest level of the tree",
      fun () ->
        check_true "idle" (contains (get "/plain").body {|<meta name="yuka-prefetch" content="idle">|});
        check_true "in a navigation document"
          (contains (get ~headers:[ ("Yuka-Navigate", "-") ] "/plain").body {|<meta name="yuka-prefetch" content="idle">|});
        check_true "off" (contains (highest [ Some `Off; Some `Off ]) {|<meta name="yuka-prefetch" content="off">|});
        check_true "no page route: off" (contains (highest []) {|<meta name="yuka-prefetch" content="off">|});
        List.iter
          (fun pages -> check_true "trajectory is not printed" (not (contains (highest pages) {|<meta name="yuka-prefetch"|})))
          [ [ None ]; [ Some `Off; None ]; [ Some `Trajectory; Some `Off ] ];
        check_true "hover" (contains (highest [ Some `Hover; Some `Off ]) {|<meta name="yuka-prefetch" content="hover">|});
        check_true "visible wins" (contains (highest [ Some `Off; Some `Visible; None ]) {|content="visible"|}) );
    ( "an idle trigger on an Idle route with a max-age is answered and runs the loader",
      fun () ->
        let r = nav ~trigger:(trigger "idle") "/team/a/idle/1" in
        check_status r 200;
        check_events [ "outer"; "inner"; "squad start"; "profile start" ] );
    ( "hover, trajectory and visible triggers on an Idle route are answered",
      fun () ->
        List.iter
          (fun v -> check_status (nav ~trigger:(trigger v) "/team/a/idle/1") 200)
          [ "hover"; "trajectory"; "visible" ] );
    ( "an idle trigger on a Visible or lower route: 204 with the level, no loader",
      fun () ->
        refused (nav ~trigger:(trigger "idle") "/plain-public") "visible";
        refused (nav ~trigger:(trigger "idle") "/plain") "trajectory";
        refused (nav ~trigger:(trigger "idle") "/team/a/1") "hover";
        refused (nav ~trigger:(trigger "idle") "/team/a/form") "off" );
    ( "a route that says Idle with a cache without max-age has level Visible",
      fun () ->
        refused (nav ~trigger:(trigger "idle") "/team/a/uncached") "visible";
        check_status (nav ~trigger:(trigger "visible") "/team/a/uncached") 200;
        let demoted cache = highest ~cache [ Some `Idle; Some `Hover ] in
        List.iter
          (fun cache ->
            check_true "the meta says visible" (contains (demoted cache) {|<meta name="yuka-prefetch" content="visible">|}))
          [ Server.no_store; Server.no_cache; Server.private_cache ~max_age:0 ];
        check_true "no cache rule: visible"
          (contains (highest [ Some `Idle ]) {|<meta name="yuka-prefetch" content="visible">|}) );
    ( "a Cache-Control in ~headers decides the level of an Idle route",
      fun () ->
        refused (nav ~trigger:(trigger "idle") "/team/a/headed") "visible";
        check_true "no-store in ~headers over a lasting ~cache: visible"
          (contains
             (highest ~headers:[ ("Cache-Control", "no-store") ] ~cache:(Server.public ~max_age:60 ()) [ Some `Idle ])
             {|<meta name="yuka-prefetch" content="visible">|});
        check_true "a lasting Cache-Control in ~headers and no ~cache: idle"
          (contains
             (highest ~headers:[ ("cache-control", "public, max-age=60") ] [ Some `Idle ])
             {|<meta name="yuka-prefetch" content="idle">|}) );
    ( "a prefetch of a static file: 204 off, the file is not read",
      fun () ->
        let css = config_with ~assets:modules ~public:[ ("/static", "pub") ] ~css:[ ("a-1.css", ".a{}") ] () in
        List.iter
          (fun target ->
            List.iter
              (fun v -> refused (get ~config:css ~headers:(trigger v) target) "off")
              [ "hover"; "idle" ];
            Alcotest.(check (list string)) ("no file for " ^ target) [] !file_calls)
          [ "/static/s.css"; "/_yuka/app/app/main.js"; "/_yuka/css/a-1.css" ];
        let r = get "/static/s.css" in
        check_status r 200;
        Alcotest.(check string) "with no Yuka-Prefetch the file is served" "css" r.body );
    ( "the meta says idle when an Idle route has a max-age",
      fun () ->
        check_true "idle wins"
          (contains
             (highest ~cache:(Server.public ~max_age:60 ()) [ Some `Visible; Some `Idle; None ])
             {|<meta name="yuka-prefetch" content="idle">|}) );
  ]

let speculation =
  let rule =
    {|<script type="speculationrules">{"prefetch":[{"where":{"and":[{"href_matches":"/*"},{"not":{"selector_matches":"[data-yuka-prefetch=off],[download],[target]"}}]},"eagerness":"conservative"}]}</script>|}
  in
  let rules body = count body "speculationrules" in
  let ends_with_rule body =
    let tail = rule ^ "</body></html>" in
    let n = String.length body and t = String.length tail in
    n >= t && String.sub body (n - t) t = tail
  in
  let purpose v = [ ("sec-purpose", v); ("sec-fetch-dest", "document") ] in
  let refused r =
    check_status r 503;
    Alcotest.(check string) "no body" "" r.body;
    check_header r "cache-control" [ "no-store" ];
    check_header r "vary" [ "Yuka-Navigate, Yuka-Prefetch, Sec-Purpose" ];
    check_events []
  in
  let highest pages =
    let app =
      Server.Generated.app ~build:"b" ~headers:[] ~prerender:[]
        ~pages:(List.map (fun prefetch -> Server.Generated.rules ~headers:[] ?prefetch ~prerender:false ()) pages)
        ~find:Cycle_shared.Routes.find_any ~resolve:Cycle_server.Yuka_routes.resolve
        ~missing:{ layers = []; not_found = Server.Generated.default_not_found; error = Server.Generated.default_error }
    in
    match Async.status (Cycle.handler config app (request "/plain")) with
    | Async.Done r -> r.body
    | _ -> Alcotest.fail "no page"
  in
  let settled target value =
    let a = call (request target) in
    App.finish_slow value;
    match Async.status a with Async.Done r -> r.body | _ -> Alcotest.fail "not done"
  in
  [
    ( "a page with no island has one rule, the last element of the body",
      fun () ->
        let body = (get "/plain").body in
        Alcotest.(check int) "one rule" 1 (rules body);
        check_true "the exact rule before </body>" (ends_with_rule body) );
    ( "a page with an island has no rule",
      fun () -> Alcotest.(check int) "none" 0 (rules (get "/islands").body) );
    ( "an island printed in a fill: no rule; a fill with no island: the rule after the fill",
      fun () ->
        Alcotest.(check int) "island in the fill" 0 (rules (settled "/slow" "island"));
        let body = settled "/slow" "done" in
        check_true "after the fill" (ends_with_rule body && index body "data-yuka-fill" < index body rule) );
    ( "a client navigation answer has no rule",
      fun () ->
        Alcotest.(check int) "full document" 0 (rules (get ~headers:[ ("yuka-navigate", "-") ] "/plain").body);
        Alcotest.(check int) "outlet" 0 (rules (get ~headers:[ ("yuka-navigate", "L0") ] "/plain").body) );
    ( "no rule when the highest level of the tree is Off; the same conservative rule for every other level",
      fun () ->
        Alcotest.(check int) "off" 0 (rules (highest [ Some `Off; Some `Off ]));
        Alcotest.(check int) "no page route" 0 (rules (highest []));
        List.iter
          (fun pages -> check_true "conservative" (ends_with_rule (highest pages)))
          [ [ Some `Hover; Some `Off ]; [ None ]; [ Some `Visible ] ] );
    ( "a not-found and an error page with no island have the rule",
      fun () ->
        let missing = get "/nowhere" in
        check_status missing 404;
        check_true "404" (ends_with_rule missing.body);
        let failed = get "/boom" in
        check_status failed 500;
        check_true "500" (ends_with_rule failed.body) );
    ( "Sec-Purpose prefetch of an Off route: 503 before guards and loaders",
      fun () ->
        List.iter
          (fun v -> refused (get ~headers:(purpose v) "/team/a/form"))
          [ "prefetch"; "prefetch;prerender"; "prefetch; anonymous-client-ip"; " prefetch " ] );
    ( "Sec-Purpose prefetch of a route above Off is a full page",
      fun () ->
        let r = get ~headers:(purpose "prefetch") "/team/a/1" in
        check_status r 200;
        check_events [ "outer"; "inner"; "squad start"; "profile start" ];
        check_header r "vary" [ "Yuka-Navigate, Yuka-Prefetch, Yuka-Overlay" ];
        let r = get ~headers:(purpose "prefetch;prerender") "/plain" in
        check_status r 200;
        check_true "the page" (ends_with_rule r.body) );
    ( "Sec-Purpose prefetch of an endpoint or an action: 503, the handler does not run",
      fun () ->
        refused (get ~headers:(purpose "prefetch") "/team/a/json");
        refused (get ~meth:`POST ~headers:(purpose "prefetch") "/team/a/rename") );
    ( "a navigation prefetch of a static file is served",
      fun () ->
        let css = config_with ~assets:modules ~public:[ ("/static", "pub") ] ~css:[ ("a-1.css", ".a{}") ] () in
        let r = get ~config:css ~headers:(purpose "prefetch") "/static/s.css" in
        Alcotest.(check string) "public file" "css" r.body;
        let r = get ~config:css ~headers:(purpose "prefetch") "/_yuka/css/a-1.css" in
        check_status r 200;
        Alcotest.(check string) "css sheet" ".a{}" r.body );
    ( "no Sec-Purpose, or one that is not the token prefetch, is never refused",
      fun () ->
        check_status (get "/team/a/form") 200;
        List.iter
          (fun v -> check_status (get ~headers:(purpose v) "/team/a/form") 200)
          [ ""; "Prefetch"; "prefetcher"; "prerender"; "prefetch, prerender"; "\"prefetch\"" ];
        check_status (get "/team/a/json") 200 );
    ( "Sec-Purpose prefetch that is not a document request is answered as a normal request",
      fun () ->
        List.iter
          (fun dest ->
            let headers = ("sec-purpose", "prefetch") :: dest in
            let r = get ~headers "/team/a/form" in
            check_status r 200;
            check_true "the Off page" (contains r.body "Team form");
            let r = get ~headers "/team/a/json" in
            check_status r 200;
            check_events [ "outer"; "team json" ];
            let r = get ~meth:`POST ~headers:(("sec-fetch-site", "same-origin") :: headers) "/team/a/rename" in
            check_status r 200;
            check_events [ "outer"; "rename" ])
          [ [ ("sec-fetch-dest", "empty") ]; []; [ ("sec-fetch-dest", "Document") ] ] );
  ]

let layout_values =
  let el = App.el and text = App.text in
  let ctx : string Yuka.Context.t = Yuka.Context.make ~name:"layout value" () in
  let probe = ref false and source = ref None and stuck = ref false in
  let read where = Option.value (Yuka.Context.get ctx) ~default:("none in " ^ where) in
  let app ~shell ~pending =
    let held f =
      if pending then
        Yuka.Pending.make
          ~fallback:
            (Yuka.Private.element
               (Yuka.Private.hole (fun () ->
                    if !stuck then begin
                      let never, _, _ = Async.make () in
                      ignore (Yuka.Async.memo (fun () -> never))
                    end;
                    Yuka.Private.node (text "layout fallback"))))
          ~children:(fun () ->
            Option.iter (fun a -> ignore (Yuka.Async.memo (fun () -> a))) !source;
            f ())
          ()
      else f ()
    in
    let wrap key children =
      held @@ fun () ->
      Yuka.Context.provide ctx ("from " ^ key) (fun () ->
          let inner = el "div" ~attrs:[ ("class", key) ] [ children ] in
          if shell then Yuka.runtime_island ~name:"Shell" ~props:`Null (fun () -> Yuka.Private.slot (Yuka.Private.Slot.make inner))
          else inner)
    in
    let layers =
      [ { Server.Generated.key = "L0"; wrap = wrap "L0" };
        { Server.Generated.key = "L1"; wrap = (fun c -> el "section" [ c ]) } ]
    in
    let page () =
      Server.page ~title:"Values" (fun () ->
          el "main"
            [ text ("component " ^ read "component");
              Yuka.Private.element (Yuka.Private.hole (fun () -> Yuka.Private.node (text (" hole " ^ read "hole"))));
              Yuka.Private.element
                (Yuka.Private.hole (fun () ->
                     if not !probe then Yuka.Private.node (text "")
                     else begin
                       let never, _, _ = Async.make () in
                       ignore (Yuka.Async.memo (fun () -> never));
                       Yuka.Private.node (text (if Yuka.State.get (Yuka.Pending.busy ()) then " busy" else " idle"))
                     end)) ])
    in
    let rules = Server.Generated.rules ~headers:[] ~prerender:false () in
    let fallback = { Server.Generated.layers; not_found = Server.Generated.default_not_found; error = Server.Generated.default_error } in
    Server.Generated.app ~build:"b" ~headers:[] ~prerender:[] ~pages:[ rules ] ~find:Cycle_shared.Routes.find_any
      ~resolve:(fun _ _ ->
        Server.Generated.Page
          { rules; guards = []; fallback; load = (fun () -> Async.return (Ok { Server.Generated.layers; page = page (); overlay = None })) })
      ~missing:fallback
  in
  let body ?(config = config) ?(shell = false) ?(pending = false) ?(headers = []) () =
    match Async.status (Cycle.handler config (app ~shell ~pending) (request ~headers "/plain")) with
    | Async.Done r -> r.body
    | _ -> Alcotest.fail "no page"
  in
  [
    ( "a layout value reaches the page's component function and hole on a full load",
      fun () ->
        let b = body () in
        check_true "component" (contains b "component from L0");
        check_true "hole" (contains b " hole from L0") );
    ( "a layout value reaches the page in the partial response of a client navigation",
      fun () ->
        let b = body ~headers:[ ("Yuka-Navigate", "L0 L1") ] () in
        Alcotest.(check string) "only the page" "<main>component from L0 hole from L0</main>"
          b );
    ( "a layout value reaches the page when the layout is in a Pending",
      fun () ->
        check_true "full load" (contains (body ~pending:true ()) "component from L0");
        Alcotest.(check string) "partial" "<main>component from L0 hole from L0</main>"
          (body ~pending:true ~headers:[ ("Yuka-Navigate", "L0 L1") ] ());
        probe := true;
        let b = Fun.protect ~finally:(fun () -> probe := false) (fun () -> body ~pending:true ~headers:[ ("Yuka-Navigate", "L0 L1") ] ()) in
        check_true "the page is under the Pending of the layout" (contains b "busy");
        let gate, open_gate, _ = Async.make () in
        source := Some gate;
        let a =
          Fun.protect ~finally:(fun () -> source := None) (fun () ->
              Cycle.handler config (app ~shell:false ~pending:true) (request ~headers:[ ("Yuka-Navigate", "L0 L1") ] "/plain"))
        in
        check_true "the outlet waits for the source of its layout" (Async.status a = Async.Pending);
        open_gate (Ok 1);
        (match Async.status a with
        | Async.Done r -> check_true "then the page" (contains r.body "component from L0")
        | _ -> Alcotest.fail "no page");
        let gate, open_gate, _ = Async.make () in
        source := Some gate;
        stuck := true;
        let a =
          Fun.protect
            ~finally:(fun () ->
              source := None;
              stuck := false)
            (fun () -> Cycle.handler config (app ~shell:false ~pending:true) (request ~headers:[ ("Yuka-Navigate", "L0 L1") ] "/plain"))
        in
        open_gate (Ok 1);
        match Async.status a with
        | Async.Done r -> check_true "a source of the fallback does not hold the page" (contains r.body "component from L0")
        | _ -> Alcotest.fail "the page waits for a source of the fallback" );
    ( "an outlet inside an island's children: the page renders as before, with a warning",
      fun () ->
        let b = body ~shell:true () in
        check_true "full load" (contains b "component from L0");
        Unix.putenv "YUKA_DEV_FILE" "/nonexistent/yuka-dev";
        let b = body ~config:(config_with ~dev:true ()) ~shell:true ~headers:[ ("Yuka-Navigate", "L0 L1") ] () in
        check_true "partial without the value" (contains b "component none in component");
        check_true "warned" (List.exists (fun m -> contains m "yuka-outlet") !logged) );
  ]

let run_request a =
  match Async.status a with
  | Async.Done v -> v
  | Async.Failed m -> Alcotest.failf "failed: %s" m
  | Async.Pending -> Alcotest.fail "pending"

let before =
  let cookie = ("set-cookie", "seen=1; Path=/") in
  let adding ?(headers = [ cookie ]) () =
    config_with ~assets:modules ~public:[ ("/static", "pub") ] ~prerendered:"pre"
      ~before:(fun request ->
        List.iter (Server.Request.add_header request) headers;
        Async.return None)
      ()
  in
  [
    ( "an answer of before replaces pages, files, actions and the live socket",
      fun () ->
        let seen = ref [] in
        let config =
          config_with ~public:[ ("/static", "pub") ]
            ~before:(fun request ->
              seen := Server.Request.path request :: !seen;
              Async.map Option.some (Server.text ~status:503 "closed"))
            ()
        in
        let targets = [ "/plain"; "/static/s.css"; "/_yuka/live"; "/nowhere" ] in
        List.iter
          (fun target ->
            let r = get ~config target in
            check_status r 503;
            Alcotest.(check string) target "closed" r.body)
          targets;
        check_status (get ~config ~meth:`POST "/_yuka/action/inspect") 503;
        Alcotest.(check string) "HEAD has no body" "" (get ~config ~meth:`HEAD "/plain").body;
        Alcotest.(check (list string)) "one call for each request" (targets @ [ "/_yuka/action/inspect"; "/plain" ]) (List.rev !seen) );
    ( "a before that fails answers 500 and does not run the route",
      fun () ->
        List.iter
          (fun before ->
            let r = get ~config:(config_with ~before ()) "/plain" in
            check_status r 500;
            check_true "no text of the failure" (not (contains r.body "gate secret")))
          [ (fun _ -> failwith "gate secret"); (fun _ -> Async.failed "gate secret") ] );
    ( "an added cookie reaches pages and files, and no shared cache",
      fun () ->
        let config = adding () in
        List.iter
          (fun target ->
            let r = get ~config target in
            check_status r 200;
            check_header r "set-cookie" [ snd cookie ])
          [ "/"; "/plain"; "/static/s.css"; "/plain-public" ];
        check_header (get "/plain-public") "cache-control" [ "public, max-age=60" ];
        check_header (get ~config "/plain-public") "cache-control" [ "private, no-store" ] );
    ( "an added header replaces that of the rules, and vary is joined",
      fun () ->
        let r = get ~config:(adding ~headers:[ ("X-Frame-Options", "SAMEORIGIN"); ("Vary", "Cookie") ] ()) "/entry" in
        check_header r "x-frame-options" [ "SAMEORIGIN" ];
        match header r "vary" with
        | [ vary ] -> check_true vary (contains vary "Cookie" && contains vary "Yuka-Navigate")
        | all -> Alcotest.failf "%d vary headers" (List.length all) );
    ( "an added cache-control does not make a no-store or private answer shared",
      fun () ->
        let config = adding ~headers:[ ("cache-control", "public, max-age=600") ] () in
        let r = get ~config "/nowhere" in
        check_status r 404;
        check_true "the 404 page stays no-store"
          (List.for_all (fun v -> contains v "no-store") (header r "cache-control") && header r "cache-control" <> []);
        check_header (get ~config "/plain-public") "cache-control" [ "public, max-age=600" ];
        let config =
          config_with
            ~before:(fun request ->
              Server.Request.add_header request ("cache-control", "public, max-age=600");
              Async.map Option.some
                (Server.text ~headers:[ ("cache-control", "max-age=60"); ("cache-control", "private") ] "mine"))
            ()
        in
        check_header (get ~config "/plain") "cache-control" [ "max-age=60"; "private" ];
        let config = adding ~headers:[ ("cache-control", "public, max-age=600") ] () in
        check_header (get ~config ~headers:[ ("x-user", "ann") ] "/live-uncached") "cache-control" [ "private, no-store" ] );
    ( "headers added for the live socket upgrade are not sent, with a warning",
      fun () ->
        let r =
          get ~config:(adding ()) ~headers:[ ("upgrade", "websocket"); ("origin", "https://app.example"); ("host", "app.example") ]
            "/_yuka/live"
        in
        check_status r 101;
        Alcotest.(check (list string)) "warned"
          [ "headers added to the request are not sent with the live socket upgrade" ] !logged );
    ( "an added cookie makes any answer that a shared cache could store private",
      fun () ->
        let config = adding ~headers:[ cookie; ("cache-control", "max-age=600") ] () in
        check_header (get ~config "/plain-public") "cache-control" [ "private, no-store" ] );
    ( "an added header with a line break answers 500",
      fun () -> check_status (get ~config:(adding ~headers:[ ("x-a", "1\r\nset-cookie: b=1") ] ()) "/plain") 500 );
    ( "a kept page never stores a header that its loader added",
      fun () ->
        let target = "/kept/7" in
        Server.revalidate (Cycle_shared.Routes.href (Kept { n = 7 }));
        Fun.protect
          ~finally:(fun () -> App.kept_header := None)
          (fun () ->
            App.kept_header := Some cookie;
            check_header (get target) "set-cookie" [ snd cookie ];
            App.kept_header := None;
            let loads = !App.kept_loads in
            check_header (get target) "set-cookie" [];
            Alcotest.(check int) "rendered again" (loads + 1) !App.kept_loads) );
    ( "in dev mode the 500 page shows the error; else it does not",
      fun () ->
        let r = get ~config:(config_with ~dev:true ()) "/boom" in
        check_status r 500;
        check_true "the message" (contains r.body "loader secret");
        check_true "the dev script" (contains r.body "/_yuka/dev");
        check_true "not in production" (not (contains (get "/boom").body "loader secret")) );
  ]

let request_api =
  let module R = Server.Request in
  let json_error = function
    | Ok _ -> "ok"
    | Error `Too_large -> "too large"
    | Error (`Invalid_json _) -> "invalid json"
    | Error (`Invalid_value _) -> "invalid value"
  in
  let body_text = function Ok s -> s | Error `Too_large -> "too large" in
  [
    ( "an action reads the body, query, target and cookie; the body is read from the client once",
      fun () ->
        body_calls := 0;
        let r =
          get ~meth:`POST
            ~headers:
              [ ("content-type", "application/json"); ("origin", "http://app.example"); ("host", "app.example");
                ("cookie", "a=1; sid=\"s 1\" ;theme=dark") ]
            ~body:"42" "/_yuka/action/inspect?tag=a&tag=b%2Fc&q=x+y%20z&flag"
        in
        check_status r 200;
        Alcotest.(check string) "body"
          {|{"ok":"42 | 42 | 42 | too large | 42 | invalid value | /_yuka/action/inspect?tag=a&tag=b%2Fc&q=x+y%20z&flag | tag=a,tag=b/c,q=x y z,flag= | s 1"}|}
          r.body;
        Alcotest.(check int) "one read of the client body" 1 !body_calls );
    ( "a guard and a loader read the header and the query of the request",
      fun () ->
        let r = get ~headers:[ ("x-user", "bob") ] "/greet?name=Ada" in
        check_status r 200;
        check_true "loader value" (contains r.body "hello Ada from bob");
        check_status (get "/greet?name=Ada") 403 );
    ( "a post handler and its guard read one JSON body; the client body is read once",
      fun () ->
        let post body =
          get ~meth:`POST
            ~headers:
              [ ("content-type", "application/json"); ("origin", "http://app.example"); ("host", "app.example");
                ("x-user", "bob") ]
            ~body "/sum?tag=t"
        in
        body_calls := 0;
        let r = post "[1,2,3]" in
        check_status r 201;
        Alcotest.(check string) "body" {|["6","t","bob"]|} r.body;
        Alcotest.(check int) "one read of the client body" 1 !body_calls;
        check_status (post "[]") 403 );
    ( "a guard and the cycle read one form body; the client body is read once",
      fun () ->
        App.saved := [];
        body_calls := 0;
        let r =
          get ~meth:`POST
            ~headers:
              [ ("content-type", "application/x-www-form-urlencoded"); ("origin", "http://app.example");
                ("host", "app.example"); ("x-user", "bob") ]
            ~body:"_yuka_action=jot&_yuka_key=k&body=hello" "/greet"
        in
        check_status r 303;
        Alcotest.(check (list string)) "the form got the body" [ "jot hello" ] !App.saved;
        Alcotest.(check int) "one read of the client body" 1 !body_calls );
    ( "backend_request gives the request of the adapter that made it",
      fun () ->
        App.last_request := None;
        check_status (get ~meth:`POST ~headers:[ ("x-user", "bob") ] "/hook") 200;
        match !App.last_request with
        | None -> Alcotest.fail "the handler did not run"
        | Some req ->
            Alcotest.(check (option string)) "the adapter request" (Some "/hook")
              (match Cycle.backend_request req with Some (r : Test_adapter.request) -> Some r.target | None -> None);
            check_true "another Make" (Option.is_none (Held.backend_request req));
            check_true "a Testing request" (Option.is_none (Cycle.backend_request (Server.Testing.request ()))) );
    ( "target, query and query_param of a request",
      fun () ->
        let r = Server.Testing.request ~target:"/s?k=%41&k=2&e=&plus=a+b" () in
        Alcotest.(check string) "target" "/s?k=%41&k=2&e=&plus=a+b" (R.target r);
        Alcotest.(check string) "path" "/s" (R.path r);
        Alcotest.(check (list (pair string string))) "query"
          [ ("k", "A"); ("k", "2"); ("e", ""); ("plus", "a b") ] (R.query r);
        Alcotest.(check (option string)) "first value" (Some "A") (R.query_param r "k");
        Alcotest.(check (option string)) "missing" None (R.query_param r "nope");
        Alcotest.(check (list (pair string string))) "no query" [] (R.query (Server.Testing.request ~target:"/s" ())) );
    ( "cookie: found, missing, no header, a name that is a prefix",
      fun () ->
        let with_cookie v = Server.Testing.request ~header:(function "cookie" -> Some v | _ -> None) () in
        let r = with_cookie "ab=1; a=two=2;b=" in
        Alcotest.(check (option string)) "value with =" (Some "two=2") (R.cookie r "a");
        Alcotest.(check (option string)) "longer name" (Some "1") (R.cookie r "ab");
        Alcotest.(check (option string)) "empty value" (Some "") (R.cookie r "b");
        Alcotest.(check (option string)) "missing" None (R.cookie r "c");
        Alcotest.(check (option string)) "no header" None (R.cookie (Server.Testing.request ()) "a") );
    ( "body: two reads give the same bytes; a smaller limit gives Too_large",
      fun () ->
        let r = Server.Testing.request ~meth:`POST ~body:"hello" () in
        Alcotest.(check string) "first" "hello" (body_text (run_request (R.body r ~limit:5)));
        Alcotest.(check string) "second" "hello" (body_text (run_request (R.body r ~limit:100)));
        Alcotest.(check string) "smaller limit" "too large" (body_text (run_request (R.body r ~limit:4))) );
    ( "body: after Too_large, a larger limit still gives Too_large",
      fun () ->
        let r = Server.Testing.request ~meth:`POST ~body:"hello" () in
        Alcotest.(check string) "first" "too large" (body_text (run_request (R.body r ~limit:4)));
        Alcotest.(check string) "larger" "too large" (body_text (run_request (R.body r ~limit:100))) );
    ( "json: value, bad JSON, decode error, limit",
      fun () ->
        let req body = Server.Testing.request ~meth:`POST ~body () in
        (match run_request (R.json (req "[1,2]") Yuka.Codec.(list int)) with
        | Ok v -> Alcotest.(check (list int)) "value" [ 1; 2 ] v
        | e -> Alcotest.fail (json_error e));
        Alcotest.(check string) "bad JSON" "invalid json" (json_error (run_request (R.json (req "[1,") Yuka.Codec.int)));
        Alcotest.(check string) "decode error" "invalid value"
          (json_error (run_request (R.json (req {|"x"|}) Yuka.Codec.int)));
        Alcotest.(check string) "limit" "too large"
          (json_error (run_request (R.json ~limit:2 (req "[1,2]") Yuka.Codec.(list int))));
        Alcotest.(check string) "default limit" "too large"
          (json_error (run_request (R.json (req (String.make ((1024 * 1024) + 1) ' ')) Yuka.Codec.int)));
        Alcotest.(check string) "empty body" "invalid json" (json_error (run_request (R.json (Server.Testing.request ()) Yuka.Codec.int))) );
    ( "json and text responses",
      fun () ->
        let r = run_request (Server.json ~status:201 Yuka.Codec.(list int) [ 1; 2 ]) in
        Alcotest.(check int) "status" 201 r.status;
        Alcotest.(check (list (pair string string))) "headers" [ ("content-type", "application/json") ] r.headers;
        (match r.body with
        | Server.String s -> Alcotest.(check string) "body" "[1,2]" s
        | Server.Fixed _ | Server.Stream _ -> Alcotest.fail "stream");
        let r = run_request (Server.text ~headers:[ ("x-a", "1") ] "hi") in
        Alcotest.(check int) "text status" 200 r.status;
        Alcotest.(check (list (pair string string))) "text headers"
          [ ("content-type", "text/plain; charset=utf-8"); ("x-a", "1") ] r.headers );
  ]

let based =
  let base = "/demo/lux" in
  let based = config_with ~base ~assets:modules ~public:[ ("/static", "pub") ] () in
  let get_based ?meth ?headers ?body target = get ~config:based ?meth ?headers ?body target in
  let same_origin = [ ("sec-fetch-site", "same-origin") ] in
  [
    ( "a base must be a clean path prefix",
      fun () ->
        List.iter (fun b -> ignore (config_with ~base:b ())) [ ""; "/a"; "/demo/lux"; "/a-b_c.d~e/%41" ];
        List.iter
          (fun b ->
            match config_with ~base:b () with
            | _ -> Alcotest.failf "base %S accepted" b
            | exception Invalid_argument m ->
                check_true m (String.starts_with ~prefix:"Yuka.Server.config: base " m && contains m (Printf.sprintf "%S" b)))
          [ "a"; "/"; "/a/"; "//a"; "/a//b"; "/a?b"; "/a#b"; "/a/../b"; "/.."; "/a/."; "/%2e%2E"; "/a%2Fb"; "/a b"; "/a<b"; "/a\\b"; "/a\"b";
            "/a(b)"; "/a*"; "/a+"; "/a:b"; "/a{b}" ] );
    ( "a request outside the base is the not-found page",
      fun () ->
        List.iter
          (fun target ->
            let r = get_based target in
            check_status r 404;
            check_true (target ^ " is the not-found page") (contains r.body "<!DOCTYPE html>");
            check_events [];
            Alcotest.(check (list string)) (target ^ " asks no file") [] !file_calls)
          [ "/"; "/plain"; "/demo"; "/demo/luxe"; "/demo/luxe/plain"; "/_yuka/app/app/main.js"; "/static/s.css"; "/_yuka/csrf"; "/demo/plain" ] );
    ( "pages, redirects and the trailing slash under the base",
      fun () ->
        let r = get_based "/demo/lux" in
        check_status r 200;
        check_true "home" (contains r.body "home");
        check_true "meta" (contains r.body {|<meta name="yuka-base" content="/demo/lux">|});
        check_status (get_based "/demo/lux?x=1") 200;
        check_true "plain" (contains (get_based "/demo/lux/plain").body "<p>plain</p>");
        List.iter
          (fun (target, status, location) ->
            let r = get_based target in
            check_status r status;
            check_header r "location" [ location ])
          [
            ("/demo/lux/", 308, "/demo/lux");
            ("/demo/lux/?q=1", 308, "/demo/lux?q=1");
            ("/demo/lux/plain/", 308, "/demo/lux/plain");
            ("/demo/lux/old", 308, "/demo/lux");
            ("/demo/lux/tmp/x?y=1", 307, "/demo/lux/team/x/json?y=1");
          ];
        check_true "no meta without a base" (not (contains (get "/plain").body "yuka-base")) );
    ( "client files, public files and the import map under the base",
      fun () ->
        let r = get_based "/demo/lux/_yuka/app/app/main.js" in
        check_status r 200;
        Alcotest.(check string) "body" "main" r.body;
        Alcotest.(check (list string)) "file" [ "js/app/main.js" ] !file_calls;
        Alcotest.(check string) "public" "css" (get_based "/demo/lux/static/s.css").body;
        let r = get_based "/demo/lux/islands" in
        check_true "entry" (contains r.body {|<script type="module" async src="/demo/lux/_yuka/app/app/main.js"></script>|});
        check_true "preload" (contains r.body {|<link rel="modulepreload" href="/demo/lux/_yuka/app/app/counter.js">|});
        check_true "import map" (contains r.body {|"pkg/":"/demo/lux/_yuka/app/node_modules/pkg/"|}) );
    ( "action, CSRF and live endpoints under the base",
      fun () ->
        let r =
          get_based ~meth:`POST
            ~headers:
              [ ("content-type", "application/json"); ("origin", "http://app.example"); ("host", "app.example"); ("x-user", "ana") ]
            ~body:"null" "/demo/lux/_yuka/action/whoami"
        in
        check_status r 200;
        Alcotest.(check string) "the action sees the path without the base"
          {|{"ok":"ana cycle-session POST /_yuka/action/whoami"}|} r.body;
        let r = get_based ~headers:same_origin "/demo/lux/_yuka/csrf" in
        check_status r 200;
        check_true "token" (contains r.body "cycle-token");
        let r = get_based ~headers:(("upgrade", "websocket") :: same_origin) "/demo/lux/_yuka/live" in
        check_status r 101 );
    ( "typed links, Router.url, css links and aria-current have the base",
      fun () ->
        let css = config_with ~base ~css:[ ("a-1234.css", ".a{}") ] () in
        ignore (config_with ~base:"/other" ());
        let r = typed css "/demo/lux" in
        check_true "home link is current" (contains r.body {|<a href="/demo/lux" aria-current="page">typed home</a>|});
        check_true "member link" (contains r.body {|<a href="/demo/lux/team/a/1">typed member</a>|});
        check_true "url" (contains r.body {|src="/demo/lux/static/s.png"|});
        check_true "css link" (contains r.body {|<link rel="stylesheet" href="/demo/lux/_yuka/css/a-1234.css" data-yuka-css>|});
        Alcotest.(check string) "the css file is under the base" ".a{}" (get ~config:css "/demo/lux/_yuka/css/a-1234.css").body;
        let r = typed (config_with ~css:[ ("a-1234.css", ".a{}") ] ()) "/" in
        check_true "no base: home" (contains r.body {|<a href="/" aria-current="page">typed home</a>|});
        check_true "no base: member" (contains r.body {|<a href="/team/a/1">typed member</a>|});
        check_true "no base: url" (contains r.body {|src="/static/s.png"|});
        check_true "no base: css" (contains r.body {|href="/_yuka/css/a-1234.css"|}) );
    ( "outside a render, Router.url uses the base of the last config, before any request",
      fun () ->
        ignore (config_with ~base:"/made" ());
        Alcotest.(check string) "a config with a base" "/made/x" (Yuka.Router.url "/x");
        let image = { Yuka.Image.src = "/_yuka/img/a-1.png"; width = 2; height = 1; srcset = [ ("/_yuka/img/a-1.png", 2) ] } in
        check_true "the URLs of an image"
          (contains
             (Yuka.Private.render_html (fun () -> Yuka.Private.node (Yuka.Img.make ~src:image ~alt:"" ())))
             {|<img src="/made/_yuka/img/a-1.png" alt="" width="2" height="1" srcset="/made/_yuka/img/a-1.png 2w"|});
        ignore (get_based "/demo/lux/plain");
        Alcotest.(check string) "a request of another config does not change it" "/made/x" (Yuka.Router.url "/x");
        ignore (config_with ());
        Alcotest.(check string) "a config without a base" "/x" (Yuka.Router.url "/x") );
    ( "the dev script of Private takes the base",
      fun () ->
        check_true "base" (contains (Yuka.Private.dev_script ~base "{}") {|new EventSource("/demo/lux/_yuka/dev")|});
        check_true "base of the island modules" (contains (Yuka.Private.dev_script ~base "{}") {|new URL("/demo/lux/_yuka/app/"+x|});
        check_true "no base" (contains (Yuka.Private.dev_script "{}") {|new EventSource("/_yuka/dev")|}) );
    ( "a trailing-slash 308 never gives a protocol-relative location",
      fun () ->
        List.iter
          (fun (config, target, location) ->
            let r = get ~config target in
            check_status r 308;
            check_header r "location" [ location ])
          [
            (config, "//evil.com/", "/evil.com");
            (config, "//evil.com", "/evil.com");
            (config, "///evil.com//x/", "/evil.com/x");
            (based, "/demo/lux//evil.com/", "/demo/lux/evil.com");
            (based, "/demo/lux//evil.com", "/demo/lux/evil.com");
            (based, "/demo/lux//", "/demo/lux");
          ] );
    ( "Router.url forms",
      fun () ->
        ignore (config_with ~base ());
        List.iter
          (fun (path, expected) -> Alcotest.(check string) path expected (Yuka.Router.url path))
          [
            ("/", "/demo/lux"); ("/a", "/demo/lux/a"); ("/?q=1", "/demo/lux?q=1"); ("/#top", "/demo/lux#top");
            ("", ""); ("a", "a"); ("//host/a", "//host/a"); ("https://x.example/a", "https://x.example/a");
          ] );
    ( "the route of the page has the base and Routes.current reads through it",
      fun () ->
        let seen = ref None in
        let r = request "/demo/lux?x=1" in
        App.in_home := (fun () -> seen := Some (Yuka.State.peek (Cycle_shared.Routes.current ())));
        ignore (call ~config:based r);
        match !seen with
        | Some (Some Cycle_shared.Routes.Home) -> ()
        | Some _ -> Alcotest.fail "another route"
        | None -> Alcotest.fail "home did not render" );
    ( "dev reload and speculation rules under the base",
      fun () ->
        let dev = config_with ~base ~dev:true () in
        check_true "dev script" (contains (get ~config:dev "/demo/lux/plain").body {|new EventSource("/demo/lux/_yuka/dev")|});
        let r = get ~config:dev ~meth:`HEAD "/demo/lux/_yuka/dev" in
        check_status r 200;
        check_header r "content-type" [ "text/event-stream" ];
        check_true "rules" (contains (get_based "/demo/lux/plain").body {|{"href_matches":"/demo/lux{/*}?"}|});
        check_true "no base: rules" (contains (get "/plain").body {|{"href_matches":"/*"}|}) );
    ( "a form without a redirect goes back under the base",
      fun () ->
        let r =
          get_based ~meth:`POST
            ~headers:[ ("content-type", "application/x-www-form-urlencoded"); ("origin", "http://app.example"); ("host", "app.example") ]
            ~body:"_yuka_action=jot&body=hi" "/demo/lux/entry?x=1"
        in
        check_status r 303;
        check_header r "location" [ "/demo/lux/entry?x=1" ] );
    ( "a handler sees the path without the base",
      fun () ->
        App.last_request := None;
        check_status (get_based ~meth:`POST "/demo/lux/hook") 200;
        match !App.last_request with
        | None -> Alcotest.fail "the handler did not run"
        | Some req ->
            Alcotest.(check string) "path" "/hook" (Server.Request.path req);
            Alcotest.(check string) "target" "/hook" (Server.Request.target req);
            Alcotest.(check (option string)) "the adapter request" (Some "/demo/lux/hook")
              (match Cycle.backend_request req with Some (r : Test_adapter.request) -> Some r.target | None -> None) );
    ( "prerender targets and paths under the base",
      fun () ->
        Alcotest.(check string) "target" "/demo/lux/plain" (Server.Prerender.target based "/plain");
        Alcotest.(check string) "root" "/demo/lux" (Server.Prerender.target based "/");
        List.iter
          (fun (link, expected) -> Alcotest.(check (option string)) link expected (Server.Prerender.path based link))
          [ ("/demo/lux/plain", Some "/plain"); ("/demo/lux", Some "/"); ("/demo/luxe", None); ("/plain", None) ];
        Alcotest.(check (option string)) "no base" (Some "/plain") (Server.Prerender.path config "/plain");
        Alcotest.(check string) "no base target" "/plain" (Server.Prerender.target config "/plain") );
  ]

let csp =
  let with_csp ?(head = "") () = config_with ~assets:modules ~csp:`Nonce ~head () in
  let policy r =
    match header r "content-security-policy" with
    | [ p ] -> p
    | l -> Alcotest.failf "%d Content-Security-Policy headers" (List.length l)
  in
  let nonce_of r =
    let p = policy r in
    let start = String.length "script-src 'nonce-" in
    match String.index_from_opt p start '\'' with
    | Some stop when String.starts_with ~prefix:"script-src 'nonce-" p ->
        Alcotest.(check string) "policy"
          ("script-src 'nonce-" ^ String.sub p start (stop - start) ^ "' 'strict-dynamic'; object-src 'none'; base-uri 'none'")
          p;
        String.sub p start (stop - start)
    | _ -> Alcotest.failf "policy %S" p
  in
  let script_tags body =
    let lower = String.lowercase_ascii body in
    let rec scan from acc =
      match index (String.sub lower from (String.length lower - from)) "<script" with
      | -1 -> List.rev acc
      | i ->
          let start = from + i in
          let stop = String.index_from body start '>' in
          scan (stop + 1) (String.sub body start (stop - start + 1) :: acc)
    in
    scan 0 []
  in
  let all_nonced nonce body =
    let tags = script_tags body in
    check_true "has scripts" (tags <> []);
    List.iter
      (fun tag ->
        if contains tag {|type="application/json"|} then check_true ("no nonce on " ^ tag) (not (contains tag "nonce"))
        else check_true ("nonce on " ^ tag) (contains tag (" nonce=\"" ^ nonce ^ "\"")))
      tags
  in
  let hashed body =
    let start = {|<meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="script-src |} in
    let at = index body start in
    check_true "policy after the viewport meta" (at >= 0);
    let from = at + String.length start in
    let policy = String.sub body from (String.index_from body from '"' - from) in
    check_true ("policy end " ^ policy)
      (String.ends_with ~suffix:" 'strict-dynamic'; object-src 'none'; base-uri 'none'" policy);
    let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/" in
    let decode s =
      let b = Buffer.create 64 and bits = ref 0 and n = ref 0 in
      String.iter
        (fun c ->
          match String.index_opt alphabet c with
          | Some v ->
              bits := (!bits lsl 6) lor v;
              n := !n + 6;
              if !n >= 8 then begin
                n := !n - 8;
                Buffer.add_char b (Char.chr ((!bits lsr !n) land 255))
              end
          | None -> ())
        s;
      Buffer.contents b
    in
    List.filter_map
      (fun source ->
        if String.starts_with ~prefix:"'sha256-" source then
          Some (decode (String.sub source 8 (String.length source - 9)))
        else None)
      (String.split_on_char ' ' policy)
  in
  let streamed config value =
    let a = Past.handler config Cycle_server.Yuka_routes.app (request "/slow") in
    App.finish_slow value;
    match Async.status a with Async.Done r -> r | _ -> Alcotest.fail "not done"
  in
  [
    ( "every script of a page has the nonce of its header",
      fun () ->
        let config = with_csp ~head:{|<script>window.h=1</script><SCRIPT src="/x.js"></SCRIPT><meta name="x">|} () in
        let r = get ~config "/islands" in
        let nonce = nonce_of r in
        all_nonced nonce r.body;
        check_true "head scripts" (contains r.body ({|<script nonce="|} ^ nonce ^ {|">window.h=1</script><SCRIPT nonce="|} ^ nonce ^ {|" src="/x.js">|}));
        check_true "import map" (contains r.body ({|<script type="importmap" nonce="|} ^ nonce ^ {|">|}));
        check_true "module script" (contains r.body ({|<script type="module" async src="/_yuka/app/app/main.js" nonce="|} ^ nonce ^ {|"></script>|}));
        check_true "preload" (contains r.body ({|<link rel="modulepreload" href="/_yuka/app/app/counter.js" nonce="|} ^ nonce ^ {|">|})) );
    ( "a script tag in the text of a head script gets no nonce",
      fun () ->
        let text = {|document.write("<script src='/a.js'><\/script>")|} in
        let r = get ~config:(with_csp ~head:("<script>" ^ text ^ "</script><script src=/b.js></script>") ()) "/islands" in
        let nonce = {| nonce="|} ^ nonce_of r ^ {|"|} in
        check_true "only the start tags" (contains r.body ("<script" ^ nonce ^ ">" ^ text ^ "</script><script" ^ nonce ^ " src=/b.js>")) );
    ( "the speculation rules have the nonce",
      fun () ->
        let r = get ~config:(with_csp ()) "/plain" in
        let nonce = nonce_of r in
        all_nonced nonce r.body;
        check_true "rules" (contains r.body ({|<script type="speculationrules" nonce="|} ^ nonce ^ {|">|})) );
    ( "streamed fills and the scripts in them have the nonce, JSON scripts do not",
      fun () ->
        let r = streamed (with_csp ()) "scripts" in
        let nonce = nonce_of r in
        all_nonced nonce r.body;
        check_true "fill script" (contains r.body (Yuka.Private.fill_script_with (Some nonce)));
        check_true "fill call" (contains r.body ({|<script nonce="|} ^ nonce ^ {|">__yukaFill("|}));
        check_true "page script" (contains r.body ({|<script nonce="|} ^ nonce ^ {|">window.a=1</script>|}));
        check_true "JSON script" (contains r.body {|<script type="application/json">{}</script>|}) );
    ( "each request gets a new nonce",
      fun () ->
        let config = with_csp () in
        let nonces = List.init 3 (fun _ -> nonce_of (get ~config "/plain")) in
        List.iter
          (fun n ->
            Alcotest.(check int) "32 hex digits" 32 (String.length n);
            check_true "hex" (String.for_all (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false) n))
          nonces;
        Alcotest.(check int) "all different" 3 (List.length (List.sort_uniq compare nonces)) );
    ( "the error page has the nonce",
      fun () ->
        let r = get ~config:(with_csp ()) "/broken" in
        check_status r 500;
        all_nonced (nonce_of r) r.body );
    ( "the dev script has the nonce",
      fun () ->
        Unix.putenv "YUKA_DEV_FILE" "/nonexistent/yuka-dev";
        let r = get ~config:(config_with ~dev:true ~csp:`Nonce ()) "/plain" in
        let nonce = nonce_of r in
        all_nonced nonce r.body;
        check_true "dev script" (contains r.body ({|<script nonce="|} ^ nonce ^ {|">(function(){var s=|})) );
    ( "a navigation answer has no nonce and no header",
      fun () ->
        let config = with_csp () in
        List.iter
          (fun keys ->
            let r = get ~config ~headers:[ ("Yuka-Navigate", keys) ] "/islands" in
            check_status r 200;
            check_header r "content-security-policy" [];
            check_true "no nonce" (not (contains r.body "nonce")))
          [ "L0"; "-" ] );
    ( "a prerender has no nonce and no header",
      fun () ->
        let r = get ~config:(Server.Prerender.config ~sha256:Fun.id (with_csp ())) "/plain" in
        check_header r "content-security-policy" [];
        check_true "no nonce" (not (contains r.body "nonce")) );
    ( "a prerender with ~csp:`Hash puts a policy with the hash of each inline script in the page",
      fun () ->
        let config =
          Server.Prerender.config ~sha256:Fun.id
            (config_with ~assets:modules ~csp:`Hash
               ~head:{|<script>window.h=1</script><script type="application/json">{}</script>|} ())
        in
        let r = get ~config "/islands" in
        check_header r "content-security-policy" [];
        check_true "no nonce" (not (contains r.body "nonce"));
        let texts = hashed r.body in
        check_true "head script" (List.mem "window.h=1" texts);
        check_true "import map" (List.exists (fun t -> String.starts_with ~prefix:{|{"imports"|} t) texts);
        check_true "the module script is an inline script that adds it"
          (List.exists (fun t -> contains t {|createElement("script")|} && contains t {|"/_yuka/app/app/main.js"|}) texts);
        check_true "no module script with src" (not (contains r.body {|<script type="module" async src=|}));
        check_true "no JSON script" (not (List.mem "{}" texts));
        let inline =
          List.filter (fun tag -> not (contains tag "src=" || contains tag "json")) (script_tags r.body)
        in
        Alcotest.(check int) "one hash per inline script" (List.length inline) (List.length texts);
        Alcotest.(check string) "the same page each time" r.body (get ~config "/islands").body );
    ( "the scripts of ~head are found after a comment and with a type in no quotes",
      fun () ->
        let head =
          {|<!-- <script src="old.js"> --><!--> <script>window.a=1</script><script type=text/javascript>window.b=1</script><script type=application/json>{}</script>|}
        in
        let config = Server.Prerender.config ~sha256:Fun.id (config_with ~csp:`Hash ~head ()) in
        Alcotest.(check (list string)) "hashes" [ "window.a=1"; "window.b=1" ]
          (List.filter (fun t -> String.starts_with ~prefix:"window." t) (hashed (get ~config "/plain").body));
        let r = get ~config:(with_csp ~head ()) "/plain" in
        check_true "no nonce in the comment" (contains r.body {|<!-- <script src="old.js"> -->|}) );
    ( "a prerender with ~csp:`Hash puts each fill in its place and hashes the scripts of a fill",
      fun () ->
        let config = Server.Prerender.config ~sha256:Fun.id (config_with ~assets:modules ~csp:`Hash ()) in
        let r = streamed config "scripts" in
        let texts = hashed r.body in
        check_true "no fill script" (not (contains r.body "__yukaFill"));
        check_true "no fill template" (not (contains r.body "data-yuka-fill"));
        check_true "no loading view" (not (contains r.body "wait"));
        check_true "page script" (List.mem "window.a=1" texts);
        check_true "no JSON script" (not (List.mem "{}" texts)) );
    ( "a prerender with ~csp:`Nonce has no policy in the page",
      fun () ->
        let r = get ~config:(Server.Prerender.config ~sha256:Fun.id (with_csp ())) "/plain" in
        check_true "no meta" (not (contains r.body "Content-Security-Policy")) );
    ( "without ~csp: no nonce and no header",
      fun () ->
        let r = streamed config "scripts" in
        check_header r "content-security-policy" [];
        check_true "no nonce" (not (contains r.body "nonce")) );
  ]

module Upgrading = Server.Adapter.Make (struct
  include Test_adapter

  let upgrade (_ : request) run =
    let pending () = fst3 (Async.make ()) in
    let c =
      Server.Live.connection ~send:(fun _ -> Async.return ()) ~receive:pending ~close:(fun _ -> Async.return ())
    in
    ignore (run c);
    Async.return { status = 101; headers = []; body = "" }
end)

let kept =
  let renders f =
    let before = !App.kept_loads in
    let r = f () in
    (r, !App.kept_loads - before)
  in
  let visit ?config ?meth ?headers target = renders (fun () -> get ?config ?meth ?headers target) in
  let loads ?config target = snd (visit ?config target) in
  let product n = Cycle_shared.Routes.href (Kept { n }) in
  let fresh () = List.iter (fun n -> Server.revalidate (product n)) [ 0; 1; 2; 3 ] in
  [
    ( "the next request for a kept page does not run its loader",
      fun () ->
        fresh ();
        let first, n = visit "/kept/1" in
        Alcotest.(check int) "first" 1 n;
        check_status first 200;
        check_true "body" (contains first.body "product 1");
        check_header first "cache-control" [ "no-cache" ];
        let second, n = visit "/kept/1" in
        Alcotest.(check int) "second" 0 n;
        Alcotest.(check string) "same body" first.body second.body;
        Alcotest.(check (list (pair string string))) "same headers" first.headers second.headers;
        let head, n = visit ~meth:`HEAD "/kept/1" in
        Alcotest.(check int) "HEAD" 0 n;
        Alcotest.(check string) "HEAD body" "" head.body;
        Alcotest.(check int) "another query" 1 (loads "/kept/1?x=1");
        let nav = [ ("Yuka-Navigate", "root") ] in
        let first, n = visit ~headers:nav "/kept/1" in
        Alcotest.(check int) "a navigation" 1 n;
        let second, n = visit ~headers:nav "/kept/1" in
        Alcotest.(check int) "the next navigation" 0 n;
        Alcotest.(check string) "same navigation body" first.body second.body );
    ( "revalidate drops the answers of one path",
      fun () ->
        fresh ();
        List.iter (fun target -> ignore (visit target)) [ "/kept/1"; "/kept/1?x=1"; "/kept/2" ];
        Server.revalidate (product 1);
        Alcotest.(check int) "another path" 0 (loads "/kept/2");
        Alcotest.(check int) "the path" 1 (loads "/kept/1");
        Alcotest.(check int) "with a query" 1 (loads "/kept/1?x=1") );
    ( "an action that invalidates a query drops the pages that ran it with that input",
      fun () ->
        fresh ();
        ignore (visit "/kept/1");
        ignore (visit "/kept/2");
        let r =
          get ~meth:`POST
            ~headers:[ ("content-type", "application/json"); ("origin", "http://app.example"); ("host", "app.example") ]
            ~body:"1" "/_yuka/action/restock"
        in
        check_status r 200;
        Alcotest.(check int) "same input" 1 (loads "/kept/1");
        Alcotest.(check int) "another input" 0 (loads "/kept/2") );
    ( "a page that reads the session is sent and not kept",
      fun () ->
        let r, _ = visit "/kept-private" in
        check_true "page" (contains r.body "cycle-session");
        check_true "warning" (List.exists (fun m -> contains m "page /kept-private reads the request") !logged);
        Alcotest.(check int) "again" 1 (loads "/kept-private") );
    ( "an event handler that reads the request does not stop a page from being kept",
      fun () ->
        fresh ();
        let config =
          config_with ~assets:modules
            ~on_event:(function
              | Render_end { request; _ } -> ignore (Server.Request.header request "traceparent")
              | _ -> ())
            ()
        in
        ignore (visit ~config "/kept/1");
        Alcotest.(check int) "kept" 0 (loads ~config "/kept/1") );
    ( "a page with a failed query is not kept",
      fun () ->
        fresh ();
        App.stock_level := Error "database down";
        let r, _ = visit "/kept/1" in
        App.stock_level := Ok 5;
        check_true "sent" (contains r.body "no stock");
        let r, n = visit "/kept/1" in
        Alcotest.(check int) "renders again" 1 n;
        check_true "recovered" (contains r.body "stock 5") );
    ( "a drop during the render keeps nothing",
      fun () ->
        fresh ();
        let a = call (request "/kept/0") in
        check_true "pending" (Async.status a = Async.Pending);
        Server.revalidate "/elsewhere";
        List.iter (fun f -> f ()) !App.waiting;
        (match Async.status a with Async.Done r -> check_status r 200 | _ -> Alcotest.fail "not done");
        let _, n = renders (fun () -> call (request "/kept/0")) in
        Alcotest.(check int) "renders again" 1 n );
    ( "each answer of a kept page has its own nonce",
      fun () ->
        fresh ();
        let config = config_with ~assets:modules ~csp:`Nonce () in
        let nonce () =
          let r = get ~config "/kept/1" in
          let policy = List.hd (header r "content-security-policy") in
          let from = index policy "'nonce-" + 7 in
          let nonce = String.sub policy from 32 in
          let part = {|nonce="|} in
          check_true "the script has the nonce" (contains r.body (part ^ nonce ^ {|"|}));
          Alcotest.(check int) "no other nonce" (count r.body part) (count r.body (part ^ nonce));
          nonce
        in
        let first = nonce () in
        let second, n = renders nonce in
        let third, m = renders nonce in
        Alcotest.(check int) "kept" 0 (n + m);
        check_true "different" (first <> second && second <> third && first <> third) );
    ( "an old kept page is sent at once and rendered again for the next request",
      fun () ->
        App.kept_loads := 0;
        let shows n =
          let loads = !App.kept_loads in
          let r = get "/kept-old/1" in
          check_status r 200;
          check_true ("load " ^ string_of_int n) (contains r.body ("load " ^ string_of_int n));
          if n > 1 || loads > 0 then
            Alcotest.(check int) "the old answer goes out before the render" loads !App.kept_loads;
          run_later ()
        in
        shows 1;
        shows 1;
        shows 2;
        Fun.protect
          ~finally:(fun () -> App.stock_level := Ok 5)
          (fun () ->
            App.stock_level := Error "database down";
            shows 3;
            shows 3;
            check_true "the failure is logged" (List.exists (fun m -> contains m "database down") !logged));
        ignore (get "/kept-hour/1");
        let _, n = visit "/kept-hour/1" in
        Alcotest.(check int) "not old yet" 0 n );
    ( "an old kept page whose new render is too large to keep is dropped",
      fun () ->
        let probe = get "/kept-old/2" in
        run_later ();
        let config = config_with ~keep_bytes:(String.length probe.body + 2_000) () in
        Server.revalidate "/kept-old/2";
        ignore (get ~config "/kept-old/2");
        Fun.protect
          ~finally:(fun () -> App.kept_padding := "")
          (fun () ->
            App.kept_padding := String.make 5_000 'x';
            ignore (get ~config "/kept-old/2");
            run_later ();
            check_true "the next request gets the new page" (contains (get ~config "/kept-old/2").body !App.kept_padding)) );
    ( "keep_bytes drops the oldest page first",
      fun () ->
        fresh ();
        let probe, _ = visit "/kept/1" in
        fresh ();
        let config = config_with ~assets:modules ~keep_bytes:((2 * String.length probe.body) - 1) () in
        ignore (visit ~config "/kept/1");
        ignore (visit ~config "/kept/2");
        Alcotest.(check int) "newest" 0 (loads ~config "/kept/2");
        Alcotest.(check int) "oldest" 1 (loads ~config "/kept/1");
        let config = config_with ~assets:modules ~keep_bytes:1 () in
        ignore (visit ~config "/kept/3");
        Alcotest.(check int) "too large" 1 (loads ~config "/kept/3") );
    ( "each config keeps its own pages",
      fun () ->
        fresh ();
        let first = config_with ~head:"<meta name=\"a\">" () and second = config_with ~head:"<meta name=\"b\">" () in
        ignore (visit ~config:first "/kept/1");
        let r, n = visit ~config:second "/kept/1" in
        Alcotest.(check int) "renders" 1 n;
        check_true "its own head" (contains r.body "<meta name=\"b\">" && not (contains r.body "<meta name=\"a\">"));
        Alcotest.(check int) "the first is still kept" 0 (loads ~config:first "/kept/1") );
    ( "keep_bytes counts the inputs of the queries of a page",
      fun () ->
        fresh ();
        App.label_input := String.make 10_000 'x';
        Fun.protect ~finally:(fun () -> App.label_input := "") @@ fun () ->
        let probe, _ = visit "/kept/1" in
        fresh ();
        let config = config_with ~assets:modules ~keep_bytes:(String.length probe.body + 5_000) () in
        ignore (visit ~config "/kept/1");
        Alcotest.(check int) "not kept" 1 (loads ~config "/kept/1") );
    ( "a page whose first nonce could not be read is not kept",
      fun () ->
        fresh ();
        let held = ref [] in
        let release () =
          List.iter Unix.close !held;
          held := []
        in
        let on_event : Server.event -> unit = function Loaders _ -> release () | _ -> () in
        let config = config_with ~assets:modules ~csp:`Nonce ~on_event () in
        (try
           while true do
             held := Unix.dup Unix.stdin :: !held
           done
         with Unix.Unix_error (Unix.EMFILE, _, _) -> ());
        let nonce r = List.hd (header r "content-security-policy") in
        let first, _ = Fun.protect ~finally:release (fun () -> visit ~config "/kept/1") in
        check_status first 200;
        let second, n = visit ~config "/kept/1" in
        Alcotest.(check int) "renders again" 1 n;
        check_true "another nonce" (nonce first <> nonce second) );
  ]

let events =
  let seen = ref [] in
  let on_event e = seen := e :: !seen in
  let name : Server.event -> string = function
    | Route _ -> "route"
    | Guards { passed; _ } -> "guards " ^ string_of_bool passed
    | Loaders { ok; _ } -> "loaders " ^ string_of_bool ok
    | Action { name; status; _ } -> Printf.sprintf "action %s %d" name status
    | Render_start _ -> "render start"
    | Render_end { status; ok; _ } -> Printf.sprintf "render end %d %b" status ok
    | Stream_end { ok; _ } -> "stream end " ^ string_of_bool ok
    | Live_connect { sockets; _ } -> "live connect " ^ string_of_int sockets
    | Publish { topic } -> "publish " ^ topic
  in
  let parts : Server.event -> (Server.request * float) option = function
    | Route { request; seconds }
    | Guards { request; seconds; _ }
    | Loaders { request; seconds; _ }
    | Action { request; seconds; _ }
    | Render_end { request; seconds; _ }
    | Stream_end { request; seconds; _ } -> Some (request, seconds)
    | Render_start { request } -> Some (request, 0.)
    | Live_connect { request; _ } -> Some (request, 0.)
    | Publish _ -> None
  in
  let check_seen expected =
    let events = List.rev !seen in
    Alcotest.(check (list string)) "events" expected (List.map name events);
    match List.filter_map parts events with
    | [] -> ()
    | (first, _) :: _ as all ->
        List.iter
          (fun (request, seconds) ->
            check_true "one request" (request == first);
            check_true "a duration" (Float.is_finite seconds && seconds >= 0.))
          all
  in
  let config () =
    seen := [];
    config_with ~on_event ()
  in
  let same = [ ("origin", "https://app.example"); ("host", "app.example") ] in
  [
    ( "a page request gets its events in order, with durations",
      fun () ->
        let config = config () in
        let r = get ~config ~headers:[ ("x-user", "ann") ] "/greet?name=x" in
        check_status r 200;
        check_seen [ "route"; "guards true"; "loaders true"; "render start"; "render end 200 true" ];
        seen := [];
        let r = get ~config "/greet" in
        check_status r 403;
        check_seen [ "route"; "guards false" ] );
    ( "a streamed page ends with a stream end",
      fun () ->
        let config = config () in
        let a = Past.handler config Cycle_server.Yuka_routes.app (request "/slow") in
        check_seen [ "route"; "loaders true"; "render start"; "render end 200 true" ];
        App.finish_slow "ready";
        check_true "done" (match Async.status a with Async.Done _ -> true | _ -> false);
        check_seen [ "route"; "loaders true"; "render start"; "render end 200 true"; "stream end true" ] );
    ( "a failed render, then the error page",
      fun () ->
        let config = config () in
        let r = get ~config "/broken" in
        check_status r 500;
        check_seen [ "route"; "loaders true"; "render start"; "render end 200 false"; "render start"; "render end 500 true" ] );
    ( "an action call",
      fun () ->
        let config = config () in
        let r =
          get ~config ~meth:`POST
            ~headers:([ ("content-type", "application/json"); ("x-user", "ana") ] @ same)
            ~body:"null" "/_yuka/action/whoami"
        in
        check_status r 200;
        check_seen [ "action whoami 200" ] );
    ( "a live connect and a publish",
      fun () ->
        let config = config () in
        let node = Server.Live.node () in
        let a =
          Upgrading.handler ~node config Cycle_server.Yuka_routes.app
            (request ~headers:(("upgrade", "websocket") :: same) "/_yuka/live")
        in
        check_true "upgraded" (match Async.status a with Async.Done r -> r.status = 101 | _ -> false);
        Server.Live.publish ~node App.mine "ann" "new";
        check_seen [ "live connect 1"; "publish cycle-mine" ] );
    ( "a handler that raises does not break the request",
      fun () ->
        let config = config_with ~on_event:(fun _ -> failwith "handler bug") () in
        let r = get ~config ~headers:[ ("x-user", "ann") ] "/greet?name=x" in
        check_status r 200;
        check_true "the page" (contains r.body "hello x from ann");
        check_true "logged" (List.exists (fun m -> contains m "on_event raised" && contains m "handler bug") !logged) );
    ( "a publish reaches the bus when the handler and the logger raise",
      fun () ->
        let node = Server.Live.node () and sent = ref 0 in
        let bus =
          Server.Live.bus
            ~send:(fun _ -> incr sent; Async.return ())
            ~listen:(fun _ -> Async.return ())
            ~on_restart:ignore
            ~close:(fun () -> Async.return ())
        in
        ignore (Server.Live.use_bus ~node ~name:"A" bus);
        let config =
          Server.config ~log:(fun _ _ -> failwith "logger bug") ~on_event:(fun _ -> failwith "handler bug") ()
        in
        ignore
          (Upgrading.handler ~node config Cycle_server.Yuka_routes.app
             (request ~headers:(("upgrade", "websocket") :: same) "/_yuka/live"));
        Server.Live.publish ~node App.mine "ann" "new";
        Server.Live.changed ~node App.mine "ann";
        Alcotest.(check int) "notes sent" 2 !sent );
    ( "dev answers carry server-timing",
      fun () ->
        Unix.putenv "YUKA_DEV_FILE" "/nonexistent/yuka-dev";
        let r = get ~config:(config_with ~dev:true ()) ~headers:[ ("x-user", "ann") ] "/greet?name=x" in
        check_status r 200;
        match header r "server-timing" with
        | [ v ] ->
            let names = List.map (fun e -> List.hd (String.split_on_char ';' (String.trim e))) (String.split_on_char ',' v) in
            Alcotest.(check (list string)) "steps" [ "route"; "guard"; "loader"; "render" ] names;
            check_true "durations" (count v ";dur=" = 4)
        | _ -> Alcotest.fail "no single server-timing header" );
    ( "no server-timing without dev",
      fun () ->
        let r = get ~config:(config ()) ~headers:[ ("x-user", "ann") ] "/greet?name=x" in
        check_header r "server-timing" [] );
  ]

let added_last =
  [
    ( "a max_bytes of max_int does not make each upload a 413",
      fun () ->
        Server.Form.implement Forms_shared.Entry.archive (fun _ a -> Async.return (Ok a.data.filename));
        let body =
          "--b\r\nContent-Disposition: form-data; name=\"data\"; filename=\"a.bin\"\r\n\r\nabc\r\n--b--\r\n"
        in
        let r =
          get ~meth:`POST
            ~headers:[ ("content-type", "multipart/form-data; boundary=b"); ("origin", "http://app.example"); ("host", "app.example") ]
            ~body "/_yuka/action/archive"
        in
        check_status r 200;
        check_true "the answer" (contains r.body "a.bin") );
    ( "an action that fails late answers 500 when the logger raises",
      fun () ->
        let answer, _, fail = Async.make () in
        let late = Yuka.Action.mutation ~name:"late" ~input:Yuka.Codec.unit ~output:Yuka.Codec.unit in
        Server.Action.implement late (fun _ () -> answer);
        let a =
          call
            (request ~meth:`POST
               ~headers:[ ("content-type", "application/json"); ("origin", "http://app.example"); ("host", "app.example") ]
               ~body:"null" "/_yuka/action/late")
        in
        log_hook := (fun _ _ -> failwith "log down");
        fail "broken";
        match Async.status a with
        | Async.Done r ->
            check_status r 500;
            check_true "the error" (contains r.body "action failed")
        | _ -> Alcotest.fail "the request hangs" );
  ]

let cases tests = List.map (fun (name, f) -> Alcotest.test_case name `Quick f) tests

let i18n =
  [
    ( "a locale route group: lang, title and messages of the locale, and the locale of an island",
      fun () ->
        let es = get "/es/hello" in
        check_status es 200;
        check_true "lang es" (contains es.body {|<html lang="es">|});
        check_true "title es" (contains es.body "<title>Mensajes</title>");
        check_true "page message" (contains es.body "<h1>\xc2\xa1Hola, Ada!</h1>");
        check_true "island message on the server" (contains es.body "<p>\xc2\xa1Hola, island!</p>");
        check_true "locale in the props of the island" (contains es.body {|">"es"</script>|});
        let en = get "/en/hello" in
        check_true "lang en" (contains en.body {|<html lang="en">|});
        check_true "page message en" (contains en.body "<h1>Hello, Ada!</h1>");
        check_true "island message en" (contains en.body "<p>Hello, island!</p>");
        check_status (get "/fr/hello") 404 );
    ( "locale formats: the island prints the numbers and the date of the locale on the server",
      fun () ->
        check_true "es formats" (contains (get "/es/hello").body "<span>1.234,50 | 98.765 | 22 de noviembre de 2026</span>");
        check_true "en formats" (contains (get "/en/hello").body "<span>1,234.50 | 98,765 | November 22, 2026</span>") );
    ( "locale formats: the same samples as in the browser",
      fun () ->
        Alcotest.(check (list string)) "samples" I18n_shared.Format_samples.expected (I18n_shared.Format_samples.samples ()) );
  ]

let () =
  Alcotest.run "cycle"
    [
      ("dev", cases dev);
      ("assets", cases assets);
      ("prerender", cases prerender);
      ("normalize", cases normalize);
      ("match", cases matching);
      ("head and rules", cases head_and_rules);
      ("guards", cases guards);
      ("review", cases reviewed);
      ("loaders", cases loaders);
      ("render", cases render);
      ("late and shared", cases late_and_shared);
      ("blocking", cases blocking);
      ("navigation", cases navigation);
      ("forms", cases forms);
      ("prefetch", cases prefetch);
      ("speculation", cases speculation);
      ("layout values", cases layout_values);
      ("request api", cases request_api);
      ("before and added headers", cases before);
      ("base", cases based);
      ("csp", cases csp);
      ("i18n", cases i18n);
      ("events", cases events);
      ("kept pages", cases kept);
      ("actions added last", cases added_last);
    ]
