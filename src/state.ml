type ('a, 'access) signal = 'a Signal.t
type 'a t = ('a, [ `Write ]) signal
type 'a read = ('a, [ `Read ]) signal

let make = Signal.make
let get = Signal.get
let peek = Signal.peek

let set (s : _ t) value =
  Web.check_state_write s.node;
  Signal.set s value

let update s f = set s (f s.value)
external read_only : 'a t -> 'a read = "%identity"
let untrack = Scheduler.untrack

let memo ?equal f =
  let s = Signal.computed ?equal f in
  Base.own (fun () -> Signal.dispose_computed s);
  s

let waiting = ref []
let frame = ref false

let run_waiting () =
  frame := false;
  let jobs = List.rev !waiting in
  waiting := [];
  Scheduler.batch (fun () -> List.iter (fun job -> job ()) jobs)

let after_paint job =
  waiting := job :: !waiting;
  if not !frame then begin
    frame := true;
    let stop = ref ignore in
    stop :=
      Web.on_frame (fun _ ->
          !stop ();
          let (_ : unit -> unit) = Web.set_timeout 0 run_waiting in
          ())
  end

let deferred ?equal (source : (_, _) signal) =
  if not Web.in_browser then memo ?equal (fun () -> get source)
  else begin
    let watch = Scheduler.make (Some Scheduler.queue) Scheduler.never in
    let first =
      match Scheduler.with_listener (Some watch) (fun () -> get source) with
      | v -> v
      | exception e ->
          Scheduler.dispose watch;
          raise e
    in
    let s = Signal.make ?equal first in
    let queued = ref false and live = ref true in
    let job () =
      queued := false;
      if !live then Signal.set s source.value
    in
    Scheduler.set_level watch;
    watch.fn <-
      (fun () ->
        ignore (get source);
        if not !queued then begin
          queued := true;
          after_paint job
        end;
        false);
    watch.owner <- !Base.current_owner;
    Base.own (fun () ->
        live := false;
        Scheduler.dispose watch);
    s
  end
