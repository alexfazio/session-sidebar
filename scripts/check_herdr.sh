#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MOD_DIR="$ROOT_DIR/herdr/mods/session-sidebar"
LAYOUT_FILE="$ROOT_DIR/herdr/layouts/session-sidebar.json"
KEYS_FILE="$ROOT_DIR/herdr/keys.json"

echo "==> [1/4] Herdr core unit tests (Node test runner)"
node --test "$ROOT_DIR"/tests/herdr/*.test.mjs

echo "==> [2/4] Validate layout, manifest, and keybinding JSON"
node -e '
const fs = require("node:fs");
const layout = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
const manifest = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const keys = JSON.parse(fs.readFileSync(process.argv[3], "utf8"));

if (layout.id !== "root" || layout.type !== "row") throw new Error("Layout root must be row#root");
const sidebar = layout.children.find((c) => c.id === "sidebar");
const work = layout.children.find((c) => c.id === "work");
if (!sidebar || !work) throw new Error("Layout must define sidebar and work columns");
const parts = sidebar.children.map((c) => c.content?.props?.part);
if (JSON.stringify(parts) !== JSON.stringify(["top", "body", "foot"])) {
  throw new Error("Expected sidebar parts [top, body, foot], got: " + JSON.stringify(parts));
}
if (!work.children.some((c) => c.content?.mod === "sheet-tabs")) {
  throw new Error("Expected native sheet-tabs block in work column");
}
if (!Array.isArray(manifest.palette) || manifest.palette.length < 10) {
  throw new Error("Expected palette commands in mod.json");
}
const section = keys["layout:session-sidebar"];
if (!section || Object.keys(section).length < 10) {
  throw new Error("Expected layout:session-sidebar bindings in keys.json");
}
console.log("JSON valid:", { parts, paletteCommands: manifest.palette.length, keyBindings: Object.keys(section).length });
' "$LAYOUT_FILE" "$MOD_DIR/mod.json" "$KEYS_FILE"

echo "==> [3/4] Static GPUI mod check (herdr-app check)"
if command -v herdr-app >/dev/null 2>&1; then
  herdr-app check "$MOD_DIR"
else
  echo "herdr-app not found; skipping herdr-app check."
fi

echo "==> [4/4] Verify every required mod icon exists"
for icon in filter.svg eye.svg bell.svg arrow-up.svg arrow-down.svg; do
  if [[ ! -f "$MOD_DIR/icons/$icon" ]]; then
    echo "Missing icon: $MOD_DIR/icons/$icon" >&2
    exit 1
  fi
done
echo "All 5 mod icons present."

echo ""
echo "All Herdr Session Sidebar checks passed."
