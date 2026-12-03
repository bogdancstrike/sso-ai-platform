#!/usr/bin/env python3
"""Fake browser for automated tests: `headless_browser.py <keycloak auth URL>`.

Submits the Keycloak login form (KC_USER/KC_PASSWORD, default admin/admin) and then follows
the redirect to the loopback callback, exactly like a user's browser would.
Use it as a stand-in for xdg-open:  PATH=<dir with xdg-open -> this script>:$PATH opencode ...
"""
import html, http.cookiejar, os, re, sys, urllib.error, urllib.parse, urllib.request

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None

url = sys.argv[-1]
jar = http.cookiejar.CookieJar()
op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), NoRedirect)
page = op.open(url).read().decode()
for ck in jar:
    ck.secure = False
action = html.unescape(re.search(r'action="([^"]+)"', page).group(1))
data = urllib.parse.urlencode({"username": os.getenv("KC_USER", "admin"), "password": os.getenv("KC_PASSWORD", "admin")}).encode()
try:
    op.open(action, data=data)
    sys.exit("no redirect after login")
except urllib.error.HTTPError as e:
    loc = e.headers["Location"]
print(urllib.request.urlopen(loc).read().decode()[:200], file=sys.stderr)
