type 'a t = {
  mutable value : 'a;
  mutable old : 'a;
  equal : ('a -> 'a -> bool) option;
  key : (string * ('a -> string)) option;
  node : Scheduler.node;
}

let js = Obj.is_int (Obj.repr 0.5)

let native_same a b =
  let a = Obj.repr a and b = Obj.repr b in
  if Obj.is_int a || Obj.is_int b then a == b
  else
    let tag = Obj.tag a in
    if tag = 253 then Obj.tag b = 253 && (Obj.obj a : float) = Obj.obj b
    else
      a == b
      || (tag = 252 && Obj.tag b = 252 && String.equal (Obj.obj a) (Obj.obj b))

let same a b = if js then a == b else native_same a b

let item_key s = fst (Option.get s.key)

let differs equal a b =
  match equal with
  | None -> not (same a b)
  | Some equal -> ( try not (equal a b) with _ -> true)

let make ?equal ?key value =
  let s = { value; old = value; equal; key; node = Scheduler.make None Scheduler.never } in
  s.node.fn <-
    (fun () ->
      let c = differs equal s.old s.value in
      s.old <- s.value;
      c);
  if Dev.on then Dev.state s.node (fun [@u] () -> Obj.repr s.value);
  s

let quiet_set s value =
  s.value <- value;
  s.old <- value

let peek s =
  Scheduler.pull s.node;
  Scheduler.fresh s.node;
  s.value

let get s =
  if Dev.on && Scheduler.untracked () then Dev.untracked_get (Dev.name_of s.node);
  Scheduler.pull s.node;
  (if s.node.state <> 0 then
     try Scheduler.fresh s.node
     with e ->
       Scheduler.track s.node;
       raise e);
  Scheduler.track s.node;
  s.value

let set s value =
  if differs s.equal s.value value then begin
    s.value <- value;
    Scheduler.changed s.node
  end

let update s f = set s (f s.value)

let computed ?equal compute =
  let node = Scheduler.make None Scheduler.never in
  let value =
    match Scheduler.with_listener (Some node) compute with
    | v -> v
    | exception e ->
        Scheduler.dispose node;
        raise e
  in
  let s = { value; old = value; equal; key = None; node } in
  Scheduler.set_level node;
  let running = ref false in
  node.fn <-
    (fun () ->
      let failed = !running in
      running := true;
      let next = compute () in
      running := false;
      (failed || differs equal s.value next)
      && begin
           s.value <- next;
           true
         end);
  if Dev.on then Dev.state s.node (fun [@u] () -> Obj.repr (peek s));
  s

let dispose_computed s = Scheduler.dispose s.node
