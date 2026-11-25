(* Ceiling: the 36 KB page, rendered once at start, served by ache through Yuka_server.serve. *)
let () =
  let port, issues = Ssr_data.Data.args () in
  let body =
    Ssr_view.document ~title:"Issues" ~styles:[ "/static/style.css" ] (Ssr_view.view issues)
  in
  let headers = Ache.Headers.of_list [ ("content-type", "text/html"); ("content-length", string_of_int (String.length body)) ] in
  Lwt_main.run
    (Yuka_server.serve ~port (fun _ reqd ->
         Ache.Request_descriptor.respond_with_string reqd (Ache.Response.create ~headers `OK) body))
