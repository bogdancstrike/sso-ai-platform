# opencode client

The terminal coding agent of the SSO AI Platform is [opencode](https://opencode.ai) **2.4.5** with one platform plugin (`ai-platform`). Users log in with Keycloak from inside opencode (`/login`), and every model request goes to LiteLLM with the user's own Keycloak access token. The shipped `opencode.json` is a production configuration for a team of developers: reads are free, every change asks first, there is no internet access, and only the platform's models can be used.

The opencode 1.x integration is kept for older workstations in `opencode/v1/`, see [OPENCODE-V1.md](OPENCODE-V1.md).

![opencode 2 with the AI Platform plugin](screenshots/opencode-v2-tui.png)

## Contents

- [Files](#files)
- [Installation](#installation)
  - [Linux / macOS](#linux--macos)
  - [Windows](#windows)
  - [Pointing the client at another server](#pointing-the-client-at-another-server)
  - [What the installer changes](#what-the-installer-changes)
  - [Upgrading from opencode 1.x](#upgrading-from-opencode-1x)
  - [Uninstall](#uninstall)
- [Daily use](#daily-use)
- [Permissions: what the agent may do without asking](#permissions-what-the-agent-may-do-without-asking)
- [Production configuration explained (opencode.json)](#production-configuration-explained-opencodejson)
- [Sessions: how long you stay logged in](#sessions-how-long-you-stay-logged-in)
- [Spec-driven development enforcement](#spec-driven-development-enforcement)
- [Plugin internals](#plugin-internals)
- [Environment variables](#environment-variables)
- [Testing](#testing)
- [Troubleshooting](#troubleshooting)

## Files

`opencode/v2/linux/` and `opencode/v2/windows/` are each complete: the same configuration and plugin, with their own installer scripts.

| File | Purpose |
|---|---|
| `opencode.json` | The production configuration: provider `ai-platform` (LiteLLM), models, permissions, policies, compaction. Merged into the user's `~/.config/opencode/opencode.json` |
| `ai-platform-rules.md` | Platform rules (spec-driven development with the `openspec` skill), added to every session via `instructions` |
| `plugins/ai-platform/server.ts` | Server plugin: Keycloak login (authorization code + PKCE) as an opencode **integration**, token refresh and revoke, OpenSpec edit guard, skills sync |
| `plugins/ai-platform/tui.tsx` | TUI plugin: `/login` and `/logout` dialogs, sign-in status in the prompt footer |
| `plugins/ai-platform/account.ts` | Shared helpers for the TUI: identity from the token, Keycloak revoke, browser, clipboard, gateway health |
| `install.sh` / `uninstall.sh` | Linux and macOS (bash + python3) |
| `install.ps1` / `uninstall.ps1` | Windows (Windows PowerShell 5.1 or PowerShell 7) |

The installer also writes `plugins/ai-platform/settings.json` with the Keycloak issuer and the LiteLLM URL of your server.

## Installation

Prerequisites:

- opencode 2.x on `PATH`, or install it from the offline bundle with `--with-binaries` / `-WithBinaries`
- network access to the server's ports 4000 (LiteLLM) and 8080 (Keycloak)
- a browser on the workstation
- `python3` (Linux installer only)

To install opencode 2 online, use the official installer (`curl -fsSL https://opencode.ai/v2/install | bash`) or `npm install -g @opencode/cli`. The platform installer refuses an opencode whose major version is not 2.

### Linux / macOS

```bash
./opencode/v2/linux/install.sh                    # config + plugin only
./opencode/v2/linux/install.sh --with-binaries    # also install opencode 2.4.5 from airgap/dependencies/opencode-v2
./opencode/v2/linux/install.sh --airgap           # --with-binaries + offline environment
```

| Flag | Effect |
|---|---|
| (none) | Copies the plugin, writes `settings.json`, merges `opencode.json`, restarts the opencode background service if it runs |
| `--with-binaries` | Also extracts `airgap/dependencies/opencode-v2/opencode-linux-x64.tgz` (or `-baseline.tgz` when the CPU has no AVX2) to `~/.opencode/bin/opencode` |
| `--airgap` | Does everything `--with-binaries` does, and also writes `~/.config/opencode/airgap.env` (`OPENCODE_DISABLE_MODELS_FETCH=1`, `OPENCODE_DISABLE_FREE_MODELS=1`, `OPENCODE_DISABLE_AUTOUPDATE=1`). `~/.bashrc` sources that file and gets `export PATH="$HOME/.opencode/bin:$PATH"` |

Environment: `LITELLM_URL` (default: the `baseURL` in the shipped `opencode.json` without `/v1`, i.e. `http://litellm.local.ro`; use `LITELLM_URL=http://localhost:4000` for the local stack) and `KEYCLOAK_ISSUER` (default `http://localhost:8080/realms/ai-platform`). `XDG_CONFIG_HOME`, `XDG_CACHE_HOME` and `XDG_DATA_HOME` are honoured.

### Windows

```powershell
powershell -ExecutionPolicy Bypass -File .\opencode\v2\windows\install.ps1
powershell -ExecutionPolicy Bypass -File .\opencode\v2\windows\install.ps1 -LiteLLMUrl http://llm.example.internal:4000 -KeycloakIssuer http://sso.example.internal:8080/realms/ai-platform
powershell -ExecutionPolicy Bypass -File .\opencode\v2\windows\install.ps1 -WithBinaries
powershell -ExecutionPolicy Bypass -File .\opencode\v2\windows\install.ps1 -Airgap
```

| Parameter | Effect |
|---|---|
| `-LiteLLMUrl <url>` | Provider `baseURL` = `<url>/v1`, also the skills source (default: `$env:LITELLM_URL`, else the `baseURL` in the shipped `opencode.json`, i.e. `http://litellm.local.ro`) |
| `-KeycloakIssuer <url>` | Realm URL written to `settings.json` (default: `$env:KEYCLOAK_ISSUER`, else `http://localhost:8080/realms/ai-platform`) |
| `-WithBinaries` | Extracts `airgap\dependencies\opencode-v2\opencode-windows-x64.tgz` to `%USERPROFILE%\.opencode\bin` and adds it to the user `PATH` |
| `-Airgap` | Does everything `-WithBinaries` does, and also sets the user environment variables `OPENCODE_DISABLE_MODELS_FETCH`, `OPENCODE_DISABLE_FREE_MODELS` and `OPENCODE_DISABLE_AUTOUPDATE` to `1` |

opencode 2 uses the same folders on Windows as on Linux:

| Folder | Holds |
|---|---|
| `%USERPROFILE%\.config\opencode` | config |
| `%USERPROFILE%\.cache\opencode` | skills |
| `%USERPROFILE%\.local\share\opencode` | credentials |

Open a new terminal after `-WithBinaries` / `-Airgap`.

### Pointing the client at another server

Pass both values to the installer. Re-run it whenever the server moves.

```bash
LITELLM_URL=http://llm.example.internal:4000 KEYCLOAK_ISSUER=http://sso.example.internal:8080/realms/ai-platform ./opencode/v2/linux/install.sh
```

The installer writes the two values to two files:

| Value | Written to |
|---|---|
| LiteLLM URL | `opencode.json` (`providers.ai-platform.settings.baseURL` = `<url>/v1`) and `settings.json` (skills source) |
| Issuer | `settings.json` |

**Why a file instead of an environment variable.** opencode 2 runs plugins in a shared background service. The service starts once, so it does not see environment variables you set later in your shell. The plugin reads `settings.json` next to itself instead. An environment variable still wins when the service was started with it, which is useful for tests.

The issuer must be identical to the server's `KC_HOSTNAME` realm URL and to LiteLLM's `KEYCLOAK_ISSUER`. Otherwise LiteLLM does not recognise the token. The redirect URI `http://127.0.0.1:19876/callback` stays the same.

### What the installer changes

1. Removes opencode 1.x platform files if present (`plugins/ai-platform-auth.ts`, `tui-plugins/ai-platform-login.ts`).
2. Copies `plugins/ai-platform/` (`server.ts`, `tui.tsx`, `account.ts`) and `ai-platform-rules.md` into `~/.config/opencode`, and writes `plugins/ai-platform/settings.json` (`issuer`, `litellmUrl`). opencode loads a plugin folder with `server.ts` / `tui.tsx` from there automatically; nothing has to be registered.
3. Merges `opencode.json` into `~/.config/opencode/opencode.json` (backup `opencode.json.bak.<yyyymmddHHMMSS>`):
   - Objects are merged recursively and scalars are overwritten.
   - Lists are unioned: an entry that is already there is not added twice, and your own entries are kept.
   - The `ai-platform` provider is **replaced as a whole**, so models removed from the platform disappear.
   - `providers.ai-platform.settings.baseURL` is set to `<LITELLM_URL>/v1`.
   - `skills` gets the skills cache directory (`~/.cache/opencode/ai-platform-skills`, created if missing).
   - `instructions` gets the absolute path of `~/.config/opencode/ai-platform-rules.md`.
   - opencode 1.x keys are migrated: the old `provider.ai-platform`, `enabled_providers: ["ai-platform"]` and `small_model` are dropped, `skills.paths` becomes a list, and the old `/spec` commands are removed.
4. Restarts the opencode background service if it is running, so it loads the new plugin and configuration.
5. Optional binaries and offline environment (flags above).

Existing user settings (for example `shell`, `keybinds`, `theme`) are preserved. Running the installer again changes nothing beyond refreshing the platform's own entries.

### Upgrading from opencode 1.x

1. Install opencode 2 (online installer, or `--with-binaries`). The v2 binary installs to the same place, `~/.opencode/bin/opencode`.
2. Run `./opencode/v2/linux/install.sh` (or `install.ps1`). It removes the v1 plugins and converts the configuration (see step 3 above).
3. Type `/login` once. opencode 2 keeps credentials in a database (`~/.local/share/opencode/opencode.db`), not in v1's `auth.json`, so v1 logins are not carried over. The old `auth.json` can be deleted.

### Uninstall

```bash
./opencode/v2/linux/uninstall.sh
```

```powershell
powershell -ExecutionPolicy Bypass -File .\opencode\v2\windows\uninstall.ps1
```

The uninstaller works through these steps:

1. Revokes every stored AI Platform login at Keycloak and deletes the credentials.
2. Removes the plugin folder, the skills cache and `ai-platform-rules.md`.
3. Removes the offline settings: `airgap.env` and its `~/.bashrc` lines on Linux, or the `OPENCODE_DISABLE_*` user variables on Windows.
4. Removes from `opencode.json` exactly the entries the platform added:
   - the provider
   - the platform's `policies` and `permissions` entries, found by comparing with the shipped `opencode.json`
   - `model`, `agents.title` and `agents.plan`
   - `compaction`
   - the skills path and the `instructions` entry

Your own settings and rules stay. Not removed: the opencode binary in `~/.opencode/bin` and the `.bak.*` backups.

## Daily use

| Action | How |
|---|---|
| Log in | Start `opencode`, type `/login`, press Enter on **Sign in with SSO**. The browser opens the Keycloak page; the dialog then shows who you are, your access level and whether the AI Gateway is online (see [Signing in and out](#signing-in-and-out)) |
| Log in from the CLI | `opencode auth login ai-platform` |
| Log out | `/logout`, then **Sign out**: revokes the session at Keycloak and deletes the stored credential. CLI: `opencode auth logout ai-platform` |
| See who is logged in | `opencode auth list` |
| Choose model | `/models` lists only the **AI Platform** models |
| Approve a change | When the agent wants to edit a file or run a command, opencode shows **Permission required** with **Allow once**, **Always allow** or **Reject**. See [Permissions](#permissions-what-the-agent-may-do-without-asking) |
| Spec-driven work | Just ask ("Add a /version endpoint"). opencode loads `openspec`, writes the proposal under `openspec/` and asks for approval |
| Use a skill | Ask for it by name ("load the django-security skill ..."). The 70 platform skills appear in opencode's skill list |

Without a login, the prompt footer shows **○ Not signed in · /login**, and a question is answered in the conversation with **Not signed in to AI Platform · Run `/login` to sign in with your organization's SSO.** No popup, no failed run, and nothing is sent to LiteLLM.

## Signing in and out

All screens use the AI Platform logo and design system (background `#0B0E14`, surface `#111620`, border `#3B4558`, primary `#67E8F9`, brand `#818CF8`, success `#34D399`, warning `#FBBF24`, error `#F87171`).

| | |
|---|---|
| **Signed out.** The footer shows the state; a question gets an inline notice instead of an error popup. | ![signed out](screenshots/opencode-v2-signed-out.png) |
| **`/login`.** One option only: **Sign in with SSO** (Keycloak). There is no "paste a token" option. | ![login](screenshots/opencode-v2-login.png) |
| **Waiting for the browser.** The steps update live. If the browser did not open (SSH, no desktop), press **C** to copy the URL or **R** to try again; **Esc** cancels the attempt. | ![waiting](screenshots/opencode-v2-login-waiting.png) |
| **Connected.** Identity, email, workspace (realm), access level from the Keycloak roles (`litellm-admin` = Administrator, `litellm-user` = Developer, neither = No access) and the AI Gateway health. | ![connected](screenshots/opencode-v2-login-connected.png) |
| **Working.** The footer shows **● `<user>` · SSO**. | ![tui](screenshots/opencode-v2-tui.png) |
| **Edits ask first** (see [Permissions](#permissions-what-the-agent-may-do-without-asking)). | ![permission](screenshots/opencode-v2-permission.png) |
| **`/logout`.** Confirms first; **Stay connected** is the default. ←/→ or Tab switch, Enter confirms. | ![logout confirm](screenshots/opencode-v2-logout-confirm.png) |
| **Signed out.** The Keycloak session is revoked (a warning appears if Keycloak could not be reached; the local credential is removed either way). Conversations stay. | ![logout done](screenshots/opencode-v2-logout-done.png) |

If the Keycloak session expires or is revoked elsewhere, the next question is answered with **Your AI Platform session has expired · Run `/login` to sign in again.** A user without the `litellm-user` role gets **No access to AI Platform models**.

You stay logged in across restarts and reboots. Re-login is forced 30 days after `/login` (see [Sessions](#sessions-how-long-you-stay-logged-in)). The access token (15 minutes) is refreshed automatically.

## Permissions: what the agent may do without asking

The shipped rules follow one principle: **reading is free, changing asks.** A developer keeps control over every change to their machine and repository, while the agent can still explore the code without interrupting.

| The agent wants to... | Tool / action | Result |
|---|---|---|
| Read files, list or search the code | `read`, `glob`, `grep` | **allowed** |
| Load a skill, ask you a question | `skill`, `question` | **allowed** |
| Read `.env` or `.env.*` files (secrets) | `read` | **asks** (`.env.example` is allowed) |
| Create, change or delete a file, apply a patch | `edit` (covers `write`, `edit`, `patch`) | **asks** |
| Run a shell command (build, tests, git, ...) | `shell` | **asks** |
| Touch a file outside the project folder | `external_directory` | **asks** |
| Start a subagent, use an MCP tool, any other tool | everything else | **asks** |
| Fetch a web page, search the web, drive a browser | `webfetch`, `websearch`, `browser` | **blocked**. The tools are removed from the model, and any call is refused with "Blocked by configuration policy" |

When opencode asks, the prompt shows the file or the command. Your choices:

- **Allow once**: only this call.
- **Always allow**: saves an allow rule for this action and resource **in the current project**, stored in opencode's database. Other projects still ask. Saved rules can be reviewed and removed in opencode's permissions list.
- **Reject** (Esc): the call fails, and the model is told you refused.

In a non-interactive run (`opencode run "..."`) nobody can answer, so every "ask" is rejected automatically. The model reports that it could not make the change, and nothing is written.

The **plan** agent (Tab to switch) stays read-only. It may only write its own plan file under `~/.opencode/plan/`; every other edit is denied without asking.

**Subagents** (`general`, `explore`) inherit the same rules as the main agent, so a subagent cannot bypass a prompt.

### How opencode evaluates the rules

To change the rules safely you need to know how opencode combines them:

1. **Policies first.** `policies` are hard limits that no permission can override. A `tool.use` deny on `<tool>:<resource>` refuses the call. When the deny covers every resource, it also removes the tool from the model's toolset.
2. **Then permissions; the last match wins.** For each agent, opencode builds one ordered list:
   1. the agent's built-in defaults
   2. the agent's own rules
   3. the `permissions` in `opencode.json`
   4. `agents.<id>.permissions`

   For each call, opencode takes the **last** rule whose `action` and `resource` match. `*` matches any text, including `/`.
3. **No matching rule means "ask".**

That is why `opencode.json` starts with `{"action": "*", "resource": "*", "effect": "ask"}` and adds the exceptions after it. A rule placed before a broader rule has no effect.

See the resolved rules with `opencode debug agents` and the merged configuration with `opencode debug config`.

### Examples of team adjustments

Add these to the user's `opencode.json`, or to the project's. opencode merges a project's `opencode.json` (in the repository) after the global one.

```jsonc
"permissions": [
  // let the agent run the test suite and read-only git commands without asking
  { "action": "shell", "resource": "npm test", "effect": "allow" },
  { "action": "shell", "resource": "git status", "effect": "allow" },
  { "action": "shell", "resource": "git diff *", "effect": "allow" },
  // never allow force pushes, not even after a prompt
  { "action": "shell", "resource": "git push --force*", "effect": "deny" }
]
```

In a shell rule, a trailing ` *` also matches the bare command: `git diff *` matches both `git diff` and `git diff src/`.

## Production configuration explained (opencode.json)

The file is identical in `opencode/v2/linux/opencode.json` and `opencode/v2/windows/opencode.json`. Key by key:

### Models and provider

| Key | Value | Why |
|---|---|---|
| `$schema` | `https://opencode.ai/config.json` | Editor validation only |
| `providers.ai-platform.name` | `AI Platform` | Label in `/models` and in the login dialogs |
| `providers.ai-platform.package` | `@opencode/ai/providers/openai-compatible` | LiteLLM speaks the OpenAI API. The provider package is **bundled in opencode 2**, so nothing is downloaded |
| `providers.ai-platform.settings.baseURL` | `http://litellm.local.ro/v1` | The LiteLLM address. The installers use it as their default (`LITELLM_URL` / `-LiteLLMUrl` override it) and also write it, without `/v1`, to the plugin's `settings.json` for the skills sync and the gateway health check |
| `providers.ai-platform.settings.apiKey` | `sk-opencode-change-me` | A placeholder that is never accepted: while signed out the plugin answers locally with the sign-in notice (anything that is not a Keycloak JWT counts as signed out). After login, opencode sends the user's Keycloak access token instead |
| `providers.ai-platform.models.<id>` | `auto` (Auto, complexity router), `qwen-122b` (Qwen3.5 122B A10B), `qwen-27b` (Qwen 3.8 27B) | The model IDs must match LiteLLM's `model_name` entries. `auto` is a LiteLLM router model that picks a backend per request |
| `...limit.context` / `...limit.output` | 262144 / 32768 | opencode plans compaction from these numbers. They must not be larger than what the server accepts (`max_input_tokens` in LiteLLM, the context length of the inference server) |
| `model` | `ai-platform/auto` | Default model for new sessions; the router picks the backend |
| `agents.title.model` | `ai-platform/qwen-27b` | Session titles use the smaller, faster model; without this setting opencode would look for a small model from another provider |

### Policies: hard limits

| Entry | Why |
|---|---|
| `provider.use` `*` deny, then `ai-platform` allow | Only the platform provider can be used. opencode's built-in providers (OpenAI, Anthropic, free models ...) do not appear and cannot be selected. All AI traffic goes through LiteLLM, where it is authenticated, logged and budgeted per user |
| `integration.connect` `*` deny, then `ai-platform` allow | Users cannot connect other accounts inside opencode, for example a personal GitHub Copilot or ChatGPT login. The Keycloak login of the platform is the only one |
| `websearch.use` `*` deny | opencode's hosted web search service is switched off |
| `tool.use` deny `webfetch:*`, `websearch:*`, `browser:*` | The model gets no internet tools. No data leaves the company through the agent, and no web content is injected into prompts. A `tool.use` policy is needed for this: a plain `permissions` deny is not enough, because opencode moves its own `webfetch`/`websearch` rules ahead of the configuration |

### Permissions: what asks and what does not

The ordered list described in [Permissions](#permissions-what-the-agent-may-do-without-asking):

| Entry | Why |
|---|---|
| `*` `*` ask | The default for everything, including tools added later (MCP servers, new opencode tools). A new tool never runs silently |
| `read`, `glob`, `grep`, `skill`, `question` allow | Exploring code and loading skills changes nothing. Prompting for each would make the agent unusable |
| `read` `*.env`, `*.env.*` ask; `*.env.example` allow | The model sees secret files only after you agree. Their content would otherwise be sent to the model server |
| `edit` `*` ask | The developer reviews every file change |
| `shell` `*` ask | A command can do anything the user can, so each one is shown before it runs |
| `external_directory` `*` ask | Files outside the project folder (home directory, `/etc`, other repositories) need explicit approval |
| `webfetch`, `websearch`, `browser` deny | The same intent as the policies. Listing them here makes them visible in `opencode debug agents` |
| `agents.plan.permissions`: `edit` `*` deny, `*/.opencode/plan/*` allow | Without this, the global `edit: ask` would let the plan agent edit after an approval. Plan mode stays strictly read-only, as in opencode's default |

### Context compaction

```json
"compaction": { "auto": true, "background": true, "keep": { "tokens": 30000 }, "buffer": "15%" }
```

| Key | Value | Why |
|---|---|---|
| `auto` | `true` | When a session nears the model's context window, opencode summarizes the older part of the conversation instead of failing with "prompt is too long" |
| `buffer` | `15%` | Compaction starts when the conversation reaches 85% of the window. That leaves room for the next answer and its tool results |
| `keep.tokens` | `30000` | The most recent ~30k tokens (the current task, recent files and tool output) stay verbatim after compaction; only older turns are summarized. This keeps the agent on track in long sessions |
| `background` | `true` | The summary is prepared in the background as the session nears the limit, so the developer does not wait for it. The cost: some extra tokens when a prepared summary is never used |

### Other settings

| Key | Value | Why |
|---|---|---|
| `share` | `disabled` | Sessions can never be uploaded to the public opencode share service, so code and prompts stay inside the company |
| `update` | `disable` | opencode does not update itself. The platform team rolls out versions (online installer or `--with-binaries`), so the whole team runs the tested version |
| `automations` | `false` | No background automations that would run the agent without a developer present |
| `lsp` | `false` | No language servers. opencode would download them from the internet, which fails offline and is not reviewed |
| `formatter` | `false` | No formatters are downloaded or run automatically after edits. The project's own tooling (pre-commit, CI) stays in charge |
| `skills` | `[~/.cache/opencode/ai-platform-skills]` (absolute) | Added by the installer. The plugin fills that folder from LiteLLM |
| `instructions` | `[~/.config/opencode/ai-platform-rules.md]` (absolute) | Added by the installer. The platform rules go into every session |

### Changing the configuration for the team

- Change `opencode/v2/linux/opencode.json` and `opencode/v2/windows/opencode.json` together; they must stay identical. Then have users re-run the installer. The merge keeps their own settings.
- To add a model, add it in LiteLLM ([LITELLM.md](LITELLM.md)) and under `providers.ai-platform.models` here.
- For one repository only, commit an `opencode.json` into the repository root. opencode merges it after the global file; for example, it can allow `npm test` without asking in that project.
- After a change, run `python3 scripts/opencode_v2_config_test.py`. It checks the resolved rules; adapt it when the intent changes.

## Sessions: how long you stay logged in

opencode stays logged in across opencode restarts and PC reboots. opencode 2 stores the tokens in its database:

- Linux and macOS: `~/.local/share/opencode/opencode.db`
- Windows: `%USERPROFILE%\.local\share\opencode\opencode.db`

They are in the table `credential`, under the integration `ai-platform`. The database contains the refresh token, so protect it like an SSH key.

The access token lives 15 minutes. When it is about to expire, opencode refreshes it through the plugin's `refresh` method, using the offline refresh token (scope `offline_access`). With the default realm settings:

| What | Lifetime | Realm setting |
|---|---|---|
| Access token (sent to LiteLLM) | 15 minutes, refreshed automatically | `accessTokenLifespan` = 900 |
| opencode offline session, idle | 30 days without any use | `offlineSessionIdleTimeout` = 2592000 |
| opencode offline session, absolute | **30 days after `/login`**, then re-login is forced | `offlineSessionMaxLifespanEnabled` = true, `offlineSessionMaxLifespan` = 2592000 |
| `/logout` in opencode | immediate (refresh token revoked at Keycloak) | - |

In short, a user logs in once a month with the default settings. Earlier re-login happens after `/logout`, an admin "sign out", a disabled account or a realm reset. Administrators change the limits in Keycloak, see [KEYCLOAK.md](KEYCLOAK.md#sessions-and-token-lifetimes).

## Spec-driven development enforcement

The platform makes opencode follow the `openspec` skill, which implements spec-driven development (see [SKILLS.md](SKILLS.md#the-openspec-skill-spec-driven-development)). This applies to any request to implement, add, change, refactor, migrate, design or plan a feature, module, service, API, app or platform.

| Layer | Where | Effect |
|---|---|---|
| 1. Rules file | `~/.config/opencode/ai-platform-rules.md`, in `instructions` | Tells the model to load the `openspec` skill first and create `openspec/changes/<change-id>/` (`proposal.md`, `tasks.md`, spec deltas). Then it must stop and ask for approval, implement only after approval, and finally archive |
| 2. Edit guard | `ctx.tool.hook("execute.before")` in `server.ts` | Refuses `edit`, `write` and `patch` on files outside an `openspec/` folder until the `openspec` skill has been loaded in the current session. The model receives the error "editing code is blocked until you load the `openspec` skill ..." and then follows the workflow |

The edit guard works **in addition to** the permission prompt: even after the skill is loaded, every edit still asks the developer.

The policy makes exceptions for typos, formatting, comment-only edits, a one-line bug fix with an obvious cause, and pure questions. The edit guard, however, is technical: in a session where the skill was not loaded, even such small edits are refused until the model loads the skill.

Disable the edit guard with `AI_PLATFORM_ENFORCE_OPENSPEC=0` in the environment of the opencode service. To drop layer 1 as well, remove the `ai-platform-rules.md` entry from `instructions`.

## Plugin internals

`plugins/ai-platform/` is self-contained. It declares the few opencode plugin types it uses locally (no import of `@opencode/plugin`) and uses only Bun/Node built-ins, so it works offline without any package of its own.

### Server plugin: server.ts

Exported as `{ id: "ai-platform", setup(ctx) }`.

**Integration** (`ctx.integration`): registers the integration `ai-platform` ("AI Platform") with one OAuth method, `keycloak`:

- **`authorize`** runs the login:
  1. Creates a PKCE verifier with its S256 challenge, and a random `state`.
  2. Builds the Keycloak login URL, `<issuer>/protocol/openid-connect/auth`, with `client_id=opencode`, `redirect_uri=http://127.0.0.1:19876/callback`, `scope=openid profile email offline_access` and `prompt=login` (always show the login page, also right after `/logout`).
  3. Starts a `Bun.serve` listener on `127.0.0.1:19876`. It accepts only `/callback` and rejects a `state` mismatch.
  4. Returns `{mode: "auto", url, callback}` to opencode. After 5 minutes the attempt is cancelled.
  5. On callback, exchanges the code for tokens and returns the credential `{type: "oauth", access, refresh, expires, metadata: {username}}`, which opencode stores.
- **`refresh`**: `refresh_token` grant. opencode calls it when the access token is about to expire.
- **`revoke`**: Keycloak `/protocol/openid-connect/revoke`.
- **`label`**: the Keycloak `preferred_username`, shown by `opencode auth list` and in the login toast.

opencode 2 sends the stored OAuth access token as the provider's API key (`Authorization: Bearer <token>`), so no custom `fetch` is needed.

**Provider activation** (`ctx.provider`): opencode hides a provider whose integration is not connected. The plugin keeps `ai-platform` enabled anyway, so a logged-out user sees the models and gets the inline "Run /login" notice instead of an empty model list.

**Edit guard** (`ctx.tool.hook("execute.before")`): see [Spec-driven development enforcement](#spec-driven-development-enforcement).

**Skills sync** runs in the background after start-up:

1. Fetches `<litellm>/.well-known/skills/index.json`.
2. Downloads the skills that changed into `~/.cache/opencode/ai-platform-skills`. Each skill is a ZIP archive with a SHA-256 digest, which the plugin verifies before unpacking; a zip-slip guard blocks files that would land outside the skill folder.
3. Deletes skills that LiteLLM no longer lists.
4. Shortens each description to 160 characters (`AI_PLATFORM_SKILL_DESCRIPTION_MAX`), because every description goes into the system prompt.
5. Calls `ctx.skill.reload()` when anything changed.

If LiteLLM is unreachable, the last synced copy stays.

### Sign-in notices (server.ts)

Two session hooks on the `ai-platform` provider replace opencode's failed run and "Session failed" popup with a normal reply in the conversation, as Claude Code and Codex do:

- **`http.request`**: when the request carries no Keycloak token (opencode sends the placeholder `apiKey` while signed out), the plugin answers it locally with *"Not signed in to AI Platform · Run `/login` ..."*. The answer is a regular OpenAI-compatible chat completion, streamed or not as asked. LiteLLM is not called. The session title becomes "Sign-in required".
- **`http.response`**: a LiteLLM `401` (expired or revoked session) or `403` (missing role) becomes the matching notice. Every other answer passes through untouched.

### TUI plugin: tui.tsx and account.ts

`tui.tsx` draws the dialogs with opentui and Solid JSX (`/** @jsxImportSource @opentui/solid */`). `solid-js` and `@opentui/*` are built into the opencode binary, so the plugin downloads nothing and works offline. `account.ts` holds the logic without UI.

- **`/login`** (command palette: **Login (AI Platform SSO)**, group Account):
  1. Shows the method screen with the logo and the single option **Sign in with SSO**. If a credential already exists, it shows who is connected instead.
  2. Starts the OAuth flow through `client.integration.oauth.connect` and opens the browser: `xdg-open`, `open`, or `rundll32` on Windows. **C** copies the URL (OSC 52, then `wl-copy`, `xclip`, `xsel`, `pbcopy` or `clip`), **R** reopens it, **Esc** cancels with `client.integration.oauth.cancel`.
  3. Polls `client.integration.oauth.status`. On success it reads the identity from the new access token (`preferred_username`, `name`, `email`, realm roles) and calls `GET /health/liveliness` on LiteLLM.
- **`/logout`**:
  1. Asks for confirmation.
  2. Revokes each stored AI Platform refresh token **directly at Keycloak** (`/protocol/openid-connect/revoke`).
  3. Deletes the credentials through `client.credential.remove` and shows the summary.

  The direct revoke is deliberate: in opencode 2.4.5, deleting a credential does not always call the integration's `revoke`, which would leave the Keycloak session alive.
- **Status in the prompt footer** (`prompt.footer.status` slot): **● `<user>` · SSO** or **○ Not signed in · /login**, refreshed every 30 seconds and after each dialog.

## Environment variables

| Variable | Default | Read by | Purpose |
|---|---|---|---|
| `LITELLM_URL` | `http://litellm.local.ro` (from `opencode.json`) | installers | Provider `baseURL` and skills source, written to `opencode.json` / `settings.json` |
| `KEYCLOAK_ISSUER` | `http://localhost:8080/realms/ai-platform` | installers (written to `settings.json`), plugin (overrides `settings.json`) | Realm URL |
| `KEYCLOAK_CLIENT_ID` | `opencode` | plugin | Keycloak client |
| `KEYCLOAK_CALLBACK_PORT` | `19876` | plugin | Loopback port. The redirect URI must be registered in Keycloak |
| `AI_PLATFORM_LITELLM_URL` | `settings.json` `litellmUrl` | plugin | Skills sync source |
| `AI_PLATFORM_ENFORCE_OPENSPEC` | `1` | plugin | `0` disables the edit guard |
| `AI_PLATFORM_SKILL_DESCRIPTION_MAX` | `160` | plugin | Maximum length of skill descriptions in the synced copy; `0` keeps them whole |
| `OPENCODE_DISABLE_MODELS_FETCH`, `OPENCODE_DISABLE_FREE_MODELS`, `OPENCODE_DISABLE_AUTOUPDATE` | unset (`1` with `--airgap` / `-Airgap`) | opencode | Offline behaviour: no models.dev download, no free hosted models, no update check |
| `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_CACHE_HOME` | `~/.config`, `~/.local/share`, `~/.cache` | opencode, installers, plugin | Config, credential database, skills cache |

The plugin runs inside opencode's background service, which reads these variables only when it starts. After changing one, run `opencode service restart`.

## Testing

| Test | What it proves |
|---|---|
| `BUN_BE_BUN=1 opencode scripts/opencode_v2_plugin_test.ts` | Plugin checks: integration registration, provider activation, edit guard, skills sync, a real PKCE login against Keycloak, LiteLLM accepting the token, refresh, revoke, TUI commands |
| `python3 scripts/opencode_v2_config_test.py` | The installed configuration as opencode resolves it: reads allowed; `.env` reads ask; edits, shell commands and external directories ask; internet tools denied; plan agent read-only; policies; compaction; only platform models |
| `./scripts/e2e_opencode_v2.sh` | All of the above, then the real TUI: a question is refused while logged out, `/login` succeeds, one question is answered, an edit shows **Permission required** and writes nothing, and `/logout` revokes the session |
| `PWSH=pwsh ./scripts/e2e_opencode_v2_windows.sh` | The Windows scripts (`install.ps1` / `uninstall.ps1`), run with PowerShell 7 in an isolated home: upgrade over a v1 config, merge, the config test, login, one answer, and an uninstall that revokes the session and cleans up |
| `./scripts/airgap_client_test.sh` | A container with no internet installs opencode 2 and the plugin from the air-gap bundle and runs `e2e_opencode_v2.sh`. `CLIENT=v1` tests the legacy client |

See [TESTING.md](TESTING.md).

## Troubleshooting

**"Not signed in to AI Platform · Run /login"** - No credential is stored, so the plugin answered the question locally. Type `/login`. If the message persists after a successful login, check `opencode auth list` and that `~/.config/opencode/plugins/ai-platform/` exists, then run `opencode service restart`.

**`/login` is not offered, or old behaviour after an update** - The background service still runs the old plugin. Run `opencode service restart` (the installer does this when the service is running).

**"Keycloak token expired, log in again" / "Invalid Keycloak token"** - The refresh failed or the session ended: 30 days after `/login`, 30 days idle, `/logout` elsewhere, sessions revoked by an admin, or a realm reset. Type `/login`. If it happens right after login, compare the issuer in `~/.config/opencode/plugins/ai-platform/settings.json` with LiteLLM's `KEYCLOAK_ISSUER`.

**403 "User lacks the 'litellm-user' role in Keycloak"** - Grant the user `litellm-user` ([KEYCLOAK.md](KEYCLOAK.md#grant-or-revoke-a-role)) and log in again, so the new token contains the role.

**Browser does not open / login on a remote machine** - The redirect goes to `127.0.0.1:19876` on the machine running opencode. Over SSH:

1. Forward the port: `ssh -L 19876:127.0.0.1:19876 <host>`.
2. Run `opencode auth login ai-platform` on the remote machine.
3. Open the printed URL in a local browser and log in.

**"login timed out" / port in use** - Another login attempt, or another program, holds port 19876. Wait 5 minutes or run `opencode service restart`. To use another port, set `KEYCLOAK_CALLBACK_PORT` and add the matching redirect URI to the `opencode` client in Keycloak.

**Too many "Permission required" prompts in a project** - Allow the safe commands for that repository with an `opencode.json` in its root (see [Examples of team adjustments](#examples-of-team-adjustments)). Or choose **Always allow** for the command; it is saved for that project only.

**`opencode run` says "This non-interactive run cannot ask the user for permission"** - Expected: a non-interactive run cannot approve changes. Make changes in the TUI, or allow the specific action in the project's `opencode.json`.

**"Blocked by configuration policy" for web fetch or search** - Expected: the agent has no internet access by design.

**"prompt is longer than the context length" or endless compaction** - The model's `limit.context` is larger than what the server accepts. Keep it equal to LiteLLM's `max_input_tokens` and the inference server's context length. Also keep `AI_PLATFORM_SKILL_DESCRIPTION_MAX` at its default.

**"editing code is blocked until you load the `openspec` skill"** - The spec-driven edit guard; expected for feature work. For a quick fix, ask the model to load the `openspec` skill first, or start the service with `AI_PLATFORM_ENFORCE_OPENSPEC=0`.

**Other providers or free models visible in `/models`** - The platform `policies` are missing. Re-run the installer and check `opencode debug config`.

**Skills missing or stale** - From the workstation, check `curl -s <litellm>/.well-known/skills/index.json`, and look for `[ai-platform] skill ...` lines in the opencode service log. To force a full re-sync, delete `~/.cache/opencode/ai-platform-skills` and restart the service.

**"Copied to clipboard" but nothing was copied (Linux)** - opencode needs `wl-copy` (Wayland) or `xclip`/`xsel` (X11). Install `wl-clipboard` or `xclip`.

More: [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
