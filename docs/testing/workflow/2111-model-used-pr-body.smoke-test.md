# Smoke Test Runbook: Record the model used in workflow PR bodies

**Feature**: Model Used section in implementation PR bodies (#2111)
**Spec**: [1_2111-model-used-pr-body_specs.md](../../specs/developments/20261211174104_2111-model-used-pr-body/1_2111-model-used-pr-body_specs.md)
**Plan**: [2_2111-model-used-pr-body_implementation-plan.md](../../specs/developments/20261211174104_2111-model-used-pr-body/2_2111-model-used-pr-body_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch (or on
      `develop` after merge), with `python3` and `git` on `PATH`.
- [ ] Run every step from the repository root.
- [ ] Only Step 6 calls GitHub (`gh` authenticated, read-only).

---

## Test Data

| Item | Value |
| --- | --- |
| Helper | `scripts/development-workflow/model-used-section.py` |
| Scratch folder | `$S`, created in Step 0 with `mktemp -d` |
| Implementation PR for #2111 | the PR this item opens (Step 6) |

---

## Smoke Test Steps

### Step 0: Prepare a scratch folder

1. Run `S=$(mktemp -d)` and `H=scripts/development-workflow/model-used-section.py`.

**Expected result**: `$S` is an empty directory.

### Step 1: Render a known and an unknown entry

**Maps to**: AC3

1. Run `python3 "$H" render --stage Implementation --runner "Claude Code" --how-known reported --model claude-opus-5-5 > "$S/known.md"`.
2. Run `python3 "$H" render --stage Implementation --runner Cursor --how-known unknown --reason "configured setting auto" > "$S/unknown.md"`.
3. Run `python3 "$H" render --stage Implementation --runner Cursor --how-known guessed --model x; echo "exit=$?"`.

**Expected result**:

- `known.md` holds the heading, the table header and one row naming
  `claude-opus-5-5`, `not reported` and `Reported by runner`.
- `unknown.md` holds one row with `Unknown (configured setting auto)` and
  `Unknown`.
- The third command prints `exit=2` and no section.

### Step 2: Add contributors to a body

**Maps to**: AC4

1. Write a body file `$S/body.md` holding a short paragraph followed by the
   content of `known.md`.
2. Run `add` with `--stage "Review fix"` and the same runner and model as
   Step 1.1, then with `--stage Implementation` and the same runner and model.
3. Run `add` on a body with no section.
4. Run `add` on a body that holds `## Model Used` twice.

**Expected result**:

- Step 2.2: the first call reports `MODEL_USED_RESULT=appended` and adds a
  second row; the second reports `MODEL_USED_RESULT=unchanged`.
- Step 2.3 reports `MODEL_USED_RESULT=created`, and the section is appended
  at the end of the body.
- Step 2.4 exits `3`, reports `MODEL_USED_RESULT=unreadable` and
  `MODEL_USED_REASON=duplicate_heading`, and prints nothing on stdout.

### Step 3: Read the section back

**Maps to**: AC5

1. Run `read --body-file` on the Step 2 result, on a body with no section, and
   on the duplicate-heading body.
2. Run `read --body-file` on a body whose only `## Model Used` is inside a
   fenced code block.

**Expected result**:

- Step 3.1 returns `recorded` with two entries, then `not_recorded`, then
  `unreadable`.
- Step 3.2 returns `not_recorded`.

### Step 4: Protocol and mirror surfaces point to one definition

**Maps to**: AC1, AC2, AC6, AC7, AC8, AC9

1. Open `docs/workflow/development-workflow/model-used-section.md` and confirm
   it covers the format, the three "how known" labels, the per-runner rules
   for Claude Code, Cursor, Codex, DSH and other runners, and the
   contributor, informational-only and no-private-data rules.
2. Run `grep -rl "model-used-section" docs/workflow/development-workflow/protocols .claude/agents .cursor/agents .cursor/commands .agents/skills .codex/skills`.

**Expected result**:

- The list includes Protocols 03, 06, 91 and 93, the developer and
  code-reviewer agents for Claude Code and Cursor, both implementer and both
  code-reviewer skills, and the Cursor `implement-development` and
  `review-code` commands.
- No Protocol 01 or 02 file and no product-manager or tech-lead surface
  appears.

### Step 5: Nothing enforces the section

**Maps to**: AC10

1. Run `grep -rn -i "model used\|model-used-section" REVIEW.md scripts/development-workflow/pr-review-loop.sh scripts/development-workflow/apply-readiness-labels.sh scripts/development-workflow/run-epic-delegated-gate.sh .github/workflows`.

**Expected result**: no match.

### Step 6: This item's own PR carries the section

**Maps to**: AC11

1. Run `python3 "$H" read --pr <implementation PR number>`.

**Expected result**: `recorded`, with an `Implementation` entry naming the
runner and model that authored the PR.

### Last Step: Clean up

- Remove `$S`.

---

## Assertions Checklist

- [ ] AC1/AC2: one shared definition covers the format, the labels and the
      per-runner rules (Step 4).
- [ ] AC3: render produces known and Unknown entries and refuses invalid
      input (Step 1).
- [ ] AC4: add creates, appends, leaves duplicates unchanged and refuses
      unreadable sections without output (Step 2).
- [ ] AC5: read distinguishes recorded, not recorded and unreadable, and
      ignores fenced headings (Step 3).
- [ ] AC6–AC9: Protocols 03, 91, 93 and 06 and the mirror surfaces point to
      the shared definition (Step 4).
- [ ] AC10: no gate references the section (Step 5).
- [ ] AC11: the implementation PR carries its own section (Step 6).
