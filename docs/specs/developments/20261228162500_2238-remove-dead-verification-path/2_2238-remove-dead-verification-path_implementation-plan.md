# Remove the Dead Verification Path — Implementation Plan

**Spec**: [spec](1_2238-remove-dead-verification-path_specs.md)
**Smoke test runbook**: [runbook](../../../testing/workflow/2238-remove-dead-verification-path.smoke-test.md)

---

## Summary

**Approach**: delete the verification path from the consumer side to the producer side, in one pull request. Functions that also serve live behavior are reduced, not deleted. The same tests run against the code before and after the change, so "no verdict changes" is measured and not argued.

**Estimated complexity**: M

**Rationale**: the edits are deletions with known locations, but they touch the reviewer loop, readiness, the local reviewer, three presets and their suites. Most of the effort is classification evidence and tests.

**Dependencies**: None. #2239 is merged (#2389).

---

## Verification Log

Searches and reads ran at `origin/develop` `957bdb89`. Paths without a folder are under `scripts/development-workflow/`; test files are under its `tests/`.

| ID | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Files that use a removed name | Search S1 | Every file listed is covered in Layer-by-Layer Changes, Testing Strategy or Documentation Updates |
| V2 | The path cannot start today | `git grep -n verification_only -- scripts/development-workflow ':!scripts/development-workflow/tests'` | The only producer is `apply-readiness-labels.sh:531`, a literal `False`. All other hits compare it with `true` |
| V3 | Who supplies a verification request | `git grep -n LOCAL_AI_REVIEWER_VERIFICATION_REQUEST_ID -- . ':!docs/specs' ':!CHANGELOG.md'` | Set only at `pr-review-loop.sh:6539`, inside the path, and in `test-local-ai-reviewer.sh`. No document mentions it |
| V4 | Consumers of the units that change | Searches S2 | Listed in [Consumers of the reduced units](#consumers-of-the-reduced-units) |
| V5 | Producers of a framework entry | `git grep -n 'ORIGIN=framework' -- . ':!docs/specs' ':!CHANGELOG.md'` | One producer, `local-ai-reviewer.sh:1795`; the rest is help text and tests |
| V6 | Prose that describes the path without a removed name | Search S3, then a manual read | Passages listed in [Layer-by-Layer Changes](#layer-by-layer-changes), [Changed tests](#changed-tests) and [Documentation Updates](#documentation-updates). Hits in files that none of the three lists are the merge-recovery rule ("explicit verified recovery"), the title of issue #2116 quoted as data in `test-run-epic-policy-recommender.sh`, which stays, or unrelated text |
| V7 | Design opt-in | `workflow_design_opt_in "$PWD"` | `not_opted_in` |
| V8 | Suites before the change | Each suite with a changed or new case, run once. `test-pr-agent-inline-code.sh` ran without `--image-smoke` | All exit 0 |
| V9 | `test-pr-review-loop-finding-deferral.sh`, comment change only | Run beside four other suites, then alone | Three cases failed under that load, one with exit 141 (closed pipe); alone it exits 0. The implementer runs it alone before reading a failure as a regression |

S1, also the check for AC1:

```bash
git grep -lE 'verification_only|verification_pending|verification_request_id|LOCAL_AI_REVIEWER_VERIFICATION_REQUEST_ID|review_evidence_verification|evidence_verification|EVIDENCE_VERIFICATION_JSON|evidence_verifier|EVIDENCE_VERIFIER|EVIDENCE_REVIEW_FAILED_HEAD|VERIFICATION_LOCAL_REVIEWER_STATE|workflow_review_evidence_ledger_proof|_pr_agent_local_pending|_pr_agent_verification_dead_end|pr_agent_verification_requires_local_reviewer' \
  -- . ':!docs/specs/developments' ':!CHANGELOG.md' ':!changelog.d'
```

S2, one run per name:

```bash
for name in workflow_pr_agent_evidence_verdict _pr_agent_classify inspect-pr-agent \
  workflow_collect_review_evidence reviewer_loop_platform_evidence_metadata \
  reviewer_loop_stage_skip_output 'review-evidence-context\.py' \
  reviewer_loop_local_second_pass_failed_for_head pr_agent_bound_id \
  VERDICT_REASON _pr_agent_human_action LOCAL_AI_REVIEWER_REQUIRE_EVIDENCE; do
  git grep -nE -- "$name" -- . ':!docs/specs' ':!CHANGELOG.md'
done
```

S3, for prose without a removed name:

```bash
git grep -niE 'verification.only|ticket proof|matching proof|explicit.(current |matching )?(proof|verif)|verification evidence is missing|targeted (local|verification)|PR-Agent verification' \
  -- . ':!docs/specs' ':!CHANGELOG.md'
```

---

## Cross-Cutting Operational Assumption Check

### Not applicable

**Result**: `Not applicable` — the change sets no environment target, linked resource or configuration value.

---

## Piece Classification

This is the list the spec asks for, at `957bdb89`. "Row" is the row of the spec's [Piece classification](1_2238-remove-dead-verification-path_specs.md#piece-classification) table. The implementer repeats S1 and S2 on the commit the removal starts from, repeats them for a piece when a later base change touches a file that uses it, and copies the final list to the pull request with the commands (AC2).

| Piece | Uses outside the path | Row | Action |
| --- | --- | --- | --- |
| `verification_only` field of `--inspect-pr-agent` | None (V2) | 4 Dead | Remove the field |
| `--inspect-pr-agent` mode | The verdict it returns decides the loop and readiness | 3 Shared | Keep; it prints only `verdict` |
| `workflow_pr_agent_evidence_verdict` | Loop and readiness verdict | 3 Shared | Reduce |
| `workflow_review_evidence_ledger_proof` | None | 4 Dead | Remove |
| `_pr_agent_classify` | Loop verdict and evidence snapshot | 3 Shared | Reduce |
| `_pr_agent_verification_dead_end`, `_pr_agent_local_pending`, the `needs_rerun` and `waiting_on_reviewer` arms they serve, `VERDICT_REASON`, and the `HUMAN_ACTION` read back from the classifier | None | 4 Dead | Remove |
| `reviewer_loop_local_second_pass_failed_for_head` | None once `_pr_agent_classify` is reduced. Three assertions in `test-pr-review-loop-staged-gates.sh` call it | 4 Dead | Remove; see [Changed tests](#changed-tests) |
| `pr_agent_bound_id` | None once the request argument is gone | 4 Dead | Remove |
| Loop output and history fields for the proof and its verifier | None | 4 Dead | Remove |
| `EVIDENCE_REVIEW_FAILED_HEAD` and the block that reads it | None. The recorder it calls has other callers and stays | 4 Dead | Remove |
| Functions that print or copy evidence metadata | They carry the snapshot and its manifest | 3 Shared | Reduce |
| Verification request, matcher call, framework entry and proof fields in `local-ai-reviewer.sh` | None (V3, V5) | 4 Dead | Remove |
| `deferral_dependent` mark on a recorded local verdict, which `_pr_agent_classify` also reads | `reviewer_loop_local_evidence_state` (`pr-review-loop.sh:12956`) | 3 Shared | Keep; only the read in `_pr_agent_classify` goes |
| `verify` command and `PROOF_SCHEMA` in `review-evidence-context.py` | None | 4 Dead | Remove |
| `snapshot` and `diff` commands, `workflow_collect_review_evidence`, the drift check, `LOCAL_AI_REVIEWER_REQUIRE_EVIDENCE`, the no-reuse rule for the two phrases | BR6 | 1 Kept by rule | Keep |
| Proof request in the three preset prompts | None | 4 Dead | Remove |
| The other evidence instructions in those prompts | BR7 | 1 Kept by rule | Keep word for word |
| Refusal to defer a framework entry (`local-finding-deferral.py`) | BR10 | 1 Kept by rule | Keep |

No piece is Undetermined at this revision. If the repeated search finds one, the implementer keeps it, records why and asks the maintainer before the pull request is marked ready (AC3).

`reviewer_loop_local_second_pass_failed_for_head` and `pr_agent_bound_id` are not in the spec's Removed names. They become unused only because of this removal, which Use Case 1 covers. Code that was already unused before this item is reported as a separate backlog item.

---

## Layer-by-Layer Changes

Line numbers are at `957bdb89`. Any `import`, local variable or temporary file left without a use by these edits is removed too.

### Readiness and shared library

- [ ] `apply-readiness-labels.sh:531` — print `{"verdict": …}` only. No classification rule changes.
- [ ] `workflow-lib.sh:6564` — `workflow_pr_agent_evidence_verdict <body>` runs `--inspect-pr-agent` and prints its verdict, or `escalate` when the inspection fails, as today. The repository, pull request, head and request arguments go away, and the comment above it stops describing an authenticated request.
- [ ] `apply-readiness-labels.sh:1701` — call it with the body only. Keep `|| escalate issue-comment-parse-failed`.
- [ ] `workflow-lib.sh:6123` — remove `workflow_review_evidence_ledger_proof` and its comment.

### Reviewer loop (`pr-review-loop.sh`)

- [ ] `_pr_agent_classify` (6498) — get the verdict. When it is `clean`, collect the evidence and print `EVIDENCE_SNAPSHOT_SHA256` if the collection succeeds. Print `VERDICT`. Two current outcomes stay: a failed `mktemp` gives `escalate`, and a failed collection leaves the verdict `clean` without a snapshot.
- [ ] 6487–6496 and 6575–6591 — remove the two dead helpers.
- [ ] 6605–6606 and 6757–6758 — remove the two arms in each phase. The loop still returns `needs_rerun` and "no verdict yet" from its other branches.
- [ ] 6599, 6662–6664 and 6814–6816 — print `REASON=pr_agent_ambiguous_review` directly.
- [ ] 6093, 6204, 6222 and 6238 — remove `pr_agent_bound_id`. The bound body and URL stay.
- [ ] 5281, 11833 and 12404–12418 — stop forwarding, printing and copying the proof and verifier. The metadata helper returns only the snapshot and manifest, so a proof in an older entry is not copied into a new one (BR9).
- [ ] 12787–12826 — build the record without proof and verifier, and remove the `EVIDENCE_REVIEW_FAILED_HEAD` block.
- [ ] 11599 — remove `reviewer_loop_local_second_pass_failed_for_head`.
- [ ] 12186–12188 — reword the comment: a recorded clean result is not reused when either phrase is present, so the review is classified again. The rule and the decision below it do not change.
- [ ] Help text 987–991 — remove the PR-Agent verification entry. Lines 985–986 on `ORIGIN=framework` stay (BR10).

### Local reviewer

- [ ] `local-ai-reviewer.sh:1364–1367`, 1395 and 1407 — remove the result file, the proof default, the request variable and the `verification_request_id` field of the context bundle. The evidence collection that starts at 1368 stays. In the cleanup at 1455 only `evidence_result_file` goes.
- [ ] 1771 — the condition keeps only `LOCAL_AI_REVIEWER_REQUIRE_EVIDENCE`.
- [ ] 1775–1796 — remove the matcher call and the framework entry.
- [ ] 1889, 1919 and 1968 — remove the proof from the evidence file and the output.
- [ ] Help text 119–123 — `ORIGIN` is `reviewer` for every entry this script emits; an entry with any other origin cannot be deferred.
- [ ] `local-claude-review-command.sh:359`, `local-codex-review-command.sh:36`, `local-http-review-command.sh:98` — remove the text from "If verification_request_id is positive" to "a statement that proof exists is not proof." The sentences before and after it stay word for word.
- [ ] `review-evidence-context.py` — remove `PROOF_SCHEMA`, `verify()` and the `verify` command; reword the module docstring.

The schema names `local_ai_reviewer_context.v1` and `local_ai_reviewer_evidence.v1` do not change. The release note names the removed fields.

### Synchronization manifests

- [ ] `sync-manifest.yaml:166` and `template/product-repo-injection/skeleton-manifest.yaml` (entry for `review-evidence-context.py`) — the notes stop mentioning verification. The entries stay.

### Consumers of the reduced units

| Unit | Consumer | Outcome after the change |
| --- | --- | --- |
| `workflow_pr_agent_evidence_verdict` | `_pr_agent_classify` | Same verdict: today the function returns the classifier's verdict whenever `verification_only` is not true, which is always |
| | Readiness, `apply-readiness-labels.sh:1701` | Same. `clean` is accepted, `needs_fixes` is refused, anything else is not a completed review |
| | Direct calls in `test-review-evidence-context.py` and `test-pr-review-loop-pr-agent-coderabbit.sh` | Replaced as [Two-revision comparison](#two-revision-comparison) says |
| `_pr_agent_classify` | Phase 1 and phase 3 `case` | `clean`, `needs_fixes` and `escalate` keep their arms. In phase 1, `none` keeps its path to the wait. |
| | Phase 2 wait loop | Same: it ends on any verdict other than `none` |
| | `sed -n '/^EVIDENCE_/p'` in both phases | Prints only the snapshot |
| `--inspect-pr-agent` | The function above; `test-pr-agent-inline-code.sh`, `test_pr_agent_inline_code.py`, `test-review-evidence-context.py` | Same `verdict`, one field less |
| `reviewer_loop_platform_evidence_metadata` | Stage-skip output, 12414 | Snapshot and manifest as today |
| | Retained local evidence, 11435 | Same |
| Platform record, 12787 | Loop history; every reader found by S1 is removed by this plan | Snapshot, manifest, timing, deferral and override fields as today |
| `review-evidence-context.py` | `workflow_collect_review_evidence` (`snapshot`), readiness 1452 (`diff`) | Unchanged |
| | `workflow-lib.sh:6157`, `local-ai-reviewer.sh:1780`, `pr-review-loop.sh:6562` (`verify`) | Removed with their callers |

One side effect is intended: after a clean PR-Agent review the loop no longer reads the token login, the comments and the collaborator permission to look for a proof. A failure of those reads already left the verdict unchanged.

---

## Testing Strategy

**Test types**: automated shell and Python suites, smoke runbook.

### Two-revision comparison

This is the evidence for BR2. It uses the finished tests and two versions of the code.

1. Create a disposable checkout of the base commit with `git worktree add --detach`.
2. Replace its `scripts/development-workflow/tests/` with the one from the implementation head.
3. Run the same suites in both checkouts.

**Naming rule**: a test that asserts something this item removes has a name that starts with `2238_removed_` (Python: `test_2238_removed_`). In the base checkout exactly those tests fail, which is also their failing-first proof. Every other test passes in both. In the head checkout all pass.

The rule applies to each assertion, not to a group: an assertion that also passes on the base code gets an ordinary name, even when it sits beside a `2238_removed_` one.

Two conditions keep the comparison honest:

- An assertion that stays keeps its expected value. Tests that compare the whole `--inspect-pr-agent` object compare its `verdict` instead, and one `2238_removed_` test asserts that `verdict` is the only field.
- Calls to `workflow_pr_agent_evidence_verdict` with the new argument would fail on the base code. Tests reach the verdict through the loop, readiness or `--inspect-pr-agent`, and one `2238_removed_` test covers the new argument.

### New tests

| Test group | File | Asserts | AC |
| --- | --- | --- | --- |
| Loop outcomes | `test-pr-review-loop-pr-agent-coderabbit.sh` | For a clean, a blocking and an ambiguous review, each found at once and found by waiting: result, reason, exit status and whether a snapshot is printed | AC5 |
| Reuse of a recorded clean PR-Agent result | `test-pr-review-loop-staged-gates.sh` | Unchanged evidence, changed evidence, and each of the two phrases | AC15 |
| History with proof fields | `test-pr-review-loop-staged-gates.sh` | The same history with and without the fields gives the same cycle counts and the same reuse decision | AC10 |
| `2238_removed_` history | `test-pr-review-loop-staged-gates.sh` | A new entry built from an older one with a proof has no proof fields. An ordinary test asserts that the older entry is unchanged | AC10 |
| Supplied proof | `test-local-ai-reviewer.sh` | A clean and a blocking response, with a valid, an unverified, a stale and a malformed proof, give the result, reason, exit status and counts of the same response without it | AC9 |
| `2238_removed_` request by hand | `test-local-ai-reviewer.sh` | With a clean response that has no proof, setting the variable changes neither the result nor the context bundle, and no proof line is printed. The base code turns that response into `needs_fixes` | AC8 |
| Unreadable evidence | `test-local-ai-reviewer.sh` | With `LOCAL_AI_REVIEWER_REQUIRE_EVIDENCE=1` it escalates; without it the result is accepted as today | AC7 |
| Instructions kept | The three preset suites | Every BR7 instruction is present | AC11 |
| `2238_removed_` instructions | The three preset suites | No proof schema, no `verification_request_id`, no "additional evidence_verification object" | AC11 |
| Framework entry named by a deferral | `test-local-finding-deferral.py` | An entry built with origin `framework` is not covered when a deferral names its identifier. The existing tests cover the two halves separately | AC12 |

### Changed tests

| File | Change |
| --- | --- |
| `test-review-evidence-context.py` | Remove the tests that only exercise `verify()`. In the manifest-drift, unavailable-context and deferral-comment tests, keep the snapshot assertions and drop the proof ones. Keep the classifier tests on `verdict`. Keep the shared-predicate variants through readiness: a proof in history, whatever its state, does not change a ticket-only review |
| `test-pr-review-loop-pr-agent-coderabbit.sh` | `2061_targeted_*`: keep the clean verdict, no local dispatch, reviewed head, persisted head, peer dispatch and readiness for the immediate and polled cases; remove `unverified`, `code`, `drift`, `waiting` and `skipped`, which differ only in a local result the loop never asks for. Keep `no_retry` and `retry`: a failed local review recorded on the head does not change a clean PR-Agent review. Remove `2116_verification_*`, which replaces the classifier's answer |
| `test-local-ai-reviewer.sh` | The `#2061` block loses the request variable. Keep full body, second page, bookkeeping, manifest and drift cases. Remove the "proof pending", "bookkeeping cannot supply proof" and `2344_framework_entry_origin` cases. The test that a reviewer cannot forge its origin stays |
| `test-local-ai-reviewer-pr-review-loop-dispatch.sh` | Keep snapshot and manifest forwarding; replace the proof case with a `2238_removed_` one |
| `test-pr-review-loop-staged-gates.sh` | Remove `2061_targeted_finding_records_failed_head` and `1656_s8c_failed_head_count`. `2045_retry_does_not_erase_failure` and `2061_same_sha_findings_retry_preserves_history` keep their assertion and count the entries with `jq` |
| `test-apply-readiness-labels.sh` | Keep the `2061_*` and `2064_*` cases: they are the AC6 and AC10 evidence for history with proof fields |
| `test-local-claude-review-command.sh` | T-C19 stops expecting the proof schema and the request name. T-C14 E13 stays: the preset passes a proof through (BR8) |
| `test-local-codex-review-command.sh`, `test-local-http-review-command.sh` | The proof-schema cases become `2238_removed_` ones |
| `test_pr_agent_inline_code.py`, `test-pr-agent-inline-code.sh` | Drop the field from the expected records. Run also with `--image-smoke` when the pinned image is available; otherwise record that it was not run |
| `test-pr-review-loop-human-override.sh`, `test-pr-review-loop-finding-deferral.sh` | Only the comments that mention PR-Agent verification |

The pull request lists each removed test with the reason it covered only the path (AC14).

### Existing suites

- Suites with changed cases: those in the two tables above.
- Suites that cover the changed files without changed cases: the ones `select-test-suites.sh` selects, including the readiness matrices for AC4 and AC6, and the manifest and hub-skeleton suites for the notes.

### Planted-violation proofs

Each plant is made in a disposable copy, the named tests fail, and they pass once it is removed. The pull request records file, line and both results.

| Plant | Must fail |
| --- | --- |
| The reduced verdict function returns `clean` for `escalate` | Readiness refusal of an independent verification request; loop outcome of an ambiguous review |
| `_pr_agent_classify` does not print the snapshot | Loop outcome of a clean review |
| The `LOCAL_AI_REVIEWER_REQUIRE_EVIDENCE` condition is removed | Unreadable evidence |
| One BR7 sentence is deleted from a preset | Instructions kept |
| The framework refusal is removed from `local-finding-deferral.py` | Framework entry named by a deferral |

**Coverage intent**: one class per behavior the spec promises to keep or remove. The existing classifier samples already cover the review formats, so no new format sample is added.

**Parser-risk**: Not applicable — no scanning or classification rule changes; one constant field is dropped from the output.

**Concurrent events**: Not applicable — no new event source or shared state.

### Acceptance criteria map

| AC | Evidence |
| --- | --- |
| AC1 | S1 after the change: only tests that prove BR5, BR7, BR8 or BR9, and the runbook of this item |
| AC2, AC3 | Classification list and commands in the pull request |
| AC4 | `1946_*` samples and the classifier tests, in the two-revision comparison |
| AC5, AC7 to AC12, AC15 | New tests above; the drift case that stays also covers AC7 |
| AC6 | `2103_*`, `2061_*` and `2064_*` readiness cases, in the two-revision comparison |
| AC13 | Documentation Updates and runbook step 4 |
| AC14 | Suite results and the list of removed tests |

---

## Seed Data

None. The suites create their fixtures.

---

## Documentation Updates

All describe the same behavior: a verification request inside the validated ticket analysis is informational, and any other one escalates to a human.

- [ ] `docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md`
  - Human override rules (508–510): the marker never acknowledges a PR-Agent `escalate` verdict, including one caused by a verification request.
  - Remove the paragraph on PR-Agent verification that needs a local pass (550–557).
  - "Findings that cannot be deferred": the rule covers an entry added by the framework; drop "when verification evidence is missing".
  - "Published evidence and verification": keep the snapshot, the ticket exception and the untrusted-data rules. Remove the proof predicate, the proof record, the `verification_only` sentence and the paragraph that sends other requests to the local reviewer; state that they escalate as `pr_agent_ambiguous_review`.
  - "Immutable cumulative persistence": remove the clause that requires explicit verification in the newest entry. History stays accounting evidence, not review authority.
- [ ] `docs/workflow/development-workflow/integrations/pr-agent.md` — "Ticket-analysis exception": drop the comparison with the proof prerequisite of #2061 and state the escalation.
- [ ] `docs/workflow/development-workflow/integrations/local-ai-reviewer.md` — the default prompt no longer has an evidence-verification request; `BLOCKING_<n>_ORIGIN` as in the command help.
- [ ] `docs/testing/workflow/2061-evidence-review-retry.smoke-test.md` — checks 2, 5, 6 and 7, the planted-violation rows and the head-binding paragraph describe only the behavior that stays.
- [ ] `docs/testing/workflow/2064-pr-agent-ticket-readiness.smoke-test.md`, `2070-pr-agent-inline-code.smoke-test.md` — remove the references to a ticket proof, the proof branch and the verification-only flag.
- [ ] `docs/testing/workflow/2344-human-finding-deferral.smoke-test.md` — step 7: a finding cannot forge its origin; no entry is added by the framework today.
- [ ] Command help of `pr-review-loop.sh` and `local-ai-reviewer.sh` — see Layer-by-Layer Changes.

In runbooks with recorded executions, only the clauses about the removed path are dropped. Results are not changed, and one line says that #2238 removed those clauses.

No `docs/project/`, `docs/best-practices/` or `AGENTS.md` change.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A deletion takes a live branch with it | Low | High | Classification before each deletion, two-revision comparison, planted proofs |
| A later change on `develop` starts using a piece | Low | Medium | Repeat S1 and S2 after each base sync that touches a listed file |
| A repository that synchronizes the framework reads a removed field | Low | Low | The fields are empty today; the release note names each one |
| A customized prompt still returns a proof | Medium | Low | The response is accepted and the proof ignored (BR8) |

**Reversal**: revert the implementation pull request. It migrates no data, and history written after it is readable by the earlier code.

---

## Implementation Order

1. Repeat S1 and S2 on the starting commit and update the classification list.
2. Write the new tests that do not assert a removal, and confirm that they pass on the current code.
3. Reduce `_pr_agent_classify` and `workflow_pr_agent_evidence_verdict`, and change the readiness call at `apply-readiness-labels.sh:1701` in the same commit; remove the helpers, arms and fields that lose their use in the loop and the library.
4. Drop the field from `--inspect-pr-agent`.
5. Remove the request, matcher call, framework entry and proof fields from `local-ai-reviewer.sh`, then `verify` from `review-evidence-context.py`.
6. Remove the proof request from the three presets.
7. Update and remove the existing tests; add the `2238_removed_` tests.
8. Repeat S1 and S2 until they show no new candidate.
9. Update the documentation and the manifest notes, then repeat S3 and read its hits: S1 cannot find prose without a removed name.
10. Run the two-revision comparison, the planted proofs, the selected suites and the smoke runbook.
11. Add `changelog.d/2238.removed.dead-verification-path.md` with this body:

    ```markdown
    - **The unused verification path of the reviewer loop is gone** (#2238): since #2069 no PR-Agent review could enter it, and no verdict changes. A verification request inside the validated ticket analysis is still informational, and any other one still escalates to a human. The local reviewer is no longer asked for a proof. For repositories that read them, these are removed: the output lines `EVIDENCE_VERIFICATION_JSON`, `EVIDENCE_VERIFIER`, `EVIDENCE_REVIEW_FAILED_HEAD` and `VERIFICATION_LOCAL_REVIEWER_STATE`; the fields `evidence_verification` (evidence file and loop history), `evidence_verifier` (loop history), `verification_request_id` (local reviewer context) and `verification_only` (`--inspect-pr-agent`); the reason `pr_agent_verification_requires_local_reviewer`; the variable `LOCAL_AI_REVIEWER_VERIFICATION_REQUEST_ID`; and the `verify` command of `review-evidence-context.py`.
    ```
