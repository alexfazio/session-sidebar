// Shared state persistence, live snapshot assembly, and Herdr action dispatchers.

import {
  agents,
  checking,
  focused,
  hc,
  home,
  machines,
  notify,
  openOverlay,
  panes,
  run,
  setShared,
  shared,
  spaces,
  terminals,
} from "herdr";
import {
  DEFAULT_COLOR,
  PALETTE,
  buildSnapshot,
} from "../lib/model.js";
import {
  SHARED_CACHE_KEY,
  SHARED_QUERY_KEY,
  SHARED_STATE_KEY,
  SPACE_COLORS_KEY,
  STATUS_META,
  forgetTabViewed,
  markTabSeenInState,
  normalizeState,
  popClosedTab,
  pushClosedTab,
  recordTabViewed,
  togglePinInState,
} from "../lib/state.js";
import { buildViewModel, nextTabAfterClose } from "../lib/view_model.js";

export function readState() {
  return normalizeState(shared(SHARED_STATE_KEY));
}

export function writeState(next) {
  if (checking()) return next;
  const norm = normalizeState(next);
  setShared(SHARED_STATE_KEY, norm);
  return norm;
}

export function updateState(fn) {
  return writeState(fn(readState()));
}

const SHARED_REVEAL_SEQ_KEY = "session-sidebar.revealSeq";

export function requestBodyRefresh() {
  if (!checking()) run("session-sidebar.refresh");
}

export function requestCollapseSync() {
  if (!checking()) run("session-sidebar.clear_peek");
}

export function readRevealSeq() {
  const n = shared(SHARED_REVEAL_SEQ_KEY);
  return typeof n === "number" && Number.isFinite(n) ? n : 0;
}

export function requestRevealActiveTab() {
  if (checking()) return;
  setShared(SHARED_REVEAL_SEQ_KEY, readRevealSeq() + 1);
  requestBodyRefresh();
}

export function readQuery() {
  const q = shared(SHARED_QUERY_KEY);
  return typeof q === "string" ? q : "";
}

export function writeQuery(query) {
  if (checking()) return;
  setShared(SHARED_QUERY_KEY, typeof query === "string" ? query : "");
}

export function readHostCache() {
  const raw = shared(SHARED_CACHE_KEY);
  return raw && typeof raw === "object" && !Array.isArray(raw) ? raw : {};
}

export function writeHostCache(cache) {
  if (checking()) return;
  setShared(SHARED_CACHE_KEY, cache);
}

export function ensureSpaceColors(rawSpaces, liveMachines, knownCoreMachines, machinesLoaded) {
  const colors = { ...(shared(SPACE_COLORS_KEY) ?? {}) };
  let changed = false;

  if (
    rawSpaces.length &&
    machinesLoaded &&
    liveMachines.length &&
    liveMachines.every((m) => m.layout === "ready") &&
    knownCoreMachines.every((m) => m.state === "connected" && liveMachines.some((slot) => slot.name === m.name))
  ) {
    const ids = new Set(rawSpaces.map((s) => s.id));
    for (const id of Object.keys(colors)) {
      if (!ids.has(id)) {
        delete colors[id];
        changed = true;
      }
    }
  }

  const counts = new Map(PALETTE.map(([token]) => [token, 0]));
  for (const color of Object.values(colors)) {
    if (counts.has(color)) counts.set(color, counts.get(color) + 1);
  }

  for (const s of rawSpaces) {
    if (colors[s.id] || s.name === "~") continue;
    let color = DEFAULT_COLOR;
    for (const [token, count] of counts) {
      if (count < counts.get(color)) color = token;
    }
    colors[s.id] = color;
    counts.set(color, counts.get(color) + 1);
    changed = true;
  }

  if (changed && !checking()) setShared(SPACE_COLORS_KEY, colors);
  return colors;
}

export function collectSnapshot({ gitByKey = {}, coreMachines = [], spaceColors = null } = {}) {
  const state = readState();
  const rawSpaces = spaces();
  const rawMachines = machines();
  const colors = spaceColors ?? (shared(SPACE_COLORS_KEY) ?? {});
  return buildSnapshot({
    spaces: rawSpaces,
    panes: panes(),
    agents: agents(),
    terminals: terminals(),
    machines: rawMachines,
    coreMachines,
    focused: focused(),
    gitByKey,
    spaceColors: colors,
    state,
    hostCache: readHostCache(),
    homeDir: home() ?? "",
    now: Date.now(),
  });
}

export function selectTab(tab) {
  if (!tab || tab.offline) return;
  updateState((s) => recordTabViewed(s, tab.id, Date.now()));
  run("tab.select", { id: tab.id });
  requestRevealActiveTab();
}

export function toggleTabPin(tab, effectivePinnedIds) {
  if (!tab || tab.offline) return;
  const wasPinned = effectivePinnedIds.includes(tab.id);
  const nextPinned = !wasPinned;
  const addrs = tab.agentAddresses ?? [];

  updateState((s) => {
    const updated = togglePinInState(s, tab.id, effectivePinnedIds);
    const unpinned = new Set(updated.unpinnedAgents);
    for (const addr of addrs) {
      if (nextPinned) unpinned.delete(addr);
      else unpinned.add(addr);
    }
    return { ...updated, unpinnedAgents: [...unpinned] };
  });

  if (!checking()) {
    for (const addr of addrs) {
      run("terminal.pin", { terminal: addr, pinned: nextPinned });
    }
  }
}

export function unpinAllTabs(snapshot) {
  const state = readState();
  const pinnedIds = new Set(state.pinnedTabIds);
  const allAgentAddrs = [];
  for (const tab of snapshot.tabsById.values()) {
    if (tab.agentPinned || pinnedIds.has(tab.id)) {
      allAgentAddrs.push(...tab.agentAddresses);
    }
  }
  updateState((s) => ({
    ...s,
    pinnedTabIds: [],
    unpinnedAgents: [...new Set([...s.unpinnedAgents, ...allAgentAddrs])],
  }));
  if (!checking()) {
    for (const addr of allAgentAddrs) {
      run("terminal.pin", { terminal: addr, pinned: false });
    }
  }
}

export function markTabSeen(tab) {
  if (!tab) return;
  if (tab.rawStatus !== "done" && tab.rawStatus !== "failed") return;
  updateState((s) => markTabSeenInState(s, tab.id, tab.rawStatus, tab.updatedAt ?? Date.now()));
}

export function recordClosedTab(tab) {
  if (!tab || tab.offline) return;
  updateState((s) => pushClosedTab(s, {
    spaceId: tab.spaceId,
    name: tab.named ? tab.name : "",
    folder: tab.folder,
    machine: tab.machine,
    argv: null,
  }));
}

export function closeTabNow(tab, { nextTab = undefined, anchor = null, excludeIds = null } = {}) {
  if (!tab || tab.offline) return;
  let targetNext = nextTab;
  if (targetNext === undefined) {
    const liveSnap = collectSnapshot();
    if (liveSnap.activeTabId === tab.id) {
      const liveVm = buildViewModel(liveSnap, readState(), readQuery());
      targetNext = nextTabAfterClose(liveVm, liveSnap, tab.id, anchor, excludeIds);
    }
  }
  recordClosedTab(tab);
  updateState((s) => {
    const cleaned = forgetTabViewed(s, tab.id);
    return {
      ...cleaned,
      pinnedTabIds: cleaned.pinnedTabIds.filter((id) => id !== tab.id),
    };
  });
  // Switch focus to the chosen neighbor BEFORE closing so Herdr never jumps to an unrelated space.
  if (targetNext && targetNext.id !== tab.id) {
    selectTab(targetNext);
  }
  run("tab.close", { id: tab.id, confirmed: true });
}

export function closeTabWithConfirm(tab, { anchor = null } = {}) {
  if (!tab || tab.offline) return;
  const st = tab.status;
  if (st === "working" || st === "blocked" || st === "failed") {
    openOverlay({
      mod: "session-sidebar",
      kind: "dialog",
      modal: true,
      width: 400,
      height: 184,
      props: {
        overlayView: "confirm",
        title: `Close "${tab.title}"?`,
        detail: `This tab is currently ${STATUS_META[st].label.toLowerCase()}. Closing ends its terminals; reopen starts a fresh shell in the same space.`,
        action: "close_tabs",
        tabIds: [tab.id],
      },
    });
    return;
  }
  closeTabNow(tab, { anchor });
}

export function closeOtherTabsWithConfirm(space, keepTabId, snapshot) {
  if (!space || space.offline) return;
  const others = space.tabIds
    .filter((id) => id !== keepTabId)
    .map((id) => snapshot.tabsById.get(id))
    .filter(Boolean);
  if (!others.length) return;
  const busy = others.filter((t) => t.status === "working" || t.status === "blocked" || t.status === "failed");
  if (busy.length > 0) {
    openOverlay({
      mod: "session-sidebar",
      kind: "dialog",
      modal: true,
      width: 400,
      height: 184,
      props: {
        overlayView: "confirm",
        title: `Close ${others.length} other ${others.length === 1 ? "tab" : "tabs"}?`,
        detail: `${busy.length} of them ${busy.length === 1 ? "is" : "are"} running or waiting for attention.`,
        action: "close_tabs",
        tabIds: others.map((t) => t.id),
        keepTabId,
      },
    });
    return;
  }
  const keepTab = snapshot.tabsById.get(keepTabId) ?? null;
  if (keepTab && others.some((t) => t.id === snapshot.activeTabId)) {
    selectTab(keepTab);
  }
  for (const t of others) closeTabNow(t, { nextTab: null });
}

export function reopenLastClosedTab(snapshot) {
  const { state: next, entry } = popClosedTab(readState());
  if (!entry) {
    notify({ title: "No closed tab to reopen", level: "info", timeout: 2200 });
    return;
  }
  writeState(next);
  const targetSpace = snapshot.spacesById.get(entry.spaceId)
    ?? snapshot.spaces.find((s) => !s.offline && s.machine === entry.machine)
    ?? snapshot.spaces.find((s) => !s.offline);
  if (!targetSpace) return;
  const args = { space: targetSpace.id };
  if (entry.name) args.name = entry.name;
  if (entry.folder) args.folder = entry.folder;
  run("tab.new", args);
  notify({
    title: `Reopened ${entry.name || "tab"}`,
    body: `Started a fresh terminal in ${targetSpace.name}.`,
    level: "info",
    timeout: 2600,
  });
}

export async function fetchCoreMachines() {
  const result = await hc(["machine", "ls", "--json"]);
  if (result.code !== 0) return null;
  try {
    return (JSON.parse(result.stdout).machines ?? []).filter((m) => !m.temporary);
  } catch {
    return null;
  }
}

export function openViewMenu(at = { x: 162, y: 46 }) {
  openOverlay({
    mod: "session-sidebar",
    kind: "popup",
    width: 432,
    height: 262,
    at,
    props: { overlayView: "view", tab: "group" },
  });
}

export function openStatusFilterMenu(at = { x: 204, y: 46 }) {
  openOverlay({
    mod: "session-sidebar",
    kind: "popup",
    width: 220,
    height: 326,
    at,
    props: { overlayView: "status" },
  });
}

export function openInboxPopover(at = { x: 238, y: 46 }) {
  openOverlay({
    mod: "session-sidebar",
    kind: "popup",
    width: 344,
    height: 432,
    at,
    props: { overlayView: "inbox" },
  });
}

export function openPicker() {
  openOverlay({
    mod: "session-sidebar",
    kind: "popup",
    at: "top",
    offset: 52,
    width: 388,
    height: 0.76,
    props: { overlayView: "picker" },
  });
}

export function openTabMenu(tab, groupKey = null, { fromTabBar = false } = {}) {
  const hasMarkSeen = tab.status === "done" || tab.status === "failed";
  const inPinned = groupKey === "pinned";
  const showMove = !fromTabBar && (inPinned || (typeof groupKey === "string" && groupKey.startsWith("space:") && readState().sortBy === "manual"));
  const height = fromTabBar
    ? (hasMarkSeen ? 176 : 150)
    : showMove
      ? (hasMarkSeen ? 212 : 186)
      : (hasMarkSeen ? 150 : 124);
  openOverlay({
    mod: "session-sidebar",
    kind: "popup",
    width: 240,
    height,
    props: { overlayView: "menu", menu: "tab", tabId: tab.id, groupKey, fromTabBar },
  });
}

export function openSpaceMenu(space) {
  openOverlay({
    mod: "session-sidebar",
    kind: "popup",
    width: 232,
    height: 292,
    props: { overlayView: "menu", menu: "space", spaceId: space.id },
  });
}

export function openHostMenu(host) {
  openOverlay({
    mod: "session-sidebar",
    kind: "popup",
    width: 208,
    height: host.local ? 42 : 68,
    props: { overlayView: "menu", menu: "host", hostKey: host.key },
  });
}

export function openPinnedMenu() {
  openOverlay({
    mod: "session-sidebar",
    kind: "popup",
    width: 188,
    height: 42,
    props: { overlayView: "menu", menu: "pinned" },
  });
}

export function openTopbarMenu() {
  openOverlay({
    mod: "session-sidebar",
    kind: "popup",
    width: 218,
    height: 94,
    props: { overlayView: "menu", menu: "topbar" },
  });
}
