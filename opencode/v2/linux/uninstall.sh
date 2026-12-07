#!/usr/bin/env bash
# AI Platform - remove the opencode 2 client integration (Linux / macOS).
# Signs out (revokes the Keycloak session), removes the plugin, the "ai-platform" provider and its config entries.
# opencode itself is left installed (remove it with: opencode uninstall).
set -euo pipefail
CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/opencode"

# 1. sign out: revoke each ai-platform refresh token at Keycloak, then delete the credential from opencode
if command -v opencode >/dev/null; then
  opencode api GET /api/credential 2>/dev/null | python3 -c '
import json, os, sys, urllib.parse, urllib.request
cfg = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "opencode")
try:
    s = json.load(open(os.path.join(cfg, "plugins", "ai-platform", "settings.json")))
except Exception:
    s = {}
issuer = (os.environ.get("KEYCLOAK_ISSUER") or s.get("issuer") or "http://localhost:8080/realms/ai-platform").rstrip("/")
client = os.environ.get("KEYCLOAK_CLIENT_ID") or s.get("clientId") or "opencode"
try:
    data = json.load(sys.stdin)["data"]
except Exception:
    data = []
for c in data:
    if c.get("integrationID") != "ai-platform":
        continue
    v = c.get("value") or {}
    if v.get("type") == "oauth" and v.get("refresh"):
        body = urllib.parse.urlencode({"client_id": client, "token": v["refresh"], "token_type_hint": "refresh_token"}).encode()
        try:
            urllib.request.urlopen(f"{issuer}/protocol/openid-connect/revoke", body, timeout=10)
        except Exception as e:
            print(f"note: Keycloak revoke failed ({e})", file=sys.stderr)
    print(c["id"])
' | while read -r id; do
    opencode api DELETE "/api/credential/$id" >/dev/null 2>&1 && echo "signed out (Keycloak session revoked): $id"
  done
fi

# 2. files
rm -rf "$CFG_DIR/plugins/ai-platform" "$CACHE_DIR/ai-platform-skills"
rm -f "$CFG_DIR/ai-platform-rules.md" "$CFG_DIR/airgap.env"

# 3. opencode.json
python3 - "$CFG_DIR/opencode.json" "$(dirname "$0")/opencode.json" <<'PY'
import json, os, sys
p, shipped_path = sys.argv[1:3]
shipped = json.load(open(shipped_path)) if os.path.exists(shipped_path) else {}
if os.path.exists(p):
    d = json.load(open(p))
    d.get("providers", {}).pop("ai-platform", None)
    if not d.get("providers"):
        d.pop("providers", None)
    d["skills"] = [s for s in d.get("skills", []) if not str(s).rstrip("/").endswith("ai-platform-skills")]
    d["instructions"] = [i for i in d.get("instructions", []) if not str(i).endswith("ai-platform-rules.md")]
    # list entries the platform added (exactly the ones shipped in opencode.json)
    for key in ("policies", "permissions"):
        d[key] = [x for x in d.get(key, []) if x not in shipped.get(key, [])]
    if d.get("agents", {}).get("plan") == shipped.get("agents", {}).get("plan"):
        d.get("agents", {}).pop("plan", None)
    if d.get("compaction") == shipped.get("compaction"):
        d.pop("compaction", None)
    for k in ("skills", "instructions", "policies", "permissions"):
        if not d[k]:
            d.pop(k)
    if str(d.get("model", "")).startswith("ai-platform/"):
        d.pop("model")
    if str(d.get("agents", {}).get("title", {}).get("model", "")).startswith("ai-platform/"):
        d["agents"].pop("title")
    if "agents" in d and not d["agents"]:
        d.pop("agents")
    for name in ("spec", "specs", "openspec", "openspecs"):
        if "openspec" in str(d.get("commands", {}).get(name, {}).get("template", "")):
            d["commands"].pop(name)
    if "commands" in d and not d["commands"]:
        d.pop("commands")
    json.dump(d, open(p, "w"), indent=2)
PY
sed -i '/# AI Platform: opencode offline settings/,+2d' "$HOME/.bashrc" 2>/dev/null || true

# 4. reload the background service so the plugin is unloaded
if command -v opencode >/dev/null && opencode service status 2>/dev/null | grep -q "^http"; then
  opencode service restart >/dev/null 2>&1 || true
fi
echo "AI Platform opencode integration removed."
