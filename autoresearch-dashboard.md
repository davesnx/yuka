# Autoresearch Dashboard: yuka-server throughput (PR 72)

**Segments:** 2 | **Runs:** 12 (+final) | **Kept:** 4 commits | **Discarded:** 4
**Baseline:** 24b43b2 (origin/yuka-server). A/A stream 1.067 (paired 0.84-1.19), plain 1.074.
**Best:** cd5b299
**Stop:** stream 9/15 experiments, ~75/120 min, target 2.0 not reached after the profile showed
no candidate above the noise floor; plain target 5.0 reached (7.3x at 8 workers).

## Segment 0: stream (36,173 B, one process, wrk -t4 -c32)

| # | batch | hypothesis | ratio vs batch best | status |
|---|---|---|---|---|
| 1 | 0 | baseline (A/A) | 1.067 | keep |
| 2 | 1 | Print body from pooled bytes | 1.335 | runner_up |
| 3 | 1 | Host.Out buffer + one-pass escape | 1.129, 1.244 | runner_up |
| 4 | 1 | precompiled fixed attributes | ~0.97 (in process) | discard |
| 5 | 1 | a + b -> cf63d77 | 1.504 | keep |
| 6 | 2 | ppx literal attribute names -> 609dade | 1.060 | keep |
| 7 | 2 | header allocations, cached head | 1.016 (plain 1.018) | discard |
| 8 | 3 | string path for small Print bodies | plain 0.910 | discard |
| 9 | 3 | printer micro-opts -> cd5b299 | 1.039, 1.074 | keep |

## Segment 1: plain (439 B, wrk -t16 -c256)

| # | hypothesis | ratio | status |
|---|---|---|---|
| 10 | baseline (A/A) | 1.074 | keep |
| 11 | ~workers, 8 workers -> 2f614b8 (vs cf63d77) | 8.56 | keep |
| 12 | final cd5b299 vs 24b43b2, 8 workers | 7.31 | keep |

## Final, cd5b299 vs 24b43b2 (interleaved, 5 rounds, load 300-450)

| workload | candidate req/s | baseline req/s | ratio |
|---|---:|---:|---:|
| stream, 1 process | 11,603 / 12,987 | 6,412 / 8,647 | 1.81 / 1.50 |
| stream, 8 workers | 94,614 | 8,505 | 11.1 |
| plain, 4 workers | 172,356 | 47,166 | 3.65 |
| plain, 8 workers | 374,916 | 51,302 | 7.31 |

All answers byte-identical (36,173 B and 439 B; headers checked for GET and HEAD).
