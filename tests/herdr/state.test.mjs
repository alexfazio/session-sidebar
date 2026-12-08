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
  expandCollapsedKeys,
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

  // expandCollapsedKeys removes only the requested keys and returns the same reference when unchanged
  const expanded = expandCollapsedKeys(s, ["space:s1", "host:mbp"]);
  assert.deepEqual(expanded.collapsed, ["space:s3"]);
  assert.strictEqual(expandCollapsedKeys(expanded, ["space:s1"]), expanded);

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
