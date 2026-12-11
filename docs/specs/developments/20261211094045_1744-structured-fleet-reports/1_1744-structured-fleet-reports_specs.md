# Structured Fleet reports from /run-item and /run-items — Spec

---

## Overview

Fleet runs an agent session on an operator's machine and relays what the agent
sends back to the operator's phone. When `/run-item` or `/run-items` ends under
Fleet, the report it sends today is free prose: the whole run summary, with the
decision the operator has to make at the very end. On a phone, the operator has
to scroll past rationale to find out whether anything is needed from them.

Fleet now accepts a structured report (Fleet's "Agent Report v1", delivered by
lhpaul/dev-fleet#71 and its follow-ups): a state, what the agent is blocked on,
up to a few short options, a recommendation and a reason, plus links to the
GitHub pull requests and issues it mentions. Only the run knows which part of
its result is the ask and which part is supporting detail. This item teaches
the single-item and batch runs to send that structured report when they run
under Fleet, filled straight from the terminal condition the run already
names, and to keep today's behavior everywhere else.

Source: issue #1744. Its dependency, lhpaul/dev-fleet#71, is closed: spec
dev-fleet#73, plan dev-fleet#78 and implementation dev-fleet#83 are merged.
This spec was written without a live alignment conversation (the operator
approved the item on 2026-12-11 and asked for documented assumptions instead);
every choice the brief or the Fleet contract does not settle is listed under
[Assumptions](#assumptions).

---

## Fleet contract this spec relies on

These facts come from the merged dev-fleet sources (the report recognition
rules, the renderer, and the start convention Fleet gives every session) and
are constraints, not choices made here:

- **Two forms.** An agent reports with Fleet's notify command, either as plain
  prose or as one structured report sent as a single argument.
- **Recognition.** Fleet treats the message as a structured report only when
  it is one well-formed report whose known fields have the expected kind and
  it carries a state or a blocker that is not blank. Otherwise Fleet relays
  the text as raw prose.
- **Fields.** State, blocker, options, recommendation and reason. Fleet ignores
  any other field. Fleet marks an option as recommended only when the
  recommendation repeats that option's text exactly; otherwise it shows the
  recommendation on its own line.
- **Links.** Links are separate from the text. Fleet shows only links to
  GitHub pull requests and issues, at most five, and only for repository owners
  the project allows. The links block Fleet adds is at most 280 characters; a
  link that does not fit is left out. A link label longer than 40 characters,
  or holding a character other than letters, digits, spaces and a few
  punctuation marks (no `.`, `/`, `:` or `@`), is ignored and the link shows
  without it. Fleet's start convention forbids a web address in any text
  field. A web address (including a bare `t.me` address) in the blocker,
  options, recommendation or reason, or a line of those fields that starts
  with `/` once its leading spaces are ignored, causes Fleet not to record the
  decision, so the text names pull requests and issues by repository and
  number instead (for example `ai-dev-framework-template#2310`).
- **Size.** One report is delivered whole, in one message of at most 3,900
  characters, counted over the text Fleet renders (its field prefixes such as
  `Status:` and `Options:` included) plus its links block. Fleet refuses a longer report rather than shortening it. Fleet's
  product target for a first screen on a phone is about 600 characters.
- **No stored prose.** Fleet keeps no copy of the report text, and its
  contract has no field that points at fuller detail (Fleet deferred that).
- **How a session learns it is under Fleet.** Fleet tells the agent at session
  start, in its own start convention, that it is running under Fleet, which
  project it is in, and how to report. Fleet sets no other signal the run can
  read.

---

## Terms

- **Run** — one `/run-item` invocation (Protocol 91) or one `/run-items`
  invocation (Protocol 90), including deprecated aliases with the same
  behavior.
- **Under Fleet** — Fleet's start convention told this session that it runs
  under Fleet and named its project, and Fleet's command is available on the
  machine when the run starts (see Business Rule BR-1).
- **Structured form available** — Fleet's start convention for this session
  describes the structured report. A Fleet version that predates the
  structured report does not describe it.
- **Fleet report** — the one message the run sends to Fleet when it reaches a
  terminal condition.
- **Full report** — the complete run summary the run already writes today
  (the Work Item Runner Summary or the Batch Orchestration Summary, with its
  Ground-Truth Completion Verification).
- **Needs the operator** — the terminal condition cannot progress until a
  human acts: review or merge, a decision, an unblock, or a fix after an
  escalation.

---

## Use Cases

### Use Case 1: A single-item run finishes under Fleet and needs nothing

**Actor**: The run (`/run-item`), on behalf of the operator who started it.
**Preconditions**: The run is under Fleet, the structured form is available,
and the run reached a terminal condition that does not need the operator (for
example, the delegated merge completed and cleanup was verified).

**Steps**:

1. The run writes its full report as it does today.
2. The run keeps a copy of the full report in a file on the machine running
   the item.
3. The run sends one Fleet report: the state in plain words, no blocker, the
   links of the pull requests and the issue it names, and a one-line reason
   that ends with where the full report is kept (only the shorter report of
   Use Case 5 drops the reason).

**Postconditions**: The operator's phone shows the state first. Nothing in the
report asks the operator to act.

**Information shown**: State (for example `Done: ai-dev-framework-template#1744
closed, 3 PRs merged`), reason with the kept file's location, links to those
pull requests and the issue.

**Actions available**: The operator can open a link, reply to the session, or
ask for the full report.

**Considerations**:

- The terminal outcome of the run does not depend on whether the Fleet report
  was delivered.

### Use Case 2: A single-item run stops and needs the operator

**Actor**: The run (`/run-item`).
**Preconditions**: The run is under Fleet, the structured form is available,
and the run stopped at a terminal condition that needs the operator: waiting
on human review or merge, a blocked dependency, an unresolved product or
architecture decision, or an escalation from review or CI.

**Steps**:

1. The run writes and keeps its full report as in Use Case 1.
2. The run sends one Fleet report whose blocker states, in one short line,
   what the operator must do, naming the pull request or issue by repository
   and number, and whose one-line reason ends with where the full report is
   kept (only the shorter report of Use Case 5 drops the reason).
3. When the stop offers choices (for example an architecture decision or an
   escalation), the report also lists up to three short options and a
   recommendation that repeats one option's text exactly.

**Postconditions**: The operator sees, without scrolling, the state, that they
are needed, the options and the recommendation.

**Information shown**: State, blocker, options with the recommended one marked,
reason, links.

**Actions available**: The operator answers in the project chat, merges, or
unblocks as the blocker says.

**Considerations**:

- A stop with no meaningful choice (for example "Review and merge
  ai-dev-framework-template#2310") carries no options and no recommendation.
- The run never invents options it would not act on.

### Use Case 3: A batch run finishes under Fleet

**Actor**: The run (`/run-items`).
**Preconditions**: The batch run is under Fleet and reached its consolidated
summary.

**Steps**:

1. The batch writes and keeps its full report.
2. The batch sends one Fleet report for the whole batch: a state that counts
   the items by outcome, a blocker when any item needs the operator, and links
   to the pull requests and issues of the items that need the operator first.
   The blocker has one short line per item that needs the operator, each that
   item's blocker from the mapping. In the structured form, the one-line
   reason ends with where the full report is kept, as in Use Case 1; in the
   prose form (Use Case 4), the report has no separate reason and ends with
   where the full report is kept.
3. When the report would exceed the hard limit of the size rule (BR-9), a
   structured report's reason is removed first; if it still would (or, for a
   prose report, at once), the blocker keeps as many lines as fit and ends
   with one line saying how many more items need the operator and that the
   full report lists them.

**Postconditions**: One report per batch, not one per item.

**Information shown**: Counts by outcome (for example `3 done, 2 to review, 1
blocked`), blocker, at most five links.

**Actions available**: As in Use Case 2.

**Considerations**:

- Item runners that the batch dispatches report to the batch, not to Fleet.
- A batch that stops before it has any per-item outcome does not count items;
  it reports its own stop with the single-item rows (see
  [Terminal condition mapping](#terminal-condition-mapping) and A6).

### Use Case 4: The run is not under Fleet, or Fleet predates the structured form

**Actor**: The run.
**Preconditions**: Either the session was not started by Fleet, or Fleet's
start convention does not describe the structured report.

**Steps**:

1. Not under Fleet: the run behaves exactly as today. It sends no Fleet report
   and keeps no extra copy of the full report.
2. Under Fleet without the structured form: the run sends today's plain-prose
   report, leading with the state and the blocker and ending with where the
   full report is kept, within the same size limits as BR-9.

**Postconditions**: No run breaks because Fleet is absent or older.

### Use Case 5: Sending the Fleet report fails

**Actor**: The run.
**Preconditions**: The run is under Fleet and the send fails (Fleet refused
it, the command failed, or the command is missing at the time of sending).

**Steps**:

1. If Fleet refused the report as too long, the run sends one shorter report
   in the same form with only the state, the blocker, the recommendation and
   the links (prose form: only the state and the blocker).
2. Otherwise, or if that also fails, the run records in its full report that
   the Fleet report was not delivered and why, and ends with its terminal
   condition unchanged.

**Postconditions**: The terminal condition and every gate are unaffected by a
failed Fleet report.

---

## Business Rules

- **BR-1 — Under Fleet.** A run is under Fleet only when Fleet's start
  convention for this session says so and names the project, and Fleet's
  command is available when the run starts. A command that disappears later
  is a failed send (Use Case 5), not a change of mode. A run never guesses it
  is under Fleet from anything else, and never sends a Fleet report to a
  project other than the one Fleet named.
- **BR-2 — Shape, not cadence.** The run sends one Fleet report when it
  reaches a terminal condition, the same point at which it writes its run
  summary today. This item adds no other reporting moments and removes none
  that Fleet's own start convention asks for.
- **BR-3 — Fields come from the named terminal condition.** The state and the
  blocker come from the terminal condition the run already names (Protocol 91
  terminal conditions and stop names; Protocol 90 per-item outcomes), through
  the mapping in [Terminal condition mapping](#terminal-condition-mapping). The
  run does not re-derive them from its prose.
- **BR-4 — State always, blocker exactly when needed.** Every Fleet report
  carries a state. It carries a blocker if and only if the terminal condition
  needs the operator.
- **BR-5 — Plain operator words.** Report text uses short operator language.
  Internal codes (stop names, label names, script names) do not appear in the
  state or the blocker; the full report keeps them.
- **BR-6 — Options.** At most three options, each a short line. A
  recommendation, when present with options, repeats one option's text
  exactly. Options appear only for terminal conditions that offer a real
  choice.
- **BR-7 — No web addresses in text.** No text field contains a web address
  (including a bare `t.me` address), and no line of a text field starts with
  `/` once its leading spaces are ignored (so the kept file's location never
  begins a line). Pull requests and issues are named by repository and number
  in the text and linked through the links list. The same rules apply to
  the whole body of a prose report.
- **BR-8 — Links.** At most five links, each a GitHub pull request or issue of
  this run's item or items or one the report's text names (for example the
  dependency in a blocked report), operator-actionable ones first (for a
  batch, items that need the operator first).
- **BR-9 — Size.** The run writes each field short, aiming for a first
  screen of about 600 characters; that target guides wording and never
  removes a field. The hard limit is 3,900 characters in one report, counted
  over everything the report carries, links included. Two rules keep every
  report within it:
  - **Field limits.** The state, each blocker line, each option and the
    recommendation are at most 200 characters each; the reason is at most
    400 characters; each link label is at most 40 characters. A field longer
    than its limit is cut to fit. A cut field other than the reason ends
    with "(see full report)". A cut reason keeps the kept file's location as
    its last part: the reason's own text is cut and followed by
    "(see full report)", then the location. With at most three options and five links, a single-item
    report within these limits always fits under the hard limit (about 1,700
    characters as Fleet renders it, plus at most 280 for its links block).
  - **Batch blocker.** A batch blocker has one line per item that needs the
    operator. When the report would still exceed the hard limit, the run
    first removes the reason (a structured report only; a prose report has
    no separate reason and still ends with the kept file's location, per
    BR-10, on a line that does not start with it, per BR-7),
    then keeps only as many per-item lines as fit and ends the blocker with
    one line saying how many more items need the operator and that the full
    report lists them.
  No field the report carries is removed except the reason under the batch
  rule, the result is never above the hard limit, and a report is never
  split into several messages. The shorter report of Use Case 5 is a second
  report sent after a refusal, not a reduction under this rule.
- **BR-10 — Full report kept on the machine.** Under Fleet, the run keeps a
  copy of its full report in a file on the machine that ran the item, outside
  version control, and names that file at the end of the reason line unless
  the batch rule of BR-9 or the shorter report (Use Case 5) removed the
  reason; in a prose report it names the file at the end of the report unless
  the shorter report (Use Case 5) removed it. Every structured report is
  written with a reason for this purpose; only those two rules remove it. The
  run sends nothing more of the full report to Fleet. After sending, the run
  adds the Fleet report outcome to both its printed full report and the kept
  copy, so the kept copy always ends with the outcome.
- **BR-11 — No secrets.** A Fleet report and the kept full report carry no
  fact beyond what the run summary already contains, plus the two additions
  this spec defines: the kept file's location and the Fleet report outcome
  (for `not_delivered`, with why it was not delivered). The fixed wording this
  spec defines for restating those facts (state labels, batch count labels,
  the "(see full report)" ending and the line counting further items) is
  allowed. Neither may carry a credential, token or local configuration value.
- **BR-12 — Delivery never decides the outcome.** Whether the Fleet report was
  delivered never changes the terminal condition, a gate result, a tracker
  update, or a merge decision. A failed delivery is recorded in the full
  report.
- **BR-13 — One reporter per run.** Only the run that Fleet started sends
  Fleet reports. An item runner dispatched by a batch returns its summary to
  the batch and sends none of its own.
- **BR-14 — Generic for downstream repositories.** The behavior is optional
  and generic: a downstream repository that does not use Fleet sees no change,
  and the reports use no project-specific vocabulary.

---

## Terminal condition mapping

The run maps each terminal condition it already names to the report fields.
Exactly one row applies to a single-item run, chosen by the terminal condition
the run names in its summary. When a run names a condition not listed here,
the "Any other stop" row applies.

The state starts with the row's state label exactly (`Done`, `Ready for your
review`, `Blocked`, `Needs a decision`, `Escalated`, `Not started` or
`Stopped`); short detail may follow after a colon, as in the `Done` row. The
blocker column describes the content of the blocker; its wording is an
example.

| Terminal condition (as the run names it today) | Needs the operator | State (label, with example detail) | Blocker (content, example wording) | Options |
| --- | --- | --- | --- | --- |
| Delegated merge completed, cleanup and tracker verified | No | `Done: <item> merged` | none | none |
| Pull request ready, waiting on human review or merge | Yes | `Ready for your review` | `Review and merge <repo>#<PR>` | none |
| Blocked by an unmet dependency | Yes | `Blocked` | `Waiting on <repo>#<dependency>` | none |
| Product or architecture decision required | Yes | `Needs a decision` | the question, in one line | the decision's choices, at most three, with a recommendation |
| Review or CI loop escalated | Yes | `Escalated` | what failed, in one line, naming the PR | the recovery choices the run would act on, at most three, with a recommendation |
| Target could not be resolved to one item | Yes | `Not started` | what to clarify | none |
| Any other stop (guardrail, permission, risk, checkpoint) | Yes | `Stopped` | the stop's human action, in one line | none unless the stop offers choices |

For a batch run, each item's outcome selects exactly one row. When Protocol
90 records a batch outcome for the item, that outcome selects the row, even if
the item's runner named a different terminal condition: `merged` uses the
delegated-merge row, `ready_human_merge` uses the human review row, and
`merge_blocked` and `policy_inconsistent` use the "Any other stop" row.
Otherwise the terminal condition the item's runner named selects its row.
When an item has several in-scope pull requests with different outcomes, the
item takes the first row in table order, among its pull requests' rows, that
needs the operator; when none needs the operator, it takes the
delegated-merge row.
Pull requests reported as `out_of_scope` are not items of the batch: they
are not counted and not linked as batch items, though BR-8 still allows a
link when the report's text names one (for example as a dependency). The batch state counts the items per row with these
short labels, in table order and omitting zero counts: `done`, `to review`,
`blocked`, `need a decision`, `escalated`, `not started`, `stopped` (for
example `3 done, 2 to review, 1 blocked`). The batch report has a blocker
when at least one item needs the operator and carries no options (see A6).
A batch that stops before it has per-item outcomes reports its own stop with
the single-item rows, including that row's options when it has them.

---

## Statuses / Enum Values

| Code value | Display label | Description |
| --- | --- | --- |
| `structured` | Structured report sent | Under Fleet, structured form available, delivered |
| `prose` | Prose report sent | Under Fleet, structured form not available, delivered |
| `shortened` | Shorter report sent | First report refused as too long; the shorter one was delivered |
| `not_delivered` | Fleet report not delivered | Under Fleet, every send failed; reason recorded |
| `not_applicable` | Not under Fleet | No Fleet report sent; behavior as today |

The full report records exactly one of these display labels as the Fleet
report outcome when the run is under Fleet. When the run is not under Fleet the
outcome is `not_applicable` and the run records nothing new: that label is
never written to the full report (AC8).

**Decision order** (evaluated top to bottom; the first match wins):

The run sends its first report in the structured form when the structured
form is available and in prose otherwise; it then records the outcome:

1. Not under Fleet → `not_applicable` (nothing sent).
2. First report delivered in the structured form → `structured`.
3. First report delivered in prose → `prose`.
4. First report refused as too long, and the one shorter report (Use Case 5)
   delivered → `shortened`.
5. Any other case (another failure, or the shorter report also failed) →
   `not_delivered`.

---

## Operational Visibility

- **Notifications**: Exactly one Fleet report per run under Fleet, at its
  terminal condition.
- **Logs**: The full report records the Fleet report outcome (see Statuses) and
  where the kept copy is.
- **Audit trail**: Unchanged. Pull request comments, tracker state and the
  Ground-Truth Completion Verification stay the source of truth; the Fleet
  report is a notification, not a record.

---

## Acceptance Criteria

- [ ] AC1: A single-item run under Fleet with the structured form available
      that ends with a completed delegated merge sends one structured report
      with a state, no blocker, and the links of its pull requests and issue
      (at most five, per BR-8).
- [ ] AC2: A single-item run under Fleet with the structured form available
      that ends waiting on human review or merge sends one structured report whose blocker names the pull request
      by repository and number, and whose links include that pull request.
- [ ] AC3: A single-item run under Fleet with the structured form available
      that ends needing a product or architecture decision sends at most three options and a recommendation
      that repeats one option's text exactly, so Fleet marks it as
      recommended.
- [ ] AC4: For a single-item run, for each row of the terminal condition
      mapping, the report's state
      starts with that row's state label, and it carries a blocker exactly
      when the row says the condition needs the operator; a condition not in
      the table produces the "Any other stop" row.
- [ ] AC5: No text field of any Fleet report contains a web address
      (including a bare `t.me` address) or a line that starts with `/` once
      its leading spaces are ignored, and the links list holds at most five
      GitHub pull request or issue links.
- [ ] AC6: A field longer than its BR-9 field limit is cut to that limit; a
      cut field other than the reason ends with "(see full report)", and a
      cut reason reads as its cut text, then "(see full report)", then the
      kept file's location; no report is sent above 3,900
      characters, links included; and every field a report carries is still
      present after reduction, except a batch reason removed under BR-9. The
      shorter report of Use Case 5 is a separate second report sent after a
      refusal, not a reduction, and is tested by AC10, not by this criterion.
- [ ] AC7: Under Fleet, the full report is kept in a file on the machine,
      outside version control; every structured report carries a reason line
      that ends with that file's location unless the reason was removed
      under the batch rule of BR-9 or by Use Case 5, and a prose report ends with that location
      unless Use Case 5 removed it.
- [ ] AC8: A run not under Fleet sends no Fleet report, keeps no extra copy,
      and produces the same summary as before this item.
- [ ] AC9: A run under Fleet whose start convention does not describe the
      structured report sends a plain-prose report that starts with the state
      and, when the condition needs the operator, the blocker.
- [ ] AC10: A refused or failed Fleet report does not change the terminal
      condition, and both the printed full report and the kept copy record the
      Fleet report outcome.
- [ ] AC11: A batch run under Fleet that reaches per-item outcomes sends
      exactly one report for the batch, with counts by outcome and a blocker when any item needs the operator;
      the item runners it dispatches send none. When the report would exceed
      3,900 characters, a structured report's reason is removed first (a
      prose report has none and keeps the kept file's location at its end);
      if it still would, the blocker keeps as many per-item lines as fit and ends with one line
      saying how many more items need the operator and that the full report
      lists them. A batch run that stops before it has any per-item
      outcome sends exactly one report built from the single-item rows for
      its own stop.
- [ ] AC12: A downstream repository that does not use Fleet needs no
      configuration change and sees no behavior change.
- [ ] AC13: A session whose start convention does not say it runs under Fleet
      and name a project sends no Fleet report even when Fleet's command is
      installed, and a run under Fleet sends its report only to the project
      the start convention named.
- [ ] AC14: The state and blocker of every Fleet report contain no stop names,
      label names or script names; the full report still carries them.
- [ ] AC15: Neither a Fleet report nor the kept full report contains a
      credential, token or local configuration value, or any fact beyond the
      run summary plus the kept file's location and the Fleet report outcome
      (with the failure reason when not delivered); the fixed wording BR-11
      allows is not such a fact.
- [ ] AC16: A batch run that reaches per-item outcomes has a state that
      counts its items per mapping row with the batch count labels; a pull
      request reported as out of scope is not counted and is not linked as a
      batch item (it may still be linked under BR-8 when the report's text
      names it, for example as a dependency).

---

## Brief Objective List

1. Teach the orchestration protocols (91, and 90 where it reports) to emit the
   structured Fleet report instead of free prose when running under Fleet.
2. Map the existing terminal conditions (waiting on human review or merge,
   blocked dependency, unresolved decision, escalation) directly onto the
   state and blocker fields.
3. Keep the full report available in a node-local file and reference it,
   without storing agent prose in Fleet's control plane.
4. Degrade cleanly when not under Fleet or against a Fleet version without the
   structured form.
5. Do not change how often the workflow reports (out of scope).
6. No Fleet-side rendering or transport change (out of scope).

## Coverage Matrix

| Brief objective | Covered by |
| --- | --- |
| 1. Structured report from Protocols 91 and 90 | Use Cases 1–3; BR-1, BR-2, BR-11, BR-13; AC1–AC3, AC11, AC13, AC15 |
| 2. Terminal conditions map to state and blocker | Terminal condition mapping; BR-3–BR-5; AC2, AC4, AC14, AC16 |
| 3. Full report kept on the node and referenced | BR-10; AC7; Assumption A4 |
| 4. Degrade cleanly | Use Cases 4–5; BR-12, BR-14; AC8–AC10, AC12 |
| 5. No cadence change | BR-2; Out of Scope |
| 6. No Fleet-side change | Out of Scope |

**Deferral notes**: Objectives 5 and 6 are out of scope as the brief itself
states; no human confirmation is requested for them.

---

## Assumptions

The operator was not available for an alignment conversation. These choices
are made here so the item can proceed; each can be revisited in review without
changing the brief's objectives.

- **A1 — Detecting Fleet.** Fleet sets no environment signal, so "under Fleet"
  relies on Fleet's own start convention (which names the project) plus the
  command being available. The plan decides how a run records that it was told.
- **A2 — Detecting the structured form.** Fleet has no version query the run
  can rely on. A start convention that describes the structured report is the
  signal that it is available; otherwise the run sends prose.
- **A3 — Detail reference.** Fleet's contract has no field that points at
  fuller detail (deferred by dev-fleet#71). The run names the kept file in the
  reason line, which is the lowest-priority field: only the batch rule of
  BR-9 and the shorter report of Use Case 5 drop it. An unknown extra field is not used because Fleet ignores it.
- **A4 — Where the full report is kept.** On the machine that ran the item,
  outside version control and outside any pull request. The plan chooses the
  location; it must survive the end of the session.
- **A5 — Option cap.** Fleet's current renderer shows every distinct option,
  but Fleet's product rule is at most three; the run sends at most three.
- **A6 — Batch reporting.** One report per batch from the top-level run, since
  dispatched item runners are not told they are under Fleet. A batch report
  with per-item outcomes carries no options: a batch can hold several
  unrelated decisions, and each item's choices stay in the full report. A
  batch that stops before any per-item outcome reports its own stop with the
  single-item rows, options included when that row has them.
- **A7 — Fleet's line close convention.** Fleet's separate "done" and
  "blocked" commands for line sessions are unchanged; when Fleet's start
  convention asks for them, the run still follows Fleet's instructions.
- **A8 — Field limits.** The per-field limits in BR-9 (200 characters for
  state, blocker lines, options and recommendation; 400 for the reason; 40
  for a link label, Fleet's own label limit) are chosen so a single-item
  report can never exceed Fleet's 3,900-character limit, while staying far
  above what a phone-sized report needs.

---

## Template-Fit Check and Consumer Sync Impact

The change is generic workflow behavior, inactive unless a session is under
Fleet, so it belongs in the template. Downstream repositories receive it
through normal template sync, with no configuration to add and no behavior
change when they do not use Fleet (BR-14, AC12).

**Mirror surfaces.** The canonical behavior lives in the two protocols'
human-notification step: Protocol 91 (single item) and Protocol 90 (batch).
Every surface that restates how `/run-item` or `/run-items` ends must stay
consistent with them: the `/run-item`, `/run-item-work` and `/run-items`
commands for Claude Code and Cursor, the matching shared skills, the Codex
item-orchestrator and orchestrator skills, and the Claude Code and Cursor
item-orchestrator and orchestrator agents. The plan decides which of these
need a sentence and which already defer to the protocols.

---

## Out of Scope (MVP)

- Changing how often the workflow reports (the brief and Fleet both decline
  it).
- Any Fleet-side rendering, transport, storage or contract change
  (dev-fleet#71 and its follow-ups own that).
- A Fleet field that references fuller detail; the kept file is named in text
  only.
- Fleet reports from `/run-epic`, `/run-work`, `/batch-merge` or other
  commands. They can adopt the same mapping later.
- Fleet's line-session close commands and their behavior.
- Interactive buttons or replies beyond what Fleet already offers.
