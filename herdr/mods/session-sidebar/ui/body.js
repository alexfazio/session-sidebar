// Unified scrollable sidebar body — Rex / Apple-native frosted macOS visual design:
// Inline Input search, filter banner, outside-filter sticky tab, Pinned section (normal + Activity),
// 1:1 Herdr Spaces -> Tabs (with colored rounded app icon tiles, Rex-style Activity inset callout cards,
// and grouped multi-pane split cards), drag-and-drop reorder, Disconnected hosts drawer,
// folded rail mode, Dock badge + setAgentOrder sync, and nextCommand() shortcut dispatch.

import { div } from "gpui-kit";
import { h_flex, v_flex, Input, InputState, ScrollHandle } from "gpui-base";
import {
  checking,
  machines,
  nextCommand,
  run,
  setAgentOrder,
  setBadge,
  spaces,
  window,
} from "herdr";
import { EMOJI_RE, updateHostCache } from "../lib/model.js";
import {
  STATUS_ORDER,
  reorderPinnedIds,
  toggleActivityMode,
  toggleCollapseAllSpaces,
  toggleCollapseKey,
} from "../lib/state.js";
import {
  buildViewModel,
  computeSpaceMoveIndex,
  computeTabMoveIndex,
  nextAttentionTab,
} from "../lib/view_model.js";
import {
  closeTabWithConfirm,
  collectSnapshot,
  ensureSpaceColors,
  markTabSeen,
  openHostMenu,
  openInboxPopover,
  openPinnedMenu,
  openSpaceMenu,
  openTabMenu,
  openViewMenu,
  readHostCache,
  readQuery,
  readState,
  reopenLastClosedTab,
  selectTab,
  toggleTabPin,
  updateState,
  writeHostCache,
  writeQuery,
} from "./actions.js";
import {
  appTile,
  chromeIcon,
  glassPalette,
  highlightedText,
  letterMark,
  lettersOn,
  markFill,
  sectionStatusDot,
  spaceMark,
  statusMark,
} from "./icons.js";
import { toggleSidebar } from "./sidebar_layout.js";
import { SidebarWatcher } from "./watcher.js";

const RAIL_CELL = 38;

function cleanComparable(text) {
  return String(text ?? "")
    .replace(/^[^\p{L}\p{N}]+/u, "")
    .replace(/\s+/g, " ")
    .trim()
    .toLowerCase();
}

function cleanInsetDetail(text) {
  return String(text ?? "")
    .replace(/^(?:[πΠ]\s*[!>·•*-]*\s*|\[[!.]\]\s*)+/u, "")
    .trim();
}

function distinctDetail(title, summary) {
  const s = cleanInsetDetail(summary);
  if (!s) return null;
  if (cleanComparable(s) === cleanComparable(title)) return null;
  return s;
}

function activityCalloutMeta(t, status) {
  if (status === "blocked") {
    return { headline: "Waiting for input", color: t.accent };
  }
  if (status === "failed") {
    return { headline: "Failed", color: t.ansi1 ?? t.blocked };
  }
  if (status === "working") {
    return { headline: "Working", color: t.working };
  }
  return null;
}

export class SidebarBody {
  constructor(cx) {
    this.scroll = ScrollHandle.new();
    this.hoveredRow = null;
    this.hoveredSpace = null;
    this.hoveredHost = null;
    this.drag = null;      // { kind: "tab" | "pinned" | "space", id, spaceId?, machine? }
    this.dragOver = null;  // { id, after: boolean }
    this.lastBadge = undefined;
    this.searchFocused = false;
    this.watcher = new SidebarWatcher(cx);

    const initialQuery = readQuery();
    this.input = InputState.new({ placeholder: "Filter spaces, tabs, agents…", value: initialQuery });
    this.input.on("change", (_e, c) => {
      writeQuery(this.input.value());
      c.notify();
    });
    this.input.on("focus", (_e, c) => {
      this.searchFocused = true;
      c.notify();
    });
    this.input.on("blur", (_e, c) => {
      this.searchFocused = false;
      c.notify();
    });

    if (checking()) return;
    // Periodic age label refresh (30s, only while visible)
    cx.timer.every(30_000, (c) => {
      if (window()?.visible) c.notify();
    });
    // Listen for keys.json / Command Palette commands (`session-sidebar.<command>`)
    cx.spawn(async (c) => {
      for (;;) {
        const cmd = await nextCommand();
        try {
          this.handleCommand(cmd, c);
        } catch (err) {
          console.log(`session-sidebar command ${cmd} failed: ${err}`);
        }
        c.notify();
      }
    });
  }

  close() {
    this.watcher.close();
  }

  handleCommand(cmd, cx) {
    const snap = this.buildLiveSnapshot();
    const state = readState();
    const vm = buildViewModel(snap, state, readQuery());
    const activeTab = snap.activeTabId ? snap.tabsById.get(snap.activeTabId) : null;

    switch (cmd) {
      case "focus_search":
        this.input.focus();
        break;
      case "toggle_activity":
        updateState((s) => toggleActivityMode(s));
        break;
      case "open_view_menu":
        openViewMenu();
        break;
      case "open_inbox":
        openInboxPopover();
        break;
      case "toggle_pin":
        if (activeTab) toggleTabPin(activeTab, vm.effectivePinnedIds);
        break;
      case "mark_seen":
        if (activeTab) markTabSeen(activeTab);
        break;
      case "next_attention": {
        const next = nextAttentionTab(vm.attentionTabs, snap.activeTabId, 1);
        if (next) selectTab(next);
        break;
      }
      case "prev_attention": {
        const prev = nextAttentionTab(vm.attentionTabs, snap.activeTabId, -1);
        if (prev) selectTab(prev);
        break;
      }
      case "toggle_collapse_all":
        updateState((s) => toggleCollapseAllSpaces(s, snap.spaces.map((sp) => sp.id)));
        break;
      case "reopen_closed":
        reopenLastClosedTab(snap);
        break;
      case "toggle_rail":
        toggleSidebar();
        break;
      case "focus":
        this.input.focus();
        break;
      default:
        break;
    }
    cx.notify();
  }

  cancelDrag(cx) {
    if (!this.drag) return;
    this.drag = null;
    this.dragOver = null;
    cx.notify();
  }

  buildLiveSnapshot() {
    const rawSpaces = spaces();
    const rawMachines = machines();
    const spaceColors = ensureSpaceColors(
      rawSpaces,
      rawMachines,
      this.watcher.coreMachines,
      this.watcher.machinesLoaded
    );
    return collectSnapshot({
      gitByKey: this.watcher.gitByKey,
      coreMachines: this.watcher.coreMachines,
      spaceColors,
    });
  }

  syncSideEffects(snap, vm) {
    if (checking()) return;
    setAgentOrder(vm.agentNavOrder);

    const badgeText = vm.attentionTabs.length > 0 ? String(vm.attentionTabs.length) : null;
    if (badgeText !== this.lastBadge) {
      this.lastBadge = badgeText;
      setBadge(badgeText);
    }

    const prevCache = readHostCache();
    const nextCache = updateHostCache(prevCache, snap, Date.now());
    if (nextCache !== prevCache) writeHostCache(nextCache);
  }

  renderSearch(t, g, query) {
    return h_flex()
      .px(10)
      .pt(4)
      .pb(6)
      .flex_none()
      .child(
        h_flex()
          .id("ss-search-box")
          .h(30)
          .flex_1()
          .min_w(0)
          .px(9)
          .gap(7)
          .items_center()
          .rounded(9)
          .border_1()
          .border_color(this.searchFocused ? t.accent : g.inputBorder)
          .bg(this.searchFocused ? g.inputFocusBg : g.inputBg)
          .on_key_down((e, cx) => {
            if (e.key === "escape") {
              if (this.input.value()) {
                this.input.set_value("");
                writeQuery("");
              }
              this.input.blur();
              cx.stop_propagation();
              cx.notify();
            }
          })
          .child(chromeIcon("search", 13.5).text_color(t.dim))
          .child(Input.new(this.input).flex_1().h_full().min_w(0).text_size(13).text_color(t.foreground))
          .when(Boolean(query), (el) =>
            el.child(
              h_flex()
                .id("ss-search-clear")
                .size(18)
                .flex_none()
                .rounded(5)
                .items_center()
                .justify_center()
                .text_color(t.dim)
                .hover((s) => s.bg(g.hover).text_color(t.foreground))
                .cursor_pointer()
                .tooltip("Clear filter")
                .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
                .on_click((_e, cx) => {
                  this.input.set_value("");
                  writeQuery("");
                  this.input.focus();
                  cx.notify();
                })
                .child(chromeIcon("x", 11))
            )
          )
      );
  }

  renderFilterBanner(t, snap, state, vm) {
    if (!vm.nonDefaultFilters) return null;
    const parts = [];
    if (state.hostsFilter && state.hostsFilter.length < snap.hosts.length) {
      parts.push(`${state.hostsFilter.length}/${snap.hosts.length} hosts`);
    }
    if (state.statusFilter && state.statusFilter.length < STATUS_ORDER.length) {
      parts.push(`${state.statusFilter.length} statuses`);
    }
    if (!parts.length) return null;

    return h_flex()
      .mx(10)
      .mb(6)
      .px(9)
      .h(26)
      .flex_none()
      .items_center()
      .justify_between()
      .rounded(8)
      .bg(t.accent + "22")
      .border_1()
      .border_color(t.accent + "38")
      .text_size(11.5)
      .text_color(t.accent)
      .child(div().min_w(0).truncate().child(`Filtered: ${parts.join(" · ")}`))
      .child(
        div()
          .id("ss-filter-reset")
          .flex_none()
          .px(6)
          .py(2)
          .rounded(5)
          .font_medium()
          .cursor_pointer()
          .hover((s) => s.bg(t.accent + "30"))
          .on_click(() => updateState((s) => ({ ...s, hostsFilter: null, statusFilter: null })))
          .child("Reset")
      );
  }

  renderSectionHead(t, g, { id, label, count, status = null, first = false, collapsed, searching, onToggle, onRightClick }) {
    const dot = status ? sectionStatusDot(t, status) : null;
    let el = h_flex()
      .id(id)
      .mt(first ? 2 : 10)
      .mb(3)
      .h(26)
      .px(9)
      .gap(6)
      .flex_none()
      .items_center()
      .rounded(8)
      .text_size(12)
      .hover((s) => s.bg(g.hover))
      .cursor_pointer()
      .on_click((_e, cx) => {
        if (!searching) onToggle(cx);
      })
      .child(div().font_medium().truncate().text_color(t.muted).child(label))
      .when(Boolean(dot), (h) => h.child(dot))
      .child(div().text_size(11.5).text_color(t.dim).opacity(0.85).child(String(count)))
      .child(div().flex_1())
      .child(chromeIcon(collapsed ? "chevron-right" : "chevron-down", 11).text_color(t.dim));

    if (onRightClick) {
      el = el.on_mouse_down("right", (e, cx) => {
        cx.stop_propagation();
        onRightClick(e, cx);
      });
    }
    return el;
  }

  renderInsetCallout(t, g, status, title, summary) {
    const meta = activityCalloutMeta(t, status);
    if (!meta) return null;
    const detail = distinctDetail(title, summary);
    return v_flex()
      .mt(4)
      .px(9)
      .py(6)
      .gap(2)
      .rounded(8)
      .border_1()
      .border_color(g.insetBorder)
      .bg(g.insetBg)
      .child(div().text_size(11.5).font_semibold().text_color(meta.color).child(meta.headline))
      .when(Boolean(detail), (box) =>
        box.child(div().min_w(0).truncate().text_size(11.5).text_color(t.muted).child(detail))
      );
  }

  renderTabRow(t, g, tab, snap, state, vm, { groupKey, showContext, draggable }) {
    const isPinned = vm.effectivePinnedIds.includes(tab.id);
    const rowId = `row-${groupKey}-${tab.id}`;
    const isHovered = this.hoveredRow === rowId;
    const isDragging = this.drag && (this.drag.kind === "tab" || this.drag.kind === "pinned") && this.drag.id === tab.id;
    const isDropTarget = this.dragOver?.id === rowId;
    const dropAfter = Boolean(this.dragOver?.after);
    const multi = tab.panes.length > 1;
    const detailed = vm.detailed;
    const ctxBase = tab.machine ? `${tab.spaceName} · ${tab.hostName}` : tab.spaceName;
    const ctxText = showContext
      ? (groupKey === "pinned" && detailed ? `★ Pinned · ${ctxBase}` : ctxBase)
      : "";

    const hoverActions = h_flex()
      .gap(2)
      .flex_none()
      .items_center()
      .when(!tab.offline, (el) =>
        el
          .child(
            h_flex()
              .id(`pin-${rowId}`)
              .size(22)
              .rounded(6)
              .items_center()
              .justify_center()
              .text_color(t.dim)
              .hover((s) => s.bg(tab.active ? g.hover : g.selected).text_color(t.foreground))
              .cursor_pointer()
              .tooltip(isPinned ? "Unpin" : "Pin to top")
              .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
              .on_mouse_up("left", (_e, cx) => cx.stop_propagation())
              .on_click((_e, cx) => {
                cx.stop_propagation();
                toggleTabPin(tab, vm.effectivePinnedIds);
              })
              .child(chromeIcon(isPinned ? "pin-off" : "pin", 12.5))
          )
          .child(
            h_flex()
              .id(`close-${rowId}`)
              .size(22)
              .rounded(6)
              .items_center()
              .justify_center()
              .text_color(t.dim)
              .hover((s) => s.bg(tab.active ? g.hover : g.selected).text_color(t.foreground))
              .cursor_pointer()
              .tooltip("Close tab")
              .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
              .on_mouse_up("left", (_e, cx) => cx.stop_propagation())
              .on_click((_e, cx) => {
                cx.stop_propagation();
                closeTabWithConfirm(tab);
              })
              .child(chromeIcon("x", 12.5))
          )
      );

    const applyDragHandlers = (el, paneId = null) => {
      if (!draggable || tab.offline) {
        return el.on_click(() => selectTab(tab, paneId));
      }
      return el
        .on_mouse_down("left", () => {
          this.drag = {
            kind: groupKey === "pinned" ? "pinned" : "tab",
            id: tab.id,
            spaceId: tab.spaceId,
          };
          this.dragOver = null;
        })
        .on_mouse_move((e, cx) => {
          if (!this.drag) return;
          const validPinned = this.drag.kind === "pinned" && groupKey === "pinned" && this.drag.id !== tab.id;
          const validTab = this.drag.kind === "tab" && groupKey === `space:${tab.spaceId}` && this.drag.spaceId === tab.spaceId && this.drag.id !== tab.id;
          if (!validPinned && !validTab) return;
          const after = (e.local_position?.y ?? 0) > (detailed ? 28 : 18);
          if (this.dragOver?.id !== rowId || this.dragOver?.after !== after) {
            this.dragOver = { id: rowId, after };
            cx.notify();
          }
        })
        .on_mouse_up("left", (_e, cx) => {
          const activeDrag = this.drag;
          const over = this.dragOver;
          this.drag = null;
          this.dragOver = null;
          if (!activeDrag) return;
          cx.stop_propagation();
          if (activeDrag.id === tab.id) {
            selectTab(tab, paneId);
            cx.notify();
            return;
          }
          if (over?.id === rowId) {
            if (activeDrag.kind === "pinned" && groupKey === "pinned") {
              updateState((s) => reorderPinnedIds(s, vm.effectivePinnedIds, activeDrag.id, tab.id, over.after));
            } else if (activeDrag.kind === "tab" && activeDrag.spaceId === tab.spaceId) {
              const targetIdx = computeTabMoveIndex(snap, activeDrag.id, tab.id, over.after);
              if (targetIdx !== null) {
                if (state.sortBy !== "manual") updateState((s) => ({ ...s, sortBy: "manual" }));
                run("tab.move", { id: activeDrag.id, index: targetIdx });
              }
            }
          }
          cx.notify();
        });
    };

    let container;
    if (multi) {
      container = v_flex()
        .id(rowId)
        .relative()
        .my(2)
        .p(4)
        .gap(2)
        .flex_none()
        .rounded(10)
        .border_1()
        .border_color(tab.active ? g.selectedBorder : g.cardBorder)
        .bg(tab.active ? g.selected : g.cardBg)
        .when(tab.offline, (el) => el.opacity(0.54))
        .when(isDragging, (el) => el.opacity(0.4))
        .transition("opacity", { duration: 120, easing: "ease-out" })
        .cursor_pointer()
        .on_hover((over, cx) => {
          if (over) this.hoveredRow = rowId;
          else if (this.hoveredRow === rowId) this.hoveredRow = null;
          cx.notify();
        })
        .on_mouse_down("right", (_e, cx) => {
          cx.stop_propagation();
          openTabMenu(tab, groupKey);
        })
        .children(tab.panes.map((pane, idx) => {
          const isFirst = idx === 0;
          const subLabel = isFirst ? tab.title : pane.title;
          const paneFocused = tab.active && snap.focusedPaneId === pane.id;
          const subTitleColor = (pane.status !== "idle" || tab.active) ? t.foreground : t.muted;
          const showSubLine2 = detailed || (isFirst && Boolean(ctxText));
          const subLine2Left = isFirst && ctxText ? ctxText : distinctDetail(subLabel, pane.summary) ?? "";
          const callout = detailed ? this.renderInsetCallout(t, g, pane.status, subLabel, pane.summary) : null;

          const subEl = h_flex()
            .id(`${rowId}-p-${pane.id}`)
            .px(6)
            .py(5)
            .gap(9)
            .rounded(8)
            .items_start()
            .when(paneFocused, (el) => el.bg(g.hover))
            .hover((s) => s.bg(g.hover))
            .child(div().pt(1).child(appTile(pane.program, pane.status, t, { size: 20, radius: 5.5, showDot: true })))
            .child(
              v_flex()
                .flex_1()
                .min_w(0)
                .gap(2)
                .child(
                  h_flex()
                    .min_w(0)
                    .h(22)
                    .gap(6)
                    .items_center()
                    .child(div().flex_1().min_w(0).child(highlightedText(t, subLabel, vm.query, subTitleColor, isFirst && (tab.active || detailed))))
                    .when(isFirst && isHovered, (el) => el.child(hoverActions))
                    .when(!isFirst || !isHovered, (el) =>
                      el
                        .when(!detailed || pane.status === "working", (s) => s.child(statusMark(t, pane.status, true)))
                        .when(isFirst && !showSubLine2 && Boolean(tab.age), (s) =>
                          s.child(div().flex_none().text_size(11.5).text_color(t.dim).child(tab.age))
                        )
                    )
                )
                .when(showSubLine2 && (Boolean(subLine2Left) || (isFirst && Boolean(tab.age))), (el) =>
                  el.child(
                    h_flex()
                      .min_w(0)
                      .gap(6)
                      .items_center()
                      .child(div().flex_1().min_w(0).truncate().text_size(11.5).text_color(t.dim).child(subLine2Left))
                      .when(isFirst && Boolean(tab.age), (sub) =>
                        sub.child(div().flex_none().text_size(11.5).text_color(t.dim).child(tab.age))
                      )
                  )
                )
                .when(Boolean(callout), (el) => el.child(callout))
            );
          return applyDragHandlers(subEl, pane.id);
        }));
    } else {
      const lead = tab.leadPane;
      const isTwoLine = detailed || Boolean(ctxText);
      const callout = detailed ? this.renderInsetCallout(t, g, tab.status, tab.title, tab.summary) : null;
      const titleColor = (tab.active || tab.status === "blocked" || tab.status === "failed" || tab.status === "working" || detailed)
        ? t.foreground
        : t.muted;

      const base = h_flex()
        .id(rowId)
        .relative()
        .min_h(detailed ? 48 : isTwoLine ? 44 : 36)
        .px(9)
        .py(detailed ? 8 : isTwoLine ? 7 : 6)
        .gap(10)
        .flex_none()
        .rounded(10)
        .border_1()
        .border_color(tab.active ? g.selectedBorder : "#00000000")
        .items_start()
        .when(tab.active, (el) => el.bg(g.selected))
        .when(!tab.active, (el) => el.hover((s) => s.bg(g.hover)))
        .when(tab.offline, (el) => el.opacity(0.54))
        .when(isDragging, (el) => el.opacity(0.4))
        .transition("opacity", { duration: 120, easing: "ease-out" })
        .cursor_pointer()
        .tooltip([tab.spaceName, tab.title, tab.machine].filter(Boolean).join(" · "))
        .on_hover((over, cx) => {
          if (over) this.hoveredRow = rowId;
          else if (this.hoveredRow === rowId) this.hoveredRow = null;
          cx.notify();
        })
        .on_mouse_down("right", (_e, cx) => {
          cx.stop_propagation();
          openTabMenu(tab, groupKey);
        })
        .child(div().pt(isTwoLine ? 1 : 0).child(appTile(lead?.program, tab.status, t, { size: 22, radius: 6, showDot: true })))
        .child(
          v_flex()
            .flex_1()
            .min_w(0)
            .gap(2)
            .child(
              h_flex()
                .min_w(0)
                .h(22)
                .gap(6)
                .items_center()
                .child(div().flex_1().min_w(0).child(highlightedText(t, tab.title, vm.query, titleColor, tab.active || detailed)))
                .when(isHovered, (el) => el.child(hoverActions))
                .when(!isHovered, (el) =>
                  el
                    .when(!detailed || tab.status === "working", (s) => s.child(statusMark(t, tab.status, false)))
                    .when(!isTwoLine && Boolean(tab.age), (s) =>
                      s.child(div().flex_none().text_size(11.5).text_color(t.dim).child(tab.age))
                    )
                )
            )
            .when(isTwoLine, (el) =>
              el.child(
                h_flex()
                  .min_w(0)
                  .gap(6)
                  .items_center()
                  .child(
                    div()
                      .flex_1()
                      .min_w(0)
                      .truncate()
                      .text_size(12)
                      .text_color(t.dim)
                      .child(ctxText || distinctDetail(tab.title, tab.summary) || "")
                  )
                  .when(Boolean(tab.age), (sub) =>
                    sub.child(div().flex_none().text_size(11.5).text_color(t.dim).child(tab.age))
                  )
              )
            )
            .when(Boolean(callout), (el) => el.child(callout))
        );
      container = applyDragHandlers(base, null);
    }

    if (isDropTarget) {
      container = container.child(
        div()
          .absolute()
          .left(6)
          .right(6)
          .h(2)
          .rounded_full()
          .bg(t.accent)
          .when(dropAfter, (l) => l.bottom(0))
          .when(!dropAfter, (l) => l.top(0))
      );
    }
    return container;
  }

  renderSpaceSection(t, g, sec, snap, state, vm, showHostTag) {
    const { space: sp, host, tabs, allPinned } = sec;
    const key = `space:${sp.id}`;
    const collapsed = !vm.searching && state.collapsed.includes(key);
    const fill = markFill(t, sp.color);
    const emoji = EMOJI_RE.exec(sp.name ?? "")?.[0];
    const displayName = emoji ? sp.name.slice(emoji.length).trimStart() : sp.name;
    const isHovered = this.hoveredSpace === sp.id;
    const isDragging = this.drag?.kind === "space" && this.drag.id === sp.id;
    const isDropTarget = this.dragOver?.id === key;
    const dropAfter = Boolean(this.dragOver?.after);

    const urgentDot = tabs.some((tb) => tb.status === "blocked")
      ? t.blocked
      : tabs.some((tb) => tb.status === "failed")
        ? (t.ansi1 ?? t.blocked)
        : tabs.some((tb) => tb.status === "done")
          ? t.done
          : null;

    const head = h_flex()
      .id(`sp-head-${sp.id}`)
      .relative()
      .mt(6)
      .mb(2)
      .h(28)
      .px(9)
      .gap(8)
      .flex_none()
      .items_center()
      .rounded(8)
      .text_size(12.5)
      .hover((s) => s.bg(g.hover))
      .when(sp.offline, (el) => el.opacity(0.54))
      .when(isDragging, (el) => el.opacity(0.4))
      .cursor_pointer()
      .on_hover((over, cx) => {
        if (over) this.hoveredSpace = sp.id;
        else if (this.hoveredSpace === sp.id) this.hoveredSpace = null;
        cx.notify();
      })
      .on_mouse_down("left", () => {
        this.drag = { kind: sp.offline ? "space-click" : "space", id: sp.id, machine: sp.machine };
        this.dragOver = null;
      })
      .on_mouse_move((e, cx) => {
        if (!this.drag || this.drag.kind !== "space" || this.drag.id === sp.id) return;
        if ((this.drag.machine ?? null) !== (sp.machine ?? null)) return;
        const after = (e.local_position?.y ?? 0) > 14;
        if (this.dragOver?.id !== key || this.dragOver?.after !== after) {
          this.dragOver = { id: key, after };
          cx.notify();
        }
      })
      .on_mouse_up("left", (_e, cx) => {
        const activeDrag = this.drag;
        const over = this.dragOver;
        this.drag = null;
        this.dragOver = null;
        if (!activeDrag) return;
        cx.stop_propagation();
        if (activeDrag.id === sp.id) {
          if (!vm.searching) updateState((s) => toggleCollapseKey(s, key));
          cx.notify();
          return;
        }
        if (activeDrag.kind === "space" && over?.id === key) {
          const targetIdx = computeSpaceMoveIndex(spaces(), activeDrag.id, sp.id, over.after);
          if (targetIdx !== null) run("space.move", { id: activeDrag.id, index: targetIdx });
        }
        cx.notify();
      })
      .on_mouse_down("right", (_e, cx) => {
        cx.stop_propagation();
        openSpaceMenu(sp);
      })
      .child(spaceMark(t, sp, fill))
      .child(highlightedText(t, displayName, vm.query, sp.active ? t.foreground : t.muted, true))
      .when(showHostTag && !host.local, (el) =>
        el.child(div().flex_initial().min_w(0).truncate().text_size(11.5).text_color(t.dim).child(`· ${host.name}`))
      )
      .when(!showHostTag && Boolean(sp.gitTail), (el) =>
        el.child(div().flex_1().min_w(0).truncate().text_size(11).text_color(t.dim).child(sp.gitTail))
      )
      .when(showHostTag || !sp.gitTail, (el) => el.child(div().flex_1()))
      .when(collapsed && Boolean(urgentDot), (el) => el.child(div().size(6.5).rounded_full().flex_none().bg(urgentDot)))
      .when(isHovered && host.online, (el) =>
        el.child(
          h_flex()
            .id(`sp-add-${sp.id}`)
            .size(20)
            .flex_none()
            .rounded(6)
            .items_center()
            .justify_center()
            .text_color(t.dim)
            .hover((s) => s.bg(g.selected).text_color(t.foreground))
            .tooltip(`New tab in ${sp.name}`)
            .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
            .on_mouse_up("left", (_e, cx) => cx.stop_propagation())
            .on_click((_e, cx) => {
              cx.stop_propagation();
              run("tab.new", { space: sp.id });
            })
            .child(chromeIcon("plus", 12.5))
        )
      )
      .child(chromeIcon(collapsed ? "chevron-right" : "chevron-down", 11).text_color(t.dim))
      .when(isDropTarget, (el) =>
        el.child(
          div()
            .absolute()
            .left(6)
            .right(6)
            .h(2)
            .rounded_full()
            .bg(t.accent)
            .when(dropAfter, (l) => l.bottom(0))
            .when(!dropAfter, (l) => l.top(0))
        )
      );

    if (collapsed) return [head];

    const body = tabs.length > 0
      ? v_flex()
          .gap(2)
          .mb(4)
          .children(tabs.map((tab) =>
            this.renderTabRow(t, g, tab, snap, state, vm, {
              groupKey: key,
              showContext: false,
              draggable: state.sortBy === "manual",
            })
          ))
      : div()
          .pl(28)
          .py(4)
          .text_size(12)
          .text_color(t.dim)
          .child(allPinned ? "All tabs pinned" : "No tabs");

    return [head, body];
  }

  renderHostHead(t, g, host, collapsed, searching) {
    const isHovered = this.hoveredHost === host.key;
    return h_flex()
      .id(`host-head-${host.key}`)
      .mt(10)
      .mb(2)
      .h(26)
      .px(9)
      .gap(7)
      .flex_none()
      .items_center()
      .rounded(8)
      .text_size(11.5)
      .font_medium()
      .text_color(t.dim)
      .hover((s) => s.bg(g.hover))
      .cursor_pointer()
      .on_hover((over, cx) => {
        if (over) this.hoveredHost = host.key;
        else if (this.hoveredHost === host.key) this.hoveredHost = null;
        cx.notify();
      })
      .on_click(() => {
        if (!searching) updateState((s) => toggleCollapseKey(s, `host:${host.key}`));
      })
      .on_mouse_down("right", (_e, cx) => {
        cx.stop_propagation();
        openHostMenu(host);
      })
      .child(chromeIcon(host.local ? "monitor" : "server", 13.5))
      .child(div().flex_1().min_w(0).truncate().child(host.name))
      .when(!host.online, (el) => el.child(div().flex_none().text_size(11).child(host.state.replace(/_/g, " "))))
      .when(host.online && isHovered, (el) =>
        el.child(
          h_flex()
            .id(`host-add-${host.key}`)
            .size(20)
            .flex_none()
            .rounded(6)
            .items_center()
            .justify_center()
            .hover((s) => s.bg(g.selected).text_color(t.foreground))
            .tooltip(`New space on ${host.name}`)
            .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
            .on_click((_e, cx) => {
              cx.stop_propagation();
              run("space.new", { machine: host.machine ?? "" });
            })
            .child(chromeIcon("plus", 12.5))
        )
      )
      .child(div().size(6).rounded_full().flex_none().bg(host.online ? t.ansi2 : t.dim))
      .child(chromeIcon(collapsed ? "chevron-right" : "chevron-down", 11));
  }

  renderDisconnectedDrawer(t, g, state, vm) {
    if (!vm.disconnectedHosts.length || vm.searching) return null;
    const open = state.discOpen;
    return v_flex()
      .flex_none()
      .px(10)
      .py(5)
      .border_t(1)
      .border_color(g.hairline)
      .child(
        h_flex()
          .id("ss-disc-toggle")
          .h(26)
          .px(7)
          .rounded(7)
          .items_center()
          .justify_between()
          .text_size(11.5)
          .font_medium()
          .text_color(t.dim)
          .hover((s) => s.bg(g.hover).text_color(t.muted))
          .cursor_pointer()
          .on_click(() => updateState((s) => ({ ...s, discOpen: !s.discOpen })))
          .child(`Disconnected hosts (${vm.disconnectedHosts.length})`)
          .child(chromeIcon(open ? "chevron-down" : "chevron-right", 11))
      )
      .when(open, (el) =>
        el.child(
          v_flex()
            .pt(4)
            .gap(3)
            .children(vm.disconnectedHosts.map((host) => {
              const rec = this.watcher.reconnecting[host.name];
              return h_flex()
                .id(`disc-host-${host.key}`)
                .h(28)
                .px(7)
                .gap(7)
                .rounded(7)
                .items_center()
                .text_size(12)
                .text_color(t.dim)
                .child(chromeIcon("server", 13.5))
                .child(div().flex_1().min_w(0).truncate().child(rec?.error || `${host.name} · ${host.state.replace(/_/g, " ")}`))
                .child(
                  h_flex()
                    .id(`disc-reconnect-${host.key}`)
                    .h(22)
                    .px(8)
                    .flex_none()
                    .items_center()
                    .rounded(6)
                    .border_1()
                    .border_color(g.cardBorder)
                    .bg(g.cardBg)
                    .text_size(11.5)
                    .font_medium()
                    .text_color(t.foreground)
                    .hover((s) => s.bg(g.hover))
                    .cursor_pointer()
                    .on_click((_e, cx) => {
                      if (host.core) this.watcher.reconnect(host.core, cx);
                      else run("app.settings", { section: "machines" });
                    })
                    .child(rec?.busy ? "Connecting…" : "Reconnect")
                );
            }))
        )
      );
  }

  renderRail(t, g, snap, vm) {
    const items = [];
    for (const sp of snap.spaces) {
      if (sp.offline) continue;
      const fill = markFill(t, sp.color);
      const emoji = EMOJI_RE.exec(sp.name ?? "")?.[0];
      items.push(
        h_flex()
          .flex_none()
          .justify_center()
          .child(
            h_flex()
              .id(`rail-sp-${sp.id}`)
              .w(RAIL_CELL)
              .h(28)
              .rounded(8)
              .items_center()
              .justify_center()
              .when(sp.active, (el) => el.bg(g.selected).border_1().border_color(g.selectedBorder))
              .when(!sp.active, (el) => el.hover((s) => s.bg(g.hover)))
              .cursor_pointer()
              .tooltip(sp.machine ? `${sp.name} · ${sp.hostName}` : sp.name)
              .on_click(() => run("space.select", { id: sp.id }))
              .on_mouse_down("right", (_e, cx) => {
                cx.stop_propagation();
                openSpaceMenu(sp);
              })
              .child(
                lettersOn()
                  ? letterMark(sp.name, fill, 20, 11)
                  : emoji
                    ? div().text_size(14.5).child(emoji)
                    : div().size(11).rounded_full().bg(fill).opacity(sp.active ? 1 : 0.78)
              )
          )
      );
    }

    const railTabs = [
      ...vm.pinnedTabs,
      ...vm.attentionTabs.filter((tab) => !vm.effectivePinnedIds.includes(tab.id)),
    ];
    if (railTabs.length) {
      items.push(h_flex().flex_none().justify_center().py(5).child(div().w(24).h(1).bg(g.hairline)));
      for (const tab of railTabs) {
        items.push(
          h_flex()
            .flex_none()
            .justify_center()
            .child(
              h_flex()
                .id(`rail-tab-${tab.id}`)
                .w(RAIL_CELL)
                .h(32)
                .rounded(8)
                .items_center()
                .justify_center()
                .when(tab.active, (el) => el.bg(g.selected).border_1().border_color(g.selectedBorder))
                .when(!tab.active, (el) => el.hover((s) => s.bg(g.hover)))
                .cursor_pointer()
                .tooltip(`${tab.title} · ${tab.spaceName}`)
                .on_click(() => selectTab(tab))
                .child(appTile(tab.leadPane?.program, tab.status, t, { size: 22, radius: 6, showDot: true }))
            )
        );
      }
    }

    return v_flex()
      .size_full()
      .min_h(0)
      .child(
        v_flex()
          .id("ss-rail-scroll")
          .flex_1()
          .min_h(0)
          .gap(3)
          .py(4)
          .overflow_y_scrollbar()
          .mode("hover")
          .children(items)
      )
      .child(
        h_flex()
          .h(30)
          .flex_none()
          .items_center()
          .justify_center()
          .child(
            div()
              .id("ss-rail-expand")
              .px(9)
              .py(3)
              .rounded(7)
              .text_color(t.dim)
              .hover((s) => s.bg(g.hover).text_color(t.foreground))
              .cursor_pointer()
              .tooltip("Expand sidebar")
              .on_click(toggleSidebar)
              .child("»")
          )
      );
  }

  render(t, narrow) {
    const g = glassPalette(t);
    const state = readState();
    const query = readQuery();
    const snap = this.buildLiveSnapshot();
    const vm = buildViewModel(snap, state, query);
    this.syncSideEffects(snap, vm);

    if (narrow) return this.renderRail(t, g, snap, vm);

    const rows = [];

    // 1. Pinned section — ALWAYS on top in both normal views and Activity view
    if (vm.pinnedTabs.length > 0) {
      const collapsed = !vm.searching && state.collapsed.includes("sec:pinned");
      rows.push(
        this.renderSectionHead(t, g, {
          id: "sec-pinned",
          label: "Pinned",
          count: vm.pinnedTabs.length,
          first: true,
          collapsed,
          searching: vm.searching,
          onToggle: () => updateState((s) => toggleCollapseKey(s, "sec:pinned")),
          onRightClick: () => openPinnedMenu(),
        })
      );
      if (!collapsed) {
        for (const tab of vm.pinnedTabs) {
          rows.push(this.renderTabRow(t, g, tab, snap, state, vm, { groupKey: "pinned", showContext: true, draggable: true }));
        }
      }
    }

    // 2. Main unpinned groups
    if (vm.mode === "activity" || vm.mode === "status") {
      for (const sec of vm.statusSections) {
        const collapsed = !vm.searching && state.collapsed.includes(sec.key);
        rows.push(
          this.renderSectionHead(t, g, {
            id: `sec-${sec.status}`,
            label: sec.label,
            count: sec.tabs.length,
            status: sec.status,
            first: rows.length === 0,
            collapsed,
            searching: vm.searching,
            onToggle: () => updateState((s) => toggleCollapseKey(s, sec.key)),
          })
        );
        if (!collapsed) {
          for (const tab of sec.tabs) {
            rows.push(this.renderTabRow(t, g, tab, snap, state, vm, { groupKey: sec.key, showContext: true, draggable: false }));
          }
        }
      }
    } else if (vm.mode === "space") {
      for (const sec of vm.spaceSections) {
        rows.push(...this.renderSpaceSection(t, g, sec, snap, state, vm, true));
      }
    } else {
      const singleHost = snap.hosts.length === 1 && snap.hosts[0].local;
      for (const hSec of vm.hostSections) {
        const hostKey = `host:${hSec.host.key}`;
        const hostCollapsed = !singleHost && !vm.searching && state.collapsed.includes(hostKey);
        if (!singleHost) {
          rows.push(this.renderHostHead(t, g, hSec.host, hostCollapsed, vm.searching));
        }
        if (!hostCollapsed) {
          if (hSec.spaces.length === 0 && hSec.host.loading) {
            rows.push(div().px(10).py(6).text_size(12.5).text_color(t.dim).child("Loading…"));
          } else {
            for (const spSec of hSec.spaces) {
              rows.push(...this.renderSpaceSection(t, g, spSec, snap, state, vm, false));
            }
          }
        }
      }
    }

    if (vm.totalVisibleTabs === 0) {
      rows.push(
        div()
          .px(12)
          .py(20)
          .text_size(12.5)
          .text_color(t.dim)
          .child(vm.searching ? `No tabs match "${query.trim()}".` : "No matching spaces or tabs.")
      );
    }

    const banner = this.renderFilterBanner(t, snap, state, vm);
    const drawer = this.renderDisconnectedDrawer(t, g, state, vm);

    return v_flex()
      .size_full()
      .min_h(0)
      .text_size(13)
      .on_window_mouse_move((e, cx) => {
        if (e.pressed_button !== "left") this.cancelDrag(cx);
      })
      .child(this.renderSearch(t, g, query))
      .when(Boolean(banner), (el) => el.child(banner))
      .when(Boolean(vm.outsideFilterTab), (el) =>
        el.child(
          v_flex()
            .flex_none()
            .px(10)
            .pb(6)
            .border_b(1)
            .border_color(g.hairline)
            .child(div().px(9).pb(3).text_size(11).font_medium().text_color(t.dim).child("Open tab (outside filter)"))
            .child(this.renderTabRow(t, g, vm.outsideFilterTab, snap, state, vm, { groupKey: "outside", showContext: true, draggable: false }))
        )
      )
      .child(
        v_flex()
          .id("ss-scroll-list")
          .flex_1()
          .min_h(0)
          .px(10)
          .pb(10)
          .gap(2)
          .overflow_y_scrollbar()
          .mode("hover")
          .track_scroll(this.scroll)
          .on_mouse_up("left", (_e, cx) => this.cancelDrag(cx))
          .children(rows)
      )
      .when(Boolean(drawer), (el) => el.child(drawer));
  }
}
