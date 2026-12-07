#!/usr/bin/env python3
"""Drive the opencode TUI like tui_driver.py and save colour screenshots of it (docs/screenshots).

Usage: tui_screenshot.py <workdir> <step> [<step> ...]
  steps as in tui_driver.py ("type:<text>", "key:enter|esc|up|down|left|right|tab", "wait:<s>",
  "expect:<regex>[@timeout]") plus "shot:<path.png>" (screenshot of the current screen).

The pseudo-terminal output is fed into a terminal emulator (pyte, 24-bit colour), rendered as HTML in a
terminal-window frame and captured with Playwright (Chromium). Needs: pip install pyte playwright &&
python -m playwright install chromium. Size: TUI_COLS x TUI_ROWS (default 120 x 34).
"""
import html, os, pty, re, select, struct, sys, time, fcntl, termios

import pyte
from playwright.sync_api import sync_playwright

COLS, ROWS = int(os.environ.get("TUI_COLS", 120)), int(os.environ.get("TUI_ROWS", 34))
KEYS = {"enter": b"\r", "esc": b"\x1b", "up": b"\x1b[A", "down": b"\x1b[B", "right": b"\x1b[C",
        "left": b"\x1b[D", "tab": b"\t", "backspace": b"\x7f"}
BG, FG = "#0B0E14", "#C9D1E0"

workdir, steps = sys.argv[1], sys.argv[2:]
pid, fd = pty.fork()
if pid == 0:
    os.chdir(workdir)
    os.environ.update(TERM="xterm-256color", COLORTERM="truecolor", COLUMNS=str(COLS), LINES=str(ROWS))
    os.execvp("opencode", ["opencode"])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))

screen = pyte.Screen(COLS, ROWS)
stream = pyte.ByteStream(screen)


def pump(t):
    end = time.time() + t
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.05)
        if r:
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                return
            if b"\x1b[6n" in chunk:  # cursor position query
                os.write(fd, b"\x1b[1;1R")
            stream.feed(chunk)


def plain():
    return "\n".join(screen.display)


def colour(c, default):
    if c in ("default", None, ""):
        return default
    if re.fullmatch(r"[0-9a-fA-F]{6}", c):
        return "#" + c
    named = {"black": "#000000", "red": "#F87171", "green": "#34D399", "brown": "#FBBF24", "yellow": "#FBBF24",
             "blue": "#818CF8", "magenta": "#C084FC", "cyan": "#67E8F9", "white": "#E5E7EB"}
    return named.get(c, default)


def to_html():
    rows = []
    for y in range(ROWS):  # one fixed-height block per terminal row, so box lines and backgrounds join up
        line, run, style = [], "", None
        for x in range(COLS):
            ch = screen.buffer[y][x]
            fg, bg = colour(ch.fg, FG), colour(ch.bg, BG)
            if ch.reverse:
                fg, bg = bg, fg
            st = f"color:{fg};background:{bg};" + ("font-weight:700;" if ch.bold else "") + \
                 ("font-style:italic;" if ch.italics else "") + ("text-decoration:underline;" if ch.underscore else "")
            if st != style and run:
                line.append(f'<span style="{style}">{html.escape(run)}</span>'); run = ""
            style = st
            run += ch.data or " "
        line.append(f'<span style="{style}">{html.escape(run)}</span>')
        rows.append('<div class="r">' + "".join(line) + "</div>")
    body = "".join(rows)
    return f"""<!doctype html><meta charset="utf-8"><style>
body{{margin:0;background:#06080C;padding:28px;display:inline-block}}
.win{{border:1px solid #2A3145;border-radius:12px;overflow:hidden;box-shadow:0 18px 50px rgba(0,0,0,.55);display:inline-block}}
.bar{{background:#111620;height:34px;display:flex;align-items:center;padding:0 14px;gap:8px;border-bottom:1px solid #1C2230;position:relative}}
.d{{width:12px;height:12px;border-radius:50%}}
.t{{position:absolute;left:0;right:0;text-align:center;color:#7A8499;font:12px 'DejaVu Sans Mono',monospace}}
pre{{margin:0;padding:10px 12px;background:{BG};font:14px 'DejaVu Sans Mono','Noto Sans Mono',monospace;white-space:pre}}
.r{{height:17px;line-height:17px;overflow:hidden}} .r span{{display:inline-block;height:17px;vertical-align:top}}
</style><div class="win"><div class="bar"><span class="d" style="background:#F87171"></span><span class="d" style="background:#FBBF24"></span><span class="d" style="background:#34D399"></span><span class="t">opencode — ai-platform</span></div><pre>{body}</pre></div>"""


pump(6)
browser = None
with sync_playwright() as p:
    for step in steps:
        kind, _, arg = step.partition(":")
        if kind == "type":
            for ch in arg:
                os.write(fd, ch.encode()); pump(0.03)
            pump(0.5)
        elif kind == "key":
            os.write(fd, KEYS[arg]); pump(1.0)
        elif kind == "wait":
            pump(float(arg))
        elif kind == "expect":
            pat, _, tmo = arg.rpartition("@") if "@" in arg else (arg, "", "30")
            end = time.time() + float(tmo)
            while time.time() < end and not re.search(pat, plain()):
                pump(0.3)
            if not re.search(pat, plain()):
                print(f"[FAIL] expect /{pat}/\n{plain()}"); sys.exit(1)
            print(f"[PASS] expect /{pat}/")
        elif kind == "shot":
            pump(0.8)
            browser = browser or p.chromium.launch()
            page = browser.new_page(device_scale_factor=2)
            page.set_content(to_html())
            page.locator("body").screenshot(path=arg)
            page.close()
            print(f"[SHOT] {arg}")
    if browser:
        browser.close()
os.kill(pid, 9)
