# Security

- Text and attribute values are HTML-escaped on the server.
- URL attributes (`href`, `src`, `action`, `formaction`, `poster`,
  `xlink:href` and the like, in any case, and `values`, `to`, `from`, `by`
  of SVG animations) are read as the browser reads them (case, leading
  spaces and control characters, tabs and newlines). A `javascript:` or
  `vbscript:` URL is printed and set as `about:blank#blocked`, like React
  does; so is a `data:` URL where it would open or load a document or a
  script (links, forms, frames, `object`, `embed`, `script`, SVG `use`). A
  `data:` image or media URL is kept. A dev build logs the first block; a
  literal one in `.mlx` does not build. There is no way around it: use an
  event handler. In the browser the check runs where the attribute is set,
  with the real element, so it gives what the server prints.
- `srcdoc` of `iframe` is HTML, and `href` of `base` changes where every
  relative URL of the page points: a value that is not a literal in `.mlx`
  is printed and set as the empty string. Write them in `.mlx`, or point
  `src` at a page.
- `src` of `script` loads code: Yuka checks its scheme only. Never build it
  from user input. The same goes for the `content` of
  `<meta http-equiv="refresh">`: browsers do not follow a script URL there,
  but it can send the page to any other site.
- A tag name must be a letter followed by letters, digits and `-`;
  anything else raises an exception (in the browser, the DOM refuses it).
- An attribute name that is empty, starts with `on` (any case), or has a
  space, a control character, `"`, `'`, `<`, `>`, `/` or `=` raises an
  exception. Event handlers are functions: `on_click=(fun event -> ...)`
  in `.mlx` or `Yuka.on`; a string handler in `.mlx` does not build.
- `Yuka.Browser.navigate` does nothing with a `javascript:`, `vbscript:`
  or `data:` URL (a dev build logs it once), and `Yuka.Browser.replace_url`
  does nothing with those or with a URL on another origin. A form follows only a
  `redirect` on this site (the request `Host`, or an origin of
  `Yuka.Server.config ~origins`): the server answers 500 and logs one that
  is not, and the browser refuses one from another origin and shows an
  error. The same check applies to a guard's `Redirect` stop; only
  `Redirect_off_site` leaves the site.
- A hand-written template (`Yuka.Private.template`, for tests) has its
  tags and fixed attributes checked as above.
- `<script>` and `<style>` take one text (the ppx joins the texts and
  values you write inside them) and nothing else, in any case and in any
  namespace. In HTML their text is printed as written, not HTML-escaped:
  every `</` gets a backslash after the `<`, and so does `<!--` in a
  JavaScript script; in a script of another type (JSON, import map), every
  `<` becomes `\u003c`. Inside `<svg>` and `<math>` (but not in an
  SVG `<foreignObject>`) they are ordinary elements and their text is
  escaped; so it is inside `<select>`, where an HTML parser can drop the
  start tag and read the text as markup.
- Default headers. Every page, handler answer, action answer
  (`/_yuka/action/NAME`), 403 of a stop, and 404 or 500 page has these
  headers. The `~headers` of the route rules come after them:

  | Header | Value |
  |---|---|
  | `X-Content-Type-Options` | `nosniff` |
  | `Referrer-Policy` | `strict-origin-when-cross-origin` |
  | `X-Frame-Options` | `SAMEORIGIN` |

  `nosniff` stops the browser from reading a text answer as a script or a
  style sheet. `strict-origin-when-cross-origin` sends the full URL to this
  origin, only the origin to another site, and nothing from HTTPS to
  HTTP: a path or a query that holds a token does not go to other sites,
  and analytics still see the site. It is the default of current
  browsers; the header gives it to older ones. `SAMEORIGIN` lets only
  pages of this origin put the page in a frame, against clickjacking.
  Yuka does not use `Content-Security-Policy: frame-ancestors` here, because
  `~csp` and the app can send their own `Content-Security-Policy`, and
  when there are two such headers, both apply. A browser ignores
  `X-Frame-Options` when a `Content-Security-Policy` has `frame-ancestors`.

  A route rule replaces a default with its own value, or removes it with
  an empty value. The rules of a node apply to its children:

  ```ocaml
  Router.route Widget ~path:"/widget" ~page:widget
    ~headers:[ ("x-frame-options", "") ]
  ```

  Action answers and the 404, 500 and 403 pages use the rules of the
  root. The Yuka server sends the headers of the route with a prerendered
  page; another server that serves the prerendered files must add them. A
  static file (`/_yuka/app`, a `public` prefix) does not get them.
- A page with no island ends with an inline
  `<script type="speculationrules">` (see "Prefetch" in
  [Router](router.md)). With ``~csp:`Nonce`` or ``~csp:`Hash`` (see
  below) it has the nonce of the page, or its hash is in the policy of a
  prerendered page. An app that sets its own `script-src` must allow this
  element: add the hash of its text, `'sha256-noc9jWPkx7Sf6fj4Eowojtg1qcTXxDSHRgItGG0axUw='`. The hash
  works in every browser that runs the rule. It is the hash of the text of
  this release and changes when the text changes. In tests with Chromium
  151 and Chromium 156, `'inline-speculation-rules'` also allowed the
  element; other browsers and versions were not tested. Without either, the page
  works and has no prefetch, and each page with no island reports a CSP
  violation (in the console, and to `report-uri` or `report-to` when the
  policy has one).
- Sessions of `yuka-server` (`Yuka_server.sessions`) are signed cookies
  with no store: one session cannot be ended before it expires, so a
  stolen cookie is valid until then (14 days by default). Each use in the
  second half of that time gives a new cookie for the same session, so a
  thief who uses the cookie keeps the session until its absolute limit,
  `~max_lifetime` (30 days from its start by default). Anyone who has
  the secret can make a valid cookie: keep it out of the source code. Set
  `~secure:true` on HTTPS: without it the cookie has no `Secure` and no
  `__Host-` name, so a page on another subdomain can set its own valid
  cookie for the site. Do not give a shared cache rule (`public`,
  `s-maxage`) to a page that reads the session or a CSRF token: its answer
  depends on the session, and a valid session that needs no new cookie
  sends no `set-cookie`, so a shared cache can give the answer of one user
  to another.
- `yuka-server` limits the time to send a request head (10 seconds),
  the time a connection waits for a next request and a request body sends
  no byte (60 seconds), the time a write of an answer sends no byte
  (`~write_timeout`, 30 seconds), the time a live socket receives no byte
  (`~live_timeout`, 60 seconds) and the number of open connections
  (`~max_connections`, 1024; over it the server accepts nothing until one
  closes). It does not limit the whole time of a body or an answer, so a
  client that sends or reads a few bytes at a time keeps its connection,
  and it does not limit the connections of one address. Put a proxy in
  front of a public server.

## Cookies

- `Server.Cookie.set` gives a `set-cookie` header for the `headers` of a
  handler answer. By default the cookie has `Path=/`, `HttpOnly` and
  `SameSite=Lax`. Set `~secure:true` on HTTPS. It gives `Error` for a name
  that is not a token, a path or domain that could add an attribute
  (`;`, control characters), `SameSite=None` without `Secure`, and a
  `__Secure-` or `__Host-` name without the attributes that browsers
  require for it. The value is percent-encoded as `Browser.set_cookie`
  encodes it, so it cannot end the cookie or add an attribute.
  `Server.Cookie.get` decodes it; `Server.Request.cookie` gives the raw
  value.
- A client can change any cookie. `Yuka_server.Signed_cookie` adds an
  HMAC-SHA256 of the name and the value, made with the secret of
  `Yuka_server.sessions`, and `get` gives `None` when the value or the
  name changed. The value is not encrypted: do not put a secret in it. A
  signed value has no time limit of its own: a copy stays valid until the
  secret changes, whatever its `max_age`.
- A guard, a loader, an action or a form action sets a cookie with
  `Server.Request.add_header request header`, where `header` is the `Ok`
  value of `Server.Cookie.set`; an `Error` tells why the cookie is not
  valid. An answer with such a cookie gets `cache-control: private,
  no-store` unless its `cache-control` already has `private` or
  `no-store`, and a `keep` rule does not keep it.
  `Browser.set_cookie` sets a cookie in the browser; it cannot set
  `HttpOnly`.
- `Yuka_server.Flash` keeps its message in a signed cookie for one hour.
  The person can read the value, so do not put a secret in it.
- With `~trust_proxy:true`, `yuka-server` uses the `x-request-id` header
  of the request. Set it only behind a proxy that writes or removes that
  header: else a client chooses the id in your log.

## Content-Security-Policy

Without `csp`, Yuka sends no `Content-Security-Policy`.
``Yuka.Server.config ~csp:`Nonce`` makes a new random nonce for each full
page that the cycle renders (128 bits from `/dev/urandom`, as 32 hex
digits) and sends this header with the page:

```
Content-Security-Policy: script-src 'nonce-N' 'strict-dynamic'; object-src 'none'; base-uri 'none'
```

Each script that Yuka prints in the page gets `nonce="N"`:

- the import map, the module script and each `modulepreload` link;
- the fill script and each streamed fill (`__yukaFill`);
- the speculation rules and the dev script;
- each JavaScript `<script>`, import map and speculation rules in the
  page tree, also in a streamed fill;
- each `<script` start tag in the `~head` of the config. Write the start
  tag as `<script>` or `<script ...>`.

JSON scripts (`type="application/json"`, JSON-LD) do not get the nonce:
the browser does not run them. With `'strict-dynamic'`, the scripts that
these scripts load (`import()` of an island) need no nonce.

- A navigation answer (a request with `Yuka-Navigate`) has no nonce and no
  header. The client puts the answer in the page with `innerHTML`, so the
  browser does not run its scripts; a nonce there would only show the
  value to more readers.
- Each response gets a new nonce, also an error or a not-found page.
  Do not give a page with a nonce a shared cache rule (`Server.public`): a
  cache would give the same nonce to all its readers.
- With ``~csp:`Nonce``, a prerender (`Yuka.Server.Prerender.config`)
  turns `csp` off, and a prerendered file is sent with no header.
- When the route rules also give a `Content-Security-Policy` header, the
  response has the two headers, and the browser applies the two. Do not
  give a `script-src` there that blocks the scripts of Yuka.
- When the server cannot read `/dev/urandom`, the page is a 500 and the
  log tells why.

### Prerendered pages: ``~csp:`Hash``

A prerendered page is a static file: all its readers get the same bytes,
and a static host sends no header for each request. A nonce cannot work
there. ``Yuka.Server.config ~csp:`Hash`` gives the pages that the cycle
renders the same nonce and header as ``~csp:`Nonce``. In addition, a
prerender writes the policy into each page that it writes (also
`404.html`), as the first element after the viewport meta:

```
<meta http-equiv="Content-Security-Policy" content="script-src 'sha256-H1' 'sha256-H2' 'strict-dynamic'; object-src 'none'; base-uri 'none'">
```

- Each `'sha256-H'` is the SHA-256 (base64) of the text of an inline
  script of the page: each JavaScript `<script>` without `src`, the import
  map and the speculation rules.
  JSON scripts get no hash. Each hash is in the list one time.
- The module script of the page is not `<script type="module" src>`:
  with `'strict-dynamic'`, the browser blocks a script with `src` that
  is in the HTML and has no nonce. It is an inline script (with its hash in
  the policy) that adds the module script. `'strict-dynamic'` lets a
  script that an allowed script adds run, and also the modules that it
  imports.
- A `<script src>` that you write in `~head` gets no hash, and the
  browser blocks it. Load it from an inline script in `~head`.
- The page has no nonce, and it is the same for each request, so a
  cache can keep it.
- The policy is in a `<meta>`, not in a header, so it works on every
  static host and when the cycle sends the file (`prerendered`). A
  `<meta>` policy cannot hold `frame-ancestors`, `report-uri`,
  `report-to` or `sandbox`. To use them, send them as a header from your
  host or proxy.
- The page is complete before the prerender writes it: it does not
  stream.
- `Yuka_server.prerender` and `Yuka_dream.prerender` make the hashes with Digestif. Another adapter
  gives the SHA-256 function to `Yuka.Server.Prerender.config ~sha256`.
