# Project setup: design bootstrap with home and kind decision — Implementation Plan

**Spec**: [1_2208-setup-design-bootstrap_specs.md](1_2208-setup-design-bootstrap_specs.md)
**Smoke test runbook**: [2208-setup-design-bootstrap.smoke-test.md](../../../testing/workflow/2208-setup-design-bootstrap.smoke-test.md)

---

## Summary

**Approach**: Add an optional design step to the project setup protocol
(`docs/workflow/setup/protocol.md`) as a question step before the approval
gate and a write step after file generation. The step resolves its outcome
from the spec's resolution table at the spec's three evaluation points. The
two checks that need no answer (rows 2 and 3) reuse the existing opt-in check
`workflow_design_opt_in`. Only the Set up outcome writes anything: it copies
the scaffold through a staging folder, keeps one repository-type layout,
fills the Project sections, writes the `design` block through a verified
copy of the configuration and verifies the result with the opt-in check and
the mockup tree check. The home and kind
questions are written once, in a new section of the framework reference,
where adoption (#2214) can link to them too. No script, workflow, reviewer
configuration, checkpoint policy or the template's own configuration changes.

**Estimated complexity**: M

**Rationale**: two documents change (about 250 new lines of protocol text and
one new reference section), plus a release-note fragment. The work is careful
wording of an eight-row outcome table, three shell snippets with a Bash/zsh
contract, and a disposable-project walkthrough of every outcome. No code path
changes.

**Dependencies**: #2211 and #2207, merged before the spec (spec Dependencies
section). The spec is merged on `develop` as `9ce0cab1` (V1). Implementation
Order step 1 re-checks on the implementation base that the scaffold, the
opt-in check and the tree check still exist; if any is missing, the
implementation stops and reports a blocked dependency.

**Template-Fit Check (Protocol 02 Step 0)**: re-run at plan time and passed.
The step is a stack-agnostic setup question set over the template's own
opt-in contract and scaffold; a project without UI is unaffected.

**Repository mode**: `mode` is absent from `.ai-dev-workflow.yaml`, so the mode
is `single_repo` and this repository owns the plan.

---

## Plan decisions

Each decision is stated here once; every other section refers to it by label.

- **P1 — Files.**

  | Path | Change |
  | --- | --- |
  | `docs/workflow/setup/protocol.md` | Overview line; new Step 8.5 (questions); Step 9, Step 11 and Step 12 additions; new Step 10.6 (write) |
  | `docs/workflow/development-workflow/mockup-framework.md` | New section "Choosing the home and kind" (P2); setup pointer in "Starting from the scaffold"; Forthcoming list without #2208 (AC16) |
  | `docs/testing/workflow/2208-setup-design-bootstrap.smoke-test.md` | Smoke runbook (this plan stage) |
  | `changelog.d/2208.added.setup-design-bootstrap.md` | Release-note fragment (Implementation Order step 8) |

  No other file changes. The setup wrappers (`.claude/agents/project-setup.md`,
  `.cursor/agents/project-setup.md`, `.cursor/commands/setup-project.md`,
  `.codex/skills/workflow-project-setup/SKILL.md`) only point to the protocol
  and restate no step (V7), so they stay unchanged.

- **P2 — The single copy of the questions (D4, BR7, AC12 to AC14).** A new
  section `## Choosing the home and kind` in `mockup-framework.md`, placed
  directly before `## Opting in`, holds the home question and the kind
  question with their option labels and consequences, worded as UX Rules
  requires. The existing Home and Kind tables keep the code values and
  one-line meanings; the new section links to them for the values instead of
  repeating the code values. The setup protocol links to the section's anchor
  `#choosing-the-home-and-kind` and does not restate any option or
  consequence. The section is written without setup-only wording (no step
  numbers, no outcome names), so #2214 can link to the same anchor. Reasons
  for this home rather than a new file: the reference is already the
  framework's canonical contract that setup (after this item) and adoption
  (#2214) both point teams to, and it is under the always-synced `docs/workflow/` tree (V6), so no sync
  manifest entry is needed (AC18).

- **P3 — Telling the template repository apart (BR14, row 1, AC11).** Row 1
  matches only when both hold: the versioned configuration declares
  `template.is_template: true` (read with `workflow_template_is_template`),
  and the GitHub repository of the `origin` remote, read with
  `workflow_github_repo_from_git_url`, is `lhpaul/ai-dev-framework-template`,
  the template's own repository that the reference already names in its
  scaffold link (V8). The comparison ignores letter case, because GitHub
  owner and repository names are case-insensitive and a remote typed in
  another case still names the template. A project created from the template keeps the
  inherited `is_template: true` but has its own remote, so it is offered the
  step; a checkout or worktree of the template itself is not. A project with
  no `origin` remote is not the template repository. The check needs no
  answer, as rows 1 to 3 require. A fork of the template under another owner
  is offered the step, and a plain clone whose `origin` still points at the
  template is not; Risks covers both.

- **P4 — Detecting rows 2 and 3 (evaluation points 1 to 3).** Both come from
  one call of `workflow_design_opt_in "$PWD"`:

  | Opt-in check output | Row |
  | --- | --- |
  | `DESIGN_OPT_IN=invalid` with a `DESIGN_PROBLEM=configuration:` line | 2, Not set up (configuration unreadable) |
  | `DESIGN_OPT_IN=invalid` with only `design`, `design.home`, `design.kind` or `design.root` problems | 3, Already present (invalid block) |
  | `DESIGN_OPT_IN=opted_in` | 3, Already present (valid block) |
  | `DESIGN_OPT_IN=not_opted_in` | Neither; then the design root path is tested |

  The design root path matches row 3 when anything exists there (`-e` or
  `-L`, so a broken symlink counts). The default `design/` is tested at every
  evaluation point; a named root is tested as soon as it is named and again at
  points 2 and 3. The check fails closed by contract when it cannot run (a
  `configuration` problem, so row 2), which keeps D7. A configuration that
  contains a YAML document marker (`---` or `...`) is also row 2, because the
  check's strict reader rejects document markers (V16); P7's append therefore
  never runs on such a file.

  **Approved deviation from the spec's row 2 (human decision, Luis,
  2026-12-04).** A configuration that is not in block style is also row 2,
  Not set up (configuration unreadable), and the file is not touched, even
  when the opt-in check can read it. The spec defines row 2 as a file that
  cannot be read or parsed; Luis explicitly approved widening it to this case
  so that setup never rewrites a configuration. The test needs no parser: the
  first line of the file that is neither blank nor a comment, after a
  byte-order mark and leading spaces are skipped, starts with `{` or `[`.
  That covers a one-line flow mapping with plain or quoted keys, which a
  plain append turns into invalid YAML (V17); a block-style file with a flow
  value on a later line is not affected. The test runs with the other row 2
  checks at evaluation points 1 and 3, before row 3, so a flow mapping that
  holds a `design` key is also row 2.

- **P5 — Scaffold completeness (row 7).** The scaffold is complete when every
  file tracked under `template/design-scaffold/design/` in the template is
  present in the project. The protocol lists the eight files by path (V3) and
  says the list is the scaffold's tracked file list, to be updated with the
  scaffold. Any missing file, or a non-regular file in its place, makes the
  outcome Not set up (scaffold unavailable). The write step re-checks the
  list (evaluation point 3), and the tree check after the write catches a
  file that is present but broken.

- **P6 — Layout and apps (BR10, Use Case 1 considerations, AC4, AC5).**
  Monorepo apps and Knowledge repo keep the scaffold's
  `mockups/example-app/` unchanged. Single app moves `index.html`,
  `mockup-manifest.js` and `exports/` from `mockups/example-app/` into
  `mockups/`, removes the empty `example-app/` folder, and rewrites the page's
  two `../shared/` links to `shared/` (as the mockups README Framework
  section already instructs) and its token comment `../../tokens.json` to
  `../tokens.json` (V4 lists all three). Setup creates no empty per-app folder,
  because git does not track an empty folder and the folder would vanish from
  the setup pull request. App names go only in the Project sections. Both
  layouts were built in a disposable repository at plan time and reported
  Opted in and Conforms (V5).

- **P7 — Writing the `design` block (BR3, BR5, AC10, AC21).** Rows 2 and 3
  have already ruled out any `design` key and any configuration not in block
  style (P4). P7 reuses the configuration record P9 took at its start (the
  temporary directory and `orig`); it does not capture the file again. It
  builds the new configuration in that directory, as a file named
  `.ai-dev-workflow.yaml` there: the
  original file with the block appended at the end as a new top-level key,
  after ensuring the file ends with a newline, with one comment line naming
  the setup step. It runs the opt-in check on that directory and continues
  only when the copy reports Opted in with the chosen values. Only then does
  it write the copy's content over the original file (`cat copy >
  .ai-dev-workflow.yaml`), which keeps the file's mode, and a read-only file
  fails at open with nothing written. Every other byte stays unchanged, so
  the comparison in AC10 is a plain diff that shows only added lines. The
  redirect empties the file before writing, so a write that fails after the
  open can leave it empty or partial; P9 restores it from `orig` (V18). If
  the copy does not report Opted in, or any command fails, the failure is a
  P9 write failure and the file ends with the original bytes, unless the
  restore also fails (P9). Setup never
  rewrites or reformats a configuration.

  `root` is written only for a named
  root other than `design/` (a named `design` or `design/` counts as the
  default), as a double-quoted JSON string produced by `python3 -c 'import
  json,sys; print(json.dumps(sys.argv[1]))'`, so any accepted path stays
  valid YAML. When no configuration file exists at evaluation point 3, setup
  creates one holding `schema_version: 2` and the block, and Step 9 lists it
  (BR5).

- **P8 — A named design root (AC21, BR15).** The answer is accepted when it
  is non-empty, is not absolute, has no `..` segment, has no control
  character, nothing exists at that path (`-e` or `-L`, as in P4; otherwise
  row 3 applies at once, so a symlink at the path itself is Already present),
  no existing component before the last is a symlink, and the resolved
  destination (`os.path.realpath` of the repository root joined with the
  answer) lies strictly inside the resolved repository root. The symlink and
  resolved-path tests stop an answer such as `ui/design`, where `ui` is a
  symlink pointing outside the repository, from passing the text tests and
  making P9 write outside the repository (V15). Anything else is asked again,
  and no valid answer after the person stops answering ends as Declined
  (BR15). Evaluation point 3 (P9) runs the same tests again immediately before
  the copy, because a symlink can appear between the answer and the write.
  There, something at the path is row 3 (Already present, spec evaluation
  point 3); a symlink component or a destination outside the repository is
  handled as a P9 write failure before any write: nothing is written and the
  outcome is Not set up (scaffold unavailable) naming the failed test. No
  question is asked again after approval. The opt-in check after the write is
  the final judge of the stored root.

- **P9 — Write order and rollback (Step 10.6, the partial-copy note).**
  Evaluation point 3 runs first. Before any step that can lead to a
  rollback, setup creates a temporary directory with `mktemp -d`, records
  there whether `.ai-dev-workflow.yaml` existed, and, when it existed, saves
  its bytes as `orig` (V18); P7 reuses this record. Setup then copies the scaffold into a staging
  folder from `mktemp -d`, applies the layout (P6) and fills the Project
  sections there, copies the staged tree to the design root, writes the
  configuration (P7), and runs the opt-in check and the tree check. If any command in
  this sequence fails, or the checks do not report Opted in and Conforms,
  setup rolls back in this order (V18), with cases 1 to 3 below:
  1. **Configuration first, from the record.** When the file existed, setup
     restores it whenever `cmp` shows it differs from `orig`, including
     after an empty or partial write, with `cat orig > .ai-dev-workflow.yaml`
     so the file keeps its mode, and then checks with `cmp` that it matches
     `orig`; a failure before P7 leaves the file identical, so nothing is
     written. When the file did not exist, setup deletes the file if one is
     there now, and checks that it is gone.
  2. **Tree only when the configuration is back.** Only when step 1's check
     passed does setup remove the design root it created in this run (row 3
     proved nothing was there before) and any empty parent folder it created
     for a named root, and remove the temporary directory with the record.
  3. **Otherwise, keep the tree.** When the configuration could not be
     returned to its recorded state (a failed restore, or a created file
     that could not be deleted), setup leaves the design tree and the
     temporary directory in place and reports both paths: the design root
     and `orig`, or the leftover `.ai-dev-workflow.yaml` when the file did
     not exist, so the person can finish by hand. A block is then never
     left without its tree.

  Setup reports Not set up (scaffold unavailable) with the failing command,
  so the repository is never left with a block and no tree (BR4) and, when
  the configuration is back, never with a tree and no block. A failure
  before the record exists (the containment re-check at evaluation point 3,
  P8, or creating the record itself with `mktemp -d` or `cp -p`) has written
  nothing: setup reports Not set up (scaffold unavailable) naming the
  command, with no rollback. The spec's outcome set has no separate write-failure outcome; this
  one is used because its meaning (nothing changed, the tree could not be
  started from the scaffold) is what the person sees, and the failing command
  names the cause. The staging folder is removed in every case, and the
  temporary directory with the record is removed once the checks passed or
  step 1's check passed; in case 3 it is kept.

- **P10 — Correcting an answer at the approval gate.** Step 9 lets the person
  correct a design answer. A correction re-runs evaluation point 2 on the full
  answer set before the summary is shown again, so a corrected home, root or
  kind cannot skip a row.

- **P11 — Bootstrap checklist (BR13, AC15).** Step 12 carries the vault
  standard's Bootstrap checklist as a table in the setup protocol, shown when
  the outcome is Set up. The mapping, item by item, is fixed here and the
  implementer copies it (**Binding enumeration**, because AC15 requires every
  item to be carried with its class):

  | # | Vault checklist item | Class | Setup protocol wording |
  | --- | --- | --- | --- |
  | 1 | Choose home | Done by setup | Home recorded in the `design` block |
  | 2 | Add `design/tokens.json` | Done by setup | Copied; replacing the example values is left for the team |
  | 3 | Add `design/README.md` with Framework and Project sections | Done by setup | Copied, Project section filled |
  | 4 | Add `mockups/<app>/` with viewer, `mockup-manifest.js`, `assets/` | Done by setup | Example mockup copied in the chosen layout; renaming it and adding the product's assets is left for the team |
  | 5 | Add `mockups/shared/viewer.js` and the full-bleed shell | Done by setup | `shared/viewer.js`, `shared/viewer.css` and the shell in the example page copied |
  | 6 | For responsive web, copy the shell from `RADAR/seia/design/mockups/web` | Replaced by template reference | The scaffold's example page and the reference's Viewer and shell section |
  | 7 | Verify drawers overlay the product and close by selection, button, scrim and `Escape` | Done by setup | The copied shell's drawers are covered by the template's viewer test suite (V14); checking again after changing the shell is left for the team |
  | 8 | Keep real screens only in `navigation`; variants in `screens[].states` | Left for the team | The verify script checks that navigation entries name existing screens (V14); whether a variant was modelled as a screen is the team's judgement |
  | 9 | Give every screen with states exactly one `initial: true` | Left for the team | The verify script checks it (V14) |
  | 10 | For responsive web, declare review viewports and inspect changed critical states at each | Left for the team | — |
  | 11 | Capture product screenshots with both drawers closed | Left for the team | Use the viewer's chrome-off mode |
  | 12 | Document `file://` open and optional HTTP serve | Done by setup | The mockups README Framework section documents both |
  | 13 | Add `ds-*` design-system screens | Left for the team | — |
  | 14 | Link specs to `#screen=` when UX changes | Left for the team | — |
  | 15 | Decide the kind | Done by setup | Kind recorded in the `design` block |
  | 16 to 24 | The nine reproduction items (capture twice, pin environment, pin data, scaffold from DOM, both gates, distinguishable references, file app defects, record unreachable states, CI audit) | Shown only for Reproduction, left for the team | Listed verbatim after the line "Setup provides no reproduction tooling" |

  Items 1 to 15 are the standard's general list and items 16 to 24 its
  reproduction list (V9).

---

## Verification Log

All commands run at `9ce0cab1` (`origin/develop`, spec merged) in the item
worktree, on 2026-12-03, except V13 (re-run), V17 and V18, which ran on
2026-12-04 at the plan revisions that introduced them, in disposable
repositories and directories.

| # | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Spec merged on the base | `git merge-base --is-ancestor 9ce0cab1 origin/develop`; `gh pr view 2273 --json state,mergeCommit` | Exit 0; PR #2273 `MERGED`, merge commit `9ce0cab1` |
| V2 | Setup protocol has no design step today | `grep -n -i 'design\|mockup' docs/workflow/setup/protocol.md` | One hit, line 187 (the Step 6 API-style row, "design conventions"); no design step, question or outcome |
| V3 | Scaffold tracked files | `git ls-files template/design-scaffold` | 8 files: `design/README.md`, `design/tokens.json`, `design/mockups/README.md`, `design/mockups/shared/viewer.js`, `design/mockups/shared/viewer.css`, `design/mockups/example-app/index.html`, `design/mockups/example-app/mockup-manifest.js`, `design/mockups/example-app/exports/overview.svg` (all under `template/design-scaffold/`) |
| V4 | Example page links | `grep -n 'href=\|src=\|\.\./' template/design-scaffold/design/mockups/example-app/index.html` | `../shared/viewer.css` (line 7), comment `../../tokens.json` (line 9), `../shared/viewer.js` (line 123), `./mockup-manifest.js` (line 124) |
| V5 | Layouts conform | Disposable `git init` repositories: scaffold copied as-is (per-app), re-laid as Single app per P6, and copied to `ui/design/` with `root: ui/design/`; then `workflow_design_opt_in` and `mockup-manifest-verify.sh tree` | All three: `DESIGN_OPT_IN=opted_in`, `TREE_RESULT=conforms`, `MANIFEST_COUNT=1`; Single app manifest at `design/mockups/mockup-manifest.js` |
| V6 | Sync treatment | `grep -n -A3 'path: docs/workflow/$' sync-manifest.yaml` | `docs/workflow/` glob `**/*` is always synced; the two changed docs and no new path need a manifest entry |
| V7 | Setup wrappers restate no step | `git grep -l 'setup/protocol.md' -- .claude .cursor .codex .agents`, then read each hit | Four wrappers (P1); each only points to the protocol |
| V8 | Template identity | `git remote get-url origin`; `grep -n 'tree/develop/template/design-scaffold' docs/workflow/development-workflow/mockup-framework.md`; `grep -n -A10 '^template:' .ai-dev-workflow.yaml` | Origin GitHub repo `lhpaul/ai-dev-framework-template`; the reference links `https://github.com/lhpaul/ai-dev-framework-template/tree/develop/template/design-scaffold/design`; `is_template: true`, `repository: ""` |
| V9 | Vault checklist items | `sed -n '/^## Bootstrap checklist/,/^---/p' "<vault>/40 - Conocimiento/Estándares/HTML Mockup Framework.md"` | 15 general items and 9 reproduction items (P11) |
| V10 | Opt-in output for rows 2 and 3 | `workflow_design_opt_in` on disposable repositories with invalid YAML, with `design: {home: both}`, and with no file | `invalid` + `DESIGN_PROBLEM=configuration: ...`; `invalid` + `design.home` and `design.kind` problems; `not_opted_in` |
| V11 | Helpers exist | `grep -n '^workflow_template_is_template()\|^workflow_github_repo_from_git_url()\|^workflow_design_opt_in()' scripts/development-workflow/workflow-lib.sh` | All three defined |
| V12 | Anchor consumers of the reference | `git grep -n 'mockup-framework.md#' -- ':!docs/specs'` | One: `scripts/development-workflow/README.md` links `#manifest`, which this plan does not touch |
| V13 | The Code Samples snippet under Bash and zsh (re-run on 2026-12-04 with the P4 not-block-style branch, same results) | Run with `bash` and `zsh` in this worktree and in disposable repositories: per-app opted in, invalid YAML, no file, and a copy of this repository's `.ai-dev-workflow.yaml` with origin `example-org/new-product`, then no origin, then origin `https://github.com/LHPaul/AI-Dev-Framework-Template.git` | Same output in both shells: `not_offered`, `already_present`, `config_unreadable`, `awaiting_answers`, `awaiting_answers`, `awaiting_answers`, `not_offered` |
| V14 | Checks behind P11 items 7 to 9 | `grep -n "expect('product box with drawer'\|expect('close button'\|expect('scrim closes'\|expect('Escape in the shell'\|expect('selection closes pages'" scripts/development-workflow/tests/fixtures/mockup-viewer/harness.html` (the page `test-mockup-viewer.sh` runs); `grep -n 'known_rule = \|exactly one state of the screen with initial true' scripts/development-workflow/mockup-manifest-verify.py` | Harness lines 545, 553, 558, 564, 573 (overlay without resizing, close button, scrim, `Escape`, selection); verify script lines 441 and 601: it rejects a navigation `screen_id` not in `screens` and a screen whose states lack exactly one `initial: true`; it has no check that a variant was modelled as a screen |
| V15 | Root containment with a symlinked parent | Disposable repository with `ui -> ../outside` (a symlink out of the repository) and a real `real/` folder; P8's tests in `python3 -I` on the answers `ui/design`, `real/design`, `design`, `../x`, `/tmp/d` and empty | `ui/design` rejected (symlink component); `real/design` and `design` accepted; `../x`, `/tmp/d` and empty rejected |
| V16 | Document markers in the configuration | `workflow_design_opt_in` on disposable repositories whose `.ai-dev-workflow.yaml` is `schema_version: 2` followed by `...`, and one starting with `---` | Both: `DESIGN_OPT_IN=invalid` with a `DESIGN_PROBLEM=configuration:` line (row 2) |
| V17 | Configuration not in block style (P4 deviation) | Disposable repositories: `{schema_version: 2}` alone and with the block appended; then the Code Samples start snippet under `bash` and `zsh` on `{schema_version: 2}`, `{"schema_version": 2}`, a comment line then an indented flow mapping, a byte-order mark then a flow mapping, a byte-order mark then a comment line then a flow mapping, `{design: {home: product, kind: design-intent}}`, block style with a flow value on line 2, a commented `# {not flow}` line then block style, and plain block style | `{schema_version: 2}` and `{"schema_version": 2}`: `not_opted_in` alone; appended: `invalid` (invalid YAML, line 2). Snippet, same in both shells: the six flow cases `config_unreadable`; the three block-style cases `awaiting_answers` |
| V18 | Configuration record, partial write and restore (P7, P9) | Disposable directories under `bash` and `zsh`: save `orig` with `cp -p` (mode 664), write 7 bytes of it over the file with a redirect, restore with `cmp -s orig file \|\| cat orig > file`; then empty the file, make it read-only and attempt the same restore | Partial file differs (7 bytes); after restore `cmp` reports identical and the mode is still 664. Read-only case: the restore fails with a permission error, the fallback message names the `orig` path, and `orig` is kept (59 bytes). Same in both shells. Record taken at the start of P9 (existence flag, `orig` with `cp -p`): a failed `mkdir` of `ui/design` under a read-only `ui/`, before P7, leaves the file identical with mode 664 and no `ui/design`; when the file did not exist, a file written later is deleted by the rollback Rollback order, under `bash` and `zsh`: config restored (existing file, 4-byte partial write) or deleted (created file) and checked, then the tree removed; restore failing on a read-only emptied file, or delete failing in a read-only project folder: the tree is kept and the message gives the design root path and `orig` or the leftover file |

---

## Factual claim evidence

**Rule 6 — scoped obligations**:

- "Row 3 is tested again at points 2 and 3" (P4) governs the named design
  root only; the default root is tested at all three points. Discharged by
  the Step 8.5 start snippet (point 1), the answers check in Step 8.5
  (point 2) and the Step 10.6 pre-write snippet (point 3).
- "Rollback when a write command fails or the checks do not report Opted in
  and Conforms" (P9) governs only Step 10.6 runs that reached the copy; it is
  discharged by the Step 10.6 verification snippet.
- "The scaffold file list is updated with the scaffold" (P5) governs every
  later change to `template/design-scaffold/`; it is discharged by the review
  of that change, and by the Step 10.6 tree check catching a missing manifest
  or page meanwhile.

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Approved base | `develop` | `/run-item 2208 ... --base develop` policy and V1 | 2026-12-03, `9ce0cab1` | This item's spec and plan PRs | `Verified` |
| Template repository identity (P3) | `lhpaul/ai-dev-framework-template` | `origin` remote and the reference's scaffold link (V8) | 2026-12-03, `9ce0cab1` | The two documents in P1 | `Verified` |
| Scaffold file list (P5) | The eight paths in V3 | `git ls-files template/design-scaffold` | 2026-12-03, `9ce0cab1` | Open PRs touching `template/design-scaffold/`: none (`gh pr list --state open --search 'design-scaffold'`) | `Verified` |

---

## Layer-by-Layer Changes

### Documentation: setup protocol (`docs/workflow/setup/protocol.md`)

- [ ] **Overview**: one sentence that setup includes an optional design step
  (Step 8.5) and that a project without UI is unaffected.
- [ ] **Step 8.5: Design Mockups (Optional)** (AC1, AC2, BR1, BR15), placed
  after Step 8 and before Step 9:
  - Opening text: the step is optional, answering no leaves the project
    unchanged, it writes nothing before the approval gate, and it never runs
    in the template repository itself (row 1, P3; AC11).
  - The outcome table: the spec's eight rows in order, with display labels
    (Statuses table) and the sentence that only Set up changes design files or
    workflow configuration. The three evaluation points, worded as in the
    spec.
  - **Start snippet** (`<!-- workflow-shell-contract: bash-zsh -->`,
    evaluation point 1): sources `workflow-lib.sh`, applies P3, then P4 with
    the default root, and prints one line, `DESIGN_STEP_START=` with
    `not_offered`, `config_unreadable`, `already_present` or
    `awaiting_answers`.
  - The questions in this order, each with BR15 handling: has UI (yes / no /
    not sure); set up design mockups now (yes / no); home (link to P2); does
    the design tree live in this repository (yes / no, plus an optional home
    repository name when no); design root (keep `design/` or name one, P8,
    with the immediate row 3 test); kind (link to P2); repository type
    confirmed from Step 3 answers (Monorepo apps, Single app, Knowledge repo;
    Knowledge repository home fixes Knowledge repo, BR10) and app names when
    the layout has per-app folders. The no-home-here branch skips the root,
    kind and type questions (Use Case 3).
  - **Answers complete** (evaluation point 2): rows 3 to 7 in order with the
    scaffold list (P5); otherwise Set up pending approval.
  - What each non-Set-up outcome reports: Not offered says the step does not
    run in the template repository itself, and that a new project whose
    `origin` still points at the template re-points `origin` to its own
    repository and runs the start snippet again; Already present points to #2214;
    Recorded for another repository gives the home, the named repository and
    the instruction (project setup for a new repository, adoption #2214 for
    an existing one); Not set up (scaffold unavailable) points to the
    reference's "Starting from the scaffold" section and the scaffold link;
    Not set up (configuration unreadable) says to repair the configuration
    first, or, when the file is readable but not in block style (P4
    approved deviation), to rewrite it in block style and run setup again.
- [ ] **Step 9**: summary gains a `**Design**:` line (outcome label, and when
  they apply home, kind, repository type, apps); the file list gains the
  design tree and block for Set up, and `.ai-dev-workflow.yaml` "if
  integrations were selected, or to hold the design block". Correction
  handling per P10; dropping the step makes it Declined.
- [ ] **Step 10.6: Set Up the Design Tree (Set up only)** (AC4 to AC6, AC10,
  AC21, BR4 to BR6, BR11), after Step 10.5 and before Step 11: skip unless
  the outcome is Set up pending approval; **pre-write snippet** (evaluation
  point 3: rows 2, 3, 7); the write sequence P9 with P6, P7 and the Project
  sections fill (product name, repository type, home, kind, apps; tokens note
  kept as a team item; mockups README Project section lists the example
  mockup as the starting point to replace); **verification snippet** (opt-in
  check reports Opted in with the chosen root, home and kind; tree check
  reports Conforms; otherwise rollback per P9).
- [ ] **Step 11**: the PR body template gains the design outcome line and,
  when they apply, home, kind, repository type, created files, the named home
  repository and the instruction (AC7, AC17).
- [ ] **Step 12**: a `### Design bootstrap checklist` subsection with the P11
  table, shown when the outcome is Set up; reproduction rows only for
  Reproduction, after "Setup provides no reproduction tooling" (BR12, AC6,
  AC15).

Executable shell: three new snippets, all `bash-zsh`. Evidence required: the
diff-aware linter
`python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`
passes, and each snippet is run under both `bash` and `zsh` in the smoke
runbook's disposable projects with the same output.

### Documentation: framework reference (`mockup-framework.md`)

- [ ] New `## Choosing the home and kind` section per P2 (AC12 to AC14).
- [ ] "Starting from the scaffold": one sentence that project setup's design
  step performs these steps for a new project, linking the setup protocol.
- [ ] Forthcoming: remove the "Setup bootstrap — #2208" line; keep #2214
  (AC16).

### Not changed

Scripts, tests, CI workflows, reviewer configuration, checkpoint policy,
`.ai-dev-workflow.yaml`, `sync-manifest.yaml`, the scaffold and the setup
wrappers (AC18, P1).

---

## Testing Strategy

**Test types**: documentation lint, shell-snippet lint with Bash/zsh runs,
manual walkthrough in disposable projects (smoke runbook), and the existing
automated suites as a regression check.

**Key scenarios** (each a smoke runbook step):

1. Template repository: start snippet reports `not_offered`; the template's
   opt-in check still reports Not opted in (AC11).
2. Disposable project created from the template with the inherited
   configuration: `awaiting_answers` (AC11).
3. No UI, and UI then decline: no file differs from a run without the step
   (AC3).
4. Home here, Design intent, Monorepo apps with two app names (AC4).
5. Single app (AC5).
6. Reproduction (AC6).
7. Home in another repository (AC7).
8. Existing `design` block (valid, then invalid), existing `design/`, and a
   named root that exists (AC8).
9. Scaffold absent, and one scaffold file removed (AC9).
10. Configuration: existing file with other values (diff shows only added
    lines), file created by setup in the same run, no file (AC10).
11. Unparseable configuration, and a configuration not in block style
    (AC20, P4 approved deviation).
12. Named root `ui/design`, then an absolute root and a `../x` root asked
    again, then no valid answer, then a root under a symlink that points
    outside the repository asked again (AC21, P8).
13. A forced failure after the copy (for example a read-only configuration
    file): rollback leaves no tree and no block (P9); a failure while copying
    the tree, before P7, leaves the configuration identical and no tree; a truncated or partial
    configuration write is restored from `orig` with its mode kept before
    the tree is removed; a failed restore or delete keeps the tree and
    reports the design root and `orig` or the leftover file (V18); a file
    setup created is deleted on rollback.

**Coverage intent**: one walkthrough per outcome row and per acceptance
criterion, plus the rollback path. The cases are indicative; an implementer
may merge cases that exercise the same row and criterion. No automated test
is added: the deliverable is protocol prose that an agent follows, and the
two helpers it relies on already have suites (`test-workflow-design-opt-in.sh`,
the mockup manifest verify suite). Gate B self-check: the scaffolding is one
runbook for a prose deliverable, with no custom parser or matcher, so it is
proportionate.

**Regression suites** (AC18): `test-workflow-design-opt-in.sh`,
`test-mockup-viewer.sh` and `test-check-sync-manifest-coverage.sh` run
locally; the CI workflow test harness runs on the PR.

**Smoke test runbook**: `docs/testing/workflow/2208-setup-design-bootstrap.smoke-test.md`

---

## Seed Data

None. Every scenario builds its own disposable repository with `mktemp -d`;
the runbook's Test Data section lists the inputs.

---

## Documentation Updates

The two documents in P1 are the deliverable. No other project doc changes:
`AGENTS.md` and `README.md` describe setup only by pointing to the protocol
(V7 covers the wrappers), and `docs/project/` holds the template's own
placeholders.

The implementation PR description also carries the vault replacement text
for the standard's "Bootstrap checklist" and "Where mockups live" sections,
pointing to the setup protocol, P2 and P11 (AC19). The vault is not edited.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A fork of the template under another owner is offered the step (P3) | Low | Low | The person answers no or declines; nothing is written. A fork's maintainer does not normally run project setup. |
| A project made by a plain `git clone` of the template, whose `origin` still points at the template, gets Not offered (P3) | Low | Low | Step 11 already pushes and opens the setup PR on `origin`, so such a run must re-point `origin` at the project's own repository anyway; the Not offered report (Layer-by-Layer, Step 8.5) says so. |
| The P5 file list goes stale when the scaffold changes | Med | Low | P5 says the list is the scaffold's tracked list; the tree check in Step 10.6 still fails a missing page or manifest and triggers rollback. |
| An agent edits the configuration instead of appending, changing other values | Low | Med | P7 appends to a verified copy and never rewrites the file, and the AC10 smoke step diffs the file. |
| A half-written tree after a failed copy | Low | Med | P9 staging, verification and rollback. |
| **Known risk, accepted by Luis on 2026-12-04:** removing the copied design tree fails during P9's rollback (step 2), leaving files that cannot be deleted while the report says nothing changed | Low | Med | Not resolved in this plan; the design of P9 is unchanged. The implementation must cover this failure with tests: detect the failed removal, say what is left in place, and give the design root path in the report. |
| **Known risk, accepted by Luis on 2026-12-04:** P8's root validation uses native path semantics, so on Unix it accepts roots such as `C:design` or `..\outside` that the opt-in check rejects; the failure then appears only at the write, after approval, instead of asking again as AC21 requires | Low | Med | Not resolved in this plan; the design of P8 is unchanged. The implementation must align P8's answer validation with the opt-in check (drive-prefixed roots rejected, backslashes treated as separators) and cover these cases with tests. |
| Step 10.5's own `is_template` check still treats an inherited value as the template | Existing | Low | Out of scope for #2208 and unchanged; P3 applies only to the design step. Noted in the implementation PR as an observation. |

**Reversal.** The published change is documentation only (P1): the setup
protocol, the framework reference and a changelog fragment, with no script,
configuration or data migration. Reverting the implementation PR restores the
previous protocol and reference completely. A project that already ran the
new step keeps its design tree and `design` block; both are valid under the
#2211 contract without this item, and the team can remove them by deleting
the design root and the block, which the opt-in check then reports as Not
opted in. Nothing outside this repository needs reversing, except the vault
replacement text (AC19), which the template owner applies by hand and can
restore from the vault's history.

---

## Code Samples

```bash
# Illustrative — adapt during implementation (Step 8.5 start snippet, P3 + P4).
set -euo pipefail
source scripts/development-workflow/workflow-lib.sh
is_template="$(workflow_template_is_template .ai-dev-workflow.yaml)"
origin_repo="$(workflow_github_repo_from_git_url "$(git remote get-url origin 2>/dev/null || true)" || true)"
origin_repo="$(printf '%s' "$origin_repo" | tr '[:upper:]' '[:lower:]')"
if [ "$is_template" = true ] && [ "$origin_repo" = "lhpaul/ai-dev-framework-template" ]; then
  echo "DESIGN_STEP_START=not_offered"; exit 0
fi
first=""
if [ -f .ai-dev-workflow.yaml ]; then
  bom=$'\357\273\277'
  first="$( { IFS= read -r l1 || [ -n "$l1" ]; printf '%s\n' "${l1#"$bom"}"; cat; } \
    < .ai-dev-workflow.yaml | grep -m1 -v -E '^[[:space:]]*(#.*)?$' || true)"
  first="${first#"${first%%[![:space:]]*}"}"
fi
opt_in="$(workflow_design_opt_in "$PWD")"
if printf '%s\n' "$opt_in" | grep -q '^DESIGN_PROBLEM=configuration:'; then
  echo "DESIGN_STEP_START=config_unreadable"
elif case "$first" in '{'*|'['*) true ;; *) false ;; esac; then
  echo "DESIGN_STEP_START=config_unreadable"
elif printf '%s\n' "$opt_in" | grep -Eq '^DESIGN_OPT_IN=(opted_in|invalid)$' \
  || [ -e design ] || [ -L design ]; then
  echo "DESIGN_STEP_START=already_present"
else
  echo "DESIGN_STEP_START=awaiting_answers"
fi
```

---

## Implementation Order

1. Create `feature/2208-setup-design-bootstrap` from `develop`. Confirm the
   dependencies on the base: the eight scaffold files (V3), the three helpers
   (V11) and `scripts/development-workflow/mockup-manifest-verify.sh`. If one
   is missing, stop and report a blocked dependency.
2. Write the `## Choosing the home and kind` section (P2) in
   `mockup-framework.md`.
3. Write Step 8.5 in the setup protocol, with the start snippet, questions
   and answers check, linking to the step 2 anchor.
4. Update Step 9 (summary, file list, P10).
5. Write Step 10.6 (pre-write snippet, P9 sequence with P6 and P7,
   verification snippet).
6. Update Step 11 and Step 12 (P11 table) and the Overview line.
7. Update "Starting from the scaffold" and the Forthcoming list in
   `mockup-framework.md`.
8. Add `changelog.d/2208.added.setup-design-bootstrap.md` with this body:

   ```markdown
   - **Project setup offers an optional design step** (#2208): setup now asks whether a new project has a user interface and, if the team wants HTML mockups, where they live (knowledge or product repository) and what kind they are (design intent or reproduction), with the consequences stated at the moment of choice. When the design tree lives in the repository being set up, setup copies the template's design scaffold in the chosen layout and writes the `design` opt-in block; any other answer leaves the project exactly as before. The home and kind questions live once in the framework reference, for adoption to reuse.
   ```

9. Run the lints: `npx markdownlint-cli2` on the changed docs, the
   changelog fragment and the runbook; the heuristic lint on the runbook and
   fragment; `python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref
   origin/develop`. Confirm each reports no finding.
10. Run the smoke runbook in disposable projects under Bash and zsh, record
    each step's result, and run the regression suites listed in Testing
    Strategy.
11. Write the implementation PR description with the vault replacement text
    (AC19) and the Step 10.5 observation (Risks).
