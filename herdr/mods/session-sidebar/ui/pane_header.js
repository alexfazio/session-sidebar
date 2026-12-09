// Apple-native Rex-style pane header (`part: "pane"`):
// Keeps Herdr's program_background ink adaptation, program icon, title, shortened path/branch,
// zoomed pill, and pane focus click while omitting the "Needs you" status badge so the
// split-right, split-down, zoom/unzoom, and close SF-Symbol buttons stay cleanly visible like Rex.

import { div, image, svg } from "gpui-kit";
import { h_flex } from "gpui-base";
import { home, panes, props, run, settings, shared } from "herdr";
import { getBrowserPaneMeta } from "../lib/browser_cdp.js";
import { BROWSER_MOD_NAME, recordPaneWidth } from "../lib/browser_split.js";
import { shortCwd } from "../lib/model.js";
import { closeTabWithConfirm, collectSnapshot } from "./actions.js";
import { BROWSER_META_SHARED_KEY } from "./browser_pane.js";
import { ownIcon } from "./icons.js";

function programIcon(program, size, color) {
  if (!program?.icon) return null;
  return program.tint
    ? svg(program.icon).size(size).flex_none().text_color(color)
    : image(program.icon).w(size).h(size).flex_none();
}

function programInk(baseTheme, background) {
  const rgb = [1, 3, 5].map((i) => parseInt(background.slice(i, i + 2), 16));
  const linear = (channel) => {
    const srgb = channel / 255;
    return srgb <= 0.04045 ? srgb / 12.92 : ((srgb + 0.055) / 1.055) ** 2.4;
  };
  const light = 0.2126 * linear(rgb[0]) + 0.7152 * linear(rgb[1]) + 0.0722 * linear(rgb[2]);
  const black = (light + 0.05) / 0.05;
  const white = 1.05 / (light + 0.05);
  const ink = black >= white ? 0 : 255;
  const mix = (weight) => "#" + rgb.map((channel) =>
    Math.round(channel + (ink - channel) * weight).toString(16).padStart(2, "0")
  ).join("");
  const foreground = mix(1);
  return {
    ...baseTheme,
    foreground,
    muted: foreground,
    dim: mix(0.72),
    hover: mix(0.12),
    accent: foreground,
  };
}

function actionButton(t, id, glyph, iconSize, label, command, args, onClick = null) {
  return h_flex()
    .id(id)
    .size(22)
    .flex_none()
    .items_center()
    .justify_center()
    .rounded(5)
    .text_color(t.dim)
    .opacity(0.74)
    .hover((s) => s.bg(t.hover).text_color(t.foreground).opacity(1))
    .cursor_pointer()
    .tooltip(label)
    .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
    .on_click((_e, cx) => {
      cx.stop_propagation();
      if (onClick) onClick();
      else run(command, args);
    })
    .child(ownIcon(glyph, iconSize));
}

export function renderPaneHeader(baseTheme) {
  const pane = props()?.pane;
  const all = panes();
  const p = all.find((item) => item.pane === pane);
  if (!p) return div();

  const isBrowserPane = p.mod === BROWSER_MOD_NAME && !p.terminal;
  const sharedMeta = isBrowserPane ? shared(BROWSER_META_SHARED_KEY)?.[pane] : null;
  const browserMeta = isBrowserPane ? (sharedMeta ?? getBrowserPaneMeta(pane)) : null;
  const background = p.program_background;
  const t = background ? programInk(baseTheme, background) : baseTheme;
  const title = p.title && p.title !== p.terminal && !/^t\d+$/.test(p.title) ? p.title : null;
  const name = isBrowserPane
    ? (p.name || browserMeta?.title || "Browser")
    : (p.name || ((p.program?.agent || p.program?.shell) && p.program.name) || title || p.program?.name || "terminal");
  const pic = isBrowserPane
    ? ownIcon("globe", 14).flex_none().text_color(p.focused ? t.foreground : t.dim)
    : programIcon(p.program, 14, p.focused ? t.foreground : t.dim);
  const folder = shortCwd(p.cwd, home() ?? "");
  const location = isBrowserPane
    ? [browserMeta?.host, browserMeta?.machine].filter(Boolean).join(" · ")
    : (p.branch ? (folder ? `${folder} · ${p.branch}` : p.branch) : folder);

  return h_flex()
    .id(`pane-head-${pane}`)
    .size_full()
    .pl(14)
    .pr(5)
    .gap(8)
    .items_center()
    .on_size_change(({ width }) => {
      const zoom = settings()?.zoom || 1;
      recordPaneWidth(pane, width / zoom);
    })
    .when(!background, (el) => el.bg(t.background))
    .text_size(12.5)
    .on_click(() => run("pane.focus", { pane }))
    .when(Boolean(pic), (el) => el.child(div().flex_none().opacity(p.focused || background ? 1 : 0.6).child(pic)))
    .child(div().flex_none().truncate().max_w(260).font_medium().text_color(p.focused ? t.foreground : t.muted).child(name))
    .when(p.zoomed, (el) =>
      el.child(
        h_flex()
          .id(`ph-zoomed-${pane}`)
          .flex_none()
          .h(20)
          .px(7)
          .gap(5)
          .items_center()
          .rounded(6)
          .bg(t.accent + "24")
          .text_size(11)
          .font_medium()
          .text_color(t.accent)
          .cursor_pointer()
          .hover((s) => s.bg(t.accent + "38"))
          .tooltip("Show all panes")
          .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
          .on_click((_e, cx) => {
            cx.stop_propagation();
            run("pane.zoom", { pane });
          })
          .child(ownIcon("unzoom", 12))
          .child(`Zoomed · ${all.filter((o) => o.tab === p.tab).length} panes`)
      )
    )
    .child(div().flex_1().min_w(0).truncate().text_color(t.dim).child(location))
    .child(
      h_flex()
        .gap(6)
        .flex_none()
        .items_center()
        .child(actionButton(t, `ph-r-${pane}`, "split-right", 14.5, "Split right", "pane.split", { direction: "right", pane }))
        .child(actionButton(t, `ph-d-${pane}`, "split-down", 14.5, "Split down", "pane.split", { direction: "down", pane }))
        .child(actionButton(t, `ph-z-${pane}`, p.zoomed ? "unzoom" : "zoom", 13.5, p.zoomed ? "Restore panes" : "Zoom pane", "pane.zoom", { pane }))
        .child(actionButton(t, `ph-x-${pane}`, "xmark", 12.5, "Close pane", "pane.close", { pane }, () => {
          const tabPanes = all.filter((o) => o.tab === p.tab);
          if (tabPanes.length <= 1) {
            const tabObj = collectSnapshot().tabsById.get(p.tab);
            if (tabObj) {
              closeTabWithConfirm(tabObj);
              return;
            }
          }
          run("pane.close", { pane });
        }))
    );
}
