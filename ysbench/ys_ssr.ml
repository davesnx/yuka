(* Bench server: the /stream page of bench/ssr on yuka-server. Not committed. *)
let () =
  let port, issues = Ssr_data.Data.args () in
  let styles = [ "/static/style.css" ] in
  let workers = match Sys.getenv_opt "YS_WORKERS" with Some n -> int_of_string n | None -> 1 in
  Yuka_server.run ~port ~workers ~log_requests:false (Yuka.Server.config ~styles ()) (Ssr_view.stream_app issues)
