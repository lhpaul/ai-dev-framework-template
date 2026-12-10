# Preflight stop names the tracker Status batch dispatch already set — Implementation Plan

**Spec**: none (Refactor item). The brief is issue
[#1809](https://github.com/lhpaul/ai-dev-framework-template/issues/1809); its
acceptance criteria AC-1 to AC-4 replace spec acceptance criteria.
**Smoke test runbook**: [1809-preflight-stop-tracker-status.smoke-test.md](../../../testing/workflow/1809-preflight-stop-tracker-status.smoke-test.md)

---

## Summary

**Approach**: Protocol 90 Step 2.5 sets each batch item's in-flight tracker
Status before Protocol 91's reviewer preflight runs for that item (V5, V7). A
preflight stop then leaves that Status in place with nothing in the stop
message saying so. This plan adds one conditional stop-message element, scoped
to the three reviewer preflight stops under `BATCH_CONTEXT=true` (D1). Protocol
91 defines its content (D3). `guardrails-enforcement.md` § 5 records it as a
fourth element next to the unchanged three (D4). Protocol 90 passes the Step
2.5 result to the runner in the handoff (D2) and its "Known limitation"
paragraph points at the new requirement (D5). The two item-orchestrator agent
mirrors gain one sentence (D6), and the existing preflight surface test gains
checks for every changed surface (D7).

**Estimated complexity**: S

**Rationale**: documentation-only workflow change to the prose files in the
D1 table, one existing doc-surface test extended with substring checks, and
one changelog fragment (D8). No script behavior changes.

**Dependencies**: None. #1743 (batch-level preflight before Step 2.5) is open
with no branch or PR (V14); the brief states this disclosure stays necessary
after #1743 ships, so there is no ordering dependency.

**Template-Fit Check (Protocol 02 Step 0)**: passed. `template.is_template` is
`true` (V2). The change is to the template's own workflow protocols and is
stack-agnostic.

**Repository mode**: `single_repo` — `.ai-dev-workflow.yaml` has no top-level
`mode:` key (V3); this repository owns the plan.

**Out-of-bounds files**: none of `REVIEW.md`, Protocol 01, Protocol 02,
`design-assets.md`, `sync-manifest.yaml`, `template/design-scaffold/` or
`design/` is changed or needs to change (D1 file table is the complete list).

---

## Plan decisions

Each decision is stated here once; every other section refers to it by label.

- **D1 — Scope and files.** The new element is required only when **both**
  hold: (a) the Work Item Runner's handoff carries `BATCH_CONTEXT=true`, and
  (b) the stop is one of `reviewer_preflight_blocked`,
  `reviewer_preflight_prerequisite_failed`, or
  `reviewer_preflight_tooling_failed` (Protocol 91 § "Reviewer preflight
  before child dispatch"). Every other stop condition, and every direct
  (non-batch) invocation, is unchanged. Extending the element to other
  pre-mutation stops in a batch (for example a nested-artifact
  `blocked_duplicate`) is out of scope; the brief names the preflight rows
  only.

  The refactor changes exactly these files (enumeration from V8, V9, V10,
  V11):

  | Path | Change | Decision |
  | --- | --- | --- |
  | `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` | The three preflight stop rows reference the new paragraph; new "Batch-dispatch tracker disclosure" paragraph in the same section | D3 |
  | `docs/workflow/development-workflow/guardrails-enforcement.md` | § 5 gains a "Conditional fourth element" subsection and its run-summary rule | D4 |
  | `docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md` | Step 2.5 "Known limitation" rewritten; Step 3 per-item handoff gains `STEP_2_5_TRACKER_TRANSITION` | D2, D5 |
  | `.claude/agents/item-orchestrator.md` | One sentence in the preflight paragraph | D6 |
  | `.cursor/agents/item-orchestrator.md` | Same sentence | D6 |
  | `scripts/development-workflow/tests/test-reviewer-preflight-surfaces.sh` | New `# covers:` lines and surface checks | D7 |
  | `changelog.d/1809.changed.preflight-stop-tracker-disclosure.md` | New fragment | D8 |

  Searched and deliberately unchanged (V10, V11, V12): `.codex/skills/`,
  `.agents/skills/`, `README.md`, `architecture-decision-escalation.md`,
  `integrations/coderabbit.md`, `integrations/codex-github.md`,
  `integrations/pr-review-platform.md`, and
  `scripts/development-workflow/tests/test-worktree-recipe.sh`. None of them
  restates the Stop-Message Contract's elements or the preflight stop content;
  their outcome after the change is recorded in the Rule 5 table under
  "Factual claim evidence".

- **D2 — Handoff field.** The runner cannot otherwise tell "Step 2.5 advanced
  this item" from "Step 2.5 found it already in flight", because Step 2.5
  leaves resume items unchanged (V7) and the per-item handoff does not carry
  the Step 2.5 result (V6). Protocol 90 Step 3's per-item handoff list gains:
  `STEP_2_5_TRACKER_TRANSITION=<value>`, taken from the item's own Step 2.5
  log line (Step 2.5 item 3):

  | Step 2.5 log line for the item | Value |
  | --- | --- |
  | Status changed from `<prior>` to `<resulting>` | `advanced <prior> -> <resulting>` |
  | Item added to the board by Step 2.5 item 1 and set to `<resulting>` | `advanced not-on-board -> <resulting>` |
  | "no change (already in-flight)" at `<status>` | `unchanged <status>` |
  | Tracker warning (Step 2.5 item 4), or no line for the item | `not-recorded` |

  When one log line matches two rows (an item added to the board whose line
  also prints a Status change), the "added to the board" row wins, because
  the item had no board Status before Step 2.5. Every redispatch of the item
  in the same run carries the same value,
  because Step 2.5 does not run again. The field is prose handoff metadata;
  no script parses it.

- **D3 — Element content (Protocol 91, canonical).** Protocol 91 gains a
  "Batch-dispatch tracker disclosure" paragraph inside § "Reviewer preflight
  before child dispatch", after the paragraph that begins "A `Blocked` or
  `Prerequisite not met` preflight is a stop" and before "This gate changes no
  reviewer gate's own behaviour". Each of the three stop rows in the outcome
  table appends one clause pointing to it. The paragraph selects the element's
  form from `STEP_2_5_TRACKER_TRANSITION`:

  | Handoff value | The stop message states | Corrective action named |
  | --- | --- | --- |
  | `advanced <prior> -> <resulting>` | Step 2.5 moved the item from `<prior>` to `<resulting>` before this stop, and the Status it holds now | Chosen by the live read (see the bullets below): when it still equals `<resulting>`, either reset the Status to `<prior>` on the board (for `not-on-board`: remove the item from the board), or leave it at `<resulting>` when the item will be re-run after the unblock action |
  | `unchanged <status>` | Step 2.5 left the Status at `<status>`, which predates this run, and the Status it holds now | None for the tracker |
  | `not-recorded`, field absent, or any other value | The handoff carried no usable Step 2.5 record, and the Status it holds now (or that it could not be re-read) | Check the Portfolio Orchestrator's Step 2.5 log line for this item. If it shows an advance, its two Statuses act as `<prior>` and `<resulting>` and the first row's live-read cases apply; if it shows "no change", no tracker action; if there is no result line, or only a tracker warning, the Step 2.5 effect is unknown: the human checks the board's Status history for this item and resets only if that history shows Step 2.5 moved it |

  Rules the paragraph also states:

  - "The Status it holds now" is read with the read-only
    `get_tracker_status_for_issue` from `workflow-lib.sh` (V13). A failed read
    never delays or replaces the stop. In the first row the live read decides
    the corrective action, so a reset never overwrites later tracker progress:
    - **Live Status equals `<resulting>`**: the reset-or-leave action in the
      table.
    - **Live Status differs from `<resulting>`**: no reset is recommended. The
      message names `<prior>`, `<resulting>` and the live Status, says the
      Status changed after Step 2.5, and asks the human to decide whether the
      newer Status is right.
    - **Read prints nothing or a `TRACKER_ACTION_REQUIRED=` line**: the message
      says the Status could not be re-read, names `<resulting>` as last
      recorded, and recommends a reset only after the human confirms the board
      still shows `<resulting>`.

    In the second row the live read never changes the action: the message
    states the live Status, or that the read failed, and names no tracker
    action, because Step 2.5 changed nothing.

    In the third row no Status is recorded, so the message names none: it
    states the live Status, or that the read failed, and points the human to
    the Step 2.5 log line. When that line shows an advance, its two Statuses
    drive the same three cases; when the line is missing, the human works
    from the board's Status history, as the table says.
  - The runner performs neither corrective action. This stop forbids tracker
    mutation for the item (Protocol 91, paragraph after the outcome table),
    and the tracker helper never moves Status backward (V7, V13).
  - "Leave it" is safe because re-dispatching the same stage at its in-flight
    Status changes nothing (V7).
  - Without `BATCH_CONTEXT=true` the element is omitted: on the single-item
    path the preflight runs before the runner's own tracker update (V5), so no
    earlier step advanced the Status (AC-3).
  - The element follows element 3 in the stop message. The `blocked` row's
    existing "print this before this item's own output" rule covers it too.

  The brief's phrase "leave for the runner's own stop-and-report handling" is
  read as "leave the Status in place for a re-run": the stop message is
  itself the runner's stop-and-report, so a separate handler does not exist.

- **D4 — § 5 wording.** `guardrails-enforcement.md` § 5 keeps "Every stop must
  include all three of the following" and the three numbered elements word
  for word (AC-2). A new subsection "Conditional fourth element —
  batch-dispatch tracker disclosure", placed after the paragraph that ends
  "…its named cause, the affected item, and the unblocking action." and
  before "### `architecture_decision` escalation content", states: the D1
  scope; that the element names the Status Step 2.5 set, the Status the item
  holds now, and the corrective action; that Protocol 91's paragraph (D3)
  defines its content; that it is omitted otherwise; and that when it applies
  the run summary's Stops / Blocked entry carries it too. It is written as a
  bold-labelled paragraph, not a list item numbered `4.`, so the existing
  ordered list is untouched. It adds no row to the § 4 stop-condition table,
  so the named-stop check in `test-worktree-recipe.sh` (V11) reads the same
  set.

- **D5 — Protocol 90 "Known limitation" (AC-4).** The paragraph keeps its
  heading, its statement that Step 2.5 runs before each item's preflight, and
  its #1561 / #1743 scope note. It changes in three ways: it names all three
  preflight stops (`blocked`, `prerequisite-failed`, tooling failure — today
  it names two, V5); it replaces "needs the runner's own stop-and-report
  handling to surface the resulting stale state" with a pointer to Protocol
  91's "Batch-dispatch tracker disclosure" and `guardrails-enforcement.md`
  § 5's conditional fourth element; and it names `STEP_2_5_TRACKER_TRANSITION`
  as the handoff value those rules read.

- **D6 — Agent mirrors.** In both `item-orchestrator.md` files, insert after
  the sentence ending "not as a `passed` proceed." and before "See Protocol
  91's \"Reviewer preflight before child dispatch\"": "When the handoff carries
  `BATCH_CONTEXT=true`, each of these stop messages also names the tracker
  Status Protocol 90 Step 2.5 already set, the Status the item holds now, and
  the corrective action (Protocol 91's \"Batch-dispatch tracker
  disclosure\")." The two files carry the same sentence.

- **D7 — Test extension.** `test-reviewer-preflight-surfaces.sh` gains
  `# covers:` lines for `guardrails-enforcement.md` and
  `protocols/90-batch-orchestrate-work-protocol.md`, so the suite is selected
  when either changes (V15), and the checks listed under "Testing Strategy".
  The suite already reads Protocol 91's section, `guardrails-enforcement.md`,
  and both agent mirrors (V16); the new checks use the same substring style.
  No new test file and no new parser.

- **D8 — Changelog fragment.** `changelog.d/1809.changed.preflight-stop-tracker-disclosure.md`
  with this exact body:

  ```markdown
  - **Preflight stops in a batch now name the tracker Status batch dispatch already set** (#1809): when `/run-items` dispatches an item and its reviewer preflight stops it (`blocked`, `prerequisite-failed`, or a tooling failure), the stop message now also says which tracker Status Protocol 90 Step 2.5 set before the stop, the Status the item holds now, and whether to reset it or leave it for a re-run. Protocol 90 passes the Step 2.5 result to the runner as `STEP_2_5_TRACKER_TRANSITION`. Direct `/run-item` stops are unchanged.
  ```

---

## Verification Log

All commands run in the plan worktree at revision `62c9316a` (V1), on
2026-12-10.

| ID | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Repo revision | `git rev-parse --short HEAD` | `62c9316a` (equals `origin/develop`) |
| V2 | Template flag | `grep -n "is_template" .ai-dev-workflow.yaml` | line 299 `is_template: true` |
| V3 | Repository mode | `grep -n "^mode:" .ai-dev-workflow.yaml` | no match; the only `mode:` is `guardrails.mode` (line 338, indented) |
| V4 | Protocol 91 preflight rows | `sed -n 891,894p docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` | lines 891 (`blocked`), 892 (`prerequisite-failed`), 894 (tooling failure); each says "Emit a stop message per `guardrails-enforcement.md` § Stop-Message Contract" and none mentions batch tracker state |
| V5 | Ordering and current limitation text | `sed -n 686p` of Protocol 91; `sed -n 726p` of Protocol 90 | Protocol 91 line 686: on the single-item path the preflight runs before the runner's own tracker update. Protocol 90 line 726: Step 2.5 runs before each item's preflight; names `blocked` or `prerequisite-failed` only; says the stale state "needs the runner's own stop-and-report handling to surface" |
| V6 | Handoff carries no Step 2.5 result | `sed -n 1099,1124p docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md \| grep -c "2.5"` | `0`; the per-item handoff list names identifier, brief, next action, priority, parallelization, isolation, `BATCH_CONTEXT=true`, `BASE_BRANCH`, commit and changelog rules only |
| V7 | Step 2.5 behavior and idempotency | `sed -n 750,770p` of Protocol 90; `sed -n 84,86p docs/workflow/development-workflow/tracker-status-mapping.md` | Protocol 90: resume items are not reset; "The helper never moves Status backward"; log lines show `status X → Y` or `→ no change (already in-flight)`. Mapping: a `dispatch` call at the in-flight Status "changes nothing, so it is safe to repeat" |
| V8 | Stop-Message Contract restatements | `grep -rn -i "stop-message contract\|Stop-Message Contract\|all three of the following\|three baseline stop elements\|three stop elements\|three required elements" --include=*.md --include=*.yaml --include=*.sh --include=*.py . \| grep -v "^./docs/specs/developments\|^./node_modules\|^./CHANGELOG.md\|^./changelog.d"` | `guardrails-enforcement.md` lines 17, 469, 471, 491; `architecture-decision-escalation.md` 8; `README.md` 697; Protocol 91 lines 891, 892, 894; `test-reviewer-preflight-surfaces.sh` 88. Only `guardrails-enforcement.md` lists the three elements |
| V9 | Preflight stop routing mirrors | `grep -rln "reviewer-preflight.sh" .claude .cursor .codex .agents docs/workflow AGENTS.md` | `.claude/agents/item-orchestrator.md`, `.cursor/agents/item-orchestrator.md`, `guardrails-enforcement.md`, `README.md`, `integrations/pr-review-platform.md`, `integrations/coderabbit.md`, `integrations/codex-github.md`, Protocol 91 |
| V10 | Which mirrors restate stop content | `grep -rn -i "stop message\|stop-message\|human action required to unblock\|exact stop condition\|reviewer_preflight\|reviewer preflight" .claude .cursor .codex .agents AGENTS.md docs/workflow/development-workflow/README.md docs/workflow/development-workflow/integrations` | only the two `item-orchestrator.md` files restate preflight stop routing (lines 73 and 80 area); `README.md` 582 and the three integration docs describe the preflight's purpose, not its stop message; no `.codex/skills/` or `.agents/skills/` hit |
| V11 | Rule 5 consumers of § 5 | `grep -rn -E "Stop-Message Contract\|stop-message contract\|guardrails-enforcement\.md\)? ?(§ ?5\|section 5)\|§ ?5 Stop" docs/workflow .claude .cursor .codex .agents AGENTS.md REVIEW.md scripts` | `guardrails-enforcement.md` 17; `architecture-decision-escalation.md` 8, 205; `README.md` 697; Protocol 91 891, 892, 894; `test-reviewer-preflight-surfaces.sh` 88; `test-worktree-recipe.sh` 305 |
| V12 | Emitters of `STOP: guardrail` and of the three preflight stop strings | `grep -rl "STOP: guardrail" docs/workflow scripts .claude .cursor .codex .agents AGENTS.md \| grep -v "/tests/"`; `grep -rln "reviewer_preflight_blocked\|reviewer_preflight_prerequisite_failed\|reviewer_preflight_tooling_failed" docs/workflow scripts .claude .cursor .codex .agents .github AGENTS.md \| grep -v docs/specs/developments` | `STOP: guardrail` emitters: `guardrails-enforcement.md`, Protocols 01, 02, 03, 91, 93, `run-bounded-prelude.sh`. The three preflight stop strings appear only in `guardrails-enforcement.md`, Protocol 91 and `test-reviewer-preflight-surfaces.sh`; `reviewer_preflight.py` does not emit them |
| V13 | Read-only status reader and backward guard | `grep -n "^get_tracker_status_for_issue() {\|never rolls status backward" scripts/development-workflow/workflow-lib.sh` | `get_tracker_status_for_issue` at line 3282 (reads only; prints `TRACKER_ACTION_REQUIRED=read_status` for Linear, empty when no project or item); line 3441 "never rolls status backward unless the caller passes allow-backward" |
| V14 | #1743 and open PRs (bounded) | `gh issue view 1743 --json state`; `gh pr list --state open --json number,headRefName,baseRefName`; `gh pr view 2296 --json files` | #1743 `OPEN`, no project status, no PR. One open PR (#2296, `spec/2209-design-references-spec-plan` into `develop`) touching only `docs/specs/developments/20261210090529_2209-design-references-spec-plan/1_2209-design-references-spec-plan_specs.md` |
| V15 | Suite selection by `# covers:` | `sed -n 11,30p scripts/development-workflow/select-test-suites.sh`; `grep -n COVERS_HEADER_LINES scripts/development-workflow/select-test-suites.sh` | suites declare covered paths with `# covers:` lines within the first 60 lines |
| V16 | Current suite state | `bash scripts/development-workflow/tests/test-reviewer-preflight-surfaces.sh \| tail -2` | `Passed: 43`, `Failed: 0`; the suite reads Protocol 91's section from "### Reviewer preflight before child dispatch" to "### Existing-branch reuse validation", `guardrails-enforcement.md`, and both agent mirrors, and honors `SURFACE_ROOT` |
| V17 | Design assets | issue #1809 body has no `## Design assets` heading; the new dev folder has no `assets/` | none; the runbook has no fidelity step |

---

## Factual claim evidence

**Rule 5 — consumers of the changed unit** (the § 5 Stop-Message Contract;
search V11 and V12 at `62c9316a`, covering protocols, agent and skill trees,
scripts and `AGENTS.md`/`REVIEW.md`):

| Consumer site | Path through the chain | Outcome after the change |
| --- | --- | --- |
| Protocol 91 `blocked` row (line 891) | Preflight exit `1` → this row → stop message per § 5 | Elements 1 to 3 unchanged; with `BATCH_CONTEXT=true`, element 4 in the D3 form selected by `STEP_2_5_TRACKER_TRANSITION` |
| Protocol 91 `prerequisite-failed` row (892) | Preflight exit `2` → this row → § 5 | Same as the `blocked` row |
| Protocol 91 tooling-failure row (894) | Preflight exit `3` → this row → § 5 | Same as the `blocked` row |
| Protocol 91 `passed`, `passed-unverified`, `no-review-remaining` rows | Exit `0` → dispatch proceeds; no stop | Unchanged; no stop message, no element 4 |
| `architecture-decision-escalation.md` (8, 205) | `architecture_decision` stop → § 5 element 3 shaping | Unchanged; D1 excludes this stop from element 4 |
| `STOP: guardrail` emitters in Protocols 01, 02, 03, 93, Protocol 91's non-preflight stops, and `run-bounded-prelude.sh` (V12) | Their own stop conditions → § 5 | Unchanged; none of them is a D1 stop |
| `test-worktree-recipe.sh` named-stop check (305) | Reads the stop-condition names from § 4 table rows | Unchanged; D4 adds no table row |
| `README.md` 697, `guardrails-enforcement.md` 17 | Index prose naming § 5 | Unchanged |

No branch is removed or narrowed: the change only adds an element to three
existing stop paths.

**Rule 6 — scoped obligations**:

- Element 4 is required — scope: the three D1 stop conditions, emitted by a
  Work Item Runner whose handoff carries `BATCH_CONTEXT=true`; discharged in
  that stop message and in the run summary's Stops / Blocked entry (D3, D4).
  Discharge is checked by the D7 surface checks and runbook steps 1 to 4.
- `STEP_2_5_TRACKER_TRANSITION` must be carried — scope: every per-item
  handoff Protocol 90 Step 3 prepares in an explicit-list batch run, and every
  redispatch of that item in the same run; discharged when the handoff is
  built (D2). A missing value falls to the `not-recorded` form (D3), so the
  obligation fails toward disclosure.
- Element 4 is omitted — scope: any stop emitted without `BATCH_CONTEXT=true`
  in the handoff, and every non-D1 stop; discharged in the same stop message
  (D1, D3).

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Approved artifact base | `develop` | Work Item Runner handoff; `origin/develop` equals worktree HEAD (V1) | 2026-12-10T13:18Z, `62c9316a` | this invocation's single item; open PRs into `develop` (V14) | `Verified` |
| Step 2.5 runs before each item's reviewer preflight | Step 2.5 precedes Protocol 91's preflight in batch runs | Protocol 90 line 726, Protocol 91 line 686 (V5) | 2026-12-10T13:18Z, `62c9316a` | #1743 (named by Protocol 90 line 726 as the owner of a batch-level preflight before Step 2.5) and open PRs (V14): #1743 has no PR; #2296 touches only a 2209 spec file | `Verified` |

---

## Layer-by-Layer Changes

### Workflow protocols and contract

- [ ] Protocol 91: three row clauses and the "Batch-dispatch tracker
      disclosure" paragraph (D3).
- [ ] `guardrails-enforcement.md` § 5: conditional fourth element subsection
      (D4).
- [ ] Protocol 90: Step 2.5 "Known limitation" rewrite (D5) and Step 3
      handoff bullet `STEP_2_5_TRACKER_TRANSITION` (D2).

### Agent mirrors

- [ ] `.claude/agents/item-orchestrator.md` and
      `.cursor/agents/item-orchestrator.md`: one sentence each (D6).

### Tests

- [ ] `scripts/development-workflow/tests/test-reviewer-preflight-surfaces.sh`
      (D7; checks in "Testing Strategy").

### Release notes

- [ ] `changelog.d/1809.changed.preflight-stop-tracker-disclosure.md` (D8).

### Infrastructure / Configuration

None. No workflow file, `.ai-dev-workflow.yaml`, checkpoint policy, sync
manifest or reviewer configuration changes. No executable shell guidance is
added, so no shell-contract marker is needed.

---

## Testing Strategy

**Test types**: doc-surface test (existing suite, extended) and a manual smoke
runbook that reads the changed text.

**Checks added to `test-reviewer-preflight-surfaces.sh`** (indicative names;
coverage intent is binding, wording is not):

1. Protocol 91 section contains "Batch-dispatch tracker disclosure",
   `BATCH_CONTEXT=true` and `STEP_2_5_TRACKER_TRANSITION` — AC-1.
2. Each of the `blocked`, `prerequisite-failed` and exit-`3` rows contains
   "Batch-dispatch tracker disclosure" — AC-1.
3. None of the `passed`, `passed-unverified` and `no-review-remaining` rows
   contains it — scope boundary (D1).
4. `guardrails-enforcement.md` § 5 (from "## 5. Stop-Message Contract" to
   "## 6.") still contains "all three of the following" and the three bold
   element labels unchanged, and contains a "Conditional fourth element"
   heading naming `BATCH_CONTEXT=true` and the three preflight stop strings —
   AC-2.
5. The disclosure paragraph states the element is omitted without
   `BATCH_CONTEXT=true` (check for the words "omit" and "direct") — AC-3.
6. Protocol 90 Step 2.5 "Known limitation" paragraph names the tooling
   failure, contains "Batch-dispatch tracker disclosure", and no longer
   contains "needs the runner's own stop-and-report handling" — AC-4.
7. Protocol 90's Step 3 handoff list contains `STEP_2_5_TRACKER_TRANSITION`
   (D2).
8. Both agent mirrors' preflight text contains "Batch-dispatch tracker
   disclosure" (D6).

**Coverage intent**: one positive check per changed surface, plus one negative
check (3) for the scope boundary and one unchanged-text check (4) for the
three baseline elements. That is proportionate: the deliverable is prose, and
the suite already uses substring checks of the same kind. No custom parser is
proposed (Gate B).

**Planted proof** (required before readiness): run the extended suite against
the pre-change tree (`SURFACE_ROOT` pointing at a copy of `origin/develop`)
and record that the new checks fail there; run it against the implementation
tree and record that every check passes. Record both outputs in the PR body.

**Smoke test runbook**: `docs/testing/workflow/1809-preflight-stop-tracker-status.smoke-test.md`

**Regression suite**: none beyond the shell suites under
`scripts/development-workflow/tests/`.

### Parser-risk addendum

Not applicable: no file under `scripts/lint/` or `scripts/parse/`, no
parser- or scanner-named module, and no regex or structured-text scanning
behavior is added. The test extension uses plain substring checks.

### Concurrent-event-source addendum

Not applicable: no listener, socket, timer or async queue, and no shared
mutable state is introduced. Step 2.5 ordering is a documented sequence, not
concurrent code.

### Complex workflow decision-gate matrix

The change is a decision-gate change: the stop message's content depends on
`BATCH_CONTEXT`, the preflight outcome, and the handoff value.

| Gate input | Allowed outcome | Required next action | Mirror surfaces |
| --- | --- | --- | --- |
| Any `BATCH_CONTEXT` value; outcome `passed`, `passed-unverified` or `no-review-remaining` | No stop, as today | Dispatch proceeds | Protocol 91 |
| No `BATCH_CONTEXT=true`; D1 stop (`blocked`, `prerequisite-failed` or tooling failure) | Elements 1 to 3 only, as today | Human acts on element 3 | Protocol 91, § 5, agent mirrors |
| `BATCH_CONTEXT=true`; D1 stop; `advanced <prior> -> <resulting>` (including `not-on-board`); live Status equals `<resulting>` | Elements 1 to 4, first D3 form | Human acts on element 3, then resets the Status or leaves it for a re-run | Protocol 91, § 5, Protocol 90, agent mirrors |
| `BATCH_CONTEXT=true`; D1 stop; `unchanged <status>`; live read succeeds | Elements 1 to 4, second D3 form | Human acts on element 3; no tracker action | same |
| `BATCH_CONTEXT=true`; D1 stop; `not-recorded`, absent or malformed; live read succeeds | Elements 1 to 4, third D3 form | Human acts on element 3 and reads the Step 2.5 log line: an advance applies the first-form cases with its two Statuses; "no change" means no tracker action; no result line or only a warning means the effect is unknown, so the human checks the board's Status history before any reset | same |
| First-form row with the live Status differing from `<resulting>` | Element 4 names `<prior>`, `<resulting>` and the live Status; no reset recommended | Human decides whether the newer Status is right | Protocol 91 |
| First-form row with the live Status read failing | Element 4 says the Status could not be re-read and names `<resulting>` as last recorded | Reset only after the human confirms the board still shows `<resulting>` | Protocol 91 |
| Second-form row with the live Status read failing | Element 4 says Step 2.5 left the Status at `<status>` and the Status could not be re-read | None for the tracker | Protocol 91 |
| Third-form row with the live Status read failing | Element 4 says no Step 2.5 record was handed over and the Status could not be re-read; names no Status | Human reads the Step 2.5 log line and the board: an advance applies the first-form cases with its two Statuses; "no change" means no tracker action; no result line or only a warning means the effect is unknown, so the human checks the board's Status history before any reset | Protocol 91 |
| `BATCH_CONTEXT=true`; non-D1 stop | Elements 1 to 3 only | Unchanged | § 5 |

Examples: the stop messages in the runbook (steps 2 to 4) are the worked
examples; the changed surfaces carry no other examples.

### Traceability

| Brief item | Decisions | Tests / runbook |
| --- | --- | --- |
| AC-1 | D1, D3 | checks 1, 2; runbook steps 1, 2 |
| AC-2 | D4 | check 4; runbook step 3 |
| AC-3 | D1, D3 | checks 3, 5; runbook step 4 |
| AC-4 | D2, D5 | checks 6, 7; runbook step 5 |
| Mirror consistency | D6 | check 8; runbook step 6 |

---

## Seed Data

None. No data entities are involved.

---

## Documentation Updates

The changed files in D1 are themselves the documentation. No other doc in
`docs/project/`, `docs/best-practices/` or `AGENTS.md` describes the
preflight stop message (V8, V10).

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A batch dispatcher sets `BATCH_CONTEXT=true` without a Step 2.5 record (for example a future `/run-epic` parallel path) | Low | Low | The `not-recorded` form still discloses and tells the human where to look (D3) |
| The live Status read adds a tracker API call to a stop path | Low | Low | The read is best-effort and never delays the stop (D3) |
| A later edit restates the element's content in § 5 and drifts from Protocol 91 | Medium | Low | § 5 points to Protocol 91 for content (D4); check 4 asserts the pointer exists |
| The issue's "leave for the runner's own stop-and-report handling" wording is read differently by a reviewer | Low | Low | D3 records the reading and its reason |

---

## Code Samples

Illustrative — adapt wording during implementation; the decisions above are
binding, these sentences are not.

Protocol 91 row clause (appended to each D1 row):

```markdown
When the handoff carries `BATCH_CONTEXT=true`, also include the fourth element defined in the Batch-dispatch tracker disclosure below.
```

Protocol 90 "Known limitation" (D5):

```markdown
**Known limitation — this step runs before each item's own reviewer preflight**: this step's tracker status update happens before the dispatched Work Item Runner reaches Protocol 91's "Reviewer preflight before child dispatch" gate for that item. When that gate stops the item — `blocked`, `prerequisite-failed`, or a tooling failure — the Status this step set stays in place. Protocol 91's "Batch-dispatch tracker disclosure" requires that stop message to name it, the Status the item holds now, and the corrective action (`guardrails-enforcement.md` § 5, conditional fourth element), using the `STEP_2_5_TRACKER_TRANSITION` value Step 3 passes in the handoff. A batch-level preflight that could run before this step is out of scope for issue #1561 (Decision 1: batch dispatch aggregation is tracked separately under #1743). Each item's own Protocol 91 execution still runs the preflight before its own branch/PR/tracker mutations.
```

---

## Implementation Order

1. Protocol 91: add the "Batch-dispatch tracker disclosure" paragraph and the
   three row clauses (D3). Commit.
2. `guardrails-enforcement.md` § 5: add the conditional fourth element (D4).
   Commit.
3. Protocol 90: add the Step 3 handoff bullet (D2) and rewrite the Step 2.5
   "Known limitation" paragraph (D5). Commit.
4. Both agent mirrors (D6). Commit.
5. Extend `test-reviewer-preflight-surfaces.sh` (D7); run it and confirm every
   check passes; run the planted proof from "Testing Strategy" and keep both
   outputs for the PR body. Commit.
6. Add the changelog fragment (D8). Commit.
7. Walk the smoke runbook and record results.
8. Run markdownlint and the heuristic lint on the changed Markdown files and
   the fragment. Run every suite that
   `git diff --name-only origin/develop | bash scripts/development-workflow/select-test-suites.sh --changed-files -`
   lists, and confirm all pass.
9. Residual check before readiness: re-run the V8 and V10 searches on the
   implementation branch and confirm the only surfaces restating the
   preflight stop content are the D1 files.
