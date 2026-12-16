  type (_, _, _) form =
    | Mutation : (_, _, [ `Mutation ]) form
    | Query : (_, _, [ `Query ]) form
    | Form : ('i, 'f) Form_core.t * 'x Codec.t -> ('i, ('x, ('f option * string) list) result, [ `Form ]) form

  type 'i pending = { input : 'i; phase : [ `Sending | `Reloading ] }

  type ('i, 'o, 'kind) t = {
    name : string;
    input : 'i Codec.t;
    output : 'o Codec.t;
    form : ('i, 'o, 'kind) form;
    calls : 'i pending list State.t;
  }

  let with_form ~name ~input ~output form = { name; input; output; form; calls = State.make [] }
  let mutation ~name ~input ~output = with_form ~name ~input ~output Mutation
  let query ~name ~input ~output = with_form ~name ~input ~output Query
  let name a = a.name
  let input a = a.input
  let output a = a.output
  let form a = a.form

  let send name json k =
    Client.use_actions ();
    !Bridge.send name json k

  let read decode j =
    match decode j with
    | Ok v -> Ok v
    | Error m -> Error (Status.Protocol m)
    | exception e -> Error (Status.Protocol (Host.exn_to_string e))

  let track a input =
    let write f = Scheduler.batch_reported (fun () -> State.update a.calls f) in
    let remove call = write (List.filter (fun c -> c != call)) in
    let sending = { input; phase = `Sending } in
    write (fun calls -> calls @ [ sending ]);
    fun ok callbacks ->
      if ok then begin
        let reloading = { input; phase = `Reloading } in
        write (List.map (fun c -> if c == sending then reloading else c));
        let finish () = Navigation_state.when_idle (fun () -> remove reloading) in
        match callbacks () with
        | () -> finish ()
        | exception e ->
            finish ();
            raise e
      end
      else begin
        remove sending;
        callbacks ()
      end

  let succeeded : type i o kind. (i, o, kind) t -> (o, Status.error) result -> bool =
   fun a r ->
    match (a.form, r) with
    | _, Error _ -> false
    | Form _, Ok o -> Result.is_ok o
    | (Mutation | Query), Ok _ -> true

  let start : type i o kind. (i, o, kind) t -> i -> (o, Status.error) result Async.t * (unit -> unit) =
   fun a i ->
    let settled, resolve, _ = Async.make () in
    let live = ref true in
    let json = Codec.encode a.input i in
    let settle =
      match a.form with
      | (Mutation | Form _) when Host.in_browser -> track a i
      | Query | Mutation | Form _ -> fun _ callbacks -> callbacks ()
    in
    let send =
      match (a.form, !(Bridge.reading ())) with
      | Query, Some read -> read send
      | _ -> send
    in
    let stop =
      send a.name json (fun answer ->
          if !live then begin
            live := false;
            let r = Result.bind answer (read (Codec.decode a.output)) in
            settle (succeeded a r) (fun () -> resolve r)
          end)
    in
    let abort () =
      if !live then begin
        live := false;
        stop ();
        settle false ignore
      end
    in
    (settled, abort)

  let pending a =
    match !Types.hydrating_island with
    | None -> State.read_only a.calls
    | Some _ ->
        let hydrated = State.make false in
        Scheduler.after (fun () -> State.set hydrated true);
        State.memo (fun () -> if State.get hydrated then State.get a.calls else [])

  let call : type i o kind. (i, o, kind) t -> i -> (o, Status.error) result Async.t =
   fun a i ->
    let settled, abort = start a i in
    (match a.form with Query -> Client.own_call settled abort | Mutation | Form _ -> ());
    settled
