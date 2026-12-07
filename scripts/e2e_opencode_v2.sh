#!/usr/bin/env bash
# End-to-end auth test of the opencode 2 client (opencode/v2) against the running stack:
#   1. plugin test with fake opencode contexts (scripts/opencode_v2_plugin_test.ts): login, refresh, revoke, guard
#   2. TUI: logged out -> the model is refused with the /login hint; /login (Keycloak via a headless fake
#      browser) -> one question is answered; /logout -> Keycloak session revoked, credential removed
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
refresh_status() { # HTTP status of a refresh_token grant with the given token (400 = revoked)
  curl -s -o /dev/null -w '%{http_code}' -d client_id=opencode -d grant_type=refresh_token \
    --data-urlencode "refresh_token=$1" "$KC/protocol/openid-connect/token"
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

echo "== 2. TUI: logged out -> refused, /login -> answered, /logout -> revoked"
logout_all
PATH="$FAKEBIN:$PATH" python3 scripts/tui_driver.py "$WORK" \
  "expect:Type /login to sign in with Keycloak@30" \
  "type:What is 2+2?" "key:enter" "expect:Not logged in\. Type /login in opencode@60" \
  "type:/login" "wait:1.5" "key:enter" "expect:Logged in@60" \
  "type:What is the capital of France? Answer with one word." "key:enter" "expect:Paris@180"
RT="$(cred_field refresh)"
PATH="$FAKEBIN:$PATH" python3 scripts/tui_driver.py "$WORK" "type:/logout" "wait:1.5" "key:enter" "expect:Keycloak session revoked@30"
[ -n "$RT" ] && [ "$(refresh_status "$RT")" = 400 ] && pass "/logout revoked the Keycloak session" || fail "/logout did not revoke the session"
[ -z "$(cred_field refresh)" ] && pass "/logout removed the stored credential" || fail "credential still stored"
echo "all opencode 2 checks passed"
