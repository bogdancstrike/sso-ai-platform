#!/usr/bin/env bash
# Test of the Windows opencode 2 installer scripts (opencode/v2/windows/*.ps1) on Linux with PowerShell 7:
# install.ps1 (twice, over an opencode 1.x config) -> logged out refused -> login -> one answer ->
# uninstall.ps1 revokes the Keycloak session and removes only the platform's settings.
# Runs in an isolated fake home (USERPROFILE / XDG_* dirs) with opencode's background service disabled there,
# so the real opencode setup is not touched. The plugin itself is OS-independent (tested by e2e_opencode_v2.sh).
# Requires: the stack running, opencode 2 on PATH, pwsh on PATH (or PWSH=/path/to/pwsh).
set -euo pipefail
cd "$(dirname "$0")/.."
PWSH="${PWSH:-pwsh}"
command -v "$PWSH" >/dev/null || { echo "pwsh not found (set PWSH=/path/to/pwsh)"; exit 1; }
T="$(mktemp -d)"; FAKEBIN="$(mktemp -d)"
trap 'rm -rf "$T" "$FAKEBIN"' EXIT
printf '#!/bin/sh\nexec python3 %s "$@" >/dev/null 2>&1\n' "$PWD/scripts/headless_browser.py" > "$FAKEBIN/xdg-open"
chmod +x "$FAKEBIN/xdg-open"
export LITELLM_URL="${LITELLM_URL:-http://localhost:4000}" USERPROFILE="$T" XDG_CONFIG_HOME="$T/.config" XDG_CACHE_HOME="$T/.cache" XDG_DATA_HOME="$T/.local/share" XDG_STATE_HOME="$T/.local/state"
CFG="$T/.config/opencode"; mkdir -p "$CFG/plugins" "$T/work"
fail() { echo "[FAIL] $*"; exit 1; }
pass() { echo "[PASS] $*"; }

# an opencode 1.x setup of this platform plus a user setting that must survive
echo '// v1 plugin' > "$CFG/plugins/ai-platform-auth.ts"
echo '{"provider":{"ai-platform":{"npm":"@ai-sdk/openai-compatible"}},"enabled_providers":["ai-platform"],"skills":{"paths":["/opt/team-skills"]},"shell":"/bin/zsh"}' > "$CFG/opencode.json"
opencode service set disabled true >/dev/null 2>&1   # private servers only, inside the fake home

"$PWSH" -NoProfile -File opencode/v2/windows/install.ps1 >/dev/null
"$PWSH" -NoProfile -File opencode/v2/windows/install.ps1 >/dev/null
[ -f "$CFG/plugins/ai-platform/server.ts" ] && [ -f "$CFG/plugins/ai-platform/tui.tsx" ] && [ -f "$CFG/plugins/ai-platform/account.ts" ] && [ -f "$CFG/plugins/ai-platform/settings.json" ] && pass "install.ps1 installed the plugin" || fail "plugin files"
[ ! -e "$CFG/plugins/ai-platform-auth.ts" ] && pass "opencode 1.x plugin removed" || fail "v1 plugin still there"
python3 - "$CFG/opencode.json" opencode/v2/windows/opencode.json <<'PY' && pass "opencode.json merged (v1 keys migrated, user settings kept, idempotent)" || fail "opencode.json"
import json, sys
d, shipped = json.load(open(sys.argv[1])), json.load(open(sys.argv[2]))
assert "provider" not in d and "enabled_providers" not in d, "v1 keys left"
assert d["shell"] == "/bin/zsh" and "/opt/team-skills" in d["skills"], "user settings lost"
assert d["policies"] == shipped["policies"] and d["permissions"] == shipped["permissions"], "list entries duplicated or reordered"
assert "commands" not in d
assert d["providers"]["ai-platform"]["settings"]["baseURL"] == "http://localhost:4000/v1"
PY
python3 scripts/opencode_v2_config_test.py || fail "resolved opencode configuration (Windows install)"

OUT="$(cd "$T/work" && opencode run "What is 2+2?" 2>&1 || true)"
grep -q "Not signed in to AI Platform" <<<"$OUT" && pass "logged out: inline sign-in notice with /login" || fail "logged out: $OUT"
OUT="$(PATH="$FAKEBIN:$PATH" script -qec "opencode auth login ai-platform --method keycloak" /dev/null 2>&1 || true)"
grep -aq "Connected to AI Platform" <<<"$OUT" && pass "Keycloak login" || fail "login"
OUT="$(cd "$T/work" && opencode run "What is the capital of France? Answer with one word." 2>&1)"
grep -q "Paris" <<<"$OUT" && pass "logged in: the model answers" || fail "answer: $OUT"

RT="$(python3 -c "import json,sqlite3,sys;print(json.loads(sqlite3.connect(sys.argv[1]).execute(\"select value from credential where integration_id='ai-platform'\").fetchone()[0])['refresh'])" "$T/.local/share/opencode/opencode.db")"
"$PWSH" -NoProfile -File opencode/v2/windows/uninstall.ps1 >/dev/null
CODE="$(curl -s -o /dev/null -w '%{http_code}' -d client_id=opencode -d grant_type=refresh_token --data-urlencode "refresh_token=$RT" "${KEYCLOAK_ISSUER:-http://localhost:8080/realms/ai-platform}/protocol/openid-connect/token")"
[ "$CODE" = 400 ] && pass "uninstall.ps1 revoked the Keycloak session" || fail "refresh token still valid (HTTP $CODE)"
python3 - "$CFG/opencode.json" <<'PY' && pass "uninstall.ps1 removed the platform settings only" || fail "opencode.json after uninstall"
import json, sys
d = json.load(open(sys.argv[1]))
for k in ("providers", "policies", "permissions", "commands", "instructions", "compaction", "agents"):
    assert k not in d, k
assert d["shell"] == "/bin/zsh" and d["skills"] == ["/opt/team-skills"]
PY
[ ! -e "$CFG/plugins/ai-platform" ] && pass "plugin removed" || fail "plugin still there"
echo "all Windows installer checks passed"
