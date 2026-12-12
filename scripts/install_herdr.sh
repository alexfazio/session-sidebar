#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HERDR_HOME="${HERDR_APP_HOME:-$HOME/.config/herdr-app}"
SRC_MOD="$ROOT_DIR/herdr/mods/session-sidebar"
SRC_LAYOUT="$ROOT_DIR/herdr/layouts/session-sidebar.json"
SRC_PREVIEW="$ROOT_DIR/herdr/layouts/session-sidebar.svg"
SRC_THEMES="$ROOT_DIR/herdr/themes"
SRC_KEYS="$ROOT_DIR/herdr/keys.json"

SWITCH_LAYOUT=false
for arg in "$@"; do
  case "$arg" in
    --switch) SWITCH_LAYOUT=true ;;
    *) echo "Usage: $0 [--switch]" >&2; exit 2 ;;
  esac
done

mkdir -p "$HERDR_HOME/mods" "$HERDR_HOME/layouts" "$HERDR_HOME/themes"

echo "==> [1/5] Link mod into $HERDR_HOME/mods/session-sidebar"
DEST_MOD="$HERDR_HOME/mods/session-sidebar"
if [[ -L "$DEST_MOD" ]]; then
  rm "$DEST_MOD"
elif [[ -e "$DEST_MOD" ]]; then
  BACKUP="$DEST_MOD.bak-$(date +%Y%m%d%H%M%S)"
  mv "$DEST_MOD" "$BACKUP"
  echo "Backed up existing mod to $BACKUP"
fi
ln -s "$SRC_MOD" "$DEST_MOD"

echo "==> [2/5] Install layout, preview, and Rex Dark/Light themes into $HERDR_HOME/"
cp "$SRC_LAYOUT" "$HERDR_HOME/layouts/session-sidebar.json"
cp "$SRC_PREVIEW" "$HERDR_HOME/layouts/session-sidebar.svg"
cp "$SRC_THEMES"/rex-*.json "$HERDR_HOME/themes/"

echo "==> [3/5] Merge layout:session-sidebar keybindings into $HERDR_HOME/keys.json"
DEST_KEYS="$HERDR_HOME/keys.json"
if [[ -f "$DEST_KEYS" ]]; then
  cp "$DEST_KEYS" "$DEST_KEYS.bak-before-session-sidebar"
fi
node -e '
const fs = require("node:fs");
const srcPath = process.argv[1];
const destPath = process.argv[2];
const src = JSON.parse(fs.readFileSync(srcPath, "utf8"));
const dest = fs.existsSync(destPath) ? JSON.parse(fs.readFileSync(destPath, "utf8")) : {};
const secName = "layout:session-sidebar";
const defaults = src[secName] ?? {};
const existing = dest[secName] ?? {};
dest[secName] = { ...defaults, ...existing };
const added = Object.keys(defaults).filter((k) => !(k in existing)).length;
fs.writeFileSync(destPath, JSON.stringify(dest, null, 2) + "\n", "utf8");
console.log("Merged", Object.keys(dest[secName]).length, "bindings in", secName, `(${added} new, existing user overrides preserved)`);
' "$SRC_KEYS" "$DEST_KEYS"

echo "==> [4/5] Disable CoreText font-smoothing dilation for dev.herdr.app (macOS per-app)"
if [[ "$(uname -s)" == "Darwin" && -z "${HERDR_APP_HOME:-}" ]]; then
  # GPUI's AppleTextSystem dilates light-on-dark glyphs (up to +34% stem width) unless
  # AppleFontSmoothing=0 is set for dev.herdr.app; scoped strictly to Herdr (never global).
  defaults write dev.herdr.app AppleFontSmoothing -int 0
  echo "Set dev.herdr.app AppleFontSmoothing = 0 (reopen Herdr to apply; herdr-core keeps terminals alive)."
else
  echo "Skipped macOS per-app AppleFontSmoothing (non-macOS or custom HERDR_APP_HOME)."
fi

echo "==> [5/5] Validate installed mod with herdr-app check"
herdr-app check "$DEST_MOD"

if [[ "$SWITCH_LAYOUT" == "true" ]]; then
  echo "==> Switching Herdr layout to session-sidebar"
  herdr-app do layout.switch --name session-sidebar
fi

echo ""
echo "Installed Session Sidebar into $HERDR_HOME."
echo "Switch to it anytime via: herdr-app do layout.switch --name session-sidebar"
