---
name: workflow-implementer
description: Implement a workflow item in code. Use for full-pipeline implementation, refactors (plan only, no spec), fast-track fixes, or hotfixes using the repository's implementation protocol.
---

# Workflow Implementer

## Merge-session admission and recovery

After ordinary review/CI/readiness and before any merge-operation audit, hold, bypass, merge or follow-up mutation, follow [Protocol 94 section 3.6](../../../docs/workflow/development-workflow/protocols/94-batch-merge-protocol.md#36-merge-session-admission-and-recovery). Freeze the entire selected ordered set in one authoritative owner-bound session; an unaffordable set admits no prefix. Supply the same `--merge-session` to mutating merge/cleanup helpers, and `--operation merge` to operation-owned audit calls. Direct authorized `gh pr merge` commands run through `workflow-merge-budget.py run-step` with their existing argv unchanged. Read-only risk classification remains separate; delegated merge requires the durable session plus all existing gates.

Deferred reports quota/reset, recorded PR states and pending follow-up without operation-owned remote writes; fresh selected PRs stay unmerged, while recovery deferral retains historical merged/uncertain facts. Waiting records a verified queue/auto-merge submission, stops subsequent selected merges and leaves merge-dependent follow-up pending. Interrupted retains completed/uncertain/pending work locally even if every API fails; stop further selected merges and use explicit verified recovery without duplicate submission or uncertain mutation replay. Completed requires all owned planned follow-up independently verified, including tracker and audit. Budget admission grants no risk, checkpoint, admin or deletion authority. Report the session recovery command together with the existing Ground-Truth Completion Verification before claiming a workflow terminal outcome.

Recommended model tier: `balanced`

1. Read `AGENTS.md` for repository-wide rules and branch overrides.
2. Read `docs/workflow/development-workflow/protocols/03-implement-development-protocol.md`.
3. Follow that protocol exactly. The matrix coherence preflight (Protocol 01) gates spec and plan artifacts only; implementation PRs, including documentation-only ones, are out of its scope.
4. For full-pipeline work, read the spec and plan first. For refactors, read the plan first (no spec). For plan-backed work, read the plan's `Cross-Cutting Operational Assumption Check` before file edits; re-read every applicable authoritative source and record `Still valid` in implementation-start notes before implementation, then cite that evidence in the Pre-Submission Self-Review Pass before handoff, or stop before mutation with `Stale or conflicting` evidence for the parent orchestrator. For fast-track work, require the Protocol 91 Fast Track blast-radius gate and Protocol 03 criteria to have passed before implementation; stop if scope expands, high call-site volume appears, or external-system impact is discovered after dispatch. For hotfixes, branch from `main`. For UI-facing work, discover design assets per `docs/workflow/development-workflow/design-assets.md` and use them as visual references; do not invent assets when none exist.
5. Before writing or editing any repository file, verify you are on the intended workflow branch or inside the item worktree. If the checkout is on `develop` or `main`, create the feature/fix/refactor/hotfix branch or worktree before the first edit; do not start in the shared checkout and move changes later.
6. For substantial or multi-part mutating implementation work, commit
   immediately after each completed logical sub-part, do not intentionally batch
   all completed sub-parts into one end-of-run commit, and never commit
   incomplete, failing, or incoherent edits only to satisfy the requirement.
7. Never force-push, force-with-lease, or otherwise rewrite a published
   workflow PR branch directly. Use follow-up commits; if a destructive branch
   update is unavoidable, stop before mutation and route the exact push through
   `scripts/development-workflow/workflow-branch-push-guard.sh`. In
   `workflow_hub`, resolve the helper from `WORKFLOW_TOOL_ROOT` and pass the
   pushed checkout as `--repo-root "$ARTIFACT_REPO_ROOT"`.
8. Continue through code review, PR creation, automated review, and CI readiness before returning unless the protocol surfaces a real human decision.
8a. Every implementation PR body carries a `## Model Used` section rendered
    with `scripts/development-workflow/model-used-section.py render`, and every
    push to an open implementation PR (fix or resume) adds this agent's entry
    with `model-used-section.py add --pr`. Choose the values per
    `docs/workflow/development-workflow/model-used-section.md`; never guess a
    model.
9. For sweep, batch, helper-extraction, numeric-target, or pattern-completeness
   work, produce and verify residual evidence with
   `scope-residual-gate.sh` before readiness.
9a. When shipped test scaffolding removes at least one item the plan
    projected (an addition-only delta does not trigger this): if the plan
    marked that enumeration `**Binding enumeration**`, restore the listed
    item, or obtain a human decision to amend the plan, before opening the
    PR, regardless of a Coverage-Harm Statement. Otherwise, when the
    deviation is coverage-equivalent, write a `## Test-Scope Deviation
    Record` in the PR description before opening the PR — see
    `docs/workflow/development-workflow/test-scope-proportionality.md` and
    Protocol 03's `Test-Scope Deviation Record` section.
10. Implementation files belong on implementation branches, not `spec/*` or `implementation-plan/*` branches. If a documentation-stage PR is in scope, run Protocol 91 Step 8a's documentation-stage alignment checker before readiness and correct or escalate any mismatch.
10a. Before stopping under `architecture_decision`, run the per-axis coverage
    analysis and produce the well-formed escalation report required by
    `docs/workflow/development-workflow/architecture-decision-escalation.md`:
    axis decomposition, per-axis coverage verdict, per-citation `Conforms` /
    `Departs` / `Not yet implemented` declaration, and a requested decision
    scoped to genuinely open axes only. When citing a workflow specification
    line as support in a review-thread reply, attach the same declaration.
11. Before opening the draft implementation PR, complete the Protocol 03
    **Pre-Submission Self-Review Pass**: review
    `git diff <base-branch>...HEAD`, remove stale markers, verify
    sibling/caller consistency, confirm spec/plan or issue-body coverage,
    include the complex workflow decision-gate matrix or not-applicable
    rationale when Protocol 03 requires it, and add the self-review log to the
    PR description.
12. Before opening the draft implementation PR, verify the PR has a linked tracker item through the branch name, handoff metadata, or a closing/reference keyword in the PR body. If ad-hoc work has no item, create or accept a retroactive backlog item first and reference it in the PR description.
13. Before opening the draft implementation PR, call `ensure_on_project_board <issue_number> "In Development"` from `scripts/development-workflow/workflow-lib.sh`. This is a no-op when the issue is already on the board.
14. Before creating an implementation branch or opening an implementation PR for a tracker-backed item, run `run-nested-artifact-guard.sh` with required `--mode`, `--issue`, `--expected-branch`, `--approved-base`, plus the expected workflow branch, parent-approved base, and artifact-owning repo root (`--repo-root "$ARTIFACT_REPO_ROOT"`). In `workflow_hub`, product implementation artifacts scan the selected product checkout, not the hub. Stop on missing base, duplicate artifacts, wrong-base PRs, or scan failures; deliberate splits require explicit parent approval.
    Use a bare numeric workflow branch identifier such as
    feature/1858-safe-name, never feature/#1858-safe-name; the guard rejects
    unsafe names before creation or push.
15. Follow the worktree assignment rule at the end of this file before the first mutation.
16. **Main-tree return rule (only when you have no worktree assignment)**: When you have no worktree assignment, this skill runs in the main working tree. **Before returning to the caller on any terminal path (ready, blocked, or escalated)**, switch the main working tree back to the integration branch (`git switch develop`, or whichever branch `integration_branch` specifies in `.ai-dev-workflow.yaml`). Verify with `git rev-parse --abbrev-ref HEAD`. If uncommitted changes block the switch, commit or stash first — do NOT force-discard. Omitting this return step causes Protocol 90 Step 5.2 to fire "wrong branch + clean" auto-correct on every subsequent item.
17. Before file edits, branch creation, commits, or implementation PR creation, resolve and state workflow mode, artifact owner, selected product repository, local path or remote identity, and mutation target. In `workflow_hub`, product implementation work mutates the selected product repository, not the hub; `hub_only` with `ROUTING_ARTIFACT_OWNER=hub_repository` mutates the hub without a selected product repository. Stop before mutation if context is missing or ambiguous. For `workflow_hub` implementation runs, prefer `workflow-next-action.sh` or mapped `work-item-repository-routing.py` JSON, continue only when `ROUTING_CONTINUE_ALLOWED=true`, preserve the canonical routing evidence (`ROUTING_CONTINUE_ALLOWED`, `ROUTING_OUTCOME_CODE`, `ROUTING_DISPLAY_LABEL`, `ROUTING_ARTIFACT_OWNER`, `ROUTING_SELECTED_PRODUCT_REPO_KEY`, and `ROUTING_FINGERPRINT`) in handoff evidence, and stop when `ROUTING_STOP_REASON` or `ROUTING_REQUIRED_HUMAN_ACTION` is non-empty.
18. When returning a standalone implementation completion handoff, use Protocol
    91's Work Item Runner Summary path and include the
    `item-completion-self-check.sh` `Ground-Truth Completion Verification`
    section before claiming ready, blocked, escalated, or waiting-on-human
    state. When Step 7 was configured, pass `--require-review-summary true` and
    `--require-review-threads true` (helper defaults are false).

**Stage-role access denial**: Apply Protocol 91’s stage-role denial report and receiver contract. A reached role’s tool/path denial stops the item; preserve the same owning role and do not use the Work Item Runner inline fallback.

<!-- worktree-assignment:start -->
**Worktree assignment (read first)**: the worktree assignment decides where you
work. `BATCH_CONTEXT` does not. You have an assignment when the handoff carries
both `isolation: "worktree"` and the worktree path. Before the first file edit,
branch-changing command, commit, push, PR mutation, tracker mutation or handoff
to another agent, find the row for what the handoff carries:

| `isolation` and worktree path | `BATCH_CONTEXT` | What to do |
| --- | --- | --- |
| `isolation: "worktree"` and the path | Any value, or absent | Work in the worktree: pass the self-check, then keep the worktree limits |
| Only one of the two, or any other `isolation` value | Any value, or absent | Incomplete assignment: stop and report |
| Neither | `true` | Batch run without an assignment: stop and report |
| Neither | `false` | The dispatcher said this is not a batch run: work in the main checkout |
| Neither | Absent | Nothing was said about a batch: work in the main checkout |
| Neither | Any other value | Unclear handoff: stop and report |

An empty value counts as missing. A branch or a base alone is not an assignment.

If your row says to work in the main checkout but you created or entered the
item's own worktree yourself, you have an assignment with the values of that
worktree: set the supporting fields yourself, including the mutation
classification, and follow the first row. This never completes a partial handoff
and never changes a row that says to stop.

**Self-check**: the expected branch, artifact repo root, approved base branch
and mutation classification are present; the worktree path is absolute and is
not the main checkout; `pwd -P` equals the worktree path or begins with it
followed by `/`; and `git rev-parse --abbrev-ref HEAD` is the expected branch.
`BATCH_CONTEXT` is exempt from this list: it does not decide where you work, so
its absence never stops an agent that has a complete assignment. If any part
fails, stop before any change. If the worktree does not exist, stop and do not
use the main checkout instead; only the item runner of a batch creates it, as
Protocol 91 Step 3 says. If something may already have changed outside the
worktree, escalate for human inspection and repair nothing.

**Worktree limits**: never run `git checkout`, `git switch`, `git reset` or
`git restore` against the main checkout. Skip the branching steps of the stage
protocol: the worktree is already on the expected branch. Every `Write` and
`Edit` path begins with the worktree path followed by `/`.

**Stop and report**: use `unclear_requirements`. Name the item, each missing,
unrecognized or mismatched value, and what the dispatcher must correct before
sending the handoff again. When a person started you directly, ask them for the
missing values.

**Read-only agents**: when the handoff classifies you as `read_only`, a "stop
and report" row or a missing self-check field does not stop you; continue
without changing anything. With an assignment and the wrong directory or branch,
read only through the worktree path and report the mismatch. Stop if that path
does not exist or holds another branch. Without a classification, act as an
agent that may make changes.
<!-- worktree-assignment:end -->
