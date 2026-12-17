include Async

let same equal a b =
  match (a, b) with
  | Status.Ready { data = x; _ }, Status.Ready { data = y; _ } -> equal x y
  | _ -> a == b

let embedded : Bridge.send -> Bridge.send =
 fun send name input k ->
  let key = Answers.key name input in
  if !(Base.server_rendering ()) then begin
    let settled, resolve, _ = Async.make () in
    let stop = send name input resolve in
    Answers.record key (match Async.status settled with Done r -> Some r | Pending | Failed _ -> None) settled;
    Async.on_result settled (Result.iter k);
    stop
  end
  else if not Host.in_browser then send name input k
  else begin
    let stop = ref ignore in
    Answers.read (Answers.source ()) ~stop name key (function
      | Some r -> k r
      | None -> stop := send name input k);
    fun () -> !stop ()
  end

let reading f =
  let current = Bridge.reading () in
  let outer = !current in
  current := Some embedded;
  let a = Async.guard f () in
  current := outer;
  a

let memo ?equal f =
  let out = State.make ?equal:(Option.map same equal) (Status.Loading None) in
  let session = !(Types.current_session ()) and source = Source.join () and run = ref 0 in
  let last () = Status.data (State.peek out) in
  let start () =
    incr run;
    let mine = !run in
    let a = if mine = 1 then reading f else Async.guard f () in
    (match Async.status a with
    | Pending -> Source.run source (fun () -> State.set out (Status.Loading (last ())))
    | Done _ | Failed _ -> ());
    let write status = Source.settle source (fun () -> if mine = !run then State.set out (status ())) in
    Async.on_settled a (fun status ->
        if mine = !run then
          match status with
          | Pending -> ()
          | Done (Ok data) -> write (fun () -> Status.Ready { data; stale = false })
          | Done (Error error) -> write (fun () -> Status.Failed { error; last = last () })
          | Failed message ->
              ignore (Types.shown ~session "Async.memo" message);
              write (fun () -> Status.Failed { error = Status.Server; last = last () }))
  in
  if !(Base.server_rendering ()) then start ()
  else begin
    Base.run_effect Scheduler.queue start;
    Base.own (fun () ->
        incr run;
        Source.leave source)
  end;
  State.read_only out
