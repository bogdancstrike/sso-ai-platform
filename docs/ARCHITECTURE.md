# Architecture

This document describes the components of the SSO AI Platform, how they authenticate users, what the tokens contain, and why the design is the way it is.

## Contents

- [Components](#components)
- [Network layout and the issuer URL](#network-layout-and-the-issuer-url)
- [Authentication flows](#authentication-flows)
  - [opencode: /login (authorization code + PKCE) and refresh](#opencode-login-authorization-code--pkce-and-refresh)
  - [Open WebUI: OIDC login and token forwarding](#open-webui-oidc-login-and-token-forwarding)
  - [LiteLLM admin UI: SSO login](#litellm-admin-ui-sso-login)
  - [LiteLLM API: credential validation in custom_auth](#litellm-api-credential-validation-in-custom_auth)
- [Tokens and claims](#tokens-and-claims)
- [Session lifetimes](#session-lifetimes)
- [Skills distribution](#skills-distribution)
- [Design decisions](#design-decisions)

## Components

![Architecture](diagrams/architecture.png)

*Source: [diagrams/architecture.svg](diagrams/architecture.svg).*

| Service (compose) | Role | Persistent state |
|---|---|---|
| `keycloak` | Identity provider. Realm `ai-platform` with users, roles, three OIDC clients and the `ai-platform` login theme. Runs `start-dev --import-realm`. | Postgres database `keycloak` |
| `postgres` | Shared database server. `scripts/postgres-init.sql` creates the `keycloak` and `litellm` databases on first start. | Volume `ai-platform_pgdata` |
| `ollama` | Serves `qwen3.5:9b` with `OLLAMA_CONTEXT_LENGTH=65536`, `OLLAMA_KEEP_ALIVE=24h`. GPU reservation (removed by `docker-compose.cpu.yml`). | Volume `ai-platform_ollama` (`/root/.ollama`) |
| `ollama-pull` | One-shot: pulls the model only if `ollama show` reports it missing. | none |
| `litellm` | OpenAI-compatible gateway (OSS). Validates Keycloak tokens via `custom_auth`, routes to Ollama, records spend, hosts the skills store, the Claude Code plugin marketplace and the public skills index. Admin UI at `/ui`. | Postgres database `litellm` |
| `skills-seed` | One-shot: uploads `skills/ecc` and `skills/platform` into LiteLLM (re-uploading changed skills), registers the marketplace entries and, with `--prune`, deletes skills no longer in the folders (`scripts/seed_skills.py`). | none |
| `skills-sync` | Loop (every `SKILLS_SYNC_INTERVAL`, default 300 s): mirrors LiteLLM's skills into Open WebUI (`scripts/sync_skills_openwebui.py`). Host networking. | none |
| `open-webui` | Browser chat. Keycloak-only login, forwards the user's Keycloak access token to LiteLLM. | Volume `ai-platform_openwebui` |
| opencode (client) | Terminal coding agent (opencode 2.4.5) on the developer workstation, with the platform plugin `plugins/ai-platform/` (`server.ts`, `tui.tsx`, `account.ts`). | `~/.local/share/opencode/opencode.db` (credentials), `~/.cache/opencode/ai-platform-skills` |

Host-exposed ports: `8080` (Keycloak), `4000` (LiteLLM), `3000` (Open WebUI, container port 8080). Postgres, Ollama and the Keycloak management port `9000` (used by the health check) are reachable only on the compose network.

## Network layout and the issuer URL

An OIDC token is only accepted if its `iss` claim matches what the verifier expects. Browsers reach Keycloak at `http://localhost:8080`, containers reach it at `http://keycloak:8080`. Without care, tokens obtained through the two paths would carry different issuers.

The `keycloak` service sets:

- `KC_HOSTNAME: http://localhost:8080` - the front-channel URL and the issuer for every token.
- `KC_HOSTNAME_BACKCHANNEL_DYNAMIC: "true"` - back-channel endpoints (token, userinfo, JWKS) can be called on `http://keycloak:8080` from inside the network, while the issuer stays `http://localhost:8080/realms/ai-platform`.

Consequently:

| Consumer | Browser-facing URL | Back-channel URL |
|---|---|---|
| LiteLLM `custom_auth` | issuer check `KEYCLOAK_ISSUER=http://localhost:8080/realms/ai-platform` | JWKS `KEYCLOAK_JWKS_URL=http://keycloak:8080/.../certs` |
| LiteLLM UI SSO | `GENERIC_AUTHORIZATION_ENDPOINT=http://localhost:8080/...` | `GENERIC_TOKEN_ENDPOINT`, `GENERIC_USERINFO_ENDPOINT` on `keycloak:8080` |
| Open WebUI | authorization endpoint from discovery (localhost) | `OPENID_PROVIDER_URL=http://keycloak:8080/.../.well-known/openid-configuration` |
| opencode plugin | `KEYCLOAK_ISSUER` (default `http://localhost:8080/realms/ai-platform`) for both | same |

`skills-sync` uses `network_mode: host` because it logs in through the browser-facing URLs (`http://localhost:3000`, `http://localhost:8080`) exactly like a browser.

For a multi-machine deployment, `localhost` must be replaced by the real hostname everywhere it is browser-facing; see [INSTALLATION.md](INSTALLATION.md#hostnames-and-urls).

## Authentication flows

![Authentication flows](diagrams/auth-flows.png)

*Overview of all flows ([SVG](diagrams/auth-flows.svg)). The Mermaid sequence diagrams below give the step-by-step detail.*

### opencode: /login (authorization code + PKCE) and refresh

The `opencode` Keycloak client is public (no secret), enforces PKCE `S256` and allows the loopback redirect `http://127.0.0.1:19876/callback`. In opencode 2, the plugin `plugins/ai-platform/server.ts` registers the login as an **integration** OAuth method (`authorize`, `refresh`, `revoke`), and `plugins/ai-platform/tui.ts` provides `/login` and `/logout`. Both run in opencode's shared background service. opencode 1.x used `ai-platform-auth.ts` / `ai-platform-login.ts` with the same Keycloak flow ([OPENCODE-V1.md](OPENCODE-V1.md)).

```mermaid
sequenceDiagram
    autonumber
    actor U as User
    participant TUI as opencode TUI<br/>(tui.tsx)
    participant SV as opencode service<br/>(server.ts)
    participant B as Browser
    participant KC as Keycloak
    participant LL as LiteLLM

    U->>TUI: /login
    TUI->>SV: integration.oauth.connect(ai-platform, keycloak)
    SV->>SV: authorize(): PKCE verifier/challenge + state,<br/>loopback server 127.0.0.1:19876
    TUI->>B: open /auth?client_id=opencode&code_challenge=...&<br/>scope=openid profile email offline_access&prompt=login
    B->>KC: login form (ai-platform theme)
    U->>KC: username / password (+ remember me)
    KC-->>B: 302 http://127.0.0.1:19876/callback?code&state
    B->>SV: GET /callback (state checked)
    SV->>KC: POST /token grant_type=authorization_code + code_verifier
    KC-->>SV: access token (15 min) + offline refresh token
    SV->>SV: store credential {type: oauth, access, refresh, expires}<br/>in opencode.db
    TUI-->>U: toast "Signed in to AI Platform as <user>"

    Note over SV,LL: every model request
    alt access token about to expire
        SV->>KC: refresh(): POST /token grant_type=refresh_token
        KC-->>SV: new access + refresh token
    end
    SV->>LL: POST /v1/chat/completions<br/>Authorization: Bearer <access token>
    LL-->>SV: response (user_id = preferred_username)

    Note over U,KC: /logout
    U->>TUI: /logout
    TUI->>KC: POST /revoke token=<refresh>, token_type_hint=refresh_token
    TUI->>SV: credential.remove
```

When no credential is stored, opencode sends the placeholder API key from `opencode.json`. The plugin's `http.request` session hook sees that the request has no Keycloak token and answers it locally with an inline "Not signed in to AI Platform · Run /login" reply, so nothing reaches LiteLLM. Clients without the plugin that send the placeholder get LiteLLM's `401 Not logged in. Type /login in opencode to sign in with Keycloak.`

### Open WebUI: OIDC login and token forwarding

The `open-webui` Keycloak client is confidential (client secret `OPEN_WEBUI_CLIENT_SECRET`) and enforces PKCE `S256`, which is why Open WebUI is configured with `OAUTH_CODE_CHALLENGE_METHOD: S256`.

```mermaid
sequenceDiagram
    autonumber
    actor U as User
    participant B as Browser
    participant OW as Open WebUI
    participant KC as Keycloak
    participant LL as LiteLLM

    U->>B: http://localhost:3000
    B->>OW: GET /oauth/oidc/login
    OW-->>B: 302 to Keycloak /auth (client open-webui, code_challenge S256)
    B->>KC: login form
    U->>KC: credentials
    KC-->>B: 302 /oauth/oidc/callback?code
    B->>OW: callback
    OW->>KC: POST /token (client secret + code_verifier) via keycloak:8080
    KC-->>OW: ID token, access token, refresh token
    OW->>OW: check roles claim against OAUTH_ALLOWED_ROLES,<br/>litellm-admin -> admin, else user;<br/>create/merge account (by email)
    OW-->>B: session cookie "token"

    U->>OW: chat message
    OW->>LL: POST /v1/chat/completions<br/>Authorization: Bearer <user's Keycloak access token><br/>(OPENAI_API_CONFIGS auth_type=system_oauth)
    LL->>LL: custom_auth: verify JWT, user_id = preferred_username
    LL-->>OW: completion
    OW-->>U: answer
```

### LiteLLM admin UI: SSO login

LiteLLM OSS supports a generic OIDC provider for its admin UI (client `litellm-ui`, confidential, PKCE). The UI also keeps the username/password form (`UI_USERNAME` / `UI_PASSWORD`).

```mermaid
sequenceDiagram
    autonumber
    actor A as Admin
    participant B as Browser
    participant LL as LiteLLM /ui
    participant KC as Keycloak
    participant DB as Postgres (litellm)

    A->>B: http://localhost:4000/ui -> "Login with SSO"
    B->>LL: /sso/key/generate
    LL-->>B: 302 GENERIC_AUTHORIZATION_ENDPOINT (client litellm-ui, PKCE)
    B->>KC: login
    KC-->>B: 302 http://localhost:4000/... ?code
    B->>LL: SSO callback
    LL->>KC: GENERIC_TOKEN_ENDPOINT (keycloak:8080)
    LL->>KC: GENERIC_USERINFO_ENDPOINT
    LL->>LL: user_id = preferred_username,<br/>role from "roles": litellm-admin -> proxy_admin,<br/>litellm-user -> internal_user (default internal_user)
    LL->>DB: upsert user row (counts toward the OSS 5-user SSO limit)
    LL-->>B: UI session
```

### LiteLLM API: credential validation in custom_auth

`general_settings.custom_auth: keycloak_auth.user_api_key_auth` makes LiteLLM call the hook for every authenticated request. The hook only takes ownership of Keycloak tokens and the opencode placeholder; anything else is handed back to LiteLLM's built-in key checks.

```mermaid
sequenceDiagram
    autonumber
    participant C as Caller
    participant H as keycloak_auth.user_api_key_auth
    participant JW as Keycloak JWKS<br/>(cached 300 s)
    participant LB as LiteLLM built-in auth

    C->>H: Authorization: Bearer <credential>
    alt credential == "login-required"
        H-->>C: 401 "Not logged in. Type /login in opencode to sign in with Keycloak."
    else not a JWT, or iss != KEYCLOAK_ISSUER
        H->>LB: return the string unchanged
        LB-->>C: master key / sk-... virtual key / UI session handled as usual
    else Keycloak JWT
        H->>JW: signing key by kid
        H->>H: verify signature (RS256/ES256/PS256), iss, aud=litellm,<br/>exp, require exp/iat/sub
        alt invalid or expired
            H-->>C: 401 "Invalid Keycloak token: ..." / "Keycloak token expired, log in again"
        else roles contain litellm-admin
            H-->>C: UserAPIKeyAuth(user_id=preferred_username, role=proxy_admin)
        else roles contain litellm-user
            H-->>C: UserAPIKeyAuth(user_id=preferred_username, role=internal_user)
        else no LiteLLM role
            H-->>C: 403 "User lacks the 'litellm-user' role in Keycloak"
        end
    end
```

The returned identity also carries:

- `api_key` / `token`: `kc-` + SHA-256 of `<sub>:<azp>`, a stable pseudo-key per user and client, so spend groups by client application.
- `key_alias`: `keycloak:<username>@<client>` (for example `keycloak:admin@opencode`, `keycloak:user1@open-webui`).
- `user_email`, and `metadata = {auth: keycloak, client: <azp>, sub: <sub>}`.

## Tokens and claims

All three clients carry the same two protocol mappers:

| Mapper | Type | Effect |
|---|---|---|
| `audience-litellm` | `oidc-audience-mapper` | adds `litellm` to `aud` of the access token (not the ID token) |
| `realm-roles-flat` | `oidc-usermodel-realm-role-mapper` | adds a flat `roles` array with the user's realm roles to the access token, ID token and userinfo |

Claims that the platform relies on:

| Claim | Example | Used by |
|---|---|---|
| `iss` | `http://localhost:8080/realms/ai-platform` | `custom_auth` (must equal `KEYCLOAK_ISSUER`) |
| `aud` | contains `litellm` | `custom_auth` (`KEYCLOAK_AUDIENCE`) |
| `exp`, `iat`, `sub` | | `custom_auth` (required) |
| `preferred_username` | `user1` | LiteLLM `user_id` (API and UI SSO), opencode "Signed in as" toast |
| `email` | `user1@example.com` | LiteLLM `user_email`, Open WebUI account merge |
| `roles` | `["litellm-user", "offline_access", ...]` | `custom_auth`, LiteLLM UI SSO role mapping, Open WebUI role management |
| `realm_access.roles` | same roles | `custom_auth` (merged with `roles`) |
| `azp` | `opencode`, `open-webui` | `custom_auth` (client in spend logs) |
| `scope` | includes `offline_access` for opencode | refresh token is an offline token |

## Session lifetimes

Configured in `keycloak/realm-ai-platform.json`:

| Setting | Value | Meaning |
|---|---|---|
| `accessTokenLifespan` | 900 s (15 min) | opencode refreshes 30 s before expiry |
| `ssoSessionIdleTimeout` / `ssoSessionMaxLifespan` | 36000 s (10 h) / 86400 s (24 h) | browser SSO session without "Remember me" |
| `ssoSessionIdleTimeoutRememberMe` / `ssoSessionMaxLifespanRememberMe` | 2592000 s (30 days) | browser SSO session with "Remember me" |
| `offlineSessionIdleTimeout` | 2592000 s (30 days) | opencode is logged out after 30 days without use |
| `offlineSessionMaxLifespanEnabled` / `offlineSessionMaxLifespan` | `true` / 2592000 s (30 days) | opencode must log in again 30 days after `/login`; until then it survives restarts and reboots (tokens in `auth.json`) |

## Skills distribution

![Skills pipeline](diagrams/skills-pipeline.png)

LiteLLM is the only source of skills for the clients. `skills-seed` loads `skills/ecc` and `skills/platform` into LiteLLM's database; opencode downloads them from `/.well-known/skills/index.json` at start-up; `skills-sync` copies them into Open WebUI. Full details: [SKILLS.md](SKILLS.md).

## Design decisions

**Keycloak tokens directly as API credentials (no per-user virtual keys).** Users never handle API keys. Revoking a user in Keycloak stops API access within one access-token lifetime (15 min), and usage is attributed to the real identity.

**OSS `custom_auth` hook instead of LiteLLM's JWT auth.** LiteLLM's built-in JWT authentication (`enable_jwt_auth`) is an Enterprise feature. A `custom_auth` hook is available in OSS. The hook is small, verifies the token fully (JWKS signature, issuer, audience, expiry) and returns any non-Keycloak credential unchanged, so the master key, `sk-` virtual keys and the admin UI session keep working through LiteLLM's normal path.

**Audience `litellm` on every client.** Tokens from all three clients are valid for LiteLLM, and LiteLLM rejects Keycloak tokens minted for anything else.

**Flat `roles` claim.** LiteLLM UI SSO (`GENERIC_ROLE_MAPPINGS_GROUP_CLAIM`), Open WebUI (`OAUTH_ROLES_CLAIM`) and the hook all read a single top-level array instead of the nested `realm_access.roles`.

**Open WebUI `auth_type: system_oauth`.** Open WebUI forwards each user's own Keycloak access token to LiteLLM instead of a shared API key. LiteLLM therefore sees and accounts every user individually, and the same role checks apply to browser and terminal use.

**`BYPASS_MODEL_ACCESS_CONTROL=true` in Open WebUI.** Open WebUI's own model permissions would hide models from non-admin users unless each model is granted explicitly. Access is already enforced by LiteLLM on every request, so Open WebUI defers to it.

**PKCE everywhere.** All three clients require `S256`. opencode is a public client, so PKCE is what protects its code exchange; for the confidential clients it is defence in depth.

**Loopback redirect for opencode.** The plugin starts a short-lived HTTP listener on `127.0.0.1:19876` and opens the system browser itself (the pattern used by other CLI agents). The user sees the normal Keycloak login page, including "Remember me" and the custom theme.

**64k context window.** opencode's system prompt plus the skill list must fit together with the conversation. With the original set of 328 skills this was about 50k tokens (the skill list alone about 25k); with 32k the request overflowed (`prompt is longer than the context length`) and opencode entered a compaction loop. The set is now 70 skills (69 curated ECC skills plus the platform's `openspec`), which leaves ample headroom; the opencode plugin also shortens each skill description in its synced copy to 160 characters (`AI_PLATFORM_SKILL_DESCRIPTION_MAX`); the SKILL.md body the model reads when it loads a skill is unchanged. `OLLAMA_CONTEXT_LENGTH=65536`, LiteLLM `max_input_tokens: 65536` and opencode `limit.context: 65536` are aligned. On an RTX 3080 (10 GB) the model then runs about 86% on GPU and 14% on CPU because the KV cache spills into system RAM.

**`qwen3.5:9b` on Ollama 0.40.19.** The model supports tool calling, thinking and image input and fits a 10 GB GPU at Q4_K_M. Qwen 3.5 requires Ollama 0.40 or newer.

**LiteLLM as the single source of truth for skills.** Skills are loaded once into LiteLLM. Clients pull from LiteLLM over the LAN, with digest checks, so nothing depends on GitHub at run time.

**Self-contained opencode plugins.** Both plugins declare the few opencode types they use locally instead of importing `@opencode-ai/plugin`, and use only Node/Bun built-ins (including a minimal ZIP reader). They have no package dependency of their own.

**Spec-driven development enforced in opencode.** A rules file (`instructions`) and an edit guard (a tool `execute.before` hook) make the model load the `openspec` skill and write a proposal, spec deltas and tasks under `openspec/` before editing code, so changes are reviewed as specifications first. See [OPENCODE.md](OPENCODE.md#spec-driven-development-enforcement).

**Locked-down opencode.** Policies allow only the `ai-platform` provider and integration and remove the `webfetch`/`websearch`/`browser` tools; `share` is disabled, updates and automations are off, so the client never talks to anything other than the platform. Reads are allowed, but every edit, shell command and access outside the project asks the developer first. See [OPENCODE.md](OPENCODE.md#production-configuration-explained-opencodejson).
