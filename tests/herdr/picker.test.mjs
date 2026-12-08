import test from "node:test";
import assert from "node:assert/strict";

import { buildSnapshot } from "../../herdr/mods/session-sidebar/lib/model.js";
import { normalizeState } from "../../herdr/mods/session-sidebar/lib/state.js";
import { buildPickerRows, initialPickerIndex } from "../../herdr/mods/session-sidebar/lib/picker_model.js";

function makePickerSnapshot() {
  const now = 1_700_000_000_000;
  const rawSpaces = [
    {
      id: "sp-quiet", index: 1, name: "notes", named: true, folder: "~/notes", machine: null, branch: "main", active: false, status: null,
      tabs: [
        { id: "t-quiet", index: 1, name: "scratch", named: true, active: true, status: null, panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 600_000, working_since: null },
      ],
    },
    {
      id: "sp-work", index: 2, name: "wayfinder", named: true, folder: "~/wayfinder", machine: null, branch: "main", active: true, status: "working",
      tabs: [
        { id: "t-work", index: 1, name: "DEV-1435", named: true, active: true, status: "working", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 60_000, working_since: now - 60_000 },
      ],
    },
    {
      id: "sp-blocked", index: 3, name: "cicd", named: true, folder: "~/cicd", machine: "mbp", branch: "feat/ci", active: false, status: "blocked",
      tabs: [
        { id: "t-blocked", index: 1, name: "FLY-4289", named: true, active: true, status: "blocked", panes: 1, zoomed: false, settled: false, settled_at: null, changed_at: now - 30_000, working_since: null },
      ],
    },
  ];
  const rawPanes = [
    { pane: "p1", terminal: "term1", tab: "t-quiet", title: "zsh", name: null, cwd: "~/notes", branch: "main", status: null, app: null, program: { key: "shell", name: "zsh", icon: "icons/shell.svg", tint: true, agent: false, shell: true }, focused: false, zoomed: false },
    { pane: "p2", terminal: "term2", tab: "t-work", title: "Working on UI", name: null, cwd: "~/wayfinder", branch: "main", status: "working", app: "pi", program: { key: "pi", name: "oh-my-pi", icon: "icons/pi.svg", tint: true, agent: true, shell: false }, focused: true, zoomed: false },
    { pane: "p3", terminal: "mbp/term3", tab: "t-blocked", title: "Waiting for answer", name: null, cwd: "~/cicd", branch: "feat/ci", status: "blocked", app: "pi", program: { key: "pi", name: "oh-my-pi", icon: "icons/pi.svg", tint: true, agent: true, shell: false }, focused: false, zoomed: false },
  ];
  const rawAgents = [
    { address: "term2", pane: "p2", space: "sp-work", space_name: "wayfinder", tab: "t-work", tab_index: 1, tab_name: "DEV-1435", status: "working", since: now - 60_000, app: "pi", program: rawPanes[1].program, title: rawPanes[1].title, pane_name: null, seq: 2, pinned: false, focused: true },
    { address: "mbp/term3", pane: "p3", space: "sp-blocked", space_name: "cicd", tab: "t-blocked", tab_index: 1, tab_name: "FLY-4289", status: "blocked", since: now - 30_000, app: "pi", program: rawPanes[2].program, title: rawPanes[2].title, pane_name: null, seq: 3, pinned: false, focused: false },
  ];
  const rawTerminals = [
    { address: "term1", state: "live", status: null },
    { address: "term2", state: "live", status: "working" },
    { address: "term2-sub", parent: "term2", state: "live", status: "working" },
    { address: "mbp/term3", state: "live", status: "blocked" },
  ];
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
    focused: { space: "sp-work", tab: "t-work", pane: "p2", terminal: "term2" },
    state: normalizeState(null),
    now,
  });
  return { snap, rawTerminals };
}

test("buildPickerRows prioritizes blocked spaces, folds quiet spaces until expanded or filtered, and appends new-work rows", () => {
  const { snap, rawTerminals } = makePickerSnapshot();

  const folded = buildPickerRows(snap, rawTerminals, {
    query: "",
    showEarlier: false,
    connectedMachines: ["mbp"],
  });
  assert.deepEqual(
    folded.map((r) => (r.kind === "head" ? `head:${r.space.name}` : r.kind === "tab" ? `tab:${r.tab.id}:${r.team}` : r.kind === "space" ? `space:${r.machine ?? "local"}` : r.kind)),
    [
      "head:cicd",
      "tab:t-blocked:0",
      "head:wayfinder",
      "tab:t-work:1",
      "earlier",
      "new",
      "space:local",
      "space:mbp",
    ]
  );

  // Opens pre-selected on the currently active tab
  const pickable = folded.filter((r) => r.kind !== "head");
  assert.equal(pickable[initialPickerIndex(pickable, "")].tab.id, "t-work");

  // Expanding Earlier shows quiet spaces
  const expanded = buildPickerRows(snap, rawTerminals, {
    query: "",
    showEarlier: true,
    connectedMachines: ["mbp"],
  });
  assert.equal(expanded.some((r) => r.kind === "tab" && r.tab.id === "t-quiet"), true);

  // Typing a query filters across quiet spaces too and selects first matching tab
  const filtered = buildPickerRows(snap, rawTerminals, {
    query: "scratch",
    showEarlier: false,
    connectedMachines: ["mbp"],
  });
  const filteredTabs = filtered.filter((r) => r.kind === "tab");
  assert.deepEqual(filteredTabs.map((r) => r.tab.id), ["t-quiet"]);
  const filteredPickable = filtered.filter((r) => r.kind !== "head");
  assert.equal(filteredPickable[initialPickerIndex(filteredPickable, "scratch")].tab.id, "t-quiet");
});
