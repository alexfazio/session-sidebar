import test from "node:test";
import assert from "node:assert/strict";

import { buildSnapshot } from "../../herdr/mods/session-sidebar/lib/model.js";
import {
  ACTIVITY_LAYOUTS,
  DEFAULT_STATE,
  advanceRevealState,
  createRevealState,
  effectiveCollapsedKeys,
  normalizeState,
  setActivityLayout,
  toggleCollapseKey,
} from "../../herdr/mods/session-sidebar/lib/state.js";
import {
  activeTabRevealKeys,
  buildViewModel,
  closeFallbackTabIds,
  formatSpaceCardSubline,
  nextTabAfterClose,
  stepActivityTab,
  updateActivityNavAnchor,
} from "../../herdr/mods/session-sidebar/lib/view_model.js";

function makeBySpaceFixture(stateOverrides = {}, { activeTabId = "t-omp-blocked", ompBlockedStatus = "blocked" } = {}) {
  const now = 1_700_000_000_000;
  const agyProg = { key: "antigravity", name: "Antigravity", icon: "icons/agy.svg", tint: false, agent: true, shell: false };
  const piProg = { key: "pi", name: "Pi", icon: "icons/pi.svg", tint: true, agent: true, shell: false };
  const rawSpaces = [
    {
      id: "sp-omp", index: 1, name: "omp-herdr", named: true, folder: "~/omp-herdr", machine: null, branch: "main", active: true, status: ompBlockedStatus,
      tabs: [
        { id: "t-omp-idle", index: 1, name: "glossary-node", named: true, active: false, status: "idle", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 300_000, working_since: null },
        { id: "t-omp-done", index: 2, name: "linear-profile", named: true, active: false, status: "done", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 180_000, working_since: null },
        { id: "t-omp-blocked", index: 3, name: "herdr-redesign", named: true, active: true, status: ompBlockedStatus, panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 60_000, working_since: null },
      ],
    },
    {
      id: "sp-solo", index: 2, name: "post-quantum", named: true, folder: "~/post-quantum", machine: null, branch: "SEC-76", active: false, status: "blocked",
      tabs: [
        { id: "t-solo-blocked", index: 1, name: "SEC-76", named: true, active: true, status: "blocked", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 120_000, working_since: null },
      ],
    },
    {
      id: "sp-remote", index: 3, name: "fw-et-lab", named: true, folder: "~/fw-et-lab", machine: "mbp", branch: "FLY-4459", active: false, status: "working",
      tabs: [
        { id: "t-rem-done", index: 1, name: "CLOSE-4467", named: true, active: false, status: "done", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 400_000, working_since: null },
        { id: "t-rem-work-old", index: 2, name: "FLY-4328", named: true, active: false, status: "working", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 240_000, working_since: now - 240_000 },
        { id: "t-rem-work-new", index: 3, name: "FLY-4459", named: true, active: true, status: "working", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 30_000, working_since: now - 30_000 },
      ],
    },
    {
      id: "sp-pages", index: 4, name: "wayfinder-pages", named: true, folder: "~/pages", machine: null, branch: "pages", active: false, status: "done",
      tabs: [
        { id: "t-pages-done", index: 1, name: "Split flywheel", named: true, active: true, status: "done", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 500_000, working_since: null },
        { id: "t-pages-idle", index: 2, name: "Review pass", named: true, active: false, status: "idle", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 600_000, working_since: null },
      ],
    },
    {
      id: "sp-pinned-src", index: 5, name: "obsidian", named: true, folder: "~/obsidian", machine: null, branch: "notes", active: false, status: "done",
      tabs: [
        { id: "t-pin-1", index: 1, name: "Daily notes", named: true, active: true, status: "done", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 700_000, working_since: null },
      ],
    },
  ];
  const rawPanes = [
    { pane: "p1", terminal: "term1", tab: "t-omp-idle", title: "glossary-node", cwd: "~/omp-herdr", branch: "main", status: "idle", app: "pi", program: piProg, focused: activeTabId === "t-omp-idle" },
    { pane: "p2", terminal: "term2", tab: "t-omp-done", title: "linear-profile", cwd: "~/omp-herdr", branch: "main", status: "done", app: "agy", program: agyProg, focused: activeTabId === "t-omp-done" },
    { pane: "p3", terminal: "term3", tab: "t-omp-blocked", title: "herdr-redesign", cwd: "~/omp-herdr", branch: "main", status: ompBlockedStatus, app: "agy", program: agyProg, focused: activeTabId === "t-omp-blocked" },
    { pane: "p4", terminal: "term4", tab: "t-solo-blocked", title: "SEC-76", cwd: "~/post-quantum", branch: "SEC-76", status: "blocked", app: "agy", program: agyProg, focused: activeTabId === "t-solo-blocked" },
    { pane: "p5", terminal: "mbp/term5", tab: "t-rem-done", title: "CLOSE-4467", cwd: "~/fw-et-lab", branch: "cleanup", status: "done", app: "pi", program: piProg, focused: activeTabId === "t-rem-done" },
    { pane: "p6", terminal: "mbp/term6", tab: "t-rem-work-old", title: "FLY-4328", cwd: "~/fw-et-lab", branch: "FLY-4328", status: "working", app: "pi", program: piProg, focused: activeTabId === "t-rem-work-old" },
    { pane: "p7", terminal: "mbp/term7", tab: "t-rem-work-new", title: "FLY-4459", cwd: "~/fw-et-lab", branch: "FLY-4459", status: "working", app: "pi", program: piProg, focused: activeTabId === "t-rem-work-new" },
    { pane: "p8", terminal: "term8", tab: "t-pages-done", title: "Split flywheel", cwd: "~/pages", branch: "pages", status: "done", app: "pi", program: piProg, focused: activeTabId === "t-pages-done" },
    { pane: "p9", terminal: "term9", tab: "t-pages-idle", title: "Review pass", cwd: "~/pages", branch: "pages", status: "idle", app: "agy", program: agyProg, focused: activeTabId === "t-pages-idle" },
    { pane: "p10", terminal: "term10", tab: "t-pin-1", title: "Daily notes", cwd: "~/obsidian", branch: "notes", status: "done", app: "agy", program: agyProg, focused: activeTabId === "t-pin-1" },
  ];
  const rawAgents = [
    { address: "term1", pane: "p1", space: "sp-omp", space_name: "omp-herdr", tab: "t-omp-idle", status: "idle", since: now - 300_000, program: piProg, title: "glossary-node", seq: 1, pinned: false, focused: activeTabId === "t-omp-idle" },
    { address: "term2", pane: "p2", space: "sp-omp", space_name: "omp-herdr", tab: "t-omp-done", status: "done", since: now - 180_000, program: agyProg, title: "linear-profile", seq: 2, pinned: false, focused: activeTabId === "t-omp-done" },
    { address: "term3", pane: "p3", space: "sp-omp", space_name: "omp-herdr", tab: "t-omp-blocked", status: ompBlockedStatus, since: now - 60_000, program: agyProg, title: "herdr-redesign", seq: 10, pinned: false, focused: activeTabId === "t-omp-blocked" },
    { address: "term4", pane: "p4", space: "sp-solo", space_name: "post-quantum", tab: "t-solo-blocked", status: "blocked", since: now - 120_000, program: agyProg, title: "SEC-76", seq: 9, pinned: false, focused: activeTabId === "t-solo-blocked" },
    { address: "mbp/term5", pane: "p5", space: "sp-remote", space_name: "fw-et-lab", tab: "t-rem-done", status: "done", since: now - 400_000, program: piProg, title: "CLOSE-4467", seq: 3, pinned: false, focused: activeTabId === "t-rem-done" },
    { address: "mbp/term6", pane: "p6", space: "sp-remote", space_name: "fw-et-lab", tab: "t-rem-work-old", status: "working", since: now - 240_000, program: piProg, title: "FLY-4328", seq: 4, pinned: false, focused: activeTabId === "t-rem-work-old" },
    { address: "mbp/term7", pane: "p7", space: "sp-remote", space_name: "fw-et-lab", tab: "t-rem-work-new", status: "working", since: now - 30_000, program: piProg, title: "FLY-4459", seq: 8, pinned: false, focused: activeTabId === "t-rem-work-new" },
    { address: "term8", pane: "p8", space: "sp-pages", space_name: "wayfinder-pages", tab: "t-pages-done", status: "done", since: now - 500_000, program: piProg, title: "Split flywheel", seq: 5, pinned: false, focused: activeTabId === "t-pages-done" },
    { address: "term9", pane: "p9", space: "sp-pages", space_name: "wayfinder-pages", tab: "t-pages-idle", status: "idle", since: now - 600_000, program: agyProg, title: "Review pass", seq: 6, pinned: false, focused: activeTabId === "t-pages-idle" },
    { address: "term10", pane: "p10", space: "sp-pinned-src", space_name: "obsidian", tab: "t-pin-1", status: "done", since: now - 700_000, program: agyProg, title: "Daily notes", seq: 7, pinned: false, focused: activeTabId === "t-pin-1" },
  ];
  const rawTerminals = rawAgents.map((a) => ({ address: a.address, state: "live", status: a.status }));
  const activePane = rawPanes.find((p) => p.tab === activeTabId) ?? rawPanes[2];
  const activeSpace = rawSpaces.find((s) => s.tabs.some((t) => t.id === activeTabId)) ?? rawSpaces[0];
  const state = normalizeState({ activity: true, activityLayout: "space", pinnedTabIds: ["t-pin-1"], ...stateOverrides });
  const snap = buildSnapshot({
    spaces: rawSpaces,
    panes: rawPanes,
    agents: rawAgents,
    terminals: rawTerminals,
    machines: [
      { name: null, layout: "ready" },
      { name: "mbp", layout: "ready" },
    ],
    coreMachines: [{ name: "mbp", state: "connected", target: "mbp" }],
    focused: { space: activeSpace.id, tab: activeTabId, pane: activePane.pane, terminal: activePane.terminal },
    gitByKey: {},
    spaceColors: {},
    state,
    hostCache: {},
    now,
  });
  return { snap, state };
}

test("activityLayout state persists, defaults to tab, rejects invalid values, and switches cleanly", () => {
  assert.deepEqual(ACTIVITY_LAYOUTS, { tab: "By Tab", space: "By Space" });
  assert.equal(DEFAULT_STATE.activityLayout, "tab");
  assert.equal(normalizeState(null).activityLayout, "tab");
  assert.equal(normalizeState({ activityLayout: "bogus" }).activityLayout, "tab");
  assert.equal(normalizeState({ activityLayout: "space" }).activityLayout, "space");

  let s = normalizeState({ activity: false });
  s = setActivityLayout(s, "space", { activate: true });
  assert.equal(s.activityLayout, "space");
  assert.equal(s.activity, true);

  s = setActivityLayout(s, "tab");
  assert.equal(s.activityLayout, "tab");
  assert.equal(s.activity, true);

  // Unknown layout is a safe no-op
  assert.strictEqual(setActivityLayout(s, "unknown"), s);
});

test("By Space places each multi-tab Space once under highest urgency, leaves single-tab Spaces bare, and keeps Pinned at top", () => {
  const { snap, state } = makeBySpaceFixture();
  const vm = buildViewModel(snap, state, "");

  assert.equal(vm.mode, "activity");
  assert.equal(vm.activityLayout, "space");
  assert.equal(vm.isActivitySpaceMode, true);
  assert.equal(vm.nonDefaultView, true);

  // Pinned stays at top, each unpinned Space appears ONCE under its highest-urgency status
  assert.deepEqual(
    vm.activitySections.map((sec) => ({
      id: sec.id,
      displayCount: sec.displayCount,
      groups: sec.spaceGroups
        ? sec.spaceGroups.map((g) => ({
            spaceId: g.spaceId,
            isCard: g.isCard,
            leadTabId: g.leadTab.id,
            tabIds: g.tabs.map((t) => t.id),
          }))
        : null,
      tabIds: sec.tabs.map((t) => t.id),
    })),
    [
      {
        id: "pinned",
        displayCount: 1,
        groups: null,
        tabIds: ["t-pin-1"],
      },
      {
        id: "blocked",
        displayCount: 2,
        groups: [
          { spaceId: "sp-omp", isCard: true, leadTabId: "t-omp-blocked", tabIds: ["t-omp-blocked", "t-omp-done", "t-omp-idle"] },
          { spaceId: "sp-solo", isCard: false, leadTabId: "t-solo-blocked", tabIds: ["t-solo-blocked"] },
        ],
        tabIds: ["t-omp-blocked", "t-omp-done", "t-omp-idle", "t-solo-blocked"],
      },
      {
        id: "working",
        displayCount: 1,
        groups: [
          { spaceId: "sp-remote", isCard: true, leadTabId: "t-rem-work-new", tabIds: ["t-rem-work-new", "t-rem-work-old", "t-rem-done"] },
        ],
        tabIds: ["t-rem-work-new", "t-rem-work-old", "t-rem-done"],
      },
      {
        id: "done",
        displayCount: 1,
        groups: [
          { spaceId: "sp-pages", isCard: true, leadTabId: "t-pages-done", tabIds: ["t-pages-done", "t-pages-idle"] },
        ],
        tabIds: ["t-pages-done", "t-pages-idle"],
      },
    ]
  );

  // Pinning one tab of a 2-tab Space leaves only 1 unpinned tab -> renders cleanly without card wrapper
  const pinOnePage = buildViewModel(snap, normalizeState({ activity: true, activityLayout: "space", pinnedTabIds: ["t-pin-1", "t-pages-done"] }), "");
  const idleSec = pinOnePage.activitySections.find((s) => s.id === "idle");
  assert.equal(idleSec.spaceGroups.length, 1);
  assert.equal(idleSec.spaceGroups[0].spaceId, "sp-pages");
  assert.equal(idleSec.spaceGroups[0].isCard, false);
  assert.deepEqual(idleSec.spaceGroups[0].tabs.map((t) => t.id), ["t-pages-idle"]);
});

test("By Space respects sortBy name and live Filter matching by Space, host, and tab title", () => {
  const { snap } = makeBySpaceFixture();

  // Sort by name orders Space cards alphabetically within each urgency section
  const byName = buildViewModel(snap, normalizeState({ activity: true, activityLayout: "space", sortBy: "name", pinnedTabIds: ["t-pin-1"] }), "");
  const blocked = byName.activitySections.find((s) => s.id === "blocked");
  assert.deepEqual(blocked.spaceGroups.map((g) => g.space.name), ["omp-herdr", "post-quantum"]);

  // Filter by Space name keeps all tabs in that Space together as a card
  const bySpaceQuery = buildViewModel(snap, normalizeState({ activity: true, activityLayout: "space", pinnedTabIds: ["t-pin-1"] }), "omp-herdr");
  const blockedQ = bySpaceQuery.activitySections.find((s) => s.id === "blocked");
  assert.equal(blockedQ.spaceGroups.length, 1);
  assert.equal(blockedQ.spaceGroups[0].isCard, true);
  assert.deepEqual(blockedQ.spaceGroups[0].tabs.map((t) => t.id), ["t-omp-blocked", "t-omp-done", "t-omp-idle"]);

  // Filter by remote host name matches all tabs on that host
  const byHostQuery = buildViewModel(snap, normalizeState({ activity: true, activityLayout: "space", pinnedTabIds: [] }), "mbp");
  const workQ = byHostQuery.activitySections.find((s) => s.id === "working");
  assert.equal(workQ.spaceGroups.length, 1);
  assert.equal(workQ.spaceGroups[0].spaceId, "sp-remote");
  assert.equal(workQ.spaceGroups[0].tabs.length, 3);

  // Filter matching a single tab inside a multi-tab Space drops unmatched siblings cleanly
  const singleTabQuery = buildViewModel(snap, normalizeState({ activity: true, activityLayout: "space", pinnedTabIds: [] }), "Split flywheel");
  const doneQ = singleTabQuery.activitySections.find((s) => s.id === "done");
  assert.equal(doneQ.spaceGroups.length, 1);
  assert.equal(doneQ.spaceGroups[0].isCard, false);
  assert.deepEqual(doneQ.spaceGroups[0].tabs.map((t) => t.id), ["t-pages-done"]);

  // Status filter keeps active outside-filter tab inline inside its Space
  const { snap: activeDoneSnap, state: statusFiltState } = makeBySpaceFixture(
    { statusFilter: ["blocked"], pinnedTabIds: [] },
    { activeTabId: "t-pages-done" }
  );
  const filteredVm = buildViewModel(activeDoneSnap, statusFiltState, "");
  assert.equal(filteredVm.outsideFilterTabId, "t-pages-done");
  assert.deepEqual(filteredVm.activitySections.map((s) => s.id), ["blocked", "done"]);
  assert.deepEqual(filteredVm.activitySections[1].spaceGroups[0].tabs.map((t) => t.id), ["t-pages-done"]);
});

test("By Space folding skips hidden tabs in nav, isolates from Host space collapse, and auto-reveals active tab", () => {
  const { snap, state: base } = makeBySpaceFixture({}, { activeTabId: "t-omp-blocked" });
  const foldedState = toggleCollapseKey(base, "act-space:sp-remote");
  const vm = buildViewModel(snap, foldedState, "");

  // Folded non-active Space card's tabs are skipped in activityNavEntries
  assert.equal(vm.activityNavEntries.some((e) => e.tab.spaceId === "sp-remote"), false);
  assert.equal(vm.activityNavEntries.some((e) => e.tab.spaceId === "sp-omp"), true);

  // Active tab inside a folded Space card + collapsed urgency section temporarily peeks BOTH keys
  // on explicit navigation without erasing persisted collapsed state
  const bothCollapsed = toggleCollapseKey(foldedState, "status:working");
  const { snap: activeRemoteSnap } = makeBySpaceFixture({}, { activeTabId: "t-rem-work-old" });
  const vmActiveInside = buildViewModel(activeRemoteSnap, bothCollapsed, "");
  const revealKeys = activeTabRevealKeys(vmActiveInside, "t-rem-work-old");
  assert.deepEqual(revealKeys, ["status:working", "act-space:sp-remote"]);

  const seeded = advanceRevealState(createRevealState(), {
    mode: "activity-space",
    activeTabId: "t-omp-blocked",
    revealSeq: 0,
    searching: false,
    ancestorKeys: ["status:blocked", "act-space:sp-omp"],
    persistedCollapsed: bothCollapsed.collapsed,
  }).next;
  const peeked = advanceRevealState(seeded, {
    mode: "activity-space",
    activeTabId: "t-rem-work-old",
    revealSeq: 1,
    searching: false,
    ancestorKeys: revealKeys,
    persistedCollapsed: bothCollapsed.collapsed,
  }).next;
  const effectiveAfterPeek = effectiveCollapsedKeys(bothCollapsed.collapsed, peeked.ephemeralExpandedKeys);
  assert.equal(effectiveAfterPeek.includes("status:working"), false);
  assert.equal(effectiveAfterPeek.includes("act-space:sp-remote"), false);
  assert.equal(bothCollapsed.collapsed.includes("status:working"), true);
  assert.equal(bothCollapsed.collapsed.includes("act-space:sp-remote"), true);

  // Switching to By Tab and back to By Space restores both persisted collapses immediately
  const afterModeRoundTrip = advanceRevealState(
    advanceRevealState(peeked, {
      mode: "activity",
      activeTabId: "t-rem-work-old",
      revealSeq: 1,
      searching: false,
      ancestorKeys: ["status:working"],
      persistedCollapsed: bothCollapsed.collapsed,
    }).next,
    {
      mode: "activity-space",
      activeTabId: "t-rem-work-old",
      revealSeq: 1,
      searching: false,
      ancestorKeys: revealKeys,
      persistedCollapsed: bothCollapsed.collapsed,
    }
  ).next;
  const effectiveAfterRoundTrip = effectiveCollapsedKeys(bothCollapsed.collapsed, afterModeRoundTrip.ephemeralExpandedKeys);
  assert.equal(effectiveAfterRoundTrip.includes("status:working"), true);
  assert.equal(effectiveAfterRoundTrip.includes("act-space:sp-remote"), true);

  // During search, folded Space cards expand automatically so matching tabs remain navigable
  const searchedVm = buildViewModel(snap, foldedState, "FLY-4459");
  assert.equal(searchedVm.activityNavEntries.some((e) => e.tab.id === "t-rem-work-new"), true);
});

test("By Space supports ⇧⌘]/⇧⌘[ triage anchor across Space urgency shifts and ⌘W sibling-first close fallback", () => {
  // 1. Start on t-omp-blocked inside sp-omp (Needs you)
  const { snap: s1, state } = makeBySpaceFixture({}, { activeTabId: "t-omp-blocked" });
  const vm1 = buildViewModel(s1, state, "");
  const anchor1 = updateActivityNavAnchor(null, vm1.activityNavEntries, "t-omp-blocked");

  // Stepping forward inside Needs you walks through sp-omp tabs, then sp-solo
  assert.equal(stepActivityTab(vm1.activityNavEntries, "t-omp-blocked", anchor1, 1)?.id, "t-omp-done");
  assert.equal(stepActivityTab(vm1.activityNavEntries, "t-omp-idle", anchor1, 1)?.id, "t-solo-blocked");

  // 2. User replies to t-omp-blocked -> sp-omp moves from Needs you (blocked) to Working!
  // Anchor remains anchored in Needs you so ⇧⌘] advances to sp-solo (or remaining Needs you tab) cleanly.
  const { snap: s2 } = makeBySpaceFixture({}, { activeTabId: "t-omp-blocked", ompBlockedStatus: "working" });
  const vm2 = buildViewModel(s2, state, "");
  const anchor2 = updateActivityNavAnchor(anchor1, vm2.activityNavEntries, "t-omp-blocked");
  assert.equal(anchor2.sectionId, "blocked");
  // Next candidate from anchor1.afterIds still present in Needs you is t-solo-blocked (sp-omp's other tabs moved with sp-omp to working, wait: t-omp-done moved to working too, so check what's next!)
  const nextAfterShift = stepActivityTab(vm2.activityNavEntries, "t-omp-blocked", anchor2, 1);
  assert.equal(nextAfterShift?.id, "t-solo-blocked");

  // 3. ⌘W close fallback stays inside the same Space card when siblings remain, even when closing the last tab in that card
  const { snap: s3 } = makeBySpaceFixture({}, { activeTabId: "t-omp-idle" });
  const vm3 = buildViewModel(s3, state, "");
  assert.deepEqual(closeFallbackTabIds(vm3, "t-omp-idle").slice(0, 3), ["t-omp-done", "t-omp-blocked", "t-solo-blocked"]);
  assert.equal(nextTabAfterClose(vm3, s3, "t-omp-idle")?.id, "t-omp-done");

  // Closing the single tab in sp-solo advances to the next tab in the same urgency section (or next visible section)
  const { snap: s4 } = makeBySpaceFixture({}, { activeTabId: "t-solo-blocked" });
  const vm4 = buildViewModel(s4, state, "");
  assert.equal(nextTabAfterClose(vm4, s4, "t-solo-blocked")?.id, "t-omp-idle");
});

test("By Tab mode remains completely unchanged when activityLayout is tab", () => {
  const { snap, state } = makeBySpaceFixture({ activityLayout: "tab" });
  const vm = buildViewModel(snap, state, "");
  assert.equal(vm.activityLayout, "tab");
  assert.equal(vm.isActivitySpaceMode, false);
  assert.deepEqual(
    vm.activitySections.map((s) => [s.id, s.displayCount, s.spaceGroups ?? null, s.tabs.map((t) => t.id)]),
    [
      ["pinned", 1, null, ["t-pin-1"]],
      ["blocked", 2, null, ["t-omp-blocked", "t-solo-blocked"]],
      ["working", 2, null, ["t-rem-work-new", "t-rem-work-old"]],
      ["done", 3, null, ["t-omp-done", "t-rem-done", "t-pages-done"]],
      ["idle", 2, null, ["t-omp-idle", "t-pages-idle"]],
    ]
  );
});

test("formatSpaceCardSubline never duplicates Waiting for input or Failed above inset callouts", () => {
  assert.equal(formatSpaceCardSubline({ status: "blocked", branch: "main", displayPath: "~/repo" }, true), "main");
  assert.equal(formatSpaceCardSubline({ status: "blocked", branch: null, displayPath: "~/repo" }, true), "~/repo");
  assert.equal(formatSpaceCardSubline({ status: "failed", branch: "fix/db", displayPath: "~/db" }, true), "fix/db");
  assert.equal(formatSpaceCardSubline({ status: "working", branch: "main" }, false), "Working");
  assert.equal(formatSpaceCardSubline({ status: "done", branch: "main" }, false), "Done");
  assert.equal(formatSpaceCardSubline({ status: "idle", branch: "main" }, false), "Idle");
});
