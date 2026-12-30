# Worklog: yuka-stream SSR throughput

Session start 2026-11-25 10:22. Base 4fbe13e (origin/main). Branch autoresearch/ssr-perf.

## Data summary
- Page: 36,173 B, 100 rows. Server: yuka_ssr.exe /stream (Dream, httpun).
- A/A (best vs best, 5 interleaved rounds): ratio 0.9976 and 0.9840; paired rounds 0.93-1.04.
- In process (prof.exe, Dream.test): ~85-90 us/render, 19.5k minor words, 9.0k major words
  (2 x 36 KB strings), 0.108 major GCs per render.

### Run 1, batch 0: baseline - ratio=0.991 (KEEP)
- Timestamp: 2026-11-25 10:40
- Base: 4fbe13e
- Result: 7,738 req/s median, p99 7.44 ms.
- Insight: GC is ~25% of server CPU; major allocation is two page-sized strings per request,
  plus Dream's bigstring copy and httpun's Faraday growth (C heap, custom blocks).

## Key Insights

## Next Ideas

### Run 2, batch 1: stream-4k-chunks - ratio=0.917 (DISCARD)
- Timestamp: 2026-11-25 10:50
- Base: 4fbe13e
- Candidate: a3f02aa3 (experiments/batch-1/c3.patch)
- Files: dream/yuka_dream.ml
- Result: 7,066 vs 7,705 req/s, paired 0.83-0.94.
- Insight: writing the body 4 KB at a time through Dream.stream avoids both bigstring
  allocations (Dream's of_string, httpun's Faraday growth) but each 4 KB chunk waits for a
  flush: 9 write round trips per response cost more than the allocations saved.
- Next: c3b, one write from a reused bigarray (keeps the Faraday growth, drops Dream's copy).

### Batch 1 measurements (logged with the batch decision)
- c1 frame (Printer writes head + body + tail into one exact-size string, no String.concat
  in Cycle.render): ratio 1.1635 and 1.1429 (two runs). Major words/render 9,039 -> 4,945,
  major GCs per render 0.108 -> 0.055.
- c2 attribute-name cache (validated name, lowercase, "Url.check is the identity" flag,
  16 slots by content; field_attrs lowercases the tag only when a form has errors):
  ratio 1.0745, every paired round > 1.04; in process -10%.
  First version keyed the cache by physical equality: two physical "class" strings (the
  template's Fixed name and the hole's name) thrashed one slot, 800 more words per render.
- c4 no closures in the template op loop (run/plain_attrs/current_attrs/content in the
  print recursion): minor words/render 19,530 -> 10,433; ratio 1.0916.

### Batch 1 decision
- Combo c1+c2+c4: ratio 1.3538 (paired 1.23-1.48), 10,030 vs 7,408 req/s. Review (jd-judge-a)
  found the cache placeholder "\000" matched the name "\000" after keying by content, so that
  invalid name skipped validation; fixed with an empty placeholder (length 0 goes to learn),
  test/safety now refuses "\000" (fails on the buggy version). Full @runtest and make size pass.
  Committed 44850b0.
- c3b one write from a reused bigarray: 1.009 (noise). Discard.

### Batch 2 (base 44850b0)
- e1 (cached opening prefix, add_string fast path, single unwrap): -5% in process, 0.9377 and
  0.9276 in the server. Discard.
- e2 (allocation-free header compares): 0.9473. Discard.
- e3 (skip_clean through block padding; exhaustive check vs a naive scan, 1.7M cases, and the
  safety escapes test covering lengths 0-24): 1.0843, 1.1652, 1.0816. Committed 452a5b3.

### Final
- 452a5b3 vs 4fbe13e, one interleaved run with yuka-page and solid-node: yuka-stream 11,078 vs
  7,730 req/s (1.43x), p99 5.89 vs 7.32 ms; yuka-page 5,286 vs 4,434 (1.19x); vs solid-node
  6,231: 1.78 (4fbe13e 1.24). Stopped at 10 experiments: the next ideas were either below the
  noise floor (e1 showed in-process gains under ~5% do not carry over) or large rewrites.

## Key Insights
- The server is GC-bound: page-sized strings go straight to the major heap and drive marking.
  Removing one 36 KB copy per request gave +16%, more than in process suggested.
- Minor allocation in the printer (closures per template/Open, list cells) halved for +9%.
- Writing the body differently through Dream did not help; Dream.stream flushes are expensive.

## Next Ideas
See autoresearch.ideas.md.
# Worklog: yuka-server throughput

Session start 2026-11-25 14:05. Base 24b43b2 (origin/yuka-server, PR 72). Branch
autoresearch/yuka-server-perf; setup commit e0910f2 (ysbench, scripts).

## Segment 0: stream (36 KB page, one core, wrk -t4 -c32)
- A/A: 1.0669 (paired 0.84-1.19). Plain A/A: 1.0738 (paired 0.80-1.20).

### Batch 1 (base e0910f2)
- a print-body-pooled: Yuka.Server.Print body, page in pooled bytes -> pooled bigstring,
  scheduled by ache. ratio 1.3345.
- b printer Host.Out buffer + fused escape: 1.1290, repeat 1.2442.
- c precompiled fixed attrs: 2-3% slower in process. Discard.
- a+b: 1.5037 (paired 1.21-2.06). Review (jd-judge-a): escape slow path reserved 48 bytes but
  could write 50 (fixed: 56); pools unbounded (capped at 8); page bigstring returned to the
  pool on `Closed` while a write may be in flight (now dropped); word reads assume 64-bit
  padding (guarded by Sys.word_size = 64, also in skip_clean); added long-run escaping tests.
  Full @runtest, make size, checks pass. Committed cf63d77.
- Profile after: add_escaped 15%, add_string 9%, run 7%, go 5%, GC marking down to 2%.
