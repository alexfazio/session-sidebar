// Unified scrollable sidebar body — Rex / Apple-native frosted macOS visual design:
// Inline Input search, filter banner, outside-filter sticky tab, Pinned section (normal + Activity),
// 1:1 Herdr Spaces -> Tabs (with colored rounded app icon tiles, Rex-style stacked tiles for
// multi-pane tabs, and Activity inset callout cards), drag-and-drop reorder, Disconnected hosts drawer,
// folded rail mode, Dock badge + setAgentOrder sync, and nextCommand() shortcut dispatch.

import { div } from "gpui-kit";
import { h_flex, v_flex, Input, InputState, ScrollHandle } from "gpui-base";
import {
  checking,
  layout,
  machines,
  nextCommand,
  run,
  setAgentOrder,
  setBadge,
  settings,
  spaces,
  window,
} from "herdr";
import { recordMainHeight } from "../lib/browser_split.js";
import { EMOJI_RE, formatTabTooltip, secondaryTabPanes, updateHostCache } from "../lib/model.js";
import {
  OVERLAY_SCROLLBAR_FADE_MS,
  OVERLAY_SCROLLBAR_HOVER_LANE_WIDTH,
  OVERLAY_SCROLLBAR_HOVER_LEAVE_MS,
  OVERLAY_SCROLLBAR_HOVER_THUMB_WIDTH,
  OVERLAY_SCROLLBAR_REST_LANE_WIDTH,
  OVERLAY_SCROLLBAR_REST_THUMB_WIDTH,
  OVERLAY_SCROLLBAR_RIGHT_INSET,
  OVERLAY_SCROLLBAR_THUMB_INSET,
  SIDEBAR_LIST_PAD_LEFT,
  SIDEBAR_LIST_PAD_RIGHT,
  computeOverlayScrollbar,
  scrollIndexForTrackPosition,
} from "../lib/scrollbar.js";
import {
  SPACE_BOTTOM_MB,
  SPACE_DRAG_AUTOSCROLL_INTERVAL_MS,
  SPACE_DRAG_THRESHOLD_PT,
  SPACE_EMPTY_NOTE_H,
  SPACE_HEAD_H,
  SPACE_HEAD_MT,
  SPACE_LIST_GAP,
  SPACE_TAB_ROW_H,
  buildLiveOrderedSections,
  commitActivitySectionDragOrder,
  commitSpaceDragMoveIndex,
  computeLiftedCardTop,
  computeSpaceDragAutoscroll,
  createSpaceDragSession,
  measureActivitySectionMetrics,
  measureSpaceSectionMetrics,
  resolvePendingSpaceOrder,
  stepSpaceDrag,
} from "../lib/space_drag.js";
import { SIDEBAR_GRID, sidebarContentWidth } from "../lib/sidebar_grid.js";
import {
  STATUS_ORDER,
  advanceRevealState,
  clearEphemeralKeys,
  createRevealState,
  effectiveCollapsedKeys,
  recordTabViewed,
  reorderPinnedIds,
  setActivityLayout,
  setCollapseKey,
  toggleActivityMode,
  toggleCollapseAllSpaces,
} from "../lib/state.js";
import {
  activeTabRevealKeys,
  buildViewModel,
  closeFallbackTabIds,
  computeTabMoveIndex,
  nextAttentionTab,
  stepActivityTab,
  stepVisibleTab,
  tabAgeForSort,
  updateActivityNavAnchor,
} from "../lib/view_model.js";
import {
  closeTabWithConfirm,
  collectSnapshot,
  ensureSpaceColors,
  markTabSeen,
  openHostMenu,
  openInboxPopover,
  openPicker,
  openPinnedMenu,
  openSpaceMenu,
  openTabMenu,
  openViewMenu,
  readHostCache,
  readQuery,
  readRevealSeq,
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
  fadeEdgeMask,
  glassPalette,
  highlightedText,
  letterMark,
  lettersOn,
  markFill,
  ownIcon,
  sectionStatusDot,
  spaceMark,
  statusColor,
  statusMark,
} from "./icons.js";
import { renderFooterBar, renderMachinesDropup } from "./footer.js";
import { renderLiquidGlassBackdrop } from "./liquid_glass.js";
import { DEFAULT_SIDEBAR_WIDTH, toggleSidebar } from "./sidebar_layout.js";
import { renderActivitySpaceCard } from "./space_card.js";
import { renderActivitySectionDragCard, renderSpaceDragCard } from "./space_drag_card.js";
import { SidebarWatcher } from "./watcher.js";

const RAIL_CELL = 38;
const DEFAULT_TERMINAL_FONT_SIZE = 14;
const MIN_TERMINAL_FONT_SIZE = 8;
const MAX_TERMINAL_FONT_SIZE = 32;

function stepTerminalFontSize(delta) {
  const l = layout();
  if (!l || typeof l !== "object") return;
  const current = Number(l.font_size ?? settings()?.font_size ?? DEFAULT_TERMINAL_FONT_SIZE);
  const base = Number.isFinite(current) ? current : DEFAULT_TERMINAL_FONT_SIZE;
  const next = delta === 0
    ? DEFAULT_TERMINAL_FONT_SIZE
    : Math.max(MIN_TERMINAL_FONT_SIZE, Math.min(MAX_TERMINAL_FONT_SIZE, Math.round((base + delta) * 2) / 2));
  if (Math.abs((l.font_size ?? 0) - next) < 0.01) return;
  l.font_size = next;
  run("layout.set", { layout: l });
}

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
    return { headline: "Failed", color: statusColor(t, "failed") };
  }
  return null;
}

function activePillBackdrop(g, { width, height, isCard, hasCallout }) {
  const radius = !isCard ? height / 2 : hasCallout ? 14 : 16;
  return div()
    .absolute()
    .inset(-1)
    .children(renderLiquidGlassBackdrop(g, { width, height, radius, isCard, hasCallout }));
}

export class SidebarBody {
  constructor(cx) {
    this.scroll = ScrollHandle.new();
    this.railScroll = ScrollHandle.new();
    this.hoveredRow = null;
    this.hoveredSection = null;
    this.hoveredSpace = null;
    this.hoveredActivitySpace = null;
    this.hoveredHost = null;
    this.drag = null;      // { kind: "tab" | "pinned", id, spaceId? }
    this.dragOver = null;  // { id, after: boolean }
    this.spaceDrag = null;
    this.spaceDragSections = new Map();
    this.spaceDragGen = 0;
    this.spaceDragAutoscrollActive = false;
    this.pendingSpaceOrder = null;
    this.scrollViewportBounds = null;
    this.bodyRootBounds = null;
    this.renderedRowMetrics = [];
    this.activityRowHeights = new Map();
    this.dragFocus = cx.focus_handle();
    this.lastBadge = undefined;
    this.lastRecordedActiveTabId = null;
    this.activityNavAnchor = null;
    this.lastActiveCloseTrack = null;
    this.revealState = createRevealState();
    this.revealRenderGen = 0;
    this.searchFocused = false;
    this.machinesOpen = false;
    this.machinesHoveredIdx = -1;
    this.machinesDismissedAt = 0;
    this.machinesFocus = cx.focus_handle();
    this.scrollbarVisible = false;
    this.scrollbarHovered = false;
    this.scrollbarDragging = false;
    this.scrollbarFadeGen = 0;
    this.scrollbarSyncGen = 0;
    this.scrollbarTrackBounds = null;
    this.scrollbarItemCount = 0;
    this.scrollbarLastThumbH = 28;
    this.currentSidebarWidth = DEFAULT_SIDEBAR_WIDTH;
    this.activePillSizes = new Map();
    this.watcher = new SidebarWatcher(cx);

    const initialQuery = readQuery();
    this.input = InputState.new({ placeholder: "Filter", value: initialQuery });
    this.input.on("change", (_e, c) => {
      writeQuery(this.input.value());
      c.notify();
    });
    this.input.on("focus", (_e, c) => {
      this.searchFocused = true;
      this.machinesOpen = false;
      this.machinesHoveredIdx = -1;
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
    this.scrollbarFadeGen++;
    this.scrollbarSyncGen++;
    this.spaceDragGen++;
    this.watcher.close();
  }

  scheduleScrollbarHide(cx, delayMs = OVERLAY_SCROLLBAR_FADE_MS) {
    const gen = ++this.scrollbarFadeGen;
    cx.timer.after(delayMs, (c) => {
      if (gen !== this.scrollbarFadeGen || this.scrollbarHovered || this.scrollbarDragging) return;
      if (!this.scrollbarVisible) return;
      this.scrollbarVisible = false;
      c.notify();
    });
  }

  handleSidebarScroll(cx) {
    if (checking()) return;
    if (!this.scrollbarVisible) this.scrollbarVisible = true;
    this.scheduleScrollbarHide(cx, OVERLAY_SCROLLBAR_FADE_MS);
    cx.notify();
    const syncGen = ++this.scrollbarSyncGen;
    cx.timer.after(18, (c) => {
      if (syncGen !== this.scrollbarSyncGen) return;
      c.notify();
    });
  }

  scrollListToTrackY(localY, trackHeight, thumbHeight, cx) {
    const idx = scrollIndexForTrackPosition({
      localY,
      trackHeight,
      thumbHeight,
      itemCount: this.scrollbarItemCount,
    });
    if (idx === null) return;
    this.scroll.scroll_to_item(idx);
    this.scrollbarVisible = true;
    this.scheduleScrollbarHide(cx, OVERLAY_SCROLLBAR_FADE_MS);
    cx.notify();
  }

  renderOverlayScrollbar(g) {
    const viewport = this.scroll.viewport_size();
    const content = this.scroll.content_size();
    const offset = this.scroll.offset();
    const trackInset = 3;
    const trackHeight = Math.max(0, (viewport?.height ?? 0) - trackInset * 2);
    const geom = computeOverlayScrollbar({
      offsetY: offset?.y ?? 0,
      contentHeight: content?.height ?? 0,
      viewportHeight: viewport?.height ?? 0,
      trackHeight,
    });
    if (!geom) return null;

    this.scrollbarLastThumbH = geom.thumbHeight;
    const expanded = this.scrollbarHovered || this.scrollbarDragging;
    const shown = this.scrollbarVisible || expanded;
    const thumbW = expanded ? OVERLAY_SCROLLBAR_HOVER_THUMB_WIDTH : OVERLAY_SCROLLBAR_REST_THUMB_WIDTH;
    const laneW = expanded ? OVERLAY_SCROLLBAR_HOVER_LANE_WIDTH : OVERLAY_SCROLLBAR_REST_LANE_WIDTH;

    return div()
      .id("ss-overlay-scrollbar")
      .absolute()
      .top(trackInset)
      .bottom(trackInset)
      .right(OVERLAY_SCROLLBAR_RIGHT_INSET)
      .w(laneW)
      .rounded_full()
      .when(expanded, (el) => el.bg(g.scrollbarTrackHover).border_1().border_color(g.scrollbarTrackBorder))
      .opacity(shown ? 1 : 0)
      .transition("opacity", { duration: 180, easing: "ease-out" })
      .cursor_pointer()
      .on_hover((over, cx) => {
        if (this.scrollbarHovered === over) return;
        this.scrollbarHovered = over;
        if (over) {
          this.scrollbarFadeGen++;
        } else if (!this.scrollbarDragging && this.scrollbarVisible) {
          this.scheduleScrollbarHide(cx, OVERLAY_SCROLLBAR_HOVER_LEAVE_MS);
        }
        cx.notify();
      })
      .on_mouse_down("left", (e, cx) => {
        cx.stop_propagation();
        const zoom = settings()?.zoom || 1;
        if (e.bounds) {
          this.scrollbarTrackBounds = {
            top: e.bounds.y / zoom,
            height: Math.max(1, e.bounds.height / zoom),
          };
        }
        this.scrollbarDragging = true;
        this.scrollbarFadeGen++;
        const localY = (e.local_position?.y ?? 0) / zoom;
        const h = this.scrollbarTrackBounds?.height ?? trackHeight;
        this.scrollListToTrackY(localY, h, geom.thumbHeight, cx);
      })
      .on_mouse_up("left", (_e, cx) => {
        if (!this.scrollbarDragging) return;
        this.scrollbarDragging = false;
        this.scheduleScrollbarHide(cx, OVERLAY_SCROLLBAR_HOVER_LEAVE_MS);
        cx.notify();
      })
      .child(
        div()
          .absolute()
          .top(geom.thumbTop)
          .right(OVERLAY_SCROLLBAR_THUMB_INSET)
          .w(thumbW)
          .h(geom.thumbHeight)
          .rounded_full()
          .bg(expanded ? g.scrollbarThumbHover : g.scrollbarThumb)
          .border_1()
          .border_color(g.scrollbarThumbBorder)
      );
  }

  closeMachinesDropup(cx, { markDismissed = false } = {}) {
    if (!this.machinesOpen) return;
    this.machinesOpen = false;
    this.machinesHoveredIdx = -1;
    if (markDismissed) this.machinesDismissedAt = Date.now();
    cx?.notify();
  }

  toggleMachinesDropup(cx) {
    if (this.machinesOpen) {
      this.closeMachinesDropup(cx);
      return;
    }
    // Ignore the same-press bubble after on_mouse_down_out already folded the menu on this click.
    if (Date.now() - this.machinesDismissedAt < 150) {
      this.machinesDismissedAt = 0;
      return;
    }
    this.machinesOpen = true;
    this.machinesHoveredIdx = -1;
    this.machinesFocus.focus();
    cx.notify();
  }

  toggleCollapsedGroup(key, currentlyCollapsed) {
    this.revealState = clearEphemeralKeys(this.revealState, [key]);
    updateState((s) => setCollapseKey(s, key, !currentlyCollapsed));
  }

  handleCommand(cmd, cx) {
    if (cmd === "refresh") {
      return;
    }
    if (cmd === "clear_peek") {
      this.revealState = clearEphemeralKeys(this.revealState);
      return;
    }
    if (this.machinesOpen) {
      this.machinesOpen = false;
      this.machinesHoveredIdx = -1;
    }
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
      case "toggle_activity_layout":
        updateState((s) => setActivityLayout(s, s.activityLayout === "space" ? "tab" : "space", { activate: true }));
        break;
      case "open_view_menu":
        openViewMenu();
        break;
      case "open_inbox":
        openInboxPopover();
        break;
      case "open_picker":
        openPicker();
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
      case "next_tab":
      case "prev_tab": {
        const dir = cmd === "next_tab" ? 1 : -1;
        if (vm.mode === "activity" || vm.mode === "status") {
          const anchor = updateActivityNavAnchor(this.activityNavAnchor, vm.activityNavEntries, snap.activeTabId);
          const target = stepActivityTab(vm.activityNavEntries, snap.activeTabId, anchor, dir);
          if (target) {
            this.activityNavAnchor = updateActivityNavAnchor(null, vm.activityNavEntries, target.id);
            selectTab(target);
          }
        } else if (vm.mode === "none") {
          const target = stepVisibleTab(vm.visibleNavEntries, snap.activeTabId, dir);
          if (target) selectTab(target);
        } else {
          run(dir > 0 ? "tab.next" : "tab.prev");
        }
        break;
      }
      case "toggle_collapse_all":
        if (vm.mode !== "none") {
          this.revealState = clearEphemeralKeys(this.revealState);
          updateState((s) => toggleCollapseAllSpaces(s, snap.spaces.map((sp) => sp.id)));
        }
        break;
      case "reopen_closed":
        reopenLastClosedTab(snap);
        break;
      case "close_pane":
        if (!activeTab || (activeTab.panes?.length ?? 0) > 1) {
          run("pane.close");
        } else {
          closeTabWithConfirm(activeTab, { anchor: this.activityNavAnchor });
        }
        break;
      case "close_tab":
        if (activeTab) {
          closeTabWithConfirm(activeTab, { anchor: this.activityNavAnchor });
        } else {
          run("tab.close");
        }
        break;
      case "toggle_rail":
        toggleSidebar();
        break;
      case "font_zoom_in":
        stepTerminalFontSize(1);
        break;
      case "font_zoom_out":
        stepTerminalFontSize(-1);
        break;
      case "font_zoom_reset":
        stepTerminalFontSize(0);
        break;
      case "focus":
        this.input.focus();
        break;
      default:
        break;
    }
    cx.notify();
  }

  cancelSpaceDrag(cx) {
    if (!this.spaceDrag) return;
    this.spaceDrag = null;
    this.spaceDragAutoscrollActive = false;
    this.spaceDragGen++;
    cx?.notify();
  }

  getSpaceDragSections(drag) {
    if (!drag?.scopeKey) return [];
    return this.spaceDragSections.get(drag.scopeKey) ?? [];
  }

  syncSpaceDragAutoscroll(cx) {
    if (checking() || !cx || !this.spaceDrag?.active) {
      this.spaceDragAutoscrollActive = false;
      this.spaceDragGen++;
      return;
    }
    const viewportTop = this.scrollViewportBounds?.top ?? 0;
    const viewportHeight = this.scroll.viewport_size()?.height ?? this.scrollViewportBounds?.height ?? 0;
    const contentHeight = this.scroll.content_size()?.height ?? 0;
    const offsetY = this.scroll.offset()?.y ?? 0;
    const step = computeSpaceDragAutoscroll({
      pointerY: this.spaceDrag.currentPointerY,
      viewportTop,
      viewportHeight,
      offsetY,
      contentHeight,
      rowMetrics: this.renderedRowMetrics,
    });
    if (!step) {
      if (this.spaceDragAutoscrollActive) {
        this.spaceDragAutoscrollActive = false;
        this.spaceDragGen++;
      }
      return;
    }
    if (this.spaceDragAutoscrollActive) return;

    this.spaceDragAutoscrollActive = true;
    const gen = ++this.spaceDragGen;
    const tick = (c) => {
      if (gen !== this.spaceDragGen || !this.spaceDrag?.active) {
        this.spaceDragAutoscrollActive = false;
        return;
      }
      const vTop = this.scrollViewportBounds?.top ?? 0;
      const vH = this.scroll.viewport_size()?.height ?? this.scrollViewportBounds?.height ?? 0;
      const cH = this.scroll.content_size()?.height ?? 0;
      const curOff = this.scroll.offset()?.y ?? 0;
      const nextStep = computeSpaceDragAutoscroll({
        pointerY: this.spaceDrag.currentPointerY,
        viewportTop: vTop,
        viewportHeight: vH,
        offsetY: curOff,
        contentHeight: cH,
        rowMetrics: this.renderedRowMetrics,
      });
      if (!nextStep) {
        this.spaceDragAutoscrollActive = false;
        return;
      }
      this.scroll.scroll_to_item(nextStep.targetIndex);
      this.handleSidebarScroll(c);
      const updated = stepSpaceDrag(this.spaceDrag, {
        pointerY: this.spaceDrag.currentPointerY,
        scrollY: this.scroll.offset()?.y ?? curOff,
        sections: this.getSpaceDragSections(this.spaceDrag),
      });
      if (updated.drag) this.spaceDrag = updated.drag;
      c.notify();
      c.timer.after(SPACE_DRAG_AUTOSCROLL_INTERVAL_MS, tick);
    };
    cx.timer.after(SPACE_DRAG_AUTOSCROLL_INTERVAL_MS, tick);
  }

  cancelDrag(cx) {
    let changed = false;
    if (this.drag) {
      this.drag = null;
      this.dragOver = null;
      changed = true;
    }
    if (this.spaceDrag) {
      this.spaceDrag = null;
      this.spaceDragAutoscrollActive = false;
      this.spaceDragGen++;
      changed = true;
    }
    if (changed) cx?.notify();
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

    if (vm.mode === "activity" || vm.mode === "status") {
      this.activityNavAnchor = updateActivityNavAnchor(this.activityNavAnchor, vm.activityNavEntries, snap.activeTabId);
    } else {
      this.activityNavAnchor = null;
    }

    // If the previously active tab closed implicitly (e.g. typing `exit` or native close),
    // redirect focus to its saved next/previous neighbor so triage position is never lost.
    const prevTrack = this.lastActiveCloseTrack;
    if (prevTrack && !snap.tabsById.has(prevTrack.tabId)) {
      this.lastActiveCloseTrack = null;
      if (snap.hostsByKey.get(prevTrack.hostKey)?.online) {
        let fallback = null;
        for (const id of prevTrack.fallbackIds) {
          const cand = snap.tabsById.get(id);
          if (cand && !cand.offline) {
            fallback = cand;
            break;
          }
        }
        if (fallback && fallback.id !== snap.activeTabId) {
          selectTab(fallback);
        }
      }
    }
    const activeTabNow = snap.activeTabId ? snap.tabsById.get(snap.activeTabId) : null;
    if (activeTabNow && !activeTabNow.offline) {
      if (activeTabNow.id !== this.lastRecordedActiveTabId) {
        const wasInitial = this.lastRecordedActiveTabId === null;
        this.lastRecordedActiveTabId = activeTabNow.id;
        const allHostsReady = this.watcher.machinesLoaded && snap.hosts.every((h) => h.online && !h.loading);
        const pruneIds = allHostsReady ? new Set(snap.tabsById.keys()) : null;
        if (!wasInitial || activeTabNow.viewedAt === null) {
          updateState((s) => recordTabViewed(s, activeTabNow.id, Date.now(), pruneIds));
        }
      }
      this.lastActiveCloseTrack = {
        tabId: activeTabNow.id,
        hostKey: activeTabNow.hostKey,
        fallbackIds: closeFallbackTabIds(vm, activeTabNow.id, this.activityNavAnchor, snap),
      };
    } else {
      this.lastActiveCloseTrack = null;
    }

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
      .id("ss-search-box")
      .h(28)
      .flex_1()
      .min_w(82)
      .px(9)
      .gap(5.5)
      .items_center()
      .rounded_full()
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
      .child(ownIcon("search", 13).flex_none().text_color(t.dim))
      .child(Input.new(this.input).flex_1().h_full().min_w(0).text_size(12).text_color(t.foreground))
      .when(Boolean(query), (el) =>
        el.child(
          h_flex()
            .id("ss-search-clear")
            .size(16)
            .flex_none()
            .rounded_full()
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
            .child(ownIcon("xmark", 10.5))
        )
      );
  }

  renderFilterBanner(t, snap, state, vm) {
    if (!vm.nonDefaultFilters) return null;
    const g = glassPalette(t);
    const parts = [];
    if (state.hostsFilter && state.hostsFilter.length < snap.hosts.length) {
      parts.push(`${state.hostsFilter.length}/${snap.hosts.length} hosts`);
    }
    const statusCount = state.statusFilter ? state.statusFilter.length : STATUS_ORDER.length;
    const totalChoices = STATUS_ORDER.length + 1;
    const checkedChoices = statusCount + (state.showPinnedInActivity ? 1 : 0);
    if (checkedChoices < totalChoices) {
      parts.push(`${checkedChoices}/${totalChoices} statuses`);
    }
    if (!parts.length) return null;

    return h_flex()
      .mx(SIDEBAR_GRID.outerX)
      .mb(6)
      .px(SIDEBAR_GRID.headerPadX)
      .h(26)
      .flex_none()
      .items_center()
      .justify_between()
      .rounded(8)
      .bg(t.accent + (g.dark ? "22" : "14"))
      .border_1()
      .border_color(t.accent + (g.dark ? "38" : "28"))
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
          .on_click((_e, cx) => {
            updateState((s) => ({ ...s, hostsFilter: null, statusFilter: null, showPinnedInActivity: true }));
            cx.notify();
          })
          .child("Reset")
      );
  }

  recordActivityRowHeight(key, height) {
    if (!key || !Number.isFinite(height) || height <= 0) return;
    const h = Math.round(height);
    if (this.activityRowHeights.get(key) === h) return;
    if (this.activityRowHeights.size > 128) this.activityRowHeights.clear();
    this.activityRowHeights.set(key, h);
  }

  estimateActivityTabHeight(tab) {
    const hasCallout = tab.status === "blocked" || tab.status === "failed";
    const hasDetail = hasCallout && Boolean(distinctDetail(tab.title, tab.summary));
    const key = `tab:${tab.id}:${hasCallout ? 1 : 0}:${hasDetail ? 1 : 0}`;
    return {
      key,
      height: this.activityRowHeights.get(key) ?? (hasCallout ? (hasDetail ? 84 : 69) : 42),
    };
  }

  estimateActivitySpaceGroupHeight(group, groupFolded, firstInSection) {
    if (!group.isCard) return this.estimateActivityTabHeight(group.tabs[0]);
    const key = `card:${group.key}:${groupFolded ? "f" : group.tabs.length}:${firstInSection ? 1 : 0}`;
    const cached = this.activityRowHeights.get(key);
    if (cached) return { key, height: cached };
    const headH = 22 + (firstInSection ? 2 : 6) + (groupFolded ? 2 : 4);
    if (groupFolded) return { key, height: headH };
    let bodyH = 4; // mb(4)
    for (let i = 0; i < group.tabs.length; i++) {
      const tb = group.tabs[i];
      const hasCallout = tb.status === "blocked" || tb.status === "failed";
      const hasDetail = hasCallout && Boolean(distinctDetail(tb.title, tb.summary));
      bodyH += (hasCallout ? (hasDetail ? 86 : 72) : 44) + (i > 0 ? 2 : 0);
    }
    return { key, height: headH + bodyH };
  }

  renderSectionHead(t, g, { id, label, count, icon = null, status = null, first = false, collapsed, searching, onToggle, onRightClick, activitySectionId = null, sectionKey = null }) {
    const dot = status ? sectionStatusDot(t, status) : null;
    const leadingMark = icon ?? dot;
    const spaceDragActive = Boolean(this.spaceDrag?.active);
    const isHovered = !spaceDragActive && this.hoveredSection === id;
    let el = h_flex()
      .id(id)
      .mt(first ? 2 : 10)
      .mb(1)
      .h(SPACE_HEAD_H)
      .pl(SIDEBAR_GRID.headerPadX)
      .pr(SIDEBAR_GRID.headerPadX)
      .gap(6)
      .flex_none()
      .items_center()
      .rounded(7)
      .text_size(11)
      .when(!spaceDragActive, (h) => h.cursor_pointer())
      .on_hover((over, cx) => {
        if (this.spaceDrag?.active) return;
        if (over) this.hoveredSection = id;
        else if (this.hoveredSection === id) this.hoveredSection = null;
        cx.notify();
      })
      .when(Boolean(leadingMark), (h) =>
        h.child(
          h_flex()
            .w(14)
            .flex_none()
            .items_center()
            .justify_center()
            .child(leadingMark)
        )
      )
      .child(div().flex_initial().min_w(0).font_semibold().truncate().text_color(g.sectionText).child(label))
      .child(div().flex_none().text_size(10.5).font_medium().text_color(t.dim).opacity(0.82).child(String(count)))
      .child(div().flex_1())
      .child(
        h_flex()
          .id(`sec-chev-${id}`)
          .w(18)
          .h(22)
          .flex_none()
          .items_center()
          .justify_center()
          .text_color(g.sectionText)
          .opacity(isHovered ? 1 : 0)
          .transition("opacity", { duration: 150, easing: "ease-out" })
          .when(isHovered, (chev) => chev.hover((s) => s.text_color(t.foreground)))
          .child(ownIcon(collapsed ? "chevron-right" : "chevron-down", 16))
      );

    if (activitySectionId) {
      el = el.on_mouse_down("left", (e) => {
        this.drag = null;
        this.dragOver = null;
        const zoom = settings()?.zoom || 1;
        const startPointerY = (e.position?.y ?? 0) / zoom;
        const startHeaderWindowY = e.bounds ? e.bounds.y / zoom : startPointerY - SPACE_HEAD_H / 2;
        const startScrollY = this.scroll.offset()?.y ?? 0;
        const sections = this.spaceDragSections.get("__activity__") ?? [];
        this.spaceDrag = {
          ...createSpaceDragSession({
            spaceId: activitySectionId,
            machine: null,
            collapsed,
            searching,
            startPointerY,
            startHeaderWindowY,
            startScrollY,
            sections,
          }),
          scopeKey: "__activity__",
          kind: "activity-section",
          sectionKey: sectionKey ?? (activitySectionId === "pinned" ? "sec:pinned" : `status:${activitySectionId}`),
        };
      });
    } else {
      el = el.on_click((_e, cx) => {
        if (!searching) {
          onToggle(cx);
          cx.notify();
        }
      });
    }

    if (onRightClick) {
      el = el.on_mouse_down("right", (e, cx) => {
        cx.stop_propagation();
        onRightClick(e, cx);
      });
    }
    return el;
  }

  renderInsetCallout(t, g, status, title, summary, active = false) {
    const meta = activityCalloutMeta(t, status);
    if (!meta) return null;
    const detail = distinctDetail(title, summary);
    const boxBg = active ? g.insetSelectedBg : g.insetBg;
    const detailFade = fadeEdgeMask(boxBg, 18, 14);
    return v_flex()
      .mt(3)
      .px(8)
      .py(5)
      .gap(1)
      .rounded(7)
      .bg(boxBg)
      .child(div().text_size(11.5).line_height("14px").font_semibold().text_color(meta.color).child(meta.headline))
      .when(Boolean(detail), (box) =>
        box.child(
          div()
            .relative()
            .min_w(0)
            .h(14)
            .overflow_hidden()
            .child(div().whitespace_nowrap().text_size(11.5).line_height("14px").text_color(t.muted).child(detail))
            .when(Boolean(detailFade), (el) => el.child(detailFade))
        )
      );
  }

  renderTabRow(t, g, tab, snap, state, vm, { groupKey, showContext, draggable, inDragCard = false, measureKey = null }) {
    const isPinned = vm.effectivePinnedIds.includes(tab.id);
    const rowId = `row-${groupKey}-${tab.id}`;
    const spaceDragActive = Boolean(this.spaceDrag?.active) || inDragCard;
    const isHovered = !spaceDragActive && this.hoveredRow === rowId;
    const isDragging = this.drag && (this.drag.kind === "tab" || this.drag.kind === "pinned") && this.drag.id === tab.id;
    const isDropTarget = this.dragOver?.id === rowId;
    const dropAfter = Boolean(this.dragOver?.after);
    const detailed = vm.detailed;
    const ctxBase = tab.machine ? `${tab.spaceName} · ${tab.hostName}` : tab.spaceName;
    const ctxText = showContext ? ctxBase : "";

    const showHoverActions = isHovered && !tab.offline;
    const isTwoLine = detailed || Boolean(ctxText);
    const displayAge = tabAgeForSort(tab, vm.effectiveSortBy);

    const closeBtn = h_flex()
      .id(`close-${rowId}`)
      .size(18)
      .flex_none()
      .rounded(5)
      .items_center()
      .justify_center()
      .text_color(t.dim)
      .hover((s) => s.bg(tab.active ? g.hover : g.selected).text_color(t.foreground))
      .cursor_pointer()
      .tooltip("Close tab")
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_click((_e, cx) => {
        cx.stop_propagation();
        closeTabWithConfirm(tab, { anchor: this.activityNavAnchor });
      })
      .child(ownIcon("xmark", 11));

    // In single-line rows, gap(9) centers pinBtn (18px) at the header +/space-new axis while closeBtn replaces statusMark in place.
    const hoverActions = h_flex()
      .gap(isTwoLine ? 2 : 9)
      .flex_none()
      .items_center()
      .when(!tab.offline, (el) =>
        el
          .child(
            h_flex()
              .id(`pin-${rowId}`)
              .size(18)
              .flex_none()
              .rounded(5)
              .items_center()
              .justify_center()
              .text_color(t.dim)
              .hover((s) => s.bg(tab.active ? g.hover : g.selected).text_color(t.foreground))
              .cursor_pointer()
              .tooltip(isPinned ? "Unpin" : "Pin to top")
              .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
              .on_click((_e, cx) => {
                cx.stop_propagation();
                this.hoveredRow = null;
                toggleTabPin(tab, vm.effectivePinnedIds);
                cx.notify();
              })
              .child(ownIcon(isPinned ? "pin-off" : "pin", 11.5))
          )
          .child(closeBtn)
      );

    const applyDragHandlers = (el) => {
      if (!draggable || tab.offline) {
        return el.on_click(() => selectTab(tab));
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
          const after = (e.local_position?.y ?? 0) > (detailed ? 22 : 15);
          if (this.dragOver?.id !== rowId || this.dragOver?.after !== after) {
            this.dragOver = { id: rowId, after };
            cx.notify();
          }
        })
        .on_mouse_up("left", (_e, cx) => {
          if (this.spaceDrag) return;
          const activeDrag = this.drag;
          const over = this.dragOver;
          this.drag = null;
          this.dragOver = null;
          if (!activeDrag) return;
          cx.stop_propagation();
          if (activeDrag.id === tab.id) {
            selectTab(tab);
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

    const lead = tab.leadPane ?? tab.panes[0] ?? null;
    const stackPrograms = secondaryTabPanes(tab).map((p) => p.program);
    const callout = detailed ? this.renderInsetCallout(t, g, tab.status, tab.title, tab.summary, tab.active) : null;
    const titleColor = (tab.active || tab.status === "blocked" || tab.status === "failed" || detailed)
      ? g.tabTextStrong
      : g.tabText;
    const titleWeight = tab.active ? "semibold" : true;

    const showActivitySpinner = detailed && tab.status === "working";
    const maxTitleCharsForPath = showHoverActions ? 16 : showActivitySpinner ? 19 : 22;
    const showPath = detailed && Boolean(tab.displayPath) && tab.title.length <= maxTitleCharsForPath;
    const rowBg = tab.active ? g.rowActiveBg : inDragCard ? g.dragCardFadeBg : isHovered ? g.rowHoverBg : g.rowBg;
    const line1H = isTwoLine ? 17 : 20;
    const line1Fade = fadeEdgeMask(rowBg, 22, line1H);
    const line2Fade = fadeEdgeMask(rowBg, 18, 15);

    const isCard = isTwoLine || Boolean(callout);
    const applyRowRadius = (el) => (
      !isCard
        ? el.rounded_full()
        : callout
          ? el.rounded(14)
          : el.rounded(16)
    );
    const measuredActive = tab.active ? this.activePillSizes.get(rowId) : null;
    const pillWidth = measuredActive?.w ?? sidebarContentWidth(this.currentSidebarWidth);
    const pillHeight = measuredActive?.h ?? (callout ? 78 : isTwoLine ? 44 : 30);

    const base = applyRowRadius(
      h_flex()
        .id(rowId)
        .relative()
        .min_h(callout ? 44 : isTwoLine ? 42 : 30)
        .pl(SIDEBAR_GRID.tabRowPadX)
        .pr(SIDEBAR_GRID.tabRowPadX)
        .py(4)
        .gap(8)
        .flex_none()
        .border_1()
        .border_color("#00000000")
        .items_start()
    )
      .when(!tab.active && !spaceDragActive, (el) => el.hover((s) => s.bg(g.rowHoverBg)))
      .when(tab.offline, (el) => el.opacity(0.54))
      .when(isDragging, (el) => el.opacity(0.4))
      .transition("opacity", { duration: 120, easing: "ease-out" })
      .when(!spaceDragActive, (el) => el.cursor_pointer())
      .tooltip(formatTabTooltip(tab))
      .when(tab.active || Boolean(measureKey && !inDragCard), (el) =>
        el.on_size_change(({ width, height }, cx) => {
          const zoom = settings()?.zoom || 1;
          const w = Math.round(width / zoom);
          const h = Math.round(height / zoom);
          if (measureKey && !inDragCard) this.recordActivityRowHeight(measureKey, h);
          if (!tab.active) return;
          const prev = this.activePillSizes.get(rowId);
          if (prev && prev.w === w && prev.h === h) return;
          if (this.activePillSizes.size > 32) this.activePillSizes.clear();
          this.activePillSizes.set(rowId, { w, h });
          cx.notify();
        })
      )
      .on_hover((over, cx) => {
        if (this.spaceDrag?.active) return;
        if (over) this.hoveredRow = rowId;
        else if (this.hoveredRow === rowId) this.hoveredRow = null;
        cx.notify();
      })
      .on_mouse_down("right", (_e, cx) => {
        cx.stop_propagation();
        openTabMenu(tab, groupKey);
      })
      .when(tab.active, (el) =>
        el.child(activePillBackdrop(g, { width: pillWidth, height: pillHeight, isCard, hasCallout: Boolean(callout) }))
      )
      .child(
        div()
          .pt(isTwoLine ? 4 : 2)
          .child(
            appTile(lead?.program, tab.status, t, {
              showDot: true,
              dotRing: tab.active ? g.dotRingSelected : inDragCard ? g.dragCardFadeBg : g.dotRing,
              stackPrograms,
            })
          )
      )
      .child(
        v_flex()
          .flex_1()
          .min_w(0)
          .gap(isTwoLine ? 0 : 1)
          .child(
            h_flex()
              .min_w(0)
              .h(line1H)
              .gap(5)
              .items_center()
              .child(
                h_flex()
                  .relative()
                  .flex_1()
                  .min_w(0)
                  .h(line1H)
                  .gap(5)
                  .items_center()
                  .overflow_hidden()
                  .child(
                    highlightedText(t, tab.title, vm.query, titleColor, titleWeight, { nowrap: true })
                      .text_size(12.5)
                  )
                  .when(showPath, (el) =>
                    el.child(
                      div()
                        .flex_none()
                        .whitespace_nowrap()
                        .text_size(12)
                        .text_color(t.dim)
                        .child(tab.displayPath)
                    )
                  )
                  .when(Boolean(line1Fade), (el) => el.child(line1Fade))
              )
              .when(showHoverActions, (el) => el.child(hoverActions))
              .when(!showHoverActions, (el) =>
                el.when(!detailed || showActivitySpinner, (s) =>
                  s.child(
                    h_flex()
                      .w(18)
                      .flex_none()
                      .items_center()
                      .justify_center()
                      .child(statusMark(t, tab.status, false))
                  )
                )
              )
          )
          .when(isTwoLine, (el) =>
            el.child(
              h_flex()
                .min_w(0)
                .h(15)
                .gap(5)
                .items_center()
                .child(
                  div()
                    .relative()
                    .flex_1()
                    .min_w(0)
                    .h(15)
                    .overflow_hidden()
                    .child(
                      div()
                        .whitespace_nowrap()
                        .text_size(11.5)
                        .line_height("15px")
                        .text_color(t.dim)
                        .child(ctxText || distinctDetail(tab.title, tab.summary) || "")
                    )
                    .when(Boolean(line2Fade), (fadeEl) => fadeEl.child(line2Fade))
                )
                .when(Boolean(displayAge), (sub) =>
                  sub.child(div().flex_none().text_size(11).line_height("15px").text_color(t.dim).opacity(0.85).child(displayAge))
                )
            )
          )
          .when(Boolean(callout), (el) => el.child(callout))
      );

    let container = applyDragHandlers(base);

    if (isDropTarget) {
      container = container.child(
        div()
          .absolute()
          .left(12)
          .right(12)
          .h(2)
          .rounded_full()
          .bg(t.accent)
          .when(dropAfter, (l) => l.bottom(0))
          .when(!dropAfter, (l) => l.top(0))
      );
    }
    return container;
  }

  renderSpaceSection(t, g, sec, snap, state, vm, collapsedSet, showHostTag, scopeKey) {
    const { space: sp, host, tabs, allPinned } = sec;
    const key = `space:${sp.id}`;
    const holdsOutsideActive = Boolean(vm.outsideFilterTabId && tabs.some((tb) => tb.id === vm.outsideFilterTabId));
    const collapsed = typeof sec.collapsed === "boolean"
      ? sec.collapsed
      : !vm.searching && !holdsOutsideActive && collapsedSet.has(key);
    const spaceDragActive = Boolean(this.spaceDrag?.active);
    const isLifted = spaceDragActive && this.spaceDrag.spaceId === sp.id;
    const metrics = measureSpaceSectionMetrics({ collapsed, tabCount: tabs.length });

    // While lifted into the floating Rex container card, keep an exact-height invisible slot
    // in ss-scroll-list so sibling groups displace live without scrollbar or index jitter.
    if (isLifted) {
      return {
        rows: metrics.rowHeights.map((h, i) => div().id(`sp-slot-${sp.id}-${i}`).h(h).flex_none()),
        rowHeights: metrics.rowHeights,
        collapsed,
        isLifted: true,
      };
    }

    const fill = markFill(t, sp.color);
    const emoji = EMOJI_RE.exec(sp.name ?? "")?.[0];
    const displayName = emoji ? sp.name.slice(emoji.length).trimStart() : sp.name;
    const isHovered = !spaceDragActive && this.hoveredSpace === sp.id;
    const mark = spaceMark(t, sp, fill);

    const head = h_flex()
      .id(`sp-head-${sp.id}`)
      .relative()
      .mt(SPACE_HEAD_MT)
      .mb(0)
      .h(SPACE_HEAD_H)
      .pl(SIDEBAR_GRID.headerPadX)
      .pr(SIDEBAR_GRID.headerPadX)
      .gap(5)
      .flex_none()
      .items_center()
      .rounded(7)
      .text_size(11)
      .when(sp.offline, (el) => el.opacity(0.54))
      .when(!spaceDragActive, (el) => el.cursor_pointer())
      .on_hover((over, cx) => {
        if (this.spaceDrag?.active) return;
        if (over) this.hoveredSpace = sp.id;
        else if (this.hoveredSpace === sp.id) this.hoveredSpace = null;
        cx.notify();
      })
      .on_mouse_down("left", (e) => {
        this.drag = null;
        this.dragOver = null;
        const zoom = settings()?.zoom || 1;
        const startPointerY = (e.position?.y ?? 0) / zoom;
        const startHeaderWindowY = e.bounds ? e.bounds.y / zoom : startPointerY - SPACE_HEAD_H / 2;
        const startScrollY = this.scroll.offset()?.y ?? 0;
        const sections = this.spaceDragSections.get(scopeKey) ?? [];
        this.spaceDrag = {
          ...createSpaceDragSession({
            spaceId: sp.id,
            machine: sp.machine,
            collapsed,
            searching: vm.searching,
            startPointerY,
            startHeaderWindowY,
            startScrollY,
            sections,
          }),
          scopeKey,
        };
      })
      .on_mouse_down("right", (_e, cx) => {
        cx.stop_propagation();
        openSpaceMenu(sp);
      })
      .when(Boolean(mark), (el) => el.child(mark))
      .child(highlightedText(t, displayName, vm.query, g.dark && sp.active ? g.hostText : g.sectionText, "semibold").flex_initial().min_w(0).truncate())
      .when(showHostTag && !host.local, (el) =>
        el.child(div().flex_initial().min_w(0).truncate().text_size(10.5).text_color(t.dim).opacity(0.65).child(`· ${host.name}`))
      )
      .child(div().flex_1())
      // Aligned to tab row columns: slot 1 (w=22) centered at E-56px (Pin), slot 2 (w=18) centered at E-29px (Close / status).
      .child(
        h_flex()
          .gap(7)
          .flex_none()
          .items_center()
          .child(
            div()
              .relative()
              .w(22)
              .h(22)
              .flex_none()
              .when(host.online, (slot) =>
                slot.child(
                  h_flex()
                    .id(`sp-add-${sp.id}`)
                    .absolute()
                    .inset_0()
                    .rounded(6)
                    .items_center()
                    .justify_center()
                    .text_color(g.sectionText)
                    .opacity(isHovered ? 1 : 0)
                    .transition("opacity", { duration: 150, easing: "ease-out" })
                    .when(isHovered, (btn) =>
                      btn
                        .cursor_pointer()
                        .hover((s) => s.text_color(t.foreground))
                        .tooltip(`New tab in ${sp.name}`)
                        .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
                        .on_click((_e, cx) => {
                          cx.stop_propagation();
                          run("tab.new", { space: sp.id });
                        })
                    )
                    .child(ownIcon("plus-circle", 16.5))
                )
              )
          )
          .child(
            h_flex()
              .id(`sp-chev-${sp.id}`)
              .w(18)
              .h(22)
              .flex_none()
              .items_center()
              .justify_center()
              .text_color(g.sectionText)
              .opacity(isHovered ? 1 : 0)
              .transition("opacity", { duration: 150, easing: "ease-out" })
              .when(isHovered, (chev) => chev.hover((s) => s.text_color(t.foreground)))
              .child(ownIcon(collapsed ? "chevron-right" : "chevron-down", 16))
          )
      );

    if (collapsed) {
      return { rows: [head], rowHeights: metrics.rowHeights, collapsed, isLifted: false };
    }

    if (tabs.length === 0) {
      return {
        rows: [
          head,
          h_flex()
            .h(SPACE_EMPTY_NOTE_H)
            .mb(SPACE_BOTTOM_MB)
            .pl(SIDEBAR_GRID.headerPadX)
            .items_center()
            .flex_none()
            .text_size(11.5)
            .text_color(t.dim)
            .child(allPinned ? "All tabs pinned" : "No tabs"),
        ],
        rowHeights: metrics.rowHeights,
        collapsed,
        isLifted: false,
      };
    }

    const out = [head];
    for (let idx = 0; idx < tabs.length; idx++) {
      let row = this.renderTabRow(t, g, tabs[idx], snap, state, vm, {
        groupKey: key,
        showContext: false,
        draggable: state.sortBy === "manual",
      });
      if (idx === tabs.length - 1) row = row.mb(SPACE_BOTTOM_MB);
      out.push(row);
    }
    return { rows: out, rowHeights: metrics.rowHeights, collapsed, isLifted: false };
  }

  renderHostHead(t, g, host, collapsed, searching, first = false) {
    const spaceDragActive = Boolean(this.spaceDrag?.active);
    const isHovered = !spaceDragActive && this.hoveredHost === host.key;
    return h_flex()
      .id(`host-head-${host.key}`)
      .mt(first ? 2 : 16)
      .mb(1)
      .h(24)
      .pl(SIDEBAR_GRID.headerPadX)
      .pr(SIDEBAR_GRID.headerPadX)
      .gap(7)
      .flex_none()
      .items_center()
      .rounded(7)
      .text_size(12.5)
      .font_semibold()
      .text_color(g.hostText)
      .when(!host.online, (el) => el.opacity(0.55))
      .when(!spaceDragActive, (el) => el.cursor_pointer())
      .on_hover((over, cx) => {
        if (this.spaceDrag?.active) return;
        if (over) this.hoveredHost = host.key;
        else if (this.hoveredHost === host.key) this.hoveredHost = null;
        cx.notify();
      })
      .on_click((_e, cx) => {
        if (!searching) {
          this.toggleCollapsedGroup(`host:${host.key}`, collapsed);
          cx.notify();
        }
      })
      .on_mouse_down("right", (_e, cx) => {
        cx.stop_propagation();
        openHostMenu(host);
      })
      .child(ownIcon(host.local ? "laptop" : "globe", 16).text_color(g.hostIcon))
      .child(div().flex_1().min_w(0).truncate().child(host.name))
      .when(!host.online, (el) => el.child(div().flex_none().text_size(10.5).font_medium().text_color(t.dim).child(host.state.replace(/_/g, " "))))
      .child(
        h_flex()
          .gap(7)
          .flex_none()
          .items_center()
          .when(host.online, (el) =>
            el.child(
              h_flex()
                .id(`host-add-${host.key}`)
                .size(22)
                .flex_none()
                .rounded(6)
                .items_center()
                .justify_center()
                .text_color(g.sectionText)
                .opacity(isHovered ? 1 : 0)
                .transition("opacity", { duration: 150, easing: "ease-out" })
                .when(isHovered, (btn) =>
                  btn
                    .cursor_pointer()
                    .hover((s) => s.text_color(t.foreground))
                    .tooltip(`New space on ${host.name}`)
                    .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
                    .on_click((_e, cx) => {
                      cx.stop_propagation();
                      run("space.new", { machine: host.machine ?? "" });
                    })
                )
                .child(ownIcon("space-new", 17))
            )
          )
          .child(
            h_flex()
              .id(`host-chev-${host.key}`)
              .w(18)
              .h(22)
              .flex_none()
              .items_center()
              .justify_center()
              .text_color(g.sectionText)
              .opacity(isHovered ? 1 : 0)
              .transition("opacity", { duration: 150, easing: "ease-out" })
              .when(isHovered, (chev) => chev.hover((s) => s.text_color(t.foreground)))
              .child(ownIcon(collapsed ? "chevron-right" : "chevron-down", 16))
          )
      );
  }

  renderDisconnectedDrawer(t, g, state, vm) {
    if (!vm.disconnectedHosts.length || vm.searching) return null;
    const open = state.discOpen;
    return v_flex()
      .flex_none()
      .px(SIDEBAR_GRID.outerX)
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
          .on_click((_e, cx) => {
            updateState((s) => ({ ...s, discOpen: !s.discOpen }));
            cx.notify();
          })
          .child(`Disconnected hosts (${vm.disconnectedHosts.length})`)
          .child(ownIcon(open ? "chevron-down" : "chevron-right", 12))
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
                .child(ownIcon("globe", 14))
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

  renderRail(t, g, snap, vm, shouldReveal = false) {
    const items = [];
    let activeSpaceRailIdx = -1;
    let activeTabRailIdx = -1;
    for (const sp of snap.spaces) {
      if (sp.offline) continue;
      if (sp.active) activeSpaceRailIdx = items.length;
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
        if (tab.active) activeTabRailIdx = items.length;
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
                .tooltip(formatTabTooltip(tab))
                .on_click(() => selectTab(tab))
                .child(
                  appTile(tab.leadPane?.program, tab.status, t, {
                    showDot: true,
                    dotRing: tab.active ? g.dotRingSelected : g.dotRing,
                    stackPrograms: secondaryTabPanes(tab).map((p) => p.program),
                  })
                )
            )
        );
      }
    }

    const railRevealIdx = activeTabRailIdx >= 0 ? activeTabRailIdx : activeSpaceRailIdx;
    if (shouldReveal && railRevealIdx >= 0) {
      this.railScroll.scroll_to_item(railRevealIdx);
    }

    return v_flex()
      .id("ss-rail-root")
      .size_full()
      .min_h(0)
      .on_size_change(({ height }) => {
        const zoom = settings()?.zoom || 1;
        recordMainHeight(height / zoom);
      })
      .child(
        v_flex()
          .id("ss-rail-scroll")
          .flex_1()
          .min_h(0)
          .gap(3)
          .py(4)
          .overflow_y_scrollbar()
          .mode("scrolling")
          .track_scroll(this.railScroll)
          .children(items)
      )
      .child(renderFooterBar(t, { narrow: true }));
  }

  render(t, narrow, sidebarWidth = DEFAULT_SIDEBAR_WIDTH, cx = null) {
    this.currentSidebarWidth = sidebarWidth;
    const g = glassPalette(t);
    const state = readState();
    const query = readQuery();
    const snap = this.buildLiveSnapshot();
    const vmBase = buildViewModel(snap, state, query);

    const revealSeq = readRevealSeq();
    const revealMode = narrow ? "rail" : (vmBase.isActivitySpaceMode ? "activity-space" : vmBase.mode);
    const ancestorKeys = !narrow && !vmBase.searching ? activeTabRevealKeys(vmBase, snap.activeTabId) : [];
    const { next: nextRevealState, shouldScroll } = advanceRevealState(this.revealState, {
      mode: revealMode,
      activeTabId: snap.activeTabId,
      revealSeq,
      searching: vmBase.searching,
      ancestorKeys,
      persistedCollapsed: state.collapsed,
    });
    this.revealState = nextRevealState;

    const effectiveCollapsed = effectiveCollapsedKeys(state.collapsed, this.revealState.ephemeralExpandedKeys);
    const effectiveCollapsedSet = new Set(effectiveCollapsed);
    const vm = this.revealState.ephemeralExpandedKeys.length > 0
      ? buildViewModel(snap, { ...state, collapsed: effectiveCollapsed }, query)
      : vmBase;
    this.syncSideEffects(snap, vm);

    if (narrow) {
      this.machinesOpen = false;
      return this.renderRail(t, g, snap, vm, shouldScroll);
    }

    this.pendingSpaceOrder = resolvePendingSpaceOrder(this.pendingSpaceOrder, spaces(), Date.now());
    this.spaceDragSections.clear();

    const rows = [];
    const rowMetrics = [];
    let metricY = 0;
    const pushRow = (el, estH = SPACE_TAB_ROW_H) => {
      rows.push(el);
      rowMetrics.push({ top: metricY, bottom: metricY + estH });
      metricY += estH + SPACE_LIST_GAP;
    };
    const annotateSpaces = (list, scopeKey) => {
      const annotated = list.map((sec) => {
        const key = `space:${sec.space.id}`;
        const holdsOutside = Boolean(vm.outsideFilterTabId && sec.tabs.some((tb) => tb.id === vm.outsideFilterTabId));
        const collapsed = !vm.searching && !holdsOutside && effectiveCollapsedSet.has(key);
        return { ...sec, collapsed };
      });
      this.spaceDragSections.set(scopeKey, annotated);
      if (this.spaceDrag?.active && this.spaceDrag.scopeKey === scopeKey) {
        return buildLiveOrderedSections(annotated, {
          machine: this.spaceDrag.machine,
          liveOrder: this.spaceDrag.liveOrder,
        });
      }
      if (this.pendingSpaceOrder) {
        return buildLiveOrderedSections(annotated, {
          machine: this.pendingSpaceOrder.machine,
          liveOrder: this.pendingSpaceOrder.ids,
        });
      }
      return annotated;
    };

    let activeSpaceDragCard = null;
    let activeTabRowIdx = -1;
    let revealHeadIdx = -1;
    let collapsedActiveHeadIdx = -1;

    if (vm.mode === "activity" || vm.mode === "status") {
      // Activity view: flat direct-child rows with Rex-style lifted section container drag
      const annotatedActivity = vm.activitySections.map((sec) => {
        const isPinnedSec = sec.kind === "pinned";
        const holdsOutsideActive = Boolean(vm.outsideFilterTabId && sec.tabs.some((tb) => tb.id === vm.outsideFilterTabId));
        const collapsed = !vm.searching && !holdsOutsideActive && effectiveCollapsedSet.has(sec.key);
        const childSpecs = [];
        if (!collapsed) {
          if (vm.isActivitySpaceMode && !isPinnedSec && Array.isArray(sec.spaceGroups)) {
            for (let gi = 0; gi < sec.spaceGroups.length; gi++) {
              const group = sec.spaceGroups[gi];
              const groupOutside = Boolean(vm.outsideFilterTabId && group.tabs.some((tb) => tb.id === vm.outsideFilterTabId));
              const groupFolded = group.isCard && !vm.searching && !groupOutside && effectiveCollapsedSet.has(group.key);
              const est = this.estimateActivitySpaceGroupHeight(group, groupFolded, gi === 0);
              childSpecs.push({ kind: "space-group", group, groupFolded, firstInSection: gi === 0, ...est });
            }
          } else {
            for (const tab of sec.tabs) {
              const est = this.estimateActivityTabHeight(tab);
              childSpecs.push({ kind: "tab", tab, ...est });
            }
          }
        }
        return {
          space: { id: sec.id, machine: null, offline: false, name: sec.label },
          sec,
          isPinnedSec,
          collapsed,
          isActivitySection: true,
          childSpecs,
          childHeights: childSpecs.map((c) => c.height),
        };
      });

      this.spaceDragSections.set("__activity__", annotatedActivity);
      const orderedActivity = (this.spaceDrag?.active && this.spaceDrag.scopeKey === "__activity__")
        ? buildLiveOrderedSections(annotatedActivity, {
            machine: null,
            liveOrder: this.spaceDrag.liveOrder,
          })
        : annotatedActivity;

      const renderActivityChild = (entry, spec, { inDragCard = false } = {}) => {
        const { sec, isPinnedSec } = entry;
        if (spec.kind === "space-group") {
          const { group, firstInSection } = spec;
          if (group.isCard) {
            const cardEl = renderActivitySpaceCard(this, t, g, group, effectiveCollapsedSet, vm, {
              secKey: sec.key,
              firstInSection,
            });
            return inDragCard
              ? cardEl
              : cardEl.id(`act-sp-wrap-${group.spaceId}`).on_size_change(({ height }) => {
                  const zoom = settings()?.zoom || 1;
                  this.recordActivityRowHeight(spec.key, height / zoom);
                });
          }
          return this.renderTabRow(t, g, group.tabs[0], snap, state, vm, {
            groupKey: sec.key,
            showContext: true,
            draggable: false,
            inDragCard,
            measureKey: inDragCard ? null : spec.key,
          });
        }
        return this.renderTabRow(t, g, spec.tab, snap, state, vm, {
          groupKey: isPinnedSec ? "pinned" : sec.key,
          showContext: true,
          draggable: isPinnedSec && !inDragCard,
          inDragCard,
          measureKey: inDragCard ? null : spec.key,
        });
      };

      for (let i = 0; i < orderedActivity.length; i++) {
        const entry = orderedActivity[i];
        const { sec, isPinnedSec, collapsed, childSpecs, childHeights } = entry;
        const metrics = measureActivitySectionMetrics({ first: i === 0, collapsed, childHeights });
        const isLifted = Boolean(
          this.spaceDrag?.active
          && this.spaceDrag.kind === "activity-section"
          && this.spaceDrag.spaceId === sec.id
        );

        const secHeadIdx = rows.length;
        if (isLifted) {
          for (let ri = 0; ri < metrics.rowHeights.length; ri++) {
            pushRow(div().id(`act-slot-${sec.id}-${ri}`).h(metrics.rowHeights[ri]).flex_none(), metrics.rowHeights[ri]);
          }
          const childElements = collapsed
            ? []
            : childSpecs.map((spec) => renderActivityChild(entry, spec, { inDragCard: true }));
          activeSpaceDragCard = {
            kind: "activity-section",
            sec,
            collapsed,
            visualHeight: metrics.visualHeight,
            childElements,
          };
          continue;
        }

        const secHead = this.renderSectionHead(t, g, {
          id: `sec-${sec.id}`,
          label: sec.label,
          count: sec.displayCount ?? sec.tabs.length,
          icon: isPinnedSec ? ownIcon("star-fill", 12.5).text_color(g.sectionText) : null,
          status: isPinnedSec ? null : sec.status,
          first: i === 0,
          collapsed,
          searching: vm.searching,
          activitySectionId: sec.id,
          sectionKey: sec.key,
          onToggle: () => this.toggleCollapsedGroup(sec.key, collapsed),
          onRightClick: isPinnedSec ? () => openPinnedMenu() : null,
        });
        pushRow(secHead, metrics.rowHeights[0]);

        if (collapsed) {
          if (sec.tabs.some((tb) => tb.id === snap.activeTabId)) {
            collapsedActiveHeadIdx = secHeadIdx;
          }
        } else {
          for (let ci = 0; ci < childSpecs.length; ci++) {
            const spec = childSpecs[ci];
            if (spec.kind === "space-group") {
              if (spec.group.tabs.some((tb) => tb.id === snap.activeTabId)) {
                if (spec.groupFolded) {
                  collapsedActiveHeadIdx = rows.length;
                } else {
                  activeTabRowIdx = rows.length;
                  revealHeadIdx = secHeadIdx;
                }
              }
            } else if (spec.tab.id === snap.activeTabId) {
              activeTabRowIdx = rows.length;
              revealHeadIdx = secHeadIdx;
            }
            pushRow(renderActivityChild(entry, spec), spec.height);
          }
        }
      }
    } else {
      // 1. Pinned section on top in Host / Space views
      if (vm.pinnedTabs.length > 0) {
        const holdsOutsidePinned = Boolean(vm.outsideFilterTabId && vm.pinnedTabs.some((tb) => tb.id === vm.outsideFilterTabId));
        const collapsed = !vm.searching && !holdsOutsidePinned && effectiveCollapsedSet.has("sec:pinned");
        const pinnedHeadIdx = rows.length;
        pushRow(
          this.renderSectionHead(t, g, {
            id: "sec-pinned",
            label: "Pinned",
            count: vm.pinnedTabs.length,
            icon: ownIcon("star-fill", 12.5).text_color(g.sectionText),
            first: true,
            collapsed,
            searching: vm.searching,
            onToggle: () => this.toggleCollapsedGroup("sec:pinned", collapsed),
            onRightClick: () => openPinnedMenu(),
          }),
          28
        );
        if (collapsed) {
          if (vm.pinnedTabs.some((tb) => tb.id === snap.activeTabId)) {
            collapsedActiveHeadIdx = pinnedHeadIdx;
          }
        } else {
          for (const tab of vm.pinnedTabs) {
            if (tab.id === snap.activeTabId) {
              activeTabRowIdx = rows.length;
              revealHeadIdx = pinnedHeadIdx;
            }
            const showCtx = vm.detailed || vm.mode === "none";
            pushRow(
              this.renderTabRow(t, g, tab, snap, state, vm, { groupKey: "pinned", showContext: showCtx, draggable: true }),
              showCtx ? 44 : SPACE_TAB_ROW_H
            );
          }
        }
      }

      // 2. Main unpinned groups (or flat ungrouped timeline in Group by: None)
      if (vm.mode === "none") {
        for (let fi = 0; fi < vm.flatTabs.length; fi++) {
          const tab = vm.flatTabs[fi];
          if (tab.id === snap.activeTabId) {
            activeTabRowIdx = rows.length;
            revealHeadIdx = -1;
          }
          let row = this.renderTabRow(t, g, tab, snap, state, vm, {
            groupKey: "flat",
            showContext: true,
            draggable: false,
          });
          if (fi === 0 && vm.pinnedTabs.length > 0) row = row.mt(6);
          pushRow(row, 44);
        }
      } else if (vm.mode === "space") {
        const scopeKey = "__space__";
        const orderedSpaces = annotateSpaces(vm.spaceSections, scopeKey);
        for (const sec of orderedSpaces) {
          const spHeadIdx = rows.length;
          const rendered = this.renderSpaceSection(t, g, sec, snap, state, vm, effectiveCollapsedSet, true, scopeKey);
          if (rendered.isLifted) {
            activeSpaceDragCard = { sec, collapsed: rendered.collapsed, showHostTag: true };
          }
          const activeInSp = sec.tabs.findIndex((tb) => tb.id === snap.activeTabId);
          if (activeInSp >= 0) {
            if (rendered.rows.length > 1) {
              activeTabRowIdx = spHeadIdx + 1 + activeInSp;
              revealHeadIdx = spHeadIdx;
            } else {
              collapsedActiveHeadIdx = spHeadIdx;
            }
          }
          for (let ri = 0; ri < rendered.rows.length; ri++) {
            pushRow(rendered.rows[ri], rendered.rowHeights[ri] ?? SPACE_TAB_ROW_H);
          }
        }
      } else {
        const singleHost = snap.hosts.length === 1 && snap.hosts[0].local;
        for (let hi = 0; hi < vm.hostSections.length; hi++) {
          const hSec = vm.hostSections[hi];
          const hostKey = `host:${hSec.host.key}`;
          const hostHoldsOutside = Boolean(vm.outsideFilterTabId && hSec.spaces.some((s) => s.tabs.some((tb) => tb.id === vm.outsideFilterTabId)));
          const hostCollapsed = !singleHost && !vm.searching && !hostHoldsOutside && effectiveCollapsedSet.has(hostKey);
          const hostHeadIdx = !singleHost ? rows.length : -1;
          const isFirstHost = hi === 0 && vm.pinnedTabs.length === 0;
          if (!singleHost) {
            pushRow(
              this.renderHostHead(t, g, hSec.host, hostCollapsed, vm.searching, isFirstHost),
              25 + (isFirstHost ? 2 : 16)
            );
          }
          if (hostCollapsed) {
            if (hSec.spaces.some((s) => s.tabs.some((tb) => tb.id === snap.activeTabId))) {
              collapsedActiveHeadIdx = hostHeadIdx;
            }
          } else {
            if (hSec.spaces.length === 0 && hSec.host.loading) {
              pushRow(div().px(SIDEBAR_GRID.headerPadX).py(6).text_size(12.5).text_color(t.dim).child("Loading…"), 28);
            } else {
              const orderedSpaces = annotateSpaces(hSec.spaces, hostKey);
              for (let si = 0; si < orderedSpaces.length; si++) {
                const spSec = orderedSpaces[si];
                const spHeadIdx = rows.length;
                const rendered = this.renderSpaceSection(t, g, spSec, snap, state, vm, effectiveCollapsedSet, false, hostKey);
                if (rendered.isLifted) {
                  activeSpaceDragCard = { sec: spSec, collapsed: rendered.collapsed, showHostTag: false };
                }
                const activeInSp = spSec.tabs.findIndex((tb) => tb.id === snap.activeTabId);
                if (activeInSp >= 0) {
                  if (rendered.rows.length > 1) {
                    activeTabRowIdx = spHeadIdx + 1 + activeInSp;
                    revealHeadIdx = si === 0 && hostHeadIdx >= 0 && activeTabRowIdx - hostHeadIdx <= 4
                      ? hostHeadIdx
                      : spHeadIdx;
                  } else {
                    collapsedActiveHeadIdx = spHeadIdx;
                  }
                }
                for (let ri = 0; ri < rendered.rows.length; ri++) {
                  pushRow(rendered.rows[ri], rendered.rowHeights[ri] ?? SPACE_TAB_ROW_H);
                }
              }
            }
          }
        }
      }
    }

    const scrollTargetIdx = activeTabRowIdx >= 0 ? activeTabRowIdx : collapsedActiveHeadIdx;
    if (shouldScroll && scrollTargetIdx >= 0) {
      this.scroll.scroll_to_item(scrollTargetIdx);
      if (!checking() && cx) {
        const expectedGen = ++this.revealRenderGen;
        const headIdx = activeTabRowIdx >= 0 ? revealHeadIdx : -1;
        const shouldRevealHead = headIdx >= 0 && activeTabRowIdx > headIdx && activeTabRowIdx - headIdx <= 4;
        cx.timer.after(24, (c) => {
          if (this.revealRenderGen !== expectedGen) return;
          if (shouldRevealHead) this.scroll.scroll_to_item(headIdx);
          this.handleSidebarScroll(c);
        });
      }
    }

    if (vm.totalVisibleTabs === 0) {
      rows.push(
        div()
          .px(SIDEBAR_GRID.headerPadX)
          .py(20)
          .text_size(12.5)
          .text_color(t.dim)
          .child(vm.searching ? `No tabs match "${query.trim()}".` : "No matching spaces or tabs.")
      );
    }

    const banner = this.renderFilterBanner(t, snap, state, vm);
    const drawer = this.renderDisconnectedDrawer(t, g, state, vm);
    this.renderedRowMetrics = rowMetrics;
    this.scrollbarItemCount = rows.length;
    const overlayScrollbar = this.renderOverlayScrollbar(g);
    const viewportTop = this.scrollViewportBounds?.top ?? this.bodyRootBounds?.top ?? 0;
    const spaceDragActive = Boolean(this.spaceDrag?.active && activeSpaceDragCard);
    const liftedTopY = spaceDragActive
      ? computeLiftedCardTop({ drag: this.spaceDrag, viewportTop })
      : 0;
    const liftedSpaceCard = !spaceDragActive
      ? null
      : activeSpaceDragCard.kind === "activity-section"
        ? renderActivitySectionDragCard({
            t,
            g,
            sec: activeSpaceDragCard.sec,
            collapsed: activeSpaceDragCard.collapsed,
            topY: liftedTopY,
            visualHeight: activeSpaceDragCard.visualHeight,
            sidebarWidth,
            childElements: activeSpaceDragCard.childElements,
          })
        : renderSpaceDragCard({
            t,
            g,
            sec: activeSpaceDragCard.sec,
            vm,
            collapsed: activeSpaceDragCard.collapsed,
            showHostTag: activeSpaceDragCard.showHostTag,
            topY: liftedTopY,
            sidebarWidth,
          });

    return v_flex()
      .id("ss-body-root")
      .size_full()
      .min_h(0)
      .relative()
      .text_size(12.5)
      .track_focus(this.dragFocus)
      .when(spaceDragActive, (el) => el.cursor_grabbing())
      .on_size_change(({ height }) => {
        const zoom = settings()?.zoom || 1;
        recordMainHeight(height / zoom);
      })
      .on_key_down((e, cx) => {
        if (e.key === "escape" && this.spaceDrag) {
          cx.stop_propagation();
          this.cancelSpaceDrag(cx);
        }
      })
      .on_window_mouse_move((e, cx) => {
        if (e.bounds) {
          const zoom = settings()?.zoom || 1;
          this.bodyRootBounds = {
            top: e.bounds.y / zoom,
            height: Math.max(1, e.bounds.height / zoom),
          };
        }
        if (this.scrollbarDragging) {
          if (e.pressed_button !== "left") {
            this.scrollbarDragging = false;
            this.scheduleScrollbarHide(cx, OVERLAY_SCROLLBAR_HOVER_LEAVE_MS);
            cx.notify();
          } else if (this.scrollbarTrackBounds && e.position) {
            const zoom = settings()?.zoom || 1;
            const localY = e.position.y / zoom - this.scrollbarTrackBounds.top;
            this.scrollListToTrackY(localY, this.scrollbarTrackBounds.height, this.scrollbarLastThumbH, cx);
          }
        }
        if (this.spaceDrag) {
          if (e.pressed_button !== "left") {
            this.cancelSpaceDrag(cx);
          } else if (e.position) {
            const zoom = settings()?.zoom || 1;
            const pointerY = e.position.y / zoom;
            const scrollY = this.scroll.offset()?.y ?? 0;
            const res = stepSpaceDrag(this.spaceDrag, {
              pointerY,
              scrollY,
              sections: this.getSpaceDragSections(this.spaceDrag),
            });
            if (res.drag) {
              this.spaceDrag = res.drag;
              if (res.activated) {
                this.hoveredRow = null;
                this.hoveredSpace = null;
                this.hoveredHost = null;
                this.hoveredSection = null;
                this.hoveredActivitySpace = null;
                this.dragFocus.focus();
              }
              if (res.drag.active) {
                this.syncSpaceDragAutoscroll(cx);
                cx.notify();
              }
            }
          }
          return;
        }
        if (e.pressed_button !== "left") this.cancelDrag(cx);
      })
      .on_window_mouse_up("left", (_e, cx) => {
        if (!this.spaceDrag) return;
        const finished = this.spaceDrag;
        this.spaceDrag = null;
        this.spaceDragAutoscrollActive = false;
        this.spaceDragGen++;
        if (!finished.active) {
          const movedY = Math.abs((finished.currentPointerY ?? finished.startPointerY) - finished.startPointerY);
          if (!finished.searching && movedY < SPACE_DRAG_THRESHOLD_PT) {
            const collapseKey = finished.kind === "activity-section"
              ? finished.sectionKey
              : `space:${finished.spaceId}`;
            this.toggleCollapsedGroup(collapseKey, finished.collapsed);
          }
          cx.notify();
          return;
        }
        if (finished.kind === "activity-section") {
          updateState((s) => commitActivitySectionDragOrder(s, finished));
          cx.notify();
          return;
        }
        const targetIdx = commitSpaceDragMoveIndex(spaces(), finished);
        if (targetIdx !== null) {
          this.pendingSpaceOrder = {
            machine: finished.machine,
            ids: finished.liveOrder.slice(),
            expiresAt: Date.now() + 600,
          };
          run("space.move", { id: finished.spaceId, index: targetIdx });
        }
        cx.notify();
      })
      .when(Boolean(banner), (el) => el.child(banner))
      .child(
        div()
          .id("ss-scroll-viewport")
          .relative()
          .flex_1()
          .min_h(0)
          .overflow_hidden()
          .on_mouse_down("left", (e) => {
            if (e.bounds) {
              const zoom = settings()?.zoom || 1;
              this.scrollViewportBounds = {
                top: e.bounds.y / zoom,
                height: Math.max(1, e.bounds.height / zoom),
              };
            }
          })
          .on_mouse_move((e) => {
            if (e.bounds) {
              const zoom = settings()?.zoom || 1;
              this.scrollViewportBounds = {
                top: e.bounds.y / zoom,
                height: Math.max(1, e.bounds.height / zoom),
              };
            }
          })
          .child(
            v_flex()
              .id("ss-scroll-list")
              .size_full()
              .pl(SIDEBAR_LIST_PAD_LEFT)
              .pr(SIDEBAR_LIST_PAD_RIGHT)
              .pb(6)
              .gap(2)
              .overflow_y_scroll()
              .track_scroll(this.scroll)
              .on_scroll_wheel((_e, cx) => this.handleSidebarScroll(cx))
              .on_mouse_up("left", (_e, cx) => {
                if (this.spaceDrag) return;
                this.cancelDrag(cx);
              })
              .children(rows.map((row) => row.on_scroll_wheel((_e, cx) => this.handleSidebarScroll(cx))))
          )
          .when(Boolean(liftedSpaceCard), (el) => el.child(liftedSpaceCard))
          .when(Boolean(overlayScrollbar), (el) => el.child(overlayScrollbar))
      )
      .when(Boolean(drawer), (el) => el.child(drawer))
      .child(
        renderFooterBar(t, {
          narrow: false,
          searchEl: this.renderSearch(t, g, query),
          sidebarWidth,
          machinesOpen: this.machinesOpen,
          onToggleMachines: (cx) => this.toggleMachinesDropup(cx),
        })
      )
      .when(this.machinesOpen, (el) =>
        el.child(
          renderMachinesDropup(t, {
            hosts: snap.hosts,
            sidebarWidth,
            hoveredIdx: this.machinesHoveredIdx,
            focusHandle: this.machinesFocus,
            onHoverChange: (idx, cx) => {
              if (this.machinesHoveredIdx !== idx) {
                this.machinesHoveredIdx = idx;
                cx.notify();
              }
            },
            onKeyIndex: (idx, cx) => {
              this.machinesHoveredIdx = idx;
              cx.notify();
            },
            onClose: (cx) => this.closeMachinesDropup(cx),
            onDismissOutside: (cx) => this.closeMachinesDropup(cx, { markDismissed: true }),
          })
        )
      );
  }
}
