type server
type client
type event = Host.event
type trigger = [ `Idle | `Visible | `Interaction ]
type start = [ `Load | trigger | `Lazy of trigger ]
type log_level = [ `Error | `Warn | `Info | `Debug ]
type backend = ..


  type node =
    | Text of string
    | Element of { tag : string; attrs : attr list; children : node list }
    | Fragment of node list
    | Hole of (unit -> node)
    | Island of {
        name : string;
        props : Json.t;
        render : unit -> node;
        start : start;
        persist : string option;
      }
    | Await : {
        async : 'a Async.t;
        loading : node;
        failed : string -> node;
        render : 'a -> node;
        blocking : [ `Yes | `No | `Timeout of float ];
      }
        -> node
    | Slot of slot
    | Template of { template : template; parts : part array }
    | Each : {
        items : unit -> 'a array;
        key : 'a -> string;
        equal : 'a -> 'a -> bool;
        render : 'a -> node;
        exit : (Host.node -> unit Async.t) option;
      }
        -> node
    | Catch of {
        children : unit -> node;
        fallback : error:string -> reset:(unit -> unit) -> node;
        client : Obj.t -> node;
      }
    | Provide of {
        add : Scheduler.env -> Scheduler.env;
        children : unit -> node;
        client : Obj.t -> node;
        pending : pending_region option;
      }

  and pending_region = { fallback : node; build : Scheduler.env -> boundary * Scheduler.env * node }

  and boundary = {
    bind : Scheduler.env -> Scheduler.env;
    built : unit -> unit;
    idle : unit -> bool;
    on_idle : (unit -> unit) -> unit;
    on_switch : (unit -> unit) -> unit;
    reveal : unit -> unit;
    mark : unit -> unit -> bool;
  }

  and slot = { content : node option; dom : Obj.t list ref }

  and template = {
    mutable shape : shape option;
    code : string;
    fixed_root : bool;
    clones : int;
    markup : string;
    plan : Template_build.plan;
    mutable in_html : cache;
    mutable in_svg : cache;
    mutable ops : op array;
  }

  and op =
    | Raw of string
    | Static_text of string
    | Child_part of int
    | Only_part of int
    | Open of string * fixed_attr list
    | Subtree of shape
    | Enter of string
    | Leave

  and shape = Template_build.shape =
    | Fixed_text of string
    | Fixed_element of { tag : string; attrs : fixed_attr list; children : shape list }
    | Part of int

  and fixed_attr = Template_build.fixed_attr = Fixed of string * string | Part_attr of int

  and part = Child of node | Attribute of attr | No_attribute

  and cache = Empty | Compiled of Web.DOM.document * compiled option

  and compiled = { root : Host.node; kid_svg : int; attr_svg : int }

  and attr =
    | Static of string * string
    | Dynamic of string * (unit -> string option)
    | Handler of string * (event -> unit)
    | Element_handler of string * (event -> unit)


  type platform = {
    target_value : event -> string;
    target_checked : event -> bool;
    key : event -> string;
    meta_key : event -> bool;
    ctrl_key : event -> bool;
    prevent_default : event -> unit;
    on_window : string -> (event -> unit) -> unit -> unit;
    stop_propagation : event -> unit;
    target_tag : event -> string;
    shift_key : event -> bool;
    alt_key : event -> bool;
    client_x : event -> float;
    client_y : event -> float;
    navigate : replace:bool -> keep_scroll:bool -> transition:bool option -> string -> unit;
    refresh : unit -> unit;
    focus : string -> unit;
    scroll_into_view : string -> unit;
  }

  type router = {
    boot : bool * (unit -> unit) -> unit;
    navigate : replace:bool -> keep_scroll:bool -> transition:bool option -> string -> unit;
    refresh : unit -> unit;
    prefetch : string -> unit;
    back : unit -> unit;
    handle : event -> unit;
    stop : unit -> unit;
  }

  type pending =
    | Pending_await of {
        id : string;
        subscribe : (unit -> unit) -> unit;
        fill : unit -> string;
        fill_failed : string -> string;
        fill_broken : unit -> string;
        inside_island : bool;
        blocking : [ `Yes | `No | `Timeout of float ];
      }
    | Pending_async of { id : string; async : Json.t Async.t }
    | Pending_answer of { key : string; answer : Json.t Async.t }

  type context = {
    meth : Router.meth;
    path : string;
    target : string;
    header : string -> string option;
    body : limit:int -> (string, [ `Too_large ]) result Async.t;
    session : unit -> string option;
    log : log_level -> string -> unit;
    live : string -> Json.t -> (Json.t * (string * int) option, Status_error.t) result Async.t;
    backend : backend option;
    base : string;
    invalidated : (string * Json.t option) list ref;
    queries : (string * Json.t) list ref;
    add_header : string * string -> unit;
  }

  type cycle_event =
    | Route of { request : context; seconds : float }
    | Guards of { request : context; seconds : float; passed : bool }
    | Loaders of { request : context; seconds : float; ok : bool }
    | Action of { request : context; name : string; seconds : float; status : int }
    | Render_start of { request : context }
    | Render_end of { request : context; status : int; seconds : float; ok : bool }
    | Stream_end of { request : context; seconds : float; ok : bool }
    | Live_connect of { request : context; sockets : int }
    | Publish of { topic : string }

  type session = {
    streaming : bool;
    mutable islands : int;
    mutable asyncs : int;
    mutable awaits : int;
    mutable pending : pending list;
    mutable preload : (string -> string list) option;
    mutable preloaded : string list;
    mutable depth : int;
    islands_only : bool;
    mutable queued : string list;
    mutable id_prefix : string;
    mutable entry : string option;
    mutable current : string option;
    mutable in_fill : bool;
    mutable answers : (string * Json.t option) list;
    mutable answered : string list;
    mutable select_value : string option;
    mutable form : (string * string * (string * string) list * (string option * string) list) option;
    mutable csrf : (unit -> string option) option;
    mutable sheets : string list;
    mutable held : string list;
    mutable context : context option;
    mutable shared : (Scheduler.binding * string) list;
    mutable contexts : int;
    mutable id_scope : string;
    mutable id_count : int;
    mutable page_scope : string;
    mutable page_count : int;
    mutable invalid : (string * string) list;
    mutable invalid_focused : bool;
    mutable nonce : string option;
    mutable in_persist : (string * int ref) option;
  }

  let snapshot s = { s with streaming = s.streaming }

  let restore s
      { streaming = _; islands_only = _; islands; asyncs; awaits; pending; preload;
        preloaded; depth; queued; id_prefix; entry; current; in_fill; select_value; answers; answered; form;
        csrf; sheets; held; context; shared; contexts; id_scope; id_count; page_scope; page_count; invalid; invalid_focused; nonce = _; in_persist } =
    s.islands <- islands;
    s.asyncs <- asyncs;
    s.awaits <- awaits;
    s.pending <- pending;
    s.preload <- preload;
    s.preloaded <- preloaded;
    s.depth <- depth;
    s.queued <- queued;
    s.id_prefix <- id_prefix;
    s.entry <- entry;
    s.current <- current;
    s.in_fill <- in_fill;
    s.select_value <- select_value;
    s.answers <- answers;
    s.answered <- answered;
    s.form <- form;
    s.csrf <- csrf;
    s.sheets <- sheets;
    s.held <- held;
    s.context <- context;
    s.shared <- shared;
    s.contexts <- contexts;
    s.id_scope <- id_scope;
    s.id_count <- id_count;
    s.page_scope <- page_scope;
    s.page_count <- page_count;
    s.invalid <- invalid;
    s.in_persist <- in_persist;
    s.invalid_focused <- invalid_focused

let is_property name = String.length name > 1 && String.unsafe_get name 0 = '/'

let warned = ref false

let log name value =
  if Dev.on && not !warned then begin
    warned := true;
    Host.console_error ("yuka: blocked an unsafe URL in " ^ name ^ ": " ^ value)
  end

let current_session : session option ref = ref None

let hydrating_island : string option ref = ref None

let in_island id f =
  let outer = !hydrating_island in
  hydrating_island := Some id;
  match f () with
  | r ->
      hydrating_island := outer;
      r
  | exception e ->
      hydrating_island := outer;
      raise e
let local_session = if Scheduler.js then None else Some (Host.local (fun () -> ref None))
let current_session () = match local_session with Some k when not Scheduler.js -> Host.local_get k | _ -> current_session

type ids = { mutable scope : string; mutable count : int }

let browser_ids = { scope = "c-"; count = 0 }

let next_id () =
  match !(current_session ()) with
  | Some s ->
      s.id_count <- s.id_count + 1;
      s.id_scope ^ string_of_int s.id_count
  | None ->
      browser_ids.count <- browser_ids.count + 1;
      browser_ids.scope ^ string_of_int browser_ids.count

(* [;] ends the key, as [:] and [/] do in the scopes of what is inside the
   island: an encoded key holds none of them, so two keys never build one id,
   as [k] and [k-3] would with [-]. *)
let persist_base key = "@" ^ match Host.encode_uri_component key with Some k -> k | None -> key
let persist_scope key = persist_base key ^ ";"

let with_browser_ids scope f =
  let { scope = outer; count } = browser_ids in
  let restore () =
    browser_ids.scope <- outer;
    browser_ids.count <- count
  in
  browser_ids.scope <- scope;
  browser_ids.count <- 0;
  match f () with
  | r ->
      restore ();
      r
  | exception e ->
      restore ();
      raise e

let error_id ~action ~key field =
  String.map
    (function ' ' | '\t' | '\n' | '\r' | '\012' -> '_' | c -> c)
    (action ^ "-" ^ (if key = "" then "" else key ^ "-") ^ field ^ "-error")

let level_name = function `Error -> "error" | `Warn -> "warn" | `Info -> "info" | `Debug -> "debug"

let default_log : (log_level -> string -> unit) ref =
  ref (fun level message -> if level <> `Debug then prerr_endline ("yuka: " ^ level_name level ^ " " ^ message))

let log_in session level message =
  match session with Some { context = Some c; _ } -> c.log level message | _ -> !default_log level message

let log_message level message = log_in !(current_session ()) level message

let reject_prefix = lazy ("yuka.reject." ^ Host.nonce () ^ ":")

let reject message = Lazy.force reject_prefix ^ message

let rejection message =
  let prefix = Lazy.force reject_prefix in
  let n = String.length prefix in
  if String.length message >= n && String.sub message 0 n = prefix then
    Some (String.sub message n (String.length message - n))
  else None

let shown ?(session = !(current_session ())) what message =
  match rejection message with
  | Some m -> m
  | None ->
      log_in session `Error (what ^ " failed: " ^ message);
      "server error"

let async_error ?session id message = shown ?session ("async value " ^ id) message

type Scheduler.binding += Coded of { name : string; json : unit -> Json.t; inner : Scheduler.binding }

let config_base = ref ""
let state_target : ((Json.t -> unit) -> unit) ref = ref ignore
let prop_target : (string -> (Json.t -> unit) -> unit) ref = ref (fun _ _ -> ())

let async_source : (string -> Json.t Async.t) ref =
  ref (fun _ -> Async.failed "no async transport")
