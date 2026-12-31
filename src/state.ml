type ('a, 'access) signal = 'a Signal.t
type 'a t = ('a, [ `Write ]) signal
type 'a read = ('a, [ `Read ]) signal

let make ?equal value = Signal.make ?equal value
let get = Signal.get
let peek = Signal.peek

let set (s : _ t) value =
  Scheduler.check_write s.node;
  (match s.key with
  | Some (key, key_of) when key_of value <> key -> invalid_arg ("Yuka.State.List: changed key " ^ key)
  | _ -> ());
  Signal.set s value

let update s f = set s (f s.value)

let debug_name name (s : (_, _) signal) =
  if Dev.on then Dev.name s.node ("State `" ^ name ^ "`");
  s

external read_only : 'a t -> 'a read = "%identity"

let reducer ?equal reduce initial =
  let s = make ?equal initial in
  (read_only s, fun action -> update s (fun value -> reduce value action))

let runtime_untrack = Scheduler.untrack
let untrack = Scheduler.quiet

let memo ?equal f =
  let s = Signal.computed ?equal f in
  Base.own (fun () -> Signal.dispose_computed s);
  s

let waiting = ref []
let frame = ref false
let after_paint_running = ref false

let run_waiting () =
  frame := false;
  let jobs = List.rev !waiting in
  waiting := [];
  after_paint_running := true;
  match Scheduler.batch (fun () -> List.iter (fun job -> job ()) jobs) with
  | () -> after_paint_running := false
  | exception e ->
      after_paint_running := false;
      raise e

let after_paint job =
  if not !frame then begin
    let task () =
      let (_ : unit -> unit) = Host.set_timeout 0 run_waiting in
      ()
    in
    if !Base.in_frame then task ()
    else begin
      let stop = ref ignore in
      stop :=
        Host.on_frame (fun _ ->
            !stop ();
            task ())
    end;
    frame := true
  end;
  waiting := job :: !waiting

let deferred ?equal (source : (_, _) signal) =
  if not Host.in_browser then memo ?equal (fun () -> get source)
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
      if !live then
        match Signal.peek source with
        | value -> Signal.set s value
        | exception _ -> ()
    in
    watch.level <- -1;
    watch.fn <-
      (fun () ->
        let value = get source in
        if (not !queued) && Signal.differs s.equal s.value value then begin
          after_paint job;
          queued := true
        end;
        false);
    watch.owner <- !(Base.current_owner ());
    Base.own (fun () ->
        live := false;
        Scheduler.dispose watch);
    s
  end

let select_with_size (source : (_, _) signal) =
  let watch =
    Scheduler.make (Some (Scheduler.mine Scheduler.selects)) Scheduler.never
  in
  let current =
    match Scheduler.with_listener (Some watch) (fun () -> get source) with
    | value -> ref value
    | exception e ->
        Scheduler.dispose watch;
        raise e
  in
  let keys = Host.keyed Signal.same and limit = ref 16 and live = ref true in
  let write key answer =
    match Host.keyed_get keys key with Some s -> Signal.set s answer | None -> ()
  in
  watch.level <- -1;
  watch.fn <-
    (fun () ->
      let value = get source and prev = !current in
      if not (Signal.same prev value) then begin
        current := value;
        write prev false;
        write value true
      end;
      false);
  watch.owner <- !(Base.current_owner ());
  Base.own (fun () ->
      live := false;
      Scheduler.dispose watch;
      Host.keyed_clear keys);
  let entry key =
    match Host.keyed_get keys key with
    | Some s -> s
    | None ->
        if Host.keyed_size keys >= !limit then begin
          Host.keyed_keep keys (fun (s : bool Signal.t) -> s.node.first != None);
          let size = Host.keyed_size keys in
          limit := if size > 8 then 2 * size else 16
        end;
        let s = Signal.make (Signal.same !current key) in
        Host.keyed_set keys key s;
        s
  in
  let read key =
    if
      !live
      && !(Scheduler.listener ()) != None
      && Signal.same key key
      && (Scheduler.js || (watch.id > !Scheduler.sealed && not !(Base.server_rendering ())))
    then begin
      (try Scheduler.fresh watch with _ -> ());
      Signal.get (entry key)
    end
    else Signal.same (if !live then get source else !current) key
  in
  (read, fun () -> Host.keyed_size keys)

let select source = fst (select_with_size source)

module List = struct
  type 'a item = 'a t

  type 'a t = {
    key_of : 'a -> string;
    equal : ('a -> 'a -> bool) option;
    order : 'a item list Signal.t;
    mutable index : 'a item Host.table;
  }

  let items t = read_only t.order
  let check_write t = Scheduler.check_write t.order.node
  let missing key = invalid_arg ("Yuka.State.List: unknown key " ^ key)

  let find t key =
    ignore (get t.order);
    Host.table_get t.index key

  let require t key =
    match Host.table_get t.index key with Some item -> item | None -> missing key

  let unique index key =
    if Host.table_has index key then invalid_arg ("Yuka.State.List: duplicate key " ^ key)

  let new_item key_of equal key value = Signal.make ?equal ~key:(key, key_of) value

  let build key_of item_for values =
    let index = Host.table () in
    let items =
      List.map
        (fun value ->
          let key = key_of value in
          unique index key;
          let item = item_for key value in
          Host.table_set index key item;
          item)
        values
    in
    (index, items)

  let make ?equal ~key values =
    let index, items = build key (new_item key equal) values in
    { key_of = key; equal; order = make ~equal:(List.equal ( == )) items; index }

  let place before row rows =
    match before with
    | None -> rows @ [ row ]
    | Some key ->
        let rec go prev = function
          | [] -> missing key
          | r :: _ as rest when Signal.item_key r = key -> List.rev_append prev (row :: rest)
          | r :: rest -> go (r :: prev) rest
        in
        go [] rows

  let insert ?before t value =
    check_write t;
    let key = t.key_of value in
    unique t.index key;
    let row = new_item t.key_of t.equal key value in
    let next = place before row t.order.value in
    Host.table_set t.index key row;
    Signal.set t.order next

  let without t row = List.filter (fun r -> r != row) t.order.value

  let remove t key =
    check_write t;
    let next = without t (require t key) in
    Host.table_delete t.index key;
    Signal.set t.order next

  let move_before t key ~before =
    check_write t;
    let row = require t key in
    if key <> before then Signal.set t.order (place (Some before) row (without t row))

  let reset t values =
    check_write t;
    let old = t.index in
    let retain key value =
      match Host.table_get old key with Some item -> item | None -> new_item t.key_of t.equal key value
    in
    let index, items = build t.key_of retain values in
    Scheduler.batch (fun () ->
        t.index <- index;
        Signal.set t.order items;
        List.iter2 (fun item value -> if Host.table_has old (Signal.item_key item) then Signal.set item value) items values)
end

let on_change ?equal (state : (_, _) signal) f =
  let prev = ref (Signal.peek state) and first = ref true in
  Base.Effect.after (fun () ->
      let next = Signal.get state in
      let created = !first && not (Signal.differs None !prev next) in
      first := false;
      if (not created) && Signal.differs equal !prev next then begin
        let p = !prev in
        prev := next;
        Scheduler.untrack (fun () ->
            if Dev.on then Scheduler.body := false;
            f ~prev:p ~next)
      end)

external signal : ('a, _) signal -> 'a Signal.t = "%identity"
external of_signal : 'a Signal.t -> ('a, _) signal = "%identity"
