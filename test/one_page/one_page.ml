open Yuka
open Server.Generated

type request = { meth : Router.meth; target : string; header : string -> string option; body : string }

let timer : (float -> unit Async.t) ref = ref (fun _ -> Async.return ())

module Cycle = Server.Adapter.Make (struct
  type nonrec request = request
  type reply = Server.response

  let meth r = r.meth
  let target r = r.target
  let header r = r.header
  let body r ~limit = Async.return (if String.length r.body > limit then None else Some r.body)
  let session _ = None
  let csrf_token _ = None
  let verify_csrf _ _ = Async.return false
  let respond r = Async.return r
  let file _ ~root:_ ~path:_ ~headers:_ = Async.failed "no files"
  let exists ~root:_ ~path:_ = false
  let upgrade _ _ = Async.failed "no upgrade"
  let sleep seconds = !timer seconds
end)

let app ?cache ?(layers = []) page =
  let rules = rules ~headers:[] ?cache ~prefetch:`Off ~prerender:false () in
  let fallback = { layers; not_found = default_not_found; error = default_error } in
  app ~build:"b" ~headers:[] ~prerender:[] ~pages:[ rules ]
    ~find:(fun _ _ _ -> Router.Found ())
    ~resolve:(fun _ () ->
      Page { rules; guards = []; fallback; load = (fun () -> Async.return (Ok { layers; page; overlay = None })) })
    ~missing:fallback

let find text part =
  let n = String.length part in
  let rec at i =
    if i + n > String.length text then None else if String.sub text i n = part then Some i else at (i + 1)
  in
  at 0

let drop n text = String.sub text n (String.length text - n)

let rec without part text =
  match find text part with
  | None -> text
  | Some i -> String.sub text 0 i ^ without part (drop (i + String.length part) text)

let route_script = {|<script type="application/json" data-yuka-context="route" data-name="yuka.route">"/"</script>|}
let without_route html = without {| data-ctx="yuka.route=route"|} (without route_script html)

let split_head html =
  match find html "<body>" with
  | Some i -> (String.sub html 0 (i + 6), drop (i + 6) html)
  | None -> invalid_arg ("One_page: no <body> in " ^ html)

let ending = "</body></html>"

let before_end html =
  let n = String.length html - String.length ending in
  if n >= 0 && drop n html = ending then String.sub html 0 n else invalid_arg ("One_page: no end in " ^ html)

let whole : Server.body -> string = function
  | String s -> s
  | Fixed { length; write } -> Server.fixed_to_string ~length write
  | Stream _ -> invalid_arg "One_page: a streamed answer"

let get ?(config = Server.config ()) ?(header = fun _ -> None) ~sleep app =
  timer := sleep;
  Cycle.handler config app { meth = `GET; target = "/"; header; body = "" }

let build_id config = Server.Adapter.build_id config (app (Server.page (fun () -> empty)))

(** Writes the document of a full load in parts: the head, the shell, each later part, the end. The route context that
    the cycle adds to islands is removed. The 0.1 s for which an [Await] holds the shell are over at once, without
    [sleep]. *)
let stream ?config ?title ~sleep ~write build =
  let ( >>= ) = Async.bind in
  let opening html =
    let head, shell = split_head html in
    write head >>= fun () -> write (without_route shell)
  in
  let sleep seconds = if seconds = 0.1 then Async.return () else sleep seconds in
  get ?config ~sleep (app (Server.page ?title build)) >>= fun r ->
  match r.body with
  | Stream run ->
      let first = ref true in
      run (fun chunk ->
          if !first then begin
            first := false;
            opening chunk
          end
          else write (without_route chunk))
  | (String _ | Fixed _) as body -> opening (before_end (whole body)) >>= fun () -> write ending

(** The body of a page with a shared cache rule, which the cycle does not stream. With [outlet], the answer of a client
    navigation below the layout with that key. *)
let settled ?config ?outlet ~sleep build =
  let layers = match outlet with Some key -> [ { key; wrap = Fun.id } ] | None -> [] in
  let header name = if name = "yuka-navigate" then outlet else None in
  let body html = match outlet with Some _ -> html | None -> before_end (snd (split_head html)) in
  Async.map
    (fun (r : Server.response) -> without_route (body (whole r.body)))
    (get ?config ~header ~sleep (app ~cache:(Server.public ~max_age:60 ()) ~layers (Server.page build)))

let action ~name ~header ~body =
  Async.map
    (fun (r : Server.response) -> (r.status, whole r.body))
    (Cycle.handler (Server.config ()) (app (Server.page (fun () -> empty)))
       { meth = `POST; target = "/_yuka/action/" ^ name; header; body })
