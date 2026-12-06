# Session Sidebar

A unified multi-host sidebar layout for Herdr Desktop that maps 1:1 to Herdr Spaces while keeping Herdr's native `sheet-tabs`, `sheet-pane`, `files`, and `changes` panels intact.

## What you see

- **Left sidebar (`284px` default, resizable `160–480px`, folds to `76px` rail):**
  - `46px` window-drag top bar beside macOS traffic lights: left-aligned Fold sidebar button (`28×28px`, `rounded(8)`) directly next to the traffic lights, and right-aligned View & filter, Activity view eye (circular pill highlight when active), and Inbox bell (with count pill).
  - `30px` inline search input (`rounded(9)`, translucent glass fill, `border(t.accent)` on focus) with clear button.
  - Unified scrollable list: sticky `"Open tab (outside filter)"` when needed, collapsible `Pinned` section across all hosts/spaces in every mode, then flat top-level Spaces and Tabs (no git-worktree nesting), or Status sections (`Needs you •`, `Failed •`, `Working •`, `Done •`, `Idle`) with Rex-style inset status boxes in Activity view. Rows use `22×22px` colored rounded-square app icon tiles (`20×20px` inside multi-pane split cards) with top-right corner status dots.
  - Bottom Disconnected hosts drawer above the `36px` native machine-switcher & Settings footer.
- **Right work column:** Herdr's shipped `sheet-tabs` (`46px`), floating `12px` rounded frosted terminal panes (`window_blur: true`, `gap: 8`, `terminal_opacity: 0.86`, hairline borders), `34px` `sheet-pane` headers, `.AppleSystemUIFont` (SF Pro) UI text, `.AppleSystemUIFontMonospaced` (SF Mono 13pt, `1.15` line height) terminal text, and toggleable `files` / `changes` panel.

## How it behaves

- **Statuses:** `blocked` (corner alert dot + halo dot in Spaces view; calm blue `Waiting for input` inset card in Activity view; `Needs you` pill in Inbox), raw terminal `error` (`Failed` dot/card/pill), `working` (`12px` spinning arc + amber `Working` inset card in Activity view), `done` (filled dot), `idle` (clean, no dot clutter).
- **Clicks & hovers:** Clicking a tab runs `tab.select`; clicking a pane inside a multi-pane card runs `pane.focus`. Hover reveals Pin/Unpin and Close buttons on rows and `+` on hosts/spaces. Right-click opens native Herdr popups for tabs, spaces (including 6-color swatch picker and git worktrees), hosts, Pinned, and machines.
- **Reordering:** Pointer drag-and-drop with a `2px` accent drop indicator reorders tabs within their own space (`tab.move`), spaces within their host (`space.move`), and pinned tabs within `Pinned` (`shared`).
- **Sync:** Calls `setAgentOrder()` to align `agent.next`/`agent.prev` to visual order and `setBadge()` to mirror the Inbox count on the macOS Dock icon.

## Built from

- Layout: `layouts/session-sidebar.json` + preview `layouts/session-sidebar.svg`.
- Mod: `mods/session-sidebar/` (`main.js`, `lib/{model,state,view_model}.js`, `ui/{actions,body,footer,icons,overlays,sidebar_layout,topbar,watcher}.js`, `icons/*.svg`, `mod.json`).
- Shipped mods reused untouched: `sheet-tabs`, `sheet-pane`, `files`, `changes`, `worktree`, `machine-add`.
- Commands called: `space.new`, `space.select`, `space.rename`, `space.move`, `space.close`, `tab.new`, `tab.select`, `tab.rename`, `tab.move`, `tab.close`, `pane.focus`, `terminal.pin`, `layout.resize`, `layout.show`, `layout.hide`, `mod.open`, `app.settings`.
- Programs executed (never during `checking()`): `git rev-parse`, `git symbolic-ref`, `git rev-list`, `hc machine ls --json`, `hc machine rm/add`.

## Watch out

- `tab.move` in Herdr only reorders within a space, so cross-space tab moves are intentionally omitted.
- `tab.close` ends PTYs, so reopening a closed tab starts a fresh terminal in the same space and folder.
- Never pass `"transparent"` to GPUI color methods; use theme tokens or `#rrggbbaa`.

## Done when

- `node --test tests/herdr/*.test.mjs` passes all unit tests.
- `herdr-app check herdr/mods/session-sidebar` exits `0` with zero errors.
- `./scripts/check_herdr.sh` passes end-to-end and live `herdr-app status` reports `"errors": []`.
