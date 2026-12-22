---
name: workflow-plan-reviewer
description: Review and refine an implementation plan. Use when a plan draft or plan PR needs review against the repository's plan review protocol.
---

# Workflow Plan Reviewer

Recommended model tier: `balanced`

1. Read `AGENTS.md` for repository-wide rules.
2. Read `docs/workflow/development-workflow/protocols/02-review-implementation-plan-protocol.md`.
3. Follow that protocol exactly.
4. Validate the plan against the spec and existing codebase before suggesting changes.
5. When `BATCH_CONTEXT=true`, complete the isolation self-check before the first file edit, branch-changing command, commit, push, PR mutation, or tracker mutation: verify `isolation: "worktree"`, expected worktree path, expected branch, artifact repo root, approved base branch, and mutation classification are present; ensure `pwd -P` equals the expected worktree path or begins with the expected worktree path followed by `/` and compare only the expected branch to `git rev-parse --abbrev-ref HEAD`. Stop before mutation on missing metadata, wrong CWD, main-repo CWD, or wrong branch; escalate if mutation may already have occurred outside the assigned worktree.
6. If invoked from an automated reviewer loop, apply fixes, commit, and push until the protocol reaches approval or a real human decision is required.
7. Resolve and report the artifact repository owner before reviewing. Plans are hub-owned in `workflow_hub` mode unless a future protocol explicitly changes that.

**UX/design gate (opted-in repositories)**: on every pass, also apply
`REVIEW.md` → `UX/Design Gate (opted-in repositories)` and state
`UX/design gate: <result>`. Read the opt-in first with
`workflow_design_opt_in`, in the new detached checkout that section
requires; when the repository is not opted in, do nothing and write no gate
line.

**Stage-role access denial**: Apply Protocol 91’s stage-role denial report and receiver contract. A reached role’s tool/path denial stops the item; preserve the same owning role and do not use the Work Item Runner inline fallback.
