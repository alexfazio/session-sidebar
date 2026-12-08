// Persisted state normalization and pure state transitions for Herdr Session Sidebar.

export const SHARED_STATE_KEY = "session-sidebar.state";
export const SHARED_CACHE_KEY = "session-sidebar.hostCache";
export const SHARED_QUERY_KEY = "session-sidebar.query";
export const SHARED_CLOSED_KEY = "session-sidebar.closedTabs";
export const SPACE_COLORS_KEY = "space.colors";

export const STATUS_ORDER = ["blocked", "failed", "working", "done", "idle"];
export const DEFAULT_ACTIVITY_SECTIONS = Object.freeze(["pinned", ...STATUS_ORDER]);

export const STATUS_META = {
  blocked: { label: "Needs you", rank: 5 },
  failed:  { label: "Failed",    rank: 4 },
  working: { label: "Working",   rank: 3 },
  done:    { label: "Done",      rank: 2 },
  idle:    { label: "Idle",      rank: 1 },
};

export const GROUP_MODES = {
  host: "Host",
  space: "Space",
  status: "Status",
};

export const SORT_MODES = {
  manual: "Manual",
  updated: "Recent state age",
  name: "Name (A–Z)",
};

export const SORT_SHORT_LABELS = {
  manual: "Manual",
  updated: "Recent age",
  name: "Name",
};

export const DEFAULT_STATE = Object.freeze({
  groupBy: "host",
  sortBy: "manual",
  activity: false,
  hostsFilter: null,   // null = all hosts; string[] = explicit allow-list of host keys
  statusFilter: null,  // null = all statuses; string[] = explicit allow-list
  showPinnedInActivity: true,
  activitySectionOrder: DEFAULT_ACTIVITY_SECTIONS,
  pinnedTabIds: [],    // ordered tab ids pinned by the user (includes non-agent tabs)
  unpinnedAgents: [],  // agent addresses explicitly unpinned while waiting on hc label echo
  seenByTab: {},       // { [tabId]: { status: "done" | "failed", at: number } }
  collapsed: [],       // string[] keys: "sec:pinned", "host:<key>", "space:<id>", "status:<st>"
  discOpen: false,
  closedStack: [],     // LIFO list of { spaceId, name, folder, machine, argv? }
  showFilterBtn: true,
  showActivityBtn: true,
  showInboxBtn: false, // Hidden by default; enabled via right-click topbar menu
});

const VALID_TOPBAR_KEYS = new Set(["showFilterBtn", "showActivityBtn", "showInboxBtn"]);

const VALID_BASE_GROUPS = new Set(["host", "space"]);
const VALID_SORTS = new Set(Object.keys(SORT_MODES));
const VALID_STATUSES = new Set(STATUS_ORDER);
const VALID_ACTIVITY_SECTIONS = new Set(DEFAULT_ACTIVITY_SECTIONS);
const MAX_CLOSED_STACK = 20;

function normalizeActivitySectionOrder(list) {
  const seen = new Set();
  const out = [];
  if (Array.isArray(list)) {
    for (const item of list) {
      if (typeof item !== "string" || !VALID_ACTIVITY_SECTIONS.has(item) || seen.has(item)) continue;
      seen.add(item);
      out.push(item);
    }
  }
  for (const item of DEFAULT_ACTIVITY_SECTIONS) {
    if (!seen.has(item)) out.push(item);
  }
  return out;
}

function uniqueStrings(list) {
  if (!Array.isArray(list)) return [];
  const seen = new Set();
  const out = [];
  for (const item of list) {
    if (typeof item !== "string" || !item || seen.has(item)) continue;
    seen.add(item);
    out.push(item);
  }
  return out;
}

export function normalizeState(raw) {
  const src = raw && typeof raw === "object" && !Array.isArray(raw) ? raw : {};
  const legacyStatusGroup = src.groupBy === "status";
  const groupBy = VALID_BASE_GROUPS.has(src.groupBy) ? src.groupBy : DEFAULT_STATE.groupBy;
  const sortBy = VALID_SORTS.has(src.sortBy) ? src.sortBy : DEFAULT_STATE.sortBy;
  const activity = Boolean(src.activity) || legacyStatusGroup;

  const hostsFilter = Array.isArray(src.hostsFilter) ? uniqueStrings(src.hostsFilter) : null;
  const rawStatuses = Array.isArray(src.statusFilter)
    ? uniqueStrings(src.statusFilter).filter((st) => VALID_STATUSES.has(st))
    : null;
  const statusFilter = rawStatuses && rawStatuses.length > 0 && rawStatuses.length < STATUS_ORDER.length
    ? rawStatuses
    : null;
  const showPinnedInActivity = typeof src.showPinnedInActivity === "boolean"
    ? src.showPinnedInActivity
    : DEFAULT_STATE.showPinnedInActivity;
  const activitySectionOrder = normalizeActivitySectionOrder(src.activitySectionOrder);

  const pinnedTabIds = uniqueStrings(src.pinnedTabIds);
  const unpinnedAgents = uniqueStrings(src.unpinnedAgents);
  const collapsed = uniqueStrings(src.collapsed);
  const discOpen = Boolean(src.discOpen);

  const seenByTab = {};
  if (src.seenByTab && typeof src.seenByTab === "object" && !Array.isArray(src.seenByTab)) {
    for (const [tabId, rec] of Object.entries(src.seenByTab)) {
      if (!tabId || !rec || typeof rec !== "object") continue;
      if ((rec.status === "done" || rec.status === "failed") && typeof rec.at === "number" && Number.isFinite(rec.at)) {
        seenByTab[tabId] = { status: rec.status, at: rec.at };
      }
    }
  }

  const closedStack = [];
  if (Array.isArray(src.closedStack)) {
    for (const entry of src.closedStack.slice(-MAX_CLOSED_STACK)) {
      if (!entry || typeof entry !== "object" || typeof entry.spaceId !== "string") continue;
      closedStack.push({
        spaceId: entry.spaceId,
        name: typeof entry.name === "string" ? entry.name : "",
        folder: typeof entry.folder === "string" ? entry.folder : "",
        machine: typeof entry.machine === "string" ? entry.machine : null,
        argv: Array.isArray(entry.argv) ? entry.argv.filter((a) => typeof a === "string") : null,
      });
    }
  }

  const showFilterBtn = typeof src.showFilterBtn === "boolean" ? src.showFilterBtn : DEFAULT_STATE.showFilterBtn;
  const showActivityBtn = typeof src.showActivityBtn === "boolean" ? src.showActivityBtn : DEFAULT_STATE.showActivityBtn;
  const showInboxBtn = typeof src.showInboxBtn === "boolean" ? src.showInboxBtn : DEFAULT_STATE.showInboxBtn;

  return {
    groupBy,
    sortBy,
    activity,
    hostsFilter: hostsFilter && hostsFilter.length > 0 ? hostsFilter : null,
    statusFilter,
    showPinnedInActivity,
    activitySectionOrder,
    pinnedTabIds,
    unpinnedAgents,
    seenByTab,
    collapsed,
    discOpen,
    closedStack,
    showFilterBtn,
    showActivityBtn,
    showInboxBtn,
  };
}

export function toggleHostFilter(state, hostKey, allHostKeys) {
  const known = uniqueStrings(allHostKeys);
  const active = new Set(state.hostsFilter ?? known);
  if (active.has(hostKey)) {
    if (active.size <= 1) return state;
    active.delete(hostKey);
  } else {
    active.add(hostKey);
  }
  const ordered = known.filter((k) => active.has(k));
  for (const k of active) if (!ordered.includes(k)) ordered.push(k);
  const nextFilter = known.length > 0 && ordered.length === known.length && known.every((k) => active.has(k))
    ? null
    : ordered;
  return { ...state, hostsFilter: nextFilter };
}

export function setHostPreset(state, preset, hosts) {
  if (preset === "all") return { ...state, hostsFilter: null };
  if (preset === "online") {
    const online = (hosts ?? []).filter((h) => h.online).map((h) => h.key);
    return { ...state, hostsFilter: online.length ? online : state.hostsFilter };
  }
  return state;
}

export function toggleStatusFilter(state, status) {
  if (!VALID_STATUSES.has(status)) return state;
  const active = new Set(state.statusFilter ?? STATUS_ORDER);
  if (active.has(status)) {
    if (active.size <= 1) return state;
    active.delete(status);
  } else {
    active.add(status);
  }
  const ordered = STATUS_ORDER.filter((st) => active.has(st));
  return {
    ...state,
    statusFilter: ordered.length === STATUS_ORDER.length ? null : ordered,
  };
}

export function setStatusPreset(state, preset) {
  if (preset === "all") return { ...state, statusFilter: null, showPinnedInActivity: true };
  return state;
}

export function togglePinnedInActivity(state) {
  return { ...state, showPinnedInActivity: !state.showPinnedInActivity };
}

export function reorderActivitySections(state, sourceId, targetId, after = false) {
  if (!VALID_ACTIVITY_SECTIONS.has(sourceId) || !VALID_ACTIVITY_SECTIONS.has(targetId) || sourceId === targetId) {
    return state;
  }
  const list = normalizeActivitySectionOrder(state.activitySectionOrder).filter((id) => id !== sourceId);
  let at = list.indexOf(targetId);
  if (at < 0) at = list.length;
  else if (after) at += 1;
  list.splice(at, 0, sourceId);
  return { ...state, activitySectionOrder: list };
}

export function setGroupingMode(state, mode) {
  if (mode === "status") return { ...state, activity: true };
  if (mode === "host" || mode === "space") return { ...state, groupBy: mode, activity: false };
  return state;
}

export function toggleActivityMode(state) {
  return { ...state, activity: !state.activity };
}

export function togglePinInState(state, tabId, effectivePinnedIds = null) {
  if (!tabId) return state;
  const current = uniqueStrings(effectivePinnedIds ?? state.pinnedTabIds);
  const isPinned = current.includes(tabId);
  const next = isPinned
    ? current.filter((id) => id !== tabId)
    : [tabId, ...current];
  const collapsed = !isPinned && Array.isArray(state.collapsed) && state.collapsed.includes("sec:pinned")
    ? state.collapsed.filter((k) => k !== "sec:pinned")
    : state.collapsed;
  return { ...state, pinnedTabIds: next, collapsed };
}

export function reorderPinnedIds(state, effectivePinnedIds, sourceId, targetId, after = false) {
  if (!sourceId || !targetId || sourceId === targetId) return state;
  const list = uniqueStrings(effectivePinnedIds ?? state.pinnedTabIds).filter((id) => id !== sourceId);
  let at = list.indexOf(targetId);
  if (at < 0) at = list.length;
  else if (after) at += 1;
  list.splice(at, 0, sourceId);
  return { ...state, pinnedTabIds: list };
}

export function markTabSeenInState(state, tabId, rawStatus, timestamp) {
  if (!tabId || (rawStatus !== "done" && rawStatus !== "failed")) return state;
  const at = typeof timestamp === "number" && Number.isFinite(timestamp) ? timestamp : Date.now();
  return {
    ...state,
    seenByTab: {
      ...state.seenByTab,
      [tabId]: { status: rawStatus, at },
    },
  };
}

export function isTabMarkedSeen(state, tabId, rawStatus, updatedAt) {
  if (rawStatus !== "done" && rawStatus !== "failed") return false;
  const rec = state?.seenByTab?.[tabId];
  if (!rec || rec.status !== rawStatus) return false;
  if (typeof updatedAt === "number" && Number.isFinite(updatedAt)) {
    return rec.at >= updatedAt;
  }
  return true;
}

export function toggleCollapseKey(state, key) {
  const set = new Set(state.collapsed);
  if (set.has(key)) set.delete(key);
  else set.add(key);
  return { ...state, collapsed: [...set] };
}

export function expandCollapsedKeys(state, keysToExpand) {
  if (!state?.collapsed?.length || !keysToExpand?.length) return state;
  const drop = new Set(keysToExpand);
  const next = state.collapsed.filter((k) => !drop.has(k));
  if (next.length === state.collapsed.length) return state;
  return { ...state, collapsed: next };
}

export function toggleCollapseAllSpaces(state, spaceIds) {
  const keys = uniqueStrings(spaceIds).map((id) => `space:${id}`);
  if (!keys.length) return state;
  const set = new Set(state.collapsed);
  const allCollapsed = keys.every((k) => set.has(k));
  for (const k of keys) {
    if (allCollapsed) set.delete(k);
    else set.add(k);
  }
  return { ...state, collapsed: [...set] };
}

export function collapseOtherSpaces(state, keepSpaceId, spaceIds) {
  const set = new Set(state.collapsed);
  for (const id of uniqueStrings(spaceIds)) {
    const key = `space:${id}`;
    if (id === keepSpaceId) set.delete(key);
    else set.add(key);
  }
  return { ...state, collapsed: [...set] };
}

export function pushClosedTab(state, entry) {
  if (!entry || typeof entry.spaceId !== "string") return state;
  const next = [...state.closedStack, {
    spaceId: entry.spaceId,
    name: typeof entry.name === "string" ? entry.name : "",
    folder: typeof entry.folder === "string" ? entry.folder : "",
    machine: typeof entry.machine === "string" ? entry.machine : null,
    argv: Array.isArray(entry.argv) ? entry.argv.filter((a) => typeof a === "string") : null,
  }].slice(-MAX_CLOSED_STACK);
  return { ...state, closedStack: next };
}

export function popClosedTab(state) {
  if (!state.closedStack.length) return { state, entry: null };
  const next = state.closedStack.slice(0, -1);
  const entry = state.closedStack[state.closedStack.length - 1];
  return { state: { ...state, closedStack: next }, entry };
}

export function toggleTopbarItem(state, key) {
  if (!VALID_TOPBAR_KEYS.has(key)) return state;
  return { ...state, [key]: !state[key] };
}
