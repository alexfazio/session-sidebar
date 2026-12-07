# Session Sidebar

A unified multi-host sidebar layout for Herdr Desktop that maps 1:1 to Herdr Spaces while keeping Herdr's native `sheet-tabs`, `sheet-pane`, `files`, and `changes` panels intact.

## What you see

- **Left sidebar (`264px` default, resizable `160–480px`, folds to `76px` rail):**
  - `46px` window-drag top bar aligned dead-level with macOS traffic lights (`[14, 14]`, right-click anywhere to customize toolbar items): left-aligned Fold sidebar button (`30×30px`, `20px` SF Symbol icon) directly next to the traffic lights, and right-aligned circular Filter button (`line.3.horizontal.decrease.circle`), Activity view eye (circular pill highlight when active; Rex blue dot only when out of Activity view and items need attention), and optional Inbox bell (off by default).
  - Unified scrollable list (scroll-only scrollbar with symmetric `8px` Rex margins): sticky `"Open tab (outside filter)"` when needed, collapsible `Pinned` section matching the exact row layout of unpinned tabs in every mode, then flat top-level Spaces and Tabs (no git-worktree nesting, `30px` borderless floating Rex Liquid Glass active pills / `32px` pitch, status dots right-aligned without normal-view age clutter), or drag-reorderable Activity sections (`Pinned`, `Needs you`, `Failed`, `Working`, `Done`, `Idle`) with compact Rex-measured borderless inset callouts only for attention statuses (`Needs you` / `Failed`) and age indicators shown exclusively in Activity view. Rows use `20×16px` Rex-style gradient squircle app icon tiles with subtle stacked layers for multi-pane tabs; only the active tab draws a highlight pill.
  - Bottom `30px` Rex-style full-capsule `Filter` search pill (`rounded_full()`) and Disconnected hosts drawer above the seamless borderless `36px` Apple SF-Symbol machine-switcher (`globe`/`laptop` + `chevron.down`) & Settings (`gearshape`) footer.
- **Right work column & Rex Dark/Light themes:** Paired `rex-dark` (`#15191a` chrome, `#0e1217` sheets) and `rex-light` (`#f9f9fa` chrome, `#ffffff` sheets) themes follow macOS / Herdr Dark and Light appearance automatically, using Herdr's native `"corners"` pane clipping (`11px` radii, `8px` gap, `"terminal_padding": [6, 18]`), SF-Symbol styled `tabs` part (`46px`, tabs + `+` + `Files`/`Changes` aligned level with traffic lights), `34px` `pane` headers with always-visible SF-Symbol split/zoom/close buttons (no `"Needs you"` pill), `.SystemUIFont` (SF Pro) across all UI chrome, `Menlo` (12pt, weight `400`, `1.0` line height, matching Rex's terminal defaults) terminal text, and toggleable `files` / `changes` panel.

## How it behaves

- **Statuses:** `blocked` (orange corner alert dot + orange halo dot in Spaces view; calm blue `Waiting for input` inset box in Activity view; orange `Needs you` pill in Inbox), raw terminal `error` (red `Failed` dot/box/pill), `working` (yellow `12px` spinning arc, no inset box), `done` (green filled dot), `idle` (filled grey dot, vertically aligned with all other status indicators).
- **Clicks & hovers:** Clicking a tab runs `tab.select`; hovering a multi-pane tab shows its pane count and pane names in the tooltip. Activity cards show the shortened working-directory path (`~/...`) inline beside short titles, and hovering any row replaces the trailing status indicator with SF-Symbol Pin/Unpin and Close (`×`) buttons in place; hovering hosts/spaces fades in `+` and chevron aligned to the same vertical columns without a gray background pill. Right-click opens native Herdr popups for tabs, spaces (including 6-color swatch picker and git worktrees), hosts, Pinned, and machines.
- **Reordering:** Pointer drag-and-drop with a `2px` accent drop indicator reorders tabs within their own space (`tab.move`), spaces within their host (`space.move`), pinned tabs within `Pinned` (`shared`), and Activity view sections (`Pinned`, `Needs you`, `Failed`, `Working`, `Done`, `Idle`) in `shared`.
- **Sync:** Calls `setAgentOrder()` to align `agent.next`/`agent.prev` to visual order and `setBadge()` to mirror the Inbox count on the macOS Dock icon.

## Built from

- Layout & themes: `layouts/session-sidebar.json`, preview `layouts/session-sidebar.svg`, `themes/rex-dark.json`, and `themes/rex-light.json`.
- Mod: `mods/session-sidebar/` (`main.js`, `lib/{model,state,view_model}.js`, `ui/{actions,body,footer,icons,overlays,pane_header,sidebar_layout,tabs,topbar,watcher}.js`, `icons/*.svg`, `mod.json`).
- Shipped mods reused untouched: `files`, `changes`, `worktree`, `machine-add`.
- Commands called: `space.new`, `space.select`, `space.rename`, `space.move`, `space.close`, `tab.new`, `tab.select`, `tab.rename`, `tab.move`, `tab.close`, `terminal.pin`, `layout.resize`, `layout.show`, `layout.hide`, `mod.open`, `app.settings`.
- Programs executed (never during `checking()`): `git rev-parse`, `git symbolic-ref`, `git rev-list`, `hc machine ls --json`, `hc machine rm/add`.

## Watch out

- `tab.move` in Herdr only reorders within a space, so cross-space tab moves are intentionally omitted.
- `tab.close` ends PTYs, so reopening a closed tab starts a fresh terminal in the same space and folder.
- Never pass `"transparent"` to GPUI color methods; use theme tokens or `#rrggbbaa`.

## Done when

- `node --test tests/herdr/*.test.mjs` passes all unit tests.
- `herdr-app check herdr/mods/session-sidebar` exits `0` with zero errors.
- `./scripts/check_herdr.sh` passes end-to-end and live `herdr-app status` reports `"errors": []`.
