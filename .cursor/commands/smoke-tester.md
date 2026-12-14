---
description: Run a smoke test for a feature or PR. Usage: /smoke-tester [runbook path or PR number]
---

# Cursor Command: Smoke Tester

Invoke the `smoke-tester` agent to run the smoke test for the specified feature or PR.

Pass any scope hint provided by the user (runbook path or PR number) directly to the agent. When no hint is given, the agent reads the testing README to determine the correct runbook.

The agent follows the smoke test protocol exactly as defined in:

`docs/workflow/development-workflow/protocols/04-smoke-test-protocol.md`

**Declared screen states (opted-in repositories).** Read the design opt-in
first with `workflow_design_opt_in` on the item's artifact repository root. Not
opted in: nothing below applies. Invalid configuration: the run is BLOCKED,
naming every `DESIGN_PROBLEM` line. Opted in: follow protocol `04` §3b,
`Declared-state steps (opted-in repositories)`. In short: read the declared
set with `design-reference-check.sh` at the implementation head (a check that
does not answer No screens affected or All references resolve, or is not
current and clean, makes the run BLOCKED); a declaration without a runbook
step, or a step missing a declared viewport, is BLOCKED as runbook
incomplete, and you never write the missing step; open each declared state at
every declared viewport with
`#screen=<screen_id>&state=<state_id>&viewport=<viewport_id>&chrome=off`; it
is reached only when the host page reports `data-mockup-ready="1"`, no
`data-mockup-error`, and `data-mockup-screen`, state, viewport and chrome equal
the requested ones; open the implementation at the same size, compare by eye
against the declaration's "What changes" note and record PASS, FAIL or
BLOCKED per declaration and viewport. An unreachable design is BLOCKED, never
PASS, and is never compared against a substitute. Declared-state steps run as
visual comparisons whichever test approach the protocol selects.
