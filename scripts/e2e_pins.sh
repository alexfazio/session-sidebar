#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d /tmp/tern-e2e-pins-XXXXXX)"
mkdir -p "$ROOT/cfg" "$ROOT/logs"

export TERN_CONFIG_DIR="$ROOT/cfg"
export TERN_DAEMON_SOCKET="$ROOT/daemon.sock"
export STENCIL_LOG_DIR="$ROOT/logs"

APP_PID=""
ACTIVE_CTL=""

stop_window() {
  if [ -n "$ACTIVE_CTL" ] && [ -S "$ACTIVE_CTL" ]; then
    tern ctl --control "$ACTIVE_CTL" quit >/dev/null 2>&1 || true
  fi
  if [ -n "$APP_PID" ]; then
    for _ in $(seq 1 40); do
      kill -0 "$APP_PID" 2>/dev/null || break
      sleep 0.1
    done
    kill "$APP_PID" >/dev/null 2>&1 || true
    wait "$APP_PID" 2>/dev/null || true
    APP_PID=""
  fi
  ACTIVE_CTL=""
}

cleanup() {
  stop_window
  pkill -f "$ROOT/daemon.sock" >/dev/null 2>&1 || true
  rm -rf "$ROOT"
}
trap cleanup EXIT

start_window() {
  local ctl_sock="$1"
  local log_prefix="$2"
  rm -f "$ctl_sock"
  ACTIVE_CTL="$ctl_sock"
  tern --control "$ctl_sock" "$ROOT" >"$ROOT/${log_prefix}.stdout.log" 2>"$ROOT/${log_prefix}.stderr.log" &
  APP_PID=$!
  for _ in $(seq 1 120); do
    if [ -S "$ctl_sock" ]; then
      break
    fi
    if ! kill -0 "$APP_PID" 2>/dev/null; then
      echo "Tern exited prematurely before creating control socket $ctl_sock" >&2
      cat "$ROOT/${log_prefix}.stderr.log" >&2 || true
      return 1
    fi
    sleep 0.1
  done
  if [ ! -S "$ctl_sock" ]; then
    echo "Timed out waiting for control socket $ctl_sock" >&2
    return 1
  fi
  tern ctl --control "$ctl_sock" ready >/dev/null
}

cat > "$ROOT/cfg/settings.json" <<'JSON'
{
  "tabs": "Vertical",
  "widgets": [
    { "id": "session-sidebar/sidebar" }
  ]
}
JSON

echo "[e2e-pins] Linking tern/ plugin in isolated TERN_CONFIG_DIR..."
tern plugin link "$ROOT_DIR/tern" >/dev/null

echo "[e2e-pins] Starting isolated Tern window and building 2 sessions (Default: Alpha-1..2, Beta: Beta-1..3)..."
start_window "$ROOT/ctl1.sock" "run1"
sleep 0.4

tern ctl --control "$ROOT/ctl1.sock" rename "Alpha-1" >/dev/null
tern ctl --control "$ROOT/ctl1.sock" tab new >/dev/null
tern ctl --control "$ROOT/ctl1.sock" ready >/dev/null
tern ctl --control "$ROOT/ctl1.sock" rename "Alpha-2" >/dev/null

tern ctl --control "$ROOT/ctl1.sock" session new "Beta" >/dev/null
tern ctl --control "$ROOT/ctl1.sock" ready >/dev/null
tern ctl --control "$ROOT/ctl1.sock" rename "Beta-1" >/dev/null
tern ctl --control "$ROOT/ctl1.sock" tab new >/dev/null
tern ctl --control "$ROOT/ctl1.sock" ready >/dev/null
tern ctl --control "$ROOT/ctl1.sock" rename "Beta-2" >/dev/null
tern ctl --control "$ROOT/ctl1.sock" tab new >/dev/null
tern ctl --control "$ROOT/ctl1.sock" ready >/dev/null
tern ctl --control "$ROOT/ctl1.sock" rename "Beta-3" >/dev/null

# Move from Beta-3 to Beta-2 (previous tab inside Beta) and pin it first
tern ctl --control "$ROOT/ctl1.sock" tab prev >/dev/null
tern ctl --control "$ROOT/ctl1.sock" ready >/dev/null

echo "[e2e-pins] 1. Pinning Beta-2 and Alpha-2 -> verifying top lifting, exact order, zero duplicates, native .on and [data-st]..."
tern ctl --control "$ROOT/ctl1.sock" plugins run plugin.session-sidebar.toggle_pin >/dev/null
sleep 0.35

# Verify Beta-2 lifted above Default head with zero duplicate rows and active .on intact
HEADS_1="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-head")"
ROWS_1="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-row")"
CSS_1="$(tern ctl --control "$ROOT/ctl1.sock" css)"
node -e '
const heads = JSON.parse(process.argv[1]);
const rows = JSON.parse(process.argv[2]);
const css = JSON.parse(process.argv[3]);
const yByPrefix = (nodes, prefix) => {
  const n = (nodes || []).find((x) => String(x.text || "").startsWith(prefix));
  if (!n || !Array.isArray(n.rect)) throw new Error("Missing element " + prefix + " in " + JSON.stringify(nodes));
  return n.rect[1];
};
if (rows.count !== 5) throw new Error("Expected 5 unique tab rows (zero duplicates), got " + rows.count);
const yBeta2 = yByPrefix(rows.nodes, "Beta-2");
const yDefHead = yByPrefix(heads.nodes, "Default");
if (!(yBeta2 < yDefHead)) {
  throw new Error(`Expected pinned Beta-2 (Y=${yBeta2}) to lift above Default head (Y=${yDefHead})`);
}
const beta2Node = rows.nodes.find((x) => String(x.text || "").startsWith("Beta-2"));
if (!String(beta2Node.class || "").includes("on")) {
  throw new Error("Expected native active .on class preserved on lifted Beta-2: " + JSON.stringify(beta2Node));
}
const shapeSheet = (css.sheets || []).find((s) => s.name === "plugin:local:session-sidebar:sidebar-shape");
if (!shapeSheet || !(shapeSheet.rules > 0)) {
  throw new Error("Expected non-empty plugin:local:session-sidebar:sidebar-shape sheet: " + JSON.stringify(shapeSheet));
}
' "$HEADS_1" "$ROWS_1" "$CSS_1"

# Switch to Default session -> Alpha-2 (tab 2), pin it second (appends after Beta-2),
# and trigger a native waiting alert on Alpha-2 to verify [data-st="waiting"] and Bell survive lifting.
tern ctl --control "$ROOT/ctl1.sock" session switch "Default" >/dev/null
sleep 0.25
tern ctl --control "$ROOT/ctl1.sock" tab 2 >/dev/null
sleep 0.25
tern ctl --control "$ROOT/ctl1.sock" plugins run plugin.session-sidebar.toggle_pin >/dev/null
sleep 0.25
tern ctl --control "$ROOT/ctl1.sock" alert waiting approval >/dev/null
sleep 0.35

HEADS_2="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-head")"
ROWS_2="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-row")"
WAIT_2="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-row:has(.tn-dk-c[data-st='waiting'])")"
STATE_2="$(tern ctl --control "$ROOT/ctl1.sock" state)"
WIDGET_2="$(tern ctl --control "$ROOT/ctl1.sock" tree "footer#widgetbar")"
node -e '
const heads = JSON.parse(process.argv[1]);
const rows = JSON.parse(process.argv[2]);
const waitRows = JSON.parse(process.argv[3]);
const state = JSON.parse(process.argv[4]);
const widget = JSON.parse(process.argv[5]);
const yByPrefix = (nodes, prefix) => {
  const n = (nodes || []).find((x) => String(x.text || "").startsWith(prefix));
  if (!n || !Array.isArray(n.rect)) throw new Error("Missing element " + prefix + " in " + JSON.stringify(nodes));
  return n.rect[1];
};
if (rows.count !== 5) throw new Error("Expected 5 unique tab rows (zero duplicates), got " + rows.count);
const yBeta2 = yByPrefix(rows.nodes, "Beta-2");
const yAlpha2 = yByPrefix(rows.nodes, "Alpha-2");
const yDefHead = yByPrefix(heads.nodes, "Default");
if (!(yBeta2 < yAlpha2 && yAlpha2 < yDefHead)) {
  throw new Error(`Expected manual pin order Beta-2 (${yBeta2}) < Alpha-2 (${yAlpha2}) < Default head (${yDefHead})`);
}
const hasWaitingAlpha2 = (waitRows.nodes || []).some((n) => String(n.text || "").startsWith("Alpha-2"));
if (!hasWaitingAlpha2) {
  throw new Error("Expected native [data-st=\"waiting\"] mark preserved on lifted Alpha-2: " + JSON.stringify(waitRows));
}
if (!state.inbox || !(state.inbox.count >= 1)) {
  throw new Error("Expected native Bell inbox count preserved for waiting pinned tab: " + JSON.stringify(state.inbox));
}
const wText = (widget.nodes || []).map((n) => n.text || "").join(" ");
if (!wText.includes("waiting") && !wText.includes("2 pinned")) {
  throw new Error("Expected #widgetbar text to show waiting or 2 pinned, got: " + wText);
}
' "$HEADS_2" "$ROWS_2" "$WAIT_2" "$STATE_2" "$WIDGET_2"

echo "[e2e-pins] 2. Testing move_tab_left / move_tab_right override (pinned reorder + native delegation for unpinned)..."
# Currently focused on pinned Alpha-2 (#2). move_tab_left must reorder Alpha-2 above Beta-2.
tern ctl --control "$ROOT/ctl1.sock" plugins run move_tab_left >/dev/null
sleep 0.35
ROWS_LEFT="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-row")"
HEADS_LEFT="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-head")"
node -e '
const heads = JSON.parse(process.argv[1]);
const rows = JSON.parse(process.argv[2]);
const y = (nodes, p) => nodes.find((x) => String(x.text || "").startsWith(p)).rect[1];
const yAlpha2 = y(rows.nodes, "Alpha-2");
const yBeta2 = y(rows.nodes, "Beta-2");
const yDef = y(heads.nodes, "Default");
if (!(yAlpha2 < yBeta2 && yBeta2 < yDef)) {
  throw new Error(`Expected move_tab_left to place Alpha-2 (${yAlpha2}) above Beta-2 (${yBeta2}) above Default (${yDef})`);
}
' "$HEADS_LEFT" "$ROWS_LEFT"

# move_tab_right moves Alpha-2 back below Beta-2
tern ctl --control "$ROOT/ctl1.sock" plugins run move_tab_right >/dev/null
sleep 0.35
ROWS_RIGHT="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-row")"
node -e '
const rows = JSON.parse(process.argv[1]);
const y = (nodes, p) => nodes.find((x) => String(x.text || "").startsWith(p)).rect[1];
if (!(y(rows.nodes, "Beta-2") < y(rows.nodes, "Alpha-2"))) {
  throw new Error("Expected move_tab_right to restore Beta-2 above Alpha-2");
}
' "$ROWS_RIGHT"

# Switch to Beta -> focus unpinned Beta-3 (global tab 5) -> move_tab_left twice delegates natively so Beta-3 moves above Beta-1
tern ctl --control "$ROOT/ctl1.sock" session switch "Beta" >/dev/null
sleep 0.25
tern ctl --control "$ROOT/ctl1.sock" tab 5 >/dev/null
sleep 0.25
tern ctl --control "$ROOT/ctl1.sock" plugins run move_tab_left >/dev/null
sleep 0.2
tern ctl --control "$ROOT/ctl1.sock" plugins run move_tab_left >/dev/null
sleep 0.35
ROWS_NATIVE="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-row")"
node -e '
const rows = JSON.parse(process.argv[1]);
const y = (nodes, p) => nodes.find((x) => String(x.text || "").startsWith(p)).rect[1];
const yBeta3 = y(rows.nodes, "Beta-3");
const yBeta1 = y(rows.nodes, "Beta-1");
const yBeta2 = y(rows.nodes, "Beta-2");
const yAlpha2 = y(rows.nodes, "Alpha-2");
if (!(yBeta3 < yBeta1)) {
  throw new Error(`Expected native move_tab_left on unpinned Beta-3 (${yBeta3}) to move it above Beta-1 (${yBeta1})`);
}
if (!(yBeta2 < yAlpha2)) {
  throw new Error("Expected pinned order (Beta-2 < Alpha-2) to remain untouched after native unpinned move");
}
' "$ROWS_NATIVE"

echo "[e2e-pins] 3. Testing toggle_pinned_collapsed hides/shows lifted pins without losing them..."
tern ctl --control "$ROOT/ctl1.sock" plugins run plugin.session-sidebar.toggle_pinned_collapsed >/dev/null
sleep 0.35
ROWS_COL="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-row")"
KV_PATH="$ROOT/cfg/plugin-data/session-sidebar/kv.json"
node -e '
const fs = require("node:fs");
const rows = JSON.parse(process.argv[1]);
const kv = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
if (rows.count !== 3) {
  throw new Error("Expected 3 visible unpinned rows while Pinned is collapsed, got " + rows.count + ": " + JSON.stringify(rows));
}
if (kv.state_v1.pinned_collapsed !== true || kv.state_v1.pins.length !== 2) {
  throw new Error("Expected pinned_collapsed=true and 2 retained pins in kv.json: " + JSON.stringify(kv.state_v1));
}
' "$ROWS_COL" "$KV_PATH"

tern ctl --control "$ROOT/ctl1.sock" plugins run plugin.session-sidebar.toggle_pinned_collapsed >/dev/null
sleep 0.35
ROWS_EXP="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-row")"
HEADS_EXP="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-head")"
node -e '
const heads = JSON.parse(process.argv[1]);
const rows = JSON.parse(process.argv[2]);
const y = (nodes, p) => nodes.find((x) => String(x.text || "").startsWith(p)).rect[1];
if (rows.count !== 5) throw new Error("Expected all 5 rows visible after expanding Pinned, got " + rows.count);
if (!(y(rows.nodes, "Beta-2") < y(rows.nodes, "Alpha-2") && y(rows.nodes, "Alpha-2") < y(heads.nodes, "Default"))) {
  throw new Error("Expected lifted pin order restored after expanding Pinned");
}
' "$HEADS_EXP" "$ROWS_EXP"

echo "[e2e-pins] 4. Testing toggle_layer2 kill-switch empties sidebar-shape immediately while Layer 1 keeps working..."
tern ctl --control "$ROOT/ctl1.sock" plugins run plugin.session-sidebar.toggle_layer2 >/dev/null
sleep 0.35
CSS_OFF="$(tern ctl --control "$ROOT/ctl1.sock" css)"
HEADS_OFF="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-head")"
ROWS_OFF="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-row")"
WIDGET_OFF="$(tern ctl --control "$ROOT/ctl1.sock" tree "footer#widgetbar")"
node -e '
const css = JSON.parse(process.argv[1]);
const heads = JSON.parse(process.argv[2]);
const rows = JSON.parse(process.argv[3]);
const widget = JSON.parse(process.argv[4]);
const shapeSheet = (css.sheets || []).find((s) => s.name === "plugin:local:session-sidebar:sidebar-shape");
if (shapeSheet && shapeSheet.rules !== 0) {
  throw new Error("Expected sidebar-shape sheet emptied (0 rules or removed) when Layer 2 is off: " + JSON.stringify(shapeSheet));
}
const y = (nodes, p) => nodes.find((x) => String(x.text || "").startsWith(p)).rect[1];
const yDef = y(heads.nodes, "Default");
const yAlpha2 = y(rows.nodes, "Alpha-2");
const yBetaHead = y(heads.nodes, "Beta");
const yBeta2 = y(rows.nodes, "Beta-2");
if (!(yDef < yAlpha2 && yAlpha2 < yBetaHead && yBetaHead < yBeta2)) {
  throw new Error(`Expected native sidebar order restored when Layer 2 off: Def=${yDef} A2=${yAlpha2} Beta=${yBetaHead} B2=${yBeta2}`);
}
const wText = (widget.nodes || []).map((n) => n.text || "").join(" ");
if (!wText.includes("2 pinned") && !wText.includes("waiting")) {
  throw new Error("Expected #widgetbar to stay active while Layer 2 is off, got: " + wText);
}
' "$CSS_OFF" "$HEADS_OFF" "$ROWS_OFF" "$WIDGET_OFF"

# Verify #widgetbar hover card renders Pinned rows and controls cleanly while Layer 2 is off
tern ctl --control "$ROOT/ctl1.sock" widgets card session-sidebar/sidebar >/dev/null
sleep 0.3
STATE_CARD="$(tern ctl --control "$ROOT/ctl1.sock" state)"
CARD_TREE="$(tern ctl --control "$ROOT/ctl1.sock" tree ".wgc .wgc-row")"
node -e '
const st = JSON.parse(process.argv[1]);
const card = JSON.parse(process.argv[2]);
if (!st.widgets || st.widgets.card !== "session-sidebar/sidebar") {
  throw new Error("Expected session-sidebar/sidebar widget card open: " + JSON.stringify(st.widgets));
}
const text = (card.nodes || []).map((n) => n.text || "").join(" ");
for (const expected of ["Pinned", "Beta-2", "Alpha-2", "Jump", "Unpin", "Collapse", "Unpin all"]) {
  if (!text.includes(expected)) {
    throw new Error("Expected #widgetbar card to render \"" + expected + "\" while Layer 2 is off, got: " + text);
  }
}
' "$STATE_CARD" "$CARD_TREE"
tern ctl --control "$ROOT/ctl1.sock" widgets card >/dev/null || true
sleep 0.2

# Verify Layer 1 cx:pick Pinned manager opens cleanly while Layer 2 is off
tern ctl --control "$ROOT/ctl1.sock" plugins run plugin.session-sidebar.manage_pinned >/dev/null
sleep 0.3
STATE_PICK="$(tern ctl --control "$ROOT/ctl1.sock" state)"
node -e '
const st = JSON.parse(process.argv[1]);
if (!st.picker) throw new Error("Expected cx:pick Pinned manager to open while Layer 2 is off");
' "$STATE_PICK"
tern ctl --control "$ROOT/ctl1.sock" picker esc >/dev/null
sleep 0.25

# Re-enable Layer 2 and confirm lifting returns immediately
tern ctl --control "$ROOT/ctl1.sock" plugins run plugin.session-sidebar.toggle_layer2 >/dev/null
sleep 0.35
HEADS_ON="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-head")"
ROWS_ON="$(tern ctl --control "$ROOT/ctl1.sock" tree "aside#sidebar button.nav-row")"
node -e '
const heads = JSON.parse(process.argv[1]);
const rows = JSON.parse(process.argv[2]);
const y = (nodes, p) => nodes.find((x) => String(x.text || "").startsWith(p)).rect[1];
if (!(y(rows.nodes, "Beta-2") < y(rows.nodes, "Alpha-2") && y(rows.nodes, "Alpha-2") < y(heads.nodes, "Default"))) {
  throw new Error("Expected Layer 2 toggle ON to restore lifted pins immediately");
}
' "$HEADS_ON" "$ROWS_ON"

echo "[e2e-pins] 5. Auditing kv.json (zero slot IDs) and verifying restart persistence..."
node -e '
const fs = require("node:fs");
const raw = fs.readFileSync(process.argv[1], "utf8");
const kv = JSON.parse(raw);
if (!kv.state_v1 || kv.state_v1.pins.length !== 2) {
  throw new Error("Expected 2 persisted pins in kv.json: " + raw);
}
for (const forbidden of ["\"tab_id\"", "\"session_id\"", "\"pane\"", "\"slot\""]) {
  if (raw.includes(forbidden)) {
    throw new Error("Forbidden slot field found in kv.json: " + forbidden);
  }
}
' "$KV_PATH"

stop_window
start_window "$ROOT/ctl2.sock" "run2"
sleep 0.6

HEADS_R2="$(tern ctl --control "$ROOT/ctl2.sock" tree "aside#sidebar button.nav-head")"
ROWS_R2="$(tern ctl --control "$ROOT/ctl2.sock" tree "aside#sidebar button.nav-row")"
node -e '
const heads = JSON.parse(process.argv[1]);
const rows = JSON.parse(process.argv[2]);
const y = (nodes, p) => nodes.find((x) => String(x.text || "").startsWith(p)).rect[1];
if (!(y(rows.nodes, "Beta-2") < y(rows.nodes, "Alpha-2") && y(rows.nodes, "Alpha-2") < y(heads.nodes, "Default"))) {
  throw new Error("Expected pins to survive restart and re-lift in manual order: " + JSON.stringify({ heads, rows }));
}
' "$HEADS_R2" "$ROWS_R2"

echo "[e2e-pins] 6. Testing tab_closed pruning on connected host and unpin_all..."
# Switch to Beta -> Beta-2 (tab 3 now after Beta-3 moved left of Beta-1; let us switch via Default/Beta or find Beta-2)
tern ctl --control "$ROOT/ctl2.sock" session switch "Default" >/dev/null
sleep 0.25
tern ctl --control "$ROOT/ctl2.sock" tab 2 >/dev/null
sleep 0.25
tern ctl --control "$ROOT/ctl2.sock" tab close >/dev/null
sleep 0.45

node -e '
const fs = require("node:fs");
const kv = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
if (kv.state_v1.pins.length !== 1 || kv.state_v1.pins[0].key.tab_name !== "Beta-2") {
  throw new Error("Expected closing Alpha-2 on connected host to prune its pin, leaving Beta-2: " + JSON.stringify(kv.state_v1.pins));
}
' "$KV_PATH"

tern ctl --control "$ROOT/ctl2.sock" plugins run plugin.session-sidebar.unpin_all >/dev/null
sleep 0.35
CSS_CLEAR="$(tern ctl --control "$ROOT/ctl2.sock" css)"
node -e '
const fs = require("node:fs");
const kv = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
const css = JSON.parse(process.argv[2]);
if (!Array.isArray(kv.state_v1.pins) || kv.state_v1.pins.length !== 0) {
  throw new Error("Expected unpin_all to persist pins=[] in kv.json: " + JSON.stringify(kv.state_v1.pins));
}
const shapeSheet = (css.sheets || []).find((s) => s.name === "plugin:local:session-sidebar:sidebar-shape");
if (shapeSheet && shapeSheet.rules !== 0) {
  throw new Error("Expected sidebar-shape cleared after unpin_all: " + JSON.stringify(shapeSheet));
}
' "$KV_PATH" "$CSS_CLEAR"

stop_window

echo "[e2e-pins] 7. Auditing tern.log for zero CSS, handler, bind, or budget errors..."
LOG_FILES=("$ROOT/logs/tern.log" "$ROOT/logs/tern-daemon.log")
FORBIDDEN_PATTERNS=(
  "plugin handler failed"
  "plugin hook exceeded its budget"
  "plugin window entry failed to load"
  "plugin style sheet has errors"
  "plugin bind left out"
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

echo "Tern Pinned E2E passed (CSS lifting, order, move_tab override/delegation, collapse, kill-switch, cx:pick Layer 1, restart persistence, tab_closed pruning, unpin_all, zero log warnings)."
