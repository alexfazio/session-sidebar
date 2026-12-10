#!/usr/bin/env bash
# Atomic upstream sync gate for alexfazio/terminal-browser (forks/terminal-browser).
# Fetches upstream/main, rebases herdr-fix on an isolated temporary branch, runs Rust
# protocol-invariant tests + pixel typechecks, checks the <=25-line upstream diff ceiling,
# builds an isolated dist, runs a live Herdr fly.io + terminal-browser action smoke test,
# and ONLY on green promotes locally, updates herdr-fix, optionally deploys to remote hosts,
# and reminds you to bump the submodule pointer.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FORK_DIR="$ROOT_DIR/forks/terminal-browser"
VERIFY_PY="$ROOT_DIR/scripts/verify_terminal_browser_herdr.py"
MAX_UPSTREAM_MODIFIED_LINES=25

DRY_RUN=0
NO_PUSH=0
SKIP_LIVE=0
DEPLOY_ONLY=0
SHOTS=15
DEPLOY_HOSTS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --no-push) NO_PUSH=1; shift ;;
    --skip-live) SKIP_LIVE=1; shift ;;
    --deploy-only) DEPLOY_ONLY=1; shift ;;
    --deploy)
      [[ $# -ge 2 ]] || { echo "--deploy requires a host name" >&2; exit 2; }
      DEPLOY_HOSTS+=("$2")
      shift 2
      ;;
    --shots) SHOTS="$2"; shift 2 ;;
    -h|--help)
      cat <<'USAGE'
Usage: scripts/sync_terminal_browser.sh [options]

  --dry-run        Rebase on an isolated branch, test, build, and live-verify without installing,
                   fast-forwarding herdr-fix, pushing, deploying to remotes, or bumping the submodule.
  --no-push        Promote locally and update local herdr-fix without pushing to origin.
  --skip-live      Skip live Herdr Desktop fly.io hover verification (for headless environments).
  --shots N        Number of rapid hover screenshots during live Herdr check (default: 15).
  --deploy HOST    Deploy the verified herdr-fix build to HOST (repeatable; resolves Herdr machine
                   aliases via `hc machine ls`). Same-arch hosts install the local tarball via SHA-256
                   verified install.sh; cross-arch hosts build & install the pinned SHA remotely.
  --deploy-only    Skip upstream rebase/local rebuild and deploy the current herdr-fix commit to the
                   --deploy HOST targets.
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

detect_platform() {
  case "$1" in
    Darwin-arm64) echo "darwin-arm64" ;;
    Darwin-x86_64) echo "darwin-x64" ;;
    Linux-x86_64|Linux-amd64) echo "linux-x64" ;;
    Linux-aarch64|Linux-arm64) echo "linux-arm64" ;;
    *) echo "unsupported" ;;
  esac
}

resolve_ssh_target() {
  local host="$1"
  if command -v hc >/dev/null 2>&1; then
    local mapped
    mapped="$(hc machine ls 2>/dev/null | node -e '
      const fs = require("fs");
      const name = process.argv[1];
      const raw = fs.readFileSync(0, "utf8").trim();
      if (!raw.startsWith("{")) process.exit(0);
      const data = JSON.parse(raw);
      const m = (data.machines || []).find((x) => x.name === name);
      if (m && m.target) process.stdout.write(m.target);
    ' "$host" 2>/dev/null || true)"
    if [[ -n "$mapped" ]]; then
      echo "$mapped"
      return
    fi
  fi
  echo "$host"
}

deploy_remote_host() {
  local host="$1"
  local target_sha="$2"
  local ssh_target
  ssh_target="$(resolve_ssh_target "$host")"
  local local_plat remote_uname remote_plat
  local_plat="$(detect_platform "$(uname -s)-$(uname -m)")"
  remote_uname="$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$ssh_target" 'printf "%s-%s\n" "$(uname -s)" "$(uname -m)"')"
  remote_plat="$(detect_platform "$remote_uname")"
  if [[ "$remote_plat" == "unsupported" ]]; then
    echo "Unsupported remote platform on $host ($ssh_target): $remote_uname" >&2
    exit 1
  fi

  local mode="remote-build"
  if [[ "$remote_plat" == "$local_plat" ]]; then
    mode="copy-bundle"
  fi
  echo "==> [deploy:$host] ssh=$ssh_target platform=$remote_plat mode=$mode sha=${target_sha:0:7}"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "    (dry-run: skipping remote install on $host)"
    return 0
  fi

  if [[ "$mode" == "copy-bundle" ]]; then
    local out="$FORK_DIR/dist-release"
    local manifest="$out/manifest-$local_plat.json"
    if [[ ! -f "$manifest" ]]; then
      echo "Missing local $manifest; run without --deploy-only or build dist-release first." >&2
      exit 1
    fi
    local tarball sha256 size version channel rdir
    tarball="$out/$(node -p "require('$manifest').file")"
    sha256="$(node -p "require('$manifest').sha256")"
    size="$(node -p "require('$manifest').size")"
    version="$(node -p "require('$manifest').version")"
    channel="$(node -p "require('$manifest').channel")"
    rdir="$(ssh -o BatchMode=yes "$ssh_target" 'mktemp -d')"
    scp -o BatchMode=yes "$tarball" "$ssh_target:$rdir/terminal-browser.tar.gz"
    scp -o BatchMode=yes "$FORK_DIR/scripts/install.sh" "$ssh_target:$rdir/install.sh"
    ssh -o BatchMode=yes "$ssh_target" "TERMINAL_BROWSER_SKIP_SETUP=1 bash -c '
      set -euo pipefail
      trap \"rm -rf $rdir\" EXIT
      sed -e \"s|__PLATFORMS__|$remote_plat file://$rdir/terminal-browser.tar.gz $sha256 $size|\" \
          -e \"s|__VERSION__|$version|\" \
          -e \"s|__CHANNEL__|$channel|\" \
          \"$rdir/install.sh\" | bash
      export PATH=\"\$HOME/.local/bin:\$PATH\"
      terminal-browser --version
      terminal-browser action --help >/dev/null
    '"
  else
    if [[ "$NO_PUSH" -eq 1 ]] && ! git -C "$FORK_DIR" branch -r --contains "$target_sha" | grep -q 'origin/herdr-fix'; then
      echo "Refusing remote-build deploy on $host: commit $target_sha is not pushed to origin/herdr-fix (drop --no-push)." >&2
      exit 1
    fi
    local fork_url
    fork_url="$(git -C "$FORK_DIR" remote get-url origin)"
    ssh -o BatchMode=yes "$ssh_target" "bash -s" -- "$fork_url" "$target_sha" <<'REMOTE_EOF'
set -euo pipefail
FORK_URL="$1"
TARGET_SHA="$2"
export PATH="$HOME/.local/bin:$PATH"

run_remote_tools() {
  if cargo --version >/dev/null 2>&1 && pnpm --version >/dev/null 2>&1; then
    "$@"
  else
    if ! command -v mise >/dev/null 2>&1; then
      curl -fsSL https://mise.run | sh
    fi
    MISE_BIN="$(command -v mise || echo "$HOME/.local/bin/mise")"
    "$MISE_BIN" install rust@1.93.1 pnpm@10.13.1
    "$MISE_BIN" exec rust@1.93.1 pnpm@10.13.1 -- "$@"
  fi
}

BUILD_DIR="$HOME/.cache/session-sidebar/terminal-browser"
mkdir -p "$(dirname "$BUILD_DIR")"
if [ ! -d "$BUILD_DIR/.git" ]; then
  git clone --branch herdr-fix "$FORK_URL" "$BUILD_DIR"
else
  git -C "$BUILD_DIR" fetch origin herdr-fix
fi
git -C "$BUILD_DIR" checkout -q "$TARGET_SHA"

cd "$BUILD_DIR"
run_remote_tools cargo test --manifest-path pixel/engine/Cargo.toml -p pixel-kitty --quiet
run_remote_tools pnpm install --frozen-lockfile
run_remote_tools pnpm --filter @zenbu-labs/pixel build
run_remote_tools pnpm --filter @zenbu-labs/pixel build:native -- --release
run_remote_tools pnpm build:dist
TERMINAL_BROWSER_SKIP_SETUP=1 run_remote_tools pnpm install:dist
terminal-browser --version
terminal-browser action --help >/dev/null
REMOTE_EOF
  fi
}

if [[ ! -d "$FORK_DIR/.git" && ! -f "$FORK_DIR/.git" ]]; then
  echo "Fork submodule missing at $FORK_DIR. Run: git submodule update --init forks/terminal-browser" >&2
  exit 1
fi

if [[ "$DEPLOY_ONLY" -eq 1 ]]; then
  if [[ "${#DEPLOY_HOSTS[@]}" -eq 0 ]]; then
    echo "--deploy-only requires at least one --deploy HOST" >&2
    exit 2
  fi
  PINNED_SHA="$(git -C "$FORK_DIR" rev-parse herdr-fix)"
  for host in "${DEPLOY_HOSTS[@]}"; do
    deploy_remote_host "$host" "$PINNED_SHA"
  done
  exit 0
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
  NEW_SHA="$(git -C "$FORK_DIR" rev-parse HEAD)"
  for host in "${DEPLOY_HOSTS[@]}"; do
    deploy_remote_host "$host" "$NEW_SHA"
  done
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

for host in "${DEPLOY_HOSTS[@]}"; do
  deploy_remote_host "$host" "$NEW_SHA"
done

echo "Promoted terminal-browser herdr-fix @ $NEW_SHA"
echo "Run 'git -C $ROOT_DIR add forks/terminal-browser' to record the bumped submodule SHA."
