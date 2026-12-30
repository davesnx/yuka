open Yuka

type node

let setup () : unit =
  [%mel.raw
    {|(function () {
  const { JSDOM } = require("jsdom");
  const dom = new JSDOM("<!doctype html><html><body></body></html>", { runScripts: "outside-only", url: "http://localhost/" });
  globalThis.window = dom.window;
  globalThis.document = dom.window.document;
})()|}]

let document () : node = [%mel.raw "document"]
let body () : node = [%mel.raw "document.body"]
let event : string -> node =
  [%mel.raw "function (name) { return new window.Event(name, { bubbles: true }) }"]

let nonbubbling : string -> node =
  [%mel.raw "function (name) { return new window.Event(name, { bubbles: false }) }"]

external create : node -> string -> node = "createElement" [@@mel.send]
external append : node -> node -> unit = "appendChild" [@@mel.send]
external set_html : node -> string -> unit = "innerHTML" [@@mel.set]
external html : node -> string = "innerHTML" [@@mel.get]
external query : node -> string -> node = "querySelector" [@@mel.send]
external query_all : node -> string -> node array = "querySelectorAll" [@@mel.send]
external click : node -> unit = "click" [@@mel.send]
external dispatch : node -> node -> unit = "dispatchEvent" [@@mel.send]
external value : node -> string = "value" [@@mel.get]
external set_value : node -> string -> unit = "value" [@@mel.set]
external set_selected : node -> bool -> unit = "selected" [@@mel.set]
external selected : node -> bool = "selected" [@@mel.get]
external checked : node -> bool = "checked" [@@mel.get]
external set_attribute : node -> string -> string -> unit = "setAttribute" [@@mel.send]
external get_attribute : node -> string -> string option = "getAttribute"
[@@mel.send] [@@mel.return nullable]
external first_child : node -> node = "firstChild" [@@mel.get]
external child_nodes : node -> node array = "childNodes" [@@mel.get]
external node_type : node -> int = "nodeType" [@@mel.get]
external namespace_uri : node -> string = "namespaceURI" [@@mel.get]
external text_content : node -> string = "textContent" [@@mel.get]
external as_element : node -> Yuka.Client.container = "%identity"

let check = Cases.check
let ints = string_of_int
let same name a b = check name "same" (if a == b then "same" else "different")
let () = setup ()

let container initial =
  let c = create (document ()) "div" in
  append (body ()) c;
  set_html c initial;
  c

let server tree = Private.render_html (fun () -> Private.node tree)
let div attrs children = element "div" attrs children
let span children = element "span" [] children
let li key children = element "li" [ attr "data-key" key ] children

let texts c sel =
  String.concat "," (Array.to_list (Array.map text_content (query_all c sel)))

let create_tree () =
  let c = container "stale" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div [ attr "class" "a" ] [ text "hello"; span [ text "x" ] ])
  in
  check "created html" {|<div class="a">hello<span>x</span></div>|} (html c);
  dispose ()

let counter () =
  let n = State.make 0 in
  let tree () =
    div []
      [
        span [ hole (fun () -> text (ints (State.get n))) ];
        element "button" [ on "click" (fun _ -> State.update n succ) ] [ text "+" ];
      ]
  in
  (n, tree)

let hydrate_adopts () =
  let _, tree = counter () in
  let c = container (server (tree ())) in
  check "server html"
    {|<div><span>0</span><button>+</button></div>|} (html c);
  let root = first_child c in
  let button = query c "button" in
  let span_text = (child_nodes (query c "span")).(0) in
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  same "root kept" root (first_child c);
  same "button kept" button (query c "button");
  same "hole text kept" span_text (child_nodes (query c "span")).(0);
  check "html unchanged"
    {|<div><span>0</span><button>+</button></div>|} (html c);
  dispose ()

let hydrate_then_click () =
  let n, tree = counter () in
  let c = container (server (tree ())) in
  let span_text = (child_nodes (query c "span")).(0) in
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  click (query c "button");
  click (query c "button");
  check "state" "2" (ints (State.peek n));
  check "text" "2" (text_content (query c "span"));
  same "text node reused" span_text (child_nodes (query c "span")).(0);
  dispose ()

let render_then_click () =
  let n, tree = counter () in
  let c = container "" in
  let dispose = Yuka.Private.render (as_element c) tree in
  click (query c "button");
  check "state" "1" (ints (State.peek n));
  check "html"
    {|<div><span>1</span><button>+</button></div>|} (html c);
  dispose ()

let handler_batched () =
  let a = State.make 0 and b = State.make 0 and runs = ref 0 and focused = ref 0 in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        Effect.after (fun () ->
            ignore (State.get a + State.get b);
            incr runs);
        element "div" []
          [ element "button"
              [ on "click" (fun _ ->
                    State.set a 1;
                    State.set b 1) ]
              [];
            element "input"
              [ on "focus" (fun _ ->
                    State.set a 2;
                    State.set b 2;
                    focused := State.peek a + State.peek b) ]
              [];
            hole (fun () -> text (ints (State.get a + State.get b))) ]) in
  click (query c "button");
  check "one effect run for two writes in a handler" "2" (ints !runs);
  check "the DOM after the handler" "2" (text_content (query c "div"));
  dispatch (query c "input") (nonbubbling "focus");
  check "one effect run in a direct handler" "3" (ints !runs);
  check "the writes are visible in the handler" "4" (ints !focused);
  dispose ()

let container_by_id () =
  let c = container {|<p id="yuka-container-test">x</p>|} in
  check "found" "true" (string_of_bool (Option.is_some (Client.container "yuka-container-test")));
  check "missing" "true" (string_of_bool (Option.is_none (Client.container "yuka-no-such-id")));
  set_html c ""

let active_id : unit -> string =
  [%mel.raw {|function () { const e = document.activeElement; return e && e.id ? e.id : "" }|}]

let window_event : string -> unit =
  [%mel.raw {|function (n) { document.defaultView.dispatchEvent(new document.defaultView.Event(n)) }|}]

let focus_after_update () =
  let editing = State.make false in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "div" []
          [ element "button"
              [ on "click" (fun _ ->
                    State.set editing true;
                    Browser.focus "yuka-focus-input") ]
              [];
            hole (fun () -> if State.get editing then element "input" [ attr "id" "yuka-focus-input" ] [] else empty) ])
  in
  click (query c "button");
  check "focus finds the element that the handler's write creates" "yuka-focus-input" (active_id ());
  dispose ()

let on_window_batched () =
  let a = State.make 0 and b = State.make 0 and runs = ref 0 in
  let (), stop =
    with_owner (fun () ->
        Effect.after (fun () ->
            ignore (State.get a + State.get b);
            incr runs);
        Browser.on_window "yuka-test" (fun _ ->
            State.set a 1;
            State.set b 1))
  in
  window_event "yuka-test";
  check "one effect run for two writes in a window handler" "2" (ints !runs);
  stop ()

let handler_removed_after_dispose () =
  let n, tree = counter () in
  let c = container "" in
  let dispose = Yuka.Private.render (as_element c) tree in
  click (query c "button");
  dispose ();
  click (query c "button");
  check "no call after dispose" "1" (ints (State.peek n));
  State.set n 5;
  check "hole stopped" "1" (text_content (query c "span"))

let render_root_then_unmount () =
  let n, tree = counter () in
  let m, tree2 = counter () in
  let c = container "<p>old</p>" and c2 = container "" in
  Yuka.render ~root:(as_element c, tree) ();
  Yuka.render ~root:(as_element c2, tree2) ();
  check "old content cleared" {|<div><span>0</span><button>+</button></div>|} (html c);
  click (query c "button");
  click (query c2 "button");
  check "both trees live" "1 1" (ints (State.peek n) ^ " " ^ ints (State.peek m));
  Yuka.stop ();
  click (query c "button");
  click (query c2 "button");
  check "no call after unmount" "1 1" (ints (State.peek n) ^ " " ^ ints (State.peek m));
  check "dom stays" {|<div><span>1</span><button>+</button></div>|} (html c)

let render_needs_islands_or_root () =
  let _, tree = counter () in
  let c = container "<p>old</p>" in
  let invalid f = match f () with () -> "ran" | exception Invalid_argument _ -> "invalid" in
  check "no islands and no root" "invalid" (invalid (fun () -> Yuka.render ()));
  check "nothing rendered" "<p>old</p>" (html c);
  check "island options ignored without islands" "ran"
    (invalid (fun () -> Yuka.render ~navigation:false ~transitions:true ~root:(as_element c, tree) ()));
  Yuka.stop ()

let hydrate_again_after_dispose () =
  let n, tree = counter () in
  let c = container (server (tree ())) in
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  dispose ();
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  click (query c "button");
  check "one call per click" "1" (ints (State.peek n));
  dispose ()

let two_handlers_in_order () =
  let calls = ref [] in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "button"
          [
            on "click" (fun _ -> calls := "a" :: !calls);
            on "click" (fun _ -> calls := "b" :: !calls);
          ]
          [])
  in
  click (query c "button");
  check "both, in order" "a,b" (String.concat "," (List.rev !calls));
  dispose ()

let old_handler_removed_on_hole_rerun () =
  let flag = State.make true in
  let calls = ref 0 in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        hole (fun () ->
            if State.get flag then
              element "button" [ on "click" (fun _ -> incr calls) ] []
            else span []))
  in
  let old = query c "button" in
  click old;
  check "called" "1" (ints !calls);
  State.set flag false;
  append c old;
  click old;
  check "old handler removed" "1" (ints !calls);
  dispose ()

let handler_in_static_hole_dead_after_dispose () =
  let calls = ref 0 in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div [] [ hole (fun () -> element "button" [ on "click" (fun _ -> incr calls) ] []) ])
  in
  let button = query c "button" in
  click button;
  dispose ();
  append c button;
  click button;
  check "no call after dispose" "1" (ints !calls)

let direct_handler () =
  let calls = ref 0 in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "input" [ on "focus" (fun _ -> incr calls) ] [])
  in
  let input = query c "input" in
  dispatch input (nonbubbling "focus");
  check "called" "1" (ints !calls);
  dispose ();
  dispatch input (nonbubbling "focus");
  check "removed after dispose" "1" (ints !calls)

let each_item_reads_untracked () =
  let other = State.make 0 in
  let items = State.make [| "a" |] in
  let hole_runs = ref 0 in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        hole (fun () ->
            incr hole_runs;
            element "ul" []
              [
                each_array ~key:Fun.id
                  (fun () -> State.get items)
                  (fun id -> li id [ text (id ^ ints (State.get other)) ]);
              ]))
  in
  check "first" "1" (ints !hole_runs);
  State.set other 1;
  check "enclosing hole did not re-run" "1" (ints !hole_runs);
  State.set items [| "a"; "b" |];
  State.set other 2;
  check "still not after an update" "1" (ints !hole_runs);
  check "items render" "a0,b1" (texts c "li");
  dispose ()

let cleanup_reads_untracked () =
  let shown = State.make true and other = State.make 0 in
  let runs = ref 0 in
  let row () =
    Effect.after ~cleanup:(fun () -> ignore (State.get other)) ignore;
    span [ text "row" ]
  in
  let removed name view =
    State.set shown true;
    let c = container "" in
    let dispose = Yuka.Private.render (as_element c) (fun () -> div [] [ view () ]) in
    State.set shown false;
    check (name ^ ": removed") "" (texts c "span");
    runs := 0;
    State.update other (fun v -> v + 1);
    check (name ^ ": no run for a State that only the cleanup read") "0" (ints !runs);
    dispose ()
  in
  removed "hole" (fun () ->
      hole (fun () ->
          incr runs;
          if State.get shown then row () else text "gone"));
  removed "each" (fun () ->
      each_array ~key:Fun.id
        (fun () ->
          incr runs;
          if State.get shown then [| "a" |] else [||])
        (fun _ -> row ()));
  removed "catch" (fun () ->
      Catch.make
        ~fallback:(fun ~error:_ ~reset:_ -> text "failed")
        ~children:(fun () ->
          hole (fun () ->
              incr runs;
              if State.get shown then row () else failwith "gone"))
        ())

let text_hole_in_place () =
  let n = State.make "a" in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div [] [ hole (fun () -> text (State.get n)) ])
  in
  let t = (child_nodes (first_child c)).(0) in
  State.set n "b";
  check "html" "<div>b</div>" (html c);
  same "text node reused" t (child_nodes (first_child c)).(0);
  dispose ()

let hole_swaps_element () =
  let flag = State.make true in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div []
          [
            hole (fun () ->
                if State.get flag then span [ text "s" ]
                else element "p" [] [ text "p" ]);
            text "!";
          ])
  in
  check "first" "<div><!--[--><span>s</span><!--]-->!</div>" (html c);
  State.set flag false;
  check "second" "<div><!--[--><p>p</p><!--]-->!</div>" (html c);
  State.set flag true;
  check "third" "<div><!--[--><span>s</span><!--]-->!</div>" (html c);
  dispose ()

let nested_hole_disposed () =
  let a = State.make 0 in
  let b = State.make 0 in
  let inner_runs = ref 0 in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        hole (fun () ->
            ignore (State.get a);
            hole (fun () ->
                incr inner_runs;
                text (ints (State.get b)))))
  in
  check "start" "1" (ints !inner_runs);
  State.update a succ;
  check "outer rerun starts one new inner" "2" (ints !inner_runs);
  State.update b succ;
  check "only the new inner reacts" "3" (ints !inner_runs);
  check "html" "<!--[--><!--[-->1<!--]--><!--]-->" (html c);
  dispose ()

let dynamic_attributes () =
  let v = State.make "one" in
  let title = State.make (Some "t") in
  let on_ = State.make false in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "input"
          [
            hole_attr "value" (fun () -> Some (State.get v));
            hole_attr "title" (fun () -> State.get title);
            hole_attr "checked" (fun () -> if State.get on_ then Some "" else None);
            on "input" (fun e -> State.set v (Event.target_value e));
          ]
          [])
  in
  let input = query c "input" in
  check "value" "one" (value input);
  check "title" "t" (Option.value (get_attribute input "title") ~default:"none");
  State.set v "two";
  check "value property" "two" (value input);
  check "value is not an attribute" "none"
    (Option.value (get_attribute input "value") ~default:"none");
  State.set title None;
  check "title removed" "none"
    (Option.value (get_attribute input "title") ~default:"none");
  State.set on_ true;
  check "checked property" "true" (string_of_bool (checked input));
  set_value input "typed";
  dispatch input (event "input");
  check "event value" "typed" (State.peek v);
  dispose ()

let item_view log (id, label) =
  li id [ hole (fun () -> text label); element "b" [] [] ]
  |> fun el ->
  Effect.after ~cleanup:(fun () -> log := ("gone " ^ id) :: !log) (fun () -> ());
  el

let order c = texts c "li"

let keyed_state () =
  let module K = State.List in
  let items = K.make ~key:fst [ ("a", "A"); ("b", "B") ] in
  let mounts = ref 0 and lists = ref 0 and holes = ref 0 and disposed = ref [] in
  let tree () =
    Effect.before (fun () -> ignore (State.get (K.items items)); incr lists);
    let row item =
      incr mounts;
      let key = fst (State.peek item) in
      Effect.after ~cleanup:(fun () -> disposed := key :: !disposed) (fun () -> ());
      li key [ hole (fun () -> incr holes; text (snd (State.get item))) ]
    in
    element "ul" [] [ each items row ]
  in
  let c = container (server (tree ())) in
  let node k = query c ("[data-key=" ^ k ^ "]") in
  let a = node "a" and b = node "b" in
  let dispose = Private.hydrate (as_element c) tree in
  same "adopt a" a (node "a");
  lists := 0;
  mounts := 0;
  holes := 0;
  let first = Option.get (K.find items "a") in
  State.update first (fun (k, v) -> (k, v ^ "1"));
  check "edit" "A1,B" (order c);
  check "no list pass" "0" (ints !lists);
  check "only one hole" "1" (ints !holes);
  K.move_before items "b" ~before:"a";
  check "move" "B,A1" (order c);
  check "no remount" "0" (ints !mounts);
  same "edited row" a (node "a");
  same "moved neighbour" b (node "b");
  K.reset items [ ("a", "A2"); ("c", "C") ];
  check "snapshot" "A2,C" (order c);
  same "retained after reset" a (node "a");
  State.set first ("a", "A3");
  check "original State still writes the moved row" "A3,C" (order c);
  check "one new row" "1" (ints !mounts);
  check "only removed row disposed" "b" (String.concat "," !disposed);
  dispose ();
  check "each row disposed once" "a,b,c" (String.concat "," (List.sort String.compare !disposed))

let each_identity_default () =
  let a = ("a", "A") and b = ("b", "B") in
  let items = State.make [| a; b |] in
  let renders = ref [] in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "ul" []
          [
            each_array ~key:fst
              (fun () -> State.get items)
              (fun (k, v) ->
                renders := k :: !renders;
                li k [ text v ]);
          ])
  in
  let node k = query c ("[data-key=" ^ k ^ "]") in
  let li_a = node "a" in
  State.set items [| b; a |];
  check "same items moved, not rendered" "a,b" (String.concat "," (List.rev !renders));
  same "a kept" li_a (node "a");
  State.set items [| ("b", "B"); a |];
  check "a new tuple with equal contents renders again" "a,b,b"
    (String.concat "," (List.rev !renders));
  check "order" "B,A" (order c);
  dispose ()

let keyed_list () =
  let items = State.make [| ("a", "A"); ("b", "B"); ("c", "C"); ("d", "D") |] in
  let log = ref [] in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "ul" []
          [ each_array ~equal:( = ) ~key:fst (fun () -> State.get items) (item_view log) ])
  in
  let node k = query c ("[data-key=" ^ k ^ "]") in
  let a, b, cc, d = (node "a", node "b", node "c", node "d") in
  check "start" "A,B,C,D" (order c);
  State.set items [| ("d", "D"); ("c", "C"); ("b", "B"); ("a", "A") |];
  check "reversed" "D,C,B,A" (order c);
  same "a kept" a (node "a");
  same "b kept" b (node "b");
  same "c kept" cc (node "c");
  same "d kept" d (node "d");
  State.set items [| ("d", "D"); ("x", "X"); ("b", "B"); ("a", "A") |];
  check "removed and inserted" "D,X,B,A" (order c);
  check "removed owner disposed" "gone c" (String.concat "," !log);
  same "b still kept" b (node "b");
  State.set items [| ("d", "D"); ("x", "X"); ("b", "B2"); ("a", "A") |];
  check "value changed" "D,X,B2,A" (order c);
  same "a kept after change" a (node "a");
  same "d kept after change" d (node "d");
  check "re-render disposed old item" "gone b,gone c" (String.concat "," !log);
  State.set items [||];
  check "emptied" "" (order c);
  check "all disposed" 
    "gone a,gone b,gone x,gone d,gone b,gone c"
    (String.concat "," !log);
  check "no markers" "<ul></ul>" (html c);
  State.set items [| ("a", "A") |];
  check "refilled" "A" (order c);
  dispose ()

let keyed_list_shuffle () =
  let ids = [ "a"; "b"; "c"; "d"; "e"; "f"; "g" ] in
  let items = State.make ids in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "ul" []
          [
            each_array ~key:Fun.id
              (fun () -> Array.of_list (State.get items))
              (fun id -> li id [ text id ]);
          ])
  in
  let node k = query c ("[data-key=" ^ k ^ "]") in
  let before = List.map node ids in
  List.iter
    (fun next ->
      State.set items next;
      check "order" (String.concat "," next) (order c))
    [
      [ "c"; "a"; "g"; "b"; "f"; "e"; "d" ];
      [ "g"; "x"; "a"; "y" ];
      [ "a"; "g"; "d"; "x"; "b"; "q" ];
    ];
  same "g kept" (List.nth before 6) (node "g");
  same "a kept" (List.hd before) (node "a");
  dispose ()

let each_source_mutated_in_place () =
  let first = [| "a"; "b"; "c" |] in
  let items = State.make first in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "ul" [] [ each_array ~key:Fun.id (fun () -> State.get items) (fun id -> li id [ text id ]) ])
  in
  let node k = query c ("[data-key=" ^ k ^ "]") in
  let a, b, cc = (node "a", node "b", node "c") in
  first.(0) <- "x";
  check "a write into the array is not seen" "a,b,c" (order c);
  State.set items [| "a"; "b"; "c"; "d" |];
  check "the previous state is the rendered rows" "a,b,c,d" (order c);
  same "a kept" a (node "a");
  let swapped = Array.copy (State.peek items) in
  swapped.(1) <- "c";
  swapped.(2) <- "b";
  State.set items swapped;
  check "swap" "a,c,b,d" (order c);
  same "b moved" b (node "b");
  same "c moved" cc (node "c");
  swapped.(0) <- "z";
  State.set items swapped;
  check "the same array again is no change" "a,c,b,d" (order c);
  State.set items (Array.copy swapped);
  check "a copy of it is" "z,c,b,d" (order c);
  same "c kept" cc (node "c");
  dispose ()

let adjacent_texts_hydrate () =
  let tree () = div [] [ text "a"; text "b"; text ""; text "c"; element "i" [] [] ] in
  let c = container (server (tree ())) in
  check "server html" "<div>a<!---->b<!---->c<i></i></div>" (html c);
  let root = first_child c in
  let a = (child_nodes root).(0) in
  let b = (child_nodes root).(2) in
  let before = Array.length (child_nodes root) in
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  same "a adopted" a (child_nodes root).(0);
  same "b adopted" b (child_nodes root).(2);
  check "one empty text created" (ints (before + 1))
    (ints (Array.length (child_nodes root)));
  check "html" "<div>a<!---->b<!---->c<i></i></div>" (html c);
  let c2 = container "" in
  let dispose2 = Yuka.Private.render (as_element c2) tree in
  check "render matches hydrate" (html c) (html c2);
  check "same node count"
    (ints (Array.length (child_nodes root)))
    (ints (Array.length (child_nodes (first_child c2))));
  dispose ();
  dispose2 ()

let hydrate_server_output () =
  let n = State.make 1 in
  let items = State.make [| ("a", "A"); ("b", "B") |] in
  let tree () =
    div [ hole_attr "title" (fun () -> Some (ints (State.get n))) ]
      [
        text "x";
        text "y";
        hole (fun () -> text (ints (State.get n)));
        element "ul" []
          [ each_array ~equal:( = ) ~key:fst (fun () -> State.get items) (fun (k, v) -> li k [ text v ]) ];
        element "button" [ on "click" (fun _ -> State.update n succ) ] [ text "go" ];
      ]
  in
  let c = container (server (tree ())) in
  let server_html = html c in
  let root = first_child c in
  let ul = query c "ul" in
  let li_a = query c "[data-key=a]" in
  let li_b = query c "[data-key=b]" in
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  check "html after hydrate" server_html (html c);
  same "root" root (first_child c);
  same "ul" ul (query c "ul");
  same "li a" li_a (query c "[data-key=a]");
  click (query c "button");
  check "title updated" "2" (Option.value (get_attribute root "title") ~default:"");
  State.set items [| ("b", "B"); ("c", "C"); ("a", "A") |];
  check "list updated" "B,C,A" (order c);
  same "li a moved not recreated" li_a (query c "[data-key=a]");
  same "li b kept" li_b (query c "[data-key=b]");
  dispose ()

let svg_ns = "http://www.w3.org/2000/svg"
let svg_el tag attrs children = element tag attrs children

let svg_render () =
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div []
          [
            svg_el "svg" [ attr "viewBox" "0 0 1 1" ]
              [
                svg_el "path" [ attr "d" "M0 0" ] [];
                svg_el "foreignObject" [] [ span [ text "h" ] ];
              ];
          ])
  in
  check "svg ns" svg_ns (namespace_uri (query c "svg"));
  check "path ns" svg_ns (namespace_uri (query c "path"));
  check "foreignObject ns" svg_ns (namespace_uri (query c "foreignObject"));
  check "span back to html" "http://www.w3.org/1999/xhtml"
    (namespace_uri (query c "span"));
  check "div ns" "http://www.w3.org/1999/xhtml" (namespace_uri (first_child c));
  check "attribute" "M0 0" (Option.value (get_attribute (query c "path") "d") ~default:"");
  dispose ()

let svg_hole () =
  let big = State.make false in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        svg_el "svg" []
          [
            hole (fun () ->
                if State.get big then svg_el "circle" [] []
                else svg_el "rect" [] []);
          ])
  in
  check "rect ns" svg_ns (namespace_uri (query c "rect"));
  State.set big true;
  check "circle ns" svg_ns (namespace_uri (query c "circle"));
  dispose ()

let svg_hydrate () =
  let tree () =
    div [] [ svg_el "svg" [ attr "width" "1" ] [ svg_el "path" [ attr "d" "M0 0" ] [] ] ]
  in
  let c = container (server (tree ())) in
  let s = query c "svg" in
  let p = query c "path" in
  check "parsed ns" svg_ns (namespace_uri p);
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  same "svg adopted" s (query c "svg");
  same "path adopted" p (query c "path");
  check "one path" "1" (ints (Array.length (query_all c "path")));
  dispose ()

let await_tree ?failed a =
  div []
    [
      text "a";
      Await.make ?failed ~async:a ~loading:(span [ text "wait" ])
        ~children:(fun n -> element "b" [] [ text (ints n) ])
        ();
      text "b";
    ]

let await_swaps () =
  let a, resolve, _ = Async.make () in
  let c = container "" in
  let dispose = Yuka.Private.render (as_element c) (fun () -> await_tree a) in
  check "loading" "<div>a<!--[--><span>wait</span><!--]-->b</div>" (html c);
  resolve 7;
  check "settled" "<div>a<!--[--><b>7</b><!--]-->b</div>" (html c);
  dispose ()

let await_fails () =
  let a, _, fail = Async.make () in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        await_tree ~failed:(fun m -> element "i" [] [ text m ]) a)
  in
  fail "boom";
  check "failed" "<div>a<!--[--><i>boom</i><!--]-->b</div>" (html c);
  dispose ();
  let a2, _, fail2 = Async.make () in
  let c2 = container "" in
  let dispose2 = Yuka.Private.render (as_element c2) (fun () -> await_tree a2) in
  fail2 "x";
  check "no failed renderer" "<div>a<!--[--><!--]-->b</div>" (html c2);
  dispose2 ()

let await_hydrates_settled () =
  let a = Async.return 3 in
  let c = container (server (await_tree a)) in
  check "server html" "<div>a<!--[--><b>3</b><!--]-->b</div>" (html c);
  let root = first_child c in
  let b = query c "b" in
  let dispose = Yuka.Private.hydrate (as_element c) (fun () -> await_tree a) in
  same "root adopted" root (first_child c);
  same "settled element adopted" b (query c "b");
  check "html" "<div>a<!--[--><b>3</b><!--]-->b</div>" (html c);
  dispose ()

let await_hydrates_pending_then_settles () =
  let a, resolve, _ = Async.make () in
  let c = container (server (await_tree a)) in
  let loading = query c "span" in
  let dispose = Yuka.Private.hydrate (as_element c) (fun () -> await_tree a) in
  same "loading adopted" loading (query c "span");
  resolve 9;
  check "settled" "<div>a<!--[--><b>9</b><!--]-->b</div>" (html c);
  dispose ()

let stop_propagation_and_tag () =
  let log = ref [] in
  let add s = log := s :: !log in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div [ on "click" (fun _ -> add "outer") ]
          [
            element "button"
              [
                on "click" (fun e ->
                    add (Event.target_tag e);
                    Event.stop_propagation e);
              ]
              [];
            element "i" [] [];
          ])
  in
  click (query c "button");
  check "stopped" "button" (String.concat "," (List.rev !log));
  click (query c "i");
  check "bubbles when not stopped" "button,outer" (String.concat "," (List.rev !log));
  dispose ()

let modifier_event : unit -> node =
  [%mel.raw
    "function () { return new window.MouseEvent('click', { bubbles: true, shiftKey: true, altKey: false, clientX: 12, clientY: 34 }) }"]

let active_id : unit -> string =
  [%mel.raw "function () { return document.activeElement ? document.activeElement.id : '' }"]

let stub_scroll : unit -> unit =
  [%mel.raw
    "function () { globalThis.__scrolled = ''; window.Element.prototype.scrollIntoView = function () { globalThis.__scrolled = this.id } }"]

let scrolled : unit -> string = [%mel.raw "function () { return globalThis.__scrolled }"]
let hash : unit -> string = [%mel.raw "function () { return window.location.hash }"]

let modifiers () =
  let seen = ref "" in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "button"
          [
            on "click" (fun e ->
                seen :=
                  string_of_bool (Event.shift_key e)
                  ^ string_of_bool (Event.alt_key e)
                  ^ Printf.sprintf " %g,%g" (Event.client_x e) (Event.client_y e));
          ]
          [])
  in
  dispatch (query c "button") (modifier_event ());
  check "shift, alt and position" "truefalse 12,34" !seen;
  click (query c "button");
  check "plain click" "falsefalse 0,0" !seen;
  dispose ()

let custom_event : string -> string -> node =
  [%mel.raw
    "function (name, detail) { return new window.CustomEvent(name, { bubbles: true, detail: JSON.parse(detail) }) }"]

let custom_event_detail () =
  let seen = ref "" in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div [ Cases.on_pick seen ] [ element "button" [] [] ])
  in
  dispatch (query c "button") (custom_event "pick" {|{"id":7,"label":"seven"}|});
  check "detail read with a codec" "7 seven" !seen;
  dispatch (query c "button") (custom_event "pick" {|{"id":"7"}|});
  check "bad detail" "error: pick: expected id and label" !seen;
  dispatch (query c "button") (event "pick");
  check "no detail" "error: Event.detail: the detail is not a JSON value" !seen;
  dispose ()

let browser_functions () =
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div []
          [
            element "input" [ attr "id" "name" ] [];
            element "div" [ attr "id" "far" ] [];
            element "button"
              [
                on "click" (fun _ ->
                    Browser.focus "name";
                    Browser.scroll_into_view "far";
                    Browser.focus "missing";
                    Browser.scroll_into_view "missing";
                    Browser.navigate "#went");
              ]
              [];
          ])
  in
  stub_scroll ();
  click (query c "button");
  check "focus by id" "name" (active_id ());
  check "scroll by id" "far" (scrolled ());
  check "navigate" "#went" (hash ());
  dispose ()

let textarea_hydrate () =
  let v = State.make "one" in
  let tree () =
    div []
      [
        element "textarea" [ attr "value" "fixed" ] [];
        element "textarea" [ hole_attr "value" (fun () -> Some (State.get v)) ] [];
      ]
  in
  let c = container (server (tree ())) in
  check "server html" "<div><textarea>fixed</textarea><textarea>one</textarea></div>" (html c);
  let areas = query_all c "textarea" in
  let texts = Array.map first_child areas in
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  check "static value" "fixed" (value areas.(0));
  check "hole value" "one" (value areas.(1));
  same "text node 1 kept" texts.(0) (first_child areas.(0));
  same "text node 2 kept" texts.(1) (first_child areas.(1));
  check "one child each" "1,1"
    (String.concat "," (Array.to_list (Array.map (fun a -> ints (Array.length (child_nodes a))) areas)));
  State.set v "two";
  check "hole update" "two" (value areas.(1));
  check "static kept" "fixed" (value areas.(0));
  dispose ()

let select_hydrate () =
  let v = State.make "b" in
  let option_ k = element "option" [ attr "value" k ] [ text (String.uppercase_ascii k) ] in
  let tree () =
    element "select" [ hole_attr "value" (fun () -> Some (State.get v)) ]
      [ option_ "a"; option_ "b"; option_ "c" ]
  in
  let c = container (server (tree ())) in
  check "server html"
    {|<select><option value="a">A</option><option value="b" selected="">B</option><option value="c">C</option></select>|}
    (html c);
  let select = query c "select" in
  let options = query_all c "option" in
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  same "select kept" select (query c "select");
  same "option kept" options.(1) (query_all c "option").(1);
  check "selected matches" "b" (value select);
  State.set v "c";
  check "update" "c" (value select);
  State.set v "a";
  check "update again" "a" (value select);
  dispose ()

let checked_property () =
  let on_ = State.make true in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "input"
          [
            attr "type" "checkbox";
            hole_attr "checked" (fun () -> if State.get on_ then Some "" else None);
          ]
          [])
  in
  let box = query c "input" in
  check "initial" "true" (string_of_bool (checked box));
  click box;
  check "user unchecked" "false" (string_of_bool (checked box));
  State.set on_ false;
  check "state false" "false" (string_of_bool (checked box));
  State.set on_ true;
  check "state true after the user clicked" "true" (string_of_bool (checked box));
  click box;
  State.set on_ false;
  State.set on_ true;
  check "again" "true" (string_of_bool (checked box));
  dispose ()

let selected_property () =
  let on_ = State.make true in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "select" []
          [
            element "option" [ attr "value" "a" ] [ text "A" ];
            element "option"
              [
                attr "value" "b";
                hole_attr "selected" (fun () -> if State.get on_ then Some "" else None);
              ]
              [ text "B" ];
          ])
  in
  let select = query c "select" in
  let options = query_all c "option" in
  check "initial" "b" (value select);
  set_selected options.(1) false;
  check "user chose a" "false" (string_of_bool (selected options.(1)));
  State.set on_ false;
  State.set on_ true;
  check "state true after the user chose" "true" (string_of_bool (selected options.(1)));
  check "select follows" "b" (value select);
  State.set on_ false;
  check "state false" "false" (string_of_bool (selected options.(1)));
  dispose ()

external set_checked : node -> bool -> unit = "checked" [@@mel.set]

let focus_range : node -> int -> int -> unit =
  [%mel.raw "function (el, a, b) { el.focus(); el.setSelectionRange(a, b) }"]

let focus_state : node -> string =
  [%mel.raw
    "function (el) { return (document.activeElement === el) + ',' + el.selectionStart + ',' + el.selectionEnd }"]

let hydrate_keeps_user_input () =
  let calls = ref [] in
  let log s _ = calls := s :: !calls in
  let count s = ints (List.length (List.filter (String.equal s) !calls)) in
  let typed = State.make "server" and untouched = State.make "same" and box = State.make false in
  let pick = State.make "a" and note = State.make "first" and fed = State.make "" in
  let opt = State.make "x" and shown = State.make "kept" in
  let echo id s = element "span" [ attr "id" id ] [ hole (fun () -> text (s ())) ] in
  let tree () =
    div []
      [
        element "input"
          [
            attr "id" "typed";
            hole_attr "value" (fun () -> Some (State.get typed));
            on "input" (fun e -> log "typed:input" e; State.set typed (Event.target_value e));
            on "change" (log "typed:change");
          ]
          [];
        echo "typed-state" (fun () -> State.get typed);
        element "input"
          [
            attr "id" "untouched";
            hole_attr "value" (fun () -> Some (State.get untouched));
            on "input" (fun e -> log "untouched:input" e; State.set untouched (Event.target_value e));
            on "change" (log "untouched:change");
          ]
          [];
        element "input"
          [
            attr "type" "checkbox";
            hole_attr "checked" (fun () -> if State.get box then Some "" else None);
            on "change" (fun e -> log "box:change" e; State.set box (Event.target_checked e));
          ]
          [];
        echo "box-state" (fun () -> string_of_bool @@ State.get box);
        element "select"
          [
            attr "id" "pick";
            hole_attr "value" (fun () -> Some (State.get pick));
            on "change" (fun e -> log "pick:change" e; State.set pick (Event.target_value e));
          ]
          [
            element "option" [ attr "value" "a" ] [ text "A" ];
            element "option" [ attr "value" "b" ] [ text "B" ];
            element "option" [ attr "value" "c" ] [ text "C" ];
          ];
        echo "pick-state" (fun () -> State.get pick);
        element "textarea"
          [
            hole_attr "value" (fun () -> Some (State.get note));
            on "input" (fun e -> log "note:input" e; State.set note (Event.target_value e));
          ]
          [];
        echo "note-state" (fun () -> State.get note);
        element "input"
          [ attr "id" "fed"; on "input" (fun e -> log "fed:input" e; State.set fed (Event.target_value e)) ]
          [];
        echo "fed-state" (fun () -> State.get fed);
        element "select"
          [ attr "id" "opt"; on "change" (fun e -> log "opt:change" e; State.set opt (Event.target_value e)) ]
          (List.map
             (fun k ->
               element "option"
                 [ attr "value" k; hole_attr "selected" (fun () -> if State.get opt = k then Some "" else None) ]
                 [ text k ])
             [ "x"; "y" ]);
        element "input" [ attr "id" "shown"; hole_attr "value" (fun () -> Some (State.get shown)) ] [];
      ]
  in
  let c = container (server (tree ())) in
  let typed_input = query c "#typed" in
  set_value typed_input "typed by hand";
  set_checked (query c "input[type=checkbox]") true;
  set_value (query c "#pick") "c";
  set_value (query c "textarea") "a note";
  set_value (query c "#fed") "fed by hand";
  set_value (query c "#opt") "y";
  set_value (query c "#shown") "no handler";
  focus_range typed_input 2 5;
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  check "input keeps what the user typed" "typed by hand" (value typed_input);
  check "the State learned it" "typed by hand" (text_content (query c "#typed-state"));
  check "focus and selection kept" "true,2,5" (focus_state typed_input);
  check "checkbox kept" "true" (string_of_bool (checked (query c "input[type=checkbox]")));
  check "checkbox State" "true" (text_content (query c "#box-state"));
  check "select kept" "c" (value (query c "#pick"));
  check "select State" "c" (text_content (query c "#pick-state"));
  check "textarea kept" "a note" (value (query c "textarea"));
  check "textarea State" "a note" (text_content (query c "#note-state"));
  check "handler without a value hole gets the input" "fed by hand" (text_content (query c "#fed-state"));
  check "option selected holes keep the choice" "y" (value (query c "#opt"));
  check "a value hole without a handler keeps the DOM value" "no handler" (value (query c "#shown"));
  check "untouched input" "same" (value (query c "#untouched"));
  check "each handler once"
    "1,1,1,1,1,1,1,0,0"
    (String.concat ","
       (List.map count
          [ "typed:input"; "typed:change"; "box:change"; "pick:change"; "note:input"; "fed:input";
            "opt:change"; "untouched:input"; "untouched:change" ]));
  State.set typed "later";
  check "a later State.set updates the input" "later" (value typed_input);
  State.set pick "a";
  check "and the select" "a" (value (query c "#pick"));
  State.set shown "from state";
  check "and the input without a handler" "from state" (value (query c "#shown"));
  dispose ()

let hydrate_untouched_radio () =
  let calls = ref [] in
  let radio v =
    element "input"
      [
        attr "type" "radio"; attr "name" "r"; attr "value" v;
        hole_attr "checked" (fun () -> if v = "x" then Some "" else None);
        on "change" (fun _ -> calls := v :: !calls);
      ]
      []
  in
  let tree () = div [] [ radio "x"; radio "y" ] in
  let c = container (server (tree ())) in
  set_checked (query c "input[value=y]") true;
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  check "the radio the user checked stays checked" "false,true"
    (String.concat "," (Array.to_list (Array.map (fun r -> string_of_bool (checked r)) (query_all c "input"))));
  check "only the checked radio fires" "y" (String.concat "," !calls);
  dispose ()

let count_templates : unit -> unit =
  [%mel.raw
    "function () { globalThis.__templates = 0; if (!document.__create) { document.__create = document.createElement; document.createElement = function (t) { if (String(t).toLowerCase() === 'template') globalThis.__templates++; return document.__create.apply(document, arguments) } } }"]

let templates_created : unit -> int = [%mel.raw "function () { return globalThis.__templates }"]
let now : unit -> float = [%mel.raw "function () { return performance.now() }"]

let row_shape =
  Private.Template.(
    element "li"
      [ fixed "class" "r"; part_attr 0; part_attr 1 ]
      [ element "span" [] [ part 2 ]; element "b" [] [ text "x"; text "y" ] ])

let row_template = Private.template row_shape

let row ?(wrap = true) ?(template = row_template) count title =
  let title_attr = hole_attr "title" (fun () -> Some (State.get title)) in
  let click = on "click" (fun _ -> State.update count succ) in
  let count_hole = hole (fun () -> text (ints (State.get count))) in
  if wrap then
    runtime_instance template [| runtime_attribute title_attr; runtime_attribute click; runtime_child count_hole |]
  else
    element "li"
      [ attr "class" "r"; title_attr; click ]
      [ span [ count_hole ]; element "b" [] [ text "x"; text "y" ] ]

let template_same_output () =
  let render_row wrap =
    let c = container "" in
    let count = State.make 3 and title = State.make "t" in
    let dispose =
      Yuka.Private.render (as_element c) (fun () -> row ~wrap count title)
    in
    let out = html c in
    dispose ();
    out
  in
  check "same html" (render_row false) (render_row true);
  check "expected"
    {|<li class="r" title="t"><span>3</span><b>x<!---->y</b></li>|}
    (render_row true)

let template_works () =
  let c = container "" in
  let count = State.make 0 and title = State.make "a" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () -> row count title)
  in
  let li = query c "li" in
  click li;
  click li;
  check "handler" "2" (text_content (query c "span"));
  check "hole" "2" (ints (State.peek count));
  State.set title "b";
  check "dynamic attribute" "b" (Option.value (get_attribute li "title") ~default:"");
  State.set count 9;
  check "hole update" "9" (text_content (query c "span"));
  dispose ();
  click li;
  check "handler removed after dispose" "9" (ints (State.peek count))

let template_cached () =
  count_templates ();
  let template = Private.template row_shape in
  let items = State.make [| 1; 2; 3 |] in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "ul" []
          [
            each_array ~key:ints
              (fun () -> State.get items)
              (fun i -> row ~template (State.make i) (State.make "t"));
          ])
  in
  check "three rows" "3" (ints (Array.length (query_all c "li")));
  State.set items [| 1; 2; 3; 4; 5 |];
  check "five rows" "5" (ints (Array.length (query_all c "li")));
  check "one template element for the template" "1" (ints (templates_created ()));
  dispose ()

let template_in_hydrate () =
  let count = State.make 5 and title = State.make "a" in
  let tree () = row count title in
  let c = container (server (tree ())) in
  let li = query c "li" in
  let b = query c "b" in
  count_templates ();
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  same "li adopted" li (query c "li");
  same "b adopted" b (query c "b");
  check "no template cloned when hydrating" "0" (ints (templates_created ()));
  click li;
  check "handler" "6" (text_content (query c "span"));
  dispose ()

let template_timing () =
  let rows = 1000 in
  let run wrap =
    let c = container "" in
    let t0 = now () in
    let dispose =
      Yuka.Private.render (as_element c) (fun () ->
          element "ul" []
            [
              each_array ~key:ints
                (fun () -> Array.init rows Fun.id)
                (fun i -> row ~wrap (State.make i) (State.make "t"));
            ])
    in
    let t1 = now () in
    let out = html c in
    dispose ();
    (t1 -. t0, out)
  in
  ignore (run true);
  ignore (run false);
  let best wrap = List.fold_left (fun m _ -> min m (fst (run wrap))) infinity [ 1; 2; 3; 4; 5 ] in
  let with_t = best true and without_t = best false in
  Printf.printf "timing: %d rows, best of 5: plain %.1f ms, template %.1f ms\n" rows without_t with_t;
  check "same output" (snd (run false)) (snd (run true))

let slot_a = Private.template Private.Template.(element "div" [] [ element "i" [] []; part 0 ])
let slot_b = Private.template Private.Template.(element "section" [] [ element "i" [] []; part 0 ])

let template_with_slot () =
  let content = Private.Slot.make (element "p" [] [ text "x" ]) in
  let wrap = State.make true in
  let view slot =
    element "main" []
      [
        hole (fun () ->
            runtime_instance
              (if State.get wrap then slot_a else slot_b)
              [| runtime_child (Private.slot slot) |]);
      ]
  in
  let c = container (server (view content)) in
  let p = query c "p" in
  let client = Private.Slot.empty () in
  let dispose = Yuka.Private.hydrate (as_element c) (fun () -> view client) in
  same "adopted" p (query c "p");
  State.set wrap false;
  same "moved into the new template" p (query c "p");
  check "html"
    "<main><section><i></i><!--[$--><p>x</p><!--]--></section></main>"
    (html c);
  dispose ()

let render_html tree =
  let c = container "" in
  let dispose = Yuka.Private.render (as_element c) tree in
  let out = html c in
  dispose ();
  out

let template_clone_same_dom () =
  let t =
    Private.template
      Private.Template.(
        (element "p" []
           [ text "a"; part 0; text "b"; part 1; text "c"; part 2; part 3; text "d";
             element "i" [] []; part 4 ]))
  in
  let s = State.make "h" in
  let cases : (string * client element list) list =
    [
      ("texts", [ text "x"; text "y"; text "z"; text "w"; text "v" ]);
      ("elements", [ span []; span []; span []; span []; span [] ]);
      ("empty", [ empty; text ""; empty; empty; empty ]);
      ( "holes",
        [ hole (fun () -> text (State.get s)); text "y"; hole (fun () -> span []);
          text "w"; hole (fun () -> text (State.get s)) ] );
      ("mixed", [ span []; text "y"; text "z"; span []; text "v" ]);
    ]
  in
  List.iter
    (fun (name, kids) ->
      let kid i = List.nth kids i in
      let by_hand () =
        element "p" []
          [ text "a"; kid 0; text "b"; kid 1; text "c"; kid 2; kid 3; text "d";
            element "i" [] []; kid 4 ]
      in
      let instance () = runtime_instance t (Array.of_list (List.map runtime_child kids)) in
      let expected = server (by_hand ()) in
      check ("clone " ^ name) expected (render_html instance);
      check ("element " ^ name) expected (render_html by_hand);
      let c = container expected in
      let dispose = Yuka.Private.hydrate (as_element c) instance in
      check ("hydrate " ^ name) expected (html c);
      dispose ())
    cases

let svg_template () =
  let t = Private.template Private.Template.(element "circle" [ fixed "r" "1"; part_attr 0 ] []) in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "svg" []
          [ runtime_instance t [| runtime_attribute (hole_attr "cx" (fun () -> Some "2")) |] ])
  in
  let circle = query c "circle" in
  check "svg namespace" "http://www.w3.org/2000/svg" (namespace_uri circle);
  check "html" {|<svg><circle r="1" cx="2"></circle></svg>|} (html c);
  dispose ()

let only_child_hole_hydrates () =
  let s = State.make "x" in
  let tree () = element "p" [] [ hole (fun () -> text (State.get s)) ] in
  let c = container (server (tree ())) in
  check "server html has no markers" "<p>x</p>" (html c);
  let t = first_child (query c "p") in
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  same "text adopted" t (first_child (query c "p"));
  State.set s "y";
  check "updated in place" "<p>y</p>" (html c);
  same "same text node" t (first_child (query c "p"));
  dispose ();
  let e = State.make "" in
  let tree () =
    element "p" []
      [ hole (fun () -> if State.get e = "el" then span [ text "s" ] else text (State.get e)) ]
  in
  let c = container (server (tree ())) in
  check "empty text writes nothing" "<p></p>" (html c);
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  check "one empty text node" "1" (ints (Array.length (child_nodes (query c "p"))));
  State.set e "z";
  check "text set" "<p>z</p>" (html c);
  State.set e "el";
  check "element replaces text" "<p><span>s</span></p>" (html c);
  State.set e "w";
  check "text again" "<p>w</p>" (html c);
  dispose ()

let list_clear_disposes () =
  let run sibling =
    let gone = ref 0 in
    let items = State.make [| 1; 2; 3; 4 |] in
    let c = container "" in
    let dispose =
      Yuka.Private.render (as_element c) (fun () ->
          element "ul" []
            ([ each_array ~key:ints
                 (fun () -> State.get items)
                 (fun i ->
                   Effect.after ~cleanup:(fun () -> incr gone) (fun () -> ());
                   li (ints i) [ text (ints i) ]) ]
            @ if sibling then [ element "i" [] [] ] else []))
    in
    State.set items [||];
    check "every row disposed" "4" (ints !gone);
    check "rows removed" "" (order c);
    let after_clear = html c in
    State.set items [| 5; 6 |];
    check "refilled" "5,6" (order c);
    State.set items [| 7 |];
    check "replaced" "7" (order c);
    check "replaced rows disposed" "6" (ints !gone);
    dispose ();
    check "dispose disposes the last row" "7" (ints !gone);
    after_clear
  in
  check "only child: parent emptied" "<ul></ul>" (run false);
  check "with a sibling: markers stay" "<ul><!--[--><!--]--><i></i></ul>" (run true)

let row_root_removed_in_one_call () =
  let items = State.make [| "a"; "b"; "c" |] in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "ul" []
          [ each_array ~key:Fun.id
              (fun () -> State.get items)
              (fun k ->
                if k = "f" then fragment [ text "f1"; li k [] ] else li k [ text k ]) ])
  in
  check "no row markers" {|<ul><li data-key="a">a</li><li data-key="b">b</li><li data-key="c">c</li></ul>|}
    (html c);
  State.set items [| "a"; "c" |];
  check "one removed" {|<ul><li data-key="a">a</li><li data-key="c">c</li></ul>|} (html c);
  State.set items [| "c"; "f"; "a" |];
  check "fragment row has markers"
    {|<ul><li data-key="c">c</li><!--[-->f1<li data-key="f"></li><!--]--><li data-key="a">a</li></ul>|}
    (html c);
  State.set items [| "f"; "a" |];
  check "moved range" {|<ul><!--[-->f1<li data-key="f"></li><!--]--><li data-key="a">a</li></ul>|}
    (html c);
  dispose ()

external select_value : node -> string = "value" [@@mel.get]

let template_select_value () =
  let t =
    Private.template Private.Template.(element "select" [ fixed "value" "b" ] [ part 0 ])
  in
  let opt v = element "option" [ attr "value" v ] [ text v ] in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        runtime_instance t [| runtime_child (each_array ~key:Fun.id (fun () -> [| "a"; "b"; "c" |]) opt) |])
  in
  check "value set after options mount" "b" (select_value (query c "select"));
  dispose ()

let parser_changes () =
  let x () = text "x" in
  let cases : (string * Private.Template.shape * (unit -> client element list) * (client element list -> client element)) list =
    Private.Template.
      [
        ( "table gets a tbody",
          element "table" [] [ element "tr" [] [ element "td" [] [ part 0 ] ] ],
          (fun () -> [ x () ]),
          fun k -> Yuka.element "table" [] [ Yuka.element "tr" [] [ Yuka.element "td" [] k ] ] );
        ( "p closed by div",
          element "p" [] [ element "div" [] [ part 0 ] ],
          (fun () -> [ x () ]),
          fun k -> Yuka.element "p" [] [ Yuka.element "div" [] k ] );
        ( "template element",
          element "div" [] [ element "template" [] [ element "i" [] [ part 0 ] ] ],
          (fun () -> [ x () ]),
          fun k -> Yuka.element "div" [] [ Yuka.element "template" [] [ Yuka.element "i" [] k ] ] );
        ( "pre leading newline",
          element "pre" [] [ text "\n"; part 0; text "y" ],
          (fun () -> [ x () ]),
          fun k -> Yuka.element "pre" [] ([ Yuka.text "\n" ] @ k @ [ Yuka.text "y" ]) );
        ( "textarea leading newline",
          element "div" [] [ element "textarea" [] [ text "\nv" ]; part 0 ],
          (fun () -> [ x () ]),
          fun k -> Yuka.element "div" [] (Yuka.element "textarea" [] [ Yuka.text "\nv" ] :: k) );
        ( "body at the root",
          element "body" [] [ element "i" [] [ part 0 ] ],
          (fun () -> [ x () ]),
          fun k -> Yuka.element "body" [] [ Yuka.element "i" [] k ] );
        ( "carriage return",
          element "p" [] [ text "a\r\nb"; part 0 ],
          (fun () -> [ x () ]),
          fun k -> Yuka.element "p" [] (Yuka.text "a\r\nb" :: k) );
        ( "style text is not escaped",
          element "div" [] [ element "style" [] [ text "a > b {color:red}" ]; part 0 ],
          (fun () -> [ x () ]),
          fun k -> Yuka.element "div" [] (Yuka.element "style" [] [ Yuka.text "a > b {color:red}" ] :: k) );
      ]
  in
  let wrong = ref [] in
  let check name expected got = if expected <> got then wrong := name :: !wrong in
  List.iter
    (fun (name, shape, kids, by_hand) ->
      let t = Private.template shape in
      let expected = render_html (fun () -> by_hand (kids ())) in
      let got =
        try render_html (fun () -> runtime_instance t (Array.of_list (List.map runtime_child (kids ()))))
        with e -> "raised " ^ Printexc.to_string e
      in
      check ("parser: " ^ name) expected got;
      let t2 = Private.template shape in
      ignore (try render_html (fun () -> runtime_instance t2 (Array.of_list (List.map runtime_child (kids ())))) with _ -> "");
      check ("parser, second use: " ^ name) expected
        (try render_html (fun () -> runtime_instance t2 (Array.of_list (List.map runtime_child (kids ()))))
         with e -> "raised " ^ Printexc.to_string e))
    cases;
  Cases.check "parser: cases that differ from element" "" (String.concat ", " (List.rev !wrong));
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        runtime_instance (Private.template Private.Template.(element "style" [] [ text "a > b {color:red}" ])) [||])
  in
  check "style text content" "a > b {color:red}" (text_content (query c "style"));
  dispose ()

let capture_warnings : unit -> unit =
  [%mel.raw
    {|function () { globalThis.__warnings = []; globalThis.__console_warn = console.warn; console.warn = function (m) { globalThis.__warnings.push(m); }; }|}]

let warnings : unit -> string =
  [%mel.raw
    {|function () { console.warn = globalThis.__console_warn; return globalThis.__warnings.join("|"); }|}]

let capture_console : unit -> unit =
  [%mel.raw
    {|function () { globalThis.__console = []; globalThis.__saved_console = {}; ["log", "info", "warn", "error", "debug"].forEach(function (k) { globalThis.__saved_console[k] = console[k]; console[k] = function (m) { globalThis.__console.push(k + " " + m); }; }); }|}]

let console_calls : unit -> string =
  [%mel.raw
    {|function () { Object.assign(console, globalThis.__saved_console); return globalThis.__console.join("|"); }|}]

let console_methods () =
  capture_console ();
  Console.log "l";
  Console.info "i";
  Console.warn "w";
  Console.error "e";
  Console.debug "d";
  check "each function calls its console method" "log l|info i|warn w|error e|debug d" (console_calls ())

let each_duplicate_key () =
  let items = State.make [| ("a", "1"); ("b", "2"); ("a", "3") |] in
  let tree () = element "ul" [] [ each_array ~key:fst (fun () -> State.get items) (fun (k, v) -> li k [ text v ]) ] in
  let markup = server (tree ()) in
  check "server keeps the first" {|<ul><li data-key="a">1</li><li data-key="b">2</li></ul>|} markup;
  capture_console ();
  let c = container "" in
  let dispose = Yuka.Private.render (as_element c) tree in
  check "first render as the server" markup (html c);
  dispose ();
  check "first render logs the key" "error yuka: each_array: duplicate key a, the later item is left out" (console_calls ());
  let c = container markup in
  let a = query c "[data-key=a]" in
  capture_console ();
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  check "hydration keeps the markup" markup (html c);
  same "hydration adopts the first" a (query c "[data-key=a]");
  State.set items [| ("b", "2"); ("c", "3"); ("b", "4"); ("c", "5") |];
  check "update keeps the first" {|<ul><li data-key="b">2</li><li data-key="c">3</li></ul>|} (html c);
  check "an error for each duplicate key of each render"
    "error yuka: each_array: duplicate key a, the later item is left out|error yuka: each_array: duplicate key b, the later item is left out|error yuka: each_array: duplicate key c, the later item is left out"
    (console_calls ());
  dispose ()

let each_write_during_mount () =
  let items = State.make [| "a"; "b" |] in
  let calls = ref 0 in
  let key k = incr calls; k in
  let mount ~write =
    let c = container "" in
    let dispose =
      Yuka.Private.render (as_element c) (fun () ->
          element "ul" []
            [
              each_array ~key
                (fun () -> State.get items)
                (fun k ->
                  if write && k = "b" then State.update items (fun l -> if Array.mem "c" l then l else Array.append l [| "c" |]);
                  li k [ text k ]);
            ])
    in
    (c, dispose)
  in
  let _, dispose = mount ~write:false in
  check "a mount asks the key of each item one time" "2" (ints !calls);
  dispose ();
  let c, dispose = mount ~write:true in
  check "an item that a row adds is shown" "a,b,c" (order c);
  dispose ()

let each_key_untracked () =
  let salt = State.make "" in
  let calls = ref 0 in
  let key k = incr calls; k ^ State.get salt in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "ul" [] [ each_array ~key (fun () -> [| "a"; "b" |]) (fun k -> li k [ text k ]) ])
  in
  let before = !calls in
  State.set salt "x";
  check "a State read in the key does not run the list again" (ints before) (ints !calls);
  dispose ()

let hydrate_logged server_html tree =
  let island = create (document ()) "yuka-island" in
  set_attribute island "data-name" "Board.Island";
  append (body ()) island;
  set_html island server_html;
  capture_warnings ();
  let dispose = Yuka.Private.hydrate (as_element island) tree in
  let logged = warnings () in
  let after = html island in
  dispose ();
  (logged, after)

let mismatch_log () =
  let p children = element "p" [] children in
  let match_tree () =
    div [] [ span [ text "a" ]; p [ hole (fun () -> text "b") ]; element "i" [] [] ]
  in
  let logged, _ = hydrate_logged (server (match_tree ())) match_tree in
  check "a match logs nothing" "" logged;
  let logged, after =
    hydrate_logged "<div><b>a</b></div>" (fun () -> div [] [ span [ text "a" ] ])
  in
  check "different tag"
    "yuka: hydration mismatch in island Board.Island at div: expected <span>, found <b>"
    logged;
  check "different tag: new node, the old one stays" "<div><span>a</span><b>a</b></div>" after;
  let logged, after = hydrate_logged "<div>old</div>" (fun () -> div [] [ text "new" ]) in
  check "different text"
    {|yuka: hydration mismatch in island Board.Island at div: expected "new", found "old"|}
    logged;
  check "different text repaired" "<div>new</div>" after;
  let logged, _ = hydrate_logged "<div></div>" (fun () -> div [] [ span [] ]) in
  check "missing node"
    "yuka: hydration mismatch in island Board.Island at div: expected <span>, found nothing"
    logged;
  let logged, _ =
    hydrate_logged "<div><span></span><i></i><!--x--></div>" (fun () -> div [] [ span [] ])
  in
  check "extra nodes"
    "yuka: hydration mismatch in island Board.Island at div: expected nothing, found <i>|\
     yuka: hydration mismatch in island Board.Island at div: expected nothing, found <!--x-->"
    logged;
  let logged, _ =
    hydrate_logged "<span></span><p></p>" (fun () -> span [])
  in
  check "extra node at the root"
    "yuka: hydration mismatch in island Board.Island at root: expected nothing, found <p>"
    logged;
  let logged, _ =
    hydrate_logged "<section><div><p>x</p><p>y</p></div></section>" (fun () ->
        element "section" [] [ div [] [ p [ text "x" ]; p [ text "z" ] ] ])
  in
  check "short path"
    {|yuka: hydration mismatch in island Board.Island at section > div > p:2: expected "z", found "y"|}
    logged

let head_sheets : unit -> string =
  [%mel.raw
    {|function () {
  return Array.from(document.head.querySelectorAll("link[data-yuka-css]")).map(function (l) { return l.getAttribute("href") }).join(",")
}|}]

let clear_sheets : unit -> unit =
  [%mel.raw {|function () { delete document.__yukaSheets; document.querySelectorAll("link[data-yuka-css]").forEach(function (l) { l.remove() }) }|}]

let css_render () =
  clear_sheets ();
  let x = runtime_stylesheet "/_yuka/css/x.css" in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div [] [ use_css x (span [ text "a" ]); use_css x (span [ text "b" ]) ])
  in
  check "one link in the head" "/_yuka/css/x.css" (head_sheets ());
  check "no link in the tree" "<div><span>a</span><span>b</span></div>" (html c);
  dispose ()

let count_sheets : string -> int =
  [%mel.raw {|function (href) { return Array.from(document.querySelectorAll("link[data-yuka-css]")).filter(function (l) { return l.getAttribute("href") === href }).length }|}]

let css_present () =
  clear_sheets ();
  let x = runtime_stylesheet "/_yuka/css/x.css" and y = runtime_stylesheet "/_yuka/css/y.css" in
  let c = container {|<link rel="stylesheet" href="/_yuka/css/x.css" data-yuka-css><div id="t"></div>|} in
  let dispose =
    Yuka.Private.render (as_element (query c "#t")) (fun () -> div [] [ use_css x (span [ text "a" ]); use_css y (span [ text "b" ]) ])
  in
  check "x: the link of the server is the only one" "1" (ints (count_sheets "/_yuka/css/x.css"));
  check "y: added to the head" "/_yuka/css/y.css" (head_sheets ());
  dispose ()

let count_queries : (unit -> unit) -> int =
  [%mel.raw
    {|function (f) {
  var d = document, saved = d.querySelectorAll, n = 0;
  d.querySelectorAll = function (s) { n++; return saved.call(d, s); };
  try { f(); } finally { d.querySelectorAll = saved; }
  return n;
}|}]

let css_no_scan () =
  clear_sheets ();
  let x = runtime_stylesheet "/_yuka/css/x.css" in
  let c = container "" in
  let n =
    count_queries (fun () ->
        let dispose =
          Yuka.Private.render (as_element c) (fun () ->
              div [] (List.init 20 (fun i -> use_css x (span [ text (ints i) ]))))
        in
        dispose ())
  in
  check "the document is scanned once, not on each use" "1" (ints n)

let apply_stream : string -> string -> string -> unit =
  [%mel.raw
    {|function (fill_script, shell, chunk) {
  var code = fill_script.replace(/^<script>/, "").replace(/<\/script>$/, "");
  new Function(code)();
  document.__yukaFill = window.__yukaFill;
  var host = document.createElement("div");
  host.id = "stream";
  host.innerHTML = shell;
  document.body.appendChild(host);
  var at = chunk.indexOf("<script>");
  var t = document.createElement("div");
  t.innerHTML = chunk.slice(0, at);
  while (t.firstChild) document.body.appendChild(t.firstChild);
  var id = /__yukaFill\("([^"]*)"\)/.exec(chunk)[1];
  window.__yukaFill(id);
}|}]

let css_loading_fill () =
  clear_sheets ();
  let x = runtime_stylesheet "/_yuka/css/x.css" in
  let a, resolve, _ = Async.make () in
  let chunks = ref [] in
  let write c =
    chunks := !chunks @ [ c ];
    Async.return ()
  in
  let never _ =
    let p, _, _ = Async.make () in
    p
  in
  ignore
    (Private.stream ~sleep:never ~write (fun () ->
         div []
           [ Await.make ~async:a ~loading:(use_css x (span [ text "L" ]))
               ~children:(fun n -> use_css x (span [ text (ints n) ]))
               () ]));
  resolve 1;
  let shell = List.nth !chunks 1 and fill = List.nth !chunks 2 in
  apply_stream Private.fill_script shell fill;
  check "filled" "1" (text_content (query (body ()) "#stream"));
  check "the link survives the fill" "1" (ints (count_sheets "/_yuka/css/x.css"));
  set_html (query (body ()) "#stream") ""

let css_hydrate_rows () =
  clear_sheets ();
  let x = runtime_stylesheet "/_yuka/css/x.css" in
  let tree () =
    element "ul" [] [ each_array ~key:Fun.id (fun () -> [| "a"; "b" |]) (fun k -> use_css x (li k [ text k ])) ]
  in
  let c = container (Private.render_html (fun () -> Private.node (tree ()))) in
  let server_html = html c in
  let a = query c "[data-key=a]" in
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  check "rows adopted as printed" server_html (html c);
  same "row a" a (query c "[data-key=a]");
  check "the client adds the link" "/_yuka/css/x.css" (head_sheets ());
  dispose ()

let client_urls () =
  let url = State.make "/ok" in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div []
          [
            element "a" [ hole_attr "href" (fun () -> Some (State.get url)) ] [ text "a" ];
            element "iframe" [ attr "src" "java\tscript:alert(1)" ] [];
            element "a" [ attr "title" "javascript:x" ] [ text "b" ];
          ])
  in
  let first = html c in
  State.set url " JaVaScRiPt:alert(1)";
  let second = html c in
  State.set url "\000javascript:alert(1)";
  let third = html c in
  State.set url "https://example.com/";
  let fourth = html c in
  check "safe first" {|<div><a href="/ok">a</a><iframe src="about:blank#blocked"></iframe><a title="javascript:x">b</a></div>|} first;
  check "blocked in a hole" {|<div><a href="about:blank#blocked">a</a><iframe src="about:blank#blocked"></iframe><a title="javascript:x">b</a></div>|} second;
  check "control character" {|<div><a href="about:blank#blocked">a</a><iframe src="about:blank#blocked"></iframe><a title="javascript:x">b</a></div>|} third;
  check "safe again" {|<div><a href="https://example.com/">a</a><iframe src="about:blank#blocked"></iframe><a title="javascript:x">b</a></div>|} fourth;
  dispose ()

let style_hole_hydrates () =
  let c = State.make "red" in
  let tree () = div [] [ element "style" [] [ hole (fun () -> text ("a{color:" ^ State.get c ^ "}</style>")) ] ] in
  let box = container (server (tree ())) in
  let before = html box in
  let text_node = (child_nodes (query box "style")).(0) in
  capture_warnings ();
  let dispose = Yuka.Private.hydrate (as_element box) tree in
  check "no hydration mismatch" "" (warnings ());
  same "text node kept" text_node (child_nodes (query box "style")).(0);
  State.set c "blue";
  check "server html" {|<div><style>a{color:red}<\/style></style></div>|} before;
  check "one text node" "1" (ints (Array.length (child_nodes (query box "style"))));
  check "updated" "a{color:blue}</style>" (text_content (query box "style"));
  dispose ()

let client_script_children () =
  let box = container "" in
  match Yuka.Private.render (as_element box) (fun () -> element "script" [] [ text "a"; text "b" ]) with
  | dispose ->
      dispose ();
      raise (Cases.Failed "two texts in a script were accepted")
  | exception Invalid_argument _ -> ()

let client_url_case () =
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div []
          [
            element "a" [ attr "HREF" "javascript:alert(1)" ] [];
            element "img" [ attr "Src" "data:image/png;base64,iVBORw0KGgo=" ] [];
            element "iframe" [ runtime_url_attr "iframe" "SRC" "data:text/html,x" ] [];
          ])
  in
  check "case and data" {|<div><a href="about:blank#blocked"></a><img src="data:image/png;base64,iVBORw0KGgo="><iframe src="about:blank#blocked"></iframe></div>|} (html c);
  dispose ();
  match runtime_attr "FormAction" "/x" with
  | _ -> raise (Cases.Failed "attr_unchecked took a URL name")
  | exception Js.Exn.Error _ -> ()

let client_raw_text () =
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () -> element "style" [] [ text "a > b { color: red }" ])
  in
  check "style text node is raw" "a > b { color: red }" (text_content (query c "style"));
  dispose ()

let refused name f =
  match f () with
  | _ -> raise (Cases.Failed (name ^ ": accepted"))
  | exception Invalid_argument _ -> ()
  | exception Js.Exn.Error _ -> ()

let client_attribute_names () =
  List.iter
    (fun name ->
      refused ("attr " ^ name) (fun () -> attr name "x");
      refused ("url_attr " ^ name) (fun () -> runtime_url_attr "a" name "x");
      refused ("hole_attr " ^ name) (fun () -> hole_attr name (fun () -> None));
      refused ("attr_unchecked " ^ name) (fun () -> runtime_attr name "x");
      refused ("hole_attr_unchecked " ^ name) (fun () -> runtime_hole_attr name (fun () -> None)))
    [ "href\t"; "href "; "x onclick=alert(1)"; ""; "a\"b"; "a/b"; "a=b"; "a<b"; "a>b"; "a'b"; "a\x01b"; "a\x7fb" ]

let client_srcdoc () =
  let v = State.make "<script>alert(1)</script>" in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div []
          [
            element "iframe" [ attr "srcdoc" "<script>alert(1)</script>" ] [];
            element "IFRAME" [ hole_attr "SrcDoc" (fun () -> Some (State.get v)) ] [];
          ])
  in
  check "srcdoc is empty" {|<div><iframe srcdoc=""></iframe><iframe srcdoc=""></iframe></div>|} (html c);
  State.set v "<b>";
  check "still empty" {|<div><iframe srcdoc=""></iframe><iframe srcdoc=""></iframe></div>|} (html c);
  dispose ();
  refused "srcdoc unchecked" (fun () -> runtime_attr "srcdoc" "x")

let client_script_src () =
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div []
          [
            element "script" [ runtime_url_attr "script" "src" "data:text/javascript,alert(1)" ] [];
            element "svg" []
              [
                element "script" [ runtime_url_attr "script" "href" "data:text/javascript,alert(1)" ] [];
                element "script" [ runtime_url_attr "script" "xlink:href" "javascript:alert(1)" ] [];
              ];
          ])
  in
  check "script sources" {|<div><script src="about:blank#blocked"></script><svg><script href="about:blank#blocked"></script><script xlink:href="about:blank#blocked"></script></svg></div>|} (html c);
  dispose ()

let client_animation_names () =
  let matrix = "0.33 0.33 0.33 0 0 0.33 0.33 0.33 0 0 0.33 0.33 0.33 0 0 0 0 0 1 0" in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "svg" []
          [
            element "feColorMatrix" [ runtime_attr "values" matrix ] [];
            element "feColorMatrix" [ attr "values" matrix ] [];
            element "p" [ runtime_hole_attr "to" (fun () -> Some "a") ] [];
            element "animate" [ runtime_url_attr "animate" "values" "javascript:alert(1)" ] [];
            element "set" [ attr "to" "javascript:alert(1)" ] [];
          ])
  in
  check "values outside animations"
    (Printf.sprintf {|<svg><feColorMatrix values="%s"></feColorMatrix><feColorMatrix values="%s"></feColorMatrix><p to="a"></p><animate values="about:blank#blocked"></animate><set to="about:blank#blocked"></set></svg>|} matrix matrix)
    (html c);
  dispose ()

let client_hand_written_template () =
  let t = Private.template Private.Template.(element "a" [ fixed "href" "javascript:alert(1)"; fixed "title" "javascript:x" ] []) in
  check "client-only render" {|<a href="about:blank#blocked" title="javascript:x"></a>|}
    (render_html (fun () -> runtime_instance t [||]));
  let t = Private.template Private.Template.(element "iframe" [ fixed "SRCDOC" "<script>alert(1)</script>" ] []) in
  check "srcdoc" {|<iframe srcdoc=""></iframe>|} (render_html (fun () -> runtime_instance t [||]));
  refused "a bad name" (fun () -> Private.template Private.Template.(element "a" [ fixed "x onclick=alert(1)" "" ] []))

let define_user_card : unit -> unit =
  [%mel.raw
    {|function () {
  if (window.customElements.get("user-card")) return;
  window.customElements.define("user-card", class extends window.HTMLElement {
    set user(v) { this._user = v; this.setAttribute("data-user", v.name); }
    get user() { return this._user; }
    pick(bubbles) {
      this.dispatchEvent(new window.CustomEvent("card-select", { bubbles: bubbles, detail: { id: 7 } }));
    }
  });
}|}]

external get_by_id : node -> string -> node = "getElementById" [@@mel.send]
external set_user : node -> < name : string > Js.t -> unit = "user" [@@mel.set]
external pick : node -> bool -> unit = "pick" [@@mel.send]
external detail : Event.t -> < id : int > Js.t = "detail" [@@mel.get]

let custom_element () =
  define_user_card ();
  let label = State.make "Ada" and picked = State.make 0 in
  let tree () =
    Effect.after (fun () ->
        set_user (get_by_id (document ()) "card") [%mel.obj { name = State.get label }]);
    element "user-card"
      [ attr "id" "card";
        hole_attr "label" (fun () -> Some (State.get label));
        on "card-select" (fun e -> State.set picked (detail e)##id) ]
      [ hole (fun () -> text (ints (State.get picked))) ]
  in
  let c = container (Private.render_html (fun () -> Private.node (tree ()))) in
  let card = query c "user-card" in
  check "server attribute" "Ada" (Option.value ~default:"" (get_attribute card "label"));
  check "no property before hydration" "" (Option.value ~default:"" (get_attribute card "data-user"));
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  same "element kept" card (query c "user-card");
  check "property set" "Ada" (Option.value ~default:"" (get_attribute card "data-user"));
  pick card true;
  check "custom event detail" "7" (ints (State.peek picked));
  check "text after the event" "7" (text_content card);
  State.set label "Grace";
  check "attribute follows the state" "Grace" (Option.value ~default:"" (get_attribute card "label"));
  check "property follows the state" "Grace" (Option.value ~default:"" (get_attribute card "data-user"));
  State.set picked 0;
  pick card false;
  check "a custom event that does not bubble does not reach the handler" "0" (ints (State.peek picked));
  dispose ()

let custom_element_on_element () =
  define_user_card ();
  let log = ref [] in
  let add s = log := s :: !log in
  let logged () = String.concat "," (List.rev !log) in
  let stop = ref false in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div
          [ on "card-select" (fun _ -> add "outer") ]
          [ element "user-card"
              [ on_element "card-select" (fun e ->
                    add (ints (detail e)##id);
                    if !stop then Event.stop_propagation e) ]
              [] ])
  in
  let card = query c "user-card" in
  pick card false;
  check "a custom event that does not bubble reaches on_element" "7" (logged ());
  log := [];
  pick card true;
  check "a bubbling event runs the element handler, then the outer one" "7,outer" (logged ());
  log := [];
  stop := true;
  pick card true;
  check "stop_propagation in the element handler stops the outer one" "7" (logged ());
  log := [];
  dispose ();
  pick card false;
  check "no handler after dispose" "" (logged ())

let client_tag_names () =
  List.iter
    (fun tag ->
      refused ("render " ^ tag) (fun () -> render_html (fun () -> element tag [] []));
      refused ("render in svg " ^ tag) (fun () -> render_html (fun () -> element "svg" [] [ element tag [] [] ]));
      refused ("Private.template " ^ tag) (fun () -> Private.template Private.Template.(element "div" [] [ element tag [] [] ])))
    [ "img src=x onerror=alert(1)"; "x><script>alert(1)</script"; "svg\x0c"; "" ];
  check "valid tags" {|<my-widget-2></my-widget-2>|} (render_html (fun () -> element "my-widget-2" [] []))

let client_event_names () =
  List.iter
    (fun name ->
      refused ("attr " ^ name) (fun () -> attr name "alert(1)");
      refused ("url_attr " ^ name) (fun () -> runtime_url_attr "img" name "alert(1)");
      refused ("hole_attr " ^ name) (fun () -> hole_attr name (fun () -> None));
      refused ("url_hole_attr " ^ name) (fun () -> runtime_url_hole_attr "img" name (fun () -> None));
      refused ("attr_unchecked " ^ name) (fun () -> runtime_attr name "alert(1)");
      refused ("hole_attr_unchecked " ^ name) (fun () -> runtime_hole_attr name (fun () -> None)))
    [ "onfocus"; "onerror"; "ONCLICK"; "onbegin" ]

let client_base_href () =
  let v = State.make "https://evil.example/" in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div []
          [
            element "base" [ runtime_url_attr "base" "href" "https://evil.example/" ] [];
            element "base" [ runtime_url_hole_attr "base" "HREF" (fun () -> Some (State.get v)) ] [];
          ])
  in
  check "base href is empty" {|<div><base href=""><base href=""></div>|} (html c);
  State.set v "/x/";
  check "still empty" {|<div><base href=""><base href=""></div>|} (html c);
  dispose ();
  check "a hand-written template" {|<base href="">|}
    (render_html (fun () -> runtime_instance (Private.template Private.Template.(element "base" [ fixed "href" "/app/" ] [])) [||]))

let client_sink_urls () =
  let v = State.make "https://evil.example/" in
  let t = Private.template Private.Template.(element "iframe" [ part_attr 0 ] []) in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        div []
          [
            element "base" [ hole_attr "href" (fun () -> Some (State.get v)) ] [];
            element "iframe" [ attr "src" "data:text/html,<script>alert(1)</script>" ] [];
            element "script" [ attr "src" "data:text/javascript,alert(1)" ] [];
            element "img" [ attr "src" "data:image/png;base64,iVBORw0KGgo=" ] [];
            element "a" [ attr "href" "data:text/html,x" ] [];
            runtime_instance t [| runtime_attribute (attr "src" "data:text/html,x") |];
          ])
  in
  let expected =
    {|<div><base href=""><iframe src="about:blank#blocked"></iframe><script src="about:blank#blocked"></script><img src="data:image/png;base64,iVBORw0KGgo="><a href="about:blank#blocked"></a><iframe src="about:blank#blocked"></iframe></div>|}
  in
  check "the element decides" expected (html c);
  State.set v "/x/";
  check "base href stays empty" expected (html c);
  dispose ()

let client_raw_text_namespaces () =
  List.iter
    (fun (name, tree) ->
      refused name (fun () -> render_html tree);
      refused ("server: " ^ name) (fun () -> server (tree ())))
    [
      ("two texts in svg > style", fun () -> element "svg" [] [ element "style" [] [ text "a"; text "b" ] ]);
      ("an element in math > script", fun () -> element "math" [] [ element "script" [] [ element "b" [] [] ] ]);
      ("two texts in SCRIPT", fun () -> element "SCRIPT" [] [ text "a"; text "b" ]);
    ]

let present : node -> bool = [%mel.raw "function (n) { return n != null }"]
let by_id : string -> node = [%mel.raw "function (id) { return document.getElementById(id) }"]
let span_text c = if present (query c "span") then text_content (query c "span") else "none"

let after_sees_dom () =
  let count = State.make 0 and seen = ref [] in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        Effect.after (fun () ->
            ignore (State.get count);
            seen := span_text c :: !seen);
        let double = State.memo (fun () -> State.get count * 2) in
        span [ hole (fun () -> text (ints (State.get double))) ])
  in
  State.set count 5;
  check "an after effect reads the DOM of the same change" "0 10"
    (String.concat " " (List.rev !seen));
  dispose ()

let after_finds_own_element () =
  let show = State.make false and items = State.make [||] and seen = ref [] in
  let probe id = Effect.after (fun () -> seen := (id ^ "=" ^ string_of_bool (present (by_id id))) :: !seen) in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        probe "after-root";
        element "div" [ attr "id" "after-root" ]
          [ hole (fun () ->
                if State.get show then begin
                  probe "after-hole";
                  element "p" [ attr "id" "after-hole" ] []
                end
                else empty);
            element "ul" []
              [ each_array ~key:Fun.id (fun () -> State.get items) (fun id ->
                    probe id;
                    element "li" [ attr "id" id ] []) ] ])
  in
  check "render: the first run finds the element" "after-root=true" (String.concat " " (List.rev !seen));
  State.set show true;
  State.set items [| "after-row" |];
  check "a hole and a new row: the first run finds the element"
    "after-root=true after-hole=true after-row=true" (String.concat " " (List.rev !seen));
  dispose ()

let on_change_sees_dom () =
  let count = State.make 0 and seen = ref [] in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        Effect.on_change count (fun ~prev ~next ->
            seen := Printf.sprintf "%d->%d:%s" prev next (span_text c) :: !seen);
        let double = State.memo (fun () -> State.get count * 2) in
        span [ hole (fun () -> text (ints (State.get double))) ])
  in
  check "not called for the first value" "" (String.concat " " !seen);
  State.set count 5;
  check "called with the new DOM" "0->5:10" (String.concat " " !seen);
  dispose ()

let after_in_handler () =
  let count = State.make 0 and seen = ref "" in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        let double = State.memo (fun () -> State.get count * 2) in
        div []
          [ span [ hole (fun () -> text (ints (State.get double))) ];
            element "button"
              [ on "click" (fun _ ->
                    State.set count 1;
                    Effect.after (fun () -> seen := span_text c)) ]
              [] ])
  in
  click (query c "button");
  check "an after effect created in a handler runs after its update" "2" !seen;
  dispose ()

let stub_frames : unit -> unit =
  [%mel.raw
    {|function () {
  const w = document.defaultView;
  globalThis.__frames = new Map(); globalThis.__frame_id = 0;
  w.requestAnimationFrame = function (f) { const id = ++globalThis.__frame_id; globalThis.__frames.set(id, f); return id; };
  w.cancelAnimationFrame = function (id) { globalThis.__frames.delete(id); };
}|}]

let run_frame : float -> unit =
  [%mel.raw
    {|function (time) {
  const due = [...globalThis.__frames.values()];
  globalThis.__frames.clear();
  for (const f of due) f(time);
}|}]

let pending_frames : unit -> int = [%mel.raw "function () { return globalThis.__frames.size }"]

let frames_batched_until_dispose () =
  stub_frames ();
  let a = State.make 0. and b = State.make 0. and runs = ref 0 and times = ref [] in
  let (), stop =
    with_owner (fun () ->
        Effect.after (fun () ->
            ignore (State.get a +. State.get b);
            incr runs);
        Browser.on_frame (fun time ->
            times := time :: !times;
            State.set a time;
            State.set b time))
  in
  run_frame 16.;
  run_frame 32.;
  check "a handler for each frame, with its time" "32 16" (String.concat " " (List.map (fun time -> ints (int_of_float time)) !times));
  check "one effect run for two writes in a frame" "3" (ints !runs);
  stop ();
  check "no frame requested after dispose" "0" (ints (pending_frames ()));
  run_frame 48.;
  check "no call after dispose" "2" (ints (List.length !times))

let now_and_count_elements () =
  let first = Browser.now () in
  let second = Browser.now () in
  check "now does not go back" "true" (string_of_bool (first >= 0. && second >= first));
  let c = container {|<p class="yuka-count"><span></span><span></span><b></b></p>|} in
  check "count_elements counts the matches in the document" "2" (ints (Browser.count_elements ".yuka-count span"));
  set_html c ""

let document_title : unit -> string = [%mel.raw "function () { return document.title }"]
let set_document_title : string -> unit = [%mel.raw "function (t) { document.title = t }"]

let title_until_dispose () =
  set_document_title "page";
  let unread = State.make 0 in
  let (), stop = with_owner (fun () -> Browser.title (fun () -> ints (State.get unread) ^ " unread")) in
  check "the first run sets the title" "0 unread" (document_title ());
  State.set unread 3;
  check "a State change sets the title" "3 unread" (document_title ());
  stop ();
  check "dispose gives back the title before the first set" "page" (document_title ());
  State.set unread 4;
  check "no set after dispose" "page" (document_title ());
  let (), stop = with_owner (fun () -> Browser.title (fun () -> ints (State.get unread) ^ " unread")) in
  check "a second island sets the title" "4 unread" (document_title ());
  set_document_title "next page";
  stop ();
  check "dispose keeps a title that another writer set" "next page" (document_title ());
  let (), stop = with_owner (fun () -> Browser.title (fun () -> "  In   box ")) in
  check "the browser collapses spaces" "In box" (document_title ());
  stop ();
  check "dispose gives back the title after one with spaces" "next page" (document_title ())

let cookies () : string = [%mel.raw "document.cookie"]

let set_cookie () =
  let written = Browser.set_cookie "yuka_test" {js|a b;c=d/é|js} in
  check "a cookie is written" "ok" (match written with Ok () -> "ok" | Error e -> e);
  check "the value is percent-encoded" "true"
    (string_of_bool (Cases.contains (cookies ()) "yuka_test=a%20b%3Bc%3Dd%2F%C3%A9"));
  ignore (Browser.set_cookie "yuka_test" ({js|é€😀|js} ^ "!'()*"));
  check "a JS string value is encoded as UTF-8, with !'()* encoded" "true"
    (string_of_bool (Cases.contains (cookies ()) "yuka_test=%C3%A9%E2%82%AC%F0%9F%98%80%21%27%28%29%2A"));
  ignore (Browser.set_cookie ~max_age:0 "yuka_test" "");
  check "max_age 0 removes it" "false" (string_of_bool (Cases.contains (cookies ()) "yuka_test="));
  let refused = function Ok () -> "written" | Error _ -> "refused" in
  check "a name with a space is refused" "refused" (refused (Browser.set_cookie "a b" "x"));
  check "a name with = is refused" "refused" (refused (Browser.set_cookie "a=b" "x"));
  check "an empty name is refused" "refused" (refused (Browser.set_cookie "" "x"));
  check "a path with ; is refused" "refused" (refused (Browser.set_cookie ~path:"/;Domain=evil" "n" "x"));
  check "a relative path is refused" "refused" (refused (Browser.set_cookie ~path:"x" "n" "x"));
  let lone_surrogate : string = [%mel.raw {|"x\uD800"|}] in
  check "a value with a lone surrogate is refused" "refused" (refused (Browser.set_cookie "lone" lone_surrogate));
  check "nothing was written for the lone surrogate" "false" (string_of_bool (Cases.contains (cookies ()) "lone="));
  check "nothing was written by a refused call" "false" (string_of_bool (Cases.contains (cookies ()) "n=x"))

let property_json : node -> string -> string =
  [%mel.raw {|function (el, name) { const v = el[name]; return v === undefined ? "undefined" : (typeof v) + " " + JSON.stringify(v) }|}]

let user_codec =
  Codec.make
    ~encode:(fun (name, id) -> `Assoc [ ("name", `String name); ("id", `Int id) ])
    ~decode:(fun _ -> Error "unused")

let user_card user =
  element "user-card" [ attr "label" "card"; prop "user" user_codec (fun () -> State.get user) ] []

let property_render () =
  let user = State.make ("Ada", 1) in
  let c = container "" in
  let dispose = Yuka.Private.render (as_element c) (fun () -> div [] [ user_card user ]) in
  let card = query c "user-card" in
  check "set on mount" {|object {"name":"Ada","id":1}|} (property_json card "user");
  check "no attribute" "none" (Option.value (get_attribute card "user") ~default:"none");
  check "html" {|<div><user-card label="card"></user-card></div>|} (html c);
  State.set user ("Grace", 2);
  check "follows the State" {|object {"name":"Grace","id":2}|} (property_json card "user");
  dispose ();
  State.set user ("Linus", 3);
  check "stops after dispose" {|object {"name":"Grace","id":2}|} (property_json card "user")

let property_hydrate () =
  let user = State.make ("Ada", 1) in
  let count = State.make 1 in
  let tree () =
    div []
      [
        user_card user;
        element "x-count" [ prop "count" Codec.int (fun () -> State.get count) ] [];
      ]
  in
  let server_html = {|<div><user-card label="card"></user-card><x-count></x-count></div>|} in
  let c = container server_html in
  let card = query c "user-card" in
  check "no property before hydrate" "undefined" (property_json card "user");
  let dispose = Yuka.Private.hydrate (as_element c) tree in
  same "card adopted" card (query c "user-card");
  check "set on hydrate" {|object {"name":"Ada","id":1}|} (property_json card "user");
  check "a number" "number 1" (property_json (query c "x-count") "count");
  check "html unchanged" server_html (html c);
  State.set user ("Grace", 2);
  State.set count 5;
  check "follows the State" {|object {"name":"Grace","id":2}|} (property_json card "user");
  check "number follows" "number 5" (property_json (query c "x-count") "count");
  dispose ()

let property_after_other_hydrate () =
  let shown = State.make false in
  let a = container "" in
  let dispose_a =
    Yuka.Private.hydrate (as_element a) (fun () ->
        div []
          [ hole (fun () -> if State.get shown then element "x-late" [ prop "n" Codec.int (fun () -> 7) ] [] else empty) ])
  in
  let b = container (server (div [] [ text "b" ])) in
  let dispose_b = Yuka.Private.hydrate (as_element b) (fun () -> div [] [ text "b" ]) in
  State.set shown true;
  check "set in a hole after another hydrate" "number 7" (property_json (query a "x-late") "n");
  dispose_a ();
  dispose_b ()

let property_before_hydrate () =
  let c = container "<div><x-early></x-early></div>" in
  let count = State.make 1 in
  let node = div [] [ element "x-early" [ prop "n" Codec.int (fun () -> State.get count) ] [] ] in
  let dispose = Yuka.Private.hydrate (as_element c) (fun () -> node) in
  let early = query c "x-early" in
  check "set on hydrate" "number 1" (property_json early "n");
  State.set count 2;
  check "follows the State" "number 2" (property_json early "n");
  dispose ()

let property_names () =
  let invalid f = match f () with _ -> "ran" | exception Invalid_argument _ -> "invalid" in
  check "innerHTML" "invalid" (invalid (fun () -> prop "innerHTML" Codec.string (fun () -> "")));
  check "outerhtml" "invalid" (invalid (fun () -> prop "outerhtml" Codec.string (fun () -> "")));
  check "on name" "invalid" (invalid (fun () -> prop "onclick" Codec.string (fun () -> "")));
  check "empty" "invalid" (invalid (fun () -> prop "" Codec.string (fun () -> "")));
  let mount tag name =
    let c = container "" in
    invalid (fun () ->
        let dispose =
          Yuka.Private.render (as_element c) (fun () -> element tag [ prop name Codec.string (fun () -> "javascript:x") ] [])
        in
        dispose ())
  in
  check "href of a" "invalid" (mount "a" "href");
  check "src of img" "invalid" (mount "img" "src");
  check "srcdoc of iframe" "invalid" (mount "iframe" "srcdoc");
  check "data of a custom element" "ran" (mount "x-chart" "data");
  check "title of a" "ran" (mount "a" "title")

let stub_view_transition : unit -> unit =
  [%mel.raw
    {|function () {
  const t = globalThis.__viewTransitions = [];
  document.startViewTransition = function (cb) {
    t.push(cb);
    return { ready: Promise.reject(new Error("skipped")), finished: Promise.resolve() };
  };
}|}]

let remove_view_transition : unit -> unit =
  [%mel.raw "function () { delete document.startViewTransition; delete globalThis.__viewTransitions }"]

let view_transitions : unit -> int = [%mel.raw "function () { return globalThis.__viewTransitions.length }"]
let run_view_transition : int -> unit = [%mel.raw "function (i) { globalThis.__viewTransitions[i]() }"]

let sortable () =
  let items = State.make [ "c"; "a"; "b" ] in
  let c = container "" in
  let dispose =
    Yuka.Private.render (as_element c) (fun () ->
        element "ul" []
          [
            each_array ~key:Fun.id
              (fun () -> Array.of_list (State.get items))
              (fun id -> element "li" [ attr "style" (view_transition_name ("row-" ^ id)) ] [ text id ]);
          ])
  in
  (items, c, dispose)

let view_transition_sort () =
  stub_view_transition ();
  let items, c, dispose = sortable () in
  let a = query c "li:nth-child(2)" in
  view_transition (fun () -> State.update items (List.sort String.compare));
  check "one transition starts" "1" (ints (view_transitions ()));
  check "the page waits for the transition" "c,a,b" (order c);
  run_view_transition 0;
  check "the transition sorts the list" "a,b,c" (order c);
  check "row a keeps its name" "view-transition-name:row-a"
    (Option.value ~default:"" (get_attribute (query c "li") "style"));
  same "row a keeps its node" a (query c "li");
  remove_view_transition ();
  dispose ()

let view_transition_fallback () =
  let items, c, dispose = sortable () in
  let runs = ref 0 in
  let _, stop =
    Yuka.with_owner (fun () ->
        Effect.after (fun () ->
            ignore (State.get items);
            incr runs))
  in
  view_transition (fun () ->
      State.set items [ "b"; "a"; "c" ];
      State.update items (List.sort String.compare));
  check "the update applies at once" "a,b,c" (order c);
  check "the writes run the effect one time" "2" (ints !runs);
  stop ();
  dispose ()

let read_cookie () =
  let fake : string -> unit = [%mel.raw {|function (text) { Object.defineProperty(document, "cookie", { configurable: true, get: function () { return text } }) }|}] in
  let restore : unit -> unit = [%mel.raw {|function () { delete document.cookie }|}] in
  let read text =
    fake text;
    let value = Browser.cookie "k" in
    restore ();
    Option.value value ~default:"none"
  in
  check "decoded" "a b" (read "j=1; k=a%20b");
  check "the first cookie of the name" "1" (read "k=1; k=2");
  check "a first cookie that does not decode" "none" (read "k=%; k=valid");
  check "no cookie" "none" (read "j=1")

let all =
  [
    ("property: set on render, follows the State", property_render);
    ("property: set on hydrate", property_hydrate);
    ("property: set in a hole after another island hydrates", property_after_other_hydrate);
    ("property: a node built before hydrate", property_before_hydrate);
    ("property: refused names", property_names);
    ("Browser.set_cookie", set_cookie);
    ("view_transition: a sort runs in the transition", view_transition_sort);
    ("view_transition: without the API, a batch at once", view_transition_fallback);
    ("Browser.cookie", read_cookie);
    ("handlers run in a batch", handler_batched);
    ("after: reads the DOM of the same change", after_sees_dom);
    ("after: the first run finds the element", after_finds_own_element);
    ("on_change: sees the DOM", on_change_sees_dom);
    ("after: created in a handler", after_in_handler);
    ("container by id", container_by_id);
    ("focus after the update of a handler", focus_after_update);
    ("window handlers run in a batch", on_window_batched);
    ("frame handlers run in a batch until dispose", frames_batched_until_dispose);
    ("now and count_elements", now_and_count_elements);
    ("Browser.title sets the title until dispose", title_until_dispose);
    ("client: attribute names are refused", client_attribute_names);
    ("client: srcdoc is empty", client_srcdoc);
    ("client: script src and href", client_script_src);
    ("client: values, to, from and by outside animations", client_animation_names);
    ("client: hand-written templates are checked", client_hand_written_template);
    ("client: script and style take one text in every namespace", client_raw_text_namespaces);
    ("client: tag names are refused", client_tag_names);
    ("custom element: attribute, property and custom event", custom_element);
    ("custom element: on_element receives an event that does not bubble", custom_element_on_element);
    ("client: event handler names are refused", client_event_names);
    ("client: base href is empty", client_base_href);
    ("client: URL checks with the element known at the sink", client_sink_urls);
    ("client: URL attributes are checked", client_urls);
    ("client: style text", client_raw_text);
    ("client: URL names in any case; data: kept on images", client_url_case);
    ("client: a style hole hydrates as one text node and updates", style_hole_hydrates);
    ("client: script takes one text or one hole", client_script_children);
    ("dom hydration mismatch log", mismatch_log);
    ("Console calls the console method of its name", console_methods);
    ("each keeps the first item of a duplicate key", each_duplicate_key);
    ("each shows an item that a row adds in its mount", each_write_during_mount);
    ("each does not track a State read in the key", each_key_untracked);
    ("dom template select value", template_select_value);
    ("dom template parser changes", parser_changes);
    ("dom create", create_tree);
    ("dom hydrate adopts nodes", hydrate_adopts);
    ("dom click after hydrate", hydrate_then_click);
    ("dom click after render", render_then_click);
    ("dom handler removed after dispose", handler_removed_after_dispose);
    ("dom hydrate again after dispose", hydrate_again_after_dispose);
    ("dom two handlers in order", two_handlers_in_order);
    ("dom old handler removed on hole rerun", old_handler_removed_on_hole_rerun);
    ("dom handler in a hole that reads nothing is dead after dispose", handler_in_static_hole_dead_after_dispose);
    ("dom direct handler", direct_handler);
    ("dom each item reads are untracked", each_item_reads_untracked);
    ("dom a hole does not track the reads of a cleanup", cleanup_reads_untracked);
    ("dom text hole in place", text_hole_in_place);
    ("dom hole swaps element", hole_swaps_element);
    ("dom nested hole disposed", nested_hole_disposed);
    ("dom dynamic attributes", dynamic_attributes);
    ("dom State.List keeps hydrated rows on edits and moves", keyed_state);
    ("dom keyed list", keyed_list);
    ("dom each compares items by identity", each_identity_default);
    ("dom keyed list shuffle", keyed_list_shuffle);
    ("dom each source mutated in place", each_source_mutated_in_place);
    ("dom adjacent and empty texts hydrate", adjacent_texts_hydrate);
    ("dom hydrate server output", hydrate_server_output);
    ("css: two uses add one link", css_render);
    ("css: a link already in the document is kept", css_present);
    ("css: hydrate rows that use a sheet", css_hydrate_rows);
    ("css: a link of a loading part survives the fill", css_loading_fill);
    ("css: uses do not scan the document", css_no_scan);
    ("dom await swaps", await_swaps);
    ("dom await fails", await_fails);
    ("dom await hydrates settled", await_hydrates_settled);
    ("dom await hydrates pending", await_hydrates_pending_then_settles);
    ("dom stop propagation and target tag", stop_propagation_and_tag);
    ("dom modifier keys", modifiers);
    ("dom CustomEvent detail through a codec", custom_event_detail);
    ("dom browser functions", browser_functions);
    ("dom textarea hydrate", textarea_hydrate);
    ("hydrate keeps what the user changed and the State learns it", hydrate_keeps_user_input);
    ("hydrate fires only the checked radio", hydrate_untouched_radio);
    ("dom select hydrate", select_hydrate);
    ("dom checked property", checked_property);
    ("dom selected property", selected_property);
    ("dom template same output", template_same_output);
    ("dom template works", template_works);
    ("dom template cached", template_cached);
    ("dom template hydrate walks node", template_in_hydrate);
    ("dom template with a slot", template_with_slot);
    ("dom template timing", template_timing);
    ("dom template clone same dom", template_clone_same_dom);
    ("dom svg template", svg_template);
    ("dom only child hole hydrates without markers", only_child_hole_hydrates);
    ("dom list clear disposes every row", list_clear_disposes);
    ("dom row root removed in one call", row_root_removed_in_one_call);
    ("dom svg render", svg_render);
    ("dom svg hole", svg_hole);
    ("dom svg hydrate", svg_hydrate);
    ("dom render root then unmount", render_root_then_unmount);
    ("dom render needs islands or root", render_needs_islands_or_root);
  ]
