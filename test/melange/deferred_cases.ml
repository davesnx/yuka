open Yuka

let check = Cases.check
let ints = string_of_int
let next_task : (unit -> unit) -> unit = [%mel.raw "function (f) { setTimeout(f, 0) }"]

let reads d =
  let seen = ref [] in
  Effect.after (fun () -> seen := ints (State.get d) :: !seen);
  fun () -> String.concat " " (List.rev !seen)

let after_paint finish =
  Dom_cases.stub_frames ();
  let source = State.make 0 in
  let (d, seen), dispose =
    with_owner (fun () ->
        let d = State.deferred source in
        (d, reads d))
  in
  State.set source 1;
  State.set source 2;
  State.set source 3;
  check "not changed before the frame" "0" (ints (State.peek d));
  check "one frame requested" "1" (ints (Dom_cases.pending_frames ()));
  Dom_cases.run_frame 16.;
  check "not changed in the frame, before the paint" "0" (ints (State.peek d));
  next_task (fun () ->
      let latest = ints (State.peek d) and runs = seen () and left = ints (Dom_cases.pending_frames ()) in
      State.set source 4;
      Dom_cases.run_frame 32.;
      next_task (fun () ->
          finish (fun () ->
              check "the latest value after the paint" "3" latest;
              check "values in between are skipped" "0 3" runs;
              check "no frame left" "0" left;
              check "a later change follows too" "0 3 4" (seen ());
              dispose ())))

let one_batch finish =
  Dom_cases.stub_frames ();
  let a = State.make 0 and b = State.make 0 in
  let runs = ref 0 in
  let (da, db), dispose =
    with_owner (fun () ->
        let da = State.deferred a and db = State.deferred b in
        Effect.after (fun () ->
            ignore (State.get da + State.get db);
            incr runs);
        (da, db))
  in
  State.set a 1;
  State.set b 2;
  check "one frame for two deferred States" "1" (ints (Dom_cases.pending_frames ()));
  Dom_cases.run_frame 16.;
  next_task (fun () ->
      finish (fun () ->
          check "both changed" "1 2" (ints (State.peek da) ^ " " ^ ints (State.peek db));
          check "one effect run for both" "2" (ints !runs);
          dispose ()))

let disposed finish =
  Dom_cases.stub_frames ();
  let source = State.make 0 in
  let d, dispose = with_owner (fun () -> State.deferred source) in
  State.set source 1;
  dispose ();
  Dom_cases.run_frame 16.;
  next_task (fun () ->
      finish (fun () ->
          check "a disposed deferred State does not change" "0" (ints (State.peek d));
          State.set source 2;
          check "a write after dispose requests no frame" "0" (ints (Dom_cases.pending_frames ()))))

let memo_source finish =
  Dom_cases.stub_frames ();
  let n = State.make 1 in
  let (d, seen), dispose =
    with_owner (fun () ->
        let parity = State.memo (fun () -> State.get n mod 2) in
        let d = State.deferred parity in
        (d, reads d))
  in
  State.set n 3;
  check "an unchanged memo requests no frame" "0" (ints (Dom_cases.pending_frames ()));
  State.set n 4;
  Dom_cases.run_frame 16.;
  next_task (fun () ->
      finish (fun () ->
          check "follows a memo" "0" (ints (State.peek d));
          check "runs" "1 0" (seen ());
          dispose ()))

let chained finish =
  Dom_cases.stub_frames ();
  let a = State.make 0 and b = State.make 0 in
  let (first, second, seen), dispose =
    with_owner (fun () ->
        let first = State.deferred a in
        let sum = State.memo (fun () -> State.get first + State.get b) in
        let second = State.deferred sum in
        let seen = ref [] in
        Effect.after (fun () -> seen := (ints (State.get first) ^ "," ^ ints (State.get second)) :: !seen);
        (first, second, fun () -> String.concat " " (List.rev !seen)))
  in
  State.set a 1;
  State.set b 1;
  Dom_cases.run_frame 16.;
  next_task (fun () ->
      finish (fun () ->
          check "both have the latest value" "1 2" (ints (State.peek first) ^ " " ^ ints (State.peek second));
          check "one run for both" "0,0 1,2" (seen ());
          check "no frame left" "0" (ints (Dom_cases.pending_frames ()));
          dispose ()))

let in_frame_handler finish =
  Dom_cases.stub_frames ();
  let source = State.make 0 in
  let d, dispose =
    with_owner (fun () ->
        Effect.after (fun () -> Browser.on_frame (fun _ -> State.set source (State.peek source + 1)));
        State.deferred source)
  in
  Dom_cases.run_frame 16.;
  check "not changed in the frame" "0" (ints (State.peek d));
  next_task (fun () ->
      finish (fun () ->
          check "changed after the paint of the same frame" "1" (ints (State.peek d));
          dispose ()))

let boundary finish =
  Dom_cases.stub_frames ();
  let source = State.make 0 and seen = ref [] in
  let c = Dom_cases.container "" in
  let dispose =
    Private.render (Dom_cases.as_element c) (fun () ->
        Dom_cases.div []
          [ hole (fun () -> text (ints (State.get source)));
            Deferred.make
              ~children:(fun () ->
                Effect.after (fun () -> seen := ints (State.get source) :: !seen);
                Dom_cases.span [ hole (fun () -> text (ints (State.get source))) ])
              () ])
  in
  let shown () = Dom_cases.text_content c in
  let first = shown () and first_runs = String.concat " " !seen in
  State.set source 1;
  State.set source 2;
  let before = shown () and frames = ints (Dom_cases.pending_frames ()) in
  Dom_cases.run_frame 16.;
  let in_frame = shown () in
  next_task (fun () ->
      let after = shown () and runs = String.concat " " (List.rev !seen) in
      State.set source 3;
      dispose ();
      Dom_cases.run_frame 32.;
      next_task (fun () ->
          finish (fun () ->
              check "the children mount at once" "00" first;
              check "the first run of an effect is not late" "0" first_runs;
              check "the outside changes at once, the inside waits" "20" before;
              check "one frame requested" "1" frames;
              check "not changed in the frame, before the paint" "20" in_frame;
              check "the latest value after the paint" "22" after;
              check "values in between are skipped" "0 2" runs;
              check "a disposed effect does not run" "0 2" (String.concat " " (List.rev !seen)))))

let mount children =
  Dom_cases.stub_frames ();
  let c = Dom_cases.container "" in
  let dispose = Private.render (Dom_cases.as_element c) children in
  ((fun () -> Dom_cases.text_content c), dispose)

let part children = Deferred.make ~children ()
let shows s = hole (fun () -> text (ints (State.get s)))

let paint next =
  Dom_cases.run_frame 16.;
  next_task (fun () -> next_task next)

let selector_inside finish =
  let source = State.make "x" and memo = ref (State.make false |> State.read_only) in
  let _, dispose =
    mount (fun () ->
        part (fun () ->
            let is_selected = State.select source in
            memo := State.memo (fun () -> is_selected "a");
            hole (fun () -> text (string_of_bool (State.get !memo)))))
  in
  State.set source "y";
  State.set source "a";
  let now = string_of_bool (State.peek !memo) in
  paint (fun () ->
      finish (fun () ->
          check "a memo of a selector has the new answer before the paint" "true" now;
          dispose ()))

let deferred_inside finish =
  let source = State.make 0 in
  let shown, dispose =
    mount (fun () ->
        part (fun () ->
            let d = State.deferred source in
            Dom_cases.span [ shows source; shows d ]))
  in
  State.set source 1;
  paint (fun () ->
      let first = shown () in
      State.set source 2;
      paint (fun () ->
          let second = shown () and left = ints (Dom_cases.pending_frames ()) in
          finish (fun () ->
              check "both change in one paint" "11" first;
              check "both change in one paint again" "22" second;
              check "no frame left" "0" left;
              dispose ())))

let deferred_outside finish =
  let source = State.make 0 in
  let shown, dispose =
    mount (fun () ->
        let d = State.deferred source in
        part (fun () -> shows d))
  in
  State.set source 1;
  paint (fun () ->
      let after = shown () in
      finish (fun () ->
          check "a deferred State from outside is late one time" "1" after;
          dispose ()))

let catch_at_mount finish =
  let shown, dispose =
    mount (fun () ->
        part (fun () ->
            Catch.make
              ~fallback:(fun ~error:_ ~reset:_ -> text "fallback")
              ~children:(fun () ->
                Effect.after (fun () -> failwith "boom");
                text "part")
              ()))
  in
  let first = shown () in
  finish (fun () ->
      check "an error at mount shows the fallback at once" "fallback" first;
      dispose ())

let mounted_beside finish =
  let source = State.make 0 in
  let shown, dispose =
    mount (fun () ->
        Dom_cases.div []
          [ part (fun () -> shows source); hole (fun () -> if State.get source = 0 then text "-" else part (fun () -> shows source)) ])
  in
  State.set source 1;
  let now = shown () in
  paint (fun () ->
      let after = shown () in
      finish (fun () ->
          check "a new Deferred does not hurry another one" "01" now;
          check "after the paint" "11" after;
          dispose ()))

let disposed_inside finish =
  let tick = State.make 0 in
  let shown, dispose =
    mount (fun () ->
        hole (fun () ->
            ignore (State.get tick);
            part (fun () -> shows tick)))
  in
  State.set tick 1;
  State.set tick 2;
  let now = shown () and frames = ints (Dom_cases.pending_frames ()) in
  paint (fun () ->
      finish (fun () ->
          check "the new children show the value" "2" now;
          check "a disposed hole requests no frame" "0" frames;
          dispose ()))

let selector_in_a_waiting_hole finish =
  let item = State.make (Some 1) in
  let shown, dispose =
    mount (fun () ->
        part (fun () ->
            hole (fun () ->
                match State.get item with
                | None -> text "none"
                | Some _ ->
                    let is_selected = State.select (State.memo (fun () -> Option.get (State.get item))) in
                    hole (fun () -> text (string_of_bool (is_selected 1))))))
  in
  let raised = match State.set item None with () -> "no" | exception _ -> "yes" in
  paint (fun () ->
      let after = shown () in
      finish (fun () ->
          check "a selector that its hole will drop does not run" "no" raised;
          check "after the paint" "none" after;
          dispose ()))

let focus_inside finish =
  let is_open = State.make false in
  let _, dispose =
    mount (fun () ->
        part (fun () ->
            hole (fun () -> if State.get is_open then element "input" [ attr "id" "deferred-focus" ] [] else text "")))
  in
  batch (fun () ->
      State.set is_open true;
      Browser.focus "deferred-focus");
  paint (fun () ->
      let active = Dom_cases.active_id () in
      finish (fun () ->
          check "focus finds the element after the paint" "deferred-focus" active;
          dispose ()))

let async =
  [ ("Deferred: the children update after the paint", boundary);
    ("Deferred: a selector in the children", selector_inside);
    ("Deferred: a deferred State in the children", deferred_inside);
    ("Deferred: a deferred State from outside", deferred_outside);
    ("Deferred: an error when the children mount", catch_at_mount);
    ("Deferred: one that mounts beside another", mounted_beside);
    ("Deferred: children disposed by the same write", disposed_inside);
    ("Deferred: a selector in a hole that waits", selector_in_a_waiting_hole);
    ("Deferred: focus of an element that a write creates", focus_inside);

    ("deferred: changes after the paint, to the latest value", after_paint);
    ("deferred: several change in one batch", one_batch);
    ("deferred: dispose drops the waiting change", disposed);
    ("deferred: a memo as the source", memo_source);
    ("deferred: a memo of a deferred State as the source", chained);
    ("deferred: a change in a frame handler", in_frame_handler);
  ]
