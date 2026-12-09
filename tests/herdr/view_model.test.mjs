import test from "node:test";
import assert from "node:assert/strict";

import { buildSnapshot } from "../../herdr/mods/session-sidebar/lib/model.js";
import { normalizeState } from "../../herdr/mods/session-sidebar/lib/state.js";
import {
  buildViewModel,
  splitHighlightSegments,
  computeTabMoveIndex,
  computeSpaceMoveIndex,
  nextAttentionTab,
  updateActivityNavAnchor,
  stepActivityTab,
  closeFallbackTabIds,
  nextTabAfterClose,
  activeTabRevealKeys,
  resolveTabTrailingSlot,
} from "../../herdr/mods/session-sidebar/lib/view_model.js";

function makeFixtureSnapshot(stateOverrides = {}) {
  const now = 1_700_000_000_000;
  const rawSpaces = [
    {
      id: "sp-cicd", index: 1, name: "cicd", named: true, folder: "~/cicd", machine: null, branch: "CICD-623", active: true, status: "blocked",
      tabs: [
        { id: "t-cicd", index: 1, name: "CICD-623", named: true, active: true, status: "working", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 120_000, working_since: now - 120_000 },
        { id: "t-dev", index: 2, name: "DEV-1435", named: true, active: false, status: "blocked", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 540_000, working_since: null },
        { id: "t-shell", index: 3, name: "scratch shell", named: true, active: false, status: null, panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 2_400_000, working_since: null },
      ],
    },
    {
      id: "sp-remote", index: 2, name: "wayfinder", named: true, folder: "~/wayfinder", machine: "hetzner-devbox", branch: "feat/eval", active: false, status: "done",
      tabs: [
        { id: "t-eval", index: 1, name: "Eval matrix", named: true, active: true, status: "done", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 300_000, working_since: null },
        { id: "t-fail", index: 2, name: "ABI check", named: true, active: false, status: "idle", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 420_000, working_since: null },
      ],
    },
  ];
  const rawPanes = [
    { pane: "p1", terminal: "term1", tab: "t-cicd", title: "Checking reviews", name: null, cwd: "~/cicd", branch: "CICD-623", status: "working", app: "pi", program: { key: "pi", name: "Pi", icon: "icons/pi.svg", tint: true, agent: true, shell: false }, focused: true, zoomed: false },
    { pane: "p2", terminal: "term2", tab: "t-dev", title: "Schema approval", name: null, cwd: "~/cicd", branch: "CICD-623", status: "blocked", app: "claude", program: { key: "claude", name: "Claude Code", icon: "icons/claude.svg", tint: false, agent: true, shell: false }, focused: false, zoomed: false },
    { pane: "p3", terminal: "term3", tab: "t-shell", title: "zsh", name: null, cwd: "~/cicd", branch: "CICD-623", status: null, app: null, program: { key: "shell", name: "zsh", icon: "icons/shell.svg", tint: true, agent: false, shell: true }, focused: false, zoomed: false },
    { pane: "p4", terminal: "hetzner-devbox/term4", tab: "t-eval", title: "All tests green", name: null, cwd: "~/wayfinder", branch: "feat/eval", status: "done", app: "codex", program: { key: "codex", name: "Codex", icon: "icons/codex.svg", tint: false, agent: true, shell: false }, focused: false, zoomed: false },
    { pane: "p5", terminal: "hetzner-devbox/term5", tab: "t-fail", title: "cargo check", name: null, cwd: "~/wayfinder", branch: "feat/eval", status: "idle", app: "codex", program: { key: "codex", name: "Codex", icon: "icons/codex.svg", tint: false, agent: true, shell: false }, focused: false, zoomed: false },
  ];
  const rawAgents = [
    { address: "term1", pane: "p1", space: "sp-cicd", space_name: "cicd", tab: "t-cicd", tab_index: 1, tab_name: "CICD-623", status: "working", since: now - 120_000, app: "pi", program: rawPanes[0].program, title: rawPanes[0].title, pane_name: null, seq: 5, pinned: false, focused: true },
    { address: "term2", pane: "p2", space: "sp-cicd", space_name: "cicd", tab: "t-dev", tab_index: 2, tab_name: "DEV-1435", status: "blocked", since: now - 540_000, app: "claude", program: rawPanes[1].program, title: rawPanes[1].title, pane_name: null, seq: 4, pinned: true, focused: false },
    { address: "hetzner-devbox/term4", pane: "p4", space: "sp-remote", space_name: "wayfinder", tab: "t-eval", tab_index: 1, tab_name: "Eval matrix", status: "done", since: now - 300_000, app: "codex", program: rawPanes[3].program, title: rawPanes[3].title, pane_name: null, seq: 3, pinned: false, focused: false },
    { address: "hetzner-devbox/term5", pane: "p5", space: "sp-remote", space_name: "wayfinder", tab: "t-fail", tab_index: 2, tab_name: "ABI check", status: "idle", since: now - 420_000, app: "codex", program: rawPanes[4].program, title: rawPanes[4].title, pane_name: null, seq: 2, pinned: false, focused: false },
  ];
  const rawTerminals = [
    { address: "term1", state: "live", status: "working" },
    { address: "term2", state: "live", status: "blocked" },
    { address: "hetzner-devbox/term4", state: "live", status: "done" },
    { address: "hetzner-devbox/term5", state: "live", status: "error", report: { message: "exit code 101" } },
  ];
  const state = normalizeState(stateOverrides);
  const snap = buildSnapshot({
    spaces: rawSpaces,
    panes: rawPanes,
    agents: rawAgents,
    terminals: rawTerminals,
    machines: [
      { name: null, layout: "ready" },
      { name: "hetzner-devbox", layout: "ready" },
      { name: "gpu-box-02", layout: "unavailable" },
    ],
    coreMachines: [
      { name: "hetzner-devbox", state: "connected", target: "hetzner-devbox" },
      { name: "gpu-box-02", state: "unreachable", target: "gpu-box-02" },
    ],
    focused: { space: "sp-cicd", tab: "t-cicd", pane: "p1", terminal: "term1" },
    gitByKey: {},
    spaceColors: { "sp-cicd": "ansi4", "sp-remote": "ansi5" },
    state,
    hostCache: {},
    now,
  });
  return { snap, state };
}

test("Pinned section stays at the top in both normal Host view and Activity view, including non-agent pins", () => {
  const { snap, state } = makeFixtureSnapshot({
    pinnedTabIds: ["t-shell", "t-dev"],
    activity: false,
  });

  const normal = buildViewModel(snap, state, "");
  assert.deepEqual(normal.pinnedTabs.map((t) => t.id), ["t-shell", "t-dev"]);
  // Pinned tabs are lifted out of their Space lists so they do not duplicate
  const cicdSpace = normal.hostSections[0].spaces[0];
  assert.deepEqual(cicdSpace.tabs.map((t) => t.id), ["t-cicd"]);
  // Offline host moves to disconnected drawer
  assert.deepEqual(normal.disconnectedHosts.map((h) => h.key), ["gpu-box-02"]);

  // Now toggle Activity view ON -> Pinned stays at top, rest grouped by urgency
  const activityState = normalizeState({ pinnedTabIds: ["t-shell", "t-dev"], activity: true });
  const act = buildViewModel(snap, activityState, "");
  assert.equal(act.mode, "activity");
  assert.deepEqual(act.pinnedTabs.map((t) => t.id), ["t-shell", "t-dev"]);
  assert.deepEqual(
    act.statusSections.map((s) => [s.status, s.tabs.map((t) => t.id)]),
    [
      ["failed", ["t-fail"]],
      ["working", ["t-cicd"]],
      ["done", ["t-eval"]],
    ]
  );
  // agentNavOrder follows visual order (pinned agent first, then status sections)
  assert.deepEqual(act.agentNavOrder, ["term2", "hetzner-devbox/term5", "term1", "hetzner-devbox/term4"]);
});

test("Activity view honors showPinnedInActivity toggle and custom dragged section order", () => {
  const { snap } = makeFixtureSnapshot({ pinnedTabIds: ["t-shell", "t-dev"], activity: true });

  // 1. Custom section order: move Pinned to the end and Working before Failed
  const reorderedState = normalizeState({
    pinnedTabIds: ["t-shell", "t-dev"],
    activity: true,
    activitySectionOrder: ["working", "failed", "done", "idle", "blocked", "pinned"],
  });
  const reordered = buildViewModel(snap, reorderedState, "");
  assert.deepEqual(
    reordered.activitySections.map((s) => [s.id, s.tabs.map((t) => t.id)]),
    [
      ["working", ["t-cicd"]],
      ["failed", ["t-fail"]],
      ["done", ["t-eval"]],
      ["pinned", ["t-shell", "t-dev"]],
    ]
  );
  // agentNavOrder follows the custom visual section order
  assert.deepEqual(reordered.agentNavOrder, ["term1", "hetzner-devbox/term5", "hetzner-devbox/term4", "term2"]);

  // 2. Unchecking Pinned in Activity hides the Pinned section and lets pinned tabs show in their status sections
  const hiddenPinnedAct = buildViewModel(
    snap,
    normalizeState({ pinnedTabIds: ["t-shell", "t-dev"], activity: true, showPinnedInActivity: false }),
    ""
  );
  assert.equal(hiddenPinnedAct.activitySections.some((s) => s.id === "pinned"), false);
  assert.deepEqual(
    hiddenPinnedAct.activitySections.map((s) => [s.id, s.tabs.map((t) => t.id)]),
    [
      ["blocked", ["t-dev"]],
      ["failed", ["t-fail"]],
      ["working", ["t-cicd"]],
      ["done", ["t-eval"]],
      ["idle", ["t-shell"]],
    ]
  );

  // 3. Unchecking Pinned hides the Pinned section in Host view too, returning pinned tabs to their Spaces
  const normalWithPinnedOff = buildViewModel(
    snap,
    normalizeState({ pinnedTabIds: ["t-shell", "t-dev"], activity: false, showPinnedInActivity: false }),
    ""
  );
  assert.deepEqual(normalWithPinnedOff.pinnedTabs, []);
  assert.deepEqual(
    normalWithPinnedOff.hostSections[0].spaces[0].tabs.map((t) => t.id),
    ["t-cicd", "t-dev", "t-shell"]
  );
});

test("filtering hides empty groups, keeps checked Pinned tabs visible, and shows active outside-filter tab in its own group", () => {
  // 1. Status filter to blocked+failed with Pinned checked:
  //    - Pinned tabs (including Idle t-shell) stay in Pinned and do not duplicate into Spaces
  //    - Active tab t-cicd (Working, outside filter) appears inline in its own Space (sp-cicd)
  //    - Spaces with zero visible tabs are omitted (not shown as empty "No tabs" groups)
  const { snap: statusSnap, state: statusState } = makeFixtureSnapshot({
    pinnedTabIds: ["t-shell", "t-dev"],
    statusFilter: ["blocked", "failed"],
    showPinnedInActivity: true,
    activity: false,
  });
  const statusVm = buildViewModel(statusSnap, statusState, "");
  assert.deepEqual(statusVm.pinnedTabs.map((t) => t.id), ["t-shell", "t-dev"]);
  assert.equal(statusVm.outsideFilterTabId, "t-cicd");
  assert.deepEqual(
    statusVm.hostSections.map((h) => [h.host.key, h.spaces.map((s) => [s.space.id, s.tabs.map((t) => t.id)])]),
    [
      ["local", [["sp-cicd", ["t-cicd"]]]],
      ["hetzner-devbox", [["sp-remote", ["t-fail"]]]],
    ]
  );

  // When active tab matches filter (t-fail), sp-cicd has 0 matching unpinned tabs and disappears completely!
  const activeFailSnap = { ...statusSnap, activeTabId: "t-fail" };
  const prunedVm = buildViewModel(activeFailSnap, statusState, "");
  assert.equal(prunedVm.outsideFilterTabId, null);
  assert.deepEqual(prunedVm.pinnedTabs.map((t) => t.id), ["t-shell", "t-dev"]);
  assert.deepEqual(
    prunedVm.hostSections.map((h) => [h.host.key, h.spaces.map((s) => [s.space.id, s.tabs.map((t) => t.id)])]),
    [["hetzner-devbox", [["sp-remote", ["t-fail"]]]]]
  );

  // 2. Host filter hides unmatched hosts except the active tab's own host/space
  const { snap, state } = makeFixtureSnapshot({
    hostsFilter: ["hetzner-devbox"],
  });
  const vm = buildViewModel(snap, state, "");
  assert.equal(vm.nonDefaultFilters, true);
  assert.equal(vm.outsideFilterTabId, "t-cicd");
  assert.deepEqual(
    vm.hostSections.map((h) => [h.host.key, h.spaces.map((s) => [s.space.id, s.tabs.map((t) => t.id)])]),
    [
      ["local", [["sp-cicd", ["t-cicd"]]]],
      ["hetzner-devbox", [["sp-remote", ["t-eval", "t-fail"]]]],
    ]
  );

  // 3. Activity view keeps active outside-filter tab inline in its status section
  // (t-dev has agentPinned: true in fixture, so both t-shell and t-dev lift into Pinned with zero duplication)
  const { snap: actSnap, state: actState } = makeFixtureSnapshot({
    pinnedTabIds: ["t-shell"],
    statusFilter: ["blocked", "failed"],
    showPinnedInActivity: true,
    activity: true,
  });
  const actVm = buildViewModel(actSnap, actState, "");
  assert.equal(actVm.outsideFilterTabId, "t-cicd");
  assert.deepEqual(
    actVm.activitySections.map((s) => [s.id, s.tabs.map((t) => t.id)]),
    [
      ["pinned", ["t-shell", "t-dev"]],
      ["failed", ["t-fail"]],
      ["working", ["t-cicd"]],
    ]
  );

  // 4. Search matches across title/space/host/program/branch, keeps active tab in its own space, and highlights matches
  const allState = normalizeState({});
  const searched = buildViewModel(snap, allState, "eval");
  assert.equal(searched.outsideFilterTabId, "t-cicd");
  assert.deepEqual(
    searched.hostSections.map((h) => [h.host.key, h.spaces.map((s) => [s.space.id, s.tabs.map((t) => t.id)])]),
    [
      ["local", [["sp-cicd", ["t-cicd"]]]],
      ["hetzner-devbox", [["sp-remote", ["t-eval", "t-fail"]]]],
    ]
  );

  assert.deepEqual(splitHighlightSegments("Eval matrix", "eval"), [
    { text: "Eval", match: true },
    { text: " matrix", match: false },
  ]);
  assert.deepEqual(splitHighlightSegments("CICD-623", "xyz"), [
    { text: "CICD-623", match: false },
  ]);
});

test("attention queue and nextAttentionTab cycle blocked and failed tabs cleanly", () => {
  const { snap, state } = makeFixtureSnapshot({});
  const vm = buildViewModel(snap, state, "");
  assert.deepEqual(vm.attentionTabs.map((t) => t.id), ["t-dev", "t-fail"]);

  assert.equal(nextAttentionTab(vm.attentionTabs, "t-cicd", 1)?.id, "t-dev");
  assert.equal(nextAttentionTab(vm.attentionTabs, "t-dev", 1)?.id, "t-fail");
  assert.equal(nextAttentionTab(vm.attentionTabs, "t-fail", 1)?.id, "t-dev");
  assert.equal(nextAttentionTab(vm.attentionTabs, "t-dev", -1)?.id, "t-fail");
});

test("computeTabMoveIndex enforces 1:1 Herdr Space boundary and computes exact 1-based tab.move index", () => {
  const { snap } = makeFixtureSnapshot({});
  // Within sp-cicd: ["t-cicd", "t-dev", "t-shell"]
  // Move t-shell before t-cicd -> index 1
  assert.equal(computeTabMoveIndex(snap, "t-shell", "t-cicd", false), 1);
  // Move t-cicd after t-dev -> index 2
  assert.equal(computeTabMoveIndex(snap, "t-cicd", "t-dev", true), 2);
  // Cross-space move is rejected (returns null)
  assert.equal(computeTabMoveIndex(snap, "t-cicd", "t-eval", false), null);
});

test("computeSpaceMoveIndex enforces same-host boundary and computes global 1-based space.move index", () => {
  const spaces = [
    { id: "s1", machine: null },
    { id: "s2", machine: null },
    { id: "s3", machine: "hetzner-devbox" },
  ];
  assert.equal(computeSpaceMoveIndex(spaces, "s2", "s1", false), 1);
  assert.equal(computeSpaceMoveIndex(spaces, "s1", "s2", true), 2);
  // Cross-host move rejected
  assert.equal(computeSpaceMoveIndex(spaces, "s1", "s3", false), null);
});

test("Activity view ⇧⌘]/⇧⌘[ navigation follows visible order and keeps a triage anchor when replying moves a tab", () => {
  const mk = (id, sectionId) => ({ tab: { id }, sectionId });

  // Visible Activity list: Needs you [A], Done [B, C, D], Working [W1, W2]
  const initialEntries = [
    mk("A", "blocked"),
    mk("B", "done"),
    mk("C", "done"),
    mk("D", "done"),
    mk("W1", "working"),
    mk("W2", "working"),
  ];

  // 1. Focusing B in Done records its spot and normal forward/backward stepping works
  let anchor = updateActivityNavAnchor(null, initialEntries, "B");
  assert.equal(stepActivityTab(initialEntries, "B", anchor, 1)?.id, "C");
  assert.equal(stepActivityTab(initialEntries, "B", anchor, -1)?.id, "A");
  // Wrap around at list boundaries
  const topAnchor = updateActivityNavAnchor(null, initialEntries, "A");
  assert.equal(stepActivityTab(initialEntries, "A", topAnchor, -1)?.id, "W2");
  const bottomAnchor = updateActivityNavAnchor(null, initialEntries, "W2");
  assert.equal(stepActivityTab(initialEntries, "W2", bottomAnchor, 1)?.id, "A");

  // 2. User replies to B -> B transitions from Done to Working while remaining active!
  const afterReplyEntries = [
    mk("A", "blocked"),
    mk("C", "done"),
    mk("D", "done"),
    mk("B", "working"),
    mk("W1", "working"),
    mk("W2", "working"),
  ];
  // Updating anchor while B stays active in a different section preserves B's old Done neighbors
  anchor = updateActivityNavAnchor(anchor, afterReplyEntries, "B");
  assert.equal(anchor.sectionId, "done");
  // ⇧⌘] advances to C (next Done item), NOT W1 (next Working item)
  assert.equal(stepActivityTab(afterReplyEntries, "B", anchor, 1)?.id, "C");
  // ⇧⌘[ steps back to A (item before B's old Done slot)
  assert.equal(stepActivityTab(afterReplyEntries, "B", anchor, -1)?.id, "A");

  // 3. Even if C also disappears before pressing ⇧⌘], triage anchor skips C and lands on D
  const afterCClosed = afterReplyEntries.filter((e) => e.tab.id !== "C");
  anchor = updateActivityNavAnchor(anchor, afterCClosed, "B");
  assert.equal(stepActivityTab(afterCClosed, "B", anchor, 1)?.id, "D");

  // 4. Once focus actually switches to D, the anchor resets to D's current section and neighbors
  anchor = updateActivityNavAnchor(anchor, afterCClosed, "D");
  assert.equal(anchor.tabId, "D");
  assert.equal(stepActivityTab(afterCClosed, "D", anchor, 1)?.id, "B");

  // 5. buildViewModel exposes activityNavEntries excluding collapsed sections
  const { snap } = makeFixtureSnapshot({ pinnedTabIds: ["t-shell", "t-dev"], activity: true });
  const collapsedWorking = normalizeState({
    pinnedTabIds: ["t-shell", "t-dev"],
    activity: true,
    collapsed: ["status:working"],
  });
  const vm = buildViewModel(snap, collapsedWorking, "");
  assert.deepEqual(
    vm.activityNavEntries.map((e) => [e.sectionId, e.tab.id]),
    [
      ["pinned", "t-shell"],
      ["pinned", "t-dev"],
      ["failed", "t-fail"],
      ["done", "t-eval"],
    ]
  );
});

test("nextTabAfterClose selects next tab in same section, else previous in same section, else adjacent visible tab", () => {
  // 1. Activity view: Needs you [A], Done [B, C, D], Working [W1]
  const actVm = {
    mode: "activity",
    activityNavEntries: [
      { tab: { id: "A", offline: false }, sectionId: "blocked" },
      { tab: { id: "B", offline: false }, sectionId: "done" },
      { tab: { id: "C", offline: false }, sectionId: "done" },
      { tab: { id: "D", offline: false }, sectionId: "done" },
      { tab: { id: "W1", offline: false }, sectionId: "working" },
    ],
  };
  const makeSnap = (activeTabId) => ({
    activeTabId,
    tabsById: new Map(actVm.activityNavEntries.map((e) => [e.tab.id, e.tab])),
  });

  // Middle of Done (C) -> selects next in Done (D)
  assert.equal(nextTabAfterClose(actVm, makeSnap("C"), "C")?.id, "D");
  assert.deepEqual(closeFallbackTabIds(actVm, "C"), ["D", "B", "W1", "A"]);

  // Last in Done (D) -> stays in Done by selecting previous (C), not jumping to Working (W1)
  assert.equal(nextTabAfterClose(actVm, makeSnap("D"), "D")?.id, "C");
  assert.deepEqual(closeFallbackTabIds(actVm, "D"), ["C", "B", "W1", "A"]);

  // Only tab in Needs you (A) -> selects next visible tab below (B)
  assert.equal(nextTabAfterClose(actVm, makeSnap("A"), "A")?.id, "B");

  // Only tab in bottom Working section (W1) -> selects previous visible tab above (D)
  assert.equal(nextTabAfterClose(actVm, makeSnap("W1"), "W1")?.id, "D");

  // Closing a background (non-active) tab does not steal focus
  assert.equal(nextTabAfterClose(actVm, makeSnap("C"), "D"), null);

  // 2. Host view: respects same-space siblings first, then adjacent space in sidebar order
  // Fixture visible layout: Pinned [t-dev], sp-cicd [t-cicd (active), t-shell], sp-remote [t-eval, t-fail]
  const { snap, state } = makeFixtureSnapshot({ activity: false });
  const hostVm = buildViewModel(snap, state, "");
  // Closing t-cicd (first in sp-cicd) -> selects t-shell (next visible tab in sp-cicd)
  assert.equal(nextTabAfterClose(hostVm, snap, "t-cicd")?.id, "t-shell");
  // Closing t-shell (last in sp-cicd) -> stays in sp-cicd (t-cicd)
  assert.equal(nextTabAfterClose(hostVm, { ...snap, activeTabId: "t-shell" }, "t-shell")?.id, "t-cicd");
  // Closing t-dev (only tab in Pinned) -> selects next visible tab right below Pinned (t-cicd)
  assert.equal(nextTabAfterClose(hostVm, { ...snap, activeTabId: "t-dev" }, "t-dev")?.id, "t-cicd");
  // Closing t-fail (last tab overall) -> selects t-eval (previous in sp-remote)
  assert.equal(nextTabAfterClose(hostVm, { ...snap, activeTabId: "t-fail" }, "t-fail")?.id, "t-eval");
});

test("activeTabRevealKeys identifies collapsed ancestor keys across Host, Space, Activity, and Pinned views", () => {
  // Host view: unpinned tab on remote host needs both host:<key> and space:<id>; pinned tab needs sec:pinned
  const { snap: hostSnap, state: hostState } = makeFixtureSnapshot({ activity: false });
  const hostVm = buildViewModel(hostSnap, hostState, "");
  assert.deepEqual(activeTabRevealKeys(hostVm, "t-eval"), ["host:hetzner-devbox", "space:sp-remote"]);
  assert.deepEqual(activeTabRevealKeys(hostVm, "t-cicd"), ["host:local", "space:sp-cicd"]);
  assert.deepEqual(activeTabRevealKeys(hostVm, "t-dev"), ["sec:pinned"]);

  // Space view: unpinned tab needs space:<id>; pinned tab needs sec:pinned
  const { snap: spaceSnap, state: spaceState } = makeFixtureSnapshot({ activity: false, groupBy: "space" });
  const spaceVm = buildViewModel(spaceSnap, spaceState, "");
  assert.deepEqual(activeTabRevealKeys(spaceVm, "t-eval"), ["space:sp-remote"]);
  assert.deepEqual(activeTabRevealKeys(spaceVm, "t-dev"), ["sec:pinned"]);

  // Activity view: tab needs its Activity section key (sec:pinned, sec:working, sec:done, etc.)
  const { snap: actSnap, state: actState } = makeFixtureSnapshot({ activity: true });
  const actVm = buildViewModel(actSnap, actState, "");
  assert.deepEqual(activeTabRevealKeys(actVm, "t-dev"), ["sec:pinned"]);
  assert.deepEqual(activeTabRevealKeys(actVm, "t-cicd"), ["status:working"]);
  assert.deepEqual(activeTabRevealKeys(actVm, "t-eval"), ["status:done"]);
  assert.deepEqual(activeTabRevealKeys(actVm, "missing-tab"), []);
});

test("resolveTabTrailingSlot shares one fixed slot between status indicator and close button", () => {
  // Active tab with a status shows the status indicator (not both status and close), and swaps to close on hover
  assert.equal(resolveTabTrailingSlot({ active: true, hovered: false, status: "working" }), "spinner");
  assert.equal(resolveTabTrailingSlot({ active: true, hovered: true, status: "working" }), "close");
  for (const status of ["blocked", "failed", "done"]) {
    assert.equal(resolveTabTrailingSlot({ active: true, hovered: false, status }), "dot");
    assert.equal(resolveTabTrailingSlot({ active: true, hovered: true, status }), "close");
    assert.equal(resolveTabTrailingSlot({ active: false, hovered: false, status }), "dot");
    assert.equal(resolveTabTrailingSlot({ active: false, hovered: true, status }), "close");
  }

  // Idle tabs: active shows close, inactive reserves a fixed spacer until hovered (preventing width shift)
  assert.equal(resolveTabTrailingSlot({ active: true, hovered: false, status: "idle" }), "close");
  assert.equal(resolveTabTrailingSlot({ active: true, hovered: false, status: null }), "close");
  assert.equal(resolveTabTrailingSlot({ active: false, hovered: false, status: "idle" }), "spacer");
  assert.equal(resolveTabTrailingSlot({ active: false, hovered: false, status: null }), "spacer");
  assert.equal(resolveTabTrailingSlot({ active: false, hovered: true, status: null }), "close");

  // Squeezed ultra-narrow tabs omit the trailing slot entirely
  assert.equal(resolveTabTrailingSlot({ active: true, hovered: true, status: "working", squeeze: true }), "none");
});
