# Smoke Test Runbook: Run item expected merge risk in the policy confirmation

**Feature**: "Expected merge risk" section in the `/run-item` policy confirmation (#1449)
**Spec**: [1_1449-expected-risk-confirmation_specs.md](../../specs/developments/20261210134219_1449-expected-risk-confirmation/1_1449-expected-risk-confirmation_specs.md)
**Plan**: [2_1449-expected-risk-confirmation_implementation-plan.md](../../specs/developments/20261210134219_1449-expected-risk-confirmation/2_1449-expected-risk-confirmation_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch (or on
      `develop` after merge), with `gh` authenticated for read access.
- [ ] `jq`, `python3` and `git` on `PATH`.
- [ ] No local changes you care about in `refs/` (the runbook checks that
      refs do not change).
- [ ] Every step is read-only. No step creates branches, comments, labels,
      tracker updates or pull request edits.

---

## Test Data

| Item | Value |
| --- | --- |
| Prelude | `./scripts/development-workflow/run-bounded-prelude.sh` |
| Item with an open implementation PR | `<ITEM_WITH_PR>`: issue #1449 while its implementation PR is open (it changes workflow scripts, so it classifies `medium`) |
| Fresh Backlog item | `<BACKLOG_ITEM>`: any Backlog issue with no plan, branch or pull request (pick one with `gh issue list --state open`) |
| Epic | `<EPIC>`: any open epic issue |
| Flags (explicit) | `--delegate-review --may-merge --may-start-backlog true` |

Set a shorthand for the steps (Bash or zsh):

```bash
P=./scripts/development-workflow/run-bounded-prelude.sh
```

---

## Smoke Test Steps

### Step 0: Record the ref baseline

1. Run `git for-each-ref > /tmp/refs-before.txt`.
2. Run `ls -l "$(git rev-parse --git-path FETCH_HEAD)"` and note whether
   `FETCH_HEAD` exists and its modification time.

### Step 1: Exceeds max risk with a flag ceiling

**Maps to**: AC1, AC7 (mappable paths), AC8

1. Run `$P --original-command "/run-item <ITEM_WITH_PR> --delegate-review --may-merge --may-start-backlog true --max-risk low" --issue <ITEM_WITH_PR> --delegate-review --may-merge --may-start-backlog true --max-risk low`.
2. Read the text output.

**Expected result**: an `Expected merge risk:` block appears directly after
the `Effective policy:` lines and before `Human checkpoints:`. Its first line
shows `medium`, `evidence: open pull request #<n> at <7-char sha>`,
`ceiling low (invocation flag)` and `outcome: Exceeds max risk`. Up to five
contributing-path lines follow, each with its category reason (for example
`workflow script or harness change: ...`), then `and N more` if there are
more. The advice names `--max-risk medium` and says raising the ceiling
widens what the runner may merge without a human. The map pointer names
`guardrails.md#mapping-product-paths-to-low`. `Requires confirmation`,
`Reason` and `Copy-paste equivalent` read the same as in Step 2.

### Step 2: Within max risk

**Maps to**: AC2, AC8

1. Re-run Step 1 with `--max-risk medium` in both places.

**Expected result**: `outcome: Within max risk` with the reminder that the
merge gate classifies the actual change. There is no exceeds advice and no
map pointer. Apart from `--max-risk` and the section itself, the confirmation
lines match Step 1.

### Step 3: Unknown with no evidence, low and medium ceilings

**Maps to**: AC3, AC16

1. Run `$P --original-command "/run-item <BACKLOG_ITEM> --delegate-review --may-merge --may-start-backlog true --max-risk low" --issue <BACKLOG_ITEM> --delegate-review --may-merge --may-start-backlog true --max-risk low`.
2. Repeat with `--max-risk medium`.

**Expected result**: both show `Expected risk: unknown`, `evidence: none`,
`outcome: Unknown` and `Reason: no implementation plan, branch or pull
request yet`. Only the `low` run adds the hint containing the plain text
`uncategorized files default to medium` (no backticks anywhere in the
section), with the map pointer. No level is shown.

### Step 4: Not compared when delegated merge is off

**Maps to**: AC6

1. Re-run Step 1 with `--no-may-merge` instead of `--may-merge`.
2. Re-run Step 1 with `--no-delegate-review` instead of `--delegate-review`.

**Expected result**: both show `outcome: Not compared` and
`Reason: a human merges in this run`. The expected level (`medium`) is still
shown. No exceeds advice and no raise-ceiling wording appear.

### Step 5: Ceiling from guardrails differs from the Max risk line

**Maps to**: AC13

1. Run the T3 suite case for AC13:
   `bash scripts/development-workflow/tests/test-run-bounded-prelude.sh`,
   and find the AC13 case names in the output.

**Expected result**: the AC13 cases pass. They assert
`ceiling medium (guardrails stages.implementation.max_merge_risk)`, the note
that this differs from the Max risk line (`low`), the copy-paste note naming
`--max-risk low` and `--max-risk medium`, and an unchanged copy-paste
command.

### Step 6: Edge outcomes and evidence rules

**Maps to**: AC4, AC5, AC7, AC15, AC17

1. Run `python3 scripts/development-workflow/tests/test-bounded-prelude-performance.py -v`.
2. Run `bash scripts/development-workflow/tests/test-workflow-risk-paths.sh`.
3. Run `bash scripts/development-workflow/tests/test-run-epic-risk-classifier.sh`.

**Expected result**: all pass, including the scenarios for plan evidence
(prediction label, PR wins over plan), plan naming no files, unavailable
pull request evidence, an invalid path risk map, two open implementation pull
requests, two candidate branches, an empty change with no plan fallback,
already merged with the merged head still present, a follow-up branch after
two merged pull requests, floor-path notes, and `workflow_hub` mode giving
`product repository not resolved` with no hint.

### Step 7: Evidence lookup timeout

**Maps to**: AC14, AC16

1. Create a slow `gh` shim and run the prelude with a short budget:

   ```bash
   SHIM_DIR="$(mktemp -d)"
   printf '#!/usr/bin/env bash\ncase "$*" in *refPrefix*|*compare/*|*" diff "*) exec sleep 60;; esac\nexec "%s" "$@"\n' "$(command -v gh)" > "$SHIM_DIR/gh"
   chmod +x "$SHIM_DIR/gh"
   time env PATH="$SHIM_DIR:$PATH" BOUNDED_PRELUDE_TIMEOUT_SECONDS=20 "$P" --original-command "/run-item <BACKLOG_ITEM> --delegate-review --may-merge --may-start-backlog true --max-risk low" --issue <BACKLOG_ITEM> --delegate-review --may-merge --may-start-backlog true --max-risk low
   ```

**Expected result**: the prelude exits 0 in under 20 seconds.
The section shows `outcome: Unknown` and `Reason: evidence lookup timed out`
without the low-ceiling hint. `ps` shows no leftover `sleep 60` from the shim:
the shim replaces itself with `sleep` (`exec`), so the per-call kill (plan D3)
ends it. A shim that ran `sleep` as its own child would leave that child
behind after the kill, which is the plan's accepted residual, not a defect.
The shim stalls only evidence-step calls: the branch GraphQL query, compare
API calls, and `gh pr diff`. It matches the GraphQL query by its text, so it
relies on the evidence step passing the query inline as `-f query=...`, which
puts `refPrefix` in the arguments (plan D4 pins this). Other `gh` calls,
including the scope resolver's GraphQL Projects reads, pass straight to the
real `gh`, so the scope stage is not slowed. If the prelude still times out
globally (exit 124 with a stage other than `expected_risk`), record the stage
and treat it as a runbook defect.

### Step 8: `/run-epic` and `/run-items` are unchanged

**Maps to**: AC12

1. Run `$P --original-command "/run-epic issues <EPIC>" --epic <EPIC> --json | jq '.policyRecommendation | has("expectedRisk")'`.
2. Run the same prelude in text mode for `--items "<ITEM_WITH_PR>,<BACKLOG_ITEM>"` with `--original-command "/run-items <ITEM_WITH_PR> <BACKLOG_ITEM>"`.

**Expected result**: Step 8.1 prints `false`. The text output of Step 8.2 has
no `Expected merge risk:` block.

### Step 9: Machine-readable output

**Maps to**: AC8, UX rule "same content in machine-readable output"

1. Re-run Step 1 with `--json` and read
   `.policyRecommendation.expectedRisk` and
   `.policyRecommendation.confirmationSummary.expectedRiskLines`.

**Expected result**: `expectedRisk.outcome` is `exceeds_max_risk`,
`advisory` is `true`, and `ceiling.source` is `invocation_flag`.
`expectedRiskLines` equals the text block from Step 1, and
`confirmationSummary.invocationBinding` matches Step 2's apart from `maxRisk`.

### Step 10: Read-only guarantee

**Maps to**: AC10

1. Run `git for-each-ref > /tmp/refs-after.txt && diff /tmp/refs-before.txt /tmp/refs-after.txt`.
2. Check `FETCH_HEAD` again as in Step 0.
3. Open the pull request and issue used above in the browser.

**Expected result**: no ref differences; `FETCH_HEAD` is unchanged (no
fetch); no new comment, label, review or check run on the pull request or the
issue.

### Step 11: Documentation and surfaces

**Maps to**: AC9, AC11

1. Open `docs/workflow/development-workflow/guardrails.md` and find
   "Mapping product paths to low" in "Project Path Risk Maps".
2. Open `guardrails-enforcement.md` Gate 5.
3. Run `grep -rl "Expected merge risk" .claude .cursor .agents .codex docs/workflow`.
4. Run `grep -l "guardrails.md#mapping-product-paths-to-low" docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md docs/workflow/development-workflow/bounded-run-prelude.md docs/workflow/development-workflow/guardrails-enforcement.md`.

**Expected result**: the note has a `risk_paths` example mapping product
paths to `low`. It says floor paths cannot be lowered and that a `low`
mapping widens delegated merge authority. Gate 5 points to the note and says
Gate 5 stays authoritative. The grep lists Protocol 91,
`bounded-run-prelude.md`, and the `/run-item` command, skill and agent
surfaces named in the plan, each describing the section as advisory.
`.agents/skills/run-item-work/SKILL.md` is absent by design because it
delegates to the `run-item` skill. Step 11.4 lists all three files: Protocol
91, `bounded-run-prelude.md` and `guardrails-enforcement.md` each link the
note.

### Last Step: Validate

- Confirm every assertion in the checklist below.
- Remove the shim directory from Step 7.

---

## Assertions Checklist

- [ ] AC1: exceeds with a flag ceiling, contributing paths, flag advice and map pointer (Step 1)
- [ ] AC2: within, with the reminder and no exceeds wording (Step 2)
- [ ] AC3: unknown with no evidence; hint only at `low` (Step 3)
- [ ] AC4: plan evidence labeled as a prediction; PR wins over plan (Step 6)
- [ ] AC5: each edge reason, and the prelude still completes (Step 6)
- [ ] AC6: not compared when delegated merge is off (Step 4)
- [ ] AC7: floor note without pointer; pointer for mappable-only paths (Steps 1, 6)
- [ ] AC8: policy, copy-paste, confirmation and binding unchanged (Steps 1, 2, 9)
- [ ] AC9: guardrails note, and Gate 5 pointer (Step 11)
- [ ] AC10: no refs, fetches, comments, labels or check runs (Step 10)
- [ ] AC11: surfaces describe the advisory section (Step 11)
- [ ] AC12: `/run-epic` and `/run-items` unchanged (Step 8)
- [ ] AC13: guardrails ceiling differs from the Max risk line (Step 5)
- [ ] AC14: timeout gives Unknown, and the prelude completes in time (Step 7)
- [ ] AC15: hub mode gives "product repository not resolved" (Step 6)
- [ ] AC16: no hint outside row 8 (Steps 6, 7)
- [ ] AC17: follow-up branch after merges is the evidence (Step 6)

---

## Seed Data Reference

None. The suites build synthetic fixtures, and the live steps read existing
items only.

---

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Every run shows `pull request evidence unavailable` | The tracker is Linear (PR lookups are deferred), or `gh` is not authenticated | Use a GitHub Projects repository, and run `gh auth status` |
| Step 1 shows `implementation change already merged` | The item's implementation PR has merged | Use another item with an open implementation PR |
| The section is missing for `/run-item` | The prelude was called with `--items` or `--epic` | Pass one item target flag (`--issue`, `--target`, ...) |

---

## Known Limitations

- Live steps depend on current repository state. Pick items that match the
  Test Data descriptions at the time you run them.
