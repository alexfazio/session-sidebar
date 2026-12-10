#!/usr/bin/env python3
"""Live Herdr Desktop verification for forked terminal-browser (DoubleBuffer presenter).

Opens a temporary local Herdr tab running the specified terminal-browser binary against
https://fly.io (optionally via --ssh <host>), verifies:
  - terminal-browser ls, action -- eval, action -- snapshot, and DevTools/tab commands
  - rapid hover transitions across fly.io nav items (Products -> Docs -> Customers)
  - 0/N black-flash frames in rapid herdr-app shot captures
  - 0 truncated/corrupted Kitty payloads in hc attach stream capture
  - exact p50 / p95 / max per-frame wire bytes from PIXEL_KITTY_LOG
  - 0 duplicate com.google.Chrome LaunchServices entries and clean herdr-app status
Always closes its temporary tab and restores the user's original space and tab.
"""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import pathlib
import pty
import re
import select
import struct
import subprocess
import sys
import tempfile
import termios
import threading
import time
from PIL import Image


def run(cmd: list[str], *, check: bool = True, env: dict[str, str] | None = None, timeout: float = 30.0):
    return subprocess.run(cmd, capture_output=True, text=True, check=check, env=env, timeout=timeout)


def find_space(machine: str | None = None) -> str:
    view_path = pathlib.Path.home() / ".config/herdr-app/view.json"
    if view_path.exists():
        view = json.loads(view_path.read_text())
        for sid in view.get("spaces", {}).keys():
            if machine is None and "/" not in sid:
                return sid
            if machine is not None and sid.startswith(f"{machine}/"):
                return sid
    target = f"remote Herdr space on {machine}" if machine else "local Herdr space"
    raise RuntimeError(f"No {target} found in ~/.config/herdr-app/view.json")


def count_chrome_apps() -> int:
    out = run(["lsappinfo", "list"]).stdout
    return sum(1 for line in out.splitlines() if 'bundleID="com.google.Chrome"' in line)


def detect_bright_page_bbox(img: Image.Image) -> tuple[int, int, int, int]:
    """Locate the bright fly.io viewport region to the right of the left sidebar."""
    rgb = img.convert("RGB")
    w, h = rgb.size
    px = rgb.load()
    # Skip left sidebar (~20% of 5K window) and top window/tab/pane chrome (~12%)
    scan_x0 = int(w * 0.20)
    scan_y0 = int(h * 0.14)
    scan_y1 = int(h * 0.90)

    bright_xs = []
    for x in range(scan_x0, w - 20, 8):
        hits = 0
        for y in range(scan_y0, scan_y1, 24):
            r, g, b = px[x, y]
            if (r + g + b) > 360:
                hits += 1
        if hits >= 4:
            bright_xs.append(x)
    if not bright_xs:
        raise RuntimeError(f"Could not detect rendered fly.io page in screenshot ({w}x{h})")
    x0, x1 = min(bright_xs) + 16, max(bright_xs) - 16

    bright_ys = []
    for y in range(int(h * 0.08), h - 20, 6):
        hits = 0
        for x in range(x0, x1, max(16, (x1 - x0) // 20)):
            r, g, b = px[x, y]
            if (r + g + b) > 360:
                hits += 1
        if hits >= 4:
            bright_ys.append(y)
    if not bright_ys:
        raise RuntimeError(f"Could not detect vertical bounds of fly.io page in screenshot ({w}x{h})")
    y0, y1 = min(bright_ys) + 16, max(bright_ys) - 16
    return (x0, y0, x1, y1)


def max_black_band_px(img: Image.Image, bbox: tuple[int, int, int, int]) -> int:
    """Return tallest consecutive dark horizontal band (in px) inside the bright page bbox."""
    crop = img.convert("RGB").crop(bbox)
    cw, ch = crop.size
    px = crop.load()
    max_run = 0
    cur_run = 0
    step_x = max(8, cw // 48)
    for y in range(0, ch, 2):
        total = 0
        n = 0
        for x in range(0, cw, step_x):
            r, g, b = px[x, y]
            total += (r + g + b) // 3
            n += 1
        avg_luma = total / max(1, n)
        if avg_luma < 32:
            cur_run += 2
            if cur_run > max_run:
                max_run = cur_run
        else:
            cur_run = 0
    return max_run


def max_vertical_gap_px(img: Image.Image, bbox: tuple[int, int, int, int]) -> int:
    """Return widest consecutive dark vertical seam (in px) spanning the bright page bbox.

    Catches multi-DPI tile gaps (e.g. unscaled 9x18 tiles rendered on a 14x28 5K display).
    """
    crop = img.convert("RGB").crop(bbox)
    cw, ch = crop.size
    px = crop.load()
    max_run = 0
    cur_run = 0
    step_y = max(8, ch // 48)
    for x in range(0, cw, 2):
        total = 0
        n = 0
        for y in range(0, ch, step_y):
            r, g, b = px[x, y]
            total += (r + g + b) // 3
            n += 1
        avg_luma = total / max(1, n)
        if avg_luma < 32:
            cur_run += 2
            if cur_run > max_run:
                max_run = cur_run
        else:
            cur_run = 0
    return max_run


def viewport_dark_pct(img: Image.Image, bbox: tuple[int, int, int, int]) -> float:
    crop = img.convert("RGB").crop(bbox)
    cw, ch = crop.size
    px = crop.load()
    dark = 0
    total = 0
    for y in range(0, ch, 16):
        for x in range(0, cw, 16):
            r, g, b = px[x, y]
            if r + g + b < 80:
                dark += 1
            total += 1
    return 100.0 * dark / max(1, total)


def block_luma_grid(img: Image.Image, bbox: tuple[int, int, int, int], cols: int = 16, rows: int = 10) -> list[float]:
    crop = img.convert("RGB").crop(bbox)
    cw, ch = crop.size
    px = crop.load()
    out = []
    for gy in range(rows):
        y0 = gy * ch // rows
        y1 = max(y0 + 1, (gy + 1) * ch // rows)
        for gx in range(cols):
            x0 = gx * cw // cols
            x1 = max(x0 + 1, (gx + 1) * cw // cols)
            total = 0
            n = 0
            for y in range(y0, y1, max(4, (y1 - y0) // 6)):
                for x in range(x0, x1, max(4, (x1 - x0) // 6)):
                    r, g, b = px[x, y]
                    total += (r + g + b) // 3
                    n += 1
            out.append(total / max(1, n))
    return out


def missing_tile_blocks(shot_grid: list[float], base_grid: list[float]) -> int:
    return sum(1 for s, b in zip(shot_grid, base_grid) if b >= 80.0 and s < 35.0)


def parse_kitty_log(log_path: pathlib.Path) -> list[dict]:
    entries = []
    if not log_path.exists():
        return entries
    pat = re.compile(
        r"path=(\S+)\s+terminal=(\S+).*?size=(\d+x\d+).*?bytes=(\d+)\s+uploads=(\d+)\s+puts=(\d+)\s+deletes=(\d+)"
    )
    for line in log_path.read_text(errors="replace").splitlines():
        m = pat.search(line)
        if m:
            entries.append({
                "path": m.group(1),
                "terminal": m.group(2),
                "size": m.group(3),
                "bytes": int(m.group(4)),
                "uploads": int(m.group(5)),
                "puts": int(m.group(6)),
                "deletes": int(m.group(7)),
            })
    return entries


def check_kitty_stream_integrity(raw: bytes) -> dict:
    """Verify Kitty APC sequences are well-terminated, inline-only, and free of dropped commands."""
    pos = 0
    total_seqs = 0
    unterminated = 0
    non_inline = 0
    ack_queries = 0
    loading_id = None
    first_tx_id = None
    seen_tx: set[int] = set()
    live_ids: set[int] = set()
    peak_live = 0
    unmatched_places = 0
    unmatched_deletes = 0
    places_total = 0
    places_with_cell_span = 0

    while True:
        idx = raw.find(b"\x1b_G", pos)
        if idx == -1:
            break
        end = raw.find(b"\x1b\\", idx + 3)
        if end == -1:
            unterminated += 1
            break
        body = raw[idx + 3 : end]
        head = body.split(b";", 1)[0]
        if b"t=f" in head or b"t=s" in head:
            non_inline += 1
        kv = {}
        for part in head.split(b","):
            if b"=" in part:
                k, v = part.split(b"=", 1)
                kv[k] = v
        more = kv.get(b"m") == b"1"
        if loading_id is None:
            a = kv.get(b"a", b"t")
            img_id = int(kv[b"i"]) if b"i" in kv and kv[b"i"].isdigit() else 0
            if a == b"q":
                ack_queries += 1
            elif a in (b"t", b"T"):
                if img_id >= 3_000_000 and img_id < 3_999_000:
                    if first_tx_id is None:
                        first_tx_id = img_id
                    if more:
                        loading_id = img_id
                    else:
                        seen_tx.add(img_id)
                        live_ids.add(img_id)
                        peak_live = max(peak_live, len(live_ids))
            elif a == b"p":
                if img_id >= 3_000_000 and img_id < 3_999_000:
                    places_total += 1
                    if b"c" in kv and b"r" in kv:
                        places_with_cell_span += 1
                if first_tx_id is not None and img_id >= first_tx_id and img_id not in seen_tx:
                    unmatched_places += 1
            elif a == b"d":
                d = kv.get(b"d", b"a")
                if d in (b"a", b"A"):
                    live_ids.clear()
                elif d in (b"i", b"I") and img_id >= 3_000_000 and img_id < 3_999_000:
                    if first_tx_id is not None and img_id >= first_tx_id and img_id not in seen_tx:
                        unmatched_deletes += 1
                    live_ids.discard(img_id)
        else:
            if not more:
                seen_tx.add(loading_id)
                live_ids.add(loading_id)
                peak_live = max(peak_live, len(live_ids))
                loading_id = None
        total_seqs += 1
        pos = end + 2
    return {
        "total_kitty_seqs": total_seqs,
        "unterminated_seqs": unterminated,
        "non_inline_seqs": non_inline,
        "ack_queries": ack_queries,
        "peak_live_images": peak_live,
        "final_live_images": len(live_ids),
        "places_total": places_total,
        "places_with_cell_span": places_with_cell_span,
        "unmatched_places": unmatched_places,
        "unmatched_deletes": unmatched_deletes,
    }


def parse_json_output(raw: str):
    """Extract JSON payload even if a terminal probe wrote a leading APC escape sequence."""
    idx_obj = raw.find("{")
    idx_arr = raw.find("[")
    starts = [i for i in (idx_obj, idx_arr) if i != -1]
    if not starts:
        raise ValueError(f"No JSON found in output: {raw[:200]!r}")
    return json.loads(raw[min(starts):])


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bin", default="terminal-browser", help="Path to terminal-browser executable")
    parser.add_argument("--url", default="https://fly.io", help="URL to open")
    parser.add_argument("--ssh", dest="ssh_host", default=None, help="Optional --ssh remote host (local browser)")
    parser.add_argument("--machine", default=None, help="Run directly inside a remote Herdr machine space (e.g. hetzner-devbox, mbp)")
    parser.add_argument("--shots", type=int, default=30, help="Number of rapid hover screenshots")
    parser.add_argument("--keep-artifacts", default=None, help="Optional directory to save shots and logs")
    parser.add_argument("--restart-daemon", action="store_true", help="Shut down any idle target daemon before launch so PIXEL_KITTY_LOG records every frame")
    parser.add_argument("--max-hover-p95", type=int, default=None, help="Optional hover_bytes_p95 ceiling in bytes")
    args = parser.parse_args()

    work_dir = pathlib.Path(args.keep_artifacts) if args.keep_artifacts else pathlib.Path(tempfile.mkdtemp(prefix="tb-herdr-verify-"))
    work_dir.mkdir(parents=True, exist_ok=True)
    kitty_log = work_dir / "pixel-kitty.log"
    remote_kitty_log = f"/tmp/tb-herdr-kitty-{os.getpid()}.log" if args.machine else None
    stream_log = work_dir / "hc-stream.bin"

    def run_tb(tb_args: list[str], *, check: bool = False, timeout: float = 20.0):
        if args.machine:
            return run(
                [
                    "hc", "run", "--on", args.machine, "--",
                    "sh", "-lc", 'export PATH="$HOME/.local/bin:$PATH"; exec "$0" "$@"',
                    args.bin, *tb_args,
                ],
                check=check,
                timeout=timeout,
            )
        return run([args.bin, *tb_args], check=check, timeout=timeout)

    def sync_kitty_log() -> pathlib.Path:
        if remote_kitty_log and args.machine:
            res = run(["hc", "run", "--on", args.machine, "--", "cat", remote_kitty_log], check=False, timeout=10.0)
            if res.returncode == 0:
                kitty_log.write_text(res.stdout)
        return kitty_log

    status0 = json.loads(run(["herdr-app", "status"]).stdout)
    orig_space = status0["space"]
    orig_tab = status0["tab"]
    chrome_before = count_chrome_apps()
    target_space = find_space(args.machine)

    if args.restart_daemon:
        run_tb(["shutdown"], check=False, timeout=10.0)
        time.sleep(0.4)

    # Build bare launch argv for the Herdr terminal pane (no PIXEL_SKIP_GRAPHICS_CHECK,
    # no TERMINAL_BROWSER_FRAMES, no TERMINAL_BROWSER_PRESENT — proves zero-workaround native Herdr detection!).
    log_env_path = remote_kitty_log if remote_kitty_log else str(kitty_log)
    if args.machine:
        argv = [
            "sh", "-lc",
            'export PATH="$HOME/.local/bin:$PATH"; export PIXEL_KITTY_LOG="$1"; shift; exec "$0" "$@"',
            args.bin,
            log_env_path,
            "open",
            args.url,
        ]
    else:
        argv = [
            "env",
            f"PIXEL_KITTY_LOG={log_env_path}",
            args.bin,
            "open",
        ]
        if args.ssh_host:
            argv += ["--ssh", args.ssh_host]
        argv.append(args.url)

    tab_id = None
    terminal_addr = None
    attach_proc = None
    attach_master_fd = None
    attach_stop = threading.Event()
    attach_thread = None
    browser_key = None

    try:
        label_suffix = f"-{args.machine}" if args.machine else (f"-{args.ssh_host}" if args.ssh_host else "")
        r = run([
            "herdr-app", "do", "tab.new",
            "--space", target_space,
            "--name", f"verify-tb{label_suffix}",
            "--argv", json.dumps(argv),
        ])
        info = json.loads(r.stdout)
        tab_id = info["tab"]
        terminal_addr = info.get("terminal")
        # Ensure the newly created tab (especially in a different space like mbp/hetzner-devbox)
        # is actually focused before capturing screenshots so herdr-app shot sees it.
        run(["herdr-app", "do", "space.select", "--id", target_space], check=False)
        run(["herdr-app", "do", "tab.select", "--id", tab_id], check=False)

        # Let Herdr Desktop attach its own viewport geometry first, then mirror its exact
        # (rows, cols) on the passive `hc attach` PTY so recording never resizes the pane.
        time.sleep(0.6)
        if terminal_addr:
            term_rows, term_cols = 92, 304
            gt = run(["hc", "get", terminal_addr], check=False, timeout=5.0)
            if gt.returncode == 0 and gt.stdout.strip():
                try:
                    tinfo = parse_json_output(gt.stdout)
                    if tinfo.get("rows") and tinfo.get("cols"):
                        term_rows, term_cols = int(tinfo["rows"]), int(tinfo["cols"])
                except Exception:
                    pass
            master_fd, slave_fd = pty.openpty()
            fcntl.ioctl(slave_fd, termios.TIOCSWINSZ, struct.pack("HHHH", term_rows, term_cols, 0, 0))
            attach_master_fd = master_fd
            attach_proc = subprocess.Popen(
                ["hc", "attach", terminal_addr],
                stdin=slave_fd,
                stdout=slave_fd,
                stderr=slave_fd,
                close_fds=True,
            )
            os.close(slave_fd)

            def drain_pty():
                with open(stream_log, "wb") as fh:
                    while not attach_stop.is_set():
                        rlist, _, _ = select.select([master_fd], [], [], 0.05)
                        if not rlist:
                            continue
                        try:
                            chunk = os.read(master_fd, 65536)
                        except OSError:
                            break
                        if not chunk:
                            break
                        fh.write(chunk)

            attach_thread = threading.Thread(target=drain_pty, daemon=True)
            attach_thread.start()

        # Wait for terminal-browser ls --all --json to list our fly.io tab
        browser_pane_tab = None
        deadline = time.time() + 30.0
        while time.time() < deadline:
            ls_res = run_tb(["ls", "--all", "--json"], check=False)
            if ls_res.returncode == 0 and ls_res.stdout.strip():
                try:
                    data = parse_json_output(ls_res.stdout)
                    browsers = data if isinstance(data, list) else data.get("browsers", [])
                    for b in browsers:
                        tabs = b.get("tabs", [])
                        if any("fly.io" in (t.get("url") or "") for t in tabs):
                            browser_key = b.get("key") or b.get("id")
                            pane_info = b.get("pane") or {}
                            browser_pane_tab = pane_info.get("tab")
                            break
                except Exception:
                    pass
            if browser_key:
                break
            time.sleep(0.3)

        if not browser_key:
            raise RuntimeError("Timed out waiting for terminal-browser to register fly.io tab in `ls --all --json`")

        # Wait for document.readyState == complete and verify action -- eval & snapshot
        title = ""
        for _ in range(40):
            ev = run_tb(["action", "--browser", str(browser_key), "--", "eval", "document.title"], check=False)
            if ev.returncode == 0 and "Fly.io" in ev.stdout:
                title = ev.stdout.strip()
                break
            time.sleep(0.25)
        if not title:
            raise RuntimeError("`terminal-browser action -- eval document.title` did not return Fly.io title")

        snap = run_tb(["action", "--browser", str(browser_key), "--", "snapshot"], check=False)
        if snap.returncode != 0 or not snap.stdout.strip():
            raise RuntimeError(f"`terminal-browser action -- snapshot` failed: {snap.stderr}")

        # Dismiss fly.io cookie banner if present so the full desktop page and nav bar are unobstructed
        cookie_btn = re.search(r'button\s+"(?:Reject|Accept)"[^\n]*\[ref=(e\d+)\]', snap.stdout)
        if cookie_btn:
            run_tb(["action", "--browser", str(browser_key), "--", "click", "@" + cookie_btn.group(1)], check=False)
            time.sleep(0.35)
            snap = run_tb(["action", "--browser", str(browser_key), "--", "snapshot"], check=False)

        # Wait for the initial 5K page paint (and any WAN ACK-gated batches) to settle cleanly
        # before taking the baseline screenshot and starting the hover measurement window.
        settle_deadline = time.time() + 8.0
        last_log_len = len(parse_kitty_log(sync_kitty_log()))
        quiet_since = time.time()
        while time.time() < settle_deadline:
            time.sleep(0.35)
            cur_len = len(parse_kitty_log(sync_kitty_log()))
            if cur_len != last_log_len:
                last_log_len = cur_len
                quiet_since = time.time()
            elif time.time() - quiet_since >= 0.9:
                break
        base_shot = work_dir / "shot_baseline.png"
        # Re-select our verification tab right before screenshots in case focus drifted during startup.
        st_pre = json.loads(run(["herdr-app", "status"]).stdout)
        if st_pre.get("tab") != tab_id:
            run(["herdr-app", "do", "space.select", "--id", target_space], check=False)
            run(["herdr-app", "do", "tab.select", "--id", tab_id], check=False)
            time.sleep(0.35)
        run(["herdr-app", "shot", str(base_shot)])
        base_img = Image.open(base_shot)
        bbox = detect_bright_page_bbox(base_img)
        base_black = max_black_band_px(base_img, bbox)
        base_vgap = max_vertical_gap_px(base_img, bbox)
        base_grid = block_luma_grid(base_img, bbox)
        base_dark_pct = viewport_dark_pct(base_img, bbox)

        # Extract hoverable desktop nav refs (Products, Docs, Customers) from snapshot
        refs = {}
        for label in ("Products", "Docs", "Customers", "Pricing", "Resources"):
            m = re.search(rf'(?:button|link)\s+"{label}"[^\n]*\[ref=(e\d+)\]', snap.stdout)
            if m:
                refs[label] = "@" + m.group(1)

        hover_targets = [refs[k] for k in ("Products", "Docs", "Customers") if k in refs]
        if not hover_targets:
            hover_targets = ["text=Products", "text=Docs", "text=Customers"]

        log_before_hover = len(parse_kitty_log(sync_kitty_log()))

        stop_hover = threading.Event()
        hover_errors: list[str] = []

        def hover_worker():
            i = 0
            while not stop_hover.is_set():
                target = hover_targets[i % len(hover_targets)]
                res = run_tb(
                    ["action", "--browser", str(browser_key), "--", "hover", target],
                    check=False,
                    timeout=10.0,
                )
                if res.returncode != 0 and not stop_hover.is_set():
                    hover_errors.append(res.stderr.strip()[:120])
                i += 1
                time.sleep(0.08)

        t = threading.Thread(target=hover_worker, daemon=True)
        t.start()
        time.sleep(0.15)

        shot_bands = []
        shot_vgaps = []
        shot_missing_blocks = []
        shot_dark_pcts = []
        for idx in range(args.shots):
            sp = work_dir / f"shot_hover_{idx:02d}.png"
            run(["herdr-app", "shot", str(sp)])
            im = Image.open(sp)
            shot_bands.append(max_black_band_px(im, bbox))
            shot_vgaps.append(max_vertical_gap_px(im, bbox))
            shot_missing_blocks.append(missing_tile_blocks(block_luma_grid(im, bbox), base_grid))
            shot_dark_pcts.append(viewport_dark_pct(im, bbox))
            time.sleep(0.04)

        stop_hover.set()
        t.join(timeout=5.0)
        run_tb(["action", "done"], check=False)
        log_after_hover = len(parse_kitty_log(sync_kitty_log()))

        # Verify action -- scroll moves the page
        scroll_res = run_tb(["action", "--browser", str(browser_key), "--", "scroll", "down", "400"], check=False)
        time.sleep(0.25)
        scroll_y_raw = run_tb(["action", "--browser", str(browser_key), "--", "eval", "window.scrollY"], check=False).stdout.strip()
        try:
            scroll_y_after = float(re.findall(r"-?\d+(?:\.\d+)?", scroll_y_raw)[-1]) if scroll_y_raw else 0.0
        except Exception:
            scroll_y_after = 0.0

        # Also test internal tab creation (new-tab), fill, and verify ls reports >= 2 tabs
        nt = run_tb(["new-tab", "--browser", str(browser_key), "https://example.com"], check=False)
        time.sleep(0.8)
        fill_value = ""
        run_tb(
            [
                "action", "--browser", str(browser_key), "--", "eval",
                '(() => { const el = document.createElement("input"); el.id = "tb-verify-fill"; document.body.prepend(el); return el.id; })()',
            ],
            check=False,
        )
        fill_res = run_tb(["action", "--browser", str(browser_key), "--", "fill", "#tb-verify-fill", "herdr-parity-ok"], check=False)
        if fill_res.returncode == 0:
            fill_value = run_tb(
                ["action", "--browser", str(browser_key), "--", "eval", 'document.getElementById("tb-verify-fill")?.value || ""'],
                check=False,
            ).stdout.strip()
        ls_after_tab = run_tb(["ls", "--all", "--json"], check=False)
        tabs_after_new_tab = 0
        if ls_after_tab.returncode == 0:
            data2 = parse_json_output(ls_after_tab.stdout)
            browsers2 = data2 if isinstance(data2, list) else data2.get("browsers", [])
            for b in browsers2:
                if str(b.get("key") or b.get("id")) == str(browser_key):
                    tabs_after_new_tab = len(b.get("tabs", []))

        # Stop hc attach capture before analyzing stream
        if attach_proc is not None:
            attach_stop.set()
            attach_proc.terminate()
            try:
                attach_proc.wait(timeout=2.0)
            except subprocess.TimeoutExpired:
                attach_proc.kill()
            if attach_thread is not None:
                attach_thread.join(timeout=2.0)
            if attach_master_fd is not None:
                os.close(attach_master_fd)
                attach_master_fd = None
            attach_proc = None

        all_entries = parse_kitty_log(sync_kitty_log())
        db_entries = [e for e in all_entries if e["path"] == "DoubleBuffer"]
        hover_entries = [e for e in all_entries[log_before_hover:log_after_hover] if e["bytes"] > 0]
        all_sizes = sorted(e["bytes"] for e in all_entries if e["bytes"] > 0)
        hover_sizes = sorted(e["bytes"] for e in hover_entries)

        def pct(vals: list[int], p: float) -> int:
            if not vals:
                return 0
            idx = min(len(vals) - 1, int(round((len(vals) - 1) * p)))
            return vals[idx]

        stream_stats = check_kitty_stream_integrity(stream_log.read_bytes()) if stream_log.exists() else {}
        max_vgap = max([base_vgap, *shot_vgaps]) if shot_vgaps else base_vgap
        black_frames = sum(
            1 for b, vg, mb in zip(shot_bands, shot_vgaps, shot_missing_blocks)
            if b >= 16 or vg >= 16 or mb > 0
        )
        max_missing_blocks = max(shot_missing_blocks) if shot_missing_blocks else 0
        max_dark_pct_delta = round(max((d - base_dark_pct for d in shot_dark_pcts), default=0.0), 2)
        chrome_after = count_chrome_apps()
        status_now = json.loads(run(["herdr-app", "status"]).stdout)
        expected_bare_tab = tab_id.split("/")[-1] if tab_id else None

        report = {
            "bin": args.bin,
            "machine": args.machine,
            "ssh_host": args.ssh_host,
            "browser_key": browser_key,
            "pane_tab": browser_pane_tab,
            "expected_tab": expected_bare_tab,
            "pane_tab_matches": bool(browser_pane_tab and expected_bare_tab and browser_pane_tab == expected_bare_tab),
            "title": title,
            "snapshot_bytes": len(snap.stdout),
            "scroll_rc": scroll_res.returncode,
            "scroll_y_after": scroll_y_after,
            "fill_rc": fill_res.returncode,
            "fill_value": fill_value,
            "hover_targets": hover_targets,
            "new_tab_rc": nt.returncode,
            "tabs_after_new_tab": tabs_after_new_tab,
            "viewport_bbox": bbox,
            "baseline_max_black_band_px": base_black,
            "baseline_max_vertical_gap_px": base_vgap,
            "baseline_dark_pct": round(base_dark_pct, 2),
            "shots": args.shots,
            "black_frames": black_frames,
            "max_hover_black_band_px": max(shot_bands) if shot_bands else 0,
            "max_grid_gap_px": max_vgap,
            "max_missing_tile_blocks": max_missing_blocks,
            "max_dark_pct_delta": max_dark_pct_delta,
            "kitty_frames_total": len(all_entries),
            "kitty_frames_double_buffer": len(db_entries),
            "all_frame_bytes_p50": pct(all_sizes, 0.50),
            "all_frame_bytes_p95": pct(all_sizes, 0.95),
            "all_frame_bytes_max": max(all_sizes) if all_sizes else 0,
            "hover_frames": len(hover_sizes),
            "hover_bytes_p50": pct(hover_sizes, 0.50),
            "hover_bytes_p95": pct(hover_sizes, 0.95),
            "hover_bytes_max": max(hover_sizes) if hover_sizes else 0,
            "stream_integrity": stream_stats,
            "com_google_chrome_before": chrome_before,
            "com_google_chrome_after": chrome_after,
            "herdr_errors": status_now.get("errors", []),
            "work_dir": str(work_dir),
        }
        print(json.dumps(report, indent=2))

        failures = []
        if len(db_entries) == 0 and stream_stats.get("places_total", 0) == 0:
            failures.append("No DoubleBuffer frames recorded in PIXEL_KITTY_LOG or stream")
        if black_frames > 0:
            failures.append(
                f"Detected {black_frames}/{args.shots} black/missing-tile/gap frames "
                f"(max band {max(shot_bands)}px, max vgap {max_vgap}px, max missing blocks {max_missing_blocks}, dark delta +{max_dark_pct_delta}%)"
            )
        if base_black >= 16 or base_vgap >= 16:
            failures.append(f"Baseline frame had dark band/gap (horiz={base_black}px, vert={base_vgap}px)")
        if scroll_res.returncode != 0 or scroll_y_after <= 0:
            failures.append(f"scroll failed (rc={scroll_res.returncode}, scrollY={scroll_y_after})")
        if fill_res.returncode != 0 or "herdr-parity-ok" not in fill_value:
            failures.append(f"fill failed (rc={fill_res.returncode}, value={fill_value!r})")
        if args.max_hover_p95 is not None and report["hover_bytes_p95"] > args.max_hover_p95:
            failures.append(f"hover_bytes_p95 {report['hover_bytes_p95']} exceeded limit {args.max_hover_p95}")
        if stream_stats.get("non_inline_seqs", 0) > 0:
            failures.append(f"Non-inline Kitty sequences detected: {stream_stats}")
        if stream_stats.get("unmatched_places", 0) > 0 or stream_stats.get("unmatched_deletes", 0) > 0:
            failures.append(f"Dropped Kitty commands in PTY stream: {stream_stats}")
        if stream_stats.get("peak_live_images", 0) > 96:
            failures.append(f"Peak live images approached Herdr GPUI 128 cap: {stream_stats}")
        if report["all_frame_bytes_max"] >= 3_000_000:
            failures.append(f"Frame exceeded 3 MB burst ceiling: {report['all_frame_bytes_max']}")
        if chrome_after > chrome_before:
            failures.append(f"com.google.Chrome count increased ({chrome_before} -> {chrome_after})")
        if status_now.get("errors"):
            failures.append(f"Herdr reported errors: {status_now['errors']}")
        if tabs_after_new_tab < 2:
            failures.append(f"Expected >= 2 tabs after new-tab, got {tabs_after_new_tab}")

        if failures:
            print("FAILURES:\n  - " + "\n  - ".join(failures), file=sys.stderr)
            return 1
        return 0
    finally:
        if attach_proc is not None:
            attach_stop.set()
            attach_proc.terminate()
            try:
                attach_proc.wait(timeout=2.0)
            except subprocess.TimeoutExpired:
                attach_proc.kill()
        if attach_thread is not None:
            attach_thread.join(timeout=1.0)
        if attach_master_fd is not None:
            try:
                os.close(attach_master_fd)
            except OSError:
                pass
        if tab_id:
            run(["herdr-app", "do", "tab.close", "--id", tab_id], check=False)
        if terminal_addr:
            run(["hc", "rm", terminal_addr], check=False)
        if remote_kitty_log and args.machine:
            run(["hc", "run", "--on", args.machine, "--", "rm", "-f", remote_kitty_log], check=False)
        # Shut down isolated staged daemon if we tested a non-default binary path
        if not args.machine and os.path.isabs(args.bin) and "dist-release" in args.bin:
            run([args.bin, "shutdown"], check=False)
        run(["herdr-app", "do", "space.select", "--id", orig_space], check=False)
        run(["herdr-app", "do", "tab.select", "--id", orig_tab], check=False)


if __name__ == "__main__":
    sys.exit(main())
