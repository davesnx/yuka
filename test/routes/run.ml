open Alcotest
open Routes_fixture
module Router = Yuka.Router

let meth_name : Router.meth -> string = function
  | `GET -> "GET"
  | `HEAD -> "HEAD"
  | `POST -> "POST"
  | `PUT -> "PUT"
  | `PATCH -> "PATCH"
  | `DELETE -> "DELETE"
  | `OPTIONS -> "OPTIONS"
  | `Other m -> m

let pp_lookup ppf = function
  | Router.Found (`Page r) -> Format.fprintf ppf "Found page %s" (Routes.href r)
  | Router.Found (`Handler _) -> Format.fprintf ppf "Found handler"
  | Router.Wrong_method ms ->
      Format.fprintf ppf "Wrong_method [%s]" (String.concat "; " (List.map meth_name ms))
  | Router.Redirect { location; kind } ->
      Format.fprintf ppf "Redirect %s %s"
        (match kind with `Permanent -> "permanent" | `Temporary -> "temporary")
        location
  | Router.Missing -> Format.fprintf ppf "Missing"

let lookup = testable pp_lookup ( = )

let hex c =
  match c with
  | '0' .. '9' -> Char.code c - 48
  | 'A' .. 'F' -> Char.code c - 55
  | 'a' .. 'f' -> Char.code c - 87
  | _ -> failwith "hex"

let decode s =
  let b = Buffer.create (String.length s) in
  let i = ref 0 in
  while !i < String.length s do
    if s.[!i] = '%' then begin
      Buffer.add_char b (Char.chr ((hex s.[!i + 1] * 16) + hex s.[!i + 2]));
      i := !i + 3
    end
    else begin
      Buffer.add_char b s.[!i];
      incr i
    end
  done;
  Buffer.contents b

let split target =
  let path = match String.index_opt target '?' with Some i -> String.sub target 0 i | None -> target in
  let segments =
    String.split_on_char '/' path |> List.filter (fun s -> s <> "") |> List.map decode
  in
  (segments, Yuka.Private.query target)

let find ?(meth = `GET) target =
  let segments, query = split target in
  Routes.find_any meth segments query

let find_page target =
  let segments, query = split target in
  Routes.find segments query

let t name f = test_case name `Quick f

let blog = Routes.Blog { lang = None; tag = None; page = 1; label = []; draft = false }

let issue =
  Routes.Issue { id = 12; tab = None; seen = []; view = Params.Tab.Overview }

let samples : Routes.t list =
  [
    Home;
    blog;
    Blog { lang = Some "fr"; tag = Some "a b&c=d"; page = -3; label = [ "x"; "y/z" ]; draft = true };
    New_post { lang = None };
    New_post { lang = Some "en" };
    Post { slug = "a/b c?#\xc3\xa9"; lang = None };
    Post { slug = "news"; lang = Some "de" };
    issue;
    Issue { id = 7; tab = Some Activity; seen = [ 1; -2 ]; view = Activity };
    Page_n { n = 0 };
    Page_n { n = -5 };
    Cafe;
    Doc { parts = [ "a b"; "c"; "%" ] };
  ]

let get url : Router.request = { meth = `GET; url }

let handlers : (Router.request * Routes.handler) list =
  [
    (Routes.close_issue ~id:3 (), Close_issue { id = 3 });
    (get (Routes.issue_json ~id:3 ()), Issue_json { id = 3; pretty = false; fields = [] });
    ( get (Routes.issue_json ~id:3 ~pretty:true ~fields:[ "title"; "a b" ] ()),
      Issue_json { id = 3; pretty = true; fields = [ "title"; "a b" ] } );
    (Routes.update_issue ~id:3 (), Update_issue { id = 3 });
    (get (Routes.feed ()), Feed);
    (Routes.clear_feed (), Clear_feed);
    (get (Routes.missing ()), Missing);
    (get (Routes.post_feed ()), Post_feed);
  ]

let edge_values : Routes.t list =
  [
    Post { slug = ""; lang = None };
    Post { slug = "."; lang = None };
    Post { slug = ".."; lang = None };
    Post { slug = "..."; lang = None };
    Post { slug = ".a"; lang = None };
    Doc { parts = [ "a"; "" ] };
    Doc { parts = [ "." ] };
    Doc { parts = [ "a"; ".."; "b" ] };
    Doc { parts = [ "..."; "%2E" ] };
    Blog { lang = Some ""; tag = Some "."; page = 1; label = [ ""; ".." ]; draft = false };
  ]

let href_cases =
  let check_href name expected route = check string name expected (Routes.href route) in
  [
    t "static and root" (fun () ->
        check_href "root" "/" Home;
        check string "handler" "/feed.xml" (Routes.feed ()));
    t "params are encoded" (fun () ->
        check_href "string" "/blog/a%2Fb%20c%3F%23%C3%A9"
          (Post { slug = "a/b c?#\xc3\xa9"; lang = None });
        check_href "path characters" "/blog/!$&'()*+,%3B=:@-._~" (Post { slug = "!$&'()*+,;=:@-._~"; lang = None });
        check_href "search keeps them encoded" "/blog/@?lang=%21%24%26%27%28%29%2A%2B%2C%3B%3D%3A%40"
          (Post { slug = "@"; lang = Some "!$&'()*+,;=:@" });
        check_href "int" "/page/-5" (Page_n { n = -5 });
        check_href "custom" "/issue/YUK-3" (Issue { id = 3; tab = None; seen = []; view = Overview }));
    t "static segment is encoded" (fun () -> check_href "cafe" "/caf%C3%A9" Cafe);
    t "catch-all" (fun () ->
        check_href "parts" "/docs/a%20b/c%2Fd" (Doc { parts = [ "a b"; "c/d" ] });
        check_href "dots inside a segment" "/docs/.../.a" (Doc { parts = [ "..."; ".a" ] }));
    t "search at its absent value is left out" (fun () ->
        check_href "blog" "/blog" blog;
        check_href "issue" "/issue/YUK-12" issue);
    t "search in field order, encoded" (fun () ->
        check_href "blog" "/blog?lang=fr&tag=a%20b%26c&page=2&label=x&label=y%2Fz&draft=true"
          (Blog
             { lang = Some "fr"; tag = Some "a b&c"; page = 2; label = [ "x"; "y/z" ]; draft = true });
        check_href "custom types"
          "/issue/YUK-12?tab=activity&seen=1&seen=-2&view=activity"
          (Issue { id = 12; tab = Some Activity; seen = [ 1; -2 ]; view = Activity }));
    t "group search on every route below" (fun () ->
        check_href "new" "/blog/new?lang=en" (New_post { lang = Some "en" });
        check_href "post" "/blog/x?lang=en" (Post { slug = "x"; lang = Some "en" });
        check string "method node" "/issue/YUK-3/json?pretty=true&fields=a&fields=b%20c"
          (Routes.issue_json ~id:3 ~pretty:true ~fields:[ "a"; "b c" ] ()));
  ]

let helper_cases =
  let same name helper route = check string name (Routes.href route) helper in
  [
    t "no param" (fun () ->
        same "home" (Routes.home ()) Home;
        same "cafe" (Routes.cafe ()) Cafe);
    t "a node of another method gives its method and URL" (fun () ->
        let is name meth url (r : Router.request) =
          check string name (meth_name meth ^ " " ^ url) (meth_name r.meth ^ " " ^ r.url)
        in
        is "post" `POST "/issue/YUK-3/close" (Routes.close_issue ~id:3 ());
        is "put" `PUT "/issue/YUK-3/json" (Routes.update_issue ~id:3 ());
        is "delete" `DELETE "/feed.xml" (Routes.clear_feed ()));
    t "path params" (fun () ->
        same "string" (Routes.post ~slug:"a/b c" ()) (Post { slug = "a/b c"; lang = None });
        same "int" (Routes.page_n ~n:(-5) ()) (Page_n { n = -5 }));
    t "custom param type" (fun () ->
        same "issue" (Routes.issue ~id:3 ()) (Issue { id = 3; tab = None; seen = []; view = Overview }));
    t "catch-all" (fun () ->
        same "parts" (Routes.doc ~parts:[ "a b"; "c/d" ] ()) (Doc { parts = [ "a b"; "c/d" ] }));
    t "absent search is the absent value of href" (fun () ->
        same "blog" (Routes.blog ()) blog;
        same "issue" (Routes.issue ~id:12 ()) issue;
        same "group search" (Routes.new_post ()) (New_post { lang = None }));
    t "each search kind" (fun () ->
        same "optional" (Routes.blog ~tag:"a b&c" ())
          (Blog { lang = None; tag = Some "a b&c"; page = 1; label = []; draft = false });
        same "default int" (Routes.blog ~page:2 ())
          (Blog { lang = None; tag = None; page = 2; label = []; draft = false });
        same "default bool" (Routes.blog ~draft:true ())
          (Blog { lang = None; tag = None; page = 1; label = []; draft = true });
        same "many" (Routes.blog ~label:[ "x"; "y/z" ] ())
          (Blog { lang = None; tag = None; page = 1; label = [ "x"; "y/z" ]; draft = false });
        same "group optional" (Routes.post ~slug:"x" ~lang:"en" ()) (Post { slug = "x"; lang = Some "en" });
        same "all, in field order"
          (Routes.blog ~draft:true ~label:[ "x" ] ~page:2 ~tag:"t" ~lang:"fr" ())
          (Blog { lang = Some "fr"; tag = Some "t"; page = 2; label = [ "x" ]; draft = true });
        same "custom types"
          (Routes.issue ~id:12 ~tab:Activity ~seen:[ 1; -2 ] ~view:Activity ())
          (Issue { id = 12; tab = Some Activity; seen = [ 1; -2 ]; view = Activity }));
    t "no fragment is href" (fun () ->
        same "none" (Routes.post ~slug:"x" ?fragment:None ()) (Post { slug = "x"; lang = None }));
    t "fragment" (fun () ->
        check string "after a path" "/blog/x#comments" (Routes.post ~slug:"x" ~fragment:"comments" ());
        check string "after a query" "/blog?page=2#top" (Routes.blog ~page:2 ~fragment:"top" ());
        check string "encoded" "/issue/YUK-12#a%20b%23c%2F%C3%A9"
          (Routes.issue ~id:12 ~fragment:"a b#c/\xc3\xa9" ());
        check string "empty" "/#" (Routes.home ~fragment:"" ()));
  ]

let found (r : Routes.t) = Router.Found (`Page r)

let round_trip =
  [
    t "find (href r) is r for every sample" (fun () ->
        List.iter
          (fun r ->
            let target = Routes.href r in
            check lookup target (found r) (find target);
            check bool ("Routes.find " ^ target) true (find_page target = Some r))
          samples);
    t "find_any of the request of a handler is the handler" (fun () ->
        List.iter
          (fun ((r : Router.request), handler) ->
            check lookup (meth_name r.meth ^ " " ^ r.url) (Router.Found (`Handler handler)) (find ~meth:r.meth r.url);
            check bool ("Routes.find " ^ r.url) true (find_page r.url = None))
          handlers);
    t "href round-trips edge values" (fun () ->
        List.iter
          (fun r ->
            match Routes.href r with
            | exception Invalid_argument _ -> fail "href raised"
            | target -> check lookup target (found r) (find target))
          edge_values);
    t "href of any string round-trips and has no empty or dot segment" (fun () ->
        let pieces = [ ""; "."; ".."; "~"; "~."; "/"; "%"; "%2E"; "a"; "\xc3\xa9"; "?#"; "!$&'()*+,;=:@" ] in
        let strings =
          List.concat_map
            (fun a -> List.concat_map (fun b -> List.map (fun c -> a ^ b ^ c) pieces) pieces)
            pieces
        in
        let safe target =
          match String.split_on_char '/' target with
          | "" :: segments -> List.for_all (fun s -> s <> "" && s <> "." && s <> "..") segments
          | _ -> false
        in
        List.iter
          (fun s ->
            List.iter
              (fun r ->
                match Routes.href r with
                | exception Invalid_argument _ -> fail (Printf.sprintf "href raised on %S" s)
                | target ->
                    check bool ("safe " ^ target) true (safe target);
                    check lookup target (found r) (find target))
              [ Post { slug = s; lang = None }; Doc { parts = [ s ] }; Doc { parts = [ s; s ] } ])
          strings);
    t "a catch-all needs one element" (fun () ->
        check bool "empty catch-all" true
          (match Routes.href (Doc { parts = [] }) with exception Invalid_argument _ -> true | _ -> false));
    t "every constructor has a sample" (fun () ->
        let name : Routes.t -> string = function
          | Home -> "Home"
          | Blog _ -> "Blog"
          | New_post _ -> "New_post"
          | Post _ -> "Post"
          | Issue _ -> "Issue"
          | Page_n _ -> "Page_n"
          | Cafe -> "Cafe"
          | Doc _ -> "Doc"
        in
        check int "pages" 8 (List.length (List.sort_uniq compare (List.map name samples)));
        let name : Routes.handler -> string = function
          | Close_issue _ -> "Close_issue"
          | Issue_json _ -> "Issue_json"
          | Update_issue _ -> "Update_issue"
          | Feed -> "Feed"
          | Clear_feed -> "Clear_feed"
          | Missing -> "Missing"
          | Post_feed -> "Post_feed"
        in
        check int "handlers" 7 (List.length (List.sort_uniq compare (List.map (fun (_, h) -> name h) handlers))));
  ]

let find_cases =
  [
    t "static before param" (fun () ->
        check lookup "new" (found (New_post { lang = None })) (find "/blog/new");
        check lookup "news" (found (Post { slug = "news"; lang = None })) (find "/blog/news"));
    t "catch-all needs one segment" (fun () ->
        check lookup "none" Router.Missing (find "/docs");
        check lookup "one" (found (Doc { parts = [ "a" ] })) (find "/docs/a");
        check lookup "decoded" (found (Doc { parts = [ "a/b"; "c" ] })) (find "/docs/a%2Fb/c"));
    t "find does not read a handler or a redirect as a page with a param" (fun () ->
        check bool "handler" true (find_page "/blog/feed.json" = None);
        check bool "redirect" true (find_page "/docs/old" = None);
        check bool "another segment" true (find_page "/blog/feed.xml" = Some (Post { slug = "feed.xml"; lang = None })));
    t "a path character matches as it is and percent-encoded" (fun () ->
        List.iter
          (fun target -> check lookup target (found (Post { slug = "@david"; lang = None })) (find target))
          [ "/blog/@david"; "/blog/%40david" ]);
    t "int is strict" (fun () ->
        List.iter
          (fun s -> check lookup s Router.Missing (find ("/page/" ^ s)))
          [ "1a"; "-"; "+5"; "0x10"; "1.0"; "99999999999999999999999" ];
        check lookup "-5" (found (Page_n { n = -5 })) (find "/page/-5");
        List.iter
          (fun s -> check lookup ("not canonical " ^ s) Router.Missing (find ("/page/" ^ s)))
          [ "007"; "01"; "-0"; "+1"; "1_000"; "0b1" ];
        check lookup "0" (found (Page_n { n = 0 })) (find "/page/0"));
    t "custom param None is Missing" (fun () ->
        check lookup "abc" Router.Missing (find "/issue/abc");
        check lookup "zero" Router.Missing (find "/issue/YUK-0");
        check lookup "not canonical" Router.Missing (find "/issue/YUK-01");
        check lookup "action" Router.Missing (find ~meth:`POST "/issue/abc/close"));
    t "wrong method lists the methods of the path" (fun () ->
        check lookup "page" (Router.Wrong_method [ `GET ]) (find ~meth:`POST "/");
        check lookup "two" (Router.Wrong_method [ `GET; `DELETE ]) (find ~meth:`PUT "/feed.xml");
        check lookup "group" (Router.Wrong_method [ `GET; `PUT ]) (find ~meth:`DELETE "/issue/YUK-1/json");
        check lookup "action" (Router.Wrong_method [ `POST ]) (find "/issue/YUK-1/close");
        check lookup "other" (Router.Wrong_method [ `GET ]) (find ~meth:(`Other "TRACE") "/page/1"));
    t "HEAD answers like GET" (fun () ->
        check lookup "page" (found Home) (find ~meth:`HEAD "/");
        check lookup "endpoint" (Router.Found (`Handler Feed)) (find ~meth:`HEAD "/feed.xml"));
    t "redirects substitute and encode params, for every method" (fun () ->
        let moved = Router.Redirect { location = "/issue/YUK-7"; kind = `Permanent } in
        check lookup "GET" moved (find "/i/YUK-7");
        check lookup "POST" moved (find ~meth:`POST "/i/YUK-7");
        check lookup "bad param" Router.Missing (find "/i/x");
        check lookup "catch-all"
          (Router.Redirect { location = "/docs/a%20b/c"; kind = `Temporary })
          (find "/old-docs/a%20b/c");
        check lookup "path characters"
          (Router.Redirect { location = "/docs/@a:b/c+d&e%2F"; kind = `Temporary })
          (find "/old-docs/%40a:b/c+d&e%2F");
        check lookup "catch-all keeps the escape"
          (Router.Redirect { location = "/docs/~/~~."; kind = `Temporary })
          (find "/old-docs/~/~~.");
        check lookup "a param in the query is one value"
          (Router.Redirect { location = "/blog?next=/a%26admin%3D1%2B%40"; kind = `Temporary })
          (find "/go/a&admin=1+@");
        check lookup "a param at the start is not a scheme"
          (Router.Redirect { location = "http%3Aevil.com"; kind = `Temporary })
          (find "/out/http:evil.com");
        check lookup "a param in the fragment"
          (Router.Redirect { location = "/issue/YUK-7/json#/a%26b/%40"; kind = `Temporary })
          (find "/go-issue/YUK-7/a&b/@");
        check lookup "static"
          (Router.Redirect { location = "/blog"; kind = `Temporary })
          (find ~meth:`DELETE "/legacy-blog"));
    t "search decoding" (fun () ->
        let blog ?(tag = None) ?(page = 1) ?(label = []) ?(draft = false) () =
          found (Blog { lang = None; tag; page; label; draft })
        in
        check lookup "bad int is the default" (blog ()) (find "/blog?page=x");
        check lookup "first value" (blog ~page:3 ()) (find "/blog?page=3&page=4");
        check lookup "bad bool is the default" (blog ()) (find "/blog?draft=yes");
        check lookup "bool" (blog ~draft:true ()) (find "/blog?draft=true");
        check lookup "empty string is a value" (blog ~tag:(Some "") ()) (find "/blog?tag=");
        check lookup "many, unknown keys ignored"
          (blog ~label:[ "a"; "b c" ] ())
          (find "/blog?label=a&x=1&label=b+c");
        check lookup "custom optional bad, many skips bad, default bad"
          (found (Routes.Issue { id = 1; tab = None; seen = [ 1; 3 ]; view = Overview }))
          (find "/issue/YUK-1?tab=nope&seen=1&seen=x&seen=3&view=bad");
        check lookup "group search"
          (found (New_post { lang = Some "fr" }))
          (find "/blog/new?lang=fr"));
    t "no match" (fun () ->
        check lookup "unknown" Router.Missing (find "/nope");
        check lookup "too long" Router.Missing (find "/blog/a/b");
        check lookup "prefix only" Router.Missing (find "/issue"));
  ]

let router_cases =
  [
    t "encode" (fun () ->
        check string "reserved" "a%2Fb%20c%3F%23%C3%A9%26%3D%2B" (Router.encode "a/b c?#\xc3\xa9&=+");
        check string "unreserved" "AZaz09-._~" (Router.encode "AZaz09-._~"));
    t "query decoding" (fun () ->
        check
          (list (pair string string))
          "pairs"
          [ ("plain", "text"); ("plus", "a b"); ("percent", "a+b"); ("both", "a b/c"); ("a b", ""); ("bad", "%zz%2") ]
          (Yuka.Private.query "/?plain=text&plus=a+b&percent=a%2Bb&both=a+b%2Fc&a+b&bad=%zz%2"));
    t "segment" (fun () ->
        check string "encoded" "a%2Fb%20%5C%3F%23%25%22%3C%3E" (Router.segment "a/b \\?#%\"<>");
        List.iter
          (fun (v, seg) ->
            check string ("segment " ^ v) seg (Router.segment v);
            check string ("of_segment " ^ seg) v (Router.of_segment seg))
          [ ("", "~"); (".", "~."); ("..", "~.."); ("~", "~~"); ("~..", "~~.."); ("~a", "~a"); ("a~", "a~") ]);
    t "int_param" (fun () ->
        check (option int) "neg" (Some (-12)) (Router.int_param "-12");
        check (option int) "empty" None (Router.int_param "");
        check (option int) "space" None (Router.int_param " 1");
        check (option int) "zero" (Some 0) (Router.int_param "0");
        List.iter
          (fun s -> check (option int) s None (Router.int_param s))
          [ "01"; "-0"; "+1"; "0x10"; "1_0"; "-01" ]);
    t "Param" (fun () ->
        let p = Router.Param.(decode int) in
        check (option int) "int" (Some (-12)) (p "-12");
        List.iter (fun s -> check (option int) s None (p s)) [ "01"; "-0"; "+1"; "" ];
        check string "int encode" "-12" (Router.Param.(encode int) (-12));
        check (option string) "string" (Some "a b") (Router.Param.(decode string) "a b");
        check string "string encode" "a b" (Router.Param.(encode string) "a b");
        check (option bool) "true" (Some true) (Router.Param.(decode bool) "true");
        check (option bool) "false" (Some false) (Router.Param.(decode bool) "false");
        check (option bool) "other" None (Router.Param.(decode bool) "1");
        check string "bool encode" "false" (Router.Param.(encode bool) false);
        let made = Router.Param.make ~decode:(fun s -> if s = "x" then Some () else None) ~encode:(fun () -> "x") in
        check (option unit) "make decode" (Some ()) (Router.Param.decode made "x");
        check (option unit) "make decode None" None (Router.Param.decode made "y");
        check string "make encode" "x" (Router.Param.encode made ()));
    t "search" (fun () ->
        check (list string) "all values" [ "1"; "3" ]
          (Router.search [ ("a", "1"); ("b", "2"); ("a", "3") ] "a");
        check (list string) "absent" [] (Router.search [ ("a", "1") ] "z"));
  ]

let () =
  run "routes"
    [
      ("href", href_cases);
      ("helpers", helper_cases);
      ("round trip", round_trip);
      ("find", find_cases);
      ("Yuka.Router", router_cases);
    ]
