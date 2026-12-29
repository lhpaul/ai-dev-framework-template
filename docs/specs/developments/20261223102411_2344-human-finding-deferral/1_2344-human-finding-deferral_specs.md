# Human Deferral of a Blocking Reviewer Finding — Spec

---

## Overview

A maintainer sometimes agrees with a blocking finding but decides to fix it in a follow-up item instead of in the pull request that raised it. Today the automated reviewer loop has no way to record that decision, so the pull request stays blocked, its completion guard stays red, and the only way out is a manual merge outside the gates. This feature lets a human with write access defer one named finding, on one commit, to a named follow-up item, so the pull request finishes through its normal path with the decision on record. It also publishes the full text of every blocking finding from the local AI reviewer, so the human can decide without running the reviewer again.

In this document:

- **Local AI reviewer** is the reviewer configured as `local-ai-reviewer`.
- **Head** is the latest commit of the pull request.
- **Loop summary** is the summary comment the reviewer loop keeps on the pull request.
- **Recorded verdict** is the latest completed verdict the local AI reviewer returned for the current head, as the loop recorded it.
- **Deferral** is the human's comment that defers one finding.

---

## Use Cases

### Use Case 1: Read a blocking finding on the pull request

**Actor**: Maintainer
**Preconditions**: The local AI reviewer returned at least one blocking finding for the head.

**Steps**:

1. The maintainer opens the loop summary on the pull request.
2. The maintainer reads each blocking finding.

**Postconditions**: The maintainer knows what each finding says and how to refer to it, without running the reviewer.

**Information shown**:

- For each blocking finding: its identifier, its file and line when the reviewer gave them, and its text.
- Whether the finding can be deferred.

**Considerations**:

- A long text is collapsed under its identifier and location.
- When all the texts do not fit in one comment, texts are cut and each cut is stated. Identifiers and locations are never cut.

---

### Use Case 2: Defer a finding to a follow-up item

**Actor**: Maintainer with write, maintain or admin permission
**Preconditions**: The loop summary lists the finding for the current head, and a follow-up item exists for the work.

**Steps**:

1. The maintainer posts a pull request comment that opens with the deferral marker, naming the reviewer, the head, the finding identifier, the follow-up item and the reason.
2. The loop runs again on the same head, started by an operator or an agent.
3. The loop checks the deferral and applies it to the recorded verdict.

**Postconditions**: The finding no longer blocks this head. When nothing else blocks, the loop finishes clean and the completion guard turns green through its normal path.

**Information shown**:

- A "Deferred by human decision" section in the loop summary with the finding identifier, location and text, who deferred it, the reason, the follow-up item and a link to the comment.

**Considerations**:

- To defer several findings, the maintainer posts one comment per finding.
- Any finding that is not deferred still blocks and stays listed as blocking.

---

### Use Case 3: Push after deferring

**Actor**: Pull request author (human or agent)
**Preconditions**: A finding is deferred on the current head.

**Steps**:

1. The author pushes a new commit.
2. The loop runs on the new head and the local AI reviewer reviews it.

**Postconditions**: The earlier deferral has no effect on the new head. If the reviewer reports the finding again, it blocks until it is fixed or a human defers it for the new head.

---

### Use Case 4: Audit a deferral

**Actor**: Maintainer or auditor
**Preconditions**: A pull request finished with at least one applied deferral.

**Steps**:

1. The auditor reads the loop summary or the pull request disposition comment.

**Postconditions**: The auditor can tell which findings were merged unresolved, who decided it, why, and where the work continues.

---

## Business Rules

### The deferral

- **BR1**: A deferral covers exactly one finding on exactly one head. It names the reviewer, the full head commit, the finding identifier, the follow-up item and the reason, and all five are required.
- **BR2**: The deferral is written as a comment whose first line is the marker below. Only spaces or tabs may come before it on that line. Free text may follow on later lines.

  ```text
  <!-- reviewer-finding-deferral:v1 {"platform":"local-ai-reviewer","head":"<full 40-character head SHA>","finding":"<identifier from the loop summary>","follow_up":"<tracker reference>","reason":"<why it is deferred>"} -->
  ```

- **BR3**: A deferral is valid only when its author is a human GitHub user, not a bot or app, who has write, maintain or admin permission at the moment it is read. An optional `by` value must match the author. The comment must have been posted after the head last became the pull request's head, so a deferral does not come back to life when a commit is pushed away and later restored.
- **BR4**: Only findings of the local AI reviewer can be deferred.
- **BR5**: The finding is named by the identifier the loop summary shows. A path and line is not accepted, because it can match more than one finding.
- **BR6**: The follow-up is an issue number (`#123`), a qualified issue (`owner/repo#123`), a GitHub issue URL or a tracker identifier (`ENG-123`). It cannot be the pull request itself. The loop checks its form, not whether the item exists or is open; the completion self-check does that later (BR24).
- **BR7**: When several valid deferrals name the same finding on the same head, the newest one is used. If it stops being valid, an older one that is still valid keeps the finding deferred.
- **BR8**: If the comments, the author's permission or the history of the head cannot be read, no deferral is applied. An author who is not a collaborator only invalidates that author's deferrals.
- **BR9**: Agents never post or edit a deferral, even when they run with the owner's credentials. The loop only reads deferrals.
- **BR10**: These validity rules match the existing codex-github waiver (#2276), including its rule about when the comment was posted. Checks common to both are shared, not written twice.

### Applying it

- **BR11**: The local AI reviewer must have returned a verdict on the current head. A deferral never replaces a review that did not run, failed, timed out or gave no verdict.
- **BR12**: Posting, editing or deleting a deferral never causes a new review by itself, and does not count as a change to the review evidence, for the loop or for readiness. The loop applies deferrals to the recorded verdict.
- **BR13**: When the recorded verdict has at least one blocking finding, valid deferrals cover all of them, and no other review evidence has changed since that verdict (BR25), the loop uses that verdict without running the local AI reviewer again, unless the operator explicitly asks for a fresh review. This spends no review cycle and is allowed when the cycle limit is already reached. A result that is clean only because of deferrals does not make the head ineligible for a fresh review.
- **BR14**: When some blocking finding is not deferred, the result stays "needs fixes" and the existing rules decide whether the reviewer runs again.
- **BR15**: If the reviewer runs again on the same head, the new verdict becomes the recorded one. A finding keeps its identifier only when its location and text are unchanged. A finding with another identifier needs its own decision.
- **BR16**: If one identifier matches more than one finding in the recorded verdict, a deferral naming it has no effect. The loop summary marks those findings as not deferrable; the way out is a fix or the human override (#2116).
- **BR17**: Blocking entries that the framework adds itself, such as verification evidence that was not verified, cannot be deferred. The loop summary marks them as not deferrable. A "needs fixes" verdict that lists no blocking finding, or whose list does not match its own count, cannot be deferred either.
- **BR18**: Deferred findings do not count as blocking, nor toward the rule that stops the loop after repeated rounds of small findings.
- **BR19**: Every other reviewer, check and gate keeps its own result. A deferral does not make another reviewer's finding, a failing check or an unresolved review thread pass.
- **BR20**: When a valid human override (#2116) covers the local AI reviewer on the head, the override applies as it does today and deferrals are not consulted.

### After the loop

- **BR21**: Readiness labels, the completion self-check and the delegated merge gate accept a verdict that depends on deferrals when every deferred finding still has a valid deferral at the moment they read it, and refuse it otherwise as they do for an unresolved finding. Each one learns that a verdict depends on deferrals from the loop's own record, not from what its caller reports. If it cannot tell, or cannot read the deferrals, it refuses.
- **BR22**: The completion guard reports the latest loop summary. If a deferral is removed after a clean summary, the guard changes only when the loop runs again; BR21 protects readiness and delegated merge in the meantime. That next run checks the deferrals again and never reuses the earlier clean result without doing so.
- **BR23**: A deferral grants no merge authority, satisfies no human checkpoint and does not change the pull request's risk level.
- **BR24**: The follow-up named by an applied deferral is reported as deferred work in the completion self-check, so the existing checks apply: this pull request must not close it, and it must be open. A follow-up in another repository or given as a URL is resolved to its issue first. When its state cannot be read, the self-check reports it as unavailable, not as passed.
- **BR25**: Other evidence that changes after the verdict, such as the pull request description or an ordinary comment, keeps its current effect: readiness refuses the older verdict, and the next loop run reviews the head again. If the loop cannot tell whether the evidence changed, it treats it as changed. BR15 decides whether each deferral still applies.

### Publishing findings

- **BR26**: The loop summary publishes every blocking finding of the local AI reviewer for the current head, on every pull request type, whether or not a deferral exists.
- **BR27**: Published text goes through the existing secret redaction. It is shown as inert text: it cannot create a marker, alter the loop's own records, notify users or break the summary's layout.

---

## Decision Matrix

Inputs are the local AI reviewer's state on the head and the deferrals. Rows are evaluated in order and the first match wins. Blockers from other reviewers and gates are not a column: BR19 and the note under the table cover them.

| # | Local AI reviewer on the head | Deferrals for the head | Outcome for this reviewer | Next action |
| --- | --- | --- | --- | --- |
| 1 | Valid human override | Any | Skipped by override, as today | Continue with the other reviewers |
| 2 | Operator asked for a fresh review | Any | Decided by the new attempt through rows 3 to 10 | Run the reviewer within the existing cycle limits; if they refuse it, the existing refusal stands |
| 3 | No completed verdict that can be read (not run, failed, timed out, asked for a re-run, unreadable record) | Any | As today | The existing run, wait, retry or escalation rules apply |
| 4 | Completed verdict, but other review evidence changed since, or this cannot be determined (BR25) | Any | Decided by the new attempt through rows 3 to 10 | Run the reviewer under the existing rules |
| 5 | Clean | Any | Clean | Continue; deferrals are not needed and not listed |
| 6 | Needs fixes, but no blocking finding is listed or the list does not match its count | Any | Needs fixes; deferrals have no effect | Operator asks for a fresh review |
| 7 | Blocking findings, at least one not deferrable (BR16, BR17) | Any | Needs fixes | Resolve that entry; valid deferrals are still listed |
| 8 | Blocking findings, all deferrable | Valid for all | Clean, with deferrals listed | Continue without a new review |
| 9 | Blocking findings, all deferrable | Valid for some | Needs fixes for the rest | Fix the rest, or a human defers them |
| 10 | Blocking findings, all deferrable | None valid (absent, malformed, other head, posted before the head returned, other finding, no permission, unreadable) | Needs fixes | Fix, or a human posts a valid deferral |

A clean outcome here is only this reviewer's outcome. The whole loop is clean only when the other reviewers and gates also pass (BR19).

**Surfaces that must agree with this matrix**: the reviewer loop and its summary, the second local pass before the ready phase, the reuse of an earlier result on the same head, the gate that holds back expensive reviewers, the completion guard (through the summary), readiness labels, the completion self-check, the delegated merge gate, the pull request disposition comment, and Protocol 93.

**Examples**:

- Two blocking findings, one deferred: row 9. The summary lists one deferred and one blocking finding, and the guard stays red.
- One blocking finding, deferred, then a push: the new head has no verdict, so row 3 applies.
- One blocking finding, deferred by a user with read permission: row 10.

---

## Operational Visibility

- **Loop summary**: shows blocking findings with their text, and a "Deferred by human decision" section when at least one deferral is applied. The section is absent otherwise.
- **Loop history**: the record for the head keeps each applied deferral: finding, author, reason, follow-up and comment.
- **Pull request disposition**: the disposition comment lists each applied deferral with its follow-up.
- **Documentation**: Protocol 93 describes the deferral next to the override (#2116) and the waiver (#2276), and says how it relates to the readiness-check exceptions proposed in #2264.

---

## Acceptance Criteria

- [ ] **AC1**: On a pull request whose only blocking finding has a valid deferral, the next loop run on the same head, with no other change to the review evidence, finishes clean, does not run the local AI reviewer again, and the completion guard turns green. This also holds in a repository that runs reviewers after the pull request leaves draft.
- [ ] **AC2**: That loop summary has a "Deferred by human decision" section with the finding identifier, location, text, author, reason, follow-up item and a link to the comment. The same cut rule as AC15 applies to the text.
- [ ] **AC3**: A deferral has no effect when its author lacks write permission, is a bot or app, or does not match the optional `by` value.
- [ ] **AC4**: A deferral that names another head has no effect, and a push after a valid deferral makes the finding block again if the reviewer reports it on the new head. After pushing from commit A to B and back to A, a deferral posted during the first A has no effect.
- [ ] **AC5**: A deferral has no effect when it names an unknown identifier, a path and line, an identifier shared by two findings, or a reviewer other than the local AI reviewer.
- [ ] **AC6**: A deferral has no effect when a required value is missing or empty, the follow-up does not have an accepted form or is the pull request itself, or the marker is not on the comment's first line.
- [ ] **AC7**: With two blocking findings and one valid deferral, the loop result is "needs fixes"; the summary lists one finding as blocking and the other as deferred.
- [ ] **AC8**: When comments, permissions or the history of the head cannot be read, no deferral is applied and the finding still blocks.
- [ ] **AC9**: A deferral on a head where the local AI reviewer has no completed verdict does not make the loop clean.
- [ ] **AC10**: The loop summary marks as not deferrable a blocking entry added by the framework and findings that share an identifier, and a deferral that names one of them has no effect.
- [ ] **AC11**: Posting, editing or deleting a deferral does not by itself start a new review or spend a review cycle, and a fully deferred verdict with no other change to the review evidence finishes clean even when the cycle limit is reached.
- [ ] **AC12**: When the reviewer runs again on the same head, a finding with the same location and text keeps its identifier and its deferral, and a finding whose text changed blocks.
- [ ] **AC13**: A blocking finding from another reviewer, a failing check or an unresolved review thread still blocks when every local AI reviewer finding is deferred.
- [ ] **AC14**: After a clean result that depends on a deferral, deleting the comment, removing the author's write permission or making the deferrals unreadable makes readiness labels, the completion self-check and the delegated merge gate refuse, even when the caller reports the verdict as clean.
- [ ] **AC15**: The loop summary shows the text of every blocking local AI reviewer finding, collapses a text longer than 500 characters, and states each cut when the texts do not fit in one comment.
- [ ] **AC16**: A finding whose text contains a secret, a deferral marker, a loop record marker, a user mention or a closing details tag is published redacted and inert, and changes neither the loop's records nor the summary layout.
- [ ] **AC17**: The pull request disposition comment lists each applied deferral with its follow-up, and the completion self-check reports a problem if the pull request would close that follow-up or it is already closed, for every accepted form in BR6.
- [ ] **AC18**: With a valid human override on the head, the result is the same as today whether or not deferrals exist.
- [ ] **AC19**: Protocol 93 documents the marker, its validity rules, the decision matrix and the rule that agents never post it.
- [ ] **AC20**: Automated tests cover every other criterion except AC19, and the implementation pull request adds a changelog fragment.
- [ ] **AC21**: After a clean result that depends on valid deferrals, and with every other gate passing, readiness labels are applied and the completion self-check and the delegated merge gate accept the local AI reviewer's verdict.
- [ ] **AC22**: A "needs fixes" verdict with no listed finding, or whose list does not match its count, stays "needs fixes" whatever deferrals exist.
- [ ] **AC23**: After a deferral is removed, and if no other review evidence changed (BR25), the next loop run on the same head reports "needs fixes" and the guard turns red, unless another valid deferral covers the finding.
- [ ] **AC24**: With two valid deferrals for the same finding and head, the summary shows the newest one.
- [ ] **AC25**: A deferred finding does not count toward the small-findings stop.
- [ ] **AC26**: A fully deferred verdict leaves the pull request's risk level, pending human checkpoints and merge authority unchanged.
- [ ] **AC27**: When the operator asks for a fresh review of a fully deferred head, the reviewer runs within the existing cycle limits and the new verdict decides the result.
- [ ] **AC28**: After a clean result that depends on a deferral, editing the pull request description makes readiness refuse, and the next loop run reviews the head again without an operator request.

---

## Out of Scope (MVP)

- **Deferring findings of other reviewers.** The brief's marker has a reviewer field, but the reported problem is specific to the local AI reviewer. Other reviewers post their findings on GitHub, where they already have their own resolution paths. The field stays in the marker so support can be added later. Human confirmation requested when this spec is reviewed.
- **Naming a finding by path and line.** The brief allows either an identifier or a path and line; this spec keeps only the identifier (BR5).
- Creating the follow-up item, or having the reviewer loop check that it exists or is open. The completion self-check does that check (BR24).
- Readiness-check exceptions (#2264). This feature adds none and does not depend on them.
- Changing what the local AI reviewer reports as blocking, including recorded open questions on specs (#1752).
- Explaining in the loop summary why an invalid deferral was not applied. The finding stays listed as blocking.

---

## Coverage Matrix

| Brief objective | Covered by |
| --- | --- |
| Human defers a specific finding on a specific head, with reason and follow-up | AC1, AC2, AC4 |
| Deferred finding is non-blocking and listed; loop clean and guard green through the normal path | AC1, AC2 |
| Publish the text of every blocking local AI reviewer finding, collapsed if long | AC15, AC16 |
| Agents never post the marker | BR9, AC19 |
| Head-bound, human author with write access, reads fail closed, shared validation | AC3, AC4, AC8, BR10 |
| Covers only the named finding; any other finding still blocks | AC5, AC7, AC13 |
| Not a waiver of the reviewer | AC9, AC22 |
| Disposition and audit trail show the deferral and follow-up | AC2, AC14, AC17, AC21 |
| No effect for a non-writer, another head or a different finding | AC3, AC4, AC5 |
| Protocol 93 documents the marker next to #2116, #2264 and #2276 | AC19, Operational Visibility |
| Tests and changelog fragment | AC20 |
| Marker names other platforms, or a path and line | Out of Scope |
