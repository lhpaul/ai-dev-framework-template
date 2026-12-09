# Smoke Test Runbook: Project setup design bootstrap

**Feature**: Optional design step in project setup, with the home and kind
decision (#2208)
**Spec**: [1_2208-setup-design-bootstrap_specs.md](../../specs/developments/20261203123607_2208-setup-design-bootstrap/1_2208-setup-design-bootstrap_specs.md)
**Plan**: [2_2208-setup-design-bootstrap_implementation-plan.md](../../specs/developments/20261203123607_2208-setup-design-bootstrap/2_2208-setup-design-bootstrap_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch, with
  `python3`, `bash` and `zsh` available.
- [ ] A scratch directory from `mktemp -d` for each disposable project. In
  this repository, run only the read-only start snippet and opt-in check of
  Step 1; never run any other setup step against this repository's real
  `.ai-dev-workflow.yaml` or any `.ai-dev-workflow.local.*` file.
- [ ] For Step 13: read access to the vault standard
  `40 - Conocimiento/Estándares/HTML Mockup Framework.md`.

A **disposable project** is a scratch directory holding a copy of this
repository's tracked files (`git archive HEAD | tar -x -C <dir>`), then
`git init`, one commit, and `git remote add origin
git@github.com:example-org/new-product.git`. It keeps the inherited
`.ai-dev-workflow.yaml`, as a project created from the template does.

Run every shell snippet of the design step that a step reaches (Step 8.5
start snippet and answers check, Step 10.6 write and verification snippets)
once with `bash` and once with `zsh`, and confirm the output is the same
apart from temporary paths. Step 4 reaches all four snippets; Steps 2 and 11
reach only the start snippet. The Step 10.6 write snippet runs evaluation
point 3 (rows 2, 3 and 7, and the design root tests) before it writes
anything.

No application is started. No design assets exist for this item (no
`## Design assets` section in #2208 and no `assets/` folder in the
development folder), so this runbook has no design-fidelity step.

---

## Test Data

| Item | Value |
| --- | --- |
| Setup protocol | `docs/workflow/setup/protocol.md` (Steps 8.5, 9, 10.6, 11, 12) |
| Question copy | `docs/workflow/development-workflow/mockup-framework.md#choosing-the-home-and-kind` |
| Opt-in check | `bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_design_opt_in "$PWD"'` |
| Tree check | `bash scripts/development-workflow/mockup-manifest-verify.sh tree --repo-root <dir>` |
| Scaffold | `template/design-scaffold/design/` |
| Product name used | `Acme Portal` |
| App names used | `web`, `admin` |

---

## Smoke Test Steps

### Step 1: The template repository is not offered the step

**Maps to**: AC11

1. In this repository's checkout, run the Step 8.5 start snippet.
2. Run the opt-in check here.
3. In a disposable project, re-point the origin with `git remote set-url
   origin https://github.com/LHPaul/AI-Dev-Framework-Template.git` and run
   the start snippet.

**Expected result**: `DESIGN_STEP_START=not_offered` in 1 and 3 (the
template's own repository in another letter case is still the template); the
opt-in check reports `DESIGN_OPT_IN=not_opted_in`. The step text says it
never runs in the template repository itself, and the Not offered report
tells a new project whose `origin` still points at the template to re-point
it.

### Step 2: A project created from the template is offered the step

**Maps to**: AC1, AC11

1. Create a disposable project and run the start snippet there.
2. Read Step 8.5 in the protocol.

**Expected result**: `DESIGN_STEP_START=awaiting_answers`. Step 8.5 sits after
the repository mode and layout questions (Steps 0 and 3) and before the
approval gate (Step 9), and says it is optional.

### Step 3: No UI, then UI and decline

**Maps to**: AC2, AC3

1. In a disposable project, follow the protocol answering "no" to UI. Record
   `git status --porcelain` after the run.
2. Repeat in a fresh disposable project answering "not sure".
3. Repeat answering "yes" to UI and "no" to setting up mockups now; then
   again, answering yes to everything and dropping the design step at the
   approval gate.
4. Compare each run's files with a run of setup that skips Step 8.5
   entirely.

**Expected result**: no `design/` folder, no `design` key, opt-in check
reports Not opted in; outcomes Skipped (no UI), Skipped (no UI), Declined,
Declined; the only differences from the run without the step are the design
outcome lines in the summary and PR description. The outcome table in Step
8.5 lists the spec's eight rows in order with their display labels and says
only Set up changes design files or configuration.

### Step 4: Home here, Design intent, Monorepo apps

**Maps to**: AC4, AC10, AC12, AC13, AC14, AC17

1. In a disposable project with Step 3 answered "monorepo", answer: UI yes,
   set up now yes, home Product repository, lives here yes, keep `design/`,
   kind Design intent, type Monorepo apps, apps `web` and `admin`.
2. Check the questions shown: the home and kind options and consequences
   come from the linked section, not from Step 8.5 text.
3. Approve the summary and complete Step 10.6.
4. Run the opt-in check and the tree check. Compare the Framework sections of
   both READMEs with the scaffold (`diff` between the
   `TEMPLATE-OWNED-START` and `TEMPLATE-OWNED-END` markers).
5. Run `git diff .ai-dev-workflow.yaml`.

**Expected result**: Opted in with `design/`, Product repository, Design
intent; tree check Conforms. `design/mockups/example-app/` present, no Single
app files in `design/mockups/`. Framework sections byte-identical; Project
sections name Acme Portal, Monorepo apps, Product repository, Design intent,
`web`, `admin`. The configuration diff shows only added lines: the comment
and the `design` block without `root`. The home question offers exactly
Knowledge repository and Product repository and says the same tree is never
kept in both; the kind question states author and source, token source,
which source wins, and lifetime for each option. Summary and PR description
show Set up, home, kind, repository type and created files.

### Step 5: Single app

**Maps to**: AC5

1. Repeat Step 4 with type Single app and no app names.

**Expected result**: `design/mockups/index.html`,
`design/mockups/mockup-manifest.js` and `design/mockups/exports/` present; no
`design/mockups/example-app/`; the page links `shared/viewer.css` and
`shared/viewer.js`. Opted in; tree check Conforms.

### Step 6: Reproduction

**Maps to**: AC6, AC15

1. Repeat Step 4 with kind Reproduction.
2. Read the Step 12 bootstrap checklist shown.

**Expected result**: block has `kind: reproduction`; same scaffold copied;
Step 12 shows the reproduction items after "Setup provides no reproduction
tooling". For a Design intent run (Step 4) the reproduction items are not
shown.

### Step 7: Home in another repository

**Maps to**: AC7

1. In a disposable project answer UI yes, set up now yes, home Knowledge
   repository, lives here no, home repository `example-org/specs`.

**Expected result**: no kind question; no `design/`, no `design` key;
summary and PR description show Recorded for another repository, Knowledge
repository, `example-org/specs`, and the instruction to run the design step
there (project setup for a new repository, adoption #2214 for an existing
one).

### Step 8: Something is already present

**Maps to**: AC8

1. Disposable project with a valid `design` block appended: run the step.
2. Same with `design:` followed by `  home: both`.
3. Same with no block and an empty `design/` folder; then with a file named
   `design`.
4. Fresh project: answer through to the root question and name `docs`.
5. Record `git status --porcelain` and file hashes before and after each run.

**Expected result**: 1 to 3 ask no design question; 4 stops as soon as `docs`
is named; every run shows Already present with a pointer to #2214 and changes
no file or block.

### Step 9: The scaffold is not available

**Maps to**: AC9

1. Disposable project with `template/design-scaffold/` removed; answer as in
   Step 4.
2. Fresh project with only
   `template/design-scaffold/design/mockups/shared/viewer.js` removed.

**Expected result**: both show Not set up (scaffold unavailable) with the
reference's "Starting from the scaffold" section and scaffold link; no
`design/`, no `design` key.

### Step 10: Configuration created or absent

**Maps to**: AC10

1. Disposable project with `.ai-dev-workflow.yaml` deleted and no integrations
   chosen; answer as in Step 4.
2. Disposable project with `.ai-dev-workflow.yaml` deleted; choose an
   integration in Step 7 so setup generates the file in this run; answer as
   in Step 4.

**Expected result**: 1 creates `.ai-dev-workflow.yaml` holding
`schema_version: 2` and the block, and Step 9 listed it; 2 has the block in
the generated file. Both: Opted in, Conforms.

### Step 11: Unparseable configuration, or not in block style

**Maps to**: AC20, plan P4 (approved deviation from the spec's row 2)

1. Disposable project whose `.ai-dev-workflow.yaml` has `review: [unclosed`
   appended; run the step.
2. Disposable project whose `.ai-dev-workflow.yaml` ends with a `...` line;
   then one that starts with a `---` line; run the step in each.
3. Disposable project whose `.ai-dev-workflow.yaml` is the one-line flow
   mapping `{schema_version: 2}`; then one that is a comment line followed by
   `{"schema_version": 2, "review": {"on_draft": {"github": ["pr-agent"]}}}`;
   record each file's hash and run the step in each.

**Expected result**: in every case the start snippet reports `config_unreadable`; no design
question; outcome Not set up (configuration unreadable) with the instruction
to repair the configuration (for case 3, the instruction is to rewrite it in
block style and run setup again); the file and the design files are
unchanged (for case 3, the file hash is the same before and after, and the
opt-in check on the original file still reports Not opted in).

### Step 12: Named design root, invalid roots, no valid answer

**Maps to**: AC21

1. Disposable project: answer as in Step 4 but name the root `ui/design`.
2. Fresh project: name `/tmp/design`, then `../design`, then `ui/design`.
3. Fresh project: name `/tmp/design` and stop answering.
4. Fresh project with `ln -s "$(mktemp -d)" ui` (a symlink pointing outside
   the project): name `ui/design`, then `app/design`.
5. Fresh project (plan Risks, P8 path validation aligned with the opt-in
   check): run the answers check with each of `C:design`, `c:\design`,
   `..\outside`, `ui\..\..\x`, `\\server\share`, an empty answer, a
   blank answer, `./` and an answer holding a tab; then with `ui\design`.
   Run the Step 10.6 write snippet with `DESIGN_ROOT_PATH` set to
   `..\outside`.
6. Fresh project, in Bash and in zsh: name `-x`, a root that begins with a
   hyphen. Run the answers check, the Step 10.6 write snippet and the
   verification snippet.
7. Fresh projects, in Bash and in zsh, with the named root `ui/design`
   (plan rule 6: the default root is tested at all three points):
   (a) run the start snippet, then `mkdir design`, then the answers check and
   the write snippet; (b) run the answers check, then create a file named
   `design`, then the write snippet; (c) with `design` a dangling symlink,
   run the answers check and the write snippet.

**Expected result**: 1 creates `ui/design/` and a block with
`root: "ui/design"`; opt-in check reports Opted in with that root; tree check
Conforms. 2 asks again twice, then proceeds as in 1. 3 shows Declined and
changes nothing. 4 asks again for `ui/design` and writes nothing through the
symlink (the target folder stays empty), then proceeds with `app/design`.
5: every answer in the first list is asked again at the question
(`DESIGN_ANSWERS_CHECK=ask_again`, naming an absolute path, a `..` segment,
an empty answer, the repository root or a control character), as the opt-in
check would reject it; `ui\design` is accepted as `ui/design`; the write
snippet with `..\outside` writes nothing and reports Not set up (scaffold
unavailable) naming the containment check. 6: the answers check reports
`DESIGN_ANSWERS_CHECK=ready` with `DESIGN_ROOT_PATH=-x`; the write snippet
reports `DESIGN_WRITE=done`; the verification snippet reports
`DESIGN_STEP_OUTCOME=set_up`; `-x/` holds the eight scaffold files; the
block has `root: "-x"`; the opt-in check reports Opted in with
`DESIGN_ROOT=-x`; the tree check Conforms. No command reads the root as an
option. 7: (a) the start snippet reports `awaiting_answers`; the answers check
and the write snippet report Already present with
`DESIGN_DETAIL=something already exists at design`. (b) The answers check
reports `ready`; the write snippet reports
`DESIGN_STEP_OUTCOME=already_present` with the same detail. (c) Both report
Already present. In every case nothing is written: `git status` shows only
what the case created, and no `ui/` exists.

### Step 13: Rollback, checklist mapping and records

**Maps to**: AC15, AC16, AC17, AC18, AC19

1. Disposable project: answer as in Step 4, then before Step 10.6 make
   `.ai-dev-workflow.yaml` read-only (`chmod a-w`) and run Step 10.6. P7
   writes over the file in place, so the write fails at open.
2. Disposable project with `.ai-dev-workflow.yaml` set to mode 664: record
   its hash and answer as in Step 4. Run Step 10.6 by hand and pause right
   after P7's write. Replace the file with its first 7 bytes to simulate a
   partial write, and delete one scaffold file under `design/` so the tree
   check fails. Then let P9 run. Repeat, but this time empty the file and
   make it read-only (`chmod a-w`) before P9 runs.
3. Disposable project with an empty folder `ui/` made read-only
   (`chmod a-w ui`): record the hash and mode of `.ai-dev-workflow.yaml`,
   answer as in Step 4 with the named root `ui/design`, and run Step 10.6.
   Copying the tree into `ui/design` fails before P7. Afterwards run
   `chmod u+w ui`.
4. Disposable project with `.ai-dev-workflow.yaml` deleted and no
   integrations chosen; answer as in Step 4. Run the Step 10.6 write snippet,
   and before the verification snippet delete one scaffold file under
   `design/` so the tree check fails. Then run the verification snippet.
   Repeat, but this time also make the project folder read-only
   (`chmod a-w .`) before the verification snippet, so the created file
   cannot be deleted; afterwards run `chmod u+w .`.
5. Tree-removal failure (plan Risks, P9): disposable project; record the
   hash of `.ai-dev-workflow.yaml`; answer as in Step 4 and run the write
   snippet. Before the verification snippet, delete `design/tokens.json` and
   make `design/mockups/shared` read-only (`chmod a-w`). Run the
   verification snippet. Repeat with the named root `ui/design`, making
   `ui/design/mockups/example-app` read-only. Afterwards restore the write
   permission.
6. Compare the Step 12 checklist with the vault standard's Bootstrap
   checklist, item by item.
7. Read the reference's "Starting from the scaffold" and "Forthcoming"
   sections.
8. Run `git diff --stat origin/develop` on the implementation branch and the
   regression suites named in the plan's Testing Strategy.
9. Read the implementation PR description.

**Expected result**: 1 ends with no `design/` and an unchanged configuration,
showing Not set up (scaffold unavailable) with the failing command (plan P9). 2: the
first run ends with the recorded hash and mode 664 restored from `orig`
and no `design/`; in the second the restore fails, so `design/` is kept
and the report gives both paths, `design/` and `orig`, which still holds
the original bytes (plan P9 rollback order, V18). 3: Not set up
(scaffold unavailable) naming the failed copy; `.ai-dev-workflow.yaml` has
the recorded hash and mode, there is no `ui/design`, and `ui/` is still
there (plan P9: the record taken before the copy). 4: Not set up (scaffold
unavailable) naming the tree check; `.ai-dev-workflow.yaml` and `design/`
are both gone, because the file did not exist before (plan P9); in the
repeat the file cannot be deleted, so `design/` is kept and the report gives
`design/` and the leftover file (`DESIGN_ROLLBACK=config_not_restored`). 5:
the configuration has the recorded hash and the opt-in check reports Not
opted in; the files that could not be deleted stay, and the report says so:
`DESIGN_ROLLBACK=tree_not_removed`, the design root path in
`DESIGN_LEFT_IN_PLACE`, the number of entries left and each file left
(`DESIGN_LEFT_FILE`); the same for `ui/design`. 6: every vault item appears
once with its class (done by setup, left for the team, Reproduction only, or
replaced by a template reference). 7: setup is linked; #2208 is no longer
forthcoming. 8: only the files in plan P1 changed; the suites pass. 9:
replacement text for "Bootstrap checklist" and "Where mockups live" is
present.

### Last Step: Validate & Shut Down

- Delete the scratch directories.
- Confirm this repository's `git status` shows no change made by the runbook.

---

## Checklist

- [ ] Steps 1 to 13 pass.
- [ ] Each snippet gave the same output under `bash` and `zsh`.
- [ ] No disposable-project change leaked into this repository.
