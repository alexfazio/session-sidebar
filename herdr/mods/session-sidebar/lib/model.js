// Normalizes live Herdr spaces(), panes(), agents(), terminals(), machines(),
// git metadata, and offline host caches into a unified 1:1 Space -> Tab -> Pane snapshot.

import { STATUS_META, isTabMarkedSeen } from "./state.js";

export const LOCAL_HOST_KEY = "local";
export const LOCAL_HOST_LABEL = "This computer";

export const PALETTE = [
  ["ansi6", "Cyan", "#1b8a7e"],
  ["ansi3", "Yellow", "#c8653a"],
  ["ansi4", "Blue", "#3f74d9"],
  ["ansi5", "Magenta", "#7461e0"],
  ["ansi2", "Green", "#2f8f55"],
  ["ansi1", "Red", "#c24f84"],
];
export const DEFAULT_COLOR = PALETTE[0][0];

// Same leading-emoji matcher used by Herdr's shipped spaces & picker mods.
export const EMOJI_RE = /^(?:[#*0-9]\uFE0F?\u20E3|\p{Regional_Indicator}{2}|(?:\p{Emoji_Presentation}|(?=[\u{1F000}-\u{1FFFF}])\p{Extended_Pictographic}|\p{Extended_Pictographic}(?=\uFE0F)|\p{Emoji_Modifier_Base}(?=\p{Emoji_Modifier}))\uFE0F?[\p{Emoji_Modifier}\u{E0020}-\u{E007F}]*(?:\u200D\p{Extended_Pictographic}\uFE0F?\p{Emoji_Modifier}?)*)(?![\p{Grapheme_Extend}\p{Emoji_Modifier}\u200D])/u;

export function hostKeyOf(machineName) {
  return machineName ? String(machineName) : LOCAL_HOST_KEY;
}

export function hostLabelOf(machineName) {
  return machineName ? String(machineName) : LOCAL_HOST_LABEL;
}

// Strips leading agent spinner/status prefixes (matching Herdr's shipped agents mod).
export function cleanAgentTitle(s) {
  return (s ?? "")
    .replace(/^(?:\[ [!.] \] |[✋⏳]\uFE0F?(?=\s)|(?!(?:\p{Emoji}\uFE0F|[#*]\u20E3))[^\p{L}\p{N}\p{Ps}\p{Pi}\p{Emoji_Presentation}])+/u, "")
    .trim();
}

export function isTellingTitle(rawTitle, program, terminalAddr) {
  const live = cleanAgentTitle(rawTitle);
  if (!live) return false;
  const withoutStatus = (rawTitle ?? "").replace(/^[^\p{L}\p{N}~/]+/u, "");
  const isPath = /^[~/]|^[A-Za-z]:\\/.test(withoutStatus);
  if (isPath || live.includes("@")) return false;
  if (terminalAddr && live === terminalAddr) return false;
  if (/^t\d+$/.test(live)) return false;
  if (program?.name && live === program.name) return false;
  if (program?.key && live.toLowerCase() === program.key.toLowerCase()) return false;
  return true;
}

export function formatAge(ts, now = Date.now()) {
  if (typeof ts !== "number" || !Number.isFinite(ts) || ts <= 0) return "";
  const minutes = Math.max(0, Math.floor((now - ts) / 60000));
  if (minutes < 1) return "<1m";
  if (minutes < 60) return `${minutes}m`;
  const hours = Math.floor(minutes / 60);
  return hours < 24 ? `${hours}h` : `${Math.floor(hours / 24)}d`;
}

export function formatGitTail(spaceName, git) {
  if (!git) return "";
  const raw = git.branch ?? "detached";
  const fullName = (spaceName ?? "").toLowerCase();
  const emoji = EMOJI_RE.exec(spaceName ?? "")?.[0];
  const stripped = emoji ? (spaceName ?? "").slice(emoji.length).trim().toLowerCase() : fullName;
  const same = (val) => {
    const low = (val ?? "").toLowerCase();
    return low === fullName || low === stripped;
  };
  const branch = same(raw) || raw === "master" || raw === "main" ? "" : raw;
  const repo = same(git.name) ? "" : (git.name ?? "");
  const where = [repo, branch].filter(Boolean).join(" · ");
  const counts = [];
  if (git.ahead > 0) counts.push(`↑${git.ahead}`);
  if (git.behind > 0) counts.push(`↓${git.behind}`);
  return [where, ...counts].filter(Boolean).join(" ");
}

export function shortCwd(cwd, homeDir = "") {
  const raw = String(cwd ?? "").trim();
  if (!raw) return "";
  const clean = raw.replace(/\/+$/, "") || "/";
  const cleanHome = String(homeDir ?? "").trim().replace(/\/+$/, "");
  if (cleanHome && clean === cleanHome) return "~";
  if (cleanHome && clean.startsWith(cleanHome + "/")) return "~" + clean.slice(cleanHome.length);
  if (/^\/(?:Users|home)\/[^/]+(?:\/|$)/.test(clean)) {
    return clean.replace(/^\/(?:Users|home)\/[^/]+/, "~");
  }
  return clean;
}

export function formatTabPath(tab, homeDir = "") {
  const folder = shortCwd(tab?.folder ?? tab?.leadPane?.cwd ?? "", homeDir);
  if (!folder) return "";
  const title = String(tab?.title ?? "").trim();
  if (title) {
    const lowTitle = title.toLowerCase();
    const lowFolder = folder.toLowerCase();
    if (lowTitle === lowFolder || lowTitle.includes(lowFolder)) return "";
    if (/^(?:~\/|\/|[A-Za-z]:\\)|(?:^|\s)~\//.test(title)) return "";
  }
  return folder;
}

export function secondaryTabPanes(tab) {
  const list = Array.isArray(tab?.panes) ? tab.panes : [];
  if (list.length <= 1) return [];
  const leadId = tab?.leadPane?.id ?? null;
  if (leadId !== null) {
    const rest = list.filter((p) => p.id !== leadId);
    if (rest.length < list.length) return rest;
  }
  return list.slice(1);
}

export function formatTabTooltip(tab) {
  if (!tab) return "";
  const base = [tab.spaceName, tab.title, tab.machine].filter(Boolean).join(" · ");
  const list = Array.isArray(tab.panes) ? tab.panes : [];
  if (list.length <= 1) return base;
  const names = list.map((p) => p.title || p.program?.name || "terminal").filter(Boolean);
  return names.length
    ? `${base} · ${list.length} panes: ${names.join(", ")}`
    : `${base} · ${list.length} panes`;
}

function statusRank(st) {
  return STATUS_META[st]?.rank ?? 0;
}

function higherStatus(a, b) {
  return statusRank(b) > statusRank(a) ? b : a;
}

function resolvePaneStatus(pane, agent, terminal) {
  if (terminal?.status === "error") return "failed";
  // Keep live OSC 7501 "done" tabs in Done even after Herdr App marks herdr.seen and demotes
  // agent/pane status to "idle"; they leave Done when the agent changes state, exits, or via Mark seen (⌘⇧M).
  if (terminal?.state !== "finished" && terminal?.status === "done") return "done";
  const st = agent?.status ?? pane?.status ?? (terminal?.status === "blocked" || terminal?.status === "working" ? terminal.status : null);
  return st && STATUS_META[st] ? st : "idle";
}

function extractReportMessage(terminal) {
  const rep = terminal?.report;
  if (!rep) return "";
  if (typeof rep === "string") return rep.trim();
  if (typeof rep === "object") {
    for (const key of ["message", "summary", "text", "detail", "reason", "status_text"]) {
      if (typeof rep[key] === "string" && rep[key].trim()) return rep[key].trim();
    }
  }
  return "";
}

function resolvePaneSummary(pane, terminal, status, homeDir) {
  const reportMsg = extractReportMessage(terminal);
  if (reportMsg) return reportMsg;
  if (isTellingTitle(pane.title, pane.program, pane.terminal)) {
    return cleanAgentTitle(pane.title);
  }
  const cwd = shortCwd(pane.cwd, homeDir);
  if (cwd && pane.branch && pane.branch !== "main" && pane.branch !== "master") {
    return `${cwd} · ${pane.branch}`;
  }
  if (cwd) return `${pane.program?.name || "shell"} · ${cwd}`;
  return STATUS_META[status]?.label ?? "Idle";
}

function resolveTabTitle(rawTab, leadPane, panesCount) {
  const progName = leadPane?.program?.name;
  const telling = leadPane && isTellingTitle(leadPane.title, leadPane.program, leadPane.terminal)
    ? cleanAgentTitle(leadPane.title)
    : "";
  if ((!rawTab.named || rawTab.name === progName || panesCount > 1) && telling && !rawTab.named) {
    return telling;
  }
  if (rawTab.named && rawTab.name) return rawTab.name;
  if (telling) return telling;
  if (progName) return progName;
  return rawTab.name || "Terminal";
}

function resolveSpaceLocations(rawSpaces, rawPanes) {
  const spaceByTab = new Map();
  const cwdBySpace = new Map();
  for (const s of rawSpaces) {
    for (const t of s.tabs ?? []) spaceByTab.set(t.id, s.id);
  }
  for (const p of rawPanes) {
    const sid = spaceByTab.get(p.tab);
    if (sid && p.cwd && !cwdBySpace.has(sid)) cwdBySpace.set(sid, p.cwd);
  }
  const keys = new Map();
  for (const s of rawSpaces) {
    const machine = s.machine ?? null;
    const cwd = cwdBySpace.get(s.id) ?? s.folder ?? "";
    keys.set(s.id, JSON.stringify([machine, cwd]));
  }
  return keys;
}

function attachSpaceGit(rawSpaces, locationKeys, gitByKey) {
  return rawSpaces.map((raw, idx) => ({
    raw,
    idx,
    git: gitByKey?.[locationKeys.get(raw.id)] ?? null,
  }));
}

export function buildSnapshot({
  spaces: rawSpaces = [],
  panes: rawPanes = [],
  agents: rawAgents = [],
  terminals: rawTerminals = [],
  machines: rawMachines = [],
  coreMachines = [],
  focused = null,
  gitByKey = {},
  spaceColors = {},
  state = null,
  hostCache = {},
  homeDir = "",
  now = Date.now(),
}) {
  const panesByTab = new Map();
  for (const p of rawPanes) {
    if (!panesByTab.has(p.tab)) panesByTab.set(p.tab, []);
    panesByTab.get(p.tab).push(p);
  }

  const agentsByPane = new Map();
  for (const a of rawAgents) {
    if (a.pane) agentsByPane.set(a.pane, a);
  }

  const terminalsByAddr = new Map();
  for (const t of rawTerminals) {
    if (t.address) terminalsByAddr.set(t.address, t);
  }

  // Build host list: local first, then sorted remotes from spaces, machines(), coreMachines, hostCache.
  const coreByName = new Map();
  for (const cm of coreMachines ?? []) {
    if (cm?.name && !cm.temporary) coreByName.set(cm.name, cm);
  }
  const layoutByName = new Map();
  for (const m of rawMachines ?? []) {
    layoutByName.set(m.name ?? null, m.layout);
  }

  const remoteNames = new Set();
  for (const s of rawSpaces) if (s.machine) remoteNames.add(s.machine);
  for (const m of rawMachines ?? []) if (m.name) remoteNames.add(m.name);
  for (const name of coreByName.keys()) remoteNames.add(name);
  for (const key of Object.keys(hostCache ?? {})) {
    if (key && key !== LOCAL_HOST_KEY) remoteNames.add(key);
  }

  const hosts = [
    {
      key: LOCAL_HOST_KEY,
      machine: null,
      name: LOCAL_HOST_LABEL,
      local: true,
      online: true,
      loading: layoutByName.get(null) === "loading",
      state: "connected",
      core: null,
    },
    ...[...remoteNames].sort().map((name) => {
      const core = coreByName.get(name) ?? null;
      const layoutState = layoutByName.get(name) ?? null;
      const hasSpaces = rawSpaces.some((s) => s.machine === name);
      const online = core ? core.state === "connected" : (layoutState === "ready" || layoutState === "loading" || hasSpaces);
      const loading = layoutState === "loading";
      return {
        key: name,
        machine: name,
        name,
        local: false,
        online,
        loading,
        state: core?.state ?? (online ? "connected" : "unreachable"),
        why: core?.why ?? null,
        core,
      };
    }),
  ];

  const hostsByKey = new Map(hosts.map((h) => [h.key, h]));
  const locationKeys = resolveSpaceLocations(rawSpaces, rawPanes);
  const orderedLiveSpaces = attachSpaceGit(rawSpaces, locationKeys, gitByKey);

  const spacesOut = [];
  const tabsById = new Map();
  const spacesById = new Map();
  const liveHostKeysWithSpaces = new Set();

  for (const entry of orderedLiveSpaces) {
    const rawSpace = entry.raw;
    const hostKey = hostKeyOf(rawSpace.machine);
    liveHostKeysWithSpaces.add(hostKey);
    const host = hostsByKey.get(hostKey);
    const color = spaceColors?.[rawSpace.id] ?? DEFAULT_COLOR;
    const gitTail = formatGitTail(rawSpace.name, entry.git);

    const tabIds = [];
    for (const rawTab of rawSpace.tabs ?? []) {
      const tabPanesRaw = panesByTab.get(rawTab.id) ?? [];
      const normPanes = tabPanesRaw.map((p) => {
        const agent = agentsByPane.get(p.pane) ?? null;
        const term = p.terminal ? terminalsByAddr.get(p.terminal) ?? null : null;
        const rawStatus = resolvePaneStatus(p, agent, term);
        const summary = resolvePaneSummary(p, term, rawStatus, homeDir);
        const title = p.name || (isTellingTitle(p.title, p.program, p.terminal) ? cleanAgentTitle(p.title) : null) || p.program?.name || "terminal";
        const since = agent?.since ?? (typeof term?.status_ms === "number" ? term.status_ms : null);
        const createdAt = typeof term?.created_ms === "number" && Number.isFinite(term.created_ms) && term.created_ms > 0
          ? term.created_ms
          : null;
        return {
          id: p.pane,
          tabId: rawTab.id,
          terminal: p.terminal ?? null,
          mod: p.mod ?? null,
          title,
          rawTitle: p.title ?? "",
          name: p.name ?? null,
          cwd: p.cwd ?? rawSpace.folder ?? "",
          branch: p.branch ?? rawSpace.branch ?? null,
          program: p.program ?? null,
          status: rawStatus,
          summary,
          since,
          createdAt,
          seq: agent?.seq ?? 0,
          focused: Boolean(p.focused),
          zoomed: Boolean(p.zoomed),
          agentAddress: agent?.address ?? null,
          agentPinned: Boolean(agent?.pinned),
          argv: Array.isArray(term?.argv) ? term.argv : null,
        };
      });

      const leadPane = normPanes.find((p) => p.status === "blocked" || p.status === "failed")
        || normPanes.find((p) => p.program?.agent)
        || normPanes.find((p) => p.focused)
        || normPanes[0]
        || null;

      let rawStatus = normPanes.reduce((best, p) => higherStatus(best, p.status), rawTab.status ?? "idle");
      if (!STATUS_META[rawStatus]) rawStatus = "idle";

      // Timestamp: prefer most recent agent.since, else tab.changed_at / working_since
      let updatedAt = rawTab.changed_at ?? rawTab.working_since ?? null;
      // Real creation time: earliest finite positive pane created_ms from herdr-core (never fabricated).
      let createdAt = null;
      for (const p of normPanes) {
        if (typeof p.since === "number" && (updatedAt === null || p.since > updatedAt)) {
          updatedAt = p.since;
        }
        if (typeof p.createdAt === "number" && (createdAt === null || p.createdAt < createdAt)) {
          createdAt = p.createdAt;
        }
      }
      const rawViewed = state?.lastViewedByTab?.[rawTab.id];
      const viewedAt = typeof rawViewed === "number" && Number.isFinite(rawViewed) && rawViewed > 0
        ? rawViewed
        : null;

      const seen = isTabMarkedSeen(state, rawTab.id, rawStatus, updatedAt);
      const displayStatus = seen ? "idle" : rawStatus;
      const panesDisplayed = normPanes.map((p) => (
        seen && (p.status === "done" || p.status === "failed")
          ? { ...p, rawStatus: p.status, status: "idle" }
          : { ...p, rawStatus: p.status }
      ));

      const title = resolveTabTitle(rawTab, leadPane, normPanes.length);
      const summary = leadPane?.summary || STATUS_META[displayStatus]?.label || "Idle";
      const agentAddresses = normPanes.map((p) => p.agentAddress).filter(Boolean);
      const agentPinned = normPanes.some((p) => p.agentPinned);
      const maxSeq = normPanes.reduce((m, p) => Math.max(m, p.seq), 0);

      const isActive = Boolean(rawSpace.active && rawTab.active) || focused?.tab === rawTab.id;
      const folder = leadPane?.cwd || rawSpace.folder || "";
      const tabObj = {
        id: rawTab.id,
        spaceId: rawSpace.id,
        spaceName: rawSpace.name,
        hostKey,
        hostName: host?.name ?? hostLabelOf(rawSpace.machine),
        machine: rawSpace.machine ?? null,
        index: rawTab.index,
        name: rawTab.name,
        named: Boolean(rawTab.named),
        title,
        active: isActive,
        settled: Boolean(rawTab.settled),
        zoomed: Boolean(rawTab.zoomed),
        rawStatus,
        status: displayStatus,
        summary,
        createdAt,
        createdAge: formatAge(createdAt, now),
        updatedAt,
        age: formatAge(updatedAt, now),
        viewedAt,
        viewedAge: formatAge(viewedAt, now),
        seq: maxSeq,
        panes: panesDisplayed,
        leadPane,
        agentAddresses,
        agentPinned,
        folder,
        displayPath: formatTabPath({ title, folder }, homeDir),
        branch: leadPane?.branch || rawSpace.branch || null,
        offline: host ? !host.online : false,
      };
      tabsById.set(tabObj.id, tabObj);
      tabIds.push(tabObj.id);
    }

    const spaceObj = {
      id: rawSpace.id,
      index: rawSpace.index,
      name: rawSpace.name,
      named: Boolean(rawSpace.named),
      folder: rawSpace.folder ?? "",
      machine: rawSpace.machine ?? null,
      hostKey,
      hostName: host?.name ?? hostLabelOf(rawSpace.machine),
      branch: entry.git?.branch ?? rawSpace.branch ?? null,
      gitTail,
      active: Boolean(rawSpace.active),
      color,
      tabIds,
      offline: host ? !host.online : false,
    };
    spacesOut.push(spaceObj);
    spacesById.set(spaceObj.id, spaceObj);
  }

  // Merge dimmed cached snapshots for unreachable remote hosts that have no live spaces
  for (const host of hosts) {
    if (host.online || liveHostKeysWithSpaces.has(host.key)) continue;
    const cached = hostCache?.[host.key];
    if (!cached || !Array.isArray(cached.spaces)) continue;
    for (const cs of cached.spaces) {
      if (!cs?.id || spacesById.has(cs.id)) continue;
      const tabIds = [];
      for (const ct of cs.tabs ?? []) {
        if (!ct?.id || tabsById.has(ct.id)) continue;
        const cachedTitle = ct.title ?? ct.name ?? "Tab";
        const cachedFolder = ct.folder ?? cs.folder ?? "";
        const cachedCreatedAt = typeof ct.createdAt === "number" && Number.isFinite(ct.createdAt) && ct.createdAt > 0
          ? ct.createdAt
          : null;
        const cachedUpdatedAt = ct.updatedAt ?? cached.savedAt ?? null;
        const rawCachedViewed = state?.lastViewedByTab?.[ct.id];
        const cachedViewedAt = typeof rawCachedViewed === "number" && Number.isFinite(rawCachedViewed) && rawCachedViewed > 0
          ? rawCachedViewed
          : null;
        const tabObj = {
          id: ct.id,
          spaceId: cs.id,
          spaceName: cs.name,
          hostKey: host.key,
          hostName: host.name,
          machine: host.machine,
          index: ct.index ?? 1,
          name: ct.name ?? ct.title ?? "Tab",
          named: true,
          title: cachedTitle,
          active: false,
          settled: false,
          zoomed: false,
          rawStatus: "idle",
          status: "idle",
          summary: `Cached while ${host.name} is ${host.state}`,
          createdAt: cachedCreatedAt,
          createdAge: formatAge(cachedCreatedAt, now),
          updatedAt: cachedUpdatedAt,
          age: formatAge(cachedUpdatedAt, now),
          viewedAt: cachedViewedAt,
          viewedAge: formatAge(cachedViewedAt, now),
          seq: 0,
          panes: [{
            id: `${ct.id}:cached`,
            tabId: ct.id,
            terminal: null,
            mod: null,
            title: cachedTitle,
            rawTitle: "",
            name: null,
            cwd: cachedFolder,
            branch: cs.branch ?? null,
            program: ct.program ?? null,
            status: "idle",
            rawStatus: "idle",
            summary: `Cached while ${host.name} is ${host.state}`,
            since: null,
            seq: 0,
            focused: false,
            zoomed: false,
            agentAddress: null,
            agentPinned: false,
            argv: null,
          }],
          leadPane: null,
          agentAddresses: [],
          agentPinned: false,
          folder: cachedFolder,
          displayPath: formatTabPath({ title: cachedTitle, folder: cachedFolder }, homeDir),
          branch: cs.branch ?? null,
          offline: true,
        };
        tabObj.leadPane = tabObj.panes[0];
        tabsById.set(tabObj.id, tabObj);
        tabIds.push(tabObj.id);
      }
      const spaceObj = {
        id: cs.id,
        index: cs.index ?? 1,
        name: cs.name ?? "workspace",
        named: true,
        folder: cs.folder ?? "",
        machine: host.machine,
        hostKey: host.key,
        hostName: host.name,
        branch: cs.branch ?? null,
        gitTail: cs.gitTail ?? "",
        active: false,
        color: cs.color ?? DEFAULT_COLOR,
        tabIds,
        offline: true,
      };
      spacesOut.push(spaceObj);
      spacesById.set(spaceObj.id, spaceObj);
    }
  }

  const activeTabId = focused?.tab && tabsById.has(focused.tab)
    ? focused.tab
    : [...tabsById.values()].find((t) => t.active)?.id ?? null;

  return {
    hosts,
    hostsByKey,
    spaces: spacesOut,
    spacesById,
    tabsById,
    activeTabId,
    focusedPaneId: focused?.pane ?? null,
  };
}

// Persists compact metadata-only cache for connected remote hosts (zero terminal output).
export function updateHostCache(prevCache, snapshot, now = Date.now()) {
  const next = prevCache && typeof prevCache === "object" && !Array.isArray(prevCache)
    ? { ...prevCache }
    : {};
  let changed = false;
  for (const host of snapshot.hosts) {
    if (host.local || !host.online || host.loading) continue;
    const hostSpaces = snapshot.spaces.filter((s) => s.hostKey === host.key && !s.offline);
    if (!hostSpaces.length) continue;
    const serialized = hostSpaces.map((sp) => ({
      id: sp.id,
      index: sp.index,
      name: sp.name,
      folder: sp.folder,
      branch: sp.branch,
      gitTail: sp.gitTail,
      color: sp.color,
      tabs: sp.tabIds.map((tid) => {
        const t = snapshot.tabsById.get(tid);
        return t ? {
          id: t.id,
          index: t.index,
          name: t.name,
          title: t.title,
          folder: t.folder,
          createdAt: t.createdAt ?? null,
          updatedAt: t.updatedAt,
          program: t.leadPane?.program ? {
            key: t.leadPane.program.key,
            name: t.leadPane.program.name,
            icon: t.leadPane.program.icon,
            tint: Boolean(t.leadPane.program.tint),
          } : null,
        } : null;
      }).filter(Boolean),
    }));
    const prevJson = JSON.stringify(next[host.key]?.spaces ?? null);
    const nextJson = JSON.stringify(serialized);
    if (prevJson !== nextJson) {
      next[host.key] = { savedAt: now, spaces: serialized };
      changed = true;
    }
  }
  return changed ? next : prevCache;
}
