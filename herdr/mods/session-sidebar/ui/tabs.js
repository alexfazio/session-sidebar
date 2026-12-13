// Apple-native sheet tab bar matching Rex & macOS SF Pro / SF Symbols styling:
// Preserves Herdr's folder-tab curves, drag reorder, trackpad wheel switching, per-space
// Files/Changes panel persistence, and adds native SF-Symbol Files/Changes/+ buttons.

import { div, image, svg } from "gpui-kit";
import { Button, h_flex, Scrollbar, ScrollHandle } from "gpui-base";
import {
  checking,
  layout,
  machines,
  openOverlay,
  panes,
  run,
  setShared,
  settings,
  shared,
  spaces,
  window,
} from "herdr";
import {
  estimateMainWidth,
  getMainHeight,
  getPaneWidth,
  prunePaneWidths,
  resolveBrowserSplitPlan,
} from "../lib/browser_split.js";
import { cleanAgentTitle } from "../lib/model.js";
import { createNewTabTracker, detectNewTabsToAppend } from "../lib/new_tab_order.js";
import { resolveTabTrailingSlot } from "../lib/view_model.js";
import { closeTabWithConfirm, collectSnapshot, openTabMenu, requestRevealActiveTab } from "./actions.js";
import { glassPalette, ownIcon, statusColor } from "./icons.js";
import {
  DEFAULT_SIDEBAR_WIDTH,
  SIDEBAR,
  expanded,
  findNode,
  hideSidebar,
  railWidth,
  rememberWidth,
  resizeSidebar,
  showSidebar,
  sidebarMode,
  sidebarWidthKey,
  toggleSidebar,
} from "./sidebar_layout.js";

const TAB_HEIGHT = 38;

function tabLabel(tab, lead) {
  const prog = lead?.program?.name;
  const base = tab.named ? tab.name : prog ?? "Terminal";
  if (!lead?.program?.agent) return base;
  const live = cleanAgentTitle(lead.title);
  const isPath = /^[~/]|^[A-Za-z]:\\/.test((lead.title ?? "").replace(/^[^\p{L}\p{N}~/]+/u, ""));
  const telling = live
    && live !== lead.terminal
    && live !== prog
    && !isPath
    && !live.includes("@")
    && live.toLowerCase() !== lead.program.key;
  return (tab.name === prog || !tab.named) && telling ? live : base;
}

function inkOn(hex) {
  const lin = (v) => ((v /= 255) <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
  const [r, g, b] = [1, 3, 5].map((i) => lin(parseInt(hex.slice(i, i + 2), 16)));
  const light = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  return (light + 0.05) / 0.05 >= 1.05 / (light + 0.05) ? "#000000" : "#ffffff";
}

function mixHex(background, foreground, weight) {
  return "#" + [1, 3, 5].map((i) => {
    const base = parseInt(background.slice(i, i + 2), 16);
    const ink = parseInt(foreground.slice(i, i + 2), 16);
    return Math.round(base + (ink - base) * weight).toString(16).padStart(2, "0");
  }).join("");
}

function shownPanel(panel, body) {
  return panel && !panel.hidden ? body?.active ?? null : null;
}

function savedPanels() {
  try {
    const panels = JSON.parse(localStorage.getItem("panels") ?? "{}");
    if (panels && typeof panels === "object" && !Array.isArray(panels)) return panels;
  } catch {}
  return {};
}

export class SheetTabs {
  constructor() {
    this.pressed = null;
    this.hoveredTabId = null;
    this.scroll = ScrollHandle.new();
    this.swipe = { acc: 0, steps: 0, at: 0, last: 0 };
    this.rowWidth = undefined;
    this.selected = undefined;
    this.selectedIndex = -1;
    this.space = undefined;
    this.pending = null;
    this.sidebarMode = undefined;
    this.newTabTracker = createNewTabTracker();
  }

  savePanel(spaceId, value) {
    const panels = savedPanels();
    if (checking() || panels[spaceId] === value) return;
    localStorage.setItem("panels", JSON.stringify({ ...panels, [spaceId]: value }));
  }

  showPanel(value, cx) {
    const pending = { want: value };
    this.pending = pending;
    cx.timer.after(1000, (c) => {
      if (this.pending !== pending) return;
      this.pending = null;
      c.notify();
    });
    if (value) {
      run("layout.select", { stack: "panel-body", child: value });
      run("layout.show", { id: "panel" });
    } else {
      run("layout.hide", { id: "panel" });
    }
  }

  choosePanel(space, value, cx) {
    if (space) this.savePanel(space.id, value);
    this.showPanel(value, cx);
  }

  syncSidebar(sidebar) {
    const previous = this.sidebarMode;
    const mode = (this.sidebarMode = sidebarMode());
    if (!sidebar) return;
    const width = sidebar.size?.px ?? DEFAULT_SIDEBAR_WIDTH;
    if (mode === "hide" && !expanded(width) && (previous === "rail" || sidebar.hidden)) {
      if (previous === "rail" && !sidebar.hidden) hideSidebar();
      const remembered = shared(sidebarWidthKey());
      resizeSidebar(expanded(remembered) ? remembered : DEFAULT_SIDEBAR_WIDTH);
    } else if (mode === "rail" && previous === "hide" && sidebar.hidden) {
      if (expanded(width)) setShared(sidebarWidthKey(), width);
      resizeSidebar(railWidth());
      showSidebar();
    }
  }

  wheel(e) {
    if (e.delta_lines) {
      if (e.delta_lines.y) run(e.delta_lines.y > 0 ? "tab.prev" : "tab.next");
      return;
    }
    const s = this.swipe;
    const now = Date.now();
    if (e.touch_phase === "started" || now - s.at > 250 || e.delta.y * s.acc < 0) {
      Object.assign(s, { acc: 0, steps: 0 });
    }
    s.at = now;
    s.acc += e.delta.y;
    const need = s.steps ? 60 : 20;
    if (Math.abs(s.acc) < need || now - s.last < 100) return;
    s.acc -= Math.sign(s.acc) * need;
    s.steps++;
    s.last = now;
    run(e.delta.y > 0 ? "tab.prev" : "tab.next");
  }

  syncPanel(space, panel, body, enabled, cx) {
    if (!space || !panel) return;
    const now = shownPanel(panel, body);
    const stored = savedPanels()[space.id];
    if (space.id !== this.space) {
      const switching = this.space !== undefined;
      this.space = space.id;
      this.pending = null;
      const want = enabled.includes(stored) ? stored : null;
      if (switching && want !== now) {
        this.showPanel(want, cx);
        return;
      }
    }
    if (this.pending && this.pending.want !== now) return;
    this.pending = null;
    if (now !== null || typeof stored !== "string" || enabled.includes(stored)) {
      this.savePanel(space.id, now);
    }
  }

  render(t, cx) {
    const g = glassPalette(t);
    const allSpaces = spaces();
    if (!checking()) {
      const { next, moves } = detectNewTabsToAppend(this.newTabTracker, allSpaces, machines());
      this.newTabTracker = next;
      for (const m of moves) run("tab.move", m);
    }
    const space = allSpaces.find((p) => p.active);
    const shown = space?.tabs ?? [];
    const active = shown.findIndex((tab) => tab.active);
    const selected = shown[active]?.id;
    const allPanes = panes();
    const root = layout();
    const sidebar = findNode(root, SIDEBAR.id);
    const w = window();
    rememberWidth(root, sidebar);
    this.syncSidebar(sidebar);

    const leftMargin = findNode(root, "sheet-left-margin");
    if (leftMargin && Boolean(leftMargin.hidden) === Boolean(sidebar?.hidden)) {
      run(sidebar?.hidden ? "layout.show" : "layout.hide", { id: "sheet-left-margin" });
    }

    const lightsPadding = w?.platform === "macos" && w.titlebar === "none" && !w.fullscreen && root?.traffic_lights
      ? Math.max(0, (root.traffic_lights[0] + 64) / settings().zoom - (sidebar?.hidden ? 0 : sidebar?.size?.px ?? 0))
      : 0;

    if (selected !== this.selected || active !== this.selectedIndex) {
      this.selected = selected;
      this.selectedIndex = active;
      if (active >= 0) this.scroll.scroll_to_item(active);
    }

    const enabled = shared("workspace.panels") ?? ["files", "changes"];
    const windows = w?.platform === "windows";
    const rowWidth = (this.rowWidth ?? Infinity) / settings().zoom;
    const captions = w?.buttons ? 3 * (windows ? 28 : 22) + 2 * 8 + 16 : 0;
    const restore = sidebar?.hidden ? 28 : 0;
    const compact = rowWidth - Math.max(11, lightsPadding) - 12 - captions - restore - 28 < 90;
    const left = Math.max(compact ? 4 : 2, lightsPadding);
    const right = compact ? 4 : 21;
    const captionWidth = w?.buttons && compact ? 3 * 20 + 2 * 4 : captions;
    const tabRoom = rowWidth - left - right - restore - captionWidth - 28;
    const actionCount = 1 + enabled.filter((p) => p === "files" || p === "changes").length;
    const actionClusterWidth = actionCount * 28 + Math.max(0, actionCount - 1) * 5;
    const showActionCluster = tabRoom >= 110 + actionClusterWidth;
    const tabWidth = tabRoom - (showActionCluster ? actionClusterWidth : 0);
    const narrowTab = tabWidth < 145;

    const stop = (_e, c) => c.stop_propagation();
    const button = (id, icon, label, action, round = false, size = round ? 22 : 28) =>
      div()
        .id(id)
        .size(size)
        .flex_none()
        .flex()
        .items_center()
        .justify_center()
        .rounded(round ? size / 2 : 7)
        .when(round, (el) => el.bg(t.raised))
        .text_color(g.chromeIcon)
        .hover((s) => s.bg(g.hover).text_color(t.foreground))
        .accessibility_label(label)
        .tooltip(label)
        .on_mouse_down("left", stop)
        .on_click(action)
        .child(icon);

    const onSheet = allPanes.filter((p) => p.tab === selected);
    const sheetColor = (onSheet.find((p) => p.zoomed) ?? (onSheet.length === 1 ? onSheet[0] : null))?.program_background ?? null;
    const sheetInk = sheetColor && inkOn(sheetColor);
    const closeInk = sheetColor && mixHex(sheetColor, sheetInk, 0.78);
    const foot = (side) => ownIcon(`foot-${side}`, 9).absolute().bottom(0).text_color(sheetColor ?? t.background);

    const item = (c, i) => {
      const lead = allPanes.find((p) => p.tab === c.id && p.program?.agent) ?? allPanes.find((p) => p.tab === c.id);
      const program = lead?.program;
      const name = tabLabel(c, lead);
      const programSheet = c.active && sheetColor;
      const ink = c.active ? sheetInk ?? t.foreground : t.muted;
      const squeeze = narrowTab;
      const isHovered = this.hoveredTabId === c.id;
      const trailingKind = resolveTabTrailingSlot({
        active: Boolean(c.active),
        hovered: isHovered,
        status: c.status,
        squeeze,
      });
      const closeHoverBg = programSheet
        ? mixHex(sheetColor, sheetInk, 0.14)
        : (c.active ? g.hover : g.selected);

      const trailingSlot = trailingKind === "close"
        ? h_flex()
            .id(`close-${c.id}`)
            .size(16)
            .flex_none()
            .items_center()
            .justify_center()
            .rounded(4)
            .text_color(c.active ? (closeInk ?? t.dim) : t.dim)
            .hover((s) => s.bg(closeHoverBg).text_color(ink))
            .accessibility_label("Close tab")
            .tooltip("Close tab")
            .on_mouse_down("left", stop)
            .on_click((_e, c2) => {
              c2.stop_propagation();
              if (this.hoveredTabId === c.id) this.hoveredTabId = null;
              const tabObj = collectSnapshot().tabsById.get(c.id);
              if (tabObj) closeTabWithConfirm(tabObj);
              else run("tab.close", { id: c.id });
            })
            .child(ownIcon("xmark", 11))
        : trailingKind === "spinner"
          ? h_flex()
              .size(16)
              .flex_none()
              .items_center()
              .justify_center()
              .child(ownIcon("spinner", 12).text_color(statusColor(t, "working")).spin(900))
          : trailingKind === "dot"
            ? h_flex()
                .size(16)
                .flex_none()
                .items_center()
                .justify_center()
                .child(div().size(6).rounded_full().flex_none().bg(statusColor(t, c.status)))
            : trailingKind === "spacer"
              ? div().size(16).flex_none()
              : null;

      const tab = h_flex()
        .id(`tab-${c.id}`)
        .h(TAB_HEIGHT)
        .pl(squeeze ? 4 : 11)
        .pr(squeeze ? 4 : 7)
        .pb(7)
        .gap(4)
        .rounded_t(9)
        .items_center()
        .flex_none()
        .text_size(12.5)
        .font_medium()
        .when(Number.isFinite(tabWidth), (tabEl) => tabEl.max_w(Math.max(0, tabWidth - (compact ? 0 : 18))))
        .tooltip(name)
        .when(c.active, (el) => el.bg(sheetColor ?? t.background))
        .when(!programSheet, (el) => el.hover((s) => s.bg(g.hover)))
        .text_color(ink)
        .on_hover((over, c2) => {
          if (over) {
            if (this.hoveredTabId !== c.id) {
              this.hoveredTabId = c.id;
              c2.notify();
            }
          } else if (this.hoveredTabId === c.id) {
            this.hoveredTabId = null;
            c2.notify();
          }
        })
        .on_mouse_down("left", (e, c2) => {
          c2.stop_propagation();
          this.pressed = c.id;
          if (e.click_count === 2) run("tab.rename", { id: c.id });
        })
        .on_mouse_up("left", () => {
          const from = this.pressed;
          this.pressed = null;
          if (from && from !== c.id && shown.some((tb) => tb.id === from)) run("tab.move", { id: from, index: i + 1 });
          else {
            run("tab.select", { id: c.id });
            requestRevealActiveTab();
          }
        })
        .on_mouse_down("right", (_e, c2) => {
          c2.stop_propagation();
          const tabObj = collectSnapshot().tabsById.get(c.id);
          if (tabObj) openTabMenu(tabObj, null, { fromTabBar: true });
        })
        .when(Boolean(program?.icon), (el) =>
          el.child(
            div()
              .flex_none()
              .when(!squeeze, (ic) => ic.mr(2))
              .opacity(c.active ? 1 : 0.6)
              .child(program.tint ? svg(program.icon).size(14).text_color(ink) : image(program.icon).size(14))
          )
        )
        .child(div().min_w(0).max_w(170).truncate().child(name))
        .when(!squeeze && Boolean(c.zoomed), (el) => el.child(ownIcon("unzoom", 12).text_color(t.accent)))
        .when(Boolean(trailingSlot), (el) => el.child(trailingSlot));

      return h_flex()
        .id(`tab-slot-${c.id}`)
        .relative()
        .h(TAB_HEIGHT)
        .items_start()
        .flex_none()
        .when(i <= active, (el) => el.on_size_change((_size, c2) => { this.scroll.scroll_to_item(active); c2.notify(); }))
        .child(tab)
        .when(c.active && !compact, (el) => el.child(foot("left").left(-9)))
        .when(c.active && !compact, (el) => el.child(foot("right").right(-9)));
    };

    const panel = findNode(root, "panel");
    const body = findNode(root, "panel-body");
    this.syncPanel(space, panel, body, enabled, cx);

    const buildBrowserPlan = ({ live = false } = {}) => {
      const livePanes = live ? panes() : allPanes;
      if (live) prunePaneWidths(livePanes.map((p) => p.pane));
      const curSpace = live ? spaces().find((p) => p.active) : space;
      const curTabId = live ? curSpace?.tabs?.find((tb) => tb.active)?.id : selected;
      const curOnSheet = curTabId ? livePanes.filter((p) => p.tab === curTabId) : [];
      const target = curOnSheet.find((p) => p.focused) ?? curOnSheet[0] ?? null;
      const curRoot = live ? layout() : root;
      const curPanel = findNode(curRoot, "panel");
      const curSheet = findNode(curRoot, "sheet");
      const curLeftMargin = findNode(curRoot, "sheet-left-margin");
      const curRightMargin = findNode(curRoot, "sheet-right-margin");
      const curRowWidth = live
        ? (Number.isFinite(this.rowWidth) ? this.rowWidth / (settings()?.zoom || 1) : Infinity)
        : rowWidth;
      const estimatedMainWidth = estimateMainWidth({
        rowWidth: curRowWidth,
        panelVisible: Boolean(curPanel && !curPanel.hidden),
        panelWidth: curPanel?.size?.px ?? 368,
        sheetGap: curSheet?.gap ?? 8,
        leftMargin: curLeftMargin && !curLeftMargin.hidden ? (curLeftMargin.size?.px ?? 8) : 0,
        rightMargin: curRightMargin && !curRightMargin.hidden ? (curRightMargin.size?.px ?? 8) : 0,
      });
      return resolveBrowserSplitPlan({
        panes: curOnSheet,
        spaceId: curSpace?.id ?? null,
        measuredPaneWidth: target ? getPaneWidth(target.pane) : null,
        estimatedMainWidth,
        paneHeight: getMainHeight(),
      });
    };

    const browserPreview = buildBrowserPlan();
    const browserTooltip = browserPreview.command === "pane.split"
      ? (browserPreview.direction === "right" ? "Open browser (split right)" : "Open browser (split below)")
      : "Open browser";

    // Linear-style 28x28 circular icon action buttons tuned to Herdr's chrome surface.
    const circleActionButton = (id, label, iconName, { active = false, tooltipText = label, onClick }) =>
      h_flex()
        .id(id)
        .size(28)
        .flex_none()
        .items_center()
        .justify_center()
        .rounded_full()
        .border_1()
        .border_color(active ? g.circleBtnActiveBorder : g.circleBtnBorder)
        .bg(active ? g.circleBtnActiveBg : g.circleBtnBg)
        .shadow_xs()
        .text_color(active ? t.foreground : g.circleBtnIcon)
        .hover((s) =>
          s
            .bg(active ? g.circleBtnActiveHoverBg : g.circleBtnHoverBg)
            .border_color(active ? g.circleBtnActiveBorder : g.circleBtnHoverBorder)
            .text_color(t.foreground)
        )
        .accessibility_label(label)
        .tooltip(tooltipText)
        .cursor_pointer()
        .on_mouse_down("left", stop)
        .on_click(onClick)
        .child(ownIcon(iconName, 14));

    const browserButton = circleActionButton("panel-browser", "Browser", "globe", {
      tooltipText: browserTooltip,
      onClick: () => {
        const plan = buildBrowserPlan({ live: true });
        run(plan.command, plan.args);
      },
    });

    const panelButton = (id, label, iconName) => {
      const on = Boolean(panel && !panel.hidden && body?.active === id);
      return circleActionButton(`panel-${id}`, label, iconName, {
        active: on,
        tooltipText: label,
        onClick: (_e, c2) => this.choosePanel(space, on ? null : id, c2),
      });
    };

    const windowIcon = (name) => ownIcon(`win-${name}`, windows && !compact ? 16 : 14);
    const captionSize = compact ? 20 : windows ? 28 : 22;

    return h_flex()
      .id("sheet-tab-row")
      .relative()
      .size_full()
      .min_w(0)
      .pl(left)
      .pr(right)
      .on_size_change(({ width }, c2) => {
        if (width === this.rowWidth) return;
        this.rowWidth = width;
        c2.notify();
      })
      .on_window_mouse_move((e) => { if (e.pressed_button !== "left") this.pressed = null; })
      .on_mouse_up("left", () => { this.pressed = null; })
      .on_scroll_wheel((e) => this.wheel(e))
      .when(Boolean(sidebar?.hidden), (el) =>
        el.child(
          h_flex()
            .h_full()
            .flex_none()
            .items_center()
            .child(
              Button.new("restore-sidebar")
                .size(28)
                .flex_none()
                .flex()
                .items_center()
                .justify_center()
                .rounded(8)
                .text_color(g.chromeIcon)
                .hover((s) => s.bg(g.hover).text_color(t.foreground))
                .focus((s) => s.bg(g.selected))
                .accessibility_label("Show sidebar")
                .tooltip("Show sidebar")
                .on_mouse_down("left", stop)
                .on_click(toggleSidebar)
                .child(ownIcon("sidebar-left", 19))
            )
        )
      )
      .child(
        div()
          .relative()
          .flex_initial()
          .min_w(0)
          .h_full()
          .child(
            h_flex()
              .id("tab-scroll")
              .h_full()
              .items_end()
              .when(!compact, (el) => el.px(9))
              .overflow_x_scroll()
              .track_scroll(this.scroll)
              .on_size_change((_size, c2) => {
                if (active >= 0) {
                  this.scroll.scroll_to_item(active);
                  c2.notify();
                }
              })
              .children(shown.map(item))
          )
          .when(shown.length > 0, (el) =>
            el.child(Scrollbar.horizontal("tab-scroll").viewport_from_layout().absolute().top(6).left(0).right(0).h(9))
          )
      )
      .child(
        div()
          .h_full()
          .flex_none()
          .flex()
          .items_center()
          .child(
            button("tab-new", ownIcon("plus", 15), "New tab", () =>
              openOverlay({ mod: "new-menu", kind: "popup", width: 250, height: 512 })
            )
          )
      )
      .child(div().flex_1())
      .child(
        h_flex()
          .h_full()
          .gap(5)
          .flex_none()
          .items_center()
          .when(showActionCluster, (el) => el.child(browserButton))
          .when(showActionCluster && enabled.includes("files"), (el) => el.child(panelButton("files", "Files", "files")))
          .when(showActionCluster && enabled.includes("changes"), (el) => el.child(panelButton("changes", "Changes", "changes")))
          .when(w?.buttons, (el) =>
            el.child(
              h_flex()
                .ml(compact ? 0 : 16)
                .gap(compact ? 4 : 8)
                .flex_none()
                .child(button("minimize", windowIcon("min"), "Minimize", () => run("window.minimize"), !windows, captionSize))
                .child(button("maximize", windowIcon(w.maximized ? "restore" : "max"), w.maximized ? "Restore" : "Maximize", () => run("window.maximize"), !windows, captionSize))
                .child(button("close-window", windowIcon("close"), "Close window", () => run("window.close"), !windows, captionSize))
            )
          )
      );
  }
}
