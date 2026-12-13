import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  createNewTabTracker,
  detectNewTabsToAppend,
} from "../../herdr/mods/session-sidebar/lib/new_tab_order.js";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");

function sp(id, tabIds, { machine = null, active = false } = {}) {
  return {
    id,
    machine,
    active,
    tabs: tabIds.map((tid, idx) => ({ id: tid, index: idx + 1, active: idx === 0 })),
  };
}

test("initial render seeds known tabs without moving any existing tab", () => {
  const machines = [{ name: null, layout: "ready" }];
  const spaces = [sp("s1", ["t1", "t2", "t3", "t4"], { active: true })];

  const { next, moves } = detectNewTabsToAppend(createNewTabTracker(), spaces, machines);
  assert.deepEqual(moves, []);
  assert.equal(next.initialized, true);
  assert.equal(next.knownTabIds.has("t2"), true);
});

test("new tab inserted mid-space by Cmd-T or + menu is moved to the end of its space once", () => {
  const machines = [{ name: null, layout: "ready" }];
  const initialSpaces = [sp("s1", ["t1", "t2", "t3", "t4"], { active: true })];
  let tracker = detectNewTabsToAppend(createNewTabTracker(), initialSpaces, machines).next;

  // Herdr inserts t5 right after active tab t2 -> [t1, t2, t5, t3, t4]
  const afterCmdT = [sp("s1", ["t1", "t2", "t5", "t3", "t4"], { active: true })];
  const r1 = detectNewTabsToAppend(tracker, afterCmdT, machines);
  assert.deepEqual(r1.moves, [{ id: "t5", index: 5 }]);
  tracker = r1.next;

  // Re-rendering before tab.move finishes does not emit a duplicate move
  const rDup = detectNewTabsToAppend(tracker, afterCmdT, machines);
  assert.deepEqual(rDup.moves, []);
  tracker = rDup.next;

  // After tab.move lands at end -> [t1, t2, t3, t4, t5]
  const afterMove = [sp("s1", ["t1", "t2", "t3", "t4", "t5"], { active: true })];
  const r2 = detectNewTabsToAppend(tracker, afterMove, machines);
  assert.deepEqual(r2.moves, []);
  tracker = r2.next;

  // User manually drags t5 back to slot 1 -> never forced back to the end!
  const afterManualDrag = [sp("s1", ["t5", "t1", "t2", "t3", "t4"], { active: true })];
  const r3 = detectNewTabsToAppend(tracker, afterManualDrag, machines);
  assert.deepEqual(r3.moves, []);
});

test("new tab already created at the end of a space emits zero tab.move calls", () => {
  const machines = [{ name: null, layout: "ready" }];
  let tracker = detectNewTabsToAppend(createNewTabTracker(), [sp("s1", ["t1", "t2"])], machines).next;

  const r = detectNewTabsToAppend(tracker, [sp("s1", ["t1", "t2", "t3"])], machines);
  assert.deepEqual(r.moves, []);
});

test("remote host connect/reconnect and brand-new spaces never trigger spurious tab moves", () => {
  const loadingMachines = [
    { name: null, layout: "ready" },
    { name: "mbp", layout: "loading" },
  ];
  let tracker = detectNewTabsToAppend(
    createNewTabTracker(),
    [sp("s-local", ["t1", "t2"], { active: true })],
    loadingMachines
  ).next;

  // mbp finishes loading and brings 3 pre-existing tabs: zero moves!
  const readyMachines = [
    { name: null, layout: "ready" },
    { name: "mbp", layout: "ready" },
  ];
  const withMbp = [
    sp("s-local", ["t1", "t2"], { active: true }),
    sp("mbp/s1", ["mbp/t1", "mbp/t2", "mbp/t3"], { machine: "mbp" }),
  ];
  const rConnect = detectNewTabsToAppend(tracker, withMbp, readyMachines);
  assert.deepEqual(rConnect.moves, []);
  tracker = rConnect.next;

  // Now creating a new tab inside mbp/s1 (inserted at index 2 of 4) DOES move to end (index 4)
  const afterMbpNew = [
    sp("s-local", ["t1", "t2"], { active: true }),
    sp("mbp/s1", ["mbp/t1", "mbp/t4", "mbp/t2", "mbp/t3"], { machine: "mbp" }),
  ];
  const rMbpNew = detectNewTabsToAppend(tracker, afterMbpNew, readyMachines);
  assert.deepEqual(rMbpNew.moves, [{ id: "mbp/t4", index: 4 }]);
  tracker = rMbpNew.next;

  // Brand-new space with initial tabs triggers zero moves
  const withNewSpace = [
    ...afterMbpNew,
    sp("s-brand-new", ["t-brand-1", "t-brand-2"]),
  ];
  const rNewSpace = detectNewTabsToAppend(tracker, withNewSpace, readyMachines);
  assert.deepEqual(rNewSpace.moves, []);
});

test("multiple simultaneous new tabs append in order and inactive spaces are also handled", () => {
  const machines = [{ name: null, layout: "ready" }];
  const init = [
    sp("s1", ["t1", "t2"], { active: true }),
    sp("s2", ["b1", "b2", "b3"], { active: false }),
  ];
  let tracker = detectNewTabsToAppend(createNewTabTracker(), init, machines).next;

  // Two new tabs inserted in s1 and one in inactive s2
  const nextSpaces = [
    sp("s1", ["t1", "t3", "t4", "t2"], { active: true }),
    sp("s2", ["b1", "b4", "b2", "b3"], { active: false }),
  ];
  const r = detectNewTabsToAppend(tracker, nextSpaces, machines);
  assert.deepEqual(r.moves, [
    { id: "t3", index: 4 },
    { id: "t4", index: 4 },
    { id: "b4", index: 4 },
  ]);
});

test("tabs.js wires detectNewTabsToAppend guarded by !checking()", () => {
  const src = fs.readFileSync(path.join(ROOT, "herdr/mods/session-sidebar/ui/tabs.js"), "utf8");
  assert.match(src, /detectNewTabsToAppend/);
  assert.match(src, /run\("tab\.move",\s*m\)/);
});
