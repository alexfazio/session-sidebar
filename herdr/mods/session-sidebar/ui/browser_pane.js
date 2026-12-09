// Native GPUI interactive browser pane controller (`part: "browser"`).
// Uses two dedicated Chrome DevTools Protocol sockets (streamCdp for ack-gated screencast frames,
// inputCdp behind a strictly 1-in-flight CdpInputPump) with Page.enable/Runtime.enable disabled
// so Herdr's 8-message WebSocket incoming buffer and 8-slot command queue can never overflow.

import * as fs from "fs/promises";
import { InputState } from "gpui-base";
import { appHome, checking, exec, panes, props, setShared, settings, shared } from "herdr";
import {
  CdpInputPump,
  DEFAULT_DEVICE_SCALE,
  FRAMES_SUBDIR,
  FrameRing,
  cdpMouseParams,
  cdpWheelParams,
  classifyBrowserShortcut,
  contextKeyForMachine,
  deleteBrowserPaneMeta,
  displayHostForUrl,
  normalizeBrowserUrl,
  sanitizeMachineHost,
  setBrowserPaneMeta,
  shellQuote,
  shouldCloseBrowserDaemon,
  translateKeyEvent,
} from "../lib/browser_cdp.js";
import {
  CdpClient,
  decodeBase64Bytes,
  ensureChromeDaemon,
  safeUnlink,
  sleep,
  trackBrowserContext,
  untrackBrowserContext,
} from "./browser_runtime.js";
import { renderBrowserPane } from "./browser_view.js";

export const BROWSER_META_SHARED_KEY = "ss_browser_pane_meta";

const claimedPaneIds = new Set();
let paneSeq = 0;

function updateSharedBrowserMeta(paneId, meta) {
  if (!paneId) return;
  try {
    const cur = shared(BROWSER_META_SHARED_KEY);
    const next = cur && typeof cur === "object" ? { ...cur } : {};
    if (meta === null) delete next[paneId];
    else next[paneId] = meta;
    setShared(BROWSER_META_SHARED_KEY, next);
  } catch {
    // ignore outside host call
  }
}

export class BrowserPane {
  constructor(options, cx) {
    this.paneId = options?.pane ?? props()?.pane ?? null;
    this.claimPaneId();
    this.paneTag = `${String(this.paneId ?? `b${++paneSeq}`).replace(/[^a-zA-Z0-9_-]/g, "")}-${Date.now().toString(36)}-${++paneSeq}`;
    this.machine = sanitizeMachineHost(options?.machine ?? null);
    this.ctxKey = contextKeyForMachine(this.machine);
    this.initialUrl = typeof options?.url === "string" && options.url.trim()
      ? normalizeBrowserUrl(options.url)
      : null;

    this.currentUrl = this.initialUrl ?? "";
    this.pageTitle = "";
    this.loading = Boolean(this.initialUrl);
    this.statusText = this.initialUrl
      ? (this.machine ? `Connecting via ${this.machine}…` : "Starting browser…")
      : (this.machine ? `Ready · ${this.machine}` : "Ready");
    this.errorText = null;
    this.canGoBack = false;
    this.canGoForward = false;

    this.viewportWidth = 1080;
    this.viewportHeight = 900;
    this.measuredViewport = false;
    this.lastAppliedViewport = null;
    this.resizeGen = 0;
    this.syncGen = 0;
    this.syncInFlight = false;

    this.frameSeq = 0;
    this.frameRing = new FrameRing();
    this.frameWriteChain = Promise.resolve();
    this.closed = false;

    this.daemon = null;
    this.browserCdp = null;
    this.streamCdp = null;
    this.inputCdp = null;
    this.inputPump = null;
    this.targetId = null;
    this.sessionReady = false;
    this.reconnecting = false;
    this.reconnectAttempts = 0;
    this.pendingNavigateUrl = null;

    this.urlFocused = false;
    this.pressedButton = null;
    this.pressedButtons = new Set();

    this.viewportFocus = cx.focus_handle();
    this.urlInput = InputState.new({
      placeholder: this.machine
        ? `Search or enter URL (via ${this.machine})…`
        : "Search or enter URL…",
      value: this.currentUrl,
    });
    this.urlInput.on("focus", (_e, c) => {
      this.urlFocused = true;
      c.notify();
    });
    this.urlInput.on("blur", (_e, c) => {
      this.urlFocused = false;
      c.notify();
    });

    this.publishMeta();

    if (checking()) return;

    trackBrowserContext(this.ctxKey, this.paneTag);

    if (!this.initialUrl) {
      this.urlInput.focus();
    }

    cx.spawn(async (c) => {
      await this.connectSession(c);
    });
  }

  claimPaneId() {
    if (this.paneId) {
      claimedPaneIds.add(this.paneId);
      return this.paneId;
    }
    try {
      const modPanes = panes().filter((p) => p.mod === "session-sidebar" && !p.terminal);
      const match = modPanes.find((p) => p.focused && !claimedPaneIds.has(p.pane))
        ?? [...modPanes].reverse().find((p) => !claimedPaneIds.has(p.pane));
      if (match?.pane) {
        this.paneId = match.pane;
        claimedPaneIds.add(this.paneId);
      }
    } catch {
      // ignore outside host call
    }
    return this.paneId;
  }

  publishMeta() {
    const id = this.claimPaneId();
    if (!id) return;
    const host = displayHostForUrl(this.currentUrl);
    const meta = {
      title: this.pageTitle || host || "Browser",
      host,
      url: this.currentUrl,
      machine: this.machine,
      loading: this.loading,
    };
    setBrowserPaneMeta(id, meta);
    updateSharedBrowserMeta(id, meta);
  }

  async attachPageSockets(cx) {
    const pageWsUrl = `ws://127.0.0.1:${this.daemon.port}/devtools/page/${this.targetId}`;
    const onUnexpectedClose = (err, c) => this.handleUnexpectedDisconnect(err, c);

    const stream = await CdpClient.connect(pageWsUrl, cx, { onClose: onUnexpectedClose });
    if (this.closed) {
      await stream.close();
      return false;
    }
    const input = await CdpClient.connect(pageWsUrl, cx, { onClose: onUnexpectedClose });
    if (this.closed) {
      await stream.close();
      await input.close();
      return false;
    }

    this.streamCdp = stream;
    this.inputCdp = input;
    this.inputPump = new CdpInputPump((method, params) => {
      if (this.closed || !this.inputCdp || this.inputCdp.closed) {
        return Promise.reject(new Error("CDP input socket closed"));
      }
      return this.inputCdp.send(method, params);
    });
    this.wireStreamEvents();
    return true;
  }

  async connectSession(cx) {
    try {
      this.daemon = await ensureChromeDaemon(this.machine, cx);
      if (this.closed) return;

      this.browserCdp = await CdpClient.connect(this.daemon.wsUrl, cx, {
        onClose: (err, c) => this.handleUnexpectedDisconnect(err, c),
      });
      if (this.closed) {
        await this.browserCdp.close();
        return;
      }

      const startUrl = this.pendingNavigateUrl ?? this.initialUrl ?? "about:blank";
      const created = await this.browserCdp.send("Target.createTarget", { url: startUrl });
      this.targetId = created.targetId;
      if (this.closed) {
        await this.browserCdp.send("Target.closeTarget", { targetId: this.targetId }).catch(() => {});
        return;
      }

      if (!(await this.attachPageSockets(cx))) return;
      await this.applyViewportMetrics(true);

      this.sessionReady = true;
      this.reconnectAttempts = 0;
      this.errorText = null;
      this.statusText = "";

      const navTarget = this.pendingNavigateUrl ?? this.initialUrl;
      this.pendingNavigateUrl = null;
      if (navTarget && navTarget !== "about:blank") {
        await this.inputPump.enqueueRequest("Page.navigate", { url: navTarget });
        this.viewportFocus.focus();
        this.scheduleStateSync(cx, 250);
      }
      cx.notify();
    } catch (err) {
      this.loading = false;
      this.errorText = String(err?.message ?? err);
      this.statusText = "";
      cx.notify();
    }
  }

  handleUnexpectedDisconnect(err, cx) {
    if (this.closed || this.reconnecting) return;
    this.reconnecting = true;
    this.sessionReady = false;
    this.inputPump?.stop();
    this.inputPump = null;

    const oldStream = this.streamCdp;
    const oldInput = this.inputCdp;
    this.streamCdp = null;
    this.inputCdp = null;

    cx.spawn(async (c) => {
      await Promise.all([
        oldStream?.close().catch(() => {}),
        oldInput?.close().catch(() => {}),
      ]);

      if (this.closed) return;
      this.reconnectAttempts++;
      if (this.reconnectAttempts > 3) {
        this.reconnecting = false;
        this.loading = false;
        this.errorText = `Browser connection lost: ${err?.message ?? err ?? "socket closed"}`;
        this.publishMeta();
        c.notify();
        return;
      }

      try {
        await sleep(c, 150);
        if (this.closed) return;

        // First try re-attaching directly to the existing page target if Chrome is still alive.
        let attached = false;
        if (this.daemon?.port && this.targetId && this.browserCdp && !this.browserCdp.closed) {
          try {
            attached = await this.attachPageSockets(c);
          } catch {
            attached = false;
          }
        }

        if (!attached && !this.closed) {
          await this.browserCdp?.close().catch(() => {});
          this.browserCdp = null;
          this.targetId = null;
          this.pendingNavigateUrl = this.currentUrl && this.currentUrl !== "about:blank"
            ? this.currentUrl
            : this.pendingNavigateUrl;
          this.reconnecting = false;
          await this.connectSession(c);
          return;
        }

        if (this.closed) return;
        await this.applyViewportMetrics(true);
        this.sessionReady = true;
        this.reconnecting = false;
        this.errorText = null;
        this.scheduleStateSync(c, 150);
        c.notify();
      } catch (recErr) {
        this.reconnecting = false;
        this.loading = false;
        this.errorText = `Browser reconnect failed: ${recErr?.message ?? recErr}`;
        this.publishMeta();
        c.notify();
      }
    });
  }

  wireStreamEvents() {
    this.streamCdp.on("Page.screencastFrame", (params, c) => {
      if (this.closed || !params?.data) return;
      const { data, sessionId } = params;
      const streamRef = this.streamCdp;
      this.frameWriteChain = this.frameWriteChain.then(async () => {
        if (this.closed) return;
        const seq = ++this.frameSeq;
        const relPath = `${FRAMES_SUBDIR}/${this.paneTag}-${seq}.jpg`;
        const absPath = `${appHome()}/${relPath}`;
        try {
          const bytes = decodeBase64Bytes(data);
          await fs.writeFile(absPath, bytes);
          if (this.closed) {
            await safeUnlink(absPath);
            return;
          }
          this.reconnectAttempts = 0;
          const evict = this.frameRing.push(relPath);
          c.notify();
          for (const oldRel of evict) {
            safeUnlink(`${appHome()}/${oldRel}`);
          }
          if (this.currentUrl && this.currentUrl !== "about:blank") {
            this.scheduleStateSync(c, 220);
          }
        } catch {
          // ignore transient frame write error
        } finally {
          if (!this.closed && streamRef && !streamRef.closed) {
            await streamRef.send("Page.screencastFrameAck", { sessionId }).catch(() => {});
          }
        }
      });
    });
  }

  scheduleStateSync(cx, delayMs = 220) {
    if (this.closed || !cx) return;
    const gen = ++this.syncGen;
    cx.timer.after(delayMs, (c) => {
      if (this.closed || gen !== this.syncGen) return;
      c.spawn((c2) => this.syncPageState(c2));
    });
  }

  async syncPageState(cx) {
    if (this.closed || !this.inputPump || !this.sessionReady || this.syncInFlight) return;
    this.syncInFlight = true;
    try {
      const hist = await this.inputPump.enqueueRequest("Page.getNavigationHistory");
      if (this.closed) return;
      const entries = hist?.entries ?? [];
      const idx = hist?.currentIndex ?? 0;
      const nextCanGoBack = idx > 0;
      const nextCanGoForward = idx >= 0 && idx < entries.length - 1;
      const cur = entries[idx];
      const nextUrl = cur?.url && cur.url !== "about:blank" ? cur.url : this.currentUrl;
      const nextTitle = cur?.title && cur.title !== cur.url ? cur.title : "";

      let nextLoading = this.loading;
      try {
        const rs = await this.inputPump.enqueueRequest("Runtime.evaluate", {
          expression: "document.readyState",
          returnByValue: true,
        });
        if (typeof rs?.result?.value === "string") {
          nextLoading = rs.result.value !== "complete";
        }
      } catch {
        // page mid-navigation
      }

      if (this.closed) return;
      const changed = (
        nextCanGoBack !== this.canGoBack
        || nextCanGoForward !== this.canGoForward
        || nextUrl !== this.currentUrl
        || nextTitle !== this.pageTitle
        || nextLoading !== this.loading
      );

      this.canGoBack = nextCanGoBack;
      this.canGoForward = nextCanGoForward;
      this.pageTitle = nextTitle;
      this.loading = nextLoading;
      if (nextUrl && nextUrl !== this.currentUrl) {
        this.currentUrl = nextUrl;
        if (!this.urlFocused) this.urlInput.set_value(nextUrl);
      }
      if (changed) {
        this.publishMeta();
        cx.notify();
      }
      if (this.loading && !this.closed) {
        this.scheduleStateSync(cx, 350);
      }
    } catch {
      // ignore transient navigation error
    } finally {
      this.syncInFlight = false;
    }
  }

  async applyViewportMetrics(force = false) {
    if (this.closed || !this.inputPump || !this.streamCdp || this.streamCdp.closed) return;
    const width = Math.max(320, Math.round(this.viewportWidth));
    const height = Math.max(240, Math.round(this.viewportHeight));
    if (
      !force
      && this.lastAppliedViewport
      && this.lastAppliedViewport.width === width
      && this.lastAppliedViewport.height === height
    ) {
      return;
    }
    this.lastAppliedViewport = { width, height };
    try {
      await this.inputPump.enqueueRequest("Emulation.setDeviceMetricsOverride", {
        width,
        height,
        deviceScaleFactor: DEFAULT_DEVICE_SCALE,
        mobile: false,
      });
      await this.streamCdp.send("Page.stopScreencast").catch(() => {});
      await this.streamCdp.send("Page.startScreencast", {
        format: "jpeg",
        quality: 88,
        maxWidth: width * DEFAULT_DEVICE_SCALE,
        maxHeight: height * DEFAULT_DEVICE_SCALE,
        everyNthFrame: 1,
      });
    } catch {
      // ignore if closing or reconnecting
    }
  }

  handleViewportResize(width, height, cx) {
    const zoom = settings()?.zoom || 1;
    const logicalW = Math.max(320, Math.round(width / zoom));
    const logicalH = Math.max(240, Math.round(height / zoom));
    if (this.measuredViewport && logicalW === this.viewportWidth && logicalH === this.viewportHeight) {
      return;
    }
    this.measuredViewport = true;
    this.viewportWidth = logicalW;
    this.viewportHeight = logicalH;
    const gen = ++this.resizeGen;
    cx.timer.after(60, (c) => {
      if (this.closed || gen !== this.resizeGen) return;
      c.spawn(() => this.applyViewportMetrics(false));
    });
  }

  toCssPoint(localPosition) {
    const zoom = settings()?.zoom || 1;
    return {
      x: (localPosition?.x ?? 0) / zoom,
      y: (localPosition?.y ?? 0) / zoom,
    };
  }

  navigate(rawInput, cx) {
    const url = normalizeBrowserUrl(rawInput);
    this.currentUrl = url;
    this.pageTitle = "";
    this.loading = true;
    this.errorText = null;
    this.urlInput.set_value(url);
    this.urlInput.blur();
    this.viewportFocus.focus();
    this.publishMeta();
    cx.notify();

    if (!this.sessionReady || !this.inputPump) {
      this.pendingNavigateUrl = url;
      return;
    }

    cx.spawn(async (c) => {
      try {
        if (this.closed || !this.inputPump) return;
        await this.applyViewportMetrics(false);
        await this.inputPump.enqueueRequest("Page.navigate", { url });
        this.scheduleStateSync(c, 250);
      } catch (err) {
        this.loading = false;
        this.errorText = String(err?.message ?? err);
        c.notify();
      }
    });
  }

  goHistory(delta, cx) {
    if (this.closed || !this.inputPump) return;
    cx.spawn(async (c) => {
      try {
        const hist = await this.inputPump.enqueueRequest("Page.getNavigationHistory");
        const entries = hist?.entries ?? [];
        const targetIdx = (hist?.currentIndex ?? 0) + delta;
        if (targetIdx >= 0 && targetIdx < entries.length) {
          this.loading = true;
          c.notify();
          await this.inputPump.enqueueRequest("Page.navigateToHistoryEntry", { entryId: entries[targetIdx].id });
          this.scheduleStateSync(c, 220);
        }
      } catch {
        // ignore
      }
    });
  }

  reload(ignoreCache, cx) {
    if (this.closed || !this.inputPump) return;
    if (this.loading) {
      this.inputPump.enqueueDiscrete("Page.stopLoading", {});
      this.loading = false;
      this.publishMeta();
      cx.notify();
      return;
    }
    this.loading = true;
    this.publishMeta();
    cx.notify();
    this.inputPump.enqueueDiscrete("Page.reload", { ignoreCache: Boolean(ignoreCache) });
    this.scheduleStateSync(cx, 300);
  }

  dispatchMouseMove(localPosition, modifiers, pressedButton) {
    if (this.closed || !this.inputPump || !localPosition) return;
    const { x, y } = this.toCssPoint(localPosition);
    this.inputPump.enqueueMove(cdpMouseParams({
      type: "mouseMoved",
      x,
      y,
      viewportWidth: this.viewportWidth,
      viewportHeight: this.viewportHeight,
      pressedButton: pressedButton ?? this.pressedButton,
      modifiers,
    }));
  }

  handleMouseDown(button, e, cx) {
    this.urlInput.blur();
    this.viewportFocus.focus();
    if (button === "back") {
      cx.stop_propagation();
      this.goHistory(-1, cx);
      return;
    }
    if (button === "forward") {
      cx.stop_propagation();
      this.goHistory(1, cx);
      return;
    }
    if (this.closed || !this.inputPump || !e.local_position) return;
    this.pressedButtons.add(button);
    this.pressedButton = button;
    const { x, y } = this.toCssPoint(e.local_position);
    this.inputPump.enqueueDiscrete("Input.dispatchMouseEvent", cdpMouseParams({
      type: "mousePressed",
      x,
      y,
      viewportWidth: this.viewportWidth,
      viewportHeight: this.viewportHeight,
      button,
      clickCount: e.click_count || 1,
      modifiers: e.modifiers,
    }));
  }

  handleMouseUp(button, e, cx) {
    if (!this.pressedButtons.delete(button)) return;
    if (this.pressedButton === button) {
      this.pressedButton = this.pressedButtons.size > 0
        ? [...this.pressedButtons][this.pressedButtons.size - 1]
        : null;
    }
    if (this.closed || !this.inputPump || !e.local_position) return;
    if (button === "back" || button === "forward") return;
    const { x, y } = this.toCssPoint(e.local_position);
    this.inputPump.enqueueDiscrete("Input.dispatchMouseEvent", cdpMouseParams({
      type: "mouseReleased",
      x,
      y,
      viewportWidth: this.viewportWidth,
      viewportHeight: this.viewportHeight,
      button,
      clickCount: e.click_count || 1,
      modifiers: e.modifiers,
    }));
    this.scheduleStateSync(cx, 180);
  }

  handleScrollWheel(e) {
    if (this.closed || !this.inputPump || !e.local_position) return;
    const { x, y } = this.toCssPoint(e.local_position);
    const deltaX = e.delta?.x ?? (e.delta_lines?.x ? e.delta_lines.x * 40 : 0);
    const deltaY = e.delta?.y ?? (e.delta_lines?.y ? e.delta_lines.y * 40 : 0);
    this.inputPump.enqueueWheel(cdpWheelParams({
      x,
      y,
      viewportWidth: this.viewportWidth,
      viewportHeight: this.viewportHeight,
      deltaX,
      deltaY,
      modifiers: e.modifiers,
    }));
  }

  handleViewportKeyDown(e, cx) {
    const shortcut = classifyBrowserShortcut(e);
    if (shortcut?.action === "passthrough") return;

    if (shortcut) {
      cx.stop_propagation();
      switch (shortcut.action) {
        case "focus_url":
          this.urlInput.focus();
          cx.notify();
          return;
        case "reload":
          this.reload(Boolean(shortcut.ignoreCache), cx);
          return;
        case "back":
          this.goHistory(-1, cx);
          return;
        case "forward":
          this.goHistory(1, cx);
          return;
        case "copy":
        case "cut":
          if (this.inputPump) {
            const isCut = shortcut.action === "cut";
            cx.spawn(async (c) => {
              try {
                const res = await this.inputPump.enqueueRequest("Runtime.evaluate", {
                  expression: "window.getSelection ? window.getSelection().toString() : ''",
                  returnByValue: true,
                });
                const txt = res?.result?.value;
                if (typeof txt === "string" && txt.length > 0) c.write_to_clipboard(txt);
                if (isCut) {
                  this.inputPump?.enqueueDiscrete("Runtime.evaluate", { expression: "document.execCommand('delete')" });
                }
              } catch {
                // ignore
              }
            });
          }
          return;
        case "paste": {
          const text = cx.read_from_clipboard();
          if (typeof text === "string" && text.length > 0 && this.inputPump) {
            this.inputPump.enqueueDiscrete("Input.insertText", { text });
          }
          return;
        }
        case "select_all":
          this.inputPump?.enqueueDiscrete("Runtime.evaluate", { expression: "document.execCommand('selectAll')" });
          return;
        case "undo":
          this.inputPump?.enqueueDiscrete("Runtime.evaluate", { expression: "document.execCommand('undo')" });
          return;
        case "redo":
          this.inputPump?.enqueueDiscrete("Runtime.evaluate", { expression: "document.execCommand('redo')" });
          return;
        default:
          return;
      }
    }

    if (this.closed || !this.inputPump) return;
    const cdpKey = translateKeyEvent(e, "keyDown");
    if (!cdpKey) return;
    cx.stop_propagation();
    this.inputPump.enqueueDiscrete("Input.dispatchKeyEvent", cdpKey);
    if (cdpKey.key === "Enter") this.scheduleStateSync(cx, 250);
  }

  handleViewportKeyUp(e, cx) {
    const shortcut = classifyBrowserShortcut(e);
    if (shortcut?.action === "passthrough") return;
    if (this.closed || !this.inputPump) return;
    const cdpKey = translateKeyEvent(e, "keyUp");
    if (!cdpKey) return;
    cx.stop_propagation();
    this.inputPump.enqueueDiscrete("Input.dispatchKeyEvent", cdpKey);
  }

  async close() {
    if (this.closed) return;
    this.closed = true;
    this.resizeGen++;
    this.syncGen++;
    this.inputPump?.stop();
    this.inputPump = null;

    if (this.paneId) {
      claimedPaneIds.delete(this.paneId);
      deleteBrowserPaneMeta(this.paneId);
      updateSharedBrowserMeta(this.paneId, null);
    }

    const activeLeft = untrackBrowserContext(this.ctxKey, this.paneTag);

    try {
      if (this.streamCdp && !this.streamCdp.closed) {
        await this.streamCdp.send("Page.stopScreencast").catch(() => {});
        await this.streamCdp.close();
      }
    } catch {
      // ignore
    }
    try {
      if (this.inputCdp && !this.inputCdp.closed) {
        await this.inputCdp.close();
      }
    } catch {
      // ignore
    }

    let shutdownDaemon = false;
    try {
      if (this.browserCdp && !this.browserCdp.closed) {
        if (this.targetId) {
          await this.browserCdp.send("Target.closeTarget", { targetId: this.targetId }).catch(() => {});
        }
        if (activeLeft === 0) {
          const targetsRes = await this.browserCdp.send("Target.getTargets").catch(() => null);
          shutdownDaemon = shouldCloseBrowserDaemon(targetsRes?.targetInfos, this.targetId);
          if (shutdownDaemon) {
            await this.browserCdp.send("Browser.close").catch(() => {});
          }
        }
        await this.browserCdp.close();
      }
    } catch {
      // ignore
    }

    if (shutdownDaemon && this.daemon) {
      const killPids = [this.daemon.sshPid].filter((n) => Number.isInteger(n) && n > 1);
      if (killPids.length) {
        await exec("sh", ["-c", `kill ${killPids.join(" ")} 2>/dev/null || true`], { timeout: 3000 }).catch(() => {});
      }
      if (this.daemon.stateFile) await safeUnlink(this.daemon.stateFile);
    }

    const root = appHome();
    for (const rel of this.frameRing.drainAll()) {
      await safeUnlink(`${root}/${rel}`);
    }
    await exec("sh", ["-c", `rm -f ${shellQuote(`${root}/${FRAMES_SUBDIR}/${this.paneTag}-`)}*.jpg 2>/dev/null || true`], {
      timeout: 3000,
    }).catch(() => {});
  }

  render(t, _cx) {
    return renderBrowserPane(this, t);
  }
}
