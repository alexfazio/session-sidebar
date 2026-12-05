#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d /tmp/tern-e2e-status-XXXXXX)"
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

cat > "$ROOT/cfg/settings.json" <<'JSON'
{
  "tabs": "Vertical",
  "widgets": [
    { "id": "session-sidebar/filter" },
    { "id": "session-sidebar/activity" }
  ]
}
JSON

echo "[e2e-status] Linking tern/ plugin in isolated TERN_CONFIG_DIR..."
tern plugin link "$ROOT_DIR/tern" >/dev/null

echo "[e2e-status] Launching isolated Tern window..."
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

# Dismiss any first-run permissions dialog if shown so clicks reach chrome cleanly.
tern ctl --control "$CTL" click "button.mdl-cancel" >/dev/null 2>&1 || true
sleep 0.2

# 1. Verify `plugin:local:session-sidebar:marks` is registered cleanly in `tern ctl css`.
echo "[e2e-status] Verifying plugin:local:session-sidebar:marks in tern ctl css..."
CSS_JSON="$(tern ctl --control "$CTL" css)"
node -e '
const data = JSON.parse(process.argv[1]);
const sheet = (data.sheets || []).find((s) => s.name === "plugin:local:session-sidebar:marks");
if (!sheet) {
  throw new Error("Expected plugin:local:session-sidebar:marks in tern ctl css: " + JSON.stringify(data.sheets));
}
' "$CSS_JSON"

# 2. Build multi-session workspace: session Default ("AlphaOne", "AlphaHome") and session Beta ("BetaAlert").
echo "[e2e-status] Creating multi-session tabs and waiting alerts..."
tern ctl --control "$CTL" rename AlphaOne >/dev/null
ALPHA_ONE_PANE="$(tern ctl --control "$CTL" state | node -e 'const s = JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(s.focused.id);')"

tern ctl --control "$CTL" tab new >/dev/null
tern ctl --control "$CTL" ready >/dev/null
tern ctl --control "$CTL" rename AlphaHome >/dev/null
ALPHA_HOME_PANE="$(tern ctl --control "$CTL" state | node -e 'const s = JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(s.focused.id);')"

# Create second session Beta with tab BetaAlert
tern ctl --control "$CTL" session new Beta >/dev/null
tern ctl --control "$CTL" ready >/dev/null
tern ctl --control "$CTL" rename BetaAlert >/dev/null
BETA_PANE="$(tern ctl --control "$CTL" state | node -e 'const s = JSON.parse(require("fs").readFileSync(0,"utf8")); console.log(s.focused.id);')"

# Arm older waiting alert on AlphaOne first, wait 0.6s, then arm newer alert on BetaAlert, then focus AlphaHome.
tern ctl --control "$CTL" session switch Default >/dev/null
tern ctl --control "$CTL" tab prev >/dev/null
tern ctl --control "$CTL" alert waiting ApproveAlphaOne >/dev/null
tern ctl --control "$CTL" tab next >/dev/null
sleep 0.6

tern ctl --control "$CTL" session switch Beta >/dev/null
tern ctl --control "$CTL" alert waiting ApproveBetaAlert >/dev/null
tern ctl --control "$CTL" session switch Default >/dev/null
sleep 0.6

# Verify AlphaHome is focused and #widgetbar shows 2 waiting tabs.
STATE_BEFORE_CARD="$(tern ctl --control "$CTL" state)"
WIDGET_BAR_JSON="$(tern ctl --control "$CTL" tree "footer#widgetbar")"
node -e '
const state = JSON.parse(process.argv[1]);
const bar = JSON.parse(process.argv[2]);
const homePane = Number(process.argv[3]);
if (state.focused.id !== homePane) {
  throw new Error("Expected AlphaHome pane " + homePane + " focused, got " + state.focused.id);
}
const text = (bar.nodes || []).map((n) => n.text || "").join(" ");
if (!text.includes("2")) {
  throw new Error("Expected Activity Eye widget to show waiting count 2, got: " + text);
}
' "$STATE_BEFORE_CARD" "$WIDGET_BAR_JSON" "$ALPHA_HOME_PANE"

# 3. Verify live marks CSS for a real pane ID (.tn-dk-c[data-pane='<id>']) parses cleanly with 2 rules and zero title pollution.
echo "[e2e-status] Verifying live marks CSS for real .tn-dk-c[data-pane] and zero tab-title pollution..."
sed "s/data-pane='105'/data-pane='${ALPHA_ONE_PANE}'/g" "$ROOT_DIR/tests/golden/marks.css" > "$ROOT/live-marks.css"
tern ctl --control "$CTL" css plugin:local:session-sidebar:marks "$ROOT/live-marks.css" >/dev/null
sleep 0.2
CSS_AFTER_LIVE_MARKS="$(tern ctl --control "$CTL" css)"
PANE_TILE_TREE="$(tern ctl --control "$CTL" dump ".tn-dk-c[data-pane='${ALPHA_ONE_PANE}']")"
SIDEBAR_LABELS="$(tern ctl --control "$CTL" tree "aside#sidebar button.nav-row .lbl")"
node -e '
const css = JSON.parse(process.argv[1]);
const tile = JSON.parse(process.argv[2]);
const labels = JSON.parse(process.argv[3]);
const sheet = (css.sheets || []).find((s) => s.name === "plugin:local:session-sidebar:marks");
if (!sheet || sheet.rules !== 2) {
  throw new Error("Expected plugin:local:session-sidebar:marks with 2 parsed rules, got: " + JSON.stringify(sheet));
}
if (!Array.isArray(tile.elements) || tile.elements.length < 1) {
  throw new Error("Expected .tn-dk-c[data-pane] tile in sidebar DOM, got: " + JSON.stringify(tile));
}
for (const n of (labels.nodes || [])) {
  const txt = String(n.text || "");
  if (/[✓✔★✅]/.test(txt)) {
    throw new Error("Tab title polluted with badge character: " + txt);
  }
}
' "$CSS_AFTER_LIVE_MARKS" "$PANE_TILE_TREE" "$SIDEBAR_LABELS"

# 4. Open Activity #widgetbar card and click Mark seen (on newer row BetaAlert) and Jump (on AlphaOne) via real widget_action.
echo "[e2e-status] Verifying #widgetbar card Mark seen and Jump actions in place..."
tern ctl --control "$CTL" widgets card session-sidebar/activity >/dev/null
sleep 0.3
CARD_BUTTONS="$(tern ctl --control "$CTL" tree "button.wgc-plugin-act")"
MARK_BETA_COORDS="$(node -e '
const tree = JSON.parse(process.argv[1]);
const markBtns = (tree.nodes || []).filter((n) => n.text === "Mark seen");
// Buttons order: triage row Mark seen (0), AlphaOne row Mark seen (1), BetaAlert row Mark seen (2)
if (markBtns.length < 3) {
  throw new Error("Expected >= 3 Mark seen buttons in widget card, got: " + JSON.stringify(tree.nodes));
}
const r = markBtns[2].rect;
console.log(Math.round(r[0] + r[2] / 2) + " " + Math.round(r[1] + r[3] / 2));
' "$CARD_BUTTONS")"
# shellcheck disable=SC2086
tern ctl --control "$CTL" click $MARK_BETA_COORDS >/dev/null
sleep 0.4

STATE_AFTER_MARK="$(tern ctl --control "$CTL" state)"
BAR_AFTER_MARK="$(tern ctl --control "$CTL" tree "footer#widgetbar")"
node -e '
const state = JSON.parse(process.argv[1]);
const bar = JSON.parse(process.argv[2]);
const homePane = Number(process.argv[3]);
if (state.focused.id !== homePane) {
  throw new Error("Mark seen must not move focus away from AlphaHome (" + homePane + "), got " + state.focused.id);
}
const text = (bar.nodes || []).map((n) => n.text || "").join(" ");
if (!text.includes("1") || text.includes("2")) {
  throw new Error("Expected Activity Eye widget to refresh in place from 2 to 1, got: " + text);
}
' "$STATE_AFTER_MARK" "$BAR_AFTER_MARK" "$ALPHA_HOME_PANE"

# Click Jump button on remaining AlphaOne row inside the open card
CARD_BUTTONS_2="$(tern ctl --control "$CTL" tree "button.wgc-plugin-act")"
JUMP_ALPHA_COORDS="$(node -e '
const tree = JSON.parse(process.argv[1]);
const jumpBtns = (tree.nodes || []).filter((n) => n.text === "Jump");
if (jumpBtns.length < 1) {
  throw new Error("Expected Jump button in widget card, got: " + JSON.stringify(tree.nodes));
}
const r = jumpBtns[0].rect;
console.log(Math.round(r[0] + r[2] / 2) + " " + Math.round(r[1] + r[3] / 2));
' "$CARD_BUTTONS_2")"
# shellcheck disable=SC2086
tern ctl --control "$CTL" click $JUMP_ALPHA_COORDS >/dev/null
sleep 0.4
tern ctl --control "$CTL" widgets card >/dev/null

STATE_AFTER_JUMP="$(tern ctl --control "$CTL" state)"
node -e '
const state = JSON.parse(process.argv[1]);
const alphaPane = Number(process.argv[2]);
if (state.focused.id !== alphaPane) {
  throw new Error("Expected widget Jump to focus AlphaOne pane " + alphaPane + ", got " + state.focused.id);
}
' "$STATE_AFTER_JUMP" "$ALPHA_ONE_PANE"

# 5. Test Next / Previous waiting session cycling across sessions (Default and Beta) and Mark seen cx:pick.
echo "[e2e-status] Verifying Next / Previous waiting session across sessions and Mark seen cx:pick..."
# Clear previous test alerts via Tern's native inbox clear and let reconcile observe alert=false cleanly.
tern ctl --control "$CTL" inbox clear >/dev/null
sleep 0.4

# Ensure AlphaOne is focused before arming its older waiting alert
CUR_ID="$(tern ctl --control "$CTL" state | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).focused.id)')"
if [ "$CUR_ID" != "$ALPHA_ONE_PANE" ]; then
  tern ctl --control "$CTL" session switch Default >/dev/null
  CUR_ID="$(tern ctl --control "$CTL" state | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).focused.id)')"
  if [ "$CUR_ID" != "$ALPHA_ONE_PANE" ]; then
    tern ctl --control "$CTL" tab prev >/dev/null
  fi
fi
tern ctl --control "$CTL" alert waiting AlphaCycle >/dev/null
tern ctl --control "$CTL" tab next >/dev/null
sleep 0.6

tern ctl --control "$CTL" session switch Beta >/dev/null
tern ctl --control "$CTL" alert waiting BetaCycle >/dev/null
tern ctl --control "$CTL" session switch Default >/dev/null
sleep 0.6

# Verify next_waiting jumps to AlphaOne (oldest) first
tern ctl --control "$CTL" plugins run plugin.session-sidebar.next_waiting >/dev/null
sleep 0.3
FOCUSED_1="$(tern ctl --control "$CTL" state | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).focused.id)')"
if [ "$FOCUSED_1" != "$ALPHA_ONE_PANE" ]; then
  echo "Expected first next_waiting to focus AlphaOne ($ALPHA_ONE_PANE), got $FOCUSED_1" >&2
  exit 1
fi

# Second next_waiting crosses sessions to BetaAlert (newer)
tern ctl --control "$CTL" plugins run plugin.session-sidebar.next_waiting >/dev/null
sleep 0.3
FOCUSED_2="$(tern ctl --control "$CTL" state | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).focused.id)')"
if [ "$FOCUSED_2" != "$BETA_PANE" ]; then
  echo "Expected second next_waiting to switch to BetaAlert ($BETA_PANE), got $FOCUSED_2" >&2
  exit 1
fi

# previous_waiting steps back across sessions from BetaAlert to AlphaOne
tern ctl --control "$CTL" plugins run plugin.session-sidebar.previous_waiting >/dev/null
sleep 0.3
FOCUSED_3="$(tern ctl --control "$CTL" state | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).focused.id)')"
if [ "$FOCUSED_3" != "$ALPHA_ONE_PANE" ]; then
  echo "Expected previous_waiting to step back to AlphaOne ($ALPHA_ONE_PANE), got $FOCUSED_3" >&2
  exit 1
fi

# previous_waiting again wraps backward from AlphaOne to BetaAlert
tern ctl --control "$CTL" plugins run plugin.session-sidebar.previous_waiting >/dev/null
sleep 0.3
FOCUSED_4="$(tern ctl --control "$CTL" state | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).focused.id)')"
if [ "$FOCUSED_4" != "$BETA_PANE" ]; then
  echo "Expected previous_waiting wrap to BetaAlert ($BETA_PANE), got $FOCUSED_4" >&2
  exit 1
fi

# Return to non-alerted AlphaHome and test mark_seen cx:pick flow (dismissing oldest waiting without stealing focus).
tern ctl --control "$CTL" session switch Default >/dev/null
sleep 0.2
CUR_ID="$(tern ctl --control "$CTL" state | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).focused.id)')"
if [ "$CUR_ID" != "$ALPHA_HOME_PANE" ]; then
  tern ctl --control "$CTL" tab next >/dev/null
fi
sleep 0.4

tern ctl --control "$CTL" plugins run plugin.session-sidebar.mark_seen >/dev/null
sleep 0.3
STATE_PICKER="$(tern ctl --control "$CTL" state)"
node -e '
const s = JSON.parse(process.argv[1]);
if (!s.picker) {
  throw new Error("Expected mark_seen on non-unseen tab to open cx:pick picker, got picker=null");
}
' "$STATE_PICKER"
tern ctl --control "$CTL" picker enter >/dev/null
sleep 0.4
STATE_AFTER_PICK="$(tern ctl --control "$CTL" state)"
BAR_AFTER_PICK="$(tern ctl --control "$CTL" tree "footer#widgetbar")"
node -e '
const s = JSON.parse(process.argv[1]);
const bar = JSON.parse(process.argv[2]);
const homePane = Number(process.argv[3]);
if (s.picker !== null) {
  throw new Error("Expected picker to close after enter");
}
if (s.focused.id !== homePane) {
  throw new Error("Expected mark_seen picker not to steal focus from AlphaHome");
}
const text = (bar.nodes || []).map((n) => n.text || "").join(" ");
if (!text.includes("1") || text.includes("2")) {
  throw new Error("Expected waiting count to drop from 2 to 1 after dismissing one item in mark_seen picker, got: " + text);
}
' "$STATE_AFTER_PICK" "$BAR_AFTER_PICK" "$ALPHA_HOME_PANE"

# 6. Verify native Tern inbox remains completely untouched (never overridden by plugin).
echo "[e2e-status] Verifying native Tern inbox opens untouched..."
tern ctl --control "$CTL" inbox >/dev/null
sleep 0.3
INBOX_STATE="$(tern ctl --control "$CTL" state)"
node -e '
const s = JSON.parse(process.argv[1]);
if (!s.inbox || s.inbox.open !== true) {
  throw new Error("Expected native Tern inbox to open untouched, got: " + JSON.stringify(s.inbox));
}
' "$INBOX_STATE"
tern ctl --control "$CTL" inbox close >/dev/null

# 7. Audit isolated Tern logs for zero errors, CSS errors, dropped binds, unhandled widget actions, or budget trips.
echo "[e2e-status] Auditing isolated tern.log for plugin errors, CSS errors, dropped binds, and budget warnings..."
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

echo "Tern Status E2E passed (marks CSS, zero title pollution, #widgetbar Jump/Mark seen, Next/Previous waiting, cx:pick, native inbox untouched, zero log warnings)."
