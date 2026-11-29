type 'a t

val make : encode:('a -> Json.t) -> decode:(Json.t -> ('a, string) result) -> 'a t

val map : ('a -> 'b) -> ('b -> 'a) -> 'a t -> 'b t
(** [map of_a to_a codec]: a codec of ['b] that writes [to_a value] with [codec] and
    reads with [codec], then applies [of_a]. *)

val int : int t
(** [`Int], or a [`Float] with an integral value in the [int] range of
    the platform (see [Yuka.Json.of_string]). *)

val float : float t
(** Decoding accepts [`Int] too. *)

val string : string t
(** [`String]. *)

val bool : bool t
(** [`Bool]. *)

val unit : unit t
(** [`Null]. *)

val list : 'a t -> 'a list t
(** [`List]. Decoding stops at the first element that fails. In the
    browser, the codec keeps the elements of its last decode: an element
    that is the same JSON value ([==]) at the same place, or one place
    later, gives the same decoded value again without decoding it. A live
    patch keeps the JSON of each unchanged element, so one changed item of
    a long list decodes one item, and the other items stay [==]. The
    decoder of the elements must be pure.

    A decoded element is shared between decodes: do not change it. Do not
    put a {!state} codec inside a list. Make a list codec once, at the top
    of a module: a codec made in each render keeps nothing between
    renders, and a top-level codec keeps its last list in memory. *)

val array : 'a t -> 'a array t
(** As [list]. *)

val option : 'a t -> 'a option t
(** [None] is [`Null]. *)

val result : 'a t -> 'e t -> ('a, 'e) result t
(** [Ok value] is [{"ok": value}] and [Error error] is [{"error": error}]. *)

val async : 'a t -> 'a Async.t t
(** On the server, a settled value is written inline:
    [{"$async":"aN","ok":value}] or [{"$async":"aN","error":"server error"}].
    In a streaming render, a pending value is written as [{"$async":"aN"}]
    and the stream writes its value later, or [{"error":"server error"}] if
    it fails. A failure message goes to the [log] of
    [Yuka.Server.config] and never into the page, except for a
    [Server.Action.reject] message, which is sent in place of
    ["server error"]. This is the rule of [Yuka.Await], so an [Await] in an
    island shows the same text before and after hydration. Outside a streaming render, a pending value is
    written as [{"$async":"aN","error":"pending at render"}]. Decoding a
    bare reference gives, after [render ~islands], the value that the page
    writes for that id; before it or outside the browser, a failed
    [Async]. *)

val state : 'a t -> 'a State.read t
(** A codec of a State, for a {!Yuka.Context} that islands read: the value of the State is written
    with [codec]. In an island, all islands under one {!Yuka.Context.provide} get one State, and a
    client navigation that renders the [provide] again sets it to the new value, so the
    islands that keep running (in a layout) show it. With a plain codec the island keeps the
    value of its first read. Use it at the top of the codec of a context, not inside
    another codec. *)

val runtime_prop : string -> 'a t -> 'a State.read t
(** The codec of a prop [~key:(x : 'a Yuka.State.read)] of a [let[@client]]
    component: when a client navigation keeps the island with
    [<Yuka.Client persist>], the State gets the value of the prop in the new
    page. *)

val encode : 'a t -> 'a -> Json.t

val decode : 'a t -> Json.t -> ('a, string) result
(** [decode codec json] reads [json]. The error of a codec of this module
    names the expected kind and the start of the JSON text. *)
