let on : bool = [%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]

external truthy : 'a -> bool = "Boolean"
external stringify : string -> string = "stringify" [@@mel.scope "JSON"]
external warn : string -> unit = "warn" [@@mel.scope "console"]
external error_with : string -> Js.Exn.t -> unit = "error" [@@mel.scope "console"]
external warn_with : string -> Js.Exn.t -> unit = "warn" [@@mel.scope "console"]
external make_error : string -> Js.Exn.t = "Error" [@@mel.new]
external node_type : Host.node -> int = "nodeType" [@@mel.get]
external local_name : Host.node -> string = "localName" [@@mel.get]
external node_name : Host.node -> string = "nodeName" [@@mel.get]
external data : Host.node -> string = "data" [@@mel.get]
external slice : string -> int -> int -> string = "slice" [@@mel.send]
external get_attribute : Host.node -> string -> string Js.null = "getAttribute" [@@mel.send]
external parent_node : Host.node -> Host.node Js.null = "parentNode" [@@mel.get]
external previous_element_sibling : Host.node -> Host.node Js.null = "previousElementSibling" [@@mel.get]
external marked : Host.node -> bool Js.undefined = "__yuka_mismatch" [@@mel.get]
external mark : Host.node -> bool -> unit = "__yuka_mismatch" [@@mel.set]
external unshift : string array -> string -> unit = "unshift" [@@mel.send]
external join : string array -> string -> string = "join" [@@mel.send]

(* Melange represents [Some n] of a DOM node or a string as [n] itself and [None] as [undefined]. *)
external nullable_of_option : Host.node option -> Host.node Js.nullable = "%identity"

let describe n =
  match Js.Nullable.toOption n with
  | None -> "nothing"
  | Some n -> (
      match node_type n with
      | 1 -> "<" ^ local_name n ^ ">"
      | 3 ->
          let d = data n in
          stringify (if String.length d > 30 then slice d 0 30 ^ "..." else d)
      | 8 -> "<!--" ^ data n ^ "-->"
      | _ -> node_name n)

let rec count name i s =
  match Js.Null.toOption (previous_element_sibling s) with
  | Some p -> count name (if local_name p = name then i + 1 else i) p
  | None -> i

let quiet = ref false

let mismatch parent expected found =
  if on then if not !quiet then
    let found = nullable_of_option found in
    let seen =
      match Js.Nullable.toOption found with
      | Some f ->
          truthy (marked f) && expected = "nothing"
          ||
          (mark f true;
           false)
      | None -> false
    in
    if not seen then (
      let path = [||] and island = ref "" in
      let rec up n =
        match Js.Null.toOption n with
        | Some e when node_type e = 1 && local_name e <> "body" ->
            let name = local_name e in
            if name = "yuka-island" then
              island := match Js.Null.toOption (get_attribute e "data-name") with Some s -> s | None -> ""
            else
              let i = count name 1 e in
              unshift path (if i > 1 then name ^ ":" ^ string_of_int i else name);
              up (parent_node e)
        | _ -> ()
      in
      up (Js.Null.return parent);
      let where = join path " > " in
      warn
        ("yuka: hydration mismatch in island "
        ^ (if !island <> "" then !island else "?")
        ^ " at "
        ^ (if where <> "" then where else "root")
        ^ ": expected " ^ expected ^ ", found " ^ describe found))

let untracked_get name =
  if on then
    error_with
      ("[yuka] "
      ^ (match name with Some name -> name ^ ": " | None -> "")
      ^ "State.get with nothing tracking it, during the render of a component.\n\
      \  It reads one time and never updates. Read it in markup, a memo or an effect,\n\
      \  or use State.peek for one read.")
      (make_error "State.get")

type error = Js.Exn.t

let ownerless_effect () = make_error "Effect"

let warn_ownerless error =
  if on then
    warn_with
      "[yuka] An effect created in an event handler or a batch has no owner, so it never stops.\n\
      \  Create it in the body of a component or in another effect, or use Yuka.with_owner\n\
      \  and call the function that it returns."
      error

type names

external make_names : unit -> names = "WeakMap" [@@mel.new]
external set_name : names -> 'a -> string -> unit = "set" [@@mel.send]
external get_name : names -> 'a -> string option = "get" [@@mel.send]

let names = make_names ()
let name o s = if on then set_name names o s
let name_of o = if on then get_name names o else None

external error_any : string -> Obj.t -> unit = "error" [@@mel.scope "console"]

let error message e = if on then error_any ("[yuka] " ^ message) e

let guard : ((unit -> Obj.t[@u]) -> (Obj.t -> unit[@u]) -> Obj.t[@u]) =
  [%mel.raw "function (f, failed) { try { return f() } catch (e) { failed(e); throw e } }"]

let guard f failed = guard f failed [@u]

external delete_name : names -> 'a -> unit = "delete" [@@mel.send]
external log : string -> unit = "log" [@@mel.scope "console"]

let trace_on = ref false
let causes = make_names ()
let set_trace b = if on then trace_on := b
let tracing () = on && !trace_on
let cause o s = if on then set_name causes o s

let take_cause o =
  if on then begin
    let cause = get_name causes o in
    delete_name causes o;
    cause
  end
  else None

let trace message = if on then log ("[yuka] " ^ message)

type owner
type node
type entry = { node : node; get : (unit -> Obj.t[@u]); owner : owner; gen : int }
type kept = { value : (unit -> Obj.t[@u]); keeper : owner; keeper_gen : int }

type running = {
  name : string;
  id : string;
  root : owner;
  root_gen : int;
  mutable entries : entry array;
  mutable limit : int;
  mutable kept : kept array;
  saved : Obj.t array;
}

type shown_state
type shown_island
type roots
type inspector
type saves

external as_owner : 'a -> owner = "%identity"
external as_node : 'a -> node = "%identity"
external as_current : (unit -> 'a option[@u]) -> (unit -> owner Js.undefined[@u]) = "%identity"
external owner_gen : owner -> int = "gen" [@@mel.get]
external owner_parent : owner -> owner Js.undefined = "parent" [@@mel.get]
external node_state : node -> int = "state" [@@mel.get]
external node_id : node -> int = "id" [@@mel.get]
external defined : 'a Js.undefined -> 'a = "%identity"
external push : 'a array -> 'a -> unit = "push" [@@mel.send]
external make_roots : unit -> roots = "WeakMap" [@@mel.new]
external set_root : roots -> owner -> running -> unit = "set" [@@mel.send]
external get_root : roots -> owner -> running Js.undefined = "get" [@@mel.send]
external keys : Obj.t -> string array = "keys" [@@mel.scope "Object"]
external has_own : Obj.t -> string -> bool = "hasOwn" [@@mel.scope "Object"]
external field : Obj.t -> string -> Obj.t = "" [@@mel.get_index]
external is_array : Obj.t -> bool = "isArray" [@@mel.scope "Array"]
external as_array : Obj.t -> Obj.t array = "%identity"
external to_string : Obj.t -> string = "String"
external as_undefined : Obj.t -> Obj.t Js.undefined = "%identity"
external as_null : Obj.t -> Obj.t Js.null = "%identity"
external as_string : Obj.t -> string = "%identity"
external make_state : name:string -> owner:string -> value:string -> shown_state = "" [@@mel.obj]
external make_island : name:string -> id:string -> states:shown_state array -> shown_island = "" [@@mel.obj]
external make_inspector :
  islands:(unit -> shown_island array[@u]) -> hot:(string array -> bool Host.promise[@u]) -> inspector = "" [@@mel.obj]

external make_saves : unit -> saves = "Map" [@@mel.new]
external set_save : saves -> string -> Obj.t array -> unit = "set" [@@mel.send]
external get_save : saves -> string -> Obj.t array Js.undefined = "get" [@@mel.send]
external clear_saves : saves -> unit = "clear" [@@mel.send]
external undefined : Obj.t = "undefined"
external import : string -> Obj.t Host.promise = "import"
external map : 'a array -> ('a -> 'b[@u]) -> 'b array = "map" [@@mel.send]
external all : 'a Host.promise array -> 'a array Host.promise = "all" [@@mel.scope "Promise"]
external resolve : 'a -> 'a Host.promise = "resolve" [@@mel.scope "Promise"]
external next : 'a Host.promise -> ('a -> 'b[@u]) -> 'b Host.promise = "then" [@@mel.send]
external as_swap : ('entry -> 'entry Host.promise -> bool[@u]) -> (Obj.t -> Obj.t Host.promise -> bool[@u]) = "%identity"
type global

external global : global = "globalThis"
external publish : global -> inspector -> unit = "__yuka_dev" [@@mel.set]

let rec shown v depth =
  if as_undefined v == Js.undefined then "None"
  else if as_null v == Js.null then "null"
  else
    match Js.typeof v with
    | "string" -> stringify (as_string v)
    | "function" -> "<fun>"
    | "object" when depth > 3 -> "..."
    | "object" when is_array v -> "[" ^ shown_all (as_array v) depth ^ "]"
    | "object" when has_own v "hd" && has_own v "tl" ->
        let items = [||] and rest = ref v in
        while Array.length items <= 20 && Js.typeof !rest = "object" do
          push items (field !rest "hd");
          rest := field !rest "tl"
        done;
        "[" ^ shown_all items depth ^ "]"
    | "object" ->
        let keys = keys v and parts = [||] in
        for i = 0 to Array.length keys - 1 do
          let k = Array.unsafe_get keys i in
          if i < 20 then push parts (k ^ ": " ^ shown (field v k) (depth + 1)) else if i = 20 then push parts "..."
        done;
        "{" ^ join parts ", " ^ "}"
    | _ -> to_string v

and shown_all items depth =
  let parts = [||] in
  for i = 0 to Array.length items - 1 do
    if i < 20 then push parts (shown (Array.unsafe_get items i) (depth + 1)) else if i = 20 then push parts "..."
  done;
  join parts ", "

let shown_value v =
  let s = shown v 0 in
  if String.length s > 200 then slice s 0 200 ^ "..." else s

let owner_path o =
  let path = [||] in
  let rec up o =
    (match get_name names o with Some s -> unshift path s | None -> ());
    let p = owner_parent o in
    if p != Js.undefined then up (defined p)
  in
  up o;
  join path " > "

let roots = make_roots ()
let running = ref [||]
let current : (unit -> owner Js.undefined[@u]) ref = ref (fun [@u] () -> Js.undefined)

let live_islands () =
  let live = [||] in
  for i = 0 to Array.length !running - 1 do
    let island = Array.unsafe_get !running i in
    if owner_gen island.root = island.root_gen then push live island
  done;
  running := live;
  live

let live_entries island =
  let live = [||] in
  for i = 0 to Array.length island.entries - 1 do
    let e = Array.unsafe_get island.entries i in
    if owner_gen e.owner = e.gen && node_state e.node <> 3 then push live e
  done;
  island.entries <- live;
  live

let live_kept island =
  let live = [||] in
  for i = 0 to Array.length island.kept - 1 do
    let k = Array.unsafe_get island.kept i in
    if owner_gen k.keeper = k.keeper_gen then push live k
  done;
  island.kept <- live;
  live

let inspect () =
  let islands = live_islands () and out = [||] in
  for i = 0 to Array.length islands - 1 do
    let island = Array.unsafe_get islands i in
    let entries = live_entries island and states = [||] in
    for j = 0 to Array.length entries - 1 do
      let e = Array.unsafe_get entries j in
      push states
        (make_state
           ~name:(match get_name names e.node with Some s -> s | None -> "State #" ^ string_of_int (node_id e.node))
           ~owner:(owner_path e.owner)
           ~value:((try shown_value (e.get () [@u]) with _ -> "raised an exception") ^ if node_state e.node = 0 then "" else " (stale)"))
    done;
    push out (make_island ~name:island.name ~id:island.id ~states)
  done;
  out

let saves = make_saves ()
let swap : (Obj.t -> Obj.t Host.promise -> bool[@u]) ref = ref (fun [@u] _ _ -> true)
let on_swap f = if on then swap := as_swap f

let save name =
  let islands = live_islands () in
  for i = 0 to Array.length islands - 1 do
    let island = Array.unsafe_get islands i in
    if island.name = name then
      set_save saves island.id (map (live_kept island) (fun [@u] k -> try k.value () [@u] with _ -> undefined))
  done

let is_entry e =
  as_undefined e != Js.undefined && Js.typeof (field e "name") = "string" && Js.typeof (field e "decode") = "function"

let held : string -> bool =
  [%mel.raw
    {|function (n) { return Array.prototype.some.call(document.querySelectorAll("yuka-island"), function (i) { return i.getAttribute("data-name") === n && (!!i.querySelector("yuka-island") || i.innerHTML.indexOf("<!--[$") >= 0) }) }|}]

let hot urls =
  next
    (all (map urls (fun [@u] url -> import url)))
    (fun [@u] modules ->
      let entries = map modules (fun [@u] m -> field m "register") and ok = ref true in
      for i = 0 to Array.length entries - 1 do
        let e = Array.unsafe_get entries i in
        if not (is_entry e) || held (as_string (field e "name")) then ok := false
      done;
      if !ok then begin
        quiet := true;
        for i = 0 to Array.length entries - 1 do
          let e = Array.unsafe_get entries i in
          save (as_string (field e "name"));
          if not (!swap e (resolve e) [@u]) then ok := false
        done;
        clear_saves saves;
        quiet := false
      end;
      !ok)

let () = if on then publish global (make_inspector ~islands:(fun [@u] () -> inspect ()) ~hot:(fun [@u] urls -> hot urls))

let island name id o =
  if on then begin
    let root = as_owner o and before = get_save saves id in
    let saved = if before == Js.undefined then [||] else defined before in
    let island = { name; id; root; root_gen = owner_gen root; entries = [||]; limit = 64; kept = [||]; saved } in
    push (live_islands ()) island;
    set_root roots root island
  end

let rec island_of o =
  if o == Js.undefined then Js.undefined
  else
    let island = get_root roots (defined o) in
    if island == Js.undefined then island_of (owner_parent (defined o)) else island

let state node get =
  if on && Array.length !running > 0 then begin
    let owner = !current () [@u] in
    let island = island_of owner in
    if island != Js.undefined then begin
      let island = defined island and owner = defined owner in
      if owner_gen island.root = island.root_gen then begin
        push island.entries { node = as_node node; get; owner; gen = owner_gen owner };
        if Array.length island.entries > island.limit then
          island.limit <- (2 * Array.length (live_entries island)) + 64
      end
    end
  end

let keep value restore =
  if on then begin
    let owner = !current () [@u] in
    let island = island_of owner in
    if island != Js.undefined then begin
      let island = defined island and keeper = defined owner in
      let i = Array.length (live_kept island) in
      push island.kept { value; keeper; keeper_gen = owner_gen keeper };
      if i < Array.length island.saved then
        let before = Array.unsafe_get island.saved i in
        if as_undefined before != Js.undefined then
          match restore before [@u] with
          | Some reason ->
              warn
                ("yuka dev: island " ^ island.name ^ ": kept State " ^ string_of_int (i + 1) ^ " starts again: " ^ reason)
          | None -> ()
    end
  end

let owners f = if on then current := as_current f
