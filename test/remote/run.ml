open Yuka
module Server = Yuka.Server

let contains text part =
  let n = String.length part in
  let rec at i = i + n <= String.length text && (String.sub text i n = part || at (i + 1)) in
  at 0

let index text part =
  let n = String.length part in
  let rec at i =
    if i + n > String.length text then -1 else if String.sub text i n = part then i else at (i + 1)
  in
  at 0

let show (s : string Status.t) =
  match s with
  | Status.Idle -> "idle"
  | Status.Loading None -> "loading"
  | Status.Loading (Some d) -> "loading " ^ d
  | Status.Ready { data; _ } -> "ready " ^ data
  | Status.Failed { error; last } ->
      "failed " ^ Status.error_to_string error
      ^ match last with Some d -> " last " ^ d | None -> ""

let check_status msg expected r = Alcotest.(check string) msg expected (show (State.get (Remote.state r)))
let logged = ref []
let () = Yuka.Server.set_default_log (fun _ m -> logged := m :: !logged)

let gates : (string * (string Async.t * (string -> unit) * (string -> unit))) list ref = ref []
let calls = ref []

let gated = Action.query ~name:"gated" ~input:Codec.string ~output:Codec.string
let shown = Action.query ~name:"shown" ~input:Codec.string ~output:Codec.string

let () =
  let gate _ input =
    calls := input :: !calls;
    let ((a, _, _) as g) = Async.make () in
    gates := !gates @ [ (input, g) ];
    a
  in
  Server.Action.implement gated gate;
  Server.Action.implement shown gate

let settle i v =
  let _, (_, resolve, _) = List.nth !gates i in
  resolve v

let settle_input input v =
  let _, (_, resolve, _) = List.find (fun (i, _) -> String.equal i input) (List.rev !gates) in
  resolve v

let fail i m =
  let _, (_, _, failure) = List.nth !gates i in
  failure m

let gate_of input =
  let rec go i = function [] -> raise Not_found | (k, _) :: _ when k = input -> i | _ :: t -> go (i + 1) t in
  go 0 !gates

(* Settles the requests still in flight, so a later test does not join one. *)
let settle_rest () =
  List.iter (fun (_, (a, resolve, _)) -> match Async.status a with Async.Pending -> resolve "rest" | _ -> ()) !gates

let calls_of input = List.length (List.filter (String.equal input) !calls)

let reset () =
  gates := [];
  calls := [];
  logged := []

let echo = Action.query ~name:"echo" ~input:Codec.string ~output:Codec.string
let rejecting = Action.query ~name:"rejecting" ~input:Codec.int ~output:Codec.string
let broken = Action.query ~name:"broken" ~input:Codec.int ~output:Codec.string
let counted = ref 0

let () =
  Server.Action.implement echo (fun _ s -> Async.return ("echo " ^ s));
  Server.Action.implement rejecting (fun _ _ ->
      incr counted;
      Server.Action.reject "no way");
  Server.Action.implement broken (fun _ _ ->
      incr counted;
      failwith "secret detail")

let in_owner f = Yuka.with_owner f

let transport =
  [
    ( "server status mapping: reject, bad input, raise, unknown",
      fun () ->
        reset ();
        let r, _ = in_owner (fun () -> Remote.make ~retry:Remote.no_retry rejecting (fun () -> 1)) in
        check_status "reject" "failed no way" r;
        let r, _ = in_owner (fun () -> Remote.make ~retry:Remote.no_retry broken (fun () -> 1)) in
        check_status "raise" "failed server error" r;
        Alcotest.(check bool) "logged" true (List.exists (fun m -> contains m "secret detail") !logged);
        let unknown = Action.query ~name:"nobody" ~input:Codec.int ~output:Codec.string in
        let r, _ = in_owner (fun () -> Remote.make unknown (fun () -> 1)) in
        check_status "unknown" "failed not found" r;
        let wrong = Action.query ~name:"echo" ~input:Codec.int ~output:Codec.string in
        let r, _ = in_owner (fun () -> Remote.make wrong (fun () -> 1)) in
        Alcotest.(check bool) "bad input" true (contains (show (State.get (Remote.state r))) "failed invalid input") );
    ( "a key change sends a new call and the old answer is dropped",
      fun () ->
        reset ();
        let input = State.make "a" in
        let r, _ = in_owner (fun () -> Remote.make gated (fun () -> State.get input)) in
        check_status "first" "loading" r;
        State.set input "b";
        Alcotest.(check (list string)) "two calls" [ "b"; "a" ] !calls;
        settle 1 "B";
        check_status "new answer" "ready B" r;
        settle 0 "A";
        check_status "old answer dropped" "ready B" r );
    ( "the same JSON key sends no new call",
      fun () ->
        reset ();
        let input = State.make (String.make 1 'x') in
        let r, _ = in_owner (fun () -> Remote.make gated (fun () -> State.get input)) in
        State.set input (String.make 1 'x');
        Alcotest.(check int) "one call" 1 (List.length !calls);
        settle 0 "X";
        check_status "ready" "ready X" r );
    ( "enabled false is Idle and true sends",
      fun () ->
        reset ();
        let on = State.make false in
        let r, _ = in_owner (fun () -> Remote.make ~enabled:(fun () -> State.get on) echo (fun () -> "e")) in
        check_status "idle" "idle" r;
        State.set on true;
        check_status "ready" "ready echo e" r );
    ( "invalidate refetches mounted uses only",
      fun () ->
        reset ();
        let a, _ = in_owner (fun () -> Remote.make gated (fun () -> "a")) in
        let b, _ = in_owner (fun () -> Remote.make gated (fun () -> "b")) in
        let _, dispose = in_owner (fun () -> Remote.make gated (fun () -> "c")) in
        dispose ();
        settle 0 "A";
        settle 1 "B";
        let before = List.length !calls in
        Remote.invalidate gated;
        let added = List.filteri (fun i _ -> i < List.length !calls - before) !calls in
        Alcotest.(check bool) "a and b again" true (List.mem "a" added && List.mem "b" added);
        Alcotest.(check bool) "not the disposed c" false (List.mem "c" added);
        check_status "a keeps its data while loading" "loading A" a;
        check_status "b" "loading B" b;
        settle_rest () );
    ( "invalidate sends one call per key for the uses on it",
      fun () ->
        reset ();
        let a, dispose_a = in_owner (fun () -> Remote.make gated (fun () -> "k1")) in
        let b, _ = in_owner (fun () -> Remote.make gated (fun () -> "k1")) in
        let c, _ = in_owner (fun () -> Remote.make gated (fun () -> "other1")) in
        settle (gate_of "k1") "A0";
        settle (gate_of "other1") "C0";
        reset ();
        Remote.invalidate gated;
        Alcotest.(check int) "one call for the shared key" 1 (calls_of "k1");
        Alcotest.(check int) "one call for the other key" 1 (calls_of "other1");
        check_status "a loading" "loading A0" a;
        check_status "b loading" "loading A0" b;
        dispose_a ();
        settle (gate_of "k1") "K1";
        settle (gate_of "other1") "O1";
        check_status "a disposed keeps its state" "loading A0" a;
        check_status "b reads the shared answer" "ready K1" b;
        check_status "c" "ready O1" c;
        settle_rest () );
    ( "uses that start on the same key share one request; after they all leave, a new use sends again",
      fun () ->
        reset ();
        let a, dispose_a = in_owner (fun () -> Remote.make gated (fun () -> "j")) in
        let b, dispose_b = in_owner (fun () -> Remote.make gated (fun () -> "j")) in
        Alcotest.(check int) "one request" 1 (calls_of "j");
        check_status "a" "loading" a;
        check_status "b" "loading" b;
        dispose_a ();
        dispose_b ();
        let c, _ = in_owner (fun () -> Remote.make gated (fun () -> "j")) in
        Alcotest.(check int) "the abandoned request is not joined" 2 (calls_of "j");
        settle 1 "NEW";
        settle 0 "OLD";
        check_status "c reads its own request" "ready NEW" c );
    ( "refetch on one use sends one request for every use on its key",
      fun () ->
        reset ();
        let a, _ = in_owner (fun () -> Remote.make gated (fun () -> "k3")) in
        let b, _ = in_owner (fun () -> Remote.make gated (fun () -> "k3")) in
        let other, _ = in_owner (fun () -> Remote.make gated (fun () -> "o3")) in
        settle (gate_of "k3") "A0";
        settle (gate_of "o3") "O0";
        reset ();
        Remote.refetch a;
        Alcotest.(check int) "one request for the key" 1 (calls_of "k3");
        Alcotest.(check int) "none for another key" 0 (calls_of "o3");
        check_status "b reloads too" "loading A0" b;
        check_status "the other key stays" "ready O0" other;
        settle 0 "A1";
        check_status "a" "ready A1" a;
        check_status "b" "ready A1" b );
    ( "a refetch replaces the request in flight for its key",
      fun () ->
        reset ();
        let a, _ = in_owner (fun () -> Remote.make gated (fun () -> "k2")) in
        let b, _ = in_owner (fun () -> Remote.make gated (fun () -> "k2")) in
        settle 0 "A0";
        reset ();
        Remote.invalidate gated;
        let shared = gate_of "k2" in
        Remote.refetch a;
        Alcotest.(check int) "the shared request, then one that replaces it" 2 (calls_of "k2");
        settle shared "OLD";
        check_status "the old answer is dropped by a" "loading A0" a;
        check_status "the old answer is dropped by b" "loading A0" b;
        settle (List.length !gates - 1) "NEW";
        check_status "a" "ready NEW" a;
        check_status "b" "ready NEW" b;
        settle_rest () );
    ( "Rejected is not retried",
      fun () ->
        reset ();
        counted := 0;
        let r, _ =
          in_owner (fun () ->
              Remote.make ~retry:(Remote.retry ~attempts:2 ~delay_ms:(fun _ -> 0)) rejecting (fun () -> 1))
        in
        check_status "failed" "failed no way" r;
        Alcotest.(check int) "one call" 1 !counted );
    ( "a disposed use aborts and writes nothing",
      fun () ->
        reset ();
        let r, dispose = in_owner (fun () -> Remote.make gated (fun () -> "a")) in
        dispose ();
        settle 0 "A";
        check_status "still loading" "loading" r );
    ( "Remote in a boundary: the first answer waits for the second, then both switch",
      fun () ->
        reset ();
        let (a, b, busy), _ =
          in_owner (fun () ->
              let (a, b), busy =
                Pending.boundary (fun () ->
                    (Remote.make gated (fun () -> "one"), Remote.make gated (fun () -> "two")))
              in
              (a, b, busy))
        in
        Alcotest.(check bool) "busy" true (State.peek busy);
        settle_input "one" "ONE";
        check_status "the first answer waits" "loading" a;
        Alcotest.(check bool) "still busy" true (State.peek busy);
        settle_input "two" "TWO";
        check_status "first" "ready ONE" a;
        check_status "second" "ready TWO" b;
        Alcotest.(check bool) "not busy" false (State.peek busy);
        Remote.refetch a;
        check_status "a refetch keeps the old data" "ready ONE" a;
        Alcotest.(check bool) "busy again" true (State.peek busy);
        settle_input "one" "ONE'";
        check_status "switched" "ready ONE'" a;
        Alcotest.(check bool) "not busy at the end" false (State.peek busy) );
    ( "a failed refetch keeps the last data",
      fun () ->
        reset ();
        let r, _ = in_owner (fun () -> Remote.make ~retry:Remote.no_retry gated (fun () -> "a")) in
        settle 0 "A";
        Remote.refetch r;
        check_status "loading with last" "loading A" r;
        fail 1 "down";
        check_status "failed with last" "failed server error last A" r );
  ]

let renamed = Action.mutation ~name:"renamed" ~input:(Codec.option Codec.string) ~output:Codec.unit
let refused = Action.mutation ~name:"refused" ~input:Codec.unit ~output:Codec.unit

let () =
  Server.Action.implement renamed (fun request input ->
      Server.Action.invalidate request ?input shown;
      Server.Action.invalidate request ?input shown;
      Async.return ());
  Server.Action.implement refused (fun request () ->
      Server.Action.invalidate request shown;
      Server.Action.reject "no")

let mounted = ref []

let mount f =
  let r, dispose = in_owner f in
  mounted := dispose :: !mounted;
  (r, dispose)

let sent_after n = List.filteri (fun i _ -> i >= n) (List.rev !calls)

let invalidated =
  List.map (fun (name, f) -> (name, fun () -> f (); List.iter (fun dispose -> dispose ()) !mounted; mounted := []))
  [
    ( "a mutation that invalidates a query sends it again once for each input",
      fun () ->
        reset ();
        let a, _ = mount (fun () -> Remote.make shown (fun () -> "x")) in
        let b, _ = mount (fun () -> Remote.make shown (fun () -> "x")) in
        let c, _ = mount (fun () -> Remote.make shown (fun () -> "y")) in
        settle 0 "X";
        settle 1 "Y";
        let _ = Action.call renamed None in
        let sent = sent_after 2 in
        Alcotest.(check (list string)) "one call for each input" [ "x"; "y" ] (List.sort String.compare sent);
        check_status "a keeps its data while it loads" "loading X" a;
        List.iteri (fun i input -> settle (i + 2) (String.uppercase_ascii input ^ "2")) sent;
        check_status "a" "ready X2" a;
        check_status "b shares the request" "ready X2" b;
        check_status "c" "ready Y2" c );
    ( "with an input, the uses of another input do not send",
      fun () ->
        reset ();
        let x, _ = mount (fun () -> Remote.make shown (fun () -> "x")) in
        let y, _ = mount (fun () -> Remote.make shown (fun () -> "y")) in
        settle 0 "X";
        settle 1 "Y";
        let _ = Action.call renamed (Some "y") in
        Alcotest.(check (list string)) "only y" [ "y" ] (sent_after 2);
        check_status "x keeps its answer" "ready X" x;
        check_status "y sends again" "loading Y" y;
        settle_rest () );
    ( "a refused action, a disposed use and a disabled use send nothing",
      fun () ->
        reset ();
        let on = State.make true in
        let _, dispose = mount (fun () -> Remote.make shown (fun () -> "x")) in
        let _ = mount (fun () -> Remote.make ~enabled:(fun () -> State.get on) shown (fun () -> "y")) in
        settle 0 "X";
        settle 1 "Y";
        let _ = Action.call refused () in
        Alcotest.(check int) "refused" 2 (List.length !calls);
        dispose ();
        State.set on false;
        let _ = Action.call renamed None in
        Alcotest.(check int) "disposed and disabled" 2 (List.length !calls) );
  ]

let island q input =
  runtime_island ~name:"Query" ~props:`Null (fun () ->
      let r = Remote.make q (fun () -> input) in
      element "b" [] [ text (show (State.get (Remote.state r))) ])

let answers =
  [
    ( "a settled query is written after the island, before its props",
      fun () ->
        reset ();
        let html = Server.to_string (fun () -> island echo "hi") in
        Alcotest.(check bool) "data in the HTML" true (contains html "<b>ready echo hi</b>");
        let answer = {|<script type="application/json" data-yuka-answer="r:echo &quot;hi&quot;">{"ok":"echo hi"}</script>|} in
        let a = index html answer and close = index html "</yuka-island>" and props = index html "data-yuka-props" in
        Alcotest.(check bool) "between the island and its props" true (close < a && a < props) );
    ( "a failed query writes the error kind without the detail",
      fun () ->
        reset ();
        let html = Server.to_string (fun () -> island broken 1 |> fun x -> x) in
        Alcotest.(check bool) "server kind" true (contains html {|{"error":{"kind":"server"}}|});
        Alcotest.(check bool) "no detail" false (contains html "secret") );
    ( "outside an island nothing is written",
      fun () ->
        reset ();
        let html =
          Server.to_string (fun () ->
              let r = Remote.make echo (fun () -> "out") in
              element "b" [] [ text (show (State.get (Remote.state r))) ])
        in
        Alcotest.(check bool) "data" true (contains html "ready echo out");
        Alcotest.(check bool) "no answer" false (contains html "data-yuka-answer") );
    ( "streaming: a pending answer, then the full element",
      fun () ->
        reset ();
        let chunks = ref [] in
        let write c =
          chunks := c :: !chunks;
          Async.return ()
        in
        let never _ =
          let a, _, _ = Async.make () in
          a
        in
        let p = Private.stream ~sleep:never ~write (fun () -> island gated "s") in
        let all () = String.concat "" (List.rev !chunks) in
        Alcotest.(check bool) "pending element" true
          (contains (all ()) {|data-yuka-answer="r:gated &quot;s&quot;" data-pending></script>|});
        Alcotest.(check bool) "loading shown" true (contains (all ()) "<b>loading</b>");
        settle 0 "S";
        Alcotest.(check bool) "done" true (Async.status p = Async.Done ());
        Alcotest.(check bool) "full element later" true
          (contains (List.nth (List.rev !chunks) (List.length !chunks - 2))
             {|data-yuka-answer="r:gated &quot;s&quot;">{"ok":"S"}</script>|}) );
    ( "streaming: a pending query under a Pending holds the fill until its answer",
      fun () ->
        reset ();
        let chunks = ref [] in
        let write c =
          chunks := c :: !chunks;
          Async.return ()
        in
        let never _ =
          let a, _, _ = Async.make () in
          a
        in
        let p =
          Private.stream ~sleep:never ~write (fun () ->
              runtime_island ~name:"Query" ~props:`Null (fun () ->
                  Pending.make ~fallback:(text "F")
                    ~children:(fun () ->
                      let r = Remote.make gated (fun () -> "p") in
                      element "b" [] [ hole (fun () -> text (show (State.get (Remote.state r)))) ])
                    ()))
        in
        let all () = String.concat "" (List.rev !chunks) in
        Alcotest.(check bool) "the fallback first" true (contains (all ()) "<!--[s1-->F<!--]-->");
        Alcotest.(check bool) "no loading" false (contains (all ()) "loading");
        settle 0 "P";
        Alcotest.(check bool) "done" true (Async.status p = Async.Done ());
        Alcotest.(check bool) "the fill has the data" true
          (contains (all ()) {|<template data-yuka-fill="s1"><b>ready P</b></template>|}) );
    ( "streaming timeout writes a network error",
      fun () ->
        reset ();
        let chunks = ref [] in
        let write c =
          chunks := c :: !chunks;
          Async.return ()
        in
        let fire = ref ignore in
        let sleep _ =
          let a, resolve, _ = Async.make () in
          fire := resolve;
          a
        in
        let p = Private.stream ~sleep ~write (fun () -> island gated "t") in
        !fire ();
        Alcotest.(check bool) "done" true (Async.status p = Async.Done ());
        Alcotest.(check bool) "timeout" true
          (contains (String.concat "" !chunks) {|{"error":{"kind":"network","message":"timeout"}}|}) );
    ( "Async.memo: a query call in an island writes its answer",
      fun () ->
        reset ();
        let html =
          Server.to_string (fun () ->
              runtime_island ~name:"Memo" ~props:`Null (fun () ->
                  let r = Async.memo (fun () -> Action.call echo "m") in
                  element "b" [] [ text (show (State.get r)) ]))
        in
        Alcotest.(check bool) "data in the HTML" true (contains html "<b>ready echo m</b>");
        Alcotest.(check bool) "answer written" true
          (contains html {|data-yuka-answer="r:echo &quot;m&quot;">{"ok":"echo m"}</script>|}) );
    ( "Async.memo: a query call outside an island writes no answer",
      fun () ->
        reset ();
        let html =
          Server.to_string (fun () ->
              let r = Async.memo (fun () -> Action.call echo "o") in
              element "b" [] [ text (show (State.get r)) ])
        in
        Alcotest.(check bool) "data" true (contains html "<b>ready echo o</b>");
        Alcotest.(check bool) "no answer" false (contains html "data-yuka-answer") );
    ( "Async.memo: streaming a pending query call, then its full answer",
      fun () ->
        reset ();
        let chunks = ref [] in
        let write c =
          chunks := c :: !chunks;
          Async.return ()
        in
        let never _ =
          let a, _, _ = Async.make () in
          a
        in
        let p =
          Private.stream ~sleep:never ~write (fun () ->
              runtime_island ~name:"Memo" ~props:`Null (fun () ->
                  let r = Async.memo (fun () -> Action.call gated "s") in
                  element "b" [] [ text (show (State.get r)) ]))
        in
        let all () = String.concat "" (List.rev !chunks) in
        Alcotest.(check bool) "pending element" true
          (contains (all ()) {|data-yuka-answer="r:gated &quot;s&quot;" data-pending></script>|});
        Alcotest.(check bool) "loading shown" true (contains (all ()) "<b>loading</b>");
        settle 0 "S";
        Alcotest.(check bool) "done" true (Async.status p = Async.Done ());
        Alcotest.(check bool) "full element later" true
          (contains (all ()) {|data-yuka-answer="r:gated &quot;s&quot;">{"ok":"S"}</script>|}) );
    ( "settled render writes every answer",
      fun () ->
        reset ();
        let never _ =
          let a, _, _ = Async.make () in
          a
        in
        let p = Private.settled ~sleep:never (fun () -> island gated "n") in
        settle 0 "N";
        match Async.status p with
        | Async.Done html ->
            Alcotest.(check bool) "full answer" true
              (contains html {|data-yuka-answer="r:gated &quot;n&quot;">{"ok":"N"}</script>|})
        | _ -> Alcotest.fail "not settled" );
  ]

let fill_and_rollback =
  [
    ( "an answer made during a streamed fill goes out with the fill",
      fun () ->
        reset ();
        let chunks = ref [] in
        let write c =
          chunks := c :: !chunks;
          Async.return ()
        in
        let never _ =
          let a, _, _ = Async.make () in
          a
        in
        let value, resolve, _ = Async.make () in
        let p =
          Private.stream ~sleep:never ~write (fun () ->
              runtime_island ~name:"Fill" ~props:`Null (fun () ->
                  Await.make ~async:value ~loading:(text "wait")
                    ~children:(fun v ->
                      let r = Remote.make echo (fun () -> v) in
                      element "b" [] [ text (show (State.get (Remote.state r))) ])
                    ()))
        in
        resolve "f";
        Alcotest.(check bool) "done" true (Async.status p = Async.Done ());
        let all = String.concat "" (List.rev !chunks) in
        let answer = {|data-yuka-answer="r:echo &quot;f&quot;">{"ok":"echo f"}</script>|} in
        Alcotest.(check bool) "answer written" true (contains all answer);
        Alcotest.(check bool) "before the fill" true (index all answer < index all "<template data-yuka-fill") );
    ( "an island that raises takes its answers back",
      fun () ->
        reset ();
        let s = Private.session ~streaming:false ~islands_only:true in
        let broken () =
          runtime_island ~name:"Broken" ~props:`Null (fun () ->
              ignore (Remote.make echo (fun () -> "r"));
              failwith "island broke")
        in
        (match Private.print s (fun () -> Private.node (broken ())) with
        | _ -> Alcotest.fail "no exception"
        | exception Failure _ -> ());
        let html = Private.print s (fun () -> Private.node (island echo "r")) in
        Alcotest.(check bool) "answer written by the next island" true
          (contains html {|data-yuka-answer="r:echo &quot;r&quot;">|}) );
    ( "a Catch around an island that raises takes its answers back",
      fun () ->
        reset ();
        let html =
          Server.to_string (fun () ->
              element "div" []
                [
                  Catch.make
                    ~fallback:(fun ~error:_ ~reset:_ -> text "caught")
                    ~children:(fun () ->
                      runtime_island ~name:"Broken" ~props:`Null (fun () ->
                          ignore (Remote.make echo (fun () -> "c"));
                          failwith "island broke"))
                    ();
                  island echo "c";
                ])
        in
        Alcotest.(check bool) "fallback" true (contains html "caught");
        Alcotest.(check bool) "answer written" true
          (contains html {|data-yuka-answer="r:echo &quot;c&quot;">|}) );
  ]

let edit = Action.mutation ~name:"edit" ~input:Codec.string ~output:Codec.string
let edits = ref []

let () =
  Server.Action.implement edit (fun _ s ->
      let ((a, _, _) as g) = Async.make () in
      edits := !edits @ [ (s, g) ];
      a)

let settle_edit i v =
  let _, (_, resolve, _) = List.nth !edits i in
  resolve v

let fail_edit i =
  let _, (_, _, failure) = List.nth !edits i in
  failure "no"

let optimistic =
  [
    ( "optimistic: shown at once, commit on Ok, rollback on Error",
      fun () ->
        reset ();
        edits := [];
        let r, _ = in_owner (fun () -> Remote.make gated (fun () -> "m")) in
        settle 0 "base";
        let a = Remote.optimistic r ~change:(fun d -> d ^ "+x") (fun () -> Action.call edit "x") in
        check_status "shown before the call settles" "ready base+x" r;
        settle_edit 0 "server";
        Alcotest.(check bool) "settled" true (Async.status a = Async.Done (Ok "server"));
        check_status "change kept as the base" "ready base+x" r;
        let _ = Remote.optimistic ~commit:(fun v d -> d ^ "|" ^ v) r ~change:(fun d -> d ^ "+y") (fun () -> Action.call edit "y") in
        settle_edit 1 "Y";
        check_status "commit" "ready base+x|Y" r;
        let b = Remote.optimistic r ~change:(fun d -> d ^ "+z") (fun () -> Action.call edit "z") in
        check_status "shown" "ready base+x|Y+z" r;
        fail_edit 2;
        Alcotest.(check bool) "failed" true (Async.status b = Async.Done (Error Status.Server));
        check_status "rolled back" "ready base+x|Y" r );
    ( "optimistic: a commit while a refetch runs keeps Loading and asks again",
      fun () ->
        reset ();
        edits := [];
        let r, _ = in_owner (fun () -> Remote.make gated (fun () -> "k")) in
        settle 0 "old";
        let _ = Remote.optimistic r ~change:(fun d -> d ^ "+c") (fun () -> Action.call edit "c") in
        Remote.refetch r;
        settle_edit 0 "ok";
        check_status "still loading, with the change" "loading old+c" r;
        Alcotest.(check int) "a new request after the commit" 3 (List.length !calls);
        settle 1 "stale";
        check_status "the request from before the commit is dropped" "loading old+c" r;
        settle 2 "fresh";
        check_status "fresh" "ready fresh" r );
    ( "optimistic: a commit after a failure keeps the error",
      fun () ->
        reset ();
        edits := [];
        let r, _ = in_owner (fun () -> Remote.make ~retry:Remote.no_retry gated (fun () -> "e")) in
        settle 0 "base";
        Remote.refetch r;
        fail 1 "down";
        let _ = Remote.optimistic r ~change:(fun d -> d ^ "+c") (fun () -> Action.call edit "c") in
        settle_edit 0 "ok";
        check_status "failed with the new last" "failed server error last base+c" r );
    ( "optimistic: a refetch during a pending change keeps the change",
      fun () ->
        reset ();
        edits := [];
        let r, _ = in_owner (fun () -> Remote.make gated (fun () -> "p")) in
        settle 0 "old";
        let _ = Remote.optimistic r ~change:(fun d -> d ^ "+c") (fun () -> Action.call edit "c") in
        Remote.refetch r;
        check_status "loading keeps last data with the change" "loading old+c" r;
        settle 1 "fresh";
        check_status "change on the new base" "ready fresh+c" r;
        settle_edit 0 "ok";
        check_status "settled" "ready fresh+c" r );
  ]

let cases tests = List.map (fun (name, f) -> Alcotest.test_case name `Quick f) tests

let () =
  Alcotest.run "remote"
    [
      ("transport", cases transport);
      ("invalidated by an action", cases invalidated);
      ("answers", cases answers);
      ("fill and rollback", cases fill_and_rollback);
      ("optimistic", cases optimistic);
    ]
