// Pure row projection for the Rex-styled ⌘P Quick Switcher ("Go to…"),
// preserving Herdr's picker behavior: blocked/busy spaces first, collapsible
// quiet spaces ("Earlier"), live filter across spaces/tabs/hosts/programs,
// sub-agent counts, and trailing new-tab / new-space actions.

export function buildPickerRows(snapshot, rawTerminals = [], {
  query = "",
  showEarlier = false,
  connectedMachines = [],
  flatTabs = null,
} = {}) {
  const f = String(query ?? "").trim().toLowerCase();
  const liveTerms = (rawTerminals ?? []).filter((x) => x.state === "live");
  const childrenByParent = new Map();
  for (const term of liveTerms) {
    if (!term.parent) continue;
    if (!childrenByParent.has(term.parent)) childrenByParent.set(term.parent, []);
    childrenByParent.get(term.parent).push(term.address);
  }
  const teamOf = (addrs) => {
    let n = 0;
    const seen = new Set();
    const walk = (addr) => {
      for (const child of childrenByParent.get(addr) ?? []) {
        if (seen.has(child)) continue;
        seen.add(child);
        n += 1;
        walk(child);
      }
    };
    for (const addr of addrs) walk(addr);
    return n;
  };

  const appendNewActions = (out) => {
    out.push({ kind: "new" });
    out.push({ kind: "space", machine: null });
    for (const m of connectedMachines ?? []) {
      if (m) out.push({ kind: "space", machine: m });
    }
    return out;
  };

  // In Group by: None, follow the exact visible flat sidebar order with zero space headers.
  if (Array.isArray(flatTabs)) {
    const out = [];
    for (const tab of flatTabs) {
      if (!tab || tab.offline) continue;
      const space = snapshot.spacesById?.get(tab.spaceId) ?? {
        id: tab.spaceId,
        name: tab.spaceName,
        hostName: tab.hostName,
        machine: tab.machine,
      };
      const programs = [...new Set((tab.panes ?? []).map((p) => p.program?.name).filter(Boolean))];
      if (f) {
        const hay = [
          tab.spaceName,
          tab.hostName,
          tab.title,
          tab.name,
          ...programs,
        ].join(" ").toLowerCase();
        if (!hay.includes(f)) continue;
      }
      const origin = tab.machine ? `${tab.spaceName} · ${tab.hostName}` : tab.spaceName;
      const who = [origin, ...programs].filter(Boolean).join(" · ");
      out.push({
        kind: "tab",
        space,
        tab,
        who,
        team: teamOf(tab.agentAddresses ?? []),
      });
    }
    return appendNewActions(out);
  }

  const groups = [];
  for (const space of snapshot.spaces ?? []) {
    if (space.offline) continue;
    const tabs = [];
    for (const tid of space.tabIds ?? []) {
      const tab = snapshot.tabsById.get(tid);
      if (!tab || tab.offline) continue;
      const programs = [...new Set(tab.panes.map((p) => p.program?.name).filter(Boolean))];
      if (f) {
        const hay = [
          space.name,
          space.hostName,
          tab.title,
          tab.name,
          ...programs,
        ].join(" ").toLowerCase();
        if (!hay.includes(f)) continue;
      }
      tabs.push({
        space,
        tab,
        who: programs.join(" · "),
        team: teamOf(tab.agentAddresses ?? []),
      });
    }
    if (!tabs.length) continue;
    const hasBlocked = tabs.some((c) => c.tab.status === "blocked" || c.tab.status === "failed");
    const hasAgentActivity = tabs.some((c) => c.tab.agentAddresses.length > 0 || c.tab.status !== "idle");
    groups.push({ space, tabs, hasBlocked, busy: hasAgentActivity });
  }

  const busy = groups.filter((g) => g.busy);
  const quiet = groups.filter((g) => !g.busy);
  busy.sort((a, b) => Number(b.hasBlocked) - Number(a.hasBlocked));

  const out = [];
  const pushGroup = (g) => {
    out.push({ kind: "head", space: g.space });
    for (const c of g.tabs) {
      out.push({ kind: "tab", ...c });
    }
  };

  for (const g of busy) pushGroup(g);
  if (quiet.length) {
    out.push({ kind: "earlier", count: quiet.length });
    if (showEarlier || f) {
      for (const g of quiet) pushGroup(g);
    }
  }

  return appendNewActions(out);
}

export function initialPickerIndex(pickableRows, query = "") {
  if (!pickableRows || !pickableRows.length) return 0;
  const f = String(query ?? "").trim();
  if (f) {
    const firstTab = pickableRows.findIndex((r) => r.kind === "tab");
    return firstTab >= 0 ? firstTab : 0;
  }
  const activeIdx = pickableRows.findIndex((r) => r.kind === "tab" && r.tab.active);
  return activeIdx >= 0 ? activeIdx : 0;
}
