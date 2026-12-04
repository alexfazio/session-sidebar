#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ -z "${NODE_PATH:-}" ]; then
  DEFAULT_NPX_PUPPETEER="/Users/alex/.npm/_npx/668c188756b835f3/node_modules"
  if [ -d "$DEFAULT_NPX_PUPPETEER/puppeteer-core" ] || [ -d "$DEFAULT_NPX_PUPPETEER/puppeteer" ]; then
    export NODE_PATH="$DEFAULT_NPX_PUPPETEER"
  fi
fi

if [ -z "${CHROME_PATH:-}" ] && [ -x "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" ]; then
  export CHROME_PATH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
fi

node "$ROOT_DIR/mockup/test_flows.js"
