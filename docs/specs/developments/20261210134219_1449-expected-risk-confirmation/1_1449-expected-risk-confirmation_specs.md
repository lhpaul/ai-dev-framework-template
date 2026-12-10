# Run item: expected merge risk in the policy confirmation — Spec

**Depends on**: 1949-project-risk-paths, 1048-orchestration-command-refactor

---

## Overview

`/run-item` prints a policy confirmation summary before it changes anything.
The summary shows the effective maximum merge risk, but says nothing about
how risky the item's change is likely to be. When delegated merge is on and
the change is riskier than the maximum, the run finds out only at the
delegated merge gate, after review and CI are already clean, and a human has
to step in late. Downstream PR #76 (AMP-31) is an example: ordinary product
files defaulted to medium, and the run had `--max-risk low`. Item #1837
(PR #1856) is another.

This item adds an expected merge risk to the `/run-item` confirmation
summary. The runner predicts the risk from evidence that already exists and
compares it with the run's maximum risk. The summary then says one of these:
the expected risk is within the maximum, it exceeds the maximum (so the merge
will need a human unless the maximum is raised), or it is unknown and why.
The prediction is advisory and read-only, and the merge gate stays
authoritative. The documentation also tells downstream repositories how to
map their own product paths to `low` with the project path risk map from
#1949, so ordinary implementation files no longer default to `medium`.

Source: issue #1449, its 2026-09-30 comment (retrospective on PR #1856,
item #1837), and the maintainer's scope decision of 2026-12-10 (option A).

---

## Resolved Decisions

These are product constraints for this spec and are not reopened here:

- **D1 — Option A.** Pre-classify the expected risk before the confirmation
  summary, compare it with the run's maximum risk, and say so up front when
  it is exceeded. Add a documentation note that points to the project path
  risk map (`guardrails.risk_paths`, #1949).
- **D2 — Advisory only.** The expected risk never blocks the run, never
  changes the effective policy, and never changes whether confirmation is
  required. The delegated merge gate (Gate 5) classifies the real change and
  stays the only authority on merge risk.
- **D3 — No guessing.** When no evidence names the paths the change will
  touch, the expected risk is reported as unknown, with the reason. The item
  type or title alone never produces a risk level.
- **D4 — Same rules as the merge gate.** The prediction classifies paths with
  the same rules the merge gate uses: built-in categories, the project path
  risk map, and high floors that cannot be lowered. It does not add,
  remove or re-rank any risk category.
- **D5 — `/run-item` only.** This iteration changes the `/run-item`
  confirmation summary and its deprecated alias `/run-item-work`. The
  `/run-items` and `/run-epic` summaries stay unchanged (see Open Question 2).
- **D6 — Rejected options.** Treating bounded Fast Track diffs with a clean
  review as `low` by default (option C) is rejected because it weakens the
  delegated merge gate. Closing the issue as already covered by #1949
  (option B) is rejected.

---

## Terms

- **Maximum risk**: the effective maximum merge risk of the run, as shown in
  the summary's existing "Max risk" line (from the invocation flag,
  repository guardrails, or conservative defaults).
- **Implementation change**: the change that delivers the item: a feature,
  fix, refactor or hotfix branch and its pull request. Spec-only and
  plan-only pull requests are not implementation changes.
- **Expected risk**: the risk level (`low`, `medium` or `high`) the merge
  gate's path rules give to the paths the implementation change touches or is
  planned to touch. It is path risk only. Merge-time blockers such as draft
  state, CI, or review findings are not part of it.
- **Evidence source**: where the predicted paths come from (see BR2).

---

## Use Cases

### Use Case 1: Expected risk exceeds the maximum risk

**Actor**: The human operator who invokes `/run-item`.

**Preconditions**:

- Delegated merge is on for the run.
- Evidence names the paths of the item's implementation change (BR2).
- The expected risk is higher than the maximum risk.

**Steps**:

1. The operator runs, for example,
   `/run-item 1837 --delegate-review --may-merge --max-risk low`.
2. The runner prints the confirmation summary before any change.

**Postconditions**:

- The summary has an "Expected merge risk" section directly after
  "Effective policy". It shows the expected risk, the evidence source, the
  outcome "Exceeds max risk", and the paths that raise the risk.
- The section states plainly that a delegated merge of this change will stop
  for a human at the merge gate, and that the operator can avoid this by
  re-invoking with a maximum risk at least equal to the expected risk (for
  example `--max-risk medium`). Raising it widens what the runner may merge
  without a human.
- The effective policy, the copy-paste equivalent and the confirmation rules
  are unchanged.

**Information shown**:

- Expected risk level and evidence source, for example "medium (from open
  pull request #1856 at abc1234)".
- Up to five contributing paths, each with its category reason, for example
  "uncategorized implementation file: main.py", followed by "and N more"
  when there are more.
- When at least one contributing path is an uncategorized implementation
  file, a pointer to the project path risk map documentation.
- When the expected risk comes from a high floor (for example an
  authentication, secrets, permissions, release-tooling or non-test CI
  workflow path),
  a note that the path risk map cannot lower that floor.

**Actions available**:

- Accept the policy as it is and expect a human merge.
- Re-invoke with a higher maximum risk.
- Re-invoke without delegated merge.

**Considerations**:

- With all autonomy flags explicit, the run proceeds right after printing the
  summary, as today (D2). The warning is still printed before any change.
- With an inferred flag or a pending checkpoint, the run already waits for
  human acceptance; the warning is part of what the human accepts.

### Use Case 2: Expected risk is within the maximum risk

**Actor**: The human operator who invokes `/run-item`.

**Preconditions**: Delegated merge is on, evidence names the paths, and the
expected risk is at or below the maximum risk.

**Steps**: Same as Use Case 1.

**Postconditions**: The "Expected merge risk" section shows the expected
risk, its evidence source, and the outcome "Within max risk". It adds a
reminder that the merge gate classifies the actual change and that the
change can still grow. No other wording changes.

### Use Case 3: Expected risk is unknown

**Actor**: The human operator who invokes `/run-item`.

**Preconditions**: Delegated merge is on, and no evidence names the paths of
the implementation change, or the evidence cannot be read (BR5). A typical
case is a fresh Backlog or Fast Track item with no plan, branch or pull
request.

**Steps**: Same as Use Case 1.

**Postconditions**:

- The section shows "Expected risk: unknown" with the outcome "Unknown" and
  one reason, for example "no implementation plan, branch or pull request
  yet".
- The section says that the merge gate will classify the actual change.
- When the maximum risk is `low`, the section adds a hint: files outside the
  built-in low categories (docs and tests) default to `medium`, so a
  delegated merge may stop for a human unless the repository maps those
  paths in its project path risk map or the maximum risk is raised. The hint
  points to the documentation note (AC9).

**Considerations**:

- No level is guessed from the item type, title or description (D3).

### Use Case 4: Merge is not delegated

**Actor**: The human operator who invokes `/run-item`.

**Preconditions**: Delegated merge is off for the run.

**Steps**: Same as Use Case 1.

**Postconditions**: The section shows the expected risk (or unknown, with
the reason) and the outcome "Not compared", stating that a human merges in
this run. No exceeds warning and no "raise max risk" advice is printed.

### Use Case 5: A downstream maintainer maps product paths to low

**Actor**: A maintainer of a repository that uses the workflow template.

**Preconditions**: Delegated merges of ordinary product fixes stop because
those files default to `medium`.

**Steps**:

1. The maintainer follows the pointer from the summary or the merge-gate
   documentation to the project path risk map documentation.
2. The maintainer reads the note on mapping product paths to `low`, with an
   example and its cautions.
3. The maintainer adds rules for the product paths they consider low risk.

**Postconditions**: Later `/run-item` summaries and merge-gate
classifications treat those paths as `low`. High floors still apply.

---

## Business Rules

- **BR1 — Advisory only.** The expected risk and its outcome never stop the
  run, never change the effective policy, the copy-paste equivalent, the
  confirmation requirement, the confirmation reason, or the invocation-scoped
  policy binding. Confirming the summary does not waive a later merge-gate
  risk stop.
- **BR2 — Evidence sources and precedence.** The runner uses the first
  source that applies, in this order:
  1. **Open pull request**: the open pull request of the item's
     implementation change, at its current head. Its changed files are the
     evidence.
  2. **Implementation branch**: an implementation branch for the item with
     commits ahead of its base and no open pull request. Its changes
     against the base are the evidence.
  3. **Implementation plan**: the item's implementation plan, merged or in an
     open plan pull request (latest revision), when it names the files the
     change will touch. The named files are the evidence, and the source is
     labeled as a prediction.
  4. **None**: the expected risk is unknown.
  An actual change (sources 1 and 2) always wins over a plan, even when its
  risk is lower than the plan's.
- **BR3 — Not evidence.** The spec, the item type (for example Fast Track
  or Bug), the title, the description and labels never produce a risk level.
  A plan that does not name files, or names only placeholders, counts as no
  plan for this purpose (outcome Unknown, reason "plan does not name the
  files to change").
- **BR4 — Classification.** Expected risk is the highest risk among the
  evidence paths, using the same path rules as the merge gate (D4).
  Empty evidence is never treated as `high`; it is unknown.
- **BR5 — Unreadable or conflicting evidence.** The outcome is Unknown, with
  the matching reason, when pull request evidence is unavailable (for example
  a failed or rate-limited lookup), when the branch or plan cannot be read,
  when more than one open implementation pull request exists for the item,
  or when the repository's project path risk map is invalid. For an invalid
  map, the reason also says that the merge gate will stop on the same error
  until the map is repaired. None of these fail the prelude.
- **BR6 — Comparison.** With delegated merge on, the outcome is "Exceeds max
  risk" when the expected risk ranks above the maximum risk, and "Within max
  risk" otherwise (`low` < `medium` < `high`). With delegated merge off, the
  outcome is "Not compared". With no expected risk, the outcome is
  "Unknown".
- **BR7 — Read-only.** Pre-classification reads only. It creates no
  branches, comments, labels, tracker updates, pull request edits or check
  runs. It does not run reviewers or wait for CI. The summary's existing
  read-only guarantee stays true.
- **BR8 — Single snapshot.** The prediction reflects the evidence at the
  moment the summary is printed. It is not refreshed during the run, and
  later changes to the branch or plan do not update an already printed
  summary.

---

## UX Rules

- The "Expected merge risk" section appears in every `/run-item`
  confirmation summary, directly after "Effective policy" and before "Human
  checkpoints".
- The section's first line always shows the expected risk (or "unknown"),
  the evidence source, and the outcome display label.
- "Exceeds max risk" wording names both levels and both choices (human merge,
  or a higher maximum risk) in plain language.
- At most five contributing paths are listed, highest risk first, then
  "and N more".
- The project path risk map pointer appears only when it can help: for
  Exceeds driven by at least one uncategorized implementation file, and for
  Unknown with a `low` maximum risk. It never appears when the only
  contributing paths are high floors.
- The same section content is available in the prelude's machine-readable
  output, so every runner surface can show it without recomputing it.

---

## Statuses / Enum Values

Outcome display labels (machine values are chosen in the implementation
plan):

| Display label | Meaning |
| ------------- | ------- |
| Within max risk | Delegated merge on; expected risk is at or below the maximum risk |
| Exceeds max risk | Delegated merge on; expected risk ranks above the maximum risk |
| Unknown | No usable evidence, or evidence could not be read (BR3, BR5) |
| Not compared | Delegated merge off; a human merges in this run |

Evidence source display labels: "open pull request #N at `<short head>`",
"implementation branch `<name>`", "implementation plan (prediction)", and
"none".

### Decision matrix

Rows are evaluated in order; the first matching row decides.

| # | Condition | Outcome | Summary adds |
| - | --------- | ------- | ------------ |
| 1 | Delegated merge off | Not compared | Expected risk or unknown reason; "a human merges in this run" |
| 2 | Evidence unreadable, conflicting, or path risk map invalid (BR5) | Unknown | Reason; merge gate classifies the actual change |
| 3 | No source applies, or plan names no files (BR2 item 4, BR3) | Unknown | Reason; `low` maximum risk adds the path risk map hint |
| 4 | Expected risk ranks above maximum risk | Exceeds max risk | Contributing paths; human-merge or raise-maximum choice; map pointer when applicable |
| 5 | Expected risk at or below maximum risk | Within max risk | Reminder that the merge gate classifies the actual change |

Row 1 is first, so a run without delegated merge never gets an exceeds
warning. In row 1 the expected risk is still computed under rows 2–5's
evidence rules for display, but no comparison is made.

---

## Operational Visibility

- **Output**: the summary section is the only visible output. Nothing is
  posted to the pull request or tracker (BR7).
- **Audit trail**: none added. The printed summary in the run transcript is
  the record that the operator was told before any change.

---

## Template-Fit Check and Consumer Sync Impact

The `/run-item` surfaces, the bounded prelude and the guardrails
documentation are synced to consumer repositories. Consumers gain the new
summary section and the documentation note. No consumer configuration is
required. A consumer without a project path risk map sees the built-in
categories, as today. No merge decision changes for any consumer.

---

## Acceptance Criteria

- [ ] **AC1** — With delegated merge on, `--max-risk low`, and an open
  implementation pull request that changes an uncategorized implementation
  file, the `/run-item` summary shows the "Expected merge risk" section after
  "Effective policy" with "medium", the pull request source, "Exceeds max
  risk", the file with its category reason, the human-merge or raise-maximum
  choice, and the path risk map pointer (matrix row 4).
- [ ] **AC2** — With delegated merge on, `--max-risk medium`, and the same
  pull request, the outcome is "Within max risk" with the merge-gate reminder
  and no exceeds wording (row 5).
- [ ] **AC3** — For an item with no implementation plan, branch or pull
  request, the outcome is "Unknown" with the reason "no implementation plan,
  branch or pull request yet". With `--max-risk low` the path risk map hint
  is shown; with `--max-risk medium` it is not. No level is shown for a
  Fast Track or Bug item without evidence (rows 3, D3).
- [ ] **AC4** — For an item whose implementation plan names files and which
  has no implementation branch or pull request, the source is labeled
  "implementation plan (prediction)" and the level follows those files. When
  an open implementation pull request also exists, the pull request wins
  (BR2).
- [ ] **AC5** — A plan that names no files, unavailable pull request
  evidence, two open implementation pull requests for the item, and an
  invalid project path risk map each give "Unknown" with their own reason,
  and the prelude still completes (rows 2–3, BR5).
- [ ] **AC6** — With delegated merge off, the outcome is "Not compared" and
  no exceeds or raise-maximum wording appears, even when the expected risk is
  `high` (row 1).
- [ ] **AC7** — When the only path that raises the risk is a high floor (for
  example a path under `auth/`), the summary notes that the path risk map
  cannot lower it and does not show the map pointer.
- [ ] **AC8** — For the same item and evidence, the effective policy,
  copy-paste equivalent, confirmation requirement, confirmation reason and
  invocation binding are identical with and without this feature, in every
  outcome (BR1). With all flags explicit and "Exceeds max risk", the run
  continues exactly as before.
- [ ] **AC9** — The project path risk map documentation has a note for
  downstream repositories on mapping product paths to `low`, with an example
  and the cautions that floors cannot be lowered and that a `low` mapping
  widens delegated merge authority. The merge-gate documentation and the
  `/run-item` surfaces point to it.
- [ ] **AC10** — Running the prelude makes no tracker, branch, pull request,
  label, comment or check-run change in any outcome (BR7).
- [ ] **AC11** — The Claude, Cursor and Codex `/run-item` command or skill
  surfaces, the item orchestrator surfaces, Protocol 91 and the bounded
  prelude documentation describe the section and its advisory nature. DSH
  uses the shared Codex skills. `/run-item-work` behaves identically.
- [ ] **AC12** — The `/run-items` and `/run-epic` summaries are unchanged.

---

## Brief Coverage

Brief objective list:

1. Fix the case where `maxRisk=low` plus uncategorized product files always
   blocks delegated merge of a clean Fast Track fix (issue body).
2. Suggested direction: treat narrow Fast Track diffs with clean review as
   `low` (issue body).
3. Suggested direction: document that product-code fixes need
   `--max-risk medium` with delegated merge (issue body).
4. Suggested direction: expand classifier categories so small product paths
   do not default to `medium` (issue body).
5. Pre-classify expected risk before the confirmation summary and say when it
   exceeds the maximum risk (2026-09-30 comment; scope decision item 1).
6. Docs note pointing to `guardrails.risk_paths` for mapping product paths to
   `low` (scope decision item 2).

| # | Objective | Covered by |
| - | --------- | ---------- |
| 1 | Low maximum risk plus uncategorized product files | AC1, AC3, AC9 (surfaced up front; fixable by path map) |
| 2 | Fast Track clean diffs as `low` | Out of Scope (option C) |
| 3 | Document the `medium` requirement | AC1, AC3 (summary advice), AC9 |
| 4 | Expand classifier categories | AC9 (project path risk map from #1949) |
| 5 | Pre-classify and warn at confirmation | AC1–AC8, AC10–AC12 |
| 6 | Docs note on `risk_paths` | AC9 |

**Deferral note (objective 2)**: treating bounded Fast Track diffs with a
clean review as `low` by default is deferred indefinitely, because it would
weaken the delegated merge gate. The maintainer rejected it in the
2026-12-10 scope decision; no further human confirmation is requested.

---

## Out of Scope (MVP)

- Treating Fast Track or clean-review diffs as `low` by default (option C).
- Any change to risk levels, categories, floors, or the delegated merge
  gate's decision.
- Stopping or pausing the run because of the expected risk (see Open
  Question 1).
- Expected risk for spec-only and plan-only pull requests; the merge gate
  classifies them as today.
- The `/run-items` and `/run-epic` summaries (see Open Question 2).
- Refreshing the prediction during the run, or linking a later merge-gate
  risk stop back to the printed prediction in the terminal report.
- Predicting paths from the spec, item type, title or description.

---

## Open Questions

1. When the outcome is "Exceeds max risk" and every autonomy flag was
   explicit, should the run pause for an explicit acceptance instead of
   continuing? Default in this spec: no pause (D2, BR1). Non-blocking.
2. Should `/run-items` and `/run-epic` show the same section per item?
   Default in this spec: `/run-item` only (D5). Non-blocking.
