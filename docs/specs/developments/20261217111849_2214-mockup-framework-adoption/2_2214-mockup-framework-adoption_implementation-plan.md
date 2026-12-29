# Mockup framework: adopt the framework in an existing repository — Implementation Plan

**Spec**: [1_2214-mockup-framework-adoption_specs.md](1_2214-mockup-framework-adoption_specs.md)
**Smoke test runbook**: [2214-mockup-framework-adoption.smoke-test.md](../../../testing/workflow/2214-mockup-framework-adoption.smoke-test.md)

`BR`, `AC`, `D` and "row" labels are the spec's. `P` labels are this plan's.
Rule codes quoted from the manifest verify script are written `contract BR<n>`,
because they are the business rules of #2206, not of this item.

---

## Summary

**Approach**: Add one section to the framework reference that leads an agent or
a person through adoption, and one helper that does the parts that must be
exact: the start checks, the comparison and its grouped report, the viewer
state, and the approved write with its restore. The conversation (questions,
answers, corrections, summary) stays in the section. The helper calls the
existing opt-in check and verify script and changes neither. Three pointers in
project setup, one static sentence in template sync and two sentences in the
design-assets convention are updated.

**Estimated complexity**: L

**Rationale**: one new helper with a comparison over many path types and a
write that must restore itself, two test suites over disposable repositories,
and small edits to the documents in P1. The viewer path is kept to the minimum the
spec needs (P9).

**Dependencies**:

- #2206, #2207, #2208 and #2211, all merged (V1).
- **#2212 comes before this item's implementation.** It was open when this plan
  was written and merged on 2026-12-22 as PR #2350 (`3ad89701`, V14); P14 lists
  the shared files.

**Template-Fit Check (Protocol 02 Step 0)**: passed. Adoption is
stack-agnostic, optional and inert until a person asks for it.

**Repository mode**: `mode` is absent, so `single_repo`; this repository owns
the plan.

---

## Plan decisions

Each decision is stated here once; other sections refer to it by label.

- **P1 — Files.**

  | Path | Change |
  | --- | --- |
  | `docs/workflow/development-workflow/mockup-framework.md` | New section `## Adopting the framework in an existing repository`, directly after `## Starting from the scaffold` (P12); "Status and ownership" names #2214; "New screens and states" says a tree in another repository is not supported yet; the `## Forthcoming` section, whose only entry is this item, is removed |
  | `docs/workflow/setup/protocol.md` | The three #2214 pointers in "What each outcome reports" link to the new section (V2) |
  | `docs/workflow/development-workflow/design-assets.md` | The two #2214 deferrals say citing another repository's tree is not supported yet (V2) |
  | `.claude/commands/sync-template.md`, `.claude/skills/sync-template.md`, `.cursor/commands/sync-template.md` | The same static sentence after the final summary block of step 6.4 (P13) |
  | `scripts/development-workflow/design-adoption.sh` | New: Bash entry point (P2, P3) |
  | `scripts/development-workflow/design-adoption.py` | New: standard-library module (P2, P3) |
  | `scripts/development-workflow/README.md` | New entry for the helper |
  | `scripts/development-workflow/tests/test-design-adoption-compare.sh` | New suite: start, root, comparison, report, viewer state |
  | `scripts/development-workflow/tests/test-design-adoption-apply.sh` | New suite: writes, exit check, restore |
  | `scripts/development-workflow/tests/lib/design-adoption-fixture.sh` | New: disposable repositories and template sources for both suites |
  | `docs/testing/workflow/2214-mockup-framework-adoption.smoke-test.md` | Runbook (this plan stage) |
  | `changelog.d/2214.added.mockup-framework-adoption.md` | Release-note fragment (Implementation Order step 9) |

  Not changed: the opt-in check, the verify script, the viewer, the scaffold
  (D7), `REVIEW.md`, Protocols 01 to 04 and 91, `.github/`,
  `.ai-dev-workflow.yaml` and `sync-manifest.yaml`. The Codex sync skills only
  point to the Claude protocol, so they inherit the sentence (V12).

- **P2 — A helper, not prose or inline snippets.** BR5, BR14, BR15 and BR18
  depend on path types, Git records and a restore that must hold when a write
  fails. Setup does its equivalent with inline shell that an agent copies from
  the protocol. A helper is testable and gives every runner the same report. It is
  not a command in the sense of D1 and AC1: no slash command, skill or agent is
  added, and nothing runs it except the section's steps. It ships with the
  other workflow scripts, so it arrives in the same template sync as the
  section (V3). The entry point follows `design-reference-check.sh`: it
  validates arguments and runs the module as `python3 -I -B`.

- **P3 — Helper contract.** Every subcommand takes `--repo-root <dir>` and
  prints escaped `KEY=value` lines in the format of `workflow_design_opt_in`.
  Only `apply` writes in the repository; every Git command that reads it runs
  with `GIT_OPTIONAL_LOCKS=0`, so a comparison does not refresh the index.

  | Subcommand | Input | Answers |
  | --- | --- | --- |
  | `start` | none | `ADOPTION_START` (P4) and, for a valid block, its root, home and kind |
  | `check-root` | `--root` | `ROOT_CHECK` (P5) |
  | `compare` | `--root`, `--type`, repeated `--not-mockup <folder>`; `--home` and `--kind` once known; `--accept-change`; `--product` and `--apps` when a starter tree is accepted; optional `--template-source` | The differences (P6), the grouped report (P7), the kinds the manifests declare, the viewer state and `CHANGE_OFFER` (P9), `VIEWER_RESULT` as it is without the change, the files that would be written, each marked when it has uncommitted changes, and `APPROVAL_TOKEN` (P11) |
  | `apply` | the same inputs as the last `compare`, plus `--approved <token>` when there is something to write | `ADOPTION_OUTCOME`, `VIEWER_RESULT`, both exit-check answers and the remaining differences (P11) |

  `--type` takes `monorepo_apps`, `single_app`, `knowledge_repo` or `unknown`
  (BR21, second bullet). In an adopted repository root, home and kind come from
  the block and passing them is an error, as is a `--type` that BR4 excludes for
  the home. No answer is stored: a correction
  (BR20) is a new `compare` with the corrected inputs, and only the last token
  is valid. `compare` works before the home and kind questions, as Use Case 1
  orders them; it then prints no files to write and no token.

  With no block, the configuration is one of the files to write when there is
  no pending difference, and also when a viewer change is accepted while there
  are some, because that change can resolve them: a page that links a missing
  `viewer.css` does not conform until the viewer is installed. The summary then
  says the block is written only if they are resolved (UX Rules). With pending
  differences and no accepted change there is nothing to write.

  Exit 0 is an answer the run can continue or end well with; 1 is a match of
  rows 1 to 4, a rejected design root, row 8, or row 7 for any cause other than
  a check that could not run; 2 is a caller error or a check that could not
  run. In that last case `compare` and `apply` also print
  `ADOPTION_OUTCOME=not_completed` and `CAUSE` (row 7).

- **P4 — Start checks (rows 1 to 4).** Evaluated in this order:

  | Row | Test |
  | --- | --- |
  | 1 | Setup's test: `template.is_template: true` and the `origin` repository is `lhpaul/ai-dev-framework-template`, in any letter case |
  | 2 | `mockup-framework.md`, the verify script or its module is missing, or `workflow-lib.sh` does not define `workflow_design_opt_in` |
  | 3 | The opt-in check reports a `configuration` problem; or it reports Not opted in and the configuration is a symbolic link, or its first line that is neither blank nor a comment starts with `{` or `[` (setup's test) |
  | 4 | The opt-in check reports Invalid configuration with any other problem |

  The section's first snippet tests that the helper and `workflow-lib.sh`
  exist before calling `start`. When either is missing the outcome is row 2,
  since both arrive with the same sync. Without a usable `python3` the entry
  point itself answers row 3 and names the environment as the cause. `apply` runs the same function again
  before writing (BR15).

- **P5 — The design root.** Text rules are setup's answer rules (non-empty, no
  control character, not absolute, no drive prefix, no `..` segment, backslash
  read as a separator), except that the repository root is accepted (BR4). Then,
  in order:

  1. A Git submodule, or inside one: `other_repository` (D13).
  2. An existing folder that resolves inside the repository, or nothing there
     with every existing part above it a real folder: `accepted`, with
     `EMPTY=true|false` as the spec's Terms define it.
  3. Anything else: `ask_again`, with the reason.

  **Submodule test**, used everywhere in this plan: the path, or its resolved
  target, is equal to or under a path that `git ls-files -s -z` lists with mode
  `160000`, compared by path and, when both exist, by device and inode; or it
  is, or lies under, a folder other than the repository root that has a `.git`
  entry. The index
  still lists a submodule that was not downloaded or whose folder was removed
  (V6), and the resolved target is computed without requiring that it exists.

- **P6 — Comparison.** The helper walks the tree itself, because the verify
  script follows a manifest that is a symbolic link and does not look outside
  the mockups folder (V7). It never follows a link and never enters a
  submodule. `mockups/shared` directly under the design root is skipped. With
  the repository root as design root the walk covers only the mockups folder
  (D16). One bad design root (BR5, item 4) is the only difference of that run,
  and the report says nothing under it was compared.

  | Found | In the mockups folder | Outside it (design root is not the repository root) |
  | --- | --- | --- |
  | Manifest, regular file | Checked with `mockup-manifest-verify.sh manifest` | Same check, and pending as outside the mockups folder |
  | Manifest, symbolic link | Pending | Leads inside the design root: as a regular file. Leads outside: layout difference, content not read |
  | HTML page (`.html`, `.htm`, any case) with no manifest in its folder or above it within the design root | Pending unless its folder was passed as `--not-mockup` | Same |
  | HTML page, symbolic link | Pending | Counts as a page, content not read |
  | Folder, symbolic link | Pending | Treated as a folder of pages without a manifest: pending unless `--not-mockup` |
  | Git submodule | Pending | Pending (D15) |
  | Other symbolic link leading outside the design root | Pending | Layout difference; the token file counts as missing |
  | Folder that cannot be read | Pending | Pending |

  Further rules:

  - A mockups folder that is a symbolic link, a submodule or not a folder is
    pending, and nothing under it is compared.

  - `tokens.json` linked outside the design root counts as missing (BR6). The
    verify script would still accept it (V7), so the helper adds the missing
    token file as a problem of every Design intent manifest it governs.
  - Placement: a manifest in the mockups folder itself is Single app; one in a
    direct subfolder is Monorepo apps and Knowledge repo; any other depth fits
    no type. Manifests of both shapes are reported once as mixed layouts.
  - Framework sections are the text between the `TEMPLATE-OWNED` markers,
    compared with the named version's after reading CRLF as LF. Without a
    readable version the report says they were not compared.
  - Missing files and folders, and a wrong type in their place, follow BR6.

- **P7 — The report is grouped by manifest and by rule, never a flat list
  (Luis, 2026-12-22).** The helper builds the groups and prints the finished
  Markdown between `REPORT_BEGIN` and `REPORT_END`, after the `KEY=value`
  lines. The agent shows that text as it is, so the grouping does not depend on
  the runner. Order:

  1. **Pending differences by manifest.** One heading per manifest path. Under
     it one entry per rule with the rule's title, its correction once, and then
     every place with what was found and what was expected. Being outside the
     mockups folder or being a symbolic link is a rule entry of that manifest,
     not a separate item elsewhere.
  2. **Pending differences by rule**, for what belongs to no manifest: pages
     without a manifest, linked folders, submodules, unreadable folders, links
     out of the tree, the design root. One heading per rule, its correction
     once, then every path with what was found and what was expected (BR7).
     What is the same for every path is written once, beside the correction.
  3. **Layout differences by rule**, in the same form.

  Each heading carries its count, and the report opens with one line of
  totals. No entry is cut or summarized (BR7). When the tree has files but no mockup,
  the report also names those files (Use Case 3). Titles and corrections for
  contract problems come from one table in the module, keyed by the contract
  rule code:

  | Contract rule | Title | Correction |
  | --- | --- | --- |
  | BR1 | File form | Turn the file into the single data assignment of the manifest contract, keeping its valid screen and state ids |
  | BR2 | Top-level fields | Add or correct the field |
  | BR3 | Screen fields | Add or correct the field |
  | BR4 | State fields | Correct the state; one initial state per screen |
  | BR5 | Screen field on a state | Remove the field from the state |
  | BR6 | Ids | Rename the id as a slug and update what cites it |
  | BR7 | Navigation | Point the entry to an existing screen |
  | BR8 | Viewports | Correct the viewport |
  | BR10 | Token mirroring | Give the property the token's value in `:root` |
  | BR11 | Page and token files | When the manifest is outside the mockups folder, move its mockup there first; then restore or repair any file still named |
  | BR19 | Value types | Use the expected type |

  These are all the codes the script prints today (V8). A code the table does
  not have is shown under "Other contract rule" with its own expected text, so
  a later contract rule is never dropped. An example is in Code Samples.

- **P8 — Where template files come from (BR16, D14).** The named version is
  `template.last_synced_version` when it matches `v<major>.<minor>.<patch>`,
  with or without the `v`. Its source is, in order: `--template-source` (a URL
  or path the person names, for a team that syncs from a fork or a local
  clone; it is never printed), `template.repository` when set, else
  `lhpaul/ai-dev-framework-template`. The helper never reads
  `.ai-dev-workflow.local.*`.

  The helper creates a bare repository in a private temporary folder, fetches
  the version tags with `--depth 1 --filter=blob:none`, and reads files with
  `git cat-file blob <tag>:<path>`. File content is downloaded only for the
  files read (V4). Prompts are disabled, the fetch and each file read have a
  120-second limit, and the folder is removed at the end. A failed fetch, a missing tag or a missing
  file makes only what needs it Not available (BR16) and is never a run
  failure. Nothing is fetched when no version is recorded.

- **P9 — Viewer path, kept minimal (Luis, 2026-12-22).** It covers the Viewer
  resolution table and nothing more: one state, one offer, two files written
  together. There is no viewer diff, no per-file choice, no migration help, no
  version picker and no separate viewer command.

  - Rows 1 to 5 are evaluated in order with the path test of the spec's
    Viewer resolution, applied to each part from the repository root down.
  - The template's viewer files are `mockups/shared/viewer.js` and
    `mockups/shared/viewer.css` in the folder P10 names. Row 3 compares bytes
    with the named version. Row 4 compares the pair's
    `git hash-object --no-filters` ids with the ids each earlier tag records
    for the two paths, so no earlier file content is downloaded.
  - `CHANGE_OFFER` is one of `none`, `install_viewer`, `update_viewer` or
    `starter_tree`. The last is offered only for an empty design root, so
    a run never has two offers and `--accept-change` needs no argument.
  - `VIEWER_RESULT` follows the spec's Viewer results table; `refused` is an
    offer that was not accepted, whatever the reason (BR21).

- **P10 — Starter tree.** Files come from the named version's
  `template/design-scaffold/design/`. The eight files setup requires (V11) must all
  be there, otherwise it is Not available. The module applies setup's layout
  and Project-section rules in a staging folder. Setup's own write snippet
  cannot be called: it stops when a block or a `design/` folder exists, and it
  reads a local scaffold that a synced repository does not have (V5). To keep
  one behaviour, a test runs setup's snippet and the helper on the same
  answers, for each of the three repository types, and compares the two trees
  byte by byte. Another test compares the eight-file list with
  `git ls-files template/design-scaffold/design`.

- **P11 — Approval and write (BR2, BR9, BR13 to BR15, BR18).** `compare`
  prints `APPROVAL_TOKEN`, a SHA-256 over the inputs, the files to be written,
  the named version and its source ids, and the bytes or absence of the
  configuration, every manifest and both viewer files. `apply` does this:

  1. Rows 1 to 4 again. A match is the outcome; nothing is written.
  2. Recompute the token. Check that each file to be written has no
     uncommitted change (`git status --porcelain --ignored`, which also shows a
     deleted, untracked or ignored file), that an accepted starter tree still
     has an empty root, and that every part of each path has the right type, is
     not a symbolic link and, by the P5 submodule test run again on every
     destination, is not a Git submodule or inside one (BR15). Any failure is
     Not completed; nothing is written. Parent folders are
     opened one by one without following links, so a link that appears later
     makes the write fail.
  3. Save the original bytes and the absent paths in a private folder outside
     the repository.
  4. Write the viewer files or the starter tree. Check again the manifests that
     conformed before; if one no longer does, restore the viewer
     (`restored`) and continue without it.
  5. Repeat the comparison. If a pending difference remains, skip step 6 and
     go on to step 7; a viewer change stays. After a starter tree, it is the
     first failure below instead.
  6. With no block, build the configuration in the private folder by appending
     the block as setup does, run the opt-in check on that copy, then write it
     in place so the file keeps its mode. `root` is written only when it is not
     `design/`. With no configuration file, create one with
     `schema_version: 2` and the block.
  7. Exit check, whenever the repository has a block, also when a pending
     difference remains (BR13): the opt-in check reports the expected root, home
     and kind, and `mockup-manifest-verify.sh tree` answers Conforms or No
     mockups found (Conforms after a starter tree). Both answers are printed.
  8. For a run that got past steps 1 and 2, decide the outcome only now: a
     failure that ends as Not completed first (row 7), then row 8
     for a pending difference or a tree that does not conform, then rows 9 and
     10. So an exit check that cannot run is Not completed even when a pending
     difference remains (BR14).

  Outcomes after a failure:

  | Failure | Action | Outcome |
  | --- | --- | --- |
  | A write fails, a check cannot run, the starter tree does not conform, or the opt-in check reports other values | Restore everything | Not completed |
  | The tree check does not conform after the block was written and no starter tree was copied | Take only the block back | Pending differences |
  | Interrupt or termination signal (BR21, after approval) | Restore everything | Not completed |

  Restoring writes back the original bytes, then removes only the files and
  folders this run created, one by one and never recursively. Further signals
  are ignored while it runs. What could not be restored is printed as
  `LEFT_IN_PLACE`, and the private folder is then kept and named. With nothing
  to write, `apply` needs no token and runs only the checks; that is how an
  adopted repository ends a run. In a repository with no block and nothing to
  write, the last `compare` already prints the outcome.

- **P12 — The section.** It has, in this order: when to use it and the
  opening message; the start snippet; the questions in the order of Use Case 1
  with a link to
  [Choosing the home and kind](../../../workflow/development-workflow/mockup-framework.md#choosing-the-home-and-kind)
  and no restatement of it (D5); how to show the report and ask about pages;
  the change offer; the approval summary; corrections and stops; the Outcome
  resolution and Viewer resolution tables with the spec's labels; the final
  report. The agent decides only what a person's answer decides: Declined
  (row 5), Recorded for another repository (row 6), and the repository type
  rules of BR4. When the person stops after approving and before `apply`
  starts, the agent does not run it and reports Not completed (BR21). All other
  outcomes are read from the helper. For row 6 the
  agent uses the last comparison to say whether a tree is still here. The
  starter tree rules are a link to setup's Step 8.5 and Step 10.6 (BR19).

- **P13 — Sync sentence.** "If this repository has HTML mockups or wants them,
  it can opt in to the HTML Mockup Framework; see" followed by the link to the
  section. It is static text: no check, no question (D1).

- **P14 — Files shared with #2212 and #2216.**

  | File | #2212 (PR #2350) | #2216 (no spec yet; expected from its brief) | This item |
  | --- | --- | --- | --- |
  | `docs/workflow/development-workflow/mockup-framework.md` | Adds `### UX/design gate` under "Citing designs from specs and plans" | Comparison rules, likely near "Smoke and design review" | The sections in P1 |
  | `scripts/development-workflow/README.md` | Not changed | An entry for its helper | An entry for this helper |
  | `template/design-scaffold/` | Not changed | May add files, since its brief ships with the scaffold | Read only; P10's list test fails if the tracked files change, and the list is then updated |
  | `REVIEW.md`, `protocols/02-review-implementation-plan-protocol.md`, `protocols/03-review-implementation-protocol.md`, `protocols/91-orchestrate-work-protocol.md` and the review agents, commands and skills | Changed | `REVIEW.md` and `protocols/91-orchestrate-work-protocol.md` are likely | Not changed |

  With #2212 the only common file is `mockup-framework.md`, in different
  sections. The implementation branch starts from a `develop` that contains
  #2212 (Implementation Order step 1). #2216 does not block this item; the one
  that merges second takes `develop` in and rechecks this table.

---

## Outcome coverage (decision-gate matrix)

The spec's Outcome resolution table is the matrix: its rows give the inputs,
outcomes, order and next actions, and this plan changes none. This table adds
who decides each row and where it is proved.

| Row | Outcome | Decided by | Proof |
| --- | --- | --- | --- |
| 1 to 4 | Not offered; Not run (three causes) | `start`, and `apply` step 1 | AC24, AC25 |
| 5 | Declined | The agent, before approval, with no block | AC4 |
| 6 | Recorded for another repository | The agent | AC15 |
| 7 | Not completed | `compare` or `apply` | AC25, AC26, AC27 |
| 8 | Pending differences | `compare` with no block and nothing to write; otherwise `apply` | AC6, AC11, AC28 |
| 9 | Already adopted | `apply` | AC14 |
| 10 | Adopted | `apply` | AC9, AC10, AC13 |

**Mirror surfaces**: the section (P12) carries both tables; the labels also
live in the module, and a test checks that every label the module can print is
in the section. Setup, sync and the design-assets convention only link.

**Matrix coherence**: overlapping rows, resolved by first match; missing
states, none, since row 10 takes what rows 1 to 9 leave; precedence, stated by
the spec's evaluation points and kept in P11's order; malformed input, rows 3
and 4 and exit 2; stale evidence, no earlier run counts and the token binds the
approval; terminal outcomes, every row is terminal with a next action.

---

## Verification Log

Commands ran on 2026-12-22 at `b9ccd44c` (`origin/develop`) in the item
worktree, or in disposable repositories outside it.

| # | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Dependencies and spec are on the base | `git ls-files template/design-scaffold/design scripts/development-workflow/mockup-manifest-verify.sh docs/specs/developments/20261217111849_2214-mockup-framework-adoption`; `grep -n "Step 8.5" docs/workflow/setup/protocol.md`; `gh pr view 2350 --json state,headRefOid,files` | All present; spec merged as PR #2338; PR #2350 open, head `645ffcd0` when read |
| V2 | Live deferrals to #2214 | `git grep -n "2214" -- docs/workflow scripts README.md AGENTS.md .claude .cursor .codex .agents` | `mockup-framework.md` 1031; `design-assets.md` 151 and 379; `setup/protocol.md` 525 to 532 (three pointers). The other hits are data lists of folder names and test cases, not guidance |
| V3 | How the helper reaches consumers | `grep -n -A3 "path: scripts/development-workflow/$" sync-manifest.yaml` | Glob `**/*`, `hub_only`: single repositories and hubs receive it, hub-driven product repositories do not, which matches D11 |
| V4 | Reading a published version | Bare repository; `git fetch --depth 1 --filter=blob:none <template url> 'refs/tags/v*:refs/tags/v*'`; `git cat-file blob v0.54.0:<viewer.js>`; the same from a local path; a missing tag; a missing source | 1.7 s and 552 KB for all version tags; the file is read; a local path works (the filter is ignored with a warning); both failures exit 128 |
| V5 | Setup's write snippet cannot be reused | `grep -nE 'scaffold=\|DESIGN_OPT_IN=\|-e design' docs/workflow/setup/protocol.md` | In Step 10.6 it stops on an existing block (816) or `design/` (820), and reads `template/design-scaffold/design` in the project (798) |
| V6 | Submodule evidence | Reproduction block, V6 | Mode `160000` is listed for a submodule that was not downloaded and again after its folder is removed; a nested repository that is not recorded is not in the index and has a `.git` entry |
| V7 | Verify script limits | Reproduction block, V7 | Conforms; Conforms; Does not conform (contract BR10). The last case is how AC21 is caused |
| V8 | Contract rule codes | `grep -oE '"BR[0-9]+"\|"BR[0-9]+ manifest' scripts/development-workflow/mockup-manifest-verify.py`, unique | BR1 to BR8, BR10, BR11, BR19 |
| V9 | Viewer versions published | Reproduction block, V9: both viewer paths in every `v*` tag of the template (73 tags, newest `v0.54.0`) | Only `v0.53.0` and `v0.54.0` hold them, with the same blobs: `viewer.js` `90c55b46`, `viewer.css` `cd5d9346` |
| V10 | Opt-in answers used by P4 and P5 | Reproduction block, V10 | `root: .` is Opted in; a configuration that is a symbolic link to a readable file is read normally, so row 3 needs its own test; a broken link is a `configuration` problem |
| V11 | Scaffold files | `git ls-files template/design-scaffold/design` | 8 files, the same ones setup's answers check and write snippet list |
| V12 | Surfaces that only point | `grep -n "sync-template.md" .codex/skills/workflow-sync-template/SKILL.md`; `grep -n "workflow-sync-template" .agents/skills/sync-template/SKILL.md`; `grep -n "design-scaffold" README.md` | The Codex skill follows `.claude/commands/sync-template.md`; the alias follows the skill; `README.md` 162 says the scaffold is copied by setup or adoption |
| V13 | Scaffold files the coverage check exempts | `grep -n "design-scaffold/design/" sync-manifest.yaml`; `scripts/development-workflow/check-sync-manifest-coverage.py` | Five of the eight files are exempt; a test that names one of the others by full path is reported as a gap |
| V14 | #2212 merged, and what it shares with P1 | At `3ad89701`: `git show --stat --format=%s 3ad89701` | PR #2350; of the P1 files it changes only `docs/workflow/development-workflow/mockup-framework.md` |

Reproduction block, run from the repository root with Bash:

```bash
R=$PWD; W=$(mktemp -d); S=template/design-scaffold/design

# V9
for t in $(git tag -l 'v*' --sort=v:refname); do
  git ls-tree "$t" -- "$S/mockups/shared/viewer.js" "$S/mockups/shared/viewer.css" | sed "s|^|$t |"
done
cd "$W"

# V6
git init -q sub; git -C sub commit -q --allow-empty -m s; git init -q con
git -C con -c protocol.file.allow=always submodule --quiet add "$W/sub" design/ext
git -C con commit -qm m; git clone -q con c2
git -C c2 ls-files -s design/ext; rmdir c2/design/ext; git -C c2 ls-files -s design/ext
git init -q c2/design/emb; git -C c2 ls-files -s design/emb; ls -d c2/design/emb/.git

# V7
M=design/mockups/example-app/mockup-manifest.js
for d in link token css; do git init -q $d; cp -R "$R/$S" $d/; done
mv link/$M link/m.js; ln -s ../../../m.js link/$M
mv token/design/tokens.json token/t.json; ln -s ../t.json token/design/tokens.json
printf ':root{--color-primary:#000}\n' >> css/design/mockups/shared/viewer.css
for d in link token css; do
  bash "$R/scripts/development-workflow/mockup-manifest-verify.sh" manifest $d/$M --repo-root $d
done

# V10
mkdir root linked broken; echo 'schema_version: 2' > real.yaml
printf 'design:\n  root: .\n  home: product\n  kind: design-intent\n' > root/.ai-dev-workflow.yaml
ln -s ../real.yaml linked/.ai-dev-workflow.yaml; ln -s nowhere broken/.ai-dev-workflow.yaml
for d in root linked broken; do
  bash -c 'source "$1/scripts/development-workflow/workflow-lib.sh"; workflow_design_opt_in "$2"' _ "$R" $d
done
```

---

## Factual claim evidence

**Rule 6 — scoped obligations**:

- "The uncommitted-change check" (P11 step 2) governs only the files that run
  would write, and is discharged in `apply` before the first write.
- "Manifests are checked again" (P11 step 4) governs manifests that conformed
  in the comparison made in the same `apply` run, and is discharged right after
  the viewer files are written.
- "The eight-file list is updated with the scaffold" (P10) governs every later
  change to `template/design-scaffold/design/`, and is discharged by the list
  test in the template repository.

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Approved base | `develop` | The run's `--base develop` | 2026-12-22, `b9ccd44c` | This item | `Verified` |
| Template repository identity | `lhpaul/ai-dev-framework-template`, public | `origin` and setup Step 8.5 | 2026-12-22, `b9ccd44c` | This item and PR #2350 | `Verified` |
| Version tags name template versions | `v<major>.<minor>.<patch>` | `auto-tag-release.yml` and V4 | 2026-12-22, `b9ccd44c` | This item and PR #2350 | `Verified` |

---

## Layer-by-Layer Changes

### Workflow scripts

- [ ] `design-adoption.sh` and `design-adoption.py` with `start`,
  `check-root`, `compare` and `apply` (P2 to P11; BR2 to BR21).
  Python 3.9 or later, standard library, Bash 3.2. No suite-only option or
  environment variable: suites replace files in a disposable copy instead.
- [ ] `scripts/development-workflow/README.md`: subcommands, keys, exit codes
  and suites, in the form of the `design-reference-check.sh` entry.

### Workflow documentation

- [ ] `mockup-framework.md` (P1, P12; AC1 to AC3).
- [ ] `setup/protocol.md` pointers (AC3). No setup step changes.
- [ ] `design-assets.md` deferrals (AC3).
- [ ] The three sync-template files (P13; AC3).

The section's start snippet declares the `bash-zsh` shell contract and is run
under both shells in the runbook.

---

## Testing Strategy

**Test types**: two shell suites over disposable repositories, existing suites
as regression, documentation lint, and the smoke runbook.

Both suites build repositories with `mktemp -d`, use a local disposable
template source with two versions, and use no network. A listing with checksums
before and after proves "changes nothing". They are separate files so CI can
run them in parallel. Each declares `# covers:` lines for both helper files and
the fixture library, because the naming convention of `select-test-suites.sh`
would match neither suite to `design-adoption.sh`, and CI would then skip them
when only the helper changes. The suite that holds a P10 test or the label test
also covers the files that test reads. Both suites and the fixture library name
the scaffold by folder or glob, never one of its files by full path:
`check-sync-manifest-coverage.py` reports such a file as a gap unless
`sync-manifest.yaml` exempts it (V13), and P1 leaves that file unchanged. Where the scaffold is absent (a synced repository) the
cases that need it report Not applicable, as `test-mockup-viewer.sh` does.

| Criteria | Where proved |
| --- | --- |
| AC1, AC2, AC3 | Runbook step 1; the label test (Outcome coverage) |
| AC4 to AC8 | Compare suite; the final outcomes of AC6 and AC8 in the apply suite; runbook steps 2 and 3 |
| AC9 to AC14 | Apply suite; AC10's rejected roots in the compare suite; runbook steps 2, 4 and 5 |
| AC15, AC16 | Runbook step 6 (the agent decides); the compare suite covers `other_repository` and the types |
| AC17, AC18, AC21 | Apply suite; runbook step 7 |
| AC19, AC20, AC22, AC23 | Compare suite for the state and offer, apply suite for unchanged bytes; runbook step 7 |
| AC24 | Compare suite; runbook step 8 |
| AC25 to AC28 | Apply suite; runbook step 9 |
| AC29 | Implementation Order step 8; runbook step 10 |

**How the hard cases are caused**: AC21 with a template version whose
`viewer.css` declares a token with another value (V7); AC26 with a read-only
configuration file, and with a verify script replaced by one that exits 2;
AC27 with a termination signal sent while a replaced verify script waits; AC28
with a verify script whose `tree` answer does not conform.

**Coverage intent**: one case per row of the P6 table on each side it applies
to, per outcome row, per viewer row and per P11 failure, and
an adopted repository with a pending difference whose exit check answers, and
whose exit check cannot run. The change-since-approval cases include a symbolic
link, a Git submodule and a wrong type that appear on the way to a file to be
written, each before the first write. That is enough because
each is a separate branch with its own result. The cases are indicative and may
be merged when one repository exercises several. Report tests assert the
grouping itself: two manifests that break the same rule give two manifest
headings, and one manifest with two problems of one rule gives one rule entry
with two places. They also assert that every entry of the three groups carries
what was found and what was expected. Gate B self-check: the suites protect a helper that writes in
other teams' repositories, so their size is proportionate; no matcher is added
for prose beyond the label test.

For each new check the implementation pull request shows, with the input path,
that it fails with the violation present and passes once it is removed.

### Parser-risk addendum

The helper reads small structured texts, so the parser rules apply. Each case
is a unit case in the compare suite. YAML is read only through the existing
helpers.

| Input | Cases |
| --- | --- |
| `PROBLEM=` lines of the verify script | A value containing `: `, `=` or `; expected`; an escaped newline; a token place with dots; an unknown rule code; two problems of one rule |
| First configuration line | `{`; `[`; byte-order mark then `{`; comment then an indented `{`; block style with a flow value on a later line (accepted) |
| README markers | No start; no end; two pairs (the first is used); CRLF; marker text inside a sentence (not a marker) |
| Version | `v0.54.0`; `0.54.0`; empty; `v0.54`; `v0.54.0-rc1`; `latest` (the last four are not a recorded version); `v0.9.0` is earlier than `v0.10.0` |
| Paths | Spaces, a leading hyphen, a newline, non-ASCII; `Index.HTML`; `page.html.bak` (not a page) |

No suppression directive exists.

### Concurrent-event-source addendum

Not applicable: one process, no listener or timer. Signals only end the run
(P11).

---

## Seed Data

None. The suites and the runbook build every repository they use.

---

## Documentation Updates

- [ ] The documents in P1 are the deliverable.
- [ ] `AGENTS.md`, `README.md` and `docs/project/`: none. No command is added,
  and `README.md` already names adoption (V12).

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| The helper damages a team's repository | Low | High | One approved write path, limited to three kinds of file; token, uncommitted-change check, restore, and tests for each failure (P11) |
| The starter tree drifts from setup's | Med | Med | The byte comparison and file-list tests (P10) |
| The helper and the verify script disagree about a tree | Low | Med | The script is the only judge of a manifest's content; the exit check runs it over the tree, and a disagreement ends as Pending differences |
| #2216 changes a shared file before this item merges | Med | Low | Different sections; the one that merges second rechecks P14 |
| The session is killed and cannot restore | Low | Low | Changes stay uncommitted and visible in Git; the next run judges what it finds (BR21) |
| A repository with many manifests is slow | Low | Low | One verify process per manifest, each with a 60-second limit; a time-out is a check that could not run |

**Reversal**: reverting the implementation pull request removes the section and
the helper. A repository already adopted keeps a valid block and files that do
not depend on this item.

---

## Code Samples

Illustrative report (P7) — adapt during implementation:

```markdown
**6 differences: 5 pending, 1 layout**

## Pending differences by manifest

### `design/old/web/mockup-manifest.js` — 2
- **File form** (1). Correction: turn the file into the single data
  assignment of the manifest contract, keeping its valid screen and state ids.
  - manifest: the value is not valid JSON (line 4, column 3); expected one
    assignment of a JSON object
- **Outside the mockups folder** (1). Correction: move the mockup's folder
  under `design/mockups/`.
  - found in `design/old/web/`; expected under `design/mockups/`

### `design/mockups/admin/mockup-manifest.js` — 2
- **Token mirroring** (2). Correction: give the property the token's value in
  `:root`.
  - token color.primary: found "#000"; expected "#2a5bd7"
  - token color.surface: absent; expected `--color-surface: #ffffff`

## Pending differences by rule

### Pages without a manifest — 1
Correction: add a manifest to the folder, or say it is not a mockup. Expected:
a manifest in the folder or in one above it within the design root.
- `design/drafts/`: found `page.html` and no manifest

## Layout differences by rule

### Missing file — 1
Correction: copy it from the template's scaffold. Expected: a regular file.
- `design/mockups/README.md`: absent
```

---

## Implementation Order

1. Confirm #2212 is merged and create
   `feature/2214-mockup-framework-adoption` from the updated `develop`. Compare
   P14 with what #2212 merged. If #2212 is not merged, stop and report the
   blocked dependency.
2. Write the test fixture library, then `start` and `check-root` (P4, P5) with
   their compare-suite cases.
3. Add `compare`: the walk, the differences and the grouped report (P6, P7).
4. Add the template source, the viewer state and the offers (P8, P9).
5. Add `apply` for the viewer files and the block, with restore and the exit
   check (P11), and the apply suite.
6. Add the starter tree (P10) and its two tests.
7. Write the section and the other documentation edits (P1, P12, P13), the
   scripts README entry and the label test.
8. Run both new suites, then the suites that cover the changed files as
   `select-test-suites.sh` selects them, and
   `test-check-sync-manifest-coverage.sh`. Confirm that the selection for a
   change to `design-adoption.py` alone includes both new suites, that all
   suites pass and that no file
   P1 lists as not changed is in the diff.
9. Add `changelog.d/2214.added.mockup-framework-adoption.md`:

   ```markdown
   - **Adopt the HTML Mockup Framework in an existing repository** (#2214): the framework reference now has an adoption section that any agent or person can follow, more than once. It compares an existing design tree with the framework, reports every difference grouped by manifest and by rule with how to correct it, optionally installs or updates the shared viewer from the template version of the last sync, and writes the `design` block only when the manifests conform or there are no mockups yet. It never edits a project's screens, manifests, tokens or READMEs.
   ```

10. Run markdownlint, the heuristic lint, the shell-snippet lint and
    ShellCheck on the changed files; confirm no finding.
11. Run the smoke runbook and record each result in the pull request, with the
    planted-violation evidence the Testing Strategy asks for.
