#!/usr/bin/env python3
"""Generate the four SSO AI Platform diagrams (diagram-design dark skin, brand tokens)."""
import math, sys
from pathlib import Path
from html import escape

OUT = Path(sys.argv[1])

PAPER = "#0B0D12"
INK = "#E9ECF4"
MUTED = "#A3ABBF"
SOFT = "#6E768A"
ACCENT = "#7C6CF2"
LINK = "#8FB3FF"
CYAN = "#5FE1F5"

def rgba(hexc, a):
    h = hexc.lstrip("#")
    return f"rgba({int(h[0:2],16)},{int(h[2:4],16)},{int(h[4:6],16)},{a})"

KINDS = {
    #         fill                     stroke                  tag color  dash
    "focal": (rgba(ACCENT, 0.12),      ACCENT,                 ACCENT,    None),
    "svc":   (rgba(INK, 0.04),         rgba(INK, 0.55),        MUTED,     None),
    "store": (rgba(INK, 0.06),         MUTED,                  MUTED,     None),
    "ext":   (rgba(INK, 0.02),         rgba(INK, 0.28),        SOFT,      None),
    "user":  (rgba(MUTED, 0.10),       SOFT,                   MUTED,     None),
    "job":   (rgba(INK, 0.02),         rgba(INK, 0.32),        SOFT,      "4,3"),
    "kc":    (rgba(LINK, 0.07),        LINK,                   LINK,      None),
}

MONO = "'Geist Mono', ui-monospace, monospace"
SANS = "'Geist', system-ui, sans-serif"
SERIF = "'Instrument Serif', serif"

def r4(v):
    return int(math.ceil(v / 4.0) * 4)

def text(x, y, s, size=9, color=MUTED, family=MONO, weight=None, anchor="middle", ls=None, italic=False):
    attrs = f'x="{x}" y="{y}" fill="{color}" font-size="{size}" font-family="{family}" text-anchor="{anchor}"'
    if weight: attrs += f' font-weight="{weight}"'
    if ls: attrs += f' letter-spacing="{ls}"'
    if italic: attrs += ' font-style="italic"'
    return f'<text {attrs}>{escape(s)}</text>'

def node(x, y, w, h, kind, tag, name, lines=(), align="middle", name_size=12):
    fill, stroke, tagc, dash = KINDS[kind]
    out = [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="6" fill="{PAPER}"/>']
    d = f' stroke-dasharray="{dash}"' if dash else ""
    out.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="6" fill="{fill}" stroke="{stroke}" stroke-width="1"{d}/>')
    if tag:
        tw = r4(len(tag) * 5 + 10)
        out.append(f'<rect x="{x+8}" y="{y+8}" width="{tw}" height="12" rx="2" fill="none" stroke="{rgba(tagc,0.5) if tagc.startswith("#") else tagc}" stroke-width="0.8"/>')
        out.append(text(x + 8 + tw / 2, y + 17, tag, 7, tagc, ls="0.08em"))
    n = len(lines)
    block = 13 + (n * 13 + 3 if n else 0)
    top = y + (h - block) / 2
    if tag and top < y + 24:
        top = y + 24
    if align == "middle":
        cx, anchor = x + w / 2, "middle"
    else:
        cx, anchor = x + 12, "start"
    out.append(text(cx, round(top + 10), name, name_size, INK, SANS, 600, anchor))
    for i, ln in enumerate(lines):
        col = MUTED
        if isinstance(ln, tuple):
            ln, col = ln
        out.append(text(cx, round(top + 10 + 16 + i * 13), ln, 9, col, MONO, anchor=anchor))
    return "\n".join(out)

def orth(pts, color=MUTED, dashed=False, marker=None, width=1.2, r=8):
    d = f"M {pts[0][0]},{pts[0][1]}"
    for i in range(1, len(pts) - 1):
        (px, py), (cx, cy), (nx, ny) = pts[i - 1], pts[i], pts[i + 1]
        ix, iy = (cx > px) - (cx < px), (cy > py) - (cy < py)
        ox, oy = (nx > cx) - (nx < cx), (ny > cy) - (ny < cy)
        d += f" L {cx - ix*r},{cy - iy*r} Q {cx},{cy} {cx + ox*r},{cy + oy*r}"
    d += f" L {pts[-1][0]},{pts[-1][1]}"
    mk = {None: "arrow", "accent": "arrow-accent", "link": "arrow-link", "cyan": "arrow-cyan"}[marker] if marker != "none" else None
    dash = ' stroke-dasharray="4,3"' if dashed else ""
    w = 1 if dashed else width
    m = f' marker-end="url(#{mk})"' if mk else ""
    return f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{w}"{dash}{m}/>'

def label(x, y, s, color=MUTED, anchor="middle"):
    """Arrow label: (x, y) is the text baseline; mask spans y-9 .. y+3."""
    w = r4(len(s) * 5.3 + 10)
    if anchor == "middle":
        rx = x - w / 2
        tx = x
    elif anchor == "start":
        rx = x
        tx = x + 5
    else:
        rx = x - w
        tx = x - 5
    return (f'<rect x="{rx}" y="{y-9}" width="{w}" height="12" rx="2" fill="{PAPER}"/>'
            + text(tx, y, s, 8, color, ls="0.06em", anchor=anchor if anchor != "middle" else "middle"))

def zone(x, y, w, h, name):
    lw = r4(len(name) * 5 + 16)
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="{rgba(INK,0.02)}" stroke="{rgba(INK,0.12)}" stroke-width="0.8"/>'
            f'<rect x="{x+12}" y="{y-6}" width="{lw}" height="12" rx="2" fill="{PAPER}"/>'
            + text(x + 12 + lw / 2, y + 3, name, 7, rgba(INK, 0.5), ls="0.14em"))

def legend(y, W, items):
    out = [f'<line x1="40" y1="{y-16}" x2="{W-40}" y2="{y-16}" stroke="{rgba(INK,0.10)}" stroke-width="0.8"/>',
           text(40, y + 4, "LEGEND", 8, MUTED, anchor="start", ls="0.14em")]
    x = 116
    for kind, payload, lab in items:
        if kind == "line":
            color, dashed = payload
            dash = ' stroke-dasharray="4,3"' if dashed else ""
            out.append(f'<line x1="{x}" y1="{y}" x2="{x+28}" y2="{y}" stroke="{color}" stroke-width="1.2"{dash}/>')
            out.append(f'<polygon points="{x+28},{y-3} {x+36},{y} {x+28},{y+3}" fill="{color}"/>')
            tx = x + 44
        else:
            fill, stroke, dash = KINDS[payload][0], KINDS[payload][1], KINDS[payload][3]
            d = f' stroke-dasharray="{dash}"' if dash else ""
            out.append(f'<rect x="{x}" y="{y-6}" width="24" height="12" rx="2" fill="{fill}" stroke="{stroke}" stroke-width="1"{d}/>')
            tx = x + 32
        out.append(text(tx, y + 3, lab, 9, MUTED, anchor="start"))
        x = tx + r4(len(lab) * 5.4 + 28)
    return "\n".join(out)

def page(slug, eyebrow, title, desc, W, H, body):
    markers = "\n".join(
        f'<marker id="{i}" markerWidth="8" markerHeight="6" refX="7" refY="3" orient="auto"><polygon points="0 0, 8 3, 0 6" fill="{c}"/></marker>'
        for i, c in (("arrow", MUTED), ("arrow-accent", ACCENT), ("arrow-link", LINK), ("arrow-cyan", CYAN)))
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>{escape(title)}</title>
  <link href="https://fonts.googleapis.com/css2?family=Instrument+Serif:ital@0;1&family=Geist:wght@400;500;600&family=Geist+Mono:wght@400;500;600&display=swap" rel="stylesheet">
  <style>
    *, *::before, *::after {{ box-sizing: border-box; margin: 0; padding: 0; }}
    :root {{
      --color-paper:  {PAPER};
      --color-ink:    {INK};
      --color-muted:  {MUTED};
      --color-accent: {ACCENT};
      --color-link:   {LINK};
      --color-cyan:   {CYAN};
      --font-sans:  'Geist', system-ui, sans-serif;
      --font-serif: 'Instrument Serif', serif;
      --font-mono:  'Geist Mono', ui-monospace, monospace;
    }}
    body {{ font-family: var(--font-sans); background: var(--color-paper); color: var(--color-ink);
           min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 3rem 2rem; }}
    .frame {{ max-width: {W}px; width: 100%; }}
    .eyebrow {{ font-family: var(--font-mono); font-size: 0.66rem; font-weight: 500; letter-spacing: 0.18em;
               text-transform: uppercase; color: var(--color-muted); margin-bottom: 0.5rem; }}
    h1 {{ font-family: var(--font-serif); font-size: clamp(1.5rem, 2.4vw + 0.75rem, 2rem); font-weight: 400;
         letter-spacing: -0.02em; line-height: 1.15; color: var(--color-ink); margin-bottom: 1.5rem; }}
    svg {{ width: 100%; min-width: 900px; display: block; }}
  </style>
</head>
<body>
  <div class="frame">
    <p class="eyebrow">{escape(eyebrow)}</p>
    <h1>{escape(title)}</h1>
    <svg viewBox="0 0 {W} {H}" xmlns="http://www.w3.org/2000/svg" role="img" aria-labelledby="{slug}-title {slug}-desc">
      <title id="{slug}-title">{escape(title)}</title>
      <desc id="{slug}-desc">{escape(desc)}</desc>
      <defs>
{markers}
      </defs>
      <rect width="100%" height="100%" fill="{PAPER}"/>
{body}
    </svg>
  </div>
</body>
</html>
"""

# ------------------------------------------------------------------ 1. architecture
def architecture():
    W, H = 1200, 820
    b = []
    b.append(zone(320, 632, 840, 112, "ONE-SHOT · BACKGROUND JOBS"))
    # arrows
    b.append(orth([(240, 108), (320, 108)]))                                   # browser -> owui
    b.append(orth([(140, 144), (140, 272)], LINK, marker="link"))              # browser -> keycloak
    b.append(orth([(320, 128), (280, 128), (280, 296), (240, 296)], LINK, marker="link"))  # owui -> kc
    b.append(orth([(240, 344), (320, 344)]))                                   # kc -> postgres
    b.append(orth([(640, 448), (640, 344), (520, 344)]))                       # litellm -> postgres
    b.append(orth([(520, 108), (728, 108), (728, 448)], CYAN, marker="cyan"))  # owui -> litellm
    b.append(orth([(120, 72), (120, 40), (800, 40), (800, 448)]))              # browser -> admin ui
    b.append(orth([(600, 480), (160, 480), (160, 368)], LINK, dashed=True, marker="link"))  # litellm -> kc
    b.append(orth([(100, 496), (100, 368)], LINK, marker="link"))              # opencode -> kc
    b.append(orth([(240, 560), (600, 560)], CYAN, marker="cyan"))              # opencode -> litellm
    b.append(orth([(856, 496), (944, 496)], ACCENT, marker="accent", width=1.4))  # litellm -> ollama
    b.append(orth([(728, 664), (728, 608)], dashed=True))                      # seed -> litellm
    b.append(orth([(1052, 664), (1052, 544)], dashed=True))                    # pull -> ollama
    # labels
    b.append(label(280, 98, "CHAT"))
    b.append(label(148, 212, "LOGIN", LINK, "start"))
    b.append(label(288, 212, "OIDC", LINK, "start"))
    b.append(label(624, 98, "USER JWT", CYAN))
    b.append(label(460, 30, "ADMIN UI (:4000/ui)"))
    b.append(label(648, 400, "SPEND", MUTED, "start"))
    b.append(label(384, 470, "JWKS · UI SSO", LINK))
    b.append(label(108, 436, "/LOGIN", LINK, "start"))
    b.append(label(420, 550, "USER JWT", CYAN))
    b.append(label(900, 486, "CHAT", ACCENT))
    b.append(label(736, 640, "/v1/skills", MUTED, "start"))
    b.append(label(1060, 608, "PULL IF MISSING", MUTED, "start"))
    # nodes
    b.append(node(40, 72, 200, 72, "user", "USER", "Browser", ["chat · admin · login"]))
    b.append(node(40, 272, 200, 96, "focal", "IDP", "Keycloak", ["realm ai-platform", ":8080 · login theme", "OIDC · PKCE S256"]))
    b.append(node(40, 496, 200, 112, "user", "CLI", "opencode", ["Linux · Windows", "ai-platform-auth", "ai-platform-login", "/login · /logout"]))
    b.append(node(320, 72, 200, 72, "svc", "UI", "Open WebUI", [":3000 · chat UI"]))
    b.append(node(320, 296, 200, 80, "store", "DB", "Postgres 17", ["db keycloak · db litellm"]))
    b.append(node(600, 448, 256, 160, "focal", "GATEWAY", "LiteLLM OSS", [
        ":4000 · /v1 · admin UI",
        ("custom_auth: JWKS · iss", INK), ("aud=litellm", INK),
        "litellm-admin → proxy_admin", "litellm-user → internal_user", "spend per user"]))
    b.append(node(944, 448, 216, 96, "svc", "MODEL", "Ollama", ["qwen3.5:9b", "64k context · GPU"]))
    b.append(node(336, 664, 216, 64, "job", "SVC", "skills-sync", ["LiteLLM → Open WebUI · 300 s"]))
    b.append(node(648, 664, 160, 64, "job", "JOB", "skills-seed", ["skills/ecc → LiteLLM"]))
    b.append(node(972, 664, 160, 64, "job", "JOB", "ollama-pull", ["qwen3.5:9b"]))
    b.append(legend(784, W, [
        ("box", "focal", "Focal"), ("box", "svc", "Service"), ("box", "store", "Store"), ("box", "job", "Job"),
        ("line", (LINK, False), "OIDC login (PKCE)"), ("line", (CYAN, False), "Bearer: user's Keycloak JWT"),
        ("line", (MUTED, False), "Internal")]))
    return page("architecture", "Architecture · SSO AI Platform", "SSO AI Platform architecture",
                "Architecture showing browsers and the opencode CLI signing in through Keycloak, Open WebUI and opencode sending the user's Keycloak token to LiteLLM, which validates it, records spend in Postgres and routes to Ollama.",
                W, H, "\n".join(b))

# ------------------------------------------------------------------ 2. auth flows
def auth_flows():
    W, H = 1280, 640
    b = []
    # lanes
    for y in (56, 224, 352, 532):
        b.append(f'<line x1="40" y1="{y}" x2="912" y2="{y}" stroke="{rgba(INK,0.10)}" stroke-width="0.8"/>')
    lanes = [(84, "A · TERMINAL", "opencode /login", ["plugin", "ai-platform-auth"]),
             (252, "B · BROWSER", "Open WebUI", [":3000"]),
             (380, "C · BROWSER", "LiteLLM admin UI", [":4000/ui"])]
    for y, eb, name, subs in lanes:
        b.append(text(40, y + 16, eb, 8, MUTED, anchor="start", ls="0.14em"))
        b.append(text(40, y + 36, name, 12, INK, SANS, 600, "start"))
        for i, s in enumerate(subs):
            b.append(text(40, y + 52 + i * 13, s, 9, MUTED, anchor="start"))
    # lane A arrows
    xs = [192, 312, 432, 552, 672, 792]
    for i in range(5):
        b.append(orth([(xs[i] + 104, 124), (xs[i + 1], 124)]))
    b.append(orth([(896, 124), (936, 124)], CYAN, marker="cyan"))
    # lane B arrows
    xb = [192, 336, 480, 624, 768]
    for i in range(4):
        b.append(orth([(xb[i] + 128, 288), (xb[i + 1], 288)]))
    b.append(orth([(896, 288), (936, 288)], CYAN, marker="cyan"))
    # lane C arrows
    b.append(orth([(316, 428), (332, 428), (332, 400), (352, 400)]))
    b.append(orth([(316, 452), (332, 452), (332, 480), (352, 480)]))
    b.append(orth([(512, 400), (936, 400)]))
    b.append(orth([(512, 480), (552, 480)], LINK, marker="link"))
    b.append(orth([(752, 480), (936, 480)]))
    # litellm -> ollama
    b.append(orth([(1096, 224), (1136, 224)], ACCENT, marker="accent", width=1.4))
    # labels
    b.append(label(724, 390, "UI SESSION"))
    b.append(label(844, 470, "UI SESSION"))
    # annotation under lane A
    b.append(text(192, 196, "scope = openid profile email offline_access  ·  tokens kept in opencode auth.json, refreshed when < 30 s from expiry",
                  11, MUTED, SANS, anchor="start"))
    # lane A nodes
    A = [("svc", "PLUGIN", "/login", ["loopback", "127.0.0.1:19876"]),
         ("kc", "KC", "Authorize", ["PKCE S256", "prompt=login"]),
         ("kc", "KC", "User login", ["Keycloak page"]),
         ("kc", "KC", "Code → tokens", ["redirect ?code", "POST /token"]),
         ("store", "FILE", "auth.json", ["access +", "refresh token"]),
         ("svc", "REQ", "Model call", ["refresh <30 s", "Bearer <token>"])]
    for x, (k, t, n, l) in zip(xs, A):
        b.append(node(x, 84, 104, 80, k, t, n, l))
    B = [("svc", "UI", "Sign in", ["/oauth/oidc/login"]),
         ("kc", "KC", "Keycloak login", ["PKCE S256"]),
         ("kc", "KC", "Callback", ["/oauth/oidc/callback"]),
         ("store", "UI", "Session", ["Open WebUI user", "role from token"]),
         ("svc", "REQ", "Chat request", ["system_oauth:", "+ user's KC token"])]
    for x, (k, t, n, l) in zip(xb, B):
        b.append(node(x, 248, 128, 80, k, t, n, l))
    b.append(node(192, 404, 124, 72, "user", "UI", "Admin UI", [":4000/ui"]))
    b.append(node(352, 376, 160, 48, "svc", None, "Password", ["admin / admin"]))
    b.append(node(352, 456, 160, 48, "kc", None, "Login with SSO", ["generic OIDC · PKCE"]))
    b.append(node(552, 448, 200, 64, "kc", None, "Role mapping", ["litellm-admin → proxy_admin", "litellm-user → internal_user"]))
    b.append(node(936, 84, 160, 428, "focal", "GATEWAY", "LiteLLM", [
        ":4000 · custom_auth", "", "verify signature", "via Keycloak JWKS", "", "iss = realm", "ai-platform", "aud = litellm", "",
        "roles →", "proxy_admin /", "internal_user", "", "spend per user"]))
    b.append(node(1136, 184, 112, 80, "svc", "MODEL", "Ollama", ["qwen3.5:9b"]))
    b.append(legend(600, W, [
        ("box", "kc", "Keycloak step"), ("box", "focal", "Validation point"), ("box", "store", "Stored state"),
        ("line", (CYAN, False), "Authorization: Bearer <Keycloak access token>"), ("line", (LINK, False), "Keycloak OIDC")]))
    return page("auth-flows", "Authentication · SSO AI Platform", "Authentication flows",
                "Three sign-in flows: opencode's /login with a loopback PKCE redirect, Open WebUI's Keycloak login that forwards the user's token, and the LiteLLM admin UI with password or Keycloak SSO; LiteLLM validates every Keycloak token before calling Ollama.",
                W, H, "\n".join(b))

# ------------------------------------------------------------------ 3. skills pipeline
def skills_pipeline():
    W, H = 1280, 640
    b = []
    b.append(zone(416, 72, 488, 360, "LITELLM · DISTRIBUTION HUB"))
    b.append(zone(928, 72, 320, 160, "OPENCODE CLIENT"))
    b.append(zone(928, 288, 320, 144, "OPEN WEBUI"))
    # arrows
    b.append(orth([(184, 264), (232, 264)]))
    b.append(orth([(376, 252), (400, 252), (400, 152), (440, 152)]))
    b.append(orth([(376, 276), (400, 276), (400, 352), (440, 352)]))
    b.append(orth([(648, 152), (688, 152)], ACCENT, marker="accent", width=1.4))
    b.append(orth([(544, 400), (544, 488)], dashed=True))
    b.append(orth([(880, 140), (944, 140)], CYAN, marker="cyan"))
    b.append(orth([(784, 192), (784, 360), (944, 360)], CYAN, marker="cyan"))
    b.append(orth([(1080, 152), (1104, 152)]))
    b.append(orth([(1080, 360), (1104, 360)]))
    # labels
    b.append(label(552, 448, "GIT-SUBDIR SOURCES", MUTED, "start"))
    b.append(text(40, 352, "--prune: skills/ecc is the source of truth", 9, ACCENT, anchor="start"))
    b.append(text(40, 372, "A skill removed from skills/ecc is deleted", 11, MUTED, SANS, anchor="start"))
    b.append(text(40, 388, "from LiteLLM, then from Open WebUI and", 11, MUTED, SANS, anchor="start"))
    b.append(text(40, 404, "opencode automatically.", 11, MUTED, SANS, anchor="start"))
    b.append(label(792, 280, "EVERY 300 S", CYAN, "start"))
    b.append(label(912, 130, "GET", CYAN))
    # nodes
    b.append(node(40, 216, 144, 96, "store", "REPO", "skills/ecc", ["69 developer", "skills · curated", "MIT"]))
    b.append(node(232, 228, 144, 72, "job", "JOB", "skills-seed", ["one-shot", "--prune"]))
    b.append(node(440, 112, 208, 80, "store", "DB", "Skills store", ["POST /v1/skills", "Postgres-backed"]))
    b.append(node(440, 304, 208, 96, "svc", "UI", "Claude Code marketplace", ["/claude-code/plugins", "LiteLLM UI → Skills page"]))
    b.append(node(688, 112, 192, 80, "focal", "PUBLIC", "Skills index", ["/.well-known/skills/", "index.json · zip + sha256"]))
    b.append(node(440, 488, 208, 72, "ext", "GIT", "ECC git mirror", ["ECC_GIT_URL (internal)"]))
    b.append(node(944, 100, 136, 104, "svc", "PLUGIN", "ai-platform-auth", ["sha256 digest check", "desc ≤ 160 chars"], name_size=12))
    b.append(node(1104, 100, 136, 104, "store", "DIR", "Local skills", ["~/.cache/opencode/", "ai-platform-skills", "→ skills.paths"]))
    b.append(node(944, 320, 136, 80, "job", "SVC", "skills-sync", ["mirror service", "create/update/del"]))
    b.append(node(1104, 320, 136, 80, "store", "UI", "Open WebUI skills", ["public read", "tag: litellm"]))
    b.append(legend(604, W, [
        ("box", "focal", "Published index"), ("box", "store", "Skill copy"), ("box", "job", "Job / service"),
        ("line", (CYAN, False), "Pull index + archives"), ("line", (MUTED, True), "Reference")]))
    return page("skills-pipeline", "Skills · SSO AI Platform", "Skills pipeline",
                "Skills pipeline: 69 curated developer skills from skills/ecc (the source of truth, seeded with --prune) are loaded into LiteLLM's skills store and Claude Code marketplace; LiteLLM publishes a sha256-signed index that the opencode plugin and the skills-sync service mirror into opencode and Open WebUI.",
                W, H, "\n".join(b))

# ------------------------------------------------------------------ 4. airgap
def airgap():
    W, H = 1280, 680
    b = []
    b.append(zone(32, 64, 360, 520, "INTERNET MACHINE"))
    b.append(zone(472, 64, 400, 520, "AIR-GAPPED SERVER"))
    b.append(zone(920, 64, 328, 520, "CLIENTS · OFFLINE"))
    # arrows
    b.append(orth([(212, 152), (212, 184)]))
    b.append(orth([(212, 240), (212, 272)]))
    b.append(orth([(368, 316), (432, 316), (432, 124), (496, 124)], ACCENT, marker="accent", width=1.4))
    b.append(orth([(368, 532), (448, 532), (448, 356), (496, 356)], dashed=True))
    for y0, y1 in ((152, 176), (232, 252), (308, 328), (384, 404), (460, 480)):
        b.append(orth([(672, y0), (672, y1)]))
    b.append(orth([(848, 496), (896, 496), (896, 340), (944, 340)]))
    b.append(orth([(848, 520), (912, 520), (912, 444), (944, 444)]))
    b.append(orth([(1096, 248), (1096, 300)], dashed=True))
    # labels
    b.append(label(400, 334, "USB / SCP", ACCENT))
    b.append(label(408, 522, "ARCHIVE"))
    b.append(label(1104, 278, "APPLIED BY", MUTED, "start"))
    # nodes
    b.append(node(56, 96, 312, 56, "user", None, "airgap/dependencies.txt", ["pinned manifest · image digests"]))
    b.append(node(56, 184, 312, 56, "svc", None, "download_dependencies.py", ["python3 airgap/download_dependencies.py"]))
    b.append(node(56, 272, 312, 200, "focal", "BUNDLE", "airgap/dependencies/ · ~6.1 GB", [
        ("images/  5 images by digest", INK),
        "\u00a0\u00a0keycloak 26.4 · postgres 17-alpine",
        "\u00a0\u00a0ollama 0.40.19 · litellm v1.108.0",
        "\u00a0\u00a0open-webui 0.13.5",
        ("opencode/  linux + windows binaries", INK),
        ("npm/  plugin runtime node_modules", INK),
        ("git/  ecc-skills.bundle (~0.4 MB)", INK),
        ("SHA256SUMS", INK)], align="start"))
    b.append(node(56, 504, 312, 56, "job", None, "airgap/export_model.sh", ["qwen3.5:9b → archive outside airgap/"]))
    b.append(node(496, 96, 352, 56, "focal", None, "airgap/install_server.sh", ["--model-archive <file from export_model.sh>"]))
    b.append(node(496, 176, 352, 56, "svc", "1", "Verify checksums", ["sha256sum -c SHA256SUMS"]))
    b.append(node(496, 252, 352, 56, "svc", "2", "Load images", ["docker load  (5 images)"]))
    b.append(node(496, 328, 352, 56, "svc", "3", "Import model archive", ["→ volume ai-platform_ollama"]))
    b.append(node(496, 404, 352, 56, "svc", "4", "Start the platform", ["docker compose up -d --wait"]))
    b.append(node(496, 480, 352, 56, "svc", "5", "Wait for skills-seed", ["69 skills loaded into LiteLLM"]))
    b.append(node(944, 96, 280, 152, "store", "--AIRGAP", "Offline mode", [
        "opencode binaries from bundle", "plugin runtime from npm/ bundle", "OPENCODE_DISABLE_* env",
        "webfetch · websearch: deny", "ripgrep: not bundled"]))
    b.append(node(944, 304, 280, 72, "user", "LINUX", "opencode · Linux", ["opencode/linux/install.sh --airgap"]))
    b.append(node(944, 408, 280, 72, "user", "WIN", "opencode · Windows", ["opencode/windows/install.ps1 -Airgap"]))
    b.append(legend(640, W, [
        ("box", "focal", "Key artifact / step"), ("box", "job", "Out of band"),
        ("line", (ACCENT, False), "Physical transfer"), ("line", (MUTED, True), "Separate transfer (model)"), ("line", (MUTED, False), "Next step")]))
    return page("airgap", "Air-gap · SSO AI Platform", "Air-gapped deployment",
                "Air-gap procedure: an internet machine downloads pinned images, opencode binaries, the plugin runtime and the curated skills git bundle into airgap/dependencies (~6.1 GB); export_model.sh archives the model weights separately; install_server.sh verifies, loads, imports the model, starts the platform and waits for skills-seed before offline clients are installed.",
                W, H, "\n".join(b))

OUT.mkdir(parents=True, exist_ok=True)
for name, fn in (("architecture", architecture), ("auth-flows", auth_flows), ("skills-pipeline", skills_pipeline), ("airgap", airgap)):
    (OUT / f"{name}.html").write_text(fn())
    print("wrote", OUT / f"{name}.html")
