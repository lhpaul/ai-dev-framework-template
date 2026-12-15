# Smoke Test Runbook: Design assets and living mockups — cite the design tree, copy only snapshots

**Feature**: Living design sources in the design-assets convention, the
snapshot-only copy step, backlog capture of living sources, discovery order
and fidelity steps by reference kind (#2210)
**Spec**: [1_2210-design-assets-mockup-framework_specs.md](../../specs/developments/20261215094118_2210-design-assets-mockup-framework/1_2210-design-assets-mockup-framework_specs.md)
**Plan**: [2_2210-design-assets-mockup-framework_implementation-plan.md](../../specs/developments/20261215094118_2210-design-assets-mockup-framework/2_2210-design-assets-mockup-framework_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch, with Bash,
  `git` and the repository's `node_modules` (for `markdownlint-cli2`).
- [ ] `T` exported as the absolute path of this checkout
  (`export T="$(git rev-parse --show-toplevel)"`).
- [ ] A scratch directory from `mktemp -d` for the disposable repository in
  Step 5. Never opt this repository in, and never open any
  `.ai-dev-workflow.local.*` file.

No application is started: the template has no interface. No design
references exist for this item (the issue has no `## Design assets` section
and the development folder has no `assets/`), so this runbook has no
design-fidelity step. The template is not opted in to the HTML Mockup
Framework, so this runbook has no declared-state step.

---

## Test Data

| Item | Value |
| --- | --- |
| Convention | `docs/workflow/development-workflow/design-assets.md` (`DA` below) |
| Scaffold mockup | `template/design-scaffold/design/mockups/example-app` (screen `sign-in`, state `invalid`) |
| Manifest check | `bash "$T/scripts/development-workflow/mockup-manifest-verify.sh" manifest <manifest-path>` |
| Binding sentences | B1 to B4 in the plan's P3 |
| Base revision | `545847e4` (plan start) |

---

## Smoke Test Steps

### Step 1: Storage modes, migration rule and citation rule

**Maps to**: AC1, AC4

1. Read `DA` "Storage layout", "Migration rule" and "Citing a living design
   source".
2. Confirm the three display labels Tracker attachment, Development folder
   copy and Living design source appear, the living mode is identified by a
   repository path and called referenced, never copied.
3. Confirm the migration rule applies to snapshots only and states why a
   living source is skipped (a frozen copy drifts silently; no version pin or
   drift check).
4. Confirm the citation rule: with a conforming manifest, the mockup folder
   path plus screen id (and state id when one state is meant), never page or
   image file names; file names or paths below the folder only without one.

**Expected result**: Every item above is present in `DA` and agrees with the
spec's BR1, BR3, BR4 and BR5.

### Step 2: Classification of six example references

**Maps to**: AC2

Using only `DA`'s classification table, classify each reference and record
the row reached:

| Reference | Expected row |
| --- | --- |
| A committed mockup folder with a conforming manifest | 1 |
| A committed HTML file with no manifest | 2 |
| An uncommitted local mockup in the working copy | 3 |
| A mockup committed in another repository | 4 |
| A hosted page link | 5 |
| A chat screenshot | 6 |

Then confirm `DA` says a reference waiting for the human's answer never blocks
item creation, is never copied or used as a baseline, goes under the spec's
Open Questions at the spec stage, and that an uncommitted file answered "will
be committed" stays waiting until a stage finds it committed.

**Expected result**: Each reference reaches the expected row and the waiting
rules are stated.

### Step 3: Issue-body template

**Maps to**: AC3

1. Read `DA` "Issue-body template".
2. Fill it for a living source (`design/mockups/example-app`, screen
   `sign-in`, state `invalid`) and for a tracker screenshot.

**Expected result**: The template has a place for the repository path and ids
with the note "cited, never copied", and still has tracker attachments,
staged local paths and the development-folder copy.

### Step 4: Discovery order, heads and conflicts

**Maps to**: AC5

1. Read `DA` "Discovery order (agents)".
2. Confirm the discovery steps are those of the spec's BR8, in that order.
3. Confirm living sources are read at the head the stage works on (branch
   under test for smoke, merged base for post-merge QA) and the assets folder
   holds snapshots only.
4. Confirm a living source missing at that head leads to one question, never
   an older copy, except a state declared in an opted-in repository, which
   the #2209 reference check decides; and that conflicts follow BR9.

**Expected result**: All four points hold.

### Step 5: Spec-stage copy step walkthrough

**Maps to**: AC6, AC7

1. Confirm B1 appears in Protocol 01 Step 3's development-folder sub-bullet
   and in `.claude/agents/product-manager.md`,
   `.cursor/agents/product-manager.md` and
   `.codex/skills/workflow-spec-writer/SKILL.md` (flattened-text check, plan
   T3).
2. In the scratch directory, `git init` a repository `R`, copy
   `$T/template/design-scaffold/design/` to `R/design/` and commit it.
3. Run the manifest check on `R/design/mockups/example-app/mockup-manifest.js`
   with `--repo-root R`; it answers Conforms.
4. Write a work item design-assets section naming one tracker screenshot
   (`login.png`, a file outside `R`) and the living source
   `design/mockups/example-app`, screen `sign-in`, state `invalid`.
5. Follow Protocol 01 Step 3 and `DA` to create
   `R/docs/specs/developments/20260101000000_9-x/` and its `assets/` folder.
6. List `assets/` and read the location note.

**Expected result**: `assets/` holds only `login.png`; the location note still
names `design/mockups/example-app` with `sign-in` and `invalid`. Protocol 01
changed by one sentence only (`git diff 545847e4 -- <Protocol 01>`).

### Step 6: Backlog capture

**Maps to**: AC8

1. Read Protocol 00 Step 2b and its Step 4 report bullet.
2. Confirm B2 appears in Protocol 00, `.claude/commands/add-backlog-item.md`,
   `.cursor/commands/add-backlog-item.md` and
   `.agents/skills/add-backlog-item/SKILL.md`.

**Expected result**: A living source is recorded by path and ids and never
uploaded; snapshots are attached or staged as before; the report names which
references were living and which were snapshots.

### Step 7: Fidelity steps by kind

**Maps to**: AC9, AC10

1. Read `DA` "Lightweight fidelity checks" and walk each case:

   | Reference | Expected step |
   | --- | --- |
   | Tracker screenshot | A fidelity step naming the asset |
   | State the spec declares, opted-in repository | Declared-state step only |
   | Undeclared screen of an opted-in mockup with a conforming manifest | No step |
   | Undeclared state of a declared screen, same mockup | No step |
   | Living HTML file in a repository that is not opted in | A fidelity step naming its path |

2. Confirm B3 appears in Protocol 02 Step 4 and the three plan-writer
   surfaces, and B4 in Protocol 04 §1 and both smoke-tester agents.
3. Confirm the runbook template's fidelity step can name a snapshot or a
   living source.
4. Confirm `DA` still says fidelity is lightweight, not visual regression,
   and that design-reviewer is not the primary fidelity gate.
5. `git diff 545847e4 -- docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md`
   is empty, and the Protocol 04 diff touches no line under §3b.

**Expected result**: Each case reaches the expected step; every check passes.

### Step 8: No surface copies a living source

**Maps to**: AC11

1. Re-run the plan's V2 and V3 searches and compare their file lists with
   the plan's Surface consistency matrix; classify any new file.
2. Run the plan's T3 copy-instruction search and read every hit.

**Expected result**: No hit tells an agent to copy a living design source;
every restating passage matches `DA` or points to it.

### Step 9: Unchanged paths and scope

**Maps to**: AC12, AC13

1. Walk a work item whose references are all chat screenshots through `DA`:
   row 6, attach at capture, copy at the development-folder step, one
   fidelity step each — the same as before this change.
2. Confirm `DA` says recording a living source does not opt a repository in.
3. `git diff --name-only origin/develop...HEAD` lists nothing under
   `scripts/development-workflow/`, and neither `REVIEW.md`, Protocol 91 nor
   `mockup-framework.md`.
4. Run the markdown lint commands from `AGENTS.md` on the changed files and
   `bash scripts/development-workflow/changelog-fragments.sh validate`.
5. Run both parity suites and every suite the selector picks (plan T1).

**Expected result**: Snapshot-only behavior is unchanged; scope checks are
empty; lints and suites pass.

### Last Step: Validate

- Verify every assertion in the checklist below is met.
- Remove the scratch directory.

---

## Assertions Checklist

- [ ] AC1: three storage modes by display label; living mode referenced,
  never copied; migration rule excludes it, with the reason.
- [ ] AC2: classification table with six rows in order; the six examples
  reach rows 1 to 6; waiting rules stated.
- [ ] AC3: issue-body template expresses a living source by path and ids.
- [ ] AC4: manifest ids over file names.
- [ ] AC5: six-step discovery order, current-head reading, missing-source
  and conflict rules.
- [ ] AC6: Protocol 01 and the spec-writer surfaces copy snapshots only (B1).
- [ ] AC7: walkthrough leaves only the screenshot in `assets/`.
- [ ] AC8: capture records living sources by path and ids without upload.
- [ ] AC9: four ordered fidelity cases; template names an asset or a living
  source.
- [ ] AC10: lightweight posture kept; §3b and Protocol 91 unchanged.
- [ ] AC11: no instruction to copy a living source anywhere.
- [ ] AC12: snapshot-only items unchanged; no implicit opt-in.
- [ ] AC13: scope exclusions hold; lints and suites pass.

---

## Seed Data Reference

None. Step 5 builds its own disposable repository from
`template/design-scaffold/`.

---

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| A binding sentence is not found | Line wrapping in the file | Use the flattened-text check from plan T3 |
| A parity suite fails on order | A token such as `chrome=off` or `design-reference-check.sh plan` was added to an edited paragraph | Remove it from that paragraph (plan R2) |

---

## Known Limitations

- Steps 1 to 4 and 7 are reading checks of prose; no tool decides them.
