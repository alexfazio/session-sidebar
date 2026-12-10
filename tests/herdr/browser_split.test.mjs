import test from "node:test";
import assert from "node:assert/strict";

import {
  MIN_SHORT_WINDOW_SIDE_WIDTH,
  MIN_SIDE_BY_SIDE_WIDTH,
  MIN_STACKED_HEIGHT,
  TERMINAL_BROWSER_BIN,
  TERMINAL_BROWSER_HERDR_ENV,
  buildTerminalBrowserArgv,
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

test("buildTerminalBrowserArgv enables Herdr double-buffer presenter and passes optional url and sshHost", () => {
  assert.ok(
    TERMINAL_BROWSER_HERDR_ENV.includes("PIXEL_SKIP_GRAPHICS_CHECK=1"),
    "must skip startup graphics probe so remote herdr-core DA1 stub replies cannot abort launch"
  );
  assert.deepEqual(buildTerminalBrowserArgv(), [
    "env",
    ...TERMINAL_BROWSER_HERDR_ENV,
    TERMINAL_BROWSER_BIN,
  ]);
  assert.deepEqual(buildTerminalBrowserArgv({ url: "https://fly.io" }), [
    "env",
    ...TERMINAL_BROWSER_HERDR_ENV,
    TERMINAL_BROWSER_BIN,
    "open",
    "https://fly.io",
  ]);
  assert.deepEqual(buildTerminalBrowserArgv({ sshHost: "hetzner-devbox", url: "https://fly.io" }), [
    "env",
    ...TERMINAL_BROWSER_HERDR_ENV,
    TERMINAL_BROWSER_BIN,
    "open",
    "--ssh",
    "hetzner-devbox",
    "https://fly.io",
  ]);
});

test("resolveBrowserSplitPlan opens terminal-browser in a split pane with adaptive direction and tab fallback", () => {
  const panes = [
    { pane: "p1", tab: "t1", focused: false },
    { pane: "p2", tab: "t1", focused: true },
  ];

  // Uses measured focused pane width (narrow -> down) even when rowWidth is wide
  const splitExisting = resolveBrowserSplitPlan({
    panes,
    spaceId: "sp1",
    measuredPaneWidth: 1140,
    estimatedMainWidth: 2288,
    paneHeight: 1356,
  });
  assert.equal(splitExisting.command, "pane.split");
  assert.equal(splitExisting.args.direction, "down");
  assert.equal(splitExisting.args.pane, "p2");
  assert.deepEqual(splitExisting.args.argv, buildTerminalBrowserArgv());

  // Falls back to estimatedMainWidth when pane width not yet measured
  const fallbackWidth = resolveBrowserSplitPlan({
    panes: [{ pane: "p1", tab: "t1", focused: false }],
    spaceId: "sp1",
    measuredPaneWidth: null,
    estimatedMainWidth: 2288,
    paneHeight: 1356,
  });
  assert.equal(fallbackWidth.command, "pane.split");
  assert.equal(fallbackWidth.args.direction, "right");
  assert.equal(fallbackWidth.args.pane, "p1");
  assert.deepEqual(fallbackWidth.args.argv, buildTerminalBrowserArgv());

  // Falls back to tab.new with terminal-browser argv when active space has no open pane
  const noPane = resolveBrowserSplitPlan({
    panes: [],
    spaceId: "sp1",
    sshHost: "hetzner-devbox",
    url: "https://fly.io",
    measuredPaneWidth: null,
    estimatedMainWidth: 2288,
    paneHeight: 1356,
  });
  assert.equal(noPane.command, "tab.new");
  assert.equal(noPane.args.space, "sp1");
  assert.deepEqual(
    noPane.args.argv,
    buildTerminalBrowserArgv({ sshHost: "hetzner-devbox", url: "https://fly.io" })
  );

  // Falls back to tab.new when no space exists
  const noSpace = resolveBrowserSplitPlan({
    panes: [],
    spaceId: null,
    measuredPaneWidth: null,
    estimatedMainWidth: null,
    paneHeight: null,
  });
  assert.equal(noSpace.command, "tab.new");
  assert.equal(noSpace.args.space, undefined);
  assert.deepEqual(noSpace.args.argv, buildTerminalBrowserArgv());
});
