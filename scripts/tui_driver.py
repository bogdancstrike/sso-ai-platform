#!/usr/bin/env python3
"""Drive the opencode TUI in a pseudo-terminal (no tmux needed) for automated tests.

Usage: tui_driver.py <workdir> <step> [<step> ...]
  step = "type:<text>" | "key:enter|esc|tab|left|right|up|down" | "wait:<seconds>" | "expect:<regex>[@timeout]"
         | "mark:" (remember screen position) | "absent:<regex>" (must not appear since last mark)
Screen text is ANSI-stripped. Exit code 1 if an expect step times out.
"""
import os, pty, re, select, signal, struct, sys, time, fcntl, termios

ANSI = re.compile(rb"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b[()][0-9A-B]|\x1b[=>78]")
workdir, steps = sys.argv[1], sys.argv[2:]
pid, fd = pty.fork()
if pid == 0:
    os.chdir(workdir)
    os.environ.update(TERM="xterm-256color", COLUMNS="160", LINES="45")
    os.execvp("opencode", ["opencode"])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
buf = b""

def pump(t):
    global buf
    end = time.time() + t
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.1)
        if r:
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                return
            buf += chunk
            # answer terminal capability queries so the TUI does not stall
            if b"\x1b[6n" in chunk:
                os.write(fd, b"\x1b[1;1R")

def text():
    return re.sub(r"[ \t]+", " ", ANSI.sub(b"", buf).decode("utf-8", "ignore"))

def seen(pat):
    # The TUI redraws only changed cells, so after stripping escape codes a phrase can lose its spaces
    # ("See you" -> "Seeyou"); also match with all whitespace removed.
    return bool(re.search(pat, text()) or re.search(pat.replace(" ", ""), re.sub(r"\s+", "", text())))
pump(6)
rc = 0
for s in steps:
    kind, _, arg = s.partition(":")
    if kind == "type":
        for ch in arg:
            os.write(fd, ch.encode()); pump(0.05)
    elif kind == "key":
        os.write(fd, {"enter": b"\r", "esc": b"\x1b", "tab": b"\t", "left": b"\x1b[D", "right": b"\x1b[C",
                      "up": b"\x1b[A", "down": b"\x1b[B"}[arg]); pump(0.3)
    elif kind == "wait":
        pump(float(arg))
    elif kind == "mark":
        mark = len(text())  # later "absent" checks only look at output after this point
    elif kind == "absent":
        pump(1)
        found = re.search(arg, text()[globals().get("mark", 0):])
        print(f"[{'FAIL' if found else 'PASS'}] absent /{arg}/")
        if found:
            rc = 1
            break
    elif kind == "expect":
        pat, _, to = arg.partition("@")
        start = len(text())
        deadline = time.time() + float(to or 30)
        while time.time() < deadline and not seen(pat):
            pump(0.5)
        ok = seen(pat)
        print(f"[{'PASS' if ok else 'FAIL'}] expect /{pat}/")
        if not ok:
            rc = 1
            print(text()[-3000:])
            break
os.kill(pid, signal.SIGTERM)
sys.exit(rc)
