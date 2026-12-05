#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d /tmp/tern-e2e-filters-XXXXXX)"
mkdir -p "$ROOT/cfg" "$ROOT/logs"

export TERN_CONFIG_DIR="$ROOT/cfg"
export TERN_DAEMON_SOCKET="$ROOT/daemon.sock"
export STENCIL_LOG_DIR="$ROOT/logs"

APP_PID=""
CTL="$ROOT/ctl.sock"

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

focused_pane() {
  tern ctl --control "$CTL" state | node -e 'const s = JSON.parse(require("fs").readFileSync(0, "utf8")); console.log(s.focused.id);'
}

# Chooses an item by text inside Tern's currently open cx:pick list (scrolling via picker down when below fold).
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

cat > "$ROOT/cfg/settings.json" <<'JSON'
{
  "tabs": "Vertical",
  "widgets": [
    { "id": "session-sidebar/filter" },
    { "id": "session-sidebar/activity" }
  ]
}
JSON

echo "[e2e-filters] Linking tern/ plugin in isolated TERN_CONFIG_DIR..."
tern plugin link "$ROOT_DIR/tern" >/dev/null

echo "[e2e-filters] Launching isolated Tern window and creating 2 sessions (Default & Beta)..."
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
sleep 0.4

# Dismiss first-run permissions modal if shown.
tern ctl --control "$CTL" click "button.mdl-cancel" >/dev/null 2>&1 || true
sleep 0.2

# Session Default: Zeta-Idle (pos 1), Alpha-Wait (pos 2, alert waiting), Mid-Pin (pos 3)
tern ctl --control "$CTL" rename "Zeta-Idle" >/dev/null
ZETA_PANE="$(focused_pane)"

tern ctl --control "$CTL" tab new >/dev/null
tern ctl --control "$CTL" ready >/dev/null
tern ctl --control "$CTL" rename "Alpha-Wait" >/dev/null
ALPHA_WAIT_PANE="$(focused_pane)"
tern ctl --control "$CTL" alert waiting ApproveAlpha >/dev/null

tern ctl --control "$CTL" tab new >/dev/null
tern ctl --control "$CTL" ready >/dev/null
tern ctl --control "$CTL" rename "Mid-Pin" >/dev/null
MID_PIN_PANE="$(focused_pane)"

# Session Beta: Beta-Z (pos 1, alert waiting), Beta-A (pos 2)
tern ctl --control "$CTL" session new "Beta" >/dev/null
tern ctl --control "$CTL" ready >/dev/null
tern ctl --control "$CTL" rename "Beta-Z" >/dev/null
BETA_Z_PANE="$(focused_pane)"
tern ctl --control "$CTL" alert waiting ApproveBeta >/dev/null

tern ctl --control "$CTL" tab new >/dev/null
tern ctl --control "$CTL" ready >/dev/null
tern ctl --control "$CTL" rename "Beta-A" >/dev/null
BETA_A_PANE="$(focused_pane)"

# Switch back to Default -> Zeta-Idle (pos 1)
tern ctl --control "$CTL" session switch "Default" >/dev/null
sleep 0.2
tern ctl --control "$CTL" tab 1 >/dev/null
sleep 0.4

echo "[e2e-filters] 1. Verifying default-view next_tab delegates directly to native Tern (Zeta-Idle -> Alpha-Wait)..."
tern ctl --control "$CTL" plugins run next_tab >/dev/null
sleep 0.25
CUR="$(focused_pane)"
if [ "$CUR" != "$ALPHA_WAIT_PANE" ]; then
  echo "Expected default-view next_tab to step natively to Alpha-Wait ($ALPHA_WAIT_PANE), got $CUR" >&2
  exit 1
fi

echo "[e2e-filters] 2. Pinning Mid-Pin and opening unified View/Filter menu to select Sort by: Name (A-Z)..."
tern ctl --control "$CTL" tab 3 >/dev/null
sleep 0.2
tern ctl --control "$CTL" plugins run plugin.session-sidebar.toggle_pin >/dev/null
sleep 0.35

tern ctl --control "$CTL" plugins run plugin.session-sidebar.view_filter_menu >/dev/null
sleep 0.35
PICKER_STATE="$(tern ctl --control "$CTL" state)"
node -e '
const s = JSON.parse(process.argv[1]);
if (!s.picker) throw new Error("Expected view_filter_menu cx:pick to open");
' "$PICKER_STATE"
pick_item_by_text "Name (A–Z)"

# Verify kv.json persisted sort_by="name" and DOM reflects Pinned (Mid-Pin) top + Name (A-Z) inside Default and Beta!
KV_PATH="$ROOT/cfg/plugin-data/session-sidebar/kv.json"
HEADS_SORT="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-head")"
ROWS_SORT="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-row")"
node -e '
const fs = require("node:fs");
const kv = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
const heads = JSON.parse(process.argv[2]);
const rows = JSON.parse(process.argv[3]);
if (kv.state_v1.defaults.sort_by !== "name") {
  throw new Error("Expected defaults.sort_by=name in kv.json, got " + JSON.stringify(kv.state_v1.defaults));
}
const y = (nodes, prefix) => {
  const n = (nodes || []).find((x) => String(x.text || "").startsWith(prefix));
  if (!n || !Array.isArray(n.rect)) throw new Error("Missing node " + prefix + " in " + JSON.stringify(nodes));
  return n.rect[1];
};
const yPin = y(rows.nodes, "Mid-Pin");
const yDefHead = y(heads.nodes, "Default");
const yAlpha = y(rows.nodes, "Alpha-Wait");
const yZeta = y(rows.nodes, "Zeta-Idle");
const yBetaHead = y(heads.nodes, "Beta");
const yBetaA = y(rows.nodes, "Beta-A");
const yBetaZ = y(rows.nodes, "Beta-Z");
if (!(yPin < yDefHead && yDefHead < yAlpha && yAlpha < yZeta && yZeta < yBetaHead && yBetaHead < yBetaA && yBetaA < yBetaZ)) {
  throw new Error(
    `Expected Pinned + Name(A-Z) order Mid-Pin(${yPin}) < Default(${yDefHead}) < Alpha-Wait(${yAlpha}) < Zeta-Idle(${yZeta}) < Beta(${yBetaHead}) < Beta-A(${yBetaA}) < Beta-Z(${yBetaZ})`
  );
}
' "$KV_PATH" "$HEADS_SORT" "$ROWS_SORT"

echo "[e2e-filters] 3. Verifying visual-order next_tab / previous_tab / next_tab_across_sessions and sorted move_tab_left refusal..."
# Currently focused on Mid-Pin (pinned, visual #1 in Default).
# Visual order in Default: Mid-Pin -> Alpha-Wait -> Zeta-Idle.
tern ctl --control "$CTL" plugins run next_tab >/dev/null
sleep 0.3
CUR="$(focused_pane)"
if [ "$CUR" != "$ALPHA_WAIT_PANE" ]; then
  echo "Expected visual next_tab from Mid-Pin to land on Alpha-Wait ($ALPHA_WAIT_PANE), got $CUR" >&2
  exit 1
fi

tern ctl --control "$CTL" plugins run next_tab >/dev/null
sleep 0.3
CUR="$(focused_pane)"
if [ "$CUR" != "$ZETA_PANE" ]; then
  echo "Expected visual next_tab from Alpha-Wait to land on Zeta-Idle ($ZETA_PANE), got $CUR" >&2
  exit 1
fi

# Sorted move_tab_left on unpinned Zeta-Idle must refuse with explanatory toast mentioning Manual
tern ctl --control "$CTL" plugins run move_tab_left >/dev/null
sleep 0.3
TOAST_SORT="$(tern ctl --control "$CTL" tree ".toast")"
node -e '
const t = JSON.parse(process.argv[1]);
const text = (t.nodes || []).map((n) => n.text || "").join(" ");
if (!text.includes("Manual")) {
  throw new Error("Expected sorted move_tab_left refusal toast mentioning Manual, got: " + text);
}
' "$TOAST_SORT"

# previous_tab from Zeta-Idle steps back to Alpha-Wait
tern ctl --control "$CTL" plugins run previous_tab >/dev/null
sleep 0.3
CUR="$(focused_pane)"
if [ "$CUR" != "$ALPHA_WAIT_PANE" ]; then
  echo "Expected visual previous_tab from Zeta-Idle to land on Alpha-Wait ($ALPHA_WAIT_PANE), got $CUR" >&2
  exit 1
fi

# Step to Zeta-Idle then next_tab_across_sessions -> crosses to Beta-A (sorted first in Beta, NOT Beta-Z!)
tern ctl --control "$CTL" plugins run next_tab >/dev/null
sleep 0.25
tern ctl --control "$CTL" plugins run next_tab_across_sessions >/dev/null
sleep 0.3
CUR="$(focused_pane)"
if [ "$CUR" != "$BETA_A_PANE" ]; then
  echo "Expected next_tab_across_sessions from Zeta-Idle to land on Beta-A ($BETA_A_PANE), got $CUR" >&2
  exit 1
fi

# Switch back to Default -> Alpha-Wait before applying Status=Needs you filter
tern ctl --control "$CTL" session switch "Default" >/dev/null
sleep 0.2
tern ctl --control "$CTL" plugins run previous_tab >/dev/null
sleep 0.2
# Ensure Alpha-Wait is focused and still holds its waiting alert (macOS key-window focus can auto-clear alerts visited in steps 1-3)
CUR="$(focused_pane)"
if [ "$CUR" != "$ALPHA_WAIT_PANE" ]; then
  tern ctl --control "$CTL" tab 2 >/dev/null
  sleep 0.25
fi
tern ctl --control "$CTL" alert waiting ApproveAlpha >/dev/null
sleep 0.35

echo "[e2e-filters] 4. Opening status_filter cx:pick -> isolating Needs you -> verifying uniform hiding + #widgetbar indicator..."
# Clear all statuses, then toggle Needs you on
tern ctl --control "$CTL" plugins run plugin.session-sidebar.status_filter >/dev/null
sleep 0.3
pick_item_by_text "All statuses"

tern ctl --control "$CTL" plugins run plugin.session-sidebar.status_filter >/dev/null
sleep 0.3
pick_item_by_text "Needs you"

ROWS_FILT="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-row")"
WIDGET_FILT="$(tern ctl --control "$CTL" tree "footer#widgetbar")"
node -e '
const rows = JSON.parse(process.argv[1]);
const widget = JSON.parse(process.argv[2]);
const labels = (rows.nodes || []).map((n) => String(n.text || ""));
if (rows.count !== 2) {
  throw new Error("Expected exactly 2 visible tabs under Needs you filter (Alpha-Wait & Beta-Z; Mid-Pin hidden uniformly!), got " + rows.count + ": " + JSON.stringify(labels));
}
if (!labels.some((l) => l.startsWith("Alpha-Wait")) || !labels.some((l) => l.startsWith("Beta-Z"))) {
  throw new Error("Expected Alpha-Wait and Beta-Z visible under Needs you filter, got: " + JSON.stringify(labels));
}
const wText = (widget.nodes || []).map((n) => n.text || "").join(" ");
if (!wText.includes("2") || !wText.includes("Filtered")) {
  throw new Error("Expected #widgetbar to show both live 2 waiting count (Eye) and Filtered (Filter), got: " + wText);
}
' "$ROWS_FILT" "$WIDGET_FILT"

# Open Filter #widgetbar hover card, verify mockup menu rows render cleanly, and test 1-click inline Sort without a modal picker
tern ctl --control "$CTL" widgets card session-sidebar/filter >/dev/null
sleep 0.3
CARD_FILT="$(tern ctl --control "$CTL" tree ".wgc .wgc-row")"
node -e '
const card = JSON.parse(process.argv[1]);
const text = (card.nodes || []).map((n) => n.text || "").join(" ");
for (const expected of ["Group by", "Sort by", "Hosts", "Status", "Needs", "Sessions", "Reset"]) {
  if (!text.includes(expected)) {
    throw new Error("Expected Filter widget card to render \"" + expected + "\", got: " + text);
  }
}
' "$CARD_FILT"
CARD_BTNS="$(tern ctl --control "$CTL" tree "button.wgc-plugin-act")"
AZ_COORDS="$(node -e '
const tree = JSON.parse(process.argv[1]);
const btn = (tree.nodes || []).find((n) => String(n.text || "").includes("A–Z"));
if (!btn || !Array.isArray(btn.rect)) throw new Error("Inline A–Z button not found in Filter card: " + JSON.stringify(tree.nodes));
console.log(Math.round(btn.rect[0] + btn.rect[2] / 2) + " " + Math.round(btn.rect[1] + btn.rect[3] / 2));
' "$CARD_BTNS")"
# shellcheck disable=SC2086
tern ctl --control "$CTL" click $AZ_COORDS >/dev/null
sleep 0.35
CARD_AFTER_AZ="$(tern ctl --control "$CTL" tree ".wgc .wgc-row")"
STATE_AFTER_AZ="$(tern ctl --control "$CTL" state)"
node -e '
const card = JSON.parse(process.argv[1]);
const st = JSON.parse(process.argv[2]);
if (st.picker !== null) throw new Error("Inline A–Z click must not open a modal picker");
const sortRow = (card.nodes || []).find((n) => String(n.text || "").includes("Sort by"));
if (!sortRow || !String(sortRow.text || "").includes("✓ A–Z")) {
  throw new Error("Expected Sort by row to mark ✓ A–Z in place: " + JSON.stringify(card.nodes));
}
' "$CARD_AFTER_AZ" "$STATE_AFTER_AZ"
MAN_COORDS="$(node -e '
const tree = JSON.parse(process.argv[1]);
const btn = (tree.nodes || []).find((n) => String(n.text || "").includes("Manual"));
if (!btn || !Array.isArray(btn.rect)) throw new Error("Inline Manual button not found in Filter card");
console.log(Math.round(btn.rect[0] + btn.rect[2] / 2) + " " + Math.round(btn.rect[1] + btn.rect[3] / 2));
' "$(tern ctl --control "$CTL" tree "button.wgc-plugin-act")")"
# shellcheck disable=SC2086
tern ctl --control "$CTL" click $MAN_COORDS >/dev/null
sleep 0.3
tern ctl --control "$CTL" widgets card >/dev/null || true
sleep 0.2

echo "[e2e-filters] 5. Testing untouched native new_tab under active filter -> contextual visibility until focus moves away..."
tern ctl --control "$CTL" plugins run new_tab >/dev/null
sleep 0.35
tern ctl --control "$CTL" rename "Scratch-New" >/dev/null
sleep 0.35

ROWS_NEW="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-row")"
node -e '
const fs = require("node:fs");
const kv = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
const rows = JSON.parse(process.argv[2]);
if (!Array.isArray(kv.state_v1.defaults.statuses) || kv.state_v1.defaults.statuses.length !== 1 || kv.state_v1.defaults.statuses[0] !== "needs") {
  throw new Error("Native new_tab must NEVER wipe active Status filter: " + JSON.stringify(kv.state_v1.defaults));
}
const labels = (rows.nodes || []).map((n) => String(n.text || ""));
if (rows.count !== 3 || !labels.some((l) => l.startsWith("Scratch-New"))) {
  throw new Error("Expected newly created outside-filter Scratch-New contextually visible alongside Alpha-Wait & Beta-Z, got: " + JSON.stringify(labels));
}
' "$KV_PATH" "$ROWS_NEW"

# Step away from Scratch-New via visual next_tab -> lands on Alpha-Wait AND Scratch-New immediately hides!
tern ctl --control "$CTL" plugins run next_tab >/dev/null
sleep 0.4
CUR="$(focused_pane)"
if [ "$CUR" != "$ALPHA_WAIT_PANE" ]; then
  echo "Expected next_tab from Scratch-New to land on Alpha-Wait ($ALPHA_WAIT_PANE), got $CUR" >&2
  exit 1
fi
ROWS_AFTER_LEAVE="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-row")"
node -e '
const rows = JSON.parse(process.argv[1]);
const labels = (rows.nodes || []).map((n) => String(n.text || ""));
if (rows.count !== 2 || labels.some((l) => l.startsWith("Scratch-New"))) {
  throw new Error("Expected Scratch-New to hide once focus moved away, got: " + JSON.stringify(labels));
}
' "$ROWS_AFTER_LEAVE"

echo "[e2e-filters] 6. Testing Layer 2 kill-switch degradation, Collapse/Expand all, and Reset to defaults..."
tern ctl --control "$CTL" plugins run plugin.session-sidebar.toggle_layer2 >/dev/null
sleep 0.35
CSS_OFF="$(tern ctl --control "$CTL" css)"
ROWS_L1="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-row")"
WIDGET_L1="$(tern ctl --control "$CTL" tree "footer#widgetbar")"
node -e '
const css = JSON.parse(process.argv[1]);
const rows = JSON.parse(process.argv[2]);
const widget = JSON.parse(process.argv[3]);
const sheet = (css.sheets || []).find((s) => s.name === "plugin:local:session-sidebar:sidebar-shape");
if (sheet && sheet.rules !== 0) {
  throw new Error("Expected sidebar-shape cleared when Layer 2 off: " + JSON.stringify(sheet));
}
if (rows.count !== 6) {
  throw new Error("Expected all 6 tabs visible natively after Layer 2 kill-switch, got " + rows.count);
}
const wText = (widget.nodes || []).map((n) => n.text || "").join(" ");
if (!wText.includes("2") || !wText.includes("Filtered")) {
  throw new Error("Expected Layer 1 #widgetbar to stay active while Layer 2 off, got: " + wText);
}
' "$CSS_OFF" "$ROWS_L1" "$WIDGET_L1"

# Restore Layer 2
tern ctl --control "$CTL" plugins run plugin.session-sidebar.toggle_layer2 >/dev/null
sleep 0.35

# Collapse all sessions & Expand all sessions via unified View/Filter menu
tern ctl --control "$CTL" plugins run plugin.session-sidebar.view_filter_menu >/dev/null
sleep 0.3
pick_item_by_text "Collapse all sessions"
COL_GROUPS="$(tern ctl --control "$CTL" tree "aside#sidebar div.nav-group.collapsed")"
node -e '
const g = JSON.parse(process.argv[1]);
if (g.count < 2) throw new Error("Expected Collapse all sessions to fold both sessions, got: " + JSON.stringify(g));
' "$COL_GROUPS"

tern ctl --control "$CTL" plugins run plugin.session-sidebar.view_filter_menu >/dev/null
sleep 0.3
pick_item_by_text "Expand all sessions"
EXP_GROUPS="$(tern ctl --control "$CTL" tree "aside#sidebar div.nav-group.collapsed")"
node -e '
const g = JSON.parse(process.argv[1]);
if (g.count !== 0) throw new Error("Expected Expand all sessions to unfold all sessions, got: " + JSON.stringify(g));
' "$EXP_GROUPS"

# Also verify Host filter toggle via unified View/Filter menu (toggling local host hides non-focused Beta-Z while keeping focused Alpha-Wait exempt)
tern ctl --control "$CTL" plugins run plugin.session-sidebar.view_filter_menu >/dev/null
sleep 0.3
pick_item_by_text "Included · connected"
ROWS_HOST_OFF="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-row")"
node -e '
const fs = require("node:fs");
const kv = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
const rows = JSON.parse(process.argv[2]);
if (kv.state_v1.defaults.hosts_mode !== "custom" || kv.state_v1.defaults.selected_hosts.length !== 0) {
  throw new Error("Expected custom empty selected_hosts after unchecking sole host: " + JSON.stringify(kv.state_v1.defaults));
}
const labels = (rows.nodes || []).map((n) => String(n.text || ""));
if (rows.count !== 1 || !labels[0].startsWith("Alpha-Wait")) {
  throw new Error("Expected only focused exempt Alpha-Wait visible when sole host unchecked, got: " + JSON.stringify(labels));
}
' "$KV_PATH" "$ROWS_HOST_OFF"

# Reset to defaults via unified View/Filter menu
tern ctl --control "$CTL" plugins run plugin.session-sidebar.view_filter_menu >/dev/null
sleep 0.3
pick_item_by_text "Reset to defaults"

ROWS_RESET="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-row")"
WIDGET_RESET="$(tern ctl --control "$CTL" tree "footer#widgetbar")"
node -e '
const fs = require("node:fs");
const kv = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
const rows = JSON.parse(process.argv[2]);
const widget = JSON.parse(process.argv[3]);
const d = kv.state_v1.defaults;
if (d.group_by !== "host" || d.sort_by !== "manual" || d.hosts_mode !== "all" || d.statuses.length !== 6) {
  throw new Error("Expected Reset to defaults to restore kv.json defaults, got: " + JSON.stringify(d));
}
if (rows.count !== 6) {
  throw new Error("Expected all 6 tabs visible after Reset to defaults, got " + rows.count);
}
const wText = (widget.nodes || []).map((n) => n.text || "").join(" ");
if (wText.includes("Filtered")) {
  throw new Error("Expected Filtered indicator cleared after Reset to defaults, got: " + wText);
}
' "$KV_PATH" "$ROWS_RESET" "$WIDGET_RESET"

echo "[e2e-filters] 7. Auditing isolated tern.log for zero CSS, handler, bind, or budget errors..."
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

echo "Tern View/Filter/Sort/Stepping E2E passed (View/Filter & Status pickers, Name sort + Pinned preserved, sorted move refusal, uniform Status hiding, untouched new_tab contextual visibility, visual-order stepping, Layer 2 kill-switch, Collapse/Expand/Reset, zero log warnings)."
