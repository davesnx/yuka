- cf63d77 vs 24b43b2 re-measured: stream 1.3724 (paired median 1.51); plain 0.9004 (paired
  median 0.98, noise-level; the Print path for a 439 B page may cost a little).

### Batch 2 (base cf63d77)
- d ppx-static-attr-names: 1.0595 (paired 1.04); JS -154 B. Keep (pending review).
- e cycle header allocations + cached head strings: 30% faster in process on the tiny page,
  1.016 stream / 1.018 plain under wrk. Discard: HTTP and kernel dominate a tiny answer.
- g multi-process `Yuka_server.run ~workers` (SO_REUSEPORT, supervisor): plain, 8 workers:
  ratio 8.56 (408k vs 48k req/s, paired 7.9-10.0). Segment 1 target (5x) met at 8 workers.
- Fix round on d+g (jd-judge-b): worker second signal used exit (now Unix._exit), signals during
  the fork loop and before a worker's handlers (sigprocmask), orphaned workers after the parent
  is SIGKILLed (pipe EOF drains them, tested), restart limit 10 per 60 s, SO_REUSEPORT and
  macOS docs, ppx keeps non-ASCII names on the runtime check (Melange \s), ppx tests for
  refused literals. Committed 609dade (ppx) and 2f614b8 (workers). Checks script exit fix 05f152a.

### Batch 3 (base 05f152a)
- h string path for Print bodies <= 4 KB: plain 0.91 (paired median 1.05). Discard.
- i printer micro-opts: 1.0394 and 1.0737, faster in 7/7 in-process pairs. Committed cd5b299.

## Segment 1: plain (439 B, wrk -t16 -c256)
- g at 8 workers vs cf63d77: 8.56. Final cd5b299 vs 24b43b2: 8 workers 7.31 (paired 6.8-?),
  4 workers 3.65. Target 5.0 met at 8 workers.

## Final (cd5b299 vs 24b43b2)
- stream, one process: 1.8094 (11,603 vs 6,412) and 1.5020 (12,987 vs 8,647). Target 2.0 not
  reached.
- stream, 8 workers: 11.12 (94,614 vs 8,505 req/s).
- plain, 8 workers: 7.31 (374,916 vs 51,302); 4 workers: 3.65.

## Key Insights
- On one core the 36 KB page is bounded by work that is not the library's: view code and data
  (~8%), the kernel (~17%); the rest is the printer's per-byte work (escape, copies).
- A tiny page is HTTP/kernel bound: removing 20% of the cycle's allocation did not show.
- Throughput scales with processes: ache + Lwt has no shared state, sessions are signed cookies.
