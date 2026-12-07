# opencode 1.x client (legacy)

> **Legacy.** The current client is opencode 2, see [OPENCODE.md](OPENCODE.md). This page documents the opencode 1.19.6 integration kept in `opencode/v1/` for workstations that cannot upgrade yet. v1 and v2 cannot be installed side by side for one user: both use `~/.config/opencode`.

The terminal coding agent of the SSO AI Platform is [opencode](https://github.com/sst/opencode) v1.19.6 with two platform plugins. Users log in with Keycloak from inside the TUI (`/login`), and every model request goes to LiteLLM with the user's own Keycloak access token.

![opencode TUI](screenshots/opencode-tui.png)

## Contents

- [Files](#files)
- [Installation](#installation)
  - [Linux / macOS](#linux--macos)
  - [Windows](#windows)
  - [Pointing the client at another server](#pointing-the-client-at-another-server)
  - [What the installer changes](#what-the-installer-changes)
  - [Uninstall](#uninstall)
- [Daily use](#daily-use)
- [Sessions: how long you stay logged in](#sessions-how-long-you-stay-logged-in)
- [Spec-driven development enforcement](#spec-driven-development-enforcement)
- [Configuration explained (opencode.json)](#configuration-explained-opencodejson)
- [Plugin internals](#plugin-internals)
  - [Server plugin: ai-platform-auth.ts](#server-plugin-ai-platform-authts)
  - [TUI plugin: ai-platform-login.ts](#tui-plugin-ai-platform-logints)
  - [Skills sync](#skills-sync)
- [Environment variables](#environment-variables)
- [Troubleshooting](#troubleshooting)

## Files

`opencode/v1/linux/` and `opencode/v1/windows/` contain identical configuration and plugins; only the installer scripts differ.

| File | Purpose |
|---|---|
| `opencode.json` | Provider `ai-platform` (LiteLLM), model, lock-down settings |
| `tui.json` | Registers the TUI plugin |
| `ai-platform-rules.md` | Platform rules (spec-driven development with the `openspec` skill), added to every session via `instructions` |
| `plugins/ai-platform-auth.ts` | Server plugin: Keycloak login (auth code + PKCE), token storage and refresh, bearer injection, skills sync |
| `tui-plugins/ai-platform-login.ts` | TUI plugin: `/login`, `/logout`, "Not logged in" toast |
| `install.sh` / `uninstall.sh` | Linux and macOS (bash + python3) |
| `install.ps1` / `uninstall.ps1` | Windows (PowerShell 5.1+ or 7+) |

## Installation

Prerequisites: opencode v1.19.6 on `PATH` (or install it from the offline bundle with `--with-binaries` / `-WithBinaries`), network access to the server's ports 4000 (LiteLLM) and 8080 (Keycloak), and a browser on the workstation. The Linux installer needs `python3`.

### Linux / macOS

```bash
./opencode/v1/linux/install.sh                    # config + plugins only
./opencode/v1/linux/install.sh --with-binaries    # also install opencode from airgap/dependencies/opencode
./opencode/v1/linux/install.sh --airgap           # --with-binaries + offline environment
```

| Flag | Effect |
|---|---|
| (none) | Copies plugins, merges `opencode.json` and `tui.json`; seeds the plugin runtime if the bundle exists |
| `--with-binaries` | Also extracts `airgap/dependencies/opencode/opencode-linux-x64.tar.gz` (or `opencode-linux-x64-baseline.tar.gz` when the CPU has no AVX2) to `~/.opencode/bin/opencode`. `PATH` is not changed by this flag alone. |
| `--airgap` | `--with-binaries` plus `~/.config/opencode/airgap.env` with `OPENCODE_DISABLE_MODELS_FETCH=1`, `OPENCODE_DISABLE_LSP_DOWNLOAD=1`, `OPENCODE_DISABLE_AUTOUPDATE=1`, sourced from `~/.bashrc` together with `export PATH="$HOME/.opencode/bin:$PATH"` |

Environment: `LITELLM_URL` (default `http://localhost:4000`) sets the provider `baseURL`. `XDG_CONFIG_HOME` / `XDG_CACHE_HOME` are honoured.

### Windows

```powershell
powershell -ExecutionPolicy Bypass -File .\opencode\v1\windows\install.ps1
powershell -ExecutionPolicy Bypass -File .\opencode\v1\windows\install.ps1 -LiteLLMUrl http://llm.example.internal:4000
powershell -ExecutionPolicy Bypass -File .\opencode\v1\windows\install.ps1 -WithBinaries
powershell -ExecutionPolicy Bypass -File .\opencode\v1\windows\install.ps1 -Airgap
```

| Parameter | Effect |
|---|---|
| `-LiteLLMUrl <url>` | Provider `baseURL` = `<url>/v1` (default: `$env:LITELLM_URL`, else `http://localhost:4000`) |
| `-WithBinaries` | Extracts `airgap\dependencies\opencode\opencode-windows-x64.zip` to `%USERPROFILE%\.opencode\bin` and adds it to the user `PATH` |
| `-Airgap` | `-WithBinaries` plus user environment variables `OPENCODE_DISABLE_MODELS_FETCH`, `OPENCODE_DISABLE_LSP_DOWNLOAD`, `OPENCODE_DISABLE_AUTOUPDATE` = `1` |

The config directory is `%USERPROFILE%\.config\opencode` (or `$env:XDG_CONFIG_HOME\opencode`). Open a new terminal after `-WithBinaries` / `-Airgap`.

### Pointing the client at another server

Two values must match the server:

1. **LiteLLM URL**: installer `LITELLM_URL=http://<host>:4000` (Linux) or `-LiteLLMUrl http://<host>:4000` (Windows). It is written into `opencode.json` and also used for the skills sync (`baseURL` without `/v1`).
2. **Keycloak issuer**: environment variable `KEYCLOAK_ISSUER=http://<host>:8080/realms/ai-platform`, read by both plugins **at run time** (it is not stored in the config). Set it permanently in the shell profile (Linux) or as a user environment variable (Windows):

   ```bash
   echo 'export KEYCLOAK_ISSUER=http://sso.example.internal:8080/realms/ai-platform' >> ~/.bashrc
   ```

   ```powershell
   [Environment]::SetEnvironmentVariable("KEYCLOAK_ISSUER", "http://sso.example.internal:8080/realms/ai-platform", "User")
   ```

The issuer must be identical to the server's `KC_HOSTNAME` realm URL and to LiteLLM's `KEYCLOAK_ISSUER`, otherwise LiteLLM does not recognise the token as a Keycloak token. The redirect URI `http://127.0.0.1:19876/callback` stays the same.

### What the installer changes

1. Copies `plugins/ai-platform-auth.ts`, `tui-plugins/ai-platform-login.ts` and `ai-platform-rules.md` into the global config directory (`~/.config/opencode`).
2. Merges `opencode.json` into the existing `~/.config/opencode/opencode.json` (backup `opencode.json.bak.<yyyymmddHHMMSS>`):
   - objects are merged recursively, lists are unioned, scalars are overwritten;
   - the `ai-platform` provider is **replaced wholesale** (removed models disappear);
   - `provider.ai-platform.options.baseURL` is set to `<LITELLM_URL>/v1`;
   - `skills.paths` gets the skills cache directory (`~/.cache/opencode/ai-platform-skills`, created if missing);
   - `instructions` gets the absolute path of `~/.config/opencode/ai-platform-rules.md`;
   - the `command` entries `spec`, `specs`, `openspec`, `openspecs` are merged in.
3. Merges `tui.json` (backup kept), registering `./tui-plugins/ai-platform-login.ts`.
4. If `airgap/dependencies/npm/opencode-config-node_modules.tar.gz` (Windows: `.zip`) exists, seeds the opencode plugin runtime (`node_modules`, `package.json`, `package-lock.json`) into `~/.config/opencode` and, if present, `~/.opencode`. If the existing `package.json` has dependencies other than `@opencode-ai/plugin`, only `node_modules` is seeded and a `note` is printed.
5. Optional binaries and offline environment (flags above).

Existing user settings are preserved. Because `enabled_providers` is a list, a user who had other providers enabled keeps them; a fresh install contains only `ai-platform`.

### Uninstall

```bash
./opencode/v1/linux/uninstall.sh
```

```powershell
powershell -ExecutionPolicy Bypass -File .\opencode\v1\windows\uninstall.ps1
```

Removes both plugin files, `ai-platform-rules.md` and its `instructions` entry, the `ai-platform` provider, `enabled_providers` if it is exactly `["ai-platform"]`, `model`/`small_model` if they start with `ai-platform/`, the skills path, the TUI plugin entry, the stored `ai-platform` credential in `auth.json`, and the skills cache. Not removed: the opencode binary in `~/.opencode/bin`, the seeded `node_modules`, `airgap.env` and its `~/.bashrc` line (Linux), the `OPENCODE_DISABLE_*` user variables and the `PATH` entry (Windows), and the `.bak.*` backups.

## Daily use

| Action | How |
|---|---|
| Log in | Start `opencode`, type `/login`. The browser opens the Keycloak page; after login the TUI shows "Signed in to AI Platform as `<user>`". If the browser does not open, the toast shows the URL to open manually (on the same machine). |
| Log in from the CLI | `opencode auth login -p ai-platform` |
| Log in through the provider dialog | `/connect` -> **AI Platform** -> "Login with Keycloak (browser)" |
| Log out | `/logout` - revokes the refresh token at Keycloak and deletes the stored credential |
| Choose model | `/models` lists only **AI Platform -> Qwen3.5 9B** |
| Spec-driven work | Just ask ("Add a /version endpoint"): opencode loads `openspec`, writes the proposal under `openspec/` and asks for approval. Or start explicitly: `/spec <request>` (also `/specs`, `/openspec`, `/openspecs`) |
| Use a skill | Ask for it by name ("load the django-security skill ..."); the 70 platform skills appear in opencode's skill list |

You stay logged in across restarts and reboots; re-login is forced 30 days after `/login` (see [Sessions](#sessions-how-long-you-stay-logged-in)). The access token (15 minutes) is refreshed automatically.

Both commands are also in the command palette under **Account** ("Login (AI Platform SSO)", "Logout (AI Platform SSO)").

## Sessions: how long you stay logged in

opencode stays logged in across opencode restarts and PC reboots. The tokens are stored by opencode in `auth.json`:

- Linux / macOS: `~/.local/share/opencode/auth.json` (or `$XDG_DATA_HOME/opencode/auth.json`)
- Windows: `%USERPROFILE%\.local\share\opencode\auth.json`

The access token lives 15 minutes and is refreshed automatically with the offline refresh token (scope `offline_access`), so there is nothing to do day to day. With the default realm settings:

| What | Lifetime | Realm setting |
|---|---|---|
| Access token (sent to LiteLLM) | 15 minutes, refreshed automatically 30 s before expiry | `accessTokenLifespan` = 900 |
| opencode offline session, idle | 30 days without any use | `offlineSessionIdleTimeout` = 2592000 |
| opencode offline session, absolute | **30 days after `/login`**, then re-login is forced | `offlineSessionMaxLifespanEnabled` = true, `offlineSessionMaxLifespan` = 2592000 |
| Browser SSO session (Open WebUI, LiteLLM UI), idle / max | 10 h / 24 h | `ssoSessionIdleTimeout` = 36000, `ssoSessionMaxLifespan` = 86400 |
| Browser SSO session with "Remember me", idle / max | 30 days / 30 days | `ssoSessionIdleTimeoutRememberMe` = 2592000, `ssoSessionMaxLifespanRememberMe` = 2592000 |
| `/logout` in opencode | immediate (refresh token revoked at Keycloak) | - |

In short: a user logs in once a month (default), or earlier after `/logout`, an admin "sign out", a disabled account or a realm reset. The limits are realm settings, not client settings; administrators change them in Keycloak (admin console **Realm settings -> Sessions** and **Realm settings -> Tokens**, or `kcadm.sh update realms/ai-platform -s offlineSessionMaxLifespan=<seconds>`). See [KEYCLOAK.md](KEYCLOAK.md#sessions-and-token-lifetimes).

## Spec-driven development enforcement

The platform makes opencode follow the `openspec` skill (OpenSpec-style spec-driven development, see [SKILLS.md](SKILLS.md#the-openspec-skill-spec-driven-development)) for any request to implement, add, change, refactor, migrate, design or plan a feature, module, service, API, app or platform. Three layers, all verified by test:

| Layer | Where | Effect |
|---|---|---|
| 1. Rules file | `~/.config/opencode/ai-platform-rules.md`, registered in `opencode.json` `instructions` by the installer | Tells the model: first action = load the `openspec` skill; create `openspec/changes/<change-id>/` with `proposal.md`, `tasks.md` and spec deltas; stop and ask for approval; implement only after approval; then archive |
| 2. System prompt hook | plugin hook `experimental.chat.system.transform` in `ai-platform-auth.ts` | Appends the same policy to every system prompt (works even if `instructions` was edited away) |
| 3. Edit guard | plugin hook `tool.execute.before` in `ai-platform-auth.ts` | Blocks the tools `edit`, `write`, `patch`, `apply_patch`, `multiedit` on any file outside an `openspec/` directory until the `openspec` skill has been loaded in the current session. The model receives a tool error ("editing code is blocked until you load the `openspec` skill ...") and then follows the workflow |

Exceptions by policy: typos, formatting, comment-only edits, a one-line bug fix with an obvious cause, and pure questions. Note that the edit guard is technical: in a session where the skill was not loaded, even such small edits are refused until the model loads the skill.

Verified behaviour: the plain prompt "Add a /version endpoint" produces `openspec/changes/<id>/proposal.md`, `tasks.md` and a spec delta, and `app.py` stays untouched until the user approves.

Slash commands (defined in `opencode.json` `command`, verified in the TUI): `/spec`, `/specs`, `/openspec`, `/openspecs` - all identical. The template loads the `openspec` skill and runs the workflow for `$ARGUMENTS` (for example `/spec add CSV export to the reports page`); without arguments it lists active changes and specs and asks what to specify next.

Disable the enforcement (layers 2 and 3) with `AI_PLATFORM_ENFORCE_OPENSPEC=0` in the environment of opencode. To drop layer 1 as well, remove the `ai-platform-rules.md` entry from `instructions`.

## Configuration explained (opencode.json)

| Key | Value | Why |
|---|---|---|
| `$schema` | `https://opencode.ai/config.json` | Editor validation only |
| `enabled_providers` | `["ai-platform"]` | Only the platform provider is usable; opencode's built-in providers and free internet models are hidden |
| `provider.ai-platform.npm` | `@ai-sdk/openai-compatible` | LiteLLM speaks the OpenAI API |
| `provider.ai-platform.name` | `AI Platform` | Label in `/models` and `/connect` |
| `provider.ai-platform.options.baseURL` | `http://localhost:4000/v1` | Rewritten by the installer from `LITELLM_URL` |
| `provider.ai-platform.options.apiKey` | `login-required` | Placeholder sent when not logged in; LiteLLM answers `401 Not logged in. Type /login in opencode to sign in with Keycloak.` After login the plugin replaces the header with the Keycloak bearer token. |
| `provider.ai-platform.models.qwen3.5-9b` | name `Qwen3.5 9B`, `tool_call: true`, `reasoning: true`, `attachment: true`, `modalities.input: [text, image]`, `modalities.output: [text]` | Model capabilities |
| `...limit.context` / `...limit.output` | `65536` / `8192` | Matches `OLLAMA_CONTEXT_LENGTH` and LiteLLM `max_input_tokens`; opencode compacts the conversation based on this |
| `model`, `small_model` | `ai-platform/qwen3.5-9b` | Default model, also for titles/summaries |
| `share` | `disabled` | No session sharing to the public opencode service |
| `autoupdate` | `false` | No self-update from the internet |
| `permission.webfetch`, `permission.websearch` | `deny` | Internet tools are removed from the model's toolset |
| `lsp` | `false` | No language servers (they would be downloaded) |
| `formatter` | `false` | No formatter downloads/execution |
| `skills.paths` | `[~/.cache/opencode/ai-platform-skills]` (absolute) | Added by the installer; the plugin fills that folder from LiteLLM |
| `instructions` | `[~/.config/opencode/ai-platform-rules.md]` (absolute) | Added by the installer; platform rules in every session |
| `command.spec`, `command.specs`, `command.openspec`, `command.openspecs` | description + template (`Load the openspec skill ... for: $ARGUMENTS`) | Slash commands that start the spec-driven workflow |

`tui.json`: `{"plugin": ["./tui-plugins/ai-platform-login.ts"]}`. The server plugin in `plugins/` is loaded automatically from the global config directory.

## Plugin internals

Both plugins are self-contained: they declare the few opencode plugin types they use locally (no import of `@opencode-ai/plugin`) and use only Node/Bun built-ins, so they work offline without any package of their own.

### Server plugin: ai-platform-auth.ts

Exported as `{ id: "ai-platform-auth", server }`. Configuration comes from plugin options or environment variables (see [Environment variables](#environment-variables)).

**Auth method** (`auth.methods[0]`, type `oauth`, label "Login with Keycloak (browser)"):

1. Generates a PKCE verifier (48 random bytes, base64url) and its S256 challenge, plus a random `state`.
2. Builds `<issuer>/protocol/openid-connect/auth` with `client_id=opencode`, `response_type=code`, `redirect_uri=http://127.0.0.1:19876/callback`, `scope=openid profile email offline_access`, `prompt=login` (always show the login page, also right after `/logout`), `state`, `code_challenge`, `code_challenge_method=S256`.
3. Starts a `Bun.serve` listener on `127.0.0.1:<port>` that accepts only `/callback`, rejects Keycloak errors and `state` mismatches, and shows a small "Logged in to AI Platform" page.
4. Opens the browser itself: `xdg-open` (Linux), `open` (macOS), `rundll32 url.dll,FileProtocolHandler` (Windows, because `cmd start` would cut the URL at `&`). Failures are ignored; the URL is also returned to opencode.
5. On callback, exchanges the code at the token endpoint (`grant_type=authorization_code` + `code_verifier`) and returns `{type: "success", access, refresh, expires}`; opencode stores it in `auth.json` (`~/.local/share/opencode/auth.json`, or `$XDG_DATA_HOME/opencode/auth.json`) under `ai-platform`.
6. The login times out after 5 minutes; the listener stops 0.5 s after the callback.

**Loader** (`auth.loader`): if a stored `oauth` credential exists, it returns a custom `fetch` for the provider that, before each request:

- refreshes the token when it expires in less than 30 s (`grant_type=refresh_token`), with only one refresh in flight at a time, and saves the new tokens via `client.auth.set`;
- sets `Authorization: Bearer <access token>`.

**Config hook**: on every start, syncs skills from LiteLLM (see [Skills sync](#skills-sync)).

**`experimental.chat.system.transform`** and **`tool.execute.before`**: the spec-driven development enforcement (see [Spec-driven development enforcement](#spec-driven-development-enforcement)). The plugin remembers per session ID whether the `skill` tool was called with name `openspec`; edit targets are taken from `filePath` / `path` / `file_path` or from the `*** Add|Update|Delete File:` lines of a patch.

### TUI plugin: ai-platform-login.ts

Exported as `{ id: "ai-platform-login", tui }`. Registers two commands with `slashName` `login` and `logout` (category **Account**).

- `/login`: calls `client.provider.oauth.authorize({providerID: "ai-platform", method: 0})` (which triggers the server plugin), shows a 15 s toast with the URL, waits for `client.provider.oauth.callback`, disposes the instance so the provider reloads with the new credential, and shows "Signed in to AI Platform as `<preferred_username>`".
- `/logout`: reads the stored credential, POSTs the refresh token to `<issuer>/protocol/openid-connect/revoke` (`token_type_hint=refresh_token`, best effort), removes the credential with `client.auth.remove`, disposes the instance and shows "Keycloak session revoked. Type /login to sign in again."
- On start-up without a stored credential: warning toast "Not logged in - Type /login to sign in with Keycloak before asking questions." (10 s).

### Skills sync

On each opencode start the server plugin:

1. Determines the LiteLLM base URL: plugin option `litellmUrl`, else `AI_PLATFORM_LITELLM_URL`, else the provider `baseURL` without `/v1`.
2. Fetches `<litellm>/.well-known/skills/index.json` (5 s timeout). Entries: `{name, description, url, digest: "sha256:..."}`; names must match `^[a-z0-9][a-z0-9._-]*$`.
3. With 16 parallel workers, skips a skill whose `<cache>/<name>/.digest` equals `<digest>|d<max>`; otherwise downloads the ZIP archive (15 s timeout), verifies the SHA-256 digest, deletes the old folder and unpacks with a built-in ZIP reader (stored and deflate entries) and a **zip-slip guard** (entries resolving outside the skill folder are skipped).
4. **Shortens descriptions**: opencode lists every skill's name and description in the system prompt; with the original 328-skill set the full list cost about 25k tokens, and every skill added still costs prompt space. In the synced copy the `description:` front-matter value of each `SKILL.md` is cut to 160 characters at a word boundary with `…` appended. The body of `SKILL.md`, which the model reads when it loads the skill, is untouched, and LiteLLM's copy is unchanged. Configure with `AI_PLATFORM_SKILL_DESCRIPTION_MAX` (`0` disables shortening). Because the value is part of the `.digest` stamp, changing it re-syncs every skill on the next start.
5. Deletes cached skills that are no longer in the index.
6. If LiteLLM is unreachable, logs `skills index unavailable (...); using cached skills` and keeps the last synced copy.

Cache location: `$XDG_CACHE_HOME/opencode/ai-platform-skills` or `~/.cache/opencode/ai-platform-skills` (Windows: `%USERPROFILE%\.cache\opencode\ai-platform-skills`).

Check what opencode sees:

```bash
opencode debug skill | python3 -c "import json,sys; print(sum('ai-platform-skills' in s['location'] for s in json.load(sys.stdin)))"
```

Expected: `70` (the number of skills in LiteLLM).

## Environment variables

| Variable | Default | Read by | Purpose |
|---|---|---|---|
| `KEYCLOAK_ISSUER` | `http://localhost:8080/realms/ai-platform` | both plugins, installer message | Realm URL (plugin option `issuer`) |
| `KEYCLOAK_CLIENT_ID` | `opencode` | both plugins | Keycloak client (option `clientId`) |
| `KEYCLOAK_CALLBACK_PORT` | `19876` | server plugin | Loopback port (option `port`). The redirect URI must be registered in Keycloak. |
| `AI_PLATFORM_LITELLM_URL` | provider `baseURL` without `/v1` | server plugin | Skills sync source (option `litellmUrl`) |
| `AI_PLATFORM_ENFORCE_OPENSPEC` | `1` | server plugin | `0` disables the system-prompt rule and the edit guard |
| `AI_PLATFORM_SKILL_DESCRIPTION_MAX` | `160` | server plugin | Max length of skill descriptions in the synced copy; `0` = keep full descriptions |
| `LITELLM_URL` | `http://localhost:4000` | installers | Written into `opencode.json` |
| `OPENCODE_DISABLE_MODELS_FETCH`, `OPENCODE_DISABLE_LSP_DOWNLOAD`, `OPENCODE_DISABLE_AUTOUPDATE` | unset (`1` with `--airgap` / `-Airgap`) | opencode | Offline behaviour |
| `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_CACHE_HOME` | `~/.config`, `~/.local/share`, `~/.cache` | installers, plugins | Config, `auth.json`, skills cache locations |

## Troubleshooting

**"Not logged in. Type /login in opencode to sign in with Keycloak."** - No credential is stored, so opencode sent the `login-required` placeholder. Type `/login`. If it persists after a successful login, check that the TUI plugin is registered in `~/.config/opencode/tui.json` and the server plugin exists in `~/.config/opencode/plugins/`.

**"Keycloak token expired, log in again" / "Invalid Keycloak token"** - The refresh failed or the session ended (30 days after `/login`, offline session idle for 30 days, `/logout` elsewhere, admin revoked sessions, realm reset). Type `/login`. If it happens right after login, compare `KEYCLOAK_ISSUER` on the workstation with LiteLLM's `KEYCLOAK_ISSUER`.

**403 "User lacks the 'litellm-user' role in Keycloak"** - Grant the user `litellm-user` ([KEYCLOAK.md](KEYCLOAK.md#grant-or-revoke-a-role)) and log in again so the new token contains the role.

**Browser does not open / login on a remote machine** - The redirect goes to `127.0.0.1:19876` on the machine running opencode. Over SSH, forward the port (`ssh -L 19876:127.0.0.1:19876 <host>`), open the URL from the toast in a local browser, and log in. Or use `opencode auth login -p ai-platform` and copy the URL.

**"login timed out" / port in use** - Another process (or a stuck opencode) holds port 19876. Close it, or change `KEYCLOAK_CALLBACK_PORT` and add the matching redirect URI to the `opencode` client in Keycloak.

**"prompt is longer than the context length" or endless compaction** - The context window is too small for opencode's system prompt plus the skill list. Keep `OLLAMA_CONTEXT_LENGTH=65536`, `max_input_tokens: 65536` (LiteLLM) and `limit.context: 65536` (opencode) aligned, and keep `AI_PLATFORM_SKILL_DESCRIPTION_MAX` at its default.

**"editing code is blocked until you load the `openspec` skill"** - The spec-driven edit guard. Expected for feature work: the model should load the skill and write the proposal first. For a quick fix, ask the model to load the `openspec` skill (or use `/spec`), or start opencode with `AI_PLATFORM_ENFORCE_OPENSPEC=0`.

**Free/built-in models visible in `/models`** - `enabled_providers` is missing or contains other providers. Re-run the installer or set `"enabled_providers": ["ai-platform"]`.

**opencode hangs on start-up offline** - opencode is trying to `npm install @opencode-ai/plugin` because `package-lock.json` is missing in `~/.config/opencode` (or `~/.opencode`). Re-run the installer with the bundle present so `node_modules`, `package.json` and `package-lock.json` are seeded. Also use `--airgap` so models fetch, LSP download and auto-update are disabled.

**`grep`/`glob` tools slow or trying to download** - ripgrep is not bundled. opencode's `grep`/`glob` tools want ripgrep and try to download it if missing. Install `ripgrep` from your OS package repository (or internal mirror).

**"Copied to clipboard" but nothing was copied (Linux)** - opencode needs `wl-copy` (Wayland) or `xclip`/`xsel` (X11); otherwise it falls back to OSC 52, which GNOME Terminal does not support. Fix: `sudo apt install wl-clipboard` (Wayland) or `sudo apt install xclip` (X11). Over SSH, use a terminal with OSC 52 support (Windows Terminal, WezTerm, kitty, iTerm2).

**Skills missing or stale** - Check `curl -s <litellm>/.well-known/skills/index.json` from the workstation and look for `[ai-platform-auth] skill ...` errors in opencode's log. Delete `~/.cache/opencode/ai-platform-skills` to force a full re-sync on the next start.

More: [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
