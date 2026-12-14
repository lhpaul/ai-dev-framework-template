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
| Repo revision | `git rev-parse --short origin/develop` | `2b6fed7d` |
| Literal `feature` comparisons | `grep -nE 'feature/\*\|feature/\)\|\^feature/\|"feature/\|feature\\\|' scripts/development-workflow/*.sh scripts/development-workflow/*.py` | The sites in the table below, plus sites that already list `feat` |
| Already covered | same search | `local-ai-reviewer.sh`, `apply-readiness-labels.sh`, `tracker-status-for.sh`, `post-merge-cleanup.sh`, `workflow-next-action.sh`, `run-epic-scope-resolver.sh`, `run-epic-delegated-gate.sh`, `run-epic-audit-trail.sh`, `run-epic-checkpoint-lifecycle.sh` need no change |
| Outside `scripts/` | `grep -rn 'feature' .github/workflows` | `closing-keyword-scope.yml` and `update-tracker-on-merge.yml` also compare `feature/` only |

The issue also lists `local-ai-reviewer.sh`, `apply-readiness-labels.sh` and `tracker-status-for.sh`; #2183 fixed them after the issue was written.

---

## Cross-Cutting Operational Assumption Check

### Not applicable

**Result**: `Not applicable` — the change has no environment target, linked resource or canonical configuration value; the base is `develop`.

---

## Layer-by-Layer Changes

### Workflow scripts

All under `scripts/development-workflow/`. Behavior for every other prefix is unchanged.

| File | Site | Today with a `feat/` branch |
| --- | --- | --- |
| `run-item-scope-resolver.sh` | `issue_from_branch`, branch case in `resolve_token_kind` | `/run-item feat/...` does not resolve |
| `run-work-router.sh` | branch-token case | branch token is rejected |
| `run-nested-artifact-guard.sh` | `branch_matches_issue`, `artifact_stage` | an existing `feat/` branch for the issue is not detected |
| `discover-workflow-state.sh` | both `print_filtered_refs` patterns | branch is not listed |
| `workflow-lib.sh` | `workflow_branch_pr_evidence_from_json`, `workflow_gh_pr_evidence` | PR evidence reads `none` |
| `post-merge-qa-scope.sh` | the two merged-PR jq filters | merged PR is left out of QA scope |
| `validate-closing-keyword-scope.sh` | `IMPLEMENTATION_BRANCH_PREFIXES` | PR is not checked and not seen as a sibling owner |
| `workflow-batch-plan.sh` | PR lookup by slug and by issue number | PR is not found |
| `workflow-portfolio-scan.py` | branch patterns (dependency members and `issue_number`) | issue number and dependency are not derived |
| `pr-review-loop.sh` | `append_compare_metrics_row` | metrics row says `other` |

### `validate-workflow-branch-name.sh` — naming policy, needs the human's OK

The validator accepts `feature/` only. The question was sent to the human on 2026-12-14:

- **A (recommended)**: keep rejecting `feat/` and say so: new branches use `feature/`; `feat/` is only an alias for branches that already exist.
- **B**: accept `feat/` as a valid prefix.

Implement only the option the human chose. With no answer, leave the validator unchanged, and the implementation PR says `Part of #2146` instead of closing it.

### Out of scope

The two `.github/workflows` files. Editing them raises the PR to `high` risk under the delegated merge classifier, so they go to a follow-up issue filed by the implementation PR.

---

## Testing Strategy

**Test types**: Unit (shell and Python harnesses under `scripts/development-workflow/tests/`).

**Key scenarios to test**:

1. For each row of the table, a `feat/` input gives the same result as the matching `feature/` input. This fails before the change and passes after it.
2. A non-implementation or unknown prefix (for example `chore/`) keeps its current result.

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
2. Change the shell sites, then the Python site.
3. Apply the validator option the human chose, if any.
4. Add `changelog.d/2146.fixed.feat-branch-prefix-consumers.md` with a `**Bold Title** (#2146):` bullet.
5. File the follow-up issue for the two `.github/workflows` files.
