<div align="center">

<img src="docs/assets/logo.svg" alt="SSO AI Platform logo" width="112" height="112">

# SSO AI Platform

**Code with AI agents. On your own infrastructure.**

[![Keycloak](https://img.shields.io/badge/Keycloak-26.4-4D4D4D?logo=keycloak&logoColor=white)](https://www.keycloak.org/)
[![LiteLLM](https://img.shields.io/badge/LiteLLM_OSS-v1.108.0-1F6FEB)](https://github.com/BerriAI/litellm)
[![Open WebUI](https://img.shields.io/badge/Open_WebUI-0.13.5-111111)](https://github.com/open-webui/open-webui)
[![opencode](https://img.shields.io/badge/opencode-2.4.5-F97316)](https://opencode.ai)
[![Ollama](https://img.shields.io/badge/Ollama-0.40.19-000000?logo=ollama&logoColor=white)](https://ollama.com/)
[![Model](https://img.shields.io/badge/model-qwen3.5%3A9b_%C2%B7_64k-7C6CF2)](https://ollama.com/library/qwen3.5)
<br>
[![Docker Compose](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)](docker-compose.yml)
[![Air-gap ready](https://img.shields.io/badge/air--gap-ready-2EA043)](docs/AIRGAP.md)
[![SSO](https://img.shields.io/badge/SSO-OIDC_%2B_PKCE-5BD6A2)](docs/KEYCLOAK.md)
[![Skills](https://img.shields.io/badge/skills-70_(69_ECC_%2B_openspec)-8E80F5)](docs/SKILLS.md)
[![License](https://img.shields.io/badge/license-see_repository-lightgrey)](#license)

</div>

---

An on-prem AI coding platform with **centralized Keycloak single sign-on**, deployed with Docker Compose and designed to run **fully air-gapped**. Users sign in once with Keycloak and use the same identity in the terminal (opencode), in the browser chat (Open WebUI) and in the gateway admin UI (LiteLLM). LiteLLM is the single gateway in front of the local model and the single source of truth for 70 developer skills (69 curated ECC skills plus the platform's own `openspec` spec-driven workflow); every request is accounted to the Keycloak user and the client application that made it.

## Contents

- [Features](#features)
- [Screenshots](#screenshots)
- [Architecture](#architecture)
- [Components, ports and default credentials](#components-ports-and-default-credentials)
- [Quick start](#quick-start)
- [Documentation](#documentation)
- [Tests](#tests)
- [Project layout](#project-layout)
- [Before going to production](#before-going-to-production)
- [License](#license)

## Features

- 🔐 **One login everywhere** - Keycloak 26.4 realm `ai-platform` with OIDC + PKCE (S256) for the terminal client, the chat UI and the gateway admin UI; "Remember me" keeps users signed in for 30 days.
- 🖥️ **Terminal coding agent** - opencode with `/login` and `/logout` slash commands, automatic token refresh, and a provider locked to the platform (no built-in internet models).
- 💬 **Browser chat** - Open WebUI with Keycloak-only login; each user's own Keycloak token is forwarded to LiteLLM.
- 🚦 **OSS gateway, no Enterprise licence** - LiteLLM OSS validates Keycloak JWTs through a small `custom_auth` hook (signature, issuer, audience, expiry, roles).
- 📊 **Per-user accounting** - spend logs show the Keycloak username and client (`keycloak:user1@open-webui`, `keycloak:admin@opencode`).
- 🧠 **Local model** - `qwen3.5:9b` on Ollama 0.40.19 with tool calling, thinking and vision, served with a 64k context window.
- 🧩 **70 developer skills, one source of truth** - 69 curated, offline-safe ECC skills (specs and brainstorming, Java/Spring, Python/Django, C/C++, C#, databases, frontend, Kotlin, Go) plus the platform's `openspec` skill, loaded into LiteLLM and distributed automatically to opencode and Open WebUI.
- 📐 **Spec-driven development enforced** - opencode must load the `openspec` skill and write a proposal, spec deltas and tasks under `openspec/` before it may edit code (rules file and an edit guard).
- 🔁 **Stays logged in** - opencode survives restarts and reboots (offline refresh token); re-login is forced 30 days after `/login`, `/logout` revokes immediately.
- ✈️ **Air-gap ready** - images pinned by digest, offline bundle downloader, offline client installer, and every component configured not to call out.
- 🎨 **Branded login page** - custom Keycloak theme with light/dark mode that also renders on older browsers (Firefox 73).
- ✅ **End-to-end tested** - API, Open WebUI, the real opencode TUI, and an offline (no-egress) client install.

## Screenshots

| Keycloak login (dark) | Keycloak login (light) | Keycloak login (mobile) |
|:---:|:---:|:---:|
| <img src="docs/screenshots/keycloak-login-dark.png" alt="Keycloak login page, dark mode" width="300"> | <img src="docs/screenshots/keycloak-login-light.png" alt="Keycloak login page, light mode" width="300"> | <img src="docs/screenshots/keycloak-login-mobile.png" alt="Keycloak login page on a phone" width="150"> |

| Open WebUI chat | Open WebUI skills |
|:---:|:---:|
| <img src="docs/screenshots/openwebui-chat.png" alt="Open WebUI chat through LiteLLM" width="420"> | <img src="docs/screenshots/openwebui-skills.png" alt="Skills mirrored into Open WebUI" width="420"> |

| LiteLLM UI: Skills | LiteLLM UI: Logs (per Keycloak user) |
|:---:|:---:|
| <img src="docs/screenshots/litellm-ui-skills.png" alt="LiteLLM admin UI skills page" width="420"> | <img src="docs/screenshots/litellm-ui-logs.png" alt="LiteLLM spend logs per Keycloak user" width="420"> |

| opencode TUI |
|:---:|
| <img src="docs/screenshots/opencode-v2-login-connected.png" alt="opencode 2: signed in to the AI Platform with SSO" width="860"> |

## Architecture

![SSO AI Platform architecture](docs/diagrams/architecture.png)

```mermaid
flowchart LR
    subgraph Clients
        OC["opencode TUI / CLI"]
        BR["Browser"]
    end
    subgraph Server["docker compose project: ai-platform"]
        KC["Keycloak :8080"]
        OW["Open WebUI :3000"]
        LL["LiteLLM :4000<br/>custom_auth"]
        OL["Ollama (internal)<br/>qwen3.5:9b"]
        PG[("Postgres (internal)")]
        SEED["skills-seed"]
        SYNC["skills-sync"]
    end
    OC -- "/login (PKCE)" --> KC
    OC -- "Bearer Keycloak token" --> LL
    BR -- "OIDC" --> KC
    BR --> OW
    BR -- "/ui" --> LL
    OW -- "user's Keycloak token" --> LL
    LL -- "JWKS" --> KC
    LL --> OL
    LL --> PG
    KC --> PG
    SEED --> LL
    SYNC --> LL
    SYNC --> OW
```

- **Identity:** Keycloak issues access tokens with audience `litellm` and a flat `roles` claim (`litellm-admin`, `litellm-user`).
- **Gateway:** LiteLLM's `custom_auth` hook (`litellm/keycloak_auth.py`) turns a valid Keycloak token into a LiteLLM identity (`user_id` = Keycloak username); every other credential (master key, virtual keys, UI session) goes through LiteLLM's built-in auth.
- **Clients:** opencode sends its own token (refreshed automatically); Open WebUI forwards the signed-in user's token (`auth_type: system_oauth`).
- **Skills:** `skills-seed` loads `skills/ecc` and `skills/platform` into LiteLLM; opencode syncs them from `/.well-known/skills/index.json`; `skills-sync` mirrors them into Open WebUI.

Details, sequence diagrams and design decisions: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Components, ports and default credentials

| Component | Image / version | URL (host) | Default credentials |
|---|---|---|---|
| Keycloak admin console (master realm) | `quay.io/keycloak/keycloak:26.4` | http://localhost:8080/admin | `admin` / `admin` (`KC_ADMIN_USER` / `KC_ADMIN_PASSWORD`) |
| Keycloak realm `ai-platform` (end users) | same | http://localhost:8080/realms/ai-platform | `admin`/`admin` (roles `litellm-admin` + `litellm-user`); `user1`/`user1` ... `user5`/`user5` (`litellm-user`) |
| LiteLLM API (OpenAI-compatible) | `ghcr.io/berriai/litellm:v1.108.0` | http://localhost:4000/v1 | Keycloak access token, or master key `sk-ai-platform-master-key` (`LITELLM_MASTER_KEY`) |
| LiteLLM admin UI | same | http://localhost:4000/ui | `admin` / `admin` (`LITELLM_UI_USERNAME` / `LITELLM_UI_PASSWORD`) or "Login with SSO" |
| Open WebUI | `ghcr.io/open-webui/open-webui:main` (v0.13.5; digest pinned in `airgap/dependencies.txt`) | http://localhost:3000 | Keycloak only (login form disabled) |
| Ollama | `ollama/ollama:0.40.19` | internal only (`http://ollama:11434`) | none |
| PostgreSQL 17 | `postgres:17-alpine` | internal only (`postgres:5432`) | `postgres` / `postgres` (`POSTGRES_PASSWORD`) |
| opencode client | 2.4.5 (1.19.6 legacy) | developer workstation | Keycloak via `/login` |

The model `qwen3.5:9b` (Q4_K_M, ~6.6 GB) is exposed by LiteLLM as `qwen3.5-9b`. All defaults are for a single-machine setup; change them before sharing the deployment.

## Quick start

Prerequisites: Docker Engine with the Compose plugin, ~20 GB free disk, internet access (for an offline installation follow [docs/AIRGAP.md](docs/AIRGAP.md)). An NVIDIA GPU with the NVIDIA Container Toolkit is recommended; CPU-only works but is slow.

1. **Clone the repository.**

   ```bash
   git clone https://github.com/bogdancstrike/sso-ai-platform.git
   cd sso-ai-platform
   ```

2. **(Optional) Override defaults.**

   ```bash
   cp .env.example .env    # edit secrets, versions, model
   ```

3. **Start the stack.**

   ```bash
   docker compose up -d                                                   # NVIDIA GPU
   docker compose -f docker-compose.yml -f docker-compose.cpu.yml up -d   # CPU only
   ```

4. **Watch the one-time initialisation** (model download, skills seeding, skills mirror):

   ```bash
   docker compose logs -f ollama-pull skills-seed skills-sync
   ```

   Done when `skills-seed` prints `marketplace: 70 skills, ...` and `skills-sync` prints `LiteLLM has 70 skills -> Open WebUI: ...`.

5. **Verify the API path** (Keycloak PKCE login, models, chat, refresh, rejection of bad tokens):

   ```bash
   python3 scripts/e2e_test.py          # ends with "All checks passed."
   ```

6. **Chat in the browser:** open http://localhost:3000, click **Continue with AI Platform SSO**, sign in as `user1` / `user1`, pick `qwen3.5-9b`.

7. **Check accounting:** open http://localhost:4000/ui, sign in with `admin` / `admin`, open **Logs**: the requests appear under `admin` and `user1`.

8. **Install the terminal client** on a workstation (opencode 2 installed, or add `--with-binaries`; opencode 1.x: `opencode/v1/`):

   ```bash
   ./opencode/v2/linux/install.sh
   ```

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\opencode\v2\windows\install.ps1
   ```

9. **Log in from opencode:** run `opencode`, type `/login`, complete the login in the browser, ask a question. `/logout` revokes the session.

Full step-by-step installation, configuration reference and verification: [docs/INSTALLATION.md](docs/INSTALLATION.md).

## Documentation

| Document | Contents |
|---|---|
| [ARCHITECTURE.md](docs/ARCHITECTURE.md) | Components, authentication flows (sequence diagrams), token claims, design decisions |
| [INSTALLATION.md](docs/INSTALLATION.md) | Online server installation, seeding, first logins, configuration reference, upgrade, reset |
| [AIRGAP.md](docs/AIRGAP.md) | Offline bundle, transfer, air-gapped server and client installation |
| [OPENCODE.md](docs/OPENCODE.md) | Client installation (Linux/Windows), login, configuration, plugin internals, troubleshooting |
| [KEYCLOAK.md](docs/KEYCLOAK.md) | Realm, clients, roles, mappers, login theme, admin tasks with `kcadm.sh` |
| [LITELLM.md](docs/LITELLM.md) | Gateway configuration, `custom_auth` hook, UI login, skills store and marketplace, spend tracking |
| [OPEN-WEBUI.md](docs/OPEN-WEBUI.md) | OIDC login, token forwarding, model access, skills mirror |
| [SKILLS.md](docs/SKILLS.md) | End-to-end skills pipeline, adding/removing skills, refreshing ECC |
| [TESTING.md](docs/TESTING.md) | Every test script, what it proves, how to run it |
| [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | Known issues and their fixes |

## Tests

| Script | Proves |
|---|---|
| `python3 scripts/e2e_test.py [--user U --password P]` | Keycloak auth code + PKCE login, LiteLLM `/v1/models` and chat with the Keycloak token, refresh, tampered and random credentials rejected |
| `KC_USER=user1 KC_PASSWORD=user1 python3 scripts/e2e_openwebui.py` | Open WebUI login via Keycloak, models visible, chat through LiteLLM, the LiteLLM skills visible |
| `scripts/e2e_opencode_tui.sh` | The real opencode TUI: login hint, only AI Platform models, logged-out refusal, `/login`, answer, skill use, `/logout`, skills synced from LiteLLM |
| `scripts/airgap_client_test.sh` | Client installation from the offline bundle and the full TUI test on a Docker network without internet |

See [docs/TESTING.md](docs/TESTING.md) for prerequisites and expected output.

## Project layout

```text
.
├── docker-compose.yml           # the server stack (project "ai-platform")
├── docker-compose.cpu.yml       # override: no GPU reservation for ollama
├── .env.example                 # every overridable setting and secret
├── keycloak/
│   ├── realm-ai-platform.json   # realm, roles, users, clients, mappers
│   └── themes/ai-platform/      # custom login theme (template.ftl, CSS, logo)
├── litellm/
│   ├── config.yaml              # model, public skills index, custom_auth registration
│   └── keycloak_auth.py         # Keycloak JWT validation hook
├── opencode/
│   ├── v2/                      # opencode 2 (current)
│   │   ├── linux/               # opencode.json, ai-platform-rules.md, plugins/ai-platform/, install.sh, uninstall.sh
│   │   └── windows/             # same files, install.ps1, uninstall.ps1
│   └── v1/                      # opencode 1.19.6 (legacy): linux/, windows/
├── skills/
│   ├── ecc/                     # 69 curated ECC skills (MIT, from commit 4adeee6) + LICENSE, SOURCE.txt
│   └── platform/openspec/       # AI Platform's spec-driven development skill
├── scripts/
│   ├── seed_skills.py           # skills-seed: skills/ecc + skills/platform -> LiteLLM store + marketplace
│   ├── sync_skills_openwebui.py # skills-sync: LiteLLM -> Open WebUI
│   ├── reset-keycloak.sh        # drop and re-import the realm
│   ├── postgres-init.sql        # creates the keycloak and litellm databases
│   ├── e2e_test.py, e2e_openwebui.py, e2e_opencode_tui.sh, airgap_client_test.sh
│   └── tui_driver.py, headless_browser.py   # test helpers
├── airgap/
│   ├── dependencies.txt         # offline dependency manifest
│   └── download_dependencies.py # builds airgap/dependencies/ (git-ignored)
└── docs/                        # this documentation, diagrams/, screenshots/, assets/
```

## Before going to production

- Change every default secret listed in `.env.example`, the matching client secrets in `keycloak/realm-ai-platform.json`, and all realm user passwords.
- Replace `localhost` with the real hostnames clients use (`KC_HOSTNAME`, `KEYCLOAK_ISSUER`, `PROXY_BASE_URL`, `GENERIC_AUTHORIZATION_ENDPOINT`, `WEBUI_URL`, `OPENID_REDIRECT_URI`, realm redirect URIs, installer `LITELLM_URL`, plugin `KEYCLOAK_ISSUER`). See [docs/INSTALLATION.md](docs/INSTALLATION.md#hostnames-and-urls).
- Put TLS in front of Keycloak, LiteLLM and Open WebUI and set the realm `sslRequired` accordingly.
- Run Keycloak with `start` instead of `start-dev`.
- LiteLLM OSS allows admin UI SSO for at most 5 users; password login is unaffected ([details](docs/LITELLM.md#ui-login-and-the-5-user-sso-limit)).
- The public skills index `/.well-known/skills/index.json` is unauthenticated by design; store only skills anyone on the network may read.

## License

No licence file is included at the repository root; see the repository for licensing terms. The vendored skills in `skills/ecc` are from [affaan-m/ecc](https://github.com/affaan-m/ecc) under the MIT licence (`skills/ecc/LICENSE`). Third-party components (Keycloak, LiteLLM, Open WebUI, opencode, Ollama, PostgreSQL, the Qwen model) are used under their own licences.
