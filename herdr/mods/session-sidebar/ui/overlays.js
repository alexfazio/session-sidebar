// Native Herdr overlays for Session Sidebar:
// - View & filter (2-column popover: Group by / Sort by / Hosts / Status)
// - Direct Status filter (right-click Activity Eye)
// - Inbox ("Needs attention" popover)
// - Context menus (Tab, Space with 6-color Herdr swatch strip + git worktree, Host, Pinned)
// - Confirm dialog (closing busy tab or closing other tabs in space)

import { div } from "gpui-kit";
import { h_flex, v_flex, ScrollHandle } from "gpui-base";
import {
  checking,
  closeOverlay,
  exec,
  keys,
  openOverlay,
  props,
  run,
  setShared,
  shared,
  spaces,
  window,
} from "herdr";
import {
  DEFAULT_COLOR,
  LOCAL_HOST_KEY,
  LOCAL_HOST_LABEL,
  PALETTE,
  formatTabTooltip,
  secondaryTabPanes,
} from "../lib/model.js";
import {
  ACTIVITY_LAYOUTS,
  DEFAULT_ACTIVITY_SECTIONS,
  GROUP_MODES,
  SORT_MODES,
  SORT_SHORT_LABELS,
  SPACE_COLORS_KEY,
  STATUS_META,
  STATUS_ORDER,
  collapseOtherSpaces,
  reorderPinnedIds,
  setActivityLayout,
  setGroupingMode,
  setHostPreset,
  setStatusPreset,
  toggleCollapseAllSpaces,
  toggleHostFilter,
  togglePinnedInActivity,
  toggleStatusFilter,
  toggleTopbarItem,
} from "../lib/state.js";
import { buildViewModel, computeSpaceMoveIndex, computeTabMoveIndex, nextTabAfterClose } from "../lib/view_model.js";
import {
  closeOtherTabsWithConfirm,
  closeTabNow,
  closeTabWithConfirm,
  collectSnapshot,
  fetchCoreMachines,
  markTabSeen,
  readQuery,
  readState,
  requestBodyRefresh,
  requestCollapseSync,
  selectTab,
  toggleTabPin,
  unpinAllTabs,
  updateState,
} from "./actions.js";
import {
  appTile,
  formatShortcut,
  glassPalette,
  markFill,
  ownIcon,
  statusBadgePill,
  statusDot,
} from "./icons.js";

function closeSelf() {
  const id = props()?.overlay;
  if (id) closeOverlay(id);
}

function applyOverlayState(fn, cx = null) {
  updateState(fn);
  requestBodyRefresh();
  cx?.notify();
}

function menuCheckbox(t, checked, highlighted = false) {
  const g = glassPalette(t);
  return h_flex()
    .size(14.5)
    .flex_none()
    .rounded(4)
    .border_1()
    .border_color(
      highlighted
        ? "#ffffff99"
        : checked
          ? g.menuAccent
          : g.dark ? "#ffffff36" : "#00000028"
    )
    .bg(
      highlighted
        ? (checked ? "#ffffff" : "#ffffff1c")
        : checked
          ? g.menuAccent
          : g.dark ? "#ffffff08" : "#ffffff"
    )
    .items_center()
    .justify_center()
    .when(checked, (el) => el.child(ownIcon("check", 10.5).text_color(highlighted ? g.menuAccent : "#ffffff")));
}

function menuRow(t, id, {
  icon,
  label,
  value,
  hint,
  checked,
  active,
  highlighted = false,
  disabled,
  chevron,
  fixedLabel = false,
  onClick,
  onHover,
  onHoverChange,
}) {
  const g = glassPalette(t);
  const isHi = Boolean(highlighted && !disabled);
  const activeBg = g.dark ? "#ffffff12" : "#0000000c";
  const fgColor = isHi ? g.menuAccentText : g.menuText;
  const iconColor = isHi ? g.menuAccentText : g.menuIcon;
  const metaColor = isHi ? g.menuAccentHint : g.menuHint;

  let row = h_flex()
    .id(id)
    .w_full()
    .h(26)
    .px(9)
    .gap(8)
    .rounded(7)
    .flex_none()
    .items_center()
    .text_size(13)
    .text_color(fgColor)
    .when(disabled, (el) => el.opacity(0.35))
    .when(isHi, (el) => el.bg(g.menuAccent))
    .when(!isHi && active && !disabled, (el) => el.bg(activeBg))
    .when(!disabled, (el) => el.cursor_pointer().on_click(onClick));

  if ((onHover || onHoverChange) && !disabled) {
    row = row.on_hover((over, cx) => {
      if (onHoverChange) onHoverChange(over, cx);
      if (over && onHover) onHover(cx);
    });
  }
  if (icon) {
    row = row.child(
      h_flex()
        .w(15)
        .flex_none()
        .items_center()
        .justify_center()
        .child(icon.text_color(iconColor))
    );
  }
  if (fixedLabel) {
    row = row.child(div().flex_none().child(label));
    row = row.child(div().flex_1().min_w(0));
  } else {
    row = row.child(div().flex_1().min_w(0).truncate().child(label));
  }
  if (value) row = row.child(div().flex_initial().min_w(0).max_w(96).truncate().text_size(11.5).text_color(metaColor).child(value));
  if (hint) row = row.child(div().flex_none().text_size(11.5).text_color(metaColor).child(hint));
  if (checked) {
    row = row.child(
      h_flex()
        .w(14)
        .h(14)
        .flex_none()
        .items_center()
        .justify_center()
        .child(ownIcon("check", 13).text_color(isHi ? g.menuAccentText : g.menuText))
    );
  }
  if (chevron) row = row.child(ownIcon("chevron-right", 11.5).text_color(metaColor));
  return row;
}

export class SidebarOverlay {
  constructor(options, cx) {
    this.options = options;
    this.focus = cx.focus_handle();
    this.focus.focus();
    this.scroll = ScrollHandle.new();
    this.viewTab = options.tab ?? "group";
    this.hoveredIndex = -1;
    this.hoveredRowId = null;
    this.colorsOpen = false;
    this.gitKind = null;
    this.coreMachines = [];

    if (checking()) return;
    if (options.overlayView === "view") {
      cx.spawn(async (c) => {
        try {
          const list = await fetchCoreMachines();
          if (list) { this.coreMachines = list; c.notify(); }
        } catch {}
      });
    }
    if (options.overlayView === "menu" && options.menu === "space" && options.spaceId) {
      const snap = collectSnapshot();
      const sp = snap.spacesById.get(options.spaceId);
      if (sp?.folder && !sp.offline) {
        cx.spawn(async (c) => {
          try {
            const [top, common] = await Promise.all([
              exec("git", ["rev-parse", "--path-format=absolute", "--show-toplevel"], { cwd: sp.folder, on: sp.machine }),
              exec("git", ["rev-parse", "--path-format=absolute", "--git-common-dir"], { cwd: sp.folder, on: sp.machine }),
            ]);
            if (top.code === 0 && common.code === 0) {
              this.gitKind = common.stdout.replace(/\n$/, "") === `${top.stdout.replace(/\n$/, "")}/.git` ? "main" : "linked";
              c.notify();
            }
          } catch {}
        });
      }
    }
  }

  render(t) {
    switch (this.options.overlayView) {
      case "view": return this.renderViewPopover(t);
      case "status": return this.renderStatusOnly(t);
      case "inbox": return this.renderInbox(t);
      case "confirm": return this.renderConfirm(t);
      default: return this.renderContextMenu(t);
    }
  }

  hoverHandlers(id) {
    return {
      highlighted: this.hoveredRowId === id,
      onHoverChange: (over, cx) => {
        if (over) this.hoveredRowId = id;
        else if (this.hoveredRowId === id) this.hoveredRowId = null;
        cx.notify();
      },
    };
  }

  renderViewPopover(t) {
    const g = glassPalette(t);
    const state = readState();
    const snap = collectSnapshot({ coreMachines: this.coreMachines });
    const allHostKeys = snap.hosts.map((h) => h.key);
    const activeHosts = new Set(state.hostsFilter ?? allHostKeys);
    const activeStatuses = new Set(state.statusFilter ?? STATUS_ORDER);
    const activeGroup = state.activity ? "status" : state.groupBy;
    const hostVal = activeHosts.size === allHostKeys.length ? "All" : `${activeHosts.size}/${allHostKeys.length}`;
    const totalStatusChoices = STATUS_ORDER.length + 1;
    const checkedStatusChoices = activeStatuses.size + (state.showPinnedInActivity ? 1 : 0);
    const statusVal = checkedStatusChoices === totalStatusChoices ? "All" : `${checkedStatusChoices}/${totalStatusChoices}`;
    const spaceIds = snap.spaces.map((sp) => sp.id);
    const allCollapsed = spaceIds.length > 0 && spaceIds.every((id) => state.collapsed.includes(`space:${id}`));
    const hasCustomActivityOrder = (state.activitySectionOrder ?? DEFAULT_ACTIVITY_SECTIONS)
      .some((id, idx) => id !== DEFAULT_ACTIVITY_SECTIONS[idx]);
    const hasNonDefaults = state.groupBy !== "host" || state.sortBy !== "manual" || state.activity
      || state.activityLayout !== "tab"
      || state.hostsFilter !== null || state.statusFilter !== null
      || !state.showPinnedInActivity || hasCustomActivityOrder;

    const setTab = (tab, cx) => {
      if (this.viewTab === tab) return;
      this.viewTab = tab;
      cx.notify();
    };

    const leftCol = v_flex()
      .w(204)
      .h_full()
      .flex_none()
      .p(5)
      .gap(1)
      .border_r(1)
      .border_color(g.menuDivider)
      .child(div().px(8).pt(3).pb(4).text_size(11).font_semibold().text_color(g.menuSectionText).child("View & filter"))
      .child(menuRow(t, "vf-group", {
        icon: ownIcon("layers", 13.5),
        label: "Group by",
        value: GROUP_MODES[activeGroup],
        active: this.viewTab === "group",
        ...this.hoverHandlers("vf-group"),
        chevron: true,
        fixedLabel: true,
        onClick: (_e, cx) => setTab("group", cx),
        onHover: (cx) => setTab("group", cx),
      }))
      .child(menuRow(t, "vf-sort", {
        icon: ownIcon("clock", 13.5),
        label: "Sort by",
        value: SORT_SHORT_LABELS[state.sortBy] ?? SORT_MODES[state.sortBy],
        active: this.viewTab === "sort",
        ...this.hoverHandlers("vf-sort"),
        chevron: true,
        fixedLabel: true,
        onClick: (_e, cx) => setTab("sort", cx),
        onHover: (cx) => setTab("sort", cx),
      }))
      .child(div().mx(8).my(4).h(1).flex_none().bg(g.menuDivider))
      .child(menuRow(t, "vf-hosts", {
        icon: ownIcon("globe", 13.5),
        label: "Hosts",
        value: hostVal,
        active: this.viewTab === "hosts",
        ...this.hoverHandlers("vf-hosts"),
        chevron: true,
        fixedLabel: true,
        onClick: (_e, cx) => setTab("hosts", cx),
        onHover: (cx) => setTab("hosts", cx),
      }))
      .child(menuRow(t, "vf-status", {
        icon: ownIcon("circle-check", 13.5),
        label: "Status",
        value: statusVal,
        active: this.viewTab === "status",
        ...this.hoverHandlers("vf-status"),
        chevron: true,
        fixedLabel: true,
        onClick: (_e, cx) => setTab("status", cx),
        onHover: (cx) => setTab("status", cx),
      }))
      .child(div().mx(8).my(4).h(1).flex_none().bg(g.menuDivider))
      .child(menuRow(t, "vf-collapse", {
        icon: ownIcon(allCollapsed ? "chevron-down" : "chevron-right", 13.5),
        label: allCollapsed ? "Expand all" : "Collapse all",
        disabled: spaceIds.length === 0 || activeGroup === "none",
        ...this.hoverHandlers("vf-collapse"),
        onClick: () => {
          updateState((s) => toggleCollapseAllSpaces(s, spaceIds));
          requestCollapseSync();
          closeSelf();
        },
      }))
      .child(menuRow(t, "vf-new-space", {
        icon: ownIcon("space-new", 14.5),
        label: "New space",
        ...this.hoverHandlers("vf-new-space"),
        onClick: () => {
          closeSelf();
          run("space.new");
        },
      }))
      .child(menuRow(t, "vf-reset", {
        icon: ownIcon("xmark", 12.5),
        label: "Reset to defaults",
        disabled: !hasNonDefaults,
        ...this.hoverHandlers("vf-reset"),
        onClick: (_e, cx) => {
          updateState((s) => ({
            ...s,
            groupBy: "host",
            sortBy: "manual",
            activity: false,
            activityLayout: "tab",
            hostsFilter: null,
            statusFilter: null,
            showPinnedInActivity: true,
            activitySectionOrder: [...DEFAULT_ACTIVITY_SECTIONS],
          }));
          requestBodyRefresh();
          cx.notify();
        },
      }));

    let rightItems = [];
    if (this.viewTab === "group") {
      rightItems = [
        ...Object.entries(GROUP_MODES).map(([id, label]) =>
          menuRow(t, `grp-${id}`, {
            label,
            checked: activeGroup === id,
            ...this.hoverHandlers(`grp-${id}`),
            onClick: (_e, cx) => applyOverlayState((s) => setGroupingMode(s, id), cx),
          })
        ),
        div().mx(8).my(4).h(1).flex_none().bg(g.menuDivider),
        div().px(8).pt(2).pb(3).text_size(11).font_semibold().text_color(g.menuSectionText).child("Activity layout"),
        ...Object.entries(ACTIVITY_LAYOUTS).map(([id, label]) =>
          menuRow(t, `act-layout-${id}`, {
            label,
            checked: state.activityLayout === id,
            ...this.hoverHandlers(`act-layout-${id}`),
            onClick: (_e, cx) => applyOverlayState((s) => setActivityLayout(s, id, { activate: true }), cx),
          })
        ),
      ];
    } else if (this.viewTab === "sort") {
      rightItems = Object.entries(SORT_MODES).map(([id, label]) =>
        menuRow(t, `srt-${id}`, {
          label,
          checked: state.sortBy === id,
          ...this.hoverHandlers(`srt-${id}`),
          onClick: (_e, cx) => applyOverlayState((s) => ({ ...s, sortBy: id }), cx),
        })
      );
    } else if (this.viewTab === "hosts") {
      rightItems = [
        menuRow(t, "host-all", {
          label: "All hosts",
          checked: state.hostsFilter === null,
          ...this.hoverHandlers("host-all"),
          onClick: (_e, cx) => applyOverlayState((s) => setHostPreset(s, "all", snap.hosts), cx),
        }),
        menuRow(t, "host-online", {
          label: "Online only",
          ...this.hoverHandlers("host-online"),
          onClick: (_e, cx) => applyOverlayState((s) => setHostPreset(s, "online", snap.hosts), cx),
        }),
        div().mx(8).my(4).h(1).flex_none().bg(g.menuDivider),
        ...snap.hosts.map((h) => {
          const checked = activeHosts.has(h.key);
          const rowId = `host-chk-${h.key}`;
          const isHi = this.hoveredRowId === rowId;
          return h_flex()
            .id(rowId)
            .w_full()
            .h(26)
            .px(9)
            .gap(8)
            .rounded(7)
            .flex_none()
            .items_center()
            .text_size(13)
            .text_color(isHi ? g.menuAccentText : g.menuText)
            .when(!h.online && !isHi, (el) => el.opacity(0.55))
            .when(isHi, (el) => el.bg(g.menuAccent))
            .cursor_pointer()
            .on_hover((over, cx) => {
              if (over) this.hoveredRowId = rowId;
              else if (this.hoveredRowId === rowId) this.hoveredRowId = null;
              cx.notify();
            })
            .on_click((_e, cx) => applyOverlayState((s) => toggleHostFilter(s, h.key, allHostKeys), cx))
            .child(menuCheckbox(t, checked, isHi))
            .child(div().flex_1().min_w(0).truncate().child(h.name))
            .when(!h.online, (el) => el.child(div().flex_none().text_size(11).text_color(isHi ? g.menuAccentHint : g.menuHint).child("offline")));
        }),
      ];
    } else {
      rightItems = this.buildStatusRows(t, state, activeStatuses);
    }

    const needsScroll = rightItems.length > 8;
    const rightCol = v_flex()
      .id("vf-right")
      .flex_1()
      .min_w(0)
      .h_full()
      .p(5)
      .gap(1)
      .when(needsScroll, (el) => el.overflow_y_scrollbar().mode("scrolling"))
      .children(rightItems);

    return h_flex()
      .id("ss-view-popover")
      .track_focus(this.focus)
      .size_full()
      .items_stretch()
      .bg(g.menuBg)
      .on_key_down((e, cx) => {
        if (e.key === "escape") { closeSelf(); cx.stop_propagation(); }
      })
      .child(leftCol)
      .child(rightCol);
  }

  buildStatusRows(t, state, activeStatuses) {
    const g = glassPalette(t);
    const allChecked = activeStatuses.size === STATUS_ORDER.length && state.showPinnedInActivity;
    const pinnedHi = this.hoveredRowId === "st-chk-pinned";
    return [
      menuRow(t, "st-all", {
        label: "All statuses",
        checked: allChecked,
        ...this.hoverHandlers("st-all"),
        onClick: (_e, cx) => applyOverlayState((s) => setStatusPreset(s, "all"), cx),
      }),
      div().mx(8).my(4).h(1).flex_none().bg(g.menuDivider),
      h_flex()
        .id("st-chk-pinned")
        .w_full()
        .h(26)
        .px(9)
        .gap(8)
        .rounded(7)
        .flex_none()
        .items_center()
        .text_size(13)
        .text_color(pinnedHi ? g.menuAccentText : g.menuText)
        .when(pinnedHi, (el) => el.bg(g.menuAccent))
        .cursor_pointer()
        .on_hover((over, cx) => {
          if (over) this.hoveredRowId = "st-chk-pinned";
          else if (this.hoveredRowId === "st-chk-pinned") this.hoveredRowId = null;
          cx.notify();
        })
        .on_click((_e, cx) => applyOverlayState((s) => togglePinnedInActivity(s), cx))
        .child(menuCheckbox(t, state.showPinnedInActivity, pinnedHi))
        .child(div().flex_1().min_w(0).truncate().child("Pinned"))
        .child(
          h_flex()
            .w(14)
            .h(14)
            .flex_none()
            .items_center()
            .justify_center()
            .child(ownIcon("star-fill", 12).text_color(pinnedHi ? g.menuAccentText : g.sectionText))
        ),
      ...STATUS_ORDER.map((st) => {
        const checked = activeStatuses.has(st);
        const rowId = `st-chk-${st}`;
        const isHi = this.hoveredRowId === rowId;
        return h_flex()
          .id(rowId)
          .w_full()
          .h(26)
          .px(9)
          .gap(8)
          .rounded(7)
          .flex_none()
          .items_center()
          .text_size(13)
          .text_color(isHi ? g.menuAccentText : g.menuText)
          .when(isHi, (el) => el.bg(g.menuAccent))
          .cursor_pointer()
          .on_hover((over, cx) => {
            if (over) this.hoveredRowId = rowId;
            else if (this.hoveredRowId === rowId) this.hoveredRowId = null;
            cx.notify();
          })
          .on_click((_e, cx) => applyOverlayState((s) => toggleStatusFilter(s, st), cx))
          .child(menuCheckbox(t, checked, isHi))
          .child(div().flex_1().min_w(0).truncate().child(STATUS_META[st].label))
          .child(statusDot(t, st, { color: isHi ? "#ffffffcc" : null }));
      }),
    ];
  }

  renderStatusOnly(t) {
    const g = glassPalette(t);
    const state = readState();
    const activeStatuses = new Set(state.statusFilter ?? STATUS_ORDER);
    const layoutRows = Object.entries(ACTIVITY_LAYOUTS).map(([id, label]) =>
      menuRow(t, `st-layout-${id}`, {
        label,
        checked: state.activityLayout === id,
        ...this.hoverHandlers(`st-layout-${id}`),
        onClick: (_e, cx) => applyOverlayState((s) => setActivityLayout(s, id, { activate: true }), cx),
      })
    );
    return v_flex()
      .id("ss-status-popover")
      .track_focus(this.focus)
      .size_full()
      .p(5)
      .gap(1)
      .bg(g.menuBg)
      .on_key_down((e, cx) => {
        if (e.key === "escape") { closeSelf(); cx.stop_propagation(); }
      })
      .child(div().px(8).pt(3).pb(3).text_size(11).font_semibold().text_color(g.menuSectionText).child("Activity layout"))
      .children(layoutRows)
      .child(div().mx(8).my(4).h(1).flex_none().bg(g.menuDivider))
      .child(div().px(8).pt(2).pb(3).text_size(11).font_semibold().text_color(g.menuSectionText).child("Status filter"))
      .children(this.buildStatusRows(t, state, activeStatuses));
  }

  renderInbox(t) {
    const g = glassPalette(t);
    const state = readState();
    const snap = collectSnapshot();
    const vm = buildViewModel(snap, state, readQuery());
    const list = vm.attentionTabs;

    return v_flex()
      .id("ss-inbox-popover")
      .track_focus(this.focus)
      .size_full()
      .p(5)
      .bg(g.menuBg)
      .on_key_down((e, cx) => {
        if (e.key === "escape") { closeSelf(); cx.stop_propagation(); }
      })
      .child(
        h_flex()
          .px(8)
          .pt(4)
          .pb(6)
          .items_center()
          .justify_between()
          .text_size(11)
          .font_medium()
          .text_color(t.dim)
          .child("Needs attention")
          .when(list.length > 0, (el) => el.child(String(list.length)))
      )
      .when(list.length === 0, (el) =>
        el.child(
          v_flex()
            .flex_1()
            .items_center()
            .justify_center()
            .gap(6)
            .px(16)
            .child(ownIcon("circle-check", 24).text_color(t.done))
            .child(div().text_size(12.5).font_medium().text_color(t.foreground).child("Nothing needs you"))
            .child(div().text_size(11.5).text_color(t.dim).child("Tabs waiting on you or failed appear here."))
        )
      )
      .when(list.length > 0, (el) =>
        el.child(
          v_flex()
            .id("ss-inbox-scroll")
            .flex_1()
            .min_h(0)
            .pr(6)
            .gap(2)
            .overflow_y_scrollbar()
            .mode("scrolling")
            .children(list.map((tab) => {
              const g = glassPalette(t);
              const ctx = tab.machine ? `${tab.spaceName} · ${tab.hostName}` : tab.spaceName;
              const cleanSummary = String(tab.summary ?? "")
                .replace(/^(?:[πΠ]\s*[!>·•*-]*\s*|\[[!.]\]\s*)+/u, "")
                .trim();
              const summaryDiffers = cleanSummary && cleanSummary.toLowerCase() !== tab.title.trim().toLowerCase();
              return h_flex()
                .id(`inbox-${tab.id}`)
                .px(9)
                .py(7)
                .gap(10)
                .rounded(10)
                .flex_none()
                .items_start()
                .hover((s) => s.bg(g.hover))
                .cursor_pointer()
                .tooltip(formatTabTooltip(tab))
                .on_click(() => {
                  closeSelf();
                  selectTab(tab);
                })
                .child(
                  div()
                    .pt(2)
                    .child(
                      appTile(tab.leadPane?.program, tab.status, t, {
                        showDot: true,
                        stackPrograms: secondaryTabPanes(tab).map((p) => p.program),
                      })
                    )
                )
                .child(
                  v_flex()
                    .flex_1()
                    .min_w(0)
                    .gap(2)
                    .child(
                      h_flex()
                        .gap(6)
                        .items_center()
                        .child(div().flex_1().min_w(0).truncate().text_size(13).font_medium().text_color(t.foreground).child(tab.title))
                        .child(statusBadgePill(t, tab.status))
                    )
                    .child(
                      h_flex()
                        .min_w(0)
                        .gap(6)
                        .items_center()
                        .child(div().flex_1().min_w(0).truncate().text_size(11.5).text_color(t.dim).child(ctx))
                        .when(Boolean(tab.age), (el) => el.child(div().flex_none().text_size(11.5).text_color(t.dim).child(tab.age)))
                    )
                    .when(Boolean(summaryDiffers), (el) =>
                      el.child(
                        div()
                          .mt(2)
                          .px(8)
                          .py(5)
                          .rounded(7)
                          .border_1()
                          .border_color(g.insetBorder)
                          .bg(g.insetBg)
                          .truncate()
                          .text_size(11.5)
                          .text_color(t.muted)
                          .child(cleanSummary)
                      )
                    )
                )
                .when(tab.status === "failed", (row) =>
                  row.child(
                    h_flex()
                      .id(`inbox-dismiss-${tab.id}`)
                      .size(22)
                      .flex_none()
                      .rounded(6)
                      .items_center()
                      .justify_center()
                      .text_color(t.dim)
                      .hover((s) => s.bg(g.selected).text_color(t.foreground))
                      .tooltip("Mark seen")
                      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
                      .on_click((_e, cx) => {
                        cx.stop_propagation();
                        markTabSeen(tab);
                      })
                      .child(ownIcon("xmark", 11.5))
                  )
                );
            }))
        )
      );
  }

  renderConfirm(t) {
    const g = glassPalette(t);
    const { title, detail, action, tabIds, keepTabId } = this.options;
    const confirm = () => {
      closeSelf();
      if (action === "close_tabs" && Array.isArray(tabIds)) {
        const snap = collectSnapshot();
        if (keepTabId) {
          const keepTab = snap.tabsById.get(keepTabId) ?? null;
          if (keepTab && tabIds.includes(snap.activeTabId)) selectTab(keepTab);
          for (const id of tabIds) {
            const tab = snap.tabsById.get(id);
            if (tab) closeTabNow(tab, { nextTab: null });
          }
        } else {
          const excludeIds = new Set(tabIds);
          const activeClosing = tabIds.includes(snap.activeTabId) ? snap.tabsById.get(snap.activeTabId) : null;
          if (activeClosing) {
            const liveVm = buildViewModel(snap, readState(), readQuery());
            const targetNext = nextTabAfterClose(liveVm, snap, activeClosing.id, null, excludeIds);
            if (targetNext && !excludeIds.has(targetNext.id)) selectTab(targetNext);
          }
          for (const id of tabIds) {
            const tab = snap.tabsById.get(id);
            if (tab) closeTabNow(tab, { nextTab: null });
          }
        }
      }
    };
    const btn = (id, label, primary, onClick) =>
      h_flex()
        .id(id)
        .h(28)
        .px(14)
        .items_center()
        .rounded(7)
        .border_1()
        .border_color(primary ? g.menuAccent : g.menuDivider)
        .bg(primary ? g.menuAccent : g.dark ? "#ffffff12" : "#ffffff")
        .text_color(primary ? g.menuAccentText : g.menuText)
        .text_size(12.5)
        .font_medium()
        .cursor_pointer()
        .hover((s) => s.opacity(0.9))
        .on_click(onClick)
        .child(label);

    return v_flex()
      .id("ss-confirm-dialog")
      .track_focus(this.focus)
      .size_full()
      .p(18)
      .gap(12)
      .bg(g.menuBg)
      .text_size(13)
      .on_key_down((e, cx) => {
        if (e.key === "enter") { confirm(); cx.stop_propagation(); }
        else if (e.key === "escape") { closeSelf(); cx.stop_propagation(); }
      })
      .child(
        h_flex()
          .items_center()
          .child(div().flex_1().text_size(14.5).font_semibold().text_color(g.menuText).child(title ?? "Confirm"))
          .child(div().text_size(11).text_color(g.menuHint).child("Esc"))
      )
      .child(div().flex_1().text_color(t.muted).child(detail ?? ""))
      .child(
        h_flex()
          .justify_end()
          .gap(8)
          .child(btn("ss-confirm-no", "Cancel", false, closeSelf))
          .child(btn("ss-confirm-yes", "Confirm", true, confirm))
      );
  }

  renderContextMenu(t) {
    const kind = this.options.menu;
    const snap = collectSnapshot({ coreMachines: this.coreMachines });
    const state = readState();
    const vm = buildViewModel(snap, state, readQuery());
    const mac = window()?.platform === "macos";

    const shortcutHint = (actionName) => formatShortcut(
      keys().find((k) => k.action === actionName)?.keys,
      mac
    );

    let items = [];
    if (kind === "tab") {
      const tab = snap.tabsById.get(this.options.tabId);
      const sp = tab ? snap.spacesById.get(tab.spaceId) : null;
      if (!tab || !sp) { closeSelf(); return div(); }
      const pinned = vm.effectivePinnedIds.includes(tab.id);
      const inPinned = this.options.groupKey === "pinned";

      let onUp = null;
      let onDown = null;
      if (inPinned) {
        const idx = vm.effectivePinnedIds.indexOf(tab.id);
        if (idx > 0) {
          onUp = () => { updateState((s) => reorderPinnedIds(s, vm.effectivePinnedIds, tab.id, vm.effectivePinnedIds[idx - 1], false)); requestBodyRefresh(); };
        }
        if (idx >= 0 && idx < vm.effectivePinnedIds.length - 1) {
          onDown = () => { updateState((s) => reorderPinnedIds(s, vm.effectivePinnedIds, tab.id, vm.effectivePinnedIds[idx + 1], true)); requestBodyRefresh(); };
        }
      } else if (state.sortBy === "manual") {
        const idx = sp.tabIds.indexOf(tab.id);
        if (idx > 0) {
          const targetIdx = computeTabMoveIndex(snap, tab.id, sp.tabIds[idx - 1], false);
          if (targetIdx !== null) onUp = () => run("tab.move", { id: tab.id, index: targetIdx });
        }
        if (idx >= 0 && idx < sp.tabIds.length - 1) {
          const targetIdx = computeTabMoveIndex(snap, tab.id, sp.tabIds[idx + 1], true);
          if (targetIdx !== null) onDown = () => run("tab.move", { id: tab.id, index: targetIdx });
        }
      }

      const fromTabBar = Boolean(this.options.fromTabBar);
      const showMoveItems = !fromTabBar && (inPinned || (typeof this.options.groupKey === "string" && this.options.groupKey.startsWith("space:") && state.sortBy === "manual"));
      items = [
        { label: "Rename…", icon: ownIcon("square-pen", 13.5), hint: shortcutHint("tab.rename"), disabled: tab.offline, action: () => run("tab.rename", { id: tab.id }) },
        { label: pinned ? "Unpin" : "Pin to top", icon: ownIcon(pinned ? "pin-off" : "pin", 13.5), hint: shortcutHint("session-sidebar.toggle_pin"), disabled: tab.offline, action: () => { toggleTabPin(tab, vm.effectivePinnedIds); requestBodyRefresh(); } },
        ...(fromTabBar
          ? [{ label: "New tab", icon: ownIcon("plus", 13.5), hint: shortcutHint("tab.new"), disabled: sp.offline, action: () => run("tab.new", { space: sp.id }) }]
          : []),
        ...(tab.status === "done" || tab.status === "failed"
          ? [{ label: "Mark seen", icon: ownIcon("circle-check", 13.5), hint: shortcutHint("session-sidebar.mark_seen"), action: () => { markTabSeen(tab); requestBodyRefresh(); } }]
          : []),
        null,
        ...(showMoveItems
          ? [
              { label: "Move up", icon: ownIcon("arrow-up", 13.5), disabled: !onUp || tab.offline, action: onUp ?? (() => {}) },
              { label: "Move down", icon: ownIcon("arrow-down", 13.5), disabled: !onDown || tab.offline, action: onDown ?? (() => {}) },
              null,
            ]
          : []),
        { label: "Close other tabs in space", icon: ownIcon("xmark", 12.5), disabled: sp.tabIds.length <= 1 || tab.offline, action: () => closeOtherTabsWithConfirm(sp, tab.id, snap) },
        { label: "Close tab", icon: ownIcon("xmark", 12.5), hint: shortcutHint("session-sidebar.close_tab") || shortcutHint("tab.close"), disabled: tab.offline, action: () => closeTabWithConfirm(tab) },
      ];
    } else if (kind === "space") {
      const sp = snap.spacesById.get(this.options.spaceId);
      if (!sp) { closeSelf(); return div(); }
      const rawSpaces = spaces();
      const siblings = rawSpaces.filter((s) => (s.machine ?? null) === (sp.machine ?? null));
      const idx = siblings.findIndex((s) => s.id === sp.id);
      const upIndex = idx > 0 ? computeSpaceMoveIndex(rawSpaces, sp.id, siblings[idx - 1].id, false) : null;
      const downIndex = idx >= 0 && idx < siblings.length - 1 ? computeSpaceMoveIndex(rawSpaces, sp.id, siblings[idx + 1].id, true) : null;

      const worktreeAction = (label, action) => ({
        label,
        icon: ownIcon("git-branch", 13.5),
        action: () => openOverlay({
          mod: "worktree",
          kind: "dialog",
          ...(action === "open" ? { width: 560, height: 480 } : { width: 440, height: 260 }),
          props: { space: sp.id, action },
        }),
      });

      items = [
        { label: "New tab", icon: ownIcon("plus", 13.5), disabled: sp.offline, action: () => run("tab.new", { space: sp.id }) },
        { label: "Rename…", icon: ownIcon("square-pen", 13.5), hint: shortcutHint("space.rename"), disabled: sp.offline, action: () => run("space.rename", { id: sp.id }) },
        ...(this.gitKind ? [worktreeAction("New worktree", "new"), worktreeAction("Open worktree", "open")] : []),
        ...(this.gitKind === "linked" ? [worktreeAction("Remove worktree", "remove")] : []),
        { label: "Color", icon: ownIcon("circle-check", 13.5), isColor: true, keepOpen: true, action: (_e, cx) => { this.colorsOpen = !this.colorsOpen; cx.notify(); } },
        null,
        { label: "Move up", icon: ownIcon("arrow-up", 13.5), disabled: upIndex === null || sp.offline, action: () => { if (upIndex !== null) run("space.move", { id: sp.id, index: upIndex }); } },
        { label: "Move down", icon: ownIcon("arrow-down", 13.5), disabled: downIndex === null || sp.offline, action: () => { if (downIndex !== null) run("space.move", { id: sp.id, index: downIndex }); } },
        { label: "Collapse other spaces", icon: ownIcon("layers", 13.5), action: () => { updateState((s) => collapseOtherSpaces(s, sp.id, snap.spaces.map((o) => o.id))); requestCollapseSync(); } },
        null,
        { label: "Close space", icon: ownIcon("xmark", 12.5), disabled: sp.offline, action: () => run("space.close", { id: sp.id }) },
      ];
    } else if (kind === "host") {
      const host = snap.hostsByKey.get(this.options.hostKey);
      if (!host) { closeSelf(); return div(); }
      items = [
        { label: "New space", icon: ownIcon("space-new", 14.5), disabled: !host.online, action: () => run("space.new", { machine: host.machine ?? "" }) },
        ...(!host.local ? [{ label: "Manage machines", icon: ownIcon("gear", 13.5), action: () => run("app.settings", { section: "machines" }) }] : []),
      ];
    } else if (kind === "pinned") {
      items = [
        { label: "Unpin all", icon: ownIcon("pin-off", 13.5), disabled: vm.effectivePinnedIds.length === 0, action: () => { unpinAllTabs(snap); requestBodyRefresh(); } },
      ];
    } else if (kind === "topbar") {
      items = [
        {
          label: "View & filter",
          icon: ownIcon("filter", 13.5),
          checked: state.showFilterBtn,
          keepOpen: true,
          action: (_e, cx) => { updateState((s) => toggleTopbarItem(s, "showFilterBtn")); cx.notify(); },
        },
        {
          label: "Activity view",
          icon: ownIcon("eye", 13.5),
          checked: state.showActivityBtn,
          keepOpen: true,
          action: (_e, cx) => { updateState((s) => toggleTopbarItem(s, "showActivityBtn")); cx.notify(); },
        },
        {
          label: "Notifications (Inbox)",
          icon: ownIcon("bell", 13.5),
          checked: state.showInboxBtn,
          keepOpen: true,
          action: (_e, cx) => { updateState((s) => toggleTopbarItem(s, "showInboxBtn")); cx.notify(); },
        },
      ];
    }

    const g = glassPalette(t);
    const enabledIndices = items.flatMap((it, i) => (it && !it.disabled ? [i] : []));
    const selectedColor = shared(SPACE_COLORS_KEY)?.[this.options.spaceId] ?? DEFAULT_COLOR;
    const chooseColor = (token) => {
      if (!checking() && spaces().some((s) => s.id === this.options.spaceId)) {
        setShared(SPACE_COLORS_KEY, { ...(shared(SPACE_COLORS_KEY) ?? {}), [this.options.spaceId]: token });
      }
      closeSelf();
    };

    const runItem = (it, e, cx) => {
      if (!it || it.disabled) return;
      it.action(e, cx);
      if (!it.keepOpen) closeSelf();
    };

    return v_flex()
      .id("ss-context-menu")
      .track_focus(this.focus)
      .size_full()
      .p(5)
      .bg(g.menuBg)
      .overflow_y_scrollbar()
      .mode("hover")
      .track_scroll(this.scroll)
      .on_key_down((e, cx) => {
        if (e.key === "escape") {
          closeSelf();
          cx.stop_propagation();
          return;
        }
        if (!enabledIndices.length) return;
        if (e.key === "down" || e.key === "up") {
          const pos = enabledIndices.indexOf(this.hoveredIndex);
          const nextPos = pos < 0
            ? (e.key === "down" ? 0 : enabledIndices.length - 1)
            : (pos + (e.key === "down" ? 1 : -1) + enabledIndices.length) % enabledIndices.length;
          this.hoveredIndex = enabledIndices[nextPos];
          cx.stop_propagation();
          cx.notify();
        } else if (e.key === "enter" && this.hoveredIndex >= 0) {
          runItem(items[this.hoveredIndex], e, cx);
          cx.stop_propagation();
        }
      })
      .children(items.flatMap((it, i) => {
        if (it === null) return [div().mx(10).my(4).h(1).flex_none().bg(g.menuDivider)];
        const row = menuRow(t, `cm-${i}`, {
          icon: it.icon,
          label: it.label,
          hint: it.hint,
          checked: it.checked,
          highlighted: this.hoveredIndex === i,
          disabled: it.disabled,
          chevron: it.isColor && !this.colorsOpen,
          onHoverChange: (over, cx) => {
            if (over) this.hoveredIndex = i;
            else if (this.hoveredIndex === i) this.hoveredIndex = -1;
            cx.notify();
          },
          onClick: (e, cx) => runItem(it, e, cx),
        });
        if (!it.isColor || !this.colorsOpen) return [row];
        const swatches = h_flex()
          .h(32)
          .px(6)
          .gap(3)
          .flex_none()
          .items_center()
          .children(PALETTE.map(([token, label]) =>
            h_flex()
              .id(`sw-${token}`)
              .size(26)
              .items_center()
              .justify_center()
              .rounded(6)
              .tooltip(label)
              .cursor_pointer()
              .hover((s) => s.bg(g.hover))
              .on_click(() => chooseColor(token))
              .child(
                h_flex()
                  .size(15)
                  .items_center()
                  .justify_center()
                  .rounded(4)
                  .bg(markFill(t, token))
                  .when(token === selectedColor, (el) => el.child(ownIcon("check", 10.5).text_color("#ffffff")))
              )
          ));
        return [row, swatches];
      }));
  }
}
