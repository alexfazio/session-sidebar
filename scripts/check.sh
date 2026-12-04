#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "==> [1/4] Typecheck (Seam 1 static SDK contract)"
"$ROOT_DIR/scripts/typecheck.sh"

echo "==> [2/4] Black-box core tests (Seam 2 Lune)"
(cd "$ROOT_DIR" && lune run tests/run.luau)

echo "==> [3/4] Isolated Tern E2E (Seam 1 live Tern)"
"$ROOT_DIR/scripts/e2e_tern.sh"

echo "==> [4/4] Reference HTML mockup 16-flow suite"
"$ROOT_DIR/scripts/test_mockup.sh"

echo ""
echo "All Session Sidebar checks passed."
