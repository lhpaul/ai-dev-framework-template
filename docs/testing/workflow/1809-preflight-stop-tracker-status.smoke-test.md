# Smoke Test Runbook: Preflight stop names the tracker Status batch dispatch already set

**Feature**: Reviewer preflight stops in a batch disclose the tracker Status
Protocol 90 Step 2.5 already set (#1809)
**Spec**: none (Refactor item; brief is issue #1809)
**Plan**: [2_1809-preflight-stop-tracker-status_implementation-plan.md](../../specs/developments/20261210131800_1809-preflight-stop-tracker-status/2_1809-preflight-stop-tracker-status_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Ground rules

- Every step reads the changed files on the implementation branch. No step
  runs a batch, a preflight against a real pull request, or a tracker write.
- Decision labels (D1 to D8) refer to the plan's "Plan decisions" section.
- No design assets exist for this item, so there is no fidelity step.

---

## Prerequisites

- [ ] The implementation branch is checked out in a clean worktree.
- [ ] `bash`, `python3` and `grep` are available.

---

## Smoke Test Steps

### Step 1: The three preflight stop rows require the disclosure

**Maps to**: AC-1

1. Open Protocol 91, section "Reviewer preflight before child dispatch".
2. Read the `blocked`, `prerequisite-failed` and tooling-failure (exit `3`)
   rows of the outcome table.
3. Read the `passed`, `passed-unverified` and `no-review-remaining` rows.

**Expected result**: each of the three stop rows says that, when the handoff
carries `BATCH_CONTEXT=true`, the stop message also includes the fourth
element from "Batch-dispatch tracker disclosure". None of the three proceed
rows mentions it.

### Step 2: The disclosure paragraph covers every handoff value

**Maps to**: AC-1

1. Read the "Batch-dispatch tracker disclosure" paragraph in the same section.
2. For each `STEP_2_5_TRACKER_TRANSITION` value below, write the stop message
   a runner would print for a `reviewer_preflight_blocked` stop on item #N:
   - `advanced Plan Ready -> In Development`
   - `advanced not-on-board -> Writing Plan`
   - `unchanged Writing Plan`
   - `not-recorded`, and the field missing entirely
3. Repeat the first value twice more: once with the live Status read
   returning `Development in Review` (the Status changed after Step 2.5), and
   once with the read printing nothing. Do the same for `not-recorded` with
   the read printing nothing.

**Expected result**: every message keeps elements 1 to 3 and adds element 4
in the form D3 gives for that value: the Status Step 2.5 set (or that no
usable record exists), the Status the item holds now (or that it could not be
re-read, naming the last recorded Status), and the corrective action. A
reset is recommended only when the live Status still equals the Status Step
2.5 set; when it differs, the message names all three Statuses and asks the
human to decide; when the read fails, the reset waits for the human to confirm
the board. For `not-recorded`, the message names no Step 2.5 Status and
points the human to the Step 2.5 log line; when that line is missing, the
human is told the effect is unknown and to check the board's Status history
before any reset. The paragraph says the runner
makes no tracker change itself.

### Step 3: § 5 records the fourth element and keeps the three

**Maps to**: AC-2

1. Open `guardrails-enforcement.md` § 5 "Stop-Message Contract".
2. Compare the three numbered elements with `origin/develop`:
   `git diff origin/develop -- docs/workflow/development-workflow/guardrails-enforcement.md`.

**Expected result**: the sentence "Every stop must include all three of the
following" and the three numbered elements are unchanged. A "Conditional
fourth element" subsection names `BATCH_CONTEXT=true`, the three
`reviewer_preflight_*` stop conditions, points to Protocol 91 for the
content, and says the run summary's Stops / Blocked entry carries it.

### Step 4: A direct invocation is unaffected

**Maps to**: AC-3

1. In the disclosure paragraph and in § 5, find the rule for a run without
   `BATCH_CONTEXT=true`.
2. Write the stop message for a direct `/run-item` preflight stop.

**Expected result**: both surfaces say element 4 is omitted without
`BATCH_CONTEXT=true`; the direct stop message has elements 1 to 3 only.

### Step 5: Protocol 90 points at the enforced requirement

**Maps to**: AC-4

1. Open Protocol 90 Step 2.5, "Known limitation" paragraph.
2. Open Protocol 90 Step 3, the per-item handoff list.

**Expected result**: the paragraph names `blocked`, `prerequisite-failed` and
the tooling failure, points to Protocol 91's "Batch-dispatch tracker
disclosure" and § 5, and no longer says the stale state "needs the runner's
own stop-and-report handling to surface". The handoff list carries
`STEP_2_5_TRACKER_TRANSITION` with the values D2 lists and says redispatches
carry the same value.

### Step 6: Mirrors agree and the surface suite passes

**Maps to**: mirror consistency (D6, D7)

1. Read the preflight paragraph in `.claude/agents/item-orchestrator.md` and
   `.cursor/agents/item-orchestrator.md`.
2. Run `bash scripts/development-workflow/tests/test-reviewer-preflight-surfaces.sh`.
3. Re-run the plan's V8 and V10 searches.

**Expected result**: both agent files carry the same sentence pointing to
"Batch-dispatch tracker disclosure". The suite reports `Failed: 0`. The
searches find no surface outside the plan's D1 file list that restates the
preflight stop content.

### Last Step: Validate

- Verify all assertions in the checklist below are met.

---

## Checklist

- [ ] Step 1 — three stop rows reference the disclosure; proceed rows do not
- [ ] Step 2 — every handoff value yields a defined element 4
- [ ] Step 3 — three baseline elements unchanged; fourth element recorded
- [ ] Step 4 — direct invocation has no element 4
- [ ] Step 5 — Protocol 90 limitation and handoff updated
- [ ] Step 6 — mirrors agree; suite passes; residual search clean
