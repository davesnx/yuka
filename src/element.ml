open Types

type 'kind element = 'kind Kind.element
type 'kind attribute = attr

let text s = Kind.of_node (Text s)
let int n = Kind.of_node (Text (string_of_int n))
let float f =
  Kind.of_node @@ Text
    (if f <> f then "NaN"
     else if f = infinity then "Infinity"
     else if f = neg_infinity then "-Infinity"
     else Json.float_repr f)
let empty = Kind.of_node (Fragment [])
let fragment children = Kind.of_node (Fragment (Kind.nodes children))
let element tag attrs children =
  Client.use_element ();
  Kind.of_node (Element { tag; attrs; children = Kind.nodes children })

let log = Types.log

let valid name =
  Client.use_url_check ();
  if Host.in_browser && not (Url.valid_name name) then invalid_arg ("Yuka: refused attribute name " ^ name)

let url_attr _tag name value =
  valid name;
  Static (name, value)
let attr name value = url_attr "" name value

let attr_unchecked name value =
  Host.refuse_url_name name;
  Static (name, value)
let hole f = Kind.of_node (Hole (Kind.fn f))
let with_unique_id f = Kind.of_node (Hole (fun () -> Kind.to_node (Scheduler.untrack (fun () -> f (Types.next_id ())))))
let slot s =
  Client.use_slot ();
  Kind.of_node (Slot s)

module Slot = struct
  let make content = { content = Some (Kind.to_node content); dom = ref [] }
  let empty () = { content = None; dom = ref [] }
end

let runtime_slot content = slot (match content with Some c -> Slot.make c | None -> Slot.empty ())

type stylesheet = string

let stylesheet href = href

let use_css href body =
  let href = Site.url href in
  if !(Base.server_rendering ()) then
    Kind.of_node
      (Fragment
         [ Kind.to_node (element "link" [ Static ("rel", "stylesheet"); Static ("href", href); Static ("data-yuka-css", "") ] []);
           Kind.to_node body ])
  else begin
    if Host.in_browser then Host.add_stylesheet href;
    body
  end

let url_hole_attr _tag name f =
  valid name;
  Dynamic (name, f)

let hole_attr name f = url_hole_attr "" name f
let hole_attr_unchecked name f =
  Host.refuse_url_name name;
  Dynamic (name, f)
let on name handler = Handler (name, handler)
let on_element name handler = Element_handler (name, handler)

let prop name codec f =
  let lower = Host.lowercase name in
  if (not (Url.valid_name name)) || lower = "innerhtml" || lower = "outerhtml" then
    invalid_arg ("Yuka: refused property name " ^ name);
  Client.use_props ();
  Dynamic ("/" ^ name, fun () -> if Host.in_browser then Some (Json.to_string (Codec.encode codec (f ()))) else None)

let each_array ?(equal = Signal.same) ?exit ~key items render =
  Kind.of_node (Each { items; key; equal; render = Kind.fn render; exit })

let each ?exit list render =
  let items = State.List.items list in
  let key item = Signal.item_key (State.signal item) in
  each_array ?exit ~key (fun () -> Array.of_list (State.get items)) render

module Await = struct
  let make ~async ?loading ?(failed = Kind.of_fn (fun _ -> Fragment [])) ?(blocking = `Timeout 0.1) ~children () =
    Client.use_await ();
    let loading =
      match loading with
      | Some l -> Kind.to_node l
      | None ->
          if (not (!Async.waiter.wait async ignore)) && Dev.on && Async.status async = Async.Pending then
            Host.console_error
              "yuka: an Await with no loading has no Pending above it, so it shows nothing until its value is settled";
          Fragment []
    in
    Kind.of_node (Await { async; loading; failed = Kind.fn failed; render = Kind.fn children; blocking })
end

module Catch = struct
  let make ~fallback ~children () =
    let client pos =
      let at = Client.at pos in
      let outer = match !(Base.current_owner ()) with Some o -> o.catch | None -> None in
      let failed =
        match at with
        | Some n ->
            let n : Host.node = Obj.obj n in
            Web.DOM.Node.nodeType n = 8 && Web.DOM.CharacterData.data (Host.as_data n) = "[!"
        | None -> false
      in
      let error = State.make (if failed then Some "server error" else None) in
      let reset () = State.set error None in
      let show (o : Base.owner) m =
        o.catch <- outer;
        Kind.to_node (fallback ~error:m ~reset)
      in
      Hole
        (fun () ->
          let o = Option.get !(Base.current_owner ()) in
          match State.get error with
          | Some m -> show o m
          | None -> (
              o.catch <- Some (fun e -> State.set error (Some (Host.exn_to_string e)));
              match Scheduler.untrack children with
              | n -> Kind.to_node n
              | exception e ->
                  let m = Host.exn_to_string e in
                  Base.dispose_owner o;
                  Signal.quiet_set (State.signal error) (Some m);
                  show o m))
    in
    Client.use_catch ();
    Kind.of_node (Catch { children = Kind.fn children; fallback = Kind.fallback fallback; client })
end

let context_env () =
  match !(Base.current_owner ()) with
  | Some o -> o.env
  | None -> ( match !Client.acting with Some o -> o.env | None -> Scheduler.Empty)

let rec find_binding prj through = function
  | Scheduler.Empty | Scheduler.Root _ -> None
  | Scheduler.Island e -> if through then find_binding prj through e else None
  | Scheduler.Bound (b, e) -> ( match prj b with None -> find_binding prj through e | v -> v)

let rec root = function
  | Scheduler.Root scope -> Some scope
  | Scheduler.Bound (_, e) | Scheduler.Island e -> root e
  | Scheduler.Empty -> None

let coded name codec inj =
  match name with
  | Some name
    when name <> ""
         && String.for_all (fun c -> (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '.' || c = '_' || c = '-') name ->
      ( name,
        (fun v -> Types.Coded { name; json = (fun () -> Codec.encode codec v); inner = inj v }),
        Some (Page_context.reader name codec) )
  | _ ->
      invalid_arg
        ("Yuka.Context.make: a context with a codec needs a ~name of a-z, 0-9, '.', '_' and '-', got "
        ^ Option.value name ~default:"no name")

let add_bindings bindings env = List.fold_left (fun e b -> Scheduler.Bound (b, e)) env bindings

let provide_bindings bindings children =
  let add = add_bindings bindings in
  let client _ =
    Hole
      (fun () ->
        let o = Option.get !(Base.current_owner ()) in
        o.env <- add o.env;
        Kind.to_node (Scheduler.untrack children))
  in
  Client.use_catch ();
  Kind.of_node (Provide { add; children = Kind.fn children; client; pending = None })

module Context = struct
  type binding = Scheduler.binding
  type 'a t = { name : string; inj : 'a -> binding; prj : binding -> 'a option; page : (string -> 'a option) option }

  let make (type a) ?name ?codec () : a t =
    let module M = struct type Scheduler.binding += B of a end in
    let inj v = M.B v and prj = function M.B v | Types.Coded { inner = M.B v; _ } -> Some v | _ -> None in
    match codec with
    | None -> { name = Option.value name ~default:"a context with no name"; inj; prj; page = None }
    | Some codec ->
        let name, inj, page = coded name codec inj in
        { name; inj; prj; page }

  let provide c v children = provide_bindings [ c.inj v ] children

  let get c =
    let env = context_env () in
    match (find_binding c.prj (Option.is_some c.page) env, c.page) with
    | None, Some read -> ( match root env with Some r -> read r | None -> None)
    | v, _ -> v

  let get_exn c =
    match get c with
    | Some v -> v
    | None ->
        let env = context_env () in
        let outside = Option.is_some (find_binding c.prj true env) in
        invalid_arg
          ("Yuka.Context.get_exn: no value for " ^ c.name
          ^ (if outside then ", provided on the page, outside this island" else "")
          ^
          if Option.is_none c.page && (outside || Option.is_some (root env)) then
            "; a context without a codec does not reach an island"
          else "")

  let bind c v = c.inj v
  let provide_all = provide_bindings
end

module Show = struct
  let make ~status ~loading ?(failed = Kind.of_fn (fun _ -> Fragment [])) ?exit ~children () =
    let view =
      State.memo
        ~equal:(fun a b ->
          match (a, b) with
          | `Data x, `Data y -> Signal.same x y
          | `Loading, `Loading -> true
          | `Failed x, `Failed y -> x = y
          | _ -> false)
        (fun () ->
          match status () with
          | Status.Ready { data; _ } | Loading (Some data) -> `Data data
          | Idle | Loading None -> `Loading
          | Failed { error; _ } -> `Failed error)
    in
    let show = function
      | `Data d -> Kind.to_node (Scheduler.untrack (fun () -> children d))
      | `Loading -> Kind.to_node loading
      | `Failed e -> Kind.to_node (Scheduler.untrack (fun () -> failed e))
    in
    match exit with
    | None -> Kind.of_node (Hole (fun () -> show (State.get view)))
    | Some _ ->
        let n = ref 0 in
        let items () =
          incr n;
          [| (string_of_int !n, State.get view) |]
        in
        Kind.of_node (Each { items; key = fst; equal = Signal.same; render = (fun (_, v) -> show v); exit })
end

module Image = struct
  type t = { src : string; width : int; height : int; srcset : (string * int) list }
end

module Img = struct
  let make ~(src : Image.t) ~alt ?sizes ?(loading = `Lazy) ?class_ () =
    let srcset =
      match src.srcset with
      | [] -> []
      | set -> [ attr "srcset" (String.concat ", " (List.map (fun (url, w) -> Site.url url ^ " " ^ string_of_int w ^ "w") set)) ]
    in
    let optional name = function Some v -> [ attr name v ] | None -> [] in
    element "img"
      ([ attr "src" (Site.url src.src); attr "alt" alt; attr "width" (string_of_int src.width); attr "height" (string_of_int src.height) ]
      @ srcset @ optional "sizes" sizes
      @ [ attr "loading" (match loading with `Lazy -> "lazy" | `Eager -> "eager"); attr "decoding" "async" ]
      @ optional "class" class_)
      []
end
