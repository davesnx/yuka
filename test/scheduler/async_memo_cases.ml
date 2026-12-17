open Yuka

let check = Cases.check

type call = { label : string; resolve : (int, Status.error) result -> unit; fail : string -> unit }

let calls : call list ref = ref []

let call label =
  let a, resolve, fail = Async.make () in
  calls := { label; resolve; fail } :: !calls;
  a

let find label =
  match List.find_opt (fun c -> String.equal c.label label) !calls with
  | Some c -> c
  | None -> raise (Cases.Failed ("no call " ^ label))

let resolve label v = (find label).resolve (Ok v)
let reject label e = (find label).resolve (Error e)
let fail label m = (find label).fail m

let show = function
  | Status.Ready { data; _ } -> string_of_int data
  | Status.Loading None -> "…"
  | Status.Loading (Some d) -> string_of_int d ^ "~"
  | Status.Failed { error; last } ->
      "E(" ^ Status.error_to_string error ^ ")" ^ (match last with Some d -> string_of_int d | None -> "")
  | Status.Idle -> "idle"

let screen render =
  let seen = ref [] in
  Effect.after (fun () ->
      let s = render () in
      match !seen with
      | last :: _ when String.equal last s -> ()
      | _ -> seen := s :: !seen);
  fun () -> String.concat " | " (List.rev !seen)

let fresh () = calls := []

let latest_wins () =
  fresh ();
  let filter = State.make "a" in
  let history, dispose =
    with_owner (fun () ->
        let rows = Async.memo (fun () -> call (State.get filter)) in
        screen (fun () -> show (State.get rows)))
  in
  resolve "a" 1;
  State.set filter "b";
  State.set filter "c";
  resolve "c" 3;
  resolve "b" 2;
  check "the stale answer for b does not show" "… | 1 | 1~ | 3" (history ());
  dispose ()

let memo_disposed_in_flight () =
  fresh ();
  let rows, dispose = with_owner (fun () -> Async.memo (fun () -> call "late")) in
  dispose ();
  resolve "late" 5;
  check "a late answer after the dispose writes nothing" "…" (show (State.peek rows))

let errors () =
  fresh ();
  let filter = State.make "a" in
  let history, dispose =
    with_owner (fun () ->
        let rows = Async.memo (fun () -> if String.equal (State.get filter) "raise" then failwith "boom" else call (State.get filter)) in
        screen (fun () -> show (State.get rows)))
  in
  resolve "a" 1;
  State.set filter "b";
  reject "b" Status.Not_found;
  State.set filter "c";
  fail "c" "broken";
  State.set filter "d";
  resolve "d" 4;
  State.set filter "raise";
  check "Error, failed Async and exception keep the last data"
    "… | 1 | 1~ | E(not found)1 | 1~ | E(server error)1 | 1~ | 4 | E(server error)4" (history ());
  dispose ()

let settled_at_once () =
  fresh ();
  let n = State.make 1 in
  let history, dispose =
    with_owner (fun () ->
        let doubled = Async.memo (fun () -> Async.return (Ok (2 * State.get n))) in
        screen (fun () -> show (State.get doubled)))
  in
  State.set n 2;
  check "a settled Async gives Ready in the same run, with no Loading" "2 | 4" (history ());
  dispose ()

let equal_data () =
  fresh ();
  let n = State.make 1 in
  let runs = ref 0 in
  let dispose =
    snd
      (with_owner (fun () ->
           let parity = Async.memo ~equal:Int.equal (fun () -> Async.return (Ok (State.get n mod 2))) in
           Effect.after (fun () ->
               ignore (State.get parity);
               incr runs)))
  in
  State.set n 3;
  check "equal data is not a change" "1" (string_of_int !runs);
  State.set n 4;
  check "other data is a change" "2" (string_of_int !runs);
  dispose ()

let all =
  [
    ("async memo: latest run wins", latest_wins);
    ("async memo: a disposed memo drops a late answer", memo_disposed_in_flight);
    ("async memo: Error, a failed Async and an exception", errors);
    ("async memo: a settled Async gives Ready at once", settled_at_once);
    ("async memo: equal compares Ready data", equal_data);
  ]
