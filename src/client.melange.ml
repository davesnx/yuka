include Island
open Types
open Async_reader

type container = Host.node
type 'a promise = 'a Host.promise

let promise_map = Host.promise_map

type cur = Host.node Js.null

external next_sibling : Host.node -> cur = "nextSibling" [@@mel.get]
external first_child : Host.node -> cur = "firstChild" [@@mel.get]
external previous_sibling : Host.node -> Host.node = "previousSibling" [@@mel.get]
external last_child : Host.node -> Host.node = "lastChild" [@@mel.get]
external insert : Host.node -> Host.node -> cur -> unit = "insertBefore" [@@mel.send]
external node_of : cur -> Host.node = "%identity"
external alloc : int -> 'a array = "Array" [@@mel.new]
external fill : 'a array -> 'a -> 'a array = "fill" [@@mel.send]
external push : 'a array -> 'a -> unit = "push" [@@mel.send]
external filter : 'a array -> ('a -> bool) -> 'a array = "filter" [@@mel.send]
external parent : Host.node -> cur = "parentNode" [@@mel.get]
external prop : 'o -> string -> 'a Js.undefined = "" [@@mel.get_index]
external flag : Host.event -> string -> bool Js.undefined = "" [@@mel.get_index]
external find : 'a Host.table -> string -> 'a Js.undefined = "get" [@@mel.send]
external defined : 'a Js.undefined -> 'a = "%identity"

external present : Host.node -> Obj.t option = "%identity"

let container id = Web.DOM.Document.getElementById id Web.DOM.document

let uncurry2 : ('a -> 'b -> 'c) -> ('a -> 'b -> 'c [@u]) = Obj.magic

let get = Array.unsafe_get
let set = Array.unsafe_set
let some n : cur = Js.Null.return n

type pos = {
  doc : Web.DOM.document;
  parent : Host.node;
  mutable cur : cur;
  adopt : bool;
  svg : bool;
}

type 'a row = {
  key : string;
  mutable value : 'a;
  mutable first : Host.node;
  mutable last : Host.node;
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

let take pos kind (matches : Host.node -> bool [@u]) : cur =
  let c = pos.cur in
  if pos.adopt && c != Js.null && Web.DOM.Node.nodeType (node_of c) = kind && matches (node_of c) [@u]
  then begin
    skip pos (node_of c);
    c
  end
  else Js.null

let comment_where pos (matches : string -> bool [@u]) data =
  let n = take pos 8 (fun [@u] n -> matches (Web.DOM.CharacterData.data (Host.as_data n)) [@u]) in
  if n != Js.null then node_of n
  else begin
    if Dev.on then if pos.adopt then
      Dev.mismatch pos.parent ("<!--" ^ data ^ "-->") (Js.Null.toOption pos.cur);
    let n = Host.as_element (Web.DOM.Document.createComment data pos.doc) in
    insert pos.parent n pos.cur;
    n
  end

let comment pos data = comment_where pos (fun [@u] d -> d = data) data

let opens d = String.length d > 0 && String.unsafe_get d 0 = '['

let hole_start pos = comment_where pos (fun [@u] d -> opens d) "["

let walk_region pos (visit : Host.node -> unit [@u]) =
  let rec go depth =
    let c = pos.cur in
    if c != Js.null then begin
      let n = node_of c in
      let d = if Web.DOM.Node.nodeType n = 8 then Web.DOM.CharacterData.data (Host.as_data n) else "" in
      if not (d = "]" && depth = 0) then begin
        skip pos n;
        visit n [@u];
        go (if opens d then depth + 1 else if d = "]" then depth - 1 else depth)
      end
    end
  in
  go 0

let drop_rest : (pos -> unit [@u]) ref = ref (fun [@u] _ -> ())
let adopt_slot : (pos -> slot -> bool [@u]) ref = ref (fun [@u] _ _ -> false)

let drop_to_end pos =
  if Dev.on then if pos.adopt then
    walk_region { pos with cur = pos.cur } (fun [@u] n ->
        Dev.mismatch pos.parent "nothing" (Some n));
  if pos.adopt then (!drop_rest) pos [@u]

let adopt_slot_now pos slot =
  take pos 8 (fun [@u] n -> Web.DOM.CharacterData.data (Host.as_data n) = "[$") != Js.null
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
  if pos.adopt && (!adopt_slot) pos slot [@u] then ()
  else begin
    if Dev.on then if pos.adopt then
      Dev.mismatch pos.parent "<!--[$-->" (Js.Null.toOption pos.cur);
    let start = Host.as_element (Web.DOM.Document.createComment "[$" pos.doc) in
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
    if Web.DOM.CharacterData.data (Host.as_data n) <> s then begin
      if Dev.on then
        if not (List.mem (Web.DOM.Element.localName pos.parent) [ "script"; "style" ]) then
          Dev.mismatch pos.parent ("\"" ^ s ^ "\"") (Some n);
      Web.DOM.CharacterData.setData (Host.as_data n) s
    end;
    n
  end
  else begin
    if Dev.on then if pos.adopt && s <> "" then
      Dev.mismatch pos.parent ("\"" ^ s ^ "\"") (Js.Null.toOption pos.cur);
    let n = Host.as_element (Web.DOM.Document.createTextNode s pos.doc) in
    insert pos.parent n pos.cur;
    n
  end

let rec remove_between start stop =
  let n = next_sibling start in
  if n != Js.null && node_of n != stop then begin
    Web.DOM.Element.remove (node_of n);
    remove_between start stop
  end

let remove_range first last =
  if first != last then remove_between first last;
  Web.DOM.Element.remove first;
  if first != last then Web.DOM.Element.remove last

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
    | Some v -> Some ((!url_hook) (Host.lowercase (Web.DOM.Element.localName el)) (Host.lowercase name) v [@u])
    | None -> None
  in
  match name with
  | _ when svg -> (
      match value with
      | Some v -> Web.DOM.Element.setAttribute ~name:name ~value:v el
      | None -> Web.DOM.Element.removeAttribute name el)
  | "value" -> Host.set_string el "value" (match value with Some v -> v | None -> "")
  | "checked" | "selected" ->
      Host.set_bool el name
        (match value with None | Some "false" -> false | Some _ -> true)
  | _ -> (
      match value with
      | Some v -> Web.DOM.Element.setAttribute ~name:name ~value:v el
      | None -> Web.DOM.Element.removeAttribute name el)

let stopped_key = Platform.stopped_key

type handler = { run : Host.event -> unit; owner : Base.owner; gen : int }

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
    | Some e -> ( try Base.fail owner e with e -> Host.microtask (fun () -> raise e))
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
          Host.set_flag ev stopped_key true
      done
    end;
    if flag ev stopped_key != Js.Undefined.return true then begin
      let p = parent n in
      if p != Js.null then go (node_of p)
    end
  in
  go (Host.target_element (Web.DOM.Event.target ev))

let delegate doc event =
  let mark = "__yuka_delegation_" ^ event in
  if (prop doc mark : bool Js.undefined) == Js.undefined then begin
    Host.set_prop doc mark true;
    Web.DOM.EventTarget.addEventListener event (dispatch event) doc
  end

let add_handler doc el event handler =
  let owner = match !(Base.current_owner ()) with Some o -> o | None -> Base.new_owner () in
  if non_bubbling event then begin
    let handler = acting_as !(Base.current_owner ()) handler in
    let handler ev = ignore (handle owner handler ev) in
    Web.DOM.EventTarget.addEventListener event handler el;
    on_dispose (fun () -> Web.DOM.EventTarget.removeEventListener event handler el)
  end
  else begin
    delegate doc event;
    on_dispose ignore;
    let key = handlers_key event in
    let h = { run = handler; owner; gen = owner.gen } in
    let hs = prop el key in
    if hs == Js.undefined then Host.set_prop el key [| h |]
    else begin
      let hs = filter (defined hs) live in
      push hs h;
      Host.set_prop el key hs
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
  let t = Web.DOM.Document.createElement "template" doc in
  Web.DOM.Element.setInnerHTML t (if svg then "<svg>" ^ template.markup ^ "</svg>" else template.markup);
  let only c = if c != Js.null && next_sibling (node_of c) == Js.null then c else Js.null in
  let top = only (first_child (Host.as_element (Web.DOM.HTMLTemplateElement.content t))) in
  let parsed = if svg && top != Js.null then only (first_child (node_of top)) else top in
  if Dev.on then
    if template.code <> "" && not (parsed != Js.null && Template.same_shape template (node_of parsed)) then
      Dev.mismatch (Host.as_element (Web.DOM.HTMLTemplateElement.content t))
        ("the tree of the template " ^ template.markup ^ if svg then " inside <svg>" else "")
        (Js.Null.toOption (first_child (Host.as_element (Web.DOM.HTMLTemplateElement.content t))));
  if
    parsed != Js.null
    && (template.code <> ""
       || (uncurry2 !Template.check) template (node_of parsed) [@u])
  then
    Some
      {
        root = Web.DOM.Document.importNode (node_of parsed) ~deep:true doc;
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
  | Await { async; loading; failed; render; _ } ->
      last := false;
      !await_hook.run pos async loading failed render [@u]
  | Slot slot ->
      last := false;
      (!slot_hook) pos slot [@u]
  | Template { template; parts }
    when pos.adopt || (not template.fixed_root) || template.clones land (if pos.svg then 2 else 1) = 0 ->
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
  let root = Web.DOM.Node.cloneNode ~deep:true c.root in
  let nodes = Host.walk root walk in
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
            adopt = false; svg = flags land c.kid_svg <> 0 }
        in
        if flags land Template_build.kid_only <> 0 then mount_children inner [ n ]
        else begin
          if flags land Template_build.kid_first_of_run <> 0 then
            last := flags land Template_build.kid_text_before <> 0;
          mount_node inner last n;
          if anchor != Js.null then
            match get kids (i + 4) with
            | 1 -> if not !last then Web.DOM.Element.remove (node_of anchor)
            | 2 -> if !last then insert inner.parent (Host.as_element (Web.DOM.Document.createComment "" doc)) anchor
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
            if Web.DOM.CharacterData.data (Host.as_data t) <> s then Web.DOM.CharacterData.setData (Host.as_data t) s
        | _ ->
            if start == Js.null then begin
              Web.DOM.Node.setTextContent pos.parent "";
              place { pos with cur = Js.null; adopt = false } n
            end
            else begin
              remove_between (node_of start) (node_of !stop);
              place { pos with cur = !stop; adopt = false } n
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
  let seen = Host.table () in
  for i = 0 to Array.length first - 1 do
    let v = get first i in
    let k = key v in
    if not (Host.table_has seen k) then begin
      Host.table_set seen k true;
      push !entries (make_entry pos k v)
    end
  done;
  let stop = if owned then (drop_to_end pos; Js.null) else some (comment pos "]") in
  let clear_all () =
    if start == Js.null then Web.DOM.Node.setTextContent pos.parent ""
    else Host.delete_between pos.parent (node_of start) (node_of stop)
  in
  let reconcile source =
    let items = [||] and keys = [||] and wanted = Host.table () in
    for j = 0 to Array.length source - 1 do
      let v = get source j in
      let k = key v in
      if Host.table_has wanted k then begin
        if Dev.on then
          Host.console_error ("yuka: each: duplicate key " ^ k ^ ", the later item is left out")
      end
      else begin
        Host.table_set wanted k true;
        push items v;
        push keys k
      end
    done;
    let n = Array.length items in
    let es = !entries in
    let old = Host.table () in
    let removed = [||] in
    for i = 0 to Array.length es - 1 do
      let e = get es i in
      if Host.table_has wanted e.key then Host.table_set old e.key (i, e) else push removed e
    done;
    if Host.table_size old = 0 && Array.length es > 0 then begin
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
    let fresh anchor = { pos with cur = anchor; adopt = false } in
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
      Scheduler.untrack (fun () ->
          if Dev.on then Scheduler.body := false;
          reconcile next))

let keep_hook : (Host.node -> string -> attr list -> attr list [@u]) ref = ref (fun [@u] _ _ a -> a)

let mount_element pos tag attrs children =
  let svg = pos.svg || tag = "svg" in
  let raw = Host.lowercase tag in
  if raw = "script" || raw = "style" then (
    match children with
    | [] | [ Text _ ] | [ Hole _ ] -> ()
    | _ -> invalid_arg "Yuka: <script> and <style> take one text or one hole");
  let adopted = take pos 1 (fun [@u] n -> Web.DOM.Element.localName n = tag) in
  let is_adopted = adopted != Js.null in
  if Dev.on then if pos.adopt && not is_adopted then
    Dev.mismatch pos.parent ("<" ^ tag ^ ">") (Js.Null.toOption pos.cur);
  let el =
    if is_adopted then node_of adopted
    else if svg then Web.DOM.Document.createElementNS ~namespace:svg_ns ~name:tag pos.doc
    else Web.DOM.Document.createElement tag pos.doc
  in
  let attrs = if is_adopted then (!keep_hook) el tag attrs [@u] else attrs in
  let inner_svg = svg && tag <> "foreignObject" in
  let inner =
    if is_adopted then { pos with parent = el; cur = first_child el; svg = inner_svg }
    else { pos with parent = el; cur = Js.null; adopt = false; svg = inner_svg }
  in
  mount_children inner children;
  if Dev.on then if is_adopted && tag <> "textarea" then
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
  mount_node pos last (client (if pos.adopt && pos.cur != Js.null then present (node_of pos.cur) else None))

let use_url_check () = url_hook := fun [@u] tag name v -> Url.check ~tag ~log:Types.log name v

let use_element () =
  use_url_check ();
  element_hook := fun [@u] pos tag attrs children -> mount_element pos tag attrs children

let use_await () =
  await_hook := { run = (fun [@u] pos async loading failed render -> mount_await pos async loading failed render) }
let use_slot () = slot_hook := fun [@u] pos slot -> mount_slot pos slot
let use_catch () = catch_hook := fun [@u] pos last client -> mount_catch pos last client

let start ~adopt container f =
  let doc = match Web.DOM.Node.ownerDocument container with Some d -> d | None -> Web.DOM.document in
  let (), dispose =
    Scheduler.batch (fun () ->
        Base.mount (fun () ->
            let n = if Dev.on then Scheduler.with_body true f else f () in
            if not adopt then Web.DOM.Node.setTextContent container "";
            let pos = { doc; parent = container; cur = first_child container; adopt; svg = false } in
            if Dev.on then begin
              mount_node pos (ref false) n;
              if adopt then walk_region pos (fun [@u] x -> Dev.mismatch container "nothing" (Some x))
            end
            else mount_node pos (ref false) n))
  in
  dispose

let render container f = start ~adopt:false container (Kind.fn f)
let changed : Host.node list ref = ref []

let rec keep el = function
  | Dynamic (("value" | "checked" | "selected") as name, f) :: rest ->
      let first = ref true in
      Base.run_effect Scheduler.queue (fun () ->
          let v = f () in
          if !first then first := false else set_attr false el name v);
      keep el rest
  | a :: rest -> a :: keep el rest
  | [] -> []

let hydrate container f =
  use_element ();
  keep_hook :=
    (fun [@u] el tag attrs ->
      match Host.touched el tag with
      | 0 -> attrs
      | k ->
          if k = 2 then changed := el :: !changed;
          keep el attrs);
  drop_rest := (fun [@u] pos -> walk_region pos (fun [@u] n -> Web.DOM.Element.remove n));
  adopt_slot := (fun [@u] pos slot -> adopt_slot_now pos slot);
  Template.expander := (fun t p -> Template.expand t p);
  changed := [];
  let dispose = start ~adopt:true container (Kind.fn f) in
  let els = !changed in
  changed := [];
  List.iter Host.fire (List.rev els);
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

let live_islands : Host.node list ref = ref []

(* The action calls in flight, with their abort. {!stop} does not abort
   them, so a swap of the whole page leaves them: an abort cannot undo the
   work of the server. {!abort_calls} does, at [Yuka.stop]. *)
let calls : (unit -> unit) Host.table = Host.table ()
let next_call = ref 0

let abort_calls () =
  let pending = Host.table_values calls in
  Host.table_clear calls;
  Array.iter (fun f -> f ()) pending

let transport name input k =
  incr next_call;
  let id = string_of_int !next_call in
  let finish () = Host.table_delete calls id in
  Host.table_set calls id ignore;
  let abort =
    Host.fetch_post
    (Host.base () ^ "/_yuka/action/" ^ Host.encode_uri name)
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
      k answer)
    (fun cancelled message ->
      finish ();
      k (Error (Status.Network (if cancelled then "cancelled" else message))))
  in
  if Host.table_has calls id then Host.table_set calls id abort;
  abort

let own_call result abort =
  let tie (owner : Base.owner) =
    let disposer = Base.add_disposer owner abort in
    Async.on_settled result (fun _ -> Base.remove_disposer owner disposer)
  in
  match !acting with
  | Some owner ->
      let rec chain (o : Base.owner) = (o, o.gen) :: (match o.parent with Some p -> chain p | None -> []) in
      let owners = chain owner in
      Host.microtask (fun () ->
          match List.find_opt (fun ((o : Base.owner), gen) -> o.gen = gen) owners with
          | Some (o, _) -> tie o
          | None -> abort ())
  | None -> Option.iter tie !(Base.current_owner ())

let started_key = "__yuka_started"
let is_true = function Some true -> true | Some false | None -> false

type lazy_entry = {
  lazy_name : string;
  load : unit -> Island.entry Host.promise;
  mutable loading : Island.entry Host.promise option;
}

let lazy_entry ~name load = { lazy_name = name; load; loading = None }

let props_key = "__yuka_props"

let scope id island =
  match (Web.DOM.Element.getAttribute "data-persist" island, Web.DOM.Element.getAttribute "data-scope" island) with
  | Some k, _ -> Types.persist_scope k
  | None, Some s -> s
  | None, None -> id ^ "-"

let boot ~id entries props island =
  let name = Option.value (Web.DOM.Element.getAttribute "data-name" island) ~default:"" in
  let fail reason =
    Host.console_error ("yuka island " ^ id ^ " (" ^ name ^ "): " ^ reason);
    None
  in
  let entry = List.find_opt (fun e -> e.name = name) entries in
  match (entry, Host.table_get props id) with
  | None, _ -> fail "unknown island name"
  | _, None -> fail "props script not found"
  | Some entry, Some text -> (
      match Json.of_string text with
      | Error message -> fail ("bad props JSON: " ^ message)
      | Ok json -> (
          let setters = ref [] in
          Types.prop_target := (fun key f -> setters := (key, f) :: !setters);
          let decoded = match entry.decode json with r -> r | exception e -> Error (Host.exn_to_string e) in
          Types.prop_target := (fun _ _ -> ());
          match decoded with
          | Error message -> fail ("cannot decode props: " ^ message)
          | Ok build -> (
              let failed = ref false and dispose = ref ignore in
              let report e =
                let m = "yuka island " ^ id ^ " (" ^ name ^ "): " ^ Host.exn_to_string e in
                Host.console_error m;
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
              o.env <- Scheduler.Root (Option.value (Web.DOM.Element.getAttribute "data-ctx" island) ~default:"");
              match
                Base.with_owner o (fun () ->
                    Types.with_browser_ids (scope id island) (fun () -> Types.in_island id (fun () -> hydrate island (Kind.of_fn build))))
              with
              | d when !failed ->
                  stop d;
                  Base.dispose_owner o;
                  None
              | d ->
                  let d () =
                    Host.set_prop island props_key Js.null;
                    d ();
                    Base.dispose_owner o
                  in
                  dispose := d;
                  Host.set_prop island props_key (List.rev !setters);
                  Some d
              | exception e ->
                  catch e;
                  None)))

let schedule strategy island run =
  match strategy with
  | Some "idle" -> Host.on_idle run
  | Some "visible" -> (
      match (Web.DOM.Element.firstElementChild island) with
      | Some child when Host.has_intersection_observer island ->
          Host.on_visible child run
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
          List.iter (fun e -> Web.DOM.EventTarget.removeEventListener e listener island) events;
          run ()
        end
      in
      List.iter (fun e -> Web.DOM.EventTarget.addEventListener e listener island) events;
      fun () -> List.iter (fun e -> Web.DOM.EventTarget.removeEventListener e listener island) events
  | _ ->
      run ();
      ignore

let cleanup_key = "__yuka_cleanup"

let take_cleanup island =
  match (Host.get_prop island cleanup_key : int option) with
  | Some id -> (
      let key = string_of_int id in
      match Host.table_get (cleanups ()) key with
      | Some f ->
          Host.table_delete (cleanups ()) key;
          Some (key, f)
      | None -> None)
  | None -> None

let in_kept keep island = List.exists (fun k -> Web.DOM.Node.contains island k) keep

let stop ?(keep = []) () =
  let kept, stopped = List.partition (in_kept keep) !live_islands in
  let held = List.map take_cleanup kept in
  let pending = Host.table_values (cleanups ()) in
  Host.table_clear (cleanups ());
  List.iter (Option.iter (fun (key, f) -> Host.table_set (cleanups ()) key f)) held;
  Array.iter (fun f -> f ()) pending;
  List.iter (fun island -> Host.set_bool island started_key false) stopped;
  live_islands := kept;
  match keep with [] -> !Platform.cleared () | _ -> ()

let stop_within ?(keep = []) el =
  let inside, outside =
    List.partition (fun island -> Web.DOM.Node.contains island el && not (in_kept keep island)) !live_islands
  in
  live_islands := outside;
  List.iter
    (fun island ->
      Option.iter (fun (_, f) -> f ()) (take_cleanup island);
      Host.set_bool island started_key false)
    inside

external get_attribute_null : Host.node -> string -> string Js.null = "getAttribute" [@@mel.send]
external has_attribute : Host.node -> string -> bool = "hasAttribute" [@@mel.send]
external attribute_text : Host.node -> string -> string = "getAttribute" [@@mel.send]

let update island text =
  match ((Host.get_prop island props_key : (string * (Json.t -> unit)) list option), Json.of_string text) with
  | Some setters, Ok (`Assoc fields) ->
      Scheduler.batch (fun () ->
          List.iter
            (fun (key, f) ->
              f (match List.find_opt (fun (k, _) -> k = key) fields with Some (_, j) -> j | None -> `Null))
            setters)
  | _ -> ()

external child_list : Host.node -> 'a = "childNodes" [@@mel.get]
external array_from : 'a -> Host.node array = "from" [@@mel.scope "Array"]
external attribute_names : Host.node -> string array = "getAttributeNames" [@@mel.send]
external adopt_node : Host.node -> Host.node = "adoptNode" [@@mel.scope "document"]
external query_all : Host.node -> string -> Host.node array = "querySelectorAll" [@@mel.send]

external split : string -> string -> string array = "split" [@@mel.send]
external join : string array -> string -> string = "join" [@@mel.send]
external map : 'a array -> ('a -> 'b[@mel.uncurry]) -> 'b array = "map" [@@mel.send]

let persisted root =
  Array.to_list
    (filter (array_from (query_all root "yuka-island[data-persist]")) (fun island ->
         Option.is_some (Host.get_prop island props_key : (string * (Json.t -> unit)) list option)))

let contexts el =
  match Js.Null.toOption (get_attribute_null el "data-ctx") with
  | None -> []
  | Some c ->
      Array.to_list
        (map (split c " ") (fun pair -> match split pair "=" with [| n; id |] -> (n, id) | _ -> ("", "")))

let renamed = ref 0

let graft root fresh kept =
  let fresh = adopt_node fresh in
  let pairs = ref [] and placed = ref [] and updates = ref [] and feeds = ref [] in
  let spots = ref (Array.to_list (query_all fresh "yuka-island[data-persist]")) in
  let rec chain top n acc =
    if n == top then acc else match Js.Null.toOption (parent n) with Some p -> chain top p (n :: acc) | None -> []
  in
  let rec path ns os =
    match (ns, os) with
    | [ n ], [ o ] -> pairs := (n, o) :: !pairs; true
    | n :: (_ :: _ as ns), o :: (_ :: _ as os)
      when Web.DOM.Element.localName n = Web.DOM.Element.localName o
           && Web.DOM.Element.localName n <> "yuka-island"
           && not (List.exists (fun (n', o') -> (n == n') <> (o == o')) !pairs) ->
        pairs := (n, o) :: !pairs;
        path ns os
    | _ -> false
  in
  let take scope old =
    let same f =
      get_attribute_null f "data-persist" == get_attribute_null old "data-persist"
      && get_attribute_null f "data-name" == get_attribute_null old "data-name"
      && Web.DOM.Node.contains f scope
    in
    match List.find_opt same !spots with
    | None -> None
    | Some f ->
        spots := snd (List.partition (fun n -> n == f) !spots);
        let id = attribute_text f "data-id" in
        let script = query_all (node_of (parent f)) ("script[data-yuka-props=\"" ^ id ^ "\"]") in
        updates := (old, id, if Array.length script > 0 then Web.DOM.Node.textContent script.(0) else "") :: !updates;
        List.iter
          (fun (name, b) ->
            match List.find_opt (fun (n, _) -> n = name) (contexts old) with
            | Some (_, a) when not (List.exists (fun (a', _, _, _, _) -> a' = a) !feeds) ->
                let sel = "script[data-yuka-context=\"" ^ b ^ "\"]" in
                let found = query_all fresh sel in
                let found = if Array.length found > 0 then found else query_all scope sel in
                if Array.length found > 0 then feeds := (a, name, b, Web.DOM.Node.textContent found.(0), old) :: !feeds
            | _ -> ())
          (contexts f);
        Some f
  in
  List.iter
    (fun old ->
      match List.find_opt (fun (o, _) -> Web.DOM.Node.contains old o) !placed with
      | Some (_, place) -> ignore (take place old)
      | None -> (
          match take fresh old with
          | None -> ()
          | Some f ->
              placed := (old, f) :: !placed;
              (* Keep the ancestors of the island in place while the tags match:
                 Chrome drops a click when an ancestor of the pressed element
                 moves between mousedown and mouseup. *)
              if not (path (chain fresh f []) (chain root old [])) then begin
                insert (node_of (parent f)) old (Js.Null.return f);
                Web.DOM.Element.remove f
              end))
    kept;
  List.iter
    (fun (old, _) ->
      Array.iter
        (fun i ->
          incr renamed;
          let n = "~i" ^ string_of_int !renamed in
          if not (has_attribute i "data-scope") then
            Web.DOM.Element.setAttribute ~name:"data-scope" ~value:(attribute_text i "data-id" ^ "-") i;
          Array.iter
            (fun s -> Web.DOM.Element.setAttribute ~name:"data-yuka-props" ~value:n s)
            (query_all old ("script[data-yuka-props=\"" ^ attribute_text i "data-id" ^ "\"]"));
          Web.DOM.Element.setAttribute ~name:"data-id" ~value:n i)
        (query_all old "yuka-island"))
    !placed;
  (match fst (List.partition (fun (a, _, b, _, _) -> a <> b) !feeds) with
  | [] -> ()
  | taken ->
      let others = ref [] in
      let rename id =
        if not (List.exists (fun (a, _, _, _, _) -> a = id) taken) then id
        else
          match List.find_opt (fun (o, _) -> o = id) !others with
          | Some (_, n) -> n
          | None ->
              incr renamed;
              let n = "~" ^ string_of_int !renamed in
              others := (id, n) :: !others;
              n
      in
      let moved = List.map fst !placed in
      Array.iter
        (fun s ->
          if not (in_kept moved s) then
            Web.DOM.Element.setAttribute ~name:"data-yuka-context"
              ~value:(rename (attribute_text s "data-yuka-context"))
              s)
        (query_all fresh "script[data-yuka-context]");
      Array.iter
        (fun i ->
          if not (in_kept moved i) then
            Web.DOM.Element.setAttribute ~name:"data-ctx"
              ~value:(join (map (split (attribute_text i "data-ctx") " ") (fun pair ->
                          match split pair "=" with [| name; id |] -> name ^ "=" ^ rename id | _ -> pair)) " ")
              i)
        (query_all fresh "yuka-island[data-ctx]"));
  let rec merge into from =
    let wanted =
      List.map
        (fun n ->
          match List.find_opt (fun (f, _) -> f == n) !pairs with
          | Some (_, o) ->
              if Web.DOM.Element.localName o <> "yuka-island" then begin
                Array.iter
                  (fun a -> if not (has_attribute n a) then Web.DOM.Element.removeAttribute a o)
                  (attribute_names o);
                Array.iter
                  (fun a ->
                    if get_attribute_null n a != get_attribute_null o a then
                      Web.DOM.Element.setAttribute ~name:a ~value:(attribute_text n a) o)
                  (attribute_names n);
                merge o n
              end;
              o
          | None -> n)
        (Array.to_list (array_from (child_list from)))
    in
    Array.iter (fun c -> if not (List.memq c wanted) then Web.DOM.Element.remove c) (array_from (child_list into));
    let next = ref (first_child into) in
    List.iter (fun n -> if Js.Null.return n == !next then next := next_sibling n else insert into n !next) wanted
  in
  merge root fresh;
  let here, gone = List.partition (fun old -> Web.DOM.Node.contains old root) kept in
  List.iter (stop_within ~keep:here) gone;
  let script name id text =
    let s = Web.DOM.Document.createElement "script" Web.DOM.document in
    Web.DOM.Element.setAttribute ~name:"type" ~value:"application/json" s;
    Web.DOM.Element.setAttribute ~name ~value:id s;
    Web.DOM.Node.setTextContent s text;
    s
  in
  let find sel = Web.DOM.Document.querySelector sel Web.DOM.document in
  List.iter
    (fun (old, id, text) ->
      if List.memq old here then begin
        Web.DOM.Element.setAttribute ~name:"data-id" ~value:id old;
        if text <> "" && Option.is_none (find ("script[data-yuka-props=\"" ^ id ^ "\"]")) then
          insert (node_of (parent old)) (script "data-yuka-props" id text) (next_sibling old);
        update old text
      end)
    !updates;
  List.iter
    (fun (a, name, _, text, old) ->
      if List.memq old here then
        match find ("script[data-yuka-context=\"" ^ a ^ "\"]") with
        | Some s -> Web.DOM.Node.setTextContent s text
        | None ->
            let s = script "data-yuka-context" a text in
            Web.DOM.Element.setAttribute ~name:"data-name" ~value:name s;
            insert (node_of (parent old)) s (next_sibling old))
    !feeds;
  Scheduler.batch (fun () -> List.iter (fun (a, name, _, text, _) -> !Platform.fed a name text) !feeds)

let load_lazy lazies name =
  match List.find_opt (fun l -> l.lazy_name = name) lazies with
  | None -> None
  | Some ({ loading = Some p; _ }) -> Some (p, ignore)
  | Some l ->
      let p = l.load () in
      l.loading <- Some p;
      Some (p, fun () -> l.loading <- None)

let start_island entries lazy_entries props island =
  let noted = attribute_text island "data-id" in
  Host.set_bool island started_key true;
  live_islands := island :: !live_islands;
  let id = register ignore in
  Host.set_prop island cleanup_key id;
  let fired = ref false in
  let name = Option.value (Web.DOM.Element.getAttribute "data-name" island) ~default:"" in
  let known = List.exists (fun e -> e.name = name) entries in
  let strategy = Web.DOM.Element.getAttribute "data-start" island in
  let deferred =
    (not known)
    || (match strategy with
       | Some ("idle" | "visible" | "interaction") -> true
       | _ -> false)
  in
  let drop_events, replay_events =
    if deferred then Host.record_events island else (ignore, ignore)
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
    | None -> finish (boot ~id:noted entries props island)
    | Some (promise, forget) ->
        let cancelled = ref false in
        set_cleanup id (fun () ->
            cancelled := true;
            drop_events ());
        let report reason =
          finish None;
          Host.console_error
            ("yuka island "
            ^ Option.value (Web.DOM.Element.getAttribute "data-id" island) ~default:""
            ^ " (" ^ name ^ "): cannot load code: " ^ reason)
        in
        Host.promise_then
          (fun entry ->
            if not !cancelled then finish (boot ~id:noted [ entry ] props island))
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

let transport_hook : (string -> Json.t -> ((Json.t, Status.error) result -> unit) -> unit -> unit) ref =
  ref (fun name _ _ -> failwith ("Yuka: no action transport for " ^ name ^ ": Action.send did not call Client.use_actions"))

let use_actions () = transport_hook := transport

let script_props script =
  match (Web.DOM.Element.getAttribute "data-yuka-props" script) with
  | Some id -> Some (id, Web.DOM.Node.textContent script)
  | None -> None

let start ?(lazy_entries = []) entries =
  Bridge.send := (fun name input k -> !transport_hook name input k);
  Types.async_source := (fun id -> !async_hook id);
  let props = Host.table () in
  let waiting = ref [] in
  let island_id island =
    Option.value (Web.DOM.Element.getAttribute "data-id" island) ~default:""
  in
  let start_waiting ~final =
    let ready, rest =
      List.partition (fun (id, _) -> final || Host.table_has props id) !waiting
    in
    waiting := rest;
    List.iter
      (fun (_, island) ->
        let started : bool option = Host.get_prop island started_key in
        if not (is_true started) then
          start_island entries lazy_entries props island)
      (List.rev ready)
  in
  let note_island island =
    let started : bool option = Host.get_prop island started_key in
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
          Host.table_set props id text
    | None -> ()
  in
  let full ~final =
    let doc = Web.DOM.document in
    Array.iter (note_script ~final) (Web.DOM.NodeList.toArray (Web.DOM.Document.querySelectorAll "script[data-yuka-props]" doc));
    Array.iter note_island (Web.DOM.NodeList.toArray (Web.DOM.Document.querySelectorAll "yuka-island" doc));
    start_waiting ~final
  in
  let parsed = Host.ready_state () <> "loading" in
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
      Host.watch_added (fun nodes ->
          Array.iter
            (fun n ->
              if Web.DOM.Element.localName n = "yuka-island" then note_island n;
              if Web.DOM.Element.localName n = "script" then note_script ~final:false n;
              Array.iter note_island (Web.DOM.NodeList.toArray (Web.DOM.Element.querySelectorAll "yuka-island" n));
              Array.iter (note_script ~final:false)
                (Web.DOM.NodeList.toArray (Web.DOM.Element.querySelectorAll "script[data-yuka-props]" n)))
            nodes;
          start_waiting ~final:false;
          false);
    remove_ready :=
      Host.on_dom_ready (fun () ->
          full ~final:true;
          release ());
    set_cleanup id release
  end
