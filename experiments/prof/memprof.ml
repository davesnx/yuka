let issues = Ssr_data.Data.issues (try int_of_string Sys.argv.(3) with _ -> 100)
let styles = [ "/static/style.css" ]

let () =
  let n = try int_of_string Sys.argv.(1) with _ -> 2000 in
  let depth = try int_of_string Sys.argv.(2) with _ -> 3 in
  let handler = Yuka_dream.handler (Yuka.Server.config ~styles ()) (Ssr_view.stream_app issues) in
  let f () = Lwt_main.run (Dream.body (Dream.test handler (Dream.request ~target:"/stream" ""))) in
  for _ = 1 to 50 do ignore (f ()) done;
  let tbl = Hashtbl.create 64 in
  let name slot =
    match Printexc.Slot.location slot with
    | Some l -> Printf.sprintf "%s:%d" l.filename l.line_number
    | None -> "?"
  in
  let record (info : Gc.Memprof.allocation) =
    let slots = match Printexc.backtrace_slots info.callstack with Some s -> s | None -> [||] in
    let key = String.concat " < " (List.init (min depth (Array.length slots)) (fun i -> name slots.(i))) in
    let w = float info.n_samples in
    Hashtbl.replace tbl key (w +. try Hashtbl.find tbl key with Not_found -> 0.);
    None
  in
  let rate = 0.01 in
  let _ = Gc.Memprof.start ~sampling_rate:rate ~callstack_size:16
      { Gc.Memprof.null_tracker with alloc_minor = record; alloc_major = record } in
  for _ = 1 to n do ignore (f ()) done;
  Gc.Memprof.stop ();
  let l = Hashtbl.fold (fun k v acc -> (k, v /. rate /. float n) :: acc) tbl [] in
  List.iteri (fun i (k, v) -> if i < 40 then Printf.printf "%8.0f  %s\n" v k)
    (List.sort (fun (_, a) (_, b) -> compare b a) l)
