// Unified bottom sidebar footer: Machine switcher pill + inline Filter search pill + Settings button.

import { div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { run, spaces, updates } from "herdr";
import { LOCAL_HOST_LABEL } from "../lib/model.js";
import { openMachinesMenu } from "./actions.js";
import { glassPalette, ownIcon } from "./icons.js";
import { toggleSidebar } from "./sidebar_layout.js";

function footerIconBtn(t, g, id, glyph, label, onClick, iconSize = 17) {
  return h_flex()
    .id(id)
    .relative()
    .size(28)
    .flex_none()
    .items_center()
    .justify_center()
    .rounded(8)
    .text_color(g.hostIcon)
    .hover((s) => s.bg(g.hover).text_color(t.foreground))
    .cursor_pointer()
    .tooltip(label)
    .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
    .on_click(onClick)
    .child(ownIcon(glyph, iconSize));
}

export function renderFooterBar(t, { narrow = false, searchEl = null, sidebarWidth = 264 } = {}) {
  const g = glassPalette(t);
  const activeMachine = spaces().find((s) => s.active)?.machine ?? null;
  const label = activeMachine ?? LOCAL_HOST_LABEL;
  const hasUpdate = Boolean(updates()?.app?.ready);

  const settingsBtn = footerIconBtn(t, g, "ss-settings", "gear", "Settings", () => run("app.settings"), 17)
    .when(hasUpdate, (el) =>
      el.child(div().absolute().top(3).right(3).size(5.5).rounded_full().bg(t.accent))
    );

  if (narrow) {
    return h_flex()
      .h(36)
      .w_full()
      .flex_none()
      .px(4)
      .pb(2)
      .gap(2)
      .items_center()
      .justify_center()
      .child(footerIconBtn(t, g, "ss-rail-expand-foot", "sidebar-left", "Expand sidebar", toggleSidebar, 17).w(26))
      .child(settingsBtn.w(26));
  }

  // Fixed width derived only from sidebar width (never from the active machine name or focus)
  // so cycling tabs across machines never shifts the Filter pill or chevron horizontally.
  const machineWidth = Math.min(140, Math.max(108, Math.round((sidebarWidth ?? 264) - 156)));
  const machineGlyph = activeMachine ? "globe" : "laptop";
  const machineBtn = h_flex()
    .id("ss-footer-machines")
    .h(28)
    .w(machineWidth)
    .flex_none()
    .px(6)
    .gap(5)
    .items_center()
    .rounded(8)
    .text_size(12)
    .font_medium()
    .text_color(g.hostIcon)
    .hover((s) => s.bg(g.hover).text_color(t.foreground))
    .cursor_pointer()
    .tooltip(`Machine: ${label}`)
    .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
    .on_click(() => openMachinesMenu())
    .child(ownIcon(machineGlyph, 15.5).flex_none())
    .child(div().flex_1().min_w(0).truncate().child(label))
    .child(ownIcon("chevron-down", 10).flex_none().text_color(t.dim));

  return h_flex()
    .h(38)
    .w_full()
    .flex_none()
    .px(8)
    .pb(4)
    .gap(5)
    .items_center()
    .child(machineBtn)
    .when(Boolean(searchEl), (el) => el.child(searchEl))
    .when(!searchEl, (el) => el.child(div().flex_1()))
    .child(settingsBtn);
}
