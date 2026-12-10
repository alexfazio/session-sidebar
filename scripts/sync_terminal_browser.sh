#!/usr/bin/env bash
# Atomic upstream sync gate for alexfazio/terminal-browser (forks/terminal-browser).
# Fetches upstream/main, rebases herdr-fix on an isolated temporary branch, runs Rust
# protocol-invariant tests + pixel typechecks, checks the <=25-line upstream diff ceiling,
# builds an isolated dist, runs a live Herdr fly.io + terminal-browser action smoke test,
# and ONLY on green promotes locally, updates herdr-fix, and bumps the submodule pointer.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FORK_DIR="$ROOT_DIR/forks/terminal-browser"
VERIFY_PY="$ROOT_DIR/scripts/verify_terminal_browser_herdr.py"
MAX_UPSTREAM_MODIFIED_LINES=25

DRY_RUN=0
NO_PUSH=0
SKIP_LIVE=0
SHOTS=15

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --no-push) NO_PUSH=1; shift ;;
    --skip-live) SKIP_LIVE=1; shift ;;
    --shots) SHOTS="$2"; shift 2 ;;
    -h|--help)
      cat <<'USAGE'
Usage: scripts/sync_terminal_browser.sh [--dry-run] [--no-push] [--skip-live] [--shots N]

  --dry-run    Rebase on an isolated branch, test, build, and live-verify without installing,
               fast-forwarding herdr-fix, pushing, or updating the submodule pointer.
  --no-push    Promote locally and update local herdr-fix without pushing to origin.
  --skip-live  Skip live Herdr Desktop fly.io hover verification (for headless environments).
  --shots N    Number of rapid hover screenshots during live Herdr check (default: 15).
USAGE
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

run_tools() {
  if cargo --version >/dev/null 2>&1 && pnpm --version >/dev/null 2>&1; then
    "$@"
  elif command -v mise >/dev/null 2>&1; then
    mise exec rust@1.93.1 pnpm@10.13.1 -- "$@"
  else
    echo "Missing working cargo/pnpm and mise is not installed." >&2
    exit 1
  fi
}

if [[ ! -d "$FORK_DIR/.git" && ! -f "$FORK_DIR/.git" ]]; then
  echo "Fork submodule missing at $FORK_DIR. Run: git submodule update --init forks/terminal-browser" >&2
  exit 1
fi

if [[ -n "$(git -C "$FORK_DIR" status --porcelain)" ]]; then
  echo "Refusing to sync: $FORK_DIR has uncommitted changes." >&2
  exit 1
fi

if ! git -C "$FORK_DIR" remote get-url upstream >/dev/null 2>&1; then
  git -C "$FORK_DIR" remote add upstream https://github.com/zenbu-labs/terminal-browser.git
fi

ORIG_REF="$(git -C "$FORK_DIR" symbolic-ref --short HEAD 2>/dev/null || git -C "$FORK_DIR" rev-parse HEAD)"
TEMP_BRANCH="sync-candidate-$(date +%Y%m%d-%H%M%S)"
PROMOTED=0

cleanup() {
  local rc=$?
  if [[ "$PROMOTED" -eq 0 ]]; then
    git -C "$FORK_DIR" rebase --abort >/dev/null 2>&1 || true
    git -C "$FORK_DIR" checkout -q "$ORIG_REF" >/dev/null 2>&1 || true
    git -C "$FORK_DIR" branch -D "$TEMP_BRANCH" >/dev/null 2>&1 || true
  fi
  exit "$rc"
}
trap cleanup EXIT

echo "==> [1/5] Fetch upstream/main and rebase herdr-fix in isolation ($TEMP_BRANCH)"
git -C "$FORK_DIR" fetch upstream main
git -C "$FORK_DIR" checkout -q -b "$TEMP_BRANCH" herdr-fix
if ! git -C "$FORK_DIR" rebase upstream/main; then
  echo "Rebase onto upstream/main conflicted; aborted cleanly without touching working install." >&2
  exit 1
fi

echo "==> [2/5] Verify surgical upstream diff ceiling (<= $MAX_UPSTREAM_MODIFIED_LINES modified lines, 0 new deps) and run unit/property tests"
MODIFIED_EXISTING_LINES="$(git -C "$FORK_DIR" diff --diff-filter=M --numstat upstream/main..HEAD | awk '{s += $1 + $2} END {print s + 0}')"
echo "Modified lines across existing upstream files: $MODIFIED_EXISTING_LINES (limit: $MAX_UPSTREAM_MODIFIED_LINES)"
if [[ "$MODIFIED_EXISTING_LINES" -gt "$MAX_UPSTREAM_MODIFIED_LINES" ]]; then
  echo "Upstream touch ceiling exceeded ($MODIFIED_EXISTING_LINES > $MAX_UPSTREAM_MODIFIED_LINES)." >&2
  exit 1
fi
MANIFEST_DIFF="$(git -C "$FORK_DIR" diff --name-only upstream/main..HEAD -- '**/Cargo.toml' 'Cargo.toml' '**/package.json' 'package.json' 'pnpm-lock.yaml' '**/Cargo.lock' 'Cargo.lock')"
if [[ -n "$MANIFEST_DIFF" ]]; then
  echo "Refusing to sync: fork modified dependency manifests/lockfiles:" >&2
  echo "$MANIFEST_DIFF" >&2
  exit 1
fi

(
  cd "$FORK_DIR"
  run_tools cargo test --manifest-path pixel/engine/Cargo.toml -p pixel-kitty
  run_tools pnpm install --frozen-lockfile
  run_tools pnpm --filter @zenbu-labs/pixel build
  run_tools pnpm --filter './pixel/**' typecheck
)

echo "==> [3/5] Build isolated dist-release and smoke-check CLI"
(
  cd "$FORK_DIR"
  run_tools pnpm --filter @zenbu-labs/pixel build:native -- --release
  run_tools pnpm build:dist
)
STAGED_BIN="$FORK_DIR/dist-release/terminal-browser/bin/terminal-browser"
[[ -x "$STAGED_BIN" ]] || { echo "Missing staged binary at $STAGED_BIN" >&2; exit 1; }
"$STAGED_BIN" --version
"$STAGED_BIN" action --help >/dev/null

echo "==> [4/5] Live Herdr Desktop verification against isolated staged binary"
if [[ "$SKIP_LIVE" -eq 0 ]] && command -v herdr-app >/dev/null 2>&1 && herdr-app status >/dev/null 2>&1; then
  python3 "$VERIFY_PY" --bin "$STAGED_BIN" --shots "$SHOTS"
else
  echo "Skipping live Herdr Desktop verification (--skip-live or Herdr.app not running)."
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "==> [5/5] Dry run passed; leaving installed binary, herdr-fix, and submodule untouched."
  exit 0
fi

echo "==> [5/5] Promote verified build locally, fast-forward herdr-fix, and pin submodule"
(
  cd "$FORK_DIR"
  TERMINAL_BROWSER_SKIP_SETUP=1 run_tools pnpm install:dist
)
NEW_SHA="$(git -C "$FORK_DIR" rev-parse HEAD)"
git -C "$FORK_DIR" checkout -q herdr-fix
git -C "$FORK_DIR" reset --hard "$NEW_SHA"
git -C "$FORK_DIR" branch -D "$TEMP_BRANCH"
PROMOTED=1

if [[ "$NO_PUSH" -eq 0 ]]; then
  git -C "$FORK_DIR" push -u --force-with-lease origin herdr-fix
fi

echo "Promoted terminal-browser herdr-fix @ $NEW_SHA"
echo "Run 'git -C $ROOT_DIR add forks/terminal-browser' to record the bumped submodule SHA."
