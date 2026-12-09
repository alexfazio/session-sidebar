// Headless Chromium + SSH SOCKS5 daemon lifecycle and WebSocket CDP client for BrowserPane.

import { Buffer } from "buffer";
import * as fs from "fs/promises";
import { appHome, exec } from "herdr";
import { WebSocket } from "websocket";
import {
  FRAMES_SUBDIR,
  PROFILES_SUBDIR,
  buildChromeDaemonLaunchScript,
  contextKeyForMachine,
  sanitizeMachineHost,
} from "../lib/browser_cdp.js";

const daemonPromises = new Map();
const livePanesByContext = new Map();

export function sleep(cx, ms) {
  return new Promise((resolve) => {
    cx.timer.after(ms, () => resolve());
  });
}

export function decodeBase64Bytes(b64) {
  if (typeof Uint8Array.fromBase64 === "function") {
    return Uint8Array.fromBase64(b64);
  }
  return Buffer.from(b64, "base64");
}

export async function safeUnlink(path) {
  try {
    await fs.unlink(path);
  } catch {
    // already removed
  }
}

export function trackBrowserContext(ctxKey, paneTag) {
  let set = livePanesByContext.get(ctxKey);
  if (!set) {
    set = new Set();
    livePanesByContext.set(ctxKey, set);
  }
  set.add(paneTag);
}

export function untrackBrowserContext(ctxKey, paneTag) {
  const set = livePanesByContext.get(ctxKey);
  if (set) {
    set.delete(paneTag);
    if (set.size === 0) livePanesByContext.delete(ctxKey);
  }
  return livePanesByContext.get(ctxKey)?.size ?? 0;
}

async function probeCdpVersion(port) {
  if (!Number.isInteger(port) || port <= 0) return null;
  try {
    const res = await fetch(`http://127.0.0.1:${port}/json/version`);
    if (!res.ok) return null;
    const data = await res.json();
    if (data?.webSocketDebuggerUrl) {
      return { port, wsUrl: data.webSocketDebuggerUrl };
    }
  } catch {
    // not listening
  }
  return null;
}

async function readJsonFile(path) {
  try {
    const raw = await fs.readFile(path, "utf8");
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

async function pickFreeLocalPort(start = 42100, end = 48900) {
  const probeStart = start + Math.floor(Math.random() * Math.max(1, end - start - 200));
  const script = [
    `p=${probeStart}`,
    `while [ "$p" -lt ${end} ]; do`,
    '  if ! nc -z 127.0.0.1 "$p" >/dev/null 2>&1; then echo "$p"; exit 0; fi',
    '  p=$((p + 1))',
    "done",
    "exit 1",
  ].join("\n");
  const out = await exec("sh", ["-c", script], { timeout: 5000 });
  if (out.code !== 0) throw new Error("Could not allocate local TCP port");
  const port = Number(String(out.stdout ?? "").trim());
  if (!Number.isInteger(port) || port <= 0) throw new Error("Invalid allocated port");
  return port;
}

export async function ensureChromeDaemon(machine, cx) {
  const safeHost = sanitizeMachineHost(machine);
  const ctxKey = contextKeyForMachine(safeHost);
  if (daemonPromises.has(ctxKey)) return daemonPromises.get(ctxKey);

  const task = (async () => {
    const root = appHome();
    const framesDir = `${root}/${FRAMES_SUBDIR}`;
    const userDataDir = `${root}/${PROFILES_SUBDIR}/${ctxKey}`;
    const stateFile = `${framesDir}/daemon-${ctxKey}.json`;
    const logFile = `${framesDir}/chrome-${ctxKey}.log`;
    const pidFile = `${framesDir}/chrome-${ctxKey}.pid`;
    const sshPidFile = safeHost ? `${framesDir}/ssh-${ctxKey}.pid` : null;

    await fs.mkdir(framesDir, { recursive: true });
    await fs.mkdir(userDataDir, { recursive: true });

    // Reuse an existing live Chrome daemon for this network context when healthy.
    const existing = await readJsonFile(stateFile);
    if (existing?.port) {
      let sshAlive = true;
      if (safeHost && existing.sshPid) {
        const chk = await exec(
          "sh",
          ["-c", `kill -0 ${Number(existing.sshPid)} 2>/dev/null && nc -z 127.0.0.1 ${Number(existing.socksPort)} 2>/dev/null`],
          { timeout: 3000 }
        );
        sshAlive = chk.code === 0;
      }
      if (sshAlive) {
        const version = await probeCdpVersion(existing.port);
        if (version) return { ...existing, wsUrl: version.wsUrl, ctxKey, stateFile };
      }
      const killPids = [existing.chromePid, existing.sshPid].filter((n) => Number.isInteger(n) && n > 1);
      if (killPids.length) {
        await exec("sh", ["-c", `kill ${killPids.join(" ")} 2>/dev/null || true`], { timeout: 3000 });
      }
    }

    // Reuse a live local Chrome instance across mod hot-reloads via DevToolsActivePort.
    if (!safeHost) {
      try {
        const activePort = await fs.readFile(`${userDataDir}/DevToolsActivePort`, "utf8");
        const [portLine] = activePort.trim().split(/\r?\n/);
        const verified = await probeCdpVersion(Number(portLine));
        if (verified) {
          let chromePid = null;
          try {
            const p = Number((await fs.readFile(pidFile, "utf8")).trim());
            if (Number.isInteger(p) && p > 1) chromePid = p;
          } catch {
            // ignore
          }
          const rec = {
            ctxKey,
            machine: null,
            port: verified.port,
            wsUrl: verified.wsUrl,
            chromePid,
            sshPid: null,
            socksPort: null,
            stateFile,
          };
          await fs.writeFile(stateFile, JSON.stringify(rec, null, 2));
          return rec;
        }
      } catch {
        // no live DevToolsActivePort
      }
    }

    await safeUnlink(`${userDataDir}/DevToolsActivePort`);
    const socksPort = safeHost ? await pickFreeLocalPort(42100, 45900) : null;
    const script = buildChromeDaemonLaunchScript({
      cdpPort: 0,
      userDataDir,
      socksPort,
      machine: safeHost,
      logFile,
      pidFile,
      sshPidFile,
    });

    const launched = await exec("sh", ["-c", script], { timeout: 10_000 });
    if (launched.code !== 0) {
      const errText = String(launched.stderr ?? launched.stdout ?? "").trim();
      if (errText.includes("NO_CHROME_BINARY")) {
        throw new Error("No Chrome or Chromium binary found on this machine.");
      }
      if (errText.includes("SSH_PROXY_FAILED")) {
        throw new Error(`Could not open SSH SOCKS5 proxy to ${safeHost}.`);
      }
      throw new Error(`Failed to launch headless Chromium: ${errText || `exit ${launched.code}`}`);
    }

    const okMatch = String(launched.stdout ?? "").match(/OK:(\d+):(\d*)/);
    const chromePid = okMatch ? Number(okMatch[1]) : null;
    const sshPid = okMatch && okMatch[2] ? Number(okMatch[2]) : null;

    let port = null;
    let wsUrl = null;
    const deadline = Date.now() + 8000;
    while (Date.now() < deadline) {
      try {
        const activePort = await fs.readFile(`${userDataDir}/DevToolsActivePort`, "utf8");
        const [portLine, pathLine] = activePort.trim().split(/\r?\n/);
        const parsedPort = Number(portLine);
        if (Number.isInteger(parsedPort) && parsedPort > 0 && pathLine) {
          const verified = await probeCdpVersion(parsedPort);
          if (verified) {
            port = verified.port;
            wsUrl = verified.wsUrl;
            break;
          }
        }
      } catch {
        // not written yet
      }
      try {
        const logText = await fs.readFile(logFile, "utf8");
        const m = logText.match(/DevTools listening on (ws:\/\/127\.0\.0\.1:(\d+)\/\S+)/);
        if (m) {
          const verified = await probeCdpVersion(Number(m[2]));
          if (verified) {
            port = verified.port;
            wsUrl = verified.wsUrl;
            break;
          }
        }
      } catch {
        // log not ready yet
      }
      await sleep(cx, 80);
    }

    if (!port || !wsUrl) {
      const killPids = [chromePid, sshPid].filter((n) => Number.isInteger(n) && n > 1);
      if (killPids.length) {
        await exec("sh", ["-c", `kill ${killPids.join(" ")} 2>/dev/null || true`], { timeout: 3000 });
      }
      throw new Error("Timed out waiting for headless Chromium DevTools endpoint.");
    }

    const record = {
      ctxKey,
      machine: safeHost,
      port,
      wsUrl,
      chromePid,
      sshPid,
      socksPort,
      stateFile,
    };
    await fs.writeFile(stateFile, JSON.stringify(record, null, 2));
    return record;
  })();

  daemonPromises.set(ctxKey, task);
  try {
    return await task;
  } finally {
    daemonPromises.delete(ctxKey);
  }
}

export class CdpClient {
  constructor(ws, onClose = null) {
    this.ws = ws;
    this.onClose = onClose;
    this.nextId = 1;
    this.pending = new Map();
    this.handlers = new Map();
    this.writeChain = Promise.resolve();
    this.closed = false;
  }

  static async connect(url, spawnCx, { onClose = null } = {}) {
    const ws = await WebSocket.connect(url);
    const client = new CdpClient(ws, onClose);
    client.startLoop(spawnCx);
    return client;
  }

  on(method, fn) {
    this.handlers.set(method, fn);
  }

  enqueueWrite(payload) {
    if (this.closed) return Promise.reject(new Error("CDP socket closed"));
    const op = this.writeChain.then(() => {
      if (this.closed) throw new Error("CDP socket closed");
      return this.ws.write(payload);
    });
    // Keep writeChain settled so one failed write never stalls subsequent close/error handling.
    this.writeChain = op.catch(() => {});
    return op;
  }

  send(method, params = {}) {
    if (this.closed) return Promise.reject(new Error("CDP socket closed"));
    const id = this.nextId++;
    const payload = JSON.stringify({ id, method, params });
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.enqueueWrite(payload).catch((err) => {
        if (this.pending.delete(id)) reject(err);
      });
    });
  }

  startLoop(spawnCx) {
    spawnCx.spawn(async (c) => {
      let exitError = null;
      let nextRead = null;
      try {
        nextRead = this.ws.read();
        while (!this.closed) {
          const msg = await nextRead;
          if (this.closed) break;
          // Immediately re-arm the next read before JSON.parse/dispatch so Herdr's
          // WebSocket actor always sees a pending reader instead of filling its 8-item buffer.
          nextRead = this.ws.read();
          if (typeof msg !== "string") continue;
          let parsed;
          try {
            parsed = JSON.parse(msg);
          } catch {
            continue;
          }
          if (parsed.id != null) {
            const entry = this.pending.get(parsed.id);
            if (entry) {
              this.pending.delete(parsed.id);
              if (parsed.error) entry.reject(new Error(parsed.error.message || "CDP error"));
              else entry.resolve(parsed.result ?? {});
            }
          } else if (parsed.method) {
            const fn = this.handlers.get(parsed.method);
            if (fn) {
              try {
                fn(parsed.params ?? {}, c);
              } catch {
                // keep read loop healthy
              }
            }
          }
        }
      } catch (err) {
        exitError = err;
      } finally {
        if (nextRead) nextRead.catch(() => {});
        const unexpected = !this.closed;
        this.closed = true;
        for (const { reject } of this.pending.values()) {
          reject(exitError ?? new Error("CDP connection closed"));
        }
        this.pending.clear();
        if (unexpected && typeof this.onClose === "function") {
          try {
            this.onClose(exitError, c);
          } catch {
            // ignore observer error
          }
        }
      }
    });
  }

  async close() {
    if (this.closed) return;
    this.closed = true;
    for (const { reject } of this.pending.values()) {
      reject(new Error("CDP client closed"));
    }
    this.pending.clear();
    try {
      await this.ws.close();
    } catch {
      // ignore close error
    }
  }
}
