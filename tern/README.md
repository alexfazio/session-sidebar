# Session Sidebar — Tern Plugin (`v0.2.0`)

Window-half-only Luau plugin (`id = "session-sidebar"`) for desktop [Tern](https://tern.sh) (`>= 0.9.42`). One local install covers local and all attached remote hosts on macOS, Linux, and Windows.

## Install & update

```sh
# Install
tern plugin install github.com/alexfazio/session-sidebar/tern

# Update in place
tern plugin install github.com/alexfazio/session-sidebar/tern --force
```

## Widget bar setup

Tern plugins offer widgets without force-placing them. To add the two mockup-matched widgets (**Sidebar: View & Filter** and **Sidebar: Activity**) to `#widgetbar`:

- Open the command palette and run **`Session Sidebar: Setup widget`** (`ctrl+alt+e`), or
- Add both under `"widgets"` in `settings.json` (with `"tabs": "Vertical"`):
  `{ "id": "session-sidebar/filter" }` and `{ "id": "session-sidebar/activity" }`.

## Key commands

- `ctrl+alt+v` — Open View / Filter menu (`Group by`, `Sort by`, `Hosts`, `Status`, `Collapse/Expand all`, `New group`, `Reset to defaults`)
- `ctrl+alt+a` — Toggle Activity view (`Group by: Status`)
- `ctrl+alt+q` — 5-field Search sessions (tab, group, host, program/agent, pane titles)
- `ctrl+alt+n` / `ctrl+alt+b` — Next / Previous waiting session (oldest-first `Needs you` then `Failed`)
- `ctrl+alt+m` — Mark seen / Dismiss
- `ctrl+alt+p` — Pin / Unpin current tab (`ctrl+alt+k`/`j` reorder, `ctrl+alt+c` collapse, `ctrl+alt+u` unpin all, `ctrl+alt+o` manage)
- `ctrl+alt+s` — Filter by status…
- `ctrl+alt+r` — Move 1-pane tab to session…
- `ctrl+alt+w` — Close other tabs in session (with active/unseen confirmation)
- `ctrl+alt+l` — Live kill-switch: toggle Layer 2 sidebar CSS shaping on/off (Layer 1 `#widgetbar` and `cx:pick` remain fully active)

All default chords can be overridden or unbound via `settings.json` `keybinds`. User CSS themes always take precedence over plugin stylesheets.

## Package layout

- `plugin.toml` — Window-half-only manifest (`schema = 1`).
- `window.luau` — Thin Tern runtime adapter (`tern.kv`, `tern.chrome.widget`, `cx:pick`, `tern.css`, 6 minimal `tern.override` hooks, 250 ms bounded reconciliation).
- `lib/` — Pure `--!strict` Luau core modules with zero `tern.*`/`cx.*` calls.

See the [repository README](../README.md) for screenshots, the full 17-command table, architecture details, and automated test instructions. Licensed under MIT.
