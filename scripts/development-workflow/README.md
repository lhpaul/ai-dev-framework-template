# Development workflow scripts

## Merge-session admission and recovery

After ordinary review/CI/readiness and before any merge-operation audit, hold, bypass, merge or follow-up mutation, follow [Protocol 94 section 3.6](../../docs/workflow/development-workflow/protocols/94-batch-merge-protocol.md#36-merge-session-admission-and-recovery). Freeze the entire selected ordered set in one authoritative owner-bound session; an unaffordable set admits no prefix. Supply the same `--merge-session` to mutating merge/cleanup helpers, and `--operation merge` to operation-owned audit calls. Direct authorized `gh pr merge` commands run through `workflow-merge-budget.py run-step` with their existing argv unchanged. Read-only risk classification remains separate; delegated merge requires the durable session plus all existing gates.

Deferred reports quota/reset, recorded PR states and pending follow-up without operation-owned remote writes; fresh selected PRs stay unmerged, while recovery deferral retains historical merged/uncertain facts. Waiting records a verified queue/auto-merge submission, stops subsequent selected merges and leaves merge-dependent follow-up pending. Interrupted retains completed/uncertain/pending work locally even if every API fails; stop further selected merges and use explicit verified recovery without duplicate submission or uncertain mutation replay. Completed requires all owned planned follow-up independently verified, including tracker and audit. Budget admission grants no risk, checkpoint, admin or deletion authority. Report the session recovery command together with the existing Ground-Truth Completion Verification before claiming a workflow terminal outcome.

Scripts used by the staged AI development workflow. Referenced by `docs/workflow/development-workflow/` and by the Codex skills in `.agents/skills/` and `.codex/skills/`. Run from the repository root.

## PR-Agent publication runtime

`pr-agent-runtime.py` installs the pinned PR-Agent finding-renderer, review-composer and final
GitHub publication hooks before invoking the image's original action runner.
`python3 scripts/development-workflow/pr-agent-runtime.py --image` prints the
image reference without live work. The GitHub workflow supplies its context,
mounts and existing model configuration; do not invoke the live mode on the host.

Oversized review publications prioritize complete original summaries/verdicts
over history, recognized ancillary content and omission notices. Unsafe or
non-retainable content produces a manual-verification diagnostic. Before fitting,
supported closing-tag literals in single- or double-backtick finding code are formatted as
escaped HTML code with equivalent decoded text. Raw HTML outside supported spans
preserves the whole source field. Ordinary within-limit reviews and non-review
limiter behavior remain unchanged. Omission logs contain
reasons/counts; absent state never claims complete history or resolution.

<!-- workflow-shell-contract: bash-zsh -->
```bash
bash scripts/development-workflow/tests/test-pr-agent-runtime.sh
bash scripts/development-workflow/tests/test-pr-agent-runtime.sh --image-smoke
bash scripts/development-workflow/tests/test-pr-agent-inline-code.sh
bash scripts/development-workflow/tests/test-pr-agent-inline-code.sh --image-smoke
```

The image smoke test has networking disabled and mocks final create/readback calls.
It also runs the public predecessor runtime at `e0d16ef7e4ea48e351a071f872b1caf2bd0515cc`
(available locally in Git) against the candidate double-aware guard, without
activating candidate producer code on the trusted base. Ambiguous HTML remains
fail-closed.
It verifies compatibility before any live runner invocation. Consumer sync
includes the launcher alongside the shared PR-Agent workflow. See the
[integration guide](../../docs/workflow/development-workflow/integrations/pr-agent.md#publication-runtime-and-comment-limits)
for image upgrades, omission behavior and reversal/recovery limits.

## Running the test suite

Each script's tests live alongside it in `scripts/development-workflow/tests/` as
`test-<script-name>.sh`. To run the full harness (every `test-*.sh` file in that
directory), expect it to take **more than 2 minutes** as of this writing — invoke
it with a longer explicit timeout, or in the background, rather than relying on
a tool's default foreground command timeout:

<!-- workflow-shell-contract: bash-zsh -->

```bash
( harness_status=0
  for f in scripts/development-workflow/tests/test-*.sh; do
    bash "$f" || { echo "FAILED: $f"; harness_status=1; }
  done
  exit "$harness_status"
)
```

The subshell's exit status reflects the harness as a whole (0 only if every
`test-*.sh` passed) — checking `$?` after the loop, or running it in CI, is
enough to detect a failure even though each script's own PASS/FAIL lines keep
scrolling past. Individual `test-*.sh` files typically run in a few seconds
each and are safe to invoke with a default foreground timeout.

Note that the full harness is lopsided: the `test-pr-review-loop*.sh` suites
together are the largest share of the total wall clock, while the median suite
finishes in a few seconds.

### Iterating on the `test-pr-review-loop*.sh` suites

The `pr-review-loop.sh` harness is ~2,900 assertions split across ten suites
(issue #1876). As one 24k-line file it needed ~17 GB of memory for ShellCheck
to lint, enough to get the smaller runners private repositories use shut down
mid-step. The suites share their preamble through
`tests/lib/pr-review-loop-harness.sh`:

| Suite | Areas |
| ----- | ----- |
| `test-pr-review-loop.sh` | 0a–10b core, 18 suite ergonomics, 1876 split size |
| `test-pr-review-loop-cycles-labels.sh` | 10c cycle limits, 11–12b labels and rate-limit gate |
| `test-pr-review-loop-failure-paths-1.sh` … `-4.sh` | 13 PR #801 failure paths |
| `test-pr-review-loop-release-bugbot.sh` | 14–16 release guard and Bugbot |
| `test-pr-review-loop-pr-agent-coderabbit.sh` | 17 PR-Agent, CodeRabbit, 19, 20, 1648 |
| `test-pr-review-loop-coderabbit-refusal.sh` | 1591 CodeRabbit "Already reviewed the last commit" refusal recovery (slow: real polling sleeps) |
| `test-pr-review-loop-staged-gates.sh` | 1649–1692 expensive gate, ledgers, staging |
| `test-pr-review-loop-no-verdict-yet.sh` | 1789 wait budgets and no-verdict-yet |

Area 13 is still the slow one: about 156 `codex-github-reviewer.sh` invocations
that each really sleep, so each failure-paths suite takes a minute or two while
most of the others take seconds. Each suite accepts `--area`, which filters
that suite's own areas:

<!-- workflow-shell-contract: bash-zsh -->

```bash
# What areas does a suite have?
bash scripts/development-workflow/tests/test-pr-review-loop.sh --list-areas

# Run one area (matches an area number exactly, or any substring of its title)
bash scripts/development-workflow/tests/test-pr-review-loop.sh --area 1
bash scripts/development-workflow/tests/test-pr-review-loop.sh --area haystack
bash scripts/development-workflow/tests/test-pr-review-loop-cycles-labels.sh --area 12b
```

A filtered run still prints the summary and still exits non-zero if anything in
the selected areas failed.

Keep every suite small. `test-pr-review-loop.sh` checks that each suite, and the
shared library, stays at or under 4,000 lines. When a suite gets close, move
areas into a new `test-pr-review-loop-<topic>.sh` that sources the library,
with the same `# covers:` lines as the other suites. Do not raise the cap.

Each suite re-executes itself from a temp-file snapshot. Bash reads a script
incrementally, so editing a suite mid-run used to make the running shell pick
up part of the new text. During the #1531 work that produced a run whose
pass/fail counts matched neither version of the file, with nothing to indicate
it. You can now edit freely while a run is in flight.

### The `test-workflow-portfolio-scan*.sh` suites

`test-workflow-portfolio-scan.py` (the `workflow-portfolio-scan` fixture
proofs) took about 580 seconds locally as one suite, 20 seconds under the
600-second per-suite CI timeout, and timed out on slower runners (#2341). Its
test methods now run across four suites,
`test-workflow-portfolio-scan.sh` and `test-workflow-portfolio-scan-2.sh` …
`-4.sh`, in source order. `tests/lib/workflow-portfolio-scan-parts.sh` lists
which tests each part runs. The `.py` file itself is unchanged, because the
selected-YAML parity fixture pins its line numbers.

Before running, each part checks that every test the `.py` defines (in any
`TestCase` class, as `Class.method`) belongs to exactly one part, and fails
otherwise. So when you add a test, add its name to a part (normally the last) in
the library. `test-workflow-portfolio-scan-partition.sh` proves that check in
both directions in under a second.

### How CI decides which suites to run

`.github/workflows/workflow-tests.yml` does not contain a list of suites. It
asks `select-test-suites.sh` which suites a pull request's changed files
require, and runs those; a nightly scheduled job runs all of them. Adding a new
`test-*.sh` therefore needs no workflow edit — see the section on
[`select-test-suites.sh`](#select-test-suitessh) below for the mapping rules and
for the `# covers:` header a suite uses when its name does not match a script.

### Suites must not assert template-only defaults

These suites run in two very different trees: this template, and every
repository that syncs it. A downstream consumer legitimately replaces the
placeholder `deploy.yml` / `e2e-regression.yml`, declines `pr-policy.yml`, and
configures its own Step 7 reviewers. A suite that asserts this repository's
shipped defaults therefore turns a successful sync into a red required check
(#1631, first hit on the v0.43.0 sync in `mome-cl/mome-platform#2706`).

When an assertion depends on something a consumer may legitimately change,
read the live configuration or skip — do not hard-code the template value:

<!-- workflow-shell-contract: bash-zsh -->

```bash
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$REPO_ROOT/scripts/development-workflow/workflow-lib.sh"

# Assertions about files this template ships as placeholders.
if [ "$(workflow_template_is_template "$REPO_ROOT/.ai-dev-workflow.yaml")" = "true" ]; then
  # ... placeholder-shape assertions ...
fi

# Assertions about a reviewer's companion workflow file.
if workflow_config_review_github_reviewer_configured "pr-agent" \
     "$REPO_ROOT/.ai-dev-workflow.yaml"; then
  # ... pr-agent.yml assertions ...
fi
```

Print an explicit `SKIP: <test name> - <why>` line when an assertion is gated
out, so a consumer reading the job log can tell a skipped check from a check
that never existed. `test-consumer-tree-test-gating.sh` covers both helpers and
asserts the gates stay wired into the suites that need them.

## `select-test-suites.sh`

Resolves which test suites a change set requires, and reports coverage gaps.
Consumed by `.github/workflows/workflow-tests.yml`; also useful locally to run
just the suites your working changes affect.

<!-- workflow-shell-contract: bash-zsh -->

```bash
# Which suites does my branch need?
git diff --name-only origin/develop... \
  | bash scripts/development-workflow/select-test-suites.sh --changed-files -

# Run exactly those suites (exits non-zero if any suite fails)
( set -o pipefail
  git diff --name-only origin/develop... \
    | bash scripts/development-workflow/select-test-suites.sh --changed-files - \
    | { suite_status=0
        while IFS= read -r suite; do
          bash "$suite" || { printf 'FAILED: %s\n' "$suite" >&2; suite_status=1; }
        done
        exit "$suite_status"
      }
)

# Which workflow scripts have no suite at all?
bash scripts/development-workflow/select-test-suites.sh --report-gaps

# Every suite, and the full resolved suite-to-path map
bash scripts/development-workflow/select-test-suites.sh --all
bash scripts/development-workflow/select-test-suites.sh --print-map
```

A suite's coverage is resolved in one of two ways:

1. **`# covers:` header** (authoritative). Declare the paths a suite exercises
   in its first 60 lines. Several lines accumulate, and one line may list
   several space-separated patterns:

   <!-- workflow-shell-contract: bash -->

   ```bash
   #!/usr/bin/env bash
   # test-workflow-hub-pr-auth.sh - workflow-hub product PR auth helper tests.
   # covers: scripts/development-workflow/github-app-token.sh
   # covers: scripts/development-workflow/open-product-pr.sh
   ```

   Use this whenever a suite's name does not match the script it tests, or when
   it tests protocols, docs, git hooks, or other workflow files. The
   declaration sits next to the test, so it cannot drift out of sync the way a
   central mapping file does.

2. **Naming convention** (default when no header is present). `test-<name>.sh`
   covers `scripts/development-workflow/<name>.sh` and `<name>.py`.

In both cases a suite also covers itself and its own fixture directory, so
editing a test always runs it.

Patterns are repository-root-relative: `**` matches across `/`, `*` and `?` do
not. A change to `workflow-lib.sh`, to the selector itself, to the shared
fixtures, or to the workflow file runs every suite rather than a subset.

`--report-gaps` prints two lists and always exits 0 — it is visibility, not a
gate: workflow scripts that no suite covers, and suites that no change set can
select. The second list should stay empty; a suite in it runs only nightly.

## `install-codex-skills.sh`

Installs the repository's bundled Codex skills into the local Codex skill directories by creating symlinks.

What it does:

- Reads repo-discoverable skills and command aliases from `.agents/skills/`
- Keeps legacy canonical skill compatibility from `.codex/skills/`
- Installs into `AGENTS_HOME/skills` if `AGENTS_HOME` is set, otherwise `~/.agents/skills`
- Also installs into `CODEX_HOME/skills` if `CODEX_HOME` is set, otherwise `~/.codex/skills`, for older local setups
- Skips an existing destination if it is not a symlink

Use this when:

- You want to make the template's bundled Codex skills and command-style aliases available in your local Codex environment
- You are testing the workflow skills in a downstream repository created from this template

### `actions-cost-audit.sh`

Summarizes recent GitHub Actions workflow run volume and wall time by workflow
using normal `gh run list` visibility.

Usage:

```bash
./scripts/development-workflow/actions-cost-audit.sh --limit 100
./scripts/development-workflow/actions-cost-audit.sh --repo owner/repo --since 2026-07-01T00:00:00Z
```

What it does:

- Groups recent workflow runs by workflow name
- Reports run count, completed count, incomplete duration count, total wall time,
  average wall time, trigger events, and recent run links
- Prints public/private repository cost-risk framing
- Emits a recommendation worksheet for retrospectives and template-sync reviews

Use this when:

- You want to identify high-volume or high-wall-time workflow defaults without
  billing-admin access
- You are reviewing whether a workflow should be kept, narrowed, made opt-in,
  replaced, disabled, or investigated
- A downstream private repository may inherit template workflows that are
  zero-billable in the public template but expensive after sync

### `reviewer-effectiveness-report.sh`

Read-only report of reviewer-loop effectiveness from persisted history comments.
Supports a single pull request (`--pr`) or a window of the most recent *n* pull
requests (default **20**; pass `--window` to change it — no config or env override).

Usage:

<!-- workflow-shell-contract: bash -->
```bash
bash ./scripts/development-workflow/reviewer-effectiveness-report.sh --pr 1234
bash ./scripts/development-workflow/reviewer-effectiveness-report.sh --window 20 --repo owner/repo
bash ./scripts/development-workflow/reviewer-effectiveness-report.sh --pr 1234 --json
```

The seven measures, three exclusion reasons (`no_history`, `unparseable_history`,
`history_unavailable`), and per-measure `not_recorded` states are documented in
the `--help` output and in issue #1657's spec.

Use this when:

- You need evidence on whether the local reviewer is reducing external review
  cycles, not just whether it ran
- You are deciding whether a strict check earns the right to block

### `add-backlog-item.sh`

Resolves the configured issue tracker destination for backlog creation and can create a GitHub issue when `issue_tracker.provider` maps to GitHub Issues / GitHub Projects.

Usage:

```bash
./scripts/development-workflow/add-backlog-item.sh resolve
./scripts/development-workflow/add-backlog-item.sh create --title "Title" --body "Body"
./scripts/development-workflow/add-backlog-item.sh create --title "Title" --body-file path/to/body.md
```

What it does:

- `resolve` prints `ISSUE_TRACKER_PROVIDER`, `DESTINATION_KIND` (`github`, `linear`, `other`, `none`), and a `CREATE_VIA` hint for agents.
- `create` runs `gh issue create` when the destination kind is `github` (requires authenticated `gh`).
- For Linear or unsupported providers, exits non-zero with guidance so agents follow `docs/workflow/development-workflow/protocols/00-add-backlog-item-protocol.md` instead of guessing.

Use this when:

- An agent needs a deterministic destination check before creating a backlog item.
- You want to create a GitHub issue from a shell environment without manual `gh` typing.

### `workflow-branch-push-guard.sh`

Executes workflow PR branch pushes behind the repository no-force-push policy.
Use normal follow-up commits for published PR branches whenever possible. If a
workflow branch update would rewrite remote history, call this helper with the
canonical repository, full `refs/heads/<branch>` ref, PR number, push mode,
expected remote tip, authorization JSON, and the exact `git push` arguments
after `--`.

The helper permits normal pushes, permits first publication only after a fresh
remote-ref no-match check, and blocks destructive modes unless trusted,
single-use human authorization matches the current repository, PR, branch ref,
action, operator, expected remote tip, and authorized new tip. The authorizer
must be a separate GitHub `User` with repository `admin` permission; the
executing credential cannot self-authorize, and the trusted authorization
comment must include the exact `operator_login` so approval cannot be copied to
another credential. It emits stable
`PUSH_GUARD_RESULT`, `PUSH_GUARD_REASON`, `BRANCH_REF`,
`EXPECTED_REMOTE_TIP`, and `AUTHORIZATION_CONSUMED` fields.

### `batch-merge.sh recheck-remaining`

Refreshes mergeability for the frozen in-scope PR list after a sibling PR has
merged into the target base.

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
bash ./scripts/development-workflow/batch-merge.sh --merge-session "$MERGE_SESSION" recheck-remaining \
  --prs 101,102,103 \
  --after-merged-pr 101 \
  --base develop \
  --approved-unready-prs "$APPROVED_UNREADY_PRS"
```

Protocol 94 is the source of truth for frozen scope, record schema, retry
semantics, observation handling, and exit behavior:
[`94-batch-merge-protocol.md`](../../docs/workflow/development-workflow/protocols/94-batch-merge-protocol.md).

### `template-development-folders.sh`

Template repository only. `--check` names development folders missing from
`template-development-folders.txt`; `--write` appends them (Protocol 05 runs it
before a release). Outside the template, the listed folders are ignored by the
portfolio scan, batch plan, state discovery and issue-number lookup, because
their issue numbers belong to the template (#2308).

### `discover-workflow-state.sh`

Prints a compact snapshot of the repository's workflow-related state.

What it does:

- Shows `git status --short --branch`
- Lists workflow branches (`spec/`, `implementation-plan/`, `feature/`, `feat/`, `refactor/`, `fix/`, `hotfix/`, `release/`)
- Lists active git worktrees
- Lists directories under `docs/specs/developments/` if they exist
- Lists open pull requests, labels, and check summaries when `gh` is available
- With `--repo-root <path>`, inspects that repository and names the issue tracker provider from its config

Use this when:

- You want a quick view of what work is already in progress
- The orchestrator needs a deterministic summary before choosing the next stage

### `component-release-target.sh`

Resolves the canonical release target before a single-repo or workflow-hub
component release mutates changelog entries, branches, tags, release evidence,
or tracker state.

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/component-release-target.sh --json
./scripts/development-workflow/component-release-target.sh --repo mobile-app --json
```

What it does:

- Emits `component_release_target.v1` in shell or JSON form.
- Reports one routing outcome, `mutation_allowed`, artifact owners,
  `release_correlation_key`, and `contract_revision`.
- Fails closed for missing, multiple, unknown, ambiguous, invalid, unavailable,
  or unsupported component release targets before mutation.
- Uses the canonical component release contract documented in
  `docs/workflow/development-workflow/repository-modes.md`.

### `component-release-evidence.sh`

Renders deterministic component release evidence from an independent target
binding and rejects mismatched repository identity, artifact owners,
`release_correlation_key`, or `contract_revision`. Field-level trust classes
and consumer duties are documented in
[`docs/workflow/development-workflow/component-release-evidence-contract.md`](../../docs/workflow/development-workflow/component-release-evidence-contract.md).

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/component-release-evidence.sh \
  --target-file /tmp/component-release-target.json \
  --binding-file /tmp/component-release-target.json \
  --release-branch mobile-app/release/v1.2.3 \
  --release-outcome pending \
  --ci-outcome pending \
  --deployment-outcome pending \
  --cleanup-outcome not_started \
  --hub-tracker-ref "#123" \
  --output /tmp/component-release-evidence.json

# After the product release completes, re-render with bound tag/version
# (required before delivery-bundle-manifest.sh update-component):
./scripts/development-workflow/component-release-evidence.sh \
  --target-file /tmp/component-release-target.json \
  --binding-file /tmp/component-release-target.json \
  --release-branch mobile-app/release/v1.2.3 \
  --release-outcome completed \
  --ci-outcome passed \
  --deployment-outcome recorded \
  --cleanup-outcome complete \
  --hub-tracker-ref "#123" \
  --component-tag mobile-v1.2.3 \
  --component-version 1.2.3 \
  --output /tmp/component-release-evidence.json
```

### `multi-repo-release-assurance.sh`

Validates deterministic workflow-hub adoption fixtures before a
multi-repository release is treated as adopted. Scenario evidence is classified
as `trust_class: attestation` (`TRUST_CLASS=attestation` in key-value output);
see
[`docs/workflow/development-workflow/component-release-evidence-contract.md`](../../docs/workflow/development-workflow/component-release-evidence-contract.md).

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/tests/setup-multi-repo-release-assurance-fixture.sh \
  --output-dir /tmp/multi-repo-release-assurance \
  --json > /tmp/multi-repo-release-assurance-fixtures.json &&

./scripts/development-workflow/multi-repo-release-assurance.sh \
  --fixture-dir /tmp/multi-repo-release-assurance/valid \
  --json
```

What it does:

- Emits `multi_repo_release_assurance.v1`.
- Emits `trust_class: attestation` / `TRUST_CLASS=attestation` so operators know
  scenario evidence is self-attested, not verified against a producer record.
- Reads explicit fixture directories containing scenario inputs and historical
  before/after baselines.
- Writes JSON to stdout; redirect it to the release runbook or self-review
  evidence path chosen by the operator.
- Aggregates scenario outcomes into `adoption_status` using the canonical
  contract in
  `docs/workflow/development-workflow/multi-repo-release-adoption.md`.
- Compares hub-owned and product-owned historical no-rewrite baselines.
- Emits `owner_actions[]` and `required_next_action` for release runbook
  evidence.

Run focused coverage with:

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/tests/test-multi-repo-release-assurance.sh
```

### `delivery-bundle-manifest.sh`

Creates and updates hub-owned delivery bundle manifests that compose
independently released product components into one customer-facing delivery.
`update-component` requires `--component-version` and require-and-matches it
against the evidence file. Trust duties are documented in
[`docs/workflow/development-workflow/component-release-evidence-contract.md`](../../docs/workflow/development-workflow/component-release-evidence-contract.md).

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/delivery-bundle-manifest.sh create \
  --manifest /tmp/delivery-bundle.json \
  --bundle-key mobile-web-july-delivery \
  --title "Mobile and Web July delivery" \
  --purpose "Coordinated customer-facing delivery" \
  --parent-ref "#1352" \
  --component mobile-app \
  --component web-app \
  --child-item "#1356" \
  --finalization-owner "@workflow-operator" \
  --json

./scripts/development-workflow/delivery-bundle-manifest.sh update-component \
  --manifest /tmp/delivery-bundle.json \
  --bundle-key mobile-web-july-delivery \
  --expected-revision 1 \
  --component-key mobile-app \
  --evidence-file /tmp/component-release-evidence.json \
  --component-tag mobile-v1.4.0 \
  --component-version 1.4.0 \
  --source-pr 1411 \
  --release-pr 1501 \
  --hub-tracker-reconciliation-outcome complete \
  --child-item "#1356" \
  --child-release-state merged \
  --json

./scripts/development-workflow/delivery-bundle-manifest.sh add-component \
  --manifest /tmp/delivery-bundle.json \
  --bundle-key mobile-web-july-delivery \
  --expected-revision 2 \
  --component-key web-app \
  --json

./scripts/development-workflow/delivery-bundle-manifest.sh remove-component \
  --manifest /tmp/delivery-bundle.json \
  --bundle-key mobile-web-july-delivery \
  --expected-revision 3 \
  --component-key web-app \
  --reason "Moved to a later delivery" \
  --json

./scripts/development-workflow/delivery-bundle-manifest.sh inspect \
  --manifest /tmp/delivery-bundle.json \
  --bundle-key mobile-web-july-delivery \
  --json

./scripts/development-workflow/delivery-bundle-manifest.sh finalize \
  --manifest /tmp/delivery-bundle.json \
  --bundle-key mobile-web-july-delivery \
  --expected-revision 4 \
  --json
```

| Subcommand | Required flags beyond `--manifest` and `--bundle-key` |
| --- | --- |
| `create` | `--title`, `--purpose`, `--parent-ref`, `--component`, `--finalization-owner` |
| `add-component` | `--expected-revision`, `--component-key` |
| `update-component` | `--expected-revision`, `--component-key`, `--evidence-file`, `--component-tag`, `--component-version`, `--source-pr`, `--release-pr`, `--child-item`, `--child-release-state` |
| `remove-component` | `--expected-revision`, `--component-key`, `--reason` |
| `inspect` | none |
| `finalize` | `--expected-revision` |

What it does:

- Emits and validates `delivery_bundle_manifest.v1`.
- Requires both `--manifest` and immutable `--bundle-key` so a temporary file
  path is never the only delivery identity.
- Preserves component release evidence and records stable identity fields,
  component tags, PR references, release outcomes, cleanup outcomes, hub
  tracker reconciliation, child release state, readiness, and audit events in
  the hub manifest.
- Uses a manifest lock, expected-revision checks, staged JSON validation, and
  atomic replacement for accepted mutations.
- Records lock owner metadata in `<manifest>.lock/owner.json`; if a process is
  killed mid-mutation, inspect that file and remove the lock directory only
  after confirming the owner process is no longer active.
- Fails closed with stable `ERROR_CODE=<code>` stderr for stale revisions,
  conflicting evidence, malformed JSON, missing component tags, incomplete
  evidence, and blocked finalization outcomes.
- Finalizes only when every declared current component is complete and never
  creates a shared suite version or shared release branch.

### `component-milestone-reconciliation.sh`

Reconciles hub-owned component release status after component evidence and,
when present, delivery bundle evidence are available. Hub-path callers must
supply `--hub-tracker-reconciliation-outcome` and `--child-release-state` as
flags (never from the evidence file). See
[`docs/workflow/development-workflow/component-release-evidence-contract.md`](../../docs/workflow/development-workflow/component-release-evidence-contract.md).

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/component-milestone-reconciliation.sh inspect-component \
  --issue 1358 \
  --target-kind component_child \
  --product-repo mobile-app \
  --component-tag mobile-v1.4.0 \
  --evidence-file /tmp/component-release-evidence.json \
  --hub-tracker-reconciliation-outcome complete \
  --child-release-state released \
  --json

./scripts/development-workflow/component-milestone-reconciliation.sh apply-component \
  --issue 1358 \
  --target-kind component_child \
  --product-repo mobile-app \
  --component-tag mobile-v1.4.0 \
  --evidence-file /tmp/component-release-evidence.json \
  --hub-tracker-reconciliation-outcome complete \
  --child-release-state released \
  --json

./scripts/development-workflow/component-milestone-reconciliation.sh inspect-parent \
  --parent-issue 1352 \
  --delivery-manifest /tmp/delivery-bundle.json \
  --require-finalized \
  --json

./scripts/development-workflow/component-milestone-reconciliation.sh apply-parent \
  --parent-issue 1352 \
  --delivery-manifest /tmp/delivery-bundle.json \
  --require-finalized \
  --json
```

What it does:

- Emits `component_milestone_reconciliation.v1`.
- In `workflow_hub` mode, creates or reuses a namespaced component milestone
  titled `<product-repo>@<component-tag>` and assigns it only to the matching
  component child issue after complete matching `component_release_evidence.v1`.
- Rejects `parent_epic` and `delivery_bundle` milestone writes before any
  GitHub mutation.
- Reports parent release states from `delivery_bundle_manifest.v1` as
  `not_released`, `partially_released`, `blocked`, or `released`.
- Persists parent `release_status` and an audit event in the delivery bundle
  manifest only when finalized bundle evidence allows `parent_released`.
- Preserves non-hub compatibility with the existing plain `vX.Y.Z` milestone
  path via `--mode single_repo --version <version>`.

### `check-workflow-branch.sh`

Checks whether a specific workflow branch already exists locally, remotely, or in an active worktree.

Usage:

```bash
./scripts/development-workflow/check-workflow-branch.sh <branch-name>
```

What it does:

- Reports matching local branches
- Reports matching remote branches
- Reports matching worktrees
- Exits with status `0` if the branch exists anywhere
- Exits with status `1` if the branch is missing

Use this when:

- The orchestrator needs to verify whether a workflow item has already been started
- You want to avoid re-dispatching work for an item that already has a branch or worktree

### validate-workflow-branch-name.sh

Validates a tracked workflow branch name before branch creation or push.

It accepts supported workflow prefixes with bare numeric tracker identifiers and
rejects #, ?, ^, ~, :, backslash, and spaces with a compliant replacement
example. It does not replace Git ref-format validation; it enforces the
repository workflow convention before guarded creation and PR paths continue.

New branches use `feature/`. A new `feat/` name exits `2` and names `feature/`;
`--existing` accepts `feat/` for a branch that already exists.
`validate-branch-reuse.sh` and `run-nested-artifact-guard.sh` pass it after
confirming the branch exists, and report their own verification failure when a
ref cannot be read.

### `run-nested-artifact-guard.sh`

Prevents nested or spawned agents from silently creating duplicate issue-scoped
workflow artifacts or opening PRs against an unapproved base.

Usage:

```bash
./scripts/development-workflow/run-nested-artifact-guard.sh \
  --mode pre-create \
  --issue 1200 \
  --expected-branch feature/1200-example \
  --approved-base develop \
  --repo-root "$(pwd)"
```

What it does:

- Scans registered worktrees, local branches, remote branches, and open PRs.
- Treats the expected branch or expected worktree as canonical.
- Compares non-PR artifacts against the expected workflow stage so merged
  prior-stage `spec/*`, `implementation-plan/*`, or `hotfix/*` branches do not
  block the next legitimate stage.
- Reports duplicate issue-scoped artifacts as `RESULT=blocked_duplicate`.
- Reports wrong-base open PRs as `RESULT=wrong_base`.
- Reports parent audit forks as `RESULT=unexpected_fork`.
- Reports missing parent-approved base context as `RESULT=missing_base` in all
  modes, including `audit`.
- Reports scan failures as `RESULT=scan_failed` instead of assuming clean.
- Uses `--repo-root` to choose which repository owns the artifacts being
  scanned; in `workflow_hub` mode, product implementation artifacts must scan
  the selected product checkout rather than the hub checkout.

Use this when:

- A parent runner is about to dispatch a child agent that may create a branch.
- A stage agent is about to open or ready a workflow PR.
- A parent runner is auditing in-scope forks before dispatch or after a child
  returns control.
- A deliberate split needs explicit `--allow-split true` approval with the
  approved base recorded in the parent summary.

### `pr-ownership-guard.sh`

Refuses a PR mutation by number unless the PR belongs to the expected branch
(issue #1444). `gh pr edit`, `gh pr comment`, `gh pr ready`, `gh pr close`, and
label changes accept any PR number, so under parallel waves a transposed digit
silently mutates a sibling's PR.

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
./scripts/development-workflow/pr-ownership-guard.sh --pr "$PR_NUMBER" \
  --expected-branch "fix/1444-example" || exit 1
gh pr edit "$PR_NUMBER" --body-file "$PRIVATE_SCRATCH_DIR/pr-body-1444-$$.md"
```

What it does:

- Resolves the PR's `headRefName`, head repository, and `isCrossRepository`
  with one read-only `gh pr view` call. Ownership is branch **and** head
  repository: a cross-repository (fork) PR is refused (`MISMATCH=head_repository`)
  even when its branch name matches, unless `--expected-head-repo owner/name`
  names that fork.
- Defaults `--expected-branch` to the branch checked out in `--repo-root`
  (default: the current directory); pass it explicitly when the caller is not
  inside the item worktree. `--repo owner/name` is passed through to `gh`.
- Exits `0` with `RESULT=owned` on a match, `1` with `RESULT=not_owned` on a
  mismatch (`MISMATCH=branch` or `MISMATCH=head_repository`, including a
  same-repository PR whose head is not the target repository: `--repo`, else
  `GH_REPO`, else the `--repo-root` GitHub origin), `3` with
  `RESULT=pr_unresolved` when `gh` or `jq` is missing, `gh` fails or times out,
  or the response lacks the head branch, the cross-repository flag, or a valid
  head repository, `4` with `RESULT=branch_unknown` when the
  default expectation cannot be read (detached HEAD or not a checkout), and `2`
  on usage errors. Every non-zero exit is a stop before mutation.

### `model-used-section.py`

Renders, adds and reads the `## Model Used` section of an implementation PR
body (#2111). The format and the rules for choosing values are in
[`model-used-section.md`](../../docs/workflow/development-workflow/model-used-section.md).
Standard library only; run it as `python3 -I -B`.

- `render --stage S --runner R --how-known reported|configured|unknown
  [--model M] [--effort E] [--reason T]` prints a new section.
- `add --body-file PATH|-` prints the body with the entry added;
  `add --pr N --expected-branch B [--repo OWNER/NAME]` updates a live PR body,
  runs `pr-ownership-guard.sh`, and checks the PR's edit history so a
  concurrent edit is repaired once or reported as `conflict`. Results go to
  stderr as `MODEL_USED_RESULT=` and `MODEL_USED_REASON=`; exits are `0`
  success, `2` usage, `3` unreadable, `4` `gh` failure, `5` ownership refused,
  `6` conflict.
- `read --body-file PATH|- | --pr N [--repo OWNER/NAME]` prints
  `{"result","reason","entries"}` as JSON.

Tests: `tests/test-model-used-section.sh` (stub `gh` in
`tests/lib/model-used-gh-stub.py`; no GitHub call).

### `item-completion-self-check.sh`

Builds the mandatory ground-truth verification section for Work Item Runner and
batch terminal reports.

Usage:

```bash
./scripts/development-workflow/item-completion-self-check.sh \
  --issue 1202 \
  --branch feature/1202-example \
  --stage implementation \
  --worktree-path "$(pwd)" \
  --pr 123 \
  --expected-base develop \
  --expected-label ready-for-human-review \
  --expected-label ready-for-regression \
  --forbid-label needs-fixes \
  --require-review-summary true \
  --require-review-threads true
```

What it does:

- Prints a Markdown section headed `## Ground-Truth Completion Verification`.
- Verifies current branch, HEAD, worktree path, workspace cleanliness, and
  `git worktree list` evidence.
- With `--pr` and `--expected-base`, a checkout that has returned to the base
  passes `repository.branch` and `workspace.worktrees`: either the base branch
  is checked out, or (#1846) the PR is merged and a detached HEAD equals or
  descends from the base tip (`refs/heads/<base>`, else
  `refs/remotes/origin/<base>`) — the state `post-merge-cleanup.sh` leaves in
  the caller's own worktree. A detached HEAD for an unmerged PR, behind the
  base, or with an unreadable PR state stays a discrepancy.
- When `--pr` is supplied, verifies live PR head/base, draft state, labels,
  changed files, CI rollup, reviewer-loop summary, and optionally review
  threads.
- Reads tracker status via `workflow-lib.sh` when tracker evidence is required
  or expected.
- Records external runtime/browser/database claims through explicit
  `--claim <name|required|evidence>` records.
- Records each filed follow-up issue's disposition through repeatable
  `--followup <issue|LINEAR-ID>=<fixed|deferred>` (#1331, Linear IDs such as
  `LEA-123` #2221): `deferred` issues must be open and not closed by the PR body;
  `fixed` issues are listed as eligible to close. A deferred Linear follow-up
  also needs `--followup-observed-state <LINEAR-ID>=<status>` read through the
  Linear MCP: only a recognized open status verifies it, a terminal one is a
  `discrepancy`, and a missing or unrecognized one is `unavailable_required`.
- Exits non-zero for any `discrepancy` or `unavailable_required` result.

Use this when:

- A Work Item Runner is about to report an item as ready, done, blocked,
  escalated, waiting on a human, waiting on merge, or cleanup complete.
- A Portfolio Orchestrator needs item-level evidence before accepting a batch
  item as terminal.

### `pr-ci-loop.sh`

Polls GitHub status checks for a PR until they are green, failing, or timed out.

Usage:

```bash
./scripts/development-workflow/pr-ci-loop.sh <pr-number> [--poll-interval 60] [--max-wait 1800]
```

What it does:

- Reads the PR's `statusCheckRollup` via `gh`
- Judges only the latest run per check: the rollup keeps superseded runs, so it
  collapses them first with `normalize_status_check_rollup` (`workflow-lib.sh`),
  the one deduplication every rollup consumer shares (issue #1559)
- Reports a stable `RESULT=green|red|timeout`
- Emits parseable `key=value` lines for failing and pending checks

Use this when:

- A stage has opened a PR and needs to wait for CI before signaling readiness
- The orchestrator is resuming a partially completed PR

### `pr-review-loop.sh`

Runs one or more automated PR review platforms in order, then classifies findings into blocking vs suggestion.

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
bash ./scripts/development-workflow/pr-review-loop.sh <pr-number> [--branch feature/my-branch] [--platform greptile] [--platform devin] [--platform coderabbit] [--platform coderabbit-cli]
```

Pass `--branch` whenever the item branch is known. Every run first verifies
that the PR belongs to `--branch` — or, without it, to the workflow branch
checked out in `--repo-root` or the working directory — and otherwise stops
with `RESULT=escalate` (`REASON=pr_ownership_branch_required`,
`pr_ownership_mismatch`, or `pr_ownership_unverified`) before touching the PR
(issue #1444).

What it does:

- Evaluates configured draft and ready GitHub review platforms sequentially
- Runs the platform adapter for each supported platform
- Stops on the first platform that reports blocking findings or escalation
- Reports a stable aggregate `RESULT=clean|needs_fixes|escalate|skipped`
- Emits ordered per-platform `PLATFORM_<n>_*` records plus the matching compatibility fixer
- Supports `coderabbit` for the CodeRabbit GitHub App and `coderabbit-cli` for
  the local CodeRabbit CLI; unavailable CLI/auth/rate-limit states are reported
  as skipped or escalated evidence, not as a fresh clean review
- If no GitHub reviewers are configured, reports `RESULT=skipped`

Use this when:

- A stage has pushed to a PR branch and must resolve automated review before requesting human review
- The orchestrator is resuming a PR after a prior push or interruption
- More than one automated reviewer is configured for a repository

### `run-advisory-checks.sh`

Optional project extension point invoked by `pr-review-loop.sh` after platform
review aggregation and before the final reviewer-loop summary is posted.

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/run-advisory-checks.sh <pr-number>
```

What it does by default:

- Exits successfully and emits no stdout.
- Defines the stable customization point for downstream projects that want to
  append diff-scoped informational checks to the reviewer-loop summary.
- Receives exactly one positional argument: the pull request number currently
  being reviewed.

Customization contract:

- Write a complete Markdown-ready advisory section to stdout when there is
  useful informational output, including the section heading. Example:

  <!-- workflow-shell-contract: bash-zsh -->
  ```bash
  printf '\n\n**Advisory checks** _(informational - never blocks merge)_\n'
  printf -- '- Dead exports: none found\n'
  ```

- Keep diagnostics on stderr. `pr-review-loop.sh` suppresses extension stderr in
  the summary.
- The extension is advisory-only. Its output, failure, or absence never changes
  `RESULT`, blocker counts, readiness labels, or the reviewer-loop exit status.
- Missing PR context, a missing script, or empty stdout produces no summary
  section.

### `workflow-next-action.sh`

Classifies the next deterministic workflow action for a branch, PR, or development folder.

Usage:

```bash
./scripts/development-workflow/workflow-next-action.sh --branch feature/my-branch
./scripts/development-workflow/workflow-next-action.sh --pr 42
./scripts/development-workflow/workflow-next-action.sh --development docs/specs/developments/20260307120000_my-feature
```

What it does:

- Detects whether a branch still needs reviewer-gate work or PR readiness work
- Detects whether a PR is waiting on fixes or on human review
- With `--repo-root <path>`, classifies work in that repository and reads the item Type with its tracker config
- For `--development`: derives workflow status from repo state (presence of implementation plan file, feature branch) so the **issue tracker remains the source of truth**; no `**Status**` line in the spec is required. Outputs `LINEAR_ISSUE` when the spec has `**Linear Issue**: <id>` (note the space after the colon) for orchestrator use. Runs `git fetch --prune origin` unless `WORKFLOW_SKIP_FETCH` is set (e.g. run one fetch before looping over many development folders); if fetch fails, a warning is printed to stderr and refs may be stale. Without an issue tracker, items that were merged and had their branch deleted can appear as Plan Ready; prefer filtering by tracker status when available. The `--development` branch-detection logic has no automated tests; edge cases (slugs with regex metacharacters, Linear-prefixed branch names) should be validated manually when changing that path.

Use this when:

- The orchestrator needs to resume work after an interrupted run
- A stage-specific agent needs to determine whether work is still in-progress or already waiting on a human

For resume behavior, run `workflow-next-action.sh` with `--branch`, `--pr`, or `--development`; it reports the next deterministic action for a partially completed run.

### `workflow-batch-plan.sh`

Classifies development folders into batch-planning candidates for the batch orchestrator.

Usage:

```bash
./scripts/development-workflow/workflow-batch-plan.sh
./scripts/development-workflow/workflow-batch-plan.sh docs/specs/developments/20260307120000_my-feature
```

What it does:

- Scans one or more development folders
- Uses `workflow-next-action.sh --development` to derive the next deterministic action
- Emits stable `key=value` records including `BATCH_HINT` and `PARALLEL_SAFE`
- With `--repo-root <path>`, scans that repository and reads tracker Status and Type with its tracker config

Use this when:

- The batch orchestrator needs a deterministic first-pass list of development-folder candidates
- You want to separate portfolio-level batch planning from single-item orchestration

### `workflow-batch-overlap.sh`

Classifies concrete, suspected, and non-actionable implementation overlap for
multi-item batch proposals from a provider-neutral item snapshot.

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/workflow-batch-overlap.sh --input batch-items.json --json
```

Input items include `id`, current tracker `title` and `brief`, plan-derived
`fileSet`, `priority`, `createdAt`, and `nextAction`. Optional JSONL decision
records can authorize `allow_parallel` only for a suspected pair when the batch
fingerprint, pair ID, and evidence hash match the current proposal.

What it does:

- Preserves exact plan file-set intersections as concrete overlap
- Extracts explicit file, route, function, and module/helper/script targets from
  planless item briefs
- Serializes concrete overlaps and unconfirmed suspected overlaps by default
- Emits stable pair IDs, evidence hashes, accepted/stale decisions, and
  transitive serial groups

Use this when:

- Protocol 90 needs to evaluate implementation overlap before assigning
  multiple planless or mixed-evidence items to parallel lanes

### `workflow-batch-lanes.sh`

Assigns stage lanes and `proposed` vs `held` dispatch status for portfolio batch
proposals. Consumes `workflow-batch-plan.sh` output (or `--scan`) and can apply
serial groups from `workflow-batch-overlap.sh`.

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/workflow-batch-plan.sh | ./scripts/development-workflow/workflow-batch-lanes.sh
./scripts/development-workflow/workflow-batch-lanes.sh --scan
./scripts/development-workflow/workflow-batch-lanes.sh --overlap-input batch-items.json < batch-plan-output.txt
```

What it does:

- Applies `max_concurrent_by_stage` caps (default: unlimited spec/plan/review, implementation `1`)
- Emits `STAGE_LANE`, `DISPATCH`, `HOLD_REASON`, and `HELD_SUMMARY` per item
- Honors `LOCAL_RUNTIME=exclusive` holds when multiple implementation items would contend
- Holds lower-priority members of classifier serial groups until the prior item
  merges into the approved base

Use this when:

- Protocol 90 Step 3 needs deterministic lane assignments before dispatch

### Workflow hub product repository commands

These commands run only when `.ai-dev-workflow.yaml` resolves to
`mode: workflow_hub`. They use the shared repository-context resolver, support
`--repo <name>` for one configured product repository and `--all` for every
configured product repository, and fail before checkout inspection when the
current repository is not a workflow hub.

#### `hub-status.sh`

Inspects local product repository checkouts without modifying them.

Usage:

```bash
./scripts/development-workflow/hub-status.sh --repo mobile-app
./scripts/development-workflow/hub-status.sh --all
```

What it reports:

- Product repository name and local checkout path
- Current branch when the checkout exists
- `clean`, `dirty`, `missing_path`, `missing_checkout`, or `failed` status
- Origin remote visibility
- A final categorized summary across all selected repositories

Use this before routing implementation work from a workflow hub to confirm that
the selected checkout exists and that dirty state is visible.

### Workflow hub smoke fixture

Run the non-secret workflow-hub smoke fixture with:

```bash
bash scripts/development-workflow/tests/test-workflow-hub-smoke-fixtures.sh
```

The harness copies the committed seed under
`scripts/development-workflow/tests/fixtures/workflow-hub-smoke/` into a
temporary hub checkout, creates two dummy product repositories, and validates
configuration parsing, local checkout resolution, product status/sync commands,
product PR dry-run routing, mode-scope classification, and single-repository
regression behavior. It never needs private product repositories or live GitHub
App credentials by default.

Optional live GitHub App validation is separate and must be requested with
`--live-github-app` plus operator-supplied safe-test repository environment
variables. Do not wire the live path into default CI.

### `select-sync-manifest-entries.py`

Selects `sync-manifest.yaml` entries for a repository role before sync-template
compares or applies files.

Usage:

```bash
python3 scripts/development-workflow/select-sync-manifest-entries.py \
  --manifest sync-manifest.yaml \
  --role workflow_hub
```

What it does:

- Validates declared `mode_scope` values.
- Selects all entries for `single_repo` compatibility.
- Selects `shared` plus `hub_only` for `workflow_hub`.
- Selects `shared` plus `product_repo_injection` for `product_repo`.
- Prints selected and skipped entries with stable `KEY=value` output for tests
  and sync-template summaries.
- Fails closed on unknown roles, missing entry scopes, and unknown scope values
  before any file mutation path can proceed.

Run focused coverage with:

```bash
bash scripts/development-workflow/tests/test-sync-template-mode-scopes.sh
```

### `check-sync-manifest-coverage.py`

Reports files that synced test suites read but `sync-manifest.yaml` does not
ship, and checks a downstream checkout for the manifest's `required_additions`
(#1874). Sync-template Step 0.5 runs it from the template source; the template's
own CI runs it through its test suite so the manifest cannot fall behind a new
test.

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
# Template: every file a synced suite reads must be shipped, project-owned, or exempt.
python3 scripts/development-workflow/check-sync-manifest-coverage.py \
  --repo-root . --role single_repo

# Consumer pre-flight: also report additive updates project-owned files still need.
python3 <template>/scripts/development-workflow/check-sync-manifest-coverage.py \
  --repo-root <template> --role single_repo --consumer-root .
```

What it does:

- Scans the suites the role receives for repository paths they read, resolving
  `VAR="$REPO_ROOT/dir"` assignments and Python `ROOT / "a" / "b"` joins, and
  counting `# covers:` declarations. Other comment lines and JSON key values
  (`"path": "..."`) are skipped.
- Prints `UNCOVERED`, `PROJECT_OWNED`, and `EXEMPT` lines (`--show-covered`
  adds `COVERED`). Exemptions come from the manifest's
  `sync_coverage_exemptions`, each with a reason.
- A `required_additions` entry can opt into `yaml_list_path: guardrails.stop_conditions` for exact list membership. Missing files or undeclared lists are not applicable; malformed, unreadable, duplicate or wrong-type consumer YAML emits a sanitized diagnostic gap and exits 2. Retain any uncovered or missing findings printed before that error.
- With `--consumer-root`, prints `REQUIRED_ADDITION_MISSING`, `_PRESENT`, or
  `_NOT_APPLICABLE` for each `required_additions` entry.
- Exits `0` when clean, `1` on any uncovered path or missing required
  addition, and `2` when the manifest or tracked file list cannot be read.

Run focused coverage with:

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/tests/test-check-sync-manifest-coverage.sh
```

#### `hub-sync-product-repos.sh`

Safely prepares clean product repository checkouts.

Usage:

```bash
./scripts/development-workflow/hub-sync-product-repos.sh --repo mobile-app
./scripts/development-workflow/hub-sync-product-repos.sh --all
./scripts/development-workflow/hub-sync-product-repos.sh --repo mobile-app --bootstrap-local-path --yes
```

What it does:

- Refuses dirty checkouts before fetch or fast-forward work
- Fetches the configured default branch and fast-forwards only when local state
  is not ahead of origin
- Blocks ahead-only or diverged checkouts instead of rebasing, stashing,
  resetting, force-updating, or pushing
- Reports partial success and blocked or failed repositories in the final
  summary
- Writes a missing local path to `.ai-dev-workflow.local.yaml` only when
  `--bootstrap-local-path` is set and the operator confirms the prompt, or when
  `--yes` is also supplied

#### `hub-preflight-product-repos.sh`

Bootstrap workflow readiness labels and validate CI policy on product GitHub
repositories before delegated orchestration.

Usage:

```bash
./scripts/development-workflow/hub-preflight-product-repos.sh --repo mobile-app
./scripts/development-workflow/hub-preflight-product-repos.sh --all
./scripts/development-workflow/hub-preflight-product-repos.sh --all --labels-only
```

What it does:

- Creates missing operational labels (`ready-for-human-review`, `needs-fixes`,
  `ready-for-regression`, `human-checkpoint-required`) on each configured product
  GitHub repository
- Probes GitHub Actions workflow count when `ci_policy` is `required` (default)
- Passes when `ci_policy: none` is declared for repositories without CI workflows
- Requires `gh` authentication for remote inspection

#### `scope-residual-gate.sh`

Classifies broad-scope sweep, batch, helper-extraction, and
pattern-completeness items and validates structured residual evidence before
workflow readiness.

Usage:

```bash
./scripts/development-workflow/scope-residual-gate.sh classify \
  --issue-title "Clean 127 console.log occurrences across apps/admin"

./scripts/development-workflow/scope-residual-gate.sh verify \
  --issue-title "Clean 127 console.log occurrences across apps/admin" \
  --evidence /tmp/residual-evidence.json
```

The helper is read-only. `classify` emits `RESULT=requires_verification` for
applicable scopes and `RESULT=not_applicable` otherwise. `verify` emits
`RESULT=pass|block|escalate|not_applicable`. Both modes emit
`SCOPE_CLASSIFICATION`, `RESIDUAL_GROUPS`, `FOLLOW_UPS`, and `SUMMARY` fields,
and never update labels, trackers, comments, PRs, branches, or issues.

#### `hub-list-prs.sh`

Lists open pull requests for selected product repositories without modifying
remote state.

Usage:

```bash
./scripts/development-workflow/hub-list-prs.sh --repo mobile-app
./scripts/development-workflow/hub-list-prs.sh --all
```

The command resolves `github_repo` directly, or derives `owner/repo` from
GitHub-form `git_url` values such as `git@github.com:owner/repo.git` and
`https://github.com/owner/repo.git`. If no GitHub repository slug can be
resolved, it fails for that product repository instead of falling back to the
workflow hub repository.


### `workflow-risk-paths.py`

Read-only configuration/matching helper used by `run-epic-risk-classifier.sh`.
It reads normalized classifier JSON from stdin and returns an object with
`matches`, keyed by changed path. Each match records the highest project risk
and all applicable reasons. A missing or empty map returns no matches; invalid
configuration or path evidence exits nonzero without a risk verdict. The
classifier rebuilds this internal evidence even in `--input` mode, then applies
its own built-in categories, immutable sensitive/tooling floors and PR gates.

Arguments are `--repo-root <project-policy-root>` and optional
`--product-repo <stable-product-name>`. Policy comes only from the shared
`.ai-dev-workflow.yaml`, using the same dependency-free strict framework YAML
reader as selected-source validation and modern review. Hub product rules are selected in the hub's shared product entry;
they do not require a local product checkout or inherit the hub's map.

See [Project Path Risk Maps](../../docs/workflow/development-workflow/guardrails.md#project-path-risk-maps)
for rule shape, full-path glob grammar, precedence, project selection and
configuration-error repair. Public classifier CLI/result keys remain unchanged.
Ordinary release-named docs no longer trigger a release-tooling floor. Missing
changed-file evidence still yields High risk, governed by the existing ceiling.

**Plan path extraction (`--plan-paths`, #1449).** With `--plan-paths`, the
helper instead reads an implementation plan from the required
`--plan-file <path>` (never stdin) and prints `{"paths": [...]}`: the
repository-relative paths the plan names anywhere in the document (code spans,
plain text, Markdown link targets and fenced blocks read as plain text), in
first-occurrence order. `--repo-root` stays required because some rules check
whether a path exists. The optional `--plan-path <repo-relative plan path>`
resolves relative link targets. `--plan-file` and `--plan-path` are accepted
only with `--plan-paths`; a missing or unreadable plan file, or an invalid
`--plan-path`, exits `2`. The extraction is syntactic and errs toward
including a mentioned path, so a prediction can only be too high, never too
low. It makes no network call. The `/run-item` expected merge risk uses it for
plan evidence.

**Classifier path-only mode.** `run-epic-risk-classifier.sh --paths-only
--input <file> --json` classifies only the `changed_files` in the input with
the same built-in categories, project path risk map and high floors as the
merge gate, and prints `{risk, reasons, files, read_only_guarantee}`, where
each `files` entry is `{path, risk, reasons, floor}` and `floor` marks a path
the map cannot lower. It skips blockers, CI policy, why-safe evidence and
merge-session metadata, rejects `--pr`, `--why-safe-file` and
`--merge-session` (exit `64`), requires `--json`, and ignores `--max-risk`.
The default `--pr` and `--input` modes and their output keys are unchanged.

### `workflow-merge-budget.py`

Creates a private, owner-bound local journal for an authorized merge sequence. `begin` receives selected identities and planned phases, resolves owning issue/cleanup targets read-only, and samples actual GraphQL quota; it does not accept caller quota or success flags. The returned JSON includes the absolute `session` path. The complete lifecycle and ordered outcomes are normative in [Protocol 94 section 3.6](../../docs/workflow/development-workflow/protocols/94-batch-merge-protocol.md#36-merge-session-admission-and-recovery).

A manifest freezes every selected PR, its reviewed head/base/root and planned step identities. For example, replace every illustrative identity/path/head with current approved readiness evidence before calling `begin`:

```json
{
  "ownerRoot": "/path/to/artifact-repository",
  "prs": [{
    "repo": "example/project",
    "pr": 42,
    "head": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    "base": "develop",
    "root": "/path/to/participant-repository",
    "steps": [
      {"id": "disposition-pre", "phase": "audit", "auditRepo": "example/project", "auditTarget": 42, "marker": "<!-- run-epic:pr-disposition -->"},
      {"id": "merge_api", "phase": "merge_api"},
      {"id": "cleanup", "phase": "cleanup"},
      {"id": "disposition-final", "phase": "audit", "auditRepo": "example/project", "auditTarget": 42, "marker": "<!-- run-epic:pr-disposition -->"}
    ]
  }]
}
```

Add the required owning ledger targets and route-specific phases before admission; a batch manifest contains the complete ordered list, not only the next PR. Distinct pre/final audit step IDs may update the same existing stable marker without replaying a completed step. The non-audit `phases` shorthand is available for simple operations; audit phases require their explicit destination/marker. `policySkipped` may declare `remote_delete`/`local_cleanup` only under the already resolved cleanup policy; it grants no deletion or skip authorization and retained-branch evidence must be verified.

Public commands are `begin --input <manifest> [--repo-root <owner>] [--reserve <nonnegative integer>]`, `run-step --session <state.json> --repo <owner/repo> --pr <number> --step <declared-id> --phase <phase> -- <argv...>`, `resume --session <state.json>`, and `report --session <state.json> [--final]`. `before-step`/`after-step` serve nested runtime hooks; only declared identities/steps can execute. A direct merge uses the declared `merge_api` step and preserves its existing `gh pr merge` arguments. For an audit, supply `--expected-file` with the exact rendered body so independent live read-back can discharge it. Do not execute a completed or uncertain step again; explicit resume reconciles live evidence first.

The read-only `check --require-merge-scope` used by the delegated gate additionally
requires frozen merge, merge verification, cleanup and owning follow-up duties.
An admitted audit-only session can execute its declared audit without granting
merge authority. Merge routes derive mandatory follow-up during `begin`, even
when a caller provides only the merge phase. Linear recovery follows the
[existing bridge](../../docs/workflow/development-workflow/integrations/linear.md#durable-merge-operation-bridge),
with fresh proof bound to one recovery continuation.

Optional `--final` reporting samples quota without erasing verified progress when the remote read fails; ordinary reporting uses the local record offline. Reports retain each readable sample, component estimate/margin/reserve, verified PR states, uncertain actions, pending follow-up and recovery command. The journal remains under `<owner-git-common-dir>/workflow-merge-budget/<session-id>/state.json`; do not commit or delete it during closeout or a coordinated reversal.

#### Explicit paired releases

Add `"releasePair":{"version":"v1.2.3","productionPr":42,"backportPr":43}`
to the manifest and select exactly those two PRs in that order. Both bind the
same repository, Git common directory, checkout, reviewed head and release
branch ending in that version, with the existing optional `v` prefix accepted
for identity. The frozen version preserves the validated branch spelling for
projection, provider markers and cleanup; component publication tags retain
their opaque evidence identity. Production targets `main`; backport targets its
distinct approved base. Each selection includes merge and cleanup phases.
Component pairing additionally binds `productRepo` and absolute `evidenceFile`
through the existing component target/evidence contract. A hub-owned pair
selecting a different repository must supply both before inspection; omission
is refused during admission and scope rechecks before execution or shared cleanup.
Declared components require an independently validated component binding in
their projection. A release-looking
branch alone grants no exception.
Pairing preserves the existing cross-repository remote-cleanup veto: a fork head
never creates a deletion duty for a same-named origin branch.
Unknown or conflicting frozen remote ownership refuses pairing.
Before a declared paired remote deletion, the actual origin ref must match the
frozen head. An exact expected-SHA deletion condition also refuses a concurrent
advance; changed tips preserve their commits and leave the journal incomplete
for explicit recovery after the approved ref is restored.

Admission derives production's `publication` step and shared backport issue
`release_stamp:<id>`, `tracker:<id>:pre` where supported, and GitHub
`release_finalize` steps. It moves branch cleanup/retention to backport and
retains production's cleanup completion barrier. Declare all audit/ledger
destinations as usual; only production final audits may explicitly set
`deferUntilPairCleanup:true`. Duties and conservative read/proof costs contribute
to whole-pair admission. A separate provider-proof pool reserves at least 150
units per stamp, tracker transition and finalization duty, plus the estimation
margin. Its weight grows to 75 times the number of branch-cleanup/retention
duties when that exceeds 150, covering every repeated branch proof and the
tracker's bounded pagination.
It includes completed provider duties while any follow-up remains pending,
because cleanup, completion and recovery independently reread their proofs.
Missing scope or insufficient quota admits no prefix.

Read-only `prepare-release-post-merge-cleanup.sh --inspect-targets --release-head
<reviewed SHA>` extracts the exact finalized version section from the committed
changelog. It paginates the owning Project's Merged candidates and includes only
closing or cross-referenced merged-PR commits in the selected release repository,
proven ancestors of that head.
Known merged references in sibling product repositories are excluded from a
shared hub Project's selected release; unknown owning PRs still defer admission.
Recovery reads statuses from the frozen Project ID, regardless of current
project configuration. After exhausting an issue's Project connection without
the owning card, paired read-back reuses the existing filtered board reader
with the frozen Project ID and exact repository/issue join, without cached
results. Unreadable or conflicting primary evidence is never replaced by a
permissive board value. Missing, malformed,
truncated or ambiguous evidence defers; current tag/Release timestamps are not
required. Working-copy changelog edits cannot change reviewed scope.
Read-only `--target-root <checkout>` keeps a selected linked release checkout
separate from the session owner's `--repo-root`; component targets must match
their resolved checkout. This option is refused for mutating cleanup.
Shared cleanup first verifies authorized product branch cleanup or retention,
then permits release stamps, Released tracker transitions and marker closure.
Independent provider proof also rechecks that product-cleanup evidence.
Before every stamp, tracker transition or marker finalization, the executor
resolves its effective provider, repository, Project ID and Linear marker again.
Any difference from the frozen binding refuses execution before a provider
intent or write, including configuration changes introduced by cleanup's
fast-forward. This bounded binding read uses the provider-proof reserve and
does not reproject the issue scope. Restore the admitted binding before recovery.

Paired `merge_api` executors require regular `gh pr merge N --repo REPO --merge
--match-head-commit SHA` arguments, preserving argv and existing authority.
The guard parses option values before execution: enabled `--merge` is required,
duplicate/conflicting booleans and every deletion or alternative-method form
are refused, including assignments and short clusters. Unknown options and
identity aliases are refused; supported commit-text options retain their values.
Independent verification requires exactly two parents, including the reviewed
head. Run `merge_verify`, then production `publication -- true`; its read-back
dereferences lightweight/annotated version tags and verifies a published
non-draft GitHub Release at the production merge. Backport rechecks publication
before merge. Shared cleanup and each release follow-up require both merges and
publication; only this validated pair may defer earlier shared cleanup.

<!-- workflow-shell-contract: bash-zsh -->
```bash
bash scripts/development-workflow/prepare-release-post-merge-cleanup.sh \
  v1.2.3 --backport-base develop --merge-session "$MERGE_SESSION" --json
```

This entrypoint validates frozen caller/owner/version/base/component scope,
enters the declared shared cleanup executor, invokes existing provider helpers
through nested journal steps and verifies every actual effect. It preserves
component cleanup locks, owning hub tracker routing, linked worktrees and
declared retention; it never deletes worktrees. Authorized local deletion reuses
a clean frozen checkout already on the backport base, fast-forwards it and
detaches the selected checkout onto that updated base. Unfrozen ownership or
tracked base changes refuse cleanup. Progress goes to stderr, with
one session JSON document on stdout. Production cleanup completes only after
shared backport cleanup verifies. Pending final audits still prevent Completed.

GitHub stamp proof reads each owning issue's version milestone; finalization
reads the uniquely matching closed milestone. Linear remains deferred until
the existing `record-provider-result` bridge receives independent owning proof.
For `--phase release_stamp`, supply `releaseVersion`, frozen `releaseMarker`
(configured field/value or release label), `markerId`, provider/repo/issue and a
fresh `observedAt`; tracker proof supplies statusName/statusId instead of the
release fields. Both proof kinds bind declared intent and recovery generation,
and both need distinct mutation/read request IDs or, when the Linear client
exposes none, the issue's `updatedAt`; see the evidence levels in
[Durable merge-operation bridge](../../docs/workflow/development-workflow/integrations/linear.md#durable-merge-operation-bridge). Guidance or best-effort success never discharges them.

At interruptions after production merge, during publication, after backport or
partial cleanup, use `resume --session "$MERGE_SESSION"` before continuation.
Fresh proof reconciles completed effects; only verified outstanding intents
become pending. Unknown effects preserve historical merged/uncertain facts,
even offline. Waiting never resubmits a queued merge. Normal `report` is local;
`--final` additionally samples quota. Completed requires all declared duties,
including audits, independently verified; report the recovery command and
Ground-Truth Completion Verification. Preserve journals and a compatible reader
before reverting this optional contract; ordinary sessions need no migration.

### `mockup-manifest-verify.sh`

Verifies HTML Mockup Framework manifests (#2206) against the contract in
[Manifest](../../docs/workflow/development-workflow/mockup-framework.md#manifest).
The Bash entry point validates arguments and runs the standard-library module
`mockup-manifest-verify.py` (Python 3.9 or later) as `python3 -I -B`. A
manifest is read as data and never executed, so no JavaScript runtime is
needed. The tool creates, changes and deletes nothing, uses no network, and
reads every file again on each run.

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/mockup-manifest-verify.sh manifest design/mockups/<app>/mockup-manifest.js
```

| Subcommand | Arguments | Keys, in order |
| --- | --- | --- |
| `manifest` | `<manifest-path> [--repo-root <dir>]` | `MANIFEST_RESULT` (`conforms` / `does_not_conform`), `MANIFEST_RESULT_LABEL`, `MANIFEST_PATH`, `MANIFEST_KIND`, `PROBLEM_COUNT`, `PROBLEM` (repeated) |
| `tree` | `[--repo-root <dir>]` (default: the current Git toplevel) | `TREE_RESULT` (`not_opted_in` / `invalid_configuration` / `no_mockups_found` / `conforms` / `does_not_conform`), `TREE_RESULT_LABEL`; for an invalid opt-in the `DESIGN_PROBLEM_COUNT` and `DESIGN_PROBLEM` lines of `workflow_design_opt_in` unchanged; when opted in `DESIGN_ROOT`, `MOCKUPS_FOLDER`, `UNREADABLE_FOLDER_COUNT`, `UNREADABLE_FOLDER` (repeated), `MANIFEST_COUNT`, then per manifest `MANIFEST_<n>_PATH`, `MANIFEST_<n>_RESULT`, `MANIFEST_<n>_PROBLEM_COUNT`, `MANIFEST_<n>_PROBLEM` (repeated) |
| `inventory` | `<manifest-path> [--repo-root <dir>]` | `INVENTORY_RESULT` (`listed` / `cannot_check`), `INVENTORY_RESULT_LABEL`; for `cannot_check` the `manifest` keys; for `listed` `SCREEN_COUNT`, then per screen `SCREEN_<n>_ID`, `SCREEN_<n>_LINK`, `SCREEN_<n>_STATE_COUNT`, `SCREEN_<n>_APPLIED_KIND` (`design-intent` / `reproduction`; only for a screen with no states) and per state `SCREEN_<n>_STATE_<m>_ID`, `SCREEN_<n>_STATE_<m>_INITIAL`, `SCREEN_<n>_STATE_<m>_LINK`, `SCREEN_<n>_STATE_<m>_APPLIED_KIND` |
| `resolve` | `<manifest-path> --screen <id> [--state <id>] [--repo-root <dir>]` | `CITATION_RESULT` (`resolves` / `does_not_resolve` / `cannot_check`), `CITATION_RESULT_LABEL`, `CITATION_REASON` (`none` / `unknown_screen` / `unknown_state` / `manifest_does_not_conform`), `CITATION_LINK` (only for `resolves`); for `cannot_check` the `manifest` keys |

- Exit `0` is a non-failing outcome (Conforms, Not opted in, No mockups found,
  an inventory listed, Resolves), `1` a failing one (Does not conform, Invalid
  configuration, Cannot check, Does not resolve), and `2` a caller or
  environment error with stderr only and empty stdout: a usage error, a
  `--repo-root` that is not a directory, a missing `python3`, `tree` outside a
  Git repository without `--repo-root`, or a failed opt-in read. A missing
  manifest path is not a caller error; it does not conform.
- `tree` gates on `workflow_design_opt_in` from `workflow-lib.sh` and checks
  every `mockup-manifest.js` under `<design root>/mockups/` except
  `mockups/shared/`. An unreadable or symlinked folder fails the tree and is
  named in `UNREADABLE_FOLDER`.
- Each problem is `PROBLEM=<rule> <place>: <detail>`, with the spec rule id
  (`BR1` to `BR19`), the place (`manifest`, `screen <id>`,
  `screen <id> state <id>`, `navigation[<i>].items[<j>]`, `viewport <id>`,
  `token <path>`), the value found or `absent`, and what was expected. Values
  use the `workflow_design_opt_in` escaping. Paths are relative to the
  repository root when inside it.
- Without `--repo-root`, `manifest`, `inventory` and `resolve` use the Git
  toplevel of the manifest's folder, else the folder that contains the design
  root. The root decides which linked stylesheets are inside the repository.
- Suite: `tests/test-mockup-manifest-verify.sh`, with fixtures in
  `tests/fixtures/mockup-manifest-verify/`.

### `design-reference-check.sh`

Checks that a spec's `## Design References` section or a plan's
`## Design Mapping` section cites mockup screens and states that resolve
(#2209), against the contract in
[Citing designs from specs and plans](../../docs/workflow/development-workflow/mockup-framework.md#citing-designs-from-specs-and-plans).
The Bash entry point validates arguments, reads the opt-in with
`workflow_design_opt_in`, adds the design root prefix from
`workflow_design_root_prefix`, and runs the standard-library module
`design-reference-check.py` as `python3 -I -B`. Each declaration is resolved
by `mockup-manifest-verify.sh resolve`. The check creates, changes and
deletes nothing and uses no network.

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/design-reference-check.sh spec docs/specs/developments/<folder>/1_<slug>_specs.md
bash scripts/development-workflow/design-reference-check.sh plan docs/specs/developments/<folder>/2_<slug>_implementation-plan.md
```

`--repo-root <dir>` defaults to the Git toplevel of the document's folder. A
plan's spec is the single `1_<slug>_specs.md` or `1_<slug>_specs.doc.md` file
in the plan's development folder; a plan without one is a refactor plan.

| Key | When | Value |
| --- | --- | --- |
| `DESIGN_REFERENCES`, `DESIGN_REFERENCES_LABEL` | always | stage outcome code and display label |
| `STAGE`, `DOCUMENT` | always | `spec` or `plan`; repository-relative path |
| `SPEC_DOCUMENT` | plan, opted in | repository-relative path, or `none` for a refactor plan |
| `DESIGN_PROBLEM_COUNT`, `DESIGN_PROBLEM` (repeated) | Invalid configuration | the `workflow_design_opt_in` lines, unchanged |
| `DESIGN_ROOT`, `DESIGN_HOME` | opted in | from the opt-in |
| `SECTION` | opted in | `present`, `missing`, `duplicate`, `empty`, `both` or `unrecognized_table` |
| `DECLARATION_COUNT` | section present | number of declaration rows |
| `DECLARATION_<n>`, `DECLARATION_<n>_RESULT`, `DECLARATION_<n>_RESULT_LABEL` | per row | `<mockup> <screen_id> <state_id or whole screen>`; `resolves`, `does_not_resolve`, `cannot_check` or `malformed` |
| `DECLARATION_<n>_DETAIL` | per row that does not resolve | what is wrong, for example `unknown state` or `link keys out of order: expected #screen=<id>&state=<id>` |
| `ACTION_COUNT`, `ACTION` (repeated) | any item needing action | `<document>: <declaration>: <what is wrong>; <label>; <action needed>` |
| `CHECKED_HEAD` | always | `git rev-parse HEAD` of the root, or `unknown` |
| `CHECKED_CLEAN` | always | `true` when Git reports no uncommitted change to the document, its spec, the design root and `.ai-dev-workflow.yaml` (only the document and the configuration file when not opted in); `false` or `unknown` otherwise |

- Exit `0` is a continuing outcome (Not applicable, No screens affected, All
  references resolve); `1` a not-ready or stopped outcome (Section missing,
  Broken references, Undeclared reference, Mapping incomplete, Invalid
  configuration); `2` a caller or environment error with stderr only and
  empty stdout: a usage error, a missing or non-UTF-8 document, a document
  outside the root, more than one spec beside a plan, a missing `python3`, a
  failed opt-in read, or exit 2 or a timeout (60 s) from the verify script.
- When the repository is not opted in, only the `always` keys are printed and
  the document is not read. A non-UTF-8 document and more than one spec beside
  a plan are caller errors only when the repository is opted in.
- Git is run read-only with `GIT_OPTIONAL_LOCKS=0`.
- Suites: `tests/test-design-reference-check.sh` (end to end, over disposable
  repositories; it also runs the parser unit tests in
  `tests/test-design-reference-check.py`) and
  `tests/test-design-reference-surface-parity.sh` (spec and plan writer
  surfaces).

### `mockup-conformance.sh`

Compares the running implementation with the mockup states an item declares
(#2216), against the contract in
[Implementation conformance](../../docs/workflow/development-workflow/mockup-framework.md#implementation-conformance),
which holds the request, the outcomes the actor records and the result table.
The Bash entry point validates arguments, reads the opt-in with
`workflow_design_opt_in` and runs the standard-library module
`mockup-conformance.py` as `python3 -I -B`. The browser reader
`mockup-conformance-read.mjs` only reads two pages the actor opened, through a
developer-tools session such as Playwright's `context.newCDPSession(page)`; it
imports no package and changes neither page.

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/mockup-conformance.sh prepare --request <file> --repo-root <artifact root> --out <new folder>
# Open the pages of each pending case, call readCase and write its outcome file.
bash scripts/development-workflow/mockup-conformance.sh report --out <folder>
```

| Subcommand | Keys, in order |
| --- | --- |
| `prepare` | `CONFORMANCE_RUN` (`not_run` / `ready` / `stopped`); for `not_run` `CONFORMANCE_REASON`, and nothing is written; otherwise `CONFORMANCE_PROBLEM` (repeated), `CASE_COUNT`, then per case `CASE_<n>_FILE`, `CASE_<n>_DECLARATION`, `CASE_<n>_VIEWPORT`, `CASE_<n>_STATUS` (`Pending` or a result label) and, when decided, `CASE_<n>_REASON` |
| `report` | `CONFORMANCE_RUN` (`completed` / `stopped`), `CONFORMANCE_PROBLEM` (repeated), `CASE_COUNT`, then per case `CASE_<n>_DECLARATION`, `_VIEWPORT`, `_RESULT` (`conforms` / `finding` / `skipped` / `stopped` / `not_applicable`), `_RESULT_LABEL`, `_ROW`, `_REASON`, `_ACTION`, `_FINDING`, `_OBSERVATION` and `_LEFT_OUT` (each repeated), `_MOCKUP_CAPTURE`, `_IMPLEMENTATION_CAPTURE`; `TOTAL_<RESULT>` per result, `IMPLEMENTATION_COMMIT`, `DESIGN_COMMIT`, `APPLICATION_<n>`, and the Markdown between `REPORT_BEGIN` and `REPORT_END` |

- Exit `0`: the check does not run, or every result is Conforms or Not
  applicable; for `prepare`, the cases are written. Exit `1`: a result is
  Finding, Skipped or Stopped; for `prepare`, the whole run is Stopped. Exit
  `2`: a caller or environment error with stderr only and empty stdout, for
  example an invalid request, a folder in use, uncommitted changes in the
  design tree, the runbook or the configuration, or an ignored file among the
  mockups, the tokens and the runbook. A stage reads exit `2` as a check that could not complete, never as a pass.
- `--out` holds `run.json`, `cases/`, `readings/`, `outcomes/`, `captures/` and
  `results.json`, which keeps every value found. Nothing is written elsewhere.
- Suites: `tests/test-mockup-conformance.sh` (cases, results and report,
  without a browser) and `tests/test-mockup-conformance-browser.sh` (the
  reader and the whole flow in headless Chrome), with the fixture application
  and the browser driver in `tests/fixtures/mockup-conformance/`.

### `design-adoption.sh`

Compares an existing repository with the HTML Mockup Framework and, once a
person approved a summary, installs or updates the viewer, copies the starter
tree or writes the `design` block (#2214). The steps, the questions and the
outcome tables are in
[Adopting the framework in an existing repository](../../docs/workflow/development-workflow/mockup-framework.md#adopting-the-framework-in-an-existing-repository);
an agent runs the helper from there. The Bash entry point validates the
subcommand and runs the standard-library module `design-adoption.py` as
`python3 -I -B`. Manifests are judged only by `mockup-manifest-verify.sh`, and
the opt-in only by `workflow_design_opt_in`, both from the repository named by
`--repo-root`.

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/design-adoption.sh start --repo-root "$PWD"
bash scripts/development-workflow/design-adoption.sh check-root --repo-root "$PWD" --root design
bash scripts/development-workflow/design-adoption.sh compare --repo-root "$PWD" --root design --type monorepo_apps --home product --kind design-intent
bash scripts/development-workflow/design-adoption.sh apply --repo-root "$PWD" --root design --type monorepo_apps --home product --kind design-intent --approved "<token>"
```

| Subcommand | What it does | Writes |
| --- | --- | --- |
| `start` | Outcome rows 1 to 4, before any question | nothing |
| `check-root` | Whether a design root can be used | nothing |
| `compare` | The grouped report, the viewer state, the offer and, with every answer, the files to write and the approval token | nothing |
| `apply` | The approved write, a second comparison and the exit check | the files the summary named |

`compare` and `apply` also take `--not-mockup <folder>` (repeatable),
`--accept-change`, `--product`, `--apps` and `--template-source <url or path>`
(default: the public template repository). With a valid `design` block, `--root`,
`--home` and `--kind` come from the block and are refused, and `--type unknown`
is accepted.

| Key | When | Value |
| --- | --- | --- |
| `ADOPTION_START` | `start` | `awaiting_answers`, `adopted` or an outcome code of rows 1 to 4 |
| `ADOPTION_OUTCOME`, `ADOPTION_LABEL` | the run ended | outcome code and display label |
| `CAUSE`, `CORRECTION`, `DESIGN_PROBLEM` (`DESIGN_PROBLEM` repeated) | the run stopped | why, and how to resolve it |
| `ROOT_CHECK`, `ROOT_PATH`, `ROOT_DETAIL` | `check-root`, or a rejected root | `accepted`, `other_repository` or `ask_again`; the normalized path; the reason |
| `DESIGN_ROOT`, `DESIGN_HOME`, `DESIGN_HOME_LABEL`, `DESIGN_KIND`, `DESIGN_KIND_LABEL` | `start` when adopted; the root also in `compare`; the root and labels in the exit check | the values of the block or the answers |
| `REPOSITORY_TYPE_LABEL` | `compare` | display label of the repository type |
| `EMPTY`, `NO_MOCKUPS`, `MANIFEST_KINDS` | comparison | whether the design root is empty, whether it has no mockups, the kinds declared |
| `PENDING_COUNT`, `LAYOUT_COUNT` | comparison | number of differences |
| `QUESTION_COUNT`, `QUESTION_<n>_FOLDER`, `QUESTION_<n>_KIND` | `compare` | folders to ask about; `pages` or `linked_folder` |
| `NOT_MOCKUP_UNUSED` (repeated) | `compare` | a `--not-mockup` folder that settled no question |
| `TEMPLATE_VERSION`, `VIEWER_STATE`, `VIEWER_DETAIL`, `CHANGE_OFFER` | `compare` | the recorded version or `none`; the state and why; `none`, `install_viewer`, `update_viewer` or `starter_tree` |
| `VIEWER_RESULT`, `VIEWER_RESULT_LABEL` | the viewer was decided | viewer result code and display label |
| `BLOCK_WRITE`, `WRITE_COUNT`, `WRITE_<n>_FILE`, `WRITE_<n>_UNCOMMITTED`, `WRITE_<n>_PROBLEM`, `APPROVAL_TOKEN` | `compare` with every answer | `yes`, `if_resolved`, `no` or `existing`; the files, and whether each has uncommitted changes (also `true` when Git is told not to report them); why a file cannot be written (absent when it can); the token when there is something to write |
| `OPT_IN_CHECK`, `OPT_IN_CHECK_LABEL`, `TREE_CHECK`, `TREE_CHECK_LABEL`, `TREE_PROBLEM` | `apply`, exit check | both answers and what does not conform |
| `CHANGED_FILE`, `LEFT_IN_PLACE` (repeated), `ORIGINALS_KEPT_IN` | `apply` | files changed; paths that could not be restored, and the folder whose `originals/` holds their originals under the same paths |
| `REPORT_BEGIN` to `REPORT_END` | comparison | the Markdown report |

- Exit `0` is a continuing answer, Adopted or Already adopted; `1` an outcome
  that needs the person; `2` a check that could not run, or a caller error with
  stderr only and empty stdout.
- The approval token covers the answers, the files to write, the template
  version, and the content of the configuration, the manifests and the two viewer
  files. When any of it changed, `apply` writes nothing. Other files, such as
  pages and tokens, are not covered: the second comparison judges them.
- Tracked files under the design root that a sparse checkout leaves out are a
  check that could not run: they look absent, but they are the team's files.
- On a failure, a hang-up, an interrupt or a termination signal, `apply`
  restores every file it wrote and removes what it created.
- The template version is read with Git into a temporary partial clone; a local
  path works offline.
- Suites: `tests/test-design-adoption-compare.sh` and
  `tests/test-design-adoption-apply.sh`, over the disposable repositories of
  `tests/lib/design-adoption-fixture.sh`.

### `fleet-report.sh`

Turns a run's terminal condition into one Fleet report (#1744). Protocol 91
Step 6, "Fleet report (sessions started by Fleet)", is the contract: when a
run is under Fleet, how to fill the input, and how to record the outcome.
Protocol 90 Step 6, "Fleet report for the batch", adds the batch rules. The
Bash entry point requires `python3` and runs the standard-library module
`fleet-report.py` as `python3 -I -B`. The helper reads no workflow
configuration and no environment variable other than `PATH`, `HOME` and the
test-only `FLEET_REPORT_SEND_TIMEOUT`; the `fleet` child inherits the
caller's environment unchanged.

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/fleet-report.sh check --input report.json --full-report full-report.md --form structured
bash scripts/development-workflow/fleet-report.sh send --input report.json --full-report full-report.md --form structured --project example-project
```

- **Input**: one JSON object with the keys `scope`, `row`, `detail`,
  `blocker`, `options`, `recommendation`, `reason`, `links` and `items`, as
  listed in Protocol 91 Step 6. Any other key is a problem.
- **Text rules**: line breaks are collapsed to spaces; a GitHub pull request
  or issue URL in text becomes `<repo>#<number>`, any other web address
  becomes `(see full report)`, and a field that would start with `/` gets the
  prefix `- `. The state, each blocker line, each option and the
  recommendation are cut to 200 characters, the reason to 400 and a link label
  to 40, each ending with `(see full report)` (lengths in UTF-16 code units,
  as Fleet counts). Fleet itself drops an over-long label; the helper cuts it
  and keeps it when it still passes Fleet's label rule. The detail and the
  blocker may not hold internal codes, script names or workflow label names.
- **Links**: only `https://github.com/<owner>/<repo>/(pull|issues)/<n>` links,
  at most five, duplicates removed; any other entry, and any link past the
  fifth, is counted in `FLEET_REPORT_LINKS_DROPPED`, as Fleet counts it.
- **Size**: the report is measured as Fleet renders it, links block included,
  and never sent above 3,900 characters. A batch above it loses its reason
  (`FLEET_REPORT_REDUCED=reason_removed`, structured form), then blocker lines
  (`lines_reduced`), ending with one line counting the items left out.
- **Secret check**: before anything is kept or sent, the full report and every
  input string (link URLs and labels included) pass through
  `workflow-config-resolver.py redact-text`. Any change, or a sanitizer that
  is missing, fails or times out, stops the send with nothing kept. The
  sanitizer also matches some ordinary wording (`basic` or `bearer` before a
  word, a word starting `sk-`, a secret-named word before a colon); reword it.
- `check --input <file> [--form structured|prose] [--full-report <file>]`
  prints `FLEET_REPORT_CHECK=ok|invalid`, one `FLEET_REPORT_PROBLEM=<text>`
  line per problem (a field name, never a matched secret),
  `FLEET_REPORT_CHARS=<n>`, `FLEET_REPORT_REDUCED=none|reason_removed|lines_reduced`,
  a line `---` and, when `ok`, the payload it would send with the placeholder
  location `~/.git/workflow-fleet-reports/check.md`. It writes no file. Exit
  `0` ok, `1` invalid, `2` usage error.
- `send --input <file> --full-report <file> --form structured|prose
  [--project <fleet-project>] [--repo-root <dir>]` runs, in order: no
  `--project` gives `not_applicable` (nothing kept or sent); the secret check;
  keeping the full report; project and input validation; finding `fleet`;
  one `fleet notify <project> <payload>`; and, when Fleet refuses it as too
  long, one shorter retry. It prints `FLEET_REPORT_OUTCOME`
  (`structured`, `prose`, `shortened`, `not_delivered` or `not_applicable`),
  `FLEET_REPORT_LABEL`, `FLEET_REPORT_KEPT` (when a copy was kept),
  `FLEET_REPORT_REASON` (`not_delivered` only, a fixed reason; Fleet's own
  text is never copied) and `FLEET_REPORT_LINKS_DROPPED`. Exit `0` for every
  delivery outcome, `2` for a usage error (nothing written, no command run),
  an unexpected internal error in `send` is reported as `not_delivered` with
  a fixed reason (exit `0`), so delivery never stops the caller.
- **Kept copy**: `<git common dir>/workflow-fleet-reports/<UTC time>-<project>-<scope>-<6 hex>.md`,
  folder mode `0700`, file mode `0600`, created exclusively. It holds the full
  report unchanged, a blank line and `Fleet report: <label>`. It is outside
  version control and shared by every worktree of the clone; files
  accumulate and the folder is always safe to delete.
- Suites: `tests/test-fleet-report.sh` (end to end with a stub `fleet` on a
  minimal `PATH`; it never runs the real command and first runs the unit
  cases in `tests/test-fleet-report.py`).
  `FLEET_REPORT_HELPER=<path>` and `FLEET_REPORT_PY=<path>` run them against
  another copy (planted-violation proofs).

### `check-documentation-stage-alignment.sh`

Checks that a `spec/*` or `implementation-plan/*` pull request contains only
documentation-stage artifacts before `ready-for-human-review` (Protocol 91
Step 8a). Exit `0` is aligned or not applicable, `8` a mismatch, `10` an
infrastructure error, `64` a usage error and `1` an unreadable or malformed
`--input` fixture.

A spec pull request may carry design tree files (the design README, the token
file and files under the mockups folder of the design root) when the same
pull request changes a spec document and `.ai-dev-workflow.yaml` at the pull
request head opts the repository in with the Knowledge repository home
(#2209, BR12). The configuration is read only when such a spec pull request
still has a file the other rules reject: in `--pr` mode through
`gh api repos/<repo>/git/trees/<head-sha>` and `git/blobs/<sha>`, and in
`--input` mode from the fixture's `head_config` text (`null` or absent for no
file) or `head_config_error: true` for a failed read. A failed read keeps
today's result and adds a note to the reason. When the configuration was
consulted and the repository is not "Not opted in", the JSON result gains
`design_opt_in` (and `design_home` when opted in) and the text output gains
`DESIGN_OPT_IN=`. Suite: `tests/test-check-documentation-stage-alignment.sh`;
`DOC_STAGE_CHECKER=<path>` runs it against another copy of the checker.

### `post-merge-cleanup.sh`

Paired release operators use `prepare-release-post-merge-cleanup.sh
--merge-session <state.json>` instead; see the contract above.

After a development PR is merged and the remote branch deleted, sync with
origin, switch to the merged PR's base branch, pull, and delete the local
branch.

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
./scripts/development-workflow/post-merge-cleanup.sh [--merge-session session-path] [--base develop-workflow-hub-mode] [--pr merged-pr-number] [BRANCH]
```

- With `--pr`: bind implementation remote branch cleanup to the exact merged PR
  before deleting any remote branch. Use this after known implementation PR
  merges.

- No argument: use the current branch (run while still on the merged branch).
- With `BRANCH`: branch name to delete (e.g. `feature/my-feature`).
- With `--base`: explicitly choose the cleanup base branch. When omitted for
  hub-owned branches, the script queries the merged PR base and fails closed if
  that lookup is unavailable.

Use this when:

- You have merged a feature/plan/spec PR and deleted the remote branch, and want
  to clean up the local branch and update the correct base branch.

### `prepare-release-post-merge-cleanup.sh`

After both release PRs (`release/*` -> `main` and `release/*` -> `develop`) are merged, verify merge state, remove the release branch remotely and locally, and transition scoped tracker items from `Merged` to `Released`. For workflow-hub component releases, the evidence file must carry non-empty identity fields, a non-empty `release_branch`, and a non-empty `cleanup_outcome` before cleanup mutates product-owned artifacts. See
[`docs/workflow/development-workflow/component-release-evidence-contract.md`](../../docs/workflow/development-workflow/component-release-evidence-contract.md).

Usage:

```bash
./scripts/development-workflow/prepare-release-post-merge-cleanup.sh <version|release-branch> [--from-changelog] [--issue N]... [--issues N,N,...]
```

Examples:

```bash
./scripts/development-workflow/prepare-release-post-merge-cleanup.sh v1.2.3 --from-changelog
./scripts/development-workflow/prepare-release-post-merge-cleanup.sh v1.2.3 --issues 232,240
./scripts/development-workflow/prepare-release-post-merge-cleanup.sh release/v1.2.3 --issue 232
```

Use this when:

- Both release PRs are already merged and you need deterministic release-branch cleanup.
- You want explicit, scoped tracker transitions to the terminal shipped status.
- You want `--from-changelog` to derive the shipped issue scope from the finalized version section instead of manually copying issue IDs.
- You need a fail-closed handoff for Linear: `TRACKER_ACTION=linear_mcp_or_api_required` means the listed issues still need MCP/API status transitions before release closeout is complete.
- You need verified Linear completion: after stamping, re-run with `--linear-readback <file>` (a `linear_release_readback.v1` file of independent reads). `LINEAR_RELEASE_OUTCOME=complete` ends the run with exit 0 and no handoff; Incomplete keeps the handoff and names each item. See [`integrations/linear.md`](../../docs/workflow/development-workflow/integrations/linear.md#verified-release-completion).

### `linear-release-verification.py`

Evaluator behind `prepare-release-post-merge-cleanup.sh --linear-readback`
(#2009). It compares the operator's normalized Linear reads with the release
scope and prints `LINEAR_RELEASE_*` lines; it never contacts Linear or changes
tracker state. Exit codes: `0` complete, `1` incomplete, `2` usage error, `3`
unavailable (state or record cannot be kept). The cleanup script is the normal
caller. For diagnosis, run it against a scratch state directory so the real
first-run record is not created early:

<!-- workflow-shell-contract: bash-zsh -->
```bash
python3 scripts/development-workflow/linear-release-verification.py evaluate \
  --state-dir "$(mktemp -d)" \
  --release-branch release/v1.2.3 --release-version v1.2.3 \
  --release-label release/v1.2.3 --released-status Released \
  --run-started-at 2026-01-01T00:00:00Z --now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --readback readback.json --scope LEA-1 --scope LEA-2
```

### `batch-merge.sh`

Deterministic merge pipeline for parallel batch PRs. Handles PR discovery (auto or explicit), metadata collection, PR-number ordering for normal fragment-based implementation PRs, legacy direct-`CHANGELOG.md` ordering when needed, and single-PR merge execution with structured key-value output.

Usage:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
# Discovery mode — auto-discover all ready-for-human-review PRs targeting develop
./scripts/development-workflow/batch-merge.sh discover

# Discovery mode — explicit PR list
./scripts/development-workflow/batch-merge.sh discover --prs 101,102,103

# Per-PR merge — attempt to merge one reviewed PR into develop (called in a loop by the agent)
./scripts/development-workflow/batch-merge.sh --merge-session "$MERGE_SESSION" merge --pr 101 --expected-head-sha <reviewed-headRefOid>
```

Outputs structured `KEY=VALUE` lines. See the script header for the full output format.

Use this when:

- The agent protocol `94-batch-merge-protocol.md` is running a batch merge.
- You want to inspect the merge ordering for a set of PRs before invoking the agent command.
- Called by the `/batch-merge` Claude Code command, `/batch-merge` Cursor command, or the `/batch-merge` / `batch-merge` Codex skill alias.

## Private runner configuration

Implicit `.ai-dev-workflow.local.yaml` selection stays inside the current
checkout, including linked worktrees. External indirection requires explicit
`WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT`; a selected missing/unreadable source fails
without shared/default fallback. The Bash declaration helper returns 0 for a
declaration (including `[]`), 1 for absence and 2 for source/schema failure;
public list readers return 0 for valid lists/absence and 2 for failure. Callers
must capture failures before conditional iteration or aggregation.

Preflight's `review-snapshot --repo-root <source> --destination <private-dir>`
reads the selected source once and atomically stages only validated reviewer
settings with mode 0600. Staged readers remove inherited external-source overrides;
original attribution is separate metadata. `redact-text` sanitizes diagnostic
stdin without loading configuration; `workflow_redact_text` exposes that boundary
for Bash, and `workflow_redact_json` preserves structured diagnostic values.
`workflow_diagnostic_kvs` batches fixed report keys using NUL-framed whole values
through `redact-text --kv`. Each value is sanitized independently before any
report is published; invalid framing or UTF-8 fails without partial stdout.
Functional configuration and deliberate auth transport are separate interfaces.
Configuration parse/validation errors use the central closed type/line/column/known-key
formatter; no source path, excerpt or exception text is emitted. Model error `FILE`
and review `unreadable_file` remain empty. Functional authority bindings and successful
`SOURCE_FILE` provenance remain available to their consumers.
Complete selected-private syntax validation, modern review-effective/GitHub
readers and review projection share one strict framework reader without PyYAML.
Review-specific conversion/shape checks remain separate from complete-source
syntax; legacy field extraction retains its existing semantics. Empty/missing
private and shared-only legacy paths also remain dependency-free. Unsupported
selected YAML fails before field selection: legacy/Bash readers exit `2` with
metadata-only diagnostics and never substitute shared/default policy.
Provider-specific configuration readers retain their own dependencies.

See the [consumer upgrade and prevention guide](../../docs/workflow/development-workflow/integrations/runner-secret-prevention.md).
Reversal to implicit inheritance or conflated Bash failure/absence statuses is not
supported; regressions use reviewed forward fixes preserving both contracts.
