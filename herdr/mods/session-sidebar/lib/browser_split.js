// Adaptive split direction and terminal-browser launch plan for Herdr panes.

export const MIN_SIDE_BY_SIDE_WIDTH = 1200;
export const MIN_STACKED_HEIGHT = 560;
export const MIN_SHORT_WINDOW_SIDE_WIDTH = 880;
export const TERMINAL_BROWSER_BIN = "terminal-browser";
export const TERMINAL_BROWSER_HERDR_ENV = [
  "PIXEL_SKIP_GRAPHICS_CHECK=1",
  "TERMINAL_BROWSER_FRAMES=inline",
  "TERMINAL_BROWSER_PRESENT=double-buffer",
];

// Shared in-memory live layout measurements across view copies (pane headers, sidebar body, tab bar).
const paneWidths = new Map();
let mainHeight = null;

export function recordPaneWidth(paneId, logicalWidth) {
  if (!paneId || !Number.isFinite(logicalWidth) || logicalWidth <= 0) return;
  paneWidths.set(paneId, logicalWidth);
}

export function getPaneWidth(paneId) {
  if (!paneId) return null;
  const w = paneWidths.get(paneId);
  return Number.isFinite(w) && w > 0 ? w : null;
}

export function prunePaneWidths(activePaneIds) {
  if (!activePaneIds) return;
  const live = activePaneIds instanceof Set ? activePaneIds : new Set(activePaneIds);
  for (const id of paneWidths.keys()) {
    if (!live.has(id)) paneWidths.delete(id);
  }
}

export function recordMainHeight(logicalHeight) {
  if (!Number.isFinite(logicalHeight) || logicalHeight <= 0) return;
  mainHeight = logicalHeight;
}

export function getMainHeight() {
  return Number.isFinite(mainHeight) && mainHeight > 0 ? mainHeight : null;
}

export function estimateMainWidth({
  rowWidth,
  panelVisible = false,
  panelWidth = 368,
  sheetGap = 8,
  leftMargin = 0,
  rightMargin = 8,
} = {}) {
  if (!Number.isFinite(rowWidth) || rowWidth <= 0) return null;
  const panelRoom = panelVisible ? Math.max(0, panelWidth) + Math.max(0, sheetGap) : 0;
  const width = rowWidth - panelRoom - Math.max(0, leftMargin) - Math.max(0, rightMargin);
  return width > 0 ? width : null;
}

export function chooseBrowserSplitDirection({ paneWidth, paneHeight = null } = {}) {
  if (!Number.isFinite(paneWidth) || paneWidth <= 0) return "right";
  if (paneWidth >= MIN_SIDE_BY_SIDE_WIDTH) return "right";
  if (
    Number.isFinite(paneHeight)
    && paneHeight > 0
    && paneHeight < MIN_STACKED_HEIGHT
    && paneWidth >= MIN_SHORT_WINDOW_SIDE_WIDTH
  ) {
    return "right";
  }
  return "down";
}

export function buildTerminalBrowserArgv({ url = null, sshHost = null } = {}) {
  const argv = ["env", ...TERMINAL_BROWSER_HERDR_ENV, TERMINAL_BROWSER_BIN];
  const cleanHost = typeof sshHost === "string" && sshHost.trim() ? sshHost.trim() : null;
  const cleanUrl = typeof url === "string" && url.trim() ? url.trim() : null;
  if (cleanHost || cleanUrl) {
    argv.push("open");
    if (cleanHost) argv.push("--ssh", cleanHost);
    if (cleanUrl) argv.push(cleanUrl);
  }
  return argv;
}

export function resolveBrowserSplitPlan({
  panes = [],
  spaceId = null,
  url = null,
  sshHost = null,
  measuredPaneWidth = null,
  estimatedMainWidth = null,
  paneHeight = null,
} = {}) {
  const argv = buildTerminalBrowserArgv({ url, sshHost });
  const target = panes.find((p) => p.focused) ?? panes[0] ?? null;
  if (!target) {
    if (spaceId) {
      return {
        command: "tab.new",
        args: { space: spaceId, argv },
        direction: "right",
      };
    }
    return {
      command: "tab.new",
      args: { argv },
      direction: "right",
    };
  }
  const paneWidth = Number.isFinite(measuredPaneWidth) && measuredPaneWidth > 0
    ? measuredPaneWidth
    : estimatedMainWidth;
  const direction = chooseBrowserSplitDirection({ paneWidth, paneHeight });
  return {
    command: "pane.split",
    args: { direction, pane: target.pane, argv },
    direction,
  };
}
