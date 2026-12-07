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

  // 3. Normal Host view still shows Pinned even when showPinnedInActivity is false
  const normalWithActPinnedOff = buildViewModel(
    snap,
    normalizeState({ pinnedTabIds: ["t-shell", "t-dev"], activity: false, showPinnedInActivity: false }),
    ""
  );
  assert.deepEqual(normalWithActPinnedOff.pinnedTabs.map((t) => t.id), ["t-shell", "t-dev"]);
});

test("filtering hides active tab into outsideFilterTab and search highlights substrings", () => {
  const { snap, state } = makeFixtureSnapshot({
    hostsFilter: ["hetzner-devbox"],
  });
  const vm = buildViewModel(snap, state, "");
  assert.equal(vm.outsideFilterTab?.id, "t-cicd");
  assert.equal(vm.nonDefaultFilters, true);

  // Search matches across title/space/host/program and highlights match
  const allState = normalizeState({});
  const searched = buildViewModel(snap, allState, "eval");
  assert.equal(searched.outsideFilterTab?.id, "t-cicd");
  assert.equal(searched.hostSections.length, 1);
  assert.equal(searched.hostSections[0].host.key, "hetzner-devbox");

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
