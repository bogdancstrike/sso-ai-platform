#!/usr/bin/env bash
# AI Platform - opencode client installer (Linux / macOS)
#
# Installs into the global opencode config (~/.config/opencode, or $XDG_CONFIG_HOME/opencode):
#   plugins/ai-platform-auth.ts      server plugin: Keycloak login (PKCE) + token refresh
#   tui-plugins/ai-platform-login.ts TUI plugin: /login and /logout slash commands
#   opencode.json                    provider "ai-platform" merged in (existing settings kept, backup made)
#   tui.json                         TUI plugin registered (existing settings kept, backup made)
# Air-gapped: plugin runtime packages come from ../../../airgap/dependencies/npm (no npm needed);
#             --with-binaries also installs opencode from ../../../airgap/dependencies/opencode;
#             --airgap = --with-binaries + offline environment (no model catalog / LSP download / self-update).
#
# Usage: ./install.sh [--with-binaries | --airgap]   (env KEYCLOAK_ISSUER / LITELLM_URL to point at another deployment)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
STAMP="$(date +%Y%m%d%H%M%S)"
LITELLM_URL="${LITELLM_URL:-http://localhost:4000}"
command -v python3 >/dev/null || { echo "python3 is required by this installer" >&2; exit 1; }

mkdir -p "$CFG_DIR/plugins" "$CFG_DIR/tui-plugins"
cp "$HERE/plugins/ai-platform-auth.ts" "$CFG_DIR/plugins/ai-platform-auth.ts"
cp "$HERE/tui-plugins/ai-platform-login.ts" "$CFG_DIR/tui-plugins/ai-platform-login.ts"
cp "$HERE/ai-platform-rules.md" "$CFG_DIR/ai-platform-rules.md"
echo "installed  $CFG_DIR/plugins/ai-platform-auth.ts"
echo "installed  $CFG_DIR/tui-plugins/ai-platform-login.ts"

merge_json() { # merge_json <target> <source> [baseURL]
  local dst="$1" src="$2"
  [[ -f "$dst" ]] && cp "$dst" "$dst.bak.$STAMP" || echo '{}' > "$dst"
  python3 - "$dst" "$src" "$LITELLM_URL" <<'PY'
import json, sys
dst_path, src_path, litellm = sys.argv[1:4]
dst, src = json.load(open(dst_path)), json.load(open(src_path))
def merge(a, b):
    for k, v in b.items():
        if isinstance(v, dict) and isinstance(a.get(k), dict):
            merge(a[k], v)
        elif isinstance(v, list) and isinstance(a.get(k), list):
            a[k] = a[k] + [x for x in v if x not in a[k]]
        else:
            a[k] = v
    return a
# the platform owns the "ai-platform" provider: replace it wholesale (drops models that no longer exist)
if "ai-platform" in src.get("provider", {}):
    dst.setdefault("provider", {}).pop("ai-platform", None)
out = merge(dst, src)
prov = out.get("provider", {}).get("ai-platform")
if prov:
    prov["options"]["baseURL"] = litellm.rstrip("/") + "/v1"
    # skills are synced from LiteLLM into this cache folder by the plugin
    import os
    cache = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "opencode", "ai-platform-skills")
    os.makedirs(cache, exist_ok=True)
    paths = out.setdefault("skills", {}).setdefault("paths", [])
    if cache not in paths:
        paths.append(cache)
    # platform rules (spec-driven development) are always part of the system prompt
    rules = os.path.join(os.path.dirname(dst_path), "ai-platform-rules.md")
    instr = out.setdefault("instructions", [])
    if rules not in instr:
        instr.append(rules)
json.dump(out, open(dst_path, "w"), indent=2)
PY
  echo "merged     $dst (backup: $(basename "$dst").bak.$STAMP)"
}
merge_json "$CFG_DIR/opencode.json" "$HERE/opencode.json"
merge_json "$CFG_DIR/tui.json" "$HERE/tui.json"

DEPS="$HERE/../../../airgap/dependencies"
MODE="${1:-}"   # "" | --with-binaries | --airgap (= binaries + offline environment)

# Air-gap (optional): opencode from the bundle into ~/.opencode/bin
if [[ "$MODE" == "--with-binaries" || "$MODE" == "--airgap" ]]; then
  BIN="$HOME/.opencode/bin"; mkdir -p "$BIN"
  OC="$DEPS/opencode/opencode-linux-x64.tar.gz"
  grep -q avx2 /proc/cpuinfo 2>/dev/null || OC="$DEPS/opencode/opencode-linux-x64-baseline.tar.gz"
  tar -xzf "$OC" -C "$BIN" && chmod +x "$BIN/opencode"
  echo "installed  $BIN/opencode ($("$BIN/opencode" --version 2>/dev/null))"
fi

# Air-gap: plugin runtime packages (@opencode-ai/plugin + deps) from the bundle into every opencode config dir.
# opencode skips its npm install only when package-lock.json covers package.json, so all three files are seeded.
seed_runtime() { # seed_runtime <dir>
  local dir="$1" tmp
  tmp="$(mktemp -d)"
  tar -xzf "$DEPS/npm/opencode-config-node_modules.tar.gz" -C "$tmp"
  mkdir -p "$dir/node_modules"
  cp -R "$tmp/node_modules/." "$dir/node_modules/"
  if python3 - "$dir/package.json" <<'PY'
import json, os, sys
p = sys.argv[1]
deps = json.load(open(p)).get("dependencies", {}) if os.path.exists(p) else {}
sys.exit(0 if set(deps) <= {"@opencode-ai/plugin"} else 1)
PY
  then
    cp "$tmp/package.json" "$tmp/package-lock.json" "$dir/"
    echo "installed  plugin runtime packages -> $dir (offline)"
  else
    echo "note       $dir/package.json has extra dependencies; node_modules seeded, lock file left untouched"
  fi
  rm -rf "$tmp"
}
if [[ -f "$DEPS/npm/opencode-config-node_modules.tar.gz" ]]; then
  seed_runtime "$CFG_DIR"
  [[ -d "$HOME/.opencode" ]] && seed_runtime "$HOME/.opencode"
fi

# Air-gap: tell opencode not to try the internet (model catalog, LSP downloads, self-update).
if [[ "$MODE" == "--airgap" ]]; then
  ENVF="$CFG_DIR/airgap.env"
  cat > "$ENVF" <<'ENV'
export OPENCODE_DISABLE_MODELS_FETCH=1
export OPENCODE_DISABLE_LSP_DOWNLOAD=1
export OPENCODE_DISABLE_AUTOUPDATE=1
ENV
  if ! grep -q "opencode/airgap.env" "$HOME/.bashrc" 2>/dev/null; then
    printf '\n# AI Platform: opencode offline settings + binaries\n[ -f "%s" ] && . "%s"\nexport PATH="$HOME/.opencode/bin:$PATH"\n' "$ENVF" "$ENVF" >> "$HOME/.bashrc"
  fi
  echo "configured $ENVF (sourced from ~/.bashrc; open a new shell)"
fi

cat <<EOF

Done. Start opencode and type /login - your browser opens the AI Platform (Keycloak) login page.
  /logout       sign out (revokes the Keycloak session)
  CLI login:    opencode auth login -p ai-platform
Keycloak issuer: ${KEYCLOAK_ISSUER:-http://localhost:8080/realms/ai-platform} (export KEYCLOAK_ISSUER to change)
EOF
