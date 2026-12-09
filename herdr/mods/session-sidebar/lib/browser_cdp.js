// Pure CDP translation, URL normalization, frame-ring management, and Chromium/SSH launch helpers
// for the native GPUI browser pane. Runs in both Node (unit tests) and Herdr's QuickJS runtime.

export const DEFAULT_BROWSER_URL = "https://www.google.com";
export const FRAMES_SUBDIR = ".browser-frames";
export const PROFILES_SUBDIR = ".browser-profile";
export const FRAME_RING_DEPTH = 4;
export const FRAME_KEEP_ON_DISK = 6;
export const DEFAULT_DEVICE_SCALE = 2;

const browserPaneMeta = new Map();

export function setBrowserPaneMeta(paneId, meta) {
  if (!paneId) return;
  const prev = browserPaneMeta.get(paneId) ?? {};
  browserPaneMeta.set(paneId, { ...prev, ...meta });
}

export function getBrowserPaneMeta(paneId) {
  if (!paneId) return null;
  return browserPaneMeta.get(paneId) ?? null;
}

export function deleteBrowserPaneMeta(paneId) {
  if (!paneId) return;
  browserPaneMeta.delete(paneId);
}

export function contextKeyForMachine(machine) {
  if (!machine || typeof machine !== "string") return "local";
  const cleaned = machine.trim().replace(/[^a-zA-Z0-9._-]+/g, "_");
  return cleaned ? `ssh-${cleaned}` : "local";
}

export function normalizeBrowserUrl(input) {
  const raw = String(input ?? "").trim();
  if (!raw) return DEFAULT_BROWSER_URL;
  if (/^(https?|file|about|data):/i.test(raw)) return raw;
  if (/^:\d{2,5}(\/.*)?$/.test(raw)) return `http://localhost${raw}`;
  if (/^(localhost|127\.0\.0\.1|\[::1\]|0\.0\.0\.0)(:\d{2,5})?(\/.*)?$/i.test(raw)) {
    return `http://${raw}`;
  }
  if (/^\d{1,3}(\.\d{1,3}){3}(:\d{2,5})?(\/.*)?$/.test(raw)) {
    return `http://${raw}`;
  }
  if (!/\s/.test(raw) && /^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+(:\d{2,5})?(\/.*)?$/.test(raw)) {
    return `https://${raw}`;
  }
  return `https://www.google.com/search?q=${encodeURIComponent(raw)}`;
}

export function displayHostForUrl(url) {
  const raw = String(url ?? "").trim();
  if (!raw || raw === "about:blank") return "";
  try {
    const m = raw.match(/^[a-z]+:\/\/([^/?#]+)/i);
    if (m) return m[1].replace(/^www\./, "");
  } catch {
    // fall through
  }
  return raw;
}

export function cdpModifiers(mods = {}) {
  let mask = 0;
  if (mods?.alt) mask |= 1;
  if (mods?.control) mask |= 2;
  if (mods?.platform) mask |= 4;
  if (mods?.shift) mask |= 8;
  return mask;
}

export function translateMouseButton(button) {
  if (button === "left" || button === "right" || button === "middle") return button;
  if (button === "back") return "back";
  if (button === "forward") return "forward";
  return "none";
}

export function cdpMouseButtonsMask(button) {
  if (button === "left") return 1;
  if (button === "right") return 2;
  if (button === "middle") return 4;
  return 0;
}

export function clampViewportCoord(value, max) {
  if (!Number.isFinite(value)) return 0;
  const clamped = Math.max(0, Math.round(value));
  if (Number.isFinite(max) && max > 0) return Math.min(Math.round(max) - 1, clamped);
  return clamped;
}

export function cdpMouseParams({
  type,
  x,
  y,
  viewportWidth = null,
  viewportHeight = null,
  button = "none",
  pressedButton = null,
  clickCount = 0,
  modifiers = {},
}) {
  const btn = translateMouseButton(button);
  const buttons = type === "mousePressed"
    ? cdpMouseButtonsMask(btn)
    : type === "mouseMoved"
      ? cdpMouseButtonsMask(pressedButton)
      : 0;
  return {
    type,
    x: clampViewportCoord(x, viewportWidth),
    y: clampViewportCoord(y, viewportHeight),
    modifiers: cdpModifiers(modifiers),
    button: btn,
    buttons,
    clickCount: Number.isFinite(clickCount) ? clickCount : 0,
  };
}

export function cdpWheelParams({
  x,
  y,
  viewportWidth = null,
  viewportHeight = null,
  deltaX = 0,
  deltaY = 0,
  modifiers = {},
}) {
  // GPUI scroll deltas follow macOS content-scroll sign (positive = scroll up/left);
  // Chromium CDP mouseWheel expects positive deltaY to scroll down.
  const dx = Number.isFinite(deltaX) ? -deltaX : 0;
  const dy = Number.isFinite(deltaY) ? -deltaY : 0;
  return {
    type: "mouseWheel",
    x: clampViewportCoord(x, viewportWidth),
    y: clampViewportCoord(y, viewportHeight),
    deltaX: Math.round(dx),
    deltaY: Math.round(dy),
    modifiers: cdpModifiers(modifiers),
  };
}

// Keys reserved for Herdr window/tab/pane management so browser pane never swallows them.
const HERDR_RESERVED_CHORDS = new Set([
  "cmd-w",
  "cmd-shift-w",
  "cmd-p",
  "cmd-d",
  "cmd-shift-d",
  "cmd-t",
  "cmd-n",
  "cmd-q",
  "cmd-\\",
  "cmd-.",
  "cmd-,",
  "cmd-shift-[",
  "cmd-shift-]",
  "cmd-shift-e",
  "cmd-shift-v",
  "cmd-shift-i",
  "cmd-shift-m",
  "cmd-shift-enter",
  "cmd-alt-f",
  "cmd-alt-p",
  "cmd-alt-n",
  "cmd-alt-shift-n",
  "cmd-alt-shift-c",
  "cmd-alt-shift-t",
  "cmd-=",
  "cmd-+",
  "cmd--",
  "cmd-0",
]);

export function classifyBrowserShortcut(event) {
  if (!event) return null;
  const chord = String(event.keystroke ?? "").toLowerCase();
  if (HERDR_RESERVED_CHORDS.has(chord)) return { action: "passthrough" };
  if (/^cmd-[1-9]$/.test(chord)) return { action: "passthrough" };
  if (/^cmd-alt-(left|right|up|down)$/.test(chord)) return { action: "passthrough" };

  if (chord === "cmd-l") return { action: "focus_url" };
  if (chord === "cmd-r" || chord === "cmd-shift-r") {
    return { action: "reload", ignoreCache: chord === "cmd-shift-r" };
  }
  if (chord === "cmd-[") return { action: "back" };
  if (chord === "cmd-]") return { action: "forward" };
  if (chord === "cmd-c") return { action: "copy" };
  if (chord === "cmd-v") return { action: "paste" };
  if (chord === "cmd-x") return { action: "cut" };
  if (chord === "cmd-a") return { action: "select_all" };
  if (chord === "cmd-z") return { action: "undo" };
  if (chord === "cmd-shift-z") return { action: "redo" };
  return null;
}

const SPECIAL_KEYS = {
  enter: { key: "Enter", code: "Enter", vk: 13, text: "\r" },
  return: { key: "Enter", code: "Enter", vk: 13, text: "\r" },
  backspace: { key: "Backspace", code: "Backspace", vk: 8 },
  delete: { key: "Delete", code: "Delete", vk: 46 },
  tab: { key: "Tab", code: "Tab", vk: 9 },
  escape: { key: "Escape", code: "Escape", vk: 27 },
  space: { key: " ", code: "Space", vk: 32, text: " " },
  left: { key: "ArrowLeft", code: "ArrowLeft", vk: 37 },
  up: { key: "ArrowUp", code: "ArrowUp", vk: 38 },
  right: { key: "ArrowRight", code: "ArrowRight", vk: 39 },
  down: { key: "ArrowDown", code: "ArrowDown", vk: 40 },
  home: { key: "Home", code: "Home", vk: 36 },
  end: { key: "End", code: "End", vk: 35 },
  pageup: { key: "PageUp", code: "PageUp", vk: 33 },
  page_up: { key: "PageUp", code: "PageUp", vk: 33 },
  pagedown: { key: "PageDown", code: "PageDown", vk: 34 },
  page_down: { key: "PageDown", code: "PageDown", vk: 34 },
  f1: { key: "F1", code: "F1", vk: 112 },
  f2: { key: "F2", code: "F2", vk: 113 },
  f3: { key: "F3", code: "F3", vk: 114 },
  f4: { key: "F4", code: "F4", vk: 115 },
  f5: { key: "F5", code: "F5", vk: 116 },
  f6: { key: "F6", code: "F6", vk: 117 },
  f7: { key: "F7", code: "F7", vk: 118 },
  f8: { key: "F8", code: "F8", vk: 119 },
  f9: { key: "F9", code: "F9", vk: 120 },
  f10: { key: "F10", code: "F10", vk: 121 },
  f11: { key: "F11", code: "F11", vk: 122 },
  f12: { key: "F12", code: "F12", vk: 123 },
};

function keyCodeForAscii(ch) {
  if (!ch || ch.length !== 1) return { code: "", vk: 0 };
  const upper = ch.toUpperCase();
  const c = upper.charCodeAt(0);
  if (c >= 65 && c <= 90) return { code: `Key${upper}`, vk: c };
  if (c >= 48 && c <= 57) return { code: `Digit${upper}`, vk: c };
  return { code: "", vk: 0 };
}

export function translateKeyEvent(event, phase = "keyDown") {
  if (!event) return null;
  const rawKey = String(event.key ?? "");
  const lower = rawKey.toLowerCase();
  const mods = cdpModifiers(event.modifiers);
  const autoRepeat = Boolean(event.is_held);
  const special = SPECIAL_KEYS[lower];

  if (special) {
    const type = phase === "keyUp"
      ? "keyUp"
      : (special.text && !(mods & (2 | 4)) ? "keyDown" : "rawKeyDown");
    const out = {
      type,
      key: special.key,
      code: special.code,
      windowsVirtualKeyCode: special.vk,
      nativeVirtualKeyCode: special.vk,
      modifiers: mods,
      autoRepeat,
    };
    if (type === "keyDown" && special.text) {
      out.text = special.text;
      out.unmodifiedText = special.text;
    }
    return out;
  }

  const keyChar = typeof event.key_char === "string" && event.key_char.length > 0 ? event.key_char : null;
  const hasCommandOrCtrl = Boolean(event.modifiers?.platform || event.modifiers?.control);
  const key = keyChar && !hasCommandOrCtrl ? keyChar : (rawKey.length === 1 && event.modifiers?.shift ? rawKey.toUpperCase() : rawKey);
  const { code, vk } = keyCodeForAscii(rawKey);

  if (phase === "keyUp") {
    return {
      type: "keyUp",
      key: key || "Unidentified",
      ...(code ? { code } : {}),
      ...(vk ? { windowsVirtualKeyCode: vk, nativeVirtualKeyCode: vk } : {}),
      modifiers: mods,
    };
  }

  if (keyChar && !hasCommandOrCtrl) {
    return {
      type: "keyDown",
      key: keyChar,
      text: keyChar,
      unmodifiedText: rawKey.length === 1 ? rawKey : keyChar,
      ...(code ? { code } : {}),
      ...(vk ? { windowsVirtualKeyCode: vk, nativeVirtualKeyCode: vk } : {}),
      modifiers: mods,
      autoRepeat,
    };
  }

  return {
    type: "rawKeyDown",
    key: key || "Unidentified",
    ...(code ? { code } : {}),
    ...(vk ? { windowsVirtualKeyCode: vk, nativeVirtualKeyCode: vk } : {}),
    modifiers: mods,
    autoRepeat,
  };
}

export class FrameRing {
  constructor(depth = FRAME_RING_DEPTH, keepOnDisk = FRAME_KEEP_ON_DISK) {
    this.depth = Math.max(2, depth);
    this.keepOnDisk = Math.max(this.depth, keepOnDisk);
    this.rendered = [];
    this.onDisk = [];
  }

  push(relPath) {
    this.rendered.push(relPath);
    if (this.rendered.length > this.depth) {
      this.rendered.splice(0, this.rendered.length - this.depth);
    }
    this.onDisk.push(relPath);
    const evict = [];
    while (this.onDisk.length > this.keepOnDisk) {
      evict.push(this.onDisk.shift());
    }
    return evict;
  }

  paths() {
    return this.rendered;
  }

  drainAll() {
    const all = [...this.onDisk];
    this.rendered = [];
    this.onDisk = [];
    return all;
  }
}

// Serialized 1-in-flight CDP command pump for input and control commands.
// Keeping at most 1 request/reply in flight prevents overflowing Herdr's 8-message
// WebSocket incoming buffer and 8-slot command queue under rapid trackpad/mouse bursts.
export class CdpInputPump {
  constructor(sendFn) {
    this.sendFn = sendFn;
    this.discrete = [];
    this.pendingMove = null;
    this.pendingWheel = null;
    this.inFlight = false;
    this.stopped = false;
  }

  enqueueMove(params) {
    if (this.stopped || !params) return;
    this.pendingMove = params;
    this.kick();
  }

  enqueueWheel(params) {
    if (this.stopped || !params) return;
    if (this.pendingWheel) {
      this.pendingWheel = {
        ...params,
        deltaX: Math.round((this.pendingWheel.deltaX || 0) + (params.deltaX || 0)),
        deltaY: Math.round((this.pendingWheel.deltaY || 0) + (params.deltaY || 0)),
      };
    } else {
      this.pendingWheel = { ...params };
    }
    this.kick();
  }

  flushContinuousIntoDiscrete() {
    if (this.pendingWheel) {
      this.discrete.push({ method: "Input.dispatchMouseEvent", params: this.pendingWheel });
      this.pendingWheel = null;
    }
    if (this.pendingMove) {
      this.discrete.push({ method: "Input.dispatchMouseEvent", params: this.pendingMove });
      this.pendingMove = null;
    }
  }

  enqueueDiscrete(method, params) {
    if (this.stopped) return;
    this.flushContinuousIntoDiscrete();
    this.discrete.push({ method, params });
    this.kick();
  }

  enqueueRequest(method, params = {}) {
    if (this.stopped) return Promise.reject(new Error("CDP pump stopped"));
    return new Promise((resolve, reject) => {
      this.discrete.push({ method, params, resolve, reject });
      this.kick();
    });
  }

  nextItem() {
    if (this.discrete.length > 0) return this.discrete.shift();
    if (this.pendingWheel) {
      const params = this.pendingWheel;
      this.pendingWheel = null;
      return { method: "Input.dispatchMouseEvent", params };
    }
    if (this.pendingMove) {
      const params = this.pendingMove;
      this.pendingMove = null;
      return { method: "Input.dispatchMouseEvent", params };
    }
    return null;
  }

  kick() {
    if (this.stopped || this.inFlight) return;
    const item = this.nextItem();
    if (!item) return;
    this.inFlight = true;
    let promise;
    try {
      promise = Promise.resolve(this.sendFn(item.method, item.params));
    } catch (err) {
      promise = Promise.reject(err);
    }
    promise
      .then((res) => {
        if (item.resolve) item.resolve(res);
      })
      .catch((err) => {
        if (item.reject) item.reject(err);
      })
      .finally(() => {
        this.inFlight = false;
        this.kick();
      });
  }

  stop() {
    this.stopped = true;
    this.pendingMove = null;
    this.pendingWheel = null;
    const items = this.discrete.splice(0);
    for (const item of items) {
      if (item.reject) item.reject(new Error("CDP pump stopped"));
    }
  }
}

export function shouldCloseBrowserDaemon(targetInfos, closingTargetId = null) {
  if (!Array.isArray(targetInfos)) return false;
  const remaining = targetInfos.filter(
    (t) => t && t.type === "page" && t.targetId !== closingTargetId
  );
  if (remaining.length > 1) return false;
  if (remaining.length === 1 && remaining[0].url && remaining[0].url !== "about:blank") {
    return false;
  }
  return true;
}

export function shellQuote(arg) {
  return `'${String(arg).replace(/'/g, "'\\''")}'`;
}

export function sanitizeMachineHost(machine) {
  if (!machine || typeof machine !== "string") return null;
  const trimmed = machine.trim();
  if (!trimmed || /[\s'"`$;|&<>\\\n\r]/.test(trimmed)) return null;
  return trimmed;
}

export function buildChromeDaemonLaunchScript({
  cdpPort,
  userDataDir,
  socksPort = null,
  machine = null,
  logFile,
  pidFile,
  sshPidFile = null,
}) {
  const safeHost = sanitizeMachineHost(machine);
  const proxyArgs = socksPort && safeHost
    ? [
        `--proxy-server=socks5://127.0.0.1:${socksPort}`,
        "--proxy-bypass-list=<-loopback>",
      ]
    : [];

  const chromeArgs = [
    "--headless=new",
    `--remote-debugging-port=${cdpPort}`,
    `--user-data-dir=${userDataDir}`,
    "--no-first-run",
    "--no-default-browser-check",
    "--disable-background-networking",
    "--disable-sync",
    "--disable-features=Translate,MediaRouter",
    "--window-size=1200,900",
    `--force-device-scale-factor=${DEFAULT_DEVICE_SCALE}`,
    ...proxyArgs,
    "about:blank",
  ].map(shellQuote).join(" ");

  const lines = [
    "set -eu",
    `mkdir -p ${shellQuote(userDataDir)}`,
    'CHROME=""',
    'for cand in "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" "/Applications/Chromium.app/Contents/MacOS/Chromium" "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser" "$(command -v google-chrome 2>/dev/null || true)" "$(command -v chromium 2>/dev/null || true)" "$(command -v chromium-browser 2>/dev/null || true)"; do',
    '  if [ -n "$cand" ] && [ -x "$cand" ]; then CHROME="$cand"; break; fi',
    "done",
    'if [ -z "$CHROME" ]; then echo "NO_CHROME_BINARY" >&2; exit 2; fi',
  ];

  if (socksPort && safeHost && sshPidFile) {
    lines.push(
      `ssh -N -o BatchMode=yes -o ExitOnForwardFailure=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -D 127.0.0.1:${socksPort} ${shellQuote(safeHost)} </dev/null >/dev/null 2>&1 &`,
      "SSH_PID=$!",
      `echo "$SSH_PID" > ${shellQuote(sshPidFile)}`,
      `for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do`,
      `  if nc -z 127.0.0.1 ${socksPort} >/dev/null 2>&1; then break; fi`,
      '  if ! kill -0 "$SSH_PID" 2>/dev/null; then echo "SSH_PROXY_FAILED" >&2; exit 3; fi',
      "  sleep 0.15",
      "done"
    );
  }

  lines.push(
    `"$CHROME" ${chromeArgs} </dev/null >${shellQuote(logFile)} 2>&1 &`,
    "CHROME_PID=$!",
    `echo "$CHROME_PID" > ${shellQuote(pidFile)}`,
    'echo "OK:$CHROME_PID:${SSH_PID:-}"'
  );
  return lines.join("\n");
}
