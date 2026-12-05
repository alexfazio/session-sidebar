#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d /tmp/tern-e2e-XXXXXX)"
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
    { "id": "session-sidebar/filter" },
    { "id": "session-sidebar/activity" }
  ]
}
JSON

echo "[e2e] Linking tern/ plugin in isolated TERN_CONFIG_DIR..."
tern plugin link "$ROOT_DIR/tern" >/dev/null

echo "[e2e] Run 1: fresh window_start, onboarding toast, widget rendering, setup_widget, and reload..."
start_window "$ROOT/ctl1.sock" "run1"
sleep 0.6

# 1. Verify plugin manifest/status via live `tern plugin list --json`
PLUGIN_LIST_JSON="$(tern plugin list --json)"
node -e '
const data = JSON.parse(process.argv[1]);
if (!Array.isArray(data.problems) || data.problems.length !== 0) {
  throw new Error("Expected zero plugin problems: " + JSON.stringify(data.problems));
}
const plugin = (data.plugins || []).find((p) => p.id === "session-sidebar");
if (!plugin) throw new Error("session-sidebar not found in tern plugin list");
if (plugin.status !== "ready") throw new Error("Expected ready status, got " + plugin.status);
if (plugin.window !== true || plugin.host !== false) {
  throw new Error("Expected window-half-only plugin: " + JSON.stringify(plugin));
}
if ((plugin.blocks || []).length !== 0 || (plugin.lenses || []).length !== 0) {
  throw new Error("Expected zero blocks and lenses: " + JSON.stringify(plugin));
}
' "$PLUGIN_LIST_JSON"

# 2. Verify both Filter and Activity widgets render visibly in #widgetbar and reconcile tab count
WIDGET_DUMP_JSON="$(tern ctl --control "$ROOT/ctl1.sock" dump "footer#widgetbar *")"
tern ctl --control "$ROOT/ctl1.sock" widgets card session-sidebar/activity >/dev/null
sleep 0.25
ACT_CARD_JSON="$(tern ctl --control "$ROOT/ctl1.sock" tree ".wgc .wgc-row")"
tern ctl --control "$ROOT/ctl1.sock" widgets card >/dev/null || true
node -e '
const dump = JSON.parse(process.argv[1]);
const card = JSON.parse(process.argv[2]);
const widgetEls = (dump.elements || []).filter((e) => /div\.wg(\.|$)/.test(e.path) && e.visible);
if (widgetEls.length < 2) throw new Error("Expected 2 visible widgets (Filter + Activity) in #widgetbar: " + JSON.stringify(dump));
const text = (card.nodes || []).map((n) => n.text || "").join(" ");
if (!text.includes("1 tab")) throw new Error("Expected Activity card to include \"1 tab\", got: " + text);
' "$WIDGET_DUMP_JSON" "$ACT_CARD_JSON"

# 3. Verify first-run onboarding info toast fired once
TOAST_TREE_JSON="$(tern ctl --control "$ROOT/ctl1.sock" tree ".toast")"
node -e '
const tree = JSON.parse(process.argv[1]);
if (tree.count !== 1) throw new Error("Expected 1 onboarding toast on first window_start, got: " + JSON.stringify(tree));
const node0 = tree.nodes[0];
if (!String(node0.class || "").includes("info")) {
  throw new Error("Expected info toast class, got: " + JSON.stringify(node0));
}
if (!String(node0.text || "").includes("Setup widget")) {
  throw new Error("Expected onboarding toast to reference Setup widget, got: " + JSON.stringify(node0));
}
' "$TOAST_TREE_JSON"

# 4. Verify kv.json persisted onboarding_shown=true, empty JSON arrays [], and zero slot IDs
KV_PATH="$ROOT/cfg/plugin-data/session-sidebar/kv.json"
if [ ! -f "$KV_PATH" ]; then
  echo "Expected kv.json at $KV_PATH" >&2
  exit 1
fi
node -e '
const fs = require("node:fs");
const rawText = fs.readFileSync(process.argv[1], "utf8");
const kv = JSON.parse(rawText);
const st = kv.state_v1;
if (!st) throw new Error("Missing state_v1 in kv.json: " + rawText);
if (st.schema !== 1) throw new Error("Expected schema=1, got " + st.schema);
if (st.onboarding_shown !== true) throw new Error("Expected onboarding_shown=true");
if (!Array.isArray(st.pins) || st.pins.length !== 0) {
  throw new Error("Expected pins to be JSON [], got: " + JSON.stringify(st.pins));
}
if (!Array.isArray(st.defaults && st.defaults.selected_hosts) || st.defaults.selected_hosts.length !== 0) {
  throw new Error("Expected selected_hosts to be JSON [], got: " + JSON.stringify(st.defaults));
}
for (const forbidden of ["\"tab_id\"", "\"session_id\"", "\"pane\"", "\"slot\""]) {
  if (rawText.includes(forbidden)) {
    throw new Error("Forbidden window-local slot key persisted in kv.json: " + forbidden);
  }
}
' "$KV_PATH"

# 5. Verify `plugins run plugin.session-sidebar.setup_widget` invokes Tern edit_widgets (#wg-gallery)
RUN_CMD_JSON="$(tern ctl --control "$ROOT/ctl1.sock" plugins run plugin.session-sidebar.setup_widget)"
node -e '
const res = JSON.parse(process.argv[1]);
if (!res.ok) throw new Error("setup_widget command failed: " + JSON.stringify(res));
' "$RUN_CMD_JSON"
sleep 0.3
GALLERY_DUMP_JSON="$(tern ctl --control "$ROOT/ctl1.sock" dump "div#wg-gallery")"
node -e '
const dump = JSON.parse(process.argv[1]);
const gallery = (dump.elements || []).find((e) => e.path.includes("wg-gallery") && e.visible);
if (!gallery) throw new Error("Expected native edit_widgets gallery (#wg-gallery) to open: " + JSON.stringify(dump));
' "$GALLERY_DUMP_JSON"
# Close the widget editor gallery before testing reload + hover card
tern ctl --control "$ROOT/ctl1.sock" widgets edit off >/dev/null
sleep 0.25

# 6. Verify `tern plugin reload` exits 0 with session-sidebar ready and reconciles live widget state
RELOAD_JSON="$(tern plugin reload --json)"
node -e '
const data = JSON.parse(process.argv[1]);
if (!Array.isArray(data.problems) || data.problems.length !== 0) {
  throw new Error("Expected zero problems after reload: " + JSON.stringify(data.problems));
}
const plugin = (data.plugins || []).find((p) => p.id === "session-sidebar");
if (!plugin || plugin.status !== "ready") {
  throw new Error("Expected session-sidebar ready after reload: " + JSON.stringify(data));
}
' "$RELOAD_JSON"
sleep 0.6
tern ctl --control "$ROOT/ctl1.sock" widgets card session-sidebar/activity >/dev/null
sleep 0.25
CARD_AFTER_RELOAD_JSON="$(tern ctl --control "$ROOT/ctl1.sock" tree ".wgc .wgc-row")"
tern ctl --control "$ROOT/ctl1.sock" widgets card >/dev/null || true
node -e '
const card = JSON.parse(process.argv[1]);
const text = (card.nodes || []).map((n) => n.text || "").join(" ");
if (!text.includes("1 tab")) {
  throw new Error("Expected Activity card to reconcile to \"1 tab\" after plugin reload, got: " + text);
}
' "$CARD_AFTER_RELOAD_JSON"

stop_window

echo "[e2e] Run 2: reopen window against persisted kv.json and verify onboarding toast does NOT repeat..."
start_window "$ROOT/ctl2.sock" "run2"
sleep 0.6

TOAST_RUN2_JSON="$(tern ctl --control "$ROOT/ctl2.sock" tree ".toast")"
tern ctl --control "$ROOT/ctl2.sock" widgets card session-sidebar/activity >/dev/null
sleep 0.25
CARD_RUN2_JSON="$(tern ctl --control "$ROOT/ctl2.sock" tree ".wgc .wgc-row")"
tern ctl --control "$ROOT/ctl2.sock" widgets card >/dev/null || true
node -e '
const toastTree = JSON.parse(process.argv[1]);
if (toastTree.count !== 0) {
  throw new Error("Onboarding toast must not repeat after onboarding_shown=true: " + JSON.stringify(toastTree));
}
const card = JSON.parse(process.argv[2]);
const text = (card.nodes || []).map((n) => n.text || "").join(" ");
if (!text.includes("2 tabs")) {
  throw new Error("Expected Activity card on run 2 to show \"2 tabs\", got: " + text);
}
' "$TOAST_RUN2_JSON" "$CARD_RUN2_JSON"

# Also verify `tern plugin reload` on a clean window does not re-emit onboarding toast and reconciles
RELOAD2_JSON="$(tern plugin reload --json)"
node -e '
const data = JSON.parse(process.argv[1]);
if (!Array.isArray(data.problems) || data.problems.length !== 0) {
  throw new Error("Expected zero problems after run 2 reload: " + JSON.stringify(data.problems));
}
' "$RELOAD2_JSON"
sleep 0.6
TOAST_AFTER_RELOAD2_JSON="$(tern ctl --control "$ROOT/ctl2.sock" tree ".toast")"
tern ctl --control "$ROOT/ctl2.sock" widgets card session-sidebar/activity >/dev/null
sleep 0.25
CARD_AFTER_RELOAD2_JSON="$(tern ctl --control "$ROOT/ctl2.sock" tree ".wgc .wgc-row")"
tern ctl --control "$ROOT/ctl2.sock" widgets card >/dev/null || true
node -e '
const toastTree = JSON.parse(process.argv[1]);
if (toastTree.count !== 0) {
  throw new Error("Onboarding toast must not appear on plugin reload: " + JSON.stringify(toastTree));
}
const card = JSON.parse(process.argv[2]);
const text = (card.nodes || []).map((n) => n.text || "").join(" ");
if (!text.includes("2 tabs")) {
  throw new Error("Expected Activity card after run 2 reload to show \"2 tabs\", got: " + text);
}
' "$TOAST_AFTER_RELOAD2_JSON" "$CARD_AFTER_RELOAD2_JSON"

stop_window

# 7. Audit Tern logs for zero plugin errors, CSS warnings, bind drops, or budget trips
echo "[e2e] Checking isolated tern.log for plugin errors and budget warnings..."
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

echo "Tern E2E passed (manifest, #widgetbar, onboarding one-shot, kv.json [], setup_widget, reload, zero log warnings)."

# Run Five-status triage, marks CSS, and #widgetbar actions E2E
"$ROOT_DIR/scripts/e2e_status.sh"

# Run Pinned sessions + Layer 2 CSS lifting + kill-switch E2E
"$ROOT_DIR/scripts/e2e_pins.sh"

# Run View/Filter menu, Host/Status filters, 3-option Sort, and visual-order stepping E2E
"$ROOT_DIR/scripts/e2e_filters.sh"

# Run Group view, Activity view, P10 pin, toggle memory, and 5-field Search E2E
"$ROOT_DIR/scripts/e2e_views_search.sh"

# Run 1-pane Move tab to session, safe Close other tabs, and 17-command keybind audit E2E
"$ROOT_DIR/scripts/e2e_tab_ops.sh"

# Run Subfolder copy install, light/dark theme, ~236 px narrow geometry, and Layer 2 kill-switch audit
"$ROOT_DIR/scripts/e2e_audit.sh"
