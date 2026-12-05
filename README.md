# Session Sidebar

**Session Sidebar** is an open-source (MIT) terminal sidebar design and plugin monorepo with native desktop implementations for [Tern](https://tern.sh) (`tern/`, Luau plugin) and [Rex](https://www.superlogical.com/rex) (`rex/`, pure `~/.config/rex/init.lua` Lua 5.1 module).

It keeps Tern's native three-level vertical sidebar (**Host › Session › Tab**) while adding five-status agent triage (`Needs you → Failed → Done → Working → Idle` plus `Other`), cross-session pinned tabs lifted once to the top of the sidebar, unified Host/Status filters, 3-mode sorting, an Activity view, 5-field search across folded sessions, lossless single-pane cross-session tab moves, and guarded bulk tab close—with zero screen scraping and zero companion agent hook shims.

> One local desktop install covers local and all attached remote hosts on macOS, Linux, and Windows. Nothing is installed on remote machines.

---

## Screenshots (Live Tern 0.9.43)

### Light theme — Filter & View widget card (`session-sidebar/filter`) + lifted `Pinned` zone
![Session Sidebar in Tern light theme showing lifted Pinned zone and inline Filter & View widget card](docs/screenshots/tern-light-layer1-layer2.png)

### Dark theme — narrow (~236 px) filtered sidebar + Activity (Eye) triage card (`session-sidebar/activity`)
![Session Sidebar in Tern dark theme at narrow 236 px sidebar width with active Status filter and Activity Eye card](docs/screenshots/tern-dark-narrow-filtered.png)

### Layer 1 Activity view (`Group by: Status`) and 5-field Search (`cx:pick`)
| Activity view (`ctrl+alt+a`) | 5-field Search (`ctrl+alt+q`) |
| --- | --- |
| ![Layer 1 Activity view picker showing Pinned, Needs you, Working, and collapsed Other sections](docs/screenshots/tern-activity-picker.png) | ![Layer 1 5-field Search picker matching tab, session, host, program, and pane titles](docs/screenshots/tern-search-picker.png) |

### Instant Layer 2 kill-switch (`ctrl+alt+l`) & target HTML reference mockup
| Layer 2 CSS shaping disabled (Layer 1 stays active) | Target interactive HTML mockup (`mockup/`) |
| --- | --- |
| ![Layer 2 kill-switch off restoring native Tern sidebar while Layer 1 widget bar stays active](docs/screenshots/tern-layer2-off.png) | ![Cropped target sidebar design from the interactive HTML reference mockup](docs/screenshots/mockup-target-sidebar.png) |

---

## Install and update (Tern desktop)

Requires Tern desktop (`>= 0.9.42`, verified on `0.9.43`) with vertical tabs enabled (`"tabs": "Vertical"`).

### Install

```sh
tern plugin install github.com/alexfazio/session-sidebar/tern
```

Installing the `/tern` subfolder copies only the Tern plugin package (`plugin.toml`, `window.luau`, and `lib/*.luau`)—leaving the spec, HTML mockup, tests, and deferred app folders out of your Tern plugins directory.

### Update

```sh
tern plugin install github.com/alexfazio/session-sidebar/tern --force
```

### Place the two `#widgetbar` widgets (one step)

Session Sidebar offers two compact widgets mirroring the top-right Filter and Eye controls in the reference mockup:

- **`session-sidebar/filter` (`Sidebar: View & Filter`, funnel icon):** Hover for inline 1-click `Group by`, `Sort by`, `Hosts`, `Status`, `Sessions`, and `Reset` / `CSS: On/Off` / `Search` controls; click to open the full searchable View/Filter picker.
- **`session-sidebar/activity` (`Sidebar: Activity`, eye icon):** Shows live waiting/failed/done badges across all hosts; click to toggle Activity view directly; hover for live `Jump`, `Mark seen`, and `Pinned` controls.

Tern plugins offer widgets and never force-place them into your bar automatically. On first launch, Session Sidebar displays a single one-time info toast pointing to setup:

1. Open Tern's command palette and run **`Session Sidebar: Setup widget`** (`ctrl+alt+e`), which opens Tern's native widget editor (`edit_widgets`) so you can add **Sidebar: View & Filter** (`session-sidebar/filter`) and **Sidebar: Activity** (`session-sidebar/activity`).
2. Or add both directly to `settings.json`:

   ```json
   {
     "tabs": "Vertical",
     "widgets": [
       { "id": "session-sidebar/filter" },
       { "id": "session-sidebar/activity" }
     ]
   }
   ```

---

## Commands and default keybinds

All 17 commands are available in Tern's command palette under the **Session Sidebar** group and bound to collision-free `ctrl+alt+<key>` defaults (verified live against Tern's default keymap with zero dropped binds):

| Command palette title | Action ID | Default keybind | What it does |
| --- | --- | --- | --- |
| Session Sidebar: Setup widget | `plugin.session-sidebar.setup_widget` | `ctrl+alt+e` | Opens Tern's native widget editor (`edit_widgets`) to place `session-sidebar/filter` and `session-sidebar/activity`. |
| Session Sidebar: Next waiting session | `plugin.session-sidebar.next_waiting` | `ctrl+alt+n` | Jumps oldest-first through `Needs you` then `Failed` tabs across all hosts and sessions. |
| Session Sidebar: Previous waiting session | `plugin.session-sidebar.previous_waiting` | `ctrl+alt+b` | Cycles backward through waiting and failed tabs across all hosts and sessions. |
| Session Sidebar: Mark seen / Dismiss | `plugin.session-sidebar.mark_seen` | `ctrl+alt+m` | Clears an unseen `Done`, `Failed`, or alert mark on the focused tab, or opens a picker for background items without stealing focus. |
| Session Sidebar: Pin / Unpin current tab | `plugin.session-sidebar.toggle_pin` | `ctrl+alt+p` | Appends the focused tab to `Pinned` (persisted via cross-restart composite keys in `tern.kv`) or unpins it. |
| Session Sidebar: Move pinned up | `plugin.session-sidebar.move_pinned_up` | `ctrl+alt+k` | Moves the focused pinned tab earlier in manual `Pinned` order. |
| Session Sidebar: Move pinned down | `plugin.session-sidebar.move_pinned_down` | `ctrl+alt+j` | Moves the focused pinned tab later in manual `Pinned` order. |
| Session Sidebar: Toggle Pinned collapsed | `plugin.session-sidebar.toggle_pinned_collapsed` | `ctrl+alt+c` | Collapses or expands the `Pinned` zone without losing saved pins. |
| Session Sidebar: Unpin all | `plugin.session-sidebar.unpin_all` | `ctrl+alt+u` | Clears all saved pins and removes `Pinned` lifting CSS. |
| Session Sidebar: Manage pinned tabs | `plugin.session-sidebar.manage_pinned` | `ctrl+alt+o` | Opens the Layer 1 `cx:pick` Pinned manager (jump, reorder, collapse, unpin, including offline-host pins). |
| Session Sidebar: Toggle sidebar CSS shaping | `plugin.session-sidebar.toggle_layer2` | `ctrl+alt+l` | Live Layer 2 kill-switch: clears or restores `sidebar-shape` CSS immediately without reloading or disabling Layer 1. |
| Session Sidebar: Open View / Filter menu | `plugin.session-sidebar.view_filter_menu` | `ctrl+alt+v` | Opens the unified View/Filter `cx:pick` menu (`Group by`, `Sort by`, `Hosts`, `Status`, `Collapse/Expand all`, `New group`, `Reset to defaults`). |
| Session Sidebar: Filter by status… | `plugin.session-sidebar.status_filter` | `ctrl+alt+s` | Opens the focused Status filter picker (`All statuses`, five statuses, and `No status`). |
| Session Sidebar: Toggle Activity view | `plugin.session-sidebar.toggle_activity` | `ctrl+alt+a` | Toggles `Group by: Status` (Activity) `cx:pick` view with urgency sections, 2-line descriptions, and collapsed `Other (No status)`; toggling off restores prior `Host` or `Group` view. |
| Session Sidebar: Search sessions | `plugin.session-sidebar.search_sessions` | `ctrl+alt+q` | Opens 5-field case-insensitive search across tab name, session/group, host, program/agent, and split pane titles (including folded sessions without modifying saved folds). |
| Session Sidebar: Move tab to session… | `plugin.session-sidebar.move_tab_to_session` | `ctrl+alt+r` | Moves a 1-pane tab losslessly to another session on the same host (migrating its pin); cleanly refuses multi-pane tabs and points to native `move_pane_to_session`. |
| Session Sidebar: Close other tabs in session | `plugin.session-sidebar.close_other_tabs` | `ctrl+alt+w` | Closes idle sibling tabs immediately; prompts via a 2-option `cx:pick` confirmation whenever any sibling is `Working`, `Needs you`, `Failed`, or unseen `Done`. |

### Customizing keybinds

Tern gives user entries in `settings.json` `keybinds` top priority above plugin defaults. Rebind any action or unbind a default chord with `"unbind"`:

```json
{
  "keybinds": {
    "cmd+shift+n": "plugin.session-sidebar.next_waiting",
    "ctrl+alt+n": "unbind"
  }
}
```

### Minimal built-in command overrides

Session Sidebar overrides only 6 navigation/reorder commands via `tern.override`:
- `next_tab`, `previous_tab`, `next_tab_across_sessions`, `previous_tab_across_sessions` — step in visible shaped order when pins, filters, or sorting are active, and return `false` straight to native Tern in default view.
- `move_tab_left`, `move_tab_right` — reorder inside `Pinned` when the focused tab is pinned, refuse with an explanatory toast when a non-`Manual` sort is active, and delegate natively in `Manual` sort.

Tern's native **Bell inbox** (`⇧⌘I` / `inbox`), **New tab** (`⌘T` / `new_tab`), **Filter tabs**, single-tab close confirmation, rename sheets, and native drag-and-drop remain completely untouched.

---

## Architecture: Layer 1, Layer 2, kill-switch & custom CSS themes

Session Sidebar uses a **3-Layer Tern Architecture** that prefers documented SDK APIs over DOM coupling:

1. **Layer 1 (100% documented Tern SDK APIs, always on):**
   - Interactive `#widgetbar` pill and hover card (`tern.chrome.widget` + `widget_action`) displaying filter-independent live attention counts, active-filter state, waiting/unseen rows, pinned controls, and quick actions.
   - Native searchable `cx:pick` views: unified View/Filter menu, `Group` view with `[host]` pills (omitted on single-host setups), `Status` (Activity) view with 2-line descriptions and collapsed `Other`, 5-field `Search sessions`, `Manage pinned tabs`, `Move tab to session…`, and `Close other tabs` confirmation.
   - Documented `tern.css("marks", ".tn-dk-c[data-pane='…']")` sheet for unseen `Done` badges on recognized agent blocks without mutating tab titles.
   - Device-local `tern.kv` persistence using composite keys `(host_name, session_name, tab_name / fallback_title + cwd + program)`—never storing window-local packed slot IDs.
2. **Layer 2 (default-on resilient CSS shaping with instant kill-switch):**
   - Separate `tern.css("sidebar-shape", …)` sheet scoped strictly to lifting `Pinned` rows once to the top in manual order (collapsible, dimmed when host offline), hiding filtered-out tabs/hosts uniformly, keeping focused/newly created outside-filter tabs contextually visible, and applying CSS flex `order` sorting (`Recent state age`, `Name (A–Z)`) inside ordinary sessions.
   - Uses Tern's built-in theme CSS variables (`--accent`, `--t1`–`--t4`, `--ok`, `--warn`, `--bad`, `--panel`, `--ink`) with zero hardcoded hex colors so light and dark themes adapt automatically.
   - **Live kill-switch:** Run **`Session Sidebar: Toggle sidebar CSS shaping`** (`ctrl+alt+l`) or click **`CSS: On / Off`** in the `#widgetbar` card to empty or restore `sidebar-shape` immediately (`tern.css("sidebar-shape", "")`). Layer 1 stays 100% operational.
   - **Custom user CSS theme coexistence:** Tern applies user CSS themes with `!important` *after* every plugin stylesheet. User CSS themes always take precedence over `sidebar-shape`, and if a theme or future Tern DOM change overrides Layer 2 selectors, those rules degrade harmlessly while Layer 1 remains unaffected.
3. **Layer 3 (upstream Stencil API proposals, non-blocking for `v0.1`):**
   - Four Wave 1 comments already filed on `stencil-hq/tern-sdk` (`#497`, `#209`, `#403`, `#221`), plus two scoped Wave 2 capability drafts in [`spec/wave2-stencil-issues.md`](spec/wave2-stencil-issues.md) ready for review once this repository is public.

---

## Repository structure

- [`tern/`](tern/README.md) — Installable window-half-only Tern Luau plugin (`plugin.toml`, `window.luau`, and pure `--!strict` core modules under `tern/lib/` with zero `tern.*`/`cx.*` calls).
- [`rex/`](rex/README.md) — Native Rex Lua 5.1 module (`rex/session_sidebar/`) using only Rex's built-in sidebar, server ordering APIs (`session.move`, `session.move_window`, `session.transfer_window`), Command Palette (`rex.ui.pick` / `rex.ui.input`), and exclusive `sidebar` key mode.
- [`spec/SPEC.md`](spec/SPEC.md) — Complete build specification.
- [`spec/wave2-stencil-issues.md`](spec/wave2-stencil-issues.md) — Public release checklist and Wave 2 upstream capability issue drafts for `stencil-hq/tern-sdk`.
- [`mockup/`](mockup/README.md) — Interactive HTML reference mockups (`session-sidebar-mockup.html` + 16-flow Puppeteer suite, and `rex-init-lua-mockup.html` for native Rex UI).
- [`docs/screenshots/`](docs/screenshots/) — Live Tern 0.9.43 verification screenshots (light, dark narrow filtered, Activity view, 5-field Search, Layer 2 kill-switch off) and cropped mockup target.
- [`tests/`](tests/) — Seam 2 black-box Luau test suite (`lune run tests/run.luau`), reviewed golden CSS snapshots under `tests/golden/`, and Rex Lua 5.1 tests under `tests/rex/`.
- [`scripts/`](scripts/) — Automated validation harness (`check.sh` for Tern + mockup, `check_rex.sh` for Rex Lua + live config check).
- [`herdr/`](herdr/README.md) — Reserved placeholder for a future Herdr implementation.

---

## Validation

Run the full automated verification suite (static `luau-lsp --strict` typecheck against regenerated `tern.d.luau`, the Seam 2 Lune black-box test suite, 7 isolated live Tern E2E suites including subfolder copy-install + light/dark ~236 px geometry + kill-switch audit, and 16/16 HTML mockup Puppeteer flows):

```sh
./scripts/check.sh
```

Every isolated Tern run uses dedicated `/tmp` `TERN_CONFIG_DIR`, `TERN_DAEMON_SOCKET`, and `STENCIL_LOG_DIR` directories with `trap` cleanup and never modifies your live Tern configuration.

Individual suites:

- `./scripts/typecheck.sh` — Runs `tern plugin types` and `luau-lsp analyze --platform=standard --definitions=@tern=...` across all `.luau` files under `tern/` under `--!strict`.
- `lune run tests/run.luau` — Runs Seam 2 black-box tests against `SessionSidebarCore`, `PersistedStateV1`, and golden CSS snapshots.
- `./scripts/e2e_tern.sh` — Runs all 7 isolated live Tern E2E suites (`e2e_tern`, `e2e_status`, `e2e_pins`, `e2e_filters`, `e2e_views_search`, `e2e_tab_ops`, and `e2e_audit`).
- `./scripts/e2e_audit.sh` — Runs the standalone subfolder copy-install (`tern plugin install`, `--force`), zero-hex CSS scan, light/dark ~236 px narrow geometry audit, and Layer 2 kill-switch audit.
- `./scripts/test_mockup.sh` — Runs all 16 Puppeteer interaction flows against `mockup/session-sidebar-mockup.html`.
- `./scripts/check_rex.sh` — Runs the Rex Lua 5.1 suite under LuaJIT and Rex's VM (`rex do`), validates `rex config check` against an isolated `REX_CONFIG`, and runs a live read-only Rex fleet smoke check.

---

## Install and use (Rex desktop)

See [`rex/README.md`](rex/README.md) for the full Rex guide, commands, and shortcuts. Quick start:

```sh
ln -s "$(pwd)/rex/session_sidebar" ~/.config/rex/session_sidebar
```

Add `require("session_sidebar").setup()` to `~/.config/rex/init.lua`, then run `rex config check && rex config reload`. All 11 commands appear under **Session Sidebar** in Rex's native Command Palette (`⌘⇧P` or `⌘` in the sidebar header) with zero-conflict `ctrl+alt+*` shortcuts and an exclusive `sidebar` key mode (`ctrl+alt+space`).

---

## License

MIT — see [`LICENSE`](LICENSE).
