// Pure state machine and layout math for Rex-style lifted Space (group) drag-and-drop.
// Constants calibrated directly from /Applications/Rex.app/Contents/MacOS/Rex
// (SessionDragBackdropView, SessionHeaderView, SidebarView+SessionDrag, SessionDragLayout)
// and live 2x Retina captures.

import { reorderActivitySections } from "./state.js";
import { computeSpaceMoveIndex } from "./view_model.js";

export const SPACE_DRAG_THRESHOLD_PT = 4;       // Rex SessionHeaderView @0x10057dab4
export const SPACE_DRAG_LIFT_OUTSET = 4;        // Rex SessionDragBackdropView @0x10057a270 (CGRectInset -4, -4)
export const SPACE_DRAG_CORNER_RADIUS = 20.5;   // Rex SessionDragBackdropView @0x100579c7c..88 (16.5 + 4.0)
export const SPACE_DRAG_SHADOW_OPACITY = 0.18;  // Rex SessionDragBackdropView @0x100579e38
export const SPACE_DRAG_SHADOW_RADIUS = 8;      // Rex SessionDragBackdropView @0x100579e54
export const SPACE_DRAG_REORDER_DURATION_MS = 280; // Rex SidebarView+SessionDrag @0x1006035d4
export const SPACE_DRAG_AUTOSCROLL_ZONE_PT = 34;
export const SPACE_DRAG_AUTOSCROLL_INTERVAL_MS = 65;

export const SPACE_LIST_GAP = 2;
export const SPACE_HEAD_MT = 1;
export const SPACE_HEAD_H = 24;
export const SPACE_TAB_ROW_H = 30;
export const SPACE_EMPTY_NOTE_H = 22;
export const SPACE_BOTTOM_MB = 3;
export const ACTIVITY_HEAD_FIRST_MT = 2;
export const ACTIVITY_HEAD_MT = 10;
export const ACTIVITY_HEAD_MB = 1;

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v));
}

function normMachine(m) {
  return m ?? null;
}

function isSectionCollapsed(sec, collapsedKeys) {
  if (typeof sec?.collapsed === "boolean") return sec.collapsed;
  const id = sec?.space?.id;
  if (!id || !collapsedKeys) return false;
  return collapsedKeys.has(`space:${id}`);
}

// Deterministic vertical metrics matching renderSpaceSection() in ui/body.js.
// listHeight: vertical space occupied in ss-scroll-list (excluding outer list gaps between spaces).
// visualHeight: height of the lifted card's inner content (without header mt(1) or trailing mb(3)).
export function measureSpaceSectionMetrics({ collapsed = false, tabCount = 0 } = {}) {
  const headListH = SPACE_HEAD_MT + SPACE_HEAD_H;
  if (collapsed) {
    return {
      listHeight: headListH,
      visualHeight: SPACE_HEAD_H,
      rowHeights: [headListH],
    };
  }
  const n = Math.max(0, Math.floor(tabCount));
  if (n === 0) {
    const emptyListH = SPACE_EMPTY_NOTE_H + SPACE_BOTTOM_MB;
    return {
      listHeight: headListH + SPACE_LIST_GAP + emptyListH,
      visualHeight: SPACE_HEAD_H + SPACE_LIST_GAP + SPACE_EMPTY_NOTE_H,
      rowHeights: [headListH, emptyListH],
    };
  }
  const rowHeights = [headListH];
  for (let i = 0; i < n; i++) {
    rowHeights.push(i === n - 1 ? SPACE_TAB_ROW_H + SPACE_BOTTOM_MB : SPACE_TAB_ROW_H);
  }
  return {
    listHeight: headListH + n * (SPACE_LIST_GAP + SPACE_TAB_ROW_H) + SPACE_BOTTOM_MB,
    visualHeight: SPACE_HEAD_H + n * (SPACE_LIST_GAP + SPACE_TAB_ROW_H),
    rowHeights,
  };
}

export function measureActivitySectionMetrics({ first = false, collapsed = false, childHeights = [] } = {}) {
  const headTopMargin = first ? ACTIVITY_HEAD_FIRST_MT : ACTIVITY_HEAD_MT;
  const headListH = headTopMargin + SPACE_HEAD_H + ACTIVITY_HEAD_MB;
  const heights = Array.isArray(childHeights) ? childHeights.map((h) => Math.max(0, h)) : [];
  if (collapsed || heights.length === 0) {
    return {
      headTopMargin,
      listHeight: headListH,
      visualHeight: SPACE_HEAD_H,
      rowHeights: [headListH],
    };
  }
  let childrenTotal = 0;
  for (const h of heights) {
    childrenTotal += SPACE_LIST_GAP + h;
  }
  return {
    headTopMargin,
    listHeight: headListH + childrenTotal,
    visualHeight: SPACE_HEAD_H + childrenTotal,
    rowHeights: [headListH, ...heights],
  };
}

export function computeSectionSpans(sections, collapsedKeys = null, listGap = SPACE_LIST_GAP) {
  const spans = [];
  let y = 0;
  for (let i = 0; i < sections.length; i++) {
    const sec = sections[i];
    const sp = sec.space;
    const collapsed = isSectionCollapsed(sec, collapsedKeys);
    const metrics = (sec.isActivitySection || Array.isArray(sec.childHeights))
      ? measureActivitySectionMetrics({ first: i === 0, collapsed, childHeights: sec.childHeights ?? [] })
      : {
          headTopMargin: SPACE_HEAD_MT,
          ...measureSpaceSectionMetrics({ collapsed, tabCount: sec.tabs?.length ?? 0 }),
        };
    const minY = y;
    const maxY = y + metrics.listHeight;
    const visualTop = minY + metrics.headTopMargin;
    const visualBottom = visualTop + metrics.visualHeight;
    spans.push({
      id: sp.id,
      machine: normMachine(sp.machine),
      offline: Boolean(sp.offline),
      collapsed,
      minY,
      maxY,
      midY: (minY + maxY) * 0.5,
      listHeight: metrics.listHeight,
      visualHeight: metrics.visualHeight,
      visualTop,
      visualBottom,
      rowHeights: metrics.rowHeights,
    });
    y = maxY + listGap;
  }
  return spans;
}

// Reorders only the movable same-host online slots in `sections` to match `liveOrder`,
// preserving all other-host and offline slots at their exact fixed indices.
export function buildLiveOrderedSections(sections, { machine = null, liveOrder = null } = {}) {
  if (!Array.isArray(sections) || sections.length === 0 || !Array.isArray(liveOrder) || liveOrder.length === 0) {
    return sections;
  }
  const targetMachine = normMachine(machine);
  const slotIndices = [];
  const movableById = new Map();
  for (let i = 0; i < sections.length; i++) {
    const sec = sections[i];
    const sp = sec?.space;
    if (!sp || sp.offline || normMachine(sp.machine) !== targetMachine) continue;
    slotIndices.push(i);
    movableById.set(sp.id, sec);
  }
  if (slotIndices.length < 2) return sections;

  const placed = [];
  const used = new Set();
  for (const id of liveOrder) {
    const sec = movableById.get(id);
    if (sec && !used.has(id)) {
      placed.push(sec);
      used.add(id);
    }
  }
  for (const idx of slotIndices) {
    const sec = sections[idx];
    if (!used.has(sec.space.id)) {
      placed.push(sec);
      used.add(sec.space.id);
    }
  }

  const out = sections.slice();
  for (let k = 0; k < slotIndices.length; k++) {
    out[slotIndices[k]] = placed[k];
  }
  return out;
}

function hostClampBand(spans, targetMachine, visualHeight) {
  let firstTop = null;
  let lastBottom = null;
  for (const s of spans) {
    if (s.offline || s.machine !== targetMachine) continue;
    if (firstTop === null) firstTop = s.visualTop;
    lastBottom = s.visualBottom;
  }
  if (firstTop === null || lastBottom === null) {
    return { minOriginY: 0, maxOriginY: 0 };
  }
  return {
    minOriginY: firstTop,
    maxOriginY: Math.max(firstTop, lastBottom - visualHeight),
  };
}

export function createSpaceDragSession({
  spaceId,
  machine = null,
  collapsed = false,
  searching = false,
  startPointerY = 0,
  startHeaderWindowY = 0,
  startScrollY = 0,
  sections = [],
  collapsedKeys = null,
} = {}) {
  const targetMachine = normMachine(machine);
  const spans = computeSectionSpans(sections, collapsedKeys);
  const draggedSpan = spans.find((s) => s.id === spaceId) ?? null;
  const originalOrder = spans
    .filter((s) => !s.offline && s.machine === targetMachine)
    .map((s) => s.id);
  const canDrag = Boolean(draggedSpan && !draggedSpan.offline && originalOrder.length >= 2);
  const visualHeight = draggedSpan?.visualHeight ?? SPACE_HEAD_H;
  const startOriginY = draggedSpan?.visualTop ?? 0;
  const { minOriginY, maxOriginY } = hostClampBand(spans, targetMachine, visualHeight);

  return {
    spaceId,
    machine: targetMachine,
    collapsed: Boolean(collapsed),
    searching: Boolean(searching),
    canDrag,
    active: false,
    startPointerY,
    currentPointerY: startPointerY,
    startHeaderWindowY,
    startScrollY,
    currentScrollY: startScrollY,
    startOriginY,
    currentOriginY: startOriginY,
    minOriginY,
    maxOriginY,
    visualHeight,
    originalOrder,
    liveOrder: originalOrder.slice(),
  };
}

// Advances a drag session on pointer move or autoscroll tick using Rex's exact
// SessionDragLayout midpoint comparison (liftedMaxY vs sibling midY going down;
// liftedMinY vs sibling midY going up) so mixed tall/short groups never oscillate.
export function stepSpaceDrag(
  drag,
  {
    pointerY = drag?.currentPointerY ?? 0,
    scrollY = drag?.currentScrollY ?? 0,
    sections = [],
    collapsedKeys = null,
    threshold = SPACE_DRAG_THRESHOLD_PT,
  } = {}
) {
  if (!drag) return { drag: null, activated: false, reordered: false };

  const wasActive = drag.active;
  let active = wasActive;
  if (!active) {
    if (!drag.canDrag || Math.abs(pointerY - drag.startPointerY) < threshold) {
      return {
        drag: { ...drag, currentPointerY: pointerY, currentScrollY: scrollY },
        activated: false,
        reordered: false,
      };
    }
    active = true;
  }

  const ordered = buildLiveOrderedSections(sections, {
    machine: drag.machine,
    liveOrder: drag.liveOrder,
  });
  const spans = computeSectionSpans(ordered, collapsedKeys);
  const sameSpans = spans.filter((s) => !s.offline && s.machine === drag.machine);
  const curIdx = sameSpans.findIndex((s) => s.id === drag.spaceId);
  if (curIdx < 0) {
    return {
      drag: { ...drag, active, currentPointerY: pointerY, currentScrollY: scrollY },
      activated: !wasActive && active,
      reordered: false,
    };
  }

  const visualHeight = sameSpans[curIdx].visualHeight;
  const { minOriginY, maxOriginY } = hostClampBand(spans, drag.machine, visualHeight);
  const rawOriginY = drag.startOriginY + (pointerY - drag.startPointerY) + (scrollY - drag.startScrollY);
  const clampedOriginY = clamp(rawOriginY, minOriginY, maxOriginY);
  const liftedMinY = clampedOriginY;
  const liftedMaxY = clampedOriginY + visualHeight;

  // Rex SessionDragLayout (@0x100601390..0x10060142c):
  // 1) Moving down: advance past every following sibling whose midpoint < liftedMaxY.
  let targetIdx = curIdx;
  for (let i = curIdx + 1; i < sameSpans.length; i++) {
    if (sameSpans[i].midY < liftedMaxY) {
      targetIdx = i;
    } else {
      break;
    }
  }
  // 2) Moving up (only if downward pass did not advance): retreat before every preceding sibling whose midpoint > liftedMinY.
  if (targetIdx === curIdx) {
    for (let i = curIdx - 1; i >= 0; i--) {
      if (liftedMinY < sameSpans[i].midY) {
        targetIdx = i;
      } else {
        break;
      }
    }
  }

  const currentIds = sameSpans.map((s) => s.id);
  let nextOrder = currentIds;
  const reordered = targetIdx !== curIdx;
  if (reordered) {
    nextOrder = currentIds.slice();
    const [moved] = nextOrder.splice(curIdx, 1);
    nextOrder.splice(targetIdx, 0, moved);
  }

  return {
    drag: {
      ...drag,
      active,
      currentPointerY: pointerY,
      currentScrollY: scrollY,
      currentOriginY: clampedOriginY,
      minOriginY,
      maxOriginY,
      visualHeight,
      liveOrder: nextOrder,
    },
    activated: !wasActive && active,
    reordered,
  };
}

// Viewport-relative `top` coordinate (in logical pt) for the floating lifted container card.
export function computeLiftedCardTop({ drag, viewportTop = 0, liftOutset = SPACE_DRAG_LIFT_OUTSET } = {}) {
  if (!drag) return 0;
  const startHeaderViewportY = drag.startHeaderWindowY - viewportTop;
  const clampedDelta = drag.currentOriginY - drag.startOriginY;
  const scrollDelta = drag.currentScrollY - drag.startScrollY;
  const headerViewportY = startHeaderViewportY + clampedDelta - scrollDelta;
  return headerViewportY - liftOutset;
}

// Computes the single 1-based `space.move` index for Herdr when committing a completed drag,
// or null when the space did not change position.
export function commitSpaceDragMoveIndex(rawSpaces, drag) {
  if (!drag?.active || !Array.isArray(rawSpaces) || !Array.isArray(drag.liveOrder)) return null;
  const origIdx = drag.originalOrder.indexOf(drag.spaceId);
  const liveIdx = drag.liveOrder.indexOf(drag.spaceId);
  if (origIdx < 0 || liveIdx < 0 || origIdx === liveIdx) return null;
  if (liveIdx === 0) {
    const nextNeighbor = drag.liveOrder[1];
    return nextNeighbor ? computeSpaceMoveIndex(rawSpaces, drag.spaceId, nextNeighbor, false) : null;
  }
  const prevNeighbor = drag.liveOrder[liveIdx - 1];
  return prevNeighbor ? computeSpaceMoveIndex(rawSpaces, drag.spaceId, prevNeighbor, true) : null;
}

// Commits a completed Activity section drag directly into state while keeping hidden/empty sections in place.
export function commitActivitySectionDragOrder(state, drag) {
  if (!state || !drag?.active || !Array.isArray(drag.liveOrder) || !Array.isArray(drag.originalOrder)) {
    return state;
  }
  const origIdx = drag.originalOrder.indexOf(drag.spaceId);
  const liveIdx = drag.liveOrder.indexOf(drag.spaceId);
  if (origIdx < 0 || liveIdx < 0 || origIdx === liveIdx) return state;
  if (liveIdx === 0) {
    const nextNeighbor = drag.liveOrder[1];
    return nextNeighbor ? reorderActivitySections(state, drag.spaceId, nextNeighbor, false) : state;
  }
  const prevNeighbor = drag.liveOrder[liveIdx - 1];
  return prevNeighbor ? reorderActivitySections(state, drag.spaceId, prevNeighbor, true) : state;
}

// Determines edge-zone autoscroll step using GPUI ScrollHandle.scroll_to_item granularity.
export function computeSpaceDragAutoscroll({
  pointerY,
  viewportTop,
  viewportHeight,
  offsetY,
  contentHeight,
  rowMetrics,
  zonePt = SPACE_DRAG_AUTOSCROLL_ZONE_PT,
} = {}) {
  if (!Array.isArray(rowMetrics) || rowMetrics.length === 0) return null;
  if (!Number.isFinite(viewportHeight) || !Number.isFinite(contentHeight)) return null;
  if (contentHeight <= viewportHeight + 1) return null;

  const relY = pointerY - viewportTop;
  if (relY < zonePt && offsetY > 1) {
    let firstVis = 0;
    for (let i = 0; i < rowMetrics.length; i++) {
      if (rowMetrics[i].bottom > offsetY + 1) {
        firstVis = i;
        break;
      }
    }
    return { direction: -1, targetIndex: Math.max(0, firstVis - 1) };
  }
  if (relY > viewportHeight - zonePt && offsetY + viewportHeight < contentHeight - 1) {
    let lastVis = rowMetrics.length - 1;
    for (let i = rowMetrics.length - 1; i >= 0; i--) {
      if (rowMetrics[i].top < offsetY + viewportHeight - 1) {
        lastVis = i;
        break;
      }
    }
    return { direction: 1, targetIndex: Math.min(rowMetrics.length - 1, lastVis + 1) };
  }
  return null;
}

// Keeps the just-dropped space order for up to ~600ms until Herdr's async `space.move`
// refresh reflects it, preventing a 1-frame snap-back flash after release.
export function resolvePendingSpaceOrder(pending, rawSpaces, nowMs = Date.now()) {
  if (!pending || !Array.isArray(pending.ids) || pending.ids.length < 2) return null;
  if (nowMs >= pending.expiresAt) return null;
  if (!Array.isArray(rawSpaces)) return pending;

  const targetMachine = normMachine(pending.machine);
  const idSet = new Set(pending.ids);
  const observed = [];
  for (const sp of rawSpaces) {
    if (normMachine(sp?.machine) !== targetMachine) continue;
    if (idSet.has(sp.id)) observed.push(sp.id);
  }
  if (observed.length === pending.ids.length && observed.every((id, i) => id === pending.ids[i])) {
    return null;
  }
  return pending;
}
