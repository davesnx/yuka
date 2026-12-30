(* Adapted from Solid (solid-js/src/reactive/signal.ts, version 1.9).
   Copyright (c) 2016-2023 Ryan Carniato. MIT licence: see LICENSE.solid. *)

type cell = {
  mutable dispose : unit -> unit;
  mutable prev : cell option;
  mutable next : cell option;
  mutable live : bool;
}

type owner = {
  mutable last : cell option;
  mutable gen : int;
  mutable catch : (exn -> unit) option;
}

let catch o e = match o.catch with Some h -> h e | None -> raise e

type node = {
  mutable first : link option;
  mutable last : link option;
  mutable head : link option;
  mutable tail : link option;
  mutable rest : link option;
  mutable state : int;
  mutable fn : unit -> bool;
  mutable level : int;
  mutable runs : int;
  mutable owner : owner;
  depth : int;
  id : int;
}

and link = {
  src : node;
  dst : node;
  mutable prev : link option;
  mutable next : link option;
  mutable dep : link option;
  mutable at : int;
}

let ids = ref 0
let stack = ref 0
let listener = ref None
let queue = ref []
let depth = ref 0
let never () = false
let no_owner = { last = None; gen = 0; catch = None }

let make owner fn =
  incr ids;
  {
    first = None;
    last = None;
    head = None;
    tail = None;
    rest = None;
    state = 0;
    fn;
    level = 0;
    runs = 0;
    owner;
    depth = !stack;
    id = !ids;
  }

let unlink l =
  let s = l.src in
  (match l.prev with Some p -> p.next <- l.next | None -> s.first <- l.next);
  match l.next with Some n -> n.prev <- l.prev | None -> s.last <- l.prev

let rec unlink_all = function
  | Some l ->
      let d = l.dep in
      unlink l;
      unlink_all d
  | None -> ()

let dispose n =
  unlink_all n.head;
  unlink_all n.rest;
  n.head <- None;
  n.tail <- None;
  n.rest <- None;
  n.fn <- never;
  n.state <- 3

let append dst l =
  l.at <- dst.runs;
  l.dep <- None;
  (match dst.tail with Some t -> t.dep <- Some l | None -> dst.head <- Some l);
  dst.tail <- Some l

let track src =
  match !listener with
  | Some dst when dst.state <> 3 -> (
      match (dst.rest, src.last) with
      | Some l, _ when l.src == src ->
          dst.rest <- l.dep;
          append dst l
      | _, Some l when l.dst == dst && l.at = dst.runs -> ()
      | _, last ->
          let l = { src; dst; prev = last; next = None; dep = None; at = 0 } in
          (match last with Some p -> p.next <- Some l | None -> src.first <- Some l);
          src.last <- Some l;
          append dst l)
  | _ -> ()

let with_listener n f =
  let prev = !listener in
  listener := n;
  match f () with
  | v ->
      listener := prev;
      v
  | exception e ->
      listener := prev;
      raise e

let untrack f = with_listener None f

let set_level n =
  let rec go m = function
    | Some l -> go (if l.src.level > m then l.src.level else m) l.dep
    | None -> m
  in
  n.level <- 1 + go 0 n.head

let rec mark skip n state =
  let rec go = function
    | Some l ->
        let o = l.dst in
        if o.state < state && o != skip then begin
          let was = o.state in
          o.state <- (if was < 0 then 2 else state);
          if was <= 0 then if o.owner != no_owner then queue := o :: !queue else mark skip o 1
        end;
        go l.next
    | None -> ()
  in
  go n.first

let run n =
  let prev = !listener in
  n.rest <- n.head;
  n.head <- None;
  n.tail <- None;
  n.runs <- n.runs + 1;
  n.state <- 0;
  listener := Some n;
  incr stack;
  let changed =
    try n.fn ()
    with e ->
      listener := prev;
      decr stack;
      (match n.tail with Some t -> t.dep <- n.rest | None -> n.head <- n.rest);
      n.rest <- None;
      raise e
  in
  listener := prev;
  decr stack;
  unlink_all n.rest;
  n.rest <- None;
  if n.level = 0 then set_level n;
  if changed then mark (match prev with Some l -> l | None -> n) n 2

let rec fresh n =
  if n.state <> 0 && n.state <> 3 then
    try
      if n.state = 1 then begin
        let rec check = function
          | Some l when n.state = 1 ->
              fresh l.src;
              check l.dep
          | _ -> ()
        in
        check n.head;
        if n.state = 1 then n.state <- 0
      end;
      if n.state = 2 || n.state < 0 then run n
    with e ->
      n.state <- (if n.owner != no_owner then 0 else -1);
      raise e

let rec stale n =
  let rec go = function
    | Some l ->
        let s = l.src in
        if s.state > 0 && s.state < 3 then begin
          s.state <- -1;
          stale s
        end;
        go l.dep
    | None -> ()
  in
  go n.head

let before a b =
  a.depth < b.depth
  || a.depth = b.depth
     && (a.level < b.level || (a.level = b.level && a.id > b.id))

let rec rev_onto acc l = match acc with [] -> l | x :: r -> rev_onto r (x :: l)

let rec merge acc a b =
  match (a, b) with
  | [], l | l, [] -> rev_onto acc l
  | x :: a', y :: b' ->
      if before y x then merge (y :: acc) a b' else merge (x :: acc) a' b

let rec sorted = function
  | a :: (b :: _ as r) -> before a b && sorted r
  | _ -> true

let rec sort = function
  | ([] | [ _ ]) as l -> l
  | l ->
      let rec split a b = function [] -> (a, b) | x :: r -> split b (x :: a) r in
      let a, b = split [] [] l in
      merge [] (sort a) (sort b)

let keep (error : exn option ref) e = match !error with None -> error := Some e | Some _ -> ()

let rec drop = function
  | [] -> ()
  | n :: rest ->
      if n.state <> 3 then begin
        n.state <- 0;
        stale n
      end;
      drop rest

let rec run_all error = function
  | [] -> ()
  | n :: rest ->
      (try fresh n with e -> ( try catch n.owner e with e -> keep error e));
      run_all error rest

let flush () =
  match !queue with
  | [] -> ()
  | _ -> (
      depth := 1;
      let error = ref None and rounds = ref 0 in
      while !queue != [] do
        let q = !queue in
        queue := [];
        if !rounds < 100 then begin
          incr rounds;
          run_all error (if sorted q then q else sort q)
        end
        else begin
          drop q;
          keep error
            (Failure
               "Yuka: an effect or a memo keeps changing a State it reads \
                (more than 100 update rounds in one flush)")
        end
      done;
      depth := 0;
      match !error with Some e -> raise e | None -> ())

let changed n =
  mark n n 2;
  if !depth = 0 then flush ()

let finish () =
  decr depth;
  if !depth = 0 then flush ()

let batch f =
  incr depth;
  match f () with
  | v ->
      finish ();
      v
  | exception e ->
      (try finish () with _ -> ());
      raise e
