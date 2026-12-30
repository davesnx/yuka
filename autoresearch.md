# Autoresearch: yuka-server throughput (PR 72)

## Objective
Raise the req/s of yuka-server (server/, `Yuka_server.run` on ache + Lwt) serving the bench
page of bench/ssr (`Ssr_view.stream_app`, the `/stream` route, request cycle, no Await)
without changing a byte of the answer. Two targets, both against yuka-server at 24b43b2
(origin/yuka-server = PR 72 head, which already has main 4fbe13e and the ssr-perf commits):
- Segment 0, **stream**: 100 rows (36,173 B), one core, wrk -t4 -c32. Target ratio 2.0.
- Segment 1, **plain**: 0 rows (439 B), wrk -t16 -c256, any number of cores (a multi-core
  serving mode of yuka-server is in scope). Target ratio 5.0.
The user allowed API and dependency changes for this run.

## Bottlenecks at the start (24b43b2)
- 36 KB page: ~85% rendering. ache serving the same 36 KB string pre-rendered: 56-58k req/s
  vs 6.4-8k rendered. perf: Buffer.add_substring + caml_blit_string + memmove ~22%,
  do_some_marking + sweep ~12% (one 36 KB string per request on the major heap),
  skip_clean + add_escaped ~10%, template op loop ~7%.
- tiny page: kernel/TCP ~40%, Yuka cycle ~50% (~5 us in process). Raw ache "hello"
  64-144k req/s vs 46-78k for the tiny Yuka page: one core cannot give x5.

## Metrics
- **Primary**: `ratio` (higher is better): median req/s of candidate / median req/s of the
  best build, one interleaved run of 5 rounds (bench/ssr/run.ts with ys_ssr.exe in place of
  yuka_ssr.exe). Load on the machine is 200-600: only interleaved ratios compare.
- **Secondary**: paired-round ratios, req/s, p99, bytes.

## How to Run
`./autoresearch.sh <candidate> <best-bin-dir> stream|plain` (prints METRIC lines).
Best binaries: /home/me/workplace/davesnx/yuka/.workplace/ys-autoresearch-bins/best-<commit>.
`./autoresearch.checks.sh <candidate>`: server/safety/cycle/golden tests, and the live answer
(status, headers, body; GET and HEAD; rows 100 and 0) equal to the files in
/home/me/workplace/davesnx/yuka/.workplace/ys-autoresearch-expected.
In-process screen for rendering changes: bench/ssr/ocaml/render.exe (Dream path, same library).
Build: `opam exec --switch=/home/me/workplace/davesnx/yuka -- dune build --root . ...`.

## Files in Scope
src/ (native server modules: printer, server, cycle, host, types, template*), server/
(yuka_server.ml/.mli, dune), dream/ and tapak/ adapters when the response type changes,
dune-project / opam files for new dependencies, ysbench/ys_ssr.ml only to switch on a new
server option (for example the number of domains).

## Off Limits
bench/ssr/run.ts, bench/ssr/ocaml views and data, the expected answers, GC settings in
ysbench executables.

## Constraints
Same status, headers and bytes. Full `dune build --root . @runtest` and `make size` before a
kept commit. Do not push or open a PR without asking.

## Stop Conditions
Per segment: target ratio reached, 15 experiments, 3 batches without improvement, or
2 hours. Parallel: 3 implementations per batch, measured one at a time.

## What's Been Tried
(details: experiments/worklog.md; dashboard: autoresearch-dashboard.md)
- KEPT cf63d77: `Yuka.Server.Print` body (settled page from pooled bytes into a pooled ache
  bigstring, no 36 KB string) + `Host.Out` printer buffer with word copies and a one-pass
  escape. 1.50 on stream.
- KEPT 609dade: ppx checks literal attribute names, `*_checked` constructors. 1.06, JS -154 B.
- KEPT 2f614b8: `Yuka_server.run ~workers` (forked workers on one SO_REUSEPORT port, supervisor).
  plain 8.56 at 8 workers.
- KEPT cd5b299: printer micro-optimizations (ensure per 1 KB, unrolled copy, cached prefix
  and tag, private parts type). 1.04 and 1.07.
- DISCARDED: precompiled fixed attributes (slower), allocation-free header handling and cached
  head strings (30% faster in process on a tiny page, noise under wrk), string path for small
  Print bodies (noise).
- Final vs 24b43b2: stream one core 1.81 and 1.50 (target 2.0 not reached); plain 8 workers
  7.31, 4 workers 3.65; stream 8 workers 11.1.
- Lesson: one core is bounded by the view code (Ssr_view, data, String.map ~8%), the kernel
  (~17%) and the printer's per-byte work; the multi-process mode is what scales.
