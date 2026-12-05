#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "==> [1/4] Rex Lua 5.1 unit & integration tests (LuaJIT)"
if command -v luajit >/dev/null 2>&1; then
  (cd "$ROOT_DIR" && luajit tests/rex/run.lua)
else
  echo "luajit not found; skipping LuaJIT pass."
fi

echo "==> [2/4] Rex Lua 5.1 unit & integration tests (Rex VM via rex do)"
(cd "$ROOT_DIR" && rex do tests/rex/run.lua)

echo "==> [3/4] Isolated Rex config validation (REX_CONFIG + rex config check)"
TMP_CFG="$(mktemp -d /tmp/rex-session-sidebar-check-XXXXXX)"
trap 'rm -rf "$TMP_CFG"' EXIT
ln -s "$ROOT_DIR/rex/session_sidebar" "$TMP_CFG/session_sidebar"
cat > "$TMP_CFG/init.lua" <<'LUA'
require("session_sidebar").setup()
LUA

CHECK_OUT="$(REX_CONFIG="$TMP_CFG/init.lua" rex config check 2>&1)"
echo "$CHECK_OUT"
node -e '
const out = process.argv[1];
if (!/actions:\s*11\b/.test(out)) throw new Error("Expected 11 registered actions in rex config check");
if (!/modes:\s*1\b/.test(out)) throw new Error("Expected 1 registered key mode in rex config check");
if (!/bindings:\s*27\b/.test(out)) throw new Error("Expected 27 bindings in rex config check");
if (/warn|error/i.test(out)) throw new Error("Unexpected warning or error in rex config check:\n" + out);
' "$CHECK_OUT"

echo "==> [4/4] Live read-only Rex server snapshot & model smoke test"
SMOKE_SCRIPT="$TMP_CFG/smoke.lua"
cat > "$SMOKE_SCRIPT" <<'LUA'
local snapshot = require("session_sidebar.lib.snapshot")
local model = require("session_sidebar.lib.model")
local status = require("session_sidebar.lib.status")
local state_mod = require("session_sidebar.lib.state")

local persisted = state_mod.normalize(nil)
local snap = snapshot.collect(rex, {}, {
  local_host_label = "This Mac",
  pinned_label = "★ Pinned",
  include_remote_hosts = true,
  remote_block_details = false,
}, persisted, { include_details = false })

local items = model.build_switcher_items(snap, persisted, os.time())
local waiting = status.waiting_queue(snap.tabs)
return {
  hosts = #snap.hosts,
  tabs = #snap.tabs,
  switcher_items = #items,
  waiting_count = #waiting,
}
LUA
SMOKE_OUT="$(rex do "$SMOKE_SCRIPT" --json)"
echo "$SMOKE_OUT"
node -e '
const d = JSON.parse(process.argv[1]);
if (!(d.hosts >= 1)) throw new Error("Expected >= 1 host in live Rex snapshot");
if (!(d.tabs >= d.hosts)) throw new Error("Expected session.attach_all to collect tabs across all hosts, got: " + JSON.stringify(d));
' "$SMOKE_OUT"

echo ""
echo "All Rex Session Sidebar checks passed."
