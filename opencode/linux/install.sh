#!/usr/bin/env bash
# Install the Keycloak login plugin + LiteLLM provider into the user's global opencode config.
#   ~/.config/opencode/plugins/keycloak-litellm.ts   (auto-loaded by opencode)
#   ~/.config/opencode/opencode.json                 (provider "litellm-sso" merged in, backup kept)
# Existing providers/settings are preserved; only the keys from opencode/opencode.json are merged.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
mkdir -p "$CFG_DIR/plugins"

mkdir -p "$CFG_DIR/tui-plugins"
cp "$HERE/plugins/keycloak-litellm.ts" "$CFG_DIR/plugins/keycloak-litellm.ts"
cp "$HERE/tui-plugins/keycloak-login.ts" "$CFG_DIR/tui-plugins/keycloak-login.ts"
echo "installed server plugin -> $CFG_DIR/plugins/keycloak-litellm.ts"
echo "installed TUI plugin    -> $CFG_DIR/tui-plugins/keycloak-login.ts (/login, /logout)"

# Register the TUI plugin in tui.json (keeps existing settings).
TUI="$CFG_DIR/tui.json"
[[ -f "$TUI" ]] && cp "$TUI" "$TUI.bak.$(date +%Y%m%d%H%M%S)" || echo '{"$schema": "https://opencode.ai/tui.json"}' > "$TUI"
python3 - "$TUI" <<'PY'
import json, sys
p = sys.argv[1]; c = json.load(open(p))
spec = "./tui-plugins/keycloak-login.ts"
c["plugin"] = [x for x in c.get("plugin", []) if x != spec] + [spec]
json.dump(c, open(p, "w"), indent=2)
PY
echo "registered TUI plugin in $TUI"

CFG="$CFG_DIR/opencode.json"
if [[ -f "$CFG" ]]; then
  cp "$CFG" "$CFG.bak.$(date +%Y%m%d%H%M%S)"
else
  echo '{}' > "$CFG"
fi
python3 - "$CFG" "$HERE/opencode.json" <<'PY'
import json, sys
dst_path, src_path = sys.argv[1], sys.argv[2]
dst, src = json.load(open(dst_path)), json.load(open(src_path))
def merge(a, b):
    for k, v in b.items():
        a[k] = merge(a.get(k, {}), v) if isinstance(v, dict) and isinstance(a.get(k), dict) else v
    return a
json.dump(merge(dst, src), open(dst_path, "w"), indent=2)
PY
echo "merged provider 'litellm-sso' -> $CFG (backup kept next to it)"
echo
echo "Next: run 'opencode' and type /login (browser opens Keycloak, log in as admin/admin). /logout to sign out."
echo "  or: opencode auth login -p litellm-sso"
