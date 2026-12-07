# Session Sidebar

**Session Sidebar** is an open-source (MIT) terminal sidebar design and plugin monorepo with native desktop implementations for **[Herdr Desktop](#herdr-desktop)**, **[Rex](#rex)**, and **[Tern](#tern)**.

Each implementation brings the same agent-first triage workflow to its host terminal using native APIs—five-status agent awareness (`Needs you → Failed → Done → Working → Idle`), cross-session pinned tabs lifted to the top, a focused Activity view, host/status filtering, and fast keyboard navigation—without screen scraping or companion agent hook shims.

> **Local install only:** One local desktop install covers your local machine and all attached remote hosts. Nothing is installed on remote machines.

---

## Implementations at a glance

| Terminal | Mechanism | Minimum version | Full documentation |
| --- | --- | --- | --- |
| **[Herdr Desktop](#herdr-desktop)** | Native GPUI mod, layout, custom `tabs`/`pane` parts, and paired Rex Light/Dark themes (`herdr/`) | `herdr-app 0.1.20`+ / `hc 0.1.23`+ | [`herdr/README.md`](herdr/README.md) |
| **[Rex](#rex)** | Pure Lua 5.1 module for `~/.config/rex/init.lua` using native sidebar ordering + `rex.ui.pick` (`rex/`) | `0.1.0-preview.25`+ | [`rex/README.md`](rex/README.md) |
| **[Tern](#tern)** | Window-half Luau plugin with `#widgetbar` triage cards, `cx:pick` views, and kill-switchable CSS shaping (`tern/`) | `0.9.42`+ (vertical tabs) | [`tern/README.md`](tern/README.md) |

---

## Quick start & screenshots

### Herdr Desktop

1:1 Herdr Spaces sidebar with unified `Pinned` tabs, Activity view callouts and inline paths, stacked multi-pane tiles, bottom `Filter` pill, paired Rex Light/Dark themes, and terminal-only `⌘+`/`⌘-`/`⌘0` zoom.

```sh
git clone https://github.com/alexfazio/session-sidebar.git
cd session-sidebar
./scripts/install_herdr.sh --switch
```

Switch back to Herdr's default layout anytime with `⌘⇧L` or `herdr-app do layout.switch --name main`.  
**Full guide, features, and shortcuts:** [`herdr/README.md`](herdr/README.md)

| Rex Light — Host view (`Pinned`, Spaces, status dots) | Rex Dark — Activity view (urgency sections, callouts, inline paths) |
| --- | --- |
| ![Session Sidebar in Herdr Desktop light theme showing Pinned zone, Spaces, stacked multi-pane tile, and bottom Filter pill](docs/screenshots/herdr-light-host.png) | ![Session Sidebar in Herdr Desktop dark theme showing Activity view with Needs you callouts, Working, Done, Idle sections, and inline paths](docs/screenshots/herdr-dark-activity.png) |

---

### Rex

Pure `~/.config/rex/init.lua` Lua 5.1 module adding real server-side `★ Pinned` lifting, session/tab sorting, a cross-host 5-field `rex.ui.pick` Switcher, guarded bulk tab close, and an exclusive `sidebar` key mode (`ctrl+alt+space`)—using only Rex's native UI.

```sh
git clone https://github.com/alexfazio/session-sidebar.git
mkdir -p ~/.config/rex
ln -s "$(pwd)/session-sidebar/rex/session_sidebar" ~/.config/rex/session_sidebar
```

Add one line to `~/.config/rex/init.lua`:

```lua
require("session_sidebar").setup()
```

Validate and reload Rex:

```sh
rex config check && rex config reload
```

**Full guide, commands, and shortcuts:** [`rex/README.md`](rex/README.md)

| Dark — Cross-host `rex.ui.pick` Switcher + `★ Pinned` (`ctrl+alt+k`) | Light — Native Activity triage (`⌘.`) |
| --- | --- |
| ![Session Sidebar in Rex dark theme showing ★ Pinned, multi-host sidebar, and cross-host Switcher overlay](docs/screenshots/rex-dark-switcher.png) | ![Session Sidebar in Rex light theme showing native Activity mode grouped by priority with Blocked, Failed, Working, and Done cards](docs/screenshots/rex-light-activity.png) |

---

### Tern

Window-half Luau plugin preserving Tern's native **Host › Session › Tab** sidebar while adding `#widgetbar` Filter and Activity triage cards, lifted `Pinned` rows, 5-field search, lossless 1-pane tab moves, and an instant Layer 2 CSS kill-switch (`ctrl+alt+l`).

```sh
# Install (copies only the /tern plugin package)
tern plugin install github.com/alexfazio/session-sidebar/tern

# Update in place
tern plugin install github.com/alexfazio/session-sidebar/tern --force
```

With `"tabs": "Vertical"` enabled, run **`Session Sidebar: Setup widget`** (`ctrl+alt+e`) in Tern's command palette to place `session-sidebar/filter` and `session-sidebar/activity` in your `#widgetbar`.  
**Full guide, 17-command table, widget setup, and 3-layer architecture:** [`tern/README.md`](tern/README.md)

| Light — Filter & View widget card + lifted `Pinned` zone | Dark — Narrow (~236 px) filtered sidebar + Activity card |
| --- | --- |
| ![Session Sidebar in Tern light theme showing lifted Pinned zone and inline Filter & View widget card](docs/screenshots/tern-light-layer1-layer2.png) | ![Session Sidebar in Tern dark theme at narrow 236 px sidebar width with active Status filter and Activity Eye card](docs/screenshots/tern-dark-narrow-filtered.png) |

---

## Repository structure

- [`herdr/`](herdr/README.md) — Herdr Desktop GPUI mod (`herdr/mods/session-sidebar/`), layout (`herdr/layouts/`), paired Rex Light/Dark themes (`herdr/themes/`), and shortcuts (`herdr/keys.json`).
- [`rex/`](rex/README.md) — Native Rex Lua 5.1 module (`rex/session_sidebar/`) and example config (`rex/init.example.lua`).
- [`tern/`](tern/README.md) — Installable window-half-only Tern Luau plugin (`plugin.toml`, `window.luau`, and pure `--!strict` core modules under `tern/lib/`).
- [`mockup/`](mockup/README.md) — Interactive HTML reference mockups (`session-sidebar-mockup.html`, `rex-init-lua-mockup.html`, `herdr-mod-mockup.html`) and 16-flow Puppeteer regression suite.
- [`docs/screenshots/`](docs/screenshots/) — Representative screenshots for Herdr Desktop, Rex, and Tern.
- [`spec/`](spec/) — Build specification ([`SPEC.md`](spec/SPEC.md)) and upstream Tern SDK capability proposals ([`wave2-stencil-issues.md`](spec/wave2-stencil-issues.md)).
- [`tests/`](tests/) — Automated unit, snapshot, and integration suites for Herdr (`tests/herdr/`), Rex (`tests/rex/`), and Tern (`tests/run.luau`, `tests/golden/`).
- [`scripts/`](scripts/) — Path-scoped check runner (`check.sh`), per-app verification scripts (`check_herdr.sh`, `check_rex.sh`, `typecheck.sh`, `e2e_tern.sh`, `test_mockup.sh`), and Herdr installer (`install_herdr.sh`).

---

## Validation

`./scripts/check.sh` inspects changed paths in Git and runs only the suites affected by your edits (falling back to all suites on a clean tree):

```sh
# Auto-scoped by changed paths
./scripts/check.sh

# Run one surface explicitly
./scripts/check.sh --herdr
./scripts/check.sh --rex
./scripts/check.sh --tern
./scripts/check.sh --mockup

# Run every suite
./scripts/check.sh --all
```

Each implementation README documents its standalone checks in detail: [`herdr/README.md`](herdr/README.md), [`rex/README.md`](rex/README.md), and [`tern/README.md`](tern/README.md).

---

## License

MIT — see [`LICENSE`](LICENSE).
