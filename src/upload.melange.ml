type form_data
type file
type request
type progress

external form_data : Web.DOM.element -> form_data = "FormData" [@@mel.new]
external each : form_data -> (file -> string -> unit[@mel.uncurry]) -> unit = "forEach" [@@mel.send]
external append : form_data -> string -> string -> unit = "append" [@@mel.send]
external file_name : file -> string = "name" [@@mel.get]
external file_type : file -> string = "type" [@@mel.get]
external file_size : file -> int = "size" [@@mel.get]
external request : unit -> request = "XMLHttpRequest" [@@mel.new]
external open_ : request -> (_[@mel.as "POST"]) -> string -> unit = "open" [@@mel.send]
external upload : request -> request = "upload" [@@mel.get]
external on_progress : request -> (progress -> unit[@mel.uncurry]) -> unit = "onprogress" [@@mel.set]
external on_load : request -> (unit -> unit[@mel.uncurry]) -> unit = "onload" [@@mel.set]
external on_error : request -> (unit -> unit[@mel.uncurry]) -> unit = "onerror" [@@mel.set]
external on_abort : request -> (unit -> unit[@mel.uncurry]) -> unit = "onabort" [@@mel.set]
external status : request -> int = "status" [@@mel.get]
external response_text : request -> string = "responseText" [@@mel.get]
external send_ : request -> form_data -> unit = "send" [@@mel.send]
external abort : request -> unit = "abort" [@@mel.send]
external computable : progress -> bool = "lengthComputable" [@@mel.get]
external loaded : progress -> float = "loaded" [@@mel.get]
external total : progress -> float = "total" [@@mel.get]

type t = Form_core.upload

let data_of ev =
  let target = Host.target_element (Web.DOM.Event.target ev) in
  form_data (Option.value (Web.DOM.Element.closest "form" target) ~default:target)

let files ev =
  let found = ref [] in
  each (data_of ev) (fun v k ->
      if Js.typeof v <> "string" && (file_name v <> "" || file_size v > 0) then
        let content_type = match file_type v with "" -> "application/octet-stream" | t -> t in
        found := (k, Form_core.File { filename = file_name v; content_type; size = file_size v; content = "" }) :: !found);
  List.rev !found

let send url ev progress ok fail =
  let data = data_of ev and r = request () in
  (match Web.DOM.SubmitEvent.submitter ev with
  | Some s when Web.DOM.HTMLInputElement.name s <> "" ->
      append data (Web.DOM.HTMLInputElement.name s) (Web.DOM.HTMLInputElement.value s)
  | _ -> ());
  open_ r url;
  on_progress (upload r) (fun e -> if computable e then progress (loaded e /. total e));
  on_load r (fun () -> ok (status r) (response_text r));
  on_error r (fun () -> fail false "network error");
  on_abort r (fun () -> fail true "cancelled");
  send_ r data;
  fun () -> abort r

let make limits : t = { limits; files; send }
