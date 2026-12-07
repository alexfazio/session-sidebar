import test from "node:test";
import assert from "node:assert/strict";

import {
  LOCAL_HOST_KEY,
  buildSnapshot,
  cleanAgentTitle,
  formatAge,
  formatGitTail,
  formatTabPath,
  formatTabTooltip,
  secondaryTabPanes,
  shortCwd,
  updateHostCache,
} from "../../herdr/mods/session-sidebar/lib/model.js";
import { normalizeState, markTabSeenInState } from "../../herdr/mods/session-sidebar/lib/state.js";

test("cleanAgentTitle strips status glyphs and Codex prefixes while preserving brackets", () => {
  assert.equal(cleanAgentTitle("[ ! ] Fix auth flow"), "Fix auth flow");
  assert.equal(cleanAgentTitle("⠋ - Running tests"), "Running tests");
  assert.equal(cleanAgentTitle("[web] login redirect"), "[web] login redirect");
  assert.equal(cleanAgentTitle("✋ Waiting for approval"), "Waiting for approval");
});

test("formatAge produces concise Herdr-style ages", () => {
  const now = 1_700_000_000_000;
  assert.equal(formatAge(now - 20_000, now), "<1m");
  assert.equal(formatAge(now - 7 * 60_000, now), "7m");
  assert.equal(formatAge(now - 3 * 3600_000, now), "3h");
  assert.equal(formatAge(now - 2 * 86400_000, now), "2d");
  assert.equal(formatAge(null, now), "");
});

test("formatGitTail omits default branches and redundant names", () => {
  assert.equal(formatGitTail("cicd", { name: "cicd", branch: "main", ahead: 0, behind: 0 }), "");
  assert.equal(formatGitTail("cicd", { name: "paradigma", branch: "alexfazio/CICD-623", ahead: 2, behind: 1 }), "paradigma · alexfazio/CICD-623 ↑2 ↓1");
  assert.equal(formatGitTail("herdr-mod", { name: "session-sidebar", branch: "herdr-mod", ahead: 1, behind: 0 }), "session-sidebar ↑1");
});

test("shortCwd collapses local and remote POSIX home prefixes and strips trailing slashes", () => {
  assert.equal(shortCwd("/Users/alex/GitHub/paradigma/staging", "/Users/alex"), "~/GitHub/paradigma/staging");
  assert.equal(shortCwd("/Users/alex/", "/Users/alex"), "~");
  assert.equal(shortCwd("/home/alex/.omp/wt/alex-FLY-2987-9ffcce8", "/Users/alex"), "~/.omp/wt/alex-FLY-2987-9ffcce8");
  assert.equal(shortCwd("/home/alex", "/Users/alex"), "~");
  assert.equal(shortCwd("/Users/remote/work/app/", ""), "~/work/app");
  assert.equal(shortCwd("/repo/paradigma/", "/Users/alex"), "/repo/paradigma");
  assert.equal(shortCwd("/", "/Users/alex"), "/");
  assert.equal(shortCwd("~/bench", "/Users/alex"), "~/bench");
  assert.equal(shortCwd("", "/Users/alex"), "");
});

test("formatTabPath returns shortened working directory unless title already includes a path", () => {
  assert.equal(
    formatTabPath({ title: "FLY-4335", folder: "/home/alex/.omp/wt/alex-FLY-2987-9ffcce8" }, "/Users/alex"),
    "~/.omp/wt/alex-FLY-2987-9ffcce8"
  );
  assert.equal(
    formatTabPath({ title: "DEV-1435", folder: "/Users/alex/GitHub/paradigma/staging" }, "/Users/alex"),
    "~/GitHub/paradigma/staging"
  );
  assert.equal(
    formatTabPath({ title: "Antigravity ~/GitHub/paradigma/staging", folder: "/Users/alex/GitHub/paradigma/staging" }, "/Users/alex"),
    ""
  );
  assert.equal(
    formatTabPath({ title: "/repo/paradigma", folder: "/repo/paradigma" }, "/Users/alex"),
    ""
  );
  assert.equal(formatTabPath({ title: "~", folder: "/Users/alex" }, "/Users/alex"), "");
  assert.equal(formatTabPath({ title: "zsh", folder: "/Users/alex" }, "/Users/alex"), "~");
  assert.equal(formatTabPath({ title: "CICD-430", folder: "" }, "/Users/alex"), "");
});

test("buildSnapshot normalizes multi-pane tabs, error -> failed status, seen clearing, and flat space order", () => {
  const now = 1_700_000_000_000;
  const rawSpaces = [
    {
      id: "sp-main", index: 1, name: "paradigma", named: true, folder: "/repo/paradigma",
      machine: null, branch: "staging", active: true, status: "blocked",
      tabs: [
        { id: "tab-split", index: 1, name: "1", named: false, active: true, status: "blocked", panes: 2, zoomed: false, settled: false, settled_at: null, changed_at: now - 120_000, working_since: null },
        { id: "tab-err", index: 2, name: "ABI check", named: true, active: false, status: "idle", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 300_000, working_since: null },
        { id: "tab-done", index: 3, name: "Release notes", named: true, active: false, status: "done", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 600_000, working_since: null },
      ],
    },
    {
      id: "sp-other", index: 2, name: "other", named: true, folder: "/repo/other",
      machine: null, branch: "main", active: false, status: "idle",
      tabs: [],
    },
    {
      id: "sp-wt", index: 3, name: "CICD-623", named: true, folder: "/repo/wt/CICD-623",
      machine: null, branch: "CICD-623", active: false, status: "working",
      tabs: [
        { id: "tab-wt", index: 1, name: "Watch reviews", named: true, active: true, status: "working", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 60_000, working_since: now - 60_000 },
      ],
    },
  ];
  const rawPanes = [
    { pane: "p1", terminal: "t1", tab: "tab-split", title: "✋ Approve migration", name: null, cwd: "/repo/paradigma", branch: "staging", status: "blocked", app: "claude", program: { key: "claude", name: "Claude Code", icon: "icons/claude.svg", tint: false, agent: true, shell: false }, focused: true, zoomed: false },
    { pane: "p2", terminal: "t2", tab: "tab-split", title: "tail -f ledger", name: "logs", cwd: "/repo/paradigma", branch: "staging", status: "working", app: null, program: { key: "shell", name: "zsh", icon: "icons/shell.svg", tint: true, agent: false, shell: true }, focused: false, zoomed: false },
    { pane: "p3", terminal: "t3", tab: "tab-err", title: "cargo check", name: null, cwd: "/repo/paradigma", branch: "staging", status: "idle", app: "codex", program: { key: "codex", name: "Codex", icon: "icons/codex.svg", tint: false, agent: true, shell: false }, focused: false, zoomed: false },
    { pane: "p4", terminal: "t4", tab: "tab-done", title: "Drafted v0.3.0", name: null, cwd: "/repo/paradigma", branch: "staging", status: "done", app: "pi", program: { key: "pi", name: "Pi", icon: "icons/pi.svg", tint: true, agent: true, shell: false }, focused: false, zoomed: false },
    { pane: "p5", terminal: "t5", tab: "tab-wt", title: "Checking 13/20 reviews", name: null, cwd: "/repo/wt/CICD-623", branch: "CICD-623", status: "working", app: "pi", program: { key: "pi", name: "Pi", icon: "icons/pi.svg", tint: true, agent: true, shell: false }, focused: false, zoomed: false },
  ];
  const rawAgents = [
    { address: "t1", pane: "p1", space: "sp-main", space_name: "paradigma", tab: "tab-split", tab_index: 1, tab_name: "1", status: "blocked", since: now - 120_000, app: "claude", program: rawPanes[0].program, title: rawPanes[0].title, pane_name: null, seq: 10, pinned: true, focused: true },
    { address: "t3", pane: "p3", space: "sp-main", space_name: "paradigma", tab: "tab-err", tab_index: 2, tab_name: "ABI check", status: "idle", since: now - 300_000, app: "codex", program: rawPanes[2].program, title: rawPanes[2].title, pane_name: null, seq: 8, pinned: false, focused: false },
    { address: "t4", pane: "p4", space: "sp-main", space_name: "paradigma", tab: "tab-done", tab_index: 3, tab_name: "Release notes", status: "done", since: now - 600_000, app: "pi", program: rawPanes[3].program, title: rawPanes[3].title, pane_name: null, seq: 7, pinned: false, focused: false },
    { address: "t5", pane: "p5", space: "sp-wt", space_name: "CICD-623", tab: "tab-wt", tab_index: 1, tab_name: "Watch reviews", status: "working", since: now - 60_000, app: "pi", program: rawPanes[4].program, title: rawPanes[4].title, pane_name: null, seq: 11, pinned: false, focused: false },
  ];
  const rawTerminals = [
    { address: "t1", state: "live", status: "blocked", report: { message: "Waiting for schema approval" } },
    { address: "t3", state: "live", status: "error", report: { message: "exit code 101" } },
    { address: "t4", state: "live", status: "done" },
    { address: "t5", state: "live", status: "working" },
  ];
  const gitByKey = {
    [JSON.stringify([null, "/repo/paradigma"])]: { name: "paradigma", branch: "staging", ahead: 1, behind: 0, repo: JSON.stringify([null, "/repo/paradigma/.git"]), linked: false },
    [JSON.stringify([null, "/repo/wt/CICD-623"])]: { name: "paradigma", branch: "CICD-623", ahead: 0, behind: 0, repo: JSON.stringify([null, "/repo/paradigma/.git"]), linked: true },
  };

  let state = normalizeState(null);
  // Mark tab-done as seen at its updatedAt -> displayed status becomes idle
  state = markTabSeenInState(state, "tab-done", "done", now - 600_000);

  const snap = buildSnapshot({
    spaces: rawSpaces,
    panes: rawPanes,
    agents: rawAgents,
    terminals: rawTerminals,
    machines: [{ name: null, layout: "ready" }],
    coreMachines: [],
    focused: { space: "sp-main", tab: "tab-split", pane: "p1", terminal: "t1" },
    gitByKey,
    spaceColors: { "sp-main": "ansi4", "sp-wt": "ansi6" },
    state,
    hostCache: {},
    now,
  });

  // Spaces stay flat in original order with no git-worktree nesting or reordering
  assert.deepEqual(snap.spaces.map((s) => s.id), ["sp-main", "sp-other", "sp-wt"]);
  assert.equal("worktree" in snap.spaces[2], false);

  // Unnamed split tab adopts cleaned telling agent title, keeps 2 panes, picks up report.message & agent pin
  const splitTab = snap.tabsById.get("tab-split");
  assert.equal(splitTab.title, "Approve migration");
  assert.equal(splitTab.panes.length, 2);
  assert.equal(splitTab.status, "blocked");
  assert.equal(splitTab.summary, "Waiting for schema approval");
  assert.equal(splitTab.agentPinned, true);
  assert.equal(splitTab.displayPath, "/repo/paradigma");
  assert.deepEqual(secondaryTabPanes(splitTab).map((p) => p.id), ["p2"]);
  assert.equal(
    formatTabTooltip(splitTab),
    "paradigma · Approve migration · 2 panes: Approve migration, logs"
  );

  // Raw terminal status "error" becomes distinct "failed" status
  const errTab = snap.tabsById.get("tab-err");
  assert.equal(errTab.status, "failed");
  assert.equal(errTab.summary, "exit code 101");
  assert.deepEqual(secondaryTabPanes(errTab), []);
  assert.equal(formatTabTooltip(errTab), "paradigma · ABI check");

  // Seen "done" tab displays as "idle" while keeping rawStatus "done"
  const doneTab = snap.tabsById.get("tab-done");
  assert.equal(doneTab.rawStatus, "done");
  assert.equal(doneTab.status, "idle");

  // 3-pane remote tab excludes leadPane by id and includes host + all pane names in tooltip
  const tripleTab = {
    spaceName: "fw-repos",
    title: "FLY-3897",
    machine: "mbp",
    leadPane: { id: "b", title: "FLY-3897" },
    panes: [
      { id: "a", title: "zsh" },
      { id: "b", title: "FLY-3897" },
      { id: "c", title: "Yazi: flywheel" },
    ],
  };
  assert.deepEqual(secondaryTabPanes(tripleTab).map((p) => p.id), ["a", "c"]);
  assert.equal(
    formatTabTooltip(tripleTab),
    "fw-repos · FLY-3897 · mbp · 3 panes: zsh, FLY-3897, Yazi: flywheel"
  );
});

test("updateHostCache and buildSnapshot preserve dimmed cached spaces/tabs for unreachable remote hosts", () => {
  const now = 1_700_000_000_000;
  const liveSnap = buildSnapshot({
    spaces: [
      { id: "gpu/sp1", index: 1, name: "kyoto-bench", named: true, folder: "~/bench", machine: "gpu-box-02", branch: "main", active: false, status: "idle", tabs: [{ id: "gpu/t1", index: 1, name: "Throughput", named: true, active: true, status: "idle", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 60_000, working_since: null }] },
    ],
    panes: [
      { pane: "gpu/p1", terminal: "gpu/term1", tab: "gpu/t1", title: "bash", name: null, cwd: "~/bench", branch: "main", status: null, app: null, program: { key: "shell", name: "bash", icon: "icons/shell.svg", tint: true, agent: false, shell: true }, focused: false, zoomed: false },
    ],
    agents: [],
    terminals: [],
    machines: [{ name: null, layout: "ready" }, { name: "gpu-box-02", layout: "ready" }],
    coreMachines: [{ name: "gpu-box-02", state: "connected", target: "gpu-box-02" }],
    focused: null,
    gitByKey: {},
    spaceColors: { "gpu/sp1": "ansi2" },
    state: normalizeState(null),
    hostCache: {},
    now,
  });

  const cache = updateHostCache({}, liveSnap, now);
  assert.ok(cache["gpu-box-02"]);
  assert.equal(cache["gpu-box-02"].spaces.length, 1);

  // Now gpu-box-02 disconnects and disappears from live spaces()
  const offlineSnap = buildSnapshot({
    spaces: [],
    panes: [],
    agents: [],
    terminals: [],
    machines: [{ name: null, layout: "ready" }, { name: "gpu-box-02", layout: "unavailable" }],
    coreMachines: [{ name: "gpu-box-02", state: "unreachable", target: "gpu-box-02" }],
    focused: null,
    gitByKey: {},
    spaceColors: {},
    state: normalizeState(null),
    hostCache: cache,
    now: now + 30_000,
  });

  const remoteHost = offlineSnap.hosts.find((h) => h.key === "gpu-box-02");
  assert.equal(remoteHost.online, false);
  assert.equal(offlineSnap.spaces.length, 1);
  assert.equal(offlineSnap.spaces[0].offline, true);
  assert.equal(offlineSnap.tabsById.get("gpu/t1").offline, true);
  assert.equal(offlineSnap.tabsById.get("gpu/t1").displayPath, "~/bench");
  assert.equal(offlineSnap.hosts[0].key, LOCAL_HOST_KEY);
});

test("buildSnapshot keeps Done tabs in Done while hc still reports done, until agent changes state, finishes, or Mark seen", () => {
  const now = 1_700_000_000_000;
  const piProg = { key: "pi", name: "Pi", icon: "icons/pi.svg", tint: true, agent: true, shell: false };
  const baseArgs = {
    spaces: [
      {
        id: "sp1", index: 1, name: "cicd", named: true, folder: "/repo/cicd",
        machine: null, branch: "main", active: true, status: "idle",
        tabs: [
          { id: "t-viewed-done", index: 1, name: "CICD-732", named: true, active: true, status: "idle", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 120_000, working_since: null },
          { id: "t-finished-done", index: 2, name: "Old exited", named: true, active: false, status: "idle", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 300_000, working_since: null },
          { id: "t-now-working", index: 3, name: "Replied", named: true, active: false, status: "working", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 10_000, working_since: now - 10_000 },
        ],
      },
    ],
    panes: [
      // Herdr App demoted pane.status & agent.status to "idle" on focus, but hc terminal still reports "done"
      { pane: "p1", terminal: "term1", tab: "t-viewed-done", title: "Wrap-up complete", name: null, cwd: "/repo/cicd", branch: "main", status: "idle", app: "pi", program: piProg, focused: true, zoomed: false },
      { pane: "p2", terminal: "term2", tab: "t-finished-done", title: "Done earlier", name: null, cwd: "/repo/cicd", branch: "main", status: "idle", app: "pi", program: piProg, focused: false, zoomed: false },
      { pane: "p3", terminal: "term3", tab: "t-now-working", title: "Running wrap-up", name: null, cwd: "/repo/cicd", branch: "main", status: "working", app: "pi", program: piProg, focused: false, zoomed: false },
    ],
    agents: [
      { address: "term1", pane: "p1", space: "sp1", space_name: "cicd", tab: "t-viewed-done", tab_index: 1, tab_name: "CICD-732", status: "idle", since: now - 120_000, app: "pi", program: piProg, title: "Wrap-up complete", pane_name: null, seq: 5, pinned: false, focused: true },
      { address: "term2", pane: "p2", space: "sp1", space_name: "cicd", tab: "t-finished-done", tab_index: 2, tab_name: "Old exited", status: "idle", since: now - 300_000, app: "pi", program: piProg, title: "Done earlier", pane_name: null, seq: 4, pinned: false, focused: false },
      { address: "term3", pane: "p3", space: "sp1", space_name: "cicd", tab: "t-now-working", tab_index: 3, tab_name: "Replied", status: "working", since: now - 10_000, app: "pi", program: piProg, title: "Running wrap-up", pane_name: null, seq: 6, pinned: false, focused: false },
    ],
    terminals: [
      { address: "term1", state: "live", status: "done", status_ms: now - 120_000 },
      { address: "term2", state: "finished", status: "done", status_ms: now - 300_000 },
      { address: "term3", state: "live", status: "working", status_ms: now - 10_000 },
    ],
    machines: [{ name: null, layout: "ready" }],
    coreMachines: [],
    focused: { space: "sp1", tab: "t-viewed-done", pane: "p1", terminal: "term1" },
    gitByKey: {},
    spaceColors: { sp1: "ansi4" },
    hostCache: {},
    now,
  };

  // 1. Focusing a Done tab keeps it in Done while hc reports live "done"
  const snapLive = buildSnapshot({ ...baseArgs, state: normalizeState(null) });
  assert.equal(snapLive.tabsById.get("t-viewed-done").status, "done");
  assert.equal(snapLive.tabsById.get("t-viewed-done").rawStatus, "done");
  // Finished terminal does not stay stuck in Done
  assert.equal(snapLive.tabsById.get("t-finished-done").status, "idle");
  // Tab that started working again moves to Working
  assert.equal(snapLive.tabsById.get("t-now-working").status, "working");

  // 2. Explicit Mark seen (⌘⇧M) demotes the Done tab to Idle until a newer completion arrives
  const seenState = markTabSeenInState(normalizeState(null), "t-viewed-done", "done", now - 120_000);
  const snapSeen = buildSnapshot({ ...baseArgs, state: seenState });
  assert.equal(snapSeen.tabsById.get("t-viewed-done").status, "idle");

  // 3. A newer completion timestamp brings it back into Done automatically
  const snapNewTurn = buildSnapshot({
    ...baseArgs,
    agents: baseArgs.agents.map((a) => (a.address === "term1" ? { ...a, since: now - 5_000 } : a)),
    terminals: baseArgs.terminals.map((tm) => (tm.address === "term1" ? { ...tm, status_ms: now - 5_000 } : tm)),
    state: seenState,
  });
  assert.equal(snapNewTurn.tabsById.get("t-viewed-done").status, "done");
});
