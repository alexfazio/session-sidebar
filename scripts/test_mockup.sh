#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ -z "${NODE_PATH:-}" ] && [ -d "${HOME:-}/.npm/_npx" ]; then
  for candidate in "$HOME/.npm/_npx"/*/node_modules; do
    if [ -d "$candidate/puppeteer-core" ] || [ -d "$candidate/puppeteer" ]; then
      export NODE_PATH="$candidate"
      break
    fi
  done
fi

if [ -z "${CHROME_PATH:-}" ] && [ -x "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" ]; then
  export CHROME_PATH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
fi

node "$ROOT_DIR/mockup/test_flows.js"
