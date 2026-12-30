---
name: workflow-reviewer-loop
description: Run the automated reviewer loop (and CI loop) for a PR. Use when the user wants to run the reviewer loop on a specific PR or the current branch's PR until it is ready for human review or escalated.
---

# Workflow Reviewer Loop

Recommended model tier: `economy`

1. Read `AGENTS.md` for repository-wide rules.
2. Read `docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md`.
3. Determine the target PR from the user's request (PR number, current branch, or all open workflow PRs if specified).
4. Run Step 7 (automated review), Step 7b (regression label for implementation PRs), and Step 8 (CI) using the scripts in `scripts/development-workflow/`. Run Step 7 to completion before Step 7b and Step 8. Run `pr-review-loop.sh` and `pr-ci-loop.sh` in the foreground — see `91-orchestrate-work-protocol.md` Step 7/Step 8 for the mandatory "run in the foreground, never background-and-yield" rule; it applies here exactly as written there.
5. Dispatch the appropriate fixer agent when the loop returns `needs_fixes`; apply labels per `92-pr-readiness-signal-protocol.md` when clean or when escalating. For `spec/*` and `implementation-plan/*` PRs, route through Protocol 91 Step 8a so `check-documentation-stage-alignment.sh` runs before `ready-for-human-review`.
6. When you work in a worktree, in a batch or not, give every agent you dispatch `isolation: "worktree"`, the resolved absolute worktree path, the expected branch and the mutation classification. Give the artifact repo root and the approved base branch too to every agent that may make changes, fixers included. Pass `BATCH_CONTEXT=true` only when this run is part of a batch; never set it to turn on the worktree limits. Include this instruction: "Your worktree `<worktree-path>` is already on branch `<branch>`. Do NOT run `git checkout develop`, `git checkout -b`, `git switch`, `git reset`, or `git restore` from the main repo root. Confirm `pwd -P` equals `<worktree-path>` or begins with `<worktree-path>/` before any git state-changing command."
6a. On implementation PRs, every fixer push (and any inline fix this loop pushes) is followed by the pusher's own `## Model Used` entry via `scripts/development-workflow/model-used-section.py add --pr`; include that instruction in each fixer handoff (values per `docs/workflow/development-workflow/model-used-section.md`).
7. Track all blocking findings across cycles in an issue ledger. After each fixer push, post a fix commit comment listing resolved issues. When the loop terminates, post a final summary table on the PR using `gh pr comment`. Run `scripts/development-workflow/pr-ownership-guard.sh --pr <pr_number> --expected-branch <branch_name>` before each such comment and stop on a non-zero exit (issue #1444).
7a. When a review-thread reply cites a workflow specification line as
   support, attach the conformance declaration (`Conforms` / `Departs` /
   `Not yet implemented`, or a plain undetermined statement) required by
   `docs/workflow/development-workflow/architecture-decision-escalation.md`.
   Where a finding would lead to a full `architecture_decision` escalation,
   point to Protocol 91 and that canonical page rather than a lighter
   requirement.
8. Keep repository routing thin: in `workflow_hub`, pass selected product repository context through to shared reviewer and CI scripts for product implementation PRs; hub-owned spec, plan, and workflow PRs continue to target the hub.
9. For `spec/*` and `implementation-plan/*` PRs, apply Protocol 93's matrix coherence re-audit rule: when two consecutive cycles' blocking findings implicate the same stateful contract (decision matrix, state table, lifecycle, precedence rules, or — for Refactor items — the work item brief), re-run the six-check audit before the next fix push and record the result in the fix commit comment's `Matrix coherence re-audit:` line. Stuck-loop escalation rules always evaluate first and win; the re-audit never extends a cycle cap.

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
