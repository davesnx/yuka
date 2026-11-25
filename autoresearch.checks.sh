#!/bin/bash
# Usage: ./autoresearch.checks.sh <candidate-checkout>
# The bench page from the candidate yuka-server: same status, headers and bytes as at the
# start (rows 100 and 0, GET and HEAD); and the server, golden, safety and cycle tests.
set -euo pipefail
cd "$1"
E=/home/me/workplace/davesnx/yuka/.workplace/ys-autoresearch-expected
sw=/home/me/workplace/davesnx/yuka
opam exec --switch=$sw -- dune build --root . @server/runtest @bench/ssr/ocaml/runtest @test/safety/runtest @test/cycle/runtest
opam exec --switch=$sw -- dune build --root . --profile=release ./ysbench/ys_ssr.exe
port=$((8330 + RANDOM % 50))
for rows in 100 0; do
  _build/default/ysbench/ys_ssr.exe --port $port --rows $rows >/dev/null 2>&1 & sp=$!
  trap 'kill $sp 2>/dev/null || true' EXIT
  for i in $(seq 50); do curl -s -o /dev/null http://127.0.0.1:$port/stream && break; sleep 0.1; done
  t=$(mktemp -d)
  curl -s -D $t/head http://127.0.0.1:$port/stream -o $t/body
  curl -s -I http://127.0.0.1:$port/stream -o $t/headreq
  kill $sp; wait $sp 2>/dev/null || true
  cmp $t/body $E/body-$rows.html
  diff <(tr -d '\r' < $t/head | tr 'A-Z' 'a-z' | sort) <(tr -d '\r' < $E/head-$rows.txt | tr 'A-Z' 'a-z' | sort)
  diff <(tr -d '\r' < $t/headreq | tr 'A-Z' 'a-z' | sort) <(tr -d '\r' < $E/headreq-$rows.txt | tr 'A-Z' 'a-z' | sort)
done
echo CHECKS OK
