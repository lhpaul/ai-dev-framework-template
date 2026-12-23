# Mockup framework: compare the implementation with the declared mockup states — Spec

**Depends on**: 2206-mockup-manifest-contract, 2207-mockup-viewer-shell, 2209-design-references-spec-plan, 2213-smoke-design-review-declared-states

## Overview

In a repository opted in to the HTML Mockup Framework, the smoke test and the
design review already open every screen and state a work item declares, at
every declared size, next to the implementation (#2213). The comparison itself
is still one agent or one person looking at two pages, so a wrong colour, a
missing button or a changed label is found only if someone notices it.

This item adds a conformance check to those two stages, for web applications
and design-intent mockups. For each declared screen, state and size it
captures both sides as a pair, checks the implementation's colours, fonts,
spacing and corner radii against the design tokens, and checks that the key
texts and controls the mockup marks are present. It asserts no layout and
compares no pixels: whether the screen looks right stays a judgement, now made
on paired images. Its results feed the design review, the smoke test and the
UX/design gate that already exist; it adds no gate.

A repository without the design opt-in block sees no change. The template
itself has no interface and stays not opted in.

Source: issue #2216, epic #1470, the framework contract in
`mockup-framework.md`, the merged specs of #2206, #2207, #2209, #2212 and
#2213, and Luis's instructions for this spec.

## Resolved Decisions

Taken from the issue, the epic and earlier items. They are product constraints
here and are not reopened:

- **D1: Web and design intent only.** Reproduction mockups and native
  applications are not compared (#2216, #1470, #1442).
- **D2: No pixel gate.** No image difference, threshold or layout assertion
  (#2216, #2213 D5).
- **D3: No new gate.** Results feed the design review and the smoke test
  (#2213) and the UX/design gate (#2212).
- **D4: The design opt-in block is the only switch** (#2211).
- **D5: Nothing is improvised.** A screen, state or route that does not resolve
  is a stop, and no substitute is compared (#2216, #1389, #2213 D4).
- **D6: No running implementation is Skipped with its reason, never a pass**
  (#2216, #2213 D12).
- **D7: The browser is the one the repository configures** in its browser
  automation provider; no other browser tool is added (#2216).

Derived by this spec from those sources, and open to override at spec review:

- **D8: The runbook step says where a screen lives in the implementation.**
  Each declared-state step already gives the implementation route and how to
  reach the state (#2213). The step's route is used first, and the manifest's
  `route` when the step gives none. Nothing is added to the manifest or to the
  design block, and #1669 is not needed: it maps a design surface to source
  folders, not a screen to an address.
- **D9: The cause decides the result.** Something missing from the documents is
  a stop. Something missing from the run is Skipped. Something wrong in the
  implementation is a finding. Two exceptions are stops: a route the
  application does not have, because the issue makes it a hard stop, and a
  check that cannot complete, because its answer is unknown.
- **D10: Only values the product sets are compared**, and a value the mockup
  itself uses is never a finding against the implementation (BR8, BR9).
- **D11: Key texts and controls are the ones the mockup marks.** Guessing them
  from the page would report sample data (names, amounts, table rows) as
  missing. The mark is made in the mockup page, not in the manifest (BR11).
- **D12: The check ships with the synced workflow scripts, inert without the
  design block**, as the manifest verification and the reference check do. The
  scaffold carries the marked example mockup. The issue says it ships as part
  of the opt-in scaffold; a copy there would not reach repositories that
  already adopted the framework, because adoption refreshes only the viewer
  files (#2214).

## Use Cases

### Use Case 1: Compare a declared state

**Actor**: The design reviewer or the smoke tester, while carrying out a
declared state (#2213).
**Preconditions**: The repository is opted in, the item's declarations resolve
and the application is running.

**Steps**:

1. The actor opens the mockup state and confirms it is reached, as today.
2. The actor opens the implementation at the screen's route, at the same size,
   follows the runbook step to bring it to the declared state, and confirms the
   visible sign that comes with the instructions (BR6).
3. The actor runs the conformance check on both open pages.
4. The check captures both sides, compares the values and looks for the marked
   texts and controls.
5. The actor judges the paired captures by eye, as #2213 says.
6. The actor records the conformance result beside the by-eye result.

**Postconditions**: Every declaration has one conformance result per viewport,
with its pair of captures.

**Information shown** (per declaration and viewport):

- Mockup, screen id, state id or whole screen, viewport and size.
- The mockup address and the implementation address opened.
- Both captures, side by side.
- The result, with its reason unless it is Conforms.
- Each finding: the element, the property, the value found and, for a missing
  text or control, what the mockup marks.
- Observations, and the parts of the page left out with their reason.

### Use Case 2: Say how to reach a screen and state

**Actor**: The plan author, who writes the smoke runbook (Protocol 02).
**Preconditions**: The repository is opted in and the item declares one or more
states.

**Steps**:

1. For each declaration, the author checks whether the manifest's route opens
   the screen as written.
2. When it does not, the author writes in the runbook step the concrete route
   that does, and which application it belongs to when the item touches more
   than one.
3. For a state other than the one the route opens on, the author writes how to
   reach it: the test data, the test user by name, the actions, or a simulated
   service answer the project's tests already support. With the
   instructions, the author names the visible sign that shows the state was
   reached.
4. The author names any part of the page to leave out of the value comparison,
   with the reason.
5. When the implementation is not a web application, the author says so in the
   step.

**Postconditions**: Someone who has never seen the application can reach every
declared state from the runbook.

**Considerations**:

- The step names a test user or a secret by reference, never its password or
  value.

### Use Case 3: The comparison cannot be made

**Actor**: The design reviewer or the smoke tester.
**Preconditions**: The repository is opted in and a declared state cannot be
compared.

**Steps**:

1. The actor records Stopped or Skipped for that declaration, with the reason
   and the action needed (conformance result table).
2. The actor goes on with the remaining declarations, so one run reports every
   problem.

**Postconditions**: No declaration that was not compared is reported as
conforming, and nothing was compared with a substitute.

### Use Case 4: A repository that is not opted in

**Actor**: Any design reviewer, smoke tester, plan author or code reviewer.
**Preconditions**: The versioned workflow configuration has no design block.

**Steps**:

1. The actor works as today.

**Postconditions**: The check does not run, no result is recorded and nothing
new is required or installed.

## Business Rules

### Scope and evidence

- **BR1: The check runs inside the two stages of #2213**, for the declared set,
  the viewports and the reached rule those stages already use. It opens no
  other page and picks no page from changed files.
- **BR2: Both sides are captured as a pair**, at the same size, from the pages
  the check read, with the mockup's controls off. The capture is evidence for
  the by-eye comparison and never decides a result.
- **BR3: A result belongs to the commits it was made on.** It names the
  implementation commit reviewed, the commit the design tree was read at and
  the application address. A result for another implementation commit, or
  for another commit of the design tree and the runbook, decides nothing.

### Finding the screen in the implementation

- **BR4: The route is resolved in this order**, and the first that applies is
  used:
  1. the route in the declaration's runbook step;
  2. the manifest's `route` for the screen, when it is an address that opens as
     written: it starts with `/` and has no variable part, such as `:id`,
     `[id]` or `{id}`;
  3. otherwise the route does not resolve and the declaration is Stopped.

  When both exist and differ, the runbook's is used and the report shows both.
- **BR5: The design tree and the application may live in different
  repositories.** The mockup, the manifest, the tokens, the spec, the plan and
  the runbook are read from the item's artifact repository, for example a
  knowledge repository acting as workflow hub (#2209 D10, #2213 BR2). The
  application runs from the product repository. The route joins them, because
  it is an address inside the running application and not a file path. The run
  supplies the application's base address. When the item touches more than one
  application, the runbook step names which one, and the run supplies one base
  address for each.
- **BR6: The declared state is reached only by the runbook step.** A whole
  screen, or a screen's initial state, needs no instructions when opening the
  route is enough. Any other state with no instructions is Stopped. Instructions
  come with the visible sign that shows the state was reached, for example an
  error message; the actor confirms it before the check runs. Instructions with
  no sign are Stopped, and a sign that does not appear means the state was not
  reached. Instructions
  may use test data, a test user, actions or a simulated service answer. The
  page is never edited to look like the state, and a similar state is never
  used instead.

### Token conformance

- **BR7: What is compared.** On the visible elements of the implementation in
  the declared state: text, background and border colours; font family and
  font size; padding, margin and the gap between items; and corner radius.
  Nothing else is compared: not size, position, line height, font weight,
  shadow or animation.
- **BR8: Only values the product sets are compared.** These are left out and
  are never findings:
  - a value the browser gives the element when the product sets none;
  - a value inherited from another element, which is compared once, where it is
    set;
  - no value at all: zero, transparent, none;
  - space the layout works out by itself, such as automatic margins or
    percentages;
  - content of another site embedded in the page;
  - the parts of the page the runbook step leaves out, such as a third-party
    component or an existing part of the page the item does not change. A part
    the declaration says changes cannot be left out; a step that does so is
    Stopped.

  Leaving out a part affects only the comparison of values: a marked text or
  control inside it is still required. The report lists every part left out by
  the runbook. One that matches nothing
  on the page is an observation.
- **BR9: How a value is judged.** Values are compared by what they mean, not
  how they are written: the same colour in two notations is equal, relative
  sizes are resolved at the viewport compared, and a font family is its first
  named family, ignoring case and quotes. The first row that matches decides:

  | # | The implementation's value | Judged as |
  | --- | --- | --- |
  | 1 | Equals the value of any token in the token file | Conforms |
  | 2 | Equals a value the mockup uses for the same property in that state | Observation: the mockup uses a value outside the tokens |
  | 3 | Anything else | Finding |

  The rows apply to every property of BR7, also when the token file has no tokens
  of that kind. Row 1 does not check that the token is the right one for that use, because
  the token file does not say what each token is for. The by-eye comparison
  covers that.

### Structural conformance

- **BR10: Structure means three things**: the declared state is reached, every
  marked text is present, and every marked control is present. Order, position
  and size are not checked.
- **BR11: The mockup page marks its key texts and primary controls.** The mark
  is one attribute on the element, defined in the framework contract. The
  marks that count are those visible in the mockup in the declared state at the
  viewport compared. An author marks only text the product fixes, never sample
  data.
  - A marked **text** is present when the same text is visible in the
    implementation, ignoring letter case and repeated spaces.
  - A marked **control** (button, link or form field) is present when a visible
    control of the same type has the same accessible name. A marked control with
    no accessible name in the mockup is a defect of the mockup: it is an
    observation, never a finding.
- **BR12: A state with no marks is said to have none.** The report carries the
  observation "No key texts or controls marked", so a result that checked only
  tokens and reachability is not read as more. It is not a finding, so existing
  mockups keep working. An exported-image screen can have no marks.

### Results and who uses them

- **BR13: The conformance result table decides each result**, and the
  consumption table decides what each stage does with it. A comparison that
  was not made is never Conforms.
- **BR14: Conforms does not approve anything by itself.** The by-eye
  comparison, the console errors and the accessibility check of #2213 still
  apply.
- **BR15: Repositories without the design block see no change** in any stage,
  on any surface, and need no new dependency.
- **BR16: Every surface states the same rules**: the design review surfaces for
  Claude Code, Cursor, Codex and DSH, and the smoke tester surfaces for Claude
  Code and Cursor.

### Conformance result table

Evaluated for each declaration and viewport, at the commits BR3 names. Rows are
evaluated in order; the first match decides. A row that names the whole run
applies to every declaration.

| # | Situation | Result | Action needed |
| --- | --- | --- | --- |
| 1 | Not opted in | The check does not run | None |
| 2 | Whole run: the design block is invalid or cannot be read, or, for an item with a spec or a plan, the declarations cannot be read or do not resolve (#2213 BR1, BR3) | Stopped | Fix the block, the declaration or the manifest |
| 3 | The item declares no affected screen, or has neither a spec nor a plan (Fast Track) | The check does not run | None |
| 4 | The mockup is a reproduction, the runbook step says the implementation is not a web application, or the configured browser provider works but the check does not support it | Not applicable | None; #2213 applies as today and the report says why the check did not run |
| 5 | Whole run: no browser provider is configured or available (#2213 D12) | Skipped | Configure or install the provider |
| 6 | The route does not resolve (BR4), the step does not say which of several applications it means (BR5), the instructions the state needs or its visible sign are missing (BR6), or the step leaves out a part the declaration says changes (BR8) | Stopped | Complete the runbook step or the manifest's route |
| 7 | The mockup state is not reached (#2213 BR6) | Stopped | Fix the mockup or make it available |
| 8 | The application is not running or not reachable, or the run lacks something the step names, such as a signed-in session or test data | Skipped | Supply what the reason names |
| 9 | The application answers that the route does not exist, including with a "not found" page of its own, unless that page is the declared screen | Stopped | Correct the route, or build the missing page |
| 10 | The page opens with any other application error, or the step is followed and its visible sign does not appear | Finding | Fix the implementation |
| 11 | The check cannot complete, for example a capture or a page reading fails | Stopped | Fix the named cause and run again |
| 12 | At least one token finding (BR9) or one marked text or control missing (BR11) | Finding | Fix the implementation, or the design through its own path |
| 13 | None of the above | Conforms | None |

A sign-in page shown in place of the screen is row 6 when the step names no
user, row 8 when it names one and the run has no session for it, and row 10
when the run has the session. A Stopped result under row 11 still lists any
finding already made.

### How each stage uses the results

The design review verdict comes from all the item's results together. Rows are
evaluated in order; the first match decides.

| # | Results of the item | Design review (#2213) |
| --- | --- | --- |
| 1 | Any Stopped, or any reason #2213 already has for Blocked | Blocked |
| 2 | Any Finding, or any reason #2213 already has for Needs Revision | Needs Revision |
| 3 | Any Skipped, or any reason #2213 already has for Skipped | Skipped, naming each declaration not compared |
| 4 | Anything else: every result is Conforms or Not applicable, and the by-eye comparison and today's checks find nothing | Approved |

A Not applicable result leaves every reason of #2213 unchanged. For any other
result, when a declared state is not reached in the implementation, the
conformance result gives the cause and takes the place of #2213's "cannot be brought to the
declared state": only result row 10 counts as that reason. A state not reached
because the run lacked a session or data is therefore Skipped, not Needs
Revision.

No verdict is added and the readiness hold does not change. In an opted-in
repository, for a mockup and application this check covers, the rules of #2213
change in these ways, and Protocol 04 and Protocol 91 are updated to match:

- A value outside the tokens, or a missing marked text or control, is Needs
  Revision and FAIL. Other small visual differences stay observations.
- A route the application does not have, or a runbook step that does not say
  how to reach the state, is Blocked and BLOCKED, instead of Needs Revision,
  FAIL or, when the application is not running, Skipped.
- Blocked and BLOCKED also cover those cases and a check that cannot complete,
  not only a design that could not be read or opened.
- A state the run could not reach for lack of a session or data is Skipped, and
  a smoke run with such a step is not PASSED: it stops at its prerequisites, as
  it does today when the application cannot be started.
- A review that compared only some of the declarations is never Approved.

| Result | Smoke step (#2213) | UX/design gate at code review (#2212) |
| --- | --- | --- |
| Conforms | Decided by eye, as today | Nothing to add |
| Finding | FAIL, with expected versus actual | A blocking finding; gate result Findings |
| Stopped | BLOCKED | A Blocked finding; gate result Blocked |
| Skipped | Result row 8: a prerequisite is missing, so the step stops there and records neither PASS nor FAIL. The run is not PASSED: it is reported as stopped at its prerequisites, naming what is missing, and is repeated once that is supplied; a FAIL or BLOCKED in another step still decides the verdict. Result row 5: a person who can open both pages decides by eye, and the step says the check was skipped and why | Nothing to add; never read as a pass |
| Not applicable | Decided by eye, as today | Nothing to add |

The UX/design gate only reads the result the design review recorded for the
commits BR3 names. The code reviewer does not run the application, and a
missing result, or one for other commits, is not a gate finding and does not
make the gate Blocked. A result whose design review verdict a human explicitly
accepted (#2213 BR12) is not a gate finding either; the session that received
the acceptance tells the reviewer. The plan review gate does not use these
results.

## UX Rules

These rules cover what a pull request reader, smoke tester and mockup author
see.

- The design review's "Declared states" table gains one column with the
  conformance result. Findings, observations and parts left out follow the
  table, grouped by declaration and viewport.
- The smoke report shows the conformance result in the details of each
  declared-state step.
- The runbook's declared-state step gains, with the instructions, the visible sign of
  the state, and three optional lines: the application, the parts left out with their reason,
  and "not a web application".
- A finding is one line a developer can act on without opening the mockup, for
  example: `sign-in invalid, mobile: button "Continue", background #3366ff
  matches no token`.
- Structure text is English; quoted interface text keeps the product's
  language.

## Statuses / Enum Values

| Code value | Display label | Description |
| --- | --- | --- |
| `conforms` | Conforms | The state was compared, and no value or marked content is wrong. |
| `finding` | Finding | The implementation shows an error, does not reach the state, uses a value found in neither the tokens nor the mockup, or lacks a marked text or control. |
| `skipped` | Skipped | The run lacked something needed to compare. Always carries its reason. |
| `stopped` | Stopped | The screen, state or route does not resolve, the runbook step is incomplete, the mockup is not reached, or the check could not complete. Always carries its reason and action. |
| `not_applicable` | Not applicable | The mockup is a reproduction, the implementation is not a web application, or the check does not support the browser provider. |

**Valid transitions**: There is no stored state. Each run evaluates the table
again at the commits BR3 names.

## Template-Fit Check and Consumer Sync Impact

**Template-Fit Check:** passes. The rules depend on no product stack, only on a
page in a browser, and do nothing without the design block. The plan stage runs
the check again and confirms the placement in D12.

| Surface | Effect on a consumer that is not opted in |
| --- | --- |
| Conformance check, with the synced workflow scripts | Present and never run; no dependency to install. |
| Protocols 02, 04 and 91, runbook template, framework contract, `REVIEW.md` | Conditional guidance only. |
| Design review and smoke tester surfaces | Conditional guidance only. |
| Scaffold example mockup | None; template sync never copies the scaffold. |

### Surfaces shared with open items

The implementation of this item edits text these open items also change.
Whichever merges second reconciles with the other.

| Open item | Shared surface | What to reconcile |
| --- | --- | --- |
| #2345 (design review verdict) | The design review surfaces for Claude Code and Cursor, and their mirror for Codex and DSH; the verdict step; Protocol 91's design review gate and its parity test | Both order the verdicts. #2345 lets a review be Approved with some changed pages not reviewed; for declared states, one not compared means never Approved. #2345's sign-in hook, when it exists, is what supplies the session of result row 8. #2345 also proposes to block only on what the pull request introduces; this item blocks on any value compared, unless the runbook leaves that part out. |
| #2330 (opt-in removed by the pull request) | `REVIEW.md`, UX/design gate: when the gate applies; the gate's parity test | Which commit the opt-in is read at. This item reads it as #2213 does and follows any change. |
| #2331 (non-standard branch prefix) | `REVIEW.md`, UX/design gate: the item's path and the code review table; the gate's parity test | The rule that reads the conformance result must stay valid for whichever path source is chosen. |
| #2332 (design changes in a product repository) | `REVIEW.md`, UX/design gate: reading the evidence; the gate's parity test | Which repository and commit the design tree is read from; BR3 and BR5 follow the outcome. |

## Dependencies and Related Items

- **Depends on**: #2206 (manifest), #2207 (chrome-off mode and viewports),
  #2209 (declarations) and #2213 (the stages that consume the results). All are
  merged.
- **Related**: #2212 (the gate that reads findings, merged) and #1442 (native
  comparison, closed and deferred). Results here are keyed by screen id and
  state id, as there, so the two can converge.
- **Depends on this item**: #2215 (pilot), per the epic.
- **Orthogonal** (per the spec-dispatch relationship check): #1669, #2330,
  #2331, #2332 and #2345. None has to land first.

## Acceptance Criteria

The examples use a fixture in this repository: the scaffold's example mockup
with marks, and a small web page that stands in for the implementation.

### Comparison

- [ ] AC1: For a declared `sign-in` / `invalid` with the viewports `desktop`
  and `mobile`, the check gives one result per viewport, each with a mockup
  capture and an implementation capture of the same size.
- [ ] AC2: When the fixture page follows the tokens and shows every marked text
  and control, the result is Conforms.
- [ ] AC3: Changing one value of each property of BR7 (text, background and
  border colour, font family, font size, padding, margin, gap and corner
  radius) to one found in neither the tokens nor the mockup gives Finding,
  naming the element, the property and the value for each.
- [ ] AC4: None of these gives a finding: an unstyled element with the
  browser's own values, a token colour written in another notation, an
  automatic margin, an embedded page of another site, and a part the runbook
  step leaves out. The part left out is listed in the report.
- [ ] AC5: A value outside the tokens that the mockup also uses for that
  property in that state gives an observation, not a finding.
- [ ] AC6: Removing a marked button, or changing a marked text, gives Finding
  naming it. Changing unmarked sample data, or moving a marked element, gives
  none. A mark not visible in the declared state or viewport is not required.
- [ ] AC7: A state with no marks reports "No key texts or controls marked" and
  can still be Conforms.

### Reaching the screen and state

- [ ] AC8: The runbook step's route is used before the manifest's. A manifest
  route with a variable part and no route in the step gives Stopped, and so
  does a state other than the initial one with no instructions, instructions
  with no visible sign, and a step that leaves out a part the declaration says changes.
- [ ] AC9: With the design tree in one repository and the application running
  from another, the check gives the same results as with both in one. With two
  applications, each declaration is compared at the base address of its own.
- [ ] AC10: An unknown screen id or state id, a mockup state that is not
  reached, and a route the application says does not exist each give Stopped
  with the action needed, and nothing is compared in their place.
- [ ] AC11: With no running application, no browser provider, or no session for
  a page behind a sign-in, the result is Skipped with that reason, never
  Conforms, and the design review is Skipped, not Needs Revision, when there is
  no other finding.
- [ ] AC12: Instructions that are followed without the visible sign appearing, and a page that
  opens with an application error, give Finding.
- [ ] AC13: A reproduction mockup, a step that says the implementation is not a
  web application, and a working browser provider the check does not support
  give Not applicable with the reason, and the stage works as #2213 says today.
- [ ] AC14: A check that cannot complete gives Stopped with the cause, never
  Conforms or Skipped.

### Stages

- [ ] AC15: The design review rules state the verdict order of this spec: any
  Stopped is Blocked, otherwise any Finding is Needs Revision, otherwise any
  Skipped is Skipped; one declaration not compared is enough to prevent
  Approved.
- [ ] AC16: The smoke rules state that Finding is FAIL and Stopped is BLOCKED,
  that a missing application, session or test data stops the step with neither
  PASS nor FAIL and keeps the run from being PASSED, and that otherwise Skipped and Not applicable leave the step to
  the by-eye result and are named in its details.
- [ ] AC17: The UX/design gate rules state that a Finding recorded for the
  commits of BR3 is a blocking finding and a Stopped is Blocked, and that a
  Skipped or missing result, one for other commits, or one a human explicitly
  accepted changes nothing. No gate, review verdict or
  smoke verdict is added.
- [ ] AC18: Protocol 02 and the runbook template tell the author to give the
  route when the manifest's does not open as written, how to reach each state
  that needs instructions and its visible sign, the application when there are several, the parts left out with their reason,
  and whether the implementation is not a web application.
- [ ] AC19: The framework contract defines the mark and says what to mark and
  what not to, and the scaffold's example mockup uses it and still passes the
  manifest verification.

### Safety and parity

- [ ] AC20: In a repository without the design block the check does not run, no
  stage changes on any surface and no dependency is needed; the template
  itself stays not opted in.
- [ ] AC21: Every surface of BR16 carries the rules, and an automated check
  fails when one drops them.
- [ ] AC22: No pixel comparison, layout assertion or second browser tool is
  added, and the workflow test suites that passed before still pass.

## Brief Coverage

### Brief Objective List

| # | Objective (from #2216) |
| --- | --- |
| O1 | Every declared screen and state a UI item touches is checked, at each declared viewport |
| O2 | Paired capture of mockup (controls off) and implementation at the same viewport, attached side by side to the evidence |
| O3 | Token conformance of colours, font families and sizes, spacing and radii; a value that matches no token is a finding |
| O4 | Structural conformance: state reachable, key copy and primary controls present, no exact layout |
| O5 | Results feed #2213 and #2212 rather than a new gate |
| O6 | Web and design intent only; reuse #1442's shape |
| O7 | Uses the configured browser provider |
| O8 | No running implementation: `skipped` with the reason, never a pass |
| O9 | An unresolvable screen, state or route is a hard stop |
| O10 | Repositories without the `design:` block see no change |
| O11 | Ships as part of the opt-in scaffold |
| O12 | A fixture mockup and fixture page test in this repository |
| O13 | Decide how a screen maps to a route when the manifest's is not enough |
| O14 | Depends on #2206, #2207 and #2213 |

### Coverage Matrix

| Objective | Covered by |
| --- | --- |
| O1 | AC1, BR1 |
| O2 | AC1, BR2, UX Rules |
| O3 | AC3, AC4, AC5, BR7, BR8, BR9 |
| O4 | AC6, AC7, AC12, BR10, BR11, BR12 |
| O5 | AC15, AC16, AC17, BR13, D3 |
| O6 | AC13, AC22, D1, D2, Dependencies and Related Items |
| O7 | AC11, AC22, D7 |
| O8 | AC11, D6, result rows 5 and 8 |
| O9 | AC8, AC10, D5, result rows 2, 6, 7 and 9 |
| O10 | AC20, BR15, D4 |
| O11 | AC19, AC20, D12 (see Deferral Notes) |
| O12 | AC1 to AC14, which run on the fixture |
| O13 | AC8, AC9, AC18, BR4, BR5, D8 |
| O14 | Dependencies and Related Items |

### Deferral Notes

- **O11, distribution**: only the marked example ships in the scaffold; the
  check ships with the synced scripts (D12). The opt-in intent is kept, since
  the check never runs without the design block. Human confirmation requested
  at spec review.
- **O3, values the mockup uses**: a value outside the tokens that the mockup
  also uses is an observation, not a finding (D10), because the implementation
  followed its design. Human confirmation requested at spec review.
- **O7, a browser provider the check does not support**: the by-eye verdict of
  #2213 stands and the report says the check did not run. Human confirmation
  requested at spec review.

## Out of Scope (MVP)

- Reproduction mockups, native applications and any pixel comparison (#1470,
  #1442).
- Checking that the right token is used for each purpose. Proposed follow-up,
  if the pilot (#2215) shows the need.
- Telling a value the pull request introduced from one that was already there.
  Existing values outside the tokens are findings too; the runbook can leave out
  a part of the page the item does not change.
- A project-wide list of parts to leave out. Proposed follow-up if runbooks
  repeat the same ones.
- Recording implementation routes or source folders in the design block
  (#1669).
- A sign-in hook for the design review (#2345).
- Design trees kept outside the item's artifact repository (#2209 D10).
- Fast Track items and post-merge QA, which have no declared set.
- Changes to the manifest contract, the viewer, the manifest verification or
  the reference check.
- Changes to any consumer repository, CI workflows, the repository's workflow
  configuration, reviewer configuration or checkpoint policy.
