// Pure tracker that detects newly created tabs inserted mid-space by Herdr's `tab.new`
// (which places focused new tabs immediately after the active tab) and emits `tab.move`
// instructions to append them to the end of their space. Never touches existing,
// manually-reordered, newly-created-space, or freshly-connected remote tabs.

export function createNewTabTracker() {
  return {
    initialized: false,
    readyMachines: new Set(),
    knownSpaceIds: new Set(),
    knownTabIds: new Set(),
  };
}

function machineKey(name) {
  return name ? String(name) : "local";
}

export function detectNewTabsToAppend(prevTracker, rawSpaces = [], rawMachines = []) {
  const prev = prevTracker ?? createNewTabTracker();
  const spaceList = Array.isArray(rawSpaces) ? rawSpaces : [];
  const machineList = Array.isArray(rawMachines) ? rawMachines : [];

  const readyNow = new Set();
  for (const m of machineList) {
    if (m && m.layout === "ready") readyNow.add(machineKey(m.name));
  }
  if (machineList.length === 0) {
    for (const sp of spaceList) {
      if (sp?.id) readyNow.add(machineKey(sp.machine));
    }
  }

  const nextKnownSpaceIds = new Set(prev.knownSpaceIds);
  const nextKnownTabIds = new Set(prev.knownTabIds);
  const moves = [];

  if (!prev.initialized) {
    for (const sp of spaceList) {
      if (!sp?.id) continue;
      nextKnownSpaceIds.add(sp.id);
      for (const tab of sp.tabs ?? []) {
        if (tab?.id) nextKnownTabIds.add(tab.id);
      }
    }
    return {
      next: {
        initialized: spaceList.length > 0 || readyNow.size > 0,
        readyMachines: readyNow,
        knownSpaceIds: nextKnownSpaceIds,
        knownTabIds: nextKnownTabIds,
      },
      moves,
    };
  }

  const liveIdsOnReadyMachines = new Set();
  const readySpaceIds = new Set();

  for (const sp of spaceList) {
    if (!sp?.id) continue;
    const mKey = machineKey(sp.machine);
    const tabs = Array.isArray(sp.tabs) ? sp.tabs : [];
    const machineWasReady = prev.readyMachines.has(mKey);
    const machineIsReady = readyNow.has(mKey);
    const spaceWasKnown = prev.knownSpaceIds.has(sp.id);

    nextKnownSpaceIds.add(sp.id);
    if (machineIsReady) {
      readySpaceIds.add(sp.id);
      for (const tab of tabs) {
        if (tab?.id) liveIdsOnReadyMachines.add(tab.id);
      }
    }

    const canAppend = machineWasReady && machineIsReady && spaceWasKnown && tabs.length > 1;
    const total = tabs.length;

    for (let i = 0; i < total; i++) {
      const tab = tabs[i];
      if (!tab?.id) continue;
      if (!prev.knownTabIds.has(tab.id)) {
        nextKnownTabIds.add(tab.id);
        if (canAppend && i + 1 < total) {
          moves.push({ id: tab.id, index: total });
        }
      }
    }
  }

  const allReady = machineList.length > 0 && machineList.every((m) => m && m.layout === "ready");
  if (allReady) {
    for (const id of [...nextKnownTabIds]) {
      if (!liveIdsOnReadyMachines.has(id)) nextKnownTabIds.delete(id);
    }
    for (const sid of [...nextKnownSpaceIds]) {
      if (!readySpaceIds.has(sid)) nextKnownSpaceIds.delete(sid);
    }
  }

  return {
    next: {
      initialized: true,
      readyMachines: readyNow,
      knownSpaceIds: nextKnownSpaceIds,
      knownTabIds: nextKnownTabIds,
    },
    moves,
  };
}
