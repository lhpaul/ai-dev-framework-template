# Mockup framework: UX/design gate in the review contract — Spec

**Depends on**: 2206-mockup-manifest-contract, 2209-design-references-spec-plan, 2211-mockup-framework-layout

## Overview

In a repository opted in to the HTML Mockup Framework, a spec declares every
screen and state its work item affects and the plan maps each one to the code
that builds it (#2209). The review contract does not look at any of that. A
plan or an implementation can change a screen nobody named, skip a declared
state, add a state the mockup does not have, or drift from the design tokens,
and no review catches it.

This item adds a UX/design gate to the review contract (`REVIEW.md`). The
internal plan review and code review apply it in opted-in repositories when
the change touches the user interface. Everything a script can decide is
decided by the checks the framework already ships; the reviewer judges only
what a script cannot. When the reviewer cannot read a referenced screen or
state, the gate reports it as blocked and never approves it.

A repository without the design opt-in block sees no change. The template
itself has no interface and stays not opted in.

Source: issue #2212, epic #1470, the framework contract in
`mockup-framework.md` (#2211, #2206, #2207, #2209), issue #1389, #2213, and
Luis's decisions on this item.

## Resolved Decisions

**Decisiones 1A, 2A y 3A decididas por Luis el 2026-12-14.** They are product
constraints here and are not reopened:

- **D1 (1A): Only the internal plan review and code review decide the gate.**
  This covers the Claude Code, Cursor, Codex and DSH review surfaces, in
  parity. The automated pull request reviewers (`pr-agent` and
  `local-ai-reviewer`) may report findings, but they do not decide the gate.
  When a configured Step 7a reviewer is hosted (`coderabbit` or
  `codex-github`), the agent conducting the session applies the gate in its
  place and records its result; the hosted service does not decide it
  (amendment decided by Luis on 2026-12-14, option A).
- **D2 (2A): A Fast Track change that touches the interface skips the screen
  and state mapping**, but its manifest and `:root` tokens are still reviewed
  when the diff touches the design tree or the interface.
- **D3 (3A): A shared component, style or token change that alters a screen
  the spec did not list** is a blocking finding when the reviewer can name the
  affected screen, and an important finding when the reviewer cannot determine
  which screens are affected.

Taken from earlier items:

- **D4: The design opt-in block is the only switch** (#2211).
- **D5: The gate calls the shipped checks for everything mechanical**
  (#2212 brief): the manifest verification (#2206), which includes the token
  mirroring of design-intent mockups, and the design reference check (#2209).
  Neither check changes.
- **D6: A design that cannot be read is blocked, never approved** (#2212
  brief, consistent with #1389 and #2213).
- **D7: A blocked gate result uses the existing review verdict.** It is a
  blocking finding labelled Blocked, so the review verdict is NEEDS REVISION.
  No verdict is added and the Work Item Runner's handling of verdicts does not
  change. The one change to its protocol is a paragraph in Step 7a of Protocol
  91 that states D1's hosted-reviewer rule (same amendment).
  It holds readiness like any blocking finding, following the release rule
  #2213 D10 set for Blocked.

Derived by this spec from those sources, and open to override at spec review:

- **D8: The manifest must have every new or changed state, on every path.**
  On a Fast Track change this is part of reviewing the manifest (D2), not of
  the screen and state mapping.
- **D9: The manifest verification must pass at the reviewed commit**, whether
  or not the change under review introduced the failure.
- **D10: An item whose path requires a spec or a plan is never treated as Fast
  Track because a document cannot be found.** A feature or refactor whose
  declarations cannot be read is blocked. The mockup-only pull request is the
  one feature pull request that expects neither (BR10).
- **D11: A state of a declared screen that no declaration covers counts as
  unlisted**, under the D3 severity rule. A whole-screen declaration covers
  the screen's states.

## Use Cases

### Use Case 1: Review a plan under the gate

**Actor**: The plan reviewer (the plan review agent, command or skill, or a
human following the review contract).
**Preconditions**: The repository is opted in. A plan is under review for a
feature or a refactor.

**Steps**:

1. The reviewer runs the design reference check on the plan at the commit
   under review, and for a feature on its spec too (BR4).
2. The reviewer judges whether each mapped declaration's implementation paths
   and tasks exist in the plan and can build it.
3. The reviewer judges whether any path or task in the plan would change a
   screen or state no declaration covers.
4. The reviewer records the gate result and the findings.

**Postconditions**: Every declared screen and state is mapped to an
implementation path and a task, or the review holds a finding for it. No
unlisted screen change passes unreported.

**Information shown**:

- One gate result line: Passed, Findings, Blocked or No UI change.
- For each finding: the screen and state, what is wrong and the action needed.

### Use Case 2: Review an implementation under the gate

**Actor**: The code reviewer (the code review agent, command or skill, or a
human following the review contract).
**Preconditions**: The repository is opted in. An implementation pull request
is under review.

**Steps**:

1. The reviewer establishes the item's path (feature, refactor, Fast Track,
   hotfix, mockup-only pull request or other) and whether the change touches
   the interface.
2. For a feature or refactor, the reviewer reads the declarations and the
   mapping and runs the design reference check on the plan, and for a feature
   on its spec too (BR4).
3. When the gate judges the change, the reviewer runs the manifest
   verification on the design tree (BR9).
4. The reviewer judges whether new or changed states exist in the manifest
   and, for a feature or refactor, whether the mapping is honoured and whether
   an unlisted screen changed.
5. The reviewer records the gate result and the findings.

**Postconditions**: The gate result and its findings are part of the code
review verdict.

**Considerations**:

- A change that only touches files that look like interface code, with no
  visible or behavioural change for the user, does not touch the interface.
- Comparing the running interface with the mockup by eye stays with the design
  review (#2213). The code review gate reads declarations, manifests, tokens
  and the diff.

### Use Case 3: A referenced screen or state cannot be read

**Actor**: The plan reviewer or the code reviewer.
**Preconditions**: The repository is opted in, and a declaration does not
resolve, the declarations cannot be read, a feature's spec cannot be found,
or a check cannot run. An invalid design block or an opt-in that cannot be
read is reported Blocked the same way.

**Steps**:

1. The reviewer records a blocking finding labelled Blocked, naming the screen
   and state or the document, what was wrong and the action needed.
2. The reviewer carries out every other check that does not depend on what
   could not be read, so one review reports every problem.
3. The review verdict is NEEDS REVISION.

**Postconditions**: No approval is given for a design that was not read.
Nothing is judged against a substitute.

**Considerations**:

- The reviewer never adds, removes or rewrites a screen or state declaration
  to clear the finding, and never substitutes a similar screen, a screenshot,
  a design-tool frame or framework defaults. Declaring one more screen needs a
  spec amendment (a refactor amends its plan).
- The finding stays until a later review reads the design at the new commit.

### Use Case 4: A repository that is not opted in

**Actor**: Any reviewer.
**Preconditions**: The versioned workflow configuration has no design block.

**Steps**:

1. The reviewer reviews as today.

**Postconditions**: No design check runs, no gate result line is written and
no new finding, label or severity rule applies.

## Business Rules

- **BR1: The opt-in decides.** The gate reads the opt-in outcome from the
  versioned configuration of the item's artifact repository, the one that owns
  its spec and plan, on every review. Not opted in: nothing in this spec
  applies. Invalid configuration: the gate is Blocked and names every block
  problem. An opt-in read that fails is never read as Not opted in: the gate
  is Blocked.
- **BR2: Evidence is read at the reviewed commit.** Declarations, mapping and
  design tree are read from the item's artifact repository: at the reviewed
  pull request's head when that repository holds the pull request, otherwise
  at the current head of its artifact base branch. A result recorded for an
  older commit decides nothing.
- **BR3: The change touches the interface** when the diff changes a file under
  the design root, when the item declares one or more screens, or when the
  change alters what a user sees or does. At plan review, the diff is the
  changes the plan sets out. File names are a hint, not the rule. Every row
  below that asks whether a change touches the interface uses this definition.
  An item that states no screen is affected but alters what a user sees or
  does is judged under BR7.
- **BR4: The declared set is read, never inferred.** It is the spec's design
  references, or the plan's own declarations for a refactor. Plan review and
  code review of a feature or refactor run the reference check on the plan
  before any result, No UI change included, so a mapping the spec did not
  declare is never skipped. For a feature they also run it on the spec: the
  check on a plan treats a plan with no spec beside it as a refactor plan, and
  a spec without its section as declaring nothing, so the plan's answer alone
  never shows that the spec was read. A feature whose
  spec cannot be found, or whose spec check does not answer No screens
  affected or All references resolve, is Blocked (D10, BR11), whatever the
  plan's check answers.
- **BR5: Every declaration is mapped.** At plan review, each declared screen
  and state has at least one implementation path and one task, both present in
  the plan and able to build the declared change.
- **BR6: The mapping is honoured.** At code review, each declared change is
  present and delivered at its mapped paths. A missing change is blocking.
  Delivery somewhere else is blocking unless the pull request documents the
  deviation, as the contract's existing deviation rule allows.
- **BR7: Unlisted screens and states** (D3, D11). A plan that would change, or
  an implementation that changes, a screen or state no declaration covers is
  blocking when the reviewer can name it, including through a shared
  component, style or token. When a shared change may reach screens the
  reviewer cannot determine, it is an important finding that names the shared
  change. Naming a screen means naming the screen, route or page a user sees,
  whether or not the manifest has it yet.
- **BR8: New or changed states exist in the manifest** (D8). A state of the
  interface that the implementation adds or changes and that no manifest holds
  is blocking.
- **BR9: The manifest verification passes** (D9). At code review, whenever
  the gate judges the change (code rows 4, 5 and 7 below), a failed
  verification, including tokens that a design-intent mockup does not mirror
  in `:root`, is blocking. The reviewer does not repeat by hand what the
  verification decides.
- **BR10: Fast Track, hotfix and other pull requests with no spec or plan**
  (D2). BR4 to BR7 do not apply. BR8 and BR9 apply when the change touches
  the interface (BR3), a change to the design tree included. This includes the mockup-only pull request
  the framework defines for a mockup that lives with the product: a feature
  pull request for the mockup's own backlog item that changes only design
  tree files and its release-note fragment. It is reviewed under this rule,
  not as a feature that expects a spec and a plan (D10). A feature pull
  request that changes anything else is not mockup-only.
- **BR11: Blocked is never approved** (D6, D7). The gate is Blocked when the
  design block is invalid; the declarations of a feature or refactor cannot be
  read or their section is missing; a referenced screen or state is malformed,
  does not resolve or cannot be checked; or a check the gate needs cannot run.
  A declaration the check reports as unmapped or undeclared was read: it is an
  ordinary blocking finding, not Blocked. The check reports Broken references
  before it looks for undeclared or unmapped entries, so a Broken answer does
  not clear them: the reviewer still compares the plan's mapping with the
  declared set and judges BR5 (plan review) or BR6 (code review) and BR7 for
  every declaration that was read. This holds whichever document is broken,
  the spec's or the plan's, and in every Blocked row below.
- **BR12: Automated reviewers do not decide the gate** (D1). Their findings
  are handled by the reviewer loop as any other finding. They do not report
  the gate Blocked because they cannot run a check, and their clean result
  does not satisfy the gate.
- **BR13: Every internal review surface states the same rules.** The plan
  review and code review surfaces for Claude Code, Cursor, Codex and DSH point
  at the one gate text in the review contract. For a hosted Step 7a reviewer,
  Step 7a of Protocol 91 tells the agent conducting the session to apply it
  (D1).

### Plan review: what the gate does

Rows are evaluated in order; the first match decides.

| # | Situation | Gate does |
| --- | --- | --- |
| 1 | Not opted in | Nothing; no result line |
| 2 | Invalid design block, or the opt-in cannot be read (BR1) | Blocked |
| 3 | The declarations or the design section cannot be read (a missing design section included), the reference check cannot run, or, for a feature, the spec cannot be found or its check does not answer No screens affected or All references resolve (BR4, BR11) | Blocked; for every declaration that was read, BR5 and unlisted screens (BR7) are still judged (BR11) |
| 4 | The reference check on the plan answers No screens affected, and the planned change does not touch the interface (BR3) | Result: No UI change |
| 5 | Anything else | Reference check, BR5, BR7, and BR11 for each declaration |

### Code review: what the gate does

Rows are evaluated in order; the first match decides. The item's path, not the
files found, says whether a spec or a plan is expected (D10). Fast Track,
hotfix, the mockup-only pull request (BR10) and other pull requests expect
neither.

| # | Situation | Gate does |
| --- | --- | --- |
| 1 | Not opted in | Nothing; no result line |
| 2 | Invalid design block, or the opt-in cannot be read (BR1) | Blocked |
| 3 | No spec or plan by path, and the change does not touch the interface (BR3) | Result: No UI change |
| 4 | No spec or plan by path, and the change touches the interface (BR3) | BR8 and BR9 (BR10) |
| 5 | Feature or refactor whose declarations or mapping cannot be read (a missing design section included), or whose reference check cannot run, or a feature whose spec cannot be found or whose spec check does not answer No screens affected or All references resolve (BR4, BR11) | Blocked; BR8 and BR9 are still checked, and for every declaration that was read, BR6 and unlisted screens (BR7) are still judged (BR11) |
| 6 | Feature or refactor whose reference check on the plan answers No screens affected, and the change does not touch the interface (BR3) | Result: No UI change |
| 7 | Anything else | Reference check, BR6, BR7, BR8, BR9, and BR11 for each declaration |

### Gate result

The gate result is the first that applies.

| Result | When | Review verdict |
| --- | --- | --- |
| Blocked | Any Blocked finding | NEEDS REVISION |
| Findings | Any other gate finding | Follows the contract's existing severity rules |
| No UI change | Plan row 4, or code rows 3 and 6 | Decided by the rest of the review |
| Passed | Any other case: the gate judged the change and found nothing | Decided by the rest of the review |

## Statuses / Enum Values

| Code value | Display label | Description |
| --- | --- | --- |
| `passed` | Passed | The gate judged the change and found nothing. |
| `findings` | Findings | The gate found a problem in a design it could read. |
| `blocked` | Blocked | A referenced screen or state, or a check the gate needs, could not be read or run. Never approved. |
| `no_ui_change` | No UI change | Opted in, and the change does not touch the interface. |

**Valid transitions**: There is no stored state. Each review evaluates the
gate again at the commit under review.

## Operational Visibility

- **Review output**: in an opted-in repository, every internal plan review and
  code review states one line, `UX/design gate: <result>`, and lists its
  findings with the rest of the review. For a hosted Step 7a reviewer, the
  agent conducting the session records that line (D1).

## Template-Fit Check and Consumer Sync Impact

**Template-Fit Check:** passes. The rules are stack-agnostic review guidance,
conditional on an opt-in the template already ships, and do nothing in a
repository without it. The plan stage runs the check again.

| Surface | Sync treatment | Effect on a consumer that is not opted in |
| --- | --- | --- |
| `REVIEW.md` | Always synced | New conditional section; no change to any review. |
| Review agents, commands and skills (Claude Code, Cursor, Codex, DSH) | Synced with their trees | Pointer to the conditional gate; no change. |
| Framework contract page | Always synced | Describes the gate; no change. |
| Protocol 91, Step 7a | Always synced | Hosted-reviewer paragraph that applies only when opted in; no change. |
| Parity and content tests | Test material; placement decided in the plan | No design tree is created or changed. |

No change to CI workflows, the repository's workflow configuration, the sync
manifest, reviewer configuration or checkpoint policy is needed.

## Dependencies and Related Items

- **Depends on**: #2206 (manifest and verification) and #2209 (declarations
  and reference check), both closed as completed; #2211 (opt-in block).
- **Related**: #2213 (design review of declared states) is the visual side and
  is not changed here. #1389 (the same Blocked rule for design-tool
  references) is still open and is not a dependency.
- **Orthogonal** (per the spec-dispatch relationship check): #2210, #2214,
  #2215 and #2216.

## Acceptance Criteria

The examples use a disposable opted-in repository with the design scaffold's
example mockup.

### Gate

- [ ] AC1: The review contract holds one UX/design gate that states its two
  conditions (opted in, and the change touches the interface), the two
  decision tables, the gate result and the rules of this spec.
- [ ] AC2: The plan review checks require the reference check and that every
  declared screen and state has an implementation path and a task; a plan that
  omits the mapping of a declared `sign-in` / `invalid` gets a blocking
  finding.
- [ ] AC3: On a feature or refactor, a plan or an implementation that changes
  a screen no declaration covers, and that the reviewer can name, gets a
  blocking finding, whether the change alters what a user sees or what a user
  does; a shared token or component change whose affected screens cannot be
  determined gets an important finding.
- [ ] AC4: An implementation that lacks a declared change, or delivers it
  outside its mapped paths without documenting the deviation, gets a blocking
  finding.
- [ ] AC5: An implementation that adds an interface state no manifest holds
  gets a blocking finding, on a feature and on a Fast Track change.
- [ ] AC6: A design-intent mockup that does not mirror a token in `:root`
  fails the manifest verification, and the code review holds it as a blocking
  finding, on a feature and on a Fast Track change.
- [ ] AC7: A declaration that names a state the manifest does not have yields
  a Blocked finding and the verdict NEEDS REVISION, never APPROVED; the same
  holds for an invalid design block, a missing design section and a check that
  cannot run. When one declaration is broken, a declared `sign-in` / `invalid`
  that the plan leaves unmapped still gets its own blocking finding in the
  same review.
- [ ] AC8: A feature whose spec or plan cannot be found is Blocked, not
  reviewed as Fast Track; a mockup-only pull request that changes only design
  tree files and its release-note fragment is not Blocked for having no spec
  or plan and gets the manifest checks (BR8, BR9). A feature whose plan states
  no screen is affected but whose spec has no design section is Blocked, at
  plan review and at code review, not given No UI change.
- [ ] AC9: A Fast Track change to the interface gets no screen or state
  mapping finding; a Fast Track change, or a feature or refactor whose
  reference checks answer No screens affected, that does not touch the
  interface gets the result No UI change. A plan or a change that states no
  screen is affected but changes a file under the design root touches the
  interface and does not get No UI change; a spec with one broken
  declaration still gets the mapping of its other declarations judged.

### Configuration and surfaces

- [ ] AC10: In a repository without the design block, no design check runs, no
  gate result line is written and no review changes, on any surface, and the
  template itself remains not opted in.
- [ ] AC11: The review contract says that automated reviewers may report
  findings but do not decide the gate, and do not report it Blocked for being
  unable to run a check.
- [ ] AC12: The plan review and code review surfaces for Claude Code, Cursor,
  Codex and DSH each point at the gate, and an automated check fails when one
  of them drops it and passes when it is restored.
- [ ] AC13: No capture, comparison or new verification tooling is added, no
  review verdict is added, and the workflow test suites that passed before
  this change still pass.
- [ ] AC14: Step 7a of Protocol 91 says that, in an opted-in repository, when
  a configured reviewer is hosted, the agent conducting the session applies
  the gate in its place and records its result.

## Brief Coverage

### Brief Objective List

| # | Objective (from #2212) |
| --- | --- |
| O1 | A UX/design gate in `REVIEW.md`, applied only when the project opted in and the change touches UI |
| O2 | Plan review: every listed screen and state is mapped to an implementation path and task |
| O3 | Plan review: no unlisted screen is changed |
| O4 | Code review: the mapping is honoured |
| O5 | Code review: new or changed states exist in the manifest |
| O6 | Code review: the manifest verification passes |
| O7 | Code review: tokens are mirrored in `:root` for a design-intent mockup |
| O8 | Unreachable design is reported blocked, never approved (consistent with #1389) |
| O9 | The gate calls the #2206 verify script for anything mechanical; the reviewer judges only what a script cannot |
| O10 | Repositories without the `design:` block see no change |
| O11 | Claude, Cursor, Codex and DSH review surfaces stay in parity |
| O12 | Depends on #2206 and #2209 |

### Coverage Matrix

| Objective | Covered by |
| --- | --- |
| O1 | AC1, BR1, BR3 |
| O2 | AC2, BR5 |
| O3 | AC3, BR7, D3, D11 |
| O4 | AC4, BR6 |
| O5 | AC5, BR8, D8 |
| O6 | AC6, BR9, D9 |
| O7 | AC6, BR9 |
| O8 | AC7, AC8, BR11, D6, D7 |
| O9 | AC13, BR9, D5 |
| O10 | AC10, BR1, D4 |
| O11 | AC12, AC14, BR13 |
| O12 | Dependencies and Related Items |

No objective is deferred.

## Out of Scope (MVP)

- A gate in the spec review: the spec stage already runs the reference check
  (#2209).
- Capture, image comparison or structure conformance tooling (#2216, #1442),
  and any change to the manifest verification or the reference check.
- Changing the design review or the smoke test (#2213), and the design-assets
  convention (#2210).
- Design-tool (Figma) node resolution (#1389).
- Letting the automated reviewers run or decide the gate (D1).
- A new review verdict or any change to the Work Item Runner's handling of
  review verdicts (D7).
- Citing a design tree that lives in another repository (#2209).
- Changing any consumer repository, manifest or design tree.
- Any change to CI workflows, the repository's workflow configuration, the
  sync manifest, reviewer configuration or checkpoint policy.
