module Buffer = Stdlib.Buffer

type node = Web.DOM.element
type event = Web.DOM.event

external as_element : 'a Web.DOM.node_like -> node = "%identity"
external as_elements : Web.DOM.node option -> node option = "%identity"
external as_data : 'a Web.DOM.node_like -> Web.DOM.characterData = "%identity"
external target_element : Web.DOM.eventTarget -> node = "%identity"
external as_window : node -> Web.DOM.window = "%identity"
type 'a promise = unit

let in_browser = false

let browser_only () = invalid_arg "Yuka: browser only"

let walk : node -> int array -> node array = fun _ _ -> browser_only ()
let delete_between : node -> node -> unit = fun _ _ -> browser_only ()
let set_string : node -> string -> string -> unit = fun _ _ _ -> browser_only ()
let set_bool : node -> string -> bool -> unit = fun _ _ _ -> browser_only ()
let set_prop : 'o -> string -> 'a -> unit = fun _ _ _ -> browser_only ()
let get_prop : 'o -> string -> 'a option = fun _ _ -> browser_only ()
let related_target : event -> node option = fun _ -> browser_only ()
let set_flag : event -> string -> bool -> unit = fun _ _ _ -> browser_only ()
let get_flag : event -> string -> bool option = fun _ _ -> browser_only ()
let detail_json : event -> string option = fun _ -> browser_only ()
let console_error : string -> unit = fun _ -> browser_only ()
let console_warn : string -> unit = fun _ -> browser_only ()
let console_info : string -> unit = fun _ -> browser_only ()
let console_log : string -> unit = fun _ -> browser_only ()
let console_debug : string -> unit = fun _ -> browser_only ()
let exn_to_string = Printexc.to_string
let encode_uri : string -> string = fun _ -> browser_only ()
let percent_encode keep s =
  if not (String.is_valid_utf_8 s) then None
  else
    let b = Buffer.create (String.length s) in
    String.iter
      (fun c ->
        if keep c then Buffer.add_char b c
        else
          let n = Char.code c in
          Buffer.add_char b '%';
          Buffer.add_char b "0123456789ABCDEF".[n lsr 4];
          Buffer.add_char b "0123456789ABCDEF".[n land 15])
      s;
    Some (Buffer.contents b)
let unreserved = function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.' | '~' -> true | _ -> false
let encode_cookie_value = percent_encode unreserved
let encode_uri_component = percent_encode (function '!' | '*' | '\'' | '(' | ')' -> true | c -> unreserved c)
let decode_uri_component s =
  let n = String.length s and out = Buffer.create (String.length s) and run = Buffer.create 4 in
  let hex i =
    if i >= n then -1
    else match s.[i] with '0' .. '9' as c -> Char.code c - 48 | 'a' .. 'f' as c -> Char.code c - 87 | 'A' .. 'F' as c -> Char.code c - 55 | _ -> -1
  in
  let rec go i =
    if i < n && s.[i] = '%' then
      let h = hex (i + 1) and l = hex (i + 2) in
      h >= 0 && l >= 0
      && begin
           Buffer.add_char run (Char.chr ((h * 16) + l));
           go (i + 3)
         end
    else
      String.is_valid_utf_8 (Buffer.contents run)
      && begin
           Buffer.add_buffer out run;
           Buffer.clear run;
           i = n || (Buffer.add_char out s.[i]; go (i + 1))
         end
  in
  if go 0 then Some (Buffer.contents out) else None
let fetch_post : string -> string -> (int -> string -> unit) -> (bool -> string -> unit) -> unit -> unit = fun _ _ _ _ _ -> browser_only ()
let watch_added : (node array -> bool) -> unit -> unit = fun _ _ -> browser_only ()
let navigate : bool -> string -> unit = fun _ _ -> browser_only ()
let confirm : string -> bool = fun _ -> browser_only ()
let focus : string -> unit = fun _ -> browser_only ()
let focus_node : node -> unit = fun _ -> browser_only ()
let scroll_into_view : string -> unit = fun _ -> browser_only ()
let has_intersection_observer : node -> bool = fun _ -> browser_only ()
let on_idle : (unit -> unit) -> unit -> unit = fun _ _ -> browser_only ()
let on_frame : (float -> unit) -> unit -> unit = fun _ _ -> browser_only ()
let now : unit -> float = fun () -> browser_only ()
let title : unit -> string = fun _ -> browser_only ()
let set_title : string -> unit = fun _ -> browser_only ()
let clock = Unix.gettimeofday
let view_transition : (unit -> unit) -> unit = fun f -> f ()
let set_timeout : int -> (unit -> unit) -> unit -> unit = fun _ _ () -> ()
let microtask f = f ()
let form_values : event -> (string * string) array = fun _ -> browser_only ()
let on_visible : node -> (unit -> unit) -> unit -> unit = fun _ _ _ -> browser_only ()
let ready_state : unit -> string = fun _ -> browser_only ()
let on_dom_ready : (unit -> unit) -> unit -> unit = fun _ _ -> browser_only ()
let record_events : node -> (unit -> unit) * (unit -> unit) = fun _ -> browser_only ()
let touched : node -> string -> int = fun _ _ -> browser_only ()
let fire : node -> unit = fun _ -> browser_only ()
let promise_map : ('a -> 'b) -> 'a promise -> 'b promise = fun _ _ -> browser_only ()
let promise_then : ('a -> unit) -> (string -> unit) -> 'a promise -> unit = fun _ _ _ -> browser_only ()

let current_url : unit -> string = fun _ -> browser_only ()
let local_url : string -> string = fun _ -> browser_only ()
let same_origin : string -> bool = fun _ -> browser_only ()
let fresh_key : unit -> string = fun _ -> browser_only ()
let history_key : unit -> string = fun _ -> browser_only ()
let history_replace_key : string -> unit = fun _ -> browser_only ()
let history_push_key : string -> string -> unit = fun _ _ -> browser_only ()
let scroll_y : unit -> float = fun _ -> browser_only ()
let scroll_to : float -> unit = fun _ -> browser_only ()
let scroll_box_to : float -> unit = fun _ -> browser_only ()
let set_cookie : string -> unit = fun _ -> browser_only ()
let document_cookie : unit -> string = fun _ -> browser_only ()
let history_at : unit -> int = fun _ -> browser_only ()
let history_go : int -> unit = fun _ -> browser_only ()
let history_back : unit -> unit = fun _ -> browser_only ()
let history_replace_url : string -> unit = fun _ -> browser_only ()
let scroll_restoration : string -> unit = fun _ -> browser_only ()
let plain_click : event -> bool = fun _ -> browser_only ()
let link_href : bool -> node -> string = fun _ _ -> browser_only ()
let base : unit -> string = fun _ -> browser_only ()
let link : node -> node = fun _ -> browser_only ()
let form_url : event -> string = fun _ -> browser_only ()
type 'a table = (string, 'a) Hashtbl.t

let table () = Hashtbl.create 8
let table_get = Hashtbl.find_opt
let table_set = Hashtbl.replace
let table_has = Hashtbl.mem
let table_delete = Hashtbl.remove
let table_size = Hashtbl.length
let table_values t = Array.of_seq (Hashtbl.to_seq_values t)
let table_clear = Hashtbl.reset
let stored_scrolls : unit -> float table = fun _ -> browser_only ()
let store_scrolls : float table -> unit = fun _ -> browser_only ()

type ('k, 'v) keyed = {
  equal : 'k -> 'k -> bool;
  mutable pairs : ('k * 'v) list;
  mutable size : int;
}

let keyed equal = { equal; pairs = []; size = 0 }

let keyed_get t key =
  let rec find = function
    | [] -> None
    | (k, v) :: rest -> if t.equal k key then Some v else find rest
  in
  find t.pairs

let keyed_set t key value =
  let others = List.filter (fun (k, _) -> not (t.equal k key)) t.pairs in
  t.pairs <- (key, value) :: others;
  t.size <- List.length t.pairs

let keyed_size t = t.size

let keyed_keep t keep =
  t.pairs <- List.filter (fun (_, v) -> keep v) t.pairs;
  t.size <- List.length t.pairs

let keyed_clear t =
  t.pairs <- [];
  t.size <- 0

let shortest_float f =
  let rec try_precision p =
    let s = Printf.sprintf "%.*g" p f in
    if p >= 17 || float_of_string s = f then s else try_precision (p + 1)
  in
  try_precision 15

let parse_float = float_of_string
let parse_int = int_of_string_opt

type json =
  [ `Null
  | `Bool of bool
  | `Int of int
  | `Float of float
  | `String of string
  | `List of json list
  | `Assoc of (string * json) list ]

exception Parse of string

let add_utf8 b cp =
  let c x = Buffer.add_char b (Char.chr x) in
  if cp < 0x80 then c cp
  else if cp < 0x800 then (
    c (0xC0 lor (cp lsr 6));
    c (0x80 lor (cp land 0x3F)))
  else if cp < 0x10000 then (
    c (0xE0 lor (cp lsr 12));
    c (0x80 lor ((cp lsr 6) land 0x3F));
    c (0x80 lor (cp land 0x3F)))
  else (
    c (0xF0 lor (cp lsr 18));
    c (0x80 lor ((cp lsr 12) land 0x3F));
    c (0x80 lor ((cp lsr 6) land 0x3F));
    c (0x80 lor (cp land 0x3F)))

let max_depth = 512

let parse_json s =
  let n = String.length s in
  let i = ref 0 in
  let fail msg = raise (Parse (msg ^ " at " ^ string_of_int !i)) in
  let peek () = if !i < n then s.[!i] else '\000' in
  let rec ws () =
    if !i < n && (match s.[!i] with ' ' | '\t' | '\n' | '\r' -> true | _ -> false)
    then (incr i; ws ())
  in
  let expect c =
    if !i < n && s.[!i] = c then incr i
    else fail ("expected '" ^ String.make 1 c ^ "'")
  in
  let literal word v =
    let l = String.length word in
    if !i + l <= n && String.sub s !i l = word then (i := !i + l; v)
    else fail "invalid literal"
  in
  let hex4 () =
    if !i + 4 > n then fail "short \\u escape";
    let v = ref 0 in
    for k = 0 to 3 do
      let d =
        match s.[!i + k] with
        | '0' .. '9' as c -> Char.code c - 48
        | 'a' .. 'f' as c -> Char.code c - 87
        | 'A' .. 'F' as c -> Char.code c - 55
        | _ -> fail "invalid \\u escape"
      in
      v := (!v * 16) + d
    done;
    i := !i + 4;
    !v
  in
  let parse_string () =
    expect '"';
    let b = Buffer.create 16 in
    let rec loop () =
      if !i >= n then fail "unterminated string";
      match s.[!i] with
      | '"' -> incr i
      | '\\' ->
          incr i;
          if !i >= n then fail "unterminated string";
          let c = s.[!i] in
          incr i;
          (match c with
          | '"' -> Buffer.add_char b '"'
          | '\\' -> Buffer.add_char b '\\'
          | '/' -> Buffer.add_char b '/'
          | 'b' -> Buffer.add_char b '\b'
          | 'f' -> Buffer.add_char b '\012'
          | 'n' -> Buffer.add_char b '\n'
          | 'r' -> Buffer.add_char b '\r'
          | 't' -> Buffer.add_char b '\t'
          | 'u' ->
              let hi = hex4 () in
              if hi >= 0xD800 && hi <= 0xDBFF then (
                if !i + 2 <= n && s.[!i] = '\\' && s.[!i + 1] = 'u' then (
                  i := !i + 2;
                  let lo = hex4 () in
                  if lo >= 0xDC00 && lo <= 0xDFFF then
                    add_utf8 b (0x10000 + ((hi - 0xD800) lsl 10) + (lo - 0xDC00))
                  else fail "invalid surrogate pair")
                else fail "lone surrogate")
              else if hi >= 0xDC00 && hi <= 0xDFFF then fail "lone surrogate"
              else add_utf8 b hi
          | _ -> fail "invalid escape");
          loop ()
      | c when Char.code c < 32 -> fail "control character in string"
      | c ->
          Buffer.add_char b c;
          incr i;
          loop ()
    in
    loop ();
    Buffer.contents b
  in
  let digits () =
    let start = !i in
    while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do incr i done;
    if !i = start then fail "digit expected"
  in
  let parse_number () =
    let start = !i in
    if peek () = '-' then incr i;
    if peek () = '0' then incr i else digits ();
    let is_float = ref false in
    if peek () = '.' then (is_float := true; incr i; digits ());
    if peek () = 'e' || peek () = 'E' then (
      is_float := true;
      incr i;
      if peek () = '+' || peek () = '-' then incr i;
      digits ());
    let text = String.sub s start (!i - start) in
    if !is_float then `Float (parse_float text)
    else
      match parse_int text with
      | Some v -> `Int v
      | None -> `Float (parse_float text)
  in
  let rec value depth : json =
    ws ();
    if !i >= n then fail "unexpected end";
    match s.[!i] with
    | 'n' -> literal "null" `Null
    | 't' -> literal "true" (`Bool true)
    | 'f' -> literal "false" (`Bool false)
    | '"' -> `String (parse_string ())
    | '[' ->
        if depth > max_depth then fail "nesting too deep";
        incr i;
        ws ();
        if peek () = ']' then (incr i; `List [])
        else
          let rec items acc =
            let v = value (depth + 1) in
            ws ();
            match peek () with
            | ',' -> incr i; items (v :: acc)
            | ']' -> incr i; `List (List.rev (v :: acc))
            | _ -> fail "expected ',' or ']'"
          in
          items []
    | '{' ->
        if depth > max_depth then fail "nesting too deep";
        incr i;
        ws ();
        if peek () = '}' then (incr i; `Assoc [])
        else
          let rec fields acc =
            ws ();
            let k = parse_string () in
            ws ();
            expect ':';
            let v = value (depth + 1) in
            ws ();
            match peek () with
            | ',' -> incr i; fields ((k, v) :: acc)
            | '}' -> incr i; `Assoc (List.rev ((k, v) :: acc))
            | _ -> fail "expected ',' or '}'"
          in
          fields []
    | '-' | '0' .. '9' -> parse_number ()
    | _ -> fail "unexpected character"
  in
  match
    let v = value 1 in
    ws ();
    if !i < n then fail "trailing characters";
    v
  with
  | v -> Ok v
  | exception Parse m -> Error m

type socket = unit

let socket_open : string -> (unit -> unit) -> (string -> unit) -> (int -> unit) -> socket =
 fun _ _ _ _ -> browser_only ()

let socket_send : socket -> string -> unit = fun _ _ -> browser_only ()
let socket_close : socket -> int -> unit = fun _ _ -> browser_only ()
let live_url : unit -> string = fun _ -> browser_only ()
let online : unit -> bool = fun _ -> browser_only ()
let on_online : (unit -> unit) -> unit -> unit = fun _ _ -> browser_only ()
let random : unit -> float = fun () -> Random.float 1.

let nonce () =
  let r = Random.State.make_self_init () in
  let part () = string_of_int (Random.State.bits r) in
  part () ^ "." ^ part () ^ "." ^ part ()
let fetch_text : string -> (int -> string -> unit) -> (string -> unit) -> unit = fun _ _ _ -> browser_only ()
let add_stylesheet : string -> unit = fun _ -> browser_only ()
let read_file path = try Some (In_channel.with_open_bin path In_channel.input_all) with Sys_error _ -> None

let random_hex n =
  let bytes = Bytes.create n in
  let rec fill fd from =
    from = n || match Unix.read fd bytes from (n - from) with 0 -> false | k -> fill fd (from + k)
  in
  match
    let fd = Unix.openfile "/dev/urandom" [ O_RDONLY; O_CLOEXEC ] 0 in
    Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> fill fd 0)
  with
  | true -> Some (String.concat "" (List.init n (fun i -> Printf.sprintf "%02x" (Char.code (Bytes.get bytes i)))))
  | false | (exception Unix.Unix_error _) -> None

external get64_out : string -> int -> int64 = "%caml_string_get64u"
(* The word-at-a-time paths read the padding of a string block, which is 8 bytes wide
   only on 64-bit targets. *)
let words = Sys.word_size = 64
external set64_out : bytes -> int -> int64 -> unit = "%caml_bytes_set64u"

(* A word has none of the four special bytes when this is true; see [skip_clean]. *)
let[@inline] clean_word w =
  let a = Int64.logxor (Int64.logor w 0x0404040404040404L) 0x2626262626262626L
  and l = Int64.logxor (Int64.logor w 0x0202020202020202L) 0x3e3e3e3e3e3e3e3eL in
  Int64.equal 0L
    (Int64.logand 0x8080808080808080L
       (Int64.logor
          (Int64.logand (Int64.sub a 0x0101010101010101L) (Int64.lognot a))
          (Int64.logand (Int64.sub l 0x0101010101010101L) (Int64.lognot l))))

module Out = struct
  type t = { mutable buf : bytes; mutable pos : int }

  let create n = { buf = Bytes.create (max n 64); pos = 0 }
  let[@inline] length b = b.pos
  let clear b = b.pos <- 0
  let truncate b n = if n < 0 || n > b.pos then invalid_arg "Out.truncate" else b.pos <- n

  let grow b more =
    let need = b.pos + more in
    let len = ref (Bytes.length b.buf) in
    while !len < need do
      len := 2 * !len
    done;
    let nb = Bytes.create !len in
    Bytes.unsafe_blit b.buf 0 nb 0 b.pos;
    b.buf <- nb

  let[@inline] ensure b more = if b.pos + more > Bytes.length b.buf then grow b more

  let[@inline] add_char b c =
    ensure b 1;
    Bytes.unsafe_set b.buf b.pos c;
    b.pos <- b.pos + 1

  (* Short strings are copied a word at a time: the reads stay inside the block
     of [s] (its padding, see [skip_clean]) and the writes inside [buf], past
     [pos] but before the end, where the bytes are not in use yet. *)
  let add_string b s =
    let n = String.length s in
    if words && n <= 32 then begin
      ensure b (n + 8);
      let buf = b.buf and pos = b.pos in
      set64_out buf pos (get64_out s 0);
      if n > 8 then begin
        set64_out buf (pos + 8) (get64_out s 8);
        if n > 16 then begin
          set64_out buf (pos + 16) (get64_out s 16);
          if n > 24 then set64_out buf (pos + 24) (get64_out s 24)
        end
      end;
      b.pos <- pos + n
    end
    else begin
      ensure b n;
      Bytes.unsafe_blit_string s 0 b.buf b.pos n;
      b.pos <- b.pos + n
    end

  let add_substring b s off len =
    if off < 0 || len < 0 || off > String.length s - len then invalid_arg "Out.add_substring";
    if words && len <= 32 then begin
      ensure b (len + 8);
      let buf = b.buf and pos = b.pos in
      let padded = (String.length s land lnot 7) + 8 in
      let i = ref 0 in
      while !i < len && off + !i + 8 <= padded do
        set64_out buf (pos + !i) (get64_out s (off + !i));
        i := !i + 8
      done;
      while !i < len do
        Bytes.unsafe_set buf (pos + !i) (String.unsafe_get s (off + !i));
        incr i
      done;
      b.pos <- pos + len
    end
    else begin
      ensure b len;
      Bytes.unsafe_blit_string s off b.buf b.pos len;
      b.pos <- b.pos + len
    end

  (* Entities are at most 6 bytes: one word read from the literal, one store. *)
  let[@inline] put_entity buf pos e = set64_out buf pos (get64_out e 0)

  (* At most [chunk] bytes of [s] at a time, with room for each one to become
     a 6-byte entity stored as a whole word: one [ensure] per chunk. [chunk] is
     a multiple of 8, so the word reads stay aligned on the start of [s]. *)
  let chunk = 1024

  let add_escaped b ~quote s =
    let n = String.length s in
    let padded = (n land lnot 7) + 8 in
    let i = ref 0 in
    while !i < n do
      let stop = if n - !i > chunk then !i + chunk else n in
      ensure b ((6 * (stop - !i)) + 8);
      let buf = b.buf in
      let pos = ref b.pos in
      while !i < stop do
        if words && !i + 8 <= padded && clean_word (get64_out s !i) then begin
          set64_out buf !pos (get64_out s !i);
          let k = if n - !i < 8 then n - !i else 8 in
          pos := !pos + k;
          i := !i + k
        end
        else begin
          let last = if n - !i < 8 then n else !i + 8 in
          while !i < last do
            (match String.unsafe_get s !i with
            | '&' ->
                put_entity buf !pos "&amp;";
                pos := !pos + 5
            | '<' ->
                put_entity buf !pos "&lt;";
                pos := !pos + 4
            | '>' when not quote ->
                put_entity buf !pos "&gt;";
                pos := !pos + 4
            | '"' when quote ->
                put_entity buf !pos "&quot;";
                pos := !pos + 6
            | c ->
                Bytes.unsafe_set buf !pos c;
                incr pos);
            incr i
          done
        end
      done;
      b.pos <- !pos
    done

  let sub b off len =
    if off < 0 || len < 0 || off > b.pos - len then invalid_arg "Out.sub";
    Bytes.sub_string b.buf off len

  let contents b = Bytes.sub_string b.buf 0 b.pos

  let blit b src dst dst_off len =
    if src < 0 || len < 0 || src > b.pos - len then invalid_arg "Out.blit";
    Bytes.blit b.buf src dst dst_off len
end

let buffers : Out.t list ref = ref []
let buffers_lock = Mutex.create ()

let take_buffer () =
  Mutex.protect buffers_lock (fun () ->
      match !buffers with
      | b :: rest ->
          buffers := rest;
          Some b
      | [] -> None)

let give_buffer b = Mutex.protect buffers_lock (fun () -> buffers := b :: !buffers)
let pages : Bytes.t list ref = ref []

let take_bytes n =
  let b = Mutex.protect buffers_lock (fun () ->
      match !pages with
      | b :: rest ->
          pages := rest;
          Some b
      | [] -> None)
  in
  match b with Some b when Bytes.length b >= n -> b | _ -> Bytes.create ((n + 4095) land lnot 4095)

let give_bytes b =
  Mutex.protect buffers_lock (fun () -> if List.compare_length_with !pages 8 < 0 then pages := b :: !pages)

module Threads = Ephemeron.K1.Make (struct
  type t = Thread.t

  let equal = ( == )
  let hash = Thread.id
end)

type 'a last = Nobody | Last of Thread.t * 'a
type 'a slots = { mutable last : 'a last; values : 'a Threads.t; lock : Mutex.t }
type 'a local = { init : unit -> 'a; mutable domains : 'a slots array }

let slots () = { last = Nobody; values = Threads.create 8; lock = Mutex.create () }
let local init = { init; domains = [| slots () |] }
let growing = Mutex.create ()

let grow k i =
  Mutex.protect growing (fun () ->
      let d = k.domains in
      let n = Array.length d in
      if i >= n then k.domains <- Array.init (max (i + 1) (2 * n)) (fun j -> if j < n then d.(j) else slots ()));
  k.domains.(i)

let local_slow k s self =
  let v =
    match Mutex.protect s.lock (fun () -> Threads.find_opt s.values self) with
    | Some v -> v
    | None ->
        let v = k.init () in
        Mutex.protect s.lock (fun () -> Threads.replace s.values self v);
        v
  in
  s.last <- Last (self, v);
  v

let local_get k =
  let d = k.domains and i = Domain.self_index () in
  let s = if i < Array.length d then Array.unsafe_get d i else grow k i in
  let self = Thread.self () in
  match s.last with Last (t, v) when t == self -> v | _ -> local_slow k s self
let rec has_upper s i = i < String.length s && match String.unsafe_get s i with 'A' .. 'Z' -> true | _ -> has_upper s (i + 1)
let lowercase s = if has_upper s 0 then String.lowercase_ascii s else s

external get64 : string -> int -> int64 = "%caml_string_get64u"

(* The words may run past the end of [s] into the padding of its block: the
   padding is zero bytes and a last byte of 0 to 7, never one of the four. *)
let skip_clean s from =
  let n = String.length s in
  let padded = if words then (n land lnot 7) + 8 else 0 in
  let i = ref from in
  while
    !i + 8 <= padded
    &&
    let w = get64 s !i in
    let a = Int64.logxor (Int64.logor w 0x0404040404040404L) 0x2626262626262626L
    and l = Int64.logxor (Int64.logor w 0x0202020202020202L) 0x3e3e3e3e3e3e3e3eL in
    Int64.equal 0L
      (Int64.logand 0x8080808080808080L
         (Int64.logor
            (Int64.logand (Int64.sub a 0x0101010101010101L) (Int64.lognot a))
            (Int64.logand (Int64.sub l 0x0101010101010101L) (Int64.lognot l))))
  do
    i := !i + 8
  done;
  while !i < n && match String.unsafe_get s !i with '&' | '<' | '>' | '"' -> false | _ -> true do
    incr i
  done;
  if !i > n then n else !i

let rec refused_byte s i =
  i < String.length s
  && match String.unsafe_get s i with
     | '\000' .. ' ' | '\127' | '"' | '\'' | '>' | '/' | '=' | '<' -> true
     | _ -> refused_byte s (i + 1)

let sub = String.sub
let of_char c = String.make 1 c

let refuse_url_name name =
  let lname = lowercase name in
  match lname with
  | "" | "href" | "src" | "action" | "formaction" | "xlink:href" | "xlinkhref" | "poster" | "cite" | "data"
  | "background" | "longdesc" | "manifest" | "codebase" | "icon" | "srcdoc" ->
      invalid_arg ("Yuka: refused attribute name " ^ name)
  | _ when refused_byte name 0 || (String.length lname > 1 && lname.[0] = 'o' && lname.[1] = 'n') ->
      invalid_arg ("Yuka: refused attribute name " ^ name)
  | _ -> ()

let tree_digest dir =
  let rec files rel =
    let path = if rel = "" then dir else Filename.concat dir rel in
    if Sys.is_directory path then
      Sys.readdir path |> Array.to_list |> List.sort compare
      |> List.concat_map (fun name -> files (if rel = "" then name else Filename.concat rel name))
    else [ rel ^ "\000" ^ Digest.to_hex (Digest.file path) ]
  in
  Digest.to_hex (Digest.string (String.concat "\n" (files "")))
