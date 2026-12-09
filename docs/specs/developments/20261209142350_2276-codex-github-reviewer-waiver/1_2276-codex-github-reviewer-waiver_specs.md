# Readiness: head-bound human waiver for a codex-github reviewer that never ran — Spec

---

## Overview

The readiness gate refuses the `ready-for-regression` and
`ready-for-human-review` labels when a configured ready-phase reviewer never
ran on the pull request's current head. That refusal is correct by default,
but it has no recorded exit for one known case: a repository whose base policy
expects the `codex-github` reviewer, while the machine running the work has
narrowed its reviewers so Codex never runs. Today the run ends with
`reviewer-check-absent` and a human adds the labels by hand, leaving no
record of who accepted the missing review or why.

This item brings upstream the behavior Ronda merged for its #193 (Ronda PR
#200): a human with write access records a waiver for one head, and readiness
treats the missing `codex-github` review as accepted for that head only. A
waiver never hides a review that did run: a blocking verdict, an open finding
or an unavailability notice still refuses. Reads that cannot prove the
waiver's conditions fail closed.

Source: issue #2276; Ronda #193, merged in Ronda #200 (commit
`5f752365969f0125bb6d1c2ba75201b850fa68fa`).

---

## Resolved Decisions

Product constraints for this spec, not reopened here:

- **D1 — Faithful port.** The behavior, refusal reasons, escalation codes and
  reported fields match what Ronda merged. This item adapts the change to the
  template's current files; it does not redesign it.
- **D2 — Only `codex-github` can be waived.** The waiver covers exactly one
  reviewer platform. Every other configured reviewer keeps today's behavior.
- **D3 — Agents never post the marker.** Only a human with write, maintain or
  admin permission records a waiver, the same rule as the existing human
  override of a local-ai-reviewer verdict (#2116). Automated runs read it and
  never write it. Tests prove the behavior with local fixtures only, never
  with a real marker on GitHub.
- **D4 — Readiness only.** A waiver affects readiness labels. It grants no
  merge authority, satisfies no human checkpoint, and changes no delegated
  merge gate.
- **D5 — One set of marker rules (#2264, #2116).** The head binding, author
  type, live permission check and first-line rule for this marker are the same
  family of rules as the #2116 human override and the upcoming readiness-check
  exception (#2264). They must be defined once and reused, so #2264 can adopt
  them without a second copy. The #2116 override's existing behavior does not
  change in this item. Two of these rules are stricter for the waiver as Ronda
  merged it, and each marker keeps its own outcome: the waiver allows only
  spaces or tabs before the marker, while the override also allows leading
  blank lines; and a failed permission read other than "not a collaborator"
  grants no waiver at all (BR2), while the override only skips that author.
- **D6 — Relationship to #2264 and #2251.** #2264 is open with no branch or
  pull request, and Ronda's waiver change does not use the #2264 exception
  rules. This item therefore lands independently; #2264 later reuses the
  shared rules from D5. #2251 (reviewer-loop retry escalations) is related
  context only, with no ordering dependency.

---

## Use Cases

### Use Case 1: A human waives a codex-github review that never ran

**Actor**: A repository collaborator with write, maintain or admin permission.

**Preconditions**:

- The pull request's base policy lists `codex-github` as a ready-phase
  reviewer.
- Codex left no review and no clean verdict on the current head.
- Readiness refused with `reviewer-check-absent` for `codex-github`.

**Steps**:

1. The human posts a pull request conversation comment whose first line is the
   waiver marker, naming the `codex-github` platform, the full 40-character
   current head and a non-empty reason. Free text may follow on later lines.
   The marker has the same shape as the #2116 override marker, for example
   `<!-- reviewer-waiver:v1 {"platform":"codex-github","head":"<40-character head>","reason":"<why>"} -->`;
   an optional `by` value names the comment author.
2. The workflow runs the readiness gate again.

**Postconditions**:

- Readiness no longer refuses for the missing `codex-github` review on that
  head. If every other readiness condition holds, the readiness label is
  applied.
- The verdict reports `codex-github` as waived, with the author, head, reason
  and comment link.

**Information shown**:

- The reviewer report names `codex-github:waived` instead of
  `codex-github:review`.
- The waiver details (who, head, reason, comment) appear in the plain verdict
  and in the JSON verdict.

**Considerations**:

- The pre-apply revalidation reads the waiver again, so a waiver removed or
  invalidated between the first check and the label write does not count.
- When several valid waivers name the same head, the newest wins.

### Use Case 2: A push after the waiver

**Actor**: Any contributor who pushes a new commit.

**Preconditions**: A valid waiver exists for the previous head.

**Steps**:

1. A new commit is pushed; the pull request head changes.
2. The readiness gate runs on the new head.

**Postconditions**: The old waiver does not count. Readiness refuses with
`reviewer-check-absent` until a human records a waiver for the new head or
Codex reviews it.

**Considerations**:

- A force-push that returns to an earlier head (A, then B, then A again) does
  not revive a waiver written during A's first occupancy. A waiver counts only
  when its comment was posted while the current head was last the pull
  request head.

### Use Case 3: Codex did run, or cannot run

**Actor**: The readiness gate (automated).

**Preconditions**: A waiver exists for the current head.

**Steps**: The readiness gate evaluates `codex-github`.

**Postconditions**, each refusing, with the waiver not reported:

- Codex left a blocking verdict: refusal stays `blocking-findings`.
- Codex left no review that counts under matrix row 3, but the shared finding
  scan counts a Codex finding on the head (an inline comment, an unresolved,
  non-outdated review thread, or a finding left under a dismissed review):
  refusal is `blocking-findings` (matrix row 9).
- Codex posted an unavailability notice (usage limit, missing environment or
  account) during the current head's occupancy: refusal is
  `reviewer-unavailable`. The waiver covers a reviewer that never ran, not
  one that is currently unavailable.

**Considerations**:

- A Codex review submitted on the head during its current occupancy (matrix
  row 3) is not a waiver case: it keeps the existing review path and its
  existing outcomes, and the waiver is not consulted.
- The unavailability refusal does not depend on a waiver: with no review, no
  verdict and no waiver, a notice in the current occupancy also refuses
  `reviewer-unavailable` (previously `reviewer-check-absent`).
- An unavailability notice from an earlier head does not block a waiver on
  the current head.
- When GitHub records no head transition for the current head, every notice
  on the pull request counts, and no waiver is accepted.

### Use Case 4: A marker that does not qualify

**Actor**: Anyone who posts a comment resembling the marker.

**Steps**: The readiness gate reads the conversation comments.

**Postconditions**: The comment is ignored and readiness refuses
`reviewer-check-absent` when any of these holds:

- it names another head or another platform;
- the reason is missing or blank;
- an optional `by` value differs from the comment author;
- the author is a bot or app, or a user whose live permission is below write;
- the marker is not on the comment's first line (only spaces or tabs may
  precede it), so a summary or document quoting it does not count.

---

## Business Rules

- **BR1 — Head binding.** A waiver is valid only for the head it names, and
  only when its comment was posted during that head's current occupancy as the
  pull request head.
- **BR2 — Author authority.** The author must be a GitHub user, not a bot or
  app, with live `admin`, `maintain` or `write` permission at read time. A
  permission read that answers "not a collaborator" drops only that author; any
  other failed permission read fails closed and grants no waiver.
- **BR3 — Waiver scope.** A waiver stands in only for a `codex-github`
  reviewer that left no review and no clean verdict on the head. It never
  overrides a blocking verdict, an open finding, an unavailability notice, or
  any other reviewer platform.
- **BR4 — Open findings still block.** With a valid waiver, the same finding
  scan that every other evidence path uses still runs on the head; any finding
  it counts refuses with `blocking-findings`, and a failed thread read
  escalates instead of granting the waiver.
- **BR5 — Timeline reads fail closed.** Head occupancy is read from GitHub's
  server-ordered timeline. A failed or empty read escalates with
  `codex-occupancy-timeline-fetch-failed`. A response with GraphQL errors, no
  pull request, timeline nodes that are not a list, no pages, or a comment or
  review node after the current head's last transition without an identifier
  escalates with `codex-occupancy-timeline-parse-failed`. An unreadable timeline is never
  treated as an empty one.
- **BR6 — Same rule for every occupancy-bounded check.** The fail-closed
  timeline rule in BR5 also applies to the gate's other reads of head
  occupancy: the current-head review binding used for every comment-only
  reviewer platform (not only `codex-github`), codex-github completion
  evidence, and the greptile trigger. An unreadable timeline there escalates
  with the same two codes instead of reading as missing evidence.
- **BR7 — Per-platform waiver state.** A waiver decision is made afresh on
  every evaluation and belongs to `codex-github` only. Evaluating a later
  platform in the same run neither carries a waiver over to it nor erases the
  recorded `codex-github` waiver.
- **BR8 — Unreadable comments fail closed.** If the conversation comments
  cannot be read, no waiver is granted.
- **BR9 — No new authority.** The waiver changes readiness labels only (D4).

---

## Statuses / Enum Values

| Code value | Display label | Description |
| ---------- | ------------- | ----------- |
| `codex-github:waived` | Codex review waived | Reviewer-report entry when a valid waiver stands in for a missing codex-github review |
| `codex-occupancy-timeline-fetch-failed` | Timeline unreadable | Escalation: the occupancy timeline could not be fetched |
| `codex-occupancy-timeline-parse-failed` | Timeline unparseable | Escalation: the occupancy timeline response was malformed or incomplete |

Existing refusal reasons used here are unchanged: `reviewer-check-absent`,
`blocking-findings`, `reviewer-unavailable`.

### Decision matrix (codex-github on the current head)

Rows are evaluated in this order; the first matching row decides. As in
Ronda, the gate reads the occupancy timeline before it examines any Codex
verdict, so an unreadable timeline escalates even when a verdict exists.

| # | Condition | Outcome |
| - | --------- | ------- |
| 1 | Occupancy timeline fetch fails or is empty | Escalate `codex-occupancy-timeline-fetch-failed`, no label |
| 2 | Occupancy timeline malformed (BR5) | Escalate `codex-occupancy-timeline-parse-failed`, no label |
| 3 | Codex left a review on the head during its current occupancy | Existing review path (unchanged; waiver not consulted) |
| 4 | Conversation comments unreadable or unparseable | Escalate `issue-comment-fetch-failed` or `issue-comment-parse-failed` (existing codes), no label |
| 5 | Codex's newest verdict comment for the head is blocking | Refuse `blocking-findings` (unchanged) |
| 6 | Codex's newest verdict comment for the head is clean | Existing clean path (unchanged; waiver not consulted) |
| 7 | Unavailability notice in the current occupancy (or anywhere, when no head transition is recorded) | Refuse `reviewer-unavailable`, with or without a waiver |
| 8 | No qualifying waiver (BR1, BR2, BR8 or Use Case 4) | Refuse `reviewer-check-absent` (unchanged) |
| 9 | Qualifying waiver, finding scan counts a finding | Refuse `blocking-findings`; waiver not reported |
| 10 | Qualifying waiver, finding scan read fails | Escalate (existing finding-scan escalation); waiver not reported |
| 11 | Qualifying waiver, no findings | `codex-github` passes as waived; readiness continues with the remaining checks |

Rows 7–11 are reached only when Codex left no review and no verdict comment
on the head during its current occupancy. Rows 1 and 2 apply to every read
of the timeline on this path, including the re-read on the waiver path. Row 4
applies to every read of the conversation comments on this path, including
the notice scan of row 7, except the waiver lookup itself: a failed comment or
permission read while looking for a waiver grants no waiver and falls to row 8
(BR2, BR8). The existing escalations for an unreadable list of pull request
reviews, which surround rows 1–3, are unchanged. Other paths that read the
same timeline follow BR6; a path that never reads the timeline is unchanged.
Readiness conditions outside this matrix (CI, other reviewers, labels) are
evaluated as today.

---

## Operational Visibility

- **Verdict output**: the plain verdict adds the waived platform and the
  waiver details (who, head, reason, comment) when a waiver was used; the
  JSON verdict adds the same as two new fields. Nothing is added when no
  waiver was used.
- **Audit trail**: the waiver comment on the pull request is the human
  decision record; the verdict names it.
- **Protocol 93** documents the marker, its validity rules, the occupancy
  rule, the escalation codes, and that agents never post it.

---

## Template-Fit Check and Consumer Sync Impact

The readiness gate and its shared library are synced to consumer
repositories. The change adds an accept path that only a human marker can
open, and tightens timeline reads to fail closed. A consumer that never posts
the marker sees the same verdicts, with two exceptions:

- an unreadable or malformed occupancy timeline now escalates instead of
  reading as empty, for every comment-only reviewer platform whose check
  reads it (BR6);
- a `codex-github` reviewer that left no review and no verdict comment but
  posted an unavailability notice in the current occupancy now refuses with
  `reviewer-unavailable` instead of `reviewer-check-absent`. Both refuse and
  apply no label; only the reported reason changes.

Consumers that configure
`codex-github` (such as Ronda) gain the recorded exit. No GitHub Actions
workflow or repository configuration changes.

---

## Acceptance Criteria

Each AC assumes the earlier matrix rows do not apply; the matrix's
first-match order governs.

- [ ] **AC1** — With `codex-github` configured, no Codex review and no Codex
  verdict comment on the head, no Codex unavailability notice in the current
  occupancy, no Codex findings on the head, and a valid waiver for the current
  head posted during its current occupancy by a user with write permission
  (matrix row 11), readiness applies the label and reports
  `codex-github:waived` with author, head, reason and comment (plain and JSON).
- [ ] **AC2** — A waiver naming another head, another platform, a blank reason,
  a mismatching `by`, a bot author, an author with read-only permission, or a
  marker not on the first line is ignored, and readiness refuses
  `reviewer-check-absent`.
- [ ] **AC3** — A waiver posted during an earlier occupancy of the same head
  (A, B, A) is ignored; a head with no recorded transition accepts no waiver.
- [ ] **AC4** — With a valid waiver, and no Codex review, verdict comment or
  unavailability notice that decides first (matrix rows 3, 5, 6 and 7), any
  Codex finding the shared finding scan counts on the head refuses
  `blocking-findings` and the verdict reports no waiver (matrix row 9). This covers an unresolved non-outdated Codex review
  thread, a Codex inline comment, and a finding left under a dismissed Codex
  review. A Codex review that counts under row 3 keeps the existing review
  path and its existing outcomes.
- [ ] **AC5** — With no Codex review and no Codex verdict comment on the head
  (matrix rows 3, 5 and 6 do not apply), a Codex unavailability notice in the
  current occupancy refuses `reviewer-unavailable` with or without a valid
  waiver (matrix row 7); a notice from an earlier head does not block; with no
  recorded head transition any notice refuses.
- [ ] **AC6** — A failed timeline fetch escalates with
  `codex-occupancy-timeline-fetch-failed`; GraphQL errors, a missing pull
  request, non-list nodes, no pages, or a comment or review node after the
  current head's last transition without an identifier escalate with
  `codex-occupancy-timeline-parse-failed`. No label
  is applied and no waiver is reported in any of these cases.
- [ ] **AC7** — A permission read answering "not a collaborator" drops only
  that author; any other failed permission read or an unreadable comment read
  grants no waiver.
- [ ] **AC8** — A later comment-only platform evaluated in the same run neither
  inherits nor erases the `codex-github` waiver.
- [ ] **AC9** — Without any waiver marker, every existing readiness test
  passes unchanged. The only verdict changes are the two listed in the
  Template-Fit Check: the BR6 escalation for an unreadable timeline, and the
  `reviewer-unavailable` reason for a Codex notice with no review (AC5).
- [ ] **AC10** — The waiver test suite from Ronda is ported and runs in the
  template's test harness with local fixtures only; each new fail-closed rule
  has planted-violation proof recorded in the implementation pull request.
- [ ] **AC11** — The marker rules are defined once and shared (D5); the #2116
  override keeps its current behavior and tests, and the waiver keeps the
  stricter first-line and permission-read rules named in D5.
- [ ] **AC12** — Protocol 93 documents the waiver, and a changelog fragment
  describes it.

---

## Brief Coverage

| Brief objective (#2276) | Covered by |
| ----------------------- | ---------- |
| Valid current-head waiver lets readiness proceed when codex-github never ran | AC1 |
| Stale-head, wrong-platform, wrong-author, insufficient-permission waiver ignored | AC2, AC3, AC7 |
| Unresolved inline findings still block with a waiver present | AC4 |
| Timeline fetch/parse failures fail closed with the named codes | AC6 |
| Occupancy rule for the Codex timeline | AC3, AC5, BR6 |
| Tests ported | AC10 |
| Protocol 93 and changelog fragment updated | AC12 |
| Agents never post the marker | D3 |
| Share validation helpers with #2264 | D5, AC11 |
| No workflow changes | Template-Fit Check |

---

## Out of Scope (MVP)

- Waivers for any reviewer platform other than `codex-github`.
- The readiness-check exception for failing non-reviewer checks (#2264); this
  item only leaves the shared marker rules ready for it.
- The reviewer-loop retry escalations from #2251.
- Any change to the #2116 human override's behavior.
- Any GitHub Actions workflow, repository configuration or checkpoint-policy
  change, and any merge authority.
