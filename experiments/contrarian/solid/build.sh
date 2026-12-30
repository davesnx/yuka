#!/bin/sh
set -eu
cd "$(dirname "$0")"
cp ../../../bench/keyed/solid/src/main.jsx render.jsx
sed -e 's/import { render } from "solid-js\/web";/import { hydrate } from "solid-js\/web";/' -e 's/^render(() => {/hydrate(() => {/' render.jsx > hydrate.jsx
for v in render:0 hydrate:1 counter:0 counter_hydrate:1; do
  n=${v%%:*}; h=${v##*:}
  ENTRY=$n.jsx HYDRATABLE=$h OUT=out/$n.min.js node_modules/.bin/rollup -c --silent
  ENTRY=$n.jsx HYDRATABLE=$h MIN=0 OUT=out/$n.raw.js node_modules/.bin/rollup -c --silent
  ../../../node_modules/.bin/esbuild out/$n.raw.js --minify --outfile=out/$n.esb.js --log-level=warning
done
node ../gz.ts out/*.js
