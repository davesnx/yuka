include Island
open Types

type container = Web.node
type 'a promise = 'a Web.promise

let promise_map = Web.promise_map

type cur = Web.node Js.null

external next_sibling : Web.node -> cur = "nextSibling" [@@mel.get]
external first_child : Web.node -> cur = "firstChild" [@@mel.get]
external previous_sibling : Web.node -> Web.node = "previousSibling" [@@mel.get]
external last_child : Web.node -> Web.node = "lastChild" [@@mel.get]
external insert : Web.node -> Web.node -> cur -> unit = "insertBefore" [@@mel.send]
external node_of : cur -> Web.node = "%identity"
external alloc : int -> 'a array = "Array" [@@mel.new]
external fill : 'a array -> 'a -> 'a array = "fill" [@@mel.send]
external push : 'a array -> 'a -> unit = "push" [@@mel.send]
external filter : 'a array -> ('a -> bool) -> 'a array = "filter" [@@mel.send]
external parent : Web.node -> cur = "parentNode" [@@mel.get]
external prop : Web.node -> string -> 'a Js.undefined = "" [@@mel.get_index]
external flag : Web.event -> string -> bool Js.undefined = "" [@@mel.get_index]
external find : 'a Web.table -> string -> 'a Js.undefined = "get" [@@mel.send]
external defined : 'a Js.undefined -> 'a = "%identity"

(* Melange represents [Some x] as [x] when [x] is neither undefined nor an
   option; a DOM node is neither. *)
external present : Web.node -> Obj.t option = "%identity"
external by_id : string -> Web.node Js.nullable = "getElementById" [@@mel.scope "document"]

let container id = Js.Nullable.toOption (by_id id)

(* Safe only for [Template.expander] and [Template.check]: every value stored
   in them is a lambda of two parameters, which Melange compiles to a
   JavaScript function of two parameters. *)
let uncurry2 : ('a -> 'b -> 'c) -> ('a -> 'b -> 'c [@u]) = Obj.magic

let get = Array.unsafe_get
let set = Array.unsafe_set
let some n : cur = Js.Null.return n

type pos = {
  doc : Web.node;
  parent : Web.node;
  mutable cur : cur;
  adopt : adopter Js.null;
  svg : bool;
}

and adopter = {
  take : (pos -> int -> (Web.node -> bool [@u]) -> cur [@u]);
  rest : (pos -> unit [@u]);
  slot : (pos -> slot -> bool [@u]);
  keep : (Web.node -> string -> attr list -> attr list [@u]);
}

external adopter_of : adopter Js.null -> adopter = "%identity"

type 'a row = {
  key : string;
  mutable value : 'a;
  mutable first : Web.node;
  mutable last : Web.node;
  mutable dispose : unit -> unit;
}

let svg_ns = "http://www.w3.org/2000/svg"

let on_dispose = Base.own

let non_bubbling = function
  | "focus" | "blur" | "mouseenter" | "mouseleave" | "load" | "error" | "scroll" ->
      true
  | _ -> false

let handlers_key event = "__yuka_" ^ event

let skip pos n = pos.cur <- next_sibling n

let take pos kind matches : cur =
  let a = pos.adopt in
  if a != Js.null then (adopter_of a).take pos kind matches [@u] else Js.null

let comment_where pos (matches : string -> bool [@u]) data =
  let n = take pos 8 (fun [@u] n -> matches (Web.data n) [@u]) in
  if n != Js.null then node_of n
  else begin
    if (([%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]) : bool) then if pos.adopt != Js.null then
      Dev.mismatch pos.parent ("<!--" ^ data ^ "-->") (Js.Null.toOption pos.cur);
    let n = Web.create_comment pos.doc data in
    insert pos.parent n pos.cur;
    n
  end

let comment pos data = comment_where pos (fun [@u] d -> d = data) data

let opens d = String.length d > 0 && String.unsafe_get d 0 = '['

let hole_start pos = comment_where pos (fun [@u] d -> opens d) "["

let walk_region pos (visit : Web.node -> unit [@u]) =
  let rec go depth =
    let c = pos.cur in
    if c != Js.null then begin
      let n = node_of c in
      let d = if Web.node_type n = 8 then Web.data n else "" in
      if not (d = "]" && depth = 0) then begin
        skip pos n;
        visit n [@u];
        go (if opens d then depth + 1 else if d = "]" then depth - 1 else depth)
      end
    end
  in
  go 0

let drop_to_end pos =
  let a = pos.adopt in
  if a != Js.null then begin
    if (([%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]) : bool) then
      walk_region { pos with cur = pos.cur } (fun [@u] n ->
          Dev.mismatch pos.parent "nothing" (Some n));
    (adopter_of a).rest pos [@u]
  end

let adopt_slot_now pos slot =
  take pos 8 (fun [@u] n -> Web.data n = "[$") != Js.null
  && begin
       let nodes = ref [] in
       walk_region pos (fun [@u] n -> nodes := Obj.repr n :: !nodes);
       let rec rev acc = function [] -> acc | n :: rest -> rev (n :: acc) rest in
       slot.dom := rev [] !nodes;
       ignore (comment pos "]");
       true
     end

let mount_slot pos slot =
  let dom = slot.dom in
  let a = pos.adopt in
  if a != Js.null && (adopter_of a).slot pos slot [@u] then ()
  else begin
    if (([%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]) : bool) then if pos.adopt != Js.null then
      Dev.mismatch pos.parent "<!--[$-->" (Js.Null.toOption pos.cur);
    let start = Web.create_comment pos.doc "[$" in
    insert pos.parent start pos.cur;
    let rec place = function
      | [] -> ()
      | n :: rest ->
          insert pos.parent (Obj.obj n) pos.cur;
          place rest
    in
    place !dom;
    ignore (comment pos "]")
  end

let text pos s =
  let n = if s = "" then Js.null else take pos 3 (fun [@u] _ -> true) in
  if n != Js.null then begin
    let n = node_of n in
    if Web.data n <> s then begin
      if (([%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]) : bool) then
        if not (List.mem (Web.local_name pos.parent) [ "script"; "style" ]) then
          Dev.mismatch pos.parent ("\"" ^ s ^ "\"") (Some n);
      Web.set_data n s
    end;
    n
  end
  else begin
    if (([%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]) : bool) then if pos.adopt != Js.null && s <> "" then
      Dev.mismatch pos.parent ("\"" ^ s ^ "\"") (Js.Null.toOption pos.cur);
    let n = Web.create_text pos.doc s in
    insert pos.parent n pos.cur;
    n
  end

let rec remove_between start stop =
  let n = next_sibling start in
  if n != Js.null && node_of n != stop then begin
    Web.remove (node_of n);
    remove_between start stop
  end

let remove_range first last =
  if first != last then remove_between first last;
  Web.remove first;
  if first != last then Web.remove last

let move_range parent first last anchor =
  let rec go n =
    let next = next_sibling n in
    insert parent n anchor;
    if n != last && next != Js.null then go (node_of next)
  in
  go first

let before pos =
  if pos.cur == Js.null then last_child pos.parent else previous_sibling (node_of pos.cur)

let lis a =
  let n = Array.length a in
  let tails = fill (alloc n) 0 in
  let prev = fill (alloc n) (-1) in
  let len = ref 0 in
  for i = 0 to n - 1 do
    if get a i >= 0 then begin
      let lo = ref 0 and hi = ref !len in
      while !lo < !hi do
        let mid = (!lo + !hi) / 2 in
        if get a (get tails mid) < get a i then lo := mid + 1 else hi := mid
      done;
      if !lo > 0 then set prev i (get tails (!lo - 1));
      set tails !lo i;
      if !lo = !len then incr len
    end
  done;
  let keep = fill (alloc n) false in
  let k = ref (if !len > 0 then get tails (!len - 1) else -1) in
  while !k >= 0 do
    set keep !k true;
    k := get prev !k
  done;
  keep

let url_hook : (string -> string -> string -> string [@u]) ref =
  ref (fun [@u] tag name v ->
      if Url.checked ~tag name then
        failwith ("Yuka: no URL check for " ^ name ^ " of " ^ tag ^ ": the attribute was made without Yuka.attr, Yuka.hole_attr or Yuka.element")
      else v)

let set_attr svg el name value =
  let value =
    match value with
    | Some v -> Some ((!url_hook) (Web.lowercase (Web.local_name el)) (Web.lowercase name) v [@u])
    | None -> None
  in
  match name with
  | _ when svg -> (
      match value with
      | Some v -> Web.set_attribute el name v
      | None -> Web.remove_attribute el name)
  | "value" -> Web.set_string el "value" (match value with Some v -> v | None -> "")
  | "checked" | "selected" ->
      Web.set_bool el name
        (match value with None | Some "false" -> false | Some _ -> true)
  | _ -> (
      match value with
      | Some v -> Web.set_attribute el name v
      | None -> Web.remove_attribute el name)

let stopped_key = Platform.stopped_key

type handler = { run : Web.event -> unit; owner : Base.owner; gen : int }

let live h = h.owner.gen = h.gen
let acting : Base.owner option ref = ref None

let acting_as owner f ev =
  let prev = !acting in
  acting := owner;
  match f ev with
  | () -> acting := prev
  | exception e ->
      acting := prev;
      raise e

let handle owner f ev =
  let first = ref None in
  let second =
    try
      Scheduler.batch (fun () -> try f ev with e -> first := Some e);
      None
    with e -> Some e
  in
  let report = function
    | Some e -> ( try Base.fail owner e with e -> Web.microtask (fun () -> raise e))
    | None -> ()
  in
  report !first;
  report second;
  match (!first, second) with None, None -> false | _ -> true

let dispatch event ev =
  let key = handlers_key event in
  let rec go n =
    let hs = prop n key in
    if hs != Js.undefined then begin
      let hs = defined hs in
      for i = 0 to Array.length hs - 1 do
        let h = get hs i in
        if live h && handle h.owner (acting_as (Some h.owner) h.run) ev then
          Web.set_flag ev stopped_key true
      done
    end;
    if flag ev stopped_key != Js.Undefined.return true then begin
      let p = parent n in
      if p != Js.null then go (node_of p)
    end
  in
  go (Web.target ev)

let delegate doc event =
  let mark = "__yuka_delegation_" ^ event in
  if (prop doc mark : bool Js.undefined) == Js.undefined then begin
    Web.set_prop doc mark true;
    Web.add_listener doc event (dispatch event)
  end

let add_handler doc el event handler =
  let owner = match !(Base.current_owner ()) with Some o -> o | None -> Base.new_owner () in
  if non_bubbling event then begin
    let handler = acting_as !(Base.current_owner ()) handler in
    let handler ev = ignore (handle owner handler ev) in
    Web.add_listener el event handler;
    on_dispose (fun () -> Web.remove_listener el event handler)
  end
  else begin
    delegate doc event;
    let key = handlers_key event in
    let h = { run = handler; owner; gen = owner.gen } in
    let hs = prop el key in
    if hs == Js.undefined then Web.set_prop el key [| h |]
    else begin
      let hs = filter (defined hs) live in
      push hs h;
      Web.set_prop el key hs
    end
  end

let has_handler el event run =
  let hs = prop el (handlers_key event) in
  let found = ref false in
  if hs != Js.undefined then begin
    let hs = defined hs in
    for i = 0 to Array.length hs - 1 do
      let h = get hs i in
      if live h && h.run == run then found := true
    done
  end;
  !found


let compile doc svg (template : template) =
  let t = Web.create_element doc "template" in
  Web.set_inner_html t
    (if svg then "<svg>" ^ template.markup ^ "</svg>" else template.markup);
  let only c = if c != Js.null && next_sibling (node_of c) == Js.null then c else Js.null in
  let top = only (first_child (Web.content t)) in
  let parsed = if svg && top != Js.null then only (first_child (node_of top)) else top in
  if (([%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]) : bool) then
    if template.code <> "" && not (parsed != Js.null && Template.same_shape template (node_of parsed)) then
      Dev.mismatch (Web.content t)
        ("the tree of the template " ^ template.markup ^ if svg then " inside <svg>" else "")
        (Js.Null.toOption (first_child (Web.content t)));
  if
    parsed != Js.null
    && (template.code <> ""
       || (uncurry2 !Template.check) template (node_of parsed) [@u])
  then
    Some
      {
        root = Web.import_node doc (node_of parsed) true;
        kid_svg =
          (if svg then Template_build.kid_svg_in_svg else Template_build.kid_svg_in_html);
        attr_svg =
          (if svg then Template_build.attr_svg_in_svg
           else Template_build.attr_svg_in_html);
      }
  else None

let compiled doc svg (template : template) =
  match if svg then template.in_svg else template.in_html with
  | Compiled (d, c) when d == doc -> c
  | _ ->
      let c = compile doc svg template in
      if svg then template.in_svg <- Compiled (doc, c)
      else template.in_html <- Compiled (doc, c);
      c

let unset kind = failwith ("Yuka: no mount code for a node of " ^ kind)

type await_mount = {
  run : 'a. (pos -> 'a Async.t -> node -> (string -> node) -> ('a -> node) -> unit[@u]);
}

let element_hook : (pos -> string -> attr list -> node list -> unit [@u]) ref =
  ref (fun [@u] _ _ _ _ -> unset "Yuka.element")

let await_hook = ref { run = (fun [@u] _ _ _ _ _ -> unset "Yuka.Await.make") }
let slot_hook : (pos -> slot -> unit [@u]) ref = ref (fun [@u] _ _ -> unset "Yuka.runtime_slot")

let catch_hook : (pos -> bool ref -> (Obj.t option -> node) -> unit [@u]) ref =
  ref (fun [@u] _ _ _ -> unset "Yuka.Catch.make")

let rec mount_node pos last n =
  match n with
  | Text "" -> ignore (text pos "")
  | Text s ->
      if !last then ignore (comment pos "");
      ignore (text pos s);
      last := true
  | Fragment children -> mount_list pos last children
  | Element { tag; attrs; children } ->
      last := false;
      (!element_hook) pos tag attrs children [@u]
  | Hole f ->
      last := false;
      mount_hole pos false f
  | Await { async; loading; failed; render } ->
      last := false;
      !await_hook.run pos async loading failed render [@u]
  | Slot slot ->
      last := false;
      (!slot_hook) pos slot [@u]
  | Template { template; parts }
    when pos.adopt != Js.null || (not template.fixed_root) || template.clones land (if pos.svg then 2 else 1) = 0 ->
      mount_node pos last ((uncurry2 !Template.expander) template parts [@u])
  | Template { template; parts } -> (
      match compiled pos.doc pos.svg template with
      | Some c ->
          last := false;
          instantiate pos template c parts
      | None -> mount_node pos last ((uncurry2 !Template.expander) template parts [@u]))
  | Island _ -> failwith "Yuka.Client: islands are not supported yet"
  | Catch { client; _ } | Provide { client; _ } -> (!catch_hook) pos last client [@u]
  | Each { items; key; equal; render } ->
      last := false;
      mount_each pos false items key equal render

and mount_list pos last = function
  | [] -> ()
  | n :: rest ->
      mount_node pos last n;
      mount_list pos last rest

and mount_attrs doc svg el adopted = function
  | [] -> ()
  | a :: rest ->
      mount_attr doc svg el adopted a;
      mount_attrs doc svg el adopted rest

and mount_children pos = function
  | [ Hole f ] -> mount_hole pos true f
  | [ Each { items; key; equal; render } ] -> mount_each pos true items key equal render
  | children -> mount_list pos (ref false) children

and instantiate pos (template : template) c parts =
  let doc = pos.doc in
  let { Template_build.walk; kids; attrs; values } = template.plan in
  let root = Web.clone_node c.root true in
  let nodes = Web.walk root walk in
  let last = ref false in
  let k = ref 0 in
  while !k < Array.length kids do
    let i = !k in
    k := i + 5;
    match get parts (get kids i) with
    | Child n ->
        let anchor = get kids (i + 2) and flags = get kids (i + 3) in
        let anchor = if anchor < 0 then Js.null else some (get nodes anchor) in
        let inner =
          { doc; parent = get nodes (get kids (i + 1)); cur = anchor;
            adopt = Js.null; svg = flags land c.kid_svg <> 0 }
        in
        if flags land Template_build.kid_only <> 0 then mount_children inner [ n ]
        else begin
          if flags land Template_build.kid_first_of_run <> 0 then
            last := flags land Template_build.kid_text_before <> 0;
          mount_node inner last n;
          if anchor != Js.null then
            match get kids (i + 4) with
            | 1 -> if not !last then Web.remove (node_of anchor)
            | 2 -> if !last then insert inner.parent (Web.create_comment doc "") anchor
            | _ -> ()
        end
    | Attribute _ | No_attribute -> ()
  done;
  for j = 0 to Array.length values - 1 do
    let i, v = get values j in
    set_attr false (get nodes i) "value" (Some v)
  done;
  let k = ref 0 in
  while !k < Array.length attrs do
    let i = !k in
    k := i + 3;
    match get parts (get attrs (i + 1)) with
    | Attribute a ->
        mount_attr doc (get attrs (i + 2) land c.attr_svg <> 0) (get nodes (get attrs i)) false a
    | Child _ | No_attribute -> ()
  done;
  insert pos.parent root pos.cur

and mount_attr doc svg el adopted = function
  | Static (name, value) -> if not adopted then set_attr svg el name (Some value)
  | Dynamic (name, f) -> Base.run_effect Scheduler.queue (fun () -> set_attr svg el name (f ()))
  | Handler (event, handler) -> add_handler doc el event handler

and mount_hole pos owned f =
  let start = if owned then Js.null else some (hole_start pos) in
  let stop = ref Js.null in
  let mounted = ref false in
  let text_node = ref Js.null in
  let place pos n =
    match n with
    | Text s -> text_node := some (text pos s)
    | _ ->
        text_node := Js.null;
        mount_node pos (ref false) n
  in
  Base.run_effect Scheduler.queue (fun () ->
      let n = f () in
      if not !mounted then begin
        mounted := true;
        let close () =
          drop_to_end pos;
          if not owned then stop := some (comment pos "]")
        in
        (try place pos n
         with e ->
           close ();
           raise e);
        close ()
      end
      else
        match n with
        | Text s when !text_node != Js.null ->
            let t = node_of !text_node in
            if Web.data t <> s then Web.set_data t s
        | _ ->
            if start == Js.null then begin
              Web.clear pos.parent "";
              place { pos with cur = Js.null; adopt = Js.null } n
            end
            else begin
              remove_between (node_of start) (node_of !stop);
              place { pos with cur = !stop; adopt = Js.null } n
            end)

and mount_each :
    type a.
    pos ->
    bool ->
    (unit -> a array) ->
    (a -> string) ->
    (a -> a -> bool) ->
    (a -> node) ->
    unit =
 fun pos owned items key equal render ->
  let start = if owned then Js.null else some (comment pos "[") in
  let source = State.memo ~equal:(fun _ _ -> false) items in
  let mount_row pos v =
    let first = ref pos.parent and last = ref pos.parent in
    let (), dispose =
      Base.mount (fun () ->
          Scheduler.untrack (fun () ->
              let n = render v in
              if Template.single_element n then begin
                mount_node pos (ref false) n;
                first := before pos;
                last := !first
              end
              else begin
                first := comment pos "[";
                mount_node pos (ref false) n;
                last := comment pos "]"
              end))
    in
    (!first, !last, dispose)
  in
  let make_entry pos k v =
    let first, last, dispose = mount_row pos v in
    { key = k; value = v; first; last; dispose }
  in
  let entries = ref [||] in
  let dispose_all es =
    for i = 0 to Array.length es - 1 do
      (get es i).dispose ()
    done
  in
  on_dispose (fun () -> dispose_all !entries);
  let first = State.peek source in
  let seen = Web.table () in
  for i = 0 to Array.length first - 1 do
    let v = get first i in
    let k = key v in
    if not (Web.table_has seen k) then begin
      Web.table_set seen k true;
      push !entries (make_entry pos k v)
    end
  done;
  let stop = if owned then (drop_to_end pos; Js.null) else some (comment pos "]") in
  let clear_all () =
    if start == Js.null then Web.clear pos.parent ""
    else Web.delete_between pos.parent (node_of start) (node_of stop)
  in
  let reconcile source =
    let items = [||] and keys = [||] and wanted = Web.table () in
    for j = 0 to Array.length source - 1 do
      let v = get source j in
      let k = key v in
      if Web.table_has wanted k then begin
        if (([%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]) : bool) then
          Web.console_error ("yuka: each: duplicate key " ^ k ^ ", the later item is left out")
      end
      else begin
        Web.table_set wanted k true;
        push items v;
        push keys k
      end
    done;
    let n = Array.length items in
    let es = !entries in
    let old = Web.table () in
    let removed = [||] in
    for i = 0 to Array.length es - 1 do
      let e = get es i in
      if Web.table_has wanted e.key then Web.table_set old e.key (i, e) else push removed e
    done;
    if Web.table_size old = 0 && Array.length es > 0 then begin
      dispose_all es;
      clear_all ()
    end
    else
      for i = 0 to Array.length removed - 1 do
        let e = get removed i in
        e.dispose ();
        remove_range e.first e.last
      done;
    let order = alloc n in
    for j = 0 to n - 1 do
      let o = find old (get keys j) in
      set order j (if o == Js.undefined then -1 else fst (defined o))
    done;
    let keep = lis order in
    let fresh anchor = { pos with cur = anchor; adopt = Js.null } in
    let anchor = ref stop in
    let next = alloc n in
    for j = n - 1 downto 0 do
      let item = get items j in
      let o = find old (get keys j) in
      let e =
        if o != Js.undefined then begin
          let e = snd (defined o) in
            if not (equal e.value item) then begin
              e.dispose ();
              let first, last, dispose = mount_row (fresh (some e.first)) item in
              remove_range e.first e.last;
              e.first <- first;
              e.last <- last;
              e.dispose <- dispose;
              e.value <- item
            end;
            if not (get keep j) then move_range pos.parent e.first e.last !anchor;
            e
        end
        else begin
          let e = make_entry (fresh !anchor) (get keys j) item in
          push es e;
          e
        end
      in
      set next j e;
      anchor := some e.first
    done;
    entries := next
  in
  Base.run_effect Scheduler.queue (fun () ->
      let next = State.get source in
      Scheduler.untrack (fun () -> reconcile next))

let mount_element pos tag attrs children =
  let svg = pos.svg || tag = "svg" in
  let raw = Web.lowercase tag in
  if raw = "script" || raw = "style" then (
    match children with
    | [] | [ Text _ ] | [ Hole _ ] -> ()
    | _ -> invalid_arg "Yuka: <script> and <style> take one text or one hole");
  let adopted = take pos 1 (fun [@u] n -> Web.local_name n = tag) in
  let is_adopted = adopted != Js.null in
  if (([%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]) : bool) then if pos.adopt != Js.null && not is_adopted then
    Dev.mismatch pos.parent ("<" ^ tag ^ ">") (Js.Null.toOption pos.cur);
  let el =
    if is_adopted then node_of adopted
    else if svg then Web.create_element_ns pos.doc svg_ns tag
    else Web.create_element pos.doc tag
  in
  let attrs = if is_adopted then (adopter_of pos.adopt).keep el tag attrs [@u] else attrs in
  let inner_svg = svg && tag <> "foreignObject" in
  let inner =
    if is_adopted then { pos with parent = el; cur = first_child el; svg = inner_svg }
    else { pos with parent = el; cur = Js.null; adopt = Js.null; svg = inner_svg }
  in
  mount_children inner children;
  if (([%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]) : bool) then if is_adopted && tag <> "textarea" then
    walk_region inner (fun [@u] n -> Dev.mismatch el "nothing" (Some n));
  mount_attrs pos.doc svg el is_adopted attrs;
  if not is_adopted then insert pos.parent el pos.cur

let mount_await pos async loading failed render =
  let status = Async.watch async in
  Types.with_browser_ids (Types.next_id () ^ "-") (fun () ->
      mount_hole pos false (fun () ->
          match State.get status with
          | Async.Pending -> loading
          | Async.Done v -> render v
          | Async.Failed m -> failed m))

let mount_catch pos last client =
  mount_node pos last (client (if pos.adopt != Js.null && pos.cur != Js.null then present (node_of pos.cur) else None))

let use_url_check () = url_hook := fun [@u] tag name v -> Url.check ~tag ~log:Types.log name v

let use_element () =
  use_url_check ();
  element_hook := fun [@u] pos tag attrs children -> mount_element pos tag attrs children

let use_await () =
  await_hook := { run = (fun [@u] pos async loading failed render -> mount_await pos async loading failed render) }
let use_slot () = slot_hook := fun [@u] pos slot -> mount_slot pos slot
let use_catch () = catch_hook := fun [@u] pos last client -> mount_catch pos last client

let start ~adopt container f =
  let doc = Web.owner_document container in
  let (), dispose =
    Scheduler.batch (fun () ->
        Base.mount (fun () ->
            let n = f () in
            if adopt == Js.null then Web.clear container "";
            let pos = { doc; parent = container; cur = first_child container; adopt; svg = false } in
            if (([%mel.raw {|typeof __YUKA_DEV__ === "undefined" || __YUKA_DEV__|}]) : bool) then begin
              mount_node pos (ref false) n;
              if adopt != Js.null then walk_region pos (fun [@u] x -> Dev.mismatch container "nothing" (Some x))
            end
            else mount_node pos (ref false) n))
  in
  dispose

let render container f = start ~adopt:Js.null container (Kind.fn f)
let changed : Web.node list ref = ref []

let rec keep el = function
  | Dynamic (("value" | "checked" | "selected") as name, f) :: rest ->
      let first = ref true in
      Base.run_effect Scheduler.queue (fun () ->
          let v = f () in
          if !first then first := false else set_attr false el name v);
      keep el rest
  | a :: rest -> a :: keep el rest
  | [] -> []

let adopter =
  {
    take =
      (fun [@u] pos kind matches ->
        let c = pos.cur in
        if c != Js.null && Web.node_type (node_of c) = kind && matches (node_of c) [@u] then begin
          skip pos (node_of c);
          c
        end
        else Js.null);
    rest = (fun [@u] pos -> walk_region pos (fun [@u] n -> Web.remove n));
    slot = (fun [@u] pos slot -> adopt_slot_now pos slot);
    keep =
      (fun [@u] el tag attrs ->
        match Web.touched el tag with
        | 0 -> attrs
        | k ->
            if k = 2 then changed := el :: !changed;
            keep el attrs);
  }

let hydrate container f =
  use_element ();
  Template.expander := (fun t p -> Template.expand t p);
  changed := [];
  let dispose = start ~adopt:(Js.Null.return adopter) container (Kind.fn f) in
  let els = !changed in
  changed := [];
  List.iter Web.fire (List.rev els);
  dispose

let roots : (unit -> unit [@u]) ref = ref (fun [@u] () -> ())

let render_root (container, f) =
  let dispose = render container f and before = !roots in
  roots :=
    fun [@u] () ->
      before () [@u];
      dispose ()

let stop_roots () =
  let stop = !roots in
  roots := (fun [@u] () -> ());
  stop () [@u]

let on_error : (string -> unit) ref = ref ignore

let cleanup_table : (unit -> unit) Web.table option ref = ref None

let cleanups () =
  match !cleanup_table with
  | Some t -> t
  | None ->
      let t = Web.table () in
      cleanup_table := Some t;
      t

let set_cleanup id f = Web.table_set (cleanups ()) (string_of_int id) f
let drop_cleanup id = Web.table_delete (cleanups ()) (string_of_int id)
let live_islands : Web.node list ref = ref []
let next_cleanup = ref 0

let register cleanup =
  incr next_cleanup;
  set_cleanup !next_cleanup cleanup;
  !next_cleanup

let field name fields =
  List.find_map (fun (k, v) -> if String.equal k name then Some v else None) fields

let has_value value id = match value with Some v -> String.equal v id | None -> false

let transport name input =
  let result, resolve, _ = Async.make () in
  let id = register ignore in
  let finish () = drop_cleanup id in
  let abort =
    Web.fetch_post
    ("/_yuka/action/" ^ Web.encode_uri name)
    (Json.to_string input)
    (fun status body ->
      finish ();
      let fields = Bridge.fields body in
      let answer = Bridge.of_response status fields in
      (match (answer, fields) with
      | Ok _, Some fields ->
          !Platform.acted ();
          !Platform.live_mark fields
      | _ -> ());
      resolve answer)
    (fun cancelled message ->
      finish ();
      resolve (Error (Status.Network (if cancelled then "cancelled" else message))))
  in
  if Web.table_has (cleanups ()) (string_of_int id) then begin
    set_cleanup id abort;
    let tie (owner : Base.owner) =
      let disposer = Base.add_disposer owner abort in
      Async.on_settled result (fun _ -> Base.remove_disposer owner disposer)
    in
    match !acting with
    | Some owner ->
        let rec chain (o : Base.owner) = (o, o.gen) :: (match o.parent with Some p -> chain p | None -> []) in
        let owners = chain owner in
        Web.microtask (fun () ->
            match List.find_opt (fun ((o : Base.owner), gen) -> o.gen = gen) owners with
            | Some (o, _) -> tie o
            | None -> abort ())
    | None -> Option.iter tie !(Base.current_owner ())
  end;
  result

let async_value id =
  let result, resolve, fail = Async.make () in
  let find () =
    let found =
      List.find_opt
        (fun s -> has_value (Web.get_attribute s "data-yuka-async") id)
        (Array.to_list
           (Web.query_all (Web.document ()) "script[data-yuka-async]"))
    in
    match found with
    | None -> false
    | Some script when Web.text_content script = "" -> false
    | Some script when
        Web.ready_state () = "loading"
        && Result.is_error (Json.of_string (Web.text_content script)) ->
        false
    | Some script ->
        (match Json.of_string (Web.text_content script) with
        | Ok (`Assoc fields) -> (
            match (field "ok" fields, field "error" fields) with
            | Some value, _ -> resolve value
            | None, Some (`String message) -> fail message
            | None, _ -> fail ("async value " ^ id ^ ": unexpected shape"))
        | Ok _ -> fail ("async value " ^ id ^ ": unexpected shape")
        | Error message -> fail ("async value " ^ id ^ ": bad JSON: " ^ message));
        true
  in
  if not (find ()) then begin
    let cleanup_id = register ignore in
    let touches nodes =
      Array.exists
        (fun n ->
          let own = if Web.local_name n = "script" then [| n |] else [||] in
          Array.exists
            (fun s -> has_value (Web.get_attribute s "data-yuka-async") id)
            (Array.append own (Web.query_all n "script[data-yuka-async]")))
        nodes
    in
    let disconnect =
      Web.watch_added (fun nodes ->
          touches nodes
          && find ()
          && (drop_cleanup cleanup_id;
              true))
    in
    set_cleanup cleanup_id disconnect
  end;
  result

let started_key = "__yuka_started"
let is_true = function Some true -> true | Some false | None -> false

type lazy_entry = {
  lazy_name : string;
  load : unit -> Island.entry Web.promise;
  mutable loading : Island.entry Web.promise option;
}

let lazy_entry ~name load = { lazy_name = name; load; loading = None }

let boot entries props island =
  let id = Option.value (Web.get_attribute island "data-id") ~default:"" in
  let name = Option.value (Web.get_attribute island "data-name") ~default:"" in
  let fail reason =
    Web.console_error ("yuka island " ^ id ^ " (" ^ name ^ "): " ^ reason);
    None
  in
  let entry = List.find_opt (fun e -> e.name = name) entries in
  match (entry, Web.table_get props id) with
  | None, _ -> fail "unknown island name"
  | _, None -> fail "props script not found"
  | Some entry, Some text -> (
      match Json.of_string text with
      | Error message -> fail ("bad props JSON: " ^ message)
      | Ok json -> (
          match entry.decode json with
          | Error message -> fail ("cannot decode props: " ^ message)
          | Ok build -> (
              let failed = ref false and dispose = ref ignore in
              let report e =
                let m = "yuka island " ^ id ^ " (" ^ name ^ "): " ^ Web.exn_to_string e in
                Web.console_error m;
                try !on_error m with _ -> ()
              in
              let stop d = try d () with e -> report e in
              let catch e =
                if not !failed then begin
                  failed := true;
                  let late = try !dispose (); None with d -> Some d in
                  report e;
                  Option.iter report late
                end
              in
              let o = Base.new_owner () in
              o.catch <- Some catch;
              o.env <- Scheduler.Root (Option.value (Web.get_attribute island "data-ctx") ~default:"");
              match Base.with_owner o (fun () -> Types.with_browser_ids (id ^ "-") (fun () -> hydrate island (Kind.of_fn build))) with
              | d when !failed ->
                  stop d;
                  Base.dispose_owner o;
                  None
              | d ->
                  let d () =
                    d ();
                    Base.dispose_owner o
                  in
                  dispose := d;
                  Some d
              | exception e ->
                  catch e;
                  None)))

let schedule strategy island run =
  match strategy with
  | Some "idle" -> Web.on_idle run
  | Some "visible" -> (
      match Web.first_element_child island with
      | Some child when Web.has_intersection_observer island ->
          Web.on_visible child run
      | _ ->
          run ();
          ignore)
  | Some "interaction" ->
      let events = [ "pointerover"; "focusin"; "touchstart" ] in
      let fired = ref false in
      let rec listener ev =
        ignore ev;
        if not !fired then begin
          fired := true;
          List.iter (fun e -> Web.remove_listener island e listener) events;
          run ()
        end
      in
      List.iter (fun e -> Web.add_listener island e listener) events;
      fun () -> List.iter (fun e -> Web.remove_listener island e listener) events
  | _ ->
      run ();
      ignore

let stop () =
  let pending = Web.table_values (cleanups ()) in
  Web.table_clear (cleanups ());
  Array.iter (fun f -> f ()) pending;
  List.iter (fun island -> Web.set_bool island started_key false) !live_islands;
  live_islands := [];
  !Platform.cleared ()

let cleanup_key = "__yuka_cleanup"

let stop_within el =
  let inside, outside = List.partition (fun island -> Web.contains el island) !live_islands in
  live_islands := outside;
  List.iter
    (fun island ->
      (match (Web.get_prop island cleanup_key : int option) with
      | Some id -> (
          let key = string_of_int id in
          match Web.table_get (cleanups ()) key with
          | Some f ->
              Web.table_delete (cleanups ()) key;
              f ()
          | None -> ())
      | None -> ());
      Web.set_bool island started_key false)
    inside

let load_lazy lazies name =
  match List.find_opt (fun l -> l.lazy_name = name) lazies with
  | None -> None
  | Some ({ loading = Some p; _ }) -> Some (p, ignore)
  | Some l ->
      let p = l.load () in
      l.loading <- Some p;
      Some (p, fun () -> l.loading <- None)

let start_island entries lazy_entries props island =
  Web.set_bool island started_key true;
  live_islands := island :: !live_islands;
  let id = register ignore in
  Web.set_prop island cleanup_key id;
  let fired = ref false in
  let name = Option.value (Web.get_attribute island "data-name") ~default:"" in
  let known = List.exists (fun e -> e.name = name) entries in
  let strategy = Web.get_attribute island "data-start" in
  let deferred =
    (not known)
    || (match strategy with
       | Some ("idle" | "visible" | "interaction") -> true
       | _ -> false)
  in
  let drop_events, replay_events =
    if deferred then Web.record_events island else (ignore, ignore)
  in
  let finish = function
    | Some dispose ->
        set_cleanup id dispose;
        replay_events ()
    | None ->
        drop_cleanup id;
        drop_events ()
  in
  let run () =
    fired := true;
    match if known then None else load_lazy lazy_entries name with
    | None -> finish (boot entries props island)
    | Some (promise, forget) ->
        let cancelled = ref false in
        set_cleanup id (fun () ->
            cancelled := true;
            drop_events ());
        let report reason =
          finish None;
          Web.console_error
            ("yuka island "
            ^ Option.value (Web.get_attribute island "data-id") ~default:""
            ^ " (" ^ name ^ "): cannot load code: " ^ reason)
        in
        Web.promise_then
          (fun entry ->
            if not !cancelled then finish (boot [ entry ] props island))
          (fun message ->
            forget ();
            if not !cancelled then report message)
          promise
  in
  let cancel = schedule strategy island run in
  if not !fired then
    set_cleanup id (fun () ->
        cancel ();
        drop_events ())

let transport_hook : (string -> Json.t -> (Json.t, Status.error) result Async.t) ref =
  ref (fun name _ -> failwith ("Yuka: no action transport for " ^ name ^ ": Action.send did not call Client.use_actions"))

let use_actions () = transport_hook := transport

let async_hook : (string -> Json.t Async.t) ref =
  ref (fun id -> failwith ("Yuka: no reader for async value " ^ id ^ ": Codec.async did not call Client.use_async"))

let use_async () = async_hook := async_value

let script_props script =
  match Web.get_attribute script "data-yuka-props" with
  | Some id -> Some (id, Web.text_content script)
  | None -> None

let start ?(lazy_entries = []) entries =
  Types.transport := (fun name input -> !transport_hook name input);
  Types.async_source := (fun id -> !async_hook id);
  let props = Web.table () in
  let waiting = ref [] in
  let island_id island =
    Option.value (Web.get_attribute island "data-id") ~default:""
  in
  let start_waiting ~final =
    let ready, rest =
      List.partition (fun (id, _) -> final || Web.table_has props id) !waiting
    in
    waiting := rest;
    List.iter
      (fun (_, island) ->
        let started : bool option = Web.get_prop island started_key in
        if not (is_true started) then
          start_island entries lazy_entries props island)
      (List.rev ready)
  in
  let note_island island =
    let started : bool option = Web.get_prop island started_key in
    if not (is_true started) then begin
      let id = island_id island in
      waiting :=
        if List.exists (fun (i, _) -> String.equal i id) !waiting then
          List.map (fun (i, n) -> if i = id then (i, island) else (i, n)) !waiting
        else (id, island) :: !waiting
    end
  in
  let note_script ~final script =
    match script_props script with
    | Some (id, text) ->
        if final || Result.is_ok (Json.of_string text) then
          Web.table_set props id text
    | None -> ()
  in
  let full ~final =
    let doc = Web.document () in
    Array.iter (note_script ~final) (Web.query_all doc "script[data-yuka-props]");
    Array.iter note_island (Web.query_all doc "yuka-island");
    start_waiting ~final
  in
  let parsed = Web.ready_state () <> "loading" in
  full ~final:parsed;
  if not parsed then begin
    let id = register ignore in
    let disconnect = ref ignore and remove_ready = ref ignore in
    let release () =
      !disconnect ();
      !remove_ready ();
      drop_cleanup id
    in
    disconnect :=
      Web.watch_added (fun nodes ->
          Array.iter
            (fun n ->
              if Web.local_name n = "yuka-island" then note_island n;
              if Web.local_name n = "script" then note_script ~final:false n;
              Array.iter note_island (Web.query_all n "yuka-island");
              Array.iter (note_script ~final:false)
                (Web.query_all n "script[data-yuka-props]"))
            nodes;
          start_waiting ~final:false;
          false);
    remove_ready :=
      Web.on_dom_ready (fun () ->
          full ~final:true;
          release ());
    set_cleanup id release
  end
