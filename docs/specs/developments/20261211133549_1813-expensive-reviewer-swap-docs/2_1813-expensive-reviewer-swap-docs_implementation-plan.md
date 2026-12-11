# Swap-time guidance for expensive reviewers — Implementation Plan

**Spec**: [1_1813-expensive-reviewer-swap-docs_specs.md](1_1813-expensive-reviewer-swap-docs_specs.md)
**Smoke test runbook**: [1813-expensive-reviewer-swap-docs.smoke-test.md](../../../testing/workflow/1813-expensive-reviewer-swap-docs.smoke-test.md)

---

## Summary

**Approach**: Add one subsection, "Swapping a reviewer platform", to the
provider contingency playbook, under Failure mode 1 and next to the existing
Codex GitHub quota subsection. It gives the operator the swap-time
precondition, the escalation the loop prints when the precondition is missing,
the three ways out and the deferral case that is not a configuration error. For
the full gate contract it links to the three documents that already define it
since #2218. Re-run the stale-wording search the spec names and record it. Add
one changelog fragment. No script, configuration or protocol changes.

**Estimated complexity**: S

**Rationale**: About 40 lines of prose in one document, one fragment and one
smoke runbook. The behavior being described already exists and is tested
(#2218).

**Dependencies**: None. #2218 (#1817) is already merged into `develop`.

---

## Verification Log

| Check | Command / query | Result |
| --- | --- | --- |
| Repo revision | `git rev-parse --short HEAD` | `b598ce81` (develop after the spec merge) |
| Expensive platform list | `grep -n "EXPENSIVE_REVIEWER_PLATFORMS=" scripts/development-workflow/pr-review-loop.sh` | One definition: `EXPENSIVE_REVIEWER_PLATFORMS=(codex-github)` |
| Fail-fast reason documented today | `grep -rn "expensive_gate_local_reviewer_not_configured" docs/workflow` | Present in `integrations/pr-review-platform.md`, `integrations/codex-github.md` and Protocol 93; absent from `provider-contingency-runner-failover.md` |
| Playbook has no swap guidance (Rule 4) | Search S1 below | One hit, line 18 ("swap model or enable router fallback", model quota, unrelated). No reviewer-swap or expensive-gate text |
| Stale wording search, identifier form (Rule 4, AC6) | Search S2 below | Hits in Protocol 93 (lines 288, 291, 293, 369), `integrations/codex-github.md` (51, 85), `integrations/pr-review-platform.md` (150) and the #1649 smoke runbook (103, 221) all describe the first-evaluation `config_error`. The #1656 smoke runbook (312) describes a different scenario (invocation-filtered platform list). No hit offers letting the deferral budget run out |
| Config source for the loop | `sed -n 16255,16280p scripts/development-workflow/pr-review-loop.sh` | Reads `origin/<PR base>:.ai-dev-workflow.yaml`, then applies local review overrides (`WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1`) |
| Stale wording search, prose form (Rule 4, AC6) | Search S3 below | Hits: `integrations/codex-github.md:86` and Protocol 93 line 370 describe the first-evaluation `config_error`; the #1649 smoke runbook line 248 lists a not-configured run as a gate input (Step 3e, environment-read check); Protocol 91 line 3775 is an unrelated head-check message. None says a missing local reviewer defers until the cap |
| Link targets exist | `grep -n "^## Platform Configuration" integrations/pr-review-platform.md`; `grep -n "^## Expensive reviewer gate$" integrations/codex-github.md`; `grep -n "^#### Expensive reviewer gate (" protocols/93-automated-reviewer-loop-protocol.md` | Lines 93, 39 and 271 respectively. GitHub anchors: `#platform-configuration`, `#expensive-reviewer-gate` and `#expensive-reviewer-gate-codex-github` |
| Markdown lint does not check links | `git show b598ce81:.markdownlint-cli2.jsonc` | `"default": false`, only MD009 and MD047 enabled; `relative-links` is disabled (line 11 comment) and MD051 is off. `npx markdownlint-cli2` therefore proves nothing about link resolution, so AC5 is checked by the explicit heading greps in the row above |
| Adjacent readiness waiver | `cat changelog.d/2276.added.codex-github-reviewer-waiver.md` | #2276 adds a human `reviewer-waiver:v1` for readiness labeling when Codex never ran. It governs `apply-readiness-labels.sh`, not the loop's expensive gate, so it is not an exit path for this escalation and is not described in the new subsection |

The three searches, run from the repository root at the recorded revision. They
use `git grep -E`, so `|` is alternation. They sit outside the table because a
table cell cannot carry an unescaped pipe:

```bash
# S1: playbook swap/expensive-gate text
git grep -n -i -E "expensive|local-ai-reviewer|swap" b598ce81 -- \
  docs/workflow/development-workflow/provider-contingency-runner-failover.md

# S2: identifier form
git grep -n -i -E "local_reviewer_not_configured|deferral budget run out|let the deferral" \
  b598ce81 -- docs/workflow docs/testing/workflow AGENTS.md .claude .cursor .agents .codex

# S3: prose form
git grep -n -i -E "(without|missing|absent|no) (the )?.?local-ai-reviewer|local-ai-reviewer.? (is )?(not configured|absent|missing)" \
  b598ce81 -- docs/workflow docs/testing/workflow AGENTS.md .claude .cursor .agents .codex
```

---

## Factual claim evidence

**Rule 3 — count derivations**: the plan states two codebase counts. Both were
derived at revision `b598ce81` with these commands:

```bash
# One definition of the expensive platform set.
# Counted population: top-level assignments in pr-review-loop.sh.
git grep -c "^EXPENSIVE_REVIEWER_PLATFORMS=" b598ce81 -- scripts/development-workflow/pr-review-loop.sh
# -> 1

# Three documents define the fail-fast behavior (Summary).
# Counted population: files under docs/workflow naming the escalation reason.
git grep -l "expensive_gate_local_reviewer_not_configured" b598ce81 -- docs/workflow
# -> integrations/codex-github.md, integrations/pr-review-platform.md,
#    protocols/93-automated-reviewer-loop-protocol.md
```

**Rule 6 — scoped obligations**:

- AC7 says "edit the reviewer configuration guide only if a wording conflict is
  found". Governed scope: the `## Platform Configuration` section of
  `integrations/pr-review-platform.md` only. Discharge point: Implementation
  Order step 3, which compares that section with the new subsection and records
  "no conflict" or the edit in the PR description.

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Expensive-reviewer gate behavior for a missing local reviewer | `config_error`, `RESULT=escalate`, `REASON=expensive_gate_local_reviewer_not_configured`; force override yields `forced` | `scripts/development-workflow/pr-review-loop.sh` (`expensive_reviewer_gate`), Protocol 93 § Expensive reviewer gate | 2026-12-11, `b598ce81` | Current invocation (#1813 only) and open PRs touching `pr-review-loop.sh`, Protocol 93, `integrations/pr-review-platform.md`, `integrations/codex-github.md` or the playbook | `Verified` — no open PR touches these files |
| Expensive platform set | `codex-github` only | `EXPENSIVE_REVIEWER_PLATFORMS` in `pr-review-loop.sh` | 2026-12-11, `b598ce81` | Same bounded scope as above | `Verified` |
| Approved base | `develop` | `/run-item` prelude (`baseBranch=develop`, no integration-branch label) | 2026-12-11, `b598ce81` | Current invocation only | `Verified` |

---

## Layer-by-Layer Changes

### Documentation

- [ ] `docs/workflow/development-workflow/provider-contingency-runner-failover.md`:
  add `### Swapping a reviewer platform` directly after the existing
  `### Codex GitHub App Review Quota` subsection, inside Failure mode 1. It
  covers, in this order:
  1. **Where the change takes effect** (AC1): the loop reads the shared
     configuration from the pull request's base branch, then applies
     `.ai-dev-workflow.local.yaml` review lists. A shared change committed only
     on the PR branch does not affect that PR.
  2. **Precondition before swapping** (AC1): an expensive reviewer
     (`codex-github` today; the list lives in Protocol 93 § Expensive reviewer
     gate) needs `local-ai-reviewer` in `review.on_draft.github` or
     `review.on_ready.github` of the effective configuration. It runs only after
     current-head clean local evidence, unless a single run is forced.
  3. **What the operator sees when it is missing** (AC2, AC4): a fenced
     `text` block with `EXPENSIVE_GATE_RESULT=config_error`, `RESULT=escalate`
     and `REASON=expensive_gate_local_reviewer_not_configured`. The prose says
     the stop happens on the first evaluation, spends no deferral budget, does
     not mark the PR ready, and is a repository configuration error, not a PR
     defect. Re-running unchanged gives the same result. Do not dispatch a
     fixer, and do not apply readiness labels or remove failure labels by hand.
  4. **Ways out** (AC3): a numbered list: add `local-ai-reviewer` to the
     effective configuration; drop `codex-github` or pick a reviewer that is not
     expensive; set `PR_REVIEW_LOOP_FORCE_EXPENSIVE_REVIEWERS=1` for one
     justified run, recording the justification on the PR. The gate then
     reports `forced`. The third option is a one-off, not a standing
     configuration.
  5. **Not the same case** (AC4): `local-ai-reviewer` configured but its
     evidence missing, stale or not clean defers (`expensive_gate_deferred`)
     within `PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS` and escalates at the cap.
     That is a review-progress state, not a configuration error.
  6. **Full contract** (AC5): links, relative to the playbook, to exactly
     these three targets (anchors from the Verification Log "Link targets
     exist" row):
     `integrations/pr-review-platform.md#platform-configuration`,
     `integrations/codex-github.md#expensive-reviewer-gate` and
     `protocols/93-automated-reviewer-loop-protocol.md#expensive-reviewer-gate-codex-github`.
     Protocol 93 is the normative source, and the subsection says so (Rule 2).
- [ ] `docs/workflow/development-workflow/integrations/pr-review-platform.md`:
  no planned edit. Edit only if step 3 finds a wording conflict (Rule 6 scope
  above).

### Release notes

- [ ] `changelog.d/1813.changed.expensive-reviewer-swap-guidance.md` with this
  exact body:

  ```markdown
  - **Provider contingency playbook covers swapping to an expensive reviewer** (#1813): the playbook now says, before a reviewer swap, that `codex-github` needs `local-ai-reviewer` in the effective configuration, which the loop reads from the pull request's base branch plus local overrides. It names the `expensive_gate_local_reviewer_not_configured` escalation an operator sees when that is missing, says re-running unchanged cannot clear it, lists the three ways out and keeps the ordinary local-evidence deferral separate.
  ```

---

## Testing Strategy

**Test types**: Manual smoke (documentation), markdown lint, link resolution.

**Key scenarios to test**:

1. The new subsection states the precondition and the base-branch config source
   before any configuration step (AC1).
2. Searching the playbook for `expensive_gate_local_reviewer_not_configured`
   lands in the new subsection (AC2).
3. The three ways out and the "re-running unchanged cannot clear it" statement
   are present (AC3).
4. First-evaluation stop, no deferral budget, not marked ready, and a separate
   deferral case are present (AC4).
5. The subsection carries the three links from Layer-by-Layer item 6, and each
   target file and heading exists, checked with the "Link targets exist"
   greps. Markdown lint is not evidence here; see the Verification Log "Markdown
   lint does not check links" row (AC5).
6. Both stale-wording searches from the Verification Log (identifier form and
   prose form) return no text offering deferral-until-cap for a missing local
   reviewer (AC6).
7. The `## Platform Configuration` section of the configuration guide agrees
   with the subsection (AC7).

**Coverage intent**: one check per acceptance criterion. This is a prose-only
deliverable, so no new test script, parser or matcher is added. Gate B
self-check: the scaffolding is one smoke runbook, which is smaller than the
change it protects.

**Smoke test runbook**: `docs/testing/workflow/1813-expensive-reviewer-swap-docs.smoke-test.md`

**Regression suite**: not applicable. No automated suite covers this prose, and
the gate behavior itself is already covered by
`scripts/development-workflow/tests/test-expensive-gate-config-error.sh` (#2218).

---

## Documentation Updates

- [ ] `docs/workflow/development-workflow/provider-contingency-runner-failover.md`
  — the new subsection above (this is the deliverable).
- `AGENTS.md`, `docs/project/` and `docs/best-practices/`: none. No command,
  convention or architecture change.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| The subsection drifts from Protocol 93 if the gate changes later | Low | Med | Keep the subsection to operator actions and the printed reason, and link to Protocol 93 as the normative source |
| An operator reads the force override as a standing fix | Low | Med | State it is a single justified run, recorded on the PR |
| An operator confuses the readiness waiver (#2276) with this escalation | Low | Low | The subsection does not mention the waiver; the escalation happens before readiness, and the listed ways out are complete for the gate |
| Repository configuration comment still suggests re-enabling `codex-github` alone (spec D2) | Med | Low | Out of authority for this item; reported to a human maintainer in the run summary |

---

## Implementation Order

1. Before editing, check that the three Cross-Cutting rows are still valid:
   re-run the Verification Log rows for the expensive platform list and the
   fail-fast reason at the implementation base. Record `Still valid` in the PR
   description, or stop if they changed.
2. Add the `### Swapping a reviewer platform` subsection to
   `provider-contingency-runner-failover.md` as described in Layer-by-Layer
   Changes. Run `npx markdownlint-cli2` and
   `python3 scripts/lint/markdown-heuristic-lint.py` on the file. Commit.
3. Compare the `## Platform Configuration` section of
   `integrations/pr-review-platform.md` with the new subsection. Record "no
   conflict" in the PR description, or make the smallest wording fix and commit
   it.
4. Re-run searches S2 and S3 from the Verification Log against the
   implementation head (replace `b598ce81` with `HEAD`) and confirm that no hit
   offers deferral-until-cap for a missing local reviewer. Record the result in
   the PR description.
5. Add the changelog fragment with the literal body above. Run
   `bash scripts/development-workflow/changelog-fragments.sh validate`. Commit.
6. Walk the smoke test runbook and record the result in the PR description.
