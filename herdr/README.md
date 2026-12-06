# Herdr Desktop Session Sidebar

Native GPUI sidebar mod and layout for [Herdr Desktop](https://github.com/herdrdev/herdr-app) (`herdr-app 0.1.20`+ / `hc 0.1.23`+), keeping Herdr's native `sheet-tabs`, `sheet-pane`, `files`, and `changes` panels intact.

## Design choices

- **1:1 Herdr Spaces:** Every sidebar group maps directly to a Herdr Space (`spaces()`), and every row maps to a Herdr Tab (`space.tabs[]`) or multi-pane split card (`panes()`). Tabs reorder within their own space (`tab.move`); spaces reorder within their host (`space.move`).
- **Native `sheet-tabs` stays visible:** The `session-sidebar` layout keeps Herdr's top horizontal tab strip, `Files`/`Changes` toggles, and `sheet-pane` headers intact.
- **macOS frosted glass & typography:** Uses `"window_blur": true`, translucent chrome and floating rounded split-pane cards (`radius: 12`, `gap: 8`, `terminal_opacity: 0.86`), native macOS `.AppleSystemUIFont` (SF Pro) UI typography and `.AppleSystemUIFontMonospaced` (SF Mono, 13pt, `1.15` line height) terminal text, `22×22` colored rounded-square app icon tiles (`program.tile` + overrides) with corner status dots, and Settings > Look switches for **Window surface** (`Frosted dark` / `Frosted light` / `Follow theme`) and **Pane gaps** (`Off` / `4` / `8` / `12`).

## Features

- **Titlebar actions beside traffic lights (`sidebar-top`):**
  - **Fold sidebar** (`⌘\`): left-aligned right beside the macOS traffic lights; folds to Herdr's `76px` compact icon rail and restores previous width (`284px` default).
  - **View & filter** funnel (`⌘⇧V`): 2-column native popover for `Group by` (`Host` / `Space` / `Status`), `Sort by` (`Manual` / `Recent state age` / `Name (A–Z)`), multi-select `Hosts` (`All hosts` / `Online only`), and multi-select `Status` (`All statuses` / `Attention only`).
  - **Activity view** eye (`⌘⇧E`, right-click for direct Status filter): circular pill toggle showing detailed Activity cards grouped by urgency (`Needs you •`, `Failed •`, `Working •`, `Done •`, `Idle`) with inset rounded status boxes while keeping **Pinned** at the top.
  - **Inbox** bell (`⌘⇧I`): live badge count (mirrored to the macOS Dock icon via `setBadge()`) and "Needs attention" popover with app icon tiles, inset summaries, click-to-focus, and dismiss.
- **Unified `Pinned` section:** Works across all hosts and spaces in both normal and Activity views, syncing agent pins via `terminal.pin` and supporting non-agent tabs plus manual drag-reorder via `shared()`.
- **Inline search (`⌘⌥F`):** Native `Input` live-filtering spaces, tabs, branches, hosts, and agents with match highlighting, `×` clear button, and a sticky `"Open tab (outside filter)"` row whenever the active tab is filtered out.
- **Multi-pane cards:** Tabs with 2+ panes show each pane's icon, name, status, and (in Activity view) summary; clicking a sub-row focuses that exact pane (`pane.focus`).
- **Context menus & dialogs:** Right-click menus for tabs (`Rename`, `Pin/Unpin`, `Mark seen`, `Move up/down`, `Close other tabs`, `Close tab`), spaces (`New tab`, `Rename`, `New/Open/Remove worktree`, 6-color Herdr swatch picker, `Move up/down`, `Collapse other spaces`, `Close space`), hosts, Pinned (`Unpin all`), and footer machine switcher.
- **Disconnected hosts drawer:** Unreachable remote hosts collapse into the bottom drawer with a live **Reconnect** button, while keeping a dimmed metadata cache searchable when offline.

## Install

```sh
./scripts/install_herdr.sh --switch
```

Switch back to Herdr's default layout anytime with `⌘⇧L` or `herdr-app do layout.switch --name main`.

## Shortcuts (`layout:session-sidebar`)

| Key | Action |
|---|---|
| `⌘⌥F` | Focus sidebar search input |
| `⌘⇧E` | Toggle Activity view |
| `⌘⇧V` | Open View & filter popover |
| `⌘⇧I` | Open Inbox ("Needs attention") |
| `⌘⇧M` | Mark active tab seen (clears `Done` / `Failed` indicator) |
| `⌘⌥P` | Pin or unpin active tab |
| `⌘⌥N` / `⌘⌥⇧N` | Jump to next / previous attention tab |
| `⌘⌥⇧C` | Collapse or expand all spaces |
| `⌘⌥⇧T` | Reopen last closed tab (fresh terminal in same space) |
| `⌘\` | Fold or expand sidebar rail |

## Verify

```sh
./scripts/check_herdr.sh
```
