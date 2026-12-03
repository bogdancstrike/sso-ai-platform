# Open WebUI

Open WebUI is the browser chat of the SSO AI Platform. It accepts only Keycloak logins, talks only to LiteLLM, and forwards each user's own Keycloak access token so that LiteLLM authorises and accounts every request per user.

![Open WebUI chat](screenshots/openwebui-chat.png)

## Contents

- [Deployment](#deployment)
- [OIDC login](#oidc-login)
- [Roles](#roles)
- [Token forwarding to LiteLLM](#token-forwarding-to-litellm)
- [Model access](#model-access)
- [Skills mirror](#skills-mirror)
- [Offline settings](#offline-settings)
- [Operations](#operations)

## Deployment

| Item | Value |
|---|---|
| Image | `ghcr.io/open-webui/open-webui:${OPEN_WEBUI_TAG:-main}`; tested version v0.13.5, digest `sha256:ff7f7cbb4545aacec2c22d085b2bc406b299c119bd98747421124a1a6c03795f` (in `airgap/dependencies.txt`) |
| URL | http://localhost:3000 (container port 8080) |
| Data | Volume `ai-platform_openwebui` (`/app/backend/data`: users, chats, skills) |
| Starts after | `keycloak` and `litellm` are healthy |

`main` is a moving tag. For reproducible installations pin it, for example `OPEN_WEBUI_TAG=0.13.5` or the digest above (air-gapped installs load exactly the pinned image).

## OIDC login

| Variable | Value | Notes |
|---|---|---|
| `ENABLE_LOGIN_FORM` | `false` | No local passwords; the only option is the SSO button |
| `OAUTH_PROVIDER_NAME` | `AI Platform SSO` | Button label ("Continue with AI Platform SSO") |
| `OAUTH_CLIENT_ID` / `OAUTH_CLIENT_SECRET` | `open-webui` / `${OPEN_WEBUI_CLIENT_SECRET:-open-webui-secret}` | Must match the Keycloak client |
| `OPENID_PROVIDER_URL` | `http://keycloak:8080/realms/ai-platform/.well-known/openid-configuration` | Discovery over the back channel; the authorization endpoint it returns is `http://localhost:8080/...` thanks to `KC_HOSTNAME` |
| `OPENID_REDIRECT_URI` | `http://localhost:3000/oauth/oidc/callback` | Allowed by the client's `http://localhost:3000/*` |
| `OAUTH_SCOPES` | `openid email profile` | |
| `OAUTH_CODE_CHALLENGE_METHOD` | `S256` | **Required**: the Keycloak client enforces PKCE. Without it the login fails with "Sign-in ... failed ... 401" |
| `ENABLE_OAUTH_SIGNUP` | `true` | The Open WebUI account is created at the first SSO login |
| `OAUTH_MERGE_ACCOUNTS_BY_EMAIL` | `true` | Re-links an account by email (for example after a Keycloak realm reset changes the `sub`) |
| `WEBUI_URL` | `http://localhost:3000` | Public URL |

Login sequence: [ARCHITECTURE.md](ARCHITECTURE.md#open-webui-oidc-login-and-token-forwarding).

## Roles

| Variable | Value | Effect |
|---|---|---|
| `ENABLE_OAUTH_ROLE_MANAGEMENT` | `true` | Role is set from Keycloak on every login |
| `OAUTH_ROLES_CLAIM` | `roles` | The flat claim added by the `realm-roles-flat` mapper |
| `OAUTH_ALLOWED_ROLES` | `litellm-user,litellm-admin` | Users without either role cannot sign in |
| `OAUTH_ADMIN_ROLES` | `litellm-admin` | These users are Open WebUI admins |
| `DEFAULT_USER_ROLE` | `user` | Everyone else |

Changing a role in Keycloak takes effect at the user's next Open WebUI login.

## Token forwarding to LiteLLM

```yaml
ENABLE_OLLAMA_API: "false"
OPENAI_API_BASE_URLS: http://litellm:4000/v1
OPENAI_API_KEYS: ""
OPENAI_API_CONFIGS: '{"0": {"enable": true, "auth_type": "system_oauth"}}'
```

- LiteLLM is the only backend (Ollama is not connected directly).
- `auth_type: system_oauth` on connection `0` makes Open WebUI send the signed-in user's OAuth (Keycloak) access token as `Authorization: Bearer ...` instead of a static API key. No API key is configured.
- LiteLLM's `custom_auth` hook verifies the token and records the request as `user_id = <Keycloak username>`, key alias `keycloak:<username>@open-webui`.

Effects: per-user spend and logs in LiteLLM, the same role checks as in the terminal, and a user who loses the LiteLLM role in Keycloak is refused by LiteLLM even if their Open WebUI session is still open.

## Model access

`BYPASS_MODEL_ACCESS_CONTROL: "true"`

Open WebUI has its own per-model permissions. Without this setting, models are visible only to admins until they are granted explicitly, and regular users saw no models. Because LiteLLM already authorises every request with the user's token, Open WebUI defers to it: every signed-in user sees exactly the models LiteLLM's `/v1/models` returns (currently `qwen3.5-9b`). Restrict model access in LiteLLM, not in Open WebUI.

## Skills mirror

![Open WebUI skills](screenshots/openwebui-skills.png)

Open WebUI's **Workspace -> Skills** is filled from LiteLLM by the `skills-sync` service (`scripts/sync_skills_openwebui.py`):

1. Reads `http://localhost:4000/.well-known/skills/index.json` and downloads each archive, verifying the SHA-256 digest, and extracts its `SKILL.md`.
2. Signs in to Open WebUI through the real Keycloak flow as `SYNC_USER` / `SYNC_PASSWORD` (default `admin` / `admin`; must have `litellm-admin`, because Open WebUI's skills API needs an admin session and the login form is disabled).
3. For each skill (id = slugified name): creates it if missing; updates it if its content or description changed and it carries the tag `litellm`; leaves skills **without** the tag alone (hand-made skills are never touched).
4. Deletes skills tagged `litellm` that are no longer in LiteLLM.
5. Every skill is active and shared read-only with all users (`access_grants`: user `*`, permission `read`).

It runs every `SKILLS_SYNC_INTERVAL` seconds (default 300), uses host networking (it logs in via the browser-facing `localhost` URLs), and keeps running when a round fails (`[skills-sync] sync failed: ...`). Each round logs:

```text
[skills-sync] LiteLLM has 70 skills -> Open WebUI: 0 created, 0 updated, 0 deleted, 70 unchanged
```

Run one round now:

```bash
docker compose run --rm -e SYNC_INTERVAL=0 skills-sync
```

The full pipeline is described in [SKILLS.md](SKILLS.md).

## Offline settings

| Variable | Value | Effect |
|---|---|---|
| `OFFLINE_MODE` | `true` | No update checks, no model downloads from Hugging Face |
| `HF_HUB_OFFLINE` | `1` | Hugging Face hub library offline |
| `ENABLE_OLLAMA_API` | `false` | No direct model server connection |

## Operations

```bash
docker compose logs -f open-webui
docker compose restart open-webui
KC_USER=user1 KC_PASSWORD=user1 python3 scripts/e2e_openwebui.py      # login, models, chat, skills
```

`WEBUI_SECRET_KEY` signs session tokens; changing it logs everyone out. Chats and users live in the `ai-platform_openwebui` volume (back it up as shown in [INSTALLATION.md](INSTALLATION.md#day-2-operations)).

Common problems: [TROUBLESHOOTING.md](TROUBLESHOOTING.md#open-webui-sign-in-failed-401) (PKCE), [non-admins see no models](TROUBLESHOOTING.md#open-webui-regular-users-see-no-models).
