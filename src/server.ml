let to_string build =
  Printer.print
    (Printer.session ~streaming:false ~islands_only:true)
    (fun () -> build ())

let import_map_script = function
  | [] -> []
  | entries ->
      let imports : Json.t =
        `Assoc (List.map (fun (k, v) -> (k, `String v)) entries)
      in
      [ "<script type=\"importmap\">"
        ^ Json.to_string (`Assoc [ ("imports", imports) ])
        ^ "</script>" ]

let import_map ~url packages =
  let url =
    if String.length url > 0 && url.[String.length url - 1] = '/' then
      String.sub url 0 (String.length url - 1)
    else url
  in
  List.map
    (fun pkg -> (pkg ^ "/", url ^ "/node_modules/" ^ pkg ^ "/"))
    packages

let head ~extra ~head ~import_map ~title ~styles =
  let style s = "<link rel=\"stylesheet\" href=\"" ^ Printer.escape ~quote:true s ^ "\">" in
  String.concat ""
    ([ "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>"; Printer.escape ~quote:false title; "</title>" ]
    @ import_map_script import_map
    @ [ extra; head ]
    @ List.map style styles
    @ [ "</head><body>" ])

let value_script id (json : Json.t) =
  "<script type=\"application/json\" data-yuka-async=\"" ^ id ^ "\">"
  ^ Json.to_string json ^ "</script>"

let fill_chunk id html =
  "<template data-yuka-fill=\"" ^ id ^ "\">" ^ html
  ^ "</template><script>__yukaFill(\"" ^ id ^ "\")</script>"

let rejection = Types.rejection

let timeout_answer () : Json.t =
  Answers.to_json (Error (Status.Network "timeout"))

let pending_id = function
  | Types.Pending_await { id; _ } | Types.Pending_async { id; _ } -> id
  | Types.Pending_answer { key; _ } -> "answer:" ^ key

let is_await = function Types.Pending_await _ -> true | Types.Pending_async _ | Types.Pending_answer _ -> false

let broken session items =
  String.concat ""
    (List.filter_map
       (function
         | Types.Pending_await { id; fill_broken; _ } ->
             let html =
               match fill_broken () with
               | html -> html
               | exception e ->
                   (try Types.log_in (Some session) `Error ("await " ^ id ^ " failed view failed: " ^ Host.exn_to_string e)
                    with _ -> ());
                   ""
             in
             Some ("<template data-yuka-failed=\"" ^ id ^ "\">" ^ html ^ "</template>")
         | Types.Pending_async _ | Types.Pending_answer _ -> None)
       items)

let find_from text part from =
  let n = String.length part in
  let rec at i =
    if i + n > String.length text then None
    else if String.sub text i n = part then Some i
    else at (i + 1)
  in
  at from

let fill_marker doc id ~inside html =
  let start_marker = "<!--[" ^ id ^ "-->" in
  match find_from doc start_marker 0 with
  | None -> doc
  | Some start ->
      let content = start + String.length start_marker in
      let rec close depth from =
        match find_from doc "<!--" from with
        | None -> String.length doc
        | Some i ->
            let at part =
              i + String.length part <= String.length doc
              && String.sub doc i (String.length part) = part
            in
            if at "<!--]-->" then
              if depth = 1 then i else close (depth - 1) (i + 8)
            else if at "<!--[" then close (depth + 1) (i + 5)
            else close depth (i + 4)
      in
      let stop = close 1 content in
      let opening = if inside then "<!--[-->" else "" in
      let closing = if inside then 0 else min 8 (String.length doc - stop) in
      String.sub doc 0 start ^ opening ^ html
      ^ String.sub doc (stop + closing) (String.length doc - stop - closing)

type piece = Fill of string * string | Value of string

type page =
  | Settled of { body : string; islands : bool }
  | Streamed of { shell : string; fills : bool; rest : (piece -> unit Async.t) -> bool Async.t }

let line (json : Json.t) = Json.to_string json ^ "\n"
let part id html = line (`List [ `String id; `String html ])

let page ~timeout ~stream ?preload ?entry ?(id_prefix = "") ?(route_printed = false) ?form ?csrf ~context ~current ?frame
    ?keep ~sleep build =
  let session = Printer.session ~streaming:true ~islands_only:true in
  session.context <- Some context;
  session.form <- form;
  session.csrf <- csrf;
  session.preload <- preload;
  session.entry <- entry;
  session.current <- Some current;
  session.id_prefix <- id_prefix;
  session.route_printed <- route_printed;
  session.id_scope <- id_prefix ^ "p-";
  let frame =
    Option.map (fun f (s : Types.session) -> if s.pending = [] then Some (f ~islands:(s.islands > 0)) else None) frame
  in
  let document = ref (Printer.print ?frame ?keep session build) and values = Buffer.create 64 in
  let result, resolve, fail = Async.make () in
  let ended, finish, fail_ended = Async.make () in
  let written = ref (Async.return ()) and early = ref [] and writer = ref None in
  let send piece =
    match !writer with
    | None -> early := piece :: !early
    | Some write -> written := Async.bind !written (fun () -> write piece)
  in
  let rest write =
    writer := Some write;
    List.iter send (List.rev !early);
    early := [];
    let r, resolve, fail = Async.make () in
    Async.on_result ended (fun outcome ->
        Async.on_result !written (fun w ->
            match (outcome, w) with
            | Ok islands, Ok () -> resolve islands
            | Error m, _ | Ok _, Error m -> fail m));
    r
  in
  let outstanding = ref [] and held = ref [] in
  let started = ref false and streaming = ref false and finished = ref false in
  let on_timeout = ref ignore in
  let close f =
    if not !finished then begin
      finished := true;
      on_timeout := ignore;
      f ()
    end
  in
  let conclude () =
    close (fun () ->
        let islands = session.islands > 0 in
        if !streaming then finish islands
        else resolve (Settled { body = (match Buffer.contents values with "" -> !document | v -> !document ^ v); islands }))
  in
  let abort exn = close (fun () -> (if !streaming then fail_ended else fail) (Host.exn_to_string exn)) in
  let script html = if !streaming then send (Value html) else Buffer.add_string values html in
  let start_stream () =
    if stream && !started && (not !streaming) && (not !finished) && !held = [] then begin
      streaming := true;
      let shell = !document ^ Buffer.contents values ^ broken session !outstanding in
      resolve (Streamed { shell; fills = List.exists is_await !outstanding; rest })
    end
  in
  let release id =
    if List.mem id !held then begin
      held := List.filter (fun h -> h <> id) !held;
      start_stream ()
    end
  in
  let take id k =
    if (not !finished) && List.exists (fun p -> pending_id p = id) !outstanding then begin
      outstanding := List.filter (fun p -> pending_id p <> id) !outstanding;
      k ()
    end
  in
  let rec register () =
    let items = Printer.take_pending session in
    outstanding := !outstanding @ items;
    let failed = if !streaming then broken session items else "" in
    List.iter
      (function
        | Types.Pending_await { id; blocking = `Yes | `Timeout _; _ } when stream && not !streaming -> held := id :: !held
        | Types.Pending_await _ | Types.Pending_async _ | Types.Pending_answer _ -> ())
      items;
    List.iter
      (fun pending ->
        let settled k = take (pending_id pending) k in
        let value html =
          script html;
          check_done ()
        in
        match pending with
        | Types.Pending_await { id; subscribe; fill; inside_island; blocking; _ } ->
            (match blocking with
            | `Timeout seconds when List.mem id !held -> Async.on_settled (sleep seconds) (fun _ -> release id)
            | `Timeout _ | `Yes | `No -> ());
            subscribe (fun () ->
                settled (fun () ->
                    print id inside_island fill (fun () ->
                        check_done ();
                        release id)))
        | Types.Pending_async { id; async } ->
            Async.on_result async (fun r ->
                settled (fun () ->
                    value
                      (value_script id
                         (match r with
                         | Ok v -> `Assoc [ ("ok", v) ]
                         | Error m -> `Assoc [ ("error", `String (Types.async_error ~session:(Some session) id m)) ]))))
        | Types.Pending_answer { key; answer } ->
            Async.on_result answer (fun r ->
                settled (fun () ->
                    value (Printer.answer_script key (match r with Ok j -> j | Error _ -> timeout_answer ())))))
      items;
    failed
  and check_done () = if !outstanding = [] then conclude ()
  and print id inside render next =
    match render () with
    | html ->
        let failed = register () in
        let links = Printer.take_answers session ^ Printer.take_links session ^ failed in
        if links <> "" then script links;
        if !streaming then send (Fill (id, html)) else document := fill_marker !document id ~inside html;
        next ()
    | exception exn -> abort exn
  in
  let rec expire () =
    match !outstanding with
    | [] -> conclude ()
    | pending :: _ ->
        take (pending_id pending) (fun () ->
            match pending with
            | Types.Pending_await { id; fill_failed; inside_island; _ } ->
                print id inside_island (fun () -> fill_failed "timeout") expire
            | Types.Pending_async { id; _ } ->
                script (value_script id (`Assoc [ ("error", `String "timeout") ]));
                expire ()
            | Types.Pending_answer { key; _ } ->
                script (Printer.answer_script key (timeout_answer ()));
                expire ())
  in
  ignore (register ());
  if !outstanding = [] then conclude ()
  else begin
    on_timeout := expire;
    Async.on_settled (sleep timeout) (fun _ -> !on_timeout ());
    started := true;
    start_stream ()
  end;
  result

let normalize path =
  let rec go p =
    if String.length p >= 2 && String.sub p 0 2 = "./" then
      go (String.sub p 2 (String.length p - 2))
    else p
  in
  go path

let parse ~caller what text = Result.map_error (fun m -> caller ^ ": bad " ^ what ^ " JSON: " ^ m) (Json.of_string text)

let manifest_paths ~caller text =
  let ( let* ) = Result.bind in
  let* json = parse ~caller "manifest" text in
  let rec strings = function
    | [] -> Ok []
    | (name, `String p) :: rest -> Result.map (fun rest -> (name, normalize p) :: rest) (strings rest)
    | (name, _) :: _ -> Error (caller ^ ": manifest entry " ^ name ^ " is not a string")
  in
  match json with `Assoc fields -> strings fields | _ -> Error (caller ^ ": manifest is not an object")

type output = { file : string; entry_point : string option; imports : string list }

let output (file, (json : Json.t)) =
  let fields = function `Assoc fields -> fields | _ -> [] in
  let static_import import =
    let import = fields import in
    match (List.assoc_opt "path" import, List.assoc_opt "kind" import) with
    | Some (`String path), Some (`String "import-statement") -> Some path
    | _ -> None
  in
  let json = fields json in
  {
    file;
    entry_point = (match List.assoc_opt "entryPoint" json with Some (`String e) -> Some (normalize e) | _ -> None);
    imports = (match List.assoc_opt "imports" json with Some (`List l) -> List.filter_map static_import l | _ -> []);
  }

let outputs ~caller metafile =
  Result.bind (parse ~caller "metafile" metafile) (function
    | `Assoc top -> (
        match List.assoc_opt "outputs" top with
        | Some (`Assoc outs) -> Ok (List.map output outs)
        | _ -> Error (caller ^ ": metafile has no outputs object"))
    | _ -> Error (caller ^ ": metafile is not an object"))

let module_preload ~caller ~manifest ~base =
  Result.map
    (fun paths name -> match List.assoc_opt name paths with Some path -> [ base ^ path ] | None -> [])
    (manifest_paths ~caller manifest)

let bundle_preload ~caller ~manifest ~base ~entry outputs =
  let rec reach seen file =
    if List.mem file seen then seen
    else
      match List.find_opt (fun o -> String.equal o.file file) outputs with
      | None -> seen
      | Some o -> List.fold_left reach (file :: seen) o.imports
  in
  let island path = List.find_opt (fun o -> o.entry_point = Some path) outputs in
  Result.map
    (fun paths name ->
      match Option.bind (List.assoc_opt name paths) island with
      | None -> []
      | Some { file; _ } ->
          List.rev (reach (reach [] file) entry)
          |> List.filter (fun file -> not (String.equal file entry))
          |> List.map (fun file -> base ^ file))
    (manifest_paths ~caller manifest)

let reject message = Async.failed (Types.reject message)

let empty_context () : Types.context =
  {
    meth = `GET;
    path = "";
    target = "";
    header = (fun _ -> None);
    body = (fun ~limit:_ -> Async.return (Ok ""));
    session = (fun () -> None);
    log = (fun level m -> !Types.default_log level m);
    live = (fun name key -> !Bridge.live_state name key);
    backend = None;
    base = "";
  }

let current_context () =
  match !(Types.current_session ()) with Some { context = Some c; _ } -> c | _ -> empty_context ()

let call f context x = Async.guard (fun x -> f context x) x

type form_outcome = Saved of string option | Unprocessable of (string option * string) list
type answer = { output : Json.t; redirect : string option }

type implementation = {
  answer : Types.context -> Json.t -> (answer, string) result Async.t;
  post : (Types.context -> (string * string) list -> form_outcome Async.t) option;
}

let registry : (string * implementation) list ref = ref []
let find_action name = List.assoc_opt name !registry
let find_form name = Option.bind (find_action name) (fun i -> i.post)

let outcome name (context : Types.context) = function
  | Ok (Ok answer) -> Ok answer
  | Ok (Error m) -> Error (Status.Rejected ("invalid input: " ^ m))
  | Error m -> (
      match rejection m with
      | Some shown -> Error (Status.Rejected shown)
      | None ->
          context.log `Error ("action " ^ name ^ " failed: " ^ m);
          Error Status.Server)

let answer_json { output; redirect } =
  match (output, redirect) with
  | `Assoc fields, Some location -> `Assoc (fields @ [ ("redirect", `String location) ])
  | j, _ -> j

let send name input k =
  let context = current_context () in
  match find_action name with
  | None ->
      k (Error Status.Not_found);
      ignore
  | Some { answer; _ } ->
      let live = ref true in
      Async.on_result (answer context input) (fun r -> if !live then k (Result.map answer_json (outcome name context r)));
      fun () -> live := false

let register ?post action f encode =
  let name = Action.name action in
  if Option.is_some (find_action name) then
    invalid_arg ("Yuka.Server.Action.implement: already implemented: " ^ name);
  let answer context json =
    match Codec.decode (Action.input action) json with
    | Error m -> Async.return (Error m)
    | Ok v -> Async.map (fun o -> Ok (encode o)) (call f context v)
  in
  registry := (name, { answer; post }) :: !registry;
  Bridge.send := send

let implement action f = register action f (fun o -> { output = Codec.encode (Action.output action) o; redirect = None })

let implement_form (type i o f) (action : (i, (o, f Form_core.errors) result, [ `Form ]) Action.t) ?redirect
    (f : Types.context -> i -> (o, f Form_core.errors) result Async.t) =
  let (Action.Form (t, _)) = Action.form action in
  let t : (i, f) Form_core.t = t in
  let redirect o = Option.map (fun r -> r o) redirect in
  let encode result =
    { output = Codec.encode (Action.output action) result; redirect = Result.fold ~ok:redirect ~error:(fun _ -> None) result }
  in
  let post context values =
    match Form_core.decode t values with
    | Error e -> Async.return (Unprocessable (Form_core.named t e))
    | Ok input ->
        Async.map
          (function Ok o -> Saved (redirect o) | Error e -> Unprocessable (Form_core.named t e))
          (call f context input)
  in
  register ~post action f encode

let max_body = 1_048_576

let read_once read =
  let first = ref None in
  fun ~limit ->
    let read =
      match !first with
      | Some r -> r
      | None ->
          let r = Async.map (function Some s -> Ok s | None -> Error `Too_large) (read ~limit) in
          first := Some r;
          r
    in
    Async.map (function Ok s when String.length s > limit -> Error `Too_large | r -> r) read

module Request = struct
  let header (r : Types.context) = r.header
  let session (r : Types.context) = r.session ()
  let meth (r : Types.context) = r.meth
  let path (r : Types.context) = r.path
  let target (r : Types.context) = r.target
  let query (r : Types.context) = Router.query r.target
  let query_param r name = match Router.search (query r) name with v :: _ -> Some v | [] -> None

  let cookie (r : Types.context) name =
    let unquote v =
      let n = String.length v in
      if n >= 2 && v.[0] = '"' && v.[n - 1] = '"' then String.sub v 1 (n - 2) else v
    in
    match r.header "cookie" with
    | Some h ->
        List.find_map
          (fun pair ->
            match Router.cut pair '=' with
            | k, Some v when String.equal (String.trim k) name -> Some (unquote (String.trim v))
            | _ -> None)
          (String.split_on_char ';' h)
    | None -> None

  let body (r : Types.context) ~limit = r.body ~limit

  let json ?(limit = max_body) (r : Types.context) codec =
    Async.map
      (function
        | Error `Too_large -> Error `Too_large
        | Ok text -> (
            match Json.of_string text with
            | Error m -> Error (`Invalid_json m)
            | Ok j -> Result.map_error (fun m -> `Invalid_value m) (Codec.decode codec j)))
      (r.body ~limit)
end

let authority url =
  match String.index_opt url ':' with
  | Some i when i + 3 <= String.length url && String.sub url (i + 1) 2 = "//" ->
      let rest = String.sub url (i + 3) (String.length url - i - 3) in
      let stop =
        Option.value ~default:(String.length rest)
          (String.index_opt (String.map (function '?' | '#' -> '/' | c -> c) rest) '/')
      in
      Some (String.sub rest 0 stop)
  | _ -> None

let same_origin ~origin ~host =
  match (authority origin, host) with
  | Some a, Some h -> String.equal (String.lowercase_ascii a) (String.lowercase_ascii h)
  | _ -> false

let origin_of url =
  match authority url with
  | Some a -> Some (String.lowercase_ascii (String.sub url 0 (String.index url ':') ^ "://" ^ a))
  | None -> None

let allowed_origin ?origins ~host url =
  match origins with
  | None -> same_origin ~origin:url ~host
  | Some list -> (
      match origin_of url with
      | Some o -> List.exists (fun x -> String.equal (String.lowercase_ascii x) o) list
      | None -> false)

let trusted_origin ?origins header =
  match header "origin" with
  | Some origin -> allowed_origin ?origins ~host:(header "host") origin
  | None -> header "sec-fetch-site" = Some "same-origin"

let local_location ?origins ~host location =
  (not (String.exists (fun c -> c < ' ' || c = '\127') location))
  &&
  match location with
  | "" -> false
  | l when l.[0] = '/' -> not (String.length l > 1 && (l.[1] = '/' || l.[1] = '\\'))
  | l ->
      let n = String.length l in
      (Url.has_scheme l ~from:0 ~until:n "http:" || Url.has_scheme l ~from:0 ~until:n "https:")
      && allowed_origin ?origins ~host l

let media_type = function
  | None -> None
  | Some ct -> Some (String.lowercase_ascii (String.trim (List.hd (String.split_on_char ';' ct))))

let is_json ct = media_type ct = Some "application/json"
let action_error status message = (status, Json.to_string (`Assoc [ ("error", `String message) ]))

let accept_action ?origins ~name header =
  if not (trusted_origin ?origins header) then Error (action_error 403 "origin mismatch")
  else
    match find_action name with
    | None -> Error (action_error 404 ("unknown action " ^ name))
    | Some handler ->
        if is_json (header "content-type") then Ok handler
        else Error (action_error 415 "content type must be application/json")

let answer_action ?origins ~(context : Types.context) ~live ~name handler body =
  let host = context.header "host" in
  let live () = match live () with Some m -> [ ("live", m) ] | None -> [] in
  match Json.of_string body with
  | Error m -> Async.return (action_error 400 ("invalid JSON: " ^ m))
  | Ok json ->
      let result, resolve, _ = Async.make () in
      Async.on_result (call handler.answer context json) (fun r ->
          resolve
            (match outcome name context r with
            | Ok { redirect = Some location; _ } when not (local_location ?origins ~host location) ->
                context.log `Error
                  ("form " ^ name ^ " redirect to " ^ String.escaped location ^ " is not a path on this site");
                action_error 500 "action failed"
            | Ok answer -> (200, Json.to_string (`Assoc (("ok", answer_json answer) :: live ())))
            | Error (Status.Rejected m) -> action_error 400 m
            | Error (Status.Forbidden | Not_found | Server | Network _ | Protocol _) -> action_error 500 "action failed"));
      result
