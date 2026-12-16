# Effects

An effect runs your code when a State changes. Use one when the value of a
State must reach something that Yuka does not own: a key listener on the
window, a socket, a chart library, `localStorage`, the focus of the page.

Most components need no effect. A hole updates the markup, a memo computes
a value from other values, and an event handler answers a click. If one of
those three can do the work, use it. [Before you write an
effect](#before-you-write-an-effect) shows the usual cases.

This page is for a reader who knows [State and memos](state.md). The exact
API is the `Effect` module in
[`src/yuka.mli`](https://github.com/davesnx/yuka/blob/main/src/yuka.mli).

## A first effect

```ocaml
let[@client] make () =
  let count = Yuka.State.make 0 in
  Yuka.Effect.after (fun () ->
      Yuka.Console.log ("count is " ^ Int.to_string (Yuka.State.get count)));
  <button on_click=(fun _ -> Yuka.State.update count succ)>
    (Yuka.int (Yuka.State.get count))
  </button>
```

The console shows `count is 0` when the component is in the page. Each
click adds a line: `count is 1`, `count is 2`.

You do not write a list of dependencies. Yuka runs the function, records
each State that it reads with `State.get`, and runs it again when one of
them changes.

## What an effect follows

Yuka makes the record again on each run, so an effect follows only the
States that its last run read:

```ocaml
Yuka.Effect.after (fun () ->
    if Yuka.State.get online then announce (Yuka.State.get room))
```

While `online` is `false`, the effect does not reach `room`, and a change
of `room` does not run it. When `online` becomes `true`, the effect runs,
reads `room`, and follows both.

- A read in a function that the effect calls counts too.
- A write of the same value is not a change, so it runs nothing. See
  [State](state.md#state) for the test.
- An effect that reads no State runs one time. Use it for work to do when
  the component appears. Its cleanup still runs when the component goes.

### Read without following

`State.peek` reads a State and does not follow it. This effect sends a
message when `sent` changes, with the name of that moment. A change of
`name` alone sends nothing:

```ocaml
Yuka.Effect.after (fun () ->
    send ~author:(Yuka.State.peek name) (Yuka.State.get sent))
```

`State.untrack` does the same for a whole function. Use it around code
that reads States you cannot see, such as a callback that you receive.

### Reads that come later

Yuka records the reads that happen while the function runs. A callback that
runs later, from a timer, an event or the answer of a request, is outside
that time, so its reads are not recorded. Read the State first, and use the
value in the callback:

```ocaml
Yuka.Effect.after (fun () ->
    let room = Yuka.State.get room in
    on_message (fun message -> show room message))
```

## Clean up

What an effect starts, it must also stop. Give `~cleanup` the function that
stops it. The cleanup receives what the last run returned:

```ocaml
let[@client] make () =
  let room = Yuka.State.make "general" in
  Yuka.Effect.after ~cleanup:close (fun () -> connect (Yuka.State.get room));
  <button on_click=(fun _ -> Yuka.State.set room "random")>
    (Yuka.text (Yuka.State.get room))
  </button>
```

`connect` and `close` are your own functions. `connect` returns the
connection, and `close` takes it. With a log in each of them, one click and
then the end of the component print:

```
open general
close general
open random
close random
```

The cleanup runs before each new run and when the component goes, so two
connections are never open at the same time. If the component goes before
the first run, neither the effect nor the cleanup runs.

When `start` returns the function that stops it, as many browser APIs are
wrapped, the cleanup calls it:

```ocaml
Yuka.Effect.after ~cleanup:(fun stop -> stop ()) (fun () -> start ())
```

In a cleanup, read a State with `State.peek`. A `State.get` in a cleanup
that runs before a new run is recorded as a read of that run, so the effect
follows that State too.

### Functions that clean up after themselves

`Yuka.Browser.on_window`, `Yuka.Browser.on_frame` and `Yuka.Browser.block`
stop when the effect that called them runs again or goes away. They need no
`~cleanup`. `Yuka.Browser.on_visible` does not: it returns its stop
function.

## When an effect runs

There are two kinds of effect. They differ only in when they run.

| | First run | Later runs |
|---|---|---|
| `Effect.after` | when the elements of the component are in the page | after the DOM shows the change |
| `Effect.before` | at once, in the component body, before its elements exist | with the holes and lists of the same change, before the `after` effects |

Use `Effect.after`. Reach for `Effect.before` only when the markup of the
component needs a value that the effect writes.

Here is a counter with both, and a log in the body and in the click
handler:

```ocaml
let[@client] make () =
  let count = Yuka.State.make 0 in
  log "body";
  Yuka.Effect.after (fun () -> log ("after " ^ Int.to_string (Yuka.State.get count)));
  Yuka.Effect.before (fun () -> log ("before " ^ Int.to_string (Yuka.State.get count)));
  <button on_click=(fun _ -> Yuka.State.update count succ; log "end of the handler")>
    (Yuka.int (Yuka.State.get count))
  </button>
```

The first render, and then one click, print:

```
body
before 0
after 0
end of the handler
before 1
after 1
```

The effects wait for the end of the handler, because each event handler
runs in a [batch](state.md#when-updates-run). Two writes in one handler run
an effect one time. Outside a batch, the effects run before `State.set`
returns.

All of this happens before the browser paints. An `Effect.after` can
measure or change the DOM and the user does not see the step in between. It
also means that slow code in an effect delays the paint. For work that can
come after the paint, read a [deferred State](state.md#deferred-state).

Do not depend on the order of two effects of the same kind. In one
component, the one created last usually runs first. When a step must come
after another, put both in one effect, or [one inside the
other](#effects-inside-effects).

Do not use `Effect.before` to read the DOM before a change. A hole of the
same component can run before it.

## React to a change

`Effect.on_change state handler` calls `handler ~prev ~next` when `state`
changes, and not for the first value. This editor saves what the user
types, and does not save the draft that it starts with:

```ocaml
let[@client] make ~(draft : string) () =
  let text = Yuka.State.make draft in
  Yuka.Effect.on_change text (fun ~prev:_ ~next -> save next);
  <textarea value=(Yuka.State.get text)
    on_input=(fun event -> Yuka.State.set text (Yuka.Event.target_value event)) />
```

It runs at the time of `Effect.after`. It follows only `state`: the handler
can read other States with `State.get`, and they do not run it again.

## Examples

### Listen for a key while a menu is open

```ocaml
Yuka.Effect.after (fun () ->
    if Yuka.State.get opened then
      Yuka.Browser.on_window "keydown" (fun event ->
          if Yuka.Event.key event = "Escape" then Yuka.State.set opened false))
```

The listener exists only while `opened` is `true`. When the menu closes,
the effect runs again and Yuka removes the listener.

### Move the focus to a new element

```ocaml
Yuka.Effect.after (fun () ->
    if Yuka.State.get opened then Yuka.Browser.focus "search");
<div>
  <button on_click=(fun _ -> Yuka.State.set opened true)>"Search"</button>
  (if Yuka.State.get opened then <input id="search" /> else Yuka.text "")
</div>
```

The `<input>` does not exist before the click. The effect runs after the
hole creates it, so `focus` finds it.

### Animate

`Yuka.Browser.on_frame handler` calls `handler` before each repaint, in a
batch. This effect animates while `playing` is `true`:

```ocaml
Yuka.Effect.after (fun () ->
    if Yuka.State.get playing then
      Yuka.Browser.on_frame (fun time -> Yuka.State.set angle (time /. 10.)))
```

`Yuka.Browser.now ()` gives the time on the same clock, in milliseconds.

### Drive a JavaScript library

A chart must be created one time and updated many times. Use two effects,
one inside the other:

```ocaml
Yuka.Effect.after ~cleanup:Chart.destroy (fun () ->
    let chart = Chart.create "sales" in
    Yuka.Effect.after (fun () -> Chart.update chart (Yuka.State.get totals));
    chart);
<div id="sales" />
```

The outer effect reads no State, so it creates one chart. The inner effect
follows `totals` and updates that chart. When the component goes, Yuka
calls `Chart.destroy`.

`Chart` is your own module with the bindings. The shared library also
compiles for the server, so the module needs a native version, even if
nothing calls it. The Async demo does this for
[`Scroll_lock`](https://github.com/davesnx/yuka/tree/main/demo/async-feed/shared):
one `.mli`, one `.melange.ml` with the bindings, and one `.ml` that does
nothing.

### Show a value that only the browser knows

The server does not know the time zone of the user. Print a value that is
correct everywhere, and replace it when the component is in the browser:

```ocaml
let[@client] make ~(time : int) () =
  let ready = Yuka.State.make false in
  Yuka.Effect.after (fun () -> Yuka.State.set ready true);
  <time>(Yuka.text (if Yuka.State.get ready then local time else utc time))</time>
```

The effect does not run on the server, so the HTML has the UTC time, and
the first render in the browser agrees with it. Then the effect writes
`ready` and the text changes. `local` and `utc` are your own functions.

## Before you write an effect

### A value that comes from other values is a memo

```ocaml
(* Do not do this *)
let double = Yuka.State.make 0 in
Yuka.Effect.after (fun () -> Yuka.State.set double (Yuka.State.get count * 2));
```

Now there are two copies of one fact, and for a moment they disagree. An
effect that prints both, when `count` goes from 1 to 5, prints `5/2` and
then `5/10`. With a memo, no code can see `5/2`:

```ocaml
let double = Yuka.State.memo (fun () -> Yuka.State.get count * 2) in
```

### The answer to a click belongs in the handler

```ocaml
(* Do not do this *)
Yuka.Effect.after (fun () -> if Yuka.State.get submitted then send ());
<button on_click=(fun _ -> Yuka.State.set submitted true)>"Send"</button>
```

The State `submitted` exists only to carry the click to the effect. Call
the function where the click happens:

```ocaml
<button on_click=(fun _ -> send ())>"Send"</button>
```

### Data from the server is a Remote

An effect can call an action, and Yuka aborts the old request of a query
when the effect runs again. But then the loading state, the errors and the
first render on the server are your work.
[`Yuka.Remote.make`](data.md#remote-data) does all of it. Use an action in
an effect when the answer goes to a State of your own, as in [The
request](data.md#the-request).

### An effect that writes what it reads is a loop

```ocaml
(* Do not do this *)
Yuka.Effect.after (fun () -> Yuka.State.set count (Yuka.State.get count + 1))
```

Each run causes the next one. After 100 rounds Yuka stops and raises
`Failure`:

```
Yuka: an effect or a memo keeps changing a State it reads (more than 100 update rounds in one flush)
```

A write in an effect is correct when the value comes from outside, such as
a size, a message of a socket, or the time of a frame.

## Effects inside effects

An effect created inside another one belongs to it. Before the outer effect
runs again, Yuka stops the inner one and runs the cleanups, the inner one
first. The inner effect can run again alone, as in the chart above.

In the same way, an effect belongs to the component, the hole or the list
row that creates it, and stops when Yuka removes that part of the page.

An effect that you create in an event handler, a timer or the callback of a
request belongs to nothing, so it never stops. Create effects in the body of a component or in another effect, and let the
handler write a State that the effect reads.

When an effect must live outside a component, create it in
`Yuka.with_owner`, which returns the function that stops it:

```ocaml
let (), stop = Yuka.with_owner (fun () -> Yuka.Effect.after sync) in
```

## Errors

An exception in an effect goes to the nearest
[`<Yuka.Catch>`](data.md#errors-catch) or island around it. Without one,
the other effects of the change still run, and then Yuka raises the first
exception again. The effect is not stopped: it runs again at the next
change of a State that it read.

## On the server

Effects do not run on the server: not the body, not the cleanup. The server
calls the component one time to print HTML, and there is no DOM, no window
and nobody to clean up after. So an effect is the right place for code that
needs the browser. It is the wrong place for a value that the HTML must
have. Compute that in the body, in a memo or in a
[loader](router.md).

## If you know React or Solid

- `Effect.after` is used as `useEffect`, with no dependency array. Its
  time is the one of `useLayoutEffect`: after the DOM changes and before
  the paint.
- The body of a component runs one time, so a function inside an effect
  never holds an old render. `State.get` gives the current value.
- `Effect.after` is close to `createEffect` of Solid 1: one function, and
  its reads are the dependencies. Solid 2 splits it into a function that
  reads and a function that acts, and Yuka does not.
- `~cleanup` takes the place of `onCleanup`, and of the function that a
  React effect returns.
- `Effect.on_change` is `on(state, handler, { defer: true })` of Solid 1.
- `Effect.before` is close to `createRenderEffect`.
- There is no `onMount`. An `Effect.after` that reads no State does that
  work.
