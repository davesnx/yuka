# Getting started

## Install

Yuka is not on opam yet. Pin it from GitHub:

```sh
opam pin add yuka git+https://github.com/davesnx/yuka.git
opam pin add yuka-server git+https://github.com/davesnx/yuka.git
```

`yuka` brings Melange, mlx and the `yuka` command. `yuka-server` runs an
app on its own HTTP/1.1 server ([ache](https://github.com/davesnx/ache)
on Lwt), with signed cookie sessions and the live socket. ache is not on
opam: pin `ache` and `ache-lwt` first, to the `main` branch that
`make pin-list` of the Yuka repository prints. Pin these the same way
when you need them:

- `yuka-dream` runs an app on [Dream](https://github.com/camlworks/dream)
  (`Yuka_dream.handler`), with the same prerender
  (`Yuka_dream.prerender`). See "Run on Dream" below.
- `yuka-tapak` runs an app on [tapak](https://github.com/syaiful6/tapak),
  in direct style on Eio (`Yuka_tapak.handler`). tapak and cows are not
  on opam: pin them at the commits that `make pin-list` of the Yuka
  repository prints.
- `yuka-live-pg` carries live data between server nodes over Postgres
  `LISTEN`/`NOTIFY`. It needs libpq.

Another server needs one small adapter (`Yuka.Server.Adapter`).

For editor support, `opam install ocamlmerlin-mlx`.

## Setup

An app has three parts: shared code that compiles to native and to
JavaScript (components and islands), the server, and the client entry.

```
dune-project
Routes.ml
shared/   dune, counter.mlx, counter.css
server/   dune, pages.mlx, main.ml
client/   dune, main.ml
```

`dune-project` turns on Melange and the mlx dialect:

```
(lang dune 3.16)

(using melange 0.1)

(dialect
 (name mlx)
 (implementation
  (extension mlx)
  (merlin_reader mlx)
  (preprocess
   (run mlx-pp %{input-file}))))
```

`Routes.ml` is the route tree. It is not compiled: `yuka routes` reads it.
`Router.make`, `Router.group`, `Router.route`, `Router.get`,
`Router.post`, `Router.put`, `Router.patch`, `Router.delete` and
`Router.redirect` are the nodes of this file, and
`~page`, `~layout`, `~loader`, `~guard`, `~handler`, `~not_found` and
`~error` name functions of the server:

```ocaml
Router.make ~not_found:Pages.not_found
  [ Router.route Home ~path:"/" ~page:Pages.home ]
```

`shared/dune` builds the shared library in both modes with the ppx, and
writes the shared `Routes` module (the type of the pages, a link function for
each route such as `Routes.home ()`, `Routes.href` and `Routes.find`). `preprocessor_deps` lists the CSS files of `[%yuka.css]`:

```
(library
 (name app_shared)
 (modes native melange)
 (libraries yuka)
 (preprocess
  (pps yuka.ppx))
 (preprocessor_deps
  (glob_files *.css)))

(rule
 (targets routes.ml)
 (action
  (with-stdout-to
   routes.ml
   (run %{bin:yuka} routes --shared --source %{dep:../Routes.ml}))))
```

`shared/counter.css` is a stylesheet of scoped classes:

```css
.button { font-weight: bold; }
```

`shared/counter.mlx` is an island that uses it:

```ocaml
module Css = [%yuka.css "counter.css"]

let[@client] make ~(initial : int) () =
  let count = Yuka.State.make initial in
  <button class_=Css.button on_click=(fun _ -> Yuka.State.update count succ)>
    "Clicks: "
    (Yuka.int (Yuka.State.get count))
  </button>
```

`server/dune` writes the server routes (`Yuka_routes.app`) and the
sheets of every `[%yuka.css]` (`Yuka_css.sheets`). A rule that runs
`yuka css` or `yuka islands` over a directory needs `(sandbox always)`:
without it, the command reads the build directory of `shared`, where
dune deletes and writes other files during the same build, and the build
can fail now and then:

```
(executable
 (name main)
 (libraries app_shared yuka yuka-server)
 (preprocess
  (pps yuka.ppx)))

(rule
 (targets yuka_routes.ml)
 (action
  (with-stdout-to
   yuka_routes.ml
   (run %{bin:yuka} routes --server --shared-module App_shared.Routes
    --source %{dep:../Routes.ml}))))

(rule
 (targets yuka_css.ml)
 (deps
  (source_tree ../shared)
  (sandbox always))
 (action
  (with-stdout-to
   yuka_css.ml
   (run %{bin:yuka} css --dir ../shared))))
```

`server/pages.mlx` has the pages that `Routes.ml` names:

```ocaml
open App_shared

let home () =
  Yuka.Server.page ~title:"Home" (fun () ->
      <main>
        <a href=(Routes.home ())>"Home"</a>
        <Yuka.Client><Counter initial=0 /></Yuka.Client>
      </main>)

let not_found ~path () =
  Yuka.Server.page ~title:"Not found" (fun () ->
      <p>(Yuka.text ("No page at " ^ path))</p>)
```

`server/main.ml` runs the app on the server of `yuka-server`:

```ocaml
let read file = In_channel.with_open_bin file In_channel.input_all

let () =
  let dir = "_build/default/client/out" in
  let assets =
    match
      Yuka.Server.modules ~dir ~entry:"client/main.js"
        ~manifest:(read "_build/default/client/yuka_islands.json")
        ~packages:(Array.to_list (Sys.readdir (Filename.concat dir "node_modules")))
        ~digest:(Yuka.Server.tree_digest dir)
    with
    | Ok assets -> assets
    | Error message ->
        prerr_endline message;
        exit 1
  in
  let config =
    Yuka.Server.config ~assets ~css:Yuka_css.sheets
      ~dev:(Sys.getenv_opt "YUKA_DEV" = Some "1")
      ()
  in
  match Yuka_server.Env.(read (required "YUKA_SECRET" string)) with
  | Error message ->
      prerr_endline message;
      exit 1
  | Ok secret ->
      let sessions = Yuka_server.sessions ~secret () in
      Yuka_server.run ~port:8080 ~sessions config Yuka_routes.app
```

`Yuka_server.run` listens on `127.0.0.1` (`~interface:"0.0.0.0"` for every
address) until SIGINT or SIGTERM. The config has no `~log`, so the
messages of Yuka, and of `Yuka.Console` during a request, go to stderr,
with one line for each request (`~log_requests:false` turns these lines
off).

The secret must have at least 32 bytes.

### Environment variables

`Yuka_server.Env` reads the variables of the app as one typed value, so
the server can check all of them when it starts:

```ocaml
type env = { secret : string; port : int; sentry : string option }

let env =
  Yuka_server.Env.(
    read
      (let+ secret = required "YUKA_SECRET" string
       and+ port = default "PORT" int 8080
       and+ sentry = optional "SENTRY_DSN" string in
       { secret; port; sentry }))
```

- `Error message` has one line for each variable that is not set or not
  valid. It does not show the values.
- For another type, write a `Yuka.Router.Param.make`, as for a
  [path param](router.md#your-own-param-types).
- Browser code cannot read these values: it cannot link `yuka-server`.
  Give a public value to an island as a prop.
- Yuka does not read `.env` files. In a shell, `set -a; . ./.env; set +a`
  puts one in the environment.

### Sessions

`Yuka_server.sessions` keeps the session in a signed cookie
(`yuka-session`), with no store on the server. The live socket and
`/_yuka/csrf` need it; without `~sessions` they answer 500. The secret
signs the cookie and the CSRF tokens:

- Give every process the same secret, keep it across restarts, and keep
  it out of the source code. A new secret ends every session.
- On HTTPS, give `~secure:true`: the cookie gets `Secure` and the name
  `__Host-yuka-session`, so that another subdomain cannot set it.
- A session lives 14 days (`~lifetime`, in seconds) and gets a new cookie
  when less than half of it is left. One session cannot be ended before
  it expires: a stolen cookie is valid until then.
- A page that does not ask for the session or a CSRF token gets no
  `set-cookie`, so it can be cached.

### Cookies and messages for the next page

A guard, a loader, an action or a form action adds a header to its answer
with `Server.Request.add_header`. With `Server.Cookie.set`, the header
sets a cookie:

```ocaml
let remember request theme =
  Result.map
    (Yuka.Server.Request.add_header request)
    (Yuka.Server.Cookie.set ~max_age:31536000 "theme" theme)
```

`Yuka_server.Flash` gives a message to the next page, for example after a
form that redirects. The action sets it, and the loader of the next page
takes it:

```ocaml
(* in the form action *)
Yuka_server.Flash.set sessions request "Saved"

(* in the loader *)
let message = Yuka_server.Flash.take sessions request
```

`set` gives `Error` for a message that does not fit in a cookie. `take`
removes the message. A prefetch does not take it.

### Code before each request

`~before` of the config runs before everything else: pages, handlers,
actions, files and the live socket. `Some response` is the answer, and
`None` lets Yuka answer:

```ocaml
let before request =
  if Sys.file_exists "maintenance" && Yuka.Server.Request.path request <> "/health"
  then
    Yuka.Async.map Option.some
      (Yuka.Server.text ~status:503 "Back soon")
  else Yuka.Async.return None

let config = Yuka.Server.config ~assets ~before ()
```

For a check of some routes, use `~guard` of the route or of its group.

### Your own routes on the server

`Yuka_server.handler` gives a function that answers one request. Write a
function of the same type that answers your routes and calls it for the
rest, and serve it with `Yuka_server.serve` (add `ache` to the
`libraries` of `server/dune`):

```ocaml
let yuka = Yuka_server.handler ~sessions config Yuka_routes.app

let handler connection reqd =
  match (Ache.Request_descriptor.request reqd).target with
  | "/health" ->
      Ache.Request_descriptor.respond_with_string reqd
        (Ache.Response.create `OK) "ok"
  | _ -> yuka connection reqd

let () = Lwt_main.run (Yuka_server.serve ~port:8080 handler)
```

The server has no TLS and no HTTP/2: put a proxy in front for those.

Each answer has an `x-request-id` header. The log line of the request ends
with the same id, and `Yuka_server.request_id request` gives it to the
app. Behind a proxy that sets this header, give `~trust_proxy:true` to
use the id of the proxy.

### Run on Dream

To run the app on Dream, use `yuka-dream` in place of `yuka-server`
(`(libraries app_shared yuka yuka-dream dream)`), and end `main.ml`
with:

```ocaml
  Dream.run @@ Dream.logger @@ Dream.set_secret "change-me"
  @@ Dream.cookie_sessions
  @@ Yuka_dream.handler config Yuka_routes.app
```

The config has no `~log`, so `Yuka_dream.handler` sends the messages of
Yuka, and of `Yuka.Console` during a request, to the Dream log under the
name `yuka`.

### Events of the request cycle

To measure the server, give `~on_event` to the config. The function gets
one `Yuka.Server.event` for each step of a request: `Route` (the router
match), `Guards`, `Loaders`, `Action`, `Render_start`, `Render_end`,
`Stream_end` (the last write of a streamed page) and `Live_connect`. A
`Live.publish` or `Live.changed` gives `Publish`. Each event has the
duration of its step in `seconds`, except `Render_start`, `Live_connect`
and `Publish`. The events of one request have the same `request` value,
so you can group them, or read a trace header with
`Yuka.Server.Request.header`. `Publish` has no `request`.

`Publish` belongs to a live node, not to a config: it starts after the
first request that a handler with `~on_event` gets on that node. Handlers
on one node share the function, and the last config with `~on_event`
wins. To keep them apart, give each handler its own `~node`.

```ocaml
let on_event : Yuka.Server.event -> unit = function
  | Render_end { request; status; seconds; _ } ->
      Printf.eprintf "%s %d %.1f ms\n%!" (Yuka.Server.Request.path request) status (seconds *. 1000.)
  | _ -> ()

let config = Yuka.Server.config ~assets ~on_event ()
```

The function runs on the request path. Keep it short. When it raises an
exception, Yuka logs the exception and the request continues. Without
`~on_event` and `~dev:true`, Yuka does not read the clock for these steps.

With `~dev:true`, a 500 page shows the error message in place of your
`~error` page, and each answer has a `Server-Timing` header with the
durations of the route match, the guards, the loaders, the action and
the render. The Network panel of the browser developer tools shows them.

### Live data on more than one server

With more than one server process, each process joins a bus before it
serves, so that a publish reaches the pages on every process (see
[Data](data.md#nodes-and-the-bus)). Add `yuka-live-pg` and `unix` to the
`libraries` of `server/dune`, and in `main.ml`, before `Yuka_server.run`:

```ocaml
let name = Printf.sprintf "%s-%d" (Unix.gethostname ()) (Unix.getpid ()) in
let bus = Yuka_live_pg.bus ~conninfo:"host=db dbname=app user=app" ~channel:"app_live" () in
Lwt_main.run (Yuka_server.to_lwt (Yuka.Server.Live.use_bus ~name bus));
```

`Yuka_server.run ~sessions config Yuka_routes.app` then uses the default live
node, which is on the bus. The name must be unique to the process.

### Static files and prerender

`~public` serves the files of a directory under a URL prefix, and
`~prerendered` serves the pages that a prerender wrote:

```ocaml
let config =
  Yuka.Server.config ~assets ~css:Yuka_css.sheets
    ~public:[ ("/static", "static") ]
    ~prerendered:"_build/site"
    ()
```

A prerender writes each page whose rules say `~prerender:true` (see
[Router](router.md)) to a directory. It starts from the nodes with no
param, follows the links of each page to other such pages, writes
`404.html`, and copies the client JavaScript and the `public`
directories. A page that uses `Yuka.Live.make` is not written. Run it as
a build step, with the config and app of the server:

```ocaml
match Lwt_main.run (Yuka_server.prerender ~out:"_build/site" config Yuka_routes.app) with
| Ok () -> ()
| Error message ->
    prerr_endline message;
    exit 1
```

Give `~site:"https://example.com"`, the origin of the site, to also
write `sitemap.xml`. It has the absolute URL of each HTML page that the
prerender wrote. Pages that the prerender did not write, files that are
not HTML and `404.html` are not in it. Your static host must serve the
file at `/sitemap.xml`; the request cycle does not serve it from the
`~prerendered` directory.

With `~prerendered`, a `GET` of such a page, with no query, gets its
file after the guards run, and the loaders do not run. In dev mode the
server does not use the files.

`client/dune` builds the browser entry and writes the island registry
(`Yuka_islands`) and its manifest:

```
(melange.emit
 (target out)
 (libraries app_shared yuka)
 (preprocess
  (pps yuka.ppx melange.ppx))
 (module_systems
  (es6 js)))

(rule
 (targets yuka_islands.ml)
 (deps
  (source_tree ../shared)
  (sandbox always))
 (action
  (with-stdout-to
   yuka_islands.ml
   (run %{bin:yuka} islands --dir ../shared))))

(rule
 (targets yuka_islands.json)
 (deps
  (source_tree ../shared)
  (sandbox always))
 (action
  (with-stdout-to
   yuka_islands.json
   (run %{bin:yuka} islands --manifest --dir ../shared))))
```

`client/main.ml` starts the islands and client navigation:

```ocaml
let () = Yuka.render ~islands ()
```

Build, then run the server from the project root and open
`http://localhost:8080`. The server exits when `YUKA_SECRET` is not set:
make a secret of at least 32 bytes once, and keep it across restarts (a
new secret ends every session):

```sh
export YUKA_SECRET="$(openssl rand -hex 32)"
dune build
./_build/default/server/main.exe
```

`yuka dev` rebuilds on change and restarts the server. When only the
server changed, the browser gets the page again as a client navigation
and changes only the markup that is different: the scroll position and
the state of each island that did not change stay. When the client code
changed (a file in an `--assets` directory that is not a `.css` file, with
other content) and each changed JavaScript file is the module of an
island, the browser imports the new modules at a new URL and starts the
islands of those modules again. Then it changes the markup of the page as
above. The other islands and the scroll position stay. A State of a
restarted island starts with its initial value, unless the island keeps
it with `Yuka.Dev.keep`:

```ocaml
let opened = Yuka.State.make false |> Yuka.Dev.keep Yuka.Codec.bool
```

The kept States get the values of the old island in the order of their
`keep` calls. A value that the new codec does not decode, for example
after a change of the type, starts again. The browser reloads the page
when another client file changed, when another client module imports
the changed island module, when the island holds children from the
server or another island, when the tab missed a client build, or when
the change adds, removes or changes an island. `Dev.keep` does nothing in a production bundle.
`yuka dev` starts the server with `YUKA_DEV=1`, so `main.ml` passes
`~dev:true` to the config, and with the environment of the shell, so
export `YUKA_SECRET` first:

```sh
yuka dev --build 'dune build --watch' --assets _build/default/client/out \
  -- ./_build/default/server/main.exe
```

In dev mode, each page has a **Yuka** button at the bottom right. It
opens a panel with the islands of the page and their States. See
[Dev panel](state.md#dev-panel).

For production, bundle the client and define `__YUKA_DEV__` as `false`.
Without the define, the bundle keeps the dev checks. The bundle goes in
the build directory, so make it after the last `dune build` (a build
deletes it). Yuka does not bundle; you run esbuild:

```sh
cd _build/default/client/out/client
esbuild main.js --bundle --minify --format=esm --splitting --outdir=bundle \
  --metafile=../../meta.json --define:__YUKA_DEV__=false
```

`--metafile` writes esbuild's report of the bundle as JSON. esbuild puts a
hash in the name of each chunk, and the server reads the report to find
the chunk of each island and to give the hashed files a long cache time.

A smaller bundle needs two more steps, which the command line of esbuild
cannot do: tell esbuild that the modules of Yuka have no side effects, so
it drops the ones the app does not use, and minify a second time with
[swc](https://swc.rs). On Yuka's demo, with each chunk gzipped, the
command above gives 107.2 KB in all and this script 101.3 KB. Install `esbuild` and `@swc/core` from npm,
save the script as `client/bundle.mjs` and run it in the place of the
command above (`node ../../../../../client/bundle.mjs`):

```js
import { build } from "esbuild";
import { minify } from "@swc/core";
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";

const yuka = {
  name: "yuka",
  setup(build) {
    build.onResolve({ filter: /\.js$/ }, async (args) => {
      if (args.pluginData === yuka) return undefined;
      const found = await build.resolve(args.path, {
        kind: args.kind,
        importer: args.importer,
        resolveDir: args.resolveDir,
        pluginData: yuka,
      });
      const inYuka = /[\\/]node_modules[\\/]yuka(\.js)?[\\/]/.test(found.path);
      return inYuka ? { ...found, sideEffects: false } : found;
    });
  },
};

const result = await build({
  entryPoints: ["main.js"],
  bundle: true,
  minify: true,
  format: "esm",
  splitting: true,
  outdir: "bundle",
  define: { __YUKA_DEV__: "false" },
  metafile: true,
  write: false,
  plugins: [yuka],
});

for (const file of result.outputFiles) {
  mkdirSync(dirname(file.path), { recursive: true });
  const { code } = await minify(file.text, {
    module: true,
    compress: { passes: 3 },
    mangle: { toplevel: true },
  });
  writeFileSync(file.path, code);
}

writeFileSync("../../meta.json", JSON.stringify(result.metafile));
```

To serve the bundle instead of the module tree, `main.ml` gives these
assets (build it before you bundle):

```ocaml
let assets =
  match
    Yuka.Server.bundle ~dir:"_build/default/client/out/client"
      ~entry:"bundle/main.js"
      ~manifest:(read "_build/default/client/yuka_islands.json")
      ~metafile:(read "_build/default/client/meta.json")
  with
  | Ok assets -> assets
  | Error message ->
      prerr_endline message;
      exit 1
```

### Images

`yuka assets` reads the PNG, JPEG, GIF and WebP files of a directory. It
copies each file to the `--out` directory with a hash of its content in
the name, and prints a module with one `Yuka.Image.t` per file: its URL,
its width and height (read from the header of the file) and its
`srcset`. The value has the name of the file without its extension, in
lowercase, with `_` in place of other characters (`Hero.jpg` gives
`hero`, `2x.png` gives `image_2x`, and a keyword as `class.png` gives
`class_`). `shared/dune` runs it over `images/`. The `(dir img)` target
needs `(lang dune 3.24)` or later, or `(using directory-targets 0.1)` in
`dune-project`:

```
(rule
 (targets
  images.ml
  (dir img))
 (deps
  (glob_files ../images/*))
 (action
  (with-stdout-to
   images.ml
   (run %{bin:yuka} assets --dir ../images --out img))))
```

`~images` of `Yuka.Server.config` is that directory. The cycle serves
its files at `/_yuka/img/FILE` with `cache-control: public,
max-age=31536000, immutable`, and a prerender copies them:

```ocaml
Yuka.Server.config ~assets ~images:"_build/default/shared/img" ()
```

`<Yuka.Img>` prints the `<img>`:

```ocaml
<Yuka.Img src=Images.hero alt="A hill at dawn" sizes="100vw" />
```

It adds the `~base` of the config to the URLs. It prints `width` and
`height`, so the browser keeps the space of the
image before the file loads and the page does not move. It also prints
`srcset`, `loading="lazy"` and `decoding="async"`. `alt` is required:
without it, the code does not compile. Give `alt=""` for an image that
only decorates. Give ``loading=`Eager`` for an image that is visible when
the page opens.

Smaller copies are optional. Give `--widths 640,1280` and install
[libvips](https://www.libvips.org/): for each width that is smaller than
the file, `yuka assets` runs `vips thumbnail` and adds the copy to
`srcset`. When `vips` is not on `PATH`, it writes a warning and only the
files, and the module stays correct. The copies are written at build
time, so put `vips` on the build machine, not on the server.

### Fonts

`yuka assets` also copies the `.woff2` files of the directory, and prints
the URL of each one with the name of its file. Give them to the config:

```ocaml
Yuka.Server.config ~assets ~images:"_build/default/shared/img"
  ~fonts:
    [
      Yuka.Server.font ~family:"Inter" ~weight:"100 900" Images.inter;
      Yuka.Server.font ~family:"Inter" ~weight:"100 900" ~style:`Italic
        ~preload:false Images.inter_italic;
    ]
  ()
```

```css
body {
  font-family: Inter, system-ui, sans-serif;
}
```

- Each page gets the `@font-face` rule and a preload, so the browser asks
  for the file before it reads the styles. The file comes from your
  server, with no request to a font host.
- The text does not move: when the file does not arrive in about 0.1
  seconds, the page keeps the fallback font, and the next page uses the
  file from the cache. To show the font as soon as it arrives instead,
  give ``~display:`Swap``.
- `~weight` is one weight (default `"400"`) or the range of a variable
  font.
- Yuka does not download fonts. Put the `.woff2` files in your repository,
  with only the characters that you need.

### Accessibility warnings

The ppx gives warning 22 (`[preprocessor]`) at an HTML tag in `.mlx`
for these problems:

- An `<img>` has no `alt`. Write `alt=""` when the image is decoration.
- An HTML tag that is not interactive has `on_click`, but not `role`,
  `tabindex` and a key handler (`on_keydown` or `on_keyup`). A keyboard
  cannot use it. Use `<button>`, or add `role`, `tabindex` and an
  `on_keydown` that acts on Enter and Space as a click. `<a>`, `<area>`, `<button>`, `<details>`, `<input>`,
  `<option>`, `<select>`, `<summary>` and `<textarea>` are interactive.
  A tag with `aria_hidden` and an SVG tag such as `<g>` get no warning.
  Nor does a part of a widget that keeps the focus itself, with
  `aria_activedescendant`: the role `option`, `menuitem`,
  `menuitemcheckbox`, `menuitemradio`, `treeitem`, `gridcell`, `row` or
  `tab`, written in the tag.
- A `<label>` has no `for_` and no control in it: no `<button>`, `<input>`,
  `<meter>`, `<output>`, `<progress>`, `<select>`, `<textarea>` or
  component tag. A variable or a function call in the label may hold the
  control, so it gets no warning.

In the dune `dev` profile, a warning is an error. To stop these warnings
in one file, write `[@@@warning "-22"]` at its top.

## Next

- [`router.md`](router.md): routes, params, loaders, guards and links.
- [`islands.md`](islands.md): `<Yuka.Client>`, props, start strategies and
  children.
- [`state.md`](state.md): State, memos and when updates run.
- [`effects.md`](effects.md): effects, their cleanup and their timing.
- [`data.md`](data.md): actions, forms, remote data, live data, `Await`
  and `Catch`.
- [`i18n.md`](i18n.md): typed messages for each locale with `yuka i18n`.
