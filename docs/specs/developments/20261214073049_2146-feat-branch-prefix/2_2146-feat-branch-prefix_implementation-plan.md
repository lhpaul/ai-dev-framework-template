# `feat/` branch consumers — Implementation Plan

**Spec**: none (Refactor). The brief is issue #2146, a follow-up to #1401.
**Smoke test runbook**: [runbook](../../../testing/workflow/2146-feat-branch-prefix.smoke-test.md)

---

## Summary

**Approach**: every workflow consumer that classifies a branch or derives its issue number treats `feat/` exactly like `feature/`, using the existing shared definitions (`branch_prefix`, `workflow_branch_is_implementation`, `HEAD_REF_IMPL_KIND_RE`) where the call site can reach them, and an explicit `feat` alternative where it cannot (Python).

**Estimated complexity**: S

**Rationale**: small edits at known sites, each with a behavior test.

**Dependencies**: None.

---

## Verification Log

| Check | Command / query | Result |
| --- | --- | --- |
| Repo revision | `git rev-parse --short origin/develop` | `72f6f7b7` |
| Prefix comparisons, all quoting forms | search S1 below | The sites in Layer-by-Layer changes and in Out of scope. Other hits already list `feat`, are prose, construct a new `feature/` branch name, or (`workflow-batch-overlap.sh`) are a word list |
| Consumers of the edited units | search S2 below | See Consumers of the edited units |

S1:

```bash
grep -rnE "(^|[^A-Za-z_-])feature(/|\||\)| fix)|'feature'|\"feature\"" \
  scripts/development-workflow/*.sh scripts/development-workflow/*.py \
  scripts/lint/*.py .github/workflows hooks
```

S2:

```bash
grep -rnE 'workflow_branch_(ref|pr)_evidence[a-z_]*|workflow_gh_pr_evidence|validate-workflow-branch-name|validate-branch-reuse\.sh|run-nested-artifact-guard\.sh|issue_from_branch' \
  scripts docs .github
```

Both searches were run at the repo revision above. The issue also lists `local-ai-reviewer.sh`, `apply-readiness-labels.sh` and `tracker-status-for.sh`; #2183 fixed them after the issue was written.

---

## Cross-Cutting Operational Assumption Check

### Not applicable

**Result**: `Not applicable` — the change has no environment target, linked resource or canonical configuration value; the base is `develop`.

---

## Layer-by-Layer Changes

### Workflow scripts

All under `scripts/development-workflow/` unless a path is given. Behavior for every other prefix is unchanged.

| File | Site | Today with a `feat/` branch |
| --- | --- | --- |
| `run-item-scope-resolver.sh` | `issue_from_branch`, branch case in `resolve_token_kind` | `/run-item feat/...` does not resolve |
| `run-work-router.sh` | branch-token case | branch token is rejected |
| `run-nested-artifact-guard.sh` | `branch_matches_issue`, `artifact_stage` | an existing `feat/` branch for the issue is not detected |
| `discover-workflow-state.sh` | both `print_filtered_refs` patterns | branch is not listed |
| `workflow-lib.sh` | `workflow_branch_ref_evidence`, `workflow_branch_pr_evidence_from_json`, `workflow_gh_pr_evidence` | branch and PR evidence read `none` |
| `post-merge-qa-scope.sh` | the two merged-PR jq filters | merged PR is left out of QA scope |
| `validate-closing-keyword-scope.sh` | `IMPLEMENTATION_BRANCH_PREFIXES` | PR is not checked and not seen as a sibling owner |
| `workflow-batch-plan.sh` | PR lookup by slug and by issue number | PR is not found |
| `workflow-portfolio-scan.py` | every `feature/` literal: the dependency patterns, `issue_number`, and each implementation-prefix tuple (define the tuple once) | the branch is not counted as implementation work, so the scan can propose starting it again |
| `pr-review-loop.sh` | `append_compare_metrics_row` | metrics row says `other` |
| `scripts/lint/workflow-shell-guard-lint.py` | `GREP_PREFIXES` | an unanchored `grep feat/` is not flagged |

### Naming policy — decided

The human chose option A on 2026-12-14 (Fleet decision D37): new branches use `feature/`, a new `feat/` name is rejected with a clear message, and `feat/` stays recognised on branches that already exist.

- `validate-workflow-branch-name.sh`: a `feat/` name exits `2` with a message naming `feature/`. A new `--existing` flag accepts `feat/` under the same identifier and slug rules.
- `validate-branch-reuse.sh`: passes `--existing` when the branch exists locally or on the remote.
- `run-nested-artifact-guard.sh`: passes `--existing` under the same condition.

"Exists" means a local branch or a remote-tracking ref of that name, read when the caller runs. When neither read succeeds the branch counts as absent.

| Name given to the validator | `--existing` | Outcome |
| --- | --- | --- |
| `feat/` with a valid identifier and slug | no | exit `2`, message names `feature/` |
| `feat/` with a valid identifier and slug | yes | accepted |
| `feat/` with an invalid identifier or slug, or unsafe characters | either | exit `2`, the existing rejection for that defect |
| any other name | either | unchanged |

**Reversal**: revert the implementation PR. The change stores no data and renames no branch; a `feat/` branch accepted meanwhile stays usable through `branch_prefix`.

### Consumers of the edited units

| Unit | Consumer | Outcome with an existing `feat/` branch |
| --- | --- | --- |
| Name validator | `validate-branch-reuse.sh`, `run-nested-artifact-guard.sh` | accepted; their later checks decide |
| Name validator | either caller, branch does not exist | rejected, so no new `feat/` branch passes |
| Name validator | `security-advisory-classifier.sh` | lists the path only; no behavior |
| Evidence helpers | `workflow-batch-plan.sh`, `run-bounded-prelude.sh` (through `workflow_branch_pr_evidence` and its single-item form) | evidence reads `present`, so a stale Backlog item with a `feat/` branch continues |
| `issue_from_branch` | branch and PR target paths inside `run-item-scope-resolver.sh` | the issue number resolves |

### Out of scope

The GitHub workflow layer, because editing a non-test file under `.github/workflows` raises the PR to `high` risk under the delegated merge classifier. One follow-up issue, filed by the implementation PR, covers:

- `.github/workflows/pr-policy.yml` (`IN_SCOPE_PREFIXES`): a `feat/` PR skips the reviewer-loop completion guard. This is the most important of these.
- `.github/workflows/closing-keyword-scope.yml`: sibling fan-out ignores `feat/` even after the validator script changes.
- `.github/workflows/update-tracker-on-merge.yml`, together with `check-tracker-merge-mapping.sh`, which checks its prefix mapping.

---

## Testing Strategy

**Test types**: Unit (shell and Python harnesses under `scripts/development-workflow/tests/`).

**Key scenarios to test**:

1. For each row of the table, a `feat/` input gives the same result as the matching `feature/` input. This fails before the change and passes after it.
2. A non-implementation or unknown prefix (for example `chore/`) keeps its current result.
3. A new `feat/` name exits `2` and names `feature/`; an existing `feat/` branch passes `validate-branch-reuse.sh` and the nested-artifact guard.

**Coverage intent**: one `feat/` case per changed site, added to the site's existing suite, because each site is an independent comparison.

---

## Seed Data

None.

---

## Documentation Updates

- [ ] `scripts/development-workflow/README.md` — only where it lists accepted branch prefixes for a changed script.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A site starts matching a `feat/` branch another tool treats differently | Low | Low | Alias semantics are the ones `branch_prefix` has had since #1401 |
| Conflict with PR #2311 | Low | Low | That PR touches none of these files |

---

## Implementation Order

1. Add the failing `feat/` cases.
2. Change the shell sites, then the Python sites.
3. Apply **Naming policy — decided**.
4. Add `changelog.d/2146.fixed.feat-branch-prefix-consumers.md` with a `**Bold Title** (#2146):` bullet.
5. File the follow-up issue described in **Out of scope**.
