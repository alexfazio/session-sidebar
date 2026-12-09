import test from "node:test";
import assert from "node:assert/strict";

import {
  CdpInputPump,
  DEFAULT_BROWSER_URL,
  FrameRing,
  buildChromeDaemonLaunchScript,
  cdpModifiers,
  cdpMouseParams,
  cdpWheelParams,
  classifyBrowserShortcut,
  contextKeyForMachine,
  displayHostForUrl,
  normalizeBrowserUrl,
  sanitizeMachineHost,
  shouldCloseBrowserDaemon,
  translateKeyEvent,
} from "../../herdr/mods/session-sidebar/lib/browser_cdp.js";

test("normalizeBrowserUrl resolves domains, localhost/ports, schemes, and search queries", () => {
  assert.equal(normalizeBrowserUrl(""), DEFAULT_BROWSER_URL);
  assert.equal(normalizeBrowserUrl("fly.io"), "https://fly.io");
  assert.equal(normalizeBrowserUrl("https://fly.io/docs"), "https://fly.io/docs");
  assert.equal(normalizeBrowserUrl("localhost:3000"), "http://localhost:3000");
  assert.equal(normalizeBrowserUrl(":8080/health"), "http://localhost:8080/health");
  assert.equal(normalizeBrowserUrl("127.0.0.1:5173"), "http://127.0.0.1:5173");
  assert.equal(normalizeBrowserUrl("herdr kitty graphics"), "https://www.google.com/search?q=herdr%20kitty%20graphics");
});

test("displayHostForUrl extracts clean hostnames without www prefix", () => {
  assert.equal(displayHostForUrl("https://www.fly.io/docs"), "fly.io");
  assert.equal(displayHostForUrl("http://localhost:3000/app"), "localhost:3000");
  assert.equal(displayHostForUrl("about:blank"), "");
});

test("CDP mouse, wheel, and keyboard translators map GPUI events accurately", () => {
  assert.equal(cdpModifiers({ alt: true, control: false, platform: true, shift: true }), 1 | 4 | 8);

  const click = cdpMouseParams({
    type: "mousePressed",
    x: 323.4,
    y: 47.8,
    viewportWidth: 1080,
    viewportHeight: 992,
    button: "left",
    clickCount: 1,
    modifiers: { shift: true },
  });
  assert.deepEqual(click, {
    type: "mousePressed",
    x: 323,
    y: 48,
    modifiers: 8,
    button: "left",
    buttons: 1,
    clickCount: 1,
  });

  // Wheel inverts macOS content scroll delta so scrolling down passes positive deltaY to Chromium
  const wheel = cdpWheelParams({ x: 500, y: 400, deltaX: 0, deltaY: -120 });
  assert.equal(wheel.type, "mouseWheel");
  assert.equal(wheel.deltaY, 120);

  // Printable character key
  const k = translateKeyEvent({ key: "f", key_char: "f", modifiers: {}, is_held: false }, "keyDown");
  assert.equal(k.type, "keyDown");
  assert.equal(k.text, "f");
  assert.equal(k.code, "KeyF");
  assert.equal(k.windowsVirtualKeyCode, 70);

  // Special Enter key
  const enter = translateKeyEvent({ key: "enter", modifiers: {}, is_held: false }, "keyDown");
  assert.equal(enter.type, "keyDown");
  assert.equal(enter.key, "Enter");
  assert.equal(enter.text, "\r");
  assert.equal(enter.windowsVirtualKeyCode, 13);

  // Backspace
  const bs = translateKeyEvent({ key: "backspace", modifiers: {}, is_held: false }, "keyDown");
  assert.equal(bs.type, "rawKeyDown");
  assert.equal(bs.key, "Backspace");
  assert.equal(bs.windowsVirtualKeyCode, 8);
});

test("classifyBrowserShortcut handles browser shortcuts and passes through Herdr window/tab/pane chords", () => {
  assert.deepEqual(classifyBrowserShortcut({ keystroke: "cmd-l" }), { action: "focus_url" });
  assert.deepEqual(classifyBrowserShortcut({ keystroke: "cmd-r" }), { action: "reload", ignoreCache: false });
  assert.deepEqual(classifyBrowserShortcut({ keystroke: "cmd-shift-r" }), { action: "reload", ignoreCache: true });
  assert.deepEqual(classifyBrowserShortcut({ keystroke: "cmd-[" }), { action: "back" });
  assert.deepEqual(classifyBrowserShortcut({ keystroke: "cmd-]" }), { action: "forward" });
  assert.deepEqual(classifyBrowserShortcut({ keystroke: "cmd-c" }), { action: "copy" });
  assert.deepEqual(classifyBrowserShortcut({ keystroke: "cmd-v" }), { action: "paste" });

  // Herdr bindings pass through untouched
  for (const chord of ["cmd-w", "cmd-shift-w", "cmd-p", "cmd-d", "cmd-shift-]", "cmd-1", "cmd-alt-left"]) {
    assert.deepEqual(classifyBrowserShortcut({ keystroke: chord }), { action: "passthrough" });
  }
  assert.equal(classifyBrowserShortcut({ keystroke: "a" }), null);
});

test("FrameRing keeps a 4-frame non-flashing stack and evicts old disk paths cleanly", () => {
  const ring = new FrameRing(4, 6);
  const evicted = [];
  for (let i = 1; i <= 8; i++) {
    evicted.push(...ring.push(`.browser-frames/p-${i}.jpg`));
  }
  assert.deepEqual(ring.paths(), [
    ".browser-frames/p-5.jpg",
    ".browser-frames/p-6.jpg",
    ".browser-frames/p-7.jpg",
    ".browser-frames/p-8.jpg",
  ]);
  assert.deepEqual(evicted, [".browser-frames/p-1.jpg", ".browser-frames/p-2.jpg"]);
  assert.equal(ring.drainAll().length, 6);
  assert.deepEqual(ring.paths(), []);
});

test("buildChromeDaemonLaunchScript builds local and SSH-proxied headless Chrome commands safely", () => {
  assert.equal(contextKeyForMachine(null), "local");
  assert.equal(contextKeyForMachine("hetzner-devbox"), "ssh-hetzner-devbox");
  assert.equal(sanitizeMachineHost("hetzner-devbox; rm -rf /"), null);

  const localScript = buildChromeDaemonLaunchScript({
    cdpPort: 0,
    userDataDir: "/tmp/prof",
    logFile: "/tmp/chrome.log",
    pidFile: "/tmp/chrome.pid",
  });
  assert.match(localScript, /--headless=new/);
  assert.match(localScript, /--remote-debugging-port=0/);
  assert.doesNotMatch(localScript, /--proxy-server=/);

  const remoteScript = buildChromeDaemonLaunchScript({
    cdpPort: 0,
    userDataDir: "/tmp/prof-rem",
    socksPort: 43210,
    machine: "hetzner-devbox",
    logFile: "/tmp/chrome.log",
    pidFile: "/tmp/chrome.pid",
    sshPidFile: "/tmp/ssh.pid",
  });
  assert.match(remoteScript, /ssh -N .* -D 127\.0\.0\.1:43210 'hetzner-devbox'/);
  assert.match(remoteScript, /--proxy-server=socks5:\/\/127\.0\.0\.1:43210/);
  assert.match(remoteScript, /--proxy-bypass-list=<-loopback>/);
});

test("CdpInputPump keeps at most 1 CDP call in flight, coalesces moves and sums wheel deltas, and preserves click order", async () => {
  const sent = [];
  let inFlight = 0;
  let maxInFlight = 0;
  const resolvers = [];

  const pump = new CdpInputPump((method, params) => {
    inFlight++;
    maxInFlight = Math.max(maxInFlight, inFlight);
    sent.push({ method, params });
    return new Promise((resolve) => {
      resolvers.push(() => {
        inFlight--;
        resolve();
      });
    });
  });

  // Flood 30 trackpad scroll events + 10 mouse moves while the first call is still in flight
  for (let i = 0; i < 10; i++) {
    pump.enqueueMove({ type: "mouseMoved", x: 100 + i * 10, y: 50, modifiers: 0, button: "none", buttons: 0, clickCount: 0 });
  }
  for (let i = 0; i < 30; i++) {
    pump.enqueueWheel({ type: "mouseWheel", x: 190, y: 50, deltaX: 1, deltaY: 25, modifiers: 0 });
  }
  // Then queue a click (move + press + release)
  pump.enqueueMove({ type: "mouseMoved", x: 492, y: 48, modifiers: 0, button: "none", buttons: 0, clickCount: 0 });
  pump.enqueueDiscrete("Input.dispatchMouseEvent", { type: "mousePressed", x: 492, y: 48, button: "left", buttons: 1, clickCount: 1, modifiers: 0 });
  pump.enqueueDiscrete("Input.dispatchMouseEvent", { type: "mouseReleased", x: 492, y: 48, button: "left", buttons: 0, clickCount: 1, modifiers: 0 });

  // Drain every queued call one by one
  while (resolvers.length > 0) {
    resolvers.shift()();
    await new Promise((r) => setImmediate(r));
  }

  // Strictly 1 CDP request in flight at all times (impossible to overflow Herdr's 8-message WebSocket cap)
  assert.equal(maxInFlight, 1);

  // Wheel deltas were summed without losing a single pixel (30 * 25 = 750, 30 * 1 = 30)
  const wheels = sent.filter((s) => s.params.type === "mouseWheel");
  assert.equal(wheels.length, 1);
  assert.equal(wheels[0].params.deltaY, 750);
  assert.equal(wheels[0].params.deltaX, 30);

  // Final click preserved move -> mousePressed -> mouseReleased order
  const pressIdx = sent.findIndex((s) => s.params.type === "mousePressed");
  const releaseIdx = sent.findIndex((s) => s.params.type === "mouseReleased");
  assert.ok(pressIdx > 0);
  assert.equal(releaseIdx, pressIdx + 1);
  assert.equal(sent[pressIdx - 1].params.type, "mouseMoved");
  assert.equal(sent[pressIdx - 1].params.x, 492);
});

test("shouldCloseBrowserDaemon only shuts down Chrome when no other live pane targets remain", () => {
  const initialBlank = { targetId: "T0", type: "page", url: "about:blank" };
  const paneA = { targetId: "TA", type: "page", url: "https://fly.io/" };
  const paneB = { targetId: "TB", type: "page", url: "https://docs.fly.io/" };
  const iframe = { targetId: "IF1", type: "iframe", url: "https://js.stripe.com/" };
  const ui = { targetId: "UI1", type: "browser_ui", url: "chrome://omnibox/" };

  // Closing paneA while paneB is still open must NOT close Chrome
  assert.equal(shouldCloseBrowserDaemon([initialBlank, paneA, paneB, iframe, ui], "TA"), false);
  // Closing paneB when only the initial about:blank stub remains SHOULD close Chrome
  assert.equal(shouldCloseBrowserDaemon([initialBlank, paneB, ui], "TB"), true);
  // Even if Chrome already removed TB from targetInfos
  assert.equal(shouldCloseBrowserDaemon([initialBlank, ui], "TB"), true);
  // If another about:blank pane tab is open alongside Chrome's initial about:blank stub (2 blanks), keep alive
  assert.equal(shouldCloseBrowserDaemon([initialBlank, { targetId: "TC", type: "page", url: "about:blank" }], "TA"), false);
});
