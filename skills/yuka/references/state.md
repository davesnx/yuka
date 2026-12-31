# State, memos and effects

This page explains how a Yuka component updates the page. It is for a
reader who knows React or Solid. The exact API is in
[`src/state.mli`](https://github.com/davesnx/yuka/blob/main/src/state.mli) and
[`src/yuka.mli`](https://github.com/davesnx/yuka/blob/main/src/yuka.mli).

## A component runs once

A component is a function. Yuka calls it one time and keeps the DOM nodes
it returns. Yuka does not call it again when data changes, and it has no
virtual DOM to compare.

Three things run again after the first render:

- a hole: a part of the markup that reads a State,
- a memo,
- an effect.

Each of them records the States it reads. A write to one of those States
runs it again. You do not write a list of dependencies.

```ocaml
let[@client] make ~(initial : int) () =
  let count = Yuka.State.make initial in
  let double = Yuka.State.memo (fun () -> Yuka.State.get count * 2) in
  Yuka.Effect.after (fun () -> Yuka.Console.log ("count is " ^ Int.to_string (Yuka.State.get count)));
  <button on_click=(fun _ -> Yuka.State.update count succ)>
    "Double: "
    (Yuka.int (Yuka.State.get double))
  </button>
```

A click writes `count`. The memo `double` is then out of date, so the hole
that reads it computes it again and sets the text of one text node. The
effect prints the new count. The body of `make` does not run again, so
`count` and `double` are created one time and there is no rule about the
order of the calls.

## State

`State.make value` creates a State that holds `value`.

- `State.get state` reads the value. Inside a hole, a memo or an effect, the
  read is recorded. In a dev build, a `State.get` that nothing records while
  a component body runs in the browser writes a console error with a stack,
  also from a helper in another module: that read never updates.
- `State.peek state` reads the value and records nothing.
- `State.set state value` writes a value. `State.update state change` writes `change` of the
  current value.

A write is a change only when the new value differs from the old one.
Readers do not run for a write that is not a change. The default test is
identity: two ints, bools, strings or floats with the same value are the
same, and a new record, tuple or list is a change, also when its contents
are equal. Pass `~equal:( = )` to compare contents:

```ocaml
let filter = Yuka.State.make ~equal:( = ) { status = Open; mine = false }
```

## Reducers

Yuka has no `useReducer` hook. React needs one to keep the state and a
stable `dispatch` across renders. A Yuka component runs one time, so a
State and a function that calls `State.update` are enough:

```ocaml
type action = Increment | Decrement | Reset of int

let reduce count = function
  | Increment -> count + 1
  | Decrement -> count - 1
  | Reset n -> n

let[@client] make ~(initial : int) () =
  let count = Yuka.State.make initial in
  let dispatch action = Yuka.State.update count (fun c -> reduce c action) in
  <div>
    <button on_click=(fun _ -> dispatch Decrement)> "-" </button>
    (Yuka.int (Yuka.State.get count))
    <button on_click=(fun _ -> dispatch Increment)> "+" </button>
    <button on_click=(fun _ -> dispatch (Reset initial))> "Reset" </button>
  </div>
```

`State.reducer reduce initial` does the same and returns the State
read-only, so only `dispatch` can write it:

```ocaml
let count, dispatch = Yuka.State.reducer reduce initial in
```

- `dispatch action` writes `reduce value action` of the current value.
- A reducer that returns a new record is a change, also when its contents
  are equal. Pass `~equal:( = )` to compare contents.
- Each event handler runs in a batch, so several `dispatch` calls in one
  handler update the page one time. Elsewhere, wrap them in `Yuka.batch`.

## Holes

In an `.mlx` file, each child and each attribute value of an HTML tag is a
hole, except a constant. A hole is the only part of the markup that changes
after the first render.

A constant is an expression that the ppx can prove reads no State:

- a literal, a name (`label`, `item.title`), a function (an event
  handler), or a tuple, record, list or constructor of constants;
- an HTML tag, `<Yuka.Client>`, or a component tag whose props are
  constants;
- `if`, `match` and `let` made of constants;
- an operator or a function of the standard library that calls no
  function you give it (`^`, `+`, `=`, `string_of_int`, `Int.to_string`,
  `String.sub`, `List.length`), applied to constants;
- `List.map`, `List.filter` or `List.init` (also on `Array`) with a
  function whose body is a constant;
- a function defined with `let` in the same file whose body is a
  constant, such as `let badge ~count = <b>(Yuka.int count)</b>`, applied
  to constants and to no more arguments than it has parameters that are
  not optional;
- `Yuka.text`, `Yuka.int`, `Yuka.float`, `Yuka.fragment`, `Yuka.each`, `Yuka.each_array`,
  `Yuka.hole`, `Yuka.with_unique_id`, `Yuka.Form.value`,
  `Yuka.Form.field_error`, `Yuka.Form.form_errors`,
  `Yuka.Form.field_error_view`, `Yuka.Form.form_errors_view` and
  `Yuka.Status.error_to_string` applied to constants.

An `open`, `include`, `let*`, `let module` or `external` can hide a
function of the same file, so after one the ppx does not use that
function as a constant. After an `open` of a module of the same file, of a
first-class module or of a functor result, also a function or module of
the standard library is a hole. In `Yuka.with_unique_id (fun id -> ...)`,
the ppx puts a body that is not a constant in a hole, so the body updates
and keeps its `id`.

A call of a function from another module, `(Model.label issue)`, is a
hole: the ppx cannot see whether it reads a State.

```ocaml
<p class_=(if Yuka.State.get active then "on" else "off")>
  (Yuka.text (Yuka.State.get name))
</p>
```

This paragraph has two holes. A write to `active` sets the `class`
attribute. A write to `name` sets the text. Each write touches one place
in the DOM.

A read inside a function that the hole calls counts too. Here the text
updates when `name` changes:

```ocaml
let label () = Yuka.text (Yuka.State.get name) in
<p>"Name: " (label ())</p>
```

A hole runs one time when it is mounted, and again after each change of a
State that it read. A hole whose first run reads no State never runs
again, and the browser keeps nothing in the scheduler for it; it keeps its
markers, as any hole. A read in a branch that the first run does not take
is no read. An effect whose first run reads no State is not kept either.

A component tag and a plain call are different in a hole:

- A component tag, `<View />`, inside a hole runs its body untracked. The
  hole does not run the body again when a State that the body reads
  changes, so a State that the body makes stays. The props are read by the
  hole around the tag.
- A plain call, `(view ())`, belongs to the hole that contains it. When the
  call reads a State, a change runs `view` again, and a State that `view`
  makes is made again. Use a tag for a part that makes a State. A tag
  inside the body of `view` is not untracked.

`Yuka.hole (fun () -> ...)` makes a hole by hand, for example in code
without mlx.

A hole that returns elements, not text, removes its old elements and
creates new ones each time it runs. Keep such a hole small, or read the
State deeper in the tree, so that less is created again.

## Reads that run one time

A `State.get` that runs while a component builds its markup reads the
value one time. The body does not run again, so the page never shows a
change. The ppx reports such a read as a compile error:

```
Yuka: this State.get runs one time and never updates. Read it in markup, a memo or an effect, or use State.peek.
```

The ppx checks two places:

- The body of a component: a function bound to `make` at the top of a
  file or of a module, as in `let make ~count () = ...` or
  `let[@client] make ...`, whose result contains an HTML or component
  tag. The tag `<Counter />` calls `Counter.make`. The ppx has no other
  mark for a component. A `make` whose result has no tag, such as
  `let make s = State.get s * 2`, is not checked, and in
  `let rec make () = ... and view () = ...` only `make` is checked.
- The row function of `Yuka.each` or `Yuka.each_array`: a row renders
  untracked, also inside a hole.

In these two places, a `State.get` is correct only inside:

- markup: a child or an attribute value of an HTML tag, which is a hole;
- a function: an event handler, a helper such as
  `let label () = ...`, `State.memo`, `Effect.after`, `Effect.before`,
  `Yuka.hole`, the input of `Remote.make`, or any other `fun`;
- `lazy`.

| Error | Fix |
|---|---|
| `let n = State.get count in <p>(Yuka.int n)</p>` | `<p>(Yuka.int (State.get count))</p>`, or a memo |
| `if State.get open_ then <A /> else <B />` as the body result | `(Yuka.hole (fun () -> if State.get open_ then <A /> else <B />))`, or make the `if` a child of an HTML tag |
| `<Label text=(State.get name) />` | `<Label text=name />`, and read `name` in `Label` |
| `(fun item -> let on = State.get sel = item.id in <li class_=(if on then "on" else "")> ... </li>)` in `Yuka.each_array` | `(fun item -> <li class_=(if State.get sel = item.id then "on" else "")> ... </li>)` |

A prop of a component tag is not a hole. A `State.get` in a prop is an
error, also in `value` of `Yuka.Context.Provide`, `async` of
`Yuka.Await`, `status` of `Yuka.Show` and the props of an island in
`Yuka.Client`:

```
Yuka: a prop reads one time; pass the State (<Label text=name />), or use State.peek.
```

This is an error in every place, also when the tag is inside a hole or
`Yuka.hole`: there a change builds the whole component again. A prop that
is a function, such as `on_pick=(fun () -> Yuka.State.get sel)` or
`read=Yuka.State.get`, is correct, because the read runs later. A component that takes a value
that changes takes a `State.read`.

To read one time on purpose, use `State.peek`. The top level of a module
runs one time by design and is not checked. On the server every read is
one time: a `State.get` in a server-only `make` is an error too, so use
`State.peek` there.

The check finds `Yuka.State.get`, and `State.get` in a file that has
`open Yuka` or `module State = Yuka.State`, by name. In a file without
them, `State` is a module of the project and is not checked. The ppx also
uses these names to choose its output. So another name for `Yuka.State`
is an error: `open Yuka.State`, `Yuka.State.(...)`,
`let open Yuka.State in`, `include Yuka.State`, `module S = Yuka.State`
and `let module S = Yuka.State in`, and after `open Yuka` also
`open State` and `module S = State`. The alias
`module State = Yuka.State` is correct. An interface (`.mli`) has no
reads, so it can open `Yuka.State`.

```
Yuka: module S = Yuka.State hides State.get from the ppx. The ppx optimizes and checks reads by the exact names Yuka.State.get and State.get, so a read through S is not seen, and a read that runs one time is not reported. Write Yuka.State.get or State.get.
```

The check does not see:

- a read inside a function of another file, or inside a helper that the
  body calls outside markup (`let n = label () in`);
- a read in a function that is not `make`, such as `let view () = ...`,
  or in a `make` whose result has no tag.

## Keyed lists

Use `State.List.make` for a list you edit one item at a time. Give it a
function that returns a unique, stable string for each item. `Yuka.each`
passes the row function an ordinary writable State:

```ocaml
let[@client] make () =
  let counts = Yuka.State.List.make ~key:fst [ ("apples", 2); ("pears", 3) ] in
  let increment (name, n) = (name, n + 1) in
  <ul>
    (Yuka.each counts (fun count ->
       let name, _ = Yuka.State.peek count in
       <li>
         (Yuka.text name)
         <button on_click=(fun _ -> Yuka.State.update count increment)>
           (Yuka.int (snd (Yuka.State.get count)))
         </button>
       </li>))
  </ul>
```

Clicking the apples button updates its text without walking the list or
recreating either button. The name is the key, so it is safe to read it
once with `peek`. `State.set` and `State.update` reject a change of key.

- `State.List.insert counts ("plums", 1)` appends. Give `~before:"pears"`
  to insert before pears. `State.List.move_before counts "pears" ~before:"apples"`
  moves a row and keeps its State and DOM nodes.
- `State.List.remove counts "pears"` detaches the State. Inserting that
  key again creates a new State.
- `State.List.reset counts values` takes a whole list in one batch and
  keeps the States for keys still present. Pass `~equal:( = )` to
  `State.List.make` to skip writes for rebuilt values with equal contents.
- `State.List.find counts "apples"` returns `Some count` or `None`.
  `State.get (State.List.items counts)` gives the ordered list of States.
  Both track membership and order. Read `State.get count` to track its value.

Structural edits can scan the list. A duplicate key or missing target
raises `Invalid_argument` before the edit takes effect.

### Rendering array snapshots

Use `Yuka.each_array` when you already have a function returning an array,
for example the result of a filter. It passes the value to the row function:

```ocaml
(Yuka.each_array ~key:(fun (issue : Issue.t) -> issue.id)
   (fun () -> Array.of_list (Yuka.State.get issues))
   (fun (issue : Issue.t) -> <li>(Yuka.text issue.title)</li>))
```

A row whose key stays keeps its nodes, and renders again only when
`equal` says its item changed (default: identity, `==`). Give
`~equal:( = )` for items that are rebuilt with the same content. Of two
items with the same key, only the first shows. `each_array` keeps the items,
not the array: to show a change, give a new array.

The view of one item runs one time for each row. Read a State in its
markup, not at its top: see [Reads that run one time](#reads-that-run-one-time).

## Memos

`State.memo compute` is a value computed from other States. Use it when a
computation is costly, or when several readers need the same result.

```ocaml
let visible =
  Yuka.State.memo (fun () ->
      List.filter (matches (Yuka.State.get filter)) (Yuka.State.get issues))
```

- A memo is read-only: `State.set` on it does not compile.
- A memo computes one time when you create it. After that it computes
  again only when a State it read changed and something reads the memo. A
  memo that nothing reads does no work.
- A memo has the same change test as a State. When it computes a value
  equal to the old one, its readers do not run.
- A reader never sees a memo that is out of date. In the example at the
  top, no code can observe the new `count` together with the old `double`.

## Async memos

`Yuka.Async.memo compute` is a memo of a value that loads. `compute` gives
a `('a, Yuka.Status.error) result Yuka.Async.t`, which is the result type of
`Yuka.Action.call`. The memo gives a read-only State of a `Yuka.Status.t`:

```ocaml
let results =
  Yuka.Async.memo (fun () -> Yuka.Action.call search (Yuka.State.get filter))
```

For a local computation, use `Yuka.Async.map Result.ok`.

- `compute` runs one time when you create the memo, and again when a State
  that it reads changes.
- Only the latest run writes the status. When the filter changes two
  times, the answer of the older run does not show, also when it comes
  last.
- The next run, or the disposal of the owner of the memo, aborts a query
  `Action.call` of an older run.
- The status starts as `Loading None`. While a new run loads, it is
  `Loading (Some last)`, so the old data stays on the page. `Error error`
  gives `Failed`; a failed `Async` or an exception in `compute` gives
  `Failed` with `Server`, and the message goes to the log.
- `?equal` compares the data of two `Ready` values: equal data is not a
  change.
- In a server render, `compute` runs one time. Inside an island, the
  answer of a query `Action.call` is written in the page, and the first
  run in the browser reads it with no request. When the server still
  streams that answer, the first run
  waits for it. It sends the request only if the page ends with no
  answer.
- The abort and the answer in the page are for an `Action.call` that
  `compute` starts before it returns. A call that starts later, in the
  callback of `Async.bind`, runs in the browser again and is not aborted;
  an old result still does not show.

`Yuka.Remote.invalidate` and `Yuka.Server.Action.invalidate` do not run the
memo again. For a query that they name, use `Yuka.Remote.make`.

Read the status with `<Yuka.Show>` (see `data.md`, "Show a status").
To change the page one time when many memos load, put them under a
`<Yuka.Pending>` (see `data.md`, "Wait for many values: Pending").

## Selectors

`State.select source` gives a function `is_selected` such that
`is_selected key` is `true` when the value of `source` is `key`. It is
Solid's `createSelector`. Use it when many rows ask "is this row the
selected one?".

```ocaml
let selected = Yuka.State.make "" in
let is_selected = Yuka.State.select selected in
...
(Yuka.each_array ~key:(fun (issue : Issue.t) -> issue.id)
   (fun () -> Array.of_list (Yuka.State.get issues))
   (fun (issue : Issue.t) ->
     <li>
       (Yuka.text (if is_selected issue.id then "> " else ""))
       (Yuka.text issue.title)
     </li>))
```

- A hole, memo or effect that calls `is_selected key` runs again only when
  the answer for `key` changes. A change of `selected` from one row to
  another runs two holes, not one per row.
- Keys compare as the default `equal` of `State.make`: ints, chars,
  bools, strings and constant constructors by value, records by
  identity, so two equal records are two keys. Do not use an option as a
  key: the browser compiles `Some id` to `id`, so `is_selected (Some id)`
  is `true` in the browser and `false` on the server. A `nan` key is
  never selected.
- In markup, a call to `is_selected` is a hole, as any call the ppx
  cannot prove constant. Outside markup, read it in a memo, an effect or
  `Yuka.hole`.
- Make the selector where you make a State, not inside a hole. When its
  owner goes away, it stops.
- Outside a hole, a memo and an effect, and on the server,
  `is_selected key` only reads `source`.

## Deferred State

`State.deferred source` is a read-only copy of `source` that changes after
the next paint. Use it when a click must show at once, but part of the page
is slow to update.

```ocaml
let filter = Yuka.State.make All in
let shown = Yuka.State.deferred filter in
```

The filter chips read `filter` and the chart reads `shown`. A click writes
`filter`. The chips update and the browser paints them. Then `shown` takes
the new value and the chart updates.

- It starts with the value of `source`.
- After a change of `source`, it waits for the next frame, then the browser
  paints, then it takes the latest value of `source`. Values in between are
  skipped.
- A change of `source` in a `Browser.on_frame` handler waits for the paint
  of that frame.
- All deferred States that wait change in one batch, so a reader of
  several of them runs one time.
- A change of `source` that comes after the frame and before the slow
  update joins that update.
- The slow update is not shorter, and Yuka cannot stop it. It only comes
  after the paint of the fast one.
- When its owner goes away, a waiting change is dropped.
- A tab in the background gets no frame, so the change waits until the tab
  shows again.
- On the server it has the value of `source`, so the HTML is the same as
  without it.

## Deferred part of the page

`<Yuka.Deferred>` does the same for a part of the page, with no copy of each
State. Everything in it updates after the next paint.

```ocaml
<div>
  <Chips filter />
  <Yuka.Deferred> <Chart filter range /> </Yuka.Deferred>
</div>
```

A click writes `filter`. The chips update and the browser paints them. Then
the chart updates, with the latest `filter` and `range`.

- The children mount at once: the first run of a hole or an effect is not
  late.
- After that, a hole or an effect made in the children runs again after
  the paint, as a deferred State changes. All of them, in every
  `Yuka.Deferred`, run in one batch.
- A write in the children is not late, for example in an event handler.
  Only what the children read is.
- A memo made in the children computes when something reads it. With no
  reader outside, it waits too.
- `Yuka.Browser.focus` and `Yuka.Browser.scroll_into_view` wait for the late
  update when the element is not in the page yet.
- The slow update is not shorter, and Yuka cannot stop it.
- On the server the children render as without it, so the HTML is the same.

Use `State.deferred` when the slow reader is not a part of the page, for
example one effect.

## Effects

An effect connects a component to something outside Yuka: the DOM, a
timer, a socket, a browser API, a log. There are two kinds. They differ
only in when they run.

`Effect.after body` runs `body` after the DOM is up to date, and again each time
a State it read changes. Use it for most effects.

- The first run comes after Yuka puts the elements of the component in
  the page, so `body` can find them.
- A later run comes after the holes, the lists and the `Effect.before`
  effects of the same change, so `body` sees the new DOM.

`Effect.before body` runs `body` at once, in the component body, before the
elements of the component exist. Use it for a value that the markup of the
component needs. A later run comes in the same round as the holes and the
lists of the same change, before the `Effect.after` effects. A hole or a
list of the same component can run before it, so do not use it to read the
DOM before a change.

`~cleanup` receives the result of the previous run. Yuka calls it before
the next run and when the component is removed. Here `connect` and
`close` are your own functions:

```ocaml
Yuka.Effect.after ~cleanup:close (fun () -> connect (Yuka.State.get room))
```

When `room` changes, Yuka closes the old connection and opens a new one.
When the component is removed, Yuka closes the last connection. When Yuka
removes the component before the first run, the effect never runs.

`Effect.on_change state handler` calls `handler ~prev ~next` when `state` changes, with the
timing of `Effect.after`. It does not call `handler` for the first value.

To read a State in an effect without a re-run when it changes, use
`State.peek`, or wrap the code in `State.untrack`.

Do not use an effect to copy one State into another. Use a memo. An effect
that writes a State it reads runs again and again. After 100 rounds Yuka
stops and raises `Failure`.

## When updates run

A write updates the page before `State.set` returns. Yuka does the work in
rounds. In a round, the holes, the lists and the `Effect.before` effects
that read the State run first. The `Effect.after` effects run when none of
them is left. A write inside an effect starts a new round.

`Yuka.batch body` delays that work to the end of `body`, so readers run one time
for several writes:

```ocaml
Yuka.batch (fun () ->
    Yuka.State.set first "Ada";
    Yuka.State.set last "Lovelace")
```

Each event handler already runs in a batch. Two writes in one `on_click`
update the page one time. `Yuka.render` and hydration also run in a batch,
so a write in a component body updates the page when the render ends.

The first run of an `Effect.after` effect also waits for the end of the
batch or the update that creates it. Outside both, for example at the top
level of `Yuka.with_owner`, it runs at once.

`Yuka.Browser.on_frame handler` calls `handler` before each repaint, in a
batch, until its owner is disposed. Call it in an effect: when the effect
runs again or its component goes away, the calls stop. This effect animates
while `playing` is true:

```ocaml
Yuka.Effect.after (fun () ->
    if Yuka.State.get playing then
      Yuka.Browser.on_frame (fun time -> Yuka.State.set angle (time /. 10.)))
```

`Yuka.Browser.now ()` gives the time on the same clock, in milliseconds.

A `State.deferred` changes later than the rest: after the next paint, in
its own batch. See [Deferred State](#deferred-state). The effects in a
`<Yuka.Deferred>` run again in that batch too. See
[Deferred part of the page](#deferred-part-of-the-page).

`Yuka.view_transition body` runs `body` in a batch inside
`document.startViewTransition`, so the browser animates from the old page
to the new page. Give each element that must move on its own a name with
`Yuka.view_transition_name`, a declaration for its `style`. This list
animates its rows to their new places when it is sorted:

```ocaml
<button
  on_click=(fun _ ->
    Yuka.view_transition (fun () ->
        Yuka.State.update items (List.sort compare)))>
  "Sort"
</button>
<ul>
  (Yuka.each_array ~key:Fun.id
     (fun () -> Array.of_list (Yuka.State.get items))
     (fun id -> <li style=(Yuka.view_transition_name ("row-" ^ id))>(Yuka.text id)</li>))
</ul>
```

`body` runs later, when the browser calls it, and an exception in it is an
uncaught error. Where the browser has no view transitions, and on the
server, `Yuka.view_transition body` is `Yuka.batch body`. The name must
start with a letter or `_`, and contain only letters, digits, `_` and
`-`. Two elements with the same name make the browser skip the
animation; the update still applies.

`~exit` of `Yuka.each`, `Yuka.each_array` and `<Yuka.Show>` keeps content
on the page while it animates out. When a row goes away, or the content
of `Show` changes, the browser calls `exit` with the element and removes
it when the `Async` that `exit` gives settles. This list fades out a
removed row with the Web Animations API, in a Melange module:

```ocaml
type animation

external animate : Web.DOM.element -> < opacity : float array > Js.t -> float -> animation
  = "animate" [@@mel.send]

external on_finish : animation -> (Yuka.Event.t -> unit) -> unit = "onfinish" [@@mel.set]

let fade_out el =
  let async, resolve, _ = Yuka.Async.make () in
  on_finish (animate el [%mel.obj { opacity = [| 1.; 0. |] }] 200.) (fun _ -> resolve ());
  async

let make ~items () =
  <ul>
    (Yuka.each ~exit:fade_out items (fun item -> <li>(Yuka.text (Yuka.State.get item))</li>))
  </ul>
```

With CSS, add a class in `exit` and settle the `Async` on `animationend`.

- Until the `Async` settles, the row is live: its holes update and its
  handlers run. Then Yuka removes it and stops its effects.
- `Done` and `Failed` both remove the row. An exception in `exit` removes
  it at once, and a dev build writes the exception to the console.
- Only a row of one element waits. A row of more than one node goes at
  once, and `exit` does not run.
- An item that comes back with the same key during its exit gets a new
  row. The old row goes when its `Async` settles.
- When the list itself goes away, its exiting rows go at once.
- In `Show`, the new content shows at once, next to the old content.
- The server does not call `exit`.

## Lifetime

Effects and memos belong to the component, hole or list row that created
them. When Yuka removes that part of the page, it stops its effects, runs
their cleanups and drops its memos. An effect created inside another
effect is stopped before the outer effect runs again.

`Yuka.with_owner body` runs `body` and returns a function that stops everything `body`
created. Use it for effects that must live outside a component.

## Debug names

Give a name to a State, an effect or an owner to find it in dev messages:

```ocaml
let room = Yuka.State.make "lobby" |> Yuka.State.debug_name "room"

let (), stop =
  Yuka.with_owner (fun () ->
      Yuka.owner_debug_name "Chat";
      Yuka.Effect.after
        (Yuka.Effect.debug_name "sync_room" (fun () -> connect (Yuka.State.get room))))
```

In a dev build, the console shows these messages for a named State or
effect:

- ``[yuka] effect `sync_room` in `Chat` raised an exception``, with the
  exception, when the body raises. A named memo gives the same message
  with `State` in place of `effect`, one time for each compute that raises.
- ``[yuka] effect `sync_room` keeps changing a State it reads``, when Yuka
  stops after 100 rounds.
- ``[yuka] State `room`: State.get with nothing tracking it, ...``, for a
  read in a component body that runs one time.

The owners are the named owners around the effect, from the outside in,
as ``in `Page` > `Chat` ``. `Yuka.owner_debug_name` names the current
owner: that of a `with_owner` body, an effect, a hole, a list row, an
island or a `render` tree. A component has no owner of its own, so a call
in a component body names the owner around the component. A State
or effect with no name gives the messages it gave before. The exception
goes on as before.

A production bundle (`__YUKA_DEV__` defined as `false`) keeps no name.
The names cost no bytes there when you do not call these functions.

## Trace

To see why an effect runs, start the trace:

```ocaml
let () = Yuka.Dev.trace true
```

In a dev build, while the trace is on, `console.log` gets a line before
each run of an effect, and a line when an island starts and stops:

```
[yuka] island Chat #i1 starts
[yuka] effect `sync_room` in `Chat` runs for the first time
[yuka] effect `sync_room` in `Chat` runs: State `room` changed
[yuka] effect #42 runs: State #7 changed
[yuka] island Chat #i1 stops
```

The line gives the State whose write made the effect run. When an effect
reads a memo, it gives the State that made the memo change. When one
batch writes more than one State that the effect reads, it gives the
first write. The names come from [Debug names](#debug-names). A State or
effect with no name shows as `State #n` or `effect #n`, where `n` is a
number that Yuka gives each one. The holes, attributes and lists of the
markup also update in effects, so they also show as `effect #n`.

`Yuka.Dev.trace false` stops the trace. Call `Yuka.Dev.trace true`
before `Yuka.render` to see the islands start. In a production bundle,
`Yuka.Dev.trace` does nothing.

## Dev panel

In dev mode (`~dev:true` in the server config, as `yuka dev` sets it),
each page has a **Yuka** button at the bottom right. Click it to open
the panel. The panel shows each island that runs on the page, with its
States and their current values, under the named owners that hold them:

```
Chat #i1
  `Chat`
    State `room` = "lobby"
    State #12 = {name: "ada", tags: ["a", "b"]}
  `Chat` > `Composer`
    State `draft` = ""
```

The values update while the page runs. The panel shows a memo with its
current value, and drops a State when its owner is disposed. The names
come from [Debug names](#debug-names). A State with no name shows as
`State #n`. Yuka also makes States for its own use, for example for the
status of an `Async` or a form, so some `State #n` lines can come from
Yuka. The panel shows the value as the browser keeps it: a record as
`{field: value}`, a list or an array as `[a, b]`, `None` as `None`, and
`Some x` as `x`. A constructor shows as a number, or as an object with
`TAG`.

A production bundle (`__YUKA_DEV__` defined as `false`) keeps no list
of islands or States, and the server does not add the button.

## Context

A context gives a value to every component below one place of the page,
with no argument on the components between. Make the context one time, at
the top of a module, and write its type:

```ocaml
let theme : Theme.t Yuka.State.read Yuka.Context.t = Yuka.Context.make ~name:"theme" ()
```

Give a value with the `<Yuka.Context.Provide>` tag:

```ocaml
let page () =
  <Yuka.Context.Provide context=theme value=dark>
    <Layout> <Save /> </Layout>
  </Yuka.Context.Provide>
```

Read it in a component below:

```ocaml
module Save = struct
  let make () =
    let theme = Yuka.Context.get_exn theme in
    <button class_=(Theme.button (Yuka.State.get theme))> "Save" </button>
end
```

`Yuka.Context.get` gives `None` when no component above gave a value.
`Yuka.Context.get_exn` raises `Invalid_argument` with the name of the
context. The nearest `Provide` above wins.

The value is fixed. To give a value that changes, give a State, as above.
A change then runs the holes that read the State, and no component runs
again.

Call `get` in the component body and keep the result. A timer and an
`Async` callback run outside the page, so `get` gives `None` there.

Without mlx, `Yuka.Context.provide theme dark (fun () -> children)` is the
same as the tag. `Yuka.Context.provide_all [ Yuka.Context.bind a x;
Yuka.Context.bind b y ] (fun () -> children)` gives several values in one
call.

The tag passes its children as a function, so the components inside it run
after the value is given. A component that receives `children` as an
argument gets them already built: if it calls `provide` around them, their
holes read the value and their component bodies do not. Use the tag at
the place where the children are written.

### Contexts that reach islands

An island reads what a component inside the island gave. A value that the
page gives reaches the islands below it only when the context has a codec:

```ocaml
let theme : Theme.t Yuka.Context.t =
  Yuka.Context.make ~name:"theme" ~codec:Theme.codec ()
```

The server writes the value into the HTML one time for each `Provide`, the
first time it prints an island below it. In the browser, the first
`Yuka.Context.get theme` in an island decodes that value, so hydration
shows what the server printed. Islands under the same `Provide` share the
decoded value. A context with a codec needs a `~name` of `a-z`, `0-9`, `.`,
`_` and `-`; it is the key of the value in the HTML, so give each context
its own name. `make` raises `Invalid_argument` without one.

Everybody who loads the page can read the value. Do not give a secret, and
do not use it to decide what a user may do: guards, loaders and actions
check the user from the request again.

A context without a codec does not reach an island: `get` gives `None`
there, and `get_exn` says that the context has no codec.

A value that must follow a client navigation is a State, with
`Yuka.Codec.state`:

```ocaml
let user : User.t Yuka.State.read Yuka.Context.t =
  Yuka.Context.make ~name:"user" ~codec:(Yuka.Codec.state User.codec) ()
```

The browser keeps one State for each `Provide`. When a client navigation
renders that `Provide` again with a new value, the State gets the value
before the new islands start, so an island that keeps running (in a layout)
shows it, and only the holes that read the State run again. With a plain
codec, an island keeps the value of its first read.

The route of the page is such a context; read it with `Routes.current`. See
[Router](router.md).

## On the server

The server calls the component one time to print HTML.

- A hole prints its current value.
- A memo computes one time.
- `Effect.after`, `Effect.before` and `Effect.on_change` do nothing: the
  body and the cleanup do not run. Code that needs the browser belongs in an effect or an
  event handler.

A State that you create inside a component is new for each request. A
State at the top level of a module is different: the server process has
one copy for every request. If a request wrote it, one user could see the
data of another.

```ocaml
let dialog_open = Yuka.State.make false
```

The browser accepts this State. On the server, Yuka counts a State as
module-level when it was made before the first server render or request.
After that point, `State.set` or `State.update` on such a State raises
`Invalid_argument`. A read is allowed, so a render can show its value.
Writes before the first render or request are allowed, for example to set
a start value.

When only the browser writes the State (event handlers and effects), the
server never writes it, and every request sees its first value. In all
other cases, create the State inside a component.
