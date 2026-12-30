open Demo_app
open Demo_shared

let has html needle =
  if not (Model.Issue.contains ~sub:needle html) then
    Alcotest.failf "missing %S in@.%s" needle html

let lacks html needle =
  if Model.Issue.contains ~sub:needle html then Alcotest.failf "unexpected %S" needle

let config =
  Yuka.Server.config
    ~assets:(Result.get_ok (Yuka.Server.modules ~dir:"js" ~entry:"demo/client/main.js" ~manifest:"{}" ~packages:[] ~digest:""))
    ~public:[ ("/static", "static") ]
    ~styles:[ "/static/style.css" ] ()

let handler = Yuka_server.handler ~sessions:(Yuka_server.sessions ~secret:"a test secret of at least 32 bytes" ()) config Yuka_routes.app

let fetch ?meth ?headers ?body handler target =
  match Demo_test_client.request ?meth ?headers ?body handler target with
  | Ok response -> response
  | Error message -> Alcotest.fail message

let call ?meth ?headers ?body target =
  let response = fetch ?meth ?headers ?body handler target in
  (response.status, response, response.body)

let get target =
  let status, _, body = call target in
  Alcotest.(check int) ("status of " ^ target) 200 status;
  body

let header response name = Demo_test_client.header response name

let index () =
  let status, response, html = call "/" in
  Alcotest.(check int) "status" 200 status;
  Alcotest.(check (option string)) "rule header" (Some "nosniff")
    (header response "x-content-type-options");
  Alcotest.(check (option string)) "cache" (Some "no-store") (header response "cache-control");
  has html "<title>Issues</title>";
  has html "My issues";
  has html "<a class=\"nav-link\" href=\"/\" aria-current=\"page\">Issues</a>";
  has html "<yuka-island data-name=\"Demo_shared.Issue_list\" data-id=\"i";
  has html "<yuka-island data-name=\"Demo_shared.New_issue\" data-id=\"i3\" style=\"display:contents\" data-start=\"interaction\">";
  has html "<yuka-island data-name=\"Demo_shared.Nav_progress\" data-id=\"i2\" style=\"display:contents\" data-start=\"idle\">";
  has html "<script type=\"module\" async src=\"/_yuka/app/demo/client/main.js\"></script>";
  has html "data-start=\"idle\"";
  lacks html "Demo_shared.Issue_props";
  has html "\"id\":\"YUK-1\"";
  has html "\"status\":\"In_progress\"";
  has html "Hydration mismatch on nested holes";
  has html "data-nav-progress=\"idle\"";
  has html "<span class=\"brand-name\">Yuka's Linear demo</span>";
  has html "<span class=\"workspace-logo\">H</span><span>Home</span>";
  has html "<a class=\"row-title\" href=\"/issue/YUK-1\">"

let my_issues () =
  let html = get "/my" in
  has html "<a class=\"nav-link\" href=\"/my\" aria-current=\"page\">My issues</a>";
  has html "YUK-1";
  lacks html "YUK-6\""

let issue_page () =
  let html = get "/issue/YUK-1" in
  has html "<title>YUK-1</title>";
  has html "Hydration mismatch on nested holes";
  has html "Maya Chen";
  has html "Urgent";
  has html "<yuka-island data-name=\"Demo_shared.Comments\"";
  has html "Please add a test with an empty filter result.";
  has html {|"hidden":0|};
  lacks html {|aria-label="Hidden comments"|};
  has html "\"issue_id\":\"YUK-1\"";
  has html "<yuka-island data-name=\"Demo_shared.Related\"";
  has html "<yuka-island data-name=\"Demo_shared.Issue_props\"";
  has html "data-start=\"interaction\"";
  has html "data-start=\"visible\"";
  has html "\"$async\":\"a";
  lacks html "class=\"skeleton\"";
  List.iter (fun path -> lacks (get path) "class=\"skeleton\"") [ "/issue/YUK-1?delay=-600"; "/issue/YUK-1?delay=abc"; "/issue/YUK-1?delay=0" ]

let index_of html needle =
  let needle_length = String.length needle in
  let rec go index =
    if index + needle_length > String.length html then Alcotest.failf "no %S" needle
    else if String.sub html index needle_length = needle then index
    else go (index + 1)
  in
  go 0

let streaming () =
  let html = get "/issue/YUK-1?delay=600" in
  let shell = index_of html "<div class=\"skeleton\">" in
  let fill = index_of html "data-yuka-fill=\"s1\"" in
  let related = index_of html "data-yuka-async=\"a1\"" in
  Alcotest.(check bool) "shell first" true (shell < fill);
  Alcotest.(check bool) "comments before related" true (fill < related);
  Alcotest.(check bool) "fill script" true (index_of html "__yukaFill" < shell);
  has (get "/w/stress/issue/STR-1?delay=50") "<div class=\"skeleton\">"

let navigation () =
  let _, response, html = call ~headers:[ ("Yuka-Navigate", "1") ] "/issue/YUK-1?delay=600" in
  Alcotest.(check (option string)) "vary" (Some "Yuka-Navigate, Yuka-Prefetch, Yuka-Overlay") (header response "vary");
  Alcotest.(check (option string)) "streamed" (Some "1") (header response "yuka-stream");
  let shell, rest =
    match String.index_opt html '\n' with
    | Some i -> (String.sub html 0 i, String.sub html i (String.length html - i))
    | None -> Alcotest.fail "no line"
  in
  has shell "skeleton";
  lacks shell "Please add a test with an empty filter result.";
  has rest "Please add a test with an empty filter result.";
  lacks html "__yukaFill";
  let _, response, html = call ~headers:[ ("Yuka-Navigate", "L0"); ("Yuka-Overlay", "1") ] "/issue/YUK-1" in
  Alcotest.(check (option string)) "an issue is a page" None (header response "yuka-layer");
  lacks html "class=\"overlay-dialog\"";
  has html "Please add a test with an empty filter result.";
  List.iter
    (fun (layout, path) ->
      let _, response, html = call ~headers:[ ("Yuka-Navigate", layout); ("Yuka-Overlay", "1") ] path in
      Alcotest.(check (option string)) ("a page " ^ path) None (header response "yuka-layer");
      lacks html "class=\"overlay-dialog\"")
    [ ("L0", "/insights"); ("L0", "/report"); ("L1/stress", "/w/stress/report") ];
  List.iter
    (fun (layout, path) ->
      let _, response, html = call ~headers:[ ("Yuka-Navigate", layout); ("Yuka-Overlay", "1") ] path in
      Alcotest.(check (option string)) ("overlay " ^ path) (Some "overlay") (header response "yuka-layer");
      has html "class=\"overlay-dialog\" role=\"dialog\" aria-label=\"Settings\"";
      lacks html "class=\"overlay-bar\"";
      has html "data-name=\"Demo_shared.Close_button\"";
      has html "data-name=\"Demo_shared.Settings_panel\"";
      let header_start = index_of html "<header class=\"page-header\">" in
      let close_pos = index_of html "data-name=\"Demo_shared.Close_button\"" in
      let header_end = index_of html "</header>" in
      Alcotest.(check bool) ("close button in header " ^ path) true (header_start < close_pos && close_pos < header_end);
      lacks html "class=\"sidebar\"")
    [ ("L0", "/settings"); ("L1/stress", "/w/stress/settings") ]

let not_found () =
  let status, response, html = call "/issue/NOPE" in
  Alcotest.(check int) "status" 404 status;
  Alcotest.(check (option string)) "no-store" (Some "no-store") (header response "cache-control");
  has html "Issue not found";
  has html "There is no issue NOPE.";
  let _, _, html = call "/issue/a%20b" in
  has html "There is no issue a b.";
  has html "class=\"sidebar\"";
  has html {|<span class="version">dev</span>|};
  let status, _, html = call "/nowhere" in
  Alcotest.(check int) "status" 404 status;
  has html "Page not found"

let count html needle =
  let needle_length = String.length needle in
  let rec go index found =
    if index + needle_length > String.length html then found
    else if String.sub html index needle_length = needle then go (index + needle_length) (found + 1)
    else go (index + 1) found
  in
  go 0 0

let header_links () =
  let html = get "/" in
  has html {|<a class="workspace-link" href="/" aria-current="true">|};
  has html {|<a class="workspace-link" href="/w/stress" aria-current="false">|};
  has html {|<a class="topbar-link" href="https://github.com/davesnx/yuka" target="_blank" rel="noopener"|};
  has html {|<a class="topbar-link" href="https://x.com/davesnx" target="_blank" rel="noopener">|};
  has html
    {|<img src="/_yuka/img/davesnx-115637ff.jpg" alt="" width="96" height="96" srcset="/_yuka/img/davesnx-115637ff.jpg 96w" sizes="22px" loading="eager" decoding="async" class="profile-avatar">|};
  has html "@davesnx";
  let html = get "/w/stress/my" in
  has html {|<a class="workspace-link" href="/w/stress" aria-current="true">|};
  has html {|<a class="nav-link" href="/w/stress">Issues</a>|};
  has html {|<a class="nav-link" href="/w/stress/my" aria-current="page">My issues</a>|}

let stress_list () =
  let html = get "/w/stress" in
  has html "<title>Issues</title>";
  has html {|data-yuka-answer="l:issues {&quot;workspace&quot;:&quot;Stress&quot;,&quot;view&quot;:&quot;All&quot;}">|};
  Alcotest.(check int) "2000 issues" 2000 (count html {|{"id":"STR-|});
  lacks html "YUK-1\"";
  has html {|<a class="row-title" href="/w/stress/issue/STR-1">|};
  Alcotest.(check int) "30 labels" 30 (List.length (Store.label_counts Model.Workspace.Stress));
  Alcotest.(check bool) "the same data each time" true (Stress.issues ~users:(Array.of_list Store.users) = Store.issues Model.Workspace.Stress);
  let mine = get "/w/stress/my" in
  Alcotest.(check bool) "my issues is a part" true
    (count mine {|{"id":"STR-|} = List.length (Store.mine Model.Workspace.Stress) && count mine {|{"id":"STR-|} < 2000);
  lacks (get "/") "STR-"

let stress_issue () =
  let html = get "/w/stress/issue/STR-200" in
  has html "<title>STR-200</title>";
  has html {|<a href="/w/stress" class="crumb">Issues</a>|};
  Alcotest.(check int) "the first 3 and the last 5 comments" 8 (count html {|{"id":"STR-200-c|});
  has html {|{"id":"STR-200-c3"|};
  has html {|{"id":"STR-200-c196"|};
  lacks html {|"STR-200-c4"|};
  has html {|"hidden":192|};
  has html {|aria-label="Hidden comments"|};
  has html {|href="/w/stress/issue/STR-200?comments=all#comment-STR-200-c3"|};
  let whole = get "/w/stress/issue/STR-200?comments=all" in
  Alcotest.(check int) "the whole thread" 200 (count whole {|{"id":"STR-200-c|});
  has whole {|"hidden":0|};
  lacks whole {|aria-label="Hidden comments"|};
  Alcotest.(check bool) "comments are the same each time" true (Store.comments_of "STR-7" = Store.comments_of "STR-7");
  let status, _, html = call "/w/stress/issue/YUK-1" in
  Alcotest.(check int) "an issue of another workspace" 404 status;
  has html "There is no issue YUK-1.";
  has html {|<a href="/w/stress">Back to issues</a>|};
  let status, _, _ = call "/issue/STR-1" in
  Alcotest.(check int) "a stress issue under /issue" 404 status;
  let status, _, html = call "/w/nope" in
  Alcotest.(check int) "unknown workspace" 404 status;
  has html "Page not found";
  let status, _, html = call "/w/stress/nowhere" in
  Alcotest.(check int) "unknown page in a workspace" 404 status;
  has html "Page not found"

let insights () =
  let html = get "/insights" in
  has html "<title>Insights</title>";
  has html {|<a class="nav-link" href="/insights" aria-current="page">Insights</a>|};
  has html {|data-yuka-answer="l:issues {&quot;workspace&quot;:&quot;Yuka&quot;,&quot;view&quot;:&quot;All&quot;}">|};
  Alcotest.(check int) "seven charts" 7 (count html "data-chart=");
  Alcotest.(check int) "a point per issue" 25 (count html {| r="2"|});
  has html {|<dd data-metric="points">25</dd>|};
  has html {|<span data-metric="fps">-</span>|};
  has html {|<dd data-metric="dom-nodes">-</dd>|};
  has html {|aria-expanded="true" aria-label="Hide metrics"|};
  has html {|<button class="chip animate_|};
  has html {|data-dates="true"><span class="dates-label_|};
  Alcotest.(check int) "two date sliders in the filters" 2 (count html {|type="range"|});
  let html = get "/w/stress/insights" in
  has html {|<a class="nav-link" href="/w/stress/insights" aria-current="page">Insights</a>|};
  Alcotest.(check int) "a point per stress issue" 2000 (count html {| r="2"|});
  has html {|<dd data-metric="points">2,000</dd>|};
  has html "of 2,000 issues";
  Alcotest.(check string) "thousands" "20,000" (Insights_data.format_int 20000);
  Alcotest.(check string) "a date and back" "Nov 6" (Insights_data.date_of_day (Insights_data.day_of_date "Nov 6"));
  Alcotest.(check (list int)) "ticks" [ 0; 20; 40; 60 ] (Insights_data.ticks ~count:4 59);
  let stress_issues = Store.issues Model.Workspace.Stress in
  Alcotest.(check int) "10 times the issues" 20000 (List.length (Insights_data.expand ~multiplier:10 stress_issues));
  Alcotest.(check int) "100 times the issues, capped" Insights_data.max_points
    (List.length (Insights_data.expand ~multiplier:100 stress_issues));
  Alcotest.(check (list bool)) "the cap shows at 100x only" [ false; false; true ]
    (List.map (fun multiplier -> Insights_data.capped ~multiplier (List.length stress_issues)) [ 1; 10; 100 ]);
  Alcotest.(check int) "the yuka issues are not capped" 2500 (List.length (Insights_data.expand ~multiplier:100 (Store.issues Model.Workspace.Yuka)))

let report () =
  let html = get "/report" in
  has html "<title>Report</title>";
  has html {|<a class="nav-link" href="/report" aria-current="page">Report</a>|};
  Alcotest.(check int) "seven charts" 7 (count html "data-chart=");
  Alcotest.(check int) "a point per issue" 25 (count html {| r="2"|});
  lacks html "Demo_shared.Insights";
  lacks html "data-yuka-answer";
  has html {|The server draws these charts and sends them as SVG in the HTML of the page.|};
  let html = get "/w/stress/report" in
  has html {|<a class="nav-link" href="/w/stress/report" aria-current="page">Report</a>|};
  Alcotest.(check int) "a point per stress issue" 2000 (count html {| r="2"|})

let settings () =
  let html = get "/settings" in
  has html "<title>Settings</title>";
  has html {|<a class="nav-link" href="/settings" aria-current="page">Settings</a>|};
  has html {|data-name="Demo_shared.Settings_panel"|};
  lacks html "class=\"overlay-dialog\"";
  List.iter
    (fun (preference : Preference.t) -> has html (Printf.sprintf {|data-setting="%s"|} preference.key))
    Preference.all;
  let html = get "/w/stress/settings" in
  has html {|<a class="nav-link" href="/w/stress/settings" aria-current="page">Settings</a>|};
  has html {|data-name="Demo_shared.Settings_panel"|}

let canvas () =
  let html = get "/canvas" in
  has html "<title>Canvas</title>";
  has html {|<a class="nav-link" href="/canvas" aria-current="page">Canvas</a>|};
  has html {|data-name="Demo_shared.Canvas"|};
  has html {|data-yuka-answer="l:board &quot;Yuka&quot;"|};
  Alcotest.(check int) "a card per issue" 25 (count html {|<div data-id="YUK-|});
  has html {|href="/issue/YUK-1">Hydration mismatch on nested holes</a>|};
  lacks html "The board shows at most";
  has html "<dd>In the memory of this server process</dd>";
  let html = get "/w/stress/canvas" in
  has html {|<a class="nav-link" href="/w/stress/canvas" aria-current="page">Canvas</a>|};
  Alcotest.(check int) "a card per stress issue, up to the limit" Board.card_limit (count html {|<div data-id="STR-|});
  has html {|The board shows at most 200 issues|};
  List.iter
    (fun (item : Board.item) -> if not (Board.inside ~x:item.x ~y:item.y) then Alcotest.failf "%s is outside the board" item.id)
    (Store.board Model.Workspace.Stress)

let about () =
  let html = get "/about" in
  has html "<title>About</title>";
  lacks html "<script type=\"module\"";
  lacks html "__yukaFill";
  lacks html "modulepreload"

let form_post () =
  let headers = [ ("Content-Type", "application/x-www-form-urlencoded"); ("Origin", "http://demo.test"); ("Host", "demo.test") ] in
  let status, _, html =
    call ~meth:`POST ~headers ~body:"_yuka_action=create_issue&workspace=yuka&title=&description=kept+text&status=done&priority=high" "/new"
  in
  Alcotest.(check int) "422" 422 status;
  has html "Title is required";
  has html "kept text";
  has html {|<input type="hidden" name="status" value="done">|};
  has html {|role="combobox"|};
  lacks html "<select";
  let status, response, _ =
    call ~meth:`POST ~headers ~body:"_yuka_action=create_issue&workspace=yuka&title=From+a+form&description=&status=todo&priority=low" "/new"
  in
  Alcotest.(check int) "303" 303 status;
  let location = Option.value (header response "location") ~default:"" in
  Alcotest.(check bool) "to the new issue" true (String.length location > 11 && String.sub location 0 11 = "/issue/YUK-");
  has (get location) "From a form"

let prerendered () =
  let out = Filename.temp_dir "yuka_demo" "" in
  (match Lwt_main.run (Yuka_server.prerender ~site:"https://yuka.example" ~out (Yuka.Server.config ()) Yuka_routes.app) with
  | Ok () -> ()
  | Error m -> Alcotest.fail m);
  Alcotest.(check string) "sitemap.xml"
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
     <urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n\
     <url><loc>https://yuka.example/about</loc></url>\n\
     </urlset>\n"
    (In_channel.with_open_bin (Filename.concat out "sitemap.xml") In_channel.input_all);
  let handler = Yuka_server.handler (Yuka.Server.config ~prerendered:out ()) Yuka_routes.app
  in
  let call meth =
    let response = fetch ~meth handler "/about" in
    (response.status, response.body)
  in
  let status, body = call `GET in
  Alcotest.(check int) "GET" 200 status;
  has body "<title>About</title>";
  let status, body = call `HEAD in
  Alcotest.(check int) "HEAD" 200 status;
  Alcotest.(check string) "HEAD body" "" body

let rules () =
  let status, response, _ = call "/issues?x=1" in
  Alcotest.(check int) "redirect" 308 status;
  Alcotest.(check (option string)) "location" (Some "/?x=1") (header response "location");
  let status, response, _ = call ~meth:`POST "/issues.json" in
  Alcotest.(check int) "405" 405 status;
  Alcotest.(check (option string)) "allow" (Some "GET, HEAD, OPTIONS") (header response "allow");
  let status, response, body = call ~meth:`HEAD "/issues.json" in
  Alcotest.(check int) "HEAD" 200 status;
  Alcotest.(check string) "HEAD body" "" body;
  Alcotest.(check (option string)) "endpoint cache" (Some "public, max-age=60")
    (header response "cache-control");
  let body = get "/issues.json" in
  has body "\"id\":\"YUK-1\"";
  let status, _, _ = call "/static/x/../style.css" in
  Alcotest.(check int) "dot segment" 404 status

let action_route () =
  let status, _, body =
    call ~meth:`POST ~headers:[ ("Content-Type", "application/json"); ("Origin", "http://demo.test"); ("Host", "demo.test") ]
      ~body:{|{"issue_id":"YUK-2","body":"From the test"}|} "/_yuka/action/demo_shared.Comment.add"
  in
  Alcotest.(check int) "status" 200 status;
  has body "From the test";
  let status, _, _ = call "/_yuka/action/demo_shared.Comment.add" in
  Alcotest.(check int) "GET" 405 status

let fst3 (first, _, _) = first

module Yojson_like = struct
  let id text =
    match Yuka.Json.of_string text with
    | Ok (`Assoc fields) -> ( match List.assoc_opt "id" fields with Some (`Int value) -> Some value | _ -> None)
    | _ -> None
end

let settle async =
  Lwt_main.run (Lwt.pause ());
  match Yuka.Async.status async with
  | Yuka.Async.Done (Ok value) -> Ok value
  | Done (Error error) -> Error (Yuka.Status.error_to_string error)
  | Failed message -> Error message
  | Pending -> Error "pending"

let actions () =
  (match
     settle
       (Yuka.Action.call Actions.update_issue
          { Actions.id = "YUK-4"; status = Some Model.Issue.Done; priority = None })
   with
  | Ok (issue : Model.Issue.t) ->
      Alcotest.(check bool) "status changed" true (issue.status = Model.Issue.Done);
      Alcotest.(check bool) "stored" true
        ((Option.get (Store.find "YUK-4")).status = Model.Issue.Done)
  | Error message -> Alcotest.failf "update failed: %s" message);
  (match
     settle
       (Yuka.Action.call Actions.create_issue
          { Actions.workspace = Model.Workspace.Yuka; title = " "; description = ""; status = Model.Issue.Todo; priority = Model.Issue.Low })
   with
  | Ok (Error [ (Some `Title, "Title is required") ]) -> ()
  | _ -> Alcotest.fail "expected Title is required");
  (match
     settle
       (Yuka.Action.call Actions.create_issue
          {
            Actions.workspace = Model.Workspace.Yuka;
            title = String.make 81 'x';
            description = "";
            status = Model.Issue.Todo;
            priority = Model.Issue.Low;
          })
   with
  | Ok (Error [ (Some `Title, "Title is too long (at most 80 characters)") ]) -> ()
  | _ -> Alcotest.fail "expected Title is too long");
  (match
     settle
       (Yuka.Action.call Actions.create_issue
          {
            Actions.workspace = Model.Workspace.Yuka;
            title = "write the release notes";
            description = "";
            status = Model.Issue.Todo;
            priority = Model.Issue.Low;
          })
   with
  | Ok (Error [ (Some `Title, "An issue with this title already exists: YUK-25") ]) -> ()
  | _ -> Alcotest.fail "expected a duplicate title");
  (match
     settle
       (Yuka.Action.call Actions.update_issue
          { Actions.id = "NOPE"; status = None; priority = None })
   with
  | Ok _ -> Alcotest.fail "expected failure"
  | Error _ -> ());
  (match
     settle
       (Yuka.Action.call Actions.create_issue
          {
            Actions.workspace = Model.Workspace.Yuka;
            title = "Brand new";
            description = "d";
            status = Model.Issue.Todo;
            priority = Model.Issue.High;
          })
   with
  | Ok (Ok (issue : Model.Issue.t)) ->
      Alcotest.(check bool) "id" true (String.length issue.id > 4 && String.sub issue.id 0 4 = "YUK-");
      has (get "/") "Brand new"
  | _ -> Alcotest.fail "create failed");
  match
    settle
      (Yuka.Action.call Comment.add
         { Comment.issue_id = "YUK-3"; body = "Nice work" })
  with
  | Ok (comment : Comment.t) ->
      Alcotest.(check string) "author" "Maya Chen" comment.author.name;
      Alcotest.(check int) "stored" 2 (List.length (Store.comments_of "YUK-3"))
  | Error message -> Alcotest.failf "comment failed: %s" message

let comment_range () =
  let range offset limit =
    match settle (Yuka.Action.call Comment.range { Comment.issue = "STR-9"; offset; limit }) with
    | Ok comments -> comments
    | Error message -> Alcotest.failf "comment_range failed: %s" message
  in
  let ids comments = List.map (fun (comment : Comment.t) -> comment.id) comments in
  Alcotest.(check (list string)) "the 50 after the first 3"
    (List.init 50 (fun index -> Printf.sprintf "STR-9-c%d" (index + 4)))
    (ids (range 3 50));
  let thread = Store.thread ~all:false "STR-9" in
  Alcotest.(check int) "hidden" 192 thread.hidden;
  Alcotest.(check bool) "the first response has the same comments as the query" true
    (range 0 3 = thread.first && range 195 5 = thread.last);
  Alcotest.(check (list string)) "the rest of the hidden range ends before the last 5"
    (List.init 142 (fun index -> Printf.sprintf "STR-9-c%d" (index + 54)))
    (ids (range 53 142));
  let headers = [ ("Content-Type", "application/json"); ("Origin", "http://demo.test"); ("Host", "demo.test") ] in
  let status, _, _ = call ~meth:`POST ~headers ~body:{|{"issue":"STR-9","offset":-1,"limit":5}|} "/_yuka/action/demo_shared.Comment.range" in
  Alcotest.(check int) "a negative offset is refused" 400 status;
  let status, _, _ = call ~meth:`POST ~headers ~body:{|{"issue":"NOPE-1","offset":0,"limit":5}|} "/_yuka/action/demo_shared.Comment.range" in
  Alcotest.(check int) "an unknown issue is refused" 400 status

let stress_actions () =
  let created =
    match
      settle
        (Yuka.Action.call Actions.create_issue
           {
             Actions.workspace = Model.Workspace.Stress;
             title = "Write the release notes";
             description = "";
             status = Model.Issue.Todo;
             priority = Model.Issue.Low;
           })
    with
    | Ok (Ok (issue : Model.Issue.t)) -> issue
    | _ -> Alcotest.fail "create in stress failed: a title of another workspace is not a duplicate"
  in
  Alcotest.(check string) "next stress id" "STR-2001" created.id;
  has (get "/w/stress") "STR-2001";
  lacks (get "/") "STR-2001";
  (match settle (Yuka.Action.call Comment.add { Comment.issue_id = "STR-3"; body = "Kept" }) with
  | Ok _ -> ()
  | Error message -> Alcotest.failf "comment failed: %s" message);
  let comments = Store.comments_of "STR-3" in
  Alcotest.(check int) "generated and added" 201 (List.length comments);
  Alcotest.(check bool) "the added one is last" true ((List.nth comments 200).body = Markup.of_text "Kept");
  let headers = [ ("Content-Type", "application/x-www-form-urlencoded"); ("Origin", "http://demo.test"); ("Host", "demo.test") ] in
  let status, response, _ =
    call ~meth:`POST ~headers ~body:"_yuka_action=create_issue&workspace=stress&title=From+a+stress+form&description=&status=todo&priority=low" "/w/stress/new"
  in
  Alcotest.(check int) "303" 303 status;
  Alcotest.(check (option string)) "to the new stress issue" (Some "/w/stress/issue/STR-2002") (header response "location")

let rejected name async =
  match settle async with Ok _ -> Alcotest.failf "%s: expected a rejection" name | Error _ -> ()

let spot workspace id =
  match List.find_opt (fun (item : Board.item) -> item.id = id) (Store.board workspace) with
  | Some item -> Some (item.x, item.y)
  | None -> None

let board_actions () =
  let yuka = Model.Workspace.Yuka in
  (match settle (Yuka.Action.call Board.move { Board.workspace = yuka; id = "YUK-1"; x = 10; y = 20 }) with
  | Ok _ -> Alcotest.(check (option (pair int int))) "moved" (Some (10, 20)) (spot yuka "YUK-1")
  | Error message -> Alcotest.failf "move failed: %s" message);
  rejected "an issue of another workspace" (Yuka.Action.call Board.move { Board.workspace = yuka; id = "STR-1"; x = 0; y = 0 });
  rejected "an unknown item" (Yuka.Action.call Board.move { Board.workspace = yuka; id = "NOPE"; x = 0; y = 0 });
  rejected "left of the board" (Yuka.Action.call Board.move { Board.workspace = yuka; id = "YUK-1"; x = -1; y = 0 });
  rejected "right of the board"
    (Yuka.Action.call Board.move { Board.workspace = yuka; id = "YUK-1"; x = Board.width - Board.item_width + 1; y = 0 });
  rejected "below the board"
    (Yuka.Action.call Board.move { Board.workspace = yuka; id = "YUK-1"; x = 0; y = Board.height - Board.item_height + 1 });
  Alcotest.(check (option (pair int int))) "a refused move changes nothing" (Some (10, 20)) (spot yuka "YUK-1");
  rejected "an empty note" (Yuka.Action.call Board.add_note { Board.workspace = yuka; text = "  " });
  rejected "a long note" (Yuka.Action.call Board.add_note { Board.workspace = yuka; text = String.make (Board.note_length + 1) 'x' });
  rejected "a note that is not UTF-8" (Yuka.Action.call Board.add_note { Board.workspace = yuka; text = "a" ^ String.make 1000 '\x80' });
  let note =
    match settle (Yuka.Action.call Board.add_note { Board.workspace = yuka; text = "<b onclick=alert(1)>hi</b>" }) with
    | Ok board -> (
        match List.find_opt (fun (item : Board.item) -> item.content = Note "<b onclick=alert(1)>hi</b>") board with
        | Some item -> item
        | None -> Alcotest.fail "the note is not on the board")
    | Error message -> Alcotest.failf "add_note failed: %s" message
  in
  Alcotest.(check bool) "the note is inside the board" true (Board.inside ~x:note.x ~y:note.y);
  let html = get "/canvas" in
  has html "&lt;b onclick=alert(1)&gt;hi&lt;/b&gt;";
  lacks html "<b onclick";
  rejected "a note of another workspace"
    (Yuka.Action.call Board.remove_note { Board.workspace = Model.Workspace.Stress; note_id = note.id });
  rejected "a card is not a note" (Yuka.Action.call Board.remove_note { Board.workspace = yuka; note_id = "YUK-1" });
  (match settle (Yuka.Action.call Board.remove_note { Board.workspace = yuka; note_id = note.id }) with
  | Ok board -> Alcotest.(check bool) "removed" false (List.exists (fun (item : Board.item) -> item.id = note.id) board)
  | Error message -> Alcotest.failf "remove_note failed: %s" message);
  for index = 1 to Board.note_limit do
    match settle (Yuka.Action.call Board.add_note { Board.workspace = yuka; text = "Note " ^ Int.to_string index }) with
    | Ok _ -> ()
    | Error message -> Alcotest.failf "note %d: %s" index message
  done;
  rejected "one note over the limit" (Yuka.Action.call Board.add_note { Board.workspace = yuka; text = "One more" });
  let before = Store.board yuka in
  match settle (Yuka.Action.call Board.shuffle yuka) with
  | Ok board ->
      Alcotest.(check int) "the same items" (List.length before) (List.length board);
      Alcotest.(check bool) "new positions" true (board <> before);
      List.iter
        (fun (item : Board.item) -> if not (Board.inside ~x:item.x ~y:item.y) then Alcotest.failf "%s is outside the board" item.id)
        board
  | Error message -> Alcotest.failf "shuffle failed: %s" message

let live_answers () =
  let html = get "/" in
  has html {|data-yuka-answer="l:issues {&quot;workspace&quot;:&quot;Yuka&quot;,&quot;view&quot;:&quot;All&quot;}">{"ok":[[{"id":"YUK-|};
  has html {|data-yuka-answer="l:csrf">{"ok":"|};
  has html "<a class=\"row-title\" href=\"/issue/YUK-1\">";
  let html = get "/issue/YUK-2" in
  has html {|data-yuka-answer="l:issue &quot;YUK-2&quot;">|};
  lacks (get "/about") "l:csrf"

let live_publish () =
  let out = ref [] in
  let connection =
    let pending = ref [ {|{"t":"hello","v":1,"csrf":""}|}; {|{"t":"sub","id":1,"topic":"issues","key":{"workspace":"Yuka","view":"All"}}|};
                        {|{"t":"sub","id":2,"topic":"issues","key":{"workspace":"Yuka","view":"Mine"}}|}; {|{"t":"sub","id":3,"topic":"issue","key":"YUK-5"}|};
                        {|{"t":"sub","id":4,"topic":"issues","key":{"workspace":"Stress","view":"All"}}|} ] in
    Yuka.Server.Live.connection
      ~send:(fun frame -> out := frame :: !out; Yuka.Async.return ())
      ~receive:(fun () ->
        match !pending with
        | frame :: rest ->
            pending := rest;
            Yuka.Async.return (Some frame)
        | [] -> fst3 (Yuka.Async.make ()))
      ~close:(fun _ -> Yuka.Async.return ())
  in
  let _ =
    Yuka.Server.Testing.live_run ~sleep:(fun _ -> fst3 (Yuka.Async.make ()))
      (Yuka.Server.Testing.request ~session:"s" ())
      ~verify_csrf:(fun _ -> Yuka.Async.return true) ~token:(fun () -> Some "t") connection
  in
  out := [];
  (match
     settle
       (Yuka.Action.call Actions.update_issue
          { Actions.id = "YUK-5"; status = Some Model.Issue.Canceled; priority = None })
   with
  | Ok _ -> ()
  | Error message -> Alcotest.failf "update failed: %s" message);
  let patch_ids () =
    List.sort compare
      (List.filter_map
         (fun frame ->
           match Yojson_like.id frame with Some id when Model.Issue.contains ~sub:{|"t":"patch"|} frame -> Some id | _ -> None)
         !out)
  in
  let ids = patch_ids () in
  Alcotest.(check (list int)) "published to both views and the issue, as patches" [ 1; 2; 3 ] ids;
  Alcotest.(check bool) "the new status" true
    (List.exists (fun frame -> Yojson_like.id frame = Some 3 && Model.Issue.contains ~sub:"Canceled" frame) !out);
  out := [];
  (match
     settle
       (Yuka.Action.call Actions.update_issue
          { Actions.id = "STR-5"; status = Some Model.Issue.Canceled; priority = None })
   with
  | Ok _ -> ()
  | Error message -> Alcotest.failf "update failed: %s" message);
  Alcotest.(check (list int)) "a stress change goes to the stress list only" [ 4 ] (patch_ids ())

let markdown_page () =
  let html = get "/issue/YUK-1" in
  has html {|<div class="issue-description markdown"><p>A hole inside an <code>each</code> item|};
  has html "<h3>Steps</h3><ol><li>Open the issue list.</li>";
  has html "<strong>first hole</strong>";
  has html "<blockquote><p>The client looks";
  has html {|<a href="https://github.com/davesnx/yuka/blob/main/docs/islands.md" rel="nofollow noopener">hydration notes</a>|};
  has html {|<pre class="code-block" tabindex="0" data-language="ocaml"><code><span style="--c0:|};
  lacks html "code-style";
  has html {|<code>print_hole</code> skips the closing marker when the item is <strong>empty</strong>|};
  has html {|["code",{},"print_hole"]|};
  let html = get "/issue/YUK-19" in
  has html {|<div class="table-scroll"><table><thead><tr><th style="text-align:left">Page</th>|};
  has html {|<td style="text-align:right">82 ms</td>|};
  has html "<hr>";
  has html {|data-language="sh"|};
  let html = get "/issue/YUK-25" in
  has html {|<li class="task"><input type="checkbox" disabled="" checked=""> Collect the changes|};
  let html = get "/issue/YUK-2" in
  has html {|<pre class="code-block" tabindex="0" data-language="css"><code><span style="--c0:|};
  let issue = Option.get (Store.find "YUK-1") in
  let rendered = Markdown.render issue.description in
  Alcotest.(check bool) "markup survives the codec" true
    (Yuka.Codec.decode (Yuka.Codec.list Markup.node_codec) (Yuka.Codec.encode (Yuka.Codec.list Markup.node_codec) rendered) = Ok rendered)

let rec highlighted (node : Markup.node) =
  match node with
  | Element { tag = "pre"; attributes; children = [ Element { children; _ } ] } when List.mem_assoc "data-language" attributes ->
      List.exists (function Markup.Element { tag = "span"; _ } -> true | _ -> false) children
  | Element { children; _ } -> List.for_all highlighted children
  | Text _ -> true

let seed_code_is_highlighted () =
  let sources =
    List.map (fun (issue : Model.Issue.t) -> issue.description) (Store.seed @ Stress.issues ~users:(Array.of_list Store.users))
    @ Array.to_list (Array.map (fun (language, code) -> Printf.sprintf "```%s\n%s\n```" language code) Stress.snippets)
  in
  List.iter
    (fun source -> if not (List.for_all highlighted (Markdown.render source)) then Alcotest.failf "a code block is not highlighted in@.%s" source)
    sources;
  Alcotest.(check bool) "an unknown language is plain text" true
    (Markdown.render "```cobol\nDISPLAY 'HI'.\n```"
    = [ Element { tag = "pre"; attributes = [ ("class", "code-block"); ("tabindex", "0"); ("data-language", "cobol") ]; children = [ Element { tag = "code"; attributes = []; children = [ Text "DISPLAY 'HI'." ] } ] } ])

let hostile =
  String.concat "\n"
    [
      "<script>alert('block')</script>";
      "";
      "Inline <img src=\"x\" onerror=\"alert('inline')\"> html and <b onclick=alert(1)>bold</b>.";
      "";
      "[js](javascript:alert('link')) [upper](JAVASCRIPT:alert(2)) [tab](java&#9;script:alert(3)) [data](data:text/html,<b>x</b>) <javascript:alert(4)>";
      "";
      "[web](https://example.com/a?b=1) [page](/w/stress) [mail](mailto:team@example.com) [anchor](#steps)";
      "";
      "```html";
      "<script>alert('code')</script>";
      "```";
    ]

let unsafe_markdown html =
  List.iter (lacks html)
    [ "<script>alert"; "<img src=\"x\""; "<b onclick"; {|href="java|}; {|href="JAVA|}; {|href="data|}; {|"href":"java|}; {|"href":"JAVA|}; {|"href":"data|} ];
  has html "<p>js upper tab data javascript:alert(4)</p>";
  has html "&lt;b onclick=alert(1)&gt;bold&lt;/b&gt;";
  has html {|<a href="https://example.com/a?b=1" rel="nofollow noopener">web</a>|};
  has html {|<a href="/w/stress" rel="nofollow noopener">page</a>|};
  has html {|<a href="mailto:team@example.com" rel="nofollow noopener">mail</a>|};
  has html {|<a href="#steps" rel="nofollow noopener">anchor</a>|};
  has html {|<pre class="code-block" tabindex="0" data-language="html"><code>&lt;script&gt;alert('code')&lt;/script&gt;</code></pre>|}

let markdown_safety () =
  let created =
    match
      settle
        (Yuka.Action.call Actions.create_issue
           { Actions.workspace = Model.Workspace.Yuka; title = "Hostile markdown"; description = hostile; status = Model.Issue.Todo; priority = Model.Issue.Low })
    with
    | Ok (Ok (issue : Model.Issue.t)) -> issue
    | _ -> Alcotest.fail "create failed"
  in
  let page = "/issue/" ^ created.id in
  let html = get page in
  unsafe_markdown html;
  Alcotest.(check int) "raw HTML shown as text in the description" 1 (count html {|&lt;img src="x" onerror="alert('inline')"&gt;|});
  let status, _, answer =
    call ~meth:`POST ~headers:[ ("Content-Type", "application/json"); ("Origin", "http://demo.test"); ("Host", "demo.test") ]
      ~body:(Yuka.Json.to_string (`Assoc [ ("issue_id", `String created.id); ("body", `String hostile) ])) "/_yuka/action/demo_shared.Comment.add"
  in
  Alcotest.(check int) "comment status" 200 status;
  List.iter (lacks answer) [ {|"href":"java|}; {|"href":"JAVA|}; {|"href":"data|}; "<script" ];
  has answer {|["a",{"href":"https://example.com/a?b=1","rel":"nofollow noopener"},"web"]|};
  let html = get page in
  unsafe_markdown html;
  Alcotest.(check int) "raw HTML shown as text in the description and the comment" 2 (count html {|&lt;img src="x" onerror="alert('inline')"&gt;|})

let code_style_transpose () =
  let check = Alcotest.(check (option (list (list int)))) in
  check "rows of the same length" (Some [ [ 1; 3 ]; [ 2; 4 ] ]) (Code_style.transpose [ [ 1; 2 ]; [ 3; 4 ] ]);
  check "a later row is shorter" None (Code_style.transpose [ [ 1; 2 ]; [ 3 ] ]);
  check "a later row is longer" None (Code_style.transpose [ [ 1 ]; [ 3; 4 ] ]);
  check "no rows" (Some []) (Code_style.transpose []);
  check "empty rows" (Some []) (Code_style.transpose [ []; [] ])

let region_of_host () =
  Alcotest.(check (option string)) "neon" (Some "eu-central-1, aws") (Store.region_of_host "ep-name-123456.eu-central-1.aws.neon.tech");
  Alcotest.(check (option string)) "neon with a cell" (Some "us-east-1, aws")
    (Store.region_of_host "ep-name-123456.c-2.us-east-1.aws.neon.tech");
  Alcotest.(check (option string)) "other host" None (Store.region_of_host "db.example.com")

let () =
  Handlers.register ();
  Alcotest.run "demo"
    [
      ( "pages",
        [
          Alcotest.test_case "index" `Quick index;
          Alcotest.test_case "my issues" `Quick my_issues;
          Alcotest.test_case "issue page" `Quick issue_page;
          Alcotest.test_case "streaming order" `Quick streaming;
          Alcotest.test_case "navigation" `Quick navigation;
          Alcotest.test_case "not found" `Quick not_found;
          Alcotest.test_case "header" `Quick header_links;
          Alcotest.test_case "stress workspace list" `Quick stress_list;
          Alcotest.test_case "stress issue page" `Quick stress_issue;
          Alcotest.test_case "insights" `Quick insights;
          Alcotest.test_case "report" `Quick report;
          Alcotest.test_case "settings" `Quick settings;
          Alcotest.test_case "canvas" `Quick canvas;
          Alcotest.test_case "about has no JavaScript" `Quick about;
          Alcotest.test_case "redirect, 405, HEAD, endpoint, assets" `Quick rules;
          Alcotest.test_case "prerendered /about, GET and HEAD, sitemap.xml" `Quick prerendered;
          Alcotest.test_case "the new issue form posts with no JavaScript" `Quick form_post;
          Alcotest.test_case "action route" `Quick action_route;
          Alcotest.test_case "markdown in the issue page" `Quick markdown_page;
          Alcotest.test_case "markdown keeps out HTML and unsafe links" `Quick markdown_safety;
          Alcotest.test_case "code in the seed data is highlighted" `Quick seed_code_is_highlighted;
          Alcotest.test_case "code style transpose refuses rows of different lengths" `Quick code_style_transpose;
        ] );
      ( "actions",
        [
          Alcotest.test_case "store through actions" `Quick actions;
          Alcotest.test_case "hidden comments through the range query" `Quick comment_range;
          Alcotest.test_case "workspaces are kept apart" `Quick stress_actions;
          Alcotest.test_case "board moves, notes and shuffle" `Quick board_actions;
        ] );
      ("store", [ Alcotest.test_case "region of a database host" `Quick region_of_host ]);
      ( "live",
        [
          Alcotest.test_case "pages embed the live state and a token" `Quick live_answers;
          Alcotest.test_case "update_issue publishes to both views and the issue" `Quick live_publish;
        ] );
    ]
