(** Runs a Yuka app on Dream. *)

val handler :
  ?node:Yuka.Server.Live.node -> Yuka.Server.config -> Yuka.Server.app -> Dream.handler
(** Answers every request with the request cycle
    ([Yuka.Server.Adapter.Make]), the WebSocket of {!Yuka.Live} at
    [/_yuka/live] included. Put Dream middleware (logger, sessions) around
    it. On Unix it sets [SIGPIPE] to be ignored for the whole process, as
    [Dream.run] does and [Dream.serve] does not: else a client that closes
    its connection during a streamed answer stops the process with no
    message. When the config has no [log], the messages of the cycle and of
    {!Yuka.Console} during a request go to the Dream log
    [Dream.sub_log "yuka"], at the same level ([`Warn] is Dream's
    [`Warning]); Dream filters them with the level of
    [Dream.initialize_log].

    The live socket needs Dream sessions shared by every process and stable
    across restarts ([Dream.cookie_sessions] with [Dream.set_secret]).
    Known risk until httpun-ws is fixed
    (https://github.com/camlworks/dream/issues/467): a publish written to a
    client that reset its connection just before can freeze the server at
    100% CPU. [node] is the live node of the sockets and of the server
    render of [Yuka.Live.make] (default: the process node); a second handler
    in one process with its own {!Yuka.Server.Live.type-node} is a second
    node. *)

val prerender :
  ?site:string -> out:string -> Yuka.Server.config -> Yuka.Server.app -> (unit, string) result Lwt.t
(** Writes the pages of the app to the directory [out]:

    - It starts from [Yuka.Server.Prerender.seeds] and renders each path
      with a [GET] through the request cycle. A 2xx answer is written to
      [Yuka.Server.Prerender.file]; any other status prints a warning on
      stderr and is skipped.
    - In each HTML answer it follows [Yuka.Server.Prerender.links]: a path
      is added when [Yuka.Server.Prerender.prerenderable] says so. Each path
      is rendered once.
    - It writes [404.html] ([Yuka.Server.Prerender.missing_page]) and
      copies [Yuka.Server.Prerender.served_dirs] under their prefixes.
    - With a [base] in the config, it requests each path under the base
      ([Yuka.Server.Prerender.target]) and follows only links under it
      ([Yuka.Server.Prerender.path]); file names do not have the base, so
      [out] is the site to serve at the base.
    - With [site], the origin of the site such as [https://example.com],
      it writes [sitemap.xml] ([Yuka.Server.Prerender.sitemap]) with each
      HTML page that it wrote, in the order of the crawl. Files that are
      not HTML ([feed.xml]) and [404.html] are not in it. When a page of
      the app is [/sitemap.xml], that page stays, and a warning is printed.

    It renders with [Yuka.Server.Prerender.config]: dev mode is off, and a
    page that renders a [Yuka.Live.make] is a 500 with a log message, so it is
    not written. With [~csp:`Hash], each page has the policy with the
    hashes of its inline scripts (SHA-256 from Digestif). A file in the [prerendered] directory of the config is not
    read. Files already in [out] are replaced; running it twice gives the
    same files. Gives [Error] with a message that names the directory, and
    writes nothing, when [out] is inside a directory of
    [Yuka.Server.Prerender.served_dirs], or when [site] is not an origin. *)

val request : Yuka.Server.request -> Dream.request option
(** The Dream request of a request that {!handler} or {!prerender} made,
    for a loader, guard, handler or action that needs Dream. [None] for a
    request from another adapter or from [Yuka.Server.Testing.request]. *)

val to_async : 'a Lwt.t -> 'a Yuka.Async.t
(** A failed promise gives a failed [Async] with the exception text. *)

val to_lwt : 'a Yuka.Async.t -> 'a Lwt.t
(** A failed [Async] gives a promise failed with [Failure]. *)
