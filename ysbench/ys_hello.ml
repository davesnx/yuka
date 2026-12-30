(* Ceiling: ache through Yuka_server.serve, no Yuka cycle. *)
let () =
  let port, _ = Ssr_data.Data.args () in
  let body = "hello" in
  Lwt_main.run
    (Yuka_server.serve ~port (fun _ reqd ->
         Ache.Request_descriptor.respond_with_string reqd
           (Ache.Response.create ~headers:(Ache.Headers.of_list [ ("content-type", "text/plain"); ("content-length", "5") ]) `OK)
           body))
