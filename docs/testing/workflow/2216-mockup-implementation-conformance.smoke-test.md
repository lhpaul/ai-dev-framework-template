# Smoke Test Runbook: Mockup framework — compare the implementation with the declared mockup states

**Feature**: The conformance check `mockup-conformance.sh` and its use in the design review, the smoke test and the UX/design gate (#2216)
**Spec**: [1_2216-mockup-implementation-conformance_specs.md](../../specs/developments/20261223132458_2216-mockup-implementation-conformance/1_2216-mockup-implementation-conformance_specs.md)
**Plan**: [2_2216-mockup-implementation-conformance_implementation-plan.md](../../specs/developments/20261223132458_2216-mockup-implementation-conformance/2_2216-mockup-implementation-conformance_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch, with Bash,
  `git`, `python3` 3.9 or later, Node and the repository's `node_modules`.
- [ ] `T` exported as that checkout's absolute path
  (`export T="$(git rev-parse --show-toplevel)"`).
- [ ] A scratch folder from `mktemp -d`. Every repository below is created
  there. Never opt this repository in, and never open a
  `.ai-dev-workflow.local.*` file.
- [ ] Playwright and Chromium installed in the scratch folder, as Step 2 of the
  design reviewer says.

This repository is not opted in to the framework and the item has no design
references, so the runbook has no fidelity step and no declared-state step of
its own.

---

## Test Data

| Item | Value |
| --- | --- |
| Design repository | `git init`; the scaffold's `design/` tree from `$T`; `docs/workflow/` and `scripts/development-workflow/` from `$T`; a `.ai-dev-workflow.yaml` with a `design` block (home Product repository, kind Design intent) and `browser_automation.provider: playwright_cli`; a spec, a plan and a runbook that declare `mockups/example-app`, `sign-in`, `invalid`; commit |
| Application | The fixture application of `scripts/development-workflow/tests/fixtures/mockup-conformance/`, served on `127.0.0.1` |
| Runbook step for the declaration | How to reach it: send the empty form. Visible sign: "Enter a valid email address." |
| Viewports | `desktop` 1440 × 900 and `mobile` 393 × 852, from the example's manifest |

"Run the check" means `prepare`, the reader on both open pages, and `report`,
as the framework contract says. Commit every change to the design repository
first: `prepare` refuses uncommitted ones.

---

## Smoke Test Steps

### Step 1: The contract, the runbook lines and the example

**Maps to**: AC18, AC19

1. Read `## Implementation conformance` in `mockup-framework.md`. Confirm it
   defines the mark, says what to mark and what not to, holds the result table
   and says that Blocked covers every Stopped result.
2. Read "Declared-state steps" in Protocol 02 and the runbook template. Confirm
   both ask for the route when the manifest's does not open as written, how to
   reach the state (always when it is not the initial one) and its visible
   sign, the application when there are several, the parts left out with their reason, and "not a web application".
3. Run `mockup-manifest-verify.sh manifest` on the scaffold's example.
4. Run the V14 search of the plan with `R=HEAD` and read its matches next to
   the plan's "Current sentences that change".

**Expected result**: Every item is confirmed, the example conforms, and no
sentence lets a covered state be reached other than by the runbook step or
records every state not reached as Differs.

### Step 2: A page that follows the design

**Maps to**: AC1, AC2, AC7

1. Run the check for the declaration.
2. Open the four captures.
3. Remove the marks from a copy of the mockup, commit and run again.

**Expected result**: Conforms for both viewports. Each viewport has a mockup and
an implementation capture of the same size, and the mockup capture shows no
viewer control or browser bar. Without marks the report says "No key texts or
controls marked" and the result is still Conforms.

### Step 3: Differences

**Maps to**: AC3, AC4, AC5, AC6

1. In copies of the application, change one value at a time to one found in
   neither the tokens nor the mockup: text, background and border colour, font
   family, font size, padding, margin, gap and corner radius. Run the check
   after each.
2. In one copy add an unstyled paragraph, the primary colour written as
   `hsl()` with enough decimals to give the same 8-bit colour
   (`hsl(223.01 68.38% 50.39%)` for `#2a5bd7`), a block centred with automatic
   margins, a frame of another site and a badly coloured block that the runbook
   step leaves out. Run the check.
3. Use for a border the grey `#c9ced6` that the example uses outside its
   tokens, and run the check on the state where the example shows it.
4. Remove the "Continue" button; then replace it with a link of that name; then
   restore it and change the "Sign in" heading; then restore that, move the button
   above the field and change an unmarked text.

**Expected result**: Each change of action 1 is a Finding that names the
element, the property and the value. Action 2 gives no finding and lists the
frame and the block as left out. Action 3 gives an observation. The first three
changes of action 4 are Findings, two for the button and one for the text; the
last gives none.

### Step 4: The comparison cannot be made

**Maps to**: AC8, AC10, AC11, AC12, AC13, AC14

| Cause | Expected result |
| --- | --- |
| The step gives a route and the manifest another | The step's route is used and the report shows both |
| The manifest's route is `/users/:id` and the step gives none | Stopped |
| `invalid` with no instructions; with instructions and no sign; leaving out the error message the declaration changes | Stopped, each with its action |
| An unknown screen id; an unknown state id | Stopped |
| The mockup's `viewer.js` missing | Stopped |
| A route the application answers with 404 | Stopped |
| The application stopped; a page behind a sign-in with a named user and no session; a page that opens without the test data the step names | Skipped, naming what is missing |
| The initial state, with no instructions, on a route that does not show it | Stopped |
| No browser provider | Skipped |
| A sign-in page when the step names no user; the same page when the run has the session | Stopped; Finding |
| The form does not show the error; the page answers 500 | Finding |
| A reproduction mockup; "not a web application"; provider `playwright_mcp` | Not applicable, with the reason |
| The implementation page closed before the reader runs | Stopped, with the cause |

**Expected result**: As the table says. Only the first row can be Conforms.

### Step 5: Two repositories and two applications

**Maps to**: AC9

1. Move the application to a repository of its own, start it and run the check
   from the design repository with its base address.
2. In the application's repository, commit a second copy in its own folder with a
   wrong button colour. Start both copies from that commit, add a second
   declaration for the second one (`sign-in`, `empty`), name the application in
   each step and give both base addresses.
3. Remove the application's name from one step.

**Expected result**: Action 1 gives the results of Step 2. In action 2 only the
declaration of the second application is a Finding. In action 3 that
declaration is Stopped.

### Step 6: The design review

**Maps to**: AC11, AC15, AC21

1. Follow the design review surface on the design repository, writing the
   comment to a file and not posting it. There is no pull request: skip the
   `gh` calls, and take the repository's default branch as the base and a
   second branch with the change as the head. For this step the application is
   committed in the design repository, so the change is in that branch. Use a
   conforming page, then a wrong colour, then two declarations, one with a
   wrong colour and one with an incomplete runbook step, then the application
   stopped, then a page that opens without the test data its step names.
2. Repeat the first case with the Codex skill.

**Expected result**: Approved, Needs Revision, Blocked, Skipped and Skipped, in
that order. In the last case the row says `Not compared` with its cause, not
Differs. The comment has the `Conformance` line with both commits and the
application, and the `Conformance` column. The Codex skill gives the same
verdict.

### Step 7: The smoke test

**Maps to**: AC16

1. Follow Protocol 04 on the design repository's runbook with a conforming
   page, a wrong colour, an incomplete step, the application stopped, and no
   browser provider.

**Expected result**: PASS, FAIL and BLOCKED for the first three. With the
application stopped the step has neither PASS nor FAIL and the run is reported
as stopped at its prerequisites. With no provider a person decides by eye and
the step says the check was skipped and why.

### Step 8: The UX/design gate

**Maps to**: AC17

1. Apply the gate of `REVIEW.md` to the implementation commit of Step 6 with
   each recorded comment.
2. Repeat with a comment that names another commit, with none, with the Skipped
   one, and with a Needs Revision that a human accepted.

**Expected result**: The Finding is blocking and the gate answers Findings; the
Stopped is Blocked. Every case of action 2 adds nothing to the gate.

### Step 9: A repository that is not opted in, and the limits

**Maps to**: AC20, AC22

1. Run `prepare` in this repository, with Node and the browser packages out of
   reach.
2. Confirm that `.ai-dev-workflow.yaml` has no `design` block.
3. Search the diff for a pixel comparison, a layout assertion and a second
   browser tool.
4. Read the test runs of the pull request.

**Expected result**: The check does not run and says so, without needing Node or
a browser. Nothing is found in action 3, and the workflow suites pass.

### Last Step: Validate & Shut Down

- Stop every server, and remove the scratch folder by its literal path.

---

## Assertions Checklist

- [ ] AC1, AC2, AC7: Step 2
- [ ] AC3, AC4, AC5, AC6: Step 3
- [ ] AC8, AC10, AC12, AC13, AC14: Step 4
- [ ] AC9: Step 5
- [ ] AC11: Steps 4 and 6
- [ ] AC15, AC21: Step 6 and the declared-states parity suite
- [ ] AC16: Step 7
- [ ] AC17: Step 8
- [ ] AC18, AC19: Step 1
- [ ] AC20, AC22: Step 9

---

## Seed Data Reference

None beyond the Test Data table.

---

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| Waiting for the mockup times out although it is ready | The wait asks for a visible `<body>`, which has no height | Wait for the attribute on an attached element |
| Stopped because the captures differ in size | The host window is smaller than the mockup's product window, or the two pages use another pixel ratio | Use the window size the case file gives, and the same pixel ratio |

---

## Known Limitations

- Generated content and placeholders are not read, and neither is a frame of
  another origin.
