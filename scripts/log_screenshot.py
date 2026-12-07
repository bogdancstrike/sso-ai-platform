#!/usr/bin/env python3
"""Render a test log (plain text) as a terminal-window PNG for the docs (same frame as tui_screenshot.py).

Usage: log_screenshot.py <log.txt> <out.png> [title]
Colours: [PASS] green, [FAIL] red, [SKIP] amber, "== ..." step headings cyan, "all ... passed" bold green.
Needs: pip install playwright && python -m playwright install chromium.
"""
import html, re, sys

from playwright.sync_api import sync_playwright

src, out = sys.argv[1], sys.argv[2]
title = sys.argv[3] if len(sys.argv) > 3 else "opencode — ai-platform"
ANSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")
lines = [ANSI.sub("", l.rstrip("\n")) for l in open(src, encoding="utf-8", errors="replace")]


def fmt(line: str) -> str:
    e = html.escape(line)
    if line.startswith("== ") or line.startswith("--- "):
        return f'<span style="color:#67E8F9;font-weight:700">{e}</span>'
    if re.match(r"^(all .*passed|.*checks passed)$", line.strip()):
        return f'<span style="color:#34D399;font-weight:700">{e}</span>'
    e = e.replace("[PASS]", '<span style="color:#34D399">[PASS]</span>')
    e = e.replace("[FAIL]", '<span style="color:#F87171;font-weight:700">[FAIL]</span>')
    e = e.replace("[SKIP]", '<span style="color:#FBBF24">[SKIP]</span>')
    return e


body = "\n".join(fmt(l) for l in lines)
page_html = f"""<!doctype html><meta charset="utf-8"><style>
body{{margin:0;background:#06080C;padding:28px;display:inline-block}}
.win{{border:1px solid #2A3145;border-radius:12px;overflow:hidden;box-shadow:0 18px 50px rgba(0,0,0,.55);display:inline-block}}
.bar{{background:#111620;height:34px;display:flex;align-items:center;padding:0 14px;gap:8px;border-bottom:1px solid #1C2230;position:relative}}
.d{{width:12px;height:12px;border-radius:50%}}
.t{{position:absolute;left:0;right:0;text-align:center;color:#7A8499;font:12px 'DejaVu Sans Mono',monospace}}
pre{{margin:0;padding:14px 18px;background:#0B0E14;color:#C9D1E0;font:13px/1.45 'DejaVu Sans Mono','Noto Sans Mono',monospace;white-space:pre;min-width:900px}}
</style><div class="win"><div class="bar"><span class="d" style="background:#F87171"></span><span class="d" style="background:#FBBF24"></span><span class="d" style="background:#34D399"></span><span class="t">{html.escape(title)}</span></div><pre>{body}</pre></div>"""

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(device_scale_factor=2)
    page.set_content(page_html)
    page.locator("body").screenshot(path=out)
    browser.close()
print(f"[SHOT] {out}")
