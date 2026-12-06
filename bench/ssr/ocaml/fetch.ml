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

let body handler target =
  Lwt_main.run
    (let client, server = Lwt_unix.socketpair Unix.PF_UNIX Unix.SOCK_STREAM 0 in
     let served = Yuka_server.connection handler (Unix.ADDR_UNIX "") server in
     let request = "GET " ^ target ^ " HTTP/1.1\r\nhost: bench\r\nconnection: close\r\n\r\n" in
     Lwt.bind (write client request 0) (fun () ->
         Lwt.bind (read_all client) (fun answer ->
             Lwt.bind (Lwt_unix.close client) (fun () ->
                 Lwt.map
                   (fun () ->
                     match find answer "\r\n\r\n" 0 with
                     | None -> Error "no response head"
                     | Some stop ->
                         let head = String.lowercase_ascii (String.sub answer 0 stop) in
                         if find head "transfer-encoding: chunked" 0 <> None then dechunk answer (stop + 4) []
                         else Ok (String.sub answer (stop + 4) (String.length answer - stop - 4)))
                   served))))
