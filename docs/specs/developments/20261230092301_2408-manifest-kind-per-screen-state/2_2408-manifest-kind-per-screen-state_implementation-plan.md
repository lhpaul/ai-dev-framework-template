# Mockup manifest: state the mockup kind per screen or state — Implementation Plan

**Spec**: [1_2408-manifest-kind-per-screen-state_specs.md](1_2408-manifest-kind-per-screen-state_specs.md)
**Smoke test runbook**: [2408-manifest-kind-per-screen-state.smoke-test.md](../../../testing/workflow/2408-manifest-kind-per-screen-state.smoke-test.md)

`BR`, `AC` and `D` labels are the spec's, except inside a problem line, where
`BR3` or `BR4` is the rule id the verify script prints (#2206). `P` labels are
this plan's decisions and `V` labels are its Verification Log.

---

## Summary

**Approach**: Put the applied-kind rule in one place, the manifest verify
module, and make the three places that read the file's kind today ask it: the
token rule, the comparison and the adoption comparison. The verify module also
checks the new optional field and lists the applied kinds. The framework
reference gets one section with the rule, and the texts that say a kind covers
the whole file point to it.

**Estimated complexity**: M

**Rationale**: the code change is small, but it touches three scripts that
judge designs, their suites and a reference that other documents quote.

**Dependencies**: #2206, #2214 and #2216, all merged: V2 finds the code of the
three. Nothing else has to land first. If that code is not on `develop` when
implementation starts, stop and report the blocked dependency.

**Template-Fit Check (Protocol 02 Step 0)**: passed. The change is to the
template's own scripts and reference, and names no product stack.

**Repository mode**: `single_repo`. This repository is not opted in to the
framework (V1), so this plan has no Design Mapping section.

---

## Plan decisions

Each decision is stated here once; other sections refer to it by label.

- **P1 — One definition in the verify module.** `mockup-manifest-verify.py`
  gets four functions. No other script repeats their logic.

  | Function | Answer |
  | --- | --- |
  | `own_kind(entry)` | The `$kind` of a manifest, screen or state when it is one of the two accepted texts; otherwise nothing. It accepts a value of any type without failing |
  | `applied_kind(manifest, screen, state)` | The first that `own_kind` gives for the state, the screen and the manifest, in that order (BR3). The state is left out for a screen that has none |
  | `token_rule_applies(manifest)` | Whether an applied kind is Design intent (BR5), with the readings of BR9 below |
  | `check_override(rule, place, entry, problems)` | Adds the problem of P2 when the field is present and `own_kind` gives nothing |

  For `token_rule_applies`, a readable screen or state is an entry that is an
  object. It goes over every readable state of every readable screen; a screen
  with no readable state counts by itself; with no readable screen the file
  kind decides. `verify` calls it in place of its test of the file kind.
- **P2 — The problem of an invalid override.** One problem per place, under
  rule `BR3` for a screen, right after the check of the screen's `kind`, and
  under rule `BR4` for a state, right after the check of `initial`. Those are
  the rule ids whose adoption headings are "Screen fields" and "State fields"
  (V3), so the adoption report needs no new heading. Form:
  `PROBLEM=BR4 screen <id> state <id>: $kind: found <value>; expected design-intent (Design intent), reproduction (Reproduction), or omit $kind`.
  The list of fields a state must not declare does not change, so `kind` on a
  state is still a `BR5` problem.
- **P3 — New lines of `inventory`.** `SCREEN_<n>_STATE_<m>_APPLIED_KIND`, after
  that state's `_LINK`, and `SCREEN_<n>_APPLIED_KIND`, after `_STATE_COUNT` and
  only when the screen has no states. The value is the code value. `manifest`,
  `tree` and `resolve` print exactly what they print today.
- **P4 — The comparison.** `prepare` finds the state the declaration opens
  before it evaluates the early rows: the declared state, or the screen's
  initial state for a whole screen (BR4). It gives `early_row` that state's
  applied kind instead of the manifest. Result row 4 keeps its position and its
  reason becomes `the declared state is a reproduction`. The case files, the
  reader and `report` do not change.
- **P5 — The adoption comparison loads the module.** It counts each manifest by
  `MANIFEST_KIND`, unchanged. For its check of a linked token file it needs
  the answer of `token_rule_applies`, which no subcommand prints: `manifest`
  cannot print it, because BR8 and BR10 allow no other new line, and
  `inventory` lists nothing for a manifest that does not conform. It therefore
  loads the repository's `mockup-manifest-verify.py`, beside the `.sh` it
  already runs, the way `mockup-conformance.py` does (V4), and calls
  `read_manifest` and `token_rule_applies`. A manifest that cannot be read as
  data is not held to the rule, as today. A module that cannot be loaded, or
  fails, is a check that could not run (`CannotRun`), never a no.
- **P6 — Documents that change (BR14).** The framework reference per P7, the
  scripts README, and two more that would otherwise tell an author or reviewer
  something false about a mixed manifest:
  - `REVIEW.md`, UX/design gate, BR9: "tokens that a design-intent mockup does
    not mirror" becomes "tokens that a page held to the token rule does not
    mirror".
  - `template/design-scaffold/design/README.md`, "Token rule by kind": one
    sentence after the list says that a mockup with at least one Design intent
    screen or state mirrors the tokens for its whole page, and names the
    contract. Today the list tells the author of a first proposal not to
    mirror them. In a repository that already adopted the framework, this
    shows one optional layout difference after the sync; layout differences
    never hold anything back (V5).

  No change, with the reason: the setup protocol and the reference's "Kind
  question" speak of the default for new mockups, and the question already says
  that a mockup can declare its own kind; the scaffold's `tokens.json`
  description defines the two kinds and gives no instruction that a mixed
  manifest breaks; Protocol 04 and the design reviewer act on results and do
  not name the kinds (V6). The viewer and the example mockup do not change
  (AC15).
- **P7 — The framework reference.** A new section, `### Applied kind`, goes in
  "Manifest" after "State fields" and before "Rules". It is the only statement of: where
  `$kind` can be placed and that it is not `kind`; which one wins; the
  whole-screen rule; that one proposal holds the whole page to the token rule,
  and that until the tokens are there every citation of the manifest answers
  Cannot check; what to do when the application's stylesheet uses a token's
  property name; that the viewer follows the file kind; the life of a proposal
  (BR13); and the note on earlier versions (BR15). These places then change to
  agree with it or point to it:

  | Section of `mockup-framework.md` | Change |
  | --- | --- |
  | Token rule by kind; Kind precedence; Source-of-truth hierarchy | The kind is the applied kind; a mockup can hold both |
  | Adoption, step 3 of the interview | `MANIFEST_KINDS` shows file kinds |
  | Top-level fields; Screen fields; State fields | `$kind` is the file kind and default; new optional rows |
  | Rules | `$kind` is not one of the fields a state must not declare |
  | Token mirroring (first paragraph and "Problems"); Checklist and verify script (item 5, `inventory` row) | The condition is that the page is held to the token rule; `inventory` also lists the applied kinds |
  | Declarations, "State id" | A whole screen also takes the kind of the state it opens |
  | Conformance results, row 4 | "The declared state is a reproduction" |
  | Inspector rows; Frames and viewports | "Reproduction" and "Design intent" there mean the file kind |

- **P8 — Tests go in the existing suites.** Mixed manifests are made by
  changing copies of the committed fixtures, so no fixture and no shipped
  manifest changes.

---

## Decision-gate matrix

The spec's [Consistency matrix](1_2408-manifest-kind-per-screen-state_specs.md#consistency-matrix)
and decision tables govern. This table only says where each part is built.

| Item | Where |
| --- | --- |
| Gate inputs | `own_kind`, `applied_kind` (P1); the state a declaration opens (P4) |
| Allowed outcomes | Unchanged codes and labels; no new result row |
| Required next actions | The problem line of P2; the text of the new section (P7) |
| Mirror surfaces | P6 and P7 |
| Examples | The spec's five Applied kind examples, run as tests (Testing Strategy, group 1) |

---

## Verification Log

All at `479a5f57`, on 2026-12-30.

| # | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Opt-in of this repository | `bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_design_opt_in "$PWD"'` | `DESIGN_OPT_IN=not_opted_in` |
| V2 | Places that decide from the file's kind | `git grep -nE 'manifest(\.get\(\|\[)"\$kind"\|manifest_kind ==\|manifest\.\$kind' -- scripts template ':!scripts/development-workflow/tests'` | `mockup-manifest-verify.py` (`verify`: reads it for `MANIFEST_KIND`, and tests it for the token rule), `mockup-conformance.py` (`early_row`), `design-adoption.py` (`_manifest`, linked token file), `viewer.js` (`isReproduction`, out of scope by D5) |
| V3 | Adoption headings by rule id | `grep -n -A16 '^CONTRACT' scripts/development-workflow/design-adoption.py` | `BR3` Screen fields, `BR4` State fields, `BR5` Screen field on a state, `BR10` Token mirroring, `BR11` Page and token files |
| V4 | Precedent for loading the module | `grep -n -A5 'def load_verify' scripts/development-workflow/mockup-conformance.py` | Loads it by file location, under `python3 -I -B` |
| V5 | Effect of a layout difference | `grep -n -i 'layout difference' docs/workflow/development-workflow/mockup-framework.md` | "they hold the block back. Layout differences never do"; in Already adopted they "are optional work" |
| V6 | Documents that name the kinds | `git grep -il -e 'design.intent' -e 'reproduction' -- REVIEW.md docs/workflow docs/project docs/best-practices AGENTS.md template .claude .cursor .codex .agents scripts/development-workflow/README.md`, then each match read | About mockup kinds: `REVIEW.md`, `mockup-framework.md`, `docs/workflow/setup/protocol.md`, the scaffold's `design/README.md`, `tokens.json`, example manifest and `viewer.js`, and the scripts README. Other matches use "reproduction" for reproducing a bug |
| V7 | Consumers of the verify script and module | `git grep -ln -e 'mockup-manifest-verify' -e 'mockup_manifest_verify' -- ':!docs/specs' ':!CHANGELOG.md'` | Listed with their outcome in Consumers after the change |
| V8 | Tests whose expectation changes | The design of P1 to P5 tried in a disposable copy outside the repository, then the unmodified suites `test-mockup-manifest-verify`, `test-mockup-conformance`, `test-design-adoption-compare`, `test-design-adoption-apply`, `test-design-reference-check`, `test-mockup-viewer`, `test-design-review-gate-parity`, `test-design-review-declared-states-parity` and `test-design-reference-surface-parity` run on it | Only the case `T-inventory` of the first suite fails, because it compares the whole output of `inventory` (P3); every other suite passes. Not run in the trial: `test-mockup-conformance-browser`. The trial changed the three scripts and no document |
| V9 | Today's verifier on a mixed manifest | In a copy of the fixture tree, `"$kind": "design-intent"` added to the first screen, or its first state, of `repro-app`; then `manifest` | Today: Conforms, 0 problems. With P1, in the copy of V8: Does not conform, with one `BR10` problem for each token of the fixture's `tokens.json` |
| V10 | Open pull requests on the same files | `gh pr list --state open --limit 100 --json number,files --jq '.[] \| select(any(.files[].path; test("mockup\|design-adoption\|design-scaffold\|^REVIEW.md"))) \| .number'` | No output |

### Consumers after the change

Rule 5 record for the verify module; the population is V7's.

| Consumer | Path to the rule | Outcome after the change |
| --- | --- | --- |
| `mockup-manifest-verify.sh manifest` | `verify` | Problems of P2; token problems when P1 holds the page; `MANIFEST_KIND` is still the file kind |
| `mockup-manifest-verify.sh tree` | `verify` for each manifest | The same outcomes, in the same lines |
| `mockup-manifest-verify.sh inventory` | `verify`, then the listing | Cannot check as today when it does not conform; otherwise the lines of P3 |
| `mockup-manifest-verify.sh resolve` | `verify`, then the citation | Cannot check when an override is invalid or a proposal's page lacks a token; otherwise as today |
| `design-reference-check.py` | `resolve` | No change in the script. A Cannot check is a broken reference, as today |
| `mockup-conformance.py` | `resolve` first, then `applied_kind` | Row 2, the whole run Stopped, when the manifest does not conform; only then row 4 by the applied kind (P4) |
| `design-adoption.py`, comparison | `manifest`, then `token_rule_applies` (P5) | The new problems appear under their headings; a mixed manifest with a token file linked out of the design root gets the difference a Design intent one gets |
| `design-adoption.py`, the check after `apply` changes the viewer (`_keep_conforming`) | `manifest` | No change in the code: it checks again the manifests that conformed before, under the same rules both times |
| `design-adoption.py`, exit check of `apply` (`_exit_check`) | `tree` | No change in the code. In an adopted repository, an invalid override, or a proposal whose page lacks a token, makes the tree not conform, so the outcome is Pending differences. In a first adoption the comparison already holds the block back, so this check is not reached |
| `REVIEW.md`, Protocol 01, the setup protocol, `design-assets.md` and `mockup-framework.md` | Tell the reader to run the script | They act on its result, as today |
| Tests, fixtures and runbooks | Run the script or name it | Of the suites V8 ran, only `T-inventory` changes. The browser suite declares states of a manifest with no override, so BR8 covers it; implementation step 7 runs it |

---

## Factual claim evidence

**Rule 6 — scoped obligations**:

- "The page is held to the token rule when a proposal exists" governs every
  call of `verify`, and is discharged in `verify` through `token_rule_applies`.
- "The state a declaration opens" governs each declaration of a run whose
  declarations all resolve, and is discharged in `prepare` before the early
  rows (P4).
- "A module that cannot be loaded" governs the linked token check of one
  `compare` or `apply` run, and is discharged by ending that run as Not
  completed (P5).

### Per-rule outcome record

The rules are those of
[`plan-authoring-rigor-rules.md`](../../../workflow/development-workflow/plan-authoring-rigor-rules.md).
The pull request description carries the same record with the plan revision it
was determined against.

| Rule | Outcome | Rationale / first external inspection finding |
| --- | --- | --- |
| Rule 1 | Not applicable | The design reads only the output of this repository's own scripts. |
| Rule 2 | Satisfied | Decisions are stated once, in P1 to P8, and cited by label. |
| Rule 3 | Satisfied | Counts that decide scope come with their list: V2, V7 and V8. |
| Rule 4 | Satisfied | V1 to V7 and V10 record the search, the places and the revision. |
| Rule 5 | Satisfied | "Consumers after the change" lists every consumer found by V7 with its path and outcome. |
| Rule 6 | Satisfied | The three scoped obligations are in "Factual claim evidence". |

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Approved base | `develop` | The run's assignment and `AGENTS.md`, Git & Branching | 2026-12-30, `479a5f57` | This item; open pull requests on the same files (V10) | `Verified` |

---

## Layer-by-Layer Changes

### Workflow scripts

- [ ] `scripts/development-workflow/mockup-manifest-verify.py`: P1, P2, P3
  (AC1, AC2, AC4, AC5, AC7, AC8, AC9, AC11).
- [ ] `scripts/development-workflow/mockup-conformance.py`: P4 (AC3, AC4, AC5,
  AC6).
- [ ] `scripts/development-workflow/design-adoption.py`: P5 (AC12).
- [ ] `scripts/development-workflow/README.md`: the `inventory` row gets the
  keys of P3 (AC14).

### Contract, review and scaffold documents

- [ ] `docs/workflow/development-workflow/mockup-framework.md`: P7 (AC14).
- [ ] `REVIEW.md` and `template/design-scaffold/design/README.md`: P6 (BR14).

### Tests and release note

- [ ] `scripts/development-workflow/tests/test-mockup-manifest-verify.sh`,
  `test-mockup-conformance.sh` and `test-design-adoption-compare.sh`: the
  groups below (AC13).
- [ ] `changelog.d/2408.added.mockup-kind-per-screen-or-state.md`.

No shell snippet, CI workflow or configuration file changes. The framework
reference's existing snippets stay as they are.

---

## Testing Strategy

**Test types**: automated script suites, plus the smoke runbook. The
regression suite that opens a browser, `test-mockup-conformance-browser.sh`,
already runs the comparison and the verify module end to end and must pass
unchanged. The mixed manifests go in the suites without a browser, because
`prepare` decides them before any page is opened.

**Coverage intent**: every way the three inputs combine, every shape of an
invalid value, and each of the three readers of the applied kind on the same
examples. The cases are rows in tables that the suites already loop over, so
the added volume stays close to that of the change. The groups are indicative.

| # | Suite | Classes covered | Criteria |
| --- | --- | --- | --- |
| 1 | `test-mockup-manifest-verify.sh` | The spec's five Applied kind examples, read from `inventory` and from whether a page that lacks a token gets its problem; the same for a screen with no states. The token rule looks at the whole manifest, so in these cases every other screen and state is set to Reproduction | AC4, AC5, AC11 |
| 2 | Same | A Reproduction file with one proposal: on a page that mirrors every token; with one token absent; with one of another value | AC1, AC2 |
| 3 | Same | A Design intent file with every applied kind Reproduction, on a page that mirrors nothing; the same with one state left as Design intent | AC7 |
| 4 | Same | The invalid values listed below, on a screen and on a state | AC8 |
| 5 | Same | `kind` on a state, with and without an override | AC9 |
| 6 | Same | `T-inventory` with the lines of P3; `resolve` on a mixed manifest that conforms and on one that lacks a token | AC10, AC11, BR9 |
| 7 | `test-mockup-conformance.sh` | The five examples through `prepare`; one run that declares a proposal and a reproduced state, with the exact reason; a whole screen with each kind on its initial state; a screen with no states; an invalid override stops the whole run | AC3, AC4, AC5, AC6 |
| 8 | `test-design-adoption-compare.sh` | A mixed manifest counted once under its file kind; its token file linked out of the design root, with a manifest whose kinds are all Reproduction as the control; an invalid override shown under its heading; a module that cannot be loaded ends as Not completed | AC12, P5 |

Existing tests that must pass unchanged, besides those three suites:
`test-design-adoption-apply.sh`, `test-design-reference-check.sh`,
`test-mockup-viewer.sh`, `test-mockup-conformance-browser.sh`,
`test-design-review-gate-parity.sh`,
`test-design-review-declared-states-parity.sh` and
`test-design-reference-surface-parity.sh` (AC10, AC15).

**Proof that the changed checks fail and pass** (`REVIEW.md`, Verification
Discipline): for the token rule, the override check, the comparison row and
the linked token check, the pull request records one real input, the result of
the script at the base commit and the result at the head, with the file and
line that decide. V9 is the first of them.

**Smoke test runbook**: `docs/testing/workflow/2408-manifest-kind-per-screen-state.smoke-test.md`

### Parser-risk addendum

The verify module reads structured text, so its new field is treated as
parser-risk. The reading of the file itself does not change. Each input below
is one case of group 4, in `test-mockup-manifest-verify.sh`.

| Input for `$kind` on a screen or state | Expected |
| --- | --- |
| `"Reproduction"`, `"Design intent"` (another case; the label) | Problem of P2 that quotes it |
| `" design-intent"` (a space), `"design_intent"`, `"intent"` (lookalikes) | Problem that quotes it |
| `""`, `null` | Problem: an empty string; null (no value) |
| `true`, `3`, `["design-intent"]`, `{}` | Problem that names the type; the script does not fail |
| The value that would be inherited | No problem |
| Invalid on a screen and on two of its states | One problem for each place |
| Invalid on a state of a Design intent file whose page lacks a token | Both the problem of P2 and the token problem |
| Invalid on the only state that would be a proposal in a Reproduction file | Only the problem of P2 |
| Valid proposal beside an invalid override in a Reproduction file whose page lacks a token | Both |
| A screen with an override whose only state is not an object | The problem of that entry as today, and the token rule by the screen's override |
| No readable screen | The token rule by the file kind |
| Missing or invalid file kind, with one proposal | The file kind's problem as today, and the token rule by the proposal |

---

## Seed Data

None. The suites build their own trees from the committed fixtures (P8).

---

## Documentation Updates

- [ ] `docs/workflow/development-workflow/mockup-framework.md`, `REVIEW.md`,
  `template/design-scaffold/design/README.md` and
  `scripts/development-workflow/README.md`, as P6, P7 and P3 say.

`docs/project/`, `docs/best-practices/` and `AGENTS.md` do not describe mockup
kinds (V6), so they do not change.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| The first proposal makes a mockup stop conforming, and an author does not see why | High | Med | It is the approved behaviour (D2). The problems name each token, and P7 explains it where the override is explained |
| The two readers of the kind drift apart | Low | High | P1 keeps one definition; groups 1 and 7 run the same examples through both |
| A manifest that already had a `$kind` below the file now has it read | Low | Low | Stated in the spec; the release note says it |
| Later work on the UX/design gate (#2330, #2331) edits the same part of `REVIEW.md` | Low | Low | Neither is started; the change here is one clause |

**Reversal**: revert the implementation's pull request; no data is migrated.
Afterwards an override is ignored without a message, as in the earlier versions
of BR15. So a manifest that already has one is judged by its file kind again: a
proposal in a Reproduction file answers Not applicable, and a reproduced state
in a Design intent file is compared. A repository that relies on an override
removes it, or sets the file kind it needs.

---

## Implementation Order

1. On a branch `feature/2408-manifest-kind-per-screen-state` from `develop`,
   confirm that V2 and V10 still hold. If another place decides from the file's
   kind, stop and report it before editing.
2. Add the cases of groups 1 to 6 to `test-mockup-manifest-verify.sh` and
   confirm that those about overrides fail. Then change
   `mockup-manifest-verify.py` (P1, P2, P3) until the suite passes.
3. Do the same with group 7 and `mockup-conformance.py` (P4).
4. Do the same with group 8 and `design-adoption.py` (P5).
5. Write the framework reference (P7), then the other documents (P6) and the
   scripts README. Search the reference for "reproduction" and "design intent"
   and read each match: none says that a kind always covers the whole file or
   mockup.
6. Add the release note, with this text:

   ```markdown
   - **Mockup kind per screen or state** (#2408): a mockup manifest can now set
     `$kind` on a screen or a state, with the file's `$kind` as the default, so
     a mockup that reproduces the application can hold proposals that the
     conformance check compares. One Design intent state makes the whole page
     mirror the token file. An unknown `$kind` on a screen or state, ignored
     until now, makes the manifest not conform. `mockup-manifest-verify.sh
     inventory` lists the kind that applies to each state.
   ```

7. Run every suite the Testing Strategy names, the Markdown and heuristic
   linters and `changelog-fragments.sh validate`. Confirm with `git diff` that no
   fixture, shipped manifest, viewer file or example mockup changed.
8. Follow the smoke test runbook and record the proofs in the pull request.
