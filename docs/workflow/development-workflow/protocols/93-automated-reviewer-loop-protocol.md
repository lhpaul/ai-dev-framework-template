# Protocol: Automated Reviewer Loop (Standalone)

## Merge-session admission and recovery

After ordinary review/CI/readiness and before any merge-operation audit, hold, bypass, merge or follow-up mutation, follow [Protocol 94 section 3.6](94-batch-merge-protocol.md#36-merge-session-admission-and-recovery). Freeze the entire selected ordered set in one authoritative owner-bound session; an unaffordable set admits no prefix. Supply the same `--merge-session` to mutating merge/cleanup helpers, and `--operation merge` to operation-owned audit calls. Direct authorized `gh pr merge` commands run through `workflow-merge-budget.py run-step` with their existing argv unchanged. Read-only risk classification remains separate; delegated merge requires the durable session plus all existing gates.

Deferred reports quota/reset, recorded PR states and pending follow-up without operation-owned remote writes; fresh selected PRs stay unmerged, while recovery deferral retains historical merged/uncertain facts. Waiting records a verified queue/auto-merge submission, stops subsequent selected merges and leaves merge-dependent follow-up pending. Interrupted retains completed/uncertain/pending work locally even if every API fails; stop further selected merges and use explicit verified recovery without duplicate submission or uncertain mutation replay. Completed requires all owned planned follow-up independently verified, including tracker and audit. Budget admission grants no risk, checkpoint, admin or deletion authority. Report the session recovery command together with the existing Ground-Truth Completion Verification before claiming a workflow terminal outcome.

**Agent role**: Runner of the automated reviewer loop
**Purpose**: Run the automated reviewer loop and CI loop for one or more PRs until each PR is clean and ready for human review, or escalate to human

This protocol is **standalone**: it can be invoked for any open PR (or set of PRs) without full orchestration. It reuses **Step 7** and **Step 8** of `91-orchestrate-work-protocol.md` as-is; this document only adds how to choose the target PR(s) and how to report.

---

## When to use

- A human asks to run the automated reviewer loop on a specific PR or on the current branch's PR
- You want to advance one or more open PRs through automated review and CI without running full workflow discovery
- After pushing fixes to a PR, to re-run the loop until clean or escalate

> **Release PR exemption**: Only `release/*` heads are exempt: `pr-review-loop.sh` exits with `RESULT=skipped` and `REASON=release_pr` because their constituent changes were already reviewed on implementation PRs. `hotfix/*` carries new code from `main` and runs configured draft and ready reviewers like `fix/*`. `backport/hotfix/*` may retain its abbreviated loop for already-reviewed code. For release readiness, follow [`05-prepare-release-protocol.md`](05-prepare-release-protocol.md) Step 7.

> **Run in the foreground — do not background-and-yield**: This protocol reuses Step 7 and Step 8 of [`91-orchestrate-work-protocol.md`](91-orchestrate-work-protocol.md) as-is, including the mandatory foreground-execution rule defined in those steps ("run in the foreground, never background-and-yield"). See that document for the full rule and rationale; it applies here exactly as written there.

---

## Scope: which PR(s)

Determine the target PR(s) in this order:

1. **Explicit PR number** — from the command or user message (e.g. "run reviewer loop on PR 42")
2. **Current branch** — if the user said "current" or "this PR" or did not specify: resolve the PR for the current branch, e.g. `gh pr view --json number --jq '.number'` from the repo root (or equivalent)
3. **Multiple PRs** — only if the user explicitly asked for "all open workflow PRs" or similar; then discover open PRs (e.g. branches `spec/*`, `implementation-plan/*`, `feature/*`, `refactor/*`, `fix/*`, `hotfix/*`) and run the loop for each, one at a time unless the tool supports parallel runs

If no PR can be determined, ask the user to specify a PR number or to run from a branch that has an open PR.

Before running reviewer or CI scripts, preserve repository context from the
caller. In `single_repo`, target the current repository as before. In
`workflow_hub`, implementation PR review/CI must target the selected product
repository, while spec/plan and hub-only workflow PRs target the hub. Pass
repository context through to shared scripts such as `pr-review-loop.sh` and
`pr-ci-loop.sh`; do not duplicate product repository selection logic inside a
command wrapper.

---

## Procedure (per PR)

### Pre-flight: draft-state check

Before running any scripts, check whether the PR is in draft state:

```bash
gh pr view <number> --json isDraft --jq '.isDraft'
```

If the result is `true`, do **not** mark the PR ready before the draft GitHub
gate. Run `review.on_draft.github` first, then let `pr-review-loop.sh` convert
the PR at the ready-phase boundary before dispatching `review.on_ready.github`.
Protocol 91 Step 7a is the source of truth for the reviewer-to-draft-restriction
mapping; see its "Draft-state pre-check" section for the full table. For
CodeRabbit specifically, when it is explicitly configured as an opt-in reviewer,
check `.coderabbit.yaml`:

```bash
grep -E '^\s*drafts:\s*false' .coderabbit.yaml
```

If the file is absent or the key is not present, CodeRabbit defaults to
`drafts: false` — treat it as draft-restricting.

When a draft-restricting reviewer is listed in `review.on_ready.github`, the
ready transition happens after the draft gate:

After Step 7a APPROVED, run the executable **ready-transition preflight** in
[Protocol 91](91-orchestrate-work-protocol.md#draft-github-gate-before-ready-phase-reviewers).
It verifies fresh draft-gate output before invoking the full loop. The existing
`release/*` intentional skip remains allowed only with matching
PR/branch skip evidence and an unchanged head.

The preflight invokes the full loop only after verifying the draft verdict.
That full loop marks the PR ready immediately before the first ready-phase
reviewer. This prevents silent reviewer skip while preserving draft-phase
coverage — CodeRabbit configured with `auto_review.drafts: false` produces no
comment when it bypasses a draft PR, making the omission invisible to the agent.

#### Haystack large-PR analysis limit

When the current-head `Haystack / Review` check is completed and explicitly
states that the pull request exceeds Haystack's analysis or file limit,
`haystack-reviewer.sh` terminates promptly with `RESULT=skipped`,
`REASON=analysis_skipped_file_limit`, and
`DISPLAY_RESULT=skipped (analysis file limit)`. This is a permissive skip for
Haystack only. It remains visible in the script-owned Automated Reviewer Loop
Summary and `reviewer_loop_history.v1`, and it must not bypass a blocker from
another reviewer, CI, unresolved review threads, regression, documentation
alignment, completion verification, or readiness gates.

Generic skip-like text, comments, incomplete check runs, and prior-head
evidence are not authoritative. If the exact terminal reason is absent, keep
following the existing pending, unavailable, finding, or No verdict yet path
(see "Reviewer wait budgets and outcome classes" below) rather than manually
posting a clean summary.

#### CodeRabbit CLI unavailable or rate-limited reviews

When `coderabbit-cli` is configured in `review.on_draft.github` or
`review.on_ready.github`, `pr-review-loop.sh` dispatches
`coderabbit-cli-reviewer.sh` instead of the CodeRabbit GitHub App path. The CLI
platform may return `RESULT=skipped` for missing CLI installation, missing auth,
invalid or ambiguous output, timeout, or warning-policy rate limits. This is
permissive for aggregate sequencing but is not evidence that a fresh CodeRabbit
CLI review found no issues. A `timeout` skip (the CLI was still running when
its wait budget ended) is the kept No verdict yet skip and does not apply
`reviewer-failed`; the `no_output`, `invalid_json`, `ambiguous_output`,
`cli_failed`, `unavailable`, and `unauthorized` skips carry failure evidence
and apply `reviewer-failed` while staying non-blocking (#1789).

Strict CLI rate-limit policy returns `RESULT=escalate` with
`REASON=rate_limited`. Treat that like any other platform escalation.

#### Codex GitHub terminal evidence

When `codex-github` is configured, `pr-review-loop.sh` must only treat the
platform as clean after Codex publishes evidence tied to the current PR head:

- a submitted Codex GitHub review whose `commit_id` matches the current
  `headRefOid`, or
- a Codex-authored root PR comment with a `Reviewed commit` marker matching the
  current `headRefOid`, or
- current-head Codex inline review comments, treated as findings.

A thumbs-up reaction on the trigger comment is an acknowledgement only. It is
not SHA-pinned review evidence and must be treated as `waiting_on_reviewer`
(`REASON=codex-github-reaction-without-review`), not clean and not an
escalation (#1757).

A resolved Codex review conversation must not, by itself, count as a current
blocker: `pr-review-loop.sh` and `codex-github-reviewer.sh` share one
applicability-aware thread counter
(`codex-github-evidence-lib.sh`'s `codex_review_thread_evidence_counts`) that
excludes resolved, outdated, dismissed-review, and non-live-head-commit
threads from blocker counts. See
[`codex-github.md`](../integrations/codex-github.md#resolved-codex-findings-and-blocker-counting-1757)
for the full counting contract, the removed `unresolved_count=1` floor, and
this item's scope note.
Codex-authored root PR comments without a current-head `Reviewed commit` marker
are not SHA-pinned clean evidence; use them only for acknowledgement,
usage-limit, and setup-failure detection.
Likewise, a Codex response asking the operator to create a cloud environment for
the repo is setup failure evidence; do not use the empty review/comment from
that path as a clean result. This recorded environment error cannot be
silently overridden by a later thumbs-up reaction or by review/comment
evidence that is not strictly newer than it — but a genuinely fresh,
strictly newer current-head review (e.g. after the operator creates the
environment mid-poll) is allowed to supersede it, matching the newest-wins
rule applied to every other evidence type. A blocking terminal or review
finding is the one exception to newest-wins: it always wins outright over
an environment-setup error regardless of timing, so an actionable finding
can never be hidden behind an "unavailable" verdict. Likewise, a SHA-pinned
terminal comment is never classified as an environment-setup error even if
its finding text happens to quote the setup sentence verbatim — terminal
evidence is never routed through the environment-error classifier. A
usage-limit notice follows the same PRIORITY rules as an environment-setup
error for ranking purposes, but NOT the same RETENTION rule: unlike an
environment-setup error, a usage-limit notice terminates the invocation
immediately upon detection (exit code 3), rather than being retained
through the rest of the poll window for a later, strictly newer review to
potentially supersede it. This applies within a
single poll as well as across polls: an environment-setup
error is not silently discarded by a same-fetch or later plain
acknowledgement, since a bare
acknowledgement carries no information and is never treated as competing
evidence.

Once terminal evidence is selected, `APPROVED` requires the response to
reproduce, whitespace aside, one of a small set of exact captured
clean-response templates covering the entire body — footer included, with no
truncation step of any kind. Anything else is treated as `NEEDS_REVISION`
regardless of how close it reads to a genuine approval, including a response
that carries the real vendor footer but does not exactly match an evidenced
template (issue #1491's conservative-verdict-classifier implementation
plan). A bare, non-terminal acknowledgement comment is still routed to
wait-for-more-evidence as before; that wait is gated on the evidence being
non-terminal, so a footer-bearing near-miss on genuinely terminal evidence
always reaches the `NEEDS_REVISION` safe-fail rather than being misrouted to
a wait/timeout — **unless** that terminal evidence itself matches neither an
approved template nor the documented blocking markers, in which case it now
escalates rather than safe-failing (see the outcome table below, #1757).

##### Codex phase outcomes (#1757)

The Codex phase's normative outcome set — cross-linked to the spec's own
decision-gate matrix rows in
[`1_1757-resolved-codex-findings_specs.md`](../../../specs/developments/20260915075927_1757-resolved-codex-findings/1_1757-resolved-codex-findings_specs.md#complex-workflow-decision-gate-matrix)
— is:

| Outcome | `REASON=` | Meaning |
| --- | --- | --- |
| `clean` | — | Terminal clean evidence for the live head (submitted non-blocking review with the full head SHA and a clean body, or a fresh marker-pinned clean root comment) |
| `needs_fixes` | `unresolved_review_threads` | An applicable unresolved live-head conversation, a `CHANGES_REQUESTED` review, or a terminal finding correlated to an unresolved conversation |
| `waiting_on_reviewer` | `codex-github-review-pending` | No terminal live-head evidence yet, only stale/prior-revision evidence, or every current-head finding is cleared (resolved) with no other applicable unresolved conversation — the cleared-findings retrigger path |
| `waiting_on_reviewer` | `codex-github-reaction-without-review` | Acknowledgement-only evidence (reaction, draft review, or a clean-looking comment with no reviewed-revision field) for the live-head attempt |
| `escalate` | `codex_current_verdict_malformed_revision_marker` | A `Reviewed commit` marker is syntactically unusable (empty, non-hex, multiple tokens, or an interior-substring/superstring of the live head) and is the newest live-head evidence within the head's evidence window |
| `escalate` | `codex_current_verdict_unrecognized` | A current terminal verdict reproduces neither an approved template nor the documented blocking markers, and is not a recognized availability response |
| `escalate` | `codex_finding_thread_correlation_missing` | A current terminal finding has no stable review-thread identifier (a root-comment finding, or a review's own body finding) or no identifiable matching conversation |
| `escalate` | `evidence_unavailable_codex_thread_state` | The bounded thread/correlation evidence query failed or was left indeterminate after retry |

Both `waiting_on_reviewer` reasons are in the No verdict yet class (#1789):
they never apply `reviewer-failed`, they print `NO_VERDICT_REWAIT` and the
waiting keys, and they get the one automatic re-wait per revision, during
which the loop runs the Codex companion with `--max-retriggers 0` so no
duplicate trigger is posted. On the cleared-findings path the companion posts
a fresh trigger only when the cleared review answered the newest current-head
trigger; a strictly newer, still-unanswered trigger is polled instead.

The four `escalate` reason codes are terminal for the current run and are
never converted into `needs_fixes`, `waiting_on_reviewer`, or clean
readiness by the loop or its callers. `reviewer_loop_cap_exceeded` treats an
exhausted per-run or lifetime allowance the same way across all of
`needs_fixes`, `needs_rerun`, and `waiting_on_reviewer`: when the evaluation
would otherwise require another review cycle — including a cleared-findings
retrigger — the loop escalates (`max_cycles_exceeded` /
`max_total_cycles_exceeded`) instead. Canonical terminal clean evidence
received in the final permitted cycle still proceeds to readiness.

When both a SHA-pinned root comment and a submitted review qualify as terminal
evidence, the strictly newer one wins. On an exact timestamp tie (GitHub
timestamps are second-resolution), any response that is not a clean approval
must win regardless of which side supplied it — this covers both explicitly
blocking evidence and an unrecognized-format response (which the verdict
classifier would otherwise safe-fail to `NEEDS_REVISION`); a clean submitted
review tied with a blocking or unrecognized-format root comment (or vice
versa) must resolve away from the clean approval, not to whichever side
happens to be evaluated first. Selecting the terminal root comment must also
be independent of the latest root comment overall: a later non-terminal
acknowledgement or setup-error comment must never discard an earlier
SHA-pinned blocking root comment.

Root comments are a terminal evidence source, so a failed fetch of Codex root
PR comments (including during the async grace-period poll) must be treated as
unavailable and must not let a clean submitted review be accepted before the
root comments are known. Fail closed, not open.

#### Missed-finding telemetry (`missed_findings`)

When an **external** reviewer reports **blocking** findings on an attributable
commit, `pr-review-loop.sh` writes a `missed_findings[]` element into that
round's `reviewer_loop_history.v1` entry (schema string unchanged). Each
element records the external reviewer, the reviewed commit (joined from
`reviewed_heads[]`, never from `loop_head_sha`), the blocking count, every
distinct finding path, the local evidence state, and a three-value
`classification`: `confirmed_miss` (`clean_same_commit`), `possible_miss`
(`clean_earlier_commit`), or `not_a_miss` (every other state, including
`unknown`).

The local evidence state is derived from the local reviewer's **most recent**
verdict (not its most recent *clean* verdict), using per-platform
`platform_results` plus `reviewed_heads[]`. The current round is composed as a
synthetic entry before selection so a same-round local clean + external block
is visible. Records accumulate; they never change readiness, labels, or merge
decisions.

Summary lines are one per record, at most 200 characters, with at most three
named paths and an always-stated file total. When history cannot be appended
to and a record was owed, the prior history block is left byte-for-byte
unchanged and the summary reports the telemetry failure; when no record was
owed, an unwritable history produces no telemetry-failure report.

#### Expensive reviewer gate (`codex-github`)

Before dispatching an expensive reviewer (`codex-github` today),
`pr-review-loop.sh` evaluates a dedicated pre-dispatch gate. Membership is a
fixed property of the reviewer (`EXPENSIVE_REVIEWER_PLATFORMS`), not repository
config. Expensive reviewers are reordered last **within their own phase
bucket** (draft vs ready / `phase_after_clean`) so peer evidence is reachable;
the reorder never crosses the draft/ready boundary.

Conditions are evaluated in order and stop at the first unmet one:

1. **Local current-head evidence** — `local-ai-reviewer` is in the resolved
   platform list and its `platform_reviewed_heads` entry classifies as
   `current` against `loop_head_sha`. Exact-match allow-list: both derived
   values must be the literal `1`. Missing, unexpected, or stale values defer
   (`local_evidence_missing` or `local_evidence_stale`). When
   `local-ai-reviewer` is in **neither** `review.on_draft.github` nor
   `review.on_ready.github` (`EXPENSIVE_GATE_REASON=local_reviewer_not_configured`),
   no retry can ever satisfy this condition, so the gate does not defer: it
   returns `EXPENSIVE_GATE_RESULT=config_error` with
   `EXPENSIVE_GATE_ESCALATION=expensive_gate_local_reviewer_not_configured`,
   and the loop ends at once with `RESULT=escalate` /
   `REASON=expensive_gate_local_reviewer_not_configured` (#1817). The outcome
   is a repository configuration error, not a PR defect; it spends no
   deferral budget. Fix it by adding `local-ai-reviewer` to the effective
   config, by removing the expensive platform, or with
   `PR_REVIEW_LOOP_FORCE_EXPENSIVE_REVIEWERS=1` for a justified one-off run.
   Derived from in-loop state — never from the
   `LOCAL_AI_*` stdout keys as environment variables. On `spec/*` branches the
   local reviewer also runs a second, non-blocking strict-spec pass (see
   [`integrations/local-ai-reviewer.md`](../integrations/local-ai-reviewer.md)
   and [`strict-spec-checks.md`](../strict-spec-checks.md)); `STRICT_SPEC_*`
   keys and the history `strict_spec` object never change the ordinary verdict.
   On `implementation-plan/*` branches the local reviewer may run a second,
   non-blocking strict-plan pass when at least one implementation-plan document
   changed (see [`strict-plan-checks.md`](../strict-plan-checks.md));
   `STRICT_PLAN_*` keys (including `STRICT_PLAN_APPLIED` when applied) and the
   history `strict_plan` object never change the ordinary verdict. At most one
   strict checklist reaches `applied` per review.
   The local reviewer also emits `REVIEW_STAGE`, `REVIEW_STAGE_SOURCE`, and
   `REVIEW_CHECKLISTS` on stdout; `pr-review-loop.sh` forwards them into loop
   summaries as `PLATFORM_<n>_REVIEW_STAGE`, `PLATFORM_<n>_REVIEW_STAGE_SOURCE`,
   and `PLATFORM_<n>_REVIEW_CHECKLISTS`. It also emits `REVIEW_DOCTRINE_STATE`,
   `REVIEW_DOCTRINE_PATTERN_COUNT`, and `REVIEW_DOCTRINE_VERSION`; the loop
   forwards them as `PLATFORM_<n>_REVIEW_DOCTRINE_STATE`,
   `PLATFORM_<n>_REVIEW_DOCTRINE_PATTERN_COUNT`, and
   `PLATFORM_<n>_REVIEW_DOCTRINE_VERSION`.
2. **Preceding peer evidence** — every platform that precedes this reviewer
   under the reordered list (same-bucket non-expensive peers plus every earlier
   bucket) has already run with acceptable evidence: `clean`, or `skipped`
   whose reason is a member of
   `EXPENSIVE_GATE_ACCEPTED_SKIP_REASONS`
   (`not_configured`, `explicit-skip`, `release_pr`, `unsupported-platform`)
   **and** `reviewer_failed_label_required_for_result` returns false. Peer set
   is phase-scoped, not the whole list — a draft-phase expensive reviewer does
   not wait on ready-phase peers.
3. **Review threads** — zero unresolved, non-outdated review threads, bound to
   the same `loop_head_sha` (else `evidence_head_moved` /
   `evidence_unavailable_review_threads`).
4. **Baseline checks** — the non-reviewer check set on `loop_head_sha` is
   **non-empty** and every member is `SUCCESS`, `SKIPPED`, or `NEUTRAL`. An
   empty set defers with `baseline_checks_unobserved` (vacuous-green is not
   green). Reviewer-owned check names from
   `configured_reviewer_check_names_json` are excluded, and so is any status
   whose name starts with `Reviewer-loop completion guard (#` (#1879), and
   the CheckRun named `policy` whose `workflowName` is exactly `PR policy`
   (#1884). That workflow job posts the guard. On pull request events it no
   longer fails with a non-clean verdict (#2237), but red `policy` checks
   from earlier workflow versions can remain on a head. The
   guard reports this loop's own last summary and turns green only after a
   clean summary, which needs this gate to pass first, so counting it would
   deadlock the gate after any non-clean run. `pr-ci-loop.sh` still counts
   both the guard status and its policy CheckRun for final CI readiness.

Fail-closed on unreadable inputs (`evidence_unavailable_head`,
`evidence_unavailable_review_threads`, `evidence_unavailable_checks`).

A **deferred** outcome sets the loop aggregate to `needs_fixes` with
`REASON=expensive_gate_deferred` so readiness is withheld and Step 7 re-runs;
it also **breaks** the platform iteration immediately so a later ready-phase
platform cannot call `gh pr ready`. When the ready-phase transition is about
to start and any **remaining** ready-phase platform is expensive, the loop
**preflights** those expensive gates **before** `ensure_pr_ready_for_ready_phase`
/ `gh pr ready`, because vendors such as Codex may auto-start a review when a
draft is marked ready. That preflight uses peer scope `earlier_buckets` only
(draft peers + local/thread/baseline checks) so same-bucket ready peers such as
`bugbot` — which themselves require the PR to be ready — cannot deadlock the
transition. The full per-platform gate (including same-bucket peers) still runs
again immediately before `run_platform_review`. Deferrals are bounded by a head-scoped
occurrence counter (`PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS`, default `3`) —
the existing cycle caps cannot bound them because they unique-bucket
`needs_fixes` by head+result. At the cap the loop escalates with
`RESULT=escalate`. `EXPENSIVE_GATE_ESCALATION` is emitted **only** on a
`deferral_cap` or `config_error` result, and the loop uses it as the
escalation `REASON`. It is one of:

- `expensive_gate_deferral_cap` — budget exhausted for this head
- `expensive_gate_deferral_budget_unreadable` — ledger marker present but
  unreadable (`EXPENSIVE_GATE_DEFERRALS=-1`); an *absent* ledger is `0` and
  defers normally
- `expensive_gate_local_reviewer_not_configured` — `config_error`:
  `local-ai-reviewer` is not configured, so condition 1 can never be met. The
  loop escalates on the first evaluation, before any deferral and in both the
  per-platform gate and the ready-phase preflight (so the PR is not marked
  ready). The ledger records `expensive_gate.result: config_error`, which the
  head-scoped deferral count does not include.

`PR_REVIEW_LOOP_FORCE_EXPENSIVE_REVIEWERS=1` bypasses the gate for manual
escalation: the gate still evaluates and emits `EXPENSIVE_GATE_RESULT=forced`
with the reason it would have deferred; justify use in the PR. Forced runs do
not set the `needs_fixes` aggregate.

Telemetry keys: `EXPENSIVE_GATE_PLATFORM`, `EXPENSIVE_GATE_RESULT`,
`EXPENSIVE_GATE_REASON`, `EXPENSIVE_GATE_HEAD`, `EXPENSIVE_GATE_DEFERRALS`,
`EXPENSIVE_GATE_MAX_DEFERRALS`, and (on `deferral_cap` only)
`EXPENSIVE_GATE_ESCALATION`. The summary comment includes an
`**Expensive reviewer gate:**` line; the `reviewer_loop_history.v1` entry
carries an additive `expensive_gate` object (`platform`, `result`, `reason`,
`head`).

### Second local pass before the ready-phase gate (#1656)

Immediately before `ensure_pr_ready_for_ready_phase`, when ready-phase platforms
are configured, the loop evaluates whether the local reviewer's most recent
verdict is **clean on `loop_head_sha`**. When it is not — because the head moved
after a fix, prior findings remain, or the invocation omitted a configured local
reviewer — the loop dispatches `local-ai-reviewer` **once** and requires that
pass to be clean before converting the PR to ready or dispatching ready-phase
reviewers. This is a **re-dispatch**, complementary to the expensive-reviewer
gate's refusal when evidence is missing for other reasons.

The condition reads the repository's configured platform list
(`reviewer_loop_repo_configured_platforms`), not the invocation-filtered
`platforms[]` array, so an explicit `--platform` run that omits a configured
local reviewer still owes a pass when evidence is stale.

**Reasons** (`LOCAL_SECOND_PASS_REASON`, always emitted):

| Reason | Meaning |
| --- | --- |
| `not_required` | Current-head clean evidence exists; no pass ran |
| `head_changed` | Verdict is clean on an older commit |
| `prior_findings` | Verdict is not clean |
| `no_evidence` | Configured local reviewer has not reported on this head |
| `no_local_reviewer` | Repository has no local reviewer configured; gate proceeds |
| `failed_for_head` | A prior pass failed on this head and neither the head nor the review inputs changed; refusing without dispatch |
| `review_inputs_changed` | Every `needs_fixes` failure on this head reviewed different PR body/comment evidence than the current one; the head is re-reviewed |
| `infrastructure_retry` | One run on this head failed for an infrastructure reason (timeout, crash, unavailable pass); the one bounded retry runs |
| `head_moved_during_pass` | Live PR head does not match `loop_head_sha` on a proceed path. This includes a clean second pass whose head then moved, and also `not_required` / `no_local_reviewer` paths that never dispatched a pass because the live-head re-read failed the equality test. The cycle still uses aggregate `REASON=head_moved_during_run`. |
| `local_pass_unavailable` | Pass skipped, escalated, unparseable, or clean without current-head `REVIEWED_HEAD` evidence |
| `human_override` | A valid human override for `loop_head_sha` stands in for the pass (see below); the reviewer is not run |
| `finding_deferral` | The recorded verdict for `loop_head_sha` is reused with the human deferrals that apply to it ([#2344](#human-deferral-of-a-local-ai-reviewer-finding-2344)); the reviewer is not run |

After a pass returns `RESULT=clean`, the guard verifies the pass output's
`REVIEWED_HEAD` classifies as current on `loop_head_sha` (via
`reviewer_loop_head_evidence_classify`) before proceeding; missing or stale head
evidence maps to `local_pass_unavailable`. The check reads the just-dispatched
pass output, not the first `platform_reviewed_heads` entry from earlier in the
same invocation. Every proceed path — including `not_required` and
`no_local_reviewer`, which do not dispatch a pass — then re-reads the live PR
head with `gh pr view` and compares it to `loop_head_sha`. An empty or
unreadable snapshot maps to `local_pass_unavailable`; a mismatch maps to
`head_moved_during_pass` with aggregate `REASON=head_moved_during_run`.

Telemetry: `LOCAL_SECOND_PASS=0|1` and `LOCAL_SECOND_PASS_REASON=<reason>`.
When the pass records a result (it ran, or a human override stood in for it),
its block is printed under
`LOCAL_SECOND_PASS_PLATFORM_NAME`, `LOCAL_SECOND_PASS_PLATFORM_RESULT`, and the
matching `LOCAL_SECOND_PASS_PLATFORM_*` keys. The pass is not a `PLATFORM_LIST`
entry, so it never adds a `PLATFORM_<n>` block past `PLATFORM_COUNT` (#2293).
When a pass fails on an unchanged head, the ledger entry records
`local_second_pass_failed_head`. The summary comment includes
`**Second local pass:** second local pass: <reason> → <result>` when a pass ran.

An ordinary pass retains the existing cycle accounting. A failed pass on an
unchanged head with unchanged review inputs refuses with `RESULT=escalate`,
`REASON=failed_for_head` by default (#1853). The ledger keys the refusal on
`local_second_pass_failed_head` plus `local_second_pass_failed_kind`
(`needs_fixes` or `infrastructure`) and, for `needs_fixes`,
`local_second_pass_failed_evidence`: the review-evidence fingerprint (PR body
and eligible conversation comments, the same `snapshot_sha256` the local
reviewer's context bundle carries) that the failing review saw.

- A `needs_fixes` failure refuses while the current fingerprint equals the
  recorded one. A description edit or a new PR conversation comment changes
  the fingerprint, so the next run re-reviews the same head
  (`LOCAL_SECOND_PASS_REASON=review_inputs_changed`) without an empty commit.
  Review-thread replies and thread resolution are not part of the fingerprint;
  record a rationale as a PR conversation comment to re-arm the review.
- An infrastructure failure (escalate, timeout, crash, unavailable pass)
  allows exactly one automatic retry on the head
  (`LOCAL_SECOND_PASS_REASON=infrastructure_retry`); a second loop invocation
  that failed for an infrastructure reason on that head refuses. Invocations
  are counted by ledger entry (`iteration`), not by `run_id`, because
  `PR_REVIEW_LOOP_RUN_ID` is shared by every invocation of one orchestration
  run.
- Fail closed: a record written before #1853 (no kind), a `needs_fixes` record
  without its fingerprint, or current evidence that cannot be collected
  refuses as before. Prior failures stay in the history.
- Each automatic same-head re-review spends a cycle on both axes
  (`max_cycles` and `max_total_cycles`): a `needs_fixes` or `needs_rerun`
  entry whose `local_second_pass_reason` is `review_inputs_changed` or
  `infrastructure_retry` is counted by its own ledger `iteration` instead of
  being deduplicated by `(head_sha, result)`, so repeated input edits cannot
  evade the caps.

An explicit `--retry-local-review-head <full-lowercase-sha>` can request a fresh
configured local review after infrastructure repair or publication of relevant
proof for recorded findings. A recorded `local_finding_unconfirmed` escalation
(written by copies of the loop that run a local-blocker confirmation pass the
finding did not survive; this loop does not emit it) does not block the retry.
It never supplies a clean verdict itself.

Each explicit retry reserves `local_review_retry_attempt: {id, head_sha, run_id}`
in the existing v1 history before any platform dispatch. The UUID is new for
each invocation. Reservation and completion with that UUID spend one slot on
both cycle axes; an interrupted reservation remains spent. Historical entries
without this object retain their previous head/result filters and deduplication.
Malformed or conflicting attempt metadata makes counts unavailable. Unavailable
counts, exhausted per-run/lifetime caps, or unverified persistence prevent
reviewer dispatch. A clean result in the final admitted slot can still proceed.
Changing run ID resets only the per-run axis; changing SHA resets neither.
Naming `local-ai-reviewer` on a head whose recorded verdict rests on human
deferrals ([#2344](#human-deferral-of-a-local-ai-reviewer-finding-2344)) uses
the same reservation and spends a cycle.

### Human override of a local-ai-reviewer verdict (#2116)

A human with write access can overrule `local-ai-reviewer` for **one head**,
for example when it keeps blocking on a doctrine gap the human has judged. The
decision is a PR conversation comment whose **first line** is the marker:

```text
<!-- reviewer-loop-human-override:v1 {"platform":"local-ai-reviewer","head":"<full 40-character head SHA>","reason":"<why the finding is overruled>"} -->
```

Free text may follow on later lines. The override is valid only when all of
these hold when the loop or readiness reads it:

- `platform` is `local-ai-reviewer`. No other platform can be overridden, and
  the marker never acknowledges PR-Agent verification items or a PR-Agent
  `escalate` verdict.
- `head` equals the current PR head. A new push re-arms the reviewer, because
  the old marker names another head.
- `reason` is a non-empty string. An optional `by` field must equal the
  comment author.
- The author is a GitHub user (not a bot or app) whose live repository
  permission is `admin`, `maintain` or `write`.

The marker must open the comment, so a summary or document that quotes it does
not count. When several valid markers name the head, the newest wins.

Agents never post this marker, even when they run on the owner's token. It is
the human's decision, and the loop reads it without ever writing it.

With a valid override, the loop does not run `local-ai-reviewer` on that head
and reports it as `RESULT=skipped`, `REASON=human_override`, plus
`REVIEWED_HEAD`, `HUMAN_OVERRIDE_BY`, `HUMAN_OVERRIDE_HEAD`,
`HUMAN_OVERRIDE_REASON` and `HUMAN_OVERRIDE_JSON`. That covers both the
platform dispatch and the second local pass, including after a failed local
review on the head (`LOCAL_SECOND_PASS_REASON=human_override`). A skip does not
turn a clean aggregate into a failure.

Audit trail: the ledger record for `local-ai-reviewer` carries
`raw_reason: "human_override"` and a `human_override` object (who, head,
reason, comment). The summary comment adds a **Human override:** section
naming the platform, head, author and reason.

Readiness does not trust that record on its own. `apply-readiness-labels.sh`
(the ledger adapter) and `item-completion-self-check.sh`
(`pull_request.local_reviewer_head`) accept a `skipped` / `human_override`
record only when it names the current head **and** a valid live marker still
exists for that head. A removed marker, a revoked permission or a new head
refuses as before. Any other `skipped` reason, such as
`LOCAL_AI_REVIEWER_DISABLED=1` (`disabled_by_config`), still refuses readiness.

The expensive-reviewer gate (`expensive_reviewer_gate`) treats a current-head
`skipped` / `human_override` record for `local-ai-reviewer` as a clean local
verdict, and accepts it as peer evidence only for that platform. Other skip
reasons and other platforms are refused as before (#2166).

If PR-Agent verification needs a local-ai-reviewer pass and cannot get one,
because the reviewer is not configured, is disabled, or already failed on the
head without `--retry-local-review-head`, the PR-Agent platform escalates
with `REASON=pr_agent_verification_requires_local_reviewer` and a
`HUMAN_ACTION` line, not `pr_agent_ambiguous_review` (which means PR-Agent
output could not be classified). This path is latent while
`apply-readiness-labels.sh --inspect-pr-agent` reports
`verification_only: false` (since #2069), and the override does not satisfy it.

### Human waiver of a codex-github reviewer that never ran (#2276)

A machine-local `.ai-dev-workflow.local.yaml` may narrow the reviewers that run
on that machine, so `codex-github` never runs on a pull request while the base
branch policy still requires it. `apply-readiness-labels.sh` then refuses
`REASON=reviewer-check-absent`, and without a recorded exit a human adds the
readiness labels by hand with no record of who accepted the missing review.
A human with write access records the waiver for one head as a PR
conversation comment whose **first line** is the marker:

```text
<!-- reviewer-waiver:v1 {"platform":"codex-github","head":"<full 40-character head SHA>","reason":"<why codex-github did not run>"} -->
```

Free text may follow on later lines. The waiver counts only when all of these
hold when readiness reads it:

- `platform` is `codex-github`. No other platform can be waived.
- `head` equals the current PR head (lowercase, 40 characters). A new push
  voids the waiver, because the marker names another head.
- `reason` is a non-empty string. An optional `by` field must equal the comment
  author.
- The author is a GitHub user (not a bot or app) whose live repository
  permission is `admin`, `maintain` or `write`. A permission read that returns
  HTTP 404 (not a collaborator) drops only that author; any other failed
  permission read, or an unreadable comment read, grants no waiver.

The marker must be on the comment's first line, with nothing but spaces or tabs
before it (no leading blank lines), so a summary or document that quotes it
does not count. When several valid waivers name the head, the newest wins.
These are the same shared marker rules as the #2116 override
(`workflow_human_marker_*` in `workflow-lib.sh`), except for two stricter
waiver outcomes: the override also accepts leading blank lines, and a failed
permission read other than 404 only skips that override author.

Agents never post this marker, even when they run on the owner's token. It is
the human's decision, and readiness reads it without ever writing it.

**Current occupancy.** The waiver comment must sit in the current head
occupancy: its comment id must be one of the issue comments the server-ordered
timeline records after the head last became the PR head (the last
`PullRequestCommit` for the head, or `HeadRefForcePushedEvent` to it). A waiver
written during an earlier occupancy of the same SHA (a force-push A, then B,
then A) does not count again, and a head with no recorded transition accepts
no waiver at all.

**Scope.** The waiver stands in only for a reviewer that never ran: no
counted codex-github review and no codex-github verdict comment on the head. A
counted review keeps the existing review path, a blocking verdict keeps
`REASON=blocking-findings`, and a clean verdict keeps the existing clean path;
the waiver is not consulted in any of them. With a valid waiver the same
finding scan as every other evidence path still runs: a Codex inline comment,
an unresolved non-outdated review thread, or a finding left under a dismissed
review refuses `REASON=blocking-findings` with no waiver reported, and a
failed thread read escalates instead of granting the waiver. A Codex
unavailability notice (usage limit, missing environment or account) posted
during the current occupancy refuses `REASON=reviewer-unavailable` with or
without a waiver; a notice from an earlier head does not block, and when the
timeline records no head transition every notice counts. Every other reviewer
platform keeps its existing behavior.

**Timeline reads fail closed.** The occupancy timeline is read from GitHub
GraphQL, and these conditions escalate (no label, exit 2) instead of reading
as an empty timeline:

- `codex-occupancy-timeline-fetch-failed`: the GraphQL call fails or returns
  nothing.
- `codex-occupancy-timeline-parse-failed`: the response carries GraphQL
  `errors`, a null `pullRequest`, a page whose timeline nodes are not an array,
  no pages at all, or an `IssueComment` / `PullRequestReview` node after the
  head's last transition without a `databaseId`. A missing id is never
  defaulted to 0.

The same read backs every other occupancy-bounded check in
`apply-readiness-labels.sh`: the current-head review binding of every
comment-only reviewer platform, the codex-github completion evidence, and the
greptile trigger. An unreadable timeline escalates there with the same two
codes.

**Changes without any marker.** A repository that never posts the marker sees
two verdict changes: an unreadable or malformed occupancy timeline now
escalates with the codes above for every comment-only reviewer that reads it,
and a `codex-github` reviewer with no review and no verdict comment but an
unavailability notice in the current occupancy now refuses
`reviewer-unavailable` instead of `reviewer-check-absent`. Both still apply no
label.

**Output.** With a valid waiver the verdict reports
`REVIEWER_REPORT=codex-github:waived` (instead of `codex-github:review`) plus
`REVIEWER_WAIVER_PLATFORM` and `REVIEWER_WAIVER_JSON` (who, head, reason and
comment). With `--json` the same data is in `reviewerWaiverPlatform` and
`reviewerWaiver`. Nothing is added when no waiver was used. A later
comment-only platform in the same run neither inherits nor erases the
`codex-github` waiver.

The pre-apply revalidation reads the waiver again, so a waiver removed or
invalidated before the label write does not count. The waiver only affects
readiness labels: it grants no merge authority, satisfies no human checkpoint,
and branch protection and the delegated merge gates still decide on their own
evidence.

### Human deferral of a local-ai-reviewer finding (#2344)

A human with write access can move **one** blocking `local-ai-reviewer` finding
on **one** head to a follow-up item. The finding stays correct and visible; it
just does not block that head. The decision is a PR conversation comment whose
**first line** is the marker:

```text
<!-- reviewer-finding-deferral:v1 {"platform":"local-ai-reviewer","head":"<full 40-character head SHA>","finding":"lf-<16 hexadecimal digits>","follow_up":"#123","reason":"<why it can wait>"} -->
```

Free text may follow on later lines. The loop summary lists the identifier of
every blocking finding, its location, its text and whether it can be deferred.

**Agents never post, edit or delete this marker**, even when they run on the
owner's token. An agent that meets a deferrable finding reports it and waits
for the human or fixes it.

**Validity.** A deferral counts only when all of these hold each time it is read:

- `platform` is `local-ai-reviewer`. No other reviewer's finding can be deferred.
- `head` equals the current PR head, and the comment was posted after that head
  last became the PR head. A new push voids it, also when the old SHA returns.
- `finding` is the identifier of a finding of that head's verdict. The
  identifier depends on the path, line and text, so a changed finding needs a
  new decision.
- `follow_up` is `#N`, `owner/repo#N`, `https://github.com/owner/repo/issues/N`
  or a tracker identifier such as `ENG-123`. The pull request itself and pull
  request URLs are rejected.
- `reason` is a non-empty string. An optional `by` field must equal the comment
  author.
- The author is a GitHub user (not a bot or app) whose live repository
  permission is `admin`, `maintain` or `write`.

When several valid deferrals name one finding, the newest wins. If the newest is
not valid, an older valid one still counts. When comments, permissions or the
head timeline cannot be read, no deferral applies.

**Findings that cannot be deferred.** The entry the framework adds when
verification evidence is missing, an entry without text or with an unknown
origin, a finding with the same identifier as another one, and every finding of a verdict whose list does not match its own count.

**Decision matrix.** The first row that fits decides:

| # | `local-ai-reviewer` on the head | Deferrals for the head | Outcome for this reviewer | Next action |
| --- | --- | --- | --- | --- |
| 1 | Valid human override | Any | Skipped by override | Continue with the other reviewers |
| 2 | Operator asked for a fresh review | Any | Decided by the new attempt through rows 3 to 10 | Run the reviewer within the cycle limits; if they refuse it, the refusal stands |
| 3 | No completed verdict that can be read | Any | As without deferrals | The run, wait, retry or escalation rules apply |
| 4 | Completed verdict, but other review evidence changed since, or this cannot be determined | Any | Decided by the new attempt through rows 3 to 10 | Run the reviewer under the existing rules |
| 5 | Clean | Any | Clean | Continue; deferrals are not needed and not listed |
| 6 | Needs fixes, but no finding is listed or the list does not match its count | Any | Needs fixes; deferrals have no effect | Operator asks for a fresh review |
| 7 | Blocking findings, at least one not deferrable | Any | Needs fixes | Resolve that entry; valid deferrals are still listed |
| 8 | Blocking findings, all deferrable | Valid for all | Clean, with deferrals listed | Continue without a new review |
| 9 | Blocking findings, all deferrable | Valid for some | Needs fixes for the rest | Fix the rest, or a human defers them |
| 10 | Blocking findings, all deferrable | None valid | Needs fixes | Fix, or a human posts a valid deferral |

**Reuse without a review.** After a human posts a deferral, run the loop again.
It compares the recorded verdict of the head with the live deferrals and does
not run the reviewer (`DEFERRAL_REUSE=1`). When every finding is covered the
result is `RESULT=clean`, `REASON=finding_deferral`; otherwise it is
`RESULT=needs_fixes` with only the remaining findings. A deferral comment is not
review evidence, so posting or deleting one does not start a new review. A
`needs_fixes` replay spends no cycle, stays `needs_fixes` at a cap and never
counts as a small-findings round.

**Asking for a fresh review.** Naming the reviewer asks for a new review:

| Invocation | Fresh review of `local-ai-reviewer`? |
| --- | --- |
| Ordinary run, reviewers taken from configuration | No. Deferrals apply to the recorded verdict |
| `--platform` with a list that includes `local-ai-reviewer` | Yes |
| `--retry-local-review-head <current head>` | Yes |
| `--compare`, or `PR_REVIEW_LOOP_DISABLE_STAGE_SKIP=1`, when `local-ai-reviewer` is in the run | Yes |
| `--platform` that names only other reviewers | No. If the second local pass is reached, deferrals still apply |
| `--ready-phase` or `--phase-after-clean` | No. They choose the phase of a reviewer |

A valid human override still comes first: none of these rows runs the reviewer
on an overridden head.

**Removing a deferral.** Deleting or invalidating a deferral makes its finding
block again on the next run, with the same recorded verdict and no new review.
Readiness labels, the completion self-check and the delegated merge gate read
the deferrals again on their own, so a deferral removed after a clean loop
refuses there too.

**Audit trail.** The ledger record keeps the identifiers of the complete verdict
(`blocking_findings`) and the applied deferrals (`finding_deferrals`). The
summary comment lists each one under **Deferred by human decision** with author,
reason, follow-up and a link to the comment. The pull request disposition comment
repeats them, and the self-check verifies that each follow-up stays open and is
not closed by the pull request.

**Three separate human decisions.** None replaces another:

| Decision | What the human says |
| --- | --- |
| Override (#2116) | The whole `local-ai-reviewer` verdict on this head is overruled |
| Waiver (#2276) | `codex-github` never ran on this head, and that is accepted |
| Deferral (#2344) | This finding is right, and it is handled in the follow-up |

The readiness-check exceptions proposed in #2264 would be another separate
decision. A deferral grants no exception to a check, risk limit, checkpoint or
merge authority.

**Rollback.** Earlier copies of the loop read a verdict that is clean only
because of deferrals as an ordinary clean one. Before reverting this feature:

1. List the open pull requests whose latest ledger has the reason
   `finding_deferral` or a `finding_deferrals` entry.
2. Remove their readiness labels.
3. Revert, and run the loop on each with `--platform local-ai-reviewer`.
4. Merge none of them until that run ends.

### Published evidence and verification

The local reviewer receives the complete PR body and every issue-comment page
as untrusted review context, including prior review history. Missing proof stays
pending until the reviewer inspects it. Publishing a comment, an unrelated clean
review, or requesting a retry cannot resolve a finding.

`review-evidence-context.py` defines the shared snapshot and explicit-proof
predicate used by the loop and readiness. Relevant body/comment edits, deletion,
request changes and head changes invalidate evidence-dependent replay. Exact
workflow bookkeeping headings are excluded from the fingerprint to avoid a
summary invalidating itself; those comments cannot be proof sources. A human
deferral comment (#2344) is excluded in the same way, because it is a decision
about a finding and not proof. API or pagination failure leaves context
unavailable.

Ticket-analysis exception (#2064, #2154): recognized, structurally valid
PR-Agent ticket analysis (Fully compliant, Partially compliant, Not compliant,
PR Code Verified) is informational. A verification request confined to that
validated section needs no local ticket proof and does not require a
`review_evidence_verification.v1` record; `apply-readiness-labels.sh
--inspect-pr-agent` reports `verification_only: false` for it, as
[`integrations/pr-agent.md`](../integrations/pr-agent.md) describes. Unknown
status, malformed, duplicate, empty or truncated ticket analysis still
escalates as `pr_agent_ambiguous_review`; the exception never certifies that an
epic is complete.

For any other PR-Agent verification request, the configured local reviewer must
verify every requested item against eligible body/comment sources. Its clean
ordinary/strict review and `review_evidence_verification.v1` proof must match
the repository/PR/head snapshot and selected authenticated request. Only
compact proof metadata is persisted in the existing trusted reviewer-loop
ledger. Readiness independently checks current context and trusted author/write
permission. Independent code/security findings, human decisions, malformed or
unknown statuses remain blocking, as do verification requests, unavailable or
malformed evidence outside the validated ticket-analysis section.

**Scope note**: This pre-flight checks `review.on_draft.github` and
`review.on_ready.github` (external reviewers used by Protocol 93 / Step 7). The
internal reviewer gate in Protocol 91 Step 7a separately checks
`review.on_draft.runner` and performs its own draft-state pre-check before any
runner reviewer is dispatched. When Protocol 93 is invoked via Protocol 91 (the
normal orchestrated path), the Step 7a pre-check and draft GitHub gate have
already controlled the ready transition; this pre-flight check is a safety net
for standalone invocations.

### Per-head reviewer staging (#1692)

The loop is staged **per current head**, for whatever multi-tool set the
repository configures — not as a special case for one reviewer.

1. `review.on_draft.github` platforms run until they are clean on
   `loop_head_sha`. The loop stops at the first non-clean platform, so a
   later-phase reviewer never runs on a head an earlier-phase reviewer has not
   cleared.
2. `review.on_ready.github` platforms run only after that gate, and only after
   the #1656 second local pass confirms current-head local clean evidence and
   `ensure_pr_ready_for_ready_phase` converts the PR.
3. On a **later cycle of the same head**, a platform the persisted
   `reviewer_loop_history.v1` ledger already records clean on that head is
   **not re-dispatched**. Its recorded verdict is replayed as this round's
   evidence instead.
4. A **new head** clears every skip on its own: the recorded clean then names a
   different commit, so the local reviewer runs again on the new head (#1656)
   before ready-phase reviewers resume.

A later tool being clean while an earlier tool is not clean on the same head is
never a loop-complete signal, and an independent GitHub App or Actions check is
never substitute evidence that an in-loop reviewer is clean on this head.

**The governing verdict** is the newest ledger entry that carries a
`platform_results` record for that platform, and the reviewed head is read from
**that same entry's** `reviewed_heads[]` (the #1648 evidence field) — never
borrowed from another entry. The predicate
(`reviewer_loop_platform_clean_for_head`) prints `clean_current`,
`head_changed`, `not_clean`, `no_evidence`, or `deferral_dependent`, and only
`clean_current` skips: missing, unparseable, non-clean, and other-head evidence
all dispatch. `deferral_dependent` is a clean verdict that rests on human
deferrals (#2344). It is never replayed from the ledger alone: the deferrals are
read again first.

**The replay is not a shortcut past the evidence gates.** A skipped platform
goes through the same `reviewer_loop_process_platform_output` path as a
dispatch, so it contributes the same peer evidence for the expensive-reviewer
gate (#1649), the same `reviewed_heads[]` entry behind `LOCAL_AI_HEAD_CURRENT`
and Protocol 91 Step 8a Check 0.6 (#1648), and the same `platform_results`
record in the ledger. The reviewed head it reports is the head the recorded
clean verdict names, which is `loop_head_sha` by definition of the skip. The
post-clean settle and the unresolved-thread gates are unaffected and still run.

**An expensive reviewer still owes its #1649 gate before a replay.** The gate
runs *before* the replay decision is acted on, never after and never instead.
A recorded clean vouches for one reviewer's verdict on one commit; it does not
vouch for the gate's **live** inputs — unresolved review threads and baseline
check runs on that same head, which can change after the verdict was recorded.
Skipping the gate to avoid a dispatch that will not happen would also skip the
readiness-withholding deferral the gate exists to produce, so a deferring gate
still yields `RESULT=needs_fixes REASON=expensive_gate_deferred` even when the
ledger says that reviewer is clean on this head. A gate that passes and then
ends in a replay is not a dispatch: it suppresses the
`EXPENSIVE_GATE_RESULT=dispatched` telemetry exactly as the ready-phase
preflight does.

**Telemetry:**

| Key | Meaning |
| --- | --- |
| `STAGE_SKIP_ENABLED=0\|1` | Whether staging skips were possible this run |
| `STAGE_SKIP_DISABLED_REASON=<reason>` | Why not, when disabled: `disabled_by_env`, `compare_mode`, `explicit_platform_selection`, `head_unknown`, `history_unavailable` |
| `STAGE_SKIPPED_PLATFORMS=<platforms>` | Comma-separated platforms replayed instead of dispatched; emitted alongside every `RESULT=` that follows the platform loop, empty when none. Guard exits that never reach the loop (`lock_contention`, `release_pr`, `truncated_run`, `pr_ownership_branch_required`, `pr_ownership_mismatch`, `pr_ownership_unverified`) emit none of these keys. The PR ownership check (`pr_ownership_*`, issue #1444) runs on every run: against `--branch` when given, else against the workflow branch checked out in `--repo-root` (or the working directory); with neither, the run fails closed as `pr_ownership_branch_required`. A branch taken from a checkout is checked in that checkout's origin repository; a named repository or a `--repo-root` origin that disagrees with it fails closed as `pr_ownership_unverified` (`PR_OWNERSHIP_RESULT=repo_conflict`; an unresolvable one is `repo_unresolved`) |

Staging stands down when the caller names platforms with `--platform` (an
explicit selection is an instruction to run those reviewers), in `--compare`
runs, when the ledger for this PR is unreadable, when the loop cannot read its
own head, and when `PR_REVIEW_LOOP_DISABLE_STAGE_SKIP=1` is set.

### Reviewer wait budgets and outcome classes (#1789)

This section is the canonical statement of how long `pr-review-loop.sh` waits
for each reviewer platform, what it reports when a wait runs out, and how
those outcomes combine. The per-platform integration guides describe each
platform's own signals and link back here.

#### Outcome classes

Every platform outcome falls into one of three classes:

| Class | Loop result | Meaning |
| --- | --- | --- |
| **Verdict received** | `clean`, `needs_fixes`, `needs_rerun` | The platform answered for the current revision |
| **No verdict yet** | `waiting_on_reviewer` with `REASON=reviewer-no-verdict-yet` (or Codex GitHub's `codex-github-review-pending` / `codex-github-reaction-without-review`) | The platform's wait budget ran out with no verdict and no failure evidence for the current revision. This is not a failure: no `reviewer-failed` label, no escalation, no fixer |
| **Reviewer failed** | `escalate` | Positive failure evidence: the reviewer errored, its own run concluded with a failure-type value, it returned output the loop cannot read, or it reported a failure the loop cannot classify |

A No verdict yet platform prints `NO_VERDICT_YET=1`,
`WAIT_EXPIRED_DETAIL=<detail>` (for example `check_not_completed`,
`review_not_submitted`, `no_acknowledgement`, `run_not_completed`, or
`stopped_at_budget`), `PENDING_REVIEWER=<platform>`, and
`PENDING_REVIEW_HEAD_SHA=<sha>`, and the loop exits 4.

**Kept skips.** Four expired waits stay non-blocking skips so the run keeps
its existing progression: Devin `no_check_run`, CodeRabbit `no_review`,
CodeRabbit CLI `timeout`, and PR-Agent `no_review`. They keep
`RESULT=skipped` and their reason, add `NO_VERDICT_YET=1` and
`DISPLAY_RESULT=no verdict yet (non-blocking skip: <reason>)`, and never apply
`reviewer-failed`. No other skip is a kept skip.

**Skips that carry failure evidence.** A non-blocking skip whose reason is
`unavailable`, `thread-check-failed`, `forbidden`, `unauthorized`, or one of
the CodeRabbit CLI reasons `no_output`, `invalid_json`, `ambiguous_output`,
`cli_failed` stays `skipped` (it does not stop the run), but it applies
`reviewer-failed`.

**Availability outcomes are unchanged.** `rate_limited`,
`rate_limit_max_retries`, `codex-github-usage-limit`,
`codex-github-account-not-connected`, `bugbot-usage-limit`, and
`quota_exhausted` keep their results, reasons, exit codes, and label
behavior. A platform that reports itself unavailable keeps its existing
handling.

**A reviewer's own failed run is a failure.** A check run on the current head
that completed with `failure`, `timed_out`, `cancelled`, `action_required`,
`startup_failure`, or `stale`, a commit status in `failure` or `error`, or a
dispatched workflow run whose conclusion is not `success` is failure evidence
unless a verdict bound to the current head exists (bound findings give
`needs_fixes`; a bound completion review keeps its verdict). The renamed and
new failure reasons are `bugbot-run-timed-out`,
`claude_code_action_run_failed`, `devin_run_failed`,
`coderabbit_status_failed`, and `pr_agent_run_failed`. A failure-type status
whose description is a rate or review-limit notice keeps the rate-limit
handling.

**A refused polling read is a failure.** When GitHub refuses a polling read
with an authorization or permission error (HTTP 401 or 403, `Bad
credentials`, `Resource not accessible`, `Forbidden`, `Unauthorized`), the
platform ends at once with `RESULT=escalate`,
`REASON=<platform>-read-denied`, and `READ_DENIED_DETAIL=<gh error line>`,
and the loop applies `reviewer-failed`. It is never No verdict yet or a kept
skip. The reasons are `copilot-read-denied` (reviews read),
`greptile-read-denied` (trigger-comment reactions read),
`devin-read-denied` (reviews, check runs, and statuses reads), and
`coderabbit-read-denied` (bound reviews, CodeRabbit status, and activity
comment reads). An HTTP 403 whose text is a rate limit (primary or secondary)
is not a refusal. That error, and any other failed read such as a 5xx or a
network error, keeps polling, and budget expiry stays No verdict yet. Ronda
and Bugbot already escalate `fetch-failed` on any failed check-run read. The
Claude companion reports a refused run read as `unavailable` (exit 3).
PR-Agent and Devin keep the rule that a failed read leaves the last
successful read in force: Devin retains each endpoint's check-run and status
counts, so an observed failure signal or a once-seen check is never forgotten
because a later poll read failed.

#### Built-in wait budgets

| Platform | Built-in default (seconds) |
| --- | --- |
| `bugbot` | 2400 |
| `codex-github` | 1800 |
| `greptile`, `devin`, `coderabbit`, `coderabbit-cli`, `local-ai-reviewer`, `pr-agent`, `claude-code-action`, `copilot`, `haystack`, `ronda` | 1200 |
| `devin` on `spec/*` or `implementation-plan/*` | `PR_REVIEW_LOOP_DOC_MAX_WAIT` (default 180) |

Devin is the only platform that does not review documentation branches, so
it is the only platform whose default is shortened there. Every other
platform, including Bugbot and `local-ai-reviewer`, keeps its own default on
`spec/*` and `implementation-plan/*` branches.

Bugbot's 2400 s budget bounds its whole wait. Its one-shot #1390 re-trigger
fires at `budget - min(600, floor(budget / 2))` seconds, 1800 s for the
default, so a Bugbot run that answers within 25 minutes of the request is
always observed before any re-trigger.

#### Configuring budgets

Each platform's budget is resolved in this order, and the run prints the
result once as
`PLATFORM_WAIT_BUDGETS=<platform>:<seconds>:<source>[:<adjustment>],…`:

1. `--max-wait <seconds>` — a one-run override for every platform (source
   `override`). It must be a whole number of seconds from 1 to 999999;
   anything else is refused with exit 64 before any review request is posted.
   No adjustment ever changes an override.
2. A configured value (source `configured`) under `review.wait_budgets` in
   `.ai-dev-workflow.yaml`:

   ```yaml
   review:
     wait_budgets:
       bugbot: 2700
       local-ai-reviewer: 1500
   ```

   Values are whole seconds from 1 to 999999. An invalid value prints a `WARN`
   and the platform uses its built-in default. A key that is not a supported
   platform name, or a `wait_budgets` value that is not a block mapping, is
   warned about and ignored. `CODEX_GITHUB_MAX_WAIT`, when set, is Codex
   GitHub's configured value and wins over the YAML key. A
   `claude-code-action` value above 3600 (the companion's own maximum) warns
   and falls back to the default.
3. The built-in default above (source `default`).

Adjustments: `documentation_branch` shortens only Devin's built-in default on
documentation branches. `large_diff` lengthens a configured or default budget
below `LARGE_DIFF_MAX_WAIT` (default 2400) to that value when the PR's
changed-files count exceeds `LARGE_DIFF_THRESHOLD` (default 50) on a
non-documentation branch; it never shortens a budget.

The poll interval is `--poll-interval` when given; otherwise
`CODEX_GITHUB_POLL_INTERVAL` (default 60) for `codex-github` only, 30 s on
documentation branches, and 120 s elsewhere, reduced when needed to stay
below the platform's budget.

**Worst-case run time.** Platforms run one after another, so a run's
worst-case wait is the sum of the budgets of the platforms it evaluates, and
the automatic re-wait below can repeat that once for the same revision.
Size an outer caller timeout from that sum.

#### Precedence across platforms

When a run produces outcomes from several platforms, the overall result is
the best-ranked one:

1. Reviewer failed (`escalate`, or any result the loop does not recognize)
2. Findings (`needs_fixes`, `needs_rerun`)
3. No verdict yet (`waiting_on_reviewer`)
4. Clean, or a skip (including the kept skips)

Ties go to the earliest platform in evaluation order, and that platform's
output becomes the run's output. A normal run already stops at the first
outcome ranked 1–3. A `--compare` run evaluates every platform and applies
this order instead of "first blocking platform governs". Loop-level
escalations (cycle caps, `ledger_persist_failed`, thread-audit failures, PR
ownership, the expensive-reviewer deferral cap, the second local pass) are
applied after platform aggregation and keep precedence over every platform
outcome.

#### The `reviewer-failed` label rule

After the platform loop, every run that evaluated reviewers reconciles the
`reviewer-failed` label from that run alone: the label is required when any
platform carries failure evidence (an `escalate` other than `rate_limited`,
or a skip whose reason carries failure evidence) or the aggregate result
itself requires it, and removed otherwise. This includes runs whose
platforms were all replayed from the ledger (#1692), so a later clean run on
the same revision removes the label. `needs_fixes`, `waiting_on_reviewer`,
and the kept skips never apply it. A failed add or remove prints a `WARN` and
does not change the result. Runs that stop before evaluating reviewers (lock
contention, PR ownership refusals, `truncated_run`,
`execution_budget_misconfigured`) leave the label unchanged.

#### Automatic re-wait

On a `waiting_on_reviewer` result whose reason is `reviewer-no-verdict-yet`
or one of the two Codex wait reasons, the loop prints
`NO_VERDICT_REWAIT=<value>`:

| Value | Meaning |
| --- | --- |
| `available` | First waiting result for this `PR_REVIEW_LOOP_RUN_ID` and head, and its summary comment (with the ledger entry) was persisted. The runner may re-run Step 7 once, immediately, with the same run id |
| `used` | This invocation was that re-wait. The runner stops as **Waiting on reviewer** |
| `untracked` | The bound cannot be enforced: `PR_REVIEW_LOOP_RUN_ID` is unset, the head is unknown, the ledger is unreadable, or the summary could not be persisted. The runner stops without re-waiting |

The re-wait never posts a duplicate request. In re-wait mode each platform
adopts the request the earlier invocation recorded for the same run and
head: Bugbot posts nothing and skips its #1390 re-trigger; Greptile polls the
recorded trigger comment (with a `WARN` and a new post only when that
comment is empty or unreadable); PR-Agent treats the recorded request as
pending; CodeRabbit posts no silent-non-trigger re-trigger; Codex GitHub runs
with `--max-retriggers 0`; Claude Code Action polls the recorded workflow run
(`--adopt-run-id` / `--adopt-requested-at`). When nothing was recorded, the
platform logs `INFO: no recorded outstanding request for <platform> on <head>; requesting a review`
and requests normally. A re-wait entry never counts toward `max_cycles` or
`max_total_cycles`. A push between runs makes the next run a fresh run for
the new head, with its own unspent re-wait. Protocol 91 Step 7 defines the
runner rows.

#### Timing and waiting keys

For every dispatched platform `<n>` the run prints:

| Key | Value |
| --- | --- |
| `PLATFORM_<n>_OUTCOME_CLASS` | `verdict_received`, `no_verdict_yet`, `reviewer_failed`, `existing_handling`, `skipped_failure_evidence`, or `skipped` |
| `PLATFORM_<n>_WAIT_BUDGET_SECONDS` / `_WAIT_BUDGET_SOURCE` / `_WAIT_BUDGET_ADJUSTMENT` | The resolved budget, `override`/`configured`/`default`, and `none`/`documentation_branch`/`large_diff` |
| `PLATFORM_<n>_REQUESTED_AT` / `_REQUESTED_AT_SOURCE` | The review request time (`request`) when the platform posted or adopted one, else the wait start (`wait_start`) |
| `PLATFORM_<n>_REQUEST_REF` | The request's comment or workflow run id, when the platform printed one |
| `PLATFORM_<n>_LATENCY_SECONDS` | For a verdict, a failure, or existing handling |
| `PLATFORM_<n>_WAITED_SECONDS` | For No verdict yet |
| `PLATFORM_<n>_ELAPSED_SECONDS` | For a skip |
| `PLATFORM_<n>_VERDICT_REUSED=1` | For a #1692 replay; no budget, request, or seconds key is printed |

Latency is measured to the poll that observed the verdict. The summary
comment carries the same values in a **Reviewer timing** section, and each
ledger `platform_results[]` record carries them as additive keys
(`outcome_class`, `wait_budget_seconds`, `wait_budget_source`,
`wait_budget_adjustment`, `requested_at`, `requested_at_source`,
`request_ref`, `elapsed_seconds`, `elapsed_kind`, `reused`); the ledger schema
string is unchanged.

A waiting result with a No verdict yet reason also prints
`PENDING_REVIEWER`, `PENDING_REVIEW_HEAD_SHA`,
`PENDING_REVIEW_REQUESTED_AT` and `PENDING_REVIEW_WAITED_SECONDS` (when
recorded), and `NO_FAILURE_DETECTED`. `NO_FAILURE_DETECTED=1` means no
platform in this run carried failure evidence. `NO_FAILURE_DETECTED=0` means
at least one did (for example a CodeRabbit CLI `no_output` skip evaluated
before the waiting platform); the run then applies `reviewer-failed` and
prints `FAILED_PEER_PLATFORMS=<comma-separated platforms>` when it can name
them. The summary result line says "no reviewer failure was detected" only
when `NO_FAILURE_DETECTED=1`; otherwise it names each failed peer and its
reason and says `reviewer-failed` was applied.

#### Current-revision binding

A verdict, finding, or completion signal counts for the loop head `H` only
through one of these bindings; anything else is ignored, so the platform
keeps polling and ends in No verdict yet (or its kept skip), never in a
verdict for another revision:

| Evidence kind | Bound to `H` by |
| --- | --- |
| Check runs and commit statuses | being read from `commits/H/check-runs` or `commits/H/statuses` |
| Workflow runs the loop dispatches (Claude Code Action) | the run id returned by this invocation's dispatch, or the run id recorded for `H` by an earlier invocation |
| Pull request reviews | `commit_id == H` |
| Pull request review comments | `original_commit_id == H` (GitHub moves `commit_id` to the newest head while the commented line is unchanged) |
| Issue comments and reactions | being the answer to a request recorded for `H` (posted by this invocation after it read `H`, or recorded for `H` in the ledger); PR-Agent's summary comment by its own head-marker and run-binding rules |

A timestamp compared with the head commit's committer time never binds
evidence to `H`. Platform state notices (paused, disabled, usage-limit, and
rate-limit comments) are availability reports, not verdicts, and keep their
existing reads. Unresolved review threads are not a verdict for any revision:
an older revision's unresolved thread still blocks a clean aggregate through
the thread audit. Each integration guide describes its platform's binding.

### Pre-flight: check for existing unresolved review findings

Before running any scripts, inspect the PR's current review state:

```bash
gh pr view <number> --json reviews
gh api repos/{owner}/{repo}/pulls/<number>/comments
```

#### Blocking classification (Devin)

Devin always uses `COMMENTED` as its review state regardless of finding severity — it never uses `CHANGES_REQUESTED`, even for bugs. A Devin `COMMENTED` review must be treated as **blocking** (same as `CHANGES_REQUESTED`) when **either** of the following is true:

- The review body starts with `**Devin Review**` (Devin's standard summary format), OR
- The review is accompanied by unresolved inline PR review comments from `devin-ai-integration[bot]` (the `COMMENTED` review is the umbrella review object for those inline findings)

Only treat a `COMMENTED` Devin review as non-blocking when **both** of the following hold:

- The body does NOT start with `**Devin Review**`, AND
- There are NO unresolved inline PR review comments from Devin on the current HEAD

This behavior is implemented in `pr-review-loop.sh` (`run_devin_review`): the existing-reviews filter now includes all `COMMENTED` and `CHANGES_REQUESTED` reviews from Devin, and the blocking classification loop skips a `COMMENTED` review only when neither the body prefix matches nor any blocking inline comments exist.

#### What counts as an unresolved finding

A **blocking** inline comment or review from a configured platform (see
`.ai-dev-workflow.yaml` under `review.on_draft.github` and
`review.on_ready.github`) counts as **unresolved** when:

1. It applies to **any commit in this PR's history** (not only commits after the current `HEAD`). After merging the base branch (e.g. `develop`) into the PR branch, older bot comments are still open unless the **substantive issue** they describe is fixed in the codebase. A merge commit does not dismiss them.
2. There is no later resolved confirmation **for that same finding** (match by `(platform, path, body_snippet)` or Devin's inline comment id in the body, not by "most recent comment on the PR"). A resolved comment from Devin about _one_ issue does not resolve a different blocking finding. Devin's resolved comments start with `✅` and must be excluded from blocking counts.

#### Merge / rebase trap

Do not assume the latest bot comment is the only active issue. A fixer may address a doc-only or secondary item while leaving an earlier code bug untouched. After each fixer push, verify the change fixes the **substantive problem** described in each open finding (e.g. the referenced file and behavior), not only a stale reference or a single resolved thread.

#### Verification: Re-read to confirm each fix

**Critical:** When a fixer agent addresses a review finding and commits changes:

1. **Before marking a finding resolved**: The fixer agent must re-read the specific file and line referenced in the finding to confirm the fix is actually present in the current code.
2. **Do not rely on memory alone**: Just because the agent planned or implemented a fix does not mean it is present. Dismissing findings as "already handled" without verification can mask unaddressed issues.
3. **Per-finding re-read**: For each blocking finding, explicitly read the file/line after changes are committed, then confirm in the PR comment that the verification was performed. Example: _"Confirmed: re-read `/src/foo.ts:42` and verified the fix is present."_
4. **Document verification in fix comments**: In the "Automated Fix" commit comment posted to the PR, state which findings were verified as resolved vs. which remain open.

This prevents premature dismissal of findings and ensures the PR feedback tracking ledger accurately reflects substantive code changes.

#### Commit SHA verification (mandatory before marking resolved)

Before citing any commit SHA in a fix comment or marking a finding resolved in the PR feedback ledger, the agent **must** verify the commit actually exists in the repository:

```bash
git log --oneline | grep "^<short_sha>"
# or equivalently:
git rev-parse --verify <short_sha> 2>/dev/null && echo "exists" || echo "not found"
```

If the SHA is **not found**, the agent must **not** record it as the resolved commit and must **not** claim the finding is resolved. Instead:

1. Run `git status` to check for uncommitted changes.
2. If changes are present but not committed, commit them:
   ```bash
   git add <changed-files>
   git commit -m "<commit message>"
   REAL_SHA=$(git log --oneline -1 | awk '{print $1}')
   ```
3. Use the real SHA returned by `git log` — never a remembered or planned SHA.

**Rationale**: An agent may edit files and internally track a planned commit SHA without ever running `git commit`. Citing a SHA that does not exist in `git log` produces a false audit trail, misleads human reviewers, and can result in the PR being labeled `ready-for-human-review` with uncommitted fixes that will be silently lost on branch cleanup.

**Escalation**: If `git commit` fails (e.g., pre-commit hook rejection or empty diff), investigate and resolve the failure before marking any finding resolved. Do not fabricate a SHA or skip the commit step.

#### Stale review after a waiting stop

Also handle the case where a platform posted blocking findings after a previous run stopped as Waiting on reviewer (No verdict yet) and the agent moved on: if those findings are still unresolved per the rules above, address them before re-running the scripts. Apply the **Inline fix rule below first** when all findings are mechanical (single file, fully described, ≤ 5 lines); fall back to dispatching a fixer sub-agent only when the inline rule does not apply. In either case, wait for the push to land before running the scripts again — do not re-trigger the reviewer loop against stale findings.

### Inline fix rule (attempt before sub-agent dispatch)

Before dispatching a fixer sub-agent, check whether ALL blocking findings are **mechanical** — meeting every one of these criteria:

1. **Single file across the batch**: all blocking findings reference the **same single file** (one file total across the batch — not one file per finding). If two findings name two different files, the inline path does not apply; dispatch a sub-agent.
2. **Fully described**: each finding's body completely and unambiguously specifies the change (e.g., "replace `grep '^\s*'` with `grep '^[[:space:]]*'`", "add `--limit 100` to the `gh issue list` call", "remove the `states:OPEN` argument").
3. **Small scope**: the total estimated change across all blocking findings is ≤ 5 lines.

**When ALL criteria are met — apply the fixes directly** in the current session using Edit/Bash tools:

1. If `BATCH_CONTEXT=true`, complete the Protocol 91 pre-mutation isolation
   self-check before any inline edit, branch-changing command, commit, push, PR
   mutation, or tracker mutation: the full Protocol 90 isolation assignment
   must be present (`BATCH_CONTEXT=true`, resolved absolute worktree path,
   expected branch, artifact repo root, approved base branch, mutation
   classification, and `isolation: "worktree"`), `pwd -P` must equal the
   assigned worktree path or begin with that path followed by `/`, and
   `git rev-parse --abbrev-ref HEAD` must match the expected branch. Stop before
   mutation if the check fails.
2. Apply every blocking finding in one pass. For substantial fixer work, create
   coherent local checkpoint commits after completed logical sub-parts so
   partial progress survives runner interruption.
3. Push once after all addressable fixes for the current reviewer-loop cycle
   are complete. Do not push after each individual fix or checkpoint commit.
   Use descriptive commit messages for the final local commit sequence.
   _(Push before resolving threads — if push fails, threads must not be falsely
   marked resolved.)_

   Push with an explicit self-refspec. A bare `git push` depends on local
   `push.default` and on an upstream that may point at the integration branch,
   so it can either silently no-op or write the fix onto that branch
   (issue #1593):

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail
   FIX_BRANCH=$(git rev-parse --abbrev-ref HEAD)
   # The checkout must be on the PR's own head branch. A self-refspec push is
   # safe in the sense that it cannot hit the integration branch, but from an
   # unrelated checkout it would publish that branch and only be caught by the
   # SHA mismatch afterwards — after the push (issue #1593).
   PR_HEAD_BRANCH="$(gh pr view <pr_number> --json headRefName --jq '.headRefName')" || PR_HEAD_BRANCH=""
   if [ "$FIX_BRANCH" != "$PR_HEAD_BRANCH" ]; then
     echo "STOP: guardrail 'push_verification_failed' halted this run."
     echo "Item: PR <pr_number>."
     echo "Cause: this checkout is on ${FIX_BRANCH}, but the PR's head branch is ${PR_HEAD_BRANCH:-<unreadable>}."
     echo "Human action: switch to the PR's head branch (or fix the PR read) and re-run this step."
     exit 1
   fi
   # Handle a failed push explicitly: under `set -e` a bare failure would abort
   # before the verification below, so the contractual stop would never print.
   if ! git push origin "${FIX_BRANCH}:${FIX_BRANCH}"; then
     echo "STOP: guardrail 'push_verification_failed' halted this run."
     echo "Item: PR <pr_number> on branch ${FIX_BRANCH}."
     echo "Cause: git push failed. A refusal is multi-line and can be truncated to nothing."
     echo "Human action: read the full push output, fix the upstream or permissions, and re-run this step."
     exit 1
   fi
   ```
4. **Mandatory post-push SHA verification** — immediately after the push, verify the commit has landed on the remote:

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail
   LOCAL_SHA=$(git rev-parse HEAD)
   REMOTE_SHA="$(gh pr view <pr_number> --json headRefOid --jq '.headRefOid')" || REMOTE_SHA=""
   if [ "$LOCAL_SHA" != "$REMOTE_SHA" ]; then
     echo "Push verification failed: local HEAD $LOCAL_SHA != remote HEAD $REMOTE_SHA — retrying push"
     # Explicit refspec: a bare `git push` here depends on local push.default and
     # on an upstream that may point at the integration branch (issue #1593).
     # Handle its failure too: under `set -e` a bare failure would abort before
     # the check below, so the contractual stop would never print.
     RETRY_BRANCH=$(git rev-parse --abbrev-ref HEAD)
     # Re-check the checkout here too: the retry runs after something already
     # went wrong, which is exactly when the checkout may have moved.
     RETRY_PR_HEAD="$(gh pr view <pr_number> --json headRefName --jq '.headRefName')" || RETRY_PR_HEAD=""
     if [ "$RETRY_BRANCH" != "$RETRY_PR_HEAD" ]; then
       echo "STOP: guardrail 'push_verification_failed' halted this run."
       echo "Item: PR <pr_number>."
       echo "Cause: the retry would push ${RETRY_BRANCH}, but the PR's head branch is ${RETRY_PR_HEAD:-<unreadable>}."
       echo "Human action: switch to the PR's head branch (or fix the PR read) and re-run this step."
       exit 1
     fi
     if ! git push origin "${RETRY_BRANCH}:${RETRY_BRANCH}"; then
       echo "STOP: guardrail 'push_verification_failed' halted this run."
       echo "Item: PR <pr_number> on branch ${RETRY_BRANCH}."
       echo "Cause: git push failed on the retry. A refusal is multi-line and can be truncated to nothing."
       echo "Human action: read the full push output, fix the upstream or permissions, and re-run this step."
       exit 1
     fi
     REMOTE_SHA="$(gh pr view <pr_number> --json headRefOid --jq '.headRefOid')" || REMOTE_SHA=""
     if [ "$LOCAL_SHA" != "$REMOTE_SHA" ]; then
       echo "STOP: guardrail 'push_verification_failed' halted this run."
       echo "Item: PR <pr_number> on branch $(git rev-parse --abbrev-ref HEAD)."
       echo "Cause: push retry also failed (local $LOCAL_SHA != remote $REMOTE_SHA) — not marking fix complete."
       echo "Human action: check the branch upstream and push permissions, push the branch"
       echo "  with an explicit self-refspec, and confirm the PR head matches before resuming the loop."
       # Do not resolve threads or declare the fix pass complete. Report BLOCKED to the human.
       exit 1
     fi
   fi
   echo "Push verified: remote HEAD matches local HEAD ($LOCAL_SHA)"
   ```

   If verification fails after one retry, report a BLOCKED state, do not resolve any threads, and do not apply any readiness labels. This is a hard stop — do not proceed past this point until the push is confirmed.

   - On an implementation PR, once the push is verified, add this runner's Model Used entry with `model-used-section.py add` (see [`model-used-section.md`](../model-used-section.md) and Protocol 91 Step 3, "Model Used entry after pushing to an open implementation PR"). A non-zero exit is reported, never a reason to stop.

5. Reply to each finding's review thread with the fix description and commit SHA.
6. Resolve each addressed thread via the GraphQL `resolveReviewThread` mutation.
7. **Increment `cycle`** (the same counter used in the sub-agent loop). Inline fix retries are bounded by `max_cycles` exactly like sub-agent retries — the inline path is a faster lane, not an unbounded one.
8. Re-run the reviewer loop script from the top. If it returns `clean`, proceed normally. If the loop still reports unresolved blocking findings **and** `cycle >= max_cycles`, escalate to human (the just-pushed fix is always given a chance to be verified before escalating).

**Do not dispatch a sub-agent for mechanical findings.** Sub-agent startup overhead (context loading, planning) typically costs 10–20 minutes for changes that take 30 seconds to apply directly.

**When ANY criterion fails** — fall through to the sub-agent dispatch path. The inline path is a fast lane, not a mandatory gate. When in doubt about whether a finding is fully described or single-file, dispatch the sub-agent.

### Worktree discipline for fixer agents (`BATCH_CONTEXT=true`)

When this protocol runs inside a worktree (the item was dispatched as part of an explicit-list batch, `BATCH_CONTEXT=true`), all fixer agents dispatched during the reviewer loop **must** stay inside the worktree. The same rules from Protocol 91 Step 3 "Critical: Worktree Git Discipline" apply here:

- **Before any git state-changing command** (`git switch`, `git checkout`, `git commit`, `git push`, `git reset`, `git restore`): confirm the working directory is inside the worktree path, not the main repo root. Run `pwd -P` and confirm it equals `<worktree-path>` or begins with `<worktree-path>/`.
- **Never run `git checkout develop` or any base-branch switch** from inside the worktree — the base branch is already checked out in the main working tree and cannot be checked out in the worktree simultaneously.
- When delegating a fixer subagent, pass the full Protocol 90 isolation assignment in the handoff: `BATCH_CONTEXT=true`, resolved absolute worktree path, expected branch, artifact repo root, approved base branch, mutation classification, and `isolation: "worktree"`. Instruct the fixer to validate all `Write`/`Edit` tool call paths start with `<worktree-path>/`.

Violations leave the main repo on a feature branch, breaking all subsequent agents and the human operator. The Portfolio Orchestrator's Step 5.2 check catches leaks after the fact, but prevention here avoids the need for correction.

### Fixer agent batching rule (mandatory)

Reviewer bots (e.g. Devin) start a new review cycle within 5–8 minutes of each push. Pushing after each individual fix means the reviewer starts re-reviewing stale state before all fixes are done, creating a "one cycle behind" pattern that can spin for 12+ review cycles on a single PR.

**Required sequence for every fixer dispatch:**

1. **Read ALL blocking findings first** — before editing any file, collect the complete list of open blocking findings from the current review cycle. Do not start fixing until you have the full picture.
2. **Apply ALL addressable fixes** — implement every fix you can address in this dispatch, across all files and findings.
3. **Use local checkpoint commits when useful** — for substantial fixer work,
   create coherent local checkpoint commits after completed logical sub-parts so
   partial progress survives runner interruption.
4. **Push once after all addressable fixes** — push only after all addressable
   fixes for the current reviewer-loop cycle are complete. Do not push after
   each individual fix or checkpoint commit. Push with an explicit self-refspec
   for the same reason as the inline path above (issue #1593):

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail
   FIX_BRANCH=$(git rev-parse --abbrev-ref HEAD)
   # The checkout must be on the PR's own head branch. A self-refspec push is
   # safe in the sense that it cannot hit the integration branch, but from an
   # unrelated checkout it would publish that branch and only be caught by the
   # SHA mismatch afterwards — after the push (issue #1593).
   PR_HEAD_BRANCH="$(gh pr view <pr_number> --json headRefName --jq '.headRefName')" || PR_HEAD_BRANCH=""
   if [ "$FIX_BRANCH" != "$PR_HEAD_BRANCH" ]; then
     echo "STOP: guardrail 'push_verification_failed' halted this run."
     echo "Item: PR <pr_number>."
     echo "Cause: this checkout is on ${FIX_BRANCH}, but the PR's head branch is ${PR_HEAD_BRANCH:-<unreadable>}."
     echo "Human action: switch to the PR's head branch (or fix the PR read) and re-run this step."
     exit 1
   fi
   # Handle a failed push explicitly: under `set -e` a bare failure would abort
   # before the verification below, so the contractual stop would never print.
   if ! git push origin "${FIX_BRANCH}:${FIX_BRANCH}"; then
     echo "STOP: guardrail 'push_verification_failed' halted this run."
     echo "Item: PR <pr_number> on branch ${FIX_BRANCH}."
     echo "Cause: git push failed. A refusal is multi-line and can be truncated to nothing."
     echo "Human action: read the full push output, fix the upstream or permissions, and re-run this step."
     exit 1
   fi
   ```
5. **Mandatory post-push SHA verification** — immediately after the push, verify the commit has landed on the remote before replying to review threads or declaring the fix pass complete:

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail
   LOCAL_SHA=$(git rev-parse HEAD)
   REMOTE_SHA="$(gh pr view <pr_number> --json headRefOid --jq '.headRefOid')" || REMOTE_SHA=""
   if [ "$LOCAL_SHA" != "$REMOTE_SHA" ]; then
     echo "Push verification failed: local HEAD $LOCAL_SHA != remote HEAD $REMOTE_SHA — retrying push"
     # Explicit refspec: a bare `git push` here depends on local push.default and
     # on an upstream that may point at the integration branch (issue #1593).
     # Handle its failure too: under `set -e` a bare failure would abort before
     # the check below, so the contractual stop would never print.
     RETRY_BRANCH=$(git rev-parse --abbrev-ref HEAD)
     # Re-check the checkout here too: the retry runs after something already
     # went wrong, which is exactly when the checkout may have moved.
     RETRY_PR_HEAD="$(gh pr view <pr_number> --json headRefName --jq '.headRefName')" || RETRY_PR_HEAD=""
     if [ "$RETRY_BRANCH" != "$RETRY_PR_HEAD" ]; then
       echo "STOP: guardrail 'push_verification_failed' halted this run."
       echo "Item: PR <pr_number>."
       echo "Cause: the retry would push ${RETRY_BRANCH}, but the PR's head branch is ${RETRY_PR_HEAD:-<unreadable>}."
       echo "Human action: switch to the PR's head branch (or fix the PR read) and re-run this step."
       exit 1
     fi
     if ! git push origin "${RETRY_BRANCH}:${RETRY_BRANCH}"; then
       echo "STOP: guardrail 'push_verification_failed' halted this run."
       echo "Item: PR <pr_number> on branch ${RETRY_BRANCH}."
       echo "Cause: git push failed on the retry. A refusal is multi-line and can be truncated to nothing."
       echo "Human action: read the full push output, fix the upstream or permissions, and re-run this step."
       exit 1
     fi
     REMOTE_SHA="$(gh pr view <pr_number> --json headRefOid --jq '.headRefOid')" || REMOTE_SHA=""
     if [ "$LOCAL_SHA" != "$REMOTE_SHA" ]; then
       echo "STOP: guardrail 'push_verification_failed' halted this run."
       echo "Item: PR <pr_number> on branch $(git rev-parse --abbrev-ref HEAD)."
       echo "Cause: push retry also failed (local $LOCAL_SHA != remote $REMOTE_SHA) — not marking fix complete."
       echo "Human action: check the branch upstream and push permissions, push the branch"
       echo "  with an explicit self-refspec, and confirm the PR head matches before resuming the loop."
       # Do not resolve threads or declare the fix pass complete. Report BLOCKED to the human.
       exit 1
     fi
   fi
   echo "Push verified: remote HEAD matches local HEAD ($LOCAL_SHA)"
   ```

   If verification fails after one retry, report a BLOCKED state, do not resolve any threads, and do not apply any readiness labels. This is a hard stop — do not proceed past this point until the push is confirmed.

6. **Record your model** — on an implementation PR, once the push is verified, add your own Model Used entry with `model-used-section.py add --pr <pr_number> --expected-branch <branch>` (stage `Review fix`), choosing the values per [`model-used-section.md`](../model-used-section.md). A non-zero exit is reported, never a reason to stop.

Findings that cannot be addressed in this dispatch (e.g. require a human decision, are out of scope, or are genuinely contradictory) should be noted. Do not withhold the push for unresolvable findings — push all the fixes you can, then document what remains.

**When delegating to a fixer subagent**, include this rule explicitly in the subagent instruction so it knows not to push incrementally.

### Attempt-context injection rule

This rule mirrors the Attempt-context injection rule in Protocol 91 Step 7. It governs
what the orchestrator prepends to the fixer agent's prompt on each dispatch when running
the standalone reviewer loop path.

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

### Shell script fix verification (fixer agents)

When findings target `*.sh` workflow scripts (especially under `scripts/development-workflow/`), the fixer must **verify locally before pushing**:

1. Run `bash -n <path>` on every edited script for syntax errors.
2. Run at least one **narrow behavioral check** appropriate to the change — for example exercising the edited code path with a small controlled input, running the script’s `--help`, or running the smallest documented smoke command for that script.

If verification fails, iterate without pushing. When a prior attempt introduced regressions (e.g., misunderstood `IFS`, `read`, or `git worktree list --porcelain` ordering), prefer the **orchestrating agent** applying the fix inline with full conversation context rather than re-dispatching a blind fixer on the same subtle finding.

### Cross-file expansion: defer out-of-scope suggestions to a new issue

Automated reviewers (CodeRabbit, PR-Agent, Devin) can expand their review beyond the
files intentionally changed in the PR. This "scope inflation" causes agents to make
additional edits that increase PR diff size, add review burden, and risk unintended
side-effects.

**Definition of out-of-scope**: A reviewer finding targets a file that is **not** in the
PR's intentional diff scope — i.e., it was not modified by the PR and its content is not
required to validate or use the change being reviewed.

**Mandatory handling when out-of-scope findings appear:**

1. **Do not address the finding inline.** Do not edit the file, do not commit changes to
   it, and do not resolve the thread by making substantive edits to unintended files.

2. **Reply to the review thread** acknowledging the finding and noting it will be tracked
   in a separate issue:

   > "This finding is outside the intended scope of this PR (file `<path>` was not
   > intentionally modified). Deferring to a separate backlog item to avoid scope
   > inflation. This thread is closed without changes to this PR."

3. **Resolve the thread** via the GraphQL `resolveReviewThread` mutation (same as any
   other addressed thread) so it does not block the PR readiness gate.

4. **Create a new backlog issue** (or add to an existing open issue if one already covers
   the same concern) describing the suggested improvement. Title it descriptively and
   include a link to the review comment for traceability. Use the issue tracker configured
   in `.ai-dev-workflow.yaml`.

5. **Do not label the PR `needs-fixes`** solely on the basis of out-of-scope findings.
   Out-of-scope findings that are replied to and thread-resolved do not block
   `ready-for-human-review`.

**Important caveat — cross-cutting consistency fixes**: If a reviewer finding targets a
file outside the diff but the finding is a _consistency issue_ introduced by this PR (for
example, the PR adds a new signal value to a script but a protocol doc that references
that script still shows the old value), treat it as **in-scope**. The test is whether
_this PR's changes_ created the inconsistency, not whether the file was originally in the
diff. When in doubt, fix the consistency issue inline rather than deferring it.

### CodeRabbit silence patterns

`pr-review-loop.sh` handles two situations where CodeRabbit produces no review after a push
and would otherwise stall the loop indefinitely. Both are automatic — agents running the
script do not need to intervene. This section documents what each pattern looks like and
what to check when diagnosing a stalled loop.

#### Pattern 1: "Reviews paused"

**What happens**: CodeRabbit auto-pauses reviews after many commits on a PR. When paused,
CodeRabbit posts a "Reviews paused" issue comment on the PR and does not post a new review.
The push appears to complete normally but no review follows.

In this section `max_wait` is CodeRabbit's own wait budget (1200 s by default;
see "Reviewer wait budgets and outcome classes" above).

**Script behavior**: After half the max-wait window has elapsed with no activity
(`elapsed >= max_wait / 2`), `pr-review-loop.sh` checks for a "Reviews paused" issue
comment from `coderabbitai[bot]` posted after the current HEAD's `since_iso` timestamp. If
found, the script posts `@coderabbitai review` to resume, sets the `coderabbit_retrigger_attempted`
flag (so the auto-resume is only attempted once per HEAD cycle), and resets the elapsed
timer to give the resumed review a full polling window.

**Trigger condition**: Only attempted once per HEAD cycle (`coderabbit_retrigger_attempted`
flag). If CodeRabbit remains unresponsive after the retrigger and the max-wait window
elapses, the result is No verdict yet: `waiting_on_reviewer` /
`reviewer-no-verdict-yet` (detail `review_not_submitted`) when CodeRabbit showed
activity, or the kept `skipped` / `no_review` skip when it showed none. Neither
escalates or applies `reviewer-failed` (#1789).

#### Pattern 2: Silent non-trigger

**What happens**: CodeRabbit simply does not auto-trigger after a push — no review appears,
no "Reviews paused" comment, and no rate-limit comment. CodeRabbit stays silent with no
visible signal.

**Script behavior**: After `CODERABBIT_NO_TRIGGER_TIMEOUT` seconds of silence with no
activity, no "Reviews paused" comment, and no rate-limit comment, `pr-review-loop.sh` posts
`@coderabbitai review` to force a fresh review. The `coderabbit_no_trigger_retriggers`
counter is incremented; `CODERABBIT_RATE_LIMIT_MAX_RETRIES` is the combined cap for total
retrigger attempts across both this mechanism and the rate-limit retry path. The elapsed
timer resets after posting so the triggered review has a full polling window. In the
automatic re-wait (#1789), a request recorded by the earlier invocation is still
outstanding, so this re-trigger is not posted.

**Default timeout (issue #1433)**: reduced from a fixed 600 s to a computed default via
`coderabbit_no_trigger_timeout_default` in `pr-review-loop.sh`, following this effective-timeout
rule based on CodeRabbit's resolved wait budget (`max_wait`):

| CodeRabbit wait budget | Effective `CODERABBIT_NO_TRIGGER_TIMEOUT` default                                                                             |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| >= 360 s (e.g. the 1200 s built-in default, or the 2400 s large-diff budget) | 180 s — the hardcoded default; the half-`max_wait` cap does not bind.                                    |
| 60 s – 359 s            | `floor(max_wait / 2)` — the cap binds and is always less than `max_wait`, guaranteeing room for a subsequent poll cycle before the budget ends. |
| < 60 s (only from an explicit `--max-wait` or `review.wait_budgets.coderabbit` value) | `max(30 s, floor(max_wait / 2))` — a 30 s floor takes precedence over the halved cap; for `max_wait` at or below ~30 s this can leave little or no room before the budget ends, so this is a defensive edge case rather than a realistic operating point. CodeRabbit keeps its 1200 s default on documentation branches. |

An explicit `CODERABBIT_NO_TRIGGER_TIMEOUT` env var override is honored as-is (uncapped);
`coderabbit_resolve_no_trigger_timeout` validates it and falls back to the computed default
(with a `WARN` message) only when the override is not a positive integer.

**Trigger condition**: Allowed up to `CODERABBIT_RATE_LIMIT_MAX_RETRIES` times total. If
the cap is reached and CodeRabbit still has not responded by the end of its budget, the
result is No verdict yet (the kept `no_review` skip when CodeRabbit showed no activity),
not an escalation. The rate-limit path's own `rate_limit_max_retries` outcome is unchanged.

#### Diagnosing a stalled loop (manual polling)

When an agent is polling manually — or when `pr-review-loop.sh` has been running for more
than the effective `CODERABBIT_NO_TRIGGER_TIMEOUT` window with no CodeRabbit activity (180 s
with CodeRabbit's default 1200 s budget; see the effective-timeout table above for
other budgets) — check these markers before concluding anything:

1. **Check for a "Reviews paused" comment**: run:

   ```bash
   gh api repos/{owner}/{repo}/issues/{pr_number}/comments \
     --jq '[.[] | select(.user.login == "coderabbitai[bot]") | .body] | last'
   ```

   Look for "Reviews paused" text. If present, Pattern 1 applies.

2. **Check whether the script has already posted `@coderabbitai review`**: look for an
   issue comment with body `@coderabbitai review` posted by the workflow bot after the
   current HEAD push. If the script already posted the retrigger, wait for the full
   `max_wait` window before concluding CodeRabbit is unresponsive.

3. **If neither marker is present and the effective `CODERABBIT_NO_TRIGGER_TIMEOUT` window has
   elapsed with no activity** (see the effective-timeout table above), Pattern 2 (silent
   non-trigger) is likely. The script will post the retrigger automatically once that window
   elapses.

#### When to escalate vs. wait

A CodeRabbit wait that runs out with no review is **No verdict yet**, not a failure
(#1789). Do **not** escalate while the script is still within its wait window or while an
auto-retrigger was just posted, and do not escalate on a No verdict yet result:

- When the script reports `waiting_on_reviewer` / `reviewer-no-verdict-yet` with
  `NO_VERDICT_REWAIT=available`, the runner re-runs Step 7 once on the same revision
  (Protocol 91 Step 7); the re-run adopts the recorded request and posts no new one.
- When it reports `NO_VERDICT_REWAIT=used` or `untracked`, stop as **Waiting on
  reviewer** and name CodeRabbit, the revision, the request time, and the waited seconds.
  The human action is to re-run the loop later on the same revision, or to investigate
  CodeRabbit if it still has not answered.
- Escalate only on failure evidence: a CodeRabbit `failure` or `error` status on the
  current head (`coderabbit_status_failed`), the skip banner, or another `escalate`
  result the script reports.

If you are polling manually, apply the same rule: a quiet CodeRabbit after the retrigger and
a full budget is a waiting stop, not an escalation.

### CodeRabbit summary comment update-in-place pattern

CodeRabbit edits its single summary/walkthrough issue comment in-place after each review
cycle — it does **not** post a new comment per cycle. This has a critical implication for
agents trying to infer whether CodeRabbit has reviewed the current HEAD:

- The comment's **timestamp** reflects when it was **first created**, not when the most
  recent review cycle completed. A "stale-looking" timestamp does not mean CodeRabbit has
  not yet reviewed the latest push.
- An agent reading the PR timeline may observe a comment that appears old and incorrectly
  conclude that CodeRabbit has not yet reviewed the current HEAD commit.

> **Note**: Do **not** use the CodeRabbit summary comment's age or timestamp to infer
> whether a review of the current HEAD has completed. The timestamp is unreliable for
> this purpose.

The authoritative signals for review completion are:

1. **GraphQL thread audit** (`isResolved` state per `check_unresolved_threads` / Step 8c):
   the canonical cleanness check — if all CodeRabbit review threads report `isResolved: true`,
   the review is clean for the current HEAD.
2. **CodeRabbit SUCCESS commit status**: the machine-readable equivalent checked by
   `pr-review-loop.sh` as part of its polling loop. A `SUCCESS` status on the current HEAD
   SHA confirms CodeRabbit has reviewed that exact commit.

When verifying CodeRabbit review completion manually, always check one of these two signals
rather than inferring from comment age.

---

### Run the loops

Execute **Step 7a: Internal Review Gate**, **Step 7: Automated Reviewer Loop**, **Step 8: CI Loop**, **Step 8a: Label Readiness Checklist**, **Step 8b: Update Tracker Status**, and **Step 8c: Post-Label Independent Verification** exactly as defined in `91-orchestrate-work-protocol.md` (scripts, result interpretation, sequential platform policy, fixer mapping, parameters, and labels). Do not duplicate that logic here — follow 91.

For each PR: run Step 7a first. Step 7a runs **all** configured runner
reviewers sequentially (per the `review.on_draft.runner` list in
`.ai-dev-workflow.yaml`, with `.ai-dev-workflow.local.yaml` local overrides
taking precedence). All runner reviewers must APPROVE before proceeding. Then
run Protocol 91's **ready-transition preflight**, which records and validates the
draft GitHub reviewer gate (`pr-review-loop.sh --draft-github-only`) for
`review.on_draft.github`. With `review.on_ready.github` configured, only the full
loop converts the PR to ready after fresh draft-gate evidence; do not run
`gh pr ready` manually after Step 7a. Run Step 7 to completion, then Step 7b
(regression label, implementation PRs only), then Step 8. Dispatch fixers and re-run as specified
in 91 until the PR is clean and ready for human review or escalated. After Step
8 returns `green`, run Step 8a (label readiness checklist — this is a **hard
gate** that verifies non-draft status, `ready-for-regression` label on
implementation PRs, documentation-stage alignment on `spec/*` and
`implementation-plan/*` PRs, and applies `ready-for-human-review`). Standalone
reviewer-loop users preparing spec or plan PRs must route through Protocol 91
Step 8a and must not apply readiness directly after reviewer/CI success. Once
Step 8a passes, run Step 8b to update tracker status, then run Step 8c
(post-label independent verification — this is a **hard gate** that
independently verifies actual PR state via `gh pr view` before reporting ready).
Only after Step 8c passes should the PR be reported as ready for human review.

### Long spec/plan review-cycle guidance

When a spec or implementation-plan PR enters repeated reviewer cycles, inspect
the creator-stage `Document Quality Gate` log before deciding whether to keep
looping, fix the document, or escalate. The log is diagnostic evidence, not a
waiver for reviewer findings.

Check all of the following before continuing a long document-review loop:

- The PR description contains a `Document Quality Gate` section.
- The log references the current spec or plan content, not an earlier revision.
- `Not applicable` entries include concrete rationales.
- Reviewer-loop summary comments and advisory dispositions are current for the
  latest head SHA.
- Remaining reviewer findings are either directly addressed, recorded with a
  defensible disposition, or escalated when they require a human decision.

A missing, stale, or contradictory quality-gate log should be fixed before
another automated review cycle unless the next action is an explicit human
escalation.

**Matrix coherence re-audit (same-matrix re-run rule)**: this rule applies to
reviewer-loop cycles on `spec/*` and `implementation-plan/*` PRs only.
Implementation PRs (`feature/*`, `refactor/*`, `fix/*`, `hotfix/*`) are out of
scope even when their findings concern a referenced spec or plan; their
existing Pass 1 spec-compliance check is unchanged. On an in-scope PR, when
**two consecutive cycles' blocking findings implicate the same stateful
contract**
(decision matrix, state table, lifecycle, precedence rules, or similarly
stateful construct) of the spec, the plan, or — for Refactor items — the work
item brief under review, the loop runner must re-run the full six-check
coherence audit (defined in Protocol 01's Document Quality Gate section,
"Matrix coherence preflight") on that matrix before the next fix push, and
record the audit result in the fix commit comment (`Matrix coherence
re-audit:` line in the "Fix commit comment" template — Protocol 91).

- **Matrix identity**: a matrix is identified by its normative location — the
  section heading, table, or step anchor in the reviewed document (for a
  Refactor brief, the brief's own section/table anchor, tracked with the same
  counter and reset semantics as a spec or plan matrix).
- **Implication**: a blocking finding implicates a matrix when it concerns
  that matrix's stateful contract — its rows, states, outcomes,
  evidence-currency rules, or precedence — including associated normative
  prose, regardless of whether the fix lands in the matrix itself or in
  surrounding text.
- **Counter semantics**: the consecutive-cycle count for a given matrix
  increments for each cycle whose blocking findings implicate that matrix,
  resets to zero when a cycle's blocking findings do not implicate it, and
  resets after the re-audit runs.
- **Responsibility**: the re-audit is the loop runner's responsibility alone;
  dispatched fixers receive its result with the fix dispatch rather than
  performing it themselves.
- **Gate ordering**: the stuck-loop escalation rules in "Detection rules"
  below (no-progress after 2+ cycles, a second reappearance of a previously
  fixed finding, `max_cycles`) are evaluated first and always win. The
  re-audit is not an additional fix attempt and never extends any cap — it
  runs only when the loop is otherwise proceeding to another fixer dispatch,
  adding one audit step to that already-granted dispatch. The existing
  no-progress/stuck-loop escalation path is unchanged and still applies when
  the audit itself does not clear the loop.

### Re-query reviewThreads after each push (mandatory)

**After every push that addresses reviewer feedback — including the final push before Step 8c — you MUST re-issue the GraphQL `reviewThreads` query (as defined in Protocol 91 Step 8c) before proceeding to check readiness.**

Do not rely on thread state observed before the push. A bot reviewer (CodeRabbit, Devin, or any configured platform) may open new review threads within seconds of a push landing. These new threads will not be visible in any cached or pre-push snapshot.

The sequence after each fixer push is:

1. Push the fix commit.
2. Wait for configured bot reviewers to process the push (as part of the `pr-review-loop.sh` poll cycle).
3. **Re-issue the GraphQL `reviewThreads` query** (Protocol 91 Step 8c) to get the current thread state.
4. If new unresolved threads are found: handle them before proceeding (dispatch a fixer or resolve via reply, then repeat from step 1).
5. Only when the re-issued query returns no unresolved threads from configured bot reviewers: proceed to Step 7b (implementation PRs) then Step 8, then Step 8c.

**This check is not optional and cannot be skipped, even when the review loop script reported `clean`.** The script checks review state (blocking inline comments and `CHANGES_REQUESTED` reviews), not the resolved/unresolved state of `reviewThreads`. New threads created by a push may appear after the script's poll window closes. The GraphQL query is the only authoritative source for thread resolution state.

### Stuck-loop detection and escalation

The automated reviewer loop can become stuck if findings are not being resolved or if the same issues keep reappearing. Complement the per-platform wait budgets in `pr-review-loop.sh` (see "Reviewer wait budgets and outcome classes" above: 2400 s for Bugbot, 1800 s for Codex GitHub, 1200 s for the others, plus one automatic re-wait per revision) with these higher-level heuristics to detect when a fix-review cycle is not making progress:

#### Detection rules

Use the **PR feedback ledger** (keyed by `(platform, path, body_snippet)`) to detect stuck loops. Check these conditions **after each fixer push + re-review cycle**:

1. **No progress over N consecutive cycles**: If the count of **open findings** (status = `open`) remains the same or increases after 2 or more consecutive fixer push cycles, the loop is not converging. Escalate.

2. **Finding reappears after fix**: If a finding that was marked `resolved` in a previous cycle reappears in the ledger (same `(platform, path, body_snippet)` key, status reverts to `open`), the fix did not hold. After one reappearance, dispatch the fixer once more. If it reappears again in the following cycle, flag as potentially unfixable and escalate to human.

3. **Maximum cycle count**: As specified in `91-orchestrate-work-protocol.md`, escalate when `cycle >= max_cycles` (default: 10). This is a hard limit independent of finding counts. `pr-review-loop.sh` itself also enforces this directly (issue #1502) with **two independent caps**, per operator decision recorded on PR #1507's review:
   - **Per-run cap** (`CYCLE_COUNT` / `MAX_CYCLES`, default 10): resets to 0 at each orchestration-run boundary, conforming to this protocol's `91-orchestrate-work-protocol.md:1719` instruction verbatim ("Initialize `cycle = 0` once per orchestration run for the PR ... escalate when the run reaches `max_cycles`"). The run boundary is whatever the caller's `PR_REVIEW_LOOP_RUN_ID` env var identifies; when the caller does not set a stable run id, every invocation is its own isolated run and this cap effectively never trips on its own. Exits `RESULT=escalate` / `REASON=max_cycles_exceeded`.
   - **Lifetime ceiling** (`TOTAL_CYCLE_COUNT` / `MAX_TOTAL_CYCLES`, default 25): never resets, counts across the PR's entire review-loop lifetime regardless of run boundaries — the structural backstop for the case where a per-run-only cap would leave total effort unbounded across many resumed orchestration runs (the downstream ~50-cycle / 18-hour incident cited in issue #1502 plausibly spanned multiple runs). Exits `RESULT=escalate` / `REASON=max_total_cycles_exceeded` (checked only after the per-run cap does not fire, so the two are distinguishable).

   A replay of a recorded `local-ai-reviewer` verdict ([#2344](#human-deferral-of-a-local-ai-reviewer-finding-2344)) runs no review, so it spends no cycle on either cap, and when it is the only reason the run needs fixes the result stays `needs_fixes` at a cap instead of becoming `escalate`.

   Neither cap resets on a HEAD SHA change alone (see the comment above `reviewer_loop_history_entries_count` in the script for the reset-semantic rationale — a reset-on-push design would make both caps dead code for the exact motivating failure, PR #1492's 18-cycle loop). The heuristic above remains a useful earlier-warning signal (it can fire before either hard cap is reached), but orchestrators and fixer agents must not rely on their own manual cycle counting as the enforcement mechanism — the script is now the source of truth for both axes. Configurable via `PR_REVIEW_LOOP_MAX_CYCLES` / `review.max_cycles` (per-run) and `PR_REVIEW_LOOP_MAX_TOTAL_CYCLES` / `review.max_total_cycles` (lifetime) in `.ai-dev-workflow.yaml`. Orchestrators that want the per-run cap to accumulate correctly across multiple `pr-review-loop.sh` invocations within one continuous run must export a stable `PR_REVIEW_LOOP_RUN_ID` for the duration of that run.

4. **PR-Agent low-confidence Security Concern loop**: If PR-Agent applies
   `Security Concern` in two or more consecutive cycles while another configured
   reviewer is clean, inspect the PR-Agent finding text before dispatching another
   fix pass. When the finding text itself describes the concern as theoretical,
   unlikely, technically correct, low risk, or not a vulnerability, treat the loop
   as stuck and escalate with that evidence instead of making non-substantive code
   changes. PR-Agent is configured to reserve `Security Concern` for
   high-confidence actionable defects and to use `Possible Issue` for these
   low-confidence cases; repeated low-confidence security labels indicate reviewer
   calibration drift, not necessarily a code defect.

5. **Small-finding terminal policy**: `pr-review-loop.sh` may stop a repeated
   small-findings tail when all of the following are true:
   - The current review result would otherwise be `needs_fixes`.
   - Every **blocking** finding is classified as small under the two-tier rule
     below. Advisory and suggestion-level findings never reach this rule.
   - The strict GraphQL review-thread audit reports
     `UNRESOLVED_THREAD_COUNT=0`.
   - Both the prior counted rounds **and** the round being decided were
     produced on the current PR head (`loop_head_sha`): each prior ledger
     entry's `classification_head` must equal the current head, its
     `contributing_platforms[]` must be non-empty, and every named contributor
     must have a valid `reviewed_heads[]` head equal to that
     `classification_head`; every contributor to the deciding round must
     likewise report `loop_head_sha`. An absent, empty, or synthetic
     `unknown-…` head ends the consecutive run (`head_unknown`) rather than
     counting as current.
   - The latest reviewer-loop history already contains enough consecutive
     qualifying `small_findings_only=true` rounds for the current round to
     reach `PR_REVIEW_LOOP_SMALL_FINDINGS_STOP_ROUNDS` (default `2`).

   **Two-tier small classification** (blocking findings only):

   | Finding path | Blocking finding is small? |
   | --- | --- |
   | A **normative document** — `REVIEW.md`, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `LLM_RULES.md`, `.ai-dev-workflow.yaml`, `.claude/**`, `.cursor/**`, `.codex/**`, `.agents/**`, `docs/workflow/**`, `docs/best-practices/**`, `docs/specs/developments/**`, `docs/testing/workflow/**`, `docs/project/**` | **Never**, whatever its wording |
   | Any other non-shipped path — `CHANGELOG.md`, fixtures, snapshots, and other non-shipped `*.md` outside the normative set | Small **unless** its body touches a contract surface (acceptance criteria, decision gates/matrices, parser/input behavior, scope/coverage, fail-closed semantics, state/status models, telemetry/contracts, proof obligations). Matching is case-insensitive on POSIX word boundaries; bare common words such as `gate`, `scope`, or `state` alone do not match. |
   | A shipped path | Never |

   When this rule fires, the script emits `RESULT=clean`,
   `REASON=small_findings_terminal`, `SMALL_FINDINGS_STOP=1`, and records
   `small_findings_paths` plus `contributing_platforms[]` in the summary
   history. This is only a review-loop terminal condition: the caller must
   still run exact-head tests, exact-head CI, readiness self-checks, and merge
   gates. The summary's `Unreviewed tail` line is the audit record for the
   small findings that ended the review loop.

   When the terminal rule does **not** fire for a content or currency cause,
   the script emits `SMALL_FINDINGS_BLOCKED_BY` as one of `shipped_path`,
   `contract_surface`, `stale_head`, or `head_unknown`. Content causes
   (`shipped_path`, `contract_surface`) and currency causes (`stale_head`,
   `head_unknown`) are mutually exclusive by construction. Within each group,
   precedence is `shipped_path` over `contract_surface`, and `stale_head` over
   `head_unknown`. The summary line names **every** cause present (shipped
   paths, matched contract-surface identities, and platforms with stale or
   unknown heads); only the single-valued key is reduced by precedence. The
   key is empty when the rule fired and empty when the run was simply short
   (`exhausted` or `not_small`).

#### Escalation trigger

Stop the loop and escalate to human when any of the above conditions are met. In the final summary comment (see "PR feedback tracking and comments" below), include:

- Which stuck-loop heuristic triggered escalation
- A table showing the ledger state (all findings, their current status, and the cycles they have been open)
- A recommendation to the human (e.g., "Finding X appears unfixable by current fix agent; consider manual fix" or "Review cycle has not converged; recommend pausing to reassess root cause")

Example escalation comment:

```markdown
### Automated Reviewer Loop Escalation

**Reason:** No progress detected — 3 consecutive cycles with 2 unresolved findings.

| #   | Platform | File         | Status | Cycles open | Resolved in | Reappeared in |
| --- | -------- | ------------ | ------ | ----------- | ----------- | ------------- |
| 1   | greptile | `src/foo.ts` | Open   | 4           | --          | --            |
| 2   | devin    | `src/bar.ts` | Open   | 3           | `abc1234`   | `def5678`     |

**Recommendation:** Finding #2 reappeared after fix in cycle 4. This may indicate a fundamental issue that the automated fixer cannot resolve; consider manual review and fix.
```

### After fixing findings: cross-reference check

Before committing a fix, search the entire file for other mentions of the same concept. For example, if you changed a variable name, function signature, API pattern, or storage mechanism, grep for the old term throughout the document and update every occurrence. A single-point fix that leaves contradictory references in other sections will generate new findings on the next review cycle.

```bash
grep -n "<old-term>" <file>  # verify no stale references remain
```

After committing, apply the re-read verification described in [Verification: Re-read to confirm each fix](#verification-re-read-to-confirm-each-fix) above before marking the finding as resolved.

### All-occurrences rule for literal value fixes (mandatory)

When a reviewer flags a specific literal value — a numeric constant, hex value, identifier string, repeated phrase, or any other repeated literal — the fixer agent **must** fix every occurrence of that value across all affected files in the PR, not only the specific line flagged by the reviewer. Fixing one occurrence while leaving identical values elsewhere forces multiple unnecessary review passes and is a protocol violation.

**Required sequence before committing any literal-value fix:**

1. **Search the entire document** for all occurrences of the old value:

   ```bash
   grep -n "<old_value>" <file>
   ```

2. **Search all other files affected by the PR** for the same value:

   ```bash
   # For each file changed in this PR:
   git diff --name-only HEAD~1 HEAD | xargs grep -ln "<old_value>"
   ```

3. **Fix every occurrence** in the same commit — do not leave any behind.

4. **Verify with grep** on all affected files to confirm no occurrences remain before pushing:

   ```bash
   grep -rn "<old_value>" <all-affected-files>
   # Expected: no output (zero occurrences)
   ```

This rule applies to any value type: version numbers, timeout values, port numbers, hex color codes, string constants, label names, section headers, or any other repeated literal. If a reviewer flags one instance, treat it as a signal to fix all instances — the reviewer will check all occurrences on the next cycle and finding any remaining instance resets the review loop.

### Draft GitHub Gate Before Ready-Phase Reviewers

Repositories may list one or more platforms under `review.on_ready.github` in
`.ai-dev-workflow.yaml`. `pr-review-loop.sh` treats these as the ready phase and
emits:

- `READY_PHASE_ENABLED=1`
- `READY_PHASE_PLATFORM_LIST=<platforms>`
- `READY_PHASE_FILTERED_OUT=<platforms>` when ready-phase platforms are
  configured but absent from the active invocation
- `READY_PHASE_STARTED=0|1`
- `READY_PHASE_GATE_RESULT=<result>` when the ready phase starts
- `READY_PHASE_SKIP_REASON=<result>` when the ready phase never starts
- `READY_PHASE_NET_NEW_BLOCKER=0|1`
- `READY_PHASE_BLOCKING_PLATFORM=<platform>` when applicable

For one transition release, the script also emits compatibility
`PHASE_AFTER_CLEAN_*` keys and accepts `review.phase_after_clean`,
`--phase-after-clean`, and `--pre-after-clean-only` as aliases for the new
ready-phase config and `--draft-github-only` flag.

For this template, `haystack` is the ready-phase platform. Keep implementation
PRs as drafts while the `review.on_draft.github` gate runs, then convert the PR
to non-draft and run the full configured loop. This prevents ready-only
reviewers from starting before draft reviewers have reached `clean`.

Use `READY_PHASE_NET_NEW_BLOCKER` as the primary value signal:

- `0` means the ready-phase reviewer did not find a blocker after draft GitHub
  reviewers were already clean.
- `1` means the ready-phase reviewer found net-new blocking feedback that the
  draft GitHub phase missed.

This signal is for tool-evaluation and graduation decisions. It does not weaken
the normal merge gates: any net-new blocker still follows the standard
`needs_fixes` loop.

### Closing-keyword scope is advisory and outside this loop

The `Closing-keyword scope` check (#1644) warns when a pull request declares a
closing keyword for an issue a sibling pull request is carrying. It is **not a
reviewer-loop platform** and never gates this loop: its conclusion is `success`
for a conclusive run and `neutral` for one that could not read an input, so it
cannot make a pull request non-mergeable and cannot make a loop iteration
`needs_fixes`. Treat its comment the way a human would treat a note — read it,
fix the description if it is right, apply `multi-issue-intentional` if the
multi-issue scope is deliberate — and do not add it to `review.on_draft` or
`review.on_ready`.

### PR-Agent "Possible Issue" advisory labels

When `pr-review-loop.sh` returns `RESULT=clean` and the output contains an
`ADVISORY_LABELS` key with `Possible Issue` entries, PR-Agent flagged advisory
concerns but no hard-blocker labels. **No orchestrator action is required.**

`Possible Issue` findings are automatically acknowledged by the script and the loop
exits clean. The advisory label is recorded in `ADVISORY_LABELS`. Do not dispatch a
code-reviewer agent or re-invoke the loop because of these labels. Continue to record
advisory dispositions in the post-clean summary flow defined below.

---

### Security-sensitive advisory classification (mandatory before disposition)

Before recording any disposition for an advisory finding (see "Advisory
finding dispositions (post-clean)" below), classify it against
`scripts/development-workflow/security-advisory-classifier.sh`. This applies
to every advisory finding regardless of which platform or extraction
mechanism produced it — `ADVISORY_LABELS` is PR-Agent-only today, but this
classification step applies platform-agnostically, matching the
platform-agnostic disposition procedure documented below it.

**Procedure**:

1. For each advisory finding, fetch its linked comment via `gh api` to get
   the finding text, its resolved file `path`, and, when present, its
   `diff_hunk`. `path`/`diff_hunk` are present for inline PR review comments
   and absent for PR-level issue comments — in the latter case pass
   `--file-path ""` and `--diff-hunk ""`; Part B of the classifier always
   fails by construction for those.
2. Run:

   <!-- workflow-shell-contract: bash-zsh -->

   ```bash
   scripts/development-workflow/security-advisory-classifier.sh classify \
     --finding-text "<finding text>" --file-path "<path|empty>" --diff-hunk "<diff_hunk|empty>"
   ```

3. When `securitySensitive: true`, the finding is **security-sensitive**
   (BR1) and the following apply instead of the normal disposition menu:
   - **Disposition menu restriction (BR5, AC4)**: only **Fixed** (cite the
     resulting commit) or **Pending Human Decision** are available. The
     runner never itself records **Accepted**, **Deferred**, or **Rejected**
     for a security-sensitive finding.
   - **Compute verified human decisions**: fetch this PR's candidate
     decision comments (any comment posted since the finding was first
     tracked matching the decision-recording template shape below) and run
     `run-epic-delegated-gate.sh verify-security-advisory-decisions --input
     <evidence-json>` against them — this reuses the exact same BR6
     verification Gate 5 applies, so verification logic exists in one place.
   - **Reconcile and persist**: run `security-advisory-tracker.sh reconcile`
     against the PR's existing `<!-- security-sensitive-advisory-findings -->`
     tracking comment (BR7) and the verified decisions just computed
     (`--decision-events`), then `render` + `apply` to upsert the marker
     comment — this is what makes a verified human decision actually persist
     into the tracking record, not only exist as an in-memory Gate 5
     evaluation.
   - **Label mutation**: after `reconcile`, run `gh pr edit --add-label
     security-advisory-decision-required` when any tracked finding's
     reconciled status is `pending`, or `gh pr edit --remove-label
     security-advisory-decision-required` when zero tracked findings are
     `pending`. `security-advisory-tracker.sh apply` only upserts the marker
     comment; it never touches this label, and this step never touches
     `human-checkpoint-required` (BR4, AC7) — the two labels are unrelated.
   - **Decision-template notification**: when reconciliation newly produces
     (or re-produces, per BR7's `superseded_by_new_commit` case) at least one
     `pending` entry, upsert (find-by-marker-then-PATCH-or-POST, not
     duplicate) a PR comment marked
     `<!-- security-sensitive-advisory-decision-template -->` containing the
     exact expected decision-recording text for every currently `pending`
     finding, so a human reviewer can copy it verbatim:

     ```text
     I record a human decision for security-sensitive advisory finding <finding-id> on PR #<pr> at head <head-sha>: <accept|reject> — <rationale>
     ```

     This comment is left in place with a "no findings pending" note once
     zero tracked findings are `pending` (it is not deleted).
4. When `securitySensitive: false`, the finding follows the existing
   general advisory fix/accept/rationale disposition path unchanged (see
   below).

**Why this is distinct from the checkpoint lifecycle (BR4)**: the
`security-advisory-decision-required` label and the
`security_sensitive_advisory_pending` stop condition never read, write, or
otherwise participate in the `human-checkpoint-required` /
`human_checkpoint_required` pending/satisfied/waived lifecycle. A blanket
checkpoint waiver recorded earlier in a run — even one covering this same
PR's item — has no effect on a pending security-sensitive advisory finding,
because the finding is discovered later during this loop, after any earlier
waiver was recorded.

### Advisory finding dispositions (post-clean)

When `pr-review-loop.sh` exits `clean` and the output contains a non-empty `ADVISORY_LABELS` value (advisory findings from any configured platform), the runner must document the disposition of each advisory finding in a new cumulative summary comment before marking the PR ready. This closes the gap between "we saw this finding" and "here is why it was or was not addressed."

#### When this step triggers

Any clean exit where the script output includes one or more advisory label entries in the `ADVISORY_LABELS` key (comma-separated names, e.g. `Possible Issue,Logic Issue`).

#### Procedure

1. **For each advisory finding** listed in the "Advisory findings" section of the Automated Reviewer Loop Summary comment, read the full finding text from the linked PR comment.

2. **Determine the disposition** — choose one per finding:
   - **Addressed** — the finding describes a real issue that was fixed in this PR. Cite the commit SHA.
   - **Accepted** — the finding is technically valid but intentionally not fixed. Provide a one-line rationale (e.g., "edge case that cannot occur in practice because platform names are always set programmatically").
   - **Deferred** — the finding will be tracked separately. Note the issue or backlog reference.
   - **Rejected** — the finding is a false positive. Explain why (e.g., "regex verified correct via manual test — pattern correctly excludes `[bot]`-suffixed logins").

3. **Prepare a new cumulative Automated Reviewer Loop Summary comment** containing an "Advisory dispositions" subsection immediately after the advisory findings list:

   ```
   **Advisory dispositions:**
   - *Finding Name*: [Addressed in `<sha>` | Accepted | Deferred | Rejected] — one-line reason.
   ```

4. **Create a new comment and verify it independently**. Preserve the original
   comments and history entries. Use the reconciled cumulative history from
   `reviewer_loop_history_select_latest_summary_record`, add the dispositions
   to the new summary body, and publish through `reviewer_loop_history_publish`
   with repository, PR number, and the complete body file. The helper performs
   one POST and a separate GET of the returned comment ID, requiring the exact
   expected body. Failed or uncertain writes/readbacks stop readiness; never
   retry an uncertain POST or PATCH an earlier comment.

This step is mandatory when advisory findings are present. A summary comment that only lists finding names and links without dispositions leaves human reviewers and future retrospectives without visibility into whether findings were considered and why.

### Project advisory checks hook

After configured platform reviewers, review-thread checks, compare-mode
settlement, and reviewer-failed label reconciliation have completed,
`pr-review-loop.sh` runs the optional project extension
`scripts/development-workflow/run-advisory-checks.sh <pr-number>` once when a
PR number is available and the script exists.

The extension is a summary hook only:

- The supplied template script is a no-op that exits zero and emits no stdout.
- Downstream projects may customize the script to run diff-scoped static
  analysis or similar checks.
- Non-empty stdout is inserted into the automated reviewer summary after ready
  phase, compare-mode, and platform advisory details, and before any
  regression-readiness annotation.
- The extension owns its complete Markdown section heading. The recommended
  heading is `**Advisory checks** _(informational - never blocks merge)_`.
- Extension stderr is not included in the summary.
- Missing PR context, a missing script, empty stdout, or a non-zero extension
  exit is fail-open and never changes `RESULT`, `REASON`, blocker/suggestion
  counts, labels, readiness decisions, or the reviewer-loop process exit.

Project advisory checks are distinct from platform advisory dispositions. The
mandatory `ADVISORY_LABELS` disposition flow above applies only to advisory
findings emitted by configured review platforms. Project advisory notes are
informational operator context unless another existing gate independently
reports the same concern as blocking.

---

### Pre-post verification guard (mandatory before every `gh pr comment` / `gh pr review` call)

Before executing any `gh pr comment` or `gh pr review` command that summarises or
characterises platform results (approval, pass, clean, or any equivalent verdict claim),
the agent **must** complete this three-step guard. This applies equally to inline fix-pass
summaries and to the final reviewer-loop summary comment.

**Step 1 — Re-read the platform transcript.**

Retrieve the raw platform response immediately before composing the comment body. Do not
rely on in-session memory of what a platform said earlier in the loop. For each platform
whose result will be cited, run a fresh fetch:

```bash
# Fetch the most recent review comment from a bot (adjust login pattern as needed)
gh api repos/{owner}/{repo}/pulls/{pr_number}/comments \
  --jq '[.[] | select(.user.login | test("coderabbit|devin|greptile|pr-agent"))] | last'

# Or fetch the most recent issue comment
gh api repos/{owner}/{repo}/issues/{pr_number}/comments \
  --jq '[.[] | select(.user.login | test("coderabbit|devin|greptile|pr-agent"))] | last'
```

For script-posted summaries (auto-posted by `pr-review-loop.sh` on
`clean`/`needs_fixes`/`escalate` exits), the script itself is the authoritative transcript
source — this guard applies to agent-composed comments, not script-composed output.

**Step 2 — Cross-check every claim against the transcript.**

For every claim of approval, pass, or clean status in the draft comment body:

1. Identify the exact excerpt in the freshly fetched transcript that supports the claim.
2. If no excerpt supports the claim, remove or reword the claim before posting.

Examples of claims that must be directly supported:

- "CodeRabbit APPROVED" — requires a review event with `state: APPROVED` or a transcript
  excerpt such as "All discussions resolved" or an explicit approval statement.
- "CodeRabbit CLI found no issues" — requires `coderabbit-cli` script output
  with `RESULT=clean`; `RESULT=skipped` with `REASON=unavailable`,
  `unauthorized`, or `rate_limited` is not a clean review.
- "Devin found no issues" — requires a Devin comment body confirming no findings, not
  merely the absence of a `CHANGES_REQUESTED` review.
- "All platforms passed" — requires at least one supporting excerpt per platform cited.

**Step 3 — Apply the conservative fallback when the transcript is absent or ambiguous.**

If the transcript is unavailable (fetch returned empty, rate-limited, or timed out) or
ambiguous (the platform comment does not clearly indicate approval or pass), **do not
fabricate a result**. Use the following conservative fallback message instead of a
fabricated summary:

> "Review completed — see individual platform comments for details."

This fallback is always safe to post. It does not make a false claim and does not block
the PR from proceeding; human reviewers can read the platform comments directly.

#### Classifier-safe label-only fallback for PR-Agent comments

If the runner's safety classifier or tool policy blocks the agent from reading a full
PR-Agent review body, **do not hand off to a human immediately**. Reading reviewer
comments is a normal Protocol 93 operation, and PR-Agent's structured HTML can trip
classifiers even when the underlying operation is routine. Use the label-only path below
before escalating:

1. Re-run the PR-Agent platform through the repository helper and consume only its
   key-value output:

   ```bash
   set -euo pipefail

   ./scripts/development-workflow/pr-review-loop.sh <pr_number> \
     --branch <branch_name> \
     --platform pr-agent \
     --max-wait 600
   ```

   Treat `RESULT`, `BLOCKING_COUNT`, `SUGGESTION_COUNT`, and any
   `ADVISORY_LABELS`/`POSSIBLE_ISSUE_EVAL_OUTCOME` lines as the authoritative
   classification for this pass. Do not attempt to quote or paraphrase the PR-Agent
   body if the classifier blocked body access.

2. If a traceable URL is needed, fetch metadata without printing the review body:

   ```bash
   gh api repos/{owner}/{repo}/issues/{pr_number}/comments \
     --jq '[.[] | select(.user.login == "github-actions[bot]" and (.body | contains("PR Reviewer Guide"))) | {id, html_url, created_at, updated_at}] | last'
   ```

3. Continue the reviewer loop from the helper result:
   - `RESULT=clean` → proceed normally; mention only that PR-Agent was clean or
     advisory-only per the helper output.
   - `RESULT=needs_fixes` → dispatch the fixer using the label/category surfaced by
     the helper output; avoid reading the blocked body unless a human explicitly
     provides the excerpt.
   - `RESULT=escalate` / `RESULT=skipped` with repeated fetch failures → escalate
     with the helper output and metadata URL.

Only escalate for human handoff after the label-only path also fails or returns an
unfixable/blocking state. A classifier block on the raw PR-Agent body alone is not a
terminal condition.

**Escalation on repeated transcript unavailability.**

If the transcript fetch fails on two or more consecutive attempts for the same platform,
log a warning in the fix commit comment and escalate to human review rather than continuing
to compose summary comments without transcript support.

---

### PR feedback tracking and comments

Follow the "PR feedback tracking and comments" subsection of Step 7 in `91-orchestrate-work-protocol.md`:

- **Ledger bootstrap:** Before starting Step 7, seed the PR feedback ledger with **all** open blocking findings visible on the PR across its full history (not only comments timestamped after the current `HEAD`). That way a fresh run does not declare clean while a code bug from an earlier commit on the branch is still open. Align with the pre-flight rules above. Note: `pr-review-loop.sh` performs a **stale findings recovery** for Devin — when Devin does not review the current HEAD (no check run), the script scans the full PR history for unresolved findings and reports `needs_fixes` with reason `stale_findings`.
- Maintain a PR feedback ledger tracking all blocking findings across cycles (keyed by `(platform, path, body_snippet)`).
- After each fixer push, post a **fix commit comment** on the PR listing which findings that commit resolved and any remaining open findings. Apply the [Pre-post verification guard](#pre-post-verification-guard-mandatory-before-every-gh-pr-comment--gh-pr-review-call) before composing each fix commit comment.
- After each fixer push, **reply to each addressed inline review comment** on the PR to mark it as resolved. This is mandatory. Follow Protocol 91 ("Resolve inline review comments") for the exact `gh api` command format and delegation requirements for fixer subagents.
- **Conformance declaration on cited specification lines (as support)**: where a
  reply on a review thread cites a workflow specification line **as support**
  for the runner's behavior or for a decision the reviewer will weigh, the
  reply carries the conformance declaration required by
  [`architecture-decision-escalation.md`](../architecture-decision-escalation.md):
  `Conforms`, `Departs`, or `Not yet implemented`. `Not yet implemented` is
  never used for behavior that already exists in the cited surface. Where the
  citation's conformance genuinely cannot be determined, the reply states this
  plainly instead, using none of the three declarations, without alone opening
  a full `architecture_decision` escalation for that citation. A citation
  named only to identify a source, not offered as support, carries no
  declaration. Where a reviewer finding would lead the runner to raise
  `architecture_decision`, the reply points to Protocol 91 and the canonical
  page for the full escalation report — this reply-level declaration is never
  a lighter substitute for that full report.
- When the loop terminates with `clean`, `needs_fixes`, or `escalate`, **`pr-review-loop.sh` automatically creates a new cumulative "Automated Reviewer Loop Summary" comment** — you do not need to post it manually for those exits. On `needs_fixes`, the new summary includes the active findings while all earlier comments remain unchanged. The script-posted comment satisfies the Step 8c `hasReviewSummary` check.
- **Immutable cumulative persistence (#2061):** normal, release-guard and explicit retry-reservation summaries create new comments only, with independent exact-body readback. Read all comment pages, recognize only an opening summary heading plus the script footer (quoted markers are not summaries), and reconcile every history block before counting or appending. Preserve original entry objects and their maximum multiplicity across cumulative snapshots; copied prefixes must not multiply cycles. Historical qualifying `(head_sha, result)` deduplication remains unchanged. Each distinct retry UUID is spent once even when reservation/completion appears in several snapshots; conflicting UUID bindings remain unavailable. Any malformed or unavailable history block makes accounting unavailable, without dropping valid earlier entries or falling back to zero. A failed or uncertain write/readback stops dispatch/readiness and is never automatically retried. A later read reconciles any remotely persisted uncertain reservation before another attempt. Reconciled historical objects provide accounting evidence, not new review authority: explicit verification must be present in the latest trusted summary's newly appended entry; copying an older claim never promotes its trust. History never loses entries to the service limit, 262,144 bytes per comment (#2156): the block is compact JSON, and when the summary would pass 200,000 bytes the new comment carries only the newest entries that fit, plus every entry about the current head. Older entries stay in the earlier summary comments, where reconciliation reads them, so cycle counts do not change. Such a block records the full count in `history_entry_total`; if fewer entries can be reconciled, because an earlier summary comment was deleted, accounting is unavailable. Do not delete earlier summary comments. The texts of `local-ai-reviewer` findings are added last and are shortened when needed to keep the whole comment under 250,000 bytes. If the entries that must stay together still leave no room under these limits, the write fails and the loop stops as above.
- If the result is `skipped` (no platforms configured), do not post a summary comment.

### Review comments audit (post-clean gate)

After the review loop script returns `clean` for all platforms and before declaring the PR ready, **audit all review comments on the PR's code changes** to verify nothing was missed. The review loop script checks the latest review state, but comments from earlier commits or async reviewer posts can be overlooked.

1. **Fetch all review comments**:

   ```bash
   gh api repos/{owner}/{repo}/pulls/<number>/comments \
     --jq '.[] | select(.user.login | test("devin|coderabbit|greptile")) | {id: .id, user: .user.login, path: .path, body: .body[:150], created_at: .created_at}'
   ```

2. **For each reviewer comment**, check whether it has been addressed:
   - A reply from the PR author or agent confirming the fix (e.g., "Fixed in commit ...")
   - A "Resolved" status from the reviewer bot itself

   A subsequent commit modifying the same file or line is **not** sufficient on its own — the concern may still be unresolved even if the line changed. Require an explicit resolution signal (bot "Resolved" status or a confirming author/agent reply) plus verification that the specific concern is actually addressed.

3. **If any unaddressed comment is found**:
   - Dispatch a fixer to address it
   - Push the fix and reply to the comment confirming resolution
   - Re-run the review loop script to verify the fix didn't introduce new findings
   - Repeat this gate until all comments are addressed

4. **Only after all review comments are confirmed addressed**, proceed to the summary and readiness steps.

This prevents declaring a PR "clean" while substantive reviewer findings remain unresolved in the code changes view.

### Terminal-state checklist before any report (#1377)

A reviewer-loop run ends only in one of these outcomes. The runner observes
each one itself, in the same turn, from the scripts' own output and the live
PR state:

| Outcome | Required evidence |
| --- | --- |
| **Ready for human review** | The latest `pr-review-loop.sh` result for the current head is `clean`, or a `skipped` result Protocol 91 accepts for readiness (no platform configured, or `REASON=release_pr` on a `release/*` PR, which follows Protocol 05's release path); when reviewers ran, every configured reviewer (`review.on_draft.github` and `review.on_ready.github`) is `clean` or `skipped`; the review comments audit above finds nothing unaddressed; `pr-ci-loop.sh` returned green; Step 8a and Step 8c passed |
| **Needs fixes, fixer dispatched** | The loop returned `needs_fixes`, the inline fix or fixer dispatch ran, and the loop runs again on the new head. This is not where the run ends: continue the loop |
| **Escalated** | `RESULT=escalate` with its named `REASON=`, a stuck-loop or cycle-cap rule from this protocol, or a checklist read that failed twice in a row, reported with that name |
| **Waiting on reviewer** | `RESULT=waiting_on_reviewer`, only once Protocol 91 Step 7 stops the runner after the automatic re-wait (`NO_VERDICT_REWAIT` is anything other than `available`: `used`, `untracked`, absent, or an unrecognized value), reported with `PENDING_REVIEWER` and `PENDING_REVIEW_HEAD_SHA` |

Before the runner writes any report, to the user or as a PR comment of its
own, confirm the checks below. Comments `pr-review-loop.sh` posts itself
(its per-run summary and history ledger) are script output, not runner
reports, and are outside this checklist. Check 1 applies to every report. Checks 2, 3 and 4 apply to a
**Ready for human review** report only. An **Escalated** or **Waiting on
reviewer** outcome stops the run and is reported under its own name even when
another configured reviewer is still pending, and it never claims completion.
It names the head its result binds to (`PENDING_REVIEW_HEAD_SHA` for
**Waiting on reviewer**). When the PR's current head cannot be read, report
the outcome anyway and state that the current head could not be verified; do
not re-run the loop or keep retrying the read.

1. The latest `pr-review-loop.sh` invocation for the PR has exited and the
   runner read its `RESULT=` line itself. A run that was backgrounded and not
   yet observed is not a result, and neither is a `REASON=lock_contention`
   exit: poll the earlier run per Protocol 91 Step 7 instead. When an
   interrupted run's output is lost, the runner may instead confirm the
   earlier process is gone and read its outcome from PR state, as Protocol
   91 Step 7 allows (the reviewer-loop summary comment for the current head),
   and must say the outcome was recovered that way.
2. No configured reviewer is pending or in progress on the current head
   (a reviewer check run still queued or in progress, or a recorded review
   request still unanswered).
3. The review threads were re-queried after the last push (see
   "Re-query reviewThreads after each push" above) and none that Protocol 91
   Step 8c counts as blocking remains. Step 8c's eligibility and clearance
   rules decide which threads count (for example, outdated threads and
   threads marked `✅ Addressed` do not).
4. The head every result binds to equals the PR's current head
   (`gh pr view <number> --json headRefOid`). A push after the last result
   means the run has not ended.

If a check that applies to a **Ready for human review** report fails, or
cannot be confirmed because a read failed, keep polling and re-run the loop
as Protocol 91 Step 7 directs; do not report a Ready outcome. This is
bounded: re-runs count toward `max_cycles` and `max_total_cycles`, and a
read that fails on two consecutive attempts stops the run as **Escalated**
(name the failed read; check 1 alone applies). A report or summary comment
that presents the run as done, complete, or ready while any configured
reviewer is pending is forbidden.

---

## Summary to the user

Complete the terminal-state checklist above first. After processing the
requested PR(s), report:

- **Ready for human review**: PR link, branch, and that the internal review gate, every configured automated reviewer, and CI are all clean (or skipped). For spec and plan PRs, mention that the `Document Quality Gate` log is present. Confirm that Protocol 91’s ready-transition preflight passed after Step 7a APPROVED and that the full loop owned conversion when ready-phase reviewers were configured.
- **Escalated**: PR link, reason (no progress over consecutive cycles, finding reappeared after fix, max cycles, or a review platform escalate such as Reviewer failed).
- **Waiting on reviewer**: PR link, the pending platform (`PENDING_REVIEWER`), the revision (`PENDING_REVIEW_HEAD_SHA`), the request time and waited seconds, and the failure statement from `NO_FAILURE_DETECTED` / `FAILED_PEER_PLATFORMS` (see Protocol 91 Step 7). A No verdict yet stop is not an escalation; the human action is to re-run the loop later on the same revision, or to investigate the platform if it still has not answered.
- **Skipped**: If no review platform is configured, or a configured platform is
  currently unsupported, unavailable, unauthenticated, rate-limited under
  warning policy, or otherwise skipped, note that in the result for the listed
  PR(s).

The final summary comment posted on the PR (per the PR feedback tracking subsection) serves as the durable record; the summary to the user is a concise pointer to the PR and its outcome.
