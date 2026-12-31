open Yuka

exception Failed of string

let check name expected actual =
  if expected <> actual then
    raise (Failed (Printf.sprintf "%s: expected %S, got %S" name expected actual))

let log () =
  let entries = ref [] in
  let add s = entries := s :: !entries in
  let read () = String.concat " " (List.rev !entries) in
  (add, read)

let first_run () =
  let add, read = log () in
  let count = State.make 0 in
  Effect.before (fun () -> add (string_of_int (State.get count)));
  check "runs once at creation" "0" (read ())

let rerun_on_change () =
  let add, read = log () in
  let count = State.make 0 in
  Effect.before (fun () -> add (string_of_int (State.get count)));
  State.set count 1;
  State.update count (fun c -> c + 1);
  check "runs again on each change" "0 1 2" (read ())

let no_rerun_on_equal_write () =
  let add, read = log () in
  let count = State.make 0 in
  let name = State.make ~equal:String.equal "a" in
  Effect.before (fun () -> add (string_of_int (State.get count)));
  Effect.before (fun () -> add (State.get name));
  State.set count 0;
  State.set name (String.make 1 'a');
  check "no run for an equal write" "0 a" (read ())

let cleanup_receives_previous_result () =
  let add, read = log () in
  let count = State.make 0 in
  Effect.before
    ~cleanup:(fun id -> add ("clear" ^ string_of_int id))
    (fun () ->
      let id = State.get count * 10 in
      add ("start" ^ string_of_int id);
      id);
  State.set count 1;
  State.set count 2;
  check "cleanup gets the previous result" "start0 clear0 start10 clear10 start20"
    (read ())

let nested_disposed_on_rerun () =
  let runs = ref 0 in
  let a = State.make 0 in
  let b = State.make 0 in
  Effect.before (fun () ->
      ignore (State.get a);
      Effect.before (fun () ->
          ignore (State.get b);
          incr runs));
  State.set a 1;
  State.set a 2;
  runs := 0;
  State.set b 1;
  check "one inner effect after two outer re-runs" "1" (string_of_int !runs)

let mount_dispose () =
  let add, read = log () in
  let count = State.make 0 in
  let (), dispose =
    with_owner (fun () ->
        Effect.before
          ~cleanup:(fun () -> add "outer-clean")
          (fun () ->
            ignore (State.get count);
            Effect.before
              ~cleanup:(fun () -> add "inner-clean")
              (fun () -> add ("inner" ^ string_of_int (State.get count)))))
  in
  dispose ();
  State.set count 1;
  check "dispose runs cleanups and stops effects" "inner0 inner-clean outer-clean"
    (read ())

let cleanup_reads_untracked () =
  let a = State.make 0 and b = State.make 0 in
  let runs body =
    State.set a 0;
    let n = ref 0 in
    let (), dispose = with_owner (fun () -> body n) in
    State.set a 1;
    n := 0;
    State.update b (fun v -> v + 1);
    dispose ();
    string_of_int !n
  in
  let read_b _ = ignore (State.get b) in
  check "the cleanup of the effect" "0"
    (runs (fun n ->
         Effect.before ~cleanup:read_b (fun () ->
             incr n;
             ignore (State.get a))));
  check "the cleanup of an effect inside it" "0"
    (runs (fun n ->
         Effect.before (fun () ->
             incr n;
             ignore (State.get a);
             Effect.after ~cleanup:read_b ignore)));
  let disposes wrap =
    runs (fun n ->
        let (), stop = with_owner (fun () -> Effect.before ~cleanup:read_b ignore) in
        wrap (fun () ->
            incr n;
            if State.get a = 1 then stop ()))
  in
  check "an owner that an effect disposes" "0" (disposes (fun f -> Effect.before f));
  check "an owner that a memo disposes" "0"
    (disposes (fun f ->
         let m = State.memo f in
         Effect.before (fun () -> State.get m)))

let cleanup_reads_current_value () =
  let add, read = log () in
  let a = State.make 0 in
  let (), dispose =
    with_owner (fun () ->
        Effect.before
          ~cleanup:(fun old -> add (Printf.sprintf "%d:%d" old (State.get a)))
          (fun () -> State.get a))
  in
  State.set a 1;
  State.set a 2;
  dispose ();
  check "the result of the run, and the value now" "0:1 1:2 2:2" (read ())

let error_isolation () =
  let add, read = log () in
  let count = State.make 0 in
  Effect.before (fun () -> if State.get count = 1 then failwith "boom");
  Effect.before (fun () -> add (string_of_int (State.get count)));
  let raised = try State.set count 1; "no" with Failure m -> m in
  State.set count 2;
  check "other effect still runs" "0 1 2" (read ());
  check "first error raised after the flush" "boom" raised

let on_change_prev_next () =
  let add, read = log () in
  let count = State.make ~equal:Int.equal 0 in
  Effect.on_change count (fun ~prev ~next ->
      add (string_of_int prev ^ "->" ^ string_of_int next));
  State.set count 1;
  State.set count 1;
  State.set count 5;
  check "prev and next, not on the first run" "0->1 1->5" (read ())

let memo_recomputes_on_input_change () =
  let computes = ref 0 in
  let count = State.make 1 in
  let other = State.make 0 in
  let double =
    State.memo (fun () ->
        incr computes;
        State.get count * 2)
  in
  let r1 = State.get double in
  let r2 = State.get double in
  State.set other 1;
  let r3 = State.get double in
  State.set count 5;
  let r4 = State.get double in
  check "memo values" "2 2 2 10"
    (String.concat " " (List.map string_of_int [ r1; r2; r3; r4 ]));
  check "memo computes" "2" (string_of_int !computes)

let peek_does_not_track () =
  let runs = ref 0 in
  let count = State.make 0 in
  Effect.before (fun () ->
      ignore (State.peek count);
      incr runs);
  State.set count 1;
  check "peek is not a dependency" "1" (string_of_int !runs)

let outer_keeps_dependency_after_inner () =
  let outer = ref 0 in
  let count = State.make 0 in
  let other = State.make 0 in
  Effect.before (fun () ->
      ignore (State.get other);
      Effect.before (fun () -> ignore (State.get count));
      ignore (State.get count);
      incr outer);
  State.set count 1;
  State.set count 2;
  check "outer effect still reads count" "3" (string_of_int !outer)

let effect_sees_consistent_memo () =
  let add, read = log () in
  let count = State.make 1 in
  let double = State.memo (fun () -> State.get count * 2) in
  Effect.before (fun () ->
      add (Printf.sprintf "%d/%d" (State.get count) (State.get double)));
  State.set count 2;
  check "one run per write, no stale memo" "1/2 2/4" (read ())

let memo_equal_by_default () =
  let add, read = log () in
  let n = State.make 1 in
  let parity = State.memo (fun () -> State.get n mod 2) in
  Effect.before (fun () -> add (string_of_int (State.get parity)));
  State.set n 3;
  check "same memo value does not re-run effects" "1" (read ())

let effect_writing_own_state_settles () =
  let s = State.make 0 in
  Effect.before (fun () ->
      let v = State.get s in
      if v < 3 then State.set s (v + 1));
  check "a write that settles still works" "3" (string_of_int (State.peek s))

let contains text part =
  let n = String.length part in
  let rec at i =
    i + n <= String.length text && (String.sub text i n = part || at (i + 1))
  in
  at 0

let effect_writing_own_state_stops () =
  let s = State.make 0 in
  let result =
    match
      Effect.before (fun () ->
          let v = State.get s in
          if v < 1000 then State.set s (v + 1))
    with
    | () -> "no error, value " ^ string_of_int (State.peek s)
    | exception Failure m when contains m "keeps changing a State it reads" ->
        "limit"
  in
  check "a write that does not settle stops with an error" "limit" result;
  let after = State.make 0 in
  let runs = ref 0 in
  Effect.before (fun () ->
      ignore (State.get after);
      incr runs);
  State.set after 1;
  check "effects still run after the limit" "2" (string_of_int !runs)

let html (el : server element) = Private.to_html (Private.node el)
let chtml (el : client element) = Private.to_html (Private.node el)

let html_escaping () =
  check "text" "<p>a &amp; b &lt;c&gt; \"d\"</p>"
    (html (element "p" [] [ text "a & b <c> \"d\"" ]));
  check "attribute" "<a href=\"x&amp;y&quot;&lt;>\"></a>"
    (html (element "a" [ attr "href" "x&y\"<>" ] []))

let html_custom_element () =
  let label = State.make "Ada" in
  check "custom tag, attributes and a handler"
    {|<user-card name="Ada" data-id="7"><span slot="title">Hi</span></user-card>|}
    (chtml
       (element "user-card"
          [ hole_attr "name" (fun () -> Some (State.get label));
            attr "data-id" "7";
            on "card-select" (fun _ -> ());
            on_element "card-close" (fun _ -> ()) ]
          [ element "span" [ attr "slot" "title" ] [ text "Hi" ] ]))

let uri_component () =
  let show = function Some s -> s | None -> "None" in
  let encode s = show (Url.encode_uri_component s) and decode s = show (Url.decode_uri_component s) in
  List.iter
    (fun (name, text, encoded) ->
      check (name ^ ": encode") encoded (encode text);
      check (name ^ ": decode") text (decode encoded);
      check (name ^ ": round trip") text (decode (encode text)))
    [
      ("empty", "", "");
      ("ASCII", "abcXYZ019", "abcXYZ019");
      ("unreserved", "-_.!~*'()", "-_.!~*'()");
      ("reserved", ";,/?:@&=+$#", "%3B%2C%2F%3F%3A%40%26%3D%2B%24%23");
      ("space", "a b", "a%20b");
      ("plus", "a+b", "a%2Bb");
      ("percent", "100%", "100%25");
      ("control bytes", "\000\n\127", "%00%0A%7F");
      ("two bytes", {js|é|js}, "%C3%A9");
      ("three bytes", {js|€|js}, "%E2%82%AC");
      ("four bytes", {js|𐍈|js}, "%F0%90%8D%88");
      ("emoji", {js|😀|js}, "%F0%9F%98%80");
      ("mixed", {js|a é/€😀|js}, "a%20%C3%A9%2F%E2%82%AC%F0%9F%98%80");
    ];
  List.iter
    (fun (name, encoded, text) -> check (name ^ ": decode") text (decode encoded))
    [
      ("plus stays plus", "a+b", "a+b");
      ("encoded plus", "%2B", "+");
      ("lowercase hex", "%c3%a9%2b", {js|é+|js});
      ("unreserved escaped", "%41%7E%2A", "A~*");
      ("percent at the end", "100%", "None");
      ("one hex digit", "%E0%A4%A", "None");
      ("not hex", "%G1", "None");
      ("not hex, second digit", "%1G", "None");
      ("lone percent", "%", "None");
      ("truncated", "%E2%82", "None");
      ("lead byte alone", "%C3", "None");
      ("lead byte then text", "%C3a", "None");
      ("continuation byte alone", "%A9", "None");
      ("overlong", "%C0%AF", "None");
      ("overlong three bytes", "%E0%80%AF", "None");
      ("surrogate", "%ED%A0%80", "None");
      ("low surrogate", "%ED%B0%80", "None");
      ("over U+10FFFF", "%F4%90%80%80", "None");
      ("five-byte lead", "%F8%88%80%80%80", "None");
      ("byte FF", "%FF", "None");
    ];
  check "U+10FFFF: round trip" "%F4%8F%BF%BF" (encode (decode "%F4%8F%BF%BF"));
  if not Private.in_browser then
    List.iter
      (fun (name, text) -> check (name ^ ": encode") "None" (encode text))
      [ ("invalid byte", "\xff"); ("truncated", "\xe2\x82"); ("surrogate bytes", "\xed\xa0\x80") ]

let cookies () =
  let show = function Ok (name, value) -> name ^ ": " ^ value | Error message -> "Error " ^ message in
  let value_of = function
    | Ok (_, header) -> (
        match String.index_opt header ';' with
        | Some i -> String.sub header 0 i
        | None -> header)
    | Error message -> "Error " ^ message
  in
  let some = function Some s -> s | None -> "None" in
  let request cookie = Server.Testing.request ~header:(function "cookie" -> Some cookie | _ -> None) () in
  List.iter
    (fun (name, text, encoded) ->
      let written = Server.Cookie.set "n" text in
      check (name ^ ": encode") ("n=" ^ encoded) (value_of written);
      check (name ^ ": read back") text (some (Server.Cookie.get (request ("a=1; " ^ value_of written ^ "; b=2")) "n")))
    [
      ("empty", "", "");
      ("ASCII", "abcXYZ019", "abcXYZ019");
      ("unreserved", "-_.~", "-_.~");
      ("kept by encodeURIComponent", "!'()*", "%21%27%28%29%2A");
      ("reserved", ";,/?:@&=+$#", "%3B%2C%2F%3F%3A%40%26%3D%2B%24%23");
      ("quote and backslash", "\"\\", "%22%5C");
      ("space", "a b", "a%20b");
      ("percent", "100%", "100%25");
      ("control bytes", "\000\n\127", "%00%0A%7F");
      ("two bytes", {js|é|js}, "%C3%A9");
      ("three bytes", {js|€|js}, "%E2%82%AC");
      ("four bytes", {js|𐍈|js}, "%F0%90%8D%88");
      ("emoji", {js|😀|js}, "%F0%9F%98%80");
      ("as Browser.set_cookie", {js|a b;c=d/é|js}, "a%20b%3Bc%3Dd%2F%C3%A9");
      ("JS string as Browser.set_cookie", {js|é€😀|js} ^ "!'()*", "%C3%A9%E2%82%AC%F0%9F%98%80%21%27%28%29%2A");
    ];
  check "defaults" "set-cookie: n=v; Path=/; HttpOnly; SameSite=Lax" (show (Server.Cookie.set "n" "v"));
  check "every attribute" "set-cookie: n=v; Path=/a; Domain=example.com; Max-Age=60; SameSite=Strict; Secure"
    (show
       (Server.Cookie.set ~max_age:60 ~path:"/a" ~domain:"example.com" ~same_site:`Strict ~secure:true ~http_only:false
          "n" "v"));
  check "SameSite=None with Secure" "set-cookie: n=v; Path=/; HttpOnly; SameSite=None; Secure"
    (show (Server.Cookie.set ~same_site:`None ~secure:true "n" "v"));
  check "__Host- with Secure" "set-cookie: __Host-n=v; Path=/; HttpOnly; SameSite=Lax; Secure"
    (show (Server.Cookie.set ~secure:true "__Host-n" "v"));
  check "__Secure- with Secure and a domain" "set-cookie: __Secure-n=v; Path=/a; Domain=example.com; HttpOnly; SameSite=Lax; Secure"
    (show (Server.Cookie.set ~secure:true ~path:"/a" ~domain:"example.com" "__Secure-n" "v"));
  let set = "Error Yuka.Server.Cookie.set: " in
  List.iter
    (fun (name, expected, result) -> check name expected (show result))
    [
      ("empty name", set ^ "invalid cookie name ", Server.Cookie.set "" "v");
      ("name with a space", set ^ "invalid cookie name a b", Server.Cookie.set "a b" "v");
      ("name with =", set ^ "invalid cookie name a=b", Server.Cookie.set "a=b" "v");
      ("name with ;", set ^ "invalid cookie name a;b", Server.Cookie.set "a;b" "v");
      ("name with a quote", set ^ "invalid cookie name a\"b", Server.Cookie.set "a\"b" "v");
      ("name with a non-ASCII byte", set ^ {js|invalid cookie name é|js}, Server.Cookie.set {js|é|js} "v");
      ("relative path", set ^ "invalid path x", Server.Cookie.set ~path:"x" "n" "v");
      ("empty path", set ^ "invalid path ", Server.Cookie.set ~path:"" "n" "v");
      ("path with ;", set ^ "invalid path /;Domain=evil", Server.Cookie.set ~path:"/;Domain=evil" "n" "v");
      ("path with a newline", set ^ "invalid path /\n", Server.Cookie.set ~path:"/\n" "n" "v");
      ("empty domain", set ^ "invalid domain ", Server.Cookie.set ~domain:"" "n" "v");
      ("domain with ;", set ^ "invalid domain a;Secure", Server.Cookie.set ~domain:"a;Secure" "n" "v");
      ("domain with a space", set ^ "invalid domain a b", Server.Cookie.set ~domain:"a b" "n" "v");
      ("SameSite=None without Secure", set ^ "SameSite=None needs ~secure:true", Server.Cookie.set ~same_site:`None "n" "v");
      ( "__Host- without Secure",
        set ^ "a __Host- cookie needs ~secure:true, the path / and no domain",
        Server.Cookie.set "__Host-n" "v" );
      ( "__Host- with another path",
        set ^ "a __Host- cookie needs ~secure:true, the path / and no domain",
        Server.Cookie.set ~secure:true ~path:"/a" "__Host-n" "v" );
      ( "__Host- with a domain",
        set ^ "a __Host- cookie needs ~secure:true, the path / and no domain",
        Server.Cookie.set ~secure:true ~domain:"example.com" "__Host-n" "v" );
      ( "__host- in lowercase",
        set ^ "a __Host- cookie needs ~secure:true, the path / and no domain",
        Server.Cookie.set "__host-n" "v" );
      ("__Secure- without Secure", set ^ "a __Secure- cookie needs ~secure:true", Server.Cookie.set "__Secure-n" "v");
      ("__SECURE- in uppercase", set ^ "a __Secure- cookie needs ~secure:true", Server.Cookie.set "__SECURE-n" "v");
    ];
  if not Private.in_browser then
    check "a value that is not UTF-8" (set ^ "invalid value, not valid UTF-8") (show (Server.Cookie.set "n" "\xff"));
  check "drop" "set-cookie: n=; Path=/; Max-Age=0; HttpOnly; SameSite=Lax" (show (Server.Cookie.drop "n"));
  check "drop with a path and a domain" "set-cookie: n=; Path=/a; Domain=example.com; Max-Age=0; HttpOnly; SameSite=Lax"
    (show (Server.Cookie.drop ~path:"/a" ~domain:"example.com" "n"));
  check "drop a __Host- cookie" "set-cookie: __Host-n=; Path=/; Max-Age=0; HttpOnly; SameSite=Lax; Secure"
    (show (Server.Cookie.drop "__Host-n"));
  check "drop a __Secure- cookie" "set-cookie: __Secure-n=; Path=/; Max-Age=0; HttpOnly; SameSite=Lax; Secure"
    (show (Server.Cookie.drop "__Secure-n"));
  check "drop a __Host- cookie with a domain"
    "Error Yuka.Server.Cookie.drop: a __Host- cookie needs ~secure:true, the path / and no domain"
    (show (Server.Cookie.drop ~domain:"example.com" "__Host-n"));
  check "drop with a bad name" "Error Yuka.Server.Cookie.drop: invalid cookie name a b" (show (Server.Cookie.drop "a b"));
  let read cookie = some (Server.Cookie.get (request cookie) "n") in
  check "drop reads back empty" "" (read (value_of (Server.Cookie.drop "n")));
  check "no cookie" "None" (read "a=1");
  check "a value that does not decode" "None" (read "n=%ZZ");
  check "a value with bytes that are not UTF-8" "None" (read "n=%FF");
  check "the raw value stays raw" "a%20b" (some (Server.Request.cookie (request "n=a%20b") "n"));
  check "a quoted value" "a b" (read "n=\"a%20b\"")

let html_adjacent_texts () =
  check "separator" "<p>a<!---->b<!---->c</p>"
    (html (element "p" [] [ text "a"; text "b"; text "c" ]));
  check "across a fragment" "<p>a<!---->b</p>"
    (html (element "p" [] [ text "a"; fragment [ text "b" ] ]));
  check "element between" "<p>a<b></b>b</p>"
    (html (element "p" [] [ text "a"; element "b" [] []; text "b" ]))

let html_empty_text () =
  check "nothing" "<p></p>" (html (element "p" [] [ text "" ]));
  check "no separator for empty first" "<p>a</p>"
    (html (element "p" [] [ text ""; text "a" ]))

let html_hole () =
  let runs = ref 0 in
  let s = State.make "x" in
  let el =
    element "p" []
      [ hole (fun () -> incr runs; text (State.get s)); text "t" ]
  in
  check "markers" "<p><!--[-->x<!--]-->t</p>" (chtml el);
  check "function runs once" "1" (string_of_int !runs)

let html_each () =
  let el =
    element "ul" []
      [
        each_array ~key:string_of_int
          (fun () -> [| 1; 2 |])
          (fun n -> element "li" [] [ text (string_of_int n) ]);
      ]
  in
  check "items" "<ul><li>1</li><li>2</li></ul>"
    (chtml el);
  check "empty" "<!--[--><!--]-->"
    (chtml (each_array ~key:string_of_int (fun () -> [||]) (fun _ -> empty)));
  check "texts in items stay apart" "<!--[--><!--[-->a<!--]--><!--[-->b<!--]--><!--]-->"
    (chtml (each_array ~key:Fun.id (fun () -> [| "a"; "b" |]) text));
  check "a duplicate key keeps the first item" "<ul><li>a1</li><li>b</li></ul>"
    (chtml
       (element "ul" []
          [ each_array ~key:(fun s -> String.sub s 0 1) (fun () -> [| "a1"; "b"; "a2" |]) (fun v -> element "li" [] [ text v ]) ]))

let html_dynamic_attribute () =
  let s = State.make (Some "v") in
  let el = element "i" [ hole_attr "title" (fun () -> State.get s) ] [] in
  check "Some" "<i title=\"v\"></i>" (chtml el);
  State.set s None;
  check "None" "<i></i>" (chtml el)

let html_handler () =
  check "not written" "<button id=\"b\">go</button>"
    (chtml
       (element "button"
          [ attr "id" "b"; on "click" (fun _ -> ()) ]
          [ text "go" ]))

let html_void () =
  check "void" "<p>a<br>b<input type=\"text\"></p>"
    (html
       (element "p" []
          [ text "a"; element "br" [] []; text "b";
            element "input" [ attr "type" "text" ] [ text "ignored" ] ]))

let html_nested () =
  check "nested" "<div class=\"c\"><ul><li>1</li></ul></div>"
    (html
       (element "div" [ attr "class" "c" ]
          [ element "ul" [] [ element "li" [] [ text "1" ] ] ]))

let html_effect_skipped () =
  let runs = ref 0 in
  let component () =
    Effect.after (fun () -> incr runs);
    Effect.before (fun () -> incr runs);
    element "p" [] []
  in
  let in_hole = element "div" [] [ hole (fun () -> component () |> fun e -> (Private.element (Private.node e) : client element)) ] in
  check "hole html" "<div><p></p></div>" (chtml in_hole);
  check "hole body effect not run" "0" (string_of_int !runs);
  check "build and print" "<p></p>"
    (Private.render_html (fun () -> Private.node (component ())));
  check "build effect not run" "0" (string_of_int !runs);
  check "flag restored" "false" (string_of_bool (Private.server_rendering ()));
  (try
     ignore
       (Private.to_html
          (Private.node (element "p" [] [ hole (fun () -> failwith "x") ])))
   with Failure _ -> ());
  check "flag restored after exception" "false"
    (string_of_bool (Private.server_rendering ()));
  let (), dispose = with_owner (fun () -> ignore (component ())) in
  dispose ();
  check "runs in mount" "2" (string_of_int !runs)

let title_server_skipped () =
  let reads = ref 0 in
  let component () =
    Browser.title (fun () ->
        incr reads;
        "t");
    element "p" [] []
  in
  check "server render prints no title" "<p></p>" (Private.render_html (fun () -> Private.node (component ())));
  check "server render does not call the function" "0" (string_of_int !reads)

let show_json = Json.to_string

let parse s =
  match Json.of_string s with Ok j -> show_json j | Error m -> "error: " ^ m

let is_error s = match Json.of_string s with Error _ -> "error" | Ok _ -> "ok"

let browser = match Sys.backend_type with Sys.Other _ -> true | Sys.Native | Sys.Bytecode -> false

let shape s =
  match Json.of_string s with
  | Ok (`Int i) -> "Int " ^ string_of_int i
  | Ok (`Float f) -> "Float " ^ if f = 0. && 1. /. f < 0. then "-0" else Printf.sprintf "%g" f
  | Ok j -> show_json j
  | Error m -> "error: " ^ m

let units s =
  match Json.of_string s with
  | Ok (`String x) -> String.concat " " (List.init (String.length x) (fun i -> Printf.sprintf "%x" (Char.code x.[i])))
  | Ok j -> show_json j
  | Error m -> "error: " ^ m

let json_round_trip () =
  let values : Json.t list =
    [ `Null; `Bool true; `Bool false; `Int 0; `Int (-42); `Float 1.5;
      `Float (-0.25); `Float 1e100; `String ""; `String "a\"b\\c\n\t\r";
      `String "caf\xc3\xa9 \xe2\x82\xac \xf0\x9f\x98\x80"; `List [];
      `Assoc []; `List [ `Int 1; `List [ `Null; `Assoc [ ("k", `String "v") ] ] ];
      `Assoc [ ("a", `Int 1); ("b", `List [ `Float 2.5 ]) ] ]
  in
  List.iter
    (fun v ->
      match Json.of_string (show_json v) with
      | Ok v' -> if v <> v' then raise (Failed ("round trip: " ^ show_json v))
      | Error m -> raise (Failed ("round trip error: " ^ m)))
    values;
  check "1.0" (if browser then "Int 1" else "Float 1") (shape (show_json (`Float 1.0)));
  check "Codec.float reads 1.0" "1.0"
    (match Result.bind (Json.of_string "1.0") (Codec.decode Codec.float) with
    | Ok f -> if f = 1.0 then "1.0" else Printf.sprintf "%g" f
    | Error m -> m);
  check "Codec.int reads 1" "1"
    (match Result.bind (Json.of_string "1") (Codec.decode Codec.int) with
    | Ok n -> string_of_int n
    | Error m -> m)

let json_printing () =
  check "compact" "{\"a\":[1,2.5,null,true],\"b\":\"x\"}"
    (show_json (`Assoc [ ("a", `List [ `Int 1; `Float 2.5; `Null; `Bool true ]); ("b", `String "x") ]));
  check "float keeps a dot" "1.0" (show_json (`Float 1.0));
  check "a tie at 17 digits rounds to even" "1234567890123456.2"
    (show_json (`Float 1234567890123456.25));
  check "a tie at 17 digits rounds up to even" "1234567890123456.8"
    (show_json (`Float 1234567890123456.75));
  check "control chars" "\"\\u0001\\b\\f\\n\"" (show_json (`String "\001\b\012\n"));
  check "utf-8 kept" "\"caf\xc3\xa9\"" (show_json (`String "caf\xc3\xa9"));
  check "nan" "null" (show_json (`Float nan))

let json_script_safety () =
  let s = show_json (`String "</script><!--") in
  check "no less-than" "\"\\u003c/script>\\u003c!--\"" s;
  check "reads back" "</script><!--"
    (match Json.of_string s with Ok (`String x) -> x | _ -> "bad")

let json_parser () =
  check "escapes" "\"a\\n\\\"\\\\/\\b\""
    (parse "\"a\\n\\\"\\\\\\/\\b\"");
  check "unicode escape" (if browser then "e9 20ac" else "c3 a9 e2 82 ac") (units "\"\\u00e9\\u20AC\"");
  check "unicode escape is the text" (units {js|"é€"|js}) (units "\"\\u00e9\\u20AC\"");
  check "surrogate pair" (if browser then "d83d de00" else "f0 9f 98 80") (units "\"\\ud83d\\ude00\"");
  check "surrogate pair is the text" (units {js|"😀"|js}) (units "\"\\ud83d\\ude00\"");
  check "whitespace" "{\"a\":[1,2]}" (parse " { \"a\" : [ 1 , 2 ] }\n");
  check "int" "`Int" (match Json.of_string "123" with Ok (`Int 123) -> "`Int" | _ -> "other");
  check "negative int" "`Int" (match Json.of_string "-7" with Ok (`Int (-7)) -> "`Int" | _ -> "other");
  check "float dot" (if browser then "Int 1" else "Float 1") (shape "1.0");
  check "float exp" (if browser then "Int 100" else "Float 100") (shape "1e2");
  check "float neg exp" "`Float" (match Json.of_string "-2.5E-1" with Ok (`Float (-0.25)) -> "`Float" | _ -> "other");
  check "empty containers" "[[],{}]" (parse "[[],{}]");
  check "nested" "{\"a\":{\"b\":[{\"c\":null}]}}" (parse "{\"a\":{\"b\":[{\"c\":null}]}}")

let json_invalid () =
  List.iter
    (fun s -> check ("invalid " ^ String.escaped s) "error" (is_error s))
    [ ""; " "; "["; "[1,]"; "{\"a\"}"; "{\"a\":1,}"; "{a:1}"; "tru"; "nul";
      "01"; "1."; ".5"; "-"; "1e"; "\"abc"; "\"\\x\""; "\"\\u12\""; "1 2"; "[1] x";
      "'a'"; "\"a\nb\"" ];
  check "lone high surrogate" (if browser then "d83d" else "error: lone surrogate at 7") (units "\"\\ud83d\"");
  check "lone low surrogate" (if browser then "de00" else "error: lone surrogate at 7") (units "\"\\ude00\"");
  check "high surrogate before a letter" (if browser then "d83d 41" else "error: invalid surrogate pair at 13")
    (units "\"\\ud83d\\u0041\"")

let json_objects_and_zero () =
  check "integer-like keys" (if browser then {|{"1":2,"2":1}|} else {|{"2":1,"1":2}|}) (parse {|{"2":1,"1":2}|});
  check "duplicate keys" (if browser then {|{"a":3,"b":2}|} else {|{"a":1,"b":2,"a":3}|})
    (parse {|{"a":1,"b":2,"a":3}|});
  check "minus zero" (if browser then "Int 0" else "Float -0") (shape "-0.0")

let codec_ok c v = Codec.decode c (Codec.encode c v)

let codec_round_trip () =
  let open Codec in
  check "int" "Ok 5" (match codec_ok int 5 with Ok n -> "Ok " ^ string_of_int n | Error m -> m);
  check "string" "Ok a<b" (match codec_ok string "a<b" with Ok s -> "Ok " ^ s | Error m -> m);
  check "bool" "true" (match codec_ok bool true with Ok b -> string_of_bool b | Error m -> m);
  check "unit" "ok" (match codec_ok unit () with Ok () -> "ok" | Error m -> m);
  check "float" "2.5" (match codec_ok float 2.5 with Ok f -> string_of_float f | Error m -> m);
  check "list" "1,2,3"
    (match codec_ok (list int) [ 1; 2; 3 ] with
    | Ok l -> String.concat "," (List.map string_of_int l)
    | Error m -> m);
  check "array" "a,b"
    (match codec_ok (array string) [| "a"; "b" |] with
    | Ok a -> String.concat "," (Array.to_list a)
    | Error m -> m);
  check "option" "None Some 1"
    (match (codec_ok (option int) None, codec_ok (option int) (Some 1)) with
    | Ok None, Ok (Some 1) -> "None Some 1"
    | _ -> "bad");
  check "option encoding" "null" (show_json (Codec.encode (option int) None));
  check "nested" "[[1],[]]"
    (show_json (Codec.encode (list (list int)) [ [ 1 ]; [] ]));
  let tagged = Codec.make ~encode:(fun n -> `String (string_of_int n)) ~decode:(function
    | `String s -> Option.to_result ~none:"not a number" (int_of_string_opt s)
    | _ -> Error "not a string") in
  check "make" "Ok 7" (match codec_ok tagged 7 with Ok n -> "Ok " ^ string_of_int n | Error m -> m);
  let wrapped = Codec.map (fun s -> `Name s) (fun (`Name s) -> s) string in
  check "map encode" "\"x\"" (show_json (Codec.encode wrapped (`Name "x")));
  check "map decode" "Ok y" (match Codec.decode wrapped (`String "y") with Ok (`Name s) -> "Ok " ^ s | Error m -> m)

let codec_errors () =
  let open Codec in
  let is_err = function Error _ -> "error" | Ok _ -> "ok" in
  check "int from string" "error" (is_err (decode int (`String "1")));
  check "int from float" "error" (is_err (decode int (`Float 1.5)));
  check "int from an integral float" "Ok 3" (match decode int (`Float 3.) with Ok n -> "Ok " ^ string_of_int n | Error m -> m);
  check "int from a float out of range" "error" (is_err (decode int (`Float 1e300)));
  check "float from int" "ok" (is_err (decode float (`Int 1)));
  check "float value" "3." (match decode float (`Int 3) with Ok f -> Printf.sprintf "%g." f | Error m -> m);
  check "string from null" "error" (is_err (decode string `Null));
  check "list bad item" "error" (is_err (decode (list int) (`List [ `Int 1; `String "x" ])));
  check "list from int" "error" (is_err (decode (list int) (`Int 1)));
  check "option bad inner" "error" (is_err (decode (option int) (`String "x")));
  check "unit from int" "error" (is_err (decode unit (`Int 0)))

let status_text f = function
  | Async.Pending -> "pending"
  | Async.Done v -> "done " ^ f v
  | Async.Failed m -> "failed " ^ m

let async_settle_once () =
  let a, resolve, fail = Async.make () in
  check "pending" "pending" (status_text string_of_int (Async.status a));
  resolve 1;
  resolve 2;
  fail "late";
  check "first wins" "done 1" (status_text string_of_int (Async.status a));
  let b, resolve, fail = Async.make () in
  fail "boom";
  resolve 1;
  check "failure wins" "failed boom" (status_text string_of_int (Async.status b));
  check "return" "done 3" (status_text string_of_int (Async.status (Async.return 3)));
  check "failed" "failed no" (status_text string_of_int (Async.status (Async.failed "no")))

let async_on_settled () =
  let add, read = log () in
  let a, resolve, _ = Async.make () in
  Async.on_settled a (fun st -> add ("first:" ^ status_text string_of_int st));
  Async.on_settled a (fun st -> add ("second:" ^ status_text string_of_int st));
  check "nothing before" "" (read ());
  resolve 1;
  check "order" "first:done 1 second:done 1" (read ());
  Async.on_settled a (fun st -> add ("late:" ^ status_text string_of_int st));
  check "now when settled" "first:done 1 second:done 1 late:done 1" (read ());
  resolve 2;
  check "callbacks run once" "first:done 1 second:done 1 late:done 1" (read ())

let async_map_bind () =
  let a, resolve, _ = Async.make () in
  let m = Async.map (fun n -> n * 2) a in
  check "map pending" "pending" (status_text string_of_int (Async.status m));
  resolve 4;
  check "map done" "done 8" (status_text string_of_int (Async.status m));
  let inner, resolve_inner, _ = Async.make () in
  let b = Async.bind (Async.return 1) (fun _ -> inner) in
  check "bind waits for inner" "pending" (status_text string_of_int (Async.status b));
  resolve_inner 9;
  check "bind done" "done 9" (status_text string_of_int (Async.status b));
  let f = Async.map succ (Async.failed "e1") in
  check "map failure" "failed e1" (status_text string_of_int (Async.status f));
  let g = Async.bind (Async.return 1) (fun _ -> (Async.failed "e2" : int Async.t)) in
  check "bind inner failure" "failed e2" (status_text string_of_int (Async.status g));
  let called = ref false in
  let h = Async.bind (Async.failed "e3") (fun _ -> called := true; Async.return 1) in
  check "bind skips on failure" "failed e3 false"
    (status_text string_of_int (Async.status h) ^ " " ^ string_of_bool !called)

let async_map_bind_raise () =
  let failed a = match Async.status a with Async.Failed _ -> "failed" | Async.Done _ -> "done" | Async.Pending -> "pending" in
  check "map raises on a settled value" "failed" (failed (Async.map (fun _ -> failwith "view") (Async.return 1)));
  check "bind raises on a settled value" "failed"
    (failed (Async.bind (Async.return 1) (fun _ -> (failwith "view" : int Async.t))));
  let a, resolve, _ = Async.make () in
  let m = Async.map (fun _ -> failwith "view") a in
  let b = Async.bind a (fun _ -> (failwith "view" : int Async.t)) in
  resolve 1;
  check "map raises after resolve" "failed" (failed m);
  check "bind raises after resolve" "failed" (failed b)

let async_watch () =
  let add, read = log () in
  let a, resolve, _ = Async.make () in
  let w = Async.watch a in
  Effect.before (fun () -> add (status_text string_of_int (State.get w)));
  resolve 7;
  check "effect sees the update" "pending done 7" (read ());
  let w2 = Async.watch (Async.return 1) in
  check "already settled" "done 1" (status_text string_of_int (State.peek w2))

let double =
  Action.mutation ~name:"double" ~input:Codec.int ~output:Codec.int

let with_transport f body =
  let saved = !Private.call_action in
  Private.call_action := f;
  match body () with
  | v -> Private.call_action := saved; v
  | exception e -> Private.call_action := saved; raise e

let action_call () =
  check "name" "double" (Action.name double);
  let seen = ref "" in
  let call transport = with_transport transport (fun () -> Async.status (Action.call double 21)) in
  let show = function
    | Async.Done (Ok n) -> "ok " ^ string_of_int n
    | Async.Done (Error e) -> "error " ^ Status.error_to_string e
    | Async.Failed m -> "failed " ^ m
    | Async.Pending -> "pending"
  in
  let result =
    call (fun name input k ->
        seen := name ^ " " ^ show_json input;
        (match input with `Int n -> k (Ok (`Int (n * 2))) | _ -> k (Error Status.Server));
        ignore)
  in
  check "transport got" "double 21" !seen;
  check "decoded output" "ok 42" (show result);
  check "a decode error is Protocol" "error protocol error: expected int, got \"x\""
    (show (call (fun _ _ k -> k (Ok (`String "x")); ignore)));
  check "a transport error stays" "error forbidden"
    (show (call (fun _ _ k -> k (Error Status.Forbidden); ignore)))

let html_island () =
  let item name =
    runtime_island ~name
      ~props:(`Assoc [ ("t", `String "</script>") ])
      (fun () ->
        Effect.after (fun () -> failwith "after ran on the server");
        Effect.before (fun () -> failwith "before ran on the server");
        element "b" [] [ hole (fun () -> text "") ])
  in
  check "island"
    "<div><yuka-island data-name=\"Counter\" data-id=\"i1\" style=\"display:contents\"><b></b></yuka-island><script type=\"application/json\" data-yuka-props=\"i1\">{\"t\":\"\\u003c/script>\"}</script>t<yuka-island data-name=\"Related\" data-id=\"i2\" style=\"display:contents\"><b></b></yuka-island><script type=\"application/json\" data-yuka-props=\"i2\">{\"t\":\"\\u003c/script>\"}</script></div>"
    (html (element "div" [] [ item "Counter"; text "t"; item "Related" ]));
  check "counter restarts" "i1"
    (let h = html (item "Counter") in
     let key = "data-id=\"" in
     let rec find i = if String.sub h i (String.length key) = key then i + String.length key else find (i + 1) in
     let start = find 0 in
     String.sub h start 2)

let island_entry () =
  let e =
    runtime_entry ~name:"Counter" (fun props ->
        match Codec.decode Codec.int props with
        | Ok n -> Ok (fun () -> element "i" [] [ text (string_of_int n) ])
        | Error m -> Error m)
  in
  check "name" "Counter" (Private.entry_name e);
  (match Private.entry_decode e (`Int 3) with
  | Ok build -> check "built" "<i>3</i>" (Private.to_html (build ()))
  | Error m -> raise (Failed m));
  check "decode error" "error"
    (match Private.entry_decode e (`String "x") with Error _ -> "error" | Ok _ -> "ok")

let untracked_no_dependency () =
  let runs = ref 0 in
  let s = State.make 0 in
  Effect.before (fun () ->
      ignore (State.untrack (fun () -> State.get s));
      incr runs);
  State.set s 1;
  check "untracked read" "1" (string_of_int !runs);
  let r : int State.read = State.read_only s in
  State.set s 2;
  check "a read-only view follows its State" "2" (string_of_int (State.get r))

let html_await () =
  let a, resolve, fail = Async.make () in
  let el =
    element "p" []
      [ Await.make ~failed:(fun m -> text ("E" ^ m)) ~async:a ~loading:(text "L")
          ~children:(fun n -> text (string_of_int n)) () ]
  in
  check "pending" "<p><!--[-->L<!--]--></p>" (html el);
  resolve 3;
  check "settled" "<p><!--[-->3<!--]--></p>" (html el);
  let b, _, fail_b = Async.make () in
  let el_b = Await.make ~failed:(fun m -> text ("E" ^ m)) ~async:b ~loading:(text "L") ~children:(fun () -> text "x") () in
  fail_b "no";
  check "failed" "<!--[-->Eserver error<!--]-->" (html el_b);
  ignore fail;
  let c = Await.make ~async:(Async.failed "z") ~loading:(text "L") ~children:(fun () -> text "x") () in
  check "default failed is empty" "<!--[--><!--]-->" (html c)

let html_streaming_session () =
  let a, resolve, _ = Async.make () in
  let b, _, _ = Async.make () in
  let s = Private.session ~streaming:true ~islands_only:false in
  let first =
    Private.print s (fun () ->
        Private.node
          (element "p" []
             [ Await.make ~async:a ~loading:(text "L") ~children:(fun n -> text (string_of_int n)) ();
               Await.make ~async:(Async.return 1) ~loading:(text "no") ~children:(fun n -> text (string_of_int n)) ();
               Await.make ~async:b ~loading:(text "M") ~children:(fun n -> text (string_of_int n)) () ]))
  in
  check "shell" "<p><!--[s1-->L<!--]--><!--[-->1<!--]--><!--[s2-->M<!--]--></p>" first;
  let pending = Private.take_pending s in
  check "pending ids in order" "s1 s2"
    (String.concat " "
       (List.map
          (function
          | Private.Pending_await { id; _ } | Private.Pending_async { id; _ } -> id
          | Private.Pending_answer { key; _ } -> key)
          pending));
  check "taken once" "0" (string_of_int (List.length (Private.take_pending s)));
  match pending with
  | Private.Pending_await { id; subscribe; fill; _ } :: _ ->
      check "id" "s1" id;
      let seen = ref false in
      subscribe (fun () -> seen := true);
      check "not yet" "false" (string_of_bool !seen);
      resolve 5;
      check "subscribe fires" "true" (string_of_bool !seen);
      check "fill" "5" (fill ())
  | _ -> raise (Failed "pending shape")

let codec_async_inline () =
  let codec = Codec.async Codec.int in
  let show = function
    | Ok a -> (match Async.status a with Async.Done n -> "done " ^ string_of_int n | Async.Failed m -> "failed " ^ m | Async.Pending -> "pending")
    | Error m -> "error " ^ m
  in
  check "ok" "done 4" (show (Codec.decode codec (`Assoc [ ("$async", `String "a1"); ("ok", `Int 4) ])));
  check "error" "failed e" (show (Codec.decode codec (`Assoc [ ("$async", `String "a1"); ("error", `String "e") ])));
  check "garbage" "error" (match Codec.decode codec (`Int 1) with Error _ -> "error" | Ok _ -> "ok");
  check "encode settled" "{\"$async\":\"a0\",\"ok\":2}"
    (show_json (Codec.encode codec (Async.return 2)))

let html_int_float_list () =
  check "ints are two texts" "<p>-3<!---->2</p>"
    (html (element "p" [] [ int (-3); int 2 ]));
  check "float" "2.5" (html (float 2.5));
  check "whole float" "1.0" (html (float 1.0));
  check "list" "<ul><li>a</li><li>b</li></ul>"
    (html
       (element "ul" []
          [ fragment [ element "li" [] [ text "a" ]; element "li" [] [ text "b" ] ] ]))

let with_platform p body =
  let saved = !Private.platform in
  Private.platform := p;
  match body () with
  | () -> Private.platform := saved
  | exception e ->
      Private.platform := saved;
      raise e

let platform_delegation () =
  let add, read = log () in
  let event : Event.t = Obj.magic 0 in
  let base = !Private.platform in
  with_platform
    {
      base with
      stop_propagation = (fun _ -> add "stop");
      target_tag = (fun _ -> "li");
      shift_key = (fun _ -> true);
      alt_key = (fun _ -> false);
      client_x = (fun _ -> 12.5);
      client_y = (fun _ -> 34.);
      navigate =
        (fun ~replace ~keep_scroll ~transition url ->
          add
            ((if replace then "replace:" else "go:")
            ^ (if keep_scroll then "keep:" else "")
            ^ (match transition with Some true -> "vt:" | Some false -> "novt:" | None -> "")
            ^ url));
      refresh = (fun () -> add "refresh");
      focus = (fun id -> add ("focus:" ^ id));
      scroll_into_view = (fun id -> add ("scroll:" ^ id));
    }
    (fun () ->
      Event.stop_propagation event;
      add (Event.target_tag event);
      add (string_of_bool (Event.shift_key event));
      add (string_of_bool (Event.alt_key event));
      add (Printf.sprintf "%g,%g" (Event.client_x event) (Event.client_y event));
      Browser.navigate "/a?b=1";
      Browser.navigate ~replace:true "/c";
      Browser.navigate ~keep_scroll:true "/d";
      Browser.navigate ~transition:false "/e";
      Browser.navigate ~transition:true "/f";
      Browser.refresh ();
      Browser.focus "box";
      Browser.scroll_into_view "row-2");
  check "calls reach the platform"
    "stop li true false 12.5,34 go:/a?b=1 replace:/c go:keep:/d go:novt:/e go:vt:/f refresh focus:box scroll:row-2" (read ())

let async_on_result () =
  let add, read = log () in
  let show = function Ok n -> "ok " ^ string_of_int n | Error m -> "error " ^ m in
  let a, resolve, _ = Async.make () in
  Async.on_result a (fun r -> add (show r));
  Async.on_result a (fun r -> add ("again " ^ show r));
  check "nothing while pending" "" (read ());
  resolve 1;
  resolve 2;
  check "ok once, in order" "ok 1 again ok 1" (read ());
  let b, _, fail = Async.make () in
  Async.on_result b (fun r -> add (show r));
  fail "boom";
  Async.on_result (Async.return 5) (fun r -> add (show r));
  check "error and already settled" "ok 1 again ok 1 error boom ok 5" (read ())

let html_slot () =
  let content = Private.Slot.make (element "p" [] [ text "x" ]) in
  check "slot with content" "<div><!--[$--><p>x</p><!--]--></div>"
    (chtml (element "div" [] [ Private.slot content ]));
  let empty_slot = Private.Slot.empty () in
  check "empty slot" "<!--[$--><!--]-->" (chtml (Private.slot empty_slot));
  check "runtime slot with content" "<!--[$--><p>x</p><!--]-->"
    (chtml (runtime_slot (Some (element "p" [] [ text "x" ]))));
  check "runtime slot without content" "<!--[$--><!--]-->" (chtml (runtime_slot None));
  check "text before and after" "<b>a<!--[$-->b<!--]-->c</b>"
    (chtml
       (element "b" []
          [ text "a"; Private.slot (Private.Slot.make (text "b")); text "c" ]));
  check "content" "some"
    (match Private.slot_content content with Some _ -> "some" | None -> "none");
  check "no content when empty" "none"
    (match Private.slot_content empty_slot with Some _ -> "some" | None -> "none");
  check "dom empty at first" "0" (string_of_int (List.length !(Private.slot_dom content)));
  Private.slot_dom content := [ Obj.repr 1 ];
  check "dom is shared" "1" (string_of_int (List.length !(Private.slot_dom content)))

let html_island_loading () =
  let make start =
    html (runtime_island ?start ~name:"Counter" ~props:`Null (fun () -> text ""))
  in
  let prefix = "<yuka-island data-name=\"Counter\" data-id=\"i1\" style=\"display:contents\"" in
  let start loading = String.sub (make loading) (String.length prefix) 18 in
  check "default" ("><" ^ "/yuka-island>") (String.sub (make None) (String.length prefix) 15);
  check "load" "></yuka-island>" (String.sub (make (Some `Load)) (String.length prefix) 15);
  check "idle" " data-start=\"idle\"" (String.sub (make (Some `Idle)) (String.length prefix) 18);
  check "visible" " data-start=\"visible\"" (String.sub (make (Some `Visible)) (String.length prefix) 21);
  check "interaction" " data-start=\"interaction\"" (String.sub (make (Some `Interaction)) (String.length prefix) 25);
  ignore start

type with_function = { f : int -> int; n : int }

let default_equality () =
  let runs name make set =
    let count = ref 0 in
    let s = State.make make in
    Effect.before (fun () -> ignore (State.get s); incr count);
    set s;
    ignore name;
    !count
  in
  check "equal string built at run time" "1"
    (string_of_int
       (runs "string" (String.make 2 'a') (fun s -> State.set s (String.make 2 'a'))));
  check "different string" "2"
    (string_of_int (runs "string" "a" (fun s -> State.set s "b")));
  check "equal float built at run time" "1"
    (string_of_int
       (runs "float" (float_of_int 3 /. 2.) (fun s -> State.set s (float_of_int 3 /. 2.))));
  check "equal list is a change" "2"
    (string_of_int
       (runs "list" [ 1; 2 ] (fun s -> State.set s (List.map succ [ 0; 1 ]))));
  let list = List.map succ [ 0; 1 ] in
  check "same list is not a change" "1"
    (string_of_int (runs "list" list (fun s -> State.set s list)));
  check "float nan is a change" "2"
    (string_of_int (runs "nan" Float.nan (fun s -> State.set s Float.nan)));
  check "same int is not a change" "1"
    (string_of_int (runs "int" 7 (fun s -> State.set s (3 + 4))));
  check "same constant constructor is not a change" "1"
    (string_of_int (runs "variant" `On (fun s -> State.set s `On)));
  let value = { f = (fun x -> x + 1); n = 1 } in
  check "same record with a function is equal" "1"
    (string_of_int (runs "fn" value (fun s -> State.set s value)));
  check "new record with the same function and fields is a change" "2"
    (string_of_int
       (runs "fn" value (fun s -> State.set s { f = value.f; n = 1 })));
  check "record with another function is a change" "2"
    (string_of_int
       (runs "fn" value (fun s -> State.set s { f = (fun x -> x * 2); n = 1 })));
  let memo_runs = ref 0 in
  let n = State.make 1 in
  let parity = State.memo (fun () -> [ State.get n mod 2 ]) in
  Effect.before (fun () -> ignore (State.get parity); incr memo_runs);
  State.set n 3;
  check "memo with a new list re-runs" "2" (string_of_int !memo_runs);
  let seen = ref 0 in
  let s = State.make "a" in
  Effect.on_change s (fun ~prev:_ ~next:_ -> incr seen);
  State.set s (String.make 1 'a');
  State.set s "b";
  check "on_change uses the same equality" "1" (string_of_int !seen)

let structural_equal_option () =
  let runs = ref 0 in
  let s = State.make ~equal:( = ) [ 1; 2 ] in
  Effect.before (fun () -> ignore (State.get s); incr runs);
  State.set s (List.map succ [ 0; 1 ]);
  check "~equal:( = ) skips an equal list" "1" (string_of_int !runs);
  State.set s [ 3 ];
  check "~equal:( = ) runs on a different list" "2" (string_of_int !runs);
  let memo_runs = ref 0 in
  let n = State.make 1 in
  let parity = State.memo ~equal:( = ) (fun () -> [ State.get n mod 2 ]) in
  Effect.before (fun () -> ignore (State.get parity); incr memo_runs);
  State.set n 3;
  check "memo ~equal:( = ) skips an equal list" "1" (string_of_int !memo_runs);
  let seen = ref 0 in
  let p = State.make (1, "a") in
  Effect.on_change ~equal:( = ) p (fun ~prev:_ ~next:_ -> incr seen);
  State.set p (1, String.make 1 'a');
  State.set p (2, "a");
  check "on_change ~equal:( = )" "1" (string_of_int !seen)

let closure_state () =
  let runs = ref 0 in
  let f = State.make (fun x -> x + 1) in
  Effect.before (fun () -> ignore (State.get f : int -> int); incr runs);
  let g = fun x -> x * 2 in
  State.set f g;
  State.set f g;
  check "a closure in a State compares by identity" "2" (string_of_int !runs);
  let pair = State.make ((fun x -> x), 1) in
  let pair_runs = ref 0 in
  Effect.before (fun () -> ignore (State.get pair : (int -> int) * int); incr pair_runs);
  State.set pair ((fun x -> x + 1), 1);
  check "a tuple with a closure does not raise" "2" (string_of_int !pair_runs);
  check "closure kept" "6" (string_of_int ((State.peek f) 3))

let batch_delays () =
  let add, read = log () in
  let a = State.make 0 in
  let b = State.make 0 in
  let double = State.memo (fun () -> State.get a * 2) in
  Effect.before (fun () ->
      add (Printf.sprintf "%d/%d" (State.get a) (State.get b)));
  let result =
    batch (fun () ->
        State.set a 1;
        State.set b 1;
        add ("memo" ^ string_of_int (State.peek double));
        "done")
  in
  check "one run after the batch" "0/0 memo2 1/1" (read ());
  check "batch returns the result" "done" result;
  State.set a 2;
  check "no batch after it ends" "0/0 memo2 1/1 2/1" (read ())

let batch_nests () =
  let add, read = log () in
  let a = State.make 0 in
  Effect.before (fun () -> add (string_of_int (State.get a)));
  batch (fun () ->
      State.set a 1;
      batch (fun () -> State.set a 2);
      add "inner-done";
      State.set a 3);
  check "inner batch does not flush" "0 inner-done 3" (read ());
  let trigger = State.make 0 in
  let inside = State.make 0 in
  let seen = ref [] in
  Effect.before (fun () ->
      if State.get trigger = 1 then
        batch (fun () -> State.set inside 1; State.set inside 2));
  Effect.before (fun () -> seen := State.get inside :: !seen);
  State.set trigger 1;
  check "batch inside an effect" "2,0" (String.concat "," (List.map string_of_int !seen))

let write_back_in_batch () =
  let runs = ref 0 in
  let a = State.make 0 in
  Effect.before (fun () ->
      ignore (State.get a);
      incr runs);
  batch (fun () ->
      State.set a 1;
      State.set a 0);
  check "a write back to the old value causes no run" "1" (string_of_int !runs);
  batch (fun () ->
      State.set a 1;
      State.set a 2);
  check "a write to a new value causes one run" "2" (string_of_int !runs);
  let b = State.make ~equal:(fun x y -> x mod 10 = y mod 10) 0 in
  Effect.before (fun () ->
      ignore (State.get b);
      incr runs);
  batch (fun () ->
      State.set b 1;
      State.set b 10);
  check "the old value is compared with ~equal" "3" (string_of_int !runs);
  let c = State.make 0 in
  State.set c 5;
  Effect.before (fun () ->
      ignore (State.get c);
      incr runs);
  batch (fun () ->
      State.set c 1;
      State.set c 0);
  check "a write before the first reader counts as seen" "5" (string_of_int !runs)

let write_back_after_untracked_read () =
  let runs = ref 0 in
  let a = State.make 0 in
  Effect.before (fun () ->
      ignore (State.get a);
      incr runs);
  batch (fun () ->
      State.set a 1;
      ignore (State.get a);
      State.set a 0);
  check "a get between the writes causes no run" "1" (string_of_int !runs);
  batch (fun () ->
      State.set a 1;
      ignore (State.peek a);
      State.set a 0);
  check "a peek between the writes causes no run" "1" (string_of_int !runs)

let write_back_in_flush () =
  let seen = ref [] in
  let a = State.make 0 in
  let writer () =
    Effect.before (fun () -> if State.get a = 1 then State.set a 0)
  in
  let reader () =
    Effect.before (fun () -> seen := State.get a :: !seen)
  in
  writer ();
  reader ();
  State.set a 1;
  check "a reader that runs before the writer sees the last value" "0"
    (string_of_int (List.hd !seen));
  seen := [];
  let b = State.make 0 in
  Effect.before (fun () -> seen := State.get b :: !seen);
  Effect.before (fun () -> if State.get b = 1 then State.set b 0);
  State.set b 1;
  check "a reader that runs after the writer sees the last value" "0"
    (string_of_int (List.hd !seen))

let write_back_through_memo () =
  let runs = ref 0 in
  let a = State.make 0 in
  let m = State.memo (fun () -> State.get a) in
  Effect.before (fun () ->
      ignore (State.get m);
      incr runs);
  batch (fun () ->
      State.set a 1;
      State.set a 0);
  check "a write back to the old value causes no run" "1" (string_of_int !runs)

let batch_raises () =
  let add, read = log () in
  let a = State.make 0 in
  Effect.before (fun () -> add (string_of_int (State.get a)));
  let raised =
    match
      batch (fun () ->
          State.set a 1;
          failwith "stop")
    with
    | () -> "no"
    | exception Failure m -> m
  in
  check "the exception of the batch" "stop" raised;
  check "pending effects ran" "0 1" (read ());
  State.set a 2;
  check "no batch left open" "0 1 2" (read ());
  let nested =
    match
      batch (fun () ->
          (try batch (fun () -> State.set a 3; failwith "inner")
           with Failure _ -> ());
          add "after-inner";
          State.set a 4)
    with
    | () -> "ok"
    | exception Failure m -> m
  in
  check "inner exception caught" "ok" nested;
  check "inner raise keeps the outer batch" "0 1 2 after-inner 4" (read ())

let effect_without_reads_not_kept () =
  let add, read = log () in
  let count = State.make 0 in
  let (), dispose =
    with_owner (fun () ->
        Effect.before (fun () -> add "static");
        check "an effect that reads no State keeps no disposer" "0" (string_of_int (Private.owner_size ()));
        Effect.before (fun () -> if false then add (string_of_int (State.get count)));
        check "a read in a branch that does not run is no read" "0" (string_of_int (Private.owner_size ()));
        Effect.before (fun () -> add ("read " ^ string_of_int (State.get count)));
        check "an effect that reads a State is kept" "1" (string_of_int (Private.owner_size ()));
        Effect.before (fun () ->
            Effect.before ~cleanup:(fun () -> add "inner gone") (fun () -> add ("inner " ^ string_of_int (State.get count))));
        check "an effect that reads nothing keeps what it owns" "2" (string_of_int (Private.owner_size ())))
  in
  State.set count 1;
  dispose ();
  State.set count 2;
  check "the reading effects run again until disposed" "static read 0 inner 0 read 1 inner gone inner 1 inner gone"
    (read ())

let disposal_order () =
  let add, read = log () in
  let (), dispose =
    with_owner (fun () ->
        Effect.before ~cleanup:(fun () -> add "first") (fun () -> ());
        Effect.before ~cleanup:(fun () -> add "second") (fun () -> ());
        Effect.before ~cleanup:(fun () -> add "third") (fun () -> ()))
  in
  dispose ();
  check "last created is cleaned first" "third second first" (read ())

let effect_run_order () =
  let add, read = log () in
  let count = State.make 0 in
  let double = State.memo (fun () -> State.get count * 2) in
  Effect.before (fun () -> add ("m" ^ string_of_int (State.get double)));
  Effect.before (fun () -> add ("a" ^ string_of_int (State.get count)));
  Effect.before (fun () -> add ("b" ^ string_of_int (State.get count)));
  State.set count 1;
  State.set count 2;
  check "lower level first, then the last created first"
    "m0 a0 b0 b1 a1 m2 b2 a2 m4" (read ())

let disposal_order_after_removal () =
  let add, read = log () in
  let (), dispose =
    with_owner (fun () ->
        Effect.before ~cleanup:(fun () -> add "a") (fun () -> ());
        let (), dispose_b =
          Private.owned (fun () ->
              Effect.before ~cleanup:(fun () -> add "b1") (fun () -> ());
              Effect.before ~cleanup:(fun () -> add "b2") (fun () -> ()))
        in
        Effect.before ~cleanup:(fun () -> add "c") (fun () -> ());
        let (), dispose_d =
          Private.owned (fun () -> Effect.before ~cleanup:(fun () -> add "d") (fun () -> ()))
        in
        Effect.before ~cleanup:(fun () -> add "e") (fun () -> ());
        dispose_d ();
        Effect.before
          ~cleanup:(fun () ->
            add "f";
            dispose_b ())
          (fun () -> ()))
  in
  dispose ();
  check "removed child first, then last created first; a cleanup that disposes a sibling"
    "d f b2 b1 e c a" (read ());
  dispose ();
  check "second dispose does nothing" "d f b2 b1 e c a" (read ())

let owned_removed_from_parent () =
  let add, read = log () in
  let (), dispose_parent =
    with_owner (fun () ->
        check "empty at first" "0" (string_of_int (Private.owner_size ()));
        for i = 1 to 200 do
          let (), dispose =
            Private.owned (fun () ->
                Effect.before ~cleanup:(fun () -> add ("gone" ^ string_of_int i)) (fun () -> ()))
          in
          dispose ()
        done;
        check "disposed children leave no disposer" "0"
          (string_of_int (Private.owner_size ()));
        let (), dispose_a =
          Private.owned (fun () ->
              Effect.before ~cleanup:(fun () -> add "a") (fun () -> ()))
        in
        let (), _dispose_b =
          Private.owned (fun () ->
              Effect.before ~cleanup:(fun () -> add "b") (fun () -> ()))
        in
        check "two live children" "2" (string_of_int (Private.owner_size ()));
        dispose_a ();
        dispose_a ();
        check "one live child" "1" (string_of_int (Private.owner_size ())))
  in
  let before = List.length (String.split_on_char ' ' (read ())) in
  check "each disposed child cleaned once" "201" (string_of_int before);
  dispose_parent ();
  let log_text = read () in
  let words = String.split_on_char ' ' log_text in
  check "parent dispose cleans only the live child" "202" (string_of_int (List.length words));
  check "the live one" "b" (List.nth words 201);
  check "a only once" "1"
    (string_of_int (List.length (List.filter (( = ) "a") words)))

let opt v = element "option" [ attr "value" v ] [ text (String.uppercase_ascii v) ]

let html_select_value () =
  check "static value" "<select><option value=\"a\">A</option><option value=\"b\" selected=\"\">B</option></select>"
    (html (element "select" [ attr "value" "b" ] [ opt "a"; opt "b" ]));
  let current = State.make (Some "a") in
  let dynamic = element "select" [ hole_attr "value" (fun () -> State.get current) ] [ opt "a"; opt "b" ] in
  check "dynamic value" "<select><option value=\"a\" selected=\"\">A</option><option value=\"b\">B</option></select>"
    (chtml dynamic);
  State.set current None;
  check "no value, no selection" "<select><option value=\"a\">A</option><option value=\"b\">B</option></select>"
    (chtml dynamic);
  check "no value attribute on the select" "<select><option value=\"a\">A</option></select>"
    (html (element "select" [] [ opt "a" ]));
  check "optgroup, fragment, hole and each"
    "<select><optgroup label=\"g\"><option value=\"b\" selected=\"\">B</option></optgroup><!--[--><option value=\"b\" selected=\"\">B</option><!--]--><!--[--><option value=\"b\" selected=\"\">B</option><!--]--><option value=\"c\">C</option></select>"
    (chtml
       (element "select" [ attr "value" "b" ]
          [ element "optgroup" [ attr "label" "g" ] [ fragment [ opt "b" ] ];
            hole (fun () -> opt "b");
            each_array ~key:Fun.id (fun () -> [| "b" |]) opt;
            opt "c" ]));
  check "escaped values compare unescaped" "<select><option value=\"a&quot;&amp;\" selected=\"\">A\"&amp;</option></select>"
    (html
       (element "select" [ attr "value" "a\"&" ]
          [ element "option" [ attr "value" "a\"&" ] [ text "A\"&" ] ]));
  check "option without value is not selected (text is not compared)"
    "<select><option>b</option></select>"
    (html (element "select" [ attr "value" "b" ] [ element "option" [] [ text "b" ] ]));
  check "own selected is not repeated" "<select><option value=\"b\" selected=\"\">B</option></select>"
    (html
       (element "select" [ attr "value" "b" ]
          [ element "option" [ attr "value" "b"; attr "selected" "" ] [ text "B" ] ]));
  check "an option outside a select is untouched" "<option value=\"b\">B</option>"
    (html (opt "b"));
  check "the selection ends with the select"
    "<div><select><option value=\"a\" selected=\"\">A</option></select><option value=\"a\">A</option></div>"
    (html (element "div" [] [ element "select" [ attr "value" "a" ] [ opt "a" ]; opt "a" ]));
  check "next select is independent"
    "<div><select><option value=\"a\" selected=\"\">A</option></select><select><option value=\"a\">A</option></select></div>"
    (html
       (element "div" []
          [ element "select" [ attr "value" "a" ] [ opt "a" ];
            element "select" [] [ opt "a" ] ]))

let html_textarea_value () =
  check "static" "<textarea>a &amp; b &lt;c&gt;</textarea>"
    (html (element "textarea" [ attr "value" "a & b <c>" ] []));
  check "children ignored" "<textarea>v</textarea>"
    (html (element "textarea" [ attr "value" "v" ] [ text "ignored" ]));
  let v = State.make (Some "x") in
  let el = element "textarea" [ attr "rows" "3"; hole_attr "value" (fun () -> State.get v) ] [] in
  check "dynamic keeps other attributes" "<textarea rows=\"3\">x</textarea>" (chtml el);
  State.set v None;
  check "dynamic none" "<textarea rows=\"3\"></textarea>" (chtml el);
  check "without value the children stay" "<textarea>kept</textarea>"
    (html (element "textarea" [] [ text "kept" ]));
  check "leading newline survives" "<textarea>\n\nx</textarea>"
    (html (element "textarea" [ attr "value" "\nx" ] []));
  check "input keeps its value attribute" "<input value=\"v\">"
    (html (element "input" [ attr "value" "v" ] []))

let codec_result () =
  let c = Codec.result Codec.int Codec.string in
  check "ok" "{\"ok\":1}" (show_json (Codec.encode c (Ok 1)));
  check "error" "{\"error\":\"no\"}" (show_json (Codec.encode c (Error "no")));
  let show = function Ok (Ok n) -> "ok " ^ string_of_int n | Ok (Error m) -> "error " ^ m | Error m -> "decode:" ^ m in
  check "decode ok" "ok 2" (show (Codec.decode c (`Assoc [ ("ok", `Int 2) ])));
  check "decode error" "error x" (show (Codec.decode c (`Assoc [ ("error", `String "x") ])));
  check "ok payload type" "decode:expected int, got \"s\""
    (show (Codec.decode c (`Assoc [ ("ok", `String "s") ])));
  check "error payload type" "decode:expected string, got 1"
    (show (Codec.decode c (`Assoc [ ("error", `Int 1) ])));
  check "neither key" "decode:expected result, got {\"x\":1}"
    (show (Codec.decode c (`Assoc [ ("x", `Int 1) ])));
  check "both keys" "true"
    (string_of_bool
       (match Codec.decode c (`Assoc [ ("ok", `Int 1); ("error", `String "e") ]) with
       | Error _ -> true
       | Ok _ -> false));
  let nested = Codec.result (Codec.list Codec.int) (Codec.option Codec.string) in
  check "nested round trip" "ok 1,2"
    (match Codec.decode nested (Codec.encode nested (Ok [ 1; 2 ])) with
    | Ok (Ok l) -> "ok " ^ String.concat "," (List.map string_of_int l)
    | _ -> "bad")

let shape_html shape = Private.template_html (Private.template shape)

let html_template () =
  let p = Private.template Private.Template.(element "p" [ fixed "class" "c" ] [ text "a" ]) in
  check "printed as its tree" "<p class=\"c\">a</p>" (chtml (runtime_instance p [||]));
  check "no marker around nested" "<div><p class=\"c\">a</p></div>"
    (chtml (element "div" [] [ runtime_instance p [||] ]))

let template_parts_print () =
  let state = State.make "x" in
  let t =
    Private.template
      Private.Template.(
        (element "div"
           [ fixed "id" "d"; part_attr 0; part_attr 1; part_attr 2 ]
           [ text "a"; part 3; element "span" [] [ part 4 ]; text "b" ]))
  in
  let parts : client runtime_part array =
    [|
      runtime_attribute (hole_attr "title" (fun () -> Some (State.get state)));
      runtime_attribute_option None;
      runtime_attribute (on "click" (fun _ -> ()));
      runtime_child (Yuka.text "t");
      runtime_child (hole (fun () -> Yuka.text (State.get state)));
    |]
  in
  let by_hand : client element =
    element "div"
      [ attr "id" "d"; hole_attr "title" (fun () -> Some (State.get state)); on "click" (fun _ -> ()) ]
      [ text "a"; text "t"; element "span" [] [ hole (fun () -> text (State.get state)) ]; text "b" ]
  in
  check "same html as element" (chtml by_hand) (chtml (runtime_instance t parts));
  check "html" "<div id=\"d\" title=\"x\">a<!---->t<span>x</span>b</div>"
    (chtml (runtime_instance t parts))

let template_shape_html () =
  check "shape"
    "<div id=\"d\">a<!---->b<br><span>&amp;&lt;</span>c<!---->d<i></i>e</div>"
    (shape_html
       Private.Template.(
         element "div" [ fixed "id" "d"; part_attr 0 ]
           [ text "a"; text "b"; element "br" [] []; part 1;
             element "span" [] [ text "&<" ]; text "c"; part 2; text "d";
             element "i" [] []; part 3; text "e" ]))

let template_values () =
  let opt v = Private.Template.(element "option" [ fixed "value" v ] [ text v ]) in
  check "static select value"
    "<select><option value=\"a\">a</option><option value=\"b\" selected=\"\">b</option></select>"
    (shape_html Private.Template.(element "select" [ fixed "value" "b" ] [ opt "a"; opt "b" ]));
  check "part select value is left out" "<select><option value=\"a\">a</option></select>"
    (shape_html Private.Template.(element "select" [ part_attr 0 ] [ opt "a" ]));
  check "static textarea value" "<textarea>v &amp;</textarea>"
    (shape_html Private.Template.(element "textarea" [ fixed "value" "v &" ] []));
  check "part textarea value is left out" "<textarea></textarea>"
    (shape_html Private.Template.(element "textarea" [ part_attr 0 ] []))

let only_child_markers () =
  let s = State.make "x" in
  check "hole as the only child has no markers" "<p>x</p>"
    (chtml (element "p" [] [ hole (fun () -> text (State.get s)) ]));
  check "hole with a sibling keeps markers" "<p><!--[-->x<!--]-->!</p>"
    (chtml (element "p" [] [ hole (fun () -> text (State.get s)); text "!" ]));
  check "hole at the root keeps markers" "<!--[-->x<!--]-->"
    (chtml (hole (fun () -> text (State.get s))));
  check "hole inside a fragment keeps markers" "<p><!--[-->x<!--]--></p>"
    (chtml (element "p" [] [ fragment [ hole (fun () -> text (State.get s)) ] ]));
  check "list as the only child, element rows: no markers"
    "<ul><li>a</li><li>b</li></ul>"
    (chtml (element "ul" [] [ each_array ~key:Fun.id (fun () -> [| "a"; "b" |]) (fun v -> element "li" [] [ text v ]) ]));
  check "list with a sibling, text rows: all markers"
    "<ul><!--[--><!--[-->a<!--]--><!--[-->b<!--]--><!--]--><li></li></ul>"
    (chtml
       (element "ul" []
          [ each_array ~key:Fun.id (fun () -> [| "a"; "b" |]) text; element "li" [] [] ]));
  check "template rows: no row markers" "<ul><!--[--><li>a</li><!--]--><i></i></ul>"
    (chtml
       (element "ul" []
          [ each_array ~key:Fun.id (fun () -> [| "a" |])
              (fun v -> runtime_instance (Private.template Private.Template.(element "li" [] [ part 0 ])) [| runtime_child (Yuka.text v) |]);
            element "i" [] [] ]))

let await_component () =
  let a, resolve, fail = Async.make () in
  let el =
    element "p" []
      [ Await.make ~async:a ~loading:(text "L")
          ~failed:(fun m -> text ("E" ^ m))
          ~children:(fun n -> text (string_of_int n))
          () ]
  in
  check "pending" "<p><!--[-->L<!--]--></p>" (html el);
  resolve 3;
  check "settled" "<p><!--[-->3<!--]--></p>" (html el);
  let b, _, fail_b = Async.make () in
  let el_b = Await.make ~async:b ~loading:(text "L") ~failed:(fun m -> text ("E" ^ m)) ~children:(fun () -> text "x") () in
  fail_b "no";
  check "failed element" "<!--[-->Eserver error<!--]-->" (html el_b);
  let c = Await.make ~async:(Async.failed "z") ~loading:(text "L") ~children:(fun () -> text "x") () in
  check "default failed is empty" "<!--[--><!--]-->" (html c);
  ignore fail

let mount_raises_disposes () =
  let add, read = log () in
  let result =
    match
      with_owner (fun () ->
          Effect.before ~cleanup:(fun () -> add "cleaned") (fun () -> add "ran");
          failwith "boom")
    with
    | _ -> "no error"
    | exception Failure m -> m
  in
  check "the exception is raised again" "boom" result;
  check "effects of a failed mount are disposed" "ran cleaned" (read ());
  let count = State.make 0 in
  let runs = ref 0 in
  (match
     with_owner (fun () ->
         Effect.before (fun () -> ignore (State.get count); incr runs);
         failwith "again")
   with
  | _ -> ()
  | exception Failure _ -> ());
  State.set count 1;
  check "a disposed effect does not run again" "1" (string_of_int !runs)

let owned_raises_disposes () =
  let add, read = log () in
  let (), dispose_parent =
    with_owner (fun () ->
        (match
           Private.owned (fun () ->
               Effect.before ~cleanup:(fun () -> add "cleaned") (fun () -> ());
               failwith "boom")
         with
        | _ -> ()
        | exception Failure _ -> ());
        check "the failed child leaves no disposer" "0"
          (string_of_int (Private.owner_size ())))
  in
  check "the child was disposed" "cleaned" (read ());
  dispose_parent ();
  check "not disposed twice" "cleaned" (read ())

let json_depth_limit () =
  let deep n = String.make n '[' ^ String.make n ']' in
  check "depth 100000 is an error" "error" (is_error (deep 100000));
  check "deep objects are an error" "error"
    (is_error (String.concat "" (List.init 100000 (fun _ -> "{\"a\":")) ^ "1"));
  check "depth 512 is fine" "ok" (is_error (deep 512));
  check "depth 513 is an error" "error" (is_error (deep 513));
  let deep_object n = String.concat "" (List.init n (fun _ -> "{\"a\":")) ^ "1" ^ String.make n '}' in
  check "object depth 512 is fine" "ok" (is_error (deep_object 512));
  check "object depth 513 is an error" "error" (is_error (deep_object 513));
  let mixed n = String.concat "" (List.init n (fun _ -> "[{\"a\":")) ^ "1" ^ String.concat "" (List.init n (fun _ -> "}]")) in
  check "mixed depth 512 is fine" "ok" (is_error (mixed 256));
  check "mixed depth 514 is an error" "error" (is_error (mixed 257));
  check "the message says why" "error: nesting too deep"
    (let m = parse (deep 513) in
     if String.length m >= 23 then String.sub m 0 23 else m)

let html_float_special () =
  check "nan" "NaN" (html (float nan));
  check "infinity" "Infinity" (html (float infinity));
  check "negative infinity" "-Infinity" (html (float neg_infinity));
  check "ordinary" "-0.5" (html (float (-0.5)));
  check "whole" "3.0" (html (float 3.0))

let memo_lazy_without_readers () =
  let computes = ref 0 in
  let n = State.make 0 in
  let m =
    State.memo (fun () ->
        incr computes;
        State.get n + 1)
  in
  State.set n 1;
  State.set n 2;
  check "no recompute without a reader" "1" (string_of_int !computes);
  check "fresh on read" "3" (string_of_int (State.peek m));
  check "one recompute on read" "2" (string_of_int !computes)

let memo_diamond () =
  let add, read = log () in
  let n = State.make 1 in
  let a = State.memo (fun () -> State.get n * 2) in
  let b = State.memo (fun () -> State.get n * 3) in
  let sum = State.memo (fun () -> State.get a + State.get b) in
  let parity = State.memo (fun () -> State.get sum mod 2) in
  Effect.before (fun () ->
      add (Printf.sprintf "%d=%d+%d" (State.get sum) (State.get a) (State.get b)));
  Effect.before (fun () -> add ("p" ^ string_of_int (State.get parity)));
  State.set n 2;
  State.set n 4;
  check "one consistent run per write; an unchanged memo stops the update"
    "5=2+3 p1 10=4+6 p0 20=8+12" (read ())

let dynamic_dependencies () =
  let runs = ref 0 in
  let cond = State.make true in
  let a = State.make 0 in
  let b = State.make 0 in
  Effect.before (fun () ->
      incr runs;
      ignore (if State.get cond then State.get a else State.get b));
  State.set b 1;
  State.set cond false;
  State.set a 1;
  State.set b 2;
  check "only the States read in the last run" "3" (string_of_int !runs)

let dependency_order_changes () =
  let runs = ref 0 in
  let flip = State.make false in
  let a = State.make 0 in
  let b = State.make 0 in
  Effect.before (fun () ->
      incr runs;
      if State.get flip then (ignore (State.get b); ignore (State.get a))
      else (ignore (State.get a); ignore (State.get b)));
  State.set flip true;
  State.set b 1;
  State.set a 1;
  check "both States tracked after the read order changes" "4" (string_of_int !runs)

let memo_raises_reader_recovers () =
  let n = State.make 0 in
  let m =
    State.memo (fun () -> if State.get n = 1 then failwith "bad" else State.get n)
  in
  let seen = ref [] in
  Effect.before (fun () -> seen := State.get m :: !seen);
  (try State.set n 1 with Failure _ -> ());
  (try State.set n 2 with Failure _ -> ());
  check "the effect sees the memo again after it raised" "2,0"
    (String.concat "," (List.map string_of_int !seen))

let loop_limit_recovers () =
  let s = State.make 0 in
  let m = State.memo (fun () -> State.get s) in
  let loop = State.make false in
  let seen = ref 0 in
  Effect.before (fun () ->
      let v = State.get m in
      seen := v;
      if State.peek loop then State.set s (v + 1));
  State.set loop true;
  (try State.set s 1 with Failure _ -> ());
  State.set loop false;
  (try State.set s 1000 with Failure _ -> ());
  check "an effect dropped at the limit runs on a later write" "1000"
    (string_of_int !seen)

let raise_keeps_unread_dependencies () =
  let runs = ref 0 in
  let a = State.make 0 in
  let b = State.make 0 in
  Effect.before (fun () ->
      incr runs;
      if State.get a = 1 then failwith "stop";
      ignore (State.get b));
  (try State.set a 1 with Failure _ -> ());
  (try State.set b 5 with Failure _ -> ());
  check "a raising run keeps the States it did not read yet" "3"
    (string_of_int !runs)

let parent_runs_before_child () =
  let add, read = log () in
  let o = State.make (Some 1) in
  Effect.before (fun () ->
      match State.get o with
      | Some _ ->
          Effect.before (fun () -> add (string_of_int (Option.get (State.get o))))
      | None -> add "none");
  State.set o None;
  check "the parent re-runs and disposes the child first" "1 none" (read ())

let disposed_during_run () =
  let s = State.make 0 in
  let t = State.make 0 in
  let dispose = ref ignore in
  let (), d =
    with_owner (fun () ->
        Effect.before (fun () ->
            if State.get s = 1 then begin
              !dispose ();
              ignore (State.get t)
            end))
  in
  dispose := d;
  State.set s 1;
  check "an effect disposed during its run reads nothing more" "false false"
    (Printf.sprintf "%b %b" (Private.has_readers s) (Private.has_readers t))

let memo_first_compute_raises () =
  let n = State.make 0 in
  (try
     ignore
       (State.memo (fun () ->
            ignore (State.get n);
            failwith "bad"))
   with Failure _ -> ());
  check "a memo whose first compute raises leaves no reader" "false"
    (string_of_bool (Private.has_readers n))

let disposed_while_pending () =
  let add, read = log () in
  let s = State.make 0 in
  let (), dispose =
    with_owner (fun () -> Effect.before (fun () -> add ("b" ^ string_of_int (State.get s))))
  in
  Effect.before (fun () -> if State.get s = 1 then dispose ());
  State.set s 1;
  check "a pending effect disposed in the same flush does not run" "b0" (read ())

let memo_raises () =
  let n = State.make 0 in
  let m =
    State.memo (fun () -> if State.get n = 1 then failwith "bad" else State.get n)
  in
  let read () = try string_of_int (State.peek m) with Failure e -> e in
  State.set n 1;
  check "the read raises" "bad" (read ());
  check "the next read computes again" "bad" (read ());
  State.set n 2;
  check "a later change recovers" "2" (read ())

let batch_in_first_run () =
  let add, read = log () in
  let s = State.make 0 in
  Effect.before (fun () -> add ("e" ^ string_of_int (State.get s)));
  Effect.before (fun () ->
      batch (fun () -> State.set s 1);
      add "end");
  check "a batch in an effect runs pending effects when the effect ends"
    "e0 end e1" (read ())

let first_run_raises_stops () =
  let runs = ref 0 in
  let s = State.make 0 in
  (try
     Effect.before (fun () ->
         incr runs;
         ignore (State.get s);
         failwith "first")
   with Failure _ -> ());
  State.set s 1;
  check "an effect whose first run raises outside a boundary is stopped" "1 false"
    (Printf.sprintf "%d %b" !runs (Private.has_readers s))

let caught_memo_error_keeps_reader () =
  let n = State.make 0 in
  let m =
    State.memo (fun () -> if State.get n = 1 then failwith "bad" else State.get n)
  in
  let t = State.make 0 in
  let runs = ref 0 in
  Effect.before (fun () ->
      incr runs;
      (try ignore (State.get m) with Failure _ -> ());
      ignore (State.get t));
  batch (fun () ->
      State.set t 1;
      State.set n 1);
  State.set t 2;
  check "a read after a caught memo error still tracks the effect" "3"
    (string_of_int !runs)

let after_sees_before_writes () =
  let count = State.make 0 in
  let dom = ref 0 in
  let seen = ref [] in
  Effect.after (fun () -> seen := Printf.sprintf "%d/%d" (State.get count) !dom :: !seen);
  let double = State.memo (fun () -> State.get count * 2) in
  Effect.before (fun () -> dom := State.get double);
  State.set count 5;
  check "an after effect sees the writes of the before effects of the same change"
    "0/0 5/10" (String.concat " " (List.rev !seen))

let after_waits_for_settled_before () =
  let add, read = log () in
  let s = State.make 0 and t = State.make 0 in
  Effect.after (fun () -> add (Printf.sprintf "a%d/%d" (State.get s) (State.peek t)));
  Effect.before (fun () -> State.set t (State.get s * 10));
  Effect.before (fun () -> add ("t" ^ string_of_int (State.get t)));
  State.set s 1;
  check "after effects wait until no before effect is pending" "a0/0 t0 t10 a1/10" (read ())

let after_outside_a_mount () =
  let add, read = log () in
  let s = State.make 0 in
  Effect.after (fun () -> add ("top" ^ string_of_int (State.get s)));
  check "at the top level the first run is at once" "top0" (read ());
  let (), dispose =
    with_owner (fun () ->
        Effect.after (fun () -> add ("owner" ^ string_of_int (State.get s)));
        add "body")
  in
  check "in an owner the first run is at once" "top0 owner0 body" (read ());
  batch (fun () ->
      Effect.after (fun () -> add ("batch" ^ string_of_int (State.get s)));
      add "end");
  check "in a batch the first run is at the end of the batch" "top0 owner0 body end batch0"
    (read ());
  State.set s 1;
  check "all of them run again, the newest first" "top0 owner0 body end batch0 batch1 owner1 top1"
    (read ());
  dispose ()

let after_disposed_before_first_run () =
  let runs = ref 0 and cleaned = ref 0 in
  let s = State.make 0 in
  batch (fun () ->
      let (), dispose =
        with_owner (fun () ->
            Effect.after ~cleanup:(fun () -> incr cleaned) (fun () -> ignore (State.get s); incr runs))
      in
      dispose ());
  State.set s 1;
  check "an after effect disposed before its first run never runs" "0 0"
    (Printf.sprintf "%d %d" !runs !cleaned)

let after_cleanup () =
  let add, read = log () in
  let count = State.make 0 in
  let (), dispose =
    batch (fun () ->
        with_owner (fun () ->
            Effect.after
              ~cleanup:(fun id -> add ("clear" ^ string_of_int id))
              (fun () ->
                let id = State.get count * 10 in
                add ("start" ^ string_of_int id);
                id)))
  in
  State.set count 1;
  dispose ();
  State.set count 2;
  check "cleanup gets the previous result, and runs at dispose" "start0 clear0 start10 clear10"
    (read ())

let after_nested () =
  let add, read = log () in
  let a = State.make 0 and b = State.make 0 in
  Effect.after (fun () ->
      add ("o" ^ string_of_int (State.get a));
      Effect.after ~cleanup:(fun () -> add "c") (fun () -> add ("i" ^ string_of_int (State.get b))));
  State.set a 1;
  State.set b 1;
  check "an inner effect runs after its outer one and is disposed before it runs again"
    "o0 i0 c o1 i0 c i1" (read ())

let after_in_before_and_before_in_after () =
  let add, read = log () in
  let s = State.make 0 in
  Effect.before (fun () ->
      let v = State.get s in
      Effect.after (fun () -> add ("a" ^ string_of_int v));
      add ("b" ^ string_of_int v));
  Effect.after (fun () ->
      let v = State.get s in
      Effect.before (fun () -> add ("inner" ^ string_of_int v));
      add ("outer" ^ string_of_int v));
  State.set s 1;
  check "each kind keeps its timing inside the other"
    "b0 a0 inner0 outer0 b1 inner1 outer1 a1" (read ())

let after_error_isolation () =
  let add, read = log () in
  let count = State.make 0 in
  Effect.after (fun () -> if State.get count = 1 then failwith "boom");
  Effect.after (fun () -> add (string_of_int (State.get count)));
  let raised = try State.set count 1; "no" with Failure m -> m in
  State.set count 2;
  check "other after effects still run" "0 1 2" (read ());
  check "first error raised after the flush" "boom" raised;
  let failed = try batch (fun () -> Effect.after (fun () -> failwith "first")); "no" with Failure m -> m in
  check "an error in a deferred first run is raised at the end of the batch" "first" failed

let after_writing_own_state_stops () =
  let s = State.make 0 in
  let result =
    match
      Effect.after (fun () ->
          let v = State.get s in
          if v < 1000 then State.set s (v + 1))
    with
    | () -> "no error, value " ^ string_of_int (State.peek s)
    | exception Failure m when contains m "keeps changing a State it reads" -> "limit"
  in
  check "an after effect that does not settle stops with an error" "limit" result;
  let rounds = State.make 0 in
  let settles =
    match
      Effect.after (fun () ->
          let v = State.get rounds in
          if v < 99 then State.set rounds (v + 1))
    with
    | () -> string_of_int (State.peek rounds)
    | exception Failure _ -> "limit"
  in
  check "99 rounds of after effects are below the limit" "99" settles

let on_change_after () =
  let add, read = log () in
  let count = State.make 0 in
  let dom = ref 0 in
  Effect.on_change count (fun ~prev ~next -> add (Printf.sprintf "%d->%d/%d" prev next !dom));
  let double = State.memo (fun () -> State.get count * 2) in
  Effect.before (fun () -> dom := State.get double);
  check "not called for the first value" "" (read ());
  State.set count 5;
  check "called after the before effects of the change" "0->5/10" (read ())

let boom () : _ element = failwith "secret detail"
let late () : _ element = Private.element (Private.hole (fun () -> failwith "secret detail"))

let fallback ~error ~reset:_ = element "p" [] [ text ("caught " ^ error) ]

let logged f =
  let saved = fun _ m -> prerr_endline m and messages = ref [] in
  Yuka.Server.set_default_log (fun _ m -> messages := m :: !messages);
  let result = Fun.protect ~finally:(fun () -> Yuka.Server.set_default_log saved) f in
  (result, List.rev !messages)

let in_island tree =
  Private.print
    (Private.session ~streaming:false ~islands_only:true)
    (fun () -> Private.node (runtime_island ~name:"Widget" ~props:(`Int 0) (fun () -> tree ())))

let page_html tree =
  Private.print (Private.session ~streaming:false ~islands_only:true) (fun () -> Private.node (tree ()))

let contains text part =
  let n = String.length part in
  let rec at i = i + n <= String.length text && (String.sub text i n = part || at (i + 1)) in
  at 0

let catch_server_fallback () =
  let html, messages =
    logged (fun () ->
        in_island (fun () ->
            element "div" []
              [ text "a";
                Catch.make ~fallback
                  ~children:(fun () -> element "span" [] [ text "partial"; late () ])
                  ();
                text "b" ]))
  in
  check "fallback with the marker"
    {|<yuka-island data-name="Widget" data-id="i1" style="display:contents"><div>a<!--[!--><p>caught server error</p><!--]-->b</div></yuka-island><script type="application/json" data-yuka-props="i1">0</script>|}
    html;
  check "no detail in the HTML" "false" (string_of_bool (contains html "secret"));
  check "one log" "1" (string_of_int (List.length messages));
  check "log has the detail" "true"
    (string_of_bool (contains (String.concat "" messages) "secret detail"))

let catch_server_children () =
  let html, messages =
    logged (fun () ->
        in_island (fun () ->
            Catch.make ~fallback ~children:(fun () -> element "span" [] [ text "ok" ]) ()))
  in
  check "children in a plain hole"
    {|<yuka-island data-name="Widget" data-id="i1" style="display:contents"><!--[--><span>ok</span><!--]--></yuka-island><script type="application/json" data-yuka-props="i1">0</script>|}
    html;
  check "no log" "0" (string_of_int (List.length messages))

let catch_server_outside_island () =
  let html, _ =
    logged (fun () ->
        page_html (fun () ->
            element "main" []
              [ Catch.make ~fallback ~children:(fun () -> element "span" [] [ text "x"; boom () ]) () ]))
  in
  check "no marker outside an island" "<main><p>caught server error</p></main>" html

let catch_server_nested () =
  let html, messages =
    logged (fun () ->
        page_html (fun () ->
            Catch.make ~fallback
              ~children:(fun () ->
                element "div" []
                  [ text "outer";
                    Catch.make
                      ~fallback:(fun ~error:_ ~reset:_ -> failwith "fallback failed")
                      ~children:boom () ])
              ()))
  in
  check "an error in the fallback goes to the boundary above"
    "<p>caught server error</p>" html;
  check "both logged" "2" (string_of_int (List.length messages))

let catch_server_keeps_islands () =
  let html, _ =
    logged (fun () ->
        page_html (fun () ->
            element "main" []
              [ Catch.make ~fallback
                  ~children:(fun () ->
                    element "div" []
                      [ runtime_island ~name:"Lost" ~props:(`Int 1) (fun () -> text "l"); late () ])
                  ();
                runtime_island ~name:"Kept" ~props:(`Int 2) (fun () -> text "k") ]))
  in
  check "the island of the failed children is gone" "false" (string_of_bool (contains html "Lost"));
  check "the island after it is printed" "true" (string_of_bool (contains html {|data-name="Kept"|}))

let catch_server_drops_pending () =
  let s = Private.session ~streaming:true ~islands_only:true in
  let pending, _, _ = Async.make () in
  let html, _ =
    logged (fun () ->
        Private.print s (fun () ->
            Private.node
              (Catch.make ~fallback
                 ~children:(fun () ->
                   element "div" []
                     [ Await.make ~async:pending ~loading:(text "wait") ~children:text ();
                       late () ])
                 ())))
  in
  check "fallback" "<p>caught server error</p>" html;
  check "no fill for the dropped Await" "0" (string_of_int (List.length (Private.take_pending s)))

let catch_server_select () =
  let html, _ =
    logged (fun () ->
        page_html (fun () ->
            element "main" []
              [ Catch.make ~fallback
                  ~children:(fun () ->
                    element "select" [ attr "value" "x" ] [ element "option" [ attr "value" "x" ] []; late () ])
                  ();
                element "datalist" [] [ element "option" [ attr "value" "x" ] [] ] ]))
  in
  check "the select value of the dropped children does not leak"
    {|<main><p>caught server error</p><datalist><option value="x"></option></datalist></main>|} html

let show_view status =
  Show.make
    ~status:(fun () -> status)
    ~loading:(text "loading")
    ~failed:(fun e -> text ("failed " ^ Status.error_to_string e))
    ~children:(fun d -> element "b" [] [ text d ])
    ()

let show_server () =
  let print st = Private.to_html (Private.node (show_view st)) in
  check "idle" "<!--[-->loading<!--]-->" (print Status.Idle);
  check "loading" "<!--[-->loading<!--]-->" (print (Status.Loading None));
  check "loading with data" "<!--[--><b>d</b><!--]-->" (print (Status.Loading (Some "d")));
  check "ready" "<!--[--><b>d</b><!--]-->" (print (Status.Ready { data = "d"; stale = false }));
  check "failed" "<!--[-->failed server error<!--]-->"
    (print (Status.Failed { error = Status.Server; last = Some "d" }))

let memo_chain_from s length =
  let rec chain n m =
    if n = 0 then m else chain (n - 1) (State.memo (fun () -> State.get m + 1))
  in
  chain length (State.memo (fun () -> State.get s))

let memo_chain length () =
  let s = State.make 0 in
  let last, dispose = with_owner (fun () -> memo_chain_from s length) in
  State.set s 1;
  check "the end of the chain" (string_of_int (length + 1))
    (string_of_int (State.peek last));
  dispose ()

let memo_chain_effect length () =
  let s = State.make 0 in
  let seen = ref (-1) in
  let (), dispose =
    with_owner (fun () ->
        let last = memo_chain_from s length in
        Effect.before (fun () -> seen := State.get last))
  in
  State.set s 1;
  check "the effect at the end of the chain" (string_of_int (length + 1))
    (string_of_int !seen);
  dispose ();
  State.set s 2;
  check "no run after dispose" (string_of_int (length + 1)) (string_of_int !seen)

let memo_chain_loop length () =
  let s = State.make 0 in
  let result =
    match
      with_owner (fun () ->
          let last = memo_chain_from s length in
          Effect.before (fun () -> State.set s (State.get last)))
    with
    | (), dispose ->
        dispose ();
        "no error"
    | exception Failure m when contains m "keeps changing a State it reads" ->
        "limit"
    | exception e -> Printexc.to_string e
  in
  check "the round limit with a chain of memos" "limit" result

let memo_chain_shared_source () =
  let s = State.make 0 in
  let runs = ref 0 in
  let memo f = State.memo (fun () -> incr runs; f ()) in
  let rec chain n m =
    if n = 0 then m else chain (n - 1) (memo (fun () -> State.get s + State.get m))
  in
  let last, dispose = with_owner (fun () -> chain 10_000 (memo (fun () -> State.get s))) in
  runs := 0;
  State.set s 1;
  check "the end of the chain" "10001" (string_of_int (State.peek last));
  check "each memo runs once" "10001" (string_of_int !runs);
  dispose ()

let memo_chain_first_raises () =
  let s = State.make 0 in
  let firsts = ref 0 in
  let rec chain n m =
    if n = 0 then m else chain (n - 1) (State.memo (fun () -> State.get s + State.get m))
  in
  let last, dispose =
    with_owner (fun () ->
        chain 10_000
          (State.memo (fun () ->
               incr firsts;
               if State.get s = 1 then failwith "boom" else State.get s)))
  in
  firsts := 0;
  State.set s 1;
  let raised = match State.peek last with _ -> "no error" | exception Failure m -> m in
  check "the error at the end of the chain" "boom" raised;
  State.set s 2;
  check "the chain recovers" "20002" (string_of_int (State.peek last));
  check "the first memo runs once for each write" "2" (string_of_int !firsts);
  dispose ()

let memo_chain_middle_raises () =
  let s = State.make 0 in
  let runs = ref 0 and middle = ref 0 in
  let link k m () =
    incr runs;
    let v = State.get s in
    if k = 5_000 then begin
      incr middle;
      if v = 1 then failwith "middle"
    end;
    v + State.get m
  in
  let rec chain k m = if k > 10_000 then m else chain (k + 1) (State.memo (link k m)) in
  let last, dispose = with_owner (fun () -> chain 1 (State.memo (fun () -> incr runs; State.get s))) in
  runs := 0;
  middle := 0;
  State.set s 1;
  let raised = match State.peek last with _ -> "no error" | exception Failure m -> m in
  check "the error of the middle memo" "middle" raised;
  check "each memo runs once" "10001 1" (string_of_int !runs ^ " " ^ string_of_int !middle);
  runs := 0;
  middle := 0;
  State.set s 2;
  check "the chain recovers" "20002" (string_of_int (State.peek last));
  check "each memo runs once after the error" "10001 1"
    (string_of_int !runs ^ " " ^ string_of_int !middle);
  dispose ()

let memo_chain_dynamic () =
  let s = State.make 0 and c = State.make true in
  let bs = ref 0 in
  let last, dispose =
    with_owner (fun () ->
        let a = State.memo (fun () -> State.get s * 10) in
        let b = State.memo (fun () -> incr bs; State.get s * 100) in
        let rec chain n m =
          if n = 0 then m
          else
            chain (n - 1)
              (State.memo (fun () ->
                   (if State.get c then State.get a else State.get b) + State.get m))
        in
        chain 10_000 (State.memo (fun () -> State.get s)))
  in
  bs := 0;
  batch (fun () ->
      State.set s 1;
      State.set c false);
  check "the chain reads the other memo" "1000001" (string_of_int (State.peek last));
  check "the other memo runs once" "1" (string_of_int !bs);
  State.set c true;
  check "the chain reads the first memo again" "100001" (string_of_int (State.peek last));
  dispose ()

let memo_chain_retry () =
  let s = State.make 0 and w = State.make 3 in
  let last, dispose =
    with_owner (fun () ->
        let rec chain k m =
          if k > 10_000 then m
          else
            chain (k + 1)
              (State.memo (fun () ->
                   let v = State.get s + State.get m in
                   if k = 5_000 then begin
                     let x = State.get w in
                     if x < 3 then State.set w (x + 1);
                     v + x
                   end
                   else v))
        in
        chain 1 (State.memo (fun () -> State.get s)))
  in
  batch (fun () ->
      State.set s 1;
      State.set w 0);
  let v = State.peek last in
  check "a memo in the chain writes its State until it settles" "10004 3"
    (string_of_int v ^ " " ^ string_of_int (State.peek w));
  dispose ()

let memo_chain_after_limit () =
  let s = State.make 0 in
  let last, dispose = with_owner (fun () -> memo_chain_from s 10_000) in
  let result =
    match with_owner (fun () -> Effect.before (fun () -> State.set s (State.get last))) with
    | (), stop ->
        stop ();
        "no error"
    | exception Failure m when contains m "keeps changing a State it reads" -> "limit"
    | exception e -> Printexc.to_string e
  in
  check "the round limit" "limit" result;
  State.set s 5;
  check "the chain after the round limit" "10005" (string_of_int (State.peek last));
  dispose ()

let nested d k inner =
  let rec go j m =
    if j > k then m else go (j + 1) (State.memo (fun () -> State.get d + State.get m))
  in
  go 2 (State.memo (fun () -> State.get d + inner ()))

let shown m = match State.get m with v -> string_of_int v | exception Failure e -> e

let deep_fake_keeps_sources k () =
  let s = State.make 0 and x = State.make 10 and d = State.make 0 in
  let top, dispose =
    with_owner (fun () ->
        let m =
          State.memo (fun () ->
              let v = State.get s in
              if v = 1 then failwith "m";
              v + State.get x)
        in
        let p = State.memo (fun () -> try State.get m with Failure _ -> -1) in
        nested d k (fun () -> State.get p))
  in
  State.set d 1;
  batch (fun () ->
      State.set s 1);
  check "the top of the chain" (string_of_int (k - 1)) (string_of_int (State.peek top));
  dispose ();
  check "no link left after dispose" "false false"
    (string_of_bool (Private.has_readers s) ^ " " ^ string_of_bool (Private.has_readers x))

let deep_write_marks_failed_readers k () =
  let s = State.make 0 and flag = State.make false and d = State.make 0 in
  let add, read = log () in
  let top, dispose =
    with_owner (fun () ->
        let a =
          State.memo (fun () ->
              let v = State.get s in
              if v = 1 then failwith "a" else v)
        in
        Effect.before (fun () -> add (shown a));
        let p =
          State.memo (fun () ->
              if State.get flag then begin
                State.set s 2;
                0
              end
              else try State.get a with Failure _ -> -1)
        in
        nested d k (fun () -> State.get p))
  in
  State.set s 1;
  ignore (State.peek top);
  State.set d 1;
  batch (fun () ->
      State.set flag true);
  ignore (State.peek top);
  check "the effect reads the memo after the write in the chain" "0 a 2" (read ());
  dispose ()

let deep_read_of_pending_memo k () =
  let s = State.make 7 and sw = State.make false and t = State.make 7 and d = State.make 0 in
  let seen = ref [] in
  let b_ref = ref None in
  let top, dispose =
    with_owner (fun () ->
        let rec a =
          lazy
            (State.memo (fun () ->
                 if State.get sw then State.get s
                 else match !b_ref with Some b -> State.get b | None -> 0))
        and c = lazy (State.memo (fun () -> State.get (Lazy.force a))) in
        let b =
          State.memo (fun () ->
              if State.get sw then begin
                let v = State.get (Lazy.force c) in
                seen := v :: !seen;
                v
              end
              else State.get t)
        in
        b_ref := Some b;
        let a = Lazy.force a in
        ignore (State.peek (Lazy.force c));
        (nested d k (fun () -> State.get a), b))
  in
  let top, b = top in
  State.set d 1;
  batch (fun () ->
      State.set sw true;
      State.set s 5);
  ignore (State.peek top);
  ignore (State.peek b);
  check "the old source sees only the new value of the memo" "5"
    (String.concat " " (List.rev_map string_of_int !seen));
  dispose ()

let deep_two_failed_sources k () =
  let s = State.make 0 and flag = State.make false and d = State.make 0 in
  let add, read = log () in
  let top, dispose =
    with_owner (fun () ->
        let a1 =
          State.memo (fun () ->
              let v = State.get s in
              if v = 1 then failwith "a1" else v)
        and a2 =
          State.memo (fun () ->
              let v = State.get s in
              if v = 1 then failwith "a2" else v)
        in
        Effect.before (fun () -> add (shown a1));
        let p =
          State.memo (fun () ->
              if State.get flag then 0
              else
                (try State.get a1 with Failure _ -> -1)
                + try State.get a2 with Failure _ -> -1)
        in
        nested d k (fun () -> State.get p))
  in
  State.set s 1;
  ignore (State.peek top);
  State.set d 1;
  batch (fun () ->
      State.set flag true);
  ignore (State.peek top);
  State.set s 2;
  check "the effect runs after a write once the chain settled" "0 a1 2" (read ());
  dispose ()

let deep_failed_memo_at_the_limit k () =
  let s = State.make 0 and x = State.make 0 and l = State.make 0 in
  let on = State.make false and d = State.make 0 in
  let top, dispose =
    with_owner (fun () ->
        let m =
          State.memo (fun () ->
              if State.peek s = 1 then failwith "m";
              State.get x)
        in
        let p = State.memo (fun () -> try State.get m with Failure _ -> -1) in
        Effect.before (fun () ->
            (try ignore (State.get m) with Failure _ -> ());
            if State.get on then begin
              let v = State.get l in
              State.set x (v + 1);
              State.set l (v + 1)
            end);
        nested d k (fun () -> State.get p))
  in
  State.set d 1;
  batch (fun () ->
      State.set s 1;
      State.set x 1);
  ignore (State.peek top);
  let result =
    match State.set on true with
    | () -> "no error"
    | exception Failure m when contains m "keeps changing a State it reads" -> "limit"
    | exception e -> Printexc.to_string e
  in
  dispose ();
  let runs = ref 0 and z = State.make 0 in
  let (), stop = with_owner (fun () -> Effect.before (fun () -> ignore (State.get z); incr runs)) in
  State.set z 1;
  stop ();
  check "the round limit, then an effect runs" "limit 2" (result ^ " " ^ string_of_int !runs)

let nested_batches_old_source k () =
  let s = State.make 0 and sw = State.make true in
  let bs = ref 0 in
  let m, dispose =
    with_owner (fun () ->
        let a = State.memo (fun () -> State.get s) in
        let b =
          State.memo (fun () ->
              incr bs;
              State.get s * 10)
        in
        State.memo (fun () -> if State.get sw then State.get a + State.get b else State.get a))
  in
  bs := 0;
  let rec nest j =
    if j = 0 then begin
      State.set sw false;
      State.set s 1;
      State.peek m
    end
    else batch (fun () -> nest (j - 1))
  in
  let v = nest k in
  check "the memo, and runs of the source it no longer reads" "1 0"
    (string_of_int v ^ " " ^ string_of_int !bs);
  dispose ()

type pick = { id : int; label : string }

let pick_codec =
  Codec.make
    ~encode:(fun p -> `Assoc [ ("id", `Int p.id); ("label", `String p.label) ])
    ~decode:(function
      | `Assoc fields -> (
          match (List.assoc_opt "id" fields, List.assoc_opt "label" fields) with
          | Some (`Int id), Some (`String label) -> Ok { id; label }
          | _ -> Error "pick: expected id and label")
      | _ -> Error "pick: expected an object")

let on_pick seen =
  on "pick" (fun e ->
      seen :=
        match Event.detail pick_codec e with
        | Ok p -> string_of_int p.id ^ " " ^ p.label
        | Error message -> "error: " ^ message)

let view_transition_runs_body () =
  let a = State.make 0 in
  let runs = ref 0 in
  let _, stop =
    with_owner (fun () ->
        Effect.before (fun () ->
            ignore (State.get a);
            incr runs))
  in
  view_transition (fun () ->
      State.set a 1;
      State.set a 2);
  check "the body runs at once, in one batch" "2 2" (string_of_int (State.peek a) ^ " " ^ string_of_int !runs);
  stop ()

let view_transition_names () =
  check "a name" "view-transition-name:row-1_a" (view_transition_name "row-1_a");
  check "a name that starts with _" "view-transition-name:_x" (view_transition_name "_x");
  List.iter
    (fun bad ->
      check ("refused: " ^ bad) "refused"
        (match view_transition_name bad with _ -> "accepted" | exception Invalid_argument _ -> "refused"))
    [ ""; "1a"; "-a"; "a b"; "a;color:red"; "a:b" ]

let all =
  [
    ("catch: server fallback", catch_server_fallback);
    ("html: custom element", html_custom_element);
    ("view_transition: runs the body in a batch", view_transition_runs_body);
    ("view_transition_name: checks the name", view_transition_names);
    ("catch: server children", catch_server_children);
    ("catch: server outside an island", catch_server_outside_island);
    ("catch: server nested", catch_server_nested);
    ("catch: server drops the islands of failed children", catch_server_keeps_islands);
    ("catch: server drops the fills of failed children", catch_server_drops_pending);
    ("show: server states", show_server);
    ("Browser.title: nothing during a server render", title_server_skipped);
    ("catch: server select value", catch_server_select);
    ("memo is lazy without readers", memo_lazy_without_readers);
    ("memo diamond", memo_diamond);
    ("dynamic dependencies", dynamic_dependencies);
    ("dependency order changes", dependency_order_changes);
    ("memo that raises, then its reader", memo_raises_reader_recovers);
    ("loop limit, then a later write", loop_limit_recovers);
    ("a raising run keeps unread dependencies", raise_keeps_unread_dependencies);
    ("parent effect before its child", parent_runs_before_child);
    ("an effect disposed during its run", disposed_during_run);
    ("a memo whose first compute raises", memo_first_compute_raises);
    ("disposed while pending", disposed_while_pending);
    ("memo that raises", memo_raises);
    ("batch in the first run of an effect", batch_in_first_run);
    ("a first run that raises stops the effect", first_run_raises_stops);
    ("a caught memo error keeps the reader", caught_memo_error_keeps_reader);
    ("after: sees the writes of before effects", after_sees_before_writes);
    ("after: waits until before effects settle", after_waits_for_settled_before);
    ("after: outside a mount", after_outside_a_mount);
    ("after: disposed before its first run", after_disposed_before_first_run);
    ("after: cleanup", after_cleanup);
    ("after: nested", after_nested);
    ("after: inside before, and before inside after", after_in_before_and_before_in_after);
    ("after: error isolation", after_error_isolation);
    ("after: writing its own State stops at a limit", after_writing_own_state_stops);
    ("on_change: after timing", on_change_after);
    ("first run", first_run);
    ("re-run on change", rerun_on_change);
    ("no re-run on an equal write", no_rerun_on_equal_write);
    ("cleanup receives the previous result", cleanup_receives_previous_result);
    ("nested effect disposed on owner re-run", nested_disposed_on_rerun);
    ("mount dispose runs inner cleanups", mount_dispose);
    ("cleanup: its reads are not tracked", cleanup_reads_untracked);
    ("cleanup: reads the current value", cleanup_reads_current_value);
    ("error isolation", error_isolation);
    ("on_change prev and next", on_change_prev_next);
    ("memo recomputes only on input change", memo_recomputes_on_input_change);
    ("peek does not track", peek_does_not_track);
    ("outer effect keeps its dependency", outer_keeps_dependency_after_inner);
    ("effect sees a consistent memo", effect_sees_consistent_memo);
    ("memo uses the default equality", memo_equal_by_default);
    ("effect writing its own State settles", effect_writing_own_state_settles);
    ("effect writing its own State stops at a limit", effect_writing_own_state_stops);
    ("html escaping", html_escaping);
    ("Url: encodeURIComponent and decodeURIComponent", uri_component);
    ("Server.Cookie", cookies);
    ("html adjacent texts", html_adjacent_texts);
    ("html empty text", html_empty_text);
    ("html hole markers", html_hole);
    ("html each markers", html_each);
    ("html dynamic attribute", html_dynamic_attribute);
    ("html handler not written", html_handler);
    ("html void tag", html_void);
    ("html nested", html_nested);
    ("html skips effects", html_effect_skipped);
    ("json round trip", json_round_trip);
    ("json printing", json_printing);
    ("json script safety", json_script_safety);
    ("json parser", json_parser);
    ("json invalid input", json_invalid);
    ("json objects and minus zero", json_objects_and_zero);
    ("codec round trip", codec_round_trip);
    ("codec errors", codec_errors);
    ("async settles once", async_settle_once);
    ("async on_settled", async_on_settled);
    ("async map and bind", async_map_bind);
    ("async map and bind catch an exception", async_map_bind_raise);
    ("async watch", async_watch);
    ("action call", action_call);
    ("html island", html_island);
    ("island entry", island_entry);
    ("untracked", untracked_no_dependency);
    ("html await", html_await);
    ("html streaming session", html_streaming_session);
    ("codec async", codec_async_inline);
    ("html int float list", html_int_float_list);
    ("platform delegation", platform_delegation);
    ("async on_result", async_on_result);
    ("html slot", html_slot);
    ("html island loading", html_island_loading);
    ("default equality", default_equality);
    ("structural equality on request", structural_equal_option);
    ("closure in a State", closure_state);
    ("batch delays effects", batch_delays);
    ("batch nests", batch_nests);
    ("write back in a batch", write_back_in_batch);
    ("write back through a memo", write_back_through_memo);
    ("write back after an untracked read", write_back_after_untracked_read);
    ("write back in a flush", write_back_in_flush);
    ("batch with an exception", batch_raises);
    ("owned removed from its parent", owned_removed_from_parent);
    ("effect without reads not kept", effect_without_reads_not_kept);
    ("disposal order", disposal_order);
    ("disposal order after removal", disposal_order_after_removal);
    ("effect run order", effect_run_order);
    ("html select value", html_select_value);
    ("html textarea value", html_textarea_value);
    ("codec result", codec_result);
    ("html template", html_template);
    ("template parts print", template_parts_print);
    ("template shape html", template_shape_html);
    ("template values", template_values);
    ("only child markers", only_child_markers);
    ("Await component", await_component);
    ("mount disposes when the function raises", mount_raises_disposes);
    ("json depth limit", json_depth_limit);
    ("html float special values", html_float_special);
    ("owned disposes when the function raises", owned_raises_disposes);
    ("chain of 2,000 memos", memo_chain 2_000);
    ("chain of 5,000 memos", memo_chain 5_000);
    ("chain of 10,000 memos", memo_chain 10_000);
    ("effect at the end of a chain of 10,000 memos", memo_chain_effect 10_000);
    ("round limit with a chain of 10,000 memos", memo_chain_loop 10_000);
    ("chain of 10,000 memos that each read the State", memo_chain_shared_source);
    ("chain of 10,000 memos whose first memo raises once", memo_chain_first_raises);
    ("chain of 10,000 memos whose middle memo raises once", memo_chain_middle_raises);
    ("chain of 10,000 memos with dynamic dependencies", memo_chain_dynamic);
    ("chain of 10,000 memos with a memo that writes its State", memo_chain_retry);
    ("chain of 10,000 memos after the round limit", memo_chain_after_limit);
    ("deep 1: a failed memo keeps its sources when its reader reads it", deep_fake_keeps_sources 1);
    ("deep 1: a write in the chain reaches the reader of a failed memo", deep_write_marks_failed_readers 1);
    ("deep 1: an old source does not see the old value of a memo", deep_read_of_pending_memo 1);
    ("deep 1: two failed sources the reader no longer reads", deep_two_failed_sources 1);
    ("deep 1: a failed memo at the round limit", deep_failed_memo_at_the_limit 1);
    ("deep 150: a failed memo keeps its sources when its reader reads it", deep_fake_keeps_sources 150);
    ("deep 150: a write in the chain reaches the reader of a failed memo", deep_write_marks_failed_readers 150);
    ("deep 150: an old source does not see the old value of a memo", deep_read_of_pending_memo 150);
    ("deep 150: two failed sources the reader no longer reads", deep_two_failed_sources 150);
    ("deep 150: a failed memo at the round limit", deep_failed_memo_at_the_limit 150);
    ("batch 1: a memo in nested batches does not compute a source it no longer reads", nested_batches_old_source 1);
    ("batch 150: a memo in nested batches does not compute a source it no longer reads", nested_batches_old_source 150);
  ]
