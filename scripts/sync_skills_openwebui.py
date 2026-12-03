#!/usr/bin/env python3
"""Mirror LiteLLM's skills store into Open WebUI (stdlib only).

LiteLLM is the single source of truth for skills. This job reads LiteLLM's public skills index
(/.well-known/skills/index.json), downloads every skill archive, and creates / updates / deletes
the matching Open WebUI skills (Workspace -> Skills), shared read-only with every user.
Only skills tagged "litellm" are ever modified or deleted; skills users create by hand are left alone.

Open WebUI only accepts admin sessions, and its login is Keycloak-only, so the job signs in through
the real OIDC flow with a Keycloak admin account (SYNC_USER / SYNC_PASSWORD).

Env:
  LITELLM_URL        default http://localhost:4000
  OPENWEBUI_URL      default http://localhost:3000
  SYNC_USER          default admin        (Keycloak user with the litellm-admin role)
  SYNC_PASSWORD      default admin
  SYNC_INTERVAL      seconds between runs; 0 = run once (default 0)
"""
from __future__ import annotations

import hashlib
import html
import http.cookiejar
import io
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

LITELLM = os.getenv("LITELLM_URL", "http://localhost:4000").rstrip("/")
WEBUI = os.getenv("OPENWEBUI_URL", "http://localhost:3000").rstrip("/")
USER = os.getenv("SYNC_USER", "admin")
PASSWORD = os.getenv("SYNC_PASSWORD", "admin")
INTERVAL = int(os.getenv("SYNC_INTERVAL", "0"))
TAG = "litellm"
PUBLIC_READ = [{"principal_type": "user", "principal_id": "*", "permission": "read"}]


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


def log(msg: str) -> None:
    print(f"[skills-sync] {msg}", flush=True)


def webui_login() -> str:
    """Sign in to Open WebUI through Keycloak (authorization code flow) and return the session token."""
    jar = http.cookiejar.CookieJar()
    op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), NoRedirect)

    def get(url: str, data: bytes | None = None):
        for ck in jar:
            ck.secure = False
        try:
            r = op.open(url, data=data, timeout=30)
            return r.status, None, r.read().decode()
        except urllib.error.HTTPError as e:
            if e.code in (301, 302, 303, 307, 308):
                return e.code, urllib.parse.urljoin(url, e.headers["Location"]), ""
            raise

    _, loc, _ = get(f"{WEBUI}/oauth/oidc/login")
    _, _, page = get(loc)
    action = html.unescape(re.search(r'action="([^"]+)"', page).group(1))
    _, loc, _ = get(action, urllib.parse.urlencode({"username": USER, "password": PASSWORD}).encode())
    while loc and loc.startswith(WEBUI) and "/oauth/" in loc:
        _, loc, _ = get(loc)
    token = next((c.value for c in jar if c.name == "token"), None)
    if not token:
        raise RuntimeError("Open WebUI login via Keycloak failed (check SYNC_USER / SYNC_PASSWORD)")
    return token


def api(token: str, method: str, path: str, body: dict | None = None):
    req = urllib.request.Request(
        WEBUI + path, method=method, data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def litellm_skills() -> list[dict]:
    with urllib.request.urlopen(f"{LITELLM}/.well-known/skills/index.json", timeout=30) as r:
        index = json.load(r)
    out = []
    for s in index.get("skills", []):
        with urllib.request.urlopen(s["url"], timeout=60) as r:
            data = r.read()
        if s.get("digest", "").startswith("sha256:") and "sha256:" + hashlib.sha256(data).hexdigest() != s["digest"]:
            log(f"digest mismatch for {s['name']}, skipped")
            continue
        z = zipfile.ZipFile(io.BytesIO(data))
        md = next((n for n in z.namelist() if n.rsplit("/", 1)[-1] == "SKILL.md"), None)
        if not md:
            continue
        out.append({"name": s["name"], "description": s.get("description", ""), "content": z.read(md).decode("utf-8", "replace")})
    return out


def slug(name: str) -> str:
    return re.sub(r"[^a-z0-9_-]+", "-", name.lower()).strip("-")


def sync_once() -> None:
    skills = litellm_skills()
    token = webui_login()
    existing = {s["id"]: s for s in api(token, "GET", "/api/v1/skills/")}
    created = updated = deleted = unchanged = 0
    wanted = set()
    for s in skills:
        sid = slug(s["name"])
        wanted.add(sid)
        form = {"id": sid, "name": s["name"], "description": s["description"][:1000], "content": s["content"],
                "meta": {"tags": [TAG]}, "is_active": True, "access_grants": PUBLIC_READ}
        cur = existing.get(sid)
        if cur is None:
            api(token, "POST", "/api/v1/skills/create", form)
            created += 1
        elif TAG in ((cur.get("meta") or {}).get("tags") or []):
            full = api(token, "GET", f"/api/v1/skills/id/{sid}")
            if full.get("content") != s["content"] or (full.get("description") or "") != form["description"]:
                api(token, "POST", f"/api/v1/skills/id/{sid}/update", form)
                updated += 1
            else:
                unchanged += 1
    for sid, cur in existing.items():
        if sid not in wanted and TAG in ((cur.get("meta") or {}).get("tags") or []):
            api(token, "DELETE", f"/api/v1/skills/id/{sid}/delete")
            deleted += 1
    log(f"LiteLLM has {len(skills)} skills -> Open WebUI: {created} created, {updated} updated, "
        f"{deleted} deleted, {unchanged} unchanged")


def main() -> None:
    while True:
        try:
            sync_once()
        except Exception as e:  # keep the service alive; next round retries
            log(f"sync failed: {e}")
            if INTERVAL <= 0:
                sys.exit(1)
        if INTERVAL <= 0:
            return
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
