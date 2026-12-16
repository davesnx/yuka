type Scheduler.binding += Url of string

let provide url children = Element.provide_bindings [ Url url ] children
let request_url () = Element.find_binding (function Url u -> Some u | _ -> None) true (Element.context_env ())
let page : string State.t option ref = ref None

let page_url () =
  match !page with
  | Some s -> s
  | None ->
      if String.equal !Platform.shown "" then Platform.shown := Host.current_url ();
      let s = State.make !Platform.shown in
      page := Some s;
      Platform.on_moved := (fun () -> State.set s !Platform.shown);
      s

let typed find url =
  match Site.strip (Site.base ()) url with
  | None -> None
  | Some url -> (
      let path, _ = Router.split_target url in
      find (List.map (Router.decode ~plus:false) (Router.split_path path)) (Router.query url))

let current find =
  match request_url () with
  | Some url -> State.read_only (State.make (typed find url))
  | None -> (
      match Element.root (Element.context_env ()) with
      | Some _ ->
          let url = page_url () in
          State.memo (fun () -> typed find (State.get url))
      | None -> State.read_only (State.make None))

let pending find =
  State.memo (fun () ->
      match State.get Browser.navigation with Some n -> typed find n.Browser.url | None -> None)

let same_page url = String.equal (fst (Router.split_target url)) (fst (Router.split_target (Host.current_url ())))

let replace url =
  if same_page url then begin
    Host.history_replace_url url;
    Platform.loaded := Host.current_url ();
    Platform.moved ()
  end
  else Browser.navigate ~replace:true url

let push url =
  if same_page url then begin
    Navigation_stub.save_scroll ();
    let before = Host.history_key () and key = Host.fresh_key () in
    Host.history_push_key key url;
    Navigation_stub.current_key := key;
    Navigation_stub.at := Host.history_at ();
    Navigation_stub.shown_key := key;
    Platform.kept := key :: before :: !Platform.kept;
    Platform.loaded := Host.current_url ();
    Platform.moved ()
  end
  else Browser.navigate url
