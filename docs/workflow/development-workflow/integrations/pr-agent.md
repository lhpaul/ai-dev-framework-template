# Integration: PR-Agent (Automated PR Review)

This document describes how to use [PR-Agent](https://github.com/qodo-ai/pr-agent) (open source, by Qodo) as an automated PR reviewer. Unlike cloud-based tools, PR-Agent runs as a **GitHub Actions workflow** and calls a third-party LLM API you supply — there is no per-seat fee.

PR-Agent is **optional**. The workflow functions without it. See [`integrations/pr-review-platform.md`](pr-review-platform.md) for the multi-platform loop and aggregation rules.

---

## What PR-Agent Adds

- Explicit automated code review when the reviewer loop or a maintainer requests
  `/review`
- AI-powered analysis powered by any LLM you choose (DeepSeek, Kimi, OpenAI, Claude, Gemini, etc.)
- No per-seat pricing — cost is purely LLM token usage (~$5–30/month at typical batch volumes)
- Interactive: developers can post `/review` in PR comments to trigger a review
  on demand

---

## Setup

### 1. Add the GitHub Actions Workflow

The workflow file is already committed at `.github/workflows/pr-agent.yml`.
It triggers on same-repository PR events (`opened`, `reopened`,
`ready_for_review`, `synchronize`) and on the exact `/review` PR comment
command. Arbitrary discussion comments do not trigger it.

### 2. Choose a Model and Add the API Key

**DeepSeek (default — cheapest option):**

1. Create an account at [platform.deepseek.com](https://platform.deepseek.com)
2. Generate an API key
3. In your GitHub repository go to **Settings → Secrets → Actions** and add:
   - `DEEPSEEK_API_KEY` = your DeepSeek API key

**Kimi K2.6 (Moonshot AI — alternative):**

1. Create an account at [platform.moonshot.ai](https://platform.moonshot.ai)
2. Generate an API key
3. Add `MOONSHOT_API_KEY` to GitHub Actions secrets
4. In `.pr_agent.toml`, uncomment the Kimi model block and comment out the DeepSeek block
5. In `.github/workflows/pr-agent.yml`, swap `DEEPSEEK_API_KEY` for `MOONSHOT_API_KEY`

### 3. Verify the Integration

Open a PR or post `/review` on an existing PR and confirm that
`github-actions[bot]` posts an issue comment with a **PR Reviewer Guide**
section. The comment body will contain one of two stable markers:

- `No major issues detected`, as a heading or in `<strong>` — clean (`RESULT=clean`)
- `Recommended focus areas for review` + hard-blocker label — blocking (`RESULT=needs_fixes`)
- `Recommended focus areas for review` + advisory labels only — clean (`RESULT=clean`)

---

## Pricing Reference (May 2026)

| Model                           | Input ($/1M tokens) | Output ($/1M tokens) | Notes                                         |
| ------------------------------- | ------------------- | -------------------- | --------------------------------------------- |
| DeepSeek Chat (alias: v4-flash) | $0.14               | $0.28                | Most affordable                               |
| DeepSeek V4 Pro                 | $0.44               | $0.87                | Better quality; discount expires May 31, 2026 |
| Kimi K2.6                       | $0.74               | $3.49                | Strong alternative; 262K context window       |

For a moderate batch workflow (100 PRs/month, ~20K tokens each), expect **$3–15/month** with DeepSeek.

To review the GitHub Actions runner-time side of PR-Agent usage, run the
lightweight workflow audit in [`actions-cost-audit.md`](actions-cost-audit.md).
That audit reports recent workflow run counts and wall time; it does not replace
provider token-cost estimates or GitHub billing dashboards.

---

## Model Configuration

Model settings live in two places:

- [`.pr_agent.toml`](../../../../.pr_agent.toml) — `model`, `fallback_models`, `model_weak`
- [`.github/workflows/pr-agent.yml`](../../../../.github/workflows/pr-agent.yml) — the same three keys are also pinned as `config.model`, `config.fallback_models`, `config.model_weak` GHA env vars

A local `.pr_agent.toml` has higher precedence than GitHub Actions env vars — TOML values override env-based settings, not the other way around. Both are set here as defense-in-depth: the TOML file is the authoritative source, and the GHA env vars ensure the same values are active during the action startup phase before TOML is fully merged.

To switch models: update **all three keys** (`model`, `fallback_models`, `model_weak`) in **both** the TOML file and the workflow env vars, then swap the API key secret in the workflow. The `model_weak` key controls ancillary tasks (PR description generation, classification, file summaries) and must use the same provider as `model` so only one API key needs to be configured.

---

## Publication Runtime and Comment Limits

The workflow invokes the original PR-Agent action runner through
[`pr-agent-runtime.py`](../../../../scripts/development-workflow/pr-agent-runtime.py).
The launcher owns the immutable Docker image reference; its `--image` command
prints that reference without importing PR-Agent or starting a review. Checkout
uses the PR base commit resolved through the GitHub API for both automatic
pull-request reviews and `/review` issue-comment requests, including PRs targeting
a non-default branch, with credentials not persisted.
The container receives workspace/event/output mounts and the existing model
configuration; secret values remain environment variables passed by name.

A runtime change on a PR head does not activate it in GitHub: the action continues
to execute from `pr.base.sha`. Trusted-base promotion is a separate authorized
step. The synthetic image/host test neither promotes that base nor changes the
workflow, its permissions, credentials or model configuration.

Before rendering GFM finding cards, the runtime copies structured finding data
and formats supported single-line, single- or double-backtick `issue_content` spans that
contain literal closing-tag-like syntax as escaped HTML code. The decoded code
text stays identical; ordinary code and non-GFM rendering stay unchanged. The
original findings and review state are untouched. Any raw HTML outside supported
spans preserves the entire source field, even when that HTML follows an eligible
span. Unsupported delimiters and fenced examples are never repaired. Renderer
signature and imported-alias identity are checked before installing any hook.
The consumer recognizes matching one- or two-backtick delimiters without internal runs of a different width. The producer also accepts a span whose internal runs are one or two backticks of the other width, and always publishes it as escaped HTML code, so the consumer never sees a raw mixed-width span. A mixed-width candidate that is multiline, blank, ends in a backslash or touches a word character preserves the entire source field. Unsupported runs, escaped boundaries, multiline payloads and genuine HTML crossings still reject. Affected rendered spans preserve GFM code text (including padding-space normalization); embedded backticks are encoded as `&#96;` inside HTML code. Severity and independent blocker gates retain their existing policy.

For bootstrap, run the ordinary reviewer loop from the candidate item checkout:
its classifier loads the adjacent runtime, while GitHub PR-Agent still executes
from the trusted PR base. The image smoke test captures the complete public
predecessor runtime at Git revision
`e0d16ef7e4ea48e351a071f872b1caf2bd0515cc` and passes it through container
stdin to a separate producer process. That Git object must be locally available
for image mode; the suite does not fetch or substitute another runtime. The
candidate host consumer checks the predecessor's independently read synthetic
publications. This proves supported old output can pass without early producer
activation. Unsupported old output remains a blocker; existing comments are
never rewritten or counted as approval of a new head.

The patch defers the review composer's size cap and fits the final GitHub
create/edit body after persistent-update identity and current-head metadata.
Final review records include a visible D15 commit link from the provider's reviewed context before fitting. Existing comments remain unchanged; persistent-review and review-edit paths create new issue-comment records instead. Repository/commit identity, any retained state head, live-head drift and independent exact-ID/body readback are checked; failed or uncertain publication is not replayed. Complete fitted review content otherwise retains the existing publication-limit rules.
Oversized reviews lose the exact generated resolved-history suffix first,
then the complete hidden state marker if necessary. Retained state remains
valid; omitted state is absent, rather than an empty or partially complete
snapshot. Other provider comments use the original limiter.

When the visible review itself is oversized, recognized tool guides, source
excerpts after finding summaries, and safe non-verdict metadata may be removed.
Original introductions, finding summaries and verdict/status rows remain
complete. Unknown status content is protected. Only an unsafe layout/state or
protected content that cannot fit uses a bounded diagnostic requesting manual
verification; the existing classifier escalates it. Fitting never invents a
clean verdict. An omission notice uses remaining space only, becomes shorter
when necessary, and is omitted when it would displace the retained summary or
verdict. Workflow logs record the reason and character counts even then,
without logging review bodies or secrets.

Run the publication regressions and real-image compatibility smoke test:

<!-- workflow-shell-contract: bash-zsh -->
```bash
bash scripts/development-workflow/tests/test-pr-agent-runtime.sh
bash scripts/development-workflow/tests/test-pr-agent-runtime.sh --image-smoke
bash scripts/development-workflow/tests/test-pr-agent-inline-code.sh
bash scripts/development-workflow/tests/test-pr-agent-inline-code.sh --image-smoke
```

Default modes use the standard library; `--image-smoke` modes use the launcher's
pinned image with networking disabled and mocked GitHub publication. The image
emits a synthetic review record; the host then executes the original D15
predicate using its existing tools. A different SHA and removal of the visible
marker (while retaining hidden state) must both be refused. No tool installation
or weaker substitute predicate is used. It checks
the actual parser/renderer, composer bindings and final fresh/persistent
publication. None of these commands starts a live review or needs API credentials.
An unsupported hook signature fails before the runner starts, without an
unpatched fallback. To upgrade the image, inspect its producer helpers and
publication consumers, update the launcher's image reference deliberately,
and repeat both suites before adopting the change.

Consumer sync must adopt the shared launcher and `.github/workflows/pr-agent.yml`
together, including for `product_repo`. A consumer that keeps its customized
workflow must also port the launcher invocation and configuration forwarding.
Reversal uses a reviewed follow-up PR restoring the previous action route and
removing its shared-helper dependency together. Omitted history/excerpts cannot
be recovered from the fitted persistent comment or count-only logs: recovery
requires a retained pre-edit copy. A new full review establishes current
findings; it does not recover or resolve the omitted historical findings.

## Step 7 — PR-Agent-Specific Implementation

The **Work Item Runner's** Step 7 (Automated Reviewer Loop) requires platform-specific commands. Below are the PR-Agent adapter details used by the shared helper.

### Preferred helper

When possible, call the repository helper instead of re-implementing the loop inline:

```bash
./scripts/development-workflow/pr-review-loop.sh <pr_number> --branch <branch_name> --platform pr-agent
```

It encapsulates the polling, review-state classification, and stable aggregate `RESULT=` output used by the **Work Item Runner** (and by the **Portfolio Orchestrator** when it supervises item-level runs).

### Bot identity

PR-Agent posts as `github-actions[bot]` (the default identity when using `GITHUB_TOKEN`). Reviews are identified by both the bot login and the presence of `PR Reviewer Guide` in the review body (a stable PR-Agent marker), which distinguishes them from any other GHA workflows that might post reviews.

### Step 7.1 — Trigger a re-review

`pr-review-loop.sh` explicitly requests PR-Agent by posting the same command a
maintainer would post manually:

```text
/review
```

The workflow only treats an exact `/review` PR comment as an issue-comment
trigger. General PR discussion comments do not run PR-Agent. The exact command
check is also the loop-prevention control: PR-Agent's own output does not match
`/review`, while trusted reviewer-loop automation can still request a configured
review even when it authenticates as a bot or GitHub App.

### Step 7.2 — Detect review completion

PR-Agent signals completion by posting a plain issue comment (not a formal GitHub PR review) from `github-actions[bot]` whose body contains `PR Reviewer Guide` (PR-Agent's stable output marker). The runtime creates a **new head-bound review record** on each final issue-comment publication, retaining earlier evidence. Legacy producers may have edited a single persistent comment; neither its `created_at` nor `updated_at` alone proves which revision it describes. Since #1789 the helper accepts a summary comment for the current head `H` only by one of two rules, never by its time:

- **Rule (a) — head marker.** With PR-Agent's hidden `<!-- pr-agent-review-state:v1 … -->` block removed, the visible body contains the marker line `Review updated until commit https://<host>/<owner>/<repo>/commit/<H>)` naming the full 40-character `H`. A match of `H` anywhere else, including inside the review-state block, does not count. A block opener with no `-->` terminator makes the comment unbound (fail closed). The runtime writes this marker on each new review record, including the first publication. It never relabels an earlier review with a later live head.
- **Rule (b) — first summary bound to its run.** An unedited first summary with no marker (`updated_at == created_at`) is accepted only when every condition holds: a `PR-Agent review` check run on `commits/H/check-runs` completed with conclusion `success` and its `started_at <= created_at <= completed_at`; no `PR-Agent review` check run on `H` is queued or in progress; no `pull_request` run of that workflow on the PR's head branch for another revision was in progress at `created_at`; and no `/review` comment on the PR was posted at or before the summary (an `issue_comment` run records neither the PR nor the revision it read). Any failed API read or failed condition leaves the summary unbound.

An unbound summary keeps the helper polling. A first summary that rule (b)
cannot bind (for example, because a `/review` preceded it or another
revision's run overlapped it) ends that invocation in the `no_review` kept
skip, never in a verdict for another revision. A producer supporting immutable
publication creates a new record with the `H` marker, which rule (a) accepts.
Do not edit an older bot comment to supply that missing binding.

| Result                                                                   | Action                                                                          |
| ------------------------------------------------------------------------ | ------------------------------------------------------------------------------- |
| Bound comment with `No major issues detected` as a heading or in `<strong>` | Review complete — clean                                                         |
| Bound comment with `Recommended focus areas for review` + hard-blocker label | Review complete — blocking                                                   |
| Bound comment with `Recommended focus areas for review` + advisory labels only | Review complete — clean (advisory only)                                   |
| Bound comment with neither marker                                        | Ambiguous — escalate for human review                                           |
| No bound comment and `elapsed < max_wait`                                | GHA still running — wait `poll_interval` and poll again                         |
| The newest `PR-Agent review` check run on `H` completed `failure`, `timed_out`, `cancelled`, `action_required`, `startup_failure`, or `stale`, and no summary is bound to `H` | **Reviewer failed** — `RESULT=escalate`, `REASON=pr_agent_run_failed`, `reviewer-failed` applied (see below for when) |
| `elapsed >= max_wait` and no bound comment                               | Kept skip — `RESULT=skipped`, `REASON=no_review`, `NO_VERDICT_YET=1`, `DISPLAY_RESULT=no verdict yet (non-blocking skip: no_review)`; reported as No verdict yet, no `reviewer-failed` label (GHA may not have run, e.g., fork PR with no secrets access or PR-Agent unavailable) |

**When a failed PR-Agent run is a failure.** The newest `PR-Agent review` check
run on `H` (latest `started_at`, then highest id) governs; a newer run on `H`
or a summary bound to `H` supersedes an earlier failed one. When the helper did
not post or adopt a `/review` request because a run on `H` was already active,
a failure-type result returns `pr_agent_run_failed` on that poll. When the
helper's own request is outstanding (it posted `/review`, reused a trigger
recorded for `H`, or adopted the recorded request in a re-wait), it keeps
polling until the budget ends, because only a summary bound to `H` or a newer
run on `H` can answer that request; at the budget end a failure-type newest run
on `H` with no bound summary gives `pr_agent_run_failed` instead of the kept
skip. A failed `/review` (`issue_comment`) run on its own is never read as
failure, because its check run sits on the default-branch tip, not on `H`. A
failed read keeps the last successful read; with no successful read there is
no failure signal.

**Trigger reuse.** In a fresh run the helper reuses a recent `/review` comment
inside the reuse window only when the loop's ledger records that comment's id
as a request for the current head; an older revision's `/review` never
suppresses the new request. When the runner re-waits once on the same revision
(Protocol 91 Step 7, `NO_VERDICT_REWAIT=available`), the request the first run
recorded is treated as still pending and nothing is posted, even when its
comment id is empty.

PR-Agent waits for its own budget: 1200 s by default, configurable as
`review.wait_budgets.pr-agent` (see "Reviewer wait budgets and outcome
classes" in
[`../protocols/93-automated-reviewer-loop-protocol.md`](../protocols/93-automated-reviewer-loop-protocol.md#reviewer-wait-budgets-and-outcome-classes-1789)).

The summary comment is the completion signal; the `PR-Agent review` check runs
on `H` are read only to bind a first summary (rule (b)) and to detect a failed
run.

### Step 7.3 — Classify findings

PR-Agent's blocking classification is based on stable body-content markers in its `PR Reviewer Guide` comment:

- `No major issues detected` as a Markdown heading (`### ⚡ No major issues detected`) or in `<strong>` → clean (`RESULT=clean`). The same words on a plain line are prose, not a verdict: with no other marker the comment is ambiguous (`RESULT=escalate`)
- `Recommended focus areas for review` → **may or may not be blocking** (see label check below)
- Neither marker present → ambiguous (`RESULT=escalate`, requires human review)

**Label-based severity check**: PR-Agent emits `Recommended focus areas for review` even for purely advisory findings like `Possible Issue`. The classifier inspects the bold `<strong>` labels inside the section's `<details>` elements:

| Label                          | Blocking?                                                           |
| ------------------------------ | ------------------------------------------------------------------- |
| `Critical`                     | Yes — `RESULT=needs_fixes`                                          |
| `Must Fix`                     | Yes — `RESULT=needs_fixes`                                          |
| `Breaking Change`              | Yes — `RESULT=needs_fixes`                                          |
| `Security Concern`             | Yes — `RESULT=needs_fixes` (security findings require human review) |
| `API Change`                   | Yes — `RESULT=needs_fixes` (compatibility concern)                  |
| `Backward Compatibility`       | Yes — `RESULT=needs_fixes` (compatibility concern)                  |
| `Possible Issue`               | No — `RESULT=clean`                                                 |
| `Edge Case`                    | No — `RESULT=clean` (robustness suggestion)                         |
| `Logic Gap`                    | No — `RESULT=clean` (advisory suggestion)                           |
| `Documentation Inconsistency`  | No — `RESULT=clean` (doc suggestion)                                |
| Any other (unrecognized) label | Yes — `RESULT=needs_fixes` (conservative)                           |
| No `<strong>` labels parsed    | Yes — `RESULT=needs_fixes` (unreadable format)                      |

When `Recommended focus areas for review` is present but contains **only** explicitly-known advisory labels (`Possible Issue`, `Edge Case`, `Logic Gap`, `Documentation Inconsistency`), the classifier returns `clean`. Hard-blocker labels, security labels (`Security Concern`), and compatibility labels (`API Change`, `Backward Compatibility`) always block.

**Ticket-analysis exception (#2064):** Recognized, structurally valid ticket
analysis is informational, including Fully compliant, Partially compliant,
Not compliant and PR Code Verified. Verification requests confined to that
validated section are informational too and permit normal reviewer progression.
A verification request outside it escalates to a human as
`pr_agent_ambiguous_review`. The exception does not certify that an epic is
complete. Unknown status, malformed, duplicate, empty or truncated analysis
still escalates. Unavailable or malformed evidence, code/security findings and
human blockers outside that section retain their existing gates. Reviewer scheduling, head binding, CI,
checkpoints and merge approval are unchanged.

A known requirements heading may contain either requirement bullets or one
explicit negative value (`None`, `No`, `False`, `N/A`, `Not applicable`). A
negative is content, not an empty analysis; mixing it with bullets or repeating
it under the same heading is malformed. A following known heading starts its
own requirements block. Ticket-only verification prose remains informational;
an independent status/control label styled with HTML or Markdown emphasis is
rejected before masking, including when it follows prose in the same bullet.

The template sets `pr_reviewer.require_ticket_analysis_review = false` in
`.pr_agent.toml` to reduce misleading ticket commentary. Ordinary template sync
preview (including dry-run) warns when the selected consumer's setting is absent,
enabled or invalid; only explicit TOML boolean `false` suppresses the warning.
Unusable files or an unavailable TOML parser receive safe repair/inspection
advice. The warning does not change sync exit status, expose configuration values,
copy TOML into the sync plan, or overwrite project-owned settings. Maintainers
may keep their setting: synchronized classifier behavior still applies.

**Classifier-safe fallback**: If an agent cannot read the full PR-Agent comment body
because the runner's classifier or tool policy blocks the structured review text, do
not stop the reviewer loop. Re-run PR-Agent through `pr-review-loop.sh --platform
pr-agent` and consume only the helper's key-value output (`RESULT`, counts, advisory
labels, and possible-issue evaluation). Protocol 93 documents this label-only path;
the full review body should not be required for the agent to decide whether to proceed,
dispatch a fixer, or escalate.

### Fork PR handling

When a PR is opened from a fork, GitHub Actions **does not expose repository secrets** to the workflow. This means `DEEPSEEK_API_KEY` (or the alternative key) is unavailable and the workflow will fail silently — no review is posted. When its wait budget ends, the helper reports the kept No verdict yet skip, `RESULT=skipped` with `REASON=no_review`. This is expected behavior and is not a configuration error.

If fork PRs need automated review, consider using a GitHub App token instead of `GITHUB_TOKEN`.

---

## Enabling Interactive Commands

With the constrained `issue_comment` trigger active, the template default only
runs PR-Agent for the explicit review command:

| Command           | Effect                                 |
| ----------------- | -------------------------------------- |
| `/review`         | Re-run the full code review            |

Downstream repositories may opt into additional PR-Agent commands such as
`/describe`, `/improve`, or `/ask <question>`, but doing so increases
issue-comment fan-out and should be an explicit local decision.

## Migration Notes for Downstream Repositories

The runtime patch preserves the existing triggers, permissions and model keys.
Adopt the shared workflow and launcher together; do not replace the immutable
image with a floating tag without repeating compatibility verification.

- pushing a new commit to a same-repository PR triggers PR-Agent;
- arbitrary human comments do not run PR-Agent;
- `/run-reviewer-loop`, `/run-item`, and `/run-epic` still request PR-Agent when
  the effective review config includes `pr-agent`;
- maintainers can still run PR-Agent manually by posting `/review`;
- downstream projects that want broader automatic PR-Agent behavior must opt in
  by editing `.github/workflows/pr-agent.yml` locally.
