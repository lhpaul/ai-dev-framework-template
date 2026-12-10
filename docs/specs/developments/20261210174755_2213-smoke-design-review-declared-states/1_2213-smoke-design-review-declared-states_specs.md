# Mockup framework: smoke and design review open declared screen states — Spec

**Depends on**: 2211-mockup-framework-layout, 2206-mockup-manifest-contract, 2207-mockup-viewer-shell, 2209-design-references-spec-plan

## Overview

In a repository opted in to the HTML Mockup Framework, a spec now declares
every screen and state its work item affects, by screen id and state id, and
the plan maps each one to the code that builds it (#2209). The two stages that
look at the finished interface do not use those declarations yet. The smoke
runbook says "compare with the design asset", and the design reviewer picks
the pages to open by guessing from the changed file names. Neither opens the
exact screen and state the spec declared, at the sizes the mockup declares, so
their screenshots cannot be compared with the mockup.

This item makes both stages work from the declarations. In an opted-in
repository, each smoke runbook step for a declared state names its screen id
and state id and opens the mockup state, without the viewer's controls, at
every viewport the mockup declares, next to the implementation at the same
size. The design reviewer reads the same declarations and shows the mockup
state beside the implementation instead of inferring pages from file names.
The comparison is a human-style visual review, not a pixel gate. When a
declared design cannot be opened, both stages report Blocked; neither ever
reports a pass for a design it could not see. Codex and DSH gain the design
review surface that today exists only for Claude Code and Cursor.

A repository without the design opt-in block sees no change. The template
itself has no interface and stays not opted in.

Source: issue #2213, epic #1470 (decisions of 2026-11-24), the framework
contract in `mockup-framework.md` (#2211, #2206, #2207, #2209), issue #1389,
and the human-chosen run policy for this item on 2026-12-10.

## Resolved Decisions

Decided before this spec. They are product constraints here and are not
reopened:

- **D1: The design opt-in block is the only switch** (#2211). Both stages gate
  on the block, never on prose, a design folder or a copied scaffold.
- **D2: The declared set comes from the authoring stages** (#2209). It is the
  spec's design references; for a refactor, which has no spec, it is the
  plan's own declarations. The plan's design mapping names where each one is
  built. Declarations are checked by the reference check #2209 delivered.
- **D3: How a mockup state opens is the shell's contract** (#2207). The
  address `#screen=<id>&state=<id>&viewport=<id>&chrome=off`, the viewport
  rules, the chrome-off mode for captures and the page's ready and error
  signals are defined in `mockup-framework.md`; this item uses them and does
  not change them.
- **D4: An unreachable design is reported Blocked, never approved** (#2213
  brief, consistent with #1389). No stage substitutes a similar screen, a
  screenshot, a design-tool frame or framework defaults for a design it could
  not open.
- **D5: The comparison stays a visual review, not a pixel gate** (#2213
  brief). Capture and comparison tooling is #2216 (web) and #1442 (native);
  this item adds none.
- **D6: The review gate in `REVIEW.md` is #2212**, and the design-assets
  convention is #2210. This item edits neither.

Derived by this spec from those sources, and open to override at spec review
(D7 and D10 were decided by Luis on 2026-12-10):

- **D7: Codex and DSH get the design review surface, not an exclusion.** The
  brief allows either. DSH already reviews through the skills Codex uses, so
  one shared design review skill serves both, as the spec, plan and code
  review skills do today. Excluding them would leave the declared-state
  review, and its Blocked rule, missing on two of the four runners. The new
  Codex and DSH surface acts only in a repository that has the design block:
  opted in, where it carries out the whole design review of this spec, or
  invalid configuration, which it reports Blocked (BR1). In a repository
  without the design block it does nothing, so a Codex or DSH runner there
  keeps today's behaviour, and nothing changes on any surface (BR14).
  **Aprobada por Luis el 2026-12-10** (option A: the new surface applies only
  to repositories with the design block).
- **D8: In an opted-in repository the declared set decides what the design
  review opens.** When the item declares one or more states, the review opens
  exactly those, whether or not the changed files look like frontend files.
  When the item states that no screen is affected, or has neither a spec nor
  a plan (Fast Track), the review behaves as today.
- **D9: A declared state counts as reached only when the mockup shows exactly
  what was asked.** The viewer silently falls back to the default screen or
  the initial state when an address does not match the manifest (#2207), so a
  page that loads is not enough: the screen, state, viewport and chrome mode
  the page reports must equal the requested ones, and the page must report
  ready without an error. For a whole-screen declaration the requested state
  is the screen's initial state, or its first state when none is marked
  initial (none when the screen has no states); when the mockup declares no
  viewports the requested viewport is none (full window).
- **D10: Blocked is a result of its own, never folded into a pass or a
  skip.** The design review gains the verdict Blocked and the smoke report the
  step result and verdict BLOCKED. A Blocked design review keeps the pull
  request from being marked ready for human review, exactly as Needs Revision
  does today: until a later review is Approved or a human explicitly accepts
  it (Protocol 91, BR-5). The runner never turns it into Approved and never
  accepts it on a human's behalf, and a later Skipped review does not clear
  it. **Aprobada por Luis el 2026-12-10** (option A: Blocked follows the same
  release rule as Needs Revision).
- **D11: A declared state that differs from its declaration is a review
  finding.** When the implementation does not show what a declaration says
  changes, the design review verdict is Needs Revision, and the smoke step
  fails, as the existing expected-versus-actual smoke rule already does. Small
  visual differences that do not contradict the declaration are reported as
  observations and do not change the verdict.
- **D12: An unreachable implementation keeps today's rule.** When the running
  application cannot be reached (no preview, provider unavailable), the design
  review is Skipped as today and says which declarations it could not compare.
  An invalid design block or declarations that cannot be read are Blocked
  first, with or without a browser provider (BR1, BR3). Once the declarations
  resolve, with no browser provider the review can open neither side, so that
  case is Skipped too, never Blocked; only the design side being unreachable
  while the review can open pages is Blocked.

## Use Cases

### Use Case 1: Write runbook steps for declared states

**Actor**: The plan author (the tech lead agent or a human following
Protocol 02), who writes the smoke runbook.
**Preconditions**: The repository is opted in. The spec (or, for a refactor,
the plan) declares one or more screens and states, and the declarations
resolve.

**Steps**:

1. The author lists the declarations and the viewports each mockup declares.
2. For each declaration, the author writes one runbook step that names the
   mockup, the screen id and the state id (or whole screen).
3. In that step, the author gives the mockup address for each declared
   viewport, with the viewer's controls turned off, and how to reach the same
   screen and state in the implementation at the same size.
4. The expected result restates what the declaration says changes.

**Postconditions**: Every declaration has exactly one runbook step, and that
step covers every viewport its mockup declares.

**Information shown**:

- For each step: mockup, screen id, state id or whole screen, one mockup
  address per viewport, the implementation route and how to reach the state,
  and the expected result.

**Considerations**:

- A mockup that declares no viewports gets one opening at full window, with no
  viewport in the address, and the implementation at the same window size.
- A whole-screen declaration opens the screen's initial state.
- An item whose spec states that no screen is affected has no declared-state
  steps, and the runbook says so.

### Use Case 2: Run the smoke test on declared states

**Actor**: The smoke tester (agent or human following Protocol 04).
**Preconditions**: The repository is opted in, the runbook has declared-state
steps, and the application under test is running.

**Steps**:

1. For each declared-state step and each viewport in it, the tester opens the
   mockup address.
2. The tester confirms the mockup reached the declared screen, state, viewport
   and chrome mode (D9).
3. The tester opens the implementation at the same size and brings it to the
   same state.
4. The tester compares the two by eye and records PASS or FAIL per the
   expected result, with expected versus actual on a failure.

**Postconditions**: The smoke report has one result per declaration and
viewport, and its verdict follows the smoke verdict table.

**Considerations**:

- When the mockup state cannot be reached, the step is BLOCKED with the
  reason; the tester does not compare against anything else.
- A declaration of the item that has no runbook step is reported BLOCKED as
  runbook incomplete; the tester does not write the missing step.
- Declared-state steps are carried out as visual comparisons whichever test
  approach Protocol 04 selects; a committed automated suite does not replace
  them (BR10).

### Use Case 3: Review the implementation against the declared states

**Actor**: The design reviewer (the design review agent or skill, dispatched
by the Work Item Runner in Step 7a of Protocol 91).
**Preconditions**: The repository is opted in. An implementation pull request
belongs to an item that declares one or more states.

**Steps**:

1. The reviewer reads the item's declarations and checks that they resolve.
2. For each declaration and each viewport its mockup declares, the reviewer
   opens the mockup state with the viewer's controls off and confirms it
   reached the declared target (D9).
3. The reviewer opens the implementation at the same size and in the same
   state, using the plan's design mapping and the runbook step to find it.
4. The reviewer places the mockup state beside the implementation in its
   comment and records, per declaration and viewport, Matches, Differs (with
   what differs) or Blocked (with why).
5. The reviewer keeps today's console-error and accessibility checks for every
   implementation page it opened.
6. The reviewer posts the comment with one verdict.

**Postconditions**: The pull request has a design review comment whose verdict
follows the design review decision table.

**Information shown**:

- Per declaration and viewport: mockup, screen id, state id or whole screen,
  viewport, the mockup address opened, the implementation address opened,
  both screenshots side by side, and the result.
- Today's console-error and accessibility findings.

**Considerations**:

- The reviewer never picks pages from changed file names when the item
  declares states (D8).
- A change of the implementation that no declaration covers is reported as an
  observation, not compared against a guessed screen; whether a screen should
  have been declared is the review gate of #2212.

### Use Case 4: A declared design cannot be opened

**Actor**: The design reviewer or the smoke tester.
**Preconditions**: The repository is opted in, and a declaration does not
resolve, its mockup page does not report ready, reports an error, or shows a
different screen, state, viewport or chrome mode than requested.

**Steps**:

1. The actor records the declaration as Blocked (design review) or BLOCKED
   (smoke), naming the declaration, the address tried and what was wrong.
2. The actor goes on with the remaining declarations, so one run reports
   every problem.
3. The actor reports the Blocked verdict with the action needed for each one:
   fix the declaration, fix the mockup or manifest through the path the
   framework defines, or make the mockup available to the run.

**Postconditions**: No pass is reported for a design that was not seen.
Nothing is compared against a substitute.

### Use Case 5: A repository that is not opted in

**Actor**: Any smoke tester, runbook author or design reviewer.
**Preconditions**: The versioned workflow configuration has no design block.

**Steps**:

1. The actor works as today.

**Postconditions**: No declared-state step, mockup address, Blocked verdict
for a design or declaration read is required, shown or run. The design review
still runs only when frontend files changed, picks pages from them, and keeps
its verdicts Approved, Needs Revision and Skipped. The new Codex and DSH design
review surface does nothing (D7).

## Business Rules

- **BR1: The opt-in decides.** Both stages read the opt-in outcome from the
  versioned configuration of the item's artifact repository, the one that owns
  its spec and plan (#2209 D10), every time they run. Not opted in: nothing in
  this spec applies (BR14). Opted in: BR2 to BR13 apply. Invalid
  configuration: the design review is Blocked and the smoke run is BLOCKED,
  naming every block problem, because the stage cannot tell whether the
  declarations apply.
- **BR2: The declared set is read, never inferred.** It is the declarations of
  the item's spec, or of its plan when the item is a refactor (D2). The
  declarations and the mockups are read from the item's artifact repository:
  at the implementation pull request's head when that repository holds the
  pull request, otherwise at the current head of its artifact base branch.
  The stages check them with the reference check at that commit; a result
  recorded for an older commit decides nothing.
- **BR3: Declarations that cannot be read block the stage.** This rule
  applies to an item that has a spec or a plan; a Fast Track item, which has
  neither, has no design section to read and follows BR11. When the item's
  design section is missing, holds neither declarations nor the no-screen
  statement, or holds both, when any declaration is broken, when the reference
  check reports any result other than No screens affected or All references
  resolve (Undeclared reference and Mapping incomplete included), or when the
  reference check cannot run, the design review is
  Blocked and the smoke run is BLOCKED, naming each problem.
- **BR4: Every declaration is opened at every viewport its mockup declares.**
  A mockup that declares no viewports is opened once at full window. A
  whole-screen declaration opens the screen's initial state.
- **BR5: Every mockup opening uses the canonical address with the controls
  off.** The address is the mockup folder's `index.html` followed by
  `#screen=<screen_id>&state=<state_id>&viewport=<viewport_id>&chrome=off`,
  leaving out `state` for a whole screen and `viewport` when none is declared,
  in that key order. Closing the drawers is not a substitute for the
  controls-off mode.
- **BR6: A declared state is reached only when the mockup reports it** (D9):
  the page reports ready, reports no error, and the screen, state, viewport
  and chrome mode it reports equal the requested ones (for a whole screen, its
  initial state or none; with no declared viewport, none). Anything else is
  unreachable.
- **BR7: The implementation is compared at the same size.** The
  implementation is opened at the viewport's width and height, or, when no
  viewport is declared, at the size the mockup shows: the same full window,
  or the device frame's size for a `phone` frame. It is then brought to the
  declared state.
- **BR8: An unreachable design is Blocked, never Approved or PASS** (D4,
  D10). The stage reports each unreachable declaration with what was wrong and
  the action needed, and continues with the others.
- **BR9: A difference from the declaration is a finding** (D11). The design
  review verdict is Needs Revision and the smoke step FAIL when the
  implementation does not show what the declaration says changes.
- **BR10: The runbook covers the declared set.** In an opted-in repository,
  every declaration has one runbook step that names its mockup, screen id and
  state id and gives one mockup address per declared viewport. A declaration
  without a step is runbook incomplete: the plan is not ready, and a smoke run
  reports it BLOCKED. Declared-state steps are carried out as visual
  comparisons whichever test approach Protocol 04 selects (committed suite or
  ad-hoc script), as design fidelity steps are today.
- **BR11: Opted-in items that affect no screen behave as today.** When the
  item states that no screen is affected, or is a Fast Track item with
  neither a spec nor a plan, the design review and smoke run work as they do
  today (D8).
- **BR12: Blocked holds readiness.** A design review whose latest verdict is
  Blocked or Needs Revision keeps the pull request from being marked ready
  for human review until a later review is Approved, or a human explicitly
  accepts it, as Protocol 91 allows for Needs Revision today (D10). A later
  Skipped review compared nothing, so it does not clear an earlier Blocked or
  Needs Revision. The runner never changes a Blocked verdict and never
  accepts one itself. Aprobada por Luis el 2026-12-10 (D10, option A).
- **BR13: The design review stays a visual review.** No pixel threshold, image
  diff, capture tool or comparison script is added (D5). Today's console-error
  and accessibility checks still apply to every implementation page opened.
- **BR14: Repositories without the design block see no change** in the smoke
  protocol, the runbook template's required steps, the design review's
  trigger, page choice, verdicts or comment, or the Work Item Runner's
  handling of it, on any surface: the new Codex and DSH design review surface
  does nothing in them (D7, aprobada por Luis el 2026-12-10).
- **BR15: Every surface states the same rules.** The design review surfaces
  for Claude Code, Cursor, Codex and DSH, and the smoke tester surfaces for
  Claude Code and Cursor, state the same rules and point at the same protocol
  text.

### Design review decision table

Applies when the Work Item Runner reaches the design review gate of an
implementation pull request. Rows are evaluated in order; the first match
decides. "Declared set" is the item's declarations read per BR2.

| # | Opt-in outcome | Declared set | Design side | Implementation side | Verdict | Required next action |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Not opted in | Not read | — | — | As today (Approved, Needs Revision or Skipped; no review when no frontend file changed); the Codex and DSH surface does nothing (D7) | As today |
| 2 | Invalid configuration | Not read | — | — | Blocked | Fix the design block; rerun the review |
| 3 | Opted in | The item has a spec or a plan, and its section is missing, contradictory, any declaration broken, any other result than No screens affected or All references resolve, or the reference check cannot run (BR3) | — | — | Blocked | Fix the declarations, mapping or manifest through the authoring path; rerun |
| 4 | Opted in | No screens affected, or the item has neither a spec nor a plan (Fast Track) | — | — | As today (row 1) | As today |
| 5 | Opted in | One or more declarations | A browser provider is available, and any declaration is unreachable at any viewport | Any | Blocked | Make each named declaration reachable; rerun |
| 6 | Opted in | One or more declarations | All reached, or not opened because no browser provider is available | Not reachable (no preview), or no browser provider is available | Skipped, naming the declarations not compared | As today for Skipped; does not clear an earlier Blocked or Needs Revision (BR12) |
| 7 | Opted in | One or more declarations | All reached | Any declaration differs from what it says changes or cannot be brought to the declared state, or a console error, or a critical or serious accessibility finding | Needs Revision | Fix the implementation; rerun |
| 8 | Opted in | One or more declarations | All reached | Every declaration matches and no blocking finding | Approved | Continue to the reviewer dispatch |

Row 3 applies only to an item with a spec or a plan, so a Fast Track item
never matches it and reaches row 4 (BR3, BR11). Row 5 comes before rows 6
to 8, so a run where one design is unreachable is Blocked even when the application is also unreachable or another declaration
differs; the comment still lists every result. Without a browser provider the
review can open no mockup, so row 5 cannot match and row 6 reports Skipped
(D12). Every row ends in a verdict with a next action; Blocked and Needs
Revision keep the pull request from readiness (BR12), Skipped continues as it
does today.

### Smoke step and verdict table

Applies to a smoke run in a repository with the design block. Rows 1 and 2
apply to the run as a whole, even when it has no declared-state step; rows 3
to 5 apply to each declared-state step and viewport. Rows are evaluated in
order; the first match decides. An item that states no screen is affected,
or a Fast Track item, has no declared-state step and, unless row 1 matches
for an invalid configuration, is smoke tested as today (BR11).

| # | Situation | Step result |
| --- | --- | --- |
| 1 | Invalid configuration (BR1); or, for an item with a spec or a plan, the declarations cannot be read or do not resolve, the reference check reports any other result than No screens affected or All references resolve, or it cannot run (BR3) | BLOCKED, naming each problem |
| 2 | A declaration of the item has no runbook step, or its step lacks a declared viewport (BR10) | BLOCKED, runbook incomplete |
| 3 | The mockup state is not reached (BR6) | BLOCKED, naming the address and what was wrong |
| 4 | The implementation does not show what the declaration says changes, or cannot be brought to the declared state | FAIL, with expected versus actual |
| 5 | The implementation shows what the declaration says changes | PASS |

The run's verdict is FAILED when any step failed, otherwise BLOCKED when row
1 or 2 matched or any step is blocked, otherwise PASSED. Every step is still run and reported
(Protocol 04 fail handling). A BLOCKED run is not a pass: like FAILED, it does
not meet Protocol 04's pass criteria, and each blocked step names the action
needed (Use Case 4); the run is repeated after the action. A step whose
application cannot be started is handled as today: the smoke test stops at its
prerequisites.

## UX Rules

These rules cover what a runbook author, smoke tester, design reviewer and
pull request reader see.

- The runbook template gains a declared-states section, shown only for
  opted-in repositories, with one step per declaration: mockup, screen id,
  state id or whole screen, one mockup address per viewport, the
  implementation route and how to reach the state, and the expected result.
  When the item affects no screen, the section says so in one line.
- The smoke report keeps its table and adds the BLOCKED result and the
  BLOCKED verdict. A blocked or failed declared-state row names the
  declaration and the viewport.
- The design review comment keeps its header and verdict line, so the Work
  Item Runner reads it as today, and accepts the new verdict Blocked. In an
  opted-in repository with declarations it adds a "Declared states" table:
  one row per declaration and viewport with the mockup address, the
  implementation address, the two screenshots side by side, and Matches,
  Differs or Blocked with the reason. Today's sections follow it.
- A Blocked comment names, one line per declaration, the declaration, the
  address tried, what was wrong and the action needed.
- Structure text (headings, column names, results) is English; the "what
  changes" note keeps the document's language.

## Statuses / Enum Values

**Design review verdicts:**

| Code value | Display label | Description |
| --- | --- | --- |
| `approved` | Approved | Every page or declared state reviewed with no blocking finding. Unchanged. |
| `needs_revision` | Needs Revision | A blocking finding: console error, critical or serious accessibility finding, or (opted in) a declared state that differs from what it says changes. |
| `skipped` | Skipped | The review could not run against the implementation (provider unavailable, preview unreachable, nothing to navigate). Unchanged. |
| `blocked` | Blocked | New, opted-in repositories only. The declared design could not be read or opened; never reported as Approved. |

**Smoke step results and verdicts:**

| Code value | Display label | Description |
| --- | --- | --- |
| `pass` / `passed` | PASS / PASSED | The step met its expected result; the run passed every step. Unchanged. |
| `fail` / `failed` | FAIL / FAILED | The step did not meet its expected result; any failed step fails the run. Unchanged. |
| `blocked` | BLOCKED | New, opted-in repositories only. The declared design could not be read or opened, or the runbook misses a declaration; the run is BLOCKED when no step failed. |

**Declared-state results in the design review comment:** Matches; Differs;
Blocked.

**Valid transitions**: There is no stored state. Each review or smoke run
reads the configuration, the declarations and the mockups again at the commit
BR2 names, so a result changes only when they change. The readiness hold
(BR12) follows the latest design review verdict.

## Template-Fit Check and Consumer Sync Impact

**Template-Fit Check (Protocol 02 Step 0, pre-assessed here):** passes. The
rules are stack-agnostic workflow guidance, conditional on an opt-in the
template already ships, and do nothing in a repository without it. The plan
stage runs the check again.

**Sync impact by surface:**

| Surface | Sync treatment | Effect on a consumer that is not opted in |
| --- | --- | --- |
| Protocols 02, 04 and 91, runbook template, `mockup-framework.md` | Always synced (workflow docs tree) | New conditional guidance only; no step, verdict or trigger changes. |
| Design review and smoke tester agent files (Claude, Cursor) | Always synced | Same conditional guidance; no behaviour change. |
| New Codex and DSH design review skill | Synced with the existing skill trees | Available to Codex and DSH runners; acts only when the design block is present, so in a repository without it it does nothing (D7, BR14). |
| Parity and content tests | Test material; placement decided in the plan | No design tree is created or changed. |

No change to CI workflows, the repository's workflow configuration, the sync
manifest, reviewer configuration or checkpoint policy is needed.

## Dependencies and Related Items

- **Depends on**: #2211 (opt-in block), #2206 (manifest and verify script),
  #2207 (viewer, chrome-off mode and viewport switch) and #2209 (declarations
  and reference check). All four are closed.
- **Depends on this item**: #2216 (compare the implementation with the mockup
  by screen and state) and #2215 (pilot), per the epic.
- **Orthogonal** (per the spec-dispatch relationship check): #2212, #2210,
  #2214, #2215 as authoring work. #2212 owns the review gate in `REVIEW.md`,
  including whether an undeclared screen change is acceptable; #2210 owns
  `design-assets.md` and the asset-based fidelity step.
- **Related, not a dependency**: #1389 (the same Blocked rule for design-tool
  references) is still open; this item applies it to declared mockup states
  only.

## Acceptance Criteria

### Smoke

- [ ] AC1: Protocol 04 and the runbook template describe, for opted-in
  repositories only, the declared-state steps (BR4, BR5, BR7, BR10), the
  reached rule (BR6), the BLOCKED result and verdict, and the smoke step and
  verdict table.
- [ ] AC2: Protocol 02's runbook step requires one declared-state step per
  declaration with one mockup address per declared viewport, says a missing
  one leaves the plan not ready (BR10), and says an item with no affected
  screen writes no such step.
- [ ] AC3: Following the protocol in a disposable opted-in repository with the
  scaffold's example mockup, a runbook step for `sign-in` / `invalid` opens
  the two declared viewports with addresses of the form
  `index.html#screen=sign-in&state=invalid&viewport=desktop&chrome=off` and
  `index.html#screen=sign-in&state=invalid&viewport=mobile&chrome=off`, and
  for each the mockup reports that screen, state, viewport and chrome mode as
  reached.
- [ ] AC4: In the same repository, a declared state the manifest does not
  have, or an address the viewer corrects to another screen or state, is
  reported BLOCKED with the address and what was wrong, and is never reported
  PASS.

### Design review

- [ ] AC5: The design review surfaces describe, for opted-in repositories
  only, reading the declared set (BR2, BR3), opening every declaration at
  every declared viewport with the controls off (BR4, BR5), the reached rule
  (BR6), comparing at the same size (BR7), the comment's declared-states table
  and the verdicts of the design review decision table.
- [ ] AC6: Protocol 91's design review gate runs the review for an opted-in
  item that declares states even when no frontend file changed (D8), reads
  the Blocked verdict, and keeps the pull request from readiness while the
  latest verdict is Blocked or Needs Revision (BR12).
- [ ] AC7: Following the design review in the disposable opted-in repository,
  a declaration that does not resolve, or whose mockup reports an error or a
  different target, yields the verdict Blocked naming the declaration and the
  action; the review never yields Approved in that case.
- [ ] AC8: An opted-in item that states no screen is affected, and a Fast
  Track item with neither a spec nor a plan, are reviewed as today:
  frontend-file detection, page choice and the three existing verdicts (BR11).

### Configuration outcomes

- [ ] AC9: In a repository without the design block, Protocol 04, the runbook
  template's required steps, the design review trigger, page choice, verdicts
  and comment, and Protocol 91's handling of them are unchanged on every
  surface, and the Codex and DSH design review surface does nothing there
  (BR14, D7), and the template itself remains not opted in.
- [ ] AC10: In a repository whose design block is invalid, the protocols say
  the design review is Blocked and the smoke run BLOCKED, naming every block
  problem (BR1).

### Parity and safety

- [ ] AC11: Claude Code, Cursor, Codex and DSH each have a design review
  surface (for Codex and DSH, acting only when the design block is present,
  D7); all four, and the Claude Code and Cursor smoke tester surfaces,
  carry the declared-state rules and point to the protocol text, and an
  automated check fails when one surface drops them (BR15, D7).
- [ ] AC12: No capture, image comparison or pixel tooling is added, and the
  design review keeps today's console-error and accessibility checks (BR13).
- [ ] AC13: The workflow test suites that passed before this change still
  pass.

## Brief Coverage

### Brief Objective List

| # | Objective (from #2213) |
| --- | --- |
| O1 | Smoke (04) and the runbook template: for UI items in an opted-in project, steps name `screen_id` / `state_id` |
| O2 | Smoke opens them via `#screen=<id>&state=<id>` at every declared viewport with `chrome=off` |
| O3 | `design-reviewer` reads the declared states from the spec instead of guessing pages from changed files |
| O4 | `design-reviewer` renders the mockup state next to the implementation |
| O5 | The comparison stays visual review, not a pixel gate |
| O6 | Unreachable design: report blocked, never approved (consistent with #1389) |
| O7 | Parity: add the Codex and DSH `design-reviewer` surfaces, or record why they are excluded |
| O8 | Repos without the `design:` block see no change |
| O9 | No capture or compare tooling |
| O10 | Depends on #2206 and #2207 |

### Coverage Matrix

| Objective | Covered by |
| --- | --- |
| O1 | AC1, AC2, BR10, Use Case 1 |
| O2 | AC1, AC3, BR4, BR5, BR6 |
| O3 | AC5, AC6, BR2, BR3, D8 |
| O4 | AC5, BR7, UX Rules, Use Case 3 |
| O5 | AC12, BR13, D5 |
| O6 | AC4, AC7, AC10, BR8, BR12, D4, D10 |
| O7 | AC11, BR15, D7 |
| O8 | AC9, AC13, BR1, BR14, D1 |
| O9 | AC12, BR13, Out of Scope |
| O10 | Dependencies and Related Items |

### Deferral Notes

- **Codex and DSH smoke tester surfaces**: they have no smoke tester surface
  today and follow Protocol 04 directly; the brief asks parity only for the
  design review. The declared-state rules reach them through Protocol 04.
  Human confirmation not requested (outside the brief).
- **Comparison tooling** (O9): paired captures and token and structure checks
  are #2216; native fidelity is #1442. Human confirmation not requested
  (decided in #1470).

## Out of Scope (MVP)

- The review gate in `REVIEW.md`, including whether an undeclared screen
  change is acceptable (#2212).
- Editing `design-assets.md` or the asset-based fidelity step it drives
  (#2210).
- Capture, image comparison, token or structure conformance tooling (#2216,
  #1442), and any pixel threshold.
- Changing the viewer, the shell, the manifest contract or the reference check.
- Design-tool (Figma) node resolution (#1389).
- Smoke tester surfaces for Codex and DSH.
- Citing a design tree that lives in another repository (#2209 D10).
- Changing any consumer repository, manifest or design tree.
- Any change to CI workflows, the repository's workflow configuration, the
  sync manifest, reviewer configuration or checkpoint policy.
