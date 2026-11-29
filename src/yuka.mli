val with_owner : (unit -> 'a) -> 'a * (unit -> unit)
(** [with_owner body] runs [body] in a new owner. Effects and memos created during [body]
    belong to it. The returned function disposes all of them: it stops the
    effects and runs their cleanups. When a cleanup raises, the others still
    run, and the first exception is raised at the end. The new owner is detached: disposing
    the owner that was current when [with_owner] was called does not dispose it,
    so call the returned function yourself. An exception in an effect of the
    new owner goes to the same {!Catch} or island as the current owner. *)

val owner_debug_name : string -> unit
(** [owner_debug_name name] gives a name to the current owner: that of the
    {!with_owner} body, effect, hole, list row, island or {!render} tree
    that calls it. A component has no owner of its own, so a call in a
    component body names the owner around the component. A dev message
    about a named effect or State gives the names of its owners, from the
    outside in, as [effect `save` in `Page` > `Editor` raised an
    exception]. Outside an owner it does nothing. In a production bundle
    (see {!render}) it does nothing and the name is not kept. *)

module Dev = Dev_api

module State = State

val batch : (unit -> 'a) -> 'a
(** [batch body] runs [body] and returns its result. Effects that the writes in
    [body] make pending run once, after [body] returns, not after each write.
    Memos read inside [body] are up to date. A [batch] inside a [batch] (or
    inside an effect) runs its pending effects when the outermost one ends.
    When [body] raises, the pending effects still run, then the exception of
    [body] is raised again. Each event handler that {!on} or
    {!Browser.on_window} attaches runs in a [batch]: the DOM updates and
    the effects run once, after the handler returns. When the handler
    raises, its writes still update the DOM, then its exception and any
    exception of the update go to the {!Catch} or island around it. *)

module Effect = Effect_api

type trigger = [ `Idle | `Visible | `Interaction ]
(** An event that starts an island: the browser is idle, the island is
    visible, or the first interaction with it. *)

type start = [ `Load | trigger | `Lazy of trigger ]
(** When the browser downloads and starts an island, given as
    [<Yuka.Client start=`Idle> <Counter /> </Yuka.Client>]. An island
    component cannot have a prop named [start].
    - [`Load] (default): download and start when the page opens.
    - A trigger: download when the page opens, start at the trigger.
    - [`Lazy trigger]: download and start at [trigger]. The server prints
      no preload link for it.

    With a trigger or [`Lazy], the events inside the island between the run
    of the page script and the start are recorded and replayed at the
    start. An event before the page script runs is not recorded, with every
    strategy.

    The early download of a non-lazy island happens through the
    [<link rel="modulepreload">] that the server prints from the manifest
    given to [Server.modules] or [Server.bundle]. With [Server.bundle], the
    server also preloads each chunk that the island or the entry imports
    statically, directly or through other chunks. An island without a
    manifest entry downloads when it starts. *)

module Json : sig
  type t =
    [ `Null
    | `Bool of bool
    | `Int of int
    | `Float of float
    | `String of string
    | `List of t list
    | `Assoc of (string * t) list ]

  val to_string : t -> string
  (** Compact JSON. Strings are escaped per RFC 8259, non-ASCII stays UTF-8,
      and ['<'] is written as [\u003c] so the text is safe inside a script
      element. Non-finite floats are written as [null]. *)

  val of_string : string -> (t, string) result
  (** On native, a number without ['.'], ['e'] or ['E'] that fits an [int]
      (63 bits) is [`Int]; any other number is [`Float]. In the browser the
      text is parsed by [JSON.parse]: a whole number that fits a 32-bit
      [int] is [`Int], also when written [1.0], [1e2] or [-0.0]; any other
      number is [`Float]. Object keys that are array indices, such as ["2"],
      come first in increasing order; a duplicate key stays once, at its
      first place with its last value, where native keeps every pair; a
      [\u] escape gives the same string as the character itself, and a lone
      surrogate is not an error. So [5000000000] is [`Int] on the server and
      [`Float] in the browser, and [1.0] is [`Float] on the server and
      [`Int] in the browser; {!Codec.int} and {!Codec.float} accept both.
      On both, arrays and objects nested more than 512 levels are an
      error. *)
end

module Async = Async_api

module Codec = Codec

module Locale = Locale

type server
(** The kind of an element that only the server prints. *)

type client
(** The kind of an element that can run in the browser: it can have
    handlers ({!on}) and holes ({!hole}). *)


type +'kind element = 'kind Kind.element
(** What a JSX expression makes. A server element has no handlers and no
    holes. A client element can have both. *)

type +'kind attribute

module Event = Event

val text : string -> 'kind element
(** A text node. The server escapes it. *)

val int : int -> 'kind element
(** The text of [string_of_int]. *)

val float : float -> 'kind element
(** Printed as JSON prints a float: [1.0], [2.5]. Not-a-number and the
    infinities are printed as [NaN], [Infinity] and [-Infinity]. *)

val empty : 'kind element
(** Nothing. *)

val fragment : 'kind element list -> 'kind element
(** The elements one after another, with no wrapper element. *)

val element : string -> 'kind attribute list -> 'kind element list -> 'kind element
(** [element tag attributes children]: an HTML element. The ppx makes it from
    [<tag ...>]. [tag] is a letter followed by letters, digits and [-],
    else [Invalid_argument] when the server prints it (the DOM refuses it in
    the browser). A [script] or [style] element (any case) takes no child,
    one {!text} or one {!hole} that gives a text, else [Invalid_argument]
    (server and client); the ppx joins the texts of [<script>] and
    [<style>] into one. In HTML the server prints that text as written (no
    HTML escaping), with every [</] printed as [<\/] and, in a JavaScript
    [script], [<!--] as [<\!--]; in a [script] of another [type] (JSON,
    import map, template), every [<] is printed as [\u003c]. Inside [svg]
    and [math] (but not in the [foreignObject] of an [svg]), and inside
    [select], the text is escaped. *)

val attr : string -> string -> 'kind attribute
(** [attr name value]: an attribute with a fixed value. The server escapes
    the value. URL check, for every attribute the server prints and the
    browser sets, with the element: the value of a URL attribute ([href], [src], [action],
    [formaction], [xlink:href], [poster], [cite], [data], [background],
    [longdesc], [manifest], [codebase], [icon], any case; [values], [to],
    [from], [by] of SVG animations) is read as the browser does (leading
    spaces and control characters dropped, tabs and newlines dropped, any
    case). A [javascript:] or [vbscript:] URL becomes
    ["about:blank#blocked"]; so does a [data:] URL where it would load or
    open a document ([href] of [a], [area] and [use], [action],
    [formaction], [xlink:href], [src] of [iframe], [frame], [embed] and
    [object], [data] of [object]). A [data:] image or media URL stays. The server logs the
    first block with the [log] of {!Server.val-config} (level [`Warn]); a dev build logs the first one in
    the console. [data:] is also blocked on [src] of [script] and [href] of
    [script]. [srcdoc] of [iframe] and [href] of
    [base] become [""] and are logged the same way; only a literal one in
    [.mlx] is kept. A [name] that is empty, starts with [on] (any case:
    use {!on}), or has a space, a control character, a quote, [<], [>], [/]
    or [=] raises [Invalid_argument] (in the browser here, on the server
    when printed). *)

val view_transition : (unit -> unit) -> unit
(** [view_transition body] runs [body] in a {!batch} inside
    [document.startViewTransition], so the browser animates from the old
    page to the page that the writes of [body] make. [body] runs later, when
    the browser calls it, not before [view_transition] returns. An exception
    of [body] is thrown again in a task, as an uncaught error, and does not
    go to a {!Catch} or island. Where [document.startViewTransition] does not
    exist, and on the server, [view_transition body] is [batch body]: [body]
    runs at once and its exception goes to the caller.

    Give each element that must move on its own a name with
    {!view_transition_name}, for example each row of a list that a sort
    changes. *)

val view_transition_name : string -> string
(** [view_transition_name name] is ["view-transition-name:" ^ name], a
    declaration for a [style] attribute:
    [<li style=(Yuka.view_transition_name ("row-" ^ id))>]. Join it with
    other declarations with [";"]. When two elements on the page have the
    same name, the browser skips the transition and only applies the
    update. [name] starts with a letter or [_], and the other characters
    are letters, digits, [_] or [-], else [Invalid_argument]. *)

val hole : (unit -> client element) -> client element
(** A part that changes after the first render. The function runs once; it
    runs again when a State it read changes, and its output replaces the old
    output. *)

val hole_attr : string -> (unit -> string option) -> client attribute
(** An attribute whose value changes. [None] removes the attribute. On the
    client, [value], [checked] and [selected] are set as properties. A URL
    attribute gets the check of {!attr} on each value. *)

val prop : string -> 'a Codec.t -> (unit -> 'a) -> client attribute
(** [prop name codec f]: a JavaScript property of the element, not an
    attribute. In the browser, Yuka sets [element.name] to the JSON value
    of [f ()], written with [codec] (an object, an array, a string, a
    number, a boolean or [null]). It sets the property when it mounts or
    hydrates the element, and again when a State that [f] reads changes.
    Each change sets a new value. The server prints nothing for it and does
    not call [f].

    Use it in the attributes of {!val-element}. A [name] that {!attr}
    refuses, [innerHTML] or [outerHTML] (any case) raises
    [Invalid_argument]. On an element with no [-] in its tag, a URL name of
    {!attr} (as [href] or [src]), [srcdoc] of [iframe] and [href] of [base]
    raise [Invalid_argument] when the element mounts. *)

val with_unique_id : (string -> 'k element) -> 'k element
(** [with_unique_id (fun id -> element)]: [element] with an [id] for [for],
    [aria-labelledby], [aria-describedby] or [aria-controls]. The [id] is
    unique on the page. In an island, the browser gives the same [id] as the
    server when it hydrates, so a [label] stays linked to its field.
    Example: [Yuka.with_unique_id (fun id -> <div><label for_=id>"Title"</label>
    <input id name="title" /></div>)].

    Yuka makes the [id] when it prints or mounts the element, not when the
    component function runs, so the order in which OCaml evaluates
    arguments has no effect. Each island counts its own ids, so the islands of a
    page can start in any order; so does the content of an {!Await}, which
    can arrive after the content that follows it. For a second
    [id], call [with_unique_id] again or add a suffix that starts with a letter:
    [id ^ "-error"].

    The function runs once and does not track a State that it reads, so
    an [input] in it keeps its text and focus; to show a State, put a
    {!hole} inside. In [.mlx], the ppx puts a body that is not a constant
    in a hole. An element made in the browser
    after the island has hydrated (a new list row, a value of an {!Await}
    that arrives later, or a render with no server HTML) gets an [id] that
    is unique but not equal to one from the server. The form of the [id]
    is not part of the API; do not give an element an [id] that starts
    with [p-], [c-] or [i] and a digit. *)

module Await : sig
  val make :
    async:'a Async.t ->
    ?loading:'k element ->
    ?failed:(string -> 'k element) ->
    ?blocking:[ `Yes | `No | `Timeout of float ] ->
    children:('a -> 'k element) ->
    unit ->
    'k element
  (** Shows [loading] until the value is settled, then [children] applied to
      the value, or [failed message] (default: nothing). On the client it is
      a hole over [Async.watch]. On the server it is printed as a hole.
      In a server render, [message] is the message of a
      {!Server.Action.reject}, else ["server error"], and the failure
      message goes to the [log] of {!Server.val-config}, so the HTML never has the
      detail.

      [blocking] says how long the server waits for the value before it
      sends the page, on a first load and on a client navigation:
      - [`Yes]: until the value settles, or the request timeout ends;
      - [`No]: it does not wait; the value comes later in the same
        response;
      - [`Timeout s] (default [`Timeout 0.1]): up to [s] seconds from when
        the [Await] is printed.

      The server sends the page when each pending value is settled or past
      its own limit, so the page waits at most the largest limit among the
      values still pending. A value that settles before the page is sent
      is in the page, whatever its own limit; the others show [loading]
      and come later. The wait delays the first byte of the page: a page
      with a slow value sends its first byte up to its largest limit later.
      A page whose [Cache-Control] is shared ([public] or [s-maxage])
      waits for every value, whatever [blocking] says.

      With each pending value it sends, the server also sends [failed
      "broken"], in a [<template data-yuka-failed="ID">]. When the
      response stops before the value comes (the connection breaks), the
      browser shows that view in place of [loading], on a first load
      and on a client navigation, and an async value of an island that did
      not come fails with ["broken"]. If [failed] raises, the view is
      empty.

      With no [loading], the value joins the nearest {!Pending} above it:
      the [Pending] shows its fallback, or keeps its old view, until this
      value is settled too. With no [loading] and no [Pending] above, the
      [Await] shows nothing until the value is settled, and a dev build
      writes a console error. *)
end

module Pending = Pending

module Catch : sig
  val make :
    fallback:(error:string -> reset:(unit -> unit) -> 'k element) ->
    children:(unit -> 'k element) ->
    unit ->
    'k element
  (** An error boundary. In mlx:
      [<Yuka.Catch fallback=(fun ~error ~reset -> ...)> children </Yuka.Catch>];
      the ppx passes the children as a function.

      The children run in a new owner. An exception raised while they
      render, in an effect or a hole that runs again (or its cleanup), in a
      memo that one of them reads, or in an event handler attached in them,
      disposes that owner (effects stop, cleanups run) and shows
      [fallback ~error ~reset] in place of the children. [error] is the
      exception as text. [reset ()] disposes the fallback and renders the
      children again from their first state; State made outside the
      boundary keeps its value. An exception in the fallback goes to the
      boundary above. A failed {!Async} or a {!Status.Failed} is a value,
      not an exception: show it with [Await] or [Show].

      In an island with no [Catch] above, the island is the boundary: it
      stops, its DOM stays as it is, and the error goes to [console.error]
      and to the [on_error] of {!render}.

      On the server, an exception in the children prints the fallback with
      [~error:"server error"] and sends the exception to
      the [log] of {!Server.val-config}; the HTML never has the detail. In an island, the
      client then hydrates the fallback, and [reset] renders the children in
      the browser. *)
end

module Deferred : sig
  val make : children:(unit -> 'k element) -> unit -> 'k element
  (** A part of the page that updates after the next paint. In mlx:
      [<Yuka.Deferred> children </Yuka.Deferred>]; the ppx passes the
      children as a function.

      In the browser, an effect or a hole made in the children does not run
      again in the batch of the write that changed a State it reads. It runs
      after the browser paints the next frame, as a {!State.deferred} State
      changes, and sees the latest values. All effects that wait, of every
      [Deferred], run in one {!batch}. Put a slow part of the page in it: the
      rest of the page paints first. The slow update is not shorter and not
      interruptible; it only comes later.

      The first run of an effect or a hole is not late: the children mount
      at once. A write in the children, for example in an event handler, is
      not late either: only what the children read is. A memo made in the
      children computes when it is read, so with no reader outside it also
      waits. When the owner of an effect is disposed, the effect does not
      run. On the server and on native the children render and update as
      without it: the HTML is the same. *)
end

module Context : sig
  type 'a t
  (** A value given at one place of the element tree and read below it, with no argument on the
      components between. Make a context once, at the top of a module. Two contexts are never
      the same, also when they hold the same type. *)

  val make : ?name:string -> ?codec:'a Codec.t -> unit -> 'a t
  (** A new context. [name] is for the message of {!get_exn}. Write the type where you make it:
      [let theme : Theme.t Context.t = Context.make ~name:"theme" ()].

      With [codec], the value also reaches the islands below a {!provide} on the page: the
      server writes [Codec.encode codec value] into the HTML once per [provide], and an island reads
      it with {!get}. [name] is then required: it is the key of the value in the HTML, made of
      [a-z], [0-9], [.], [_] and [-], the same on the server and in the browser, and unique among
      the contexts with a codec. Raises [Invalid_argument] for a codec with no [name] or with
      another character. Anyone who loads the page can read the value: never give a secret, and
      check the user again in guards, loaders and actions. *)

  val provide : 'a t -> 'a -> (unit -> 'k element) -> 'k element
  (** [provide context value children] gives [value] to [children]. In mlx:
      [<Yuka.Context.Provide context=context value=v> children </Yuka.Context.Provide>]; the ppx
      passes the children as a function.

      [children] runs once, untracked. {!get} gives [Some value] in the component functions it
      calls and in every hole, list row, effect, {!Catch} and {!Await} below them, also when
      they run again later. The nearest [provide] of a context wins. Outside [children]
      nothing changes.

      The value is fixed. To give a value that changes, give a State and read it in a hole:
      only that hole runs again.

      An element built before [children] ran (an argument of the component that calls
      [provide], for example) has already run its component functions; they saw the values
      outside. Its holes see [value].

      Islands: an island reads what is provided inside it, on the server and in the browser. A
      [provide] in one island does not reach another. A [provide] on the page reaches the
      islands below it only for a context made with a [codec]: in the browser, {!get} decodes
      the value that the server wrote, at the first read, and all islands under one [provide]
      share the decoded value. For a value that must follow a client navigation, use
      {!Codec.state}. A context without a codec does not reach an island; pass the value as a
      prop. The children that the page gives to an island belong to the page: they see what
      the page provided.

      On the server a streamed {!Await} that prints later sees the value. A [provide] is
      printed as a hole. *)

  val get : 'a t -> 'a option
  (** The value of the nearest {!provide} above the code that runs now, or [None]. Call it in a
      component function, a hole, a list row or an effect, and keep the result. In an event
      handler it answers for the element that has the handler. In a timer, in a callback of an
      {!Async} and in server code outside a render no place of the tree runs: [None]. In the
      function of a {!State.memo} it answers for the code that reads the memo; read the
      context outside the memo. *)

  val get_exn : 'a t -> 'a
  (** As {!get}. With no value, raises [Invalid_argument] with the name of the context. *)

  type binding

  val bind : 'a t -> 'a -> binding
  (** [bind context value] pairs [value] with [context] for {!provide_all}. It gives nothing by
      itself. *)

  val provide_all : binding list -> (unit -> 'k element) -> 'k element
  (** [provide_all [ bind a x; bind b y ] children] is
      [provide a x (fun () -> provide b y children)] in one node. When a context is in the
      list twice, the last one wins. *)
end

module Status = Status

module Show : sig
  val make :
    status:(unit -> 'a Status.t) ->
    loading:'k element ->
    ?failed:(Status.error -> 'k element) ->
    ?exit:(Web.DOM.element -> unit Async.t) ->
    children:('a -> 'k element) ->
    unit ->
    'k element
  (** [<Yuka.Show status loading failed> (fun data -> ...) </Yuka.Show>]: a
      hole over [status ()]. [Ready] and [Loading (Some data)] show
      [children data], so data stays on screen while it loads again; [Idle]
      and [Loading None] show [loading]; [Failed] shows [failed error]
      (default: nothing). The children render again only when the data
      changes, by the default equality of {!State.make}.

      With [exit] (see {!each}), the old content stays until its [Async]
      settles, and the new content shows at once, after it. *)
end

val on : string -> (Event.t -> unit) -> client attribute
(** [on "click" handler]. One listener on the document for each event name
    runs the handlers from the target to the outer elements. Only [focus],
    [blur], [mouseenter], [mouseleave], [load], [error] and [scroll] listen
    on the element. An event that does not bubble, such as a [CustomEvent]
    with no [bubbles: true], does not get to the document: use
    {!on_element} for it. *)

val on_element : string -> (Event.t -> unit) -> client attribute
(** [on_element "card-select" handler] listens on the element, for an
    event that does not bubble. When the event bubbles, the handler runs
    before the {!on} handlers of the outer elements, and
    {!Event.stop_propagation} stops them. It also runs before the {!on}
    handlers of the elements inside it, since those run when the event
    gets to the document, and its {!Event.stop_propagation} stops them
    too. *)

val each :
  ?exit:(Web.DOM.element -> unit Async.t) -> 'a State.List.t -> ('a State.t -> client element) -> client element
(** [each todos (fun todo -> ...)] gives each row its writable State.
    Read it in markup with [State.get] and edit it with [State.set] or
    [State.update]. An edit runs only the item's readers. A move keeps
    the row's DOM nodes and effects.

    With [exit], a removed row stays on the page for an exit animation: the
    browser calls [exit] with the element of the row and removes the row when
    the [Async] settles, as [Done] or [Failed]. Until then the row is live:
    its holes and handlers work. Only a row of one element waits; a row of
    more than one node goes at once. An exception in [exit] removes the row at
    once. An item that comes back with the same key during its exit gets a new
    row. When the list itself goes away, its rows go at once. The server does
    not call [exit]. *)

val each_array :
  ?equal:('a -> 'a -> bool) ->
  ?exit:(Web.DOM.element -> unit Async.t) ->
  key:('a -> string) ->
  (unit -> 'a array) ->
  ('a -> client element) ->
  client element
(** A keyed list. The array function is tracked as a hole. An item whose key
    stays keeps its DOM nodes; it renders again when [equal] says its value
    changed. Default [equal]: identity, as in {!State.make}. Of two items
    with the same key, only the first shows, on the server and in the
    browser; in development the browser writes a console error with the key
    on each render that has one. [each_array] reads the array only
    while it renders: it keeps the items, not the array, so a later write
    into that array changes nothing on the page. To show a change, give a
    new array ({!State.set} with the same array is no change). For a list,
    [fun () -> Array.of_list (State.get items)]. [exit] is as in {!each}. *)

type stylesheet
(** A CSS file of a module, made by [module Css = [%yuka.css "file.css"]].
    The ppx gives [Css.stylesheet] and one [string] per class of the file,
    [Css.row] for [.row], with a name scoped to the file. *)

val use_css : stylesheet -> 'k element -> 'k element
(** [use_css sheet element] is [element] with [sheet] in the page. On the
    server, the page gets [<link rel="stylesheet">] once, before the first
    element that uses it; the sheets of an island are printed before its
    [<yuka-island>]. In the browser, a [link] is added to [<head>] if the
    document has none for this sheet. The ppx calls it in every function
    named [make] that comes after [[%yuka.css]] in the same file. *)

module Image : sig
  type t = { src : string; width : int; height : int; srcset : (string * int) list }
  (** An image file. [src] is its URL, [width] and [height] its size in
      pixels, and [srcset] each copy of it (URL and width in pixels, the
      file itself included), from the smallest. The generator
      [yuka assets] writes one value per file of a directory. *)
end

module Img : sig
  val make :
    src:Image.t ->
    alt:string ->
    ?sizes:string ->
    ?loading:[ `Lazy | `Eager ] ->
    ?class_:string ->
    unit ->
    'k element
  (** [<Yuka.Img src=Images.hero alt="..." />]: an [<img>] with [src],
      [alt], [width] and [height] of the image, with the base path in each
      URL (the browser keeps the space
      before the file loads), [srcset] when [src.srcset] is not empty,
      [sizes], [loading] (default [`Lazy]) and [decoding="async"]. [alt] is
      required: give [alt=""] for an image that only decorates. Use
      [loading=`Eager] for an image that is visible when the page opens. *)
end

module Client : sig
  type registry
  (** The islands of an app. [yuka islands] writes it; pass it to
      {!render}. *)

  type container
  (** A DOM element that holds a rendered tree. *)

  val container : string -> container option
  (** The element with this id. [None] when the document has no such
      element, and outside the browser. *)
end

module Action : sig
  type ('i, 'o, 'kind) t = ('i, 'o, 'kind) Action.t
  (** ['kind] is [[ `Mutation ]] for {!mutation}, [[ `Query ]] for {!query}
      and [[ `Form ]] for {!Form.val-action}. *)

  val mutation :
    name:string -> input:'i Codec.t -> output:'o Codec.t -> ('i, 'o, [ `Mutation ]) t
  (** An action named [name] that can change data: the server and the client
      must declare it with the same name and codecs. The server runs it
      after {!Server.Action.implement}. *)

  val query :
    name:string -> input:'i Codec.t -> output:'o Codec.t -> ('i, 'o, [ `Query ]) t
  (** Like {!mutation}, for a read with no side effect: a server render may
      run it and {!Remote.make} may retry it. Same endpoint and wire format. *)

  val name : (_, _, _) t -> string
  (** The name given to {!mutation} or {!query}. *)

  val call : ('i, 'o, _) t -> 'i -> ('o, Status.error) result Async.t
  (** Encodes the input, sends it to the server (in the browser after
      [render ~islands], as [POST /_yuka/action/<name>]; on the server, to the
      implementation), decodes the output.

      In the browser, a {!query} called while an owner is current (in an
      {!Effect.after} or {!Effect.before} body, a component, an event handler)
      is aborted when that owner is disposed: when the effect runs again or
      the component goes. An aborted call stays [Pending] and drops a late
      answer, so in an effect only the answer for the latest run arrives. A
      {!mutation} or a form action is not aborted that way, since an abort
      cannot undo the work of the server; use {!start} to abort one.

      The [Async] of a call that is not aborted is always [Done]:
      - [Ok output]: the output.
      - [Error (Rejected message)]: the server refused the input (400); [message] is
        for the user.
      - [Error Forbidden]: the origin check failed (403).
      - [Error Not_found]: no implementation has this name (404).
      - [Error Server]: the implementation raised or failed (500); the
        detail is in the server log.
      - [Error (Network message)]: no answer. [message] is ["cancelled"] when {!stop}
        aborted the request; a query tied to an owner that {!stop} disposes stays [Pending].
      - [Error (Protocol message)]: the answer or the output did not decode, or
        the output codec raised. *)

  val start : ('i, 'o, _) t -> 'i -> ('o, Status.error) result Async.t * (unit -> unit)
  (** Like {!call}, with the function that aborts the call, and with no tie to an
      owner. After the abort, the [Async] stays [Pending] and a late answer is
      dropped; an abort after the answer does nothing. The server may already
      have run the action. On the server, the abort only drops the answer. *)

  type 'i pending = 'i Action.pending = {
    input : 'i;  (** The input of the call. *)
    phase : [ `Sending | `Reloading ];
        (** [`Sending] until the answer. [`Reloading] after a success, while
            the callbacks of the call run and then while a navigation is in
            flight. *)
  }

  val pending : ('i, _, _) t -> 'i pending list State.read
  (** The calls of this {!mutation} or form action that the page has made
      and whose change the page may not show yet, oldest first, for an
      optimistic view of them. They are the {!call}s and {!start}s of this
      action value, and the submits of a {!Form.make} without [run], in the
      browser. With [run], only the calls of the action that [run] makes are
      in the list, each until its own answer and navigation. A {!query} is
      never in it, and on the server it is always empty.

      Call it in a component body. While an island hydrates, the list is
      empty, as in the HTML of the server, and it has the calls in flight
      right after, in the same task.

      A call is [`Sending] until its answer. A failed call (an error or field
      errors) leaves the list, then its callbacks run and its form shows the
      error. The abort function of {!start}, before the answer, takes the
      call out of the list, and its callbacks do not run. A call that succeeded becomes
      [`Reloading], then its callbacks run: the callbacks of its [Async], or
      for a form its [on_ok], [redirect] or {!Browser.refresh}. After them,
      also when one raises, it leaves at once when no navigation is in
      flight, else when none is in flight any more. That navigation is the
      one that the callbacks started, or any other one, also one whose page
      was requested before the answer. When another navigation replaces it,
      the call stays until that one ends. When the callbacks keep the answer
      in a State of their own, draw only the [`Sending] calls, so that the
      change does not show twice.

      A client navigation takes the call out of the list just before it puts
      in the new page, in the same task. The browser does not paint between
      the two, so when the new page has the change, the change shows with no
      gap. An effect on the list still sees the old page then.

      There is a gap, or the change does not show until the next navigation
      or {!Browser.refresh} that brings it, in these cases:

      - The new page does not replace the list: the form is in an overlay
        over it, or the list is in a layout that stays.
      - During the refresh, the user follows a link to a fragment of the
        page, goes Back to an entry of the page shown, or opens or closes an
        overlay: the refresh is aborted.
      - The page streams and the list is in a pending {!Await}: the call
        leaves at the first part of the page. [blocking=`Yes] makes the page
        wait for the list.
      - The navigation becomes a full page load (no client navigation, a URL
        of another site, a failed fetch): the call leaves before the browser
        leaves the page.
      - The navigation in flight was requested before the change, and the
        callbacks started none.
      - The form is gone when its answer comes: it then runs no [on_ok],
        follows no redirect, does not refresh and shows no error. So the view
        of the list must not remove the form: hide it with [hidden]. The page
        of a first submit also replaces the form of a second one that is
        still [`Sending]; the second one stays in the list on the new page
        and leaves at its answer, or, when it succeeded and a navigation is
        in flight then, when none is in flight any more.

      An exception of a reader of the list that no island and no {!Catch}
      takes goes to [console.error]; the call goes on. *)
end

module Remote = Remote

module Topic : sig
  (** A kind of live state ({!Live}): a name, the codec of its key and the
      codec of its state. One topic has one state per key. *)

  type ('k, 's) t = ('k, 's) Topic.t

  val declare : name:string -> key:'k Codec.t -> state:'s Codec.t -> ('k, 's) t
  (** The server and the client must declare it with the same name and
      codecs. *)
end

module Live = Live

module Form = Form

module Runtime_form_upload = Upload
(** [make limits]: the file fields of a form, each with its [max_bytes].
    A module alias, so that only the code of a form with a file field
    loads the browser upload code. *)

module Browser = Browser

(** Percent-encoding with the names and rules of the browser, on the server
    and in the browser. *)
module Url : sig
  val encode_uri_component : string -> string option
  (** As [encodeURIComponent]: each UTF-8 byte of the text is written as
      [%XX] with uppercase hex, except [A-Z a-z 0-9 - _ . ! ~ * ' ( )].
      [None] when the text has no UTF-8 form: in the browser, a string with
      a lone surrogate (where [encodeURIComponent] throws [URIError]); on
      the server, bytes that are not valid UTF-8. *)

  val decode_uri_component : string -> string option
  (** As [decodeURIComponent]: each [%XX] becomes its byte, and the bytes
      must be UTF-8. [+] stays [+]. [None] where [decodeURIComponent]
      throws [URIError]: a [%] without two hex digits after it, or bytes
      that are not valid UTF-8 (a truncated sequence, an overlong form, an
      encoded surrogate, a code point above U+10FFFF). *)
end

module Console : sig
  (** Messages for the developer, from code that runs on the server and in
      the browser. In the browser, each function calls the [console] method
      of its name. On the server, it sends the level and the message to the
      [log] of {!Server.val-config} during a server render of a request, and
      to the default sink otherwise ({!Server.set_default_log}). *)

  val log : string -> unit
  (** [console.log]; level [`Info] on the server. *)

  val info : string -> unit
  (** [console.info]; level [`Info] on the server. *)

  val warn : string -> unit
  (** [console.warn]; level [`Warn] on the server. *)

  val error : string -> unit
  (** [console.error]; level [`Error] on the server. *)

  val debug : string -> unit
  (** [console.debug]; level [`Debug] on the server. *)
end

(**/**)

(** {1 Runtime}

    The types and values from here to {!Private} are for the code that
    [yuka.ppx], [[@@deriving codec]], [[@@deriving form]], [[%yuka.css]]
    and [yuka islands] write. They are not part of the API: they are not
    covered by semantic versioning, and any release can change or remove
    them. Do not call them. *)

type runtime_template
(** A compiled element tree: the ppx makes one per lowercase JSX tree, at
    the top of the module. *)

type runtime_entry
(** What the browser knows about an island. The island modules expose it
    as [register]. *)

type runtime_lazy_entry
type 'a runtime_promise
(** A JavaScript promise, as made by a dynamic [import]. *)

type runtime_router
(** The value [router] of the module [yuka/navigation.js]. *)

type 'f runtime_form_decoding

val runtime_attr : string -> string -> 'kind attribute
val runtime_hole_attr : string -> (unit -> string option) -> 'kind attribute
(** {!attr} and {!hole_attr} for names that the ppx proved are not URL
    attributes. They raise [Invalid_argument] on a URL attribute name,
    [srcdoc], or a name that {!attr} refuses (an [on] name too). They do
    not refuse [to], [from], [values] and [by], which are URL names only on
    SVG animation elements: there the client checks the value, or raises
    [Failure] when the app links no URL check. *)

val runtime_attr_checked : string -> string -> 'kind attribute
val runtime_hole_attr_checked : string -> (unit -> string option) -> 'kind attribute
val runtime_call_attr_checked : string -> ('a -> string) -> 'a -> 'kind attribute
(** {!runtime_attr}, {!runtime_hole_attr} and {!runtime_call_attr} without
    the runtime name check, for a literal name that the ppx proved those
    functions accept. *)

val runtime_url_attr : string -> string -> string -> 'kind attribute
val runtime_url_hole_attr : string -> string -> (unit -> string option) -> 'kind attribute
(** [runtime_url_attr tag name value] is {!attr} that knows the element. *)

val runtime_hole : (unit -> 'kind element) -> 'kind element
(** {!hole} for a child expression of a JSX tag. On a server element it
    never runs again: only the browser updates holes. *)

val runtime_text_call : ('a -> string) -> 'a -> 'kind element
val runtime_call_attr : string -> ('a -> string) -> 'a -> 'kind attribute
(** [runtime_text_call f x] is [runtime_hole (fun () -> text (f x))] and
    [runtime_call_attr name f x] is
    [runtime_hole_attr name (fun () -> Some (f x))]: one shared closure for
    a child or attribute that calls a function on a constant. *)

val runtime_template :
  string ->
  html:string ->
  walk:int array ->
  kids:int array ->
  attrs:int array ->
  values:(int * string) array ->
  clones:int ->
  runtime_template
(** [code] is the shape in the form of [Template_build.encode], and the
    other arguments are computed from it at build time, where the ppx also
    checks the fixed attributes and lowers a tree that the HTML parser would
    change. [clones]: bit 1 when the parse of [html] in a [<template>] keeps
    the tree, bit 2 when its parse inside an [<svg>] does; the client clones
    only in such a context and otherwise builds the tree element by element.
    The browser clones [html] as given and the server prints a fixed
    [srcdoc] or [base] [href] as given. The client decodes [code] only to
    hydrate and in a dev build. Part numbers count from 0. *)

val runtime_stylesheet : string -> stylesheet
(** The sheet served at this URL. *)

val runtime_island :
  ?start:start -> ?persist:string -> name:string -> props:Json.t -> (unit -> client element) -> server element
(** A client component placed in a server tree. The server prints its HTML
    and its props. [persist] is the key of [<Yuka.Client persist>]. *)

val runtime_slot : server element option -> client element
(** The children of an island: [Some] content on the server, [None] on the
    client, which keeps the DOM nodes the server printed. *)

val runtime_entry : name:string -> (Json.t -> (unit -> client element, string) result) -> runtime_entry
(** It decodes the props and gives the function that builds the
    component. *)

val runtime_lazy_entry : name:string -> (unit -> runtime_entry runtime_promise) -> runtime_lazy_entry
(** An island whose code is loaded on demand. [load] is called, at most
    once, when the start strategy of an island named [name] fires. If it
    fails, the island keeps its server HTML and the error is logged. *)

val runtime_promise_map : ('a -> 'b) -> 'a runtime_promise -> 'b runtime_promise
(** [then] of a JavaScript promise. *)

val runtime_registry :
  ?lazy_entries:runtime_lazy_entry list ->
  ?navigation:(unit -> runtime_router runtime_promise) ->
  runtime_entry list ->
  Client.registry
(** [navigation] loads the client navigation code with a dynamic [import]
    of [yuka/navigation.js]. Without it, {!render} starts the islands only,
    as with [~navigation:false]. *)

val runtime_form_fields :
  ?uploads:Runtime_form_upload.t ->
  names:('f * string) list ->
  decode:('f runtime_form_decoding -> ('i, 'f Form.errors) result) ->
  encode:('i -> (string * string) list) ->
  unit ->
  ('i, 'f) Form.t

val runtime_form_field : 'f runtime_form_decoding -> 'f -> string -> 'a Form.field_kind -> 'a option
val runtime_form_get : 'a option -> 'a
(** Raises [Invalid_argument] on [None]. *)

val runtime_form_finish : 'f runtime_form_decoding -> (unit -> 'i) -> ('i, 'f Form.errors) result
val runtime_form_put : string -> 'a Form.field_kind -> 'a -> (string * string) list

(** {1 Private}

    For the tests of Yuka. Not covered by semantic versioning: any release
    can change or remove it. *)

module Private : sig
  type env

  type node = private
    | Text of string
    | Element of { tag : string; attrs : attr list; children : node list }
    | Fragment of node list
    | Hole of (unit -> node)
    | Island of {
        name : string;
        props : Json.t;
        render : unit -> node;
        start : start;
        persist : string option;
      }
    | Await : {
        async : 'a Async.t;
        loading : node;
        failed : string -> node;
        render : 'a -> node;
        blocking : [ `Yes | `No | `Timeout of float ];
      }
        -> node
    | Slot of slot
    | Template of { template : template; parts : part array }
    | Each : {
        items : unit -> 'a array;
        key : 'a -> string;
        equal : 'a -> 'a -> bool;
        render : 'a -> node;
        exit : (Web.DOM.element -> unit Async.t) option;
      }
        -> node
    | Catch of {
        children : unit -> node;
        fallback : error:string -> reset:(unit -> unit) -> node;
        client : Obj.t -> node;
      }
    | Provide of {
        add : env -> env;
        children : unit -> node;
        client : Obj.t -> node;
        pending : pending_region option;
      }

  and pending_region = { fallback : node; build : env -> boundary * env * node }

  and boundary = {
    bind : env -> env;
    built : unit -> unit;
    idle : unit -> bool;
    on_idle : (unit -> unit) -> unit;
    on_switch : (unit -> unit) -> unit;
    reveal : unit -> unit;
    mark : unit -> unit -> bool;
  }

  and attr =
    | Static of string * string
    | Dynamic of string * (unit -> string option)
    | Handler of string * (Event.t -> unit)
    | Element_handler of string * (Event.t -> unit)

  and template = runtime_template
  and part = Child of node | Attribute of attr | No_attribute
  and slot

  module Template : sig
    type shape
    type attr

    val text : string -> shape
    (** A fixed text. *)

    val element : string -> attr list -> shape list -> shape
    (** [element tag attrs children]: an HTML element. *)

    val part : int -> shape
    (** The child at this place is part [index], made with {!runtime_child}. *)

    val fixed : string -> string -> attr
    (** [fixed name value]: an attribute with a fixed value, checked by
        {!template}. *)

    val part_attr : int -> attr
    (** The attribute at this place is part [index], made with
        {!runtime_attribute} or {!runtime_attribute_option}. *)

    val make :
      shape ->
      html:string ->
      walk:int array ->
      kids:int array ->
      attrs:int array ->
      values:(int * string) array ->
      template
    (** A template with [html] and the paths given by hand. Nothing is
        checked: the browser puts [html] in the page as given and the server
        prints a fixed [srcdoc] or [base] [href] as given. The client checks
        the parsed [html] against [shape] once. *)
  end

  val template : Template.shape -> template
  (** A template written by hand: checks the tag names and the fixed
      attributes (names, and URLs, [srcdoc] and [base] [href] as {!attr}
      does, with the element known) and computes its HTML and the paths to
      its parts with the code that the ppx runs at build time. Raises
      [Invalid_argument] on a bad tag or attribute name. *)

  val recompile : template -> template
  (** [template (template_shape original)]: the template again, with its HTML and
      paths computed at run time. Tests compare it with what the ppx
      emitted. *)

  val template_plan :
    template -> int array * int array * int array * (int * string) array
  (** The [walk], [kids], [attrs] and [values] given to {!Template.make}. *)

  val parser_changes : svg:bool -> Template.shape -> bool
  (** The build-time nesting check of the ppx: [true] when the HTML parser
      could build another tree from the HTML of the shape, parsed in a
      [<template>] ([svg:false]) or in an [<svg>] in a [<template>]
      ([svg:true]). The ppx lowers such a template with {!val-element}. *)

  val node : 'kind element -> node

  val dev_events :
    state:(unit -> string) -> sleep:(float -> unit Async.t) -> (string -> unit Async.t) -> unit Async.t
  (** The body of [/_yuka/dev] for a state function (tests). *)

  val dev_script : ?base:string -> ?islands:string list -> string -> string
  (** The script that a page gets with [Server.config ~dev:true], for the
      state JSON given and the URLs of the island modules (tests). [base]
      (default [""]) is the base of the config: the script listens on
      [base/_yuka/dev]. *)

  val element : node -> 'kind element

  val hole : (unit -> node) -> node
  (** [Hole compute]. *)

  val owned : (unit -> 'a) -> 'a * (unit -> unit)
  (** Like {!with_owner}, but the new owner belongs to the current owner: it is
      disposed with it. *)

  val with_context : Context.binding list -> (unit -> 'a) -> 'a
  (** Runs the function in a new owner that has the bindings, as
      {!Context.provide_all} gives them. The owner is disposed with the
      current owner. *)

  type pending =
    | Pending_await of {
        id : string;
        subscribe : (unit -> unit) -> unit;
        fill : unit -> string;
        fill_failed : string -> string;
        fill_broken : unit -> string;
        inside_island : bool;
        blocking : [ `Yes | `No | `Timeout of float ];
      }
    | Pending_async of { id : string; async : Json.t Async.t }
    | Pending_answer of { key : string; answer : Json.t Async.t }

  val fill_script : string
  (** The inline script that streaming writes in the head. It defines
      [window.__yukaFill(id)], which also removes the
      [<template data-yuka-failed="ID">] of the fill. At [DOMContentLoaded]
      it puts each such template that is left in place of the [loading]
      content of its [await], and fails each async value that did not come
      with ["broken"]. *)

  val fill_script_with : string option -> string
  (** {!fill_script} with [nonce="N"] for [Some N]. *)

  type session
  (** One server render. Counts ids and collects pending parts. *)

  val template_html : template -> string
  (** The [html] given to [Template.make]: the HTML of a template without
      its parts, elements, fixed attributes and texts as [to_html] prints
      them. A part writes nothing. Two texts with only parts between them get
      [<!---->]. Static [value] on [select] and [textarea] follows the rules
      of [to_html]. *)

  val expand : template -> part array -> node
  (** The tree of a template instance, as {!val-element} would make it. *)

  val session : streaming:bool -> islands_only:bool -> session
  (** With [islands_only], [print] writes hydration markers only inside an
      island. A pending streamed [Await] outside an island still writes
      [<!--[sN-->] and [<!--]-->], which the fill needs. *)

  val print : session -> (unit -> node) -> string
  (** Builds and prints with [server_rendering] true. In a streaming
      session, a pending [Await] is printed as [<!--[sN-->] loading
      [<!--]-->] and recorded as [Pending_await]; [fill] prints the settled
      content later with the same session, and [fill_failed message] prints
      the [failed] element instead (for a timeout). [fill_broken ()] prints
      [failed "broken"] with its links and leaves the session as it was,
      except for its id counters: the client shows it when the stream
      breaks. *)

  val take_pending : session -> pending list
  (** The parts recorded since the last call, in order. *)

  val async_source : (string -> Json.t Async.t) ref
  (** Where [Codec.async] decoding finds the value of a bare reference.
      Default: a failed [Async]. [render ~islands] sets it to read the
      values that the page writes; that reader is installed by the first
      [Codec.async] decoding of a bare reference, and a call before it raises
      [Failure]. *)

  val page_contexts : unit -> bool
  (** [true] once a {!Context} with a codec is made: the code that reads the values of the
      page and follows client navigations is installed. *)

  val render_html : (unit -> node) -> string
  (** Like [to_html], but also builds the tree with [server_rendering] true,
      so effects in component bodies do nothing. *)

  val to_html : node -> string
  (** Prints the tree as HTML with its hydration markers. Holes
      and lists run once. [server_rendering] is true during the call. *)

  val entry_name : runtime_entry -> string
  val entry_decode : runtime_entry -> Json.t -> (unit -> node, string) result

  val slot : slot -> client element
  (** Puts the slot where its content goes. *)

  module Slot : sig
    val make : server element -> slot
    (** A slot with this server content. *)

    val empty : unit -> slot
    (** A slot with no content, as the client decodes it. *)
  end

  val slot_content : slot -> node option
  (** The server element of the slot, if it has one. *)

  val slot_dom : slot -> Obj.t list ref
  (** The DOM nodes the client captured for the slot. Empty at first. *)

  val owner_size : unit -> int
  (** The number of live disposers of the current owner (0 outside an
      owner). For tests. *)

  val has_readers : ('a, _) State.signal -> bool
  (** Whether an effect or a memo reads the State. For tests. *)

  val call_action : (string -> Json.t -> ((Json.t, Status.error) result -> unit) -> unit -> unit) ref
  (** The transport of [Action.call]: it sends the input, calls the function with the
      answer, and gives the function that aborts the request. Default: [Error (Network _)].
      [render ~islands] sets it to the browser transport; that transport is
      installed by the first [Action.call] or island form submit, and a call
      before it raises [Failure]. *)

  val server_rendering : unit -> bool
  (** True during a server render on this domain; then [Effect.after] and
      [Effect.before] do nothing. *)

  val in_browser : bool
  (** True in the browser build. *)

  type platform = {
    target_value : Event.t -> string;
    target_checked : Event.t -> bool;
    key : Event.t -> string;
    meta_key : Event.t -> bool;
    ctrl_key : Event.t -> bool;
    prevent_default : Event.t -> unit;
    on_window : string -> (Event.t -> unit) -> unit -> unit;
    stop_propagation : Event.t -> unit;
    target_tag : Event.t -> string;
    shift_key : Event.t -> bool;
    alt_key : Event.t -> bool;
    client_x : Event.t -> float;
    client_y : Event.t -> float;
    navigate : replace:bool -> keep_scroll:bool -> transition:bool option -> string -> unit;
    refresh : unit -> unit;
    focus : string -> unit;
    scroll_into_view : string -> unit;
  }

  val platform : platform ref
  (** The browser runtime installs its functions here. The default raises
      [Failure]. *)

  val stream :
    ?head:string ->
    ?early:bool ->
    ?import_map:(string * string) list ->
    ?timeout:float ->
    ?title:string ->
    ?styles:string list ->
    ?scripts:string list ->
    ?preload:(string -> string list) ->
    sleep:(float -> unit Async.t) ->
    write:(string -> unit Async.t) ->
    (unit -> server element) ->
    unit Async.t
  (** The streamed document that the request cycle sends, for tests. *)

  val settled :
    ?timeout:float ->
    ?preload:(string -> string list) ->
    ?id_prefix:string ->
    sleep:(float -> unit Async.t) ->
    (unit -> server element) ->
    string Async.t
  (** The settled body that the cycle sends for [Yuka-Navigate], for tests.
      [id_prefix] is the outlet key and [-], as the cycle gives it. *)

  val import_map : url:string -> string list -> (string * string) list

  val set_csrf : session -> (unit -> string option) -> unit
  val reset_live : unit -> unit

  val set_form :
    session -> string * string * (string * string) list * (string option * string) list -> unit
  (** The form state of a failed post: action name, form key, sent fields,
      errors by field name. *)

  val query : string -> (string * string) list
  (** The decoded query pairs of a request target, as the cycle reads them
      ([+] is a space). *)

  val preload_urls :
    manifest:string ->
    base:string ->
    ?metafile:string ->
    ?entry:string ->
    unit ->
    (string -> string list, string) result
  (** The URLs to preload for an island name. Without [metafile]: the
      manifest path under [base]. With [metafile]: the output of the island
      and every output it reaches through static imports, then the outputs
      that [entry] reaches the same way, without [entry] itself. [Error]
      with a message when [manifest] or [metafile] is not valid JSON of
      that shape. *)

  val handle_action :
    name:string -> header:(string -> string option) -> body:string -> (int * string) Async.t

  val render : Client.container -> (unit -> 'k element) -> unit -> unit
  (** [render container app] clears [container], builds the DOM of [app ()] and
      returns a function that stops the effects and handlers of this tree,
      for tests. Browser only. *)

  val hydrate : Client.container -> (unit -> 'k element) -> unit -> unit
  (** [hydrate container app] adopts the server DOM in [container] (written
      with the markers of {!to_html}), attaches handlers and starts holes.
      Where the DOM does not match, it creates the missing nodes. In a dev
      build (see {!render}), each mismatch (a missing node, another tag,
      another text, an extra node) logs one [console.warn] with the island
      name, the expected and the found node, and a short path. Returns a
      function that stops all effects and handlers. Browser only. *)
end

type 'kind runtime_part = private Private.part
(** The value of one part of a {!type-runtime_template}. A private
    abbreviation, so that the array of parts that the ppx writes is built
    as an array of blocks, without the run-time check for floats. *)

val runtime_child : 'kind element -> 'kind runtime_part
val runtime_attribute : 'kind attribute -> 'kind runtime_part
val runtime_attribute_option : 'kind attribute option -> 'kind runtime_part
(** [None] writes no attribute. *)

val runtime_instance : runtime_template -> 'kind runtime_part array -> 'kind element
(** The tree of the template with its parts filled in. It prints and
    hydrates as the same tree made with {!val-element}. *)

(**/**)

module Router : sig
  (** The members that the code generated by [yuka routes] calls.

      The tree in [Routes.ml] is not compiled. It is in its own syntax,
      written with OCaml expressions, that only [yuka routes] reads. The
      names [Router.make], [Router.group], [Router.route], [Router.get],
      [Router.post], [Router.put], [Router.patch], [Router.delete] and
      [Router.redirect] are nodes of
      that syntax, not values of this module, so an editor does not check
      the file; [yuka routes] reports each error with its location in
      [Routes.ml]. The file ends with the tree, [Router.make ... [ nodes ]].
      Items before it ([open], [let], [module], [type]) go as written to the
      top of the server module only, so attachments can be short
      ([~page:home] after [open Pages]); the shared module does not get
      them. A file with items binds the tree as
      [let routes = Router.make ...]. A file with only the tree:
      {[
        Router.make ~not_found:Pages.not_found ~error:Pages.error
          [
            Router.route Home ~path:"/" ~page:Pages.home;
            Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue
              [ Router.route Issue ~path:"/" ~page:Pages.issue ];
            Router.get Feed ~path:"/feed.json" ~handler:Handlers.feed;
            Router.redirect ~path:"/old" ~to_:(Permanent "/");
          ]
      ]}
      Attachments such as [~page], [~layout], [~handler], [~guard],
      [~not_found] and [~error] are value paths of the app; the generated
      code calls them.

      [yuka routes --shared --source Routes.ml] writes the shared [Routes]
      module: the type [t], with one constructor for each page, and [handler],
      with one for each method node; a link function for each named node, named
      as the node in lowercase, that takes each path param as a labelled
      argument, each search field as an optional argument, then
      [?fragment], and [()] ([Routes.issue ~id:"YUK-1" ()] is
      ["/issue/YUK-1"]; [Routes.issue ~id:"YUK-1" ~fragment:"comments" ()]
      is ["/issue/YUK-1#comments"]; [~fragment:""] adds [#] alone; for a [post],
      [put], [patch] or [delete] node, it gives a {!request} and takes no
      [?fragment]); [href], which turns a [Routes.t] (for example from [find])
      into a URL; [find], which reads the pages; [find_any], which reads every
      node; and [current], [replace] and [push] (see [docs/router.md]). A
      node name whose link function is an OCaml keyword or [href], [find], [find_any],
      [current], [replace] or [push] is a build error, and so is a param,
      search field or loader named [fragment]. Then
      [yuka routes --server --shared-module Routes --source Routes.ml] writes the
      server module with [app]. *)

  type meth =
    [ `GET | `HEAD | `POST | `PUT | `PATCH | `DELETE | `OPTIONS | `Other of string ]

  type request = { meth : meth; url : string }
  (** What the link function of a [Router.post], [put], [patch] or [delete]
      node gives: the method of the node and its URL. *)

  (** The result of the generated [Routes.find_any]. *)
  type 'r lookup =
    | Found of 'r  (** A node matches the path and the method. *)
    | Wrong_method of meth list
        (** A node matches the path but not the method. The list holds the
            methods of the path, in file order. [`GET] stands for [`HEAD]
            too. *)
    | Redirect of { location : string; kind : [ `Permanent | `Temporary ] }
        (** A redirect node matches the path. [location] has its params
            substituted and encoded. *)
    | Missing  (** No node matches, or a param does not decode. *)

  (** How a path param or a search field turns into a value and back. A
      custom type is written with its module path, [:tab<Model.tab>] in a
      path or [optional Model.tab] in a search, and uses the value of the
      codec rule: [Issue_id.t] uses [Issue_id.param], and [Model.tab] uses
      [Model.tab_param]. *)
  module Param = Router_param

  (**/**)

  (** For the generated code only. Not covered by semantic versioning: any
      release can change these values. *)

  val encode : string -> string
  (** Percent-encodes one query part or a fragment. Only
      [A-Z a-z 0-9 - . _ ~] stay as they are. *)

  val segment : string -> string
  (** Percent-encodes one path segment that [href] writes. Those of
      {!encode} and [! $ & ' ( ) * + , = : @] stay as they are. RFC 3986 also
      allows [;], but a cookie path cannot hold it. The request cycle
      drops empty segments and browsers resolve dot segments (also written
      [%2E]), so [segment] adds a [~] before a value that is tildes and
      then [""], ["."] or [".."]: [""] gives ["~"], [".."] gives ["~.."]
      and ["~"] gives ["~~"]. {!of_segment} removes it. *)

  val of_segment : string -> string
  (** The inverse of {!segment} on a percent-decoded segment, which [find]
      calls on each [string] and custom path param. *)

  val segments : string list -> string
  (** A catch-all for [href]: ["/"] and {!segment} of each element. Raises
      [Invalid_argument] on [[]], since a catch-all matches one segment or
      more. *)

  val with_query : string -> (string * string) list -> string
  (** [with_query path pairs] is [path], then [?] and the [key=value]
      pairs joined by [&] when [pairs] is not empty. The pairs must be
      encoded already. *)

  val with_fragment : string -> string option -> string
  (** [with_fragment path fragment] is [path], then [#] and {!encode} of
      the fragment when there is one. *)

  val int_param : string -> int option
  (** [Param.decode Param.int], which the generated code calls inline. Use
      {!Param.int}. *)

  val search : (string * string) list -> string -> string list
  (** [search query key] is every value of [key] in the decoded query pairs,
      in order. *)

  (**/**)

  val url : string -> string
  (** [url path] is [path] under the base of the app ([Server.config
      ~base]): ["/demo/lux"] and ["/issues"] give ["/demo/lux/issues"],
      ["/"] gives ["/demo/lux"], ["/?q=a"] gives ["/demo/lux?q=a"]. Without
      a base, and for a string that does not start with one [/] (a full
      URL, [//host], a relative path, [""]), it is the string unchanged. The
      generated [href] and link functions call it, so typed links have the
      base; call it for a path that the app writes by hand, such as
      [/static/logo.svg].

      In the browser, the base is the [<meta name="yuka-base">] of the page,
      which the server writes when the config has a base. On the server, in
      a render, it is the base of the config of the request; elsewhere (a
      loader, a guard, a handler, a module), the base of the last config
      that {!Server.config} made. A process that serves more than one app
      makes the config whose app needs this base last. A link
      made at module initialization, before the config, has no base: make
      links in functions. *)
end

(**/**)

val runtime_route_current :
  (string list -> (string * string) list -> 'r option) -> 'r option State.read
(** [Routes.current]: the route of the page that the framework provides, typed by [find]. *)

val runtime_route_pending :
  (string list -> (string * string) list -> 'r option) -> 'r option State.read
(** [Routes.pending]: the target of {!Browser.navigation}, typed by [find]. *)

val runtime_route_replace : string -> unit
(** [Routes.replace]: a URL of the page shown is written with [history.replaceState] and sets
    the route; another page is a client navigation that replaces the current history entry,
    as [Browser.navigate ~replace:true]. *)

val runtime_route_push : string -> unit
(** [Routes.push]: as {!runtime_route_replace}, with [history.pushState]; another page is
    a client navigation that adds a history entry. *)

(**/**)

val render :
  ?islands:Client.registry ->
  ?navigation:bool ->
  ?transitions:bool ->
  ?on_error:(string -> unit) ->
  ?root:Client.container * (unit -> 'k element) ->
  unit ->
  unit
(** The client start. Give [~islands] for a page that the server rendered,
    [~root] for a tree that only the client builds, or both:

    {[
      let () = Yuka.render ~islands ()
      let () = Yuka.render ~root:(container, app) ()
    ]}

    [yuka.ppx] rewrites a bare [~islands] in a [Yuka.render] call into
    [~islands:Yuka_islands.registry], the islands of the app. After a
    top-level [open Yuka], a bare [render] call is rewritten the same way,
    up to the next top-level [open]. The rewrite does not apply where a
    binding of [islands] is in scope (a [let], a function parameter or a
    [match] or [function] case), or, for the bare [render], where a binding
    of [render] is in scope. Names that an [open] or an [include] brings in
    are not seen.

    [~root:(container, app)] clears [container] and builds the DOM of
    [app ()] in it. {!stop} stops the effects and handlers of this tree;
    the DOM stays. It runs before the islands start. Get [container] with
    {!Client.val-container}.

    With [~islands], it installs the browser runtime and the action
    transport, then hydrates every [yuka-island] element of the document with the entry of the same
    name, following each island's start strategy. Props come from the
    [script] element with the same [data-yuka-props] id. It also watches the
    document, so islands that arrive later (streaming, fills) start when
    their props script is complete. An island that cannot start is logged
    with [console.error] and keeps its server HTML. An island is not started
    twice. An exception that no {!Catch} in the island catches stops the
    island and keeps its DOM as it is; the message
    ["yuka island ID (NAME): ..."] goes to [console.error] and to
    [on_error], for example to send it to an error reporting service. The
    other islands keep working. The action transport sends [POST /_yuka/action/<name>] with the
    input as a JSON body. The response is [{"ok": value}] or
    [{"error": message}].

    When [navigation] is true (default) it also takes over navigation:

    - A left click on an [<a href>] is a client navigation unless: the
      event is already prevented, a modifier key is down, the link has a
      [target] other than [_self], a [download] attribute or a
      [data-yuka-reload] attribute, the URL is on another origin, or the URL
      differs from the current one only by its fragment. A link with a
      [data-yuka-replace] attribute replaces the current history entry, as
      [Browser.navigate ~replace:true]. A link with a [data-yuka-keep-scroll]
      attribute keeps the scroll position, as
      [Browser.navigate ~keep_scroll:true]. A link with
      [data-yuka-transition="off"] shows its page with no view transition,
      as [Browser.navigate ~transition:false]; with another value it runs
      one, as [Browser.navigate ~transition:true]. The clicked link has a
      [data-yuka-pending] attribute until the new page (or the first part
      of a streamed page) is shown, the navigation fails or becomes a full
      page load, or a newer navigation starts.
    - A submit of a [<form>] whose method is [get] (or not set) is a client
      navigation to the action URL with the form fields as query, unless:
      the event is already prevented or does not come from the browser, the
      form has a [target] other than [_self] or a [data-yuka-reload]
      attribute, or the URL is on another origin. The [formmethod],
      [formaction] and [formtarget] attributes and the name and value of the
      submit button count, as in the browser. The form has a
      [data-yuka-pending] attribute as a clicked link has.
    - [popstate] loads the entry's URL without pushing history.
    - {!Browser.navigate} is a client navigation. {!Browser.refresh} is a
      client navigation to the URL shown that keeps the history entry, the
      scroll and the focus.

    A client navigation loads the URL with the header [Yuka-Navigate] set
    to the [data-k] keys of the [<yuka-outlet>] elements of the page, in
    document order, separated by spaces ([-] when there is none). With a
    [Yuka-Outlet: KEY] answer it stops only the islands inside that outlet
    (and aborts their action calls), replaces its content, sets
    [document.title] from [Yuka-Title] (the raw value if it does not
    decode), sets the [<html>] attributes from [Yuka-Html] and the head
    tags with [data-yuka-head] from the [<template data-yuka-head>] of the
    answer (see [Server.page]), and sets [aria-current="page"] on the links outside the outlet
    and outside islands whose [href] is the new path and that have no
    [aria-current], removing it from the others that have [page]; islands
    outside the outlet keep running. If that outlet is not on the page, it
    does [location.assign]. Without [Yuka-Outlet] it stops every island and
    replaces [<body>], [document.title] and the head tags with
    [data-yuka-head] with those of the response and sets the attributes
    of its [<html>]. Then it starts
    the new islands, pushes a history entry (after the page loaded; when
    the new URL without its fragment is the URL shown, it replaces the
    current entry) and scrolls to the fragment or to the top. It then writes the new
    [document.title] (or, when it is empty, the text of the first [h1] of
    the new content) into a visually hidden
    [<div id="yuka-announcer" aria-live="assertive" aria-atomic="true">],
    added to [<body>] when the navigation code starts, and moves the focus,
    without scrolling, to the first element of the new content (the outlet,
    or [<body>]) that takes it: an [[autofocus]] element, the element of
    the fragment, the first [h1], the content, then its elements in
    document order; an element with no [tabindex] that cannot take the focus
    gets [tabindex="-1"]. The focus stays where it is when it is inside the new content
    (an island took it) or in an [input], [textarea], [select] or
    [contenteditable] element. A [popstate] to the page shown changes
    neither. A navigation started while
    another one loads aborts the first. Any 2xx or 4xx/5xx status is shown
    in place. If the request fails, the status is 1xx or 3xx, the response
    is not [text/html] or streamed, its [Yuka-Build] differs from the
    [<meta name="yuka-build">] of the page, or it was redirected to another
    origin, it does [location.assign url].

    A streamed answer ([Yuka-Stream: 1], see {!Server.Adapter.Make}) is
    shown as soon as its first line comes: the page with the [loading]
    content of each pending [await]. The title, history, scroll,
    announcer and focus change then, {!Browser.navigating} becomes
    [false] and {!Browser.navigation} becomes [None]. On Back or Forward, the fills that the navigation cache
    holds are put in place before the scroll to the saved position, and
    the page scrolls to that position again after each later fill, until
    a [wheel], [touchstart], [keydown] or [pointerdown] event or the end
    of the stream. A fragment whose element comes in a later fill is
    scrolled to by the same rule. Each fill that comes later replaces the
    [loading] content of its [await] inside the new content (the outlet, the overlay or
    [<body>]), each async value is added at its end, and the islands of a
    fill start when it comes. An island that holds a pending [await]
    starts after the fill of that [await], so it hydrates the settled
    content, as on a first load. The stream keeps going while a newer
    navigation loads. It stops when a newer answer replaces the content
    that it fills or the element that holds it, and when a newer
    navigation replaces its page before it is shown; then the request of
    a navigation is aborted. A stream that breaks keeps the content that
    came, shows the [failed] view of each [await] that is still pending
    (see {!Await.make}), and starts the islands that it held;
    {!Browser.stream} is then [`Broken]. The navigation cache keeps
    a streamed answer with its fills: a later navigation to it shows the
    fills that came and takes the others as they come, and a stream that
    breaks leaves the cache. So that the cache entry is complete, the
    request of a prefetch, or of a navigation whose answer has
    [max-age] above 0, is read to its end even when no page shows it;
    {!stop} aborts it.

    Prefetch: the [~prefetch] rule of [Routes.ml] sets the level of each
    page route ([`Off], [`Hover], [`Trajectory] (default), [`Visible] or
    [`Idle]), and the page has the highest level of the route tree in
    [<meta name="yuka-prefetch" content="off|hover|visible|idle">] (no meta for
    [`Trajectory]). From [`Hover]: 50 ms after the pointer or the focus enters
    a link that a click would navigate, or at once on [touchstart] or a
    [pointerdown] of the main button with no modifier key, the page is
    loaded with the navigation headers and [Yuka-Prefetch: hover]. The
    guards and loaders of a [GET] page that a prefetch can reach must be
    safe to run for a link the user may never click: no side effects.
    [`Trajectory] also follows the mouse pointer (not touch or pen): the
    link on screen that the pointer moves toward is prefetched before the
    pointer is on it, with [Yuka-Prefetch: trajectory].
    [`Visible] also prefetches every such link when it comes within 200 px
    of the view, with [Yuka-Prefetch: visible].
    [`Idle] also, once the browser is idle after the start, a client
    navigation or an action call that succeeds, puts at most 15 links of
    the page in the queue, in document order, one for each URL, without the
    URLs in the cache or refused below [idle], with [Yuka-Prefetch: idle];
    it needs a [Cache-Control] with a max-age (from [~headers], else
    [~cache]), else the route counts as [`Visible]. A prefetch of a
    static file gets [204] with [Yuka-Prefetch: off]. No idle prefetch starts under [saveData], on a [2g] or
    [slow-2g] connection, or while the document is hidden. When the trigger is above
    the level of the route, the server answers [204] with
    [Yuka-Prefetch: LEVEL]; the browser keeps no answer for any [204], a
    click loads the page, and for the life of the page (until the next
    {!render}) no prefetch above [LEVEL] is sent for that URL. At most 200
    levels are kept; the 201st empties them.
    A visible prefetch is sent with
    [priority: "low"] and only while fewer than 4 prefetches are in flight;
    the others wait, the newest first, and a link that leaves the view
    before its turn is not fetched. An idle prefetch is also low priority
    and starts after every waiting visible link. After an action call that succeeds,
    the links in view are prefetched again. [data-yuka-prefetch="off"] on a link
    and the highest level [`Off] turn it off, and so does [navigator.connection.saveData].
    {!Browser.prefetch} sends a hover prefetch for a URL, by the same rules.
    A navigation to a URL whose prefetch is in flight waits for it.
    When a hover, focus or press prefetch arrives, the browser starts to
    load the island chunks ([<link rel="modulepreload">]) and the
    [data-yuka-css] style sheets that it names, each once per page; a
    trajectory, visible or idle prefetch does this only after such a
    trigger on its link.

    Answers are kept by URL and outlet keys, at most 30, by the
    [Cache-Control] of the answer: with [max-age=N] (and no [no-store] or
    [no-cache]) for N seconds, also for back and forward; otherwise a
    prefetched answer is used once, within 10 s, and a visited page is not
    kept. An action call that succeeds empties the cache, and an answer
    requested before it is not kept. [render ~islands] and {!stop} empty it and
    abort the prefetches nobody waits for; after {!stop} no navigation
    updates the page.

    With [~transitions:true], where [document.startViewTransition] exists,
    the page update runs inside a view transition (a navigation can
    override it with [Browser.navigate ~transition] or a
    [data-yuka-transition] link attribute), and [<html>] has
    [data-yuka-nav="push"], ["back"] or ["forward"] until the last one
    ends. The URL, history and navigation state change before the
    transition starts; an exception in the update is thrown again in a
    task, as an uncaught error. When a newer navigation, [popstate] or
    {!stop} comes before the update runs, the update does nothing: that
    page is not shown, and its history entry loads it again.

    The code that fetches and swaps pages is not in the JavaScript that the
    page loads at start. It is loaded with a dynamic [import] of
    [yuka/navigation.js] on the first click on such a link, [popstate],
    {!Browser.navigate}, or pointer, focus or touch on a link that it would
    prefetch, or the first mouse movement when the highest level is
    [`Trajectory] (at once when it is [`Visible] or [`Idle]). Until it arrives, the click is
    already prevented and the events wait in order. If the load fails, or
    does not finish within 3 s of the first such event, it is logged once
    with [console.error], the waiting navigations do [location.assign], and
    until the next {!render} there is no new attempt: links, [popstate] and
    {!Browser.navigate} load full pages.

    With [~navigation:false] only the islands start, links load full pages
    and the navigation code is never loaded. Calling [render ~islands] again is safe: the listeners are not
    added twice.

    Without [~islands], [~navigation], [~transitions] and
    [~on_error] do nothing. Raises [Invalid_argument] outside the browser, and
    [Invalid_argument] without [~islands] and [~root]. An app that does not
    pass [~islands] contains no island, action or navigation code.

    Dev checks: unless the bundler defines the global [__YUKA_DEV__] as
    [false] (for example esbuild [--define:__YUKA_DEV__=false]), the client
    runs dev checks: hydration mismatch warnings, blocked URL logs, an error
    for a {!State.get} that nothing tracks in a component body, and other
    [console] messages. When [__YUKA_DEV__] is not defined at all, the
    checks are on, so a production bundle must define it. *)

val stop : unit -> unit
(** Stops every tree that {!render} started: each [~root] tree and every
    island. Effects, handlers and document listeners are removed, start strategies that did not fire yet are
    cancelled, and action requests in flight are aborted (their [Async]
    gives [Error (Network "cancelled")], but a query that {!Action.call} tied to an
    owner that [stop] disposes stays [Pending]). It also stops navigation: the [click] and
    [popstate] listeners are removed, a navigation in flight is aborted, and
    {!Browser.navigate} does [location.assign] again. The DOM stays.
    {!render} works again afterwards, for example on a new body. *)

module Server : sig
  (** The server side: the request cycle, actions, forms and live topics.

      Reserved paths. The cycle answers these paths itself, before any
      route, so a [Routes.ml] node or a [public] prefix cannot use them:

      - [/_yuka/action/NAME]: an action call ({!Action}, {!Form}).
      - [/_yuka/csrf]: a fresh CSRF token for the live socket.
      - [/_yuka/css/FILE]: the sheets of [[%yuka.css]] (when [config] has
        [css]).
      - [/_yuka/dev]: the dev events (when [config] has [~dev:true]).
      - [/_yuka/live]: the WebSocket of {!Yuka.Live}.
      - [/_yuka/app/FILE]: the client JavaScript of [assets].

      Any other path under [/_yuka/] is a 404. With [config ~base], each of
      these paths is under the base, as [/demo/lux/_yuka/live]. *)

  val to_string : (unit -> server element) -> string
  (** The tree as HTML. Hydration markers are written only inside an island,
      because the browser hydrates nothing else. The function builds the tree
      with effects off, so component bodies do not run effects.

      Renders on different domains and system threads can run at the same
      time. Renders that interleave as fibers on one system thread, because
      a component suspends its fiber, share state, and each of them raises
      [Failure]. A render inside another on the same thread is allowed. *)

  type request
  (** The request of a loader, a guard, a handler, an action, a form action
      or a live [allow]. The adapter makes one for each HTTP request, so the
      body that one of them reads ({!Request.body}) is the body that the
      others get. *)

  type log_level = [ `Error | `Warn | `Info | `Debug ]
  (** The level of a message to the server log ([log] of {!val-config}). *)

  module Request : sig
    val header : request -> string -> string option
    (** A request header, case-insensitive. For a live [allow], the
        headers of the WebSocket upgrade request. *)

    val session : request -> string option
    (** The session id of the request, from the adapter ([Dream.session_id]
        for Dream). [None] outside a request (an {!Yuka.Action.call} on the
        server that no request runs, for example in a test) and when the
        request has no session (with Dream: no session middleware). *)

    val meth : request -> Router.meth

    val path : request -> string
    (** The request path, without the query. *)

    val target : request -> string
    (** The path and the query as the client sent them, not decoded:
        [/search?q=a%20b]. *)

    val query : request -> (string * string) list
    (** The pairs of the query, in the order of the target. A name can
        occur more than once. Names and values are percent-decoded, and [+]
        is a space. A pair without [=] has the value [""]. *)

    val query_param : request -> string -> string option
    (** The first value of the name in {!query}. *)

    val cookie : request -> string -> string option
    (** The value of a cookie from the [cookie] header, not decoded. Double
        quotes around the value are removed. [None] when the request has no
        cookie of this name. {!Cookie.get} decodes it. *)

    val body : request -> limit:int -> (string, [ `Too_large ]) result Async.t
    (** The request body, read from the client one time only. A later call
        gives the same bytes again; this includes a call in an action, whose
        body the cycle read before. A body longer than [limit] bytes gives
        [Error `Too_large], also when an earlier call with a larger limit
        read it. After a call gave [Error `Too_large], each later call gives
        [Error `Too_large] too, because the read stopped at that limit. *)

    val add_header : request -> string * string -> unit
    (** [add_header request (name, value)] adds a header to the answer of
        the request, from a guard, a loader, an action, a form action or a
        handler. With {!Cookie.set}, it sets a cookie there.

        - The header replaces one of the same name that the rules or the
          handler gave. A [set-cookie] is always added, and a [vary] is
          joined with the [vary] of the answer.
        - An answer with a [set-cookie] from here gets
          [cache-control: private, no-store], unless its [cache-control]
          already has [private] or [no-store].
        - A [cache-control] from here does not replace one with [no-store]
          or [private] that Yuka gave, for example to a page that uses
          live data or to an error page. A shared one ([public] or
          [s-maxage]) on a page that renders a [Live.make] becomes
          [private, no-store].
        - A {!keep} rule does not keep a page whose loader or render calls
          this. A guard runs for each request, so it can call it.
        - After the head of the answer was sent (in the content of a
          streamed [Await]), it logs a warning and adds nothing. A request
          of {!Testing.request} ignores it. *)

    val json :
      ?limit:int ->
      request ->
      'a Codec.t ->
      ('a, [ `Too_large | `Invalid_json of string | `Invalid_value of string ]) result Async.t
    (** The body as JSON, decoded with the codec. Default [limit]:
        1 MiB, the limit of an action body. [`Too_large] as for {!body};
        [`Invalid_json] when the body is not JSON; [`Invalid_value] when
        the codec does not accept the JSON. Each message tells why. *)
  end

  (** Cookies that the server reads and sets. A handler puts the header
      of {!set} or {!drop} in the [headers] of its answer; [set-cookie] may
      repeat. Values are encoded as {!Browser.set_cookie} encodes them, so
      {!get} reads a cookie of the server and a cookie of the browser in
      the same way. For a signed cookie, see [Yuka_server.Signed_cookie]. *)
  module Cookie : sig
    val set :
      ?max_age:int ->
      ?path:string ->
      ?domain:string ->
      ?same_site:[ `Lax | `Strict | `None ] ->
      ?secure:bool ->
      ?http_only:bool ->
      string ->
      string ->
      (string * string, string) result
    (** [set name value] is the header [("set-cookie", ...)] that writes
        the cookie. Each byte of the UTF-8 [value] other than
        [A-Z a-z 0-9 - . _ ~] becomes [%XX]. [max_age] is in seconds;
        without it the cookie ends with the browser session. [path]
        defaults to ["/"], [same_site] to [`Lax], [secure] to [false] and
        [http_only] to [true]. The attributes come in this order: [Path],
        [Domain], [Max-Age], [HttpOnly], [SameSite], [Secure].

        Gives [Error] with a message for: a name that is not a cookie token
        (letters, digits and [! # $ % & ' * + - . ^ _ ` | ~]); a path that
        does not start with ['/'] or holds a [';'] or a control character;
        a domain with a character other than letters, digits, ['-'] and
        ['.']; a value that is not valid UTF-8 (in the browser: a lone
        surrogate); [`None] without [~secure:true]; a name that starts
        with [__Secure-] without [~secure:true]; a name that starts with
        [__Host-] without [~secure:true], with a [path] other than ["/"] or
        with a [domain]. The prefixes are compared without case, as
        browsers do. *)

    val drop : ?path:string -> ?domain:string -> string -> (string * string, string) result
    (** [drop name] is the header that removes the cookie: an empty value
        and [Max-Age=0]. [path] and [domain] must be those of the cookie.
        A name with the [__Secure-] or [__Host-] prefix gets [Secure].
        [Error] as for {!set}. *)

    val get : request -> string -> string option
    (** The value of the cookie, percent-decoded as
        {!Url.decode_uri_component} decodes it. [None] when the request has
        no cookie of this name or its value does not decode. *)
  end

  module Action : sig
    val implement : ('i, 'o, _) Action.t -> (request -> 'i -> 'o Async.t) -> unit
    (** Registers the implementation of a declared action, and makes
        [Action.call] run it directly on the server. Raises
        [Invalid_argument] if the name is already implemented.

        Any page can call any action: [POST /_yuka/action/NAME] runs no
        route guard, and a form post runs the guards of the page it is
        posted to, not of a page that shows the form. So an action checks
        permissions itself, with its [request] (a session, a cookie header).
        On the server, [Action.call] during a render gets the rendered
        request; outside a request it gets a request with no header and no
        session. *)

    val invalidate : request -> ?input:'i -> ('i, _, [ `Query ]) Action.t -> unit
    (** [invalidate request ~input query], in an implementation, says that
        the action changed the answer of [query] for [input]; without
        [~input], for every input. It is the server side of
        {!Remote.invalidate}: the answer of the action names the query
        ([{"ok": output, "invalidate": [[name, input]]}]), and in the
        browser the mounted {!Remote.make} uses of it send the query again,
        one request for each input. The island that calls the action does
        not need to know which queries show the data. It also drops the
        {!keep} pages whose render ran the query, at once, so call it
        after the change is written, and before the [Async] of the
        implementation is done. A query that a loader calls is not seen: use
        {!revalidate} for the pages of that loader. A failed action sends nothing to the browser. *)

    val reject : string -> 'a Async.t
    (** A failed [Async] that refuses the input: the action call answers
        400 [{"error": message}], [Action.call] on the server gives
        [Error (Rejected message)], and a form renders the page again with
        the message as a form error. Any other failure or exception is a 500
        with a generic message ([Error Server] for [Action.call] on the
        server). *)
  end

  module Live : sig
    (** The server side of {!Yuka.Live}. A publish reaches the sockets of
        this node; with a bus ({!use_bus}) it also tells the other server
        nodes, which load the key again for their own sockets. Sessions and
        the secret must be the same on every node and across restarts
        (Dream: [cookie_sessions] or SQL sessions, and [Dream.set_secret]);
        with memory sessions or a random secret, every [hello] after a
        restart, or on another node, is refused and the page needs a
        reload. *)

    type node
    (** The live state of one server node: its subscriptions, sockets,
        [seq] counter, limits and bus. A process has one default node, which
        every function uses when [?node] is not given. *)

    val node :
      ?log:(log_level -> string -> unit) ->
      ?max_sockets:int ->
      ?max_sockets_per_session:int ->
      ?max_kept_states:int ->
      ?max_kept_states_per_session:int ->
      unit ->
      node
    (** A new, empty node, for example for a second handler in one process.
        [log] gets the failures of loaders and of the bus. Without it
        (and for the default node), the node logs to the [log] of the
        config of the last request that a handler served on this node, and
        to the default sink (see {!Server.set_default_log}) before the first request. [max_sockets]
        (default 10,000) and [max_sockets_per_session] (default 16) are the
        most open live sockets on this node and per session; a socket over a
        limit is closed with 1013 before its [hello], and the page tries again
        later. [max_kept_states] (default 10,000) and
        [max_kept_states_per_session] (default 16) are the most server-render
        states the node keeps, in total and per session (see {!implement}). *)

    val implement :
      ?allow:(request -> 'k -> bool) -> ('k, 's) Topic.t -> ('k -> 's Async.t) -> unit
    (** Registers the loader of a topic: the full state of a key, run when
        a key that has no current state gets a subscriber, and by a server
        render. A server render through the request cycle keeps the state it
        loaded on the node for 30 s with no subscriber (each render of the
        key starts the 30 s again), so the first subscribe of the page gets
        no state again; a change of the key ({!changed}, a bus note, a
        restart of the bus) drops such a state. A session keeps at most
        [max_kept_states_per_session] such states, a node at most
        [max_kept_states] (see {!node}). The loaded state of a key is shared by every subscriber
        of the key on the node, so the loader gets no request and must not
        depend on who asks: [allow] decides who may read a key. [allow] (default: always) runs on each subscribe, with the
        WebSocket upgrade request, and on each server render of
        {!Yuka.Live.make}, with the page request; false
        refuses it ([Forbidden]). A loader that fails with {!Action.reject}
        gives [Rejected]; any other failure gives [Server] and a log
        message. Raises [Invalid_argument] when the topic is already
        implemented. *)

    val publish : ?node:node -> ('k, 's) Topic.t -> 'k -> 's -> unit
    (** The new full state of a key, sent to each subscriber of the key on
        the node: as the changes from the state before (a patch, computed
        once per publish) when the subscriber has that state and the patch
        is shorter than half of the last full state that the node encoded
        for the key, else in full. The full state is encoded only when a
        subscriber needs it. With a bus, a
        note tells the other nodes that the key changed. With no bus it
        does nothing when the key has no subscriber. A publish while the loader runs wins over the loaded
        state. [allow] decides at subscribe time: a subscriber gets every
        publish of its key until it unsubscribes, its socket reconnects
        (each connection checks [allow] again), or {!revoke} closes it. *)

    val changed : ?node:node -> ('k, 's) Topic.t -> 'k -> unit
    (** The key changed: the node loads it again with the topic's loader
        for its subscribers, and the bus tells the other nodes, which do
        the same. Use it when the action does not have the new state. *)

    val revoke : ?node:node -> (request -> bool) -> unit
    (** Closes, with code 4401, every live socket of the node whose request
        matches. The page reconnects, and [allow] decides again for each
        key. Call it on logout
        ([revoke (fun request -> Request.session request = Some id)]) and after a
        permission change. It does not go over the bus: with more than one
        node, the app must call it on every node (for example from its own
        message between nodes). *)

    type bus
    (** How server nodes tell each other that a key changed. A note is
        [{"n":NODE,"t":TOPIC,"k":KEY,"p":N}], under 7,900 bytes (Postgres
        [NOTIFY] takes 8,000); a publish whose note would be longer is not
        sent and is logged. The order of notes between nodes does not
        matter. *)

    val bus :
      send:(string -> unit Async.t) ->
      listen:((string -> unit) -> unit Async.t) ->
      on_restart:((unit -> unit) -> unit) ->
      close:(unit -> unit Async.t) ->
      bus
    (** A bus with these functions. [send] sends one short note to every
        node, this one too. [listen] calls its function with each note and
        settles when listening started. [on_restart] calls its function
        after the bus reconnects: notes may have been lost. [close] stops
        the bus and frees its resources. *)

    val close_bus : bus -> unit Async.t
    (** Calls the [close] function of the bus. A node that uses the bus
        hears no more notes, and its notes are not sent (each failure is
        logged). *)

    val use_bus : ?node:node -> name:string -> bus -> unit Async.t
    (** Joins the bus as the node [name] (a name unique to this process,
        such as the host name and the port). For each note from another
        node about a key that has subscribers here, the node runs the
        topic's loader again and sends the result; one load per key at a
        time, and notes that come during a load make one more load after
        it. After [on_restart], every key with subscribers here loads
        again. Raises [Invalid_argument] when the node already has a bus or
        [name] is empty. Settles when the bus listens. Each node must load
        from the same storage. *)

    type memory
    (** A bus inside one process (tests, two nodes in one process). *)

    val memory : unit -> memory

    val memory_bus : memory -> bus
    (** Every node that uses a bus of this memory gets each note at once.
        Closing the bus removes only its own listeners. *)

    type connection
    (** One open WebSocket, text frames. *)

    val connection :
      send:(string -> unit Async.t) ->
      receive:(unit -> string option Async.t) ->
      close:(int -> unit Async.t) ->
      connection
    (** For an adapter's [upgrade]. [receive] gives [None] when the client
        closed the socket. [close code] closes it with this code; the live
        protocol calls it once, when it ends the protocol itself (a limit,
        a failed send or receive, {!revoke}), and never after the client
        closed the socket. *)
  end

  module Form : sig
    val implement :
      ('i, 'o, 'f) Form.action ->
      ?redirect:('o -> string) ->
      (request -> 'i -> ('o, 'f Form.errors) result Async.t) ->
      unit
    (** Registers a form action (see {!Yuka.Form}). It answers the island
        path ([POST /_yuka/action/<name>], JSON) like {!Action.implement},
        with [redirect output] in the answer (checked as for the 303 below: a
        bad one answers 500 [action failed] and is logged), and the form
        post of a page. The request cycle checks the origin (403), runs the
        guards of the page the form is posted to (a refusal answers as for
        [GET] and the function does not run), reads at most 1 MiB of body
        (413), decodes the posted fields, calls the function, and answers
        303 to [redirect output] (default: the page URL) on [Ok output], or renders
        the page again with status 422 and the sent values and errors on
        [Error], a decode error or {!Action.reject}. The form field
        [_yuka_action] names the action, so a post to any [GET] page can run
        any form action: the function checks permissions itself, as for
        {!Action.implement}. [application/x-www-form-urlencoded] and
        [multipart/form-data] posts reach a form action; another type is a
        405. A [multipart/form-data] body (a form with a {!Yuka.Form.file}
        field) can be 1 MiB plus the largest sum of the [max_bytes] of the
        file fields of a registered form; the cycle stops to read at that
        limit (413), and a part that does not parse is a 400. A file over
        its [max_bytes] is a field error (422). The island path also takes
        a [multipart/form-data] post of a form action, with the same limit,
        and answers JSON. The 303, 403 and 413 carry the page's rule headers. A
        [redirect output] that is not a path ([/x], not [//x]) or an [http:] or
        [https:] URL of the request [Host] or of [config ~origins] (the
        island answer too), or that holds a control character (below space,
        or DEL; a browser drops TAB from a URL, so [/\t/x] would go to
        [//x]), gives the 500 page and a log message instead of a 303.
        Raises [Invalid_argument] when the action is not from
        {!Yuka.Form.val-action}. *)
  end

  (** {2 Request cycle}

      The types and functions that a [Routes.ml] and its loaders, guards
      and handlers use. The cycle has no server dependency: a server
      implements {!Adapter.Backend}. *)

  (** Why a guard or a loader stops a request. *)
  type stop =
    | Not_found  (** The not-found page of the route, status 404. *)
    | Forbidden
        (** A plain-text 403 with the root rule headers and
            [cache-control: no-store]. *)
    | Redirect of { location : string; kind : [ `See_other | `Temporary | `Permanent ] }
        (** A redirect on this site: 303, 307 or 308, no body. [location]
            must be a path ([/x], not [//x]) or an [http:] or [https:] URL
            of the request [Host] or of [config ~origins], without a control
            character; otherwise the request gets the 500 page and a log
            message. So a [?next=] value from the request cannot send the
            user to another site. *)
    | Redirect_off_site of { location : string; kind : [ `See_other | `Temporary | `Permanent ] }
        (** A redirect to any location without a control character, for
            example to another site's login page. Do not give it a value
            from the request. *)
    | Fail of string
        (** The error page, status 500. The message goes to [log],
            never to the page. *)

  (** The head tags of a page that Yuka owns: title, description, robots,
      canonical, alternates, Open Graph, Twitter and JSON-LD. A page gives
      one with [page ~head]; a [~head] attachment of [Router.make] or
      [Router.group] in [Routes.ml] gives the defaults of the routes below
      it. *)
  module Head : sig
    type t

    val make :
      ?title:string ->
      ?description:string ->
      ?canonical:string ->
      ?robots:string ->
      ?og:(string * string) list ->
      ?twitter:(string * string) list ->
      ?alternates:(string * string) list ->
      ?json_ld:Json.t list ->
      unit ->
      t
    (** Each value is escaped when it is printed. In this order:
        - [description], [robots]: [<meta name="description" content="...">].
        - [canonical]: [<link rel="canonical" href="...">].
        - [alternates]: [(hreflang, href)] pairs,
          [<link rel="alternate" hreflang="..." href="...">].
        - [og]: [("title", "Post")] gives
          [<meta property="og:title" content="Post">].
        - [twitter]: [("card", "summary")] gives
          [<meta name="twitter:card" content="summary">].
        - [json_ld]: one [<script type="application/ld+json">] for each
          value, with [<] written as [\u003c].

        Each tag has the attribute [data-yuka-head]. [title] is the
        [<title>].

        A head below replaces the one above it, from the root to the
        page: [title], [description], [canonical] and [robots] replace the
        value above when they are given. In [og], [twitter] and
        [alternates], a name replaces all the pairs of that name above; a
        name repeated in one list is kept (two [og:image]). [json_ld] adds
        to the values above. *)
  end

  type page
  (** What a page function returns: its head, the [<html>] attributes
      and the body. *)

  val page :
    ?title:string ->
    ?lang:string ->
    ?html_attributes:(string * string) list ->
    ?head:Head.t ->
    (unit -> server element) ->
    page
  (** [page ~title body]. The cycle calls [body] when it renders, for
      [HEAD] too (to send the length of the [GET] answer). [title]
      replaces the title of [head]. The tags of [head], merged with the
      [~head] attachments of the route (see {!Head.make}), come after
      [<meta name="viewport" content="width=device-width, initial-scale=1">],
      which every document has, and after the [head] of {!config}.

      A client navigation replaces the tags with [data-yuka-head] in
      [<head>] with those of the new page: from the new document, or, for
      an outlet answer, from a [<template data-yuka-head>] at the start of
      the answer. An overlay answer does not change them.

      [lang] and [html_attributes] are the attributes of [<html>], in this
      order: [page ~lang:"es" ~html_attributes:[ ("class", "dark") ]]
      prints [<html lang="es" class="dark">]. The values are escaped. An
      attribute name that is not valid raises [Invalid_argument], and the
      page is the error page. A client navigation sets these attributes on
      the [<html>] of the page, from the new document or, for an outlet
      answer, from the header [Yuka-Html]. It does not remove an attribute
      that the new page does not give: give the same names on each page. *)

  type cache
  (** The [cache-control] value of a route rule. In [Routes.ml], the
      [~cache] value is read with [Yuka.Server] opened:
      [~cache:(public ~max_age:60 ())]. *)

  val no_store : cache
  (** [no-store] *)

  val no_cache : cache
  (** [no-cache]: a cache must ask the server before it uses a copy. *)

  val private_cache : max_age:int -> cache
  (** [private, max-age=N] *)

  val public : ?s_max_age:int -> max_age:int -> unit -> cache
  (** [public, max-age=N], and [, s-maxage=M] when given. *)

  val keep : ?max_age:int -> cache -> cache
  (** [keep c] sends the [cache-control] of [c] and also keeps the rendered
      page in the server process: [~cache:(keep no_cache)]. The first [GET]
      or [HEAD] of a path and query renders the page, settled, and keeps the
      answer; the next ones get it: their guards run, the loaders and the
      page do not. The [Yuka-Navigate] and [Yuka-Overlay] headers and the
      build are part of the key. On a [Router.get] handler, it is [c].

      With [~max_age], an answer older than that many seconds is still sent,
      and the cycle renders the page again in the background for the next
      requests: [~cache:(keep ~max_age:60 no_cache)]. It does so at most
      once each [max_age] seconds for an answer, after the old answer is
      sent. When that render fails or is not a 200, the old answer stays.
      When it is a 200 that cannot be kept (it reads the request or is
      larger than [config ~keep_bytes]), the old answer is dropped. Without
      it, an answer has no age limit.

      An answer is dropped by {!revalidate} of its path, and by
      {!Action.invalidate} of a query that its render ran. It is kept only
      when it is a 200 and is the same for every user: the cycle does not
      keep an answer whose loaders or page read a header, a cookie or the
      session with {!Request}, or render a {!Yuka.Live.make} (it logs one
      [`Warn] for the path), or log an [`Error], or reach [config ~timeout].
      The guards are not checked: a guard can read the session to refuse the
      page. The request of the server that an adapter gives (as
      [Yuka_server.request]) is not seen either: do not use it in a kept
      page. With [config ~csp], each answer gets its own nonce. Nothing is
      kept with [config ~dev] or in a prerender.

      A process keeps at most [config ~keep_bytes], and drops the oldest
      answers first. Each config has its own answers. On many servers, each
      process renders the page once, and a drop reaches only the process
      that runs it. *)

  val revalidate : string -> unit
  (** [revalidate url] drops the {!keep} answers of the path of [url], for
      every query: [revalidate (Routes.href (Product { id }))]. The next
      request renders the page again. An answer whose render started before
      the call is not kept. *)

  type body =
    | String of string
    | Stream of ((string -> unit Async.t) -> unit Async.t)
        (** The adapter calls the function with its write function and ends
            the response when the result settles. *)
    | Fixed of { length : int; write : (string -> int -> int -> unit) -> unit }
        (** A body of exactly [length] bytes, sent with [content-length] and
            held in a pooled buffer: the cycle answers a settled page with it.
            The adapter calls [write] once with a sink that copies [len] bytes
            of the string from [off] before it returns; the buffer goes back
            to the pool when [write] returns, so the string must not be kept.
            An adapter that needs one string uses {!fixed_to_string}. *)

  val fixed_to_string : length:int -> ((string -> int -> int -> unit) -> unit) -> string
  (** [fixed_to_string ~length write]: the bytes of a [Fixed] body as one
      string. It calls [write]. *)

  type response = private { status : int; headers : (string * string) list; body : body }
  (** A handler's answer. A header name may repeat (two [set-cookie]). A
      header name or value with CR, LF or NUL makes the cycle answer a
      plain 500 instead, with a log message. *)

  val response : ?status:int -> ?headers:(string * string) list -> body -> response Async.t
  (** Default status: 200; default headers: none. [response (Stream producer)]
      streams. *)

  val text : ?status:int -> ?headers:(string * string) list -> string -> response Async.t
  (** A [text/plain; charset=utf-8] response. Default status: 200. A
      [content-type] in [headers] replaces the default one. *)

  val html : ?status:int -> ?headers:(string * string) list -> string -> response Async.t
  (** Like {!text}, with [text/html; charset=utf-8]. *)

  val json : ?status:int -> ?headers:(string * string) list -> 'a Codec.t -> 'a -> response Async.t
  (** [json codec value]: the value encoded with the codec. Like {!text},
      with [application/json]. *)

  val see_other : string -> response Async.t
  (** 303 to the location, no body. *)

  type app
  (** The routes of an app, from the code generated by [yuka routes
      --server]. The generated code passes the {!type-request} to each
      loader, guard and handler. *)

  type assets
  (** Where the client JavaScript is. The cycle serves it under
      [/_yuka/app/]. *)

  val modules :
    dir:string ->
    entry:string ->
    manifest:string ->
    packages:string list ->
    digest:string ->
    (assets, string) result
  (** The Melange module tree. [dir] is the emit directory, [entry] the path
      of the entry module in it (served as [/_yuka/app/<entry>]), [manifest]
      the JSON text that [yuka islands --manifest] prints (paths relative to
      the directory of [entry]), and [packages] the npm packages under
      [dir/node_modules] for the import map. [digest] stands for the content
      of the files (for example {!tree_digest} of [dir]): it goes into
      the build id, so new JavaScript gives a new build id. Files get
      [cache-control: no-cache]. [Error] with a message when [manifest] is
      not a JSON object of strings. *)

  val tree_digest : string -> string
  (** A digest of the paths and contents of every file under a directory
      (symbolic links followed), for the [digest] of {!modules}. Compute it
      once at start. *)

  val bundle :
    dir:string -> entry:string -> manifest:string -> metafile:string -> (assets, string) result
  (** An esbuild bundle. [metafile] is the text of the JSON report that
      esbuild writes with [--metafile=FILE]: the server reads the hashed
      name of each output and its static imports from it. [dir] is the directory esbuild ran in, so that the
      [outputs] keys of the [metafile] JSON text are paths in it; [entry] is
      the path of the entry output. Outputs other than [entry] get
      [public, max-age=31536000, immutable]; other files get {!no_cache}. [Error] with a message
      when [manifest] or [metafile] is not valid JSON of that shape. *)

  type event =
    | Route of { request : request; seconds : float }
        (** The router found what the path matches (a route, a redirect, a
            miss). *)
    | Guards of { request : request; seconds : float; passed : bool }
        (** All guards of a route, when it has one or more. [passed] is
            false when a guard stopped the request or failed. *)
    | Loaders of { request : request; seconds : float; ok : bool }
        (** All loaders of a page, which run at the same time, and the
            plan of the page. [ok] is false when a loader stopped the
            request or failed. *)
    | Action of { request : request; name : string; seconds : float; status : int }
        (** An action call ([/_yuka/action/<name>]) or a form post. [status]:
            the status of the action answer; for a form post, 303 when it
            saved, 422 when it refused the values, 500 when it failed. *)
    | Render_start of { request : request }
        (** A page render starts: the page, a 404 page or a 500 page. *)
    | Render_end of { request : request; status : int; seconds : float; ok : bool }
        (** The answer of the render is ready to send: the shell of a
            streamed page, or the full text. [ok] is false when the render
            failed (then an error page renders). *)
    | Stream_end of { request : request; seconds : float; ok : bool }
        (** The last write of a streamed page, [seconds] after
            [Render_start]. [ok] is false when a fill failed or a write
            failed. Only a streamed page has it. *)
    | Live_connect of { request : request; sockets : int }
        (** The node accepted a live socket. [sockets]: the open sockets
            of the node, this one included. *)
    | Publish of { topic : string }
        (** {!Live.publish} or {!Live.changed} on a node that a handler
            with [on_event] used. It has no request. *)
  (** The steps of the request cycle, for [on_event] of {!val-config}.
      [seconds] is the duration of the step (wall clock). The events of a
      request have the same [request] value (compare with [==]): use it
      to group them, and {!Request.header} to read a trace header. *)

  type config

  val bots : string list
  (** The default [bots] of {!config}:
      [["bot"; "crawl"; "spider"; "slurp"; "facebookexternalhit"; "whatsapp"]]. *)

  type font

  val font :
    ?weight:string ->
    ?style:[ `Normal | `Italic ] ->
    ?display:[ `Optional | `Swap ] ->
    ?preload:bool ->
    family:string ->
    string ->
    font
  (** [font ~family:"Inter" ~weight:"100 900" Images.inter] is a WOFF2 file
      for [config ~fonts], which puts its [@font-face] rule and its preload
      in the head of each page. The last argument is its URL, as
      [yuka assets] writes it.

      [weight] (default ["400"]) is one weight, or the range of a variable
      font. With [display] [`Optional] (the default), the browser shows the
      fallback font when the file does not arrive in about 0.1 seconds, and
      uses the file from the next page, so the text does not move. [`Swap]
      changes the font when the file arrives, and the text can move. Give
      [~preload:false] for a file that few pages use.

      Raises [Invalid_argument] when [family], [weight] or the URL has a
      character that is not expected there. *)

  val config :
    ?base:string ->
    ?assets:assets ->
    ?public:(string * string) list ->
    ?prerendered:string ->
    ?styles:string list ->
    ?css:(string * string) list ->
    ?images:string ->
    ?fonts:font list ->
    ?head:string ->
    ?timeout:float ->
    ?bots:string list ->
    ?dev:bool ->
    ?origins:string list ->
    ?log:(log_level -> string -> unit) ->
    ?csp:[ `Nonce | `Hash ] ->
    ?before:(request -> response option Async.t) ->
    ?on_event:(event -> unit) ->
    ?keep_bytes:int ->
    unit ->
    config
  (** [base] (default [""]: none) serves the app under a path prefix, as
      ["/demo/lux"], for a proxy that forwards that prefix to the app
      unchanged. It starts with [/] and has no trailing [/]; its segments
      are not empty, [.] or [..] (also when percent-decoded); it holds only
      the characters [A-Z a-z 0-9 - . _ ~ % ! $ & ' , ; = @], so no [?],
      [#], or character that a URL pattern of the speculation rules reads
      ([( ) * + : { }]). Another value raises [Invalid_argument] with the value.
      With a base:
      - The cycle answers only requests under it: a path that is not the
        base or under [base/] (["/demo/luxe"]) gets the not-found page,
        404. [base/] is a 308 to [base]. The base is removed first, so
        routes, [public] prefixes, the reserved paths and
        {!Request.path} and {!Request.target} use the path without it.
      - What the cycle writes has the base: the client script, the import
        map and the [modulepreload] links, the [[%yuka.css]] links, the
        locations of a [Router.redirect], of a trailing-slash 308 and of a
        form that saved without [?redirect], the dev script, the
        speculation rules, and the [aria-current] check. Every page gets
        [<meta name="yuka-base" content="BASE">]; the browser reads it for
        the action, CSRF and live socket URLs, {!Router.url}, the route of
        [Routes.current], and client navigation and prefetch, which take
        only URLs under the base: another link, GET form, {!Browser.navigate}
        or redirect is a full page load, and {!Browser.prefetch} of it
        does nothing.
      - Typed links ([Routes.issue ~id ()]) call {!Router.url}. A URL that
        the app writes itself is used as written: a location of a guard,
        a loader, a [?redirect] or {!see_other}, the [styles] and [head]
        strings, a cookie path. Use typed links or {!Router.url} there.

      [public] maps URL prefixes to directories ([("/static", "static")]).
      A prefix with no segment (["/"]) raises [Invalid_argument]: files
      under a prefix are never routed, so it would hide every route.
      [prerendered] is the directory that a prerender wrote: a [GET] or
      [HEAD] of a page whose rules say [prerender], without a query and
      without [Yuka-Navigate], is answered with its file there when the file
      exists ({!Prerender.file}), after the guards and instead of the
      loaders. [styles] are stylesheet URLs, [fonts] are fonts (see {!font})
      and [head] raw HTML for the head of every page. [css] lists the sheets of [[%yuka.css]], as file name
      and text; the generator [yuka css] writes it ([Yuka_css.sheets]). The
      cycle serves each at [/_yuka/css/FILE] with [public, max-age=31536000, immutable] (the name
      has a hash of the text); another path under [/_yuka/css/] is a 404
      with [no-store]. [images] is the directory that [yuka assets --out]
      wrote: the cycle serves its files at [/_yuka/img/FILE] with
      {!immutable} (each name has a hash of the content); another path
      under [/_yuka/img/] is a 404 with [no-store]. [timeout] (default 10
      seconds) bounds a streamed render.

      [bots] (default {!bots}) lists parts of a [User-Agent], compared
      without case. A full page for a request whose [User-Agent] contains
      one of them is not streamed: the cycle waits until each [Await] is
      filled or [timeout] ends, and sends the settled document in one
      string, without the fill script and without fallbacks. A crawler
      that does not run JavaScript thus reads the values. A full page whose
      [Cache-Control] lets a shared cache keep it ([public] or [s-maxage])
      is also settled for every request: a shared cache keeps the same
      document for a bot and for a person, and the page needs no
      [Vary: User-Agent]. Other pages stream. With [~bots:[]], only those
      shared-cache pages are settled.

      [dev] (default false) is for [yuka dev] only: the cycle answers
      [GET /_yuka/dev] with Server-Sent Events of the state file named by
      the environment variable [YUKA_DEV_FILE], full pages get the dev
      script in their head (it reloads the page, or swaps its markup after a
      server-only build), a 500 page shows the error message in place of the
      [~error] page of the app, and [prerendered] is not used. Never set it in
      production: [/_yuka/dev] streams that file. A prerender turns it off
      ({!Prerender.config}).

      [origins] lists the origins that an action, a form post, a
      [Router.post], [Router.put], [Router.patch] or [Router.delete] node,
      [/_yuka/csrf] and the live socket accept, as
      [scheme://host[:port]] (["https://app.example"]), compared without
      case. Without it, the [Origin] header must have the authority of the
      [Host] header; behind a proxy that rewrites [Host], give [origins].
      Either way, a request without [Origin] passes only when
      [Sec-Fetch-Site] is [same-origin], so a request with neither header
      (an old browser, a client that is not a browser) is refused.

      [log] gets what the client must not see, as [`Error] (an action that
      failed, a failed render, a failed async value, a refused redirect or
      header) or [`Warn], and the {!Yuka.Console} calls of a server render
      of a request. Without it, the adapter may give its own log
      ({!Adapter.default_log}); else messages go to the default sink: one
      line on stderr, [yuka: LEVEL MESSAGE], without [`Debug].

      [keep_bytes] (default 64 MiB) bounds the pages that {!keep} rules keep
      in the process.

      [csp] (default none): with [`Nonce], each full page that the cycle
      renders gets a new random nonce, and the header
      [Content-Security-Policy: script-src 'nonce-N' 'strict-dynamic';
      object-src 'none'; base-uri 'none']. Each script that Yuka prints in
      the page has [nonce="N"]: the module scripts, the import map, the
      streamed fills, the speculation rules, the dev script, a JavaScript
      [<script>], import map or speculation rules of the page tree, and each
      [<script] start tag in [head]. JSON scripts do not get it. A
      navigation answer has no nonce and no header: the client does not run
      the scripts of an answer. A prerendered file and a prerender do not
      get a nonce ({!Prerender.config}).

      With [`Hash], the cycle does the same as with [`Nonce], and a
      prerender writes the policy into each page that it renders: a
      [<meta http-equiv="Content-Security-Policy">] after the viewport
      meta, with ['sha256-H'] of the text of each inline JavaScript
      [<script>], import map and speculation rules of the page in place of
      the nonce. The module script of the page is an inline script that
      adds it, so ['strict-dynamic'] lets it load. A prerendered file does
      not change from one request to the next, so a cache can keep it.

      [before] runs first for each request under [base]: pages, handlers,
      actions, files and the live socket. [Some response] is the answer,
      and nothing else runs: a maintenance page, a rate limit, a sign-in
      redirect for the whole app. [None] lets the cycle answer, with the
      headers that [before] gave to {!Request.add_header}; the answer that
      opens the live socket does not carry them, and a warning says so.
      When it fails,
      the answer is a plain 500. A prerender does not run it. For a check
      of some routes, use [~guard].

      [on_event] gets each {!type-event} of a request, in order, when the
      step ends ([Render_start] when it starts). It runs on the request
      path: keep it short, and send the events elsewhere to do slow work.
      When it raises, the cycle sends the exception to [log] as [`Error]
      and the request continues. Without [on_event] and without [dev],
      the cycle does not read the clock and makes no event.

      With [dev], each answer has a [server-timing] header with the
      durations in milliseconds of the steps before the answer: [route],
      [guard], [loader], [action] and [render]. Browser developer tools
      show it. *)

  val set_default_log : (log_level -> string -> unit) -> unit
  (** Replaces the default sink: where messages go outside a request (a
      render without the cycle, an [Action.call] on the server outside a
      render, a {!Yuka.Console} call outside a render), and the log of a
      config without [log] and of a {!Live.node} without [log]. Default:
      one line on stderr, [yuka: LEVEL MESSAGE], without [`Debug]. *)

  (** {2 Adapters} *)

  module Adapter : sig
    (** What a server provides to run the cycle. *)
    module type Backend = sig
      type request

      type reply
      (** The response type of the server. *)

      val meth : request -> Router.meth

      val target : request -> string
      (** The path and query, as sent. *)

      val header : request -> string -> string option
      (** Case-insensitive. *)

      val body : request -> limit:int -> string option Async.t
      (** The request body, or [None] when it is longer than [limit] bytes.
          Give [None] with no read when a [Content-Length] is over [limit];
          else stop reading past [limit + 1] bytes. With [None], close the
          request body so the server drops the rest. *)

      val session : request -> string option
      (** The session id of the request (Dream: [Dream.session_id]), or
          [None] when the request has no session (Dream: no session
          middleware). Called only by {!Request.session}, and by the live
          socket, which refuses a request with [None] and counts the sockets
          of a session. Must not raise. *)

      val csrf_token : request -> string option
      (** A CSRF token bound to the session of the request (Dream:
          [Dream.csrf_token]), or [None] when the request has no session. It
          is written in a page only when the page has a {!Yuka.Live.make}
          ([None] writes the error [Forbidden] in its place and logs one
          line: the uses of the page get [Forbidden] and the client opens
          no socket), answers
          [GET /_yuka/csrf], and renews the token of the live socket ([None]
          leaves out the [csrf] field). Must not raise. *)

      val verify_csrf : request -> string -> bool Async.t
      (** Whether a token from {!csrf_token} is valid for the session of
          the request (Dream: [Dream.verify_csrf_token]). The live socket
          checks the token of its [hello] with it. *)

      val respond : response -> reply Async.t
      (** Sends the status, the headers (in order, a repeated name once per
          value) and the body; a [Stream] body is written as it comes. *)

      val file :
        request -> root:string -> path:string -> headers:(string * string) list -> reply Async.t
      (** Sends the file [root/path] with [headers], or 404 with
          [cache-control: no-store] when it does not exist. [path] has no
          empty, [.] or [..] segment. *)

      val exists : root:string -> path:string -> bool
      (** Whether the file [root/path] exists. The cycle asks it for a
          prerendered page and to answer [HEAD] on a file without sending
          the file. *)

      val upgrade : request -> (Live.connection -> unit Async.t) -> reply Async.t
      (** Answers 101 and runs the function on the open WebSocket. The
          function closes the socket when it ends the protocol; when the
          client closed it, nothing closes it again. *)

      val sleep : float -> unit Async.t
      (** Resolves after this many seconds. The cycle uses it for [timeout]
          and the live socket for its timeouts. *)
    end

    (** A request handler for the server of [Backend]. *)
    module Make (Backend : Backend) : sig
      val handler : ?node:Live.node -> config -> app -> Backend.request -> Backend.reply Async.t
      (** Answers one request. [node] (default: the process node) is the
          live node of the sockets of [/_yuka/live] and of the server render
          of {!Yuka.Live.make}; a second handler in one process with its own
          {!Live.type-node} is a second node. Steps, in this order:

          + A reserved path (see {!Server}): [/_yuka/action/<name>], the
            action call ([POST] with a JSON body; answers as described for
            {!Action.reject}), else 405. From the headers first: the origin
            (403, see [config ~origins]), the action name (404) and the
            content type (415); then at most 1 MiB of body (413). The
            answers have the root rule headers.
            [/_yuka/csrf]: for [GET] and [HEAD] with the same origin rule,
            [{"csrf":TOKEN}] from {!Backend.csrf_token} with [no-store] (the live
            client renews an expired token with it); 403 for another
            origin, 405 for another method, and a 500 with a log message
            when {!Backend.csrf_token} gives [None] (no session middleware). [/_yuka/live]: for [GET] with
            the same origin rule and [Upgrade: websocket], [Backend.upgrade] with
            the live protocol; 403 for another origin, 426 without the
            upgrade header, 405 for another method, and a 500 with a log
            message when {!Backend.session} gives [None] (no session middleware). [/_yuka/app/<file>]: the
            file of [assets] for [GET] and [HEAD], else 405; a [.] or [..]
            segment, or no [assets], gives a plain 404 with [no-store]. A
            path under a [public] prefix: the file of its directory, by the
            same rules. These paths are never routed.
          + A path with a trailing slash or an empty segment: 308 to the
            path without them, query kept.
          + [find] with the percent-decoded segments and the query pairs.
          + [Redirect]: 308 (permanent) or 307, query kept.
          + [Missing]: the not-found page, 404. [Wrong_method]: 405 with
            [allow] (the methods, [HEAD] after [GET], then [OPTIONS]); for
            [OPTIONS], 204 with the same [allow].
          + A [Router.post], [Router.put], [Router.patch] or
            [Router.delete] node: 403 when the origin check fails, before
            the guards, unless the node has [~cross_origin:true].
          + Guards, one after another. A {!type-stop} skips the rest.
          + A handler: its response, after the rule headers (a header name
            of the handler replaces that name of the rules) and the rule
            [cache-control] unless it set one. [HEAD]: no body.
          + A page: the prerendered file when [config] has [prerendered]
            and it applies; else the loaders, then status 200 with the rule
            headers, [content-type], [vary: Yuka-Navigate] and the rule
            [cache-control]. When the shell of the page rendered a
            {!Yuka.Live.make} (its state passed [allow] for this request) and
            that [cache-control] is shared ([public] or [s-maxage]), the
            answer has [cache-control: private, no-store] instead, and the
            first such answer for a path logs a message. A [Live.make] that
            renders only in a streamed fill comes after the headers and is
            not covered: give such a route a private cache.
          + The document, streamed. Each layer's children are inside
            [<yuka-outlet data-k="KEY" style="display:contents">]. The
            entry module script is written once, before the first island,
            and the fill script only when the shell has a pending [await],
            so a page without islands or pending [await] loads no
            JavaScript. An [<a>] whose [href] is the request path gets
            [aria-current="page"], except inside an island, whose markup
            must match the client render.
          + With a [Yuka-Navigate] header (the outlet keys of the page):
            let [shared] be the length of the common prefix of the sent keys and
            the layer keys of the page (or of the fallback, for a 404 or
            500). [shared = 0]: the document. [shared >= 1]:
            only what goes inside outlet [shared], with the headers
            [Yuka-Outlet] (its key) and [Yuka-Title] (percent-encoded);
            island, await and async ids get the prefix [KEY-]. Both have
            [Yuka-Build] ({!build_id}). The server waits 100 ms for every
            [await] and async value to settle. When they do, the answer is
            settled, in one string, as above. When they do not, the answer
            is streamed, with [Yuka-Stream: 1] and [content-type:
            application/x-ndjson; charset=utf-8], one JSON value on each
            line: first a string, the answer with the [loading] content of
            each pending [await] (in [<!--[ID-->] ... [<!--]-->] markers)
            and the fills and values that settled in time; then
            [["ID","HTML"]] for each fill when it settles, and [["","HTML"]]
            for HTML to add at the end (an async value, an answer, a
            stylesheet or module link); then [[]] when everything has
            settled. A failure after the first line goes to [log] and ends
            the stream without [[]].
          + With [Yuka-Overlay: 1] as well, a route with an overlay page
            and [shared >= 1]: the overlay page, rendered inside the layers
            and cut out of the innermost outlet, with the headers
            [Yuka-Layer: overlay] and [Yuka-Title]; ids get the prefix
            [overlay-]. It is settled or streamed as above. Page answers have [vary: Yuka-Navigate,
            Yuka-Prefetch, Yuka-Overlay].

          A 404 or 500 page has the root [headers] and [no-store]. A
          failure before the response is returned (shell, or a fill that
          already failed) gives the 500 page. After it the status is sent:
          the failure goes to [log], nothing more is written (no
          [</body></html>]), and the [Stream] function's [Async] succeeds
          once the writes already started have finished, so the adapter
          ends the response normally. When the error page itself fails, the
          answer is a plain-text 500. Every answer to [HEAD] has an empty
          body. A [HEAD] on a page renders it as for [GET]: when the [GET]
          answer is one string or [Fixed], [HEAD] has its [content-length]; when [GET]
          streams, so does [HEAD], with no body. For a file, the cycle
          answers 200 with the headers it knows (no [content-type] for a
          client or public file) when [exists] says so, else the plain 404.

          A [Router.post], [Router.put], [Router.patch] or [Router.delete]
          node always sends [cache-control: no-store]; a handler
          response that is not 2xx gets [no-store] unless it set
          [cache-control]. [vary] values are joined. A path with a literal
          backslash is the 404 page. An answer with a header name or value
          that holds CR, LF or NUL becomes a plain 500 and a log message. *)

      val backend_request : request -> Backend.request option
      (** The request of the server, for a {!type-request} that {!handler}
          of this module made. [None] for any other request: one from
          another adapter, from another application of [Make], or from
          {!Testing.request}. An adapter gives it to app code that needs its
          server, as [Yuka_dream.request]. *)
    end

    val default_log : (log_level -> string -> unit) -> config -> config
    (** [default_log sink config] is [config] with [log] set to [sink]
        when [config] has no [log], else [config]. An adapter calls it to
        send messages to the log of its server ([Yuka_dream.handler] uses
        [Dream.sub_log "yuka"]). *)

    val log : config -> log_level -> string -> unit
    (** [log config] is the log of [config]: its [log], else the default
        sink ({!set_default_log}). An adapter sends its own messages there,
        so they go where the messages of the cycle go. *)

    val default_sink : log_level -> string -> unit
    (** The default sink ({!set_default_log}), for a message of an adapter
        that has no config at hand. Unlike {!log}, it needs no config, so
        it does not make one (making a config sets the base of
        {!Router.url}). *)

    val build_id : config -> app -> string
    (** The build id: a digest of the route tree and, with [assets], of the
        entry, the manifest and the packages or the metafile. Every full
        document has [<meta name="yuka-build" content="ID">], and a response
        to [Yuka-Navigate] has the header [Yuka-Build: ID]; the client loads
        the page in full when the two differ. *)
  end

  (** {2 Prerender}

      The pure parts of a prerender; [Yuka_server.prerender] and
      [Yuka_dream.prerender] run them with a server. *)

  module Prerender : sig
    val config : sha256:(string -> string) -> config -> config
    (** The config a prerender renders with: [dev] off, whatever [~dev]
        says, so no static file gets the dev script or the dev state; [csp]
        off, so no static file has a nonce that every visitor shares; with
        [~csp:`Hash], each page gets a policy with the hashes of its inline
        scripts, made with [sha256] (the 32 bytes of the SHA-256 digest of
        a string, not encoded), and the page is complete before it is given:
        it does not stream; and a
        page that renders a {!Yuka.Live.make} gives the 500 page and a log
        message instead of a file, since its state depends on the request.
        {!missing_page} uses it too. *)

    val seeds : app -> string list
    (** The paths of the nodes with no param whose rules say
        [prerender]. *)

    val target : config -> string -> string
    (** The request target of a path of the app: the path under [base] of
        the config, as {!Router.url}. A prerender requests this. *)

    val path : config -> string -> string option
    (** The path of the app for a path of the site: [base] of the config
        removed, [None] when the path is not under it. The output
        directory of a prerender holds the site under the base, so a
        prerender takes the {!links} of a page through it before {!file}
        and {!prerenderable}. Without a base, [Some] of the path. *)

    val prerenderable : config -> app -> string -> bool
    (** Whether a [GET] of this path matches a page or a [Router.get] node whose
        rules say [prerender]. A path that the cycle serves as a file
        ([/_yuka/], a [public] prefix) is not, even when a route such as a
        catch-all would match it. The query and fragment are ignored. *)

    val links : string -> string list
    (** The paths of the links of an HTML text: each [href="/..."],
        entities decoded, query and fragment removed, once each, in order.
        A link to another origin ([//host]) is not one. *)

    val sitemap : site:string -> (string list -> string, string) result
    (** [sitemap ~site] gives the function that writes the [sitemap.xml]
        text of request targets ({!target}), in order: one [<url>] for each
        target, with [<loc>] [site ^ target]. A byte that is a space, a
        control byte or not ASCII is percent-encoded, and [&], [<], [>] and
        the two quote marks are XML entities. [Error] when [site] is not an
        origin: [http://] or [https://] and a host, with no path, such as
        [https://example.com]. A slash at its end is removed. *)

    val file : string -> string option
    (** The file of a path, relative to the output directory: [/] gives
        [index.html], [/a/b] gives [a/b/index.html], and a last segment
        with a [.] ([/feed.xml]) gives [feed.xml]. Segments are
        percent-decoded; the query and fragment are ignored. [None] when a
        segment is empty, [.] or [..], or holds a slash, a backslash or a
        NUL byte after decoding. *)

    val missing_page : config -> app -> sleep:(float -> unit Async.t) -> response Async.t
    (** The 404 page of the app, as for an unknown path: the [404.html] of
        a prerender. *)

    val css_files : config -> (string * string) list
    (** The sheets of [css] as paths relative to the site root
        ([_yuka/css/FILE]) and text. A prerender writes them. *)

    val served_dirs : config -> (string * string) list
    (** The URL prefixes and directories that the cycle serves files from:
        [("/_yuka/app", dir)] of [assets], [("/_yuka/img", images)], then
        each [public] prefix. A prerender copies them. *)
  end

  (**/**)

  (** For the code generated by [yuka routes --server] only. Not covered by
      semantic versioning: any release can change it. *)
  module Generated : sig
    type rules
    (** The merged route rules of one node. *)

    val rules :
      headers:(string * string) list list ->
      ?cache:cache ->
      ?prefetch:[ `Off | `Hover | `Trajectory | `Visible | `Idle ] ->
      prerender:bool ->
      unit ->
      rules
    (** [headers] holds one list per node from the root down, after the
        default list [x-content-type-options: nosniff],
        [referrer-policy: strict-origin-when-cross-origin] and
        [x-frame-options: SAMEORIGIN]. A header name (case-insensitive) of
        a later list replaces that name of the earlier ones; a name
        repeated in one list is kept. A header with an empty value is not
        sent. *)

    type layer = { key : string; wrap : server element -> server element }
    (** A layout on the path of a route. [key] names its outlet: a client
        navigation keeps the layout when the page in the browser has an
        outlet with the same key. [wrap] puts the layout around its
        children. *)

    val data_key : string -> 'a -> string
    (** [data_key key data] is the key of a layout that takes loader
        results: [key], then [#] and the MD5 hex digest of a random secret
        of the process followed by [Marshal.to_string data [Closures]]. The
        secret keeps the page from showing a plain digest of loader data that
        it does not render; another process has another secret, so its first
        navigation renders the layout again. A client navigation keeps the
        layout while its loader results stay the same, and renders it again
        when they change. When [Marshal] refuses [data] (a custom block that
        has no serializer), the key ends with [#-], which never matches: the
        layout renders again on each navigation. *)

    type plan = { layers : layer list; page : page; overlay : page option }
    (** What a page route renders. [layers] are outermost first. [overlay]
        is the page of [?overlay], shown over the current page on a client
        navigation. *)

    type fallback = { layers : layer list; not_found : string -> page; error : unit -> page }
    (** The pages for a 404 ([not_found] gets the request path) and a 500,
        inside [layers]. *)

    val default_not_found : string -> page
    (** An [<h1>Not Found</h1>] page, for a [Routes.ml] without
        [not_found]. *)

    val default_error : unit -> page
    (** An [<h1>Internal Server Error</h1>] page, for a [Routes.ml] without
        [error]. *)

    val with_heads : Head.t list -> page -> page
    (** The page with the [~head] attachments of its route, outermost
        first, merged below its own head. *)

    (** What a matched route runs. *)
    type target =
      | Page of {
          rules : rules;
          guards : (unit -> (unit, stop) result Async.t) list;  (** Parent first. *)
          load : unit -> (plan, stop) result Async.t;
          fallback : fallback;
        }
      | Handler of {
          rules : rules;
          action : bool;
              (** A [Router.post], [Router.put], [Router.patch] or [Router.delete]
                  node: always [no-store]. *)
          cross_origin : bool;  (** No origin check for an unsafe method. *)
          guards : (unit -> (unit, stop) result Async.t) list;
          run : unit -> response Async.t;
        }

    val loaded :
      ('a, stop) result Async.t -> ('a -> ('b, stop) result Async.t) -> ('b, stop) result Async.t
    (** Chains a loader result. An [Error], a failed [Async] or an exception
        of the function gives an [Error]; the last two give [Fail]. *)

    val app :
      build:string ->
      headers:(string * string) list ->
      prerender:string list ->
      pages:rules list ->
      find:(Router.meth -> string list -> (string * string) list -> 'r Router.lookup) ->
      resolve:(request -> 'r -> target) ->
      missing:fallback ->
      app
    (** [build] is a digest of the route tree. [headers] are the rule
        headers of the root, after the defaults of {!rules}, sent with
        every 404 and 500 page and every answer of
        [/_yuka/action/<name>]. [prerender]
        lists the paths where {!Prerender.seeds} starts. [pages] are the
        rules of the page routes; each page prints the highest prefetch
        level among them. [missing] gives the page when no route matches. *)
  end

  (** For Yuka's tests. Not covered by semantic versioning. *)
  module Testing : sig
    val request :
      ?header:(string -> string option) ->
      ?session:string ->
      ?meth:Router.meth ->
      ?target:string ->
      ?body:string ->
      unit ->
      request
    (** A request for a test, with no server. Default [meth]: [`GET];
        default [target] and body: empty. *)

    val live_run :
      ?node:Live.node ->
      sleep:(float -> unit Async.t) ->
      request ->
      verify_csrf:(string -> bool Async.t) ->
      token:(unit -> string option) ->
      Live.connection ->
      unit Async.t
    (** Runs the live protocol on one socket until it closes, as
        [/_yuka/live] does:

        - The first message is [{"t":"hello","v":1,"csrf":T}]; another
          version closes with 4426, a token that [verify_csrf] refuses with
          4403, any other first message with 4400. The answer
          [{"t":"hello","v":1,"csrf":T'}] carries [token ()] for the next
          [hello] of the page, and [node], a name of this node that changes
          when the process starts again; when [token ()] is [None], the
          answer has no [csrf] field. Later, a second [hello], a [sub]
          with the [id] of a subscription of the socket, or a message that
          does not parse closes with 4400.
        - [sub] ([id], [topic], [key], and [at] [[NODE, SEQ]] when the
          page has a state of the key), [unsub] ([id]), [sync] ([id],
          [ref]) and [ping]. A subscription gets [state] messages ([id],
          [seq], [state]), [patch] messages ([id], [seq], [from], [ops]),
          or one [error] ([id], [code]: [unknown_topic], [bad_key],
          [forbidden], [rejected], [server], [limit]; and [message], a
          text that is empty for [forbidden]).
          [sync] is answered by [synced] after the latest state of the
          subscription.
        - When [at] names this node and the [seq] of the current state of
          the key, the answer to [sub] is [{"t":"resumed","id":N,"seq":SEQ}]
          in place of the state.
        - A [patch] changes the state of [seq] [from] into the state of
          [seq]. It is sent when the last message of the subscription had
          [seq] [from] and no message of the subscription waits to be sent,
          and when its [ops] are shorter than half of the last state text
          that the node encoded for the key; else the state is sent. [ops] is a list: [["r",PATH,V]] replaces the value
          at [PATH] with [V], [["a",PATH,V]] inserts [V] into an array at
          the index (the end when it is the length) or adds a field at the
          end of an object, [["x",PATH]] removes it. [PATH] is a list of
          field names and array indices, from the root ([[]] is the whole
          state). Each op applies to the result of the op before it.
        - On a slow socket, a newer state replaces a state or patch that
          still waits to be sent.
        - Limits: a message over 64 KiB closes with 1009; more than 64
          subscriptions gives [limit]; a message out over 1 MiB is sent and
          logged; more than 256 replies waiting on a slow socket close it
          with 1008. No [hello] within 10 s, or no message for 60 to 120 s
          after it, closes with 4408. A [pong] carries a fresh token too
          (no [csrf] field when [token ()] is [None]).
        - [synced] with [ref] [R] answers every [sync] of the subscription
          with a [ref] up to [R].
        - A [sync] with [after] ([[[NODE, N], ...]], from the [live] mark of
          the action answer) waits until this node has heard note [N] of
          [NODE] (or [NODE] is this node) and every load of the key that
          those notes started has finished; then [synced] comes after the
          latest state. It waits 5 s at most (a lost note).
        - A send or a receive that fails closes with 1011.
        - The function closes the socket once, when it ends the protocol
          itself (a limit, a failed send or receive, {!Live.revoke}); it
          does not close a socket that the client closed. *)

    val live_mark : ?node:Live.node -> unit -> (string * int) option
    (** The node name and the number of notes it sent. An action answer
        carries the mark of the handler's node as [live]: a [Live.optimistic]
        that settles on another node waits until that node has heard those
        notes and loaded the key again. *)

    val bus_send : Live.bus -> string -> unit Async.t

    val bus_listen : Live.bus -> (string -> unit) -> unit Async.t

    val bus_on_restart : Live.bus -> (unit -> unit) -> unit

    val memory_down : Live.memory -> bool -> unit
    (** [memory_down memory true] drops notes; [false] brings the bus back and
        calls each [on_restart] function. *)

    val live_state :
      ?node:Live.node ->
      sleep:(float -> unit Async.t) ->
      request ->
      string ->
      Json.t ->
      (Json.t * (string * int) option, Status.error) result Async.t
    (** The state that a server render of [Live.make] embeds for a topic name
        and key, with the node and [seq] when the page can resume from it,
        as the request cycle reads it. *)

    val json_diff : Json.t -> Json.t -> Json.t list
    (** The [ops] of a live [patch] (see {!live_run}) from the first value
        to the second. *)

    val json_patch : Json.t -> Json.t -> Json.t option
    (** [json_patch value ops] applies a list of [ops], as the browser does;
        [None] when an op does not apply. *)
  end

  (**/**)
end
