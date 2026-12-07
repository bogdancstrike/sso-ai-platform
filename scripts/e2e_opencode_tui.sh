#!/usr/bin/env bash
# End-to-end test of the real opencode TUI: startup hint, /models lock-down, logged-out refusal,
# /login (Keycloak, via a headless fake browser), a real question, /logout.
# Requires: the stack running, opencode 1.x installed with opencode/v1/linux/install.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"; FAKEBIN="$(mktemp -d)"
trap 'rm -rf "$WORK" "$FAKEBIN"' EXIT
printf '#!/bin/sh\nexec python3 %s "$@" >/dev/null 2>&1\n' "$PWD/scripts/headless_browser.py" > "$FAKEBIN/xdg-open"
chmod +x "$FAKEBIN/xdg-open"
# start logged out
python3 - <<'PY'
import json, os
p = os.path.join(os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share")), "opencode", "auth.json")
if os.path.exists(p):
    d = json.load(open(p)); d.pop("ai-platform", None); json.dump(d, open(p, "w"))
PY
PATH="$FAKEBIN:$PATH" python3 scripts/tui_driver.py "$WORK" \
  "expect:Type /login to sign in with Keycloak@30" \
  "mark:" "type:/models" "wait:1.5" "key:enter" "expect:Qwen3.5 9B@15" "absent:Free|Big Pickle" "key:esc" \
  "type:What is 2+2?" "key:enter" "expect:Not logged in\. Type /login in opencode@60" \
  "type:/login" "wait:1.5" "key:enter" "expect:Logged in@60" \
  "type:What is the capital of France? Answer with one word." "key:enter" "expect:Paris@180" \
  "mark:" "type:Load your Django security skill and give me two short recommendations from it." "key:enter" "expect:django-security@300" \
  "type:/logout" "wait:1.5" "key:enter" "expect:Keycloak session revoked@30"
# skills come from LiteLLM: the plugin syncs them into opencode's skill folder
COUNT=$(opencode debug skill 2>/dev/null > "$WORK/skills.json"; python3 -c "import json,sys;print(sum(1 for s in json.load(open(sys.argv[1])) if 'ai-platform-skills' in s['location']))" "$WORK/skills.json")
if [ "$COUNT" -ge 60 ]; then echo "[PASS] opencode sees $COUNT skills from LiteLLM"; else echo "[FAIL] opencode sees $COUNT skills from LiteLLM"; exit 1; fi
