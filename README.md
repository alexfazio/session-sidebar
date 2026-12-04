# Session Sidebar

**Session Sidebar** is a desktop-only terminal sidebar design and plugin monorepo starting with a window-half-only Luau plugin for [Tern](https://tern.sh) (`id = "session-sidebar"`).

## Quick start (Tern)

1. Install the Tern plugin locally (covers local and all attached remote hosts):

   ```sh
   tern plugin install github.com/alexfazio/session-sidebar/tern
   ```

2. Place the sidebar card in Tern's widget bar by opening the command palette and running **`Session Sidebar: Setup widget`** (which opens Tern's native widget editor and places `session-sidebar/sidebar`).

## Repository structure

- `spec/SPEC.md` — Build specification (`DEV-1532`).
- `mockup/` — Archived interactive HTML reference mockup and its 16-flow Puppeteer regression suite.
- `tern/` — Window-half-only Tern Luau plugin (`plugin.toml`, `window.luau`, and pure `--!strict` core modules under `tern/lib/`).
- `tests/` — Seam 2 black-box Luau tests (`lune run tests/run.luau`) exercising the pure core without a GUI window.
- `scripts/` — Automated validation scripts (`typecheck.sh`, `e2e_tern.sh`, `test_mockup.sh`, `check.sh`).
- `rex/`, `herdr/` — Reserved placeholders for deferred Rex and Herdr implementations.

## Validation

Run all checks (strict `luau-lsp` typecheck against `tern.d.luau`, Seam 2 Lune black-box tests, isolated Seam 1 Tern E2E, and the 16-flow mockup suite):

```sh
./scripts/check.sh
```

Individual suites:

- `./scripts/typecheck.sh` — Regenerates `tern.d.luau` into a temporary directory via `tern plugin types` and runs `luau-lsp analyze` under `--!strict`.
- `lune run tests/run.luau` — Runs Seam 2 black-box tests against `SessionSidebarCore` and `PersistedStateV1`.
- `./scripts/e2e_tern.sh` — Runs an isolated Tern instance (`TERN_CONFIG_DIR`, `TERN_DAEMON_SOCKET`, and `STENCIL_LOG_DIR` in `/tmp`) without touching live Tern configuration.
- `./scripts/test_mockup.sh` — Runs all 16 Puppeteer flows against `mockup/session-sidebar-mockup.html`.

## License

MIT — see [`LICENSE`](LICENSE).
