# Smoke Test Runbook: Head-bound human waiver for a codex-github reviewer that never ran

**Feature**: Readiness accepts a recorded human waiver for a `codex-github`
reviewer that never ran (#2276)
**Spec**: [1_2276-codex-github-reviewer-waiver_specs.md](../../specs/developments/20261209142350_2276-codex-github-reviewer-waiver/1_2276-codex-github-reviewer-waiver_specs.md)
**Plan**: [2_2276-codex-github-reviewer-waiver_implementation-plan.md](../../specs/developments/20261209142350_2276-codex-github-reviewer-waiver/2_2276-codex-github-reviewer-waiver_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Ground rules

- Every step uses local fixtures and a stubbed `gh` on `PATH`. No step posts a
  waiver or override marker, a comment, a label or a review anywhere on
  GitHub, and no step asks anyone to.
- Step 14 is the only step that talks to GitHub. It is read-only
  (`--dry-run`, which adds and removes nothing) and may be run by an agent or
  a human.
- Case names below are the plan's indicative names. If the implementation
  renamed a case, use the renamed case that covers the same behavior and note
  the mapping in the PR body.

---

## Prerequisites

- [ ] The implementation branch is checked out in a clean worktree.
- [ ] `bash`, `jq`, `python3`, `shellcheck` and `npx` are available.
- [ ] For step 14 only: `gh auth status` succeeds.

No application, database or login is involved.

---

## Test Data

| Item | Value |
| --- | --- |
| Current head (fixture) | `aaaa111000000000000000000000000000000000` |
| Other head (fixture) | `bbbb222000000000000000000000000000000000` |
| Fixture authors | `maintainer` (admin), `writer` (write), `reader` (read), `outsider` (HTTP 404), configurable HTTP 502 logins |
| Codex bot login | `chatgpt-codex-connector[bot]` |
| Real PR for step 14 | #1832 (merged, `fix/1828-occupancy-query-brace`) or any implementation PR |

---

## Smoke Test Steps

### Step 0: Prepare a log directory

```bash
SMOKE_DIR="$(mktemp -d)"
echo "$SMOKE_DIR"
```

### Step 1: Run the new suite once

```bash
bash scripts/development-workflow/tests/test-reviewer-waiver.sh >"$SMOKE_DIR/waiver.log" 2>&1
echo "exit=$?"
tail -n 1 "$SMOKE_DIR/waiver.log"
grep '^FAIL:' "$SMOKE_DIR/waiver.log" || echo "no failures"
```

**Expected result**: `exit=0`, the last line reads `<n> passed, 0 failed`, and
no `FAIL:` line.

### Step 2: Valid waiver for the current head

**Maps to**: AC1

```bash
grep -E '^(PASS|FAIL): (waived_|write_permission_with_by|regression_label_waived|emit_verdict_json_)' "$SMOKE_DIR/waiver.log"
```

**Expected result**: every line is `PASS`. The `waived_*` lines cover exit 0,
`RESULT=labeled`, `REVIEWER_REPORT=codex-github:waived`,
`REVIEWER_WAIVER_PLATFORM=codex-github`, and the waiver JSON `by`, `head` and
`comment_url`; the JSON-verdict lines cover `reviewerWaiverPlatform` and
`reviewerWaiver`.

### Step 3: Markers that do not qualify

**Maps to**: AC2

```bash
grep -E '^(PASS|FAIL): (other_head|other_platform|blank_reason|by_mismatch|bot_author|bot_type_with_write_not_waived|read_only_author|marker_not_first_line|marker_after_blank_line_not_waived|uppercase_head_not_waived)_' "$SMOKE_DIR/waiver.log"
grep -E '^(PASS|FAIL): marker_after_tab_waived' "$SMOKE_DIR/waiver.log"
```

**Expected result**: all `PASS`. Each refused case shows exit 1, reason
`reviewer-check-absent`, no waiver field, no waiver JSON, no `:waived` report
and no label. A marker preceded only by a tab is still accepted.

### Step 4: Head occupancy (A, B, A) and no recorded transition

**Maps to**: AC3

```bash
grep -E '^(PASS|FAIL): (waiver_from_earlier_occupancy_not_waived|waiver_current_occupancy|no_transition_waiver_refused)_' "$SMOKE_DIR/waiver.log"
grep -E '^(PASS|FAIL): occ_' "$SMOKE_DIR/waiver.log"
```

**Expected result**: all `PASS`. A waiver written during the first occupancy
of the head is refused; the same waiver inside the current occupancy is
accepted; a head with no recorded transition refuses `reviewer-check-absent`;
every `occ_*` unit case is fail-closed.

### Step 5: Open Codex findings still block

**Maps to**: AC4

```bash
grep -E '^(PASS|FAIL): (blocking_review_not_waived|waiver_unresolved_thread_still_blocks|waiver_inline_finding_still_blocks|waiver_dismissed_review_body_blocks|waiver_thread_read_fails|waiver_resolved_thread_waived|waiver_outdated_thread_waived|waiver_foreign_thread_waived|clean_review_with_waiver_reports_review)' "$SMOKE_DIR/waiver.log"
```

**Expected result**: all `PASS`. Unresolved non-outdated threads, inline
findings and a finding under a dismissed review refuse `blocking-findings`
with no waiver reported; a failed thread read exits 2 with no label; resolved,
outdated or foreign threads do not block; a counted Codex review keeps
`codex-github:review`.

### Step 6: Unavailability notices

**Maps to**: AC5

```bash
grep -E '^(PASS|FAIL): (unavailability_not_waived|current_occupancy_notice_not_waived|stale_notice_earlier_head|no_transition_notice_not_waived|notice_without_waiver_unavailable|earlier_head_notice_without_waiver_check_absent)' "$SMOKE_DIR/waiver.log"
```

**Expected result**: all `PASS`. A notice in the current occupancy refuses
`reviewer-unavailable` with or without a waiver; a notice from an earlier head
does not block (waived with a waiver, `reviewer-check-absent` without); with
no recorded transition any notice refuses `reviewer-unavailable`.

### Step 7: Timeline reads fail closed

**Maps to**: AC6

```bash
grep -E '^(PASS|FAIL): timeline_' "$SMOKE_DIR/waiver.log"
```

**Expected result**: all `PASS`. A failed or empty fetch escalates
`codex-occupancy-timeline-fetch-failed`; GraphQL errors, a null pull request,
non-list nodes, no pages, a malformed second page, or a comment node after
the boundary without an id escalate `codex-occupancy-timeline-parse-failed`;
each of these exits 2 with no label and no waiver field. The control cases (a
node without an id before the boundary, comments on a second page) do not
escalate.

### Step 8: Permission and comment reads

**Maps to**: AC7

```bash
grep -E '^(PASS|FAIL): (non_collaborator|non_collaborator_then_valid_author_waived|permission_read_fails|empty_comment_read|lib_comment_read_fails_rc)' "$SMOKE_DIR/waiver.log"
```

**Expected result**: all `PASS`. A 404 author is dropped and an older valid
waiver from another author is then accepted; a 502 permission read refuses
even when another valid waiver exists; an empty comment read refuses; a
failed comment read makes the library return 1.

### Step 9: A later platform keeps the codex-github waiver

**Maps to**: AC8

```bash
bash scripts/development-workflow/tests/test-apply-readiness-labels.sh >"$SMOKE_DIR/readiness.log" 2>&1
echo "exit=$?"
grep -E '^(PASS|FAIL): waiver_survives_later_' "$SMOKE_DIR/readiness.log"
```

**Expected result**: `exit=0`; all `PASS`. With coderabbit clean the report is
`codex-github:waived,coderabbit:review` and the waiver author and comment are
kept; with coderabbit refusing, the refusal stands, no label is applied, and
`REVIEWER_WAIVER_PLATFORM=codex-github` is still reported.

### Step 10: Nothing else changes without a marker

**Maps to**: AC9

```bash
tail -n 1 "$SMOKE_DIR/readiness.log"
git diff --numstat origin/develop -- scripts/development-workflow/tests/test-apply-readiness-labels.sh
for part in 1 2 3 4; do
  bash "scripts/development-workflow/tests/test-readiness-label-matrix-part-$part.sh" >/dev/null 2>&1; echo "matrix-$part exit=$?"
  bash "scripts/development-workflow/tests/test-consumer-readiness-matrix-part-$part.sh" >/dev/null 2>&1; echo "consumer-$part exit=$?"
done
bash scripts/development-workflow/tests/test-readiness-partition-coverage.sh >/dev/null 2>&1; echo "partition exit=$?"
bash scripts/development-workflow/tests/test-consumer-tree-test-gating.sh >/dev/null 2>&1; echo "consumer-tree exit=$?"
bash scripts/development-workflow/tests/test-diagnostic-kv-batch.sh >/dev/null 2>&1; echo "kv-batch exit=$?"
bash scripts/development-workflow/tests/test-runner-diagnostic-emitters.sh >/dev/null 2>&1; echo "emitters exit=$?"
grep -E '^(PASS|FAIL): (br6_|notice_without_waiver_unavailable|emit_verdict_json_no_waiver)' "$SMOKE_DIR/waiver.log"
```

**Expected result**: the readiness suite reports `0 failed`; the `--numstat`
line shows `0` in its second (deleted lines) column (only additions in that
file); every matrix, consumer, partition, consumer-tree, kv-batch and
emitters run exits 0 (the last two run the extracted `emit_verdict`); the BR6
and delta cases pass: a coderabbit or greptile
platform with a malformed timeline escalates
`codex-occupancy-timeline-parse-failed`, a codex-github notice with no review,
no verdict and no marker refuses `reviewer-unavailable`, and the JSON verdict
without a waiver has no waiver keys.

### Step 11: Ported suite and planted-violation proofs

**Maps to**: AC10

1. Confirm the suite is registered:
   `bash scripts/development-workflow/select-test-suites.sh --report-gaps`
   lists no gap for `test-reviewer-waiver.sh`, and
   `printf '%s\n' scripts/development-workflow/apply-readiness-labels.sh | bash scripts/development-workflow/select-test-suites.sh --changed-files -`
   includes it.
2. Open the implementation PR body and check the planted-violation table: one
   row per rule in the plan's P14, each naming the edit, the failing
   assertions with the plant applied, and the passing count after restore.
3. Confirm no plant is committed: `git status --short` is clean and
   `git log -p origin/develop..HEAD` shows none of the plant edits.

**Expected result**: the suite is selected for changes to the files it
covers, and every P14 rule has recorded fail-then-pass evidence.

### Step 12: The #2116 override is unchanged

**Maps to**: AC11

```bash
git diff --stat origin/develop -- scripts/development-workflow/tests/test-pr-review-loop-human-override.sh scripts/development-workflow/tests/test-item-completion-self-check.sh
bash scripts/development-workflow/tests/test-pr-review-loop-human-override.sh >"$SMOKE_DIR/override.log" 2>&1; echo "override exit=$?"
bash scripts/development-workflow/tests/test-item-completion-self-check.sh >"$SMOKE_DIR/completion.log" 2>&1; echo "completion exit=$?"
grep -E '^(PASS|FAIL): (marker_rules_|override_leading_blank_line_accepted|permission_mode_)' "$SMOKE_DIR/waiver.log"
grep -n -E '^workflow_human_marker_(candidates|author_permission|newest_authorized)\(\)' scripts/development-workflow/workflow-lib.sh
```

**Expected result**: the `git diff --stat` output is empty; both suites exit
0; the shared-rule cases pass, including the override still accepting a
marker after leading blank lines; the three shared helpers are each defined
once, and both `workflow_reviewer_human_override_json` and
`workflow_reviewer_waiver_json` call them.

### Step 13: Protocol 93 and the changelog fragment

**Maps to**: AC12

```bash
grep -n 'Human waiver of a codex-github reviewer that never ran (#2276)' docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md
cat changelog.d/2276.added.codex-github-reviewer-waiver.md
bash scripts/development-workflow/changelog-fragments.sh validate
npx markdownlint-cli2 docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md changelog.d/2276.added.codex-github-reviewer-waiver.md
```

**Expected result**: the section exists after the #2116 section and states the
marker, the validity rules, the occupancy rule, both escalation codes, the two
no-marker deltas, the output fields, and that agents never post the marker;
the fragment matches the plan's P12 literal; validation and lint pass.

### Step 14 (optional, read-only): Live timeline shape on a real PR

**Maps to**: AC9 (no false escalation on a real GitHub response)

Read-only: `--dry-run` applies, removes and annotates nothing. Do not post
anything on the PR.

```bash
cfg="$SMOKE_DIR/codex-only.yaml"
printf 'review:\n  on_ready:\n    github:\n      - codex-github\n' >"$cfg"
pr=1832
branch="$(gh pr view "$pr" --json headRefName --jq .headRefName)"
AI_DEV_WORKFLOW_CONFIG_FILE="$cfg" bash scripts/development-workflow/apply-readiness-labels.sh \
  --pr "$pr" --branch "$branch" --label ready-for-human-review --dry-run >"$SMOKE_DIR/live.log" 2>&1
grep -E '^(RESULT|REASON|DRY_RUN|REVIEWER_REPORT)=' "$SMOKE_DIR/live.log"
```

**Expected result**: `DRY_RUN=true`; `REASON` is not
`codex-occupancy-timeline-fetch-failed` or
`codex-occupancy-timeline-parse-failed`; no `REVIEWER_WAIVER_PLATFORM` line
(the PR has no marker). The step counts only when the `codex-github` path
was reached: `REASON` is `reviewer-check-absent`, `blocking-findings` or
`reviewer-unavailable`, or `RESULT=labeled` with `REVIEWER_REPORT` naming
`codex-github`. Any earlier refusal (for example CI or PR ownership) proves
nothing about the timeline read; rerun the step on another implementation
PR. Record the PR number and reason in the PR body.

### Last Step: Validate and clean up

- Tick every assertion below.
- Remove the log directory with `rm -r -- "$SMOKE_DIR"` after checking that
  it prints the `mktemp` path from step 0.

---

## Assertions Checklist

- [ ] AC1: a valid current-head waiver from a write user labels the PR and
  reports `codex-github:waived` with author, head, reason and comment, plain
  and JSON (step 2).
- [ ] AC2: other head, other platform, blank reason, mismatching `by`, bot,
  read-only author and a marker off the first line are ignored and refuse
  `reviewer-check-absent` (step 3).
- [ ] AC3: a waiver from an earlier occupancy is ignored; a head with no
  recorded transition accepts no waiver (step 4).
- [ ] AC4: open Codex findings refuse `blocking-findings` with no waiver
  reported; a counted Codex review keeps the review path (step 5).
- [ ] AC5: a current-occupancy notice refuses `reviewer-unavailable` with or
  without a waiver; an earlier-head notice does not block; no transition means
  any notice refuses (step 6).
- [ ] AC6: timeline fetch and parse failures escalate with the two codes, no
  label, no waiver (step 7).
- [ ] AC7: a 404 drops only that author; other permission failures and
  unreadable comments grant no waiver (step 8).
- [ ] AC8: a later comment-only platform neither inherits nor erases the
  waiver (step 9).
- [ ] AC9: existing suites pass with additions only; only the two named
  deltas change verdicts (steps 10 and 14).
- [ ] AC10: the suite runs in the harness with local fixtures, and every P14
  rule has recorded planted-violation proof (steps 1 and 11).
- [ ] AC11: the marker rules are defined once; the override suites are
  unedited and pass (step 12).
- [ ] AC12: Protocol 93 section and changelog fragment exist and pass lint
  (step 13).

---

## Seed Data Reference

| Entity | Scenario | How to load |
| --- | --- | --- |
| Synthetic PR state, comments, reviews, timeline, permissions | Every case | Built inside `test-reviewer-waiver.sh` and `test-apply-readiness-labels.sh` through the readiness fixture's `MOCK_*` variables |

---

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Partition coverage fails after the fixture change | A new `MOCK_*` variable is exported or passed as an env assignment by the fixture | Read new knobs as `${VAR:-default}` and export them only from the suite that needs them (plan Rule 6 record S1) |
| Override suite logs an unexpected synthetic `gh` call | The shared helper changed the `gh` argv | Keep the exact comment-read and permission-read argv (plan P2) |
| A waiver case exits silently | `set -e` tripped inside a library case | Capture return codes with `\|\| rc=$?`, as Ronda's suite does |
| Step 14 refuses `ownership-mismatch` | `--branch` does not match the PR head branch | Re-read `headRefName` for the PR and pass it |

---

## Known Limitations

- The suites prove behavior against synthetic GitHub responses only. Step 14
  checks one real timeline response, read-only, and does not exercise a real
  waiver marker; by design no step posts one.
- Step 14 uses a configuration file that lists only `codex-github`, so it
  checks the timeline parse on the codex path, not this repository's own
  reviewer policy.
