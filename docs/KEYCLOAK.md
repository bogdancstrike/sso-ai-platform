# Keycloak

Keycloak 26.4 is the single identity provider of the SSO AI Platform. This document covers the realm `ai-platform`, its clients, users, roles and mappers, the custom login theme, and the common administration tasks.

![Keycloak login page](screenshots/keycloak-login-dark.png)

## Contents

- [Deployment](#deployment)
- [Realm settings](#realm-settings)
- [Sessions and token lifetimes](#sessions-and-token-lifetimes)
- [Roles](#roles)
- [Users](#users)
- [Clients](#clients)
- [Protocol mappers](#protocol-mappers)
- [Login theme](#login-theme)
  - [Structure](#structure)
  - [Customising](#customising)
  - [Browser compatibility](#browser-compatibility)
- [Admin tasks](#admin-tasks)
  - [Using kcadm.sh](#using-kcadmsh)
  - [Add a user](#add-a-user)
  - [Grant or revoke a role](#grant-or-revoke-a-role)
  - [Reset a password, disable a user, end sessions](#reset-a-password-disable-a-user-end-sessions)
  - [Change client redirect URIs or secrets](#change-client-redirect-uris-or-secrets)
  - [Applying changes from realm-ai-platform.json](#applying-changes-from-realm-ai-platformjson)
- [Production checklist](#production-checklist)

## Deployment

| Item | Value |
|---|---|
| Image | `quay.io/keycloak/keycloak:26.4` |
| Command | `start-dev --import-realm` |
| URL | http://localhost:8080 (admin console: http://localhost:8080/admin) |
| Master realm admin | `KC_ADMIN_USER` / `KC_ADMIN_PASSWORD` (default `admin` / `admin`), created on the first start only |
| Database | Postgres database `keycloak` (`KC_DB_URL=jdbc:postgresql://postgres:5432/keycloak`) |
| Hostname | `KC_HOSTNAME=http://localhost:8080`, `KC_HOSTNAME_BACKCHANNEL_DYNAMIC=true` (same issuer for browsers and containers, see [ARCHITECTURE.md](ARCHITECTURE.md#network-layout-and-the-issuer-url)) |
| Health | `KC_HEALTH_ENABLED=true`; the compose health check queries `/health/ready` on management port 9000 with bash `/dev/tcp` (the image has no curl) |
| Mounted | `keycloak/realm-ai-platform.json` -> `/opt/keycloak/data/import/`, `keycloak/themes/ai-platform` -> `/opt/keycloak/themes/ai-platform` (both read-only) |

## Realm settings

From `keycloak/realm-ai-platform.json`:

| Setting | Value |
|---|---|
| `realm` / `displayName` | `ai-platform` / `SSO AI Platform` |
| `sslRequired` | `none` (HTTP for a local setup; change for production) |
| `registrationAllowed` | `false` (users are created by administrators) |
| `loginWithEmailAllowed` | `true` |
| `loginTheme` | `ai-platform` |
| `rememberMe` | `true` |
| `accessTokenLifespan` | 900 s (15 min) |
| `ssoSessionIdleTimeout` / `ssoSessionMaxLifespan` | 36000 s (10 h) / 86400 s (24 h) |
| `ssoSessionIdleTimeoutRememberMe` / `ssoSessionMaxLifespanRememberMe` | 2592000 s (30 days) each |
| `offlineSessionIdleTimeout` | 2592000 s (30 days), used by opencode's offline refresh token |
| `offlineSessionMaxLifespanEnabled` / `offlineSessionMaxLifespan` | `true` / 2592000 s (30 days): opencode must log in again 30 days after `/login` |

Issuer: `http://localhost:8080/realms/ai-platform`. Discovery: http://localhost:8080/realms/ai-platform/.well-known/openid-configuration.

## Sessions and token lifetimes

| What | Default | Realm attribute | Admin console |
|---|---|---|---|
| Access token lifetime (all clients) | 15 min | `accessTokenLifespan` = 900 | Realm settings -> Tokens -> Access token lifespan |
| Browser SSO session idle | 10 h | `ssoSessionIdleTimeout` = 36000 | Realm settings -> Sessions -> SSO Session Idle |
| Browser SSO session max | 24 h | `ssoSessionMaxLifespan` = 86400 | Realm settings -> Sessions -> SSO Session Max |
| SSO session idle / max with "Remember me" | 30 days / 30 days | `ssoSessionIdleTimeoutRememberMe`, `ssoSessionMaxLifespanRememberMe` = 2592000 | Realm settings -> Sessions -> SSO Session Idle / Max Remember Me |
| Offline session idle (opencode) | 30 days | `offlineSessionIdleTimeout` = 2592000 | Realm settings -> Sessions -> Offline Session Idle |
| Offline session max (opencode) | 30 days after `/login` | `offlineSessionMaxLifespanEnabled` = true, `offlineSessionMaxLifespan` = 2592000 | Realm settings -> Sessions -> Offline Session Max Limited / Offline Session Max |

What this means for users:

- **opencode** stays logged in across restarts and reboots: the tokens are in opencode 2's database `~/.local/share/opencode/opencode.db` (Windows `%USERPROFILE%\.local\share\opencode\opencode.db`; opencode 1.x: `auth.json` in the same folder), and the plugin refreshes the 15-minute access token with the offline refresh token. Re-login is forced **30 days after `/login`** (default: one month). `/logout` revokes the offline session immediately.
- **Open WebUI and the LiteLLM UI** use the browser SSO session: 10 h idle / 24 h max, or 30 days with "Remember me".

Change the values in the admin console (paths above) or with `kcadm.sh` (see [Using kcadm.sh](#using-kcadmsh)):

```bash
kc update realms/ai-platform -s offlineSessionMaxLifespan=7776000          # opencode: re-login every 90 days
kc update realms/ai-platform -s offlineSessionIdleTimeout=604800           # opencode: logged out after 7 idle days
kc update realms/ai-platform -s offlineSessionMaxLifespanEnabled=false     # no absolute limit (idle timeout only)
kc update realms/ai-platform -s accessTokenLifespan=600                    # 10-minute access tokens
kc get realms/ai-platform --fields accessTokenLifespan,offlineSessionIdleTimeout,offlineSessionMaxLifespanEnabled,offlineSessionMaxLifespan
```

New limits apply to sessions as they are checked; existing offline sessions are measured from their original login. Editing these values in `keycloak/realm-ai-platform.json` only affects **new installations**, because the import skips an existing realm; on a running system use the admin console / `kcadm.sh`, or re-import with `scripts/reset-keycloak.sh` (deletes all Keycloak data).

## Roles

| Realm role | Meaning | LiteLLM API (`custom_auth`) | LiteLLM UI SSO | Open WebUI |
|---|---|---|---|---|
| `litellm-admin` | Platform administrator | `proxy_admin` | `proxy_admin` | `admin` |
| `litellm-user` | May use the models | `internal_user` | `internal_user` | `user` |
| neither | No access | 403 `User lacks the 'litellm-user' role in Keycloak` | default role `internal_user` | login refused (`OAUTH_ALLOWED_ROLES`) |

`litellm-admin` takes precedence when a user has both. `offline_access` (default Keycloak role) is required for opencode's offline refresh token; the seeded users have it explicitly.

## Users

| Username | Password | Email | Realm roles |
|---|---|---|---|
| `admin` | `admin` | `admin@example.com` | `default-roles-ai-platform`, `offline_access`, `litellm-admin`, `litellm-user` |
| `user1` ... `user5` | `user1` ... `user5` | `user1@example.com` ... `user5@example.com` | `default-roles-ai-platform`, `offline_access`, `litellm-user` |

All are enabled, have verified emails and non-temporary passwords. The realm `admin` user is distinct from the master realm admin, although both default to `admin` / `admin`.

## Clients

| | `open-webui` | `litellm-ui` | `opencode` |
|---|---|---|---|
| Name | AI Platform Chat (Open WebUI) | AI Platform Gateway (LiteLLM) | AI Platform CLI (opencode) |
| Type | confidential (`client-secret`) | confidential (`client-secret`) | public |
| Secret | `open-webui-secret` (= `OPEN_WEBUI_CLIENT_SECRET`) | `litellm-ui-secret` (= `LITELLM_UI_CLIENT_SECRET`) | none |
| Flows | standard flow only | standard flow only | standard flow; device authorization grant enabled (`oauth2.device.authorization.grant.enabled`), not used by the plugins |
| PKCE | `S256` required | `S256` required | `S256` required |
| Root / base URL | `http://localhost:3000` | `http://localhost:4000` | - |
| Redirect URIs | `http://localhost:3000/*` | `http://localhost:4000/*` | `http://127.0.0.1:19876/callback`, `http://localhost:19876/callback` |
| Post-logout redirect | `http://localhost:3000/*` | `http://localhost:4000/*` | `http://127.0.0.1:19876/*` |
| Web origins | `+` | `+` | none |
| Direct access grants | off | off | off |

Because PKCE is enforced on `open-webui`, Open WebUI must send a code challenge (`OAUTH_CODE_CHALLENGE_METHOD=S256`); without it the login fails (see [TROUBLESHOOTING.md](TROUBLESHOOTING.md#open-webui-sign-in-failed-401)).

## Protocol mappers

Every client has the same two mappers:

| Mapper | Type | Configuration | Result |
|---|---|---|---|
| `audience-litellm` | `oidc-audience-mapper` | `included.custom.audience=litellm`, access token: yes, ID token: no, introspection: yes | `aud` contains `litellm`, required by LiteLLM's hook (`KEYCLOAK_AUDIENCE`) |
| `realm-roles-flat` | `oidc-usermodel-realm-role-mapper` | `claim.name=roles`, multivalued, String; access token, ID token, userinfo, introspection: yes | top-level `roles` array read by LiteLLM (hook and UI SSO) and Open WebUI |

Example access token payload (abridged) for `user1` via opencode:

```json
{
  "iss": "http://localhost:8080/realms/ai-platform",
  "aud": ["litellm", "account"],
  "azp": "opencode",
  "preferred_username": "user1",
  "email": "user1@example.com",
  "roles": ["default-roles-ai-platform", "offline_access", "litellm-user", "uma_authorization"],
  "realm_access": {"roles": ["default-roles-ai-platform", "offline_access", "litellm-user", "uma_authorization"]},
  "scope": "openid profile email offline_access"
}
```

The exact `aud` and `roles` lists depend on Keycloak's default client scopes; what matters is that `litellm` is in `aud` and the LiteLLM role is in `roles`.

## Login theme

The realm's `loginTheme` is `ai-platform`, a custom theme in `keycloak/themes/ai-platform/login/`. It renders every page of the login flow (login, password update, errors, ...).

Screenshots: [dark](screenshots/keycloak-login-dark.png), [light](screenshots/keycloak-login-light.png), [mobile](screenshots/keycloak-login-mobile.png).

### Structure

| File | Purpose |
|---|---|
| `login/theme.properties` | `parent=base` (Keycloak's bare theme, **no PatternFly**), `styles=css/ai-platform.css`, `locales=en`, and the mapping of Keycloak's CSS class hooks (`kcInputClass`, `kcButtonPrimaryClass`, ...) to the theme's `aip-*` classes, so the stock form templates (`login.ftl`, `login-update-password.ftl`, ...) render with the theme's styles |
| `login/template.ftl` | The page layout macro `registrationLayout` used by every login page |
| `login/resources/css/ai-platform.css` | All styles: CSS variables for the dark palette, `html.aip-light` overrides for the light palette, layout, form controls, responsive breakpoints |
| `login/resources/img/logo.svg` | Logo (code brackets around an AI spark on a two-unit server stack) and favicon |
| `login/messages/messages_en.properties` | Text overrides (`loginAccountTitle=Welcome back`, `doLogIn=Sign in`, `usernameOrEmail`, `rememberMe`, ...) |

Layout:

- Split screen: a decorative illustration panel on the left (one third of the width; 38% below 1100 px; hidden below 860 px) with animated rings, the platform mark, "AI Platform" and "Code with AI agents. On your own infrastructure."; the form panel on the right (two thirds).
- The card shows the logo and "AI Platform", the page title, the subtitle "Please sign in to continue", messages, the form (username/email, password with visibility toggle, **Remember me**, **Forgot password?** when enabled), and the footer "Protected by single sign-on".
- Theme toggle (top right): **dark by default**; choosing light stores `aip-theme=light` in `localStorage`. A small inline ES5 script applies the stored choice before the first paint, so there is no flash.
- Animations are disabled under `prefers-reduced-motion: reduce`.
- No external fonts, scripts or CDNs (air-gap safe). Keycloak's own `authChecker.js` module is still loaded from the base theme resources.

### Customising

1. Edit files under `keycloak/themes/ai-platform/login/` (texts in `messages/messages_en.properties`, colours in the `:root` and `html.aip-light` blocks of `ai-platform.css`, logo in `img/logo.svg`, layout in `template.ftl`).
2. The theme directory is bind-mounted. Keycloak in `start-dev` mode does not cache themes, so reloading the login page usually shows the change; otherwise `docker compose restart keycloak`.
3. To add a language, add `messages/messages_<lang>.properties`, extend `locales=` in `theme.properties`, and enable internationalisation in the realm; the template already renders a locale switcher when more than one locale is supported.
4. To use a different theme for one realm only, change **Realm settings -> Themes -> Login theme** in the admin console (or `loginTheme` in the realm JSON).

Keep the class hooks in `theme.properties` when editing; the stock `login.ftl` uses them to produce the `aip-*` markup.

### Browser compatibility

The stylesheet deliberately uses only features supported by Firefox 73+, Chrome 70+ and Safari 12+. Avoided on purpose: `clamp()`/`min()`/`max()`, `backdrop-filter`, `aspect-ratio`, `:is()`/`:where()`, `:focus-visible`, `inset`, and flex `gap` (Safari < 14.1). CSS custom properties are used (supported since Firefox 31). The inline scripts are ES5. When customising, keep to the same feature set if older browsers must be supported.

## Admin tasks

Use the admin console (http://localhost:8080/admin, master realm admin, then switch to realm **ai-platform**) or the `kcadm.sh` CLI inside the container.

### Using kcadm.sh

Log in once per container lifetime (the credentials are cached in the container):

```bash
docker compose exec keycloak /opt/keycloak/bin/kcadm.sh config credentials \
  --server http://localhost:8080 --realm master --user admin --password admin
```

To shorten the following commands:

```bash
kc() { docker compose exec -T keycloak /opt/keycloak/bin/kcadm.sh "$@"; }
kc get users -r ai-platform --fields username,email,enabled
```

### Add a user

```bash
kc create users -r ai-platform \
  -s username=jdoe -s enabled=true -s emailVerified=true \
  -s email=jdoe@example.com -s firstName=John -s lastName=Doe
kc set-password -r ai-platform --username jdoe --new-password 'Change-me-1' --temporary
kc add-roles -r ai-platform --uusername jdoe --rolename litellm-user
```

`--temporary` forces a password change at first login (rendered by the theme). New users get `default-roles-ai-platform`, which includes `offline_access` by Keycloak default.

Admin console: **Users -> Add user**, then **Credentials -> Set password**, then **Role mapping -> Assign role -> Filter by realm roles -> litellm-user**.

Note: the user can use the API, opencode and Open WebUI immediately. LiteLLM admin UI SSO is limited to 5 users in LiteLLM OSS ([LITELLM.md](LITELLM.md#ui-login-and-the-5-user-sso-limit)).

### Grant or revoke a role

```bash
kc add-roles    -r ai-platform --uusername jdoe --rolename litellm-admin
kc remove-roles -r ai-platform --uusername jdoe --rolename litellm-admin
kc get-roles    -r ai-platform --uusername jdoe --fields name
```

Roles are read from the token, so a change takes effect at the next token issue: within 15 minutes for opencode (next refresh), at the next login for Open WebUI and the LiteLLM UI. To apply immediately, end the user's sessions (below) so they must log in again.

### Reset a password, disable a user, end sessions

```bash
kc set-password -r ai-platform --username user1 --new-password 'N3w-pass'
USER_ID=$(kc get users -r ai-platform -q username=user1 --fields id --format csv --noquotes)
kc update users/$USER_ID -r ai-platform -s enabled=false     # disable
kc create users/$USER_ID/logout -r ai-platform               # end all sessions, incl. offline (opencode)
```

After a logout or disable, opencode's next refresh fails and the user sees "Keycloak token expired, log in again" or "Invalid Keycloak token"; access tokens already issued remain valid until they expire (max. 15 minutes).

### Change client redirect URIs or secrets

```bash
CID=$(kc get clients -r ai-platform -q clientId=open-webui --fields id --format csv --noquotes)
kc update clients/$CID -r ai-platform \
  -s 'redirectUris=["https://chat.example.internal/*"]' \
  -s 'attributes."post.logout.redirect.uris"=https://chat.example.internal/*' \
  -s rootUrl=https://chat.example.internal -s baseUrl=https://chat.example.internal
kc update clients/$CID -r ai-platform -s secret=<new-secret>     # then set OPEN_WEBUI_CLIENT_SECRET and `docker compose up -d`
```

Same for `litellm-ui` (`LITELLM_UI_CLIENT_SECRET`). For `opencode`, add a redirect URI if you change `KEYCLOAK_CALLBACK_PORT`.

### Applying changes from realm-ai-platform.json

`--import-realm` imports the file only if the realm does not exist yet. Edits to the JSON after the first start are silently ignored. Options:

- apply the same change with the admin console or `kcadm.sh` (keeps users and sessions), or
- drop and re-import: `scripts/reset-keycloak.sh` (deletes all Keycloak data including hand-made users; everyone logs in again). See [INSTALLATION.md](INSTALLATION.md#resetting).

Keep the JSON in sync with live changes if you rely on it for new installations.

## Production checklist

- Change all user passwords, the master admin password and both client secrets (and the matching `.env` values).
- Set `KC_HOSTNAME` to the public HTTPS URL, update all client URLs, and set `sslRequired` to `external`.
- Run `start` instead of `start-dev` (requires hostname and TLS / proxy configuration; see the Keycloak documentation for `--proxy-headers`).
- Consider connecting a corporate directory (LDAP/AD user federation) or an upstream IdP and mapping groups to `litellm-user` / `litellm-admin`.
- Remove the example users `user1` ... `user5`.
