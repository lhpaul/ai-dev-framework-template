# Protocol: Run One Workflow Item

## Merge-session admission and recovery

After ordinary review/CI/readiness and before any merge-operation audit, hold, bypass, merge or follow-up mutation, follow [Protocol 94 section 3.6](94-batch-merge-protocol.md#36-merge-session-admission-and-recovery). Freeze the entire selected ordered set in one authoritative owner-bound session; an unaffordable set admits no prefix. Supply the same `--merge-session` to mutating merge/cleanup helpers, and `--operation merge` to operation-owned audit calls. Direct authorized `gh pr merge` commands run through `workflow-merge-budget.py run-step` with their existing argv unchanged. Read-only risk classification remains separate; delegated merge requires the durable session plus all existing gates.

Deferred reports quota/reset, recorded PR states and pending follow-up without operation-owned remote writes; fresh selected PRs stay unmerged, while recovery deferral retains historical merged/uncertain facts. Waiting records a verified queue/auto-merge submission, stops subsequent selected merges and leaves merge-dependent follow-up pending. Interrupted retains completed/uncertain/pending work locally even if every API fails; stop further selected merges and use explicit verified recovery without duplicate submission or uncertain mutation replay. Completed requires all owned planned follow-up independently verified, including tracker and audit. Budget admission grants no risk, checkpoint, admin or deletion authority. Report the session recovery command together with the existing Ground-Truth Completion Verification before claiming a workflow terminal outcome.

**Agent role**: Work Item Runner (`item-orchestrator`)
**Purpose**: Advance one workflow item, execute the next deterministic action, and keep that item moving until it reaches a real terminal condition

This is a **supporting protocol**. The Work Item Runner does not own a workflow stage, but it coordinates the stage-specific protocols for one development item at a time.

The portfolio-wide launcher is defined separately in `90-batch-orchestrate-work-protocol.md` as the **Portfolio Orchestrator** (`orchestrator`).

This protocol may be entered in either of two ways:

- A human invokes the Work Item Runner directly for one specific work item, branch, development folder, or PR
- The Portfolio Orchestrator dispatches the Work Item Runner after scanning the broader portfolio

---

## Routing From /run-work

`/run-work` with a **single** non-epic target is **not** portfolio scope. The
routing classifier (`run-work-router.sh`, Protocol 96) returns `redirect_item`
with `REDIRECT_COMMAND=/run-item <target>` and performs no mutation. Re-invoke
`/run-item` instead of continuing in Protocol 91 under `/run-work`.

Epic-like single targets return `redirect_epic` with guidance to `/run-epic`.

`/run-item-work` invoked directly (without `/run-work`) is a **deprecated
compatibility alias** for `/run-item` with identical behavior.

See `docs/workflow/development-workflow/protocols/96-run-work-routing-protocol.md`
for the full routing specification.

---

## Cursor dispatch profile (execution arrangement)

Before dispatch (Step 3) or any mutation, establish the execution arrangement
per `integrations/cursor-dispatch-profiles.md`. When the item layer is
absorbed by the invoking context under `cursor-parent-orchestrated`, this
protocol is followed by that context, unchanged, with stage delegation as
the only handoff — this sentence applies only when a Cursor dispatch profile
is declared.

This protocol runs only in a Cursor environment; other runners are unchanged by this requirement -- Claude Code and Codex behavior is unaffected. Before any mutating action, declare which dispatch profile is in force per `docs/workflow/development-workflow/integrations/cursor-dispatch-profiles.md` (the canonical, normative source): `cursor-native-handoff`, `cursor-parent-orchestrated`, or `cursor-inline-fallback`, naming the Work Item Runner (item layer) as the accountable orchestration role.

Evaluation order: initial handoff -- whether the current context can hand orchestration to the Work Item Runner at all -- is evaluated first; onward-handoff capability -- whether the Work Item Runner can hand stage work onward -- is evaluated only once initial handoff is confirmed. A profile decision never evaluates onward-handoff capability before initial handoff is confirmed.

Unconfirmed-handoff outcomes: once initial handoff is confirmed available, onward-handoff capability that cannot be confirmed is treated as unavailable, and the run declares `cursor-parent-orchestrated` as the conservative default until confirmed. Separately, initial handoff availability that itself cannot be confirmed is treated the same as no handoff of any kind: the run declares `cursor-inline-fallback` and stays read-only for the remainder of the run. A later confirmation never upgrades a run in place; the next run declares afresh.

Accountability postures: a declaration states exactly one of personally accountable (absorbed), handed off intact, or observing for the Work Item Runner role. Observing is valid only at a read-only checkpoint; a mutating action always declares absorbed or handed off. The required posture follows the run's current checkpoint, never its earlier mutation history; a mismatch in either direction is a missing declaration.

Under `cursor-parent-orchestrated`: the current context absorbs the item layer itself (this protocol's full contract), dispatches no Work Item Runner, and delegates every stage of product work (spec, plan, implement, review) to its stage role with full handoff metadata -- never inline.

Named stop conditions (exact strings): `dispatch_profile_declaration_missing`, `dispatch_handoff_unavailable`, and the reused `missing_required_secret_or_permission`.

- `dispatch_profile_declaration_missing` -- affected work item: the branch, pull request, or development-folder path this invocation targets. Human unblocking action: the stopped run is not resumed or corrected in place; start a fresh invocation supplying a valid profile, a named accountable role, a posture valid for the checkpoint, and, when rejected for a fact mismatch, the profile the known facts assign.
- `dispatch_handoff_unavailable` -- affected work item: the branch, pull request, or development-folder path the mutating action would have applied to. Human unblocking action: move to an environment where initial handoff is confirmed available and re-run, or explicitly accept the read-only result; for the parent-orchestrated stage-handoff-unavailable cause, first confirm the specific stage role the action needed is reachable in the target environment.
- `missing_required_secret_or_permission` (reused) -- when a reachable stage role reports a specific delegated action refused for a missing credential, GitHub permission, or access token: grant the identified credential or permission and re-run the same delegated action, or, for a structural restriction, reassign to the same stage role in a different context or explicitly accept the action does not proceed; the absorbing context never performs the action inline. This path never extends to a harness tool or local file-path permission denial.

A reachable stage role reporting a harness tool or local-path denial stops the item as `stage_role_tool_or_path_denied` under Protocol 91's stage-role contract. `SUBAGENT_PERMISSION_DENIAL` applies only at the separate Work Item Runner-to-Portfolio boundary; do not use its inline fallback for a stage-role denial.

Invalid-declaration boundaries: an invalid profile value, an invalid accountable role (none named, including empty), an invalid posture for the checkpoint, and a coarse-fact mismatch in either direction (more permissive or less permissive than the assigned outcome) are each a missing declaration. The coarse check governs the initial declaration and coarse-fact re-declarations only; it does not govern the mid-run recovery transitions (stage-handoff loss, native-handoff mid-run failure), which remain valid re-declarations.

---

## DSH child model routing

For a DSH driving session, resolve the canonical target role before every fresh
stage or review child. Role names/default tiers follow Agent Assignments in
[`agent-model-config.md`](../agent-model-config.md); runner-specific aliases are
not inferred. The optional project policy is `models.dsh` in the shared workflow
YAML, deep-merged with the selected local override. Follow the schema,
precedence, operator setup and headless boundary in
[DSH routing guidance](../integrations/dsh.md#project-role-and-tier-routing).

Activation requires the exact `# adf-models-dsh: v1` first physical line and
`# adf-models-dsh: end` close in each contributing file. Bare policy without
that opener remains inactive legacy data. Inside, use the documented strict
subset: two-space block mappings, known keys, one-line quoted/bare strings and
`{}` only. Lists with or without indentation, nonempty flow collections,
multiline values, tags/directives, duplicates and wrong types fail closed.
`validate`, `model-route` and `model-routes` share the same policy reading path
and first CODE/FILE/FIELD/MESSAGE error, exit 2 and empty stdout. The legacy tail
and unactivated shared files retain dependency-free field reading. Selected
private bytes are first syntax-validated by the dependency-free strict framework
subset parser, as described in the selected-source contract below.
See the [format and activation guide](../integrations/dsh.md#explicit-activation-and-strict-format).

YAML anchors, aliases and merge keys are unsupported in `models.dsh`. Use
explicit block mappings: reject these features with a clear structured
`invalid_yaml` error before dispatch. The activated strict parser rejects these operators; it never expands YAML
references or merges into a route. Quoted
scalar ids containing `&`, `*` or `<<` remain ordinary text.

<!-- workflow-shell-contract: bash-zsh -->
```bash
python3 scripts/development-workflow/workflow-config-resolver.py model-route \
  --runner dsh --role developer --repo-root "$PWD" --json
```

**Resolve, pass, and record**: parse the resolver's JSON without eval. For
SOURCE inherited, omit provider/model/reasoning_effort. For a valid configured
route, verify the installed backend's selection capability and this session's
captured exact provider/model allowlist; pass provider/model together, and
reasoning_effort only when configured. Record role, tier, requested route,
SOURCE/SOURCE_FILE and actual route plus parent/child ids in the Work Item Runner
Summary and review evidence. Re-resolve for each fresh dispatch; old evidence
cannot establish a later child route. Also put the actual route in the child's
handoff — provider and model, plus `reasoning_effort` when one was passed, or
`inherited` for an inherited dispatch — so the child records its Model Used
entry as Reported by runner (see
[`model-used-section.md`](../model-used-section.md)).

| Gate inputs | Allowed outcome | Required next action |
| --- | --- | --- |
| Invalid query or project policy | Configuration error | Show structured CODE/FILE/FIELD/MESSAGE; correct before dispatch |
| Valid resolution, SOURCE inherited | Inherited dispatch | Omit route fields; record inheritance |
| Configured route, selection enabled, exact pair permitted | Configured dispatch | Pass the resolved fields; record actual route and source |
| Configured route, selection disabled | Visible inherited fallback | Report selection-disabled; omit all route fields; retain requested-source record |
| Configured route, exact pair denied | Visible inherited fallback | Report allowlist-denied; omit all route fields; retain requested-source record |
| Capability/policy unknown | Existing runner clarification/failure path | Report specific evidence to parent; do not invent permission from catalog membership |
| Child/provider fails after dispatch | Existing stage/review failure | Preserve route evidence and use existing fix/escalation path |

The host's selection policy is captured at fresh top-level session composition,
inherited by children and frozen. Later host-setting changes require a new
session; a restored session without a recorded policy remains disabled.
Model-catalog absence is advisory and does not prove exact-pair denial. Invalid
policy or post-dispatch failure never becomes successful inherited fallback.
Project routing does not choose a headless default or change fork routing, the
shared draft-review runner, reviewer gates, permissions, or merge-risk authority.

Mirrors: DSH integration guidance, model-policy runner notes, commented shared/
local examples and the [DSH smoke runbook](../../../testing/workflow/dsh-model-routing.smoke-test.md).
Examples in those surfaces cover no policy, distinct tier routes, private role
override, selection-disabled and allowlist-denied outcomes.

---

## Execution Discipline: A Paused Turn Does Not Resume

Read this before running any long step.

**Ending a turn ends this agent. Nothing external wakes it back up.** If the
Work Item Runner starts a long-running step in the background and then ends
its turn to "wait for the completion notification," it parks permanently —
not blocked, not escalated, not dead, just structurally unable to ever observe
its own process finishing. This has happened in production runs: a runner
backgrounded a step, wrote a calm and accurate progress note ("I'll pause here
and wait for the background task notification before continuing"), and ended
its turn. No notification ever reached it, because backgrounded-process
notifications go to whatever *dispatched* the runner (a parent orchestrator or
a human), never back to the runner itself. The item was recovered only because
a supervising parent happened to notice the report named no terminal state.

This is the single most dangerous failure mode for unattended runs, because it
does not look like a failure — the report is plausible, well-written, and (at
the moment it was written) accurate. Nothing distinguishes it from a runner
that is about to continue.

**The rule, for every long-running step this protocol asks the runner to
execute — not only `pr-review-loop.sh` and `pr-ci-loop.sh` (Step 7 / Step 8
restate this rule for those two specifically):**

- Run the step in the foreground and wait for it to finish, in the same turn, or
- If the step must be backgrounded, poll it yourself in the same turn until it
  returns. Capture `pgrep`'s exit code **inside** the loop — do not rely on `$?`
  after `while pgrep ...; do ...; done` (bash sets that to the last body
  command, typically `sleep`, or to `0` if the body never ran — never to
  `pgrep`'s exit status). Use a pattern like:

  <!-- workflow-shell-contract: bash-zsh -->
  ```bash
  while true; do
    if pgrep -f "[p]r-review-loop.sh 1550" >/dev/null; then
      pgrep_rc=0
    else
      pgrep_rc=$?
    fi
    case $pgrep_rc in
      0) sleep 20 ;;
      1) break ;;  # no match — step ended
      *) break ;;  # 2/3/127 = polling failure
    esac
  done
  # Inspect $pgrep_rc (not $? after the while): 1 = done, proceed to PR state;
  # 2 invalid pattern / 3 fatal / 127 not found = polling failure, not done.
  # Use pgrep_rc, not status — zsh treats status as a read-only special parameter.
  ```

  Make the `pgrep -f` pattern specific enough that it cannot match an unrelated
  process — include the PR number or another identifying argument, and avoid
  matching the polling shell itself (e.g. `pgrep -f "[p]r-review-loop.sh 1550"`,
  not a bare `pgrep -f "pr-review-loop.sh 1550"` whose command line contains the
  same literal and can look eternally alive). A captured `$!` PID plus
  `wait "$pid"` is not available here the way it would be inside a single
  continuous shell script: this runner's tool calls are separate shell
  invocations with no persisted variable state between them, so a PID captured
  when the step is launched is gone by the time a later call checks on it.
  Pattern-matching the running process is the correct mechanism for this
  multi-invocation model, not a workaround for it — keep the pattern specific
  instead of switching to PID capture. Before concluding the step is done,
  inspect the captured `$pgrep_rc`: `1` means no process matched — the step has
  genuinely ended, proceed to read the actual outcome from PR state. Any other
  nonzero status (`2` invalid pattern syntax, `3` fatal error, `127` command
  not found) is a polling failure, not evidence of completion — do not treat it
  as done; report it and check PR state directly instead.
- **Never end a turn while something this runner started is still in flight.**
  A step that takes several minutes (or, for `pr-review-loop.sh`, up to the
  configured `--max-wait`) is expected to take that long — stay with it. Ending
  the turn is not a way to make the wait "free"; it is a way to lose the run.

**Never re-invoke `pr-review-loop.sh` for a PR whose loop is already running.**
The script takes a single-instance lock keyed by target repository and PR
number; a second concurrent invocation exits `75` with
`REASON=lock_contention` and gives no review information at all — it will not
tell the runner anything about the PR's actual state. If re-entering this item
after a backgrounded or interrupted `pr-review-loop.sh` run, do not start a new
one. Instead, poll for the prior process to finish (or confirm it is genuinely
gone), then read the outcome directly from PR state — `gh pr view`, the
"Automated Reviewer Loop Summary" comment, and the GraphQL review-thread query
— rather than launching a duplicate run. Use
`pr-review-loop.sh unlock <pr-number>` only after confirming the recorded lock
PID is no longer alive; it is a stale-lock recovery command, not a way to force
a second run alongside a live one. Pass `unlock` the same
`--repo`/`--product-repo`/`--repo-root` options the blocked run used, or it
resolves a different lock than the one reported — the contention message prints
the exact recovery command, and `LOCK_REPO_KEY` names the repository the lock
belongs to.

---

## Step 0: Load Effective Guardrails

Before any artifact-mutating action (before creating branches, opening PRs,
updating tracker status, or dispatching stage agents), the Work Item Runner
resolves and reports the **effective guardrails** for this run.

See `docs/workflow/development-workflow/guardrails-enforcement.md` for the
complete resolution rules, the config-field → run-epic-policy mapping table, the
named stop conditions, and the audit-evidence rules. This section summarizes the
in-protocol obligations only.

### Resolution

Resolve the effective guardrails by layering three sources (lowest to highest
priority):

1. Repository configuration — the `guardrails` block in `.ai-dev-workflow.yaml`.
2. Session overrides — values set earlier in the same conversation.
3. Invocation overrides — flags supplied with the current invocation (e.g.,
   `--delegate-review`, `--may-merge`, `--max-risk`).

When no `guardrails` section is present, apply the conservative defaults: mode
`manual`, no delegated merge, backlog starts confirmation-gated. See section 7
of `guardrails-enforcement.md`.

If the `guardrails` block is present but unreadable or internally contradictory,
stop immediately with the `guardrails_config_unreadable` stop condition before
any mutation. See section 6 of `guardrails-enforcement.md`.

### Report in the Work Item Runner Summary

Before taking any artifact-mutating action, state the following in the run
summary (including in dispatched-subagent handoffs when the Portfolio
Orchestrator resolves guardrails at the portfolio level and passes them down):

- Effective autonomy mode.
- Per-stage open/merge permissions (`may_open_pr`, `may_merge_pr`).
- Per-stage maximum merge risk (`max_merge_risk`).
- Backlog-start policy (`backlog_start.allow_without_confirmation`).
- Configured stop conditions.
- Audit requirements.
- Which values were changed by an invocation or session override (if any).

Before producing any terminal Work Item Runner Summary — ready, done, blocked,
escalated, waiting on human review, waiting on merge, or post-merge cleanup
complete — run the completion self-check and paste its
`## Ground-Truth Completion Verification` section into the summary:

<!-- workflow-shell-contract: bash -->
```bash
bash ./scripts/development-workflow/item-completion-self-check.sh \
  --issue <issue-number> \
  --branch <workflow-branch> \
  --stage <spec|plan|implementation|cleanup> \
  --worktree-path <path-used-for-this-item> \
  [--pr <pr-number>] \
  [--expected-base <base-branch>] \
  [--expected-label ready-for-human-review] \
  [--expected-label ready-for-regression] \
  [--forbid-label needs-fixes] \
  [--require-review-summary true] \
  [--require-review-threads true] \
  [--expected-tracker-status "<status>"] \
  [--followup <issue|LINEAR-ID>=<fixed|deferred>]... \
  [--followup-observed-state <LINEAR-ID>=<status>]...
```

**Follow-up issue disposition (issue #1331).** Before the merge step and in every
terminal summary, enumerate every follow-up issue filed during this item's run
and classify each exactly once, passing one `--followup <issue>=<class>` per
issue:

- `fixed` — **Fixed in this PR**: the fix is present in the PR diff. Only these
  issues are eligible to close on merge (via a closing keyword in the PR body
  that this PR actually earns).
- `deferred` — **Deferred to future PR**: filed as future work. It must remain
  open; merging this PR does not close it, and no closing keyword for it may
  appear in the PR body, the commit messages, or any close/cleanup step.

Never infer the class from the issue being a follow-up, from the epic it
belongs to, or from the runner's completion plan. Classify from the PR diff. The
merge step and `post-merge-cleanup` close only `fixed` issues: the runner must
not name a `deferred` issue in any closing keyword, and must not run an explicit
close for it. The helper detects violations rather than preventing them. It reads
each `deferred` GitHub issue live (a Linear identifier's state is not readable
through GitHub, so the runner passes the status it read through the Linear MCP as
`--followup-observed-state <TEAM>-<N>=<status>`; see the Linear rows below) and
reports a `discrepancy` when it is closed or when
the PR title, body or commit messages close it (same closing-keyword reading
`post-merge-cleanup.sh` uses, via `closing-keyword-lib.sh`), and
`unavailable_required` when its state or the PR text cannot be read. The helper
cannot know which follow-ups were filed, so enumerating all of them is the
runner's obligation. The one exception is a human deferral of a
`local-ai-reviewer` finding (#2344): with `--require-review-summary true` the
helper reads the applied deferrals from the reviewer-loop ledger and adds a
`deferred` row for each follow-up by itself, also for `owner/repo#N` and issue
URLs. Declaring one of them `fixed` is a `discrepancy`.
The helper's `followup.#<N>` / `followup.<TEAM>-<N>` rows (each issue with its
disposition, and deferred GitHub issues confirmed still open) are part of the pasted
`## Ground-Truth Completion Verification` section and therefore part of the PR
merge completion record. Run the check again after merge for the cleanup claim
so continued-open status is verified against the merged state. A run with filed
follow-ups that omits `--followup` for any of them has not completed this gate.

Each `followup.#<N>` row resolves as follows. Follow-up issue numbers are read in
the tracker repository (the hub repository in `workflow_hub` mode, otherwise the
PR's repository); in hub mode only a qualified `<hub owner/repo>#N` closing
reference counts, because a bare `#N` names a product-repository issue.

| Disposition | Issue state | PR title/body/commits scan | Result | Required next action |
| --- | --- | --- | --- | --- |
| `fixed` | any | any (`present`/`absent`/not run) | `verified`, listed as eligible to close | Close on merge only through the PR's own closing keyword; confirm the fix is in the diff |
| `deferred` | `OPEN` | no closing keyword | `verified` | None; keep open, re-check in the cleanup claim |
| `deferred` | `OPEN` | closing keyword present | `discrepancy` | Remove the keyword from the PR body or commit message before merge; never merge |
| `deferred` | not `OPEN` | any | `discrepancy` | Stop; reopen only with human direction, record in the summary |
| `deferred` | unreadable | any | `unavailable_required` | Fix access, rerun; no success claim |
| `deferred` | `OPEN` | PR text unreadable or scan failed | `unavailable_required` | Rerun; a failed scan is never read as "no closing keyword" |
| `deferred` | `OPEN` | not run (`--pr` omitted) | `unavailable_required` | Rerun with `--pr`; for the cleanup claim pass the merged PR number |
| any | n/a | tracker repository unresolvable | `unavailable_required` | Fix repository resolution, rerun |
| `deferred`, Linear ID (`<TEAM>-<number>`) | observed open (`--followup-observed-state`) | no closing keyword | `verified`, row names the observed status | None; keep open in Linear |
| `deferred`, Linear ID | any | closing keyword present | `discrepancy` | Remove the keyword from the PR body or commit message before merge |
| `deferred`, Linear ID | observed terminal | any | `discrepancy` | Stop; reopen only with human direction |
| `deferred`, Linear ID | not observed, unrecognized, or conflicting | no closing keyword | `unavailable_required` | Read the status through the Linear MCP and rerun with `--followup-observed-state <TEAM>-<N>=<status>` |
| `deferred`, Linear ID | not terminal | PR text unreadable or `--pr` omitted | `unavailable_required` | Rerun with `--pr` |

Observed statuses are compared case-insensitively. Open: `Backlog`, `Triage`,
`Todo`, the workflow statuses `Writing Spec` through `Development in Review`,
`In Progress`, or the Linear state types `backlog`, `unstarted` and `started`.
Terminal: `Merged`, `Released`, `Done`, `Canceled`, `Cancelled`, `Duplicate`,
`Closed`, `Completed`. Anything else (possibly a custom terminal status) is
never assumed open. The option may repeat: a terminal status wins whatever the
order, and differing non-terminal statuses are conflicting. For a Linear
follow-up the closing-keyword scan covers every Linear magic word (the
`close`, `fix`, `resolve`, `complete` and `implement` forms and `linear issue`),
a `:` separator (`Fixes: LEA-1`), lists (`Closes LEA-1, LEA-2`) and issue URLs.

Every claimed surface in the summary must be `verified`, `not_applicable`, or
`unavailable_*` with a reason in that section. Use flags that match the state
being claimed: ready/waiting-on-merge claims include PR readiness labels and
review checks, while blocked/escalated claims omit ready-only labels and instead
show the failing or unavailable surface that justifies the stop. A `discrepancy`
or `unavailable_required` result is non-terminal for a success claim: return to
the matching existing gate instead of reporting success. For blocked or
escalated claims, the same result may be terminal only when the failing row is
the explicit blocker named in the summary and no success state is claimed.

When the Portfolio Orchestrator resolved guardrails at the portfolio level and
passed them into this Work Item Runner handoff, the Work Item Runner inherits
those resolved guardrails rather than re-resolving them independently. Invocation
overrides supplied at the portfolio level flow through to the per-item gates
without re-prompting.

---

## Overview

The Work Item Runner:

1. Resolves the request to exactly one workflow item
2. Determines the next deterministic action for that item
3. Executes creator, review-gate, PR, CI, and automated-review work as one continuous control loop
4. Stops only when the item is truly waiting on a human, blocked, or escalated

### Bounded prelude (read-only gate)

When invoked through **`/run-item`** or the `/run-item-work` compatibility alias
with bounded scope flags, run the shared bounded prelude **before** any artifact
mutation in Step 1 or later:

```bash
./scripts/development-workflow/run-bounded-prelude.sh \
  --original-command "<invocation>" \
  <scope flags> \
  [--delegate-review ...] \
  --json
```

See [`bounded-run-prelude.md`](../bounded-run-prelude.md).

**Always-confirm**: `policyRecommendation.requiresConfirmation` is always `true`.
The orchestrator must print `policyRecommendation.confirmationSummary` before
any mutation. The summary is the operator-facing contract for scope, effective
policy, field sources, pending checkpoints, copy-paste equivalent, and the
read-only guarantee.

For `/run-item` (item scope only), the summary also contains an
**Expected merge risk** section (`confirmationSummary.expectedRiskLines`, with the data in
`policyRecommendation.expectedRisk`). It predicts the implementation change's
risk from the open implementation pull request, implementation branch or plan,
using the delegated merge gate's own path rules, and compares it with the
implementation merge ceiling. Print it with the rest of the summary. The section
is advisory: it does not change the confirmation rule below or the
invocation-scoped binding, it does not pause the run (an "Exceeds max risk"
outcome with all flags explicit proceeds exactly as before), and it does not
waive Gate 5, which classifies the real change at merge time. See
[`bounded-run-prelude.md`](../bounded-run-prelude.md) for the evidence order and
outcomes, and
[Mapping product paths to low](../guardrails.md#mapping-product-paths-to-low)
for keeping ordinary product files from defaulting to `medium`.

When the human confirms the summary, or when all required autonomy flags are
explicit and no unresolved checkpoint or guardrail conflict blocks mutation,
record the invocation-scoped binding before continuing:

- `RUN_ITEM_POLICY_CONFIRMED=true`
- `RUN_ITEM_POLICY_CONFIRMED_ITEM=<resolved item identifier>`
- `RUN_ITEM_POLICY_CONFIRMED_POLICY=<normalized selected policy>`

The normalized policy must include at least backlog-start authority, delegated
review, merge authority, max risk, base branch, and checkpoint count. This
binding prevents redundant prompts only while the runner remains on the same
resolved item with the same selected policy.

- When all autonomy flags (`--delegate-review`, `--may-merge`, `--may-start-backlog`,
  `--max-risk`) were provided explicitly in the invocation, those explicit flags
  serve as the human's confirmation — proceed immediately after printing the summary
  and recording the invocation-scoped binding.
- When any flag was inferred from scope, scope is ambiguous, or pending checkpoints
  remain, stop before mutation and ask the human to confirm or re-invoke with
  corrected flags.
- When guardrails cannot be read (`guardrails_config_unreadable`), stop before
  mutation per `guardrails-enforcement.md`.

**Portfolio batch dispatch (`BATCH_CONTEXT=true`)**: When the Portfolio
Orchestrator dispatches this protocol from Protocol 90, the bounded prelude is
**not** re-run per item — batch approval in Protocol 90 Step 2 covers tracker
mutation and human confirmation before dispatch. Operators who need per-item
policy confirmation must invoke **`/run-item`** directly (which runs the prelude)
rather than relying on portfolio batch dispatch alone.

### Persistent orchestration contract

A single Work Item Runner run should keep advancing the selected item until it reaches one of these **terminal conditions**:

- A PR is clean and waiting for human review / merge because delegated merge
  authority is absent, blocked, or denied for this stage
- A delegated merge was permitted and completed, with branch cleanup and live
  tracker verification complete
- A human product or architecture decision is required
- The automated review loop or CI loop escalated after retry / timeout limits
- The item is blocked by an unmet dependency
- The request cannot be resolved to exactly one workflow item

These are **not** terminal conditions and must not stop the run:

- A creator stage finished drafting its output
- A reviewer found fixable PR feedback
- A branch was pushed and still needs a PR opened
- A PR is open but still waiting for CI or automated review to finish
- Automated review found blocking PR feedback that the matching fixer agent can address

For sweep, batch, helper-extraction, numeric-target, or pattern-completeness
items, `ready-for-human-review` is also non-terminal until
`scripts/development-workflow/scope-residual-gate.sh` has produced `RESULT=pass`
or `RESULT=not_applicable`. `RESULT=block` keeps the item in fixes, and
`RESULT=escalate` is a named human-decision stop.

---

## Step 1: Resolve the Target Item

When an issue tracker is configured in `.ai-dev-workflow.yaml`, **always query the tracker first** to get the item's current status before relying on VCS state. If the tracker is unavailable (API unreachable, no MCP server), **you MUST immediately warn the human** that status is being inferred from VCS and may be stale — do not silently proceed.

Prefer the helper scripts in `scripts/development-workflow/` for deterministic state inspection before falling back to ad hoc shell commands.

### Batch context indicator

**Check for batch context**: If this Work Item Runner was dispatched as part of
an explicit-list batch by the Portfolio Orchestrator
(`90-batch-orchestrate-work-protocol.md`), including sequential fallback, the
handoff metadata will indicate `BATCH_CONTEXT=true`. The marker says whether
this run is part of a batch, and so whether this runner must create the worktree
at the path the batch assigned (Step 3, Dispatch Strategy). It does not decide
whether the worktree limits apply; see [Worktree assignment](#worktree-assignment).
Only a run without `BATCH_CONTEXT=true` performs the Fleet start
check at run start and may send a Fleet report; see Step 6, "Fleet report
(sessions started by Fleet)".

In a mutating batch dispatch, the handoff also includes the Portfolio
Orchestrator's isolation assignment: expected worktree path, expected workflow
branch, artifact repo root, approved base branch, mutation classification, and
`isolation: "worktree"`. A missing value is a dispatch error: stop before
mutation and report the missing field to the Portfolio Orchestrator. In a batch
or not, [Worktree assignment](#worktree-assignment) says what a complete, partial or
missing assignment means. This isolation check complements, but does not
replace, the #1200 nested artifact guard for duplicate or wrong-base PR
artifacts.

**CHANGELOG in parallel batches**: Each item in a parallel batch adds its own
`changelog.d/` fragment as normal. Do not skip or consolidate release notes;
the release workflow assembles pending fragments into `CHANGELOG.md` — see
protocol 90 Step 3.6 for rationale.

### Worktree assignment

This is the canonical copy of the rule. Every other copy matches it word for
word.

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

**Runner rule**: in a batch, the runner that creates the worktree first checks
that the assigned path is absolute and that every supporting field (expected
branch, artifact repo root, approved base branch and mutation classification) is
present. If not, it stops and creates nothing. After it creates or enters the
worktree, it checks the directory and the branch.

### Explicit Item List Scope Guard

**Hard-refuse rule**: When the Work Item Runner is dispatched with an explicit item list (e.g., `ITEM_LIST=143,148,145` in handoff metadata, or a direct human invocation like `/run-item-work 143 148 145`), it **must not** take any artifact-mutating action on items outside that list. This rule applies to **all** of the following artifact mutations:

- Branch creation
- PR opening, labeling, or editing
- Tracker status updates
- Stage-agent dispatch
- changelog fragment edits

**Detection**: An explicit item list is present when the handoff metadata or human invocation includes a bounded set of issue numbers, tracker IDs, branch names, or PR numbers. A single-item invocation targeting one specific item is self-scoping and does not require a list check beyond confirming that any encountered open PR or branch belongs to the same item.

**Out-of-scope item detection**: During Step 1 (resolve), Step 2 (determine next action), and at any point during execution, if the Work Item Runner encounters any open PR, branch, or tracker item that is **not** in the explicit list:

1. **Do not touch it** — skip all artifact mutations for that item.
2. **Log a WARNING** (do not silently skip):

   ```text
   WARNING: out-of-scope item detected — [branch/PR/issue identifier] is not in the explicit item list [<list>]. Skipping all actions for this item.
   ```

3. Include all detected out-of-scope items in the Step 6 summary under a dedicated "Out-of-Scope Items Detected (Skipped)" section.

**Corollary — no opportunistic advancement**: When an explicit list is active, the Work Item Runner must not opportunistically advance an out-of-scope item even if it appears clearly ready or related. Every such item gets the WARNING log and is skipped.

**Human override**: An explicit human instruction within the same session may expand the scope. The override must be stated explicitly. Log the override in the Step 6 summary.

Resolve the request to exactly one of the following:

1. **Backlog / tracker work item** — use when a human explicitly requests a not-yet-started item
2. **Development folder** — `docs/specs/developments/<timestamp>_<slug>`
3. **Workflow branch** — `spec/*`, `implementation-plan/*`, `feature/*`, `refactor/*`, `fix/*`, `hotfix/*`
4. **Open PR**

Use these helpers while resolving and resuming work:

```bash
./scripts/development-workflow/workflow-next-action.sh --development <path>
./scripts/development-workflow/workflow-next-action.sh --branch <branch>
./scripts/development-workflow/workflow-next-action.sh --pr <number>
```

If the request is portfolio-wide or refers to multiple items, stop using this protocol and switch to `90-batch-orchestrate-work-protocol.md`.

Important for `development folder` targets:

- `workflow-next-action.sh --development` is only reliable once the item is already `Spec Ready`, `Plan Ready`, or `In Development`.
- The script uses a VCS-level merged-PR check to distinguish `Plan Ready` (not yet started) from `Done` (branch merged and cleaned up). This is tracker-agnostic and requires only `gh`.
- The script **cannot** distinguish `Spec in Review` / `Plan in Review` from the corresponding merged state. If the target may still be waiting on a spec or plan PR merge, confirm the state via the issue tracker or by inspecting the workflow branch / PR directly before advancing.
- If `NEXT_ACTION=skip` is returned, the item is already done — do not redispatch.

When dispatching a subagent for this item, include a short "Tracker Work Item Summary" in the handoff:

- What the work item is asking for
- Any scope changes / decisions in recent comments
- Any ambiguity or conflict that still requires human confirmation

When dispatching any plan-writing work, include the exact current invocation
item list (the single item for `/run-item`, or the current-batch item list for
`/run-items`) and any same-surface open PR evidence provided by the parent
orchestrator. "Same-surface" means an open PR whose changed workflow surface
plausibly affects the same operational assumption; shared issue keywords alone
are not same-surface evidence. The planner uses this bounded context for the
`Cross-Cutting Operational Assumption Check`; it must not widen scope or scan
every open PR. If the planner reports `Conflict` evidence for the same
operational assumption surface, stop plan-stage advancement with
`unclear_requirements` until the parent records `Resolved` or the human
supplies a decision.

When advancing a `Plan Ready` item into implementation, read the plan's
`Cross-Cutting Operational Assumption Check`. Applicable assumptions are handed
to the implementer for fresh source verification before file edits. A
`Still valid` result may proceed. A changed, conflicting, or unverifiable result
is `Stale or conflicting` and returns to the parent orchestrator before
mutation.

---

## Step 2: Determine the Next Deterministic Action

### What can advance now?

> **Guardrails check — backlog-start gate**: Before transitioning any Backlog
> item into Writing Spec, Writing Plan, or In Development for the first time,
> apply the backlog-start gate from `guardrails-enforcement.md` section 3 Gate 2.
> If `backlog_start.allow_without_confirmation` is not `true` in the effective
> guardrails, a matching `RUN_ITEM_POLICY_CONFIRMED` binding for the same
> resolved item and selected policy satisfies this confirmation. Otherwise, stop
> before starting the item and ask the human to confirm, naming the items
> proposed to start. Resuming an item already in progress is not a backlog
> start.

| Current state / detection                                          | Can advance if...                                                                                                                                   | Next action                                                                                                                                                                                                                                                                  |
| ------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Backlog (Feature)                                                  | Human has requested this specific item and tracker Type/brief classifies it as Feature                                                              | Set tracker status to **Writing Spec**, then run `01-generate-spec-protocol.md`                                                                                                                                                                                              |
| Backlog (Bug)                                                      | Human has requested this specific item and tracker Type/brief classifies it as Bug                                                                  | Run the Fast Track blast-radius gate below. If the gate allows Fast Track, set tracker status to **In Development** and run `03-implement-development-protocol.md` Path 3. Otherwise follow the gate outcome: route to **Writing Spec**, request clarification, or require a tracked pre-flight follow-up before later Fast Track dispatch. |
| Backlog (Refactor)                                                 | Human has requested this specific item and tracker Type/brief classifies it as Refactor                                                             | Set tracker status to **Writing Plan**, then run `02-generate-implementation-plan-protocol.md` (skip spec)                                                                                                                                                                   |
| Backlog (Workflow), consumer repository                            | Human has requested this specific item and tracker Type/brief classifies it as Workflow                                                             | Route per the brief's concrete path: full pipeline, refactor, or fast-track. If ambiguous, stop for a human decision rather than guessing.                                                                                                                                     |
| Backlog (Workflow), framework-mode repository (`template.is_template: true`) | Reconciled tracker status is Backlog and neither development-folder artifacts nor implementation branch/PR evidence exist for the item (`framework-mode-backlog-type-gate.sh`) | **Stop** — `missing_tracker_context`. Framework-mode repositories do not route Workflow-typed items to a pipeline (#1583); the stop names the item and its required re-classification (Feature, Bug, or Refactor). A stale Backlog that already has artifacts or an in-flight branch/PR continues unchanged, and a mid-pipeline Workflow item is not re-evaluated. |
| Writing Spec                                                       | Tracker **Writing Spec** — spec PR not yet human-ready                                                                                              | Continue spec branch/PR work (generate, internal review, reviewer tools, CI) until tracker moves to **Spec in Review**                                                                                                                                                       |
| Spec in Review                                                     | Tracker **Spec in Review** — spec PR ready for humans                                                                                               | Wait — human review / merge (unless addressing `needs-fixes`)                                                                                                                                                                                                                |
| Spec branch pushed, no PR yet                                      | Branch exists on local / remote / worktree; `stages.spec.may_open_pr` is `true` (default) — if `false`, do not open the PR and report the `stages.spec.may_open_pr` guardrail | Run the spec review gate via `REVIEW.md` / `01-review-spec-protocol.md`, open the PR, then finish PR readiness                                                                                                                                                               |
| Spec Ready                                                         | Spec PR is merged                                                                                                                                   | Set tracker status to **Writing Plan**, then run `02-generate-implementation-plan-protocol.md`                                                                                                                                                                               |
| Plan written locally, spec PR not yet merged                       | Plan branch exists locally or in worktree; spec PR is still open (not merged)                                                                       | **Ordering gate**: do NOT open the plan PR. Stop after the spec PR is `ready-for-human-review` and report: "spec PR is ready; plan is written and staged locally, but plan PR will not be opened until spec PR is confirmed merged." Resume in next run after spec PR merge. |
| Writing Plan                                                       | Tracker **Writing Plan** — plan PR not yet human-ready — spec PR already merged (Full Pipeline only; Refactor items are exempt — no spec PR exists) | Continue plan branch/PR work until tracker moves to **Plan in Review**                                                                                                                                                                                                       |
| Plan in Review                                                     | Tracker **Plan in Review** — plan PR ready for humans                                                                                               | Wait — human review / merge (unless addressing `needs-fixes`)                                                                                                                                                                                                                |
| Plan branch pushed, no PR yet                                      | Branch exists on local / remote / worktree; spec PR already merged (Full Pipeline only; Refactor items are exempt — no spec PR exists); `stages.plan.may_open_pr` is `true` (default) — if `false`, do not open the PR and report the `stages.plan.may_open_pr` guardrail | Run the plan review gate via `REVIEW.md` / `02-review-implementation-plan-protocol.md`, open the PR, then finish PR readiness                                                                                                                                                |
| Plan Ready                                                         | Plan PR is merged                                                                                                                                   | Set tracker status to **In Development**, then run `03-implement-development-protocol.md`                                                                                                                                                                                    |
| In Development                                                     | Tracker **In Development** — feature/fix PR not yet human-ready                                                                                     | Continue implementation branch/PR work (Step 7a, 7, 8) until tracker moves to **Development in Review**                                                                                                                                                                      |
| Development in Review                                              | Tracker **Development in Review** — feature/fix PR ready for humans                                                                                 | Wait — human review / merge (unless addressing `needs-fixes`)                                                                                                                                                                                                                |
| Dev branch pushed, no PR yet                                       | Branch exists on local / remote / worktree; `stages.implementation.may_open_pr` is `true` (default) — if `false`, do not open the PR and report the `stages.implementation.may_open_pr` guardrail | Open draft PR, run the internal review gate (Step 7a), run the ready-transition preflight below, then complete automated reviewer loop (Step 7) and CI loop (Step 8)                                                                                                             |
| Draft PR open, internal review pending                             | PR is draft and the relevant internal review gate has not run yet or has open findings                                                              | Run the stage-specific internal review gate (Step 7a); apply fixes, push, repeat until clean. Once APPROVED, run the ready-transition preflight below; keep draft until the draft GitHub gate clears                                                                                                                       |
| Non-draft PR open, no readiness label, external review not yet run | PR is non-draft (converted after Step 7a APPROVED), external review not yet run                                                                     | Run Step 7 (external automated reviewers) and Step 8 (CI)                                                                                                                                                                                                                    |
| PR open (non-draft), no readiness label                            | PR exists and latest push has not fully cleared                                                                                                     | Run Step 7 and Step 8 until clean or escalated                                                                                                                                                                                                                               |
| PR labeled `needs-fixes`                                           | Human or automated systems requested changes                                                                                                        | Address feedback, push, then run Step 7a, Step 7, and Step 8                                                                                                                                                                                                                 |
| PR labeled `ready-for-human-review`                                | —                                                                                                                                                   | Wait — human review / merge required                                                                                                                                                                                                                                         |

> **Integration-branch note**: When the item carries an `integration-branch:<slug>` label, the plan PR targets `develop-<slug>` instead of `develop`. The ordering gate (spec PR merged before plan PR) still applies, but to `develop-<slug>` not `develop`.

For GitHub Projects, the project **Type** field is authoritative for Backlog
route classification. Repository labels such as `workflow`, `bug`,
`enhancement`, and `type:*` are legacy classification hints only; do not rely on
them when Type is available.

### Spec-dispatch relationship context gate

Before a direct single-item run transitions a Backlog item into **Writing Spec**,
run or consume the spec-dispatch context helper:

```bash
./scripts/development-workflow/spec-dispatch-context.sh \
  --selected <issue-number> \
  --items <selected-and-in-scope-backlog-peer-issue-numbers> \
  [--confirmed-decision-file <jsonl-file>] \
  --json
```

When the item is dispatched by Protocol 90, use the handoff-provided context
instead of recomputing it unless the handoff is missing or stale. When running
directly, populate `--items` with the selected item plus the relevant in-scope
Backlog peers from the current tracker scan so keyword-overlap relationships can
be classified on the single-item path. If no peer scope is available, the helper
still collects human-confirmed decisions from the issue and optional
current-session decision file, but peer relationship classification is skipped.

If helper output has `blocking=true`, stop before tracker mutation, branch
creation, or spec-writer dispatch and report the `humanAction`. If it is not
blocking, pass `confirmedDecisions[]` and `relationships[]` to
`01-generate-spec-protocol.md`. Shared terminology alone must not be treated as
a dependency; `Dependent` requires concrete evidence, `Orthogonal` means no
ordering dependency, and `Unclear` requires a human relationship decision.

> **Linear provider — deferred status reads**: When `workflow-next-action.sh`
> (or `workflow-batch-plan.sh`) returns a `TRACKER_ACTION_REQUIRED=read_status
> issue=<id>` line in place of an empty status, the item's status was deferred —
> the shell helper could not reach Linear directly. The orchestrator must supply
> the known Linear status from its pre-resolved context (fetched in Protocol 90
> Step 1a) to determine the next action for this item. Do not treat the
> `TRACKER_ACTION_REQUIRED=` line as a workflow status string; filter it out and
> substitute the orchestrator's authoritative value. See
> [Step 8b](#step-8b-update-tracker-status) for the `TRACKER_UPDATE_REQUIRED:`
> contract, which also applies to Linear status transitions that subagents cannot
> perform inline. See [`linear.md`](../integrations/linear.md) for the bridge
> pattern and full reference table.

### Fast Track blast-radius gate (mandatory before fast-track dispatch)

**When to run**: Before classifying a backlog item as Fast Track and dispatching it to `03-implement-development-protocol.md` Path 3, run this gate. It applies to any item whose tracker Type, issue metadata, or brief suggests a bug fix or simple change (i.e., not a feature requiring a spec).

**What to check**:

1. Inspect the issue title, body, recent comments, and any linked spec or plan document for concrete signals that the change spans more than one architectural layer simultaneously. Examples of multi-layer signals:
   - Issue body mentions two or more of: database schema, API endpoint, UI component, data pipeline, storage, mapper, presentation layer.
   - Issue body or a linked spec/plan describes coordinating changes across distinct subsystems (e.g., "update the model, the API, and the UI").
   - Any linked spec or plan document covers more than one architectural layer.
2. Identify the primary entity being renamed or modified when the brief or linked artifact makes one identifiable. The entity may be a field, type, function, workflow variable, API contract key, or similar named surface.
3. When a primary entity is identifiable, run a bounded repository search over non-test source references before Fast Track dispatch. Count both affected files and occurrences. Treat this as a planning-risk signal; it does not need to prove every reference requires a code edit.
4. Check whether the item affects live external system configuration or integration contracts that repository search may not expose, including workflow automation, third-party API schemas, sibling repositories, or similar external config.

**Non-test source scope**: Count source, config, and workflow files that are not tests, specs, fixtures, generated artifacts, lockfiles, documentation, or changelog entries. Example searches may use `rg`, `grep`, IDE search, or an equivalent repository search; do not add a custom parser or script dependency for this MVP.

**High call-site volume threshold**: Treat the entity as high volume when either more than 15 non-test source files or more than 30 non-test source occurrences reference it.

**Decision rule (deterministic)**:

- **No concrete multi-layer signal, external-system result is no signal found, primary-entity ambiguity does not block a defensible routing decision, and either no high call-site volume for an identifiable primary entity or an explicit human override for high call-site volume is recorded** → the item may proceed as Fast Track.
- **At least one concrete multi-layer signal found** → the item must NOT be fast-tracked. Route it to the Full Pipeline (spec → plan → implement) so all layers are planned and coordinated. Update the tracker status to **Writing Spec** and dispatch `01-generate-spec-protocol.md`.
- **High call-site volume found without explicit human override** → the item must NOT be fast-tracked. Route it to the Full Pipeline and include a visible note such as: "High call-site volume detected: N files / M occurrences; routing to Full Pipeline so scope can be audited before implementation."
- **Primary entity is ambiguous** → record why the call-site check is not applicable, or ask for clarification when the ambiguity prevents a defensible Fast Track decision.
- **Known or likely external-system impact found** → do not proceed as immediate Fast Track work. Route to the Full Pipeline, or require a tracked pre-flight follow-up before any later Fast Track dispatch.
- **External-system clarification required** → stop before Fast Track dispatch and ask the human for the missing context, or route to the Full Pipeline if the uncertainty is material enough that implementation would require guessing.

**Routing evidence**: The Work Item Runner summary must record the cross-layer result, the primary entity and call-site result when applicable, and the external-system impact result. For external-system impact, record one of: no signal found, signal found, or clarification required.

This gate is additive: cross-layer scope checks architectural spread, while call-site volume checks propagation breadth regardless of layer count. A positive signal from either check is enough to disqualify Fast Track. A vague or general description is not a multi-layer signal; at least one concrete signal where the issue or linked document text explicitly mentions two or more distinct architectural layers is required for the cross-layer branch of the gate.

### Pre-dispatch tracker status update (single-item path)

Before this update — a tracker status change is one of the mutations the "Reviewer preflight before child dispatch" section below stops before — run that preflight first whenever this item's resume state (mode, target base, branch/PR, remaining stages) is already resolved at this point, exactly as that section describes. Do not apply the tracker status change below if the preflight returns `blocked`, `prerequisite-failed`, or a tooling failure; stop and report per that section's outcome table instead. If the preflight's own required inputs are not yet resolvable this early (still being determined by an earlier step), run the preflight immediately before the update below once they are, not after.

When the Work Item Runner is invoked **directly** (not via Protocol 90) and the item's tracker status is stale — for example, a Refactor item is still `Backlog` even though the plan is merged and implementation is about to start — the runner must update the tracker status **before** dispatching the creator agent. Take the target Status from the canonical `dispatch` row of [`tracker-status-mapping.md`](../tracker-status-mapping.md). Do not type the Status by hand. Resolve and apply it in one step:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/tracker-status-for.sh \
  --event dispatch --stage <spec|plan|implementation> --apply --issue "$ISSUE_NUMBER"
```

The call is safe to repeat when resuming a stage whose in-flight Status is
already set, and the helper never moves Status backward. This matches Protocol
90 Step 2.5 at the portfolio level, so the tracker shows the same in-flight
state whether the Portfolio Orchestrator dispatched the item or a human invoked
the runner directly.

If the tracker is unavailable (`TRACKER_STATUS_RESULT=failed` or `skipped`),
log a warning and proceed. Do not block advancement. Exit `3`
(`TRACKER_STATUS_RESULT=unresolved`) means the board has no option for the
canonical Status, or no Status field at all. That is a
`missing_tracker_context` stop, handled as the mapping page describes.

### Stale `In Development` pre-dispatch check (AC-6, AC-7, AC-8, AC-10)

**Scope** (BR-7): This check applies **only** when the Work Item Runner was dispatched from the Portfolio Orchestrator (i.e., `BATCH_CONTEXT=true` is present in the handoff metadata). A direct human invocation of `item-orchestrator` will encounter an "In Development" status and should prompt the human for confirmation rather than automatically resetting the tracker — the human may intentionally be resuming in-progress work. When `BATCH_CONTEXT=true` is not set, skip this sub-step.

**When `BATCH_CONTEXT=true`**: If the item's tracker status is exactly `In Development` at this point in Step 2, run the following check before dispatching:

1. **Guard — skip if issue number is invalid**: Before running the branch and PR checks, verify that `ISSUE_NUMBER` is a non-empty positive integer. GitHub issue numbers are always positive integers; a non-integer value indicates a data problem and would cause `git ls-remote` to search for unintended patterns. If invalid, set `HAS_BRANCH` and `HAS_PR` to `1` to force the "genuinely in progress" outcome (step 4) and skip the network checks entirely:

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   if ! grep -qE '^[1-9][0-9]*$' <<<"${ISSUE_NUMBER:-}"; then
     echo "WARNING: invalid ISSUE_NUMBER '${ISSUE_NUMBER:-}' — skipping stale detection; treating item as genuinely in progress."
     HAS_BRANCH=1  # force "genuinely in progress" — skip network checks below
     HAS_PR=1
   fi
   ```

2. **Check for an existing implementation branch or open PR** (skip if guard above set `HAS_BRANCH=1`):

   ```bash
   # Only check implementation-stage branches (feature/fix/refactor/hotfix).
   # spec/* and implementation-plan/* branches persist on the remote after merge
   # and must not be treated as evidence that implementation is active.
   # git ls-remote uses bare-number forms only (feature/123-slug, feature/123).
   # Tracker-prefixed forms (feature/ENG-123-slug) are detected by the more-precise
   # gh pr list regex below; broad globs like *-123-* false-positive on unrelated
   # branches containing the issue number in their slug (e.g. feature/456-add-123-logs).
   # Use pipefail so a network/auth failure propagates; on failure, skip stale
   # detection and treat the item as genuinely in progress (fail-open).
   # Only run if the guard above did not already set HAS_BRANCH/HAS_PR=1.
   if [ "${HAS_BRANCH:-0}" -eq 0 ] && [ "${HAS_PR:-0}" -eq 0 ]; then
     HAS_BRANCH=$(set -o pipefail; git ls-remote origin \
       "refs/heads/feature/${ISSUE_NUMBER}-*" \
       "refs/heads/feature/${ISSUE_NUMBER}" \
       "refs/heads/fix/${ISSUE_NUMBER}-*" \
       "refs/heads/fix/${ISSUE_NUMBER}" \
       "refs/heads/refactor/${ISSUE_NUMBER}-*" \
       "refs/heads/refactor/${ISSUE_NUMBER}" \
       "refs/heads/hotfix/${ISSUE_NUMBER}-*" \
       "refs/heads/hotfix/${ISSUE_NUMBER}" \
       2>/dev/null | wc -l | tr -d ' ') || {
       echo "WARNING: git ls-remote failed for issue #${ISSUE_NUMBER} — skipping stale detection."
       HAS_BRANCH=1  # treat as genuinely in progress
     }

     # The jq regex includes an optional tracker-prefix group ([A-Z][A-Z0-9]*-)
     # to match both feature/123-slug and feature/ENG-123-slug forms.
     # Do NOT use || echo 0: a gh failure must not be interpreted as "no PR exists".
     # On failure, treat as genuinely in progress (fail-open).
     HAS_PR=$(gh pr list --state open --limit 1000 \
       --json number,headRefName \
       --jq "[.[] | select(.headRefName | test(\"^(feature|fix|refactor|hotfix)/([A-Z][A-Z0-9]*-)?${ISSUE_NUMBER}(-|\$)\"))] | length" \
       2>/dev/null) || {
       echo "WARNING: gh pr list failed for issue #${ISSUE_NUMBER} — skipping stale detection."
       HAS_PR=1  # treat as genuinely in progress
     }
   fi
   ```

3. **If both checks return zero** (no branch, no PR): the "In Development" status is stale (BR-5). Apply the correction:
   - Log a `STALE_STATUS_CORRECTION:` line:

     ```text
     STALE_STATUS_CORRECTION: issue #<N> tracker shows 'In Development' but no branch or PR found. Correcting to 'Plan Ready'.
     ```

   - Reset the tracker status to `Plan Ready` with `workflow_correct_stale_in_development_status "$ISSUE_NUMBER"` (BR-6, issue #1811), the same bounded helper Protocol 90's stale correction uses. A plain `update_tracker_status_best_effort "$ISSUE_NUMBER" "Plan Ready"` call is always skipped by the rollback guard, so it must not be used here. The helper moves Status backward only from exactly `In Development` to `Plan Ready` and skips any other Status with no write. Report the reset as done only when its output carries `TRACKER_STATUS_APPLIED`; otherwise report the correction as not applied, quoting the helper's warning or skip line, and continue (best-effort).

   - Continue dispatching the implementation stage as if the item was `Plan Ready` (the pre-dispatch tracker status update, which ran earlier in this step and was a no-op because the status was already "In Development", will re-run for the corrected dispatch and advance the tracker back to `In Development`). The brief "Plan Ready" state between the stale reset and the new dispatch is intentional and transient — the orchestrator runs sequentially, so no concurrent observer will act on this intermediate value.

4. **If either check returns non-zero** (branch or PR found): the item is genuinely in progress — do not reset the status. Before reusing a branch, complete the branch-reuse validation gate below. Only a `compatible` result may reach `workflow-next-action.sh` (AC-8).

### Pre-dispatch branch check

Before dispatching any creator-stage agent, run all three checks below. An
existing branch or active worktree means work may already exist, but a matching
item identifier alone does not authorize reuse.

```bash
git branch -r | grep "<branch-prefix>/<slug>"
git branch | grep "<branch-prefix>/<slug>"
git worktree list | grep "<branch-prefix>/<slug>"
```

| Stage about to dispatch | Branch / worktree to check for |
| ----------------------- | ------------------------------ |
| Write spec              | `spec/[slug]`                  |
| Write plan              | `implementation-plan/[slug]`   |
| Implement (Feature)     | `feature/[slug]`               |
| Implement (Refactor)    | `refactor/[slug]`              |

If any check returns a match, record the exact candidate and **do not
re-dispatch yet**. Continue through the nested-artifact guard and branch-reuse
validation gate below before calling `workflow-next-action.sh`.

### Nested artifact guard before child dispatch

Before dispatching any creator-stage or PR-opening child agent for an item with
a positive numeric issue number, run:

```bash
ARTIFACT_REPO_ROOT="${ARTIFACT_REPO_ROOT:-$(pwd)}"
./scripts/development-workflow/run-nested-artifact-guard.sh \
  --mode pre-create \
  --issue "$ISSUE_NUMBER" \
  --expected-branch "<branch-prefix>/<slug>" \
  --approved-base "$BASE_BRANCH" \
  --repo-root "$ARTIFACT_REPO_ROOT"
```

Run the same helper with `--mode pre-pr` before any stage agent opens a PR. The
approved base must come from the bounded prelude, portfolio handoff, integration
branch resolution, or explicit human override. Treat `RESULT=missing_base`,
`RESULT=blocked_duplicate`, `RESULT=wrong_base`, and `RESULT=scan_failed` as
non-terminal blockers; resume the canonical path or obtain explicit split
approval before continuing. Add `--expected-worktree <path>` only when a
non-empty expected worktree path is known.

Set `ARTIFACT_REPO_ROOT` to the repository that owns the branch and PR being
guarded. In `workflow_hub` mode, implementation artifacts live in the selected
product checkout, not the hub checkout; hub-owned spec and plan artifacts keep
using the hub repository root.

The guard validates the expected workflow branch name before it scans artifacts.
Use bare numeric identifiers such as feature/1858-safe-name, never
feature/#1858-safe-name; it rejects unsafe characters before creation or PR
readiness can continue.

### Reviewer preflight before child dispatch

Before dispatching any creator-stage or PR-opening child agent — before any
branch is created, any pull request is opened, or any tracker status changes
on this item's own account, not merely before the reviewer gates (Step 7a /
Step 7) run — cross-check the reviewer configuration surfaces with:

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/reviewer-preflight.sh \
  --repo-root "$ARTIFACT_REPO_ROOT" \
  --mode <pre-dispatch|branch-resume|pr-resume> \
  --target-base "$BASE_BRANCH" \
  [--branch "<branch-prefix>/<slug>"] \
  [--pr <number> --owner <owner> --repo <repo>] \
  --remaining-stages <csv of on_draft.runner,on_draft.github,on_ready.github still ahead of this item> \
  --pr-state <bucket=draft|ready,... for each listed stage, after any existing adjustment such as the internal review gate's draft-to-ready conversion>
```

Choose `--mode` from the same resume-state evidence Step 1/Step 2 and
Existing-branch reuse validation already resolved for this item — do not
resolve it a second time independently:

| This item's resolved state | `--mode` | What is cross-checked |
| --- | --- | --- |
| No branch exists yet (fresh dispatch) | `pre-dispatch` | Each platform's own configuration and the shared reviewer list, both read from `$BASE_BRANCH` — the only copies that exist before a branch does |
| An existing branch with no pull request yet (`compatible_reuse`, or a branch-only resume) | `branch-resume` | Each platform's own configuration from that existing branch's own copy; the shared reviewer list still from `$BASE_BRANCH` (the single base this item's execution already resolved to target, not the branch itself) |
| An existing pull request (any resumed PR) | `pr-resume` | Each platform's own configuration from that pull request's own head commit (GitHub's own reported `headRefOid`); the shared reviewer list from that pull request's own target base branch, resolved live from the remote — matching `pr-review-loop.sh`'s own `baseRefName` resolution |

The `pre-dispatch` path applies only when resuming finds neither a branch nor
a pull request in place. Once a branch exists, checking `$BASE_BRANCH` alone
would miss a disabling change already present on the branch the reviewer
platform will actually read.

This script is fully read-only: it resolves every remote tip with `git
ls-remote` (never `git fetch`) and reads content directly by the resolved
commit SHA, so it never creates or updates `refs/remotes/*`, writes
`FETCH_HEAD`, or downloads objects into the local object database. When a
resolved remote SHA's commit object is not already present locally (this
script never fetches to make it so), reading that content is impossible
without a fetch this script will not perform — that surfaces through the
same `OUTCOME` values documented below: a per-platform read degrades to
Undetermined (`passed-unverified`), and a shared-configuration read (or a
branch-resume ancestry comparison that itself needs both commits present)
fails closed as a tooling failure (exit `3`). A `--target-base` (or PR base)
that is syntactically valid but confirmed absent on the remote right now is
a run-input problem, not a tooling outage: it classifies as
`prerequisite-failed` (exit `2`), the same as any other malformed or
unresolved `--target-base`.

Route the script's `OUTCOME` (exit code in parentheses) as follows:

| `OUTCOME` | Display label | Required next action |
| --- | --- | --- |
| `passed` (`0`) | Passed | Dispatch proceeds unchanged. No operator confirmation is collected. |
| `passed-unverified` (`0`) | Passed, some unverified | Dispatch proceeds. Carry the unverified-platform list into the Work Item Runner summary so the operator can see which coverage was assumed rather than checked. |
| `blocked` (`1`) | Blocked | Stop before this item's first mutation: no branch, no pull request, no tracker status change on this item's own account. Emit a stop message per `guardrails-enforcement.md` § Stop-Message Contract, naming the exact stop condition `reviewer_preflight_blocked` (see § Named Stop Conditions), this item's identifier (issue number, and the branch/PR the preflight was run against when one exists), and the concrete unblock action — the printed report's platform, disagreement reason, surface (file), setting, and remedy for every `Cannot review` platform. Print this before this item's own output, so it is never mistaken for this item's own later failure. When the handoff carries `BATCH_CONTEXT=true`, also include the fourth element defined in "Batch-dispatch tracker disclosure" below. |
| `prerequisite-failed` (`2`) | Prerequisite not met | Stop before mutation. Emit a stop message per `guardrails-enforcement.md` § Stop-Message Contract, naming the exact stop condition `reviewer_preflight_prerequisite_failed`, this item's identifier, and the concrete unblock action — the specific failed input (base branch, remaining-stage set, or per-stage pull-request state) and how to resolve it before re-running; this is a run-input failure, not a reviewer-configuration verdict. When the handoff carries `BATCH_CONTEXT=true`, also include the fourth element defined in "Batch-dispatch tracker disclosure" below. |
| `no-review-remaining` (`0`) | No review remaining | Dispatch proceeds. No per-platform verdict was computed because no lifecycle stage still ahead of this item invokes a reviewer (for example, a resume that only dispatches merge or post-merge cleanup). |
| (tooling failure, exit `3`) | — | Treat as a stop; the script itself failed rather than reaching a verdict. Emit a stop message per `guardrails-enforcement.md` § Stop-Message Contract, naming the exact stop condition `reviewer_preflight_tooling_failed` (see § Named Stop Conditions — distinct from `reviewer_preflight_prerequisite_failed`, which is reserved for `OUTCOME=prerequisite-failed`), this item's identifier, and the concrete unblock action — fix the reported tooling problem and re-run. When the handoff carries `BATCH_CONTEXT=true`, also include the fourth element defined in "Batch-dispatch tracker disclosure" below. |

A `Blocked` or `Prerequisite not met` preflight is a stop, exactly like a
`blocked_duplicate` or `incompatible_reuse_blocked` guard result above: no
creator-stage dispatch, no file mutation, no Git mutation, no PR mutation, and
no tracker mutation follow it for this item. The preflight itself performs no
write of any kind; folding its outcome into a Work Item Runner summary the run
already produces is the run's own pre-existing record, not an action the
preflight requires. Record `preflight_passed`, `preflight_passed_unverified`,
`preflight_blocked`, `preflight_prerequisite_failed`, or
`preflight_no_review_remaining` in the Work Item Runner summary alongside the
other resume-path records above.

**Batch-dispatch tracker disclosure** (the conditional fourth stop-message
element of `guardrails-enforcement.md` § 5): when the handoff carries
`BATCH_CONTEXT=true` and this preflight stops the item as
`reviewer_preflight_blocked`, `reviewer_preflight_prerequisite_failed`, or
`reviewer_preflight_tooling_failed`, Protocol 90 Step 2.5 may already have set
this item's tracker Status before the preflight ran, and this stop leaves that
Status in place. The stop message then adds a fourth element, after element 3,
naming the Status Step 2.5 set, the Status the item holds now, and the
corrective action. Select its form from the handoff's
`STEP_2_5_TRACKER_TRANSITION` value (Protocol 90 Step 3):

| Handoff value | The stop message states | Corrective action named |
| --- | --- | --- |
| `advanced <prior> -> <resulting>` (including `advanced not-on-board -> <resulting>`) | Step 2.5 moved the item from `<prior>` to `<resulting>` before this stop, and the Status it holds now | Chosen by the live read below. When the live Status still equals `<resulting>`: either reset the Status to `<prior>` on the board (for `not-on-board`: remove the item from the board), or leave it at `<resulting>` when the item will be re-run after the unblock action |
| `unchanged <status>` | Step 2.5 left the Status at `<status>`, which predates this run, and the Status it holds now | None for the tracker |
| `not-recorded`, field absent, or any other value | The handoff carried no usable Step 2.5 record, and the Status it holds now (or that it could not be re-read) | Check the Portfolio Orchestrator's Step 2.5 log line for this item. If it shows an advance, its two Statuses act as `<prior>` and `<resulting>` (an `added to board` line means `<prior>` is `not-on-board`, whatever Status it prints first) and the first row's live-read cases apply; if it shows "no change", no tracker action; if there is no result line, or only a tracker warning, the Step 2.5 effect is unknown: the human checks the board's Status history for this item; when it shows Step 2.5 moved it, its two Statuses act as `<prior>` and `<resulting>` and the first row's live-read cases apply, so the reset is recommended only while the item still holds `<resulting>` |

- Read "the Status it holds now" with the read-only
  `get_tracker_status_for_issue` from
  `scripts/development-workflow/workflow-lib.sh`. A failed read never delays
  or replaces the stop. In the first row the live read decides the corrective
  action, so a reset never overwrites later tracker progress:
  - **Live Status equals `<resulting>`**: name the reset-or-leave action from
    the table.
  - **Live Status differs from `<resulting>`**: recommend no reset. Name
    `<prior>`, `<resulting>` and the live Status, say the Status changed after
    Step 2.5, and ask the human to decide whether the newer Status is right.
  - **The read fails, prints nothing, or prints a `TRACKER_ACTION_REQUIRED=`
    line**: say the Status could not be re-read, name `<resulting>` as the last
    recorded Status, and recommend a reset only after the human confirms the
    board still shows `<resulting>`.

  In the second row the live read never changes the action: state the live
  Status, or that the read failed, and name no tracker action, because Step
  2.5 changed nothing. In the third row no Status is recorded, so name none:
  state the live Status, or that the read failed, and point the human to the
  Step 2.5 log line. When that line shows an advance, its two Statuses drive
  the same three cases; when the line is missing, the human works from the
  board's Status history, and a move found there drives the same three cases:
  a later Status change means no reset is recommended.
- The runner performs neither corrective action. This stop forbids tracker
  mutation for the item (see the "A `Blocked` or `Prerequisite not met`
  preflight is a stop" paragraph above), and the tracker helper
  never moves Status backward. Leaving the Status is safe because
  re-dispatching the same stage at its in-flight Status changes nothing
  ([`tracker-status-mapping.md`](../tracker-status-mapping.md)).
- Omit the element when the handoff does not carry `BATCH_CONTEXT=true`,
  including every direct `/run-item` invocation: on the single-item path this
  preflight runs before the runner's own tracker update ("Pre-dispatch tracker
  status update (single-item path)" above), so no earlier step advanced the
  Status. Every other stop condition is unchanged.
- The element follows element 3. The `blocked` row's rule to print the stop
  before this item's own output covers it too, and the run summary's Stops /
  Blocked entry for the item carries the same element.

This gate changes no reviewer gate's own behaviour after it passes: Step 7a
and Step 7 run exactly as documented below, with the same reviewers, the same
verdict semantics, and the same cycle limits. See
`docs/workflow/development-workflow/integrations/coderabbit.md` for the
branch-in-force resolution rule this preflight and Step 7's own reviewer
dispatch both depend on, and
`docs/specs/developments/20260911230501_1561-reviewer-preflight/` for the
full cross-check specification and implementation plan.

### Existing-branch reuse validation

After candidate discovery and a clean nested-artifact guard, validate the exact
expected branch against the run's approved base:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/validate-branch-reuse.sh \
  --issue "$ISSUE_NUMBER" \
  --branch "<branch-prefix>/<slug>" \
  --approved-base "$BASE_BRANCH" \
  --repo-root "$ARTIFACT_REPO_ROOT" \
  --json
```

The helper is read-only and does not fetch or mutate refs. Callers must refresh
required refs before invoking it. It applies the same workflow branch-name
validation before checking Git ref syntax or ancestry. Route its structured
`RESULT` as follows:

| Result | Required next action |
| --- | --- |
| `no_existing_branch` | Continue the fresh-branch path only when discovery also found no candidate. If a previously discovered candidate disappeared, stop as `reuse_verification_blocked`. |
| `compatible` | Report the resolved base/candidate refs and tips, keep tracking divergence as separate diagnostic evidence, and resume with `workflow-next-action.sh --branch <branch>`. |
| `incompatible` | Stop as `incompatible_reuse_blocked` before creator dispatch, file/Git mutation, PR/label mutation, or tracker mutation. Name the item, branch, approved base, failed ancestry evidence, and the helper's `HUMAN_ACTION`. |
| `verification_blocked` | Stop as `reuse_verification_blocked` before mutation. Name the unavailable or ambiguous evidence and the helper's `HUMAN_ACTION`; do not report it as confirmed incompatibility. |

Only positive evidence from
`git merge-base --is-ancestor <approved-base-tip> <candidate-tip>` authorizes
reuse. Local-versus-remote ahead/behind counts are diagnostic and never replace
the approved-base decision. The runner must not automatically delete, reset,
rebase, check out, force-push, or otherwise rewrite an incompatible or
unverifiable branch. Any destructive cleanup or different recovery path
requires a separate explicit human decision.

If a spec, plan, implementation, or review-fix update would rewrite a published
workflow PR branch, stop before mutation and run
`scripts/development-workflow/workflow-branch-push-guard.sh`. Only the guard may
execute an authorized destructive PR branch update, and only after matching
trusted, single-use human authorization for the exact repository, PR, full
branch ref, action, operator, expected remote tip, and authorized new tip from
a separate GitHub `User` with repository `admin` permission. The executing
credential cannot self-authorize.

Record one of `fresh_branch`, `compatible_reuse`,
`incompatible_reuse_blocked`, or `reuse_verification_blocked` in the Work Item
Runner summary.

### Integration-branch base override (sub-items with `integration-branch:<slug>` label)

Before dispatching any creator-stage agent, check whether the item carries an `integration-branch:<slug>` label:

```bash
gh issue view <issue-number> --json labels --jq '.labels[].name | select(startswith("integration-branch:"))'
```

If the label is present:

1. **Derive the integration branch name**: `develop-<slug>` (replace `<slug>` with the value after `integration-branch:`).
   When the bounded prelude or portfolio handoff already resolved
   `BASE_BRANCH=develop` because the label was partial, mixed, missing on the
   remote, or unverifiable, do not re-adopt `develop-<slug>` silently. Preserve
   the approved base and report the prelude warning before mutation.
2. **Resolve the branch owner**. In `single_repo`, the integration branch is
   owned by the current repository. In `workflow_hub`, it is the product
   implementation base and must be checked against the selected product
   repository, not the hub repository. Hub-owned spec and plan artifacts still
   target the hub artifact base branch.
3. **Verify the branch exists on the owning remote** using
   `git ls-remote --exit-code --heads`. Exit `0` means the branch exists, exit
   `2` means it is missing, and any other non-zero status means validation
   failed:

   ```bash
   OWNING_REPO_ROOT="<current-or-selected-product-repository-root>"
   OWNING_REMOTE="origin"
   set +e
   git -C "$OWNING_REPO_ROOT" ls-remote --exit-code --heads "$OWNING_REMOTE" "develop-<slug>" >/dev/null 2>&1
   BRANCH_STATUS=$?
   set -e
   if [ "$BRANCH_STATUS" -ne 0 ] && [ "$BRANCH_STATUS" -ne 2 ]; then
     echo "WARNING: failed to verify whether develop-<slug> exists on the owning remote; skipping auto-create for this item."
     continue  # or return 1 / exit 1 depending on surrounding loop/function context
   fi
   ```

4. **If the branch does not exist** (`BRANCH_STATUS` is `2`), create and push it
   from the owning repository's default implementation branch:

	   ```bash
	   set -euo pipefail
	   OWNING_REPO_ROOT="<current-or-selected-product-repository-root>"
	   OWNING_REMOTE="origin"
	   DEFAULT_IMPLEMENTATION_BRANCH="<default-implementation-branch>"
   git -C "$OWNING_REPO_ROOT" fetch "$OWNING_REMOTE" "$DEFAULT_IMPLEMENTATION_BRANCH"
   git -C "$OWNING_REPO_ROOT" checkout -B develop-<slug> "$OWNING_REMOTE/$DEFAULT_IMPLEMENTATION_BRANCH"
   git -C "$OWNING_REPO_ROOT" push -u "$OWNING_REMOTE" develop-<slug>
   git -C "$OWNING_REPO_ROOT" switch "$DEFAULT_IMPLEMENTATION_BRANCH"
   ```

   Log: `INFO: created integration branch develop-<slug> from origin/<default-implementation-branch> for sub-item #<issue-number>.`

5. **Record the implementation base branch**: store `BASE_BRANCH=develop-<slug>`
   and pass it to stage-agent dispatch metadata. In `single_repo`, spec, plan,
   implementation, fix, and refactor PRs target `develop-<slug>`. In
   `workflow_hub`, only product implementation, fix, refactor, review, CI, merge,
   and cleanup actions use `develop-<slug>` in the selected product repository;
   hub-owned spec and plan PRs target the hub artifact base branch.

**Single-item exemption**: When the item carries no `integration-branch:*` label, skip this check. The default base branch (`develop`) applies.

### Repository-mode context declaration

Before any mutation-oriented action, resolve and state repository ownership:

- `WORKFLOW_MODE`
- artifact owner for the current stage
- selected product repository name when implementation work is product-owned
- local path or remote identity when available
- mutation target for file edits, branch creation, commits, PR creation,
  reviewer-loop execution, CI polling, and cleanup
- base branch validation target

Missing mode or explicit `single_repo` keeps the current repository as the owner
and does not require `--repo`. In `workflow_hub`, specs and plans remain
hub-owned unless a future contract says otherwise. Product implementation work
must target the selected product repository. If the selected product repository
is missing or ambiguous, stop before file mutation, branch creation, commit, or
implementation PR creation.

In `workflow_hub`, do not validate a product execution base such as `develop`
against the hub repository before product repository selection. Hub-owned spec
and plan branches use the hub artifact base branch, typically the hub
repository default branch. Product implementation branches use the selected
product repository checkout and that product repository's resolved base branch
(`BASE_BRANCH` from the run-epic scope when present, otherwise the product
entry's `default_branch`).

### Spec-Plan ordering gate

**The plan PR must never be opened before the spec PR has been merged to the integration branch.**

This gate applies whenever the spec and plan are written in the same agent run (i.e., the Work Item Runner advances from spec to plan writing without a human merge in between). The root cause is that reviewers check for the spec file on the target branch — if the spec is only on an unmerged spec branch, the plan PR fails review with "spec file not present on branch."

**Rule: when spec writing and plan writing happen in the same run:**

1. Write the plan content locally on the plan branch (the plan may be written proactively, but it must not be pushed or a PR opened yet).
2. Open the spec PR and advance it to `ready-for-human-review` following the full PR readiness chain (Step 7a, Step 7, Step 8).
3. Resolve `EXPECTED_SPEC_BASE`: in `workflow_hub`, use the hub artifact base
   branch; otherwise use `BASE_BRANCH` when present, falling back to `develop`.
4. Stop and report to the orchestrator with the following structured message:

   > Spec PR #N is `ready-for-human-review`. Plan is written and staged locally on branch `implementation-plan/<slug>`, but the plan PR will not be opened until the spec PR is confirmed merged to `<expected-spec-base>`. On the next dispatch (after spec merge is confirmed), push the plan branch and open the plan PR.

5. On the next dispatch (after spec merge is confirmed via `gh pr view <spec_pr> --json state` returning `MERGED`), push the plan branch and open the plan PR. The plan content was written in the prior run; do not regenerate it.

**Verification before opening a plan PR:**

Before calling `gh pr create` for any `implementation-plan/*` branch, confirm the spec PR is merged:

```bash
# Check whether the spec PR is merged into the expected base branch.
# EXPECTED_SPEC_BASE is the hub artifact base in workflow_hub mode; otherwise it
# is "develop" by default, or "develop-<slug>" when integration-branch:<slug> is present.
# Substitute <spec_pr_number> and <expected-base> with actual values before running:
gh pr view <spec_pr_number> --json state,baseRefName \
  --jq 'select(.state=="MERGED" and .baseRefName=="<expected-spec-base>") | "OK"'
# Expected output: OK
# If no output: the spec PR is not merged into the expected base branch — do not open the plan PR
```

If the spec PR is still `OPEN`, apply the ordering gate above and stop. If the spec PR is `CLOSED` (rejected without merge), do **not** open the plan PR and do **not** apply the ordering gate — escalate to the human, because the spec was rejected and the plan cannot proceed without a merged spec.

**Exception — Refactor items (no spec):** Items following the Refactor path (`02-generate-implementation-plan-protocol.md` without a preceding spec step) are exempt from this gate. There is no spec PR to wait for.

(When the item carries an `integration-branch:<slug>` label in `single_repo`,
"spec PR merged to the integration branch" means merged to `develop-<slug>`, not
to `develop`. In `workflow_hub`, hub-owned spec and plan PRs use the hub
artifact base instead, even when product implementation work uses
`develop-<slug>`.)

### Dependency check

Before advancing the item, check its spec's `Depends on` field. If any dependency is not yet `Merged` or `Released`, stop and report the blocked state to the human.

### Checkpoint-Resume Gate

When resuming an item after a human-checkpoint pause, and the prior run used a
dedicated item worktree, run the checkpoint-resume gate **before any
mutation** (file edit, branch switch, commit, PR update, label update, tracker
write, or merge). This closes the resume-side gap where a SendMessage or new
session starts from the main clone instead of the item's isolated worktree.

Use the executable fail-closed gate before any resumed-session mutation:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/checkpoint-resume-gate.sh \
  --item <item-id> \
  --expected-branch <branch-prefix>/<slug> \
  --expected-worktree <worktree-path> \
  --main-repo-root <main-repo-root> \
  --checkpoint-state <pending|satisfied|waived> \
  --json
```

The gate invokes the read-only worktree preflight to inspect current CWD,
current branch, and `git worktree list --porcelain`. It must not change CWD,
switch branches, create/delete worktrees, edit files, commit, push, update
tracker state, update PRs, apply labels, merge PRs, or satisfy/waive any human
checkpoint.

Handle gate results as follows:

| Result | Meaning | Required action |
| --- | --- | --- |
| `RESULT=continue` | Current CWD is already inside the expected worktree on the expected branch. | Continue the item run from the current directory. |
| `RESULT=checkpoint_pending` | Isolation is valid but the human checkpoint remains pending. | Stop for the required human decision. |
| `RESULT=stop` | Context is missing, ambiguous, detached, wrong-branch, or starts in the main clone. | Stop before mutation; start a fresh runner with the complete assignment. |

Stop output must include: item, expected branch, expected worktree when known,
target worktree when found, observed directory, observed branch when available,
failure reason, and human recovery action.

Isolation verification never satisfies, waives, clears, or otherwise modifies a
human checkpoint. A main-clone resume must stop; it must not change directory,
switch branches, or repair state automatically.

When resuming after an interrupted mutating run, inspect the item branch
history, local worktree commits, and uncommitted edits before making a new
mutation. Prefer the latest committed checkpoint that represents a completed
logical sub-part as the resume boundary. Absence of a newer checkpoint is
acceptable evidence that no completed sub-part finished after the last
checkpoint, but live branch, PR, worktree, review, CI, and tracker state still
control the next action.

---

## Step 3: Dispatch Strategy

Use the matching workflow agent / skill for the next stage when your runner supports handoff. Otherwise continue in the current session by following the referenced stage protocol directly.

**Subagent assignment by stage:**

| Stage action                | Preferred execution path                                                                                                                |
| --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| Write spec                  | `product-manager`                                                                                                                       |
| Review spec                 | Native review against `REVIEW.md` or the compatibility wrapper `01-review-spec-protocol.md`                                             |
| Write plan                  | `tech-lead`                                                                                                                             |
| Review plan                 | Native review against `REVIEW.md` or the compatibility wrapper `02-review-implementation-plan-protocol.md`                              |
| Implement feature           | `developer`                                                                                                                             |
| Review code (post-draft-PR) | `code-reviewer` agent (Claude Code: `/code-review`); for other runners use compatibility wrapper `03-review-implementation-protocol.md` |

### Worktree isolation for batch dispatch

The self-check, stage-agent handoff, worktree git discipline and Write/Edit path rules below apply to any run with a worktree assignment, in a batch or not.

**When dispatched as part of an explicit-list batch** (`BATCH_CONTEXT=true` in the handoff metadata):

1. If the handoff explicitly classifies the runner as `read_only`, do not create
   a dedicated worktree and do not mutate files, switch branches, commit, push,
   mutate PRs, change labels, or update tracker state. If a mutating action
   becomes necessary, stop and return to the Portfolio Orchestrator so the item
   can be redispatched as `mutating` with a Protocol 90 isolation manifest
   assignment.

2. **For mutating runners, create a dedicated worktree** for this item before executing any stage work. This ensures complete isolation from other Work Item Runners in the batch, including sequential fallback where the same batch contract is preserved.

3. Determine the appropriate base branch for the worktree:

   **If `BASE_BRANCH` is present in the handoff metadata** (set by the
   Portfolio Orchestrator when the item carries an `integration-branch:<slug>`
   label or by run-epic policy), use `origin/<BASE_BRANCH>` as the base for
   product implementation, fix, and refactor worktrees except for `hotfix/*`.
   In `workflow_hub`, this branch must be checked in the selected product
   repository, not in the hub repository. Hub-owned `spec/*` and
   `implementation-plan/*` worktrees ignore the product `BASE_BRANCH` and use
   `origin/<hub-artifact-base-branch>` instead.

   **If `BASE_BRANCH` is absent**, use the default table:

| Item type                     | Base branch      |
| ----------------------------- | ---------------- |
| Feature (`feature/`)          | `origin/<product-default-branch>` in `workflow_hub`, otherwise `origin/develop` |
| Refactor (`refactor/`)        | `origin/<product-default-branch>` in `workflow_hub`, otherwise `origin/develop` |
| Fast Track fix (`fix/`)       | `origin/<product-default-branch>` in `workflow_hub`, otherwise `origin/develop` |
| Hotfix (`hotfix/`)            | `origin/main`    |
| Spec (`spec/`)                | `origin/<hub-artifact-base-branch>` in `workflow_hub`, otherwise `origin/develop` |
| Plan (`implementation-plan/`) | `origin/<hub-artifact-base-branch>` in `workflow_hub`, otherwise `origin/develop` |

**Note:** Use `origin/<base>` (remote tracking) rather than local `<base>` to avoid git worktree conflicts if the local base branch is already checked out elsewhere.

4. Create the worktree at the worktree path assigned by the Protocol 90
   isolation manifest. Do not invent, shorten, or substitute a different
   `<worktree-path>` for a mutating batch dispatch. If `BATCH_CONTEXT=true`,
   the runner may mutate artifacts, and the manifest-assigned absolute worktree
   path is missing, stop before creating a worktree or mutating files and report
   the missing assignment to the Portfolio Orchestrator. Before you run
   `git worktree add`, complete the path and field check of the runner rule in
   [Worktree assignment](#worktree-assignment). The command depends on
   whether the item's branch already exists:

<!-- workflow-shell-contract: bash-zsh -->
```bash
# Fetch latest remote refs first
git fetch origin

# Case A: New item — branch does not exist yet
# <worktree-path> must be the manifest-assigned absolute path.
# --no-track is required: branching from a remote-tracking ref otherwise sets
# branch.<name>.merge to refs/heads/<base-branch>, and a later bare `git push`
# then aims at the integration branch (issue #1593).
git worktree add <worktree-path> -b <branch-prefix>/<slug> --no-track origin/<base-branch>

# Case B: Resuming item — branch exists locally
git worktree add <worktree-path> <branch-prefix>/<slug>

# Case C: Resuming item — branch exists only on remote
# No --no-track here: this branch's own remote branch is the correct upstream.
git worktree add <worktree-path> -b <branch-prefix>/<slug> origin/<branch-prefix>/<slug>

cd <worktree-path>
```

Use the pre-dispatch branch check from Step 2 (`git branch --list`, `git branch -r --list`) to determine which case applies. Case B and C are common when resuming "In Development" items, PRs with `needs-fixes`, or any item with prior work.

**Upstream verification — mandatory immediately after creating or entering the worktree**

`git worktree add -b <branch> origin/<base>` sets `branch.<branch>.merge` to
`refs/heads/<base>`, so the new branch's upstream is the **integration branch**.
Verified on git 2.50.1. Two harms follow from a later bare `git push`:

1. With the default `push.default=simple` the push is **refused** — the safe
   outcome, but the refusal is a multi-line message that RTK filtering can
   truncate to nothing, so it reads as success and the PR silently sits on a
   stale head (observed on PR #1592).
2. With `push.default=upstream` or `tracking` the push **writes feature commits
   straight onto the integration branch**, bypassing the PR path entirely.

Case B inherits whatever upstream the existing branch already carries, which may
have been set by a Case A creation before this rule existed. Assert it in every
case rather than trusting the creation path:

<!-- workflow-shell-contract: bash-zsh -->
```bash
BRANCH=$(git rev-parse --abbrev-ref HEAD)
UPSTREAM_MERGE=$(git config --get "branch.${BRANCH}.merge" || true)
UPSTREAM_REMOTE=$(git config --get "branch.${BRANCH}.remote" || true)
if [ -n "$UPSTREAM_MERGE" ] && [ "$UPSTREAM_MERGE" != "refs/heads/${BRANCH}" ]; then
  echo "STOP: guardrail 'push_verification_failed' halted this run."
  echo "Item: branch ${BRANCH} in this worktree."
  echo "Cause: it tracks ${UPSTREAM_MERGE}, not its own remote branch, so a bare"
  echo "  'git push' from here is refused or aims at the wrong branch."
  echo "Human action: run 'git branch --unset-upstream' in this worktree, then re-run"
  echo "  this verification before any push."
  exit 1
fi
# The branch name is only half the destination. A branch tracking the right
# name on the wrong remote passes the check above while a bare push lands
# somewhere the pull request will never see.
if [ -n "$UPSTREAM_REMOTE" ] && [ "$UPSTREAM_REMOTE" != "origin" ]; then
  echo "STOP: guardrail 'push_verification_failed' halted this run."
  echo "Item: branch ${BRANCH} in this worktree."
  echo "Cause: it tracks remote '${UPSTREAM_REMOTE}', not 'origin', so a bare"
  echo "  'git push' from here would not reach the pull request."
  echo "Human action: run 'git branch --unset-upstream' in this worktree, then re-run"
  echo "  this verification before any push."
  exit 1
fi
echo "Upstream verified: ${BRANCH} tracks ${UPSTREAM_REMOTE:-no remote}/${UPSTREAM_MERGE:-nothing}"
```

**Branch-context verification — mandatory immediately after entering the worktree**

After `cd <worktree-path>`, verify the active branch before doing any work. `git switch` and `git worktree add` output is filtered by RTK (the shell proxy), suppressing the confirmation message — without explicit verification the agent cannot detect a wrong-branch outcome until a commit reveals the error (the Batch 33 incident: commits landed on `fix/pr-agent-classifier-label-aware-2` instead of the intended `fix/487-stale-tracker-status-transitions`). Use `git rev-parse --abbrev-ref HEAD`, which produces a single branch-name token and is RTK-safe:

```bash
# Verify branch context — always visible even through RTK filtering:
CURRENT=$(git rev-parse --abbrev-ref HEAD)
EXPECTED="<branch-prefix>/<slug>"
if [ "$CURRENT" != "$EXPECTED" ]; then
  echo "ERROR: expected branch $EXPECTED, currently on $CURRENT. Aborting."
  exit 1
fi
echo "Branch context verified: $CURRENT"
```

**Local reviewer override continuity — verify once after entering the worktree**

`git worktree add` carries no gitignored files. Implicit private configuration
selection is confined to the current checkout; a missing, empty or product-only
local file never inherits another checkout's settings. Operators may deliberately
select a readable external source with `WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT`.
Invalid explicit selection fails without shared/default substitution. Runners
must not copy private files or inspect their contents manually.

Verify selected source identity after entering the worktree:

<!-- workflow-shell-contract: bash-zsh -->
```bash
python3 ./scripts/development-workflow/workflow-config-resolver.py review-overrides --repo-root "$(pwd -P)" \
  | grep -E '^(LOCAL_OVERRIDE_FILE|LOCAL_OVERRIDE_ORIGIN|MAIN_CLONE_LOCAL_OVERRIDE_FILE)='
```

An intentional current-checkout source reports `LOCAL_OVERRIDE_ORIGIN=checkout`;
an explicitly selected source reports `override_root`. With no local source,
file and origin are empty and shared settings apply under existing reader rules.
`MAIN_CLONE_LOCAL_OVERRIDE_FILE` is always empty compatibility metadata. Source
failures stop the operation; they are never absence. See the [consumer upgrade
guide](../integrations/runner-secret-prevention.md) for explicit selection and
minimal review-only settings. Reviewer-loop initiating-root handoffs remain
explicit; preflight pins staged readers to its validated projection.

Apply the same verification pattern any time a `git switch` or `git checkout <branch>` is issued outside the worktree-creation path (e.g., when a stage protocol's recovery step asks to switch branches):

```bash
git switch <branch>
# Verify — always visible even through RTK filtering:
CURRENT=$(git rev-parse --abbrev-ref HEAD)
if [ "$CURRENT" != "<branch>" ]; then
  echo "ERROR: expected branch <branch>, currently on $CURRENT. Aborting."
  exit 1
fi
```

**Pre-mutation isolation self-check — mandatory with a worktree assignment**

Before the first file edit, branch-changing command, commit, push, PR mutation,
tracker mutation, or stage-agent handoff, verify that the active runner context
matches the isolation assignment in the handoff, or that this runner established:

- Expected worktree path is present, absolute, and matches the resolved
  `<worktree-path>`.
- Observed directory (`pwd -P`) equals the expected worktree path or begins with
  the expected worktree path followed by `/`, and is not the main repository
  root.
- Expected branch is present and matches `git rev-parse --abbrev-ref HEAD`.
- Artifact repo root is present.
- Approved base branch is present.
- `isolation: "worktree"` is present.
- Mutation classification is `mutating` for any runner that will edit files,
  change branches, commit, push, open or update PRs, modify labels, or update
  tracker state.

`BATCH_CONTEXT` is exempt from this list: it does not decide where the agent
works, so its absence never stops an agent that has a complete assignment.

If the observed directory is outside the expected worktree path, if the runner
is in the main repo root, or if the observed branch differs from the expected
branch, stop before mutation with guardrail stop condition
`unclear_requirements`. The stop report must include the stop condition name,
item identifier, expected worktree, observed directory, expected branch,
observed branch, and the human action needed to unblock.

If there is evidence that mutation may already have occurred outside the
assigned worktree, escalate for human inspection instead of trying to repair it
automatically. Do not reset, restore, stash, commit, or delete the suspect
changes without explicit human direction.

Record the pre-mutation isolation self-check result in the Work Item Runner
terminal summary. The Portfolio Orchestrator must treat missing, failed, or
escalated isolation evidence as non-terminal for the batch item.

**Runtime CWD guard — activate immediately after entering the worktree**

After `cd <worktree-path>`, source and initialise the CWD guard. This provides runtime enforcement that catches branch-switching commands issued from the wrong directory **at execution time** rather than only at the post-agent Step 5.2 inspection:

```bash
# Derive main repo root reliably (never use --show-toplevel inside a worktree)
MAIN_REPO_ROOT="$(cd "$(git rev-parse --git-common-dir)/.." && pwd)"
WORKTREE_PATH="$(pwd -P)"

# Source the guard (path is relative to the worktree, which mirrors the main repo structure)
source "$MAIN_REPO_ROOT/scripts/development-workflow/worktree-cwd-guard.sh"
worktree_cwd_guard_init "$WORKTREE_PATH" "$MAIN_REPO_ROOT"
```

Once initialised, replace bare `git switch`, `git checkout`, `git reset`, and `git restore` calls with the guarded wrappers exported by the script: `git_switch`, `git_checkout`, `git_reset`, and `git_restore`. If a stage protocol's step calls `git checkout develop && git checkout -b <branch>`, skip it entirely (the worktree was already created on the correct branch) — but if you must call it, use the guarded wrapper so any accidental main-repo targeting is caught immediately.

The guard is **non-blocking**: it emits a `GUARDRAIL WARNING` and returns exit code 1 on a CWD violation, but does not abort the outer shell. Check the return value or `set -e` in the enclosing script to convert warnings into hard failures where appropriate.

**Guard scope limitation — Claude Code subagents**: The `source`/`worktree_cwd_guard_init` sequence above applies to the item-orchestrator's own shell session. It does **not** propagate to Claude Code subagents dispatched via the `Agent` tool — each subagent starts with an independent execution context and has no knowledge of the parent's shell environment. The guard therefore cannot intercept branch-switching commands issued inside a stage subagent. For stage subagents (e.g., `developer`, `tech-lead`), worktree discipline is enforced entirely through the handoff prompt and the agent's own system-prompt rules. See "Stage-agent handoff branch-skip requirement" below.

**Stage-agent handoff branch-skip requirement** (with a worktree assignment): When this runner works in a worktree, in a batch or not, every handoff to an agent it dispatches (`developer`, `tech-lead`, `product-manager`, a Step 7a reviewer, or any other stage agent) **must** include:

1. The literal resolved `<worktree-path>` value (e.g., `/path/to/repo/.claude/worktrees/lh-168/fix-lh-168-slug`).
2. The assignment and its supporting fields. When you work in a worktree, in a batch or not, give every agent you dispatch `isolation: "worktree"`, the resolved absolute worktree path, the expected branch and the mutation classification. Give the artifact repo root and the approved base branch too to every agent that may make changes, fixers included. Pass `BATCH_CONTEXT=true` only when this run is part of a batch; never set it to turn on the worktree limits.
3. The explicit instruction: "Your worktree `<worktree-path>` is already on branch `<branch>`. Do NOT run `git checkout develop`, `git checkout -b`, `git switch`, `git reset`, or `git restore` from the main repo root. Confirm `pwd -P` equals `<worktree-path>` or begins with `<worktree-path>/` before any git state-changing command."
4. The explicit instruction: "For substantial or multi-part mutating item work,
   commit immediately after each completed logical sub-part so interrupted runs
   have a recoverable checkpoint. Do not intentionally batch all completed
   sub-parts into one end-of-run commit. Single-step work with no meaningful
   completed intermediate checkpoint may use one final commit. Never commit
   incomplete, failing, or incoherent edits only to satisfy this requirement."

Omitting any required instruction or metadata field from the handoff is the root
cause of the branch-leak pattern where stage subagents run Protocol 03's
branching steps (`git checkout develop && git checkout -b <branch>`) from the
main repo root CWD, silently switching the main working tree to the feature
branch.

**Critical: Worktree Git Discipline** (with a worktree assignment)

**Pre-operation checklist — verify before every git state-changing command**

Before issuing any `git switch`, `git checkout`, `git checkout -b`, `git reset`, or `git restore` command, confirm both conditions below. If either check fails, do not run the command — correct the path or use the `-C` flag instead.

1. **Confirm you are operating inside the worktree, not the main repository root.**
   Run `pwd -P` and confirm the output equals `<worktree-path>` or begins with `<worktree-path>/`. If it is outside the assigned worktree, you are in the wrong directory. `cd <worktree-path>` or use `git -C <worktree-path>` before continuing.

2. **Confirm the command targets the current worktree branch, not a base branch.**
   Running `git checkout develop` (or any other base branch) inside the worktree will fail because `develop` is already checked out in the main working tree — git prevents the same branch from being checked out in two locations simultaneously. If a stage protocol's branching step says `git checkout develop && git checkout -b <branch>`, skip it entirely: the worktree was already created on the correct branch.

When operating inside a worktree, **never** run the following commands against the main repo root:

- `git switch <branch>`
- `git checkout <branch>`
- `git checkout -b <branch>`
- `git reset [--hard|--soft|--mixed] ...`
- `git restore ...`

These commands change the branch or modify files in the main working tree, breaking isolation for all concurrent agents and the human operator. Violating this rule leaves the main repo in a broken state (e.g., pointing at a feature branch) that blocks all subsequent agents and the human operator until manually corrected.

**Required alternatives:**

- Run all git operations scoped to the worktree: `cd <worktree-path> && git <command>`
- Or use the `-C` flag: `git -C <worktree-path> <command>`

Read-only inspection of the main repo is always permitted and must use `-C` without switching branches:

```bash
git -C <main-repo-root> rev-parse --abbrev-ref HEAD
```

**Optional — platform-specific: pre-tool-use hook guidance**

For runners that support pre-tool-use hooks (e.g., Claude Code), a non-blocking hook can be configured to warn when a prohibited git command is issued from the main repo root while a worktree is active. The hook should:

1. Intercept tool calls for `Bash` commands.
2. Check whether the command includes any of `switch`, `checkout`, `checkout -b`, `reset`, or `restore` as git subcommands.
3. Compare the working directory of the command against the main repo root path.
4. If the working directory matches the main repo root and the command is state-changing, emit a warning: `"GUARDRAIL WARNING: git state-changing command targeting main repo root detected while worktree is active. Use git -C <worktree-path> or cd <worktree-path> && git instead."`
5. The hook is **non-blocking** — it warns but does not abort the command. Blocking hooks can cause cascading failures when legitimate read-only commands are incorrectly matched.

This hook is advisory and not required for the guardrail to function. The Critical block above is the normative rule; this hook provides an additional safety signal for supported runners.

**Common worktree gotcha — `git rev-parse --show-toplevel` returns the worktree path, not the main repo root**

When an agent runs inside an isolated worktree (`.claude/worktrees/<branch>/`), `git rev-parse --show-toplevel` returns the _worktree_ path rather than the main repo root. Any script or agent instruction that relies on this command to locate `node_modules/`, project-level config files, or other resources installed at the main repo root will construct wrong paths.

Use `git rev-parse --git-common-dir` instead — it always points to the `.git` directory of the _main_ repo regardless of which worktree is active. Append `/..` to get the main repo root:

```bash
# Wrong — returns the worktree path when run inside an isolated worktree:
REPO_ROOT=$(git rev-parse --show-toplevel)

# Correct — always returns the main repo root, even from a worktree:
REPO_ROOT=$(git rev-parse --git-common-dir)/..
```

Apply this pattern whenever a stage agent, script, or implementation step needs to reference `node_modules/`, root-level config files, or any path that lives at the main repo root rather than in the worktree.

**Important — stage protocol compatibility**: When working inside a worktree created with this method, the stage protocol's initial branching steps (`git fetch origin`, `git checkout develop`, `git pull origin develop`, `git checkout -b ...`) are **already satisfied** by the worktree creation above. The stage agent should skip those steps and proceed directly to the implementation work. If the stage agent runs `git checkout develop` inside the worktree, it will fail because `develop` is already checked out in the main working tree and git prevents the same branch from being checked out in multiple worktrees simultaneously.

**Critical safety rule — never modify the main working tree's branch**: An agent running inside a worktree **must never** run `git checkout`, `git switch`, `git reset`, or any command that changes the checked-out branch of the **main working tree**. Violating this rule leaves the main repo in a broken state (e.g., pointing at a `worktree-agent-*` branch) that breaks subsequent operations for all other agents and for the human operator.

- All git operations must target **the current worktree only**. Never `cd` out of the worktree into the main repo root and then run branch-switching commands.
- If you need to read information from the main repo (e.g., inspect its current branch), use `git -C <main-repo-root> <command>` without switching branches, for example:

  ```bash
  git -C /path/to/main-repo rev-parse --abbrev-ref HEAD
  ```

- **Closing check, only in a batch (`BATCH_CONTEXT=true`)**. Outside a batch, do not check, switch or correct the main checkout: a person or another run may be using it. In a batch, after the item reaches a terminal condition and **before** removing the worktree, verify the main working tree is still on the expected integration branch **and has no uncommitted modifications**. This check mirrors Protocol 90 Step 5.2 — use the same four-case handling described there. Resolve the expected branch from your workflow context (typically `develop` for this template, but use whatever `integration_branch` is configured for the repo):

  ```bash
  INTEGRATION_BRANCH="<integration-branch>"  # e.g., develop (or main in repos configured that way)
  MAIN_BRANCH=$(git -C <main-repo-root> rev-parse --abbrev-ref HEAD)
  MAIN_STATUS=$(git -C <main-repo-root> status --porcelain)

  if [ "$MAIN_BRANCH" != "$INTEGRATION_BRANCH" ] && [ -z "$MAIN_STATUS" ]; then
    # Case 1: Wrong branch + clean — auto-correct and log guardrail violation
    echo "GUARDRAIL: main working tree was on '$MAIN_BRANCH' after this agent completed. Expected '$INTEGRATION_BRANCH'. Auto-correcting."
    echo "IMPORTANT: Record this as a guardrail violation in retrospective notes — the agent likely ran in the main tree instead of the worktree, or leaked a branch switch."
    git -C <main-repo-root> switch "$INTEGRATION_BRANCH"
    # Proceed normally after correction

  elif [ "$MAIN_BRANCH" != "$INTEGRATION_BRANCH" ] && [ -n "$MAIN_STATUS" ]; then
    # Case 2: Wrong branch + dirty — halt and escalate
    echo "ERROR: main working tree is on '$MAIN_BRANCH' (expected '$INTEGRATION_BRANCH') AND has uncommitted modifications."
    echo "$MAIN_STATUS"
    echo "Do not proceed. The human must inspect, discard or commit these changes, and restore the main tree to '$INTEGRATION_BRANCH' before the next dispatch."
    exit 1

  elif [ "$MAIN_BRANCH" = "$INTEGRATION_BRANCH" ] && [ -z "$MAIN_STATUS" ]; then
    # Case 3: Correct branch + clean — proceed normally
    :

  elif [ "$MAIN_BRANCH" = "$INTEGRATION_BRANCH" ] && [ -n "$MAIN_STATUS" ]; then
    # Case 4: Correct branch + dirty — halt and escalate
    echo "WARNING: main working tree is on '$INTEGRATION_BRANCH' but has uncommitted modifications:"
    echo "$MAIN_STATUS"
    echo "Possible cause: a stage agent leaked file writes outside the worktree boundary."
    echo "Do NOT commit or discard these changes without human review. Do not dispatch additional agents."
    exit 1
  fi
  ```

  For Case 1, auto-correct is safe because the tree is clean — no uncommitted work is at risk. The guardrail violation must still be logged in retrospective notes because it indicates the isolation boundary was breached (the agent likely ran in the main tree rather than the worktree, or a stage protocol issued a branch-switching command that leaked into the main tree). For Cases 2 and 4, **stop and report to the human** — the human must inspect and resolve before the next batch dispatch.

**Critical safety rule — Write and Edit paths inside a worktree**: Every `Write` and
`Edit` tool call issued within an active worktree session **must** target a path under
`<worktree-path>/...`. Any path that does NOT begin with the resolved `<worktree-path>`
value is a main-repo path — treat it as a red flag and correct it before calling the tool.

- Before calling `Write` or `Edit`, mentally verify: "Does this absolute path start with
  `<worktree-path>/`?" If not, prepend `<worktree-path>/` to the relative portion of the
  path.
- The item-orchestrator must include the resolved literal value of `<worktree-path>` in
  every stage-agent handoff (not just the first), so each agent can validate paths against
  it independently.
- Paths under `<worktree-path>/.tmp/` are within the worktree boundary and are permitted.
- This rule applies whenever the agent has a worktree assignment, in a batch or not. A run
  in the main checkout gets no reminder.

**Optional: pre-tool-use hook for WORKTREE_ROOT validation**

A pre-tool-use hook can enforce the Write/Edit path rule automatically:

1. Set the `WORKTREE_ROOT` environment variable to the resolved worktree path when
   launching the agent session.
2. In the hook, intercept `Write` and `Edit` tool calls only.
3. If `WORKTREE_ROOT` is unset, skip the check (non-worktree session — no-op).
4. If the target path does not start with `$WORKTREE_ROOT`, emit:
   `"GUARDRAIL: Write/Edit target '<path>' is outside the designated worktree
'<WORKTREE_ROOT>'. Correct the path before proceeding."`
5. The hook is **non-blocking** — it warns but does not prevent the tool call. This
   allows the agent to correct the path in subsequent calls and prevents cascading
   failures from false positives.
6. The hook must NOT intercept read-only tools (`Read`, `Glob`, `Grep`).

7. **Suggested worktree path**: `<repo-root>/.claude/worktrees/<item-id>/<branch-prefix>-<slug>` where `<item-id>` is the issue number, tracker ID, or slug.

8. After the item reaches a terminal condition, the cleanup script will remove the worktree:

```bash
# IMPORTANT: Change directory to the main repo root BEFORE deleting the worktree
cd <repo-root>
git worktree remove <worktree-path>
```

**Critical safety rule:** You **must** `cd` to the repository root or any other valid directory **before** executing `git worktree remove`. If the shell's current working directory (CWD) is inside the worktree being deleted, the directory will cease to exist immediately after `git worktree remove` completes. All subsequent bash commands will fail with "directory not found" errors, causing the orchestration to break and requiring manual intervention or agent re-delegation.

After removing the worktree, verify that the CWD is still valid by running a simple command like `pwd` before executing any further shell operations.

**When not in batch dispatch**: Worktree creation is optional only for direct
single-item runs outside a batch. A run that uses a worktree follows
[Worktree assignment](#worktree-assignment). Mutating explicit-list batch dispatch,
including sequential fallback, must use the Protocol 90 manifest-assigned
worktree path.

### Stage-role denial report and receiver contract

Before every spec, plan, implementation, fixer or review stage-role dispatch (including native and cross-runner Step 7a reviewers), include this reporting contract in the handoff. On an explicit harness tool or local-path access denial, the reached role stops its assigned action and returns `STAGE_ROLE_TOOL_OR_PATH_DENIED:` with the item, stage, owning role, known denied action or target, and known partial or uncertain state. Do not invent a target or infer a universal third-party error grammar. Do not substitute a different tool, identity, path, inline work or review to evade the denial. The item-orchestrator inspects every returned role report before subsequent mutation or completion; this contract also applies when the assigned action is a merge. Do not transfer ownership to the parent.

The item receiver evaluates established facts with `python3 "$WORKFLOW_TOOL_ROOT/scripts/development-workflow/stage-role-denial-decision.py"`, passing one JSON object on stdin. In `workflow_hub` mode, `WORKFLOW_TOOL_ROOT` is the resolved workflow-hub checkout, including when the active artifact checkout is a separate product repository. In `single_repo` mode set it to the artifact repository root. If the root or helper is unavailable, stop as a tooling failure; do not infer that a product checkout contains hub-only scripts. Set `cause` to `tool_path`, `credential`, `mixed`, `unknown`, `unreachable`, or `generic` only after the role report establishes the facts; set `mode` to `manual`, `assisted`, `delegated`, or `autonomous` (default `manual`); set boolean `review`, `readonly_stop`, `handoff_stop`, `record_available`, `uncertain`, `corrected`, `credential_corrected`, `reconciled`, `context_changed`, and `denied_again` only when known. Omitted flags are false except that an omitted `uncertain` leaves effect state unknown and must never permit a resume candidate. Set `uncertain: false` only when the action effect is established as certain. For a mixed denial, `corrected` confirms the tool/path correction and `credential_corrected` independently confirms the credential correction; both are required before the same role may resume. Do not pass raw reports, credentials, or private configuration to this decision input. For a resumable stop, provide a `handoff` object containing the `marker` value `STAGE_ROLE_TOOL_OR_PATH_DENIED`, an `item` identifier (positive GitHub issue number or a nonblank tracker, branch, or path identifier), nonblank `stage`, `role`, `action` and `state`, a positive numeric `pr` or null, and `dependencies`, a mapping of selected item identifiers to their known prerequisite identifiers. The action and other text must be redacted by the caller; the helper applies the existing diagnostic redactor as defense in depth. Nonzero exit is a failed decision, never a clean outcome. The helper emits the redacted handoff and held dependent IDs together with decision codes; it neither writes a report nor executes a retry. `durable_recorded` is always false: the receiver must write and independently verify an existing work-item or PR record before claiming durability, or return the handoff to the operator. The portfolio supervisor holds the returned direct and transitive dependent IDs and rechecks their prerequisites; it must not assume the supplied list proves dependency discovery is complete. `resume_same_role` is only a candidate: all applicable existing isolation, profile, credential, and review gates still govern. Use `unreachable`/`handoff_stop` only when the applicable profile establishes that named stop; `readonly_stop` records an independent read-only restriction without inventing a stop name.

On a confirmed stage tool/path denial, stop the affected item as `stage_role_tool_or_path_denied`, preserve existing work and PR identity and review state, and report the known facts and a concrete operator correction without secrets. When permitted, record a resumable report in the existing item or PR record with item, stage, role, denied action, known state and unblock action. If recording is unavailable, return those facts in an operator handoff and do not claim durable recording. The Work Item Runner reports the blocked item and its dependency consequences to the Portfolio Orchestrator; Protocols 90 and 95 hold dependents, while independently eligible work may continue under its own gates.

Credential/GitHub permission or token denial follows `missing_required_secret_or_permission`; an unreachable role follows the existing handoff stop. Independently established causes are all reported and all must be resolved, including any separate read-only or handoff stop. An established access refusal whose cause cannot be classified stops as `unclear_requirements`; a generic tool failure with no evidence of refusal retains its normal error contract. A confirmed denial with uncertain effects keeps the denial stop and requires live-state reconciliation before retry.

The operator corrects access or explicitly chooses an authorized context for the same owning stage role. Same-context recovery retains the profile and rechecks its gates; a changed context starts a fresh bounded run with a new dispatch-profile declaration. After correction and reconciliation, the same role resumes. One attempt may verify access; another denial stops again and requires a new correction, never an automatic retry loop. A Step 7a reviewer denial remains a failed or incomplete review gate plus this stop, not an approval, availability fallback, or `needs-fixes` solely for denial; require a fresh successful review. Pre-dispatch reviewer-unavailability fallback does not apply after a reached reviewer is denied.

**Permission-denial early exit (Work Item Runner to Portfolio Orchestrator only)**: If at any point during the run the harness responds with the known harness failure pattern — a message containing the phrase `"Permission to use"` AND a denied tool name (`Edit`, `Write`, or `Bash`) — the subagent must **immediately stop all further work** and return the following structured string to the Portfolio Orchestrator:

```
SUBAGENT_PERMISSION_DENIAL: [tool] tool denied on <denied-target>. No partial work committed. Falling back to orchestrator inline execution.
```

The `<denied-target>` field identifies what was denied and must be populated as follows:

- **`Edit` or `Write` denial**: list every denied file path as a comma-separated list of repo-relative, normalized paths, sorted lexicographically, with no duplicates and no surrounding spaces (e.g., `.claude/agents/developer.md,.cursor/agents/developer.md`). When only one path was denied, write it without a trailing comma.
- **`Bash` denial**: use the denied command pattern as reported by the harness (e.g., `Bash(gh api:*)`). There is no file path to report for a Bash denial.

This field is mandatory in all cases so the orchestrator can identify and resolve the permission gap before retrying.

**No silent workarounds — this is an absolute rule**: When `Edit` or `Write` is denied for any path (including `.claude/agents/**`, `.cursor/agents/**`, or any other file), the subagent MUST NOT use any alternative mechanism to write the same content. The following substitutions are all explicitly prohibited:

- `Bash` with `echo`, `cat`, `tee`, `printf`, `>`, or any shell redirection
- Python subprocess (`python3 -c "open(...).write(...)"` or equivalent)
- `gh api --method PUT /repos/.../contents/...` (GitHub Contents API)
- Any other indirect write path

**Rationale**: These side-channel writes bypass the canonical `Edit`/`Write` tool pipeline, which means any pre-tool-use hooks (e.g., path validation, write tracking) do not fire. They also make it impossible for the Portfolio Orchestrator to detect that a permission gap exists and perform the correct inline fallback. Silent degradation to a workaround tool is a protocol violation that erodes the orchestrator's ability to track item state reliably.

Before exiting:

- Do **not** apply any PR labels.
- Do **not** commit any partial work.
- Do **not** update the tracker status.

The Portfolio Orchestrator will handle recovery via the inline fallback described in `90-batch-orchestrate-work-protocol.md` Step 4.1.

This protocol stays scoped to one item. It may call different stage agents over time, but it must not start scanning or dispatching unrelated items.

### CHANGELOG in parallel batches

See Protocol 90 Step 3.6 for the canonical CHANGELOG strategy in parallel
batches. Normal implementation PRs write per-item fragments under
`changelog.d/`; final `CHANGELOG.md` assembly happens during Prepare Release.

### Scope Boundary Rule for Dispatched Agents

When dispatching a stage agent (creator, reviewer, or fixer), include the following explicit instruction:

> **Critical scope rule**: This item is assigned only to [ISSUE_ID]. Modify **only** files directly related to this issue. If a finding or review comment requires changes outside this issue's scope (e.g., fixing issues in unrelated modules, applying a new pattern to the broader codebase, or addressing tech debt elsewhere), do **not** implement it. Instead:
>
> 1. Note it as a separate finding
> 2. Suggest opening a new issue if appropriate
> 3. Continue with in-scope work only
>
> This is critical in parallel batch orchestration where multiple agents work concurrently. Out-of-scope changes cause merge conflicts and waste review cycles.

This rule prevents agents from making changes that affect unrelated issues and causing downstream conflicts in batch runs.

### Scratch Namespace and PR Ownership Rule for Dispatched Agents

When dispatching a stage agent, pass it a private scratch directory (the one
Protocol 90 assigned for this item in a parallel wave, otherwise a fresh
`mktemp -d`) and include this instruction (issue #1444):

> **Scratch and PR ownership rule**: Write anything outside this item's
> worktree only under `<private-scratch-dir>`, with collision-proof names that
> carry the item and process (for example `pr-body-<item>-<pid>.md`), never a
> shared generic name such as `pr-body.md`. Before every `gh pr edit`,
> `gh pr comment`, `gh pr ready`, `gh pr close`, or label change that addresses
> a PR by number, run `scripts/development-workflow/pr-ownership-guard.sh --pr
> <n> --expected-branch <item-branch>` and mutate only on exit 0. Mirror
> review-gate evidence recorded in the PR description as a PR comment too.

The Work Item Runner applies the same guard before its own PR mutations by
number for this item, with `--expected-branch` set to the item branch. See
Protocol 03 [PR Ownership Guard](./03-implement-development-protocol.md#pr-ownership-guard).

### Model Used entry after pushing to an open implementation PR

Every agent that pushes commits to an open implementation PR (`feature/*`,
`fix/*`, `refactor/*`, `hotfix/*`, `backport/hotfix/*`, and product-repository
implementation PRs) — a review fix, a CI fix, a resumed run, an inline fix by
this runner, or any dispatched fixer — adds its own `## Model Used` entry right
after the push and before the next reviewer-loop or CI-loop run:

<!-- workflow-shell-contract: bash-zsh -->
```bash
python3 -I -B scripts/development-workflow/model-used-section.py add \
  --pr "<n>" --expected-branch "<item-branch>" \
  --stage "<Review fix|CI fix|Resume>" --runner "<runner>" \
  --how-known "<reported|configured|unknown>" --model "<model-id>"
```

Choose the values, including `--how-known unknown --reason "<why>"` in place
of `--model`, per [`model-used-section.md`](../model-used-section.md). Pass
`--repo OWNER/NAME` for a product-repository PR. The helper runs the PR
Ownership Guard itself. `spec/*` and `implementation-plan/*` PRs are out of
scope until #2316.

The entry is informational. Every non-zero exit (`usage`, `unreadable`,
`gh_failed`, `ownership_refused`, `conflict`) is recorded in the Work Item
Runner summary with its `MODEL_USED_REASON` and never stops the run.

---

## Step 3.5: Pre-flight Permission Self-Check (Subagent Runs Only)

**Applies to**: Work Item Runner subagents dispatched as part of an explicit-list batch (`BATCH_CONTEXT=true`). This step is **optional but recommended** — the permission-denial early-exit in Step 3 (above) covers mid-run failures even without the self-check.

Before calling any creator-stage agent or making any file edits, perform a lightweight sanity check to verify that both `Edit` and `Bash` are accessible:

1. **Test `Edit`**: Use the `Edit` tool to create `.tmp/permission-preflight.tmp` with a single comment line (`# preflight-check`). This is the primary check — the Batch 5 incident (#160) was specifically about `Edit` being denied while `Bash` remained available.
2. **Test `Bash`**: Use `Bash` to delete the temp file:

   ```bash
   rm -f .tmp/permission-preflight.tmp
   ```

If either tool call is denied (harness responds with a permission-denied message), exit immediately before any creator-stage work:

```
SUBAGENT_PERMISSION_DENIAL: [DENIED_TOOL] tool denied on <denied-target>. No partial work committed. Falling back to orchestrator inline execution.
```

**Self-check rules**:

- Always target `.tmp/` for the self-check write (this path is gitignored).
- Clean up the temp file after the check regardless of outcome.
- Never touch tracked files during the self-check.
- After the write, run a quick sanity check to ensure no tracked file was accidentally modified:

  ```bash
  git status --porcelain
  ```

  If the output is non-empty, clean up the `.tmp/permission-preflight.tmp` artifact, emit a distinct error (`SELF_CHECK_DIRTY_WORKTREE: unexpected tracked file modifications detected — see git status output above`), and abort for human inspection. Do **not** emit `SUBAGENT_PERMISSION_DENIAL:` for this case.

If the self-check succeeds, proceed normally to the creator-stage work.

---

## Step 4: Execute and Re-evaluate

Run the next deterministic action for the selected item, then immediately re-evaluate the item state.

Expected chain:

For spec and plan PRs, the creator-stage output includes the `Document Quality
Gate` log in the draft PR description before Step 7a begins. If the log is
missing or obviously incomplete, treat the creator stage as incomplete and fix
the PR description before running reviewer readiness loops.

`creator -> draft PR opened with Document Quality Gate log when applicable -> internal review gate with all review.on_draft.runner reviewers (Step 7a) -> draft GitHub reviewer gate with review.on_draft.github -> ready-transition preflight (full loop owns conversion) -> ready GitHub reviewer phase with review.on_ready.github (Step 7) -> regression label (Step 7b, implementation PRs only) -> CI loop (Step 8) -> label readiness checklist (Step 8a) -> tracker status update (Step 8b) -> independent PR verification (Step 8c) -> wait or escalation`

After any subagent finishes, determine whether the item still has a deterministic next action:

```bash
./scripts/development-workflow/workflow-next-action.sh --branch <branch>
./scripts/development-workflow/workflow-next-action.sh --pr <number>
./scripts/development-workflow/workflow-next-action.sh --development <path>
```

Do not stop after a single creator or reviewer stage if the next action is deterministic.

---

## Step 5: Resume Rules

When work already exists, resume rather than restart.

- If a development folder already maps to `Spec Ready`, `Plan Ready`, or `In Development`, continue from that state
- If a workflow branch already exists, use `workflow-next-action.sh --branch <branch>`
- If a PR already exists, use `workflow-next-action.sh --pr <number>`
- If labels indicate `needs-fixes`, enter the fix loop instead of reopening the stage from scratch
- A resumed run that pushes to an open implementation PR adds its `Resume` entry with `model-used-section.py add` ([Model Used entry after pushing to an open implementation PR](#model-used-entry-after-pushing-to-an-open-implementation-pr))
- If a run aborts mid-turn due to model quota, stream timeout, or runner unavailability, follow [`provider-contingency-runner-failover.md`](../provider-contingency-runner-failover.md) before manually changing PR labels or restarting from scratch

The Work Item Runner owns the full control loop for this item until it reaches a terminal condition.

---

## Step 6: Notify Humans

After the selected item reaches a terminal condition, provide a concise summary:

```markdown
## Work Item Runner Summary

- Item: [identifier]
- Final state: ready for human review / waiting on human decision / blocked / escalated
- Path taken: plan written -> reviewed -> PR opened -> automated review clean -> CI green
- Next human action: merge PR / answer architecture question / unblock dependency
- Stops: [named cause, affected item, unblocking action; for `architecture_decision`, the full escalation report per [`architecture-decision-escalation.md`](../architecture-decision-escalation.md)]
- Local reviewer head evidence: LOCAL_AI_CONFIGURED=[0|1], LOCAL_AI_REVIEWED_HEAD=[sha|empty], LOCAL_AI_HEAD_CURRENT=[1|0|empty]
- Cursor dispatch profile (when a Cursor dispatch profile was declared for this run, per `integrations/cursor-dispatch-profiles.md`): profile in force at the end of the run; every profile transition that occurred, with its reason; and, under `cursor-parent-orchestrated`, which orchestration layers were absorbed and which stages were handed off
- Fleet report (only when under Fleet, per "Fleet report (sessions started by Fleet)" below): <FLEET_REPORT_LABEL>[ (<FLEET_REPORT_REASON>)][; full report kept at <FLEET_REPORT_KEPT>]

## Ground-Truth Completion Verification

[Paste the exact output from `scripts/development-workflow/item-completion-self-check.sh`.
For ready/done/waiting-on-merge/cleanup success, a non-zero helper exit is
non-terminal. For blocked or escalated states, a non-zero helper exit may be
terminal only when the failed surface is the explicit blocker; report the
expected value, observed value, and the next gate or human action required.]
```

**Retrospective suggestion (standalone runs only)**:

If this Work Item Runner was invoked **directly by a human** (i.e., `BATCH_CONTEXT` is not set or is `false`), do **not** suggest a retrospective immediately after the terminal condition summary. The work is not complete yet — the human still needs to review and merge the PR.

Instead, suggest the retrospective **after the human confirms the PR has been merged** (e.g., via `/post-merge-cleanup` or an explicit "it's merged" message). At that point, offer:

> Would you like to run a retrospective on this session's work?

If the human agrees, follow `docs/workflow/development-workflow/protocols/06-retrospective-protocol.md`. The retrospective will analyze the PRs from this item run using both GitHub data and the conversation context from this session.

**When `BATCH_CONTEXT=true`** (dispatched by the Portfolio Orchestrator): suppress the retrospective suggestion entirely. The Portfolio Orchestrator will suggest the retrospective after the full batch has been merged, not when PRs reach `ready-for-human-review`.

### Fleet report (sessions started by Fleet)

Fleet runs an agent session on an operator's machine and relays what the
agent sends to the operator's phone. A run under Fleet sends exactly one Fleet
report at its terminal condition, built from the terminal condition it already
named, with `scripts/development-workflow/fleet-report.sh`. A run that is not
under Fleet does nothing in this subsection: it sends no Fleet report, keeps
no extra copy and adds nothing to its summary.

**Start check (at run start, before Step 1).** Only the top-level run performs
it. A run with `BATCH_CONTEXT=true` and any dispatched subagent skip it and
never send a Fleet report. The run is under Fleet only when both hold:

1. Its start instructions contain Fleet's start convention, which says the
   session runs under Fleet and names its project (current wording:
   `You are running under Fleet, in the "<project>" project on this machine.`).
2. `command -v fleet` succeeds.

The structured form is available when that convention describes the JSON
report (current wording names `Agent Report v1`); otherwise the run uses the
prose form. When both checks hold, the run prints one line early in its
output, `Fleet context: project <project>, form <structured|prose>`, so the
values stay in the transcript, and uses them at its terminal condition.
Otherwise it records nothing and behaves as before. The run never infers
Fleet from an environment variable, repository configuration or the command
alone, and never passes another project. A `fleet` command that disappears
after the start check is a failed send, not a change of mode.

**Send owner.** The context that performed the start check sends, exactly
once. When `/run-item` hands the item off internally (Cursor's `/run-item` to
`item-orchestrator` handoff), the receiving subagent does not get Fleet's
start convention and sends nothing; the `/run-item` context sends the report
at the terminal condition from the Work Item Runner Summary the handoff
returns, using that summary as the full report. When Cursor cannot hand off
and `/run-item` continues in its own context, that context sends as usual.

**Row table.** The run picks exactly one row from the terminal condition it
named; a condition not in the table uses `stopped`.

| Row key | Terminal condition | State label | Needs the operator | Options allowed |
| --- | --- | --- | --- | --- |
| `done` | Delegated merge completed, cleanup and tracker verified | `Done` | No | No |
| `review` | PR ready, waiting on human review or merge | `Ready for your review` | Yes | No |
| `blocked` | Blocked by an unmet dependency | `Blocked` | Yes | No |
| `decision` | Product or architecture decision required | `Needs a decision` | Yes | Yes |
| `escalated` | Review or CI loop escalated | `Escalated` | Yes | Yes |
| `not_started` | Target could not be resolved to one item | `Not started` | Yes | No |
| `stopped` | Any other stop (guardrail, permission, risk, checkpoint), and any condition not in this table | `Stopped` | Yes | Yes |

The state is the row's label, then `: <detail>` when `detail` is given. The
report carries a blocker exactly when the row needs the operator.

**Input.** One JSON object with these keys; any other key is a problem.

| Key | Scope | Rule |
| --- | --- | --- |
| `scope` | both | `item` or `batch` |
| `row` | item | a row key from the table |
| `detail` | item | optional short detail after the state label |
| `blocker` | item | one line saying what the operator must do; given exactly when the row needs the operator |
| `options` | item | only on rows that allow options; one to three short, distinct lines |
| `recommendation` | item | only with `options`; repeats one option's text exactly |
| `reason` | both | one short line, required |
| `links` | both | GitHub pull request or issue URLs, or `{"url", "label"}` objects |
| `items` | batch | one `{"row", "blocker", "links"}` object per item (see Protocol 90 Step 6, Fleet report for the batch) |

**Fill rules** (the helper cannot check these):

- The state and the blocker come from the terminal condition the run named,
  through the row table, never re-derived from the run's prose.
- Every field is short plain operator wording, aiming at a first screen of
  about 600 characters; that target never removes a field. The detail and the
  blocker carry no internal codes (stop names, label names, script names); the
  full report keeps them. Name pull requests and issues as `<repo>#<number>`
  in text and put their URLs in `links`.
- The full report and every field are built only from the Work Item Runner
  Summary, never from environment files, credentials or values read from
  `.ai-dev-workflow.local.*`. A `possible secret` result from `check` is
  corrected by removing the credential content, never by rewording around it.
  A match on ordinary wording (for example `basic tests`, `bearer of`, a word
  starting `sk-`, or a secret-named word followed by a colon) is reworded, in
  the printed summary as well when the field is `full report`.
- Options appear only when the stop offers a real choice the run would act
  on, never invented, at most three, with the recommendation repeating one
  option.
- `links` holds this run's pull requests and issue, plus any pull request or
  issue the text names, operator-actionable ones first.
- This report is the run's one report at its terminal condition: the run
  sends no separate terminal `fleet notify` of its own. Reports that Fleet's
  start convention asks for before the terminal condition are unchanged.

**Steps.**

1. Write the full report (the Work Item Runner Summary with its Ground-Truth
   Completion Verification) to a private scratch file.
2. Write the input to a private scratch file.
3. Run `check` with `--full-report`. On `FLEET_REPORT_CHECK=invalid`, correct
   the input (and, for a `full report` problem, the full report) once from
   the `FLEET_REPORT_PROBLEM` lines and run `check` again.
4. Run `send` exactly once, whatever the last `check` said: `send` records an
   invalid input as `not_delivered` and keeps the copy, except after a
   `possible secret` match, when nothing is kept.
5. Add the `Fleet report` line to the printed summary:
   `- Fleet report: <FLEET_REPORT_LABEL>[ (<FLEET_REPORT_REASON>)][; full report kept at <FLEET_REPORT_KEPT>]`.
   When `send` printed no `FLEET_REPORT_OUTCOME` line (the helper could not
   start, for example), the line is `- Fleet report: Fleet report not
   delivered (the report helper could not run)`. Either way the run goes on
   to print its summary and finish as it would without Fleet.

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
scratch="$(mktemp -d)"
# Steps 1-2 write "$scratch/full-report.md" and "$scratch/fleet-report.json".
form="structured" # or prose, from the Fleet context line
project="example-project" # the project from the Fleet context line
check_status=0
bash scripts/development-workflow/fleet-report.sh check --input "$scratch/fleet-report.json" \
  --full-report "$scratch/full-report.md" --form "$form" || check_status=$?
# check_status 1: correct the input once and run check again (step 3).
send_status=0
send_output="$(bash scripts/development-workflow/fleet-report.sh send --input "$scratch/fleet-report.json" \
  --full-report "$scratch/full-report.md" --form "$form" --project "$project")" || send_status=$?
printf '%s\n' "$send_output"
case "$send_output" in
  *FLEET_REPORT_OUTCOME=*) ;;
  *) # No outcome (exit $send_status): record it; delivery never stops the run.
    printf '%s\n' "FLEET_REPORT_OUTCOME=not_delivered" \
      "FLEET_REPORT_LABEL=Fleet report not delivered" \
      "FLEET_REPORT_REASON=the report helper could not run" ;;
esac
```

`send` keeps the full report under `<git common dir>/workflow-fleet-reports/`
(outside version control, shared by every worktree), names that file at the
end of the report's reason (or the prose report's last line), and prints one
outcome:

| `FLEET_REPORT_OUTCOME` | `FLEET_REPORT_LABEL` | Meaning |
| --- | --- | --- |
| `structured` | `Structured report sent` | The structured report was delivered |
| `prose` | `Prose report sent` | The prose report was delivered |
| `shortened` | `Shorter report sent` | Fleet refused the first report as too long; the shorter retry was delivered |
| `not_delivered` | `Fleet report not delivered` | Every send failed; `FLEET_REPORT_REASON` says why |
| `not_applicable` | `Not under Fleet` | No project was given; nothing was sent or kept |

**Delivery never decides the outcome.** The helper's result, exit status
included, never changes the terminal condition, a gate result, a tracker
update or a merge decision. A `not_delivered` outcome needs nothing further
than the summary line.

**Line sessions.** When Fleet's start convention also asks the session to
close itself (`fleet done` or `fleet blocked`), the run sends its Fleet report
first and then follows Fleet's instructions unchanged.

---

## Step 7a: Internal Review Gate (Draft PR)

**Guardrails check — delegated review gate**: Before entering this review
handoff, check whether the effective guardrails grant delegated review authority
for this stage. Per `guardrails-enforcement.md` section 3 Gate 4:

- If the effective mode is `delegated` or `autonomous` and the stage
  `may_merge_pr` is not explicitly `false`: the runner may make the review
  decision using the review-and-fix behavior described in this step.
- Otherwise: leave the PR at its normal `ready-for-human-review` handoff — do
  not make the review decision autonomously.

**PR ownership for Steps 7a–9 (issue #1444)**: every comment, `gh pr ready`,
body edit, label change, and review-thread mutation on this item's PR in Steps
7a through 9 addresses the PR by number. Take the number only from
`gh pr view --json number` on the item branch, and run
`scripts/development-workflow/pr-ownership-guard.sh --pr <pr_number>
--expected-branch <branch_name>` (plus `--repo <owner/name>` outside
single-repo mode) immediately before each such mutation — the executable
blocks below include it, and prose instructions such as "post via
`gh pr comment`" carry the same requirement. A non-zero exit is a stop before
mutation. Pass the same private scratch directory rule to every stage agent
(see "Scratch Namespace and PR Ownership Rule for Dispatched Agents").

Run this step immediately after opening a draft PR, and again after any push that addresses internal-review findings. Sync with the base branch first (next section). Then, before any reviewer or design dispatch, resolve availability and apply policy. Only a proceed verdict permits the draft-state pre-check, Design Review Gate, and configured-reviewer dispatch below; a blocking result dispatches no reviewer, including `design-reviewer`.

### Base sync (before the gate runs)

The gate's verdict binds to one commit. A merge from the base branch after
`APPROVED` moves the head, the freshness guard refuses the old verdict, and the
whole gate runs again. So bring the branch up to date **before** the gate runs.

At the start of every full Step 7a run (the first one, and each restart from
the beginning), with a clean working tree on the item branch, sync with the
PR's own base branch (`develop`, `develop-<slug>`, or `main` for a hotfix).
Run the block from the checkout of the repository that owns the PR. Outside
single-repo mode, also pass `--repo <owner/name>` to the ownership guard and to
`gh pr view`:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
./scripts/development-workflow/pr-ownership-guard.sh --pr <pr_number> --expected-branch <branch_name> || exit 1
BASE_BRANCH=$(gh pr view <pr_number> --json baseRefName --jq '.baseRefName')
[ -n "$BASE_BRANCH" ] || { echo "ERROR: could not read the PR base branch." >&2; exit 1; }
[ "$(git rev-parse --abbrev-ref HEAD)" = "<branch_name>" ] || { echo "ERROR: this checkout is not on <branch_name>." >&2; exit 1; }
git diff --quiet HEAD -- || { echo "ERROR: uncommitted changes; commit them before the base sync." >&2; exit 1; }
git fetch origin "+refs/heads/${BASE_BRANCH}:refs/remotes/origin/${BASE_BRANCH}"
if git merge-base --is-ancestor "origin/${BASE_BRANCH}" HEAD; then
  echo "Base sync: already up to date with origin/${BASE_BRANCH}"
else
  git merge --no-edit "origin/${BASE_BRANCH}"
  echo "Base sync: merged origin/${BASE_BRANCH}; re-verify, then push"
fi
```

- **Merged cleanly**: re-run the checks the change needs, push, then start the
  gate at the new head. Use the push step of the protocol and path that opened
  the PR, under the same guardrails as any other push to the branch, and confirm
  that the remote head matches the local one.
- **Conflict**: resolve it on the item branch when the resolution is clear, then
  continue as above. Otherwise run `git merge --abort`, stop, and report the
  conflicting files.
- **Never** rebase or force-push to sync.
- The sync is an ordinary branch update, not a review dispatch. It stays on the
  branch even when the availability check below then blocks the gate.
- **Do not sync in the middle of a run**: not between Pass 1 and Pass 2, and not
  before a Pass 2-only restart under the trivial-fix skip rule. Pass 1 never
  reviewed the incoming base changes, so its approval would not cover them.

After `APPROVED`, do not merge the base branch only because it moved. Merge it
only when the PR needs it: a merge conflict, a required up-to-date branch, or a
CI failure already fixed on the base. Step 7a must then run again at the new
head. That refusal is intended, because the merged result was never reviewed;
do not use `MECHANICAL_DELTA:` to avoid it.

### Determining which reviewers to run

The only configuration resolution for Step 7a is the bounded availability
helper. Run it on every cycle, before dispatch, passing the actual driving
session kind (`claude`, `cursor`, `codex`, `dsh`, or `unknown`), never a value inferred
from PATH, the reviewer list, or `WORKFLOW_RUNNER_KIND`. There is no independent `review-effective` or `review-overrides` call before this helper. Its bounded entry includes configuration parsing; never prepend an unbounded parser invocation. A stalled parser is verified by smoke Step 16.

The strict `review-effective` and `review-github-effective` readers, complete
selected-private validation and review projection share the dependency-free
strict framework reader in `workflow-config-resolver.py`. They do not require
PyYAML or install packages. Provider-specific configuration checks, including
CodeRabbit's own configuration reader, retain their separate prerequisites.

The same strict reader validates the entire captured source before field/schema
selection; there is no third-party syntax delegate or parallel validation grammar.
YAML 1.1 line-break semantics apply: raw NEL/U+2028/U+2029 are line breaks, not
ordinary scalar whitespace. ASCII spaces and tabs separate nodes; indentation
uses spaces. Supported quoted/interior indicators remain literal values.
The supported workflow subset excludes tags, anchors, aliases, directives,
document markers, complex/quoted mapping keys, multiline scalars and multiline
flow collections. Duplicate mapping keys and unsupported syntax fail closed.
Review-specific conversion and shape restrictions are separate: the modern
review profile rejects non-empty flow mappings, while complete-source syntax
validation accepts supported unrelated flow mappings. Only
`null`/`Null`/`NULL`/`~` and empty plain values are null, and only
`true`/`True`/`TRUE` or `false`/`False`/`FALSE` are booleans; quoted values stay
strings. Numeric conversion limits produce metadata-only unreadable-config
diagnostics. Modern readers retain their structured malformed/unreadable reports.

Legacy field extraction retains its existing semantics. A selected private
source is validated in full by that same strict reader before any legacy field
is read, including non-review commands and CodeRabbit policy selection.
Malformed selected YAML is a source failure: legacy and Bash list commands exit
`2`, never substitute shared/default policy, and emit only safe error type,
line, column and known-key metadata. Missing/empty private sources and shared-only
legacy commands remain dependency-free. Syntax validation and reviewer schema
selection remain separate contracts.


The resolver accepts the transition-release `review.internal_reviewers` alias
when `review.on_draft.runner` is absent in that file. An explicitly present modern
key takes precedence, including empty or malformed values. Resolve each file's
reviewer key before applying local-over-shared precedence; an alias must never
turn configured reviewers into an absent-list fallback.

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/resolve-reviewer-availability.sh \
  --repo-root <artifact-repo-root> --owner <target-owner> --repo <target-repo> \
  --runner-kind <actual-driving-session-kind>
```

Supported reviewer values are `claude`, `cursor`, `codex`, `dsh` (local-runtime), and
`coderabbit`, `codex-github` (hosted-service). If no list is defined, the
helper selects `codex` by default, independently of the driving runner. An
explicit non-empty `review.on_draft.runner` list (or its supported legacy alias)
keeps precedence. This changes the resolver default, not existing configured
lists. Consume reviewer
names only from its indexed `REVIEWER_N_*` fields; aggregate lists are
display-only and must never be split or `eval`ed. The helper reports local
override state and `override-excluded` records, which are deliberate omissions
and never unreachability warnings.

On exit `0`, dispatch each indexed reachable reviewer, in configured order, only after applying the returned `OUTCOME`. Never dispatch unreachable or override-excluded records. When
`FALLBACK_APPLIED=true`, still dispatch only the indexed Reachable records,
exactly once per pass; never infer a reviewer from the driving session.
`FALLBACK_REASON=default-codex` identifies default selection;
`FALLBACK_REASON=primary-unavailable` identifies an explicitly authorized
pre-dispatch substitution. No reviewer is dispatched until the resolver returns and the
policy has been applied; a verdict from an earlier cycle is never reused.
The invocation passes `--runner-kind <actual-driving-session-kind>` and is
never a value inferred from PATH, the reviewer list, or inherited environment.

### Runtime-availability check

Availability follows capability at the moment of the run. A matching driving
runner is sufficient positive evidence; it never makes another reviewer
unreachable. The helper finishes within its fixed ten-second budget and emits
`reachable`, `unreachable`, or `override-excluded`, with reasons
`runtime-absent`, `prerequisite-missing`, `check-inconclusive`, or
`value-not-supported` and a remedy for every unreachable entry. Determination
is read-only: do not review, post a comment, alter the PR, install software, or
substitute a reviewer while it runs. Do not provision services or write tracked files. This interval starts at helper entry and ends at helper return; reporting and draft-state recovery are allowed only after determination.

| Reason | Remedy |
| --- | --- |
| `runtime-absent` | Install the reviewer's runtime on this machine, or remove the reviewer from review.on_draft.runner in .ai-dev-workflow.local.yaml. |
| `prerequisite-missing` | Install or enable the review service for this repository, or remove the reviewer from review.on_draft.runner in .ai-dev-workflow.local.yaml. |
| `check-inconclusive` | Use the remedy for the actual failing probe context below. |
| `value-not-supported` | Correct the known reviewer-list key and retry. |

Inconclusive remedies use an explicit internal probe context, not the reviewer
name or free-text detail. The four reason values and output keys stay unchanged.
An unstarted probe uses `budget`; CodeRabbit parsing and dependency failures
never receive hosted-activity guidance, and local runtime failures never receive
CodeRabbit or gh setup guidance.

| Probe context | Inconclusive remedy |
| --- | --- |
| `local-runtime` | Run the local runtime --version command named in the detail; repair or update that runtime, then re-run the gate. |
| `coderabbit-config` | Repair the known configuration key using its safe error type and locators, then re-run the gate. |
| `coderabbit-dependency` | Install PyYAML==6.0.2 for the python3 used by the gate, then re-run the gate. |
| `coderabbit-parser` | Run the CodeRabbit configuration check with the gate python3 to diagnose the execution failure or timeout, then re-run the gate. |
| `hosted-activity` | Check gh authentication and repository issue-comment access, inspect the reported activity coverage or API error, then re-run the gate. |
| `budget` | Re-run the gate when the environment is responsive; diagnose earlier slow probes if the availability budget is exhausted again. |

Hosted-service availability is decided at runtime from whether the service is
installed and reachable. Where the service is not installed and reachable it is
unavailable with a named reason. The repository-activity signal used for
`coderabbit` and `codex-github` is an accepted proxy, not proof of that source
condition: historical activity can be a false Reachable after removal, while a
new or review-only installation can be false Unreachable. Decision 8 waives
literal verification of both directions for this implementation. A reviewer
that then fails, errors, times out, or has no verdict is a review failure under
either policy, never an unreachability reclassification.

<!-- step7a-codex-github-availability:start -->
`codex-github` needs no local Codex runtime, so no driving runner is inherently barred. Its bounded repository-activity proxy reports `prerequisite-missing` for no bot activity on a complete short page and `check-inconclusive` for a full unmatched page. Post-dispatch errors remain review failures, never unavailable reclassification.
<!-- step7a-codex-github-availability:end -->

#### Policy resolution

Consume the helper's resolved policy and outcome; do not re-read configuration.
The helper resolves repository defaults and the machine-local override once,
validates policy before evaluating the reviewer list, then classifies capability
and applies policy. Absent, null, bare, or empty policy means `warn` with
`POLICY_SOURCE=default`. A non-empty unsupported string blocks before list
fallback; a non-scalar policy or unreadable config file is `policy-unreadable`.
An absent or empty effective list selects the default `codex` reviewer;
a malformed non-list or list with non-string members never falls back.

The fixed external ceiling is ten seconds, with an eight-second internal budget
including configuration resolution and probe cleanup. Configuration gets at
most two seconds, each local probe at most three, and each hosted check at most
four, clamped to the remaining global budget. Native positive evidence and
unsupported-value classification still apply after budget exhaustion. Linux probes run under a Python child subreaper with a separate probe process group, so killed descendants are reaped even when container PID 1 does not reap them. The inner deadline reserves cleanup time; the outer watchdog still bounds an unresponsive supervisor. An
unstarted bounded probe is `check-inconclusive`. A config timeout reports
`config-resolution-inconclusive`, with both input states `not-evaluated` and
zero reviewer records. Exit `2` means invocation/execution failure and provides
no policy verdict.

For hosted checks, `gh` absence, authentication failure, transport error, invalid
response, or timeout is `check-inconclusive`. There is no authentication preflight.
One bounded GET reads the newest repository issue comments with
`per_page=100&sort=created&direction=desc`. A bot match is positive proxy evidence;
a full unmatched page is incomplete (`check-inconclusive`), and a short unmatched
page is `prerequisite-missing`. CodeRabbit additionally requires
`reviews.auto_review.enabled: true`; its login is `coderabbitai[bot]`.
CodeRabbit configuration validation requires PyYAML (the existing CI pin is
`6.0.2`) in the gate's `python3`. A missing parser is `check-inconclusive` with
installation guidance; the probe never installs it. The whole document is
parsed with a safe loader, rejecting syntax errors, unsafe tags, and duplicate
explicit keys while permitting merge defaults with explicit overrides. Boolean
settings accept `true`/`True`/`TRUE` and `false`/`False`/`FALSE`; quoted values,
numbers, and YAML 1.1 `yes`/`no`/`on`/`off` remain nonbooleans.
An unreadable or rejected `.coderabbit.yaml` produces `check-inconclusive` with
the read or syntax error and a remedy to repair that file; a missing file or a
readable disabled setting is `prerequisite-missing`. An enablement-probe timeout
remains `check-inconclusive` with execution guidance. These reviewer records
follow the same resolved availability policy as other probe results.
`codex-github` uses `CODEX_GITHUB_BOT_LOGIN` or
`chatgpt-codex-connector[bot]`. Matching accepts the optional `[bot]` suffix.
Neither reviewer is classified unavailable because the PR is draft.

To override the policy locally without changing shared config, prefer
`.ai-dev-workflow.local.yaml`:

```yaml
review:
  on_draft:
    runner:
      - cursor
  internal_reviewers_unavailable_policy: warn
```

Allowed values: `warn` (default), `fail-if-any-unavailable`.

| Condition                                                 | Policy                    | Action                                                                                                                                                                                                                                                                                           |
| --------------------------------------------------------- | ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Policy unreadable                                         | Any                       | **Hard-fail** with `BLOCK_CAUSE=policy-unreadable`; dispatch nobody and restore an already-ready PR to draft. |
| Policy unsupported                                        | Any                       | **Hard-fail** with `BLOCK_CAUSE=policy-unsupported`; dispatch nobody and restore an already-ready PR to draft. |
| Reviewer list malformed                                   | Any                       | **Hard-fail** with `BLOCK_CAUSE=list-malformed`; dispatch nobody and restore an already-ready PR to draft. |
| Config resolution timed out | Any | **Hard-fail** with `BLOCK_CAUSE=config-resolution-inconclusive`; do not evaluate the list or dispatch. |
| Fallback setting malformed | Any | **Hard-fail** with `BLOCK_CAUSE=fallback-malformed`; dispatch nobody. |
| No effective configured list | Any | Determine availability of the default `codex` reviewer, including when the driving runner is unknown. |
| Zero primary reviewers reachable, all reasons are `runtime-absent` or `prerequisite-missing`, explicit fallback is configured and was not already a primary | `warn` | Determine availability of that fallback within the same budget. Proceed with it only if Reachable; record `FALLBACK_REASON=primary-unavailable` and the original unavailable records. |
| Zero reviewers reachable after any eligible explicit fallback | Any                       | **Hard-fail** — post the Step 7a summary comment (as error/blocked comment per Use Case 2) and stop. Do NOT call `gh pr ready`. Escalate to human.                                                                                                                                               |
| One or more reviewers unreachable, at least one reachable | `warn` (default)          | Post the reason-and-remedy warning, record each as `skipped (unreachable)`, then proceed with the reachable subset.                                                                                                                        |
| Any reviewer unreachable                                  | `fail-if-any-unavailable` | **Hard-fail** — same outcome as zero-reachable (no reviewers dispatched, PR stays draft, escalate to human) even when some reviewers are reachable. Post the Step 7a summary comment using the hard-fail comment format **Case B** below and stop. Do NOT call `gh pr ready`. Escalate to human. |
| All reviewers reachable                                   | Any                       | Proceed normally — no warning comment, no deviation from the existing flow.                                                                                                                                                                                                                      |

#### Explicit fallback before dispatch

`review.on_draft.fallback_runner` is an optional scalar naming one local-runtime
reviewer: `claude`, `cursor`, `codex`, or `dsh`. It is disabled by default.
The selected local file overrides the shared setting; an explicit local null or
empty string disables a shared fallback. Other types and values fail closed
without printing the rejected value. The validated review-only worktree
projection preserves this setting; no private file is copied wholesale.

For example, an operator can configure this in the shared manifest or an
explicitly selected local override:

```yaml
review:
  on_draft:
    runner: [codex]
    fallback_runner: claude
```

The fallback is considered only when no primary reviewer is Reachable and every
primary failure proves absence (`runtime-absent` or `prerequisite-missing`).
It is never an additional reviewer for a partially reachable primary list, never
retries a primary, and never circumvents `fail-if-any-unavailable`. A malformed
list, unsupported reviewer, or inconclusive probe (including a probe not started
after budget exhaustion) grants no substitution authority. The fallback probe shares the existing aggregate
availability budget and may itself block.

The helper emits `FALLBACK_RUNNER`, `FALLBACK_CONFIG_STATE`, and
`FALLBACK_CONFIG_SOURCE`, plus the indexed primary and attempted fallback records.
When substitution succeeds, post the reduced-coverage warning before dispatch,
then review with the Reachable fallback and record it in the Step 7a summary.
Default selection also produces an indexed `codex` record and is subject to the
same availability checks; it does not approve a review by itself.

Availability is not an authentication or subscription guarantee: a successful
`--version` probe establishes runtime presence only. Once any review has been
dispatched, a provider access error, non-zero exit, timeout, permission denial,
or missing verdict remains a review failure. Do not reclassify it as unavailable,
retry another provider, or reuse an earlier verdict. In particular, a subscription
error returned by Claude after dispatch does not activate this fallback.

#### Warning comment format (one or more unreachable, `warn` policy)

Post via `gh pr comment` only when `OUTCOME=proceeded-reduced`, after determination and before dispatching any reviewer. Use indexed names, reasons, and remedies to render each unreachable reviewer and the reachable subset; never name runner context or include override-excluded records in this warning. Use the following wording for each unreachable reviewer:

> `WARNING: internal_reviewer '<reviewer>' unreachable — <reason-display-label>. Remedy: <remedy>. Only '<reachable-list>' will run in this Step 7a cycle. Reviewer coverage is reduced from <total> to <reachable-count>.`

Example when the Codex runtime is absent and the configured list is
`review.on_draft.runner: [claude, codex]`:

> `WARNING: internal_reviewer 'codex' unreachable — runtime absent. Remedy: Install the reviewer's runtime on this machine, or remove the reviewer from review.on_draft.runner in .ai-dev-workflow.local.yaml. Only 'claude' will run in this Step 7a cycle. Reviewer coverage is reduced from 2 to 1.`

#### Hard-fail comment format

Post via `gh pr comment`. This comment doubles as the BR-7 mandatory Step 7a summary comment in the hard-fail case. Use the appropriate template based on the hard-fail condition:

**Case A — Zero reviewers reachable (any policy):**

> `Step 7a BLOCKED: BLOCK_CAUSE=zero-reachable. Effective reviewer set: none. Reachable: []. Unreachable: [<reviewer> (<reason-display-label>; Remedy: <remedy>), ...]. Verdict: hard-fail. Local override: <local-override-state>. To unblock: make the missing runtime or prerequisite available, correct the configured value, or narrow 'review.on_draft.runner' via .ai-dev-workflow.local.yaml.`

Render `<local-override-state>` directly from `LOCAL_OVERRIDE_STATE`, without
reconstructing it from legacy reader fields. It is `none`, an applied override
path and origin, or a present-but-unpropagated path diagnostic. Investigate an
unpropagated override from the artifact worktree before treating it as final.

**Case B — `fail-if-any-unavailable` policy triggered (one or more reviewers unreachable, but at least one was reachable):**

> `Step 7a BLOCKED: BLOCK_CAUSE=policy-forbids-reduced-coverage. No reviewers were dispatched. Reachable: [<reachable-list>]. Unreachable: [<reviewer> (<reason-display-label>; Remedy: <remedy>), ...]. Verdict: hard-fail. Local override: <local-override-state>. To unblock: make a runtime available, set the policy to 'warn', or narrow the local list.`

**Case C — blocking configuration input or resolver failure:** report
`BLOCK_CAUSE` (`policy-unreadable`, `policy-unsupported`, `list-malformed`,
`fallback-malformed`, or `config-resolution-inconclusive`), `POLICY_STATE`,
`POLICY_SOURCE`, the exact `POLICY_INPUT` for an unsupported value, and
`UNREADABLE_FILE` / `UNREADABLE_DETAIL` for unreadable input. For a malformed
list, name `CONFIG_LIST_SOURCE` and its malformed state. Explain the corrective
action without guessing classifications for entries that were not evaluated.
For exit `2`, report `availability-resolver-failed`, exit status, and stderr;
there is no returned policy verdict to invent.

Every configured reviewer with its verdict is included in each hard-fail report.
Use the available indexed records, including Reachable and Excluded by override
records; state that none was dispatched. Include each Unreachable record's named
reason and remedy, `BLOCK_CAUSE`, and `LOCAL_OVERRIDE_STATE`. When policy caused
the block, explicitly name that policy (Case B names
`fail-if-any-unavailable`); do not attribute a block to runner identity. When
input validation precluded classification, state `not-evaluated` rather than
claiming no reviewers were configured.

Treat helper exit `1` and exit `2` (`availability-resolver-failed`) alike:
dispatch nobody, never convert to ready, and escalate. After determination, read
current draft state. If already ready, run `gh pr ready <pr_number> --undo`, then
verify `isDraft: true` before completing the block report. If restoration or
verification fails, escalate as `missing_required_secret_or_permission` and do
not claim the PR is draft. A PR that was draft remains draft. Post the hard-fail
summary only after this recovery attempt, including any recovery failure.

After a proceed verdict, if a Reachable `coderabbit` is selected, read the PR's
draft state and `.coderabbit.yaml` `reviews.auto_review.drafts` setting. Convert
with `gh pr ready <pr_number>` only if needed, when that setting is `false` or absent; when
it is `true`, preserve the draft state until normal approval. Verify non-draft
state before its dispatch only on the conversion path. This conversion occurs after availability
and policy but before dispatch; it is a CodeRabbit draft-eligibility precondition,
not availability evidence. Other reviewer paths retain conversion after approval.
A conversion/verification failure escalates as `missing_required_secret_or_permission`
and dispatches nobody. The CodeRabbit exception below never applies on a block.

### Draft-state pre-check (after availability, before dispatch)

Do not read configuration or mutate PR state before the availability helper has
returned a proceed verdict. Its indexed reviewer records are the sole source for
reviewer selection in this check. This keeps configuration resolution within the bounded availability
window and leaves a blocked draft PR draft.
There is no independent `review-effective` or `review-overrides` call.

After a proceed verdict, check draft state with `gh pr view <pr_number> --json
isDraft --jq '.isDraft'`. If it is draft and the indexed records select a
Reachable `coderabbit` reviewer for dispatch, read only
`.coderabbit.yaml`'s `reviews.auto_review.drafts` setting. Convert immediately
before dispatch when it is `false` or absent; preserve draft state when it is
`true`. An Unreachable or Excluded by override record never triggers conversion:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
./scripts/development-workflow/pr-ownership-guard.sh --pr <pr_number> --expected-branch <branch_name> || exit 1
gh pr ready <pr_number>
```

Post this explanation:

> `INFO: PR converted from draft to non-draft before Step 7a internal review. Reason: CodeRabbit is configured as an internal reviewer and '.coderabbit.yaml' sets 'auto_review.drafts: false' — CodeRabbit silently skips draft PRs. Converting now to ensure full reviewer coverage.`

**Why this matters**: CodeRabbit (and similar tools) configured with
`auto_review.drafts: false` do not post any skip notice when they bypass a draft
PR. That behavior is useful when CodeRabbit is intentionally configured as an
a ready-phase reviewer, because it lets the draft GitHub gate clear first. It is
unsafe when CodeRabbit is configured as a Step 7a runner reviewer, because the
internal review gate would silently pass with reduced coverage.

**Reviewer-to-draft-restriction mapping**:

| Reviewer     | Skips draft PRs when...                                                     |
| ------------ | --------------------------------------------------------------------------- |
| `coderabbit` | `.coderabbit.yaml` has `reviews.auto_review.drafts: false` (the default)    |
| `claude`     | Never — Claude Code agents always review regardless of draft state          |
| `codex`      | Never — Codex skill reviewers always review regardless of draft state       |
| `dsh`        | Never — DSH skill reviewers always review regardless of draft state         |

Read `.coderabbit.yaml` as YAML and select only the root
`reviews.auto_review.drafts` field; similarly named keys or instruction text do
not determine eligibility. If the file or field is absent, CodeRabbit defaults
to `drafts: false`. A boolean `true` permits draft review, while boolean `false`
requires conversion. If the file cannot be read or the field is not a boolean,
stop before conversion and report the draft-eligibility error; do not guess or
reclassify the reviewer as unreachable.

**Important**: `auto_review.drafts: false` is not an unreachability condition.
The availability decision happens first; this conversion guarantees eligibility
before dispatch only on the proceed path.

If the PR is **not** in draft state, skip this pre-check entirely and proceed to the Design Review Gate.

### Design Review Gate (implementation PRs only)

This gate applies only to PRs on `feature/*`, `fix/*`, `refactor/*`, and `hotfix/*` branches (BR-1). It is skipped entirely for `spec/*` and `implementation-plan/*` branches — proceed directly to "Reviewer dispatch map" for those PR types.

#### Declared states (opted-in repositories)

This subsection decides, before frontend-file detection, whether the design
review works from the item's declared screen states. It changes nothing in a
repository that is not opted in to the
[HTML Mockup Framework](../mockup-framework.md): such a repository goes
straight to "Frontend-file detection" and Paths A, B and C below, as written.
`BR<n>` and `D<n>` without a hyphen in this subsection are the business rules
and decisions of the spec of issue #2213, which introduced it; `BR-<n>` are
this gate's own.

**Design review surface per runner.** Claude Code and Cursor: the
`design-reviewer` agent (`.claude/agents/design-reviewer.md`,
`.cursor/agents/design-reviewer.md`). Codex and DSH: the
`workflow-design-reviewer` skill
(`.codex/skills/workflow-design-reviewer/SKILL.md`), which acts only when the
design block is present and does nothing in a repository without it.

**Routing.** Read the opt-in of the item's artifact repository with
`workflow_design_opt_in` (from `scripts/development-workflow/workflow-lib.sh`)
before frontend-file detection. "Item documents" are `1_<slug>_specs.md` and
`2_<slug>_implementation-plan.md` in the item's development folder, the one
Protocol 03 reads. Rows are evaluated in order; the first match decides:

| # | Opt-in outcome | Item documents | Frontend files changed | Runner action |
| --- | --- | --- | --- | --- |
| G1 | Not opted in | Any | None | Path A, unchanged: no review, no comment |
| G2 | Not opted in | Any | One or more | Paths B and C, unchanged. On Codex and DSH the surface is the `workflow-design-reviewer` skill, which does nothing there: no comment, and the runner continues to "Reviewer dispatch map" |
| G3 | Invalid configuration | Any | Any | Invoke the design review surface; it posts Blocked (decision table row 2) |
| G4 | Opted in | Neither a spec nor a plan (Fast Track) | None | Path A, unchanged (BR11) |
| G5 | Opted in | Neither a spec nor a plan (Fast Track) | One or more | Paths B and C, unchanged (BR11) |
| G6 | Opted in | A spec, a plan, or both | Any | Invoke the design review surface with the spec and plan paths, even when no frontend file changed (D8). The surface applies decision table rows 3 to 8 |
| G7 | The opt-in read fails (any non-zero exit, or no `DESIGN_OPT_IN` line) | Any | Any | Stop the gate. Fix the call and run the gate again, or escalate to a human when it cannot be fixed; never read the failure as Not opted in. No reviewer is dispatched meanwhile |

Before any row lets the PR proceed (G1 to G6, Path A, `No review`, Fast
Track), the runner reads the latest `## Design Review Summary` comment on the
PR whose verdict is not `Skipped`. When it is `Blocked` or `Needs Revision`,
the hold stays, whichever row matched now. A PR with no such comment proceeds
as the row says.

G6 includes an item that states no screen is affected (decision table row 4).
The surface then reviews as today when frontend files changed. When none
changed, it posts no comment and returns `No review`, and the runner
continues as in Path A.

**Invocation inputs and verdict parsing.** Whenever a row invokes the design
review surface (G2, G3, G5, G6), the runner passes, besides Path B's inputs,
`ARTIFACT_REPO_ROOT` (the item's artifact repository root), `ITEM_SPEC` and
`ITEM_PLAN` (a path, or `none` for each), and `ITEM_RUNBOOK` (the smoke runbook
the plan links, or `none`). When the runbook names several applications, the
runner also states the preview of each one by name, when it has it.
`FRONTEND_FILES` may be empty under G6. The surface's own opt-in read then reads the same repository the runner
read. The runner handles the result with the Path B verdict table below,
whichever row invoked the surface.

**Reading the declared set.** The design review surface reads the declared
set this way:

1. **Commit (BR2).** Read at the implementation PR's head when the artifact
   repository holds the PR. Otherwise read at the current head of the
   artifact base branch, for example a hub's artifact base in `workflow_hub`
   mode.
2. **Checks.** Run `design-reference-check.sh spec <spec>` when the item has a
   spec, and `design-reference-check.sh plan <plan>` when it has a plan. Each
   check must answer No screens affected or All references resolve. Any other
   outcome, any exit 2, or a check that cannot run at that commit is BR3's
   case: Blocked (decision table row 3).
3. **Currency.** A result counts only when its `CHECKED_HEAD` is the step-1
   commit and `CHECKED_CLEAN=true`. Otherwise the reference check could not
   run at that commit, which is BR3's case. Never reuse a result recorded for
   another commit; the action named is to run the review from a clean
   checkout of that commit.
4. **Declared set.** The `DECLARATION_<n>` lines of the spec check, or of the
   plan check for a refactor plan (no spec). Each line is
   `<mockup> <screen_id> <state_id or whole screen>`.
5. **Viewports.** For each mockup, read `viewports` (id, width, height) and
   `frame` from `<design root><mockup>/mockup-manifest.js`, where the design
   root is the opt-in's `DESIGN_ROOT`.

**Opening a declared state.** The address with `chrome=off`, one opening per
declared viewport, the reached rule and the same-size rule are stated once in
[Protocol 04 §3b](04-smoke-test-protocol.md#3b-declared-state-steps-opted-in-repositories);
the design review follows them unchanged. The conformance check of
[Implementation conformance](../mockup-framework.md#implementation-conformance)
runs on both open pages before the comparison by eye; in a case it covers, its
result and consumer tables prevail over any earlier sentence, here included.
No pixel threshold or image difference is used, and the conformance check never
decides how the screen looks. Today's console-error and accessibility checks
run on every implementation page opened (BR13).

**Which copy of the check runs.** The reader shares a process with the
signed-in session, so the review runs the helper from a base branch, never from
the pull request head. It exports the whole `scripts/development-workflow/`
folder to its private directory, because the helper calls its sibling scripts.
The branch is the pull request's base when that repository holds the workflow
scripts, and the hub's artifact base branch for a product pull request in
`workflow_hub` mode. Documents, manifest and tokens are still read at the
commit of BR2. When that branch has no helper yet, the result is row 11, unless
an earlier result row applies.

**Design review decision table.** Applies when the Work Item Runner reaches
the design review gate of an implementation pull request. Rows are evaluated
in order; the first match decides. "Declared set" is the item's declarations
read per BR2.

| # | Opt-in outcome | Declared set | Design side | Implementation side | Verdict | Required next action |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Not opted in | Not read | — | — | As today (Approved, Needs Revision or Skipped; no review when no frontend file changed); the Codex and DSH surface does nothing (D7) | As today |
| 2 | Invalid configuration | Not read | — | — | Blocked | Fix the design block; rerun the review |
| 3 | Opted in | The item has a spec or a plan, and its section is missing, contradictory, any declaration broken, any other result than No screens affected or All references resolve, or the reference check cannot run (BR3) | — | — | Blocked | Fix the declarations, mapping or manifest through the authoring path; rerun |
| 4 | Opted in | No screens affected, or the item has neither a spec nor a plan (Fast Track) | — | — | As today (row 1) | As today |
| 5 | Opted in | One or more declarations | Any conformance result is Stopped, or a browser provider is available and any declaration is unreachable at any viewport | Any | Blocked | The action the conformance result table gives for each; rerun |
| 6 | Opted in | One or more declarations | All reached, or not opened because no browser provider is available | Nothing in row 7 applies, and either any conformance result is Skipped (no browser provider, no preview confirmed to serve the PR head, or a session or test data the step names is missing), or the console or accessibility check did not run on any one of the pages opened | Skipped, naming the declarations not compared and what stopped it | As today for Skipped; does not clear an earlier Blocked or Needs Revision (BR12) |
| 7 | Opted in | One or more declarations | All reached, or not opened because no browser provider is available | Any conformance result is a Finding, or any declaration differs from what it says changes, or the PR introduces a console error or a critical or serious accessibility finding, seen in the browser or proved by the source | Needs Revision | Fix the implementation, or the design through its own path; rerun |
| 8 | Opted in | One or more declarations | All reached | Every conformance result is Conforms or Not applicable, every declaration matches, both checks ran on every page opened, and no blocking finding | Approved | Continue to the reviewer dispatch |

Row 3 applies only to an item with a spec or a plan, so a Fast Track item
never matches it and reaches row 4 (BR3, BR11). Row 5 comes before rows 6
to 8, so a run with one Stopped result is Blocked even when the application is
also unreachable or another declaration differs; the comment still lists every
result. Without a browser provider every covered result is Skipped, so row 5
cannot match and row 6 reports Skipped (D12), unless the source proves a
blocking finding (row 7). A state not reached in the implementation is
`Not compared: <cause>`, with the cause its conformance result gives; it is
Differs, and so row 7, only under result row 10. For a Not applicable result,
which the check does not cover, a page that cannot be brought to the declared
state stays row 7, and a page not reachable or a login without a session stays
row 6. Every row ends in a verdict with a next action; Blocked and Needs
Revision keep the pull request from readiness (BR12), Skipped continues as it
does today.

#### Frontend-file detection

Inspect the PR's changed files:

<!-- workflow-shell-contract: bash-zsh -->
```bash
gh pr diff <pr_number> --name-only
```

A file is **frontend** if any of the following conditions hold:

- Its extension is one of: `.html`, `.css`, `.scss`, `.sass`, `.less`, `.jsx`, `.tsx`, `.vue`, `.svelte` (BR-2)
- Its extension is `.js` or `.ts` **and** its path starts with one of these directory prefixes: `src/`, `app/`, `pages/`, `components/`, `public/`, `static/`, or `assets/` (BR-2)

`.js` and `.ts` files at the repository root or under `scripts/` are **not** treated as frontend.

These detection rules are extensible — downstream teams that need additional extensions or paths must update this list (and keep `.claude/agents/design-reviewer.md`, `.cursor/agents/design-reviewer.md` and `.codex/skills/workflow-design-reviewer/SKILL.md` in sync).

#### Three execution paths

**Path A — No frontend changes detected (Use Case 2):**

Skip the design-reviewer agent entirely. No comment is posted. Proceed to "Reviewer dispatch map". This skip is not a failure (BR-10).

**Path B — Frontend changes detected, provider available (Use Case 1):**

Invoke the `design-reviewer` agent, passing:

- The PR number
- `BRANCH_NAME`: the item's branch, from the runner's own item context, never read back from the PR number
- The list of changed frontend files
- The `PREVIEW_URL` environment variable (if set) or instructions to start the development server

After the agent posts its PR comment, parse the verdict from the comment header (the comment must begin with `## Design Review Summary` and the verdict must appear as `**Verdict**: <value>` — BR-9):

| Verdict          | Action                                                                                                                            |
| ---------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| `Approved`       | Proceed normally to "Reviewer dispatch map"                                                                          |
| `Needs Revision` | Treat as a review finding. Do not advance to `ready-for-human-review` until the issues are resolved or explicitly accepted (BR-5) |
| `Skipped`        | No page was reviewed, a declaration was not compared, or the console or accessibility check did not run; log the reason and continue without blocking (BR-3, BR-4) |
| `Blocked` | Treat as a review finding. Do not advance to `ready-for-human-review` until a later design review is `Approved` or a human explicitly accepts it (BR-5). The runner never changes a Blocked verdict and never accepts one itself. |

In an opted-in repository ([Declared states](#declared-states-opted-in-repositories)):

- A later `Skipped` does not clear an earlier `Blocked` or `Needs Revision`,
  because it left at least one declaration not compared. The latest `## Design Review Summary` comment
  on the PR whose verdict is not `Skipped` decides the hold; with none,
  nothing is held.
- A surface that returns `No review` posts no comment and does not clear an
  earlier `Blocked` or `Needs Revision`: the same latest non-`Skipped`
  comment still decides the hold. With no hold, the runner continues as in
  Path A.
- When that comment is `Blocked`, the runner does not release the hold by
  itself: it stops and waits for a human. No acceptance comment or
  machine-readable marker is defined, and the runner never writes or infers
  an acceptance.
- A verdict line that is missing, or names none of `Approved`,
  `Needs Revision`, `Skipped` and `Blocked`, holds readiness. The runner
  invokes the surface once more; a second unparseable result escalates to a
  human.

**Path C — Frontend changes detected, provider unavailable (Use Case 3):**

Invoke the `design-reviewer` agent; it will detect provider unavailability, read the changed source, and post a skip notice with verdict `Skipped` unless the source proves a blocking finding (`Needs Revision`). Parse the verdict with the Path B table; `Skipped` continues without blocking the PR (BR-3).

#### Preview URL resolution

The design-reviewer agent resolves the preview base URL in this order (BR-11):

1. `PREVIEW_URL` environment variable, treated as the base URL (file-relative paths are appended), when it is confirmed to serve the PR head. The runner states the commit the preview serves when it knows it.
2. Local development server started by the agent from the PR head (the server address becomes the base URL).
3. If neither is available, the agent skips preview navigation and falls back to a report noting that no live preview was accessible.

When the item's runbook names several applications, the agent resolves one base address for each: the preview the runner states for it by name, else a local server started from that application's folder at the PR head. An application with neither has no address, and its declarations follow the [conformance result table](../mockup-framework.md#conformance-results): Skipped, unless an earlier row applies. The same holds for one application without a confirmed preview.

For pages behind a login, a project may add `docs/testing/design-review-sign-in.md`, which names the test account's environment variables and how to sign in. The agent reads it from the PR's base branch. Without it, those pages are reported as not reviewed. For a declared state, the conformance result decides: Stopped when the runbook step names no user, Skipped when it names one and there is no session.

#### Browser automation provider

The agent reads `browser_automation.provider` from `.ai-dev-workflow.yaml`. For this repository the provider is `playwright_cli`. The agent must not hard-code a provider value (BR-8).

### Reviewer dispatch map

For each indexed Reachable reviewer selected by the proceed verdict, dispatch the stage-appropriate agent:

| Reviewer     | PR branch prefix                                  | Agent / protocol to dispatch                                                                                           |
| ------------ | ------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| `claude`     | `spec/*`                                          | `spec-reviewer` or `01-review-spec-protocol.md`                                                                        |
| `claude`     | `implementation-plan/*`                           | `implementation-plan-reviewer` or `02-review-implementation-plan-protocol.md`                                          |
| `claude`     | `feature/*` / `refactor/*` / `fix/*` / `hotfix/*` | `code-reviewer` or `03-review-implementation-protocol.md`                                                              |
| `cursor`     | `spec/*`                                          | Cursor `spec-reviewer` agent or `01-review-spec-protocol.md`                                                          |
| `cursor`     | `implementation-plan/*`                           | Cursor `implementation-plan-reviewer` agent or `02-review-implementation-plan-protocol.md`                             |
| `cursor`     | `feature/*` / `refactor/*` / `fix/*` / `hotfix/*` | Cursor `code-reviewer` agent or `03-review-implementation-protocol.md`                                                 |
| `codex`      | `spec/*`                                          | `workflow-spec-reviewer` Codex skill against `REVIEW.md`                                                               |
| `codex`      | `implementation-plan/*`                           | `workflow-plan-reviewer` Codex skill against `REVIEW.md`                                                               |
| `codex`      | `feature/*` / `refactor/*` / `fix/*` / `hotfix/*` | `workflow-code-reviewer` Codex skill against `REVIEW.md`                                                               |
| `dsh`        | `spec/*`                                          | `workflow-spec-reviewer` skill against `REVIEW.md`                                                                     |
| `dsh`        | `implementation-plan/*`                           | `workflow-plan-reviewer` skill against `REVIEW.md`                                                                     |
| `dsh`        | `feature/*` / `refactor/*` / `fix/*` / `hotfix/*` | `workflow-code-reviewer` skill against `REVIEW.md`                                                                     |
| `coderabbit` | `spec/*`                                          | Trigger CodeRabbit via push (auto-review); poll for `coderabbitai[bot]` response — see `coderabbit.md` Step 7a section |
| `coderabbit` | `implementation-plan/*`                           | Trigger CodeRabbit via push (auto-review); poll for `coderabbitai[bot]` response — see `coderabbit.md` Step 7a section |
| `coderabbit` | `feature/*` / `refactor/*` / `fix/*` / `hotfix/*` | Trigger CodeRabbit via push (auto-review); poll for `coderabbitai[bot]` response — see `coderabbit.md` Step 7a section |
| `codex-github` | `spec/*` | `codex-github-reviewer.sh <pr_number> <owner> <repo>` |
| `codex-github` | `implementation-plan/*` | `codex-github-reviewer.sh <pr_number> <owner> <repo>` |
| `codex-github` | `feature/*` / `refactor/*` / `fix/*` / `hotfix/*` | `codex-github-reviewer.sh <pr_number> <owner> <repo>` |

When a `spec/*` or `implementation-plan/*` fixer dispatch follows a matrix
coherence re-audit (Protocol 93's "Long spec/plan review-cycle guidance"
same-matrix re-run rule), the dispatch carries the loop runner's audit result;
the re-audit itself is performed by the loop runner, not the dispatched fixer.

When a local-runtime reviewer does not match the driving runner, invoke its
installed CLI from the artifact root: `claude -p --output-format text`,
`cursor-agent --print --output-format text`, `codex exec --sandbox read-only`,
or `DSH_PERMISSION_MODE=read-only dsh --profile headless`.
The prompt names the stage protocol, `REVIEW.md`, spec/brief and plan paths,
reviewed base/head, and active pass. For a plan review or code review pass, the
parent also makes the detached checkout that `REVIEW.md` →
`UX/Design Gate (opted-in repositories)` requires, runs that section's
commands, puts the checkout path and their outputs in the prompt (and the item's
tracker type for a plan review), and removes the checkout after the verdict.
When the opt-in read answers `DESIGN_OPT_IN=not_opted_in`, it passes that answer
alone. The checkout is made where the reviewer can read it, and the prompt tells
the reviewer to use what it was given and not to make its own. For a code review
in an opted-in repository the parent also passes the design review comment that
section's rule on recorded conformance results names, or says there is none. Include the `STAGE_ROLE_TOOL_OR_PATH_DENIED:` report contract and instruct the reviewer to report an explicit access denial before returning an ordinary verdict. The receiver checks the report and established access evidence before applying any ordinary verdict; a confirmed denial stops under the stage-role decision contract and never enters the fixer loop solely as `NEEDS REVISION`. A generic `NEEDS REVISION` without evidence of denial retains the normal review path. Request a read-only review and exactly one
`VERDICT: APPROVED` or `VERDICT: NEEDS REVISION`. The parent applies deterministic
fixes, commits and pushes them, and re-runs the required reviewers after the push.
Preserve existing CLI permission controls; never add permission-bypass flags or
substitute another runtime. The read-only prompt is an instruction; the Codex
command additionally enforces a read-only sandbox, and the DSH form composes the
shipped base-bundle `read-only` permission preset via `DSH_PERMISSION_MODE`
(not prompt-only instructions). Capture the exit status and
complete response; approval requires exit `0` and exactly one valid terminal verdict.
For `codex-github`, exit `0` approves, `1` enters revision, `2` and `3` are
review failures, and `4` waits for the reviewer. A non-zero CLI exit, timeout,
permission denial, or missing/ambiguous verdict is a review failure, not an
availability result.
Every dispatched failure is a review failure under either policy.

**An accepted design review verdict**: a session that received a human's
acceptance of a design review verdict tells every reviewer it dispatches,
native or read-only, which verdict was accepted, because no comment or marker
records it. It never infers an acceptance.

**UX/design gate with a hosted reviewer**: when a configured reviewer of a
plan review or code review pass is hosted (`coderabbit` or `codex-github`),
the agent conducting the session applies
`REVIEW.md` → `UX/Design Gate (opted-in repositories)` on that pass, reading
the opt-in as that section says. In an opted-in repository it records
`UX/design gate: <result>` in the Step 7a summary comment; otherwise it does
nothing and writes no gate line. The hosted service does not decide the gate.
A Blocked or blocking gate result makes the pass `NEEDS REVISION`, whatever
the hosted verdict is.

### Branch-type detection

Before running any reviewers, classify the PR branch to determine which execution path applies:

- **Implementation PR**: branch matches `feature/*` (or its `feat/*` alias), `fix/*`, `refactor/*`, `hotfix/*`, or `backport/*` (including `backport/hotfix/*`; a bare `backport/` is not an implementation branch) — the classes `workflow_branch_is_implementation` in `workflow-lib.sh` derives from `branch_prefix()`. These PRs follow the **two-pass** review procedure below.
- **Non-implementation PR**: branch matches `spec/*` or `implementation-plan/*`. These PRs follow the existing **single-pass** review procedure and are not affected by this section's two-pass rules.

### Multi-reviewer execution rules

Run the selected Reachable internal reviewers **sequentially** in configured order (including an eligible explicit fallback, exactly once per pass). Each reviewer runs against `REVIEW.md`. Native reviewers may apply deterministic fixes and commit + push through their stage protocol. Cross-runner CLI reviewers remain read-only; the parent owns their fixes, commits, pushes, and required review reruns. Whoever pushes a fix to an open implementation PR adds its Model Used entry with `model-used-section.py add` ([Model Used entry after pushing to an open implementation PR](#model-used-entry-after-pushing-to-an-open-implementation-pr)).

Initialize `internal_review_cycle = 0` at the start of Step 7a. Increment each time the full Pass 1 → Pass 2 cycle is restarted (for implementation PRs) or the full reviewer list is restarted (for non-implementation PRs). Escalate to human when `internal_review_cycle` reaches `max_internal_review_cycles` (default: 5).

#### Non-implementation PRs (spec/_, implementation-plan/_): single-pass

| Outcome                                                                                                   | Action                                                                                                                                                                        |
| --------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| All reviewers `APPROVED`                                                                                  | Post the Step 7a summary comment (see below), then run the ready-transition preflight below and continue to Step 7 (external automated reviewers) |
| Any reviewer returns `NEEDS REVISION` (fixable) and `internal_review_cycle < max_internal_review_cycles`  | Fixes already applied by the agent; increment `internal_review_cycle`; re-run **all** internal reviewers from the beginning of the list                                       |
| Any reviewer returns `NEEDS REVISION` (fixable) and `internal_review_cycle >= max_internal_review_cycles` | Post the Step 7a summary comment with verdict `escalated — max cycles reached`, then escalate to human                                                                        |
| Any reviewer returns `NEEDS REVISION` (product/design decision)                                           | Post the Step 7a summary comment with verdict `escalated — human decision required`, then stop and escalate to human before proceeding                                        |

Except for the conditional CodeRabbit conversion above, all selected internal reviewers must APPROVE before `gh pr ready` is called. If any reviewer finds issues, fix them and re-run ALL internal reviewers.

#### Implementation PRs (feature/_, fix/_, refactor/_, hotfix/_): two-pass

Implementation PRs run two sequential passes before final approval (with the conditional pre-dispatch CodeRabbit conversion above when needed). Pass 2 is never dispatched until all reviewers have approved Pass 1 for the current commit.

**Pass 1 (Spec Compliance)**: each reviewer evaluates only the `### Pass 1: Spec Compliance` sub-checklist from `REVIEW.md`. The orchestrator passes the active pass name (`Pass 1: Spec Compliance`) in the dispatch prompt so the reviewer scopes its findings accordingly.

**Pass 2 (Code Quality)**: each reviewer evaluates only the `### Pass 2: Code Quality` sub-checklist from `REVIEW.md`. The orchestrator passes the active pass name (`Pass 2: Code Quality`) in the dispatch prompt. Pass 2 is dispatched only after all reviewers have approved Pass 1.

**Multi-reviewer ordering within each pass**: when multiple internal reviewers are configured, all reviewers complete Pass 1 before any reviewer's Pass 2 is dispatched.

**Same-commit SHA requirement**: when both passes run without a trivial-fix skip, both passes must approve at the same commit SHA before `gh pr ready` is called. When Pass 1 is skipped under the trivial-fix path (see below), only Pass 2 must approve at the current commit SHA — Pass 1's earlier approval (at a prior SHA) remains valid for that cycle.

| Outcome                                                                                                                                                                          | Action                                                                                                                                                                                                                                                                                  |
| -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| All reviewers `APPROVED` on Pass 1                                                                                                                                               | Proceed to Pass 2 for all reviewers                                                                                                                                                                                                                                                     |
| Any reviewer returns `NEEDS REVISION` on Pass 1 (fixable) and `internal_review_cycle < max_internal_review_cycles`                                                               | Fixes already applied; increment `internal_review_cycle`; restart from Pass 1 for all reviewers                                                                                                                                                                                         |
| Any reviewer returns `NEEDS REVISION` on Pass 1 (fixable) and `internal_review_cycle >= max_internal_review_cycles`                                                              | Post the Step 7a summary comment with verdict `escalated — max cycles reached`, then escalate to human                                                                                                                                                                                  |
| Any reviewer returns `NEEDS REVISION` on Pass 1 (product/design decision)                                                                                                        | Post the Step 7a summary comment with verdict `escalated — human decision required`, then stop and escalate to human                                                                                                                                                                    |
| All reviewers `APPROVED` on Pass 2                                                                                                                                               | Post the Step 7a summary comment (see below), then run the ready-transition preflight below and continue to Step 7 (external automated reviewers)                                                                                                           |
| Any reviewer returns `NEEDS REVISION` on Pass 2 (fixable) — fix is **non-trivial** — and `internal_review_cycle < max_internal_review_cycles`                                    | Fixes already applied; increment `internal_review_cycle`; restart from **Pass 1** for all reviewers                                                                                                                                                                                     |
| Any reviewer returns `NEEDS REVISION` on Pass 2 (fixable) — fix is **trivial** (all three trivial-fix conditions met) — and `internal_review_cycle < max_internal_review_cycles` | Skip Pass 1 re-run; increment `internal_review_cycle`; post a skip note (see Trivial-fix skip rule); restart from **Pass 2** only. The same-SHA requirement does not apply to Pass 1 for this cycle — only Pass 2 must approve at the current commit SHA before `gh pr ready` is called |
| Any reviewer returns `NEEDS REVISION` on Pass 2 (fixable) and `internal_review_cycle >= max_internal_review_cycles`                                                              | Post the Step 7a summary comment with verdict `escalated — max cycles reached`, then escalate to human                                                                                                                                                                                  |
| Any reviewer returns `NEEDS REVISION` on Pass 2 (product/design decision)                                                                                                        | Post the Step 7a summary comment with verdict `escalated — human decision required`, then stop and escalate to human                                                                                                                                                                    |

Both passes must complete with all selected reviewers `APPROVED` before final advancement. The conditional CodeRabbit conversion above is not approval. The `internal_review_cycle` counter increments on every fix cycle — whether the fix is trivial (Pass 2 restart only) or non-trivial (full Pass 1 → Pass 2 restart). This ensures that repeated trivial-fix cycles are bounded by `max_internal_review_cycles` and cannot loop indefinitely.

#### Step 7a summary comment (mandatory)

A Step 7a summary comment **must always be posted to the PR** when the gate exits — whether all reviewers ran, some were skipped, or the gate hard-failed (BR-7). Post via `gh pr comment` immediately before the ready-transition preflight (in the success path) or immediately before stopping (in the hard-fail or escalation paths).

Include a per-reviewer verdict for every configured reviewer, with its display
label and its reason and remedy when unreachable, plus the gate outcome.
Override-excluded entries appear in the summary and never in the warning. Render names, reasons, remedies, and details from indexed `REVIEWER_N_*` fields, with display labels Reachable, Unreachable, or Excluded by override. Record `FALLBACK_APPLIED`, `FALLBACK_REASON`, and the indexed reviewer actually dispatched; do not report success with no reviewer dispatched.

Required fields:

- **PR type**: implementation (two-pass) or non-implementation (single-pass)
- **Effective reviewer set**: which reviewers actually ran (excluding skipped/unreachable ones)
- **Skipped reviewers**: each reviewer skipped, with reason (e.g., `unreachable`, `override-excluded`)
- **Final verdict**: `APPROVED`, `hard-fail`, or `escalated — <reason>`
- **Gate-approved commit**: the full commit SHA the gate approved at (`git rev-parse HEAD` at the moment of the `APPROVED` verdict). Use this exact field name — not "Reviewed commit", which already has a distinct meaning as the Codex GitHub App's own marker token parsed by `codex-github-evidence-lib.sh` for external-reviewer evidence. This is the gate-evidence SHA that Step 8a's freshness check and `internal-review-gate-freshness-guard.sh` compare against the PR's live HEAD — omitting it leaves the gate's own binding claim unverifiable.

**Verdict binds to this commit only.** The internal review gate's verdict binds to the reviewed commit recorded above, not to the branch or PR as a whole. Any subsequent commit that is more than mechanical (typo/lint-only, see the trivial-fix classification below) invalidates the gate for the new HEAD; the gate must be re-run there before readiness. A clean automated-reviewer-loop result (Step 7) at the new HEAD is not a substitute — it validates the PR branch, it does not replace the pre-PR review gate.

Example format for a **non-implementation PR** (single-pass):

```markdown
### Step 7a Internal Review Gate Summary

**PR type**: Non-implementation (single-pass)
**Effective reviewer set**: claude
**Skipped reviewers**: codex (runtime absent; remedy: make the runtime available)
**Verdict**: APPROVED
**Gate-approved commit**: `a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2`

All reachable internal reviewers approved. Coverage was reduced from 2 to 1 because the codex runtime was absent.
```

Example format for an **implementation PR** (two-pass):

```markdown
### Step 7a Internal Review Gate Summary

**PR type**: Implementation (two-pass)
**Effective reviewer set**: claude
**Skipped reviewers**: codex (runtime absent; remedy: make the runtime available)

**Pass 1 (Spec Compliance)**

- claude: APPROVED (0 findings)

**Pass 2 (Code Quality)**

- claude: APPROVED after 1 fix cycle (1 finding resolved)

**Verdict**: APPROVED
**Gate-approved commit**: `b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3`
All passes approved at the commit above.
```

In the hard-fail case (zero reachable reviewers or `fail-if-any-unavailable` policy triggered), the hard-fail comment posted in the Runtime-availability check section above **already satisfies BR-7** — do not post a second summary comment.

**Note**: The Step 7a summary comment is a distinct requirement from the Step 7 "Automated Reviewer Loop Summary" comment checked in Step 8c. The Step 7a summary covers the internal gate only; Step 8c's check targets the external automated reviewer loop (Step 7). These are separate comments and neither substitutes for the other.

### Step 7a loop parameters

| Parameter                    | Default | Description                                                                                                                                                                                                                                    |
| ---------------------------- | ------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `max_internal_review_cycles` | 5       | Max fix cycles before escalating. For implementation PRs, increments on every Pass 2 fix — trivial (Pass 2 restart only) or non-trivial (full Pass 1 → Pass 2 restart). For non-implementation PRs, counts full single-pass restarts as before |

Step 7a runs **before** Step 7 (external reviewers). Only proceed to Step 7 once all internal reviewers in Step 7a produce `APPROVED`. After any fixer push triggered by Step 7 (external reviewers), re-run Step 7a (all internal reviewers) to ensure the stage-specific internal review gate is still clean — **unless the push qualifies as a trivial fix** (see "Trivial-fix skip rule" below).

### Trivial-fix skip rule

The trivial-fix skip rule applies in two distinct contexts within the orchestration loop:

**Context A — Pass 2 internal review (implementation PRs only)**: When a reviewer returns `NEEDS REVISION` on Pass 2 during Step 7a, the fixer applies a fix and pushes. If the fix is trivial (all three conditions below), the orchestrator skips the Pass 1 re-run and restarts from Pass 2 only. See the two-pass outcome table above.

**Context B — Step 7 fixer pushes (all PR types)**: When Step 7 (external reviewers) dispatches a fixer agent and the agent pushes a fix commit, the orchestrator normally re-runs Step 7a in full before proceeding. If the fix is trivial, the orchestrator skips the full Step 7a re-run and proceeds directly to Step 7. For implementation PRs, "full Step 7a re-run" means running both Pass 1 and Pass 2 again.

**Trivial-fix classification**: A fixer push qualifies as trivial if and only if **all** of the following conditions hold:

1. The fixer agent self-certifies that its changes are non-structural by including the phrase `TRIVIAL_FIX: non-structural` in its commit message or in its response to the orchestrator.
2. The diff contains **only** changes to plain text in string literals, comments, documentation prose, or inline numeric values — no logic, no control-flow, no added/removed function or variable declarations, no new imports, no structural markup changes (e.g., adding/removing table columns or list items in a protocol document).
3. The number of lines changed (additions + deletions) is 10 or fewer across the entire commit.

**When all three conditions are met (Context B)**: skip the Step 7a re-run and proceed directly to Step 7 (re-run the external automated reviewers on the new push). Post a one-line PR comment noting the skip:

> `Step 7a re-run skipped: fixer push classified as trivial (non-structural, ≤10 lines). Proceeding directly to Step 7.`

**When any condition is not met (Context B)**: re-run Step 7a in full as normal before proceeding to Step 7.

**Orchestrator verification**: The orchestrator must not rely solely on the fixer's self-certification. Before skipping (in either context), independently verify conditions 2 and 3 by inspecting the diff:

```bash
# Count changed lines and check for structural changes
git diff HEAD~1 HEAD --stat
git diff HEAD~1 HEAD -- .
```

If the diff includes any non-text change (e.g., new function, new import, changed conditional, structural markup change), override the fixer's self-certification and do not apply the trivial-fix skip.

**Scope of skip**: The initial Step 7a run (after a draft PR is opened) is always full and cannot be skipped. Step 7a re-runs triggered by Pass 1 findings (i.e., `internal_review_cycle > 0` for findings from Pass 1) are also never skipped.

**Distinct from the `MECHANICAL_DELTA:` marker**: `TRIVIAL_FIX: non-structural` (above) governs whether the orchestrator re-runs Step 7a *before* proceeding to Step 7, in the two fixer-push contexts described above. `MECHANICAL_DELTA:` (Step 8a's internal review gate freshness check, below) governs a different decision: whether a PR may reach readiness despite the Step 7a `APPROVED` verdict's recorded commit no longer matching HEAD. The two markers are not interchangeable and a commit message may need either, both, or neither depending on when in the loop it lands.

---

## Step 7: Automated Reviewer Loop

If one or more automated code review platforms are configured (see [`integrations/pr-review-platform.md`](../integrations/pr-review-platform.md)), run this loop after **any push to a PR branch**. If no review platform is configured, set `REVIEWER_LOOP_SKIPPED_NO_PLATFORMS=true`, skip this step, and report `⏭️ skipped` in the Step 6 summary.

**Standalone use:** This step (and Step 8) can be run for a single PR without full orchestration — see [`93-automated-reviewer-loop-protocol.md`](93-automated-reviewer-loop-protocol.md) and the `/run-reviewer-loop` command (Cursor) or `automated-reviewer-loop` agent (Claude Code) or `workflow-reviewer-loop` skill (Codex).

**Important — run in the foreground, to completion, in the same turn:** This rule has two distinct parts, and both failures are prohibited, not just one:

1. **Do not race ahead.** Do not run Step 7 in the background while proceeding to Step 8 without its result.
2. **Do not background-and-yield.** Do not start `pr-review-loop.sh` in the background and then **end your turn** to wait for it. A backgrounded process's completion notification is delivered to whatever dispatched *you* (the parent orchestrator, or a human) — never back to you. If you end your turn while the loop is still running in the background, you park permanently: not blocked, not escalated, not dead, just structurally unable to ever observe your own process finishing. A parked runner is indistinguishable from a terminated one from the outside, which means it will not be recovered automatically. Run Step 7 in the foreground, or if you must background it, keep polling it yourself **in the same turn** until it returns. The review loop can take several minutes (poll interval × wait for bot); that is expected — stay with it. Only when the script exits with `clean` or `skipped`, observed by you in-turn, may you continue to Step 8.
3. **Never launch a second `pr-review-loop.sh` for the same PR while one is already running.** The script holds a single-instance lock keyed by target repository and PR number; a concurrent invocation exits `75` with `REASON=lock_contention` and reports nothing about the PR's actual review state. If you are re-entering this step after a backgrounded or interrupted run (including after a compaction or a fresh session resuming this item), do not start a new invocation to "check." Poll for the earlier process to finish, or confirm via the lock file / process table that it is genuinely gone, and read the outcome from PR state directly (`gh pr view`, the reviewer-loop summary comment, the GraphQL review-thread query). Reserve `pr-review-loop.sh unlock <pr-number>` for a confirmed-stale lock (recorded PID no longer alive) — never as a way to run two instances at once, and pass it the same `--repo`/`--product-repo`/`--repo-root` options the blocked run used so it resolves the same lock. The contention output prints the exact recovery command along with `LOCK_DIR` and `LOCK_REPO_KEY`; use those rather than reconstructing the path by hand. See the "Execution Discipline" section above the Step 0 heading for the general foreground/poll rule this specializes.

The helper script evaluates configured platforms sequentially. For each platform it checks for **existing** blocking findings from the bot (e.g. from a review that already ran on PR open) before posting a new trigger. If it finds any, it exits with `needs_fixes` without moving on to later platforms — so the fixer addresses them first; after a push, the next run starts again from the first configured platform. Supported platforms include `greptile`, `devin`, `coderabbit`, and `codex-github` (Codex GitHub App — async bot reviewer handled deterministically by `pr-review-loop.sh`).

> **CodeRabbit silence patterns**: CodeRabbit occasionally does not respond after a push — either because reviews are auto-paused after many commits ("Reviews paused" comment) or because it silently fails to auto-trigger. `pr-review-loop.sh` handles both cases automatically by posting `@coderabbitai review`. If the loop appears stalled with no CodeRabbit activity, see the [CodeRabbit silence patterns section in Protocol 93](93-automated-reviewer-loop-protocol.md#coderabbit-silence-patterns) for diagnostic steps and escalation criteria before intervening manually.

Initialize `cycle = 0` once per orchestration run for the PR. Increment `cycle` each time a fixer agent is dispatched. Do not reset `cycle` after a fixer push; escalate when the run reaches `max_cycles`. A run that only replays a recorded `local-ai-reviewer` verdict (`DEFERRAL_REUSE=1`) spends no cycle and keeps `needs_fixes` at a cap.

**Deferrable findings (#2344).** The loop summary says which blocking `local-ai-reviewer` findings a human can defer. Fix them, or report the identifier and wait for the human's decision. An agent never posts, edits or deletes a `reviewer-finding-deferral:v1` comment. See [Protocol 93](93-automated-reviewer-loop-protocol.md#human-deferral-of-a-local-ai-reviewer-finding-2344).

**`pr-review-loop.sh` now enforces this per-run cap itself (issue #1502), independent of whether the orchestrator's own `cycle` variable is tracked correctly — but only when the script can tell which invocations belong to the same run.** Before the first `pr-review-loop.sh` invocation for this PR in this orchestration run, generate a stable run identifier (any sufficiently unique string, e.g. `"run-$(date +%s)-$$"`) and `export PR_REVIEW_LOOP_RUN_ID=<that value>` for the remainder of this run. Reuse the exact same value across every re-invocation of `pr-review-loop.sh` for this PR within this run — including inline-fix retries (Step 7's fast lane) and subagent-dispatched fixer retries. Generate a **new** value only when a genuinely new orchestration run begins (a fresh session resuming this PR after a prior escalation, after human intervention, or after any gap in continuous execution). If `PR_REVIEW_LOOP_RUN_ID` is left unset, every invocation is treated by the script as its own isolated run and the per-run cap (`CYCLE_COUNT`/`MAX_CYCLES`) will not accumulate across cycles — the separate lifetime ceiling (`TOTAL_CYCLE_COUNT`/`MAX_TOTAL_CYCLES`, see `93-automated-reviewer-loop-protocol.md`) still enforces in that case, but the per-run cap's intended fast, specific signal is lost.

### PR feedback tracking and comments

Maintain a **PR feedback ledger** alongside the cycle counter. Each entry tracks:

| Field              | Description                                                                  |
| ------------------ | ---------------------------------------------------------------------------- |
| `id`               | Sequential integer assigned in discovery order                               |
| `platform`         | Review platform name (e.g. `greptile`, `devin`)                              |
| `path`             | File path                                                                    |
| `line`             | Line number (display-only — can shift between commits)                       |
| `body_snippet`     | First 120 chars of the finding body (used as matching key — line-shift-safe) |
| `discovered_cycle` | Cycle when first seen                                                        |
| `status`           | `open` · `resolved` · `unresolved`                                           |
| `resolved_commit`  | Short SHA (set when resolved)                                                |

**Matching key**: `(platform, path, body_snippet)` — not line number, since lines shift after fixes. If a finding looks like a restatement of existing open PR feedback (same platform, same file, similar description), match it rather than creating a duplicate.

**Ledger updates:**

- After each review run with `needs_fixes`: parse `BLOCKING_N_*` output, add new entries or leave existing open ones unchanged.
- After each fixer push + re-review: any open entry whose key no longer appears in the new output is marked `resolved` with the fixer's commit SHA.
- When the loop terminates: any still-open entry is marked `unresolved`.

#### Commit SHA verification (mandatory before marking resolved)

Before recording a `resolved_commit` SHA in any ledger entry and before posting the fix commit comment, the agent **must** verify that the cited commit actually exists in the repository:

```bash
git log --oneline | grep "^<short_sha>"
# or equivalently:
git rev-parse --verify <short_sha> 2>/dev/null && echo "exists" || echo "not found"
```

If the SHA is not found in `git log`, the agent must **not** record it as the `resolved_commit` and must **not** claim the finding is resolved. Instead, the agent must commit any staged or unstaged changes first, obtain the real commit SHA from `git log`, and then record that SHA:

```bash
# If changes exist but were never committed:
git add <changed-files>
git commit -m "<commit message>"
REAL_SHA=$(git log --oneline -1 | awk '{print $1}')
```

**Rationale**: An agent may edit files in a worktree and mentally track a planned commit SHA without ever running `git commit`. Recording a non-existent SHA in the ledger produces an audit trail that cannot be verified, misleads human reviewers who inspect the commit history, and can cause the PR to be labeled `ready-for-human-review` with uncommitted fixes. The verification step is the only reliable guard against this class of error.

**Escalation if commit fails**: If `git commit` fails (e.g., due to a pre-commit hook or empty diff), the agent must investigate and resolve the failure before marking any finding resolved. Do not silently skip the commit and record a fabricated SHA.

#### Fix commit comment

Post via `gh pr comment` immediately after updating the ledger following a fixer push:

```markdown
### Automated Fix: commit `<short_sha>`

Addressed **N** finding(s) from cycle M:

| #   | Platform | File            | Description               |
| --- | -------- | --------------- | ------------------------- |
| 1   | greptile | `src/foo.ts:42` | First 80 chars of body... |

Matrix coherence re-audit: <six-check result or n/a>

<details><summary>Remaining open findings: K</summary>

| #   | Platform | File           | Description               |
| --- | -------- | -------------- | ------------------------- |
| 3   | greptile | `src/baz.ts:5` | First 80 chars of body... |

</details>
```

If 0 findings were resolved: post a shorter note — "Pushed fixes for cycle M. 0 findings resolved so far — re-running review to check."

The `Matrix coherence re-audit:` line is optional; include it only when
Protocol 93's same-matrix re-run rule triggered a re-audit for this cycle
(the value is the six-check audit result), otherwise omit the line entirely.

#### Resolve inline review comments

After each fixer push, reply to each addressed inline review comment on the PR to mark it as resolved. Use `gh api` to post a reply to each comment whose ledger entry transitioned to `resolved`:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
./scripts/development-workflow/pr-ownership-guard.sh --pr <pr_number> --expected-branch <branch_name> || exit $?
gh api "repos/{owner}/{repo}/pulls/<pr_number>/comments/<comment_id>/replies" \
  -f body="Fixed in commit \`<short_sha>\`."
```

This is **mandatory** — do not skip this step. Unresolved inline comments cause confusion when humans review the PR on GitHub, even if the underlying issue was already fixed. When delegating to a fixer subagent, include explicit instructions to reply to each addressed comment.

#### Final summary comment (script-owned for `clean` and `escalate`)

**`pr-review-loop.sh` automatically posts an "Automated Reviewer Loop Summary" PR comment on `clean`, `needs_fixes`, and `escalate` exits.** You do not need to post this comment manually for those exit paths. The comment body matches the regex used by `workflow-next-action.sh` and the Step 8c verification gate:

```
Automated Reviewer Loop Summary|Reviewer Loop Summary|No blocking PR feedback
```

The script updates the summary in place on `needs_fixes` exits, including non-terminal fix cycles, so stale clean summaries cannot mask active reviewer findings. `skipped` exits (no platforms configured) do not post a summary comment.

The script-posted comment format:

```markdown
### Automated Reviewer Loop Summary

**Result:** clean — no blocking findings | escalated (reason) | max cycles reached — N blocking finding(s) unresolved
**Platforms:** greptile, devin
**Findings:** N blocking, N suggestions
**Ready reviewer phase:** No net-new blocker was found after the draft GitHub gate.
**Ready-phase platforms:** haystack

_Posted automatically by `pr-review-loop.sh`._
```

**Mandatory readiness order:** a Work Item Runner must never apply
`ready-for-human-review` immediately after Step 7a or immediately after opening
the PR. The only valid path to `ready-for-human-review` is:

1. Step 7a internal review gate completes successfully.
2. Step 7 external automated reviewer loop runs to a terminal `clean` or
   allowed `skipped` result. When Step 7 is not skipped, it leaves the automated
   reviewer loop summary comment on the PR. When Step 7 is skipped because no
   review platforms are configured, carry `REVIEWER_LOOP_SKIPPED_NO_PLATFORMS=true`
   into Step 8a so the summary check can verify the explicit skip reason. When
   Step 7 ran, carry its `POST_CLEAN_*` settle fields into Step 8a as well (see
   "Carry the settle verdict forward" in Step 7): Check 0.6 refuses a clean
   verdict that was never settled, and Step 8a.1 sizes its re-check from those
   fields instead of from a number of its own (issue #1574).
3. When Step 7 followed a fixer push or review-feedback cycle, the runner
   re-issues the GraphQL `reviewThreads` query before Step 7b, as described in
   "Re-query reviewThreads after each push" below.
4. Step 7b applies and verifies `ready-for-regression` for implementation PRs.
5. Step 8 CI loop returns green.
6. Step 8a readiness checklist passes, including the reviewer-loop summary
   check, documentation-stage alignment for `spec/*` and
   `implementation-plan/*` PRs, residual gate for applicable broad-scope work,
   and GraphQL `reviewThreads` gate.

Skipping any step above is a protocol violation. If an item-orchestrator or
stage agent returns with `ready-for-human-review` already applied before the
sequence is complete, remove that label, add `needs-fixes`, and resume from the
earliest skipped gate in this sequence. For example: resume at Step 7a when no
internal review summary exists, Step 7 when no clean/skipped automated reviewer
loop result exists, Step 7b when an implementation PR is missing
`ready-for-regression`, Step 8 when CI has not been re-run after the latest
label or push, or Step 8a when the final readiness checklist was skipped.

### Draft GitHub gate before ready-phase reviewers

When `.ai-dev-workflow.yaml` contains `review.on_ready.github`, run the external
reviewer loop in two PR lifecycle phases:

Keep the PR draft after Step 7a approval. The **ready-transition preflight**
is mandatory before any normal post-approval ready conversion, including resume
and readiness-checklist recovery. It records the draft-loop output, refuses a
missing, malformed, failed, or stale verdict, and leaves ready conversion to the
full loop when ready-phase reviewers are configured. Step 7a approval alone is
never draft GitHub evidence. Do not reuse a prior invocation's output.

Fill `PR_NUMBER` and `BRANCH` with the selected PR and expected branch, then run
this executable preflight after posting the APPROVED Step 7a summary. Preserve
both loop outputs for Step 8a; the full output is the final Step 7 evidence.
The draft loop's `READY_PHASE_ENABLED` and `PLATFORM_COUNT` telemetry is the
source for conversion ownership and empty-draft detection: it resolves the PR's
base configuration and local overrides, unlike a separate checkout-config read.
The existing pre-dispatch CodeRabbit eligibility exception in Step 7a remains
separate; this preflight governs the normal post-approval transition.

| Draft-loop evidence | Ready-phase telemetry | Decision |
| --- | --- | --- |
| Loop exits nonzero | Any | Print its reason, stop without conversion |
| Missing/malformed/conflicting required telemetry, duplicate non-RESULT keys, or changed head | Any | Stop without conversion |
| Current-head `clean`, draft-only invocation | `1` | Full loop owns conversion |
| Current-head `clean`, draft-only invocation | `0` | Convert only if draft, then full loop |
| `skipped/not_configured`, zero draft platforms, unchanged head | `0` or `1` | Follow conversion ownership above |
| `skipped/release_pr`, matching PR/branch, `release/*`, unchanged head | Intentionally absent | Preserve the existing release skip; guarded manual conversion, then full-loop skip |
| Other skipped/failed/missing verdict | Any | Stop without conversion |

<!-- protocol-91-ready-transition:start -->
<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
PR_NUMBER=<pr_number>
BRANCH=<branch_name>
./scripts/development-workflow/pr-ownership-guard.sh --pr "$PR_NUMBER" --expected-branch "$BRANCH"
DRAFT_HEAD=$(gh pr view "$PR_NUMBER" --json headRefOid --jq '.headRefOid')
if [ -z "$DRAFT_HEAD" ]; then
  echo "ERROR: draft gate head unavailable." >&2
  exit 1
fi
DRAFT_GATE_RC=0
DRAFT_GATE_OUTPUT=$(./scripts/development-workflow/pr-review-loop.sh "$PR_NUMBER" --branch "$BRANCH" --draft-github-only) || DRAFT_GATE_RC=$?
printf '%s\n' "$DRAFT_GATE_OUTPUT"
if [ "$DRAFT_GATE_RC" -ne 0 ]; then
  exit "$DRAFT_GATE_RC"
fi
# Accept identical RESULT repetitions from older emitters; every other key
# remains single-valued. Malformed and conflicting values fail closed.
ready_gate_value() {
  printf '%s\n' "$DRAFT_GATE_OUTPUT" | awk -F= -v key="$1" '
    $1 == key {
      if (NF != 2 || (n > 0 && value != $2)) bad=1
      value=$2
      n++
    }
    END { if (n > 0 && !bad && (key == "RESULT" || n == 1)) print value }
  '
}
DRAFT_RESULT=$(ready_gate_value RESULT)
DRAFT_MODE=$(ready_gate_value DRAFT_GITHUB_ONLY)
DRAFT_REVIEWED_HEAD=$(ready_gate_value POST_CLEAN_HEAD_SHA)
DRAFT_REASON=$(ready_gate_value REASON)
READY_ENABLED=$(ready_gate_value READY_PHASE_ENABLED)
DRAFT_COUNT=$(ready_gate_value PLATFORM_COUNT)
LIVE_HEAD=$(gh pr view "$PR_NUMBER" --json headRefOid --jq '.headRefOid')
if [ "$LIVE_HEAD" != "$DRAFT_HEAD" ]; then
  echo "ERROR: draft gate head changed; rerun on current head." >&2
  exit 1
fi
if [ "$DRAFT_RESULT" = skipped ] && [ "$DRAFT_REASON" = release_pr ]; then
  case "$BRANCH" in
    release/*) : ;;
    *) echo "ERROR: release skip does not apply to this branch." >&2; exit 1 ;;
  esac
  if [ "$(ready_gate_value PR_NUMBER)" != "$PR_NUMBER" ] || [ "$(ready_gate_value BRANCH)" != "$BRANCH" ]; then
    echo "ERROR: release skip identity missing or mismatched." >&2
    exit 1
  fi
  # The existing release guard exits before ordinary phase/count telemetry.
  READY_ENABLED=0
else
  case "$DRAFT_COUNT" in
    ''|*[!0-9]*) echo "ERROR: draft platform count missing or malformed." >&2; exit 1 ;;
  esac
  case "$READY_ENABLED" in
    0|1) : ;;
    *) echo "ERROR: ready-phase telemetry missing or malformed." >&2; exit 1 ;;
  esac
  if [ "$DRAFT_MODE" != 1 ]; then
    echo "ERROR: draft gate invocation missing or malformed." >&2
    exit 1
  fi
  if [ "$DRAFT_RESULT" = clean ] && [ "$DRAFT_REVIEWED_HEAD" = "$LIVE_HEAD" ]; then
    :
  elif [ "$DRAFT_RESULT" = skipped ] && [ "$DRAFT_REASON" = not_configured ] && [ "$DRAFT_COUNT" -eq 0 ]; then
    :
  else
    echo "ERROR: draft GitHub gate has no current-head clean verdict; refuse ready transition." >&2
    exit 1
  fi
fi
if [ "$READY_ENABLED" = 0 ]; then
  IS_DRAFT=$(gh pr view "$PR_NUMBER" --json isDraft --jq '.isDraft')
  case "$IS_DRAFT" in
    true)
      ./scripts/development-workflow/pr-ownership-guard.sh --pr "$PR_NUMBER" --expected-branch "$BRANCH"
      gh pr ready "$PR_NUMBER"
      ;;
    false) : ;;
    *) echo "ERROR: draft state unavailable; refuse ready transition." >&2; exit 1 ;;
  esac
fi
./scripts/development-workflow/pr-review-loop.sh "$PR_NUMBER" --branch "$BRANCH"
```
<!-- protocol-91-ready-transition:end -->

A nonzero loop exit stops this sequence. Retain its reason (including rate-limit
reset telemetry), address fixable findings through the existing fixer flow, and
rerun at the current head. Never run `gh pr ready` as a workaround. For a resumed
PR already ready, this preflight still requires fresh draft-phase evidence (or the
identity-bound intentional release skip) before
continuing the full loop; it does not undo an existing ready state.
The legacy `--pre-after-clean-only` flag remains an alias for
`--draft-github-only` during the transition release. See Protocol 93's
**Draft GitHub gate before ready-phase reviewers** runbook for phase telemetry.

After running the helper script (it reads `.ai-dev-workflow.yaml` for the platform list automatically):

```bash
./scripts/development-workflow/pr-review-loop.sh <pr_number> --branch <branch_name>
```

**Carry the settle verdict forward.** The loop does not merely report `clean`;
since issue #1556 it settles first — for CodeRabbit it waits for a *submitted*
review for the current HEAD and then for a quiet period — and reports how that
went in `POST_CLEAN_*` key=value lines. Step 8a consumes them (Check 0.6 and
Step 8a.1), so keep the loop output and export those lines into the
environment the checklist runs in. The values are plain tokens (digits, an
ISO-8601 timestamp, or a reason word); the pattern below admits nothing else:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
# Drop settle telemetry from any earlier invocation first. A loop that exits
# before emitting POST_CLEAN_* (outer timeout, interruption, API failure)
# must leave Check 0.6 with nothing — not with the previous HEAD's verdict.
for settle_var in $(env | grep -oE '^(POST_CLEAN|LOCAL_AI)_[A-Z_]*' || true); do
  unset "$settle_var"
done
loop_out="$(mktemp)"
loop_status=0
./scripts/development-workflow/pr-review-loop.sh <pr_number> --branch <branch_name> > "$loop_out" 2>&1 || loop_status=$?
cat "$loop_out"
if [ "$loop_status" -ne 0 ]; then
  echo "Reviewer loop exited ${loop_status}: act on its RESULT=/REASON= lines (needs_fixes, escalate, ...). Do not enter Step 8a on this run."
  if [ "$loop_status" -eq 4 ]; then
    rewait="$(grep -E '^NO_VERDICT_REWAIT=' "$loop_out" | tail -n 1 | cut -d= -f2- || true)"
    echo "waiting_on_reviewer: NO_VERDICT_REWAIT=${rewait:-<absent>}. Re-run Step 7 once, immediately, with the same PR_REVIEW_LOOP_RUN_ID only when it is 'available'; otherwise stop as Waiting on reviewer."
  fi
else
  settle_kv="$(mktemp)"
  grep -E '^(POST_CLEAN|LOCAL_AI)_[A-Z_]+=[A-Za-z0-9:_-]*$' "$loop_out" > "$settle_kv" || true
  while IFS='=' read -r key value; do
    export "$key=$value"
  done < "$settle_kv"
fi
```

Re-export after every invocation: a fixer cycle re-runs the loop, and the
settle fields belong to the latest HEAD only — which is why the block clears
them before running and exports nothing on a non-zero exit. A new session that
cannot produce them re-runs Step 7 rather than guessing (Check 0.6 fails
closed).

Interpret the result as follows:

| Result                                  | Action                                                                                                                                                                                                                                                                                                                                                                                     |
| --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `clean`                                 | Summary comment posted automatically by the script. If `ADVISORY_LABELS` is non-empty, document a disposition for each advisory finding and update the summary comment before proceeding — see "Advisory finding dispositions" in `93-automated-reviewer-loop-protocol.md`. Then continue to Step 7b (implementation PRs) → Step 8 → **Step 8a** (which contains the mandatory GraphQL `reviewThreads` pre-Check-4 gate). **Do NOT apply `ready-for-human-review` directly from this step** — `clean` from the script only means no blocking inline comments or `CHANGES_REQUESTED` reviews were found; it does NOT mean all review threads are resolved. The GraphQL check in Step 8a is the authoritative gate. |
| `skipped`                               | Continue to Step 7b (implementation PRs) then Step 8 (no summary comment posted — Step 8c skips the check)                                                                                                                                                                                                                                                                                 |
| `needs_fixes` with `REASON=head_moved_during_run` | The PR head changed while the reviewers ran, so the clean verdict describes a commit the PR has left. Nothing to fix and no fixer to dispatch: run Step 7 again for the current HEAD. Does not count toward `cycle`.                                                                                                                                                                           |
| `needs_fixes` and `cycle < max_cycles`  | Summary comment posted or updated automatically by the script. Increment `cycle`, dispatch the matching fixer agent, wait for a push (the fixer adds its entry with `model-used-section.py add`, see [Model Used entry](#model-used-entry-after-pushing-to-an-open-implementation-pr)), then run Step 7 again                                                                                                                                                                                                                        |
| `needs_fixes` and `cycle >= max_cycles` | Summary comment posted or updated automatically by the script. Escalate to human                                                                                                                                                                                                                                                                                                          |
| `needs_rerun` (exit code 3)             | (Reserved — not currently emitted.) Treat as `escalate` if encountered unexpectedly.                                                                                                                                                                                                                                                                                                      |
| `waiting_on_reviewer` (exit code 4) with `NO_VERDICT_REWAIT=available` | No verdict yet (#1789): a reviewer's wait budget ran out with no verdict and no failure evidence. Re-run Step 7 **once, immediately**, with the same `PR_REVIEW_LOOP_RUN_ID`. Do not dispatch a fixer, do not increment `cycle`, and do not apply a readiness label. The re-run adopts the request the first run recorded and posts no duplicate review request. |
| `waiting_on_reviewer` (exit code 4) with `NO_VERDICT_REWAIT=used` | The automatic re-wait for this revision already ran. Stop this local runner as **Waiting on reviewer**: name `PENDING_REVIEWER`, `PENDING_REVIEW_HEAD_SHA`, the request time (`PENDING_REVIEW_REQUESTED_AT`), and the waited seconds (`PENDING_REVIEW_WAITED_SECONDS`), plus the failure statement below. Human action: re-run the reviewer loop later on the same revision, or investigate the platform if it still has not answered. Do not dispatch fixes, post duplicate triggers, apply readiness labels, enter CI readiness gates, or merge. This is not an escalation. |
| `waiting_on_reviewer` (exit code 4) with `NO_VERDICT_REWAIT=untracked` | Stop as **Waiting on reviewer** exactly as for `used`, without the automatic re-wait: the once-per-revision bound cannot be enforced without a stable `PR_REVIEW_LOOP_RUN_ID` or a persisted waiting entry. |
| `waiting_on_reviewer` (exit code 4) with `NO_VERDICT_REWAIT` absent or any other value | Treat as `untracked`: stop as **Waiting on reviewer** without the automatic re-wait. This fails closed, so a result the runner cannot place within the once-per-revision bound never re-runs Step 7 automatically. |
| Result of the automatic re-wait run | Act on it with its own row in this table (`clean`, `needs_fixes`, `escalate`, or a `waiting_on_reviewer` row). |
| `escalate` with `REASON=pr_ownership_branch_required`, `REASON=pr_ownership_mismatch`, or `REASON=pr_ownership_unverified` | The loop stopped before any side effect: the PR number passed to it is not verified as the PR of `--branch` (or, without `--branch`, of the workflow branch checked out where it ran), issue #1444. For `pr_ownership_branch_required`, re-run with `--branch <branch_name>`. No summary comment was posted and nothing on the PR changed. Do not dispatch a fixer. Re-resolve this item's PR with `gh pr view --json number` on the item branch and re-run Step 7 with that number; if the PR cannot be resolved, stop with `pr_ownership_refused` (`guardrails-enforcement.md` section 4) and include the `PR_OWNERSHIP_*` lines. |
| `escalate`                              | Summary comment posted automatically by the script. Escalate to human                                                                                                                                                                                                                                                                                                                      |

**Failure statement in a Waiting on reviewer stop (#1789).** Read it from the
waiting run's own output, never from an earlier run:

- `NO_FAILURE_DETECTED=1`: state that no reviewer failure was detected.
- `NO_FAILURE_DETECTED=0` with a non-empty `FAILED_PEER_PLATFORMS`: do not say
  that no failure was detected. Name each listed platform as carrying failure
  evidence with `reviewer-failed` applied, and add the human action "fix the
  failed peer's problem and re-run the loop". The pending platform is still
  reported as Waiting on reviewer, and the `available` re-wait row still
  applies.
- `NO_FAILURE_DETECTED=0` with `FAILED_PEER_PLATFORMS` absent or empty: state
  that `reviewer-failed` was applied, without naming a peer.
- `NO_FAILURE_DETECTED` absent or any other value: make no failure statement
  either way. This fails closed: an unknown value never becomes "no failure
  was detected".

The re-wait does not count toward `max_cycles`: the loop counts only
`needs_fixes` / `needs_rerun` entries, and the runner increments `cycle` only
when it dispatches a fixer. See "Reviewer wait budgets and outcome classes" in
[`93-automated-reviewer-loop-protocol.md`](93-automated-reviewer-loop-protocol.md#reviewer-wait-budgets-and-outcome-classes-1789)
for the outcome classes, budgets, precedence, and the `reviewer-failed` label
rule.

### PR-Agent "Possible Issue" advisory labels

When `pr-review-loop.sh` returns `RESULT=clean` with `ADVISORY_LABELS` containing
`Possible Issue` entries, PR-Agent flagged advisory concerns but no hard-blockers.
**No orchestrator action is required.** The script auto-acknowledges these findings
and exits clean. See `93-automated-reviewer-loop-protocol.md` for the full advisory
label disposition rules.

**Step 7a summary (Internal Review Gate) is still agent-owned.** The script-posted summary covers Step 7 (external automated reviewers) only. The Step 7a summary comment (`### Step 7a Internal Review Gate Summary`) must still be posted by the orchestrator/agent after the internal review gate completes. Do not conflate the two: they serve different verification purposes and are checked by different gates.

### Re-query reviewThreads after each push (mandatory)

**After every push that addresses reviewer feedback — including the push that causes `pr-review-loop.sh` to return `clean` — you MUST NOT apply `ready-for-human-review` before the GraphQL `reviewThreads` pre-Check-4 gate in Step 8a runs and passes.**

Do not rely on thread state observed before the push, and do not rely on the reviewer loop script's exit code as a thread-resolution signal. Bot reviewers (CodeRabbit, Devin, or any configured platform) may open new review threads within seconds of a push landing. Thread state cached from before the push will not include these new threads.

The required sequence after each fixer push is:

1. Push the fix commit.
2. Run `pr-review-loop.sh` (wait for bot response and poll for `clean` / `needs_fixes`).
3. **Re-issue the GraphQL `reviewThreads` query** (the same query in Step 8a's pre-Check-4 gate) to get the current thread state for the latest push.
4. If new unresolved threads are found: treat this as `needs_fixes` — handle them (dispatch a fixer or resolve via reply), then repeat from step 1.
5. Only when the re-issued query returns no unresolved bot-authored threads: proceed to Step 7b (implementation PRs) then Step 8.

**This check is not optional and cannot be skipped, even when the review loop script reported `clean`.** The script checks review state (blocking inline comments and `CHANGES_REQUESTED` reviews), not the resolved/unresolved state of `reviewThreads`. New threads created by a push may appear after the script's poll window closes. The GraphQL query is the only authoritative source for thread resolution state.

> **Critical — `clean` does not mean threads are resolved**: The reviewer loop script (`pr-review-loop.sh`) classifies some CodeRabbit findings as advisory/non-blocking and exits `clean` without requiring those threads to be marked resolved. An agent that equates `RESULT=clean` with "all threads resolved" will apply `ready-for-human-review` while unresolved threads remain on the PR. Always treat the GraphQL `reviewThreads` query result as the sole authoritative signal for thread resolution state — never the script exit code.

### Blocking vs. suggestion classification

When an automated review platform returns inline comments, classify them before deciding whether the PR needs fixes.

- Treat a comment as a **soft suggestion** only when every non-empty, non-code line starts with an advisory prefix such as `Consider`, `You might`, `An alternative`, `Optionally`, `It could be cleaner to`, `Perhaps`, `Maybe`, `You could`, `One option is`, or `Alternatively`.
- Treat any other inline comment as **blocking**.
- Treat `CHANGES_REQUESTED` reviews from any automated reviewer as **blocking**. Treat `COMMENTED` reviews from Devin as **blocking** when the body starts with `**Devin Review**` OR when the review is accompanied by unresolved inline PR review comments from `devin-ai-integration[bot]`; a `COMMENTED` Devin review is non-blocking only when neither condition holds. For other platforms, `COMMENTED` reviews are not automatically blocking. See `93-automated-reviewer-loop-protocol.md` for full Devin blocking classification rules.

Soft suggestions may be reported in summaries, but they do not change the loop result to `needs_fixes`. Any blocking finding does.

### Inline fix rule (attempt before sub-agent dispatch)

Before dispatching a fixer sub-agent, check whether ALL blocking findings are **mechanical** — meeting every one of these criteria:

1. **Single file across the batch**: all blocking findings reference the **same single file** (one file total across the batch — not one file per finding). If two findings name two different files, the inline path does not apply; dispatch a sub-agent.
2. **Fully described**: each finding's body completely and unambiguously specifies the change (e.g., "replace `grep '^\s*'` with `grep '^[[:space:]]*'`", "add `--limit 100` to the `gh issue list` call", "remove the `states:OPEN` argument").
3. **Small scope**: the total estimated change across all blocking findings is ≤ 5 lines.

**When ALL criteria are met — apply the fixes directly** in the current session using Edit/Bash tools:

1. If this runner works in a worktree, in a batch or not, complete the
   pre-mutation isolation self-check above before any inline edit,
   branch-changing command, commit, push, PR mutation, or tracker mutation. Stop before mutation if the check fails.
2. Apply every blocking finding in one pass. For substantial fixer work, create
   coherent local checkpoint commits after completed logical sub-parts so
   partial progress survives runner interruption.
3. Push once after all addressable fixes for the current reviewer-loop cycle
   are complete. Do not push after each individual fix or checkpoint commit.
   Use descriptive commit messages for the final local commit sequence.
   _(Push before resolving threads — if push fails, threads must not be falsely
   marked resolved.)_ After the push on an implementation PR, add this
   runner's Model Used entry with `model-used-section.py add`
   ([Model Used entry after pushing to an open implementation PR](#model-used-entry-after-pushing-to-an-open-implementation-pr)).
4. Reply to each finding's review thread with the fix description and commit SHA.
5. Resolve each addressed thread via the GraphQL `resolveReviewThread` mutation.
6. **Increment `cycle`** (the same counter used in the sub-agent loop). Inline fix retries are bounded by `max_cycles` exactly like sub-agent retries — the inline path is a faster lane, not an unbounded one.
7. Run `pr-review-loop.sh` again from the top of Step 7. If it returns `clean`, proceed normally. If the loop still reports unresolved blocking findings **and** `cycle >= max_cycles`, escalate to human (the just-pushed fix is always given a chance to be verified before escalating).

**Do not dispatch a sub-agent for mechanical findings.** Sub-agent startup overhead (context loading, planning) typically costs 10–20 minutes for changes that take 30 seconds to apply directly.

**When ANY criterion fails** — fall through to the sub-agent dispatch path below. The inline path is a fast lane, not a mandatory gate. When in doubt about whether a finding is fully described or single-file, dispatch the sub-agent.

**Fixing agent by PR branch type:**

| PR branch prefix                                  | Compatibility fixer to dispatch when direct fixes are needed |
| ------------------------------------------------- | ------------------------------------------------------------ |
| `spec/*`                                          | `spec-reviewer`                                              |
| `implementation-plan/*`                           | `implementation-plan-reviewer`                               |
| `feature/*` / `refactor/*` / `fix/*` / `hotfix/*` | `code-reviewer`                                              |

**Fixer agent worktree isolation rule (mandatory):**

When you work in a worktree, in a batch or not, give every agent you dispatch `isolation: "worktree"`, the resolved absolute worktree path, the expected branch and the mutation classification. Give the artifact repo root and the approved base branch too to every agent that may make changes, fixers included. Pass `BATCH_CONTEXT=true` only when this run is part of a batch; never set it to turn on the worktree limits.

Fixer agents that run without these values will use main-repo absolute file paths in `Read`/`Edit`/`Write` calls while committing via the worktree git context — causing their changes to be written to the main working tree and left uncommitted on the integration branch instead of on the isolated feature branch.

Required fixer handoff values (whenever this runner works in a worktree):

- `BATCH_CONTEXT=true` — only when this run is part of a batch
- `WORKTREE_PATH=<resolved-absolute-worktree-path>` — the same path used when this item was first dispatched
- `EXPECTED_BRANCH=<branch>`
- `ARTIFACT_REPO_ROOT=<artifact-owning-repo-root>`
- `APPROVED_BASE_BRANCH=<base-branch>`
- `MUTATION_CLASSIFICATION=mutating`
- `isolation: "worktree"`
- The explicit branch-skip instruction: "Your worktree `<worktree-path>` is already on branch `<branch>`. Do NOT run `git checkout develop`, `git checkout -b`, `git switch`, `git reset`, or `git restore` from the main repo root. Confirm `pwd -P` equals `<worktree-path>` or begins with `<worktree-path>/` before any git state-changing command."

**Fixer agent batching rule (mandatory):**

When dispatching a fixer agent, include the following explicit instruction:

> **Critical batching rule**: Do NOT address findings one-by-one with a separate push after each fix. Reviewer bots (e.g. Devin) start a new review cycle within 5–8 minutes of each push. If you push before all addressable fixes are done, the reviewer will start re-reviewing stale state while you are still working — creating a "one cycle behind" loop that can spin for dozens of cycles.
>
> Required sequence for every fixer dispatch:
>
> 1. **Read ALL blocking findings first** — before touching any file, collect the complete list of open blocking findings from the current review cycle.
> 2. **Apply ALL addressable fixes** — implement every fix you can address in this dispatch, across all files.
> 3. **Use local checkpoint commits when useful** — for substantial fixer work,
>    create coherent local checkpoint commits after completed logical sub-parts
>    so partial progress survives runner interruption.
> 4. **Push once after all addressable fixes** — push only after all addressable
>    fixes for the current reviewer-loop cycle are complete. Do not push after
>    each individual fix or checkpoint commit.
> 5. **Record your model** — on an implementation PR, right after the push, add
>    your own Model Used entry with `model-used-section.py add --pr <n>
>    --expected-branch <branch>` (stage `Review fix` or `CI fix`), choosing the
>    values per `docs/workflow/development-workflow/model-used-section.md`.
>    A non-zero exit is reported, never a reason to stop.
>
> Findings that cannot be addressed in this dispatch (e.g. require a human decision, are out of scope, or are genuinely contradictory) should be noted and left for human review. Do not skip a push just because one finding is unresolvable — push the rest.

### Attempt-context injection rule (Step 7 fixer dispatch)

This rule governs what the orchestrator prepends to the fixer agent's prompt on each
dispatch. It applies to fixer agents dispatched from this step only (Step 7 external
automated reviewers); Step 7a (internal review gate) fixer cycles are unaffected.

**First dispatch (cycle = 1)**

No attempt-context prefix is added. The fixer receives only the standard
blocking-findings list and the batching rule above.

**Retry dispatches (cycle ≥ 2)**

Before dispatching the fixer, the orchestrator prepends an attempt-context header
to the fixer's prompt using the following format:

> Attempt N/M: prior attempt(s) tried [per-attempt summaries]. The following findings
> remain open: [standard blocking-findings list]. Try a different approach for each
> remaining finding.

Where:

- `N` = the current `cycle` value (matches the loop's `cycle` counter exactly)
- `M` = `max_cycles` (the loop escalation limit — default: 10)
- `[per-attempt summaries]` = one entry per prior dispatch, each one-to-two plain-language
  sentences describing what that attempt changed and which findings it addressed or left
  open. Derive each entry from the PR feedback ledger and the fixer's commit message /
  response for that cycle.
- `[standard blocking-findings list]` = the same findings list passed in any dispatch —
  the attempt-context prefix does not replace it

**Accumulating summaries across retries**

For cycle N, include summaries for all N-1 prior attempts, not only the most recent.
Each entry should be keyed to its cycle number for clarity:

> Attempt 1: rewrote the `foo()` function signature in `bar.sh`; MD009 trailing-space
> finding on line 42 remained open.
> Attempt 2: removed trailing space on line 42; `relative-links` finding on `baz.md`
> remained open.

**Fallback when no prior-attempt summary is available**

If no summary was recorded for a prior attempt (e.g., the fixer did not respond or
the attempt had no ledger entries), use the minimal fallback:

> Attempt N/M: prior attempt did not fully resolve all findings. Try a different approach.

**Reappearance notation**

When a finding that was marked `resolved` in a prior cycle reappears in the current
ledger (same `(platform, path, body_snippet)` key, status reverted to `open`), the
per-attempt summary for the cycle in which it was "resolved" must note the reappearance:

> Attempt 2: removed trailing space on line 42 (fix did not hold — finding reappeared
> in cycle 3).

**In-session state only**

Attempt summaries live in the orchestrator's in-session state for the duration of the
PR's review loop. They are not persisted to disk or to any external tracker. They are
discarded when the orchestration session ends.

### Loop parameters

| Parameter       | Value  | Description                                                        |
| --------------- | ------ | ------------------------------------------------------------------ |
| `poll_interval` | 2 min  | Time to wait between review status checks (30 s on documentation branches; 60 s for Codex GitHub) |
| `max_wait`      | per platform | Each reviewer's own wait budget: 2400 s for Bugbot, 1800 s for Codex GitHub, 1200 s for the others, configurable under `review.wait_budgets` (Protocol 93); a wait that runs out is No verdict yet, re-waited once per revision |
| `max_cycles`    | 10     | Max number of times a fixing agent is dispatched before escalating |

---

## Step 7b: Regression Label (Implementation PRs Only)

After Step 7 completes with result `clean` or `skipped`, and **before** entering Step 8, apply the `ready-for-regression` label on implementation PRs to trigger configured real regression CI checks, or an explicitly enabled placeholder regression workflow.

**Applies to**: PRs on branches `feature/*` (or `feat/*`), `fix/*`, `refactor/*`, `hotfix/*`, `backport/*` (including `backport/hotfix/*`)
**Does not apply to**: PRs on branches `spec/*`, `implementation-plan/*`, or graduation PRs (`develop-<slug>` → `develop`) — see the label derivation table in Step 8a for the graduation PR exemption (BR-6)

> **`refactor/*` is not exempt**: `refactor/*` branches require `ready-for-regression` exactly like `fix/*` and `feature/*` branches. Refactors that reach `ready-for-human-review` without this label will bypass e2e/regression CI. Apply the label unconditionally for any `refactor/*` PR — do not infer exemption from the content of the refactor (e.g., "it's documentation-only" or "it changes no logic").

**`BATCH_CONTEXT=true` — this step is mandatory and must not be skipped in parallel dispatch**: When agents are dispatched with `BATCH_CONTEXT=true`, they follow a compressed execution path (worktree isolation, branch-skip rules, reduced context). Step 7b is a required step in that path and must be executed **between Step 7 and Step 8** without exception for **all** implementation branch types (`feature/*`, `feat/*`, `fix/*`, `refactor/*`, `hotfix/*`, `backport/*`). The orchestrator's Step 5.1 catches a missing label at the end of the batch, but the agent is the primary responsible party and must not rely on Step 5.1 as a fallback.

> **Readiness labels are helper-applied only (issue #1408).** Agents **must not call `gh pr edit --add-label ready-*`** directly, and **must not call `apply-readiness-labels.sh` for a `ready-*` label** unless the helper's own gate runs first. Readiness labels are input to the merge gates (`run-epic-delegated-gate.sh`, `batch-merge.sh`, `workflow-next-action.sh`), so a label applied on an agent's judgement asserts readiness no reviewer verdict supports. An agent that applies one by hand has not completed this step — it has skipped it.

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
./scripts/development-workflow/pr-ownership-guard.sh --pr <pr_number> --expected-branch <branch_name> || exit $?
# Only for implementation PRs (feature/*, feat/*, fix/*, refactor/*, hotfix/*,
# backport/*). The helper refuses unless every configured ready-phase
# reviewer check run is `completed` for the current head SHA and the reviewer
# posted no blocking findings on that SHA. It emits RESULT= and REASON= for the
# run summary.
./scripts/development-workflow/apply-readiness-labels.sh \
  --pr <pr_number> --label ready-for-regression
```

`RESULT=labeled` (exit 0) means the gate passed and the label is on the PR. `RESULT=refused` (exit 1) carries the reason — `reviewer-check-absent`, `reviewer-check-not-completed`, `reviewer-unavailable`, `blocking-findings`, or `ci-failing` — and is a stop: return to Step 7 rather than labelling. `reviewer-unavailable` covers a `neutral` Bugbot check run paired with a usage/spend-limit notice, where the reviewer never actually reviewed. `RESULT=escalate` (exit 2) means the PR state could not be read; do not label, and report the `REASON`. A **pending** check does not refuse this label — Step 7b runs before the Step 8 CI loop, and this label is what starts the configured regression workflow.

This label triggers the `e2e-regression.yml` workflow (or project-specific equivalents). The template placeholder remains inactive unless explicitly enabled; downstream real regression suites should keep this label gate when they replace the placeholder. Step 8's CI loop (`pr-ci-loop.sh`) will then naturally pick up configured e2e checks as part of its green/red polling via `statusCheckRollup`.

Applying a label that already exists is a no-op. When the label is already present from a previous cycle, the `synchronize` event from the latest push will have already re-triggered the workflow.

Skip this step entirely for spec and plan PRs, and for graduation PRs (`develop-<slug>` → `develop`).

### Step 7b completion confirmation

After applying the label, **verify it was applied successfully** before proceeding to Step 8:

<!-- workflow-shell-contract: bash-zsh -->
```bash
# Verify ready-for-regression label is present (implementation PRs only):
labels=$(gh pr view <pr_number> --json labels --jq '.labels[].name')
grep -qx 'ready-for-regression' <<<"$labels" && echo "✅ Step 7b complete: ready-for-regression label verified"
```

If the verification fails (label not present), do not proceed to Step 8. Re-run `apply-readiness-labels.sh` (never `gh pr edit --add-label` directly — issue #1408) and verify again. This confirmation is required — Step 8a will block on a missing label and force a CI loop re-run, wasting cycles.

See [`integrations/e2e-regression.md`](../integrations/e2e-regression.md) for the full integration guide, including downstream customization.

---

## Step 8: CI Loop

**Guardrails check — delegated merge gate**: After the CI loop and readiness
checks complete (Step 8a), before merging, apply the delegated merge gate from
`guardrails-enforcement.md` section 3 Gate 5. When `stages.<stage>.may_merge_pr`
is `true` in the effective guardrails, assemble the evidence object and run:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
./scripts/development-workflow/run-epic-risk-classifier.sh \
  --pr <pr-number> --max-risk <stages.<stage>.max_merge_risk>

./scripts/development-workflow/run-epic-delegated-gate.sh --merge-session "$MERGE_SESSION" --input <evidence-file>
```

**Security-sensitive advisory evidence (BR8, BR9, AC8, AC9)**: the assembled
evidence file must include `.securityAdvisories[]` (the reconciled tracker
output from `security-advisory-tracker.sh reconcile`) and
`.securityAdvisoryDecisionEvents[]` (raw candidate decision-comment
references) identically whether the caller is `/run-item`, `/run-items`, or
`/run-epic` — this requirement is not conditioned on a resolved `/run-epic`
scope and is evaluated as part of the gate's normal reasons cascade, not a
new short-circuit. When any `.securityAdvisories[]` entry's reconciled
status is `pending`, `run-epic-delegated-gate.sh` returns `decision:
"human_required"` with a `security_sensitive_advisory_pending` reason and
blocks delegated merge regardless of `mode`, `may_merge_pr`, or unrelated
checkpoint state (see the "Security-sensitive advisory classification"
subsection of [`93-automated-reviewer-loop-protocol.md`](93-automated-reviewer-loop-protocol.md)
for how that evidence is produced, and the `security-advisory-decision-required`
label that mirrors it on the PR itself).

Merge through the normal repository path only when the gate returns
`merge_allowed` **and** every required-evidence check in section 3 Gate 5 of
`guardrails-enforcement.md` passes. If the gate reports
`exceptional_bypass_authorized`, do not treat it as normal delegated merge
authority: follow the canonical exceptional-bypass policy in
[`guardrails-enforcement.md`](../guardrails-enforcement.md) Gate 5, immediately verify
the live PR state, and update the same audit marker with `merged` or `failed`.
Any head SHA, fingerprint, CI, reviewer, or check-state drift returns to Gate 5
for fresh authorization. For medium-risk decisions, include a complete "why safe
to merge" explanation. A risk classified above the stage `max_merge_risk` stops
the run and names the `high_risk_change` guardrail.

After readiness, branch on the effective merge authority:

- `merge_granted` (`stages.<stage>.may_merge_pr: true`, or an accepted
  invocation override such as `--may-merge` within the resolved guardrails):
  `ready-for-human-review` and `ready-for-regression` are intermediate
  readiness evidence. Continue through the delegated merge gate and approved
  merge path for the in-scope PR. Do not report the item terminal while it is
  merely ready unless a named post-readiness gate blocks merge.
- `merge_denied` (`stages.<stage>.may_merge_pr: false`, `--no-may-merge`, or no
  delegated merge authority): do not execute merge commands. Report
  `ready_human_merge`, leave the PR at the human handoff, and name the exact
  denying policy value plus the next human action.

If merge authority is granted but a named post-readiness gate fails, report
`merge_blocked` with the failed gate and human action. If this runner stops at
readiness in a merge-granted run without a named blocker, the terminal outcome
is `policy_inconsistent`, not ready or done.

When the gate returns `merge_allowed`, the item run does **not** stop at
`ready-for-human-review`. Continue through the repository-approved merge path,
verify GitHub reports the PR as `MERGED`, delete or prune the merged branch as
appropriate, run `post-merge-cleanup.sh` for the correct base branch, and perform
the live tracker verification described in Step 10 before reporting the item
terminal.

**Only after Step 7 (and Step 7b for implementation PRs) has completed**, wait for required checks to settle.

**Same foreground rule as Step 7 applies here.** Do not start `pr-ci-loop.sh` in the background and end your turn to wait for it — the completion notification is delivered to your dispatcher, not to you, and ending your turn while it runs parks you permanently, indistinguishable from a dead runner. Run it in the foreground, or poll it yourself in the same turn until it returns a terminal result.

Prefer the helper script:

```bash
./scripts/development-workflow/pr-ci-loop.sh <pr_number>
```

If a local watch/poll command exits before GitHub has reached a final state,
treat that as an incomplete observation, not as a terminal item state. Re-query
`gh pr view <pr_number> --json statusCheckRollup,labels,isDraft,headRefOid`,
judge only the latest run per check (see "Superseded runs" below), and re-run
`pr-ci-loop.sh` whenever required checks are still pending/queued or the
regression label was just applied. A
same-session runner must continue the Step 8 loop until the helper returns
`green`, `red`, or `timeout`; only `red` and `timeout` trigger the actions in the
table below.

**Superseded runs (issue #1559):** `statusCheckRollup` keeps every run of a
check for the head SHA, not only the current one. A check that failed and then
passed on re-run appears twice — PR #1547 carried `policy failure 05:26:31` and
`policy success 05:28:16` for one SHA. "0 non-green checks", counted over the
raw rollup, is therefore **not** a reliable readiness assertion: it reports
superseded failures as current, and a queued re-run can hide behind the result
it replaces. Read CI state through `pr-ci-loop.sh` or, for a raw
`gh pr view --json statusCheckRollup` payload, pipe it through
`normalize_status_check_rollup` from `scripts/development-workflow/workflow-lib.sh`
first. That helper is the single deduplication every workflow script uses: it
keeps the latest run per check (status context, or workflow plus check name)
and treats a not-yet-started re-run as the latest. A failure that is still
the latest run stays a failure. The REST `commits/<sha>/check-runs` endpoint
has the same property: its default `filter=latest` means latest per check
suite, and another run of a workflow reports in a new suite. It also carries no
workflow name, so `latest_check_runs_for_sha` (same file) first tags each run
with its workflow — keeping same-named jobs of different workflows apart — and
then applies the same definition before anything is counted.

Interpret the result as follows:

| Result    | Action                                                                                                         |
| --------- | -------------------------------------------------------------------------------------------------------------- |
| `green`   | Proceed to Step 8a (label readiness checklist) → Step 8b (tracker status) → Step 8c (independent verification) |
| `red`     | Apply `needs-fixes`, dispatch the matching fixer agent, wait for a push (the fixer adds its `CI fix` entry with `model-used-section.py add`, see [Model Used entry](#model-used-entry-after-pushing-to-an-open-implementation-pr)), then return to Step 7 |
| `timeout` | Escalate to human; do not apply `ready-for-human-review`                                                       |

---

## Step 8a: Label Readiness Checklist (Hard Gate)

**Before applying `ready-for-human-review`**, verify all required readiness conditions are met. This is a hard gate — do not skip or defer.

> **Warning — `pr-review-loop.sh clean` does NOT authorize applying `ready-for-human-review`**: A `clean` exit from the reviewer loop script means no blocking inline comments or `CHANGES_REQUESTED` reviews were detected. It does NOT mean all review threads are resolved. The GraphQL `reviewThreads` pre-Check-4 gate below (exit code 4) is the only authoritative check for thread resolution state. Agents that skip this gate and apply the label based solely on the script's `clean` result will leave unresolved bot-authored threads on the PR. Run this checklist in full every time — including the GraphQL pre-Check-4 gate — regardless of what Step 7 reported.

### Exit code contract

| Exit Code | Meaning                                                                                          | Action                                              |
| --------- | ------------------------------------------------------------------------------------------------ | --------------------------------------------------- |
| 0         | PR is ready (CI green, non-draft, regression label verified for implementation PRs, no unresolved threads) | Apply `ready-for-human-review`               |
| 1         | PR is still in draft                                                                             | Return to the ready-transition preflight first                             |
| 2         | `ready-for-regression` label applied this run                                                    | Re-run Step 8 (pr-ci-loop.sh) before returning here |
| 3         | `ready-for-regression` label missing at pre-Check-4 gate                                         | Apply label, re-run Step 8                          |
| 4         | Unresolved review threads at pre-Check-4 gate                                                    | Resolve threads, push fixes, re-run checklist       |
| 5         | CI not green at readiness gate                                                                    | Run Step 8 (pr-ci-loop.sh) and fix failing checks   |
| 6         | Late-arriving review threads detected after label application                                     | Remove `ready-for-human-review`, add `needs-fixes`, return to Step 7a |
| 7         | Latest reviewer-loop summary is missing or has a non-clean terminal result                       | Do not label ready; escalate or return to reviewer loop |
| 8         | Documentation-stage alignment mismatch on `spec/*` or `implementation-plan/*` PR                 | Remove stale readiness, add/update warning, add `needs-fixes`, correct or escalate |
| 9         | Residual gate missing, blocked, or escalated for broad-scope work                                | Keep out of readiness; fix residuals, add `needs-fixes`, or escalate |
| 10        | Documentation-stage alignment checker infrastructure failure                                     | Retry checker or resolve GitHub/diff read failure |
| 11        | Complex workflow decision-gate matrix evidence missing or contradictory when applicable          | Keep out of readiness; add `needs-fixes`, complete matrix evidence, and re-run review |
| 12        | Reviewer-loop clean verdict not settled (Check 0.6 / 0.6b): `POST_CLEAN_*` or `LOCAL_AI_*` fields absent, recheck suppressed, platform never submitted a review, settle window exhausted while the platform was active, `POST_CLEAN_HEAD_SHA` differs from the live PR head, or `LOCAL_AI_HEAD_CURRENT` is not exactly `1` when `LOCAL_AI_CONFIGURED=1` | Do not label ready; re-run Step 7, export its `POST_CLEAN_*` and `LOCAL_AI_*` fields, and re-enter Step 8a; a second consecutive `POST_CLEAN_SETTLE_TIMEOUT=1` escalates (`settle_never_quiet`) |
| 13        | Internal review gate summary missing, not `APPROVED`, or stale for the live head (freshness guard refused) at the pre-Check-4 gate | Do not label ready; re-run Step 7a at the current HEAD, then re-run this checklist |
| 14        | PR ownership not verified (`pr-ownership-guard.sh` refused: the PR number belongs to another branch or repository, or could not be resolved) — issue #1444 | Change nothing; re-resolve this item's PR with `gh pr view --json number` on the item branch and re-run this checklist |

When adding a new gate to this checklist, allocate the next unused exit code and update this table. Exit codes must not collide.

> **Critical**: For implementation PRs (`feature/*`, `feat/*`, `fix/*`, `refactor/*`, `hotfix/*`, `backport/*`), you **must** confirm that `ready-for-regression` was applied in Step 7b **before** reaching this checklist. If it was not, apply it now (see Check 2 below) — do not proceed to `ready-for-human-review` without it. The orchestrator's Step 5.1 will catch and correct a missing `ready-for-regression` label, but the agent is the primary responsible party and must not rely on the orchestrator as a fallback.

### Label derivation rule

Required labels are determined by the **branch prefix**, not by the content of the PR (e.g., whether it changes code vs. documentation). An agent must never infer labels from what was changed inside the PR.

| Branch prefix                                    | Requires `ready-for-regression` | When to apply                                                                                                                                                    |
| ------------------------------------------------ | ------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `feature/*` (and the `feat/*` alias)             | Yes                             | Step 7b (before Step 8); confirmed here in Step 8a Check 2                                                                                                      |
| `fix/*`                                          | Yes                             | Step 7b (before Step 8); confirmed here in Step 8a Check 2                                                                                                      |
| `refactor/*`                                     | Yes                             | Step 7b (before Step 8); confirmed here in Step 8a Check 2                                                                                                      |
| `hotfix/*`                                       | Yes                             | Step 7b (before Step 8); confirmed here in Step 8a Check 2                                                                                                      |
| `backport/*` (including `backport/hotfix/*`)     | Yes                             | Step 7b (before Step 8); confirmed here in Step 8a Check 2. See Protocol 03 Path 4 backport readiness steps.                                                    |
| `spec/*`                                         | No                              | —                                                                                                                                                                |
| `implementation-plan/*`                          | No                              | —                                                                                                                                                                |
| `develop-<slug>` (graduation PR, base `develop`) | No — explicitly exempt (BR-6)   | Graduation PRs carry no new implementation; label not required. Do not log the absence as a protocol deviation. See `05b-graduate-development-protocol.md` Step 4. |

Any branch that does not match a recognized prefix above — **other than graduation branches (`develop-<slug>` → `develop`, which are a known and expected non-implementation PR type)** — is treated as non-implementation (i.e., `ready-for-regression` is NOT required), but should be treated as a configuration anomaly and reported to the human.

### Infrastructure Dependency Scan (pre-readiness)

Before running the readiness checklist below, perform a best-effort scan of the PR diff to detect infrastructure dependencies that require human setup before the feature can be safely enabled. This scan runs on **every pass through Step 8a** — including after fixer pushes — so the label and PR body section always reflect the current diff (BR-6).

**Timing**: Run after CI is green and all automated reviewer loops are clean (Step 7 complete), but before applying `ready-for-human-review`. The scan result does **not** block readiness — `needs-setup` co-exists with `ready-for-human-review` (BR-3, BR-4).

**Scan procedure**:

1. Read the PR diff:

   ```bash
   gh pr diff <pr_number>
   ```

2. Scan the diff for infrastructure dependency signals on **added lines** (lines starting with `+`). The following heuristics are best-effort and intentionally incomplete (BR-9 — false negatives are acceptable):
   - **New environment variable references**: added lines matching patterns like `process.env.NEW_VAR`, `os.environ["NEW_VAR"]`, `$NEW_VAR` in shell scripts, or new entries added to `.env.example`, `.env.template`, or similar env-template files.
   - **New GitHub Actions secret references**: added lines in `.github/workflows/**` files that reference `${{ secrets.NEW_SECRET }}`.
   - **New config key additions to environment-specific config files**: added keys in files named `*.env`, `.env.*`, `config/production.*`, or similar deployment-configuration files.
   - **Explicit setup TODO comments added in the diff**: added comments containing phrases like `# TODO: set`, `# Set this to`, `# Required: configure`, or similar that indicate a value must be externally provided.

3. **If one or more signals are found**:

   a. Construct a `## Pre-merge Setup` section listing each detected requirement with (BR-8):
   - Requirement name
   - Type (e.g., environment variable, GitHub Actions secret, DNS record, service account token)
   - Plain-language description of the expected value
   - Where to set it (e.g., GitHub Actions secrets, Railway environment, DNS provider)

   b. Replace any existing `## Pre-merge Setup` section in the PR body with the newly constructed one, then update the PR body. This step runs on every pass through Step 8a (including after fixer pushes), so the section must always reflect the current diff — never accumulate stale or duplicate sections:

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail
   ./scripts/development-workflow/pr-ownership-guard.sh --pr <pr_number> --expected-branch <branch_name> || exit 1
   # Remove any existing ## Pre-merge Setup block (from header to next ## heading or EOF),
   # then append the updated block at the end of the cleaned body.
   CURRENT_BODY=$(gh pr view <pr_number> --json body --jq '.body')
   CLEANED_BODY=$(echo "$CURRENT_BODY" | python3 -c "
   import sys, re
   body = sys.stdin.read()
   # Remove existing ## Pre-merge Setup section (from the heading to next ## heading or end of string)
   body = re.sub(r'\n## Pre-merge Setup\n.*?(?=\n## |\Z)', '', body, flags=re.DOTALL)
   print(body.rstrip())
   ")
   UPDATED_BODY="${CLEANED_BODY}

   ## Pre-merge Setup
   <requirements list>"
   gh pr edit <pr_number> --body "$UPDATED_BODY"
   ```

   c. Apply the `needs-setup` label (BR-1 — the label must always accompany the section):

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail
   ./scripts/development-workflow/pr-ownership-guard.sh --pr <pr_number> --expected-branch <branch_name> || exit 1
   gh pr edit <pr_number> --add-label "needs-setup"
   ```

   **Note**: The `needs-setup` GitHub label must exist in the repository's label settings before this step can succeed. Suggested color: `#fbca04` (yellow). If the label does not exist, create it in the repository's **Issues → Labels** settings first.

4. **If no signals are found**:

   Ensure `needs-setup` is not present and no `## Pre-merge Setup` section exists in the PR body. If either is present from a prior scan (e.g., a previous commit introduced an env var that has since been removed), remove them:

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail
   ./scripts/development-workflow/pr-ownership-guard.sh --pr <pr_number> --expected-branch <branch_name> || exit 1
   # Remove label only if it is currently present (avoids silencing real API/auth errors)
   HAS_SETUP_LABEL=$(gh pr view <pr_number> --json labels --jq '.labels[].name' | grep -c "^needs-setup$" || true)
   if [ "$HAS_SETUP_LABEL" -gt 0 ]; then
     gh pr edit <pr_number> --remove-label "needs-setup"
   fi

   # Remove the ## Pre-merge Setup section from the PR body if present
   # (Read body, strip the section and all content until the next ## heading or EOF, write back)
   CURRENT_BODY=$(gh pr view <pr_number> --json body --jq '.body')
   CLEANED_BODY=$(echo "$CURRENT_BODY" | python3 -c "
   import sys, re
   body = sys.stdin.read()
   body = re.sub(r'\n## Pre-merge Setup\n.*?(?=\n## |\Z)', '', body, flags=re.DOTALL)
   print(body.rstrip())
   ")
   gh pr edit <pr_number> --body "$CLEANED_BODY"
   ```

5. After the scan: proceed to the readiness checklist below. The presence of `needs-setup` is a valid co-label with `ready-for-human-review` and does **not** block this checklist or prevent `ready-for-human-review` from being applied (BR-3). The checklist script does not check for or remove `needs-setup` — it is a deliberate signal, not a stale label.

### Human Checkpoint Label Sync (pre-readiness)

When the run carries an effective checkpoint policy (`checkpoints[]` on the epic
invocation policy or a `checkpoint-policy.json` file saved at policy selection
time), synchronize the `human-checkpoint-required` label and stable PR comment
**after** CI and automated review are clean and **before** applying
`ready-for-human-review`. This runs on every pass through Step 8a — including
after fixer pushes — so label state always reflects current checkpoint
satisfaction.

**Timing**: Run after the infrastructure dependency scan above, after CI and
reviewer-loop checks are clean, and before Check 4 (`ready-for-human-review`
application) in the readiness checklist. This sync step never applies
`ready-for-human-review` by itself; Check 4 is the only label-application path.

**Procedure**:

1. Resolve the linked work item number (`ITEM_NUMBER`) and branch name
   (`BRANCH`) for the PR.
2. Locate the effective checkpoint policy JSON array (from epic handoff metadata,
   `checkpoint-policy.json` in the run working directory, or
   `invocation_policy.effective_policy.checkpoints`).
3. Detect satisfaction from human signals and sync labels:

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail
   ./scripts/development-workflow/pr-ownership-guard.sh --pr "$PR_NUMBER" --expected-branch "$BRANCH" || exit $?
   ./scripts/development-workflow/run-epic-checkpoint-lifecycle.sh sync-pr-labels \
     --pr "$PR_NUMBER" \
     --item "$ITEM_NUMBER" \
     --branch "$BRANCH" \
     --checkpoints-file checkpoint-policy.json \
     --write-checkpoints-file checkpoint-policy.json
   ```

4. When `BLOCKING_COUNT` is greater than zero, keep
   `human-checkpoint-required` and record checkpoint reason plus required human
   action in the `<!-- run-epic:checkpoint-status -->` comment posted by the
   script. Do **not** apply `ready-for-human-review` here. If CI, reviewers,
   documentation-stage alignment, residual gates, and review-thread checks all
   pass, Check 4 applies `ready-for-human-review`; the two labels may coexist
   per protocol 92 BR-11/BR-3.
5. When all applicable checkpoints are `satisfied` or `waived`, the script
   removes `human-checkpoint-required` automatically.
6. During fix cycles (Step 9): when applying `needs-fixes`, do **not** remove
   `human-checkpoint-required` while checkpoints remain `pending`.

**Skip condition**: When no checkpoint policy is in scope for this run (no
`checkpoints[]` and no `checkpoint-policy.json`), skip this subsection.

Run this checklist for **every PR**:

<!-- workflow-shell-contract: bash-zsh -->
```bash
PR_NUMBER=<pr_number>
BRANCH=<branch_name>  # e.g., feature/foo, spec/bar, fix/baz
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source scripts/development-workflow/workflow-lib.sh
TARGET_REPO=$(repo_slug)

# PR ownership (issue #1444): every label and body change below addresses the
# PR by number, so prove it is this item's PR before any of them.
if ! ./scripts/development-workflow/pr-ownership-guard.sh --pr "$PR_NUMBER" \
    --expected-branch "$BRANCH" --repo "$TARGET_REPO"; then
  echo "ERROR: PR #$PR_NUMBER is not verified as the PR of $BRANCH in $TARGET_REPO; nothing was changed."
  exit 14  # Exit code 14 = "PR ownership not verified"
fi

# Determine PR type (implementation vs. spec/plan) from branch_prefix() via
# workflow_branch_is_implementation (#2183), the same classifier the
# readiness-label helper uses.
if bash -c 'source ./scripts/development-workflow/workflow-lib.sh && workflow_branch_is_implementation "$1"' _ "$BRANCH"; then
  IS_IMPLEMENTATION_PR=true
else
  IS_IMPLEMENTATION_PR=false
  case "$BRANCH" in
    spec/*|implementation-plan/*) ;;
    *)
      echo "WARNING: Branch '$BRANCH' does not match a recognized prefix (feature/*, feat/*, fix/*, refactor/*, hotfix/*, backport/*, spec/*, implementation-plan/*). Treating as non-implementation PR. Report this anomaly to the human."
      ;;
  esac
fi

# Check 0: CI must be green on the PR's head SHA.
# This is a hard gate — do NOT apply ready-for-human-review when any check is
# failing or still pending. Run Step 8 (pr-ci-loop.sh) first if CI is not green.
HEAD_SHA=$(gh pr view "$PR_NUMBER" --json headRefOid --jq '.headRefOid')
REPO=$(gh repo view --json nameWithOwner --jq '.nameWithOwner')
# Read every page. The REST default page size is 30 and this repository
# routinely exceeds it: the test matrix is diff-driven and adds one job per
# selected suite, so PR #1568 carried 75 check-runs. A single-page read of
# that head sees 30 of them, and a failure among the other 45 is invisible to
# the very gate that decides "CI is green".
#
# `--slurp` cannot be combined with `--jq`, so each call returns an array of
# whole pages and the aggregation is done by an external jq.
#
# Superseded runs (issue #1559): check-runs' default `filter=latest` is latest
# per CHECK SUITE, and another run of a workflow reports in a new suite —
# PR #1547's head returns both `policy failure 05:26:31` and
# `policy success 05:28:16`. latest_check_runs_for_sha (workflow-lib.sh,
# sourced above) reads every page, tags each run with its workflow so
# same-named jobs of different workflows stay separate, and keeps only the
# latest run per workflow + job via the shared dedupe.
#
# Both reads fail closed. If either endpoint cannot be read, the gate does not
# know the CI state, and "unknown" must never be labelled as green — the same
# rule the CI_TOTAL check below applies to an empty check set.
if ! CHECK_RUNS=$(latest_check_runs_for_sha "$REPO" "$HEAD_SHA"); then
  echo "ERROR: could not read check-runs for $HEAD_SHA — refusing to label on an incomplete CI read."
  exit 5
fi
# check-runs is GitHub Actions/App checks only — it does not include plain
# commit statuses (CodeRabbit, Devin Review, and this repo's own
# "Reviewer-loop completion guard" all post as statuses, not check-runs). A
# PR whose CI signal is entirely statuses would otherwise read CI_TOTAL=0
# below and be refused even when green, and a failing status would not count
# toward CI_FAILING at all. Fold the combined-status endpoint in too.
if ! STATUS_PAGES=$(gh api "repos/$REPO/commits/$HEAD_SHA/status?per_page=100" --paginate --slurp); then
  echo "ERROR: could not read commit statuses for $HEAD_SHA — refusing to label on an incomplete CI read."
  exit 5
fi
# (The combined `/status` endpoint above already reports only the latest
# status per context.)
CI_FAILING=$(printf '%s' "$CHECK_RUNS" | jq '[.[] | select(.status == "completed" and .conclusion != "success" and .conclusion != "skipped" and .conclusion != "neutral")] | length')
CI_PENDING=$(printf '%s' "$CHECK_RUNS" | jq '[.[] | select(.status != "completed")] | length')
CI_TOTAL=$(printf '%s' "$CHECK_RUNS" | jq 'length')
CI_FAILING=$((CI_FAILING + $(printf '%s' "$STATUS_PAGES" | jq '[.[].statuses[]? | select(.state == "failure" or .state == "error")] | length')))
CI_PENDING=$((CI_PENDING + $(printf '%s' "$STATUS_PAGES" | jq '[.[].statuses[]? | select(.state == "pending")] | length')))
CI_TOTAL=$((CI_TOTAL + $(printf '%s' "$STATUS_PAGES" | jq '[.[].statuses[]?] | length')))
if [ "$CI_FAILING" -gt 0 ] || [ "$CI_PENDING" -gt 0 ]; then
  echo "ERROR: CI is not green — ${CI_FAILING} failing and ${CI_PENDING} pending check(s) on $HEAD_SHA."
  echo "Run Step 8 (pr-ci-loop.sh) and resolve all failures before applying ready-for-human-review."
  exit 5  # Exit code 5 = "CI not green at readiness gate"
fi
# "Nothing failed" is not "CI passed" (#1514, #1580). A head can carry zero
# checks — GitHub builds no merge ref for a CONFLICTING PR, so its
# `pull_request` workflows never start — and the counts above are then both
# zero. Refuse that instead of labelling on absence. Step 8's
# CI_EVIDENCE=none / REASON=expected_checks_missing report the same condition.
# Step 8 reports CI_EVIDENCE=unknown when it could not resolve the head or
# read its workflow runs. That is not a green signal — refuse it here rather
# than labelling on a verdict whose subject is unidentified.
if [ "${CI_EVIDENCE:-}" = "unknown" ]; then
  echo "ERROR: Step 8 reported CI_EVIDENCE=unknown — the head or its workflow runs could not be read."
  echo "Re-run Step 8 (pr-ci-loop.sh) and export its output before re-entering Step 8a."
  exit 5  # Exit code 5 = "CI not green at readiness gate"
fi
if [ "$CI_TOTAL" -eq 0 ]; then
  echo "ERROR: no checks ran on $HEAD_SHA — 'green' here would mean 'nothing failed', not 'CI passed'."
  echo "If the PR is CONFLICTING, resolve the conflict so pull_request workflows can run; then re-run Step 8."
  echo "For a repository with no CI configured, record that explicitly (issue_tracker/ci policy) rather than labelling on an empty check set."
  exit 5  # Exit code 5 = "CI not green at readiness gate"
fi
echo "✅ CI is green on $HEAD_SHA (${CI_TOTAL} check(s))."
# Machine-readable readiness evidence — the runner's terminal report must carry
# the head the CI verdict belongs to, not just the verdict (#1514 AC-4).
echo "READINESS_HEAD_SHA=$HEAD_SHA"
echo "READINESS_CI_TOTAL=$CI_TOTAL"
echo "READINESS_CI_CONCLUSION=success"

# Check 0.5: latest automated reviewer-loop summary must be clean or skipped.
# A non-clean terminal result such as RESULT=escalate, needs_fixes,
# waiting_on_reviewer, timeout, or pending_timeout must never advance to
# ready-for-human-review, even if CI is green.
if ! LOOP_SUMMARY_BODY=$(gh pr view "$PR_NUMBER" --json comments --jq '
  [.comments[]
   | select(.body | test("Automated Reviewer Loop Summary|Reviewer Loop Summary|No blocking PR feedback"))]
  | sort_by(.createdAt)
  | last
  | .body // ""'); then
  echo "ERROR: Cannot verify automated reviewer-loop result — gh pr view failed."
  echo "Retry the GitHub query or resolve the CLI/API failure before applying ready-for-human-review."
  exit 7  # Exit code 7 = "reviewer-loop summary missing or non-clean"
fi
if [ -z "$LOOP_SUMMARY_BODY" ]; then
  if [ "${REVIEWER_LOOP_SKIPPED_NO_PLATFORMS:-false}" = "true" ]; then
    echo "✅ Automated reviewer-loop summary check skipped: Step 7 was skipped because no review platforms are configured."
  else
    echo "ERROR: Cannot verify automated reviewer-loop result — no reviewer-loop summary comment found."
    echo "Run Step 7 (pr-review-loop.sh) before applying ready-for-human-review."
    exit 7  # Exit code 7 = "reviewer-loop summary missing or non-clean"
  fi
fi
# Feed the summary to grep through a here-string, never `echo ... | grep -q`:
# grep -q exits on its first match and closes the pipe, so with pipefail a
# summary larger than the pipe buffer makes echo die of SIGPIPE (141) and a
# clean summary reads as non-clean (issue #2229).
if [ -n "$LOOP_SUMMARY_BODY" ] && grep -Eiq '(^|[ *[:space:]])Result:([ *[:space:]])*(clean|skipped)([ [:space:]—.,;:)]|$)|No blocking PR feedback' <<<"$LOOP_SUMMARY_BODY"; then
  echo "✅ Automated reviewer-loop summary result is clean/skipped."
elif [ -n "$LOOP_SUMMARY_BODY" ]; then
  echo "ERROR: Latest automated reviewer-loop summary is not clean/skipped."
  echo "RESULT=escalate or any non-clean terminal reviewer-loop result MUST NOT apply ready-for-human-review."
  echo "Escalate to the human or return to the reviewer loop according to Step 7."
  exit 7  # Exit code 7 = "reviewer-loop summary missing or non-clean"
fi

# Check 0.6: a clean verdict must be a SETTLED one (issues #1556 / #1574).
# Every clean verdict is about one head — the one the loop read before it
# dispatched any reviewer and emitted as POST_CLEAN_HEAD_SHA. Anything pushed
# after Step 7 — a fixer, another automation, a sibling-merge conflict
# resolution — leaves the fields describing a commit the PR has moved past.
settle_head_ok() {
  LIVE_HEAD_SHA=$(gh pr view "$PR_NUMBER" --repo "$TARGET_REPO" --json headRefOid --jq '.headRefOid')
  if [ -z "${POST_CLEAN_HEAD_SHA:-}" ]; then
    echo "ERROR: Reviewer-loop telemetry is not bound to a head (POST_CLEAN_HEAD_SHA is not set)."
    echo "Re-run Step 7 with the current pr-review-loop.sh and export its POST_CLEAN_* fields before re-entering Step 8a."
    return 1
  fi
  if [ "$POST_CLEAN_HEAD_SHA" != "$LIVE_HEAD_SHA" ]; then
    echo "ERROR: The reviewer-loop verdict is for head ${POST_CLEAN_HEAD_SHA}, but the PR head is now ${LIVE_HEAD_SHA:-unknown}."
    echo "Something was pushed after Step 7. Re-run Step 7 for the current HEAD, export its POST_CLEAN_* fields, and re-enter Step 8a."
    return 1
  fi
  return 0
}
# The loop's POST_CLEAN_* fields are exported from the latest Step 7 output
# ("Carry the settle verdict forward"). CodeRabbit posts findings minutes after
# it first goes quiet — 2, 3, 5, 1, 3 and 8 late findings on PRs #1532, #1541,
# #1555, #1568, #1569 and #1570, every one real — so a clean verdict that was
# never settled, or whose platform never submitted a review for this HEAD, is
# refused here rather than re-checked with a wait of this script's own.
SETTLE_APPLIES=1
if [ "${REVIEWER_LOOP_SKIPPED_NO_PLATFORMS:-false}" = "true" ]   || { [ -n "$LOOP_SUMMARY_BODY" ] && grep -Eiq '(^|[ *[:space:]])Result:([ *[:space:]])*skipped([ [:space:]—.,;:)]|$)' <<<"$LOOP_SUMMARY_BODY"; }; then
  SETTLE_APPLIES=0
  echo "✅ Settle-state check not applicable: Step 7 was skipped."
elif [ -z "${POST_CLEAN_RECHECK:-}" ]; then
  echo "ERROR: Settle state unknown — POST_CLEAN_RECHECK is not set in this environment."
  echo "Re-run Step 7 (pr-review-loop.sh) for the current HEAD and export its POST_CLEAN_* fields before re-entering Step 8a."
  exit 12  # Exit code 12 = "reviewer-loop verdict not settled"
elif [ "$POST_CLEAN_RECHECK" = "0" ]; then
  if [ "${POST_CLEAN_RECHECK_SKIP_REASON:-}" = "no_thread_posting_platforms" ]; then
    settle_head_ok || exit 12  # Exit code 12 = "reviewer-loop verdict not settled"
    echo "✅ Settle-state check: no configured platform posts review threads; nothing can arrive late (verdict for head ${POST_CLEAN_HEAD_SHA})."
  else
    echo "ERROR: The reviewer loop did not settle its clean verdict (POST_CLEAN_RECHECK_SKIP_REASON=${POST_CLEAN_RECHECK_SKIP_REASON:-unknown})."
    echo "Re-run Step 7 without SKIP_POST_CLEAN_RECHECK / --compare so the loop settles, then re-enter Step 8a."
    exit 12  # Exit code 12 = "reviewer-loop verdict not settled"
  fi
elif [ "${POST_CLEAN_SETTLED:-0}" = "1" ]; then
  settle_head_ok || exit 12  # Exit code 12 = "reviewer-loop verdict not settled"
  echo "✅ Settle-state check: verdict settled at ${POST_CLEAN_SETTLED_AT:-<unknown>} for head ${POST_CLEAN_HEAD_SHA}."
elif [ "${POST_CLEAN_NO_SUBMITTED_REVIEW:-0}" = "1" ]; then
  echo "ERROR: The reviewer loop reported clean, but the platform never submitted a review for this HEAD (POST_CLEAN_NO_SUBMITTED_REVIEW=1)."
  echo "Its walkthrough comment is not its review. Re-run Step 7 so the loop waits for the submitted review; do not apply ready-for-human-review on this state."
  exit 12  # Exit code 12 = "reviewer-loop verdict not settled"
else
  # POST_CLEAN_SETTLE_TIMEOUT=1: the platform was still active when the window
  # ran out. Elapsed time is not quiet time — only the loop's activity-aware
  # settle can tell the two apart — so this is refused like the other unsettled
  # states, not re-checked after a sleep of this script's own.
  echo "ERROR: The reviewer loop reported clean but UNSETTLED: the settle window ran out while the platform was still active (POST_CLEAN_SETTLE_TIMEOUT=1)."
  echo "Re-run Step 7 so the loop settles again for this HEAD. If that run also reports POST_CLEAN_SETTLE_TIMEOUT=1, escalate to the human with reason settle_never_quiet instead of re-running a third time."
  exit 12  # Exit code 12 = "reviewer-loop verdict not settled"
fi

# Check 0.6b: local-ai-reviewer current-head evidence (issue #1648).
if [ "${REVIEWER_LOOP_SKIPPED_NO_PLATFORMS:-false}" = "true" ]; then
  echo "✅ Local-reviewer head check not applicable: Step 7 was skipped (no review platforms)."
elif [ -z "${LOCAL_AI_CONFIGURED:-}" ]; then
  echo "ERROR: Reviewer-loop telemetry was not carried forward (LOCAL_AI_CONFIGURED is not set)."
  echo "Re-run Step 7 and export its POST_CLEAN_* and LOCAL_AI_* fields before re-entering Step 8a."
  exit 12  # Exit code 12 = "reviewer-loop verdict not settled"
elif [ "$LOCAL_AI_CONFIGURED" = "0" ]; then
  echo "✅ Local-reviewer head check not applicable: local-ai-reviewer is not configured."
elif [ "${LOCAL_AI_HEAD_CURRENT:-__unset__}" != "1" ]; then
  echo "ERROR: local-ai-reviewer head evidence is not current (LOCAL_AI_HEAD_CURRENT=${LOCAL_AI_HEAD_CURRENT:-<empty>})."
  echo "Re-run Step 7 on the live HEAD and export its POST_CLEAN_* and LOCAL_AI_* fields before applying ready-for-human-review."
  exit 12  # Exit code 12 = "reviewer-loop verdict not settled"
else
  echo "✅ Local-reviewer head check: LOCAL_AI_HEAD_CURRENT=1 for head ${LOCAL_AI_REVIEWED_HEAD:-<unknown>}."
fi

# Check 1: PR is non-draft
DRAFT=$(gh pr view "$PR_NUMBER" --json isDraft --jq '.isDraft')
if [ "$DRAFT" = "true" ]; then
  echo "ERROR: PR is still a draft. Return to the ready-transition preflight first."
  exit 1
fi

# Check 2: ready-for-regression label applied (implementation PRs only)
# IMPORTANT: This label MUST have been applied in Step 7b before Step 8 ran.
# If it is missing here, apply it now, log the deviation, and RE-RUN Step 8
# (pr-ci-loop.sh) before continuing — the label triggers e2e/regression CI and
# that workflow MUST be waited upon. Do NOT skip directly to Check 3/4.
if [ "$IS_IMPLEMENTATION_PR" = "true" ]; then
  HAS_REGRESSION_LABEL=$(gh pr view "$PR_NUMBER" --json labels --jq '.labels[].name' | grep -c "^ready-for-regression$" || true)
  if [ "$HAS_REGRESSION_LABEL" -eq 0 ]; then
    echo "WARNING: Implementation PR is missing 'ready-for-regression' label — Step 7b was not completed before Step 8."
    echo "Applying 'ready-for-regression' label now and logging as protocol deviation."
    # Helper-gated (issue #1408): never `gh pr edit --add-label ready-*` directly.
    ./scripts/development-workflow/apply-readiness-labels.sh \
      --pr "$PR_NUMBER" --repo "$TARGET_REPO" --label ready-for-regression || exit 12
    echo "PROTOCOL_DEVIATION: ready-for-regression was missing on PR #${PR_NUMBER} at Step 8a — applied by agent. Step 7b must be run before Step 8 in future cycles."
    echo "Re-running Step 8 CI loop to wait for the e2e/regression workflow triggered by the label..."
    # EXIT this checklist script and re-run Step 8 before returning here.
    # The caller (orchestrator or agent) MUST run pr-ci-loop.sh again and only
    # re-enter Step 8a once CI is green.
    exit 2  # Exit code 2 = "label applied, re-run Step 8 required"
  fi
fi

# Check 3: record needs-fixes label state.
# Do not remove it yet. Later gates in this checklist, including residual and
# documentation-stage alignment, can still prove that needs-fixes is current.
HAS_NEEDS_FIXES=$(gh pr view "$PR_NUMBER" --json labels --jq '.labels[].name' | grep -c "^needs-fixes$" || true)
if [ "$HAS_NEEDS_FIXES" -gt 0 ]; then
  echo "INFO: needs-fixes is present; it will be removed only after all Step 8a gates pass."
fi

# Check 3.5: residual gate for broad-scope work.
# When item title/body/spec/plan indicates sweep, batch, helper extraction,
# numeric target counts, or pattern-based completeness, the runner must execute
# scripts/development-workflow/scope-residual-gate.sh verify before Check 4 and
# expose the latest verify result here. A classify-only
# RESULT=requires_verification does not satisfy readiness.
if [ "${RESIDUAL_GATE_REQUIRED:-false}" = "true" ]; then
  case "${RESIDUAL_GATE_RESULT:-}" in
    pass)
      echo "✅ Residual gate verified: RESULT=${RESIDUAL_GATE_RESULT}."
      ;;
    not_applicable)
      echo "ERROR: Residual gate was required for this item, but the latest verification returned not_applicable."
      echo "Re-run scripts/development-workflow/scope-residual-gate.sh verify with the item title/body/spec/plan scope that made the gate required."
      gh pr edit "$PR_NUMBER" --add-label "needs-fixes"
      exit 9
      ;;
    block)
      echo "ERROR: Residual gate blocked readiness."
      gh pr edit "$PR_NUMBER" --add-label "needs-fixes"
      echo "Finish residual work, link follow-up issues, or mark residuals out of scope before applying ready-for-human-review."
      exit 9
      ;;
    escalate)
      echo "ERROR: Residual gate escalated for a human decision."
      echo "Do not apply ready-for-human-review until the residual scope decision is resolved."
      exit 9
      ;;
    requires_verification)
      echo "ERROR: Residual gate was only classified; evidence verification has not run."
      echo "Run scripts/development-workflow/scope-residual-gate.sh verify and re-enter Step 8a."
      gh pr edit "$PR_NUMBER" --add-label "needs-fixes"
      exit 9
      ;;
    *)
      echo "ERROR: Residual gate is required for this broad-scope item but no pass/not_applicable result is recorded."
      echo "Run scripts/development-workflow/scope-residual-gate.sh verify and re-enter Step 8a."
      gh pr edit "$PR_NUMBER" --add-label "needs-fixes"
      exit 9
      ;;
  esac
fi

# Check 3.6: complex workflow decision-gate matrix evidence.
# This is a manual evidence gate, not a detector. When the PR changes workflow
# documentation or protocols whose behavior depends on multiple inputs,
# outcomes, next-action branches, labels, exit states, examples, or mirrored
# workflow surfaces, verify that the PR description contains either:
# - a consistency matrix or pointer identifying gate inputs, allowed outcomes,
#   required next actions, mirror surfaces, and examples when examples are part
#   of the changed surface; or
# - a short not-applicable rationale when the PR evidence format asks for this
#   check but the change does not alter decision-gate behavior.
# The caller sets COMPLEX_GATE_MATRIX_REQUIRED=true after classifying the PR as
# an applicable complex workflow decision-gate change. The body check below is a
# minimum evidence check; reviewers still verify that the matrix content is not
# contradictory across mirror surfaces.
if [ "${COMPLEX_GATE_MATRIX_REQUIRED:-false}" = "true" ]; then
  if ! PR_BODY=$(gh pr view "$PR_NUMBER" --json body --jq '.body // ""'); then
    echo "ERROR: Cannot verify complex workflow decision-gate matrix evidence - gh pr view failed."
    exit 11
  fi
  if ! grep -Eiq 'consistency matrix|gate inputs|allowed outcomes|required next actions|mirror surfaces' \
    <<<"$PR_BODY"; then
    echo "ERROR: Complex workflow decision-gate matrix evidence is missing from the PR body."
    gh pr edit "$PR_NUMBER" --add-label "needs-fixes"
    exit 11
  fi
  if grep -Eiq 'complex workflow decision-gate matrix:[ [:space:]]*not applicable|complex gate matrix[ [:space:]-]+not applicable' <<<"$PR_BODY"; then
    echo "ERROR: Complex workflow decision-gate matrix was required, but the PR body says not applicable."
    gh pr edit "$PR_NUMBER" --add-label "needs-fixes"
    exit 11
  fi
  echo "OK: Complex workflow decision-gate matrix evidence is present in the PR body."
fi

# Check 3.7: documentation-stage alignment for spec and plan PRs.
# Run on every pass through Step 8a, including resumed PRs with an existing
# ready-for-human-review label. Invoke the checker for every PR; it reads the
# live PR head branch and returns not_applicable for non-documentation branches,
# so a stale or wrong local BRANCH value cannot bypass the gate.
set +e
ALIGNMENT_OUTPUT=$(./scripts/development-workflow/check-documentation-stage-alignment.sh --pr "$PR_NUMBER" --json 2>&1)
ALIGNMENT_STATUS=$?
set -e
if [ "$ALIGNMENT_STATUS" -eq 8 ]; then
  echo "$ALIGNMENT_OUTPUT"
  echo "ERROR: Documentation-stage alignment mismatch blocks ready-for-human-review."
  HAS_HUMAN_REVIEW_LABEL=$(gh pr view "$PR_NUMBER" --repo "$TARGET_REPO" --json labels --jq '.labels[].name' | grep -c "^ready-for-human-review$" || true)
  if [ "$HAS_HUMAN_REVIEW_LABEL" -gt 0 ]; then
    gh pr edit "$PR_NUMBER" --repo "$TARGET_REPO" --remove-label "ready-for-human-review" ||
      echo "WARNING: failed to remove stale ready-for-human-review; mismatch still exits 8 and remains blocked."
  fi
  gh pr edit "$PR_NUMBER" --repo "$TARGET_REPO" --add-label "needs-fixes" ||
    echo "WARNING: failed to add needs-fixes; mismatch still exits 8 and remains blocked."
  echo "Correct the PR diff so it contains only expected documentation-stage artifacts, or escalate for a human workflow-stage decision."
  exit 8
elif [ "$ALIGNMENT_STATUS" -ne 0 ]; then
  echo "$ALIGNMENT_OUTPUT"
  echo "ERROR: Documentation-stage alignment checker failed. Retry the checker or resolve the GitHub/diff read failure before applying ready-for-human-review."
  exit "$ALIGNMENT_STATUS"
fi
echo "✅ Documentation-stage alignment verified."

# ⛔ STOP — Mandatory pre-Check-4 verification (implementation PRs only)
# Do NOT proceed to Check 4 until you have explicitly verified ready-for-regression is present.
# This verification is REQUIRED even if you believe Step 7b was completed — agents under token
# pressure have skipped Step 7b in past batches, causing PRs to be labeled ready-for-human-review
# without the regression label and bypassing e2e/regression CI.
if [ "$IS_IMPLEMENTATION_PR" = "true" ]; then
  echo "⛔ STOP: Verifying ready-for-regression label before applying ready-for-human-review..."
  REGRESSION_PRESENT=$(gh pr view "$PR_NUMBER" --json labels --jq '.labels[].name' | grep -c "^ready-for-regression$" || true)
  if [ "$REGRESSION_PRESENT" -eq 0 ]; then
    echo "ERROR: Cannot proceed to Check 4 — ready-for-regression label is NOT present."
    echo "You MUST apply ready-for-regression (Step 7b) and re-run pr-ci-loop.sh (Step 8) before continuing."
    exit 3  # Exit code 3 = "ready-for-regression missing at pre-Check-4 gate"
  fi
  echo "✅ ready-for-regression verified present."
fi

# ⛔ STOP — Mandatory GraphQL reviewThreads verification (all PRs with configured review platforms)
# Do NOT proceed to Check 4 until you have explicitly verified all review threads are resolved.
# This verification is REQUIRED even if you believe your internal tracking shows all threads resolved —
# agents have bypassed this check in past batches by asserting reviews were "clean" based on self-
# tracking rather than querying the API, causing PRs to be labeled ready-for-human-review with
# unresolved blocking findings.
#
# NOTE: Skip this check ONLY when Step 7 was 'skipped' because no review platforms are configured.
if [ "${REVIEWER_LOOP_SKIPPED_NO_PLATFORMS:-false}" = "true" ]; then
  echo "✅ GraphQL reviewThreads check skipped: Step 7 was skipped because no review platforms are configured."
else
  echo "⛔ STOP: Verifying all review threads are resolved via GraphQL before applying ready-for-human-review..."
  CODEX_BOT_LOGIN="${CODEX_GITHUB_BOT_LOGIN:-chatgpt-codex-connector[bot]}"
  # GraphQL author.login omits the "[bot]" suffix present in REST API logins; strip it.
  CODEX_BOT_LOGIN="${CODEX_BOT_LOGIN%\[bot\]}"
  JQ_FILTER="[.data.repository.pullRequest.reviewThreads.nodes[]
          | select(.isResolved == false)
          | select((.isOutdated // false) == false)
          | select(.comments.nodes[0].author.login as \$a | [\"coderabbitai\",\"devin-ai-integration\",\"greptile-apps\",\"$CODEX_BOT_LOGIN\"] | index(\$a) != null)
          | select((.comments.nodes[0].body // \"\") | test(\"✅ Addressed\") | not)] | length"
  # Split the owner and name out of TARGET_REPO (resolved at the top of this
  # checklist). Do not leave <owner>/<repo> placeholders here — gh passes them
  # through literally and the gate silently queries a repository that does not
  # exist.
  GRAPHQL_OWNER="${TARGET_REPO%%/*}"
  GRAPHQL_REPO="${TARGET_REPO#*/}"
  UNRESOLVED_COUNT=$(gh api graphql -f query='
    query($owner:String!, $repo:String!, $number:Int!) {
      repository(owner:$owner, name:$repo) {
        pullRequest(number:$number) {
          reviewThreads(first: 100) {
            nodes { isResolved isOutdated comments(first: 1) { nodes { author { login } body } } }
          }
        }
      }
    }' -f owner="$GRAPHQL_OWNER" -f repo="$GRAPHQL_REPO" -F number="$PR_NUMBER" \
    --jq "$JQ_FILTER")

  if [ "$UNRESOLVED_COUNT" -gt 0 ]; then
    echo "ERROR: Cannot proceed to Check 4 — $UNRESOLVED_COUNT unresolved review thread(s) found."
    echo "You MUST resolve all bot-authored review threads before applying ready-for-human-review."
    echo "Run the GraphQL query from Step 8c to identify unresolved threads, address them, push fixes,"
    echo "and re-run this checklist from the beginning."
    exit 4  # Exit code 4 = "unresolved review threads at pre-Check-4 gate"
  fi
  echo "✅ GraphQL verification: all review threads resolved. Proceeding to Check 4."
fi

# Check 3.7: remove stale needs-fixes only after every pre-readiness gate that
# can keep it current has passed.
if [ "$HAS_NEEDS_FIXES" -gt 0 ]; then
  echo "INFO: Removing stale 'needs-fixes' label after all pre-readiness gates passed."
  gh pr edit "$PR_NUMBER" --repo "$TARGET_REPO" --remove-label "needs-fixes"
fi

# Check 3.8: internal review gate freshness. Stale Step 7a evidence must stop
# the readiness signal BEFORE the label is applied, not be caught by the Step 8c
# post-label audit after label consumers may already have fired.
GATE_COMMENT=$(gh pr view "$PR_NUMBER" --repo "$TARGET_REPO" --json comments \
  --jq '[.comments[] | select(.body | contains("### Step 7a Internal Review Gate Summary"))] | last | .body // ""')
GATE_VERDICT=$(printf '%s\n' "$GATE_COMMENT" | sed -n 's/^\*\*Verdict\*\*: *//p' | head -1)
GATE_SHA=$(printf '%s\n' "$GATE_COMMENT" | sed -n 's/^\*\*Gate-approved commit\*\*: *`\{0,1\}\([0-9a-f]\{7,64\}\).*/\1/p' | head -1)
LIVE_HEAD_OID=$(gh pr view "$PR_NUMBER" --repo "$TARGET_REPO" --json headRefOid --jq '.headRefOid')
if [ "$GATE_VERDICT" != "APPROVED" ] || [ -z "$GATE_SHA" ] || \
   ! ./scripts/development-workflow/internal-review-gate-freshness-guard.sh \
        --gate-sha "$GATE_SHA" --head-sha "$LIVE_HEAD_OID" --repo-root "$(git rev-parse --show-toplevel)"; then
  echo "ERROR: Cannot proceed to Check 4 — internal review gate evidence is missing, not APPROVED, or stale for head $LIVE_HEAD_OID."
  echo "Re-run Step 7a at the current HEAD, then re-run this checklist from the beginning."
  # A readiness label already on the PR describes a head the gate never approved:
  # pull it back and keep the PR out of readiness before exiting.
  gh pr edit "$PR_NUMBER" --repo "$TARGET_REPO" --remove-label "ready-for-human-review" || true  # workflow-shell-guard: allow SH001 - label may be absent
  gh pr edit "$PR_NUMBER" --repo "$TARGET_REPO" --add-label "needs-fixes"
  exit 13  # Exit code 13 = "internal review gate evidence missing or stale at pre-Check-4 gate"
fi

# Check 4: apply (or revalidate) the ready-for-human-review label through the
# helper — even when the label is already present, so a stale one is removed.
HAS_HUMAN_REVIEW_LABEL=$(gh pr view "$PR_NUMBER" --repo "$TARGET_REPO" --json labels --jq '.labels[].name' | grep -c "^ready-for-human-review$" || true)
# Last look before the label (issue #1574): several API-backed gates ran since
# Check 0.6, and a push during any of them leaves the settled verdict
# describing a head the PR has left. The label stays on — or goes on — the
# commit that was reviewed, or not at all; a label already present for a head
# that has since moved is pulled back.
if [ "${SETTLE_APPLIES:-1}" -eq 1 ] && ! settle_head_ok; then
  if [ "$HAS_HUMAN_REVIEW_LABEL" -gt 0 ]; then
    echo "Removing 'ready-for-human-review': it covers a head that is no longer the PR head."
    gh pr edit "$PR_NUMBER" --repo "$TARGET_REPO" --remove-label "ready-for-human-review"
  fi
  exit 12  # Exit code 12 = "reviewer-loop verdict not settled"
fi
# Run the helper for BOTH label-present and label-absent PRs (issue #1408):
# a label that is already present is NOT proof it is still current. The helper
# revalidates it against the live head SHA and removes it on refusal, so a
# same-SHA reviewer rerun that fails after the label went on pulls the stale
# label back off instead of leaving it for the merge gates.
echo "Applying/revalidating 'ready-for-human-review' label through the helper gate..."
# Agents must not call `gh pr edit --add-label ready-*` directly (issue #1408).
# The helper re-verifies, for the live head SHA, that every configured
# ready-phase reviewer check run is `completed`, that the reviewer posted no
# blocking findings, and that no non-reviewer check is pending or failing. A
# `refused` verdict here is a stop, not a warning: return to Step 7 or Step 8
# per the printed REASON.
if ! ./scripts/development-workflow/apply-readiness-labels.sh \
      --pr "$PR_NUMBER" --repo "$TARGET_REPO" --label ready-for-human-review; then
  exit 12  # Exit code 12 = "reviewer-loop verdict not settled"
fi

echo "✅ Label readiness checklist passed. PR is ready for human review."
```

### 8a.1: Late-Arriving Review Thread Re-check (Mandatory whenever a GitHub review platform is configured)

**When to run this substep:**

- After the label readiness checklist passes (all checks = exit 0)
- Before proceeding to Step 8b
- Whenever the effective `review.on_draft.github` or `review.on_ready.github`
  list (after any `.ai-dev-workflow.local.yaml` override) is non-empty. Skip
  it only when Step 7 was `skipped` because no platform is configured, or
  when Check 0.6 reported `no_thread_posting_platforms`.

**Why this substep exists:**
Every GitHub review platform posts `reviewThreads` asynchronously, and not on
the same clock. The original race — `codex-github` posting a thread that was
already in flight when the checklist ran — is measured in seconds. CodeRabbit's
findings do not race the checklist at all; they arrive minutes later. Measured
on PR #1573: HEAD at 00:17:29, walkthrough comment at 00:18:17, formal review
with three findings at 00:30:32 — twelve minutes after the walkthrough. Across
PRs #1532, #1541, #1555, #1568, #1569 and #1570 the same pattern produced 2, 3,
5, 1, 3 and 8 late findings; every one was real, and on #1570 two were Major.
A fixed ten-second wait would have caught none of them. The wait therefore
belongs to the tool: `pr-review-loop.sh` settles before it reports `clean`
(issue #1556), and this substep reads that result rather than re-implementing
a wait of its own (issue #1574).

**Procedure:**

1. **Do not wait here — the loop already did, or the checklist already sent you back**:

   Check 0.6 refused every unsettled state before the label was applied:
   `POST_CLEAN_RECHECK` unset or suppressed, `POST_CLEAN_NO_SUBMITTED_REVIEW=1`,
   and `POST_CLEAN_SETTLE_TIMEOUT=1`. Elapsed time is not quiet time — a bot
   that edits its walkthrough mid-sleep and posts threads afterwards defeats any
   fixed sleep — and only the loop's activity-aware settle (quiet timer reset on
   every platform action) can tell the two apart. So what reaches this substep
   is one of:

   | Step 7 settle fields                                                                      | Action                                                                                                                                            |
   | ---------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
   | `POST_CLEAN_SETTLED=1`                                                                   | Re-query now. The loop held the platform's quiet period after a submitted review; this re-query is the adjacency check Protocol 92 requires.       |
   | `POST_CLEAN_RECHECK=0` with `POST_CLEAN_RECHECK_SKIP_REASON=no_thread_posting_platforms` | Not applicable — no configured platform posts threads. Skip 8a.1.                                                                                 |

   This substep carries no wait and no number. If the loop output is not
   available in this session, the answer is to re-run Step 7 (Check 0.6
   enforces that), not to pick a wait.

2. **Re-query review threads**:

   Before running the query, resolve the Codex bot login. Use the value of `CODEX_GITHUB_BOT_LOGIN` if set; otherwise default to `"chatgpt-codex-connector[bot]"` (the default used by `codex-github-reviewer.sh`). Strip the `[bot]` suffix because GraphQL `author.login` values omit it:

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   CODEX_BOT_LOGIN="${CODEX_GITHUB_BOT_LOGIN:-chatgpt-codex-connector[bot]}"
   # GraphQL author.login omits the "[bot]" suffix present in REST API logins; strip it.
   CODEX_BOT_LOGIN="${CODEX_BOT_LOGIN%\[bot\]}"
   ```

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   JQ_FILTER="[.data.repository.pullRequest.reviewThreads.nodes[]
         | select(.isResolved == false)
         | select((.isOutdated // false) == false)
         | select(.comments.nodes[0].author.login as \$a | [\"coderabbitai\",\"devin-ai-integration\",\"greptile-apps\",\"$CODEX_BOT_LOGIN\"] | index(\$a) != null)
         | select((.comments.nodes[0].body // \"\") | test(\"✅ Addressed\") | not)] | length"
   GRAPHQL_OWNER="${TARGET_REPO%%/*}"
   GRAPHQL_REPO="${TARGET_REPO#*/}"
   UNRESOLVED_RECHECK=$(gh api graphql -f query='
     query($owner:String!, $repo:String!, $number:Int!) {
       repository(owner:$owner, name:$repo) {
         pullRequest(number:$number) {
           reviewThreads(first: 100) {
             nodes { isResolved isOutdated comments(first: 1) { nodes { author { login } body } } }
           }
         }
       }
     }' -f owner="$GRAPHQL_OWNER" -f repo="$GRAPHQL_REPO" -F number="$PR_NUMBER" \
     --jq "$JQ_FILTER")
   ```

3. **Handle late-arriving threads**:
   - If `$UNRESOLVED_RECHECK -gt 0`: New unresolved threads were discovered. Remove `ready-for-human-review`, add `needs-fixes`, and return to Step 7a to address them:
     <!-- workflow-shell-contract: bash-zsh -->
     ```bash
     if [ "$UNRESOLVED_RECHECK" -gt 0 ]; then
       echo "⚠️ LATE-ARRIVING THREADS: Re-check detected $UNRESOLVED_RECHECK new unresolved review thread(s)."
       echo "Removing ready-for-human-review label and returning to Step 7a."
       ./scripts/development-workflow/pr-ownership-guard.sh --pr "$PR_NUMBER" --expected-branch "$BRANCH" --repo "$TARGET_REPO" || exit 14
       gh pr edit "$PR_NUMBER" --repo "$TARGET_REPO" --remove-label "ready-for-human-review"
       gh pr edit "$PR_NUMBER" --repo "$TARGET_REPO" --add-label "needs-fixes"
       echo "Return to Step 7a to address the newly-discovered threads."
       exit 6  # Exit code 6 = "late-arriving review threads detected"
     fi
     ```
   - If `$UNRESOLVED_RECHECK -eq 0`: No new threads found. Continue to Step 8b.

**Note**: The re-query is cheap and is always the last thing before Step 8b. Anything lengthy between the loop's verdict and the label — a CI poll, a sibling merge, a session break — makes it the only check that is still current (`POST_CLEAN_SETTLED_AT` is the instant the verdict was established; the gap is measurable, not guessed). The author allowlist in the query already includes `coderabbitai`; the mechanism was never blind to CodeRabbit — only the fixed wait was mis-sized.

**Interpretation**:

- **All checks pass (exit 0)**: Continue to Step 8b (update tracker status) and then Step 8c (independent PR verification); only report the PR as ready after Step 8c also passes
- **Any check fails**: Stop and fix the condition. Do not apply `ready-for-human-review` until all checks pass
  - If `PR is still a draft` (exit 1): Return to the ready-transition preflight; do not convert manually
  - If `missing ready-for-regression` on implementation PR (exit 2 from Check 2): The label has been applied by Check 2. **Do not continue to Check 3/4.** Re-run `pr-ci-loop.sh` (Step 8) first to wait for the e2e/regression workflow triggered by the label. Only re-enter Step 8a after CI is green again. This ensures the e2e/regression check completes before the PR is marked ready.
  - If `ready-for-regression not verified` on implementation PR (exit 3 from pre-Check-4 gate): Step 7b was not completed. Apply the label via Step 7b, run Step 8 (CI loop), and re-enter Step 8a from the beginning. This gate is a hard block — `ready-for-human-review` cannot be applied until `ready-for-regression` is verified present.
  - If `unresolved review threads found` (exit 4 from GraphQL pre-Check-4 gate): The GraphQL query returned unresolved bot-authored review threads. Address the findings, push fixes (adding the Model Used entry with `model-used-section.py add`, see [Model Used entry](#model-used-entry-after-pushing-to-an-open-implementation-pr)), and re-enter Step 8a from the beginning. This gate is a hard block — `ready-for-human-review` cannot be applied until the GraphQL query confirms all threads are resolved. **Do not rely on self-tracked thread state** — the GraphQL query is the authoritative check.
  - If `late-arriving review threads detected` (exit 6 from Step 8a.1 re-check): Unresolved review threads were discovered after the pre-Check-4 gate — a platform posted after the loop's verdict. Remove `ready-for-human-review`, add `needs-fixes`, and return to Step 7a.
  - If `reviewer-loop verdict not settled` (exit 12 from Check 0.6 / 0.6b): the latest Step 7 output is not in this environment, the loop's recheck was suppressed (`SKIP_POST_CLEAN_RECHECK`, `--compare`), the platform never submitted a review for this HEAD (`POST_CLEAN_NO_SUBMITTED_REVIEW=1`), the settle window ran out while the platform was still active (`POST_CLEAN_SETTLE_TIMEOUT=1`), the verdict describes a head the PR has moved past (`POST_CLEAN_HEAD_SHA` differs from the live head), `LOCAL_AI_CONFIGURED` was not carried forward, or `LOCAL_AI_HEAD_CURRENT` is not exactly `1` when `local-ai-reviewer` is configured. Do not apply `ready-for-human-review`. Re-run Step 7 for the current HEAD, export its `POST_CLEAN_*` and `LOCAL_AI_*` fields, and re-enter Step 8a from the beginning. If a second consecutive run reports `POST_CLEAN_SETTLE_TIMEOUT=1`, escalate to the human with reason `settle_never_quiet` rather than re-running again.
  - If `reviewer-loop summary missing or non-clean` (exit 7 from Check 0.5): The latest automated reviewer-loop summary comment is absent or its `Result:` line is not `clean`/`skipped`. Do not apply `ready-for-human-review`. For `RESULT=escalate`, `pending_timeout`, `timeout`, `needs_fixes`, or any other non-clean terminal result, escalate or re-enter Step 7 according to the reviewer-loop result.
  - If `documentation-stage alignment mismatch` (exit 8 from Check 3.6):
    the PR is on `spec/*` or `implementation-plan/*` but includes files outside
    the expected stage artifact allowlist, or has an empty diff. The checker
    posts or updates `<!-- documentation-stage-alignment -->`; keep
    `ready-for-human-review` removed, add `needs-fixes`, and correct the diff or
    escalate for a human workflow-stage decision.
  - If `residual gate missing, blocked, or escalated` (exit 9 from Check 3.5):
    the item is broad-scope but lacks a passing residual gate result. For
    `block`, apply or keep `needs-fixes` and finish the residuals, link
    follow-up issues, or mark residuals out of scope. For `escalate`, stop for
    the named human decision before readiness.
  - If `documentation-stage alignment checker infrastructure failure` (exit
    10): retry the checker or resolve the GitHub/diff read failure before
    applying `ready-for-human-review`.
  - If `needs-fixes` is present (Check 3): The label is stale at this point (CI is green and reviews are clean), so it is automatically removed before proceeding to apply `ready-for-human-review`

This checklist ensures the label sequence is always complete and all CI checks (including e2e/regression) have passed before the PR is declared ready for human review.

---

## Step 8b: Update Tracker Status

**Guardrails check — completion gate**: Before marking an item complete for a
stage (updating tracker status to `Spec in Review`, `Plan in Review`, or
`Development in Review`), apply the completion gate from `guardrails-enforcement.md`
section 3 Gate 6:

1. Confirm the stage outcome against **live state** — the PR status must be
   `MERGED` for stage-complete transitions, or the `ready-for-human-review`
   label must be present and verified for in-review transitions. Never infer
   completion from stale memory, branch names, or prior resolver output.
2. If `audit.pr_disposition_record` is `required` in the effective guardrails,
   confirm the PR disposition record has been written (or will be written
   immediately after) before setting the tracker status. If the audit record
   cannot be produced, apply the `missing_audit_evidence` stop condition.

After the label readiness checklist passes, move the tracker to the Status
that the canonical mapping assigns to the `ready-for-human-review` event (see
[`tracker-status-mapping.md`](../tracker-status-mapping.md)). The mapping gives
`Spec in Review` for `spec/*`, `Plan in Review` for `implementation-plan/*`,
and `Development in Review` for `feature/*`, `fix/*`, `refactor/*`, and
`hotfix/*`. `ready-for-human-review` is the only readiness label that changes
Status. `ready-for-regression`, `needs-setup`, `human-checkpoint-required`,
and `needs-fixes` leave it unchanged. Resolve and apply the Status with the
helper. Do not type it by hand:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/tracker-status-for.sh \
  --event ready-for-human-review --branch "$BRANCH" --apply --issue "$ISSUE_NUMBER"
```

Exit `3` (`TRACKER_STATUS_RESULT=unresolved`) is a `missing_tracker_context`
stop. Report the canonical Status, the board's valid options from the
`TRACKER_STATUS_UNRESOLVED` line, and the unblock action. Never substitute a
different Status.

### Routing: CLI vs. MCP

How to perform the update depends on the configured `issue_tracker.provider` in `.ai-dev-workflow.yaml` and the execution context:

#### GitHub Projects (provider: `github_projects`) — use `gh` CLI

GitHub Projects status updates are fully supported via `gh` CLI and require no MCP server. Subagents in any execution context (including parallel batch runs) **must** use the CLI update pattern rather than MCP. Follow the "One-shot status update (recommended pattern)" section in [`docs/workflow/development-workflow/integrations/github-projects.md`](../integrations/github-projects.md) for the full commands and ID-resolution steps.

#### Other providers (Linear, Jira, etc.) — report and defer

For issue tracker providers that have no supported `gh`-equivalent CLI, MCP server access is required. Because MCP servers are not available in subagent execution contexts:

- **Subagents** must **not** attempt the tracker update directly. Instead, include the required transition in the summary returned to the orchestrator:

  ```
  TRACKER_UPDATE_REQUIRED: set issue #<N> status to "<target_status>"
  ```

- **The orchestrator** (or the human invoking the Work Item Runner directly) is responsible for performing the MCP-based status update after the subagent returns.

If neither the CLI path nor MCP is available, log a warning and continue. Do not block labeling or PR readiness on a transient tracker update failure. A board that lacks the canonical Status, or has no Status field, is not transient. It is the `missing_tracker_context` stop described above.

---

## Step 8c: Post-Label Independent Verification (Hard Gate)

After Steps 8a and 8b complete, perform one final independent verification of the actual PR state via `gh pr view` before reporting the PR as ready for human review. **Do not rely on prior step outputs or agent self-reports** — query GitHub directly.

<!-- workflow-shell-contract: bash-zsh -->
```bash
gh pr view <pr_number> --json baseRefName,isDraft,labels,statusCheckRollup,comments,headRefOid
```

For the `reviewThreads` resolution check, `gh pr view --json` does not expose `reviewThreads`; use the GraphQL API directly. **This query is mandatory — do not skip it or rely on self-tracked thread state:**

<!-- workflow-shell-contract: bash-zsh -->

```bash
CODEX_BOT_LOGIN="${CODEX_GITHUB_BOT_LOGIN:-chatgpt-codex-connector[bot]}"
CODEX_BOT_LOGIN="${CODEX_BOT_LOGIN%\[bot\]}"
BUGBOT_BOT_LOGIN="${BUGBOT_BOT_LOGIN:-cursor[bot]}"
BUGBOT_BOT_LOGIN="${BUGBOT_BOT_LOGIN%\[bot\]}"

gh api graphql -f query='
  query($owner:String!, $repo:String!, $number:Int!) {
    repository(owner:$owner, name:$repo) {
      pullRequest(number:$number) {
        reviewThreads(first: 100) {
          nodes { isResolved isOutdated comments(first: 1) { nodes { author { login } body } } }
        }
      }
    }
  }' -f owner=<owner> -f repo=<repo> -F number=<pr_number> \
  | jq --arg codex_bot "$CODEX_BOT_LOGIN" --arg bugbot_bot "$BUGBOT_BOT_LOGIN" '.data.repository.pullRequest.reviewThreads.nodes[]
        | select(.isResolved == false)
        | select((.isOutdated // false) == false)
        | select(.comments.nodes[0].author.login as $a | ["coderabbitai","devin-ai-integration","greptile-apps",$codex_bot,$bugbot_bot] | index($a) != null)
        | select((.comments.nodes[0].body // "") | test("✅ Addressed") | not)'
```

The bot login list above is a superset covering async review-bot platforms
supported by `pr-review-loop.sh` that may own GitHub review threads
(`coderabbit`, `devin`, `greptile`, `codex-github`, `bugbot`). The current
default GitHub reviewer config in `.ai-dev-workflow.yaml` uses
`review.on_draft.github: [local-ai-reviewer, pr-agent]` and
`review.on_ready.github: [bugbot]`; `local-ai-reviewer` and `pr-agent` do not
own a GitHub review-thread bot login in this workflow. Update the list if your
project uses different or additional review bots.

The output must contain no unresolved, non-outdated threads from configured bot reviewers (e.g. `coderabbitai`, `devin-ai-integration`, `chatgpt-codex-connector`) before this step passes. A thread is considered non-blocking when `isResolved: true`, `isOutdated: true`, or the first comment body contains `✅ Addressed` (CodeRabbit appends this when a fix commit lands). Any unresolved, non-outdated bot-authored thread that does not meet those conditions — regardless of severity, including Nitpick and Trivial — blocks this check. For PRs with more than 100 threads, implement cursor-based pagination: add `pageInfo { hasNextPage endCursor }` to the `reviewThreads` field selection, capture `endCursor` from each response, and repeat the query with `reviewThreads(first: 100, after: $cursor)` until `hasNextPage` is false.

Verify all of the following. If any check fails, **do not report ready** — treat it the same as `needs-fixes` and re-enter the fix loop from Step 7a:

| Check                                           | Pass condition                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| ----------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Base branch                                     | When `BASE_BRANCH` is present in the handoff metadata: `<BASE_BRANCH>` for all item types except `hotfix/*`. When `BASE_BRANCH` is absent: `develop` for `feature/*`, `fix/*`, `refactor/*`, `spec/*`, `implementation-plan/*`; `main` for `hotfix/*`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| PR is non-draft                                 | `isDraft: false`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| `ready-for-human-review` label                  | Present in `labels[].name`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| `ready-for-regression` label                    | Present in `labels[].name` for `feature/*`, `feat/*`, `fix/*`, `refactor/*`, `hotfix/*`, `backport/*`; absent/ignored for `spec/*`, `implementation-plan/*`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| No `needs-fixes` label                          | `needs-fixes` absent from `labels[].name`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| `needs-setup` label (if present)                | **Valid co-label** — `needs-setup` may be present alongside `ready-for-human-review` when the diff contains infrastructure dependency signals. Its presence does **not** constitute a verification failure and does not block this check. Do not remove it.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |
| `human-checkpoint-required` label (when checkpoints in scope) | When the run carries checkpoint policy for this item: present if and only if applicable checkpoints remain `pending`; absent when all applicable checkpoints are `satisfied` or `waived`. Valid co-label with `ready-for-human-review`. When no checkpoint policy is in scope, ignore this check. |
| Checkpoint status comment (when checkpoints in scope) | At least one PR comment containing `<!-- run-epic:checkpoint-status -->` whose blocking section matches the current label state. Skip when no checkpoint policy is in scope. |
| All automated-reviewer `reviewThreads` resolved | GraphQL query above returns empty output — `isResolved: true` (or first comment body contains `✅ Addressed`) for every thread authored by a configured bot login (skip this check only when Step 7 was `skipped` because no review platforms are configured)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| Automated reviewer loop summary                 | At least one comment whose body contains `"Automated Reviewer Loop Summary"`, `"Reviewer Loop Summary"`, or `"No blocking PR feedback"` (skip this check only when Step 7 was `skipped` because no review platforms are configured), and the latest summary's `Result:` line is `clean` or `skipped`. **This is a hard requirement. Agents applying fixes MUST NOT remove or skip this check — the presence of the comment plus a clean/skipped result is the only reliable signal that Step 7 ran to completion successfully. A PR that has `ready-for-human-review` but lacks this comment or has `RESULT=escalate`, `pending_timeout`, `timeout`, `needs_fixes`, or any other non-clean terminal result is in an incomplete state and must re-run Step 7 or escalate.** (Note: the Step 7a summary comment posted by the internal review gate is a distinct comment from a distinct step — it does not satisfy this check. This check targets the external automated reviewer loop summary from Step 7 only.) |
| Internal review gate freshness                  | The latest `### Step 7a Internal Review Gate Summary` comment's `**Verdict**` must be exactly `APPROVED` (any other verdict, such as `hard-fail` or `escalated`, fails this check even when the SHA matches), and its `**Gate-approved commit**` SHA must either equal the PR's live `headRefOid` or be a strict ancestor of it with the guard accepting the post-gate delta as a marked mechanical delta (`REASON=mechanical_delta_verified`); success is defined as an `APPROVED` verdict plus `RESULT=pass` from the guard, never as unconditional SHA equality. Verified — with the `headRefOid` queried live in the same independent `gh pr view` call, not reused from Step 8a — by running `scripts/development-workflow/internal-review-gate-freshness-guard.sh --gate-sha <gate-approved sha> --head-sha <headRefOid> --repo-root <repo root>` and observing `RESULT=pass`. **This is the mechanical enforcement of the "verdict binds to the reviewed commit" rule (see `REVIEW.md` → PR Readiness, and Step 7a → "Verdict binds to this commit only" above) — the internal review gate's `APPROVED` verdict does not carry forward across a non-mechanical commit even when Step 7's automated reviewer loop reports clean at the new HEAD.** `RESULT=refused` (`REASON=stale_gate_evidence` or `gate_sha_not_ancestor`) fails this check; do not report ready — instead re-run Step 7a at the new HEAD, the only non-destructive remedy after the fact. The `MECHANICAL_DELTA: <rationale>` marker exempts a post-gate commit only when it was written into that commit's message when the commit was first created (every commit in the gate..HEAD range, including merge commits, needs it); never amend, rebase, or force-push already-pushed commits to add it. A summary comment that predates this field (no `**Gate-approved commit**` line) cannot be verified and is treated the same as a stale mismatch — re-run Step 7a at the current HEAD to produce a comment carrying the field. A missing Step 7a summary comment (never posted, or deleted) is itself a failed check, never a skip — do not report ready; run Step 7a first, because without that comment nothing proves the internal review gate ran. |
| CI checks                                       | The latest run of every required status check has `state: SUCCESS` or `conclusion: success` in `statusCheckRollup` (no check in `PENDING`, `FAILURE`, or `ERROR` state), judged after `normalize_status_check_rollup` collapses superseded runs (see Step 8 "Superseded runs") — never by counting non-green entries in the raw rollup |

If any check fails:

1. Log the specific failure(s) — include the PR number, failed check name, and observed value — then run `scripts/development-workflow/pr-ownership-guard.sh --pr <pr_number> --expected-branch <branch_name>`; stop on a non-zero exit (issue #1444).
2. Apply `needs-fixes` if not already present: `gh pr edit <pr_number> --add-label "needs-fixes"`.
3. Remove `ready-for-human-review` if it was already applied: `gh pr edit <pr_number> --remove-label "ready-for-human-review"`.
4. Fix the root cause (wrong base branch, missing label, missing review comment, failing CI) and return to Step 7a.

Only after all checks pass should the Work Item Runner run
`item-completion-self-check.sh` for the claimed ready state. Include `--pr`,
`--expected-base`, `--expected-label ready-for-human-review`,
`--expected-label ready-for-regression` for implementation branches that require
Step 7b, `--forbid-label needs-fixes`, `--tracker-required true` when tracker
status is claimed, and both `--require-review-summary true` and
`--require-review-threads true` when Step 7 was configured. A helper
`discrepancy` result sends the runner back to the appropriate existing gate:
Step 7a for review findings, Step 8 for CI, Step 8a for labels/readiness, Step
8b for tracker state, or human escalation for unavailable required surfaces.
Only a passing self-check may be reported as terminal ("ready for human
review").

---

## Step 9: Feedback Loop

When a human requests changes on a PR:

1. Remove `ready-for-human-review`
2. Add `needs-fixes`
3. Address the feedback
4. Push fixes; on an implementation PR, add your Model Used entry with `model-used-section.py add` ([Model Used entry after pushing to an open implementation PR](#model-used-entry-after-pushing-to-an-open-implementation-pr))
5. For spec and plan PRs, verify the PR description still contains a current `Document Quality Gate` log
6. Run Step 7a (internal review gate) — all internal reviewers must approve before proceeding
7. Run Step 7 (external automated reviewers)
8. Run Step 7b (implementation PRs only)
9. Run Step 8 (CI loop)
10. Run Step 8a (label readiness checklist) — this is **mandatory** to verify the PR is non-draft, `ready-for-regression` is applied on implementation PRs, and `ready-for-human-review` is applied
11. Run Step 8b (update tracker status)
12. Run Step 8c (post-label independent verification) — query GitHub directly to confirm base branch, labels, review comment, and CI before reporting ready
13. Notify human that feedback has been addressed and the PR is ready again

See `92-pr-readiness-signal-protocol.md` for label definitions.

---

## Step 10: Post-Merge Status Transitions and Local Cleanup

When a human confirms that a PR has been merged, or when this runner merged a PR
through the delegated merge gate, update the issue tracker and clean up local
state. The tracker Status comes from the `merged` row of the canonical mapping
in [`tracker-status-mapping.md`](../tracker-status-mapping.md): `Spec Ready`
for `spec/*`, `Plan Ready` for `implementation-plan/*`, and `Merged` for
`feature/*`, `fix/*`, `refactor/*`, and `hotfix/*`. Resolve it with
`./scripts/development-workflow/tracker-status-for.sh --event merged --branch
<merged-branch>`.

**A PR may resolve more than one item** (#1391). `post-merge-cleanup.sh`
processes the branch-derived issue plus the closing-keyword references in the
PR title, body, and commit messages that belong to the hub tracker (see the
table below), and warns about bare `#N` title references it did not process.
Verify the transition for **each** referenced item — do not stop after the
first.

| Where the merged PR lives                     | Closing-keyword form               | Applied to the hub tracker? |
| --------------------------------------------- | ---------------------------------- | --------------------------- |
| Hub repo, or `single_repo` mode               | `Fixes #N`                         | Yes                         |
| `workflow_hub` product repo                   | `Fixes #N` (bare)                  | No — skipped with a `NOTE:` |
| `workflow_hub` product repo                   | `Fixes <hub-owner>/<hub-repo>#N`   | Yes                         |
| `workflow_hub` product repo, hub slug unknown | any                                | No — warned, none applied   |

A skipped bare reference names a product-repo issue, so it needs its own
disposition (closed in the product repository, or confirmed non-closing) in the
item report. See
[`cross-repo-pr-flow.md`](../cross-repo-pr-flow.md#closing-keywords-in-product-prs).

A "references issue(s) … without a closing keyword" warning is
**non-terminal**: cleanup stays incomplete until every named issue has an
explicit disposition — processed (closed and status-updated) or confirmed
non-closing — recorded in the item report.

**Key rules:**

- When a spec or plan PR is merged, set the tracker status to the corresponding **Ready** status (`Spec Ready` or `Plan Ready`) — **not** `Merged`. Only implementation PRs (feature, fix, refactor, hotfix) go to `Merged`.
- The `/post-merge-cleanup` skill and `post-merge-cleanup` command follow this same table when updating tracker status.
- Prefer the canonical cleanup helper after merge verification. Pass the target
  base explicitly when it is not the repository default. In `workflow_hub` mode,
  pass `--repo <product-repo>` for product-owned implementation branches:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
./scripts/development-workflow/post-merge-cleanup.sh --merge-session "$MERGE_SESSION" [--repo <product-repo>] --base <base-branch> --pr <merged-pr-number> <merged-branch>
```

- Cleanup never removes the caller's own worktree (#1386). When the merged
  branch is checked out in the worktree named by `--repo-root`, or in the
  worktree the helper is invoked from, it detaches that worktree onto the updated
  base instead (`CALLER_WORKTREE_ACTION=detached`) and then deletes the branch.
  Without `--repo-root`, the helper uses the calling worktree rather than the
  main clone. `CALLER_WORKTREE_ACTION=detach_failed` with
  `LOCAL_DELETE_RESULT=skipped` means conflicting uncommitted changes blocked the detach;
  tracker updates still run, and the local branch needs manual cleanup.
- After cleanup, re-read the live tracker status and Project status. If the live
  status does not match the canonical `merged` Status above, re-apply the
  tracker transition before reporting the item terminal.
- For implementation branches (`feature/*`, `fix/*`, `refactor/*`, and
  `hotfix/*`), `post-merge-cleanup.sh` must report remote branch cleanup
  evidence before the item is terminal. Accept `REMOTE_DELETE_RESULT=deleted`
  or `REMOTE_DELETE_RESULT=not_found` as successful/idempotent outcomes after a
  merged PR is verified. Treat `REMOTE_DELETE_RESULT=skipped` or
  `REMOTE_DELETE_RESULT=failed` as non-terminal cleanup failures and report the
  named branch and PR context. Spec and implementation-plan branches are
  expected-persistent remotely and do not require implementation remote deletion
  evidence.
- Before reporting post-merge cleanup or tracker reconciliation complete, run
  `item-completion-self-check.sh` for the cleanup claim, using the current base
  worktree path, `--stage cleanup`, and
  `--expected-tracker-status "<expected status>"`. When the item filed
  follow-ups, also pass `--pr <merged-pr>`, the merged workflow branch as
  `--branch` (it is verified against the PR head, not the local checkout),
  `--expected-base <current base branch>`, and one
  `--followup <issue>=<fixed|deferred>` per follow-up issue, so every
  `deferred` issue is confirmed still open. Without follow-ups, omit those
  flags and use the current base branch as `--branch`, as before. Paste the
  `## Ground-Truth Completion Verification` section into the cleanup report.
  Any `discrepancy` or `unavailable_required` result keeps cleanup non-terminal.
- If manual cleanup is required, clean up local branches and worktrees associated with the merged PR:

```bash
git fetch origin
cd <repo-root>                          # CRITICAL: change to repo root before removing worktree (see Step 3)
git worktree remove <worktree-path>     # remove worktree first (branch is checked out there)
git branch -D <merged-branch>           # force-delete local branch (squash merges need -D)
```

If the item's tracker status is already in a further-advanced state (e.g., already `In Development` when a spec PR merges), do not roll it back — leave it as-is and only clean up local branches/worktrees.

---

## Step 11: Guardrails Audit Recording

After any delegated review decision, fix, merge, block, or escalation decision,
record audit evidence if `audit.pr_disposition_record` is `required` in the
effective guardrails. See `guardrails-enforcement.md` section 8 for the full
rules and helper invocations.

**Named stop-and-name behavior**: At any decision point during the run, if a
configured stop condition is met or required state is missing, stop before the
guarded action and report:

1. The exact stop condition name (from `guardrails-enforcement.md` section 4).
2. The affected work item (issue number, PR number, or branch).
3. The human action required to unblock.

Stop conditions never weaken below the baseline human-stops defined in
`guardrails-enforcement.md` section 4. Every stop appears in the Work Item
Runner Summary under a "Stops" section with its named cause, affected item, and
unblocking action.

**`architecture_decision` coverage analysis (required before the terminal
summary)**: where the named stop condition is `architecture_decision`, before
emitting the terminal Work Item Runner Summary, the runner performs the
per-axis coverage analysis and produces the well-formed escalation report
defined by the canonical page
[`architecture-decision-escalation.md`](../architecture-decision-escalation.md)
— axis decomposition, per-axis coverage verdict, per-citation conformance
declaration (including the per-citation declaration rule for mixed reports),
and a requested decision scoped to genuinely open axes only. Attach the full
report to the Work Item Runner Summary's `Stops:` line. Do not restate the
canonical page's full vocabulary here — link to it.

**No genuinely open axis (continuation, not suppression)**: where the coverage
analysis finds every axis Settled by specification, every citation on those
axes carrying a determined declaration of `Conforms` or `Not yet implemented`
(never `Departs`, never undetermined conformance, and never an unresolved
raised substance question), the runner is not uncertain, and the runner does
not dispute any citation's substance, the `architecture_decision` trigger's own
precondition was never actually met — applying the cited lines is what the
specification already required. The runner applies the cited lines and
continues; this is **not** a relaxation of the stop condition, only a
recognition that the analysis has shown no genuinely unanswered question
exists. This continuation path does **not** apply — and the run stops under
`architecture_decision` instead — when: any axis remains Genuinely open; any
citation on a settled axis is `Departs` and correction is not the obvious next
step (see the dispute branch below); any citation's conformance cannot be
determined; or a reviewer or human has actually raised a citation's substance
in question and the runner genuinely cannot resolve it (the canonical page's
raised-question gate).

**Departs on an otherwise-fully-settled report**: where every axis is settled
but a citation declares `Departs`, the runner either corrects the behavior to
conform (the citation then conforms, and the continuation path above applies)
or, where the departure is instead a substance dispute, raises the departure as
its own separate axis — **Genuinely open** with the reason **Governing line
disputed**, carrying a required proposed amendment for what the line should
become — while the covered axis stays **Settled by specification**. The runner
then stops for that new axis only; it does not continue past it.

**PR durability (upsert, not append-only)**: where a pull request exists for
the work item and the run stops under `architecture_decision`, the runner
**upserts** a single durable PR issue comment carrying the escalation report,
rather than posting a new comment on every run. The comment body starts with
the HTML marker `<!-- architecture-decision-escalation -->` followed by the
heading `## Architecture decision escalation`, then the full report content
already attached to the run summary. Do **not** model this on Step 7a's
`gh pr comment` — that call posts a new comment on every exit and is not the
pattern here. Instead, use the same idempotent find-marker-then-PATCH-or-POST
algorithm `apply_comment`/`find_marker_comment_id` in
`scripts/development-workflow/run-epic-audit-trail.sh` already use for
checkpoint-status and security-advisory marker comments (or an equivalent
shared helper with the same contract):

1. Paginate the PR's issue comments (`gh api --paginate` across
   `issues/<pr>/comments`) and locate an existing comment whose body contains
   the marker `<!-- architecture-decision-escalation -->`.
2. If found, `gh api` `PATCH` that comment's body in place.
3. If not found, **re-run the marker lookup immediately before POSTing** (the
   same re-check `apply_comment` performs) so a concurrent run cannot create a
   duplicate; `PATCH` if the re-check now finds it, otherwise `POST` a new
   comment.

This reuses the *existing* marker-comment upsert mechanism to satisfy the
spec's PR-durability acceptance criterion (the report must be "readable on
that pull request after the run ends" where a PR exists) — it is not a new
routing or notification destination (spec Out of Scope, item 7). A run that
stops before any pull request exists gets no new durable destination from this
requirement; its durability remains whatever the existing stop-message
contract already provides. No new script is required for this MVP unless
implementation extracts a shared helper.
