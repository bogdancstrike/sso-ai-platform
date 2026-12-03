import re, sys, pathlib
from playwright.sync_api import sync_playwright
FONT = "@import url('https://fonts.googleapis.com/css2?family=Instrument+Serif:ital@0;1&amp;family=Geist:wght@400;500;600&amp;family=Geist+Mono:wght@400;500;600&amp;display=swap');"
for src in sys.argv[1:]:
    src = pathlib.Path(src)
    html = src.read_text()
    svg = re.search(r"<svg\b.*?</svg>", html, re.S).group(0)
    svg = svg.replace("<defs>", f"<defs>\n<style>{FONT}</style>", 1)
    svg = re.sub(r'(fill|stroke)="rgba\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d*\.?\d+)\s*\)"',
        lambda m: '{0}="#{1:02x}{2:02x}{3:02x}" {0}-opacity="{4}"'.format(m.group(1), int(m.group(2)), int(m.group(3)), int(m.group(4)), m.group(5)), svg)
    svg = re.sub(r'(fill|stroke)="transparent"', r'\1="none"', svg)
    src.with_suffix(".svg").write_text('<?xml version="1.0" encoding="UTF-8"?>\n' + svg + "\n")
with sync_playwright() as p:
    br = p.chromium.launch()
    for src in sys.argv[1:]:
        src = pathlib.Path(src).resolve()
        pg = br.new_page(device_scale_factor=2, viewport={"width": 1500, "height": 1000})
        pg.goto(f"file://{src}"); pg.wait_for_load_state("networkidle")
        pg.evaluate("document.fonts.ready")
        print(src.name, pg.evaluate("document.fonts.check(\"12px 'Geist'\")"))
        pg.locator("svg").first.screenshot(path=str(src.with_suffix(".png")), omit_background=True)
    br.close()
