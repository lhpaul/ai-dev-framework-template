# Mockup framework: spec and plan reference screens and states by id — Spec

**Depends on**: 2211-mockup-framework-layout, 2206-mockup-manifest-contract

## Overview

A repository can now opt in to the HTML Mockup Framework (#2211), and every
mockup folder has a manifest that names each screen and its local states
(#2206). No workflow stage uses those names yet. A spec says "see the mockup",
and a plan does not say which screens it builds, so a reviewer cannot tell
which designs a work item touches, and an agent that cannot find a design
fills the gap with a guess.

This item makes the two authoring stages declare the design they work from.
In an opted-in repository, the spec lists every screen and state the work item
affects, by screen id and state id, with a link that opens each one. The plan
maps every declared screen and state to the implementation paths and tasks
that build it. Before either stage opens its pull request, every declared id
must resolve in its manifest. A declaration that does not resolve stops the
stage; the stage never substitutes a guess for the missing design.

A repository without the design opt-in block sees no change. The template
itself has no UI and stays not opted in.

Source: issue #2209, epic #1470 (decisions of 2026-11-24), the framework
contract in `mockup-framework.md`, and the human-chosen run policy for this
item on 2026-12-10.

## Resolved Decisions

Decided by the template owner before this spec. They are product constraints
here and are not reopened:

- **D1: The template is the canonical owner of the framework contract**
  (#1470 decision 1). The declaration rules this item adds live in the
  template's workflow documents.
- **D2: The design opt-in block is the only switch** (#2211). Stages gate on
  the block, never on prose, a design folder, or a copied scaffold.
- **D3: Citations are checked by the manifest verify script** (#2206). Its
  citation answers are Resolves, Does not resolve and Cannot check; a caller
  treats the last two as a broken citation.
- **D4: An unresolved design reference is a hard stop, never an
  improvisation** (#2209 brief, consistent with #1389).
- **D5: Review and smoke are separate items.** The review gate is #2212 and
  the smoke and design-reviewer stages are #2213. This item only declares and
  checks at the authoring stages.
- **D6: The viewer and setup are not prerequisites** (#2209 brief). A project
  can opt in by configuration alone.

Derived by this spec from those sources, and open to override at spec review:

- **D7: The declared set is the spec's, and the plan maps it.** The plan maps
  exactly the screens and states the spec declared. A screen or state the plan
  finds affected but the spec did not declare is a spec gap: the plan stage
  stops and asks for a spec amendment rather than adding it silently.
- **D8: Every declaration must resolve when the stage's pull request is
  opened.** A new screen or state is declared only after it exists in the
  manifest. With the Knowledge repository home, the spec pull request adds it
  to the mockup and manifest in the same pull request (the framework's home
  rule). With the Product repository home, the mockup change is merged to the
  base branch in its own pull request first, because a spec pull request
  carries design-tree changes only for the Knowledge repository home (D9,
  BR12). A design tree in another repository is out of scope (D10).
- **D9: A spec pull request may carry design-tree changes only when the
  repository is opted in with the Knowledge repository home.** Today the
  documentation-stage check accepts only the spec document and its own
  assets folder in a spec pull request, so the framework's home rule cannot
  be followed. This item extends the accepted set for that one case, and only
  for the design tree's files under the configured design root (the design
  README, the token file and the mockups folder, BR12). Every other
  repository, and every other path, is checked exactly as today. **Human confirmation
  requested at spec review**, because it widens what a documentation-stage
  check accepts.
- **D10: The citation source is the spec's own repository.** The opt-in and
  the manifests are read from the repository that owns the spec and plan.
  Citing a design tree that lives in another repository (for example a
  workflow hub whose mockups sit in a product repository) is out of scope
  (see Deferral Notes).
- **D11: An unusable design block stops both stages.** When the opt-in check
  answers Invalid configuration, the spec and plan stages cannot tell whether
  the design rules apply, so they stop and name every block problem, whatever
  the item is about.

## Use Cases

### Use Case 1: Declare the affected screens and states in a spec

**Actor**: The spec author (the product manager agent or a human following
Protocol 01).
**Preconditions**: The repository is opted in. The work item changes what a
user sees or does in at least one screen.

**Steps**:

1. The author reads the screen and state inventory of each relevant mockup
   from its manifest.
2. When a screen or state the item needs is missing, the author adds it to
   the mockup and manifest first (D8).
3. In the spec's design references section, the author lists each affected
   screen, and the states of it the item affects, with a link that opens
   each one.
4. The author runs the reference check on the spec.
5. Every declaration resolves, and the author records the result in the
   pull request's Document Quality Gate log and opens the draft pull request.

**Postconditions**: The spec names every affected design by id, and each id
resolves at the spec pull request's head.

**Information shown**:

- For each declaration: the mockup it belongs to, the screen id, the state id
  (or that the whole screen is meant), a link, and a one-line note of what
  changes there.
- The reference check result for each declaration.

**Actions available**:

- Correct a declaration, or add the missing screen or state to the mockup,
  and run the check again.

**Considerations**:

- A work item in an opted-in repository that changes no screen says so in the
  same section, so a reader can tell "no UI" from "forgot to declare".
- Existing UX rules (empty, loading, error and success behaviour) stay in the
  UX Rules section; the declarations point at where those rules are drawn.

### Use Case 2: Map the declared screens and states in a plan

**Actor**: The plan author (the tech lead agent or a human following
Protocol 02).
**Preconditions**: The repository is opted in. The spec is merged.

**Steps**:

1. The author copies the spec's declarations into the plan's design mapping.
2. For each declared screen and state, the author names the implementation
   paths (for example the route, page or component) and the plan tasks that
   build it.
3. The author runs the reference check on the plan.
4. Every declaration resolves and every one is mapped; the author records the
   result and opens the draft pull request.

**Postconditions**: Every declared screen and state is traceable to the
implementation paths and tasks that deliver it.

**Considerations**:

- A declared screen or state with no task is a gap, and the plan is not ready.
- A screen the plan would change that the spec did not declare stops the
  stage (D7).
- The manifest can change between the spec merge and the plan. The plan's
  check runs against the manifest as it is at the plan pull request's head.
- A spec merged before the repository opted in has no design references
  section and declares nothing. A plan that would change a screen stops for a
  spec amendment (D7); one that changes no screen says so in its design
  mapping.

### Use Case 3: A declaration does not resolve

**Actor**: The spec or plan author.
**Preconditions**: The repository is opted in. At least one declaration names
a mockup, screen or state the manifest does not have, or names a manifest
that does not conform.

**Steps**:

1. The author runs the reference check.
2. The check reports each broken declaration, with what is unknown, and the
   stage outcome Stopped.
3. The stage stops before opening or updating its pull request and reports
   the broken declarations and the action needed: fix the declaration, add
   the screen or state to the mockup, or fix the manifest.

**Postconditions**: No pull request is opened or updated with a broken
declaration. Nothing is guessed in its place.

**Considerations**:

- The stage does not fall back to a similar screen, a screenshot, a design
  tool frame name or framework defaults (D4).
- A missing or unreadable manifest is a broken declaration, not an empty
  inventory.

### Use Case 4: A repository that is not opted in

**Actor**: Any spec or plan author.
**Preconditions**: The versioned workflow configuration has no design block.

**Steps**:

1. The author writes the spec or plan as today.

**Postconditions**: No design references section, design mapping or
reference check is required, shown or run. Existing UX Rules guidance is
unchanged.

## Business Rules

- **BR1: The opt-in decides.** Each stage reads the opt-in outcome from the
  versioned configuration every time it runs. Not opted in: nothing in this
  spec applies. Opted in: BR2 to BR12 and BR15 apply. Invalid configuration: the stage
  stops and names every block problem (D11).
- **BR2: A declaration names one mockup, one screen and at most one state.**
  The mockup is named by its folder path relative to the design root, as the
  repository type lays it out: `mockups/<app>` for Monorepo apps and Knowledge
  repo, `mockups` for Single app. A declaration without a state means the
  screen as a whole; its link opens the screen's initial state, as the
  framework's link rule says. A declaration that names no mockup, no screen
  or more than one state is malformed and counts as broken (BR7).
- **BR3: Every declaration carries a link** that opens it in the mockup: the
  path of the mockup folder's `index.html`, relative to the document that
  declares it, followed by
  `#screen=<screen_id>&state=<state_id>`, or `#screen=<screen_id>` when no
  state is declared. `screen` is the declared screen id and `state` the
  declared state id of that screen, both as the manifest spells them; the
  link carries no other key (no `viewport` or `chrome`). A declaration with
  no link, whose link names a different mockup, screen or state, or whose
  link carries any other key, is malformed and counts as broken (BR7).
- **BR4: Ids are cited as the manifest spells them.** A design-tool frame
  name, a file name or a screenshot is never a declaration.
- **BR5: Every declaration must resolve** in its mockup's manifest, with the
  answers of the manifest verify script (#2206): Resolves passes; Does not
  resolve and Cannot check are broken.
- **BR6: The check covers the whole document in one run** and reports every
  declaration, so a single run tells the author everything that is broken.
- **BR7: A broken declaration stops the stage** before its pull request is
  opened or updated. The stop names each broken declaration and the action
  needed. The stage never replaces it with an inferred design (D4).
- **BR8: The check runs again whenever the declarations or the manifest
  change**, and before each push of the stage's document. The result recorded
  in the pull request belongs to the head it was run on; an older result is
  stale.
- **BR9: An opted-in spec always has a design references section.** It either
  lists declarations or states that the item changes no screen, never both.
- **BR10: An opted-in plan maps every declaration of its spec**, each to the
  implementation paths and the tasks that build it (never an empty mapping),
  and adds none (D7). When its spec declares no screen, the plan's design
  mapping says so.
- **BR11: Refactor plans declare for themselves.** A refactor has no spec, so
  in an opted-in repository a refactor plan that changes a screen declares
  and maps it in the plan under the same rules; one that changes no screen
  says so.
- **BR12: A spec pull request may change design tree files only when the
  repository is opted in with the Knowledge repository home, and only
  together with a spec document in the same pull request** (D9). A design
  tree file is the design README, the token file, or a file under the
  mockups folder, all under the configured design root. Any other file,
  including any other file under the design root, is still unexpected in a
  spec pull request.
- **BR13: Repositories without the design block see no change** in any
  protocol step, template section, agent or skill behaviour, or check.
- **BR14: Every agent and skill surface behaves the same.** The Claude,
  Cursor, Codex and DSH surfaces for the spec and plan stages state the same
  rules and point at the same protocol text.
- **BR15: Living mockups are cited, never copied.** A declaration points at
  the design tree; the stage does not copy a mockup into the development
  folder's assets.

### Stage decision table

Rows are evaluated in order and the first match decides, so the opt-in
outcome is evaluated first, then the section, then the check result, then (for
a plan) the mapping. The section is the design references section of a spec,
or the design mapping section of a plan. For a refactor plan (BR11), which has
no spec, the declared set is the plan's own declarations, so rows 5 and 6
compare its mapping with those declarations, and row 5's action is to add
the screen or state to the plan's own declarations rather than a spec
amendment.

| # | Opt-in outcome | Document | Check result | Stage outcome |
| --- | --- | --- | --- | --- |
| 1 | Not opted in | Any | Not run | Continues as today (Not applicable) |
| 2 | Invalid configuration | Any | Not run | Stopped (Invalid configuration; names every block problem) |
| 3 | Opted in | Section missing, present with neither a declaration nor a statement that no screen is affected, or present with both | Not run | Not ready (Section missing; BR9, BR10) |
| 4 | Opted in | One or more declarations | Any declaration malformed (BR2, BR3), Does not resolve or Cannot check | Stopped (Broken references; names each broken declaration) |
| 5 | Opted in | Plan only: the mapping lists, or the plan would change, a screen or state its spec did not declare | Any other | Stopped (Undeclared reference; asks for a spec amendment, D7) |
| 6 | Opted in | Plan only: a declaration of the spec is missing from the mapping, or is mapped with no path or no task | Any other | Not ready (Mapping incomplete; BR10) |
| 7 | Opted in | Section states no screen is affected | Nothing to check | Continues (No screens affected) |
| 8 | Opted in | One or more declarations | Every declaration Resolves | Continues (All references resolve) |

Not ready means the author completes the document and runs the check again;
the pull request is not opened or updated meanwhile. Stopped means the stage
stops before opening or updating its pull request and reports the named
action (BR7); row 5 routes back to a spec amendment. In row 5, a mapping entry the spec
did not declare is detected by the check; a screen the plan would change
without mapping it is the plan author's judgement, recorded the same way.
Because row 4 is evaluated before
row 5, a plan entry that is both undeclared and unresolvable is reported as
Broken references; once it resolves, the next run reports it as Undeclared
reference. A result recorded for an
older head is stale and decides nothing (BR8). Every row ends in Continues,
Not ready or Stopped.

### Spec pull request contents table

Applies to the documentation-stage check of a spec pull request.

| # | Repository | Changed file | Accepted |
| --- | --- | --- | --- |
| 1 | Any | The spec document, or its development folder's assets (today's rule) | Yes |
| 2 | Opted in, Knowledge repository home, spec document changed in the same pull request | A design tree file (BR12) | Yes |
| 3 | Not opted in, Product repository home, Invalid configuration, or no spec document changed | A design tree file (BR12) | No (unexpected, as today) |
| 4 | Any | Any other file, including any other file under the design root | No (unexpected, as today) |

Rows are evaluated in order; the first match decides. The opt-in outcome,
home and design root are read from the versioned configuration at the pull
request's head, so the result belongs to that head (BR8); a pull request that
changes the configuration itself is unexpected under row 4.

## UX Rules

These rules cover what a spec or plan author sees.

- The spec template's UX area gains a design references section, shown only
  for opted-in repositories, with one row per declaration: mockup, screen id,
  state id or "whole screen", link, and what changes.
- The plan template gains a design mapping section, shown only for opted-in
  repositories, with one row per declaration: the declaration, its
  implementation paths, and its tasks.
- A stop message names the document, each broken declaration (mockup, screen
  id, state id), what is unknown, the verify script's answer by display label,
  and the action needed, in one line per declaration.
- The Document Quality Gate log of an opted-in spec or plan pull request has a
  design references row: the stage outcome's display label (All references
  resolve or No screens affected), the number of declarations and the head
  they were checked on. A repository that is not opted in adds no row (BR13).
- Structure text (headings, column names) is English; the "what changes" note
  is in the document's language.

## Statuses / Enum Values

**Stage outcomes of the reference check:**

| Code value | Display label | Description |
| --- | --- | --- |
| `not_applicable` | Not applicable | The repository is not opted in; nothing is checked. |
| `no_screens` | No screens affected | Opted in, and the document says the item changes no screen. |
| `resolved` | All references resolve | Every declaration resolves. |
| `section_missing` | Section missing | Opted in, and the spec has no design references section or the plan has no design mapping section, or the section has neither a declaration nor a statement that no screen is affected, or has both; the stage is not ready. |
| `broken` | Broken references | One or more declarations are malformed, do not resolve or cannot be checked; the stage stops. |
| `undeclared_reference` | Undeclared reference | Plan only: the plan maps or would change a screen or state its spec did not declare; the stage stops for a spec amendment. |
| `mapping_incomplete` | Mapping incomplete | Plan only: a declaration of the spec is not mapped, or has no path or no task; the stage is not ready. |
| `invalid_configuration` | Invalid configuration | The design block is unusable; the stage stops. |

**Citation answers** (from #2206, unchanged): Resolves; Does not resolve;
Cannot check.

**Valid transitions**: There is no stored state. Each run reads the
configuration, the document and the manifests again, so an outcome changes
only when they change.

## Template-Fit Check and Consumer Sync Impact

**Template-Fit Check (Protocol 02 Step 0, pre-assessed here):** passes. The
rules are stack-agnostic workflow guidance, conditional on an opt-in the
template already ships, and they do nothing in a repository without it. The
plan stage runs the check again.

**Sync impact by surface:**

| Surface | Sync treatment | Effect on a consumer that is not opted in |
| --- | --- | --- |
| Protocols 01 and 02, spec and plan templates | Always synced (workflow docs tree) | New conditional guidance only; no step changes. |
| Spec and plan agent and skill files (Claude, Cursor, Codex, DSH) | Always synced | Same conditional guidance; no behaviour change. |
| Reference check mechanism | Placement decided in the plan; it must reach a synced consumer's stages | Runs only when called; answers Not applicable. |
| Documentation-stage check | Synced as today | Unchanged outcome for every pull request (BR12; spec pull request contents table, row 3). |
| Fixtures and tests | Test material; placement decided in the plan | No design tree is created or changed. |

No change to CI workflows, the repository's workflow configuration, reviewer
configuration or checkpoint policy is needed.

## Dependencies and Related Items

- **Depends on**: #2211 (opt-in block; merged), #2206 (manifest contract and
  verify script; merged), #1994 (spec-stage design assets; merged). All three
  are closed.
- **Depends on this item**: #2212 (review gate) and #2215 (pilot), per their
  briefs. #2212 can reuse this item's reference check.
- **Orthogonal** (per the spec-dispatch relationship check): #2213, #2210,
  #2207, #2208, #2214, #2216. #2210 owns the design-assets convention, so this
  item does not edit `design-assets.md`.
- **Related, not a dependency**: #1389 (the same hard-stop rule for design
  tool references) is still open; this item applies the rule to mockup ids
  only.

## Acceptance Criteria

### Spec stage

- [ ] AC1: In a disposable opted-in repository with a conforming manifest, a
  spec whose design references section declares a screen and state that
  exist passes the reference check, and the result names every declaration
  as resolved.
- [ ] AC2: In the same repository, a spec that declares an unknown screen, an
  unknown state of a known screen, or a mockup whose manifest does not
  conform, or that has a malformed declaration (no mockup, no screen, more
  than one state, no link, a link naming a different mockup, screen or
  state, or a link carrying any other key; BR2, BR3), is reported as Broken references, each declaration is
  named with what is wrong, and the protocol says the stage stops before
  opening or updating its pull request.
- [ ] AC3: A spec in an opted-in repository with no design references
  section, or with one that has neither a declaration nor a statement that no
  screen is affected, or has both, is reported as Section missing (not
  ready); one whose
  section states that no screen is affected passes with No screens affected.
- [ ] AC4: Protocol 01 and the spec template describe the design references
  section (mockup, screen id, state id or whole screen, link in the
  `#screen=...&state=...` form, what changes), the requirement to resolve
  every declaration, the Knowledge repository rule that the mockup changes in
  the same pull request as the spec, the Product repository rule that the
  mockup change merges first (D8), and that a declaration cites the design
  tree rather than copying the mockup into the development folder (BR15).

### Plan stage

- [ ] AC5: Protocol 02 and the implementation plan template describe the
  design mapping section, with each declared screen and state mapped to its
  implementation paths and its tasks, none left empty.
- [ ] AC6: A plan in an opted-in repository with no design mapping section,
  or with one that has neither a mapping entry nor a statement that no screen
  is affected, or has both, is reported as Section missing (not ready). A
  plan whose mapping omits a declaration
  of its spec, or maps one with no path or no task, is reported as Mapping
  incomplete (not ready); one whose mapping adds a screen or state its spec did
  not declare is reported as Undeclared reference (stopped); a complete
  mapping passes. A plan whose spec states no screen is affected, and whose
  mapping says the same, passes with No screens affected.
- [ ] AC7: A refactor plan in an opted-in repository declares and maps its
  own screens under the same check (BR11).
- [ ] AC8: The plan's reference check uses the manifest at the plan pull
  request's head, so a declaration removed from the manifest after the spec
  merged is reported broken at plan time.

### Configuration outcomes

- [ ] AC9: In a repository without the design block, spec and plan
  authoring, their templates' required sections and the documentation-stage
  check behave exactly as before, and the reference check answers Not
  applicable.
- [ ] AC10: In a repository whose design block is invalid, the reference
  check answers Invalid configuration, names every block problem, and the
  protocols say the stage stops.

### Spec pull request contents

- [ ] AC11: A spec pull request that changes the spec document and a design
  tree file (BR12) is accepted by the documentation-stage check in an
  opted-in repository with the Knowledge repository home, and is reported as
  unexpected, as today, in a repository that is not opted in, has the Product
  repository home, or has an invalid block, and when no spec document changes.
  In the accepted case, a file under the design root that is not a design
  tree file (for example a script, with the design root set to the
  repository root) is still reported as unexpected. Proven with a failing
  case before the change and a passing case after.

### Parity and safety

- [ ] AC12: The Claude, Cursor, Codex and DSH spec-writer and plan-writer
  surfaces carry the same design reference rules and point to the protocol
  text; an automated check fails when one surface drops them.
- [ ] AC13: The reference check changes no file, uses no network, and needs
  no tool beyond what the workflow helpers already require.
- [ ] AC14: The workflow test suites that passed before this change still
  pass, and the template itself remains not opted in.

## Brief Coverage

### Brief Objective List

| # | Objective (from #2209) |
| --- | --- |
| O1 | Spec (01) and `spec-template.md`: a UX section extending "UX Rules" that lists affected screens and states by `screen_id` / `state_id` |
| O2 | The spec links `#screen=...&state=...` for each |
| O3 | The mockup changes in the same PR as the spec when the home is the knowledge repo |
| O4 | Plan (02) and `implementation-plan-template.md`: map each declared screen and state to implementation paths and tasks |
| O5 | Reference check: a declared id must resolve in the manifest via the #2206 verify script |
| O6 | An id that does not resolve is a hard stop, never an improvisation (consistent with #1389) |
| O7 | Conditional on the `design:` block (#2211); repos without it see no change |
| O8 | Keep the Claude, Cursor, Codex and DSH surfaces in parity |
| O9 | Define it in the protocols, templates and matching agent and skill files |
| O10 | #1994 fixed first; no dependency on the viewer (#2207) or setup (#2208) |

### Coverage Matrix

| Objective | Covered by |
| --- | --- |
| O1 | AC1, AC3, AC4, BR2, BR9, UX Rules |
| O2 | AC4, BR3 |
| O3 | AC4, AC11, BR12, D8, D9 |
| O4 | AC5, AC6, AC7, BR10, BR11 |
| O5 | AC1, AC2, AC8, BR5, BR6, D3 |
| O6 | AC2, AC10, BR7, D4 |
| O7 | AC9, AC14, BR1, BR13, D2 |
| O8 | AC12, BR14 |
| O9 | AC4, AC5, AC12 |
| O10 | Dependencies and Related Items, D6 |

### Deferral Notes

- **Citing a design tree in another repository** (D10): a workflow hub whose
  mockups live in a product repository cannot cite them from the hub's spec
  under this item; the hub reads its own opt-in. Deferred because the
  cross-repository read belongs with adoption (#2214), which decides the home
  for hub setups. Human confirmation requested at spec review.
- **Enforcing declarations at review**: checking declarations as a review
  gate is #2212 (D5). Human confirmation not requested (decided in #1470).

## Out of Scope (MVP)

- The review gate in `REVIEW.md` (#2212), and the smoke and design-reviewer
  stages (#2213).
- Editing `design-assets.md` or its copy step (#2210).
- The viewer, shell and setup or adoption flows (#2207, #2208, #2214).
- Comparing the implementation with the mockup (#2216).
- Citing a design tree that lives in another repository (D10).
- Changing any consumer repository, manifest or design tree.
- Design-tool (Figma) node resolution (#1389).
- Fast Track items, which have no spec or plan.
- Any change to CI workflows, the repository's workflow configuration,
  reviewer configuration or checkpoint policy.
