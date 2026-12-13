#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MOD_DIR="$ROOT_DIR/herdr/mods/session-sidebar"
LAYOUT_FILE="$ROOT_DIR/herdr/layouts/session-sidebar.json"
KEYS_FILE="$ROOT_DIR/herdr/keys.json"

echo "==> [1/4] Herdr core unit tests (Node test runner)"
node --test "$ROOT_DIR"/tests/herdr/*.test.mjs

echo "==> [2/4] Validate layout, themes, manifest, and keybinding JSON"
node -e '
const fs = require("node:fs");
const layout = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
const manifest = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const keys = JSON.parse(fs.readFileSync(process.argv[3], "utf8"));
const rexDark = JSON.parse(fs.readFileSync(process.argv[4], "utf8"));
const rexLight = JSON.parse(fs.readFileSync(process.argv[5], "utf8"));

if (layout.id !== "root" || layout.type !== "row") throw new Error("Layout root must be row#root");
if (layout.theme?.dark !== "rex-dark" || layout.theme?.light !== "rex-light") {
  throw new Error("Expected layout theme pair { dark: rex-dark, light: rex-light }");
}
for (const [name, th] of [["rex-dark", rexDark], ["rex-light", rexLight]]) {
  if (!th.background || !th.foreground || !Array.isArray(th.ansi) || th.ansi.length !== 16) {
    throw new Error(`Invalid theme ${name}`);
  }
}
const sidebar = layout.children.find((c) => c.id === "sidebar");
const work = layout.children.find((c) => c.id === "work");
if (!sidebar || !work) throw new Error("Layout must define sidebar and work columns");
const parts = sidebar.children.map((c) => c.content?.props?.part);
if (JSON.stringify(parts) !== JSON.stringify(["top", "body"])) {
  throw new Error("Expected sidebar parts [top, body], got: " + JSON.stringify(parts));
}
if (!work.children.some((c) => c.content?.mod === "session-sidebar" && c.content?.props?.part === "tabs")) {
  throw new Error("Expected session-sidebar tabs part in work column");
}
if (!Array.isArray(manifest.palette) || manifest.palette.length < 10) {
  throw new Error("Expected palette commands in mod.json");
}
if (!Array.isArray(manifest.link_handlers) || manifest.link_handlers.length === 0) {
  throw new Error("Expected link_handlers in mod.json");
}
if (!Array.isArray(layout.link_handlers) || !layout.link_handlers.includes("session-sidebar")) {
  throw new Error("Expected session-sidebar in layout link_handlers");
}
const section = keys["layout:session-sidebar"];
if (!section || Object.keys(section).length < 10) {
  throw new Error("Expected layout:session-sidebar bindings in keys.json");
}
console.log("JSON valid:", { parts, themes: ["rex-dark", "rex-light"], paletteCommands: manifest.palette.length, linkHandlers: manifest.link_handlers.length, keyBindings: Object.keys(section).length });
' "$LAYOUT_FILE" "$MOD_DIR/mod.json" "$KEYS_FILE" "$ROOT_DIR/herdr/themes/rex-dark.json" "$ROOT_DIR/herdr/themes/rex-light.json"

echo "==> [3/4] Static GPUI mod check (herdr-app check)"
if command -v herdr-app >/dev/null 2>&1; then
  herdr-app check "$MOD_DIR"
else
  echo "herdr-app not found; skipping herdr-app check."
fi

echo "==> [4/4] Verify all mod icons are present and self-contained"
ICONS=(
  sidebar-left.svg filter.svg eye.svg eye-fill.svg bell.svg
  laptop.svg globe.svg plus-circle.svg space-new.svg
  chevron-right.svg chevron-down.svg chevron-up.svg star-fill.svg search.svg gear.svg
  arrow-up.svg arrow-down.svg files.svg changes.svg plus.svg
  xmark.svg pin.svg pin-off.svg
  split-right.svg split-down.svg zoom.svg unzoom.svg
  terminal.svg spinner.svg check.svg layers.svg clock.svg
  circle-check.svg square-pen.svg git-branch.svg
  foot-left.svg foot-right.svg
  win-min.svg win-max.svg win-restore.svg win-close.svg
)
for icon in "${ICONS[@]}"; do
  if [[ ! -f "$MOD_DIR/icons/$icon" ]]; then
    echo "Missing icon: $MOD_DIR/icons/$icon" >&2
    exit 1
  fi
done
EXT_SVGS="$(grep -rn 'mods/' "$MOD_DIR" --include='*.js' | grep -v 'mods/session-sidebar/' | grep '\.svg' || true)"
if [[ -n "$EXT_SVGS" ]]; then
  echo "Found external shipped-mod SVG reference in $MOD_DIR:" >&2
  echo "$EXT_SVGS" >&2
  exit 1
fi
echo "All ${#ICONS[@]} mod icons present (zero external mod SVG dependencies)."

echo ""
echo "All Herdr Session Sidebar checks passed."
