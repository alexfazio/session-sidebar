import test from "node:test";
import assert from "node:assert/strict";

import {
  OVERLAY_SCROLLBAR_HOVER_LANE_WIDTH,
  OVERLAY_SCROLLBAR_RIGHT_INSET,
  SIDEBAR_LIST_PAD_RIGHT,
} from "../../herdr/mods/session-sidebar/lib/scrollbar.js";
import { buildLiquidGlassSpec } from "../../herdr/mods/session-sidebar/lib/liquid_glass_geom.js";

test("sidebar list right padding keeps a clear non-overlapping gutter for the overlay scrollbar", () => {
  // Even when the scrollbar expands on hover, its leftmost edge stays strictly to the right of tab rows.
  const expandedFootprint = OVERLAY_SCROLLBAR_RIGHT_INSET + OVERLAY_SCROLLBAR_HOVER_LANE_WIDTH;
  assert.ok(
    SIDEBAR_LIST_PAD_RIGHT >= expandedFootprint + 3,
    `expected list right padding (${SIDEBAR_LIST_PAD_RIGHT}pt) >= scrollbar expanded footprint (${expandedFootprint}pt) + 3pt gap`
  );
});

test("buildLiquidGlassSpec generates directional NW/SE specular arcs and vanishing NE/SW corners for both normal pills and taller Activity cards", () => {
  // 1. Standard 1-line pill (240x30, r=15 -> no straight vertical sides)
  const pill = buildLiquidGlassSpec({ width: 240, height: 30, radius: 15 });
  assert.equal(pill.radius, 15);
  assert.equal(pill.hasVerticalSides, false);
  // NW and SE carry the directional peak; NE and SW split at 45° and vanish to 0 alpha
  assert.ok(pill.nwArc.length === 1 && pill.seArc.length === 1);
  assert.equal(pill.neFadeOut.toAlpha, 0);
  assert.equal(pill.neFadeIn.fromAlpha, 0);
  assert.equal(pill.swFadeOut.toAlpha, 0);
  assert.equal(pill.swFadeIn.fromAlpha, 0);
  // 45° vanishing midpoints lie exactly on the circle of radius (r - 0.5)
  const rr = 14.5;
  const dxNe = pill.neMid.x - (240 - 0.5 - rr);
  const dyNe = pill.neMid.y - (0.5 + rr);
  assert.ok(Math.abs(Math.hypot(dxNe, dyNe) - rr) < 1e-6);

  // 2. Taller 2-line Activity tab (240x44, r=16 -> same directional Liquid Glass with vertical sides)
  const act = buildLiquidGlassSpec({ width: 240, height: 44, radius: 16 });
  assert.equal(act.radius, 16);
  assert.equal(act.hasVerticalSides, true);
  assert.ok(act.leftEdge.y1 > act.leftEdge.y0);
  assert.ok(act.rightEdge.y1 > act.rightEdge.y0);

  // 3. Tiny/unmeasured inputs clamp safely
  assert.equal(buildLiquidGlassSpec({ width: 0, height: 30, radius: 15 }), null);
});
