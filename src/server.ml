let to_string build =
  Printer.print
    (Printer.session ~streaming:false ~islands_only:true)
    (fun () -> build ())

let import_map_script ?nonce = function
  | [] -> []
  | entries ->
      let imports : Json.t =
        `Assoc (List.map (fun (k, v) -> (k, `String v)) entries)
      in
      [ "<script type=\"importmap\"" ^ Printer.nonce_attr nonce ^ ">"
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

let viewport_meta = "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"

let head ?nonce ~extra ?head ?(html = "") ?(early = false) ?(import_map = []) ?(title = "")
    ?(styles = []) ?(scripts = []) () =
  let attr = Printer.escape ~quote:true in
  let styles =
    List.map
      (fun s -> "<link rel=\"stylesheet\" href=\"" ^ attr s ^ "\">")
      styles
  in
  let scripts =
    List.map
      (fun s ->
        "<script type=\"module\""
        ^ (if early then " async" else "")
        ^ " src=\"" ^ attr s ^ "\"" ^ Printer.nonce_attr nonce ^ "></script>")
      scripts
  in
  String.concat ""
    ([ "<!DOCTYPE html><html";
       html;
       "><head><meta charset=\"utf-8\">"; viewport_meta; "<title>";
       Printer.escape ~quote:false title;
       "</title>" ]
    @ import_map_script ?nonce import_map
    @ [ extra; Option.value head ~default:"" ]
    @ styles @ scripts @ [ "</head><body>" ])

let value_script id (json : Json.t) =
  "<script type=\"application/json\" data-yuka-async=\"" ^ id ^ "\">"
  ^ Json.to_string json ^ "</script>"

let fill_chunk ?nonce id html =
  "<template data-yuka-fill=\"" ^ id ^ "\">" ^ html
  ^ "</template>" ^ Printer.inline_script ?nonce ("__yukaFill(\"" ^ id ^ "\")")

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

let drive ?nonce ?preload ?entry ?current ?(id_prefix = "") ?form ?csrf ?context ?on_ready ?frame ?keep
    ?(shown = false) ~timeout ~sleep build ~on_shell ~on_fill ~on_value =
  let session = Printer.session ~streaming:true ~islands_only:true in
  session.context <- context;
  session.form <- form;
  session.csrf <- csrf;
  session.preload <- preload;
  session.entry <- entry;
  session.current <- current;
  session.id_prefix <- id_prefix;
  session.id_scope <- id_prefix ^ "p-";
  session.nonce <- nonce;
  let frame =
    match frame with
    | Some f -> Some (fun (s : Types.session) -> if s.pending = [] then Some (f ~islands:(s.islands > 0)) else None)
    | None -> None
  in
  let shell = Printer.print ?frame ?keep session (fun () -> build ()) in
  let fills = List.exists is_await session.pending in
  let result, resolve, fail = Async.make () in
  let shown = ref shown in
  let chain = ref (on_shell ~fills ~failed:(fun () -> broken session (List.rev session.pending)) shell) in
  let emit f = chain := Async.bind !chain f in
  let outstanding = ref [] in
  let finished = ref false in
  let on_timeout : (unit -> unit) option ref = ref None in
  let conclude () =
    if not !finished then begin
      finished := true;
      on_timeout := None;
      Async.on_settled !chain (function
        | Async.Done () -> resolve (session.islands > 0)
        | Async.Failed m -> fail m
        | Async.Pending -> ())
    end
  in
  let abort exn =
    if not !finished then begin
      finished := true;
      on_timeout := None;
      let message = Host.exn_to_string exn in
      Async.on_settled !chain (fun _ -> fail message)
    end
  in
  let remove id =
    outstanding := List.filter (fun p -> pending_id p <> id) !outstanding
  in
  let is_outstanding id = List.exists (fun p -> pending_id p = id) !outstanding in
  let held = ref [] and started = ref false and ready = ref false in
  let check_ready () =
    match on_ready with
    | Some on_ready when !started && (not !ready) && !held = [] ->
        ready := true;
        shown := true;
        on_ready ~fills:(List.exists is_await !outstanding) ~failed:(broken session !outstanding)
    | Some _ | None -> ()
  in
  let release id =
    if List.mem id !held then begin
      held := List.filter (fun h -> h <> id) !held;
      check_ready ()
    end
  in
  let rec register ?(ahead = true) () =
    let items = Printer.take_pending session in
    outstanding := !outstanding @ items;
    let failed = if ahead && !shown then broken session items else "" in
    List.iter
      (function
        | Types.Pending_await { id; blocking = `Yes | `Timeout _; _ } when Option.is_some on_ready && not !ready -> held := id :: !held
        | Types.Pending_await _ | Types.Pending_async _ | Types.Pending_answer _ -> ())
      items;
    List.iter
      (fun pending ->
        match pending with
        | Types.Pending_await { id; subscribe; fill; inside_island; blocking; _ } ->
            (match blocking with
            | `Timeout seconds when List.mem id !held -> Async.on_settled (sleep seconds) (fun _ -> release id)
            | `Timeout _ | `Yes | `No -> ());
            subscribe (fun () -> settled_fill id inside_island fill)
        | Types.Pending_async { id; async } ->
            Async.on_settled async (fun status -> settled_value id status)
        | Types.Pending_answer { key; answer } ->
            Async.on_settled answer (fun status -> settled_answer key status))
      items;
    failed
  and check_done () = if !outstanding = [] then conclude ()
  and settled_fill id inside fill =
    if (not !finished) && is_outstanding id then begin
      remove id;
      match fill () with
      | html ->
          let failed = register () in
          let links = Printer.take_answers session ^ Printer.take_links session ^ failed in
          emit (fun () -> on_fill id inside links html);
          check_done ();
          release id
      | exception exn -> abort exn
    end
  and settled_value id status =
    if (not !finished) && is_outstanding id then begin
      remove id;
      let json : Json.t =
        match status with
        | Async.Done v -> `Assoc [ ("ok", v) ]
        | Async.Failed m -> `Assoc [ ("error", `String (Types.async_error ~session:(Some session) id m)) ]
        | Async.Pending -> `Assoc [ ("error", `String "pending") ]
      in
      emit (fun () -> on_value (value_script id json));
      check_done ()
    end
  and settled_answer key status =
    let id = "answer:" ^ key in
    if (not !finished) && is_outstanding id then begin
      remove id;
      let json : Json.t =
        match status with
        | Async.Done j -> j
        | Async.Failed _ | Async.Pending -> timeout_answer ()
      in
      emit (fun () -> on_value (Printer.answer_script key json));
      check_done ()
    end
  in
  let rec expire () =
    match !outstanding with
    | [] -> conclude ()
    | pending :: _ -> (
        remove (pending_id pending);
        match pending with
        | Types.Pending_await { id; fill_failed; inside_island; _ } -> (
            match fill_failed "timeout" with
            | html ->
                let failed = register () in
                let links = Printer.take_answers session ^ Printer.take_links session ^ failed in
                emit (fun () -> on_fill id inside_island links html);
                expire ()
            | exception exn -> abort exn)
        | Types.Pending_async { id; _ } ->
            emit (fun () ->
                on_value (value_script id (`Assoc [ ("error", `String "timeout") ])));
            expire ()
        | Types.Pending_answer { key; _ } ->
            emit (fun () -> on_value (Printer.answer_script key (timeout_answer ())));
            expire ())
  in
  ignore (register ~ahead:false ());
  if !outstanding = [] then conclude ()
  else
    begin
      on_timeout := Some expire;
      Async.on_settled (sleep timeout) (fun _ ->
          match !on_timeout with
          | None -> ()
          | Some f ->
              on_timeout := None;
              f ());
      started := true;
      check_ready ()
    end;
  result

let stream ?head:head_html ?early ?import_map ?(timeout = 10.) ?title ?styles
    ?scripts ?preload ~sleep ~write build =
  let ( >>= ) = Async.bind in
  drive ?preload ~shown:true ~timeout ~sleep
    (fun () -> build ())
    ~on_shell:(fun ~fills ~failed shell ->
      write
        (head ~extra:(if fills then Printer.fill_script else "") ?head:head_html ?early ?import_map ?title
           ?styles ?scripts ())
      >>= fun () -> write (shell ^ failed ()))
    ~on_fill:(fun id _ links html -> write (links ^ fill_chunk id html))
    ~on_value:write
  >>= fun _ -> write "</body></html>"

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

let page ?nonce ?(timeout = 10.) ?(stream = false) ?preload ?entry ?current ?id_prefix ?form ?csrf ?context ?frame ?keep ~sleep build =
  let document = ref "" and values = Buffer.create 64 and streaming = ref false in
  let early = ref [] in
  let writer = ref (fun piece ->
    early := piece :: !early;
    Async.return ())
  in
  let send piece = !writer piece in
  let finished, finish, fail_finished = Async.make () in
  let result, resolve, fail = Async.make () in
  let decided = ref false and driven = ref false and ready = ref None in
  let decide f = if not !decided then begin decided := true; f () end in
  let rest write =
    let flushed = List.fold_left (fun a piece -> Async.bind a (fun () -> write piece)) (Async.return ()) (List.rev !early) in
    early := [];
    writer := (fun piece -> Async.bind flushed (fun () -> write piece));
    let ended, resolve, fail = Async.make () in
    Async.on_settled finished (function
      | Async.Done islands -> Async.on_settled flushed (function Async.Failed m -> fail m | _ -> resolve islands)
      | Async.Failed m -> Async.on_settled flushed (fun _ -> fail m)
      | Async.Pending -> ());
    ended
  in
  let send_shell ~fills ~failed =
    decide (fun () ->
        streaming := true;
        resolve (Streamed { shell = !document ^ Buffer.contents values ^ failed; fills; rest }))
  in
  let driven_result =
    drive ?nonce ?preload ?entry ?current ?id_prefix ?form ?csrf ?context ?frame ?keep ~timeout ~sleep
      ?on_ready:(if stream then Some (fun ~fills ~failed -> if !driven then send_shell ~fills ~failed else ready := Some (fills, failed)) else None)
      (fun () -> build ())
      ~on_shell:(fun ~fills:_ ~failed:_ shell ->
        document := shell;
        Async.return ())
      ~on_fill:(fun id inside links html ->
        if !streaming then Async.bind (if links = "" then Async.return () else send (Value links)) (fun () -> send (Fill (id, html)))
        else begin
          document := fill_marker !document id ~inside html;
          Buffer.add_string values links;
          Async.return ()
        end)
      ~on_value:(fun html ->
        if !streaming then send (Value html)
        else begin
          Buffer.add_string values html;
          Async.return ()
        end)
  in
  driven := true;
  Async.on_settled driven_result (function
    | Async.Done islands ->
        finish islands;
        decide (fun () -> resolve (Settled { body = (match Buffer.contents values with "" -> !document | v -> !document ^ v); islands }))
    | Async.Failed m ->
        fail_finished m;
        decide (fun () -> fail m)
    | Async.Pending -> ());
  Option.iter (fun (fills, failed) -> send_shell ~fills ~failed) !ready;
  result

let settled ?timeout ?preload ?entry ?current ?id_prefix ?form ?csrf ?context ~sleep build =
  Async.map
    (function Settled { body; _ } -> body | Streamed { shell; _ } -> shell)
    (page ?timeout ?preload ?entry ?current ?id_prefix ?form ?csrf ?context ~sleep build)

let normalize path =
  let rec go p =
    if String.length p >= 2 && String.sub p 0 2 = "./" then
      go (String.sub p 2 (String.length p - 2))
    else p
  in
  go path

let preload_urls ?(caller = "Yuka.Server.modules") ~manifest ~base ?metafile ?entry () =
  let ( let* ) = Result.bind in
  let parse what text =
    Result.map_error (fun m -> caller ^ ": bad " ^ what ^ " JSON: " ^ m) (Json.of_string text)
  in
  let rec strings = function
    | [] -> Ok []
    | (name, `String p) :: rest ->
        let* rest = strings rest in
        Ok ((name, normalize p) :: rest)
    | (name, _) :: _ -> Error (caller ^ ": manifest entry " ^ name ^ " is not a string")
  in
  let* paths =
    let* json = parse "manifest" manifest in
    match json with
    | `Assoc fields -> strings fields
    | _ -> Error (caller ^ ": manifest is not an object")
  in
  let* outputs =
    match metafile with
    | None -> Ok None
    | Some text -> (
        let* json = parse "metafile" text in
        match json with
        | `Assoc top -> (
            match List.assoc_opt "outputs" top with
            | Some (`Assoc outs) ->
                Ok
                  (Some
                     (List.filter_map
                        (fun (file, v) ->
                          match v with
                          | `Assoc o ->
                              let entry_point =
                                match List.assoc_opt "entryPoint" o with
                                | Some (`String e) -> Some (normalize e)
                                | _ -> None
                              in
                              let static_imports =
                                match List.assoc_opt "imports" o with
                                | Some (`List imports) ->
                                    List.filter_map
                                      (function
                                        | `Assoc import -> (
                                            match (List.assoc_opt "path" import, List.assoc_opt "kind" import) with
                                            | Some (`String path), Some (`String "import-statement") -> Some path
                                            | _ -> None)
                                        | _ -> None)
                                      imports
                                | _ -> []
                              in
                              Some (file, entry_point, static_imports)
                          | _ -> None)
                        outs))
            | _ -> Error (caller ^ ": metafile has no outputs object"))
        | _ -> Error (caller ^ ": metafile is not an object"))
  in
  Ok (fun name ->
    match List.assoc_opt name paths with
    | None -> []
    | Some path -> (
        match outputs with
        | None -> [ base ^ path ]
        | Some outs -> (
            match List.find_opt (fun (_, entry_point, _) -> entry_point = Some path) outs with
            | None -> []
            | Some (file, _, _) ->
                let rec reach seen file =
                  if List.mem file seen then seen
                  else
                    match List.find_opt (fun (output, _, _) -> output = file) outs with
                    | None -> seen
                    | Some (_, _, static_imports) -> List.fold_left reach (file :: seen) static_imports
                in
                let island = reach [] file in
                let files = match entry with None -> island | Some entry -> reach island entry in
                List.rev files
                |> List.filter (fun output -> Some output <> entry)
                |> List.map (fun output -> base ^ output))))

let reject message = Async.failed (Types.reject message)

let empty_context () : Types.context =
  {
    meth = `GET;
    path = "";
    target = "";
    header = (fun _ -> None);
    body = (fun ~limit:_ -> Async.return (Ok ""));
    session = (fun () -> None);
    log = (fun level m -> try !Types.default_log level m with _ -> ());
    live = (fun name key -> !Bridge.live_state name key);
    backend = None;
    base = "";
    invalidated = ref [];
    queries = ref [];
    add_header = (fun _ -> ());
  }

let current_context () =
  match !(Types.current_session ()) with Some { context = Some c; _ } -> c | _ -> empty_context ()

let call f context x = Async.guard (fun x -> f context x) x

type answer = Output of Json.t | Redirect of Json.t * string | Bad_input of string

let with_redirect j location = match j with `Assoc fields -> `Assoc (fields @ [ ("redirect", `String location) ]) | j -> j

let invalidate (context : Types.context) ?input query =
  let subject = (Action.name query, Option.map (Codec.encode (Action.input query)) input) in
  Kept.invalidate subject;
  if not (List.mem subject !(context.invalidated)) then context.invalidated := !(context.invalidated) @ [ subject ]

let revalidate url = Option.iter Kept.revalidate (Site.strip !Types.config_base url)

let invalidate_field (context : Types.context) : (string * Json.t) list =
  let all = !(context.invalidated) in
  match List.filter (fun (name, input) -> input = None || not (List.mem (name, None) all)) all with
  | [] -> []
  | subjects ->
      [ ("invalidate", `List (List.map (fun (name, input) -> `List (`String name :: Option.to_list input)) subjects)) ]

let registry : (string * (Types.context -> Json.t -> answer Async.t)) list ref = ref []

let find_action name =
  match List.find_opt (fun (n, _) -> String.equal n name) !registry with Some (_, f) -> Some f | None -> None


type failure = Unknown | Bad of string | Refused of string | Broke of string

let run (context : Types.context) name input k =
  match find_action name with
  | None ->
      k (Error Unknown);
      ignore
  | Some handler ->
      context.queries := (name, input) :: !(context.queries);
      let live = ref true in
      Async.on_settled (handler context input) (fun st ->
          if !live then
            match st with
            | Async.Done (Output j) -> k (Ok j)
            | Async.Done (Redirect (j, location)) -> k (Ok (with_redirect j location))
            | Async.Done (Bad_input m) -> k (Error (Bad m))
            | Async.Failed m -> (
                match rejection m with
                | Some message -> k (Error (Refused message))
                | None -> k (Error (Broke m)))
            | Async.Pending -> ());
      fun () -> live := false

let send name input k =
  let context = current_context () in
  run context name input (fun r ->
      k
        (match r with
        | Ok j -> Ok j
        | Error Unknown -> Error Status.Not_found
        | Error (Bad m) -> Error (Status.Rejected ("invalid input: " ^ m))
        | Error (Refused m) -> Error (Status.Rejected m)
        | Error (Broke m) ->
            context.log `Error ("action " ^ name ^ " failed: " ^ m);
            Error Status.Server);
      if Result.is_ok r then !Platform.invalidated (invalidate_field context))

let register action ~decode f encode =
  let name = Action.name action in
  if Option.is_some (find_action name) then
    invalid_arg ("Yuka.Server.Action.implement: already implemented: " ^ name);
  registry :=
    ( name,
      fun context json ->
        match decode json with
        | Error answer -> Async.return answer
        | Ok v ->
            Async.map encode (call f context v) )
    :: !registry;
  Bridge.send := send

let decode_input action json = Result.map_error (fun m -> Bad_input m) (Codec.decode (Action.input action) json)
let implement action f = register action ~decode:(decode_input action) f (fun o -> Output (Codec.encode (Action.output action) o))

type form_outcome = Saved of string option | Unprocessable of (string option * string) list

type form = {
  run : Types.context -> (string * Form_core.input) list -> form_outcome Async.t;
  answer : Types.context -> (string * Form_core.input) list -> answer Async.t;
  upload : int;
}

let forms : (string * form) list ref = ref []
let find_form name = List.assoc_opt name !forms

let implement_form (type i o f) (action : (i, (o, f Form_core.errors) result, [ `Form ]) Action.t) ?redirect
    (f : Types.context -> i -> (o, f Form_core.errors) result Async.t) =
  let (Action.Form (t, _)) = Action.form action in
  let t : (i, f) Form_core.t = t in
  let output = Action.output action in
  let encode result =
    match (result, redirect) with
    | Ok o, Some r -> Redirect (Codec.encode output result, r o)
    | _ -> Output (Codec.encode output result)
  in
  let decode json =
    match Option.map (Form_core.decode t) (Form_core.pairs_of_json json) with
    | Some (Ok input) -> Ok input
    | Some (Error e) -> Error (encode (Error e))
    | None -> decode_input action json
  in
  register action ~decode f encode;
  let run context values =
    match Form_core.decode_inputs t values with
    | Error e -> Async.return (Unprocessable (Form_core.named t e))
    | Ok input ->
        Async.map
          (function
            | Ok o -> Saved (match redirect with Some r -> Some (r o) | None -> None)
            | Error e -> Unprocessable (Form_core.named t e))
          (call f context input)
  in
  let answer context values =
    match Form_core.decode_inputs t values with
    | Error e -> Async.return (encode (Error e))
    | Ok input -> Async.map encode (call f context input)
  in
  forms := (Action.name action, { run; answer; upload = Form_core.upload_limit t }) :: !forms

let max_body = 1_048_576
let upload_limit () = Form_core.add_limit max_body (List.fold_left (fun n (_, form) -> max n form.upload) 0 !forms)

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
  let add_header (r : Types.context) header = r.add_header header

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

let answer_with ?origins ~(context : Types.context) ~live ~name answer =
  let host = context.header "host" in
  let rest () = invalidate_field context @ match live () with Some m -> [ ("live", m) ] | None -> [] in
  let result, resolve, _ = Async.make () in
  Async.on_settled answer (function
    | Async.Done (Bad_input m) -> resolve (action_error 400 ("invalid input: " ^ m))
    | Async.Done (Output j) -> resolve (200, Json.to_string (`Assoc (("ok", j) :: rest ())))
    | Async.Done (Redirect (j, location)) ->
        if local_location ?origins ~host location then
          resolve (200, Json.to_string (`Assoc (("ok", with_redirect j location) :: rest ())))
        else begin
          context.log `Error ("form " ^ name ^ " redirect to " ^ String.escaped location ^ " is not a path on this site");
          resolve (action_error 500 "action failed")
        end
    | Async.Failed m -> (
        match rejection m with
        | Some message -> resolve (action_error 400 message)
        | None ->
            context.log `Error ("action " ^ name ^ " failed: " ^ m);
            resolve (action_error 500 "action failed"))
    | Async.Pending -> ());
  result

let answer_action ?origins ~(context : Types.context) ~live ~name handler body =
  match Json.of_string body with
  | Error m -> Async.return (action_error 400 ("invalid JSON: " ^ m))
  | Ok json -> answer_with ?origins ~context ~live ~name (call handler context json)

let handle_action ~live ~name ~header ~body =
  match accept_action ~name header with
  | Error e -> Async.return e
  | Ok handler -> answer_action ~context:{ (empty_context ()) with header } ~live ~name handler body
