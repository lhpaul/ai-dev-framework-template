# Mockup manifest: state the mockup kind per screen or state — Spec

**Depends on**: 2206-mockup-manifest-contract, 2216-mockup-implementation-conformance

---

## Overview

A mockup manifest declares one mockup kind for the whole file: Design intent
or Reproduction. One mockup can hold both. Most of its states reproduce the
running application, and a few are proposals approved before the code is
written. Declared as Reproduction, the comparison of the implementation with
the mockup (#2216) answers Not applicable for every state, the proposals
included, where that comparison matters most. Declared as Design intent, the
reproduced states are held to the token rule and to a comparison that are not
meant for them.

This item lets a manifest state the kind of a single screen or a single state,
with the file's kind as the default. The manifest verification and the
comparison use the kind that applies to each declared state. A manifest that
states no kind below the file keeps today's outcomes (BR8).

The pilot (#2215) needs this item: it adds proposed states to a mockup that
reproduces its application, and those states must be compared. This replaces
the note in #2408 that says the pilot does not depend on it.

Source: issue #2408, epic #1470, the framework contract in
`mockup-framework.md`, the merged specs of #2206, #2207, #2209, #2212, #2214
and #2216, and Luis's decisions of 2026-12-30.

## Terms

- **File kind**: the kind the manifest declares for the whole file, as today.
- **Override**: a kind stated on one screen or on one state.
- **Applied kind**: the kind that results for one state, or for one screen
  that has no states, after the overrides (BR3).
- **Proposal**: a state, or a screen with no states, whose applied kind is
  Design intent.
- **Mixed manifest**: a manifest in which both kinds are applied kinds.

## Resolved Decisions

Decided by Luis on 2026-12-30:

- **D1: The override goes on the screen, on the state, or on both, and the
  most specific one wins.** The state's comes first, then the screen's, then
  the file's. A screen may have no states, so an override on states alone could
  not mark every screen; an override on screens alone could not mark one
  proposed state of a screen that is otherwise reproduced.
- **D2: One proposal makes the whole page mirror the token file.** All the
  states of a mockup share one page and its root style rules, so the existing
  token rule cannot be applied to one state alone. It applies to the page as
  soon as one proposal exists. Token rules scoped to a state were considered
  and rejected: they need a new contract for the page.
- **D3: A proposal's kind changes by hand, after the implementation is
  merged.** It stays Design intent through implementation, review and smoke
  test. A later design change regenerates the state from the application and
  makes its applied kind Reproduction.
- **D4: A whole-screen declaration uses the kind of the state it opens**, which
  is the screen's initial state.
- **D5: The viewer keeps reading the file kind.** Nothing changes in the viewer
  or in the pages that use it.
- **D6: Both kinds are accepted in an override, in both directions.** An
  invalid value makes the manifest not conform. The file kind stays required.

## Use Cases

### Use Case 1: Mark a proposal in a mockup that reproduces the application

**Actor**: A mockup author (designer, product author or engineer) in a
repository opted in to the framework.
**Preconditions**: The manifest's file kind is Reproduction and it conforms.

**Steps**:

1. The author adds the proposed state to the mockup and to the manifest, and
   states the kind Design intent on it.
2. The author runs the manifest verification.
3. The verification finds a proposal, so it also checks that the page mirrors
   every token.
4. The author adds the missing tokens to the page and runs it again.

**Postconditions**: The manifest conforms. The new state is a proposal; every
other state is still a reproduction.

**Information shown**:

- The outcome, with every problem named, as today.
- The applied kind of each screen and state, when the author lists the
  manifest's ids.

**Actions available**:

- State the kind on the screen instead, when the whole screen is a proposal.

**Considerations**:

- A page that reproduces an application usually does not mirror the token file.
  The first proposal then makes the manifest not conform until the tokens are
  added. Until then every citation of that manifest answers Cannot check, those
  of the reproduced states included, because a manifest that does not conform
  answers no citation. The reference says so where it explains the override.
- When the application's stylesheet already declares a token's property with
  another value, the two cannot both stand in the root style rules. The author
  resolves the clash in the page, for example by giving the application's
  property another name there. The verification reports it as it reports any
  different value today.

### Use Case 2: Compare the implementation of a proposal

**Actor**: The design reviewer or the smoke tester of a work item.
**Preconditions**: The work item declares one or more states of a mixed
manifest that conforms.

**Steps**:

1. The actor runs the comparison of #2216 on the item's declared states.
2. For each declared state, the comparison reads its applied kind.
3. Each proposal goes on through the comparison exactly as a state of a Design
   intent mockup does today.
4. Each reproduction answers Not applicable, with the reason.

**Postconditions**: Every declared proposal was compared, or has the result
that #2216 gives when it cannot be. Every declared reproduction is compared by
eye, as today.

**Information shown**:

- The result of each declared state. For a reproduction, the reason says that
  the declared state is a reproduction.

**Considerations**:

- The comparison reads the whole page of the implementation, not only the part
  that is new. A value that matches no token but that the mockup also shows for
  the same property is an observation, not a finding, as #2216 already says. A
  proposal drawn on a reproduced page therefore does not turn into findings the
  application's existing values that the mockup also shows in that state. Any
  other value outside the tokens is still a finding.

### Use Case 3: Turn an implemented proposal into a reproduction

**Actor**: A mockup author.
**Preconditions**: The implementation of the proposal is merged.

**Steps**:

1. The author regenerates the state from the running application.
2. The author makes the state's applied kind Reproduction: by removing its
   override when it would then inherit Reproduction, or by stating Reproduction
   on it.
3. The author runs the manifest verification and opens the change through the
   repository's normal path for a design change.

**Postconditions**: The state is a reproduction, and the application wins a
disagreement about it. When no proposal is left, the page is no longer held to
the token rule.

**Considerations**:

- The kind is not changed in the pull request that implements the proposal.
  When the design tree lives next to the code, that change would make the
  comparison answer Not applicable for the commit under review.
- Nothing reminds the author. A proposal whose kind is never changed keeps
  being compared when a later work item declares it.
- When a later work item changes a state that is already a reproduction before
  its code exists, the author marks it as a proposal again (Use Case 1).

## Business Rules

- BR1 (where a kind can be stated): The kind is stated in the field `$kind`.
  It stays required for the file, and is optional on a screen and on a state.
  It is not the screen's content type, `kind`, which keeps its meaning and is
  still forbidden on a state.
- BR2 (accepted values): An override accepts the same two values as the file,
  matched exactly: `design-intent` and `reproduction`. Anything else, an empty
  value or no value included, is a problem that makes the manifest not conform.
  The problem names the screen or state, the value found and the accepted
  values. An override that repeats what would be inherited is valid.
- BR3 (applied kind): The applied kind of a state is its own override; without
  one, its screen's override; without one, the file kind. The applied kind of a
  screen that has no states is its override; without one, the file kind. See
  [Applied kind](#applied-kind).
- BR4 (whole-screen declaration): A declaration of a whole screen uses the
  applied kind of the screen's initial state, or of the screen when it has no
  states. A proposal in another state must be declared by its state id to be
  compared.
- BR5 (token rule): The page is held to the token rule, in full and as it
  exists today, when at least one applied kind in the manifest is Design
  intent. When every applied kind is Reproduction it is not checked, whatever
  the file kind is. The rule never depends on which state a caller asks about.
- BR6 (comparison): The comparison of #2216 decides from the applied kind of
  each declared state, one by one, and never from the file kind alone. In its
  result table, "the mockup is a reproduction" becomes "the declared state is a
  reproduction". The position of that row, every other row, and what each stage
  does with a result do not change.
- BR7 (which side wins): The source-of-truth order follows the applied kind.
  For a proposal the mockup wins a disagreement with the application; for a
  reproduction the application wins.
- BR8 (no override, no change): A manifest with no override gives the same
  outcome, problems and comparison results as before this item. Only two texts
  differ: the reason of BR6 and the added lines of BR10.
- BR9 (invalid override and the token rule): An invalid override counts as
  absent when BR3 is evaluated for the token rule, so one run still reports the
  token problems that apply. A missing or invalid file kind adds no applied
  kind, and a manifest with no readable screen is held to the token rule by its
  file kind, both as today. A screen with no readable state counts as a screen
  with no states. The manifest does not conform in any of these
  cases, so no citation of it is answered and nothing is compared.
- BR10 (visible result): Listing the manifest's ids shows the applied kind of
  every state and of every screen that has no states. The kind reported for the
  manifest itself is still the file kind. Every existing line of output keeps
  its name, value and meaning.
- BR11 (adoption): The adoption comparison (#2214) keeps counting each manifest
  under its file kind, because that list helps to choose the default for new
  mockups. Its own check of the token file applies to a manifest whenever BR5
  holds that manifest to the token rule.
- BR12 (viewer): The viewer's default size and its inspector rows follow the
  file kind, for proposals too. The comparison is not affected: it opens each
  declared viewport by name, and with no declared viewport both kinds open the
  same way.
- BR13 (life of a proposal): The reference states D3 as the rule for authors:
  when the kind changes, who changes it, and why not in the implementation's
  pull request. No check enforces it.
- BR14 (one definition): The framework reference holds the only statement of
  these rules. Other documents that mention the kind of a mockup point to it or
  agree with it.
- BR15 (earlier versions): A template version before this item ignores an
  override without a message, so its comparison still answers Not applicable
  for a proposal in a Reproduction file. The reference says that a repository
  must have this version before it relies on an override, and that listing the
  ids shows whether it does (BR10).

## Decision Tables

### Applied kind

The first row that matches decides. "Not stated" also covers an invalid value,
only for the purpose of BR9.

| # | State's override | Screen's override | Applied kind |
| --- | --- | --- | --- |
| 1 | Stated | Any | The state's |
| 2 | Not stated, or the screen has no states | Stated | The screen's |
| 3 | Not stated, or the screen has no states | Not stated | The file kind |

Examples:

| File kind | Screen's override | State's override | Applied kind |
| --- | --- | --- | --- |
| Reproduction | — | Design intent | Design intent |
| Reproduction | Design intent | — | Design intent |
| Reproduction | Design intent | Reproduction | Reproduction |
| Design intent | — | Reproduction | Reproduction |
| Design intent | — | — | Design intent |

### Checks by manifest

| # | Applied kinds in a conforming manifest | Token rule | Comparison of a declared state |
| --- | --- | --- | --- |
| 1 | All Design intent | Checked | Every declared state goes on through the comparison |
| 2 | Both (mixed manifest) | Checked, for the whole page | Proposals go on through the comparison; reproductions answer Not applicable |
| 3 | All Reproduction | Not checked | Every declared state answers Not applicable |

A manifest with an invalid override, or with any other problem, does not
conform. Its declarations do not resolve, so the comparison answers Stopped for
the whole run, as it does today.

### Consistency matrix

| Item | Content |
| --- | --- |
| Gate inputs | The file kind, the screen's override, the state's override, and the state or whole screen declared |
| Allowed outcomes | Those that exist today: Conforms and Does not conform for the verification; Not applicable, or the remaining rows of the result table, for the comparison |
| Required next actions | Unchanged. An invalid override adds one: correct the value |
| Mirror surfaces | The framework reference (kinds, manifest fields, token rule, declarations, comparison result table, viewer rows) and the workflow scripts' README. The review contract, the project setup protocol and the scaffold's READMEs name the kinds and their token rule in general terms, and the smoke test and design review protocols act on results; the plan confirms which of them need a change under BR14 |
| Examples | The tables above |

## Statuses / Enum Values

No value is added. The two existing kinds gain two more places to be stated.

| Code value | Display label | Description |
| --- | --- | --- |
| `design-intent` | Design intent | A proposal: the mockup wins a disagreement, and the implementation is compared with it. |
| `reproduction` | Reproduction | A copy of the running application: the application wins a disagreement, and the comparison is Not applicable. |

**Valid transitions** of a state's applied kind, always by hand:

- Design intent → Reproduction when the implementation is merged and the state
  is regenerated from the application.
- Reproduction → Design intent when a work item proposes a change to the state
  before its code exists.

## Acceptance Criteria

- [ ] AC1: In a Reproduction manifest with one state marked Design intent, on a
  page that mirrors every token, the verification reports Conforms.
- [ ] AC2: The same manifest on a page that lacks one token, or declares it
  with another value, reports Does not conform and names the token.
- [ ] AC3: In a run that declares a proposal and a reproduced state of that
  manifest, the proposal is prepared for comparison as a state of a Design
  intent mockup is, and the reproduced state answers Not applicable with the
  reason that the declared state is a reproduction.
- [ ] AC4: Each row of the Applied kind examples gives the applied kind shown,
  in the list of ids, in the token rule and in the comparison.
- [ ] AC5: An override on a screen that has no states decides that screen's
  kind in all three places of AC4.
- [ ] AC6: A whole-screen declaration of a screen whose initial state is a
  reproduction and another state a proposal answers Not applicable; with the
  kinds exchanged, it goes on through the comparison.
- [ ] AC7: A Design intent manifest in which every applied kind is Reproduction
  is not held to the token rule; with one state left as Design intent, it is.
- [ ] AC8: An override with an unknown value, another letter case, an empty
  value, no value or a value that is not text, on a screen and on a state,
  makes the manifest not conform. The problem names the place, what was found
  and the accepted values. In the same run, the token problems that BR9 keeps
  are also reported.
- [ ] AC9: The content type field on a state is still a problem, whether or not
  the state also has an override.
- [ ] AC10: Every existing test of the manifest verification, the comparison,
  the adoption comparison and the viewer passes. An existing expectation
  changes only where this spec changes the text of a reason or adds a line of
  output. Every manifest shipped in this repository is unchanged and gives the
  same outcome.
- [ ] AC11: Listing the ids of a mixed manifest shows the applied kind of each
  state and of each screen with no states, and keeps every line it prints
  today. The manifest's own reported kind is the file kind.
- [ ] AC12: The adoption comparison counts a mixed manifest once, under its
  file kind. When its token file is a link that leads outside the design root,
  a mixed manifest gets the same difference as a Design intent one.
- [ ] AC13: Automated tests cover mixed manifests for AC1 to AC9, AC11 and
  AC12.
- [ ] AC14: The framework reference states where an override can be placed,
  which one wins, the whole-screen rule, the token rule for a mixed manifest
  and its effect on citations, the comparison row, that the viewer follows the
  file kind, the life of a proposal, and the note on earlier versions. It no
  longer says that a kind always applies to the whole file or whole mockup. The
  workflow scripts' README lists the added output.
- [ ] AC15: The viewer's files and the scaffold's example mockup do not change.

## Brief Coverage

### Brief Objective List

| # | Objective (from #2408) |
| --- | --- |
| O1 | A manifest can state the kind of a single screen or state, with the file's kind as the default |
| O2 | The checks and the comparison of #2216 use the kind of each declared state |
| O3 | Decide whether the override goes on the screen, the state or both, and which one wins |
| O4 | Decide how the token rules apply in a manifest that mixes both kinds |
| O5 | Decide what happens to a proposal's kind once it is implemented |
| O6 | In a Reproduction manifest, a state marked Design intent is compared and its token rules are checked |
| O7 | States without an override behave as today, and existing manifests need no change |
| O8 | Tests cover mixed manifests |

### Coverage Matrix

| Objective | Covered by |
| --- | --- |
| O1 | AC4, AC5, AC8, BR1, BR2, BR3 |
| O2 | AC3, AC4, AC6, AC7, BR4, BR5, BR6 |
| O3 | AC4, AC5, D1, BR3 |
| O4 | AC1, AC2, AC7, D2, BR5 |
| O5 | AC14, D3, BR13, Use Case 3 |
| O6 | AC1, AC2, AC3 |
| O7 | AC10, AC15, BR8 |
| O8 | AC13 |

### Deferral Notes

No objective of the brief is deferred. One limit of O7 is stated: a manifest
that already carried a `$kind` on a screen or state, which the contract did not
define and the verification ignored, now has it read. No manifest in this
repository has one. This follows from D1 and D6.

## Out of Scope (MVP)

- A reminder or a check that a proposal's kind changed after its implementation
  was merged (D3).
- Token rules scoped to one screen or state (D2).
- Any change to the viewer, including showing which states are proposals (D5).
- Comparing reproductions with the application, and tools that regenerate a
  mockup from it (#1470, #1442).
- Changing any manifest or page in a repository that uses the template,
  including those of the pilot (#2215).
- Any other rule of the comparison (#2216) or of the UX/design gate (#2330,
  #2331).
- Any change to the design opt-in block, CI workflows or the repository's
  configuration.
