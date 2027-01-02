# Islands

An island is a component that runs in the browser. The server renders its
HTML, then the browser downloads its code and makes it interactive. The
rest of the page is plain HTML. A page with no island downloads no
JavaScript.

```ocaml
(* shared/counter.mlx *)
let[@client] make ~(initial : int) () =
  let count = Yuka.State.make initial in
  <button on_click=(fun _ -> Yuka.State.update count succ)>
    "Clicks: "
    (Yuka.int (Yuka.State.get count))
  </button>
```

```ocaml
(* server/pages.mlx *)
let home () =
  Yuka.Server.page ~title:"Home" (fun () ->
      <main><Yuka.Client><Counter initial=0 /></Yuka.Client></main>)
```

## Define an island

- Write `let[@client] make ... = ...` at the top level of an `.mlx` file,
  in the shared library that compiles to native and to JavaScript. The
  file is the component: `counter.mlx` gives `<Counter />`.
- The function is named `make`. A file has one island.
- Each argument is labelled and has a type: `~(initial : int)`. An
  optional argument has a default, `?(limit : int = 3)`, or an option
  type, `?(note : string option)`.
- The last parameter is `()`.
- `start` and `make` cannot be argument names.
- Children are written `~children`, with no type. They are a
  `Yuka.client Yuka.element`.

## Use an island

Put the component in `<Yuka.Client>`. It takes exactly one child, a
component tag, and one optional prop, `start`.

Without `<Yuka.Client>`, a component is a plain function call: the server
prints its HTML and the browser gets no code for it. This compiles only
when the component has no event handler and no hole:

```ocaml
(* shared/greeting.mlx *)
let[@client] make ~(name : string) () = <p>(Yuka.text ("Hello, " ^ name))</p>

(* server/pages.mlx *)
<Greeting name="static" />                         (* HTML only *)
<Yuka.Client><Greeting name="island" /></Yuka.Client>  (* an island *)
```

## Props

The server sends the props to the browser as JSON, so each prop type needs
a codec:

- `int`, `float`, `string`, `bool`, `unit`, tuples, and `list`,
  `array`, `option` and `result` of types with a codec.
- `Issue.t` uses `Issue.codec`, and a type `foo` uses `foo_codec`.
  `[@@deriving codec]` on a record or a variant writes them.
- `'a Yuka.Async.t`: the server sends the value when it is ready, in the
  same streamed response. Show it with `<Yuka.Await>`.

A function, a polymorphic variant or a type parameter cannot be a prop:
the ppx reports "cannot derive a codec for this type" or a similar error.

```ocaml
(* shared/model.ml *)
module Tag = struct
  type t = { name : string; count : int } [@@deriving codec]
end
```

```ocaml
(* shared/tags.mlx *)
let[@client] make ~(tags : Model.Tag.t list) ?(limit : int = 3) () =
  let all = Yuka.State.make false in
  let shown () =
    if Yuka.State.get all then tags else List.filteri (fun index _ -> index < limit) tags
  in
  <div>
    <ul>
      (Yuka.fragment
         (List.map (fun (tag : Model.Tag.t) -> <li>(Yuka.text tag.name)</li>) (shown ())))
    </ul>
    <button hidden=(Yuka.State.get all) on_click=(fun _ -> Yuka.State.set all true)>
      "Show all"
    </button>
  </div>
```

## State, events and holes

- `Yuka.State.make value` makes a State. `Yuka.State.get` reads it,
  `Yuka.State.set` and `Yuka.State.update` write it.
- An event handler is a function: `on_click=(fun event -> ...)`.
  `Yuka.Event` reads the event: `target_value`, `target_checked`,
  `target_tag`, `key`, the modifier keys (`shift_key`, `ctrl_key`,
  `alt_key`, `meta_key`) and the pointer position in the viewport
  (`client_x`, `client_y`). `prevent_default` and `stop_propagation`
  act on it.
- `on_click` and `Yuka.on "click"` listen on the document, one listener
  for each event name. The handlers run from the target to the outer
  elements. `stop_propagation`, or a handler that raises, stops the
  handlers of the outer elements. Only `focus`, `blur`, `mouseenter`,
  `mouseleave`, `load`, `error` and `scroll` listen on the element.
- An event that does not bubble does not get to the document, so a
  handler from `Yuka.on` never runs for it. A custom element can send such
  an event: `new CustomEvent("card-select")` has `bubbles: false`. Use
  `Yuka.on_element "card-select" handler`: it listens on the element. When
  the event bubbles, this handler runs before the event gets to the
  document, thus before the `Yuka.on` handlers of the outer elements, and
  its `stop_propagation` stops them. It also runs before the `Yuka.on`
  handlers of the elements inside it, and its `stop_propagation` stops
  those too.
- A hole is a part of the markup that updates when a State it reads
  changes. The ppx makes a hole of each child or attribute of an HTML tag
  that is not a constant: `hidden=(Yuka.State.get all)` and the list that
  calls `shown ()` above. See [Holes](state.md#holes).
- Make a State inside `make`. Every request of the server shares a State
  made at the top level of a module, so on the server `State.set` or
  `State.update` on it raises `Invalid_argument`.

[`state.md`](state.md) explains State and memos, and
[`effects.md`](effects.md) explains effects.

## Custom events

A custom element or a script can send a `CustomEvent` with a value in
`detail`. `Yuka.Event.detail codec event` reads that value with a codec.
It gives `Error message` when the value does not decode, when the event
has no `detail`, or when `JSON.stringify` cannot write it. The value goes
through JSON, so a `Date` becomes a string. Attach the handler with
`Yuka.on "name"`. Yuka listens for events on the document, so send the
event with `bubbles: true`, and from inside a shadow root also with
`composed: true`:
`new CustomEvent("pick", { bubbles: true, composed: true, detail })`.
This code compiles in a library with `(modes native melange)`, so you do
not need a `.melange.ml` file. The handler runs only in the browser.

```ocaml
(* shared/picker.ml *)
type pick = { id : int; label : string } [@@deriving codec]

let view () =
  let picked = Yuka.State.make "nothing" in
  Yuka.element "color-picker"
    [
      Yuka.on "pick" (fun event ->
          match Yuka.Event.detail pick_codec event with
          | Ok pick -> Yuka.State.set picked pick.label
          | Error message -> Yuka.State.set picked message);
    ]
    [ Yuka.hole (fun () -> Yuka.text (Yuka.State.get picked)) ]
```

## Ids for labels

A `label` links to its field by `id`, and `aria-describedby`,
`aria-labelledby` and `aria-controls` take ids too. A component that a page
uses more than once cannot write a fixed id, and an id made with a counter
or a random value is different on the server and in the browser. Use
`Yuka.with_unique_id`:

```ocaml
let make ~label () =
  Yuka.with_unique_id (fun id ->
      <p>
        <label for_=id>(Yuka.text label)</label>
        <input id aria_describedby=(id ^ "-hint") />
        <small id=(id ^ "-hint")>"At most 80 characters."</small>
      </p>)
```

The id is unique on the page. In an island, the browser gets the same id as
the server when it hydrates, also with several islands on the page, in a
client navigation answer, in keyed list rows and in a streamed
`<Yuka.Await>`. Outside an island, and in a component that only the browser
renders, the id is unique. For a second id, add a suffix that starts with a
letter, as `-hint` above, or call `with_unique_id` again.

The function runs once and does not track a State that it reads, so the
`input` keeps its text and focus when that State changes. A child or an
attribute inside that reads a State is a hole of its own and updates. An element that the browser makes after the
island has started (a new list row, an `Await` value that arrives later)
gets a new id, which the server never printed.

## Custom elements

A custom element has a `-` in its tag, as `user-card`. `.mlx` does not
parse such a tag, and the ppx accepts only HTML and SVG tags. Make the
element with `Yuka.element`, and its attributes with `Yuka.attr`,
`Yuka.hole_attr`, `Yuka.prop` and `Yuka.on`. Put it in markup as a child:

```ocaml
(* shared/model.ml *)
module User = struct
  type t = { name : string; id : int } [@@deriving codec]
end
```

```ocaml
(* shared/card.mlx *)
let[@client] make ~(user : Model.User.t) () =
  let user = Yuka.State.make user and picked = Yuka.State.make 0 in
  <div>
    (Yuka.element "user-card"
       [ Yuka.attr "label" "Owner";
         Yuka.prop "user" Model.User.codec (fun () -> Yuka.State.get user);
         Yuka.on "card-select" (fun _ -> Yuka.State.update picked succ) ]
       [ Yuka.hole (fun () -> Yuka.int (Yuka.State.get picked)) ])
  </div>
```

- The server prints the tag, the attributes and the children. The browser
  keeps that element when it hydrates.
- `Yuka.prop "user" codec f` sets the JavaScript property `user` of the
  element, not an attribute. The value is the JSON of `f ()`, written with
  the codec: here the object `{"name": ..., "id": ...}`. Yuka sets it when
  it hydrates or mounts the element, and again when a State that `f`
  reads changes. The server prints nothing for it. `innerHTML`,
  `outerHTML` and the names that start with `on` are refused. On an
  element with no `-` in its tag, the URL attributes of `Yuka.attr` (as
  `href` or `src`) are refused too.
- `Yuka.on "card-select"` receives a custom event. Yuka listens for it on
  the document, so the element must dispatch it with `bubbles: true`.
  For a custom event that does not bubble, use `Yuka.on_element`. Read
  the data of the event with `Yuka.Event.detail`.

## Form errors

[Data](data.md#form-errors) explains how `Yuka.Form` shows field errors
and errors for the whole form, with their ids, focus and ARIA attributes.

## Start strategies

The `start` prop says when the browser downloads and starts the island:

| `start` | Download | Start |
|---|---|---|
| `` `Load `` (default) | when the page opens | when the page opens |
| `` `Idle `` | when the page opens | when the browser is idle, or after 2 seconds |
| `` `Visible `` | when the page opens | when the island is visible |
| `` `Interaction `` | when the page opens | at the first pointer, focus or touch event inside it |
| `` `Lazy trigger `` | at `trigger` | at `trigger` |

```ocaml
<Yuka.Client start=`Idle><Counter initial=0 /></Yuka.Client>
<Yuka.Client start=(`Lazy `Visible)><Counter initial=0 /></Yuka.Client>
```

Once the page script runs, an island that waits for its start (`` `Idle ``,
`` `Visible ``, `` `Interaction `` or `` `Lazy ``) records the events inside
it and replays them when it starts.

Before the page script runs, no island records events. A user can still
type, tick or choose in an island. The control keeps what the user did.
When the island starts, Yuka sends `input` and `change` to that control,
so your `on_input` and `on_change` handlers update the State. A click
before the page script runs is lost, with every start strategy.

## Keeping an island across navigations

By default a client navigation stops the islands of the part of the page it
replaces and starts the islands of the new page, so their State starts over.
Give an island a key with `persist` to keep it running instead:

```ocaml
<Yuka.Client persist="player"><Player track /></Yuka.Client>
```

When the new page has an island with the same key and the same component,
Yuka moves the running island into its place: its State, its DOM nodes and
its action calls in flight stay. When the new page has no such island, Yuka
stops it as usual. `Yuka.stop` stops kept islands too.

A kept island does not render again. A prop keeps the value of its first
render, except a prop of type `Yuka.State.read`: Yuka sets that State to
the value of the prop in the new page, so the island shows it. The server
passes the plain value:

```ocaml
(* shared/todo_list.mlx *)
let[@client] make ~(todos : Todo.t list Yuka.State.read) () = ...

(* server/pages.mlx *)
<Yuka.Client persist="todos"><Todo_list todos /></Yuka.Client>
```

An island is kept only once it has started. One that still waits for its
start strategy is replaced by the island of the new page.

The ids that an island with `persist` makes with `Yuka.with_unique_id`
start with `@`, its key and `;`, as `@player;1`, on every page. The
islands inside it make theirs under its key too, as `@player:1-1`, and so
does the server content in its children, as `@player/1`. So a kept island
and the new page never share an id. Two islands with one key on a page
would.

The islands inside a kept island, as in its children, keep running and
keep the DOM nodes of the first page. A kept island also keeps the
contexts it read: a `Yuka.Codec.state` context shows the value of the
new page.

Give each kept island its own key. Yuka takes the kept islands in document
order:

- One inside another kept island goes with it and is not placed on its
  own. When the place of the outer island has an island with its key, it
  gets that island's `Yuka.State.read` props; otherwise it keeps its props.
  An island with its key elsewhere in the new page starts beside it, so
  keep the same nesting on both pages.
- One whose outer island has no place in the new page takes its own place.
- One whose place is inside the place of another kept island goes away
  with that place, and stops.

The island with the key must be in the shell of the new page. One that
only comes in a streamed part, under a `Yuka.Await` that waits, is too
late: the kept island stops and the new one starts. A `Yuka.Await` that
waits inside the place of a kept island changes nothing: the island keeps
its DOM, and Yuka drops the part.

## Children

A component takes children with `~children` and places them as any other
element:

```ocaml
(* shared/panel.mlx *)
let[@client] make ~(title : string) ~children () =
  let open_ = Yuka.State.make true in
  <section>
    <button on_click=(fun _ -> Yuka.State.update open_ not)>(Yuka.text title)</button>
    (if Yuka.State.get open_ then children else Yuka.empty)
  </section>

(* server/pages.mlx *)
<Yuka.Client>
  <Panel title="Details">
    <p>"Rendered on the server."</p>
    <Yuka.Client><Counter initial=0 /></Yuka.Client>
  </Panel>
</Yuka.Client>
```

Children work the same in an island, with one difference: children that
come from the server are rendered by the server. The client keeps their DOM
nodes. It can place them, move them and hide them, but it does not render
them again. Place them in one position: the client keeps track of one set
of nodes.

Children from client code, such as `<Panel title="Notes"> <p>"x"</p> </Panel>`
inside another island, are rendered by the client as usual.

A `<Yuka.Client>` in the children is its own island.

## Limitations

- An event handler or a `Yuka.hole` outside an island does not compile:
  "Type Yuka.client is not compatible with type Yuka.server". A State read
  in the markup of a component that only the server prints compiles; it
  prints the current value and does not update.
- An island cannot contain `<Yuka.Client>` in its own markup; that is a
  type error. Pass the inner island as children, as above.
- An island reads the route of the page as a State with
  `Routes.current ()`, and changes it with `Routes.replace` and
  `Routes.push`. See [Router](router.md#the-current-route).
- An island reads a context (`Yuka.Context`) that the page gave outside it
  only when the context has a codec; islands under one `Provide` share the
  value. A context without a codec does not reach an island, and one
  island does not read a context of another. Give the value inside the
  island, pass it as a prop, or make the context with a codec. See
  [State](state.md#contexts-that-reach-islands). The children that the page
  passes to an island belong to the page: they read what the page gave.

## Build

`yuka islands` finds every file with a `let[@client]` line and writes the
island registry for the client. `Yuka.render ~islands ()` in the client
entry starts the islands of the page. [`getting-started.md`](getting-started.md)
has the dune rules.
