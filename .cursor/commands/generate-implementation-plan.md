---
description: "Plan Ready stage. Reads the approved spec (or work item brief for Refactor items) and codebase, resolves technical approach questions, writes the implementation plan, opens the draft PR, then returns to its dispatcher or, when run directly, continues with Protocol 91. Usage: /generate-implementation-plan [optional feature slug or dev folder path]"
---

Follow the implementation plan generation protocol exactly as defined in:

`docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md`

Resolve repository mode, artifact owner, and artifact base branch before
writing: `single_repo` uses the current repository, while `workflow_hub` keeps
plans and plan PRs hub-owned on the hub artifact base branch, even when the
product implementation base is different.

Design mapping (opted-in repositories only): follow protocol 02's
`Design mapping (opted-in repositories)` subsection. First read only the
opt-in with `workflow_design_opt_in`; when it is not Opted in nothing else
applies, and Invalid configuration stops the stage. Then copy the spec's
declarations into the plan's `## Design Mapping` section and map each one to
implementation paths and tasks; a screen the spec did not declare is an
Undeclared reference that stops the plan for a spec amendment (a refactor
plan declares its own). Only then run
`bash scripts/development-workflow/design-reference-check.sh plan <plan>`. Any
non-zero exit stops the stage before the PR is opened or updated; never
substitute a guessed screen, screenshot or design-tool name for a design that
does not resolve. Re-run the check on the committed head and before every
later push. In Step 4, write one declared-state step per declaration in the
smoke runbook, with one mockup address per declared viewport (protocol
02's `Declared-state steps (opted-in repositories)`); a missing step or
viewport leaves the plan not ready.

Always read the approved spec (or the work item brief for Refactor items) and relevant codebase sections before proposing an approach. Once ambiguity is resolved, open the draft PR, unless the protocol requires human input. If another session dispatched you, return to it: do not review your own plan or run the reviewer gate, and return the branch, the PR, the statement that the reviewer gate has not run, and the next step, Protocol 91 from the draft PR. If you run directly in the person's session, continue in that session with Protocol 91 from the draft PR.
