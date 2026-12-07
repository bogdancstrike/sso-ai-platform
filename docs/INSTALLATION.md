# Installation (online server)

Step-by-step installation of the SSO AI Platform server on a machine with internet access, followed by the configuration reference, verification, upgrade and reset procedures. For a server without internet access follow [AIRGAP.md](AIRGAP.md) (it reuses most of this document).

## Contents

- [1. Prerequisites](#1-prerequisites)
- [2. Get the code](#2-get-the-code)
- [3. Configure](#3-configure)
- [4. Start the stack](#4-start-the-stack)
- [5. Verify the initialisation jobs](#5-verify-the-initialisation-jobs)
- [6. First logins](#6-first-logins)
- [7. Install the opencode client](#7-install-the-opencode-client)
- [8. Run the end-to-end tests](#8-run-the-end-to-end-tests)
- [Air-gapped servers: install_server.sh](#air-gapped-servers-install_serversh)
- [Configuration reference](#configuration-reference)
- [Hostnames and URLs](#hostnames-and-urls)
- [Day-2 operations](#day-2-operations)
- [Upgrading](#upgrading)
- [Resetting](#resetting)

## 1. Prerequisites

| Requirement | Notes |
|---|---|
| Linux server with Docker Engine and the Docker Compose v2 plugin | `docker compose version` must work. `docker-compose.cpu.yml` uses the `!reset` tag, which needs a recent Compose v2. |
| Disk | ~3 GB for images, ~6.6 GB for the model, plus database growth. Plan for 20 GB. |
| RAM | 16 GB or more recommended (the KV cache of the 64k context partly lives in system RAM on a 10 GB GPU). |
| GPU (optional, recommended) | NVIDIA GPU with driver and the NVIDIA Container Toolkit. Tested on an RTX 3080 10 GB: ~86% GPU / 14% CPU. |
| Free host ports | `8080` (Keycloak), `4000` (LiteLLM), `3000` (Open WebUI) |
| `python3` on the server | Only for the test scripts (standard library only). |

Check the GPU path before starting (skip on CPU-only machines):

```bash
docker run --rm --gpus all ubuntu nvidia-smi
```

## 2. Get the code

```bash
git clone https://github.com/bogdancstrike/sso-ai-platform.git
cd sso-ai-platform
```

All commands in this document are run from the repository root. The Compose project name is fixed to `ai-platform` (`name:` in `docker-compose.yml`), so containers are called `ai-platform-<service>-1` and volumes `ai-platform_pgdata`, `ai-platform_ollama`, `ai-platform_openwebui`.

## 3. Configure

Every setting has a default in `docker-compose.yml`. To override any of them:

```bash
cp .env.example .env
$EDITOR .env
```

For an evaluation on one machine the defaults work unchanged. For anything shared, at minimum change the secrets (see [Configuration reference](#configuration-reference)) and read [Hostnames and URLs](#hostnames-and-urls).

If you change `LITELLM_UI_CLIENT_SECRET` or `OPEN_WEBUI_CLIENT_SECRET`, change the `secret` of the `litellm-ui` / `open-webui` client in `keycloak/realm-ai-platform.json` to the same value **before the first start** (the realm is imported only once; see [Resetting](#resetting)).

## 4. Start the stack

With an NVIDIA GPU:

```bash
docker compose up -d
```

Without a GPU:

```bash
docker compose -f docker-compose.yml -f docker-compose.cpu.yml up -d
```

Compose starts the services in dependency order:

1. `postgres` (creates the `keycloak` and `litellm` databases via `scripts/postgres-init.sql`).
2. `keycloak` (imports `keycloak/realm-ai-platform.json` on the first start) and `ollama`.
3. `ollama-pull` (one-shot, pulls `qwen3.5:9b` if missing).
4. `litellm` (waits for Postgres, Keycloak and Ollama to be healthy; runs its database migrations).
5. `skills-seed` (one-shot, after LiteLLM is healthy) and `open-webui`.
6. `skills-sync` (after `skills-seed` completed successfully and Open WebUI is healthy).

Check the state:

```bash
docker compose ps -a
```

Expected: `postgres`, `keycloak`, `ollama`, `litellm`, `open-webui` are `Up (healthy)`; `skills-sync` is `Up`; `ollama-pull` and `skills-seed` are `Exited (0)`.

The first start takes several minutes, mostly for the image pulls and the ~6.6 GB model download.

## 5. Verify the initialisation jobs

### 5.1 Model download (`ollama-pull`)

```bash
docker compose logs ollama-pull
docker compose exec ollama ollama list
```

`ollama-pull` prints the pull progress on the first run and `model present` on later runs. `ollama list` must show `qwen3.5:9b`.

To check where the model runs and with which context:

```bash
docker compose exec ollama ollama ps
```

After the first request you should see `qwen3.5:9b`, `CONTEXT 65536` and a `PROCESSOR` split such as `14%/86% CPU/GPU`. A request is needed to load the model; step 8 sends one.

To pull again manually (for example after changing `OLLAMA_MODEL`):

```bash
docker compose run --rm ollama-pull
```

### 5.2 Skills seeding into LiteLLM (`skills-seed`)

```bash
docker compose logs skills-seed
```

First run:

```text
skills: 70 found, 70 created, 0 updated, 0 unchanged, 0 removed, 0 failed
marketplace: 70 skills, 70 registered, 0 already present, 0 removed, 0 failed
```

Later runs report `0 created, 0 updated, 70 unchanged`. The job is idempotent and seeds two folders (`--dir /skills/ecc --dir /skills/platform`) with `--prune`: the folders are the source of truth, skills whose `SKILL.md` differs from LiteLLM's copy are re-uploaded (`updated`), and skills removed from the folders are deleted from LiteLLM (`removed`). To run it again, for example after adding, editing or removing a skill folder:

```bash
docker compose up -d skills-seed        # or: docker compose run --rm skills-seed
```

Check the three places LiteLLM exposes the skills (the master key is the default `LITELLM_MASTER_KEY`):

```bash
# 1. DB skills store (what opencode and Open WebUI receive)
curl -s "http://localhost:4000/v1/skills?custom_llm_provider=litellm_proxy&limit=5000" \
  -H "Authorization: Bearer sk-ai-platform-master-key" \
  | python3 -c "import json,sys; print(len(json.load(sys.stdin)['data']), 'skills in the store')"

# 2. Claude Code plugin marketplace (what the LiteLLM UI "Skills" page lists)
curl -s "http://localhost:4000/claude-code/plugins?limit=5000" \
  -H "Authorization: Bearer sk-ai-platform-master-key" | head -c 300; echo

# 3. Public skills index (unauthenticated)
curl -s http://localhost:4000/.well-known/skills/index.json \
  | python3 -c "import json,sys; print(len(json.load(sys.stdin)['skills']), 'skills in the public index')"
```

Expected: `70 skills in the store` and `70 skills in the public index`.

### 5.3 Skills mirror into Open WebUI (`skills-sync`)

```bash
docker compose logs --tail 5 skills-sync
```

First round:

```text
[skills-sync] LiteLLM has 70 skills -> Open WebUI: 70 created, 0 updated, 0 deleted, 0 unchanged
```

Every following round (every `SKILLS_SYNC_INTERVAL` seconds, default 300) reports `70 unchanged` unless something changed in LiteLLM. To force one round immediately:

```bash
docker compose run --rm -e SYNC_INTERVAL=0 skills-sync
```

`[skills-sync] sync failed: Open WebUI login via Keycloak failed` means `SKILLS_SYNC_USER` / `SKILLS_SYNC_PASSWORD` are wrong or the account lacks the `litellm-admin` role.

### 5.4 Identity and gateway

```bash
# Issuer must be http://localhost:8080/realms/ai-platform
curl -s http://localhost:8080/realms/ai-platform/.well-known/openid-configuration \
  | python3 -c "import json,sys; print(json.load(sys.stdin)['issuer'])"

# LiteLLM liveness and model list (master key)
curl -s http://localhost:4000/health/liveliness; echo
curl -s http://localhost:4000/v1/models -H "Authorization: Bearer sk-ai-platform-master-key"; echo
```

The model list must contain `qwen3.5-9b`.

## 6. First logins

| What | URL | Account | Expected result |
|---|---|---|---|
| Keycloak admin console | http://localhost:8080/admin | master realm `admin` / `admin` | Realm `ai-platform` with users `admin`, `user1`...`user5` |
| Open WebUI as a regular user | http://localhost:3000 -> **Continue with AI Platform SSO** | `user1` / `user1` | Chat page, model `qwen3.5-9b`, Workspace -> Skills shows 70 skills |
| Open WebUI as an admin | same | `admin` / `admin` | Same, plus the Admin Panel (role `litellm-admin` maps to Open WebUI admin) |
| LiteLLM admin UI, password | http://localhost:4000/ui | `admin` / `admin` | Dashboard; **Logs** lists requests per Keycloak user |
| LiteLLM admin UI, SSO | http://localhost:4000/ui -> **Login with SSO** | Keycloak `admin` / `admin` | Signed in as `admin` with role proxy admin |

The Keycloak login page uses the custom `ai-platform` theme (dark by default, toggle top right, "Remember me" for a 30-day session).

LiteLLM OSS allows UI SSO for at most 5 users in its user table. Use the password login for administration and keep SSO for a few named admins; see [LITELLM.md](LITELLM.md#ui-login-and-the-5-user-sso-limit).

## 7. Install the opencode client

On each developer workstation (Linux, macOS or Windows) that can reach the server:

1. Install opencode 2 (`curl -fsSL https://opencode.ai/v2/install | bash`, or use `--with-binaries` / `-WithBinaries` with the offline bundle, see [AIRGAP.md](AIRGAP.md)).
2. Copy or clone this repository on the workstation (only the `opencode/` folder and, for offline installs, `airgap/dependencies/` are needed).
3. Run the installer, pointing it at the server if it is not `localhost`:

   ```bash
   # Linux / macOS
   LITELLM_URL=http://<server>:4000 KEYCLOAK_ISSUER=http://<server>:8080/realms/ai-platform ./opencode/v2/linux/install.sh
   ```

   ```powershell
   # Windows
   powershell -ExecutionPolicy Bypass -File .\opencode\v2\windows\install.ps1 -LiteLLMUrl http://<server>:4000 -KeycloakIssuer http://<server>:8080/realms/ai-platform
   ```

4. Start `opencode`. A toast says "Type /login to sign in with Keycloak ...". Type `/login`, complete the Keycloak login in the browser, then ask a question.

   The installer also installs `ai-platform-rules.md`: feature requests go through the `openspec` spec-driven workflow (proposal and tasks under `openspec/` before any code edit). The shipped configuration lets the agent read freely but asks before every edit or command, and blocks internet access (see [OPENCODE.md](OPENCODE.md#permissions-what-the-agent-may-do-without-asking)). The login persists across restarts and reboots for 30 days.

With a non-localhost server, Keycloak's issuer must also be that hostname (`KC_HOSTNAME`), see [Hostnames and URLs](#hostnames-and-urls). Full client documentation: [OPENCODE.md](OPENCODE.md). Workstations still on opencode 1.x use `opencode/v1/` ([OPENCODE-V1.md](OPENCODE-V1.md)).

## 8. Run the end-to-end tests

```bash
python3 scripts/e2e_test.py                                           # API path, user admin
python3 scripts/e2e_test.py --user user1 --password user1            # API path, regular user
KC_USER=user1 KC_PASSWORD=user1 python3 scripts/e2e_openwebui.py     # Open WebUI path
scripts/e2e_opencode_tui.sh                                           # real opencode TUI (client installed)
```

Each prints `[PASS]` lines and a final summary. See [TESTING.md](TESTING.md).

## Air-gapped servers: install_server.sh

On a server without internet, sections 4 and 5.1 are replaced by `airgap/install_server.sh`, which works from the offline bundle (`airgap/dependencies/`, built by `airgap/download_dependencies.py`) and a model archive (built by `airgap/export_model.sh` on an internet machine):

```bash
airgap/install_server.sh --model-archive /path/to/ollama-models-qwen3.5-9b.tar.gz          # GPU
airgap/install_server.sh --model-archive /path/to/ollama-models-qwen3.5-9b.tar.gz --cpu    # CPU only
```

| Flag | Effect |
|---|---|
| `--model-archive <file>` | Extracts the archive into the `ai-platform_ollama` volume before start-up |
| `--cpu` | Adds `-f docker-compose.cpu.yml` |
| `--skip-verify` | Skips the `SHA256SUMS` check |

It runs five steps: verify `airgap/dependencies/SHA256SUMS`, `docker load` every `airgap/dependencies/images/*.tar.gz`, import the model weights and check the model is present, `docker compose up -d --wait` the core services then start `skills-seed`, `skills-sync` and `ollama-pull`, and wait for `skills-seed` to exit 0. After that continue with [section 5.2](#52-skills-seeding-into-litellm-skills-seed). The full offline procedure, including the client side, is in [AIRGAP.md](AIRGAP.md).

## Configuration reference

### Variables in `.env` / `.env.example`

| Variable | Default | Used by | Purpose |
|---|---|---|---|
| `KC_ADMIN_USER` | `admin` | keycloak (`KC_BOOTSTRAP_ADMIN_USERNAME`) | Master realm admin user (created on first start only) |
| `KC_ADMIN_PASSWORD` | `admin` | keycloak (`KC_BOOTSTRAP_ADMIN_PASSWORD`) | Master realm admin password (first start only) |
| `POSTGRES_PASSWORD` | `postgres` | postgres, keycloak (`KC_DB_PASSWORD`), litellm (`DATABASE_URL`) | Database superuser password. Set before the first start; changing it later requires changing it inside Postgres too. |
| `LITELLM_UI_USERNAME` | `admin` | litellm (`UI_USERNAME`) | LiteLLM admin UI password login |
| `LITELLM_UI_PASSWORD` | `admin` | litellm (`UI_PASSWORD`) | LiteLLM admin UI password login |
| `LITELLM_MASTER_KEY` | `sk-ai-platform-master-key` | litellm, skills-seed | LiteLLM master key (full admin API access) |
| `LITELLM_SALT_KEY` | `sk-ai-platform-salt-change-me` | litellm | Encrypts secrets stored in the LiteLLM DB. Set once; do not change after data exists. |
| `WEBUI_SECRET_KEY` | `ai-platform-webui-secret` | open-webui | Signs Open WebUI session tokens |
| `LITELLM_UI_CLIENT_SECRET` | `litellm-ui-secret` | litellm (`GENERIC_CLIENT_SECRET`) | Must equal the `litellm-ui` client secret in Keycloak |
| `OPEN_WEBUI_CLIENT_SECRET` | `open-webui-secret` | open-webui (`OAUTH_CLIENT_SECRET`) | Must equal the `open-webui` client secret in Keycloak |
| `OLLAMA_MODEL` | `qwen3.5:9b` | ollama-pull | Model pulled when missing. If changed, also change `litellm/config.yaml` and the opencode `opencode.json`. |
| `OLLAMA_CONTEXT_LENGTH` | `65536` | ollama | Context window. Keep aligned with `max_input_tokens` in `litellm/config.yaml` and `limit.context` in `opencode.json`. |
| `LITELLM_TAG` | `v1.108.0` | litellm, skills-seed, skills-sync | LiteLLM image tag |
| `OLLAMA_TAG` | `0.40.19` | ollama, ollama-pull | Ollama image tag (qwen3.5 needs >= 0.40) |
| `OPEN_WEBUI_TAG` | `main` | open-webui | Open WebUI image tag. `main` is a moving tag; the tested image is v0.13.5 (digest in `airgap/dependencies.txt`). Pin it for reproducible installs. |
| `ECC_GIT_URL` | `https://github.com/affaan-m/ecc.git` | skills-seed | Git URL written into the LiteLLM marketplace entries. Point it at an internal mirror when air-gapped (set before the first seed). |
| `SKILLS_SYNC_USER` | `admin` | skills-sync (`SYNC_USER`) | Keycloak user with `litellm-admin` used to sign in to Open WebUI |
| `SKILLS_SYNC_PASSWORD` | `admin` | skills-sync (`SYNC_PASSWORD`) | Its password |
| `SKILLS_SYNC_INTERVAL` | `300` | skills-sync (`SYNC_INTERVAL`) | Seconds between sync rounds (0 = run once and exit) |

### Fixed environment in `docker-compose.yml`

These are set directly in the compose file (edit the file to change them).

**keycloak**

| Variable | Value | Purpose |
|---|---|---|
| `KC_HOSTNAME` | `http://localhost:8080` | Public URL and token issuer |
| `KC_HOSTNAME_BACKCHANNEL_DYNAMIC` | `true` | Containers may call back-channel endpoints on `keycloak:8080` with the same issuer |
| `KC_HTTP_ENABLED` | `true` | Plain HTTP (put TLS in front for production) |
| `KC_HEALTH_ENABLED` | `true` | `/health/ready` on management port 9000 (used by the health check) |
| `KC_DB`, `KC_DB_URL`, `KC_DB_USERNAME`, `KC_DB_PASSWORD` | `postgres`, `jdbc:postgresql://postgres:5432/keycloak`, `postgres`, `${POSTGRES_PASSWORD}` | Database |
| command | `start-dev --import-realm` | Development mode; imports `/opt/keycloak/data/import/realm-ai-platform.json` if the realm does not exist |

Mounted: `./keycloak/realm-ai-platform.json` and `./keycloak/themes/ai-platform` (read-only).

**ollama / ollama-pull**

| Variable | Value | Purpose |
|---|---|---|
| `OLLAMA_KEEP_ALIVE` | `24h` | Keep the model loaded |
| `OLLAMA_CONTEXT_LENGTH` | `${OLLAMA_CONTEXT_LENGTH:-65536}` | Context window |
| `OLLAMA_HOST` (ollama-pull) | `http://ollama:11434` | Server the pull job talks to |

**litellm**

| Variable | Value | Purpose |
|---|---|---|
| `DATABASE_URL` | `postgresql://postgres:${POSTGRES_PASSWORD}@postgres:5432/litellm` | LiteLLM database |
| `LITELLM_MASTER_KEY`, `LITELLM_SALT_KEY` | from `.env` | see above |
| `STORE_MODEL_IN_DB` | `False` | Models come only from `config.yaml` |
| `LITELLM_LOCAL_MODEL_COST_MAP` | `True` | Use the price map bundled in the image (no GitHub fetch) |
| `UI_USERNAME`, `UI_PASSWORD` | from `.env` | Admin UI password login |
| `KEYCLOAK_ISSUER` | `http://localhost:8080/realms/ai-platform` | Expected `iss` (hook) |
| `KEYCLOAK_JWKS_URL` | `http://keycloak:8080/realms/ai-platform/protocol/openid-connect/certs` | Signing keys (hook) |
| `KEYCLOAK_AUDIENCE` | `litellm` | Required `aud` (hook) |
| `KEYCLOAK_ADMIN_ROLE` | `litellm-admin` | Role mapped to `proxy_admin` (hook) |
| `PROXY_BASE_URL` | `http://localhost:4000` | Public LiteLLM URL (SSO callback) |
| `GENERIC_CLIENT_ID` / `GENERIC_CLIENT_SECRET` | `litellm-ui` / `${LITELLM_UI_CLIENT_SECRET}` | UI SSO client |
| `GENERIC_AUTHORIZATION_ENDPOINT` | `http://localhost:8080/realms/ai-platform/protocol/openid-connect/auth` | Browser-facing |
| `GENERIC_TOKEN_ENDPOINT` / `GENERIC_USERINFO_ENDPOINT` | `http://keycloak:8080/.../token`, `.../userinfo` | Back channel |
| `GENERIC_SCOPE` | `openid profile email` | |
| `GENERIC_CLIENT_USE_PKCE` | `true` | PKCE for the UI SSO |
| `GENERIC_USER_ID_ATTRIBUTE` | `preferred_username` | Same user id as the API hook |
| `GENERIC_USER_EMAIL_ATTRIBUTE` / `GENERIC_USER_DISPLAY_NAME_ATTRIBUTE` | `email` / `name` | |
| `GENERIC_ROLE_MAPPINGS_GROUP_CLAIM` | `roles` | Claim with the Keycloak roles |
| `GENERIC_ROLE_MAPPINGS_DEFAULT_ROLE` | `internal_user` | |
| `GENERIC_ROLE_MAPPINGS_ROLES` | `{'proxy_admin': ['litellm-admin'], 'internal_user': ['litellm-user']}` | |

The hook also reads `KEYCLOAK_USER_ROLE` (default `litellm-user`), not set in compose.

**skills-seed**: `LITELLM_MASTER_KEY`, `ECC_GIT_URL`; mounts `./skills` at `/skills`; entrypoint `python /seed/seed_skills.py --dir /skills/ecc --dir /skills/platform --url http://litellm:4000 --prune`. The script also honours `SKILLS_DIR` (comma-separated, used when no `--dir` is given) and `ECC_GIT_PATH_PREFIX` (default `skills`).

**skills-sync** (`network_mode: host`): `LITELLM_URL=http://localhost:4000`, `OPENWEBUI_URL=http://localhost:3000`, `SYNC_USER`, `SYNC_PASSWORD`, `SYNC_INTERVAL`.

**open-webui**

| Variable | Value | Purpose |
|---|---|---|
| `WEBUI_URL` | `http://localhost:3000` | Public URL |
| `WEBUI_NAME` | `AI Platform` | Branding |
| `OFFLINE_MODE` / `HF_HUB_OFFLINE` | `true` / `1` | No Hugging Face downloads or update checks |
| `WEBUI_SECRET_KEY` | from `.env` | |
| `ENABLE_OLLAMA_API` | `false` | LiteLLM is the only backend |
| `OPENAI_API_BASE_URLS` / `OPENAI_API_KEYS` | `http://litellm:4000/v1` / empty | |
| `OPENAI_API_CONFIGS` | `{"0": {"enable": true, "auth_type": "system_oauth"}}` | Forward the user's Keycloak token |
| `ENABLE_LOGIN_FORM` | `false` | SSO only |
| `ENABLE_OAUTH_SIGNUP` | `true` | Accounts created at first SSO login |
| `OAUTH_MERGE_ACCOUNTS_BY_EMAIL` | `true` | |
| `OAUTH_PROVIDER_NAME` | `AI Platform SSO` | Login button label |
| `OAUTH_CLIENT_ID` / `OAUTH_CLIENT_SECRET` | `open-webui` / `${OPEN_WEBUI_CLIENT_SECRET}` | |
| `OPENID_PROVIDER_URL` | `http://keycloak:8080/realms/ai-platform/.well-known/openid-configuration` | Discovery (back channel) |
| `OPENID_REDIRECT_URI` | `http://localhost:3000/oauth/oidc/callback` | |
| `OAUTH_SCOPES` | `openid email profile` | |
| `OAUTH_CODE_CHALLENGE_METHOD` | `S256` | Required by the Keycloak client |
| `ENABLE_OAUTH_ROLE_MANAGEMENT` / `OAUTH_ROLES_CLAIM` | `true` / `roles` | |
| `OAUTH_ALLOWED_ROLES` | `litellm-user,litellm-admin` | Others cannot sign in |
| `OAUTH_ADMIN_ROLES` | `litellm-admin` | Open WebUI admins |
| `DEFAULT_USER_ROLE` | `user` | |
| `BYPASS_MODEL_ACCESS_CONTROL` | `true` | LiteLLM decides model access |

### Other configuration files

| File | What to change there |
|---|---|
| `litellm/config.yaml` | Models (`model_list`), `public_skills_index`, `custom_auth` ([LITELLM.md](LITELLM.md)) |
| `keycloak/realm-ai-platform.json` | Users, roles, clients, redirect URIs, secrets, lifetimes ([KEYCLOAK.md](KEYCLOAK.md)) |
| `opencode/<os>/opencode.json` | Client provider and model definition ([OPENCODE.md](OPENCODE.md)) |
| `docker-compose.cpu.yml` | CPU-only override (`deploy: !reset {}` on `ollama`) |

## Hostnames and URLs

`localhost` works only when every browser and opencode client runs on the server itself. For a shared deployment pick one hostname per service (for example `sso.example.internal`, `llm.example.internal`, `chat.example.internal`, ideally behind a TLS reverse proxy) and update every browser-facing URL:

| Where | Setting |
|---|---|
| `docker-compose.yml` / keycloak | `KC_HOSTNAME` (becomes the token issuer) |
| `docker-compose.yml` / litellm | `KEYCLOAK_ISSUER` (must equal the new issuer), `PROXY_BASE_URL`, `GENERIC_AUTHORIZATION_ENDPOINT` |
| `docker-compose.yml` / open-webui | `WEBUI_URL`, `OPENID_REDIRECT_URI` |
| `docker-compose.yml` / skills-sync | `LITELLM_URL`, `OPENWEBUI_URL` (it logs in through these URLs from the host network) |
| `keycloak/realm-ai-platform.json` | `rootUrl`, `baseUrl`, `redirectUris`, `post.logout.redirect.uris` of `open-webui` and `litellm-ui` (then [reset](#resetting) or change them in the admin console) |
| opencode installer | `LITELLM_URL` (Linux) or `-LiteLLMUrl` (Windows) |
| opencode runtime | `KEYCLOAK_ISSUER` environment variable on every workstation |
| test scripts | `scripts/e2e_test.py` and `scripts/e2e_openwebui.py` have `localhost` URLs as constants |

Back-channel URLs (`keycloak:8080`, `litellm:4000`, `ollama:11434`) stay as they are. The opencode redirect URI `http://127.0.0.1:19876/callback` is on the workstation and never changes.

Also for production: change the realm `sslRequired` from `none`, switch Keycloak from `start-dev` to `start`, and replace every default secret.

## Day-2 operations

```bash
docker compose ps -a                          # status
docker compose logs -f litellm                # gateway logs (rejected tokens are logged by keycloak_auth)
docker compose restart litellm                # after editing litellm/config.yaml or keycloak_auth.py
docker compose up -d                          # apply docker-compose.yml / .env changes
docker compose stop                           # stop everything, keep data
docker compose down                           # remove containers, keep volumes (data and model)
```

Backups (Keycloak users and LiteLLM spend/skills live in Postgres, chats in the Open WebUI volume):

```bash
docker compose exec -T postgres pg_dump -U postgres -Fc keycloak > keycloak.dump
docker compose exec -T postgres pg_dump -U postgres -Fc litellm  > litellm.dump
docker run --rm -v ai-platform_openwebui:/data -v "$PWD":/backup alpine tar czf /backup/openwebui.tgz -C /data .
```

## Upgrading

1. Back up (see above).
2. Change the tag in `.env` (`LITELLM_TAG`, `OLLAMA_TAG`, `OPEN_WEBUI_TAG`) or the image in `docker-compose.yml` (Keycloak `26.4`, Postgres `17-alpine`).
3. Pull and recreate:

   ```bash
   docker compose pull
   docker compose up -d
   ```

4. Re-run the verification in [section 5](#5-verify-the-initialisation-jobs) and the tests in [section 8](#8-run-the-end-to-end-tests).

Notes:

- LiteLLM runs its database migrations on start. `keycloak_auth.py` imports `litellm.proxy._types` (`UserAPIKeyAuth`, `LitellmUserRoles`); recheck it after major LiteLLM upgrades.
- Open WebUI `main` is a moving tag. Pin a version or digest before upgrading in production.
- Keep the model version and Ollama version compatible (qwen3.5 needs Ollama >= 0.40).
- Postgres major upgrades require a dump and restore.
- Changes to `keycloak/realm-ai-platform.json` are **not** applied to an existing realm; see below.
- opencode client upgrades: re-run the installer; it replaces the `ai-platform` provider wholesale and keeps the user's other settings (backup `opencode.json.bak.<timestamp>`).

## Resetting

### Re-import the Keycloak realm

Keycloak's `--import-realm` skips a realm that already exists, so edits to `keycloak/realm-ai-platform.json` have no effect after the first start. Either change the setting in the admin console / with `kcadm.sh` ([KEYCLOAK.md](KEYCLOAK.md#admin-tasks)), or drop and re-import the realm:

```bash
scripts/reset-keycloak.sh
```

The script stops `keycloak`, drops and recreates the `keycloak` database (`DROP DATABASE IF EXISTS keycloak WITH (FORCE)`), and starts Keycloak again with `--wait`. This deletes **all** Keycloak data, including users created by hand, the master realm admin (recreated from `KC_ADMIN_USER`/`KC_ADMIN_PASSWORD`) and all sessions: every user must log in again (opencode `/login`). Open WebUI accounts are re-linked by email (`OAUTH_MERGE_ACCOUNTS_BY_EMAIL`).

### Reset everything except the model

```bash
docker compose down
docker volume rm ai-platform_pgdata ai-platform_openwebui
docker compose up -d
```

### Reset everything, including the downloaded model

```bash
docker compose down -v
```
