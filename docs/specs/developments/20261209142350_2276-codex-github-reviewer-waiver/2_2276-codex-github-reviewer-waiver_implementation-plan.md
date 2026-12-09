# Readiness: head-bound human waiver for a codex-github reviewer that never ran — Implementation Plan

**Spec**: [1_2276-codex-github-reviewer-waiver_specs.md](1_2276-codex-github-reviewer-waiver_specs.md)
**Smoke test runbook**: [2276-codex-github-reviewer-waiver.smoke-test.md](../../../testing/workflow/2276-codex-github-reviewer-waiver.smoke-test.md)

---

## Summary

**Approach**: Port Ronda commit `5f752365` (Ronda #193 / PR #200) into the
template's readiness gate. The marker rules that the #2116 override already
applies move into shared helpers in `workflow-lib.sh` (P2); the override and
the new waiver become thin wrappers that pass their own first-line and
permission-failure modes, so the override's behavior and tests stay unchanged
(AC11). `apply-readiness-labels.sh` gains the fail-closed occupancy-timeline
parse (P4), a waiver block in `comment_only_reviewer_verdict` that follows the
spec's first-match matrix (P7), per-platform waiver state (P8) and the new
verdict fields (P9). Ronda's waiver suite is ported as a new suite, extended
with the shared-helper, JSON-verdict and BR6 cases the spec adds (Testing
Strategy). Protocol 93 gains a waiver section and a changelog fragment is
added (P12, P13). Protocol 91 is not edited (AC12 names Protocol 93 only).

**Estimated complexity**: M

**Rationale**: the Ronda change is small enough to port hunk by hunk (size:
V31), and the template's base for every touched function is byte-identical or
close to Ronda's pre-change base (P10, V4 to V9), so most hunks port as-is.
The extra
work is the shared-helper extraction (P2) with its equivalence proof against
the unchanged override suites, the JSON verdict adaptation (the template lacks
Ronda's #197 fields), the new BR6 cases, and the planted-violation proofs
(P14). No workflow, configuration or policy file changes.

**Dependencies**: None. The spec is merged on `develop` (V1). #2264 (open,
no branch or PR) and #2251 (open) have no ordering dependency with this item
(spec D6, V24): #2264 later reuses the shared helpers from P2; #2251 touches
the reviewer loop's retry escalations, not this gate.

**Template-Fit Check (Protocol 02 Step 0)**: passed (V2). The change is to the
template's own shell/jq/`gh` workflow tooling and is stack-agnostic. Consumer
sync impact is the spec's "Template-Fit Check and Consumer Sync Impact"
section; the plan adds no further consumer-visible delta (P11 item 9).

**Repository mode**: no repository `mode` key in `.ai-dev-workflow.yaml`
(V3), so `single_repo`; this repository owns the plan.

**Workflow/configuration edits**: none. No `.github/workflows/*`,
`.ai-dev-workflow.yaml`, checkpoint policy, sync manifest or reviewer
configuration change is needed (P1, V17, V27).

---

## Plan decisions

Each decision is stated here once; every other section refers to it by label.

- **P1 — Files.**

  | Path | Change |
  | --- | --- |
  | `scripts/development-workflow/workflow-lib.sh` | Shared marker helpers (P2); `workflow_reviewer_human_override_json` rewritten as a wrapper with unchanged signature and output (P2); new `workflow_reviewer_waiver_json` (P3) |
  | `scripts/development-workflow/apply-readiness-labels.sh` | Usage text, waiver state, notice-scan bound, `waiver_in_current_occupancy`, waiver block, occupancy parse, verdict fields, reviewer report (P4 to P10) |
  | `scripts/development-workflow/tests/lib/readiness-label-fixture.sh` | Two stub changes from Ronda: `MOCK_OCC_TIMELINE_RAW` verbatim response and `MOCK_OCC_HEAD_OID` head oid (P10 row H10) |
  | `scripts/development-workflow/tests/test-reviewer-waiver.sh` | New suite: Ronda's suite ported plus the added areas (Testing Strategy) |
  | `scripts/development-workflow/tests/test-apply-readiness-labels.sh` | Ronda's two AC8 cases, added only (P10 row H11) |
  | `docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md` | New section after the #2116 section (P13) |
  | `changelog.d/2276.added.codex-github-reviewer-waiver.md` | Fragment (P12) |
  | `docs/testing/workflow/2276-codex-github-reviewer-waiver.smoke-test.md` | Smoke runbook (this plan stage) |

  No other file changes. `test-pr-review-loop-human-override.sh` and
  `test-item-completion-self-check.sh` are not edited (AC11, Rule 6 record
  S2).

- **P2 — Shared marker rules (D5, AC11).** Three new functions in
  `workflow-lib.sh`, placed directly above `workflow_reviewer_human_override_json`
  (its header comment starts at line 5258 and the function at 5278, V10).
  They hold every rule the two markers share; each
  marker keeps its outcome through two mode parameters.

  1. `workflow_human_marker_candidates <repo> <pr> <head> <marker> <first_line_mode>`
     - Validates: non-empty `repo`; `pr` matches `^[1-9][0-9]*$`; `head`
       matches `^[0-9a-f]{40}$`; `marker` matches
       `^[a-z][a-z0-9-]*:v[1-9][0-9]*$` (so the name is safe to splice into
       the regex); `first_line_mode` is `allow-leading-blank-lines` (regex
       lead `[ \t\r\n]*`) or `first-line-only` (lead `[ \t]*`). Anything
       else returns 1 with no `gh` call.
     - Reads `gh api "repos/$repo/issues/$pr/comments" --paginate --slurp`
       (the exact argv the override uses today, so the existing synthetic
       `gh` stubs keep matching) under `pipefail` in a subshell.
     - Applies, in one jq program, the rules lifted unchanged from today's
       override (V10): the marker `<!-- <marker> {json} -->` at the comment
       start after the mode's lead, followed only by spaces/tabs and a
       newline, CRLF or end of body; the payload parses to a JSON object;
       `payload.head == head`; `payload.reason` is a string that is non-empty
       after trimming; `user.type == "User"` with a non-empty login;
       `(payload.by // login) | tostring == login`; the reason is trimmed,
       flattened (`[\r\n\t]+` to one space), `<` and `>` become `‹` and `›`,
       backticks become `'`, and it is cut to 500 characters.
     - Prints one compact JSON object per candidate, newest first
       (`sort_by(.created_at) | reverse`, as today):
       `{head, by, reason, comment_id, comment_url, created_at, payload}`.
       Returns 1 on a failed or unparseable read; an empty read prints
       nothing and returns 0. The read and jq output are captured into a
       variable first (`out="$(set -o pipefail; gh ... | jq ...)" || return 1`,
       today's shape), and printed only after that succeeds, so a failed read
       prints nothing. Each wrapper likewise captures helper 1's output with
       `|| return 1` before filtering it, and never pipes helper 1 straight
       into helper 3, so no candidate from a failed read reaches a permission
       check (BR8).
  2. `workflow_human_marker_author_permission <repo> <login> <permission_failure_mode>`
     - Reads `gh api "repos/$repo/collaborators/$login/permission" --jq '.permission // ""'`
       (today's argv).
     - Return contract: 0 and prints the permission string; 1 when the
       author is dropped; 2 when the caller must fail closed.
     - `skip-author` (override): any failed read returns 1, with stderr
       discarded as today and no temporary file.
     - `fail-closed-except-404` (waiver, and #2264 later): stderr is
       captured to a `mktemp` file; a failure whose stderr contains
       `HTTP 404` returns 1, any other failure (or a failed `mktemp`)
       returns 2. The file is removed with `rm -f` on every path.
  3. `workflow_human_marker_newest_authorized <repo> <permission_failure_mode>`
     - Reads candidate lines on stdin (newest first) and prints the first
       whose author's permission is `admin`, `maintain` or `write`, then
       returns 0. Returns 1 when none qualifies, when helper 2 returns 2,
       or, in `fail-closed-except-404` mode only, when a candidate's `by`
       cannot be read (in `skip-author` mode that candidate is skipped, as
       today).

  Wrappers (signatures unchanged or as Ronda):

  - `workflow_reviewer_human_override_json <repo> <pr> <head> <platform>`:
    keeps its current argument checks and `platform = local-ai-reviewer`
    gate, then candidates with `reviewer-loop-human-override:v1` and
    `allow-leading-blank-lines`, filters
    `(.payload.platform // "") == $platform` and reshapes to
    `{platform: $platform, head, by, reason, comment_id, comment_url, created_at}`
    (today's key order, so output is byte-identical), then
    `workflow_human_marker_newest_authorized "$repo" skip-author`.
  - `workflow_reviewer_waiver_json` is P3.

  #2264 can reuse helpers 1 and 2 directly (its exception returns every valid
  marker, so it loops over helper 2 itself); that reuse is out of scope here.

- **P3 — Waiver wrapper.** `workflow_reviewer_waiver_json <repo> <pr> <head> <platform>`
  (Ronda's signature): same argument checks as the override, `platform` must
  be `codex-github`, candidates with `reviewer-waiver:v1` and
  `first-line-only`, the same platform filter and reshape as P2, then
  `workflow_human_marker_newest_authorized "$repo" fail-closed-except-404`.
  Prints `{platform, head, by, reason, comment_id, comment_url, created_at}`
  and returns 0, or returns 1 (no waiver, or anything unreadable). The header
  comment carries Ronda's text adapted to the shared helpers, including "Agents
  never post this marker".

- **P4 — Occupancy timeline read (BR5, BR6).** `codex_current_occupancy_comment_ids`
  (template line 1347, identical to Ronda's base, V4) gets Ronda's three
  changes; its GraphQL query literal is not changed.
  - Fetch: unchanged. A failed call or empty stdout escalates
    `codex-occupancy-timeline-fetch-failed` (matrix row 1; P11 item 8).
  - Shape guard before parsing: the slurped page list is empty, or any page
    has non-null `errors`, or any page's
    `.data.repository.pullRequest.timelineItems.nodes` is not an array (this
    covers a null `pullRequest`): `error(...)`, which escalates
    `codex-occupancy-timeline-parse-failed` (row 2). Non-JSON input also
    fails the jq program and escalates the same code.
  - Nodes after the boundary: an `IssueComment` or `PullRequestReview` node
    without `databaseId` raises `error(...)` instead of defaulting to 0
    (parse-failed). Nodes before the boundary are not inspected.
  - Boundary flag: the parse also returns `b` (true when a
    `PullRequestCommit` or `HeadRefForcePushedEvent` for the head was found);
    the function sets the global `_occupancy_boundary_found` to `1` or `0`.
    No boundary still yields empty sets and is not an escalation.
  - All three existing callers (V12) get the guard, which is the BR6 delta;
    the waiver block (P7) is a fourth caller.

- **P5 — Notice-scan bound.** `codex_unavailability_notice_present` gains an
  optional fourth argument `<occupancy_json>` (default `null`). When it is a
  JSON array, only issue comments whose `id` is in the array count. Its two
  existing callers (V13) pass no fourth argument and keep the unbounded scan.

- **P6 — `waiver_in_current_occupancy <waiver_json>`.** New function in
  `apply-readiness-labels.sh` after the notice scan, as Ronda: true only when
  `_occupancy_boundary_found` is `1` and the waiver's `comment_id` is in
  `_occupancy_out` (a missing id reads as `-1`, which never matches); any
  other input, including unreadable JSON, is false.

- **P7 — Waiver block in `comment_only_reviewer_verdict` (matrix rows 1 to
  11).** Inserted in the no-review branch, after the existing completion
  adapter's rc 2 refusal and before the existing `reviewer-check-absent`
  refusal (template lines 912 to 923). Code order equals the spec's matrix
  order:

  | Matrix row | Where it is decided |
  | --- | --- |
  | 1, 2 | Every `codex_current_occupancy_comment_ids` call on this path: the review binding at line 867, the completion adapter at line 1438, and the waiver block's own call (P4) |
  | 3 | Existing review binding (state allowlist at lines 875 to 879; P11 item 5): a counted review leaves the no-review branch, so the waiver is never consulted |
  | 4 | Existing completion-adapter comment read (line 1432) and the notice scan (P5); the waiver lookup's own failed read is row 8 (P11 item 10) |
  | 5, 6 | Existing completion adapter rc 2 / rc 0 (unchanged) |
  | 7 | Waiver block, `codex-github` only: `codex_unavailability_notice_present "$bot_login_arg" "" "" "$bound"`, where `bound` is `_occupancy_out` when `_occupancy_boundary_found` is `1`, else `null`; a hit refuses `reviewer-unavailable` with or without a waiver |
  | 8 | `workflow_reviewer_waiver_json` returns 1, or `waiver_in_current_occupancy` is false: falls through to the existing `reviewer-check-absent` refusal |
  | 9, 10 | `count_reviewer_blocking_findings "$bot_login_arg" "" "" "$platform_arg" 1`: any count refuses `blocking-findings` (with `annotate_needs_fixes_best_effort`); a read failure escalates inside it with its existing codes |
  | 11 | Sets `reviewer_waiver_platform`, clears `reviewer_started_at`, returns; readiness continues |

  On rows 7, 9 and 10 no waiver is reported, because
  `reviewer_waiver_platform` is set only on row 11 (P8). On row 9 the stored
  waiver JSON is reset to `null` before refusing.

- **P8 — Per-platform waiver state (BR7, AC8).** Globals
  `reviewer_waiver_platform=""` and `reviewer_waiver_json='null'` are
  initialized in the "Readiness gate verdict" block (after
  `label_initially_present="0"`, line 703). `comment_only_reviewer_verdict`
  resets them at entry, and again just before the `reviewer-check-absent`
  fallthrough, only when `reviewer_waiver_platform` equals the platform being
  evaluated. A later platform therefore neither inherits nor erases the
  `codex-github` waiver. The pre-apply revalidation re-enters the function for
  `codex-github`, so the waiver is re-read (spec Use Case 1).

- **P9 — Verdict output.**
  - Plain: when `reviewer_waiver_platform` is non-empty, `emit_verdict` adds
    `REVIEWER_WAIVER_PLATFORM` and `REVIEWER_WAIVER_JSON` through
    `workflow_diagnostic_kvs`, after `DRY_RUN` and before the evidence-diff
    block.
  - JSON: the inline Python adds `reviewerWaiverPlatform` and
    `reviewerWaiver` (parsed object) only when the platform argument is
    non-empty, as two new trailing argv values. Without a waiver the JSON is
    byte-identical to today's.
  - Extraction constraint: two test consumers (V33) cut `emit_verdict` out of
    the script at the first newline followed by `}` and run it without the
    gate's globals. So no line inside the function, the multi-line Python
    included, may begin with `}` except the closing brace, and the new
    globals are read only as `${reviewer_waiver_platform:-}` and
    `${reviewer_waiver_json:-null}` (as Ronda).
  - Reviewer report: the main loop appends `<platform>:waived` instead of
    `<platform>:review` when `reviewer_waiver_platform` equals the platform
    (template line 2257).
  - Usage text: a waiver paragraph before "Prints RESULT=" naming the
    marker, its rules, the two escalation codes and the output fields.

- **P10 — Ronda-to-template hunk map.** Ronda line numbers are from
  `5f752365`; template line numbers are from `0d96c775`.

  | Hunk | Ronda location | Template target | Divergence |
  | --- | --- | --- | --- |
  | H1 usage | `apply-readiness-labels.sh` ~612, after the #197 paragraph | P9 usage bullet | Template has no #197 paragraph; the paragraph also names the two escalation codes |
  | H2 state | ~738, after the #197 state vars | P8 | No #197 vars in the template |
  | H3 notice bound | ~819 | Line 767 header and 781 body | None (V4) |
  | H4 `waiver_in_current_occupancy` | ~848 | After line 800 | None |
  | H5 entry reset | ~899 | Top of `comment_only_reviewer_verdict` (line 839) | None |
  | H6 waiver block | ~985 | Between lines 918 and 919 | None, except comment cleanup (no review-round markers, REVIEW.md) |
  | H7 occupancy parse | ~1472 to 1520 | Lines 1335 to 1375 | None (V4) |
  | H8 verdict fields | `emit_verdict` ~1879 and ~1897 | P9 (plain and JSON bullets) | Template's JSON is a one-line `python3 -c` with argv 1 to 11 and no #197 block (V5); rewrite it as a multi-line program and use argv 12 and 13 |
  | H9 reviewer report | ~2420 | P9 (reviewer report bullet) | None |
  | H10 fixture | `readiness-label-fixture.sh` ~228 | Same lines (file identical, V8) | None; add no new env assignment (Rule 6 record S1) |
  | H11 AC8 cases | `test-apply-readiness-labels.sh` after `coderabbit_addressed_finding_not_blocking_result` | After line 1356 | None: the block ports verbatim. `_empty_rollup` is defined in the sourced `readiness-label-fixture.sh` (line 543, V9), and `MOCK_PR_JSON` is `$_empty_rollup` at the anchor (line 1308), so Ronda's restore line is correct as written |
  | H12 library | `workflow-lib.sh` new `workflow_reviewer_waiver_json` after the override | P2 and P3 | Template shares the rules instead of a second copy (D5) |
  | H13 suite | `test-reviewer-waiver.sh` | New file, same path | Header `#193` becomes `#2276`; extra areas (Testing Strategy) |
  | H14 docs | P93 after the #197 section | After the #2116 section (P13) | Template has no #197 section |
  | H15 fragment | `193.added...` | P12 | Wording for the template, including the two no-marker deltas |

  `count_reviewer_blocking_findings` differs from Ronda's base only in
  two here-string spacings (V6) and is not changed.

- **P11 — Implementation interpretations.** The spec is merged and is not
  edited; these readings carry the Step 7a cycle 5 and 6 notes (items 1 to 8)
  and decisions this plan adds (items 9 to 12).
  1. Template-Fit and AC9 "a notice in the current occupancy" means in the
     current occupancy, or anywhere on the pull request when no head
     transition is recorded (matrix row 7).
  2. Use Cases 2 and 4 refuse `reviewer-check-absent` unless an
     unavailability notice applies first (matrix row 7, which refuses
     `reviewer-unavailable`).
  3. BR5's "failed or empty read" means a failed read or empty output
     (P4 fetch bullet).
  4. Use Case 1's head is lowercase 40-hex: the caller's head must match
     `^[0-9a-f]{40}$` (P2), and the marker's head must equal it exactly, so
     an uppercase or short marker head is ignored.
  5. Matrix row 3 means a non-dismissed Codex review. Dismissed (and
     pending) reviews are already excluded from head binding:
     `apply-readiness-labels.sh` lines 875 to 879 accept only `APPROVED`,
     `COMMENTED` and `CHANGES_REQUESTED`; `codex-github-evidence-lib.sh`
     line 169 and `codex-github-reviewer.sh` lines 2246 to 2264 exclude
     `DISMISSED` (V21). A finding left under a dismissed review is still
     counted by the row 9 scan.
  6. AC9's "a Codex notice with no review" means no review and no verdict
     comment on the head.
  7. AC4's line wrap is cosmetic; no behavior follows from it.
  8. "Empty" in matrix row 1 means a response with no timeline content at
     all (empty stdout). A list with no pages is row 2. A readable timeline
     with no head transition is neither: it is the AC3/AC5 case
     (`_occupancy_boundary_found=0`).
  9. The two no-marker verdict deltas are exactly the spec's two; the shared
     helpers change no override outcome (AC11).
  10. A failed comment or permission read inside the waiver lookup grants no
      waiver and falls to row 8 (spec matrix note). A failed comment read
      anywhere else on the path escalates under row 4 first, so an
      end-to-end "comment read fails" run escalates `issue-comment-fetch-failed`
      before the lookup is reached; the lookup's own failure is proved at
      library level (Testing Strategy, Area 3).
  11. Permission reads run newest first and stop at the first authorized
      author (as Ronda and the override). BR2's fail-closed rule binds every
      read actually performed; an older candidate's permission is not read
      once a newer one qualifies.
  12. AC6's "no waiver is reported" binds to escalations raised while
      `codex-github` is evaluated. If `codex-github` was waived and a later
      platform's own timeline read escalates in the same run, the verdict
      escalates (no label) and still names the earlier `codex-github` waiver,
      per BR7 and AC8.

- **P12 — Changelog fragment.** File
  `changelog.d/2276.added.codex-github-reviewer-waiver.md`, body exactly:

  ```markdown
  - **Readiness accepts a recorded human waiver for a codex-github reviewer that never ran** (#2276): a human with write, maintain or admin permission can post a `reviewer-waiver:v1` PR comment bound to the current head, and `apply-readiness-labels.sh` then applies the readiness label instead of refusing `reviewer-check-absent`, reporting `codex-github:waived` with who waived it, the head, the reason and the comment. A Codex review or verdict, an open Codex finding, an unavailability notice, another head or platform, a waiver from an earlier occupancy of the head, a bot, an author without permission, or an unreadable read keeps the refusal, and agents never post the marker. Without any marker two verdicts change: an unreadable or malformed occupancy timeline now escalates (`codex-occupancy-timeline-fetch-failed` or `codex-occupancy-timeline-parse-failed`) for every comment-only reviewer that reads it, and a codex-github reviewer with no review and no verdict but an unavailability notice on the current head now refuses `reviewer-unavailable` instead of `reviewer-check-absent`.
  ```

- **P13 — Protocol 93 section.** New `### Human waiver of a codex-github
  reviewer that never ran (#2276)` directly after the #2116 section (before
  `### Published evidence and verification`, line 547). Content follows
  Ronda's section (H14) adapted to the template:
  - why it exists (a machine-local reviewer override can leave
    `codex-github` never run while the base policy requires it);
  - the marker in a `text` block, free text allowed on later lines;
  - validity rules (platform, head, reason, `by`, author type and live
    permission) and the first-line rule (spaces or tabs only, no blank
    lines), with one sentence that these are the same shared rules as the
    #2116 override except the two stricter waiver outcomes (D5);
  - current-occupancy rule for the waiver comment and for unavailability
    notices, including the no-transition case;
  - scope (stands in only for a reviewer that never ran; blocking verdict,
    open finding, notice and other platforms are never waived; the finding
    scan still runs);
  - the two escalation codes and their conditions, and that the same
    fail-closed read applies to every comment-only reviewer's review
    binding, codex-github completion evidence and the greptile trigger
    (BR6);
  - the two no-marker verdict deltas;
  - output fields (plain and JSON) and the reviewer report entry;
  - pre-apply revalidation re-reads it; agents never post it; readiness
    labels only, no merge authority (D4).

  The #2116 section is not edited.

- **P14 — Planted-violation proofs (AC10).** Each plant is applied to the
  committed implementation in the working tree only, the named suite is run,
  the listed assertions must fail, and the file is restored with
  `git restore <file>` before the next plant. The implementation PR body
  records, per plant, the edit, the suite, the failing assertion names and
  the pass count after restore. Plants are indicative; an equivalent edit
  that disables the same rule is acceptable.

  | Rule (new fail-closed behavior) | Plant | Expected failing assertions (Ronda names where they exist) |
  | --- | --- | --- |
  | Timeline fetch fails | Replace the fetch-failed escalation with an empty timeline | `timeline_read_fails_*` |
  | Shape guard, `errors` disjunct | Drop the `errors` test | `timeline_errors_readable_*` |
  | Shape guard, nodes-type disjunct | Drop the array-type test | `timeline_nodes_not_array_*`, `timeline_null_pullrequest_*` |
  | Shape guard, empty-pages disjunct | `length == 0` to `false` | `timeline_empty_pages_*` |
  | Missing `databaseId` | `error(...)` to `0` | `timeline_comment_without_id_*` |
  | BR6 on other paths | Same `errors` plant as above; the nodes-type plant covers the greptile case | `br6_coderabbit_parse_failed_*` (errors plant), `br6_greptile_parse_failed_*` (nodes-type plant) (Area 6) |
  | Waiver occupancy membership | `index($cid) != null` to `true` | `waiver_from_earlier_occupancy_not_waived_*` |
  | No transition accepts no waiver | Drop the `_occupancy_boundary_found` check in P6 | `occ_no_boundary_false`, `occ_boundary_unset_false`. End to end, `no_transition_waiver_refused_*` cannot isolate this check, because no boundary already yields an empty `_occupancy_out`; it stays a behavior case, not this plant's proof |
  | Notice bound fallback | `null` fallback to `[]` | `no_transition_notice_not_waived_*` (`unavailability_not_waived_*` runs with a boundary, because the suite exports `MOCK_OCC_HEAD_OID`, so it does not reach the fallback) |
  | Notice bound to occupancy | Always pass `null` | `stale_notice_earlier_head_*` |
  | Notice refuses | Remove the row 7 refusal | `unavailability_not_waived_*`, `current_occupancy_notice_not_waived_*`, `notice_without_waiver_unavailable_*` |
  | Finding scan with a waiver | Remove the row 9 scan | `waiver_unresolved_thread_still_blocks_*`, `waiver_inline_finding_still_blocks_*`, `waiver_dismissed_review_body_blocks_*` |
  | Head binding | Drop `payload.head == head` in P2 helper 1 | `other_head_*` (and override case `2116a_older_head_has_no_effect`) |
  | Platform match | Drop the P3 platform filter | `other_platform_*` |
  | Author type | Drop the `User` check | `bot_type_with_write_not_waived_*` |
  | Write permission | Accept `read` in helper 3 | `read_only_author_*` |
  | First line, waiver | Waiver mode lead to `[ \t\r\n]*` | `marker_after_blank_line_not_waived_*` |
  | First line, override unchanged | Override mode lead to `[ \t]*` | `override_leading_blank_line_accepted` (Area 3b) |
  | Non-404 read fails closed | Helper 2 returns 1 on any failure | `permission_read_fails_*` |
  | 404 drops only that author | Helper 2 returns 2 on 404 | `non_collaborator_then_valid_author_waived` |
  | Per-platform state | Entry reset guard to unconditional | `waiver_survives_later_platform_*` |
  | Fallthrough clear | Fallthrough guard to unconditional | `waiver_survives_later_refusal_waiver_platform` |

---

## Security-sensitive approach (for the implementation/technical checkpoint)

This item has a pending human checkpoint: "review security-sensitive
implementation approach before delegated merge". The approach the
implementation must keep:

- **Who can open the accept path.** Only a PR conversation comment by a
  GitHub `User` (not a bot or app) whose live permission, read at gate time,
  is `admin`, `maintain` or `write` (P2). An optional `by` must equal the
  author. On a public repository a non-collaborator reads as `read` and is
  dropped (V22).
- **Fail closed on every read.** Unreadable comments or a non-404 permission
  failure grant no waiver (P2, P3); an unreadable or malformed timeline
  escalates for every caller (P4); an unreadable finding scan escalates
  (P7 rows 9 and 10). An unrecognized `gh` 404 wording is treated as a
  non-404 failure, which also fails closed (Factual claim evidence, Rule 1).
- **Head and occupancy binding.** The marker must name the current head, and
  its comment must sit in the server-ordered occupancy after the head's last
  transition; a head with no recorded transition accepts no waiver (P6). A
  push voids it; A to B to A does not revive it.
- **Narrow scope.** Only `codex-github`, only when Codex left no counted
  review and no verdict comment on the head; blocking verdicts, open
  findings and unavailability notices still refuse (P7). Readiness labels
  only: no gate code in the merge path changes, and no checkpoint is
  satisfied (D4). The delegated merge gate keeps its own reviewer evidence
  input (`run-epic-delegated-gate.sh` reads `.reviewer.headSha`, V27).
- **No agent posting.** Agents never write the marker; tests and smoke steps
  use local fixtures and a stubbed `gh` only. Residual risk: the code cannot
  tell an agent running on a human's token from that human, so this rule is
  enforced by protocol text (P13), as for #2116 (Risks).
- **Output safety.** The reason is sanitized before it is echoed (P2), and
  JSON output still passes through `workflow_redact_json`.
- **No regression for others.** The #2116 override keeps byte-identical
  output and its suites are not edited (AC11); without a marker only the
  spec's two deltas change verdicts (P11 item 9).

---

## Verification Log

All commands ran on 2026-12-09 between 20:15Z and 20:35Z in the item worktree
at template `0d96c775` (`origin/develop`, spec merged), with Ronda read-only
at `5f752365` (and its parent `5f752365^` for the pre-change base). Template
line numbers in this plan are at `0d96c775`.

| # | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Base and spec | `git rev-parse --short HEAD`; `git merge-base --is-ancestor 0d96c775 origin/develop` | `0d96c775`; exit 0; spec file present at the path in the header |
| V2 | Template-fit | `grep -n -A6 '^template:' .ai-dev-workflow.yaml` | `is_template: true`; spec targets only shell/jq/`gh` tooling the template ships |
| V3 | Repository mode | `grep -n -E '^mode:' .ai-dev-workflow.yaml` | No match (the only `mode:` is `guardrails.mode: delegated`, line 338) |
| V4 | Unchanged base for four functions | `diff <(sed -n '/^codex_unavailability_notice_present() {/,/^}/p;/^comment_only_reviewer_verdict() {/,/^}/p;/^codex_current_occupancy_comment_ids() {/,/^}/p;/^comment_only_completion_evidence() {/,/^}/p' <ronda 5f752365^ apply-readiness-labels.sh>) <(same sed on the template file)` | Identical |
| V5 | `emit_verdict` divergence | Same `diff` on `/^emit_verdict() {/,/^}/` | Ronda base has the #197 `CHECK_EXCEPTION_*` kvs and a multi-line Python with argv 12 to 14; template has neither |
| V6 | `count_reviewer_blocking_findings` divergence | Same `diff` on that function | Only `<<< "$body"` vs `<<<"$body"`, two lines |
| V7 | `revalidate_reviewer_state` | Same `diff` | Identical |
| V8 | Readiness fixture | `git -C <ronda> show 5f752365^:scripts/development-workflow/tests/lib/readiness-label-fixture.sh \| diff - scripts/development-workflow/tests/lib/readiness-label-fixture.sh` | No difference |
| V9 | Readiness suite anchors | Same `diff` for `test-apply-readiness-labels.sh`; `grep -n 'coderabbit_addressed_finding_not_blocking_result' scripts/development-workflow/tests/test-apply-readiness-labels.sh`; `grep -rn '_empty_rollup=' scripts/development-workflow/tests/`; last `MOCK_PR_JSON=` before line 1356 | Only Ronda's #181 `stale_ledger` case differs; anchor at line 1356; `_empty_rollup` defined at `tests/lib/readiness-label-fixture.sh:543` (as in Ronda's base); last assignment before the anchor is `MOCK_PR_JSON="$_empty_rollup"` at line 1308 |
| V10 | Override helper today | `grep -n '^workflow_reviewer_human_override_json()' scripts/development-workflow/workflow-lib.sh`; read lines 5258 to 5312 | Defined at 5278; lead `[ \t\r\n]*` at 5289; permission failure `\|\| continue` at 5306 |
| V11 | Override consumers (Rule 5) | `git grep -n 'workflow_reviewer_human_override_json' -- scripts`; `git grep -l 'reviewer-loop-human-override' -- scripts docs/workflow .claude .agents .codex .cursor REVIEW.md AGENTS.md` | Callers: `apply-readiness-labels.sh:1295`, `item-completion-self-check.sh:966`, `pr-review-loop.sh:9520`, and `tests/test-pr-review-loop-human-override.sh` (Area 2116a). Marker text also in `tests/test-item-completion-self-check.sh`, `tests/test-apply-readiness-labels.sh` and Protocol 93 |
| V12 | Occupancy reader consumers | `grep -rn -E 'codex_current_occupancy_comment_ids\|codex_unavailability_notice_present\|comment_only_reviewer_verdict "' --include='*.sh' --include='*.py' --include='*.md' . \| grep -v '^./docs/specs/' \| grep -v -E '^[^:]+:[0-9]+:\s*#'` (one search for V12 to V14) | Defined at 1347; called at 867 (`comment_only_reviewer_verdict`, every comment-only platform), 1438 (codex-github completion), 1619 (greptile trigger); no other file |
| V13 | Notice scan consumers | V12 search | Defined at 781; called at 902 and 979 |
| V14 | Verdict function consumers | V12 search | Called at 2251 (main loop) and 2524 (revalidation) |
| V15 | Verdict output consumers | `git grep -n -E 'reviewerReport\|REVIEWER_REPORT' -- scripts .github ':!scripts/development-workflow/tests'`; `git grep -n 'apply-readiness-labels' -- .github scripts/development-workflow/pr-review-loop.sh` | Only `apply-readiness-labels.sh` itself; `pr-policy.yml:385` and `pr-review-loop.sh:10671`/`10686` use the exit status only. The second search also lists `pr-policy.yml:73`/`391`/`393` and `claude-code-review.yml:10` (comments and log text), `pr-review-loop.sh:6346`/`6459`/`6462` (the `--pr-agent-focus-labels` / `--inspect-pr-agent` classifier modes, dispatched at `apply-readiness-labels.sh:536` before any verdict code) and `pr-review-loop.sh:10663`/`10673`/`10685`/`10688`/`16885` (comments, log and printed instruction text); none reads verdict output |
| V16 | New names unused | `git grep -n -E 'reviewer-waiver\|reviewer_waiver\|_occupancy_boundary_found\|MOCK_OCC_TIMELINE_RAW\|MOCK_OCC_HEAD_OID\|workflow_human_marker' -- scripts docs ':!docs/specs'`; `git ls-files \| grep -i waiver` | No match; only the spec file |
| V17 | Suite registration and sync | `sed -n 1,30p scripts/development-workflow/select-test-suites.sh`; `grep -n 'path: scripts/development-workflow/$' sync-manifest.yaml` | Suites self-register through `# covers:` headers; `scripts/development-workflow/` is synced as a directory (line 109) |
| V18 | Matrix digest inputs | `sed -n 1,30p scripts/development-workflow/tests/lib/readiness-matrix-record.py`; `grep -n 'source' scripts/development-workflow/tests/lib/readiness-label-matrix-driver.sh` | The record hashes every `MOCK_*` variable in the producer environment; the matrix driver sources `readiness-label-fixture.sh` |
| V19 | No timeline fixture lacks `databaseId` | `grep -n -o '{"__typename":"IssueComment"[^}]*}' scripts/development-workflow/tests/test-*.sh scripts/development-workflow/tests/lib/*.sh \| grep -v databaseId` (and the same for `PullRequestReview`) | No match |
| V20 | No existing case has a Codex notice without review and verdict | `grep -n 'usage limits\|create an environment\|create a codex account' scripts/development-workflow/tests/*.sh scripts/development-workflow/tests/lib/*.sh`, then read each hit | Readiness-suite hits are all Codex, at lines 1622 to 1641; each runs with a Codex review or a clean root verdict on the head. The other hits are in `test-local-ai-reviewer.sh` and `test-pr-review-loop-failure-paths-{1,2,3}.sh`, which exercise those scripts' own notice handling; where `pr-review-loop.sh` reaches this helper it reads the exit status only (V15), which is 1 for both `reviewer-check-absent` and `reviewer-unavailable` |
| V21 | Dismissed reviews excluded from head binding | `grep -n 'DISMISSED' scripts/development-workflow/codex-github-evidence-lib.sh scripts/development-workflow/codex-github-reviewer.sh scripts/development-workflow/apply-readiness-labels.sh` | `apply-readiness-labels.sh:876`; `codex-github-evidence-lib.sh:169`; `codex-github-reviewer.sh:2246` to `2264` |
| V22 | `gh` permission-read behavior | Factual claim evidence, Rule 1 record A | Non-collaborators on this public repository read `read` (exit 0); 404 only for missing users or repositories |
| V23 | Codex notice wording | Factual claim evidence, Rule 1 record B | Existing classifier matched real notices and one non-notice |
| V24 | Same-surface open work | `gh pr list --state open --limit 50 --json number,title,headRefName,baseRefName` at 2026-12-09T20:19Z; `git ls-remote origin 'refs/heads/*2264*' 'refs/heads/*2251*' 'refs/heads/*2276*'`; `gh issue view 2264`, `gh issue view 2251` | No open PRs; only `spec/2276-codex-github-reviewer-waiver` exists; #2264 and #2251 `OPEN` |
| V25 | Docs naming affected codes | `git grep -n -E 'reviewer-check-absent\|codex-occupancy-timeline\|reviewer-unavailable' -- docs AGENTS.md REVIEW.md .claude .cursor .codex .agents ':!docs/specs'` | P91 line 3004, P95 line 723, `docs/best-practices/3-testing.md` line 111, a 1462 smoke runbook line 241 (Documentation Updates) |
| V26 | Design assets | Issue #2276 body headings; `ls <dev-folder>/assets` | No `## Design assets` section; no assets folder |
| V27 | Gate callers in CI and merge | `sed -n 360,395p .github/workflows/pr-policy.yml`; `grep -n 'reviewer' scripts/development-workflow/run-epic-delegated-gate.sh` | CI runs the helper from the trusted default-branch checkout and only reads its exit status; the delegated gate binds its own `.reviewer.headSha` verdict |
| V28 | Snippet-lint scope | `sed -n 15p scripts/lint/workflow-shell-snippet-lint.py` | Roots exclude `docs/specs/` and `docs/testing/`; `scripts/**/*.sh` is in scope |
| V29 | Fragment naming | `sed -n 1,40p changelog.d/README.md` | `<item>.<kind>.<slug>.md`; body `- **Title** (#N): ...` |
| V30 | Fixture permission stub | `sed -n 272,284p scripts/development-workflow/tests/lib/readiness-label-fixture.sh` | An unlisted login exits 1 with no stderr, which the waiver treats as a non-404 failure; Ronda's suite wraps the stub to emit `HTTP 404` / `HTTP 502` |
| V31 | Ronda change size | `git -C <ronda> show --stat 5f752365` | 7 files, 669 insertions, 11 deletions; the files are P10's H-rows |
| V32 | Ronda suite case inventory | `git -C <ronda> show 5f752365:scripts/development-workflow/tests/test-reviewer-waiver.sh \| grep -n -E 'run_test "\|_expect_refused '` | Cases named in the Testing Strategy as ported, including `timeline_read_fails_*`, `timeline_empty_pages_*`, `timeline_graphql_error_*`, `timeline_errors_readable_*`, `timeline_null_pullrequest_*`, `timeline_nodes_not_array_*`, `timeline_comment_without_id_*`, `no_transition_notice_not_waived`, `waiver_from_earlier_occupancy_not_waived`, `marker_not_first_line`, `other_head`, `other_platform`, `blank_reason`, `by_mismatch`, `bot_author` |
| V33 | `emit_verdict` test consumers and suites selected for the P1 files | `git grep -n 'emit_verdict' -- scripts ':!scripts/development-workflow/apply-readiness-labels.sh'`; `git grep -l 'covers: scripts/development-workflow/apply-readiness-labels.sh' -- scripts/development-workflow/tests`; `printf '%s\n' <P1 script and test paths> \| bash scripts/development-workflow/select-test-suites.sh --changed-files -` | `tests/test_diagnostic_kv_batch.py:90` (test B08, run by `test-diagnostic-kv-batch.sh`) and `tests/test_runner_diagnostic_emitters.py:573` (test D41, run by `test-runner-diagnostic-emitters.sh`) extract `emit_verdict` with `function_text`, which ends at the first `\n}`, and call it with only the pre-existing globals set. Suites declaring the readiness script also include `test-diagnostic-kv-batch.sh`, `test-runner-diagnostic-emitters.sh`, `test-pr-agent-runtime.sh`, `test-private-source-consumers.sh` and `test-private-source-authority.sh`. The selector prints `full run triggered by scripts/development-workflow/workflow-lib.sh`. Run at about 20:53Z in Step 7a cycle 3; `git diff --quiet 0d96c775 HEAD -- scripts` exits 0, so the result holds at `0d96c775` |

---

## Factual claim evidence

**Rule 1 — sampling record A (`gh` 404 stderr; P2 helper 2).**

- Producer: GitHub REST API through `gh` 2.102.0, endpoint
  `repos/<owner>/<repo>/collaborators/<login>/permission`, run as
  `gh api ... --jq '.permission // ""'`.
- Population and window: failing reads of that endpoint and one sibling
  endpoint, sampled 2026-12-09 at about 20:22Z.
- Occurrences examined, each captured verbatim from stderr:
  1. `lhpaul/ai-dev-framework-template`, login `zz-nonexistent-user-2276-qq`:
     `gh: zz-nonexistent-user-2276-qq is not a user (HTTP 404)`, exit 1.
  2. Same repository, login `zz-another-missing-2276`:
     `gh: zz-another-missing-2276 is not a user (HTTP 404)`, exit 1.
  3. Repository `lhpaul/zz-missing-repo-2276`, login `octocat`:
     `gh: Not Found (HTTP 404)`, exit 1.
  Controls: `octocat` and `ghost` on the template repository returned
  `read` with exit 0.
- Distinct variants: two message bodies, one shared suffix `(HTTP 404)`.
- Saturation: not claimed.
- Adequacy rationale: the design relies only on the substring `HTTP 404`,
  which every 404 occurrence carried and which existing template code
  already matches (`pr-review-loop.sh:10177`,
  `claude-code-action-reviewer.sh:189`). Behavior on an unseen variant: any
  failed read whose stderr lacks `HTTP 404` is treated as a non-404 failure,
  which fails the waiver closed (no waiver). So an unexpected wording can
  only withhold a waiver, never grant one. Private-repository
  non-collaborator 404s were not sampled; they carry the same `gh` suffix
  format, and missing it fails closed.

**Rule 1 — sampling record B (Codex unavailability notice; matrix row 7).**

- Producer: the `chatgpt-codex-connector[bot]` GitHub App, PR issue
  comments.
- Population and window: issue comments on this repository's PRs found by
  `gh api -X GET search/issues -f q='repo:lhpaul/ai-dev-framework-template "usage limits" commenter:chatgpt-codex-connector[bot]'`
  (22 hits), then per PR
  `gh api repos/lhpaul/ai-dev-framework-template/issues/<n>/comments --paginate`
  filtered by the existing classifier regex; PRs 1763, 1832, 1821, 1842,
  1473, 1802 and 1730 read, comments dated 2026-08-12 to 2026-09-29.
- Occurrences (comment id, PR, created_at): 5895344650 (#1832,
  2026-09-29T17:32:49Z); 5900359287 (#1842, 2026-09-29T22:32:39Z);
  5267185725 (#1473, 2026-08-12T13:04:00Z); 5824750346 and 5824784898
  (#1802, 2026-09-25). Each begins "You have reached your Codex usage limits
  for code reviews." One non-notice also matched: 5267428173 (#1473), a
  "### Outcome" task summary.
- Distinct variants: one notice wording; the environment and account
  phrasings were not observed. Saturation: not reached for those phrasings.
- Adequacy rationale: this plan adds no text binding. It reuses
  `codex_unavailability_notice_present` and its regex unchanged (P5); the
  only new use is matrix row 7 on the no-verdict path. Stable part relied
  on: the three phrases already in that regex. On an unseen wording no
  notice is detected; without a waiver readiness still refuses
  `reviewer-check-absent`, and with a valid waiver the waiver applies, which
  is the human's recorded decision. A false match (like 5267428173) refuses
  `reviewer-unavailable`, the safe direction.

**Rule 5 — consumer outcomes after the change.** Searches are V11 to V15 and
V33 (whole repository for code, plus docs, agent and skill trees for the
marker name; V33 adds the test-side extractions of `emit_verdict`).

| Changed unit | Consumer site | Path and outcome after the change |
| --- | --- | --- |
| `workflow_reviewer_human_override_json` (P2) | `apply-readiness-labels.sh:1295` (ledger adapter `skipped` arm) | Same JSON or return 1 as today, so the `human_override` skip still passes only with a live marker |
| same | `item-completion-self-check.sh:966` | Same; `pull_request.local_reviewer_head` rows unchanged |
| same | `pr-review-loop.sh:9520` | Same; `RESULT=skipped` / `REASON=human_override` unchanged |
| same | `test-pr-review-loop-human-override.sh` Area 2116a | Same assertions pass unedited |
| `codex_current_occupancy_comment_ids` (P4) | line 867, every comment-only platform | Readable timeline: unchanged sets; malformed: escalates parse-failed (BR6 delta) before any review is counted |
| same | line 1438, codex-github completion | Runs only after 867 succeeded in the same process; same parse, same outcome |
| same | line 1619, greptile trigger | Same as 1438 |
| `codex_unavailability_notice_present` (P5) | lines 902 and 979 | No fourth argument, so the unbounded scan and outcomes are unchanged |
| `comment_only_reviewer_verdict` (P7, P8) | line 2251, main loop | New rows 7 to 11 for `codex-github` only; other platforms unchanged apart from the BR6 parse |
| same | line 2524, revalidation | Re-reads the waiver; a removed or invalid waiver refuses there (`reviewer-check-absent` from the function) |
| `emit_verdict` (P9) | `refuse`, `escalate`, dry-run and final exits; `pr-policy.yml:385`, `pr-review-loop.sh:10671` and `10686` | Two kv lines and two JSON keys only when waived; external callers read the exit status only (V15) |
| same | `test_diagnostic_kv_batch.py` B08 and `test_runner_diagnostic_emitters.py` D41 (V33) | The extracted function runs with no waiver global set, so it prints today's kv lines and JSON keys; this holds only under the P9 extraction constraint |

No branch is removed or narrowed: the waiver block sits before the existing
`reviewer-check-absent` refusal, which still receives every input the block
does not decide (row 8).

**Rule 6 — scoped obligations.**

- S1: "Add no new `MOCK_*` env assignment to `run_helper` or
  `run_helper_platform`, and export no new default `MOCK_*` variable from
  `readiness-label-fixture.sh`." Scope: that fixture file only (the matrix
  digest hashes the producer environment, V18). New knobs are read as
  `${VAR:-default}` and exported only by the suites that need them.
  Discharged at Implementation Order step 9 by running
  `test-readiness-partition-coverage.sh` unchanged and green.
- S2: "Existing override and readiness tests stay unchanged." Scope:
  `test-pr-review-loop-human-override.sh` and
  `test-item-completion-self-check.sh` (no diff at all), and
  `test-apply-readiness-labels.sh` (added lines only, all inside the H11
  block). Discharged at step 9 with
  `git diff --stat origin/develop -- <those files>` and
  `git diff --numstat origin/develop -- scripts/development-workflow/tests/test-apply-readiness-labels.sh`
  showing `0` in the deleted-lines column.
- S3: "Each plant is restored before the next one and none is committed."
  Scope: every P14 row. Discharged at step 8: after the last plant
  `git status --short` shows only intended files and
  `git diff HEAD` is empty for the planted files.
- S4: "Re-check the operational assumptions before the first edit." Scope:
  the rows of the Cross-Cutting Operational Assumption Check. Discharged at
  step 1 (`Still valid` or `Stale or conflicting`).

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Approved base | `develop` | Parent run handoff and V1 | 2026-12-09T20:19Z, `0d96c775` | This item's spec and plan branches | `Verified` |
| Artifact owner | This repository (`single_repo`) | V3 | 2026-12-09T20:19Z, `0d96c775` | This item only | `Verified` |
| Readiness gate and marker helpers unchanged by other open work | `apply-readiness-labels.sh` and `workflow-lib.sh` at `0d96c775` | V24 | 2026-12-09T20:19Z, `0d96c775` | Open PRs in this repository (none) and branches for #2264 / #2251 (none) | `Verified` |
| Ronda source revision | `5f752365969f0125bb6d1c2ba75201b850fa68fa` | Spec Source line; `git -C <ronda> show --stat 5f752365` | 2026-12-09T20:16Z | The seven files in that commit | `Verified` |

Shared keywords with #2264 and #2251 are not a conflict: neither has a branch
or PR changing these files (V24).

---

## Layer-by-Layer Changes

### Shared library (`scripts/development-workflow/workflow-lib.sh`)

- [ ] Add the three shared helpers (P2) with a header comment that names the
  rules they own, the two mode parameters, and that #2264 can reuse them.
  (AC11)
- [ ] Rewrite `workflow_reviewer_human_override_json` as the P2 wrapper; keep
  its header text, signature, argument checks and output (AC11).
- [ ] Add `workflow_reviewer_waiver_json` (P3) after the override. (AC1, AC2,
  AC7)

### Readiness gate (`scripts/development-workflow/apply-readiness-labels.sh`)

- [ ] Usage paragraph (P9, H1). (AC12 mirror)
- [ ] Waiver state globals (P8, H2). (AC8)
- [ ] Notice-scan bound argument (P5, H3). (AC5)
- [ ] `waiver_in_current_occupancy` (P6, H4). (AC3)
- [ ] Entry reset, waiver block and guarded fallthrough clear in
  `comment_only_reviewer_verdict` (P7, P8, H5, H6). (AC1 to AC5, AC8)
- [ ] Occupancy parse changes (P4, H7). (AC6, AC9)
- [ ] Verdict fields and reviewer report (P9, H8, H9). (AC1)
- [ ] Comments carry no review-round markers (REVIEW.md marker rule).

### Tests

- [ ] Fixture stub changes (H10), under Rule 6 record S1.
- [ ] New `scripts/development-workflow/tests/test-reviewer-waiver.sh`
  (Testing Strategy). (AC10)
- [ ] AC8 cases in `test-apply-readiness-labels.sh` (H11). (AC8)

### Documentation and release notes

- [ ] Protocol 93 section (P13). (AC12)
- [ ] Changelog fragment (P12). (AC12)

### Infrastructure / Configuration

None (Summary, "Workflow/configuration edits").

---

## Testing Strategy

**Test types**: shell unit and integration suites with a synthetic `gh` on
`PATH` (no network, no real marker), plus the smoke runbook.

**Suites to run** (all must pass; `test-pr-review-loop-human-override.sh` and
`test-item-completion-self-check.sh` unedited, `test-apply-readiness-labels.sh`
with additions only, Rule 6 record S2):
`test-apply-readiness-labels.sh`, `test-pr-review-loop-human-override.sh`,
`test-item-completion-self-check.sh`, the new `test-reviewer-waiver.sh`,
`test-readiness-label-matrix-part-{1..4}.sh`,
`test-consumer-readiness-matrix-part-{1..4}.sh`,
`test-readiness-partition-coverage.sh`,
`test-consumer-tree-test-gating.sh` (it re-runs the edited readiness suite in
a consumer tree and covers the edited fixture),
`test-diagnostic-kv-batch.sh` and `test-runner-diagnostic-emitters.sh` (the
`emit_verdict` consumers, V33), and every other suite
`select-test-suites.sh --changed-files` selects for the P1 files (the
`workflow-lib.sh` change selects the full run, V33), plus
`bash scripts/development-workflow/select-test-suites.sh --report-gaps`,
`shellcheck` on the two changed scripts and the new suite,
`python3 scripts/lint/workflow-shell-guard-lint.py` and
`python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`.

**New suite layout** (`test-reviewer-waiver.sh`, headers
`# covers: scripts/development-workflow/apply-readiness-labels.sh`,
`# covers: scripts/development-workflow/workflow-lib.sh`,
`# covers: docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md`,
`# duration: 60`). Ronda's Areas 1 to 4 port verbatim apart from the header
and the issue number (H13); Areas 3b, 5 and 6 and the extra cases marked
"added" are new. Case names are indicative.

| Area | Coverage intent | AC |
| --- | --- | --- |
| 1 Valid waiver | Ported: waived exit/result/report/platform/JSON fields, `by` equal to a write author, `ready-for-regression` label. Added: `clean_review_with_waiver_reports_review` (a counted Codex review keeps the review path) | AC1, AC4 |
| 2 Fail closed | Ported: other head, other platform, bot, bot with write, read-only, 404 author, `by` mismatch, marker not on first line, blank reason, non-404 permission failure, empty comment read, blocking review, dismissed review with open thread, thread controls, thread read fails, inline finding, unavailability notice, stale and current-occupancy notices, no-transition notice, timeline fetch and shape cases, earlier-occupancy waiver, missing `databaseId`. Added: `marker_after_blank_line_not_waived`, `marker_after_tab_waived`, `uppercase_head_not_waived`, `non_collaborator_then_valid_author_waived`, `no_transition_waiver_refused` (no notice; refuses `reviewer-check-absent`), `waiver_dismissed_review_body_blocks`, `notice_without_waiver_unavailable`, `earlier_head_notice_without_waiver_check_absent` | AC2 to AC7 |
| 3 Library input | Ported: valid, other platform, short head, bad PR number. Added: `lib_comment_read_fails_rc` (waiver lookup returns 1 on a failed read, P11 item 10) | AC2, AC7 |
| 3b Shared marker rules (added) | `marker_rules_*`: helper 1 and 3 unit cases against the parser edge cases below, in both modes; `override_leading_blank_line_accepted` pins the override's existing lead; `permission_mode_*`: helper 2 return codes for a permission, a 404 and a 502 in both modes | AC11 |
| 4 Occupancy membership | Ported unit cases for `waiver_in_current_occupancy`, loaded with Ronda's `awk` extraction | AC3 |
| 5 JSON verdict (added) | `emit_verdict_json_*`: `emit_verdict` extracted the same way: with a waiver the JSON has `reviewerWaiverPlatform` and `reviewerWaiver.by/head/reason/comment_url`; without one (`emit_verdict_json_no_waiver`) the JSON has neither key and equals today's key set | AC1, AC9 |
| 6 BR6 (added) | `br6_coderabbit_parse_failed_*`: a coderabbit review on the head with a GraphQL `errors` timeline whose `pullRequest` is readable and whose `nodes` is an array (T5, so only the `errors` disjunct rejects it and the P14 `errors` plant isolates it) escalates `codex-occupancy-timeline-parse-failed`; `br6_greptile_parse_failed_*`: a greptile platform with a non-array nodes timeline escalates the same. The second no-marker delta is Area 2's `notice_without_waiver_unavailable`. The guard lives in one function (P4) and every comment-only platform reads the timeline first at line 867, so the later reads at 1438 and 1619 only run after that read succeeded; a per-caller case would need a call-counting stub and adds no coverage of the guard | AC6, AC9 |

The AC8 cases (H11) live in `test-apply-readiness-labels.sh`, as Ronda.

**Coverage intent and proportionality (Gate B).** The projected tests (about
450 suite lines) exceed the code change (about 250 lines). That is
proportionate here: the feature is a security-sensitive fail-closed gate
whose value is in its refusals, each refusal is a separate branch the
planted proofs (P14) must isolate, and the shared-helper extraction must be
shown equivalent for an existing consumer. The enumerations above are
indicative, not binding; a coverage-equivalent set is acceptable as long as
every P14 row has an isolating assertion.

### Parser-risk addendum

Classification: parser-risk applies. The change adds regex-based
structured-text scanning of comment bodies (the marker), JSON payload
parsing, and a structured-response parser (the occupancy timeline).

**Edge-case enumeration** (unit file `test-reviewer-waiver.sh`; each maps to
at least one Area 2, 3, 3b or 6 case):

| # | Input | Waiver mode | Override mode |
| --- | --- | --- | --- |
| E1 | Marker at offset 0, free text on later lines | Accepted | Accepted |
| E2 | Spaces or tabs before the marker on line 1 | Accepted | Accepted |
| E3 | One or more blank lines (`\n` or `\r\n`) before the marker | Ignored | Accepted (unchanged) |
| E4 | Text before the marker on the same line (`Quoting: <!-- ...`) | Ignored | Ignored |
| E5 | A text line, then the marker on line 2 | Ignored | Ignored |
| E6 | Spaces/tabs after `-->`, then `\n`, `\r\n` or end of body | Accepted | Accepted |
| E7 | Other text after `-->` on the same line | Ignored | Ignored |
| E8 | Two markers on one line | Ignored (the captured JSON does not parse) | Ignored |
| E9 | Name variants: `Reviewer-Waiver:v1`, `reviewer-waiver:v2`, two spaces after the name, no space before `{` | Ignored | Ignored (own name) |
| E10 | Override marker naming `codex-github`; waiver marker naming `local-ai-reviewer` | Not a waiver | Not an override |
| E11 | Payload: invalid JSON, an array, a payload split over two lines | Ignored | Ignored |
| E12 | Payload reason containing `-->` or `}` inside the JSON string | Accepted (greedy capture, valid JSON) | Accepted |
| E13 | Head: another head, uppercase, 39 characters, missing | Ignored | Ignored |
| E14 | Platform: missing, other, different case, trailing space | Ignored | Ignored |
| E15 | Reason: missing, a number, empty, whitespace only | Ignored | Ignored |
| E16 | Reason with `<`, `>`, backticks, `\n` escapes, over 500 characters | Sanitized and cut | Sanitized and cut |
| E17 | `by`: absent, equal, different, a number | Author; accepted; ignored; ignored | Same |
| E18 | Author: `Bot` type, empty login, no `user` | Ignored | Ignored |
| E19 | Several valid markers | Newest `created_at` wins | Same |
| E20 | Comment pages: slurped list of pages, flat list, non-object entries | Read; read; skipped | Same |

Timeline parser cases (Area 2 ported plus Area 6):

| # | Input | Outcome |
| --- | --- | --- |
| T1 | `gh` fails | `codex-occupancy-timeline-fetch-failed` |
| T2 | Empty stdout | `codex-occupancy-timeline-fetch-failed` |
| T3 | `[]` (no pages) | `codex-occupancy-timeline-parse-failed` |
| T4 | `errors` with a null `pullRequest` | parse-failed |
| T5 | `errors` with a readable `pullRequest` | parse-failed |
| T6 | Null `pullRequest`, no `errors` | parse-failed |
| T7 | `nodes` not an array | parse-failed |
| T8 | Page 1 readable, page 2 malformed | parse-failed (any page) |
| T9 | `IssueComment` or `PullRequestReview` without `databaseId` after the boundary | parse-failed |
| T10 | Same node without `databaseId` before the boundary | Not inspected; no escalation |
| T11 | No transition for the head | Empty sets, `_occupancy_boundary_found=0` |
| T12 | A, B, A transitions | Last boundary governs |
| T13 | Boundary on page 1, comments on page 2 | Comments included |

Ronda's suite (ported, H13; V32) already holds the timeline rows T1, T3 to
T7, T9 (the `IssueComment` node only), T11 and T12 and the marker rows E1,
E4, E13 (other head), E14 (other platform), E15 (blank reason), E17 (mismatch) and E18 (bot); every other row
is a new case in Area 3b, 2 or 6. Ronda's `marker_not_first_line` is E4, not
E5: its prefix `'Quoting an old note:\n'` passes through `jq --arg`, so the
`\n` is a literal backslash and `n` and the marker stays on line 1. E5 needs
its own case with a real newline. The implementation PR body maps each E and
T row to its named case.

**Suppression semantics.** The waiver works like a suppression directive, so:

- Recognized directive: only `reviewer-waiver:v1` with
  `"platform":"codex-github"`. The override marker, other versions and other
  platforms are not waivers.
- Placement: the first line of a PR conversation (issue) comment, after only
  spaces or tabs. The PR body, review bodies and inline review comments are
  not read for it.
- Multiple directives: two on one line are not recognized at all (E8); across
  comments the newest valid one from an authorized author wins (E19), and it
  must still pass occupancy (P6).

### Concurrent-event-source addendum

Not applicable. The gate is a single sequential shell process with no
listeners, timers or async queues. The relevant race (a waiver removed, a
push, or a new Codex review between the first check and the label write) is
handled by the existing pre-apply revalidation, which re-runs
`comment_only_reviewer_verdict` and the head check (P8).

### Complex workflow decision-gate matrix

This is a decision-gate change.

| Element | Coverage |
| --- | --- |
| Gate inputs | Occupancy timeline read; Codex reviews on the head; conversation comments (verdict, notices, marker); author type and live permission; finding scan; later platforms in the same run |
| Allowed outcomes | `labeled` / `would-label` with `codex-github:waived`; refused `reviewer-check-absent`, `blocking-findings`, `reviewer-unavailable`; escalate `codex-occupancy-timeline-fetch-failed`, `codex-occupancy-timeline-parse-failed`, `issue-comment-fetch-failed`, `issue-comment-parse-failed`, finding-scan codes |
| Required next actions | Labeled: continue the readiness flow. Refused absent: a human may post a waiver for the current head, or Codex reviews it. Refused blocking or unavailable: fix findings or restore Codex; a waiver does not help. Escalate: fix the read and re-run; no label |
| Rows | Spec matrix rows 1 to 11 mapped to code in P7 |
| Mirror surfaces | Protocol 93 section (P13); `apply-readiness-labels.sh` usage text (P9); `workflow-lib.sh` helper headers (P2, P3); changelog fragment (P12). Protocol 91 is not changed: AC12 scopes the protocol update to Protocol 93, and Protocol 91 Step 7b keeps its existing reason list. Not mirrored: agent and skill files, because none names the #2116 marker today (V11), so none needs the waiver marker |
| Examples | The marker example in Protocol 93 and the usage text; both use a placeholder head, never a real one |

### Traceability

| AC | Implementation | Tests | Smoke step |
| --- | --- | --- | --- |
| AC1 | P3, P7 row 11, P9 | Areas 1, 5 | 2 |
| AC2 | P2, P3 | Areas 2, 3, 3b | 3 |
| AC3 | P6 | Areas 2, 4 | 4 |
| AC4 | P7 rows 3, 9 | Areas 1, 2 | 5 |
| AC5 | P5, P7 row 7 | Areas 2, 6 | 6 |
| AC6 | P4 | Areas 2, 6 | 7 |
| AC7 | P2 helper 2 | Areas 2, 3, 3b | 8 |
| AC8 | P8 | H11 cases | 9 |
| AC9 | P4, P9, P11 item 9 | Unchanged suites, Areas 5, 6 | 10, 14 |
| AC10 | H13, P14 | New suite, planted proofs | 11 |
| AC11 | P2 | Unchanged override suites, Area 3b | 12 |
| AC12 | P12, P13 | Doc and fragment lint | 13 |

**Smoke test runbook**: `docs/testing/workflow/2276-codex-github-reviewer-waiver.smoke-test.md`

**Regression suite**: the repository's regression suite is the workflow test
suites above; no separate regression spec is needed.

---

## Seed Data

No database. Test data is synthetic JSON served by the stubbed `gh`:

| Entity | Values / Scenario | File |
| --- | --- | --- |
| Head SHAs | `aaaa111` + 33 zeros (current), `bbbb222` + 33 zeros (other), as Ronda | `test-reviewer-waiver.sh` |
| Authors and permissions | `maintainer=admin writer=write reader=read`; `outsider` 404; configurable 502 logins | `test-reviewer-waiver.sh` (wraps the fixture `gh`) |
| Waiver comments | `_waiver <login> <type> <head> [platform] [by] [prefix]`, id 9101 | `test-reviewer-waiver.sh` |
| Timelines | `MOCK_OCC_TIMELINE` node lists; `MOCK_OCC_TIMELINE_RAW` raw responses | `test-reviewer-waiver.sh`, fixture (H10) |

---

## Documentation Updates

- [ ] `docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md`
  — new section (P13).
- [ ] Checked, no change: P95 line 723 (it lists examples of the same helper's
  refusals and stays true); `docs/best-practices/3-testing.md` line 111 (the
  query literal is unchanged); the 1462 smoke runbook (historical);
  `AGENTS.md`, `REVIEW.md` and `docs/project/` (no readiness rule is stated
  there).

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| Shared-helper refactor changes override output or `gh` argv | Low | High | Byte-identical key order and argv (P2); override suites run unedited (S2); Area 3b pins the override lead |
| Shape guard false-escalates on real GitHub responses | Low | Medium | Guard only rejects errors, non-array nodes and no pages; smoke step 14 runs a read-only `--dry-run` against a real PR |
| An agent posts the marker on a human's token | Low | High | Protocol 93 rule (P13); checkpoint review; out of reach of code, as for #2116 |
| New BR6 escalations surprise consumers | Low | Low | Only on unreadable timelines; changelog names both deltas (P12) |
| Matrix digests change through fixture edits | Medium | Medium | Rule 6 record S1; partition coverage run |
| Extra API calls on the codex no-verdict path | Medium | Low | One timeline, one comment and one lookup read; only on that path |
| Unrecognized Codex notice wording lets a waiver through | Low | Low | Waiver is an explicit human acceptance; record B |

---

## Code Samples

```bash
# Illustrative — adapt during implementation.
# P2 helper 3 (newest authorized candidate).
workflow_human_marker_newest_authorized() {
  local repo="${1:-}" mode="${2:-}" candidate login permission rc
  case "$mode" in skip-author|fail-closed-except-404) ;; *) return 1 ;; esac
  while IFS= read -r candidate; do
    [ -n "$candidate" ] || continue
    if ! login="$(printf '%s' "$candidate" | jq -r '.by // ""')"; then
      [ "$mode" = skip-author ] && continue
      return 1
    fi
    [ -n "$login" ] || continue
    rc=0
    permission="$(workflow_human_marker_author_permission "$repo" "$login" "$mode")" || rc=$?
    case "$rc" in 0) ;; 1) continue ;; *) return 1 ;; esac
    case "$permission" in
      admin|maintain|write) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}
```

```bash
# Illustrative — adapt during implementation.
# P7 waiver block (rows 7 to 11), between the rc 2 refusal and the
# reviewer-check-absent fallthrough of comment_only_reviewer_verdict.
if [ "$platform_arg" = "codex-github" ]; then
  _occupancy_out="[]"
  _occupancy_reviews_out="[]"
  codex_current_occupancy_comment_ids
  _waiver_notice_occupancy="null"
  [ "$_occupancy_boundary_found" = 1 ] && _waiver_notice_occupancy="$_occupancy_out"
  if codex_unavailability_notice_present "$bot_login_arg" "" "" "$_waiver_notice_occupancy"; then
    reviewer_report="${platform_arg}:review"
    refuse "reviewer-unavailable"
  fi
  if reviewer_waiver_json="$(workflow_reviewer_waiver_json "$repo" "$pr_number" "$head_sha" codex-github)" &&
      waiver_in_current_occupancy "$reviewer_waiver_json"; then
    count_reviewer_blocking_findings "$bot_login_arg" "" "" "$platform_arg" 1
    if [ "$scan_blocking_count" -gt 0 ]; then
      reviewer_waiver_json='null'
      annotate_needs_fixes_best_effort
      blocking_count="$scan_blocking_count"
      reviewer_report="${platform_arg}:review"
      refuse "blocking-findings"
    fi
    reviewer_waiver_platform="$platform_arg"
    reviewer_started_at=""
    return
  fi
  reviewer_waiver_json='null'
fi
```

---

## Implementation Order

Commit after each completed step that leaves the suites green; never commit a
plant.

1. **Preflight (S4).** Re-run V1, V11 to V14 and V24 on the implementation
   base. If the base moved past `0d96c775` and any of the P1 files or the V11
   to V14 call sites changed, record `Stale or conflicting` and stop for the
   parent; otherwise record `Still valid` in the PR body.
2. **Shared helpers and override wrapper (P2).** Edit `workflow-lib.sh`; run
   `test-pr-review-loop-human-override.sh`, `test-item-completion-self-check.sh`
   and `test-apply-readiness-labels.sh` unedited; all green. Commit.
3. **Waiver wrapper (P3)** plus the suite skeleton with Areas 3 and 3b.
   Commit.
4. **Occupancy parse (P4)** plus the fixture changes (H10) and the timeline
   cases (Area 2 timeline rows, Area 6). Run the readiness suite to confirm
   no existing case changes (V19). Commit.
5. **Waiver path (P5 to P9)** with the usage text, Areas 1, 2, 4 and 5, and
   the AC8 cases (H11). Commit.
6. **Docs (P13).** Commit.
7. **Changelog fragment (P12)**, copied verbatim; run
   `bash scripts/development-workflow/changelog-fragments.sh validate`.
   Commit.
8. **Planted proofs (P14, S3).** Run each plant, record the results for the
   PR body, restore.
9. **Full verification (S1, S2).** Every suite and lint named in Testing
   Strategy; the S1 and S2 checks; the smoke runbook steps.
