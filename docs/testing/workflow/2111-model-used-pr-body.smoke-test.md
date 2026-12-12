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
- [ ] Only Step 6 calls GitHub (`gh` authenticated). Step 6 makes no body
      edit: it re-adds an existing entry, which must be `unchanged`.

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

1. Write a body file `$S/body.md` holding a short paragraph, the content of
   `known.md`, then a blank line and a paragraph `Self-review log: ok`.
2. Run `python3 "$H" add --body-file "$S/body.md" --stage "Review fix" --runner "Claude Code" --how-known reported --model claude-opus-5-5 > "$S/body2.md"`.
   Then run the same command with `--body-file "$S/body2.md" --stage Implementation`,
   sending stdout to `$S/body3.md`.
3. Write `$S/plain.md` holding one paragraph. Run `python3 "$H" add --body-file "$S/plain.md" --stage Implementation --runner Codex --how-known unknown --reason "only a tier is configured" > "$S/created.md"`.
4. Write `$S/dup.md` holding `## Model Used` twice, each followed by the
   table from `known.md`. Run `python3 "$H" add --body-file "$S/dup.md" --stage "CI fix" --runner Codex --how-known unknown --reason "only a tier is configured" > "$S/dup-out.md"; echo "exit=$?"`.

**Expected result**:

- Step 2.2:
  - The first call reports `MODEL_USED_RESULT=appended`. `body2.md` has a
    second row right after the first, and the self-review paragraph is
    unchanged below the table.
  - The second call reports `MODEL_USED_RESULT=unchanged`, and `body3.md`
    equals `body2.md`.
- Step 2.3 reports `MODEL_USED_RESULT=created`, and the section is appended
  at the end of the body.
- Step 2.4 prints `exit=3` and reports `MODEL_USED_RESULT=unreadable` and
  `MODEL_USED_REASON=duplicate_heading`. `dup-out.md` is empty.

### Step 3: Read the section back

**Maps to**: AC5

1. Run `read --body-file` on `$S/body2.md`, on a body with no section, and on
   `$S/dup.md`.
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
2. Run `grep -rl "model-used-section" docs/workflow/development-workflow .claude/agents .claude/commands .cursor/agents .cursor/commands .codex/skills`.
   (The `.agents/skills` workflow skills are symlinks to `.codex/skills`, so
   they are not listed separately.)
3. Check each required location, not just each file. Run
   `grep -n -B12 "model-used-section" docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md docs/workflow/development-workflow/protocols/03-review-implementation-protocol.md`
   and read the anchor text just above each match. Then run
   `grep -n "render --stage Backport" docs/workflow/development-workflow/protocols/03-implement-development-protocol.md`.

**Expected result**:

- The list includes:
  - Protocols 03, 06, 91 and 93, and the code review protocol
    (`03-review-implementation-protocol.md`);
  - `model-used-section.md`, `cross-repo-pr-flow.md`,
    `agent-model-config.md` and `integrations/dsh.md`;
  - the developer, code-reviewer and automated-reviewer-loop agents for
    Claude Code and Cursor;
  - the Codex implementer, code-reviewer and reviewer-loop skills;
  - the Cursor `implement-development` and `review-code` commands, and the
    `run-reviewer-loop` commands for both runners.
- No Protocol 01 or 02 file and no product-manager or tech-lead surface
  appears.
- Step 4.3 shows one match next to each anchor below. The anchor text
  appears in the lines above the match (or in the same table row):
  - Protocol 91:
    - `### Model Used entry after pushing to an open implementation PR`
      (Step 3);
    - Step 5 Resume Rules;
    - `Multi-reviewer execution rules` (Step 7a);
    - the `needs_fixes` row;
    - inline fix rule item 3 (the push);
    - the fixer-dispatch instruction block (`Push once after all addressable
      fixes`, item 4 of the block quoted under `When dispatching a fixer
      agent`);
    - the `red` row;
    - Step 8a exit-4 failure handling ("push fixes, and re-enter Step 8a");
    - `Push fixes` (Step 9);
    - `Resolve, pass, and record` (DSH child model routing).
  - Protocol 93: the inline fix rule's post-push SHA check, and the
    `Fixer agent batching rule` post-push SHA check. In both, the lines
    above the match are the paragraph that closes the SHA verification
    ("If verification fails after one retry, report a BLOCKED state…").
  - The code review protocol: `Commit and push if repo-tracked files
    changed`.
  - The Protocol 03 grep finds the backport snippet.

### Step 5: Nothing enforces the section

**Maps to**: AC10

1. Run `grep -rn -i "model used\|model-used-section" REVIEW.md scripts/development-workflow/pr-review-loop.sh scripts/development-workflow/apply-readiness-labels.sh scripts/development-workflow/run-epic-delegated-gate.sh .github/workflows`.

2. Run `sed -n '/^## Step 8a:/,/^## Step 8b:/p' docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md | grep -n -i "model used\|model-used-section"`.
   Protocol 91 as a whole legitimately mentions the section; its Step 8a
   readiness checks must not.

**Expected result**: no match for Step 5.1. Step 5.2 finds exactly one match:
the exit-4 failure-handling bullet ("push fixes (adding the Model Used entry
… and re-enter Step 8a"), which tells the fixer to record its entry after
pushing (D4). No Step 8a check, label condition or gate row mentions the
section.

### Step 6: This item's own PR carries the section

**Maps to**: AC11

1. Run `python3 "$H" read --pr <implementation PR number>`.
2. Save the body with `gh pr view <implementation PR number> --json body --jq .body > "$S/live-before.md"`. Run `add --pr <implementation PR number> --expected-branch <implementation branch>` with the stage, runner, model and how-known of the `Implementation` entry from Step 6.1 (plus any `--reason` text when that entry is Unknown; the reason is not part of identity), then `echo "exit=$?"`. Save the body again to `$S/live-after.md` and run `cmp "$S/live-before.md" "$S/live-after.md"`.

**Expected result**:

- Step 6.1 returns `recorded`, with an `Implementation` entry naming the
  runner and model that authored the PR.
- Step 6.2 prints `exit=0` and `MODEL_USED_RESULT=unchanged`, and `cmp`
  reports no difference. No contributor that did not author commits is
  recorded; the write, retry and guard paths are covered by the stub-`gh`
  suite.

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
