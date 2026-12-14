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

## Rigor Rule Outcomes

| Rule | Outcome | Evidence or rationale |
| --- | --- | --- |
| 1 Sampling an external output | Not applicable | No design depends on free text produced outside the project; the only input classified is a git branch name |
| 2 One statement per fact | Satisfied | Sites, naming policy, consumers, merge risk and documentation edits each have one section |
| 3 Counts of artifacts | Satisfied | The pairs of sites named in the site table are the hits of search S1 in those two files |
| 4 Existence claims | Satisfied | Searches in the Verification Log |
| 5 Composed call sites | Satisfied | Consumers of the edited units |
| 6 Conditional obligations | Satisfied | The `--existing` condition names its callers; the README edits name their sections |

---

## Verification Log

| Check | Command / query | Result |
| --- | --- | --- |
| Repo revision | `git rev-parse --short origin/develop` | `72f6f7b7` |
| Prefix comparisons, all quoting forms | searches S1 and S5 below | The sites in Layer-by-Layer changes. Other hits already list `feat`, are prose, construct a new `feature/` branch name, or (`workflow-batch-overlap.sh`) are a word list |
| Consumers of the edited units | searches S2 and S3 below | See Consumers of the edited units |
| README sections naming prefixes | `grep -nE 'feature/|prefix' scripts/development-workflow/README.md` | Two sections concern a changed script: the `discover-workflow-state.sh` section (branch list) and the `validate-workflow-branch-name.sh` section; other hits are examples |

S1:

```bash
grep -rnE "(^|[^A-Za-z_-])feature(/|\||\)| fix)|'feature'|\"feature\"" \
  scripts/development-workflow scripts/lint .github/workflows hooks \
  --exclude-dir=tests
```

S2:

```bash
grep -rnE 'workflow_branch_(ref|pr)_evidence[a-z_]*|workflow_gh_pr_evidence|validate-workflow-branch-name|validate-branch-reuse\.sh|run-nested-artifact-guard\.sh|issue_from_branch' \
  scripts docs .github
```

S3:

```bash
grep -rnE 'issue_from_branch|resolve_token|branch_matches_issue|artifact_stage|print_filtered_refs|filter_(issues_referenced_by_)?merged_prs|is_implementation_branch|BRANCH_OWNS_ISSUE_PATTERN_PREFIX|open_implementation_pr_metadata|branch_identity|implementation_candidate|append_compare_metrics_row|GREP_PREFIXES|(run-item-scope-resolver|run-work-router|discover-workflow-state|post-merge-qa-scope|validate-closing-keyword-scope|workflow-batch-plan)\.sh|workflow-portfolio-scan\.py|workflow-shell-guard-lint\.py' \
  scripts .github/workflows
```

S4:

```bash
grep -nE 'workflow_branch_is_implementation|feat/|workflow_tracker_stage_for_branch' \
  scripts/development-workflow/local-ai-reviewer.sh \
  scripts/development-workflow/apply-readiness-labels.sh \
  scripts/development-workflow/tracker-status-for.sh
```

S4 finds the helper call or the `feat/` arm in each of those three scripts (`local-ai-reviewer.sh` and `apply-readiness-labels.sh` call `workflow_branch_is_implementation`; `tracker-status-for.sh` resolves its stage through `workflow_tracker_stage_for_branch`, which lists `feat/`).

S5, branch names built from a prefix variable:

```bash
grep -rnE 'feature/\$|feature/"\$|_prefix="(feature|refactor)"|prefix = .feature.|\$\{[a-z_]*prefix\}/' \
  scripts/development-workflow --exclude-dir=tests
```

The S5 hits in `workflow-next-action.sh`, `workflow-batch-plan.sh`, `workflow-lib.sh`, `workflow-portfolio-scan.py` and `check-tracker-merge-mapping.sh` are sites this plan changes. The `run-epic-scope-resolver.sh` hit iterates a list that already includes `feat`.

All searches were run at the repo revision above. The issue also lists `local-ai-reviewer.sh`, `apply-readiness-labels.sh` and `tracker-status-for.sh`; they already classify branches through the shared helpers, which include `feat/`, as search S4 shows.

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
| `workflow-next-action.sh` | development-folder detection: the live-branch lookup and the merged-PR lookup, both keyed on `dev_prefix` (try `feat` as well when it is `feature`) | a Full Pipeline item reads Plan Ready and implementation is proposed again |
| `post-merge-qa-scope.sh` | the two merged-PR jq filters | merged PR is left out of QA scope |
| `validate-closing-keyword-scope.sh` | `IMPLEMENTATION_BRANCH_PREFIXES` | PR is not checked and not seen as a sibling owner |
| `workflow-batch-plan.sh` | PR lookup by slug and by issue number | PR is not found |
| `workflow-portfolio-scan.py` | every `feature/` literal: the dependency patterns, `issue_number`, and each implementation-prefix tuple (define the tuple once); the expected-head lookup of closed and merged PRs (`prefix` set to `feature` for a folder with a spec: also try `feat`) | the branch is not counted as implementation work, so the scan can propose starting it again |
| `pr-review-loop.sh` | `append_compare_metrics_row` | metrics row says `other` |
| `scripts/lint/workflow-shell-guard-lint.py` | `GREP_PREFIXES` | an unanchored `grep feat/` is not flagged |

### Naming policy — decided

The human chose option A on 2026-12-14 (Fleet decision D37): new branches use `feature/`, a new `feat/` name is rejected with a clear message, and `feat/` stays recognised on branches that already exist.

- `validate-workflow-branch-name.sh`: a `feat/` name exits `2` with a message naming `feature/`. A new `--existing` flag accepts `feat/` under the same identifier and slug rules.
- `validate-branch-reuse.sh`: passes `--existing` when the branch exists locally or on the remote.
- `run-nested-artifact-guard.sh`: passes `--existing` under the same condition.

Both callers determine existence before they call the validator, from the local branch and the branch on the remote, read when the caller runs. A read has three results: present, confirmed absent, or failed.

| Existence read | Caller behavior with a `feat/` name |
| --- | --- |
| present | call the validator with `--existing` |
| confirmed absent | call the validator without `--existing` (rejected) |
| failed | stop with the caller's verification failure (`verification_blocked` in `validate-branch-reuse.sh`; the failed-ref-read stop in `run-nested-artifact-guard.sh`), never treat it as absent |

| Name given to the validator | `--existing` | Outcome |
| --- | --- | --- |
| `feat/` with a valid identifier and slug | no | exit `2`, message names `feature/` |
| `feat/` with a valid identifier and slug | yes | accepted |
| `feat/` with an invalid identifier or slug, or unsafe characters | either | exit `2`, the existing rejection for that defect |
| any other name | either | unchanged |

**Reversal**: revert the implementation PR; it stores no data and renames no branch. The revert restores today's behavior, so both callers reject existing `feat/` branches again. Work on such a branch then continues on a `feature/` replacement branch through a normal PR.

### Consumers of the edited units

Every unit changed above, derived with searches S2 and S3.

| Unit | Consumers | Outcome at the consumers with a `feat/` branch |
| --- | --- | --- |
| Name validator | `validate-branch-reuse.sh`, `run-nested-artifact-guard.sh` | per the naming-policy table; their later checks decide |
| Name validator | `security-advisory-classifier.sh` | lists the path only; no behavior |
| `issue_from_branch`, `resolve_token_kind` (`run-item-scope-resolver.sh`) | its own branch and PR target paths; script run by `run-bounded-prelude.sh` | the target and issue number resolve |
| `resolve_token` branch case (`run-work-router.sh`) | the router's own token loop | the token is kind `branch` |
| `branch_matches_issue`, `artifact_stage` (`run-nested-artifact-guard.sh`) | the guard's artifact listing and stage comparison | the branch is listed as an implementation artifact |
| `print_filtered_refs` patterns (`discover-workflow-state.sh`) | that script's output only | the branch is listed |
| Evidence helpers (`workflow-lib.sh`) | `workflow-batch-plan.sh` and `run-bounded-prelude.sh`, through `workflow_branch_pr_evidence` and its single-item form | evidence reads `present`, so a stale Backlog item with a `feat/` branch continues |
| Development-folder detection (`workflow-next-action.sh`) | the same script's next-action decision | the existing branch or merged PR is found, so implementation is not proposed again |
| Merged-PR filters (`post-merge-qa-scope.sh`) | that script's QA scope | the merged PR and its issue are in scope |
| `IMPLEMENTATION_BRANCH_PREFIXES` (`validate-closing-keyword-scope.sh`) | `is_implementation_branch` and the ownership pattern in the same script, run by `closing-keyword-scope.yml` | the PR is checked |
| PR lookup (`open_implementation_pr_metadata`, `workflow-batch-plan.sh`) | the batch plan's own rows | the open PR is reported |
| `issue_number` and the prefix tuples (`workflow-portfolio-scan.py`) | the scan's ownership, dependency and dispatch checks, all inside the module | the branch counts as implementation work, so no second start is proposed |
| `append_compare_metrics_row` (`pr-review-loop.sh`) | `--compare` metrics file only | the row says `feature` |
| Workflow prefix lists | GitHub event handling; `check-tracker-merge-mapping.sh` reads the tracker workflow | `feat/` PRs get the same guard, fan-out and tracker transition as `feature/` |
| `GREP_PREFIXES` (`workflow-shell-guard-lint.py`) | the lint's own check, run by `shellcheck.yml` | an unanchored `grep feat/` is flagged |

### GitHub workflows

| File | Site | Today with a `feat/` branch |
| --- | --- | --- |
| `.github/workflows/pr-policy.yml` | `IN_SCOPE_PREFIXES` | the PR passes the reviewer-loop completion guard without reviewer evidence |
| `.github/workflows/closing-keyword-scope.yml` | sibling fan-out issue extraction | sibling ownership evidence is not refreshed |
| `.github/workflows/update-tracker-on-merge.yml` | the implementation-prefix condition and its messages | a merge does not set `Merged` or close the issue |
| `scripts/development-workflow/check-tracker-merge-mapping.sh` | prefix loop that checks the mapping above | `feat/` is not checked |

### Merge risk

Editing a non-test workflow file classifies the implementation PR as `high` under the delegated merge classifier, so a human merges it. The workflow edits ship in the same PR as the script edits, so existing `feat/` branches are never enabled while the guard still passes them.

---

## Testing Strategy

**Test types**: Unit (shell and Python harnesses under `scripts/development-workflow/tests/`).

**Key scenarios to test**:

1. For each row of the table, a `feat/` input gives the same result as the matching `feature/` input. This fails before the change and passes after it.
2. A non-implementation or unknown prefix (for example `chore/`) keeps its current result.
3. A new `feat/` name exits `2` and names `feature/`; an existing `feat/` branch passes `validate-branch-reuse.sh` and the nested-artifact guard.
4. With a failing ref read, each caller reports its verification failure and not the naming rejection.

**Coverage intent**: one `feat/` case per changed site, added to the site's existing suite, because each site is an independent comparison.

---

## Seed Data

None.

---

## Documentation Updates

In `scripts/development-workflow/README.md`, the two sections named in the Verification Log:

- [ ] `discover-workflow-state.sh`: add `feat/` to the listed branch prefixes.
- [ ] `validate-workflow-branch-name.sh`: describe the `feat/` rejection and `--existing`.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A site starts matching a `feat/` branch another tool treats differently | Low | Low | Alias semantics are the ones `branch_prefix` has had since #1401 |
| Conflict with PR #2311 | Low | Low | That PR touches none of these files |

---

## Implementation Order

1. Add the failing `feat/` cases.
2. Change the shell sites, then the Python sites, then **GitHub workflows**.
3. Apply **Naming policy — decided**.
4. Add `changelog.d/2146.fixed.feat-branch-prefix-consumers.md` with a `**Bold Title** (#2146):` bullet.
