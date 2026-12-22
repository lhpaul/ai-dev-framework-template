# Protocol: Smoke Test

**Agent role**: Smoke Tester
**Stage**: In Development (step after code review is approved)
**Output**: Pass/fail report per runbook step

---

## Project-specific details

This protocol is project-agnostic. **Project-specific instructions** — environment setup, execution approach (e.g. committed test suite vs ad-hoc script), known limitations, troubleshooting, and cleanup commands — live in the project's testing README.

- **In this repo**: See `docs/testing/README.md`.

---

## Prerequisites

Before running the smoke test, the following must be true. If the human asks you to set up the environment yourself, follow the project testing README for exact commands.

- Any required backing services (e.g. Docker, local database) are running
- The database is in the expected state (e.g. reset and seeded)
- The target application is running locally and responding to HTTP requests
- The smoke test runbook path is provided by the human (or found via the project testing README)

If a migration or seed step fails, **do not fix it** — report the failure to the human and stop.

---

## Inputs

The human (or the workflow) provides:

1. **Runbook path**: Path to the smoke test runbook.
2. **Application URL** (optional): Base URL of the app under test. See the project testing README for defaults.

Also resolve repository mode and artifact ownership before executing the
runbook. Report whether the runbook or implementation artifact is hub-owned or
product-repository-owned. Missing mode or explicit `single_repo` means the
current repository owns the smoke-test context. In `workflow_hub`, hub runbooks
stay hub-owned, while product implementation validation must identify the
selected product repository before executing product-owned checks.

---

## Steps

### 1. Read Context

Before writing any test code, read:

- The **smoke test runbook**
- The **project testing README** — for environment setup, execution approach, known limitations, and troubleshooting
- **Application source code** for the pages under test (e.g. component templates) to understand selectors, labels, routes, and UI library patterns
- **Design assets** when the runbook or work item references them — discover via
  the [discovery order](../design-assets.md#discovery-order-agents) in
  `design-assets.md`, reading a living design source in the repository at the
  branch under test, never from a stored copy. Absence of assets is not a
  failure; do not invent a baseline.
- **Declared screen states** in a repository opted in to the
  [HTML Mockup Framework](../mockup-framework.md): follow
  [§3b](#3b-declared-state-steps-opted-in-repositories), which reads the
  opt-in first. In a repository that is not opted in, §3b does not apply.

### 2. Choose and Execute the Test Approach

Before writing any code, check whether a committed automated spec already exists for the feature under test. The project testing README (`docs/testing/README.md`) has the decision tree for this project — follow it.

**Path A — Committed spec exists**:

Run the project's automated test suite for the affected feature. See the project testing README for the exact command. Do not write a duplicate ad-hoc script. Report the suite output as the test result.

**Path B — No spec exists yet** (ad-hoc fallback):

Write a browser automation script following the approach described in the project testing README. The script should:

1. Log into the application
2. Execute each runbook step sequentially
3. Record PASS/FAIL for each step
4. Use database queries for verification when UI elements are inaccessible (see project testing README for connection details and workarounds)

### 3. Record Results

For each runbook step, record:

- **Step number and description**
- **Result**: PASS or FAIL
- **Details**: What was observed (for failures, include expected vs. actual)

### 3a. Design fidelity steps (when present)

When the runbook includes expected-vs-actual fidelity steps against a design
snapshot or a living design source:

1. Execute them as a lightweight human/agent visual comparison (not pixel diff).
2. Record PASS or FAIL like any other step.
3. On FAIL, include expected-vs-actual detail naming the reference (the asset, or
   the living design source's repository path and its screen and state ids when
   given) and what differed in the UI under test.
4. Do **not** treat design-reviewer as the primary fidelity gate; optional design
   review remains separate from these AC-driven smoke steps.
5. If the runbook has no fidelity steps (no fidelity step was called for at plan
   time), skip this subsection — missing assets are not a smoke failure.
6. A state the spec declares in an opted-in repository is compared under
   [§3b](#3b-declared-state-steps-opted-in-repositories), not here.

### 3b. Declared-state steps (opted-in repositories)

This subsection applies only in a repository opted in to the
[HTML Mockup Framework](../mockup-framework.md). It is the single statement of
how a declared screen state is opened, when it counts as reached and how it is
compared. The design review
([Protocol 91, Declared states](91-orchestrate-work-protocol.md#declared-states-opted-in-repositories))
opens declared states by the same rules.

**1. Read the opt-in first.** On every run, before any other step of this
subsection, run `workflow_design_opt_in` (from
`scripts/development-workflow/workflow-lib.sh`) on the item's artifact
repository root, the repository that owns its spec and plan:

- `DESIGN_OPT_IN=not_opted_in` (Not opted in): nothing in this subsection
  applies. The steps above, the Output Format and the Pass Criteria apply as
  written.
- `DESIGN_OPT_IN=invalid` (Invalid configuration): the run is BLOCKED (table
  row 1), naming every `DESIGN_PROBLEM` line, before any page is opened.
- Exit 2 with no output: a caller or environment error. Fix the call and run
  again; never read it as Not opted in.
- `DESIGN_OPT_IN=opted_in` (Opted in): continue. The design root is the
  outcome's `DESIGN_ROOT`.

**2. Read the declared set.** An item with neither a spec nor a plan (Fast
Track) has no declared-state step and is smoke tested as today. For an item
with a spec or a plan:

1. **Commit.** Read at the implementation pull request's head when the
   artifact repository holds the pull request. Otherwise read at the current
   head of the artifact base branch, for example a hub's artifact base in
   `workflow_hub` mode.
2. **Checks.** Run `design-reference-check.sh spec <spec>` when the item has a
   spec, and `design-reference-check.sh plan <plan>` when it has a plan
   ([Reference check](../mockup-framework.md#reference-check)). Each check
   must answer No screens affected (`DESIGN_REFERENCES=no_screens`) or All
   references resolve (`DESIGN_REFERENCES=resolved`). Any other outcome, any
   exit 2, or a check that cannot run at that commit makes the run BLOCKED
   (table row 1), naming each problem from the check's `ACTION` lines.
3. **Currency.** A result counts only when its `CHECKED_HEAD` is the step-1
   commit and `CHECKED_CLEAN=true`. Otherwise the check could not run at that
   commit (table row 1): run the smoke test from a clean checkout of that
   commit. Never reuse a result recorded for another commit.
4. **Declared set.** The `DECLARATION_<n>` lines of the spec check, or of the
   plan check for a refactor plan (no spec). Each line is
   `<mockup> <screen_id> <state_id or whole screen>`. When the check answers
   No screens affected, the item has no declared-state step and is smoke
   tested as today.
5. **Viewports.** For each mockup, read `viewports` (id, width, height) and
   `frame` from `<DESIGN_ROOT><mockup>/mockup-manifest.js`.

**3. Runbook coverage (BR10).** Every declaration has exactly one runbook step
that names its mockup, screen id and state id (or whole screen) and gives one
mockup address for every declared viewport. A declaration with no step, or a
step that lacks a declared viewport, is BLOCKED as runbook incomplete (table
row 2). The tester never writes the missing step.

**4. Open the mockup state at every declared viewport.**

- **Address.** The mockup folder's `index.html`, repository-relative under the
  design root, followed by
  `#screen=<screen_id>&state=<state_id>&viewport=<viewport_id>&chrome=off`.
  Leave out `state` for a whole screen and `viewport` when the mockup
  declares none, and keep that key order. Open it under `file://` or over
  HTTP as [Opening a mockup](../mockup-framework.md#opening-a-mockup) says.
  Closing the drawers is not a substitute for `chrome=off`.
- **Every declared viewport.** Open the address once for every declared
  viewport. A mockup that declares none gets one opening at full window.
- **Reached.** Wait at most 15 seconds for the host page's
  `data-mockup-ready` or `data-mockup-error`
  ([Test hooks](../mockup-framework.md#test-hooks)); the page has its own
  10-second frame timeout. The state is reached only when all of these hold:
  - `data-mockup-ready="1"`, and no `data-mockup-error`;
  - `data-mockup-screen` is the screen id;
  - `data-mockup-state` is the state id. For a whole screen it is the
    screen's initial state, else its first state, else empty when the screen
    has no states;
  - `data-mockup-viewport` is the viewport id, or empty when none is declared;
  - `data-mockup-chrome="off"`.

  Anything else is unreachable. The viewer silently corrects a wrong state,
  an unknown screen or an undeclared viewport and still reports ready
  ([Address](../mockup-framework.md#address)), so `data-mockup-ready` alone
  proves nothing.

**5. Open the implementation at the same size.** Open the implementation at
the viewport's width and height. With no declared viewport, open it at the
size the mockup shows: the same full window, or for a `phone` frame the device
frame's size (393 × 852,
[Frames and viewports](../mockup-framework.md#frames-and-viewports)). Then
bring it to the declared state, using the plan's Design Mapping implementation
paths and the runbook step.

**6. Compare by eye.** The implementation either shows what the declaration's
"What changes" note says, or does not. Small differences that do not
contradict it are observations, not failures. The comparison is a visual
review: no pixel threshold, image diff or comparison script. Never compare
against a substitute: no similar screen, screenshot, design-tool frame or
framework default stands in for a design that could not be opened. An
unreachable design is BLOCKED, never PASS.

**Smoke step and verdict table.** Rows 1 and 2 apply to the run as a whole,
even when it has no declared-state step; rows 3 to 5 apply to each
declared-state step and viewport. Rows are evaluated in order; the first
match decides. An item that states no screen is affected, or a Fast Track
item, has no declared-state step and, unless row 1 matches for an invalid
configuration, is smoke tested as today.

| # | Situation | Step result |
| --- | --- | --- |
| 1 | Invalid configuration (BR1); or, for an item with a spec or a plan, the declarations cannot be read or do not resolve, the reference check reports any other result than No screens affected or All references resolve, or it cannot run (BR3) | BLOCKED, naming each problem |
| 2 | A declaration of the item has no runbook step, or its step lacks a declared viewport (BR10) | BLOCKED, runbook incomplete |
| 3 | The mockup state is not reached (BR6) | BLOCKED, naming the address and what was wrong |
| 4 | The implementation does not show what the declaration says changes, or cannot be brought to the declared state | FAIL, with expected versus actual |
| 5 | The implementation shows what the declaration says changes | PASS |

The run's verdict is FAILED when any step failed, otherwise BLOCKED when row
1 or 2 matched or any step is blocked, otherwise PASSED. Every step is still
run and reported ([Fail Handling](#fail-handling)). A BLOCKED run is not a
pass: like FAILED, it does not meet the Pass Criteria, and each blocked step
names the action needed; the run is repeated after the action. A step whose
application cannot be started is handled as today: the smoke test stops at
its prerequisites.

**Both test approaches.** Declared-state steps are carried out as visual
comparisons whichever approach §2 selects (Path A, committed suite, or Path
B, ad-hoc script), as design fidelity steps are (§3a). A committed automated
suite does not replace them.

**Report fields (opted-in repositories only).** The Output Format block below
is unchanged. In an opted-in repository the report also uses:

- the step result `BLOCKED`, beside PASS and FAIL;
- the summary line `- Blocked: [N]`;
- the verdict line `[ ] BLOCKED — see blocked steps above`;
- in a blocked or failed declared-state row, the declaration
  (`<mockup> <screen_id> <state_id or whole screen>`) and the viewport. A
  blocked row also names the address tried, what was wrong and the action
  needed: fix the declaration, fix the mockup or manifest through the path the
  framework defines, or make the mockup available to the run.

---

## Output Format

```
## Smoke Test Report: [feature-name]

### Environment
- Application: [URL]
- Runbook: [path]
- Date: [YYYY-MM-DD]

### Results

| # | Step | Result | Details |
|---|------|--------|---------|
| 1 | [step description] | PASS/FAIL | [observation] |
| 2 | [step description] | PASS/FAIL | [observation] |
| ... | ... | ... | ... |

### Summary
- Total steps: [N]
- Passed: [N]
- Failed: [N]

### Verdict
[ ] PASSED — all steps pass, ready for merge
[ ] FAILED — see failed steps above
```

---

## Pass Criteria

- **All** runbook steps must pass for the smoke test to be considered successful
- In an opted-in repository ([§3b](#3b-declared-state-steps-opted-in-repositories)),
  a BLOCKED run is not a pass

---

## Fail Handling

When a step fails:

1. Record the failure with details (expected vs. actual)
2. Take a screenshot if possible for context
3. Continue executing remaining steps (do not stop at first failure)
4. **Do NOT apply fixes** — that is the developer's responsibility
5. Report the full results to the human

---

## Cleanup

**Always run cleanup when the smoke test finishes or is interrupted**, regardless of pass/fail outcome. See the **project testing README** for the exact cleanup commands.
