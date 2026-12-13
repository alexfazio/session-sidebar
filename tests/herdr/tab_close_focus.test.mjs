import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { buildSnapshot } from "../../herdr/mods/session-sidebar/lib/model.js";
import { normalizeState } from "../../herdr/mods/session-sidebar/lib/state.js";
import {
  buildViewModel,
  closeFallbackTabIds,
  nextTabAfterClose,
  updateActivityNavAnchor,
} from "../../herdr/mods/session-sidebar/lib/view_model.js";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");

function buildMatrixFixture({
  spacesSpec,
  activeTabId,
  stateOverrides = {},
  query = "",
  now = 1_797_160_000_000,
}) {
  const progPi = { key: "pi", name: "Pi", icon: "icons/pi.svg", tint: true, agent: true, shell: false };
  const progShell = { key: "shell", name: "zsh", icon: "icons/shell.svg", tint: true, agent: false, shell: true };

  const rawSpaces = [];
  const rawPanes = [];
  const rawAgents = [];
  const rawTerminals = [];
  const machinesSeen = new Map([[null, { name: null, layout: "ready" }]]);
  const coreMachines = [];

  let paneSeq = 1;
  let agentSeq = 1;
  for (let si = 0; si < spacesSpec.length; si++) {
    const sp = spacesSpec[si];
    const machine = sp.machine ?? null;
    if (machine && !machinesSeen.has(machine)) {
      machinesSeen.set(machine, { name: machine, layout: sp.offline ? "unavailable" : "ready" });
      coreMachines.push({ name: machine, state: sp.offline ? "unreachable" : "connected", target: machine });
    }
    const tabs = [];
    for (let ti = 0; ti < sp.tabs.length; ti++) {
      const tb = sp.tabs[ti];
      const paneId = `p-${paneSeq++}`;
      const termAddr = machine ? `${machine}/term-${paneSeq}` : `term-${paneSeq}`;
      const isShell = tb.shell === true;
      tabs.push({
        id: tb.id,
        index: ti + 1,
        name: tb.name ?? tb.id,
        named: true,
        active: tb.id === activeTabId,
        status: tb.status ?? "idle",
        panes: tb.panes ?? 1,
        zoomed: false,
        settled: Boolean(tb.settled),
        settled_at: tb.settled ? now - 60_000 : null,
        changed_at: now - (ti + 1) * 60_000,
        working_since: tb.status === "working" ? now - 30_000 : null,
      });
      if (!tb.offline && !sp.offline) {
        rawPanes.push({
          pane: paneId,
          terminal: termAddr,
          tab: tb.id,
          title: tb.title ?? tb.name ?? tb.id,
          name: null,
          cwd: `~/${sp.name ?? sp.id}`,
          branch: "main",
          status: tb.status ?? "idle",
          app: isShell ? null : "pi",
          program: isShell ? progShell : progPi,
          focused: tb.id === activeTabId,
          zoomed: false,
        });
        rawTerminals.push({
          address: termAddr,
          state: "live",
          status: tb.status ?? "idle",
          created_ms: now - (si * 10 + ti + 1) * 60_000,
        });
        if (!isShell) {
          rawAgents.push({
            address: termAddr,
            pane: paneId,
            space: sp.id,
            space_name: sp.name ?? sp.id,
            tab: tb.id,
            status: tb.status ?? "idle",
            since: now - (ti + 1) * 60_000,
            program: progPi,
            title: tb.title ?? tb.name ?? tb.id,
            seq: agentSeq++,
            pinned: Boolean(tb.pinned),
            focused: tb.id === activeTabId,
          });
        }
      }
    }
    if (!sp.offline) {
      rawSpaces.push({
        id: sp.id,
        index: si + 1,
        name: sp.name ?? sp.id,
        named: true,
        folder: `~/${sp.name ?? sp.id}`,
        machine,
        branch: "main",
        active: sp.tabs.some((tb) => tb.id === activeTabId),
        status: sp.tabs[0]?.status ?? "idle",
        tabs,
      });
    }
  }

  const activeSpace = rawSpaces.find((s) => s.tabs.some((t) => t.id === activeTabId)) ?? rawSpaces[0];
  const activePane = rawPanes.find((p) => p.tab === activeTabId) ?? rawPanes[0];
  const state = normalizeState(stateOverrides);
  const snap = buildSnapshot({
    spaces: rawSpaces,
    panes: rawPanes,
    agents: rawAgents,
    terminals: rawTerminals,
    machines: [...machinesSeen.values()],
    coreMachines,
    focused: {
      space: activeSpace?.id ?? null,
      tab: activeTabId,
      pane: activePane?.pane ?? null,
      terminal: activePane?.terminal ?? null,
    },
    gitByKey: {},
    spaceColors: {},
    state,
    hostCache: {},
    now,
  });

  // Mark explicitly offline tabs (e.g. cached/unavailable tab inside a space) for offline-skip coverage
  for (const sp of spacesSpec) {
    for (const tb of sp.tabs) {
      if (tb.offline && snap.tabsById.has(tb.id)) {
        snap.tabsById.get(tb.id).offline = true;
      }
    }
  }

  const vm = buildViewModel(snap, state, query);
  return { snap, state, vm };
}

test("reproduces reported bug: closing idle zsh in misc under Activity By Tab stays in misc (DEV-1564), never jumps to remote fw-repos", () => {
  // Exact scenario from capture frames #4-#6:
  // misc: [CICD-812 (done), DEV-1563 (done), DEV-1564 (working), zsh (idle, active)]
  // fw-repos (mbp): [FLY-3530 (idle), FLY-3525 (working)]
  const spacesSpec = [
    {
      id: "sp-misc",
      name: "misc",
      machine: null,
      tabs: [
        { id: "t-812", name: "CICD-812", status: "done" },
        { id: "t-1563", name: "DEV-1563", status: "done" },
        { id: "t-1564", name: "DEV-1564", status: "working" },
        { id: "t-zsh", name: "zsh", status: "idle", shell: true },
      ],
    },
    {
      id: "sp-mbp",
      name: "fw-repos",
      machine: "mbp",
      tabs: [
        { id: "t-3530", name: "FLY-3530", status: "idle" },
        { id: "t-3525", name: "FLY-3525", status: "working" },
      ],
    },
  ];

  const { snap, vm } = buildMatrixFixture({
    spacesSpec,
    activeTabId: "t-zsh",
    stateOverrides: { activity: true, activityLayout: "tab" },
  });

  // Closing rightmost tab t-zsh in misc MUST select previous tab in misc (DEV-1564), NOT FLY-3530 in fw-repos!
  const next = nextTabAfterClose(vm, snap, "t-zsh");
  assert.equal(next?.id, "t-1564");
  assert.equal(next?.spaceId, "sp-misc");

  // Full fallback order puts ALL misc siblings (leftward: 1564, 1563, 812) strictly before any remote tab!
  const fb = closeFallbackTabIds(vm, "t-zsh", null, snap);
  assert.deepEqual(fb.slice(0, 3), ["t-1564", "t-1563", "t-812"]);
});

test("universal Space-first invariant across all 5 view modes x 4 tab positions x mixed sibling states (0 cross-Space counterexamples)", () => {
  const modes = [
    { label: "Host", state: { activity: false, groupBy: "host" } },
    { label: "Space", state: { activity: false, groupBy: "space" } },
    { label: "Activity By Tab", state: { activity: true, activityLayout: "tab" } },
    { label: "Activity By Space", state: { activity: true, activityLayout: "space" } },
    { label: "None (flat)", state: { activity: false, groupBy: "none", sortBy: "created" } },
  ];

  const siblingScenarios = [
    {
      name: "different Activity statuses",
      stateExtra: {},
      query: "",
      tabs: [
        { id: "s1", status: "blocked" },
        { id: "s2", status: "working" },
        { id: "s3", status: "done" },
        { id: "s4", status: "idle", shell: true },
      ],
    },
    {
      name: "siblings Pinned out of space list",
      stateExtra: { pinnedTabIds: ["s1", "s3"] },
      query: "",
      tabs: [
        { id: "s1", status: "done", pinned: true },
        { id: "s2", status: "working" },
        { id: "s3", status: "blocked", pinned: true },
        { id: "s4", status: "idle" },
      ],
    },
    {
      name: "siblings settled or collapsed in sidebar",
      stateExtra: { collapsed: ["space:sp-main", "host:local", "sec:done", "sec:idle"] },
      query: "",
      tabs: [
        { id: "s1", status: "done", settled: true },
        { id: "s2", status: "working" },
        { id: "s3", status: "idle", settled: true },
        { id: "s4", status: "done" },
      ],
    },
    {
      name: "siblings hidden by active search filter",
      stateExtra: {},
      query: "needle",
      tabs: [
        { id: "s1", name: "other-one", status: "done" },
        { id: "s2", name: "needle-match", status: "working" },
        { id: "s3", name: "other-two", status: "idle" },
      ],
    },
    {
      name: "siblings hidden by status filter",
      stateExtra: { statuses: ["blocked"] },
      query: "",
      tabs: [
        { id: "s1", status: "done" },
        { id: "s2", status: "blocked" },
        { id: "s3", status: "idle" },
      ],
    },
  ];

  for (const mode of modes) {
    for (const scen of siblingScenarios) {
      const spacesSpec = [
        { id: "sp-main", name: "main-space", machine: null, tabs: scen.tabs },
        {
          id: "sp-other",
          name: "other-space",
          machine: "mbp",
          tabs: [
            { id: "o1", name: "needle-other", status: "blocked" },
            { id: "o2", name: "needle-idle", status: "idle" },
          ],
        },
      ];

      for (let i = 0; i < scen.tabs.length; i++) {
        const closing = scen.tabs[i];
        const expectedId = i + 1 < scen.tabs.length ? scen.tabs[i + 1].id : scen.tabs[i - 1].id;
        const { snap, vm } = buildMatrixFixture({
          spacesSpec,
          activeTabId: closing.id,
          stateOverrides: { ...mode.state, ...scen.stateExtra },
          query: scen.query,
        });

        const anchor = (vm.mode === "activity" || vm.mode === "status")
          ? updateActivityNavAnchor(null, vm.activityNavEntries, closing.id)
          : null;

        // Explicit close (nextTabAfterClose)
        const chosen = nextTabAfterClose(vm, snap, closing.id, anchor);
        assert.equal(
          chosen?.id,
          expectedId,
          `[${mode.label} | ${scen.name} | pos=${i}/${scen.tabs.length}] expected ${expectedId}, got ${chosen?.id}`
        );
        assert.equal(chosen?.spaceId, "sp-main", `[${mode.label} | ${scen.name}] jumped out of sp-main!`);

        // Implicit close track (closeFallbackTabIds used by lastActiveCloseTrack) MUST pick exact same tab
        const fb = closeFallbackTabIds(vm, closing.id, anchor, snap);
        assert.equal(fb[0], expectedId, `[${mode.label} | ${scen.name}] implicit fallback mismatch`);

        // Closing a background tab NEVER steals focus
        const bgId = scen.tabs[(i + 1) % scen.tabs.length].id;
        assert.equal(nextTabAfterClose(vm, snap, bgId, anchor), null);
      }
    }
  }
});

test("skips offline siblings in Space and falls back cleanly when closing the last live tab in a Space", () => {
  // 1. Offline right neighbor is skipped in favor of next live right neighbor, else live left neighbor
  const { snap: s1, vm: vm1 } = buildMatrixFixture({
    spacesSpec: [
      {
        id: "sp-mix",
        name: "mix",
        tabs: [
          { id: "m1", status: "done" },
          { id: "m2", status: "working" },
          { id: "m3", status: "idle", offline: true },
        ],
      },
      {
        id: "sp-next",
        name: "next",
        tabs: [{ id: "n1", status: "working" }],
      },
    ],
    activeTabId: "m2",
    stateOverrides: { activity: true, activityLayout: "tab" },
  });
  // Right neighbor m3 is offline -> picks left live neighbor m1 (stays in sp-mix!)
  assert.equal(nextTabAfterClose(vm1, s1, "m2")?.id, "m1");

  // 2. Only live tab in sp-solo -> leaves Space and follows Activity triage order cleanly
  const { snap: s2, vm: vm2 } = buildMatrixFixture({
    spacesSpec: [
      { id: "sp-solo", name: "solo", tabs: [{ id: "solo-1", status: "blocked" }] },
      {
        id: "sp-other",
        name: "other",
        tabs: [
          { id: "oth-blocked", status: "blocked" },
          { id: "oth-idle", status: "idle" },
        ],
      },
    ],
    activeTabId: "solo-1",
    stateOverrides: { activity: true, activityLayout: "tab" },
  });
  assert.equal(nextTabAfterClose(vm2, s2, "solo-1")?.id, "oth-blocked");
});

test("batch multi-tab close (excludeIds) skips all tabs in the closing batch and stays in Space when any survivor remains", () => {
  const { snap, vm } = buildMatrixFixture({
    spacesSpec: [
      {
        id: "sp-batch",
        name: "batch",
        tabs: [
          { id: "b1", status: "working" },
          { id: "b2", status: "working" },
          { id: "b3", status: "done" },
        ],
      },
      { id: "sp-other", name: "other", tabs: [{ id: "o1", status: "working" }] },
    ],
    activeTabId: "b1",
    stateOverrides: { activity: true, activityLayout: "tab" },
  });

  // Closing [b1, b2] together skips b2 and selects surviving sibling b3 in sp-batch
  const survivor = nextTabAfterClose(vm, snap, "b1", null, new Set(["b1", "b2"]));
  assert.equal(survivor?.id, "b3");

  // Closing all tabs [b1, b2, b3] in sp-batch falls back to o1 in sp-other
  const afterAll = nextTabAfterClose(vm, snap, "b1", null, new Set(["b1", "b2", "b3"]));
  assert.equal(afterAll?.id, "o1");
});

test("all 7 close entrypoints route through unified Space-first close logic without bypassing it", () => {
  const actionsSrc = fs.readFileSync(path.join(ROOT, "herdr/mods/session-sidebar/ui/actions.js"), "utf8");
  const bodySrc = fs.readFileSync(path.join(ROOT, "herdr/mods/session-sidebar/ui/body.js"), "utf8");
  const tabsSrc = fs.readFileSync(path.join(ROOT, "herdr/mods/session-sidebar/ui/tabs.js"), "utf8");
  const paneSrc = fs.readFileSync(path.join(ROOT, "herdr/mods/session-sidebar/ui/pane_header.js"), "utf8");
  const cardSrc = fs.readFileSync(path.join(ROOT, "herdr/mods/session-sidebar/ui/space_card.js"), "utf8");
  const overlaysSrc = fs.readFileSync(path.join(ROOT, "herdr/mods/session-sidebar/ui/overlays.js"), "utf8");

  // Explicit close paths go through closeTabWithConfirm / closeTabNow
  assert.ok(tabsSrc.includes("closeTabWithConfirm("));
  assert.ok(paneSrc.includes("closeTabWithConfirm("));
  assert.ok(cardSrc.includes("closeTabWithConfirm("));
  assert.ok(bodySrc.includes("closeTabWithConfirm("));
  assert.ok(overlaysSrc.includes("closeTabWithConfirm("));
  assert.ok(actionsSrc.includes("nextTabAfterClose("));

  // Implicit exit recovery passes snapshot into closeFallbackTabIds so Space-first always applies
  assert.ok(bodySrc.includes("closeFallbackTabIds(vm, activeTabNow.id, this.activityNavAnchor, snap)"));

  // Confirm-dialog multi-tab close computes survivor excluding the entire closing batch
  assert.ok(overlaysSrc.includes("nextTabAfterClose("));
  assert.ok(overlaysSrc.includes("excludeIds"));
});
