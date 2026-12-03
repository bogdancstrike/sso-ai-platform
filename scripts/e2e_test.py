#!/usr/bin/env python3
"""End-to-end smoke test (stdlib only).

1. Logs into Keycloak as a user through the real authorization-code + PKCE flow
   (submitting the HTML login form, as a browser would) for the `opencode` client.
2. Calls LiteLLM with the Keycloak access token: /v1/models and a chat completion.
3. Refreshes the token (what the opencode plugin does) and calls LiteLLM again.
4. Verifies that a tampered token and a bogus key are rejected.

Usage: python3 scripts/e2e_test.py [--user admin --password admin]
"""

import argparse
import base64
import hashlib
import html
import http.cookiejar
import json
import re
import secrets
import sys
import urllib.error
import urllib.parse
import urllib.request

KC = "http://localhost:8080/realms/ai-platform/protocol/openid-connect"
LITELLM = "http://localhost:4000"
CLIENT_ID = "opencode"
REDIRECT = "http://127.0.0.1:19876/callback"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


def keycloak_login(user: str, password: str) -> dict:
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), NoRedirect)
    verifier = secrets.token_urlsafe(48)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    state = secrets.token_urlsafe(16)
    q = urllib.parse.urlencode({
        "client_id": CLIENT_ID, "response_type": "code", "redirect_uri": REDIRECT,
        "scope": "openid profile email offline_access", "state": state,
        "code_challenge": challenge, "code_challenge_method": "S256",
    })
    page = opener.open(f"{KC}/auth?{q}").read().decode()
    action = html.unescape(re.search(r'action="([^"]+)"', page).group(1))
    # Keycloak marks cookies Secure; browsers treat http://localhost as secure, urllib does not.
    for ck in jar:
        ck.secure = False
    form = urllib.parse.urlencode({"username": user, "password": password}).encode()
    try:
        opener.open(action, data=form)
        raise SystemExit("login did not redirect (bad credentials?)")
    except urllib.error.HTTPError as e:
        if e.code not in (302, 303):
            raise
        loc = e.headers["Location"]
    params = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query)
    assert params["state"][0] == state, "state mismatch"
    return token_request({
        "grant_type": "authorization_code", "client_id": CLIENT_ID, "code": params["code"][0],
        "redirect_uri": REDIRECT, "code_verifier": verifier,
    })


def token_request(data: dict) -> dict:
    req = urllib.request.Request(f"{KC}/token", data=urllib.parse.urlencode(data).encode())
    return json.load(urllib.request.urlopen(req))


def litellm(path: str, token: str, body: dict | None = None) -> tuple[int, dict]:
    req = urllib.request.Request(
        LITELLM + path, data=json.dumps(body).encode() if body else None,
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
    )
    try:
        r = urllib.request.urlopen(req, timeout=300)
        return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def claims(tok: str) -> dict:
    p = tok.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(p + "=" * (-len(p) % 4)))


def check(name: str, ok: bool, extra: str = "") -> None:
    print(f"[{'PASS' if ok else 'FAIL'}] {name} {extra}")
    if not ok:
        sys.exit(1)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--user", default="admin")
    ap.add_argument("--password", default="admin")
    a = ap.parse_args()

    tok = keycloak_login(a.user, a.password)
    c = claims(tok["access_token"])
    check("keycloak login (auth code + PKCE)", True,
          f"user={c.get('preferred_username')} aud={c.get('aud')} roles={c.get('roles')}")
    check("offline refresh token issued", tok.get("refresh_token") is not None and "offline_access" in tok.get("scope", ""))

    s, r = litellm("/v1/models", tok["access_token"])
    check("litellm /v1/models with keycloak token", s == 200, str([m["id"] for m in r.get("data", [])]))

    s, r = litellm("/v1/chat/completions", tok["access_token"], {
        "model": "qwen3.5-9b", "messages": [{"role": "user", "content": "What is the capital of France? One word."}],
    })
    check("litellm chat completion", s == 200, repr(r.get("choices", [{}])[0].get("message", {}).get("content", r)))

    new = token_request({"grant_type": "refresh_token", "client_id": CLIENT_ID, "refresh_token": tok["refresh_token"]})
    s, _ = litellm("/v1/models", new["access_token"])
    check("refreshed token accepted", s == 200)

    bad = tok["access_token"][:-4] + ("AAAA" if not tok["access_token"].endswith("AAAA") else "BBBB")
    s, r = litellm("/v1/models", bad)
    check("tampered token rejected", s in (401, 403), f"status={s}")

    s, _ = litellm("/v1/models", "sk-not-a-real-key")
    check("random key rejected", s in (400, 401, 403), f"status={s}")
    print("\nAll checks passed.")


if __name__ == "__main__":
    main()
