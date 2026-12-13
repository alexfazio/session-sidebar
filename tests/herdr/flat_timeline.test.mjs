import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { buildSnapshot, updateHostCache } from "../../herdr/mods/session-sidebar/lib/model.js";
import { buildPickerRows } from "../../herdr/mods/session-sidebar/lib/picker_model.js";
import {
  GROUP_MODES,
  SORT_MODES,
  SORT_SHORT_LABELS,
  normalizeState,
  recordTabViewed,
  setGroupingMode,
  toggleActivityMode,
} from "../../herdr/mods/session-sidebar/lib/state.js";
import {
  activeTabRevealKeys,
  buildViewModel,
  closeFallbackTabIds,
  nextTabAfterClose,
  stepVisibleTab,
  tabAgeForSort,
} from "../../herdr/mods/session-sidebar/lib/view_model.js";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");

function makeTimelineFixture(stateOverrides = {}) {
  const now = 1_797_070_000_000;
  // Deliberately make createdAt, updatedAt, viewedAt, and alphabetical title produce 4 DIFFERENT orders!
  //   t-newest-created: created 2m ago (newest), updated 40m ago, viewed NEVER,      title "zeta" (local/sp-a)
  //   t-recent-state:   created 3d ago,          updated 1m ago (newest), viewed 20m ago, title "delta" (mbp/sp-b)
  //   t-last-viewed:    created 1d ago,          updated 10m ago, viewed 30s ago (newest), title "alpha" (hetzner-devbox/sp-c)
  //   t-no-created:     mod pane (NO created_ms), updated 5m ago, viewed 5m ago,     title "beta" (local/sp-a)
  //   t-multi-pane:     2 panes (created 5h & 1h -> tab created 5h ago), updated 15m ago, viewed 2h ago, title "gamma" (mbp/sp-b)
  const rawSpaces = [
    {
      id: "sp-a", index: 1, name: "alpha-space", named: true, folder: "~/alpha", machine: null, branch: "main", active: true, status: "working",
      tabs: [
        { id: "t-newest-created", index: 1, name: "zeta", named: true, active: false, status: "idle", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 40 * 60_000, working_since: null },
        { id: "t-no-created", index: 2, name: "beta", named: true, active: true, status: "working", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 5 * 60_000, working_since: now - 5 * 60_000 },
      ],
    },
    {
      id: "sp-b", index: 2, name: "mbp-space", named: true, folder: "~/mbp", machine: "mbp", branch: "feat", active: false, status: "blocked",
      tabs: [
        { id: "t-recent-state", index: 1, name: "delta", named: true, active: true, status: "blocked", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 60_000, working_since: null },
        { id: "t-multi-pane", index: 2, name: "gamma", named: true, active: false, status: "done", panes: 2, zoomed: false, settled: false, settled_at: null, changed_at: now - 15 * 60_000, working_since: null },
      ],
    },
    {
      id: "sp-c", index: 3, name: "hetzner-space", named: true, folder: "~/hetzner", machine: "hetzner-devbox", branch: "dev", active: false, status: "idle",
      tabs: [
        { id: "t-last-viewed", index: 1, name: "alpha", named: true, active: true, status: "idle", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 10 * 60_000, working_since: null },
      ],
    },
  ];
  const progAgy = { key: "antigravity", name: "Antigravity", icon: "icons/antigravity.svg", tint: false, agent: true, shell: false };
  const progShell = { key: "shell", name: "zsh", icon: "icons/shell.svg", tint: true, agent: false, shell: true };
  const rawPanes = [
    { pane: "p1", terminal: "term-new", tab: "t-newest-created", title: "zeta", name: null, cwd: "~/alpha", branch: "main", status: "idle", app: "antigravity", program: progAgy, focused: false, zoomed: false },
    { pane: "p2", terminal: null, mod: "browser-pane", tab: "t-no-created", title: "beta", name: null, cwd: "~/alpha", branch: "main", status: "working", app: null, program: progShell, focused: true, zoomed: false },
    { pane: "p3", terminal: "mbp/term-recent", tab: "t-recent-state", title: "delta", name: null, cwd: "~/mbp", branch: "feat", status: "blocked", app: "antigravity", program: progAgy, focused: false, zoomed: false },
    { pane: "p4a", terminal: "mbp/term-mp-old", tab: "t-multi-pane", title: "gamma", name: null, cwd: "~/mbp", branch: "feat", status: "done", app: "antigravity", program: progAgy, focused: false, zoomed: false },
    { pane: "p4b", terminal: "mbp/term-mp-new", tab: "t-multi-pane", title: "split", name: null, cwd: "~/mbp", branch: "feat", status: "idle", app: null, program: progShell, focused: false, zoomed: false },
    { pane: "p5", terminal: "hetzner-devbox/term-viewed", tab: "t-last-viewed", title: "alpha", name: null, cwd: "~/hetzner", branch: "dev", status: "idle", app: "antigravity", program: progAgy, focused: false, zoomed: false },
  ];
  const rawAgents = [
    { address: "term-new", pane: "p1", space: "sp-a", space_name: "alpha-space", tab: "t-newest-created", tab_index: 1, tab_name: "zeta", status: "idle", since: now - 40 * 60_000, app: "antigravity", program: progAgy, title: "zeta", pane_name: null, seq: 1, pinned: false, focused: false },
    { address: "mbp/term-recent", pane: "p3", space: "sp-b", space_name: "mbp-space", tab: "t-recent-state", tab_index: 1, tab_name: "delta", status: "blocked", since: now - 60_000, app: "antigravity", program: progAgy, title: "delta", pane_name: null, seq: 5, pinned: false, focused: false },
    { address: "mbp/term-mp-old", pane: "p4a", space: "sp-b", space_name: "mbp-space", tab: "t-multi-pane", tab_index: 2, tab_name: "gamma", status: "done", since: now - 15 * 60_000, app: "antigravity", program: progAgy, title: "gamma", pane_name: null, seq: 2, pinned: false, focused: false },
    { address: "hetzner-devbox/term-viewed", pane: "p5", space: "sp-c", space_name: "hetzner-space", tab: "t-last-viewed", tab_index: 1, tab_name: "alpha", status: "idle", since: now - 10 * 60_000, app: "antigravity", program: progAgy, title: "alpha", pane_name: null, seq: 3, pinned: false, focused: false },
  ];
  const rawTerminals = [
    { address: "term-new", state: "live", status: "idle", created_ms: now - 2 * 60_000, status_ms: now - 40 * 60_000 },
    { address: "mbp/term-recent", state: "live", status: "blocked", created_ms: now - 3 * 86_400_000, status_ms: now - 60_000 },
    { address: "mbp/term-mp-old", state: "live", status: "done", created_ms: now - 5 * 3_600_000, status_ms: now - 15 * 60_000 },
    { address: "mbp/term-mp-new", state: "live", status: "idle", created_ms: now - 1 * 3_600_000 },
    { address: "hetzner-devbox/term-viewed", state: "live", status: "idle", created_ms: now - 1 * 86_400_000, status_ms: now - 10 * 60_000 },
  ];

  const baseViewed = {
    "t-last-viewed": now - 30_000,
    "t-no-created": now - 5 * 60_000,
    "t-recent-state": now - 20 * 60_000,
    "t-multi-pane": now - 2 * 3_600_000,
  };
  const state = normalizeState({
    lastViewedByTab: baseViewed,
    ...stateOverrides,
  });
  const snap = buildSnapshot({
    spaces: rawSpaces,
    panes: rawPanes,
    agents: rawAgents,
    terminals: rawTerminals,
    machines: [
      { name: null, layout: "ready" },
      { name: "mbp", layout: "ready" },
      { name: "hetzner-devbox", layout: "ready" },
      { name: "offline-box", layout: "unavailable" },
    ],
    coreMachines: [
      { name: "mbp", state: "connected", target: "mbp" },
      { name: "hetzner-devbox", state: "connected", target: "hetzner-devbox" },
      { name: "offline-box", state: "unreachable", target: "offline-box" },
    ],
    focused: { space: "sp-a", tab: "t-no-created", pane: "p2", terminal: null },
    gitByKey: {},
    spaceColors: { "sp-a": "ansi4", "sp-b": "ansi2", "sp-c": "ansi5" },
    state,
    hostCache: {
      "offline-box": {
        savedAt: now - 3_600_000,
        spaces: [{
          id: "offline-box/sp-off",
          index: 1,
          name: "cached-space",
          folder: "~/cached",
          tabs: [{
            id: "offline-box/t-off",
            index: 1,
            name: "cached-thread",
            title: "cached-thread",
            createdAt: now - 7 * 86_400_000,
            updatedAt: now - 2 * 3_600_000,
          }],
        }],
      },
    },
    now,
  });
  return { snap, state, rawTerminals, now };
}

test("state exposes Group by None, Last created / Last viewed sorts, Activity round-trip, and bounded lastViewedByTab", () => {
  assert.equal(GROUP_MODES.none, "None");
  assert.equal(SORT_MODES.created, "Last created");
  assert.equal(SORT_MODES.viewed, "Last viewed");
  assert.equal(SORT_SHORT_LABELS.created, "Created");
  assert.equal(SORT_SHORT_LABELS.viewed, "Viewed");

  let s = normalizeState(null);
  s = setGroupingMode(s, "none");
  assert.equal(s.groupBy, "none");
  assert.equal(s.activity, false);

  // Toggling Activity Eye remembers and restores groupBy: "none"
  s = toggleActivityMode(s);
  assert.equal(s.activity, true);
  assert.equal(s.groupBy, "none");
  s = toggleActivityMode(s);
  assert.equal(s.activity, false);
  assert.equal(s.groupBy, "none");

  // Switching to Status via View & filter also preserves groupBy: "none"
  s = setGroupingMode(s, "status");
  assert.equal(s.activity, true);
  assert.equal(s.groupBy, "none");
  s = setGroupingMode(s, "none");
  assert.equal(s.activity, false);
  assert.equal(s.groupBy, "none");

  // recordTabViewed records timestamps, prunes dead IDs, and bounds map size
  let v = normalizeState({ lastViewedByTab: { t1: 1000, dead: 900, bad: -5, nope: "x" } });
  assert.deepEqual(v.lastViewedByTab, { t1: 1000, dead: 900 });
  v = recordTabViewed(v, "t2", 2000, new Set(["t1", "t2"]));
  assert.deepEqual(v.lastViewedByTab, { t1: 1000, t2: 2000 });
  assert.equal("dead" in v.lastViewedByTab, false);

  // Cap at 200 newest entries
  const huge = {};
  for (let i = 1; i <= 250; i++) huge[`tab-${i}`] = i * 1000;
  const bounded = normalizeState({ lastViewedByTab: huge });
  assert.equal(Object.keys(bounded.lastViewedByTab).length, 200);
  assert.equal(bounded.lastViewedByTab["tab-250"], 250_000);
  assert.equal("tab-1" in bounded.lastViewedByTab, false);
});

test("model extracts real created_ms without fabricating missing timestamps and preserves createdAt in hostCache", () => {
  const { snap, now } = makeTimelineFixture();

  const newest = snap.tabsById.get("t-newest-created");
  assert.equal(newest.createdAt, now - 2 * 60_000);
  assert.equal(newest.createdAge, "2m");
  assert.equal(newest.age, "40m");
  assert.equal(newest.viewedAt, null);
  assert.equal(newest.viewedAge, "");

  // Multi-pane tab takes earliest real pane creation time (5h ago, not the 1h split)
  const mp = snap.tabsById.get("t-multi-pane");
  assert.equal(mp.createdAt, now - 5 * 3_600_000);
  assert.equal(mp.createdAge, "5h");

  // Mod pane without terminal/created_ms NEVER gets a fabricated creation time
  const modTab = snap.tabsById.get("t-no-created");
  assert.equal(modTab.createdAt, null);
  assert.equal(modTab.createdAge, "");
  assert.equal(modTab.viewedAt, now - 5 * 60_000);
  assert.equal(modTab.viewedAge, "5m");

  // Offline cached tab keeps createdAt
  const offTab = snap.tabsById.get("offline-box/t-off");
  assert.equal(offTab.createdAt, now - 7 * 86_400_000);
  assert.equal(offTab.createdAge, "7d");

  // updateHostCache serializes createdAt for online remote hosts
  const cache = updateHostCache({}, snap, now);
  const mbpTabs = cache.mbp.spaces[0].tabs;
  assert.equal(mbpTabs.find((t) => t.id === "t-recent-state").createdAt, now - 3 * 86_400_000);
});

test("Group by None renders one flat timeline sorted by created, updated, viewed, name, or manual with matching age badges", () => {
  const { snap } = makeTimelineFixture();

  // 1. Last created: newest created_ms first, missing created_ms (t-no-created) strictly last!
  const byCreated = buildViewModel(snap, normalizeState({ groupBy: "none", sortBy: "created" }), "");
  assert.equal(byCreated.mode, "none");
  assert.equal(byCreated.nonDefaultView, true);
  assert.equal(byCreated.hostSections.length, 0);
  assert.equal(byCreated.spaceSections.length, 0);
  assert.equal(byCreated.activitySections.length, 0);
  assert.deepEqual(
    byCreated.flatTabs.map((t) => t.id),
    ["t-newest-created", "t-multi-pane", "t-last-viewed", "t-recent-state", "t-no-created"]
  );
  assert.deepEqual(
    byCreated.flatTabs.map((t) => tabAgeForSort(t, byCreated.effectiveSortBy)),
    ["2m", "5h", "1d", "3d", ""]
  );

  // 2. Recent state age: newest updatedAt first
  const byUpdated = buildViewModel(snap, normalizeState({ groupBy: "none", sortBy: "updated" }), "");
  assert.deepEqual(
    byUpdated.flatTabs.map((t) => t.id),
    ["t-recent-state", "t-no-created", "t-last-viewed", "t-multi-pane", "t-newest-created"]
  );
  assert.deepEqual(
    byUpdated.flatTabs.map((t) => tabAgeForSort(t, byUpdated.effectiveSortBy)),
    ["1m", "5m", "10m", "15m", "40m"]
  );

  // 3. Last viewed: most recently focused first, never-viewed strictly last
  const byViewed = buildViewModel(snap, normalizeState({ groupBy: "none", sortBy: "viewed" }), "");
  assert.deepEqual(
    byViewed.flatTabs.map((t) => t.id),
    ["t-last-viewed", "t-no-created", "t-recent-state", "t-multi-pane", "t-newest-created"]
  );
  assert.deepEqual(
    byViewed.flatTabs.map((t) => tabAgeForSort(t, byViewed.effectiveSortBy)),
    ["<1m", "5m", "20m", "2h", ""]
  );

  // 4. Name (A-Z)
  const byName = buildViewModel(snap, normalizeState({ groupBy: "none", sortBy: "name" }), "");
  assert.deepEqual(
    byName.flatTabs.map((t) => t.id),
    ["t-last-viewed", "t-no-created", "t-recent-state", "t-multi-pane", "t-newest-created"]
  );
});

test("Group by None integrates Pinned, filters, offline search, navigation, close fallback, reveal, agent order, and Cmd-P picker", () => {
  const { snap, rawTerminals } = makeTimelineFixture({
    groupBy: "none",
    sortBy: "created",
    pinnedTabIds: ["t-recent-state"],
  });

  // Pinned lifts out cleanly when showPinnedInActivity is true
  const vmPinned = buildViewModel(snap, normalizeState({
    groupBy: "none",
    sortBy: "created",
    pinnedTabIds: ["t-recent-state"],
    showPinnedInActivity: true,
  }), "");
  assert.deepEqual(vmPinned.pinnedTabs.map((t) => t.id), ["t-recent-state"]);
  assert.deepEqual(vmPinned.flatTabs.map((t) => t.id), ["t-newest-created", "t-multi-pane", "t-last-viewed", "t-no-created"]);
  assert.equal(vmPinned.totalVisibleTabs, 5);
  assert.deepEqual(
    vmPinned.visibleNavEntries.map((e) => e.tab.id),
    ["t-recent-state", "t-newest-created", "t-multi-pane", "t-last-viewed", "t-no-created"]
  );
  // agentNavOrder follows exact visual flat order (pinned agent first, then flat agents)
  assert.deepEqual(
    vmPinned.agentNavOrder,
    ["mbp/term-recent", "term-new", "mbp/term-mp-old", "hetzner-devbox/term-viewed"]
  );

  // ⇧⌘] / ⇧⌘[ stepping follows flat visible order and wraps cleanly
  assert.equal(stepVisibleTab(vmPinned.visibleNavEntries, "t-newest-created", 1)?.id, "t-multi-pane");
  assert.equal(stepVisibleTab(vmPinned.visibleNavEntries, "t-no-created", 1)?.id, "t-recent-state");
  assert.equal(stepVisibleTab(vmPinned.visibleNavEntries, "t-recent-state", -1)?.id, "t-no-created");

  // ⌘W close fallback stays in Space first (t-multi-pane -> sp-b sibling t-recent-state;
  // t-no-created -> sp-a sibling t-newest-created), and falls back to flat timeline only on solo sp-c (t-last-viewed)
  assert.deepEqual(
    closeFallbackTabIds(vmPinned, "t-multi-pane").slice(0, 3),
    ["t-recent-state", "t-last-viewed", "t-no-created"]
  );
  assert.equal(nextTabAfterClose(vmPinned, snap, "t-no-created")?.id, "t-newest-created");
  assert.equal(nextTabAfterClose(vmPinned, { ...snap, activeTabId: "t-last-viewed" }, "t-last-viewed")?.id, "t-no-created");

  // activeTabRevealKeys returns ["sec:pinned"] for pinned and [] for unpinned flat tabs
  assert.deepEqual(activeTabRevealKeys(vmPinned, "t-recent-state"), ["sec:pinned"]);
  assert.deepEqual(activeTabRevealKeys(vmPinned, "t-no-created"), []);

  // Unchecking Pinned folds pinned tabs directly into flat timeline
  const vmNoPinned = buildViewModel(snap, normalizeState({
    groupBy: "none",
    sortBy: "created",
    pinnedTabIds: ["t-recent-state"],
    showPinnedInActivity: false,
  }), "");
  assert.equal(vmNoPinned.pinnedTabs.length, 0);
  assert.deepEqual(
    vmNoPinned.flatTabs.map((t) => t.id),
    ["t-newest-created", "t-multi-pane", "t-last-viewed", "t-recent-state", "t-no-created"]
  );

  // Host + status filters keep active outside-filter tab visible inline; search reveals offline cached thread
  const vmFiltered = buildViewModel(snap, normalizeState({
    groupBy: "none",
    sortBy: "created",
    hostsFilter: ["mbp"],
    statusFilter: ["blocked"],
  }), "");
  assert.deepEqual(vmFiltered.flatTabs.map((t) => t.id), ["t-recent-state", "t-no-created"]);
  assert.equal(vmFiltered.outsideFilterTabId, "t-no-created");

  const vmSearchOffline = buildViewModel(snap, normalizeState({ groupBy: "none", sortBy: "created" }), "cached-thread");
  assert.equal(vmSearchOffline.flatTabs.some((t) => t.id === "offline-box/t-off"), true);

  // ⌘P Quick Switcher follows exact visible flat order with zero space headers when flatTabs is provided
  const pickerRows = buildPickerRows(snap, rawTerminals, {
    query: "",
    connectedMachines: ["mbp", "hetzner-devbox"],
    flatTabs: [...vmPinned.pinnedTabs, ...vmPinned.flatTabs],
  });
  assert.equal(pickerRows.some((r) => r.kind === "head"), false);
  assert.deepEqual(
    pickerRows.filter((r) => r.kind === "tab").map((r) => r.tab.id),
    ["t-recent-state", "t-newest-created", "t-multi-pane", "t-last-viewed", "t-no-created"]
  );
});

test("full 4 Group x 5 Sort mode matrix (plus By Space Activity cards) preserves all tabs with zero duplicates", () => {
  const groups = ["host", "space", "status", "none"];
  const sorts = ["manual", "created", "updated", "viewed", "name"];
  const allLiveIds = ["t-newest-created", "t-no-created", "t-recent-state", "t-multi-pane", "t-last-viewed"].sort();

  for (const g of groups) {
    for (const sortBy of sorts) {
      const layouts = g === "status" ? ["tab", "space"] : ["tab"];
      for (const activityLayout of layouts) {
        const raw = g === "status"
          ? { groupBy: "host", activity: true, activityLayout, sortBy, pinnedTabIds: ["t-recent-state"] }
          : { groupBy: g, activity: false, activityLayout, sortBy, pinnedTabIds: ["t-recent-state"] };
        const { snap, state } = makeTimelineFixture(raw);
        const vm = buildViewModel(snap, state, "");

        let shownIds;
        if (vm.mode === "activity" || vm.mode === "status") {
          shownIds = vm.activitySections.flatMap((s) => s.tabs.map((t) => t.id));
        } else if (vm.mode === "none") {
          shownIds = [...vm.pinnedTabs.map((t) => t.id), ...vm.flatTabs.map((t) => t.id)];
        } else if (vm.mode === "space") {
          shownIds = [...vm.pinnedTabs.map((t) => t.id), ...vm.spaceSections.flatMap((s) => s.tabs.map((t) => t.id))];
        } else {
          shownIds = [...vm.pinnedTabs.map((t) => t.id), ...vm.hostSections.flatMap((h) => h.spaces.flatMap((s) => s.tabs.map((t) => t.id)))];
        }

        assert.equal(new Set(shownIds).size, shownIds.length, `duplicate tabs in ${g}/${sortBy}/${activityLayout}`);
        assert.deepEqual([...shownIds].sort(), allLiveIds, `tab conservation failed in ${g}/${sortBy}/${activityLayout}`);
        assert.equal(vm.totalVisibleTabs, allLiveIds.length, `totalVisibleTabs mismatch in ${g}/${sortBy}/${activityLayout}`);
        assert.equal(vm.visibleNavEntries.length, allLiveIds.length, `visibleNavEntries mismatch in ${g}/${sortBy}/${activityLayout}`);
        assert.equal(vm.agentNavOrder.length, 4, `agentNavOrder count mismatch in ${g}/${sortBy}/${activityLayout}`);
      }
    }
  }
});

test("UI overlays disable Collapse all in None and omit Move up/down for flat or non-manual tab menus", () => {
  const overlaysSrc = fs.readFileSync(path.join(ROOT, "herdr/mods/session-sidebar/ui/overlays.js"), "utf8");
  assert.match(overlaysSrc, /activeGroup === "none"/, "View & filter should disable Collapse all in Group by: None");
  assert.match(overlaysSrc, /showMoveItems/, "Tab context menu should gate Move up/down cleanly");

  const bodySrc = fs.readFileSync(path.join(ROOT, "herdr/mods/session-sidebar/ui/body.js"), "utf8");
  assert.match(bodySrc, /vm\.mode === "none"/, "SidebarBody must render and navigate Group by: None");
  assert.match(bodySrc, /tabAgeForSort/, "SidebarBody must render the active sort mode's matching age badge");
});
