#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
esb="$root/node_modules/.bin/esbuild"
out="$here/out"
mkdir -p "$out"
b=${BUILD_DIR:-_build_contra}
"$esb" "$root/$b/default/experiments/contrarian/ml/out/experiments/contrarian/ml/main.js" --bundle --format=iife --minify --log-level=warning --outfile="$out/ml.js" --metafile="$out/ml.meta.json"
"$esb" "$root/$b/default/experiments/contrarian/mlu/out/experiments/contrarian/mlu/main.js" --bundle --format=iife --minify --log-level=warning --outfile="$out/mlu.js"
"$esb" "$here/js/main.js" --bundle --format=iife --minify --log-level=warning --outfile="$out/js.js"
"$esb" "$root/$b/default/bench/keyed/yuka/out/bench/keyed/yuka/main.js" --bundle --format=iife --minify --define:__YUKA_DEV__=false --log-level=warning --outfile="$out/yuka.js"
node "$here/gz.ts" "$out/ml.js" "$out/mlu.js" "$out/js.js" "$out/yuka.js" "$here/solid/out/render.esb.js" "$here/solid/out/hydrate.esb.js" "$here/solid/out/render.min.js" "$here/solid/out/hydrate.min.js"
