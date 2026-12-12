# Model Used Section

Every implementation PR records which runner and model wrote its commits, in a
`## Model Used` section of the PR description (#2111). Retrospectives read it
back to relate models to review rounds and fix cycles.

This document is the one definition of that section: its format, how each
runner knows its model, and when to add an entry. Protocols, agents, skills and
commands point here instead of restating it. The helper
`scripts/development-workflow/model-used-section.py` renders, adds and reads the
section; agents never hand-edit it.

Scope today: implementation PRs (Protocol 03 Paths 1–4, the hotfix backport and
product-repository PRs opened through the cross-repository flow), plus every
agent that pushes commits to an open implementation PR. Spec and plan PRs
(Protocols 01 and 02) adopt the same section in #2316.

## Format

```markdown
## Model Used

| Stage | Runner | Model | Effort | How known |
| --- | --- | --- | --- | --- |
| Implementation | Claude Code | `claude-opus-5-5` | not reported | Reported by runner |
| Review fix | Codex | Unknown (only a tier is configured) | not reported | Unknown |
```

- **Stage**: what the contributor did. This item uses `Implementation`,
  `Review fix`, `CI fix`, `Resume` and `Backport`. Any single-line stage name
  is accepted, so later stages need no format change.
- **Runner**: the tool that ran the agent, for example `Claude Code`, `Cursor`,
  `Codex` or `DSH`.
- **Model**: the exact model identifier in backticks, or
  `Unknown (<reason>)` when the model is not known.
- **Effort**: the reasoning effort when it was reported or explicitly set,
  otherwise `not reported`. A tier is not an effort.
- **How known**: `Reported by runner`, `Configured` or `Unknown` (below).

Cells cannot contain `|`, a line break, or a backtick other than the Model
cell's own pair. The section holds one heading and one table. A second
`## Model Used` heading makes the section unreadable.

**Placement**: when opening a PR, put the section after the main description,
before the self-review log and any footer. Text that workflow steps append
later stays below the table and does not affect the section.

## How known

Precedence: **Reported by runner**, then **Configured**, then **Unknown**.

| Value | Helper code | Meaning |
| --- | --- | --- |
| Reported by runner | `reported` | The running session states its exact model ID. |
| Configured | `configured` | An exact model ID is pinned by the invocation or the agent definition, and the session does not report one. |
| Unknown | `unknown` | Neither holds. The Model cell gives the reason. |

## Per-runner rules

| Runner | Reported by runner | Configured | Unknown |
| --- | --- | --- | --- |
| Claude Code | The session states its exact model ID. | An exact model ID in the agent file's `model:` or the `--model` option. | An alias or family name such as `opus`, `sonnet` or `haiku` (the template's agent files use these): name the alias in the reason. |
| Cursor | The session states its exact model ID. | The resolved agent file's `model:` value when it is an exact ID. | `auto` or `inherit`: name the setting in the reason. |
| Codex | The session states its exact model ID. | The model selected for the task or profile. | A skill's tier is not a model: name the tier in the reason. |
| DSH | The provider and model the parent dispatched and passed to the child in its handoff. | — | The parent did not pass the dispatched model, or the dispatch fell back to the inherited session: reason `parent did not pass the dispatched model`. |
| Any other runner | The runtime states the model. | The invocation pins an exact model. | Otherwise. |

A model ID that encodes an effort (for example `claude-opus-5-5-high`) is
recorded unchanged, and that effort goes in the Effort cell as explicitly set.

## Rules

- **Never guess.** When the model is not reported or exactly configured, record
  Unknown with a reason. An inline parent records its own model. A DSH child
  records the model its parent reports.
- **Effort.** Record the effort only when it was reported or explicitly set (an
  invocation option, the agent definition, a Codex profile or a DSH route).
  Otherwise write `not reported`. A tier is not an effort.
- **Informational only.** No gate, label, review or merge decision reads the
  section. Enforcement, if any, belongs to #2110.
- **No private data.** Record only the runner, the model identifier, the
  effort and the reason. Never record local configuration, file paths,
  credentials, API keys, account identifiers, quota details or prompt
  content.
- **Contributors are appended, never rewritten.** Each contributor adds its
  own entry. Agents do not edit or remove other entries, and do not correct
  their own entry in this item: the helper reports `unchanged` when the entry
  already exists. A human may edit a row by hand.
- **Contributor identity** is stage, runner and model: stage and runner compare
  case-insensitively, the model ID exactly, and every Unknown entry compares as
  the one model `Unknown`. How known and Effort are not compared.

## When to add an entry

- **Opening an implementation PR**: the PR body carries the section, rendered
  with `render` (Protocol 03, `## Model Used Section`).
- **Pushing commits to an open implementation PR** (review fix, CI fix, resumed
  run, any fixer): add your own entry right after the push, before the next
  reviewer-loop or CI-loop run, with `add --pr` (Protocol 91, Step 3, "Model
  Used entry after pushing to an open implementation PR").

A non-zero `add --pr` exit is recorded in the Work Item Runner summary with its
reason and never stops the run.

## Helper usage

Render a new section for a PR body:

<!-- workflow-shell-contract: bash-zsh -->
```bash
python3 -I -B scripts/development-workflow/model-used-section.py render \
  --stage Implementation --runner "Claude Code" \
  --how-known reported --model claude-opus-5-5
```

Add your entry to an open PR after pushing. This is the only supported way to
update a live PR body: it runs `pr-ownership-guard.sh`, writes the body, and
checks the PR's edit history so a concurrent edit is repaired or reported, not
silently lost:

<!-- workflow-shell-contract: bash-zsh -->
```bash
python3 -I -B scripts/development-workflow/model-used-section.py add \
  --pr 123 --expected-branch feature/123-example \
  --stage "Review fix" --runner Codex \
  --how-known unknown --reason "only a tier is configured"
```

For a product-repository PR opened through the cross-repository flow, every
`--pr` call also passes `--repo OWNER/NAME`; without it `gh` resolves the hub
repository.

Add an entry to a body file, for example while composing a PR body:

<!-- workflow-shell-contract: bash-zsh -->
```bash
python3 -I -B scripts/development-workflow/model-used-section.py add \
  --body-file pr-body.md --stage "CI fix" --runner Cursor \
  --how-known configured --model claude-opus-5-5 > pr-body.next.md
```

Read the section of a PR:

<!-- workflow-shell-contract: bash-zsh -->
```bash
python3 -I -B scripts/development-workflow/model-used-section.py read --pr 123
```

Each body edit re-runs the advisory closing-keyword check, and Step 8 waits for
it like any pending run. No gate changes.

### Results

`add` prints one `MODEL_USED_RESULT=` line on stderr, and a
`MODEL_USED_REASON=` line when there is a reason.

| Result | Reason | Exit | Meaning |
| --- | --- | --- | --- |
| `created`, `appended` | — | `0` | Entry written (for `--pr`, written and verified, possibly after one repair). |
| `unchanged` | — | `0` | An entry with the same identity already exists; nothing written. |
| `usage` | `bad_option` | `2` | Invalid options; nothing read or written. |
| `unreadable` | parser reason | `3` | The existing section cannot be parsed; nothing written. |
| `gh_failed` | `gh_error` or `guard_usage` | `4` | A `gh` call or the ownership guard failed. |
| `ownership_refused` | `not_owned` | `5` | The PR does not belong to the expected branch; nothing written. |
| `conflict` | `revision_not_found`, `history_truncated`, `history_unordered`, `history_stale`, `concurrent_writes`, `repair_unreadable` or `repair_overwritten` | `6` | A concurrent edit could not be verified or repaired. Every overwritten revision stays in the PR's edit history. |

Parser reasons: `duplicate_heading`, `unexpected_content`, `bad_header`,
`bad_row`, `empty_table`. A heading inside a fenced code block or an HTML
comment is not the section. `add` also refuses with `unclosed_fence` or
`unclosed_comment` when the body has no section and ends inside a fenced code
block or HTML comment that never closes: a section appended there would be
hidden and never read back. Close it by hand, then run `add` again.

`read` prints `{"result": "recorded"|"not_recorded"|"unreadable", "reason",
"entries"}` and exits `0`; a `gh` failure exits `4` and is never reported as
`not_recorded`.

### Concurrent edits

GitHub has no conditional body edit. `add --pr` writes, then reads the PR's
edit history (`userContentEdits`) to check both sides of its write: whether it
overwrote another edit, and whether a later edit dropped its entry. It repairs
once on top of the overwritten or overwriting revision and otherwise reports
`conflict`. Writers that do not run this check (a human editing from a stale
page, and Protocol 91 Step 8a's `## Pre-merge Setup` rewrite, which runs after
fixer pushes have finished) are accepted residual risk.

The check reads each revision's text from `UserContentEdit.diff`. GitHub's
schema describes that field as "a summary of the changes", but the API returns
the full body text of each revision. The #2111 plan records this (V16/V17), and
`scripts/development-workflow/tests/fixtures/model-used-section/live-edit-history.json`
holds an unmodified capture that the suite checks. If GitHub ever serves a
patch or a summary instead, the helper cannot find its own revision and
reports `conflict` with `revision_not_found`. It never reports success on an
unverified write. The full algorithm and
its evidence are in the #2111 implementation plan, D2.
