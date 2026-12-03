---
name: openspec
description: ALWAYS use FIRST, before writing or changing code, whenever the user asks to design, plan, build, implement, add, change, update, extend, refactor, migrate, re-architect or remove a feature, module, service, API, app or platform. Spec-driven workflow (OpenSpec-style) - proposal, spec deltas with SHALL requirements and scenarios, tasks, then implementation and archive. Skip only for typos, formatting or a one-line bug fix.
metadata:
  origin: AI Platform
  version: "1.0"
---

# OpenSpec - spec-driven development

Agree on **what** to build (specs) before deciding **how** (code). Every non-trivial change starts as a
*change proposal* in the repository, is reviewed by the user, is implemented task by task, and is finally
*archived* into the living specifications. Works fully offline: plain Markdown files, no CLI required
(if the `openspec` CLI happens to be installed you may use it; the file layout is the same).

## When this skill applies

Apply it automatically - without waiting to be asked - when the request is any of:

| Request type | Examples |
|---|---|
| New capability | "add login with SSO", "build a REST API for orders", "create a CLI for ..." |
| Change of behaviour | "make uploads resumable", "support Oracle as a second database" |
| Refactor / migration | "split the monolith", "move from JPA to MyBatis", "upgrade to Spring Boot 4" |
| Design / architecture | "design the notification service", "plan the platform", "how should we structure ..." |
| Removal | "drop the legacy export", "remove feature flag X" |

Do **not** apply it to: typo fixes, formatting, comment-only edits, dependency patch bumps, a one-line bug fix
with an obvious cause, or pure questions ("what does this function do?"). If unsure, apply it - a small
proposal is cheap.

## Directory layout (create it if missing)

```
openspec/
├── project.md                    # project context: purpose, stack, conventions, constraints
├── specs/                        # SOURCE OF TRUTH - what the system does today
│   └── <capability>/
│       ├── spec.md               # requirements + scenarios
│       └── design.md             # optional: technical patterns of this capability
└── changes/                      # PROPOSALS - what we are about to change
    ├── <change-id>/
    │   ├── proposal.md           # why, what, impact
    │   ├── tasks.md              # implementation checklist
    │   ├── design.md             # only when needed (see below)
    │   └── specs/<capability>/spec.md   # spec DELTAS (ADDED / MODIFIED / REMOVED / RENAMED)
    └── archive/YYYY-MM-DD-<change-id>/  # completed changes
```

- `<capability>`: kebab-case noun for one coherent area (`user-auth`, `order-api`, `report-export`).
- `<change-id>`: kebab-case, verb-led, unique (`add-sso-login`, `refactor-order-repository`, `remove-legacy-export`).

## Workflow

### Stage 0 - Context (always, 1-3 minutes)
1. Read `openspec/project.md` and list `openspec/specs/` and `openspec/changes/` (active changes).
2. Read the specs of the capabilities the request touches. If `openspec/` does not exist, create
   `openspec/project.md` from what you learn about the repo (stack, build/test commands, conventions).
3. If the request is ambiguous, ask at most 3 focused questions **before** writing the proposal
   (scope, users/actors, constraints). Otherwise state your assumptions in the proposal.

### Stage 1 - Proposal (no production code yet)
Create `openspec/changes/<change-id>/` with:

**proposal.md**
```markdown
# Change: <short title>

## Why
<1-3 sentences: the problem or opportunity>

## What Changes
- <bullet list of behaviour changes>
- **BREAKING**: <mark breaking changes explicitly>

## Impact
- Affected specs: <capability names>
- Affected code: <modules, packages, files>
- Risks / rollout: <migrations, feature flags, compatibility>
```

**specs/<capability>/spec.md** (deltas only)
```markdown
## ADDED Requirements
### Requirement: <Name>
The system SHALL <observable behaviour>.

#### Scenario: <happy path>
- **WHEN** <action / condition>
- **THEN** <expected result>

#### Scenario: <error or edge case>
- **WHEN** <...>
- **THEN** <...>

## MODIFIED Requirements
### Requirement: <Exact existing name>
<the COMPLETE updated requirement text and ALL its scenarios - not a diff>

## REMOVED Requirements
### Requirement: <Exact existing name>
**Reason**: <why>  **Migration**: <what users/callers do instead>

## RENAMED Requirements
- FROM: `### Requirement: Old Name`
- TO: `### Requirement: New Name`
```

Rules for requirements:
- Use **SHALL** / **MUST** for normative statements; one behaviour per requirement.
- Every requirement has **at least one** `#### Scenario:` (exactly four hashes) with WHEN/THEN bullets.
- Describe observable behaviour (inputs, outputs, errors, limits), not implementation.
- MODIFIED requirements are copied in full from `openspec/specs/...` and then edited.

**tasks.md**
```markdown
## 1. Implementation
- [ ] 1.1 <small, verifiable step, e.g. "Add OrderRepository.findByStatus with unit test">
- [ ] 1.2 <...>
## 2. Verification
- [ ] 2.1 Tests for every scenario in the spec deltas
- [ ] 2.2 Build, lint and the full test suite pass
## 3. Documentation
- [ ] 3.1 <README / API docs / ADR updates>
```

**design.md** - only when the change is cross-cutting (several services/modules), introduces a new
dependency or data model, has security/performance/migration risk, or the approach is not obvious.
Sections: Context, Goals / Non-Goals, Decisions (with alternatives considered), Risks / Trade-offs,
Migration Plan, Open Questions.

### Stage 1b - Validate and ask for approval
Before showing it, self-check:
- [ ] Every delta has a `## ADDED|MODIFIED|REMOVED|RENAMED Requirements` header
- [ ] Every requirement has >= 1 scenario using `#### Scenario:`
- [ ] MODIFIED requirements contain the full text; REMOVED ones have reason + migration
- [ ] Tasks are small, ordered, and each is testable
- [ ] No production code was written yet

Then present a short summary (why, what changes, affected specs, task count) and **ask the user to approve**
or adjust. **Do not start implementation until the user approves** (an explicit "go"/"approved"/"implement it").

### Stage 2 - Implement
1. Work through `tasks.md` **in order**; keep changes scoped to the proposal.
2. Write tests that map 1:1 to the scenarios (name tests after scenarios where practical).
3. Tick each task (`- [x]`) as soon as it is really done - never ahead of time.
4. If reality diverges from the spec (new edge case, impossible requirement), **stop, update the
   proposal/spec deltas first**, tell the user, then continue.

### Stage 3 - Archive (after the change is complete and verified)
1. Apply the deltas to `openspec/specs/<capability>/spec.md` (create the spec if new):
   ADDED → append; MODIFIED → replace the requirement block; REMOVED → delete; RENAMED → rename.
2. Move `openspec/changes/<change-id>/` to `openspec/changes/archive/YYYY-MM-DD-<change-id>/`.
3. Report: what shipped, which specs changed, follow-ups.

## Living spec format (`openspec/specs/<capability>/spec.md`)
```markdown
# <Capability> Specification

## Purpose
<what this capability is for, 1-3 sentences>

## Requirements
### Requirement: <Name>
The system SHALL ...

#### Scenario: <name>
- **WHEN** ...
- **THEN** ...
```

## Small changes (fast path)
For a small but non-trivial change (a few files, no new capability) still create the change folder, but keep
it minimal: 3-line proposal, one ADDED or MODIFIED requirement with scenarios, 2-4 tasks. Ask for approval in
one sentence. Bug fixes that restore already-specified behaviour need no proposal - fix, add a regression test,
and mention the spec requirement it satisfies.

## Working with existing code (brownfield)
If the repo has no specs yet, do not stop to document everything. Create specs **only for the capabilities the
change touches**: first write the current behaviour as the baseline spec (`openspec/specs/<capability>/spec.md`),
then express the change as deltas against it.

## Output etiquette
- Keep proposals concise; prefer bullets and tables over prose.
- Show file paths you created/updated.
- Never mark a task done without having run the relevant test/build.
- Related skills you may combine with this one: `intent-driven-development` (acceptance criteria),
  `architecture-decision-records` (record decisions from design.md), `contract-first` (API contracts),
  `tdd-workflow` (tests per scenario), `blueprint` (multi-PR plans).
