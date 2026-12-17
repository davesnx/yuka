  type 'a status = Pending | Done of 'a | Failed of string

  type 'a t = {
    mutable status : 'a status;
    mutable waiters : ('a status -> unit) list;
  }

  let settle t st =
    match t.status with
    | Pending ->
        t.status <- st;
        let waiters = List.rev t.waiters in
        t.waiters <- [];
        List.iter (fun w -> w st) waiters
    | _ -> ()

  let make () =
    let t = { status = Pending; waiters = [] } in
    (t, (fun v -> settle t (Done v)), fun e -> settle t (Failed e))

  let return v = { status = Done v; waiters = [] }
  let failed e = { status = Failed e; waiters = [] }
  let status t = t.status

  let on_settled t f =
    match t.status with
    | Pending -> t.waiters <- f :: t.waiters
    | st -> f st

  let on_result t f =
    on_settled t (function
      | Pending -> ()
      | Done v -> f (Ok v)
      | Failed m -> f (Error m))

  let bind t f =
    let r, resolve, fail = make () in
    on_settled t (function
      | Pending -> ()
      | Failed e -> fail e
      | Done v -> (
          match f v with
          | next ->
              on_settled next (function
                | Pending -> ()
                | Failed e -> fail e
                | Done x -> resolve x)
          | exception e -> fail (Host.exn_to_string e)));
    r

  let map f t = bind t (fun v -> return (f v))

  let watch t =
    let s = State.make t.status in
    on_settled t (fun st -> State.set s st);
    State.read_only s

  let guard f x = match f x with a -> a | exception e -> failed (Host.exn_to_string e)

  type waiter = { wait : 'a. 'a t -> ('a -> unit) -> bool }

  let waiter = ref { wait = (fun _ _ -> false) }
