#!/usr/bin/env python3
"""End-to-end test for Open WebUI: Keycloak login -> models list -> chat through LiteLLM.

Simulates the browser: GET /oauth/oidc/login, submit the Keycloak form, follow the
callback, then use the Open WebUI session token. The chat request is proxied by
Open WebUI to LiteLLM with the user's Keycloak access token (auth_type=system_oauth).
"""
import html
import http.cookiejar
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

WEBUI = "http://localhost:3000"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


jar = http.cookiejar.CookieJar()
op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), NoRedirect)


def get(url: str, data: bytes | None = None):
    """Request without following redirects; returns (status, location, body)."""
    for ck in jar:
        ck.secure = False  # browsers treat http://localhost as secure, urllib does not
    try:
        r = op.open(url, data=data)
        return r.status, None, r.read().decode()
    except urllib.error.HTTPError as e:
        if e.code in (301, 302, 303, 307, 308):
            return e.code, urllib.parse.urljoin(url, e.headers["Location"]), ""
        raise


def check(name: str, ok: bool, extra: str = "") -> None:
    print(f"[{'PASS' if ok else 'FAIL'}] {name} {extra}")
    if not ok:
        sys.exit(1)


def main() -> None:
    s, loc, _ = get(f"{WEBUI}/oauth/oidc/login")
    check("open-webui redirects to keycloak", s == 302 and "localhost:8080" in loc and "code_challenge=" in loc)
    s, _, page = get(loc)
    action = html.unescape(re.search(r'action="([^"]+)"', page).group(1))
    form = urllib.parse.urlencode({"username": os.getenv("KC_USER", "admin"), "password": os.getenv("KC_PASSWORD", "admin")})
    s, loc, _ = get(action, form.encode())
    check("keycloak login accepted", s == 302 and loc.startswith(f"{WEBUI}/oauth/oidc/callback"), loc[:80])
    while loc and loc.startswith(WEBUI) and "/oauth/" in loc:
        s, loc, _ = get(loc)
    token = next((c.value for c in jar if c.name == "token"), None)
    check("open-webui session established", token is not None, f"redirect={loc}")

    def api(path, body=None):
        req = urllib.request.Request(WEBUI + path, data=json.dumps(body).encode() if body else None,
                                     headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
        try:
            r = urllib.request.urlopen(req, timeout=300)
            return r.status, json.load(r)
        except urllib.error.HTTPError as e:
            return e.code, e.read().decode()[:300]

    s, me = api("/api/v1/auths/")
    check("logged-in user", s == 200, f"{me.get('email')} role={me.get('role')}")
    s, models = api("/api/models")
    ids = [m["id"] for m in models.get("data", [])] if s == 200 else models
    check("models visible through LiteLLM", s == 200 and "qwen3.5-9b" in ids, str(ids))
    s, r = api("/api/chat/completions", {"model": "qwen3.5-9b", "stream": False,
                                          "messages": [{"role": "user", "content": "Say hello in Romanian, one word."}]})
    check("chat completion via open-webui -> litellm", s == 200,
          repr(r["choices"][0]["message"]["content"]) if s == 200 else str(r))
    s, skills = api("/api/v1/skills/")
    names = [k["name"] for k in skills] if s == 200 else []
    check("LiteLLM skills visible in Open WebUI", s == 200 and "django-security" in names and len(names) >= 60 and "openspec" in names,
          f"{len(names)} skills")
    print("\nAll Open WebUI checks passed.")


if __name__ == "__main__":
    main()
