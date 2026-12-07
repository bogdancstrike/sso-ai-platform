# AI Platform rules (mandatory)

## Spec-driven development (OpenSpec)
When the user asks you to implement, add, build, change, update, extend, refactor, migrate, design, plan or
re-architect ANY feature, module, endpoint, service, API, app or platform:

1. Your FIRST action MUST be to load the `openspec` skill with the skill tool. Do not read, edit or write
   source files before that.
2. Follow the skill: create `openspec/changes/<change-id>/` with `proposal.md`, `tasks.md` and spec deltas
   (`specs/<capability>/spec.md`), then STOP and ask the user to approve.
3. Only after the user explicitly approves, implement the tasks, then archive the change.

Exceptions (no proposal needed): typo / formatting / comment-only edits, a one-line bug fix with an obvious
cause, and pure questions about the code.

The user can also start this workflow explicitly with /spec, /specs, /openspec or /openspecs.
