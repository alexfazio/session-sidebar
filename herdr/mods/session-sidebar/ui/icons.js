// Native Herdr icons, Rex-style gradient squircle app icon tiles, glass palette, status marks, and search highlights.

import { Background, PathBuilder, div, image, svg } from "gpui-kit";
import { h_flex } from "gpui-base";
import { layoutOptions } from "herdr";
import { DEFAULT_COLOR, EMOJI_RE, PALETTE } from "../lib/model.js";
import { splitHighlightSegments } from "../lib/view_model.js";

const STRONG_BY_TOKEN = Object.fromEntries(PALETTE.map(([token, _label, strong]) => [token, strong]));

// Rex-matched macOS gradient squircle tiles for core agents and shells.
const TILE_OVERRIDES = {
  omp: { from: "#f242d8", to: "#726cff", angle: 135, color: "#ffffff", border: "#ffffff38" },
  pi: { from: "#f242d8", to: "#726cff", angle: 135, color: "#ffffff", border: "#ffffff38" },
  antigravity: { from: "#ffffff", to: "#dce3ee", angle: 150, color: "#151922", border: "#ffffff50" },
  claude: { from: "#3e2c24", to: "#221814", angle: 150, color: "#e07f5c", border: "#e07f5c45" },
  codex: { from: "#ffffff", to: "#dfe5f0", angle: 150, color: "#141820", border: "#ffffff44" },
  cursor: { from: "#353d4a", to: "#1b2029", angle: 150, color: "#f0f4f8", border: "#ffffff2c" },
  shell: { from: "#4b515a", to: "#242830", angle: 165, color: "#66c884", border: "#ffffff28" },
};

const SQUIRCLE_CACHE = new Map();
const RECT_PATH_CACHE = new Map();

function rectPath(w, h) {
  const key = `${w}x${h}`;
  let cached = RECT_PATH_CACHE.get(key);
  if (cached) return cached;
  cached = PathBuilder.fill()
    .move_to(0, 0)
    .line_to(w, 0)
    .line_to(w, h)
    .line_to(0, h)
    .close()
    .build();
  RECT_PATH_CACHE.set(key, cached);
  return cached;
}

// Smooth right-edge fade overlay matching Rex's text fade-out instead of abrupt "..." truncation.
export function fadeEdgeMask(bgHex, width = 20, height = 20) {
  if (typeof window === "undefined" || typeof window.paint_path !== "function") return null;
  const solid = typeof bgHex === "string" && /^#[0-9a-f]{6}$/i.test(bgHex) ? bgHex : null;
  if (!solid) return null;
  return window
    .paint_path(rectPath(width, height), Background.linear_gradient(90, solid + "00", solid))
    .absolute()
    .top(0)
    .right(0)
    .w(width)
    .h(height);
}

function squirclePath(w, h, r) {
  const key = `${w}x${h}r${r}`;
  let cached = SQUIRCLE_CACHE.get(key);
  if (cached) return cached;
  const rad = Math.min(r, w / 2, h / 2);
  const c = rad * (1 - 0.58);
  cached = PathBuilder.fill()
    .move_to(rad, 0)
    .line_to(w - rad, 0)
    .cubic_bezier_to(w, rad, w - c, 0, w, c)
    .line_to(w, h - rad)
    .cubic_bezier_to(w - rad, h, w, h - c, w - c, h)
    .line_to(rad, h)
    .cubic_bezier_to(0, h - rad, c, h, 0, h - c)
    .line_to(0, rad)
    .cubic_bezier_to(rad, 0, 0, c, c, 0)
    .close()
    .build();
  SQUIRCLE_CACHE.set(key, cached);
  return cached;
}

function parseHexBytes(hex) {
  if (typeof hex !== "string" || !/^#[0-9a-f]{6}/i.test(hex)) return null;
  return [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16));
}

function toHex(r, g, b) {
  const clamp = (v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, "0");
  return `#${clamp(r)}${clamp(g)}${clamp(b)}`;
}

function mixHex(a, b, t) {
  const pa = parseHexBytes(a);
  const pb = parseHexBytes(b);
  if (!pa || !pb) return a;
  return toHex(
    pa[0] + (pb[0] - pa[0]) * t,
    pa[1] + (pb[1] - pa[1]) * t,
    pa[2] + (pb[2] - pa[2]) * t
  );
}

function parseHexRgb(hex) {
  const bytes = parseHexBytes(hex);
  return bytes ? bytes.map((v) => v / 255) : null;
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

// Translucent Rex-matched Apple vibrancy surface tokens for both Rex Dark and Rex Light themes.
export function glassPalette(t) {
  const dark = isDarkTheme(t);
  if (dark) {
    return {
      dark: true,
      rowBg: "#15191a",
      rowHoverBg: "#202425",
      rowActiveBg: "#171a1c",
      hover: "#ffffff0b",
      selected: "#232728",
      selectedBorder: "#ffffff19",
      tabGlassBg: "#171a1c",
      spaceCardBg: "#1f2324",
      spaceCardInsetBg: "#171b1c",
      spaceCardDotRing: "#1f2324",
      spaceCardRowText: "#b2b8c0",
      spaceCardRowSub: "#878e98",
      spaceCardActiveBg: "#171a1c",
      spaceCardRimNwPeak: "#dceeff28",
      spaceCardRimSePeak: "#ffffff24",
      spaceCardRimTop: "#dceeff1f",
      spaceCardRimBottom: "#ffffff1e",
      spaceCardRimEdge: "#e8f2ff20",
      spaceCardRimSide: "#ffffff18",
      glassRimNwPeak: "#dceeff1b",
      glassRimSePeak: "#ffffff19",
      glassRimTop: "#dceeff14",
      glassRimBottom: "#ffffff14",
      glassRimEdge: "#e8f2ff15",
      glassRimSide: "#ffffff11",
      dragCardBg: "#181c1de8",
      dragCardFadeBg: "#171b1c",
      dragCardBorder: "#ffffff08",
      dragCardRimNwPeak: "#dceeff0b",
      dragCardRimSePeak: "#ffffff0a",
      dragCardRimTop: "#ffffff07",
      dragCardRimBottom: "#ffffff07",
      dragCardRimEdge: "#ffffff07",
      dragCardRimSide: "#ffffff08",
      dragCardShadowBg: "#00000048",
      dragCardShadowOpacity: 0.42,
      scrollbarThumb: "#9b9b9dd6",
      scrollbarThumbHover: "#b0b0b4ec",
      scrollbarThumbBorder: "#ffffff24",
      scrollbarTrackHover: "#ffffff0c",
      scrollbarTrackBorder: "#ffffff12",
      pillActive: "#ffffff1a",
      pillActiveBorder: "#00000000",
      circleBtnBg: "#202426",
      circleBtnBorder: "#ffffff17",
      circleBtnIcon: "#a3aab4",
      circleBtnHoverBg: "#292e31",
      circleBtnHoverBorder: "#ffffff24",
      circleBtnActiveBg: "#31373c",
      circleBtnActiveBorder: "#ffffff30",
      circleBtnActiveHoverBg: "#383f45",
      cardBg: "#ffffff0a",
      cardBorder: "#ffffff14",
      insetBg: "#202324",
      insetBorder: "#00000000",
      insetSelectedBg: "#131719",
      insetSelectedBorder: "#00000000",
      inputBg: "#24282a",
      inputBorder: "#00000000",
      inputFocusBg: "#2a2e30",
      hairline: "#ffffff12",
      tileBorder: "#ffffff26",
      stackBorder: "#ffffff3c",
      stackShellBg: "#525e72",
      dotRing: "#15191a",
      dotRingSelected: "#171a1c",
      eyeDot: "#56a8fe",
      chromeIcon: "#b5bcc7",
      hostText: "#b8bfc9",
      hostIcon: "#9da4af",
      sectionText: "#8f959f",
      tabText: "#c6ccd4",
      tabTextStrong: "#eff2f6",
      menuBg: "#25272b",
      menuText: "#f2f2f5",
      menuIcon: "#e5e5ea",
      menuHint: "#ffffff66",
      menuDivider: "#ffffff18",
      menuAccent: "#2176e8",
      pickerAccent: "#1a73e8",
      menuAccentText: "#ffffff",
      menuAccentHint: "#ffffffcc",
      menuInputBg: "#ffffff10",
      menuSectionText: "#ffffff72",
    };
  }
  return {
    dark: false,
    rowBg: "#f9f9fa",
    rowHoverBg: "#f0f0f2",
    rowActiveBg: "#ffffff",
    hover: "#00000008",
    selected: "#ffffff",
    selectedBorder: "#00000012",
    tabGlassBg: "#ffffff",
    spaceCardBg: "#efeff0",
    spaceCardInsetBg: "#e4e5e7",
    spaceCardDotRing: "#efeff0",
    spaceCardRowText: "#555a62",
    spaceCardRowSub: "#767b84",
    spaceCardActiveBg: "#f6f6f7",
    spaceCardRimNwPeak: "#ffffff",
    spaceCardRimSePeak: "#00000014",
    spaceCardRimTop: "#ffffff",
    spaceCardRimBottom: "#00000012",
    spaceCardRimEdge: "#0000000c",
    spaceCardRimSide: "#0000000b",
    glassRimNwPeak: "#ffffff",
    glassRimSePeak: "#00000014",
    glassRimTop: "#ffffff",
    glassRimBottom: "#00000012",
    glassRimEdge: "#0000000c",
    glassRimSide: "#0000000b",
    dragCardBg: "#ffffffec",
    dragCardFadeBg: "#fefeff",
    dragCardBorder: "#00000014",
    dragCardRimNwPeak: "#00000010",
    dragCardRimSePeak: "#00000018",
    dragCardRimTop: "#00000010",
    dragCardRimBottom: "#00000016",
    dragCardRimEdge: "#00000012",
    dragCardRimSide: "#00000014",
    dragCardShadowBg: "#0000001c",
    dragCardShadowOpacity: 0.28,
    scrollbarThumb: "#0000005c",
    scrollbarThumbHover: "#0000007c",
    scrollbarThumbBorder: "#ffffff40",
    scrollbarTrackHover: "#00000008",
    scrollbarTrackBorder: "#0000000d",
    pillActive: "#00000010",
    pillActiveBorder: "#00000000",
    circleBtnBg: "#ffffff",
    circleBtnBorder: "#00000018",
    circleBtnIcon: "#5a6069",
    circleBtnHoverBg: "#f2f3f5",
    circleBtnHoverBorder: "#00000022",
    circleBtnActiveBg: "#e6e8ec",
    circleBtnActiveBorder: "#00000028",
    circleBtnActiveHoverBg: "#dddfe5",
    cardBg: "#ffffffb8",
    cardBorder: "#00000010",
    insetBg: "#f0f0f2",
    insetBorder: "#00000000",
    insetSelectedBg: "#f3f3f5",
    insetSelectedBorder: "#00000000",
    inputBg: "#00000008",
    inputBorder: "#00000000",
    inputFocusBg: "#ffffff",
    hairline: "#0000000e",
    tileBorder: "#00000014",
    stackBorder: "#00000020",
    stackShellBg: "#9ca6b5",
    dotRing: "#f9f9fa",
    dotRingSelected: "#ffffff",
    eyeDot: "#007aff",
    chromeIcon: "#464a52",
    hostText: "#555961",
    hostIcon: "#71767f",
    sectionText: "#96999f",
    tabText: "#3b3f47",
    tabTextStrong: "#1c1f24",
    menuBg: "#f5f5f7",
    menuText: "#1d1d1f",
    menuIcon: "#2c2c2e",
    menuHint: "#00000068",
    menuDivider: "#00000014",
    menuAccent: "#2b8ffc",
    pickerAccent: "#0066f5",
    menuAccentText: "#ffffff",
    menuAccentHint: "#ffffffcc",
    menuInputBg: "#0000000b",
    menuSectionText: "#00000072",
  };
}

export function ownIcon(name, size) {
  return svg(`mods/session-sidebar/icons/${name}.svg`).size(size).flex_none();
}

export function appIcon(program, size, t) {
  if (!program?.icon) return ownIcon("terminal", size).text_color(t.muted);
  return program.tint
    ? svg(program.icon).size(size).flex_none().text_color(t.foreground)
    : image(program.icon).w(size).h(size).flex_none();
}

function resolveTileStyle(program, g) {
  const key = program?.key ?? "";
  const isShell = Boolean(program?.shell) || key === "shell" || key === "zsh" || key === "bash" || key === "fish";
  const override = TILE_OVERRIDES[key] ?? (isShell ? TILE_OVERRIDES.shell : null);
  if (override) {
    return {
      from: override.from,
      to: override.to,
      angle: override.angle,
      glyphColor: override.color,
      borderCol: override.border,
    };
  }
  const base = program?.tile ?? (g.dark ? "#383f4c" : "#dde2ea");
  const from = mixHex(base, "#ffffff", 0.16);
  const to = mixHex(base, "#000000", 0.18);
  return {
    from,
    to,
    angle: 145,
    glyphColor: program?.color ?? (luminance(base) > 0.45 ? "#151922" : "#ffffff"),
    borderCol: g.tileBorder,
  };
}

function resolveStackTone(program, g, depth) {
  const style = resolveTileStyle(program, g);
  const anchor = g.dark ? "#1b2029" : "#b8c0cc";
  const soften = depth === 0 ? 0.42 : 0.62;
  let bg = mixHex(style.from, anchor, soften);
  if (g.dark && luminance(bg) < 0.04) bg = mixHex(g.stackShellBg, anchor, depth === 0 ? 0.25 : 0.45);
  return bg;
}

// Rex-style landscape gradient squircle app icon tile (20x16) with optional stacked window layers
// for multi-pane tabs and a top-right corner status dot.
export function appTile(
  program,
  status,
  t,
  { width = 20, height = 16, radius = 5, showDot = true, dotRing = null, stackPrograms = [] } = {}
) {
  const g = glassPalette(t);
  const { from, to, angle, glyphColor, borderCol } = resolveTileStyle(program, g);
  const glyphSize = Math.round(height * 0.66);

  const glyphEl = program?.icon
    ? (program.tint
        ? svg(program.icon).size(glyphSize).flex_none().text_color(glyphColor)
        : image(program.icon).w(glyphSize).h(glyphSize).flex_none())
    : ownIcon("terminal", glyphSize).text_color(glyphColor);

  const dotColor = showDot && (status === "blocked" || status === "failed" || status === "done")
    ? statusColor(t, status)
    : null;

  const canPaintGradient = typeof window !== "undefined" && typeof window.paint_path === "function";

  let frontTile = h_flex()
    .relative()
    .w(width)
    .h(height)
    .flex_none()
    .rounded(radius)
    .shadow_xs()
    .items_center()
    .justify_center();

  if (canPaintGradient) {
    frontTile = frontTile.child(
      window
        .paint_path(squirclePath(width, height, radius), Background.linear_gradient(angle, from, to))
        .absolute()
        .top(0)
        .left(0)
        .w(width)
        .h(height)
    );
  } else {
    frontTile = frontTile.bg(from);
  }

  frontTile = frontTile
    .child(
      div()
        .absolute()
        .inset_0()
        .rounded(radius)
        .border_1()
        .border_color(borderCol)
    )
    .child(glyphEl);

  const stack = Array.isArray(stackPrograms) ? stackPrograms : [];
  const hasStack = stack.length > 0;
  const hasThird = stack.length >= 2;

  let root = div().relative().w(width).h(height).flex_none();

  if (hasThird) {
    root = root.child(
      div()
        .absolute()
        .top(-4)
        .left(3)
        .w(Math.max(8, width - 6))
        .h(5.5)
        .rounded_t(Math.max(2.5, radius - 2))
        .border_1()
        .border_color(g.stackBorder)
        .bg(resolveStackTone(stack[1], g, 1))
        .opacity(0.62)
    );
  }

  if (hasStack) {
    root = root.child(
      div()
        .absolute()
        .top(-2)
        .left(1.5)
        .w(Math.max(10, width - 3))
        .h(6.5)
        .rounded_t(Math.max(3, radius - 1))
        .border_1()
        .border_color(g.stackBorder)
        .bg(resolveStackTone(stack[0], g, 0))
        .opacity(0.84)
    );
  }

  root = root.child(frontTile.absolute().inset_0());

  return root.when(Boolean(dotColor), (el) =>
    el.child(
      div()
        .absolute()
        .top(-2)
        .right(-2)
        .size(7)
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

export function spaceMark(_t, space, fill) {
  const emoji = EMOJI_RE.exec(space.name ?? "")?.[0];
  if (lettersOn()) return letterMark(space.name, fill, 18, 10.5);
  if (emoji) {
    return h_flex()
      .w(15)
      .flex_none()
      .items_center()
      .justify_center()
      .child(div().text_size(13).child(emoji));
  }
  return null;
}

// Compact Apple-native status indicator for Activity section headers (aligned in fixed trailing column).
export function sectionStatusDot(t, status) {
  if (!status) return null;
  if (status === "working") {
    return ownIcon("spinner", 11).text_color(statusColor(t, "working")).spin(900);
  }
  return div().size(6.5).rounded_full().flex_none().bg(statusColor(t, status));
}

// Compact Apple-native status indicator for sidebar rows: fixed 14px slot aligned across every status.
export function statusMark(t, status, _compact = false) {
  const slot = h_flex().w(14).h(14).flex_none().items_center().justify_center();
  if (status === "working") {
    return slot.tooltip("Working").child(ownIcon("spinner", 11.5).text_color(statusColor(t, "working")).spin(900));
  }
  if (status === "blocked") {
    const col = statusColor(t, "blocked");
    return slot.rounded_full().bg(col + "28").tooltip("Needs you").child(div().size(6.5).rounded_full().bg(col));
  }
  if (status === "failed") {
    const col = statusColor(t, "failed");
    return slot.rounded_full().bg(col + "28").tooltip("Failed").child(div().size(6.5).rounded_full().bg(col));
  }
  if (status === "done") {
    return slot.tooltip("Done").child(div().size(6.5).rounded_full().bg(statusColor(t, "done")));
  }
  return slot.tooltip("Idle").child(div().size(6).rounded_full().bg(statusColor(t, "idle")).opacity(0.85));
}

// Explicit pill badge for Inbox and popover rows where horizontal space is plentiful.
export function statusBadgePill(t, status) {
  if (status === "blocked") {
    const col = statusColor(t, "blocked");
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
      .child("Needs you");
  }
  if (status === "failed") {
    const col = statusColor(t, "failed");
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

export function statusDot(t, status, { color = null } = {}) {
  const slot = h_flex().w(14).h(14).flex_none().items_center().justify_center();
  const col = color ?? statusColor(t, status);
  if (status === "working") {
    return slot.child(ownIcon("spinner", 12).text_color(col).spin(900));
  }
  return slot.child(div().size(7).rounded_full().bg(col));
}

export function statusColor(t, status) {
  const dark = isDarkTheme(t);
  if (status === "blocked") return t.blocked ?? (dark ? "#ff9f0a" : "#ff9500");
  if (status === "failed") return dark ? "#ff453a" : "#ff3b30";
  if (status === "working") return t.working ?? (dark ? "#ffd60a" : "#d49b00");
  if (status === "done") return t.done ?? (dark ? "#30d158" : "#28a745");
  return t.idle ?? (dark ? "#5c6169" : "#aeb3bc");
}

export function highlightedText(t, text, query, color, weight = false, { nowrap = false } = {}) {
  const applyWeight = (el) => (
    weight === "semibold"
      ? el.font_semibold()
      : weight
        ? el.font_medium()
        : el
  );
  const segs = splitHighlightSegments(text, query);
  if (segs.length === 1 && !segs[0].match) {
    return applyWeight(
      div()
        .when(!nowrap, (el) => el.min_w(0).truncate())
        .when(nowrap, (el) => el.flex_none().whitespace_nowrap())
        .text_color(color)
        .child(segs[0].text)
    );
  }
  return applyWeight(
    h_flex()
      .when(!nowrap, (el) => el.min_w(0).overflow_hidden())
      .when(nowrap, (el) => el.flex_none())
      .items_center()
      .text_color(color)
      .children(segs.map((seg) => (
        seg.match
          ? div().flex_none().px(1.5).rounded(4).bg((t.working ?? t.accent) + "42").whitespace_nowrap().child(seg.text)
          : nowrap
            ? div().flex_none().whitespace_nowrap().child(seg.text)
            : div().flex_initial().min_w(0).truncate().child(seg.text)
      )))
  );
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
