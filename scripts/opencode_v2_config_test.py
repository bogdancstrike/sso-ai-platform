#!/usr/bin/env python3
"""Checks the installed opencode 2 platform configuration as opencode itself resolves it.

Reads `opencode debug agents` (each agent's final permission rules: built-in defaults, then the agent's
own rules, then opencode.json "permissions", then agents.<id>.permissions) and `opencode debug config`,
and evaluates the rules exactly like opencode: the LAST matching rule wins, `*` matches any text
(including "/"), no match = "ask". Works for the Linux and the Windows install (paths are normalized).

Usage: python3 scripts/opencode_v2_config_test.py      (exit code 1 on any failure)
"""
import json, re, subprocess, sys

failed = 0


def check(name, ok, detail=""):
    global failed
    print(f"[{'PASS' if ok else 'FAIL'}] {name}" + (f" - {detail}" if not ok and detail else ""))
    failed += 0 if ok else 1


def opencode(*args):
    return subprocess.run(["opencode", *args], capture_output=True, text=True, check=True).stdout


def wildcard(text, pattern):  # same as opencode's Wildcard.match
    rx = re.escape(pattern.replace("\\", "/")).replace(r"\*", ".*").replace(r"\?", ".")
    if rx.endswith(r"\ .*"):
        rx = rx[:-4] + "( .*)?"
    return re.fullmatch(rx, text.replace("\\", "/"), re.S) is not None


POLICIES = []  # filled below from `opencode debug config`


def effect(rules, action, resource):
    # managed policies first: a "tool.use" deny on "<action>:<resource>" cannot be overridden by any permission
    for p in reversed(POLICIES):
        if p["action"] == "tool.use" and wildcard(f"{action}:{resource}", p["resource"]):
            if p["effect"] == "deny":
                return "deny"
            break
    for r in reversed(rules):
        if wildcard(action, r["action"]) and wildcard(resource, r["resource"]):
            return r["effect"]
    return "ask"


cfg = {}
for entry in json.loads(opencode("debug", "config")):
    cfg.update(entry.get("info", {}))
POLICIES.extend(cfg.get("policies", []))
agents = {a["id"]: a.get("permissions", []) for a in json.loads(opencode("debug", "agents"))}
build, plan, general = agents["build"], agents["plan"], agents["general"]

# reads are allowed without asking
for action, resource in [("read", "src/app.py"), ("glob", "**/*.ts"), ("grep", "TODO"), ("skill", "openspec"), ("question", "*")]:
    check(f"build: {action} {resource} -> allow", effect(build, action, resource) == "allow", effect(build, action, resource))
# secrets still ask, examples do not
check("build: read /repo/.env -> ask", effect(build, "read", "/repo/.env") == "ask")
check("build: read config/.env.production -> ask", effect(build, "read", "config/.env.production") == "ask")
check("build: read .env.example -> allow", effect(build, "read", ".env.example") == "allow")
# every change asks
for action, resource in [("edit", "src/app.py"), ("edit", "openspec/changes/x/proposal.md"), ("shell", "rm -rf build"),
                         ("shell", "git push"), ("external_directory", "/etc/*"), ("subagent", "general"),
                         ("some_mcp_tool", "*")]:
    check(f"build: {action} {resource} -> ask", effect(build, action, resource) == "ask", effect(build, action, resource))
# no internet
for action in ("webfetch", "websearch", "browser"):
    check(f"build: {action} -> deny", effect(build, action, "https://example.com") == "deny")
# subagents follow the same rules
check("general (subagent): edit -> ask", effect(general, "edit", "src/app.py") == "ask")
check("general (subagent): webfetch -> deny", effect(general, "webfetch", "https://example.com") == "deny")
# plan agent stays read-only
check("plan: edit src/app.py -> deny", effect(plan, "edit", "src/app.py") == "deny")
check("plan: edit its plan file -> allow", effect(plan, "edit", "C:\\Users\\dev\\.opencode\\plan\\p.md") == "allow" and effect(plan, "edit", "/home/dev/.opencode/plan/p.md") == "allow")
check("plan: shell -> ask", effect(plan, "shell", "ls") == "ask")

check("compaction: auto, background, keep 30000 tokens, buffer 15%",
      cfg.get("compaction") == {"auto": True, "background": True, "keep": {"tokens": 30000}, "buffer": "15%"}, str(cfg.get("compaction")))
pol = [(p["action"], p["resource"], p["effect"]) for p in cfg.get("policies", [])]
check("policies: only the ai-platform provider", ("provider.use", "*", "deny") in pol and ("provider.use", "ai-platform", "allow") in pol)
check("policies: only the ai-platform integration can be connected", ("integration.connect", "*", "deny") in pol and ("integration.connect", "ai-platform", "allow") in pol)
check("policies: web search off", ("websearch.use", "*", "deny") in pol)
check("policies: internet tools removed (tool.use deny webfetch/websearch/browser)",
      all(("tool.use", f"{t}:*", "deny") in pol for t in ("webfetch", "websearch", "browser")))
check("no /spec commands", not cfg.get("commands"), str(cfg.get("commands")))
check("share disabled, updates disabled, automations off", cfg.get("share") == "disabled" and cfg.get("update") == "disable" and cfg.get("automations") is False)
models = sorted(opencode("models").split())
expected = sorted(f"ai-platform/{m}" for m in cfg.get("providers", {}).get("ai-platform", {}).get("models", {}))
check(f"models: only the platform models ({', '.join(expected)})", bool(expected) and models == expected, str(models))

print(f"\n{failed} check(s) failed" if failed else "\nall config checks passed")
sys.exit(1 if failed else 0)
