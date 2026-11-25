#!/bin/bash
NODE_ENV=production exec node "$(dirname "$0")/../bench/ssr/node/solid.js" "$@"
