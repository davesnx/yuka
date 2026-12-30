(* Bench server: the /stream page of bench/ssr on yuka-server. Not committed. *)
let () =
  let port, issues = Ssr_data.Data.args () in
  let styles = [ "/static/style.css" ] in
  Yuka_server.run ~port ~log_requests:false (Yuka.Server.config ~styles ()) (Ssr_view.stream_app issues)
