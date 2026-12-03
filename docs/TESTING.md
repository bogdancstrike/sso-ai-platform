# Testing

The repository contains four end-to-end tests that exercise the real components (no mocks): the API path, the Open WebUI path, the real opencode TUI, and an offline client installation. All of them pass on the reference setup.

## Contents

- [Overview](#overview)
- [Prerequisites](#prerequisites)
- [scripts/e2e_test.py](#scriptse2e_testpy)
- [scripts/e2e_openwebui.py](#scriptse2e_openwebuipy)
- [scripts/e2e_opencode_tui.sh](#scriptse2e_opencode_tuish)
- [scripts/airgap_client_test.sh](#scriptsairgap_client_testsh)
- [Helpers](#helpers)
- [Manual checks](#manual-checks)
- [Recommended order](#recommended-order)

## Overview

| Test | Proves | Runtime |
|---|---|---|
| `scripts/e2e_test.py` | Keycloak auth code + PKCE login works; LiteLLM accepts the Keycloak token for models and chat; refresh works; tampered and random credentials are rejected | ~10-60 s |
| `scripts/e2e_openwebui.py` | Open WebUI login through Keycloak (with PKCE); models visible via LiteLLM; chat with token forwarding; skills mirrored | ~10-60 s |
| `scripts/e2e_opencode_tui.sh` | The real opencode TUI end to end: login hint, locked model list, logged-out refusal, `/login`, answer, skill use, `/logout`, skills synced | 2-6 min |
| `scripts/airgap_client_test.sh` | The client can be installed and used with no internet access, from the offline bundle only | 3-8 min |

Runtimes depend mostly on model speed (GPU vs CPU) and whether the model is already loaded.

## Prerequisites

- The stack is running and healthy (`docker compose ps -a`), with `skills-seed` completed.
- `python3` (standard library only) on the machine running the tests.
- The tests use `http://localhost:8080` and `http://localhost:4000` / `http://localhost:3000`, so run them on the server (or edit the constants at the top of the Python scripts).
- For the TUI test: opencode installed with `opencode/linux/install.sh` and on `PATH` (Linux).
- For the air-gap test: `airgap/dependencies/` populated by `python3 airgap/download_dependencies.py`.

## scripts/e2e_test.py

```bash
python3 scripts/e2e_test.py                                  # as admin/admin
python3 scripts/e2e_test.py --user user1 --password user1    # as a regular user
```

Steps:

1. Logs in to Keycloak through the authorization-code + PKCE flow of the `opencode` client, exactly like a browser: fetches the login page, submits the HTML form, catches the redirect to `http://127.0.0.1:19876/callback`, checks `state`, and exchanges the code with the `code_verifier`.
2. Checks that an offline refresh token was issued (`offline_access` in `scope`).
3. `GET /v1/models` on LiteLLM with the access token.
4. `POST /v1/chat/completions` with `qwen3.5-9b` ("What is the capital of France? One word.").
5. Refreshes the token (`grant_type=refresh_token`, what the opencode plugin does) and calls `/v1/models` again.
6. Sends a tampered token (last 4 characters changed): must be 401/403.
7. Sends `sk-not-a-real-key`: must be 400/401/403.

Expected output:

```text
[PASS] keycloak login (auth code + PKCE) user=user1 aud=['litellm', 'account'] roles=['default-roles-ai-platform', 'offline_access', 'uma_authorization', 'litellm-user']
[PASS] offline refresh token issued
[PASS] litellm /v1/models with keycloak token ['qwen3.5-9b']
[PASS] litellm chat completion 'Paris'
[PASS] refreshed token accepted
[PASS] tampered token rejected status=401
[PASS] random key rejected status=401

All checks passed.
```

The script exits 1 at the first `[FAIL]`. Afterwards the requests appear in the LiteLLM UI logs as `keycloak:<user>@opencode`.

## scripts/e2e_openwebui.py

```bash
python3 scripts/e2e_openwebui.py                                  # as admin/admin
KC_USER=user1 KC_PASSWORD=user1 python3 scripts/e2e_openwebui.py  # as a regular user
```

Steps:

1. `GET /oauth/oidc/login` must redirect to Keycloak on `localhost:8080` **with** a `code_challenge` (PKCE).
2. Submits the Keycloak form; must redirect to `/oauth/oidc/callback`.
3. Follows the callback; the Open WebUI session cookie `token` must be set.
4. `GET /api/v1/auths/` shows the logged-in user and role.
5. `GET /api/models` must contain `qwen3.5-9b` (proves model listing through LiteLLM and `BYPASS_MODEL_ACCESS_CONTROL` for non-admins).
6. `POST /api/chat/completions` (non-streaming) must succeed (proves `system_oauth` token forwarding to LiteLLM).
7. `GET /api/v1/skills/` must include `django-security` and `openspec` and at least 60 skills (proves the `skills-sync` mirror, visible to regular users).

Expected output (abridged):

```text
[PASS] open-webui redirects to keycloak
[PASS] keycloak login accepted http://localhost:3000/oauth/oidc/callback?...
[PASS] open-webui session established redirect=...
[PASS] logged-in user user1@example.com role=user
[PASS] models visible through LiteLLM ['qwen3.5-9b']
[PASS] chat completion via open-webui -> litellm '...'
[PASS] LiteLLM skills visible in Open WebUI 70 skills

All Open WebUI checks passed.
```

## scripts/e2e_opencode_tui.sh

```bash
scripts/e2e_opencode_tui.sh
KC_USER=user1 KC_PASSWORD=user1 scripts/e2e_opencode_tui.sh   # log in as another user
```

How it works:

- Removes any stored `ai-platform` credential from `auth.json` so the test starts logged out.
- Puts a fake `xdg-open` first on `PATH` that runs `scripts/headless_browser.py`, so when the plugin "opens the browser", the fake browser submits the Keycloak login form (`KC_USER`/`KC_PASSWORD`, default `admin`/`admin`) and follows the redirect to the plugin's loopback callback.
- Runs the real `opencode` binary in a pseudo-terminal (160x45) via `scripts/tui_driver.py` in a temporary working directory, and checks the screen text.

Steps and assertions:

| Step | Assertion |
|---|---|
| Start-up | Toast `Type /login to sign in with Keycloak` |
| `/models` | `Qwen3.5 9B` is listed; `Free` / `Big Pickle` (opencode's built-in free models) are **absent** |
| Ask "What is 2+2?" while logged out | `Not logged in. Type /login in opencode` (LiteLLM's 401 shown in the chat) |
| `/login` | `Logged in` |
| "What is the capital of France? Answer with one word." | `Paris` |
| "Load your Django security skill and give me two short recommendations from it." | `django-security` (the skill is loaded) |
| `/logout` | `Keycloak session revoked` |
| `opencode debug skill` | at least 60 skills located in `ai-platform-skills` |

Expected output:

```text
[PASS] expect /Type /login to sign in with Keycloak/
[PASS] expect /Qwen3.5 9B/
[PASS] absent /Free|Big Pickle/
[PASS] expect /Not logged in\. Type /login in opencode/
[PASS] expect /Logged in/
[PASS] expect /Paris/
[PASS] expect /django-security/
[PASS] expect /Keycloak session revoked/
[PASS] opencode sees 70 skills from LiteLLM
```

On a failed `expect`, the driver prints the last 3000 characters of the screen and exits 1. The test leaves you logged out.

## scripts/airgap_client_test.sh

```bash
scripts/airgap_client_test.sh
```

Proves that a workstation without internet can install and use the client from the offline bundle:

1. Creates a Docker network with `--internal` (no egress) named `ai-platform-offline-test` and connects `ai-platform-keycloak-1` (alias `keycloak`) and `ai-platform-litellm-1` (alias `litellm`) to it.
2. Starts a clean container from `ghcr.io/berriai/litellm:${LITELLM_TAG:-v1.108.0}` (any glibc image with python3 works as the "client machine") on that network only, with an empty home directory and the repository mounted read-only.
3. Inside it, forwards `127.0.0.1:8080` and `127.0.0.1:4000` to Keycloak and LiteLLM with a small Python TCP proxy, so the platform URLs are the same as on a workstation.
4. Proves there is no internet (`https://registry.npmjs.org` unreachable).
5. Runs `opencode/linux/install.sh --airgap` from a copy of the repository (opencode binary, plugins, plugin runtime with lock file, offline variables).
6. Runs the full `scripts/e2e_opencode_tui.sh` offline.
7. Cleans up the network and temporary files.

Expected output contains:

```text
--- 1. this container has no internet:
[PASS] https://registry.npmjs.org unreachable
--- 2. install from the air-gap bundle:
installed  /home/u/.config/opencode/plugins/ai-platform-auth.ts
...
installed  /home/u/.opencode/bin/opencode (1.19.6)
installed  plugin runtime packages -> /home/u/.config/opencode (offline)
...
--- 3. opencode TUI end-to-end (offline):
[PASS] expect /Type /login to sign in with Keycloak/
...
[PASS] opencode sees 70 skills from LiteLLM
```

This test is what caught the offline hang caused by a missing `package-lock.json` ([TROUBLESHOOTING.md](TROUBLESHOOTING.md#opencode-hangs-on-start-up-offline)).

## Helpers

| Script | Purpose |
|---|---|
| `scripts/tui_driver.py <workdir> <step>...` | Runs `opencode` in a pty. Steps: `type:<text>`, `key:enter|esc|tab`, `wait:<seconds>`, `expect:<regex>[@timeout]`, `mark:`, `absent:<regex>` (since the last mark). Answers cursor-position queries so the TUI does not stall. |
| `scripts/headless_browser.py <url>` | Fake browser: submits the Keycloak login form (`KC_USER`/`KC_PASSWORD`) and follows the redirect to the loopback callback. Used as `xdg-open`. |

## Manual checks

Tool calling through LiteLLM (verified: the model returns `tool_calls` for `get_weather`):

```bash
curl -s http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer sk-ai-platform-master-key" -H "Content-Type: application/json" -d '{
  "model": "qwen3.5-9b",
  "messages": [{"role": "user", "content": "What is the weather in Bucharest?"}],
  "tools": [{"type": "function", "function": {"name": "get_weather", "description": "Get the weather for a city",
             "parameters": {"type": "object", "properties": {"city": {"type": "string"}}, "required": ["city"]}}}]
}' | python3 -c "import json,sys; print(json.load(sys.stdin)['choices'][0]['message'].get('tool_calls'))"
```

Spec-driven development enforcement in opencode (logged in, in an empty project directory): ask "Add a /version endpoint" to a small app. Expected: opencode loads the `openspec` skill, creates `openspec/changes/<id>/proposal.md`, `tasks.md` and a spec delta, asks for approval, and leaves the source file (for example `app.py`) untouched until you approve. `/spec <request>` (and `/specs`, `/openspec`, `/openspecs`) must start the same workflow. See [OPENCODE.md](OPENCODE.md#spec-driven-development-enforcement).

Placeholder key:

```bash
curl -s http://localhost:4000/v1/models -H "Authorization: Bearer login-required"
# 401 ... "Not logged in. Type /login in opencode to sign in with Keycloak."
```

Browser checks: the Keycloak login page in dark and light mode, "Remember me", and the LiteLLM UI **Logs** page showing `keycloak:<user>@opencode` and `keycloak:<user>@open-webui`.

## Recommended order

After installation or an upgrade:

1. `python3 scripts/e2e_test.py` and `python3 scripts/e2e_test.py --user user1 --password user1`
2. `KC_USER=user1 KC_PASSWORD=user1 python3 scripts/e2e_openwebui.py`
3. `scripts/e2e_opencode_tui.sh` (on a workstation with the client installed)
4. `scripts/airgap_client_test.sh` (when preparing an offline rollout)
