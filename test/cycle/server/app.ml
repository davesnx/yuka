module Async = Yuka.Async
module Server = Yuka.Server

type req = {
  meth : Yuka.Router.meth;
  target : string;
  headers : (string * string) list;
  body : string;
}

let header req name =
  List.find_map
    (fun (k, v) ->
      if String.lowercase_ascii k = String.lowercase_ascii name then Some v else None)
    req.headers

let events = ref []
let note e = events := e :: !events
let waiting = ref []

let later () =
  let a, resolve, _ = Async.make () in
  waiting := !waiting @ [ (fun () -> resolve (Ok "late")) ];
  a

let slow_state : (string Async.t * (string -> unit) * (string -> unit)) ref =
  ref (Async.make ())

let slow () =
  let a, _, _ = !slow_state in
  a

let finish_slow v =
  let _, resolve, _ = !slow_state in
  resolve v

let second_state : (string Async.t * (string -> unit) * (string -> unit)) ref =
  ref (Async.make ())

let finish_second v =
  let _, resolve, _ = !second_state in
  resolve v

let fast_state : (string Async.t * (string -> unit) * (string -> unit)) ref =
  ref (Async.make ())

let finish_fast v =
  let _, resolve, _ = !fast_state in
  resolve v

let fail_slow m =
  let _, _, fail = !slow_state in
  fail m

let fail_first = ref false
let in_home = ref ignore
let typed_links = ref false

let reset () =
  fail_first := false;
  in_home := ignore;
  typed_links := false;
  events := [];
  waiting := [];
  slow_state := Async.make ();
  second_state := Async.make ();
  fast_state := Async.make ()

let el tag ?(attrs = []) children =
  Yuka.element tag (List.map (fun (k, v) -> Yuka.attr k v) attrs) children

let text = Yuka.text

module Layouts = struct
  let root ~children () =
    el "div" ~attrs:[ ("class", "root") ]
      [
        el "nav"
          [
            el "a" ~attrs:[ ("href", "/plain") ] [ text "plain" ];
            el "a" ~attrs:[ ("href", "/plain?x=1") ] [ text "plain x" ];
            el "a" ~attrs:[ ("href", "/") ] [ text "home" ];
            el "a" ~attrs:[ ("href", "/islands") ] [ text "islands" ];
          ];
        children;
      ]

  let org ~org ~children () = el "section" ~attrs:[ ("class", "org"); ("data-org", org) ] [ children ]

  let team ~team:_ ~squad ~children () =
    el "section" ~attrs:[ ("class", "team") ] [ text ("squad " ^ squad); children ]

end

module Heads = struct
  let org ~org () =
    Server.Head.make ~title:("Org " ^ org) ~description:("Org <" ^ org ^ "> & co")
      ~og:[ ("title", "Org"); ("image", "/a.png"); ("image", "/b.png") ]
      ~twitter:[ ("card", "summary") ]
      ~json_ld:[ `Assoc [ ("@type", `String "Organization"); ("name", `String "</script><b>") ] ]
      ()

  let x ~org:_ () = Server.Head.make ~robots:"noindex" ~canonical:"https://example.com/x?a=1&b=\"2\"" ()
end

let jot_form key =
  let open Forms_shared.Entry in
  Yuka.Form.make ~action:jot ~key
    ~children:(fun form ->
      el "div"
        [
          el "input" ~attrs:[ ("name", "body"); ("value", Yuka.Form.value form `Body) ] [];
          Yuka.Form.field_error_view form `Body (fun ~id:_ m -> el "p" [ text ("jot " ^ key ^ " error: " ^ m) ]);
        ])
    ()

let mine = Yuka.Topic.declare ~name:"cycle-mine" ~key:Yuka.Codec.string ~state:Yuka.Codec.string
let mine_loads = ref 0
let boom_topic = Yuka.Topic.declare ~name:"cycle-boom" ~key:Yuka.Codec.string ~state:Yuka.Codec.string
let () = Server.Live.implement boom_topic (fun _ -> Async.failed "boom secret")

let () =
  Server.Live.implement
    ~allow:(fun request key -> Server.Request.header request "x-user" = Some key)
    mine
    (fun key ->
      incr mine_loads;
      Async.return ("secret of " ^ key))

let kept_loads = ref 0
let kept_padding = ref ""
let kept_header : (string * string) option ref = ref None
let stock_level : (int, string) result ref = ref (Ok 5)
let stock = Yuka.Action.query ~name:"stock" ~input:Yuka.Codec.int ~output:Yuka.Codec.int
let restock = Yuka.Action.mutation ~name:"restock" ~input:Yuka.Codec.int ~output:Yuka.Codec.unit

let () =
  Server.Action.implement stock (fun _ _ ->
      match !stock_level with Ok n -> Async.return n | Error m -> Async.failed m);
  Server.Action.implement restock (fun request n ->
      Server.Action.invalidate request ~input:n stock;
      Async.return ())

let label_input = ref ""
let label = Yuka.Action.query ~name:"label" ~input:Yuka.Codec.string ~output:Yuka.Codec.unit
let () = Server.Action.implement label (fun _ _ -> Async.return ())

module Pages = struct
  let kept ~n ~kept () =
    Server.page ~title:"Kept" (fun () ->
        if !label_input <> "" then ignore (Yuka.Remote.make label (fun () -> !label_input));
        let left = Yuka.Remote.make stock (fun () -> n) in
        el "p"
          [
            text kept;
            text (match Yuka.Status.data (Yuka.State.get (Yuka.Remote.state left)) with
                 | Some n -> " stock " ^ string_of_int n
                 | None -> " no stock");
          ])

  let kept_old ~n:_ ~kept_old () = Server.page ~title:"Old" (fun () -> el "p" [ text (kept_old ^ !kept_padding) ])
  let kept_private ~kept_private () = Server.page ~title:"Kept" (fun () -> el "p" [ text kept_private ])

  let team_form ~team:_ ~squad:_ () = Server.page ~title:"Team form" (fun () -> jot_form "team")

  let entry () =
    let open Forms_shared.Entry in
    Server.page ~title:"Entry" (fun () ->
        el "main"
          [
            Yuka.Form.make ~action:save
              ~children:(fun form ->
                el "div"
                  [
                    el "input" ~attrs:[ ("name", "title"); ("value", Yuka.Form.value form `Title) ] [];
                    el "input" ~attrs:[ ("name", "count"); ("value", Yuka.Form.value form `Count) ] [];
                    Yuka.Form.field_error_view form `Title (fun ~id:_ m -> el "p" [ text ("title error: " ^ m) ]);
                    Yuka.Form.field_error_view form `Count (fun ~id:_ m -> el "p" [ text ("count error: " ^ m) ]);
                    Yuka.Form.form_errors_view form (fun m -> el "p" [ text ("form error: " ^ m) ]);
                  ])
              ();
            Yuka.Form.make ~action:sign_up
              ~children:(fun form ->
                el "div"
                  [
                    el "input" ~attrs:[ ("name", "email"); ("value", Yuka.Form.value form `Email) ] [];
                    Yuka.Form.field_error_view form `Email (fun ~id:_ m -> el "p" [ text ("email error: " ^ m) ]);
                  ])
              ();
            Yuka.Form.make ~action:upload
              ~children:(fun form ->
                el "div"
                  [
                    el "input" ~attrs:[ ("name", "caption"); ("value", Yuka.Form.value form `Caption) ] [];
                    el "input" ~attrs:[ ("name", "photo"); ("type", "file") ] [];
                    Yuka.Form.field_error_view form `Photo (fun ~id:_ m -> el "p" [ text ("photo error: " ^ m) ]);
                  ])
              ();
            jot_form "one";
            jot_form "two";
          ])

  let home () =
    Server.page ~title:"Home" (fun () ->
        note "home body";
        !in_home ();
        if !typed_links then
          el "p"
            [
              el "a" ~attrs:[ ("href", Routes.home ()) ] [ text "typed home" ];
              el "a" ~attrs:[ ("href", Routes.member ~team:"a" ~user:1 ()) ] [ text "typed member" ];
              el "img" ~attrs:[ ("src", Yuka.Router.url "/static/s.png") ] [];
              Yuka.use_css (Yuka.runtime_stylesheet "/_yuka/css/a-1234.css") (text "styled");
            ]
        else text "home")

  let plain () = Server.page ~title:"Plain" (fun () -> el "p" [ text "plain" ])

  let find ~q ~tag () =
    Server.page ~title:"Caf\xc3\xa9 \xe2\x9c\x93" ~lang:"es" ~html_attributes:[ ("data-theme", "a\"b") ] (fun () ->
        text (Option.value q ~default:"-" ^ "|" ^ String.concat "," tag))

  let hello ~locale () =
    let open I18n_shared in
    Server.page ~lang:(Messages.tag locale) ~title:(Messages.title locale) (fun () ->
        el "main"
          [ el "h1" [ text (Messages.hello locale ~name:"Ada") ];
            Yuka.runtime_island ~name:"Greeting" ~props:(Yuka.Codec.encode Messages.locale_codec locale) (fun () ->
                el "div"
                  [ el "p" [ text (Messages.hello locale ~name:"island") ];
                    el "span" [ text (Format_samples.line locale) ] ]) ])

  let island name =
    Yuka.runtime_island ~name ~props:`Null (fun () ->
        el "button" [ el "a" ~attrs:[ ("href", "/islands") ] [ text name ] ])

  let islands () =
    Server.page ~title:"Islands" (fun () ->
        el "main"
          [ el "p" [ text "before" ];
            Yuka.Catch.make
              ~fallback:(fun ~error ~reset:_ -> text ("lost " ^ error))
              ~children:(fun () ->
                if !fail_first then
                  Yuka.fragment
                    [ island "Counter"; Yuka.Private.element (Yuka.Private.hole (fun () -> failwith "A")) ]
                else island "Counter")
              ();
            island "Related" ])

  let live_island () =
    Yuka.runtime_island ~name:"Live" ~props:`Null (fun () ->
        let t = Yuka.Live.make mine (fun () -> "ann") in
        let shown =
          match Yuka.State.get (Yuka.Live.state t) with
          | Yuka.Status.Ready { data; _ } -> "data " ^ data
          | Yuka.Status.Failed { error = Yuka.Status.Forbidden; _ } -> "forbidden"
          | _ -> "other"
        in
        el "p" [ text shown ])

  let slow () =
    Server.page ~title:"Slow" (fun () ->
        Yuka.Await.make ~async:(slow ()) ~loading:(text "wait")
          ~failed:(fun _ -> failwith "timeout secret")
          ~children:(fun v ->
            if v = "explode" then failwith "fill secret"
            else if v = "island" then island "Late"
            else if v = "live" then live_island ()
            else if v = "scripts" then
              Yuka.fragment
                [ el "script" [ text "window.a=1" ];
                  el "script" ~attrs:[ ("type", "application/json") ] [ text "{}" ] ]
            else text v)
          ())

  let twice () =
    let await async =
      Yuka.Await.make ~async ~loading:(text "wait")
        ~failed:(fun _ -> failwith "timeout secret")
        ~children:(fun v -> if v = "explode" then failwith "fill secret" else text v)
        ()
    in
    let first, _, _ = !slow_state and second, _, _ = !second_state in
    Server.page ~title:"Twice" (fun () -> el "main" [ await first; await second ])

  let blocking () =
    let await blocking async =
      Yuka.Await.make ~async ~loading:(text "wait") ~failed:(fun _ -> text "failed") ~blocking ~children:text ()
    in
    let first, _, _ = !slow_state and second, _, _ = !second_state and third, _, _ = !fast_state in
    Server.page ~title:"Blocking" (fun () ->
        el "main" [ await `Yes first; await `No second; await (`Timeout 0.5) third ])

  let broken () = Server.page ~title:"Broken" (fun () -> failwith "shell secret")
  let boom ~exploding () = Server.page (fun () -> text exploding)
  let greet ~greeting () = Server.page (fun () -> text greeting)

  let member ~team ~user ~squad ~profile () =
    Server.page ~title:"Member" (fun () ->
        text
          (String.concat " "
             [ team; string_of_int user; squad; profile ]))

  let org_item ~org ~n ~org_item () =
    Server.page
      ~head:
        (Server.Head.make ~description:"Item" ~og:[ ("title", "Item \"2\"") ]
           ~alternates:[ ("es", "/es/x") ]
           ~json_ld:[ `Assoc [ ("@type", `String "Article") ] ]
           ())
      (fun () ->
        let item = text (String.concat " " [ org; string_of_int n; org_item ]) in
        if !typed_links then el "p" [ item; el "a" ~attrs:[ ("href", Routes.org_item ~org ~n ()) ] [ text "self" ] ]
        else item)

  let org_dialog ~org ~n ~org_item () =
    Server.page ~title:"Dialog" (fun () ->
        el "dialog" [ text (String.concat " " [ "dialog"; org; string_of_int n; org_item ]); island "Counter" ])

  let org_missing ~org ~path () =
    Server.page ~title:"Org missing" (fun () -> el "p" [ text ("no org page " ^ path ^ " in " ^ org) ])

  let not_found ~path () =
    Server.page ~title:"Not found" (fun () -> el "p" [ text ("missing " ^ path) ])

  let error () = Server.page ~title:"Error" (fun () -> el "p" [ text "error page" ])

  let live () = Server.page ~title:"Live" live_island
end

let last_request : Server.request option ref = ref None

module Loaders = struct
  let kept req ~n =
    incr kept_loads;
    Option.iter (Server.Request.add_header req) !kept_header;
    if n = 0 then later () else Async.return (Ok ("product " ^ string_of_int n))

  let kept_old _req ~n:_ =
    incr kept_loads;
    let load = "load " ^ string_of_int !kept_loads in
    match !stock_level with Ok _ -> Async.return (Ok load) | Error m -> Async.return (Error (Server.Fail m))

  let kept_private req =
    incr kept_loads;
    Async.return (Ok (Option.value (Server.Request.session req) ~default:"-"))

  let squad_version = ref ""

  let squad _req ~team =
    note "squad start";
    match team with
    | "wait" -> later ()
    | t -> Async.return (Ok ("of " ^ t ^ !squad_version))

  let profile req ~team ~user =
    note "profile start";
    match (team, user) with
    | "wait", _ -> later ()
    | _, 404 -> Async.return (Error Server.Not_found)
    | _, 500 -> Async.failed "loader secret"
    | _ -> Async.return (Ok (Option.value (Server.Request.header req "x-user") ~default:"anonymous"))

  let org_item _req ~org:_ ~n =
    Async.return (if n = 404 then Error Server.Not_found else Ok "item")

  let exploding _req : (string, Server.stop) result Async.t = failwith "loader secret"

  let greeting req =
    Async.return
      (Ok
         (Printf.sprintf "hello %s from %s"
            (Option.value (Server.Request.query_param req "name") ~default:"-")
            (Option.value (Server.Request.header req "x-user") ~default:"-")))
end

module Guards = struct
  let outer _req ~team =
    note "outer";
    Async.return
      (match team with
      | "nobody" -> Error Server.Not_found
      | "away" -> Error (Server.Redirect { location = "/"; kind = `See_other })
      | "offsite" -> Error (Server.Redirect { location = "https://evil.example/"; kind = `See_other })
      | "crlf" -> Error (Server.Redirect { location = "/a\r\nset-cookie: x=1"; kind = `Temporary })
      | "elsewhere" -> Error (Server.Redirect_off_site { location = "https://login.example/"; kind = `Temporary })
      | "badelsewhere" ->
          Error (Server.Redirect_off_site { location = "https://login.example/\r\nx: 1"; kind = `Permanent })
      | "denied" -> Error Server.Forbidden
      | _ -> Ok ())

  let thing _req =
    note "thing guard";
    Async.return (Ok ())

  let inner _req ~team:_ ~user =
    note "inner";
    Async.return (if user = 0 then Error (Server.Fail "guard secret") else Ok ())

  let greet req =
    if Server.Request.header req "x-user" = None then Async.return (Error Server.Forbidden)
    else
      match Server.Request.meth req with
      | `POST ->
          Async.map
            (function Ok body when body <> "" -> Ok () | _ -> Error Server.Forbidden)
            (Server.Request.body req ~limit:1000)
      | _ -> Async.return (Ok ())

  let sum req =
    Async.map
      (function Ok (_ :: _) -> Ok () | _ -> Error Server.Forbidden)
      (Server.Request.json req Yuka.Codec.(list int))
end

module Api = struct
  let team req ~team =
    note "team json";
    if team = "gone" then Server.text ~status:404 "gone" else
    Server.json
      (Yuka.Codec.make ~encode:Fun.id ~decode:Result.ok)
      (`Assoc
        [
          ("team", `String (team));
          ("user", `String (Option.value (Server.Request.header req "x-user") ~default:"anonymous"));
        ])

  let rename _req ~team:_ =
    note "rename";
    Server.text "renamed"

  let feed _req =
    Server.text
      ~headers:[ ("Cache-Control", "no-cache"); ("X-Frame-Options", "SAMEORIGIN") ]
      "feed"

  let later _req =
    Async.bind (slow ()) (fun v ->
        if v = "explode" then Async.failed "handler secret" else Server.text v)

  let clear _req = Server.text "cleared"
  let asset _req = Server.text "asset"

  let echo _req ~lang ~q ~n ~tag =
    Server.text
      (String.concat " " [ lang; Option.value q ~default:"-"; string_of_int n; String.concat "," tag ])

  let echo_post _req ~lang = Server.text ("posted " ^ lang)

  let cookies _req =
    Server.text ~headers:[ ("set-cookie", "a=1"); ("Set-Cookie", "b=2"); ("x-a", "mine") ] "two cookies"

  let bad_header _req = Server.response ~headers:[ ("x-bad", "a\r\nset-cookie: x=1") ] (Server.String "bad")

  let thing _req =
    note "thing";
    Server.text "thing"

  let hook req =
    last_request := Some req;
    Server.text "hook"

  let sum req =
    Async.bind (Server.Request.json req Yuka.Codec.(list int)) (function
      | Error _ -> Server.text ~status:400 "bad body"
      | Ok numbers ->
          Server.json ~status:201
            Yuka.Codec.(list string)
            [
              string_of_int (List.fold_left ( + ) 0 numbers);
              Option.value (Server.Request.query_param req "tag") ~default:"-";
              Option.value (Server.Request.header req "x-user") ~default:"-";
            ])
end

let saved = ref []

let whoami = Yuka.Action.mutation ~name:"whoami" ~input:Yuka.Codec.unit ~output:Yuka.Codec.string

let () =
  Server.Action.implement whoami (fun request () ->
      Async.return
        (String.concat " "
           [
             Option.value (Server.Request.header request "x-user") ~default:"-";
             Option.value (Server.Request.session request) ~default:"-";
             (match Server.Request.meth request with `POST -> "POST" | _ -> "other");
             Server.Request.path request;
           ]))

let inspect = Yuka.Action.mutation ~name:"inspect" ~input:Yuka.Codec.int ~output:Yuka.Codec.string

let () =
  Server.Action.implement inspect (fun request n ->
      let module R = Server.Request in
      let shown = function
        | Ok s -> s
        | Error `Too_large -> "too large"
      in
      let json_shown = function
        | Ok n -> string_of_int n
        | Error `Too_large -> "too large"
        | Error (`Invalid_json _) -> "invalid json"
        | Error (`Invalid_value _) -> "invalid value"
      in
      Async.bind (R.body request ~limit:100) @@ fun first ->
      Async.bind (R.body request ~limit:100) @@ fun second ->
      Async.bind (R.body request ~limit:1) @@ fun small ->
      Async.bind (R.json request Yuka.Codec.int) @@ fun as_int ->
      Async.bind (R.json request Yuka.Codec.string) @@ fun as_string ->
      Async.return
        (String.concat " | "
           [
             string_of_int n;
             shown first;
             shown second;
             shown small;
             json_shown as_int;
             (match as_string with Error (`Invalid_value _) -> "invalid value" | _ -> "other");
             R.target request;
             String.concat "," (List.map (fun (k, v) -> k ^ "=" ^ v) (R.query request));
             Option.value (R.cookie request "sid") ~default:"-";
           ]))

let () =
  let open Forms_shared.Entry in
  Server.Form.implement save
    ~redirect:(fun o ->
      if String.exists (fun c -> c = ':' || c < ' ' || c = '\127') o || String.starts_with ~prefix:"/" o then o
      else "/entry?saved=" ^ o)
    (fun request e ->
      saved := e.title :: !saved;
      match e.title with
      | "who" -> Async.return (Ok (Option.value (Server.Request.header request "x-user") ~default:"none"))
      | "taken" -> Async.return (Error [ (Some `Title, "Taken") ])
      | "nope" -> Server.Action.reject "Refused"
      | "boom" -> failwith "secret boom"
      | t -> Async.return (Ok t));
  Server.Form.implement upload (fun _ u ->
      saved := String.concat "|" [ u.caption; u.photo.filename; u.photo.content_type; u.photo.content ] :: !saved;
      Async.return (Ok u.photo.filename));
  Server.Form.implement sign_up (fun _ s ->
      saved := ("sign up " ^ s.email) :: !saved;
      Async.return (Ok s.email));
  Server.Form.implement jot (fun _ n ->
      saved := ("jot " ^ n.body) :: !saved;
      if n.body = "x" then Async.return (Error [ (Some `Body, "Too short") ])
      else Async.return (Ok (String.length n.body)))
