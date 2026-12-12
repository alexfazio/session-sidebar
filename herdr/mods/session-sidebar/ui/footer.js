// Unified bottom sidebar footer: Machine switcher pill (with anchored upward-unfolding
// drop-up menu) + inline Filter search pill + Settings button.

import { div } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { run, spaces, updates } from "herdr";
import { LOCAL_HOST_LABEL } from "../lib/model.js";
import { SIDEBAR_GRID } from "../lib/sidebar_grid.js";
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

export function machineTriggerWidth(sidebarWidth = 264) {
  // Fixed width derived only from sidebar width (never from the active machine name or focus)
  // so cycling tabs across machines never shifts the Filter pill or chevron horizontally.
  return Math.min(140, Math.max(108, Math.round((sidebarWidth ?? 264) - 156)));
}

export function renderFooterBar(t, {
  narrow = false,
  searchEl = null,
  sidebarWidth = 264,
  machinesOpen = false,
  onToggleMachines = null,
} = {}) {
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

  const machineWidth = machineTriggerWidth(sidebarWidth);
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
    .text_color(machinesOpen ? t.foreground : g.hostIcon)
    .when(machinesOpen, (el) => el.bg(g.pillActive))
    .when(!machinesOpen, (el) => el.hover((s) => s.bg(g.hover).text_color(t.foreground)))
    .cursor_pointer()
    .tooltip(`Machine: ${label}`)
    .on_mouse_down("left", (_e, cx) => {
      cx.stop_propagation();
      onToggleMachines?.(cx);
    })
    .child(ownIcon(machineGlyph, 15.5).flex_none())
    .child(div().flex_1().min_w(0).truncate().child(label))
    .child(ownIcon(machinesOpen ? "chevron-up" : "chevron-down", 10).flex_none().text_color(machinesOpen ? t.foreground : t.dim));

  return h_flex()
    .h(38)
    .w_full()
    .flex_none()
    .px(SIDEBAR_GRID.outerX)
    .pb(4)
    .gap(5)
    .items_center()
    .child(machineBtn)
    .when(Boolean(searchEl), (el) => el.child(searchEl))
    .when(!searchEl, (el) => el.child(div().flex_1()))
    .child(settingsBtn);
}

// Anchored upward-unfolding machine list aligned directly above the footer switcher
// so it never floats over the Filter bar or Settings button, and toggles cleanly on re-click.
export function renderMachinesDropup(t, {
  hosts = [],
  sidebarWidth = 264,
  hoveredIdx = -1,
  focusHandle = null,
  onHoverChange = null,
  onClose = null,
  onDismissOutside = null,
  onKeyIndex = null,
} = {}) {
  const g = glassPalette(t);
  const activeMachine = spaces().find((s) => s.active)?.machine ?? null;
  const triggerWidth = machineTriggerWidth(sidebarWidth);
  const menuWidth = Math.min(212, Math.max(triggerWidth, Math.min(212, (sidebarWidth ?? 264) - SIDEBAR_GRID.outerX * 2)));

  const items = [
    ...hosts.map((h) => ({
      id: `host-${h.key}`,
      label: h.online ? h.name : `${h.name} (${h.state})`,
      icon: ownIcon(h.local ? "laptop" : "globe", 13.5),
      checked: (h.machine ?? null) === activeMachine,
      action: () => {
        const first = spaces().find((s) => (s.machine ?? null) === (h.machine ?? null));
        if (first) run("space.select", { id: first.id });
        else run("space.new", { machine: h.machine ?? "" });
      },
    })),
    null,
    {
      id: "add-machine",
      label: "Add machine",
      icon: ownIcon("plus", 13.5),
      action: () => run("mod.open", { name: "machine-add" }),
    },
    {
      id: "manage-machines",
      label: "Manage machines",
      icon: ownIcon("gear", 13.5),
      action: () => run("app.settings", { section: "machines" }),
    },
  ];

  const enabledIndices = items.flatMap((it, i) => (it ? [i] : []));
  const activate = (item, cx) => {
    if (!item) return;
    onClose?.(cx);
    item.action();
  };

  let panel = v_flex()
    .id("ss-machines-dropup")
    .absolute()
    .left(SIDEBAR_GRID.outerX)
    .bottom(42)
    .w(menuWidth)
    .p(5)
    .rounded(10)
    .border_1()
    .border_color(g.dark ? "#ffffff22" : "#00000018")
    .bg(g.menuBg)
    .shadow_lg()
    .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
    .on_mouse_down_out((_e, cx) => onDismissOutside?.(cx))
    .on_key_down((e, cx) => {
      if (e.key === "escape") {
        onClose?.(cx);
        cx.stop_propagation();
        return;
      }
      if (!enabledIndices.length) return;
      if (e.key === "down" || e.key === "up") {
        const pos = enabledIndices.indexOf(hoveredIdx);
        const nextPos = pos < 0
          ? (e.key === "down" ? 0 : enabledIndices.length - 1)
          : (pos + (e.key === "down" ? 1 : -1) + enabledIndices.length) % enabledIndices.length;
        onKeyIndex?.(enabledIndices[nextPos], cx);
        cx.stop_propagation();
      } else if (e.key === "enter" && hoveredIdx >= 0 && items[hoveredIdx]) {
        activate(items[hoveredIdx], cx);
        cx.stop_propagation();
      }
    });

  if (focusHandle) panel = panel.track_focus(focusHandle);

  return panel.children(
    items.map((it, i) => {
      if (it === null) {
        return div().mx(10).my(4).h(1).flex_none().bg(g.menuDivider);
      }
      const isHi = hoveredIdx === i;
      const fgColor = isHi ? g.menuAccentText : g.menuText;
      const iconColor = isHi ? g.menuAccentText : g.menuIcon;

      return h_flex()
        .id(`ss-mach-${it.id}`)
        .w_full()
        .h(26)
        .px(9)
        .gap(8)
        .rounded(7)
        .flex_none()
        .items_center()
        .text_size(13)
        .text_color(fgColor)
        .when(isHi, (el) => el.bg(g.menuAccent))
        .cursor_pointer()
        .on_hover((over, cx) => onHoverChange?.(over ? i : (hoveredIdx === i ? -1 : hoveredIdx), cx))
        .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
        .on_click((_e, cx) => activate(it, cx))
        .child(
          h_flex()
            .w(15)
            .flex_none()
            .items_center()
            .justify_center()
            .child(it.icon.text_color(iconColor))
        )
        .child(div().flex_1().min_w(0).truncate().child(it.label))
        .when(Boolean(it.checked), (el) =>
          el.child(ownIcon("check", 13).text_color(isHi ? g.menuAccentText : g.menuText))
        );
    })
  );
}
