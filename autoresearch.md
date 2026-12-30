# Autoresearch: yuka-stream SSR throughput

## Objective
Raise the req/s of `yuka-stream` (bench/ssr: the `/stream` route of
bench/ssr/ocaml/yuka_ssr.mlx, served by `Yuka_dream.handler`, 100 rows, a
36,173 B page) without changing a byte of its output. CI gate
(bench/gate/limits.json): yuka-stream/solid-node >= 1.0; it was ~1.17 locally
after a5acd0c. Setup and leads: /home/me/workplace/davesnx/yuka/.workplace/plans/ssr-autoresearch_PLAN.md.

## Metrics
- **Primary**: `ratio` (unitless, higher is better): median req/s of
  `yuka-stream` (candidate) / median req/s of `yuka-stream-baseline` (the
  recorded best build), from one interleaved run (5 rounds, wrk -t4 -c32 -d10s).
  The machine is shared (512 cores, load ~200): only the interleaved ratio is
  comparable. A/A noise: ratio 0.998, paired rounds 0.93-1.04. Treat < ~5% as
  noise unless it repeats.
- **Secondary**: paired-round ratio median/min/max, candidate req/s, p99 ms,
  bytes (must stay 36173); in-process screen (`experiments/screen.sh`: min
  us/render and words/render of render.exe "stream"); for the final report
  yuka-page and the yuka-stream/solid-node ratio.

## How to Run
`./autoresearch.sh <candidate-checkout> <best-bin-dir>` builds the candidate
(release), snapshots yuka_ssr.exe and render.exe to
`/home/me/workplace/davesnx/yuka/.workplace/ssr-autoresearch-bins/<sha>-<diffhash>/`,
and prints `METRIC name=value` lines. Best binaries live in the same bins dir
(`best-<commit>`). Quick in-process screen before the wrk run:
`experiments/screen.sh <binA> <binB> [trials]`. GC counters per render:
`experiments/prof/prof.exe` (uncommitted, coordinator worktree only).

Build: `opam exec --switch=/home/me/workplace/davesnx/yuka -- dune build --root . --profile=release @bench/ssr/ocaml/all`
(always `--root .` in a worktree).

## Files in Scope
- `src/printer.ml`, `src/server.ml`, `src/cycle.ml`, `src/host.ml`, `src/url.ml`,
  `src/types.ml`, `src/template*.ml` and other native server modules of the library.
- `dream/yuka_dream.ml` (the Dream adapter: how the body reaches httpun).

## Off Limits
- bench/ssr harness (run.ts), the bench view (bench/ssr/ocaml/*.mlx, data.ml),
  GC settings of the bench executable, golden.expected.
- Melange/browser modules unless `make size` stays in budget.

## Constraints
- Output bytes identical: `dune build --root . @bench/ssr/ocaml/runtest`
  (`autoresearch.checks.sh`) and bytes=36173 in the run.
- Before a kept commit: full `dune build --root . @runtest` and `make size`.
- No new dependencies. Do not push or open a PR.

## Stop Conditions
- Target: none (more headroom is the goal)
- Maximum experiments: 30
- Plateau: 3 consecutive batches without improvement
- Time budget: 2 hours (started 2026-11-25 10:22)
- Parallel experiments: implement up to 3 per batch; measure sequentially
  (the wrk runs compete for CPU).

## Profile at the start (4fbe13e)
perf on yuka_ssr.exe under wrk: do_some_marking 12%, skip_clean 8%,
Buffer.add_substring 8%, memmove 6%, template op loop 5%, has_upper 4%,
blit_string 3%, add_escaped 3%, bad_byte 2.7%, Bytes.map 2.3% (the bench
view's `slug`, not the library), caml_darken/pool_sweep/scan_global_roots ~5%.
In process (prof.exe): 85 us, 19.5k minor words, 9.0k major words per render
(two 36 KB strings: Printer's Buffer.contents and Cycle's String.concat),
one major GC per ~9 renders. Dream additionally copies the body string into
a malloc'd bigstring (custom block) and httpun's 4 KB body Faraday grows to a
new 36 KB bigstring for each response.

## What's Been Tried
(details: experiments/worklog.md, dashboard: autoresearch-dashboard.md)
- KEPT 44850b0: (1) Printer.print ?frame writes head + body + tail of a settled page into one
  exact-size string (major words/render 9,039 -> 4,945); (2) attribute-name cache in
  add_attr (validated name, lowercase, Url.check-is-identity flag; keyed by content, an
  empty placeholder so nothing skips validation); (3) no closures per template in the op
  loop (minor words 19,530 -> 10,446). Together 1.35x.
- KEPT 452a5b3: skip_clean reads words through the string's block padding: 1.08x.
- Final: yuka-stream 1.43x of 4fbe13e, 1.78x Solid.
- DISCARDED: Dream.stream from a reused bigarray (4 KB chunks: flush round trips cost 8%;
  one write: no change). Cached ' name="' prefix + add_string fast path + single unwrap:
  -5% in process but 0.93 twice in the server. Allocation-free header lookups: no change.
- Lesson: in-process gains below ~5% do not survive to the server; GC (major allocation)
  effects are larger in the server than in process.
