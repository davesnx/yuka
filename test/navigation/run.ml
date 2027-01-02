open Yuka

type m

external import : string -> m runtime_promise = "import"
external router : m -> runtime_router = "router" [@@mel.get]

let runtime_registry entries =
  runtime_registry ~navigation:(fun () -> runtime_promise_map router (import "yuka/navigation.js")) entries

let check = Cases.check

let setup : string -> unit =
  [%mel.raw
    {|function (html) {
  const { JSDOM, VirtualConsole } = require("jsdom");
  (globalThis.__added || []).forEach(function (l) { l[0].removeEventListener(l[1], l[2], l[3]); });
  const added = globalThis.__added = [];
  const log = globalThis.__log = [];
  globalThis.__calls = [];
  globalThis.__ignoreAbort = false;
  globalThis.__failSync = false;
  globalThis.__now = 1000000;
  globalThis.__scrollThrows = false;
  Date.now = function () { return globalThis.__now; };
  const vc = new VirtualConsole();
  vc.on("jsdomError", function (e) {
    log.push(e.message.indexOf("navigation") >= 0 ? "assign" : "jsdom:" + e.message);
  });
  const dom = new JSDOM("<!doctype html><html><head><title>start</title></head><body>" + html + "</body></html>", { url: "http://localhost/start?x=1", virtualConsole: vc });
  const w = dom.window;
  [w, w.document].forEach(function (t) {
    const add = t.addEventListener;
    t.addEventListener = function (name, f, options) {
      added.push([this, name, f, options]);
      return add.apply(this, arguments);
    };
  });
  globalThis.window = w;
  globalThis.document = w.document;
  Object.defineProperty(w, "scrollY", { value: 0, writable: true, configurable: true });
  w.scrollTo = function (x, y) { if (globalThis.__scrollThrows) throw new Error("scroll failed"); log.push("scroll:" + y); };
  w.Element.prototype.scrollIntoView = function () { log.push("into:" + this.id); };
  globalThis.fetch = function (url, init) {
    if (globalThis.__failSync) throw new Error("sync");
    const call = { url: url, init: init };
    globalThis.__calls.push(call);
    return new Promise(function (res, rej) {
      call.resolve = function (text, finalUrl, status, type, extra, body) {
        res({
          url: finalUrl,
          status: status,
          body: body,
          headers: { get: function (n) { n = n.toLowerCase(); return n === "content-type" ? type : (extra && n in extra ? extra[n] : null); } },
          text: function () { return Promise.resolve(text); },
        });
      };
      call.reject = rej;
      init.signal.addEventListener("abort", function () {
        if (!globalThis.__ignoreAbort) rej(new Error("aborted"));
      });
    });
  };
}|}]

let log : string -> unit = [%mel.raw "function (s) { globalThis.__log.push(s) }"]
let log_read : unit -> string = [%mel.raw "function () { return globalThis.__log.join('|') }"]
let log_g : unit -> string =
  [%mel.raw "function () { return globalThis.__log.filter(function (s) { return s.startsWith('g') }).join('|') }"]

let log_clear : unit -> unit = [%mel.raw "function () { globalThis.__log.length = 0 }"]
let calls : unit -> int = [%mel.raw "function () { return globalThis.__calls.length }"]
let call_url : int -> string = [%mel.raw "function (i) { return globalThis.__calls[i].url }"]

let call_header : int -> string =
  [%mel.raw "function (i) { return String(globalThis.__calls[i].init.headers['Yuka-Navigate']) }"]

let call_aborted : int -> bool =
  [%mel.raw "function (i) { return globalThis.__calls[i].init.signal.aborted }"]

let resolve_with : int -> string -> string -> int -> string -> unit =
  [%mel.raw "function (i, text, url, status, type) { globalThis.__calls[i].resolve(text, url || undefined, status, type) }"]

let resolve_call i text url = resolve_with i text url 200 "text/html; charset=utf-8"

let resolve_headers : int -> string -> int -> (string * string) array -> unit =
  [%mel.raw
    {|function (i, text, status, pairs) {
  const extra = {};
  pairs.forEach(function (p) { extra[p[0]] = p[1]; });
  globalThis.__calls[i].resolve(text, undefined, status, "text/html; charset=utf-8", extra);
}|}]

let count_listeners : unit -> unit =
  [%mel.raw
    {|function () {
  const counts = globalThis.__listeners = { click: 0, popstate: 0, pointermove: 0 };
  const live = globalThis.__moves = new Set();
  const wrap = function (target) {
    const add = target.addEventListener, remove = target.removeEventListener;
    target.addEventListener = function (name) {
      if (name in counts) counts[name]++;
      if (name === "pointermove") live.add(arguments[1]);
      return add.apply(this, arguments);
    };
    target.removeEventListener = function (name) {
      if (name === "pointermove") live.delete(arguments[1]);
      return remove.apply(this, arguments);
    };
  };
  wrap(window);
  wrap(document);
}|}]

let listeners : unit -> string =
  [%mel.raw "function () { return globalThis.__listeners.click + ',' + globalThis.__listeners.popstate }"]

let move_listeners : unit -> string =
  [%mel.raw "function () { return globalThis.__listeners.pointermove + ',' + globalThis.__moves.size }"]

let reject_call : int -> unit =
  [%mel.raw "function (i) { globalThis.__calls[i].reject(new Error('down')) }"]

let ignore_abort : unit -> unit = [%mel.raw "function () { globalThis.__ignoreAbort = true }"]
let fail_sync : unit -> unit = [%mel.raw "function () { globalThis.__failSync = true }"]

let click : string -> string -> bool =
  [%mel.raw
    {|function (sel, flags) {
  const el = document.querySelector(sel);
  const ev = new window.MouseEvent("click", {
    bubbles: true, cancelable: true,
    button: flags.indexOf("middle") >= 0 ? 1 : 0,
    ctrlKey: flags.indexOf("ctrl") >= 0, metaKey: flags.indexOf("meta") >= 0,
    shiftKey: flags.indexOf("shift") >= 0, altKey: flags.indexOf("alt") >= 0,
  });
  el.dispatchEvent(ev);
  return ev.defaultPrevented;
}|}]

let prevent_on : string -> unit =
  [%mel.raw
    "function (sel) { document.querySelector(sel).addEventListener('click', function (e) { e.preventDefault() }) }"]

let location_ : unit -> string =
  [%mel.raw "function () { return window.location.pathname + window.location.search + window.location.hash }"]

let body_html : unit -> string =
  [%mel.raw
    {|function () { const b = document.body.cloneNode(true), r = b.querySelector("#yuka-announcer"); if (r) r.remove(); return b.innerHTML }|}]
let title : unit -> string = [%mel.raw "function () { return document.title }"]
let history_length : unit -> int = [%mel.raw "function () { return window.history.length }"]
let go_back : unit -> unit = [%mel.raw "function () { window.history.back() }"]
let go_forward : unit -> unit = [%mel.raw "function () { window.history.forward() }"]

let on_popstate : (unit -> unit) -> unit =
  [%mel.raw "function (f) { window.addEventListener('popstate', function () { f() }, { once: true }) }"]
let set_scroll : float -> unit = [%mel.raw "function (y) { window.scrollY = y }"]

let set_timeout : (unit -> unit) -> int -> unit =
  [%mel.raw "function (f, ms) { setTimeout(f, ms) }"]

let fail_hook : (exn -> unit) ref = ref raise

let tick f =
  set_timeout
    (fun () -> try f () with e -> !fail_hook e)
    5

let back f =
  on_popstate (fun () -> tick f);
  go_back ()

let forward f =
  on_popstate (fun () -> tick f);
  go_forward ()

let rec until name cond f n =
  tick (fun () -> if cond () then f () else if n = 0 then check name "true" "false" else until name cond f (n - 1))

let ints = string_of_int
let bools = string_of_bool
let page body = "<main>" ^ body ^ "</main>"
let doc title body = "<!doctype html><html><head><title>" ^ title ^ "</title></head><body>" ^ body ^ "</body></html>"
let plain_start () = render ~islands:(runtime_registry []) ()

let navigate_before_start finish =
  setup "";
  Browser.navigate "/early";
  check "falls back to a page load" "assign" (log_read ());
  check "no fetch" "0" (ints (calls ()));
  finish ()

let click_fetches finish =
  setup (page {|<a id="l" href="/issue/1"><span id="in">go</span></a>|});
  plain_start ();
  check "click on a child is intercepted" "true" (bools (click "#in" ""));
  check "one fetch" "1" (ints (calls ()));
  check "fetched url" "http://localhost/issue/1" (call_url 0);
  check "header" "-" (call_header 0);
  check "not pushed before the page loaded" "/start?x=1" (location_ ());
  check "body unchanged while loading, the link pending" (page {|<a id="l" href="/issue/1" data-yuka-pending=""><span id="in">go</span></a>|}) (body_html ());
  resolve_call 0 (doc "Issue 1" (page "<p>one</p>")) "";
  tick (fun () ->
      check "body swapped" (page "<p>one</p>") (body_html ());
      check "title" "Issue 1" (title ());
      check "pushed" "/issue/1" (location_ ());
      finish ())

let add_base : string -> unit =
  [%mel.raw
    {|function (b) { const m = document.createElement("meta"); m.name = "yuka-base"; m.content = b; document.head.appendChild(m) }|}]

let base_scope finish =
  setup (page {|<a id="out" href="/other">out</a><a id="near" href="/apple">near</a><a id="root" href="/app">root</a><a id="in" href="/app/issue/1?q=1">in</a>|});
  add_base "/app";
  plain_start ();
  check "a link outside the base is not intercepted" "false" (bools (click "#out" ""));
  check "a longer first segment is outside" "false" (bools (click "#near" ""));
  check "no fetch for them" "0" (ints (calls ()));
  check "the base itself is intercepted" "true" (bools (click "#root" ""));
  check "fetched the base" "http://localhost/app" (call_url 0);
  check "a link under the base is intercepted" "true" (bools (click "#in" ""));
  check "fetched under the base" "http://localhost/app/issue/1?q=1" (call_url 1);
  Browser.prefetch "/other";
  check "Browser.prefetch outside the base fetches nothing" "2" (ints (calls ()));
  Browser.navigate "/apple";
  check "Browser.navigate outside the base is a page load" "assign" (log_read ());
  check "with no fetch" "2" (ints (calls ()));
  log_clear ();
  Browser.prefetch "/app/issue/2";
  check "Browser.prefetch under the base fetches" "/app/issue/2" (call_url 2);
  resolve_call 1 (doc "Away" (page "<p>away</p>")) "http://localhost/other";
  tick (fun () ->
      check "a redirect out of the base is a page load" "assign" (List.hd (String.split_on_char '|' (log_read ())));
      check "and shows nothing of the answer" "false" (bools (String.equal (body_html ()) (page "<p>away</p>")));
      finish ())

let not_intercepted finish =
  let cases =
    [
      ("ctrl", {|<a id="l" href="/a">x</a>|}, "ctrl");
      ("meta", {|<a id="l" href="/a">x</a>|}, "meta");
      ("shift", {|<a id="l" href="/a">x</a>|}, "shift");
      ("alt", {|<a id="l" href="/a">x</a>|}, "alt");
      ("middle button", {|<a id="l" href="/a">x</a>|}, "middle");
      ("target blank", {|<a id="l" href="/a" target="_blank">x</a>|}, "");
      ("download", {|<a id="l" href="/a" download>x</a>|}, "");
      ("data-yuka-reload", {|<a id="l" href="/a" data-yuka-reload>x</a>|}, "");
      ("other origin", {|<a id="l" href="http://example.com/a">x</a>|}, "");
      ("other protocol", {|<a id="l" href="mailto:a@b.c">x</a>|}, "");
      ("fragment only", {|<a id="l" href="#top">x</a>|}, "");
      ("same page with fragment", {|<a id="l" href="/start?x=1#sec">x</a>|}, "");
    ]
  in
  List.iter
    (fun (name, link, flags) ->
      setup (page link);
      plain_start ();
      let prevented = click "#l" flags in
      check (name ^ ": not prevented") "false" (bools prevented);
      check (name ^ ": no fetch") "0" (ints (calls ())))
    cases;
  setup (page {|<a id="l" href="/a">x</a><button id="b">b</button><a id="n">no href</a>|});
  plain_start ();
  prevent_on "#l";
  ignore (click "#l" "");
  check "already prevented: no fetch" "0" (ints (calls ()));
  ignore (click "#b" "");
  ignore (click "#n" "");
  check "not links: no fetch" "0" (ints (calls ()));
  setup (page {|<a id="l" href="/start?x=2#sec">x</a><a id="m" href="/a" target="_self">y</a>|});
  plain_start ();
  check "other query with fragment is intercepted" "true" (bools (click "#l" ""));
  check "target _self is intercepted" "true" (bools (click "#m" ""));
  finish ()

let probe_runs = State.make 0

let probe_entry =
  runtime_entry ~name:"Probe" (fun json ->
      Result.map
        (fun n () ->
          Effect.after (fun () ->
              log ("g" ^ ints (State.get probe_runs) ^ "/" ^ ints n));
          element "span" [] [ text "p" ])
        (Codec.decode Codec.int json))

let island n =
  {|<yuka-island data-name="Probe" data-id="i1" style="display:contents"><span>p</span></yuka-island><script type="application/json" data-yuka-props="i1">|}
  ^ ints n ^ "</script>"

let stop_then_start finish =
  State.set probe_runs 0;
  setup (page ({|<a id="l" href="/two">x</a>|} ^ island 1));
  render ~islands:(runtime_registry [ probe_entry ]) ();
  check "first island started" "g0/1" (log_g ());
  ignore (click "#l" "");
  resolve_call 0 (doc "Two" (page (island 2))) "";
  tick (fun () ->
      check "new island started once" "g0/1|g0/2" (log_g ());
      State.set probe_runs 1;
      check "old island stopped" "g0/1|g0/2|g1/2" (log_g ());
      finish ())

let history_and_popstate finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  let start_length = history_length () in
  ignore (click "#a" "");
  resolve_call 0 (doc "A" (page {|<a id="b" href="/b">b</a>|})) "";
  tick (fun () ->
      check "at a" "/a" (location_ ());
      check "one entry added" (ints (start_length + 1)) (ints (history_length ()));
      ignore (click "#b" "");
      resolve_call 1 (doc "B" (page "<p>bee</p>")) "";
      tick (fun () ->
          check "at b" "/b" (location_ ());
          check "two entries added" (ints (start_length + 2)) (ints (history_length ()));
          back (fun () ->
              check "back fetches a" "3" (ints (calls ()));
              check "relative url" "/a" (call_url 2);
              check "header on back" "-" (call_header 2);
              check "location is a" "/a" (location_ ());
              resolve_call 2 (doc "A again" (page "<p>ay</p>")) "";
              tick (fun () ->
                  check "body of a" (page "<p>ay</p>") (body_html ());
                  check "title of a" "A again" (title ());
                  check "no push on popstate" (ints (start_length + 2)) (ints (history_length ()));
                  forward (fun () ->
                      check "forward fetches b" "/b" (call_url 3);
                      resolve_call 3 (doc "B" (page "<p>bee</p>")) "";
                      tick (fun () ->
                          check "body of b" (page "<p>bee</p>") (body_html ());
                          check "still no push" (ints (start_length + 2)) (ints (history_length ()));
                          finish ()))))))

let scrolling finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  set_scroll 300.;
  ignore (click "#a" "");
  resolve_call 0 (doc "A" (page {|<a id="b" href="/b">b</a>|})) "";
  tick (fun () ->
      check "top on new page" "scroll:0" (log_read ());
      set_scroll 50.;
      ignore (click "#b" "");
      resolve_call 1 (doc "B" (page "b")) "";
      tick (fun () ->
          log_clear ();
          back (fun () ->
              resolve_call 2 (doc "A" (page "a")) "";
              tick (fun () ->
                  check "restored on back" "scroll:50" (log_read ());
                  log_clear ();
                  back (fun () ->
                      resolve_call 3 (doc "S" (page "s")) "";
                      tick (fun () ->
                          check "restored on second back" "scroll:300" (log_read ());
                          finish ()))))))

let scrolling_container finish =
  setup {|<div id="scroller" style="overflow-y:auto"><yuka-outlet data-k="L0"><a id="a" href="/a">a</a></yuka-outlet></div>|};
  plain_start ();
  let set_container_scroll : float -> unit =
    [%mel.raw "function (y) { document.getElementById('scroller').scrollTop = y }"]
  in
  let get_container_scroll : unit -> float =
    [%mel.raw "function () { return document.getElementById('scroller').scrollTop }"]
  in
  set_container_scroll 300.;
  ignore (click "#a" "");
  resolve_headers 0 {|<a id="b" href="/b">b</a>|} 200 [| ("yuka-outlet", "L0"); ("yuka-title", "A") |];
  tick (fun () ->
      check "container scrolled to top on new page" "0" (ints (int_of_float (get_container_scroll ())));
      set_container_scroll 50.;
      ignore (click "#b" "");
      resolve_headers 1 "<p>b</p>" 200 [| ("yuka-outlet", "L0"); ("yuka-title", "B") |];
      tick (fun () ->
          back (fun () ->
              resolve_headers 2 {|<a id="b" href="/b">b</a>|} 200 [| ("yuka-outlet", "L0"); ("yuka-title", "A") |];
              tick (fun () ->
                  check "container scroll restored on back" "50" (ints (int_of_float (get_container_scroll ())));
                  back (fun () ->
                      resolve_headers 3 {|<a id="a" href="/a">a</a>|} 200 [| ("yuka-outlet", "L0"); ("yuka-title", "S") |];
                      tick (fun () ->
                          check "container scroll restored on second back" "300" (ints (int_of_float (get_container_scroll ())));
                          finish ()))))))

let fragment_scroll finish =
  setup (page {|<a id="a" href="/a#sec">a</a>|});
  plain_start ();
  ignore (click "#a" "");
  resolve_call 0 (doc "A" (page {|<h2 id="sec">s</h2>|})) "";
  tick (fun () ->
      check "scrolls to the fragment" "into:sec" (log_read ());
      check "fragment in location" "/a#sec" (location_ ());
      finish ())

let malformed_fragment finish =
  setup (page {|<a id="a" href="/a#100%">a</a>|});
  plain_start ();
  ignore (click "#a" "");
  resolve_call 0 (doc "A" (page {|<h2 id="100%">s</h2><a id="b" href="/b#%E0%A4%A">b</a>|})) "";
  tick (fun () ->
      check "scrolls to the undecoded fragment" "into:100%" (log_read ());
      check "fragment in location" "/a#100%" (location_ ());
      log_clear ();
      ignore (click "#b" "");
      resolve_call 1 (doc "B" (page {|<p id="b">b</p>|})) "";
      tick (fun () ->
          check "no element: scrolls to the top" "scroll:0" (log_read ());
          check "page shown" (page {|<p id="b">b</p>|}) (body_html ());
          finish ()))

let superseded finish =
  setup (page {|<a id="a" href="/a">a</a><a id="b" href="/b">b</a>|});
  plain_start ();
  ignore (click "#a" "");
  ignore (click "#b" "");
  check "two fetches" "2" (ints (calls ()));
  check "first aborted" "true" (bools (call_aborted 0));
  check "second not aborted" "false" (bools (call_aborted 1));
  resolve_call 0 (doc "A" (page "<p>aaa</p>")) "";
  resolve_call 1 (doc "B" (page "<p>bbb</p>")) "";
  tick (fun () ->
      check "only the second page" (page "<p>bbb</p>") (body_html ());
      check "location" "/b" (location_ ());
      finish ())

let superseded_late_response finish =
  setup (page {|<a id="a" href="/a">a</a><a id="b" href="/b">b</a>|});
  ignore_abort ();
  plain_start ();
  ignore (click "#a" "");
  ignore (click "#b" "");
  resolve_call 1 (doc "B" (page "<p>bbb</p>")) "";
  tick (fun () ->
      resolve_call 0 (doc "A" (page "<p>aaa</p>")) "";
      tick (fun () ->
          check "late response of an aborted request is dropped" (page "<p>bbb</p>") (body_html ());
          check "location" "/b" (location_ ());
          finish ()))

let failure_falls_back finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  let before = body_html () in
  ignore (click "#a" "");
  reject_call 0;
  tick (fun () ->
      check "full page load" "assign" (log_read ());
      check "body kept" before (body_html ());
      check "not pushed" "/start?x=1" (location_ ());
      finish ())

let navigating () = bools (State.peek Browser.navigating)

let navigating_flag finish =
  setup (page {|<a id="a" href="/a">a</a><a id="b" href="/b">b</a>|});
  plain_start ();
  check "not navigating at start" "false" (navigating ());
  ignore (click "#a" "");
  check "navigating while the page loads" "true" (navigating ());
  ignore (click "#b" "");
  check "a newer navigation keeps it" "true" (navigating ());
  resolve_call 1 (doc "B" (page {|<a id="c" href="/c">c</a><a id="d" href="/d">d</a>|})) "";
  tick (fun () ->
      check "not navigating once the page is shown" "false" (navigating ());
      log_clear ();
      ignore (click "#c" "");
      check "navigating again" "true" (navigating ());
      reject_call 2;
      tick (fun () ->
          check "a failed request is a full load" "assign" (log_read ());
          check "not navigating after the failure" "false" (navigating ());
          ignore (click "#d" "");
          check "navigating before stop" "true" (navigating ());
          stop ();
          check "not navigating after stop" "false" (navigating ());
          finish ()))

let rt_find segments query =
  match segments with
  | [ "start" ] -> Some (`Start (String.concat "," (Yuka.Router.search query "x")))
  | [ "two" ] -> Some `Two
  | _ -> None

let rt_show = function Some (`Start x) -> "start " ^ x | Some `Two -> "two" | None -> "none"

let in_flight () =
  match State.peek Browser.navigation with
  | None -> "none"
  | Some { url; from; kind } ->
      url ^ " from " ^ from ^ " "
      ^ (match kind with `Push -> "push" | `Replace -> "replace" | `Traverse -> "traverse" | `Reload -> "reload")

let navigation_in_flight finish =
  setup (page {|<a id="two" href="/two">two</a>|});
  plain_start ();
  let pending = Yuka.runtime_route_pending rt_find in
  check "no navigation at start" "none" (in_flight ());
  check "no pending route at start" "none" (rt_show (State.peek pending));
  ignore (click "#two" "");
  check "a link click is a push to its path" "/two from /start?x=1 push" (in_flight ());
  check "Routes.pending gives the typed target" "two" (rt_show (State.peek pending));
  resolve_call 0 (doc "Two" (page {|<a id="r" href="/start#f" data-yuka-replace>r</a>|})) "";
  tick (fun () ->
      check "cleared once the page is shown" "none" (in_flight ());
      check "no pending route once the page is shown" "none" (rt_show (State.peek pending));
      ignore (click "#r" "");
      check "a data-yuka-replace link is a replace, the fragment is left out" "/start from /two replace" (in_flight ());
      Browser.navigate "/start?x=7";
      check "Browser.navigate is a push" "/start?x=7 from /two push" (in_flight ());
      tick (fun () ->
          check "Routes.pending decodes the query" "start 7" (rt_show (State.peek pending));
          Browser.navigate ~replace:true "nowhere";
          check "a newer navigation replaces the value, a relative URL is resolved" "/nowhere from /two replace"
            (in_flight ());
          check "an unknown target has no route" "none" (rt_show (State.peek pending));
          Browser.navigate "/two";
          check "a navigation to the URL shown is a replace" "/two from /two replace" (in_flight ());
          resolve_call 4 (doc "Two" (page "two")) "";
          tick (fun () ->
              Browser.refresh ();
              check "Browser.refresh is a reload of the URL shown" "/two from /two reload" (in_flight ());
              resolve_call 5 (doc "Two" (page "two")) "";
              tick (fun () ->
                  check "cleared after the refresh" "none" (in_flight ());
                  back (fun () ->
                      check "Back is a traverse" "/start?x=1 from /two traverse" (in_flight ());
                      check "Routes.pending on Back" "start 1" (rt_show (State.peek pending));
                      stop ();
                      check "cleared by stop" "none" (in_flight ());
                      finish ())))))

let unload_prevented : unit -> bool =
  [%mel.raw
    "function () { const e = new window.Event('beforeunload', { cancelable: true }); window.dispatchEvent(e); return e.defaultPrevented }"]

let answer_confirm : bool -> unit =
  [%mel.raw "function (answer) { window.confirm = function (m) { globalThis.__log.push('confirm:' + m); return answer } }"]

let block_leaving finish =
  setup (page {|<a id="two" href="/two?a=1#f">two</a>|});
  plain_start ();
  check "no block: unload not prevented" "false" (bools (unload_prevented ()));
  let asked = ref [] in
  let stay = ref true in
  let (), dispose =
    with_owner (fun () ->
        Browser.block (fun ~target ->
            asked := target :: !asked;
            !stay))
  in
  check "a block prevents unload" "true" (bools (unload_prevented ()));
  check "a refused click is still prevented" "true" (bools (click "#two" ""));
  Browser.navigate "/three";
  check "a refused click or navigate does not fetch" "0" (ints (calls ()));
  check "nothing in flight" "none" (in_flight ());
  check "the check gets the target" "/three,/two?a=1" (String.concat "," !asked);
  Browser.refresh ();
  check "refresh does not ask" "2" (ints (List.length !asked));
  stay := false;
  Browser.navigate "/three";
  check "an accepted navigation fetches" "/three" (call_url 1);
  let (), dispose_confirm =
    with_owner (fun () -> Browser.block (fun ~target:_ -> not (Browser.confirm "Leave?")))
  in
  answer_confirm false;
  log_clear ();
  Browser.navigate "/four";
  check "the confirm helper asks, cancel stays" "confirm:Leave?|2" (log_read () ^ "|" ^ ints (calls ()));
  answer_confirm true;
  Browser.navigate "/four";
  check "OK leaves" "3" (ints (calls ()));
  dispose ();
  check "one block left: unload still prevented" "true" (bools (unload_prevented ()));
  dispose_confirm ();
  check "all disposed: unload not prevented" "false" (bools (unload_prevented ()));
  check "a disposed check is not asked" "4" (ints (List.length !asked));
  ignore (click "#two" "");
  check "all disposed: a click navigates" "4" (ints (calls ()));
  finish ()

let sync_failure_falls_back finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  fail_sync ();
  ignore (click "#a" "");
  check "full page load" "assign" (log_read ());
  finish ()

let redirect finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  ignore (click "#a" "");
  resolve_call 0 (doc "Login" (page "<p>login</p>")) "http://localhost/login?next=%2Fa";
  tick (fun () ->
      check "history shows the final url" "/login?next=%2Fa" (location_ ());
      log_clear ();
      Browser.navigate "/b";
      resolve_call 1 (doc "Away" (page "x")) "http://example.com/b";
      tick (fun () ->
          check "cross-origin redirect: full page load" "assign" (log_read ());
          check "location kept" "/login?next=%2Fa" (location_ ());
          finish ()))

let navigate_api finish =
  setup (page "<p>old</p>");
  plain_start ();
  Browser.navigate "/x?q=1";
  check "fetch" "/x?q=1" (call_url 0);
  check "header" "-" (call_header 0);
  resolve_call 0 (doc "X" (page "<p>new</p>")) "";
  tick (fun () ->
      check "body" (page "<p>new</p>") (body_html ());
      check "location" "/x?q=1" (location_ ());
      finish ())

let start_twice finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  plain_start ();
  ignore (click "#a" "");
  resolve_call 0 (doc "A" (page "a")) "";
  tick (fun () ->
      back (fun () ->
          check "one fetch for the click and one for back" "2" (ints (calls ()));
          finish ()))

let browser_navigate finish =
  setup (page "<p>old</p>");
  plain_start ();
  Browser.navigate "/x";
  check "client navigation: fetch" "/x" (call_url 0);
  check "header" "-" (call_header 0);
  resolve_call 0 (doc "X" (page "<p>x</p>")) "";
  tick (fun () ->
      check "body" (page "<p>x</p>") (body_html ());
      Browser.navigate "/y";
      check "still client navigation after a navigation" "2" (ints (calls ()));
      check "no full load" "scroll:0" (log_read ());
      finish ())

let script_urls = [ " javascript:alert(1)"; "JavaScript:alert(1)"; "java\tscript:alert(1)"; "vbscript:x"; "data:text/html,x" ]

let navigate_refuses_scripts finish =
  setup (page "<p>old</p>");
  List.iter Browser.navigate script_urls;
  check "off: no page load" "" (log_read ());
  plain_start ();
  List.iter Browser.navigate script_urls;
  check "on: no fetch" "0" (ints (calls ()));
  check "on: no page load" "" (log_read ());
  Browser.navigate "/ok";
  check "a path still navigates" "/ok" (call_url 0);
  finish ()

let start_twice_listeners finish =
  setup (page "x");
  count_listeners ();
  plain_start ();
  let first = listeners () in
  plain_start ();
  let second = listeners () in
  check "second start adds no listener" first second;
  check "popstate once" "1" (List.nth (String.split_on_char ',' second) 1);
  finish ()

let mount_without_navigation finish =
  State.set probe_runs 0;
  setup (page ({|<a id="l" href="/two">x</a>|} ^ island 3));
  render ~islands:(runtime_registry [ probe_entry ]) ~navigation:false ();
  check "island started" "g0/3" (log_g ());
  check "click not intercepted" "false" (bools (click "#l" ""));
  check "no fetch" "0" (ints (calls ()));
  check "page not swapped" "/start?x=1" (location_ ());
  finish ()

let mount_with_navigation finish =
  State.set probe_runs 0;
  setup (page ({|<a id="l" href="/two">x</a>|} ^ island 4));
  render ~islands:(runtime_registry [ probe_entry ]) ();
  check "island started" "g0/4" (log_g ());
  check "click intercepted" "true" (bools (click "#l" ""));
  check "one fetch" "1" (ints (calls ()));
  finish ()

let popstate_to : string -> unit =
  [%mel.raw
    "function (url) { window.history.pushState(null, '', url); window.dispatchEvent(new window.PopStateEvent('popstate')) }"]

let unmount_stops_navigation finish =
  State.set probe_runs 0;
  setup (page ({|<a id="l" href="/two">x</a>|} ^ island 5));
  render ~islands:(runtime_registry [ probe_entry ]) ();
  check "island started" "g0/5" (log_g ());
  stop ();
  check "click not intercepted after stop" "false" (bools (click "#l" ""));
  popstate_to "/back";
  check "no fetch for a click or popstate" "0" (ints (calls ()));
  log_clear ();
  Browser.navigate "/x";
  check "Browser.navigate is a page load" "assign" (log_read ());
  check "still no fetch" "0" (ints (calls ()));
  State.set probe_runs 1;
  check "island stopped and not started again" "" (log_g ());
  finish ()

let unmount_cancels_in_flight finish =
  State.set probe_runs 0;
  setup (page ({|<a id="l" href="/two">x</a>|} ^ island 6));
  render ~islands:(runtime_registry [ probe_entry ]) ();
  ignore (click "#l" "");
  stop ();
  check "request aborted" "true" (bools (call_aborted 0));
  let before = body_html () in
  ignore_abort ();
  resolve_call 0 (doc "Two" (page (island 7))) "";
  tick (fun () ->
      check "body kept" before (body_html ());
      check "location kept" "/start?x=1" (location_ ());
      check "no island started after stop" "g0/6" (log_g ());
      finish ())

let mount_after_unmount finish =
  State.set probe_runs 0;
  setup (page ({|<a id="l" href="/two">x</a>|} ^ island 8));
  count_listeners ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  stop ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  check "island started twice" "g0/8|g0/8" (log_g ());
  check "click intercepted again" "true" (bools (click "#l" ""));
  check "one fetch for one click" "1" (ints (calls ()));
  popstate_to "/back";
  check "one fetch for one popstate" "2" (ints (calls ()));
  check "listeners added once per mount" "2,2" (listeners ());
  finish ()

let shown_in_place status finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  ignore (click "#a" "");
  resolve_with 0 (doc "Err" (page "<p>err</p>")) "" status "text/html";
  tick (fun () ->
      check "no full load" "scroll:0" (log_read ());
      check "page shown" (page "<p>err</p>") (body_html ());
      check "pushed" "/a" (location_ ());
      finish ())

let island_at id n =
  {|<yuka-island data-name="Probe" data-id="|} ^ id
  ^ {|" style="display:contents"><span>p</span></yuka-island><script type="application/json" data-yuka-props="|}
  ^ id ^ "\">" ^ ints n ^ "</script>"

let set_body : string -> unit = [%mel.raw "function (h) { document.body.innerHTML = h }"]
let set_head : string -> unit = [%mel.raw "function (h) { document.head.innerHTML = h }"]
let attr : string -> string -> string =
  [%mel.raw "function (sel, name) { const e = document.querySelector(sel); return e ? String(e.getAttribute(name)) : 'none' }"]

let outlet_page () =
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  (set_body
       ({|<nav><a id="home" href="/start" aria-current="page">home</a><a id="two" href="/two">two</a><a id="step" href="/x" aria-current="step">x</a><a id="twoloc" href="/two" aria-current="location">2</a></nav>|}
       ^ island_at "i1" 1
       ^ {|<yuka-island data-name="Probe" data-id="i9" data-start="interaction" style="display:contents"><a id="isl" href="/two">i</a></yuka-island><script type="application/json" data-yuka-props="i9">9</script>|}
       ^ {|<yuka-outlet data-k="L0" style="display:contents"><p id="old">old</p>|}
       ^ island_at "i2" 2 ^ "</yuka-outlet>"))

let partial finish =
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  check "both islands started" "g0/1|g0/2" (log_g ());
  ignore (click "#two" "");
  check "keys sent" "L0" (call_header 0);
  resolve_headers 0
    ({|<p id="new">new</p><a id="inner" href="/two">two</a>|} ^ island_at "L0-i1" 3)
    200
    [| ("yuka-outlet", "L0"); ("yuka-title", "Caf%C3%A9"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "outlet replaced" "none" (attr "#old" "id");
      check "new content" "new" (attr "#new" "id");
      check "layout kept" "/two" (attr "#two" "href");
      check "title" {js|Café|js} (title ());
      check "pushed" "/two" (location_ ());
      check "link of the new path marked" "page" (attr "#two" "aria-current");
      check "old mark removed" "null" (attr "#home" "aria-current");
      check "other value kept" "step" (attr "#step" "aria-current");
      check "links inside an island untouched" "null" (attr "#isl" "aria-current");
      check "another value on the new path is kept" "location" (attr "#twoloc" "aria-current");
      check "new island started, outer not again" "g0/1|g0/2|g0/3" (log_g ());
      log_clear ();
      State.set probe_runs 1;
      check "outer kept, inner stopped, new running" "g1/3|g1/1" (log_g ());
      finish ())

let apps = Action.query ~name:"apps" ~input:Codec.string ~output:Codec.string

let last_apps = ref None

let apps_entry =
  runtime_entry ~name:"Apps" (fun json ->
      Result.map
        (fun () () ->
          let r = Remote.make apps (fun () -> "x") in
          last_apps := Some r;
          element "b" [ Yuka.attr "id" "apps" ]
            [
              hole (fun () ->
                  text
                    (match State.get (Remote.state r) with
                    | Status.Ready { data; _ } -> "ready " ^ data
                    | Status.Loading _ -> "loading"
                    | Status.Failed _ -> "failed"
                    | Status.Idle -> "idle"));
            ])
        (Codec.decode Codec.unit json))

let apps_answer json = {|<script type="application/json" data-yuka-answer="r:apps &quot;x&quot;">|} ^ json ^ "</script>"

let text_of : string -> string =
  [%mel.raw "function (sel) { const e = document.querySelector(sel); return e ? e.textContent : 'none' }"]

let kept_remote_adopts_answer finish =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="two" href="/two">two</a><yuka-island data-name="Apps" data-id="i1" style="display:contents"><b id="apps">ready OLD</b></yuka-island>|}
    ^ apps_answer {|{"ok":"OLD"}|}
    ^ {|<script type="application/json" data-yuka-props="i1">null</script><yuka-outlet data-k="L0" style="display:contents"><p>one</p></yuka-outlet>|}
    );
  render ~islands:(runtime_registry [ apps_entry ]) ();
  let hydrated = text_of "#apps" in
  ignore (click "#two" "");
  resolve_headers 0
    ({|<p>two</p><yuka-island data-name="Apps" data-id="L0-i1" style="display:contents"><b id="apps">ready NEW</b></yuka-island>|}
    ^ apps_answer {|{"ok":"NEW"}|}
    ^ {|<script type="application/json" data-yuka-props="L0-i1">null</script>|})
    200
    [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "hydrated from the first answer" "ready OLD" hydrated;
      check "the kept island reads the navigation's answer" "ready NEW" (text_of "body > yuka-island #apps");
      check "the new island reads it too" "ready NEW" (text_of "yuka-outlet #apps");
      check "no fetch but the navigation" "1" (ints (calls ()));
      ignore (click "#two" "");
      resolve_headers 1
        ({|<p>three</p>|} ^ apps_answer {|{"error":{"kind":"server"}}|})
        200
        [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
      tick (fun () ->
          check "an error answer keeps the data" "ready NEW" (text_of "body > yuka-island #apps");
          check "still no fetch" "2" (ints (calls ()));
          finish ()))

let keep_html_attr : unit -> unit = [%mel.raw "function () { document.documentElement.setAttribute('data-mode', 'keep') }"]

let html_attributes finish =
  setup (page {|<a id="l" href="/one">one</a>|});
  keep_html_attr ();
  plain_start ();
  ignore (click "#l" "");
  resolve_call 0 {|<!doctype html><html lang="fr" dir="rtl"><head><title>One</title></head><body><main>one</main></body></html>|} "";
  tick (fun () ->
      check "document: lang" "fr" (attr "html" "lang");
      check "document: dir" "rtl" (attr "html" "dir");
      check "document: other attribute kept" "keep" (attr "html" "data-mode");
      setup "";
      outlet_page ();
      keep_html_attr ();
      render ~islands:(runtime_registry [ probe_entry ]) ();
      ignore (click "#two" "");
      resolve_headers 0 "<p>new</p>" 200
        [| ("yuka-outlet", "L0"); ("yuka-title", "Two"); ("yuka-build", "b1"); ("yuka-html", "%20lang%3D%22es%22%20class%3D%22a%26quot%3Bb%22") |];
      tick (fun () ->
          check "outlet: lang" "es" (attr "html" "lang");
          check "outlet: escaped value" {|a"b|} (attr "html" "class");
          check "outlet: other attribute kept" "keep" (attr "html" "data-mode");
          finish ()))

let count_selector : string -> int = [%mel.raw "function (sel) { return document.querySelectorAll(sel).length }"]

let resolve_stream : int -> (string * string) array -> unit =
  [%mel.raw
    {|function (i, pairs) {
  const call = globalThis.__calls[i], queue = [], waiting = [];
  const extra = { "yuka-stream": "1", "yuka-build": "b1" };
  pairs.forEach(function (p) { extra[p[0]] = p[1]; });
  call.push = function (x) { if (waiting.length) waiting.shift()(x); else queue.push(x); };
  call.init.signal.addEventListener("abort", function () { call.push(new Error("aborted")); });
  const read = function () {
    return new Promise(function (res, rej) {
      const give = function (x) { if (x instanceof Error) rej(x); else res(x); };
      if (queue.length) give(queue.shift()); else waiting.push(give);
    });
  };
  call.resolve("", undefined, 200, "application/x-ndjson; charset=utf-8", extra, { getReader: function () { return { read: read, cancel: function () { return Promise.resolve(); } }; } });
}|}]

let push_text : int -> string -> unit =
  [%mel.raw "function (i, t) { globalThis.__calls[i].push({ value: new TextEncoder().encode(t), done: false }) }"]

let push_end : int -> unit = [%mel.raw "function (i) { globalThis.__calls[i].push({ value: undefined, done: true }) }"]
let push_error : int -> unit = [%mel.raw "function (i) { globalThis.__calls[i].push(new Error('cut')) }"]
let json_line : string -> string = [%mel.raw "function (s) { return JSON.stringify(s) + '\\n' }"]
let part_line : string -> string -> string = [%mel.raw "function (id, h) { return JSON.stringify([id, h]) + '\\n' }"]

let pending_link finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  let pending sel = attr sel "data-yuka-pending" in
  check "no link pending at start" "null" (pending "#two");
  ignore (click "#two" "");
  check "the clicked link is pending" "" (pending "#two");
  ignore (click "#home" "");
  check "a newer navigation clears the older link" "null" (pending "#two");
  check "the newer link is pending" "" (pending "#home");
  resolve_headers 1 {|<p id="home-page">home</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "page shown" "home-page" (attr "#home-page" "id");
      check "cleared once the page is shown" "null" (pending "#home");
      ignore (click "#two" "");
      check "pending again" "" (pending "#two");
      log_clear ();
      reject_call 2;
      tick (fun () ->
          check "a failed request is a full load" "assign" (log_read ());
          check "cleared when the navigation fails" "null" (pending "#two");
          ignore (click "#two" "");
          resolve_stream 3 [| ("yuka-outlet", "L0") |];
          push_text 3 (json_line {|<p id="new">new</p><!--[L0-s1--><i id="wait">wait</i><!--]-->|});
          tick (fun () ->
              check "shell shown" "wait" (attr "#wait" "id");
              check "cleared once the stream shell is shown" "null" (pending "#two");
              ignore (click "#home" "");
              check "pending before stop" "" (pending "#home");
              stop ();
              check "cleared by stop" "null" (pending "#home");
              finish ())))

let kept_remote_adopts_streamed_answer finish =
  Yuka.stop ();
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="two" href="/two">two</a><yuka-island data-name="Apps" data-id="i1" style="display:contents"><b id="apps">ready OLD</b></yuka-island>|}
    ^ apps_answer {|{"ok":"OLD"}|}
    ^ {|<script type="application/json" data-yuka-props="i1">null</script><yuka-outlet data-k="L0" style="display:contents"><p>one</p></yuka-outlet>|}
    );
  render ~islands:(runtime_registry [ apps_entry ]) ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0
    (json_line {|<p id="new">two</p><script type="application/json" data-yuka-answer="r:apps &quot;x&quot;" data-pending></script>|});
  tick (fun () ->
      check "shell shown" "two" (text_of "#new");
      check "a pending answer keeps the data" "ready OLD" (text_of "#apps");
      push_text 0 (part_line "" (apps_answer {|{"ok":"NEW"}|}));
      tick (fun () ->
          check "the kept island reads the streamed answer" "ready NEW" (text_of "#apps");
          check "no fetch but the navigation" "1" (ints (calls ()));
          push_end 0;
          tick finish))

let streamed finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  log_clear ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0"); ("yuka-title", "Two") |];
  let line = part_line "L0-s1" ({|<b id="done">done</b>|} ^ island_at "L0-i5" 5) in
  push_text 0
    (json_line
       ({|<p id="new">new</p><!--[L0-s1--><i id="wait">wait</i><!--]-->|}
       ^ {|<yuka-island data-name="Probe" data-id="L0-i4" style="display:contents"><!--[L0-s2--><span>p</span><!--]--></yuka-island><script type="application/json" data-yuka-props="L0-i4">4</script>|}));
  tick (fun () ->
      check "shell in the outlet" "new" (attr "#new" "id");
      check "loading shown" "wait" (attr "#wait" "id");
      check "layout kept" "/two" (attr "#two" "href");
      check "title" "Two" (title ());
      check "pushed" "/two" (location_ ());
      check "not navigating once the shell is shown" "false" (navigating ());
      check "no navigation in flight once the shell is shown" "none" (in_flight ());
      check "an island around a pending fill waits" "" (log_g ());
      push_text 0 (String.sub line 0 10);
      push_text 0 (String.sub line 10 (String.length line - 10));
      push_text 0 (part_line "" {|<script type="application/json" data-yuka-async="L0-a1">{"ok":1}</script>|});
      tick (fun () ->
          check "fill replaces the loading content" "none" (attr "#wait" "id");
          check "fill in the outlet" "1" (ints (count_selector "yuka-outlet #done"));
          check "island of the fill started" "g0/5" (log_g ());
          check "value inside the outlet" "1" (ints (count_selector "yuka-outlet script[data-yuka-async]"));
          push_text 0 (part_line "L0-s2" "<span>p</span>");
          push_text 0 "[]\n";
          push_end 0;
          tick (fun () ->
              check "the held island starts after its fill" "g0/5|g0/4" (log_g ());
              check "one request" "1" (ints (calls ()));
              finish ())))

let streamed_superseded finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0 (json_line {|<p id="new">new</p><!--[L0-s1--><i id="wait">wait</i><!--]-->|});
  tick (fun () ->
      check "shell shown" "wait" (attr "#wait" "id");
      ignore (click "#home" "");
      check "a newer navigation keeps the stream of the shown page" "false" (bools (call_aborted 0));
      push_text 0 (part_line "L0-s1" {|<b id="early">early</b>|});
      tick (fun () ->
          check "fills still land while the next page loads" "early" (attr "#early" "id");
          resolve_headers 1 {|<p id="home-page">home</p><!--[L0-s2-->|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
          tick (fun () ->
              check "newer page shown" "home-page" (attr "#home-page" "id");
              check "the older stream is aborted at the swap" "true" (bools (call_aborted 0));
              push_text 0 (part_line "L0-s2" {|<b id="late">late</b>|});
              tick (fun () ->
                  check "a late fill of the older page is dropped" "none" (attr "#late" "id");
                  finish ()))))

let streamed_cache finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0"); ("cache-control", "max-age=60") |];
  push_text 0 (json_line {|<p id="new">new</p><!--[L0-s1--><i id="wait">wait</i><!--]-->|});
  tick (fun () ->
      push_text 0 (part_line "L0-s1" {|<b id="done">done</b>|});
      push_text 0 "[]\n";
      push_end 0;
      tick (fun () ->
          ignore (click "#home" "");
          resolve_headers 1 {|<p id="home-page">home</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
          tick (fun () ->
              ignore (click "#two" "");
              tick (fun () ->
                  check "no new request" "2" (ints (calls ()));
                  check "the cached answer is complete" "done" (attr "#done" "id");
                  check "no loading content" "none" (attr "#wait" "id");
                  finish ()))))

let streamed_broken finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  log_clear ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0"); ("cache-control", "max-age=60") |];
  push_text 0
    (json_line
       ({|<p id="new">new</p>|}
       ^ {|<yuka-island data-name="Probe" data-id="L0-i4" style="display:contents"><!--[L0-s1--><span>p</span><!--]--></yuka-island><script type="application/json" data-yuka-props="L0-i4">4</script>|}));
  tick (fun () ->
      check "held" "" (log_g ());
      push_error 0;
      tick (fun () ->
          check "a broken stream keeps the page and starts the held island" "new|g0/4" (attr "#new" "id" ^ "|" ^ log_g ());
          check "no full load" "" (String.concat "" (List.filter (String.equal "assign") (String.split_on_char '|' (log_read ()))));
          ignore (click "#home" "");
          resolve_headers 1 {|<p id="home-page">home</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
          tick (fun () ->
              ignore (click "#two" "");
              check "a broken stream is not kept in the cache" "3" (ints (calls ()));
              finish ())))

let scroll_needs : string -> unit =
  [%mel.raw
    {|function (sel) { window.scrollTo = function (x, y) { globalThis.__log.push("scroll:" + y + (document.querySelector(sel) ? "" : ":short")); }; }|}]

let log_scrolls : unit -> string =
  [%mel.raw
    "function () { return globalThis.__log.filter(function (s) { return s.startsWith('scroll') || s.startsWith('into') }).join('|') }"]

let fire_input : string -> unit = [%mel.raw "function (n) { window.dispatchEvent(new window.Event(n)) }"]

let append_body : string -> unit = [%mel.raw "function (h) { document.body.insertAdjacentHTML('beforeend', h) }"]

let streamed_shell = {|<p id="new">new</p><!--[L0-s1--><i id="wait">wait</i><!--]--><!--[L0-s2--><i>wait</i><!--]-->|}

let away_and_back i k =
  set_scroll 500.;
  ignore (click "#home" "");
  resolve_headers i {|<p id="home-page">home</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      log_clear ();
      back k)

let streamed_back_cached finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  scroll_needs "#done";
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0"); ("cache-control", "max-age=60") |];
  push_text 0 (json_line streamed_shell);
  tick (fun () ->
      push_text 0 (part_line "L0-s1" {|<b id="done">done</b>|});
      push_text 0 (part_line "L0-s2" "<b>more</b>");
      push_text 0 "[]\n";
      push_end 0;
      tick (fun () ->
          away_and_back 1 (fun () ->
              check "no new request" "2" (ints (calls ()));
              check "Back to a cached stream scrolls once, after its parts" "scroll:500" (log_scrolls ());
              finish ())))

let streamed_back_live finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  scroll_needs "#done";
  ignore (click "#two" "");
  resolve_headers 0 streamed_shell 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      away_and_back 1 (fun () ->
          resolve_stream 2 [| ("yuka-outlet", "L0") |];
          push_text 2 (json_line streamed_shell);
          tick (fun () ->
              check "the shell is too short" "scroll:500:short" (log_scrolls ());
              push_text 2 (part_line "L0-s1" {|<b id="done">done</b>|});
              tick (fun () ->
                  check "the saved position is applied again after a fill" "scroll:500:short|scroll:500" (log_scrolls ());
                  push_text 2 "[]\n";
                  push_end 2;
                  tick (fun () ->
                      check "nothing after the stream settles" "scroll:500:short|scroll:500" (log_scrolls ());
                      finish ())))))

let streamed_back_user_scrolled finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  scroll_needs "#done";
  ignore (click "#two" "");
  resolve_headers 0 streamed_shell 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      away_and_back 1 (fun () ->
          resolve_stream 2 [| ("yuka-outlet", "L0") |];
          push_text 2 (json_line streamed_shell);
          tick (fun () ->
              fire_input "wheel";
              push_text 2 (part_line "L0-s1" {|<b id="done">done</b>|});
              tick (fun () ->
                  check "a fill after the user scrolled keeps the scroll" "scroll:500:short" (log_scrolls ());
                  check "the fill is shown" "done" (attr "#done" "id");
                  finish ()))))

let streamed_fragment_in_fill finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  append_body {|<a id="frag" href="/two#late">late</a>|};
  render ~islands:(runtime_registry [ probe_entry ]) ();
  log_clear ();
  ignore (click "#frag" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0 (json_line streamed_shell);
  tick (fun () ->
      check "no target in the shell: the top" "scroll:0" (log_scrolls ());
      push_text 0 (part_line "L0-s1" {|<h2 id="late">late</h2>|});
      tick (fun () ->
          check "a fragment target in a later fill is scrolled to" "scroll:0|into:late" (log_scrolls ());
          finish ()))

let call_overlay : int -> string =
  [%mel.raw "function (i) { return String(globalThis.__calls[i].init.headers['Yuka-Overlay']) }"]

let overlay_answer i body = resolve_headers i body 200 [| ("yuka-layer", "overlay"); ("yuka-title", "Two"); ("yuka-build", "b1") |]

let go_by : int -> unit = [%mel.raw "function (n) { window.history.go(n) }"]

let block_back finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  ignore (click "#a" "");
  resolve_call 0 (doc "A" (page {|<a id="b" href="/b">b</a>|})) "";
  tick (fun () ->
      ignore (click "#b" "");
      resolve_call 1 (doc "B" (page "<p>bee</p>")) "";
      tick (fun () ->
          let asked = ref [] and stay = ref true and during = ref [] in
          let (), dispose =
            with_owner (fun () ->
                Browser.block (fun ~target ->
                    asked := target :: !asked;
                    during := location_ () :: !during;
                    !stay))
          in
          log_clear ();
          go_back ();
          until "a refused Back comes back to b"
            (fun () -> List.length !asked = 1 && location_ () = "/b")
            (fun () ->
              tick (fun () ->
                  check "Back asks with the target" "/a" (String.concat "," !asked);
                  check "the URL during the check is the target" "/a" (String.concat "," !during);
                  check "a refused Back does not fetch" "2" (ints (calls ()));
                  check "the page stays" (page "<p>bee</p>") (body_html ());
                  check "nothing in flight" "none" (in_flight ());
                  check "the popstate of the undo is ignored: no scroll" "" (log_scrolls ());
                  go_by (-2);
                  until "a refused jump of two entries comes back to b"
                    (fun () -> List.length !asked = 2 && location_ () = "/b")
                    (fun () ->
                      tick (fun () ->
                          check "a jump of two entries asks with its target" "/start?x=1,/a" (String.concat "," !asked);
                          check "still no fetch" "2" (ints (calls ()));
                          stay := false;
                          back (fun () ->
                              check "an accepted Back asks" "3" (ints (List.length !asked));
                              check "an accepted Back fetches a" "/a" (call_url 2);
                              check "an accepted Back is a traverse" "/a from /b traverse" (in_flight ());
                              resolve_call 2 (doc "A" (page "<p>ay</p>")) "";
                              tick (fun () ->
                                  check "a is shown" (page "<p>ay</p>") (body_html ());
                                  check "at a" "/a" (location_ ());
                                  dispose ();
                                  forward (fun () ->
                                      check "no block: Forward does not ask" "3" (ints (List.length !asked));
                                      check "no block: Forward fetches b" "/b" (call_url 3);
                                      finish ())))))
                    100))
            100))

let block_overlay_back finish =
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  ignore (click "#two" "");
  overlay_answer 0 {|<p id="ov">ov</p><a id="next" href="/three">3</a>|};
  tick (fun () ->
      let asked = ref [] in
      let (), dispose =
        with_owner (fun () ->
            Browser.block (fun ~target ->
                asked := target :: !asked;
                true))
      in
      go_back ();
      until "a refused Back keeps the overlay"
        (fun () -> List.length !asked = 1 && location_ () = "/two")
        (fun () ->
          tick (fun () ->
              check "Back that closes an overlay asks" "/start?x=1" (String.concat "," !asked);
              check "the overlay stays" "1" (ints (count_selector "yuka-overlay #ov"));
              ignore (click "#next" "");
              check "a link in the overlay asks" "/three,/start?x=1" (String.concat "," !asked);
              dispose ();
              ignore (click "#next" "");
              overlay_answer 1 {|<p id="three">3</p>|};
              tick (fun () ->
                  check "a replaced overlay" "/three" (location_ ());
                  let (), dispose =
                    with_owner (fun () ->
                        Browser.block (fun ~target ->
                            asked := target :: !asked;
                            true))
                  in
                  Browser.back ();
                  check "Browser.back from a replaced overlay asks" "/start?x=1,/three,/start?x=1" (String.concat "," !asked);
                  check "and does not fetch" "2" (ints (calls ()));
                  check "the overlay stays" "three" (attr "yuka-overlay #three" "id");
                  dispose ();
                  finish ())))
        100)

let overlay finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  ignore (click "#two" "");
  check "a click asks for an overlay" "1" (call_overlay 0);
  overlay_answer 0 ({|<p id="ov">ov</p><a id="next" href="/three">3</a>|} ^ island_at "overlay-i1" 3);
  tick (fun () ->
      check "background kept" "old" (attr "#old" "id");
      check "content in the overlay" "1" (ints (count_selector "body > yuka-overlay:last-child #ov"));
      check "title" "Two" (title ());
      check "pushed" "/two" (location_ ());
      check "links of the background not marked" "page" (attr "#home" "aria-current");
      check "overlay island started, background islands not again" "g0/1|g0/2|g0/3" (log_g ());
      log_clear ();
      back (fun () ->
          check "Back sends no request" "1" (ints (calls ()));
          check "overlay removed" "0" (ints (count_selector "yuka-overlay"));
          check "background still there" "old" (attr "#old" "id");
          check "title of the background" "start" (title ());
          check "location" "/start?x=1" (location_ ());
          State.set probe_runs 1;
          check "overlay island stopped, background islands run" "g1/2|g1/1" (log_g ());
          forward (fun () ->
              check "Forward asks for the overlay" "1" (call_overlay 1);
              overlay_answer 1 {|<p id="ov">ov</p><a id="next" href="/three">3</a>|};
              tick (fun () ->
                  check "overlay shown again" "1" (ints (count_selector "yuka-overlay #ov"));
                  Browser.back ();
                  on_popstate (fun () ->
                      tick (fun () ->
                          check "Browser.back removes the overlay with no request" "2" (ints (calls ()));
                          check "no overlay" "0" (ints (count_selector "yuka-overlay"));
                          check "at the background" "/start?x=1" (location_ ());
                          finish ()))))))

let overlay_replaced finish =
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  ignore (click "#two" "");
  overlay_answer 0 {|<a id="next" href="/three">3</a>|};
  tick (fun () ->
      ignore (click "#next" "");
      check "a link inside the overlay asks for an overlay" "1" (call_overlay 1);
      overlay_answer 1 {|<p id="three">3</p>|};
      tick (fun () ->
          check "one overlay, replaced" "1" (ints (count_selector "yuka-overlay"));
          check "new content" "three" (attr "yuka-overlay #three" "id");
          check "pushed" "/three" (location_ ());
          Browser.back ();
          check "Browser.back loads the background" "3" (ints (calls ()));
          check "Browser.back is a push to the background" "/start?x=1 from /three push" (in_flight ());
          check "the background URL" "/start?x=1" (call_url 2);
          check "without an overlay" "undefined" (call_overlay 2);
          resolve_headers 2 {|<p id="back">back</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
          tick (fun () ->
              check "overlay removed" "0" (ints (count_selector "yuka-overlay"));
              check "outlet swapped" "back" (attr "#back" "id");
              check "pushed" "/start?x=1" (location_ ());
              ignore (click "#two" "");
              overlay_answer 3 {|<p id="ov">ov</p>|};
              tick (fun () ->
                  ignore (click "#home" "");
                  resolve_headers 4 {|<p id="home-page">home</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
                  tick (fun () ->
                      check "a link in the background closes the overlay" "0" (ints (count_selector "yuka-overlay"));
                      check "and navigates" "home-page" (attr "#home-page" "id");
                      back (fun () ->
                          check "Back to the overlay entry under another page loads it without an overlay" "undefined"
                            (call_overlay 5);
                          finish ()))))))

let attr_text : string -> string =
  [%mel.raw "function (sel) { const e = document.querySelector(sel); return e ? e.textContent : 'none' }"]


let theme_ctx : string State.read Context.t = Context.make ~name:"t" ~codec:(Codec.state Codec.string) ()
let lay_runs = ref 0
let theme_text () = match Context.get theme_ctx with Some s -> State.peek s | None -> "none"

let lay_view () =
  incr lay_runs;
  let st = Context.get theme_ctx in
  element "b" [] [ hole (fun () -> text (match st with Some s -> State.get s | None -> "none")) ]

let pg_view () = element "i" [] [ text (theme_text ()) ]
let theme_entries = [ runtime_entry ~name:"Lay" (fun _ -> Ok lay_view); runtime_entry ~name:"Pg" (fun _ -> Ok pg_view) ]

let theme_page () =
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    (Private.print (Private.session ~streaming:false ~islands_only:true) (fun () ->
         Private.node
           (Context.provide theme_ctx (State.read_only (State.make "dark")) (fun () ->
                fragment
                  [ element "nav" [] [ element "a" [ Yuka.attr "id" "two"; Yuka.attr "href" "/two" ] [ text "two" ] ];
                    runtime_island ~name:"Lay" ~props:`Null lay_view;
                    element "yuka-outlet" [ Yuka.attr "data-k" "L0"; Yuka.attr "style" "display:contents" ]
                      [ runtime_island ~name:"Pg" ~props:`Null pg_view ] ]))));
  lay_runs := 0;
  render ~islands:(runtime_registry theme_entries) ()

let pg_island ?ctx value =
  {|<yuka-island data-name="Pg" data-id="L0-i1"|}
  ^ (match ctx with Some c -> {| data-ctx="|} ^ c ^ {|"|} | None -> "")
  ^ {| style="display:contents"><i>|} ^ value ^ {|</i></yuka-island>|}

let context_script id value = {|<script type="application/json" data-yuka-context="|} ^ id ^ {|" data-name="t">|} ^ value ^ "</script>"
let props id = {|<script type="application/json" data-yuka-props="|} ^ id ^ {|">null</script>|}

let context_navigation finish =
  setup "";
  theme_page ();
  check "server values" "dark dark 1" (attr_text "b" ^ " " ^ attr_text "i" ^ " " ^ ints !lay_runs);
  ignore (click "#two" "");
  resolve_headers 0
    (pg_island ~ctx:"t=c1" "light" ^ context_script "c1" {|"light"|} ^ props "L0-i1")
    200
    [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "the layout island shows the new value, its component function did not run again" "light 1"
        (attr_text "b" ^ " " ^ ints !lay_runs);
      check "the new island reads the new value" "light" (attr_text "i");
      check "one script per id in the document" "1" (ints (count_selector {|script[data-yuka-context="c1"]|}));
      finish ())

let capture_warn : unit -> unit =
  [%mel.raw "function () { globalThis.__warns = []; globalThis.__warn0 = console.warn; console.warn = function (m) { globalThis.__warns.push(String(m)) } }"]

let warns : unit -> string = [%mel.raw "function () { console.warn = globalThis.__warn0; return globalThis.__warns.join('|') }"]

let rt_view () =
  let r = Yuka.runtime_route_current rt_find in
  element "b" [] [ hole (fun () -> text (rt_show (State.get r))) ]

let route_page () =
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<nav><a id="two" href="/two">two</a></nav><yuka-island data-name="Rt" data-id="i1" style="display:contents"><b>start 1</b></yuka-island>|}
    ^ props "i1"
    ^ {|<yuka-outlet data-k="L0" style="display:contents"><p id="old">old</p></yuka-outlet>|});
  capture_warn ();
  render ~islands:(runtime_registry [ runtime_entry ~name:"Rt" (fun _ -> Ok rt_view) ]) ()

let route_island finish =
  setup "";
  route_page ();
  check "an island reads the route, no hydration mismatch" "start 1|" (attr_text "b" ^ "|" ^ warns ());
  ignore (click "#two" "");
  resolve_headers 0 {|<p id="new">new</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "a layout island follows a navigation with no island in the outlet" "two" (attr_text "b");
      finish ())

let route_replace_push finish =
  setup "";
  route_page ();
  let length = history_length () in
  Yuka.runtime_route_replace "/start?x=2";
  check "replace: the URL, the island, no request, no entry" "/start?x=2 start 2 0 0"
    (String.concat " " [ location_ (); attr_text "b"; ints (calls ()); ints (history_length () - length) ]);
  Yuka.runtime_route_push "/start?x=3";
  check "push: the URL, the island, no request, one entry" "/start?x=3 start 3 0 1"
    (String.concat " " [ location_ (); attr_text "b"; ints (calls ()); ints (history_length () - length) ]);
  back (fun () ->
      check "Back after push: the previous route, no request" "/start?x=2 start 2 0"
        (String.concat " " [ location_ (); attr_text "b"; ints (calls ()) ]);
      forward (fun () ->
          check "Forward: the pushed route again, no request" "/start?x=3 start 3 0"
            (String.concat " " [ location_ (); attr_text "b"; ints (calls ()) ]);
          Yuka.runtime_route_replace "/two";
          check "replace with another page: a client navigation" "1" (ints (calls ()));
          finish ()))

let route_push_scroll finish =
  setup "";
  route_page ();
  Yuka.runtime_route_push "/start?x=3";
  set_scroll 700.;
  back (fun () ->
      log_clear ();
      set_scroll 40.;
      forward (fun () ->
          check "Forward restores the scroll of the pushed entry" "scroll:700" (log_read ());
          finish ()))

let route_push_back_scroll finish =
  setup "";
  route_page ();
  set_scroll 300.;
  Yuka.runtime_route_push "/start?x=3";
  set_scroll 20.;
  log_clear ();
  back (fun () ->
      until "Back after Routes.push scrolls" (fun () -> log_read () <> "")
        (fun () ->
          check "Back after Routes.push restores the scroll of the entry it left" "scroll:300" (log_read ());
          finish ())
        100)

let wake : string -> unit =
  [%mel.raw {|function (sel) { document.querySelector(sel).dispatchEvent(new window.Event("focusin", { bubbles: true })) }|}]

let start_late () = render ~islands:(runtime_registry [ runtime_entry ~name:"Rt" (fun _ -> Ok rt_view) ]) ()

let late_page () =
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<nav><a id="two" href="/two">two</a></nav><yuka-island data-name="Rt" data-id="i1" data-start="interaction" style="display:contents"><b>start 1</b></yuka-island>|}
    ^ props "i1"
    ^ {|<yuka-outlet data-k="L0" style="display:contents"><p id="old">old</p></yuka-outlet>|});
  capture_warn ();
  start_late ()

let route_late_replace_url finish =
  setup "";
  late_page ();
  Browser.replace_url "/start?x=9";
  wake "b";
  check "late island after replace_url keeps the route of its HTML" "start 1|" (attr_text "b" ^ "|" ^ warns ());
  finish ()

let route_late_back ?(again = false) finish =
  setup "";
  late_page ();
  ignore (click "#two" "");
  until "the navigation code loads" (fun () -> calls () = 1) (fun () ->
  resolve_headers 0
    ({|<yuka-island data-name="Rt" data-id="L0-i1" data-start="interaction" style="display:contents"><b>two</b></yuka-island>|} ^ props "L0-i1")
    200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  until "the page two shows" (fun () -> count_selector "yuka-outlet yuka-island" = 1) (fun () ->
      back (fun () ->
          check "Back is still loading" "2" (ints (calls ()));
          if again then start_late ();
          wake "yuka-outlet b";
          check "late island during Back shows the route of the page on screen" "two|" (attr_text "yuka-outlet b" ^ "|" ^ warns ());
          finish ())) 100) 100

let make_focused : string -> unit = [%mel.raw {|function (sel) { const b = document.querySelector(sel); b.setAttribute("tabindex", "0"); b.focus() }|}]
let focus_wakes : unit -> unit =
  [%mel.raw {|function () { const b = document.querySelector("b"), f = b.focus; b.focus = function (o) { f.call(b, o); b.dispatchEvent(new window.Event("focusin", { bubbles: true })) } }|}]

let route_late_overlay finish =
  setup "";
  late_page ();
  make_focused "b";
  focus_wakes ();
  Browser.replace_url "/start?x=9";
  ignore (click "#two" "");
  until "the navigation code loads" (fun () -> calls () = 1) (fun () ->
      overlay_answer 0 {|<p id="ov">ov</p>|};
      until "the overlay shows" (fun () -> count_selector "yuka-overlay #ov" = 1) (fun () ->
          Browser.replace_url "/start?x=9";
          back (fun () ->
              check "an island that the focus starts gets the route of the background" "start 1|" (attr_text "b" ^ "|" ^ warns ());
              finish ())) 100) 100

let focus_on : string -> unit = [%mel.raw "function (sel) { document.querySelector(sel).focus() }"]

let focused : unit -> string =
  [%mel.raw
    {|function () { const a = document.activeElement; return !a ? "none" : a.id || a.localName + (a.getAttribute("tabindex") === null ? "" : "[" + a.getAttribute("tabindex") + "]") }|}]

let route_overlay finish =
  setup "";
  route_page ();
  focus_on "#two";
  ignore (click "#two" "");
  resolve_headers 0 {|<p id="ov">ov</p>|} 200
    [| ("yuka-layer", "overlay"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "the route is the overlay's while it shows" "two" (attr_text "b");
      check "the focus moves into the overlay" "yuka-overlay[-1]" (focused ());
      back (fun () ->
          check "Back: the route of the background, no request" "start 1 1" (attr_text "b" ^ " " ^ ints (calls ()));
          check "the focus comes back" "two" (focused ());
          forward (fun () ->
              resolve_headers 1 {|<p id="ov">ov</p>|} 200
                [| ("yuka-layer", "overlay"); ("yuka-build", "b1") |];
              tick (fun () ->
                  check "Forward: the overlay's route again" "two" (attr_text "b");
                  back (fun () ->
                      check "Back again: the background's route" "start 1" (attr_text "b");
                      finish ())))))

let announced : unit -> string =
  [%mel.raw
    {|function () { const r = document.querySelectorAll("[aria-live]"); return r.length === 1 && r[0].isConnected && r[0].getAttribute("aria-live") === "assertive" && r[0].getAttribute("aria-atomic") === "true" ? r[0].textContent : "regions:" + r.length }|}]

let outlet_answer i body title =
  resolve_headers i body 200 [| ("yuka-outlet", "L0"); ("yuka-title", title); ("yuka-build", "b1") |]

let focus_heading finish =
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  focus_on "#two";
  ignore (click "#two" "");
  outlet_answer 0 {|<p>x</p><h1 id="h">Two</h1>|} "Two";
  tick (fun () ->
      check "the h1 of the new content has the focus" "h" (focused ());
      check "the h1 was made focusable" "-1" (attr "#h" "tabindex");
      check "the new title is announced" "Two" (announced ());
      back (fun () ->
          outlet_answer 1 {|<h1 id="h0">Start</h1>|} "Start";
          tick (fun () ->
              check "Back: the h1 of the page has the focus" "h0" (focused ());
              check "Back: the title is announced" "Start" (announced ());
              finish ())))

let focus_targets finish =
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  focus_on "#two";
  ignore (click "#two" "");
  outlet_answer 0 {|<h1 id="h">Two</h1><input id="f" autofocus>|} "Two";
  tick (fun () ->
      check "autofocus wins over the h1" "f" (focused ());
      check "the h1 is not changed" "null" (attr "#h" "tabindex");
      Browser.navigate "/three#part";
      outlet_answer 1 {|<h1 id="h">Three</h1><h2 id="part">Part</h2>|} "";
      tick (fun () ->
          check "the fragment target wins over the h1" "part" (focused ());
          check "no title: the h1 is announced" "Three" (announced ());
          Browser.navigate "/four";
          outlet_answer 2 {|<p id="p">no heading</p>|} "Four";
          tick (fun () ->
              check "no h1: the outlet has the focus" "yuka-outlet[-1]" (focused ());
              Browser.navigate "/five";
              outlet_answer 3 {|<h1 id="h5">Five</h1><a id="in" href="/x">x</a>|} "Five";
              tick (fun () ->
                  check "a link in the content keeps its own tab order" "null" (attr "#in" "tabindex");
                  check "the h1 has the focus" "h5" (focused ());
                  finish ()))))

let focus_kept finish =
  setup "";
  outlet_page ();
  set_body ({|<input id="search">|} ^ body_html ());
  render ~islands:(runtime_registry [ probe_entry ]) ();
  focus_on "#search";
  Browser.navigate "/two";
  outlet_answer 0 {|<h1 id="h">Two</h1>|} "Two";
  tick (fun () ->
      check "a text field outside the content keeps the focus" "search" (focused ());
      check "the page is still announced" "Two" (announced ());
      finish ())

let focus_same_page finish =
  setup "";
  route_page ();
  focus_on "#two";
  Yuka.runtime_route_replace "/start?x=2";
  Yuka.runtime_route_push "/start?x=3";
  back (fun () ->
      check "Routes.replace, Routes.push and Back to them keep the focus" "two" (focused ());
      check "nothing announced" "true" (bools (List.mem (announced ()) [ ""; "regions:0" ]));
      finish ())

let focus_full_swap finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  focus_on "#a";
  ignore (click "#a" "");
  resolve_call 0 (doc "A" (page {|<h1 id="ha">A</h1><a id="b" href="/b">b</a>|})) "";
  tick (fun () ->
      check "full swap: the h1 has the focus" "ha" (focused ());
      check "full swap: one region, announced" "A" (announced ());
      ignore (click "#b" "");
      resolve_call 1 (doc "B" (page {|<p>b</p>|})) "";
      tick (fun () ->
          check "full swap without h1: the body has the focus" "body" (focused ());
          check "second full swap: still one region" "B" (announced ());
          finish ()))

let context_missing finish =
  setup "";
  theme_page ();
  ignore (click "#two" "");
  resolve_headers 0 (pg_island "none" ^ props "L0-i1") 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "the layout island keeps its value; the new island has no provider" "dark none"
        (attr_text "b" ^ " " ^ attr_text "i");
      finish ())
let document_session_set : string -> string -> unit =
  [%mel.raw "function (k, v) { document.defaultView.sessionStorage.setItem(k, v) }"]
let fire_load : unit -> unit =
  [%mel.raw "function () { document.defaultView.dispatchEvent(new document.defaultView.Event('load')) }"]

let sheets : string -> string =
  [%mel.raw
    {|function (where) {
  return Array.from(document.querySelectorAll(where + " link[data-yuka-css]")).map(function (l) { return l.getAttribute("href") }).join(",")
}|}]

let css_link href = {|<link rel="stylesheet" href="|} ^ href ^ {|" data-yuka-css>|}

let partial_css finish =
  setup "";
  outlet_page ();
  set_head ({|<title>start</title><meta name="yuka-build" content="b1">|} ^ css_link "/_yuka/css/a.css");
  plain_start ();
  ignore (click "#two" "");
  resolve_headers 0
    (css_link "/_yuka/css/a.css" ^ css_link "/_yuka/css/b.css" ^ {|<p id="new">new</p>|})
    200
    [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "new sheets moved to the head, no duplicate" "/_yuka/css/a.css,/_yuka/css/b.css" (sheets "head");
      check "none left in the body" "" (sheets "body");
      check "content swapped" "new" (attr "#new" "id");
      ignore (click "#home" "");
      resolve_headers 1 {|<p id="back">back</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
      tick (fun () ->
          check "the sheets stay after the next swap" "/_yuka/css/a.css,/_yuka/css/b.css" (sheets "head");
          finish ()))

let first_load_css finish =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<nav><a id="two" href="/two">two</a></nav><yuka-outlet data-k="L0" style="display:contents">|}
    ^ css_link "/_yuka/css/a.css" ^ {|<p class="a_1">in</p></yuka-outlet><p class="a_1">out</p>|});
  plain_start ();
  check "moved to the head at start" "/_yuka/css/a.css" (sheets "head");
  ignore (click "#two" "");
  resolve_headers 0 {|<p id="new">new</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "content outside the outlet keeps its sheet" "/_yuka/css/a.css" (sheets "");
      finish ())

let full_swap_css finish =
  setup (page {|<a id="l" href="/issue/1">go</a>|});
  plain_start ();
  ignore (click "#l" "");
  resolve_call 0 (doc "Issue 1" (css_link "/_yuka/css/c.css" ^ page "<p>one</p>")) "";
  tick (fun () ->
      check "sheet of the new page in the head" "/_yuka/css/c.css" (sheets "head");
      check "body without it" (page "<p>one</p>") (body_html ());
      finish ())

let run_dev : string -> unit =
  [%mel.raw
    {|function (html) {
  var w = document.defaultView;
  w.EventSource = function (url) { globalThis.__es = this; this.url = url; };
  w.scrollTo = function (x, y) { globalThis.__log.push("scroll:" + y); };
  var code = html.replace(/^<script>/, "").replace(/<\/script>$/, "");
  new Function("window", "with (window) {" + code + "}")(w);
}|}]

let dev_send : string -> unit =
  [%mel.raw {|function (data) { globalThis.__es.onmessage({ data: data }) }|}]

let dev_url : unit -> string = [%mel.raw {|function () { return globalThis.__es.url }|}]
let session : string -> string =
  [%mel.raw {|function (k) { return String(document.defaultView.sessionStorage.getItem(k)) }|}]

let dev_page () =
  setup "";
  set_head
    ({|<link rel="stylesheet" href="/static/s.css"><link rel="stylesheet" href="/_yuka/css/a-1.css" data-yuka-css>|}
    ^ {|<link rel="stylesheet" href="https://cdn.example/x.css">|});
  set_body "<p>x</p>";
  run_dev (Private.dev_script {|{"session":"a","build":2,"page":1,"error":null}|})

let dev_reload finish =
  dev_page ();
  check "listens on /_yuka/dev" "/_yuka/dev" (dev_url ());
  dev_send {|{"session":"a","build":2,"page":1,"error":null}|};
  check "same build: nothing" "" (log_read ());
  dev_send {|{"session":"a","build":3,"page":3,"error":null}|};
  check "a new page build reloads" "assign" (log_read ());
  check "the scroll is kept for the next page" "0" (session "yuka-dev-scroll");
  finish ()

let dev_session finish =
  dev_page ();
  dev_send {|{"session":"b","build":1,"page":1,"error":null}|};
  check "a new yuka dev session reloads, also with lower numbers" "assign" (log_read ());
  finish ()

let dev_css finish =
  dev_page ();
  dev_send {|{"session":"a","build":3,"page":1,"error":null}|};
  check "no reload" "" (log_read ());
  check "the stylesheet gets the build" "http://localhost/static/s.css?v=3" (attr {|link[href*="/static/"]|} "href");
  check "another origin is left alone" "https://cdn.example/x.css" (attr {|link[href*="cdn"]|} "href");
  check "a /_yuka/css sheet is left alone" "/_yuka/css/a-1.css" (attr "link[data-yuka-css]" "href");
  finish ()

let dev_error finish =
  dev_page ();
  dev_send {|{"session":"a","build":2,"page":1,"error":"File a.ml: Error"}|};
  check "the overlay shows the error" "File a.ml: Error" (attr_text "#yuka-dev-error");
  check "no reload" "" (log_read ());
  dev_send {|{"session":"a","build":3,"page":3,"error":null}|};
  check "the overlay goes away" "none" (attr_text "#yuka-dev-error");
  check "then the reload" "assign" (log_read ());
  finish ()

let after_scroll finish =
  setup "";
  document_session_set "yuka-dev-scroll" "250";
  run_dev (Private.dev_script {|{"session":"a","build":1,"page":1,"error":null}|});
  fire_load ();
  check "the scroll position is restored on load" "scroll:250" (log_read ());
  check "and forgotten" "null" (session "yuka-dev-scroll");
  finish ()

let stale_build finish =
  setup "";
  outlet_page ();
  plain_start ();
  ignore (click "#two" "");
  resolve_headers 0 "<p>new</p>" 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b2") |];
  tick (fun () ->
      check "full page load" "assign" (log_read ());
      check "outlet kept" "old" (attr "#old" "id");
      finish ())

let unknown_outlet finish =
  setup "";
  outlet_page ();
  plain_start ();
  ignore (click "#two" "");
  resolve_headers 0 "<p>part</p>" 200 [| ("yuka-outlet", "L9"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "full page load" "assign" (log_read ());
      check "outlet kept" "old" (attr "#old" "id");
      check "not pushed" "/start?x=1" (location_ ());
      finish ())

let bad_title finish =
  setup "";
  outlet_page ();
  plain_start ();
  ignore (click "#two" "");
  resolve_headers 0 {|<p id="new">new</p>|} 200
    [| ("yuka-outlet", "L0"); ("yuka-title", "%E0%A4%A"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "outlet replaced" "new" (attr "#new" "id");
      check "raw title" "%E0%A4%A" (title ());
      check "pushed" "/two" (location_ ());
      finish ())

let act = Action.mutation ~name:"act" ~input:Codec.string ~output:Codec.string
let ask = Action.query ~name:"ask" ~input:Codec.string ~output:Codec.string

let actor_entry =
  runtime_entry ~name:"Actor" (fun json ->
      Result.map
        (fun (_ : int) () ->
          element "button"
            [ on "click" (fun _ -> ignore (Action.call ask "go")) ]
            [ text "act" ])
        (Codec.decode Codec.int json))

let actions_of_stopped_islands finish =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="two" href="/two">two</a>|}
    ^ {|<yuka-island data-name="Actor" data-id="i1" style="display:contents"><button id="outer">act</button></yuka-island><script type="application/json" data-yuka-props="i1">1</script>|}
    ^ {|<yuka-outlet data-k="L0" style="display:contents"><yuka-island data-name="Actor" data-id="i2" style="display:contents"><button id="inner">act</button></yuka-island><script type="application/json" data-yuka-props="i2">2</script></yuka-outlet>|});
  render ~islands:(runtime_registry [ actor_entry ]) ();
  ignore (click "#inner" "");
  ignore (click "#outer" "");
  check "two action calls" "2" (ints (calls ()));
  ignore (click "#two" "");
  let nav = calls () - 1 in
  resolve_headers nav "<p>new</p>" 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "inner island action aborted" "true" (bools (call_aborted 0));
      check "outer island action still running" "false" (bools (call_aborted 1));
      finish ())

let rerender_entry =
  runtime_entry ~name:"Rerender" (fun json ->
      Result.map
        (fun (_ : int) () ->
          let n = State.make 0 in
          hole (fun () ->
              let v = State.get n in
              element "button"
                [ Yuka.attr "id" "b";
                  on "click" (fun _ ->
                      State.set n (v + 1);
                      ignore (Action.call ask "go")) ]
                [ text (string_of_int v) ]))
        (Codec.decode Codec.int json))

let action_survives_own_render finish =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    {|<yuka-island data-name="Rerender" data-id="i1" style="display:contents"><!--[--><button id="b">0</button><!--]--></yuka-island><script type="application/json" data-yuka-props="i1">1</script>|};
  render ~islands:(runtime_registry [ rerender_entry ]) ();
  ignore (click "#b" "");
  tick (fun () ->
      check "the handler's write rendered its button again" "1" (attr_text "#b");
      check "one action call" "1" (ints (calls ()));
      check "the call is not aborted by that render" "false" (bools (call_aborted 0));
      finish ())

let dev_island n =
  {|<yuka-island data-name="Rerender" data-id="i1" style="display:contents"><!--[--><button id="b">0</button><!--]--></yuka-island><script type="application/json" data-yuka-props="i1">|}
  ^ ints n ^ "</script>"

let dev_markup title text island =
  doc title
    ({|<nav><a id="home" href="/">home</a></nav><main><h1 id="h">|} ^ text ^ "</h1>" ^ island ^ "</main>")

let dev_swap_page () =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<nav><a id="home" href="/">home</a></nav><main><h1 id="h">old</h1>|} ^ dev_island 1 ^ "</main>");
  render ~islands:(runtime_registry [ rerender_entry ]) ();
  ignore (click "#b" "");
  run_dev (Private.dev_script {|{"session":"a","build":2,"page":1,"server":1,"error":null}|});
  dev_send {|{"session":"a","build":3,"page":1,"server":3,"error":null}|}

let dev_swap finish =
  dev_swap_page ();
  tick (fun () ->
      check "the island has state" "1" (attr_text "#b");
      let i = calls () - 1 in
      check "a server build fetches the page" "http://localhost/start?x=1" (call_url i);
      check "as a client navigation of the whole page" "-" (call_header i);
      resolve_headers i (dev_markup "new" "new" (dev_island 1)) 200 [| ("yuka-build", "b1") |];
      tick (fun () ->
          check "no reload" "" (log_read ());
          check "the markup is swapped" "new" (attr_text "#h");
          check "the title follows" "new" (title ());
          check "the island outside the change keeps its state" "1" (attr_text "#b");
          check "the panel button stays" "Yuka" (attr_text "#yuka-dev-toggle");
          finish ()))

let move_to : string -> unit = [%mel.raw "function (url) { window.history.pushState(null, '', url) }"]

let dev_swap_moved finish =
  dev_swap_page ();
  tick (fun () ->
      let i = calls () - 1 in
      move_to "/other";
      resolve_headers i (dev_markup "new" "new" (dev_island 1)) 200 [| ("yuka-build", "b1") |];
      tick (fun () ->
          check "the answer for the page left behind is not used" "old" (attr_text "#h");
          check "the page now shown is fetched" "http://localhost/other" (call_url (calls () - 1));
          finish ()))

let dev_swap_island finish =
  dev_swap_page ();
  tick (fun () ->
      resolve_headers (calls () - 1) (dev_markup "new" "new" (dev_island 2)) 200 [| ("yuka-build", "b1") |];
      tick (fun () ->
          check "new island props: a reload" "assign" (log_read ());
          check "nothing swapped" "old" (attr_text "#h");
          finish ()))

let dev_swap_build finish =
  dev_swap_page ();
  tick (fun () ->
      resolve_headers (calls () - 1) (dev_markup "new" "new" (dev_island 1)) 200 [| ("yuka-build", "b2") |];
      tick (fun () ->
          check "a new client build: a reload" "assign" (log_read ());
          check "nothing swapped" "old" (attr_text "#h");
          finish ()))

let dev_swap_down finish =
  dev_swap_page ();
  tick (fun () ->
      reject_call (calls () - 1);
      tick (fun () ->
          check "no answer: a reload" "assign" (log_read ());
          finish ()))

let dev_swap_error finish =
  dev_page ();
  dev_send {|{"session":"a","build":3,"page":1,"server":3,"error":"File a.ml: Error"}|};
  check "the overlay shows the error" "File a.ml: Error" (attr_text "#yuka-dev-error");
  check "no fetch while the build fails" "0" (ints (calls ()));
  finish ()

external register : m -> runtime_entry = "register" [@@mel.get]

let here : string -> string = [%mel.raw {|function (f) { return require("path").join(__dirname, f) }|}]

let hot_import : string array -> (string -> unit) -> unit =
  [%mel.raw
    {|function (files, k) {
  var p = require("path"), f = globalThis.__yuka_dev.hot;
  if (typeof f !== "function") return k("no hot hook");
  f(files.map(function (x) { return p.join(__dirname, x) })).then(function (r) { k(String(r)) }, function (e) { k("hot: " + e.message) });
}|}]

let hot_files files k = hot_import files (fun r -> try k r with e -> !fail_hook e)

let catch_warnings : unit -> unit =
  [%mel.raw
    {|function () {
  if (!globalThis.__warnSaved) globalThis.__warnSaved = console.warn;
  var w = globalThis.__warnSaved;
  globalThis.__warn = [];
  console.warn = function (m) { if (String(m).indexOf("yuka") === 0) globalThis.__warn.push(String(m)); else w.apply(console, arguments) };
}|}]

let warned : unit -> string = [%mel.raw {|function () { return globalThis.__warn.join("|") }|}]

let hot_island =
  {|<yuka-island data-name="Hot" data-id="i1" style="display:contents"><!--[--><button id="hb" data-run="0">a 0 0 </button><!--]--></yuka-island><script type="application/json" data-yuka-props="i1">1</script>|}

let hot_start k =
  setup "";
  catch_warnings ();
  set_body
    ("<main>" ^ hot_island
   ^ {|<yuka-island data-name="Rerender" data-id="i2" style="display:contents"><!--[--><button id="b">0</button><!--]--></yuka-island><script type="application/json" data-yuka-props="i2">1</script>|}
   ^ "</main>");
  let registry =
    Yuka.runtime_registry
      ~lazy_entries:
        [ runtime_lazy_entry ~name:"Hot" (fun () -> runtime_promise_map register (import (here "hot_a.js"))) ]
      [ rerender_entry ]
  in
  render ~islands:registry ~navigation:false ();
  until "the island loads" (fun () -> attr_text "#hb" = "a 0 0 ")
    (fun () ->
      ignore (click "#hb" "");
      ignore (click "#b" "");
      until "the island has state" (fun () -> attr_text "#hb" = "a 1 1 x")
        (fun () ->
          check "the other island has state" "1" (attr_text "#b");
          k registry)
        100)
    100

let hot_keeps finish =
  hot_start (fun _ ->
      hot_files [| "hot_b.js" |] (fun swapped ->
          check "an island module is swapped" "true" swapped;
          check "new markup; kept States keep their values, the other State starts again" "b 1 0 x" (attr_text "#hb");
          check "the other island keeps its state" "1" (attr_text "#b");
          check "a kept State of a hole that ran again keeps its last value" "1" (attr "#hb" "data-run");
          check "no warning, also no hydration mismatch" "" (warned ());
          ignore (click "#hb" "");
          tick (fun () ->
              check "the new island runs" "b 2 1 xx" (attr_text "#hb");
              finish ())))

let hot_type finish =
  hot_start (fun _ ->
      hot_files [| "hot_c.js" |] (fun swapped ->
          check "an island module is swapped" "true" swapped;
          check "a kept State whose type changed starts again; the next one keeps its value" "c - 0 x"
            (attr_text "#hb");
          check "a warning names the island and the State" "true"
            (bools (String.starts_with ~prefix:"yuka dev: island Hot: kept State 1 starts again: " (warned ())));
          finish ()))

let hot_not_island finish =
  hot_start (fun _ ->
      hot_files [| "hot_b.js"; "hot_plain.js" |] (fun swapped ->
          check "a module that is not an island: no swap" "false" swapped;
          check "the island keeps its code and state" "a 1 1 x" (attr_text "#hb");
          finish ()))

let hot_fails finish =
  hot_start (fun _ ->
      hot_files [| "hot_fail.js" |] (fun swapped ->
          check "an island that fails to start again: the swap fails, so the page reloads" "false" swapped;
          finish ()))

let hot_next_start finish =
  hot_start (fun registry ->
      hot_files [| "hot_b.js" |] (fun swapped ->
          check "an island module is swapped" "true" swapped;
          Yuka.stop ();
          set_body ("<main>" ^ hot_island ^ "</main>");
          render ~islands:registry ~navigation:false ();
          until "a later start of the island uses the new module" (fun () -> attr_text "#hb" = "b 0 0 ") finish 100))

let fake_hot : bool -> unit =
  [%mel.raw
    {|function (answer) {
  globalThis.__hot = [];
  window.__yuka_dev = { hot: function (urls) { globalThis.__hot.push(urls.join(",")); return Promise.resolve(answer) } };
}|}]

let hot_calls : unit -> string = [%mel.raw {|function () { return globalThis.__hot.join("|") }|}]

let dev_hot_page answer =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<nav><a id="home" href="/">home</a></nav><main><h1 id="h">old</h1>|} ^ dev_island 1 ^ "</main>");
  render ~islands:(runtime_registry [ rerender_entry ]) ();
  fake_hot answer;
  run_dev
    (Private.dev_script ~islands:[ "/_yuka/app/demo/client/../shared/hot.js" ]
       {|{"session":"a","build":2,"page":1,"server":1,"files":[],"error":null}|})

let dev_hot finish =
  dev_hot_page true;
  dev_send
    {|{"session":"a","build":3,"from":1,"page":3,"server":1,"files":["demo/shared/hot.js","demo/static/s.css"],"error":null}|};
  tick (fun () ->
      check "the changed island module is imported again at a new URL" "/_yuka/app/demo/shared/hot.js?v=3"
        (hot_calls ());
      let i = calls () - 1 in
      check "then the page is fetched" "-" (call_header i);
      resolve_headers i (dev_markup "new" "new" (dev_island 1)) 200 [| ("yuka-build", "b2") |];
      tick (fun () ->
          check "no reload" "" (log_read ());
          check "the markup is swapped" "new" (attr_text "#h");
          check "the page takes the new build" "b2" (attr "meta[name=yuka-build]" "content");
          finish ()))

let dev_hot_other finish =
  dev_hot_page true;
  dev_send
    {|{"session":"a","build":3,"from":1,"page":3,"server":1,"files":["demo/shared/hot.js","demo/client/main.js"],"error":null}|};
  check "a changed module that is not an island reloads" "assign" (log_read ());
  check "nothing is imported" "" (hot_calls ());
  finish ()

let dev_hot_refused finish =
  dev_hot_page false;
  dev_send {|{"session":"a","build":3,"from":1,"page":3,"server":1,"files":["demo/shared/hot.js"],"error":null}|};
  tick (fun () ->
      check "the module is imported" "/_yuka/app/demo/shared/hot.js?v=3" (hot_calls ());
      check "the runtime refuses it: a reload" "assign" (log_read ());
      finish ())

let dev_hot_missed finish =
  dev_hot_page true;
  dev_send {|{"session":"a","build":4,"from":3,"page":4,"server":1,"files":["demo/shared/hot.js"],"error":null}|};
  check "a tab that missed a client build reloads" "assign" (log_read ());
  check "nothing is imported" "" (hot_calls ());
  finish ()

let dev_hot_twice finish =
  dev_hot_page true;
  dev_send {|{"session":"a","build":3,"from":1,"page":3,"server":1,"files":["demo/shared/hot.js"],"error":null}|};
  dev_send {|{"session":"a","build":4,"from":3,"page":4,"server":1,"files":["demo/shared/hot.js"],"error":null}|};
  check "a client build during the swap of the last one reloads" "assign" (log_read ());
  check "one import" "/_yuka/app/demo/shared/hot.js?v=3" (hot_calls ());
  tick finish

let dev_swap_server_children finish =
  dev_swap_page ();
  tick (fun () ->
      let island =
        {|<yuka-island data-name="Rerender" data-id="i1" style="display:contents"><!--[--><button id="b">0</button><!--[$--><p>new</p><!--]--><!--]--></yuka-island><script type="application/json" data-yuka-props="i1">1</script>|}
      in
      resolve_headers (calls () - 1) (dev_markup "new" "new" island) 200 [| ("yuka-build", "b1") |];
      tick (fun () ->
          check "an island with children from the server: a reload" "assign" (log_read ());
          finish ()))

let not_a_page status type_ finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  let before = body_html () in
  ignore (click "#a" "");
  resolve_with 0 (doc "Err" (page "<p>err</p>")) "" status type_;
  tick (fun () ->
      check "full page load" "assign" (log_read ());
      check "body kept" before (body_html ());
      check "not pushed" "/start?x=1" (location_ ());
      finish ())

let fire : string -> string -> unit =
  [%mel.raw
    "function (sel, name) { document.querySelector(sel).dispatchEvent(new window.MouseEvent(name, { bubbles: true })) }"]

let prefetch_header : int -> string =
  [%mel.raw "function (i) { return String(globalThis.__calls[i].init.headers['Yuka-Prefetch']) }"]

let advance : int -> unit = [%mel.raw "function (ms) { globalThis.__now += ms }"]

let save_data : unit -> unit =
  [%mel.raw "function () { Object.defineProperty(window.navigator, 'connection', { value: { saveData: true }, configurable: true }) }"]

let stub_observer : unit -> unit =
  [%mel.raw
    {|function () {
  const seen = globalThis.__observed = [];
  const gone = globalThis.__unobserved = [];
  globalThis.__observeCount = 0;
  window.IntersectionObserver = function (cb, options) {
    globalThis.__observerMargin = options && options.rootMargin;
    this.cb = cb;
    this.observe = function (el) { globalThis.__observeCount++; seen.push({ el: el, cb: cb, o: this }); };
    this.unobserve = function (el) { gone.push(el.id); };
    this.disconnect = function () { seen.length = 0; };
  };
}|}]

let observed : unit -> string =
  [%mel.raw "function () { return globalThis.__observed.map(function (x) { return x.el.id }).join(',') }"]

let observe_count : unit -> int = [%mel.raw "function () { return globalThis.__observeCount }"]
let unobserved : unit -> string = [%mel.raw "function () { return globalThis.__unobserved.join(',') }"]
let observer_margin : unit -> string = [%mel.raw "function () { return String(globalThis.__observerMargin) }"]

let crossing : string -> bool -> unit =
  [%mel.raw
    {|function (id, inside) {
  const x = globalThis.__observed.find(function (x) { return x.el.id === id; });
  x.cb([{ isIntersecting: inside, target: x.el }]);
}|}]

let intersect id = crossing id true
let leave id = crossing id false

let call_priority : int -> string =
  [%mel.raw "function (i) { return String(globalThis.__calls[i].init.priority) }"]

let stub_transition : unit -> unit =
  [%mel.raw
    {|function () {
  document.startViewTransition = function (cb) {
    globalThis.__log.push("vt:" + document.documentElement.getAttribute("data-yuka-nav"));
    cb();
    return { ready: Promise.reject(new Error("Transition was skipped")), finished: Promise.resolve() };
  };
}|}]

let nav_attr : unit -> string =
  [%mel.raw "function () { return String(document.documentElement.getAttribute('data-yuka-nav')) }"]

let prefetch_cache : int -> string =
  [%mel.raw "function (i) { return String(globalThis.__calls[i].init.cache) }"]

let wait ms f = set_timeout (fun () -> try f () with e -> !fail_hook e) ms
let links = page {|<a id="l" href="/two">two</a><a id="m" href="/three">three</a>|}
let level l = {|<meta name="yuka-prefetch" content="|} ^ l ^ {|">|}
let cached text max_age = (text, [| ("cache-control", "private, max-age=" ^ ints max_age) |])

let hover_prefetch finish =
  setup links;
  plain_start ();
  fire "#l" "pointerover";
  wait 10 (fun () ->
      check "no fetch before 50 ms" "0" (ints (calls ()));
      wait 60 (fun () ->
          check "one prefetch" "1" (ints (calls ()));
          check "prefetch header" "hover" (prefetch_header 0);
          check "a prefetch skips the HTTP cache" "no-store" (prefetch_cache 0);
          check "outlet keys" "-" (call_header 0);
          check "click is intercepted" "true" (bools (click "#l" ""));
          check "the click uses the prefetch" "1" (ints (calls ()));
          resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
          tick (fun () ->
              check "page shown" (page "<p>two</p>") (body_html ());
              check "pushed" "/two" (location_ ());
              check "a navigation has no prefetch header" "1" (ints (calls ()));
              finish ())))

let hover_out finish =
  setup links;
  plain_start ();
  fire "#l" "pointerover";
  wait 20 (fun () ->
      fire "#l" "pointerout";
      wait 80 (fun () ->
          check "no prefetch after leaving" "0" (ints (calls ()));
          fire "#l" "focusin";
          wait 80 (fun () ->
              check "focus prefetches" "1" (ints (calls ()));
              finish ())))

let not_prefetched finish =
  List.iter
    (fun (name, link) ->
      setup (page link);
      plain_start ();
      fire "#l" "pointerdown";
      check (name ^ ": no prefetch") "0" (ints (calls ())))
    [ ("off", {|<a id="l" href="/a" data-yuka-prefetch="off">x</a>|});
      ("download", {|<a id="l" href="/a" download>x</a>|});
      ("other origin", {|<a id="l" href="http://example.com/a">x</a>|});
      ("target blank", {|<a id="l" href="/a" target="_blank">x</a>|});
      ("reload", {|<a id="l" href="/a" data-yuka-reload>x</a>|}) ];
  setup links;
  save_data ();
  plain_start ();
  fire "#l" "pointerdown";
  check "save data: no prefetch" "0" (ints (calls ()));
  setup (level "off" ^ links);
  plain_start ();
  fire "#l" "pointerdown";
  check "prefetch off: no prefetch" "0" (ints (calls ()));
  check "prefetch off: click still navigates" "true" (bools (click "#l" ""));
  check "one navigation" "1" (ints (calls ()));
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  fire "#l" "touchstart";
  check "pointer down prefetches at once, once" "1" (ints (calls ()));
  finish ()

let visible finish =
  setup (page {|<a id="v" href="/two" data-yuka-prefetch="visible">v</a><a id="h" href="/three">h</a>|});
  stub_observer ();
  plain_start ();
  check "below Visible no link is observed, data-yuka-prefetch=visible included" "" (observed ());
  check "and nothing is fetched" "0" (ints (calls ()));
  setup (level "visible" ^ page {|<a id="v" href="/two">v</a><a id="o" href="/three" data-yuka-prefetch="off">o</a>|});
  stub_observer ();
  plain_start ();
  check "visible mode observes every link" "v,o" (observed ());
  intersect "o";
  check "off still wins" "0" (ints (calls ()));
  intersect "v";
  check "a visible link prefetches" "1" (ints (calls ()));
  check "a visible prefetch names its trigger" "visible" (prefetch_header 0);
  intersect "v";
  check "a link in flight is not prefetched again" "1" (ints (calls ()));
  finish ()

let numbered n = List.init n (fun i -> "p" ^ ints i)

let visible_page ids =
  setup (level "visible" ^ page (String.concat "" (List.map (fun id -> {|<a id="|} ^ id ^ {|" href="/|} ^ id ^ {|">x</a>|}) ids)));
  stub_observer ();
  plain_start ();
  List.iter intersect ids

let urls from = String.concat "," (List.init (calls () - from) (fun i -> call_url (from + i)))

let visible_limit finish =
  visible_page (numbered 6);
  check "a 200px margin" "200px" (observer_margin ());
  check "4 requests open" "http://localhost/p0,http://localhost/p1,http://localhost/p2,http://localhost/p3" (urls 0);
  check "started links are no longer observed, waiting ones are" "p0,p1,p2,p3" (unobserved ());
  resolve_call 0 (doc "P0" (page "")) "";
  tick (fun () ->
      check "a settled prefetch starts the newest waiting link" "http://localhost/p5" (urls 4);
      check "observed until its request starts" "p0,p1,p2,p3,p5" (unobserved ());
      reject_call 1;
      tick (fun () ->
          check "a failed prefetch starts the next" "http://localhost/p4" (urls 5);
          finish ()))

let visible_leaves finish =
  visible_page (numbered 6);
  leave "p5";
  resolve_call 0 (doc "P0" (page "")) "";
  tick (fun () ->
      check "a link that left the view is not fetched" "http://localhost/p4" (urls 4);
      resolve_call 1 (doc "P1" (page "")) "";
      tick (fun () ->
          check "nothing else waits" "5" (ints (calls ()));
          finish ()))

let visible_no_eviction finish =
  visible_page (numbered 34);
  check "4 requests open" "4" (ints (calls ()));
  check "waiting links evict nothing" "false" (bools (call_aborted 0));
  finish ()

let intent_skips_limit finish =
  setup (level "visible" ^ page ({|<a id="x" href="/x">x</a>|} ^ String.concat "" (List.map (fun id -> {|<a id="|} ^ id ^ {|" href="/|} ^ id ^ {|">x</a>|}) (numbered 4))));
  stub_observer ();
  plain_start ();
  List.iter intersect (numbered 4);
  fire "#x" "pointerdown";
  check "an intent prefetch starts with 4 open" "http://localhost/x" (urls 4);
  check "a visible request has low priority" "low" (call_priority 0);
  check "an intent request has none" "undefined" (call_priority 4);
  ignore (click "#p0" "");
  ignore (click "#x" "");
  Browser.navigate "/y";
  check "a navigation has none" "undefined" (call_priority 5);
  finish ()

let hover_queued finish =
  visible_page (numbered 6);
  fire "#p4" "pointerover";
  wait 60 (fun () ->
      check "a hover starts a waiting link at once" "http://localhost/p4" (urls 4);
      check "at intent priority" "undefined" (call_priority 4);
      check "and it is no longer observed" "p0,p1,p2,p3,p4" (unobserved ());
      reject_call 4;
      tick (fun () ->
          resolve_call 0 (doc "P0" (page "")) "";
          resolve_call 1 (doc "P1" (page "")) "";
          tick (fun () ->
              check "it left the queue: a failed hover request is not sent again" "http://localhost/p5" (urls 5);
              resolve_call 2 (doc "P2" (page "")) "";
              tick (fun () ->
                  check "no second request" "6" (ints (calls ()));
                  finish ()))))

let click_queued finish =
  visible_page (numbered 6);
  ignore (click "#p5" "");
  check "the click fetches" "http://localhost/p5" (urls 4);
  check "as a navigation" "undefined" (prefetch_header 4);
  resolve_call 0 (doc "P0" (page "")) "";
  tick (fun () ->
      check "the clicked link left the queue" "http://localhost/p4" (urls 5);
      resolve_call 4 (doc "P5" (page "<p>five</p>")) "";
      tick (fun () ->
          check "shown" "/p5" (location_ ());
          check "one request for the click" "6" (ints (calls ()));
          finish ()))

let action_rewatches finish =
  visible_page (numbered 6);
  let _ = Action.call act "x" in
  resolve_with 4 {|{"ok":"y"}|} "" 200 "application/json";
  tick (fun () ->
      check "the links are observed again" "12" (ints (observe_count ()));
      List.iter intersect (numbered 6);
      check "4 new requests" "http://localhost/p0,http://localhost/p1,http://localhost/p2,http://localhost/p3" (urls 5);
      resolve_call 5 (doc "P0" (page "")) "";
      tick (fun () ->
          check "2 wait, the newest starts next" "http://localhost/p5" (urls 9);
          finish ()))

let page_level finish =
  List.iter
    (fun (meta, expected) ->
      setup (meta ^ page {|<a id="v" href="/two">v</a><a id="h" href="/three">h</a>|});
      stub_observer ();
      plain_start ();
      check (meta ^ ": observed") expected (observed ()))
    [ ("", ""); (level "hover", ""); (level "eager", ""); (level "visible", "v,h"); (level "off", "") ];
  finish ()

let refusal level = [| ("yuka-prefetch", level) |]

let refused_then_click finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  resolve_headers 0 "" 204 (refusal "off");
  tick (fun () ->
      check "a refusal is not shown and loads nothing" "/start?x=1|" (location_ () ^ "|" ^ log_read ());
      ignore (click "#l" "");
      check "the click fetches" "2" (ints (calls ()));
      check "as a navigation" "undefined" (prefetch_header 1);
      resolve_call 1 (doc "Two" (page "<p>two</p>")) "";
      tick (fun () ->
          check "shown" "/two" (location_ ());
          check "body" (page "<p>two</p>") (body_html ());
          check "a client navigation, no full load" "scroll:0" (log_read ());
          finish ()))

let refused_while_waiting finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  ignore (click "#l" "");
  check "the click waits for the prefetch" "1" (ints (calls ()));
  resolve_headers 0 "" 204 (refusal "off");
  tick (fun () ->
      check "then fetches as a navigation" "2|undefined" (ints (calls ()) ^ "|" ^ prefetch_header 1);
      resolve_call 1 (doc "Two" (page "<p>two</p>")) "";
      tick (fun () ->
          check "shown" "/two" (location_ ());
          check "a client navigation, no full load" "scroll:0" (log_read ());
          finish ()))

let refused_off finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  resolve_headers 0 "" 204 (refusal "off");
  tick (fun () ->
      fire "#l" "pointerdown";
      fire "#l" "focusin";
      wait 60 (fun () ->
          check "no trigger fetches an off URL again" "1" (ints (calls ()));
          fire "#m" "pointerdown";
          check "another URL still prefetches" "http://localhost/three" (urls 1);
          let _ = Action.call act "x" in
          resolve_with 2 {|{"ok":"y"}|} "" 200 "application/json";
          tick (fun () ->
              fire "#l" "pointerdown";
              check "also after an action" "3" (ints (calls ()));
              finish ())))

let refused_visible finish =
  setup (level "visible" ^ links);
  stub_observer ();
  plain_start ();
  intersect "l";
  resolve_headers 0 "" 204 (refusal "hover");
  tick (fun () ->
      intersect "l";
      check "no visible prefetch above the level" "1" (ints (calls ()));
      fire "#l" "pointerdown";
      check "a press at the level fetches" "2|hover" (ints (calls ()) ^ "|" ^ prefetch_header 1);
      finish ())

let refused_pumps finish =
  visible_page (numbered 6);
  resolve_headers 0 "" 204 (refusal "hover");
  tick (fun () ->
      check "a refusal starts the newest waiting link" "http://localhost/p5" (urls 4);
      finish ())

let refused_kept_after_action finish =
  setup (level "visible" ^ links);
  stub_observer ();
  plain_start ();
  intersect "l";
  resolve_headers 0 "" 204 (refusal "hover");
  tick (fun () ->
      let _ = Action.call act "x" in
      resolve_with 1 {|{"ok":"y"}|} "" 200 "application/json";
      tick (fun () ->
          intersect "l";
          check "after an action the refused link is not fetched again" "2" (ints (calls ()));
          finish ()))

let refused_kept_across_outlets finish =
  setup (level "visible" ^ links);
  stub_observer ();
  plain_start ();
  intersect "l";
  resolve_headers 0 "" 204 (refusal "hover");
  tick (fun () ->
      ignore (click "#m" "");
      resolve_call 1 (doc "Three" {|<yuka-outlet data-k="L0"><a id="l" href="/two">two</a></yuka-outlet>|}) "";
      tick (fun () ->
          intersect "l";
          check "the refused link is not fetched again" "2" (ints (calls ()));
          fire "#l" "pointerdown";
          check "a press still fetches, with the new outlet keys" "3|L0" (ints (calls ()) ^ "|" ^ call_header 2);
          finish ()))

let refused_bound finish =
  let ids = List.init 201 (fun i -> "q" ^ ints i) in
  setup (page (String.concat "" (List.map (fun id -> {|<a id="|} ^ id ^ {|" href="/|} ^ id ^ {|">x</a>|}) ids)));
  plain_start ();
  let rec refuse i = function
    | [] ->
        fire "#q0" "pointerdown";
        check "after 200 remembered levels the table starts again" "http://localhost/q0" (urls 201);
        finish ()
    | id :: rest ->
        fire ("#" ^ id) "pointerdown";
        resolve_headers i "" 204 (refusal "off");
        tick (fun () -> refuse (i + 1) rest)
  in
  refuse 0 ids

let empty_204 finish =
  setup links;
  plain_start ();
  fire "#m" "pointerdown";
  resolve_headers 0 "" 204 [||];
  tick (fun () ->
      fire "#l" "pointerdown";
      ignore (click "#l" "");
      resolve_headers 1 "" 204 [||];
      tick (fun () ->
          check "a 204 with no level: the waiting click fetches as a navigation" "3|undefined" (ints (calls ()) ^ "|" ^ prefetch_header 2);
          resolve_call 2 (doc "Two" (page "<p>two</p>")) "";
          tick (fun () ->
              check "shown, no full load" "/two|scroll:0" (location_ () ^ "|" ^ log_read ());
              Browser.navigate "/three";
              check "a 204 with no level is not kept" "4|undefined" (ints (calls ()) ^ "|" ^ prefetch_header 3);
              finish ())))

let warmed : unit -> string =
  [%mel.raw
    {|function () {
  return Array.from(document.head.querySelectorAll("link[rel=modulepreload], link[rel=prefetch]"), function (l) {
    return l.rel + ":" + l.getAttribute("href");
  }).join(",");
}|}]

let assets links = doc "Page" (page (String.concat "" links ^ "<p>x</p>"))
let preload href = {|<link rel="modulepreload" href="|} ^ href ^ {|">|}
let sheet href = {|<link rel="stylesheet" href="|} ^ href ^ {|" data-yuka-css>|}

let intent_warms finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  resolve_call 0 (assets [ preload "/a.js?x=1&amp;y=2"; preload "/b.js"; sheet "/s.css" ]) "";
  tick (fun () ->
      check "an intent answer warms its chunks and sheets"
        "modulepreload:http://localhost/a.js?x=1&y=2,modulepreload:http://localhost/b.js,prefetch:http://localhost/s.css"
        (warmed ());
      fire "#m" "pointerdown";
      resolve_call 1 (assets [ preload "/b.js"; preload "/c.js"; sheet "/s.css" ]) "";
      tick (fun () ->
          check "a URL is warmed once"
            "modulepreload:http://localhost/a.js?x=1&y=2,modulepreload:http://localhost/b.js,prefetch:http://localhost/s.css,modulepreload:http://localhost/c.js"
            (warmed ());
          finish ()))

let nothing_to_warm finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  fire "#m" "pointerdown";
  resolve_call 0 (assets []) "";
  reject_call 1;
  tick (fun () ->
      check "an answer with no links and a failed prefetch warm nothing" "" (warmed ());
      finish ())

let warm_unescapes finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  resolve_call 0 (assets [ preload "/e.js?a=&lt;&quot;&amp;lt;" ]) "";
  tick (fun () ->
      check "each entity is decoded once" "modulepreload:http://localhost/e.js?a=%3C%22&lt;" (warmed ());
      finish ())

let warm_relative finish =
  setup (page {|<a id="d" href="/dir/page">d</a>|});
  plain_start ();
  fire "#d" "pointerdown";
  resolve_call 0 (assets [ preload "x.js" ]) "";
  tick (fun () ->
      check "a relative href is resolved against the answer URL" "modulepreload:http://localhost/dir/x.js" (warmed ());
      finish ())

let warm_skips_page_links finish =
  setup links;
  set_head ({|<title>start</title>|} ^ sheet "/s.css");
  plain_start ();
  fire "#l" "pointerdown";
  resolve_call 0 (assets [ sheet "/s.css"; preload "/a.js" ]) "";
  tick (fun () ->
      check "a sheet already in the page is not warmed" "modulepreload:http://localhost/a.js" (warmed ());
      finish ())

let warm_only_shown finish =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body (page {|<a id="a" href="/a">a</a><a id="b" href="/b">b</a><a id="c" href="/c">c</a>|});
  plain_start ();
  fire "#a" "pointerdown";
  fire "#b" "pointerdown";
  fire "#c" "pointerdown";
  let text = assets [ preload "/x.js" ] in
  resolve_with 0 text "" 200 "text/plain";
  resolve_with 1 text "" 302 "text/html";
  resolve_headers 2 text 200 [| ("yuka-build", "b2") |];
  tick (fun () ->
      check "text/plain, 302 and another build warm nothing" "" (warmed ());
      finish ())

let warm_bad_href finish =
  setup links;
  plain_start ();
  fire "#m" "pointerdown";
  resolve_call 0 (assets [ preload "http://["; preload "/ok.js" ]) "";
  tick (fun () ->
      check "a bad href is skipped, the others warm" "modulepreload:http://localhost/ok.js" (warmed ());
      fire "#l" "pointerdown";
      ignore (click "#l" "");
      resolve_call 1 (doc "Two" (page {|<link rel="modulepreload" href="http://["><p>two</p>|})) "";
      tick (fun () ->
          check "a click that waits on an answer with a bad href completes" "/two" (location_ ());
          finish ()))

let press_then_click finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  ignore (click "#l" "");
  resolve_call 0 (assets [ preload "/a.js"; sheet "/s.css" ]) "";
  tick (fun () ->
      check "the click completes" "/two" (location_ ());
      check "a waited answer is not warmed" "" (warmed ());
      finish ())

let visible_warms_on_intent finish =
  setup (level "visible" ^ links);
  stub_observer ();
  plain_start ();
  intersect "l";
  intersect "m";
  resolve_call 0 (assets [ preload "/a.js" ]) "";
  tick (fun () ->
      check "a visible answer warms nothing" "" (warmed ());
      fire "#l" "pointerdown";
      check "an intent on an answered visible prefetch warms at once" "modulepreload:http://localhost/a.js" (warmed ());
      fire "#m" "pointerdown";
      check "no new request" "2" (ints (calls ()));
      resolve_call 1 (assets [ preload "/b.js" ]) "";
      tick (fun () ->
          check "an intent on a visible prefetch in flight warms when it arrives"
            "modulepreload:http://localhost/a.js,modulepreload:http://localhost/b.js" (warmed ());
          finish ()))

let waiting_save_data finish =
  visible_page (numbered 6);
  save_data ();
  resolve_call 0 (doc "P0" (page "")) "";
  tick (fun () ->
      check "a waiting link does not start under saveData" "4" (ints (calls ()));
      finish ())

let max_age_cache finish =
  setup links;
  plain_start ();
  ignore (click "#l" "");
  let text, headers = cached (doc "Two" (page {|<a id="m" href="/three">three</a><a id="l" href="/two">two</a>|})) 60 in
  resolve_headers 0 text 200 headers;
  tick (fun () ->
      ignore (click "#m" "");
      resolve_call 1 (doc "Three" (page {|<a id="l" href="/two">two</a>|})) "";
      tick (fun () ->
          advance 59000;
          ignore (click "#l" "");
          check "within max-age: no fetch" "2" (ints (calls ()));
          check "shown from the cache" "/two" (location_ ());
          check "title from the cache" "Two" (title ());
          ignore (click "#m" "");
          resolve_call 2 (doc "Three" (page {|<a id="l" href="/two">two</a>|})) "";
          tick (fun () ->
              advance 2000;
              ignore (click "#l" "");
              check "after max-age: one fetch" "4" (ints (calls ()));
              finish ())))

let back_forward_cache finish =
  setup links;
  plain_start ();
  ignore (click "#l" "");
  let text, headers = cached (doc "Two" (page "<p>two</p>")) 60 in
  resolve_headers 0 text 200 headers;
  tick (fun () ->
      back (fun () ->
          check "the start page is fetched" "2" (ints (calls ()));
          resolve_call 1 (doc "start" links) "";
          tick (fun () ->
              forward (fun () ->
                  check "forward uses the cache" "2" (ints (calls ()));
                  check "shown" (page "<p>two</p>") (body_html ());
                  finish ()))))

let no_store_once finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  resolve_call 0 (doc "Two" (page {|<a id="m" href="/three">three</a><a id="l" href="/two">two</a>|})) "";
  tick (fun () ->
      advance 9000;
      ignore (click "#l" "");
      check "a prefetch is used within 10 s" "1" (ints (calls ()));
      ignore (click "#m" "");
      resolve_call 1 (doc "Three" (page {|<a id="l" href="/two">two</a>|})) "";
      tick (fun () ->
          ignore (click "#l" "");
          check "used once only" "3" (ints (calls ()));
          setup links;
          plain_start ();
          fire "#l" "pointerdown";
          resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
          tick (fun () ->
              advance 11000;
              ignore (click "#l" "");
              check "an old prefetch is not used" "2" (ints (calls ()));
              finish ())))

let rerendered_call_aborted_by_outlet finish =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="two" href="/two">two</a>|}
    ^ {|<yuka-outlet data-k="L0" style="display:contents"><yuka-island data-name="Rerender" data-id="i1" style="display:contents"><!--[--><button id="b">0</button><!--]--></yuka-island><script type="application/json" data-yuka-props="i1">1</script></yuka-outlet>|});
  render ~islands:(runtime_registry [ rerender_entry ]) ();
  ignore (click "#b" "");
  tick (fun () ->
      check "not aborted by the render" "false" (bools (call_aborted 0));
      ignore (click "#two" "");
      resolve_headers 1 "<p>new</p>" 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
      tick (fun () ->
          check "aborted when the outlet stops its island" "true" (bools (call_aborted 0));
          finish ()))

let leaver_entry action =
  runtime_entry ~name:"Leaver" (fun json ->
      Result.map
        (fun (_ : int) () ->
          element "button"
            [ Yuka.attr "id" "go";
              on "click" (fun _ ->
                  ignore (Action.call action "go");
                  Browser.navigate "/two") ]
            [ text "go" ])
        (Codec.decode Codec.int json))

let call_then_navigate ~entry ~aborted finish =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="l" href="/two">two</a>|}
    ^ {|<yuka-outlet data-k="L0" style="display:contents"><yuka-island data-name="Leaver" data-id="i1" style="display:contents"><button id="go">go</button></yuka-island><script type="application/json" data-yuka-props="i1">1</script></yuka-outlet>|});
  render ~islands:(runtime_registry [ entry ]) ();
  fire "#l" "pointerdown";
  resolve_headers 0 "<p>new</p>" 200
    [| ("yuka-outlet", "L0"); ("yuka-build", "b1"); ("cache-control", "private, max-age=60") |];
  tick (fun () ->
      ignore (click "#go" "");
      let action = calls () - 1 in
      tick (fun () ->
          check "the page changed" "/two" (location_ ());
          check "the call of the stopped island" aborted (bools (call_aborted action));
          finish ()))

let set_outlet_key : string -> unit =
  [%mel.raw "function (k) { document.querySelector('yuka-outlet').setAttribute('data-k', k) }"]

let keys_miss finish =
  setup (page {|<a id="l" href="/two">two</a><yuka-outlet data-k="L0"><p>x</p></yuka-outlet>|});
  plain_start ();
  fire "#l" "pointerdown";
  check "prefetch keys" "L0" (call_header 0);
  set_outlet_key "L1";
  ignore (click "#l" "");
  check "other keys: a new fetch" "2" (ints (calls ()));
  check "new keys" "L1" (call_header 1);
  finish ()

let cached_stale_build finish =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body links;
  plain_start ();
  fire "#l" "pointerdown";
  resolve_headers 0 "<p>new</p>" 200 [| ("yuka-build", "b2") |];
  tick (fun () ->
      log_clear ();
      ignore (click "#l" "");
      check "no new fetch" "1" (ints (calls ()));
      tick (fun () ->
          check "another build is a full load" "assign" (log_read ());
          finish ()))

let swap_keeps_actions finish =
  setup links;
  plain_start ();
  let saved = Action.call act "x" in
  ignore (click "#l" "");
  resolve_call 1 (doc "Two" (page "<p>two</p>")) "";
  tick (fun () ->
      check "the whole page was swapped" (page "<p>two</p>") (body_html ());
      check "the call is not aborted" "false" (bools (call_aborted 0));
      resolve_with 0 {|{"ok":"y"}|} "" 200 "application/json";
      tick (fun () ->
          check "the call gets its answer" "true" (bools (Async.status saved = Async.Done (Ok "y")));
          let _ = Action.call act "z" in
          Yuka.stop ();
          check "Yuka.stop aborts a call in flight" "true" (bools (call_aborted 2));
          finish ()))

let swap_aborts_island_queries finish =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="two" href="/two">two</a>|}
    ^ {|<yuka-island data-name="Actor" data-id="i1" style="display:contents"><button id="outer">act</button></yuka-island><script type="application/json" data-yuka-props="i1">1</script>|});
  render ~islands:(runtime_registry [ actor_entry ]) ();
  ignore (click "#outer" "");
  ignore (click "#two" "");
  resolve_call 1 (doc "Two" (page "<p>two</p>")) "";
  tick (fun () ->
      check "the whole page was swapped" (page "<p>two</p>") (body_html ());
      check "the query of the island it stopped is aborted" "true" (bools (call_aborted 0));
      finish ())

let keeper_entry name =
  runtime_entry ~name (fun json ->
      match json with
      | `Assoc fields ->
          Result.map
            (fun (n : int State.read) () ->
              let clicks = State.make 0 in
              element "button"
                [ Yuka.attr "id" "k";
                  on "click" (fun _ ->
                      State.update clicks succ;
                      ignore (Action.call ask "go")) ]
                [ hole (fun () -> text (string_of_int (State.get clicks) ^ "/" ^ string_of_int (State.get n))) ])
            (Codec.decode (Codec.runtime_prop "n" Codec.int) (Option.value (List.assoc_opt "n" fields) ~default:`Null))
      | _ -> Error "expected an object")

let keeper ?(name = "Keeper") ?(key = "k") id n =
  {|<yuka-island data-name="|} ^ name ^ {|" data-id="|} ^ id ^ {|" data-persist="|} ^ key
  ^ {|" style="display:contents"><button id="k">0/|} ^ string_of_int n
  ^ {|</button></yuka-island><script type="application/json" data-yuka-props="|} ^ id ^ {|">{"n":|}
  ^ string_of_int n ^ "}</script>"

let hold_node : string -> unit = [%mel.raw "function (sel) { globalThis.__held = document.querySelector(sel) }"]
let same_node : string -> bool = [%mel.raw "function (sel) { return globalThis.__held === document.querySelector(sel) }"]
let held_connected : unit -> bool = [%mel.raw "function () { return globalThis.__held.isConnected }"]

let keeper_page body =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body body;
  render ~islands:(runtime_registry [ keeper_entry "Keeper"; keeper_entry "Other" ]) ()

let persist_keeps_island finish =
  keeper_page ({|<a id="two" href="/two">two</a>|} ^ keeper "i1" 1);
  ignore (click "#k" "");
  ignore (click "#k" "");
  check "the island counts its clicks" "2/1" (attr_text "#k");
  hold_node "#k";
  ignore (click "#two" "");
  resolve_call 2 (doc "Two" ({|<p id="two-page">two</p><p>x</p>|} ^ keeper "i3" 5)) "";
  tick (fun () ->
      check "the new page is in" "two-page" (attr "#two-page" "id");
      check "the island keeps its node" "true" (bools (same_node "#k"));
      check "the island keeps its state and gets the new prop" "2/5" (attr_text "#k");
      check "the island takes the id of the new page" "i3" (attr "yuka-island" "data-id");
      check "one island" "1" (ints (count_selector "yuka-island"));
      check "its query is not aborted" "false" (bools (call_aborted 1));
      ignore (click "#k" "");
      check "the island still runs" "3/5" (attr_text "#k");
      Yuka.stop ();
      check "Yuka.stop stops a kept island" "true" (bools (call_aborted 3));
      finish ())

let persist_without_place finish =
  keeper_page ({|<a id="two" href="/two">two</a>|} ^ keeper "i1" 1);
  ignore (click "#k" "");
  hold_node "#k";
  ignore (click "#two" "");
  resolve_call 1 (doc "Two" ({|<p id="two-page">two</p>|} ^ keeper ~key:"other" "i1" 5)) "";
  tick (fun () ->
      check "the old island is gone" "false" (bools (held_connected ()));
      check "its query is aborted" "true" (bools (call_aborted 0));
      check "the island of the new page starts" "0/5" (attr_text "#k");
      ignore (click "#k" "");
      check "and runs" "1/5" (attr_text "#k");
      finish ())

let persist_other_name finish =
  keeper_page ({|<a id="two" href="/two">two</a>|} ^ keeper "i1" 1);
  ignore (click "#k" "");
  hold_node "#k";
  ignore (click "#two" "");
  resolve_call 1 (doc "Two" (keeper ~name:"Other" "i1" 5)) "";
  tick (fun () ->
      check "an island of another name is not kept" "false" (bools (held_connected ()));
      check "the new one starts" "0/5" (attr_text "#k");
      finish ())

let persist_in_outlet finish =
  keeper_page
    ({|<a id="two" href="/two">two</a><yuka-outlet data-k="L0" style="display:contents"><p id="old">old</p>|}
    ^ keeper "i1" 1 ^ "</yuka-outlet>");
  ignore (click "#k" "");
  hold_node "#k";
  ignore (click "#two" "");
  resolve_headers 1 ({|<p id="new">new</p>|} ^ keeper "L0-i1" 7) 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "the outlet is replaced" "new" (attr "#new" "id");
      check "the island in the outlet is kept" "true" (bools (same_node "#k"));
      check "with its state and the new prop" "1/7" (attr_text "#k");
      check "its query is not aborted" "false" (bools (call_aborted 0));
      finish ())

let child_tags : string -> string =
  [%mel.raw "function (sel) { return Array.from(document.querySelector(sel).children, function (c) { return c.tagName }).join(' ') }"]

let hold_as : string -> string -> unit = [%mel.raw "function (name, sel) { globalThis['__' + name] = document.querySelector(sel) }"]
let still : string -> string -> bool = [%mel.raw "function (name, sel) { return globalThis['__' + name] === document.querySelector(sel) }"]

let persist_in_place finish =
  keeper_page
    ({|<main class="a" data-x="1"><h1 id="h">one</h1><div id="wrap">|} ^ keeper "i1" 1
    ^ {|<p id="old">old</p></div></main><a id="two" href="/two">two</a>|});
  ignore (click "#k" "");
  hold_as "main" "main";
  hold_as "wrap" "#wrap";
  hold_as "h" "#h";
  ignore (click "#two" "");
  resolve_call 1
    (doc "Two"
       ({|<main class="b"><h1 id="h">two</h1><div id="wrap"><p id="new">new</p>|} ^ keeper "i2" 4 ^ {|</div></main>|}))
    "";
  tick (fun () ->
      check "the ancestors of the island stay" "true true" (bools (still "main" "main") ^ " " ^ bools (still "wrap" "#wrap"));
      check "an element off the path is new" "false" (bools (still "h" "#h"));
      check "the new content is around the island" "two|new|1/4|none" (attr_text "#h" ^ "|" ^ attr_text "#new" ^ "|" ^ attr_text "#k" ^ "|" ^ attr "#old" "id");
      check "the order of the new page" "H1 DIV|P YUKA-ISLAND SCRIPT" (child_tags "main" ^ "|" ^ child_tags "#wrap");
      check "the attributes of a kept ancestor are those of the new page" "b|null" (attr "main" "class" ^ "|" ^ attr "main" "data-x");
      check "nothing after the main" "0" (ints (count_selector "#two"));
      finish ())

let persist_moves_on_other_path finish =
  keeper_page ({|<main><div id="wrap">|} ^ keeper "i1" 1 ^ {|</div></main><a id="two" href="/two">two</a>|});
  ignore (click "#k" "");
  hold_node "#k";
  hold_as "main" "main";
  ignore (click "#two" "");
  resolve_call 1 (doc "Two" ({|<main><section id="sec">|} ^ keeper "i2" 4 ^ {|</section></main>|})) "";
  tick (fun () ->
      check "the island moved into the other path, with its state" "true|1/4" (bools (same_node "#k") ^ "|" ^ attr_text "#k");
      check "it is in the section" "1" (ints (count_selector "#sec yuka-island"));
      check "the main stays" "true" (bools (still "main" "main"));
      check "the old wrapper is gone" "0" (ints (count_selector "#wrap"));
      finish ())

let persist_two_islands finish =
  keeper_page
    ({|<main><ul id="list"><li>a</li>|} ^ keeper "i1" 1 ^ {|<li>b</li>|}
    ^ keeper ~name:"Other" ~key:"o" "i2" 2 ^ {|</ul></main><a id="two" href="/two">two</a>|});
  ignore (click "yuka-island[data-name=Keeper] #k" "");
  ignore (click "yuka-island[data-name=Other] #k" "");
  ignore (click "yuka-island[data-name=Other] #k" "");
  hold_as "list" "#list";
  ignore (click "#two" "");
  resolve_call 3
    (doc "Two"
       ({|<main><ul id="list"><li>c</li>|} ^ keeper "i5" 7 ^ keeper ~name:"Other" ~key:"o" "i6" 8 ^ {|<li>d</li></ul></main>|}))
    "";
  tick (fun () ->
      check "the shared ancestor stays" "true" (bools (still "list" "#list"));
      check "both keep their state and get their props" "1/7|2/8"
        (attr_text "yuka-island[data-name=Keeper] #k" ^ "|" ^ attr_text "yuka-island[data-name=Other] #k");
      check "the siblings of the new page" "c|d" (String.concat "|" (List.map attr_text [ "#list li:first-child"; "#list li:last-child" ]));
      check "two islands" "2" (ints (count_selector "yuka-island"));
      finish ())

let action_clears finish =
  setup links;
  plain_start ();
  ignore (click "#l" "");
  let text, headers = cached (doc "Two" (page {|<a id="m" href="/three">three</a><a id="l" href="/two">two</a>|})) 60 in
  resolve_headers 0 text 200 headers;
  tick (fun () ->
      ignore (click "#m" "");
      resolve_call 1 (doc "Three" (page {|<a id="l" href="/two">two</a>|})) "";
      tick (fun () ->
          let failed = Action.call act "x" in
          resolve_with 2 {|{"error":"no"}|} "" 400 "application/json";
          tick (fun () ->
              check "failed action" "true" (bools (Async.status failed = Async.Done (Error (Status.Rejected "no"))));
              fire "#l" "pointerdown";
              check "a failed action keeps the cache" "3" (ints (calls ()));
              let ok = Action.call act "x" in
              resolve_with 3 {|{"ok":"y"}|} "" 200 "application/json";
              tick (fun () ->
                  check "action done" "true" (bools (Async.status ok = Async.Done (Ok "y")));
                  ignore (click "#l" "");
                  check "a successful action clears the cache" "5" (ints (calls ()));
                  finish ()))))

let other_act = Action.mutation ~name:"other_act" ~input:Codec.string ~output:Codec.string

let pending_calls pending =
  String.concat ","
    (List.map
       (fun { Action.input; phase } -> input ^ match phase with `Sending -> ":sending" | `Reloading -> ":reloading")
       (State.peek pending))

let action_pending finish =
  setup (page {|<h1 id="h">one</h1><a id="l" href="/two">two</a>|});
  plain_start ();
  let pending = Action.pending act in
  let shown () = pending_calls pending in
  ignore (Action.call other_act "x");
  let failed = Action.call act "a" in
  check "only the calls of the action, sending until the answer" "a:sending" (shown ());
  ignore (click "#l" "");
  resolve_with 1 {|{"error":"no"}|} "" 400 "application/json";
  tick (fun () ->
      check "the call failed" "true" (bools (Async.status failed = Async.Done (Error (Status.Rejected "no"))));
      check "a failed call leaves at once, also while a navigation runs" "" (shown ());
      resolve_with 0 {|{"ok":"y"}|} "" 200 "application/json";
      resolve_call 2 (doc "Two" (page {|<h1 id="h">two</h1>|})) "";
      tick (fun () ->
          let _, abort = Action.start act "b" in
          check "a start is sending" "b:sending" (shown ());
          abort ();
          check "an abort before the answer leaves at once" "" (shown ());
          let ok, abort = Action.start act "c" in
          Async.on_result ok (fun _ -> Browser.refresh ());
          resolve_with 4 {|{"ok":"y"}|} "" 200 "application/json";
          until "the refresh fetches" (fun () -> calls () > 5)
            (fun () ->
              check "a success that refreshes is reloading" "c:reloading" (shown ());
              abort ();
              check "an abort after the answer does nothing" "c:reloading" (shown ());
              check "the old page is still shown" "two" (attr_text "#h");
              resolve_call 5 (doc "Three" (page {|<h1 id="h">three</h1>|})) "";
              tick (fun () ->
                  check "the new page is shown" "three" (attr_text "#h");
                  check "it leaves with the new page" "" (shown ());
                  let _ = Action.call act "d" in
                  resolve_with 6 {|{"ok":"y"}|} "" 200 "application/json";
                  tick (fun () ->
                      check "a success with no navigation leaves at once" "" (shown ());
                      finish ())))
            20))

let action_pending_navigations finish =
  setup (page {|<a id="l" href="/two">two</a>|});
  plain_start ();
  let pending = Action.pending act in
  let shown () = pending_calls pending in
  let ok i = resolve_with i {|{"ok":"y"}|} "" 200 "application/json" in
  ignore (click "#l" "");
  ignore (Action.call act "a");
  ok 1;
  tick (fun () ->
      check "a navigation that the call did not start holds it" "a:reloading" (shown ());
      reject_call 0;
      tick (fun () ->
          check "it leaves when that navigation fails" "" (shown ());
          let (), dispose = with_owner (fun () -> Browser.block (fun ~target:_ -> true)) in
          Async.on_result (Action.call act "b") (fun _ -> Browser.navigate "/three");
          ok 2;
          tick (fun () ->
              dispose ();
              check "a blocked navigation does not hold it" "3," (ints (calls ()) ^ "," ^ shown ());
              Async.on_result (Action.call act "c") (fun _ -> Browser.refresh ());
              ok 3;
              tick (fun () ->
                  check "the refresh holds it" "5,c:reloading" (ints (calls ()) ^ "," ^ shown ());
                  ignore (click "#l" "");
                  check "the click replaces the refresh" "true" (bools (call_aborted 4));
                  check "the click holds it" "c:reloading" (shown ());
                  resolve_call 5 (doc "Two" (page "<p>two</p>")) "";
                  tick (fun () ->
                      check "it leaves with the page of the click" "" (shown ());
                      ignore (Action.call act "d");
                      Yuka.stop ();
                      tick (fun () ->
                          check "Yuka.stop ends a call in flight" "" (shown ());
                          finish ()))))))

let pending_entry =
  runtime_entry ~name:"Pending" (fun json ->
      Result.map
        (fun (_ : int) () ->
          let pending = Action.pending act in
          element "p" [ Yuka.attr "id" "pending" ] [ hole (fun () -> text (String.concat "," (List.map (fun (p : _ Action.pending) -> p.input) (State.get pending)))) ])
        (Codec.decode Codec.int json))

let action_pending_next_page finish =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body {|<a id="l" href="/two">two</a><yuka-outlet data-k="L0" style="display:contents"><p>one</p></yuka-outlet>|};
  render ~islands:(runtime_registry [ pending_entry ]) ();
  ignore (Action.call act "a");
  ignore (click "#l" "");
  resolve_headers 1
    {|<yuka-island data-name="Pending" data-id="i1" style="display:contents"><p id="pending"><!--[--><!--]--></p></yuka-island><script type="application/json" data-yuka-props="i1">1</script>|}
    200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "an island of the next page draws a call still in flight" "a" (attr_text "#pending");
      resolve_with 0 {|{"ok":"y"}|} "" 200 "application/json";
      tick (fun () ->
          check "it leaves at its answer" "" (attr_text "#pending");
          finish ()))

let capture_errors : unit -> unit =
  [%mel.raw
    "function () { globalThis.__error0 = console.error; globalThis.__caught = []; console.error = function (m) { globalThis.__caught.push(String(m)) } }"]

let captured_errors : unit -> string =
  [%mel.raw "function () { console.error = globalThis.__error0; return globalThis.__caught.join('|') }"]

let catch_rejection : unit -> unit =
  [%mel.raw
    "function () { globalThis.__rejected = 0; process.once('unhandledRejection', function () { globalThis.__rejected++ }) }"]

let rejections : unit -> int = [%mel.raw "function () { return globalThis.__rejected }"]
let texts : string -> string =
  [%mel.raw
    {|function (sel) { return [].map.call(document.querySelectorAll(sel), function (e) { return e.textContent }).join(",") }|}]

let links_of : string -> string =
  [%mel.raw
    {|function (sel) { return [].map.call(document.querySelectorAll(sel), function (e) { return e.textContent + "=" + e.getAttribute("href") }).join(",") }|}]

let mark_node : string -> unit = [%mel.raw "function (sel) { document.querySelector(sel).__marked = true }"]
let marked : string -> bool = [%mel.raw "function (sel) { return document.querySelector(sel).__marked === true }"]

let submit_form : string -> unit =
  [%mel.raw
    {|function (v) {
  const f = document.querySelector("form");
  f.querySelector("input[name=body]").value = v;
  f.dispatchEvent(new window.Event("submit", { bubbles: true, cancelable: true }));
}|}]

let answer i json = resolve_with i json "" 200 "application/json"
let jot = Forms_shared.Entry.jot

let pending_jots () =
  String.concat ","
    (List.map
       (fun (p : Forms_shared.Entry.note Action.pending) ->
         p.input.body ^ match p.phase with `Sending -> ":sending" | `Reloading -> ":reloading")
       (State.peek (Action.pending jot)))

let stopped finish =
  Yuka.stop ();
  tick finish

let unit_entry name view =
  runtime_entry ~name (fun json -> Result.map (fun () () -> view ()) (Codec.decode Codec.unit json))

let island_html name view = Server.to_string (fun () -> runtime_island ~name ~props:`Null view)

let in_outlet html =
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body ({|<a id="l" href="/two">two</a><yuka-outlet data-k="L0" style="display:contents">|} ^ html ^ "</yuka-outlet>")

let outlet i html = resolve_headers i html 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |]

let joined_view () =
  let pending = Action.pending act in
  each_array ~key:Fun.id
    (fun () -> Array.of_list (List.map (fun (p : _ Action.pending) -> p.input) (State.get pending) @ [ "a"; "b" ]))
    (fun id -> element "a" [ Yuka.attr "class" "row"; Yuka.attr "href" ("/issue/" ^ id) ] [ text id ])

let action_pending_hydration finish =
  setup "";
  let html = island_html "Joined" joined_view in
  in_outlet "<p>one</p>";
  render ~islands:(runtime_registry [ unit_entry "Joined" joined_view ]) ();
  ignore (Action.call act "n");
  ignore (click "#l" "");
  capture_warn ();
  outlet 1 html;
  tick (fun () ->
      check "each row has its own link while the call is in flight" "n=/issue/n,a=/issue/a,b=/issue/b" (links_of ".row");
      check "the server HTML matches at hydration" "" (warns ());
      resolve_with 0 {|{"error":"no"}|} "" 400 "application/json";
      tick (fun () ->
          check "and after it was refused" "a=/issue/a,b=/issue/b" (links_of ".row");
          stopped finish))

let action_pending_other_action finish =
  let view () =
    let pending = Action.pending act in
    Effect.after (fun () -> match State.get pending with [] -> () | _ -> ignore (Action.call other_act "log"));
    element "ul" []
      [
        hole (fun () ->
            fragment
              (List.map (fun (p : _ Action.pending) -> element "li" [ Yuka.attr "class" "row" ] [ text p.input ]) (State.get pending)));
      ]
  in
  setup "";
  let html = island_html "Rows" view in
  in_outlet html;
  render ~islands:(runtime_registry [ unit_entry "Rows" view ]) ();
  ignore (Action.call act "a");
  check "an effect on the list that calls another action runs once" "2" (ints (calls ()));
  mark_node ".row";
  ignore (Action.call other_act "x");
  check "a call of another action keeps the row" "true" (bools (marked ".row"));
  answer 0 {|{"ok":"y"}|};
  tick (fun () ->
      check "its answer too" "true 3" (bools (marked ".row") ^ " " ^ ints (calls ()));
      stopped finish)

let checked_output = Codec.map (fun s -> if s = "good" then s else invalid_arg "bad output") Fun.id Codec.string
let strict_act = Action.mutation ~name:"strict_act" ~input:Codec.string ~output:checked_output

let action_pending_decode_raises finish =
  setup (page "<p>one</p>");
  plain_start ();
  let pending = Action.pending strict_act in
  let result = Action.call strict_act "a" in
  answer 0 {|{"ok":"other"}|};
  tick (fun () ->
      check "an exception of the output codec is a protocol error" "protocol"
        (match Async.status result with
        | Async.Done (Error (Status.Protocol _)) -> "protocol"
        | Async.Pending -> "pending"
        | _ -> "other");
      check "the call leaves the list" "" (pending_calls pending);
      stopped finish)

let action_pending_reader_raises finish =
  setup (page {|<h1 id="h">one</h1>|});
  plain_start ();
  let pending = Action.pending act in
  let (), dispose =
    with_owner (fun () -> Effect.before (fun () -> match State.get pending with [] -> () | _ -> failwith "bad reader"))
  in
  capture_errors ();
  let result = match Action.call act "a" with r -> Some r | exception _ -> None in
  let reported = captured_errors () in
  check "the call gives its Async and sends" "true 1" (bools (Option.is_some result) ^ " " ^ ints (calls ()));
  check "the exception is reported" "true" (bools (Js.String.includes ~search:"bad reader" reported));
  Option.iter (fun r -> Async.on_result r (fun _ -> Browser.refresh ())) result;
  capture_errors ();
  answer 0 {|{"ok":"y"}|};
  until "the refresh fetches" (fun () -> calls () > 1)
    (fun () ->
      resolve_call 1 (doc "Two" (page {|<h1 id="h">two</h1>|})) "";
      tick (fun () ->
          ignore (captured_errors ());
          check "the new page shows and the call leaves" "two " (attr_text "#h" ^ " " ^ pending_calls pending);
          dispose ();
          stopped finish))
    20

let action_pending_reader_raises_at_swap finish =
  setup (page {|<h1 id="h">one</h1>|});
  plain_start ();
  let pending = Action.pending act in
  let armed = ref false in
  let (), dispose =
    with_owner (fun () ->
        Effect.before (fun () -> match State.get pending with [] when !armed -> failwith "bad reader" | _ -> ()))
  in
  Async.on_result (Action.call act "a") (fun _ -> Browser.refresh ());
  armed := true;
  answer 0 {|{"ok":"y"}|};
  until "the refresh fetches" (fun () -> calls () > 1)
    (fun () ->
      capture_errors ();
      resolve_call 1 (doc "Two" (page {|<h1 id="h">two</h1>|})) "";
      tick (fun () ->
          let reported = captured_errors () in
          check "a reader that raises when the call leaves does not stop the new page" "two" (attr_text "#h");
          check "its exception is reported" "true" (bools (Js.String.includes ~search:"bad reader" reported));
          dispose ();
          stopped finish))
    20

let jot_form ?on_ok () =
  Form.make ~action:jot ?on_ok
    ~children:(fun form ->
      fragment
        [
          element "input" [ Yuka.attr "name" "body" ] [];
          Form.field_error_view form `Body (fun ~id m -> element "b" [ Yuka.attr "id" id ] [ text m ]);
          Form.form_errors_view form (fun m -> element "u" [] [ text m ]);
        ])
    ()

let start_form view =
  setup "";
  in_outlet ({|<h1 id="h">one</h1>|} ^ island_html "Jot" view);
  render ~islands:(runtime_registry [ unit_entry "Jot" view ]) ()

let action_pending_form finish =
  start_form jot_form;
  submit_form "a";
  check "a submit is sending" "a:sending" (pending_jots ());
  answer 0 {|{"ok":{"value":1}}|};
  until "the form refreshes" (fun () -> calls () > 1)
    (fun () ->
      check "a success that refreshes is reloading on the old page" "a:reloading one" (pending_jots () ^ " " ^ attr_text "#h");
      outlet 1 ({|<h1 id="h">two</h1>|} ^ island_html "Jot" jot_form);
      tick (fun () ->
          check "it leaves with the new page" " two" (pending_jots () ^ " " ^ attr_text "#h");
          submit_form "b";
          ignore (click "#l" "");
          answer 2 {|{"ok":{"errors":[["body","Too short"]]}}|};
          tick (fun () ->
              check "field errors leave at once, also while a navigation runs" " Too short" (pending_jots () ^ " " ^ attr_text "b");
              ignore (Action.call jot { body = "c" });
              answer 4 {|{"ok":{"errors":[["body","Too short"]]}}|};
              tick (fun () ->
                  check "and those of a call of the form action" "" (pending_jots ());
                  submit_form "d";
                  resolve_with 5 {|{"error":"Refused"}|} "" 400 "application/json";
                  tick (fun () ->
                      check "a refused submit too" "" (pending_jots ());
                      stopped finish)))))
    20

let action_pending_form_raises finish =
  catch_rejection ();
  start_form (jot_form ~on_ok:(fun _ -> Browser.refresh (); failwith "on_ok"));
  submit_form "a";
  answer 0 {|{"ok":{"value":1}}|};
  until "the form refreshes" (fun () -> calls () > 1)
    (fun () ->
      check "an on_ok that refreshes, then raises: reloading" "a:reloading 1" (pending_jots () ^ " " ^ ints (rejections ()));
      outlet 1 {|<h1 id="h">two</h1>|};
      tick (fun () ->
          check "it leaves with the new page" " two" (pending_jots () ^ " " ^ attr_text "#h");
          stopped finish))
    20

let sending () = List.exists (fun (p : _ Action.pending) -> p.phase = `Sending) (State.peek (Action.pending jot))

let action_pending_guard finish =
  start_form jot_form;
  let (), dispose = with_owner (fun () -> Browser.block (fun ~target:_ -> sending ())) in
  submit_form "a";
  check "a guard stops a navigation while the call is sending" "true 1"
    (Browser.navigate "/three";
     bools (sending ()) ^ " " ^ ints (calls ()));
  answer 0 {|{"ok":{"value":1,"redirect":"/three"}}|};
  tick (fun () ->
      check "and lets the redirect of its answer pass" "a:reloading 2" (pending_jots () ^ " " ^ ints (calls ()));
      dispose ();
      stopped finish)

let action_pending_form_decode_raises finish =
  let strict = Form.action ~name:"strict_form" ~fields:Forms_shared.Entry.note_form ~output:checked_output in
  let view () =
    Form.make ~action:strict
      ~children:(fun form ->
        fragment
          [
            element "input" [ Yuka.attr "name" "body" ] [];
            element "i" [] [ hole (fun () -> text (if State.get (Form.pending form) then "busy" else "idle")) ];
            Form.form_errors_view form (fun m -> element "u" [] [ text m ]);
          ])
      ()
  in
  start_form view;
  submit_form "a";
  answer 0 {|{"ok":{"value":"other"}}|};
  tick (fun () ->
      check "the form is idle, with no call in the list" "idle 0"
        (attr_text "i" ^ " " ^ ints (List.length (State.peek (Action.pending strict))));
      check "it shows a protocol error" "true" (bools (Js.String.startsWith ~prefix:"protocol error: " (attr_text "u")));
      stopped finish)

let focused_name : unit -> string =
  [%mel.raw {|function () { const a = document.activeElement; return a.localName + "/" + a.getAttribute("name") }|}]

let pending_articles () =
  let pending = Action.pending jot in
  hole (fun () ->
      fragment
        (List.map
           (fun (p : Forms_shared.Entry.note Action.pending) -> element "article" [] [ text p.input.body ])
           (State.get pending)))

let thread_entry =
  let view saved () =
    fragment (List.map (fun c -> element "article" [] [ text c ]) saved @ [ pending_articles (); jot_form () ])
  in
  let html saved =
    Server.to_string (fun () ->
        runtime_island ~name:"Thread" ~props:(Codec.encode (Codec.list Codec.string) saved) (view saved))
  in
  (runtime_entry ~name:"Thread" (fun json -> Result.map view (Codec.decode (Codec.list Codec.string) json)), html)

let action_pending_focus content finish =
  setup "";
  let entry, _ = thread_entry in
  let content = content () in
  in_outlet ({|<h1 id="h">one</h1>|} ^ content [ "a" ]);
  let refreshed = {|<h1 id="h">two</h1>|} ^ content [ "a"; "b" ] in
  render ~islands:(runtime_registry [ entry ]) ();
  focus_on "input[name=body]";
  submit_form "b";
  check "the pending row shows" "a,b" (texts "article");
  answer 0 {|{"ok":{"value":1}}|};
  until "the form refreshes" (fun () -> calls () > 1)
    (fun () ->
      outlet 1 refreshed;
      tick (fun () ->
          check "the new page shows the saved row" "two a,b" (attr_text "#h" ^ " " ^ texts "article");
          check "the focus stays on the input" "input/body" (focused_name ());
          stopped finish))
    20

let rows_apart () saved =
  "<div>" ^ String.concat "" (List.map (fun c -> "<article>" ^ c ^ "</article>") saved) ^ "</div>" ^ snd thread_entry []

let rows_together () saved = snd thread_entry saved

let action_pending_focus_other_field finish =
  setup "";
  let entry, html = thread_entry in
  in_outlet ({|<h1 id="h">one</h1>|} ^ html [ "a" ]);
  render ~islands:(runtime_registry [ entry ]) ();
  focus_on "input[name=body]";
  submit_form "b";
  answer 0 {|{"ok":{"value":1}}|};
  until "the form refreshes" (fun () -> calls () > 1)
    (fun () ->
      outlet 1 {|<h1 id="h">two</h1><div><article>a</article><form><input type="hidden"><input name="search"></form></div>|};
      tick (fun () ->
          check "the new page is shown" "two" (attr_text "#h");
          check "the heading takes the focus, not a field with another name" "h1/null" (focused_name ());
          stopped finish))
    20

let navigate_once ready url =
  let armed = ref true in
  with_owner (fun () ->
      Effect.after (fun () ->
          if ready () && !armed then begin
            armed := false;
            Browser.navigate url
          end))

let action_pending_reader_navigates finish =
  setup "";
  in_outlet {|<h1 id="h">one</h1>|};
  plain_start ();
  let pending = Action.pending act in
  ignore (Action.call act "a");
  answer 0 {|{"ok":"y"}|};
  ignore (click "#l" "");
  tick (fun () ->
      check "the navigation holds the call" "a:reloading" (pending_calls pending);
      Browser.prefetch "/three";
      outlet 2 {|<h1 id="h">three</h1>|};
      tick (fun () ->
          let (), dispose = navigate_once (fun () -> State.get pending = []) "/three" in
          resolve_stream 1 [| ("yuka-outlet", "L0") |];
          push_text 1 (json_line {|<h1 id="h">two</h1>|});
          tick (fun () ->
              dispose ();
              check "the prefetched page is used" "3" (ints (calls ()));
              check "the page of the newer navigation stays" "three /three" (attr_text "#h" ^ " " ^ location_ ());
              check "the stream of the older page is aborted" "true" (bools (call_aborted 1));
              check "nothing is in flight" "false " (navigating () ^ " " ^ pending_calls pending);
              back (fun () ->
                  check "Back loads the older page" "/two 4" (location_ () ^ " " ^ ints (calls ()));
                  stopped finish))))

let overlay_close_reader_navigates finish =
  setup "";
  outlet_page ();
  plain_start ();
  ignore (click "#two" "");
  overlay_answer 0 {|<p id="ov">ov</p>|};
  tick (fun () ->
      Browser.prefetch "/three";
      resolve_headers 1 {|<h1 id="h">three</h1>|} 200
        [| ("yuka-outlet", "L0"); ("yuka-title", "Three"); ("yuka-build", "b1") |];
      tick (fun () ->
          let was = ref false in
          let (), dispose =
            navigate_once
              (fun () ->
                let now = State.get Browser.navigating in
                let ended = !was && not now in
                was := now;
                ended)
              "/three"
          in
          back (fun () ->
              dispose ();
              check "the prefetched page is used" "2" (ints (calls ()));
              check "the overlay is closed" "0" (ints (count_selector "yuka-overlay"));
              check "the newer page keeps its title" "three Three /three" (attr_text "#h" ^ " " ^ title () ^ " " ^ location_ ());
              stopped finish)))

let scroll_moves : unit -> unit =
  [%mel.raw
    {|function () { window.scrollTo = function (x, y) { window.scrollY = y; globalThis.__log.push("scroll:" + y); }; }|}]

let at_end act =
  let was = ref false and armed = ref true in
  with_owner (fun () ->
      Effect.after (fun () ->
          let now = State.get Browser.navigating in
          let ended = !was && not now in
          was := now;
          if ended && !armed then begin
            armed := false;
            act ()
          end))

let reader_navigates_scroll prefetched finish =
  setup "";
  scroll_moves ();
  in_outlet {|<h1 id="h">one</h1>|};
  plain_start ();
  set_scroll 300.;
  ignore (click "#l" "");
  if prefetched then Browser.prefetch "/three";
  let three () = outlet 1 {|<h1 id="h">three</h1>|} in
  if prefetched then three ();
  tick (fun () ->
      let (), dispose = at_end (fun () -> Browser.navigate "/three") in
      outlet 0 {|<h1 id="h">two</h1>|};
      tick (fun () ->
          dispose ();
          if not prefetched then three ();
          tick (fun () ->
              check "the reader navigated" "three /three 2" (attr_text "#h" ^ " " ^ location_ () ^ " " ^ ints (calls ()));
              log_clear ();
              back (fun () ->
                  outlet 2 {|<h1 id="h">two</h1>|};
                  tick (fun () ->
                      check "Back opens the second page" "two /two" (attr_text "#h" ^ " " ^ location_ ());
                      check "at the top, where it was" "scroll:0" (log_scrolls ());
                      stopped finish)))))

let reader_pushes_scroll finish =
  setup "";
  scroll_moves ();
  in_outlet {|<h1 id="h">one</h1>|};
  plain_start ();
  set_scroll 300.;
  ignore (click "#l" "");
  let (), dispose = at_end (fun () -> Yuka.runtime_route_push "/two?x=1") in
  outlet 0 {|<h1 id="h">two</h1>|};
  tick (fun () ->
      dispose ();
      check "the reader pushed an entry" "two /two?x=1" (attr_text "#h" ^ " " ^ location_ ());
      set_scroll 50.;
      log_clear ();
      back (fun () ->
          outlet 1 {|<h1 id="h">two</h1>|};
          tick (fun () ->
              check "Back to the entry it left" "two /two" (attr_text "#h" ^ " " ^ location_ ());
              check "at the top, where it was" "scroll:0" (log_scrolls ());
              stopped finish)))

let action_pending_effect_order finish =
  setup (page {|<h1 id="h">one</h1>|});
  plain_start ();
  let pending = Action.pending act in
  let seen = ref [] in
  let (), dispose =
    with_owner (fun () ->
        Effect.after (fun () -> seen := (ints (List.length (State.get pending)) ^ " " ^ attr_text "#h") :: !seen))
  in
  Async.on_result (Action.call act "a") (fun _ -> Browser.refresh ());
  answer 0 {|{"ok":"y"}|};
  until "the refresh fetches" (fun () -> calls () > 1)
    (fun () ->
      resolve_call 1 (doc "Two" (page {|<h1 id="h">two</h1>|})) "";
      tick (fun () ->
          check "an effect on the list sees it empty just before the new page is put in" "0 one" (List.hd !seen);
          check "the page is new" "two" (attr_text "#h");
          dispose ();
          stopped finish))
    20

let start_again_during_navigation finish =
  setup (page {|<h1 id="h">one</h1>|});
  plain_start ();
  let pending = Action.pending act in
  Async.on_result (Action.call act "a") (fun _ -> Browser.refresh ());
  answer 0 {|{"ok":"y"}|};
  until "the refresh fetches" (fun () -> calls () > 1)
    (fun () ->
      plain_start ();
      check "a second render keeps the navigation in flight" "false true a:reloading"
        (bools (call_aborted 1) ^ " " ^ navigating () ^ " " ^ pending_calls pending);
      resolve_call 1 (doc "Two" (page {|<h1 id="h">two</h1>|})) "";
      tick (fun () ->
          check "its page shows and ends it" "two false " (attr_text "#h" ^ " " ^ navigating () ^ " " ^ pending_calls pending);
          stopped finish))
    20

let history_throws : unit -> unit =
  [%mel.raw "function () { window.history.pushState = function () { throw new Error('too many calls') } }"]

let push_state_throws finish =
  setup (page {|<a id="l" href="/two">two</a>|});
  plain_start ();
  history_throws ();
  ignore (click "#l" "");
  capture_errors ();
  resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
  tick (fun () ->
      let reported = captured_errors () in
      check "a pushState that throws becomes a full page load" "assign false" (log_read () ^ " " ^ navigating ());
      check "the exception is reported" "true" (bools (Js.String.includes ~search:"too many calls" reported));
      stopped finish)

let waits_for_prefetch finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  ignore (click "#l" "");
  ignore (click "#m" "");
  check "a newer navigation fetches" "2" (ints (calls ()));
  check "the prefetch is not aborted" "false" (bools (call_aborted 0));
  resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
  tick (fun () ->
      check "the superseded navigation shows nothing" (page {|<a id="l" href="/two">two</a><a id="m" href="/three" data-yuka-pending="">three</a>|}) (body_html ());
      resolve_call 1 (doc "Three" (page "<p>three</p>")) "";
      tick (fun () ->
          check "the last navigation wins" (page "<p>three</p>") (body_html ());
          finish ()))

let transitions_on finish =
  setup links;
  stub_transition ();
  render ~islands:(runtime_registry []) ~transitions:true ();
  ignore (click "#l" "");
  resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
  tick (fun () ->
      check "one transition, push" "vt:push|scroll:0" (log_read ());
      check "shown" (page "<p>two</p>") (body_html ());
      back (fun () ->
          resolve_call 1 (doc "start" links) "";
          tick (fun () ->
              check "back" "vt:push|scroll:0|vt:back|scroll:0" (log_read ());
              check "attribute removed" "null" (nav_attr ());
              finish ())))

let transitions_off finish =
  setup links;
  stub_transition ();
  plain_start ();
  ignore (click "#l" "");
  resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
  tick (fun () ->
      check "no transition by default" "scroll:0" (log_read ());
      setup links;
      render ~islands:(runtime_registry []) ~transitions:true ();
      ignore (click "#l" "");
      resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
      tick (fun () ->
          check "no API: plain swap" (page "<p>two</p>") (body_html ());
          finish ()))

let transitions_per_navigation finish =
  setup {|<a id="l" href="/two" data-yuka-transition="off">two</a><a id="m" href="/three">three</a>|};
  stub_transition ();
  render ~islands:(runtime_registry []) ~transitions:true ();
  ignore (click "#l" "");
  resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
  tick (fun () ->
      check "data-yuka-transition=off: no transition" "scroll:0" (log_read ());
      log_clear ();
      Browser.navigate ~transition:false "/three";
      resolve_call 1 (doc "Three" (page "<p>three</p>")) "";
      tick (fun () ->
          check "~transition:false: no transition" "scroll:0" (log_read ());
          check "~transition:false: shown" (page "<p>three</p>") (body_html ());
          log_clear ();
          Browser.navigate "/four";
          resolve_call 2 (doc "Four" (page "<p>four</p>")) "";
          tick (fun () ->
              check "no override: the render default" "vt:push|scroll:0" (log_read ());
              setup links;
              stub_transition ();
              plain_start ();
              log_clear ();
              Browser.navigate ~transition:true "/two";
              resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
              tick (fun () ->
                  check "~transition:true without ~transitions" "vt:push|scroll:0" (log_read ());
                  check "attribute removed" "null" (nav_attr ());
                  finish ()))))

let down_cancels_hover finish =
  setup links;
  plain_start ();
  fire "#l" "pointerover";
  fire "#l" "pointerdown";
  ignore (click "#l" "");
  resolve_call 0 (doc "Two" (page {|<a id="l" href="/two">two</a>|})) "";
  wait 80 (fun () ->
      check "no second prefetch after the click" "1" (ints (calls ()));
      finish ())

let lookup_q = Action.query ~name:"lookup" ~input:Codec.string ~output:Codec.string

let remote_optimistic_clears finish =
  setup links;
  plain_start ();
  ignore (click "#l" "");
  let text, headers = cached (doc "Two" (page {|<a id="m" href="/three">three</a><a id="l" href="/two">two</a>|})) 60 in
  resolve_headers 0 text 200 headers;
  tick (fun () ->
      ignore (click "#m" "");
      resolve_call 1 (doc "Three" (page {|<a id="l" href="/two">two</a>|})) "";
      tick (fun () ->
          let r, dispose = Yuka.with_owner (fun () -> Remote.make lookup_q (fun () -> "a")) in
          check "the query is sent" "3" (ints (calls ()));
          resolve_with 2 {|{"ok":"base"}|} "" 200 "application/json";
          tick (fun () ->
              fire "#l" "pointerdown";
              check "a query read keeps the cache" "3" (ints (calls ()));
              let failed = Remote.optimistic r ~change:(fun d -> d ^ "!") (fun () -> Action.call act "x") in
              resolve_with 3 {|{"error":"no"}|} "" 400 "application/json";
              tick (fun () ->
                  check "optimistic failed" "true" (bools (Async.status failed = Async.Done (Error (Status.Rejected "no"))));
                  fire "#l" "pointerdown";
                  check "a failed optimistic call keeps the cache" "4" (ints (calls ()));
                  let ok = Remote.optimistic r ~change:(fun d -> d ^ "!") (fun () -> Action.call act "y") in
                  resolve_with 4 {|{"ok":"y"}|} "" 200 "application/json";
                  tick (fun () ->
                      check "optimistic done" "true" (bools (Async.status ok = Async.Done (Ok "y")));
                      fire "#l" "pointerdown";
                      check "a successful optimistic call empties the cache" "6" (ints (calls ()));
                      dispose ();
                      finish ())))))

let fire_mouse : string -> string -> int -> bool -> unit =
  [%mel.raw
    "function (sel, name, button, ctrl) { document.querySelector(sel).dispatchEvent(new window.MouseEvent(name, { bubbles: true, cancelable: true, button: button, ctrlKey: ctrl })) }"]

let deferred_transitions : unit -> unit =
  [%mel.raw
    {|function () {
  const t = globalThis.__transitions = [];
  document.startViewTransition = function (cb) {
    let finish;
    const finished = new Promise(function (r) { finish = r; });
    t.push({ cb: cb, finish: finish });
    return { ready: Promise.resolve(), finished: finished };
  };
}|}]

let run_transition : int -> unit = [%mel.raw "function (i) { globalThis.__transitions[i].cb() }"]
let finish_transition : int -> unit = [%mel.raw "function (i) { globalThis.__transitions[i].finish() }"]
let transitions_count : unit -> int = [%mel.raw "function () { return globalThis.__transitions.length }"]
let scroll_throws : unit -> unit = [%mel.raw "function () { globalThis.__scrollThrows = true }"]

let raising_transition : unit -> unit =
  [%mel.raw
    {|function () {
  document.startViewTransition = function (cb) {
    try { cb(); } catch (e) { globalThis.__log.push("escaped:" + e.message); }
    return { ready: Promise.resolve(), finished: Promise.resolve() };
  };
}|}]

let held_island id n marker =
  {|<yuka-island data-name="Probe" data-id="|} ^ id ^ {|" style="display:contents"><!--[|} ^ marker
  ^ {|--><span>p</span><!--]--></yuka-island><script type="application/json" data-yuka-props="|} ^ id ^ "\">" ^ ints n ^ "</script>"

let streamed_broken_before_apply finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  deferred_transitions ();
  render ~islands:(runtime_registry [ probe_entry ]) ~transitions:true ();
  log_clear ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0 (json_line ({|<p id="new">new</p>|} ^ held_island "L0-i4" 4 "L0-s1"));
  tick (fun () ->
      push_error 0;
      tick (fun () ->
          run_transition 0;
          tick (fun () ->
              check "a stream that broke before the swap starts the island around its pending fill" "new|g0/4"
                (attr "#new" "id" ^ "|" ^ log_g ());
              finish ())))

let nested_outlets () =
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="two" href="/two">two</a><a id="three" href="/three">three</a>|}
    ^ {|<yuka-outlet data-k="L0" style="display:contents"><p>outer</p><yuka-outlet data-k="L1" style="display:contents"><p id="inner">inner</p></yuka-outlet></yuka-outlet>|})

let inner_html : string -> string =
  [%mel.raw "function (sel) { const e = document.querySelector(sel); return e ? e.innerHTML.replace(/<!--[^>]*-->/g, '') : 'none' }"]

let text_of : string -> string =
  [%mel.raw "function (sel) { const e = document.querySelector(sel); return e ? e.textContent : 'none' }"]

let stream_state () =
  match State.peek Browser.stream with `Filling -> "filling" | `Done -> "done" | `Broken -> "broken"

let waiter_entry =
  runtime_entry ~name:"Waiter" (fun json ->
      Result.map
        (fun async () ->
          Await.make ~async
            ~loading:(element "span" [] [ text "w" ])
            ~failed:(fun m -> element "b" [] [ text ("F:" ^ m) ])
            ~children:(fun n -> element "span" [] [ text (ints n) ])
            ())
        (Codec.decode (Codec.async Codec.int) json))

let streamed_complete_state finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  check "done at start" "done" (stream_state ());
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0
    (json_line
       ({|<p id="new">new</p><!--[L0-s1--><i id="wait">wait</i><!--]-->|}
       ^ {|<template data-yuka-failed="L0-s1"><b id="failed">failed</b></template>|}));
  tick (fun () ->
      check "filling while the fills come" "filling" (stream_state ());
      push_text 0 (part_line "L0-s1" {|<b id="done">done</b>|});
      tick (fun () ->
          check "a fill removes its failed view" "done|0" (attr "#done" "id" ^ "|" ^ ints (count_selector "template"));
          check "still filling before the end" "filling" (stream_state ());
          push_text 0 "[]\n";
          push_end 0;
          tick (fun () ->
              check "done at the end" "done" (stream_state ());
              check "no failed view" "none" (attr "#failed" "id");
              finish ())))

let streamed_broken_failed finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry; waiter_entry ]) ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0
    (json_line
       ({|<p id="new">new</p><!--[L0-s1--><i id="wait">wait</i><!--]--><!--[L0-s3--><i id="wait3">w</i><!--]-->|}
       ^ {|<div id="plain"><!--[L0-s4--><i id="wait4">w</i><!--]--></div>|}
       ^ {|<yuka-island data-name="Waiter" data-id="L0-i4" style="display:contents"><!--[L0-s2--><span>w</span><!--]--></yuka-island><script type="application/json" data-yuka-props="L0-i4">{"$async":"L0-a1"}</script>|}
       ^ {|<template data-yuka-failed="L0-s1"><b id="failed">could not load</b></template>|}
       ^ {|<template data-yuka-failed="L0-s2"><b>F:broken</b></template>|}
       ^ {|<template data-yuka-failed="L0-s3"><b id="failed3">no</b></template>|}
       ^ {|<template data-yuka-failed="L0-s4"></template>|}));
  tick (fun () ->
      check "filling" "filling" (stream_state ());
      check "the island around a pending fill waits" "none" (attr "yuka-island b" "id");
      push_text 0 (part_line "L0-s3" {|<i id="came">came</i>|});
      tick (fun () ->
          push_error 0;
          tick (fun () ->
              check "broken" "broken" (stream_state ());
              check "a pending await shows its failed view" "failed|none" (attr "#failed" "id" ^ "|" ^ attr "#wait" "id");
              check "a fill that came stays" "came|none" (attr "#came" "id" ^ "|" ^ attr "#failed3" "id");
              check "the default failed view is empty" "" (inner_html "#plain");
              check "no failed view is left to show" "0" (ints (count_selector "template"));
              check "the island shows the failed view of its await" "F:broken" (text_of "yuka-island[data-id=L0-i4]");
              check "its async value failed" {|{"error":"broken"}|} (text_of {|script[data-yuka-async="L0-a1"]|});
              ignore (click "#home" "");
              resolve_headers 1 {|<p id="home-page">home</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
              tick (fun () ->
                  check "a new page is done" "done" (stream_state ());
                  finish ()))))

let streamed_inner_replaced finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  nested_outlets ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  ignore (click "#two" "");
  check "keys" "L0 L1" (call_header 0);
  resolve_stream 0 [| ("yuka-outlet", "L1") |];
  push_text 0 (json_line {|<p id="new">new</p><!--[L1-s1--><i id="wait">wait</i><!--]-->|});
  tick (fun () ->
      check "inner outlet streams" "wait" (attr "#wait" "id");
      ignore (click "#three" "");
      resolve_headers 1 {|<p id="outer-new">outer</p>|} 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
      tick (fun () ->
          check "outer outlet replaced" "outer-new" (attr "#outer-new" "id");
          check "the stream of the replaced inner outlet is aborted" "true" (bools (call_aborted 0));
          finish ()))

let streamed_outlet_under_body_stream finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  log_clear ();
  ignore (click "#two" "");
  resolve_stream 0 [||];
  push_text 0
    (json_line
       (doc "Two"
          ({|<a id="three" href="/three">three</a><!--[s1--><i id="body-wait">wait</i><!--]-->|}
          ^ {|<yuka-outlet data-k="L0" style="display:contents"><p>old</p></yuka-outlet>|})));
  tick (fun () ->
      check "body shell shown" "body-wait" (attr "#body-wait" "id");
      ignore (click "#three" "");
      resolve_stream 1 [| ("yuka-outlet", "L0") |];
      push_text 1 (json_line ({|<p id="three-page">three</p>|} ^ held_island "L0-i4" 4 "L0-s1"));
      tick (fun () ->
          check "outlet shell shown, its island held" "three-page|" (attr "#three-page" "id" ^ "|" ^ log_g ());
          push_text 0 (part_line "s1" "<b>body fill</b>");
          push_text 0 "[]\n";
          push_end 0;
          tick (fun () ->
              check "the end of the body stream does not start an island that the outlet stream holds" "" (log_g ());
              push_text 1 (part_line "L0-s1" "<span>p</span>");
              push_text 1 "[]\n";
              push_end 1;
              tick (fun () ->
                  check "it starts after its own fill" "g0/4" (log_g ());
                  finish ()))))

let streamed_superseded_before_apply finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  deferred_transitions ();
  render ~islands:(runtime_registry [ probe_entry ]) ~transitions:true ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0 (json_line {|<p id="new">new</p><!--[L0-s1--><i id="wait">wait</i><!--]-->|});
  tick (fun () ->
      ignore (click "#home" "");
      run_transition 0;
      tick (fun () ->
          check "a stream whose page is never shown is aborted" "none|true" (attr "#new" "id" ^ "|" ^ bools (call_aborted 0));
          finish ()))

let streamed_fill_stops_island finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  log_clear ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0 (json_line ({|<p id="new">new</p><!--[L0-s1-->|} ^ island_at "L0-i6" 6 ^ "<!--]-->"));
  tick (fun () ->
      check "an island in the loading content starts" "g0/6" (log_g ());
      push_text 0 (part_line "L0-s1" {|<b id="done">done</b>|});
      push_text 0 "[]\n";
      push_end 0;
      tick (fun () ->
          check "the fill replaces the loading content" "done|0" (attr "#done" "id" ^ "|" ^ ints (count_selector "[data-id=L0-i6]"));
          log_clear ();
          State.set probe_runs 1;
          check "the island that the fill removed is stopped" "g1/1" (log_g ());
          finish ()))

let streamed_prefetch_slot finish =
  visible_page (numbered 6);
  resolve_stream 0 [||];
  push_text 0 (json_line (doc "P0" (page {|<!--[s1--><i>wait</i><!--]-->|})));
  tick (fun () ->
      check "a prefetch keeps its place while its answer streams" "4" (ints (calls ()));
      push_text 0 (part_line "s1" "<b>done</b>");
      push_text 0 "[]\n";
      push_end 0;
      tick (fun () ->
          check "the end of its stream starts the newest waiting link" "http://localhost/p5" (urls 4);
          finish ()))

let holder_entry =
  runtime_entry ~name:"Holder" (fun _ ->
      Ok
        (fun () ->
          Effect.after (fun () -> log "gholder");
          element "div" [] [ Private.slot (Private.Slot.empty ()) ]))

let streamed_nested_hold finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry; holder_entry ]) ();
  log_clear ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0
    (json_line
       ({|<yuka-island data-name="Holder" data-id="L0-i3" style="display:contents"><div><!--[$-->|}
       ^ held_island "L0-i4" 4 "L0-s1"
       ^ {|<!--]--></div></yuka-island><script type="application/json" data-yuka-props="L0-i3">0</script>|}));
  tick (fun () ->
      check "an island whose pending fill is only inside a nested island starts at once" "gholder" (log_g ());
      push_text 0 (part_line "L0-s1" "<span>p</span>");
      push_text 0 "[]\n";
      push_end 0;
      tick (fun () ->
          check "the nested island starts after its fill" "gholder|g0/4" (log_g ());
          finish ()))

let own_link_entry =
  runtime_entry ~name:"Own" (fun _ ->
      Ok
        (fun () ->
          element "a"
            [ Yuka.attr "id" "own"; Yuka.attr "href" "/two"; on "click" (fun e -> Event.prevent_default e; log "own") ]
            [ text "own" ]))

let island_link_prevented finish =
  Yuka.stop ();
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    {|<yuka-island data-name="Own" data-id="i1" style="display:contents"><a id="own" href="/two">own</a></yuka-island><script type="application/json" data-yuka-props="i1">0</script>|};
  render ~islands:(runtime_registry [ own_link_entry ]) ();
  let prevented = click "#own" "" in
  check "a link click that an island handles is not navigated" "true|own|0" (bools prevented ^ "|" ^ log_read () ^ "|" ^ ints (calls ()));
  finish ()

let streamed_overlay_back finish =
  Yuka.stop ();
  State.set probe_runs 0;
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ probe_entry ]) ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-layer", "overlay") |];
  push_text 0 (json_line ({|<p id="ov">ov</p>|} ^ held_island "overlay-i4" 4 "s1"));
  tick (fun () ->
      check "the overlay streams" "1|false" (ints (count_selector "yuka-overlay #ov") ^ "|" ^ bools (call_aborted 0));
      back (fun () ->
          check "Back removes the overlay" "0" (ints (count_selector "yuka-overlay"));
          check "Back stops the stream of the overlay" "true" (bools (call_aborted 0));
          finish ()))

let action_after_navigation_started finish =
  setup links;
  plain_start ();
  ignore (click "#l" "");
  let _ = Action.call act "x" in
  resolve_with 1 {|{"ok":"y"}|} "" 200 "application/json";
  tick (fun () ->
      let text, headers = cached (doc "Two" (page {|<a id="m" href="/three">three</a><a id="l" href="/two">two</a>|})) 60 in
      resolve_headers 0 text 200 headers;
      tick (fun () ->
          check "shown" "/two" (location_ ());
          ignore (click "#m" "");
          resolve_call 2 (doc "Three" (page {|<a id="l" href="/two">two</a>|})) "";
          tick (fun () ->
              ignore (click "#l" "");
              check "an answer requested before the action is not kept" "4" (ints (calls ()));
              finish ())))

let clear_aborts_prefetch finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  let _ = Action.call act "x" in
  resolve_with 1 {|{"ok":"y"}|} "" 200 "application/json";
  tick (fun () ->
      check "the dropped prefetch is aborted" "true" (bools (call_aborted 0));
      finish ())

let waiter_after_unmount finish =
  setup links;
  plain_start ();
  ignore_abort ();
  fire "#l" "pointerdown";
  ignore (click "#l" "");
  let _ = Action.call act "x" in
  resolve_with 1 {|{"ok":"y"}|} "" 200 "application/json";
  tick (fun () ->
      stop ();
      resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
      tick (fun () ->
          check "no swap after stop" links (body_html ());
          check "no push" "/start?x=1" (location_ ());
          finish ()))

let popstate_cancels_waiter finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  ignore (click "#l" "");
  popstate_to "/start?x=1";
  resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
  tick (fun () ->
      check "a popstate to the shown page cancels the waiting navigation" links (body_html ());
      finish ())

let transition_token finish =
  setup links;
  deferred_transitions ();
  render ~islands:(runtime_registry []) ~transitions:true ();
  ignore (click "#l" "");
  resolve_call 0 (doc "Two" (page {|<a id="m" href="/three">three</a>|})) "";
  tick (fun () ->
      check "state is updated before the transition runs" "/two" (location_ ());
      check "the DOM waits for the callback" (page {|<a id="l" href="/two" data-yuka-pending="">two</a><a id="m" href="/three">three</a>|}) (body_html ());
      run_transition 0;
      check "swapped in the callback" (page {|<a id="m" href="/three">three</a>|}) (body_html ());
      ignore (click "#m" "");
      resolve_call 1 (doc "Three" (page "<p>3</p>")) "";
      tick (fun () ->
          check "two transitions" "2" (ints (transitions_count ()));
          run_transition 1;
          finish_transition 0;
          tick (fun () ->
              check "an older transition does not remove the attribute" "push" (nav_attr ());
              finish_transition 1;
              tick (fun () ->
                  check "removed by the last one" "null" (nav_attr ());
                  finish ()))))

let race_page body n = page ({|<a id="l" href="/two">two</a><a id="m" href="/three">three</a>|} ^ body ^ island n)

let race_start () =
  State.set probe_runs 0;
  setup (race_page "<p>start</p>" 1);
  deferred_transitions ();
  render ~islands:(runtime_registry [ probe_entry ]) ~transitions:true ();
  set_scroll 300.;
  ignore (click "#l" "");
  resolve_call 0 (doc "Two" (page ("<p>two</p>" ^ island 2))) ""

let back_before_transition finish =
  race_start ();
  let start = race_page "<p>start</p>" 1 in
  tick (fun () ->
      check "the URL of the page that waits for its transition" "/two" (location_ ());
      log_clear ();
      back (fun () ->
          run_transition 0;
          check "the abandoned page is never put in the DOM" start (body_html ());
          check "location" "/start?x=1" (location_ ());
          check "title" "start" (title ());
          check "the shown page is not fetched again" "1" (ints (calls ()));
          check "scroll of the entry restored, no island started" "scroll:300" (log_read ());
          check "not navigating" "false" (navigating ());
          finish_transition 0;
          tick (fun () ->
              check "attribute removed" "null" (nav_attr ());
              forward (fun () ->
                  check "forward loads the abandoned entry" "/two" (call_url 1);
                  resolve_call 1 (doc "Two" (page ("<p>two</p>" ^ island 2))) "";
                  tick (fun () ->
                      run_transition 1;
                      tick (fun () ->
                          check "shown" (page ("<p>two</p>" ^ island 2)) (body_html ());
                          check "an entry that was never shown starts at the top, its island starts"
                            "scroll:300|scroll:0|g0/2" (log_read ());
                          finish ()))))))

let newer_before_transition fetched kept (start_newer : unit -> unit) finish =
  race_start ();
  tick (fun () ->
      log_clear ();
      start_newer ();
      check "the newer navigation fetches" fetched (call_url 1);
      run_transition 0;
      check "the abandoned page is never put in the DOM" kept (body_html ());
      check "still navigating" "true" (navigating ());
      check "no scroll, no island started" "" (log_read ());
      resolve_call 1 (doc "Three" (page ("<p>three</p>" ^ island 3))) "";
      tick (fun () ->
          check "one transition per shown navigation" "2" (ints (transitions_count ()));
          run_transition 1;
          tick (fun () ->
              check "the newer page" (page ("<p>three</p>" ^ island 3)) (body_html ());
              check "location" "/three" (location_ ());
              check "title" "Three" (title ());
              check "scrolled to the top, its island started" "scroll:0|g0/3" (log_read ());
              check "not navigating" "false" (navigating ());
              finish_transition 0;
              finish_transition 1;
              tick (fun () ->
                  check "attribute removed" "null" (nav_attr ());
                  log_clear ();
                  back (fun () ->
                      check "back to the abandoned entry loads it" "/two" (call_url 2);
                      resolve_call 2 (doc "Two" (page ("<p>two</p>" ^ island 2))) "";
                      tick (fun () ->
                          run_transition 2;
                          tick (fun () ->
                              check "shown" (page ("<p>two</p>" ^ island 2)) (body_html ());
                              check "an entry that was never shown starts at the top" "scroll:0|g0/2" (log_read ());
                              finish ())))))))

let stop_before_transition finish =
  race_start ();
  tick (fun () ->
      log_clear ();
      stop ();
      run_transition 0;
      check "no swap after stop" (race_page "<p>start</p>" 1) (body_html ());
      check "not navigating" "false" (navigating ());
      tick (fun () ->
          check "no scroll, no island started" "" (log_read ());
          finish ()))

let back_forward_before_transition finish =
  race_start ();
  tick (fun () ->
      back (fun () ->
          log_clear ();
          forward (fun () ->
              check "forward loads the entry that waits for its update" "/two" (call_url 1);
              run_transition 0;
              check "the older update does nothing" (race_page "<p>start</p>" 1) (body_html ());
              resolve_call 1 (doc "Two" (page ("<p>two</p>" ^ island 2))) "";
              tick (fun () ->
                  run_transition 1;
                  tick (fun () ->
                      check "shown" (page ("<p>two</p>" ^ island 2)) (body_html ());
                      check "an entry that was never shown starts at the top" "scroll:0|g0/2" (log_read ());
                      finish ())))))

let popstate_replaced_scroll finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  ignore (click "#a" "");
  resolve_call 0 (doc "A" (page {|<a id="b" href="/b">b</a>|})) "";
  tick (fun () ->
      set_scroll 50.;
      ignore (click "#b" "");
      resolve_call 1 (doc "B" (page "b")) "";
      tick (fun () ->
          set_scroll 70.;
          back (fun () ->
              check "the first popstate loads a" "/a" (call_url 2);
              set_scroll 90.;
              back (fun () ->
                  check "the second popstate loads the start page" "/start?x=1" (call_url 3);
                  resolve_call 3 (doc "S" (page "s")) "";
                  tick (fun () ->
                      check "the start page is shown" (page "s") (body_html ());
                      log_clear ();
                      forward (fun () ->
                          resolve_call 4 (doc "A" (page "a")) "";
                          tick (fun () ->
                              check "a, never shown in between, keeps its own scroll" "scroll:50" (log_read ());
                              log_clear ();
                              forward (fun () ->
                                  resolve_call 5 (doc "B" (page "b")) "";
                                  tick (fun () ->
                                      check "b has the scroll of the last time it was shown" "scroll:90" (log_read ());
                                      finish ())))))))))

let transition_error finish =
  setup links;
  raising_transition ();
  render ~islands:(runtime_registry []) ~transitions:true ();
  ignore (click "#l" "");
  scroll_throws ();
  resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
  tick (fun () ->
      wait 20 (fun () ->
          check "the error does not escape into the transition, it is reported"
            "jsdom:Uncaught [Error: scroll failed]" (log_read ());
          finish ()))

let eviction finish =
  let ids = List.init 31 (fun i -> "p" ^ ints i) in
  setup (page (String.concat "" (List.map (fun id -> {|<a id="|} ^ id ^ {|" href="/|} ^ id ^ {|">x</a>|}) ids)));
  plain_start ();
  List.iter (fun id -> fire ("#" ^ id) "pointerdown") ids;
  check "an evicted prefetch in flight is aborted" "true" (bools (call_aborted 0));
  check "the others are not" "false" (bools (call_aborted 1));
  finish ()

let replace_keeps_others finish =
  let ids = List.init 29 (fun i -> "p" ^ ints i) in
  setup (page ({|<a id="x" href="/x">x</a>|} ^ String.concat "" (List.map (fun id -> {|<a id="|} ^ id ^ {|" href="/|} ^ id ^ {|">x</a>|}) ids)));
  plain_start ();
  List.iter (fun id -> fire ("#" ^ id) "pointerdown") ids;
  Browser.navigate "/x";
  fire "#x" "pointerdown";
  check "30 entries" "31" (ints (calls ()));
  let text, headers = cached (doc "X" (page "<p>x</p>")) 60 in
  resolve_headers 29 text 200 headers;
  tick (fun () ->
      Browser.navigate "/p0";
      check "replacing an entry evicts nothing: the oldest is still used" "31" (ints (calls ()));
      finish ())

let pointer_buttons finish =
  setup links;
  plain_start ();
  fire_mouse "#l" "pointerdown" 1 false;
  fire_mouse "#l" "pointerdown" 0 true;
  check "middle button or a modifier: no prefetch" "0" (ints (calls ()));
  fire "#l" "touchstart";
  check "touch prefetches" "1" (ints (calls ()));
  fire_mouse "#m" "pointerdown" 0 false;
  check "primary button prefetches" "2" (ints (calls ()));
  finish ()

let not_cacheable finish =
  let rec go = function
    | [] -> finish ()
    | (name, value, expected) :: rest ->
        setup links;
        plain_start ();
        ignore (click "#l" "");
        resolve_headers 0 (doc "Two" (page {|<a id="m" href="/three">three</a><a id="l" href="/two">two</a>|})) 200
          [| ("cache-control", value) |];
        tick (fun () ->
            ignore (click "#m" "");
            resolve_call 1 (doc "Three" (page {|<a id="l" href="/two">two</a>|})) "";
            tick (fun () ->
                ignore (click "#l" "");
                check name expected (ints (calls ()));
                go rest))
  in
  go
    [ ("no-cache is not kept", "private, no-cache, max-age=60", "3");
      ("no-store is not kept", "no-store, max-age=60", "3");
      ("must-revalidate is kept within max-age", "max-age=60, must-revalidate", "2") ]

let thirty_entries finish =
  let ids = List.init 31 (fun i -> "p" ^ ints i) in
  setup (page (String.concat "" (List.map (fun id -> {|<a id="|} ^ id ^ {|" href="/|} ^ id ^ {|">x</a>|}) ids)));
  plain_start ();
  List.iter (fun id -> fire ("#" ^ id) "pointerdown") ids;
  check "31 prefetches" "31" (ints (calls ()));
  List.iteri (fun i _ -> resolve_call i (doc "P" (page "<p>p</p>")) "") ids;
  tick (fun () ->
      ignore (click "#p0" "");
      check "the oldest was dropped" "32" (ints (calls ()));
      Browser.navigate "/p1";
      check "the next one is kept" "32" (ints (calls ()));
      finish ())

let unmount_clears finish =
  setup links;
  plain_start ();
  fire "#l" "pointerdown";
  stop ();
  check "prefetch aborted" "true" (bools (call_aborted 0));
  plain_start ();
  ignore (click "#l" "");
  check "a new fetch after stop" "2" (ints (calls ()));
  finish ()

let router_loaded : unit -> bool =
  [%mel.raw
    {|function () { return Object.keys(require.cache).some(function (k) { return k.endsWith("/yuka/navigation.js") }) }|}]

let marked_link_loads_nothing finish =
  setup (page {|<a id="l" href="/two" data-yuka-prefetch="visible">x</a>|});
  plain_start ();
  wait 30 (fun () ->
      check "a data-yuka-prefetch=visible link does not load the navigation code at start" "false" (bools (router_loaded ()));
      finish ())

let navigation_off_loads_nothing finish =
  setup (page {|<a id="l" href="/two">x</a>|});
  render ~islands:(runtime_registry []) ~navigation:false ();
  fire "#l" "pointerover";
  fire "#l" "pointerdown";
  check "click not intercepted" "false" (bools (click "#l" ""));
  popstate_to "/other";
  wait 30 (fun () ->
      check "no navigation code" "false" (bools (router_loaded ()));
      check "no fetch" "0" (ints (calls ()));
      finish ())

let cold_click finish =
  setup (page {|<a id="l" href="/issue/1">go</a>|});
  plain_start ();
  check "no navigation code at start" "false" (bools (router_loaded ()));
  check "first click prevented at once" "true" (bools (click "#l" ""));
  check "no fetch before the code loads" "0" (ints (calls ()));
  until "the click fetches once the code loads" (fun () -> calls () > 0)
    (fun () ->
      check "navigation code loaded" "true" (bools (router_loaded ()));
      check "one fetch" "1" (ints (calls ()));
      check "fetched url" "http://localhost/issue/1" (call_url 0);
      resolve_call 0 (doc "Issue 1" (page "<p>one</p>")) "";
      tick (fun () ->
          check "body swapped" (page "<p>one</p>") (body_html ());
          check "pushed" "/issue/1" (location_ ());
          check "scrolled to the top, no full page load" "scroll:0" (log_read ());
          finish ()))
    100

let history_entries : unit -> unit =
  [%mel.raw
    {|function () {
  window.history.replaceState({ yukaKey: "1-1" }, "", "/first");
  window.history.pushState({ yukaKey: "2-1" }, "", "/second");
}|}]

let cold_back_forward finish =
  setup (page "<p>second</p>");
  history_entries ();
  plain_start ();
  let length = history_length () in
  check "no navigation code at start" "false" (bools (router_loaded ()));
  back (fun () ->
    until "back fetches once the code loads" (fun () -> calls () > 0)
      (fun () ->
        check "back fetches the first page" "/first" (call_url 0);
        resolve_call 0 (doc "First" (page "<p>first</p>")) "";
        tick (fun () ->
            check "first shown" (page "<p>first</p>") (body_html ());
            check "at first" "/first" (location_ ());
            forward (fun () ->
              until "forward fetches" (fun () -> calls () > 1)
                (fun () ->
                  check "forward fetches the second page" "/second" (call_url 1);
                  resolve_call 1 (doc "Second" (page "<p>second again</p>")) "";
                  tick (fun () ->
                      check "second shown" (page "<p>second again</p>") (body_html ());
                      check "no push" (ints length) (ints (history_length ()));
                      check "scroll restored, no full page load" "scroll:0|scroll:0" (log_read ());
                      finish ()))
                100)))
      100)

let cold_route_push_back_scroll finish =
  check "no navigation code at start" "false" (bools (router_loaded ()));
  route_push_back_scroll finish

let history_state_key : unit -> string =
  [%mel.raw "function () { const s = window.history.state; return (s && s.yukaKey) || '' }"]

let replace_url finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  let length = history_length () and key = history_state_key () in
  Browser.replace_url "/start?q=router&label=bug";
  check "url replaced" "/start?q=router&label=bug" (location_ ());
  check "no new entry" (ints length) (ints (history_length ()));
  check "history key kept" key (history_state_key ());
  check "no fetch, no page load" "0," (ints (calls ()) ^ "," ^ log_read ());
  List.iter Browser.replace_url ("https://other.example/x" :: script_urls);
  check "another origin and script URLs do nothing" "/start?q=router&label=bug" (location_ ());
  popstate_to "/start?x=1";
  until "a popstate to the URL before the replace loads it" (fun () -> calls () > 0)
    (fun () ->
      check "fetches the first URL" "/start?x=1" (call_url 0);
      finish ())
    100

let replace_url_back finish =
  setup (page {|<a id="a" href="/a">a</a>|});
  plain_start ();
  Browser.replace_url "/start?q=router";
  ignore (click "#a" "");
  until "the click fetches" (fun () -> calls () > 0)
    (fun () ->
      resolve_call 0 (doc "A" (page "<p>a</p>")) "";
      tick (fun () ->
          back (fun () ->
            until "back fetches" (fun () -> calls () > 1)
              (fun () ->
                check "back loads the replaced URL" "/start?q=router" (call_url 1);
                finish ())
              100)))
    100

let same_url_replaces finish =
  let links = page {|<a id="here" href="/start?x=1">here</a><a id="a" href="/a">a</a>|} in
  setup links;
  plain_start ();
  let length = history_length () and first = history_state_key () in
  ignore (click "#here" "");
  until "the click fetches" (fun () -> calls () > 0)
    (fun () ->
      resolve_call 0 (doc "Start" links) "";
      tick (fun () ->
          let second = history_state_key () in
          check "a click on the link of the shown page adds no entry" (ints length) (ints (history_length ()));
          check "the entry gets a new key" "true" (bools (second <> "" && second <> first));
          Browser.navigate (location_ ());
          resolve_call 1 (doc "Start" links) "";
          tick (fun () ->
              check "a navigation to the URL shown, as after a form success, adds no entry" (ints length)
                (ints (history_length ()));
              check "at the same URL" "/start?x=1" (location_ ());
              set_scroll 120.;
              ignore (click "#a" "");
              resolve_call 2 (doc "A" (page "<p>a</p>")) "";
              tick (fun () ->
                  check "a navigation to another URL pushes" (ints (length + 1)) (ints (history_length ()));
                  log_clear ();
                  back (fun () ->
                      check "one Back returns to the page" "/start?x=1" (location_ ());
                      resolve_call 3 (doc "Start" links) "";
                      tick (fun () ->
                          check "its scroll is restored" "scroll:120" (log_read ());
                          finish ()))))))
    100

let replace_navigations finish =
  let links = page {|<a id="r" href="/a" data-yuka-replace>a</a><a id="p" href="/p">p</a>|} in
  setup links;
  plain_start ();
  let length = history_length () in
  ignore (click "#r" "");
  until "the click fetches" (fun () -> calls () > 0)
    (fun () ->
      resolve_call 0 (doc "A" links) "";
      tick (fun () ->
          check "a link with data-yuka-replace adds no entry" (ints length) (ints (history_length ()));
          check "at the URL of the link" "/a" (location_ ());
          Browser.navigate ~replace:true "/b";
          resolve_call 1 (doc "B" links) "";
          tick (fun () ->
              check "Browser.navigate ~replace:true adds no entry" (ints length) (ints (history_length ()));
              check "at its URL" "/b" (location_ ());
              Yuka.runtime_route_replace "/c";
              check "Routes.replace to another page loads it" "3" (ints (calls ()));
              resolve_call 2 (doc "C" links) "";
              tick (fun () ->
                  check "Routes.replace to another page adds no entry" (ints length) (ints (history_length ()));
                  check "at the replaced URL" "/c" (location_ ());
                  ignore (click "#p" "");
                  resolve_call 3 (doc "P" links) "";
                  tick (fun () ->
                      check "a link with no attribute pushes" (ints (length + 1)) (ints (history_length ()));
                      back (fun () ->
                          check "Back goes to the entry that the replace navigations wrote" "/c" (location_ ());
                          finish ()))))))
    100

let keep_scroll finish =
  let links = page {|<a id="k" href="/a#sec" data-yuka-keep-scroll>k</a>|} in
  setup links;
  plain_start ();
  set_scroll 300.;
  log_clear ();
  ignore (click "#k" "");
  resolve_call 0 (doc "A" (page {|<h1 id="h">A</h1><h2 id="sec">s</h2>|} ^ links)) "";
  tick (fun () ->
      check "a link with data-yuka-keep-scroll keeps the scroll" "true"
        (bools (List.mem (log_scrolls ()) [ ""; "scroll:300" ]));
      check "at the URL of the link" "/a#sec" (location_ ());
      check "the focus still moves to the fragment target" "sec" (focused ());
      check "the title is still announced" "A" (announced ());
      set_scroll 120.;
      log_clear ();
      Browser.navigate ~keep_scroll:true "/b";
      set_scroll 450.;
      resolve_call 1 (doc "B" (page {|<h1 id="hb">B</h1>|})) "";
      tick (fun () ->
          check "Browser.navigate ~keep_scroll:true keeps the scroll the user made while the page loaded" "true"
            (bools (List.mem (log_scrolls ()) [ ""; "scroll:450" ]));
          check "at its URL" "/b" (location_ ());
          check "the focus still moves to the h1" "hb" (focused ());
          check "the title is still announced" "B" (announced ());
          log_clear ();
          Browser.navigate "/c";
          resolve_call 2 (doc "C" (page "c")) "";
          tick (fun () ->
              check "a navigation with no option scrolls to the top" "scroll:0" (log_scrolls ());
              finish ())))

let refresh_in_place finish =
  let body n extra =
    page ({|<h1 id="h">|} ^ n ^ {|</h1>|} ^ extra ^ {|<p><button>go</button></p><a id="a" href="/a">a</a>|})
  in
  setup (body "one" {|<input id="q">|});
  plain_start ();
  let length = history_length () and before = announced () in
  set_scroll 300.;
  focus_on "#q";
  log_clear ();
  Browser.refresh ();
  check "Browser.navigating is true during a refresh" "true" (navigating ());
  until "the refresh fetches" (fun () -> calls () > 0)
    (fun () ->
      check "it asks for the URL shown" "true" (bools (Js.String.includes ~search:"/start?x=1" (call_url 0)));
      resolve_headers 0 (doc "Two" (body "two" {|<input id="q">|})) 200 [| ("cache-control", "private, max-age=60") |];
      tick (fun () ->
          check "the fresh server content is shown" "two" (attr_text "#h");
          check "Browser.navigating is false after it" "false" (navigating ());
          check "no new history entry" (ints length) (ints (history_length ()));
          check "at the same URL" "/start?x=1" (location_ ());
          check "the scroll is kept" "true" (bools (List.mem (log_scrolls ()) [ ""; "scroll:300" ]));
          check "the focus stays on the field with the same id" "q" (focused ());
          check "the announcer does not change" before (announced ());
          focus_on "button";
          set_scroll 120.;
          log_clear ();
          Browser.refresh ();
          until "a refresh does not use the cached answer" (fun () -> calls () > 1)
            (fun () ->
              resolve_call 1 (doc "Three" (body "three" {|<input id="q">|})) "";
              tick (fun () ->
                  check "new content again" "three" (attr_text "#h");
                  check "the focus stays on the button at the same place" "button" (focused ());
                  check "the scroll is kept again" "true" (bools (List.mem (log_scrolls ()) [ ""; "scroll:120" ]));
                  focus_on "#a";
                  Browser.refresh ();
                  until "the third refresh fetches" (fun () -> calls () > 2)
                    (fun () ->
                      resolve_call 2 (doc "Four" (page {|<h1 id="h">four</h1>|})) "";
                      tick (fun () ->
                          check "when the focused element is gone, the focus moves to the h1" "h" (focused ());
                          check "the announcer still does not change" before (announced ());
                          check "still no new history entry" (ints length) (ints (history_length ()));
                          finish ()))
                    100))
            100))
    100

let browser_prefetch finish =
  setup links;
  plain_start ();
  Browser.prefetch "/two";
  until "Browser.prefetch fetches" (fun () -> calls () > 0)
    (fun () ->
      check "the URL" "/two" (call_url 0);
      check "as a hover prefetch" "hover" (prefetch_header 0);
      Browser.prefetch "/two";
      check "a URL in flight is not fetched again" "1" (ints (calls ()));
      resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
      tick (fun () ->
          Browser.navigate "/two";
          tick (fun () ->
              check "the navigation uses the prefetched answer, no second request" "1" (ints (calls ()));
              check "page shown" (page "<p>two</p>") (body_html ());
              check "pushed" "/two" (location_ ());
              finish ())))
    100

let browser_prefetch_rules finish =
  setup (level "off" ^ links);
  plain_start ();
  Browser.prefetch "/two";
  setup links;
  save_data ();
  plain_start ();
  Browser.prefetch "/two";
  setup links;
  plain_start ();
  Browser.prefetch "http://example.com/two";
  Browser.prefetch "javascript:alert(1)";
  wait 30 (fun () ->
      check "no request at the level off, under saveData, to another origin or for an unsafe URL" "0" (ints (calls ()));
      Browser.prefetch "/two";
      resolve_headers 0 "" 204 (refusal "off");
      tick (fun () ->
          Browser.prefetch "/two";
          check "a URL the server refused is not prefetched again" "1" (ints (calls ()));
          fire "#m" "pointerdown";
          resolve_headers 1 "" 204 (refusal "visible");
          tick (fun () ->
              Browser.prefetch "/three";
              check "a URL refused above hover is prefetched" "/three|hover" (urls 2 ^ "|" ^ prefetch_header 2);
              Browser.navigate "/two";
              check "the navigation to the refused URL fetches" "4|undefined" (ints (calls ()) ^ "|" ^ prefetch_header 3);
              resolve_call 3 (doc "Two" (page "<p>two</p>")) "";
              tick (fun () ->
                  check "shown" "/two" (location_ ());
                  finish ()))))

let cold_prefetch finish =
  setup links;
  Browser.prefetch "/two";
  setup links;
  render ~islands:(runtime_registry []) ~navigation:false ();
  Browser.prefetch "/two";
  setup (level "off" ^ links);
  plain_start ();
  Browser.prefetch "/two";
  wait 30 (fun () ->
      check "before render, without navigation and at the level off: no navigation code" "false" (bools (router_loaded ()));
      check "and no request" "0" (ints (calls ()));
      setup links;
      plain_start ();
      Browser.prefetch "/two";
      check "no fetch before the code loads" "0" (ints (calls ()));
      until "the prefetch fetches once the code loads" (fun () -> calls () > 0)
        (fun () ->
          check "navigation code loaded" "true" (bools (router_loaded ()));
          check "a hover prefetch" "/two|hover" (call_url 0 ^ "|" ^ prefetch_header 0);
          ignore (click "#l" "");
          check "the click uses the prefetch" "1" (ints (calls ()));
          resolve_call 0 (doc "Two" (page "<p>two</p>")) "";
          tick (fun () ->
              check "page shown" (page "<p>two</p>") (body_html ());
              check "still one request" "1" (ints (calls ()));
              stop ();
              Browser.prefetch "/three";
              wait 30 (fun () ->
                  check "after stop: no request" "1" (ints (calls ()));
                  finish ())))
        100)

let fire_touch : string -> string -> unit =
  [%mel.raw
    "function (sel, name) { document.querySelector(sel).dispatchEvent(new window.Event(name, { bubbles: true })) }"]

let events_off_links_load_nothing finish =
  setup (page {|<button id="b">b</button><input id="i"><a id="l" href="/two">x</a>|});
  plain_start ();
  List.iter (fire "#b") [ "pointerover"; "pointerdown"; "pointerout" ];
  fire_touch "#b" "touchstart";
  List.iter (fire_touch "#i") [ "focusin"; "focusout" ];
  wait 30 (fun () ->
      check "no navigation code after events off links" "false" (bools (router_loaded ()));
      finish ())

let hover_loads_and_prefetches finish =
  setup (page {|<a id="l" href="/two">x</a>|});
  plain_start ();
  fire "#l" "pointerover";
  until "a hover on a link loads the navigation code" router_loaded
    (fun () ->
      wait 80 (fun () ->
          check "the hover prefetches once the code loads" "1" (ints (calls ()));
          check "prefetch header" "hover" (prefetch_header 0);
          finish ()))
    100

let block_router : string -> unit =
  [%mel.raw
    {|function (mode) {
  globalThis.__imports = 0;
  require("node:module").registerHooks({
    resolve: function (specifier, context, next) {
      if (specifier !== "yuka/navigation.js") return next(specifier, context);
      globalThis.__imports++;
      if (mode === "stall")
        return { url: "data:text/javascript,await new Promise(function () {})", shortCircuit: true };
      throw new Error("blocked");
    },
  });
  globalThis.__errors = [];
  console.error = function (m) { globalThis.__errors.push(String(m)); };
}|}]

let imports : unit -> int = [%mel.raw "function () { return globalThis.__imports }"]

let load_errors : unit -> int =
  [%mel.raw
    "function () { return globalThis.__errors.filter(function (m) { return m.indexOf('cannot load navigation') >= 0 }).length }"]

let fire_window : string -> unit =
  [%mel.raw "function (name) { window.dispatchEvent(new window.Event(name)) }"]

let stop_during_stall finish =
  setup (page {|<a id="l" href="/two">x</a><a id="m" href="/three">y</a>|});
  plain_start ();
  ignore (click "#l" "");
  wait 1000 (fun () ->
      stop ();
      plain_start ();
      wait 2500 (fun () ->
          check "no give-up after a stop and a new render" "" (log_read ());
          check "no error" "0" (ints (load_errors ()));
          check "a click is still taken" "true" (bools (click "#m" ""));
          stop ();
          finish ()))

let leaving_drops_waiting finish =
  setup (page {|<a id="l" href="/two">x</a>|});
  plain_start ();
  ignore (click "#l" "");
  fire_window "beforeunload";
  wait 3200 (fun () ->
      check "a page that is leaving gets no late location.assign" "" (log_read ());
      check "no error" "0" (ints (load_errors ()));
      stop ();
      finish ())

let stalled_import finish =
  setup (level "visible" ^ page {|<a id="l" href="/two">x</a><a id="m" href="/three">y</a>|});
  plain_start ();
  wait 1000 (fun () ->
      check "the click is prevented while the code loads" "true" (bools (click "#l" ""));
      check "navigating while the code loads" "true" (navigating ());
      wait 2500 (fun () ->
          check "no full load 2.5 s after the click (the timer starts at the click)" "" (log_read ());
          wait 700 (fun () ->
              check "3.2 s after the click the waiting click is a full page load" "assign" (log_read ());
              check "not navigating after the full load starts" "false" (navigating ());
              check "one error" "1" (ints (load_errors ()));
              check "a later click is not prevented" "false" (bools (click "#m" ""));
              finish ())))

let failed_import finish =
  setup (page {|<a id="l" href="/two">x</a><a id="m" href="/three">y</a>|});
  plain_start ();
  fire "#l" "pointerover";
  wait 100 (fun () ->
      check "one import" "1" (ints (imports ()));
      check "one error" "1" (ints (load_errors ()));
      check "a click after the failure is not prevented" "false" (bools (click "#m" ""));
      fire "#m" "pointerover";
      fire "#l" "pointerdown";
      Browser.navigate "/four";
      wait 100 (fun () ->
          check "no new import" "1" (ints (imports ()));
          check "no new error" "1" (ints (load_errors ()));
          check "clicks and Browser.navigate are full loads" "assign|assign" (log_read ());
          finish ()))

let throwing_scroll : unit -> unit =
  [%mel.raw
    {|function () {
  Object.defineProperty(window, "scrollY", { get: function () { throw new Error("scrollY broken"); }, configurable: true });
  globalThis.__errors = [];
  console.error = function (m) { globalThis.__errors.push(String(m)); };
}|}]

let replay_errors : unit -> string =
  [%mel.raw
    "function () { return globalThis.__errors.map(function (m) { return m.indexOf('cannot load') >= 0 ? 'load' : 'replay' }).join(',') }"]

let replay_error finish =
  setup (page {|<a id="l" href="/two">x</a><a id="m" href="/three">y</a>|});
  throwing_scroll ();
  plain_start ();
  ignore (click "#l" "");
  ignore (click "#m" "");
  until "the code loads" router_loaded
    (fun () ->
      wait 30 (fun () ->
          check "each waiting click that throws is a full load" "assign|assign" (log_read ());
          check "reported as replay errors, not a load failure" "replay,replay" (replay_errors ());
          finish ()))
    100

let stub_io : string -> unit =
  [%mel.raw
    {|function (mode) {
  globalThis.__ioMode = mode;
  globalThis.__ioQueue = [];
  globalThis.__ioGone = 0;
  window.IntersectionObserver = function (cb, options) {
    let live = !(options && options.rootMargin);
    const o = this;
    this.observe = function (el) {
      if (!live || globalThis.__ioMode === "never") return;
      const r = (el.getAttribute("data-r") || "").split(",").map(Number);
      const entry = { target: el, isIntersecting: r.length === 4, boundingClientRect: { left: r[0], top: r[1], width: r[2], height: r[3] } };
      if (globalThis.__ioMode === "late") globalThis.__ioQueue.push({ entry: entry, send: function (es) { if (live) cb(es, o); } });
      else cb([entry], o);
    };
    this.unobserve = function () {};
    this.disconnect = function () { if (live) globalThis.__ioGone++; live = false; };
  };
}|}]

let stub_rects () = stub_io "sync"
let io_mode : string -> unit = [%mel.raw "function (m) { globalThis.__ioMode = m }"]
let io_gone : unit -> int = [%mel.raw "function () { return globalThis.__ioGone }"]

let io_flush : int -> unit =
  [%mel.raw
    {|function (k) {
  const q = globalThis.__ioQueue.splice(0, k);
  if (q.length) q[0].send(q.map(function (x) { return x.entry; }));
}|}]

let glide_at : int -> string -> float -> float -> float -> float -> int -> unit =
  [%mel.raw
    {|function (dt, kind, x0, y0, x1, y1, n) {
  for (let i = 1; i <= n; i++) {
    globalThis.__now += dt;
    document.body.dispatchEvent(new window.PointerEvent("pointermove", {
      bubbles: true, pointerType: kind, clientX: x0 + (x1 - x0) * i / n, clientY: y0 + (y1 - y0) * i / n,
    }));
  }
}|}]

let glide kind = glide_at 16 kind
let mouse x0 y0 x1 y1 n = glide "mouse" x0 y0 x1 y1 n

let stub_visibility : unit -> unit =
  [%mel.raw
    {|function () {
  window.Element.prototype.checkVisibility = function (o) {
    return !(o && o.opacityProperty && o.visibilityProperty && this.hasAttribute("data-hidden"));
  };
}|}]
let fire_scroll : unit -> unit = [%mel.raw "function () { window.dispatchEvent(new window.Event('scroll')) }"]
let set_rect : string -> string -> unit =
  [%mel.raw "function (sel, r) { document.querySelector(sel).setAttribute('data-r', r) }"]

let add_link : string -> unit =
  [%mel.raw "function (h) { document.querySelector('main').insertAdjacentHTML('beforeend', h) }"]

let target_link = {|<a id="l" href="/two" data-r="400,390,100,20">two</a>|}

let toward ?(meta = "") links =
  setup (meta ^ page links);
  stub_rects ();
  plain_start ()

let trajectory_prefetch finish =
  toward target_link;
  mouse 0. 400. 300. 400. 30;
  check "a path toward a link sends one prefetch before any hover" "1" (ints (calls ()));
  check "to that link" "http://localhost/two" (call_url 0);
  check "it names its trigger" "trajectory" (prefetch_header 0);
  check "with normal priority" "undefined" (call_priority 0);
  resolve_call 0 (assets [ preload "/a.js" ]) "";
  tick (fun () ->
      check "a trajectory answer warms nothing" "" (warmed ());
      fire "#l" "pointerover";
      wait 60 (fun () ->
          check "a hover on a predicted link sends no second request" "1" (ints (calls ()));
          check "and warms its assets" "modulepreload:http://localhost/a.js" (warmed ());
          toward ~meta:(level "visible") target_link;
          mouse 0. 400. 300. 400. 30;
          check "level visible: a path also prefetches" "1|trajectory" (ints (calls ()) ^ "|" ^ prefetch_header 0);
          finish ()))

let trajectory_misses finish =
  toward target_link;
  mouse 0. 400. 39. 400. 40;
  check "a slow movement sends nothing" "0" (ints (calls ()));
  toward target_link;
  mouse 600. 400. 900. 400. 30;
  check "a link behind the pointer is not chosen" "0" (ints (calls ()));
  toward ({|<a id="f" href="/far" data-r="700,390,100,20">far</a>|} ^ {|<a id="n" href="/near" data-r="400,390,100,20">near</a>|});
  mouse 0. 400. 200. 400. 20;
  check "of two links on the ray the nearer wins" "http://localhost/near" (urls 0);
  List.iter
    (fun kind ->
      toward target_link;
      glide kind 0. 400. 300. 400. 30;
      check (kind ^ ": nothing") "0" (ints (calls ())))
    [ "pen"; "touch" ];
  toward {|<a id="l" href="/two" data-r="400,390,100,20" data-yuka-prefetch="off">two</a>|};
  mouse 0. 400. 300. 400. 30;
  check "data-yuka-prefetch=off: nothing" "0" (ints (calls ()));
  setup (page target_link);
  stub_rects ();
  save_data ();
  plain_start ();
  mouse 0. 400. 300. 400. 30;
  check "save data: nothing" "0" (ints (calls ()));
  finish ()

let trajectory_levels finish =
  List.iter
    (fun l ->
      setup (level l ^ page target_link);
      stub_rects ();
      count_listeners ();
      plain_start ();
      mouse 0. 400. 300. 400. 30;
      check (l ^ ": nothing") "0" (ints (calls ()));
      check (l ^ ": no movement listener") "0,0" (move_listeners ()))
    [ "hover"; "off" ];
  setup (page target_link);
  stub_rects ();
  count_listeners ();
  plain_start ();
  check "the router listens to movement" "1,1" (move_listeners ());
  stop ();
  check "stop removes the listener" "1,0" (move_listeners ());
  mouse 0. 400. 300. 400. 30;
  check "after stop: nothing" "0" (ints (calls ()));
  finish ()

let trajectory_refused finish =
  toward target_link;
  mouse 0. 400. 150. 400. 15;
  check "one prediction" "1" (ints (calls ()));
  resolve_headers 0 "" 204 (refusal "hover");
  tick (fun () ->
      mouse 150. 400. 300. 400. 15;
      check "after a 204 hover, a new prediction sends nothing" "1" (ints (calls ()));
      fire "#l" "pointerover";
      wait 60 (fun () ->
          check "a hover fetches" "2|hover" (ints (calls ()) ^ "|" ^ prefetch_header 1);
          finish ()))

let trajectory_follows finish =
  toward {|<a id="o" href="/old" data-r="400,90,100,20">old</a>|};
  mouse 0. 400. 100. 400. 10;
  add_link {|<a id="l" href="/two" data-r="400,390,100,20">two</a>|};
  mouse 100. 400. 150. 400. 5;
  check "a new link waits for the next refresh" "0" (ints (calls ()));
  advance 301;
  mouse 150. 400. 250. 400. 10;
  check "after 300 ms a new link is a candidate" "http://localhost/two" (urls 0);
  toward {|<a id="l" href="/two" data-r="400,90,100,20">two</a>|};
  mouse 0. 400. 100. 400. 10;
  set_rect "#l" "400,390,100,20";
  fire_scroll ();
  mouse 100. 400. 200. 400. 10;
  check "after a scroll the rectangles are read again" "http://localhost/two" (urls 0);
  toward {|<a id="o" href="/old" data-r="400,90,100,20">old</a>|};
  mouse 0. 400. 100. 400. 10;
  set_body (page {|<a id="l" href="/two" data-r="400,390,100,20">two</a>|});
  mouse 100. 400. 200. 400. 10;
  check "after a page swap the new links are candidates" "http://localhost/two" (urls 0);
  finish ()

let trajectory_joined_refusal finish =
  toward target_link;
  mouse 0. 400. 300. 400. 30;
  check "a trajectory prefetch" "1|trajectory" (ints (calls ()) ^ "|" ^ prefetch_header 0);
  fire "#l" "pointerover";
  wait 60 (fun () ->
      check "a hover joins it" "1" (ints (calls ()));
      resolve_headers 0 "" 204 (refusal "hover");
      tick (fun () ->
          check "the 204 sends the hover prefetch" "2|hover" (ints (calls ()) ^ "|" ^ prefetch_header 1);
          tick (fun () ->
              check "once" "2" (ints (calls ()));
              finish ())))

let trajectory_ray finish =
  toward {|<a id="s" href="/side" data-r="160,450,20,20">s</a>|};
  mouse 0. 400. 300. 400. 30;
  check "a link outside the radius is not chosen" "0" (ints (calls ()));
  toward ({|<a id="a" href="/aside" data-r="150,430,100,20">a</a>|} ^ {|<a id="b" href="/ahead" data-r="300,390,100,20">b</a>|});
  mouse 0. 400. 100. 400. 10;
  check "the link nearer to the ray wins" "http://localhost/ahead" (urls 0);
  finish ()

let trajectory_time finish =
  toward target_link;
  glide_at 1 "mouse" 0. 400. 400. 400. 40;
  check "moves closer than 50 ms are not handled" "0" (ints (calls ()));
  let rate dt n =
    toward target_link;
    glide_at dt "mouse" 0. 400. 120. 400. n;
    urls 0
  in
  check "16 ms between events" "http://localhost/two" (rate 16 38);
  check "8 ms between events" "http://localhost/two" (rate 8 75);
  toward ({|<a id="r" href="/right" data-r="200,390,100,20">r</a>|} ^ {|<a id="u" href="/up" data-r="10,100,100,20">u</a>|});
  mouse 0. 400. 60. 400. 6;
  advance 300;
  mouse 60. 400. 60. 200. 20;
  check "after a pause and a turn the old direction is not used" "http://localhost/up" (urls 0);
  finish ()

let trajectory_dwell finish =
  toward target_link;
  mouse 0. 400. 80. 400. 8;
  check "best on one handled move: nothing" "0" (ints (calls ()));
  mouse 80. 400. 150. 400. 7;
  check "best on two in a row: one request" "1" (ints (calls ()));
  toward
    (String.concat ""
       (List.map
          (fun x -> {|<a id="m|} ^ ints x ^ {|" href="/m|} ^ ints x ^ {|" data-r="|} ^ ints (x - 40) ^ {|,390,80,20">m</a>|})
          [ 200; 300; 400; 500; 600 ]));
  mouse 100. 440. 800. 440. 18;
  check "a fast sweep across five links sends nothing" "0" (ints (calls ()));
  finish ()

let trajectory_visibility finish =
  setup (page {|<a id="l" href="/two" data-r="400,390,100,20" data-hidden>two</a>|});
  stub_rects ();
  stub_visibility ();
  plain_start ();
  mouse 0. 400. 300. 400. 30;
  check "an invisible link is not a candidate" "0" (ints (calls ()));
  toward {|<a id="l" href="/two" data-r="400,390,100,20" data-hidden>two</a>|};
  mouse 0. 400. 300. 400. 30;
  check "with no checkVisibility it is" "1" (ints (calls ()));
  finish ()

let trajectory_observer finish =
  setup (page target_link);
  stub_io "late";
  plain_start ();
  mouse 0. 400. 100. 400. 10;
  io_flush 0;
  check "no rectangles yet: nothing" "0" (ints (calls ()));
  io_flush 1;
  mouse 100. 400. 110. 400. 1;
  io_flush 1;
  mouse 110. 400. 200. 400. 9;
  check "rectangles in two late batches" "1" (ints (calls ()));
  setup (page target_link);
  stub_io "never";
  plain_start ();
  mouse 0. 400. 100. 400. 10;
  check "an observer that never answers: nothing" "0" (ints (calls ()));
  io_mode "sync";
  advance 1001;
  mouse 100. 400. 200. 400. 10;
  check "after 1 s a new refresh replaces it" "1" (ints (calls ()));
  setup (page target_link);
  stub_io "never";
  plain_start ();
  mouse 0. 400. 100. 400. 10;
  let gone = io_gone () in
  stop ();
  check "stop disconnects the observer in flight" (ints (gone + 1)) (ints (io_gone ()));
  finish ()

let move_loads_router finish =
  setup links;
  plain_start ();
  stop ();
  mouse 0. 0. 100. 0. 10;
  wait 30 (fun () ->
      check "after stop a movement loads nothing" "false" (bools (router_loaded ()));
      List.iter
        (fun l ->
          setup (level l ^ links);
          plain_start ();
          mouse 0. 0. 100. 0. 10)
        [ "off"; "hover" ];
      setup links;
      plain_start ();
      glide "pen" 0. 0. 100. 0. 10;
      glide "touch" 0. 0. 100. 0. 10;
      wait 30 (fun () ->
          check "levels off and hover, a pen or a touch load nothing" "false" (bools (router_loaded ()));
          setup links;
          stub_rects ();
          count_listeners ();
          plain_start ();
          mouse 0. 0. 100. 0. 10;
          until "the first mouse movement loads the navigation code" router_loaded
            (fun () ->
              check "the stub listener is removed once it fired; the router adds its own" "2,1" (move_listeners ());
              finish ())
            100))

let stub_idle : unit -> unit =
  [%mel.raw
    {|function () {
  const queue = globalThis.__idle = new Map();
  let id = 0;
  window.requestIdleCallback = function (cb) { queue.set(++id, cb); return id; };
  window.cancelIdleCallback = function (i) { queue.delete(i); };
  Object.defineProperty(document, "hidden", { value: false, configurable: true });
}|}]

let idle_pending : unit -> int = [%mel.raw "function () { return globalThis.__idle.size }"]

let run_idle : unit -> unit =
  [%mel.raw
    {|function () {
  const q = globalThis.__idle, cbs = Array.from(q.values());
  q.clear();
  cbs.forEach(function (cb) { cb({ didTimeout: false, timeRemaining: function () { return 50; } }); });
}|}]

let set_hidden : bool -> unit =
  [%mel.raw "function (h) { Object.defineProperty(document, 'hidden', { value: h, configurable: true }) }"]

let effective_type : string -> unit =
  [%mel.raw "function (t) { Object.defineProperty(window.navigator, 'connection', { value: { effectiveType: t }, configurable: true }) }"]

let anchors ids = String.concat "" (List.map (fun id -> {|<a id="|} ^ id ^ {|" href="/|} ^ id ^ {|">x</a>|}) ids)

let idle_page body =
  setup (level "idle" ^ page body);
  stub_observer ();
  stub_idle ();
  plain_start ()

let headers_from from = String.concat "," (List.init (calls () - from) (fun i -> prefetch_header (from + i)))

let rec settle_all from finish =
  let n = calls () in
  List.iter (fun i -> resolve_call i (doc "P" (page "")) "") (List.init (n - from) (fun i -> from + i));
  tick (fun () -> if calls () = n then finish () else settle_all n finish)

let idle_pass finish =
  idle_page (anchors (numbered 20));
  check "nothing before the browser is idle" "0|1" (ints (calls ()) ^ "|" ^ ints (idle_pending ()));
  run_idle ();
  check "4 requests open, in document order"
    "http://localhost/p0,http://localhost/p1,http://localhost/p2,http://localhost/p3" (urls 0);
  check "an idle prefetch names its trigger" "idle,idle,idle,idle" (headers_from 0);
  check "with low priority" "low" (call_priority 0);
  check "no link was in view" "" (unobserved ());
  settle_all 0 (fun () ->
      check "at most 15, in document order"
        (String.concat "," (List.map (fun id -> "http://localhost/" ^ id) (numbered 15)))
        (urls 0);
      finish ())

let idle_unique finish =
  idle_page {|<a id="a" href="/two">a</a><a id="b" href="/two">b</a><a id="c" href="/three" data-yuka-prefetch="off">c</a><a id="d" href="/two#x">d</a>|};
  run_idle ();
  check "one request for one URL; off links skipped" "http://localhost/two" (urls 0);
  finish ()

let idle_skips finish =
  idle_page {|<a id="l" href="/two">l</a><a id="m" href="/three">m</a><a id="c" href="/four">c</a><a id="f" href="/five">f</a>|};
  intersect "m";
  resolve_headers 0 "" 204 (refusal "trajectory");
  fire "#c" "pointerdown";
  let text, headers = cached (doc "Four" (page "")) 60 in
  resolve_headers 1 text 200 headers;
  tick (fun () ->
      fire "#l" "pointerdown";
      run_idle ();
      check "cached, in-flight and refused URLs are skipped" "http://localhost/five" (urls 3);
      check "one idle request" "4|idle" (ints (calls ()) ^ "|" ^ prefetch_header 3);
      finish ())

let idle_after_visible finish =
  idle_page (anchors (numbered 8));
  run_idle ();
  intersect "p7";
  check "a visible link waits while 4 are open" "4" (ints (calls ()));
  resolve_call 0 (doc "P0" (page "")) "";
  tick (fun () ->
      check "the waiting visible link starts before the idle ones" "http://localhost/p7|visible" (urls 4 ^ "|" ^ prefetch_header 4);
      resolve_call 1 (doc "P1" (page "")) "";
      tick (fun () ->
          check "then the idle ones in document order" "http://localhost/p4|idle" (urls 5 ^ "|" ^ prefetch_header 5);
          settle_all 2 (fun () ->
              check "the idle entry of the visible link is not sent again" "http://localhost/p5,http://localhost/p6" (urls 6);
              finish ())))

let idle_hover finish =
  idle_page (anchors (numbered 6));
  run_idle ();
  resolve_call 0 (assets [ preload "/a.js" ]) "";
  tick (fun () ->
      check "an idle answer warms nothing" "" (warmed ());
      fire "#p0" "pointerdown";
      check "a later intent on an idle answer warms at once" "modulepreload:http://localhost/a.js" (warmed ());
      check "with no new request" "5" (ints (calls ()));
      check "the next idle link started" "http://localhost/p4" (urls 4);
      fire "#p5" "pointerover";
      wait 60 (fun () ->
          check "a hover starts a waiting idle link at once" "http://localhost/p5|hover|undefined"
            (urls 5 ^ "|" ^ prefetch_header 5 ^ "|" ^ call_priority 5);
          resolve_call 5 (assets [ preload "/b.js" ]) "";
          tick (fun () ->
              check "and warms its answer" "modulepreload:http://localhost/a.js,modulepreload:http://localhost/b.js" (warmed ());
              settle_all 1 (fun () ->
                  check "it left the queue" "6" (ints (calls ()));
                  finish ()))))

let idle_click finish =
  idle_page (anchors (numbered 6));
  run_idle ();
  ignore (click "#p5" "");
  check "the click fetches" "http://localhost/p5|undefined" (urls 4 ^ "|" ^ prefetch_header 4);
  resolve_call 0 (doc "P0" (page "")) "";
  tick (fun () ->
      check "the clicked link left the queue" "http://localhost/p4" (urls 5);
      resolve_call 4 (doc "P5" (page "<p>five</p>")) "";
      tick (fun () ->
          check "shown" "/p5" (location_ ());
          check "one request for the click" "6" (ints (calls ()));
          finish ()))

let idle_action finish =
  idle_page (anchors (numbered 6));
  run_idle ();
  let _ = Action.call act "x" in
  resolve_with 4 {|{"ok":"y"}|} "" 200 "application/json";
  tick (fun () ->
      check "the idle queue is empty after an action" "5" (ints (calls ()));
      check "a new pass waits for idle" "1" (ints (idle_pending ()));
      run_idle ();
      check "the pass runs again" "http://localhost/p0,http://localhost/p1,http://localhost/p2,http://localhost/p3" (urls 5);
      finish ())

let idle_stop finish =
  idle_page (anchors (numbered 6));
  stop ();
  check "stop cancels a pass that waits for idle" "0" (ints (idle_pending ()));
  plain_start ();
  run_idle ();
  check "4 open" "4" (ints (calls ()));
  stop ();
  check "stop aborts them" "true" (bools (call_aborted 3));
  plain_start ();
  check "a new start sends nothing before idle" "4" (ints (calls ()));
  settle_all 0 (fun () ->
      check "and the waiting links of the old pass are gone" "4" (ints (calls ()));
      finish ())

let idle_off finish =
  List.iter
    (fun (name, set) ->
      idle_page (anchors (numbered 2));
      set ();
      run_idle ();
      check (name ^ ": no idle prefetch") "0" (ints (calls ())))
    [ ("saveData", save_data); ("2g", fun () -> effective_type "2g"); ("slow-2g", fun () -> effective_type "slow-2g");
      ("hidden", fun () -> set_hidden true) ];
  idle_page (anchors (numbered 2));
  effective_type "3g";
  run_idle ();
  check "3g: idle prefetch" "2" (ints (calls ()));
  List.iter
    (fun meta ->
      setup (meta ^ page (anchors (numbered 2)));
      stub_observer ();
      stub_idle ();
      plain_start ();
      run_idle ();
      check (meta ^ ": no pass") "0|0" (ints (idle_pending ()) ^ "|" ^ ints (calls ())))
    [ ""; level "visible"; level "hover"; level "off" ];
  finish ()

let idle_hidden_waits finish =
  idle_page (anchors (numbered 6));
  run_idle ();
  set_hidden true;
  resolve_call 0 (doc "P0" (page "")) "";
  tick (fun () ->
      check "a waiting idle link does not start while the document is hidden" "4" (ints (calls ()));
      set_hidden false;
      resolve_call 1 (doc "P1" (page "")) "";
      tick (fun () ->
          check "the waiting links start when the next prefetch settles" "http://localhost/p4,http://localhost/p5" (urls 4);
          finish ()))

let idle_after_navigation finish =
  idle_page {|<a id="l" href="/two">two</a>|};
  run_idle ();
  ignore (click "#l" "");
  resolve_call 0 (doc "Two" (page {|<a id="x" href="/x">x</a><a id="y" href="/y">y</a>|})) "";
  tick (fun () ->
      check "shown with the idle answer" "/two|1" (location_ () ^ "|" ^ ints (calls ()));
      check "a pass waits for idle" "1" (ints (idle_pending ()));
      run_idle ();
      check "the pass takes the links of the new content" "http://localhost/x,http://localhost/y" (urls 1);
      finish ())

let count_visibility : unit -> unit =
  [%mel.raw
    {|function () {
  const live = globalThis.__visibility = new Set(), d = document, add = d.addEventListener, remove = d.removeEventListener;
  d.addEventListener = function (name, f) { if (name === "visibilitychange") live.add(f); return add.apply(this, arguments); };
  d.removeEventListener = function (name, f) { if (name === "visibilitychange") live.delete(f); return remove.apply(this, arguments); };
}|}]

let visibility_listeners : unit -> int = [%mel.raw "function () { return globalThis.__visibility.size }"]

let fire_doc : string -> unit = [%mel.raw "function (name) { document.dispatchEvent(new window.Event(name)) }"]

let become_visible () =
  set_hidden false;
  fire_doc "visibilitychange"

let idle_visible_pumps finish =
  idle_page (anchors (numbered 6));
  run_idle ();
  set_hidden true;
  resolve_call 0 (doc "P0" (page "")) "";
  resolve_call 1 (doc "P1" (page "")) "";
  tick (fun () ->
      check "nothing starts while hidden" "4" (ints (calls ()));
      become_visible ();
      check "the waiting idle links start when the tab becomes visible" "http://localhost/p4,http://localhost/p5" (urls 4);
      finish ())

let idle_visible_pass finish =
  idle_page (anchors (numbered 2));
  set_hidden true;
  run_idle ();
  check "a pass that finds the tab hidden does nothing" "0" (ints (calls ()));
  become_visible ();
  check "it runs when the tab becomes visible" "http://localhost/p0,http://localhost/p1" (urls 0);
  reject_call 0;
  reject_call 1;
  tick (fun () ->
      become_visible ();
      check "a second visibilitychange runs no second pass" "2" (ints (calls ()));
      finish ())

let idle_visibility_listener finish =
  setup (level "idle" ^ page (anchors (numbered 2)));
  stub_observer ();
  stub_idle ();
  count_visibility ();
  plain_start ();
  check "one listener at the level idle" "1" (ints (visibility_listeners ()));
  stop ();
  check "stop removes it" "0" (ints (visibility_listeners ()));
  List.iter
    (fun meta ->
      setup (meta ^ page (anchors (numbered 2)));
      stub_observer ();
      stub_idle ();
      count_visibility ();
      plain_start ();
      check (meta ^ ": no listener") "0" (ints (visibility_listeners ())))
    [ ""; level "visible"; level "hover"; level "off" ];
  finish ()

let idle_current finish =
  idle_page {|<a id="s" href="/start?x=1">here</a><a id="l" href="/two">two</a>|};
  run_idle ();
  check "a link to the current URL is skipped" "http://localhost/two" (urls 0);
  finish ()

let idle_filters finish =
  idle_page ({|<a id="r" href="/r">r</a><a id="d" href="/p1">d</a>|} ^ anchors (List.init 15 (fun i -> "p" ^ ints (i + 1))));
  intersect "r";
  resolve_headers 0 "" 204 (refusal "trajectory");
  tick (fun () ->
      run_idle ();
      settle_all 1 (fun () ->
          check "a refused URL and a duplicate take no place: 15 URLs are queued"
            (String.concat "," (List.init 15 (fun i -> "http://localhost/p" ^ ints (i + 1))))
            (urls 1);
          finish ()))

let idle_loads_router finish =
  setup (level "idle" ^ page {|<a id="l" href="/two">x</a>|});
  plain_start ();
  until "the page level idle loads the navigation code at start" router_loaded finish 100

let apps_pending = {|<script type="application/json" data-yuka-answer="r:apps &quot;x&quot;" data-pending></script>|}

let apps_island id shown =
  {|<yuka-island data-name="Apps" data-id="|} ^ id ^ {|" style="display:contents"><b id="apps">|} ^ shown ^ {|</b></yuka-island>|}

let apps_props id = {|<script type="application/json" data-yuka-props="|} ^ id ^ {|">null</script>|}
let old_layout = apps_island "i1" "ready OLD" ^ apps_answer {|{"ok":"OLD"}|} ^ apps_props "i1"
let new_pending_island = apps_island "L0-i1" "loading" ^ apps_pending ^ apps_props "L0-i1"

let layout_page layout =
  Yuka.stop ();
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  let outlet = {|<yuka-outlet data-k="L0" style="display:contents"><p>one</p></yuka-outlet>|} in
  set_body
    ({|<a id="two" href="/two">two</a><a id="three" href="/three">three</a>|}
    ^ match layout with `Before -> old_layout ^ outlet | `After -> outlet ^ old_layout);
  render ~islands:(runtime_registry [ apps_entry ]) ()

let shown () = text_of "body > yuka-island #apps" ^ ", " ^ text_of "yuka-outlet #apps" ^ ", " ^ ints (calls ())

let pending_answer_old_layout layout streamed expected finish =
  layout_page layout;
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0 (json_line new_pending_island);
  tick (fun () ->
      let before = text_of "yuka-outlet #apps" and fetches = calls () in
      push_text 0 (part_line "" (apps_answer streamed));
      push_end 0;
      tick (fun () ->
          check "before, fetches | after, fetches" ("loading, 1 | " ^ expected ^ ", 1")
            (before ^ ", " ^ ints fetches ^ " | " ^ text_of "yuka-outlet #apps" ^ ", " ^ ints (calls ()));
          finish ()))

let pending_answer_never_comes layout close finish =
  layout_page layout;
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0 (json_line new_pending_island);
  tick (fun () ->
      check "waits while the stream is open" "ready OLD, loading, 1" (shown ());
      close ();
      tick (fun () ->
          check "sends its own request at the end of the stream" "ready OLD, loading, 2" (shown ());
          resolve_with 1 {|{"ok":"OWN"}|} "" 200 "application/json";
          tick (fun () ->
              check "shows its answer" "ready OLD, ready OWN, 2" (shown ());
              finish ())))

let pending_answer_broken_before_swap finish =
  layout_page `After;
  stop ();
  deferred_transitions ();
  render ~islands:(runtime_registry [ apps_entry ]) ~transitions:true ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0 (json_line new_pending_island);
  tick (fun () ->
      push_error 0;
      tick (fun () ->
          run_transition 0;
          tick (fun () ->
              check "own request, not the old answer" "ready OLD, loading, 2" (shown ());
              finish ())))

let pending_answer_fill_before_marker finish =
  layout_page `Before;
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0 (json_line ({|<!--[L0-s1--><i>wait</i><!--]-->|} ^ {|<div id="second">|} ^ new_pending_island ^ "</div>"));
  tick (fun () ->
      push_text 0 (part_line "L0-s1" ({|<div id="first">|} ^ apps_island "L0-i2" "loading" ^ apps_props "L0-i2" ^ "</div>"));
      tick (fun () ->
          let both () = text_of "#first #apps" ^ ", " ^ text_of "#second #apps" ^ ", " ^ ints (calls ()) in
          check "both wait for the answer they share" "loading, loading, 1" (both ());
          push_text 0 (part_line "" (apps_answer {|{"ok":"NEW"}|}));
          tick (fun () ->
              check "both read it" "ready NEW, ready NEW, 1" (both ());
              push_text 0 "[]\n";
              push_end 0;
              tick finish)))

let pending_answer_other_stream finish =
  Yuka.stop ();
  setup "";
  nested_outlets ();
  render ~islands:(runtime_registry [ apps_entry ]) ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0
    (json_line
       (apps_island "L0-i1" "loading" ^ apps_pending ^ apps_props "L0-i1"
       ^ {|<yuka-outlet data-k="L1" style="display:contents"><p>inner</p></yuka-outlet>|}));
  tick (fun () ->
      ignore (click "#three" "");
      resolve_stream 1 [| ("yuka-outlet", "L1") |];
      push_text 1 (json_line (apps_island "L1-i1" "loading" ^ apps_pending ^ apps_props "L1-i1"));
      let both () =
        text_of {|yuka-island[data-id="L0-i1"] #apps|} ^ ", " ^ text_of {|yuka-island[data-id="L1-i1"] #apps|} ^ ", " ^ ints (calls ())
      in
      tick (fun () ->
          check "both wait" "loading, loading, 2" (both ());
          push_text 0 (part_line "" (apps_answer {|{"ok":"OUTER"}|}));
          push_text 0 "[]\n";
          push_end 0;
          tick (fun () ->
              check "the answer of the kept layout is not the answer of the new island" "ready OUTER, loading, 2" (both ());
              push_text 1 (part_line "" (apps_answer {|{"ok":"INNER"}|}));
              push_text 1 "[]\n";
              push_end 1;
              tick (fun () ->
                  check "the newer answer reaches both" "ready INNER, ready INNER, 2" (both ());
                  finish ()))))

let navigation_replaces_invalidate finish =
  layout_page `Before;
  ignore (click "#two" "");
  let _ = Action.call act "x" in
  resolve_with 1 {|{"ok":"y"}|} "" 200 "application/json";
  tick (fun () ->
      Remote.invalidate apps;
      resolve_headers 0 ({|<p>two</p>|} ^ apps_answer {|{"ok":"OLD"}|}) 200
        [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
      tick (fun () ->
          let aborted = call_aborted 2 in
          resolve_with 2 {|{"ok":"CHANGED"}|} "" 200 "application/json";
          tick (fun () ->
              check "final, refetch aborted" "ready CHANGED, false" (text_of "#apps" ^ ", " ^ bools aborted);
              finish ())))

let refetch_apps () = Option.iter Remote.refetch !last_apps

let older_navigation again streamed finish =
  layout_page `Before;
  ignore (click "#two" "");
  let answer = apps_answer {|{"ok":"OLDER"}|} in
  let late =
    if streamed then begin
      resolve_stream 0 [| ("yuka-outlet", "L0") |];
      push_text 0 (json_line ({|<p>two</p>|} ^ apps_pending));
      fun () -> push_text 0 (part_line "" answer)
    end
    else fun () -> resolve_headers 0 ({|<p>two</p>|} ^ answer) 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |]
  in
  tick (fun () ->
      again ();
      check "the request" "2" (ints (calls ()));
      late ();
      tick (fun () ->
          check "not written, not aborted" "loading, false" (text_of "#apps" ^ ", " ^ bools (call_aborted 1));
          resolve_with 1 {|{"ok":"CHANGED"}|} "" 200 "application/json";
          tick (fun () ->
              check "the answer of the request" "ready CHANGED" (text_of "#apps");
              ignore (click "#three" "");
              resolve_headers 2 ({|<p>three</p>|} ^ apps_answer {|{"ok":"NEWER"}|}) 200
                [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
              tick (fun () ->
                  check "a navigation requested later is read" "ready NEWER" (text_of "#apps");
                  finish ()))))

let newer_navigation again streamed finish =
  layout_page `Before;
  again ();
  ignore (click "#two" "");
  let answer = apps_answer {|{"ok":"NEWER"}|} in
  if streamed then begin
    resolve_stream 1 [| ("yuka-outlet", "L0") |];
    push_text 1 (json_line ({|<p>two</p>|} ^ apps_pending));
    push_text 1 (part_line "" answer)
  end
  else resolve_headers 1 ({|<p>two</p>|} ^ answer) 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "read, and the older request is aborted" "ready NEWER, true" (text_of "#apps" ^ ", " ^ bools (call_aborted 0));
      finish ())

let prefetched_before_invalidate finish =
  layout_page `Before;
  Browser.prefetch "/two";
  Remote.invalidate apps;
  resolve_headers 0 ({|<p id="new">two</p>|} ^ apps_answer {|{"ok":"OLDER"}|}) 200
    [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  resolve_with 1 {|{"ok":"CHANGED"}|} "" 200 "application/json";
  tick (fun () ->
      ignore (click "#two" "");
      tick (fun () ->
          check "the prefetched page is shown, its older answer is not" "two, ready CHANGED, 2"
            (text_of "#new" ^ ", " ^ text_of "#apps" ^ ", " ^ ints (calls ()));
          finish ()))

let prefetched_after_invalidate finish =
  layout_page `Before;
  Remote.invalidate apps;
  Browser.prefetch "/two";
  resolve_with 0 {|{"ok":"CHANGED"}|} "" 200 "application/json";
  resolve_headers 1 ({|<p>two</p>|} ^ apps_answer {|{"ok":"NEWER"}|}) 200
    [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      ignore (click "#two" "");
      tick (fun () ->
          check "the answer of the prefetched page is read" "ready NEWER, 2" (text_of "#apps" ^ ", " ^ ints (calls ()));
          finish ()))

let invalidate_while_answer_streams finish =
  layout_page `After;
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0 (json_line new_pending_island);
  tick (fun () ->
      Remote.invalidate apps;
      push_text 0 (part_line "" (apps_answer {|{"ok":"OLDER"}|}));
      push_text 0 "[]\n";
      push_end 0;
      tick (fun () ->
          check "one request, not aborted" "loading, loading, 2, false" (shown () ^ ", " ^ bools (call_aborted 1));
          resolve_with 1 {|{"ok":"CHANGED"}|} "" 200 "application/json";
          tick (fun () ->
              check "both show its answer" "ready CHANGED, ready CHANGED, 2" (shown ());
              finish ())))

let whole i body = resolve_headers i body 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |]
let answer_json i s = resolve_with i s "" 200 "application/json"

let status_text r =
  match State.peek (Remote.state r) with
  | Status.Ready { data; _ } -> "ready " ^ data
  | Status.Loading _ -> "loading"
  | Status.Failed _ -> "failed"
  | Status.Idle -> "idle"

let new_old_island = apps_island "L0-i1" "ready OLD" ^ apps_answer {|{"ok":"OLD"}|} ^ apps_props "L0-i1"

let older_page_new_island finish =
  layout_page `Before;
  ignore (click "#two" "");
  let _ = Action.call act "x" in
  answer_json 1 {|{"ok":"y"}|};
  tick (fun () ->
      Remote.invalidate apps;
      whole 0 new_old_island;
      tick (fun () ->
          check "the new island joins the request" "loading, loading, 3" (shown ());
          answer_json 2 {|{"ok":"CHANGED"}|};
          tick (fun () ->
              check "both show its answer" "ready CHANGED, ready CHANGED, 3" (shown ());
              finish ())))

let older_page_after_request finish =
  layout_page `Before;
  ignore (click "#two" "");
  refetch_apps ();
  answer_json 1 {|{"ok":"CHANGED"}|};
  tick (fun () ->
      whole 0 new_old_island;
      tick (fun () ->
          check "the new island sends a request" "ready CHANGED, loading, 3" (shown ());
          answer_json 2 {|{"ok":"AGAIN"}|};
          tick (fun () ->
              check "and shows its answer" "ready CHANGED, ready AGAIN, 3" (shown ());
              finish ())))

let older_page_no_mounted_use finish =
  Yuka.stop ();
  setup "";
  outlet_page ();
  render ~islands:(runtime_registry [ apps_entry; probe_entry ]) ();
  ignore (click "#two" "");
  Remote.invalidate apps;
  check "nothing to send again" "1" (ints (calls ()));
  whole 0 new_old_island;
  tick (fun () ->
      check "the new island sends a request" "loading, 2" (text_of "yuka-outlet #apps" ^ ", " ^ ints (calls ()));
      answer_json 1 {|{"ok":"CHANGED"}|};
      tick (fun () ->
          check "and shows its answer" "ready CHANGED" (text_of "yuka-outlet #apps");
          finish ()))

let older_page_joined_use finish =
  layout_page `Before;
  let k = State.make "z" in
  let b, dispose = with_owner (fun () -> Remote.make apps (fun () -> State.get k)) in
  answer_json 0 {|{"ok":"Z"}|};
  tick (fun () ->
      ignore (click "#two" "");
      Option.iter Remote.refetch !last_apps;
      State.set k "x";
      check "the use joins the refetch" "loading, 3" (status_text b ^ ", " ^ ints (calls ()));
      whole 1 ({|<p>two</p>|} ^ apps_answer {|{"ok":"OLD"}|});
      tick (fun () ->
          check "the older answer is not read" "loading, loading" (text_of "#apps" ^ ", " ^ status_text b);
          answer_json 2 {|{"ok":"CHANGED"}|};
          tick (fun () ->
              check "both show the refetch" "ready CHANGED, ready CHANGED" (text_of "#apps" ^ ", " ^ status_text b);
              dispose ();
              finish ())))

let older_page_many_keys finish =
  layout_page `Before;
  ignore (click "#two" "");
  refetch_apps ();
  answer_json 1 {|{"ok":"CHANGED"}|};
  tick (fun () ->
      let (), dispose =
        with_owner (fun () ->
            for i = 1 to 450 do
              Remote.refetch (Remote.make apps (fun () -> "k" ^ ints i))
            done)
      in
      dispose ();
      whole 0 ({|<p>two</p>|} ^ apps_answer {|{"ok":"OLD"}|});
      tick (fun () ->
          check "the older answer is not read after many refetches of other keys" "ready CHANGED" (text_of "#apps");
          finish ()))

let older_page_optimistic finish =
  layout_page `Before;
  ignore (click "#two" "");
  Option.iter
    (fun r -> ignore (Remote.optimistic r ~change:(fun d -> d ^ "+change") (fun () -> Action.call act "x")))
    !last_apps;
  answer_json 1 {|{"ok":"y"}|};
  tick (fun () ->
      check "committed" "ready OLD+change" (text_of "#apps");
      whole 0 ({|<p>two</p>|} ^ apps_answer {|{"ok":"OLD"}|});
      tick (fun () ->
          check "an older navigation keeps the commit" "ready OLD+change" (text_of "#apps");
          ignore (click "#three" "");
          whole 2 ({|<p>three</p>|} ^ apps_answer {|{"ok":"NEWER"}|});
          tick (fun () ->
              check "a newer one is read" "ready NEWER" (text_of "#apps");
              finish ())))

let cached_back_adopts finish =
  layout_page `Before;
  let page v = {|<p>p</p>|} ^ apps_answer ({|{"ok":"|} ^ v ^ {|"}|}) in
  let h = [| ("yuka-outlet", "L0"); ("yuka-build", "b1"); ("cache-control", "max-age=60") |] in
  ignore (click "#two" "");
  resolve_headers 0 (page "ONE") 200 h;
  tick (fun () ->
      ignore (click "#three" "");
      resolve_headers 1 (page "TWO") 200 h;
      tick (fun () ->
          check "the second page" "ready TWO" (text_of "#apps");
          back (fun () ->
              tick (fun () ->
                  check "the cached page gives its answer" "ready ONE, 2" (text_of "#apps" ^ ", " ^ ints (calls ()));
                  finish ()))))

let no_answer_in_navigation layout finish =
  layout_page layout;
  ignore (click "#two" "");
  whole 0 (apps_island "L0-i1" "loading" ^ apps_props "L0-i1");
  tick (fun () ->
      check "one request, no old answer" "ready OLD, loading, 2" (shown ());
      answer_json 1 {|{"ok":"OWN"}|};
      tick (fun () ->
          check "its answer" "ready OLD, ready OWN, 2" (shown ());
          finish ()))

let outer_waits_through how close expected finish =
  Yuka.stop ();
  setup "";
  nested_outlets ();
  render ~islands:(runtime_registry [ apps_entry ]) ();
  ignore (click "#two" "");
  resolve_stream 0 [| ("yuka-outlet", "L0") |];
  push_text 0
    (json_line (new_pending_island ^ {|<yuka-outlet data-k="L1" style="display:contents"><p>inner</p></yuka-outlet>|}));
  let outer () = text_of {|yuka-island[data-id="L0-i1"] #apps|} in
  tick (fun () ->
      ignore (click "#three" "");
      (match how with
      | `Inner -> resolve_headers 1 {|<p id="in">in</p>|} 200 [| ("yuka-outlet", "L1"); ("yuka-build", "b1") |]
      | `Overlay -> overlay_answer 1 {|<p id="in">in</p>|}
      | `Failed -> reject_call 1);
      tick (fun () ->
          check "the newer navigation" (match how with `Failed -> "none" | _ -> "in") (text_of "#in");
          check "the outer island waits, its stream is open" "loading, 2, false"
            (outer () ^ ", " ^ ints (calls ()) ^ ", " ^ bools (call_aborted 0));
          close ();
          tick (fun () ->
              check "the end of its stream" expected (outer () ^ ", " ^ ints (calls ()));
              finish ())))

let head_tags : unit -> string =
  [%mel.raw
    {|function () { return Array.from(document.head.querySelectorAll("meta[name=description],meta[name=other]"), function (m) { return m.getAttribute("name") + "=" + m.getAttribute("content") + (m.hasAttribute("data-yuka-head") ? "*" : ""); }).join(" ") }|}]

let add_head : string -> unit = [%mel.raw "function (h) { document.head.insertAdjacentHTML('beforeend', h) }"]

let head_tags_replaced finish =
  setup (page {|<a id="l" href="/one">one</a>|});
  add_head {|<meta name="description" content="old" data-yuka-head><meta name="other" content="kept">|};
  plain_start ();
  ignore (click "#l" "");
  resolve_call 0
    {|<!doctype html><html><head><title>One</title><meta name="other" content="not copied"><meta name="description" content="one" data-yuka-head></head><body><main>one</main></body></html>|}
    "";
  tick (fun () ->
      check "document: owned tags replaced, others kept" "other=kept description=one*" (head_tags ());
      setup "";
      outlet_page ();
      add_head {|<meta name="description" content="old" data-yuka-head><meta name="other" content="kept">|};
      render ~islands:(runtime_registry [ probe_entry ]) ();
      ignore (click "#two" "");
      resolve_headers 0
        {|<template data-yuka-head><meta name="description" content="two" data-yuka-head></template><p id="new">new</p>|}
        200
        [| ("yuka-outlet", "L0"); ("yuka-title", "Two"); ("yuka-build", "b1") |];
      tick (fun () ->
          check "outlet: owned tags replaced, others kept" "other=kept description=two*" (head_tags ());
          check "outlet: template removed" "0" (ints (count_selector "template"));
          check "outlet: content" "new" (attr_text "#new");
          ignore (click "#home" "");
          resolve_headers 1 "<p>home</p>" 200 [| ("yuka-outlet", "L0"); ("yuka-title", "Home"); ("yuka-build", "b1") |];
          tick (fun () ->
              check "outlet without a template: owned tags removed" "other=kept" (head_tags ());
              finish ())))

let title_count = State.make 0

let titled_entry =
  runtime_entry ~name:"Titled" (fun json ->
      Result.map
        (fun name () ->
          Browser.title (fun () -> name ^ " " ^ ints (State.get title_count));
          element "span" [] [ text "t" ])
        (Codec.decode Codec.string json))

let titled id name =
  {|<yuka-island data-name="Titled" data-id="|} ^ id
  ^ {|" style="display:contents"><span>t</span></yuka-island><script type="application/json" data-yuka-props="|}
  ^ id ^ {|">"|} ^ name ^ {|"</script>|}

let title_page island_outside island_inside =
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<nav><a id="two" href="/two">two</a><a id="three" href="/three">three</a></nav>|} ^ island_outside
   ^ {|<yuka-outlet data-k="L0" style="display:contents"><p id="old">old</p>|} ^ island_inside ^ "</yuka-outlet>")

let island_title finish =
  Yuka.stop ();
  State.set title_count 0;
  setup "";
  title_page "" (titled "i1" "inner");
  render ~islands:(runtime_registry [ titled_entry ]) ();
  check "outlet island: sets the title at start" "inner 0" (title ());
  State.set title_count 1;
  check "outlet island: a State change sets the title" "inner 1" (title ());
  ignore (click "#two" "");
  resolve_headers 0 "<p>two</p>" 200 [| ("yuka-outlet", "L0"); ("yuka-title", "Two"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "outlet island: the navigation sets the title of the new page" "Two" (title ());
      State.set title_count 2;
      check "outlet island: a disposed island does not set the title" "Two" (title ());
      Yuka.stop ();
      State.set title_count 0;
      setup "";
      title_page (titled "i1" "layout") "";
      render ~islands:(runtime_registry [ titled_entry ]) ();
      check "layout island: sets the title at start" "layout 0" (title ());
      ignore (click "#two" "");
      resolve_headers 0 "<p>two</p>" 200 [| ("yuka-outlet", "L0"); ("yuka-title", "Two"); ("yuka-build", "b1") |];
      tick (fun () ->
          check "layout island: the navigation sets the title of the new page" "Two" (title ());
          State.set title_count 1;
          check "layout island: the next State change sets the title again" "layout 1" (title ());
          ignore (click "#three" "");
          resolve_headers 1 "<p>three</p>" 200 [| ("yuka-outlet", "L0"); ("yuka-title", "Three"); ("yuka-build", "b1") |];
          tick (fun () ->
              check "layout island: the next navigation sets the title again" "Three" (title ());
              finish ())))

let layout_title_under_overlay finish =
  Yuka.stop ();
  State.set title_count 0;
  setup "";
  title_page (titled "i1" "layout") "";
  render ~islands:(runtime_registry [ titled_entry ]) ();
  ignore (click "#two" "");
  overlay_answer 0 {|<p id="over">over</p>|};
  tick (fun () ->
      check "the overlay sets its title" "Two" (title ());
      back (fun () ->
          check "Back gives the title of the background" "layout 0" (title ());
          ignore (click "#two" "");
          overlay_answer 1 {|<p id="over">over</p>|};
          tick (fun () ->
              State.set title_count 1;
              check "a layout island sets the title under an overlay" "layout 1" (title ());
              back (fun () ->
                  check "Back keeps the newer title of the layout" "layout 1" (title ());
                  finish ()))))

let holder_entry = runtime_entry ~name:"Holder" (fun _ -> Ok (fun () -> element "section" [] [ runtime_slot None ]))

let s_holder ?(key = "h") kids =
  runtime_island ~persist:key ~name:"Holder" ~props:`Null (fun () -> element "section" [] [ runtime_slot (Some (fragment kids)) ])

let s_keeper ?(key = "k") n =
  runtime_island ~persist:key ~name:"Keeper" ~props:(`Assoc [ ("n", `Int n) ]) (fun () ->
      element "button" [ Yuka.attr "id" "k" ] [ text ("0/" ^ ints n) ])

let s_probe n = runtime_island ~name:"Probe" ~props:(`Int n) (fun () -> element "span" [] [ text "p" ])

let printed nodes =
  Private.print (Private.session ~streaming:false ~islands_only:true) (fun () -> Private.node (fragment nodes))

let nested_page nodes =
  setup "";
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body ({|<a id="two" href="/two">two</a>|} ^ printed nodes);
  render ~islands:(runtime_registry [ keeper_entry "Keeper"; holder_entry; probe_entry ]) ()

let nested_swap nodes = resolve_call (calls () - 1) (doc "Two" (printed nodes)) ""

let persist_route_context finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="two" href="/two">two</a><yuka-island data-name="Rt" data-id="i1" data-persist="r" style="display:contents"><b>start 1</b></yuka-island>|}
    ^ props "i1");
  render ~islands:(runtime_registry [ runtime_entry ~name:"Rt" (fun _ -> Ok rt_view) ]) ();
  hold_node "b";
  ignore (click "#two" "");
  resolve_call 0
    (doc "Two"
       ({|<p id="two-page">two</p><yuka-island data-name="Rt" data-id="i1" data-persist="r" style="display:contents"><b>two</b></yuka-island>|}
       ^ props "i1"))
    "";
  tick (fun () ->
      check "the island is kept" "true|two-page" (bools (same_node "b") ^ "|" ^ attr "#two-page" "id");
      check "a kept island reads the route of the new page" "two" (attr_text "b");
      finish ())

let capture_logs : unit -> unit =
  [%mel.raw
    "function () { const l = globalThis.__logs = []; globalThis.__logs0 = [console.warn, console.error]; console.warn = console.error = function (m) { l.push(String(m)) } }"]

(* The warnings and errors since [restart]. *)
let logs : unit -> string =
  [%mel.raw "function () { console.warn = globalThis.__logs0[0]; console.error = globalThis.__logs0[1]; return globalThis.__logs.join('|') }"]

(* The id is also a text, which hydration compares. *)
let uid_view () =
  with_unique_id (fun id -> element "label" [ Yuka.attr "for" id ] [ text id; element "input" [ Yuka.attr "id" id ] [] ])

let uid_entries = [ runtime_entry ~name:"Uid" (fun _ -> Ok uid_view) ]
let uid_html nodes = Private.print (Private.session ~streaming:false ~islands_only:true) (fun () -> Private.node (fragment nodes))
let s_uid ?persist () = runtime_island ?persist ~name:"Uid" ~props:`Null uid_view

let ids_of : unit -> string =
  [%mel.raw "function () { return Array.from(document.querySelectorAll('yuka-island label'), function (l) { return l.getAttribute('for') + '=' + l.querySelector('input').id }).join(' ') }"]

let unique : string -> bool = [%mel.raw "function (ids) { const l = ids.split(' '); return new Set(l).size === l.length }"]

let persist_unique_ids finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body ({|<a id="two" href="/two">two</a>|} ^ uid_html [ s_uid ~persist:"my key" () ]);
  render ~islands:(runtime_registry uid_entries) ();
  hold_node "input";
  ignore (click "#two" "");
  resolve_call 0 (doc "Two" (uid_html [ s_uid (); s_uid ~persist:"my key" () ])) "";
  tick (fun () ->
      let ids = ids_of () in
      check "the island is kept" "true" (bools (same_node "yuka-island[data-persist] input"));
      check "the kept island and the new one have different element ids" "true" (bools (unique ids) ^ (if unique ids then "" else " " ^ ids));
      Yuka.stop ();
      capture_logs ();
      render ~islands:(runtime_registry uid_entries) ();
      check "after Yuka.stop and a new start, the ids are the same, with no mismatch" (ids ^ "|") (ids_of () ^ "|" ^ logs ());
      finish ())

let persist_child_ids_unique finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body ({|<a id="two" href="/two">two</a>|} ^ uid_html [ s_holder [ s_uid (); s_uid () ] ]);
  render ~islands:(runtime_registry (holder_entry :: uid_entries)) ();
  hold_node "section input";
  ignore (click "#two" "");
  resolve_call 0 (doc "Two" (uid_html [ s_uid (); s_uid (); s_uid (); s_holder [ s_uid (); s_uid () ] ])) "";
  tick (fun () ->
      let ids = ids_of () in
      check "the islands in the holder are kept" "true" (bools (same_node "section input"));
      check "the islands in the kept holder and the new islands have different element ids" "true"
        (bools (unique ids) ^ (if unique ids then "" else " " ^ ids));
      Yuka.stop ();
      capture_logs ();
      render ~islands:(runtime_registry (holder_entry :: uid_entries)) ();
      check "after Yuka.stop and a new start, the ids are the same, with no mismatch" (ids ^ "|") (ids_of () ^ "|" ^ logs ());
      finish ())

let input_ids : unit -> string = [%mel.raw "function () { return Array.from(document.querySelectorAll('input'), function (i) { return i.id }).join(' ') }"]
let plain_holder kids = runtime_island ~name:"Holder" ~props:`Null (fun () -> element "section" [] [ runtime_slot (Some (fragment kids)) ])

let persist_slot_ids_unique finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body ({|<a id="two" href="/two">two</a>|} ^ uid_html [ s_holder [ uid_view (); plain_holder [ uid_view () ] ] ]);
  render ~islands:(runtime_registry (holder_entry :: uid_entries)) ();
  hold_node "section input";
  ignore (click "#two" "");
  resolve_call 0 (doc "Two" (uid_html [ uid_view (); uid_view (); s_holder [ uid_view (); plain_holder [ uid_view () ] ] ])) "";
  tick (fun () ->
      let ids = input_ids () in
      check "the holder is kept" "true" (bools (same_node "section input"));
      check "the server content in a kept island and the new page have different element ids" "true"
        (bools (unique ids) ^ (if unique ids then "" else " " ^ ids));
      finish ())

let persist_streamed_keep finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body ({|<a id="two" href="/two">two</a>|} ^ uid_html [ s_holder [ s_uid (); s_uid () ] ]);
  render ~islands:(runtime_registry (holder_entry :: uid_entries)) ();
  hold_node "section input";
  ignore (click "#two" "");
  let async, resolve, _ = Async.make () in
  let session = Private.session ~streaming:true ~islands_only:true in
  let wait = Await.make ~async ~loading:(text "wait") ~children:(fun () -> s_uid ()) () in
  let shell = Private.print session (fun () -> Private.node (fragment [ s_uid (); s_holder [ s_uid (); wait; s_uid () ] ])) in
  let pending = Private.take_pending session in
  resolve ();
  capture_logs ();
  resolve_stream 0 [||];
  push_text 0 (json_line (doc "Two" shell));
  tick (fun () ->
      check "the holder is kept with its islands" "true|filling" (bools (same_node "section input") ^ "|" ^ stream_state ());
      List.iter (function Private.Pending_await { id; fill; _ } -> push_text 0 (part_line id (fill ())) | _ -> ()) pending;
      push_text 0 "[]\n";
      push_end 0;
      tick (fun () ->
          let ids = ids_of () in
          check "the part for its place is dropped, the stream ends, nothing is logged" "true|2|done|true|"
            (bools (same_node "section input") ^ "|" ^ ints (count_selector "section input") ^ "|" ^ stream_state () ^ "|"
           ^ bools (unique ids) ^ "|" ^ logs ());
          Yuka.stop ();
          capture_logs ();
          render ~islands:(runtime_registry (holder_entry :: uid_entries)) ();
          check "after Yuka.stop and a new start, the ids are the same, with no mismatch" (ids ^ "|") (ids_of () ^ "|" ^ logs ());
          finish ()))

(* Yuka.stop, then a new start of the islands of the page as it is. *)
let restart entries =
  Yuka.stop ();
  capture_logs ();
  render ~islands:(runtime_registry entries) ()

let th_view () =
  let st = Context.get theme_ctx in
  element "b" [] [ hole (fun () -> text (match st with Some s -> State.get s | None -> "none")) ]

let th_island ?(persist = true) ?(key = "th") id ctx value =
  {|<yuka-island data-name="Th" data-id="|} ^ id ^ {|"|} ^ (if persist then {| data-persist="|} ^ key ^ {|"|} else "")
  ^ {| data-ctx="t=|} ^ ctx ^ {|" style="display:contents"><b>|} ^ value ^ {|</b></yuka-island>|}

let persist_outlet_context finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="two" href="/two">two</a><yuka-outlet data-k="L0" style="display:contents">|} ^ th_island "i1" "c1" "dark"
    ^ context_script "c1" {|"dark"|} ^ props "i1" ^ "</yuka-outlet>");
  render ~islands:(runtime_registry [ runtime_entry ~name:"Th" (fun _ -> Ok th_view) ]) ();
  hold_node "b";
  ignore (click "#two" "");
  resolve_headers 0
    (th_island "L0-i1" "L0-c1" "light" ^ context_script "L0-c1" {|"light"|} ^ props "L0-i1"
    ^ th_island ~persist:false "L0-i2" "c1" "blue" ^ context_script "c1" {|"blue"|} ^ props "L0-i2")
    200
    [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "the island is kept" "true" (bools (same_node "yuka-island[data-persist] b"));
      check "it reads the context of the new page, which has another id there" "light"
        (attr_text "yuka-island[data-persist] b");
      check "a new island whose context had the old id reads its own" "blue"
        (attr_text "yuka-island:not([data-persist]) b");
      check "the kept island keeps its id of the context" "t=c1" (attr "yuka-island[data-persist]" "data-ctx");
      check "one script per id: the kept island's, the other one under a new id, the new page's" "1 1 1"
        (String.concat " "
           [ ints (count_selector {|script[data-yuka-context="c1"]|});
             ints (count_selector {|script[data-yuka-context^="~"]|});
             ints (count_selector {|script[data-yuka-context="L0-c1"]|}) ]);
      restart [ runtime_entry ~name:"Th" (fun _ -> Ok th_view) ];
      check "after Yuka.stop and a new start, the islands read the same values, with no mismatch" "light|blue|"
        (attr_text "yuka-island[data-persist] b" ^ "|" ^ attr_text "yuka-island:not([data-persist]) b" ^ "|" ^ logs ());
      finish ())

let persist_moved_context finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="two" href="/two">two</a><a id="three" href="/three">three</a><yuka-outlet data-k="L0" style="display:contents"><div>|}
    ^ th_island "i1" "c1" "dark" ^ context_script "c1" {|"dark"|} ^ props "i1" ^ "</div></yuka-outlet>");
  render ~islands:(runtime_registry [ runtime_entry ~name:"Th" (fun _ -> Ok th_view) ]) ();
  hold_node "b";
  let answer value = "<section>" ^ th_island "L0-i1" "L0-c1" value ^ context_script "L0-c1" ({|"|} ^ value ^ {|"|}) ^ props "L0-i1" ^ "</section>" in
  ignore (click "#two" "");
  resolve_headers 0 (answer "light") 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "the island moved into the other path, and reads the new value" "true|1|light"
        (bools (same_node "b") ^ "|" ^ ints (count_selector "section yuka-island") ^ "|" ^ attr_text "b");
      check "it keeps its id of the context" "t=c1" (attr "yuka-island" "data-ctx");
      ignore (click "#three" "");
      resolve_headers 1 (answer "red") 200 [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
      tick (fun () ->
          check "the next navigation still reaches it" "true|red|t=c1" (bools (same_node "b") ^ "|" ^ attr_text "b" ^ "|" ^ attr "yuka-island" "data-ctx");
          finish ()))

let persist_contexts_become_one finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body
    ({|<a id="two" href="/two">two</a><yuka-outlet data-k="L0" style="display:contents">|} ^ th_island "i1" "c1" "dark"
    ^ context_script "c1" {|"dark"|} ^ props "i1" ^ th_island ~key:"th2" "i2" "c2" "navy" ^ context_script "c2" {|"navy"|}
    ^ props "i2" ^ "</yuka-outlet>");
  render ~islands:(runtime_registry [ runtime_entry ~name:"Th" (fun _ -> Ok th_view) ]) ();
  ignore (click "#two" "");
  resolve_headers 0
    (th_island "L0-i1" "L0-c1" "light" ^ context_script "L0-c1" {|"light"|} ^ props "L0-i1" ^ th_island ~key:"th2" "L0-i2" "L0-c1" "light"
    ^ props "L0-i2")
    200
    [| ("yuka-outlet", "L0"); ("yuka-build", "b1") |];
  tick (fun () ->
      check "two kept islands whose contexts are one in the new page both read it" "light|light"
        (attr_text {|yuka-island[data-persist="th"] b|} ^ "|" ^ attr_text {|yuka-island[data-persist="th2"] b|});
      restart [ runtime_entry ~name:"Th" (fun _ -> Ok th_view) ];
      check "after Yuka.stop and a new start, both still read it, with no mismatch" "light|light|"
        (attr_text {|yuka-island[data-persist="th"] b|} ^ "|" ^ attr_text {|yuka-island[data-persist="th2"] b|} ^ "|" ^ logs ());
      finish ())

let persist_nested_context finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  let page href value =
    printed
      [ element "a" [ Yuka.attr "id" "go"; Yuka.attr "href" href ] [ text "go" ];
        s_holder
          [ Context.provide theme_ctx (State.read_only (State.make value)) (fun () ->
                runtime_island ~persist:"th" ~name:"Th" ~props:`Null th_view) ] ]
  in
  set_body (page "/two" "dark");
  render ~islands:(runtime_registry [ holder_entry; runtime_entry ~name:"Th" (fun _ -> Ok th_view) ]) ();
  check "the context script is inside the holder" "1|dark" (ints (count_selector "section script[data-yuka-context]") ^ "|" ^ attr_text "b");
  hold_node "b";
  ignore (click "#go" "");
  resolve_call 0 (doc "Two" (page "/three" "light")) "";
  tick (fun () ->
      check "a kept island in a kept island reads the context of the new page, whose script stays out" "true|light"
        (bools (same_node "b") ^ "|" ^ attr_text "b");
      ignore (click "#go" "");
      resolve_call 1 (doc "Three" (page "/four" "red")) "";
      tick (fun () ->
          check "and on the next navigation" "true|red" (bools (same_node "b") ^ "|" ^ attr_text "b");
          restart [ holder_entry; runtime_entry ~name:"Th" (fun _ -> Ok th_view) ];
          check "after Yuka.stop and a new start, it reads the same value, with no mismatch" "red|" (attr_text "b" ^ "|" ^ logs ());
          finish ()))

let persist_children_restart finish =
  State.set probe_runs 0;
  nested_page [ s_holder [ s_probe 1 ] ];
  ignore (click "#two" "");
  nested_swap [ s_probe 5; s_holder [ s_probe 6 ] ];
  tick (fun () ->
      log_clear ();
      restart [ keeper_entry "Keeper"; holder_entry; probe_entry ];
      check "after Yuka.stop and a new start, the island in the kept holder starts with its props, the new one with its own"
        "g0/1|g0/5|" (String.concat "|" (List.sort compare (String.split_on_char '|' (log_g ()))) ^ "|" ^ logs ());
      finish ())

let fire_over : string -> unit =
  [%mel.raw "function (sel) { document.querySelector(sel).dispatchEvent(new window.Event('pointerover', { bubbles: true })) }"]

let persist_waiting_child finish =
  State.set probe_runs 0;
  let probe n = runtime_island ~start:`Interaction ~name:"Probe" ~props:(`Int n) (fun () -> element "span" [] [ text "p" ]) in
  nested_page [ s_holder [ probe 1 ] ];
  check "the island in the holder waits" "" (log_g ());
  ignore (click "#two" "");
  capture_logs ();
  nested_swap [ s_probe 5; s_holder [ probe 6 ] ];
  tick (fun () ->
      check "the new island starts" "g0/5" (log_g ());
      fire_over "section span";
      check "the island that waits in the kept holder starts at its trigger, with its props"
        "g0/1|g0/5|" (String.concat "|" (List.sort compare (String.split_on_char '|' (log_g ()))) ^ "|" ^ logs ());
      finish ())

let persist_child_ids_restart finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  set_body ({|<a id="two" href="/two">two</a>|} ^ printed [ s_holder [ s_uid () ] ]);
  render ~islands:(runtime_registry (holder_entry :: uid_entries)) ();
  ignore (click "#two" "");
  nested_swap [ s_uid (); s_holder [ s_uid () ] ];
  tick (fun () ->
      let ids = ids_of () in
      check "the ids are unique" "true" (bools (unique ids) ^ (if unique ids then "" else " " ^ ids));
      restart (holder_entry :: uid_entries);
      check "after Yuka.stop and a new start, an island in a kept island builds the ids of its DOM" (ids ^ "|") (ids_of () ^ "|" ^ logs ());
      finish ())

let persist_nested_props_restart finish =
  nested_page [ s_holder [ s_keeper 1 ] ];
  ignore (click "#two" "");
  nested_swap [ s_holder [ s_keeper 5 ] ];
  tick (fun () ->
      check "the kept island in the kept holder has its new props" "0/5" (attr_text "#k");
      restart [ keeper_entry "Keeper"; holder_entry; probe_entry ];
      check "after Yuka.stop and a new start, it starts with its new props" "0/5|" (attr_text "#k" ^ "|" ^ logs ());
      ignore (click "#k" "");
      check "and runs" "1/5" (attr_text "#k");
      finish ())

let persist_keeps_children finish =
  State.set probe_runs 0;
  nested_page [ s_holder [ s_probe 1 ] ];
  check "the island inside the holder started" "g0/1" (log_g ());
  hold_node "section span";
  log_clear ();
  ignore (click "#two" "");
  nested_swap [ s_probe 9; s_probe 5; s_holder [ s_probe 6 ] ];
  tick (fun () ->
      check "the island inside the kept holder is kept" "true" (bools (same_node "section span"));
      check "the new islands start with their own props, the one in the holder does not start again" "g0/9|g0/5" (log_g ());
      log_clear ();
      State.set probe_runs 1;
      check "the kept one still runs" "g1/1|g1/5|g1/9" (String.concat "|" (List.sort compare (String.split_on_char '|' (log_g ()))));
      finish ())

let persist_nested_props finish =
  nested_page [ s_holder [ s_keeper 1 ] ];
  ignore (click "#k" "");
  hold_node "#k";
  ignore (click "#two" "");
  nested_swap [ s_holder [ s_keeper 5 ] ];
  tick (fun () ->
      check "a kept island inside a kept island keeps its state and gets its new props" "true|1/5"
        (bools (same_node "#k") ^ "|" ^ attr_text "#k");
      finish ())

let persist_nested_no_place finish =
  nested_page [ s_keeper 1; s_holder [] ];
  ignore (click "#k" "");
  hold_node "#k";
  ignore (click "#two" "");
  nested_swap [ s_holder [ s_keeper 5 ] ];
  tick (fun () ->
      check "the place of the keeper went with the new holder, which the old one replaced" "0" (ints (count_selector "#k"));
      check "the keeper that has no place stops" "false|true" (bools (held_connected ()) ^ "|" ^ bools (call_aborted 0));
      finish ())

let persist_outer_gone finish =
  nested_page [ s_holder [ s_keeper 1 ] ];
  ignore (click "#k" "");
  hold_node "#k";
  ignore (click "#two" "");
  nested_swap [ s_keeper 5 ];
  tick (fun () ->
      check "a holder with no place goes, the keeper in it takes its own place" "0|true|1/5"
        (ints (count_selector "section") ^ "|" ^ bools (same_node "#k") ^ "|" ^ attr_text "#k");
      check "its query is not aborted" "false" (bools (call_aborted 0));
      ignore (click "#k" "");
      check "it still runs" "2/5" (attr_text "#k");
      finish ())

let html_lang : unit -> string = [%mel.raw "function () { return String(document.documentElement.getAttribute('lang')) }"]

let persist_head finish =
  setup "";
  Yuka.stop ();
  set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
  add_head {|<meta name="description" content="old" data-yuka-head><meta name="other" content="kept">|};
  set_body ({|<a id="two" href="/two">two</a>|} ^ uid_html [ s_holder [ s_uid () ] ]);
  render ~islands:(runtime_registry (holder_entry :: uid_entries)) ();
  hold_node "section input";
  ignore (click "#two" "");
  resolve_call 0
    ({|<!doctype html><html lang="es"><head><title>Two</title><meta name="description" content="two" data-yuka-head></head><body>|}
    ^ uid_html [ s_holder [ s_uid () ] ] ^ "</body></html>")
    "";
  tick (fun () ->
      check "document: the holder is kept, the head tags and html attributes are the new page's" "true|other=kept description=two*|es"
        (bools (same_node "section input") ^ "|" ^ head_tags () ^ "|" ^ html_lang ());
      setup "";
      Yuka.stop ();
      set_head {|<title>start</title><meta name="yuka-build" content="b1">|};
      add_head {|<meta name="description" content="old" data-yuka-head>|};
      set_body
        ({|<a id="two" href="/two">two</a><yuka-outlet data-k="L0" style="display:contents">|}
        ^ uid_html [ s_holder [ s_uid () ] ] ^ "</yuka-outlet>");
      render ~islands:(runtime_registry (holder_entry :: uid_entries)) ();
      hold_node "section input";
      ignore (click "#two" "");
      resolve_headers 0
        ({|<template data-yuka-head><meta name="description" content="two" data-yuka-head></template>|}
        ^ uid_html [ s_holder [ s_uid () ] ])
        200
        [| ("yuka-outlet", "L0"); ("yuka-title", "Two"); ("yuka-build", "b1") |];
      tick (fun () ->
          check "outlet: the holder is kept, the head tags are the new page's, the template is removed" "true|description=two*|0"
            (bools (same_node "section input") ^ "|" ^ head_tags () ^ "|" ^ ints (count_selector "template"));
          finish ()))

let all =
  [
    ("navigate before start", navigate_before_start);
    ("navigation off loads no navigation code", navigation_off_loads_nothing);
    ("pointer, focus and touch off links load no navigation code", events_off_links_load_nothing);
    ("the first click loads the navigation code and is not lost", cold_click);
    ("click fetches and swaps", click_fetches);
    ("under a base, only links under it are client navigations", base_scope);
    ("dev: a new page build reloads and keeps the scroll", dev_reload);
    ("dev: a css build swaps the stylesheets", dev_css);
    ("dev: a new session reloads", dev_session);
    ("dev: a build error shows an overlay", dev_error);
    ("dev: the scroll position comes back after the reload", after_scroll);
    ("dev: a server build swaps the page and keeps the islands", dev_swap);
    ("dev: a server build answer for a page left behind is fetched again", dev_swap_moved);
    ("dev: a server build that changes an island reloads", dev_swap_island);
    ("dev: a server build with a new client build reloads", dev_swap_build);
    ("dev: a server build with no answer reloads", dev_swap_down);
    ("dev: a build error with a server build shows the overlay", dev_swap_error);
    ("dev: a client build of island modules swaps them and the page", dev_hot);
    ("dev: a client build of another module reloads", dev_hot_other);
    ("dev: a client build that the runtime refuses reloads", dev_hot_refused);
    ("dev: a tab that missed a client build reloads", dev_hot_missed);
    ("dev: a client build during a swap reloads", dev_hot_twice);
    ("dev: a server build of an island with server children reloads", dev_swap_server_children);
    ("hot: a new island module starts again and keeps its kept States", hot_keeps);
    ("hot: a kept State of a changed type starts again", hot_type);
    ("hot: a module that is not an island swaps nothing", hot_not_island);
    ("hot: an island that fails to start again fails the swap", hot_fails);
    ("hot: a later start of the island uses the new module", hot_next_start);
    ("css: sheets of a partial navigation move to the head", partial_css);
    ("css: sheets of a full swap move to the head", full_swap_css);
    ("css: sheets of the first page move to the head at start", first_load_css);
    ("links that are not intercepted", not_intercepted);
    ("stop then start", stop_then_start);
    ("history and popstate", history_and_popstate);
    ("scroll top and restore", scrolling);
    ("scroll top and restore in overflow-y:auto container", scrolling_container);
    ("scroll to fragment", fragment_scroll);
    ("a fragment that does not decode", malformed_fragment);
    ("superseded navigation aborts", superseded);
    ("late response of an aborted request", superseded_late_response);
    ("fetch failure falls back", failure_falls_back);
    ("Browser.navigating follows the navigation in flight", navigating_flag);
    ("Browser.navigation and Routes.pending give the navigation in flight", navigation_in_flight);
    ("Browser.block keeps the page until its owner is disposed", block_leaving);
    ("Browser.block asks on Back and undoes a refused Back", block_back);
    ("Browser.block asks when Back or Browser.back closes an overlay", block_overlay_back);
    ("fetch throwing falls back", sync_failure_falls_back);
    ("redirects", redirect);
    ("navigate", navigate_api);
    ("start twice", start_twice);
    ("Browser.navigate", browser_navigate);
    ("Browser.navigate refuses script URLs, navigation off and on", navigate_refuses_scripts);
    ("Browser.replace_url", replace_url);
    ("back to an entry loads its replaced URL", replace_url_back);
    ("a navigation to the URL shown replaces its entry", same_url_replaces);
    ("a replace navigation from a link, Browser.navigate and Routes.replace replaces its entry", replace_navigations);
    ("a keep-scroll navigation from a link and Browser.navigate keeps the scroll", keep_scroll);
    ("Browser.refresh swaps in fresh content and keeps the entry, the scroll and the focus", refresh_in_place);
    ("Browser.prefetch fills the cache and the navigation uses it", browser_prefetch);
    ("Browser.prefetch follows the page level, saveData, the origin and the server refusals", browser_prefetch_rules);
    ("start twice adds listeners once", start_twice_listeners);
    ("mount starts islands, navigation off", mount_without_navigation);
    ("mount starts islands, navigation on", mount_with_navigation);
    ("stop stops navigation", unmount_stops_navigation);
    ("stop cancels a navigation in flight", unmount_cancels_in_flight);
    ("mount after stop", mount_after_unmount);
    ("404 is shown in place", shown_in_place 404);
    ("500 is shown in place", shown_in_place 500);
    ("partial response replaces the outlet", partial);
    ("a Remote of the kept layout reads the answer of its key that a navigation brings", kept_remote_adopts_answer);
    ("a Remote of the kept layout reads an answer of its key streamed after the shell", kept_remote_adopts_streamed_answer);
    ("a pending answer of a new island is not read from a kept layout after the outlet", pending_answer_old_layout `After {|{"ok":"NEW"}|} "ready NEW");
    ("the same, and the streamed answer is an error", pending_answer_old_layout `After {|{"error":{"kind":"not_found"}}|} "failed");
    ("a pending answer of a new island, with the kept layout before the outlet, sends no request", pending_answer_old_layout `Before {|{"ok":"NEW"}|} "ready NEW");
    ("the same with a streamed error", pending_answer_old_layout `Before {|{"error":{"kind":"not_found"}}|} "failed");
    ("a stream that breaks with the answer pending: the new island sends its request", pending_answer_never_comes `After (fun () -> push_error 0));
    ("a stream that ends with the answer pending: the new island sends its request", pending_answer_never_comes `Before (fun () -> push_text 0 "[]\n"; push_end 0));
    ("a stream that broke before the swap: the new island sends its request", pending_answer_broken_before_swap);
    ("an island in a fill before the pending answer it shares waits for it", pending_answer_fill_before_marker);
    ("a pending answer of a new island is not read from the stream of a kept layout", pending_answer_other_stream);
    ("a navigation requested before an action does not replace the invalidate after it", navigation_replaces_invalidate);
    ("an older navigation does not replace an invalidate", older_navigation (fun () -> Remote.invalidate apps) false);
    ("an older navigation does not replace a refetch", older_navigation refetch_apps false);
    ("a streamed part of an older navigation does not replace an invalidate", older_navigation (fun () -> Remote.invalidate apps) true);
    ("a streamed part of an older navigation does not replace a refetch", older_navigation refetch_apps true);
    ("a navigation requested after an invalidate is read", newer_navigation (fun () -> Remote.invalidate apps) false);
    ("a navigation requested after a refetch is read", newer_navigation refetch_apps false);
    ("a streamed part of a navigation requested after an invalidate is read", newer_navigation (fun () -> Remote.invalidate apps) true);
    ("a page prefetched before an invalidate does not replace its answer", prefetched_before_invalidate);
    ("a page prefetched after an invalidate is read", prefetched_after_invalidate);
    ("an invalidate while the answer of a new island streams replaces it", invalidate_while_answer_streams);
    ("a page older than an invalidate: its new island joins the request", older_page_new_island);
    ("a page older than an answered refetch: its new island sends a request", older_page_after_request);
    ("an invalidate with no mounted use counts for the island of an older page", older_page_no_mounted_use);
    ("a use that joins a refetch does not read an older navigation", older_page_joined_use);
    ("an older navigation is not read after many refetches of other keys", older_page_many_keys);
    ("an older navigation does not remove an optimistic commit", older_page_optimistic);
    ("Back to a cached page gives its answer to a kept layout", cached_back_adopts);
    ("a new island with no answer in its navigation, after the layout: one request", no_answer_in_navigation `Before);
    ("a new island with no answer in its navigation, before the layout: one request", no_answer_in_navigation `After);
    ("an outer island waits through a newer navigation (inner) and reads its answer", outer_waits_through `Inner (fun () -> push_text 0 (part_line "" (apps_answer {|{"ok":"NEW"}|})); push_text 0 "[]\n"; push_end 0) "ready NEW, 2");
    ("an outer island waits through a newer navigation (inner), and its stream breaks", outer_waits_through `Inner (fun () -> push_error 0) "loading, 3");
    ("an outer island waits through a newer navigation (overlay) and reads its answer", outer_waits_through `Overlay (fun () -> push_text 0 (part_line "" (apps_answer {|{"ok":"NEW"}|})); push_text 0 "[]\n"; push_end 0) "ready NEW, 2");
    ("an outer island waits through a newer navigation (overlay), and its stream breaks", outer_waits_through `Overlay (fun () -> push_error 0) "loading, 3");
    ("an outer island waits through a newer navigation (failed) and reads its answer", outer_waits_through `Failed (fun () -> push_text 0 (part_line "" (apps_answer {|{"ok":"NEW"}|})); push_text 0 "[]\n"; push_end 0) "ready NEW, 2");
    ("an outer island waits through a newer navigation (failed), and its stream breaks", outer_waits_through `Failed (fun () -> push_error 0) "loading, 3");
    ("a navigation answer sets the attributes of <html>", html_attributes);
    ("a navigation answer replaces the head tags with data-yuka-head", head_tags_replaced);
    ("Browser.title: a State change sets the title, a navigation sets the title of the new page", island_title);
    ("Browser.title: a layout island that sets the title under an overlay keeps it on Back", layout_title_under_overlay);
    ("overlay: shown over the page, Back removes it with no request, Forward shows it", overlay);
    ("overlay: Routes.current and the focus follow the overlay", route_overlay);
    ("overlay: replaced from inside, Browser.back loads the background, a background link closes it", overlay_replaced);
    ("a navigation focuses the h1 of the new content and announces the title, also on Back", focus_heading);
    ("focus order: autofocus, fragment target, h1, outlet", focus_targets);
    ("a text field outside the content keeps the focus", focus_kept);
    ("Routes.replace and Routes.push keep the focus and announce nothing", focus_same_page);
    ("a full body swap focuses the h1 and keeps one live region", focus_full_swap);
    ("another build is a full load", stale_build);
    ("unknown outlet is a full load", unknown_outlet);
    ("a bad title still navigates", bad_title);
    ("stop_within aborts the query calls of the islands it stops", actions_of_stopped_islands);
    ("a query call survives the render that its handler's writes cause", action_survives_own_render);
    ("that call is still aborted when its island stops", rerendered_call_aborted_by_outlet);
    ( "a query call then a navigation in one handler: the call is aborted",
      call_then_navigate ~entry:(leaver_entry ask) ~aborted:"true" );
    ( "a mutation call then a navigation in one handler: the call is not aborted",
      call_then_navigate ~entry:(leaver_entry act) ~aborted:"false" );
    ("302 not followed is a full load", not_a_page 302 "text/html");
    ("json is a full load", not_a_page 200 "application/json");
    ("no content type is a full load", not_a_page 200 "");
    ("prefetch on hover, the click uses it", hover_prefetch);
    ("leaving before 50 ms sends nothing; focus prefetches", hover_out);
    ("links and settings that do not prefetch", not_prefetched);
    ("visible links prefetch", visible);
    ("the page gives the level", page_level);
    ("a refused prefetch is not kept; the click fetches", refused_then_click);
    ("a click that waits for a refused prefetch fetches", refused_while_waiting);
    ("after a refusal with off no trigger fetches, also after an action", refused_off);
    ("after a refused visible prefetch a press fetches", refused_visible);
    ("a refusal settles the queue", refused_pumps);
    ("a refused level is kept after an action", refused_kept_after_action);
    ("a refused level is kept when the outlet keys change", refused_kept_across_outlets);
    ("at most 200 remembered levels", refused_bound);
    ("a 204 with no level is not kept; a waiting click fetches", empty_204);
    ("visible: 4 open, the newest waiting link starts when one settles", visible_limit);
    ("visible: a waiting link that leaves the view is not fetched", visible_leaves);
    ("visible: waiting links are not in the cache", visible_no_eviction);
    ("intent starts at once with 4 open; only visible requests are low priority", intent_skips_limit);
    ("a hover on a waiting link starts it once", hover_queued);
    ("a navigation sets the State of a context with a codec in a layout island", context_navigation);
    ("a navigation to a page without the provider", context_missing);
    ("an island reads the route; a layout island follows a navigation", route_island);
    ("Routes.replace and Routes.push set the route with no load; Back and Forward", route_replace_push);
    ("the scroll after Routes.push is saved under the pushed entry", route_push_scroll);
    ("Back after Routes.push restores the scroll of the entry it left", route_push_back_scroll);
    ("a click on a waiting link navigates with one request", click_queued);
    ("after an action the visible links are observed and prefetched again", action_rewatches);
    ("a waiting link does not start under saveData", waiting_save_data);
    ("an intent prefetch answer warms its chunks and sheets once", intent_warms);
    ("an answer with no links or a failed prefetch warms nothing", nothing_to_warm);
    ("a visible prefetch warms only after an intent on its link", visible_warms_on_intent);
    ("warm: entities decoded once each", warm_unescapes);
    ("warm: a relative href resolves against the answer URL", warm_relative);
    ("warm: a link already in the page is not warmed again", warm_skips_page_links);
    ("warm: an answer that is not swapped in warms nothing", warm_only_shown);
    ("warm: a bad href is skipped and a waiting click completes", warm_bad_href);
    ("warm: press then click before the answer warms nothing", press_then_click);
    ("max-age reuses a page", max_age_cache);
    ("a streamed answer: the shell at once, then fills, values and islands", streamed);
    ("the clicked link is pending until its page is shown, it fails or a newer one replaces it", pending_link);
    ("a streamed answer: kept until a newer page swaps the outlet", streamed_superseded);
    ("a streamed answer: a complete one is cached and replayed", streamed_cache);
    ("a streamed answer: a broken one keeps the page and is not cached", streamed_broken);
    ("a streamed answer that broke before its transition ran starts the islands around its fills", streamed_broken_before_apply);
    ("Browser.stream is filling until a complete stream ends, then done", streamed_complete_state);
    ("a broken stream shows the failed view of each pending await and Browser.stream is broken", streamed_broken_failed);
    ("a streamed answer into an inner outlet stops when the outer outlet is replaced", streamed_inner_replaced);
    ("the end of a body stream leaves the islands of a newer outlet stream held", streamed_outlet_under_body_stream);
    ("a streamed answer that a newer navigation replaces before its transition runs is aborted", streamed_superseded_before_apply);
    ("Back to a cached streamed page restores the scroll after its parts", streamed_back_cached);
    ("Back to a live streamed page applies the scroll again after each fill", streamed_back_live);
    ("Back to a live streamed page keeps the scroll once the user scrolled", streamed_back_user_scrolled);
    ("a fragment target in a later fill of a streamed page is scrolled to", streamed_fragment_in_fill);
    ("a fill stops the islands of the loading content it replaces", streamed_fill_stops_island);
    ("Back from a streamed overlay stops its stream", streamed_overlay_back);
    ("a streamed prefetch keeps its place until its stream ends", streamed_prefetch_slot);
    ("an island is not held for a pending fill inside a nested island", streamed_nested_hold);
    ("a link click that an island prevents is not navigated", island_link_prevented);
    ("back and forward use the cache", back_forward_cache);
    ("no-store: a prefetch is used once within 10 s", no_store_once);
    ("other outlet keys miss", keys_miss);
    ("a cached answer of another build is a full load", cached_stale_build);
    ("a successful action clears the cache", action_clears);
    ("Action.pending keeps a call until the page it reloads is shown", action_pending);
    ("Action.pending: another navigation, a blocked one, a replaced one and Yuka.stop", action_pending_navigations);
    ("Action.pending: an island of the next page draws a call still in flight", action_pending_next_page);
    ("Action.pending: rows keep their links when an island hydrates with a call in flight", action_pending_hydration);
    ("Action.pending: a call of another action changes nothing", action_pending_other_action);
    ("Action.pending: an output codec that raises", action_pending_decode_raises);
    ("Action.pending: a reader that raises at the send", action_pending_reader_raises);
    ("Action.pending: a reader that raises at the new page", action_pending_reader_raises_at_swap);
    ("Action.pending: a form submit until its new page, and its failures", action_pending_form);
    ("Action.pending: an on_ok that raises after its navigation", action_pending_form_raises);
    ("Action.pending: a guard on sending calls lets the redirect pass", action_pending_guard);
    ("Action.pending: an output codec of a form that raises", action_pending_form_decode_raises);
    ("Action.pending: the focus stays, with the saved rows in another element", action_pending_focus rows_apart);
    ("Action.pending: the focus stays, with the saved rows before the pending ones", action_pending_focus rows_together);
    ("Action.pending: a field with another name does not take the focus", action_pending_focus_other_field);
    ("Action.pending: an effect on the list runs before the new page", action_pending_effect_order);
    ("Action.pending: an effect on the list that navigates to a prefetched page", action_pending_reader_navigates);
    ("an effect that navigates to a prefetched page when an overlay closes", overlay_close_reader_navigates);
    ("Back to a page whose end made a reader navigate: prefetched", reader_navigates_scroll true);
    ("Back to a page whose end made a reader navigate: fetched", reader_navigates_scroll false);
    ("Back to a page whose end made a reader call Routes.push", reader_pushes_scroll);
    ("render ~islands again during a navigation", start_again_during_navigation);
    ("a pushState that throws", push_state_throws);
    ("a swap of the whole page does not abort an action call in flight", swap_keeps_actions);
    ("a swap of the whole page aborts the query calls of the islands it stops", swap_aborts_island_queries);
    ("persist: a swap keeps the island with the key, its state, and gives its State props the new value", persist_keeps_island);
    ("persist: an island whose key is not in the new page stops", persist_without_place);
    ("persist: the key and the name must match", persist_other_name);
    ("persist: an outlet swap keeps the island with the key", persist_in_outlet);
    ("persist: the elements from the body down to a kept island stay, the rest is the new page", persist_in_place);
    ("persist: on a path with other tags the kept island moves", persist_moves_on_other_path);
    ("persist: two kept islands share their ancestors", persist_two_islands);
    ("persist: a kept island reads the route of the new page after a swap of the whole page", persist_route_context);
    ("persist: a swap that keeps an island sets the head tags and html attributes of the new page", persist_head);
    ("persist: a kept island and a new island never have the same element ids", persist_unique_ids);
    ("persist: the islands inside a kept island and the new islands never have the same element ids", persist_child_ids_unique);
    ("persist: the server content in a kept island and the new page never have the same element ids", persist_slot_ids_unique);
    ("persist: a streamed page keeps the island when a part for its place is still to come", persist_streamed_keep);
    ("persist: a kept island in an outlet reads the context of the new page under its old id", persist_outlet_context);
    ("persist: a kept island that moved keeps its id of the context over two navigations", persist_moved_context);
    ("persist: two kept islands whose contexts are one in the new page both read it", persist_contexts_become_one);
    ("persist: a kept island in a kept island reads the context whose script is inside the outer place", persist_nested_context);
    ("persist: the islands inside a kept island keep running, the new page's islands get their own props", persist_keeps_children);
    ("persist: a kept island inside a kept island gets its new props", persist_nested_props);
    ("persist: after Yuka.stop, the islands inside a kept island start again with their props", persist_children_restart);
    ("persist: after Yuka.stop, a kept island inside a kept island starts again with its new props", persist_nested_props_restart);
    ("persist: an island that waits inside a kept island starts at its trigger", persist_waiting_child);
    ("persist: after Yuka.stop, an island inside a kept island builds the element ids of its DOM", persist_child_ids_restart);
    ("persist: a kept island whose place is inside another kept island's place stops", persist_nested_no_place);
    ("persist: a kept island inside a kept island with no place takes its own place", persist_outer_gone);
    ("a navigation waits for the prefetch in flight", waits_for_prefetch);
    ("view transitions when enabled", transitions_on);
    ("no view transition by default or without the API", transitions_off);
    ("view transition chosen per navigation", transitions_per_navigation);
    ("stop aborts prefetches and clears the cache", unmount_clears);
    ("a navigation cancels the hover timer", down_cancels_hover);
    ("at most 30 entries, the oldest goes first", thirty_entries);
    ("Remote.optimistic empties the cache when it succeeds", remote_optimistic_clears);
    ("an answer requested before an action is not kept", action_after_navigation_started);
    ("emptying the cache aborts its prefetches", clear_aborts_prefetch);
    ("a waiting navigation does not swap after stop", waiter_after_unmount);
    ("a popstate to the shown page cancels a waiting navigation", popstate_cancels_waiter);
    ("transitions: state first, one attribute owner", transition_token);
    ("transitions: an error in the update is reported", transition_error);
    ("transitions: back before the update runs keeps the shown page", back_before_transition);
    ("transitions: a click before the update runs drops the older page", newer_before_transition "http://localhost/three" (page ({|<a id="l" href="/two">two</a><a id="m" href="/three" data-yuka-pending="">three</a><p>start</p>|} ^ island 1)) (fun () -> ignore (click "#m" "")));
    ("transitions: a popstate before the update runs drops the older page", newer_before_transition "/three" (race_page "<p>start</p>" 1) (fun () -> popstate_to "/three"));
    ("transitions: stop before the update runs drops the page", stop_before_transition);
    ("transitions: back then forward before the update runs starts the page at the top", back_forward_before_transition);
    ("a popstate that replaces a popstate load keeps the scroll of the shown page", popstate_replaced_scroll);
    ("an evicted prefetch is aborted", eviction);
    ("replacing an entry evicts nothing", replace_keeps_others);
    ("pointer down prefetches only for the primary button", pointer_buttons);
    ("no-cache and no-store are not kept", not_cacheable);
    ("a path toward a link prefetches it; a hover warms it", trajectory_prefetch);
    ("slow, backward, pen, touch, off and saveData: no trajectory prefetch", trajectory_misses);
    ("levels hover and off do not listen to movement; stop removes the listener", trajectory_levels);
    ("after a refused trajectory prefetch a hover fetches", trajectory_refused);
    ("the rectangles follow new links, scrolling and page swaps", trajectory_follows);
    ("a hover joined to a refused trajectory prefetch is sent at the 204", trajectory_joined_refusal);
    ("the radius and the distance to the ray decide", trajectory_ray);
    ("the prediction is time based", trajectory_time);
    ("a link must be the best twice in a row", trajectory_dwell);
    ("an invisible link is not a candidate", trajectory_visibility);
    ("late, split and lost observer answers", trajectory_observer);
    ("idle: at idle, 4 open, at most 15 in document order", idle_pass);
    ("idle: one request for each URL", idle_unique);
    ("idle: cached, in-flight and refused URLs are skipped", idle_skips);
    ("idle: waiting visible links start before idle ones", idle_after_visible);
    ("idle: a hover on a waiting idle link fetches it once and warms", idle_hover);
    ("idle: a click on a waiting idle link navigates with one request", idle_click);
    ("idle: an action empties the queue and the pass runs again", idle_action);
    ("idle: stop cancels the pass and empties the queue", idle_stop);
    ("idle: off under saveData, 2g, a hidden document and lower page levels", idle_off);
    ("idle: a waiting idle link waits while the document is hidden", idle_hidden_waits);
    ("idle: after a client navigation the pass takes the new links", idle_after_navigation);
    ("idle: waiting idle links start when the tab becomes visible", idle_visible_pumps);
    ("idle: a pass skipped while hidden runs once when the tab becomes visible", idle_visible_pass);
    ("idle: the visibility listener exists only at the level idle and until stop", idle_visibility_listener);
    ("idle: a link to the current URL is skipped", idle_current);
    ("idle: refused and duplicate URLs take none of the 15 places", idle_filters);
  ]

let set_exit_code : int -> unit = [%mel.raw "function (c) { process.exitCode = c }"]
let on_exit : (unit -> unit) -> unit = [%mel.raw "function (f) { process.on('exit', f) }"]
let argument : unit -> string = [%mel.raw "function () { return process.argv[2] || '' }"]
let exit_now : unit -> unit = [%mel.raw "function () { process.exit() }"]
let failures = ref 0
let ran = ref 0
let finished = ref false

let report name = function
  | None -> print_endline ("ok " ^ name)
  | Some e ->
      incr failures;
      print_endline ("FAIL " ^ name ^ ": " ^ Printexc.to_string e)

let rec run = function
  | [] ->
      finished := true;
      Printf.printf "%d cases, %d failures\n" !ran !failures;
      if !failures > 0 then set_exit_code 1;
      if argument () = "stall" then exit_now ()
  | (name, case) :: rest ->
      incr ran;
      let settled = ref false in
      let next result =
        if not !settled then begin
          settled := true;
          report name result;
          run rest
        end
      in
      fail_hook := (fun e -> next (Some e));
      (try case (fun () -> next None) with e -> next (Some e))

let () =
  on_exit (fun () ->
      if not !finished then begin
        print_endline "cases did not finish";
        set_exit_code 1
      end);
  run
    (match argument () with
    | "back" -> [ ("back and forward before the navigation code loads", cold_back_forward) ]
    | "late-replace" -> [ ("an island that starts after Browser.replace_url gets the route of its page", route_late_replace_url) ]
    | "late-back" -> [ ("an island that starts while Back loads gets the route of the page on screen", fun finish -> route_late_back finish) ]
    | "late-again" -> [ ("a second render while Back loads keeps the route of the page on screen", fun finish -> route_late_back ~again:true finish) ]
    | "late-overlay" -> [ ("an island that the focus starts when an overlay closes gets the route of the background", route_late_overlay) ]
    | "push" -> [ ("Back after Routes.push before the navigation code loads restores the scroll", cold_route_push_back_scroll) ]
    | "hover" ->
        [ ("a data-yuka-prefetch=visible link does not load the navigation code", marked_link_loads_nothing);
          ("a hover on a link loads the navigation code", hover_loads_and_prefetches) ]
    | "move" -> [ ("the first mouse movement loads the navigation code", move_loads_router) ]
    | "prefetch" -> [ ("Browser.prefetch loads the navigation code, then prefetches", cold_prefetch) ]
    | "idle" -> [ ("the page level idle loads the navigation code at start", idle_loads_router) ]
    | "replay" -> [ ("an error while the waiting events run", replay_error) ]
    | "stall" ->
        block_router "stall";
        [
          ("a stop during a slow load does not turn navigation off", stop_during_stall);
          ("a page that is leaving drops the waiting navigations", leaving_drops_waiting);
          ("an import with no answer: a full load 3 s after the click", stalled_import);
        ]
    | "fail" ->
        block_router "fail";
        [ ("a failed import: full loads, no retry, one error", failed_import) ]
    | _ -> all)
