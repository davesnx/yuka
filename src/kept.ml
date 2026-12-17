type page = { headers : (string * string) list; body : string; nonce : string option }
type entry = { page : page; path : string list; queries : (string * string) list; bytes : int; stamp : int; max_age : float option; mutable due : float }

type store = {
  table : (string, entry) Hashtbl.t;
  order : (string * int) Queue.t;
  mutable bytes : int;
  mutable stamp : int;
  mutable generation : int;
}

let s = { table = Hashtbl.create 64; order = Queue.create (); bytes = 0; stamp = 0; generation = 0 }
let generation () = s.generation
let segments path = List.map (Router.decode ~plus:false) (Router.split_path (fst (Router.split_target path)))

let remove key =
  match Hashtbl.find_opt s.table key with
  | Some e ->
      Hashtbl.remove s.table key;
      s.bytes <- s.bytes - e.bytes
  | None -> ()


let due_after now = function Some seconds -> now +. seconds | None -> infinity

let find key =
  Option.map
    (fun e ->
      let now = Host.clock () in
      let stale = now >= e.due in
      if stale then e.due <- due_after now e.max_age;
      (e.page, stale))
    (Hashtbl.find_opt s.table key)

let current (key, stamp) = match Hashtbl.find_opt s.table key with Some e -> e.stamp = stamp | None -> false

let compact () =
  if Queue.length s.order > (2 * Hashtbl.length s.table) + 16 then begin
    let live = Queue.create () in
    Queue.iter (fun item -> if current item then Queue.add item live) s.order;
    Queue.clear s.order;
    Queue.transfer live s.order
  end

let rec evict limit =
  if s.bytes > limit then
    match Queue.take_opt s.order with
    | None -> ()
    | Some item ->
        if current item then remove (fst item);
        evict limit

let add ~limit ~since ?max_age key ~path ~queries page =
  let bytes =
    let size = List.fold_left (fun n (a, b) -> n + String.length a + String.length b) in
    size (size (String.length key + String.length page.body) page.headers) queries
  in
  if bytes > limit then false
  else if since <> s.generation then true
  else begin
    remove key;
    s.stamp <- s.stamp + 1;
    Hashtbl.replace s.table key { page; path = segments path; queries; bytes; stamp = s.stamp; max_age; due = due_after (Host.clock ()) max_age };
    s.bytes <- s.bytes + bytes;
    Queue.add (key, s.stamp) s.order;
    evict limit;
    compact ();
    true
  end

let drop hit =
  s.generation <- s.generation + 1;
  List.iter remove (Hashtbl.fold (fun key e keys -> if hit e then key :: keys else keys) s.table []);
  compact ()

let invalidate (name, input) =
  let key = Option.map Json.to_key input in
  drop (fun e ->
      List.exists
        (fun (n, k) -> String.equal n name && match key with Some key -> String.equal k key | None -> true)
        e.queries)

let revalidate path =
  let path = segments path in
  drop (fun e -> e.path = path)
