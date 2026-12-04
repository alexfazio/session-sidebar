# Build spec: Session Sidebar public Tern plugin (v0.1, desktop only, excluding Rex, Herdr and agent hook shims)

Linear: https://linear.app/paradigmainc/issue/DEV-1532

## Problem Statement

A developer running many coding-agent sessions across local and remote hosts in a terminal app cannot tell at a glance which sessions need input, which finished or failed in the background, or which active tasks matter most right now—without clicking through sessions or opening separate panels. In Tern 0.9.42 specifically, the built-in vertical tab list displays hosts, named sessions, tabs, and a needs-attention inbox, but lacks:

* Pinned sessions lifted once to the top of the sidebar across sessions and hosts (surviving restarts on the local device)
* Unified filtering by host and status, multi-field search across session, group, host, program/agent, and pane names, and sorting by recent state age or name
* An Activity view grouping tabs by urgency (`Needs you → Failed → Done → Working → Idle` plus `Other`) with agent status summaries
* Reliable unseen `Done` marks on tab icons (broken natively in Tern 0.9.42 under `#497`), focus-clear and single-item `Mark seen / Dismiss` rules, and an oldest-first `Next / Previous waiting session` keyboard triage loop
* Non-destructive tab creation under active filters, visual-order tab stepping when shaped or filtered, and `Close other tabs in session` with active/unseen safety confirmation

## Solution

Deliver the **Session Sidebar** design (`github.com/alexfazio/session-sidebar`, MIT license, owned by `alexfazio`) starting with a public, desktop-only, window-half-only Luau plugin for Tern (`id = "session-sidebar"` under `tern/`, installable via `tern plugin install github.com/alexfazio/session-sidebar/tern`) backed by the settled interactive HTML reference mockup and build specification.

The Tern plugin uses the **3-Layer Tern Architecture**, favoring Tern SDK native capabilities over workarounds:

1. **Layer 1 (100% documented Tern SDK APIs, always on):** Interactive `#widgetbar` status/action card (`tern.chrome.widget` + `widget_action`), native searchable `cx:pick` flows (unified View/Filter/Sort menu, `Group by: Group` with host pills, `Group by: Status` Activity view with 2-line agent subtitles and collapsed `Other`, 5-field Search, lossless 1-pane `Move tab to session…`, and `Close other tabs` safety confirmation), minimal documented `tern.override` (visual-order tab stepping and pinned/sorted tab moves only—leaving native `inbox` and `new_tab` untouched), documented `tern.css("marks", …)` for unseen `Done` icon marks on recognized agent blocks (zero tab-title text pollution), and host-identity-keyed `tern.kv` persistence.
2. **Layer 2 (default-on resilient CSS shaping with live kill-switch):** A separate `tern.css("sidebar-shape", …)` stylesheet scoped strictly to lifting `Pinned` rows once at the top in manual pin order (with collapsible state), uniform Host/Status filter hiding, contextual visibility of focused/newly created tabs outside active filters, and CSS flex `order` sorting (`Recent state age`, `Name A–Z`)—using Tern theme CSS variables only and degrading cleanly to Layer 1 on DOM changes, user CSS theme overrides, or one-command runtime toggle.
3. **Layer 3 (surgical maker requests to Stencil, non-blocking for** `v0.1`**):** Four Wave 1 comments already filed on `stencil-hq/tern-sdk` (`#497`, `#209`, `#403`, `#221`) plus two Wave 2 capability issues filed once `v0.1` is built and public, which later upgrade native sidebar hooks without delaying `v0.1`.

One local install covers every local and attached remote host on macOS, Linux, and Windows, requiring no remote-host plugin install, no pane block, and no companion agent hook shims.

## User Stories

### Structure and grouping

 1. As a Tern user, I want my sidebar to keep Tern's three-level hierarchy (Host › Session › Tab), so that my tabs stay organized by machine and workspace group without learning a separate pane list.
 2. As a Tern user with only my local host connected, I want the single host header to stay auto-hidden natively, so that the sidebar wastes no vertical space on a redundant host label.
 3. As a Tern user with multi-pane tabs, I want Tern's native stacked program icons and per-pane hover card (`waiting` winning) to represent each tab as one sidebar unit, so that counts, pins, moves, and close actions always act cleanly on whole tabs.
 4. As a Tern user, I want clicking a session header to fold or unfold its tabs natively while keeping the open tab active, so that I can tuck away inactive projects without interrupting work.
 5. As a Tern user with many sessions, I want `Collapse all` and `Expand all` available natively and inside the unified View/Filter menu, so that I can tidy or reveal the entire sidebar in one step.
 6. As a Tern user working across multiple hosts, I want a `Group by: Group` view in `cx:pick` that lists sessions flat with a host pill on every group header (omitting redundant host pills when only one host is visible), so that I can scan groups across machines without host nesting.
 7. As a Tern user triaging work, I want a `Group by: Status` (Activity) view in `cx:pick` and `#widgetbar` ordered `Needs you → Failed → Done → Working → Idle` followed by collapsed `Other (No status)`, hiding empty sections and showing 2-line agent activity descriptions from `cx.agents`, so that I immediately see every urgent or active session across hosts.
 8. As a Tern user, I want to toggle Activity view via a keybind, command palette, or `#widgetbar` action and return to my prior `Host` or `Group` choice, so that switching in and out of triage preserves my browsing mode.
 9. As a Tern user, I want empty sessions to stay visible natively and show clear `"All tabs pinned"` or `"No matching tabs"` cues in `cx:pick`, so that I know why a group currently displays no ordinary rows.
10. As a Tern user with unreachable remote hosts, I want offline hosts to stay in Tern's native in-place row with a red status dot and clickable `↻` retry button (and appear grouped cleanly at the bottom of `cx:pick`), with `Disconnect` delegating to Tern's native host lifecycle, so that reconnecting never requires a non-native CSS hack.
11. As a Tern user, I want 5-field search in `cx:pick` to search across folded sessions without modifying Tern's saved fold state, so that finding a tab inside a collapsed group leaves my workspace layout intact afterward.
12. As a Tern user, I want opening a distant tab from `#widgetbar`, `cx:pick`, or a triage jump to switch sessions and scroll the tab into view, so that I always see where I landed.
13. As a Tern user, I want empty search queries and empty Activity views to display explicit empty-state messages, so that I can distinguish "nothing matched" from a broken plugin.

### Status and attention

14. As a Tern user, I want the sidebar to represent five statuses in fixed urgency order (`Needs you → Failed → Done → Working → Idle`) plus `Other (No status)` for non-reporting shells or agents, relying strictly on Tern's native status sources with zero screen scraping and zero companion hook shims, so that non-reporting programs never vanish or show guessed statuses.
15. As a Tern user, I want Tern's native `[data-st="waiting"]`, `[data-st="working"]`, and `[data-st="failed"]` icon marks to remain untouched across local and remote tabs, so that native agent blocks and OSC 7501 terminal programs keep working reliably.
16. As a Tern user running recognized agent blocks (`omp` and Agent Client Protocol chats), I want background turns that finish cleanly to show an unseen `Done` mark on the tab icon via documented `tern.css("marks", ".tn-dk-c[data-pane='…']")` with zero star/check characters added to tab titles, so that tab titles stay clean everywhere in Tern.
17. As a Tern user, I want a turn finishing inside my already-focused active tab to transition directly to `Idle` with no unseen `Done` badge, so that I am never notified about work I am already watching.
18. As a Tern user, I want a background unseen `Done` or `Failed` mark to clear automatically when I focus that tab, so that seen turns stop demanding attention.
19. As a Tern user, I want a `Mark seen / Dismiss` action on `#widgetbar`, command palette, and `cx:pick` (alongside native `×`/`⌫` inside Tern's Bell inbox), so that I can clear an unseen `Done` or `Failed` item without losing my current tab context.
20. As a Tern user, I want `Host` and `Group` views to stay inline-only with no lifted top `Needs you` zone, so that waiting rows never duplicate or jump out of their group unless I explicitly pin them.
21. As a Tern user, I want Tern's built-in `⇧⌘I` Bell inbox (numbered count badge, keyboard navigation, per-item `×`/`⌫` dismiss, and visibility into plain-shell OSC 7501 alerts) left untouched and never overridden by the plugin, so that plain-shell alerts remain visible before upstream `#209` and `#403` ship.
22. As a Tern user, I want the Layer 1 `#widgetbar` card to show live `Needs you`, `Failed`, `Done`, and `Pinned` counts independent of active filters, so that filtering never hides or overwrites waiting indicators.
23. As a Tern user, I want `Next waiting session` and `Previous waiting session` commands with rebindable keys that cycle `Needs you` oldest-first and then `Failed` oldest-first across all hosts and sessions (covering `cx.agents` and best-effort `has_alert` panes), revealing folded or filtered rows and focusing the target pane immediately, so that I can triage waiting agents rapidly by keyboard.
24. As a Tern user, I want `#widgetbar` and `cx:pick` rows to display observed time in the current state (`state age`) tracked from the first observed transition in `tern.kv`, so that I can tell how long an agent has been waiting or working.
25. As a Tern user, I want every sidebar open, search-open, inbox-open, and waiting-jump action to activate the target tab and hand focus to Tern's native pane, so that I can type immediately without the sidebar plugin interfering with terminal or chat pane internals.

### Pinned sessions

26. As a Tern user, I want to pin or unpin the currently focused tab via a keybind, command palette, `#widgetbar` button, or `cx:pick`, so that I can keep my highest-priority tasks at the top of the sidebar.
27. As a Tern user, I want every pinned tab to appear once—lifted to the top `Pinned` zone of Tern's vertical sidebar by Layer 2 CSS in manual pin order—so that pinned tabs never duplicate in their ordinary session and their native active highlight and status marks move with the single DOM row.
28. As a Tern user, I want the `Pinned` zone to hide automatically when no tabs are pinned, so that it occupies zero space when unused.
29. As a Tern user, I want new pins to append at the end of `Pinned` and to reorder pinned tabs manually via `Move pinned up` / `Move pinned down` commands, keybinds, and `#widgetbar` buttons (unaffected by `Sort by`), so that I can curate my focus queue.
30. As a Tern user, I want to collapse and expand the `Pinned` zone via `Session Sidebar: Toggle Pinned collapsed` and `#widgetbar` (persisted in `tern.kv` and reflected in Layer 2 CSS), so that I can hide pinned rows temporarily without losing my pins.
31. As a Tern user, I want an `Unpin all` command accessible from the command palette, `#widgetbar`, and `cx:pick`, so that I can clear my focus queue at the end of a work block.
32. As a Tern user, I want Host, Status, and Search filters to apply uniformly to `Pinned` rows as well as ordinary lists, so that filtered-out hosts or statuses never leak through `Pinned`.
33. As a Tern user, I want a pinned tab belonging to a temporarily disconnected host to remain visible and dimmed in `Pinned` (and stay persisted in `tern.kv` rather than being pruned on disconnect), so that transient network drops never erase my pins.
34. As a Tern user, I want my device-local pins to survive Tern restarts via a composite identity key `(host_name, session_name, explicit tab.name or title+cwd+program)` stored in `tern.kv` (never storing window-local packed slot numbers), so that restarting Tern restores pins reliably across local and remote hosts until native stable UUIDs ship.
35. As a Tern user, I want pinning or unpinning inside `cx:pick` Activity view to move the row cleanly between `Pinned` and its status section, so that one-row-only deduplication holds in every view.
36. As a Tern user, I want a pinned tab that needs attention to keep its status mark and remain counted by Tern's Bell inbox and `#widgetbar`, so that pinning never suppresses urgency signals.
37. As a Tern user, I want closing a pinned tab to remove its pin automatically from `tern.kv`, so that closed tabs never leave stale ghost pins behind.

### Filters, sorting, and search

38. As a Tern user, I want a single unified View/Filter menu in `cx:pick` (`Group by`, `Sort by`, `Hosts`, `Status`, `Collapse all / Expand all`, `New group`, `Reset to defaults`) reachable by keybind, command palette, and `#widgetbar`, so that every view control lives in one predictable place.
39. As a Tern user, I want a `Hosts` filter (`All hosts`, `Online only`, and per-host toggles) that hides excluded hosts uniformly across ordinary groups and `Pinned` in Layer 1 and Layer 2, so that I can focus on one machine at a time.
40. As a Tern user, I want a `Status` filter (five statuses plus `No status`, plus `All statuses` toggle, with no `Pinned` checkbox) reachable inside the unified View/Filter menu and by dedicated shortcut, so that I can isolate waiting, failed, or working tabs.
41. As a Tern user, I want `#widgetbar` to display a clear active-filter indicator whenever Host or Status filters hide rows (without injecting an inline `Filtered · Clear` banner into the sidebar and without overwriting waiting counts), so that I always know when rows are filtered out.
42. As a Tern user, I want `Sort by` simplified to three modes—`Manual` (default), `Recent state age` (most recent observed status change first, unknown last), and `Name (A–Z)`—applied inside each ordinary session and status section (never inside `Pinned`), so that I can scan by freshness or name without unnecessary sort toggles.
43. As a Tern user, I want `Reset to defaults` to restore `Host` grouping, `Manual` sort, all hosts, all statuses (including `No status`), and clear plugin search without changing Tern's saved session folds, so that one action recovers the baseline view.
44. As a Tern user, I want a dedicated 5-field `Session Sidebar: Search sessions` (`cx:pick`) command that matches **tab name, session/group name, host name, program/agent name, and pane names** case-insensitively while leaving Tern's native `Filter tabs` untouched for quick title filtering, so that I can find `hetzner`, `claude`, or a split pane name instantly.
45. As a Tern user, I want Escape to clear search, arrow keys to move through matches, and Enter to open the selected match and focus its pane, so that search works end-to-end from the keyboard.
46. As a Tern user, I want starting a new tab (`⌘T` or `+`) never to wipe my active Host or Status filters, so that opening a scratch tab during triage does not destroy my filter state.
47. As a Tern user, I want the currently focused or newly created tab to stay visible contextually in Layer 2 CSS even when active filters would otherwise hide it, so that I never lose sight of the tab I just opened or created.
48. As a Tern user, I want view, filter, and sort choices to stay per-window in memory while running and save my last-changed defaults in `tern.kv` across restarts (never persisting search text), so that multi-window work does not fight itself while fresh windows inherit my preferred defaults.

### Actions and keyboard navigation

49. As a Tern user, I want `next_tab`, `previous_tab`, `next_tab_across_sessions`, and `previous_tab_across_sessions` to step in visible shaped order (skipping filtered-out rows and following `Pinned` and active sort order) via documented `tern.override` whenever pins, filters, or sorting are active, and delegate directly to native Tern in default view, so that keyboard tab stepping matches what I see.
50. As a Tern user, I want `move_tab_left` and `move_tab_right` to reorder inside `Pinned` when the focused tab is pinned, refuse with a brief toast while a non-Manual sort is active, and delegate directly to native Tern in normal `Manual` sort, so that keyboard tab movement never produces confusing jumps.
51. As a Tern user, I want `Move tab to session…` in `cx:pick` to move any 1-pane tab losslessly to another session on the same host via `cx.layout:move_to_new_tab` while preserving its pin in `tern.kv`, so that reorganizing single-pane tabs works smoothly in `v0.1`.
52. As a Tern user, I want `Move tab to session…` to cleanly refuse a multi-pane tab with an explanatory toast pointing to Tern's native `move_pane_to_session`, so that the plugin never silently flattens or destroys split layouts before native whole-tab cross-session move ships in Layer 3.
53. As a Tern user, I want a `Close other tabs in session` command that closes idle-only sibling tabs immediately and asks confirmation via a native 2-option `cx:pick` whenever any sibling tab is active (`Working`, `Needs you`) or unseen (`Done`, `Failed`), so that bulk cleanup never destroys live agent work accidentally.
54. As a Tern user, I want Tern's native actions for single-tab close (`⌥⌘W` with native confirmation guard), `Reopen closed tab` (`⌥⇧⌘T`), `Rename tab` (`⇧⌘R`) and `Rename session` (anchored popover sheet), `New session`, `Close session`, `Move session up/down` (`⌥↑`/`⌥↓`), and same-host tab/session drag to remain untouched, so that familiar Tern workflows never double-prompt or break.
55. As a Tern user, I want every plugin action registered as a command palette entry with free default keybinds (overridable via Tern's `settings.json` `keybinds`), so that every workflow can be driven entirely by keyboard without clashing with Tern's preset chords.
56. As a Tern user, I want sidebar reconciliation for events Tern does not emit (`tab_renamed`, `session_renamed`, `tab_reordered`, `host_state`) to run on a bounded 250 ms timer keeping formatters under 4 ms and window handlers well under 50 ms, so that Tern's UI thread never stutters or trips plugin hook budgets.

### Packaging, resilience, onboarding, and release

57. As a Tern user on macOS, Linux, or Windows, I want one local install (`tern plugin install github.com/alexfazio/session-sidebar/tern`) of a window-half-only Luau plugin to cover all local and attached remote hosts without installing anything on remote machines, so that setup takes one command.
58. As a first-time user, I want a single non-blocking first-run info toast on `window_start` (guarded by `tern.kv`), a `Session Sidebar: Setup widget` palette command that opens Tern's native `edit_widgets` editor, and a one-line README step, so that I immediately know how to place the `#widgetbar` card.
59. As a Tern user, I want a `Session Sidebar: Toggle sidebar CSS shaping` command (persisted in `tern.kv`) that clears or restores `tern.css("sidebar-shape", …)` instantaneously without reloading the plugin or disabling Layer 1, so that I always have an instant escape hatch if Tern's DOM changes or conflicts with my theme.
60. As a Tern user using a custom CSS theme or upgrading Tern, I want Layer 1 (`#widgetbar`, `cx:pick`, keybinds, documented `marks`) to remain 100% functional if Layer 2 selectors become no-ops or are overridden by a user theme, so that an app update never breaks core sidebar triage.
61. As a Tern user on any light or dark Tern theme and narrow desktop width (\~200–236 px), I want plugin CSS to use Tern's built-in theme variables (`--accent`, `--t1`–`--t4`, `--ok`, `--warn`, `--bad`, `--ink`) with ellipsis truncation and zero horizontal scroll, so that the sidebar always looks native and legible.
62. As an open-source contributor or installer, I want the monorepo (`github.com/alexfazio/session-sidebar`, MIT license) to hold the build spec, the verified interactive HTML mockup and its 16 test flows, the Tern plugin, and deferred Rex/Herdr folders—staying private while building and publishing publicly once Tern `v0.1` works end-to-end, so that first-time installers never land on an empty spec-only repository.
63. As a maintainer, I want automated validation via isolated headless/controlled Tern 0.9.42 runs (`tern --control`, `tern ctl`, `tern plugin reload`), `luau-lsp` strict type-checking against `tern.d.luau`, black-box Luau core tests, and the 16-flow HTML mockup Puppeteer suite, so that regressions are caught without touching my live Tern config.
64. As a maintainer, once `v0.1` is built and `github.com/alexfazio/session-sidebar` is public, I want to file the two scoped Wave 2 capability issues on `stencil-hq/tern-sdk` (cross-linking the four Wave 1 comments already posted on `#497`, `#209`, `#403`, `#221` and attaching real Tern 0.9.42 screenshots plus the mockup image), so that Stencil can evaluate native API upgrades against a live, installable plugin.

## Implementation Decisions

### 1. Repository, ownership, licence, and release boundary

* **Monorepo:** `github.com/alexfazio/session-sidebar`, owned by `alexfazio`, licensed under **MIT** across the spec, interactive mockup, test flows, and plugins ([Decide where the public session sidebar plugins live: repository, owner, licence and names](<https://linear.app/paradigmainc/issue/DEV-1513>)).
* **Top-level structure (conceptual modules):** spec documents, reference interactive HTML mockup + 16-flow Puppeteer suite, the Tern Luau plugin (`id = "session-sidebar"`, display name `Session Sidebar`), and reserved folders for deferred Rex and Herdr implementations. No companion `agent-hooks/` folder exists.
* **Visibility:** Keep the repository private while building `v0.1`; publish publicly once the Tern `v0.1` plugin passes all automated and live checks, then file Wave 2 maker requests on `stencil-hq/tern-sdk`.

### 2. Domain glossary and Tern terminology

* **Host:** A local or remote machine running sessions (`cx.hosts:list()`).
* **Group:** A named set of session units on one host; in Tern, a **named session** (`cx.sessions:list()` / `cx.session:sessions()`).
* **Session unit:** One sidebar row/unit; in Tern, a **tab** (`cx.session:tabs()`), which may contain multiple **panes** (`cx.session:panes()`). Counts, pinning, moving, and closing act on units; a status filter matches a unit when any pane inside it matches.
* **Statuses (fixed urgency order):** `Needs you` (`blocked`/`waiting_input`) → `Failed` (`error`/`failed`) → `Done` (finished, unseen) → `Working` (`working`) → `Idle` (`idle`), plus `Other (No status)` for non-reporting rows.
* **Activity view:** `Group by: Status`, hiding host headers and empty status sections, showing 2-line activity descriptions where available.
* **3-Layer Tern Architecture:** Layer 1 (documented SDK core, always on) + Layer 2 (default-on resilient CSS shaping in a separate sheet with live kill-switch) + Layer 3 (non-blocking upstream requests to Stencil).

### 3. Tern plugin package and runtime architecture

* **Window-half-only Luau plugin:** Manifest (`schema = 1`, `id = "session-sidebar"`, `name = "Session Sidebar"`) declares **only** a `window` entry—no `host` entry, no `[[blocks]]`, no `[[lenses]]`, and no Surface Protocol executable ([Decide the shape of the Tern plugin: its own list in a pane, changes to Tern's own sidebar, or a request to the maker](<https://linear.app/paradigmainc/issue/DEV-1516>)). One local install covers every local and attached remote host on desktop macOS, Linux, and Windows.
* **Clean internal module split:** Separate the plugin into a **pure Luau core** (state model, composite pin-key matching, urgency aggregation, filtering, sorting, 5-field search, visual-order computation, widget-card projection, and CSS generation—zero direct `tern.*`/`cx.*` calls) and a **thin Tern runtime adapter** (event subscriptions, 250 ms reconciliation timer, `tern.kv` read/write, `tern.chrome.widget`, `cx:pick`, `tern.override`, `tern.command`, `tern.bind`, and `tern.css`). This keeps the core strictly `--!strict` type-checkable and black-box testable without a GUI window.
* **UI-thread budget compliance:** Cache the latest computed projection in module upvalues so `tern.chrome.widget`'s `render` formatter performs O(1) table return well under Tern's **4 ms** formatter budget and refreshes via `tern.chrome.refresh()` only when projected state actually changes. Keep reconciliation and event handlers well under Tern's **50 ms** window budget; never hold a `cx` handle across async callbacks or timers; never write files inside the watched plugin directory (all persistence goes through `tern.kv`).

### 4. Persisted state schema and composite cross-restart pin keys (`tern.kv`)

* Because Tern 0.9.42 exposes no stable cross-restart tab UUID (`TabInfo.id` carries window-local host slot tags and must not be compared across windows or restarts) and no persistent cross-restart window key (`cx:window_key()` is per-process), `tern.kv` stores device-local state under versioned JSON keys while active per-window view/filter overrides live in window-VM memory (writing last-changed defaults back to `tern.kv`; never persisting search text).
* Decision-rich state contract (derived from [Decide how pinned sessions behave in the session sidebar](<https://linear.app/paradigmainc/issue/DEV-1509>), [Decide the session sidebar's filters, sorting and search](<https://linear.app/paradigmainc/issue/DEV-1510>), and [Decide how Tern delivers Structure, Status & Attention, and Pinned journeys](<https://linear.app/paradigmainc/issue/DEV-1526>)):

```luau
-- Decision-rich persisted state contract stored in tern.kv (schema v1)
type CompositeTabKey = {
	host_name: string,        -- ManagedHost.name ("local" or remote host name; never slot tag)
	session_name: string,     -- ManagedSession.name
	tab_name: string?,        -- explicit TabInfo.name when user-named (primary match)
	fallback_title: string,   -- TabInfo.title (used when tab_name is nil)
	fallback_cwd: string,     -- TabInfo.cwd
	fallback_program: string, -- TabInfo.program
}

type PersistedStateV1 = {
	schema: number, -- 1
	pins: { { id: string, key: CompositeTabKey } }, -- ordered manual pin list; disconnected hosts retained
	pinned_collapsed: boolean,
	layer2_enabled: boolean, -- default true; instant kill-switch
	onboarding_shown: boolean, -- guards one-time window_start widget toast
	defaults: {
		group_by: "host" | "group" | "status", -- default "host"
		sort_by: "manual" | "state_age" | "name", -- default "manual"
		hosts_mode: "all" | "online" | "custom", -- default "all"
		selected_hosts: { string }, -- used when hosts_mode == "custom"
		statuses: { string }, -- subset of {"needs","failed","done","working","idle","other"}
	},
	-- Keyed by composite key hash; stores observed unseen completions and wall/epoch state timestamps
	unseen_status: { [string]: "done" | "failed" },
	state_changed_epoch_ms: { [string]: number }, -- observed transitions only; no pre-startup history
}
```

* **Composite key matching order on startup/reconciliation:** (1) exact `(host_name, session_name, tab_name)` when `tab_name` is non-empty; (2) exact `(host_name, session_name, fallback_title, fallback_cwd, fallback_program)`; (3) `(host_name, session_name, fallback_cwd, fallback_program)` when unique within the session. Pins whose host is currently non-connected (`failed`, `stalled`, `reconnecting`, `connecting`) are **never pruned**—they remain in `pins` and render dimmed until the host reconnects or the user unpins them. Explicit tab close (`tab_closed` on a connected host) prunes the closed tab's pin.
* **JSON empty-array discipline:** Always tag list fields (`pins`, `selected_hosts`, `statuses`) with `tern.json.array(...)` before `tern.kv.set` so empty lists serialize as `[]` rather than `{}`.

### 5. Status model, event reconciliation, and cross-pane handoff

* **Native status sources only:** Combine `cx.agents:list()` (`waiting_input`, `working`, `idle`, `exited`, plus `last_message` / `detail` for 2-line Activity subtitles), `agent_state`, `agent_finished` (`done`, `failed`, `exited`, `closed`), and `cx.session:panes()` (`busy`, `has_alert` best-effort signal for non-agent panes). Never scrape terminal output via `cx.session:read()`.
* **Active-tab suppression and clearing rules:** When `agent_finished` reports `"done"` for a pane belonging to the currently focused active tab, record `idle` (do not set unseen `done`). When `"done"` or `"failed"` arrives for a background tab, record it in `unseen_status` and update `state_changed_epoch_ms`. Clear `unseen_status` for a tab when `focus` lands on any pane of that tab, when a new turn enters `working`, or when the user runs `Mark seen / Dismiss`.
* **Multi-pane tab aggregation:** A tab's effective status is the highest-urgency status across all its panes (`Needs you → Failed → Done → Working → Idle → Other`). A status filter includes the tab if **any** pane in the tab matches the active status set.
* **Event subscriptions + 250 ms reconciliation:** Subscribe to `window_start`, `focus`, `tab_created`, `tab_closed`, `pane_created`, `pane_closed`, `title`, `cwd`, `agent_state`, `agent_finished`, `session_ended`, and `widget_action`. Run a single self-rearming 250 ms `tern.timer` to detect state changes Tern emits no event for (tab/session renames, tab reorders, cross-window changes, host connection transitions, and `has_alert` clears); only regenerate CSS or call `tern.chrome.refresh()` when the projected snapshot fingerprint actually changes.
* **Thin cross-pane handoff contract:** Opening or jumping to a tab from `#widgetbar`, `cx:pick`, or `Next / Previous waiting session` calls `cx.sessions:switch(session_id)` (when outside the current session) followed by `cx.layout:focus(target_pane)`—revealing folded sessions, exempting the newly focused tab from active Layer 2 filters (`F29`), and handing focus directly to Tern's native pane with no composer or conversation-pane coupling ([Decide whether the mockup's conversation pane belongs to the design](<https://linear.app/paradigmainc/issue/DEV-1525>)).

### 6. Layer 1 UI surfaces, commands, and minimal `tern.override` contract

* **Interactive** `#widgetbar` **widget (**`id = "sidebar"`**):**
  * Compact bar view displays live attention counts (`Needs you`, `Failed`, `Done`, `Pinned`) and an active-filter indicator (`tone = "warn"` / `"error"` / `"accent"` / `"muted"`)—filter state never hides or replaces waiting counts.
  * Hover/click card (`WidgetView.card`, capped at Tern's 32-row limit with concise section headers and `View all…` overflow into `cx:pick`) provides:
    * Top action row: `View / Filter…`, `Activity`, `Search` (up to 3 buttons per row, strictly honoring `WidgetCardRow` field limits: `id` 1–64 chars, `text` ≤ 200 chars, ≤ 3 actions).
    * `Waiting / Failed` rows (oldest first) with `Jump` and `Mark seen` buttons.
    * `Pinned` rows (respecting `pinned_collapsed` toggle and active filters; dimmed when host offline) with `Jump`, `Unpin`, and reorder/collapse controls.
    * Footer utility row: `Unpin all`, `Toggle CSS shaping`, `Setup widget`.
  * `widget_action` handler returns `true` on every handled action and refreshes the card in place via `tern.chrome.refresh()`.
* **Native** `cx:pick` **flows:**
  * **Unified View/Filter menu:** `Group by` (`Host`, `Group`, `Status`), `Sort by` (`Manual`, `Recent state age`, `Name (A–Z)`), `Hosts` (`All hosts`, `Online only`, per-host checkboxes), `Status` (5 statuses + `No status` + `All statuses`), `Collapse all sessions` / `Expand all sessions`, `New group` (`new_session` / `new_session_on_host`), and `Reset to defaults`.
  * `Group by: Group` **picker:** Flat sessions with `[host]` pills when >1 host is visible, accurate unpinned/filtered counts, and `"All tabs pinned"` / `"No matching tabs"` cues.
  * `Group by: Status` **(Activity) picker:** `Pinned` (when non-empty and matching filters), then fixed urgency sections `Needs you → Failed → Done → Working → Idle` (empty sections omitted) plus `Other (No status)`, showing `last_message`/detail subtitles and observed state age; offline hosts grouped cleanly at the bottom.
  * **5-field Search picker (**`Session Sidebar: Search sessions`**):** Case-insensitive substring matching across tab name, session name, host name, program/agent name, and all pane names across folded sessions; Enter switches session and focuses the tab's pane.
  * `Move tab to session…` **picker:** Lists same-host target sessions. For a **1-pane tab**, moves losslessly via `cx.layout:move_to_new_tab(pane, target_session)` and updates any matching pin key in `tern.kv`. For a **multi-pane tab** (`tab.panes > 1`), refuses cleanly with an info toast explaining that whole-tab cross-session move awaits Tern API support and pointing to Tern's native `move_pane_to_session`.
  * `Close other tabs in session`**:** Checks sibling tabs in the current session; if none are active (`Working`, `Needs you`) or unseen (`Done`, `Failed`), closes each sibling tab's panes directly via `cx.layout:close(pane)` (keeping focus on the active tab); otherwise prompts once with a native 2-option `cx:pick` (`Close N other tabs` / `Cancel`) before closing sibling panes via `cx.layout:close(pane)` (avoiding double-prompting).
* **Documented** `tern.css("marks", …)` **sheet (Layer 1, always active):** Targets only Tern's documented `.tn-dk-c[data-pane='<id>']` selector to draw an unseen `Done` checkmark badge (using Tern theme variables `--ok` / `--ink`) on recognized agent blocks while `#497` remains open. Never calls `tern.chrome.tab_title` and never writes star/check characters into tab titles.
* **Minimal** `tern.override` **contract:**
  * Override **only**: `next_tab`, `previous_tab`, `next_tab_across_sessions`, `previous_tab_across_sessions` (stepping through the visible shaped order—skipping filtered rows and following `Pinned` + active sort—ONLY when pins, filters, or non-Manual sort are active; returning `false` to native Tern in default view) and `move_tab_left`, `move_tab_right` (routing to `Move pinned up/down` when the focused tab is pinned, or returning `true` with a short toast when non-Manual sort is active; returning `false` in normal `Manual` sort).
  * **Explicitly untouched native commands:** Do **not** override `inbox` (`⇧⌘I`, preserving Tern's native Bell inbox and plain-shell OSC 7501 visibility) or `new_tab` (`⌘T`, already non-destructive to plugin filters). Note that `goto_tab:N` (`⌘1..⌘9`) is not an overridable command in Tern 0.9.42.
* **Commands, keybinds, and first-run onboarding:** Register palette commands for every plugin action (`Pin / Unpin current tab`, `Move pinned up`, `Move pinned down`, `Toggle Pinned collapsed`, `Unpin all`, `Next waiting session`, `Previous waiting session`, `Mark seen / Dismiss`, `Open View / Filter menu`, `Toggle Activity view`, `Search sessions`, `Move tab to session…`, `Close other tabs in session`, `Toggle sidebar CSS shaping`, `Setup widget`) with non-colliding default `tern.bind` chords. On first `window_start` (`onboarding_shown == false`), show one non-blocking `cx:toast("info", …)` pointing to `Session Sidebar: Setup widget` (which invokes `cx:command("edit_widgets")`) and set `onboarding_shown = true`.

### 7. Layer 2 resilient CSS shaping contract (`tern.css("sidebar-shape", …)`)

* Installed in a **separate dynamic sheet** (`tern.css("sidebar-shape", …)`), enabled by default (`layer2_enabled = true`) and cleared instantaneously via `tern.css("sidebar-shape", "")` when toggled off.
* **Strictly scoped responsibilities (zero extra DOM hacks):**
  1. Lift pinned tabs once to a top `Pinned` zone inside Tern's vertical tab list in exact manual pin order (matched by `:has(.tn-dk-c[data-pane='…'])`), hidden when empty or when `pinned_collapsed == true`, dimming pinned rows whose host is offline.
  2. Hide tabs/hosts excluded by active Host or Status filters uniformly across ordinary groups and `Pinned`.
  3. Exempt the currently focused or newly created tab from filter hiding (`F29`/`X16`) with a subtle outside-filter cue so active/new work stays visible without clearing filters.
  4. Apply CSS flex `order` within each ordinary session when `Sort by` is `Recent state age` or `Name (A–Z)`.
* **Explicitly prohibited in Layer 2:** No lifted top `Needs you` zone (views are Inline Only), no collapsed-header urgency badges, no `.nav-head` expanded-count hiding, no `.nav-head` `::after` host-pill hacks for `Group` view, no host-header repurposing for `Status` view, and no hardcoded hex colors (use Tern's theme variables `--accent`, `--t1`–`--t4`, `--ok`, `--warn`, `--bad`, `--ink` only).
* **Graceful degradation:** If a future Tern version renames internal sidebar classes, Layer 2 rules become harmless CSS no-ops and every capability remains available in Layer 1.

### 8. Complete Tern 0.9.42 delivery verdict summary

Full per-journey tables live in [Decide how Tern delivers Structure, Status & Attention, and Pinned journeys](<https://linear.app/paradigmainc/issue/DEV-1526>) and [Decide how Tern delivers Filters, Sorting & Search, Actions, and Layout & Chrome journeys](<https://linear.app/paradigmainc/issue/DEV-1527>):

| Design part | App already has it | Plugin delivers it (`v0.1`) | Needs maker request (Layer 3, non-blocking) | Dropped / Out of scope |
| -- | -- | -- | -- | -- |
| **Structure (**`S1`**–**`S18`**,** `F13`**–**`F15`**)** | `S1`, `F13`, single-host auto-hide, `S8`–`S9`, `Collapse/Expand all`, `S17`, stacked multi-pane icons + hover card (`S4`), in-place offline host + `↻` retry (`S5`), main scroll (`S16`), native `Filter tabs` empty text (`S18`) | Layer 1: `cx:pick` `Group` (`F14`) & `Status` (`S4`/`F15`/`S12`–`S13`) views with 2-line agent subtitles, folded-group search (`S14`), empty/all-pinned cues (`S5`, `S18`); Layer 1+2: `Pinned` collapse (`S10`–`S11`) | Wave 2 #1: native vertical-sidebar `Group`/`Status` views, clickable `Pinned` collapse chevron, accurate filtered/unpinned header counts (`S15`), capped `Pinned` scroller (`S16`) | Vertical-sidebar bottom `Disconnected hosts` drawer (`S5`), host-header folding (`S6`–`S7`), `Collapse other groups` |
| **Status & Attention (**`A1`**–**`A9` **+ triage)** | `[data-st="waiting"\|"working"\|"failed"]`, inline-only Host/Group views (`A4`), untouched native `⇧⌘I` Bell inbox (`A2`, `A3`, `A6`–`A9`, `×`/`⌫` dismiss) | Layer 1: `cx.agents` unseen `Done` via `tern.css("marks")` (`A1`), active-tab suppression & focus clear (`A4`), `#widgetbar` waiting counts (`A5`), `Next/Prev waiting session`, `Mark seen / Dismiss`, observed state age in `#widgetbar`/`cx:pick` | Wave 1 (`#497`/`#410`, `#209`, `#403`, `#221`) + Wave 2 #1 & #2: native `[data-st="done"]`, plain-shell OSC 7501 records/events, plugin inbox jump/dismiss, remote `[data-pane]` targeting, sidebar Eye & trailing state-age slots, native state timestamps | Companion OSC 7501 hook shims (`agent-hooks/`), screen scraping |
| **Pinned (**`P1`**–**`P10` **+ additions)** | Native Bell counts waiting pinned tabs (`P8`) | Layer 1+2: top one-row-only `Pinned` zone (`P3`, `P6`–`P8`), keybind/`#widgetbar`/`cx:pick` pin/unpin, keyboard reorder (`Move pinned up/down`), `Unpin all`, uniform filters, offline dimmed pins, `tern.kv` composite keys, Activity-view pin (`P10`), close cleanup (`X44`) | Wave 2 #1 & #2 + `#221`: hover pin button (`P4`), tab context-menu pin (`P5`), pointer drag in `Pinned`, `Pinned` header menu, native group/host tags & `0`/`All pinned` group count (`P9`), stable cross-restart UUIDs | `P2` (`Show Pinned` toggle), pinning a whole group |
| **Filters, Sort & Search (**`F1`**–**`F33`**)** | `F16` (`Manual` sort), native `Filter tabs` (`F6`, `F30`–`F33` title search), open tab never closes when filtered (`F29`) | Layer 1+2: unified View/Filter `cx:pick` (`F1`, `F9`–`F12`), Hosts (`F2`, `F21`–`F23`) & Status (`F3`, `F24`–`F25`, `F27`–`F28`) filters, `Recent state age` (`F17`) & `Name A–Z` (`F19`), `Reset` (`F5`), 5-field `cx:pick` Search (`F6`, `F30`–`F33`), contextual focused/new tab (`F29`/`X16`), view persistence | Wave 2 #1 & #2 + `#209`: sidebar View/Filter trigger + active-filter dot, Eye right-click (`F24`), native sort/drag lock (`X39`), native pre-startup timestamps (`F17`), plain-shell status filter accuracy | `F8` (hover submenus), `F18` (`Date created`), `F20` (Asc/Desc), `F26` (`Pinned` in status list), inline `Filtered · Clear` strip |
| **Actions (**`X1`**–**`X45` **+ additions)** | `X1`/`X10`–`X13` nav, `X14`–`X15` `new_tab`, `X18`–`X19`/`X21`–`X28` rename + popover, `X33` menu dismiss, `X34`–`X35`/`X37`–`X38`/`X40` same-session/session-header drag, `X8`–`X9`/`X41`–`X43`/`X45` close + native confirm, `reopen_closed_tab`, group create/close/reorder | Layer 1: minimal `tern.override` (`next/previous_tab` visual order, `move_tab_left/right` pin/sort handling), lossless 1-pane `Move tab to session…` (`X6`), `Close other tabs` with `cx:pick` active/unseen confirm, close-pin cleanup (`X44`) | Wave 2 #1 & #2: session/host/pinned/activity context menus & plugin tab menu hooks (`X20`, `X29`–`X32`), whole-tab cross-session move (`X6`, `X36`), sorted drag lock (`X39`) | `X17` (double-click rename), Status-section menu, `C1`–`C11` conversation pane |
| **Layout & Chrome (**`L1`**–**`L12`**)** | Icons, stacked multi-pane icons, truncating rows (`L6`), native Bell/`+`/`Filter tabs`, native tooltips (`L7`), desktop narrow sizing (`L5`) | Layer 1+2: `#widgetbar` + `cx:pick` controls/labels (`L1`, `L7`), narrow-width safe CSS (`L6`), Tern CSS variables | Wave 2 #1 & #2: context pills, trailing state-age slot, hover pin overlay, integrated View/Filter & Eye chrome | `L3`/`L8`–`L10` (width resize, app-native), `L4`/`L11` (Settings sheet), `L12` (decorative chrome), phones & browsers |

### 9. Layer 3 maker request plan (`stencil-hq/tern-sdk`)

* **Wave 1 (already posted):** Comments live on `#497` (`[data-st='done']` regression, cross-linking `#410`), `#209` (OSC 7501 records/events for plugins), `#403` (bindable single-item inbox jump/dismiss), and `#221` (remote pane `[data-pane]` chrome targeting).
* **Wave 2 (filed at** `v0.1` **public launch, with Alex's approval):** File two focused issues: (1) `[app][plugins][feature] Vertical sidebar sections, row/session menu hooks, and stable DOM attributes` and (2) `[plugins][feature] Missing lifecycle events, state timestamps, stable cross-restart IDs, and whole-tab cross-session move`, attaching real Tern 0.9.42 Layer 1+2 screenshots plus the finalized mockup image and explicitly excluding `#313` (separate dock) and `#262` (Rail tree).

## Testing Decisions

Testing follows the repository's outside-in rules (end-to-end first, black-box public boundary second, lower-level only when higher layers cannot cover the case, asserting only user-visible behavior and never mirroring private internals). Every test names the user-visible failure it catches.

### Two testing seams (fewest possible, outside-in)

1. **Seam 1 (End-to-End, primary) — Isolated real Tern 0.9.42 window + static SDK type-check + reference mockup suite:**
   * **Real Tern E2E harness:** Launches an isolated Tern 0.9.42 instance with dedicated `/tmp` `TERN_CONFIG_DIR`, `TERN_DAEMON_SOCKET`, and `STENCIL_LOG_DIR` (never touching the developer's live Tern settings or sessions), links `tern/`, runs `tern plugin reload` (fails non-zero on any manifest or load error), and drives real user commands over Tern's control socket (`tern --control` + `tern ctl`):
     * `tern ctl plugins run plugin.session-sidebar.<cmd>` and overridden built-ins (`next_tab`, `previous_tab`, `move_tab_left`, `move_tab_right`, `new_tab`)
     * `tern ctl css` verifying `plugin:local:session-sidebar:marks` and `plugin:local:session-sidebar:sidebar-shape` load in order with zero CSS parse warnings in `tern.log`, and that toggling Layer 2 off clears `sidebar-shape` immediately
     * `tern ctl tree SEL` verifying `.tn-dk-c[data-pane='…']` marks, lifted `Pinned` rows, filtered-out visibility, focused outside-filter exemption, and absence of tab-title star/check pollution
     * `tern ctl state` and `tern ctl shot` verifying real tab/session switching, focus handoff, narrow-width legibility, and zero plugin hook budget trips (`plugin handler failed` / `plugin hook exceeded its budget`) in the isolated log
   * **Static SDK contract gate:** Generates `tern.d.luau` via `tern plugin types` and runs `luau-lsp analyze --platform=standard --definitions=@tern=tern.d.luau` under `--!strict` across all plugin Luau modules.
   * **Reference mockup regression harness (existing prior art):** Runs all 16 headless Chrome Puppeteer flows (`initial`, `navPin`, `agent`, `filters`, `search`, `keysMenu`, `drag`, `views`, `chrome`, `resize`, `rename`, `activity`, `sort`, `icons`, `grouping`, `pinOnce`) whenever the reference HTML mockup is touched.
2. **Seam 2 (Black-Box public core boundary) — Pure Luau plugin core (**`SessionSidebarCore`**):**
   * **Why this second seam is strictly required:** End-to-end real Tern runs cannot deterministically or cheaply cover (a) cross-restart pin re-matching when `TabInfo.id` slot numbers change across restarts and remote hosts disconnect/reconnect, (b) combinatorial 5-status urgency aggregation, active-tab `Done` suppression, focus/`Mark seen` clearing, `Recent state age` tie-breaking, uniform `Pinned` Host/Status filtering, 5-field Search, and visual-order `next_tab` stepping across multi-host multi-pane workspaces without spawning dozens of slow live agents, or (c) CSS generation/sanitization edge cases and Layer 2 kill-switch golden outputs.
   * **Boundary rule:** Tests call ONLY the core module's public entry points—supplying `tern.d.luau`-shaped workspace snapshots, events, persisted `tern.kv` JSON, and user commands—and assert ONLY observable outputs: rendered `WidgetView` / `WidgetCardRow` tables (enforcing Tern's 32-row, 200-char, and 3-action limits), `cx:pick` item lists, emitted `marks` and `sidebar-shape` CSS strings (via reviewed golden-master snapshots with fixed placeholders for dynamic IDs/timestamps), serialized `tern.kv` JSON (verifying `[]` empty-array tagging and zero slot-ID storage), and requested high-level `cx` effect operations (`switch`, `focus`, `move_to_new_tab`, `close`, `toast`, `edit_widgets`). No private helpers or internal call order are asserted.

### High-value scenarios verified across the two seams

* **Manifest, reload, and budget safety (Seam 1):** Clean load via `tern plugin reload`, zero log errors/warnings, zero budget trips under rapid focus/title/agent churn, and one-time first-run onboarding toast (`onboarding_shown` persisted so reload does not repeat it).
* **Pinned lifecycle and restart durability (Seams 1 & 2):** Pin/unpin, one-row-only lifting with zero duplicate rows, manual reorder via `move_tab_left`/`move_tab_right` override, `Pinned` collapse toggle, `Unpin all`, close pruning (`tab_closed`), offline-host retention without pruning, and cross-restart composite-key re-matching when `TabInfo.id` changes.
* **Status,** `Done` **marks, and triage loop (Seams 1 & 2):** Multi-pane urgency aggregation (`Needs you → Failed → Done → Working → Idle → Other`), active-tab `Done` suppression, background `Done`/`Failed` clearing on `focus` and `Mark seen / Dismiss`, zero tab-title mutation, untouched native `inbox`, and oldest-first `Next / Previous waiting session` cycling across hosts/sessions.
* **Filters, sort, 5-field search, and contextual active row (Seams 1 & 2):** Uniform Host/Status filtering across ordinary groups and `Pinned`, non-destructive `new_tab`, focused/new tab exemption outside active filters, 3-option `Sort by` leaving `Pinned` order untouched, sorted `move_tab` refusal toast, `Reset to defaults` preserving folds, 5-field Search matching host/session/tab/program/pane across folded groups, and per-window memory vs `tern.kv` default persistence.
* **Cross-session move and bulk close safety (Seams 1 & 2):** Lossless 1-pane `Move tab to session…` preserving pin keys; explicit refusal toast on multi-pane tabs without calling pane moves; `Close other tabs` closing idle-only tabs immediately and prompting via 2-option `cx:pick` when any sibling is active or unseen.
* **Layer 2 kill-switch and theme safety (Seams 1 & 2):** Runtime toggle empties `sidebar-shape` immediately while Layer 1 stays fully operational; CSS golden assertions confirm zero hardcoded hex colors, valid CSS syntax, and zero prohibited `.nav-head` / host-header hacks.

## Out of Scope

* **Rex (**`rex/`**) and Herdr (**`herdr/`**) delivery specs and plugins:** Deferred past Tern `v0.1`; their four research tickets are currently **On Hold** on [Wayfinder map: spec for the session sidebar design as public plugins for Tern, Rex and Herdr](<https://linear.app/paradigmainc/issue/DEV-1500>).
* **Companion OSC 7501 hook shims for non-reporting agents:** No `agent-hooks/` folder, no `/dev/tty` verification spike, no agent-config installer, and no Herdr shim ([Decide which agents get a status integration first, and what an integration must do](<https://linear.app/paradigmainc/issue/DEV-1519>)). Non-reporting agents show no status mark and sit in `Other (No status)`.
* **Terminal screen scraping:** Core plugins consume each app's native status source only; no plugin parses terminal scrollback or pane text to guess agent state.
* **The HTML mockup's conversation pane (**`C1`**–**`C11`**):** Messages, decision cards, reply composer, drafts, and offline composer handling belong to Tern's own panes; the HTML mockup keeps the canned conversation pane solely as simulation scaffolding ([Decide whether the mockup's conversation pane belongs to the design](<https://linear.app/paradigmainc/issue/DEV-1525>)).
* **Phones and browser clients:** Desktop Tern windows on macOS, Linux, and Windows only ([Decide the session sidebar's row layout, toolbar, settings and width](<https://linear.app/paradigmainc/issue/DEV-1512>)).
* **Host-half code, Surface Protocol binaries, and pane-hosted sidebar blocks:** Excluded by the window-half-only Tern plugin shape ([Decide the shape of the Tern plugin: its own list in a pane, changes to Tern's own sidebar, or a request to the maker](<https://linear.app/paradigmainc/issue/DEV-1516>)).
* **Removed or Tern-dropped items:** `Show Pinned` (`P2`), pinning a whole group, hover-opened nested submenus (`F8`), `Date created` sort (`F18`), Asc/Desc sort sub-axis (`F20`), `Pinned` in status filter (`F26`), inline `Filtered · Clear` strip, vertical-sidebar bottom `Disconnected hosts` drawer (`S5`), host-header folding (`S6`–`S7`), `Collapse other groups`, double-click rename (`X17`), Status-section context menu, sidebar width resizing (`L3`/`L8`–`L10`, app-native), Settings sheet (`L4`/`L11`), and decorative chrome (`L12`).
* **Blocking** `v0.1` **on Stencil:** Zero build tickets wait for Layer 3 upstream APIs to ship.

## Further Notes

* **Source map and reference artifacts:** Follows [Wayfinder map: spec for the session sidebar design as public plugins for Tern, Rex and Herdr](<https://linear.app/paradigmainc/issue/DEV-1500>), which holds the finalized interactive HTML mockup attachment (`Session sidebar mockup (interactive HTML)`), and [Decide the shape of the Tern plugin: its own list in a pane, changes to Tern's own sidebar, or a request to the maker](<https://linear.app/paradigmainc/issue/DEV-1516>) / [Task: look at Tern's own sidebar in the running app for what the manual leaves open](<https://linear.app/paradigmainc/issue/DEV-1514>), which hold the live Tern 0.9.42 screenshots.
* **Downstream workflow:** This spec is ready for `/to-tickets` to decompose into vertical tracer-bullet build slices targeting `github.com/alexfazio/session-sidebar` (repository scaffold + mockup/spec archival, Luau core + `tern.kv` state & black-box harness, Layer 1 `#widgetbar` + `cx:pick` + `marks` + triage/actions, Layer 2 `sidebar-shape` CSS + kill-switch + `tern.override` + isolated real-Tern E2E verification, and public release + Wave 2 Stencil filing).
* **Tern SDK baseline:** Every Tern API signature, selector, and limitation in this spec is verified against **Tern 0.9.42 (**`d4c59a0`**)**. Before building, regenerate `tern.d.luau` with `tern plugin types` against the current installed Tern build and verify whether any Wave 1 issue (`#497`, `#209`, `#403`, `#221`) has already shipped natively.
