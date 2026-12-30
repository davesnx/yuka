let issues = Ssr_data.Data.issues (try int_of_string Sys.argv.(2) with _ -> 100)
let styles = [ "/static/style.css" ]

let () =
  let n = try int_of_string Sys.argv.(1) with _ -> 3000 in
  let handler = Yuka_dream.handler (Yuka.Server.config ~styles ()) (Ssr_view.stream_app issues) in
  let f () = Lwt_main.run (Dream.body (Dream.test handler (Dream.request ~target:"/stream" ""))) in
  for _ = 1 to n / 10 do ignore (f ()) done;
  Gc.full_major ();
  let s0 = Gc.quick_stat () in
  let t = Unix.gettimeofday () in
  for _ = 1 to n do ignore (f ()) done;
  let dt = Unix.gettimeofday () -. t in
  let s1 = Gc.quick_stat () in
  let per x = x /. float n in
  Printf.printf "stream %.1f us minor %.0f promoted %.0f major %.0f words/render, minor gcs %.3f major gcs %.3f /render heap %d\n"
    (dt *. 1e6 /. float n) (per (s1.minor_words -. s0.minor_words)) (per (s1.promoted_words -. s0.promoted_words))
    (per (s1.major_words -. s0.major_words)) (per (float (s1.minor_collections - s0.minor_collections)))
    (per (float (s1.major_collections - s0.major_collections))) s1.heap_words
