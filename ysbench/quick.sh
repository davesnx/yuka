#!/bin/bash
# quick.sh "label exe path rows" ... : one wrk round per server, repeated R times, interleaved
R=${R:-2}; D=${D:-5}; T=${T:-4}; C=${C:-32}
for r in $(seq $R); do for spec in "$@"; do read -r label exe path rows <<<"$spec"
  $exe --port 8310 --rows $rows >/dev/null 2>&1 & SP=$!
  for i in $(seq 50); do curl -s -o /dev/null http://127.0.0.1:8310$path && break; sleep 0.1; done
  wrk -t$T -c$C -d2s http://127.0.0.1:8310$path >/dev/null
  out=$(wrk -t$T -c$C -d${D}s --latency http://127.0.0.1:8310$path)
  echo "$label $(echo "$out" | awk '/Requests\/sec/{print $2}') p99=$(echo "$out" | awk '$1=="99%"{print $2}')"
  kill $SP; wait $SP 2>/dev/null
done; done
