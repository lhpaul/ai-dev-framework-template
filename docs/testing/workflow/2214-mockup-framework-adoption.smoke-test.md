# Smoke Test Runbook: Mockup framework — adopt the framework in an existing repository

**Feature**: The adoption section of the framework reference and its helper `design-adoption.sh` (#2214)
**Spec**: [1_2214-mockup-framework-adoption_specs.md](../../specs/developments/20261217111849_2214-mockup-framework-adoption/1_2214-mockup-framework-adoption_specs.md)
**Plan**: [2_2214-mockup-framework-adoption_implementation-plan.md](../../specs/developments/20261217111849_2214-mockup-framework-adoption/2_2214-mockup-framework-adoption_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch, with Bash,
  zsh, `git`, `python3` 3.9 or later and the repository's `node_modules`.
- [ ] `T` exported as that checkout's absolute path
  (`export T="$(git rev-parse --show-toplevel)"`).
- [ ] A scratch folder from `mktemp -d`. Every repository below is created
  there. Never run adoption on this repository or on a real project, and never
  open a `.ai-dev-workflow.local.*` file.
- [ ] Network access to GitHub, or a local clone of the template that has its
  version tags, named as the template source.

No application is started. No design references exist for this item, and the
template is not opted in to the framework, so the runbook has no fidelity step
and no declared-state step.

---

## Test Data

| Item | Value |
| --- | --- |
| Section (`S`) | "Adopting the framework in an existing repository" in `docs/workflow/development-workflow/mockup-framework.md` |
| Consumer repository | `git init`; copy `docs/workflow/` and `scripts/development-workflow/` from `$T`; a block-style `.ai-dev-workflow.yaml` with `schema_version: 2` and `template.last_synced_version: "v0.54.0"`; commit |
| Conforming tree | `template/design-scaffold/design` from `$T`, copied to `design/` |
| Bad manifests | `object-literal.js`, `function-wrapper.js` and `several-problems.js` from `scripts/development-workflow/tests/fixtures/mockup-manifest-verify/invalid-examples/`, each copied as `design/mockups/<app>/mockup-manifest.js` |
| Unchanged check | `git status --porcelain` prints nothing, unless the step names files |

"Follow `S`" means an agent follows the section and the tester answers its
questions.

---

## Smoke Test Steps

### Step 1: The section and its pointers

**Maps to**: AC1, AC2, AC3

1. Read `S`. Confirm it says when to use it, its steps, both resolution tables
   and the spec's outcome and viewer labels.
2. Confirm it links to "Choosing the home and kind" and repeats no option or
   consequence.
3. Open the adoption pointers in setup's "What each outcome reports" and the
   sentence in the three sync-template files. Confirm each links to `S` and the
   sync sentence runs no check and asks nothing.
4. Confirm the reference has no Forthcoming entry for adoption, and that the
   reference and `design-assets.md` say citing a tree in another repository is
   not supported yet, without naming #2214 as its follow-up.
5. Confirm the diff adds no command, skill or agent.

**Expected result**: Every item is confirmed.

### Step 2: Adopt a conforming repository

**Maps to**: AC4, AC9, AC12

1. In a consumer repository with the conforming tree, follow `S` and stop after
   the report. Confirm the outcome is Declined and nothing changed.
2. Run again with home Product repository, kind Reproduction, type Monorepo
   apps, and approve.
3. Compare the configuration with its committed version.

**Expected result**: The outcome is Adopted, although the manifest declares
Design intent. Only the `design` block was added, no file under `design/`
changed, the opt-in check reports the chosen values and the tree check answers
Conforms.

### Step 3: What the comparison reports

**Maps to**: AC5, AC6, AC7, AC8

1. In a new consumer repository use the bad manifests, delete
   `design/mockups/README.md`, edit a sentence inside the Framework section of
   `design/README.md`, add `design/drafts/page.html`, link
   `design/linked` to a folder outside the repository, and add a Git submodule
   at `design/external`. Commit.
2. Follow `S` to the report.
3. Confirm the report is grouped: one heading per manifest with its rules under
   it, then the other pending differences by rule, then the layout differences
   by rule. It is not a flat list, and every entry says what was found, what
   was expected and how to correct it.
4. Confirm every problem of `several-problems.js` is listed with what was
   found, what was expected and a correction.
5. Answer that `design/drafts` and `design/linked` are not mockups. Confirm
   both leave the report and the submodule stays.
6. Move everything under `design/` to the repository root, commit, and repeat
   with `.` as design root. Confirm the submodule, the link and the page outside `mockups/` are
   neither asked about nor reported.

**Expected result**: As stated in each action. The missing README and the
edited section are layout differences.

### Step 4: Pending differences, then corrected

**Maps to**: AC10, AC11

1. In a consumer repository with only the bad manifests, finish the run.
   Confirm the outcome is Pending differences, there is no block and the
   manifests did not change.
2. Replace the bad manifests with conforming ones, commit and run again.
   Confirm Adopted.
3. In another repository name `ui/design` as design root. Confirm the block
   holds it. Then try a root under a file, a root under a symbolic link with
   nothing there, and a submodule. Confirm each is asked again.
4. Remove the configuration file, commit and run. Confirm one is created with
   the block.

**Expected result**: As stated in each action.

### Step 5: No design tree, and running again

**Maps to**: AC13, AC14, AC23

1. In a consumer repository with no `design/`, accept the starter tree. Confirm
   Adopted and Conforms.
2. In another one, refuse it. Confirm Adopted and No mockups found. Commit and
   run again: no root, home or kind is asked, the starter tree is offered, and
   refusing it ends as Already adopted with nothing changed.
3. Run once more and accept it. Confirm Already adopted, Conforms and an
   unchanged block.
4. Run again and stop at the repository type question. Confirm the comparison
   and exit check still run.
5. Run with a disposable template source whose version lacks the scaffold's
   `tokens.json`. Confirm the starter tree is not offered, the viewer result is
   Not available and the run can end as Adopted.

**Expected result**: As stated in each action.

### Step 6: Another repository, and the repository type

**Maps to**: AC15, AC16

1. With a tree present, answer that the tree does not live here. Confirm no
   kind question, no change, the outcome Recorded for another repository, the
   note that the tree is still here, and the workflow hub limit.
2. Confirm type Single app, then answer home Knowledge repository. Confirm the
   agent says it uses Knowledge repo and compares again before the summary.
3. Confirm type Knowledge repo, then answer home Product repository. Confirm
   the type is asked again with the other two options.
4. At a summary with home Knowledge repository, correct the home to Product
   repository. Confirm the type is asked again.

**Expected result**: As stated in each action.

### Step 7: Install or update the viewer

**Maps to**: AC17, AC18, AC19, AC20, AC21, AC22

1. With the published template as source, delete both viewer files from a
   conforming tree, commit, run and accept. Confirm the report shows the missing
   stylesheet as a pending difference, the summary says the block is written
   only if it is resolved, and the run ends as Adopted and Installed with only
   the two files and the configuration changed. Repeat with a bad manifest present:
   Installed, with Pending differences.
2. With a disposable template source that has two versions, start from the
   earlier viewer and accept. Confirm Updated.
3. Edit one viewer file; then, separately, delete one; then make the shared
   folder a symbolic link. Confirm no offer each time, unchanged bytes and
   Project's own, not changed.
4. Remove the recorded version, then record `v99.0.0`. Confirm Not available
   both times and that the run can end as Adopted.
5. Start again from the earlier viewer, with a named template version whose
   `viewer.css` gives a token another value in `:root`. Accept and confirm Not changed (restored) and the original bytes.
6. At the summary, correct the design root to a second tree with its own
   viewer. Confirm the report and offer are for the second tree and nothing is
   written in the first.

**Expected result**: As stated in each action.

### Step 8: Start checks

**Maps to**: AC24

1. Run the start snippet of `S` under Bash and zsh in `$T` (read-only), in a
   consumer repository without the verify script, and with these
   configurations: unparseable, `{schema_version: 2}`, a symbolic link, and a
   block with an invalid home and kind.

**Expected result**: Both shells agree. The outcomes are Not offered, Not run
(framework not available), Not run (configuration unreadable) three times with
three different corrections, and Not run (design block invalid) naming both
problems. Nothing changes.

### Step 9: Safety of the write

**Maps to**: AC25, AC26, AC27, AC28

1. Run `bash "$T/scripts/development-workflow/tests/test-design-adoption-apply.sh"`
   and read the lines for uncommitted changes, a changed configuration, a new
   symbolic link, a new Git submodule, a failed write, a check that cannot run, a stopped run and a
   tree check that fails after the block is written.
2. By hand, edit the configuration between the summary and the approval.
   Confirm Not completed and that only your edit remains.

**Expected result**: The suite passes and each named case is present.

### Step 10: Regression

**Maps to**: AC29

1. Run `test-design-adoption-compare.sh`, the suites
   `select-test-suites.sh` selects for the change, and
   `test-check-sync-manifest-coverage.sh`.
2. List the changed files against `origin/develop`.

**Expected result**: Every suite passes. No file under `.github/`, no reviewer
configuration, no checkpoint policy and not `.ai-dev-workflow.yaml` changed.

### Last Step: Validate & Shut Down

- Verify the checklist below.
- Remove the scratch folder created for this run.

---

## Assertions Checklist

- [ ] AC1 to AC3: one section, one copy of the questions, every pointer updated
- [ ] AC4 to AC8: read-only, complete and grouped comparison
- [ ] AC9 to AC14: the block is written only when it should be, and a run can be repeated
- [ ] AC15, AC16: another repository, and the repository type rules
- [ ] AC17 to AC23: viewer and starter tree, or nothing when not available
- [ ] AC24: start checks end before any question
- [ ] AC25 to AC28: nothing half-written is left
- [ ] AC29: no regression and no protected file changed

---

## Seed Data Reference

None. Each step builds its own repository from Test Data.

---

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Not available for the viewer | No network, or the recorded version is not a published tag | Check the version; use a local template source |
| Not completed right after approval | The configuration or a viewer file has uncommitted changes | Commit or revert them, then run again |
| The submodule cannot be added from a local path | Git blocks the file protocol by default | Pass `-c protocol.file.allow=always` to that one command |

---

## Known Limitations

- The published versions with a viewer hold identical files at plan time, so
  Updated is shown with a disposable template source.
- An unreadable folder cannot be shown when the tester runs as root.
