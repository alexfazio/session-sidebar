import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  SPACE_DRAG_AUTOSCROLL_ZONE_PT,
  SPACE_DRAG_CORNER_RADIUS,
  SPACE_DRAG_LIFT_OUTSET,
  SPACE_DRAG_SHADOW_OPACITY,
  SPACE_DRAG_SHADOW_RADIUS,
  SPACE_DRAG_THRESHOLD_PT,
  buildLiveOrderedSections,
  commitActivitySectionDragOrder,
  commitSpaceDragMoveIndex,
  computeLiftedCardTop,
  computeSectionSpans,
  computeSpaceDragAutoscroll,
  createSpaceDragSession,
  measureActivitySectionMetrics,
  measureSpaceSectionMetrics,
  resolvePendingSpaceOrder,
  stepSpaceDrag,
} from "../../herdr/mods/session-sidebar/lib/space_drag.js";
import { normalizeState } from "../../herdr/mods/session-sidebar/lib/state.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const BODY_PATH = path.resolve(__dirname, "../../herdr/mods/session-sidebar/ui/body.js");
const CARD_PATH = path.resolve(__dirname, "../../herdr/mods/session-sidebar/ui/space_drag_card.js");

function mkSec(id, { machine = null, offline = false, collapsed = false, tabCount = 1 } = {}) {
  return {
    space: { id, machine, offline, name: id },
    tabs: Array.from({ length: tabCount }, (_, i) => ({ id: `${id}-t${i}` })),
    collapsed,
  };
}

test("Rex SessionDrag constants match measured binary & 2x Retina specs", () => {
  assert.equal(SPACE_DRAG_THRESHOLD_PT, 4);
  assert.equal(SPACE_DRAG_LIFT_OUTSET, 4);
  assert.equal(SPACE_DRAG_CORNER_RADIUS, 20.5);
  assert.equal(SPACE_DRAG_SHADOW_OPACITY, 0.18);
  assert.equal(SPACE_DRAG_SHADOW_RADIUS, 8);
});

test("measureSpaceSectionMetrics matches exact collapsed, empty, and expanded heights (96pt 2-tab card = Rex)", () => {
  const collapsed = measureSpaceSectionMetrics({ collapsed: true, tabCount: 4 });
  assert.equal(collapsed.listHeight, 25);
  assert.equal(collapsed.visualHeight, 24);
  assert.deepEqual(collapsed.rowHeights, [25]);

  const empty = measureSpaceSectionMetrics({ collapsed: false, tabCount: 0 });
  assert.equal(empty.listHeight, 52);
  assert.equal(empty.visualHeight, 48);
  assert.deepEqual(empty.rowHeights, [25, 25]);

  const twoTabs = measureSpaceSectionMetrics({ collapsed: false, tabCount: 2 });
  assert.equal(twoTabs.listHeight, 92);
  assert.equal(twoTabs.visualHeight, 88);
  // Lifted container outer height = visualHeight + 2 * liftOutset = 88 + 8 = 96pt (matches Rex frame-06)
  assert.equal(twoTabs.visualHeight + SPACE_DRAG_LIFT_OUTSET * 2, 96);
  assert.deepEqual(twoTabs.rowHeights, [25, 30, 33]);
});

test("drag threshold disambiguates click-to-collapse from active lift", () => {
  const sections = [
    mkSec("sp-a", { tabCount: 2 }),
    mkSec("sp-b", { tabCount: 1 }),
  ];
  let drag = createSpaceDragSession({
    spaceId: "sp-a",
    machine: null,
    collapsed: false,
    startPointerY: 120,
    startHeaderWindowY: 108,
    startScrollY: 0,
    sections,
  });
  assert.equal(drag.canDrag, true);
  assert.equal(drag.active, false);

  // Small wiggle (< 4pt) must NOT lift so releasing toggles collapse cleanly
  const r1 = stepSpaceDrag(drag, { pointerY: 123.5, scrollY: 0, sections });
  assert.equal(r1.drag.active, false);
  assert.equal(r1.activated, false);
  assert.equal(commitSpaceDragMoveIndex(sections.map((s) => s.space), r1.drag), null);

  // Moving >= 4pt activates lift
  const r2 = stepSpaceDrag(r1.drag, { pointerY: 124, scrollY: 0, sections });
  assert.equal(r2.drag.active, true);
  assert.equal(r2.activated, true);
  assert.deepEqual(r2.drag.liveOrder, ["sp-a", "sp-b"]);
});

test("offline or single-space host groups never activate drag lift", () => {
  const lone = [mkSec("only-sp", { tabCount: 2 })];
  const dLone = createSpaceDragSession({
    spaceId: "only-sp",
    machine: null,
    collapsed: false,
    startPointerY: 50,
    startHeaderWindowY: 40,
    startScrollY: 0,
    sections: lone,
  });
  assert.equal(dLone.canDrag, false);
  assert.equal(stepSpaceDrag(dLone, { pointerY: 150, scrollY: 0, sections: lone }).drag.active, false);

  const offlinePair = [
    mkSec("off-1", { machine: "remote", offline: true, tabCount: 1 }),
    mkSec("off-2", { machine: "remote", offline: true, tabCount: 1 }),
  ];
  const dOff = createSpaceDragSession({
    spaceId: "off-1",
    machine: "remote",
    collapsed: false,
    startPointerY: 50,
    startHeaderWindowY: 40,
    startScrollY: 0,
    sections: offlinePair,
  });
  assert.equal(dOff.canDrag, false);
  assert.equal(stepSpaceDrag(dOff, { pointerY: 140, scrollY: 0, sections: offlinePair }).drag.active, false);
});

test("Rex midpoint reorder swaps cleanly across mixed tall/collapsed/empty spaces with zero oscillation", () => {
  const sections = [
    mkSec("tall", { tabCount: 5 }),       // listHeight 188, visual 184
    mkSec("tiny", { collapsed: true }),   // listHeight 25, visual 24
    mkSec("empty", { tabCount: 0 }),      // listHeight 52, visual 48
    mkSec("pair", { tabCount: 2 }),       // listHeight 92, visual 88
  ];
  const rawSpaces = sections.map((s) => s.space);
  let drag = createSpaceDragSession({
    spaceId: "tall",
    machine: null,
    collapsed: false,
    startPointerY: 100,
    startHeaderWindowY: 90,
    startScrollY: 0,
    sections,
  });

  // Initial spans: tall [0..188], tiny [190..215] mid=202.5, empty [217..269] mid=243, pair [271..363] mid=317
  // Dragging down 18pt -> liftedMinY=19, liftedMaxY=203 > tiny.mid(202.5) -> swaps past tiny!
  let step = stepSpaceDrag(drag, { pointerY: 118, scrollY: 0, sections });
  assert.equal(step.reordered, true);
  assert.deepEqual(step.drag.liveOrder, ["tiny", "tall", "empty", "pair"]);

  // Holding exact same pointerY on next frame must NOT oscillate back
  step = stepSpaceDrag(step.drag, { pointerY: 118, scrollY: 0, sections });
  assert.equal(step.reordered, false);
  assert.deepEqual(step.drag.liveOrder, ["tiny", "tall", "empty", "pair"]);

  // Dragging further down past empty and pair (delta = +170pt)
  step = stepSpaceDrag(step.drag, { pointerY: 270, scrollY: 0, sections });
  assert.deepEqual(step.drag.liveOrder, ["tiny", "empty", "pair", "tall"]);
  assert.equal(commitSpaceDragMoveIndex(rawSpaces, step.drag), 4);

  // Dragging back up past pair, empty, and tiny restores original order (commit returns null)
  step = stepSpaceDrag(step.drag, { pointerY: 100, scrollY: 0, sections });
  assert.deepEqual(step.drag.liveOrder, ["tall", "tiny", "empty", "pair"]);
  assert.equal(commitSpaceDragMoveIndex(rawSpaces, step.drag), null);
});

test("Space mode enforces strict same-host boundary clamping and never permutes other hosts", () => {
  const sections = [
    mkSec("loc-1", { machine: null, tabCount: 1 }),
    mkSec("loc-2", { machine: null, tabCount: 2 }),
    mkSec("rem-1", { machine: "hetzner", tabCount: 1 }),
    mkSec("rem-2", { machine: "hetzner", tabCount: 1 }),
  ];
  const rawSpaces = sections.map((s) => s.space);

  // Drag local space loc-1 way down into hetzner region
  let drag = createSpaceDragSession({
    spaceId: "loc-1",
    machine: null,
    collapsed: false,
    startPointerY: 100,
    startHeaderWindowY: 90,
    startScrollY: 0,
    sections,
  });
  const res = stepSpaceDrag(drag, { pointerY: 600, scrollY: 0, sections });
  assert.deepEqual(res.drag.liveOrder, ["loc-2", "loc-1"]);

  // Reordered flat Space sections keep rem-1 and rem-2 untouched at slots 2 & 3
  const ordered = buildLiveOrderedSections(sections, {
    draggedId: res.drag.spaceId,
    machine: res.drag.machine,
    liveOrder: res.drag.liveOrder,
  });
  assert.deepEqual(ordered.map((s) => s.space.id), ["loc-2", "loc-1", "rem-1", "rem-2"]);

  // Lifted origin is clamped to local host bottom (cannot visually enter hetzner)
  const spans = computeSectionSpans(sections);
  const loc2Bottom = spans[1].visualBottom;
  assert.equal(res.drag.currentOriginY + res.drag.visualHeight, loc2Bottom);

  // Single-commit index stays within local host (1-based index 2)
  assert.equal(commitSpaceDragMoveIndex(rawSpaces, res.drag), 2);

  // Drag remote space rem-2 way up into local region -> clamps at rem-1 top, commits index 3
  let remDrag = createSpaceDragSession({
    spaceId: "rem-2",
    machine: "hetzner",
    collapsed: false,
    startPointerY: 300,
    startHeaderWindowY: 290,
    startScrollY: 0,
    sections,
  });
  const remRes = stepSpaceDrag(remDrag, { pointerY: 0, scrollY: 0, sections });
  assert.deepEqual(remRes.drag.liveOrder, ["rem-2", "rem-1"]);
  assert.equal(remRes.drag.currentOriginY, spans[2].visualTop);
  assert.equal(commitSpaceDragMoveIndex(rawSpaces, remRes.drag), 3);
});

test("commitSpaceDragMoveIndex handles hidden/filtered raw spaces accurately", () => {
  const rawSpaces = [
    { id: "a", machine: null },
    { id: "hidden", machine: null },
    { id: "b", machine: null },
    { id: "c", machine: null },
  ];
  const dragAfterB = {
    active: true,
    spaceId: "a",
    originalOrder: ["a", "b", "c"],
    liveOrder: ["b", "a", "c"],
  };
  // remaining without a: [hidden, b, c]; after b => index 2 => 1-based 3
  assert.equal(commitSpaceDragMoveIndex(rawSpaces, dragAfterB), 3);

  const dragToTop = {
    active: true,
    spaceId: "c",
    originalOrder: ["a", "b", "c"],
    liveOrder: ["c", "a", "b"],
  };
  // remaining without c: [a, hidden, b]; before a => index 0 => 1-based 1
  assert.equal(commitSpaceDragMoveIndex(rawSpaces, dragToTop), 1);
});

test("computeLiftedCardTop tracks pointer 1:1 across scroll deltas and respects host clamp", () => {
  const sections = [
    mkSec("sp-1", { tabCount: 1 }),
    mkSec("sp-2", { tabCount: 1 }),
    mkSec("sp-3", { tabCount: 1 }),
  ];
  let drag = createSpaceDragSession({
    spaceId: "sp-1",
    machine: null,
    collapsed: false,
    startPointerY: 150,
    startHeaderWindowY: 140,
    startScrollY: 20,
    sections,
  });
  // Unclamped drag +30pt with +20pt autoscroll: viewport top shifts by +30pt (tracks cursor), minus 4pt outset
  const stepped = stepSpaceDrag(drag, { pointerY: 180, scrollY: 40, sections });
  const top = computeLiftedCardTop({ drag: stepped.drag, viewportTop: 80 });
  // startHeaderViewportY = 140 - 80 = 60; headerViewportY = 60 + 30 = 90; cardTop = 90 - 4 = 86
  assert.equal(top, 86);
});

test("computeSpaceDragAutoscroll triggers strictly in top/bottom edge zones when scrollable", () => {
  const rowMetrics = Array.from({ length: 20 }, (_, i) => ({ top: i * 32, bottom: i * 32 + 30 }));
  const contentHeight = 640;
  const viewportTop = 100;
  const viewportHeight = 300;

  // Middle of viewport -> no autoscroll
  assert.equal(
    computeSpaceDragAutoscroll({ pointerY: 250, viewportTop, viewportHeight, offsetY: 100, contentHeight, rowMetrics }),
    null
  );

  // Top edge zone when scrolled down -> scrolls up by 1 item
  const up = computeSpaceDragAutoscroll({
    pointerY: viewportTop + SPACE_DRAG_AUTOSCROLL_ZONE_PT - 10,
    viewportTop,
    viewportHeight,
    offsetY: 128,
    contentHeight,
    rowMetrics,
  });
  assert.deepEqual(up, { direction: -1, targetIndex: 3 });

  // Top edge zone when already at offset 0 -> null
  assert.equal(
    computeSpaceDragAutoscroll({
      pointerY: viewportTop + 5,
      viewportTop,
      viewportHeight,
      offsetY: 0,
      contentHeight,
      rowMetrics,
    }),
    null
  );

  // Bottom edge zone when room remains -> scrolls down by 1 item
  const down = computeSpaceDragAutoscroll({
    pointerY: viewportTop + viewportHeight - 10,
    viewportTop,
    viewportHeight,
    offsetY: 0,
    contentHeight,
    rowMetrics,
  });
  assert.deepEqual(down, { direction: 1, targetIndex: 10 });

  // Bottom edge zone at max scroll -> null
  assert.equal(
    computeSpaceDragAutoscroll({
      pointerY: viewportTop + viewportHeight - 5,
      viewportTop,
      viewportHeight,
      offsetY: 340,
      contentHeight,
      rowMetrics,
    }),
    null
  );
});

test("resolvePendingSpaceOrder preserves optimistic drop order until Herdr confirms or expires", () => {
  const pending = { machine: null, ids: ["b", "a", "c"], expiresAt: 1000 };
  const oldRaw = [{ id: "a", machine: null }, { id: "b", machine: null }, { id: "c", machine: null }];
  const confirmedRaw = [{ id: "b", machine: null }, { id: "a", machine: null }, { id: "c", machine: null }];

  assert.deepEqual(resolvePendingSpaceOrder(pending, oldRaw, 500), pending);
  assert.equal(resolvePendingSpaceOrder(pending, confirmedRaw, 500), null);
  assert.equal(resolvePendingSpaceOrder(pending, oldRaw, 1000), null);
});

test("exhaustive 1pt sweep across mixed heights has zero 2-cycle oscillation and stays monotonic", () => {
  const sections = [
    mkSec("s0", { collapsed: true }),     // 25pt
    mkSec("s1", { tabCount: 6 }),         // 220pt
    mkSec("s2", { tabCount: 0 }),         // 52pt
    mkSec("s3", { tabCount: 2 }),         // 92pt
    mkSec("s4", { collapsed: true }),     // 25pt
    mkSec("s5", { tabCount: 4 }),         // 156pt
  ];
  const spans = computeSectionSpans(sections);
  const totalH = spans[spans.length - 1].maxY;

  for (let startIdx = 0; startIdx < sections.length; startIdx++) {
    const sp = sections[startIdx].space;
    let drag = createSpaceDragSession({
      spaceId: sp.id,
      machine: null,
      collapsed: sections[startIdx].collapsed,
      startPointerY: 200,
      startHeaderWindowY: 190,
      startScrollY: 0,
      sections,
    });
    // Activate and sweep downward 1pt at a time: slot index must be monotonically non-decreasing
    let prevIdx = startIdx;
    for (let dy = 0; dy <= totalH + 40; dy += 2) {
      const s1 = stepSpaceDrag(drag, { pointerY: 200 + dy, scrollY: 0, sections });
      drag = s1.drag;
      const curIdx = drag.liveOrder.indexOf(sp.id);
      assert.ok(curIdx >= prevIdx, `downward sweep regressed for ${sp.id} at dy=${dy}: ${prevIdx} -> ${curIdx}`);
      // Holding same pointerY must NEVER oscillate
      const hold = stepSpaceDrag(drag, { pointerY: 200 + dy, scrollY: 0, sections });
      assert.equal(hold.reordered, false, `oscillation on hold for ${sp.id} at dy=${dy}`);
      prevIdx = curIdx;
    }
    assert.equal(drag.liveOrder.indexOf(sp.id), sections.length - 1);

    // Sweep back upward 1pt at a time: slot index must be monotonically non-increasing
    for (let dy = totalH + 40; dy >= -totalH - 40; dy -= 2) {
      const s2 = stepSpaceDrag(drag, { pointerY: 200 + dy, scrollY: 0, sections });
      drag = s2.drag;
      const curIdx = drag.liveOrder.indexOf(sp.id);
      assert.ok(curIdx <= prevIdx, `upward sweep regressed for ${sp.id} at dy=${dy}: ${prevIdx} -> ${curIdx}`);
      const hold = stepSpaceDrag(drag, { pointerY: 200 + dy, scrollY: 0, sections });
      assert.equal(hold.reordered, false, `oscillation on upward hold for ${sp.id} at dy=${dy}`);
      prevIdx = curIdx;
    }
    assert.equal(drag.liveOrder.indexOf(sp.id), 0);
  }
});

test("ui/body.js removes space-header blue drop line and wires Rex lifted card, Escape cancel, and window-wide commit", () => {
  const bodySrc = fs.readFileSync(BODY_PATH, "utf8");
  const cardSrc = fs.readFileSync(CARD_PATH, "utf8");

  // Extract renderSpaceSection body and ensure zero drop-target hairline remains
  const secStart = bodySrc.indexOf("renderSpaceSection(");
  const secEnd = bodySrc.indexOf("renderHostHead(", secStart);
  assert.ok(secStart > 0 && secEnd > secStart);
  const spaceSectionSrc = bodySrc.slice(secStart, secEnd);
  assert.equal(spaceSectionSrc.includes("isDropTarget"), false, "space header drop line must be removed");
  assert.equal(spaceSectionSrc.includes("dropAfter"), false, "space header dropAfter indicator must be removed");
  assert.ok(spaceSectionSrc.includes("sp-slot-"), "lifted space must leave an exact-height invisible slot");

  // Window-wide pointer tracking, window-wide release commit, Escape rollback, and lifted card overlay
  assert.ok(bodySrc.includes(".on_window_mouse_up(\"left\""));
  assert.ok(bodySrc.includes("e.key === \"escape\" && this.spaceDrag"));
  assert.ok(bodySrc.includes("renderSpaceDragCard("));
  assert.ok(bodySrc.includes("commitSpaceDragMoveIndex("));
  assert.ok(bodySrc.includes("syncSpaceDragAutoscroll("));

  // Lifted card renderer enforces 4pt outset, 20.5pt corner radius cap, and grabbing cursor
  assert.ok(cardSrc.includes("SPACE_DRAG_LIFT_OUTSET"));
  assert.ok(cardSrc.includes("SPACE_DRAG_CORNER_RADIUS"));
  assert.ok(cardSrc.includes(".cursor_grabbing()"));
  assert.ok(cardSrc.includes("renderActivitySectionDragCard"));

  // Activity section drag uses the same lifted card and removes legacy blue sectionDropLine
  assert.equal(bodySrc.includes("sectionDropLine"), false, "legacy Activity blue drop line must be removed");
  assert.equal(bodySrc.includes("wrapActivityItem"), false, "legacy Activity faded wrapper must be removed");
  assert.ok(bodySrc.includes("renderActivitySectionDragCard("));
  assert.ok(bodySrc.includes("commitActivitySectionDragOrder("));
});

test("Activity section drag supports variable heights (By Tab, callouts, By Space cards, collapsed) with zero oscillation", () => {
  const mkActSec = (id, { collapsed = false, childHeights = [] } = {}) => ({
    space: { id, machine: null, offline: false, name: id },
    collapsed,
    childHeights,
    isActivitySection: true,
  });

  // Pinned (3 x 42pt), Idle (4 x 42pt), Done (collapsed), Working (2 Space cards: 118pt, 164pt + 1 callout row 84pt)
  const sections = [
    mkActSec("pinned", { childHeights: [42, 42, 42] }),
    mkActSec("idle", { childHeights: [42, 42, 42, 42] }),
    mkActSec("done", { collapsed: true, childHeights: [42, 42] }),
    mkActSec("working", { childHeights: [118, 164, 84] }),
  ];

  // Exact metrics verify header mt(2) for first vs mt(10) for subsequent, plus mb(1) and 2pt gaps
  const firstM = measureActivitySectionMetrics({ first: true, collapsed: false, childHeights: [42, 42] });
  assert.equal(firstM.headTopMargin, 2);
  assert.deepEqual(firstM.rowHeights, [27, 42, 42]);
  assert.equal(firstM.listHeight, 27 + 2 + 42 + 2 + 42);
  assert.equal(firstM.visualHeight, 24 + 2 + 42 + 2 + 42);

  const collapsedM = measureActivitySectionMetrics({ first: false, collapsed: true, childHeights: [42, 42] });
  assert.equal(collapsedM.headTopMargin, 10);
  assert.deepEqual(collapsedM.rowHeights, [35]);
  assert.equal(collapsedM.visualHeight, 24);

  const spans = computeSectionSpans(sections);
  const totalH = spans[spans.length - 1].maxY;

  // Sweep every Activity section all the way down and back up: monotonic and zero hold oscillation
  for (let startIdx = 0; startIdx < sections.length; startIdx++) {
    const id = sections[startIdx].space.id;
    let drag = createSpaceDragSession({
      spaceId: id,
      machine: null,
      collapsed: sections[startIdx].collapsed,
      startPointerY: 160,
      startHeaderWindowY: 150,
      startScrollY: 0,
      sections,
    });
    assert.equal(drag.canDrag, true);

    let prevIdx = startIdx;
    for (let dy = 0; dy <= totalH + 40; dy += 4) {
      drag = stepSpaceDrag(drag, { pointerY: 160 + dy, scrollY: 0, sections }).drag;
      const curIdx = drag.liveOrder.indexOf(id);
      assert.ok(curIdx >= prevIdx, `Activity downward sweep regressed for ${id} at dy=${dy}`);
      const hold = stepSpaceDrag(drag, { pointerY: 160 + dy, scrollY: 0, sections });
      assert.equal(hold.reordered, false, `Activity oscillation on hold for ${id} at dy=${dy}`);
      prevIdx = curIdx;
    }
    assert.equal(drag.liveOrder.indexOf(id), sections.length - 1);

    for (let dy = totalH + 40; dy >= -totalH - 40; dy -= 4) {
      drag = stepSpaceDrag(drag, { pointerY: 160 + dy, scrollY: 0, sections }).drag;
      const curIdx = drag.liveOrder.indexOf(id);
      assert.ok(curIdx <= prevIdx, `Activity upward sweep regressed for ${id} at dy=${dy}`);
      const hold = stepSpaceDrag(drag, { pointerY: 160 + dy, scrollY: 0, sections });
      assert.equal(hold.reordered, false, `Activity upward oscillation on hold for ${id} at dy=${dy}`);
      prevIdx = curIdx;
    }
    assert.equal(drag.liveOrder.indexOf(id), 0);
  }
});

test("commitActivitySectionDragOrder updates state cleanly while preserving hidden empty sections", () => {
  const baseState = normalizeState({
    activitySectionOrder: ["pinned", "blocked", "failed", "idle", "done", "working"],
  });

  // Moving idle above pinned (blocked/failed are hidden) puts idle first
  const movedTop = commitActivitySectionDragOrder(baseState, {
    active: true,
    spaceId: "idle",
    originalOrder: ["pinned", "idle", "done", "working"],
    liveOrder: ["idle", "pinned", "done", "working"],
  });
  assert.deepEqual(movedTop.activitySectionOrder, ["idle", "pinned", "blocked", "failed", "done", "working"]);

  // Moving pinned after done preserves blocked/failed positions
  const movedAfter = commitActivitySectionDragOrder(baseState, {
    active: true,
    spaceId: "pinned",
    originalOrder: ["pinned", "idle", "done", "working"],
    liveOrder: ["idle", "done", "pinned", "working"],
  });
  assert.deepEqual(movedAfter.activitySectionOrder, ["blocked", "failed", "idle", "done", "pinned", "working"]);

  // No-op drag returns identical state reference
  const unchanged = commitActivitySectionDragOrder(baseState, {
    active: true,
    spaceId: "idle",
    originalOrder: ["pinned", "idle", "done", "working"],
    liveOrder: ["pinned", "idle", "done", "working"],
  });
  assert.equal(unchanged, baseState);
});


