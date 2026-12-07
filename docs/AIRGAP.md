# Air-gapped installation

How to install and run the SSO AI Platform on a server and on workstations **without internet access**. Everything is prepared once on a machine with internet, carried over on removable media, and installed from local files.

![Air-gap workflow](diagrams/airgap.png)

## Contents

- [Overview](#overview)
- [What is bundled and what is not](#what-is-bundled-and-what-is-not)
- [Step 1: Prepare the bundle (internet machine)](#step-1-prepare-the-bundle-internet-machine)
- [Step 2: Export the model weights (internet machine)](#step-2-export-the-model-weights-internet-machine)
- [Step 3: Transfer](#step-3-transfer)
- [Step 4: Install the server (air-gapped)](#step-4-install-the-server-air-gapped)
- [Step 5: Internal git mirror for ECC (optional)](#step-5-internal-git-mirror-for-ecc-optional)
- [Step 6: Install the clients offline](#step-6-install-the-clients-offline)
- [How each component stays offline](#how-each-component-stays-offline)
- [Verification](#verification)
- [Manual server installation (without install_server.sh)](#manual-server-installation-without-install_serversh)
- [Updating an air-gapped installation](#updating-an-air-gapped-installation)

## Overview

| Where | Script | Output |
|---|---|---|
| Internet machine | `python3 airgap/download_dependencies.py` | `airgap/dependencies/` (~2.6 GB: images, opencode binaries, plugin runtime, ECC git bundle, `SHA256SUMS`) |
| Internet machine | `airgap/export_model.sh` | `ollama-models-qwen3.5-9b.tar.gz` (~6.6 GB, kept outside `airgap/`) |
| Air-gapped server | `airgap/install_server.sh --model-archive <file>` | Running platform |
| Air-gapped workstation | `opencode/v2/linux/install.sh --airgap` or `opencode\v2\windows\install.ps1 -Airgap` | opencode 2 + plugin, offline settings |

`airgap/dependencies/` is git-ignored; it is never committed.

## What is bundled and what is not

The manifest `airgap/dependencies.txt` lists everything the platform needs that is not already in the repository. `download_dependencies.py` reads it.

| Kind | Entry | File in `airgap/dependencies/` |
|---|---|---|
| image | `quay.io/keycloak/keycloak:26.4` (by digest) | `images/keycloak-26.4.tar.gz` |
| image | `postgres:17-alpine` (by digest) | `images/postgres-17-alpine.tar.gz` |
| image | `ollama/ollama:0.40.19` (by digest) | `images/ollama-0.40.19.tar.gz` |
| image | `ghcr.io/berriai/litellm:v1.108.0` (by digest) | `images/litellm-v1.108.0.tar.gz` |
| image | `ghcr.io/open-webui/open-webui:main` (digest of v0.13.5) | `images/open-webui-0.13.5.tar.gz` |
| binary | opencode 2.4.5 Linux x64 (npm `@opencode/cli-linux-x64`) | `opencode-v2/opencode-linux-x64.tgz` |
| binary | opencode 2.4.5 Linux x64 baseline (CPUs without AVX2) | `opencode-v2/opencode-linux-x64-baseline.tgz` |
| binary | opencode 2.4.5 Windows x64 | `opencode-v2/opencode-windows-x64.tgz` |
| binary | opencode v1.19.6 Linux x64 (legacy client) | `opencode/opencode-linux-x64.tar.gz` |
| binary | opencode v1.19.6 Linux x64 baseline (legacy client) | `opencode/opencode-linux-x64-baseline.tar.gz` |
| binary | opencode v1.19.6 Windows x64 (legacy client) | `opencode/opencode-windows-x64.zip` |
| npm | (legacy client only) `@opencode-ai/plugin` 1.19.6, fully resolved `node_modules` + `package.json` + `package-lock.json` | `npm/opencode-config-node_modules.tar.gz` and `.zip` (Windows) |
| git | small repository built from `skills/` (`skills/ecc` + `skills/platform`, flattened to `skills/<name>/`, plus `ecc-LICENSE`, `ecc-SOURCE.txt`) - the 70 platform skills only | `git/ecc-skills.bundle` |
| checksums | SHA-256 of every file above | `SHA256SUMS` |

Images are pulled by digest, re-tagged with the tag `docker-compose.yml` uses, and saved with `docker save | gzip`, so after `docker load` Compose finds them under the expected names.

Not bundled:

- **Model weights.** Deliberately excluded from `airgap/dependencies/` (size, and so they can be carried and versioned separately). Use `airgap/export_model.sh`.
- **ripgrep.** Not bundled by decision. opencode's `grep` and `glob` tools prefer ripgrep and try to download it when it is missing; on an air-gapped workstation install ripgrep from the OS package repository mirror if you need those tools at full speed.
- Already in the repository (no download): the Keycloak realm and theme (no external fonts or CDNs), the LiteLLM config and hook (only packages inside the LiteLLM image), the opencode plugins (only Node/Bun built-ins), the 70 skills in `skills/ecc` (69 curated ECC) and `skills/platform` (`openspec`), and the Python scripts (standard library only).

## Step 1: Prepare the bundle (internet machine)

Requirements: `python3`, `docker`, `npm`, `git`, internet access.

```bash
git clone https://github.com/bogdancstrike/sso-ai-platform.git
cd sso-ai-platform
python3 airgap/download_dependencies.py
```

Options:

```bash
python3 airgap/download_dependencies.py --only image     # one kind: image | binary | npm | git
python3 airgap/download_dependencies.py --force          # re-download files that already exist
```

The script is idempotent (finished files are skipped), keeps going on failures and lists them at the end (exit code 1), and always rewrites `airgap/dependencies/SHA256SUMS` from the files present. Check the result:

```bash
cat airgap/dependencies/SHA256SUMS
du -sh airgap/dependencies/*
```

`SHA256SUMS` must list exactly the files of the table above. If an older bundle is being reused, delete stale files (for example images of a previous Ollama version) and re-run the script so that `SHA256SUMS` is regenerated; `install_server.sh` loads every `images/*.tar.gz` it finds.

## Step 2: Export the model weights (internet machine)

```bash
airgap/export_model.sh                                   # qwen3.5:9b -> ./ollama-models-qwen3.5-9b.tar.gz
airgap/export_model.sh qwen3.5:9b /media/usb/ollama-models-qwen3.5-9b.tar.gz
```

Usage: `airgap/export_model.sh [model] [output.tar.gz]`. The script starts a temporary `ollama/ollama:${OLLAMA_TAG:-0.40.19}` container on a temporary volume, runs `ollama pull <model>`, writes `tar -czf <output> -C /root/.ollama models`, and removes the container and volume. The default output is `ollama-models-<model with : and / replaced by ->.tar.gz` in the current directory, deliberately outside `airgap/`.

Alternative: if the platform already runs on an internet-connected machine, the same archive can be produced from its volume:

```bash
docker run --rm -v ai-platform_ollama:/root/.ollama:ro -v "$PWD":/out --entrypoint sh ollama/ollama:0.40.19 \
  -c "tar -czf /out/ollama-models-qwen3.5-9b.tar.gz -C /root/.ollama models"
```

## Step 3: Transfer

Copy to the air-gapped server:

1. The whole repository directory, **including** `airgap/dependencies/`.
2. The model archive from step 2.

Copy to each air-gapped workstation: the repository (at minimum `opencode/` and `airgap/dependencies/opencode/` + `airgap/dependencies/npm/`, keeping the relative layout, because the installers look for `../../airgap/dependencies` next to `opencode/<os>/`).

## Step 4: Install the server (air-gapped)

Requirements on the server: Docker Engine + Docker Compose v2, and the NVIDIA Container Toolkit for GPU use (install them from your internal package mirror).

1. **(Recommended) Configure.** `cp .env.example .env` and change the secrets. Set `ECC_GIT_URL` now if you will run an internal mirror (step 5). For a hostname other than `localhost`, update the URLs as described in [INSTALLATION.md](INSTALLATION.md#hostnames-and-urls).

2. **Run the installer.**

   ```bash
   airgap/install_server.sh --model-archive /path/to/ollama-models-qwen3.5-9b.tar.gz
   # CPU-only server:
   airgap/install_server.sh --model-archive /path/to/ollama-models-qwen3.5-9b.tar.gz --cpu
   ```

   | Flag | Effect |
   |---|---|
   | `--model-archive <file>` | Extract the model archive into the Docker volume `ai-platform_ollama` |
   | `--cpu` | Use `docker-compose.cpu.yml` as well (no GPU reservation) |
   | `--skip-verify` | Do not verify `SHA256SUMS` |
   | `-h`, `--help` | Show usage |

   What it does:

   1. **Verify checksums**: `sha256sum --quiet -c SHA256SUMS` in `airgap/dependencies/` (fails if `SHA256SUMS` is missing or any file differs).
   2. **Load images**: `gunzip -c <file> | docker load` for every `airgap/dependencies/images/*.tar.gz`.
   3. **Model weights**: creates the volume `ai-platform_ollama`, extracts `--model-archive` into `/root/.ollama`, then checks that a manifest for `OLLAMA_MODEL` (from `.env`, default `qwen3.5:9b`) exists. Without the model it prints a warning (chat requests would fail) and continues.
   4. **Start**: `docker compose up -d --wait --wait-timeout 600 keycloak postgres ollama litellm open-webui`, then `docker compose up -d skills-seed skills-sync ollama-pull`. `ollama-pull` finds the model and pulls nothing.
   5. **Wait for seeding**: waits up to 5 minutes for `ai-platform-skills-seed-1` to exit with code 0 and prints its last log lines; on failure prints the log and exits 1.

   It ends with the URLs and default credentials.

3. **The model archive can be added later**: re-run `airgap/install_server.sh --model-archive <file>` (images are re-loaded, which is harmless).

## Step 5: Internal git mirror for ECC (optional)

The skills content that opencode and Open WebUI receive always comes from LiteLLM's database, never from git. Only the LiteLLM admin UI **Skills** page (the Claude Code plugin marketplace) shows entries whose source is a git sub-directory (`git-subdir`, URL = `ECC_GIT_URL`, path `skills/<name>`). Tools that install plugins from that marketplace would fetch from that URL. To make it resolvable offline, publish the bundled repository on an internal git server:

```bash
# on a machine that can reach the internal git server
git clone --mirror airgap/dependencies/git/ecc-skills.bundle ecc-skills.git
cd ecc-skills.git
git remote set-url origin https://git.example.internal/mirrors/ecc-skills.git     # an empty repository you created
git push --mirror origin
```

The bundle is not a clone of upstream ECC: `download_dependencies.py` builds it from the repository's own `skills/` folder (manifest source `local:skills`): one commit on branch `main` in which every `skills/<group>/<name>/SKILL.md` becomes `skills/<name>/` (69 ECC skills + `openspec` = 70), plus `ecc-LICENSE` and `ecc-SOURCE.txt`. Its layout matches the marketplace entries (`ECC_GIT_PATH_PREFIX` default `skills`). Rebuild it with `python3 airgap/download_dependencies.py --only git --force` whenever a skill folder changes.

Then set `ECC_GIT_URL=https://git.example.internal/mirrors/ecc-skills.git` in `.env` **before** the first `skills-seed` run. `seed_skills.py` only creates marketplace entries that do not exist yet, so if they were already created with the GitHub URL, delete them and seed again:

```bash
docker compose exec -T postgres psql -U postgres -d litellm -c 'DELETE FROM "LiteLLM_ClaudeCodePluginTable";'
docker compose run --rm skills-seed
```

(This removes every marketplace entry, including any you added by hand. The DB skills store is not affected.)

## Step 6: Install the clients offline

The opencode 2.4.5 binary comes from the bundle; the plugin needs no packages. Details of every flag: [OPENCODE.md](OPENCODE.md#installation). For the legacy opencode 1.x client use `opencode/v1/...` instead (see [OPENCODE-V1.md](OPENCODE-V1.md)); it also seeds the npm plugin runtime.

### Linux

```bash
cd sso-ai-platform
LITELLM_URL=http://<server>:4000 KEYCLOAK_ISSUER=http://<server>:8080/realms/ai-platform ./opencode/v2/linux/install.sh --airgap
```

`--airgap` = `--with-binaries` + offline environment:

- extracts `opencode-v2/opencode-linux-x64.tgz` (or the `-baseline` build when `/proc/cpuinfo` has no `avx2`) to `~/.opencode/bin/opencode`;
- writes `~/.config/opencode/airgap.env` (`OPENCODE_DISABLE_MODELS_FETCH=1`, `OPENCODE_DISABLE_FREE_MODELS=1`, `OPENCODE_DISABLE_AUTOUPDATE=1`) and adds to `~/.bashrc` a line that sources it and puts `~/.opencode/bin` on `PATH`.

Open a new shell (or `. ~/.config/opencode/airgap.env; export PATH="$HOME/.opencode/bin:$PATH"`). The Keycloak issuer is stored in the plugin's `settings.json`, so no shell variable is needed. Shells other than bash must source `airgap.env` themselves.

### Windows

```powershell
cd sso-ai-platform
powershell -ExecutionPolicy Bypass -File .\opencode\v2\windows\install.ps1 -Airgap -LiteLLMUrl http://<server>:4000 -KeycloakIssuer http://<server>:8080/realms/ai-platform
```

`-Airgap` = `-WithBinaries` + offline environment:

- extracts `opencode-v2\opencode-windows-x64.tgz` to `%USERPROFILE%\.opencode\bin` and adds it to the user `PATH`;
- sets the user environment variables `OPENCODE_DISABLE_MODELS_FETCH`, `OPENCODE_DISABLE_FREE_MODELS`, `OPENCODE_DISABLE_AUTOUPDATE` to `1`.

Open a new terminal.

### Why the lock file matters (legacy opencode 1.x only)

opencode 2 bundles everything the platform plugin needs, so this section only applies to `opencode/v1`. opencode 1.x installs `@opencode-ai/plugin` into its config directory with npm at start-up unless `package-lock.json` already covers `package.json`. Without the lock file it tries npm and **hangs** offline. The installers therefore copy all three (`node_modules`, `package.json`, `package-lock.json`). If the existing `package.json` has other dependencies, the installer seeds `node_modules` but leaves the lock file untouched and prints a `note`; resolve such extra dependencies manually.

## How each component stays offline

| Component | Mechanism |
|---|---|
| Docker images | Loaded from the bundle; pinned by digest at download time |
| Model | Restored from the archive; `ollama-pull` runs `ollama show` first and only pulls when the model is missing |
| LiteLLM | `LITELLM_LOCAL_MODEL_COST_MAP=True` (bundled price map instead of a GitHub fetch); `STORE_MODEL_IN_DB=False` |
| Open WebUI | `OFFLINE_MODE=true`, `HF_HUB_OFFLINE=1` (no Hugging Face downloads, no update checks), `ENABLE_OLLAMA_API=false` |
| Keycloak | Realm and theme from the repository; the theme uses no external fonts or CDNs |
| Skills | Seeded from `skills/ecc` and `skills/platform`; clients receive them from LiteLLM. Marketplace entries reference `ECC_GIT_URL` (internal mirror) |
| opencode | Policies allow only the `ai-platform` provider and integration and remove the `webfetch`/`websearch`/`browser` tools; `update: "disable"`, `share: "disabled"`, `automations: false`, `lsp: false`, `formatter: false`; bundled OpenAI-compatible provider (no npm); `OPENCODE_DISABLE_*` variables; plugin without package dependencies |
| opencode skills | Synced from LiteLLM; if LiteLLM is unreachable the last cached copy is used |
| Test and helper scripts | Python standard library only |

## Verification

On the server:

```bash
docker compose ps -a
docker compose exec ollama ollama list                     # qwen3.5:9b
docker compose logs skills-seed | tail -2                  # 70 skills, marketplace 70
docker compose logs --tail 1 skills-sync                   # LiteLLM has 70 skills -> Open WebUI ...
python3 scripts/e2e_test.py
KC_USER=user1 KC_PASSWORD=user1 python3 scripts/e2e_openwebui.py
```

Offline proof for the client (run where the stack is up and the bundle is present):

```bash
scripts/airgap_client_test.sh
```

It creates an internal Docker network without internet (`ai-platform-offline-test`), attaches Keycloak and LiteLLM, and in a clean container proves `https://registry.npmjs.org` is unreachable, runs `install.sh --airgap` from the bundle, and runs the full TUI test (`scripts/e2e_opencode_tui.sh`). See [TESTING.md](TESTING.md#scriptsairgap_client_testsh).

## Manual server installation (without install_server.sh)

Equivalent manual steps, for review or for hosts where the script cannot be used:

```bash
# 1. verify
(cd airgap/dependencies && sha256sum -c SHA256SUMS)

# 2. load images
for f in airgap/dependencies/images/*.tar.gz; do gunzip -c "$f" | docker load; done

# 3. restore the model into the Ollama volume
docker volume create ai-platform_ollama
docker run --rm -v ai-platform_ollama:/root/.ollama -v /path/to/archive-dir:/in:ro --entrypoint sh \
  ollama/ollama:0.40.19 -c "tar -xzf /in/ollama-models-qwen3.5-9b.tar.gz -C /root/.ollama"

# 4. start (add -f docker-compose.cpu.yml without GPU)
docker compose up -d
docker compose logs -f skills-seed
```

The model can also be provided by copying the `models` directory of an Ollama installation (`~/.ollama/models` or the contents of the `ai-platform_ollama` volume on an internet machine) into `/root/.ollama/models` inside the volume.

## Updating an air-gapped installation

1. On the internet machine: update the repository, adjust `airgap/dependencies.txt` if versions changed, run `python3 airgap/download_dependencies.py --force` (or delete the changed files and run without `--force`), and `airgap/export_model.sh` if the model changed.
2. Transfer the repository and, if needed, the new model archive.
3. On the server: back up ([INSTALLATION.md](INSTALLATION.md#day-2-operations)), then `airgap/install_server.sh [--model-archive <file>]`. Compose recreates the containers whose images changed.
4. On workstations: re-run the client installer with `--airgap` / `-Airgap`.
