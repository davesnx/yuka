(* The swap of a page that keeps islands: Navigation calls it, so it loads
   with the navigation code and not with the islands. *)

type cur = Host.node Js.null

external next_sibling : Host.node -> cur = "nextSibling" [@@mel.get]
external first_child : Host.node -> cur = "firstChild" [@@mel.get]
external insert : Host.node -> Host.node -> cur -> unit = "insertBefore" [@@mel.send]
external node_of : cur -> Host.node = "%identity"
external filter : 'a array -> ('a -> bool) -> 'a array = "filter" [@@mel.send]
external parent : Host.node -> cur = "parentNode" [@@mel.get]
external get_attribute_null : Host.node -> string -> string Js.null = "getAttribute" [@@mel.send]
external has_attribute : Host.node -> string -> bool = "hasAttribute" [@@mel.send]
external attribute_text : Host.node -> string -> string = "getAttribute" [@@mel.send]

let update island text =
  match ((Host.get_prop island Client.props_key : (string * (Json.t -> unit)) list option), Json.of_string text) with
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
         Option.is_some (Host.get_prop island Client.props_key : (string * (Json.t -> unit)) list option)))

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
          if not (Client.in_kept moved s) then
            Web.DOM.Element.setAttribute ~name:"data-yuka-context"
              ~value:(rename (attribute_text s "data-yuka-context"))
              s)
        (query_all fresh "script[data-yuka-context]");
      Array.iter
        (fun i ->
          if not (Client.in_kept moved i) then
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
  List.iter (Client.stop_within ~keep:here) gone;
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
