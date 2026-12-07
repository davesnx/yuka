val path : unit -> string option
(** The path of the history entry before the current one, from the
    Navigation API of the browser. [None] when there is no entry before it,
    when that entry is a page of another origin, on the server, and in a
    browser without the Navigation API. *)
