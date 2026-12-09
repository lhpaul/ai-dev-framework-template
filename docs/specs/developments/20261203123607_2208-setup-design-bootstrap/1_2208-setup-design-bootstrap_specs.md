# Project setup: design bootstrap with home and kind decision — Spec

**Depends on**: 2211-mockup-framework-layout, 2207-mockup-viewer-shell

---

## Overview

Project setup today never asks whether a new project has a user interface,
where its mockups should live, or what kind of mockups they are. Those two
choices, the home and the kind, are expensive to reverse, and the HTML Mockup
Framework already defines both of them and the opt-in record that every
design-aware stage reads (#2211). This item adds an optional design step to
project setup: it asks whether the project has UI, lets the team choose the
home and the kind with their consequences stated at the moment of choice, and,
on yes, starts the project's design tree from the template's scaffold and
records the opt-in. A project that has no UI, or that declines the step, ends
setup exactly as it does today.

Source: issue #2208, epic #1470 (decision 3, home), the #2211 contract and
the human decisions recorded for this item on 2026-12-03.

---

## Resolved Decisions

Product constraints for this spec, not reopened here:

- **D1 — The opt-in record is the `design` block (#2211, #1470).** Setup
  opts a project in only by writing that block in the project's versioned
  workflow configuration. Prose in the generated project docs is optional
  extra context and never the opt-in record.
- **D2 — Home is one place, never both (#1470 decision 3).** Setup makes the
  team pick exactly one home: Knowledge repository or Product repository.
- **D3 — Home in another repository (human decision, 2026-12-03).** Setup
  copies the scaffold and writes the `design` block in the repository being
  set up only when that repository is the chosen home. When the home is
  another repository, setup leaves this repository unchanged, records the
  decision in the setup summary and tells the team to run the design step in
  the home repository. A mechanism for one repository to reference a design
  tree held in another is out of scope (a follow-up or #2214), and this item
  does not extend the #2211 contract.
- **D4 — One copy of the home and kind questions (#2208, #2214).** The
  questions and the consequences stated with them exist in one place in the
  template. Setup uses that copy, and adoption in an existing repository
  (#2214) reuses it rather than keeping a second one.
- **D5 — Reproduction stops at the decision and its doctrine (#2208, #1470).**
  Setup lets the team choose Reproduction and states what it implies, but
  provides no reproduction tooling.
- **D6 — Relationships.** #2208 does not depend on #2214 or #2209; #2214
  reuses the question copy this item writes (D4). The human confirmed on
  2026-12-03 that #2208 has no dependency on #2210, #2212, #2213, #2215 or
  #2216; #2215 is downstream of this item.
- **D7 — Unreadable configuration fails closed (derived from #2211 D5, open
  to override at spec review).** When the project's workflow configuration
  exists but cannot be read, setup cannot know whether a `design` block is
  there or keep the file's other values (BR5). #2211 never treats an
  unreadable configuration as opted in or as not opted in, so the design step
  writes nothing and names the problem.

---

## Use Cases

### Use Case 1: Set up a project with UI whose design tree lives in this repository

**Actor**: The person running project setup (a team lead or maintainer)
together with the setup agent.
**Preconditions**: Setup runs in a new project created from the template.
The project has no design block and no design tree yet, and the template's
scaffold is present in the project.

**Steps**:

1. Setup reaches the design step and asks whether the project has a user
   interface. The person answers yes.
2. Setup asks whether to set up design mockups now. The person answers yes.
3. Setup asks for the home, Knowledge repository or Product repository, and
   states each option's consequences (see UX Rules).
4. Setup asks whether the design tree will live in this repository. The
   person answers yes. Setup states the default design root `design/` and
   lets the person keep it or name another (see Considerations).
5. Setup asks for the kind, Design intent or Reproduction, and states each
   option's lifetime and source-of-truth consequences.
6. Setup confirms the repository type (Monorepo apps, Single app or
   Knowledge repo) from the answers already given in setup, and asks for the
   app names when the layout has one folder per app.
7. The setup approval summary lists the design outcome, the home, the kind,
   the repository type and the design files it will create.
8. After the person approves the summary, setup copies the scaffold to the
   design root, keeps only the layout of the chosen repository type, fills the
   Project sections of the design README and the mockups README with what it
   knows, and writes the `design` block with the home and kind.
9. Setup checks its own result: the opt-in check reports Opted in with the
   chosen home and kind, and the mockup tree check reports Conforms.

**Postconditions**: The project is opted in. Its design tree follows the
framework layout with the Framework sections unchanged, and the setup pull
request carries the design files and the `design` block with the other setup
files.

**Information shown**:

- The questions, each with its options and their consequences.
- In the approval summary: the design outcome (Set up), home, kind,
  repository type, apps and the files to be created.
- After setup: the remaining bootstrap checklist items for the team.

**Actions available**:

- Answer each question, or decline the step at any question.
- At the approval gate, approve, correct an answer, or drop the design step
  (which makes the outcome Declined).

**Considerations**:

- The scaffold's example mockup is kept as the working starting point the
  team replaces with the product's screens; setup authors no product screens.
- The design root is the default `design/` unless the person names another.
  A named root follows the #2211 rules for the design root (a path relative
  to the repository root that stays inside it); any other answer is asked
  again (BR15). Setup checks a named root as soon as it is named: if a file
  or folder already exists there, the outcome is Already present at once,
  before the approval summary lists any file.
- Setup records the app names in the Project sections. It keeps the
  scaffold's example mockup as the only mockup folder and creates no product
  screens; the plan decides whether setup also creates an empty folder for
  each named app. Either way the mockup tree check reports Conforms.

### Use Case 2: Set up a project with no UI, or decline the step

**Actor**: The person running project setup.
**Preconditions**: Setup reaches the design step.

**Steps**:

1. Setup asks whether the project has a user interface. The person answers
   no or not sure; or answers yes and then declines to set up design now.
2. Setup asks no further design question.
3. The approval summary shows the design outcome, Skipped (no UI) or
   Declined.

**Postconditions**: The project is exactly as setup leaves it today: no
design tree, no `design` block, no design text in the generated docs, and no
other change caused by the design step.

**Considerations**:

- Not sure counts as no. The team can opt in later through adoption in an
  existing repository (#2214).
- Dropping the design step at the approval gate also produces Declined.

### Use Case 3: The design tree's home is another repository

**Actor**: The person running project setup.
**Preconditions**: The project has UI and the person agreed to the design
step.

**Steps**:

1. The person chooses a home and answers that the design tree will not live
   in this repository, optionally naming the home repository.
2. Setup asks no kind question.
3. The approval summary shows the outcome Recorded for another repository,
   the chosen home, the named home repository when given, and the instruction
   to run the design step in that repository.

**Postconditions**: This repository is unchanged by the design step: no
scaffold, no `design` block. The decision is in the setup summary and in the
setup pull request description.

**Considerations**:

- The instruction names the path that fits the home repository: project
  setup when it is a new project, adoption in an existing repository (#2214)
  when it already exists.

### Use Case 4: A design record or tree already exists

**Actor**: The person running project setup.
**Preconditions**: Before the design step, the project already has a `design`
block (valid or not), or a file or folder at the design root (the default
`design/`, or the root the person named).

**Steps**:

1. Setup detects an existing `design` block, or a file or folder at the
   default `design/`, before asking any design question. A file or folder at
   a design root the person names is detected as soon as it is named, and
   again at the evaluation immediately before writing (Design step outcome
   resolution, row 3).
2. From that point setup asks no further design question and changes nothing
   in the tree or the block.
3. The approval summary shows the outcome Already present and points to
   adoption in an existing repository (#2214) for comparing the tree with the
   framework.

**Postconditions**: The existing design tree and block are exactly as before.

### Use Case 5: The scaffold is not available

**Actor**: The person running project setup.
**Preconditions**: Setup runs in a repository where the template's design
scaffold is absent (for example, a project that received the setup protocol
through template sync, which never delivers the scaffold).

**Steps**:

1. The person answers the design questions and the home is this repository.
2. Setup finds the scaffold absent or incomplete and makes no design change.
3. The approval summary shows the outcome Not set up (scaffold unavailable),
   the home and kind chosen, and where to get the scaffold to set it up later.

**Postconditions**: No design tree and no `design` block; the choices are in
the setup summary and the pull request description.

**Considerations**:

- Setup never writes the `design` block without the tree, so a project is not
  opted in with nothing behind the record.

---

## Business Rules

- BR1 (opt-in step): The design step is part of every setup run, after the
  questions that establish the repository mode and repository layout and
  before the approval gate. It writes nothing before the person approves the
  setup summary.
- BR2 (absent or declined means unchanged): For the outcomes Skipped (no UI),
  Declined, Recorded for another repository, Already present, Not set up
  (configuration unreadable) and Not set up (scaffold unavailable), the files setup produces are the same as setup
  produces today apart from the design outcome lines in the setup summary and
  the setup pull request description.
- BR3 (one opt-in record): Setup opts the project in only by writing the
  `design` block defined in #2211 with exactly its fields (home, kind, and the
  design root when it is not the default). It adds no other field and no other
  opt-in marker. Prose in the generated project docs, when written, is extra
  context only.
- BR4 (block and tree together): Setup writes the `design` block only in the
  same run that copies the scaffold into the project, and only when the chosen
  home is the repository being set up (D3).
- BR5 (existing configuration preserved): Writing the `design` block keeps
  every other value of the workflow configuration unchanged. When setup
  creates the workflow configuration file in the same run, the block is added
  to the file setup generates. When the outcome is Set up and setup would
  otherwise create no workflow configuration file (no integrations chosen and
  no file present), setup creates the file to hold the `design` block, and the
  approval summary lists it.
- BR6 (never overwrite): Setup never creates, replaces or deletes files in an
  existing design tree, and never changes an existing `design` block (Use
  Case 4).
- BR7 (one copy of the questions): The home and kind questions, with their
  options and consequences, are written once in the template. The setup
  protocol uses that copy and does not restate it (D4).
- BR8 (home values): Home is exactly one of Knowledge repository or Product
  repository; setup never records both (D2).
- BR9 (kind values): Kind is exactly one of Design intent or Reproduction.
  The configured kind is the project's default for new mockups, as #2211
  defines it.
- BR10 (one layout): Setup keeps exactly one repository-type layout of the
  scaffold: Knowledge repo when the home is Knowledge repository; otherwise
  Monorepo apps or Single app, matching the repository layout given earlier in
  setup. Setup asks when the earlier answers do not settle it.
- BR11 (Framework sections untouched): Setup fills only the Project sections
  of the design README and the mockups README; the Framework sections stay
  exactly as in the scaffold.
- BR12 (reproduction doctrine only): Choosing Reproduction records the kind,
  copies the same scaffold and shows the reproduction doctrine items of the
  bootstrap checklist. Setup provides no reproduction tooling (D5).
- BR13 (bootstrap checklist): The setup protocol carries the bootstrap
  checklist of the vault standard. Items the scaffold copy satisfies are
  marked as done by setup; items that need the team's product work are left
  for the team; the reproduction items are shown only for Reproduction.
  Checklist items that name a specific external repository are replaced by
  the template's own scaffold and contract.
- BR14 (template stays out): Setup never opts the template repository itself
  in (#2211 BR14). A project created from the template is not the template
  repository, even while it still carries configuration values it inherited
  from the template before setup replaces them, so the design step is offered
  there. An inherited `template.is_template: true` value alone therefore does
  not identify the template repository; the plan decides how setup tells the
  two apart.
- BR15 (invalid or unclear answers): An answer that is not one of the offered
  options is asked again. If the person stops answering or gives no valid
  answer, the outcome is Declined.

### Design step outcome resolution

The rows are evaluated in order, and the first match decides the outcome.
Every run of the design step ends in exactly one outcome. Rows 1 to 3 need no
answer; rows 4 to 7 depend on the person's answers; row 8 needs all of them
and the approval of the setup summary. The table is applied at three points:

1. **When the step starts**, only rows 1 to 3 are evaluated. If one matches,
   that is the outcome and no design question is asked. Otherwise the step
   is awaiting answers and has no outcome yet; row 8 is never decided here.
2. **When the answers are complete** (each question either answered with a
   valid option or ended by BR15), rows 3 to 7 are evaluated, row 3 again
   because the person may have named a design root (a named root is also
   checked as soon as it is named, Use Case 1). If one matches, that is
   the outcome. Otherwise the approval summary shows the outcome Set up as
   pending approval; dropping the design step at the approval gate makes it
   Declined (row 5).
3. **Immediately before setup writes files after approval**, rows 2, 3 and 7
   are evaluated again. If one matches (the configuration became unreadable,
   a design record or tree appeared, or the scaffold is gone), that row's
   outcome applies and nothing is written. Otherwise the outcome is Set up.

| # | Situation | Outcome |
| --- | --- | --- |
| 1 | Setup runs in the template repository itself (not a project created from it, BR14) | Not offered |
| 2 | The project's workflow configuration file exists but cannot be read or parsed (D7) | Not set up (configuration unreadable) |
| 3 | The project already has a `design` block (valid or invalid), or a file or folder at the design root (the default `design/`, and also the named root once the person names one) | Already present |
| 4 | The person answers that the project has no UI, or is not sure | Skipped (no UI) |
| 5 | The person declines the step, gives no valid answer (BR15), or drops the design step at the approval gate | Declined |
| 6 | The chosen home is another repository | Recorded for another repository |
| 7 | The home is this repository and the scaffold is absent or incomplete | Not set up (scaffold unavailable) |
| 8 | None of rows 1 to 7 apply | Set up |

Only Set up changes the repository's design files or workflow configuration.

---

## UX Rules

- The first design question says the step is optional and that answering no
  leaves the project unchanged.
- The home question states, for each option, the consequence from the
  framework reference: Knowledge repository — specs own UX and mockups change
  in the same pull request as the spec; Product repository — the design tree
  lives next to the app code and engineers are its daily consumers. It also
  states that the same mockup tree is never kept in both.
- The kind question states, for each option: who authors it and from what,
  where its tokens come from, which source wins a disagreement, and its
  lifetime (Design intent: until the screen is built, then it is regenerated
  as a reproduction; Reproduction: as long as the screen exists). It adds that
  setup provides no reproduction tooling.
- Options are shown with their display labels; the code values appear only in
  the written `design` block.
- The setup approval summary and the setup pull request description show one
  design outcome line with its display label, plus home, kind, repository type
  and the files created when they apply.
- The question text is English, like the rest of the setup protocol.

---

## Statuses / Enum Values

**Design step outcomes** (shown in the setup summary and the setup pull
request description; not stored anywhere else):

| Code value | Display label | Description |
| --- | --- | --- |
| `not_offered` | Not offered | Setup is running in the template repository; the step does not run. |
| `config_unreadable` | Not set up (configuration unreadable) | The workflow configuration exists but cannot be read; nothing changed; the summary says the configuration must be repaired before opting in. |
| `already_present` | Already present | A design block or design tree exists; nothing changed; adoption (#2214) compares it. |
| `skipped_no_ui` | Skipped (no UI) | The project has no UI, or the person is not sure. |
| `declined` | Declined | The person declined the step or dropped it at the approval gate. |
| `recorded_elsewhere` | Recorded for another repository | The home is another repository; this repository is unchanged. |
| `scaffold_unavailable` | Not set up (scaffold unavailable) | The home is this repository but the scaffold is absent; nothing changed. |
| `set_up` | Set up | The scaffold was copied and the `design` block written. |

Home and kind use the code values and display labels defined in #2211:
`knowledge` (Knowledge repository), `product` (Product repository),
`design-intent` (Design intent), `reproduction` (Reproduction).

**Valid transitions**: none. The outcome is decided once per setup run by the
resolution table; a later change goes through adoption (#2214) or a manual
edit of the configuration.

---

## Template-Fit Check and Consumer Sync Impact

**Template-Fit Check (Protocol 02 Step 0, pre-assessed here):** passes. The
step is a stack-agnostic, optional setup question set that uses the template's
existing opt-in contract and scaffold. A project without UI is unaffected. The
plan stage re-runs the check.

| Surface | Sync treatment today | Effect on a consumer |
| --- | --- | --- |
| Setup protocol | Always synced (workflow docs tree) | New optional step text. A consumer that already ran setup does not run it again; nothing changes in its repository. |
| The single copy of the home and kind questions | Decided in the plan; must be reachable from setup and from #2214 | Documentation only. |
| Framework reference (forthcoming list and setup pointer) | Always synced (workflow docs tree) | Documentation only. |
| Design scaffold | Never synced (#2211) | Unchanged. A consumer that runs setup without the scaffold gets the Not set up (scaffold unavailable) outcome (Use Case 5). |
| Setup wrappers (agent, command and skill files) | Unchanged unless the plan finds one that restates setup steps | None expected. |
| Vault standard | Outside the template repository | Replacement text for its Bootstrap checklist and Where mockups live sections is supplied in the implementation PR for the template owner to apply. |

---

## Dependencies and Related Items

- **Depends on**: #2211 (layout, `design` block and opt-in check) and #2207
  (viewer and shell scaffold); both are merged.
- **Shares with**: #2214 (adoption in an existing repository), which reuses
  the single copy of the home and kind questions (D4) and owns comparing an
  existing tree with the framework.
- **Downstream**: #2215 (pilot) may use this item or #2214 to opt a project
  in.
- **Orthogonal**: #2209, #2210, #2212, #2213, #2216 (D6).

---

## Acceptance Criteria

### The design step

- [ ] AC1: The setup protocol contains a design step placed after the
  questions that establish repository mode and repository layout and before
  the approval gate, stated as optional.
- [ ] AC2: The step's outcomes and their order match the Design step outcome
  resolution table, each with its display label, and the protocol states that
  only Set up changes design files or workflow configuration.
- [ ] AC3: Following the protocol in a disposable project created from the
  template with answers "no UI", then separately "UI, decline", produces the
  same files as a setup run without the design step, except the design
  outcome line in the summary and pull request description: no design tree,
  no `design` block, and the opt-in check reports Not opted in.
- [ ] AC4: Following the protocol in a disposable project created from the
  template with home in this repository, kind Design intent and a per-app
  layout produces a design tree at `design/` with only the chosen layout, the
  Framework sections of both READMEs byte-identical to the scaffold, Project
  sections filled with the product name, repository type, home, kind and
  apps, and a `design` block with that home and kind. The opt-in check
  reports Opted in with those values and the mockup tree check reports
  Conforms.
- [ ] AC5: The same run with the Single app layout produces mockups directly
  in `design/mockups/` with no per-app folder, the opt-in check reports Opted
  in, and the mockup tree check reports Conforms.
- [ ] AC6: The same run with kind Reproduction writes `kind: reproduction`,
  copies the same scaffold, shows the reproduction doctrine items and states
  that no reproduction tooling is provided.
- [ ] AC7: A run whose home is another repository leaves the repository with
  no design tree and no `design` block, asks no kind question, and the summary
  and pull request description show Recorded for another repository, the home,
  the named home repository when given, and the instruction to run the design
  step there.
- [ ] AC8: A run in a project that already has a `design` block, or already
  has a `design/` folder, asks no design question, leaves the block and every
  file of the tree unchanged, and shows Already present with a pointer to
  #2214. A run in which the person names a design root where a file or folder
  already exists writes nothing and shows Already present.
- [ ] AC9: A run whose home is this repository in a project without the
  scaffold, or with only part of it, leaves no design tree and no `design`
  block and shows Not set up (scaffold unavailable) with where to get the
  scaffold.
- [ ] AC10: When setup writes the `design` block into an existing workflow
  configuration, every other value of that configuration is unchanged; when
  setup creates the configuration in the same run, the block is in it; when
  the outcome is Set up and no configuration file existed or was otherwise
  going to be created, setup creates one holding the block.
- [ ] AC11: The step states that it never runs in the template repository
  itself, and the template's own opt-in check still reports Not opted in. A
  disposable project created from the template, still carrying the template's
  inherited configuration values, is offered the step.
- [ ] AC20: A run in a project whose workflow configuration file exists but
  cannot be parsed asks no design question, adds no `design` block to that
  file (the file ends as setup without the design step leaves it, BR2), leaves
  the repository's design files unchanged, and shows Not set up (configuration
  unreadable) with the instruction to repair the configuration first.
- [ ] AC21: A run with home in this repository in which the person names a
  valid design root other than `design/` creates the design tree there and
  writes the `design` block with that root, and the opt-in check reports
  Opted in with that design root. A named root that is absolute or leaves the
  repository, or any other answer outside the offered options, is asked again;
  a run in which the person then gives no valid answer writes nothing and
  shows Declined.

### Questions, consequences and checklist

- [ ] AC12: The home and kind questions, with their options and the
  consequences listed in UX Rules, appear in exactly one place in the
  template; the setup protocol links to that place instead of restating them,
  and the place is written so adoption (#2214) can link to it too.
- [ ] AC13: The home question offers exactly Knowledge repository and Product
  repository and states that the same mockup tree is never kept in both.
- [ ] AC14: The kind question states, for each option, author and source,
  token source, which source wins a disagreement, and lifetime, as in UX
  Rules.
- [ ] AC15: The setup protocol carries every item of the vault standard's
  Bootstrap checklist, including the reproduction items, each either marked as
  done by setup, left for the team, shown only for Reproduction, or replaced
  by a template reference where it named an external repository; the plan
  lists the mapping item by item.
- [ ] AC16: The framework reference no longer lists the setup bootstrap as
  forthcoming and links to the setup design step.

### Records and compatibility

- [ ] AC17: The setup approval summary template and the setup pull request
  description template include the design outcome line and, when they apply,
  home, kind, repository type and created files.
- [ ] AC18: The automated workflow test suites that passed before this change
  still pass, and no workflow script, CI workflow, reviewer configuration,
  checkpoint policy or the template's own workflow configuration changes.
- [ ] AC19: The implementation pull request description supplies replacement
  text for the vault standard's Bootstrap checklist and Where mockups live
  sections pointing to the template, for the template owner to apply.

---

## Brief Coverage

### Brief Objective List

| # | Objective (from #2208) |
| --- | --- |
| O1 | Add an opt-in design step to the project-setup protocol |
| O2 | Ask whether the project has UI at all; if not, skip cleanly |
| O3 | Home: knowledge repo (specs own UX) or product repo (engineers + CI); never both |
| O4 | Kind: design intent or reproduction, with lifetime and source-of-truth consequences stated at the moment of choice |
| O5 | On yes, copy the scaffold (#2211 and #2207) |
| O6 | On yes, write the `design` block defined in #2211; prose is optional extra context, not the opt-in record |
| O7 | Carry the standard's bootstrap checklist into the protocol |
| O8 | An absent or declined step leaves the project exactly as it is today |
| O9 | Home and kind questions shared with #2214; keep one copy |
| O10 | Reproduction setup stops at the decision and doctrine; its tooling is out of scope |

### Coverage Matrix

| Objective | Covered by |
| --- | --- |
| O1 | AC1, AC2, BR1 |
| O2 | AC3, Use Case 2, resolution row 4 |
| O3 | AC7, AC13, BR8, D2, D3, UX Rules |
| O4 | AC6, AC14, BR9, UX Rules |
| O5 | AC4, AC5, AC9, AC21, BR4, BR10, BR11 |
| O6 | AC4, AC10, AC11, AC21, BR3, BR4, BR5 |
| O7 | AC15, BR13 |
| O8 | AC3, AC7, AC8, AC9, AC20, BR2, BR6, D7 |
| O9 | AC12, BR7, D4 |
| O10 | AC6, BR12, D5, Out of Scope |

### Deferral Notes

- **Referencing a design tree held in another repository**: deferred to a
  follow-up or #2214 by human decision on 2026-12-03 (D3). This item records
  the choice and points to the home repository instead. Human confirmation:
  given.
- **Reproduction tooling**: out of scope per #2208 and #1470. Human
  confirmation not requested (decided in the brief).

---

## Out of Scope (MVP)

- A mechanism for a repository to reference a design tree held in another
  repository, or any new field in the `design` block (D3).
- Adoption in an existing repository: detecting and comparing an existing
  tree, installing or updating the scaffold there (#2214).
- Reproduction tooling: scaffolding from a DOM snapshot, harvesting the
  stylesheet, pixel and byte gates (#1470, #1442).
- Authoring product screens, design-system screens or tokens for the project
  beyond the scaffold's examples.
- Wiring spec, plan, review or smoke stages to the opt-in (#2209, #2212,
  #2213) and reconciling `design-assets.md` (#2210).
- Delivering the scaffold through template sync.
- Editing the vault standard directly; the implementation PR supplies the
  replacement text (AC19).
- Any change to workflow scripts, CI workflows, reviewer configuration,
  checkpoint policy or the template's own workflow configuration.
