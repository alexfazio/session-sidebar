// Rex-exact "Show Activity by Session" rounded container card for Activity View -> By Space.
// Geometry and contrast calibrated against live 2x Retina Rex captures (Dark + Light) and
// Rex MaterialStyles-{BlendTheme,Modern}.json: 16pt radius, 0pt inner padding, borderless 5%
// elevation fill, 44pt min row height (46pt pitch with 2pt gap), flush 16pt Liquid Glass active
// pill, and zero nested hover fill (hover brightens text and reveals top-right pin + close).

import { div } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { run, settings } from "herdr";
import { EMOJI_RE, formatTabTooltip, secondaryTabPanes } from "../lib/model.js";
import { SIDEBAR_GRID, sidebarContentWidth } from "../lib/sidebar_grid.js";
import { formatSpaceCardSubline, tabAgeForSort } from "../lib/view_model.js";
import {
  closeTabWithConfirm,
  openSpaceMenu,
  openTabMenu,
  selectTab,
  toggleTabPin,
} from "./actions.js";
import {
  appTile,
  fadeEdgeMask,
  highlightedText,
  markFill,
  ownIcon,
  spaceMark,
  statusColor,
  statusMark,
} from "./icons.js";
import { renderLiquidGlassBackdrop } from "./liquid_glass.js";

export const SPACE_CARD_RADIUS = 16;
export const SPACE_CARD_ROW_MIN_H = 44;
export const SPACE_CARD_ROW_GAP = 2;
export const SPACE_CARD_PAD = 0;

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

function renderCardInsetCallout(t, g, tab) {
  const meta = tab.status === "blocked"
    ? { headline: "Waiting for input", color: t.accent }
    : tab.status === "failed"
      ? { headline: "Failed", color: statusColor(t, "failed") }
      : null;
  if (!meta) return null;

  const detail = distinctDetail(tab.title, tab.summary);
  const boxBg = tab.active ? g.insetSelectedBg : g.spaceCardInsetBg;
  const detailFade = fadeEdgeMask(boxBg, 18, 14);
  return v_flex()
    .mt(4)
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

function renderCardRow(body, t, g, tab, group, secKey, vm) {
  const rowId = `act-sp-row-${group.spaceId}-${tab.id}`;
  const dragActive = Boolean(body.spaceDrag?.active);
  const isHovered = !dragActive && body.hoveredRow === rowId;
  const isPinned = vm.effectivePinnedIds.includes(tab.id);
  const showHoverActions = isHovered && !tab.offline;
  const lead = tab.leadPane ?? tab.panes[0] ?? null;
  const stackPrograms = secondaryTabPanes(tab).map((p) => p.program);
  const callout = renderCardInsetCallout(t, g, tab);
  const hasCallout = Boolean(callout);

  const rowBg = tab.active ? g.spaceCardActiveBg : g.spaceCardBg;
  const titleColor = (tab.active || isHovered) ? g.tabTextStrong : g.spaceCardRowText;
  const titleWeight = tab.active ? "semibold" : true;
  const subText = formatSpaceCardSubline(tab, hasCallout);
  const subColor = !hasCallout && tab.status === "working"
    ? statusColor(t, "working")
    : g.spaceCardRowSub;
  const displayAge = tabAgeForSort(tab, vm.effectiveSortBy);

  const line1H = 17;
  const line2H = 15;
  const line1Fade = fadeEdgeMask(rowBg, 20, line1H);
  const line2Fade = fadeEdgeMask(rowBg, 16, line2H);
  const showWorkingSpinner = tab.status === "working" && !showHoverActions;

  const measured = tab.active ? body.activePillSizes.get(rowId) : null;
  const pillWidth = measured?.w ?? sidebarContentWidth(body.currentSidebarWidth);
  const pillHeight = measured?.h ?? (hasCallout ? 82 : SPACE_CARD_ROW_MIN_H);

  const hoverActions = h_flex()
    .gap(2)
    .flex_none()
    .items_center()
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
          body.hoveredRow = null;
          toggleTabPin(tab, vm.effectivePinnedIds);
          cx.notify();
        })
        .child(ownIcon(isPinned ? "pin-off" : "pin", 11.5))
    )
    .child(
      h_flex()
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
          closeTabWithConfirm(tab, { anchor: body.activityNavAnchor });
        })
        .child(ownIcon("xmark", 11))
    );

  // Flush inside the 16pt container card: no nested hover bg fill (matches Rex delta 0/0/0),
  // active Liquid Glass pill sits flush at inset(0) with matching 16pt radius.
  return h_flex()
    .id(rowId)
    .relative()
    .w_full()
    .min_h(SPACE_CARD_ROW_MIN_H)
    .pl(SIDEBAR_GRID.cardRowPadX)
    .pr(SIDEBAR_GRID.cardRowPadX)
    .py(5)
    .gap(8)
    .flex_none()
    .rounded(SPACE_CARD_RADIUS)
    .items_start()
    .when(tab.offline, (el) => el.opacity(0.54))
    .cursor_pointer()
    .tooltip(formatTabTooltip(tab))
    .when(tab.active, (el) =>
      el.on_size_change(({ width, height }, cx) => {
        const zoom = settings()?.zoom || 1;
        const w = Math.round(width / zoom);
        const h = Math.round(height / zoom);
        const prev = body.activePillSizes.get(rowId);
        if (prev && prev.w === w && prev.h === h) return;
        if (body.activePillSizes.size > 32) body.activePillSizes.clear();
        body.activePillSizes.set(rowId, { w, h });
        cx.notify();
      })
    )
    .on_hover((over, cx) => {
      if (over) body.hoveredRow = rowId;
      else if (body.hoveredRow === rowId) body.hoveredRow = null;
      cx.notify();
    })
    .on_click(() => selectTab(tab))
    .on_mouse_down("right", (_e, cx) => {
      cx.stop_propagation();
      openTabMenu(tab, secKey);
    })
    .when(tab.active, (el) =>
      el.child(
        div()
          .absolute()
          .inset(0)
          .children(
            renderLiquidGlassBackdrop(g, {
              width: pillWidth,
              height: pillHeight,
              radius: SPACE_CARD_RADIUS,
              isCard: true,
              hasCallout: false,
              inSpaceCard: true,
            })
          )
      )
    )
    .child(
      div()
        .pt(5)
        .flex_none()
        .child(
          appTile(lead?.program, tab.status, t, {
            showDot: true,
            dotRing: tab.active ? g.dotRingSelected : g.spaceCardDotRing,
            stackPrograms,
          })
        )
    )
    .child(
      v_flex()
        .flex_1()
        .min_w(0)
        .gap(0)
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
                .items_center()
                .overflow_hidden()
                .child(
                  highlightedText(t, tab.title, vm.query, titleColor, titleWeight, { nowrap: true })
                    .text_size(12.5)
                )
                .when(Boolean(line1Fade), (el) => el.child(line1Fade))
            )
            .when(showHoverActions, (el) => el.child(hoverActions))
            .when(showWorkingSpinner, (el) =>
              el.child(
                h_flex()
                  .w(18)
                  .flex_none()
                  .items_center()
                  .justify_center()
                  .child(statusMark(t, tab.status, false))
              )
            )
        )
        .child(
          h_flex()
            .min_w(0)
            .h(line2H)
            .gap(5)
            .items_center()
            .child(
              div()
                .relative()
                .flex_1()
                .min_w(0)
                .h(line2H)
                .overflow_hidden()
                .child(
                  div()
                    .whitespace_nowrap()
                    .text_size(11.5)
                    .line_height("15px")
                    .text_color(subColor)
                    .child(subText)
                )
                .when(Boolean(line2Fade), (el) => el.child(line2Fade))
            )
            .when(Boolean(displayAge), (el) =>
              el.child(
                div()
                  .flex_none()
                  .text_size(11)
                  .line_height("15px")
                  .text_color(t.dim)
                  .opacity(0.85)
                  .child(displayAge)
              )
            )
        )
        .when(hasCallout, (el) => el.child(callout))
    );
}

export function renderActivitySpaceCard(body, t, g, group, collapsedSet, vm, { secKey, firstInSection = false }) {
  const { space: sp, host, tabs, leadTab } = group;
  const holdsOutsideActive = Boolean(vm.outsideFilterTabId && tabs.some((tb) => tb.id === vm.outsideFilterTabId));
  const collapsed = !vm.searching && !holdsOutsideActive && collapsedSet.has(group.key);
  const headId = `act-sp-head-${sp.id}`;
  const isHovered = !body.spaceDrag?.active && body.hoveredActivitySpace === sp.id;

  const fill = markFill(t, sp.color);
  const emoji = EMOJI_RE.exec(sp.name ?? "")?.[0];
  const displayName = emoji ? sp.name.slice(emoji.length).trimStart() : sp.name;
  const mark = spaceMark(t, sp, fill);

  const foldedPips = collapsed
    ? h_flex()
        .gap(3)
        .flex_none()
        .items_center()
        .children(
          tabs.slice(0, 5).map((tb) =>
            div()
              .size(5.5)
              .rounded_full()
              .bg(statusColor(t, tb.status))
          )
        )
        .child(
          div()
            .ml(2)
            .text_size(10.5)
            .font_medium()
            .text_color(t.dim)
            .opacity(0.85)
            .child(String(tabs.length))
        )
    : null;

  const header = h_flex()
    .id(headId)
    .mt(firstInSection ? 2 : 6)
    .mb(collapsed ? 2 : 4)
    .h(22)
    .pl(SIDEBAR_GRID.headerPadX)
    .pr(SIDEBAR_GRID.headerPadX)
    .gap(5)
    .flex_none()
    .items_center()
    .rounded(7)
    .text_size(11.5)
    .when(sp.offline, (el) => el.opacity(0.54))
    .when(!body.spaceDrag?.active, (el) => el.cursor_pointer())
    .tooltip(`Open ${sp.name} (${leadTab.title})`)
    .on_hover((over, cx) => {
      if (body.spaceDrag?.active) return;
      if (over) body.hoveredActivitySpace = sp.id;
      else if (body.hoveredActivitySpace === sp.id) body.hoveredActivitySpace = null;
      cx.notify();
    })
    .on_click(() => selectTab(leadTab))
    .on_mouse_down("right", (_e, cx) => {
      cx.stop_propagation();
      openSpaceMenu(sp);
    })
    .when(Boolean(mark), (el) => el.child(mark))
    .child(
      highlightedText(
        t,
        displayName,
        vm.query,
        isHovered ? (g.dark ? g.hostText : g.tabTextStrong) : g.sectionText,
        "semibold",
        { nowrap: true }
      )
        .flex_initial()
        .min_w(0)
        .truncate()
    )
    .when(Boolean(host && !host.local), (el) =>
      el.child(
        div()
          .flex_initial()
          .min_w(0)
          .truncate()
          .text_size(10.5)
          .text_color(t.dim)
          .opacity(0.65)
          .child(`· ${host.name}`)
      )
    )
    .child(div().flex_1())
    .when(Boolean(foldedPips), (el) => el.child(foldedPips))
    .child(
      h_flex()
        .gap(5)
        .flex_none()
        .items_center()
        .when(Boolean(host?.online), (el) =>
          el.child(
            h_flex()
              .id(`act-sp-add-${sp.id}`)
              .size(20)
              .flex_none()
              .rounded(5)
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
              .child(ownIcon("plus-circle", 14.5))
          )
        )
        .child(
          h_flex()
            .id(`act-sp-chev-${sp.id}`)
            .w(18)
            .h(20)
            .flex_none()
            .rounded(5)
            .items_center()
            .justify_center()
            .text_color(g.sectionText)
            .opacity(isHovered || collapsed ? 1 : 0)
            .transition("opacity", { duration: 150, easing: "ease-out" })
            .cursor_pointer()
            .hover((s) => s.text_color(t.foreground))
            .tooltip(collapsed ? `Expand ${sp.name}` : `Fold ${sp.name}`)
            .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
            .on_click((_e, cx) => {
              cx.stop_propagation();
              if (!vm.searching) body.toggleCollapsedGroup(group.key, collapsed);
              cx.notify();
            })
            .child(ownIcon(collapsed ? "chevron-right" : "chevron-down", 14))
        )
    );

  const cardBody = collapsed
    ? null
    : v_flex()
        .id(`act-sp-card-${sp.id}`)
        .w_full()
        .rounded(SPACE_CARD_RADIUS)
        .bg(g.spaceCardBg)
        .p(SPACE_CARD_PAD)
        .gap(SPACE_CARD_ROW_GAP)
        .mb(4)
        .children(tabs.map((tab) => renderCardRow(body, t, g, tab, group, secKey, vm)));

  return v_flex()
    .flex_none()
    .w_full()
    .child(header)
    .when(Boolean(cardBody), (el) => el.child(cardBody));
}
