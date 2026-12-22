# Smoke Test Runbook: Swap-time guidance for expensive reviewers

**Feature**: Swap-time guidance for expensive reviewers (#1813)
**Spec**: [1_1813-expensive-reviewer-swap-docs_specs.md](../../specs/developments/20261211133549_1813-expensive-reviewer-swap-docs/1_1813-expensive-reviewer-swap-docs_specs.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of the implementation branch, or of `develop` after merge.
- [ ] `npx markdownlint-cli2` available from the repository root.

No application, database or browser is involved: the deliverable is
documentation.

---

## Test Data

| Item | Value |
| --- | --- |
| Playbook | `docs/workflow/development-workflow/provider-contingency-runner-failover.md` |
| Configuration guide | `docs/workflow/development-workflow/integrations/pr-review-platform.md` |
| Escalation reason | `expensive_gate_local_reviewer_not_configured` |

---

## Smoke Test Steps

### Step 1: The precondition comes before any configuration step

**Maps to**: AC1

1. Open the playbook and find the `Swapping a reviewer platform` subsection.
2. Read it from the top.

**Expected result**: Before any instruction to change configuration, it says
that `codex-github` needs `local-ai-reviewer` in `review.on_draft.github` or
`review.on_ready.github` of the effective configuration, unless a single run is
forced. It also says that the effective configuration is the pull request's
base-branch shared configuration plus local overrides.

### Step 2: The escalation reason finds the subsection

**Maps to**: AC2

1. Run `grep -n "expensive_gate_local_reviewer_not_configured" docs/workflow/development-workflow/provider-contingency-runner-failover.md`.

**Expected result**: At least one hit, and every hit is inside the new
subsection. The reason is spelled exactly as the loop prints it.

### Step 3: The three ways out

**Maps to**: AC3

1. Read the subsection's list of options.

**Expected result**: It lists adding `local-ai-reviewer`, dropping or replacing
`codex-github`, and forcing a single justified run. Nothing else is offered as a
way out, and in particular not waiting for a deferral budget. It also says that
re-running the loop unchanged cannot clear the escalation, that the forced run
is a one-off justified on the pull request rather than a standing
configuration, and it never tells the operator to apply readiness labels or
remove failure labels by hand.

### Step 4: Stop semantics and the separate deferral case

**Maps to**: AC4

1. Read the description of the stop and the case after it.

**Expected result**: The stop happens on the first evaluation, spends no
deferral budget and does not mark the pull request ready. A configured local
reviewer whose evidence is missing, stale or not clean is described separately,
as a deferral that is not a configuration error.

### Step 5: Links resolve

**Maps to**: AC5

1. Confirm that the subsection contains these three links, relative to the
   playbook: `integrations/pr-review-platform.md#platform-configuration`,
   `integrations/codex-github.md#expensive-reviewer-gate` and
   `protocols/93-automated-reviewer-loop-protocol.md#expensive-reviewer-gate-codex-github`.
2. From `docs/workflow/development-workflow/`, run
   `grep -n "^## Platform Configuration" integrations/pr-review-platform.md`,
   `grep -n "^## Expensive reviewer gate$" integrations/codex-github.md` and
   `grep -n "^#### Expensive reviewer gate (" protocols/93-automated-reviewer-loop-protocol.md`.

**Expected result**: All three links are present, and each grep prints exactly
one heading line, so every link target file and anchor exists. Do not use
`npx markdownlint-cli2` as evidence here: this repository's configuration
disables its link rules.

### Step 6: No stale wording

**Maps to**: AC6

1. Run `grep -rn -i "local_reviewer_not_configured\|deferral budget run out\|let the deferral" docs/workflow docs/testing/workflow AGENTS.md .claude .cursor .agents .codex`.
2. Run `grep -rn -i -E "(without|missing|absent|no) (the )?.?local-ai-reviewer|local-ai-reviewer.? (is )?(not configured|absent|missing)" docs/workflow docs/testing/workflow AGENTS.md .claude .cursor .agents .codex`.
3. Read each hit from both searches.

**Expected result**: No hit says a missing local reviewer defers until the cap,
and no hit offers letting the deferral budget run out as a way out. Changelog
entries, retrospective metrics and earlier development folders are outside the
search by design.

### Step 7: Configuration guide agrees

**Maps to**: AC7

1. Read `## Platform Configuration` in the configuration guide, at the paragraph
   that starts "Expensive platforms need a local reviewer".

**Expected result**: It states the same precondition, reason and options as the
playbook, with no contradiction.

### Last Step: Validate

- Verify every assertion in the checklist below is met.

---

## Checklist

- [ ] AC1: precondition and config source stated before configuration steps
- [ ] AC2: escalation reason searchable and spelled exactly
- [ ] AC3: three ways out; re-running unchanged cannot clear it; no manual label instructions
- [ ] AC4: first-evaluation stop, no budget, not marked ready, separate deferral case
- [ ] AC5: three links present; target headings exist
- [ ] AC6: no stale deferral-until-cap wording
- [ ] AC7: configuration guide consistent
