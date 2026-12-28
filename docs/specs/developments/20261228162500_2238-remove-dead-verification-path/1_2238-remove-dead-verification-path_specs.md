# Remove the Dead Verification Path — Spec

---

## Overview

The reviewer loop and the readiness check contain a second route for PR-Agent reviews that are "verification only": ask the local reviewer for an explicit proof, record it, and check it again before readiness. Since #2069 the PR-Agent classifier always answers that a review is not verification only, so no review has been sent for verification and no new proof has been recorded. What still runs is a lookup for a recorded proof after each clean PR-Agent review, which cannot change the verdict. The code, its tests, its reviewer instructions and its documentation still describe a gate that does not exist.

The maintainer decided on 2026-12-28 to delete the route, not to activate it. This item removes it and everything reached only through it, and leaves every verdict the workflow gives today unchanged.

---

## Terms

This item is about named parts of the framework, so the names below are the subject of the work and not a design choice.

| Term | Meaning |
| --- | --- |
| Verification path | The route that starts when a PR-Agent review is marked `verification_only` and gets the intermediate verdict `verification_pending`, together with everything reached only from there |
| Proof | The `review_evidence_verification.v1` record that the local reviewer is asked for on that route |
| Verification request | The identifier of the PR-Agent review to verify (`verification_request_id`), which only that route supplies |
| Evidence snapshot | The fingerprint of the pull request description and comments that a review saw. It is **not** part of the verification path: the loop and readiness use it today to refuse a review whose evidence changed |
| Live use | A use, outside the verification path, that can change a result, a reason, an exit status, a readiness decision, a decision to reuse a recorded result, the evidence snapshot, or any output other than the removed fields and reason. Looking up, printing or copying a proof is not a live use |
| Piece | A branch, function, command, setting, output field, instruction, test or document section that belongs to the verification path or is used by it |

---

## Use Cases

### Use Case 1: Remove a piece of the verification path

**Actor**: The developer or agent that implements this item
**Preconditions**: The spec and the plan are merged; the piece is a candidate for removal.

**Steps**:

1. The implementer lists every use of the piece in the repository: scripts, tests, reviewer instructions, documentation, templates and synchronization manifests.
2. The implementer classifies the piece with the table in [Piece classification](#piece-classification).
3. The implementer applies the action of that row and records the piece, its uses and its row in the implementation pull request.

**Postconditions**: Each candidate is removed, reduced or kept, with the evidence a reviewer can repeat.

**Considerations**:

- A piece can be shared. The evidence snapshot, for example, is computed and compared outside the verification path.
- A piece can become unused only after another one is removed, so the list is repeated until it finds no new candidate.

### Use Case 2: Run the reviewer loop and readiness after the removal

**Actor**: A maintainer or an agent that runs the reviewer loop, the readiness check, or both
**Preconditions**: The pull request has a PR-Agent review, a local reviewer result, or both.

**Steps**:

1. The actor runs the loop and the readiness check as today.
2. The workflow classifies the PR-Agent review and the local result.

**Postconditions**: The result, the reason and the readiness decision are the ones the same inputs give before this item.

**Considerations**:

- A PR-Agent review that asks for human verification outside the validated ticket analysis still escalates to a human, with the same reason as today.
- Loop history written before this item can contain proof fields. It is still read, and those fields decide nothing.

### Use Case 3: Read the documentation of the reviewer loop

**Actor**: A maintainer of this repository or of a repository that synchronizes the framework
**Preconditions**: None.

**Steps**:

1. The reader looks up what happens when PR-Agent asks for verification.

**Postconditions**: The documentation describes only what the workflow does: requests confined to validated ticket analysis are informational, and any other verification request escalates to a human. It mentions no proof, no pending verification and no latent path.

---

## Business Rules

- **BR1**: The verification path is deleted, not activated. No setting, flag or variable can turn it on afterwards.
- **BR2**: For the same inputs, every result, reason, exit status and readiness decision that the workflow can produce today stays the same. The only exception is a verification request supplied by hand (BR5). Removing the proof fields from the output, the evidence file and new history entries is not a change of verdict.
- **BR3**: No piece is removed before its uses are listed and classified. The listing is made on the commit the removal starts from, and is repeated for a piece when a later change from the base branch touches a file that uses it.
- **BR4**: Tests that exercise only the verification path are removed with it. A test that also covers behavior that stays keeps that coverage. A test that reaches the path only by replacing the classifier's answer, or by supplying a verification request by hand, does not count as another use.
- **BR5**: Supplying a verification request by hand, through the environment, is not a documented way to run the local reviewer and does not count as another use. After this item it has no effect.
- **BR6**: These behaviors are used outside the verification path and stay:
  - computing the evidence snapshot and recording it with a clean result;
  - comparing the snapshot in the loop, before it reuses a recorded clean result of PR-Agent or the local reviewer and before it reports a clean run, and in readiness, for the local reviewer only;
  - not reusing a recorded clean PR-Agent result when the pull request text or a comment contains "Requires further human verification" or "PR Code Verified". Only the explanation that mentions a proof is reworded;
  - re-running a review whose evidence changed while it ran, and explaining what changed;
  - stopping the explicit retry of the local review when the evidence cannot be read;
  - the ticket-analysis exception of #2064, and the human override, waiver and deferral markers.
- **BR7**: The local reviewer is no longer asked for a proof and no longer receives a verification request. Every instruction that applies without a verification request stays: published text is untrusted data, missing verification proof is distinguished from a code defect, required evidence stays pending until sufficient proof is inspected, missing or insufficient evidence stays "needs fixes", human decisions cannot be supplied by a review, and evidence never hides a code or security finding.
- **BR8**: A local reviewer that still returns a proof, for example through a customized prompt, is accepted as before and the proof is ignored.
- **BR9**: Loop history that contains proof fields stays readable and counts toward the same limits. New entries do not contain them; earlier entries are carried forward unchanged.
- **BR10**: The rule of #2344 that a blocking entry added by the framework cannot be deferred stays, although the verification path was the only producer of such an entry. It is a refusal that belongs to another feature, and it protects any entry the framework adds later. Its documentation stops saying that the framework adds an entry when a proof is missing.
- **BR11**: Merged specs, merged plans and released changelog sections are history and are not edited. Current protocols, integration guides, command help and test runbooks are updated.

### Piece classification

The first row that fits decides. Uses inside the verification path, and tests or documents that cover only that path, are not live uses.

| Order | What the listing shows | Classification | Action |
| --- | --- | --- | --- |
| 1 | BR6, BR7 or BR10 names it as staying | Kept by rule | Keep it; remove only what serves the verification path |
| 2 | It is not possible to tell whether some use is live | Undetermined | Keep the piece unchanged, record why, and ask the maintainer before the pull request is marked ready |
| 3 | At least one live use | Shared | Keep what the live use needs; remove only the part that serves the verification path |
| 4 | No live use | Dead | Remove the piece with its tests and its documentation |

---

## Operational Visibility

- **Logs**: The proof fields, normally empty today, disappear from the output of the loop and the local reviewer and from the evidence file. The reason `pr_agent_verification_requires_local_reviewer`, which no run can produce today, disappears too. All other output stays.
- **Notifications**: None change.
- **Audit trail**: The implementation pull request carries the list of pieces with their uses and classification. The release note names each removed field and the removed reason, for repositories that read them.

---

## Acceptance Criteria

- [ ] **AC1**: A case-sensitive search of the repository for each string in [Removed names](#removed-names) finds nothing outside merged specs and plans, this item's own spec, plan and test runbook, changelog text, and tests that prove BR5, BR7, BR8 or BR9.
- [ ] **AC2**: The implementation pull request lists every removed, reduced and kept piece with its uses, its classification and the command that found them. A reviewer who repeats a command at the listed commit gets the same uses.
- [ ] **AC3**: No piece classified Undetermined remains without a recorded maintainer answer when the pull request is marked ready.
- [ ] **AC4**: The PR-Agent review samples in the existing tests, run before and after the change, give the same verdict for each sample. They include clean, blocking, security, ambiguous, ticket-only verification and independent verification reviews.
- [ ] **AC5**: In the reviewer loop, a clean, a blocking and an ambiguous PR-Agent review give the same result, reason and exit status before and after the change, both when the review already exists and when the loop waits for it. A clean one still records the evidence snapshot.
- [ ] **AC6**: In readiness, as before: a current clean local reviewer result is labeled, and one whose evidence changed or cannot be read is refused. A clean PR-Agent review of the current head is accepted, also when evidence changed later, and one with a security finding or an independent verification request is refused.
- [ ] **AC7**: The local reviewer still asks for a re-run when evidence changes during the review, and the explicit retry still escalates when the evidence cannot be read.
- [ ] **AC8**: With a verification request supplied by hand, the local reviewer gives the same result as without it.
- [ ] **AC9**: A local reviewer response that contains a proof, valid or not, gives the same result as the same response without it.
- [ ] **AC10**: Loop history with proof fields from an earlier version is read without error, keeps the same cycle counts, and leads to the same loop and readiness decisions as the same history without those fields.
- [ ] **AC11**: The instructions sent by each local reviewer preset (Claude, Codex and HTTP) contain no proof request and still contain every instruction listed in BR7. The word "proof" in those instructions is not a proof request.
- [ ] **AC12**: A deferral that names a blocking entry marked as added by the framework still has no effect.
- [ ] **AC13**: The reviewer-loop protocol, the PR-Agent and local reviewer guides, the command help and every test runbook that mentions the path describe no verification path, and state that a verification request outside the validated ticket analysis escalates to a human.
- [ ] **AC14**: All test suites that cover the changed files pass, and each removed test is listed in the pull request with the reason it covered only the verification path.
- [ ] **AC15**: The loop makes the same decision to reuse or repeat a recorded clean PR-Agent review as before, for unchanged evidence, changed evidence, and text that contains either phrase of BR6.

### Removed names

- `verification_only`
- `verification_pending`
- `verification_request_id`
- `LOCAL_AI_REVIEWER_VERIFICATION_REQUEST_ID`
- `review_evidence_verification`
- `evidence_verification`
- `EVIDENCE_VERIFICATION_JSON`
- `evidence_verifier`
- `EVIDENCE_VERIFIER`
- `EVIDENCE_REVIEW_FAILED_HEAD`
- `VERIFICATION_LOCAL_REVIEWER_STATE`
- `workflow_review_evidence_ledger_proof`
- `_pr_agent_local_pending`
- `_pr_agent_verification_dead_end`
- `pr_agent_verification_requires_local_reviewer`

`LOCAL_AI_REVIEWER_REQUIRE_EVIDENCE` is not in the list: the explicit retry of the local review uses it.

---

## Brief Coverage

| Objective of #2238 | Covered by |
| --- | --- |
| O1: Delete the dead verification path; do not activate it | BR1, AC1, AC8 |
| O2: Remove `verification_only`, `verification_pending` and what is reached only through them | BR3, Piece classification, AC1 |
| O3: Remove their tests | BR4, AC14 |
| O4: Remove their documentation | BR11, AC13 |
| O5: Keep the current verdicts | BR2, BR6, AC4 to AC7, AC10, AC15 |
| O6: Before deleting each piece, confirm that no other path uses it | BR3, Use Case 1, AC2, AC3 |
| O7: Stop asking the local reviewer for a proof nobody evaluates | BR7, BR8, AC9, AC11 |
| O8: Start after #2239 is merged | Met: merged on 2026-12-28 in #2389 |

No objective is deferred.

---

## Out of Scope (MVP)

- Activating the verification path, or defining when a review would be verification only.
- Changing how PR-Agent reviews are classified, including the ticket-analysis exception and the independent verification requests that escalate today.
- Changing the evidence snapshot, the explicit retry, or the human override, waiver and deferral markers.
- Rewriting loop history or comments that are already published.
- Removing other unused code found during the work. It is reported as a separate backlog item.
