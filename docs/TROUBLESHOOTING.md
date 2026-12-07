# Troubleshooting

Known problems, each with symptom, cause and fix. Most of them were met while building the platform; the fixes are already in the repository, so these entries mainly help when a setting is changed or a deployment differs.

## Contents

- [Diagnostics first](#diagnostics-first)
- [Identity (Keycloak)](#identity-keycloak)
  - [Realm changes are not applied](#realm-changes-are-not-applied)
  - [Token rejected: issuer mismatch](#token-rejected-issuer-mismatch)
  - [403 "User lacks the 'litellm-user' role"](#403-user-lacks-the-litellm-user-role)
- [Open WebUI](#open-webui)
  - [Open WebUI sign-in failed (401)](#open-webui-sign-in-failed-401)
  - [Open WebUI: regular users see no models](#open-webui-regular-users-see-no-models)
  - [Open WebUI skills missing](#open-webui-skills-missing)
- [LiteLLM](#litellm)
  - [LiteLLM UI Skills page is empty](#litellm-ui-skills-page-is-empty)
  - [LiteLLM UI SSO blocked for everyone](#litellm-ui-sso-blocked-for-everyone)
  - [User missing from the "another user" dropdown](#user-missing-from-the-another-user-dropdown)
- [Model (Ollama)](#model-ollama)
  - [qwen3.5 does not load](#qwen35-does-not-load)
  - [Prompt longer than the context length / compaction loop](#prompt-longer-than-the-context-length--compaction-loop)
  - [Slow responses](#slow-responses)
- [opencode](#opencode)
  - [Not logged in](#not-logged-in)
  - [Token expired or invalid](#token-expired-or-invalid)
  - [Code edits blocked by the openspec guard](#code-edits-blocked-by-the-openspec-guard)
  - [Free models visible](#free-models-visible)
  - [opencode hangs on start-up offline](#opencode-hangs-on-start-up-offline)
  - [grep/glob tools try to download ripgrep](#grepglob-tools-try-to-download-ripgrep)
  - [Copied to clipboard but nothing copied](#copied-to-clipboard-but-nothing-copied)
  - [Login on a remote machine](#login-on-a-remote-machine)
- [Air-gap installation](#air-gap-installation)

## Diagnostics first

```bash
docker compose ps -a
docker compose logs --tail 50 <service>          # keycloak, litellm, open-webui, ollama, skills-seed, skills-sync
docker compose exec ollama ollama ps             # model loaded, context, CPU/GPU split
curl -s http://localhost:8080/realms/ai-platform/.well-known/openid-configuration | python3 -m json.tool | grep issuer
python3 scripts/e2e_test.py                      # isolates the Keycloak -> LiteLLM path
```

Decode a token's claims (no verification) to compare `iss`, `aud`, `roles`:

```bash
python3 -c "import sys,json,base64; p=sys.argv[1].split('.')[1]; print(json.dumps(json.loads(base64.urlsafe_b64decode(p+'='*(-len(p)%4))),indent=1))" "$TOKEN"
```

## Identity (Keycloak)

### Realm changes are not applied

**Symptom:** you edited `keycloak/realm-ai-platform.json` (redirect URI, user, secret, lifetime, theme) and restarted, but nothing changed.

**Cause:** `start-dev --import-realm` skips the import when the realm already exists in the database.

**Fix:** apply the change in the admin console or with `kcadm.sh` ([KEYCLOAK.md](KEYCLOAK.md#admin-tasks)), or drop and re-import the realm with `scripts/reset-keycloak.sh` (deletes all Keycloak data, including hand-made users and sessions).

### Token rejected: issuer mismatch

**Symptom:** a valid-looking Keycloak token is treated as an unknown key by LiteLLM (generic 401 from LiteLLM's built-in auth instead of a Keycloak message), or Open WebUI / LiteLLM UI SSO fails after changing hostnames.

**Cause:** the token's `iss` is not exactly `KEYCLOAK_ISSUER`. The hook only claims tokens whose issuer matches; others go to the built-in key check.

**Fix:** make `KC_HOSTNAME` (plus `/realms/ai-platform`), LiteLLM's `KEYCLOAK_ISSUER` and the client's `KEYCLOAK_ISSUER` identical, and keep `KC_HOSTNAME_BACKCHANNEL_DYNAMIC=true`. See [INSTALLATION.md](INSTALLATION.md#hostnames-and-urls).

### 403 "User lacks the 'litellm-user' role"

**Cause:** the user has neither `litellm-user` nor `litellm-admin`.

**Fix:** `kcadm.sh add-roles -r ai-platform --uusername <user> --rolename litellm-user`, then log in again (opencode: wait for the next refresh or `/logout` + `/login`). Open WebUI refuses such users at login (`OAUTH_ALLOWED_ROLES`).

## Open WebUI

### Open WebUI sign-in failed (401)

**Symptom:** after the Keycloak login, Open WebUI shows "Sign-in ... failed ... 401" and Keycloak logs a PKCE error for client `open-webui`.

**Cause:** the `open-webui` Keycloak client requires PKCE (`pkce.code.challenge.method=S256`), and Open WebUI does not send a code challenge by default.

**Fix:** `OAUTH_CODE_CHALLENGE_METHOD: S256` in the `open-webui` service (already set). Also check that `OAUTH_CLIENT_SECRET` matches the client secret in Keycloak.

### Open WebUI: regular users see no models

**Symptom:** admins see `qwen3.5-9b`, regular users see an empty model list.

**Cause:** Open WebUI's own model access control hides models from non-admins unless granted per model.

**Fix:** `BYPASS_MODEL_ACCESS_CONTROL: "true"` (already set). LiteLLM authorises each request with the user's token, so access control belongs there.

### Open WebUI skills missing

**Check:** `docker compose logs --tail 5 skills-sync`.

- `sync failed: Open WebUI login via Keycloak failed` - wrong `SKILLS_SYNC_USER`/`SKILLS_SYNC_PASSWORD`, or the user lacks `litellm-admin`.
- `LiteLLM has 0 skills` - seed LiteLLM first (`docker compose up -d skills-seed`).
- Service not running - it starts only after `skills-seed` exited 0 and Open WebUI is healthy: `docker compose up -d skills-sync`.

Force a round: `docker compose run --rm -e SYNC_INTERVAL=0 skills-sync`.

## LiteLLM

### LiteLLM UI Skills page is empty

**Symptom:** `/v1/skills` and `/.well-known/skills/index.json` list the skills, but the admin UI **Skills** page is empty.

**Cause:** the UI page lists LiteLLM's Claude Code plugin **marketplace** (`/claude-code/plugins`), not the DB skills **store** (`/v1/skills`). Uploading to the store alone does not fill the page.

**Fix:** `scripts/seed_skills.py` registers every skill in both; run `docker compose up -d skills-seed` and check the `marketplace:` line of its log. See [LITELLM.md](LITELLM.md#skills-store-marketplace-and-public-index).

### LiteLLM UI SSO blocked for everyone

**Symptom:** "Login with SSO" fails for all users with a message about the user limit; password login works.

**Cause:** LiteLLM OSS allows SSO only while its user table has at most 5 rows. Every row counts (including `default_user_id` from password logins and every user who ever logged in via SSO).

**Fix:** delete unneeded users in the UI (**Internal Users**) or check them with `SELECT user_id, user_role FROM "LiteLLM_UserTable";` in the `litellm` database. Use password login for administration. API access is not affected.

### User missing from the "another user" dropdown

**Cause:** the dropdown lists only users in LiteLLM's database. Keycloak users who only use the API (opencode, Open WebUI) are not created there; they appear after their first UI SSO login. Their usage is still visible in the logs.

## Model (Ollama)

### qwen3.5 does not load

**Symptom:** `ollama pull qwen3.5:9b` or the first request fails with an unknown architecture / version error.

**Cause:** Qwen 3.5 requires Ollama 0.40 or newer.

**Fix:** keep `OLLAMA_TAG=0.40.19` (or newer) for both `ollama` and `ollama-pull`; for air-gapped servers make sure the bundle contains `images/ollama-0.40.19.tar.gz`.

### Prompt longer than the context length / compaction loop

**Symptom:** opencode reports `prompt is longer than the context length`, or keeps compacting the session without answering.

**Cause:** opencode's system prompt plus the skill list did not fit. With the original 328-skill set this was ~50k tokens, which overflowed a 32k context.

**Fix:** keep the three limits aligned at 64k: `OLLAMA_CONTEXT_LENGTH=65536`, `max_input_tokens: 65536` in `litellm/config.yaml`, `limit.context: 65536` in `opencode.json`. Keep the skill set moderate and `AI_PLATFORM_SKILL_DESCRIPTION_MAX` at 160 (descriptions shortened in opencode's copy). Verify with `docker compose exec ollama ollama ps` (`CONTEXT 65536`).

### Slow responses

`ollama ps` shows the CPU/GPU split. On a 10 GB GPU the 64k KV cache spills into RAM (~14% CPU), which is expected. A CPU-only deployment (`docker-compose.cpu.yml`) is much slower. If the GPU is not used at all, check `docker run --rm --gpus all ubuntu nvidia-smi` and the NVIDIA Container Toolkit.

## opencode

### Not logged in

**Symptom:** the footer shows "○ Not signed in · /login" and questions are answered with "Not signed in to AI Platform · Run /login" (opencode 1.x: "Not logged in. Type /login in opencode to sign in with Keycloak.").

**Cause:** no stored credential. **Fix:** `/login` (or `opencode auth login ai-platform`; opencode 1.x: `opencode auth login -p ai-platform`). If it persists after login: `opencode service restart`.

### Token expired or invalid

**Symptom:** "Your AI Platform session has expired · Run /login" or "AI Platform rejected the sign-in (...)" (opencode 1.x: "Keycloak token expired, log in again" or "Invalid Keycloak token: ...").

**Cause:** the refresh failed - the offline session ended (30 days after `/login`, or 30 days idle), `/logout`, admin ended the sessions, user disabled, realm reset, or the issuer in `~/.config/opencode/plugins/ai-platform/settings.json` (opencode 1.x: `KEYCLOAK_ISSUER`) points elsewhere. **Fix:** `/login`.

### Code edits blocked by the openspec guard

**Symptom:** a tool error "AI Platform policy (spec-driven development): editing code is blocked until you load the `openspec` skill ...".

**Cause:** intended. The plugin refuses `edit`/`write`/`patch` outside `openspec/` until the `openspec` skill was loaded in the session.

**Fix:** let the model load the skill and write the proposal. To switch the guard off: start the opencode service with `AI_PLATFORM_ENFORCE_OPENSPEC=0` (`opencode service restart` after setting it).

### Permission required for every edit or command

**Symptom:** opencode asks before each file change or shell command; `opencode run` reports "This non-interactive run cannot ask the user for permission".

**Cause:** intended. The production configuration allows reads only; edits, commands and files outside the project ask. See [OPENCODE.md](OPENCODE.md#permissions-what-the-agent-may-do-without-asking).

**Fix:** answer the prompt (**Always allow** saves the rule for that project), or allow specific safe commands in the repository's own `opencode.json`.

### Web fetch or search blocked

**Symptom:** "Blocked by configuration policy".

**Cause:** intended. `tool.use` policies remove the internet tools.

### Stale plugin after an update (opencode 2)

**Symptom:** `/login` missing or old behaviour after re-running the installer.

**Cause:** the shared opencode background service still runs the old plugin. **Fix:** `opencode service restart`.

### Free models visible

**Symptom:** `/models` lists opencode's built-in models (for example "Big Pickle" or other free models).

**Cause:** opencode 2: the `provider.use` policies are missing from `~/.config/opencode/opencode.json`. opencode 1.x: `enabled_providers` is missing or contains other providers.

**Fix:** re-run the installer (`opencode/v2/...` or `opencode/v1/...`) and check `opencode debug config`.

### opencode hangs on start-up offline

**Symptom:** on a machine without internet, opencode never finishes starting.

**Cause:** opencode installs `@opencode-ai/plugin` into its config directory with npm unless a `package-lock.json` covering `package.json` is present. Without the lock file it tries npm and hangs offline.

**Fix:** run the installer with the bundle present (`install.sh --airgap` / `install.ps1 -Airgap`); it seeds `node_modules`, `package.json` **and** `package-lock.json` into `~/.config/opencode` and `~/.opencode`. If the installer printed `note ... has extra dependencies`, resolve those dependencies manually.

### grep/glob tools try to download ripgrep

ripgrep is intentionally not bundled. opencode's `grep` and `glob` tools want ripgrep and try to download it when it is missing. Install `ripgrep` from the OS package repository or an internal mirror.

### Copied to clipboard but nothing copied

**Cause (Linux):** opencode uses `wl-copy` (Wayland) or `xclip`/`xsel` (X11). Without them it falls back to the OSC 52 escape sequence, which GNOME Terminal does not support, so it reports success but nothing is copied.

**Fix:** `sudo apt install wl-clipboard` (Wayland) or `sudo apt install xclip` (X11). Over SSH, use a terminal with OSC 52 support: Windows Terminal, WezTerm, kitty, iTerm2.

### Login on a remote machine

The loopback redirect goes to `127.0.0.1:19876` on the machine running opencode. Over SSH: `ssh -L 19876:127.0.0.1:19876 <host>`, then open the URL from the `/login` toast in your local browser. If port 19876 is taken, set `KEYCLOAK_CALLBACK_PORT` and register the matching redirect URI on the `opencode` client.

## Air-gap installation

| Symptom | Fix |
|---|---|
| `install_server.sh` fails at checksum verification | `SHA256SUMS` lists files that are missing or changed (for example a stale bundle). Re-run `python3 airgap/download_dependencies.py` on the internet machine so `SHA256SUMS` is regenerated, and transfer again. |
| `WARNING: model qwen3.5:9b not found in volume ai-platform_ollama` | Re-run with `--model-archive <file from airgap/export_model.sh>`. |
| `ollama-pull` tries to download | The model is missing in the volume; it only pulls when `ollama show` fails. Restore the weights first. |
| LiteLLM UI marketplace entries point to GitHub | Set `ECC_GIT_URL` to the internal mirror; existing entries must be deleted and re-seeded ([AIRGAP.md](AIRGAP.md#step-5-internal-git-mirror-for-ecc-optional)). |
| Images pulled from the internet on `docker compose up` | An image tag in `.env` does not match the loaded images (`LITELLM_TAG`, `OLLAMA_TAG`, `OPEN_WEBUI_TAG`). Use the versions from `airgap/dependencies.txt`. |
