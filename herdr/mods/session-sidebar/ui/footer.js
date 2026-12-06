// 36px macOS-styled sidebar footer: Machine switcher pill + Settings button.

import { div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { run, spaces, updates } from "herdr";
import { LOCAL_HOST_LABEL } from "../lib/model.js";
import { openMachinesMenu } from "./actions.js";
import { chromeIcon, glassPalette } from "./icons.js";
import { toggleSidebar } from "./sidebar_layout.js";

function footerIconBtn(t, g, id, glyph, label, onClick) {
  return h_flex()
    .id(id)
    .relative()
    .size(28)
    .flex_none()
    .items_center()
    .justify_center()
    .rounded(8)
    .text_color(t.muted)
    .hover((s) => s.bg(g.hover).text_color(t.foreground))
    .cursor_pointer()
    .tooltip(label)
    .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
    .on_click(onClick)
    .child(chromeIcon(glyph, 15.5));
}

export function renderFooter(t, narrow) {
  const g = glassPalette(t);
  const activeMachine = spaces().find((s) => s.active)?.machine ?? null;
  const label = activeMachine ?? LOCAL_HOST_LABEL;
  const hasUpdate = Boolean(updates()?.app?.ready);

  const settingsBtn = footerIconBtn(t, g, "ss-settings", "settings", "Settings", () => run("app.settings"))
    .when(hasUpdate, (el) =>
      el.child(div().absolute().top(3).right(3).size(5.5).rounded_full().bg(t.accent))
    );

  if (narrow) {
    return h_flex()
      .size_full()
      .px(4)
      .gap(2)
      .items_center()
      .justify_center()
      .border_t(1)
      .border_color(g.hairline)
      .child(footerIconBtn(t, g, "ss-rail-expand-foot", "sidebar", "Expand sidebar", toggleSidebar).w(26))
      .child(settingsBtn.w(26));
  }

  return h_flex()
    .size_full()
    .px(10)
    .items_center()
    .justify_between()
    .border_t(1)
    .border_color(g.hairline)
    .child(
      h_flex()
        .id("ss-footer-machines")
        .h(28)
        .min_w(0)
        .px(8)
        .gap(8)
        .items_center()
        .rounded(8)
        .text_size(12.5)
        .font_medium()
        .text_color(t.muted)
        .hover((s) => s.bg(g.hover).text_color(t.foreground))
        .cursor_pointer()
        .on_click(() => openMachinesMenu())
        .child(chromeIcon(activeMachine ? "server" : "monitor", 14.5))
        .child(div().min_w(0).truncate().child(label))
        .child(chromeIcon("chevron-down", 11.5).text_color(t.dim))
    )
    .child(settingsBtn);
}
