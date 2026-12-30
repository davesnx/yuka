# Soak

Puts the demo server under steady load for a long time and checks that its
resident memory (RSS) and its request rate stay flat after warm-up. Run it
before each release.

## Run

    make soak SWITCH=<opam switch>

It builds the demo (`make demo-build`) and runs `node bench/soak/run.ts`. That
script starts `demo_server.exe` with the in-memory store, waits for it to
answer, and starts these loops:

| loops | traffic | a request passes when |
| --- | --- | --- |
| `--ssr` (16) | `GET /issue/YUK-n`: a full page with two streamed `Await`s (0.6 s and 0.9 s) | 200, the page ends with `</html>`, no `Await` failed |
| `--nav` (8) | `GET` with `Yuka-Navigate: L0` of `/`, `/my`, `/insights`, `/report`, `/issue/YUK-n`, and `/issue/YUK-n` with `Yuka-Overlay: 1` | 200 and not a full document |
| `--actions` (4) | `POST /_yuka/action/labels`; `POST /_yuka/action/update_issue` (the status of one of 20 issues, so the store does not grow); the `create_issue` form posted to `/new` with no title | 200 and `{"ok":…}`; 422 with "Title is required" for the form |
| `--sockets` (8) | a live socket cycle: `GET /_yuka/csrf` (a new session), connect to `/_yuka/live`, `hello`, `sub` to `issue` and `issues`, wait for both states, keep it open `--hold` ms (1000), `unsub`, send a close frame | each step answers within 30 s |

Each loop waits `--pause` ms (10) between requests. After a close frame, the
socket stays open for at most `--close-wait` ms (5000) for the close frame of
the server, then the client drops the TCP connection, as a browser does when
the server does not answer the close.

Every `--interval` seconds (10) the script reads `VmRSS` and the number of
open files from `/proc/<pid>` (on macOS: `ps -o rss=`, no open files), and
counts the requests and socket cycles that passed.

Make variables: `SOAK_DURATION` (3600 s), `SOAK_WARMUP` (300 s),
`SOAK_INTERVAL` (10 s), `SOAK_PORT` (8230), `SOAK_ARGS` (other options of
`run.ts`, for example `SOAK_ARGS="--sockets 16 --skip-publish"`). Results go to
`$(BUILD_DIR)/soak/samples.csv` (one row per sample) and
`$(BUILD_DIR)/soak/result.json` (the summary, the errors and every sample).

## Checks

The samples after the warm-up are compared. A window is the first or the last
10% of them, at least 3 samples. The script exits with 1 and prints `FAIL`
when one of these is true:

- RSS: the median of the last window is more than `--max-growth` (10%) above
  the median of the first window. The OCaml heap grows in steps and seldom
  gives memory back, so a step after warm-up can look like growth. 10% of
  about 80 MB is 8 MB. In a one-hour run at about 400 req/s, a leak of 6 bytes
  or more per request goes over that. The fitted slope in MB/h is printed but
  not checked: in a short run, one heap step makes it large.
- Open files: the median of the last window is more than `--max-fd-growth`
  (20) above that of the first window. A socket that the server never closes
  shows here before it shows in RSS.
- Rate: the mean HTTP req/s or socket cycles/s of the last window is more than
  `--max-drop` (30%) below that of the first window. The machine that the
  numbers below come from is shared and loaded, so the limit is wide. A server
  that slows down with each request falls by more than that in an hour.
- Errors: more than `--max-errors` (0) requests or socket cycles failed, or
  the server wrote more than that many `ERROR` lines.
- The server stopped during the run, or did not stop within 5 s of SIGTERM.

To check that the script finds a leak, add
`leaked := Bytes.make 4096 'x' :: !leaked` to a request middleware of
`demo/server/demo_server.ml` and run it for 3 minutes. RSS went from 214 MB
to 723 MB after warm-up, and the script printed `FAIL`.

## First numbers

2026-11-17, `make soak SOAK_ARGS=--skip-publish`, 512 cores, shared machine,
load average 185 to 270. 330 samples after warm-up, windows of 33.

| | first window | last window |
| --- | ---: | ---: |
| RSS MB | 87.3 | 94.6 (+8.4%) |
| open files | 83 | 84 |
| HTTP req/s | 413.1 | 406.4 (-1.6%) |
| live cycles/s | 7.91 | 7.90 |

The fitted slope is 6.25 MB/h. RSS by time: 85.3 MB at 300 s, 87.3 at 600 s,
90.0 at 1200 s, 92.1 at 1800 s, 92.6 at 2400 s and at 3000 s, 94.6 at 3600 s.
The run did 63,232 pages, 47,123 navigation answers, 1,368,439 actions and
28,461 socket cycles, with no errors. It passed, but RSS did not stop growing.

One kind of traffic for each run, one hour each, four runs at the same time.
These runs used a test build in which the Dream adapter answered the client's
close frame. That change is not in the tree, because it makes the server spin
when a client sends a close frame and then drops the connection (see Known
failure). In the sockets-only run, the server answered 12,920 of the 28,412
close frames. Without the change, it answers none.

| loops | RSS MB, first and last window | open files | rate | result |
| --- | ---: | ---: | ---: | --- |
| `--ssr 16` only | 75.7, 76.0 | 22, 22 | 17.6 req/s | PASS |
| `--nav 8` only | 73.7, 73.8 | 14, 14 | 13.1 req/s | PASS |
| `--actions 4 --skip-publish` only | 51.9, 51.8 | 10, 10 | 379.9, 376.9 req/s | PASS |
| `--sockets 8` only | 61.6, 77.7 | 25, 48 | 7.90, 7.88 cycles/s | FAIL |

Pages, navigation answers and actions stay flat, so the growth comes from the
socket cycles. With sockets only, RSS went from 61.2 MB at 300 s to 78.4 MB at
1800 s, then stayed between 77.7 and 78.3 MB to the end. The number of open
files went up and down between 23 and 54. Connections that stay open after a
close frame may set a high mark that the heap keeps, but no run has shown that
yet. No sockets-only run has been made with the tree as it is.

## Known failure

With `update_issue` in the mix, the server stops answering within a minute.
A socket that the client dropped can still get a publish. Dream (httpun-ws
0.2.0 and gluten-lwt 0.5.2) then tries the failed write again and again
without yielding to Lwt, and the process stays at 100% CPU. SIGTERM does not
stop it either. Until that is fixed, `--skip-publish` takes `update_issue` out
of the mix, so the sockets get no publishes.

The same loop runs when the server answers a close frame after the client has
dropped the connection. So the Dream adapter does not answer the close frame
of the client, and a socket stays open until the client drops it.
