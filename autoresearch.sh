#!/bin/bash
# Usage: ./autoresearch.sh <candidate-checkout> <best-bin-dir> [rounds]
# Builds the candidate (release), snapshots its yuka_ssr.exe, then runs the
# interleaved wrk benchmark of yuka-stream (candidate) vs yuka-stream-baseline
# (best). Prints METRIC lines. The primary metric is the ratio of medians.
set -euo pipefail
cand=$(cd "$1" && pwd)
best=$(cd "$2" && pwd)
rounds=${3:-5}
switch=/home/me/workplace/davesnx/yuka
bins=/home/me/workplace/davesnx/yuka/.workplace/ssr-autoresearch-bins
(cd "$cand" && opam exec --switch=$switch -- dune build --root . --profile=release @bench/ssr/ocaml/all 2>&1 | tail -30)
tag=$(cd "$cand" && { git rev-parse --short HEAD; git diff HEAD | sha256sum | cut -c1-8; } | paste -sd-)
dir=$bins/$tag/default/bench/ssr/ocaml
mkdir -p "$dir"
cp -f "$cand/_build/default/bench/ssr/ocaml/yuka_ssr.exe" "$cand/_build/default/bench/ssr/ocaml/render.exe" "$dir/"
echo "candidate bin: $bins/$tag" >&2
out=$(mktemp /tmp/ssr-ar-XXXX.json)
node "$cand/bench/ssr/run.ts" --build-dir "$bins/$tag" --baseline-build-dir "$best" \
  --only yuka-stream,yuka-stream-baseline --interleave --rounds "$rounds" --out "$out" >&2
node -e '
const r = require(process.argv[1]).results;
const c = r.find(x => x.name === "yuka-stream"), b = r.find(x => x.name === "yuka-stream-baseline");
const pr = c.rounds.map((x, i) => x.rps / b.rounds[i].rps).sort((a, b) => a - b);
const med = pr[pr.length >> 1];
console.log(`METRIC ratio=${(c.rps / b.rps).toFixed(4)}`);
console.log(`METRIC paired_ratio_median=${med.toFixed(4)}`);
console.log(`METRIC paired_ratio_min=${pr[0].toFixed(4)}`);
console.log(`METRIC paired_ratio_max=${pr[pr.length - 1].toFixed(4)}`);
console.log(`METRIC rps=${c.rps.toFixed(0)}`);
console.log(`METRIC baseline_rps=${b.rps.toFixed(0)}`);
console.log(`METRIC p99_ms=${c.p99.toFixed(2)}`);
console.log(`METRIC bytes=${c.bytes}`);
console.log(`METRIC baseline_bytes=${b.bytes}`);
' "$out"
echo "result json: $out" >&2
