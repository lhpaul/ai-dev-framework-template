# Structured Fleet reports from /run-item and /run-items — Implementation Plan

**Spec**: [1_1744-structured-fleet-reports_specs.md](./1_1744-structured-fleet-reports_specs.md)
**Smoke test runbook**: [1744-structured-fleet-reports.smoke-test.md](../../../testing/workflow/1744-structured-fleet-reports.smoke-test.md)

---

## Summary

**Approach**: One deterministic helper, `scripts/development-workflow/fleet-report.sh`
(a thin Bash wrapper) over `scripts/development-workflow/fleet-report.py`
(Python 3 standard library only), turns the report content the run has
already decided into one Fleet report. It owns every mechanical rule of the
spec: the row table, text and link rules, field limits, the size rule and
batch reduction, the kept full-report copy, the send through Fleet's
`fleet notify`, the one shorter retry and the outcome. Protocol 91 Step 6
(single item) and Protocol 90 Step 6 (batch) gain the canonical instructions
that tell the run when it is under Fleet, how to fill the helper's input from
the terminal condition it already names, and how to record the outcome. The
`/run-item` and `/run-items` entry surfaces gain one pointer sentence each.
Nothing changes for a run that is not under Fleet.

**Estimated complexity**: M

**Rationale**: The issue was sized S, but by this template's scale (S is under
one day) the work is M: a new helper carrying every mechanical rule of the
spec, a unit suite and an end-to-end suite with a stubbed `fleet` command, two
protocol subsections and one-sentence edits on the D10 entry surfaces. The logic is pure and
single-process; no existing behavior changes.

**Dependencies**: None open. The Fleet side (lhpaul/dev-fleet#71 and its
follow-ups) is merged; the contract this plan uses is pinned in V2.

---

## Plan decisions

### Interpretation notes carried from spec review

- **AC11 "exactly one report"** counts the shorter retry of Use Case 5 (a
  second send after Fleet refused the first as too long) as the same single
  report outcome, recorded as `shortened`. A refused first send is not a
  delivered report.
- **BR-1 at run start**: a session whose start convention names a project but
  whose machine has no `fleet` command when the run starts is not under
  Fleet. A command that disappears later is a failed send (`not_delivered`).
- **A7 line sessions**: when Fleet's start convention also asks the session
  to close itself (`fleet done` / `fleet blocked`), the run sends its Fleet
  report first and then follows Fleet's instructions unchanged. Open
  lhpaul/dev-fleet#265 (V21) asks exactly that order for decisions.

### D1 — Helper shape

`scripts/development-workflow/fleet-report.sh` resolves its own folder,
requires `python3`, and runs `python3 -I -B fleet-report.py "$@"`, the same
pattern as `design-reference-check.sh` (V9). All logic lives in
`fleet-report.py`, written as importable pure functions plus a `main()`, so
the unit suite can test the rules directly. Python is chosen because the
helper parses JSON input, counts UTF-16 code units the way Fleet does (D4),
and builds JSON output.

Two subcommands:

```text
fleet-report.sh check --input <report.json> [--form structured|prose] [--full-report <file>]
fleet-report.sh send  --input <report.json> --full-report <file> --form structured|prose [--project <fleet-project>] [--repo-root <dir>]
```

- `check` validates the input (D2, D3, D4) and builds the payload (D6) with
  the fixed placeholder location `~/.git/workflow-fleet-reports/check.md`
  (shorter than a real kept-file location, so `FLEET_REPORT_CHARS` can be
  below the size `send` computes; `send` applies D4 and D6 again with the real
  location), and runs the D8 step 2 secret check on every input value that
  step lists and, when `--full-report` is given, on that file's text; it writes no file and
  runs no command other than that step's sanitizer. It prints
  `FLEET_REPORT_CHECK=ok` or `FLEET_REPORT_CHECK=invalid`, one
  `FLEET_REPORT_PROBLEM=<text>` line per problem, `FLEET_REPORT_CHARS=<n>`
  and `FLEET_REPORT_REDUCED=none|reason_removed|lines_reduced`, then a line
  `---` and the payload. Exit 0 for `ok`, 1 for `invalid`, 2 for a usage
  error. `--form` defaults to `structured`.
- `send` performs the steps of D8 and prints `KEY=value` lines:
  `FLEET_REPORT_OUTCOME=<code>`, `FLEET_REPORT_LABEL=<display label>`,
  `FLEET_REPORT_KEPT=<display location>` (absent for `not_applicable` and when
  keeping failed), `FLEET_REPORT_REASON=<fixed reason>` (only for
  `not_delivered`), `FLEET_REPORT_LINKS_DROPPED=<n>`. It exits 0 for every
  delivery outcome, including `not_delivered`, and 2 only for a usage error
  (unknown flag, missing `--input`, `--full-report` or `--form`); a usage
  error writes nothing and runs no command. `--repo-root` defaults to the Git
  toplevel of the current directory and is used only to find the kept-copy
  folder (D7).

The helper never prints the payload in `send`, never reads environment
variables other than `PATH`, `HOME` and the test-only
`FLEET_REPORT_SEND_TIMEOUT` (D8), and never reads workflow configuration.
The `fleet` child process inherits the caller's environment unchanged (no
`env=` override): Fleet's CLI reads `FLEET_CONFIG` / `HOME` for its node
configuration and `TMUX` / `TMUX_PANE` to attach the report to its queue item
(V2, `config-path.ts` and `notify.ts` `reportQueueItem`).

### D2 — Input contract

**Binding enumeration** — the input keys below are the whole interface between
the protocols and the helper; the implementer must not rename or add keys.

The input is one JSON object. Unknown keys are a validation problem (they
catch typos). In every text value (`detail`, `blocker`, each option,
`recommendation`, `reason`, and each `items[].blocker`) line breaks are
collapsed to single spaces before any other rule applies, so each field is one
line; this is what bounds a single-item report (D6) and keeps one batch blocker
line per item (D3). A line break here is exactly `\r\n`, `\r` or `\n`
(Fleet's own line test splits on `\n` only, V2 `digest.ts`); U+0085, U+2028
and U+2029 are not line breaks for this rule and are left to the D4 rules, so
the helper must not use Python `str.splitlines()` or `\s` for the collapse
(E21's `\x85/tmp` case depends on it).

| Key | Scope | Type | Rule |
| --- | --- | --- | --- |
| `scope` | both | `"item"` or `"batch"` | required |
| `row` | item | a row key of D3 | required for `item` |
| `detail` | item | string | optional; appended to the state label after `: ` |
| `blocker` | item | string | required and not blank exactly when the D3 row needs the operator; absent or blank otherwise |
| `options` | item | list of strings | allowed only on D3 rows marked "Options allowed"; at most three; none blank; no two equal after trimming, checked both on the input and after D4 sanitizing and cutting (Fleet drops a trimmed duplicate) |
| `recommendation` | item | string | allowed only when `options` is present; must equal one option after trimming (D4 cut applies to both identically) |
| `reason` | both | string | required, not blank |
| `links` | both | list of URL strings or `{"url", "label"}` objects | optional; validated by D5 |
| `items` | batch | list of objects with `row`, `blocker`, `links` | required for `batch`, not empty; each entry follows the item rules for those three keys; `options`, `recommendation` and `detail` are not accepted in a batch (spec A6) |

A batch that stops before it has any per-item outcome is sent as
`scope: "item"` with its own stop's row (spec A6); the helper does not
distinguish it from a single-item report.

### D3 — Row table

This is the plan's single statement of the row semantics; Protocol 91 Step 6
copies it (D10) as the canonical workflow text.

| Row key | Terminal condition (Protocol 91 names) | State label | Needs the operator | Options allowed | Batch count label |
| --- | --- | --- | --- | --- | --- |
| `done` | Delegated merge completed, cleanup and tracker verified | `Done` | No | No | `done` |
| `review` | PR ready, waiting on human review or merge | `Ready for your review` | Yes | No | `to review` |
| `blocked` | Blocked by an unmet dependency | `Blocked` | Yes | No | `blocked` |
| `decision` | Product or architecture decision required | `Needs a decision` | Yes | Yes | `need a decision` |
| `escalated` | Review or CI loop escalated | `Escalated` | Yes | Yes | `escalated` |
| `not_started` | Target could not be resolved to one item | `Not started` | Yes | No | `not started` |
| `stopped` | Any other stop (guardrail, permission, risk, checkpoint), and any condition not in this table | `Stopped` | Yes | Yes | `stopped` |

- Item state: the label, then `: <detail>` when `detail` is not blank.
- Batch state: the count labels in table order, zero counts omitted, joined
  with `, `, each as `<count> <label>` (for example `3 done, 2 to review, 1
  blocked`). The batch report has a blocker when at least one item needs the
  operator.
- Batch blocker: one line per item that needs the operator, that item's
  `blocker`, ordered by table row and then by input order.
- The batch row selection rules (Protocol 90 outcome precedence, several pull
  requests per item, `out_of_scope` exclusion) are applied by the run before
  it writes the input; D10 states where.

### D4 — Text rules, field limits and counting

- **Counting**: every length the helper measures is in UTF-16 code units, the
  unit Fleet's own limit uses (JavaScript `.length`, V2). A cut never splits a
  surrogate pair.
- **Web addresses (BR-7)**: the helper mirrors Fleet's own check (V2: the
  pattern `https?://` or a whole-word `t.me`, case-insensitive, and any line
  whose first non-whitespace character is `/`). Fleet's check is JavaScript,
  whose `\b` and `trim()` differ from Python defaults, so the helper uses
  `re.ASCII | re.IGNORECASE` for the word boundary and strips all leading
  whitespace (not only spaces) before the `/` test, using the same character
  set as JavaScript `trim()`: the characters for which Python `str.isspace()`
  is true, except U+001C–U+001F and U+0085, plus U+FEFF. Before cutting, in every text
  field (state detail, blocker lines, options, recommendation, reason) and in
  the whole prose body:
  1. a GitHub pull request or issue URL of the D5 shape is replaced by
     `<repo>#<number>`;
  2. any other remaining match of `https?://\S*` or of a whitespace-delimited
     token containing a whole-word `t.me` is replaced by `(see full report)`;
  3. a line whose first non-whitespace character is `/` loses its leading
     whitespace and gets the prefix `- ` (so `  /merge` becomes `- /merge`);
     a `/` after any other character on the line is left untouched.
  After cutting, the Fleet check runs again on every outgoing field; a field
  that fails is cut back to before the first offending match and re-checked
  until it passes (a cut can create `t.me` from `t.mex`; E11).
- **Internal codes (BR-5, AC14)**: the state detail and every blocker line are
  checked for a snake_case token (`[A-Za-z0-9]+(_[A-Za-z0-9]+)+` not directly
  followed by `#<digits>`, so `my_repo#12` passes), a token ending in `.sh` or
  `.py`, and the operational label names `ready-for-human-review`,
  `needs-fixes`, `ready-for-regression`, `reviewer-failed`,
  `multi-issue-intentional` and the prefix `integration-branch:`. A match is a
  validation problem, not a rewrite: the run must reword.
- **Field limits (BR-9)**: state, each blocker line, each option and the
  recommendation at most 200; reason at most 400; link label at most 40. A
  field over its limit is cut so that the cut text plus ` (see full report)`
  fits the limit. The reason is built as `<reason text> Full report:
  <location>` and, when that exceeds 400, as `<cut reason text> (see full
  report) <location>`; the location is never cut. When the location alone
  leaves no room, the location is shown as `workflow-fleet-reports/<file
  name>` (the folder and unique file name, D7); the full path stays in the
  printed full report.

### D5 — Links

- A link is accepted only when its URL matches Fleet's own shape exactly
  (V2): `https://github.com/<owner>/<repo>/(pull|issues)/<n>`, owner 1–39 of
  `[A-Za-z0-9-]` that also passes Fleet's owner rule (starts with a letter or
  digit, no leading, trailing or doubled `-`; `links.ts` `OWNER`), repo 1–100
  of `[A-Za-z0-9._-]` and not `.` or `..`, `<n>` of 1–10 digits without a
  leading zero (Fleet's `[1-9][0-9]{0,9}`), nothing after the number. Any other entry is
  dropped and counted in `FLEET_REPORT_LINKS_DROPPED`; it is not a
  validation problem, matching Fleet's own behavior.
- Duplicates (case-insensitive URL) are dropped. At most five links are kept,
  in order.
- A label is cut per D4, then kept only when it is not blank and every
  character is a Unicode letter or number (category `L*` or `N*`) or one of
  space `_ - # ( ) ' , ! ?` (Fleet's label rule, V2). Otherwise the label is
  dropped and the link kept.
- Order: an item report keeps the input order (the run lists
  operator-actionable links first, D10). A batch report orders the links of
  items that need the operator (D3 blocker order), then the top-level
  `links`, then the links of the other items.
- Owner allowlisting is Fleet's concern; the helper counts the links block as
  if every kept link renders, which is the upper bound (D6).

### D6 — Rendering, size and reduction

- **Structured payload**: one compact JSON object with `status`,
  `blocked_on` (batch: the blocker lines joined with `\n`), `options`,
  `recommendation`, `why` (the reason) and `links`; absent fields are
  omitted. It is passed as one argument, so it starts with `{` as Fleet's
  recognition requires (V2).
- **Prose body**: the state on the first line; `Blocked on: <blocker>` on the
  second line for an item, or `Blocked on:` followed by one line per blocker
  line for a batch; then, for an item with options, `Options:` and one line
  `<i>. <option>` each and `Recommend: <recommendation>`; then a last line
  `Full report: <location>`. A prose report has no separate reason and no
  links (Fleet shows links only for a structured report, V2). It never
  starts with `{` because the first line is a state label.
- **Rendered size**: the structured count mirrors Fleet's renderer (V2):
  `Status: `, `Blocked on: `, `Options:` with `\n<i>. <option>` and
  ` (recommended)` on the matching option, `Recommend: ` only when no option
  matched, `Why: `, joined by `\n`; plus the links block `\n\nLinks:` and one
  line `\n<PR|Issue> <repo>#<n>[ · <label>]` per link, omitting a line that
  would take the block past 280. The prose count is the body. The hard limit
  is 3,900 over that total.
- **Batch reduction (BR-9)**: when a batch report exceeds the hard limit, a
  structured report first drops `why`; then, for both forms, the blocker
  keeps the first `k` lines for the largest `k` that fits and ends with one
  line `<m> more items need you; the full report lists them` (`1 more item
  needs you; the full report lists it` for one). `FLEET_REPORT_REDUCED`
  reports the step reached. A prose report keeps its `Full report:` line.
- **Single item**: within the D4 limits a single-item report cannot exceed the
  hard limit (E15 proves the maximal case). If the computed size is still
  above 3,900, nothing is sent (D8 step 5 records the outcome); this is a
  defensive branch only.
- **Shorter report (Use Case 5)**: structured: `status`, `blocked_on`,
  `recommendation` and `links` only; prose: the state and blocker lines only.
  It is built from the same reduced fields as the first report.

### D7 — Kept full-report copy

- **Location**: `<git common dir>/workflow-fleet-reports/` of `--repo-root`
  (`git rev-parse --path-format=absolute --git-common-dir`). This follows the
  repository's existing convention for durable local workflow state
  (`workflow-merge-budget` keeps its journal under the Git common directory,
  V10). It is outside version control (Git never tracks its own directory),
  survives the session and the removal of a worktree (a worktree's common
  directory is the main clone's), and needs no configuration (AC12).
- **File**: `<UTC yyyymmddTHHMMSSZ>-<fleet project>-<scope>-<6 hex>.md`
  (`<fleet project>` is `unknown` when `--project` fails the D8 step 3 slug
  check, and `<scope>` is `unknown` when the input cannot be read),
  created exclusively (`O_EXCL`) with mode `0600` in a folder with mode
  `0700`. The `<6 hex>` suffix comes from `secrets.token_hex(3)`; a name
  collision is retried with a new suffix.
- **Content**: the `--full-report` file's text unchanged, then one blank line
  and the outcome line `Fleet report: <display label>` (for `not_delivered`,
  `Fleet report: Fleet report not delivered (<fixed reason>)`). Nothing else
  is added (BR-11).
- **Display location**: the absolute path with the `HOME` prefix replaced by
  `~`. It never starts a line (D4) and is checked against the D4 web-address
  rule; a path that fails it is shown in the `workflow-fleet-reports/<file
  name>` form.
- **No cleanup**: files accumulate as small text files; deleting the folder is
  always safe. Retention is out of scope.

### D8 — Send, classification and outcome

`send` runs these steps in order; a step that ends the helper goes straight
to step 8 (when a copy was kept) and prints the outcome:

1. No `--project` → `not_applicable`: nothing kept, nothing sent, no
   `FLEET_REPORT_KEPT` line; the helper exits here.
2. Secret check (BR-11, AC15), then keep the full report (D7). Before
   anything is written, the `--full-report` text and every D2 string value
   (every text field, and each link URL and link label, both at the top
   level and in every `items[]` entry; the raw `--input` text when it
   cannot be parsed) are each passed, on
   stdin, through the repository's existing structural
   sanitizer `workflow-config-resolver.py redact-text` (run as a child
   process from the helper's own directory with no shell; it never reads
   configuration, V23). It replaces credential-shaped content (private-key
   blocks, secret-named `key=value` or `key: value` assignments,
   `Authorization`/`Bearer`/`Basic` values, credentials in a URL, and
   GitHub, OpenAI and Slack token shapes) with `[REDACTED]`. If any output
   differs from its input, or the sanitizer is missing, fails or times out
   (10 seconds) → `not_delivered`, reason "the report looked like it held a
   secret, so it was neither kept nor sent"; nothing kept, no
   `FLEET_REPORT_KEPT` line, nothing sent, and the helper exits here. BR-11
   wins over BR-10 here: a report that may hold a secret is never copied to
   disk. The helper does not redact and continue, since a changed copy
   would no longer be the run's full report. The sanitizer also matches some
   ordinary wording (V23): `basic` or `bearer` followed by any word, a word
   starting `sk-`, and a secret-named word followed by a colon (`api_key:
   handling`); the helper treats such a match the same way (fail-safe), and
   D10 has the run reword it before sending. `check` runs the same check and
   reports the problem `possible secret` with the field name (`full report`
   for the `--full-report` text), never the matched text. Keep failure (unreadable `--full-report`, no Git
   common directory, write error) → `not_delivered`, reason "the full report
   could not be kept on this machine"; nothing sent and the helper exits
   here.
3. Validate `--project` (`^[a-z][a-z0-9-]{0,63}$`, Fleet's project slug:
   lowercase kebab-case, 1–64 characters, `slugSchema` in
   `node/config/schema.ts`, V2) and the input (D2–D4). A problem →
   `not_delivered`, reason "the report input or project name was not valid";
   nothing sent.
4. Resolve `fleet` with `shutil.which`. Missing → `not_delivered`, reason
   "the Fleet command is not available".
5. Build the first report in `--form` (D6). A single-item report still above
   3,900 (the D6 defensive branch) → `not_delivered`, reason "the report could
   not be made short enough"; nothing sent. Otherwise run
   `[fleet, "notify", <project>, <payload>]` with no shell, stdin closed, a
   timeout of `FLEET_REPORT_SEND_TIMEOUT` seconds (default 60, above Fleet's
   own 30-second notify timeout, V2).
6. Classify the result (stable parts relied on, per the Rule 1 record):

   | Result of `fleet notify` | Class |
   | --- | --- |
   | exit 0 and stdout contains `Sent to the` | delivered |
   | non-zero exit and stdout or stderr contains `too long` (case-insensitive) | refused as too long |
   | timeout | failed: "Fleet did not answer in time" |
   | exit 0 with any other output (for example `Not sent (...)`) | failed: "Fleet did not send it" |
   | any other non-zero exit | failed: "the Fleet command failed" |

7. Delivered → `structured` or `prose` (by `--form`). Refused as too long →
   build the shorter report (D6) and send it once; delivered → `shortened`;
   otherwise → `not_delivered`, reason "Fleet refused both the report and
   its shorter retry" (this exact literal; tests assert it). Failed → `not_delivered` with the class reason; no retry.
8. Append the outcome line to the kept copy (D7) and print the outcome.

The decision order is the spec's (Statuses / Enum Values); the display labels
are the spec's table. Fleet's own error text is never copied into the
outcome, the kept copy or stdout (BR-11, AC15). Local configuration values
have no fixed shape the helper could match, and the helper never reads
local configuration, so for them AC15 rests on the run-side rule in D10;
the step 2 check is the machine-enforced backstop for credential shapes. A failure to append the
outcome line is reported on stderr and does not change the outcome.

### D9 — Fleet context: how a run knows it is under Fleet

At run start, before Step 1, the top-level run (not one with
`BATCH_CONTEXT=true` and not a dispatched subagent) checks three things:

1. Its start instructions contain Fleet's start convention, which says the
   session is running under Fleet and names its project (current wording,
   V2: `You are running under Fleet, in the "<project>" project on this
   machine.`).
2. `command -v fleet` succeeds.
3. Whether that convention describes the JSON report (current wording names
   `Agent Report v1`): structured form available; otherwise prose.

When 1 and 2 hold, the run prints one line early in its output, `Fleet
context: project <project>, form <structured|prose>`, so the values stay in
the transcript, and uses them at its terminal condition. Otherwise it records
nothing and behaves as today (AC8, AC12, AC13). The run never infers Fleet
from an environment variable, repository configuration or the command alone,
and never passes another project. A dispatched runner (BATCH_CONTEXT=true)
never sends a Fleet report (BR-13).

**Send owner.** The context that performed this start check is the one that
sends, exactly once. When `/run-item` hands the item off internally (Cursor's
`/run-item` → `item-orchestrator` handoff, `.cursor/commands/run-item.md`
lines 17-25, V12), the receiving subagent does not get Fleet's start
convention and sends nothing; the `/run-item` context sends the report at the
terminal condition from the Work Item Runner Summary the handoff returns,
using that summary as the full report. When Cursor cannot hand off and
`/run-item` continues in its own context, that context sends as usual.

### D10 — Workflow text and surface edits

- **Protocol 91**: a new subsection `### Fleet report (sessions started by
  Fleet)` at the end of Step 6, holding D9, the D3 row table (state label,
  needs operator, options), the steps (write the full report to a private
  scratch file, write the D2 input, run `check` with `--full-report`; on
  `invalid`, correct the
  input (and, for a `full report` problem, the full report) once and run
  `check` again; then run `send` exactly once whatever the last `check` said,
  since `send` records an invalid input as `not_delivered` (keeping the copy,
  except after a `possible secret` match, D8 step 2); finally add `- Fleet report:
  <FLEET_REPORT_LABEL>[ (<FLEET_REPORT_REASON>)][; full report kept at
  <FLEET_REPORT_KEPT>]` to the printed summary), BR-12 (the helper's result,
  exit status included, never changes the terminal condition, a gate, a
  tracker update or a merge decision), D9's send-owner rule, and A7. The
  Work Item Runner Summary
  template gains the optional `Fleet report` line, marked "only when under
  Fleet". Step 1's batch-context paragraph gains one sentence pointing to D9's
  start check. The subsection also states the run-side fill rules the
  helper cannot check: the state and blocker come from the terminal
  condition the run named, through the D3 row, never re-derived from its
  prose (BR-3); every field is short plain operator wording, aiming at a
  first screen of about 600 characters, a target that never removes a field
  (BR-5, BR-9); the full report and every field are built only from the
  Work Item Runner Summary, never from environment files, credentials or
  values read from `.ai-dev-workflow.local.*` (BR-11, AC15), and a
  `possible secret` result from `check` is corrected by removing credential
  content, never by rewording around it, while a match on ordinary wording
  (V23, for example `basic tests`) is reworded, in the printed summary as
  well when the field is `full report`; options appear only when the stop offers a real choice the
  run would act on, never invented, with the recommendation repeating one
  option (BR-6, Use Case 2); `links` holds this run's pull requests and
  issue, plus any pull request or issue the text names, operator-actionable
  ones first (BR-8); and this report is the run's one report at its terminal
  condition, so the run sends no separate terminal `fleet notify` of its own
  (reports Fleet's start convention asks for before the terminal condition
  are unchanged, BR-2).
- **Protocol 90**: a new subsection `### Fleet report for the batch` at the end
  of Step 6: the top-level batch run uses Protocol 91's subsection for
  detection, helper calls and recording; it sends one report per batch with
  `scope: "batch"` at its consolidated summary; its dispatched runners send
  none (they carry BATCH_CONTEXT=true); each item's row is chosen by the spec
  precedence (`merged` → `done`, `ready_human_merge` → `review`,
  `merge_blocked` and `policy_inconsistent` → `stopped`, otherwise the
  runner's named terminal condition; several pull requests → the first row in
  table order that needs the operator, else `done`; `out_of_scope` pull
  requests are not items); a batch stopping before per-item outcomes sends
  `scope: "item"` with its own stop's row.
- **Entry surfaces** (V12): one sentence each, after the existing terminal or
  summary guidance: "When Fleet started this session, the run also sends one
  Fleet report at its terminal condition; see Protocol 91 Step 6, Fleet
  report." (`/run-item` surfaces) or "… see Protocol 90 Step 6, Fleet report
  for the batch." (`/run-items` surfaces). `.cursor/commands/run-item.md`
  adds to its handoff paragraph: "When Fleet started this session, this
  context sends the Fleet report after the handoff returns; the
  `item-orchestrator` subagent sends none." The surfaces:
  - `.claude/commands/run-item.md`, `.cursor/commands/run-item.md`,
    `.agents/skills/run-item/SKILL.md`;
  - `.claude/commands/run-items.md`, `.cursor/commands/run-items.md`,
    `.agents/skills/run-items/SKILL.md`;
  - `.agents/skills/workflow-item-orchestrator/SKILL.md` and
    `.codex/skills/workflow-item-orchestrator/SKILL.md` (kept byte-identical,
    V13), because Codex can also run Protocol 91 directly through this skill
    (the AGENTS.md "Advance One Item" row lists it beside the `/run-item`
    alias), in the session Fleet started; the `/run-item` alias skill itself
    does not delegate to it (`.agents/skills/run-item/SKILL.md` step 4).
- **No edit** (they already defer to the protocols and never run in the
  session Fleet started, or are out of scope): the `/run-item-work` aliases
  (`.claude/commands/run-item-work.md`, `.cursor/commands/run-item-work.md`,
  `.agents/skills/run-item-work/SKILL.md`, each "identical behavior" and
  pointing to `/run-item`, V12); the Claude Code and Cursor
  `item-orchestrator` agents (dispatched subagents or `/run-item` handoff
  receivers, which do not receive Fleet's start convention; the context that
  dispatched or handed off sends, per D9's send-owner rule); the
  `orchestrator` agents and the
  `workflow-orchestrator` skills (the `/run-work` scan surfaces, out of scope
  per the spec; a batch they execute follows Protocol 90 Step 6).

---

## Verification Log

All repository commands ran in the plan worktree at revision `fc5e9bd5` (V1)
on 2026-12-11. Fleet sources were read at lhpaul/dev-fleet `develop`
`f7a1f674156a25c596df7c3e399605e6588cc0e4` (V2).

| ID | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Repo revision and base | `git rev-parse --short HEAD`; `git rev-parse --abbrev-ref HEAD` | `fc5e9bd5` (the spec merge, PR #2309) on `implementation-plan/1744-structured-fleet-reports` |
| V2 | Fleet contract at a pinned commit | `gh api repos/lhpaul/dev-fleet/commits/develop --jq .sha`; then `gh api "repos/lhpaul/dev-fleet/contents/<path>?ref=f7a1f674156a25c596df7c3e399605e6588cc0e4" --jq .content \| base64 -d` for `packages/fleet/src/server/telegram/agent-report/{schema,render-agent-report,links}.ts`, `packages/fleet/src/server/triage/{digest,report-decision}.ts`, `packages/fleet/src/server/telegram/handler.ts`, `packages/fleet/src/node/tmux/start-prompt.ts`, `packages/fleet/src/cli/commands/notify.ts`, `packages/fleet/src/cli/main.ts`, `packages/fleet/src/node/api/node-api-client.ts`, `packages/fleet/src/node/config/schema.ts`, `packages/fleet/src/shared/config-path.ts` | fields `status`, `blocked_on`, `options`, `recommendation`, `why`, `links` (schema.ts); recognized only with a non-blank `status` or `blocked_on`; body prefixes `Status: `, `Blocked on: `, `Options:`, `<i>. `, ` (recommended)`, `Recommend: `, `Why: ` (render-agent-report.ts); `AGENT_REPORT_MAX_BODY = 3900` counted as `rendered.body.length + linksChars` and refused, never cut (handler.ts 1893-1917); links: at most 5, block at most 280, label at most 40, label pattern `^[\p{L}\p{N} _\-#()',!?]+$`, URL pattern `^https://github\.com/([A-Za-z0-9-]{1,39})/([A-Za-z0-9._-]{1,100})/(pull\|issues)/([1-9][0-9]{0,9})$`, block line `\n<PR\|Issue> <repo>#<n>[ · <label>]` (links.ts); web-address check `/https?:\/\/\|\bt\.me\b/i` plus any line whose trim starts with `/` (digest.ts 79-84); start sentence `You are running under Fleet, in the "<project>" project on this machine.` and the phrase `Agent Report v1` (start-prompt.ts); CLI prints `Sent to the "<project>" chat.` or `Not sent (...)` with exit 0, and `Error: <message> (<code>)` with exit 1 (notify.ts, main.ts 130-138); notify client timeout `NODE_API_NOTIFY_TIMEOUT_MS = 30_000`; project slug `^[a-z][a-z0-9-]*$`, 1–64 characters (`slugSchema`, schema.ts 31-35); owner rule `OWNER` (links.ts); CLI reads `FLEET_CONFIG` (config-path.ts 15) and `TMUX` / `TMUX_PANE` (`reportQueueItem`, notify.ts) |
| V3 | Template flag, repository mode, design opt-in | `grep -n "is_template" .ai-dev-workflow.yaml`; `bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_repository_mode "$PWD"'`; `bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_design_opt_in "$PWD"'` | line 299 `is_template: true`; `WORKFLOW_MODE=single_repo`; `DESIGN_OPT_IN=not_opted_in` |
| V4 | Protocol 91 anchors | `grep -n "^## Step 6: Notify Humans\|^### Batch context indicator\|terminal conditions" docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` | Step 6 at 1801 with the summary template 1805-1823; batch context indicator 479; the six terminal conditions 446-455 match the D3 rows other than `stopped` |
| V5 | Protocol 90 anchors | `grep -n "^## Step 6: Notify Humans\|ready_human_merge\|policy_inconsistent" docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md` | Step 6 at 2208; per-PR outcomes `merged`, `merge_blocked`, `policy_inconsistent`, `ready_human_merge`, `out_of_scope` defined 1758-1767 |
| V6 | No existing Fleet support | `git grep -n -i "fleet" fc5e9bd5 -- scripts .claude .cursor .agents .codex .github docs/workflow AGENTS.md REVIEW.md .ai-dev-workflow.yaml` | no match |
| V7 | `fleet` on this machine | `command -v fleet` | `/opt/homebrew/bin/fleet`; never invoked by this plan (a real `fleet notify` messages the operator); tests use a stub (Testing Strategy) |
| V8 | Expected implementation risk | `run-epic-risk-classifier.sh --paths-only --input <scratch JSON {"pr_number": 1, "changed_files": [every path in Layer-by-Layer Changes]}> --json` | `risk: medium`; medium paths are only `fleet-report.sh` (workflow script) and `fleet-report.py` (uncategorized); every other path is `low`; no floor path |
| V9 | Wrapper pattern precedent | `sed -n 1,30p scripts/development-workflow/design-reference-check.sh`; `grep -n "python3 -I -B" scripts/development-workflow/design-reference-check.sh` | Bash 3.2 wrapper resolving its folder, requiring `python3`, running `python3 -I -B <name>.py` |
| V10 | Durable local state precedent | `git grep -n "git-common-dir" fc5e9bd5 -- scripts/development-workflow/workflow-merge-budget.py`; `sed -n 1313p scripts/development-workflow/README.md`; `git grep -n -i "XDG_STATE_HOME\|\.local/state" fc5e9bd5 -- scripts docs/workflow` | `workflow-merge-budget.py` 161 resolves the common dir; README 1313 "The journal remains under `<owner-git-common-dir>/workflow-merge-budget/<session-id>/state.json`"; no XDG state usage anywhere |
| V11 | Suite discovery | `sed -n 11,30p scripts/development-workflow/select-test-suites.sh`; `sed -n 1,25p scripts/development-workflow/tests/test-design-reference-check.sh` | a suite `test-<name>.sh` without `# covers:` covers `<name>.sh` and `<name>.py`; only `test-*.sh` files are suites, so a `.py` suite is run by its `.sh` driver, as `test-design-reference-check.sh` does |
| V12 | Entry and mirror surfaces | `ls .claude/commands .cursor/commands \| grep run-item`; `ls .agents/skills \| grep -E "run-item\|orchestrator"`; `ls .codex/skills \| grep orchestrator`; `ls .claude/agents .cursor/agents \| grep orchestrator`; `grep -n -i "identical\|run-item\.md\|run-item/SKILL" .claude/commands/run-item-work.md .cursor/commands/run-item-work.md .agents/skills/run-item-work/SKILL.md` | commands `run-item.md`, `run-item-work.md`, `run-items.md` in both `.claude/commands` and `.cursor/commands`; skills `run-item`, `run-item-work`, `run-items`, `workflow-item-orchestrator`, `workflow-orchestrator` in `.agents/skills`; `workflow-item-orchestrator`, `workflow-orchestrator` in `.codex/skills`; agents `item-orchestrator.md`, `orchestrator.md` in both agent folders; all three `run-item-work` surfaces state identical behavior and point to `/run-item` |
| V13 | Codex skill copies | `diff .agents/skills/workflow-item-orchestrator/SKILL.md .codex/skills/workflow-item-orchestrator/SKILL.md`; same for `workflow-orchestrator` | both pairs identical |
| V14 | Tests that read the edited entry surfaces (protocol readers: V22) | `grep -ln "commands/run-item\.md\|commands/run-items\.md\|skills/run-item/SKILL\|skills/run-items/SKILL\|workflow-item-orchestrator/SKILL" scripts/development-workflow/tests/* scripts/lint/*` | `test-cross-cutting-plan-assumption-contract.sh`, `test-cursor-dispatch-profile-pointers.sh`, `test-cursor-model-pin-guidance.sh`, `test-hub-worker-preflight.sh`, `test-may-merge-terminal-contract.sh`, `test-pr-review-loop-cycles-labels.sh`, `test-workflow-agent-product-repo-guidance.sh`, `test-worktree-recipe.sh` |
| V15 | Sync coverage for new files | `sed -n 73,76p sync-manifest.yaml`; `sed -n 109,112p sync-manifest.yaml`; `grep -n "changelog.d" sync-manifest.yaml` | `docs/workflow/` and `scripts/development-workflow/` are listed with glob `**/*`; `changelog.d/` is listed (309); item runbooks under `docs/testing/workflow/` are not listed by convention |
| V16 | Operational labels named in AGENTS.md | `grep -n "ready-for-human-review\|multi-issue-intentional\|integration-branch:<slug>" AGENTS.md` | the D4 label list is taken from AGENTS.md "Tracker Classification" and "Closing Keywords" paragraphs |
| V17 | Executable shell snippets in protocols | `grep -n "workflow-shell-contract" docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md \| head -3` | protocols annotate executable snippets with `<!-- workflow-shell-contract: bash-zsh -->`; the new subsection follows it (D10) |
| V18 | Changelog fragment form | `cat changelog.d/1449.added.expected-merge-risk-confirmation.md` | `- **Bold Title** (#N): description`, file `<issue>.<kind>.<slug>.md` |
| V19 | Design assets | `gh issue view 1744 --json body --jq .body \| grep -i "design assets"`; `ls docs/specs/developments/20261211094045_1744-structured-fleet-reports/` | no heading; no `assets/` folder; the runbook has no fidelity step |
| V20 | Open pull requests in this repository | `gh pr list --state open --json number,headRefName,baseRefName`; `gh pr view 2306 --json files` at 2026-12-11T13:34Z | one open PR, #2306 (`implementation-plan/2213-smoke-design-review-declared-states`), touching only its own plan and runbook |
| V22 | Suites selected for the planned changed paths | `select-test-suites.sh --changed-files <scratch file listing every path in Layer-by-Layer Changes>` at `fc5e9bd5` | every V14 suite plus the suites whose `# covers:` declarations match the other planned paths: Protocols 90/91, `changelog.d/` and new `tests/test-*` files (among them `test-protocol-91-readiness-checklist.sh`, `test-step7a-surface-consistency.sh`, `test-run-bounded-prelude.sh`, `test-changelog-fragments.sh`, `test-check-sync-manifest-coverage.sh`); `test-fleet-report.sh` is not yet selected because it does not exist. Implementation Order step 8 re-derives and runs the full selection on the final diff |
| V23 | Existing sanitizer behavior | `printf '%s' <sample> \| python3 scripts/development-workflow/workflow-config-resolver.py redact-text` on each sample below | Changes `password: x`, `token=abc123`, `Authorization: Bearer ...`, URL `user:pass@`, `ghp_...`, `sk-proj-...`, `xoxb-...`; leaves `risk-low and ask-first`, `- Tokens used: 1234`, `- Secrets: none needed`, `missing_required_secret_or_permission`, `RUN_ITEM_POLICY_CONFIRMED=1`, a GitHub pull URL and other summary lines unchanged; also changes ordinary wording: `Added basic tests`, `the basic flow works`, `bearer of news`, `scripts like sk-learn`, `Fixed the api_key: handling`, `- Token: rotated in #1744`; the function's docstring states it never reads configuration |
| V21 | Open pull requests on the Fleet contract files | `gh pr list --repo lhpaul/dev-fleet --state open`; `gh pr view <n> --repo lhpaul/dev-fleet --json files` filtered on `agent-report\|start-prompt\|cli/commands/notify\|telegram/handler`; `gh pr diff 265 --repo lhpaul/dev-fleet` at 2026-12-11T13:34Z | one open PR, lhpaul/dev-fleet#265 (head `f705f148`), changes only `closeConvention` in `start-prompt.ts` (line sessions: send the decision as an Agent Report v1 first, then `fleet blocked`); `notifyConvention`, the start sentence and `Agent Report v1` wording are untouched |

---

## Factual claim evidence

**Rule 1 — external output the design depends on.** Two producer outputs are
relied on; both producers are Fleet, outside this repository's control.

1. *Fleet's start convention* (read by the run, D9). Producer: Fleet's
   `notifyConvention` in `start-prompt.ts`. The design binds to no fixed
   literal: the run recognizes a statement that it runs under Fleet with a
   named project, and whether the JSON report is described. Cited source:
   the producer's own source at commit `f7a1f674` (V2), inspected
   2026-12-11; finding: the sentence and the `Agent Report v1` phrase are
   present, and the only open change to that file (V21) does not touch them.
   No sample of real sessions was taken: the convention is generated by one
   function from one template, so every session at that Fleet version carries
   the same text with only the project name varying. **Stable part relied
   on**: a statement that the session runs under Fleet that names the
   project. **Unseen variant**: when a later Fleet words it so that the run
   cannot identify a project, the run is not under Fleet and behaves exactly
   as today (BR-1, AC8); when it no longer describes the JSON report, the run
   sends prose (A2). Neither stops the run.
2. *`fleet notify` replies* (classified by the helper, D8). Producer: Fleet's
   CLI. No real occurrence was sampled: invoking `fleet notify` on this
   machine (V7) would message the operator. Enumeration at the pinned
   version: the reply lines of the notify path are produced by
   `console.log` / `console.error` in `notify.ts` and `main.ts` 130-138 and
   by the server's `validation_failed` message in `handler.ts` 1910-1916;
   reproducing command: the V2 `gh api` reads followed by
   `grep -n "console\.\(log\|error\)" notify.ts main.ts` and
   `sed -n 1910,1916p handler.ts`. Those give exactly: `Sent to the
   "<project>" chat.` (exit 0), `Not sent[ (<reason>)]. "<project>" may have
   no bot registered or no bound chat.` (exit 0), `Error: <message>[
   (<code>)]` or `Error: unknown failure` (exit 1), with the too-long message
   `Report is too long (...); the limit is 3900. ...` and code
   `validation_failed`. This enumeration is closed only for that commit; later
   versions are open, so the design is tolerant. **Stable parts relied on**:
   the exit status, the phrase `Sent to the` on success, and the phrase `too
   long` on a refusal. **Unseen variant**: any other reply is a failed send
   (`not_delivered`) with a fixed reason and no retry; Fleet's text is never
   copied (D8). A misclassification can only change the recorded outcome,
   never the run's terminal condition (BR-12). The helper also prevents the
   refusal it would have to recognize: it measures the report the way Fleet
   does (D6) and never sends one above 3,900.
   **Adequacy**: the helper's own sends are the only population it
   classifies; the pinned enumeration covers every reply the version the spec
   was written against can give, and the tolerant default covers the rest.

**Rule 4 — existence claims.** "No existing Fleet support": V6 (searched every
place workflow behavior lives: scripts, all agent/command/skill trees,
GitHub workflows, workflow docs, AGENTS.md, REVIEW.md, configuration).
"Existing durable-state precedent under the Git common dir and no XDG usage":
V10. "Alias surfaces defer to `/run-item`": V12. "Codex skill copies are
identical": V13. "Item runbooks need no sync-manifest entry and new script
files are covered": V15.

**Rule 6 — scoped obligations.**

| Obligation | Governed scope | Discharge point |
| --- | --- | --- |
| A Fleet report is sent only when under Fleet | top-level `/run-item` and `/run-items` runs whose start convention names a project and whose `command -v fleet` succeeded at start (D9) | Protocol 91 / 90 Step 6 subsections (D10); helper step 1 (`not_applicable` without `--project`, D8); T2 case "no project" |
| A dispatched runner sends none; the context that ran the start check sends | every Protocol 91 run with `BATCH_CONTEXT=true`, every dispatched subagent, and the Cursor `/run-item` → `item-orchestrator` handoff receiver (D9 send owner) | Protocol 91 subsection D9 text; Protocol 90 subsection and `.cursor/commands/run-item.md` sentence (D10); smoke Step 9 text review |
| A blocker is present exactly when the row needs the operator | every `item` input and every `items[]` entry (D2, D3) | helper validation; T1 E-row cases for each row key |
| Options only on rows that allow them, at most three, recommendation matches | `item` inputs (D2) | helper validation; T1 cases |
| Text rules (BR-7) | every outgoing text field and the whole prose body, after cutting (D4) | helper final check; T1 E1-E7, E11, E21 |
| Field limits | state, blocker lines, options, recommendation (200), reason (400), labels (40) of every report (D4) | helper cut; T1 E9, E10, E16 |
| Reason removal and line reduction | batch reports above 3,900 only (D6) | helper reduction; T1 E14 |
| Shorter retry | only when the first send was classified "refused as too long" (D8 step 7) | helper; T2 cases "too long then sent" and "too long twice" |
| Secret check before anything is kept or sent | every `send` input and full report, and every `check` input and `--full-report` text (D8 step 2) | helper step 2; T2 secret-check cases; smoke Step 12 |
| Outcome appended to the kept copy and printed summary | every `send` that reached D8 step 2 successfully | helper step 8; Protocol 91 summary line (D10); T2 kept-copy assertions |
| Delivery never changes the run | every run under Fleet (BR-12) | Protocol 91 subsection text (D10); helper exit 0 for every delivery outcome (D1) |
| Line-session close order | runs whose Fleet start convention also asks for `fleet done` / `fleet blocked` | Protocol 91 subsection (A7 note, D10) |

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Approved artifact base | `develop` | Work Item Runner handoff; worktree created from `origin/develop` at `fc5e9bd5` (V1) | 2026-12-11T13:34Z, `fc5e9bd5` | current invocation item list: #1744 only; open PRs into `develop` (V20): #2306 touches only its own plan and runbook | `Verified` |
| Repository mode and artifact owner | `single_repo`; this repository owns the plan | `workflow_repository_mode` (V3) | 2026-12-11T13:34Z, `fc5e9bd5` | #1744 only; V20: no open PR touches configuration | `Verified` |
| Fleet report contract (fields, 3,900 limit, link rules, web-address rule, start sentence, CLI replies) | as recorded in V2 | lhpaul/dev-fleet `develop` at `f7a1f674` (V2) | 2026-12-11T13:34Z | #1744 only; open dev-fleet PRs on the contract files (V21): #265 changes only the line-session close wording, which the plan already follows (A7 note); shared keywords such as "Agent Report v1" are not a change to the surface relied on | `Verified` |
| Protocols 90/91, `/run-item` and `/run-items` surfaces at the edit anchors | as recorded in V4, V5, V12 | this repository at `fc5e9bd5` | 2026-12-11T13:34Z, `fc5e9bd5` | #1744 only; V20: no open PR touches protocols 90/91, the run-item or run-items commands, the skills or the orchestrator agents | `Verified` |

At implementation start, the implementer re-runs V2 (Fleet `develop` SHA and
the V21 open-PR check) and V20; a changed Fleet contract or a new open PR on
the same surfaces is `Stale or conflicting` and stops before file edits.

---

## Layer-by-Layer Changes

### Workflow scripts

- [ ] `scripts/development-workflow/fleet-report.sh` (new): the D1 wrapper.
      Bash 3.2 compatible, `set -euo pipefail`, header comment naming the
      spec, usage, outputs and exit codes as `design-reference-check.sh`
      does.
- [ ] `scripts/development-workflow/fleet-report.py` (new): D1–D8 as pure
      functions (`validate_input`, `sanitize_text`, `cut_field`,
      `utf16_len`, `parse_links`, `build_structured`, `build_prose`,
      `rendered_size`, `reduce_batch`, `build_shorter`, `keep_full_report`,
      `classify_send`, `send_report`) plus `main()`. Standard library only;
      no network beyond the `fleet` subprocess; `python3 -I -B` safe.

### Tests

- [ ] `scripts/development-workflow/tests/test-fleet-report.py` (new, T1): unit
      cases for every rule in D2–D6 and the D8 classification table, importing
      the module from `FLEET_REPORT_PY` when set (planted proofs) or from the
      repository path.
- [ ] `scripts/development-workflow/tests/test-fleet-report.sh` (new, T2):
      end-to-end suite over `fleet-report.sh` with a stub `fleet`; runs T1
      first. Header `# covers:` lines for `fleet-report.sh`,
      `fleet-report.py` and `tests/test-fleet-report.py`; honors
      `FLEET_REPORT_HELPER=<path>` to run against a planted copy.

### Workflow documentation and guidance surfaces

- [ ] `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md`:
      the Step 6 subsection, the summary-template line and the Step 1 pointer
      sentence (D10). Shell snippets carry `<!-- workflow-shell-contract:
      bash-zsh -->`.
- [ ] `docs/workflow/development-workflow/protocols/90-batch-orchestrate-work-protocol.md`:
      the Step 6 subsection (D10).
- [ ] The entry surfaces listed in D10, one sentence each; the two
      `workflow-item-orchestrator/SKILL.md` copies stay identical.
- [ ] `scripts/development-workflow/README.md`: a ``### `fleet-report.sh` `` section
      (see Documentation Updates).

### Runbook and release notes

- [ ] `docs/testing/workflow/1744-structured-fleet-reports.smoke-test.md`
      (written in this plan PR; updated in the implementation PR if the
      helper's output wording differs).
- [ ] `changelog.d/1744.added.structured-fleet-reports.md` (implementation PR
      only; literal in Implementation Order step 7).

### Infrastructure / Configuration

None. No `.ai-dev-workflow.yaml` key is added (AC12); `sync-manifest.yaml`
already covers every new file (V15) and is not edited. No forbidden file of
epic #1470 (`REVIEW.md`, protocols 01/02/04, `design-assets.md`,
`sync-manifest.yaml`, `template/design-scaffold/`, `design/`, the smoke-tester
and design-reviewer surfaces) and no `checkpoint-policy.json` or
`.ai-dev-workflow.local.*` file is touched.

---

## Testing Strategy

**Test types**: unit (T1), end-to-end over the CLI with a stub `fleet` (T2),
smoke (runbook), and re-runs of existing suites that read the edited surfaces
(V14).

**Coverage intent**: T1 covers each rule class once at its boundary and once
on a negative lookalike; T2 covers each row of the D8 decision order and each
kept-copy guarantee once, through the real CLI. The deliverable is a few
hundred lines of rule code that every Fleet report passes through, so a
suite of roughly that size is proportionate; no parser beyond the helper's
own rules is introduced. The E-list below is indicative: an equivalent set
covering the same classes is acceptable.

### Parser-risk addendum

The helper scans free text with regular expressions (web addresses, slash
lines, internal codes, URLs, labels), so the plan is parser-risk.

| ID | Input | Expected | T1 test |
| --- | --- | --- | --- |
| E1 | blocker `Merge https://github.com/o/r/pull/12 now` | `Merge r#12 now` | `test_github_url_in_text_becomes_reference` |
| E2 | reason `see HTTP://example.com/x and https://a.b` (uppercase scheme, two on one line) | both replaced by `(see full report)` | `test_other_urls_replaced_case_insensitive` |
| E3 | `t.me/join`, `t.me.` (match); `t.mex`, `at.me` (no match, negative) | only the first two replaced | `test_bare_tme_word_boundary` |
| E4 | option `  /merge now` (leading spaces) and a blocker line 2 `/tmp` in a multi-line batch blocker | each such line prefixed `- `; `a/b` mid-line untouched | `test_slash_lines_prefixed_only_at_line_start` |
| E5 | `https://github.com/o/r/pull/12/files` in text and in `links` | text: `(see full report)`; link dropped and counted | `test_github_url_with_extra_segment_not_a_link` |
| E6 | links: leading-zero number, `http://`, trailing slash, repo `.`, case-only duplicate, an 11-digit number `12345678901` (dropped) placed first, then a 10-digit `1234567890` (kept, counted among the five) and five more valid | only the first five valid unique links kept; dropped count matches; the 11-digit link never takes a slot | `test_link_validation_and_cap` |
| E7 | link label 40 characters (kept), 41 (cut), containing `.` or `:` or `@` (label dropped), emoji (label dropped) | as stated; link always kept | `test_label_rules` |
| E8 | recommendation equal to an option after trimming; differing only by case | first `ok`; second a validation problem | `test_recommendation_must_repeat_option` |
| E9 | option of 201 BMP characters | cut to 200 ending ` (see full report)` | `test_field_cut_with_marker` |
| E10 | state of 199 BMP characters plus one emoji (201 UTF-16 units) | cut; no lone surrogate in the result | `test_utf16_counting_and_surrogate_safe_cut` |
| E11 | a field whose cut point leaves `...t.me` from `...t.mex` | re-check cuts back before the match | `test_cut_never_creates_web_address` |
| E12 | blocker with `architecture_decision`, `ready-for-human-review`, `pr-review-loop.sh`; and `my_repo#12` (negative) | first three are problems; last passes | `test_internal_codes_rejected` |
| E13 | each D3 row with and without a blocker; options on a row that does not allow them; four options; duplicate options | the D2/D3 validation outcomes | `test_row_table_validation` |
| E14 | batch of 30 items needing the operator with 200-character blockers, structured and prose | structured drops `why` then reduces lines; prose keeps `Full report:`; final line counts the rest; total at most 3,900 | `test_batch_reduction` |
| E15 | maximal single item: 200-character state, blocker, three options, recommendation; 400-character reason; five links with 40-character labels | at most 3,900, `FLEET_REPORT_REDUCED=none` | `test_single_item_maximum_fits` |
| E16 | reason over 400 with a normal location; a location too long to fit | `<cut> (see full report) <location>`; then the `workflow-fleet-reports/<file>` form; at most 400 | `test_reason_keeps_location` |
| E17 | rendered-size mirror: options with a matched recommendation, an unmatched one is impossible by validation, links block over 280 | count equals the hand-computed Fleet body plus block | `test_rendered_size_mirrors_fleet` |
| E18 | batch state counts in table order with zero counts omitted; `out_of_scope` is not an input | `3 done, 2 to review, 1 blocked` | `test_batch_state_counts` |
| E19 | the D8 classification table rows, including an unknown exit-0 reply | each class as tabled | `test_classify_send` |
| E20 | unknown input key; `scope` missing; batch with `options` | validation problems | `test_unknown_and_misplaced_keys` |
| E21 | item blocker and batch item blocker holding line breaks; `ét.me`; an option `\t/tmp` (a tab, then `/`, at the start of the field); an option `\ufeff/tmp`; and `x\t/tmp` and `\x85/tmp` (negative: `/` not first, and U+0085 is not trimmed by JavaScript) | collapsed to one line each; `ét.me` replaced (ASCII word boundary, as Fleet's JavaScript); `\t/tmp` and `\ufeff/tmp` become `- /tmp`; `x\t/tmp` and `\x85/tmp` untouched | `test_newlines_collapsed_and_js_boundaries` |
| E22 | project `smoke-project` and a 64-character slug (valid); `9abc`, `Abc`, a 65-character slug (invalid); link owner `-o`, `o-`, `o--p` (dropped) | as stated | `test_project_slug_and_owner_rule` |

Suppression semantics: not applicable; the helper has no suppression
directives.

### End-to-end cases (T2)

T2 builds a disposable Git repository in `mktemp -d`, puts a stub `fleet` first
on a minimal `PATH` (and asserts `command -v fleet` is the stub), and drives
the stub's reply per call from a scripted file: `sent`, `not_sent`,
`too_long`, `error`, `hang`. The stub records each argv to a log. Cases:

- each of `structured`, `prose`, `shortened`, `not_delivered` (command
  missing, `Not sent`, error, timeout with `FLEET_REPORT_SEND_TIMEOUT=1`,
  too long twice) and `not_applicable` (no `--project`, stub present and
  never called — AC13);
- argv: exactly `notify <project> <payload>`, the named project only, one
  call per run except exactly two for the too-long retry; the stub sees the
  caller's `FLEET_CONFIG` and `TMUX_PANE` values unchanged (D1);
- the kept copy: under `<common dir>/workflow-fleet-reports/`, mode `0600`,
  folder `0700`, content equal to the full report plus the outcome line and
  nothing else (AC15); a worktree of the disposable repository keeps its
  copy in the main common directory;
- invalid input under `send` → `not_delivered`, copy kept, stub not called;
- secret check on link labels (AC15): a fabricated `ghp_` token as a
  top-level link label, and again as a label in an `items[]` entry of a
  batch input (both pass D5's label pattern) → `not_delivered` with the
  step 2 reason, no kept copy, stub not called; `check` names the field as
  `links[<n>].label` or `items[<i>].links[<n>].label`;
- secret check (AC15): a fabricated `ghp_` token in the full report, a
  `password: x` line in the reason, and a `Bearer` value in an option each
  → `not_delivered` with the exact step 2 reason, no kept copy, no
  `FLEET_REPORT_KEPT` line, stub not called, and the fabricated value
  absent from stdout and stderr; `check` on the same inputs prints
  `invalid` with `possible secret` and the field name only; a sanitizer
  replaced by a failing stub → the same `not_delivered`; `check
  --full-report` on a full report holding the token names the field `full
  report`; `Added basic tests` in the reason → `check` `invalid` with
  `possible secret` (the V23 false match, fail-safe); ordinary wording such
  as `risk-low` and `ask-first` passes unchanged;
- usage error → exit 2, nothing written, stub not called;
- `check` prints `ok`/`invalid`, problems, size and payload, writes nothing.

### Acceptance criteria to tests

| AC | Covered by |
| --- | --- |
| AC1 | T2 `done` structured case (no blocker, links); smoke Step 2 |
| AC2 | T1 E1, T2 `review` case; smoke Step 3 |
| AC3 | T1 E8, E17; smoke Step 1 |
| AC4 | T1 E13 (every row); smoke Step 4 |
| AC5 | T1 E1-E7, E11, E21; smoke Step 5 |
| AC6 | T1 E9, E10, E14, E16; smoke Step 6 |
| AC7 | T1 E16; T2 kept-copy assertions; smoke Steps 2 and 8 |
| AC8 | Protocol text (D9, D10); T2 `not_applicable`; smoke Steps 7 and 9 |
| AC9 | T2 prose case; smoke Step 8 |
| AC10 | T2 failure cases; D10 text; smoke Step 10 |
| AC11 | T1 E14; Protocol 90 subsection; smoke Steps 9 and 11 |
| AC12 | V6; no configuration change; smoke Step 12 |
| AC13 | T2 `not_applicable` with stub present; argv project assertion; D9 send-owner text; smoke Steps 7 and 9 |
| AC14 | T1 E12; smoke Step 12 |
| AC15 | T2 kept-copy content and secret-check cases; D8 step 2 and fixed reasons; D10 run-side rule; smoke Step 12 |
| AC16 | T1 E18; Protocol 90 subsection; smoke Step 11 |

### Planted-proof expectations

The implementation PR records, for each proof, the failing run against a
planted copy (`FLEET_REPORT_PY` / `FLEET_REPORT_HELPER`) and the passing run
against the real helper, on real inputs:

- P1: sanitization disabled → E1-E4 fail.
- P2: UTF-16 counting replaced by code-point counting → E10 fails.
- P3: the too-long retry removed → T2 `shortened` fails.
- P4: reason removal skipped in batch reduction → E14 fails.
- P5: `not_applicable` branch removed (send without `--project` reaches the
  stub) → T2 AC13 case fails.
- P6: line-break collapsing removed or the Unicode `\b` used → E21 fails.

### Concurrent-event-source addendum

Not applicable: the helper is one sequential process with one child process
at a time and no shared mutable state; each run writes its own exclusively
created file (D7).

### Complex workflow decision-gate matrix

Classification: applies. Protocols 90 and 91 gain a reporting step whose
behavior depends on several inputs and outcomes and is mirrored on entry
surfaces.

| Field | Content |
| --- | --- |
| Gate inputs | start convention names a project; `command -v fleet` at start; convention describes the JSON report; `BATCH_CONTEXT`; the named terminal condition (item) or per-item batch outcomes; whether per-item outcomes exist; the helper `check` result; the `fleet notify` result class (D8) |
| Allowed outcomes | `structured`, `prose`, `shortened`, `not_delivered`, `not_applicable` (spec Statuses); no outcome changes the terminal condition |
| Required next actions | under Fleet: add the `Fleet report` line to the printed summary; `not_delivered`: nothing further (the reason is recorded); A7 line sessions: then follow Fleet's close instruction; not under Fleet: none |
| Mirror surfaces | Protocol 91 Step 6 (canonical), Protocol 90 Step 6, and the D10 entry surfaces; the D10 "No edit" list with its rationale |
| Examples | the runbook's steps for each outcome; the spec's state examples |

### Matrix coherence preflight

Six-check audit of the plan's stateful contracts (D3 rows, D8 order and
classification, D6 reduction):

1. **Overlapping rows** — pass. D3: one row per row key; the run chooses one
   key per item (D10 precedence). D8 classification: the "too long" row needs
   a non-zero exit and the "delivered" row exit 0, so they cannot both match;
   timeout is decided before exit status. D8 steps are first-match.
2. **Missing states** — pass. Missing project, possible secret, keep failure, invalid input,
   missing command, every send class, and the defensive oversize branch each
   end in a named outcome.
3. **Precedence / order ambiguity** — pass. D8 lists the steps in order; D6
   lists reduction steps in order; D10 states batch row precedence.
4. **Malformed / unknown input handling** — pass. Unknown keys, unknown row
   keys, bad project names and unparsable JSON are validation problems
   (`check` invalid, `send` `not_delivered`); unknown Fleet replies are
   failed sends; an unknown terminal condition maps to `stopped`.
5. **Stale vs current evidence** — pass. The Fleet context is decided once at
   run start (BR-1); a command missing later is a failed send. The kept copy
   is written before sending and the outcome is appended after, so the copy
   always ends with the outcome that was printed.
6. **Terminal vs waiting vs escalation** — pass. Every path ends in one of
   the five outcomes; none waits or escalates, by design (BR-12).

---

## Seed Data

None. T1 uses inline inputs; T2 builds disposable repositories and a stub
`fleet`; the runbook uses scratch files.

---

## Documentation Updates

- [ ] `scripts/development-workflow/README.md` — add a ``### `fleet-report.sh` ``
      section after ``### `design-reference-check.sh` ``: purpose, the two
      subcommands, the input keys (pointing to Protocol 91 Step 6 for the
      contract), outputs, exit codes, the kept-copy folder, and the suites.
- [ ] No other project doc: `AGENTS.md`, `docs/project/` and
      `docs/best-practices/` describe no end-of-run reporting, and the
      workflow README's command table is unchanged because no command is
      added.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| Fleet changes its reply wording or limits | Med | Low | Tolerant classification (D8); the pinned contract is re-checked at implementation start (Cross-Cutting check); a wrong class changes only the recorded outcome (BR-12) |
| The run misjudges the start convention | Low | Low | D9 requires a named project and the command; when unsure the run treats itself as not under Fleet, today's behavior |
| A test invokes the real `fleet` and messages the operator | Low | Med | T2 runs with a minimal `PATH` whose `fleet` is the stub and asserts it before any case |
| The internal-code check rejects legitimate wording | Med | Low | `check` names the problem so the run rewords; a repository reference `name#n` is exempt (E12) |
| Kept copies accumulate | High | Low | Small files in one folder; safe to delete; retention is out of scope (D7) |
| Agents skip `check` and send invalid input | Low | Low | `send` validates too and records `not_delivered` with the copy kept |
| A credential or local configuration value reaches the report | Low | High | D8 step 2 refuses credential shapes before anything is kept or sent; D10 limits the report to the run summary; the residual case (a shapeless local value) is covered by the run-side rule only |
| The secret check rejects ordinary wording | Med | Low | The sanitizer also matches some ordinary wording (V23; the shapes are listed in D8 step 2); a match yields `not_delivered` (fail-safe, BR-12 keeps the run outcome), and `check --full-report` names the field before sending so the run rewords it (D10) |

### Rollback

- **Workflow behavior** (Protocols 90 and 91 Step 6, the entry-surface
  pointer sentences, the Cursor send-owner sentence, the helper and its
  tests, the README entry and the changelog fragment): reverting the
  implementation pull request restores today's free-prose reporting
  exactly. Nothing else depends on the helper, no configuration key or
  migration is added (AC12), and downstream repositories pick the revert up
  through normal template sync.
- **Kept full-report copies** under
  `<git common dir>/workflow-fleet-reports/` are local, untracked files a
  revert does not remove. They are inert (nothing reads them back) and the
  operator may delete the folder at any time; removing them loses only the
  local copies of past run summaries, which also remain in the run
  transcripts.
- **Reports already sent to Fleet** cannot be recalled; they are ordinary
  chat messages, as today's prose reports are.

---

## Code Samples

```jsonc
// Illustrative — adapt during implementation. Item input for a decision stop.
{
  "scope": "item",
  "row": "decision",
  "blocker": "Pick the retry policy for ai-dev-framework-template#2310",
  "options": ["Retry once", "Never retry"],
  "recommendation": "Retry once",
  "reason": "One retry covers the transient failures seen in CI",
  "links": [{"url": "https://github.com/lhpaul/ai-dev-framework-template/pull/2310", "label": "Retry policy"}]
}
```

```bash
# Illustrative — adapt during implementation. Protocol 91 Step 6 call shape.
./scripts/development-workflow/fleet-report.sh check --input "$SCRATCH/fleet-report.json" \
  --full-report "$SCRATCH/full-report.md" --form structured
./scripts/development-workflow/fleet-report.sh send --input "$SCRATCH/fleet-report.json" \
  --full-report "$SCRATCH/full-report.md" --project "<project from Fleet context>" --form structured
```

---

## Implementation Order

1. At implementation start, re-run V2 (Fleet `develop` SHA, the V21 open-PR
   check) and V20; record `Still valid` or stop as `Stale or conflicting`.
2. Write `fleet-report.py` (D2–D8) and `fleet-report.sh` (D1).
3. Write T1 `test-fleet-report.py` and T2 `test-fleet-report.sh`; run
   `bash scripts/development-workflow/tests/test-fleet-report.sh` until green;
   run the P1–P6 planted proofs and record fail/pass output in the PR.
   Commit.
4. Edit Protocol 91 (Step 6 subsection, summary line, Step 1 pointer) and
   Protocol 90 (Step 6 subsection) per D10, copying D3's rows and labels
   verbatim. Commit.
5. Edit the entry surfaces listed in D10; confirm
   `diff .agents/skills/workflow-item-orchestrator/SKILL.md .codex/skills/workflow-item-orchestrator/SKILL.md`
   prints nothing. Commit.
6. Update `scripts/development-workflow/README.md` (Documentation Updates) and,
   if the helper's wording differs from the runbook, the runbook; walk the
   runbook with the stub. Commit.
7. Add `changelog.d/1744.added.structured-fleet-reports.md` with exactly:

   ```markdown
   - **Runs started by Fleet send a structured report** (#1744): when Fleet started the session, `/run-item` and `/run-items` now end with one Fleet report built from the terminal condition they already name: a state, a blocker exactly when you are needed, up to three options with a recommendation, a short reason, and links to the pull requests and issues. The new `fleet-report.sh` helper keeps the reports within Fleet's limits, keeps a copy of the full run summary under the repository's Git directory and names it in the report, falls back to prose for an older Fleet, retries once with a shorter report when Fleet refuses one as too long, and records the outcome in the summary. Delivery never changes the run's outcome. Runs not started by Fleet are unchanged and no configuration is needed.
   ```

   Commit.
8. After every file change above is committed, feed the branch's final changed paths
   (`git diff --name-only origin/develop...HEAD`) to
   `bash scripts/development-workflow/select-test-suites.sh --changed-files -`,
   confirm `test-fleet-report.sh` and every V14 and V22 suite are selected
   (including those the changelog fragment selects), and run every selected
   suite; then run
   `python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`.
   Any later file change re-runs this step on the new final diff.
9. Run markdownlint and the heuristic lint on the changed Markdown files.

**Residual verification**: the implementation PR's evidence before readiness
is the T1/T2 output, the planted-proof fail/pass pairs,
the step 8 selected-suite runs on the final diff, the classifier result for the final
changed-file list (expected `medium`, V8), and the D10 surface diff, which must show exactly the files D10 lists.
