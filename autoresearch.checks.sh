#!/bin/bash
# Usage: ./autoresearch.checks.sh <candidate-checkout>
# Fast correctness gate: dev build of the bench and its golden test (byte-identical
# page), plus the server-rendering tests. The full @runtest and make size run before
# a kept commit on the coordinator branch.
set -euo pipefail
cd "$1"
opam exec --switch=/home/me/workplace/davesnx/yuka -- dune build --root . @bench/ssr/ocaml/runtest
