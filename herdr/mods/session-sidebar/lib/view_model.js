// Pure sidebar view-model projection: Pinned, Host/Space/Status/Activity sections,
// filters, search match segments, attention queue, agent order, and 1:1 Space reorder helpers.

import { DEFAULT_ACTIVITY_SECTIONS, STATUS_META, STATUS_ORDER } from "./state.js";

export function splitHighlightSegments(text, query) {
  const str = String(text ?? "");
  const q = String(query ?? "").trim().toLowerCase();
  if (!q) return [{ text: str, match: false }];
  const idx = str.toLowerCase().indexOf(q);
  if (idx < 0) return [{ text: str, match: false }];
  const out = [];
  if (idx > 0) out.push({ text: str.slice(0, idx), match: false });
  out.push({ text: str.slice(idx, idx + q.length), match: true });
  if (idx + q.length < str.length) out.push({ text: str.slice(idx + q.length), match: false });
  return out;
}

export function resolveEffectivePinnedIds(snapshot, state) {
  const seen = new Set();
  const ordered = [];
  const unpinnedSet = new Set(state.unpinnedAgents ?? []);

  // 1. User's explicit manual pinned order first
  for (const id of state.pinnedTabIds ?? []) {
    if (!snapshot.tabsById.has(id) || seen.has(id)) continue;
    seen.add(id);
    ordered.push(id);
  }

  // 2. Tabs pinned from another Herdr client via `terminal.pin` / `herdr.pinned`
  for (const tab of snapshot.tabsById.values()) {
    if (seen.has(tab.id) || !tab.agentPinned) continue;
    const suppressed = tab.agentAddresses.length > 0 && tab.agentAddresses.every((a) => unpinnedSet.has(a));
    if (suppressed) continue;
    seen.add(tab.id);
    ordered.push(tab.id);
  }

  return ordered;
}

function compareText(a, b) {
  return String(a ?? "").localeCompare(String(b ?? ""), undefined, { sensitivity: "base", numeric: true });
}

function numOrNegInf(val) {
  return typeof val === "number" && Number.isFinite(val) ? val : -Infinity;
}

function compareTabTieBreak(a, b) {
  return compareText(a.title, b.title)
    || compareText(a.spaceName, b.spaceName)
    || compareText(a.hostName, b.hostName)
    || compareText(a.id, b.id);
}

export function tabAgeForSort(tab, sortBy = "updated") {
  if (!tab) return "";
  if (sortBy === "created") return tab.createdAge ?? "";
  if (sortBy === "viewed") return tab.viewedAge ?? "";
  return tab.age ?? "";
}

function sortTabList(tabs, sortBy) {
  if (sortBy === "manual") return tabs;
  if (sortBy === "name") {
    return [...tabs].sort(compareTabTieBreak);
  }
  if (sortBy === "created") {
    // Last created: newest real createdAt first; tabs missing created_ms sort deterministically last.
    return [...tabs].sort((a, b) => {
      const ac = numOrNegInf(a.createdAt);
      const bc = numOrNegInf(b.createdAt);
      if (ac !== bc) return bc - ac;
      const au = numOrNegInf(a.updatedAt);
      const bu = numOrNegInf(b.updatedAt);
      if (au !== bu) return bu - au;
      if (a.seq !== b.seq) return b.seq - a.seq;
      return compareTabTieBreak(a, b);
    });
  }
  if (sortBy === "viewed") {
    // Last viewed: most recently focused first; never-viewed tabs sort deterministically last.
    return [...tabs].sort((a, b) => {
      const av = numOrNegInf(a.viewedAt);
      const bv = numOrNegInf(b.viewedAt);
      if (av !== bv) return bv - av;
      const au = numOrNegInf(a.updatedAt);
      const bu = numOrNegInf(b.updatedAt);
      if (au !== bu) return bu - au;
      const ac = numOrNegInf(a.createdAt);
      const bc = numOrNegInf(b.createdAt);
      if (ac !== bc) return bc - ac;
      if (a.seq !== b.seq) return b.seq - a.seq;
      return compareTabTieBreak(a, b);
    });
  }
  // Recent state age: newest first, unknown timestamps last
  return [...tabs].sort((a, b) => {
    const au = numOrNegInf(a.updatedAt);
    const bu = numOrNegInf(b.updatedAt);
    if (au !== bu) return bu - au;
    if (a.seq !== b.seq) return b.seq - a.seq;
    const ac = numOrNegInf(a.createdAt);
    const bc = numOrNegInf(b.createdAt);
    if (ac !== bc) return bc - ac;
    return compareTabTieBreak(a, b);
  });
}

function sortSpaceCardTabs(tabs, sortKind) {
  return [...tabs].sort((a, b) => {
    const rankDiff = (STATUS_META[b.status]?.rank ?? 0) - (STATUS_META[a.status]?.rank ?? 0);
    if (rankDiff !== 0) return rankDiff;
    if (sortKind === "name") {
      return compareTabTieBreak(a, b);
    }
    if (sortKind === "created") {
      const ac = numOrNegInf(a.createdAt);
      const bc = numOrNegInf(b.createdAt);
      if (ac !== bc) return bc - ac;
    } else if (sortKind === "viewed") {
      const av = numOrNegInf(a.viewedAt);
      const bv = numOrNegInf(b.viewedAt);
      if (av !== bv) return bv - av;
    }
    const au = numOrNegInf(a.updatedAt);
    const bu = numOrNegInf(b.updatedAt);
    if (au !== bu) return bu - au;
    if (a.seq !== b.seq) return b.seq - a.seq;
    return compareTabTieBreak(a, b);
  });
}

function sortSpaceGroups(groups, sortKind) {
  if (sortKind === "name") {
    return [...groups].sort((a, b) => compareText(a.space?.name, b.space?.name) || compareText(a.spaceId, b.spaceId));
  }
  return [...groups].sort((a, b) => {
    if (sortKind === "created") {
      const ac = numOrNegInf(a.maxCreatedAt);
      const bc = numOrNegInf(b.maxCreatedAt);
      if (ac !== bc) return bc - ac;
    } else if (sortKind === "viewed") {
      const av = numOrNegInf(a.maxViewedAt);
      const bv = numOrNegInf(b.maxViewedAt);
      if (av !== bv) return bv - av;
    }
    const au = numOrNegInf(a.leadTab?.updatedAt);
    const bu = numOrNegInf(b.leadTab?.updatedAt);
    if (au !== bu) return bu - au;
    if (a.maxSeq !== b.maxSeq) return b.maxSeq - a.maxSeq;
    return compareText(a.space?.name, b.space?.name) || compareText(a.spaceId, b.spaceId);
  });
}

function tabMatchesQuery(tab, query) {
  if (!query) return true;
  const hay = [
    tab.title,
    tab.name,
    tab.spaceName,
    tab.hostName,
    tab.branch ?? "",
    tab.summary ?? "",
    ...tab.panes.flatMap((p) => [p.title, p.name ?? "", p.program?.name ?? "", p.summary ?? ""]),
  ].join(" ").toLowerCase();
  return hay.includes(query);
}

function tabMatches(tab, hostSet, statusSet, query) {
  if (!hostSet.has(tab.hostKey)) return false;
  if (!statusSet.has(tab.status)) return false;
  return tabMatchesQuery(tab, query);
}

export function buildViewModel(snapshot, state, rawQuery = "") {
  const query = String(rawQuery ?? "").trim().toLowerCase();
  const searching = query.length > 0;
  const allHostKeys = snapshot.hosts.map((h) => h.key);
  const hostSet = new Set(state.hostsFilter ?? allHostKeys);
  const statusSet = new Set(state.statusFilter ?? STATUS_ORDER);

  const mode = state.activity ? "activity" : state.groupBy;
  const isActivityMode = mode === "activity" || mode === "status";
  const activityLayout = state.activityLayout === "space" ? "space" : "tab";
  const isActivitySpaceMode = isActivityMode && activityLayout === "space";
  const showPinnedSection = state.showPinnedInActivity !== false;
  const sectionOrder = Array.isArray(state.activitySectionOrder) && state.activitySectionOrder.length
    ? state.activitySectionOrder
    : DEFAULT_ACTIVITY_SECTIONS;

  const nonDefaultFilters = Boolean(
    (state.hostsFilter && state.hostsFilter.length < allHostKeys.length)
    || (state.statusFilter && state.statusFilter.length < STATUS_ORDER.length)
  );
  const filtering = searching || nonDefaultFilters;
  const hasCustomActivityOrder = sectionOrder.some((id, idx) => id !== DEFAULT_ACTIVITY_SECTIONS[idx]);
  const nonDefaultView = nonDefaultFilters || state.groupBy !== "host" || state.sortBy !== "manual"
    || !state.showPinnedInActivity || hasCustomActivityOrder || activityLayout !== "tab";

  // Effective pinned order across all hosts/spaces
  const effectivePinnedIds = resolveEffectivePinnedIds(snapshot, state);
  const allPinnedSet = new Set(effectivePinnedIds);

  const activeTab = snapshot.activeTabId ? snapshot.tabsById.get(snapshot.activeTabId) : null;
  const activeIsLiftedPinned = Boolean(activeTab && showPinnedSection && allPinnedSet.has(activeTab.id));
  const pinnedMatchesFilter = (tab) => (
    hostSet.has(tab.hostKey)
    && tabMatchesQuery(tab, query)
    && (tab.offline ? searching : true)
  );
  const activeMatchesFilter = activeTab
    ? (activeIsLiftedPinned
        ? pinnedMatchesFilter(activeTab)
        : tabMatches(activeTab, hostSet, statusSet, query) && (activeTab.offline ? searching : true))
    : true;
  const outsideFilterTabId = activeTab && !activeMatchesFilter ? activeTab.id : null;

  // When the Pinned checkbox is enabled, pinned tabs appear in Pinned regardless of unchecked
  // status checkboxes (still respecting Host filter & search, and always keeping an active pinned tab visible).
  const pinnedTabs = showPinnedSection
    ? effectivePinnedIds
        .map((id) => snapshot.tabsById.get(id))
        .filter((tab) => tab && (pinnedMatchesFilter(tab) || tab.id === activeTab?.id))
    : [];

  // Matching tabs for status/space sections (lift pinned tabs out only when Pinned section is shown).
  // An active tab outside the filter stays visible inline in its own group/section rather than in a separate box.
  const unpinnedMatching = [];
  for (const tab of snapshot.tabsById.values()) {
    if (showPinnedSection && allPinnedSet.has(tab.id)) continue;
    const isActive = tab.id === activeTab?.id;
    if (!isActive) {
      if (tab.offline && !searching) continue;
      if (tab.settled && tab.status !== "blocked" && tab.status !== "failed" && !searching) continue;
      if (!tabMatches(tab, hostSet, statusSet, query)) continue;
    }
    unpinnedMatching.push(tab);
  }

  // Attention queue (always computed globally across live tabs so Inbox badge stays accurate)
  const attentionTabs = [...snapshot.tabsById.values()]
    .filter((t) => !t.offline && (t.status === "blocked" || t.status === "failed"))
    .sort((a, b) => (
      (STATUS_META[b.status]?.rank ?? 0) - (STATUS_META[a.status]?.rank ?? 0)
      || (b.updatedAt ?? 0) - (a.updatedAt ?? 0)
      || b.seq - a.seq
    ));

  const disconnectedHosts = snapshot.hosts.filter((h) => !h.online && hostSet.has(h.key));

  const activitySections = [];
  const statusSections = [];
  const spaceSections = [];
  const hostSections = [];
  let flatTabs = [];
  const effectiveSortBy = isActivityMode && state.sortBy === "manual" ? "updated" : state.sortBy;

  if (isActivityMode) {
    const sortKind = effectiveSortBy;
    const spaceGroupsByStatus = isActivitySpaceMode ? new Map(STATUS_ORDER.map((st) => [st, []])) : null;
    if (isActivitySpaceMode) {
      const groupedTabs = new Map();
      for (const tab of unpinnedMatching) {
        if (!groupedTabs.has(tab.spaceId)) groupedTabs.set(tab.spaceId, []);
        groupedTabs.get(tab.spaceId).push(tab);
      }
      for (const [spaceId, rawTabs] of groupedTabs) {
        const orderedTabs = sortSpaceCardTabs(rawTabs, sortKind);
        const leadTab = orderedTabs[0];
        if (!leadTab) continue;
        const topStatus = STATUS_META[leadTab.status] ? leadTab.status : "idle";
        const sp = snapshot.spacesById.get(spaceId) ?? {
          id: spaceId,
          name: leadTab.spaceName,
          hostKey: leadTab.hostKey,
          hostName: leadTab.hostName,
          machine: leadTab.machine,
          color: null,
          active: orderedTabs.some((t) => t.active),
          offline: orderedTabs.every((t) => t.offline),
        };
        const host = snapshot.hostsByKey.get(sp.hostKey) ?? {
          key: sp.hostKey,
          name: sp.hostName ?? leadTab.hostName,
          local: !sp.machine,
          online: !sp.offline,
        };
        const maxSeq = orderedTabs.reduce((m, t) => Math.max(m, t.seq ?? 0), 0);
        let maxCreatedAt = null;
        let maxViewedAt = null;
        for (const t of orderedTabs) {
          if (typeof t.createdAt === "number" && (maxCreatedAt === null || t.createdAt > maxCreatedAt)) maxCreatedAt = t.createdAt;
          if (typeof t.viewedAt === "number" && (maxViewedAt === null || t.viewedAt > maxViewedAt)) maxViewedAt = t.viewedAt;
        }
        spaceGroupsByStatus.get(topStatus)?.push({
          key: `act-space:${spaceId}`,
          spaceId,
          space: sp,
          host,
          topStatus,
          leadTab,
          tabs: orderedTabs,
          isCard: orderedTabs.length > 1,
          maxSeq,
          maxCreatedAt,
          maxViewedAt,
        });
      }
    }

    for (const secId of sectionOrder) {
      if (secId === "pinned") {
        if (!showPinnedSection || !pinnedTabs.length) continue;
        activitySections.push({
          id: "pinned",
          kind: "pinned",
          key: "sec:pinned",
          label: "Pinned",
          displayCount: pinnedTabs.length,
          tabs: pinnedTabs,
        });
        continue;
      }
      const meta = STATUS_META[secId];
      if (!meta) continue;
      if (isActivitySpaceMode) {
        const groups = sortSpaceGroups(spaceGroupsByStatus.get(secId) ?? [], sortKind);
        if (!groups.length) continue;
        const items = groups.flatMap((g) => g.tabs);
        const sec = {
          id: secId,
          kind: "status",
          key: `status:${secId}`,
          status: secId,
          label: meta.label,
          displayCount: groups.length,
          spaceGroups: groups,
          tabs: items,
        };
        statusSections.push(sec);
        activitySections.push(sec);
      } else {
        const items = sortTabList(unpinnedMatching.filter((t) => t.status === secId), sortKind);
        if (!items.length) continue;
        const sec = {
          id: secId,
          kind: "status",
          key: `status:${secId}`,
          status: secId,
          label: meta.label,
          displayCount: items.length,
          tabs: items,
        };
        statusSections.push(sec);
        activitySections.push(sec);
      }
    }
  } else if (mode === "none") {
    // Group by None: one flat global timeline across all hosts & spaces.
    flatTabs = sortTabList(unpinnedMatching, state.sortBy);
  } else if (mode === "space") {
    for (const sp of snapshot.spaces) {
      const host = snapshot.hostsByKey.get(sp.hostKey);
      if (!host) continue;
      const holdsActiveUnpinned = Boolean(activeTab && !activeIsLiftedPinned && sp.id === activeTab.spaceId);
      if (!hostSet.has(host.key) && !holdsActiveUnpinned) continue;
      if (!host.online && !searching && !holdsActiveUnpinned) continue;
      const rawTabs = sp.tabIds.map((id) => snapshot.tabsById.get(id)).filter(Boolean);
      const visibleTabs = sortTabList(
        rawTabs.filter((t) => (
          (!showPinnedSection || !allPinnedSet.has(t.id))
          && ((tabMatches(t, hostSet, statusSet, query) && (!t.settled || searching)) || t.id === activeTab?.id)
        )),
        state.sortBy
      );
      if (filtering && !visibleTabs.length) continue;
      spaceSections.push({
        space: sp,
        host,
        tabs: visibleTabs,
        allPinned: showPinnedSection && rawTabs.length > 0 && visibleTabs.length === 0 && rawTabs.every((t) => allPinnedSet.has(t.id)),
      });
    }
  } else {
    // Group by Host -> 1:1 Herdr Spaces -> Tabs
    for (const host of snapshot.hosts) {
      const holdsActiveUnpinnedHost = Boolean(activeTab && !activeIsLiftedPinned && host.key === activeTab.hostKey);
      if (!hostSet.has(host.key) && !holdsActiveUnpinnedHost) continue;
      if (!host.online && !searching && !holdsActiveUnpinnedHost) continue;
      const hostSpaces = [];
      let hostTabMatches = 0;
      for (const sp of snapshot.spaces) {
        if (sp.hostKey !== host.key) continue;
        const rawTabs = sp.tabIds.map((id) => snapshot.tabsById.get(id)).filter(Boolean);
        const visibleTabs = sortTabList(
          rawTabs.filter((t) => (
            (!showPinnedSection || !allPinnedSet.has(t.id))
            && ((tabMatches(t, hostSet, statusSet, query) && (!t.settled || searching)) || t.id === activeTab?.id)
          )),
          state.sortBy
        );
        if (filtering && !visibleTabs.length) continue;
        hostTabMatches += visibleTabs.length;
        hostSpaces.push({
          space: sp,
          host,
          tabs: visibleTabs,
          allPinned: showPinnedSection && rawTabs.length > 0 && visibleTabs.length === 0 && rawTabs.every((t) => allPinnedSet.has(t.id)),
        });
      }
      if (filtering && hostTabMatches === 0) continue;
      hostSections.push({ host, spaces: hostSpaces });
    }
  }

  // Build agent navigation order for Herdr's setAgentOrder() matching visual sidebar order
  const agentNavOrder = [];
  const pushedAddr = new Set();
  const collectAgents = (tab) => {
    for (const addr of tab.agentAddresses ?? []) {
      if (!pushedAddr.has(addr)) {
        pushedAddr.add(addr);
        agentNavOrder.push(addr);
      }
    }
  };
  if (isActivityMode) {
    activitySections.forEach((sec) => sec.tabs.forEach(collectAgents));
  } else {
    pinnedTabs.forEach(collectAgents);
    if (mode === "none") {
      flatTabs.forEach(collectAgents);
    } else if (mode === "space") {
      spaceSections.forEach((sec) => sec.tabs.forEach(collectAgents));
    } else {
      hostSections.forEach((h) => h.spaces.forEach((sec) => sec.tabs.forEach(collectAgents)));
    }
  }

  // Visible live tabs in Activity view order (skipping collapsed sections and offline tabs)
  // for Activity-aware ⇧⌘] / ⇧⌘[ triage navigation, plus visibleNavEntries across all modes
  // for predictable next/previous selection when closing an active tab.
  const collapsedSet = new Set(searching ? [] : (state.collapsed ?? []));
  const activityNavEntries = [];
  const visibleNavEntries = [];
  if (isActivityMode) {
    for (const sec of activitySections) {
      if (collapsedSet.has(sec.key)) continue;
      if (isActivitySpaceMode && sec.spaceGroups) {
        for (const group of sec.spaceGroups) {
          const containsActive = group.tabs.some((t) => t.id === snapshot.activeTabId);
          if (group.isCard && collapsedSet.has(group.key) && !containsActive) continue;
          for (const tab of group.tabs) {
            if (!tab.offline) {
              const entry = { tab, sectionId: sec.id, groupId: group.isCard ? group.key : null };
              activityNavEntries.push(entry);
              visibleNavEntries.push(entry);
            }
          }
        }
      } else {
        for (const tab of sec.tabs) {
          if (!tab.offline) {
            const entry = { tab, sectionId: sec.id, groupId: null };
            activityNavEntries.push(entry);
            visibleNavEntries.push(entry);
          }
        }
      }
    }
  } else {
    if (!collapsedSet.has("sec:pinned")) {
      for (const tab of pinnedTabs) {
        if (!tab.offline) visibleNavEntries.push({ tab, sectionId: "pinned" });
      }
    }
    const pushSpaceTabs = (spSec) => {
      const spKey = `space:${spSec.space.id}`;
      const containsActive = spSec.tabs.some((t) => t.id === snapshot.activeTabId);
      if (collapsedSet.has(spKey) && !containsActive) return;
      for (const tab of spSec.tabs) {
        if (!tab.offline) visibleNavEntries.push({ tab, sectionId: spKey });
      }
    };
    if (mode === "none") {
      for (const tab of flatTabs) {
        if (!tab.offline) visibleNavEntries.push({ tab, sectionId: "flat" });
      }
    } else if (mode === "space") {
      for (const spSec of spaceSections) pushSpaceTabs(spSec);
    } else {
      for (const hSec of hostSections) {
        const hostKey = `host:${hSec.host.key}`;
        const containsActive = hSec.spaces.some((s) => s.tabs.some((t) => t.id === snapshot.activeTabId));
        if (collapsedSet.has(hostKey) && !containsActive) continue;
        for (const spSec of hSec.spaces) pushSpaceTabs(spSec);
      }
    }
  }

  const totalVisibleTabs = isActivityMode
    ? activitySections.reduce((n, s) => n + s.tabs.length, 0)
    : mode === "none"
      ? pinnedTabs.length + flatTabs.length
      : pinnedTabs.length
        + spaceSections.reduce((n, s) => n + s.tabs.length, 0)
        + hostSections.reduce((n, h) => n + h.spaces.reduce((m, s) => m + s.tabs.length, 0), 0);

  const spaceTabIdsBySpaceId = new Map(
    (snapshot.spaces ?? []).map((sp) => [sp.id, [...(sp.tabIds ?? [])]])
  );
  const tabSpaceIdByTabId = new Map();
  const liveTabIds = new Set();
  for (const tab of snapshot.tabsById?.values() ?? []) {
    if (tab.spaceId) tabSpaceIdByTabId.set(tab.id, tab.spaceId);
    if (!tab.offline) liveTabIds.add(tab.id);
  }

  return {
    mode,
    effectiveSortBy,
    activityLayout,
    isActivitySpaceMode,
    detailed: Boolean(state.activity),
    query,
    searching,
    nonDefaultFilters,
    nonDefaultView,
    effectivePinnedIds,
    pinnedTabs,
    flatTabs,
    activitySections,
    activityNavEntries,
    visibleNavEntries,
    statusSections,
    spaceSections,
    hostSections,
    disconnectedHosts,
    outsideFilterTabId,
    attentionTabs,
    agentNavOrder,
    totalVisibleTabs,
    spaceTabIdsBySpaceId,
    tabSpaceIdByTabId,
    liveTabIds,
  };
}

// Tracks the active tab's visible neighbors in Activity view. If the active tab moves to a
// different section while remaining focused (e.g. Done/Needs you -> Working after replying),
// the previous neighbors stay anchored so ⇧⌘] advances to the next item in the section being triaged.
export function updateActivityNavAnchor(prevAnchor, entries, activeTabId) {
  if (!entries || !entries.length || !activeTabId) return null;
  const idx = entries.findIndex((e) => e.tab.id === activeTabId);
  if (prevAnchor && prevAnchor.tabId === activeTabId) {
    if (idx < 0 || entries[idx].sectionId !== prevAnchor.sectionId) {
      return prevAnchor;
    }
  }
  if (idx < 0) return null;
  return {
    tabId: activeTabId,
    sectionId: entries[idx].sectionId,
    beforeIds: entries.slice(0, idx).map((e) => e.tab.id).reverse(),
    afterIds: entries.slice(idx + 1).map((e) => e.tab.id),
  };
}

export function stepVisibleTab(entries, activeTabId, dir = 1) {
  if (!entries || !entries.length) return null;
  const idx = entries.findIndex((e) => e.tab.id === activeTabId);
  if (idx < 0) return dir >= 0 ? entries[0].tab : entries[entries.length - 1].tab;
  if (entries.length <= 1) return null;
  const nextIdx = (idx + (dir >= 0 ? 1 : -1) + entries.length) % entries.length;
  return entries[nextIdx].tab;
}

export function stepActivityTab(entries, activeTabId, anchor, dir = 1) {
  if (!entries || !entries.length) return null;
  const byId = new Map(entries.map((e) => [e.tab.id, e]));
  const current = activeTabId ? byId.get(activeTabId) ?? null : null;
  const movedSections = Boolean(anchor && anchor.tabId === activeTabId && (!current || current.sectionId !== anchor.sectionId));

  if (movedSections) {
    const candidates = dir >= 0 ? (anchor.afterIds ?? []) : (anchor.beforeIds ?? []);
    // Prefer candidates that still remain in the triaged section (important in By Space when a whole Space moves sections)
    for (const id of candidates) {
      if (id !== activeTabId && byId.get(id)?.sectionId === anchor.sectionId) return byId.get(id).tab;
    }
    for (const id of candidates) {
      if (id !== activeTabId && byId.has(id)) return byId.get(id).tab;
    }
    const others = entries.filter((e) => e.tab.id !== activeTabId);
    if (!others.length) return null;
    return dir >= 0 ? others[0].tab : others[others.length - 1].tab;
  }

  const idx = entries.findIndex((e) => e.tab.id === activeTabId);
  if (idx < 0) return dir >= 0 ? entries[0].tab : entries[entries.length - 1].tab;
  if (entries.length <= 1) return null;
  const nextIdx = (idx + (dir >= 0 ? 1 : -1) + entries.length) % entries.length;
  return entries[nextIdx].tab;
}

// Computes ordered fallback tab IDs to select when closing `tabId` while active:
// 1) Same Space first in strip-adjacent order (right neighbor(s), then left neighbor(s)) — universal across all views/filters/pins,
// 2) Only after all live same-Space siblings are exhausted: next/prev in active sidebar section (or Activity triage anchor),
// 3) Remaining visible sidebar entries.
export function closeFallbackTabIds(vm, tabId, anchor = null, snapshot = null, excludeIds = null) {
  if (!vm || !tabId) return [];
  const isActivity = vm.mode === "activity" || vm.mode === "status";
  const entries = isActivity
    ? (vm.activityNavEntries ?? vm.visibleNavEntries ?? [])
    : (vm.visibleNavEntries ?? []);

  const byId = new Map(entries.map((e) => [e.tab.id, e]));
  const current = byId.get(tabId) ?? null;
  const out = [];
  const seen = new Set([tabId]);
  if (excludeIds) {
    for (const id of excludeIds) {
      if (id) seen.add(id);
    }
  }

  const isLive = (id) => {
    if (snapshot?.tabsById) {
      const tb = snapshot.tabsById.get(id);
      return Boolean(tb && !tb.offline);
    }
    if (vm.liveTabIds instanceof Set) {
      return vm.liveTabIds.has(id);
    }
    const entry = byId.get(id);
    return Boolean(entry && !entry.tab?.offline);
  };

  const pushSpaceSibling = (id) => {
    if (!id || seen.has(id) || !isLive(id)) return;
    seen.add(id);
    out.push(id);
  };

  const pushNav = (id) => {
    if (!id || seen.has(id) || !byId.has(id) || !isLive(id)) return;
    seen.add(id);
    out.push(id);
  };

  // Phase 1: Stay in the closing tab's Space whenever any live sibling remains in `space.tabIds`.
  const spaceId = snapshot?.tabsById?.get(tabId)?.spaceId
    ?? vm.tabSpaceIdByTabId?.get(tabId)
    ?? current?.tab?.spaceId
    ?? null;
  const spaceTabIds = spaceId
    ? (snapshot?.spacesById?.get(spaceId)?.tabIds ?? vm.spaceTabIdsBySpaceId?.get(spaceId) ?? null)
    : null;
  if (Array.isArray(spaceTabIds) && spaceTabIds.length > 1) {
    const sIdx = spaceTabIds.indexOf(tabId);
    if (sIdx >= 0) {
      for (let i = sIdx + 1; i < spaceTabIds.length; i++) pushSpaceSibling(spaceTabIds[i]);
      for (let i = sIdx - 1; i >= 0; i--) pushSpaceSibling(spaceTabIds[i]);
    }
  }

  if (!entries.length) return out;

  // Phase 2: Cross-Space fallback (only reached when closing the last live tab in the Space).
  if (isActivity && anchor && anchor.tabId === tabId && (!current || current.sectionId !== anchor.sectionId)) {
    for (const id of anchor.afterIds ?? []) pushNav(id);
    for (const id of anchor.beforeIds ?? []) pushNav(id);
    for (const e of entries) pushNav(e.tab.id);
    return out;
  }

  const idx = entries.findIndex((e) => e.tab.id === tabId);
  if (idx < 0) {
    for (const e of entries) pushNav(e.tab.id);
    return out;
  }

  const groupId = entries[idx].groupId ?? null;
  if (groupId) {
    for (let i = idx + 1; i < entries.length && entries[i].groupId === groupId; i++) pushNav(entries[i].tab.id);
    for (let i = idx - 1; i >= 0 && entries[i].groupId === groupId; i--) pushNav(entries[i].tab.id);
  }
  const secId = entries[idx].sectionId;
  for (let i = idx + 1; i < entries.length && entries[i].sectionId === secId; i++) pushNav(entries[i].tab.id);
  for (let i = idx - 1; i >= 0 && entries[i].sectionId === secId; i--) pushNav(entries[i].tab.id);
  for (let i = idx + 1; i < entries.length; i++) pushNav(entries[i].tab.id);
  for (let i = idx - 1; i >= 0; i--) pushNav(entries[i].tab.id);
  return out;
}

export function nextTabAfterClose(vm, snapshot, closingTabId, anchor = null, excludeIds = null) {
  if (!vm || !snapshot || !closingTabId) return null;
  if (snapshot.activeTabId !== closingTabId) return null;
  const fallbackIds = closeFallbackTabIds(vm, closingTabId, anchor, snapshot, excludeIds);
  for (const id of fallbackIds) {
    const tab = snapshot.tabsById.get(id);
    if (tab && !tab.offline) return tab;
  }
  return null;
}

export function nextAttentionTab(attentionTabs, activeTabId, dir = 1) {
  if (!attentionTabs || !attentionTabs.length) return null;
  const idx = attentionTabs.findIndex((t) => t.id === activeTabId);
  if (idx < 0) return dir >= 0 ? attentionTabs[0] : attentionTabs[attentionTabs.length - 1];
  const nextIdx = (idx + (dir >= 0 ? 1 : -1) + attentionTabs.length) % attentionTabs.length;
  return attentionTabs[nextIdx];
}

// Returns the collapsed-state keys (host/space/section) that hold `tabId` in the current view
// so selecting a tab from the tab bar, Cmd-P picker, or shortcuts can auto-expand its group.
export function activeTabRevealKeys(vm, tabId) {
  if (!vm || !tabId) return [];
  if (vm.mode === "activity" || vm.mode === "status") {
    const sec = (vm.activitySections ?? []).find((s) => s.tabs.some((tb) => tb.id === tabId));
    if (!sec) return [];
    if (vm.isActivitySpaceMode && Array.isArray(sec.spaceGroups)) {
      const group = sec.spaceGroups.find((g) => g.tabs.some((tb) => tb.id === tabId));
      if (group?.isCard) return [sec.key, group.key];
    }
    return [sec.key];
  }
  if ((vm.pinnedTabs ?? []).some((tb) => tb.id === tabId)) {
    return ["sec:pinned"];
  }
  if (vm.mode === "none") {
    return [];
  }
  if (vm.mode === "space") {
    const spSec = (vm.spaceSections ?? []).find((s) => s.tabs.some((tb) => tb.id === tabId));
    return spSec ? [`space:${spSec.space.id}`] : [];
  }
  for (const hSec of vm.hostSections ?? []) {
    const spSec = hSec.spaces.find((s) => s.tabs.some((tb) => tb.id === tabId));
    if (spSec) return [`host:${hSec.host.key}`, `space:${spSec.space.id}`];
  }
  return [];
}

// Strict 1:1 Herdr Space rule: tab.move only reorders within its own space.
// Returns 1-based target index for `run("tab.move", { id: sourceTabId, index })`, or null if invalid.
export function computeTabMoveIndex(snapshot, sourceTabId, targetTabId, after = false) {
  if (!sourceTabId || !targetTabId || sourceTabId === targetTabId) return null;
  const src = snapshot.tabsById.get(sourceTabId);
  const dst = snapshot.tabsById.get(targetTabId);
  if (!src || !dst || src.spaceId !== dst.spaceId) return null;
  const sp = snapshot.spacesById.get(src.spaceId);
  if (!sp) return null;
  const remaining = sp.tabIds.filter((id) => id !== sourceTabId);
  let pos = remaining.indexOf(targetTabId);
  if (pos < 0) return null;
  if (after) pos += 1;
  return pos + 1;
}

// Strict same-host Space rule: space.move reorders a space within its own host.
// Returns 1-based global index in `rawSpaces` for `run("space.move", { id, index })`, or null if invalid.
export function computeSpaceMoveIndex(rawSpaces, sourceSpaceId, targetSpaceId, after = false) {
  if (!sourceSpaceId || !targetSpaceId || sourceSpaceId === targetSpaceId) return null;
  const src = rawSpaces.find((s) => s.id === sourceSpaceId);
  const dst = rawSpaces.find((s) => s.id === targetSpaceId);
  if (!src || !dst) return null;
  if ((src.machine ?? null) !== (dst.machine ?? null)) return null;
  const remaining = rawSpaces.filter((s) => s.id !== sourceSpaceId);
  let pos = remaining.findIndex((s) => s.id === targetSpaceId);
  if (pos < 0) return null;
  if (after) pos += 1;
  return pos + 1;
}

// Single fixed trailing slot in the top tab bar: status occupies the close-button slot
// and swaps in-place to the close button on hover so tab widths never shift.
export function resolveTabTrailingSlot({ active = false, hovered = false, status = null, squeeze = false } = {}) {
  if (squeeze) return "none";
  if (hovered) return "close";
  if (status === "working") return "spinner";
  if (status === "blocked" || status === "failed" || status === "done") return "dot";
  if (active) return "close";
  return "spacer";
}

// Rex-matched subtitle for rows stacked inside an Activity By Space container card.
// Suppresses status text when an inset callout already displays "Waiting for input" or "Failed".
export function formatSpaceCardSubline(tab, hasCallout = false) {
  if (!tab) return "";
  if (hasCallout) {
    return tab.branch || tab.displayPath || "";
  }
  if (tab.status === "working") return "Working";
  if (tab.status === "done") return "Done";
  if (tab.status === "idle") return "Idle";
  if (tab.status === "blocked") return "Waiting for input";
  if (tab.status === "failed") return "Failed";
  return tab.branch || tab.displayPath || "";
}
