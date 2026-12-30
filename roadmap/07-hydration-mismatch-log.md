# Hydration mismatch log

Type: wayfinder:task
Blocked by: none
Claimed by: none

## Question

Build: in development, the client logs when the server HTML does not match.

## Resolution

In development, hydration now logs one `console.error` when the server HTML does not have the node the island expects, for example `yuka hydration mismatch in island Counter at div: expected <span>, found <p>`. The path is the tag path from the island root to the parent of the missing node. A run of mismatches at the same server node logs once. Text content that differs is still patched without a log.

The switch is the dune profile. `src/dune` writes `dev.ml` with `enabled = true` in every profile except `release`. Melange removes the guarded calls in a release build, so the bundle does not import the logging module (`src/mismatch.ml`). `make size` builds with `--profile=release`; the keyed app bundle is byte-identical before and after (33500 B, 11015 B gzip).

Test: `island hydration mismatch logged` in `test/melange/island_cases.ml`. The registry test fixtures had `<!--[-->` markers around only-child holes that the server does not write; the new log found them, and they are fixed.
