# Run item: expected merge risk in the policy confirmation — Spec

**Depends on**: 1949-project-risk-paths, 1048-orchestration-command-refactor

---

## Overview

`/run-item` prints a policy confirmation summary before it changes anything.
The summary shows a maximum merge risk, but says nothing about how risky the
item's change is likely to be. When delegated merge is on and the change is
riskier than the ceiling the merge gate will apply, the run finds out only at
the delegated merge gate, after review and CI are already clean, and a human
has to step in late. Downstream PR #76 (AMP-31) is an example: ordinary
product files defaulted to medium, and the run had `--max-risk low`. Item
#1837 (PR #1856) is another.

This item adds an expected merge risk to the `/run-item` confirmation
summary. The runner predicts the risk of the item's implementation change
from evidence that already exists and compares it with the ceiling the merge
gate will apply to that change. The summary then says one of these: the
expected risk is within the ceiling, it exceeds the ceiling (so the merge
will need a human unless the ceiling is raised), it is unknown and why, or
no comparison applies. The prediction is advisory and read-only, and the
merge gate stays authoritative. The documentation also tells downstream
repositories how to map their own product paths to `low` with the project
path risk map from #1949, so ordinary implementation files no longer default
to `medium`.

Source: issue #1449, its 2026-09-30 comment (retrospective on PR #1856,
item #1837), and the maintainer's scope decision of 2026-12-10 (option A).

---

## Resolved Decisions

These are product constraints for this spec and are not reopened here:

- **D1 — Option A.** Pre-classify the expected risk before the confirmation
  summary, compare it with the implementation merge ceiling, and say so up
  front when it is exceeded. Add a documentation note that points to the
  project path risk map (`guardrails.risk_paths`, #1949).
- **D2 — Advisory only.** The expected risk never blocks the run, never
  changes the effective policy, and never changes whether confirmation is
  required. The delegated merge gate (Gate 5) classifies the real change and
  stays the only authority on merge risk.
- **D3 — No guessing.** When no evidence names the paths the change will
  touch, the expected risk is reported as unknown, with the reason. The item
  type or title alone never produces a risk level.
- **D4 — Same rules as the merge gate.** The prediction classifies paths with
  the same rules the merge gate uses: built-in categories, the project path
  risk map that the merge gate would select (BR9), and high floors that
  cannot be lowered. It does not add, remove or re-rank any risk category.
- **D5 — `/run-item` only.** This iteration changes the `/run-item`
  confirmation summary and its deprecated alias `/run-item-work`. The
  `/run-items` and `/run-epic` summaries stay unchanged (see Open Question 2).
- **D6 — Rejected options.** Treating bounded Fast Track diffs with a clean
  review as `low` by default (option C) is rejected because it weakens the
  delegated merge gate. Closing the issue as already covered by #1949
  (option B) is rejected.

---

## Terms

- **Implementation change**: the change that delivers the item: a feature,
  fix, refactor or hotfix branch and its pull request. Spec-only and
  plan-only pull requests are not implementation changes.
- **Implementation merge ceiling** (short: ceiling): the maximum risk the
  merge gate will apply to the implementation change. It is the invocation's
  `--max-risk` value when one was given. Otherwise it is the effective
  guardrails' implementation-stage maximum merge risk
  (`stages.implementation.max_merge_risk`), or `low` under conservative
  defaults. It can differ from the summary's existing "Max risk" line, which
  without a flag follows the item's current stage (for a Backlog item, the
  spec stage).
- **Delegated merge on**: all of these hold for the run. The effective
  delegated review value is true. The effective may-merge value is true. The
  effective guardrails grant merge for the implementation stage
  (`stages.implementation.may_merge_pr`), after invocation overrides and
  within what the autonomy mode permits (an override never grants merge that
  the mode forbids). Otherwise delegated merge is off for this purpose.
- **Expected risk**: the risk level (`low`, `medium` or `high`) the merge
  gate's path rules give to the evidence paths. It is path risk only.
  Merge-time blockers such as draft state, CI, or review findings are not
  part of it.
- **Evidence paths**: the files the implementation change touches, or is
  planned to touch, according to the selected evidence source (BR2).
- **Contributing path**: an evidence path whose risk ranks above the
  ceiling.
- **Floor path**: a path the merge gate always rates `high` and the project
  path risk map cannot lower (authentication, secrets, credentials,
  permissions, branch-deletion tooling, release tooling, and CI workflows
  that are neither test nor lint workflows, by filename).
- **Mappable path**: any evidence path that is not a floor path. This
  includes uncategorized implementation files and the built-in `medium`
  categories (workflow scripts and test or lint CI workflows).

---

## Use Cases

### Use Case 1: Expected risk exceeds the ceiling

**Actor**: The human operator who invokes `/run-item`.

**Preconditions**:

- Delegated merge is on.
- Evidence names the paths of the item's implementation change (BR2).
- The expected risk ranks above the ceiling.

**Steps**:

1. The operator runs, for example,
   `/run-item 1837 --delegate-review --may-merge --max-risk low`.
2. The runner prints the confirmation summary before any change.

**Postconditions**:

- The summary has an "Expected merge risk" section directly after
  "Effective policy". It shows the expected risk, the evidence source, the
  ceiling and where it comes from, the outcome "Exceeds max risk", and the
  contributing paths.
- The section states plainly that a delegated merge of this change will stop
  for a human at the merge gate, and that this can be avoided by raising the
  ceiling to at least the expected risk. Raising it widens what the runner
  may merge without a human.
- When the ceiling came from the invocation flag, the advice names the flag
  (for example `--max-risk medium`). When it came from the guardrails, the
  advice names that guardrail (`stages.implementation.max_merge_risk` in the
  shared workflow configuration) and also the flag that overrides it for one
  run.
- The effective policy, the copy-paste equivalent and the confirmation rules
  are unchanged.

**Information shown**:

- Expected risk level and evidence source, for example "medium (from open
  pull request #1856 at abc1234)".
- The ceiling and its source, for example "ceiling low (invocation flag)" or
  "ceiling medium (guardrails stages.implementation.max_merge_risk)". When
  the ceiling differs from the summary's "Max risk" line, both values are
  visible and the section says which one the implementation merge uses.
- Up to five contributing paths, each with its category reason, for example
  "uncategorized implementation file: main.py", followed by "and N more"
  when there are more.
- When every contributing path is mappable, a pointer to the project path
  risk map documentation.
- When any contributing path is a floor path, a note that the path risk map
  cannot lower that path, and no map pointer.

**Actions available**:

- Accept the policy as it is and expect a human merge.
- Re-invoke with a higher ceiling, or raise the guardrail.
- Re-invoke without delegated merge.

**Considerations**:

- With all autonomy flags explicit, the run proceeds right after printing the
  summary, as today (D2). The warning is still printed before any change.
- With an inferred flag or a pending checkpoint, the run already waits for
  human acceptance; the warning is part of what the human accepts.

### Use Case 2: Expected risk is within the ceiling

**Actor**: The human operator who invokes `/run-item`.

**Preconditions**: Delegated merge is on, evidence names the paths, and the
expected risk is at or below the ceiling.

**Steps**: Same as Use Case 1.

**Postconditions**: The "Expected merge risk" section shows the expected
risk, its evidence source, the ceiling and its source, and the outcome
"Within max risk". It adds a reminder that the merge gate classifies the
actual change and that the change can still grow. No other wording changes.

### Use Case 3: Expected risk is unknown

**Actor**: The human operator who invokes `/run-item`.

**Preconditions**: Delegated merge is on, and no usable evidence names the
paths of the implementation change (BR3, BR5, BR6 (empty change)). A
typical case is a fresh Backlog or Fast Track item with no plan, branch or
pull request.

**Steps**: Same as Use Case 1.

**Postconditions**:

- The section shows "Expected risk: unknown" with the outcome "Unknown", one
  reason (for example "no implementation plan, branch or pull request yet"),
  and the ceiling with its source.
- The section says that the merge gate will classify the actual change.
- Only when the reason is that no evidence exists yet (no implementation
  plan, branch or pull request) or the plan names no files (matrix row 8),
  and the ceiling is `low`, the section adds a hint: uncategorized files
  default to `medium`, so a delegated merge may stop for a human unless the
  repository maps those paths in its project path risk map or the ceiling is
  raised. The hint points to the documentation note (AC9). Other Unknown
  reasons (for example a timed-out lookup, unreadable or conflicting
  evidence, an unresolved hub product, an invalid map, or an empty change)
  never show the hint.

**Considerations**:

- No level is guessed from the item type, title or description (D3).

### Use Case 4: No comparison applies

**Actor**: The human operator who invokes `/run-item`.

**Preconditions**: Delegated merge is off, or the item's implementation
change is already merged and no follow-up branch exists (BR6).

**Steps**: Same as Use Case 1.

**Postconditions**: The section shows the outcome "Not compared" with its
reason: "a human merges in this run" or "implementation change already
merged; no implementation merge remains". When delegated merge is off, the
expected risk (or unknown, with the reason) is still shown. No exceeds
warning and no ceiling advice is printed.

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
classifications treat those paths as `low`. Floor paths stay `high`.

---

## Business Rules

- **BR1 — Advisory only.** The expected risk and its outcome never stop the
  run, never change the effective policy, the copy-paste equivalent, the
  confirmation requirement, the confirmation reason, or the invocation-scoped
  policy binding. Confirming the summary does not waive a later merge-gate
  risk stop.
- **BR2 — Evidence sources and precedence.** The runner uses the first
  source that applies, in this order:
  1. **Open pull request**: the single open pull request of the item's
     implementation change, at its current head. Its changed files are the
     evidence.
  2. **Implementation branch**: the single candidate branch, when no
     implementation pull request is open. A candidate branch is an
     implementation branch for the item with commits ahead of its base. When
     an implementation pull request for the item is already merged, only
     follow-up branches are candidates: implementation branches other than
     that pull request's head branch, with commits ahead of its merge point.
     The candidate's changes against its base are the evidence.
  3. **Implementation plan**: the item's implementation plan, merged or in an
     open plan pull request (latest revision), when no implementation pull
     request is open or merged, no candidate branch exists, and the plan
     names the files the change will touch. The named files are the evidence, and the source is labeled as a
     prediction.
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
- **BR5 — Unreadable, conflicting or out-of-time evidence.** The outcome is
  Unknown, with the matching reason, when:
  - the evidence lookup does not finish within its share of the prelude
    deadline ("evidence lookup timed out");
  - pull request evidence is unavailable, for example a failed or
    rate-limited lookup, or the branch or plan cannot be read;
  - in `workflow_hub` mode, the implementation evidence or the path risk map
    would come from a product repository, and the prelude has not selected
    one ("product repository not resolved"). In this iteration the prelude
    never selects a product, so this always applies in hub mode (BR9);
  - the project path risk map that applies is invalid; the reason also says
    that the merge gate will stop on the same error until the map is
    repaired;
  - more than one open implementation pull request exists for the item;
  - no implementation pull request is open and more than one candidate
    branch exists for the item (BR2 item 2).
  None of these fail the prelude.
- **BR6 — Edge states of an actual change.**
  - When no implementation pull request is open, one is already merged, and
    no follow-up branch exists (BR2 item 2), the outcome is "Not compared"
    with the reason "implementation change already merged; no implementation
    merge remains". The merged pull request's own head branch is not a new
    change. When a follow-up branch exists, it is branch evidence instead.
  - When the selected pull request or branch has no changed files, the
    outcome is Unknown with the reason "implementation change has no changed
    files yet". The runner does not fall back to the plan, because the actual
    change is the better evidence and will grow. The section notes that the
    merge gate rates a change with no changed-file evidence as `high`.
- **BR7 — Comparison.** With delegated merge on and an expected risk, the
  outcome is "Exceeds max risk" when the expected risk ranks above the
  ceiling, and "Within max risk" otherwise (`low` < `medium` < `high`). With
  delegated merge off, the outcome is "Not compared". The ceiling is always
  the implementation merge ceiling, never the current stage's value.
- **BR8 — Read-only and bounded.** Pre-classification reads only. It
  creates no branches, comments, labels, tracker updates, pull request edits
  or check runs, does not run reviewers, and does not wait for CI. Branch
  evidence comes from read-only queries to the hosting service and from refs
  already present locally. The runner never fetches, so local refs are not
  updated. Evidence gathering uses a bounded share of the prelude deadline,
  and this section never makes the prelude fail or exceed its deadline. The
  summary's existing read-only guarantee stays true.
- **BR9 — Repository mode.** In `single_repo` and `product_repo` modes, the
  current repository supplies the pull request and branch evidence and its
  shared configuration supplies the path risk map. In `workflow_hub` mode,
  the prelude does not select a product repository today: product selection
  is deferred until after the prelude, and `/run-item` has no product
  option. So in this iteration every hub-mode run with delegated merge on
  reports Unknown with the reason "product repository not resolved",
  including when a hub-owned plan names files. Once the prelude can select a
  product (Open Question 3), these ownership rules apply: the selected
  product repository supplies the pull request and branch evidence, the hub
  supplies the plan, and the map is the selected product's map. A product
  without its own map uses the built-in categories and never inherits the
  hub map or a sibling's map, as at the merge gate.
- **BR10 — Single snapshot.** The prediction reflects the evidence at the
  moment the summary is printed: the pull request's current head, the
  branch tip the hosting service reports (or the local ref for a branch that
  exists only locally), and the plan's latest revision. It is not refreshed
  during the run, and later changes do not update an already printed
  summary.

---

## UX Rules

- The "Expected merge risk" section appears in every `/run-item`
  confirmation summary, directly after "Effective policy" and before "Human
  checkpoints".
- The section's first line always shows the expected risk (or "unknown"),
  the evidence source, the ceiling with its source, and the outcome display
  label.
- "Exceeds max risk" wording names both levels and both choices (human merge,
  or a higher ceiling) in plain language, naming the flag or guardrail that
  sets the ceiling.
- At most five contributing paths are listed, highest risk first, then
  "and N more".
- The project path risk map pointer appears only when it can help: for
  "Exceeds max risk" when every contributing path is mappable (matrix row
  9), and as part of the low-ceiling hint for "Unknown" in matrix row 8
  only. It never appears for any other Unknown reason, and never when any
  contributing path is a floor path, because mapping the other paths would
  not bring the change within the ceiling.
- When delegated merge is on, no `--max-risk` flag was given, and the
  ceiling differs from the summary's "Max risk" line, the section says that
  the copy-paste equivalent pins `--max-risk <Max risk line value>`, which
  would become the ceiling if that command were re-run, and names the
  `--max-risk` value that keeps the current implementation ceiling. The
  copy-paste command itself is unchanged (BR1).
- The same section content is available in the prelude's machine-readable
  output, so every runner surface can show it without recomputing it.

---

## Statuses / Enum Values

Outcome display labels (machine values are chosen in the implementation
plan):

| Display label | Meaning |
| ------------- | ------- |
| Within max risk | Delegated merge on; expected risk at or below the ceiling |
| Exceeds max risk | Delegated merge on; expected risk ranks above the ceiling |
| Unknown | No usable evidence, or evidence unreadable, conflicting, empty or out of time |
| Not compared | Delegated merge off, or the implementation change is already merged |

Evidence source display labels: "open pull request #N at `<short head>`",
"implementation branch `<name>` at `<short tip>`", "implementation plan
(prediction)", and "none".

### Decision matrix

Rows are evaluated in order; the first matching row decides.

| # | Condition | Outcome | Summary adds |
| - | --------- | ------- | ------------ |
| 1 | Delegated merge off | Not compared | Expected risk (from rows 2–8's evidence rules) or unknown reason; "a human merges in this run" |
| 2 | Evidence lookup exceeded its share of the deadline | Unknown | "evidence lookup timed out"; merge gate classifies the actual change |
| 3 | Evidence unreadable, `workflow_hub` mode (product repository not resolved; always in this iteration, BR9), or applicable path risk map invalid | Unknown | Matching reason (BR5); no low-ceiling hint |
| 4 | More than one open implementation pull request | Unknown | "more than one open implementation pull request" |
| 5 | No open implementation pull request; one is merged; no follow-up branch | Not compared | "implementation change already merged; no implementation merge remains" |
| 6 | No open implementation pull request; more than one candidate branch (BR2 item 2) | Unknown | "more than one implementation branch" |
| 7 | Selected pull request or branch has no changed files | Unknown | "implementation change has no changed files yet"; gate rates empty evidence `high` |
| 8 | No open or merged implementation pull request, no candidate branch, and no plan or the plan names no files | Unknown | Reason; `low` ceiling adds the low-ceiling hint with the path risk map pointer (the only row that does) |
| 9 | Expected risk ranks above the ceiling | Exceeds max risk | Contributing paths; human-merge or raise-ceiling choice naming the flag or guardrail; map pointer only when every contributing path is mappable; floor note otherwise |
| 10 | Expected risk at or below the ceiling | Within max risk | Reminder that the merge gate classifies the actual change |

Row 1 is first, so a run without delegated merge never gets an exceeds
warning. In row 1 the expected risk shown follows rows 2–8: their unknown
reason, row 5's merged note, or the classified level when none of them
applies; no comparison is made. Rows 9 and 10 apply only when rows 2–8 do not, so they always have a
single selected evidence source with at least one path.

---

## Operational Visibility

- **Output**: the summary section is the only visible output. Nothing is
  posted to the pull request or tracker (BR8).
- **Audit trail**: none added. The printed summary in the run transcript is
  the record that the operator was told before any change.

---

## Template-Fit Check and Consumer Sync Impact

The `/run-item` surfaces, the bounded prelude and the guardrails
documentation are synced to consumer repositories. Consumers gain the new
summary section and the documentation note. No consumer configuration is
required. A consumer without a project path risk map sees the built-in
categories, as today. In `workflow_hub` mode, the prelude does not select a
product repository yet, so the section reports Unknown with the reason
"product repository not resolved" whenever delegated merge is on (BR9); hub
consumers gain no prediction until prelude-level product routing exists
(Open Question 3), and need no new selector or configuration. No merge
decision changes for any consumer.

---

## Acceptance Criteria

- [ ] **AC1** — With delegated merge on, `--max-risk low`, and an open
  implementation pull request that changes an uncategorized implementation
  file, the `/run-item` summary shows the "Expected merge risk" section after
  "Effective policy" with "medium", the pull request source, "ceiling low
  (invocation flag)", "Exceeds max risk", the file with its category reason,
  the human-merge or raise-ceiling choice naming `--max-risk`, and the path
  risk map pointer (matrix row 9).
- [ ] **AC2** — With delegated merge on, `--max-risk medium`, and the same
  pull request, the outcome is "Within max risk" with the merge-gate reminder
  and no exceeds wording (row 10).
- [ ] **AC3** — For an item with no implementation plan, branch or pull
  request, the outcome is "Unknown" with the reason "no implementation plan,
  branch or pull request yet". With a `low` ceiling the hint "uncategorized
  files default to `medium`" and the path risk map pointer are shown; with a
  `medium` ceiling they are not. No level is shown for a Fast Track or Bug
  item without evidence (row 8, D3).
- [ ] **AC4** — For an item whose implementation plan names files and which
  has no implementation branch or pull request, the source is labeled
  "implementation plan (prediction)" and the level follows those files. When
  an open implementation pull request also exists, the pull request wins
  (BR2).
- [ ] **AC5** — Each of these gives its own reason, and the prelude still
  completes: a plan that names no files (Unknown, row 8); unavailable pull
  request evidence (Unknown, row 3); an invalid applicable path risk map
  (Unknown, row 3, noting the merge gate will stop on it); two open
  implementation pull requests (Unknown, row 4); no pull request and two
  candidate branches (Unknown, row 6); an open pull request or branch with no
  changed files (Unknown, row 7, no plan fallback even when a plan names
  files); and no open implementation pull request with a merged one and no
  follow-up branch (Not compared, row 5, even when the merged pull request's
  own head branch still exists).
- [ ] **AC6** — With delegated merge off, the outcome is "Not compared" and
  no exceeds or raise-ceiling wording appears, even when the expected risk is
  `high` (row 1). This holds when `--may-merge` is given but delegated review
  is off, when the implementation stage does not grant merge, and when the
  autonomy mode forbids merge despite the flag.
- [ ] **AC7** — When the only contributing path is a floor path (for example
  a path under `auth/`), the summary notes that the path risk map cannot
  lower it and shows no map pointer. When the contributing paths are a floor
  path and an uncategorized file together, the summary also shows the floor
  note and no map pointer. When the only contributing path is a workflow
  script or a test or lint CI workflow, the map pointer is shown.
- [ ] **AC8** — For the same item and evidence, the effective policy,
  copy-paste equivalent, confirmation requirement, confirmation reason and
  invocation binding are identical with and without this feature, in every
  outcome (BR1). With all flags explicit and "Exceeds max risk", the run
  continues exactly as before.
- [ ] **AC9** — `docs/workflow/development-workflow/guardrails.md` (Project
  Path Risk Maps section) has a note for downstream repositories on mapping
  product paths to `low`, with an example and the cautions that floor paths
  cannot be lowered and that a `low` mapping widens delegated merge
  authority. `docs/workflow/development-workflow/guardrails-enforcement.md`
  (Gate 5) and the `/run-item` surfaces point to that note.
- [ ] **AC10** — Running the prelude makes no tracker, branch, pull request,
  label, comment or check-run change in any outcome, and does not fetch or
  update local refs (BR8).
- [ ] **AC11** — The Claude, Cursor and Codex `/run-item` command or skill
  surfaces, the item orchestrator surfaces, Protocol 91 and the bounded
  prelude documentation describe the section and its advisory nature. DSH
  uses the shared Codex skills. `/run-item-work` behaves identically.
- [ ] **AC12** — The `/run-items` and `/run-epic` summaries are unchanged.
- [ ] **AC13** — For a Backlog item run without `--max-risk`, where the
  guardrails set the spec stage's maximum merge risk to `low` and the
  implementation stage's to `medium`, delegated merge is on, and the evidence
  is `medium`, the outcome is "Within max risk". The section shows "ceiling
  medium (guardrails stages.implementation.max_merge_risk)" and states that
  this differs from the summary's "Max risk" line (`low`). With the
  implementation stage set to `low` instead, the outcome is "Exceeds max
  risk" and the advice names `stages.implementation.max_merge_risk` as well
  as the flag. In the first case, the section also says that the copy-paste
  equivalent pins `--max-risk low` (the "Max risk" line value), which would
  become the ceiling if re-run, and that `--max-risk medium` keeps the
  current implementation ceiling; the copy-paste command itself is identical
  to the one printed without this feature (BR1).
- [ ] **AC14** — When the evidence lookup does not finish within its share
  of the prelude deadline, the outcome is "Unknown" with the reason
  "evidence lookup timed out", and the prelude completes successfully within
  its deadline (row 2).
- [ ] **AC15** — In `workflow_hub` mode with delegated merge on, the outcome
  is "Unknown" with the reason "product repository not resolved", even when
  a product has an open implementation pull request or the hub-owned plan
  names files, and no low-ceiling hint is shown (BR9, row 3). With delegated
  merge off, the outcome is "Not compared" (row 1).
- [ ] **AC16** — With a `low` ceiling, the low-ceiling hint and path risk
  map pointer are absent for every Unknown outcome outside row 8, for
  example when the evidence lookup timed out (row 2) or the change has no
  changed files (row 7).
- [ ] **AC17** — When an implementation pull request is merged and a
  different implementation branch has commits ahead of its merge point, with
  no open implementation pull request, that branch is the evidence source
  and the outcome is not "Not compared" (BR2 item 2, BR6).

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
| 1 | Low ceiling plus uncategorized product files | AC1, AC3, AC9 (surfaced up front; fixable by path map) |
| 2 | Fast Track clean diffs as `low` | Out of Scope (option C) |
| 3 | Document the `medium` requirement | AC1, AC3, AC13 (summary advice), AC9 |
| 4 | Expand classifier categories | AC9 (project path risk map from #1949) |
| 5 | Pre-classify and warn at confirmation | AC1–AC8, AC10–AC17 |
| 6 | Docs note on `risk_paths` | AC9 |

**Deferral note (objective 2)**: treating bounded Fast Track diffs with a
clean review as `low` by default is deferred indefinitely, because it would
weaken the delegated merge gate. The maintainer rejected it in the
2026-12-10 scope decision; no further human confirmation is requested.

---

## Out of Scope (MVP)

- Treating Fast Track or clean-review diffs as `low` by default (option C).
- Any change to risk levels, categories, floors, the delegated merge gate's
  decision, or how the summary's existing "Max risk" line is resolved.
- Stopping or pausing the run because of the expected risk (see Open
  Question 1).
- Changing the copy-paste equivalent command; the section only explains how
  it relates to the implementation ceiling.
- Selecting a product repository in the prelude in `workflow_hub` mode (see
  Open Question 3).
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
3. Should the prelude select the product repository in `workflow_hub` mode
   (for example through a product option on `/run-item` or earlier routing),
   so the BR9 ownership rules can produce a prediction there? Default in
   this spec: no prelude-level product routing; hub mode reports "product
   repository not resolved". Non-blocking; a candidate follow-up item.
