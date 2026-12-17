open Types

type cur = Host.node Js.null
type pos = { doc : Web.DOM.document; parent : Host.node; cur : cur; adopt : bool }

external next_sibling : Host.node -> cur = "nextSibling" [@@mel.get]
external first_child : Host.node -> cur = "firstChild" [@@mel.get]
external previous_sibling : Host.node -> cur = "previousSibling" [@@mel.get]
external last_child : Host.node -> cur = "lastChild" [@@mel.get]
external active_element : Web.DOM.document -> cur = "activeElement" [@@mel.get]
external contains : Host.node -> cur -> bool = "contains" [@@mel.send]
external parent : Host.node -> cur = "parentNode" [@@mel.get]
external insert : Host.node -> Host.node -> cur -> unit = "insertBefore" [@@mel.send]
external node_of : cur -> Host.node = "%identity"
external create_fragment : Web.DOM.document -> Host.node = "createDocumentFragment" [@@mel.send]
external push : 'a array -> 'a -> unit = "push" [@@mel.send]
external holder : insertBefore:(Host.node -> Host.node -> unit[@u]) -> _ = "" [@@mel.obj]
external as_node : _ Js.t -> Host.node = "%identity"

let some n : cur = Js.Null.return n
let repr (pos : pos) = Obj.repr pos
let mount_node pos n = Client.mount_at (repr pos) (ref false) n
let remove n = Web.DOM.Element.remove n
let comment_data n = Web.DOM.CharacterData.data (Host.as_data n)

let rec remove_between start stop =
  let n = next_sibling start in
  if n != Js.null && node_of n != stop then begin
    remove (node_of n);
    remove_between start stop
  end

let nodes_from first stop =
  let nodes = [||] in
  let rec go (n : cur) =
    if n != Js.null && n != stop then begin
      push nodes (node_of n);
      go (next_sibling (node_of n))
    end
  in
  go first;
  nodes

let region anchor parent =
  match anchor with
  | None -> nodes_from (first_child parent) Js.null
  | Some start ->
      let nodes = [||] in
      let rec go depth (n : cur) =
        if n != Js.null then begin
          let x = node_of n in
          let d = if Web.DOM.Node.nodeType x = 8 then comment_data x else "" in
          if d = "]" && depth = 0 then ()
          else begin
            push nodes x;
            go (if d = "]" then depth - 1 else if String.length d > 0 && d.[0] = '[' then depth + 1 else depth) (next_sibling x)
          end
        end
      in
      go 0 (next_sibling start);
      nodes

let beside = as_node (holder ~insertBefore:(fun [@u] n sibling -> insert (node_of (parent sibling)) n (some sibling)))

let off_page_mount pos n =
  let frag = create_fragment pos.doc in
  let stop = Host.as_element (Web.DOM.Document.createComment "" pos.doc) in
  insert frag stop Js.null;
  Client.mount_at (Client.off_page_at (repr pos) beside stop) (ref false) n;
  remove stop;
  (frag, nodes_from (first_child frag) Js.null)

let rec hold (p : boundary) n =
  match n with
  | Hole f -> Hole (held p f)
  | Fragment l -> Fragment (List.map (hold p) l)
  | Element { tag; attrs; children } -> Element { tag; attrs; children = List.map (hold p) children }
  | Template { template; parts } ->
      Template { template; parts = Array.map (function Child n -> Child (hold p n) | part -> part) parts }
  | Each { items; key; equal; render } -> Each { items; key; equal; render = (fun x -> hold p (render x)) }
  | Await { async; loading; failed; render; blocking } ->
      Await
        { async; loading = hold p loading; failed = (fun m -> hold p (failed m)); render = (fun v -> hold p (render v)); blocking }
  | Catch { children; fallback; client } -> Catch { children; fallback; client = (fun pos -> hold p (client pos)) }
  | Provide { add; children; client; pending = None } ->
      Provide { add; children; pending = None; client = (fun pos -> hold p (client pos)) }
  | Provide { pending = Some _; _ } | Text _ | Island _ | Slot _ -> n

and held p f =
  let anchor = ref None and parent_node = ref None and old = ref [||] and focused = ref Js.null and mounted = ref false and current = ref ignore and waiting = ref ignore in
  fun () ->
    (match !parent_node with
    | Some parent ->
        old := region !anchor parent;
        let active = active_element (Web.DOM.Node.ownerDocument parent |> Option.value ~default:Web.DOM.document) in
        focused := if Array.exists (fun x -> contains x active) !old then active else Js.null
    | None -> ());
    let changed = p.mark () in
    let host = Option.bind !(Base.current_owner ()) (fun (c : Base.owner) -> c.parent) in
    let o = Base.new_owner () in
    let cell = Option.map (fun h -> (h, Base.add_disposer h (fun () -> Base.dispose_owner o))) host in
    let release () =
      Option.iter (fun (h, c) -> Base.remove_disposer h c) cell;
      Base.dispose_owner o
    in
    let n = Base.with_owner o (fun () -> hold p (f ())) in
    let client pos =
      let pos : pos = Obj.obj pos in
      Base.with_owner o (fun () ->
          if not !mounted then begin
            mounted := true;
            current := release;
            parent_node := Some pos.parent;
            let before = if pos.cur != Js.null then previous_sibling (node_of pos.cur) else last_child pos.parent in
            anchor := if before != Js.null then Some (node_of before) else None;
            if pos.adopt then mount_node pos n
            else begin
              let frag, _ = off_page_mount pos n in
              insert pos.parent frag pos.cur
            end
          end
          else begin
            !waiting ();
            waiting := ignore;
            let frag, _ = off_page_mount pos n in
            if changed () then begin
              let stop = pos.cur and live = ref true in
              Base.own (fun () -> live := false);
              waiting := release;
              Array.iter (fun x -> insert pos.parent x stop) !old;
              if !focused != Js.null then Host.focus_node (node_of !focused);
              p.on_switch (fun () ->
                  if !live then begin
                    waiting := ignore;
                    Array.iter remove (region !anchor pos.parent);
                    !current ();
                    current := release;
                    insert pos.parent frag stop
                  end)
            end
            else begin
              !current ();
              current := release;
              insert pos.parent frag pos.cur
            end
          end);
      Fragment []
    in
    Provide { add = (fun e -> e); children = (fun () -> n); client; pending = None }

let mount pos fallback children (boundary : unit -> boundary) =
  let pos : pos = Obj.obj pos in
  let o = Base.new_owner () in
  Base.own (fun () -> Base.dispose_owner o);
  let p = boundary () in
  o.env <- p.bind o.env;
  let ids = Types.next_id () ^ "-" in
  let inside f = Base.with_owner o (fun () -> Types.with_browser_ids ids f) in
  let tree = hold p (Base.with_owner o (fun () -> Scheduler.untrack children)) in
  p.built ();
  let start = Client.hole_start_at (repr pos) in
  let filling =
    pos.adopt
    && String.length (comment_data start) > 2
    && (comment_data start).[1] = 's'
    && Host.ready_state () = "loading"
  in
  if filling then Web.DOM.CharacterData.setData (Host.as_data start) "[";
  let marked =
    pos.adopt && pos.cur != Js.null
    && Web.DOM.Node.nodeType (node_of pos.cur) = 8
    && comment_data (node_of pos.cur) = "[?"
  in
  let shown = filling || marked in
  if pos.adopt && (not shown) && p.idle () then begin
    inside (fun () -> mount_node pos tree);
    p.reveal ();
    Client.drop_rest_at (repr pos);
    ignore (Client.comment_at (repr pos) "]")
  end
  else begin
    let frag, _ = inside (fun () -> off_page_mount pos tree) in
    let dispose = ref ignore in
    if pos.adopt && not shown then Client.skip_region (repr pos)
    else if shown || not (p.idle ()) then begin
      let (), d =
        Base.mount (fun () ->
            Types.with_browser_ids ids (fun () ->
                if marked then begin
                  ignore (Client.hole_start_at (repr pos));
                  mount_node pos fallback;
                  Client.drop_rest_at (repr pos);
                  ignore (Client.comment_at (repr pos) "]")
                end
                else mount_node pos fallback))
      in
      Base.own d;
      dispose := d
    end;
    let stop = Client.comment_at (repr pos) "]" in
    p.on_idle (fun () ->
        !dispose ();
        remove_between start stop;
        insert (node_of (parent stop)) frag (some stop);
        p.reveal ())
  end
