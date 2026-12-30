type cell = Scheduler.cell = {
  mutable dispose : unit -> unit;
  mutable prev : cell option;
  mutable next : cell option;
  mutable live : bool;
}

type owner = Scheduler.owner = {
  mutable last : cell option;
  mutable gen : int;
  mutable catch : (exn -> unit) option;
  mutable env : Scheduler.env;
  parent : owner option;
}

let current_owner : owner option ref = ref None
let current_owner () = Scheduler.here current_owner (fun d -> d.owner)
let () = if Dev.on then Dev.owners (fun [@u] () -> !(current_owner ()))

let new_owner () =
  let current_owner = current_owner () in
  { last = None; gen = 0;
    catch = (match !current_owner with Some o -> o.catch | None -> None);
    env = (match !current_owner with Some o -> o.env | None -> Scheduler.Empty);
    parent = !current_owner }

let fail = Scheduler.catch

let add_disposer o dispose =
  let c = { dispose; prev = o.last; next = None; live = true } in
  (match o.last with Some l -> l.next <- Some c | None -> ());
  o.last <- Some c;
  c

let remove_disposer o c =
  if c.live then begin
    c.live <- false;
    c.dispose <- ignore;
    (match c.prev with Some p -> p.next <- c.next | None -> ());
    match c.next with Some n -> n.prev <- c.prev | None -> o.last <- c.prev
  end

let own dispose =
  match !(current_owner ()) with
  | Some o -> ignore (add_disposer o dispose)
  | None -> ()

let with_owner o f =
  let current_owner = current_owner () in
  let prev = !current_owner in
  current_owner := Some o;
  match f () with
  | result ->
      current_owner := prev;
      result
  | exception e ->
      current_owner := prev;
      raise e

let dispose_owner o =
  o.gen <- o.gen + 1;
  let error = ref None in
  let rec go = function
    | None -> ()
    | Some c ->
        let prev = c.prev in
        if c.live then begin
          let dispose = c.dispose in
          remove_disposer o c;
          try dispose ()
          with e -> ( match !error with None -> error := Some e | Some _ -> ())
        end;
        go prev
  in
  go o.last;
  match !error with Some e -> raise e | None -> ()

let owner_size o =
  let rec count n = function None -> n | Some c -> count (n + 1) c.prev in
  count 0 o.last

let mount f =
  let o = new_owner () in
  match with_owner o f with
  | result -> (result, fun () -> Scheduler.batch (fun () -> dispose_owner o))
  | exception e ->
      dispose_owner o;
      raise e

let server_rendering = ref false
let server_rendering () = Scheduler.here server_rendering (fun d -> d.rendering)
let in_frame = ref false

let run_effect queue ?cleanup body =
  if !(server_rendering ()) then () else
  let child = new_owner () in
  let last = ref None in
  let teardown () =
    dispose_owner child;
    match !last with
    | None -> ()
    | Some finish ->
        last := None;
        finish ()
  in
  let node =
    Scheduler.make (Some (Scheduler.mine queue)) (fun () ->
        teardown ();
        let result = with_owner child body in
        (match cleanup with
        | Some cleanup -> last := Some (fun () -> Scheduler.quiet (fun () -> cleanup result))
        | None -> ());
        false)
  in
  let stop () =
    Scheduler.dispose node;
    teardown ()
  in
  node.owner <- Some child;
  if Dev.on then (match Dev.name_of body with Some s -> Dev.name node s | None -> ());
  if queue == Scheduler.late && !(Scheduler.depth ()) > 0 then begin
    node.state <- 2;
    let late = Scheduler.mine queue in
    late := node :: !late;
    own stop
  end
  else
  let first = ref None in
  let later =
    match
      Scheduler.batch (fun () ->
          try Scheduler.run node
          with e ->
            first := Some e;
            match child.catch with None -> stop () | Some _ -> ())
    with
    | () -> None
    | exception e -> Some e
  in
  match !first with
  | Some e -> (
      match child.catch with
      | Some _ ->
          fail child e;
          own stop
      | None -> raise e)
  | None -> (
      if node.head != None then own stop
      else if child.last != None || !last != None then own teardown;
      match later with Some e -> raise e | None -> ())

let warn_ownerless cleanup body =
  if !(current_owner ()) != None || !(Scheduler.depth ()) = 0 then body
  else
    let created = ref (Some (Dev.ownerless_effect ())) in
    let warned () =
      let result = body () in
      (match (!created, !(Scheduler.listener ())) with
      | Some error, Some node when cleanup != None || node.head != None ->
          created := None;
          Dev.warn_ownerless error
      | _ -> ());
      result
    in
    (match Dev.name_of body with Some name -> Dev.name warned name | None -> ());
    warned

module Effect = struct
  let before ?cleanup body =
    run_effect Scheduler.queue ?cleanup (if Dev.on then warn_ownerless cleanup body else body)

  let after ?cleanup body =
    run_effect Scheduler.late ?cleanup (if Dev.on then warn_ownerless cleanup body else body)
end
