# Smoke Test Runbook: Spec and plan reference screens and states by id

**Feature**: Design references in specs, design mapping in plans,
`design-reference-check.sh`, and the BR12 exception in the
documentation-stage check (#2209)
**Spec**: [1_2209-design-references-spec-plan_specs.md](../../specs/developments/20261210090529_2209-design-references-spec-plan/1_2209-design-references-spec-plan_specs.md)
**Plan**: [2_2209-design-references-spec-plan_implementation-plan.md](../../specs/developments/20261210090529_2209-design-references-spec-plan/2_2209-design-references-spec-plan_implementation-plan.md)
**Created in**: Plan Ready stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch, with Bash,
  `python3`, `git` and `jq` available.
- [ ] A scratch directory from `mktemp -d` for every variant. Never edit this
  repository's real `.ai-dev-workflow.yaml` or any `.ai-dev-workflow.local.*`
  file.

No application is started. No design assets exist for this item: #2209 has no
`## Design assets` section, and the development folder has no `assets/`. This
runbook therefore has no design-fidelity step.

---

## Test Data

| Item | Value |
| --- | --- |
| Check | `scripts/development-workflow/design-reference-check.sh` (`CHECK` below) |
| Verify script | `scripts/development-workflow/mockup-manifest-verify.sh` |
| Documentation-stage check | `scripts/development-workflow/check-documentation-stage-alignment.sh` (`DOCSTAGE` below) |
| Mockup fixtures | `scripts/development-workflow/tests/fixtures/mockup-manifest-verify/design/` (`FXD` below) |
| Framework reference | `docs/workflow/development-workflow/mockup-framework.md`, section "Citing designs from specs and plans" |

**Disposable opted-in repository (`R`)**: `git init` in a scratch folder.
Then:

1. Copy `FXD` to `R/design/`.
2. Write `R/.ai-dev-workflow.yaml` with `design:` `home: knowledge`,
   `kind: design-intent`.
3. Create `R/docs/specs/developments/20260101000000_9-x/`.
4. Commit.

The spec there is `1_9-x_specs.md`. Its links to the intent-app mockup start
with `../../../../design/mockups/intent-app/index.html`.

---

## Smoke Test Steps

### Step 1: The template itself is not affected

**Maps to**: AC9, AC14

1. In this repository, run `bash CHECK spec docs/specs/developments/20261210090529_2209-design-references-spec-plan/1_2209-design-references-spec-plan_specs.md`.

**Expected result**: `DESIGN_REFERENCES=not_applicable`, label Not
applicable, exit 0.

### Step 2: A spec whose declarations resolve

**Maps to**: AC1

1. In `R`, write the spec with a `## Design References` table that has two
   rows:
   - `mockups/intent-app`, `login-email`, `invalid`, a link ending
     `#screen=login-email&state=invalid`;
   - `mockups/intent-app`, `home`, `whole screen`, a link ending
     `#screen=home`.
2. Commit, then run `bash CHECK spec <spec>`.

**Expected result**:

- `DESIGN_REFERENCES=resolved` (All references resolve), exit 0.
- `DECLARATION_COUNT=2`, both rows Resolves.
- `CHECKED_HEAD` is the commit and `CHECKED_CLEAN=true`.

### Step 3: Broken declarations stop the stage

**Maps to**: AC2

1. Add rows for:
   - an unknown screen;
   - the unknown state `locked` of `login-email`;
   - a mockup `mockups/missing-app`;
   - a row with two states;
   - a row whose link fragment reads `#state=invalid&screen=login-email`;
   - a row whose link adds `&viewport=phone`.
2. Run the check once.

**Expected result**:

- `DESIGN_REFERENCES=broken` (Broken references), exit 1.
- One `ACTION` line per broken row, each naming the document, the mockup,
  screen and state, what is wrong, the label (Does not resolve, Cannot check
  or Malformed) and the action.
- The reversed-key row's detail says the keys are out of order.

### Step 4: Section states and the plan mapping

**Maps to**: AC3, AC5, AC6, AC7, AC8

1. Delete the spec section and run the check. Then try an empty section, a
   section with both a row and `No screens affected.`, and finally a section
   with only `No screens affected.`
2. Restore Step 2's spec. Write the plan beside it with a `## Design Mapping`
   table:
   - first mapping one row only;
   - then both rows with an empty `Tasks` cell;
   - then both rows complete plus an extra `login-code` row;
   - then exactly the two rows complete.

   Run `bash CHECK plan <plan>` after each.
3. Remove `invalid` from the intent-app manifest. Run the plan check again.
4. Restore `invalid` in the intent-app manifest. Move the plan into a sibling
   development folder with no spec (a refactor plan), such as
   `docs/specs/developments/20260101000001_10-y/`, so its relative links
   still resolve. Run it with complete rows.

**Expected result**:

- Step 4.1 gives Section missing (exit 1) three times, then No screens
  affected (exit 0).
- Step 4.2 gives Mapping incomplete, Mapping incomplete, Undeclared reference
  (exit 1 each), then All references resolve (exit 0).
- Step 4.3 gives Broken references.
- Step 4.4 gives All references resolve. With an empty task cell it gives
  Mapping incomplete.

### Step 5: Spec pull request contents (documentation-stage check)

**Maps to**: AC11

1. In `R`, branch `spec/9-x` from the base commit. Commit the spec plus
   `design/README.md`, `design/tokens.json` and a change under
   `design/mockups/intent-app/`.
2. Build an input file with these fields:
   - `head`: `spec/9-x`;
   - `changed_files`: from `git diff --name-only <base>...spec/9-x`;
   - `head_config`: the text of `git show spec/9-x:.ai-dev-workflow.yaml`.
3. Run `bash DOCSTAGE --input <file> --json`.
4. Repeat step 3 with one change at a time to the input file only, never to
   a committed `.ai-dev-workflow.yaml` (a changed configuration file would
   itself be unexpected):
   - `head_config` with `home: product`;
   - `head_config` with no `design` block;
   - `head_config` with an invalid block;
   - `changed_files` without the spec document;
   - `changed_files` plus `design/notes.txt`;
   - `head_config` with `root: .`, and `changed_files` with the design-tree
     paths moved to the root (`README.md`, `tokens.json`,
     `mockups/intent-app/…`) plus `scripts/build.sh`.
5. Run step 3 with the develop copy of `DOCSTAGE`: extract it from this
   repository's checkout (not `R`) with
   `git archive origin/develop scripts/development-workflow | tar -x -C <tmp>`
   into a fresh `mktemp -d` folder, so it sources its own `workflow-lib.sh`,
   and run `<tmp>/scripts/development-workflow/check-documentation-stage-alignment.sh`.

**Expected result**:

- Step 3: `aligned`.
- Step 4, Product home, no block, invalid block and no spec document:
  `mismatch` listing the design-tree files.
- Step 4, `design/notes.txt`: `mismatch` listing only that file.
- Step 4, root `.`: `mismatch` listing only `scripts/build.sh`.
- With no `design` block, the JSON has no `design_opt_in` field.
- Step 5: the develop copy reports `mismatch` (exit 8) for step 3's input,
  which is the fail-before evidence. Any other exit is a setup error, not
  evidence.

### Step 6: Not opted in and invalid configuration

**Maps to**: AC9, AC10

1. In `R`, remove the `design` block and run `CHECK` on a spec with no
   section.
2. Set `design:` to `home: nowhere` with `root: /abs` and run it again.

**Expected result**:

- Step 6.1 gives Not applicable, exit 0.
- Step 6.2 gives Invalid configuration, exit 1, with `DESIGN_PROBLEM_COUNT=3`
  and one `DESIGN_PROBLEM` line each for `design.home`, `design.kind` (absent)
  and `design.root`.

### Step 7: Protocols, templates and the framework reference

**Maps to**: AC4, AC5

1. Read the following:
   - Protocol 01 `### Design references (opted-in repositories)`;
   - Protocol 02 `### Design mapping (opted-in repositories)`;
   - the `## Design References` and `## Design Mapping` template sections;
   - the framework reference's "Citing designs from specs and plans".

**Expected result**:

- The texts describe:
  - the columns;
  - the `#screen=<screen_id>&state=<state_id>` link with `screen` first;
  - that every declaration must resolve;
  - Knowledge home: the mockup changes in the spec PR;
  - Product home: the mockup change is its own backlog item, on a
    `feature/<mockup-item-id>-<slug>-mockups` branch whose PR says
    `Refs #<issue-id>` (no closing keyword), merged first;
  - cite, never copy;
  - the stop on a broken reference;
  - mapping to paths and tasks;
  - the spec amendment for an undeclared screen;
  - refactor plans declaring for themselves.
- The stage decision table appears only in the framework reference.

### Step 8: Surface parity

**Maps to**: AC12

1. Run `bash scripts/development-workflow/tests/test-design-reference-surface-parity.sh`.
2. Copy the files it reads to a scratch tree, delete the design paragraph from
   one surface, and run it with `DESIGN_REFERENCE_PARITY_ROOT` set to that
   tree.

**Expected result**: Step 8.1 passes. Step 8.2 fails and names the surface.

### Step 9: Safety and suites

**Maps to**: AC13, AC14

1. Run `bash scripts/development-workflow/tests/test-design-reference-check.sh`
   and `bash scripts/development-workflow/tests/test-check-documentation-stage-alignment.sh`.
2. Run `test-mockup-manifest-verify.sh` and `test-workflow-design-opt-in.sh`.

**Expected result**: every suite passes, including the snapshot,
no-network and import-allowlist cases and the template not-opted-in case.

---

## Assertions Checklist

- [ ] AC1: resolving declarations pass and are each named Resolves.
- [ ] AC2: every broken kind is reported in one run, and reversed keys count
  as malformed.
- [ ] AC3: Section missing and No screens affected behave as stated.
- [ ] AC4: Protocol 01 and the spec template describe the section and both
  home rules.
- [ ] AC5: Protocol 02 and the plan template describe the mapping.
- [ ] AC6: plan outcomes for missing, incomplete, undeclared and complete
  mappings.
- [ ] AC7: refactor plans declare and map their own screens.
- [ ] AC8: the manifest at the plan head decides.
- [ ] AC9: not opted in means no change and Not applicable.
- [ ] AC10: Invalid configuration names every problem and stops.
- [ ] AC11: the BR12 matrix, with fail-before evidence.
- [ ] AC12: the parity suite fails when a surface drops the rules.
- [ ] AC13: no file change, no network, no new tool.
- [ ] AC14: the suites pass and the template stays not opted in.

---

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Exit 2 with no stdout | The document is outside the repository root, or more than one spec sits beside the plan | Pass `--repo-root`, or keep one spec in the folder |
| Every row reports Cannot check | The manifest does not conform | Run `mockup-manifest-verify.sh manifest <path>` and fix the problems |
| `CHECKED_CLEAN=false` | Uncommitted edits to the document, its spec, the design tree or `.ai-dev-workflow.yaml` | Commit or revert the document, spec or design tree change; revert a `.ai-dev-workflow.yaml` edit or move it to its own pull request; then re-run |

---

## Known Limitations

- The check cannot detect a screen the plan would change without mapping it;
  that remains the plan author's judgement (spec stage decision table note).
