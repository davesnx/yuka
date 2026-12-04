  type (_, _, _) form =
    | Mutation : (_, _, [ `Mutation ]) form
    | Query : (_, _, [ `Query ]) form
    | Form : ('i, 'f) Form_core.t * 'x Codec.t -> ('i, ('x, ('f option * string) list) result, [ `Form ]) form

  type ('i, 'o, 'kind) t = {
    name : string;
    input : 'i Codec.t;
    output : 'o Codec.t;
    form : ('i, 'o, 'kind) form;
  }

  let mutation ~name ~input ~output = { name; input; output; form = Mutation }
  let query ~name ~input ~output = { name; input; output; form = Query }
  let with_form ~name ~input ~output form = { name; input; output; form }
  let name a = a.name
  let input a = a.input
  let output a = a.output
  let form a = a.form

  let send name json k =
    Client.use_actions ();
    !Bridge.send name json k

  type phase = [ `Sending | `Reloading ]
  type entry = { id : int; name : string; json : Json.t; phase : phase }

  (* The mutations and form submits in flight in the browser, with their
     encoded inputs: [`Sending] until the answer, then [`Reloading] after a
     success until the navigation it started ends. *)
  let entries = State.make ([] : entry list)
  let next_id = ref 0

  (* [track name json] records a call; the function it gives takes whether
     the call succeeded, after the caller's callbacks ran (which may start a
     navigation). *)
  let track name json =
    let id = !next_id in
    incr next_id;
    State.update entries (fun l -> l @ [ { id; name; json; phase = `Sending } ]);
    let remove () = State.update entries (List.filter (fun e -> e.id <> id)) in
    fun ok ->
      if not ok then remove ()
      else begin
        State.update entries (List.map (fun e -> if e.id = id then { e with phase = `Reloading } else e));
        Navigation_state.when_idle remove
      end

  type 'i pending = { input : 'i; phase : phase }

  (* A form action's output is its result: field errors are a failure. *)
  let succeeded : type i o kind. (i, o, kind) t -> (o, Status.error) result -> bool =
   fun a r ->
    match (a.form, r) with
    | _, Error _ -> false
    | Form _, Ok o -> ( match o with Ok _ -> true | Error _ -> false)
    | (Mutation | Query), Ok _ -> true

  let start : type i o kind. (i, o, kind) t -> i -> (o, Status.error) result Async.t * (unit -> unit) =
   fun a i ->
    let settled, resolve, _ = Async.make () in
    let live = ref true in
    let json = Codec.encode a.input i in
    let finished =
      match a.form with Query -> ignore | Mutation | Form _ -> if Host.in_browser then track a.name json else ignore
    in
    let stop =
      send a.name json (fun answer ->
          if !live then begin
            live := false;
            let r =
              match answer with
              | Ok j -> Result.map_error (fun m -> Status.Protocol m) (Codec.decode a.output j)
              | Error e -> Error e
            in
            (* After the callbacks, which may start a navigation, also when one raises. *)
            let ok = succeeded a r in
            match resolve r with
            | () -> finished ok
            | exception e ->
                finished ok;
                raise e
          end)
    in
    let abort () =
      if !live then begin
        live := false;
        stop ();
        finished false
      end
    in
    (settled, abort)

  let pending (a : ('i, _, _) t) =
    State.memo (fun () ->
        List.filter_map
          (fun e ->
            if not (String.equal e.name a.name) then None
            else match Codec.decode a.input e.json with Ok input -> Some { input; phase = e.phase } | Error _ -> None)
          (State.get entries))

  let call : type i o kind. (i, o, kind) t -> i -> (o, Status.error) result Async.t =
   fun a i ->
    let settled, abort = start a i in
    (match a.form with Query -> Client.own_call settled abort | Mutation | Form _ -> ());
    settled
