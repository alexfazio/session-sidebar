# Interactive HTML Reference Mockup

This directory archives the finalized interactive HTML reference design and its 16-flow Puppeteer regression suite for Session Sidebar.

## Files

- `session-sidebar-mockup.html`: Standalone interactive HTML reference prototype (includes canned conversation-pane simulation scaffolding).
- `rex-init-lua-mockup.html`: Standalone interactive HTML end-product mockup showing native Rex for Mac UI driven by `rex/session_sidebar` (`init.lua`) with zero extra TUI panes.
- `herdr-mod-mockup.html`: Standalone interactive HTML end-product mockup showing native Herdr Desktop UI (`1:1` Herdr Spaces, visible `sheet-tabs`, `gpui-kit` visual tokens) driven by `herdr/mods/session-sidebar`.
- `interaction-test-flows.js`: The 16 interaction test flows (`initial`, `navPin`, `agent`, `filters`, `search`, `keysMenu`, `drag`, `views`, `chrome`, `resize`, `rename`, `activity`, `sort`, `icons`, `grouping`, `pinOnce`).
- `test_flows.js`: Headless Chrome Puppeteer runner executing all 16 flows.

## Running the 16-flow suite

```sh
./scripts/test_mockup.sh
```

Set `CHROME_PATH` (path to Chrome/Chromium) and `NODE_PATH` (directory containing `puppeteer-core` or `puppeteer`) if not installed on the default paths.
