// 40px Rex-matched macOS window-drag titlebar aligned level with traffic lights:
// Left: Fold sidebar button right next to traffic lights.
// Right: View & filter, Activity view circular pill toggle (right-click: Status filter), Inbox bell.

import { div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { window } from "herdr";
import { toggleActivityMode } from "../lib/state.js";
import { SIDEBAR_GRID } from "../lib/sidebar_grid.js";
import { buildViewModel } from "../lib/view_model.js";
import {
  collectSnapshot,
  openInboxPopover,
  openStatusFilterMenu,
  openTopbarMenu,
  openViewMenu,
  readQuery,
  readState,
  requestBodyRefresh,
  updateState,
} from "./actions.js";
import { glassPalette, ownIcon } from "./icons.js";
import { sidebarMode, toggleSidebar } from "./sidebar_layout.js";

function iconButton(t, g, id, iconEl, label, { active = false, pill = false, onClick, onRightClick = null }) {
  let el = h_flex()
    .id(id)
    .relative()
    .size(30)
    .flex_none()
    .items_center()
    .justify_center()
    .rounded(pill ? 15 : 8)
    .text_color(active ? g.tabTextStrong : g.chromeIcon)
    .when(active, (b) => b.bg(g.pillActive))
    .when(!active, (b) => b.hover((s) => s.bg(g.hover).text_color(t.foreground)))
    .when(active, (b) => b.hover((s) => s.bg(g.dark ? "#ffffff24" : "#00000016")))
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
  const toggleBtn = iconButton(t, g, "ss-sidebar-toggle", ownIcon("sidebar-left", 20), foldLabel, {
    onClick: toggleSidebar,
    onRightClick: () => openTopbarMenu(),
  });

  if (narrow) {
    const rail = h_flex().size_full().justify_center();
    return hasLights && window()?.titlebar === "none"
      ? rail
      : rail.items_center().child(toggleBtn);
  }

  const state = readState();
  const snap = collectSnapshot();
  const vm = buildViewModel(snap, state, readQuery());
  const attentionCount = vm.attentionTabs.length;

  const filterBtn = state.showFilterBtn
    ? iconButton(t, g, "ss-btn-view", ownIcon("filter", 20), "View & filter (right-click: Customize toolbar)", {
        onClick: () => openViewMenu(),
        onRightClick: () => openTopbarMenu(),
      })
    : null;

  const activityBtn = state.showActivityBtn
    ? iconButton(t, g, "ss-btn-activity", ownIcon(state.activity ? "eye-fill" : "eye", 20), "Activity view (⌘. · right-click: Layout & status filter)", {
        active: state.activity,
        pill: true,
        onClick: (_e, cx) => {
          updateState((s) => toggleActivityMode(s));
          requestBodyRefresh();
          cx.notify();
        },
        onRightClick: () => openStatusFilterMenu(),
      }).when(attentionCount > 0 && !state.activity, (el) =>
        el.child(
          div()
            .absolute()
            .top(5)
            .right(4)
            .size(7.5)
            .rounded_full()
            .border(1.5)
            .border_color(g.dotRing)
            .bg(g.eyeDot)
        )
      )
    : null;

  const inboxBtn = state.showInboxBtn
    ? iconButton(
        t,
        g,
        "ss-btn-inbox",
        ownIcon("bell", 20),
        attentionCount > 0 ? `Inbox · ${attentionCount} need attention` : "Inbox (right-click: Customize toolbar)",
        {
          onClick: () => openInboxPopover(),
          onRightClick: () => openTopbarMenu(),
        }
      ).when(attentionCount > 0, (el) =>
        el.child(
          h_flex()
            .absolute()
            .top(0)
            .right(-1)
            .min_w(15)
            .h(15)
            .px(3.5)
            .rounded_full()
            .border(1.5)
            .border_color(g.dotRing)
            .bg(t.blocked)
            .items_center()
            .justify_center()
            .text_size(9.5)
            .font_semibold()
            .text_color("#ffffff")
            .child(String(attentionCount > 99 ? "99+" : attentionCount))
        )
      )
    : null;

  return h_flex()
    .size_full()
    .pr(SIDEBAR_GRID.outerX)
    .pl(hasLights ? SIDEBAR_GRID.topbarLightsLeft : SIDEBAR_GRID.outerX)
    .gap(3)
    .items_center()
    .on_mouse_down("right", (_e, cx) => {
      cx.stop_propagation();
      openTopbarMenu();
    })
    .child(toggleBtn)
    .child(div().flex_1())
    .when(Boolean(filterBtn), (el) => el.child(filterBtn))
    .when(Boolean(activityBtn), (el) => el.child(activityBtn))
    .when(Boolean(inboxBtn), (el) => el.child(inboxBtn));
}
