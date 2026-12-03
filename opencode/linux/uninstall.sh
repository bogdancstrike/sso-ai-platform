#!/usr/bin/env bash
# AI Platform - remove the opencode client integration (Linux / macOS).
# Removes the two plugins, the "ai-platform" provider, the TUI plugin entry and the stored credential.
set -euo pipefail
CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/opencode"
rm -f "$CFG_DIR/plugins/ai-platform-auth.ts" "$CFG_DIR/tui-plugins/ai-platform-login.ts" "$CFG_DIR/ai-platform-rules.md"
python3 - "$CFG_DIR/opencode.json" "$CFG_DIR/tui.json" "$DATA_DIR/auth.json" <<'PY'
import json, os, sys
cfg, tui, auth = sys.argv[1:4]
def edit(path, fn):
    if os.path.exists(path):
        d = json.load(open(path)); fn(d); json.dump(d, open(path, "w"), indent=2)
def cfg_fn(d):
    d.get("provider", {}).pop("ai-platform", None)
    if d.get("enabled_providers") == ["ai-platform"]:
        d.pop("enabled_providers")
    sk = d.get("skills", {})
    sk["paths"] = [p for p in sk.get("paths", []) if not p.rstrip("/").endswith("ai-platform-skills")]
    if not sk.get("paths"):
        d.pop("skills", None)
    d["instructions"] = [i for i in d.get("instructions", []) if not i.endswith("ai-platform-rules.md")]
    if not d["instructions"]:
        d.pop("instructions")
    for k in ("model", "small_model"):
        if str(d.get(k, "")).startswith("ai-platform/"):
            d.pop(k)
edit(cfg, cfg_fn)
edit(tui, lambda d: d.__setitem__("plugin", [p for p in d.get("plugin", []) if "ai-platform-login" not in p]))
edit(auth, lambda d: d.pop("ai-platform", None))
PY
rm -rf "${XDG_CACHE_HOME:-$HOME/.cache}/opencode/ai-platform-skills"
echo "AI Platform opencode integration removed."
