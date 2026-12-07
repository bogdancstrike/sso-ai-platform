#!/usr/bin/env bash
# AI Platform - opencode 2 client installer (Linux / macOS)
#
# Installs into the global opencode config (~/.config/opencode, or $XDG_CONFIG_HOME/opencode):
#   plugins/ai-platform/server.ts      Keycloak login (integration "ai-platform", PKCE) + refresh/revoke,
#                                      skills sync from LiteLLM, OpenSpec edit guard
#   plugins/ai-platform/tui.tsx        /login and /logout dialogs (loaded automatically with server.ts; uses account.ts)
#   plugins/ai-platform/settings.json  Keycloak issuer + LiteLLM URL for the plugin
#   ai-platform-rules.md               platform rules, added to "instructions"
#   opencode.json                      provider "ai-platform" merged in (existing settings kept, backup made)
# Removes the opencode 1.x platform files (plugins/ai-platform-auth.ts, tui-plugins/ai-platform-login.ts) if present:
# opencode 2 would try to load the old plugin and fail.
#
#   --with-binaries   also install opencode 2 from ../../../airgap/dependencies/opencode-v2
#   --airgap          --with-binaries + offline environment (no model catalog / free models / self-update)
#
# Usage: ./install.sh [--with-binaries | --airgap]
#        env LITELLM_URL (default: the baseURL in opencode.json next to this script, without /v1), KEYCLOAK_ISSUER (default http://localhost:8080/realms/ai-platform)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/opencode"
STAMP="$(date +%Y%m%d%H%M%S)"
command -v python3 >/dev/null || { echo "python3 is required by this installer" >&2; exit 1; }
SHIPPED_URL="$(python3 -c 'import json,re,sys; print(re.sub(r"/v1/?$", "", json.load(open(sys.argv[1]))["providers"]["ai-platform"]["settings"]["baseURL"].rstrip("/")))' "$HERE/opencode.json")"
LITELLM_URL="${LITELLM_URL:-$SHIPPED_URL}"
KEYCLOAK_ISSUER="${KEYCLOAK_ISSUER:-http://localhost:8080/realms/ai-platform}"
DEPS="$HERE/../../../airgap/dependencies"
MODE="${1:-}"   # "" | --with-binaries | --airgap

# 1. opencode binary (air-gap bundle) -------------------------------------------------------------
if [[ "$MODE" == "--with-binaries" || "$MODE" == "--airgap" ]]; then
  BIN="$HOME/.opencode/bin"; mkdir -p "$BIN"
  OC="$DEPS/opencode-v2/opencode-linux-x64.tgz"
  grep -q avx2 /proc/cpuinfo 2>/dev/null || OC="$DEPS/opencode-v2/opencode-linux-x64-baseline.tgz"
  TMP="$(mktemp -d)"; tar -xzf "$OC" -C "$TMP"
  install -m 755 "$TMP/package/bin/opencode" "$BIN/opencode"; rm -rf "$TMP"
  echo "installed  $BIN/opencode ($("$BIN/opencode" --version 2>/dev/null))"
  export PATH="$BIN:$PATH"
fi

# 2. require opencode 2 ---------------------------------------------------------------------------
if command -v opencode >/dev/null; then
  VER="$(opencode --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
  if [[ "${VER%%.*}" != "2" ]]; then
    echo "error: opencode ${VER:-?} found; this client needs opencode 2." >&2
    echo "       Install it:  curl -fsSL https://opencode.ai/v2/install | bash   (or use ../../v1 for opencode 1.x)" >&2
    exit 1
  fi
else
  echo "note       opencode is not on PATH yet; install opencode 2 (curl -fsSL https://opencode.ai/v2/install | bash)"
fi

# 3. plugin + rules ---------------------------------------------------------------------------------
mkdir -p "$CFG_DIR/plugins" "$CACHE_DIR/ai-platform-skills"
rm -f "$CFG_DIR/plugins/ai-platform-auth.ts" "$CFG_DIR/tui-plugins/ai-platform-login.ts"   # opencode 1.x leftovers
rm -rf "$CFG_DIR/plugins/ai-platform"
cp -R "$HERE/plugins/ai-platform" "$CFG_DIR/plugins/ai-platform"
python3 - "$CFG_DIR/plugins/ai-platform/settings.json" "$KEYCLOAK_ISSUER" "$LITELLM_URL" <<'PY'
import json, sys
path, issuer, litellm = sys.argv[1:4]
json.dump({"issuer": issuer.rstrip("/"), "litellmUrl": litellm.rstrip("/")}, open(path, "w"), indent=2)
PY
cp "$HERE/ai-platform-rules.md" "$CFG_DIR/ai-platform-rules.md"
echo "installed  $CFG_DIR/plugins/ai-platform (server.ts, tui.tsx, account.ts, settings.json)"

# 4. opencode.json ----------------------------------------------------------------------------------
DST="$CFG_DIR/opencode.json"
[[ -f "$DST" ]] && cp "$DST" "$DST.bak.$STAMP" || echo '{}' > "$DST"
python3 - "$DST" "$HERE/opencode.json" "$LITELLM_URL" "$CACHE_DIR/ai-platform-skills" "$CFG_DIR/ai-platform-rules.md" <<'PY'
import json, sys
dst_path, src_path, litellm, skills_dir, rules = sys.argv[1:6]
dst, src = json.load(open(dst_path)), json.load(open(src_path))
# drop this platform's opencode 1.x keys (opencode 2 uses "providers", "policies", "commands", ...)
dst.get("provider", {}).pop("ai-platform", None)
if not dst.get("provider"):
    dst.pop("provider", None)
if dst.get("enabled_providers") == ["ai-platform"]:
    dst.pop("enabled_providers")
if str(dst.get("small_model", "")).startswith("ai-platform/"):
    dst.pop("small_model")
if isinstance(dst.get("skills"), dict):            # v1 {"paths": [...], "urls": [...]} -> v2 list
    dst["skills"] = list(dst["skills"].get("paths", [])) + list(dst["skills"].get("urls", []))
dst.get("providers", {}).pop("ai-platform", None)  # the platform owns its provider: replace it wholesale
for name in ("spec", "specs", "openspec", "openspecs"):  # /spec commands of earlier platform versions
    for key in ("commands", "command"):
        if "openspec" in str(dst.get(key, {}).get(name, {}).get("template", "")):
            dst[key].pop(name)
for key in ("commands", "command"):
    if key in dst and not dst[key]:
        dst.pop(key)
def merge(a, b):
    for k, v in b.items():
        if isinstance(v, dict) and isinstance(a.get(k), dict):
            merge(a[k], v)
        elif isinstance(v, list) and isinstance(a.get(k), list):
            a[k] = a[k] + [x for x in v if x not in a[k]]
        else:
            a[k] = v
    return a
out = merge(dst, src)
out["providers"]["ai-platform"]["settings"]["baseURL"] = litellm.rstrip("/") + "/v1"
for key, value in (("skills", skills_dir), ("instructions", rules)):
    out.setdefault(key, [])
    if value not in out[key]:
        out[key].append(value)
json.dump(out, open(dst_path, "w"), indent=2)
PY
echo "merged     $DST (backup: opencode.json.bak.$STAMP)"

# 5. offline environment ----------------------------------------------------------------------------
if [[ "$MODE" == "--airgap" ]]; then
  ENVF="$CFG_DIR/airgap.env"
  cat > "$ENVF" <<'ENV'
export OPENCODE_DISABLE_MODELS_FETCH=1
export OPENCODE_DISABLE_FREE_MODELS=1
export OPENCODE_DISABLE_AUTOUPDATE=1
ENV
  if ! grep -q "opencode/airgap.env" "$HOME/.bashrc" 2>/dev/null; then
    printf '\n# AI Platform: opencode offline settings + binaries\n[ -f "%s" ] && . "%s"\nexport PATH="$HOME/.opencode/bin:$PATH"\n' "$ENVF" "$ENVF" >> "$HOME/.bashrc"
  fi
  # shellcheck disable=SC1090
  . "$ENVF"
  echo "configured $ENVF (sourced from ~/.bashrc; open a new shell)"
fi

# 6. opencode 2 runs plugins in a shared background service: restart it so it loads the new plugin/config.
if command -v opencode >/dev/null && opencode service status 2>/dev/null | grep -q "^http"; then
  opencode service restart >/dev/null 2>&1 && echo "restarted  opencode background service" || true
fi

cat <<EOF

Done. Start opencode and type /login - your browser opens the AI Platform (Keycloak) login page.
  /logout       sign out (revokes the Keycloak session)
  CLI login:    opencode auth login ai-platform        CLI logout: opencode auth logout ai-platform
Keycloak issuer: $KEYCLOAK_ISSUER     LiteLLM: $LITELLM_URL
(re-run with KEYCLOAK_ISSUER=... LITELLM_URL=... to change them)
EOF
