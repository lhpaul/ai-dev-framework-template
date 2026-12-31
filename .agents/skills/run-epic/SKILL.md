---
name: run-epic
description: "Compatibility/advanced alias: resolve a native GitHub epic into a bounded workflow execution scope, with optional delegated review and merge gates. For the recommended starting point, use /run-work <epic-target> instead. Use /run-epic when you need direct control over delegation flags (--delegate-review, --may-merge, --max-risk). For explicit item lists, use /run-items."
---

# Run Epic

## Merge-session admission and recovery

After ordinary review/CI/readiness and before any merge-operation audit, hold, bypass, merge or follow-up mutation, follow [Protocol 94 section 3.6](../../../docs/workflow/development-workflow/protocols/94-batch-merge-protocol.md#36-merge-session-admission-and-recovery). Freeze the entire selected ordered set in one authoritative owner-bound session; an unaffordable set admits no prefix. Supply the same `--merge-session` to mutating merge/cleanup helpers, and `--operation merge` to operation-owned audit calls. Direct authorized `gh pr merge` commands run through `workflow-merge-budget.py run-step` with their existing argv unchanged. Read-only risk classification remains separate; delegated merge requires the durable session plus all existing gates.

Deferred reports quota/reset, recorded PR states and pending follow-up without operation-owned remote writes; fresh selected PRs stay unmerged, while recovery deferral retains historical merged/uncertain facts. Waiting records a verified queue/auto-merge submission, stops subsequent selected merges and leaves merge-dependent follow-up pending. Interrupted retains completed/uncertain/pending work locally even if every API fails; stop further selected merges and use explicit verified recovery without duplicate submission or uncertain mutation replay. Completed requires all owned planned follow-up independently verified, including tracker and audit. Budget admission grants no risk, checkpoint, admin or deletion authority. Report the session recovery command together with the existing Ground-Truth Completion Verification before claiming a workflow terminal outcome.

This is the Codex command-style alias for Claude Code `/run-epic`.

> **Compatibility/advanced alias**: `/run-epic` bypasses the `/run-work`
> routing layer and invokes the bounded epic scope resolver directly with
> explicit delegation flags. If you are not sure which command to use, start
> with `/run-work <epic-number>` — when the target is epic-like, it prints the
> `/run-epic` command to run and changes nothing.

1. Read `AGENTS.md` for repository-wide rules.
2. Read `docs/workflow/development-workflow/protocols/95-run-epic-protocol.md`.
3. Run `./scripts/development-workflow/run-epic-scope-resolver.sh` with the
   `--epic <issue-number>` argument plus any invocation policy flags:
   `--delegate-review`, `--may-merge`, `--may-start-backlog <true|false>`,
   `--max-risk <low|medium|high>`, and `--base <branch>`.
   For explicit item lists, use `/run-items` instead of `--items`.
   In `workflow_hub` mode, treat the resolver's base as the product
   implementation base. Do not block because that branch is absent from the hub
   repository; validate it only after the owning product repository is selected.
4. Treat resolver output as the bounded scope contract. The resolver itself is
   read-only: do not update tracker status, create branches, open PRs, merge
   PRs, close issues, or delete branches from the resolver phase.
   The resolver also emits `continuation`; after every later rediscovery, obey
   that object before closeout: `continue` means advance the named
   `remainingItems`, `needs_resolution` means stop with the named
   `stopCondition` / `humanAction`, and `complete` is the only closeout-ready
   outcome.
5. When autonomy policy values are missing or ambiguous, run
   `./scripts/development-workflow/run-epic-policy-recommender.sh --scope <resolver-json> --original-command "<requested command>"`
   with any supplied policy flags, including `--no-delegate-review` or
   `--no-may-merge` for explicit negative selections. Present the recommended
   policy, checkpoint policy, risk rationale, base branch, scoped items, and
   copy-paste equivalent command before mutation. Continue in the same run when
   the human accepts the recommendation or supplies custom values. Exact fully
   specified invocations may skip the prompt but still record original,
   recommended, selected, and effective policy in later audit evidence.
6. When a later delegated run reaches a candidate PR merge decision, run
   `./scripts/development-workflow/run-epic-risk-classifier.sh --pr <pr-number>`
   with the invocation's `--max-risk` before merge. The classifier is also
   read-only and does not replace reviewer-loop, CI-loop, thread, merge-state,
   readiness-label, or repository merge-protocol checks.
7. After delegated review, fix, merge, block, or escalation decisions, use
   `./scripts/development-workflow/run-epic-audit-trail.sh` to create or update
   stable PR disposition and epic ledger comments, including checkpoint state:
   - `render-pr-disposition --input <file>`
   - `apply-pr-disposition --input <file> --pr <pr-number>`
   - `render-epic-ledger --input <file>`
   - `apply-epic-ledger --input <file> --epic <issue-number>`
   For merge-operation writes, supply `--operation merge`, the admitted
   `--merge-session`, and the frozen `--merge-step` through Protocol 94 section
   3.6. The bare apply examples serve pre-stage decisions.
8. Before any delegated merge, run
   `./scripts/development-workflow/run-epic-delegated-gate.sh` with current
   scope, reviewer, CI, risk, and audit evidence; pass `--policy <file>` when
   the resolver policy is captured separately. Merge only when the gate reports
   `merge_allowed`.
   If it reports `exceptional_bypass_authorized`, follow the canonical
   exceptional-bypass policy in
   `docs/workflow/development-workflow/guardrails-enforcement.md` Gate 5;
   delegated epic policy does not authorize `--admin`.
   After `merge_allowed`, follow Protocol 95 Step 11 through merge, merge
   verification, branch deletion/pruning, `post-merge-cleanup.sh`, live tracker
   verification, audit update, rediscovery, and the continuation result before
   treating that PR as complete.
   Treat merge authority explicitly: `merge_granted` makes readiness
   intermediate for in-scope child PRs; `merge_denied` stops at
   `ready_human_merge`; unexplained stalled-at-ready child PRs are
   `policy_inconsistent`; discovered unrelated PRs remain `out_of_scope`.
   When resuming an epic-scoped item after a human-checkpoint pause from a
   prior worktree-isolated run, run the Protocol 95/91 checkpoint-resume gate
   before any mutation with complete item, branch, worktree, main-root, and
   checkpoint-state context. Continue only on `RESULT=continue`; pending
   checkpoints and unclear isolation are stops. Isolation verification does not
   satisfy, waive, or clear checkpoint state, and a main-clone resume must not
   re-enter the worktree itself.
   For substantial or multi-part mutating child work, commit immediately after
   each completed logical sub-part, do not intentionally batch all completed
   sub-parts into one end-of-run commit, and never commit incomplete, failing,
   or incoherent edits only to satisfy the requirement.
   For sweep, batch, helper-extraction, numeric-target, or pattern-completeness
   sub-items, include residual gate status in item/epic summaries and do not
   treat blocked or escalated residuals as complete.
9. Before any child item creates a branch or opens a PR, run
   `run-nested-artifact-guard.sh --mode <pre-create|pre-pr> --issue <number>
   --expected-branch <branch> --approved-base <branch>
   --repo-root "$ARTIFACT_REPO_ROOT"`. Stop on missing base, duplicate
   artifacts, wrong-base PRs, or scan failures unless an explicit split is
   approved and recorded.
10. **Guardrails layer context**: The `--delegate-review`, `--may-merge`,
   `--may-start-backlog`, and `--max-risk` flags are the **invocation-override**
   layer (highest priority) of the three-layer guardrails precedence. The
   repository `guardrails` config in `.ai-dev-workflow.yaml` is the base layer.
   An invocation override may narrow or widen authority only within what the mode
   permits. This protocol shares **one policy path** with Protocols 90 and 91 —
   the same run-epic helpers and enforcement gates defined in
   `docs/workflow/development-workflow/guardrails-enforcement.md`.

---

## Cursor dispatch profile

In a Cursor environment only, declare the dispatch profile in force before any
mutating action — `cursor-native-handoff`, `cursor-parent-orchestrated`, or
`cursor-inline-fallback` — naming the Epic Runner (epic layer) as the
accountable orchestration role, with a posture valid for the current checkpoint. Other runners are unaffected by
this requirement.

Evaluation order, unconfirmed-handoff outcomes, accountability postures, the
named stop conditions and their human unblocking actions, and the
invalid-declaration boundaries are defined once, normatively, in
`docs/workflow/development-workflow/integrations/cursor-dispatch-profiles.md`.
Follow that document; this surface deliberately does not restate it.

**Stage-role access denial**: Apply Protocol 91’s stage-role denial report and receiver contract. A reached role’s tool/path denial stops the item; preserve the same owning role and do not use the Work Item Runner inline fallback.
