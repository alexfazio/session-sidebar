# Session Sidebar

A unified multi-host sidebar layout for Herdr Desktop that maps 1:1 to Herdr Spaces while keeping Herdr's native `sheet-tabs`, `sheet-pane`, `files`, and `changes` panels intact.

## What you see

- **Left sidebar (`264px` default, resizable `160–480px`, folds to `76px` rail):**
  - `40px` window-drag top bar aligned level with macOS traffic lights (right-click anywhere to customize toolbar items): left-aligned Fold sidebar button (`30×30px`, `20px` SF Symbol icon) directly next to the traffic lights, and right-aligned View & filter, Activity view eye (circular pill highlight when active; Rex blue dot only when out of Activity view and items need attention), and optional Inbox bell (off by default).
  - `28px` inline search input (`rounded(8)`, translucent glass fill, `border(t.accent)` on focus) with clear button.
  - Unified scrollable list (scroll-only scrollbar with right gutter clearance): sticky `"Open tab (outside filter)"` when needed, collapsible `Pinned` section matching the exact row layout of unpinned tabs in every mode, then flat top-level Spaces and Tabs (no git-worktree nesting, `28px` full-capsule active pills), or Status sections (`Needs you •`, `Failed •`, `Working •`, `Done •`, `Idle`) with Rex-style inset callouts only for attention statuses (`Needs you` / `Failed`). Rows use `20×16px` Rex-style gradient squircle app icon tiles with subtle stacked layers for multi-pane tabs and top-right corner status dots; only the active tab draws a highlight pill and border.
  - Bottom Disconnected hosts drawer above the `36px` native machine-switcher & Settings footer.
- **Right work column & Rex Dark/Light themes:** Paired `rex-dark` and `rex-light` themes (`merino-dark` / `merino-light` + `BlendTheme` frosted chrome and floating `12px` rounded panes) follow macOS / Herdr Dark and Light appearance automatically, paired with Herdr's shipped `sheet-tabs` (`46px`), `34px` `sheet-pane` headers, `.SystemUIFont` (SF Pro) across all UI chrome, `.SF NS Mono` (13pt, `1.15` line height) terminal text, and toggleable `files` / `changes` panel.

## How it behaves

- **Statuses:** `blocked` (corner alert dot + halo dot in Spaces view; calm blue `Waiting for input` inset box in Activity view; `Needs you` pill in Inbox), raw terminal `error` (`Failed` dot/box/pill), `working` (`12px` spinning arc, no inset box), `done` (filled dot), `idle` (clean, no dot clutter).
- **Clicks & hovers:** Clicking a tab runs `tab.select`; hovering a multi-pane tab shows its pane count and pane names in the tooltip. Hover reveals Pin/Unpin and Close buttons on rows and `+` on hosts/spaces. Right-click opens native Herdr popups for tabs, spaces (including 6-color swatch picker and git worktrees), hosts, Pinned, and machines.
- **Reordering:** Pointer drag-and-drop with a `2px` accent drop indicator reorders tabs within their own space (`tab.move`), spaces within their host (`space.move`), and pinned tabs within `Pinned` (`shared`).
- **Sync:** Calls `setAgentOrder()` to align `agent.next`/`agent.prev` to visual order and `setBadge()` to mirror the Inbox count on the macOS Dock icon.

## Built from

- Layout & themes: `layouts/session-sidebar.json`, preview `layouts/session-sidebar.svg`, `themes/rex-dark.json`, and `themes/rex-light.json`.
- Mod: `mods/session-sidebar/` (`main.js`, `lib/{model,state,view_model}.js`, `ui/{actions,body,footer,icons,overlays,sidebar_layout,topbar,watcher}.js`, `icons/*.svg`, `mod.json`).
- Shipped mods reused untouched: `sheet-tabs`, `sheet-pane`, `files`, `changes`, `worktree`, `machine-add`.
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
