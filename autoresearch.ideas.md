# Ideas not tried
- A per-worker hook to build the app (and a live bus) after the fork, so yuka-live-pg works with
  ~workers (today the handler is built in the parent before the fork).
- Allocation-free header handling and cached head/speculation strings (experiments/batch-2/e.patch):
  30% faster cycle in process; worth keeping for its own sake if reviewed, no req/s gain measured.
- Multi-domain serving when Lwt gets a per-domain scheduler (lwt 6.1.2 has none).
- A printer that writes into the ache writer directly (no pooled bigstring copy).
