open Types

type Scheduler.binding += Slow

let rec slow = function
  | Scheduler.Bound (Slow, _) -> true
  | Scheduler.Bound (_, e) | Scheduler.Island e -> slow e
  | Scheduler.Empty | Scheduler.Root _ -> false

let parked = ref []
let resumed = ref false

let reset () = resumed := false

let resume () =
  resumed := true;
  List.iter (fun (n : Scheduler.node) -> match n.eff with Some q -> q := n :: !q | None -> ()) !parked;
  parked := [];
  Scheduler.after reset;
  let (_ : unit -> unit) = Host.set_timeout 0 reset in
  ()

let park =
 fun [@u] (n : Scheduler.node) ->
  match n.owner with
  | Some o when n.runs > 0 && (not !resumed) && slow o.env ->
      (match !parked with [] -> State.after_paint resume | _ :: _ -> ());
      parked := n :: !parked;
      true
  | _ -> false

let add e = Scheduler.Bound (Slow, e)

let make ~children () =
  let client _ =
    Hole
      (fun () ->
        let o = Option.get !(Base.current_owner ()) in
        o.env <- add o.env;
        Kind.to_node (Scheduler.untrack children))
  in
  Client.use_catch ();
  if Host.in_browser then Scheduler.park := park;
  Kind.of_node (Provide { add; children = Kind.fn children; client; pending = None })
