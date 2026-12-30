#!/bin/bash
# In-process screen: alternate render.exe of A and B, N trials, print min and median us/render for "stream".
# Usage: experiments/screen.sh <binA-dir> <binB-dir> [trials] [renders]
set -euo pipefail
A=$1/default/bench/ssr/ocaml/render.exe; B=$2/default/bench/ssr/ocaml/render.exe
T=${3:-15}; N=${4:-3000}
for i in $(seq $T); do
  echo "A $($A $N | awk '/stream/{print $2, $4}')"
  echo "B $($B $N | awk '/stream/{print $2, $4}')"
done | awk '{t[$1]=t[$1]" "$2; w[$1]=$3} END {for (k in t) {n=split(t[k],a," "); asort(a); printf "%s min %.1f med %.1f us words %s\n", k, a[1], a[int((n+1)/2)], w[k]}}' | sort
