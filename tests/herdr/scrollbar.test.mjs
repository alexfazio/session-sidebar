import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  OVERLAY_SCROLLBAR_FADE_MS,
  computeOverlayScrollbar,
  scrollIndexForTrackPosition,
} from "../../herdr/mods/session-sidebar/lib/scrollbar.js";
import {
  SIDEBAR_GRID,
  sidebarContentWidth,
} from "../../herdr/mods/session-sidebar/lib/sidebar_grid.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const LAYOUT_PATH = path.resolve(__dirname, "../../herdr/layouts/session-sidebar.json");

test("computeOverlayScrollbar hides when content fits and computes proportional thumb geometry when overflowing", () => {
  // No overflow or unmeasured viewport -> hidden
  assert.equal(computeOverlayScrollbar({ offsetY: 0, contentHeight: 400, viewportHeight: 600, trackHeight: 594 }), null);
  assert.equal(computeOverlayScrollbar({ offsetY: 0, contentHeight: 600, viewportHeight: 600, trackHeight: 594 }), null);
  assert.equal(computeOverlayScrollbar({ offsetY: 0, contentHeight: 0, viewportHeight: 0, trackHeight: 0 }), null);

  // 2x overflow at top -> 50% thumb height, thumbTop = 0
  const top = computeOverlayScrollbar({ offsetY: 0, contentHeight: 1200, viewportHeight: 600, trackHeight: 600 });
  assert.deepEqual(top, { thumbTop: 0, thumbHeight: 300, maxOffset: 600, progress: 0 });

  // 2x overflow at midpoint -> thumb centered
  const mid = computeOverlayScrollbar({ offsetY: 300, contentHeight: 1200, viewportHeight: 600, trackHeight: 600 });
  assert.deepEqual(mid, { thumbTop: 150, thumbHeight: 300, maxOffset: 600, progress: 0.5 });

  // 2x overflow at bottom (and overscroll clamped) -> flush with track end
  const bot = computeOverlayScrollbar({ offsetY: 900, contentHeight: 1200, viewportHeight: 600, trackHeight: 600 });
  assert.deepEqual(bot, { thumbTop: 300, thumbHeight: 300, maxOffset: 600, progress: 1 });

  // Very tall list clamps thumb height to minThumbHeight (28pt) and keeps thumb inside track
  const tall = computeOverlayScrollbar({ offsetY: 9500, contentHeight: 10000, viewportHeight: 500, trackHeight: 500 });
  assert.equal(tall.thumbHeight, 28);
  assert.equal(tall.thumbTop, 472);

  // Fade-out duration stays snappy (Apple overlay NSScroller feel, well under 1s)
  assert.ok(OVERLAY_SCROLLBAR_FADE_MS >= 450 && OVERLAY_SCROLLBAR_FADE_MS <= 800);
});

test("scrollIndexForTrackPosition maps track click/drag positions to valid row indices", () => {
  assert.equal(scrollIndexForTrackPosition({ localY: 0, trackHeight: 500, thumbHeight: 50, itemCount: 40 }), 0);
  assert.equal(scrollIndexForTrackPosition({ localY: 250, trackHeight: 500, thumbHeight: 50, itemCount: 40 }), 20);
  assert.equal(scrollIndexForTrackPosition({ localY: 500, trackHeight: 500, thumbHeight: 50, itemCount: 40 }), 39);
  assert.equal(scrollIndexForTrackPosition({ localY: 10, trackHeight: 500, thumbHeight: 50, itemCount: 0 }), null);
});

test("session-sidebar layout terminal_padding leaves clear horizontal margin for text and the 8px terminal scrollbar lane", () => {
  const layout = JSON.parse(fs.readFileSync(LAYOUT_PATH, "utf8"));
  assert.ok(Array.isArray(layout.terminal_padding) && layout.terminal_padding.length === 2);
  const [padX, padY] = layout.terminal_padding;
  // Horizontal padding must exceed Herdr's 8px right scrollbar hit lane and match Rex's breathing room
  assert.ok(padX >= 14 && padX <= 20, `expected horizontal padding 14..20, got ${padX}`);
  assert.ok(padY >= 8 && padY <= 14, `expected vertical padding 8..14, got ${padY}`);
});

test("SIDEBAR_GRID unifies left/right symmetry and vertical content axes across all sidebar bands", () => {
  // Standalone rows (with 1pt transparent border), borderless By Space card rows, and headers
  // all land on the exact same 20pt left and right content axes (matching Rex's 10pt outer + 10pt inner grid).
  const standaloneAxis = SIDEBAR_GRID.outerX + SIDEBAR_GRID.tabRowBorder + SIDEBAR_GRID.tabRowPadX;
  const cardRowAxis = SIDEBAR_GRID.outerX + SIDEBAR_GRID.cardRowPadX;
  const headerAxis = SIDEBAR_GRID.outerX + SIDEBAR_GRID.headerPadX;

  assert.equal(standaloneAxis, SIDEBAR_GRID.contentX);
  assert.equal(cardRowAxis, SIDEBAR_GRID.contentX);
  assert.equal(headerAxis, SIDEBAR_GRID.contentX);
  assert.equal(SIDEBAR_GRID.contentX, 20);

  // Content width subtracts symmetric outer margins and clamps safely on narrow widths
  assert.equal(sidebarContentWidth(), 283);
  assert.equal(sidebarContentWidth(303), 283);
  assert.equal(sidebarContentWidth(264), 244);
  assert.equal(sidebarContentWidth(60), 80);
});
