# Design assets and living mockups: cite the design tree, copy only snapshots — Implementation Plan

**Spec**: [1_2210-design-assets-mockup-framework_specs.md](1_2210-design-assets-mockup-framework_specs.md)
**Smoke test runbook**: [2210-design-assets-mockup-framework.smoke-test.md](../../../testing/workflow/2210-design-assets-mockup-framework.smoke-test.md)
**Issue**: #2210 (part of epic #1470)

---

## Summary

**Approach**: Rewrite `design-assets.md` so it states the three storage modes,
the snapshot-versus-living classification table, the manifest-id citation
rule, the six-step discovery order and the four ordered fidelity cases of the
spec (L1). Then bring every surface that restates the copy, capture, discovery
or fidelity step into line with it, using one shared sentence per rule so the
Claude Code, Cursor and Codex/DSH copies read the same (L2 to L10, binding
sentences B1 to B4 in P3). Nothing is automated: the change is workflow
documentation only, verified by the existing parity suites, the markdown lints
and recorded searches.

**Estimated complexity**: M

**Rationale**: One document is rewritten in substance and short passages
change on the mirrored surfaces the Surface consistency matrix lists. No
script, test or configuration changes. The cost is in keeping the mirrors
identical and in not disturbing the tokens the existing parity suites pin
(V8, Risks R2).

**Dependencies**: None open. #2206 and #1994 are closed, and #2211, #2209 and
#2213 are merged (spec, "Dependencies and Related Items"). If, at
Implementation Order step 1, any of these is reopened or reverted on
`develop`, stop before the first file edit and return the evidence to the
parent orchestrator as `Stale or conflicting`.

**Code-zone exclusion (binding)**: this item edits no file under
`scripts/development-workflow/`, neither `REVIEW.md` nor
`docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md`,
and does not change `docs/workflow/development-workflow/mockup-framework.md`.
Those surfaces belong to #2212 and PR #2326 (and the framework contract, D5).
AC13 checks this at the implementation head (runbook Step 9).

---

## Settled decisions

### From the spec

D1 to D10 are taken as written in the spec's "Resolved Decisions" and are not
restated here. The plan cites them by label.

### Human decisions recorded on 2026-12-15

Authorized by Luis (repository owner), 2026-12-15, and passed to this plan
stage by the parent orchestrator:

| Decision | Disposition |
| --- | --- |
| D7 (copy-step change stays in this item) | Accepted |
| D8 (classification by where the reference, as supplied, lives) | Accepted |
| D9 (a living source in another repository is asked about, not decided silently) | Accepted |
| D10 (in an opted-in repository the spec's declarations decide scope) | Accepted |
| D6 assumption: #1667 builds on #2210, and #2210 does not depend on #1667 | Accepted |
| Deferral of cross-repository design source citation to #2214 (spec Deferral Notes) | Accepted |

The spec's second deferral (retroactive clean-up of earlier copies) did not
request confirmation and stands as written.

---

## Plan decisions

### P1 — `design-assets.md` is the single statement (BR13)

Every rule of the spec lands once, in `design-assets.md` (L1). Other surfaces
either point to it or carry one of the binding sentences in P3, which say the
same thing in fewer words. No surface restates the classification table, the
discovery order list or the fidelity case list.

### P2 — Existing headings of `design-assets.md` stay

The headings `Recognition heuristics`, `Storage layout`, `Migration rule`,
`Issue-body template`, `Capture at /add-backlog-item`, `Discovery order
(agents)`, `Lightweight fidelity checks` and `Non-goals` keep their exact text
so any later link keeps resolving. New material goes under new headings named
in L1. Protocol 02 links to two of these anchors (L6), so they must not move.
V11 records that no file links into `design-assets.md#…` today.

### P3 — Binding sentences for mirrored surfaces

Each sentence below is copied verbatim onto every surface the L-section names
for it, so a reader comparing the Claude Code, Cursor and Codex/DSH copies
finds the same words. Line wrapping may differ; words may not, and no link
or code markup goes inside a binding sentence.

- **B1 (spec-stage copy step, D7)**: "Copy snapshots only: a living design
  source is recorded by its place in the repository and never copied, and a
  reference still waiting for classification is not copied and goes under the
  spec's Open Questions."
- **B2 (backlog capture)**: "record a living design source by its repository
  path (and screen and state ids when its manifest conforms) without
  uploading it"
- **B3 (plan fidelity steps)**: "Write fidelity steps by kind, as its
  Lightweight fidelity checks section says: one naming each snapshot, and one
  naming any other living design source by repository path (and screen and
  state ids when its manifest conforms); a state the spec declares in an
  opted-in repository gets only its declared-state step, and a screen or
  state the spec does not declare, in an opted-in repository's mockup with a
  conforming manifest, gets none."
- **B4 (smoke reading)**: "reading a living design source in the repository
  at the branch under test, never from a stored copy"

B1 is the one-sentence qualification D7 allows; the rest of Protocol 01's
sub-bullet is unchanged.

### P4 — How "conforming manifest" is decided

`design-assets.md` names the existing check that answers it:
`mockup-manifest-verify.sh manifest <manifest-path>` answers Conforms or Does
not conform, and works whether or not the repository is opted in
(`mockup-framework.md`, "Checklist and verify script"; V9 shows it answering
Conforms on the scaffold manifest in this non-opted-in repository). No new
check is added.

### P5 — Surfaces that point to the convention stay unchanged

A surface that only says "discover design assets per `design-assets.md`" and
names no storage mode, copy step, capture step or discovery list already
satisfies BR13 and is not edited. The surface consistency matrix (L-section
"Surface consistency matrix") records each such surface and why.

### P6 — Post-merge QA reads living sources through the convention

Protocol 08 and the post-merge QA agents and skills point to `design-assets.md`
without restating its rules. The merged-base head for post-merge QA (BR7,
Use Case 3) is stated once, in L1's discovery-order text, so Protocol 08 is
not edited.

### P7 — No new tests or tooling

AC13 forbids changes under `scripts/development-workflow/`, where every
workflow test suite lives. Verification is the existing parity suites
(Testing Strategy T1), the markdown lints (T2) and recorded searches (T3).
A documentation-only deliverable gets no custom parser or matcher (Gate B).

---

## Acceptance criteria coverage

| AC | Delivered by | Verified by (runbook step) |
| --- | --- | --- |
| AC1 | L1 parts 2 and 3 | Step 1 |
| AC2 | L1 part 1 | Step 2 |
| AC3 | L1 part 4 | Step 3 |
| AC4 | L1 part 3 | Step 1 |
| AC5 | L1 part 6 | Step 4 |
| AC6 | L4, L5 (B1) | Step 5 |
| AC7 | L1 part 3, L4 | Step 5 (walkthrough) |
| AC8 | L1 part 5, L2, L3 (B2) | Step 6 |
| AC9 | L1 part 7, L6, L7 (B3), L10 | Step 7 |
| AC10 | L1 part 7, L8 (Protocol 04 §3b untouched), code-zone exclusion | Step 7 |
| AC11 | P1, P5, every L-section, residual search T3 | Step 8 |
| AC12 | L1 parts 0 and 1 (BR14; row 6 is today's path; BR12) | Step 9 |
| AC13 | Code-zone exclusion, T1, T2 | Step 9 |

Brief objectives O1 to O10 map through the spec's Coverage Matrix to these
ACs; O9 and O10 are dependency facts recorded above under "Settled
decisions" and "Dependencies".

---

## Decision-Gate Consistency Matrix

This item changes two workflow decisions that have several inputs, ordered
outcomes and mirrored surfaces: how a supplied design reference is classified,
and which fidelity step a reference gets. Both are defined in the spec
(classification table; BR10) and land once in `design-assets.md` (L1).

| Gate | Inputs | Allowed outcomes | Required next action | Mirror surfaces | Examples |
| --- | --- | --- | --- | --- | --- |
| Classification (spec table, first match wins) | Where the reference, as supplied, lives; committed or not; which repository; manifest conforms (P4) | Living design source (rows 1, 2); Waiting for classification (rows 3, 4); Linked reference (row 5); Snapshot (row 6) | Record by path and ids; ask the human once; record the link; attach or stage then copy at the development-folder step | L1 (canonical); L2, L3 (capture, B2); L4, L5 (copy, B1) | The six examples of AC2, walked in runbook Step 2 |
| Waiting for classification at the development-folder step | Human answer present or not; file committed or not | Not copied and listed under Open Questions; becomes row 1, 2 or 6, or a pointer only (row 5 treatment), once the answer (and, for a file to be committed, the commit) exist | Spec author lists it under Open Questions; the first stage that finds the commit records it as living | L1 (canonical); L4, L5 (B1) | Uncommitted mockup answered "will be committed" |
| Fidelity step by kind (BR10, first match wins) | Snapshot or living; repository opted in; spec declares the state; manifest conforms | Step naming the asset; declared-state step only; no step; step naming path and ids | Plan writer writes the step; smoke tester executes it (§3a) or §3b | L1 (canonical); L6, L7 (B3); L8, L9 (B4); L10 | Runbook Step 7 case table |
| Missing living source at the head | Source present at the head; state declared in an opted-in repository | Ask the human once; #2209 reference check decides | Ask once, never fall back to an older copy | L1 only (others point to it) | Runbook Step 4 |

Mirror surfaces marked "point to it" carry no restatement (P5).

---

## Verification Log

All commands ran at repository revision `545847e4` (origin/develop at plan
start, 2026-12-15T14:10Z) unless noted.

| ID | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Repo revision | `git rev-parse --short HEAD` | `545847e4` |
| V2 | Surfaces that name the convention (AC11 population) | `git grep -l -i -e "design-assets" -e "design assets" 545847e4 -- .claude .cursor .codex .agents docs/workflow docs/testing/README.md REVIEW.md AGENTS.md` | The files listed in the Surface consistency matrix, rows M1 to M29, and no other file |
| V3 | Passages on those trees that mention `assets/` or fidelity | `git grep -n -i -e "assets/" -e "fidelity" 545847e4 -- .claude .cursor .codex .agents docs/workflow docs/testing/README.md` | Every hit is on a V2 file, except these unrelated hits (matrix row M30): product-code path prefixes in `.claude/agents/design-reviewer.md`, `.cursor/agents/design-reviewer.md` and Protocol 91 (design-review trigger paths, not this convention); `mockup-framework.md` "Living mockups are cited, never copied" (contract, out of scope, D5); `templates/spec-template.md` "Cite the mockup; never copy it into assets/" (Design References comment, already consistent); `docs/workflow/setup/protocol.md` row 4 (scaffold layout) |
| V4 | Cross-cutting live search (Protocol 02) | `grep -rl "02-generate-implementation-plan-protocol\|03-implement-development-protocol" .claude/agents/ .cursor/agents/ .codex/skills/` | `.claude/agents/developer.md`, `.claude/agents/tech-lead.md`, `.codex/skills/workflow-implementer/SKILL.md`, `.codex/skills/workflow-plan-writer/SKILL.md`, `.cursor/agents/developer.md`, `.cursor/agents/tech-lead.md` |
| V5 | `REVIEW.md`, Protocol 03 and Protocol 91 carry no design-asset rule | `git grep -n -i -e "design asset" -e "design-asset" -e "fidelity" 545847e4 -- REVIEW.md docs/workflow/development-workflow/protocols/03-implement-development-protocol.md docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` | No match (exit 1) |
| V6 | Design opt-in of this repository | `bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_design_opt_in "$PWD"'` | `DESIGN_OPT_IN=not_opted_in` (Not opted in); no Design Mapping section, no declared-state runbook step |
| V7 | DSH/repo-scoped skill copies | `ls -l .agents/skills/` and `git ls-files .codex/skills/add-backlog-item` | `workflow-spec-writer`, `workflow-plan-writer`, `workflow-implementer` are symlinks into `.codex/skills/`; `add-backlog-item` exists only under `.agents/skills/` (no `.codex` copy); `.agents/skills/post-merge-qa/SKILL.md` is a separate file byte-identical to the `.codex` copy (`cmp` exit 0) |
| V8 | Tokens the existing parity suites pin on surfaces this plan edits | Read `scripts/development-workflow/tests/test-design-reference-surface-parity.sh` and `test-design-review-declared-states-parity.sh` | Pinned on edited files: Protocol 01 `Cite, never copy` (Design references subsection, not edited); tech-lead surfaces `workflow_design_opt_in` before `design-reference-check.sh plan`, and `declared-state step`; smoke-tester surfaces `workflow_design_opt_in` before `chrome=off`; the headings `### Declared-state steps (opted-in repositories)` (Protocol 02), `### 3b. Declared-state steps (opted-in repositories)` (Protocol 04) and `### Declared states (opted-in repositories only)` (runbook template). None pins the design-asset passages this plan edits |
| V9 | The conformance check works without the opt-in | `bash scripts/development-workflow/mockup-manifest-verify.sh manifest template/design-scaffold/design/mockups/example-app/mockup-manifest.js` | `MANIFEST_RESULT=conforms`, exit 0 |
| V10 | Same-surface open pull requests | For every open PR (`gh api 'repos/lhpaul/ai-dev-framework-template/pulls?state=open&per_page=100'`), list its files and match them against the V2 files | One open PR, #2326 (`fix/2299-upstream-leasity-patches`); its only match on the filter is `scripts/development-workflow/README.md`, which is not a V2 file. No same-surface conflict |
| V11 | Links into `design-assets.md` anchors | `grep -rIn "design-assets.md#" --exclude-dir=node_modules --exclude-dir=.git . \| grep -v docs/specs/developments` | No match |
| V12 | #2212's plan leaves the developer surfaces alone | `grep -n "developer.md" docs/specs/developments/20261214185311_2212-ux-design-review-gate/2_2212-ux-design-review-gate_implementation-plan.md` | Line 267: Protocol 03, both `developer.md` agents and the `workflow-implementer` skill are unchanged by #2212 |
| V13 | Design references for this item | `gh api repos/lhpaul/ai-dev-framework-template/issues/2210 --jq .body \| grep -c "^## Design assets"`; issue comments; `ls` of the development folder | `0`; no comments; only the spec file (no `assets/`). The runbook has no fidelity step |
| V14 | Command files of the spec, plan and smoke stages carry no design-asset text | `grep -c -i "asset\|fidelity"` on `.cursor/commands/generate-new-feature.md`, `.cursor/commands/generate-implementation-plan.md`, `.cursor/commands/smoke-tester.md`, `.claude/commands/post-merge-qa.md`, `.cursor/commands/post-merge-qa.md` | `0` for each |

**Residual verification strategy** (pattern-completeness, AC11): at the
implementation head, re-run V2 and V3 and compare their file lists with the
Surface consistency matrix. Any file not in the matrix is classified (edit,
point-only, or unrelated with a reason) before `ready-for-human-review`. The
evidence source is the re-run output plus the T3 search, both pasted in the
implementation PR description.

---

## Factual claim evidence

**Rule 5 — consumers of the changed rules.** The changed units are the
convention's migration rule (narrowed to snapshots), its discovery order
(extended) and its fidelity rule (split into ordered cases). Their consumers
are the V2 files; each consumer's outcome after the change is the matrix row
for it. Inputs a narrowed branch used to absorb go to:

- **Migration rule**: a living source it used to copy is now recorded by
  path and ids under the Living design source mode (L1 part 3) and is never
  copied; a Waiting reference goes under the spec's Open Questions (B1).
- **"When assets exist, include at least one fidelity step"**: a declared
  state in an opted-in repository goes to the declared-state step (Protocol
  02 Step 4 "Declared-state steps", unchanged); a screen or state the spec
  does not declare, in a conforming opted-in mockup (including an undeclared
  state of a declared screen), gets no step (BR10 case 3); every other
  reference keeps a fidelity step (BR10 cases 1 and 4).

**Rule 6 — scoped obligations in this plan.**

| Obligation | Governed scope | Discharge point |
| --- | --- | --- |
| Binding sentences are copied verbatim (P3) | The surfaces each L-section names for B1 to B4 | Implementation Order step 8 (T3 flat-text check) |
| Keep the parity suites' pinned tokens and their order (R2) | The tech-lead and smoke-tester surfaces (L7, L9) and the headings in V8 | Implementation Order step 8 (T1) |
| Re-classify any file that V2 or V3 newly returns (residual strategy) | Files returned at the implementation head that are not matrix rows | Implementation Order step 8, before `ready-for-human-review` |
| Commit after each completed L-group | The commit groups in the Implementation Order | Each "Commit" line of the Implementation Order |

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Artifact owner and repository mode | `single_repo` (no `mode` key); this repository owns plan and implementation | `.ai-dev-workflow.yaml` (no top-level `mode:`) | 2026-12-15T14:10Z, `545847e4` | Current invocation (#2210 only) | `Verified` |
| Approved base branch | `develop` for the plan and implementation PRs | AGENTS.md "Git & Branching"; parent handoff | 2026-12-15T14:10Z, `545847e4` | Current invocation | `Verified` |
| Design opt-in of this repository | Not opted in | V6 | 2026-12-15T14:10Z, `545847e4` | Current invocation | `Verified` |
| Code-zone ownership | As stated once in Summary, "Code-zone exclusion" | Parent handoff; spec Out of Scope; V12 | 2026-12-15T14:10Z, `545847e4` | Open PRs touching V2 files (V10) | `Verified` — no open PR touches a V2 file |

Implementation start re-checks these rows (`Still valid` or `Stale or
conflicting`, Protocol 02's gate table) before the first file edit.

---

## Layer-by-Layer Changes

Only workflow documentation changes. Database, backend, shared packages,
frontend and infrastructure layers are not affected.

### L1 — `docs/workflow/development-workflow/design-assets.md` (P1, P2, P4; AC1 to AC5, AC9, AC10, AC12)

Rewrite in place, keeping the headings named in P2. Reversal: every change
in L1 to L12 is documentation with no data, state or migration, so reverting
the implementation PR's merge commit restores today's convention exactly; no
other undo step exists or is needed. Parts:

0. **Intro**: say that references arrive as snapshots or as living design
   sources, link `mockup-framework.md` for the framework itself, and state
   BR14 once: an item whose references are all snapshots follows today's
   capture, copy, discovery and fidelity steps.
1. **New `## Snapshots and living design sources` section**, after
   "Recognition heuristics" (recognition still runs first). It carries BR2
   (snapshot versus living source), the D8 scope sentence (applies whether or
   not the repository is opted in; recording a living source never opts it
   in, BR12), and a `### Classification` subsection that transcribes the
   spec's classification table with its six rows, columns, row order and
   first-match rule, and its Outcomes paragraph. It names P4's check as the
   way to decide "conforming manifest". D9's one question is asked together
   with the existing ambiguous-file question; cross-repository citation is
   deferred to #2214 and design-tool node resolution stays with #1389.
2. **`## Storage layout`**: replace the "When / Where / Notes" table with the
   three storage modes of the spec's Statuses table (code value, display
   label, what it holds), keep the "Always: `## Design assets` section" row as
   a note, state that `assets/` holds confirmed snapshots only, and add the
   Waiting for classification state and the spec's valid transitions (BR1).
3. **`### Migration rule`**: snapshots only (BR4); living sources are skipped
   and why (BR3, D4: a frozen copy drifts silently; no version pin or drift
   check). New `### Citing a living design source` subsection after it: BR5
   (mockup folder path plus screen id and, when one state is meant, state id,
   spelled as the manifest spells them; file names only without a conforming
   manifest). Which head a living source is read at is stated in part 6
   only; this subsection links to it.
4. **`## Issue-body template`**: add two `Locations` lines — living design
   sources (repository path; screen and state ids when the manifest conforms;
   "cited, never copied") and references waiting for classification (path and
   the pending question) — and mark the development-folder line "snapshots
   only". The usage line adds that living sources are read at the current
   head (AC3, BR6).
5. **`## Capture at /add-backlog-item`**: step 2 also classifies each
   confirmed reference with the classification table; step 3's single
   question also covers rows 3 and 4; step 5 attaches or stages snapshots only
   and records living sources per B2; the GitHub attach recipe applies to
   snapshots only (AC8).
6. **`## Discovery order (agents)`**: the six steps of BR8 replace the four
   steps; BR7's heads are named once here (plan or spec head; implementation
   branch; branch under test for smoke; merged base for post-merge QA); a
   missing living source leads to one question, except a declared state in an
   opted-in repository, which the #2209 reference check decides; a Waiting
   reference is never a baseline; conflicts follow BR9 (AC5).
7. **`## Lightweight fidelity checks`**: the plan-writer bullet becomes the
   four ordered cases of BR10; the smoke bullet names the reference compared
   (asset, or living path and ids); the design-reviewer bullet stays; add that
   the declared-state rules of Protocol 04 §3b and Protocol 91 are unchanged
   (BR11, AC9, AC10).
8. **`## Non-goals`**: add version pinning or drift detection for living
   references (D4), citing a living source in another repository (#2214), and
   retroactive clean-up of existing copies (BR9 applies when an agent meets
   both).

### L2 — `docs/workflow/development-workflow/protocols/00-add-backlog-item-protocol.md` (AC8)

- Step 2b lead-in: candidate files include repository paths.
- Item 2: after the extension heuristics, classify each confirmed reference
  with the classification table in `design-assets.md`.
- Item 3: the single question also covers references the table leaves
  waiting for classification.
- Item 5: "Attach or stage confirmed snapshots …"; then B2 as its own clause.
  The upload-failure handling is unchanged.
- Item 6: the section lists snapshots and living sources as the template
  shows.
- Step 4 report bullet: which references were recorded as living design
  sources (path and ids) and which as snapshots (attachment and/or path note),
  any reference still waiting for classification, and any question asked.

### L3 — Backlog capture command and skill surfaces (B2; AC8)

`.claude/commands/add-backlog-item.md`, `.cursor/commands/add-backlog-item.md`,
`.agents/skills/add-backlog-item/SKILL.md`: in the existing design-assets
bullet, "attach or stage confirmed assets" becomes "attach or stage confirmed
snapshots", B2 follows it, and the clarifying-question clause adds "and
references that cannot be classified". Keep each file's other wording
(`(agent-driven for GitHub)` stays where it is today).

### L4 — `docs/workflow/development-workflow/protocols/01-generate-spec-protocol.md` (B1, D7; AC6, AC7)

Step 3's development-folder sub-bullet gains B1 between "location note." and
"Do not invent assets when none exist." Nothing else in Protocol 01 changes;
the Design references subsection (including `Cite, never copy`) is untouched.

### L5 — Spec-writer surfaces (B1; AC6)

`.claude/agents/product-manager.md`, `.cursor/agents/product-manager.md`,
`.codex/skills/workflow-spec-writer/SKILL.md` (DSH reads it through the
`.agents/skills/workflow-spec-writer` symlink, V7): the paragraph "When
creating the development folder …" gains B1 before "Do not invent assets when
none exist."

### L6 — `docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md` (B3; AC9)

In Step 4, `### Design-asset discovery and fidelity steps` (heading unchanged):

- The discovery sentence points to
  [`design-assets.md`](../design-assets.md#discovery-order-agents) instead of
  restating the four locations, and says living design sources are read at
  the plan head, never from a stored copy.
- "When assets exist" becomes B3 as plain text (no link markup inside the
  sentence, so the T3 check matches it), followed by a separate link to
  `../design-assets.md#lightweight-fidelity-checks`. Keep the sentence that
  fidelity is a lightweight visual comparison, not a pixel-diff platform.
- "When none exist" is unchanged.
- The conflict bullet says that in an opted-in repository the spec's
  declarations decide (D10); otherwise ask the human once. The sibling-issue
  sentence stays.

The `### Declared-state steps (opted-in repositories)` subsection and its
heading are untouched (V8).

### L7 — Plan-writer surfaces (B3; AC9)

`.claude/agents/tech-lead.md`, `.cursor/agents/tech-lead.md`,
`.codex/skills/workflow-plan-writer/SKILL.md`: in the paragraph (item 19 in
the skill) "Before writing or updating the smoke runbook …", replace "When
assets exist, include at least one expected-vs-actual fidelity step …" with
B3, and keep "when none exist, omit fidelity steps and do not invent a
baseline". The words `design-reference-check.sh plan` and `chrome=off` must
not appear in this paragraph (R2).

### L8 — `docs/workflow/development-workflow/protocols/04-smoke-test-protocol.md` (B4; AC9, AC10)

- §1 "Design assets" bullet: point to the discovery order in
  `design-assets.md` instead of listing the four locations, and add B4.
- §3a lead-in: fidelity steps against a design snapshot or a living design
  source. Item 3: the FAIL detail names the reference (the asset, or the
  living source's repository path and its screen and state ids when given).
  New last item: a state the spec declares in an opted-in repository is
  compared under §3b, not here. Item 5 reads "no fidelity step was called
  for at plan time".
- §3b is not edited.

### L9 — Smoke-tester surfaces (B4; AC9)

`.claude/agents/smoke-tester.md`, `.cursor/agents/smoke-tester.md`: in the
paragraph "When the runbook or work item may have graphical design
references, discover assets per …", B4 follows the protocol `04` §3a
reference. `.cursor/commands/smoke-tester.md` names no design-asset rule (V14)
and is not edited. The word `chrome=off` must not appear in this paragraph
(R2).

### L10 — `docs/workflow/development-workflow/templates/smoke-test-runbook-template.md` (AC9)

`### Step N (optional): Design fidelity — expected vs actual`:

- The include note says to add the step when the fidelity rules of
  `design-assets.md` call for one (one per snapshot or living source), and
  that a state the spec declares in an opted-in repository is covered by the
  Declared states section instead.
- Action 1 names either a snapshot (`[filename(s) under tracker attachments
  and/or <dev-folder>/assets/]`) or a living design source (`[repository
  path]`, with `[screen_id]` and `[state_id]` when its manifest conforms),
  opened at the branch under test.
- The Declared states section is untouched.

### L11 — `docs/workflow/development-workflow/README.md` index line (BR13)

The "Design Assets" index entry for `design-assets.md` says "storage
(tracker attachments and `<dev-folder>/assets/` snapshots; living design
sources cited by repository path, never copied)" instead of "storage
(`<dev-folder>/assets/`)". This is the only edit to the README.

### L12 — Release note

New fragment `changelog.d/2210.changed.design-assets-living-sources.md`,
body exactly:

```markdown
- **Living design sources are cited, never copied** (#2210): the design-assets convention adds a third storage mode for design sources committed in the repository, a table that classifies each reference as a snapshot or a living source, manifest screen and state ids over file names, and fidelity steps chosen by reference kind. The spec stage copies snapshots only, and backlog capture records living sources by repository path without uploading them.
```

### Surface consistency matrix

Rows M1 to M29 are the V2 files; row M30 records the unrelated V3 hits.
The disposition names the L-section that edits the file, or "Point only"
when P5 applies and the file is not edited.

| Row | Surface | Restates | Disposition |
| --- | --- | --- | --- |
| M1 | `docs/workflow/development-workflow/design-assets.md` | Canonical | L1 |
| M2 | `docs/workflow/development-workflow/protocols/00-add-backlog-item-protocol.md` | Capture step | L2 |
| M3 | `.claude/commands/add-backlog-item.md` | Capture step | L3 (B2) |
| M4 | `.cursor/commands/add-backlog-item.md` | Capture step | L3 (B2) |
| M5 | `.agents/skills/add-backlog-item/SKILL.md` | Capture step | L3 (B2) |
| M6 | `docs/workflow/development-workflow/protocols/01-generate-spec-protocol.md` | Copy step | L4 (B1) |
| M7 | `.claude/agents/product-manager.md` | Copy step | L5 (B1) |
| M8 | `.cursor/agents/product-manager.md` | Copy step | L5 (B1) |
| M9 | `.codex/skills/workflow-spec-writer/SKILL.md` | Copy step | L5 (B1) |
| M10 | `docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md` | Discovery order, fidelity | L6 (B3) |
| M11 | `.claude/agents/tech-lead.md` | Fidelity | L7 (B3) |
| M12 | `.cursor/agents/tech-lead.md` | Fidelity | L7 (B3) |
| M13 | `.codex/skills/workflow-plan-writer/SKILL.md` | Fidelity | L7 (B3) |
| M14 | `docs/workflow/development-workflow/protocols/04-smoke-test-protocol.md` | Discovery order, fidelity | L8 (B4) |
| M15 | `.claude/agents/smoke-tester.md` | Discovery pointer, fidelity | L9 (B4) |
| M16 | `.cursor/agents/smoke-tester.md` | Discovery pointer, fidelity | L9 (B4) |
| M17 | `docs/workflow/development-workflow/templates/smoke-test-runbook-template.md` | Fidelity step | L10 |
| M18 | `docs/workflow/development-workflow/README.md` | Storage (index line) | L11 |
| M19 | `.claude/agents/developer.md` | Pointer only | Point only |
| M20 | `.cursor/agents/developer.md` | Pointer only | Point only |
| M21 | `.codex/skills/workflow-implementer/SKILL.md` | Pointer only | Point only |
| M22 | `docs/workflow/development-workflow/protocols/08-post-merge-qa-protocol.md` | Pointer only (P6) | Point only |
| M23 | `.claude/agents/post-merge-qa.md` | Pointer only | Point only |
| M24 | `.cursor/agents/post-merge-qa.md` | Pointer only | Point only |
| M25 | `.codex/skills/post-merge-qa/SKILL.md` | Pointer only | Point only |
| M26 | `.agents/skills/post-merge-qa/SKILL.md` | Pointer only (byte-identical to M25, V7) | Point only |
| M27 | `.codex/skills/post-merge-qa/agents/openai.yaml` and `.agents/skills/post-merge-qa/agents/openai.yaml` | Skill prompt naming "design assets" | Point only |
| M28 | `docs/workflow/development-workflow/protocols/09-review-backlog-protocol.md` | Asks for a `## Design assets` section | Point only |
| M29 | `docs/testing/README.md` | Pointer only | Point only |
| M30 | V3 hits outside V2 (design-reviewer path prefixes, Protocol 91 line, `mockup-framework.md`, spec template comment, setup protocol) | Not this convention, or already consistent with it | Not edited (V3) |

Cross-cutting checklist enumeration (Protocol 02): the V4 files are M11, M12,
M13 (edited) and M19, M20, M21 (point only). `REVIEW.md` and Protocol 03 carry
no design-asset rule (V5) and are not edited; `REVIEW.md` is also excluded by
the code-zone exclusion.

---

## Testing Strategy

**Test types**: documentation consistency (existing parity suites), markdown
lint, recorded searches, and a manual walkthrough in a disposable repository.

- **T1 — Existing suites (AC13)**: run
  `bash scripts/development-workflow/tests/test-design-reference-surface-parity.sh`
  and
  `bash scripts/development-workflow/tests/test-design-review-declared-states-parity.sh`,
  then every suite the selector picks for the change set:
  `git diff --name-only origin/develop...HEAD | bash scripts/development-workflow/select-test-suites.sh --changed-files -`.
  All must pass as they did at `545847e4`.
- **T2 — Lints (AC13)**: the markdownlint, heuristic lint and changelog
  checks from `AGENTS.md` "Common Commands", run on the changed files plus
  `bash scripts/development-workflow/changelog-fragments.sh validate`.
- **T3 — Recorded searches (AC11)**: re-run V2 and V3 (residual strategy);
  search for any remaining copy instruction,
  `git grep -n -i -e "copy or download" -e "copy .* into" -- .claude .cursor .codex .agents docs/workflow`,
  and confirm every hit is a snapshot-only copy; check each binding sentence
  on its surfaces with whitespace flattened, for example
  `tr '\n' ' ' < <file> | tr -s ' ' | grep -c -F "<B-sentence>"`, which must
  print a non-zero count on every surface the L-section names.

**Key scenarios** are the runbook steps mapped in "Acceptance criteria
coverage". **Coverage intent**: one check per acceptance criterion, the six
classification rows walked once each, and the four fidelity cases walked once
each; this is indicative, not a binding enumeration.

**Gate B self-check**: no scaffolding is added; the deliverable is prose and
is verified by existing suites, lint and searches, so the check is
proportionate.

**Smoke test runbook**: `docs/testing/workflow/2210-design-assets-mockup-framework.smoke-test.md`

**Regression suite**: none beyond the workflow suites in T1.

### Parser-risk addendum

Not applicable: no file under a lint or parser path, no parser-named module,
and no regex or structured-text scanning behavior is introduced.

### Concurrent-event-source addendum

Not applicable: documentation only; no listeners, timers or shared state.

---

## Seed Data

None. The walkthrough in runbook Step 5 builds its own disposable repository
from `template/design-scaffold/`.

---

## Documentation Updates

The deliverable is itself workflow documentation (L1 to L11). No file under
`docs/project/`, `docs/best-practices/` or `AGENTS.md` describes the design
assets convention, so none changes.

---

## Risks & Mitigations

| ID | Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- | --- |
| R1 | A mirror drifts from its sibling (Claude vs Cursor vs Codex) | Med | Med | Binding sentences B1 to B4 (P3), checked by T3 |
| R2 | An edit breaks a pinned token or its order in an existing parity suite (V8) | Low | Med | L7 and L9 forbid the order-sensitive tokens in the edited paragraphs; T1 runs both suites |
| R3 | The rewrite restates a framework rule differently from `mockup-framework.md` | Low | High | L1 cites the framework for the opt-in, manifest check and declarations instead of restating them (D5) |
| R4 | A new surface restating the rules lands on `develop` before implementation | Low | Low | Residual strategy re-runs V2 and V3 at the implementation head |
| R5 | Conflict with #2212's implementation on shared files | Low | Low | V12: #2212 edits none of the matrix's edited rows; this item edits none of #2212's files |

---

## Code Samples

None. The release note in L12 is the only literal text to copy besides the
binding sentences in P3.

---

## Implementation Order

Commit after each numbered group that ends with "Commit"; never commit a
group half done.

1. Re-check the Cross-Cutting Operational Assumption Check rows and record
   `Still valid` (or stop with `Stale or conflicting`).
2. L1 (`design-assets.md`). Commit.
3. L2 and L3 (capture). Commit.
4. L4 and L5 (spec-stage copy step). Commit.
5. L6 and L7 (plan fidelity). Commit.
6. L8, L9 and L10 (smoke). Commit.
7. L11 and L12 (README index line, release note fragment). Commit.
8. Verification: T1, T2, T3 and the residual strategy; paste the V2/V3
   re-run and T3 output in the implementation PR description.
9. Run the smoke runbook and record results.

---

## Open Questions

None blocking. Two scope judgments are recorded for the reviewer:

- **L11 (README index line)** is outside the protocol, agent, skill and
  template surfaces the item was scoped to, but it is the convention's own
  index entry and restates the storage layout, and BR13 leaves the exact
  surface list to the plan; it is a one-line edit.
- **Protocol 08** is left as a pointer (P6). If a reviewer wants the
  merged-base head stated there as well, add it as a pointer to L1's
  discovery-order text rather than a restatement.
