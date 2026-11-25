let () =
  let port, _ = Ssr_data.Data.args () in
  Dream.run ~interface:"127.0.0.1" ~port (fun _ -> Dream.html "hello")
