#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d /tmp/tern-e2e-views-search-XXXXXX)"
mkdir -p "$ROOT/cfg" "$ROOT/logs"

export TERN_CONFIG_DIR="$ROOT/cfg"
export TERN_DAEMON_SOCKET="$ROOT/daemon.sock"
export STENCIL_LOG_DIR="$ROOT/logs"

APP_PID=""
CTL="$ROOT/ctl.sock"

ctl() {
  local out
  if ! out="$(tern ctl --control "$CTL" "$@" 2>&1)"; then
    echo "[e2e-views-search] tern ctl $* failed: $out" >&2
    return 1
  fi
  printf '%s' "$out"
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
    wait "$APP_PID" >/dev/null 2>&1 || true
  fi
  pkill -f "$ROOT/daemon.sock" >/dev/null 2>&1 || true
  rm -rf "$ROOT"
}
trap cleanup EXIT

focused_pane() {
  tern ctl --control "$CTL" state | node -e 'const s = JSON.parse(require("fs").readFileSync(0, "utf8")); console.log(s.focused.id);'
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
  echo "[e2e-views-search] Timed out waiting for split_right (expected panes=$expected_panes, prev_pane=$prev_pane): $last_state" >&2
  return 1
}

pick_item_by_text() {
  local needle="$1"
  local delta="NOT_FOUND"
  for _ in 1 2 3 4 5; do
    local picker_rows
    picker_rows="$(tern ctl --control "$CTL" tree "[role='option']")"
    delta="$(node -e '
const tree = JSON.parse(process.argv[1]);
const needle = process.argv[2];
const nodes = tree.nodes || [];
const target = nodes.findIndex((n) => String(n.text || "").includes(needle));
if (target < 0) {
  console.log("NOT_FOUND");
  process.exit(0);
}
const cur = nodes.findIndex((n) => n["aria-selected"] === "true" || String(n.class || "").includes("sel"));
const base = cur >= 0 ? cur : 0;
console.log(target - base);
' "$picker_rows" "$needle")"
    if [ "$delta" != "NOT_FOUND" ]; then
      break
    fi
    tern ctl --control "$CTL" picker down 8 >/dev/null
    sleep 0.15
  done
  if [ "$delta" = "NOT_FOUND" ]; then
    echo "Picker item not found after scrolling: $needle" >&2
    exit 1
  fi
  if [ "$delta" -gt 0 ]; then
    tern ctl --control "$CTL" picker down "$delta" >/dev/null
    sleep 0.1
  elif [ "$delta" -lt 0 ]; then
    local up=$(( -delta ))
    tern ctl --control "$CTL" picker up "$up" >/dev/null
    sleep 0.1
  fi
  tern ctl --control "$CTL" picker enter >/dev/null
  sleep 0.35
}

click_widget_button() {
  local btn_label="$1"
  tern ctl --control "$CTL" widgets card session-sidebar/activity >/dev/null
  sleep 0.3
  local btns coords
  btns="$(tern ctl --control "$CTL" tree "button.wgc-plugin-act")"
  coords="$(node -e '
const tree = JSON.parse(process.argv[1]);
const label = process.argv[2];
const match = (tree.nodes || []).find((n) => n.text === label);
if (!match || !Array.isArray(match.rect)) {
  throw new Error("Widget button \"" + label + "\" not found in: " + JSON.stringify(tree.nodes));
}
console.log(Math.round(match.rect[0] + match.rect[2] / 2) + " " + Math.round(match.rect[1] + match.rect[3] / 2));
' "$btns" "$btn_label")"
  # shellcheck disable=SC2086
  tern ctl --control "$CTL" click $coords >/dev/null
  sleep 0.35
}

cat > "$ROOT/cfg/settings.json" <<'JSON'
{
  "tabs": "Vertical",
  "widgets": [
    { "id": "session-sidebar/filter" },
    { "id": "session-sidebar/activity" }
  ]
}
JSON

echo "[e2e-views-search] Linking tern/ plugin in isolated TERN_CONFIG_DIR..."
tern plugin link "$ROOT_DIR/tern" >/dev/null

echo "[e2e-views-search] Launching isolated Tern window and building multi-session workspace..."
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
sleep 0.45

# Dismiss first-run permissions modal if shown.
tern ctl --control "$CTL" click "button.mdl-cancel" >/dev/null 2>&1 || true
sleep 0.2

KV_PATH="$ROOT/cfg/plugin-data/session-sidebar/kv.json"

# Session Default: Alpha-Main (other) + Alpha-Wait (waiting alert)
tern ctl --control "$CTL" rename "Alpha-Main" >/dev/null
ALPHA_MAIN_PANE="$(focused_pane)"

tern ctl --control "$CTL" tab new >/dev/null
tern ctl --control "$CTL" ready >/dev/null
tern ctl --control "$CTL" rename "Alpha-Wait" >/dev/null
ALPHA_WAIT_PANE="$(focused_pane)"
tern ctl --control "$CTL" alert waiting NeedsApproval >/dev/null

cat > "$ROOT/set_title.sh" <<'SH'
#!/bin/sh
printf '\033]0;PaneNeedle77\007'
sleep 30
SH
chmod +x "$ROOT/set_title.sh"

# Session HiddenGroup: Folded-Work with a 2-pane split where pane 2 has distinctive title "PaneNeedle77"
ctl session new "HiddenGroup" >/dev/null
sleep 0.35
ctl rename "Folded-Work" >/dev/null
FOLDED_PANE_1="$(focused_pane)"
split_right_ready 2 "$FOLDED_PANE_1"
ctl type "$ROOT/set_title.sh" >/dev/null
ctl key Enter >/dev/null
sleep 0.5

# Session QuietVault: Vault-Shell (stays folded throughout Search jump to verify saved folds untouched!)
ctl session new "QuietVault" >/dev/null
sleep 0.35
ctl rename "Vault-Shell" >/dev/null
sleep 0.25

# Switch back to Default -> Alpha-Main, then collapse HiddenGroup and QuietVault in the vertical sidebar
tern ctl --control "$CTL" session switch "Default" >/dev/null
sleep 0.25
tern ctl --control "$CTL" tab 1 >/dev/null
sleep 0.35

# Collapse HiddenGroup and QuietVault via clicking their sidebar headers (re-query coords after each fold)
for sess_name in "HiddenGroup" "QuietVault"; do
  HEADS_JSON="$(ctl tree "aside#sidebar button.nav-head")"
  COORDS="$(node -e '
const tree = JSON.parse(process.argv[1]);
const name = process.argv[2];
const head = (tree.nodes || []).find((n) => String(n.text || "").startsWith(name));
if (!head || !Array.isArray(head.rect)) throw new Error("Missing session header " + name + ": " + JSON.stringify(tree.nodes));
console.log(Math.round(head.rect[0] + head.rect[2] / 2) + " " + Math.round(head.rect[1] + head.rect[3] / 2));
' "$HEADS_JSON" "$sess_name")"
  # shellcheck disable=SC2086
  ctl click $COORDS >/dev/null
  sleep 0.25
done

COLLAPSED_BEFORE="$(tern ctl --control "$CTL" tree "aside#sidebar div.nav-group.collapsed")"
node -e '
const col = JSON.parse(process.argv[1]);
if (col.count !== 2) {
  throw new Error("Expected 2 collapsed sessions (HiddenGroup & QuietVault) before Search, got " + col.count);
}
' "$COLLAPSED_BEFORE"

echo "[e2e-views-search] 1. Opening Search via #widgetbar button, typing split pane title from collapsed session, pressing Enter..."
click_widget_button "Search"

PICKER_OPEN="$(tern ctl --control "$CTL" state)"
node -e '
const s = JSON.parse(process.argv[1]);
if (!s.picker) throw new Error("Expected #widgetbar Search button to open cx:pick");
' "$PICKER_OPEN"

# Type the 2nd split pane title "PaneNeedle77" from collapsed session HiddenGroup!
ctl type "PaneNeedle77" >/dev/null
sleep 0.3
SEARCH_OPTIONS="$(ctl tree "[role='option']")"
node -e '
const opts = JSON.parse(process.argv[1]);
const texts = (opts.nodes || []).map((n) => String(n.text || ""));
if (opts.count !== 1 || !texts[0].includes("Folded-Work") || !texts[0].includes("PaneNeedle77")) {
  throw new Error("Expected typing pane title PaneNeedle77 to filter to Folded-Work, got: " + JSON.stringify(texts));
}
' "$SEARCH_OPTIONS"

# Press Enter -> switches to HiddenGroup and focuses Folded-Work without unfolding saved folds!
tern ctl --control "$CTL" picker enter >/dev/null
sleep 0.45

STATE_AFTER_SEARCH="$(tern ctl --control "$CTL" state)"
COLLAPSED_AFTER="$(tern ctl --control "$CTL" tree "aside#sidebar div.nav-group.collapsed")"
node -e '
const fs = require("node:fs");
const st = JSON.parse(process.argv[1]);
const col = JSON.parse(process.argv[2]);
const kv = JSON.parse(fs.readFileSync(process.argv[3], "utf8"));
const pane1 = Number(process.argv[4]);
const tabPaneIds = (st.panes || []).map((p) => p.id);
if (!tabPaneIds.includes(pane1) || !tabPaneIds.includes(st.focused.id)) {
  throw new Error("Expected Search Enter to switch into Folded-Work tab (pane " + pane1 + "), got focused=" + st.focused.id + " panes=" + JSON.stringify(tabPaneIds));
}
// Verify Search Enter did NOT mutate other saved folds (QuietVault stays collapsed; Tern natively reveals only the opened session)
const quietStillCollapsed = (col.nodes || []).some((n) => String(n.text || "").includes("QuietVault"));
if (!quietStillCollapsed) {
  throw new Error("Expected Search Enter NOT to unfold other saved collapsed sessions (QuietVault): " + JSON.stringify(col.nodes));
}
const rawKv = JSON.stringify(kv);
if (rawKv.includes("PaneNeedle77")) {
  throw new Error("Search query must never persist into kv.json");
}
' "$STATE_AFTER_SEARCH" "$COLLAPSED_AFTER" "$KV_PATH" "$FOLDED_PANE_1"

echo "[e2e-views-search] 2. Testing Search palette command with session name query and Escape dismissal..."
ctl plugins run plugin.session-sidebar.search_sessions >/dev/null
sleep 0.3
ctl type "QuietVault" >/dev/null
sleep 0.25
VAULT_OPTIONS="$(ctl tree "[role='option']")"
node -e '
const opts = JSON.parse(process.argv[1]);
const texts = (opts.nodes || []).map((n) => String(n.text || ""));
if (opts.count !== 1 || !texts[0].includes("Vault-Shell") || !texts[0].includes("QuietVault")) {
  throw new Error("Expected typing session name QuietVault to filter to Vault-Shell, got: " + JSON.stringify(texts));
}
' "$VAULT_OPTIONS"

# Escape dismisses Search without switching focus or unfolding searched collapsed session QuietVault
BEFORE_ESC_PANE="$(focused_pane)"
tern ctl --control "$CTL" picker esc >/dev/null
sleep 0.25
AFTER_ESC_STATE="$(tern ctl --control "$CTL" state)"
COLLAPSED_AFTER_ESC="$(ctl tree "aside#sidebar div.nav-group.collapsed")"
node -e '
const st = JSON.parse(process.argv[1]);
const col = JSON.parse(process.argv[2]);
const prevPane = Number(process.argv[3]);
if (st.picker !== null) throw new Error("Expected Escape to close Search picker");
if (st.focused.id !== prevPane) throw new Error("Expected Escape not to move focus");
const quietStillCollapsed = (col.nodes || []).some((n) => String(n.text || "").includes("QuietVault"));
if (!quietStillCollapsed) {
  throw new Error("Expected searching inside collapsed QuietVault + Escape NOT to unfold QuietVault: " + JSON.stringify(col.nodes));
}
' "$AFTER_ESC_STATE" "$COLLAPSED_AFTER_ESC" "$BEFORE_ESC_PANE"

echo "[e2e-views-search] 3. Testing #widgetbar Activity button, collapsed Other, P10 pin from Activity, and Toggle Activity memory (Host vs Group)..."
# Return to Default -> Alpha-Main
tern ctl --control "$CTL" session switch "Default" >/dev/null
sleep 0.2
tern ctl --control "$CTL" tab 1 >/dev/null
sleep 0.3

click_widget_button "Open"

ACT_STATE="$(tern ctl --control "$CTL" state)"
ACT_OPTIONS="$(tern ctl --control "$CTL" tree "[role='option']")"
node -e '
const fs = require("node:fs");
const st = JSON.parse(process.argv[1]);
const opts = JSON.parse(process.argv[2]);
const kv = JSON.parse(fs.readFileSync(process.argv[3], "utf8"));
if (!st.picker) throw new Error("Expected #widgetbar Activity button to open Activity cx:pick");
if (kv.state_v1.defaults.group_by !== "status") {
  throw new Error("Expected defaults.group_by=status in kv.json, got " + JSON.stringify(kv.state_v1.defaults));
}
const texts = (opts.nodes || []).map((n) => String(n.text || ""));
if (!texts.some((t) => t.includes("Alpha-Wait"))) {
  throw new Error("Expected Alpha-Wait under Needs you in Activity picker: " + JSON.stringify(texts));
}
if (!texts.some((t) => t.includes("Show Other (No status)"))) {
  throw new Error("Expected collapsed Show Other (No status) row in Activity picker: " + JSON.stringify(texts));
}
if (texts.some((t) => t.includes("Alpha-Main"))) {
  throw new Error("Expected plain-shell Alpha-Main hidden while Other (No status) is collapsed: " + JSON.stringify(texts));
}
' "$ACT_STATE" "$ACT_OPTIONS" "$KV_PATH"

# Test P10: Pin Alpha-Wait directly from Activity view
pick_item_by_text "Pin / Unpin tab…"
pick_item_by_text "Pin: Alpha-Wait"
sleep 0.2

ACT_AFTER_P10="$(tern ctl --control "$CTL" state)"
node -e '
const fs = require("node:fs");
const st = JSON.parse(process.argv[1]);
const kv = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
if (!st.picker) throw new Error("Expected Activity view to reopen immediately after P10 pin");
const pins = kv.state_v1.pins || [];
if (pins.length !== 1 || pins[0].key.tab_name !== "Alpha-Wait") {
  throw new Error("Expected P10 pin to persist Alpha-Wait in kv.json, got: " + JSON.stringify(pins));
}
' "$ACT_AFTER_P10" "$KV_PATH"

tern ctl --control "$CTL" picker esc >/dev/null
sleep 0.25

# Toggle Activity off -> returns to prior Host view!
tern ctl --control "$CTL" plugins run plugin.session-sidebar.toggle_activity >/dev/null
sleep 0.3
HOST_BACK_STATE="$(tern ctl --control "$CTL" state)"
node -e '
const fs = require("node:fs");
const st = JSON.parse(process.argv[1]);
const kv = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
if (st.picker !== null) throw new Error("Expected returning to Host view not to open picker");
if (kv.state_v1.defaults.group_by !== "host") {
  throw new Error("Expected toggle_activity to return to Host view, got " + kv.state_v1.defaults.group_by);
}
' "$HOST_BACK_STATE" "$KV_PATH"

# Select Group by: Group via view_filter_menu -> opens Group picker directly (single host -> omits [local] pill!)
tern ctl --control "$CTL" plugins run plugin.session-sidebar.view_filter_menu >/dev/null
sleep 0.3
pick_item_by_text "Flat groups with host pills"

GROUP_STATE="$(tern ctl --control "$CTL" state)"
GROUP_ALL="$(tern ctl --control "$CTL" tree ".pk, [role='listbox'], [role='option']")"
node -e '
const fs = require("node:fs");
const st = JSON.parse(process.argv[1]);
const dom = JSON.parse(process.argv[2]);
const kv = JSON.parse(fs.readFileSync(process.argv[3], "utf8"));
if (!st.picker) throw new Error("Expected selecting Group in View/Filter menu to open Group cx:pick");
if (kv.state_v1.defaults.group_by !== "group") {
  throw new Error("Expected defaults.group_by=group, got " + kv.state_v1.defaults.group_by);
}
const text = (dom.nodes || []).map((n) => String(n.text || "")).join(" ");
if (text.includes("[local]")) {
  throw new Error("Single-host Group view must omit redundant [local] pill: " + text);
}
' "$GROUP_STATE" "$GROUP_ALL" "$KV_PATH"
tern ctl --control "$CTL" picker esc >/dev/null
sleep 0.2

# Toggle Activity ON from Group -> then Toggle Activity OFF -> MUST return to prior Group view and open Group picker!
tern ctl --control "$CTL" plugins run plugin.session-sidebar.toggle_activity >/dev/null
sleep 0.3
tern ctl --control "$CTL" picker esc >/dev/null
sleep 0.2
tern ctl --control "$CTL" plugins run plugin.session-sidebar.toggle_activity >/dev/null
sleep 0.35

GROUP_RETURN_STATE="$(tern ctl --control "$CTL" state)"
node -e '
const fs = require("node:fs");
const st = JSON.parse(process.argv[1]);
const kv = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
if (!st.picker) throw new Error("Expected toggle_activity returning to prior Group view to open Group cx:pick");
if (kv.state_v1.defaults.group_by !== "group") {
  throw new Error("Expected toggle_activity to return to prior Group view, got " + kv.state_v1.defaults.group_by);
}
' "$GROUP_RETURN_STATE" "$KV_PATH"
tern ctl --control "$CTL" picker esc >/dev/null
sleep 0.2

echo "[e2e-views-search] 4. Verifying Tern built-in Filter tabs (aside#sidebar > div.tn-vt-find) remains completely untouched..."
FIND_DUMP="$(tern ctl --control "$CTL" dump "aside#sidebar div.tn-vt-find")"
tern ctl --control "$CTL" filter "Alpha-Wait" >/dev/null
sleep 0.25
FIND_ROWS="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-row")"
tern ctl --control "$CTL" filter >/dev/null
sleep 0.2
node -e '
const dump = JSON.parse(process.argv[1]);
const rows = JSON.parse(process.argv[2]);
const findEl = (dump.elements || []).find((e) => e.path.includes("tn-vt-find") && e.visible);
if (!findEl) {
  throw new Error("Expected Tern built-in Filter tabs (div.tn-vt-find) untouched and visible: " + JSON.stringify(dump));
}
const texts = (rows.nodes || []).map((n) => String(n.text || ""));
if (!texts.some((t) => t.startsWith("Alpha-Wait"))) {
  throw new Error("Expected native Filter tabs to filter to Alpha-Wait untouched: " + JSON.stringify(texts));
}
' "$FIND_DUMP" "$FIND_ROWS"

echo "[e2e-views-search] 5. Auditing isolated tern.log for zero handler, CSS, bind, or budget warnings..."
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

echo "Tern Views & 5-Field Search E2E passed (#widgetbar Activity/Search buttons, 5-field folded-session pane-title & session Search preserving folds, Activity view collapsed Other + P10 pin + Host/Group toggle memory, Group view single-host pill omission, native Filter tabs untouched, zero log warnings)."
