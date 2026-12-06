let issues = Ssr_data.Data.issues 100
let styles = [ "/static/style.css" ]

let () =
  print_string (Ssr_view.document ~title:"Issues" ~styles (Ssr_view.view issues));
  print_string "\n----\n";
  let handler = Yuka_server.handler ~log_requests:false (Yuka.Server.config ~styles ()) (Ssr_view.stream_app issues) in
  match Fetch.body handler "/stream" with
  | Ok body -> print_string body
  | Error e ->
      prerr_endline e;
      exit 1
