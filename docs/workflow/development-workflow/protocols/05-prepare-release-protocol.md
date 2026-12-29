# Protocol: Prepare Release

**Stage**: Release
**Triggered by**: Human (when the configured release source is ready to ship)

---

## Repository Ownership

In `workflow_hub` or `product_repo` mode, validate the selected product release
contract before creating or mutating product-owned release artifacts such as
changelog entries, release branches, tags, GitHub Releases, deployment
evidence, or product cleanup evidence.

From the hub checkout in `workflow_hub` mode, pass exactly one selected product
repository name and resolve the canonical component release target:

<!-- workflow-shell-contract: bash-zsh -->
```bash
TARGET_REPO_KEY="<product-repo>"
TARGET_BINDING_SAFE_KEY="$(printf '%s' "$TARGET_REPO_KEY" | tr -c 'A-Za-z0-9._-' '_')"
TARGET_BINDING_FILE="$(mktemp "${TMPDIR:-/tmp}/component-release-target.${TARGET_BINDING_SAFE_KEY}.XXXXXX")"
TARGET_BINDING_TMP="${TARGET_BINDING_FILE}.$$"
scripts/development-workflow/component-release-target.sh \
  --repo "$TARGET_REPO_KEY" \
  --json > "$TARGET_BINDING_TMP"
mv "$TARGET_BINDING_TMP" "$TARGET_BINDING_FILE"
```

Continue only when the helper reports
`routing_outcome=component_release_routed` and `mutation_allowed=true`. Stop
before mutation for any stop outcome defined in
[Repository modes](../repository-modes.md#release-artifact-ownership). These
stop outcomes are successful classifications; do not convert them into release
branches, tags, changelog edits, deployment evidence, cleanup evidence, or
tracker changes.

Also record the normalized release fields from the resolver output:

<!-- workflow-shell-contract: bash-zsh -->
```bash
scripts/development-workflow/validate-workflow-config.sh --repo <product-repo>
```

From a product checkout in `product_repo` mode, omit `--repo`; validation reads
`product_repo.release` from the current repository config or applies the
product-repository defaults:

<!-- workflow-shell-contract: bash-zsh -->
```bash
scripts/development-workflow/validate-workflow-config.sh
```

For product-owned releases, switch to the resolved product checkout before any
mutation. Use these resolved values for the rest of the protocol:

- `TARGET_LOCAL_PATH`: product checkout to mutate.
- `TARGET_RELEASE_BASE`: source/backport base branch.
- `TARGET_RELEASE_BRANCH_PATTERN`: release branch pattern.
- `TARGET_REPO_NAME`: product repository placeholder value.
- `TARGET_RELEASE_CONTRACT_REVISION`: stable digest of the normalized portable
  release contract.

Resolve the release branch by replacing `{version}` with the confirmed version
and `{product_repo}` with `TARGET_REPO_NAME`. If validation did not emit these
fields, or the resolved checkout is missing, stop before mutation.

Bind the product checkout and release base before pre-flight:

<!-- workflow-shell-contract: bash-zsh -->
```bash
cd "${TARGET_LOCAL_PATH:?}"
RELEASE_BASE="${TARGET_RELEASE_BASE:?}"
RELEASE_BRANCH_PATTERN="${TARGET_RELEASE_BRANCH_PATTERN:?}"
PRODUCT_REPO_NAME="${TARGET_REPO_NAME:?}"
```

Single-repository releases keep the existing current-repository ownership model
and may use `RELEASE_BASE=develop` and
`RELEASE_BRANCH_PATTERN=release/v{version}` with an empty `PRODUCT_REPO_NAME`.

For workflow-hub multi-repository adoption, collect release self-review
assurance from
[Multi-repository release adoption](../multi-repo-release-adoption.md) before
release mutation. A previously adopted release may reuse persisted validation
only when the selected product contract, fixture inputs, and historical
baselines have not changed since that validation. Otherwise rerun assurance.
The evidence must show `adoption_status=validated` and unchanged hub-owned and
product-owned historical baselines, or stop with the reported owner action. It
is not required for unchanged `single_repo` releases.

---

## Pre-flight Checks

Before doing anything, verify the artifact-owning checkout:

1. Working directory is clean (`git status` returns no uncommitted changes). If not, stop and report.
2. Fetch and pull the resolved release base so the release branch is created from up-to-date state:

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   git fetch origin
   git switch "$RELEASE_BASE"
   git pull --ff-only origin "$RELEASE_BASE"
   ```

   If the pull fails (e.g., diverged history), stop and report to the human.

---

## Step 1: Confirm Version

If the version was not provided, inspect pending `changelog.d/` fragments and
the `[Unreleased]` section of `CHANGELOG.md`, then suggest the appropriate next
version using [Semantic Versioning](https://semver.org/):

- **PATCH** (`x.y.Z`): bug fixes only
- **MINOR** (`x.Y.0`): new features, backwards-compatible
- **MAJOR** (`X.0.0`): breaking changes

Wait for human confirmation before proceeding.

After confirmation, bind the release branch from the normalized pattern:

<!-- workflow-shell-contract: bash-zsh -->
```bash
VERSION="X.Y.Z"
PRODUCT_REPO_NAME="${PRODUCT_REPO_NAME:-}"
RELEASE_BRANCH="${RELEASE_BRANCH_PATTERN//\{version\}/$VERSION}"
RELEASE_BRANCH="${RELEASE_BRANCH//\{product_repo\}/$PRODUCT_REPO_NAME}"
```

If `RELEASE_BRANCH` is empty or differs from the validated pattern semantics,
stop before branch creation.

For workflow-hub component releases, re-resolve `TARGET_BINDING_FILE` now that
`RELEASE_BRANCH` is known, passing it as `--release-branch`. The release
correlation key is otherwise derived only from static contract fields
(product repository, release base, branch pattern, contract revision), so
without a per-attempt identifier every release of the same product and
unchanged contract — for example `v1.2.3` and a later `v1.2.4` — would collide
on the same `release_correlation_key`, conflating separate releases in
cleanup locking, conflict detection, and audit records:

<!-- workflow-shell-contract: bash-zsh -->
```bash
scripts/development-workflow/component-release-target.sh   --repo "$TARGET_REPO_KEY"   --release-branch "$RELEASE_BRANCH"   --json > "$TARGET_BINDING_TMP"
mv "$TARGET_BINDING_TMP" "$TARGET_BINDING_FILE"
```

Persist a component release evidence record before opening release PRs. The
evidence must be derived from the target binding produced by
`component-release-target.sh` and must preserve `selected_product_repo_key`,
`canonical_repository_identity`, `artifact_owners`, `release_correlation_key`,
and `contract_revision`:

<!-- workflow-shell-contract: bash-zsh -->
```bash
scripts/development-workflow/component-release-evidence.sh \
  --target-file "$TARGET_BINDING_FILE" \
  --binding-file "$TARGET_BINDING_FILE" \
  --release-branch "$RELEASE_BRANCH" \
  --release-outcome pending \
  --ci-outcome pending \
  --deployment-outcome pending \
  --cleanup-outcome not_started \
  --hub-tracker-ref "<tracker-item-or-epic>" \
  --output /path/to/component-release-evidence.json
```

After the product release completes, re-render the evidence so it binds
`--component-tag` and `--component-version` before attaching it to a delivery
bundle (otherwise `update-component` fails with `component_tag_unbound`):

<!-- workflow-shell-contract: bash-zsh -->
```bash
scripts/development-workflow/component-release-evidence.sh \
  --target-file "$TARGET_BINDING_FILE" \
  --binding-file "$TARGET_BINDING_FILE" \
  --release-branch "$RELEASE_BRANCH" \
  --release-outcome completed \
  --ci-outcome passed \
  --deployment-outcome recorded \
  --cleanup-outcome complete \
  --hub-tracker-ref "<tracker-item-or-epic>" \
  --component-tag "${COMPONENT_TAG:?}" \
  --component-version "${VERSION:?}" \
  --output /path/to/component-release-evidence.json
```

When the component release belongs to an open hub-owned delivery bundle, attach
that evidence to the bundle after the product release evidence file exists. The
delivery bundle remains hub-owned; this handoff must not change the product
release artifact owner or create a shared suite branch:

<!-- workflow-shell-contract: bash-zsh -->
```bash
DELIVERY_BUNDLE_MANIFEST="${DELIVERY_BUNDLE_MANIFEST:?}"
DELIVERY_BUNDLE_KEY="${DELIVERY_BUNDLE_KEY:?}"
DELIVERY_BUNDLE_REVISION="$(jq -r '.revision' "$DELIVERY_BUNDLE_MANIFEST")"

scripts/development-workflow/delivery-bundle-manifest.sh update-component \
  --manifest "$DELIVERY_BUNDLE_MANIFEST" \
  --bundle-key "$DELIVERY_BUNDLE_KEY" \
  --expected-revision "${DELIVERY_BUNDLE_REVISION:?}" \
  --component-key "${TARGET_REPO_KEY:?}" \
  --evidence-file /path/to/component-release-evidence.json \
  --component-tag "${COMPONENT_TAG:?}" \
  --component-version "${VERSION:?}" \
  --source-pr "${SOURCE_PR_NUMBER:?}" \
  --release-pr "${RELEASE_PR_NUMBER:?}" \
  --hub-tracker-reconciliation-outcome complete \
  --child-item "<tracker-item-or-child>" \
  --child-release-state merged \
  --json
```

If any delivery bundle field is unknown, leave the component release evidence in
place and let the hub operator attach it later. Do not infer a bundle key from a
temporary file path or product branch name.

After component release evidence, product cleanup evidence, and hub tracker
reconciliation are complete, reconcile the hub-owned component milestone and
release status from the hub checkout. Component-child reconciliation may create
or reuse `<product-repo>@<component-tag>` and assign it only to the matching
component child. Parent-epic reconciliation may update the delivery manifest
`release_status` only after the delivery bundle is finalized; it must not stamp
a milestone on the parent epic or delivery bundle issue:

<!-- workflow-shell-contract: bash-zsh -->
```bash
scripts/development-workflow/component-milestone-reconciliation.sh apply-component \
  --issue "${COMPONENT_CHILD_ISSUE:?}" \
  --target-kind component_child \
  --product-repo "${TARGET_REPO_KEY:?}" \
  --component-tag "${COMPONENT_TAG:?}" \
  --evidence-file /path/to/component-release-evidence.json \
  --hub-tracker-reconciliation-outcome complete \
  --child-release-state merged \
  --json

scripts/development-workflow/component-milestone-reconciliation.sh inspect-parent \
  --parent-issue "${PARENT_EPIC_ISSUE:?}" \
  --delivery-manifest "${DELIVERY_BUNDLE_MANIFEST:?}" \
  --require-finalized \
  --json
```

If the helper reports `component_release_pending`,
`component_release_not_ready`, `component_target_mismatch`,
`component_tag_missing`, `parent_blocked`, `parent_partially_released`, or
`parent_not_released`, stop before tracker milestone or release-status mutation
and report the emitted `required_next_action`.

---

## Step 2: Create the Release Branch

<!-- workflow-shell-contract: bash-zsh -->
```bash
git checkout -b "$RELEASE_BRANCH"
```

---

## Step 3: Update CHANGELOG

In `CHANGELOG.md`:

1. Validate and assemble pending changelog fragments into the release section:

   <!-- workflow-shell-contract: bash -->
   ```bash
   bash scripts/development-workflow/changelog-fragments.sh validate
   bash scripts/development-workflow/changelog-fragments.sh assemble --version "X.Y.Z" --date "YYYY-MM-DD"
   ```

   `assemble` writes `## [X.Y.Z] - YYYY-MM-DD`, creates a fresh empty
   `## [Unreleased]` section, carries any legacy bullets that still exist in
   the old `[Unreleased]` block, merges the pending fragment bodies by
   changelog kind, and deletes the assembled fragment files. These are ordinary
   uncommitted release-branch edits that must be included in the release commit.

2. **Polish or trim the assembled `## [X.Y.Z]` content**. Accumulated entries often read like a raw merge log: too long, repetitive, or full of implementation detail. Tighten them so the release is easy to scan:
   - Prefer **short, scannable bullets**: one clear outcome or change per line where possible.
   - **Merge or drop** near-duplicates; keep a single bullet for a feature or fix instead of one per PR or sub-task unless each line adds distinct user value.
   - **User- or operator-facing language**: what changed for readers of the changelog, not file names or refactors unless those matter externally.
   - **Drop or shorten** internal-only notes (e.g., test-only, doc nits) unless they are meaningful to consumers of the release.
   - If a subsection (Added, Changed, Fixed, etc.) is crowded, **summarize** into fewer high-signal bullets rather than listing every incremental commit.
   - Stay faithful to what shipped: polish for clarity, do not invent or remove substantive release notes without human agreement.

3. **Reference-style link definitions** (Keep a Changelog): at the bottom of the file, update or add link definitions so version headers remain clickable comparison links on GitHub. **Do not remove** existing definitions; update them to include the new version.
   - `[Unreleased]`: `https://github.com/<owner>/<repo>/compare/vX.Y.Z...HEAD`
   - `[X.Y.Z]`: `https://github.com/<owner>/<repo>/compare/v<previous>...vX.Y.Z`
   - Retain (or add) definitions for all other version headers. Use the same tag format as your CI (e.g. `v1.2.0` if auto-tag-release uses that).

---

**Template repository only** — keep the list of the template's development
folders complete, and include the change in the release commit. Repositories
created from the template ignore the listed folders (#2308):

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/template-development-folders.sh --write
```

Outside the template the command reports `not_template` and changes nothing.

---

## Step 4: Bump Version in Manifests

Update the version field in any manifest files that track it (e.g., `package.json`, `pyproject.toml`, `Cargo.toml`). Ask the human which files apply if it's not obvious.

---

## Step 5: Commit

```
chore(release): v[X.Y.Z]
```

---

## Step 6: Push and Open Release PR(s)

<!-- workflow-shell-contract: bash-zsh -->
```bash
git push -u origin "$RELEASE_BRANCH"
```

**If `RELEASE_BASE` is `main`** (the resolved release base for a trunk-based
product repository — for example a product with `default_branch: main` and no
explicit `release.base` override), the production and backport targets are
identical. Opening a second PR with the same head and base as the first is
impossible (`gh pr create` fails: a PR from `RELEASE_BRANCH` to `main` already
exists) and there is no separate branch to keep in sync. Use the **one-PR
flow**: open only the production PR below, skip the backport PR entirely, and
treat every later step that references the backport PR (§7.5, Step 8 backport
merge, Step 9 two-merged-PR checks) as satisfied by that single PR. Continue to
Step 7.

Otherwise, open **two** PRs from the release branch using `gh pr create`:

| PR                 | Target    | Purpose                                                      |
| ------------------ | --------- | ------------------------------------------------------------ |
| Production release | `main`    | Ships to production                                          |
| Backport           | `RELEASE_BASE` | Keeps the source branch in sync — **mandatory**, prevents branch drift |

Use title `chore(release): v[X.Y.Z]` for both. Include the CHANGELOG entries for this version in the PR body.

Example:

<!-- workflow-shell-contract: bash-zsh -->
```bash
# 1) Production release PR (configured release branch -> main)
gh pr create --base main --title "chore(release): v[X.Y.Z]" --body-file /tmp/release-notes.md

# 2) Backport PR (configured release branch -> release base) — skip when RELEASE_BASE=main
gh pr create --base "$RELEASE_BASE" --title "chore(release): v[X.Y.Z]" --body-file /tmp/release-notes.md
```

Opening PRs is **not** a terminal condition. Continue with Step 7 for the production PR before telling the human the release is ready to merge.

---

## Step 7: Drive Production PR Readiness (`main` Target Only)

Apply only to the **release PR that targets `main`**. Do **not** apply the regression-label requirement to the backport PR to `RELEASE_BASE` (that PR may still run other CI; this step scopes expensive label-gated e2e/regression to production).

**No external reviewer tools for release PRs.** External automated reviewers (Haystack, CodeRabbit, PR-Agent, Claude Code Action, etc.) are not required for release PRs and must not be waited on. Every change in a release PR was already reviewed when its feature/fix PR merged into the resolved release base. Running `pr-review-loop.sh` on a release PR automatically exits with `RESULT=skipped` (release PR guard fires) — treat that as a clean non-blocking result and proceed directly to release artifact validation and CI.

Note: release PRs use a simplified readiness flow (the CI loop step routes `ready-for-human-review` through `apply-readiness-labels.sh` after CI is green, revalidating live CI and the current head SHA like every other readiness surface) and do not run Protocol 91's Step 8a/8b label checklist.

### 7.1 Resolve the production PR number

Identify the open PR from the resolved release branch to `main`, for example:

<!-- workflow-shell-contract: bash-zsh -->
```bash
gh pr list --head "$RELEASE_BRANCH" --base main --state open --json number --jq '.[0].number'
```

If multiple or zero matches, stop and resolve with the human.

### 7.2 Validate release artifacts

Before applying any labels or starting CI, confirm the release artifacts are correct:

1. **CHANGELOG version header**: verify `## [X.Y.Z] - YYYY-MM-DD` is present and the version matches the release target.
2. **Link definitions**: confirm the `[Unreleased]` and `[X.Y.Z]` reference-style link definitions at the bottom of `CHANGELOG.md` have been updated.
3. **Version bump**: if a manifest file (`package.json`, `pyproject.toml`, etc.) is versioned, verify the bump is present.

If any artifact is missing or incorrect, fix it on the release branch, push, and verify again before continuing.

**Downstream script-bug review**: Before labeling the production PR
`ready-for-human-review`, search for open workflow-framework GitHub issues that
were filed from downstream sync retrospectives. When `issue_tracker.provider` is
`github_projects`, use `list_open_framework_items.sh` — the only supported
entrypoint for this read (#1583) — instead of the legacy `workflow` label:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/list_open_framework_items.sh
```

Read `FRAMEWORK_ITEMS_LOOKUP_STATUS` (exact key; the third key,
`FRAMEWORK_ITEMS_JSON`, has no `LOOKUP_` segment):

- `ok` or `empty` — the lookup completed; review `FRAMEWORK_ITEMS_JSON`
  (empty on `empty`) as the open-item list.
- `unavailable` — the lookup could not be performed. **Continue** the
  release flow; state in this step's output that the lookup was not
  performed and why (`FRAMEWORK_ITEMS_LOOKUP_REASON`); do **not** record
  the downstream script-bug review as satisfied — it did not run.

In a **consumer repository**, `list_open_framework_items.sh` delegates to
`list_open_workflow_type_issues` (its Workflow-only filtering is unchanged). In
a **framework-mode repository**, it returns every open, non-terminal board
item regardless of Type — because this template repository refuses to file
new `Workflow`-typed items (#1583), so a Workflow-only filter would
silently stop discovering this repository's own open framework work.

When the provider is `github_issues`, use the repository's configured
classification convention. Older repositories may still use:

<!-- workflow-shell-contract: bash-zsh -->
```bash
gh issue list --label workflow --state open --limit 200
```

If any known script bugs remain open and affect code in this release, address them
in the release branch or document the decision to defer with a comment on the issue.

### 7.3 Regression label (release / `main` PR only)

Apply the `ready-for-regression` label to the **production PR only** so
configured real regression checks, or an explicitly enabled placeholder, can run
(see [`integrations/e2e-regression.md`](../integrations/e2e-regression.md) and
`.github/workflows/e2e-regression.yml`).

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/apply-readiness-labels.sh \
  --pr <pr_number> --label ready-for-regression
```

This mirrors Step 7b in `91` for implementation PRs, but scoped here to the release PR targeting `main`. The helper classifies `release/*` heads as non-implementation, so it skips the reviewer leg entirely — no reviewer check run is required — while still enforcing the CI leg; `ready-for-regression` permits pending non-reviewer checks (the label triggers the regression workflow), so a freshly opened release PR is not deadlocked. Treat `RESULT=refused` as a stop: fix or wait per the printed `REASON`, then re-run. The release PR's content was already reviewer-gated on each constituent implementation PR.

### 7.4 CI loop

Run `pr-ci-loop.sh` and wait until required checks settle (including the e2e/regression check when configured):

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/pr-ci-loop.sh <pr_number>
```

| Result    | Action                                                                                                                                                                                                                             |
| --------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `green`   | Route `ready-for-human-review` through the readiness helper — never a direct label edit (see [`92-pr-readiness-signal-protocol.md`](92-pr-readiness-signal-protocol.md); the helper revalidates live CI and the current head SHA immediately before applying the label): `./scripts/development-workflow/apply-readiness-labels.sh --pr <pr_number> --label ready-for-human-review`. The production PR is then ready for human merge review. |
| `red`     | Apply `needs-fixes`, fix, push, then return to the artifact validation step (§7.2) and repeat through the CI loop step (§7.4).                                                        |
| `timeout` | Escalate to a human; do not apply `ready-for-human-review`.                                                                                                       |

### 7.5 Backport PR (`RELEASE_BASE` target)

Skip this step under the one-PR flow (`RELEASE_BASE=main`, §Step 6) — there is
no separate backport PR to drive.

Otherwise: do **not** require `ready-for-regression` on the backport PR as part of this protocol. It may proceed on its own CI; merge order remains: **merge `main` first**, then backport.

---

## Step 8: Inform the Human

Under the one-PR flow (`RELEASE_BASE=main`), there is only one PR to merge:

1. **Merge the production PR** — the tag `v[X.Y.Z]` is created automatically by CI on merge (`.github/workflows/auto-tag-release.yml`)
2. Run Step 9 post-merge cleanup after it is merged

Otherwise, when the production PR is ready (or clearly escalated):

1. **Merge the `main` PR first** — the tag `v[X.Y.Z]` is created automatically by CI on merge (`.github/workflows/auto-tag-release.yml`)
2. Then merge the `RELEASE_BASE` backport PR
3. Run Step 9 post-merge cleanup only after both PRs are merged

> **Use regular merge commits — not squash or rebase.** Squash-merging release PRs breaks the gitflow history chain: `main` won't share commit ancestors with the release base, causing future comparisons to show accumulated historical divergence instead of just new changes. Regular merge commits preserve the relationship so `git log main.."$RELEASE_BASE"` accurately reflects pending work.

If Step 7 escalated or CI timed out, report status and blockers before merge.

### 8.1 Admit the complete two-PR release session

After both PRs pass current-head review, CI, readiness, risk and authority gates,
and before any merge-owned audit or mutation, follow
[Protocol 94 section 3.6](94-batch-merge-protocol.md#36-merge-session-admission-and-recovery).
The manifest declares `releasePair` with `version`, `productionPr` and
`backportPr`, and selects exactly those PRs in production/backport order. They
bind the same repository, checkout, reviewed head and release branch; production
targets `main`, backport targets the approved distinct `RELEASE_BASE`. Component
releases also declare `productRepo` and absolute persisted `evidenceFile`.
The single-PR route keeps its existing session contract.

`begin` inspects the reviewed release commit without mutation. It freezes the
finalized changelog section plus omitted shipped items proved by exhaustive
owning-project pagination and closing/cross-referenced PR ancestry in the selected
release repository. Recovery verifies tracker duties against the frozen Project ID.
No current tag, Release date
or previous-tag date is needed. Unknown, ambiguous or truncated membership
defers the whole operation. Issue stamps, tracker transitions, GitHub milestone
finalization, branch cleanup/retention and declared audits all contribute to
admission; by default, an unaffordable pair admits no prefix. Existing gates and deletion
permissions still apply.

For a release whose complete work cannot fit one quota window, add top-level
`"releaseAdmission": {"mode": "staged", "trackerBatchSize": 1}` to this same
complete manifest. Follow Protocol 94 §3.6's staged exception: retain both PRs,
all issues and every owned duty in one journal, and admit only the complete
current frozen stage. The order is production merge/verification, publication
verification, backport merge/verification, branch cleanup/retention, issue
batches, marker finalization and cleanup/audit completion. Backport still
requires a verified regular production merge and matching published tag/Release;
tracker mutation still requires both regular merges and verified branch policy.

Batch size is a positive integer up to 100, defaulting to one issue. Every batch
contains that issue scope's release stamps and tracker transitions with separate
independent read-backs. A batch must fit with reserve and estimation margin;
the helper never splits a batch after freezing. Version 2 reports only the
current stage's projected future work, avoiding repeated charges for completed
tracker writes and local Git/REST branch proofs. This remains a conservative
heuristic, not reserved quota or a guaranteed upper bound.

Continue using the same `run-step` and `prepare-release-post-merge-cleanup.sh
--merge-session` entrypoints. The staged cleanup driver executes the frozen
issue batches directly and verifies each duty before the next stage. Its final
barriers require the retained independent proofs for every duty; they do not
rerun all tracker mutations or accept best-effort success as completion.
If a new stage lacks quota, stop with `Deferred`, report historical merges and
pending work, and explicitly resume the same session after reset. Waiting or
Interrupted still requires verified recovery without resubmitting a merge or
replaying an uncertain provider mutation. Recovery's provider read-backs are
also budgeted by the frozen batches, including completed duties in their cost.
When recovery spans quota windows, the same recovery generation retains its
verified prefix; `stagedRecoveryPending`, `recoveryEstimate` and `recoverySample`
identify the outstanding read work. Repeat explicit `resume` after reset until
recovery and current-stage admission succeed. The cleanup driver then reuses
those durable proofs instead of reading every completed batch again. It also
reuses independently verified provider proofs during uninterrupted or repeated
cleanup; uncertain duties still require live reconciliation. PR, publication
and branch-policy checks remain live. Staging grants no additional review,
risk, admin or deletion authority. Ordinary/legacy sessions remain whole-set.

Use `run-step` for the authorized regular production merge with explicit
`--repo` and `--match-head-commit`, preserving its argv. Execute `merge_verify`,
then the derived `publication` step with a read-only child such as `true`.
Publication requires the two-parent production merge containing the reviewed
head, a version tag dereferencing to that merge, and a published non-draft
GitHub Release. The backport edge rechecks that proof immediately before its
regular merge. Only production's shared cleanup barrier and audits explicitly
marked `deferUntilPairCleanup: true` may remain pending at this edge. Final
deferred audits run after shared cleanup verifies.

<!-- workflow-shell-contract: bash-zsh -->
```bash
python3 scripts/development-workflow/workflow-merge-budget.py run-step \
  --session "$MERGE_SESSION" --repo "$RELEASE_REPO" --pr "$MAIN_PR" \
  --phase publication --step publication -- true
```

Queue/auto-merge submission stops the sequence in Waiting. Interrupted execution
preserves merged, uncertain and pending facts. Explicit `resume --session` reads
PR, publication, stamp, tracker, marker and audit state before admitting known
outstanding work. Never resubmit an uncertain merge or replay an uncertain stamp
from helper stdout.

---

## Step 9: Post-Merge Cleanup (Branch + Tracker)

Run this step only after the release PR(s) from `RELEASE_BRANCH` are merged:
both PRs under the normal two-PR flow, or the single production PR under the
one-PR flow (`RELEASE_BASE=main`).

### 9.1 Verify merged state before deletion

Confirm the release branch has:

- One merged PR to `main`
- One merged PR to `RELEASE_BASE` (the same PR as above under the one-PR flow — `RELEASE_BASE=main` reuses the production PR)
- No remaining open PRs to either base

If either merged PR is missing, or one PR is still open, stop. Do **not** delete the release branch and do **not** run release stamping or tracker release transitions.

Before running cleanup, derive the explicit shipped issue set from the finalized
`## [X.Y.Z]` section in `CHANGELOG.md`. Use only issue references that actually
shipped in that release section. Prefer the helper's `--from-changelog` parser,
or pass the same explicit scope with `--issue` / `--issues`. Do not infer release
scope from the whole project board.

`--from-changelog` is not unconditionally safe on its own while integration
branches exist (#1512). The helper also runs `detect_omitted_merged_items()`,
which used to auto-add any Merged item that had a merged PR — and a PR merged
into an in-flight `develop-<slug>` is merged, closed, and inside the release
window while none of its code is in the tag. Downstream this stamped 16 issues
onto a release whose changelog named two. Auto-add is now gated on the merge
commit being an ancestor of the release tag; anything else is reported
**report-only** and surfaces as `TRACKER_INCOMPLETE`. Read that report rather
than assuming the changelog-derived scope was the only thing stamped, and pass
`--issue` / `--issues` for anything the report names that genuinely shipped.

For the **Linear** provider, `--from-changelog` does **not** treat CHANGELOG
regex matches as Released scope on their own (#1982; sibling of the GitHub
milestone false-positive class in #1328). The CHANGELOG is only a complement: a
missing file or version section prints
`CHANGELOG_SECTION_UNAVAILABLE version=vX.Y.Z (Linear scope derived from merged
PRs only)` and does not block scope derivation. Scope is Linear IDs from
**merged PRs** in the previous-tag..verified-release-ref commit range (release
tag as `refs/tags/...` or `--release-head`; never checkout `HEAD` or
unqualified names that could resolve a same-named branch): each commit is
resolved to its PR(s) only via GitHub `commits/<sha>/pulls` against the
checkout/component repository (not an inherited `GH_REPO` override; subject
`#N` / `Merge pull request #N` is never sufficient evidence). A well-formed
empty JSON array `[]` means the commit has no associated PR (for example a
direct push or a locally created merge commit): it contributes no IDs, emits
`RELEASE_SCOPE_COMMIT_WITHOUT_PR sha=<short>` once per SHA, and does **not**
make the scope incomplete. Empty response body, non-array JSON, `[null]`,
`[{}]`, or any element missing an integer `number` or a `merged_at` /
`merged` / `mergedAt` field is malformed evidence and produces
`RELEASE_SCOPE_INCOMPLETE` with that SHA listed. A PR is accepted when merged
and its merge/head commit is in the range, regardless of base branch.
Documentation-stage (`spec/*`, `implementation-plan/*`) and release/backport
branches are skipped (`documentation_stage_pr_only` /
`release_or_backport_branch_pr`); all other merged prefixes (including
`chore/`, `ci/`, `feature/`, `fix/`, …) count as Released shipping evidence.
IDs are taken from each PR's `headRefName` / REST `head.ref` and `title` —
not from commit text or PR body. Changelog-only mentions (including expanded
ranges such as `LEA-298–LEA-301`) are omitted as
`RELEASE_SCOPE_SKIPPED issue=<ID> reason=changelog_mention_without_merged_pr`.
Previous-tag selection first resolves a **canonical SemVer tag namespace**
(`resolve_release_tag_identity` in
`prepare-release-post-merge-cleanup.sh`) from local ∪ remote evidence for the
bare/`v` spellings of the requested version (Linear-only requested tag
spelling from the raw CLI; component prefixes such as `mobile-v…` have a
single spelling and no bare/`v` counterpart). That resolution is **identical
with and without `--release-head`** (`current_ref` does not change spelling —
never adopt a co-pointing component tag). Rules: (1) exactly one existing
spelling among local/remote tags → adopt that spelling (e.g. request
`v1.1.0` with only `1.1.0` present → namespace `1.1.0`); (2) both bare and
`v` exist and every local/remote SHA agrees on one commit → keep the
**requested** spelling; (3) local↔remote disagreement for one name, or
bare vs `v` pointing at different SHAs →
`RELEASE_SCOPE_INCOMPLETE reason=ambiguous_release_tag_namespace` (stderr also
prints `ambiguous_release_tag_namespace version=<requested> (bare/v spellings
or local/remote tag SHAs disagree)`); (4) neither spelling exists → keep the
requested spelling (never invent a `v-` prefix). Only after that identity is
fixed does previous-tag selection use **that namespace's PREFIX** and SemVer
2.0.0 precedence (prerelease < release; build metadata ignored); invalid
prerelease identifiers are ignored (`SEMVER_TAG_IGNORED`); `first_release`
only when no same-prefix remote tag is strictly lower. Shallow clones, remote
tag-list failures, or a preceding remote tag whose peeled commit is missing
locally or disagrees with a local tag of the same name emit
`RELEASE_SCOPE_INCOMPLETE reason=previous_release_boundary_unavailable` (scope
resolution never `git fetch`es — for a shallow clone run
`git fetch --unshallow origin`, otherwise fetch tags, and rerun). A fully resolved range
with zero Linear IDs is an empty scope (not `RELEASE_SCOPE_INCOMPLETE`). If the
release ref is unavailable or PR resolution fails for any commit in range
(including malformed `commits/<sha>/pulls` evidence), the helper emits
`RELEASE_SCOPE_INCOMPLETE` (`reason=release_ref_unavailable` or
`unresolved_shas=...`) and fails closed. Explicit `--issue` / `--issues` are
unioned with the derived scope and never filtered. GitHub Projects / GitHub
Issues `--from-changelog` behavior is unchanged by #1982 (missing CHANGELOG
file/section still fails closed).

For **GitHub Projects / GitHub Issues**, a release section can cite an older
issue as context, for example "follow-up to v1.20.0 (#1552)" (#1328). When a
reference in the release section is also cited in an earlier release section,
the helper reads that issue from GitHub. If the issue is closed and its
milestone is a release older than the one being cleaned up, the reference is
left out of the changelog-derived scope and reported as
`RELEASE_SCOPE_SKIPPED issue=<N> reason=shipped_in_earlier_release
milestone=<earlier> version=<current> changelog_section=<section>`. A
prerelease milestone of the same version does not count as earlier. Any other
answer keeps the issue in scope, as before: an open issue, no milestone, a
milestone that is not a release version, or a different version prefix. A
failed read also keeps it and prints `RELEASE_SCOPE_HISTORY_UNVERIFIED
issue=<N> reason=<issue_read_failed|repository_unavailable>`, so check that
issue by hand. References cited only in the current section are never read.
A historical reference to an issue that no earlier section lists is still
treated as shipped; pass the intended scope with `--issues` in that case.
Explicit `--issue` / `--issues` are never filtered.

#### Linear release scope decision gate (consistency matrix)

Mirror surfaces: this subsection, [`integrations/linear.md`](../integrations/linear.md)
(Release Stamping / `--from-changelog`), and
`prepare-release-post-merge-cleanup.sh` filter helper stdout/stderr. Examples
live in `scripts/development-workflow/tests/test-prepare-release-tracker-cleanup.sh`
(Linear `#1982` block).

| Gate input / condition | Allowed outcome | Required next action | Operator signal |
| --- | --- | --- | --- |
| `--from-changelog` with missing CHANGELOG file or version section (Linear only) | Scope derivation continues from merged PRs; changelog IDs treated as complement | Run merged-PR filter; do not treat changelog regex as authoritative | `CHANGELOG_SECTION_UNAVAILABLE version=vX.Y.Z (Linear scope derived from merged PRs only)` on stderr |
| Canonical tag namespace: exactly one bare/`v` spelling exists in local ∪ remote tags for the requested version (e.g. request `v1.1.0`, only `1.1.0` present) | Adopt that sole existing spelling as the release namespace; then select previous same-prefix SemVer tag. **Same with and without `--release-head`.** | None when evidence is intentional; ensure the adopted spelling is the repo's real namespace | Boundary proceeds under the adopted spelling (no `ambiguous_release_tag_namespace`) |
| Canonical tag namespace: both bare and `v` spellings exist and all local/remote evidence agrees on one SHA | Keep the **requested** spelling (as-given wins). **Same with and without `--release-head`.** | None when tags are intentionally dual-aliased to one commit | Boundary proceeds under the requested spelling |
| Canonical tag namespace: conflicting evidence (local vs remote SHA for one spelling, or bare vs `v` pointing at different SHAs) | Incomplete scope (fail closed). **Same with and without `--release-head`.** | Align or delete conflicting tags so bare/`v` and local/remote agree on one SHA, then rerun; or pass explicit `--issue` / `--issues` and do not stamp inferred IDs | `RELEASE_SCOPE_INCOMPLETE reason=ambiguous_release_tag_namespace`; stderr `ambiguous_release_tag_namespace version=<requested> (bare/v spellings or local/remote tag SHAs disagree)`; exit non-zero unless `--best-effort` |
| Previous semver tag boundary unavailable (shallow clone, remote tag-list failure, preceding commit missing locally or local tag disagrees with remote peeled SHA; never fetch during resolution) | Incomplete scope; no Released transitions on inferred IDs | Shallow clone: `git fetch --unshallow origin`; otherwise `git fetch --tags origin` (or fix remotes); then rerun, or pass explicit `--issue` / `--issues`; do not stamp | `RELEASE_SCOPE_INCOMPLETE reason=previous_release_boundary_unavailable` (+ unshallow or fetch-tags instruction); exit non-zero unless `--best-effort` |
| Release tip ref unavailable (`--release-head` absent and `refs/tags/...` cannot be verified; unqualified names are not accepted) | Incomplete scope | Supply verified `--release-head` or fix tags; or pass explicit issues | `RELEASE_SCOPE_INCOMPLETE reason=release_ref_unavailable`; exit non-zero unless `--best-effort` |
| Any commit in range: `commits/<sha>/pulls` returns well-formed `[]` | Scope stays complete; commit contributes no IDs (direct push / local merge) | None required; other commits' PR IDs still proposed | `RELEASE_SCOPE_COMMIT_WITHOUT_PR sha=<short>` once per SHA |
| Any commit in range: `commits/<sha>/pulls` fails, empty body, non-array JSON, `[null]`, `[{}]`, or any element missing an integer `number` or a `merged_at`/`merged`/`mergedAt` field | Incomplete scope (fail closed) | Investigate GitHub/API evidence; pass explicit `--issue` / `--issues` for known shippers | `RELEASE_SCOPE_INCOMPLETE unresolved_shas=<sha[,…]>`; exit non-zero unless `--best-effort` |
| Merged PR in range with only `spec/*` or `implementation-plan/*` head branch | ID omitted from Released scope | None if documentation-only; use explicit `--issue` if it truly shipped | `RELEASE_SCOPE_SKIPPED issue=<ID> reason=documentation_stage_pr_only` |
| Changelog or range-expanded mention without merged implementation PR evidence | ID omitted | Confirm item did not ship; add `--issue` only when human confirms shipment | `RELEASE_SCOPE_SKIPPED issue=<ID> reason=changelog_mention_without_merged_pr` |
| Merged implementation-stage PR in verified range (`feature/*`, `fix/*`, `refactor/*`, `hotfix/*`) with Linear token in head ref/title | ID kept in proposed scope | Proceed with tracker transitions when rest of cleanup gates pass | `TRACKER_ISSUES=<ID[,…]>` / filter `KEEP` lines |
| Fully resolved range with zero Linear IDs | Empty scope success (not incomplete) | Pass `--issue` / `--issues` or accept no tracker transitions | Filter ends with `OK`; may surface `TRACKER_INCOMPLETE=1 REASON=no_issue_scope` when no explicit issues |
| Explicit `--issue` / `--issues` on CLI | Always unioned; never SKIP-filtered | Treat as human-confirmed scope regardless of changelog/PR filter | Listed IDs remain in `ISSUE_NUMBERS` even when filter skips changelog-only IDs |
| `--best-effort` accepted | Incomplete/empty scope may exit 0 without blocking cleanup | Operator must read `RELEASE_SCOPE_*` / `TRACKER_INCOMPLETE` logs; do not assume full scope stamped | Non-zero paths above may downgrade to logged incomplete + exit 0 |

### 9.2 Preferred command (single entry point)

Use the helper script:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/prepare-release-post-merge-cleanup.sh "$RELEASE_BRANCH" --backport-base "$RELEASE_BASE" --from-changelog
```

For the admitted two-PR session, pass its same authoritative journal:

<!-- workflow-shell-contract: bash-zsh -->
```bash
bash scripts/development-workflow/prepare-release-post-merge-cleanup.sh \
  "$RELEASE_BRANCH" --backport-base "$RELEASE_BASE" --merge-session "$MERGE_SESSION" --json
```

The session route consumes frozen scope and verifies both regular merges and
publication before follow-up. Version identity accepts the existing optional
`v` prefix, while frozen scope and cleanup preserve the validated release
branch's spelling and component publication retains its opaque evidence tag.
Before merge execution, the session validates effective option values and
refuses conflicting booleans, alternative-method/deletion assignments or
aliases, and unknown CLI surfaces; accepted argv remains unchanged.
The existing cross-repository remote-cleanup veto remains frozen: pairing
cannot add deletion of a same-named origin branch for a fork head.
Every provider mutation has its own durable intent
and read-back. Authorized product branch cleanup or policy retention is
independently verified before any release stamp, Released transition or marker
closure; a dirty base checkout leaves those provider duties untouched.
Best-effort zero exits and deferred Linear guidance cannot
complete a duty. Retention requires the branch to remain present. Linked
worktrees remain intact. If the base is already checked out in another frozen
participant, cleanup fast-forwards that clean checkout and detaches the selected
checkout onto the updated base before authorized branch deletion. Tracked changes
or an unfrozen base checkout leave cleanup pending; other release checkouts must
switch away before branch deletion.
Component invocations retain their `--repo`, `--repo-root`, `--evidence-file`,
identity checks and local cleanup lock. Only the session JSON document goes to
stdout; progress goes to stderr. Production's cleanup barrier completes after
shared backport cleanup independently verifies. Complete declared final
disposition/ledger audits before claiming Completed, with the recovery command
and Ground-Truth Completion Verification.

For workflow-hub component releases, run cleanup from the hub checkout and pass
the same selected product repository plus the persisted evidence file:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/prepare-release-post-merge-cleanup.sh \
  "$RELEASE_BRANCH" \
  --repo <product-repo> \
  --repo-root "$(pwd)" \
  --evidence-file /path/to/component-release-evidence.json \
  --from-changelog
```

The script performs all required checks and actions in order:

1. Verifies both merged PRs exist (`main` and `RELEASE_BASE`) and no open PR remains.
2. In workflow-hub component mode, re-resolves the current release target and
   rejects mismatched repository identity, release correlation key, artifact
   owners, or `contract_revision` before mutation.
3. Acquires a per-release cleanup lease keyed by `release_correlation_key`.
4. Deletes remote branch `RELEASE_BRANCH` in the artifact-owning checkout (or
   logs that it is already absent).
5. Deletes local branch `RELEASE_BRANCH` in the artifact-owning checkout when safe.
6. Records the production release version on each explicit in-scope tracker item.
7. Transitions explicit in-scope tracker items from merged-to-integration to released-to-production.

Use `--issues <issue1,issue2,...>` or repeated `--issue <issue>` only when the
CHANGELOG section cannot be used and a human has confirmed the shipped issue
scope.

For the Linear provider, pass `--linear-readback <file>` once the release
label and `Released` status are applied, so cleanup can verify completion from
an independent read of every in-scope item (see 9.4). The flag is rejected for
other providers, for an unreadable file, and together with `--merge-session`.

### 9.3 Manual equivalent (when script cannot be used)

<!-- workflow-shell-contract: bash-zsh -->
```bash
# verify merged PRs first (examples)
gh pr list --head "$RELEASE_BRANCH" --base main --state merged --json number
gh pr list --head "$RELEASE_BRANCH" --base "$RELEASE_BASE" --state merged --json number

# delete remote branch (only after both merges)
git push origin --delete "$RELEASE_BRANCH"

# delete local branch (switch away first if currently checked out)
git switch "$RELEASE_BASE"
git branch -D "$RELEASE_BRANCH"
```

If local deletion fails because the branch is checked out in another worktree, switch away in that worktree and retry.

### 9.4 Release stamp + tracker transition for in-scope items

Use the provider-routed release-stamp operation documented in [`issue-tracker.md`](../integrations/issue-tracker.md) and the same GitHub Projects v2 status update path documented in [`github-projects.md`](../integrations/github-projects.md). The helper script accepts explicit issue numbers (`--issue`/`--issues`) to keep scope safe.

- Default status names: `Merged` and `Released`
- Optional env overrides:
  - `GITHUB_PROJECT_STATUS_MERGED`
  - `GITHUB_PROJECT_STATUS_RELEASED`
- GitHub providers stamp releases with a Milestone named `vX.Y.Z`, assign it to each shipped issue, and close the milestone after cleanup succeeds.
- Unsupported providers log a release-stamp skip/warning and continue; release stamping is best effort and must not block status transitions.
- Linear providers require MCP/API completion after shell cleanup. If the helper
  emits `TRACKER_ACTION=linear_mcp_or_api_required`, make sure the release
  label (`release_label_prefix` + version, default `release/vX.Y.Z`, including
  hotfix versions) exists for each owning team, apply it, and transition every
  listed `TRACKER_ISSUES` item from `Merged` to `Released` with Linear MCP/API.
  Then read every in-scope item back independently, write the reads to a
  `linear_release_readback.v1` file (schema in
  [`integrations/linear.md`](../integrations/linear.md#verified-release-completion)),
  and re-run cleanup with `--linear-readback <file>`. Cleanup prints one
  `LINEAR_RELEASE_ITEM` line per item (`verified`, `missing_label`,
  `not_released`, `missing_label_and_not_released` or `not_verified` with its
  reasons), a `LINEAR_RELEASE_LABEL_ACTION` line when no usable read shows the
  release label, the counts, and `LINEAR_RELEASE_OUTCOME=complete` or
  `incomplete`. Complete ends the run with exit 0 and no handoff. Incomplete
  keeps the handoff, names the items in `TRACKER_ISSUES_UNVERIFIED`, and exits
  non-zero unless `--best-effort` is passed. Projects that configure a
  Linear `release_field` keep the handoff without verification.

Only transition work items explicitly confirmed as part of the shipped release. Do not bulk-move all project items in `Merged` unless a human explicitly asks for that scope.

### 9.5 Completion gate

The release is not complete until branch cleanup succeeds and tracker transitions
either succeed or a human explicitly accepts `--best-effort` handling. A cleanup
run that emits `TRACKER_INCOMPLETE=1` is a handoff signal, not a success state:
complete the named tracker action and rerun/verify before reporting the release
closed.

A Linear release with label-based stamping (no `release_field`) and a
resolved, non-empty scope is complete only when cleanup reports
`LINEAR_RELEASE_OUTCOME=complete`. Release-field projects, empty or unresolved
scope, and `--merge-session` runs report no verification outcome and keep
their existing completion paths. `--best-effort` lets the run end without an
error, but the outcome stays Incomplete and the unverified items stay listed;
printed guidance or an operator's assertion never counts as verification.

If release stamping needs manual repair, use the provider-native release marker
for each shipped issue (for example, GitHub Milestone `vX.Y.Z`, Jira Fix
Version/s, or a Linear `release/vX.Y.Z` label/custom field) and then rerun or
manually complete the `Merged` -> `Released` status transition.

---

## Notes

- If `RELEASE_BASE` is branch-protected (requires PR to merge), the backport PR is the correct mechanism — do not attempt to push directly.
- If no CI workflow exists for auto-tagging, instruct the human to run after the `main` merge: `git tag v[X.Y.Z] && git push origin v[X.Y.Z]`
- Reference-style links follow [Keep a Changelog](https://keepachangelog.com/en/1.0.0/). Removing them makes version headers plain text instead of comparison links on GitHub.
