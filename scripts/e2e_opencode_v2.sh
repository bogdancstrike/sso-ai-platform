#!/usr/bin/env bash
# End-to-end auth test of the opencode 2 client (opencode/v2) against the running stack:
#   1. plugin test with fake opencode contexts (scripts/opencode_v2_plugin_test.ts): login, refresh, revoke, guard
#   2. configuration as opencode resolves it: reads allowed, edits/shell/external dirs ask, internet off, compaction
#   3. TUI: logged out -> the model is refused with the /login hint; /login (Keycloak via a headless fake
#      browser) -> the sign-in dialog shows progress and the identity, one question is answered, an edit shows
#      "Permission required"; /logout -> confirmation dialog, Sign out -> session revoked
# Requires: the stack running, opencode 2 installed and opencode/v2/linux/install.sh run (Linux).
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"; FAKEBIN="$(mktemp -d)"
trap 'rm -rf "$WORK" "$FAKEBIN"' EXIT
printf '#!/bin/sh\nexec python3 %s "$@" >/dev/null 2>&1\n' "$PWD/scripts/headless_browser.py" > "$FAKEBIN/xdg-open"
chmod +x "$FAKEBIN/xdg-open"
DB="${XDG_DATA_HOME:-$HOME/.local/share}/opencode/opencode.db"
KC="${KEYCLOAK_ISSUER:-http://localhost:8080/realms/ai-platform}"
fail() { echo "[FAIL] $*"; exit 1; }
pass() { echo "[PASS] $*"; }

opencode --version | grep -qE '(^|[ v])2\.[0-9]+\.[0-9]+' || fail "opencode 2 required (found: $(opencode --version))"

cred_field() { # cred_field <field> -> value of the stored ai-platform OAuth credential ("" if none)
  python3 - "$DB" "$1" <<'PY'
import json, sqlite3, sys
row = sqlite3.connect(sys.argv[1]).execute("select value from credential where integration_id='ai-platform'").fetchone()
print(json.loads(row[0]).get(sys.argv[2], "") if row else "")
PY
}
refresh_status() { # HTTP status of a refresh_token grant with the given token (400 = revoked); no curl needed
  python3 - "$KC" "$1" <<'PY'
import sys, urllib.error, urllib.parse, urllib.request
kc, token = sys.argv[1:3]
body = urllib.parse.urlencode({"client_id": "opencode", "grant_type": "refresh_token", "refresh_token": token}).encode()
try:
    print(urllib.request.urlopen(f"{kc}/protocol/openid-connect/token", body, timeout=15).status)
except urllib.error.HTTPError as e:
    print(e.code)
PY
}
logout_all() {
  for id in $(opencode api GET /api/credential | python3 -c 'import json,sys;[print(c["id"]) for c in json.load(sys.stdin)["data"] if c["integrationID"]=="ai-platform"]'); do
    opencode api DELETE "/api/credential/$id" >/dev/null
  done
}

echo "== 1. plugin test"
# the test opens its own callback server on the login port: stop the service so the port is free
opencode service stop >/dev/null 2>&1 || true
BUN_BE_BUN=1 opencode scripts/opencode_v2_plugin_test.ts 2>&1 | grep -v '^\[ai-platform\]'
opencode service start >/dev/null 2>&1

echo "== 2. configuration as opencode resolves it (permissions, policies, compaction)"
python3 scripts/opencode_v2_config_test.py

echo "== 3. TUI: logged out -> refused, /login -> answered, edit asks, /logout -> revoked"
logout_all
PATH="$FAKEBIN:$PATH" python3 scripts/tui_driver.py "$WORK" \
  "expect:Type /login to sign in with Keycloak@30" \
  "type:What is 2+2?" "key:enter" "expect:Not logged in\. Type /login in opencode@60" \
  "type:/login" "wait:1.5" "key:enter" "expect:Connect to AI Platform@20" "expect:Sign in with SSO@5" \
  "key:enter" "expect:Waiting for browser authentication|connected\.@20" "expect:You.re connected\.@60" "expect:Administrator|Developer@10" \
  "key:enter" "wait:1" \
  "type:What is the capital of France? Answer with one word." "key:enter" "expect:Paris@180" \
  "type:Use the write tool now to create openspec/demo.md containing hello." "key:enter" "expect:Permission required@180" \
  "key:esc" "wait:2"
[ ! -e "$WORK/openspec/demo.md" ] && pass "edit waited for approval (nothing written)" || fail "file written without approval"
RT="$(cred_field refresh)"
PATH="$FAKEBIN:$PATH" python3 scripts/tui_driver.py "$WORK" "type:/logout" "wait:1.5" "key:enter" "expect:Disconnect from AI Platform\?@20" \
  "key:right" "key:enter" "expect:Keycloak session revoked@30" "key:enter"
[ -n "$RT" ] && [ "$(refresh_status "$RT")" = 400 ] && pass "/logout revoked the Keycloak session" || fail "/logout did not revoke the session"
[ -z "$(cred_field refresh)" ] && pass "/logout removed the stored credential" || fail "credential still stored"
echo "all opencode 2 checks passed"
