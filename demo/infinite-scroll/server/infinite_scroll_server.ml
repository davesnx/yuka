let stop message =
  prerr_endline ("infinite_scroll_server: " ^ message);
  exit 1

let () =
  let port =
    ref
      (match Sys.getenv_opt "PORT" with
      | None -> 8080
      | Some value -> ( match int_of_string_opt value with Some port -> port | None -> stop ("PORT is not a number: " ^ value)))
  in
  let interface = ref "127.0.0.1" in
  let dir = ref (Filename.concat (Filename.dirname Sys.executable_name) "..") in
  let bundle = ref false in
  let base = ref "" in
  let secret = ref (Option.value (Sys.getenv_opt "YUKA_DEMO_SECRET") ~default:"yuka-demo-secret-for-development-only") in
  Arg.parse
    [
      ("--port", Arg.Set_int port, "Port to listen on (default: $PORT, or 8080)");
      ("--interface", Arg.Set_string interface, "IP address to listen on (default 127.0.0.1)");
      ("--dir", Arg.Set_string dir, "Directory of client/ and static/ (default: the parent of the executable directory)");
      ("--bundle", Arg.Set bundle, "Serve the esbuild bundle instead of the module tree");
      ("--base", Arg.Set_string base, "Serve the app under this path prefix, as /infinite-scroll (default: none)");
      ("--secret", Arg.Set_string secret, "Secret of the session cookies (default: $YUKA_DEMO_SECRET)");
    ]
    (fun _ -> ())
    "infinite_scroll_server [--port N] [--interface ADDRESS] [--dir DIR] [--bundle] [--base PREFIX]";
  match
    Infinite_scroll_app.Serve.make ~base:!base ~bundle:!bundle ~dev:(Sys.getenv_opt "YUKA_DEV" = Some "1") ~dir:!dir
      ~secret:!secret ()
  with
  | Error message -> stop message
  | Ok app -> (
      match Lwt_main.run (Yuka_server.serve ~interface:!interface ~port:!port app.handler) with
      | () -> ()
      | exception Invalid_argument message -> stop message)
