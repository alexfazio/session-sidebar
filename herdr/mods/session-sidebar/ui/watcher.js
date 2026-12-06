// Background git branch/ahead-behind watcher & core machine poller (adapted from Herdr's spaces.js).
// Never runs exec/hc during `herdr-app check` (`checking() === true`).

import { checking, exec, hc, machines, panes, spaces, watchFolder, window } from "herdr";
import { fetchCoreMachines } from "./actions.js";

const FALLBACK_MS = 60_000;
const MAX_CONCURRENT_GIT = 6;

const baseName = (path) => path.replace(/\/+$/, "").split("/").pop();

function repoNameFromCommon(common) {
  if (common.endsWith("/.git")) return baseName(common.slice(0, -5));
  const own = baseName(common);
  return own === ".bare" ? baseName(common.slice(0, -own.length - 1)) : own.replace(/\.git$/, "");
}

async function both(a, b) {
  const done = await Promise.allSettled([a, b]);
  const failed = done.find((d) => d.status === "rejected");
  if (failed) throw failed.reason;
  return done.map((d) => d.value);
}

export function spaceLocationKeys(sp, ps) {
  const spaceByTab = new Map();
  const cwdBySpace = new Map();
  for (const s of sp) for (const tab of s.tabs ?? []) spaceByTab.set(tab.id, s.id);
  for (const p of ps) {
    const sid = spaceByTab.get(p.tab);
    if (sid && p.cwd && !cwdBySpace.has(sid)) cwdBySpace.set(sid, p.cwd);
  }
  return sp.map((s) => {
    const machine = s.machine ?? null;
    const cwd = cwdBySpace.get(s.id) ?? s.folder ?? "";
    return { spaceId: s.id, machine, cwd, key: JSON.stringify([machine, cwd]) };
  });
}

export class SidebarWatcher {
  constructor(cx) {
    this.gitByKey = {};
    this.checkedAt = {};
    this.unsure = new Set();
    this.pending = new Set();
    this.watching = new Map();
    this.at = {};
    this.busy = {};
    this.ready = {};
    this.refreshing = false;

    this.coreMachines = [];
    this.machinesLoaded = false;
    this.reconnecting = {};

    if (checking()) return;
    this.refreshMachines(cx);
    cx.timer.every(15_000, (c) => {
      if (window()?.visible) this.refreshMachines(c);
    });
    cx.timer.every(1_000, (c) => {
      if (window()?.visible) this.tickGit(c);
    });
  }

  refreshMachines(cx) {
    cx.spawn(async (c) => {
      try {
        const known = await fetchCoreMachines();
        if (known) {
          this.coreMachines = known;
          this.machinesLoaded = true;
          for (const m of known) {
            if (m.state === "connected" && this.reconnecting[m.name] && !this.reconnecting[m.name].busy) {
              delete this.reconnecting[m.name];
            }
          }
          c.notify();
        }
      } catch {}
    });
  }

  reconnect(machine, cx) {
    if (!machine?.name) return;
    const name = machine.name;
    if (this.reconnecting[name]?.busy) return;
    const entry = (this.reconnecting[name] ??= { busy: false, removed: false, error: null });
    entry.busy = true;
    entry.error = null;
    cx.notify();

    cx.spawn(async (c) => {
      try {
        const ask = async (args) => {
          const r = await hc([...args, "--json"]);
          if (r.code !== 0) {
            let msg;
            try { msg = JSON.parse(r.stdout || r.stderr).error?.message; } catch {}
            throw new Error(msg || r.stderr || r.stdout || "Could not connect.");
          }
        };
        if (machine.target && /^a different core answers there/.test(machine.why ?? "")) {
          if (!entry.removed) {
            await ask(["machine", "rm", name]);
            entry.removed = true;
          }
          const args = ["machine", "add"];
          if (machine.via) args.push("--via", machine.target);
          else args.push(machine.target);
          args.push("--name", name);
          if (machine.session) args.push("--session", machine.session);
          await ask(args);
        } else {
          // Probe & refresh connection state
          await ask(["machine", "ls"]);
        }
        delete this.reconnecting[name];
      } catch (e) {
        entry.error = String(e?.message ?? e);
        entry.busy = false;
      }
      this.refreshMachines(c);
      c.notify();
    });
  }

  tickGit(cx) {
    const now = Date.now();
    const sp = spaces();
    const ps = panes();
    const ms = machines();
    const locations = spaceLocationKeys(sp, ps);

    const placeByKey = new Map();
    const at = {};
    for (const loc of locations) {
      at[loc.spaceId] = loc.key;
      if (loc.cwd) placeByKey.set(loc.key, loc.machine);
    }
    const keys = new Set(placeByKey.keys());

    for (const k of Object.keys(this.gitByKey)) {
      if (!keys.has(k)) {
        delete this.gitByKey[k];
        delete this.checkedAt[k];
        this.unsure.delete(k);
      }
    }

    const activeRepos = new Set(Object.values(this.gitByKey).filter(Boolean).map((g) => g.repo));
    for (const [repo, handle] of this.watching) {
      if (!activeRepos.has(JSON.stringify([null, repo]))) {
        this.watching.delete(repo);
        handle.cancel();
      }
    }

    const due = new Set([...keys].filter((k) => !(k in this.gitByKey)));
    for (const [sid, k] of Object.entries(at)) {
      if (this.at[sid] && this.at[sid] !== k && keys.has(k)) due.add(k);
    }
    this.at = at;

    // Trigger refresh when a pane finishes working
    const spaceByTab = new Map();
    for (const s of sp) for (const t of s.tabs ?? []) spaceByTab.set(t.id, s.id);
    const nextBusy = {};
    for (const p of ps) {
      const sid = spaceByTab.get(p.tab);
      if (!p.terminal || !sid) continue;
      nextBusy[p.pane] = p.status === "working" || !(p.program?.shell || p.program?.agent);
      if (this.busy[p.pane] && !nextBusy[p.pane] && at[sid] && keys.has(at[sid])) {
        due.add(at[sid]);
      }
    }
    this.busy = nextBusy;

    const returned = new Set();
    for (const m of ms) {
      const isReady = m.layout === "ready";
      if (isReady && this.ready[m.name] === false) returned.add(m.name);
      this.ready[m.name] = isReady;
    }

    const activeWin = Boolean(window()?.active);
    for (const [key, machine] of placeByKey) {
      if (returned.has(machine)) due.add(key);
      if (activeWin && (this.gitByKey[key] || this.unsure.has(key)) && now - (this.checkedAt[key] ?? 0) > FALLBACK_MS) {
        due.add(key);
      }
    }

    if (due.size) this.refreshGit(due, cx);
  }

  refreshGit(keys, cx) {
    for (const k of keys) this.pending.add(k);
    if (this.refreshing) return;
    this.refreshing = true;
    cx.spawn(async (c) => {
      while (this.pending.size) {
        const batch = [...this.pending];
        this.pending.clear();
        let cursor = 0;
        const workers = Array.from({ length: Math.min(MAX_CONCURRENT_GIT, batch.length) }, async () => {
          while (cursor < batch.length) await this.inspectGit(batch[cursor++], c);
        });
        await Promise.all(workers);
      }
      this.refreshing = false;
      c.notify();
    });
  }

  async inspectGit(key, cx) {
    const [on, cwd] = JSON.parse(key);
    this.checkedAt[key] = Date.now();
    this.unsure.delete(key);
    try {
      const [topRes, commonRes] = await both(
        exec("git", ["rev-parse", "--path-format=absolute", "--show-toplevel"], { cwd, on }),
        exec("git", ["rev-parse", "--path-format=absolute", "--git-common-dir"], { cwd, on })
      );
      if (topRes.code !== 0 || commonRes.code !== 0) {
        const err = topRes.code !== 0 ? topRes.stderr : commonRes.stderr;
        if (!/not a git repository/i.test(err)) {
          this.unsure.add(key);
          this.gitByKey[key] ??= null;
        } else {
          this.gitByKey[key] = null;
        }
        return;
      }
      const top = topRes.stdout.replace(/\n$/, "");
      const common = commonRes.stdout.replace(/\n$/, "");
      const [branchRes, countsRes] = await both(
        exec("git", ["symbolic-ref", "-q", "HEAD"], { cwd, on }),
        exec("git", ["rev-list", "--left-right", "--count", "HEAD...@{upstream}"], { cwd, on })
      );
      const [ahead, behind] = countsRes.code === 0
        ? countsRes.stdout.trim().split(/\s+/).map(Number)
        : [0, 0];
      this.gitByKey[key] = {
        name: repoNameFromCommon(common),
        branch: branchRes.code === 0 ? branchRes.stdout.trim().replace(/^refs\/heads\//, "") : "(detached)",
        ahead: Number.isFinite(ahead) ? ahead : 0,
        behind: Number.isFinite(behind) ? behind : 0,
        repo: JSON.stringify([on, common]),
        linked: common !== `${top}/.git`,
      };
      if (!on) this.watchRepo(common, cx);
    } catch {
      this.gitByKey[key] ??= null;
      this.unsure.add(key);
    }
  }

  watchRepo(repoPath, cx) {
    if (this.watching.has(repoPath)) return;
    const handle = watchFolder(repoPath);
    this.watching.set(repoPath, handle);
    cx.spawn(async (c) => {
      let current = handle;
      try {
        for (;;) {
          await current;
          if (this.watching.get(repoPath) !== current) return;
          const repoId = JSON.stringify([null, repoPath]);
          const matched = Object.keys(this.gitByKey).filter((k) => this.gitByKey[k]?.repo === repoId);
          if (!matched.length) break;
          this.refreshGit(matched, c);
          current = watchFolder(repoPath);
          this.watching.set(repoPath, current);
        }
      } catch {}
      if (this.watching.get(repoPath) === current) this.watching.delete(repoPath);
    });
  }

  close() {
    for (const handle of this.watching.values()) {
      try { handle.cancel(); } catch {}
    }
    this.watching.clear();
  }
}
