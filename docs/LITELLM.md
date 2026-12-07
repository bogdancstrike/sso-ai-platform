# LiteLLM gateway

LiteLLM OSS v1.108.0 is the single gateway between the clients and the model. It validates Keycloak tokens, routes requests to Ollama, records spend per user and client, and is the source of truth for skills. No LiteLLM Enterprise feature or licence is used.

## Contents

- [Deployment](#deployment)
- [config.yaml](#configyaml)
- [The custom_auth hook (keycloak_auth.py)](#the-custom_auth-hook-keycloak_authpy)
- [Credentials accepted by the API](#credentials-accepted-by-the-api)
- [Role mapping](#role-mapping)
- [UI login and the 5-user SSO limit](#ui-login-and-the-5-user-sso-limit)
- [Skills: store, marketplace and public index](#skills-store-marketplace-and-public-index)
- [Spend tracking](#spend-tracking)
- [Adding or changing models](#adding-or-changing-models)
- [Useful API calls](#useful-api-calls)

## Deployment

| Item | Value |
|---|---|
| Image | `ghcr.io/berriai/litellm:${LITELLM_TAG:-v1.108.0}` |
| Command | `--config /app/config.yaml --port 4000` |
| URLs | API http://localhost:4000/v1, admin UI http://localhost:4000/ui, liveness `/health/liveliness` |
| Database | Postgres `litellm` (`DATABASE_URL`) - keys, users, spend logs, skills, marketplace |
| Mounted | `litellm/config.yaml` -> `/app/config.yaml`, `litellm/keycloak_auth.py` -> `/app/keycloak_auth.py` (read-only) |
| Air-gap | `LITELLM_LOCAL_MODEL_COST_MAP=True` uses the price map inside the image instead of fetching it from GitHub |

All environment variables are listed in [INSTALLATION.md](INSTALLATION.md#fixed-environment-in-docker-composeyml). After editing `config.yaml` or `keycloak_auth.py`: `docker compose restart litellm`.

## config.yaml

```yaml
model_list:
  - model_name: qwen3.5-9b
    litellm_params:
      model: ollama_chat/qwen3.5:9b
      api_base: http://ollama:11434
    model_info:
      supports_function_calling: true
      supports_vision: true
      max_input_tokens: 65536

litellm_settings:
  drop_params: true
  public_skills_index: true

general_settings:
  master_key: os.environ/LITELLM_MASTER_KEY
  database_url: os.environ/DATABASE_URL
  custom_auth: keycloak_auth.user_api_key_auth
```

| Key | Meaning |
|---|---|
| `model_name: qwen3.5-9b` | Public model name that clients request |
| `model: ollama_chat/qwen3.5:9b` | Ollama chat API (supports tool calls); tool calling was verified through LiteLLM (`get_weather` -> `tool_calls`) |
| `supports_function_calling`, `supports_vision` | Capabilities advertised to clients |
| `max_input_tokens: 65536` | Aligned with `OLLAMA_CONTEXT_LENGTH` and opencode's `limit.context` |
| `drop_params: true` | Silently drop OpenAI parameters the backend does not support |
| `public_skills_index: true` | Publish stored skills at `/.well-known/skills/index.json` (also served as `/.well-known/agent-skills/index.json`), unauthenticated |
| `custom_auth` | Module `keycloak_auth` (found in `/app`), function `user_api_key_auth` |

## The custom_auth hook (keycloak_auth.py)

LiteLLM OSS calls `user_api_key_auth(request, api_key)` for every authenticated request. The hook:

1. **Placeholder**: if the credential is exactly `login-required` (opencode's placeholder before login), raises `401 Not logged in. Type /login in opencode to sign in with Keycloak.`
2. **Not a Keycloak token**: if the credential is empty, not a three-part JWT, or its unverified `iss` is not `KEYCLOAK_ISSUER`, returns the string unchanged. LiteLLM then validates it with its built-in logic (master key, `sk-` virtual keys, admin UI session).
3. **Keycloak token**: gets the signing key from `KEYCLOAK_JWKS_URL` (PyJWT `PyJWKClient`, keys cached, lifespan 300 s, 5 s timeout) and verifies signature (`RS256`, `ES256`, `PS256`), `iss` = `KEYCLOAK_ISSUER`, `aud` contains `KEYCLOAK_AUDIENCE`, and requires `exp`, `iat`, `sub`.
   - expired: `401 Keycloak token expired, log in again`
   - any other failure: `401 Invalid Keycloak token: <reason>` (logged at INFO by logger `keycloak_auth`)
4. **Roles**: union of `roles` and `realm_access.roles`. `KEYCLOAK_ADMIN_ROLE` -> `proxy_admin`; else `KEYCLOAK_USER_ROLE` -> `internal_user`; else `403 User lacks the 'litellm-user' role in Keycloak`.
5. **Identity**: returns `UserAPIKeyAuth` with
   - `user_id` = `preferred_username` (fallback `sub`) - the same id LiteLLM UI SSO uses (`GENERIC_USER_ID_ATTRIBUTE=preferred_username`), so API usage and UI user are the same account;
   - `api_key` = `token` = `kc-<sha256(sub:azp)>`, a stable pseudo-key per user and client;
   - `key_alias` = `keycloak:<username>@<azp>`;
   - `user_email` = `email`, `user_role` as above;
   - `metadata` = `{"auth": "keycloak", "client": <azp>, "sub": <sub>}`.

Hook configuration (environment of the `litellm` service):

| Variable | Default in hook | Compose value |
|---|---|---|
| `KEYCLOAK_ISSUER` | required | `http://localhost:8080/realms/ai-platform` |
| `KEYCLOAK_JWKS_URL` | required | `http://keycloak:8080/realms/ai-platform/protocol/openid-connect/certs` |
| `KEYCLOAK_AUDIENCE` | `litellm` | `litellm` |
| `KEYCLOAK_ADMIN_ROLE` | `litellm-admin` | `litellm-admin` |
| `KEYCLOAK_USER_ROLE` | `litellm-user` | not set |

The hook uses only packages already in the LiteLLM image (`jwt`, `fastapi`, `litellm`).

Why a hook and not LiteLLM's JWT auth: `enable_jwt_auth` is a LiteLLM Enterprise feature; `custom_auth` is available in OSS. See [ARCHITECTURE.md](ARCHITECTURE.md#design-decisions).

## Credentials accepted by the API

| Credential | Handled by | Identity |
|---|---|---|
| Keycloak access token (opencode, Open WebUI, any OIDC client of the realm with audience `litellm`) | hook | Keycloak username, role from Keycloak |
| `login-required` | hook | none - 401 with login hint |
| Master key `LITELLM_MASTER_KEY` | built-in | proxy admin (scripts, `skills-seed`) |
| Virtual keys `sk-...` created in the UI or `/key/generate` | built-in | as configured on the key (useful for service accounts) |
| Admin UI session | built-in | the UI user |
| Anything else | built-in | 401 |

Example:

```bash
curl -s http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer $ACCESS_TOKEN" -H "Content-Type: application/json" \
  -d '{"model": "qwen3.5-9b", "messages": [{"role": "user", "content": "Hello"}]}'
```

## Role mapping

| Keycloak role | API (hook) | Admin UI SSO (`GENERIC_ROLE_MAPPINGS_ROLES`) |
|---|---|---|
| `litellm-admin` | `proxy_admin` | `proxy_admin` |
| `litellm-user` | `internal_user` | `internal_user` |
| neither | 403 | `internal_user` (`GENERIC_ROLE_MAPPINGS_DEFAULT_ROLE`) |

The UI SSO reads the roles from the `roles` claim (`GENERIC_ROLE_MAPPINGS_GROUP_CLAIM=roles`).

## UI login and the 5-user SSO limit

The admin UI at http://localhost:4000/ui offers two login methods:

1. **Username / password**: `UI_USERNAME` / `UI_PASSWORD` (from `LITELLM_UI_USERNAME` / `LITELLM_UI_PASSWORD`, default `admin` / `admin`). Signs in as proxy admin (`default_user_id`).
2. **Login with SSO**: generic OIDC against Keycloak (client `litellm-ui`, PKCE). User id `preferred_username`, email `email`, display name `name`, role from `roles` (see above). Callback base `PROXY_BASE_URL`.

**OSS limit:** LiteLLM OSS allows SSO for at most **5 users**. It counts **every row** of its user table (`LiteLLM_UserTable`), including `default_user_id` created by the password login. When more than 5 rows exist, UI SSO is blocked for **everyone**. Password login and API access (Keycloak tokens via the hook) are not affected.

Check the count:

```bash
docker compose exec -T postgres psql -U postgres -d litellm \
  -c 'SELECT user_id, user_role FROM "LiteLLM_UserTable";'
```

Recommendations: use the password login for routine administration, reserve SSO for a few named admins, and delete users you do not need in the UI (**Internal Users**).

**"View as another user" dropdown:** it only lists users that exist in LiteLLM's database. A Keycloak user appears there only after their first UI SSO login; users who only call the API (opencode, Open WebUI) are not created as UI users, although their usage is fully visible in the logs.

## Skills: store, marketplace and public index

LiteLLM holds the skills in two independent places; `scripts/seed_skills.py` (service `skills-seed`) fills both.

| | DB skills store | Claude Code plugin marketplace |
|---|---|---|
| Table | `LiteLLM_SkillsTable` | `LiteLLM_ClaudeCodePluginTable` |
| Filled by | `POST /v1/skills?beta=true` with `custom_llm_provider=litellm_proxy` (multipart: `display_title`, `description`, `files[]` = ZIP of `<name>/SKILL.md` + files) | `POST /claude-code/plugins` (+ `POST /claude-code/plugins/<name>/enable`) |
| Content | The full skill archive | Metadata only; source `{"source": "git-subdir", "url": ECC_GIT_URL, "path": "skills/<dir>"}`, category `ecc`, namespace `ecc` |
| Listed at | `GET /v1/skills?custom_llm_provider=litellm_proxy` | `GET /claude-code/plugins`, `/claude-code/marketplace.json` |
| Admin UI | not shown on the Skills page | **this is what the UI "Skills" page lists** |
| Consumers | Public index -> opencode plugin, `skills-sync` -> Open WebUI | UI browsing; Claude Code style plugin installs (fetch from `ECC_GIT_URL`) |

The public index `GET /.well-known/skills/index.json` (no authentication) lists every stored skill as `{name, type: "archive", description, url: <LiteLLM>/v1/skills/<id>/archive, digest: "sha256:..."}`. The archive URLs are built with LiteLLM's public base URL, so clients must be able to reach that host.

If the UI Skills page is empty although `/v1/skills` has entries, the marketplace was not filled: run `docker compose run --rm skills-seed` and check its `marketplace:` line. Full pipeline: [SKILLS.md](SKILLS.md).

Screenshot: [LiteLLM UI Skills page](screenshots/litellm-ui-skills.png).

## Spend tracking

Every request authenticated by the hook is logged with:

- **user** = Keycloak username (`user_id`), so **Usage** and **Logs** group by person;
- **key alias** = `keycloak:<username>@<client>`, for example `keycloak:admin@opencode`, `keycloak:user1@open-webui`, so you can tell terminal from browser usage;
- **key hash** = the pseudo-key `kc-<sha256(sub:azp)>`, stable per user and client.

![LiteLLM logs](screenshots/litellm-ui-logs.png)

SQL view of the latest requests:

```bash
docker compose exec -T postgres psql -U postgres -d litellm -c \
  "SELECT \"startTime\", \"user\", metadata->>'user_api_key_alias' AS alias, model, total_tokens
     FROM \"LiteLLM_SpendLogs\" ORDER BY \"startTime\" DESC LIMIT 10;"
```

The local model has no price, so cost is 0; token counts are recorded. Requests made with the master key appear without a user.

## Adding or changing models

1. Make the model available in Ollama (`docker compose exec ollama ollama pull <model>`, or restore weights offline).
2. Add an entry to `model_list` in `litellm/config.yaml` (`model: ollama_chat/<model>`, `api_base: http://ollama:11434`, `model_info`).
3. `docker compose restart litellm`.
4. Add the model to `providers.ai-platform.models` in `opencode/v2/linux/opencode.json` and `opencode/v2/windows/opencode.json` (opencode 1.x: `provider.ai-platform.models` in `opencode/v1/...`) and re-run the client installers. Open WebUI picks it up automatically from `/v1/models`.

## Useful API calls

```bash
KEY=sk-ai-platform-master-key
curl -s http://localhost:4000/v1/models -H "Authorization: Bearer $KEY"
curl -s "http://localhost:4000/v1/skills?custom_llm_provider=litellm_proxy&limit=5000" -H "Authorization: Bearer $KEY"
curl -s "http://localhost:4000/claude-code/plugins?limit=5000" -H "Authorization: Bearer $KEY"
curl -s http://localhost:4000/.well-known/skills/index.json
curl -s -X DELETE "http://localhost:4000/v1/skills/<skill_id>?custom_llm_provider=litellm_proxy" -H "Authorization: Bearer $KEY"
curl -s -X DELETE "http://localhost:4000/claude-code/plugins/<name>" -H "Authorization: Bearer $KEY"
```
