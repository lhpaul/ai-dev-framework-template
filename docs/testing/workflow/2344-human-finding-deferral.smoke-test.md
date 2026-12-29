# Smoke Test Runbook: Human deferral of a blocking reviewer finding

**Feature**: A human defers one `local-ai-reviewer` finding on one head to a
follow-up item (#2344)
**Spec**: [1_2344-human-finding-deferral_specs.md](../../specs/developments/20261223102411_2344-human-finding-deferral/1_2344-human-finding-deferral_specs.md)
**Plan**: [2_2344-human-finding-deferral_implementation-plan.md](../../specs/developments/20261223102411_2344-human-finding-deferral/2_2344-human-finding-deferral_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Ground rules

- Steps 1 to 10 use synthetic data and a stubbed `gh`. They post nothing.
- Step 11 only reads a summary that the loop already posted.
- Step 12 is optional and only a human may do it: it needs a real deferral
  comment. An agent never posts, edits or suggests posting one on its own.
- Suite names come from the plan. If the implementation renamed one, use the
  suite that covers the same behavior and note it in the pull request.

---

## Prerequisites

- [ ] The implementation branch is checked out in a clean worktree.
- [ ] `bash`, `jq`, `python3`, `shellcheck` and `npx` are available.
- [ ] For step 11: `gh auth status` succeeds.

---

## Test Data

| Item | Value |
| --- | --- |
| Heads | Fixture values A and B |
| Findings | Two reviewer findings, one framework entry, two entries with the same location and text |
| Authors | One with write, one with read, one bot, one that is not a collaborator, one whose permission read fails |
| Follow-ups | `#123`, `owner/repo#123`, an issue URL, `ENG-123` |

---

## Smoke Test Steps

Run the suites from the repository root. A step passes when the suite exits 0
and its output shows the cases named in the step.

### Step 1: Identify and publish findings

**Maps to**: AC10, AC12, AC15, AC16, AC22

```bash
bash scripts/development-workflow/tests/test-local-finding-deferral.sh
```

**Expected result**: identifiers are stable for the same location and text and
change otherwise. Framework entries, shared identifiers and count mismatches are
not deferrable. Long texts are collapsed, cuts are stated, and hostile texts are
published inert.

### Step 2: Validate the marker

**Maps to**: AC3, AC4, AC5, AC6, AC8, AC24

```bash
bash scripts/development-workflow/tests/test-finding-deferral-markers.sh
```

**Expected result**: only a human with write access, on the current head and
after it last became the head, is accepted. Unreadable comments, permissions or
history give no deferral. The newest valid deferral wins, and an older valid one
is used when the newest stops being valid.

### Step 3: Finish clean without a new review

**Maps to**: AC1, AC2, AC11

```bash
bash scripts/development-workflow/tests/test-pr-review-loop-finding-deferral.sh
```

**Expected result**: with every finding deferred the loop ends clean, the
reviewer is not run, no cycle is spent, and the guard code reads the summary as
clean. This holds in the draft-phase and the ready-phase configuration and at
the cycle limit. The summary has the "Deferred by human decision" section with
every field and a working link to the deferral's comment.

### Step 4: Keep blocking when something is not deferred

**Maps to**: AC7, AC9, AC13, AC22, AC25

Use the output of step 3.

**Expected result**: one deferral for two findings gives "needs fixes", with one
finding in each list. A head without a verdict, another reviewer's finding, a
failing check and an open review thread still block. A deferred finding does not
count for the small-findings stop, and a replayed verdict cannot trigger it.

### Step 5: Remove a deferral, push, edit the description

**Maps to**: AC4, AC23, AC28

Use the output of step 3.

**Expected result**: after a removal the next run reports "needs fixes" and the
guard code reads it as not clean, also at the cycle limit, and no cycle is
spent. A new head needs a new decision. A description edit makes the next run
review the head again.

### Step 6: Ask for a fresh review and use an override

**Maps to**: AC12, AC18, AC27

Use the output of step 3.

**Expected result**: `--platform local-ai-reviewer` and
`--retry-local-review-head` run the reviewer once on a fully deferred head, and
refuse at the cycle limit. An ordinary run, and `--platform` with other
reviewers only, do not run it. This also holds when the deferral was posted
before the first verdict. With a valid override the result is the same with and
without deferrals, and the findings are still published.

### Step 7: Evidence and origin

**Maps to**: AC10, AC11, AC28

```bash
bash scripts/development-workflow/tests/test-review-evidence-context.sh
bash scripts/development-workflow/tests/test-local-ai-reviewer.sh
```

**Expected result**: posting, editing and deleting a deferral keep the evidence
fingerprint, also with text after the marker. Feedback behind a malformed or
unauthorized marker stays evidence. A finding cannot forge its origin; the
framework adds no entry today (#2238 removed the only one).

### Step 8: Readiness labels

**Maps to**: AC14, AC21, AC28

```bash
bash scripts/development-workflow/tests/test-apply-readiness-labels.sh
bash scripts/development-workflow/tests/test-reviewer-waiver.sh
```

**Expected result**: labels are applied while the deferrals are valid. They are
refused when only one of two findings is deferred, a deferral is deleted, its
author loses write access, deferrals cannot be read or the description changed.
The waiver suite passes unedited.

### Step 9: Self-check and disposition

**Maps to**: AC14, AC17, AC21

```bash
bash scripts/development-workflow/tests/test-item-completion-self-check.sh
bash scripts/development-workflow/tests/test-run-epic-audit-trail.sh
```

**Expected result**: each follow-up form gives a row, which is a problem when
the item is closed or this pull request would close it, and unavailable when its
state cannot be read. The disposition comment lists each applied deferral, and
an input that omits one is refused.

### Step 10: Delegated gate

**Maps to**: AC14, AC21, AC26

```bash
bash scripts/development-workflow/tests/test-run-epic-delegated-gate.sh
```

**Expected result**: with valid deferrals the gate decides as for any clean
verdict. With invalid or unreadable ones it refuses even when the caller reports
clean. Risk, checkpoints and authority give the same answers with and without
deferrals.

### Step 11: Read a real summary

**Maps to**: AC15, AC16, AC19, AC20

1. Open the implementation pull request after a loop run that reported a
   blocking `local-ai-reviewer` finding. If there was none, record this part as
   not exercised.
2. Compare the finding in the summary with the run's output.
3. Read the new section of Protocol 93.
4. Check that `changelog.d/` has the fragment of the plan.

**Expected result**: the text is readable, special characters look normal,
nobody is mentioned and the layout is intact. Protocol 93 has the marker, the
validity rules, the matrix, what counts as asking for a fresh review, and the
rule that agents never post a deferral.

### Step 12 (optional, human only): Defer a real finding

**Maps to**: AC1, AC2, AC23

1. A maintainer posts the marker from Protocol 93 for a finding of the summary.
2. An operator runs the loop again on the same head.
3. The maintainer deletes the comment and the operator runs the loop again.

**Expected result**: the second run ends clean without running the reviewer and
the guard is green. The third run reports "needs fixes" and the guard is red.

---

## Seed Data

None. The suites create their own fixtures.
