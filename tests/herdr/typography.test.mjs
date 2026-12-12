import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const LAYOUT_PATH = path.join(ROOT, "herdr/layouts/session-sidebar.json");
const REX_DARK_PATH = path.join(ROOT, "herdr/themes/rex-dark.json");
const REX_LIGHT_PATH = path.join(ROOT, "herdr/themes/rex-light.json");
const PANE_HEADER_PATH = path.join(ROOT, "herdr/mods/session-sidebar/ui/pane_header.js");
const INSTALLER_PATH = path.join(ROOT, "scripts/install_herdr.sh");

function parseHex(hex) {
  assert.match(hex, /^#[0-9a-f]{6}$/i, `expected 6-digit hex color, got ${hex}`);
  return [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
}

function relativeLuminance(hex) {
  const [r, g, b] = parseHex(hex).map((c) => {
    const s = c / 255;
    return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function wcagContrast(fg, bg) {
  const l1 = relativeLuminance(fg);
  const l2 = relativeLuminance(bg);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

function maxChannelDelta(hexA, hexB) {
  const a = parseHex(hexA);
  const b = parseHex(hexB);
  return Math.max(Math.abs(a[0] - b[0]), Math.abs(a[1] - b[1]), Math.abs(a[2] - b[2]));
}

function findMainPane(node) {
  if (!node || typeof node !== "object") return null;
  if (node.id === "main" && node.content?.pane) return node.content.pane;
  if (Array.isArray(node.children)) {
    for (const child of node.children) {
      const found = findMainPane(child);
      if (found) return found;
    }
  }
  return null;
}

test("session-sidebar layout locks Menlo 14pt typography, 303px sidebar width, and grid metrics", () => {
  const layout = JSON.parse(fs.readFileSync(LAYOUT_PATH, "utf8"));
  assert.equal(layout.ui_font, ".SystemUIFont");
  assert.equal(layout.font, "Menlo");
  assert.equal(layout.font_size, 14);
  assert.equal(layout.font_weight, 400);
  assert.equal(layout.terminal_line_height, 1);
  assert.deepEqual(layout.terminal_padding, [16, 10]);
  assert.equal(layout.terminal_opacity, 1);

  const sidebar = layout.children.find((child) => child.id === "sidebar");
  assert.equal(sidebar?.size?.px, 303);

  const pane = findMainPane(layout);
  assert.ok(pane, "expected main pane config in session-sidebar layout");
  assert.equal(pane.veil, 0.15);
  assert.equal(pane.header?.height, 34);
});

test("rex-dark and rex-light themes stay within <= 3/255 of Rex merino palettes with >= 15:1 contrast", () => {
  const dark = JSON.parse(fs.readFileSync(REX_DARK_PATH, "utf8"));
  const light = JSON.parse(fs.readFileSync(REX_LIGHT_PATH, "utf8"));

  // Rex merino-dark source tokens: bg #0d1117, fg #e6edf3, cursor #2f81f7
  assert.ok(maxChannelDelta(dark.background, "#0d1117") <= 3, `rex-dark bg ${dark.background} drifted from #0d1117`);
  assert.equal(dark.foreground.toLowerCase(), "#e6edf3");
  assert.equal(dark.cursor.toLowerCase(), "#2f81f7");
  assert.ok(wcagContrast(dark.foreground, dark.background) >= 15, "rex-dark primary contrast must stay >= 15:1");
  assert.equal(dark.ansi.length, 16);

  // Rex merino-light source tokens: bg #ffffff, fg #1f2328, cursor #0969da
  assert.equal(light.background.toLowerCase(), "#ffffff");
  assert.equal(light.foreground.toLowerCase(), "#1f2328");
  assert.equal(light.cursor.toLowerCase(), "#0969da");
  assert.ok(wcagContrast(light.foreground, light.background) >= 15, "rex-light primary contrast must stay >= 15:1");
  assert.equal(light.ansi.length, 16);
});

test("install_herdr.sh disables macOS font smoothing strictly per-app for dev.herdr.app", () => {
  const script = fs.readFileSync(INSTALLER_PATH, "utf8");
  assert.match(
    script,
    /defaults\s+write\s+dev\.herdr\.app\s+AppleFontSmoothing\s+-int\s+0/,
    "installer must disable GPUI CoreText glyph dilation for dev.herdr.app",
  );
  assert.doesNotMatch(
    script,
    /defaults\s+write\s+(-g|NSGlobalDomain)\b/,
    "installer must never mutate global macOS defaults",
  );
});

test("pane_header keeps Rex-matched title size and focused/unfocused contrast split", () => {
  const source = fs.readFileSync(PANE_HEADER_PATH, "utf8");
  assert.match(source, /\.text_size\(12\.5\)/);
  assert.match(source, /text_color\(p\.focused \? t\.foreground : t\.muted\)/);
});
