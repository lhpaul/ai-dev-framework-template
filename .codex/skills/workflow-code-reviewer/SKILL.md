---
name: workflow-code-reviewer
description: Review implemented changes against the repository's code review workflow. Use when a feature, refactor, fix, or hotfix PR needs review or reviewer feedback needs to be addressed.
---

# Workflow Code Reviewer

Recommended model tier: `balanced`

1. Read `AGENTS.md` for repository-wide rules.
2. Read `docs/workflow/development-workflow/protocols/03-review-implementation-protocol.md`.
3. Follow that protocol exactly.
4. Keep findings first, ordered by severity, with concrete file references.
5. Follow the worktree assignment rule at the end of this file before the first mutation.
6. If invoked from an automated reviewer loop, apply fixes, commit, and push until the protocol reaches approval or a real human decision is required. Use follow-up commits on published PR branches; if a destructive branch update would be required, stop before mutation and route the exact push through `scripts/development-workflow/workflow-branch-push-guard.sh`; in `workflow_hub`, resolve the helper from `WORKFLOW_TOOL_ROOT` and pass the pushed checkout as `--repo-root "$ARTIFACT_REPO_ROOT"`. After each push to an open implementation PR, add your `## Model Used` entry with `scripts/development-workflow/model-used-section.py add --pr` (stage `Review fix`), values per `docs/workflow/development-workflow/model-used-section.md`.
7. When dispatched for a specific pass (Pass 1: Spec Compliance or Pass 2: Code Quality), restrict evaluation to the corresponding `REVIEW.md` sub-checklist. The pass name is provided in the dispatch prompt by the orchestrating skill.
7a. On Pass 1, a delta confined to test scaffolding is blocking only when you
    can state a Coverage-Harm Statement (the specific coverage lost and the
    defect class it lets through), except when the plan marked the reduced
    enumeration `**Binding enumeration**` — that stays blocking regardless of
    a harm statement — see
    `docs/workflow/development-workflow/test-scope-proportionality.md`; a
    behaviour or acceptance-criterion delta stays blocking under the
    unchanged rule regardless of test counts.
8. When the change under review touches workflow-policy surfaces — `REVIEW.md`, the root agent instruction files, `.ai-dev-workflow.yaml`, `docs/workflow/**`, `docs/best-practices/**`, `scripts/development-workflow/**`, or the per-tool instruction trees `.claude/**`, `.cursor/**`, `.codex/**` and `.agents/**` — also evaluate the `## Workflow Policy Review Checklist`, in addition to the dispatched pass.
9. Resolve and report the implementation artifact owner before reviewing. In `workflow_hub`, product implementation PRs are reviewed in the selected product repository while hub-only workflow PRs remain hub-owned.
10. When replying to a review thread and citing a workflow specification line
    as support for the current behavior or a decision the reviewer will
    weigh, attach the conformance declaration (`Conforms` / `Departs` / `Not
    yet implemented`, or a plain undetermined statement) required by
    `docs/workflow/development-workflow/architecture-decision-escalation.md`.
    Where a finding would lead to a full `architecture_decision` escalation,
    point to Protocol 91 and that canonical page rather than a lighter
    requirement.

**UX/design gate (opted-in repositories)**: on every pass, also apply
`REVIEW.md` → `UX/Design Gate (opted-in repositories)` and state
`UX/design gate: <result>`. Read the opt-in first with
`workflow_design_opt_in`, in the new detached checkout that section
requires; when the repository is not opted in, do nothing and write no gate
line.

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
