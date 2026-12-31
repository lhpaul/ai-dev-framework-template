---
description: "Spec Ready stage. Conducts an alignment conversation, writes the feature spec, opens the draft PR, then returns to its dispatcher or, when run directly, continues with Protocol 91. Usage: /generate-new-feature [optional brief description of the feature]"
---

Follow the spec generation protocol exactly as defined in:

`docs/workflow/development-workflow/protocols/01-generate-spec-protocol.md`

Resolve repository mode, artifact owner, and artifact base branch before
writing: `single_repo` uses the current repository, while `workflow_hub` keeps
specs and spec PRs hub-owned on the hub artifact base branch, even when the
product implementation base is different.

Design references (opted-in repositories only): follow protocol 01's
`Design references (opted-in repositories)` subsection. First read only the
opt-in with `workflow_design_opt_in`; when it is not Opted in nothing else
applies, and Invalid configuration stops the stage. Then write the spec's
`## Design References` section, declaring each affected screen and state by
its manifest ids with a link in the form `#screen=<screen_id>&state=<state_id>`
(or `No screens affected.`), and only then run
`bash scripts/development-workflow/design-reference-check.sh spec <spec>`. Any
non-zero exit stops the stage before the PR is opened or updated; never
substitute a guessed screen, screenshot or design-tool name for a design that
does not resolve. Re-run the check on the committed head and before every
later push.

Do not skip the alignment conversation. Once ambiguity is resolved, open the draft PR, unless the protocol requires human input. If another session dispatched you, return to it: do not review your own spec or run the reviewer gate, and return the branch, the PR, the statement that the reviewer gate has not run, and the next step, Protocol 91 from the draft PR. If you run directly in the person's session, continue in that session with Protocol 91 from the draft PR.
