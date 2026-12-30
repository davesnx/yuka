open Yuka
module K = State.List

let check = Cases.check
let initial = [ ("a", 1); ("b", 2); ("c", 3) ]
let make () = K.make ~key:fst ~equal:( = ) initial
let rows t = State.get (K.items t)
let values t = List.map State.get (rows t)
let item t key = Option.get (K.find t key)
let show items = String.concat " " (List.map (fun (k, n) -> k ^ string_of_int n) items)
let incr_value (k, n) = (k, n + 1)

let point_edit () =
  let calls = ref 0 and reads = ref 0 in
  let key (k, _) = incr calls; k in
  let t = K.make ~key (List.init 10_000 (fun i -> (string_of_int i, 0))) in
  let (), dispose =
    with_owner (fun () ->
        Effect.before (fun () -> ignore (State.peek (item t "42")); incr reads);
        List.iter
          (fun row -> Effect.before (fun () -> ignore (State.get row); incr reads))
          (rows t))
  in
  calls := 0;
  reads := 0;
  State.update (item t "42") incr_value;
  check "only validate the edited key" "1" (string_of_int !calls);
  check "one row reader, no peek reader" "1" (string_of_int !reads);
  check "lookup" "1" (string_of_int (snd (State.peek (item t "42"))));
  dispose ()

let independent_reads () =
  let t = make () in
  let order = ref 0 and edits = ref [] in
  let (), dispose =
    with_owner (fun () ->
        Effect.before (fun () -> ignore (rows t); incr order);
        List.iter
          (fun row ->
            Effect.before (fun () -> edits := State.get row :: !edits))
          (rows t))
  in
  edits := [];
  batch (fun () ->
      State.update (item t "b") incr_value;
      check "read in batch" "a1 b3 c3" (show (values t));
      State.update (item t "b") incr_value);
  check "one reader, latest value" "b4" (show !edits);
  State.set (item t "b") ("b", 4);
  K.reset t [ ("a", 1); ("b", 4); ("c", 5) ];
  check "only different values" "c5 b4" (show !edits);
  check "no order notification" "1" (string_of_int !order);
  K.move_before t "c" ~before:"a";
  K.move_before t "c" ~before:"a";
  K.move_before t "b" ~before:"b";
  check "one order change" "2" (string_of_int !order);
  check "no value change on move" "c5 b4" (show !edits);
  dispose ();
  State.update (item t "a") incr_value;
  check "disposed" "c5 b4" (show !edits)

let reset () =
  let t = make () in
  let a = List.hd (rows t) and seen = ref [] in
  let (), dispose = with_owner (fun () -> Effect.before (fun () -> seen := show (values t) :: !seen)) in
  K.reset t [ ("d", 4); ("a", 5) ];
  check "one consistent snapshot" "d4 a5/a1 b2 c3" (String.concat "/" !seen);
  check "retained row" "true" (string_of_bool (List.nth (rows t) 1 == a));
  K.remove t "a";
  K.insert t ("a", 6);
  check "new incarnation" "false" (string_of_bool (List.nth (rows t) 1 == a));
  check "detached row" "a5" (show [ State.get a ]);
  State.set a ("a", 7);
  check "detached writes cannot reach the new item" "d4 a6" (show (values t));
  K.reset t [];
  check "empty" "" (show (values t));
  dispose ()

let tracked_lookup () =
  let t = make () and seen = ref [] in
  let original = item t "a" in
  let (), dispose =
    with_owner (fun () ->
        Effect.before (fun () ->
            let found = K.find t "a" in
            seen := (match found with None -> "-" | Some s -> show [ State.get s ]) :: !seen))
  in
  K.remove t "a";
  K.insert t ("a", 10);
  State.update original incr_value;
  State.update (item t "a") incr_value;
  check "lookup follows the current item" "a1 - a10 a11" (String.concat " " (List.rev !seen));
  dispose ()

let invalid_edits () =
  let t = make () in
  let refused f =
    (match f () with
    | _ -> raise (Cases.Failed "accepted invalid edit")
    | exception Invalid_argument _ -> ());
    check "unchanged" "a1 b2 c3" (show (values t))
  in
  refused (fun () -> K.make ~key:fst (initial @ initial));
  refused (fun () -> K.insert t ("a", 0));
  refused (fun () -> K.insert t ~before:"missing" ("x", 0));
  refused (fun () -> K.move_before t "a" ~before:"missing");
  refused (fun () -> K.move_before t "missing" ~before:"a");
  refused (fun () -> State.update (item t "a") (fun _ -> ("x", 1)));
  refused (fun () -> State.set (item t "a") ("b", 1));
  check "missing item" "true" (string_of_bool (Option.is_none (K.find t "missing")));
  refused (fun () -> K.remove t "missing");
  refused (fun () -> K.reset t [ ("a", 4); ("x", 5); ("x", 6) ]);
  K.insert t ~before:"b" ("x", 0);
  State.update (item t "a") incr_value;
  check "index unchanged after failures" "a2 x0 b2 c3" (show (values t))

let trace () =
  let t = make () in
  let model = ref initial and observed = ref [] in
  let (), dispose = with_owner (fun () -> Effect.before (fun () -> observed := values t)) in
  for step = 1 to 500 do
    let n = List.length !model in
    let i = (step * 7) mod n in
    let key, _ = List.nth !model i in
    let fresh = (string_of_int step, step) in
    (match step mod 6 with
    | 0 ->
        State.update (item t key) incr_value;
        model := List.mapi (fun j v -> if j = i then incr_value v else v) !model
    | 1 ->
        K.insert t fresh;
        model := !model @ [ fresh ]
    | 2 ->
        K.insert t ~before:key fresh;
        model := List.concat (List.mapi (fun j v -> if j = i then [ fresh; v ] else [ v ]) !model)
    | 3 ->
        let moved = List.nth !model ((i + 1) mod n) in
        K.move_before t (fst moved) ~before:key;
        model := List.concat_map (fun v -> if v = moved then [] else if fst v = key then [ moved; v ] else [ v ]) !model
    | 4 ->
        K.remove t key;
        model := List.filter (fun (k, _) -> k <> key) !model
    | _ ->
        model := List.rev_map incr_value (List.tl !model);
        K.reset t !model);
    check ("step " ^ string_of_int step) (show !model) (show !observed)
  done;
  dispose ()

let all =
  [
    ("keyed: point edit among 10,000 rows", point_edit);
    ("keyed: independent reads", independent_reads);
    ("keyed: reset and row identity", reset);
    ("keyed: lookup follows reinsertion", tracked_lookup);
    ("keyed: invalid edits are atomic", invalid_edits);
    ("keyed: edits match a snapshot model", trace);
  ]
