open Types

type Scheduler.binding += Slow

let rec slow = function
  | Scheduler.Bound (Slow, _) -> true
  | Scheduler.Bound (_, e) | Scheduler.Island e -> slow e
  | Scheduler.Empty | Scheduler.Root _ -> false

let parked = ref []
let mounted_from = ref max_int

let resume () =
  List.iter (fun (n : Scheduler.node) -> match n.eff with Some q -> q := n :: !q | None -> ()) !parked;
  parked := []

let rec waits (o : Scheduler.owner) =
  List.exists (fun (n : Scheduler.node) -> match n.owner with Some p -> p == o | None -> false) !parked
  || match o.parent with Some p -> waits p | None -> false

let park =
 fun [@u] (n : Scheduler.node) ->
  match n.owner with
  | Some o
    when n.state <> 3
         && n.id <= !mounted_from
         && (not !State.after_paint_running)
         && slow o.env
         && (if n.level >= 0 then n.runs > 0 else waits o) ->
      (match !parked with [] -> State.after_paint resume | _ :: _ -> ());
      parked := n :: !parked;
      true
  | _ -> false

let retried = ref false

let retry run id =
  match (!parked, Web.DOM.Document.getElementById id Web.DOM.document) with
  | _ :: _, None -> State.after_paint (fun () -> Scheduler.after (fun () -> run id))
  | _ -> run id

let install () =
  Scheduler.park := park;
  if not !retried then begin
    retried := true;
    let p = !Platform.platform in
    Platform.platform := { p with focus = retry p.focus; scroll_into_view = retry p.scroll_into_view }
  end

let add e = Scheduler.Bound (Slow, e)

let make ~children () =
  let client _ =
    Hole
      (fun () ->
        let o = Option.get !(Base.current_owner ()) in
        o.env <- add o.env;
        if !mounted_from = max_int then begin
          mounted_from := !Scheduler.ids;
          Scheduler.after (fun () -> mounted_from := max_int)
        end;
        Kind.to_node (Scheduler.untrack children))
  in
  Client.use_catch ();
  if Host.in_browser then install ();
  Kind.of_node (Provide { add; children = Kind.fn children; client; pending = None })
