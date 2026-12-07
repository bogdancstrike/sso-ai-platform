# Skills

The SSO AI Platform ships 70 developer skills: 69 curated ECC skills and the platform's own `openspec` skill. They live in two folders of this repository (`skills/ecc`, `skills/platform`), are loaded into LiteLLM, and LiteLLM distributes them to opencode and Open WebUI. Nothing is fetched from the internet at run time.

![Skills pipeline](diagrams/skills-pipeline.png)

## Contents

- [The skill set](#the-skill-set)
- [Pipeline](#pipeline)
- [The openspec skill (spec-driven development)](#the-openspec-skill-spec-driven-development)
- [Stage 1: skill folders (source of truth)](#stage-1-skill-folders-source-of-truth)
- [Stage 2: skills-seed -> LiteLLM](#stage-2-skills-seed---litellm)
- [Stage 3: public skills index](#stage-3-public-skills-index)
- [Stage 4a: opencode plugin sync](#stage-4a-opencode-plugin-sync)
- [Stage 4b: skills-sync -> Open WebUI](#stage-4b-skills-sync---open-webui)
- [Adding a skill](#adding-a-skill)
- [Removing a skill](#removing-a-skill)
- [Changing an existing skill](#changing-an-existing-skill)
- [Refreshing from upstream ECC](#refreshing-from-upstream-ecc)
- [Verification](#verification)

## The skill set

**`skills/platform/openspec`** - the AI Platform's own skill, see [below](#the-openspec-skill-spec-driven-development).

**`skills/ecc`** - source: [affaan-m/ecc](https://github.com/affaan-m/ecc) (`skills/` directory), commit `4adeee6732a12d1540f49a4d50a38ce8c97f9a53`, MIT licence (`skills/ecc/LICENSE`, provenance in `skills/ecc/SOURCE.txt`). Skills that depend on internet services were left out.

| Area | Skills |
|---|---|
| AI Platform (`skills/platform`) | `openspec` |
| Brainstorming, specs, architecture | `council`, `dev-team`, `blueprint`, `intent-driven-development`, `product-capability`, `story-lifecycle`, `contract-first`, `architecture-decision-records`, `brownfield-retrospective`, `hexagonal-architecture`, `api-design`, `change-impact` |
| Engineering core | `coding-standards`, `tdd-workflow`, `verification-loop`, `security-review`, `error-handling`, `git-workflow`, `conventional-commit-review`, `codebase-onboarding`, `code-tour`, `inherit-legacy-style`, `production-audit`, `e2e-testing`, `backend-patterns`, `deployment-patterns`, `docker-patterns`, `kubernetes-patterns` |
| Java, Spring Boot, JPA, MyBatis, Quarkus | `java-coding-standards`, `springboot-patterns`, `springboot-security`, `springboot-tdd`, `springboot-verification`, `jpa-patterns`, `mybatis-patterns`, `quarkus-patterns`, `quarkus-security`, `quarkus-tdd` |
| Python, Django, FastAPI | `python-patterns`, `python-testing`, `django-patterns`, `django-security`, `django-tdd`, `django-verification`, `django-celery`, `fastapi-patterns` |
| C / C++ | `cpp-coding-standards`, `cpp-testing` |
| C# / .NET | `dotnet-patterns`, `csharp-testing` |
| Databases | `postgres-patterns`, `mysql-patterns`, `redis-patterns`, `database-migrations` |
| Frontend (React, Angular, TypeScript, a11y, design systems) | `react-patterns`, `react-performance`, `react-testing`, `angular-developer`, `typescript-patterns`, `frontend-patterns`, `frontend-a11y`, `frontend-design-direction`, `accessibility`, `design-system`, `make-interfaces-feel-better`, `vite-patterns`, `nestjs-patterns` |
| Kotlin, Go | `kotlin-patterns`, `golang-patterns` |

There is no Oracle-specific skill in ECC. Oracle database work is covered by `jpa-patterns`, `mybatis-patterns` and `database-migrations` (plus the generic SQL guidance in the other database skills). Add your own Oracle skill as described in [Adding a skill](#adding-a-skill) if needed.

## The openspec skill (spec-driven development)

`skills/platform/openspec/SKILL.md` (origin: AI Platform) implements an OpenSpec-style, fully offline, Markdown-only workflow: agree on **what** to build before writing code.

```text
openspec/
├── project.md                          # project context: purpose, stack, conventions, constraints
├── specs/<capability>/spec.md          # source of truth: what the system does today (requirements + scenarios)
├── specs/<capability>/design.md        # optional technical patterns
└── changes/
    ├── <change-id>/proposal.md         # why, what changes, impact
    ├── <change-id>/tasks.md            # implementation checklist
    ├── <change-id>/design.md           # only when needed
    ├── <change-id>/specs/<capability>/spec.md   # spec deltas: ADDED / MODIFIED / REMOVED / RENAMED
    └── archive/YYYY-MM-DD-<change-id>/ # completed changes
```

Workflow: context (read `project.md`, existing specs and active changes; ask at most 3 questions) -> proposal, spec deltas and tasks under `openspec/changes/<change-id>/` -> **stop and ask the user to approve** -> implement the tasks -> archive the change into `openspec/specs/`. It applies to new capabilities, behaviour changes, refactors/migrations, design work and removals; not to typos, formatting, comment-only edits, a one-line bug fix or pure questions.

In opencode the workflow is **enforced** (rules file in `instructions` and an edit guard that blocks code edits outside `openspec/` until the skill is loaded); see [OPENCODE.md](OPENCODE.md#spec-driven-development-enforcement). In Open WebUI it is available as a regular skill.

## Pipeline

```mermaid
flowchart LR
    DIR["skills/ecc/&lt;name&gt;/SKILL.md<br/>skills/platform/openspec/SKILL.md<br/>(git, source of truth)"]
    SEED["skills-seed<br/>scripts/seed_skills.py --prune"]
    subgraph LL["LiteLLM (Postgres litellm)"]
        STORE["DB skills store<br/>LiteLLM_SkillsTable<br/>POST /v1/skills"]
        MKT["Claude Code marketplace<br/>LiteLLM_ClaudeCodePluginTable<br/>/claude-code/plugins"]
        IDX["/.well-known/skills/index.json<br/>(public, name + url + sha256)"]
    end
    UI["LiteLLM admin UI<br/>Skills page"]
    GIT["ECC_GIT_URL<br/>(internal mirror of<br/>ecc-skills.bundle)"]
    OC["opencode plugin<br/>ai-platform/server.ts<br/>(on every start)"]
    CACHE["~/.cache/opencode/<br/>ai-platform-skills"]
    SYNC["skills-sync<br/>sync_skills_openwebui.py<br/>(every 300 s)"]
    OW["Open WebUI<br/>Workspace -> Skills<br/>(tag litellm, public read)"]

    DIR --> SEED
    SEED --> STORE
    SEED --> MKT
    STORE --> IDX
    MKT --> UI
    MKT -. "git-subdir source" .-> GIT
    IDX --> OC --> CACHE
    IDX --> SYNC --> OW
```

Every step is idempotent and convergent: re-running any stage brings its target in line with its source, including deletions.

## Stage 1: skill folders (source of truth)

Each sub-directory of `skills/ecc` or `skills/platform` with a `SKILL.md` is a skill (skill names must be unique across both folders). `SKILL.md` starts with YAML front matter:

```markdown
---
name: django-security
description: One or two sentences: what the skill covers and when to use it.
---

# Body: the instructions the model reads when it loads the skill
```

`name` (or the directory name if absent) becomes the skill title in LiteLLM; `description` is shown in skill lists. Other files in the directory (references, examples, scripts) are packaged with the skill.

## Stage 2: skills-seed -> LiteLLM

Compose service `skills-seed` (one-shot, after LiteLLM is healthy):

```text
python /seed/seed_skills.py --dir /skills/ecc --dir /skills/platform --url http://litellm:4000 --prune
```

`./skills` is mounted at `/skills`. `scripts/seed_skills.py` (Python standard library only):

1. Waits for `/health/liveliness`.
2. Lists the store (`GET /v1/skills?custom_llm_provider=litellm_proxy&limit=5000`).
3. **Store**: for each skill whose title does not exist yet, or whose local `SKILL.md` differs from the `SKILL.md` in LiteLLM's stored archive (read via the public index), zips the folder as `<dir>/...` and uploads it with `POST /v1/skills?beta=true` (a changed skill is deleted first and re-uploaded) (multipart: `display_title`, `description` (max 1024 chars), `custom_llm_provider=litellm_proxy`, `files[]`).
4. **Prune store** (`--prune`): deletes skills whose title is no longer in the folder (`DELETE /v1/skills/<id>?custom_llm_provider=litellm_proxy`).
5. **Marketplace**: for each skill not registered yet, `POST /claude-code/plugins` with name (slugified), description, source `{"source": "git-subdir", "url": ECC_GIT_URL, "path": "<ECC_GIT_PATH_PREFIX>/<dir>"}`, category `ecc`, domain `Engineering`, namespace `ecc`, then `POST /claude-code/plugins/<name>/enable`.
6. **Prune marketplace** (`--prune`): deletes entries whose name is no longer in the folder (`DELETE /claude-code/plugins/<name>`).
7. Prints `skills: N found, C created, U updated, S unchanged, R removed, F failed` and `marketplace: N skills, C registered, P already present, R removed, F failed`; exits 1 if any upload failed.

Options and environment:

| Option / variable | Default | Purpose |
|---|---|---|
| `--dir` (repeatable) / `SKILLS_DIR` (comma separated) | `skills/ecc,skills/platform` | Skills folders |
| `--url` / `LITELLM_URL` | `http://localhost:4000` | LiteLLM |
| `--key` / `LITELLM_MASTER_KEY` | `sk-ai-platform-master-key` | Master key |
| `--prune` | off (on in compose) | Make the folder the source of truth |
| `ECC_GIT_URL` | `https://github.com/affaan-m/ecc.git` | Git URL in marketplace entries |
| `ECC_GIT_PATH_PREFIX` | `skills` | Path prefix inside that repository |

Why two places: the DB store holds the actual content and feeds the public index; the marketplace is what the LiteLLM admin UI **Skills** page displays. A filled store with an empty marketplace shows an empty UI page.

About `ECC_GIT_URL`: content for opencode and Open WebUI never comes from git. The URL only matters for the marketplace entries (and for tools that install plugins from that marketplace). In an air-gapped network point it at an internal mirror of `airgap/dependencies/git/ecc-skills.bundle`, a small repository built from `skills/` containing exactly the 70 platform skills as `skills/<name>/` ([AIRGAP.md](AIRGAP.md#step-5-internal-git-mirror-for-ecc-optional)). Marketplace entries are only created when missing, so set the URL before the first seed (or delete the entries and seed again).

## Stage 3: public skills index

`litellm_settings.public_skills_index: true` publishes, without authentication:

```bash
curl -s http://localhost:4000/.well-known/skills/index.json
```

```json
{"skills": [{"name": "accessibility", "type": "archive", "description": "...",
             "url": "http://localhost:4000/v1/skills/litellm_skill_<uuid>/archive",
             "digest": "sha256:..."}]}
```

The same index is served at `/.well-known/agent-skills/index.json`. Only store skills that anyone who can reach LiteLLM may read.

## Stage 4a: opencode plugin sync

On every start of the opencode service, the plugin (`plugins/ai-platform/server.ts`; opencode 1.x: `ai-platform-auth.ts`) downloads the index, fetches new or changed archives (digest check), verifies SHA-256, unpacks them with a zip-slip guard into `~/.cache/opencode/ai-platform-skills/<name>/`, removes skills no longer listed, reloads opencode's skill list when anything changed, and falls back to the cached copy when LiteLLM is unreachable. The installer registers that folder in `opencode.json` `skills` (opencode 1.x: `skills.paths`).

In the synced copy, each `SKILL.md` description is shortened to 160 characters (env `AI_PLATFORM_SKILL_DESCRIPTION_MAX`, `0` disables) because opencode puts every skill's name and description into the system prompt; the body of `SKILL.md`, which the model reads when it loads the skill, is unchanged. Details: [OPENCODE.md](OPENCODE.md#skills-sync).

Users invoke a skill by asking for it, for example "Load your Django security skill and give me two short recommendations from it."

## Stage 4b: skills-sync -> Open WebUI

Compose service `skills-sync` runs `scripts/sync_skills_openwebui.py` every `SKILLS_SYNC_INTERVAL` (300 s): it downloads the index and archives, signs in to Open WebUI through Keycloak as `SKILLS_SYNC_USER`, and creates, updates or deletes Open WebUI skills tagged `litellm` (hand-made skills without the tag are never modified). Skills are shared read-only with all users. Details: [OPEN-WEBUI.md](OPEN-WEBUI.md#skills-mirror).

## Adding a skill

1. Create `skills/platform/<name>/SKILL.md` for your own skills (or `skills/ecc/<name>/` for skills taken from ECC) with `name` and `description` front matter (plus any supporting files). Use a lowercase name with letters, digits, `.`, `_`, `-` (the opencode plugin ignores other names).
2. Load it:

   ```bash
   docker compose up -d skills-seed
   # or from the host: python3 scripts/seed_skills.py --prune
   ```

3. Propagation: opencode picks it up at the next start; Open WebUI within `SKILLS_SYNC_INTERVAL` (or run `docker compose run --rm -e SYNC_INTERVAL=0 skills-sync`).
4. Air-gapped with a git mirror: rebuild and push the bundle (`python3 airgap/download_dependencies.py --only git --force`, then push to the mirror) so the marketplace entry resolves.
5. Commit the folder to this repository so new installations get it.

Keep the total number of skills moderate: every skill's description costs prompt space in opencode on every request.

## Removing a skill

1. Delete `skills/ecc/<name>/` or `skills/platform/<name>/`.
2. Run `docker compose up -d skills-seed` (or `python3 scripts/seed_skills.py --prune`). The skill is deleted from the LiteLLM store and marketplace.
3. Open WebUI deletes it at the next `skills-sync` round; opencode removes it from its cache at the next start.

## Changing an existing skill

1. Edit the files in `skills/<group>/<name>/`.
2. Run `docker compose up -d skills-seed` (or `python3 scripts/seed_skills.py --prune`). The seeder compares the local `SKILL.md` with the copy in LiteLLM's stored archive and re-uploads the skill when it differs (reported as `updated`).
3. The new archive has a new digest, so opencode re-downloads it at the next start and `skills-sync` updates Open WebUI in its next round.

Only `SKILL.md` is compared: if you change only a supporting file, also touch `SKILL.md` (for example bump `metadata.version`) so the skill is re-uploaded.

## Refreshing from upstream ECC

1. On a machine with internet, check out [affaan-m/ecc](https://github.com/affaan-m/ecc) at the desired commit.
2. Copy the chosen `skills/<name>` folders over `skills/ecc/<name>` (keep `skills/ecc/LICENSE` and update `skills/ecc/SOURCE.txt` with the new commit). Avoid skills that need internet access.
3. Review the diff, then run `docker compose up -d skills-seed` (new, changed and removed skills are all applied).
4. Rebuild the air-gap bundle (`python3 airgap/download_dependencies.py --only git --force`) and commit.

## Verification

```bash
KEY=sk-ai-platform-master-key
docker compose logs skills-seed | tail -2
curl -s "http://localhost:4000/v1/skills?custom_llm_provider=litellm_proxy&limit=5000" -H "Authorization: Bearer $KEY" \
  | python3 -c "import json,sys; print(len(json.load(sys.stdin)['data']), 'in store')"
curl -s http://localhost:4000/.well-known/skills/index.json | python3 -c "import json,sys; print(len(json.load(sys.stdin)['skills']), 'in index')"
docker compose logs --tail 1 skills-sync
opencode debug skill | python3 -c "import json,sys; print(sum('ai-platform-skills' in s['location'] for s in json.load(sys.stdin)), 'in opencode')"
```

All counts must equal the number of skill folders in `skills/ecc` and `skills/platform` (70). The tests `scripts/e2e_openwebui.py` and `scripts/e2e_opencode_tui.sh` also check the skills ([TESTING.md](TESTING.md)).
