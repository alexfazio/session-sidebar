#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

run_tern() {
  echo "==> [Tern 1/3] Typecheck (Seam 1 static SDK contract)"
  "$ROOT_DIR/scripts/typecheck.sh"

  echo "==> [Tern 2/3] Black-box core tests (Seam 2 Lune)"
  (cd "$ROOT_DIR" && lune run tests/run.luau)

  echo "==> [Tern 3/3] Isolated Tern E2E (Seam 1 live Tern)"
  "$ROOT_DIR/scripts/e2e_tern.sh"
}

run_mockup() {
  echo "==> [Mockup] Reference HTML mockup 16-flow suite"
  "$ROOT_DIR/scripts/test_mockup.sh"
}

run_rex() {
  echo "==> [Rex] Rex Lua validation suite"
  "$ROOT_DIR/scripts/check_rex.sh"
}

run_herdr() {
  echo "==> [Herdr] Herdr Desktop Session Sidebar suite"
  "$ROOT_DIR/scripts/check_herdr.sh"
}

DO_TERN=0
DO_MOCKUP=0
DO_REX=0
DO_HERDR=0
EXPLICIT=0

for arg in "$@"; do
  case "$arg" in
    --all)
      DO_TERN=1; DO_MOCKUP=1; DO_REX=1; DO_HERDR=1; EXPLICIT=1
      ;;
    --tern)
      DO_TERN=1; EXPLICIT=1
      ;;
    --mockup)
      DO_MOCKUP=1; EXPLICIT=1
      ;;
    --rex)
      DO_REX=1; EXPLICIT=1
      ;;
    --herdr)
      DO_HERDR=1; EXPLICIT=1
      ;;
    -h|--help)
      echo "Usage: $0 [--all | --herdr | --rex | --tern | --mockup]"
      echo "With no flags, runs only suites matching changed files in git (falling back to --all on a clean tree)."
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

if [[ "$EXPLICIT" -eq 0 ]]; then
  CHANGED="$(cd "$ROOT_DIR" && {
    git diff --name-only
    git diff --cached --name-only
    git ls-files --others --exclude-standard
  } | sort -u)"

  if [[ -z "$CHANGED" ]]; then
    echo "Working tree clean; running all suites (pass --herdr, --rex, --tern, or --mockup to scope)."
    DO_TERN=1; DO_MOCKUP=1; DO_REX=1; DO_HERDR=1
  else
    while IFS= read -r path; do
      [[ -z "$path" ]] && continue
      case "$path" in
        *.md)
          # Docs-only edits do not require runtime or E2E test suites
          ;;
        herdr/*|tests/herdr/*|scripts/check_herdr.sh|scripts/install_herdr.sh)
          DO_HERDR=1
          ;;
        rex/*|tests/rex/*|scripts/check_rex.sh)
          DO_REX=1
          ;;
        tern/*|tests/*.luau|tests/support/*|scripts/typecheck.sh|scripts/e2e_*.sh)
          DO_TERN=1
          ;;
        mockup/*|scripts/test_mockup.sh)
          DO_MOCKUP=1
          ;;
      esac
    done <<< "$CHANGED"
  fi
fi

RAN=0
if [[ "$DO_HERDR" -eq 1 ]]; then run_herdr; RAN=1; fi
if [[ "$DO_REX" -eq 1 ]]; then run_rex; RAN=1; fi
if [[ "$DO_TERN" -eq 1 ]]; then run_tern; RAN=1; fi
if [[ "$DO_MOCKUP" -eq 1 ]]; then run_mockup; RAN=1; fi

if [[ "$RAN" -eq 0 ]]; then
  echo "No surface-specific changes detected (herdr/rex/tern/mockup); nothing to run."
  echo "Pass --all, --herdr, --rex, --tern, or --mockup to run a specific suite."
else
  echo ""
  echo "All selected Session Sidebar checks passed."
fi
