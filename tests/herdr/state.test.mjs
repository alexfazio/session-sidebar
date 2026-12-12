import test from "node:test";
import assert from "node:assert/strict";

import {
  DEFAULT_STATE,
  DEFAULT_ACTIVITY_SECTIONS,
  STATUS_ORDER,
  normalizeState,
  toggleHostFilter,
  setHostPreset,
  toggleStatusFilter,
  setStatusPreset,
  togglePinnedInActivity,
  reorderActivitySections,
  setGroupingMode,
  toggleActivityMode,
  togglePinInState,
  reorderPinnedIds,
  markTabSeenInState,
  isTabMarkedSeen,
  toggleCollapseKey,
  setCollapseKey,
  createRevealState,
  advanceRevealState,
  clearEphemeralKeys,
  effectiveCollapsedKeys,
  toggleCollapseAllSpaces,
  collapseOtherSpaces,
  pushClosedTab,
  popClosedTab,
  toggleTopbarItem,
} from "../../herdr/mods/session-sidebar/lib/state.js";

test("setGroupingMode and toggleActivityMode unify Group by: Status with Activity Eye", () => {
  let s = normalizeState(null);
  assert.equal(s.groupBy, "host");
  assert.equal(s.activity, false);

  // Choosing Group by: Space updates non-activity grouping and keeps activity off
  s = setGroupingMode(s, "space");
  assert.equal(s.groupBy, "space");
  assert.equal(s.activity, false);

  // Choosing Group by: Status enables Activity view while remembering groupBy ("space")
  s = setGroupingMode(s, "status");
  assert.equal(s.groupBy, "space");
  assert.equal(s.activity, true);

  // Clicking the Activity Eye turns Activity off and returns directly to remembered "space" view
  s = toggleActivityMode(s);
  assert.equal(s.activity, false);
  assert.equal(s.groupBy, "space");

  // Legacy persisted state with groupBy: "status" migrates cleanly to activity: true + groupBy: "host"
  const migrated = normalizeState({ groupBy: "status", activity: false });
  assert.equal(migrated.groupBy, "host");
  assert.equal(migrated.activity, true);
});

test("normalizeState fills defaults and drops malformed values", () => {
  const s = normalizeState({
    groupBy: "bogus",
    sortBy: "name",
    activity: 1,
    hostsFilter: ["local", 42],
    statusFilter: ["blocked", "bogus"],
    pinnedTabIds: ["t1", "t1", "", "t2"],
    collapsed: ["space:s1", "space:s1"],
  });

  assert.equal(s.groupBy, DEFAULT_STATE.groupBy);
  assert.equal(s.sortBy, "name");
  assert.equal(s.activity, true);
  assert.equal(s.showFilterBtn, true);
  assert.equal(s.showActivityBtn, true);
  assert.equal(s.showInboxBtn, false);
  assert.deepEqual(s.hostsFilter, ["local"]);
  assert.deepEqual(s.statusFilter, ["blocked"]);
  assert.deepEqual(s.pinnedTabIds, ["t1", "t2"]);
  assert.deepEqual(s.collapsed, ["space:s1"]);
});

test("toggleTopbarItem toggles toolbar visibility flags with Inbox off by default", () => {
  let s = normalizeState(null);
  assert.equal(s.showFilterBtn, true);
  assert.equal(s.showActivityBtn, true);
  assert.equal(s.showInboxBtn, false);

  s = toggleTopbarItem(s, "showInboxBtn");
  assert.equal(s.showInboxBtn, true);

  s = toggleTopbarItem(s, "showFilterBtn");
  assert.equal(s.showFilterBtn, false);

  // Unknown key is a safe no-op
  const same = toggleTopbarItem(s, "unknownKey");
  assert.deepEqual(same, s);
});

test("host and status filters enforce at-least-one selected invariant", () => {
  const allHosts = ["local", "hetzner-devbox", "mbp"];
  let s = normalizeState(null);

  // null hostsFilter means all hosts active; toggling one off produces explicit subset
  s = toggleHostFilter(s, "mbp", allHosts);
  assert.deepEqual(s.hostsFilter, ["local", "hetzner-devbox"]);

  // Toggle down to one host
  s = toggleHostFilter(s, "hetzner-devbox", allHosts);
  assert.deepEqual(s.hostsFilter, ["local"]);

  // Trying to uncheck the last remaining host keeps it checked
  s = toggleHostFilter(s, "local", allHosts);
  assert.deepEqual(s.hostsFilter, ["local"]);

  // Preset "online" filters to online machine keys; "all" resets to null
  s = setHostPreset(s, "online", [
    { key: "local", online: true },
    { key: "hetzner-devbox", online: true },
    { key: "gpu-box-02", online: false },
  ]);
  assert.deepEqual(s.hostsFilter, ["local", "hetzner-devbox"]);
  s = setHostPreset(s, "all", []);
  assert.equal(s.hostsFilter, null);

  // Status filter
  s = toggleStatusFilter(s, "working");
  s = toggleStatusFilter(s, "idle");
  assert.deepEqual(s.statusFilter, ["blocked", "failed", "done"]);
  s = toggleStatusFilter(s, "done");
  s = toggleStatusFilter(s, "failed");
  assert.deepEqual(s.statusFilter, ["blocked"]);
  // Cannot deselect last status
  s = toggleStatusFilter(s, "blocked");
  assert.deepEqual(s.statusFilter, ["blocked"]);
  // Hiding Pinned in Activity view and resetting via "all" restores both statuses and Pinned
  s = togglePinnedInActivity(s);
  assert.equal(s.showPinnedInActivity, false);
  s = setStatusPreset(s, "all");
  assert.equal(s.statusFilter, null);
  assert.equal(s.showPinnedInActivity, true);
  assert.equal(STATUS_ORDER.length, 5);
});

test("activity section visibility and drag reorder normalize and persist cleanly", () => {
  let s = normalizeState({
    showPinnedInActivity: false,
    activitySectionOrder: ["blocked", "bogus", "blocked", "pinned"],
  });
  assert.equal(s.showPinnedInActivity, false);
  assert.deepEqual(s.activitySectionOrder, ["blocked", "pinned", "failed", "working", "done", "idle"]);

  // Drag pinned to the end (after idle)
  s = reorderActivitySections(s, "pinned", "idle", true);
  assert.deepEqual(s.activitySectionOrder, ["blocked", "failed", "working", "done", "idle", "pinned"]);

  // Drag working above blocked
  s = reorderActivitySections(s, "working", "blocked", false);
  assert.deepEqual(s.activitySectionOrder, ["working", "blocked", "failed", "done", "idle", "pinned"]);

  // Unknown section ID or self-drop is a safe no-op
  assert.deepEqual(reorderActivitySections(s, "bogus", "blocked", false), s);
  assert.deepEqual(reorderActivitySections(s, "blocked", "blocked", true), s);

  // Default order starts with pinned followed by STATUS_ORDER
  assert.deepEqual(DEFAULT_ACTIVITY_SECTIONS, ["pinned", ...STATUS_ORDER]);
  assert.deepEqual(normalizeState(null).activitySectionOrder, DEFAULT_ACTIVITY_SECTIONS);
  assert.equal(normalizeState(null).showPinnedInActivity, true);
});

test("pinning, unpinning, and manual pinned reordering preserve order", () => {
  let s = normalizeState(null);
  s = togglePinInState(s, "t1");
  assert.deepEqual(s.pinnedTabIds, ["t1"]);
  s = togglePinInState(s, "t2");
  assert.deepEqual(s.pinnedTabIds, ["t2", "t1"]);
  s = togglePinInState(s, "t3");
  assert.deepEqual(s.pinnedTabIds, ["t3", "t2", "t1"]);

  // Reorder t1 before t3 -> ["t1", "t3", "t2"]
  s = reorderPinnedIds(s, ["t3", "t2", "t1"], "t1", "t3", false);
  assert.deepEqual(s.pinnedTabIds, ["t1", "t3", "t2"]);

  // Reorder t1 after t2 -> ["t3", "t2", "t1"]
  s = reorderPinnedIds(s, s.pinnedTabIds, "t1", "t2", true);
  assert.deepEqual(s.pinnedTabIds, ["t3", "t2", "t1"]);

  // Unpin t2
  s = togglePinInState(s, "t2");
  assert.deepEqual(s.pinnedTabIds, ["t3", "t1"]);

  // Unpin an agent tab that was pinned externally (passed via effectivePinnedIds)
  s = togglePinInState(s, "t-remote", ["t3", "t1", "t-remote"]);
  assert.deepEqual(s.pinnedTabIds, ["t3", "t1"]);

  // Pinning a tab auto-expands a collapsed Pinned section without expanding unrelated groups
  s = toggleCollapseKey(s, "sec:pinned");
  s = toggleCollapseKey(s, "space:s1");
  assert.deepEqual(s.collapsed.sort(), ["sec:pinned", "space:s1"]);
  s = togglePinInState(s, "t4");
  assert.deepEqual(s.pinnedTabIds, ["t4", "t3", "t1"]);
  assert.deepEqual(s.collapsed, ["space:s1"]);
});

test("markTabSeenInState suppresses done/failed until a newer timestamp arrives", () => {
  let s = normalizeState(null);
  assert.equal(isTabMarkedSeen(s, "t1", "done", 1000), false);

  s = markTabSeenInState(s, "t1", "done", 1000);
  assert.equal(isTabMarkedSeen(s, "t1", "done", 1000), true);
  // Newer transition invalidates seen marker
  assert.equal(isTabMarkedSeen(s, "t1", "done", 1500), false);
  // Different status invalidates seen marker
  assert.equal(isTabMarkedSeen(s, "t1", "failed", 1000), false);
  // Blocked is never suppressed by mark-seen
  assert.equal(isTabMarkedSeen(s, "t1", "blocked", 1000), false);
});

test("collapse helpers and closed-tab stack behave predictably", () => {
  let s = normalizeState(null);
  s = toggleCollapseKey(s, "space:s1");
  assert.deepEqual(s.collapsed, ["space:s1"]);

  s = toggleCollapseAllSpaces(s, ["s1", "s2", "s3"]);
  assert.deepEqual(s.collapsed.sort(), ["space:s1", "space:s2", "space:s3"]);

  // When all are collapsed, toggling expands all
  s = toggleCollapseAllSpaces(s, ["s1", "s2", "s3"]);
  assert.deepEqual(s.collapsed, []);

  // Collapse others keeps target open
  s = collapseOtherSpaces(s, "s2", ["s1", "s2", "s3"]);
  assert.deepEqual(s.collapsed.sort(), ["space:s1", "space:s3"]);

  // setCollapseKey explicitly sets/clears a key and returns the same reference when unchanged
  assert.strictEqual(setCollapseKey(s, "space:s1", true), s);
  const uncollapsed = setCollapseKey(s, "space:s1", false);
  assert.deepEqual(uncollapsed.collapsed, ["space:s3"]);
  assert.strictEqual(setCollapseKey(uncollapsed, "space:s1", false), uncollapsed);
  const recollapsed = setCollapseKey(uncollapsed, "host:mbp", true);
  assert.deepEqual(recollapsed.collapsed.sort(), ["host:mbp", "space:s3"]);

  // Closed-tab stack LIFO capped cleanly
  s = pushClosedTab(s, { spaceId: "s1", name: "CICD-623", folder: "/tmp/a" });
  s = pushClosedTab(s, { spaceId: "s2", name: "DEV-1435", folder: "/tmp/b" });
  const popped1 = popClosedTab(s);
  assert.equal(popped1.entry.name, "DEV-1435");
  const popped2 = popClosedTab(popped1.state);
  assert.equal(popped2.entry.name, "CICD-623");
  const popped3 = popClosedTab(popped2.state);
  assert.equal(popped3.entry, null);
});

test("advanceRevealState preserves persisted collapses across startup, mode switches, rail toggles, and tab navigation", () => {
  const persisted = ["status:idle", "sec:pinned", "space:sp-obsidian", "host:mbp"];

  // 1. Startup / mod reload never overrides persisted collapses, even across 2-frame activeTab hydration
  let r = createRevealState();
  let step = advanceRevealState(r, {
    mode: "activity",
    activeTabId: null,
    revealSeq: 0,
    searching: false,
    ancestorKeys: [],
    persistedCollapsed: persisted,
  });
  r = step.next;
  assert.deepEqual(r.ephemeralExpandedKeys, []);
  assert.equal(step.shouldScroll, false);

  step = advanceRevealState(r, {
    mode: "activity",
    activeTabId: "t-idle-1",
    revealSeq: 0,
    searching: false,
    ancestorKeys: ["status:idle"],
    persistedCollapsed: persisted,
  });
  r = step.next;
  assert.deepEqual(r.ephemeralExpandedKeys, []);
  assert.equal(step.shouldScroll, true);
  assert.deepEqual(effectiveCollapsedKeys(persisted, r.ephemeralExpandedKeys), persisted);

  // 2. Switching Activity -> Host -> Activity or folding/unfolding rail never expands collapsed sections
  step = advanceRevealState(r, {
    mode: "host",
    activeTabId: "t-idle-1",
    revealSeq: 0,
    searching: false,
    ancestorKeys: ["host:mbp", "space:sp-obsidian"],
    persistedCollapsed: persisted,
  });
  r = step.next;
  assert.deepEqual(r.ephemeralExpandedKeys, []);
  assert.equal(step.shouldScroll, true);

  step = advanceRevealState(r, {
    mode: "rail",
    activeTabId: "t-idle-1",
    revealSeq: 0,
    searching: false,
    ancestorKeys: [],
    persistedCollapsed: persisted,
  });
  r = step.next;
  assert.deepEqual(r.ephemeralExpandedKeys, []);

  step = advanceRevealState(r, {
    mode: "activity",
    activeTabId: "t-idle-1",
    revealSeq: 0,
    searching: false,
    ancestorKeys: ["status:idle"],
    persistedCollapsed: persisted,
  });
  r = step.next;
  assert.deepEqual(r.ephemeralExpandedKeys, []);

  // 3. Explicit tab navigation into a collapsed group temporarily peeks ONLY its ancestors without mutating persisted
  step = advanceRevealState(r, {
    mode: "activity",
    activeTabId: "t-idle-2",
    revealSeq: 1,
    searching: false,
    ancestorKeys: ["status:idle"],
    persistedCollapsed: persisted,
  });
  r = step.next;
  assert.deepEqual(r.ephemeralExpandedKeys, ["status:idle"]);
  assert.equal(step.shouldScroll, true);
  assert.equal(effectiveCollapsedKeys(persisted, r.ephemeralExpandedKeys).includes("status:idle"), false);
  assert.equal(persisted.includes("status:idle"), true);

  // 4. Passive status change moving the active tab out of the peeked section immediately re-collapses it
  step = advanceRevealState(r, {
    mode: "activity",
    activeTabId: "t-idle-2",
    revealSeq: 1,
    searching: false,
    ancestorKeys: ["status:working"],
    persistedCollapsed: persisted,
  });
  r = step.next;
  assert.deepEqual(r.ephemeralExpandedKeys, []);
  assert.equal(step.shouldScroll, false);

  // 5. Navigating back into collapsed Pinned peeks sec:pinned; switching views clears the temporary peek
  step = advanceRevealState(r, {
    mode: "activity",
    activeTabId: "t-pin-1",
    revealSeq: 2,
    searching: false,
    ancestorKeys: ["sec:pinned"],
    persistedCollapsed: persisted,
  });
  r = step.next;
  assert.deepEqual(r.ephemeralExpandedKeys, ["sec:pinned"]);

  step = advanceRevealState(r, {
    mode: "host",
    activeTabId: "t-pin-1",
    revealSeq: 2,
    searching: false,
    ancestorKeys: ["sec:pinned"],
    persistedCollapsed: persisted,
  });
  r = step.next;
  assert.deepEqual(r.ephemeralExpandedKeys, []);
  assert.equal(effectiveCollapsedKeys(persisted, r.ephemeralExpandedKeys).includes("sec:pinned"), true);

  // 6. Explicit click on a peeked header collapses it immediately on first click via clearEphemeralKeys + setCollapseKey
  step = advanceRevealState(r, {
    mode: "host",
    activeTabId: "t-obs-1",
    revealSeq: 3,
    searching: false,
    ancestorKeys: ["host:mbp", "space:sp-obsidian"],
    persistedCollapsed: persisted,
  });
  r = step.next;
  assert.deepEqual(r.ephemeralExpandedKeys, ["host:mbp", "space:sp-obsidian"]);

  r = clearEphemeralKeys(r, ["space:sp-obsidian"]);
  assert.deepEqual(r.ephemeralExpandedKeys, ["host:mbp"]);
  const stillPersisted = setCollapseKey(normalizeState({ collapsed: persisted }), "space:sp-obsidian", true);
  assert.equal(effectiveCollapsedKeys(stillPersisted.collapsed, r.ephemeralExpandedKeys).includes("space:sp-obsidian"), true);

  // clearEphemeralKeys with no keys clears all temporary peeks (Collapse all / Collapse other spaces)
  r = clearEphemeralKeys(r);
  assert.deepEqual(r.ephemeralExpandedKeys, []);
});
