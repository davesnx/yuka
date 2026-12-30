# Autoresearch Dashboard: yuka-stream SSR throughput

**Batches:** 2 | **Runs:** 10 (+1 final) | **Kept:** 3 | **Runner-ups:** 2 | **Discarded:** 5 | **Failed:** 0
**Baseline:** ratio 0.991 (#1, A/A of 4fbe13e: 7,738 req/s)
**Best:** 452a5b3. Direct final run vs 4fbe13e: ratio 1.433 (11,078 vs 7,730 req/s), +43%
**Confidence:** ~5.9x (best gain 0.43 / MAD 0.073 of the segment's ratios; A/A noise is about ±0.03)
**Stop:** 10/30 experiments | 0/3 plateau batches | ~70/120 minutes. Stopped early: the remaining ideas were below the noise floor (see below)

The ratio of each run is against the best build at the start of its batch (4fbe13e for batch 1, 44850b0 for batch 2).

| # | batch | hypothesis | candidate ref | ratio | status |
|---|-------|------------|---------------|-------|--------|
| 1 | 0 | baseline (A/A) | baseline | 0.991 | keep |
| 2 | 1 | stream-4k-chunks (yuka_dream) | a3f02aa3 | 0.917 (-8.3%) | discard |
| 3 | 1 | frame-one-string | 92ba3b59 | 1.164 (+16.4%; repeat 1.143) | keep |
| 4 | 1 | attr-name-cache | 6dd456f1 | 1.075 (+7.5%) | runner_up |
| 5 | 1 | no-template-closures | see batch-1/c4.patch | 1.092 (+9.2%) | runner_up |
| 6 | 1 | stream-one-write-pooled (yuka_dream) | see batch-1/c3b.patch | 1.009 (+0.9%) | discard |
| 7 | 1 | combo c1+c2+c4 -> 44850b0 | see batch-1/combo-c1c2c4.patch | 1.354 (+35.4%) | keep |
| 8 | 2 | fewer-appends-escape-fastpath | batch-2-e1.patch | 0.933 (two runs: 0.938, 0.928) | discard |
| 9 | 2 | header-lookup-no-alloc | batch-2-e2.patch | 0.947 | discard |
| 10 | 2 | skip-clean-through-padding -> 452a5b3 | batch-2-e3.patch | 1.084 (repeats 1.165, 1.082) | keep |

## Final run (452a5b3 vs 4fbe13e, 5 rounds interleaved, load ~225-250)

| candidate | bytes | req/s | p99 ms |
| --- | ---: | ---: | ---: |
| yuka-stream (452a5b3) | 36173 | 11,078 | 5.89 |
| yuka-stream (4fbe13e) | 36173 | 7,730 | 7.32 |
| yuka-page (452a5b3) | 35935 | 5,286 | 11.85 |
| yuka-page (4fbe13e) | 35935 | 4,434 | 12.62 |
| solid-node | 35635 | 6,231 | 10.22 |

yuka-stream/solid-node: 1.78 (4fbe13e in the same run: 1.24). JSON: experiments/final.json.
