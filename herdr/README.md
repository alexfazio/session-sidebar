# Session Sidebar for Herdr Desktop

Native GPUI sidebar mod, layout, and paired Rex Light/Dark themes for [Herdr Desktop](https://github.com/herdrdev/herdr-app) (`herdr-app 0.1.20`+ / `hc 0.1.23`+), providing custom `sidebar-top`, `sidebar-body`, `tabs`, and `pane` parts while keeping Herdr's native `files` and `changes` panels intact.

Part of the [Session Sidebar](../README.md) monorepo.

---

## Screenshots (Live Herdr Desktop)

| Rex Light — Host view (`Pinned`, Spaces, status dots) | Rex Dark — Activity view (urgency sections, callouts, inline paths) |
| --- | --- |
| ![Session Sidebar in Herdr Desktop light theme showing Pinned zone, Spaces, stacked multi-pane tile, and bottom Filter pill](../docs/screenshots/herdr-light-host.png) | ![Session Sidebar in Herdr Desktop dark theme showing Activity view with Needs you callouts, Working, Done, Idle sections, and inline paths](../docs/screenshots/herdr-dark-activity.png) |

---

## Design choices

- **1:1 Herdr Spaces:** Every sidebar group maps directly to a Herdr Space (`spaces()`), and every row maps to a Herdr Tab (`space.tabs[]`). Tabs reorder within their own space (`tab.move`); spaces reorder within their host (`space.move`).
- **Native-compatible top tab strip (`tabs` part) & pane header (`pane` part):** Keeps Herdr's folder-tab strip, drag reorder, wheel switching, `program_background` pane headers, and per-space `Files`/`Changes` toggles intact while aligning tabs, `+`, and Linear-style `28×28` circular `Browser`/`Files`/`Changes` icon buttons level with the macOS traffic lights and right-aligned with the pane-header actions. Top tabs share a single fixed trailing slot where the status indicator swaps in-place to the `×` close button on hover so tab widths never shift, and newly created tabs (`⌘T`, `+` menu, space `⊕`, `⌘P`) append cleanly to the end of their space's tab strip instead of inserting mid-list after the active tab. Pressing the `Browser` button opens our forked [`terminal-browser`](../forks/terminal-browser) (double-buffered compressed Kitty presenter + `herdr-app` adapter, synced via [`scripts/sync_terminal_browser.sh`](../scripts/sync_terminal_browser.sh)) in a split pane—right when wide enough or below on narrow windows—so full `terminal-browser` features (`ls`, `action`, DevTools, tabs, `--ssh`) work natively inside Herdr.
- **Rex Dark/Light themes, Liquid Glass pills & clipped pane corners:** Ships paired [rex-dark.json](themes/rex-dark.json) (`#0e1217` sheets + `#15191a` obsidian graphite chrome + `#202324` borderless Activity inset callouts) and [rex-light.json](themes/rex-light.json) (`merino-light` + bright active-Rex `#f9f9fa` porcelain chrome, pure-white floating sheets, and elevated white active pills) wired via `"theme": { "dark": "rex-dark", "light": "rex-light" }` so switching macOS or Herdr appearance updates every surface automatically. Uses Herdr's native `"corners": { "radii": [11, 11, 11, 11], "outside": "chrome" }` pane clipping (`gap: 8`), `"terminal_padding": [16, 10]` so terminal apps and the terminal scrollbar stay cleanly inset from pane edges, native macOS `.SystemUIFont` (SF Pro) across all UI surfaces, `Menlo` (14pt, weight `400`, `1.0` line height) terminal text, unified Apple SF-Symbol SVG chrome icons vertically centered with the traffic lights in a `46px` titlebar, `20×16` Rex-style gradient squircle app icon tiles, Rex-matched directional Liquid Glass active pills (`30px` capsules in normal view and rounded cards in Activity view with NW/SE specular arcs and vanishing NE/SW corners), a fast-fading macOS-style overlay sidebar scrollbar inside a dedicated non-overlapping right gutter, vertically aligned right-side status dot & count/age columns across all 5 distinct statuses (orange `Needs you`, red `Failed`, yellow `Working`, green `Done`, filled grey `Idle`), bold machine headers (`laptop`/`globe` + `space-new` on hover), clean dotless semibold space headers (`⊕` and chevron on hover), and Settings > Look switches for **Pane gaps** (`Off` / `4` / `8` / `12`).

## Features

- **Titlebar actions beside traffic lights (`sidebar-top`, right-click anywhere to customize visible items):**
  - **Fold sidebar** (`⌘\`): left-aligned right beside the macOS traffic lights; folds to Herdr's `76px` compact icon rail and restores previous width (`303px` default).
  - **View & filter** (`⌘⇧V`): 2-column native popover for `Group by` (`Host` / `Space` / `Status` / `None`), `Sort by` (`Manual` / `Last created` / `Recent state age` / `Last viewed` / `Name (A–Z)`), multi-select `Hosts` (`All hosts` / `Online only`), and multi-select `Status` (`All statuses`, `Pinned`, `Needs you`, `Failed`, `Working`, `Done`, `Idle`). In `Group by: None`, all tabs appear in one ungrouped flat timeline across every host and space with inline `Space · Host` origin subtitles and the active sort mode's matching age badge (`created_ms` for `Last created`, state age for `Recent state age`, and focus history for `Last viewed`).
  - **Activity view** eye (`⌘.` or `⌘⇧E`, right-click for **Activity layout** `By Tab` / `By Space` and direct Status filter): circular pill toggle showing tabs grouped by urgency (`Needs you •`, `Failed •`, `Working •`, `Done •`, `Idle`) and optional `Pinned` section (toggleable in Status filter; all Activity sections can be dragged by their headers to reorder). In **By Space** layout (also reachable from **View & filter → Group by** or Command Palette `Toggle Activity layout`), each multi-tab Space appears once under its highest-urgency section inside a Rex-matched borderless `16pt` rounded container card with flush Liquid Glass active pills, hover `+`/fold header controls, and click-to-open lead tab (loading all sibling tabs into the top tab bar), while single-tab Spaces stay bare without extra wrapper chrome. Includes shortened working-directory path (`~/...`) inline beside short tab titles, close `×` on hover like Rex, and inset callout boxes only on attention items (`Needs you` / `Failed`). `Done` tabs stay in `Done` while their agent reports `done` in `herdr-core` (leaving `Done` when the agent changes state, closes, or you press `⌘⇧M` Mark seen). Displays Rex's blue attention dot (`#56a8fe` dark / `#007aff` light) only when out of Activity view and at least one tab needs attention.
  - **Notifications / Inbox** bell (`⌘⇧I`, hidden by default — toggle via right-clicking the sidebar topbar): live badge count (mirrored to the macOS Dock icon via `setBadge()`) and "Needs attention" popover with app icon tiles, inset summaries, click-to-focus, and dismiss.
- **Unified `Pinned` section:** Works across all hosts and spaces in both normal and Activity views, syncing agent pins via `terminal.pin` and supporting non-agent tabs plus manual drag-reorder via `shared()`.
- **Inline footer search (`⌘⌥F`):** Rex-style full-capsule `Filter` search pill embedded directly in the bottom footer bar between the fixed-width machine switcher and settings button (keeping the search pill's width completely stable as you cycle tabs across machines while reclaiming a full row of vertical space for tabs), live-filtering spaces, tabs, branches, hosts, and agents with match highlighting and `×` clear button. Under any active filter or search, empty spaces and hosts are hidden, checked `Pinned` tabs stay visible in the `Pinned` section regardless of unchecked statuses, and an open tab outside the filter stays visible inline inside its own Space or section.
- **Multi-pane tabs (Rex-style stacked tiles):** Tabs with 2+ panes stay a single clean row with peeking back-card layers behind the lead app icon tile (1 layer for 2 panes, 2 layers for 3+ panes) and list all pane titles in the hover tooltip. Only the active tab renders a highlight pill, so active sessions stand out immediately from multi-pane tabs.
- **Apple-native Rex-styled context menus, upward machine switcher & `⌘P` Quick Switcher:** Compact macOS Liquid Glass menus (frosted popover surfaces, tight `26px` rows, Apple-blue hover and keyboard selection with white ink/icons and shortcut hints) for tabs in both the sidebar and top tab bar (`Rename`, `Pin to top` / `Unpin`, `New tab` from the tab bar, `Mark seen`, `Move up/down` in the sidebar, `Close other tabs`, `Close tab`), spaces (`New tab`, `Rename`, `New/Open/Remove worktree`, 6-color Herdr swatch picker, `Move up/down`, `Collapse other spaces`, `Close space`), hosts, Pinned (`Unpin all`), View & filter popovers, an anchored upward-unfolding footer machine switcher toggle (unfolding cleanly above the machine button without covering `Filter` or `Settings`, and folding closed when re-clicked or clicked outside), and `⌘P` Quick Switcher (`session-sidebar.open_picker`) matching Rex's `⌘K` switcher while preserving Herdr's space grouping, collapsible quiet spaces, `Ctrl+D` close, and new tab/space actions.
- **Disconnected hosts drawer:** Unreachable remote hosts collapse into the bottom drawer with a live **Reconnect** button, while keeping a dimmed metadata cache searchable when offline.

## Install

From the repository root:

```sh
./scripts/install_herdr.sh --switch
```

This links [`herdr/mods/session-sidebar/`](mods/session-sidebar/) into `~/.config/herdr-app/mods/session-sidebar`, copies the layout and Rex Dark/Light themes, merges the `layout:session-sidebar` shortcuts into `~/.config/herdr-app/keys.json` (creating a backup first), disables macOS CoreText font-smoothing dilation strictly for `dev.herdr.app` (`defaults write dev.herdr.app AppleFontSmoothing -int 0`, eliminating GPUI's light-on-dark glyph thickening so `Menlo` 12 pt and `.SystemUIFont` UI labels match Rex's Retina sharpness in both Dark and Light themes; revert anytime with `defaults delete dev.herdr.app AppleFontSmoothing`), validates the mod with `herdr-app check`, and switches the running window to `session-sidebar`. Restart Herdr once (`⌘Q` and reopen, or `herdr-app do app.restart`; `herdr-core` keeps all running terminals alive) for the `AppleFontSmoothing` preference to take effect.

Switch back to Herdr's default layout anytime with `⌘⇧L` or `herdr-app do layout.switch --name main`.

## Shortcuts (`layout:session-sidebar`)

| Key | Action |
|---|---|
| `⌘⌥F` | Focus sidebar search input |
| `⌘.` / `⌘⇧E` | Toggle Activity view (matching Rex's `⌘.`) |
| `⌘⇧V` | Open View & filter popover |
| `⌘⇧I` | Open Inbox ("Needs attention") |
| `⌘⇧M` | Mark active tab seen (clears `Done` / `Failed` indicator) |
| `⌘⌥P` | Pin or unpin active tab |
| `⌘⌥N` / `⌘⌥⇧N` | Jump to next / previous attention tab |
| `⇧⌘]` / `⇧⌘[` | Step next / previous tab (follows visible Activity sidebar order with triage anchor in Activity view; cycles current Space tabs in Host view) |
| `⌘W` / `⇧⌘W` | Close active pane/tab and focus the next neighbor in the same section or Space (falling back to previous, then adjacent section/Space) |
| `⌘⌥⇧C` | Collapse or expand all spaces |
| `⌘⌥⇧T` | Reopen last closed tab (fresh terminal in same space) |
| `⌘\` | Fold or expand sidebar rail |
| `⌘+` / `⌘=` | Increase terminal text size without zooming the sidebar |
| `⌘-` | Decrease terminal text size without zooming the sidebar |
| `⌘0` | Reset terminal text size to `14pt` |

### Customizing shortcuts

Every shortcut lives under `"layout:session-sidebar"` in `~/.config/herdr-app/keys.json` and reloads live when saved. To change or disable a default binding (for example, moving Activity view off `⌘.`), edit `~/.config/herdr-app/keys.json`:

```json
{
  "layout:session-sidebar": {
    "cmd-.": "terminal",
    "cmd-shift-a": "session-sidebar.toggle_activity"
  }
}
```

Re-running `./scripts/install_herdr.sh` preserves any keys you customized in `"layout:session-sidebar"`.

## Syncing the `terminal-browser` fork

Herdr's Browser button launches our surgical fork of `zenbu-labs/terminal-browser` pinned as a git submodule at [`forks/terminal-browser`](../forks/terminal-browser) (`alexfazio/terminal-browser`, branch `herdr-fix`).

On a fresh clone, initialize the submodule first:

```sh
git submodule update --init forks/terminal-browser
```

To pull upstream `zenbu-labs/terminal-browser` updates safely without risking your working install, run the atomic sync gate from the repository root:

```sh
# Test upstream rebase, tests, isolated build, and live Herdr check without installing
./scripts/sync_terminal_browser.sh --dry-run

# Full sync: rebase, verify, install locally, push herdr-fix, and print submodule bump step
./scripts/sync_terminal_browser.sh

# Sync and deploy across every connected `hc machine ls` host with zero-drift SHA verification
./scripts/sync_terminal_browser.sh --deploy-all

# Deploy the already-promoted herdr-fix build to every connected host without re-rebasing
./scripts/sync_terminal_browser.sh --deploy-only --deploy-all

# Or target specific hosts explicitly
./scripts/sync_terminal_browser.sh --deploy mbp --deploy hetzner-devbox
```

The script fetches `upstream/main`, rebases `herdr-fix` on an isolated temporary branch (aborting cleanly on conflict), enforces the `≤ 25` upstream modified-line and zero-new-dependency ceilings, runs `cargo test -p pixel-kitty`, `@zenbu-labs/pixel` terminal tests, and workspace typechecks, builds an isolated release bundle (preserving Zenbu's version-matched Apple-notarized Electron runtime on macOS so unattended remote Macs keep `EnableCookieEncryption=on` with zero Keychain prompts), runs the live 5K Herdr verification ([`scripts/verify_terminal_browser_herdr.py`](../scripts/verify_terminal_browser_herdr.py), which also supports `--machine <host>` to test remote Herdr panes directly), and only promotes locally, updates `herdr-fix`, and deploys to any `--deploy` / `--deploy-all` hosts when every check passes. For Linux hosts, `--deploy-all` fetches prebuilt `linux-x64` / `linux-arm64` bundles from GitHub Releases (`herdr-<sha>`, built by `.github/workflows/herdr-dist.yml`) or caches a single cross-arch build locally for fan-out, then verifies exact SHA parity across local and every deployed host. Afterward, record the bumped submodule pointer in this repo (`git add forks/terminal-browser`).

## Verify

```sh
./scripts/check_herdr.sh
```
