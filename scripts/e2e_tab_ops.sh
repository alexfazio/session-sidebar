#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d /tmp/tern-e2e-tab-ops-XXXXXX)"
mkdir -p "$ROOT/cfg" "$ROOT/logs" "$ROOT/audit-plugin"

export TERN_CONFIG_DIR="$ROOT/cfg"
export TERN_DAEMON_SOCKET="$ROOT/daemon.sock"
export STENCIL_LOG_DIR="$ROOT/logs"

APP_PID=""
CTL="$ROOT/ctl.sock"

ctl() {
  local out
  if ! out="$(tern ctl --control "$CTL" "$@")"; then
    echo "[e2e-tab-ops] tern ctl $* failed: $out" >&2
    return 1
  fi
  printf '%s' "$out"
}

split_right_ready() {
  local expected_panes="$1"
  local prev_pane="$2"
  ctl plugins run split_right >/dev/null
  local last_state=""
  for _ in $(seq 1 50); do
    last_state="$(ctl state)"
    if node -e '
const st = JSON.parse(process.argv[1]);
const expected = Number(process.argv[2]);
const prevPane = Number(process.argv[3]);
const ok = Array.isArray(st.panes)
  && st.panes.length === expected
  && st.focused != null
  && st.focused.id !== prevPane
  && st.focused.prompt === true;
process.exit(ok ? 0 : 1);
' "$last_state" "$expected_panes" "$prev_pane"; then
      return 0
    fi
    sleep 0.1
  done
  echo "[e2e-tab-ops] Timed out waiting for split_right (expected panes=$expected_panes, prev_pane=$prev_pane): $last_state" >&2
  return 1
}

cleanup() {
  if [ -S "$CTL" ]; then
    tern ctl --control "$CTL" quit >/dev/null 2>&1 || true
  fi
  if [ -n "$APP_PID" ]; then
    for _ in $(seq 1 40); do
      kill -0 "$APP_PID" 2>/dev/null || break
      sleep 0.1
    done
    kill "$APP_PID" >/dev/null 2>&1 || true
    wait "$APP_PID" 2>/dev/null || true
  fi
  pkill -f "$ROOT/daemon.sock" >/dev/null 2>&1 || true
  rm -rf "$ROOT"
}
trap cleanup EXIT

cat > "$ROOT/cfg/settings.json" <<'JSON'
{
  "tabs": "Vertical",
  "widgets": [
    { "id": "session-sidebar/sidebar" }
  ]
}
JSON

# Ephemeral read-only audit plugin inside isolated /tmp to inspect live cx.actions:describe()
# and pane text without modifying the repository or user Tern config.
cat > "$ROOT/audit-plugin/plugin.toml" <<'TOML'
schema = 1
id = "e2e-audit"
name = "E2E Audit"
version = "0.1.0"
window = "window.luau"
TOML

cat > "$ROOT/audit-plugin/window.luau" <<'LUAU'
tern.command({
  id = "audit_keybinds",
  title = "E2E Audit: Keybinds",
  run = function(cx)
    local native_ids = {
      "close_tab",
      "reopen_closed_tab",
      "rename_tab",
      "rename_session",
      "new_session",
      "close_session",
      "move_session_up",
      "move_session_down",
      "new_tab",
      "inbox",
    }
    local native_actions = {}
    for _, id in native_ids do
      local ok, desc = pcall(function() return cx.actions:describe(id) end)
      native_actions[id] = if ok then desc else { err = tostring(desc) }
    end
    tern.kv.set("audit", {
      keys = cx.actions:keys(),
      native_actions = native_actions,
    })
  end,
})

tern.command({
  id = "write_marker",
  title = "E2E Audit: Write Marker",
  run = function(cx)
    local pane = cx.session:focused()
    if pane ~= nil then
      cx:run(pane, "printf 'SLICE6_LIVE_MARKER_1537\\n'\r")
    end
  end,
})

tern.command({
  id = "read_focused",
  title = "E2E Audit: Read Focused",
  run = function(cx)
    local pane = cx.session:focused()
    local text = ""
    if pane ~= nil then
      local read = cx.session:read(pane, { as = "text", lines = 30 })
      if type(read) == "string" then
        text = read
      end
    end
    tern.kv.set("focused_read", {
      pane = pane,
      text = text,
      session = cx.sessions:current(),
    })
  end,
})
LUAU

echo "[e2e-tab-ops] Linking tern/ plugin and ephemeral audit helper in isolated TERN_CONFIG_DIR..."
tern plugin link "$ROOT_DIR/tern" >/dev/null
tern plugin link "$ROOT/audit-plugin" >/dev/null

echo "[e2e-tab-ops] Launching isolated Tern window..."
tern --control "$CTL" "$ROOT" >"$ROOT/stdout.log" 2>"$ROOT/stderr.log" &
APP_PID=$!
for _ in $(seq 1 120); do
  if [ -S "$CTL" ]; then
    break
  fi
  if ! kill -0 "$APP_PID" 2>/dev/null; then
    echo "Tern exited prematurely" >&2
    cat "$ROOT/stderr.log" >&2 || true
    exit 1
  fi
  sleep 0.1
done
if [ ! -S "$CTL" ]; then
  echo "Timed out waiting for control socket $CTL" >&2
  exit 1
fi
tern ctl --control "$CTL" ready >/dev/null
sleep 0.5

# Dismiss any first-run permissions dialog if shown.
tern ctl --control "$CTL" click "button.mdl-cancel" >/dev/null 2>&1 || true
sleep 0.2

KV_PATH="$ROOT/cfg/plugin-data/session-sidebar/kv.json"
AUDIT_KV="$ROOT/cfg/plugin-data/e2e-audit/kv.json"

# 1. Keybind audit + native action preservation across all 17 registered plugin commands and 10 native actions.
echo "[e2e-tab-ops] 1. Auditing all 17 plugin default keybinds and 10 untouched native Tern actions..."
tern ctl --control "$CTL" plugins run plugin.e2e-audit.audit_keybinds >/dev/null
sleep 0.25
node -e '
const fs = require("node:fs");
const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8")).audit;
const expectedChords = {
  setup_widget: "ctrl+alt+e",
  next_waiting: "ctrl+alt+n",
  previous_waiting: "ctrl+alt+b",
  mark_seen: "ctrl+alt+m",
  toggle_pin: "ctrl+alt+p",
  move_pinned_up: "ctrl+alt+k",
  move_pinned_down: "ctrl+alt+j",
  toggle_pinned_collapsed: "ctrl+alt+c",
  unpin_all: "ctrl+alt+u",
  toggle_layer2: "ctrl+alt+l",
  manage_pinned: "ctrl+alt+o",
  view_filter_menu: "ctrl+alt+v",
  status_filter: "ctrl+alt+s",
  toggle_activity: "ctrl+alt+a",
  search_sessions: "ctrl+alt+q",
  move_tab_to_session: "ctrl+alt+r",
  close_other_tabs: "ctrl+alt+w",
};
const seenChords = new Set();
for (const [id, chord] of Object.entries(expectedChords)) {
  const fullAction = `plugin.session-sidebar.${id}`;
  const bound = data.keys[chord];
  if (!Array.isArray(bound) || bound.length !== 1 || bound[0] !== fullAction) {
    throw new Error(`Expected chord ${chord} bound exclusively to ${fullAction}, got ${JSON.stringify(bound)}`);
  }
  if (seenChords.has(chord)) {
    throw new Error(`Duplicate plugin default chord detected: ${chord}`);
  }
  seenChords.add(chord);
}
const expectedNativeChords = {
  close_tab: "alt+cmd+w",
  reopen_closed_tab: "alt+shift+cmd+t",
  rename_tab: "shift+cmd+r",
  new_tab: "cmd+t",
  inbox: "shift+cmd+i",
};
for (const id of [
  "close_tab", "reopen_closed_tab", "rename_tab", "rename_session",
  "new_session", "close_session", "move_session_up", "move_session_down",
  "new_tab", "inbox"
]) {
  const desc = data.native_actions[id];
  if (!desc || desc.err || desc.kind !== "builtin") {
    throw new Error(`Native action ${id} missing or altered: ${JSON.stringify(desc)}`);
  }
  if (expectedNativeChords[id]) {
    const keys = Array.isArray(desc.keys) ? desc.keys : [];
    if (!keys.includes(expectedNativeChords[id])) {
      throw new Error(`Native action ${id} lost default chord ${expectedNativeChords[id]}: ${JSON.stringify(keys)}`);
    }
  }
}
' "$AUDIT_KV"

# 2. Lossless 1-pane Move tab to session preserving pin, manual pin order, Layer 2 lifting, and live shell content.
echo "[e2e-tab-ops] 2. Moving a pinned 1-pane tab with live shell content across sessions (Default -> Beta)..."
tern ctl --control "$CTL" rename "KeepAlpha" >/dev/null
KEEP_PANE_ID="$(tern ctl --control "$CTL" state | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).focused.id)')"
tern ctl --control "$CTL" plugins run plugin.session-sidebar.toggle_pin >/dev/null
sleep 0.3

tern ctl --control "$CTL" tab new >/dev/null
sleep 0.35
tern ctl --control "$CTL" rename "MoveMe" >/dev/null
MOVE_PANE_ID="$(tern ctl --control "$CTL" state | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).focused.id)')"
tern ctl --control "$CTL" plugins run plugin.e2e-audit.write_marker >/dev/null
sleep 0.4
tern ctl --control "$CTL" plugins run plugin.session-sidebar.toggle_pin >/dev/null
sleep 0.3

tern ctl --control "$CTL" session new "Beta" >/dev/null
sleep 0.35
tern ctl --control "$CTL" rename "BetaHome" >/dev/null
sleep 0.3

# Switch back to Default -> MoveMe (tab 2) and invoke Move tab to session...
tern ctl --control "$CTL" session switch "Default" >/dev/null
sleep 0.25
tern ctl --control "$CTL" tab 2 >/dev/null
sleep 0.25

tern ctl --control "$CTL" plugins run plugin.session-sidebar.move_tab_to_session >/dev/null
sleep 0.35
PICK_MOVE_STATE="$(tern ctl --control "$CTL" state)"
node -e '
const st = JSON.parse(process.argv[1]);
if (!st.picker) {
  throw new Error("Expected move_tab_to_session to open cx:pick, got picker=null");
}
' "$PICK_MOVE_STATE"

tern ctl --control "$CTL" picker enter >/dev/null
sleep 0.5

tern ctl --control "$CTL" plugins run plugin.e2e-audit.read_focused >/dev/null
sleep 0.25
STATE_AFTER_MOVE="$(tern ctl --control "$CTL" state)"
HEADS_AFTER_MOVE="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-head")"
ROWS_AFTER_MOVE="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-row")"
node -e '
const fs = require("node:fs");
const st = JSON.parse(process.argv[1]);
const heads = JSON.parse(process.argv[2]);
const rows = JSON.parse(process.argv[3]);
const kv = JSON.parse(fs.readFileSync(process.argv[4], "utf8"));
const read = JSON.parse(fs.readFileSync(process.argv[5], "utf8")).focused_read;
const movePaneId = Number(process.argv[6]);

if (st.focused.id !== movePaneId) {
  throw new Error(`Expected moved tab pane ${movePaneId} to remain focused, got ${st.focused.id}`);
}
if (!read.session || read.session.name !== "Beta") {
  throw new Error(`Expected active session after move to be Beta, got ${JSON.stringify(read.session)}`);
}
if (!String(read.text || "").includes("SLICE6_LIVE_MARKER_1537")) {
  throw new Error(`Expected live shell marker to survive lossless 1-pane move, got: ${JSON.stringify(read.text)}`);
}
const defSess = (st.sessions || []).find((s) => s.name === "Default");
const betaSess = (st.sessions || []).find((s) => s.name === "Beta");
if (!defSess || defSess.tabs !== 1 || !betaSess || betaSess.tabs !== 2) {
  throw new Error(`Expected Default=1 tab, Beta=2 tabs after move, got ${JSON.stringify(st.sessions)}`);
}
const pins = kv.state_v1 && kv.state_v1.pins || [];
if (pins.length !== 2) {
  throw new Error(`Expected 2 pins preserved after move, got ${JSON.stringify(pins)}`);
}
if (pins[0].key.tab_name !== "KeepAlpha" || pins[0].key.session_name !== "Default") {
  throw new Error(`Expected pin[0] KeepAlpha in Default, got ${JSON.stringify(pins[0])}`);
}
if (pins[1].key.tab_name !== "MoveMe" || pins[1].key.session_name !== "Beta") {
  throw new Error(`Expected pin[1] MoveMe migrated to Beta preserving order, got ${JSON.stringify(pins[1])}`);
}
const y = (nodes, p) => {
  const n = (nodes || []).find((x) => String(x.text || "").startsWith(p));
  if (!n || !Array.isArray(n.rect)) throw new Error("Missing row " + p);
  return n.rect[1];
};
if (!(y(rows.nodes, "KeepAlpha") < y(rows.nodes, "MoveMe") && y(rows.nodes, "MoveMe") < y(heads.nodes, "Default"))) {
  throw new Error("Expected moved pinned tab MoveMe to remain lifted in manual order above Default header");
}
' "$STATE_AFTER_MOVE" "$HEADS_AFTER_MOVE" "$ROWS_AFTER_MOVE" "$KV_PATH" "$AUDIT_KV" "$MOVE_PANE_ID"

# 3. Multi-pane (2-pane split) tab refusal toast without mutating split layout.
echo "[e2e-tab-ops] 3. Verifying 2-pane split tab refusal toast without mutating split layout..."
ctl tab new >/dev/null
sleep 0.35
ctl rename "SplitTab" >/dev/null
SPLIT_PANE_1="$(ctl state | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).focused.id)')"
split_right_ready 2 "$SPLIT_PANE_1"
sleep 0.25

ctl plugins run plugin.session-sidebar.move_tab_to_session >/dev/null
sleep 0.35
SPLIT_STATE="$(ctl state)"
SPLIT_TOASTS="$(ctl tree ".toast")"
node -e '
const st = JSON.parse(process.argv[1]);
const toasts = JSON.parse(process.argv[2]);
if (st.picker !== null) {
  throw new Error("Expected multi-pane refusal NOT to open a picker, got: " + JSON.stringify(st.picker));
}
if (!Array.isArray(st.panes) || st.panes.length !== 2) {
  throw new Error("Expected 2-pane split layout untouched, got panes=" + JSON.stringify(st.panes));
}
const splitTab = (st.tabs || []).find((t) => t.title === "SplitTab");
if (!splitTab || splitTab.panes !== 2) {
  throw new Error("Expected SplitTab to retain 2 panes, got " + JSON.stringify(st.tabs));
}
const toastText = (toasts.nodes || []).map((n) => n.text || "").join(" ");
if (!toastText.includes("move_pane_to_session")) {
  throw new Error("Expected refusal toast pointing to move_pane_to_session, got: " + toastText);
}
' "$SPLIT_STATE" "$SPLIT_TOASTS"

# 4. Safe Close other tabs in session: immediate close for idle/other siblings + pin pruning + active tab focus preserved.
echo "[e2e-tab-ops] 4. Verifying close_other_tabs closes idle siblings immediately, prunes closed pins, and preserves focus..."
tern ctl --control "$CTL" session switch "Default" >/dev/null
sleep 0.25
tern ctl --control "$CTL" tab new >/dev/null
sleep 0.35
tern ctl --control "$CTL" rename "IdleSib1" >/dev/null
tern ctl --control "$CTL" plugins run plugin.session-sidebar.toggle_pin >/dev/null
sleep 0.25

tern ctl --control "$CTL" tab new >/dev/null
sleep 0.35
tern ctl --control "$CTL" rename "IdleSib2" >/dev/null
sleep 0.25

# Focus KeepAlpha (tab 1 in Default) and close idle siblings
tern ctl --control "$CTL" tab 1 >/dev/null
sleep 0.3
tern ctl --control "$CTL" plugins run plugin.session-sidebar.close_other_tabs >/dev/null
sleep 0.45

STATE_IDLE_CLOSE="$(tern ctl --control "$CTL" state)"
node -e '
const fs = require("node:fs");
const st = JSON.parse(process.argv[1]);
const kv = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const keepPaneId = Number(process.argv[3]);
if (st.picker !== null) {
  throw new Error("Expected idle-only close_other_tabs NOT to open confirmation picker");
}
if (st.focused.id !== keepPaneId) {
  throw new Error(`Expected focus kept on KeepAlpha (${keepPaneId}), got ${st.focused.id}`);
}
const defSess = (st.sessions || []).find((s) => s.name === "Default");
const betaSess = (st.sessions || []).find((s) => s.name === "Beta");
if (!defSess || defSess.tabs !== 1) {
  throw new Error("Expected Default to have 1 remaining tab (KeepAlpha), got " + JSON.stringify(st.sessions));
}
if (!betaSess || betaSess.tabs !== 3) {
  throw new Error("Expected Beta session tabs (3) completely untouched, got " + JSON.stringify(st.sessions));
}
const pins = kv.state_v1 && kv.state_v1.pins || [];
const names = pins.map((p) => p.key.tab_name);
if (names.length !== 2 || names[0] !== "KeepAlpha" || names[1] !== "MoveMe") {
  throw new Error("Expected closed IdleSib1 pin pruned leaving [KeepAlpha, MoveMe], got " + JSON.stringify(names));
}
' "$STATE_IDLE_CLOSE" "$KV_PATH" "$KEEP_PANE_ID"

# 5. Safe Close other tabs with active/waiting sibling -> 2-option cx:pick confirmation, Escape cancel, Confirm without double-prompt.
echo "[e2e-tab-ops] 5. Verifying close_other_tabs 2-option cx:pick confirmation on waiting sibling (Esc cancel + Confirm)..."
tern ctl --control "$CTL" tab new >/dev/null
sleep 0.35
tern ctl --control "$CTL" rename "WaitingSib" >/dev/null
tern ctl --control "$CTL" alert waiting NeedsApproval >/dev/null
sleep 0.3
tern ctl --control "$CTL" tab 1 >/dev/null
sleep 0.4

ctl plugins run plugin.session-sidebar.close_other_tabs >/dev/null
sleep 0.35
STATE_CONFIRM_PICK="$(ctl state)"
PICK_ROWS="$(ctl tree ".pk-row, .pick-row, [role='option'], .picker")"
node -e '
const st = JSON.parse(process.argv[1]);
const pickDom = JSON.parse(process.argv[2]);
if (!st.picker) {
  throw new Error("Expected close_other_tabs with waiting sibling to open 2-option confirmation picker");
}
const defSess = (st.sessions || []).find((s) => s.name === "Default");
if (!defSess || defSess.tabs !== 2) {
  throw new Error("Expected WaitingSib to remain open while confirmation picker is open");
}
const pickerText = JSON.stringify(st.picker) + " " + (pickDom.nodes || []).map((n) => n.text || "").join(" ");
if (!pickerText.includes("Close 1 other tab") || !pickerText.includes("Cancel")) {
  throw new Error("Expected 2-option confirmation picker with \"Close 1 other tab\" and \"Cancel\", got: " + pickerText);
}
' "$STATE_CONFIRM_PICK" "$PICK_ROWS"

# Escape cancels without closing
tern ctl --control "$CTL" picker esc >/dev/null
sleep 0.3
STATE_AFTER_ESC="$(tern ctl --control "$CTL" state)"
node -e '
const st = JSON.parse(process.argv[1]);
const defSess = (st.sessions || []).find((s) => s.name === "Default");
if (st.picker !== null || !defSess || defSess.tabs !== 2) {
  throw new Error("Expected Escape to cancel close_other_tabs without closing WaitingSib: " + JSON.stringify({ picker: st.picker, sessions: st.sessions }));
}
' "$STATE_AFTER_ESC"

# Re-invoke and confirm option 1 -> closes WaitingSib immediately without double-prompting, keeping KeepAlpha focused
tern ctl --control "$CTL" plugins run plugin.session-sidebar.close_other_tabs >/dev/null
sleep 0.3
tern ctl --control "$CTL" picker enter >/dev/null
sleep 0.45
STATE_AFTER_CONFIRM="$(tern ctl --control "$CTL" state)"
MODAL_AFTER_CONFIRM="$(tern ctl --control "$CTL" tree ".mdl")"
node -e '
const st = JSON.parse(process.argv[1]);
const modal = JSON.parse(process.argv[2]);
const keepPaneId = Number(process.argv[3]);
const defSess = (st.sessions || []).find((s) => s.name === "Default");
if (st.picker !== null || (st.dialog != null) || (modal.count || 0) !== 0) {
  throw new Error("Expected confirmation to close without any second prompt/dialog: " + JSON.stringify({ picker: st.picker, dialog: st.dialog, modal }));
}
if (!defSess || defSess.tabs !== 1) {
  throw new Error("Expected WaitingSib closed after confirmation, leaving 1 tab in Default: " + JSON.stringify(st.sessions));
}
if (st.focused.id !== keepPaneId) {
  throw new Error(`Expected focus kept on KeepAlpha (${keepPaneId}) after confirmed close, got ${st.focused.id}`);
}
' "$STATE_AFTER_CONFIRM" "$MODAL_AFTER_CONFIRM" "$KEEP_PANE_ID"

# 6. Confirm native Tern inbox remains untouched and kv.json contains zero slot IDs.
echo "[e2e-tab-ops] 6. Confirming native inbox untouched and kv.json contains zero slot IDs..."
tern ctl --control "$CTL" inbox >/dev/null
sleep 0.25
INBOX_STATE="$(tern ctl --control "$CTL" state)"
node -e '
const fs = require("node:fs");
const st = JSON.parse(process.argv[1]);
if (!st.inbox || st.inbox.open !== true) {
  throw new Error("Expected native inbox to open untouched: " + JSON.stringify(st.inbox));
}
const raw = fs.readFileSync(process.argv[2], "utf8");
for (const forbidden of ["\"tab_id\"", "\"session_id\"", "\"pane\"", "\"slot\""]) {
  if (raw.includes(forbidden)) {
    throw new Error("Forbidden window-local slot field found in kv.json: " + forbidden);
  }
}
' "$INBOX_STATE" "$KV_PATH"
tern ctl --control "$CTL" inbox close >/dev/null

# 7. Audit Tern logs for zero bind drops, handler failures, CSS errors, or budget trips.
echo "[e2e-tab-ops] 7. Auditing isolated tern.log for zero plugin bind drops, CSS errors, handler failures, or budget warnings..."
LOG_FILES=("$ROOT/logs/tern.log" "$ROOT/logs/tern-daemon.log")
FORBIDDEN_PATTERNS=(
  "plugin handler failed"
  "plugin hook exceeded its budget"
  "plugin window entry failed to load"
  "plugin style sheet has errors"
  "plugin bind left out"
  "Nothing handles"
)
for logf in "${LOG_FILES[@]}"; do
  if [ -f "$logf" ]; then
    for pat in "${FORBIDDEN_PATTERNS[@]}"; do
      if grep -Fq "$pat" "$logf"; then
        echo "Forbidden log message \"$pat\" found in $logf:" >&2
        grep -Fn "$pat" "$logf" >&2
        exit 1
      fi
    done
  fi
done

echo "Tern Tab Ops & Keybind Audit E2E passed (17/17 plugin keybinds, 10/10 native actions untouched, lossless 1-pane pinned move, 2-pane refusal toast, idle & waiting close_other_tabs, zero log warnings)."
