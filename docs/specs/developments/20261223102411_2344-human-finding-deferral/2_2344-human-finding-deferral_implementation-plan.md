# Human Deferral of a Blocking Reviewer Finding — Implementation Plan

**Spec**: [1_2344-human-finding-deferral_specs.md](./1_2344-human-finding-deferral_specs.md)
**Smoke test runbook**: [2344-human-finding-deferral.smoke-test.md](../../../testing/workflow/2344-human-finding-deferral.smoke-test.md)

---

## Summary

**Approach**: The reviewer loop records, for each `local-ai-reviewer` verdict,
the identifiers of its blocking findings. Before it runs that reviewer, and
after a fresh verdict, it reads human deferral comments through the shared
marker helpers and removes the covered findings from the verdict. Readiness,
the self-check and the delegated gate learn from the same ledger record that a
verdict depends on deferrals and check those deferrals again, live.

**Estimated complexity**: L

**Rationale**: The marker itself is small because #2276 left shared helpers.
The cost is in the surfaces that must agree: both places where the loop
dispatches the reviewer, the reuse of earlier results, the summary, and three
gates outside the loop, all failing closed.

**Dependencies**: The marker helpers of #2276 and the override of #2116. Both
issues are closed and their code is on `develop` (V14, V22). If step 1 of the
Implementation Order finds that a helper is missing or has another signature,
the work stops there and the item is reported as blocked; the helpers are not
written again here. #2264 is open and is not needed.

**Template-Fit Check**: Pass. The change touches only shell, Python and
documentation that the template ships to every consumer (V2).

**Repository mode**: `single_repo` (V3). Workflow and configuration edits: none
in `.github/` and none in `.ai-dev-workflow.yaml`.

---

## Plan Decisions

Each decision is stated once here and cited by label elsewhere.

### P1: Files

| File | Change |
| --- | --- |
| `scripts/development-workflow/local-finding-deferral.py` (new) | Pure helper, no network: identifiers, form checks, resolution, rendering, text recovery (P3, P6, P9) |
| `scripts/development-workflow/workflow-lib.sh` | Functions of P5; evidence collector (P10) |
| `scripts/development-workflow/local-ai-reviewer.sh` | Origin of each blocking entry (P2) |
| `scripts/development-workflow/pr-review-loop.sh` | Record, resolve, reuse, publish (P2, P4, P7, P8, P9) |
| `scripts/development-workflow/review-evidence-context.py` | Uses the classification of deferral comments (P10) |
| `scripts/development-workflow/apply-readiness-labels.sh` | Live recheck; occupancy reader becomes a wrapper (P5, P11) |
| `scripts/development-workflow/item-completion-self-check.sh` | Live recheck and follow-up rows (P11, P12) |
| `scripts/development-workflow/run-epic-delegated-gate.sh` | Live recheck (P11) |
| `scripts/development-workflow/run-epic-audit-trail.sh` | Deferral section in the disposition comment (P13) |
| `scripts/development-workflow/validate-workflow-hub-skeletons.py` | Add the new helper to `PRODUCT_RELEASE_RUNTIME_PATHS`, next to `reviewer-loop-history.py` |
| Tests, documentation, changelog fragment | Testing Strategy, Documentation Updates, P15 |

### P2: What the reviewer adapter reports

`local-ai-reviewer.sh` prints one more key per blocking entry,
`BLOCKING_<n>_ORIGIN`:

- `reviewer` for entries that come from the reviewer's verdict.
- `framework` for the entry the script appends itself ("Verification evidence
  has not been verified for the current request.").

The output filter in `emit_ordinary_and_strict` lets the new key through. The
value is written by the script, never copied from the verdict, and finding text
is already forced onto one line, so a finding cannot forge it.

`run_local_ai_reviewer_review` in `pr-review-loop.sh` forwards the key and adds
two counts taken from the script output **before** it raises an empty count to
one:

- `BLOCKING_REPORTED_COUNT`: the script's own `BLOCKING_COUNT`.
- `BLOCKING_LISTED_COUNT`: how many `BLOCKING_<n>_BODY` keys with text the
  script printed, whatever their index.

### P3: The finding identifier

`lf-` followed by the first 16 hexadecimal characters of the SHA-256 of the
compact JSON array `[path, line, sha256(text)]`.

- The text is opaque. The design accepts any wording, matches none of it and
  assumes no shape; an entry with empty text is handled below.
- `text` is the redacted body with every literal `\n` pair turned into a line
  break and outer white space removed. The same normalized text is the one
  published.
- The hash is taken after redaction, so an identifier never carries
  information about a secret.
- The head is not part of the hash. A deferral is still bound to one head by
  its marker (BR1), and an unchanged finding keeps its identifier when the
  reviewer runs again on that head (BR15, AC12).

An entry is deferrable only when its origin is exactly `reviewer`, its text is
not empty and no other entry of the verdict has the same identifier. The
reason recorded otherwise is `framework_entry`, `unknown_origin`, `no_text` or
`shared_identifier` (BR16, BR17). When the reported count, the listed count and
the number of entries are not the same positive number, the verdict is not
deferrable at all (matrix row 6, AC22).

### P4: What the ledger keeps

The `local-ai-reviewer` object in `platform_results[]` gains two optional keys.
The schema string stays `reviewer_loop_history.v1`; readers that ignore the
keys behave as today.

- `blocking_findings`:
  `{"reported": n, "listed": n, "items": [{"id", "deferrable", "why"}]}`.
  Written for every verdict with blocking entries, on every pull request type.
  It always describes the complete original verdict, never the remaining
  findings, and every replay copies it unchanged. Otherwise a later run could
  read `full` from a shortened list and miss a deferral that was removed.
- `finding_deferrals`: the applied deferrals, each
  `{"finding", "by", "reason", "follow_up", "comment_id", "comment_url", "created_at"}`.

The history entry of a run gains one optional key, `deferral_replay` (P7).

Finding text, path and line are **not** stored in the ledger. Every new summary
republishes all ledger entries, so text there would grow with each round until
the comment no longer fits (V7). P9 says where the text lives.

A verdict that is clean only because of deferrals is recorded with result
`clean`, raw reason `finding_deferral`, both keys above, and the evidence
fingerprint of the original review.

**Dependence rule.** "Record" always means the `local-ai-reviewer` object in
`platform_results[]`, not the result of the whole run. When the small-findings
stop ends a run clean, only the run's result changes; the reviewer's record
stays `needs_fixes`, as today.

| Record | Depends on deferrals | Identifiers that must be covered |
| --- | --- | --- |
| `clean`, raw reason `finding_deferral` | Yes | Every item of `blocking_findings` |
| `needs_fixes`, `finding_deferrals` not empty | Yes | Only those in `finding_deferrals`. The other findings follow today's rules, including the small-findings stop |
| `clean`, neither key present nor that reason | No | None |
| `needs_fixes`, no `finding_deferrals` | No | None |
| Any other `clean` or `needs_fixes` record, such as `finding_deferral` without items | Unreadable, never independent | None |

### P5: Shared functions in `workflow-lib.sh`

One extraction and four new functions.

**Extraction:** `workflow_human_marker_parse <marker> <mode> [head]` reads comments from
standard input and prints the candidates. It is the parsing part of
`workflow_human_marker_candidates`, moved unchanged; without a head it accepts
any full SHA. `workflow_human_marker_candidates` keeps the comment read and
calls it with its head, so the override and the waiver behave as today.

1. `workflow_pr_head_occupancy_json <repo> <pr> <head>` prints
   `{"b": bool, "c": [comment ids], "r": [review ids]}`: the ids GitHub
   recorded after the head last became the pull request's head. Returns 1 when
   the read fails or is empty and 2 when it cannot be parsed. The query and the
   parser move here unchanged from `codex_current_occupancy_comment_ids`, which
   becomes a wrapper that sets the same three variables and escalates with the
   same two codes (BR10).
2. `workflow_finding_deferrals_json <repo> <pr> <head>` prints a JSON array
   with the newest valid deferral per finding, in the shape of
   `finding_deferrals` (P4). It returns 0 with `[]` when there is none and 1
   when anything needed cannot be read (BR8). Steps, in order:
   1. `workflow_human_marker_candidates` with marker
      `reviewer-finding-deferral:v1` and mode `first-line-only`. This already
      checks the head, the reason, the human author and the optional `by`.
   2. Apply `local-finding-deferral.py forms`: keep candidates whose
      `platform` is `local-ai-reviewer`, whose `finding` matches
      `^lf-[0-9a-f]{16}$` and whose `follow_up` passes the form check below. With no candidate left, stop here without reading the timeline.
   3. Keep candidates whose comment id is in the occupancy set. No boundary
      means no valid deferral.
   4. Read each author's permission once with
      `workflow_human_marker_author_permission` in mode
      `fail-closed-except-404`. A 404 drops that author; any other failure
      returns 1.
   5. Per finding, keep the newest that is left. An older valid one is used
      when the newest is not valid (BR7, AC24).
3. `workflow_trusted_loop_history_json <repo> <pr>` prints the ledger of the
   newest loop summary written by the current login or by an author with write,
   maintain or admin permission. Returns 3 when the pull request has no loop
   summary, and 1 when comments cannot be read, no summary has a trusted author
   or the ledger is malformed. It reads comments with
   `gh_api_bounded --paginate --slurp`, the call shape the delegated gate and
   the audit trail already use.
4. `workflow_local_verdict_deferral_state <repo> <pr> <head> <payload>` picks
   one `local-ai-reviewer` record of that head: the newer of the latest
   completed verdict (`clean` or `needs_fixes`) and the latest human override
   (`skipped`, raw reason `human_override`). A later attempt without a verdict
   (waiting, failed, re-run) is passed over, so it cannot hide a verdict that
   depends on deferrals. The function applies the dependence rule (P4) and
   prints `{"state", "deferrals"}`:

   | State | Meaning |
   | --- | --- |
   | `independent` | No such record for this head, a human override, or a verdict that does not depend on deferrals. Today's checks alone decide |
   | `covered` | Every identifier that must be covered is deferrable and has a valid deferral now |
   | `uncovered` | At least one is not covered |
   | `unreadable` | The record is malformed, or function 2 returned 1 |

**Follow-up form** (BR6). Accepted: `#N`; `owner/repo#N`;
`https://github.com/owner/repo/issues/N` with an optional final slash; a
tracker identifier `^[A-Z][A-Z0-9]*-[1-9][0-9]*$`, the form the self-check
already accepts. `N` is a positive number without leading zeros. Rejected: the
pull request itself in any of the GitHub forms (repository compared without
case), pull request URLs, and anything else.

### P6: Resolving a verdict

`local-finding-deferral.py resolve` takes the findings of one verdict and the
valid deferrals and returns the applied and the remaining entries. It is the
only place that decides coverage: the loop (P7) and function 4 (P5) call it.
Entries that are not deferrable always remain (rows 6 and 7).

### P7: Where the loop applies deferrals

**Recorded verdict.** The latest `clean` or `needs_fixes` result of
`local-ai-reviewer` for the current head, read from the stored history plus the
current round. A later attempt that failed or timed out does not replace it,
which is the spec's definition.

`reviewer_loop_local_deferral_state` compares that verdict with the live
deferrals. The first state that fits, from top to bottom, is the answer:

| State | When |
| --- | --- |
| `none` | No recorded verdict, a verdict without findings, an unreadable record (P4), row 6, or evidence that changed or is unknown (fingerprint missing, not collectable or different) |
| `full` | Every finding of `blocking_findings` is covered |
| `withdrawn` | The record depends on deferrals and an identifier that must be covered no longer is, including when deferrals cannot be read |
| `partial` | The record is `needs_fixes` and some findings are covered |
| `none` | Anything else, such as a `needs_fixes` record without a valid deferral |

**Dispatch sites.** Both sites keep the human override first (BR20).

1. `run_platform_review`, `local-ai-reviewer` case: override, then reuse for
   `full` and `withdrawn`, then the reviewer. When the reviewer ran and
   returned `needs_fixes`, the valid deferrals are applied to its fresh output
   before it is returned. A fresh verdict also needs unchanged evidence.
2. `reviewer_loop_second_local_pass_before_ready_gate`: after the override and
   the history check, and before the failed-head decision, reuse for `full`
   and `withdrawn`. When the failed-head decision is `refuse` and the state is
   `partial`, the recorded verdict is replayed as `needs_fixes` with its
   deferrals listed, in place of the `failed_for_head` escalation (row 9, AC7).
   With no valid deferral, today's path is unchanged.

**Results of a reuse.** Nothing is dispatched and `DEFERRAL_REUSE=1` is
printed.

- `full`: `RESULT=clean`, `REASON=finding_deferral`, the recorded evidence
  fields and `REVIEWED_HEAD`. A clean result spends no cycle and is not subject
  to the caps (V8), so it also holds at the limit (AC11).
- `withdrawn` and `partial`: `RESULT=needs_fixes` with only the remaining
  findings. In the second pass they also record the failed head with the
  original fingerprint, so the next run meets the same rules as after any
  failed local review.

**A `needs_fixes` replay spends no cycle and is not turned into `escalate` at a
cap** (AC11, AC23). The caps bound reviews and fixes, and a replay runs neither.

- When the replay is the only reason the run needs fixes, the loop keeps
  `RESULT=needs_fixes` at either cap. When another reviewer also blocks, the
  caps apply as today. An unreadable count still escalates with
  `cycle_count_unavailable`, also for a replay.
- The history entry of such a run carries `deferral_replay: true`, and
  `reviewer_loop_history_entries_count` leaves it out of both counts. The key is
  written only when `local-ai-reviewer` did not run in the same invocation, so a
  real review is always counted.
- With `partial` at site 1 the reviewer runs, so that run is a real review and
  ends in `escalate` at a cap, as today. Only the replay of site 2 is exempt.
- This opens no endless loop: a fix is a new head, whose review is real, is
  counted and escalates at a cap.

`withdrawn` replays the verdict instead of running the reviewer because
deleting a deferral is not new evidence (BR12), and AC23 requires "needs
fixes". This also holds when the verdict was only partly deferred. The replay's
record lists the deferrals that are still valid, so later runs compare with
those.

**Rewritten output.** After deferrals are applied, `BLOCKING_COUNT` and the
`BLOCKING_<n>_*` keys describe only the remaining findings, renumbered. Totals,
the fixer input, contributing platforms and the small-findings rule all read
those keys, so a fresh verdict needs no other change (BR18, AC25).

**A replay is not a small-findings round.** That rule ends a run clean after
repeated review rounds, and a replay reviews nothing. A run whose
`local-ai-reviewer` result is a replay cannot trigger the stop, and its entry
records `small_findings_only: false`, so it ends the series. The loop's counter
and the self-check's own copy of the rule both read that field and need no
change. So a finding that is not deferred still blocks (AC7, BR14).

**Transport.** Both dispatch sites run in a subshell. Findings and applied
deferrals return to the parent through one private temporary file, because
`print_kv` redacts values and could alter JSON. If the file cannot be written
or read, the deferrals are not applied and the result stays `needs_fixes`.

**No stale reuse** (BR22). `reviewer_loop_platform_clean_for_head` answers the
new state `deferral_dependent` for a `clean` record that depends on deferrals or
is unreadable (P4). The
staging step replays only `clean_current`, so it never replays such a record.
`reviewer_loop_local_pass_required` maps the state to `deferral_recheck`, which
leads to dispatch site 2. An unreadable record has the state `none` there, so
the reviewer runs under the existing rules (row 3).

**Telemetry.** `reviewer_loop_local_latest_verdict` reports whether the record
depends on deferrals, and the missed-finding records treat such a verdict as
not clean: the reviewer did report the finding.

### P8: What counts as asking for a fresh review (BR13)

**Naming `local-ai-reviewer` for a run counts as asking for a fresh review.**
Protocol 93 already says that an explicit `--platform` selection "is an
instruction to run those reviewers", and the loop turns off reuse for it today
(V6). No product decision is needed: this plan applies the existing meaning to
deferrals.

| Invocation | Fresh review of `local-ai-reviewer`? |
| --- | --- |
| Ordinary run, reviewers taken from configuration | No. Deferrals are applied to the recorded verdict |
| `--platform` with a list that includes `local-ai-reviewer` | Yes |
| `--retry-local-review-head <current head>` | Yes |
| `--compare`, or `PR_REVIEW_LOOP_DISABLE_STAGE_SKIP=1`, when `local-ai-reviewer` is in the run | Yes. Both already mean "run it, do not reuse" |
| `--platform` that names only other reviewers | No. If the second local pass is reached, deferrals still apply |
| `--ready-phase` or `--phase-after-clean` | No. They choose the phase of a reviewer, and today they do not turn off reuse |

Rules for a fresh request:

- It is served once per run. After `local-ai-reviewer` has run, later steps of
  the same run resolve the new verdict and do not run it again.
- When the recorded verdict is `full` or `withdrawn`,
  `reviewer_loop_prepare_local_retry` treats every "Yes" row as
  `--retry-local-review-head` for the current head. The review then uses the
  existing reservation, which counts against both cycle limits and refuses when
  either is reached (AC27, row 2). Without this, the second local pass could
  refuse the request as `failed_for_head`, against BR13.
- **Not under an override.** When a valid human override covers the head,
  nothing is promoted: the override applies first, as today (row 1, AC18). An
  explicit `--retry-local-review-head` keeps its current behavior.
- `reviewer_loop_local_retry_allowed` needs a failed review of the head today. A
  head can lack one: a deferral posted before the first verdict makes that
  verdict `clean` at once. The function therefore also accepts a head whose
  recorded verdict depends on deferrals (P4), whatever the older entries of that
  head say. In the states `full` and `withdrawn`, only the two cycle limits and a
  history that cannot be read or written can refuse the request.
- The reservation exists only for a reviewer in the repository's configuration.
  When `--platform` names a `local-ai-reviewer` that is not configured, the
  review runs without a reservation, as today, and the cycle limits apply to its
  result. The second local pass is not required in that case.
- In every other state the existing rules decide, including their refusals.
- When the explicit retry was already served in the draft phase, the second
  pass consumes the authorization for `deferral_recheck` as it does for
  `not_required`.

### P9: Publishing findings

`_post_review_summary` adds one block for the recorded verdict of the current
head, whether or not a deferral exists (BR26):

- **Blocking findings from local-ai-reviewer**: identifier, location, whether
  it can be deferred and why not, and the text.
- **Deferred by human decision**: the same fields plus author, reason,
  follow-up and comment link. Present only when a deferral is applied.

With a valid human override, the first section is still published when the head
has a recorded verdict, because BR26 has no exception. Only "Deferred by human
decision" is absent, since deferrals are not consulted. The result is the same
as today (AC18).

**Redaction first** (BR27). Finding text arrives already redacted. The
deferral's `reason` and `follow_up` do not, so they go through
`workflow_redact_text` when the record is built, before the ledger and before
any encoding: once encoded, a secret would no longer match the patterns.

**Inert text** (BR27). Every published value is written with all characters
outside `A-Z a-z 0-9`, space, comma, period and line break as numeric HTML
entities. HTML and GitHub Flavored Markdown both define these references as the
character itself, shown as text and never read as markup
([GFM, entity and numeric character references](https://github.github.com/gfm/#entity-and-numeric-character-references)).
Text goes inside `<pre>`. Every other published value, including the author,
reason and follow-up, goes inside `<code>`, where GitHub does not turn a name
into a mention. Links are the one exception, see below. `<pre>` always starts a
line after a blank line, also inside `<details>`: Markdown then reads everything
up to `</pre>` as one HTML block, so a blank line in the text does not end it.
Reasons:

- No marker, closing tag, code fence or mention exists in the raw comment.
- The completion guard searches the **whole** comment for `Result: clean`. A
  finding that quotes that phrase would turn a failing summary green today; the
  encoded form does not match (V5).
- The self-check also searches for the phrase "No blocking PR feedback", which
  has only letters and spaces. The encoder writes its first letter as an entity
  whenever the phrase appears, in any case.

**Links** (AC2). The link to a deferral's comment, and the link to the summary
that first published a cut text, are clickable. They are never copied from a
comment. The loop builds `[comment](https://github.com/<repo>/pull/<pr>#issuecomment-<id>)`
from three values it checks first: its own repository
(`workflow_is_valid_github_repo_slug`), its own pull request number, and the
comment id from GitHub's response, which must be a positive integer. The visible
word is fixed. If a check fails for the link to a deferral's comment, that
deferral is not applied, because AC2 could not be met. If it fails for the link
to an earlier summary, only that link is left out. The follow-up stays inert text: it is a
value the human wrote, and a live reference would add a mention to another item.

A deferral's `reason` is also stored in the ledger as JSON, where entities
would not be decoded. There the colon or equals sign after the word "result" is
replaced by a space and the phrase above loses its first space, before the
record is built.

**Text recovery.** Each finding is preceded by a one-line comment
`<!-- reviewer-loop-finding:v1 {...} -->` with `id`, `path`, `line` and
`text_sha256`, every special character written as a JSON escape. A run that
reuses a verdict reads earlier summaries, decodes the text, and accepts it only
when the hashes match the identifier. A forged or edited summary therefore
cannot change what a human sees under an identifier. When no complete text
matches, the location is still shown and the summary says the text was cut,
with a link to the summary that first published it.

**Layout and size.**

- A text longer than 500 characters, counted before encoding, goes inside
  `<details>`.
- The block is inserted into the finished comment body, before the footer
  line, so its budget is what remains after the ledger is rendered. The limit
  is 65,000 bytes, the value the PR-Agent runtime already uses for comments
  (V7).
- When the texts do not fit, they are cut to one common length, the largest
  that fits. Each cut says how many characters are missing. Identifiers and
  locations are never cut.
- If identifiers and locations alone do not fit, the comment is not shortened
  further. The write fails and the loop reports `ledger_persist_failed`, as
  today for any summary that cannot be written.

### P10: Deferral comments are not review evidence (BR12, BR25)

Only what is really a deferral leaves the evidence fingerprint. Each comment is
classified when the evidence is collected:

| Comment | In the fingerprint |
| --- | --- |
| Not a well-formed deferral: marker not on the first line, payload that fails a form check, or an author who is a bot or does not match `by` | Yes, the whole comment, as today |
| Well-formed deferral with nothing after the marker line | No |
| Well-formed deferral with text after it, author has write permission now | No. BR2 allows that text as part of the deferral |
| Well-formed deferral with text after it, author has no write permission | Only the text after the marker line, as an ordinary comment |

- **Well-formed** means the form checks of P5.2, steps 1 and 2, with any full
  head SHA. A deferral for an earlier head is still a deferral, so deleting an
  old one does not cause a review. "Nothing after the marker line" means only
  white space.
- **One implementation of the form checks.** The marker reader and the evidence
  collector both call `workflow_human_marker_parse` (P5) and then
  `local-finding-deferral.py forms`, so they cannot disagree.
- **Where.** `workflow_collect_review_evidence` adds the result to each such
  comment before it calls `snapshot`. It reads a permission only for the last
  two rows, once per author, in mode `fail-closed-except-404`. A 404 means "no
  write permission", so an outsider cannot block the evidence. Any other failure
  makes the evidence unavailable, which the loop and readiness already treat as
  changed (BR8, BR25).
- **Last row.** The stored record holds only the text after the marker line and
  the fixed revision value `deferral-text` in place of `updated_at`. An edit of
  the marker line alone therefore changes nothing, and a second `snapshot()` of
  the stored context, which `verify` and `differences` run, gives the same hash.
  `verify` rejects a request or a source whose revision is that value, so this
  comment is never proof. GitHub's own revisions are timestamps and cannot equal
  it.
- **Lost permission.** When the author of a deferral with text after it loses
  write access, the text becomes an ordinary comment. The evidence has changed,
  so the next run reviews the head again. This is the safe direction, and BR12
  covers only posting, editing and deleting.
- **A mistyped deferral** is an ordinary comment until it is corrected. If it is
  corrected or deleted before the next run, the fingerprint is again the one of
  the recorded verdict and no review is needed.
- The reviewer still receives every comment as context.

### P11: Gates outside the loop (BR21)

Each gate calls function 4 of P5 and never trusts its caller for this.

**The state only adds a refusal; it never replaces the check of the recorded
result.** `covered` means that the deferrals the record depends on are valid. A
`needs_fixes` record with one of two findings deferred is `covered` and still
blocks, because the gate then applies today's rules to its result.

| Gate | `independent` | `covered` | `uncovered` or `unreadable` |
| --- | --- | --- | --- |
| Readiness labels, ledger adapter | As today | Today's checks decide: only a `clean` result on this head with an unchanged fingerprint passes | `reviewer-evidence-unreadable`, the refusal a `needs_fixes` verdict gets today |
| Self-check, `pull_request.local_reviewer_head` | As today | Today's checks decide: `verified` for a `clean` record, or for a `needs_fixes` record that `small_findings_completion_evidence` accepts. The row names the deferred findings | `discrepancy` for `uncovered`, `unavailable_required` for `unreadable` |
| Delegated gate | As today | As today | A reason that starts with "reviewer blocking", which the gate already maps to `fix_required` |

- Readiness re-runs its adapter just before it writes a label, so a deferral
  removed in between is caught.
- The self-check evaluates the state before its small-findings exception, so
  that exception cannot hide a withdrawn deferral.
- The delegated gate takes the repository from its input and falls back to
  `repo_slug`, as its other live checks do.
- The delegated gate reads the ledger with function 3 of P5. No summary means
  `independent`: nothing in the loop's record depends on a deferral. Unreadable
  comments, only untrusted summaries, or a summary with no valid head in the
  gate's input mean `unreadable`.
- Risk, checkpoints and merge authority are not read or changed (BR23, AC26).

### P12: Follow-ups in the self-check (BR24)

For the current head, each applied deferral adds one `followup.*` row, handled
as `deferred`, without the caller passing `--followup`.

| Form | State read | Not closed by this pull request |
| --- | --- | --- |
| `#N` | Tracker repository, as `--followup N=deferred` | Existing scan |
| `owner/repo#N`, issue URL | `gh issue view N --repo owner/repo` | Scan for that repository: qualified form, URL form, and `#N` when it is the pull request's own repository |
| `ENG-123` | Existing `--followup-observed-state` | Existing scan |

- For `#N`, the URL form of the tracker repository is also searched.
- A form that resolves to an issue already in `--followup` gives one row. If
  the caller declared it `fixed`, the row is a `discrepancy`.
- An unreadable state is `unavailable_required`.

### P13: Disposition comment (AC17)

`run-epic-audit-trail.sh` keeps rendering only from its input, because merge
sessions compare the exact body.

- New input key `finding_deferrals`, rendered as "Deferred Reviewer Findings"
  with finding, author, reason, follow-up and the link to the comment. It is
  added to
  `PR_DISPOSITION_KNOWN_KEYS`. The section is absent when the array is empty.
- The section uses the encoder and the links of P9, so a reason cannot mention
  anyone or break the table there either (BR27).
- New read-only command `finding-deferrals --pr <n>` prints the array from the
  trusted ledger, for the caller to include.
- `apply-pr-disposition` reads the same array and stops with an error when the
  input omits an applied deferral, adds one, or differs in any field. A caller
  cannot leave one out or change who decided and why.

### P14: Matrix rows and who decides them

| Row | Decided by | Proof |
| --- | --- | --- |
| 1 | Override first at both sites (P7) | AC18 cases |
| 2 | P8 | AC27 cases |
| 3 | State `none`; existing rules | AC9 cases |
| 4 | State `none`; existing rules (`evidence_changed`, `review_inputs_changed`) | AC28 cases |
| 5 | State `none`; existing clean path | Existing suites, unedited |
| 6 | Count check (P3) | AC22 cases |
| 7 | Deferrable flag (P3), state `partial` | AC10 cases |
| 8 | State `full` | AC1, AC11 cases |
| 9 | State `partial` | AC7 cases |
| 10 | State `none`, or `withdrawn` when an applied deferral stops being valid | AC3 to AC6, AC8, AC23 cases |

### P15: Literal changelog fragment

File `changelog.d/2344.added.human-finding-deferral.md`:

```markdown
- **Human deferral of a blocking local reviewer finding** (#2344): a maintainer can defer one `local-ai-reviewer` finding on one head to a follow-up item with a `reviewer-finding-deferral:v1` comment. The loop then finishes clean without a new review, and readiness, the completion self-check and the delegated gate check the deferral again. The loop summary now publishes the text of every blocking `local-ai-reviewer` finding.
```

### P16: Planted violations

Each plant is applied to the real script, the named case must fail, and the
script is restored before the next plant.

| Plant | Case that must fail |
| --- | --- |
| Skip the occupancy filter (P5.2, step 3) | Deferral posted before the head returned |
| Return `[]` with success on a failed permission read | Unreadable permission |
| Treat `unknown_origin` as deferrable | Missing origin |
| Compare only the listed count with the entries | Reported count differs |
| Answer `clean_current` for a dependent record | Deferral removed after a clean result |
| Drop the fingerprint comparison in the state function | Description edited |
| Consult deferrals before the override | Override with deferrals |
| Leave `:` unencoded | Finding quotes `Result: clean` |
| Skip the hash check on recovered text | Forged earlier summary |
| Test the stripped body in the form check | Marker after a blank line |
| Exclude any comment whose first line looks like the marker | Feedback behind a malformed marker is edited |
| Exclude the text without reading the permission | Feedback behind an unauthorized marker is edited |
| Return `independent` when comments cannot be read | Delegated gate, unreadable |
| Let `covered` pass without checking the recorded result | Readiness and self-check, two findings with one deferred |
| Store only the remaining findings on a replay | Second deferral added and first one removed |
| Require every finding of a `needs_fixes` record to be covered | Small-findings stop with one other finding deferred |
| Treat a human override record as unreadable | Override without deferrals, each gate |
| Read only the newest record of the head in P5.4 | Deferred clean result, failed attempt, deferral deleted |
| Test coverage before the evidence | Fully deferred verdict, description edited |
| Treat only `clean` records as withdrawn | Deferral removed from a partly deferred verdict |
| Let a replay trigger the small-findings stop | Two small findings, one deferred, ready phase |
| Require a failed review for a fresh request | Deferral posted before the first verdict |
| Promote a fresh request under an override | Override, full deferral and `--platform` at a cap |
| Drop the findings section under an override | Override with a recorded verdict |
| Apply the caps to a replay | Deferral removed at the cycle limit |
| Count the replay's history entry | Deferral removed, counts before and after |
| Write the comment link as inert text | Deferral section has a working link |
| Take the link from the marker or the comment body | Hostile URL in the reason and the follow-up |
| Skip redaction of the deferral's fields | Secret in the reason |
| Remove the promotion of a fresh request (P8) | `--platform` on a deferred head in a ready-phase repository |

### P17: Interpretations for the reviewer

These follow the spec but are choices of this plan:

1. BR13: P8.
2. Text after a valid deferral belongs to it; the same text from someone
   without write access is an ordinary comment: P10.
3. A clean result reached through the small-findings stop also depends on the
   deferrals it applied: P4.
4. AC7 and AC23 at a cycle limit: a replay reports "needs fixes". A run that
   reviews the head again follows the existing limits, as BR14 says: P7.
5. PR-Agent's own verification step keeps its result (BR19). It refuses a head
   whose local review failed, and only the existing explicit retry changes that.
   It treats a `clean` record that depends on deferrals the same way, through
   the new field of `reviewer_loop_local_latest_verdict`. Otherwise a second run
   would call the reviewer directly and break BR13.

---

## Verification Log

All rows at `9fc8d6b5` (`origin/develop`), 2026-12-23T14:45Z. The code was first
read at `c97816fc`; `git diff --stat c97816fc 9fc8d6b5` lists only
`changelog.d/2358.fixed.identical-text-writer-barrier.md` and
`tests/test-model-used-section.sh`. `S` is `scripts/development-workflow`.

| # | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Spec merged | `gh pr view 2360 --json state,baseRefName,mergeCommit` | `MERGED`, `develop`, `c97816fc` |
| V2 | Template fit | `grep -n -A6 '^template:' .ai-dev-workflow.yaml`; `grep -n 'development-workflow/$' sync-manifest.yaml` | `is_template: true`; the scripts directory is synced as a whole (line 109) |
| V3 | Repository mode | `grep -nE '^mode:' .ai-dev-workflow.yaml` | No match |
| V4 | New names are free | `git grep -n -E 'finding-deferral\|finding_deferral\|workflow_finding_deferrals\|workflow_pr_head_occupancy\|workflow_trusted_loop_history\|BLOCKING_.*_ORIGIN\|local-finding-deferral' -- scripts docs changelog.d .github ':!docs/specs'` | No match |
| V5 | Guard phrase risk | The `grep -Eiq` of `summarize_reviewer_loop_result` in `.github/workflows/pr-policy.yml`, run on a `needs_fixes` body that quotes the phrase | `Result: clean` matches; `Result&#58; clean` does not |
| V6 | Meaning of `--platform` | Protocol 93, "Per-head reviewer staging (#1692)"; `reviewer_loop_stage_skip_resolve` in `S/pr-review-loop.sh` | "an explicit selection is an instruction to run those reviewers"; the function disables reuse for environment, compare, explicit retry and explicit selection |
| V7 | Comment size | `reviewer-loop-history.py` `reconcile`; `git grep -n 'limit=65000' -- S/tests/test_pr_agent_runtime.py` | Every summary carries the union of all entries; the PR-Agent runtime fits comments to 65,000 |
| V8 | Clean at the cap | Read of `reviewer_loop_cap_exceeded` and `reviewer_loop_history_entries_count` in `S/pr-review-loop.sh` | Caps apply to `needs_fixes`, `needs_rerun` and waiting results only |
| V9 | Dispatch sites | `git grep -n 'run_platform_review "' -- S ':!S/tests'` | `pr-review-loop.sh:12222` (second pass) and `:16748` (platform loop) |
| V10 | Direct reviewer calls | `git grep -n 'run_local_ai_reviewer_review' -- S ':!S/tests'` | Defined at `pr-review-loop.sh:5194`; called at `:9586` (`run_platform_review`) and `:6512` (PR-Agent verification) |
| V11 | Readers of recorded verdicts | `git grep -n 'reviewer_loop_platform_clean_for_head "\|reviewer_loop_local_latest_verdict "\|reviewer_loop_local_pass_required "' -- S/pr-review-loop.sh` | Lines 6500, 11393, 11700, 11714, 11847, 12125, 12879 |
| V12 | Ledger readers | `git grep -n 'platform_results' -- S .github ':!S/tests'` | `apply-readiness-labels.sh`, `item-completion-self-check.sh`, `pr-review-loop.sh`, `reviewer-effectiveness-report.sh`, `workflow-lib.sh` |
| V13 | Occupancy reader | `git grep -n 'codex_current_occupancy_comment_ids' -- S ':!S/tests'` | Defined at `apply-readiness-labels.sh:1470`; called at 920, 983, 1572 and 1753 |
| V14 | Same-surface open work | `gh pr list --state open`; `gh issue view` 2264, 2116, 2276, 1752; `git ls-remote origin 'refs/heads/*2264*' 'refs/heads/*1752*'` | No open pull requests; 2264 and 1752 open, 2116 and 2276 closed; no branches for 2264 or 1752 |
| V15 | Evidence fingerprint users | `git grep -n 'workflow_collect_review_evidence' -- S ':!S/tests'` | One implementation (`workflow-lib.sh:54`); callers in readiness, the reviewer script, the loop and the library |
| V16 | Gate and audit comment reads | Read of `find_marker_comment_id` and of the `gh` stub in `S/tests/test-run-epic-delegated-gate.sh` | Both use `--paginate --slurp repos/<r>/issues/<n>/comments?per_page=100`; the stub answers `[[]]` for pull request 42 |
| V17 | Redaction is stable | `workflow_redact_text` applied twice to a synthetic line with an `lf-` identifier, a location and fake secrets | Second pass equals the first; the identifier is kept |
| V18 | Design opt-in | `workflow_design_opt_in` | `not_opted_in` |
| V19 | Suite selection | `select-test-suites.sh --changed-files -` with `workflow-lib.sh` | Triggers the full run |
| V20 | Readers of the loop summary | `git grep -n -E 'Reviewer Loop Summary\|No blocking PR feedback' -- S .github ':!S/tests'` | Readers: `pr-policy.yml:106`, `apply-readiness-labels.sh:1323`, `item-completion-self-check.sh:481` and `:919`, `pr-review-loop.sh:14063`, `review-evidence-context.py:20`, `reviewer-loop-history.py:8`, `workflow-lib.sh:5978`, `workflow-next-action.sh:473` and `:565`; the other matches are writers, comments and help text |
| V21 | Callers of the delegated gate and the audit trail | `git grep -n -E 'run-epic-delegated-gate\.sh\|run-epic-audit-trail\.sh' -- S .github ':!S/tests'`; the same names with `git grep -ln` in `docs/workflow .claude .agents .cursor .codex` | In scripts: only help text, comments, the risk path list and `run-epic-audit-trail.sh:811`, which runs itself. In documents: protocols 91, 93, 94 and 95, `guardrails-enforcement.md` and the run-epic, run-items and orchestrator commands |
| V22 | Callers of the marker reader | `git grep -n 'workflow_human_marker_candidates' -- S ':!S/tests'` | Defined at `workflow-lib.sh:6044`; called at `:6162` (override) and `:6200` (waiver) |
| V23 | Callers of the count, small-findings and retry functions; documents that describe the cap | `git grep -n 'reviewer_loop_history_entries_count\|reviewer_loop_cap_exceeded\|reviewer_loop_local_retry_allowed\|reviewer_loop_small_findings_prior_consecutive_count' -- S ':!S/tests'`; `git grep -n -i 'max_cycles\|maximum cycle count' -- docs/workflow .claude .agents .cursor .codex` | Calls in `pr-review-loop.sh` only: 13465, 15289, 15297, 15376, 16210, 17778 and 17782. The rule is stated in Protocol 91 (Step 7) and Protocol 93 (item 3, "Maximum cycle count"); the other matches refer to it |

---

## Factual Claim Evidence

**Rule 5: consumers of changed units.**

| Changed unit | Consumer | Outcome after the change |
| --- | --- | --- |
| Adapter keys (P2) | `run_platform_review` | Used by P7 |
| same | PR-Agent verification (`:6512`) | Reads `RESULT` and evidence keys; the new keys are ignored |
| `reviewer_loop_platform_clean_for_head` | Staging step (`:11847`) | Replays only `clean_current`; the new state dispatches to `run_platform_review`, which rechecks |
| same | `reviewer_loop_local_pass_required` (`:11714`) | New value `deferral_recheck`; every other answer unchanged |
| `reviewer_loop_local_latest_verdict` | `:6500` PR-Agent verification | Refuses a dependent `clean` as it refuses `needs_fixes` (P17) |
| same | `:11393` retention | Reached only for `not_required`, which a dependent record never gives |
| same | `:12879` missed findings | Uses the new field (P7, Telemetry) |
| `run_platform_review` output | Expensive reviewer gate | Peer evidence `clean` with reason `finding_deferral` passes the unchanged clean check |
| same | Final evidence guard | Compares the original fingerprint with the current one; equal, because deferrals are not in it (P10) |
| Ledger keys (P4) | `reviewer-effectiveness-report.sh`, `workflow_review_evidence_ledger_proof` | Read other platforms' records; unchanged |
| `reviewer_loop_history_entries_count` (P7, V23) | Retry reservation (`:15289`), `reviewer_loop_resolve_cycle_counts` (`:15376`), release summary (`:16210`) | The first two see counts without replays; the third reads only whether the history is available. Entries without the new key count as today |
| Cap branch (`:17769-17786`) | The run's result, the compare metrics row and the summary, all after it | Order and conditions stay; one earlier condition is added for a replay, so the cycles suite's source check passes unedited |
| `small_findings_only` of a replay's entry (P7) | `reviewer_loop_small_findings_prior_consecutive_count` (V23) and `small_findings_completion_evidence` (`item-completion-self-check.sh:978`) | Both read `false` as the end of the series, so they agree; neither changes |
| `reviewer_loop_local_retry_allowed` (V23) | Retry reservation (`:15297`) | Also accepts a dependent record; every other answer unchanged |
| Loop summary (V20) | Completion guard in `pr-policy.yml` | Reads the result line and the last entry's head; unchanged, and P9 keeps findings out of its search |
| same | `item-completion-self-check.sh:481`, `:919` | Same as the guard, for its three phrases |
| same | `apply-readiness-labels.sh:1323`, `workflow-lib.sh:5978`, `pr-review-loop.sh:14063` | Select the summary by its heading and read only the history block, whose format is unchanged |
| same | `reviewer-loop-history.py:8` | Joins history blocks; the new block has no JSON fence |
| same | `review-evidence-context.py:20` | Excludes the comment by its heading, so findings text is never evidence |
| same | `workflow-next-action.sh:473`, `:565` | Only asks whether a summary exists |
| Occupancy reader (P5.1) | The four calls in V13 | Same variables and the same two escalation codes |
| Evidence collection (P10) | Every fingerprint user in V15 | Same fingerprint for any pull request without a deferral marker |
| Stored context (P10) | `verify` and `differences` in `review-evidence-context.py` | Both rebuild the snapshot from the stored records and get the same hash; `verify` also rejects the `deferral-text` revision |
| `workflow_human_marker_candidates` (P5) | Override and waiver readers in `workflow-lib.sh` (V22) | Same candidates; only the parsing moved |
| Delegated gate (V21) | Protocols 91, 93, 94 and 95 and the run commands; no other script runs it | Same output shape; one possible extra reason |
| Audit trail (V21) | Protocols 94 and 95 and the run commands; itself, through a merge session | Same body when there is no deferral |

**Rule 6: scoped obligations.**

- S1: existing assertions stay unedited in the human-override, waiver,
  staged-gates, expensive-gate and cycles suites. Added cases go in new suites
  or new blocks. Checked in step 9 with `git diff --numstat`.
- S2: a plant is never committed. Checked in step 9 with `git status --short`.
- S3: the operational assumptions below are checked again before the first
  edit. Checked in step 1.

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Approved base | `develop` | Run handoff and V1 | 2026-12-23T14:45Z, `9fc8d6b5` | This item's branches | `Verified` |
| Artifact owner | This repository | V3 | 2026-12-23T14:45Z, `9fc8d6b5` | This item only | `Verified` |
| Marker helpers and readiness gate not being changed elsewhere | State at `9fc8d6b5` | V14 | 2026-12-23T14:45Z, `9fc8d6b5` | Open pull requests; branches for 2264 and 1752 | `Verified` |

---

## Layer-by-Layer Changes

### Shared library and helper

- [ ] `local-finding-deferral.py`: commands `build` (P3), `forms` (P5,
  P10), `resolve` (P6), `insert` and `recover` (P9). Input through files or standard input, never
  arguments, because texts can be long. (AC2, AC5, AC10, AC12, AC15, AC16, AC22)
- [ ] `workflow-lib.sh`: the functions of P5, with the validity rules in the
  header comment. (AC3 to AC6, AC8, AC24)
- [ ] `review-evidence-context.py` and `workflow_collect_review_evidence`: P10.
  (AC11, AC28)
- [ ] `validate-workflow-hub-skeletons.py`: register the helper (P1).

### Reviewer and loop

- [ ] `local-ai-reviewer.sh`: origin key (P2). (AC10)
- [ ] `pr-review-loop.sh`, adapter: forward origin and counts (P2). (AC22)
- [ ] `pr-review-loop.sh`, record: ledger keys (P4). (AC2)
- [ ] `pr-review-loop.sh`, resolution at both sites (P7). (AC1, AC7, AC9, AC11,
  AC13, AC18, AC23, AC25)
- [ ] `pr-review-loop.sh`, fresh request (P8). (AC27)
- [ ] `pr-review-loop.sh`, summary block (P9). (AC2, AC15, AC16)

### Gates and audit

- [ ] `apply-readiness-labels.sh`: occupancy wrapper and recheck (P5, P11).
  (AC14, AC21, AC28)
- [ ] `item-completion-self-check.sh`: recheck and follow-ups (P11, P12).
  (AC14, AC17, AC21)
- [ ] `run-epic-delegated-gate.sh`: recheck (P11). (AC14, AC21, AC26)
- [ ] `run-epic-audit-trail.sh`: P13. (AC17)

New Bash uses the forms that work in the macOS system Bash, as the existing
scripts do, and comments carry no review-round references.

---

## Testing Strategy

**Test types**: unit and integration suites with a synthetic `gh` on `PATH`.
No test uses the network or posts a marker.

| Suite | Coverage intent | AC |
| --- | --- | --- |
| `test-local-finding-deferral.sh` with `test-local-finding-deferral.py` (new) | Identifiers, deferrable flags, count checks, resolution, encoding, cut rule, text recovery, parser cases below | AC5, AC10, AC12, AC15, AC16, AC22 |
| `test-finding-deferral-markers.sh` (new) | Marker validity, follow-up forms, occupancy, permissions, newest wins with fallback, trusted ledger, the four states with every record of P4, an override without deferrals, and a failed attempt after a deferred clean result | AC3, AC4, AC5, AC6, AC8, AC24 |
| `test-pr-review-loop-finding-deferral.sh` (new, shared loop harness) | Reuse, partial, withdrawn and partial replays (`needs_fixes` below and at each cap, counts unchanged; `escalate` when another reviewer also blocks at a cap), a second deferral added while the first is removed, two small findings with one deferred in the ready phase, a deferral removed from a partly deferred verdict, a deferral posted before the first verdict and then a fresh request, a fresh request after an older `escalate` on the head, a fresh request under an override at a cap, findings published under an override, PR-Agent verification after a deferral, fresh request, caps, override, small findings, other blockers; each in a draft-phase and a ready-phase configuration where the paths differ | AC1, AC2, AC4, AC7, AC9, AC11, AC12, AC13, AC18, AC23, AC25, AC27, AC28 |
| `test-local-ai-reviewer.sh` (added cases) | Origin of reviewer and framework entries; a finding that tries to forge the key | AC10 |
| `test-review-evidence-context.sh` (added cases, stubbed `gh`; the wrapper also declares `workflow-lib.sh` and `local-finding-deferral.py` in `# covers:`) | Each row of P10: a deferral posted, edited and deleted, with and without text after it, keeps the fingerprint; feedback behind a malformed, bot or unauthorized marker changes it when posted or edited; a corrected typo restores it; an author with 404 does not block the evidence, any other failed permission read does. In `test-review-evidence-context.py`: a second snapshot keeps the hash, and `verify` rejects the marker comment as proof | AC11, AC28 |
| `test-apply-readiness-labels.sh` (added block) | Covered and clean passes; two findings with one deferred, removed, permission lost, unreadable and edited description refuse | AC14, AC21, AC28 |
| `test-item-completion-self-check.sh` (added cases) | The four states; two findings with one deferred is not verified; a small-findings stop with one other finding deferred is verified, and is a discrepancy once that deferral is removed; every follow-up form open, closed, closed by this pull request and unreadable | AC14, AC17, AC21 |
| `test-run-epic-delegated-gate.sh` (added cases) | The four states with a caller that reports clean; an override without deferrals; a failed attempt after a deferred clean result; pending checkpoint, risk and authority unchanged | AC14, AC21, AC26 |
| `test-private-source-authority.sh`, `test-private-source-consumers.sh`, `test-run-epic-risk-classifier.sh` (stub only) | They run the delegated gate, which now reads comments: their `gh` stub answers that read | AC21 |
| `test-run-epic-audit-trail.sh` (added cases) | Section rendered, with a hostile reason kept inert; omitted, added or altered deferral refused | AC17 |

The guard part of AC1 and AC23 runs the guard's own summary functions, taken
from `pr-policy.yml`, on the comment the loop suite produced. AC19 is a
documentation check in the runbook. AC20 is met by this table and P15.

Each new suite has `# covers:` headers for the files it exercises, so
`select-test-suites.sh` picks it up. All suites selected for the changed files
must pass (V19), together with `shellcheck`, `workflow-shell-guard-lint.py`,
`workflow-shell-snippet-lint.py --base-ref origin/develop` and
`select-test-suites.sh --report-gaps`.

**Proportionality (Gate B).** The tests will be larger than the change. The
feature lets a finding stop blocking, so its value is in the refusals, and each
one is a separate branch. Suite and case lists are indicative; a
coverage-equivalent set is fine if every row of P16 keeps a case that isolates
it.

**Smoke test runbook**: `docs/testing/workflow/2344-human-finding-deferral.smoke-test.md`

### Parser-risk addendum

Classification: applies. The change parses comment markers, reviewer output and
earlier summaries. No suppression directive is added.

| # | Input | Expected | Suite |
| --- | --- | --- | --- |
| E1 | Marker at the start; free text on later lines | Valid | markers |
| E2 | Spaces or tabs before the marker | Valid | markers |
| E3 | Blank line before the marker | Ignored, and it is evidence | markers, evidence |
| E4 | Text before the marker, or after ` -->` on the same line | Ignored | markers |
| E5 | Two markers on one line | Ignored | markers |
| E6 | `reviewer-finding-deferral:v2`, different case, two spaces after the name | Ignored | markers |
| E7 | Payload that is not an object, or is split over two lines | Ignored | markers |
| E8 | `finding` as `a.sh:12`, uppercase, 15 or 17 characters, a number, missing | Ignored | markers |
| E9 | `follow_up` as `#0`, `#012`, `123`, `o/r#`, a pull request URL, `eng-123`, a URL on another host, this pull request in each GitHub form | Ignored | markers |
| E10 | `reason` with `-->`, line breaks, `@name` or "Result: clean" | Valid; stored inert | markers, helper |
| E11 | Head shortened, uppercase or different | Ignored | markers |
| E12 | Text with a deferral marker, a ledger marker, a code fence, `</pre>`, `</details>`, `@name`, `#1`; a long text with a blank line followed by `1. item` | Published inert; ledger still parses | helper, loop |
| E13 | Text with "Result: clean", "RESULT=clean" or "No blocking PR feedback" | Guard and self-check still read "not clean" | helper, loop |
| E14 | Text of 500 and of 501 characters, each in ASCII and in non-ASCII | 500 open and 501 collapsed in both, because this limit counts characters; only the limit of the whole comment counts bytes | helper |
| E15 | Many long texts, and a nearly full comment | Common cut length; each cut stated; locations complete | helper |
| E16 | Two entries with the same location and text | Same identifier, both not deferrable | helper |
| E17 | Same text on another line; same location with one character changed | Different identifiers | helper |
| E18 | Path with a colon, a space or no value; line missing | Location round trip is exact | helper |
| E19 | Finding text that contains `BLOCKING_1_ORIGIN=reviewer` after a line break | Stays inside the text | reviewer |
| E20 | Earlier summary with altered text, altered location, or cut text | Text not reused; cut stated | helper |
| E21 | `reason` with a secret-shaped value | Redacted in the ledger, the summary and the disposition | markers, loop |
| E22 | Malformed marker with feedback on later lines, then the feedback is edited | Ordinary evidence both times | evidence |
| E23 | Well-formed marker with later text, from an author with write access, without it, and with a 404 | Text excluded; text kept as evidence in the other two | evidence |
| E24 | Valid deferral; `reason` or `follow_up` with another URL, `](`, or `javascript:`; comment id that is not a positive integer | One link, to the deferral's own comment; the rest inert; bad id gives no deferral | helper, loop |

### Concurrent-event-source addendum

Not applicable: no listener, timer or background process is added. A deferral
that changes while the loop runs is covered by the live checks in P11.

---

## Seed Data

None. Suites build their own synthetic comments, permissions and timelines.

---

## Documentation Updates

- [ ] `docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md`:
  new section "Human deferral of a local-ai-reviewer finding (#2344)" after the
  waiver section (#2276), with the marker, the validity rules, the decision
  matrix, the table of P8, the effect of removing a deferral, and the rule that
  agents never post or edit one, and the rollback steps. It says how the deferral relates to the
  override (#2116), the waiver (#2276) and the readiness-check exceptions
  proposed in #2264: separate decisions, none replaces another. Also update the
  second-pass reasons, "Per-head reviewer staging" and "Published evidence and
  verification". In the `--retry-local-review-head` paragraph, say that naming
  the reviewer on a fully deferred head uses the same reservation and spends a
  cycle. (AC19)
- [ ] Protocol 93 item 3, "Maximum cycle count", and the cap paragraph of
  Protocol 91 Step 7: a replay of a recorded verdict spends no cycle and keeps
  "needs fixes" at a cap.
- [ ] `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md`:
  the self-check adds follow-up rows by itself; an agent that meets a deferrable
  finding reports it and never posts the marker.
- [ ] `docs/workflow/development-workflow/protocols/95-run-epic-protocol.md`:
  the disposition key, the `finding-deferrals` command and the gate's reason.
- [ ] `docs/workflow/development-workflow/integrations/local-ai-reviewer.md`:
  `BLOCKING_<n>_ORIGIN` and the published findings.
- [ ] `scripts/development-workflow` help texts of the changed commands.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A path reuses a dependent clean result without checking | Low | High | One new state that no replay accepts (P7); planted proof |
| Finding text changes the guard's reading | Med | High | Encoding of every special character (P9); E12 and E13 run the real guard code |
| Summary exceeds the comment limit | Med | Med | No text in the ledger (P4); measured budget (P9) |
| Moving the occupancy reader changes #2276 | Low | High | Code moved unchanged; waiver and readiness suites unedited (S1) |
| Delegated gate refuses where the loop runs under a login without write access | Low | Med | Same trust rule readiness already applies; stated in Protocol 95 |
| GitHub renders the encoded text differently than the cited specification | Low | Med | Not observed at plan time. The runbook checks one real summary before the pull request is marked ready |

---

## Rollback

The change can be undone by reverting the implementation pull request. No data
is migrated.

- **Ledger keys and markers** stay in old comments. The earlier code ignores
  both, so nothing has to be cleaned.
- **Clean results that depend on a deferral** are the one risk: the earlier code
  reads such a record as an ordinary `clean`. While the deferral comment exists,
  the loop and readiness refuse it, because the comment then counts as evidence
  and the fingerprint differs. The self-check compares only the head and the
  delegated gate relies on its caller, so those two would accept it. If the
  deferral was deleted, all of them would.
- **Steps**, in Protocol 93: list the open pull requests whose latest ledger has
  the reason `finding_deferral` or a `finding_deferrals` entry, remove their
  readiness labels, revert, and run the loop on each with
  `--platform local-ai-reviewer`. None of them is merged until that run ends.
- **What cannot be undone**: a pull request merged with a deferral stays merged.
  Its follow-up item and the disposition comment keep the record.

---

## Implementation Order

1. Check the operational assumptions again. Confirm that
   `workflow_human_marker_candidates`, `workflow_human_marker_author_permission`
   and `workflow_reviewer_human_override_json` exist in `workflow-lib.sh` with
   the arguments P5 uses; if not, stop (Dependencies). Then run the suites of
   the files in P1 to get a green baseline.
2. Write `local-finding-deferral.py` with its suite, and register it in
   `validate-workflow-hub-skeletons.py`.
3. Move the occupancy reader to `workflow-lib.sh` and make the readiness
   function a wrapper. Confirm the waiver and readiness suites pass unedited.
4. Add the other functions of P5 and the marker suite; then P10 with its cases.
5. Add the origin key and the counts (P2) with their cases.
6. In `pr-review-loop.sh`: ledger keys (P4), resolution at both sites (P7),
   then the fresh request (P8), with the loop suite.
7. Add the summary block (P9). Confirm that E12 and E13 pass against the guard
   code.
8. Add the gates (P11), the follow-ups (P12) and the disposition (P13) with
   their cases.
9. Run the planted violations (P16), restore each one, and check S1 and S2.
10. Update the documents listed above.
11. Add the changelog fragment (P15).
12. Run the selected suites and lints, then the smoke runbook.
