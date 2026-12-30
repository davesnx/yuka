type response = { status : int; headers : (string * string) list; body : string }

let header response name = List.assoc_opt (String.lowercase_ascii name) response.headers

let meth_name : Yuka.Router.meth -> string = function
  | `GET -> "GET"
  | `HEAD -> "HEAD"
  | `POST -> "POST"
  | `PUT -> "PUT"
  | `PATCH -> "PATCH"
  | `DELETE -> "DELETE"
  | `OPTIONS -> "OPTIONS"
  | `Other name -> name

let rec write fd text off =
  if off = String.length text then Lwt.return_unit
  else Lwt.bind (Lwt_unix.write_string fd text off (String.length text - off)) (fun n -> write fd text (off + n))

let read_all fd =
  let buffer = Buffer.create 65536 and chunk = Bytes.create 65536 in
  let rec next () =
    Lwt.bind (Lwt_unix.read fd chunk 0 (Bytes.length chunk)) (function
      | 0 -> Lwt.return (Buffer.contents buffer)
      | n ->
          Buffer.add_subbytes buffer chunk 0 n;
          next ())
  in
  next ()

let find text part from =
  let n = String.length part in
  let rec at i = if i + n > String.length text then None else if String.sub text i n = part then Some i else at (i + 1) in
  at from

let rec dechunk text pos acc =
  match find text "\r\n" pos with
  | None -> Error "no chunk size"
  | Some eol -> (
      match int_of_string_opt ("0x" ^ String.sub text pos (eol - pos)) with
      | None -> Error "a chunk size that is not a number"
      | Some 0 -> Ok (String.concat "" (List.rev acc))
      | Some size when eol + 2 + size > String.length text -> Error "a chunk cut short"
      | Some size -> dechunk text (eol + 2 + size + 2) (String.sub text (eol + 2) size :: acc))

let header_line line =
  let line = if String.ends_with ~suffix:"\r" line then String.sub line 0 (String.length line - 1) else line in
  match String.index_opt line ':' with
  | None -> Error ("a header line with no colon: " ^ line)
  | Some colon ->
      Ok
        ( String.lowercase_ascii (String.sub line 0 colon),
          String.trim (String.sub line (colon + 1) (String.length line - colon - 1)) )

let parse answer =
  match find answer "\r\n\r\n" 0 with
  | None -> Error ("no response head in " ^ answer)
  | Some stop -> (
      match String.split_on_char '\n' (String.sub answer 0 stop) with
      | [] -> Error "an empty response head"
      | status_line :: lines -> (
          match
            ( String.starts_with ~prefix:"HTTP/1.1 " status_line && String.length status_line >= 12,
              List.fold_right
                (fun line acc -> Result.bind acc (fun acc -> Result.map (fun h -> h :: acc) (header_line line)))
                lines (Ok []) )
          with
          | false, _ -> Error ("not a status line: " ^ status_line)
          | true, Error message -> Error message
          | true, Ok headers -> (
              match int_of_string_opt (String.sub status_line 9 3) with
              | None -> Error ("not a status line: " ^ status_line)
              | Some status ->
                  let rest = String.sub answer (stop + 4) (String.length answer - stop - 4) in
                  let body =
                    if rest <> "" && List.assoc_opt "transfer-encoding" headers = Some "chunked" then dechunk rest 0 []
                    else Ok rest
                  in
                  Result.map (fun body -> { status; headers; body }) body)))

let request ?(meth = `GET) ?(headers = []) ?(body = "") handler target =
  let has name = List.exists (fun (n, _) -> String.lowercase_ascii n = name) headers in
  let headers =
    (if has "host" then [] else [ ("Host", "localhost") ])
    @ headers
    @ (if body = "" && meth <> `POST then [] else [ ("Content-Length", string_of_int (String.length body)) ])
    @ [ ("Connection", "close") ]
  in
  let text =
    meth_name meth ^ " " ^ target ^ " HTTP/1.1\r\n"
    ^ String.concat "" (List.map (fun (name, value) -> name ^ ": " ^ value ^ "\r\n") headers)
    ^ "\r\n" ^ body
  in
  Lwt_main.run
    (let client, server = Lwt_unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
     let served = Yuka_server.connection handler (Unix.ADDR_UNIX "") server in
     Lwt.bind (write client text 0) (fun () ->
         Lwt.bind (read_all client) (fun answer ->
             Lwt.bind (Lwt_unix.close client) (fun () -> Lwt.map (fun () -> parse answer) served))))
