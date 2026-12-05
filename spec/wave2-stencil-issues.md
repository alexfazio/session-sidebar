# Public Release Checklist & Wave 2 Stencil Issue Drafts (`DEV-1524` / `DEV-1539`)

> **HOLD FOR EXPLICIT APPROVAL:** Do **not** flip `github.com/alexfazio/session-sidebar` public or file issues on `stencil-hq/tern-sdk` until Alex explicitly approves both external actions. Execute **Part 1** first so all repository links, install commands, and screenshot URLs resolve publicly before running **Part 2**.

---

## Part 1 — Public Release Checklist (`github.com/alexfazio/session-sidebar`)

### Pre-flight (already verified locally on `feat/tern-v0.1`)
- [x] `./scripts/check.sh` exits `0` (20-file `--!strict` `luau-lsp` check against live `tern plugin types`, 41/41 Seam 2 Lune black-box tests, 7/7 isolated live Tern `0.9.43` E2E suites including subfolder copy-install + `--force` + light/dark ~236 px narrow geometry + kill-switch audit, and 16/16 Puppeteer HTML mockup flows).
- [x] MIT `LICENSE`, public `README.md`, concise `tern/README.md`, and `docs/screenshots/` (5 live Tern `0.9.43` shots + cropped HTML mockup target) are committed and visually verified.
- [x] Zero hardcoded hex colors in `tern/lib/css_marks.luau` / `tern/lib/css_shape.luau` and zero forbidden warnings or budget trips in isolated `tern.log` / `tern-daemon.log`.

### Actions requiring Alex's explicit approval (run in order)

1. **Merge PR #1 (`feat/tern-v0.1` → `main`) and flip the repository public:**

   ```sh
   gh pr merge 1 --repo alexfazio/session-sidebar --merge
   gh repo edit alexfazio/session-sidebar --visibility public --accept-visibility-change-consequences
   ```

2. **Smoke-verify live GitHub subfolder install in an isolated `/tmp` Tern config (never touches `~/Library/Application Support/Tern`):**

   ```sh
   TMP=$(mktemp -d /tmp/tern-pub-smoke-XXXXXX)
   TERN_CONFIG_DIR="$TMP/cfg" TERN_DAEMON_SOCKET="$TMP/daemon.sock" \
     tern plugin install github.com/alexfazio/session-sidebar/tern --json
   TERN_CONFIG_DIR="$TMP/cfg" tern plugin list --json
   ls -la "$TMP/cfg/plugins/session-sidebar"
   rm -rf "$TMP"
   ```

3. **Confirm all raw screenshot URLs on `main` return HTTP `200` before filing Part 2:**
   - `https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-light-layer1-layer2.png`
   - `https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-dark-narrow-filtered.png`
   - `https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-activity-picker.png`
   - `https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-search-picker.png`
   - `https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-layer2-off.png`
   - `https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/mockup-target-sidebar.png`

---

## Part 2 — Wave 2 Capability Issue Drafts (`stencil-hq/tern-sdk`)

> **Prerequisite:** Complete Part 1 first so `https://github.com/alexfazio/session-sidebar` and the screenshot URLs are live and publicly accessible.

### Cross-linked Wave 1 comments (already posted on `stencil-hq/tern-sdk`)
- `#497` (`[data-st='done']` regression, cross-linking `#410`): https://github.com/stencil-hq/tern-sdk/issues/497#issuecomment-7420092613
- `#209` (OSC 7501 program-status records/events for plugins): https://github.com/stencil-hq/tern-sdk/issues/209#issuecomment-7420093165
- `#403` (bindable single-item inbox jump & dismiss API): https://github.com/stencil-hq/tern-sdk/issues/403#issuecomment-7420093775
- `#221` (remote pane `[data-pane]` chrome targeting): https://github.com/stencil-hq/tern-sdk/issues/221#issuecomment-7420094309

---

### Draft 1 of 2 — Vertical Sidebar Sections, Menu Hooks, and Stable DOM Attributes

**Exact filing command (run ONLY after Alex approves & Part 1 is complete):**

```sh
gh issue create --repo stencil-hq/tern-sdk \
  --title "[app][plugins][feature] Vertical sidebar sections, row/session menu hooks, and stable DOM attributes" \
  --body-file /tmp/wave2-issue-1.md
```

**Draft title:**

```text
[app][plugins][feature] Vertical sidebar sections, row/session menu hooks, and stable DOM attributes
```

**Draft body:**

````markdown
## Context

We just shipped **Session Sidebar `v0.1`** ([github.com/alexfazio/session-sidebar](https://github.com/alexfazio/session-sidebar), MIT), a desktop-only, window-half-only Luau plugin tested on Tern `0.9.43`:

```sh
tern plugin install github.com/alexfazio/session-sidebar/tern
```

Session Sidebar stays directly inside Tern's existing vertical tab list (`aside#sidebar`, preserving Host › Session › Tab, stacked multi-pane icons, active `.on` highlighting, and Tern's native Bell inbox) using a two-layer split:
- **Layer 1 (documented SDK only):** `#widgetbar` card (`tern.chrome.widget` + `widget_action`), `cx:pick` views (View/Filter menu, flat `Group` view with `[host]` pills, `Status` Activity view, 5-field `Search`), and documented `tern.css("marks", ".tn-dk-c[data-pane='…']")` for unseen `Done` badges.
- **Layer 2 (opt-out `tern.css("sidebar-shape", …)` with live kill-switch):** lifts `Pinned` rows once to the top of `aside#sidebar nav.tn-vt` in manual order, applies uniform Host/Status filter hiding with focused/new-tab contextual visibility, and sorts ordinary rows via CSS flex `order`.

**Explicit scope distinction:** We are **not** asking for a separate plugin dock panel (`#313`) or a Rail host/session tree (`#262`). Keeping everything inside Tern's built-in vertical tab column is the core UX decision—multi-pane stacked icons, hover cards, native rename/close sheets, and narrow (~236 px) desktop ergonomics stay one unified surface.

## Concrete friction observed building `v0.1` on Tern `0.9.43`

1. **Cross-session `Pinned` lifting relies on fragile `display: contents` + integer `order` bands:**
   - Because `button.nav-row` sits nested inside `div.nav-group > div.nav-items > div`, lifting a pinned tab once across sessions without duplicating DOM rows requires `display: contents` across all three wrapper levels plus `:has(.tn-dk-c[data-pane="…"])`.
   - When combining lifted pins with `Sort by: Name (A–Z)` or `Recent state age`, Tern's Stylo CSS engine ignores `order: calc(var(--custom) + N)` (falling back to `0`), forcing generated plain integer order bands (`slot * 1000 + rank`) per session.
   - CSS `::before` cannot expose a clickable collapse chevron on the `PINNED` header, pointer drag-reorder inside `Pinned`, or a capped `Pinned` scroll region.
2. **Native `.nav-head` counts diverge when plugins lift or filter rows:**
   - As visible in the live `0.9.43` screenshots below, lifting 2 of `Platform`'s 3 tabs into `PINNED` leaves `Platform`'s native `.nav-head` count at `3` instead of `1`, and hiding `Backend`'s `Logs-tail` under a Status filter leaves `Backend`'s native count at `2` instead of `1`.
   - We deliberately avoid CSS hacks against `.nav-head` counters or `::after` host pills, so accurate unpinned/filtered counts and `"All tabs pinned"` / `"No matching tabs"` empty cues can currently live only inside Layer 1 `cx:pick` views.
3. **No trailing row metadata slot or vertical-sidebar row/session context-menu hooks:**
   - Trailing state age (`2m`, `14m`), hover pin toggles, and contextual actions (`Pin / Unpin`, `Move tab to session…`, `Close other tabs in session`, `Mark seen / Dismiss`, `View / Filter`) currently live in `#widgetbar` and `cx:pick` instead of directly on vertical sidebar rows and session headers.
4. **No documented stable `data-*` attributes on vertical sidebar rows and group headers:**
   - Outside `.tn-dk-c[data-pane="…"]` (which also awaits remote pane targeting under #221), Layer 2 must depend on internal class structure (`nav.tn-vt > div.nav-group > div.nav-items > div > button.nav-row`). Similarly, there is no native drag-lock signal when a plugin sort order is active.

## Proposed capabilities

Any subset of the following would retire our Layer 2 CSS workarounds cleanly in favor of first-class Tern chrome APIs:

1. **Plugin-contributed vertical sidebar sections (or native `Pinned` section API):** allow a window plugin to lift/assign tabs into a collapsible top section (e.g. `Pinned`) in manual order with native click-to-collapse and drag-reorder, without duplicating rows in their home session.
2. **Accurate group header counts & empty cues under lifting/filtering:** allow plugins to hide/filter rows through a sidebar filter hook so Tern natively recalculates `.nav-head` counts (unpinned/visible count) and shows clear empty cues (`All tabs pinned` / `No matching tabs`).
3. **Vertical sidebar row & session context-menu hooks + optional trailing metadata slot:** let plugins contribute actions to tab/session/host context menus and render concise trailing metadata (e.g. observed state age or `[host]` pill in flat Group mode) at narrow ~236 px widths.
4. **Documented stable `data-*` attributes on vertical sidebar rows and session headers** (e.g. `data-tab`, `data-session`, `data-host`, `data-pinned`, plus an optional sort drag-lock flag) for themes and resilient styling.

## Working screenshots (`v0.1` live on Tern `0.9.43` + target reference mockup)

### Live Tern `0.9.43` — Light theme (Layer 1 `#widgetbar` card + Layer 2 lifted `Pinned`; note native `Platform 3` count)
![Tern 0.9.43 light theme with lifted Pinned zone and widget card](https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-light-layer1-layer2.png)

### Live Tern `0.9.43` — Dark theme narrow (~236 px) filtered & sorted (`Logs-tail` hidden, focused outside-filter cue; note native `Backend 2` count)
![Tern 0.9.43 dark theme narrow filtered sidebar](https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-dark-narrow-filtered.png)

### Live Tern `0.9.43` — Layer 1 Activity (`Group by: Status`) & 5-field Search (`cx:pick`)
![Tern 0.9.43 Layer 1 Activity picker](https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-activity-picker.png)
![Tern 0.9.43 Layer 1 5-field Search picker](https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-search-picker.png)

### Live Tern `0.9.43` — Layer 2 kill-switch off (clean degradation to Layer 1)
![Tern 0.9.43 Layer 2 kill-switch off](https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-layer2-off.png)

### Target vertical sidebar design (cropped finalized HTML reference mockup)
![Target Session Sidebar reference mockup](https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/mockup-target-sidebar.png)

## Related issues (Wave 1 context)

- #221 — Remote pane `[data-pane]` chrome targeting ([Wave 1 comment](https://github.com/stencil-hq/tern-sdk/issues/221#issuecomment-7420094309))
- #497 & #410 — Native `[data-st='done']` mark regression ([Wave 1 comment](https://github.com/stencil-hq/tern-sdk/issues/497#issuecomment-7420092613))
- #209 — OSC 7501 program-status records/events for plugins ([Wave 1 comment](https://github.com/stencil-hq/tern-sdk/issues/209#issuecomment-7420093165))
- #403 — Bindable single-item inbox jump & dismiss API ([Wave 1 comment](https://github.com/stencil-hq/tern-sdk/issues/403#issuecomment-7420093775))
- Explicitly distinct from #313 (separate plugin dock) and #262 (Rail host/session tree).
````

---

### Draft 2 of 2 — Missing Lifecycle Events, State Timestamps, Stable Cross-Restart IDs, and Whole-Tab Cross-Session Move

**Exact filing command (run ONLY after Alex approves & Part 1 is complete):**

```sh
gh issue create --repo stencil-hq/tern-sdk \
  --title "[plugins][feature] Missing lifecycle events, state timestamps, stable cross-restart IDs, and whole-tab cross-session move" \
  --body-file /tmp/wave2-issue-2.md
```

**Draft title:**

```text
[plugins][feature] Missing lifecycle events, state timestamps, stable cross-restart IDs, and whole-tab cross-session move
```

**Draft body:**

````markdown
## Context

While shipping **Session Sidebar `v0.1`** ([github.com/alexfazio/session-sidebar](https://github.com/alexfazio/session-sidebar), MIT — `tern plugin install github.com/alexfazio/session-sidebar/tern`), we verified that Tern's window-half-only Luau plugin architecture works cleanly across local and attached remote hosts on Tern `0.9.43` with zero host-half code and zero companion hook shims.

Along the way, four small plugin-SDK gaps forced workarounds in `v0.1`. Addressing them would eliminate timer polling, fragile restart heuristics, missing pre-startup timestamps, and multi-pane move refusals for any sidebar, session-manager, or agent-triage plugin.

**Explicit scope distinction:** As in our companion vertical-sidebar chrome proposal, we are building directly inside Tern's existing vertical sidebar and `cx` APIs—we are **not** requesting a separate plugin dock (#313) or Rail tree (#262).

## Four concrete SDK gaps observed in `v0.1`

### 1. Missing lifecycle events (`tab_renamed`, `session_renamed`, `tab_reordered`, `host_state`)
- **What we observed:** Window plugins can subscribe to `focus`, `tab_created`, `tab_closed`, `pane_created`, `pane_closed`, `title`, `cwd`, `agent_state`, `agent_finished`, and `session_ended`, but Tern emits no events when a user renames a tab or session, reorders tabs, or when a remote host changes state (`connected`, `connecting`, `reconnecting`, `stalled`, `failed`).
- **Current workaround in `v0.1`:** A bounded 250 ms self-rearming `tern.timer` loop polls `cx.hosts:list()`, `cx.sessions:list()`, `cx.session:tabs()`, `cx.session:panes()`, and `cx.agents:list()` to detect renames, reorders, alert clears, and host transitions while staying under the 50 ms window hook budget.
- **Ask:** Emit `tab_renamed`, `session_renamed`, `tab_reordered`, and `host_state` window events so sidebar and chrome plugins can be 100% event-driven with zero polling timers.

### 2. Tab / pane state-change timestamps
- **What we observed:** `cx.agents:list()` and `cx.session:panes()` expose live state (`waiting_input`, `working`, `idle`, `alert`, `busy`), but no timestamp for when that state began.
- **Current workaround in `v0.1`:** The plugin records `os.time() * 1000` (anchored to `tern.now()`) on observed transitions and persists `state_changed_epoch_ms` in `tern.kv`. Pre-startup tabs or transitions that happened while the plugin was unloaded have unknown (`nil`) age, degrading `Recent state age` sorting, Activity subtitles, and oldest-first `Next waiting session` ordering.
- **Ask:** Expose an optional Unix-epoch millisecond timestamp (e.g. `state_changed_at: number?`) on `AgentBlock` and `PaneInfo` (or `TabInfo`), tracked natively by the daemon/window whenever agent or alert/busy state changes.

### 3. Stable cross-window and cross-restart tab, session, and window IDs
- **What we observed:** `TabInfo.id`, `PaneInfo.pane`, and `ManagedSession.id` are 64-bit window-local packed slot numbers (e.g. `8589934593` / `0x200000001`), and `cx:window_key()` is per-process. None can be stored safely in `tern.kv` across restarts or compared across windows.
- **Current workaround in `v0.1`:** We persist a 3-tier composite identity key `(host_name, session_name, explicit tab.name | fallback_title + fallback_cwd + fallback_program)` with an ambiguity guard that refuses to guess when two unnamed tabs share `(cwd, program)`.
- **Ask:** Expose a stable persistent `uid: string` (UUID or daemon-persisted ID) on `TabInfo`, `ManagedSession`, and `WindowCx` that survives restarts and remote host reconnects, suitable as a direct `tern.kv` key.

### 4. Whole-tab cross-session move API (`cx.layout:move_tab_to_session`)
- **What we observed:** Tern already supports moving a whole tab (splits and all) across *windows* (`move_tab_to_window` / `tern move BLOCK window KEY --whole-tab`), yet across *sessions* on the same host, Luau plugins only have single-pane `cx.layout:move_to_new_tab(pane, session)`.
- **Current workaround in `v0.1`:** For 1-pane tabs, `Move tab to session…` calls `cx.layout:move_to_new_tab(pane, target_session)` and migrates the tab's persisted pin/status keys cleanly (verified live on Tern `0.9.43` preserving pane content and `tab.name`). For multi-pane tabs (`tab.panes > 1`), `v0.1` refuses cleanly with an info toast pointing users to Tern's native `move_pane_to_session` so we never flatten split layouts.
- **Ask:** Add a whole-tab cross-session move method (e.g. `cx.layout:move_tab_to_session(tab_id, session_id)`) that transfers a tab's full split tree, explicit name, and active focus to another session on the same host.

## Live reference (`v0.1` on Tern `0.9.43`)

- Repository & full build spec: [github.com/alexfazio/session-sidebar](https://github.com/alexfazio/session-sidebar)
- Layer 1 Activity & 5-field Search screenshots (`0.9.43`):
  - [Activity view](https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-activity-picker.png)
  - [5-field Search](https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-search-picker.png)
  - [Light theme Layer 1 + Layer 2](https://raw.githubusercontent.com/alexfazio/session-sidebar/main/docs/screenshots/tern-light-layer1-layer2.png)

## Related issues (Wave 1 context)

- #209 — OSC 7501 program-status records/events for plugins ([Wave 1 comment](https://github.com/stencil-hq/tern-sdk/issues/209#issuecomment-7420093165))
- #497 & #410 — Native `[data-st='done']` mark regression ([Wave 1 comment](https://github.com/stencil-hq/tern-sdk/issues/497#issuecomment-7420092613))
- #403 — Bindable single-item inbox jump & dismiss API ([Wave 1 comment](https://github.com/stencil-hq/tern-sdk/issues/403#issuecomment-7420093775))
- #221 — Remote pane `[data-pane]` chrome targeting ([Wave 1 comment](https://github.com/stencil-hq/tern-sdk/issues/221#issuecomment-7420094309))
- Explicitly distinct from #313 (separate plugin dock) and #262 (Rail host/session tree).
````
