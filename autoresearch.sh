#!/bin/bash
# Usage: ./autoresearch.sh <candidate-checkout> <best-bin-dir> [stream|plain] [rounds]
# Builds ysbench/ys_ssr.exe (the bench page on yuka-server) in the candidate (release),
# snapshots it, and runs bench/ssr/run.ts interleaved: candidate vs best.
#   stream: /stream, 100 rows (36,173 B), wrk -t4 -c32 (one-core comparison)
#   plain:  /stream, 0 rows (tiny page), wrk -t16 -c256 (server throughput, any number of cores)
set -euo pipefail
cand=$(cd "$1" && pwd); best=$(cd "$2" && pwd); mode=${3:-stream}; rounds=${4:-5}
switch=/home/me/workplace/davesnx/yuka
bins=/home/me/workplace/davesnx/yuka/.workplace/ys-autoresearch-bins
(cd "$cand" && opam exec --switch=$switch -- dune build --root . --profile=release ./ysbench/ys_ssr.exe 2>&1 | tail -30)
tag=$(cd "$cand" && { git rev-parse --short HEAD; git diff HEAD | sha256sum | cut -c1-8; } | paste -sd-)
dir=$bins/$tag/default/bench/ssr/ocaml; mkdir -p "$dir"
cp -f "$cand/_build/default/ysbench/ys_ssr.exe" "$dir/yuka_ssr.exe"
echo "candidate bin: $bins/$tag" >&2
case $mode in
  stream) args=(--rows 100 --threads 4 --connections 32) ;;
  plain) args=(--rows 0 --threads 16 --connections 256) ;;
esac
out=$(mktemp /tmp/ys-ar-XXXX.json)
node /home/me/workplace/davesnx/yuka/bench/ssr/run.ts --build-dir "$bins/$tag" --baseline-build-dir "$best" \
  "${args[@]}" --only yuka-stream,yuka-stream-baseline --interleave --rounds "$rounds" --out "$out" >&2
node -e '
const r = require(process.argv[1]).results;
const c = r.find(x => x.name === "yuka-stream"), b = r.find(x => x.name === "yuka-stream-baseline");
const pr = c.rounds.map((x, i) => x.rps / b.rounds[i].rps).sort((a, b) => a - b);
console.log(`METRIC ratio=${(c.rps / b.rps).toFixed(4)}`);
console.log(`METRIC paired_ratio_median=${pr[pr.length >> 1].toFixed(4)}`);
console.log(`METRIC paired_ratio_min=${pr[0].toFixed(4)}`);
console.log(`METRIC paired_ratio_max=${pr[pr.length - 1].toFixed(4)}`);
console.log(`METRIC rps=${c.rps.toFixed(0)}`);
console.log(`METRIC baseline_rps=${b.rps.toFixed(0)}`);
console.log(`METRIC p99_ms=${c.p99.toFixed(2)}`);
console.log(`METRIC bytes=${c.bytes}`);
console.log(`METRIC baseline_bytes=${b.bytes}`);
' "$out"
echo "result json: $out" >&2
