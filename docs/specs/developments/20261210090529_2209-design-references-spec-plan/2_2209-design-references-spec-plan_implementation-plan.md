# Mockup framework: spec and plan reference screens and states by id — Implementation Plan

**Spec**: [1_2209-design-references-spec-plan_specs.md](1_2209-design-references-spec-plan_specs.md)
**Smoke test runbook**: [2209-design-references-spec-plan.smoke-test.md](../../../testing/workflow/2209-design-references-spec-plan.smoke-test.md)
**Depends on**: #2211 (design opt-in block), #2206 (manifest contract and
verify script), #1994 (spec-stage design assets in the documentation-stage
check). All three are merged and closed.

---

## Summary

**Approach**: Add one read-only reference check to the always-synced workflow
scripts. Its Bash entry point and standard-library Python module do three
things:

- read the design opt-in (#2211);
- parse a spec's `## Design References` section or a plan's `## Design Mapping`
  section;
- ask the #2206 verify script whether each declared screen and state resolves.

It then reports one stage outcome from the spec's stage decision table.

The canonical declaration contract goes into the framework reference
`mockup-framework.md`. Protocols 01 and 02, the spec and plan templates, and
every spec-writer and plan-writer surface point to it and to the check. A new
parity suite fails when a surface drops the rules.

`check-documentation-stage-alignment.sh` gains the single BR12 exception: an
opted-in Knowledge-repository spec PR may carry design-tree files. It reads
the configuration at the PR head only when a spec PR would otherwise be
rejected, so every other PR is checked exactly as today.

**Estimated complexity**: L

**Rationale**: The work adds a new parser-risk module with a stop-or-continue
decision table and changes a readiness-blocking check. It also edits two
protocols, two templates, the framework reference and eight agent and skill
files. Each part is small; together they span many surfaces.

**Dependencies**: #2211, #2206 and #1994 (see the header). No open item
changes the same surfaces (Cross-Cutting Operational Assumption Check).

This repository is not opted in (Verification Log V10). The plan therefore has
no design mapping of its own, and every check in it answers Not applicable for
the template itself.

---

## Settled decisions from the spec

D1 to D11 are settled by the merged spec and are inputs to this plan, not
options. D1 to D6 were decided by the template owner before the spec. D7 to
D11 were derived by the spec and settled when it merged. D9 (spec PR design
tree changes) and D10 (citation source is the spec's own repository) were
approved by the owner on 2026-12-10. The plan cites them by number and does
not restate or reopen them.

---

## Plan decisions

### P1 — Placement: a new script pair in the synced scripts folder

The reference check is
`scripts/development-workflow/design-reference-check.sh` (Bash 3.2 entry
point) plus `scripts/development-workflow/design-reference-check.py`
(standard-library module run as `python3 -I -B`).

Why there:

- A synced consumer gets it automatically. `sync-manifest.yaml` syncs
  `scripts/development-workflow/` with glob `**/*` (V12).
- Specs and plans are owned by `single_repo` and `workflow_hub` repositories,
  and both receive that `hub_only` entry. A `product_repo` never owns specs or
  plans (Protocol 01 and 02 ownership rules), so no `product_repo_injection`
  entry is needed (all three facts: V12). D10 keeps citations in the spec's
  own repository.
- It sits beside `mockup-manifest-verify.sh`, the script it calls. Its suite
  declares `# covers:` lines (L9), and a suite with such a header is not also
  selected by the naming convention, so the header names both files of the
  pair (V13).

The check calls the #2206 verify script through its documented CLI,
`mockup-manifest-verify.sh resolve <manifest> --screen <id> [--state <id>]
--repo-root <root>`. It never imports the verify module, so D3's answers
(Resolves, Does not resolve, Cannot check) come from the verify script itself.
The CLI answers are recorded in V9.

### P2 — Command line

```text
design-reference-check.sh spec <spec-document> [--repo-root <dir>]
design-reference-check.sh plan <plan-document> [--repo-root <dir>]
```

- `--repo-root` defaults to the Git toplevel of the document's folder. A
  document outside the root is a caller error.
- `plan` finds its spec in the plan's own development folder: the single file
  named `1_<slug>_specs.md` or `1_<slug>_specs.doc.md`.
  - Exactly one spec: the plan is spec-backed.
  - No spec: the plan is a refactor plan (BR11), and its own mapping entries
    are the declared set.
  - More than one spec: a caller error.
- The entry point reads the opt-in with `workflow_design_opt_in`, adds a
  `DESIGN_ROOT_PREFIX` line from P10's helper, and pipes the lines to the
  module on stdin. This is the same shape as `mockup-manifest-verify.sh tree`.

### P3 — Output and exit codes

Output is `KEY=value` lines, escaped like `workflow_design_opt_in`:

| Key | When | Value |
| --- | --- | --- |
| `DESIGN_REFERENCES` / `DESIGN_REFERENCES_LABEL` | always | stage outcome code and display label (spec Statuses table) |
| `STAGE` | always | `spec` or `plan` |
| `DOCUMENT` | always | repository-relative path |
| `SPEC_DOCUMENT` | plan, opted in | repository-relative path, or `none` for a refactor plan |
| `DESIGN_PROBLEM_COUNT`, `DESIGN_PROBLEM` (repeated) | Invalid configuration | passed through from `workflow_design_opt_in`, unchanged (AC10) |
| `DESIGN_ROOT`, `DESIGN_HOME` | opted in | from the opt-in |
| `SECTION` | opted in | `present`, `missing`, `duplicate`, `empty`, `both` or `unrecognized_table` |
| `DECLARATION_COUNT` | opted in, section present | number of declaration rows |
| `DECLARATION_<n>` | per row | `<mockup> <screen_id> <state_id or whole screen>` |
| `DECLARATION_<n>_RESULT` / `_RESULT_LABEL` | per row | `resolves`, `does_not_resolve`, `cannot_check` or `malformed`, with labels Resolves, Does not resolve, Cannot check, Malformed |
| `DECLARATION_<n>_DETAIL` | per row that is not Resolves | what is wrong, for example `unknown state` or `link keys out of order` |
| `ACTION_COUNT`, `ACTION` (repeated) | any item needing action | one line per item (P6) |
| `CHECKED_HEAD` | always | `git rev-parse HEAD` of the root, or `unknown` |
| `CHECKED_CLEAN` | always | `true` when `GIT_OPTIONAL_LOCKS=0 git status --porcelain` reports nothing for the document, its spec, the design root and `.ai-dev-workflow.yaml` at the root (the check reads the opt-in and design root from that file in the working tree); `false` or `unknown` otherwise |

Exit codes:

| Exit | Meaning |
| --- | --- |
| 0 | A continuing outcome: Not applicable, No screens affected, All references resolve. |
| 1 | A not-ready or stopped outcome: Section missing, Broken references, Undeclared reference, Mapping incomplete, Invalid configuration. |
| 2 | A caller or environment error, stderr only, empty stdout: usage error, missing or non-UTF-8 document, document outside the root, more than one spec beside a plan, missing `python3`, a failed opt-in read, or exit 2 or a timeout from the verify script. |

When the repository is not opted in, the module prints only the keys marked
`always` and exits 0 without reading the document's contents or looking for a
plan's spec (AC9, BR13). Only the exit 2 causes that arise before the opt-in
is known apply then: a usage error, a missing document, a document outside
the root, missing `python3` and a failed opt-in read. A non-UTF-8 document and
more than one spec beside a plan are caller errors only when the repository
is opted in, because only then are the document and its spec read.

### P4 — Section grammar (parser-risk)

The parser reads the document as UTF-8. It drops a leading BOM and normalizes
CRLF line endings.

**Excluded regions.** The parser removes HTML comments (`<!--` … `-->`,
multi-line) and ignores fenced code blocks before it looks for anything else.
A fence is three or more backticks or tildes. It closes only with the same
character, at least as long as the opening fence (CommonMark).

**Section heading.** The spec section is the ATX heading `## Design
References`. The plan section is `## Design Mapping`. The match is exact text
and case. The heading may have up to three leading spaces and an optional
closing `#` sequence. A heading of another level, or with extra words, is not
the section.

**Section extent.** The section runs until the next heading of level 1 or 2.
If the section heading appears more than once, the result is `SECTION=duplicate`.

**Declaration table.** The section holds at most one GFM pipe table.

- Its header cells, trimmed, must be exactly:
  - spec: `Mockup | Screen id | State id | Link | What changes`;
  - plan: `Mockup | Screen id | State id | Link | Implementation paths | Tasks`.
- Any other table in the section gives `SECTION=unrecognized_table`.
- Leading and trailing pipes are optional. Only `\|` escapes a pipe.
- The delimiter row may carry alignment colons.
- The table ends at the first blank line or at the first line that is not a
  table row.
- One pair of backticks around a cell value is removed.

**No-screen statement.** A line outside the table, comments and fences whose
trimmed text starts with `No screens affected`, followed by the end of the
line, `.`, `:`, a space or an em dash, is the no-screen statement.

**Section validity.**

| Section contents | `SECTION` |
| --- | --- |
| No section | `missing` |
| A section with neither table rows nor the statement | `empty` |
| A section with both | `both` |
| A section with rows only, or with the statement only | `present` |

Every `SECTION` value other than `present` (`missing`, `duplicate`, `empty`,
`both`, `unrecognized_table`) decides stage decision table row 3: Section
missing, not ready. Rows 4 to 8 apply only to `present`.

### P5 — Declaration validity (BR2, BR3, BR4), including link key order

A row is **malformed** (BR7 broken, row 4) when any of the following holds:

- **Mockup cell.** It is empty, or it is not `mockups` or `mockups/<folder>`,
  where `<folder>` is one path segment other than `.` or `..`.
- **Screen cell.** It is empty, or it holds more than one token. Whitespace,
  `,`, `;` and `&` separate tokens.
- **State cell.** It holds more than one token. An empty state cell, or the
  exact text `whole screen`, means the whole screen (BR2).
- **Link cell, count.** It does not hold exactly one inline link
  `[text](target)`. The target may be wrapped in `<>`; a title is not allowed.
- **Link path.** The path is absolute, has a URL scheme, carries a `?` query,
  or does not resolve to the mockup's page. Resolution normalizes the path
  against the document's folder. It must equal
  `<design-root-prefix><mockup>/index.html` and stay inside the root.
- **Link fragment.** The fragment is not exactly `screen=<screen_id>` or
  `screen=<screen_id>&state=<state_id>`, using the declared ids byte for byte.

The fragment rule is how the check reads BR3. BR3 defines the link as the path
"followed by `#screen=<screen_id>&state=<state_id>`" and names no other form.
A fragment in any other spelling does not carry BR3's link, so the declaration
is malformed under BR3's "no link" case. This covers:

- `state` before `screen`;
- a repeated key;
- an empty value;
- the legacy `#<screen_id>` form;
- percent-encoding;
- any extra key, which BR3 also names.

`screen` always comes first. This is the order of the literal form in BR3 and
of the canonical address the viewer writes (`mockup-framework.md`, Address).
It is also exactly the `CITATION_LINK` that `resolve` returns (V9). The detail
for a reversed link is `link keys out of order: expected #screen=<id>&state=<id>`.
Neither D8 nor any other decision needs a spec change for this.

A row that is not malformed is resolved with the verify script against
`<root>/<design-root-prefix><mockup>/mockup-manifest.js`. A missing or
unreadable manifest answers Cannot check (V9), so it is broken and never an
empty inventory. Answers are cached per (mockup, screen, state) within one run.
The check never substitutes another screen, a design-tool name or a default
(D4).

### P6 — Evaluation order and action lines

The module evaluates the spec's stage decision table rows 1 to 8, in order.
The first match decides the outcome.

- Row 4 collects every broken row before deciding, so one run names them all
  (BR6).
- Row 5 (plan only) compares keys `(mockup, screen_id, state_id or whole
  screen)` of the plan's mapping rows with its spec's rows (P7). A plan row
  whose key is not declared is undeclared.
- Row 6 (plan only) fires when a declared key has no mapping row, or when a
  mapping row has an empty `Implementation paths` or `Tasks` cell. Empty means
  blank, or exactly `-`, `–`, `—`, `TBD` or `N/A` (case-insensitive).
- The part of row 5 that covers "a screen the plan would change without
  mapping it" is the author's judgement. The check cannot detect it, and
  Protocol 02 says so (spec, note under the stage decision table).

Each item needing action prints one `ACTION` line:

```text
ACTION=<document>: <mockup> <screen_id> <state_id or whole screen>: <what is wrong>; <label>; <action needed>
```

`<label>` is the verify script's display label (Does not resolve, Cannot
check), or Malformed, Undeclared reference or Mapping incomplete. The action
text for each case:

| Case | Action text |
| --- | --- |
| Unknown screen or state | fix the declaration, or add the screen or state to the mockup and manifest |
| Cannot check | fix the manifest |
| Malformed | correct the declaration |
| Undeclared (spec-backed plan) | amend the spec to declare it (D7) |
| Undeclared (refactor plan) | add it to the plan's own declarations |
| Mapping incomplete | map it with paths and tasks |

### P7 — Plan comparison and refactor plans

- **Spec rows in plan mode.** The check reads the spec's `## Design References`
  section with the P4 grammar and uses every row with a non-empty mockup and
  screen as a declared key. The spec's own stage already validated it, so the
  plan check does not re-judge spec rows.
- **Spec without a section.** The declared set is empty (spec Use Case 2,
  considerations).
- **Spec states no screens.** The declared set is also empty.
- **Plan check.** Plan rows go through P5. AC8 holds because they resolve
  against the manifest in the working tree at the plan head.
- **Refactor plan** (`SPEC_DOCUMENT=none`). The plan's mapping rows are the
  declared set, so row 5 cannot fire. Row 6 still fires on an empty path or
  task cell (BR11, AC7).

### P8 — Canonical contract location

`mockup-framework.md` gains one section, `## Citing designs from specs and
plans`, after Manifest. It is the single canonical statement of:

- the declaration form (P5);
- the link form, with `screen` before `state`;
- the stage decision table and the stage outcomes table, copied from the spec;
- the stop-message form;
- the spec pull request contents table.

Its "Status and ownership" paragraph adds #2209.

Protocols 01 and 02 describe the sections and the stage steps (AC4, AC5) and
link to that section for outcomes and row order, so the table exists in one
place. The template already treats `mockup-framework.md` as the contract that
"later changes … are made here first".

### P9 — Documentation-stage check: the BR12 exception

Changes to `check-documentation-stage-alignment.sh`:

1. Today's per-path rules run first, unchanged. These are the stage allowlist
   and the #1994 `<dev-folder>/assets/` rule.
2. The configuration is consulted only when all of these hold:
   - the stage is `spec`;
   - at least one spec document changed;
   - at least one path is still unexpected after step 1.

   Every other PR, and every spec PR that today's rules accept, triggers no
   new read, call or output (AC9, BR13).
3. The configuration text at the PR head comes from one of two places:
   - In `--input` mode, from the fixture's new optional fields.
     `head_config` is a string holding the file text; absent or `null` means
     no file. `head_config_error: true` means the read failed. A
     non-string `head_config` is a fixture error (exit 1, like other fixture
     errors).
   - In `--pr` mode, from two GitHub REST reads, made lazily in step 2's
     case. `gh api repos/<repo>/git/trees/<headRefOid>` finds the root entry
     whose `path` is `.ai-dev-workflow.yaml` and whose `type` is `blob`.
     `gh api repos/<repo>/git/blobs/<sha>` gives the base64 `content`. No
     entry means no file. A failed call, a non-`base64` encoding or a
     symlink-mode entry (`120000`) counts as a failed read.
4. The text is written to `.ai-dev-workflow.yaml` in a private `mktemp -d`
   folder, which is removed on exit. `workflow_design_opt_in <folder>` then
   gives the outcome, home and root.
5. Only when the outcome is Opted in and the home is `knowledge`, each
   still-unexpected path is accepted when it is a design-tree file. A path is
   a design-tree file when it has no `.`, `..` or empty segment and equals
   one of:
   - `<prefix>README.md`;
   - `<prefix>tokens.json`;
   - a path under `<prefix>mockups/`.

   `<prefix>` comes from P10. Every other outcome, and every other path, is
   unchanged. The configuration file itself stays unexpected (contents table
   row 4).
6. A failed read in step 3 fails closed to today's result. The PR stays
   `mismatch` (exit 8), and the reason gains
   `; the design opt-in at the PR head could not be read, so design tree files were checked as today`.
7. The JSON result gains `design_opt_in` (code, or `unreadable`) and, when
   opted in, `design_home`. The text output gains `DESIGN_OPT_IN=`. Both
   appear only when step 2 ran and the outcome is not Not opted in, so a
   repository without the block sees byte-identical output.

`live_pr_state` requests `headRefOid` in its `gh pr view --json` field list.
The exit-code contract (0 aligned, 8 mismatch, 10 infrastructure, 64 usage) is
unchanged. The usage text gains one sentence on the BR12 exception.

### P10 — Shared design-root prefix helper

`workflow-lib.sh` gains `workflow_design_root_prefix <design_root>`. It applies
the same normalization `workflow_design_opt_in` uses when it validates a root:
backslashes become `/`, then `posixpath.normpath`, run with
`python3 -I -B -c`.

- It prints an empty line for the repository root (`.`).
- Otherwise it prints the normalized root followed by `/`.
- It returns 2 for an empty argument or a missing `python3`.

Both the P9 check and the P2 entry point use it, so the root is normalized in
one place. `workflow_design_opt_in` itself is unchanged.

### P11 — Product repository home: the mockup work item, branch and pull request (D8)

**Disposition**: decided by Luis on 2026-12-10 (Step 7a escalation on PR
#2300, option A). No spec change: D8 only requires the mockup change to merge
first in its own pull request.

With the Product repository home, a screen or state the spec needs but the
manifest lacks is added first, as its own work item:

- The mockup change is its own backlog item, created through the normal
  backlog path (Protocol 00) before the spec stage continues. Call its issue
  identifier `<mockup-item-id>`; `<issue-id>` stays the item whose spec
  declares the design.
- The branch is `feature/<mockup-item-id>-<slug>-mockups`, created from the
  artifact base branch (`develop` in the default workflow) and merged into it.
  This follows the `feature/[slug]` row of
  `docs/best-practices/2-version-control.md` and the AGENTS.md rule that
  tracker-backed branches use the bare issue identifier.
- The pull request says `Refs #<issue-id>` and never uses a closing keyword
  for `<issue-id>`. It may close `<mockup-item-id>`, the item it carries.
- The pull request is an ordinary `feature/*` pull request and follows the
  repository's rules for one, including its release-note fragment. Apart from
  what those rules require, it changes only design-tree files.
- `check-documentation-stage-alignment.sh` reports `not_applicable` for every
  `feature/*` head (V8), so it accepts this PR.
  - A `spec/*` branch would be rejected unless the home is Knowledge (P9).
  - An `implementation-plan/*` branch rejects design-tree files always.
- After it merges, the author runs post-merge cleanup as for any `feature/*`
  PR. Cleanup derives the issue from the branch name, so it closes and moves
  `<mockup-item-id>`, never `<issue-id>`. It also deletes the local and remote
  branch (V18).
- Because the branch carries `<mockup-item-id>`, the nested-artifact guard
  (V17) does not count it as an artifact of `<issue-id>`, so it never blocks
  that item's later implementation branch.
- The spec stage of `<issue-id>` waits until that PR is merged. In the
  meantime it declares nothing that does not yet resolve, so it stops before
  opening its own PR (BR7).
- A branch named `feature/<issue-id>-<slug>-mockups` is not used: cleanup
  would read `<issue-id>` from it and close the declaring item, marking it
  Merged before its spec exists.

Protocol 01 states this convention by name: a separate backlog item, the
`feature/<mockup-item-id>-<slug>-mockups` branch, and `Refs #<issue-id>`. With
the Knowledge repository home, the mockup change stays in the spec PR (D8,
P9). This item creates no backlog item itself; the convention applies to
future work items.

### P12 — Agent and skill surfaces and the parity check (BR14, AC12)

Each spec-writer surface gains one paragraph, and each plan-writer surface
gains one. The paragraph points to the protocol subsection (P13), names the
check command for its stage, and states the hard stop. Surfaces are enumerated
in V1, V2 and V4; the file list is in Layer L8.

A new suite, `tests/test-design-reference-surface-parity.sh`, asserts that the
following hold:

- each spec surface carries `Design references`, `design-reference-check.sh spec`,
  `#screen=<screen_id>&state=<state_id>` and `never substitute`;
- each plan surface carries `Design mapping`, `design-reference-check.sh plan`,
  `Undeclared reference` and `never substitute`;
- the DSH and repo-scoped paths `.agents/skills/workflow-spec-writer/SKILL.md`
  and `.agents/skills/workflow-plan-writer/SKILL.md` resolve to the same text
  as the `.codex` copies;
- Protocol 01, Protocol 02, both templates and `mockup-framework.md` carry
  their sections (AC4, AC5).

The token list is indicative. The implementer may change a token if the
protocol, every surface and the suite change together. Like
`test-plan-authoring-rigor-mirror.sh` (`PLAN_RIGOR_ROOT`, V21), the suite reads every path under an
overridable root (`DESIGN_REFERENCE_PARITY_ROOT`), so a planted-removal run
can prove that it fails.

### P13 — Protocol steps, Document Quality Gate row and currency (BR8)

**Protocol 01** gains `### Design references (opted-in repositories)` under
Step 3:

- when it applies;
- what the spec section holds (template and P8 pointer);
- how new screens or states enter the manifest (Knowledge home: same PR;
  Product home: P11);
- cite, never copy (BR15);
- run the check;
- stop on any non-zero exit (see "When the check runs" below).

**Protocol 02** gains `### Design mapping (opted-in repositories)` under
Step 3:

- copy the spec's rows and map each to paths and tasks;
- D7: stop for a spec amendment;
- BR11: refactor plans declare for themselves;
- run the check;
- the judgement part of row 5 (P6).

**Reading the opt-in first.** The first action of each subsection reads only
the opt-in, with the existing `workflow_design_opt_in` (the V10 command),
before any document is written. Not opted in: nothing else in the subsection
applies and nothing is recorded (BR13). Invalid configuration: the stage stops
and names every block problem (D11). Opted in: the author writes the design
references section (spec) or the design mapping (plan) and only then runs the
reference check. The full check is never the first action, because a document
whose section is not written yet would answer Section missing and stop the
stage before the author reaches the instructions that create the section.

**When the check runs.** Any non-zero exit (P3) stops the stage: exit 1 is
handled as the Gate A matrix says, and exit 2 is a caller or environment error
that is fixed before the check runs again. Neither is read as Not applicable.
In a repository that is not opted in the check still answers Not applicable,
so running it is harmless (AC9). Both protocols run it in three places, after
the section is written and without renumbering any step (other documents cite
step numbers):

- inside the Document Quality Gate step (Protocol 01 "Before opening the draft
  PR"; Protocol 02 Step 5 item 7), where a non-zero exit blocks the commit;
- again after the commit step (Protocol 01 Step 5 item 7; Protocol 02 Step 5
  item 10) on the committed head, which must print `CHECKED_CLEAN=true`;
- before every later push of the document, including review-fix pushes.

**Document Quality Gate row** (opted-in only):

```text
- Design references: <label> - <n> declarations checked at <CHECKED_HEAD short SHA>.
```

A row naming an older head is stale and decides nothing (BR8).

### P14 — AC11 fail-before and pass-after proof at the real-input level

The AC11 cases in `test-check-documentation-stage-alignment.sh` build their
`--input` fixtures from real inputs, not hand-typed file lists. A helper
creates a disposable Git repository in `mktemp -d`:

1. a base commit with a real `.ai-dev-workflow.yaml`;
2. a `spec/<n>-x` branch commit that adds a real spec document and design-tree
   files;
3. the fixture takes `changed_files` from `git diff --name-only base...head`
   and `head_config` from `git show head:.ai-dev-workflow.yaml`.

The suite honours `DOC_STAGE_CHECKER=<path>` (default: the repository
script). The implementation PR records the planted proof in its description:

- Extract the develop scripts folder into a private `mktemp -d` folder with
  `git archive origin/develop scripts/development-workflow | tar -x -C <tmp>`.
  The checker sources `workflow-lib.sh` from its own folder, so a lone copy of
  the script exits 1 on the missing library instead of answering.
- Run the AC11 cases with `DOC_STAGE_CHECKER` pointing at
  `<tmp>/scripts/development-workflow/check-documentation-stage-alignment.sh`.
  The accepted case must FAIL there because the old checker reports
  `mismatch` (exit 8), not because of any other exit.
- Run them against the changed script. They must PASS.

Each planted-violation proof obligation (`REVIEW.md`, "Planted-violation
proof"; `docs/best-practices/3-testing.md`, "Planted-Violation Proofs")
applies to exactly these changed checks, and the proofs are recorded in the
implementation PR before readiness:

- the reference check, proved by the AC2 broken cases;
- the parity suite, proved by planted removal;
- the documentation-stage check, proved as above.

---

## Acceptance criteria coverage

| AC | Delivered by | Proved by |
| --- | --- | --- |
| AC1 | P1-P6 | `test-design-reference-check.sh` resolved case; runbook Step 2 |
| AC2 | P5, P6 | broken cases for each unknown or malformed kind, including reversed keys; runbook Step 3 |
| AC3 | P4 | section `missing`, `empty`, `both`, and the statement case |
| AC4 | P8, P11, P13; L5, L6, L7 | parity suite content assertions; runbook Step 7 |
| AC5 | P8, P13; L6, L7 | parity suite content assertions; runbook Step 7 |
| AC6 | P6, P7 | plan cases for rows 3 to 8 |
| AC7 | P7 | refactor plan cases |
| AC8 | P7 | manifest change after spec, plan reports broken |
| AC9 | P3, P9 | not-opted-in cases; the lazy-read live case; unchanged existing doc-stage cases; runbook Step 6 |
| AC10 | P3 | invalid-block case naming every problem |
| AC11 | P9, P14 | AC11 matrix with the planted fail-before proof; runbook Step 5 |
| AC12 | P12 | parity suite and planted removal; runbook Step 8 |
| AC13 | P1, P3 | snapshot, stub-network and import-allowlist cases |
| AC14 | Implementation Order step 9 | step 9 suites, plus the implementation PR's CI workflow-test run selected by `select-test-suites.sh` (V13); existing T-template case (V19) |

---

## Decision-Gate Consistency Matrix

This plan adds two complex workflow decision gates. Their canonical rows are
the spec's stage decision table and its spec pull request contents table.
This matrix records how the plan realizes them.

**Gate A — reference check stage outcome (P3 to P7).**

| Gate input | Source |
| --- | --- |
| Opt-in outcome, root, home | `workflow_design_opt_in` at the repository root |
| Section state | P4 grammar on the document |
| Per-row validity and citation answer | P5, verify script `resolve` |
| Declared set versus mapping (plan) | P7 |
| Head currency | `CHECKED_HEAD`, `CHECKED_CLEAN` (P13) |

Exit codes for each outcome are defined once, in P3.

| Allowed outcome | Required next action |
| --- | --- |
| Not applicable | Continue as today; record nothing |
| Invalid configuration | Stop; fix every named block problem |
| Section missing | Not ready; complete the section, re-run |
| Broken references | Stop; act on each `ACTION` line |
| Undeclared reference | Stop; spec amendment, or the plan's own declarations for a refactor |
| Mapping incomplete | Not ready; map with paths and tasks, re-run |
| No screens affected | Continue; record the Design references row |
| All references resolve | Continue; record the Design references row |
| Caller or environment error (exit 2, P3) | Stop; fix the call or the environment, re-run |

Mirror surfaces:

- `mockup-framework.md` (canonical, P8);
- Protocols 01 and 02 (P13);
- both templates;
- `scripts/development-workflow/README.md`;
- the eight surface files in L8.

Examples: the test cases in Testing Strategy, one per outcome.

**Gate B — documentation-stage check for a spec PR (P9).**

| Gate input | Source |
| --- | --- |
| Stage | head branch prefix |
| Spec document changed | today's allowlist |
| Opt-in outcome, home, root | P9 step 3 and 4 |
| Path class | P9 step 5 |
| Read failure | P9 step 6 |

Exit codes are unchanged (P9, last paragraph).

| Allowed outcome | Required next action |
| --- | --- |
| `aligned` | Step 8a continues |
| `mismatch` | `needs-fixes`; remove the files or escalate |
| infrastructure error | Retry the checker |

Mirror surfaces: the script usage text, the P8 contents table, and Protocol 01
P13 text. Protocol 91 Step 8a and Protocol 92 are unchanged consumers (Factual
claim evidence, Rule 5). Examples: the AC11 matrix cases.

---

## Verification Log

All commands ran at repository revision `87d5c837` (origin/develop at plan
start), on 2026-12-10.

| ID | Check | Command / query | Result |
| --- | --- | --- | --- |
| V0 | Repo revision | `git rev-parse --short HEAD` | `87d5c837` |
| V1 | Spec-stage surfaces | `git grep -l "01-generate-spec-protocol" -- .claude .cursor .codex .agents` | `.claude/agents/product-manager.md`, `.codex/skills/workflow-spec-writer/SKILL.md`, `.cursor/agents/product-manager.md`, `.cursor/commands/generate-new-feature.md`, `.cursor/rules/workflow.mdc` |
| V2 | Plan-stage surfaces | `git grep -l "02-generate-implementation-plan-protocol" -- .claude .cursor .codex .agents` | `.claude/agents/tech-lead.md`, `.codex/skills/workflow-plan-writer/SKILL.md`, `.cursor/agents/tech-lead.md`, `.cursor/commands/generate-implementation-plan.md`, `.cursor/rules/workflow.mdc` |
| V3 | Protocol 02 cross-cutting live search | `grep -rl "02-generate-implementation-plan-protocol\|03-implement-development-protocol" .claude/agents/ .cursor/agents/ .codex/skills/` | `.claude/agents/tech-lead.md`, `.cursor/agents/developer.md`, `.cursor/agents/tech-lead.md`, `.codex/skills/workflow-plan-writer/SKILL.md`, `.claude/agents/developer.md`, `.codex/skills/workflow-implementer/SKILL.md` |
| V4 | DSH and repo-scoped skill paths | `git ls-files -s .agents/skills/workflow-spec-writer .agents/skills/workflow-plan-writer` | both mode `120000` (symlinks) to `../../.codex/skills/workflow-spec-writer` and `../../.codex/skills/workflow-plan-writer`; the DSH column of the AGENTS.md Workflow Commands table names the `workflow-spec-writer` and `workflow-plan-writer` skills for Write Spec and Write Plan (`grep -n -e "Write Spec" -e "Write Plan" AGENTS.md`, lines 73 and 74) |
| V5 | No reference check or section exists | `git grep -n -i "design references\|design mapping\|design-reference" -- scripts docs/workflow .claude .cursor .codex REVIEW.md AGENTS.md`; `git ls-files 'scripts/development-workflow/*design*'` | Only prose about graphical design assets: `design-assets.md`, `smoke-tester.md` (Claude and Cursor), workflow `README.md`, Protocol 00. No `Design References` or `Design Mapping` heading, and the `ls-files` listing returns only paths under `scripts/development-workflow/tests/` (the #2206 fixture files and `test-workflow-design-opt-in.sh`), so no design script exists beside the other helpers |
| V6 | No protocol, template or surface cites `screen_id` | `git grep -l "screen_id" -- docs/workflow/development-workflow/protocols docs/workflow/development-workflow/templates .claude .cursor .codex` | no match (exit 1) |
| V7 | Documentation-stage check consumers | `git grep -n "check-documentation-stage-alignment" -- ':!docs/specs/developments' ':!CHANGELOG.md' ':!scripts/development-workflow/tests/fixtures'` | Protocol 91 Check 3.7 (runs `--pr --json`, branches on exit 8 and non-zero); Protocol 92 readiness checklist and `needs-fixes` conditions; Protocol 03 step 4 (`--pr`); `.claude`, `.cursor` `automated-reviewer-loop.md`, `developer.md`, `tech-lead.md`; `.codex/skills/workflow-plan-writer` and `workflow-reviewer-loop` (prose pointers); two smoke runbooks (1206, 1312) running its suite; `sync-manifest.yaml` exemption reasons; its own test suite; the script itself; `workflow-lib.sh` line 5152, a comment on a helper the check calls (not a consumer) |
| V8 | Today's stage selection and allowlist | `sed -n 118,196p scripts/development-workflow/check-documentation-stage-alignment.sh` | `stage_for_head` gives `spec`, `plan` or `not_applicable` (every other prefix, including `feature/*`). The spec allowlist is the spec document plus `<dev-folder>/assets/` with a same-folder spec (#1994). No configuration is read anywhere in the script (`grep -n -i "design\|ai-dev-workflow" …` matches only the #1994 asset helper `spec_design_asset_allowed`, its comment and call, and the usage text) |
| V9 | Verify script `resolve` answers | `bash scripts/development-workflow/mockup-manifest-verify.sh resolve <FX>/design/mockups/intent-app/mockup-manifest.js --screen <s> [--state <t>] --repo-root <FX>` with `FX=scripts/development-workflow/tests/fixtures/mockup-manifest-verify` | `login-email`/`invalid` gives `resolves`, `CITATION_LINK=#screen=login-email&state=invalid`, exit 0. `home` (no state) gives `resolves`, `#screen=home`. `login-email`/`nope` gives `does_not_resolve`, `unknown_state`, exit 1. Unknown screen gives `unknown_screen`, exit 1. A missing manifest gives `cannot_check`, `manifest_does_not_conform`, exit 1 |
| V10 | Template is not opted in | `bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_design_opt_in "$PWD"'` | `DESIGN_OPT_IN=not_opted_in` |
| V11 | Root `.` is a valid opt-in | the same helper on a scratch folder whose `.ai-dev-workflow.yaml` sets `root: .`, `home: knowledge`, `kind: design-intent` | `DESIGN_OPT_IN=opted_in`, `DESIGN_ROOT=.` |
| V12 | Sync placement and role selection | `sed -n 109,112p sync-manifest.yaml`; `sed -n 21,25p scripts/development-workflow/select-sync-manifest-entries.py`; `grep -n "product_repo" docs/workflow/development-workflow/protocols/01-generate-spec-protocol.md docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md` | The entry, under `always_sync`, is `path: scripts/development-workflow/`, `glob: "**/*"`, `mode_scope: hub_only`. `ROLE_SCOPE_SELECTION` gives `single_repo` every scope, `workflow_hub` `shared` and `hub_only`, and `product_repo` `shared` and `product_repo_injection`. Protocol 01 (line 51) and Protocol 02 (line 28) send `product_repo` mode to the hub owner instead of authoring specs or plans |
| V13 | Suite selection by name | `sed -n 24,26p scripts/development-workflow/select-test-suites.sh`; `grep -n COVERS_HEADER_LINES= scripts/development-workflow/select-test-suites.sh`; `grep -n 'declared" -eq 0' scripts/development-workflow/select-test-suites.sh` | `test-<name>.sh` covers `<name>.sh` and `<name>.py` only when it has no `# covers:` header (line 24, and the `declared -eq 0` fallback at line 299 of `suite_patterns`); `# covers:` headers are read in the first 60 lines |
| V14 | Live-mode mock argv | `grep -n 'pr\\ view\\ 42' scripts/development-workflow/tests/test-check-documentation-stage-alignment.sh` | line 254 matches `--json number,headRefName,baseRefName,title`; P9 changes this field list, so the mock must change with it |
| V15 | Same-surface open PRs | `gh pr list --state open --limit 100 --json number,headRefName --jq length` at 2026-12-10T15:22:37Z | `0` |
| V16 | Spec and plan template headings | `grep -n "^## " docs/workflow/development-workflow/templates/spec-template.md docs/workflow/development-workflow/templates/implementation-plan-template.md` | spec: `## UX Rules` is followed by `## Statuses / Enum Values`; plan: `## Cross-Cutting Operational Assumption Check` is followed by `## Layer-by-Layer Changes` |
| V17 | Guard stage matching | `sed -n 127,142p scripts/development-workflow/run-nested-artifact-guard.sh` | `branch_matches_issue` matches `(feature\|fix\|refactor\|hotfix\|spec\|implementation-plan\|backport/hotfix)/(<key>-)?<issue>($\|-)`; `artifact_stage` maps `feature/*` to `implementation` |
| V18 | Cleanup deletes the remote branch | `grep -n "push origin --delete" scripts/development-workflow/post-merge-cleanup.sh` | line 610 |
| V19 | Template-not-opted-in assertion exists | `sed -n 462,472p scripts/development-workflow/tests/test-workflow-design-opt-in.sh` | case `T-template template repository is not opted in` |
| V20 | Cleanup reads the issue from the branch name | `sed -n 1278,1283p scripts/development-workflow/post-merge-cleanup.sh` | `^(fix\|feature\|feat\|hotfix\|refactor)/([0-9]+)($\|-)` sets `ISSUE_NUMBER` and `BRANCH_TYPE=implementation`, so `feature/<N>-…-mockups` acts on issue N (P11) |
| V21 | Workflow-test triggers and the mirror suite's root override | `sed -n 89,96p .github/workflows/workflow-tests.yml`; `grep -n "PLAN_RIGOR_ROOT" scripts/development-workflow/tests/test-plan-authoring-rigor-mirror.sh` | `pull_request` `paths:` lists only `scripts/development-workflow/**` and `.github/workflows/workflow-tests.yml`; `schedule` has the nightly full run, cron `17 4 * * *`. The mirror suite sets `ROOT="${PLAN_RIGOR_ROOT:-$REPO_ROOT}"` (line 33) |
| V22 | Closing-keyword sibling check scope | `sed -n 243,246p scripts/development-workflow/validate-closing-keyword-scope.sh`; `sed -n 429,437p` of the same file | Siblings are read from `pulls?state=open` only, and `owners_of_issue` returns open PRs whose head branch names the issue. A wrong `Closes #<issue-id>` on the mockup PR therefore warns only while a PR of `<issue-id>` is open, and under P11 none is open yet (P11, Risks) |

Residual verification strategy (surface sweep, BR14): the implementation PR
re-runs V1 and V2 at its head. Every path listed must either:

- be in L8 and pass the parity suite; or
- be `.cursor/rules/workflow.mdc`, excluded under L8's rationale.

The evidence source is the parity suite output plus the re-run V1 and V2
listing, both recorded in the implementation PR description before readiness.

---

## Factual claim evidence

**Rule 5 — consumers of the changed documentation-stage check.** The consumer
enumeration is V7, from a search over the whole tracked tree, excluding only
historical development folders, the changelog and fixtures. The outcome at
each consumer after P9:

| Consumer | Path through the chain | Outcome after the change |
| --- | --- | --- |
| Protocol 91 Check 3.7 | `--pr --json`, then branch on exit 8, then other non-zero | Opted-in Knowledge spec PR whose only extra files are design-tree files: exit 0, so Step 8a continues to the next check. Before the change it was exit 8, then `needs-fixes`. Every other PR keeps its exit code. A failed configuration read stays exit 8 (P9 step 6) and is never a new exit 10. |
| Protocol 92 readiness checklist and `needs-fixes` conditions | reads Protocol 91's result | Same as the Protocol 91 row; text unchanged |
| Protocol 03 step 4 | `--pr` text mode | Same exit codes. Text output gains `DESIGN_OPT_IN=` only in the cases P9 step 7 names |
| Agent and skill prose pointers (V7) | no invocation | Unchanged |
| Smoke runbooks 1206 and 1312 | run the suite | The suite still passes. Existing cases are unchanged; one live mock argv changes (V14) |

The removed branch: today, a design-tree path in a spec PR falls into the
"unexpected" bucket. After P9, only the opted-in Knowledge-home case moves it
to "accepted". Every other input still lands in the unexpected bucket with
today's reason.

**Rule 6 — scoped obligations.**

| Obligation | Governed scope | Discharge point |
| --- | --- | --- |
| Read the opt-in, then run the reference check and act on its outcome | Reading: every spec and plan stage, as the first action of its subsection (`workflow_design_opt_in`, P13, BR1). Running and acting: every spec and plan document in a repository whose opt-in is Opted in, once its section is written | Opt-in read: start of the Protocol 01 and 02 Step 3 subsection. Check: the Document Quality Gate step, and again after the commit step (P13) |
| Re-run before a later push | Every push of a spec or plan document branch after the first, including review-fix pushes | The pushing agent, before `git push`, per the P13 subsection text |
| Read the configuration at the PR head | Spec-stage PRs with a spec document and at least one path still unexpected after today's rules | P9 step 2 inside `classify_state` |
| Track the mockup change as its own item and reference, never close, the declaring item | Product-home mockup changes: their backlog item, `feature/<mockup-item-id>-<slug>-mockups` branch and `Refs #<issue-id>` PR | Protocol 01 Step 3 subsection, when the spec author finds a missing screen or state (P11) |
| Record fail-before and pass-after proofs | The three changed checks named in P14 | Implementation PR description, before `ready-for-human-review` |
| Keep the parity tokens aligned | The eight L8 files, Protocols 01 and 02, both templates and `mockup-framework.md` | `test-design-reference-surface-parity.sh` in every run that selects it |

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Repository mode and artifact owner | `single_repo` (no `mode` key); this repository owns spec and plan | `.ai-dev-workflow.yaml`; runner handoff | 2026-12-10T15:22Z, `87d5c837` | Current invocation (#2209 only); open PRs touching the configuration: none (V15) | `Verified` |
| Approved artifact base | `develop` | runner handoff; AGENTS.md branching | 2026-12-10T15:22Z, `87d5c837` | Current invocation; open PRs: none (V15) | `Verified` |
| Template opt-in state | Not opted in (V10) | `workflow_design_opt_in` on `.ai-dev-workflow.yaml` | 2026-12-10T15:22Z, `87d5c837` | Open PRs changing `.ai-dev-workflow.yaml`: none (V15) | `Verified` |
| Verify script citation contract | `resolve` answers and exit codes in V9 | `mockup-framework.md` Manifest section; scripts README | 2026-12-10T15:22Z, `87d5c837` | Open PRs touching `mockup-manifest-verify.*`: none (V15) | `Verified` |
| Documentation-stage check contract | exit codes as stated in P9 (last paragraph); spec allowlist in V8 | the script; Protocol 91 Check 3.7 | 2026-12-10T15:22Z, `87d5c837` | Open PRs touching the script: none (V15) | `Verified` |

The implementation stage re-verifies these rows at its start (Protocol 03).

---

## Layer-by-Layer Changes

### L1 — `scripts/development-workflow/workflow-lib.sh` (P10)

- [ ] Add `workflow_design_root_prefix` beside `workflow_design_opt_in`, with a
  header comment stating its contract.

### L2 — `scripts/development-workflow/design-reference-check.sh` (new) (P1-P3)

Shell contract: `bash`.

- [ ] Validate the subcommand, the document and `--repo-root`. Usage errors
  exit 2.
- [ ] Resolve the root. Read the opt-in. When opted in, add
  `DESIGN_ROOT_PREFIX`.
- [ ] Pipe the lines into the module with the verify script path. Pass the
  module's exit status through.
- [ ] Fail closed when the opt-in read fails, as `mockup-manifest-verify.sh
  tree` does.

### L3 — `scripts/development-workflow/design-reference-check.py` (new) (P3-P7)

- [ ] Standard library only.
- [ ] Section parser (P4).
- [ ] Row validation (P5).
- [ ] Resolution through `subprocess.run` of the verify script. Timeout 60 s;
  stdin `DEVNULL`.
- [ ] Evaluation (P6, P7).
- [ ] Output (P3).
- [ ] Head and clean probes with `GIT_OPTIONAL_LOCKS=0`.
- [ ] It writes no file and opens no socket.

### L4 — `scripts/development-workflow/check-documentation-stage-alignment.sh` (P9)

Shell contract: `bash`.

- [ ] Request `headRefOid` in `live_pr_state`. Store `head_sha`, `repo` and a
  live marker in the state JSON.
- [ ] Add the lazy configuration read, the private temp folder with an `EXIT`
  trap, the design-tree path test, the fallback reason and the optional output
  fields.
- [ ] Update the usage text.

### L5 — `docs/workflow/development-workflow/mockup-framework.md` (P8)

- [ ] Add `## Citing designs from specs and plans`, with:
  - the declaration form;
  - the link form, with `screen` before `state`;
  - the stage decision table, stage outcomes and stop-message form;
  - the spec pull request contents table;
  - the Product-home rule: a separate mockup work item, its
    `feature/<mockup-item-id>-<slug>-mockups` branch and a `Refs #<issue-id>`
    PR (P11).
- [ ] Add #2209 to "Status and ownership".

### L6 — Protocols and templates (P13)

- [ ] `protocols/01-generate-spec-protocol.md`: the Step 3 subsection, the
  Document Quality Gate bullet and row example, and one sentence after Step 5
  item 7.
- [ ] `protocols/02-generate-implementation-plan-protocol.md`: the Step 3
  subsection, the Step 5 item 7 bullet and row example, and one sentence
  after Step 5 item 10.
- [ ] `templates/spec-template.md`: `## Design References` after `## UX Rules`
  (V16).
  - A `<!-- Delete this section unless .ai-dev-workflow.yaml has a design
    block … -->` comment, which matches Protocol 01's placeholder grep.
  - The five-column table with one placeholder row.
  - The commented alternative `No screens affected.`
  - Show example links in code spans or inside the comment.
- [ ] `templates/implementation-plan-template.md`: `## Design Mapping` after
  the Cross-Cutting Operational Assumption Check (V16). Same pattern, with the
  six-column table.

### L7 — Framework and scripts documentation

- [ ] `scripts/development-workflow/README.md`: a `design-reference-check.sh`
  section after `mockup-manifest-verify.sh`, with arguments, keys, exit codes
  and suite. Add a new short `check-documentation-stage-alignment.sh` section
  stating the BR12 exception. The README has no section for that check today
  (V7 lists no README match).
- [ ] `docs/workflow/development-workflow/README.md`: extend the
  `mockup-framework.md` bullet with "and how specs and plans cite screens and
  states".

### L8 — Agent and skill surfaces (P12)

Full enumeration from V1 to V4 (Protocol 02 cross-cutting checklist rule).
The eight files are V1's five paths and V2's five paths, each without
`.cursor/rules/workflow.mdc`; the two remaining sets of four are disjoint.
The `.agents` symlinks (V4) are extra read paths for two of them, not extra
files.

| File | Runner | Change |
| --- | --- | --- |
| `.claude/agents/product-manager.md` | Claude Code | spec paragraph |
| `.cursor/agents/product-manager.md` | Cursor | spec paragraph |
| `.cursor/commands/generate-new-feature.md` | Cursor | spec paragraph |
| `.codex/skills/workflow-spec-writer/SKILL.md` | Codex; DSH and repo-scoped through the `.agents/skills/workflow-spec-writer` symlink (V4) | spec item |
| `.claude/agents/tech-lead.md` | Claude Code | plan paragraph |
| `.cursor/agents/tech-lead.md` | Cursor | plan paragraph |
| `.cursor/commands/generate-implementation-plan.md` | Cursor | plan paragraph |
| `.codex/skills/workflow-plan-writer/SKILL.md` | Codex; DSH and repo-scoped through the `.agents/skills/workflow-plan-writer` symlink (V4) | plan item |

Verified and not changed:

- `.cursor/rules/workflow.mdc` only maps stages to protocol files (V1, V2).
- V3's developer surfaces (`.claude/agents/developer.md`,
  `.cursor/agents/developer.md`, `.codex/skills/workflow-implementer/SKILL.md`)
  and `protocols/03-implement-development-protocol.md`: this item adds no
  developer obligation. The plan's Design Mapping is read like any other plan
  section, and implementation-side fidelity is #2213 and #2216.
- `REVIEW.md` and the spec and plan reviewer surfaces: the review gate is #2212
  (D5, Out of Scope).
- `design-assets.md` is owned by #2210 (spec, Dependencies).

### L9 — Tests

- [ ] `scripts/development-workflow/tests/test-design-reference-check.sh` (new).
  End-to-end suite over disposable repositories. Its `# covers:` lines name
  `design-reference-check.sh` and `.py`, `workflow-lib.sh`,
  `mockup-manifest-verify.sh` and `.py`, the reused
  `tests/fixtures/mockup-manifest-verify/**` tree, and
  `tests/test-design-reference-check.py`. The header replaces the naming
  convention (V13), so it must name the check pair itself. It runs the Python
  file below.
- [ ] `scripts/development-workflow/tests/test-design-reference-check.py` (new).
  Parser unit tests that load the module by path with `importlib`.
- [ ] `scripts/development-workflow/tests/test-design-reference-surface-parity.sh`
  (new), with `# covers:` lines for every file it reads.
- [ ] `scripts/development-workflow/tests/test-check-documentation-stage-alignment.sh`:
  - the AC11 matrix and the real-input fixture helper (P14);
  - the `DOC_STAGE_CHECKER` override;
  - the updated live mock and two live cases (P9 trees and blobs read; lazy
    no-read);
  - `# covers:` lines for the checker and `workflow-lib.sh`.

### L10 — Release note

- [ ] `changelog.d/2209.added.design-references-spec-plan.md` (Implementation
  Order step 8).

---

## Testing Strategy

**Test types**: unit (parser), end-to-end CLI over disposable repositories,
documentation-stage fixtures built from real Git inputs, doc-parity, and the
manual smoke runbook.

**Coverage intent** (indicative; none of the lists below is binding):

- **Stage outcomes.** One case per outcome of Gate A, for both stages where
  the row applies. This includes the row-4-before-row-5 ordering case (an
  undeclared and unresolvable plan row reports Broken references) and the
  spec-without-section case.
- **Broken kinds.** One case for each AC2 kind, and one multi-row document
  showing every broken row named in one run (BR6). The kinds are: unknown
  screen, unknown state, a state on a screen without states, a non-conforming
  manifest, a missing manifest, and every P5 malformed kind, including
  reversed key order.
- **Configuration.** Not opted in (the document is not even parsed), invalid
  with several problems named, and the template repository itself.
- **Head currency (BR8).** `CHECKED_CLEAN=false` when the only uncommitted
  change is to `.ai-dev-workflow.yaml` (for example a changed `design.root` or
  a removed design block), while the document, its spec and the design tree
  are committed; and `true` once that change is committed or reverted.
- **Safety (AC13).** A before-and-after snapshot of the disposable repository,
  including `.git/index`. Stub `gh`, `curl` and `wget` early in `PATH` that
  record any call, with none expected. An `ast` scan of the module's imports
  against a standard-library allowlist without `socket`, `http`, `urllib`,
  `ssl` or `ftplib`.
- **Documentation-stage check (AC11).**
  - Real-input cases (P14): opted-in Knowledge with root `design/`; the same
    with a non-tree file under the root; root `.` with `scripts/build.sh`;
    Product home; not opted in; invalid block; no spec document; the
    configuration file in the PR.
  - Inline cases: unsafe segments, a failed read, and a plan stage with
    design files.
  - Two live cases. Assert the absence of any `git/trees` call when today's
    rules already accept the PR.

**Proportionality (Gate B self-check)**: the scaffolding is larger than a
documentation-only change would warrant. The deliverable, though, includes a
parser module whose wrong answer either stops an authoring stage or admits an
unresolved design. It also includes a change to a readiness-blocking check.
Protocol 02 makes per-edge-case unit tests mandatory for parser-risk work. The
suites reuse the #2206 fixture tree (`tests/fixtures/mockup-manifest-verify/design`)
by copying it into each case folder, and write documents inline, so no new
committed fixture tree is planned.

**Smoke test runbook**: `docs/testing/workflow/2209-design-references-spec-plan.smoke-test.md`

**Regression suite**: no e2e regression suite applies to workflow scripts.
The workflow test harness selects the new suites by name and `# covers:`
headers (V13).

### Parser-risk addendum (Step 3 classifier applies)

Classification: a new module parses Markdown sections, GFM tables and link
fragments (the Protocol 02 structured-text scanning signal).

**Edge-case enumeration** (each maps to at least one unit test in
`tests/test-design-reference-check.py`):

| # | Construct | Concrete input | Expected |
| --- | --- | --- | --- |
| E1 | Heading boundary | `### Design References`; `## Design References (mockups)`; `## design references` | not the section |
| E2 | Heading variants | `  ## Design References ##`; `## Design References` with trailing spaces | the section |
| E3 | Heading in a fence | `## Design References` inside a fenced block, and a fence closed by a longer fence (CommonMark) | ignored |
| E4 | Mismatched fence | a backtick fence "closed" by `~~~` | still open; following lines ignored |
| E5 | Comment-only section | the template comment holding a table | `SECTION=empty` |
| E6 | Duplicate section | two `## Design References` headings | `SECTION=duplicate` |
| E7 | Section end | a `### Notes` subsection, then `## Statuses` | the table is read up to `## Statuses` |
| E8 | Both | table rows plus `No screens affected.` | `SECTION=both` |
| E9 | Statement lookalikes | `No screens affected: docs only` (accepted); `No screens affectedness` and `no screens affected` (not accepted) | as stated |
| E10 | Header mismatch | `Screen ID` instead of `Screen id`; a missing `Tasks` column | `SECTION=unrecognized_table` |
| E11 | Pipes | `\|` inside a "What changes" cell; a row without leading or trailing pipes | parsed as one cell; parsed |
| E12 | Backticks | `` `login-email` `` in the screen cell | `login-email` |
| E13 | Several tokens | state cell `empty, invalid`; `empty invalid`; `empty&invalid` | malformed |
| E14 | Whole screen | state cell empty; `whole screen` | whole screen |
| E15 | Key order | `#state=invalid&screen=login-email` | malformed, `link keys out of order` |
| E16 | Fragment variants | repeated `screen`; `screen=`; legacy `#login-email`; `%2D` in an id; `&viewport=phone` | malformed |
| E17 | Link path | `?x=1`; absolute `/design/…`; `https://…`; a path to another mockup; a path leaving the root; an equivalent path with `./` and `..` that still names the same `index.html` | malformed, except the last, which is valid |
| E18 | Link count | two links in the cell; a bare URL; no link | malformed |
| E19 | Encoding | CRLF document; UTF-8 BOM | parsed as LF; parsed |
| E20 | Empty mapping cells | `-`, `—`, `TBD`, `n/a` and blank in `Tasks` | empty, so Mapping incomplete |
| E21 | Mockup cell | `mockups/web/extra`; `mockups/..`; `design/mockups/web` | malformed |

Unit test mapping: `scripts/development-workflow/tests/test-design-reference-check.py`
holds one `unittest` method per row E1 to E21, named `test_e<n>_<topic>`. The
CLI-level outcomes are tested in `test-design-reference-check.sh`.

Suppression semantics: not applicable. The grammar has no suppression
directive.

### Concurrent-event-source addendum

Not applicable. Each script runs once, synchronously, with no listeners,
timers, queues or shared mutable state across execution contexts. The only
subprocesses are sequential verify-script calls and Git probes.

---

## Seed Data

None. The tests use disposable repositories, the existing #2206 fixture tree
and inline documents.

---

## Documentation Updates

- [ ] `docs/workflow/development-workflow/mockup-framework.md` — the canonical
  section (L5).
- [ ] `scripts/development-workflow/README.md` — the new script and the BR12
  note (L7).
- [ ] `docs/workflow/development-workflow/README.md` — the `mockup-framework.md`
  bullet (L7).
- [ ] No change to `docs/project/`, `docs/best-practices/` or `AGENTS.md`. The
  branch table in `2-version-control.md` already covers `feature/*` (P11).
  `design-assets.md` stays with #2210.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A surface-only edit (for example to `.claude/agents/*`) does not start the workflow test harness on its PR, because CI path filters only cover `scripts/development-workflow/**` and the workflow file (V21) | Med | Med | The parity suite still runs in the nightly full run and on any PR touching scripts (V21). This is the same exposure as `test-plan-authoring-rigor-mirror.sh`. Recorded, not changed here (out of this item's scope: CI configuration, spec Out of Scope) |
| The PR head moves between `gh pr view` (oid) and `gh pr diff` | Low | Low | Pre-existing race. Protocol 91 runs Check 3.7 on every pass, so the next pass reads a consistent head |
| With design root `.`, the project `README.md` counts as the design README, so a spec PR may change it | Low | Low | Spec-defined (BR12 with the root at the repository root, AC11). Stated in `mockup-framework.md` |
| An author names the mockup branch after the declaring item, or writes a closing keyword for it, so cleanup or the merge closes that item early | Med | Med | P11 requires a separate backlog item, `feature/<mockup-item-id>-<slug>-mockups` and `Refs #<issue-id>`; Protocol 01 and `mockup-framework.md` state it. The closing-keyword sibling check is no backstop here, because the declaring item has no open PR while the mockup PR is open (V22) |
| Review-fix pushes skip the re-run | Med | Med | P13 text in both protocols and every surface paragraph; the stale-row rule (BR8) |
| A fragment written in another key order is rejected although the viewer opens it | Med | Low | P5 detail text names the expected order; the templates show the form |

---

## Code Samples

```python
# Illustrative — adapt during implementation. Evaluation order of P6.
def evaluate(optin, section, rows, declared=None):
    if optin.code == "not_opted_in":
        return "not_applicable"
    if optin.code == "invalid":
        return "invalid_configuration"
    if section.state != "present":
        return "section_missing"
    if any(r.result != "resolves" for r in rows):
        return "broken"
    if declared is not None and any(r.key not in declared for r in rows):
        return "undeclared_reference"
    if declared is not None and mapping_incomplete(rows, declared):
        return "mapping_incomplete"
    return "no_screens" if section.no_screens else "resolved"
```

```bash
# Illustrative — adapt during implementation. P9 step 5 path test.
design_tree_file() {
  local prefix="$1" path="$2"
  path_has_unsafe_segment "$path" && return 1
  case "$path" in
    "${prefix}README.md" | "${prefix}tokens.json") return 0 ;;
    "${prefix}mockups/"?*) return 0 ;;
  esac
  return 1
}
```

For a refactor plan, `declared` is the plan's own row set. Row 6 then
evaluates only the empty-cell condition.

---

## Implementation Order

Commit after each completed step group, so an interrupted run has a
recoverable checkpoint.

1. L1: the `workflow_design_root_prefix` helper.
2. L2 and L3: the reference check and its two test files (L9). Run
   `bash scripts/development-workflow/tests/test-design-reference-check.sh`
   and confirm every case passes. Record the AC2 planted proof: corrupt one
   resolving declaration and confirm the suite case reports Broken
   references. Commit.
3. L4 and its tests (L9). Run the documentation-stage suite twice: once with
   `DOC_STAGE_CHECKER` pointing at the develop copy, where the AC11 accepted
   case must fail, and once against the changed script, where every case must
   pass (P14). Commit.
4. L5 and L6: the canonical section, protocols and templates. Commit.
5. L8 and the parity suite (L9). Confirm it passes. Then run it with
   `DESIGN_REFERENCE_PARITY_ROOT` pointing at a temp copy with one surface
   paragraph removed, and confirm it fails. Commit.
6. L7: the documentation updates. Commit.
7. Re-run V1 and V2 at the head and record the residual sweep evidence
   (Verification Log, residual strategy).
8. L10: add `changelog.d/2209.added.design-references-spec-plan.md` with this
   body:

   ```markdown
   - **Specs and plans cite mockup screens and states by id** (#2209): in a repository opted in to the HTML Mockup Framework, a spec lists every affected screen and state in a Design References section, with a `#screen=<screen_id>&state=<state_id>` link, and a plan maps each one to implementation paths and tasks in a Design Mapping section. The new `design-reference-check.sh` resolves every declaration through `mockup-manifest-verify.sh` and stops the stage on a broken, undeclared or unmapped reference instead of letting it guess. A spec pull request in a repository opted in with the Knowledge repository home may now carry design-tree files with its spec. Repositories without the `design` block see no change.
   ```

9. Run, and confirm each passes:
   - the three suites above;
   - `test-mockup-manifest-verify.sh`, `test-workflow-design-opt-in.sh`,
     `test-check-sync-manifest-coverage.sh` and `test-select-test-suites.sh`;
   - `shellcheck` on the changed scripts;
   - `markdownlint-cli2` and the heuristic lint on changed Markdown;
   - `python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`.

   Then walk the smoke runbook (AC14).
