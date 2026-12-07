# Session Sidebar for Rex (`~/.config/rex/init.lua`)

Pure Lua 5.1 module for [Rex](https://www.superlogical.com/rex) (`>= 0.1.0-preview.25`) using **only Rex's native UI** — zero separate TUI panes, zero external processes.

It pairs Rex's built-in sidebar (Activity mode `⌘.`, OSC 7501 status badges, native text filter `⌥⌘F`) with real server-side session/tab ordering (`session.move`, `session.move_window`, `session.transfer_window`) and native Command Palette pickers (`rex.ui.pick`, `rex.ui.input`, `rex.mode`).

Part of the [Session Sidebar](../README.md) monorepo.

---

## Screenshots (Rex UI reference)

| Dark — Cross-host `rex.ui.pick` Switcher + `★ Pinned` (`ctrl+alt+k`) | Light — Native Activity triage (`⌘.`) |
| --- | --- |
| ![Session Sidebar in Rex dark theme showing ★ Pinned, multi-host sidebar, and cross-host Switcher overlay](../docs/screenshots/rex-dark-switcher.png) | ![Session Sidebar in Rex light theme showing native Activity mode grouped by priority with Blocked, Failed, Working, and Done cards](../docs/screenshots/rex-light-activity.png) |

---

## Install

1. Link (or copy) [`rex/session_sidebar/`](session_sidebar/) into your Rex config directory:

   ```sh
   mkdir -p ~/.config/rex
   ln -s "$(pwd)/rex/session_sidebar" ~/.config/rex/session_sidebar
   ```

2. Add one line to `~/.config/rex/init.lua`:

   ```lua
   require("session_sidebar").setup()
   ```

   See [`init.example.lua`](init.example.lua) for optional settings (`local_host_label`, `pinned_label`, `include_remote_hosts`, custom `keys`, `bind_defaults = false`).

3. Validate and reload:

   ```sh
   rex config check
   rex config reload
   ```

## Commands & Default Keybinds

All defaults use `ctrl+alt+*` so they do not collide with any built-in Rex macOS shortcut. Every action also appears under **`Session Sidebar`** in Rex's native **Command Palette** (`⌘⇧P` or the `⌘` button in the sidebar header).

| Command Palette Title | Action Name | Default Keybind | What it does |
| --- | --- | --- | --- |
| Session Sidebar: Switcher & 5-Field Search… | `session_sidebar_switcher` | `ctrl+alt+k` | Cross-host `rex.ui.pick` (pinned first, urgency sorted, 2-line subtitle + status/age, retains offline remote pins). |
| Session Sidebar: Next Waiting Session | `session_sidebar_next_waiting` | `ctrl+alt+n` | Jumps oldest-first to the next `Blocked` or `Failed` tab across all connected hosts. |
| Session Sidebar: Previous Waiting Session | `session_sidebar_prev_waiting` | `ctrl+alt+b` | Cycles backward through `Blocked` and `Failed` tabs across all connected hosts. |
| Session Sidebar: Pin / Unpin Active Tab | `session_sidebar_toggle_pin` | `ctrl+alt+p` | Same-host: transfers live tab into/out of a real top **`★ Pinned`** session (`session.transfer_window`), restoring its original session on unpin and removing `★ Pinned` when empty. Remote host: saves cross-host pin for the Switcher. |
| Session Sidebar: Sort Native Sidebar… | `session_sidebar_sort` | `ctrl+alt+s` | Reorders real Rex sessions (`session.move`: Waiting first or A–Z, keeping `★ Pinned` first) or active session tabs (`session.move_window`: Urgency, Recent activity, or A–Z). |
| Session Sidebar: Filter Switcher (Hosts & Status)… | `session_sidebar_filter` | `ctrl+alt+f` | Multi-select `rex.ui.pick{ multiple = true }` for Hosts & Statuses, then opens the filtered Switcher. |
| Session Sidebar: Reset Switcher Filters | `session_sidebar_reset_filters` | *(palette)* | Clears saved Switcher Host & Status filters. |
| Session Sidebar: Move Tab to Session… | `session_sidebar_move_tab` | `ctrl+alt+m` | Transfers the active live tab (panes & scrollback intact) to another same-host session. |
| Session Sidebar: Close Other Tabs (Guarded) | `session_sidebar_close_others` | `ctrl+alt+w` | Closes idle siblings immediately (undoable via `⇧⌘T`), or prompts with a 2-option `rex.ui.pick` guard when any sibling is `Blocked` or `Working`. |
| Session Sidebar: Rename Active Tab… | `session_sidebar_rename_tab` | `ctrl+alt+r` | Renames the active tab via `rex.ui.input` prefilled with its current title. |
| Session Sidebar: New Group / Session… | `session_sidebar_new_session` | `ctrl+alt+g` | Creates a new Rex session via `rex.ui.input` and selects it. |
| Triage Key Mode (`sidebar`) | `client.mode.enter` | `ctrl+alt+space` | Enters an exclusive one-shot key mode: `k` switcher, `n`/`b` next/prev waiting, `p` pin, `s` sort, `f` filter, `m` move, `w` close others, `r` rename, `g` new session, `e` toggle native Activity (`⌘.`), `1`/`2` Activity by Priority/Session, `c` collapse other sessions, `u` mark unread, `Esc` exit. |

## What changes in Rex's native sidebar vs Command Palette

- **Directly in Rex's native sidebar:** Built-in Activity cards (`⌘.`), native OSC 7501 status badges, real top **`★ Pinned`** session for local pins, real session & tab sorting (`session.move` / `session.move_window`), real tab transfers, renames, and new sessions.
- **In Rex's native Command Palette (`rex.ui.pick`):** Cross-host pinned list (including offline remote pins), 2-line rows with OSC 7501 messages and ages, and multi-select Host/Status filtering (Rex does not expose an API to hide arbitrary rows inside its native sidebar).

## Verification

```sh
./scripts/check_rex.sh
```
