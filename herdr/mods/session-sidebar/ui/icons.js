// Native Herdr icons, Rex-style rounded colored app icon tiles, glass palette, status marks, and search highlights.

import { div, image, svg } from "gpui-kit";
import { h_flex } from "gpui-base";
import { layoutOptions } from "herdr";
import { DEFAULT_COLOR, EMOJI_RE, PALETTE } from "../lib/model.js";
import { splitHighlightSegments } from "../lib/view_model.js";

const STRONG_BY_TOKEN = Object.fromEntries(PALETTE.map(([token, _label, strong]) => [token, strong]));

// Vibrant macOS-style tile overrides for core agents/tools whose built-in Herdr tile is neutral dark grey.
const TILE_OVERRIDES = {
  omp: { tile: "#b445f2", color: "#ffffff", border: "#ffffff30" },
  pi: { tile: "#a944ec", color: "#ffffff", border: "#ffffff30" },
  antigravity: { tile: "#eff2f7", color: "#151922", border: "#ffffff44" },
  claude: { tile: "#2c201b", color: "#d97757", border: "#d9775742" },
  codex: { tile: "#ffffff", color: "#141820", border: "#ffffff38" },
  cursor: { tile: "#1d222c", color: "#f0f4f8", border: "#ffffff26" },
  shell: { tile: "#262d38", color: "#dce3ec", border: "#ffffff1e" },
};

function parseHexRgb(hex) {
  if (typeof hex !== "string" || !/^#[0-9a-f]{6}/i.test(hex)) return null;
  return [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255);
}

function luminance(hex) {
  const rgb = parseHexRgb(hex);
  if (!rgb) return 0;
  const [r, g, b] = rgb.map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

export function isDarkTheme(t) {
  return luminance(t?.background ?? "#0d1117") < 0.35;
}

// Translucent Apple-native vibrancy surface tokens that adapt cleanly to both dark and light themes.
export function glassPalette(t) {
  const dark = isDarkTheme(t);
  if (dark) {
    return {
      dark: true,
      hover: "#ffffff0f",
      selected: "#ffffff1a",
      selectedBorder: "#ffffff1e",
      pillActive: "#ffffff22",
      pillActiveBorder: "#ffffff28",
      cardBg: "#ffffff0b",
      cardBorder: "#ffffff14",
      insetBg: "#ffffff0c",
      insetBorder: "#ffffff14",
      inputBg: "#ffffff0b",
      inputBorder: "#ffffff14",
      inputFocusBg: "#ffffff12",
      hairline: "#ffffff12",
      tileBorder: "#ffffff22",
      dotRing: "#131820",
    };
  }
  return {
    dark: false,
    hover: "#0000000b",
    selected: "#00000012",
    selectedBorder: "#00000016",
    pillActive: "#00000018",
    pillActiveBorder: "#0000001c",
    cardBg: "#00000008",
    cardBorder: "#00000012",
    insetBg: "#00000009",
    insetBorder: "#00000012",
    inputBg: "#00000008",
    inputBorder: "#00000012",
    inputFocusBg: "#ffffffd8",
    hairline: "#00000012",
    tileBorder: "#00000018",
    dotRing: "#f2f3f5",
  };
}

export function chromeIcon(name, size) {
  return svg(`mods/workspace-chrome/${name}.svg`).size(size).flex_none();
}

export function ownIcon(name, size) {
  return svg(`mods/session-sidebar/icons/${name}.svg`).size(size).flex_none();
}

export function appIcon(program, size, t) {
  if (!program?.icon) return chromeIcon("terminal", size).text_color(t.muted);
  return program.tint
    ? svg(program.icon).size(size).flex_none().text_color(t.foreground)
    : image(program.icon).w(size).h(size).flex_none();
}

// Rex-style rounded-square colored app icon tile with optional corner status badge.
export function appTile(program, status, t, { size = 22, radius = 6, showDot = true, dotRing = null } = {}) {
  const g = glassPalette(t);
  const key = program?.key ?? "";
  const override = TILE_OVERRIDES[key] ?? null;
  const tileBg = override?.tile ?? program?.tile ?? (g.dark ? "#262c36" : "#dde2ea");
  const glyphColor = override?.color ?? program?.color ?? "#ffffff";
  const borderCol = override?.border ?? g.tileBorder;
  const glyphSize = Math.round(size * 0.6);

  const glyphEl = program?.icon
    ? (program.tint
        ? svg(program.icon).size(glyphSize).flex_none().text_color(glyphColor)
        : image(program.icon).w(glyphSize).h(glyphSize).flex_none())
    : chromeIcon("terminal", glyphSize).text_color(glyphColor);

  const dotColor = showDot
    ? (status === "blocked"
        ? t.blocked
        : status === "failed"
          ? (t.ansi1 ?? t.blocked)
          : status === "done"
            ? t.done
            : null)
    : null;

  return h_flex()
    .relative()
    .size(size)
    .flex_none()
    .rounded(radius)
    .border_1()
    .border_color(borderCol)
    .bg(tileBg)
    .items_center()
    .justify_center()
    .child(glyphEl)
    .when(Boolean(dotColor), (el) =>
      el.child(
        div()
          .absolute()
          .top(-2)
          .right(-2)
          .size(8)
          .rounded_full()
          .border(1.5)
          .border_color(dotRing ?? g.dotRing)
          .bg(dotColor)
      )
    );
}

export function lettersOn() {
  return layoutOptions().space_marks === "letter";
}

export function colorFill(t, token) {
  if (typeof token === "string" && /^#[0-9a-f]{6}$/i.test(token)) return token;
  return t[token ?? DEFAULT_COLOR] ?? t[DEFAULT_COLOR];
}

export function markFill(t, token) {
  return (lettersOn() && STRONG_BY_TOKEN[token ?? DEFAULT_COLOR]) || colorFill(t, token);
}

export function letterMark(name, fill, size = 18, textSize = 10.5) {
  const isCustomHex = typeof fill === "string" && /^#[0-9a-f]{6}$/i.test(fill);
  const darkText = isCustomHex && !Object.values(STRONG_BY_TOKEN).includes(fill) && luminance(fill) > 0.18;
  const glyph = EMOJI_RE.exec(name ?? "")?.[0] ?? ([...(name ?? "")][0]?.toUpperCase() ?? "?");
  return h_flex()
    .size(size)
    .flex_none()
    .rounded(5)
    .bg(fill)
    .items_center()
    .justify_center()
    .text_size(textSize)
    .font_bold()
    .text_color(darkText ? "#1b1b1b" : "#ffffff")
    .child(glyph);
}

export function spaceMark(t, space, fill) {
  const emoji = EMOJI_RE.exec(space.name ?? "")?.[0];
  if (lettersOn()) return letterMark(space.name, fill, 18, 10.5);
  return h_flex()
    .w(14)
    .flex_none()
    .items_center()
    .justify_center()
    .child(emoji ? div().text_size(13).child(emoji) : div().size(8).rounded_full().bg(fill));
}

// Rex-style subtle 6px colored dot beside Activity section titles (e.g. "Needs you •").
export function sectionStatusDot(t, status) {
  if (!status || status === "idle") return null;
  const color = statusColor(t, status);
  return div().size(6).rounded_full().flex_none().bg(color);
}

// Compact Apple-native status indicator for sidebar rows: crisp halos/spinner without crushing titles.
export function statusMark(t, status, compact = false) {
  if (status === "working") {
    return h_flex()
      .w(14)
      .flex_none()
      .items_center()
      .justify_center()
      .child(chromeIcon("spinner", 12).text_color(t.working).spin(900));
  }
  if (status === "blocked") {
    return h_flex()
      .size(14)
      .flex_none()
      .rounded_full()
      .bg(t.blocked + "28")
      .items_center()
      .justify_center()
      .tooltip("Needs you")
      .child(div().size(7).rounded_full().bg(t.blocked));
  }
  if (status === "failed") {
    const col = t.ansi1 ?? t.blocked;
    return h_flex()
      .size(14)
      .flex_none()
      .rounded_full()
      .bg(col + "28")
      .items_center()
      .justify_center()
      .tooltip("Failed")
      .child(div().size(7).rounded_full().bg(col));
  }
  if (status === "done") {
    return h_flex()
      .w(14)
      .flex_none()
      .items_center()
      .justify_center()
      .tooltip("Done")
      .child(div().size(6.5).rounded_full().bg(t.done));
  }
  if (compact) return div().flex_none();
  return div().flex_none();
}

// Explicit pill badge for Inbox and popover rows where horizontal space is plentiful.
export function statusBadgePill(t, status) {
  if (status === "blocked") {
    return h_flex()
      .h(18)
      .px(7)
      .flex_none()
      .items_center()
      .justify_center()
      .rounded_full()
      .bg(t.blocked + "24")
      .text_color(t.blocked)
      .text_size(10.5)
      .font_semibold()
      .child("Needs you");
  }
  if (status === "failed") {
    const col = t.ansi1 ?? t.blocked;
    return h_flex()
      .h(18)
      .px(7)
      .flex_none()
      .items_center()
      .justify_center()
      .rounded_full()
      .bg(col + "24")
      .text_color(col)
      .text_size(10.5)
      .font_semibold()
      .child("Failed");
  }
  return statusMark(t, status, false);
}

export function statusDot(t, status) {
  const slot = h_flex().w(14).flex_none().items_center().justify_center();
  if (status === "working") {
    return slot.child(chromeIcon("spinner", 12).text_color(t.working).spin(900));
  }
  const dot = div().size(7).rounded_full();
  if (status === "blocked") return slot.child(dot.bg(t.blocked));
  if (status === "failed") return slot.child(dot.bg(t.ansi1 ?? t.blocked));
  if (status === "done") return slot.child(dot.bg(t.done));
  return slot.child(dot.border(1.5).border_color(t.idle ?? t.dim));
}

export function statusColor(t, status) {
  if (status === "blocked") return t.blocked;
  if (status === "failed") return t.ansi1 ?? t.blocked;
  if (status === "working") return t.working;
  if (status === "done") return t.done;
  return t.muted;
}

export function highlightedText(t, text, query, color, bold = false) {
  const segs = splitHighlightSegments(text, query);
  if (segs.length === 1 && !segs[0].match) {
    return div()
      .min_w(0)
      .truncate()
      .text_color(color)
      .when(bold, (el) => el.font_medium())
      .child(segs[0].text);
  }
  return h_flex()
    .min_w(0)
    .overflow_hidden()
    .items_center()
    .text_color(color)
    .when(bold, (el) => el.font_medium())
    .children(segs.map((seg) => (
      seg.match
        ? div().flex_none().px(1.5).rounded(4).bg((t.working ?? t.accent) + "42").child(seg.text)
        : div().flex_initial().min_w(0).truncate().child(seg.text)
    )));
}

export function formatShortcut(keysText, mac) {
  const labels = mac
    ? { control: "⌃", alt: "⌥", shift: "⇧", platform: "⌘", function: "Fn" }
    : { control: "Ctrl", alt: "Alt", shift: "⇧", platform: "Super", function: "Fn" };
  const modifier = new Map([
    ["ctrl", "control"], ["alt", "alt"], ["shift", "shift"], ["fn", "function"],
    ["cmd", "platform"], ["super", "platform"], ["win", "platform"],
    ["secondary", mac ? "platform" : "control"],
  ]);
  const keyLabels = new Map([...Object.entries(labels), ["escape", "Esc"], ["pageup", "Page Up"], ["pagedown", "Page Down"]]);
  const lowerAscii = (text) => text.replace(/[A-Z]/g, (letter) => letter.toLowerCase());

  return (keysText ?? "").split(/\p{White_Space}+/u).filter(Boolean).map((stroke) => {
    const parts = stroke.split("-");
    const held = new Set();
    let key;
    for (let i = 0; i < parts.length; i++) {
      const part = parts[i];
      const lower = lowerAscii(part);
      const mod = modifier.get(lower);
      if (mod) {
        held.add(mod);
      } else if (i === parts.length - 1) {
        if (/^[A-Z]$/.test(part)) held.add("shift");
        key = lower;
      } else if (parts[i + 1] === "" && stroke.endsWith("-")) {
        key = "-";
        break;
      } else if (parts[i + 1]?.length > 1 && parts[i + 1].startsWith(">")) {
        key = part;
        i++;
      } else {
        return stroke;
      }
    }
    if (key === undefined) {
      key = ["shift", "control", "alt", "platform", "function"].find((mod) => held.has(mod));
      if (key === undefined) return stroke;
      held.delete(key);
    }
    const first = [...key][0] ?? "";
    const label = keyLabels.get(key) ?? first.toUpperCase() + key.slice(first.length);
    return [...Object.keys(labels).filter((mod) => held.has(mod)).map((mod) => labels[mod]), label].join(mac ? "" : " ");
  }).join(", ");
}
