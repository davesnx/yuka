open Ssr_data.Data

let floor_escape b s =
  String.iter
    (function
      | '&' -> Buffer.add_string b "&amp;"
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '"' -> Buffer.add_string b "&quot;"
      | '\'' -> Buffer.add_string b "&#x27;"
      | c -> Buffer.add_char b c)
    s

let floor entries =
  let b = Buffer.create 196608 in
  let add = Buffer.add_string b in
  add "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>Dream</title></head><body><table><tbody>";
  List.iter
    (fun e ->
      add "<tr><td>";
      floor_escape b e.uuid;
      add "</td><td>";
      floor_escape b e.name;
      add "</td><td><a href=\"/server-side-rendered/";
      floor_escape b e.uuid;
      add "\">View \u{2192}</a></td></tr>")
    entries;
  add "</tbody></table></body></html>";
  Buffer.contents b

let add_escaped b ~quote s =
  let n = String.length s in
  let start = ref 0 in
  let put i entity =
    Buffer.add_substring b s !start (i - !start);
    Buffer.add_string b entity;
    start := i + 1
  in
  for i = 0 to n - 1 do
    match String.unsafe_get s i with
    | '&' -> put i "&amp;"
    | '<' -> put i "&lt;"
    | '>' when not quote -> put i "&gt;"
    | '"' when quote -> put i "&quot;"
    | _ -> ()
  done;
  Buffer.add_substring b s !start (n - !start)

external get64 : string -> int -> int64 = "%caml_string_get64u"

let add_escaped_swar b ~quote s =
  let n = String.length s in
  let start = ref 0 and i = ref 0 in
  let put i entity =
    Buffer.add_substring b s !start (i - !start);
    Buffer.add_string b entity;
    start := i + 1
  in
  while !i < n do
    if
      !i + 8 <= n
      &&
      let w = get64 s !i in
      let a = Int64.logxor (Int64.logor w 0x0404040404040404L) 0x2626262626262626L in
      let l = Int64.logxor (Int64.logor w 0x0202020202020202L) 0x3e3e3e3e3e3e3e3eL in
      let zero x = Int64.logand (Int64.logand (Int64.sub x 0x0101010101010101L) (Int64.lognot x)) 0x8080808080808080L in
      Int64.logor (zero a) (zero l) = 0L
    then i := !i + 8
    else begin
      (match String.unsafe_get s !i with
      | '&' -> put !i "&amp;"
      | '<' -> put !i "&lt;"
      | '>' when not quote -> put !i "&gt;"
      | '"' when quote -> put !i "&quot;"
      | _ -> ());
      incr i
    end
  done;
  Buffer.add_substring b s !start (n - !start)

let special = String.init 256 (fun c -> match Char.chr c with '&' | '<' | '>' | '"' -> '\001' | _ -> '\000')

let add_escaped_table b ~quote s =
  let n = String.length s in
  let start = ref 0 in
  let put i entity =
    Buffer.add_substring b s !start (i - !start);
    Buffer.add_string b entity;
    start := i + 1
  in
  for i = 0 to n - 1 do
    let c = String.unsafe_get s i in
    if String.unsafe_get special (Char.code c) <> '\000' then
      match c with
      | '&' -> put i "&amp;"
      | '<' -> put i "&lt;"
      | '>' when not quote -> put i "&gt;"
      | '"' when quote -> put i "&quot;"
      | _ -> ()
  done;
  Buffer.add_substring b s !start (n - !start)

let has_scheme value ~from ~until scheme =
  let n = String.length scheme in
  let rec go i k =
    if k = n then true
    else if i >= until then false
    else
      match String.unsafe_get value i with
      | '\t' | '\n' | '\r' -> go (i + 1) k
      | c ->
          (if c >= 'A' && c <= 'Z' then Char.unsafe_chr (Char.code c + 32) else c) = String.unsafe_get scheme k
          && go (i + 1) (k + 1)
  in
  let rec start i = if i < until && String.unsafe_get value i <= ' ' then start (i + 1) else i in
  go (start from) 0

let check_href value =
  let until = String.length value in
  if
    has_scheme value ~from:0 ~until "javascript:"
    || has_scheme value ~from:0 ~until "vbscript:"
    || has_scheme value ~from:0 ~until "data:"
  then "about:blank#blocked"
  else value

let pool : Buffer.t option ref = ref None

let direct ?(esc = add_escaped) ~concat_href entries =
  let add_escaped = esc in
  let b = match !pool with Some b -> b | None -> Buffer.create 4096 in
  let add = Buffer.add_string b in
  add "<table><tbody>";
  List.iter
    (fun e ->
      add "<tr><td>";
      add_escaped b ~quote:false e.uuid;
      add "</td><td>";
      add_escaped b ~quote:false e.name;
      if concat_href then begin
        add "</td><td><a href=\"";
        add_escaped b ~quote:true (check_href ("/server-side-rendered/" ^ e.uuid))
      end
      else begin
        add "</td><td><a href=\"/server-side-rendered/";
        add_escaped b ~quote:true e.uuid
      end;
      add "\">View \u{2192}</a></td></tr>")
    entries;
  add "</tbody></table>";
  let html = Buffer.contents b in
  Buffer.clear b;
  pool := Some b;
  html

type stat = { us : float; minor : float; promoted : float; major : float; minor_gcs : float; major_gcs : float }

let measure n f =
  let s0 = Gc.quick_stat () in
  let t = Unix.gettimeofday () in
  for _ = 1 to n do
    ignore (Sys.opaque_identity (f ()))
  done;
  let dt = Unix.gettimeofday () -. t in
  let s1 = Gc.quick_stat () in
  let per x = x /. float_of_int n in
  {
    us = per (dt *. 1e6);
    minor = per (s1.minor_words -. s0.minor_words);
    promoted = per (s1.promoted_words -. s0.promoted_words);
    major = per (s1.major_words -. s0.major_words);
    minor_gcs = per (float_of_int (s1.minor_collections - s0.minor_collections));
    major_gcs = per (float_of_int (s1.major_collections - s0.major_collections));
  }

let () =
  let page = try Sys.argv.(1) with _ -> "e18e" in
  let rows = try int_of_string Sys.argv.(2) with _ -> 1000 in
  let n = try int_of_string Sys.argv.(3) with _ -> 200 in
  let rounds = try int_of_string Sys.argv.(4) with _ -> 7 in
  let only = try String.split_on_char ',' Sys.argv.(5) with _ -> [] in
  let candidates : (string * (unit -> string)) list =
    if page = "e18e" then begin
      let entries = entries rows in
      let view = Ssr_view.table entries in
      let tree = view () in
      let handler =
        Yuka_dream.handler (Yuka.Server.config ()) (Ssr_view.app ~path:"e18e-stream" ~title:"Yuka" view)
      in
      [
        ("floor", fun () -> floor entries);
        ("direct", fun () -> direct ~concat_href:false entries);
        ("direct-url-check", fun () -> direct ~concat_href:true entries);
        ("direct-swar", fun () -> direct ~esc:add_escaped_swar ~concat_href:false entries);
        ("direct-table", fun () -> direct ~esc:add_escaped_table ~concat_href:false entries);
        ("direct-swar-url", fun () -> direct ~esc:add_escaped_swar ~concat_href:true entries);
        ("build", fun () -> ignore (Sys.opaque_identity (view ())); "");
        ("print", fun () -> Yuka.Server.to_string (fun () -> tree));
        ("to_string", fun () -> Yuka.Server.to_string view);
        ("document", fun () -> Ssr_view.document ~title:"Yuka" ~styles:[] view);
        ( "stream",
          fun () -> Lwt_main.run (Dream.body (Dream.test handler (Dream.request ~target:"/e18e-stream" ""))) );
      ]
    end
    else begin
      let issues = issues rows in
      let view = Ssr_view.view issues in
      let tree = view () in
      let styles = [ "/static/style.css" ] in
      let handler = Yuka_dream.handler (Yuka.Server.config ~styles ()) (Ssr_view.stream_app issues) in
      [
        ("build", fun () -> ignore (Sys.opaque_identity (view ())); "");
        ("print", fun () -> Yuka.Server.to_string (fun () -> tree));
        ("to_string", fun () -> Yuka.Server.to_string view);
        ("document", fun () -> Ssr_view.document ~title:"Issues" ~styles view);
        ("stream", fun () -> Lwt_main.run (Dream.body (Dream.test handler (Dream.request ~target:"/stream" ""))));
      ]
    end
  in
  let candidates = List.filter (fun (name, _) -> only = [] || List.mem name only) candidates in
  List.iter
    (fun t ->
      List.iter
        (fun quote ->
          let a = Buffer.create 64 and c = Buffer.create 64 in
          add_escaped a ~quote t;
          add_escaped_swar c ~quote t;
          assert (Buffer.contents a = Buffer.contents c);
          Buffer.clear c;
          add_escaped_table c ~quote t;
          assert (Buffer.contents a = Buffer.contents c))
        [ true; false ])
    [ ""; "a"; "<"; "abcdefg&"; "abcdefgh&"; "a<b>c\"d&e'f"; "0123456789abcdef<0123456789abcdef>\"&"; "View \u{2192} \"x\" > y & z < w 1234567" ];
  List.iter (fun (_, f) -> ignore (measure (max 1 (n / 5)) f)) candidates;
  let results = List.map (fun (name, f) -> (name, String.length (f ()), ref [])) candidates in
  for _ = 1 to rounds do
    List.iter2 (fun (_, f) (_, _, acc) -> acc := measure n f :: !acc) candidates results
  done;
  Printf.printf "%s, %d rows, %d renders per round, %d interleaved rounds\n" page rows n rounds;
  Printf.printf "%-17s %8s %8s %8s %8s %10s %9s %9s %7s %7s\n" "candidate" "bytes" "us min" "us med" "us max"
    "minor w" "promoted" "major w" "minorGC" "majorGC";
  List.iter
    (fun (name, bytes, acc) ->
      let us = List.sort compare (List.map (fun s -> s.us) !acc) in
      let s = List.hd !acc in
      Printf.printf "%-17s %8d %8.1f %8.1f %8.1f %10.0f %9.0f %9.0f %7.2f %7.3f\n" name bytes (List.hd us)
        (List.nth us (List.length us / 2))
        (List.nth us (List.length us - 1))
        s.minor s.promoted s.major s.minor_gcs s.major_gcs)
    results
