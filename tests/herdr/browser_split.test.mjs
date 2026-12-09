import test from "node:test";
import assert from "node:assert/strict";

import {
  BROWSER_MOD_NAME,
  BROWSER_MOD_PART,
  MIN_SHORT_WINDOW_SIDE_WIDTH,
  MIN_SIDE_BY_SIDE_WIDTH,
  MIN_STACKED_HEIGHT,
  buildBrowserPaneProps,
  chooseBrowserSplitDirection,
  estimateMainWidth,
  resolveBrowserSplitPlan,
} from "../../herdr/mods/session-sidebar/lib/browser_split.js";

test("chooseBrowserSplitDirection splits right when pane is wide enough and down when narrow", () => {
  // Full-screen 2560x1410 (sidebar 264 -> pane ~2288x1356)
  assert.equal(chooseBrowserSplitDirection({ paneWidth: 2288, paneHeight: 1356 }), "right");

  // Full-screen 14" MacBook Pro (1512x982, sidebar 264 -> pane ~1240x928)
  assert.equal(chooseBrowserSplitDirection({ paneWidth: 1240, paneHeight: 928 }), "right");

  // Exact side-by-side threshold
  assert.equal(chooseBrowserSplitDirection({ paneWidth: MIN_SIDE_BY_SIDE_WIDTH, paneHeight: 1000 }), "right");
  assert.equal(chooseBrowserSplitDirection({ paneWidth: MIN_SIDE_BY_SIDE_WIDTH - 1, paneHeight: 1000 }), "down");

  // Half-screen on 2560x1440 (window ~1344x1410, sidebar 264 -> pane ~1072x1356)
  assert.equal(chooseBrowserSplitDirection({ paneWidth: 1072, paneHeight: 1356 }), "down");

  // Half-screen on 14" MacBook Pro (window 756x982 -> pane ~484x928)
  assert.equal(chooseBrowserSplitDirection({ paneWidth: 484, paneHeight: 928 }), "down");

  // Already-split column on 2560x1410 (pane ~1140x1356) splits down instead of 3 narrow columns
  assert.equal(chooseBrowserSplitDirection({ paneWidth: 1140, paneHeight: 1356 }), "down");
});

test("chooseBrowserSplitDirection avoids crushing short wide windows vertically and handles missing measurements", () => {
  assert.equal(
    chooseBrowserSplitDirection({ paneWidth: MIN_SHORT_WINDOW_SIDE_WIDTH, paneHeight: MIN_STACKED_HEIGHT - 100 }),
    "right"
  );
  assert.equal(
    chooseBrowserSplitDirection({ paneWidth: MIN_SHORT_WINDOW_SIDE_WIDTH - 80, paneHeight: MIN_STACKED_HEIGHT - 100 }),
    "down"
  );
  assert.equal(chooseBrowserSplitDirection({ paneWidth: 1072, paneHeight: null }), "down");
  assert.equal(chooseBrowserSplitDirection({ paneWidth: 1400, paneHeight: null }), "right");
  assert.equal(chooseBrowserSplitDirection({ paneWidth: Infinity, paneHeight: null }), "right");
  assert.equal(chooseBrowserSplitDirection({ paneWidth: null, paneHeight: null }), "right");
});

test("estimateMainWidth subtracts visible right panel and horizontal margins", () => {
  assert.equal(
    estimateMainWidth({
      rowWidth: 1080,
      panelVisible: false,
      panelWidth: 368,
      sheetGap: 8,
      leftMargin: 0,
      rightMargin: 8,
    }),
    1072
  );

  assert.equal(
    estimateMainWidth({
      rowWidth: 1500,
      panelVisible: true,
      panelWidth: 368,
      sheetGap: 8,
      leftMargin: 0,
      rightMargin: 8,
    }),
    1116
  );

  assert.equal(estimateMainWidth({ rowWidth: Infinity, panelVisible: false }), null);
});

test("buildBrowserPaneProps carries native mod part and optional machine/url without empty fields", () => {
  assert.deepEqual(buildBrowserPaneProps(), { part: BROWSER_MOD_PART });
  assert.deepEqual(buildBrowserPaneProps({ machine: "hetzner-devbox" }), {
    part: BROWSER_MOD_PART,
    machine: "hetzner-devbox",
  });
  assert.deepEqual(buildBrowserPaneProps({ machine: "  ", url: "https://fly.io" }), {
    part: BROWSER_MOD_PART,
    url: "https://fly.io",
  });
});

test("resolveBrowserSplitPlan opens native GPUI browser mod pane with adaptive split direction and remote machine context", () => {
  const panes = [
    { pane: "p1", tab: "t1", focused: false },
    { pane: "p2", tab: "t1", focused: true },
  ];

  // Uses measured focused pane width (narrow -> down) even when rowWidth is wide
  const splitExisting = resolveBrowserSplitPlan({
    panes,
    spaceId: "sp1",
    machine: "hetzner-devbox",
    measuredPaneWidth: 1140,
    estimatedMainWidth: 2288,
    paneHeight: 1356,
  });
  assert.equal(splitExisting.command, "pane.split");
  assert.equal(splitExisting.args.direction, "down");
  assert.equal(splitExisting.args.pane, "p2");
  assert.equal(splitExisting.args.mod, BROWSER_MOD_NAME);
  assert.deepEqual(splitExisting.args.props, { part: BROWSER_MOD_PART, machine: "hetzner-devbox" });

  // Falls back to estimatedMainWidth when pane width not yet measured
  const fallbackWidth = resolveBrowserSplitPlan({
    panes: [{ pane: "p1", tab: "t1", focused: false }],
    spaceId: "sp1",
    machine: null,
    measuredPaneWidth: null,
    estimatedMainWidth: 2288,
    paneHeight: 1356,
  });
  assert.equal(fallbackWidth.command, "pane.split");
  assert.equal(fallbackWidth.args.direction, "right");
  assert.equal(fallbackWidth.args.pane, "p1");
  assert.deepEqual(fallbackWidth.args.props, { part: BROWSER_MOD_PART });

  // Falls back to tab.new with mod pane when active space has no open pane
  const noPane = resolveBrowserSplitPlan({
    panes: [],
    spaceId: "sp1",
    machine: "mbp",
    url: "https://fly.io",
    measuredPaneWidth: null,
    estimatedMainWidth: 2288,
    paneHeight: 1356,
  });
  assert.equal(noPane.command, "tab.new");
  assert.equal(noPane.args.space, "sp1");
  assert.equal(noPane.args.mod, BROWSER_MOD_NAME);
  assert.deepEqual(noPane.args.props, { part: BROWSER_MOD_PART, machine: "mbp", url: "https://fly.io" });

  // Falls back to tab.new when no space exists
  const noSpace = resolveBrowserSplitPlan({
    panes: [],
    spaceId: null,
    machine: null,
    measuredPaneWidth: null,
    estimatedMainWidth: null,
    paneHeight: null,
  });
  assert.equal(noSpace.command, "tab.new");
  assert.equal(noSpace.args.mod, BROWSER_MOD_NAME);
});
