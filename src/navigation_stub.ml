open Types

let current_key = ref ""
let shown_key = ref ""

let table r =
  match !r with
  | Some t -> t
  | None ->
      let t = Web.table () in
      r := Some t;
      t

let scroll_table : float Web.table option ref = ref None
let save_scroll () =
  Web.scroll_restoration "manual";
  Web.table_set (table scroll_table) !shown_key (Web.scroll_y ())

let loaded = Platform.loaded
let on = ref false
let router : router option ref = ref None
let loader : (unit -> router Web.promise) ref = ref (fun () -> failwith "Yuka: navigation is off")
let loading = ref false
let attempt = ref 0
let failed = ref false
let timer : (unit -> unit) option ref = ref None
let waiting : ((router -> unit) * (unit -> unit)) list ref = ref []
let settings = ref (false, ignore)
let listening : Web.node option ref = ref None
let link_events = [ "pointerover"; "focusin"; "pointerdown"; "touchstart" ]
let leave_events = [ "pointerout"; "focusout" ]

let take () =
  let w = List.rev !waiting in
  waiting := [];
  w

let rec cancel () =
  match !timer with
  | Some c ->
      timer := None;
      c ();
      Web.remove_listener (Web.window ()) "beforeunload" on_unload
  | None -> ()

and on_unload _ =
  waiting := [];
  Navigation_state.set None;
  cancel ()

let give_up message =
  cancel ();
  incr attempt;
  loading := false;
  if not !failed then begin
    failed := true;
    Web.console_error ("yuka: cannot load navigation: " ^ message)
  end;
  List.iter (fun (_, fail) -> fail ()) (take ())

let load () =
  if not !loading then begin
    loading := true;
    let a = !attempt in
    Web.promise_then
      (fun r ->
        if !attempt = a then begin
          cancel ();
          loading := false;
          let w = take () in
          match r.boot !settings with
          | () ->
              router := Some r;
              List.iter
                (fun (f, fail) ->
                  try f r
                  with e ->
                    Web.console_error ("yuka: navigation: " ^ Web.exn_to_string e);
                    fail ())
                w
          | exception e ->
              (try r.stop () with _ -> ());
              give_up (Web.exn_to_string e);
              List.iter (fun (_, fail) -> fail ()) w
        end)
      (fun message -> if !attempt = a then give_up message)
      (!loader ())
  end

let use f =
  match !router with
  | Some r -> f r
  | None ->
      if not !failed then begin
        waiting := (f, ignore) :: !waiting;
        load ()
      end

let go ?link kind url f fail =
  Navigation_state.set ?link (Some { Navigation_state.url; from = !loaded; kind });
  let fail () =
    Navigation_state.set None;
    fail ()
  in
  match !router with
  | Some r -> f r
  | None when !failed -> fail ()
  | None ->
      waiting := (f, fail) :: !waiting;
      if Option.is_none !timer then begin
        timer := Some (Web.set_timeout 3000 (fun () -> give_up "no answer in 3 s"));
        Web.add_listener (Web.window ()) "beforeunload" on_unload
      end;
      load ()

let blocks : (string -> bool) list ref = ref []
let hold = Web.prevent_default

let inside url = Option.is_some (Site.strip (Web.base ()) url)

let navigate ?link ~replace ~keep_scroll href =
  let url = Web.local_url href in
  if List.exists (fun check -> check url) !blocks then ()
  else if not (inside url) then Web.navigate replace href
  else
    go ?link
      (if replace || String.equal url (Web.current_url ()) then `Replace else `Push)
      url
      (fun r -> r.navigate ~replace ~keep_scroll href)
      (fun () -> Web.navigate replace href)

let refresh () = go `Reload (Web.current_url ()) (fun r -> r.refresh ()) Platform.reload

let prefetch url =
  if !on && Web.same_origin url && inside (Web.local_url url)
     && Array.length (Web.query_all (Web.document ()) "meta[name=yuka-prefetch][content=off]") = 0
  then use (fun r -> r.prefetch url)

let on_click e =
  if (not !failed) && Web.plain_click e then
    match Web.link_href false (Web.target e) with
    | "" -> ()
    | href ->
        let link = Web.link (Web.target e) in
        let flag name = Option.is_some (Web.get_attribute link name) in
        Web.prevent_default e;
        navigate ~link ~replace:(flag "data-yuka-replace") ~keep_scroll:(flag "data-yuka-keep-scroll") href

let on_submit e =
  if not !failed then
    match Web.form_url e with
    | "" -> ()
    | href ->
        Web.prevent_default e;
        navigate ~link:(Web.target e) ~replace:false ~keep_scroll:false href

let on_link e =
  if Option.is_some !router || Web.link_href true (Web.target e) <> "" then
    use (fun r -> r.handle e)

let rec on_move e =
  if Web.pointer_type e = "mouse" then begin
    Web.remove_listener (Web.document ()) "pointermove" on_move;
    use ignore
  end

let on_leave e = if !loading || Option.is_some !router then use (fun r -> r.handle e)

let at = ref 0
let undo = ref None

let on_popstate e =
  let next = Web.history_at () and url = Web.current_url () in
  match !undo with
  | Some n when n = next -> undo := None
  | _ ->
      undo := None;
      if
        next <> !at && url <> !loaded
        && (not (List.exists (String.equal (Web.history_key ())) !Platform.kept))
        && List.exists (fun check -> check url) !blocks
      then begin
        undo := Some !at;
        Web.history_go (!at - next)
      end
      else begin
        at := next;
        go `Traverse url
          (fun r -> r.handle e)
          (fun () -> if Web.current_url () <> !loaded then Web.navigate false (Web.current_url ()))
      end

(* The browser restores the window scroll of a reload, or of a return from another document,
   before any script runs, also while a streamed page grows, but not the scroll of an element:
   [start] sets the element that scrolls the outlet. Client navigation sets [manual] again in
   [save_scroll], before each history change it makes. The router keeps [manual] while an
   overlay is shown, since the window then has the scroll of the page under it, and it stores
   the positions itself. *)
let on_pagehide e =
  Web.table_delete (table scroll_table) !shown_key;
  save_scroll ();
  match !router with
  | Some r -> r.handle e
  | None ->
      Web.store_scrolls (table scroll_table);
      Web.scroll_restoration "auto"

let on_pageshow e = if Web.persisted e then Web.scroll_restoration "manual"

let start ~load ?lazy_entries ?(transitions = false) entries =
  on := true;
  failed := false;
  loader := load;
  let islands () = Client.start ?lazy_entries entries in
  settings := (transitions, islands);
  current_key := Web.history_key ();
  if !current_key = "" then begin
    current_key := Web.fresh_key ();
    Web.history_replace_key !current_key
  end;
  shown_key := !current_key;
  at := Web.history_at ();
  loaded := Web.current_url ();
  let doc = Web.document () in
  (match !listening with
  | Some d when d == doc -> ()
  | _ ->
      listening := Some doc;
      Web.add_listener (Web.window ()) "click" on_click;
      List.iter (fun n -> Web.add_listener doc n on_link) link_events;
      List.iter (fun n -> Web.add_listener doc n on_leave) leave_events;
      Web.add_listener (Web.window ()) "submit" on_submit;
      Web.add_listener (Web.window ()) "popstate" on_popstate;
      Web.add_listener (Web.window ()) "pagehide" on_pagehide;
      Web.add_listener (Web.window ()) "pageshow" on_pageshow);
  islands ();
  (match !scroll_table with
  | None ->
      let t = Web.stored_scrolls () in
      scroll_table := Some t;
      Option.iter Web.scroll_box_to (Web.table_get t !shown_key)
  | Some _ -> ());
  Platform.client_navigate := Some (navigate ?link:None);
  Platform.client_refresh := refresh;
  match !router with
  | Some r -> r.boot !settings
  | None when Array.length (Web.query_all doc "meta[name=yuka-prefetch][content=visible],meta[name=yuka-prefetch][content=idle]") > 0 ->
      use ignore
  | None when Array.length (Web.query_all doc "meta[name=yuka-prefetch]") = 0 ->
      Web.add_listener doc "pointermove" on_move
  | None -> ()

let stop () =
  Platform.client_navigate := None;
  Platform.client_refresh := Platform.reload;
  Navigation_state.set None;
  on := false;
  cancel ();
  incr attempt;
  loading := false;
  waiting := [];
  (match !listening with
  | Some doc ->
      listening := None;
      Web.remove_listener (Web.window ()) "click" on_click;
      List.iter (fun n -> Web.remove_listener doc n on_link) link_events;
      List.iter (fun n -> Web.remove_listener doc n on_leave) leave_events;
      Web.remove_listener doc "pointermove" on_move;
      Web.remove_listener (Web.window ()) "submit" on_submit;
      Web.remove_listener (Web.window ()) "popstate" on_popstate;
      Web.remove_listener (Web.window ()) "pagehide" on_pagehide;
      Web.remove_listener (Web.window ()) "pageshow" on_pageshow
  | None -> ());
  Option.iter (fun r -> r.stop ()) !router;
  Client.stop ()
