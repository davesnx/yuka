type node
type 'a set
type ('k, 'v) map

external doc_create : string -> node = "createElement" [@@mel.scope "document"]
external by_id : string -> node = "getElementById" [@@mel.scope "document"]
external content : node -> node = "content" [@@mel.get]
external first : node -> node = "firstChild" [@@mel.get]
external next : node -> node = "nextSibling" [@@mel.get]
external clone : node -> bool -> node = "cloneNode" [@@mel.send]
external set_html : node -> string -> unit = "innerHTML" [@@mel.set]
external set_text : node -> string -> unit = "textContent" [@@mel.set]
external set_class : node -> string -> unit = "className" [@@mel.set]
external set_click : node -> (unit -> unit [@u]) -> unit = "onclick" [@@mel.set]
external insert_before : node -> node -> node Js.null -> unit = "insertBefore" [@@mel.send]
external remove : node -> unit = "remove" [@@mel.send]
external parent_node : node -> node Js.null = "parentNode" [@@mel.get]
external random : unit -> float = "random" [@@mel.scope "Math"]
external floor : float -> int = "floor" [@@mel.scope "Math"]

external set_make : unit -> 'a set = "Set" [@@mel.new]
external set_add : 'a set -> 'a -> unit = "add" [@@mel.send]
external set_delete : 'a set -> 'a -> unit = "delete" [@@mel.send]
external set_to_array : 'a set -> 'a array = "from" [@@mel.scope "Array"]
external map_make : unit -> ('k, 'v) map = "Map" [@@mel.new]
external map_get : ('k, 'v) map -> 'k -> 'v Js.undefined = "get" [@@mel.send]
external map_set : ('k, 'v) map -> 'k -> 'v -> unit = "set" [@@mel.send]
external map_delete : ('k, 'v) map -> 'k -> unit = "delete" [@@mel.send]
external map_each : ('k, 'v) map -> (('v -> 'k -> unit)[@mel.uncurry]) -> unit = "forEach" [@@mel.send]
external push : 'a array -> 'a -> unit = "push" [@@mel.send]
external each : 'a array -> (('a -> unit)[@mel.uncurry]) -> unit = "forEach" [@@mel.send]
external filter : 'a array -> (('a -> bool)[@mel.uncurry]) -> 'a array = "filter" [@@mel.send]
external slice : 'a array -> 'a array = "slice" [@@mel.send]
external concat : 'a array -> 'a array -> 'a array = "concat" [@@mel.send]

(* Reactive core: signals, effects, owners. *)
type comp = { fn : (unit -> unit [@u]); mutable deps : comp set array }
type 'a signal = { mutable v : 'a; obs : comp set }

let none = { fn = (fun [@u] () -> ()); deps = [||] }
let current = ref none
let owner : comp array ref = ref [||]

let signal v = { v; obs = set_make () }

let get s =
  let c = !current in
  if c != none then begin
    set_add s.obs c;
    push c.deps s.obs
  end;
  s.v

let cleanup c =
  each c.deps (fun o -> set_delete o c);
  c.deps <- [||]

let run c =
  cleanup c;
  let prev = !current in
  current := c;
  c.fn () [@u];
  current := prev

let set s v =
  s.v <- v;
  each (set_to_array s.obs) run

let watch fn =
  let c = { fn; deps = [||] } in
  push !owner c;
  run c

let root f =
  let prev = !owner in
  let o = [||] in
  owner := o;
  let n = f () [@u] in
  owner := prev;
  (n, o)

let template html =
  let t = doc_create "template" in
  set_html t html;
  first (content t)

(* Keyed list. *)
let keyed parent items key render =
  let cache = ref (map_make ()) in
  watch (fun [@u] () ->
      let list = items () [@u] in
      let fresh = map_make () in
      let nodes = [||] in
      each list (fun item ->
          let k = key item [@u] in
          let e =
            match Js.Undefined.toOption (map_get !cache k) with
            | Some e -> map_delete !cache k; e
            | None -> root (fun [@u] () -> render item [@u])
          in
          map_set fresh k e;
          push nodes (fst e));
      map_each !cache (fun (n, o) _ ->
          remove n;
          each o cleanup);
      cache := fresh;
      let after = ref Js.null in
      for i = Array.length nodes - 1 downto 0 do
        let n = Array.unsafe_get nodes i in
        if Js.Null.return (next n) != !after || parent_node n != Js.Null.return parent then insert_before parent n !after;
        after := Js.Null.return n
      done)

(* App. *)
let adjectives = [| "pretty"; "large"; "big"; "small"; "tall"; "short"; "long"; "handsome"; "plain"; "quaint"; "clean"; "elegant"; "easy"; "angry"; "crazy"; "helpful"; "mushy"; "odd"; "unsightly"; "adorable"; "important"; "inexpensive"; "cheap"; "expensive"; "fancy" |]
let colors = [| "red"; "yellow"; "blue"; "green"; "pink"; "brown"; "purple"; "brown"; "white"; "black"; "orange" |]
let nouns = [| "table"; "chair"; "house"; "bbq"; "desk"; "car"; "pony"; "cookie"; "sandwich"; "burger"; "pizza"; "mouse"; "keyboard" |]

let pick a = Array.unsafe_get a (floor (random () *. float_of_int (Array.length a)))

type row = { id : int; label : string signal }

let next_id = ref 1

let build n =
  let a = [||] in
  for _ = 1 to n do
    push a { id = !next_id; label = signal (pick adjectives ^ " " ^ pick colors ^ " " ^ pick nouns) };
    incr next_id
  done;
  a

let shell =
  template
    {|<div class="container"><div class="jumbotron"><div class="row"><div class="col-md-6"><h1>OCaml</h1></div><div class="col-md-6"><div class="row"><div class="col-sm-6 smallpad"><button id="run" class="btn btn-primary btn-block" type="button">Create 1,000 rows</button></div><div class="col-sm-6 smallpad"><button id="runlots" class="btn btn-primary btn-block" type="button">Create 10,000 rows</button></div><div class="col-sm-6 smallpad"><button id="add" class="btn btn-primary btn-block" type="button">Append 1,000 rows</button></div><div class="col-sm-6 smallpad"><button id="update" class="btn btn-primary btn-block" type="button">Update every 10th row</button></div><div class="col-sm-6 smallpad"><button id="clear" class="btn btn-primary btn-block" type="button">Clear</button></div><div class="col-sm-6 smallpad"><button id="swaprows" class="btn btn-primary btn-block" type="button">Swap Rows</button></div></div></div></div></div><table class="table table-hover table-striped test-data"><tbody></tbody></table><span class="preloadicon glyphicon glyphicon-remove" aria-hidden="true"></span></div>|}

let row_template =
  template
    {|<tr><td class="col-md-1"></td><td class="col-md-4"><a></a></td><td class="col-md-1"><a><span class="glyphicon glyphicon-remove" aria-hidden="true"></span></a></td><td class="col-md-6"></td></tr>|}

let () =
  let rows = signal [||] in
  let selected = signal 0 in
  let main = by_id "main" in
  insert_before main (clone shell true) Js.null;
  let on id f = set_click (by_id id) f in
  on "run" (fun [@u] () -> set rows (build 1_000));
  on "runlots" (fun [@u] () -> set rows (build 10_000));
  on "add" (fun [@u] () -> set rows (concat rows.v (build 1_000)));
  on "update" (fun [@u] () ->
      let a = rows.v in
      let i = ref 0 in
      while !i < Array.length a do
        let r = Array.unsafe_get a !i in
        set r.label (r.label.v ^ " !!!");
        i := !i + 10
      done);
  on "clear" (fun [@u] () -> set rows [||]);
  on "swaprows" (fun [@u] () ->
      let a = slice rows.v in
      if Array.length a > 998 then begin
        let t = Array.unsafe_get a 1 in
        Array.unsafe_set a 1 (Array.unsafe_get a 998);
        Array.unsafe_set a 998 t;
        set rows a
      end);
  let tbody = by_id "main" |> first |> first |> next |> first in
  keyed tbody
    (fun [@u] () -> get rows)
    (fun [@u] r -> r.id)
    (fun [@u] r ->
      let tr = clone row_template true in
      let td1 = first tr in
      let td2 = next td1 in
      let a1 = first td2 in
      let a2 = first (next td2) in
      set_text td1 (string_of_int r.id);
      watch (fun [@u] () -> set_text a1 (get r.label));
      watch (fun [@u] () -> set_class tr (if get selected = r.id then "danger" else ""));
      set_click a1 (fun [@u] () -> set selected r.id);
      set_click a2 (fun [@u] () -> set rows (filter rows.v (fun x -> x != r)));
      tr)
