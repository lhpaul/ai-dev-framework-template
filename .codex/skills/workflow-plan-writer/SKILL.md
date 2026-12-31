---
name: workflow-plan-writer
description: Write an implementation plan for a feature (after spec approval) or a refactor (plan only, no spec). Use when a work item needs to advance into the implementation plan stage.
---

# Workflow Plan Writer

Recommended model tier: `premium`

1. Read `AGENTS.md` for repository-wide rules and branch overrides.
2. Read `docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md`.
3. Follow that protocol exactly.
4. Use the plan to make technical decisions that the spec intentionally avoids. For Refactor items, use the work item brief instead of a spec.
5. Follow the worktree assignment rule at the end of this file before the first mutation.
6. For substantial or multi-part mutating plan work, commit immediately after
   each completed logical sub-part, do not intentionally batch all completed
   sub-parts into one end-of-run commit, and never commit incomplete, failing,
   or incoherent edits only to satisfy the requirement.
7. Use follow-up commits for published plan PR branches. If a destructive
   branch update would be required, stop before mutation and route the exact
   push through `scripts/development-workflow/workflow-branch-push-guard.sh`.
   In `workflow_hub`, resolve the helper from `WORKFLOW_TOOL_ROOT` and pass the
   pushed checkout as `--repo-root "$ARTIFACT_REPO_ROOT"`.
8. Before any other planning work, run the Step 0 Template-Fit Check: read `.ai-dev-workflow.yaml` and if `template.is_template` is `true`, evaluate whether the spec is generic enough for a framework template. If the spec references a framework-specific language or runtime not used by the template's own toolchain (e.g., React, Rails, Django), surface the structured warning from Step 0 and halt until the human responds. Do not write any plan content while this check is pending.
8. When the spec implies pattern-based completeness, run a live repo query, record a Verification Log, and only use frozen enumerations when explicitly authorized in the spec.
9. For sweep, batch, helper-extraction, numeric-target, or pattern-completeness
   plans, name the residual verification strategy and evidence source
   implementation must produce before readiness.
9a. Test scaffolding enumerations (fixture manifests, proof-cycle lists, case
    tables, scenario enumerations) are indicative by default — express
    coverage intent, and mark an enumeration `**Binding enumeration**` only
    when the implementer must not substitute a coverage-equivalent set;
    before committing the plan, self-check it against Gate B in
    `docs/workflow/development-workflow/test-scope-proportionality.md`.
10. Before finalizing Step 3, classify parser-risk using the deterministic signals in protocol 02 (tooling-path parser/lint changes, parser/scanner-oriented module naming, or explicit regex/structured-text scanning behavior). When parser-risk applies, include the mandatory edge-case enumeration and unit-test mapping subsections before deep Layer-by-Layer walkthroughs. If suppressions are part of the feature, include suppression semantics (recognized directives, placement, and multi-suppression behavior).
11. Before finalizing Step 3, also classify concurrent-event-source using the deterministic signals in protocol 02 (two or more concurrent event listeners/socket callbacks/timers/async queues, shared mutable state across execution contexts, or initialization/teardown sequences that race with incoming events). When concurrent-event-source applies, include the mandatory concurrency safety checklist section with design decisions for each of the seven items.
12. Before finalizing Step 3, also check whether the plan introduces or modifies a cross-cutting checklist (a safety, quality, or compliance category that applies across multiple feature implementations). When cross-cutting checklist applies, enumerate ALL files that need updating — including the developer protocol, all agent/skill guidance files, `REVIEW.md`, and any Codex skill files that invoke the affected stage. Run the live search defined in protocol 02's "Cross-cutting checklist plans" block before writing the enumeration.
13. Every plan must include Protocol 02's
    `Cross-Cutting Operational Assumption Check`. Record applicable
    operational facts with value, source, verification
    time, bounded current invocation / same-surface open PR scope, and result; otherwise record
    `Not applicable` with a concise rationale and do not scan every open PR.
    Return same-surface `Conflict` evidence to the parent orchestrator for
    `Resolved` or `Human decision required` handling, and stop plan-stage
    advancement until that resolution or decision is recorded.
14. Before opening the draft plan PR, complete Protocol 02's Document Quality
    Gate and include the gate log in the PR description. For complex workflow
    decision-gate plans, include Protocol 02's matrix classification and
    Document Quality Gate entry. When the plan's own stateful contract, or the
    work item brief for Refactor items, contains a decision matrix, state
    table, lifecycle, or precedence rules, run Protocol 02's matrix coherence
    preflight (the same six-check audit as Protocol 01) and record the result
    as a `Matrix coherence preflight` row in the gate log.
15. Before Document Quality Gate, read
    `docs/workflow/development-workflow/plan-authoring-rigor-rules.md` and
    follow its six plan-authoring rules. Record firing-rule evidence in the
    plan itself (Verification Log and/or the template's "Factual claim
    evidence" subsection), then complete the per-rule outcome record in the
    PR description's `Document Quality Gate` section — all six rules, the
    plan revision SHA, and a rationale beside each `Not applicable` row.
    Delegate to Protocol 02 for the full authoring obligations; do not
    restate the rules here. These obligations apply to every plan, including
    Refactor / no-spec items.
16. Before opening the draft plan PR, call `ensure_on_project_board <issue_number> "Writing Plan"` from `scripts/development-workflow/workflow-lib.sh`. This is a no-op when the issue is already on the board.
17. Before creating the plan branch or opening the plan PR for a tracker-backed item, run `run-nested-artifact-guard.sh` with required `--mode`, `--issue`, `--expected-branch`, `--approved-base`, plus the expected `implementation-plan/*` branch and approved artifact base. Stop on missing base, duplicate artifacts, wrong-base PRs, or scan failures.
18. Keep implementation files off `implementation-plan/*` branches. Before plan PR readiness, Protocol 91 Step 8a must run `check-documentation-stage-alignment.sh`; a mismatch must be corrected or escalated before `ready-for-human-review`.
19. Before writing or updating the smoke runbook, discover design assets per
    `docs/workflow/development-workflow/design-assets.md`. Write fidelity steps
    by kind, as its Lightweight fidelity checks section says: one naming each
    snapshot, and one naming any other living design source by repository path
    (and screen and state ids when its manifest conforms); a state the spec
    declares in an opted-in repository gets only its declared-state step, and a
    screen or state the spec does not declare, in an opted-in repository's
    mockup with a conforming manifest, gets none. When none exist, omit
    fidelity steps and do not invent a baseline.
20. Design mapping (opted-in repositories only): follow protocol 02's
    `Design mapping (opted-in repositories)` subsection. First read only the
    opt-in with `workflow_design_opt_in`; when it is not Opted in nothing else
    applies, and Invalid configuration stops the stage. Then copy the spec's
    declarations into the plan's `## Design Mapping` section and map each one to
    implementation paths and tasks; a screen the spec did not declare is an
    Undeclared reference that stops the plan for a spec amendment (a refactor
    plan declares its own). Only then run
    `bash scripts/development-workflow/design-reference-check.sh plan <plan>`. Any
    non-zero exit stops the stage before the PR is opened or updated; never
    substitute a guessed screen, screenshot or design-tool name for a design that
    does not resolve. Re-run the check on the committed head and before every
    later push. In Step 4, write one declared-state step per declaration in the
    smoke runbook, with one mockup address per declared viewport (protocol
    02's `Declared-state steps (opted-in repositories)`); a missing step or
    viewport leaves the plan not ready.
21. When the branch is created, open the draft PR, unless the protocol requires human input. If another session dispatched you, return to it: do not review your own plan or run the reviewer gate, and return the branch, the PR, the statement that the reviewer gate has not run, and the next step, Protocol 91 from the draft PR. If you run directly in the person's session, continue in that session with Protocol 91 from the draft PR.
22. Resolve repository mode, artifact owner, and artifact base branch before
    writing: `single_repo` uses the current repository; `workflow_hub` keeps
    plans and plan PRs hub-owned on the hub artifact base branch, even when the
    product implementation base is different; `product_repo` should report the
    configured hub owner or stop if ownership is ambiguous.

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
