// Rex-exact floating lifted-group container card for Space drag-and-drop.
// Calibrated against /Applications/Rex.app/Contents/MacOS/Rex (SessionDragBackdropView)
// and live 2x Retina Rex captures: 4pt lift outset on all 4 sides, concentric 20.5pt outer
// radius (clamped to pill radius for collapsed headers), translucent glass surface, 1pt
// directional specular rim, ambient elevation shadow, and 0.0pt inner row axis shift.

import { Background, PathBuilder, div } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { buildLiquidGlassSpec } from "../lib/liquid_glass_geom.js";
import { EMOJI_RE, secondaryTabPanes } from "../lib/model.js";
import { SIDEBAR_GRID, sidebarContentWidth } from "../lib/sidebar_grid.js";
import {
  SPACE_DRAG_CORNER_RADIUS,
  SPACE_DRAG_LIFT_OUTSET,
  SPACE_EMPTY_NOTE_H,
  SPACE_HEAD_H,
  SPACE_LIST_GAP,
  SPACE_TAB_ROW_H,
  measureSpaceSectionMetrics,
} from "../lib/space_drag.js";
import {
  appTile,
  fadeEdgeMask,
  highlightedText,
  markFill,
  ownIcon,
  sectionStatusDot,
  spaceMark,
  statusMark,
} from "./icons.js";
import { renderLiquidGlassBackdrop } from "./liquid_glass.js";

const DRAG_RIM_CACHE = new Map();

export function liftedCardCornerRadius(outerHeight) {
  const half = Math.max(12, (outerHeight || 32) / 2);
  return Math.min(SPACE_DRAG_CORNER_RADIUS, half);
}

function buildBezierStroke(curve, width = 1) {
  return PathBuilder.stroke(width)
    .move_to(curve.x0, curve.y0)
    .cubic_bezier_to(curve.x1, curve.y1, curve.cx1, curve.cy1, curve.cx2, curve.cy2)
    .build();
}

function buildLineStroke(edge, width = 1) {
  return PathBuilder.stroke(width)
    .move_to(edge.x0, edge.y0)
    .line_to(edge.x1, edge.y1)
    .build();
}

function cachedDragRimPaths(width, height, radius) {
  const w = Math.round(width);
  const h = Math.round(height);
  const r = Math.round(radius * 2) / 2;
  const key = `${w}x${h}r${r}`;
  let cached = DRAG_RIM_CACHE.get(key);
  if (cached) return cached;

  const spec = buildLiquidGlassSpec({ width: w, height: h, radius: r });
  if (!spec) return null;

  cached = {
    w: spec.width,
    h: spec.height,
    nw: buildBezierStroke(spec.nwArc[0], 1),
    se: buildBezierStroke(spec.seArc[0], 1),
    neOut: buildBezierStroke(spec.neFadeOut.curve, 1),
    neIn: buildBezierStroke(spec.neFadeIn.curve, 1),
    swOut: buildBezierStroke(spec.swFadeOut.curve, 1),
    swIn: buildBezierStroke(spec.swFadeIn.curve, 1),
    top: spec.hasHorizontalEdges ? buildLineStroke(spec.topEdge, 1) : null,
    bottom: spec.hasHorizontalEdges ? buildLineStroke(spec.bottomEdge, 1) : null,
    left: spec.hasVerticalSides ? buildLineStroke(spec.leftEdge, 1) : null,
    right: spec.hasVerticalSides ? buildLineStroke(spec.rightEdge, 1) : null,
  };

  if (DRAG_RIM_CACHE.size > 48) {
    const firstKey = DRAG_RIM_CACHE.keys().next().value;
    if (firstKey) DRAG_RIM_CACHE.delete(firstKey);
  }
  DRAG_RIM_CACHE.set(key, cached);
  return cached;
}

function paintRimLayer(path, background, w, h) {
  return window.paint_path(path, background).absolute().top(0).left(0).w(w).h(h);
}

function renderDragCardBackdrop(g, { width, height, radius }) {
  const layers = [
    // Ambient lift shadow matching Rex SessionDragBackdropView (radius 8, opacity 0.18, offset 0,0)
    div()
      .absolute()
      .inset(0)
      .rounded(radius)
      .bg(g.dragCardShadowBg)
      .shadow_lg()
      .opacity(g.dragCardShadowOpacity),
    // Translucent frosted glass body
    div()
      .absolute()
      .inset(0)
      .rounded(radius)
      .bg(g.dragCardBg),
  ];

  const canPaint = typeof window !== "undefined" && typeof window.paint_path === "function";
  const rim = canPaint ? cachedDragRimPaths(width, height, radius) : null;
  if (rim) {
    const { w, h } = rim;
    layers.push(
      paintRimLayer(
        rim.nw,
        Background.linear_gradient(135, Background.stop(g.dragCardRimNwPeak, 0.0), Background.stop(g.dragCardRimEdge, 1.0)),
        w,
        h
      ),
      paintRimLayer(
        rim.se,
        Background.linear_gradient(315, Background.stop(g.dragCardRimSePeak, 0.0), Background.stop(g.dragCardRimEdge, 1.0)),
        w,
        h
      ),
      paintRimLayer(
        rim.neOut,
        Background.linear_gradient(90, Background.stop(g.dragCardRimTop, 0.0), Background.stop(g.dragCardRimSide, 1.0)),
        w,
        h
      ),
      paintRimLayer(
        rim.neIn,
        Background.linear_gradient(180, Background.stop(g.dragCardRimSide, 0.0), Background.stop(g.dragCardRimEdge, 1.0)),
        w,
        h
      ),
      paintRimLayer(
        rim.swOut,
        Background.linear_gradient(0, Background.stop(g.dragCardRimBottom, 0.0), Background.stop(g.dragCardRimSide, 1.0)),
        w,
        h
      ),
      paintRimLayer(
        rim.swIn,
        Background.linear_gradient(270, Background.stop(g.dragCardRimSide, 0.0), Background.stop(g.dragCardRimEdge, 1.0)),
        w,
        h
      )
    );
    if (rim.top) layers.push(paintRimLayer(rim.top, g.dragCardRimTop, w, h));
    if (rim.bottom) layers.push(paintRimLayer(rim.bottom, g.dragCardRimBottom, w, h));
    if (rim.left) layers.push(paintRimLayer(rim.left, g.dragCardRimSide, w, h));
    if (rim.right) layers.push(paintRimLayer(rim.right, g.dragCardRimSide, w, h));
  } else {
    layers.push(
      div()
        .absolute()
        .inset(0)
        .rounded(radius)
        .border_1()
        .border_color(g.dragCardBorder)
    );
  }
  return layers;
}

function renderLiftedHeader(t, g, sec, vm, collapsed, showHostTag) {
  const { space: sp, host } = sec;
  const fill = markFill(t, sp.color);
  const emoji = EMOJI_RE.exec(sp.name ?? "")?.[0];
  const displayName = emoji ? sp.name.slice(emoji.length).trimStart() : sp.name;
  const mark = spaceMark(t, sp, fill);

  return h_flex()
    .relative()
    .h(SPACE_HEAD_H)
    .pl(SIDEBAR_GRID.headerPadX)
    .pr(SIDEBAR_GRID.headerPadX)
    .gap(5)
    .flex_none()
    .items_center()
    .rounded(7)
    .text_size(11)
    .when(Boolean(mark), (el) => el.child(mark))
    .child(
      highlightedText(
        t,
        displayName,
        vm.query,
        g.dark && sp.active ? g.hostText : g.sectionText,
        "semibold"
      )
        .flex_initial()
        .min_w(0)
        .truncate()
    )
    .when(showHostTag && !host.local, (el) =>
      el.child(div().flex_initial().min_w(0).truncate().text_size(10.5).text_color(t.dim).opacity(0.65).child(`· ${host.name}`))
    )
    .child(div().flex_1())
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
                  .absolute()
                  .inset_0()
                  .items_center()
                  .justify_center()
                  .text_color(g.sectionText)
                  .opacity(0.9)
                  .child(ownIcon("plus-circle", 16.5))
              )
            )
        )
        .child(
          h_flex()
            .w(18)
            .h(22)
            .flex_none()
            .items_center()
            .justify_center()
            .text_color(g.sectionText)
            .opacity(0.9)
            .child(ownIcon(collapsed ? "chevron-right" : "chevron-down", 16))
        )
    );
}

function renderLiftedTabRow(t, g, tab, vm, rowWidth) {
  const lead = tab.leadPane ?? tab.panes[0] ?? null;
  const stackPrograms = secondaryTabPanes(tab).map((p) => p.program);
  const titleColor = (tab.active || tab.status === "blocked" || tab.status === "failed")
    ? g.tabTextStrong
    : g.tabText;
  const titleWeight = tab.active ? "semibold" : true;
  const rowBg = tab.active ? g.rowActiveBg : g.dragCardFadeBg;
  const line1Fade = fadeEdgeMask(rowBg, 22, 20);

  return h_flex()
    .relative()
    .h(SPACE_TAB_ROW_H)
    .pl(SIDEBAR_GRID.tabRowPadX)
    .pr(SIDEBAR_GRID.tabRowPadX)
    .py(4)
    .gap(8)
    .flex_none()
    .rounded_full()
    .border_1()
    .border_color("#00000000")
    .items_start()
    .when(tab.offline, (el) => el.opacity(0.54))
    .when(tab.active, (el) =>
      el.child(
        div()
          .absolute()
          .inset(-1)
          .children(
            renderLiquidGlassBackdrop(g, {
              width: rowWidth,
              height: SPACE_TAB_ROW_H,
              radius: SPACE_TAB_ROW_H / 2,
              isCard: false,
              hasCallout: false,
            })
          )
      )
    )
    .child(
      div()
        .pt(2)
        .child(
          appTile(lead?.program, tab.status, t, {
            showDot: true,
            dotRing: tab.active ? g.dotRingSelected : g.dragCardFadeBg,
            stackPrograms,
          })
        )
    )
    .child(
      h_flex()
        .flex_1()
        .min_w(0)
        .h(20)
        .gap(5)
        .items_center()
        .child(
          h_flex()
            .relative()
            .flex_1()
            .min_w(0)
            .h(20)
            .gap(5)
            .items_center()
            .overflow_hidden()
            .child(
              highlightedText(t, tab.title, vm.query, titleColor, titleWeight, { nowrap: true })
                .text_size(12.5)
            )
            .when(Boolean(line1Fade), (el) => el.child(line1Fade))
        )
        .child(
          h_flex()
            .w(18)
            .flex_none()
            .items_center()
            .justify_center()
            .child(statusMark(t, tab.status, false))
        )
    );
}

// Shared Rex lifted glass shell used by both Space drag cards and Activity section drag cards.
export function renderLiftedGroupShell({
  id,
  g,
  topY = 0,
  visualHeight = SPACE_HEAD_H,
  sidebarWidth = 303,
  children = [],
}) {
  const outerInsetX = Math.max(0, SIDEBAR_GRID.outerX - SPACE_DRAG_LIFT_OUTSET);
  const innerRowWidth = sidebarContentWidth(sidebarWidth);
  const outerWidth = innerRowWidth + SPACE_DRAG_LIFT_OUTSET * 2;
  const outerHeight = Math.max(SPACE_HEAD_H, visualHeight) + SPACE_DRAG_LIFT_OUTSET * 2;
  const radius = liftedCardCornerRadius(outerHeight);

  return div()
    .id(id)
    .absolute()
    .top(Math.round(topY))
    .left(outerInsetX)
    .right(outerInsetX)
    .h(outerHeight)
    .cursor_grabbing()
    .children(renderDragCardBackdrop(g, { width: outerWidth, height: outerHeight, radius }))
    .child(
      v_flex()
        .relative()
        .size_full()
        .px(SPACE_DRAG_LIFT_OUTSET)
        .py(SPACE_DRAG_LIFT_OUTSET)
        .gap(SPACE_LIST_GAP)
        .children(children)
    );
}

// Renders the floating elevated group container card at `topY` inside ss-scroll-viewport.
export function renderSpaceDragCard({
  t,
  g,
  sec,
  vm,
  collapsed = false,
  showHostTag = false,
  topY = 0,
  sidebarWidth = 303,
}) {
  if (!sec?.space) return null;
  const metrics = measureSpaceSectionMetrics({ collapsed, tabCount: sec.tabs?.length ?? 0 });
  const innerRowWidth = sidebarContentWidth(sidebarWidth);

  const innerChildren = [renderLiftedHeader(t, g, sec, vm, collapsed, showHostTag)];
  if (!collapsed) {
    if (sec.tabs.length === 0) {
      innerChildren.push(
        h_flex()
          .h(SPACE_EMPTY_NOTE_H)
          .pl(SIDEBAR_GRID.headerPadX)
          .items_center()
          .flex_none()
          .text_size(11.5)
          .text_color(t.dim)
          .child(sec.allPinned ? "All tabs pinned" : "No tabs")
      );
    } else {
      for (const tab of sec.tabs) {
        innerChildren.push(renderLiftedTabRow(t, g, tab, vm, innerRowWidth));
      }
    }
  }

  return renderLiftedGroupShell({
    id: `sp-drag-card-${sec.space.id}`,
    g,
    topY,
    visualHeight: metrics.visualHeight,
    sidebarWidth,
    children: innerChildren,
  });
}

function renderLiftedActivityHeader(t, g, sec, collapsed) {
  const isPinnedSec = sec.kind === "pinned";
  const leadingMark = isPinnedSec
    ? ownIcon("star-fill", 12.5).text_color(g.sectionText)
    : sec.status
      ? sectionStatusDot(t, sec.status)
      : null;
  const count = sec.displayCount ?? sec.tabs?.length ?? 0;

  return h_flex()
    .relative()
    .h(SPACE_HEAD_H)
    .pl(SIDEBAR_GRID.headerPadX)
    .pr(SIDEBAR_GRID.headerPadX)
    .gap(6)
    .flex_none()
    .items_center()
    .rounded(7)
    .text_size(11)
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
    .child(div().flex_initial().min_w(0).font_semibold().truncate().text_color(g.sectionText).child(sec.label))
    .child(div().flex_none().text_size(10.5).font_medium().text_color(t.dim).opacity(0.82).child(String(count)))
    .child(div().flex_1())
    .child(
      h_flex()
        .w(18)
        .h(22)
        .flex_none()
        .items_center()
        .justify_center()
        .text_color(g.sectionText)
        .opacity(0.9)
        .child(ownIcon(collapsed ? "chevron-right" : "chevron-down", 16))
    );
}

// Renders a lifted Activity view section (Pinned, Needs you, Failed, Working, Done, Idle)
// inside the exact same Rex frosted glass container shell as Space drag.
export function renderActivitySectionDragCard({
  t,
  g,
  sec,
  collapsed = false,
  topY = 0,
  visualHeight = SPACE_HEAD_H,
  sidebarWidth = 303,
  childElements = [],
}) {
  if (!sec) return null;
  const children = [renderLiftedActivityHeader(t, g, sec, collapsed)];
  if (!collapsed && Array.isArray(childElements) && childElements.length > 0) {
    children.push(...childElements);
  }
  return renderLiftedGroupShell({
    id: `act-drag-card-${sec.id}`,
    g,
    topY,
    visualHeight,
    sidebarWidth,
    children,
  });
}
