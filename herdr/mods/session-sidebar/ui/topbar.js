// 46px Rex-inspired macOS window-drag titlebar beside traffic lights:
// Left: Fold sidebar button right next to traffic lights.
// Right: View & filter funnel, Activity view circular pill toggle (right-click: Status filter), Inbox bell.

import { div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { window } from "herdr";
import { toggleActivityMode } from "../lib/state.js";
import { buildViewModel } from "../lib/view_model.js";
import {
  collectSnapshot,
  openInboxPopover,
  openStatusFilterMenu,
  openViewMenu,
  readQuery,
  readState,
  updateState,
} from "./actions.js";
import { chromeIcon, glassPalette, ownIcon } from "./icons.js";
import { sidebarMode, toggleSidebar } from "./sidebar_layout.js";

function iconButton(t, g, id, iconEl, label, { active = false, pill = false, onClick, onRightClick = null }) {
  let el = h_flex()
    .id(id)
    .relative()
    .size(28)
    .flex_none()
    .items_center()
    .justify_center()
    .rounded(pill ? 14 : 8)
    .text_color(active ? t.foreground : t.muted)
    .when(active, (b) => b.bg(g.pillActive).border_1().border_color(g.pillActiveBorder))
    .when(!active, (b) => b.hover((s) => s.bg(g.hover).text_color(t.foreground)))
    .when(active, (b) => b.hover((s) => s.bg(g.selected)))
    .cursor_pointer()
    .tooltip(label)
    .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
    .on_click(onClick)
    .child(iconEl);

  if (onRightClick) {
    el = el.on_mouse_down("right", (e, cx) => {
      cx.stop_propagation();
      onRightClick(e, cx);
    });
  }
  return el;
}

export function renderTopbar(t, narrow, mac) {
  const g = glassPalette(t);
  const hasLights = mac && !window()?.fullscreen;
  const foldLabel = narrow ? "Expand sidebar" : sidebarMode() === "hide" ? "Hide sidebar" : "Fold sidebar";
  const toggleBtn = iconButton(t, g, "ss-sidebar-toggle", chromeIcon("sidebar", 16), foldLabel, {
    onClick: toggleSidebar,
  });

  if (narrow) {
    const rail = h_flex().size_full().justify_center();
    return hasLights && window()?.titlebar === "none"
      ? rail
      : rail.pt(10).items_center().child(toggleBtn);
  }

  const state = readState();
  const snap = collectSnapshot();
  const vm = buildViewModel(snap, state, readQuery());
  const attentionCount = vm.attentionTabs.length;

  const filterBtn = iconButton(t, g, "ss-btn-view", ownIcon("filter", 15.5), "View & filter", {
    onClick: () => openViewMenu(),
  }).when(vm.nonDefaultView, (el) =>
    el.child(div().absolute().top(3).right(3).size(5.5).rounded_full().bg(t.accent))
  );

  const activityBtn = iconButton(t, g, "ss-btn-activity", ownIcon("eye", 16), "Activity view (right-click: Status filter)", {
    active: state.activity,
    pill: true,
    onClick: () => updateState((s) => toggleActivityMode(s)),
    onRightClick: () => openStatusFilterMenu(),
  }).when(attentionCount > 0 && !state.activity, (el) =>
    el.child(div().absolute().top(3).right(3).size(5.5).rounded_full().bg(t.blocked))
  );

  const inboxBtn = iconButton(
    t,
    g,
    "ss-btn-inbox",
    ownIcon("bell", 15.5),
    attentionCount > 0 ? `Inbox · ${attentionCount} need attention` : "Inbox",
    { onClick: () => openInboxPopover() }
  ).when(attentionCount > 0, (el) =>
    el.child(
      h_flex()
        .absolute()
        .top(1)
        .right(-1)
        .min_w(15)
        .h(15)
        .px(3.5)
        .rounded_full()
        .bg(t.blocked)
        .items_center()
        .justify_center()
        .text_size(9.5)
        .font_bold()
        .text_color("#ffffff")
        .child(String(attentionCount > 99 ? "99+" : attentionCount))
    )
  );

  return h_flex()
    .size_full()
    .pt(10)
    .pr(10)
    .pl(hasLights ? 80 : 10)
    .gap(4)
    .items_center()
    .child(toggleBtn)
    .child(div().flex_1())
    .child(filterBtn)
    .child(activityBtn)
    .child(inboxBtn);
}
