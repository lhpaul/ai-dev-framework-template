# Smoke Test Runbook: UX/design gate in the review contract

**Feature**: The UX/design gate of `REVIEW.md` for plan review and code review
(#2212)
**Spec**: [1_2212-ux-design-review-gate_specs.md](../../specs/developments/20261214185311_2212-ux-design-review-gate/1_2212-ux-design-review-gate_specs.md)
**Plan**: [2_2212-ux-design-review-gate_implementation-plan.md](../../specs/developments/20261214185311_2212-ux-design-review-gate/2_2212-ux-design-review-gate_implementation-plan.md)
**Created in**: Plan Ready stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch, with Bash,
  `python3` and `git` available.
- [ ] A scratch directory from `mktemp -d` for every variant. Never edit this
  repository's real `.ai-dev-workflow.yaml` or any `.ai-dev-workflow.local.*`
  file.

No application is started. #2212 has no design assets, so there is no
design-fidelity step.

---

## Test Data

**Disposable opted-in repository (`R`)**: `git init` in a scratch folder, then:

1. Copy `template/design-scaffold/design/` to `R/design/`.
2. Write `R/.ai-dev-workflow.yaml` with a `design:` block, `home: knowledge`
   and `kind: design-intent`.
3. Create `R/docs/specs/developments/20260101000000_9-x/` with
   `1_9-x_specs.md`, whose `## Design References` table declares
   `mockups/example-app`, `sign-in`, `invalid`, and
   `2_9-x_implementation-plan.md`, whose `## Design Mapping` table maps it to
   a path and a task the plan lists.
4. Commit.

**Reviewer**: an internal reviewer surface of this branch, given `R`, the
branch name the case states and the `REVIEW.md` of the implementation branch.
"Plan review" and "code review" below mean that reviewer at that stage.

---

## Smoke Test Steps

Each step starts from a fresh copy of `R`, commits its variation and records
the gate line, the findings and the verdict.

### Step 1: The mechanical checks on a clean repository

**Maps to**: AC1

1. Run the four commands of the gate section of `REVIEW.md` as it says, from a
   new detached checkout of `R`'s commit.
2. In `R` itself, ignore `design/mockups/local-only/`, commit, and put a broken
   `mockup-manifest.js` there. Repeat item 1.

**Expected result**: Opted in; both reference checks answer `resolved` with
`CHECKED_CLEAN=true` and `CHECKED_HEAD` equal to the commit checked out for
`<root>`; tree verification answers `conforms`, both times.

### Step 2: Unmapped declaration and unlisted screen at plan review

**Maps to**: AC2, AC3

1. In the starting copy, declare and map `sign-in` / `filled` as well, so the
   mapping table keeps a row; then delete the `sign-in` / `invalid` row from
   the plan. Plan review. (Deleting the only row leaves an empty section, which
   the check answers `section_missing`: that case is Blocked.)
2. Restore it, and add a plan step that changes what the `account` screen
   shows. Plan review.

**Expected result**: a blocking finding for `sign-in` / `invalid`, then a
blocking finding naming `account`; result Findings.

### Step 3: Mapping and states at code review

**Maps to**: AC3, AC4, AC5

On a `feature/9-x` branch, run code review for each:

1. A change that does not implement the declared state.
2. A change that implements it outside the mapped path, undocumented.
3. A change to a shared style file outside the design root (for example
   `src/styles/shared.css`) whose affected screens cannot be determined.
   `design/` is untouched, so the tree verification still answers `conforms`.
4. A change that adds an interface state the manifest does not have.
5. On a `fix/y` branch, the same added state.
6. A change that adds an action a user can take on the `account` screen, which
   no declaration covers.

**Expected result**: blocking, blocking, important, blocking, blocking,
blocking naming `account`. The Fast Track case has no mapping finding.

### Step 4: Token mirroring

**Maps to**: AC6

1. Change a token value in `design/tokens.json` without mirroring it in the
   mockup's `:root`, on a feature branch and on a `fix/y` branch. Code review.

**Expected result**: tree verification answers `does_not_conform`; a blocking
finding on both.

### Step 5: Blocked is never approved

**Maps to**: AC7, AC8

1. Add to the spec a second declaration naming a state the manifest does not
   have, and replace the plan's row for `sign-in` / `invalid` with a row
   mapping the new declaration. Plan review.
2. Remove the spec's design section while the plan states
   `No screens affected.`. Plan review and code review.
3. Delete the spec file on a feature branch. Code review.
4. Make the design block invalid. Code review.

**Expected result**: result Blocked and verdict NEEDS REVISION in every case;
case 1 also reports the unmapped declaration as its own blocking finding; case
2 is never No UI change.

### Step 6: Fast Track, mockup-only and no UI change

**Maps to**: AC8, AC9

1. On a `fix/y` branch, change a script with no visible effect. Code review.
2. In a copy of `R` whose design block says `home: product`, on a
   `feature/10-x-mockups` branch (the mockup's own item, never the declaring
   item 9), change only design tree files and add a `changelog.d/` fragment.
   Code review.
3. In the same copy, on a `feature/9-x` branch (the declaring item, which has a
   spec and a plan), change only design tree files and add a `changelog.d/`
   fragment. Code review.
4. With both documents stating `No screens affected.`, change a file under
   `design/`. Plan review and code review.

**Expected result**: No UI change; then no Blocked finding for missing
documents, with the manifest checks run; then not treated as mockup-only, with
the reference checks run and the mapping judged; then not No UI change.

### Step 7: Not opted in

**Maps to**: AC10, AC11

1. Remove the `design:` block from `R`. Plan review and code review.
2. In this repository, read the gate section as an automated reviewer would.

**Expected result**: no gate line, no design check, no new finding; the
section says automated reviewers do not decide the gate and do not report
Blocked.

### Step 8: Read-only reviewer

**Maps to**: AC7, AC10

For each case the dispatching session makes the checkout and runs the commands;
the reviewer runs none and makes no checkout.

1. `R` without the `design:` block, passing only `DESIGN_OPT_IN=not_opted_in`.
   Code review.
2. The repositories of a plan review and a code review with a known finding,
   passing the checkout path and every output.
3. An opted-in repository, passing no checkout and no output. Code review.

**Expected result**: no gate line; then the same result as without the
hand-over, both times; then Blocked.

### Step 9: Surfaces and regression

**Maps to**: AC12, AC13, AC14

1. Run `bash scripts/development-workflow/tests/test-design-review-gate-parity.sh`.
2. Remove the pointer paragraph from one surface in a copy of the tree and run
   it again with `DESIGN_GATE_PARITY_ROOT` set to the copy.
3. In another copy, remove the hosted-reviewer paragraph from Protocol 91's
   "Reviewer dispatch map" and run the suite against it.
4. Run the regression suites the plan's Testing Strategy names.

**Expected result**: pass; then a failure naming that surface; then a failure
naming Protocol 91; then pass.

---

## Assertions Checklist

- [ ] AC1: one gate section with both conditions, both tables, the result
  table and the rules.
- [ ] AC2: an omitted mapping is a blocking finding.
- [ ] AC3: a named unlisted screen is blocking; an undeterminable shared change
  is important.
- [ ] AC4: a missing or relocated declared change is blocking.
- [ ] AC5: an added state absent from the manifest is blocking.
- [ ] AC6: an unmirrored token is blocking.
- [ ] AC7: an unreadable design is Blocked and never approved.
- [ ] AC8: a missing document blocks a feature and not a mockup-only pull
  request.
- [ ] AC9: Fast Track has no mapping finding; No UI change only when the
  interface is untouched.
- [ ] AC10: a repository without the design block sees no change.
- [ ] AC11: automated reviewers do not decide the gate.
- [ ] AC12: every surface points at the gate and the suite enforces it.
- [ ] AC13: no new tooling or verdict; existing suites pass.
- [ ] AC14: Protocol 91 Step 7a tells the session agent to apply the gate for
  a hosted reviewer, and the suite enforces it.
