#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(mktemp -d /tmp/tern-e2e-audit-XXXXXX)"
mkdir -p "$ROOT/cfg" "$ROOT/logs"

export TERN_CONFIG_DIR="$ROOT/cfg"
export TERN_DAEMON_SOCKET="$ROOT/daemon.sock"
export STENCIL_LOG_DIR="$ROOT/logs"

APP_PID=""
CTL="$ROOT/ctl.sock"

ctl() {
  local out
  if ! out="$(tern ctl --control "$CTL" "$@" 2>&1)"; then
    echo "[e2e-audit] tern ctl $* failed: $out" >&2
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
  for _ in $(seq 1 20); do
    pgrep -f "$ROOT/daemon.sock" >/dev/null 2>&1 || break
    sleep 0.1
  done
  pkill -9 -f "$ROOT/daemon.sock" >/dev/null 2>&1 || true
  rm -rf "$ROOT"
}
trap cleanup EXIT

pick_item_by_text() {
  local needle="$1"
  local delta="NOT_FOUND"
  for _ in 1 2 3 4 5; do
    local picker_rows
    picker_rows="$(ctl tree "[role='option']")"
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
    ctl picker down 8 >/dev/null
    sleep 0.15
  done
  if [ "$delta" = "NOT_FOUND" ]; then
    echo "[e2e-audit] Picker item not found after scrolling: $needle" >&2
    exit 1
  fi
  if [ "$delta" -gt 0 ]; then
    ctl picker down "$delta" >/dev/null
    sleep 0.1
  elif [ "$delta" -lt 0 ]; then
    local up=$(( -delta ))
    ctl picker up "$up" >/dev/null
    sleep 0.1
  fi
  ctl picker enter >/dev/null
  sleep 0.35
}

audit_geometry() {
  local label="$1"
  local expected_theme="$2"
  local expected_min_rows="$3"
  local sidebar_dump rows_dump icons_dump labels_dump widget_bar_dump widget_items_dump
  sidebar_dump="$(ctl dump "aside#sidebar")"
  rows_dump="$(ctl dump "aside#sidebar button.nav-row")"
  icons_dump="$(ctl dump "aside#sidebar button.nav-row .tn-dk-c")"
  labels_dump="$(ctl dump "aside#sidebar button.nav-row .lbl")"
  widget_bar_dump="$(ctl dump "footer#widgetbar")"
  widget_items_dump="$(ctl dump "footer#widgetbar .wg")"

  node -e '
const label = process.argv[1];
const expectedTheme = process.argv[2];
const expectedMinRows = Number(process.argv[3]);
const sidebar = JSON.parse(process.argv[4]);
const rows = JSON.parse(process.argv[5]);
const icons = JSON.parse(process.argv[6]);
const labels = JSON.parse(process.argv[7]);
const widgetBar = JSON.parse(process.argv[8]);
const widgetItems = JSON.parse(process.argv[9]);

if (sidebar.header.theme !== expectedTheme) {
  throw new Error(`[${label}] Expected theme=${expectedTheme}, got ${sidebar.header.theme}`);
}
const vp = sidebar.header.viewport;
const sbEl = (sidebar.elements || []).find((e) => e.visible);
if (!sbEl) throw new Error(`[${label}] aside#sidebar is not visible`);
const [sx, sy, sw, sh] = sbEl.rect;
if (sw < 180 || sw > 260) {
  throw new Error(`[${label}] Expected narrow desktop sidebar (~236 px, 180..260), got width=${sw}`);
}
if (sh <= 0) throw new Error(`[${label}] Invalid sidebar height: ${sh}`);

const visibleRows = (rows.elements || []).filter((e) => e.visible);
if (visibleRows.length < expectedMinRows) {
  throw new Error(`[${label}] Expected >= ${expectedMinRows} visible nav-rows, got ${visibleRows.length}`);
}
for (const r of visibleRows) {
  const [x, y, w, h] = r.rect;
  if (w <= 0 || h <= 0) {
    throw new Error(`[${label}] Degenerate nav-row rect: ${JSON.stringify(r)}`);
  }
  if (x < sx - 1 || x + w > sx + sw + 1) {
    throw new Error(`[${label}] nav-row overflows aside#sidebar [${sx}..${sx + sw}]: rect=${JSON.stringify(r.rect)} path=${r.path}`);
  }
}

const visibleIcons = (icons.elements || []).filter((e) => e.visible);
if (visibleIcons.length < expectedMinRows) {
  throw new Error(`[${label}] Expected >= ${expectedMinRows} visible .tn-dk-c icons, got ${visibleIcons.length}`);
}
for (const ic of visibleIcons) {
  const [x, y, w, h] = ic.rect;
  if (w < 11 || h < 11) {
    throw new Error(`[${label}] Status/program icon clipped/squished: rect=${JSON.stringify(ic.rect)}`);
  }
  if (x < sx - 1 || x + w > sx + sw + 1) {
    throw new Error(`[${label}] Icon overflows aside#sidebar [${sx}..${sx + sw}]: rect=${JSON.stringify(ic.rect)}`);
  }
}

const visibleLabels = (labels.elements || []).filter((e) => e.visible);
if (visibleLabels.length < expectedMinRows) {
  throw new Error(`[${label}] Expected >= ${expectedMinRows} visible .lbl labels, got ${visibleLabels.length}`);
}
for (const lb of visibleLabels) {
  const [x, y, w, h] = lb.rect;
  if (w < 12 || h < 10) {
    throw new Error(`[${label}] Tab label collapsed unexpectedly: rect=${JSON.stringify(lb.rect)}`);
  }
  if (x < sx - 1 || x + w > sx + sw + 1) {
    throw new Error(`[${label}] Tab label overflows aside#sidebar [${sx}..${sx + sw}]: rect=${JSON.stringify(lb.rect)}`);
  }
  const sameRowIcon = visibleIcons.find((ic) => Math.abs((ic.rect[1] + ic.rect[3] / 2) - (y + h / 2)) < 8);
  if (sameRowIcon && x < sameRowIcon.rect[0] + sameRowIcon.rect[2] - 1) {
    throw new Error(`[${label}] Label ${JSON.stringify(lb.rect)} overlaps icon ${JSON.stringify(sameRowIcon.rect)}`);
  }
}

const wbEl = (widgetBar.elements || []).find((e) => e.visible);
if (!wbEl) throw new Error(`[${label}] footer#widgetbar not visible`);
const [wx, wy, ww, wh] = wbEl.rect;
if (wx < -1 || wx + ww > vp.width + 1) {
  throw new Error(`[${label}] footer#widgetbar overflows viewport width ${vp.width}: rect=${JSON.stringify(wbEl.rect)}`);
}
const visWgs = (widgetItems.elements || []).filter((e) => e.visible);
if (visWgs.length < 2) throw new Error(`[${label}] Expected >= 2 visible .wg elements (Filter + Activity) in #widgetbar, got ${visWgs.length}`);
for (const wg of visWgs) {
  const [x, y, w, h] = wg.rect;
  if (x < wx - 1 || x + w > wx + ww + 1) {
    throw new Error(`[${label}] Widget overflows #widgetbar [${wx}..${wx + ww}]: rect=${JSON.stringify(wg.rect)}`);
  }
}
console.log(JSON.stringify({
  label,
  theme: sidebar.header.theme,
  sidebarWidth: sw,
  sidebarColor: sbEl.color,
  visibleRows: visibleRows.length,
  visibleIcons: visibleIcons.length,
  visibleLabels: visibleLabels.length,
  maxLabelRight: Math.max(...visibleLabels.map((l) => +(l.rect[0] + l.rect[2]).toFixed(2))),
  sidebarRight: sx + sw,
}));
' "$label" "$expected_theme" "$expected_min_rows" \
  "$sidebar_dump" "$rows_dump" "$icons_dump" "$labels_dump" "$widget_bar_dump" "$widget_items_dump"
}

echo "[e2e-audit] 1. Verifying zero hardcoded hex colors in CSS generators and golden sheets..."
node -e '
const fs = require("node:fs");
const path = require("node:path");
const rootDir = process.argv[1];
const targets = [
  "tern/lib/css_marks.luau",
  "tern/lib/css_shape.luau",
  "tests/golden/marks.css",
  "tests/golden/sidebar_shape_pinned.css",
  "tests/golden/sidebar_shape_collapsed.css",
  "tests/golden/sidebar_shape_filtered_sorted.css",
];
for (const rel of targets) {
  const full = path.join(rootDir, rel);
  const content = fs.readFileSync(full, "utf8");
  // Remove CSS ID selectors (#sidebar, #widgetbar) before scanning for hex color literals.
  const stripped = content.replace(/#(sidebar|widgetbar)\b/g, "");
  const match = stripped.match(/#[0-9a-fA-F]{3,8}\b/);
  if (match) {
    throw new Error(`Hardcoded hex color ${match[0]} found in ${rel}`);
  }
}
' "$ROOT_DIR"

echo "[e2e-audit] 2. Testing subfolder copy install (tern plugin install, NOT link) and --force update..."
cat > "$ROOT/cfg/settings.json" <<'JSON'
{
  "tabs": "Vertical",
  "widgets": [
    { "id": "session-sidebar/filter" },
    { "id": "session-sidebar/activity" }
  ]
}
JSON

INSTALL_JSON="$(tern plugin install "$ROOT_DIR/tern" --json)"
INSTALLED_DIR="$ROOT/cfg/plugins/session-sidebar"
node -e '
const fs = require("node:fs");
const path = require("node:path");
const install = JSON.parse(process.argv[1]);
const installedDir = process.argv[2];
const rootDir = process.argv[3];

if (install.id !== "session-sidebar") {
  throw new Error("Expected installed id=session-sidebar, got: " + JSON.stringify(install));
}
if (!fs.existsSync(installedDir) || !fs.statSync(installedDir).isDirectory()) {
  throw new Error("Expected copied directory at " + installedDir);
}
if (fs.existsSync(path.join(path.dirname(installedDir), "session-sidebar.path"))) {
  throw new Error("Copy install must not create a .path link file");
}
for (const required of ["plugin.toml", "window.luau", "lib/core.luau", "lib/css_marks.luau", "lib/css_shape.luau"]) {
  if (!fs.existsSync(path.join(installedDir, required))) {
    throw new Error("Missing expected plugin file in installed copy: " + required);
  }
}
for (const forbidden of ["spec", "mockup", "rex", "herdr", "tests", "scripts", "docs", "LICENSE", ".git"]) {
  if (fs.existsSync(path.join(installedDir, forbidden))) {
    throw new Error("Monorepo non-plugin path leaked into installed plugin copy: " + forbidden);
  }
}
const srcLib = fs.readdirSync(path.join(rootDir, "tern/lib")).filter((f) => f.endsWith(".luau")).sort();
const dstLib = fs.readdirSync(path.join(installedDir, "lib")).filter((f) => f.endsWith(".luau")).sort();
if (JSON.stringify(srcLib) !== JSON.stringify(dstLib)) {
  throw new Error("Installed lib/*.luau mismatch: src=" + JSON.stringify(srcLib) + " dst=" + JSON.stringify(dstLib));
}
' "$INSTALL_JSON" "$INSTALLED_DIR" "$ROOT_DIR"

# Verify `--force` update replaces the installed copy cleanly.
tern plugin install "$ROOT_DIR/tern" --force --json >/dev/null

# Verify `tern plugin list --json` reports clean ready status.
LIST_JSON="$(tern plugin list --json)"
node -e '
const data = JSON.parse(process.argv[1]);
if (!Array.isArray(data.problems) || data.problems.length !== 0) {
  throw new Error("Expected zero problems in tern plugin list: " + JSON.stringify(data.problems));
}
const p = (data.plugins || []).find((x) => x.id === "session-sidebar");
if (!p || p.status !== "ready" || p.window !== true || p.host !== false) {
  throw new Error("Unexpected installed plugin descriptor: " + JSON.stringify(p));
}
' "$LIST_JSON"

echo "[e2e-audit] 3. Launching live isolated Tern window against installed copy and verifying reload..."
(cd "$ROOT" && tern --control "$CTL" "$ROOT" >"$ROOT/stdout.log" 2>"$ROOT/stderr.log") &
APP_PID=$!
for _ in $(seq 1 120); do
  if [ -S "$CTL" ]; then
    break
  fi
  if ! kill -0 "$APP_PID" 2>/dev/null; then
    echo "[e2e-audit] Tern exited prematurely" >&2
    cat "$ROOT/stderr.log" >&2 || true
    exit 1
  fi
  sleep 0.1
done
if [ ! -S "$CTL" ]; then
  echo "[e2e-audit] Timed out waiting for control socket $CTL" >&2
  exit 1
fi
ctl ready >/dev/null
sleep 0.5
ctl click "button.mdl-cancel" >/dev/null 2>&1 || true
sleep 0.2

RELOAD_JSON="$(tern plugin reload --json)"
node -e '
const data = JSON.parse(process.argv[1]);
if (!Array.isArray(data.problems) || data.problems.length !== 0) {
  throw new Error("Expected zero problems after reload of installed copy: " + JSON.stringify(data.problems));
}
const p = (data.plugins || []).find((x) => x.id === "session-sidebar");
if (!p || p.status !== "ready") {
  throw new Error("Expected session-sidebar ready after reload: " + JSON.stringify(data));
}
' "$RELOAD_JSON"
sleep 0.5

echo "[e2e-audit] 4. Building multi-session workspace with very long tab titles, pins, alerts, filter, and sort..."
ctl rename "very-long-agent-session-title-that-must-truncate-cleanly-without-horizontal-overflow" >/dev/null
ctl plugins run plugin.session-sidebar.toggle_pin >/dev/null
sleep 0.3

ctl tab new >/dev/null
ctl ready >/dev/null
ctl rename "API-Migration-Review" >/dev/null
ctl alert waiting ApproveSchemaMigration >/dev/null
ctl plugins run plugin.session-sidebar.toggle_pin >/dev/null
sleep 0.3

ctl tab new >/dev/null
ctl ready >/dev/null
ctl rename "Background-Idle-Shell" >/dev/null
sleep 0.2

ctl session new "Platform" >/dev/null
ctl ready >/dev/null
ctl rename "another-extremely-long-tab-name-inside-platform-session-for-narrow-sidebar-ellipsis-check" >/dev/null
ctl alert waiting ApprovePlatformRollout >/dev/null
sleep 0.2

ctl tab new >/dev/null
ctl ready >/dev/null
ctl rename "Scratch-Runner" >/dev/null
sleep 0.3

# First audit UNFILTERED Layer 2 ON state so the very-long pinned tab is actively lifted in both themes.
ctl plugins run plugin.session-sidebar.view_filter_menu >/dev/null
sleep 0.3
pick_item_by_text "Name (A–Z)"
sleep 0.3

set_appearance() {
  local target="$1"
  for attempt in $(seq 1 30); do
    if [ $(( (attempt - 1) % 6 )) -eq 0 ]; then
      ctl plugins run "appearance:${target}" >/dev/null
    fi
    sleep 0.15
    local cur
    cur="$(ctl dump "aside#sidebar" | node -e 'const d = JSON.parse(require("node:fs").readFileSync(0,"utf8")); console.log((d.header && d.header.theme) || "");')"
    if [ "$cur" = "$target" ]; then
      return 0
    fi
  done
  echo "[e2e-audit] Timed out waiting for theme=${target}" >&2
  return 1
}

echo "[e2e-audit] 5. Auditing ~236 px narrow geometry & contrast across Light & Dark themes (Unfiltered, Filtered, and Layer 2 OFF)..."
set_appearance light
LIGHT_UNFILT_INFO="$(audit_geometry "light-layer2-unfiltered" "light" 5)"
echo "  $LIGHT_UNFILT_INFO"

set_appearance dark
DARK_UNFILT_INFO="$(audit_geometry "dark-layer2-unfiltered" "dark" 5)"
echo "  $DARK_UNFILT_INFO"

# Now apply Status=Needs you filter (leaving Scratch-Runner focused as an outside-filter exempt tab).
ctl plugins run plugin.session-sidebar.status_filter >/dev/null
sleep 0.3
pick_item_by_text "All statuses"
ctl plugins run plugin.session-sidebar.status_filter >/dev/null
sleep 0.3
pick_item_by_text "Needs you"
sleep 0.35

set_appearance light
LIGHT_ON_INFO="$(audit_geometry "light-layer2-filtered" "light" 3)"
echo "  $LIGHT_ON_INFO"

# Also check both Filter and Activity #widgetbar hover cards fit cleanly within viewport in light theme.
for wid in session-sidebar/filter session-sidebar/activity; do
  ctl widgets card "$wid" >/dev/null
  sleep 0.3
  CARD_LIGHT_DUMP="$(ctl dump ".wgc")"
  node -e '
const d = JSON.parse(process.argv[1]);
const wid = process.argv[2];
const vp = d.header.viewport;
const card = (d.elements || []).find((e) => e.visible);
if (!card) throw new Error(`Widget card .wgc for ${wid} not visible in light theme`);
const [x, y, w, h] = card.rect;
if (x < -1 || y < -1 || x + w > vp.width + 1 || y + h > vp.height + 1) {
  throw new Error(`Widget card ${wid} overflows viewport ${JSON.stringify(vp)}: ${JSON.stringify(card.rect)}`);
}
' "$CARD_LIGHT_DUMP" "$wid"
  ctl widgets card >/dev/null || true
  sleep 0.2
done

set_appearance dark
DARK_ON_INFO="$(audit_geometry "dark-layer2-filtered" "dark" 3)"
echo "  $DARK_ON_INFO"

# Verify light and dark themes actually adapt computed sidebar colors (no hardcoded static color override).
node -e '
const light = JSON.parse(process.argv[1]);
const dark = JSON.parse(process.argv[2]);
if (light.sidebarColor === dark.sidebarColor) {
  throw new Error(`Expected sidebar foreground color to adapt between light and dark themes, both were ${light.sidebarColor}`);
}
' "$LIGHT_ON_INFO" "$DARK_ON_INFO"

# Toggle Layer 2 kill-switch OFF and audit both themes (all 5 tabs visible natively, sidebar-shape cleared, Layer 1 active).
ctl plugins run plugin.session-sidebar.toggle_layer2 >/dev/null
sleep 0.35
CSS_OFF="$(ctl css)"
node -e '
const css = JSON.parse(process.argv[1]);
const shape = (css.sheets || []).find((s) => s.name === "plugin:local:session-sidebar:sidebar-shape");
if (shape && shape.rules !== 0) {
  throw new Error("Expected sidebar-shape sheet emptied when Layer 2 is off: " + JSON.stringify(shape));
}
' "$CSS_OFF"

DARK_OFF_INFO="$(audit_geometry "dark-layer2-off" "dark" 5)"
echo "  $DARK_OFF_INFO"

set_appearance light
LIGHT_OFF_INFO="$(audit_geometry "light-layer2-off" "light" 5)"
echo "  $LIGHT_OFF_INFO"

# Toggle Layer 2 back ON and verify clean restore.
ctl plugins run plugin.session-sidebar.toggle_layer2 >/dev/null
sleep 0.35
CSS_RESTORED="$(ctl css)"
node -e '
const css = JSON.parse(process.argv[1]);
const shape = (css.sheets || []).find((s) => s.name === "plugin:local:session-sidebar:sidebar-shape");
if (!shape || !(shape.rules > 0)) {
  throw new Error("Expected sidebar-shape restored when Layer 2 toggled back on: " + JSON.stringify(shape));
}
' "$CSS_RESTORED"

# Quit window cleanly before auditing logs.
ctl quit >/dev/null || true
for _ in $(seq 1 40); do
  kill -0 "$APP_PID" 2>/dev/null || break
  sleep 0.1
done

echo "[e2e-audit] 6. Auditing isolated tern.log and tern-daemon.log for zero errors/warnings/budget trips..."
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
        echo "[e2e-audit] Forbidden log message \"$pat\" found in $logf:" >&2
        grep -Fn "$pat" "$logf" >&2
        exit 1
      fi
    done
  fi
done

echo "Tern Subfolder Install, Theme, Narrow-Width (~236 px), & Kill-Switch Audit passed."
