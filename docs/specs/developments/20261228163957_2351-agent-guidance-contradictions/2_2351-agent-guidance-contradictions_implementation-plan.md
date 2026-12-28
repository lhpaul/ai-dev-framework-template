# Agent guidance: remove five contradictions — Implementation Plan

**Spec**: [1_2351-agent-guidance-contradictions_specs.md](1_2351-agent-guidance-contradictions_specs.md)
**Smoke test runbook**: [2351-agent-guidance-contradictions.smoke-test.md](../../../testing/workflow/2351-agent-guidance-contradictions.smoke-test.md)

---

## Summary

**Approach**: edit the agent, command, rule and skill files the spec lists so
each says what the protocols already say. Each point (P1 to P5) is one commit,
so any of them can be dropped alone. P5 first adds to Protocol 94 section 3.6
the two statements it lacks, and only then removes the copies.

**Estimated complexity**: S

**Rationale**: wording only. The largest edit replaces the same two paragraphs
in every P5 file; the only file that is rewritten is `code-review`.

**Dependencies**: None. The spec is merged (PR #2393).

---

## Confirmed Decisions

Luis confirmed the three recommendations of the spec when merging it
(2026-12-28). They are not open in this plan.

- **C1 (P1)**: the author opens the draft pull request and returns to its
  dispatcher. No tool list changes.
- **C2 (P4)**: "Avoid emojis" stays; the emojis leave the comment formats.
- **C3 (P4)**: a review with no confirmed finding posts "No issues found".

---

## Verification Log

Every search ran at `957bdb89` (`origin/develop`), from the repository root.

| # | Check | Command | Result |
| --- | --- | --- | --- |
| V1 | P1 files | `grep -rni -e 'runs its reviewer gate' -e 'through reviewer gate' -e 'through the review gate' .claude .cursor .agents .codex` | The files listed under P1 below. No other file carries the instruction |
| V2 | P2 files | `grep -rn -e 'will route to this protocol' -e 'explicit item list' -e '--items' .claude .cursor .agents .codex` | The files listed under P2 below. The other matches are the `/run-items` files (their own input and their deprecation notice, both out of scope in the spec), lines that already send lists to `/run-items`, and the item runner files, where `--items` belongs to `spec-dispatch-context.sh` |
| V3 | P3 files | `grep -rn "Classify this repository's own" .claude .cursor .agents .codex` | Both `orchestrator` agents |
| V4 | P5 files | `grep -rl 'Freeze the entire selected ordered set' .claude .cursor .agents .codex` | The files listed under P5 below: 23, the spec's figure. `grep -r` does not follow the links in `.agents/skills`, so each Codex skill appears once |
| V5 | P5 copies are the same | Compared both paragraphs in the V4 files with the link target blanked | All identical. The heading is the same too, and the link depth is `../../` in `.claude` and `.cursor`, `../../../` in `.agents` and `.codex` |
| V6 | Text that tests require in the lines this plan changes | The script under "V6 command" below | See "V6 result" below. P2 and P4 keep all the required text |
| V7 | Readers of the comment emojis | `grep -rn '👍' scripts .github` | Only text about the Codex GitHub App. Nothing reads the `/code-review` comment |
| V8 | Open pull requests on the same files | `gh pr list --state open --json number,files` | None changes a file of this plan |
| V9 | How consumers receive the files | Read `sync-manifest.yaml` | `docs/workflow/`, `.claude/agents/`, `.claude/commands/`, `.claude/skills/`, `.codex/skills/`, `.agents/skills/`, `.cursor/commands/`, `.cursor/agents/` and `.cursor/rules/` are all synced, so the pointer and its target travel together |
| V10 | What the author hands off | Read Protocols 01 and 02, Step 6 | The Work Item Runner runs the review gate, the loops and readiness; standalone use continues with Protocol 91 from the draft pull request |
| V11 | What `/run-work` does with an epic | Read Protocol 95 ("`redirect_epic` with `REDIRECT_COMMAND`") and the Protocol 96 routing table | It prints the `/run-epic` command and performs no mutation |

**V6 command.** Run it from the repository root at the revision above. It takes
every quoted literal of 12 characters or more in the shell and Python tests,
and prints those found in a changed line of a file that the same test names.
The changed lines are the ones that contain the old wording of P1, P2, P3 or
P5, plus all of `code-review.md`. It only gathers evidence for this plan and is
not part of the implementation.

```python
import glob, re, subprocess
OLD = ["runs its reviewer gate", "through reviewer gate", "through the review gate",
       "will route to this protocol", "explicit item list", "`--items`",
       "Classify this repository's own", "Freeze the entire selected ordered set",
       "Deferred reports quota/reset"]
FILES = subprocess.check_output(["git", "ls-files", ".claude", ".cursor", ".agents", ".codex"], text=True).split()
FILES = [f for f in FILES if f.endswith((".md", ".mdc", ".yaml"))]
for test in sorted(glob.glob("scripts/**/tests/*.sh", recursive=True) + glob.glob("scripts/**/tests/*.py", recursive=True)):
    text = open(test, errors="ignore").read()
    quoted = {a or b for a, b in re.findall(r'"([^"\n]{12,})"|\'([^\'\n]{12,})\'', text)}
    for f in FILES:
        if f.split("/", 1)[1] not in text:
            continue
        lines = open(f).read().split("\n")
        changed = lines if f.endswith("commands/code-review.md") else [l for l in lines if any(o in l for o in OLD)]
        hits = sorted(q for q in quoted if any(q in l for l in changed))
        if hits:
            print(test.split("/")[-1], f, hits)
```

**V6 result.** Two files have required text:

- `.claude/commands/code-review.md`: "Resolve and report the implementation
  artifact owner" and "product implementation PRs are reviewed in the selected
  product", from `test-workflow-agent-product-repo-guidance.sh`.
- `.agents/skills/run-epic/agents/openai.yaml`, `default_prompt`:
  `merge_granted`, `merge_denied`, `ready_human_merge`, `policy_inconsistent`
  and `out_of_scope`, from `test-may-merge-terminal-contract.sh`. The search
  also prints the path of `guardrails-enforcement.md` for this file; that test
  uses it to open the document and does not look for it in the YAML.

---

## Factual Claim Evidence

**Scoped obligations (Rule 6)**

| Obligation | Applies to | Checked at |
| --- | --- | --- |
| Return to the dispatcher when dispatched; continue with Protocol 91 when run directly | The Cursor commands, the Cursor `workflow` rule and the Codex writer skills of P1, for specs and plans only. The agents of P1 always return | Implementation Order step 1 |
| Say that `REVIEW.md` is missing and review with `CLAUDE.md` | `/code-review`, in a repository without a root `REVIEW.md` | Implementation Order step 4 |
| Follow section 3.6 before a merge-related mutation | Every P5 file, at the moment the pointer names | Implementation Order step 6 |
| Add a statement to section 3.6 when a copied statement has no match | The rows marked "Added" in the P5 table | Implementation Order step 5 |

---

## Cross-Cutting Operational Assumption Check

### Not applicable

**Result**: `Not applicable` — the plan changes wording and depends on no
environment, linked resource, artifact owner or configuration value that
concurrent work could change.

---

## Layer-by-Layer Changes

Text in quotation blocks is the wording to use. Line breaks may follow each
file's style; the meaning may not change.

### P1: who runs the reviewer gate

**Agents** — `.claude/agents/product-manager.md`,
`.claude/agents/tech-lead.md`, `.cursor/agents/product-manager.md`,
`.cursor/agents/tech-lead.md` (AC1, AC3):

- [ ] In `description`, replace "runs its reviewer gate, and resolves PR
  readiness." (with its period) with:

  > opens the draft PR, and returns to its dispatcher for the reviewer gate and
  > PR readiness. Does not review its own spec.

  The `tech-lead` files say "plan" instead of "spec". The rest of the
  description stays.
- [ ] In the body, replace the sentence that starts "Once ambiguity is
  resolved, continue through reviewer gate" with:

  > Once ambiguity is resolved, open the draft PR and return to your
  > dispatcher, unless the protocol requires human input. Do not review your
  > own spec, and do not run the reviewer gate or PR readiness. Return the
  > branch, the PR, the statement that the reviewer gate has not run, and the
  > next step: Protocol 91 from the draft PR.

  The `tech-lead` files say "plan".
- [ ] Leave `name`, `model`, `tools` and every other line as they are. The
  `tech-lead` sentence about the Step 8a stage check describes what Protocol 91
  runs, so it stays.

**Cursor commands** — `.cursor/commands/generate-new-feature.md`,
`.cursor/commands/generate-implementation-plan.md`, and **Codex skills** —
`.codex/skills/workflow-spec-writer/SKILL.md` (item 13),
`.codex/skills/workflow-plan-writer/SKILL.md` (item 21) (AC2):

- [ ] Replace the sentence that says to continue through the reviewer gate with:

  > Once ambiguity is resolved, open the draft PR, unless the protocol requires
  > human input. If another session dispatched you, return to it: do not review
  > your own spec or run the reviewer gate, and return the branch, the PR, the
  > statement that the reviewer gate has not run, and the next step, Protocol 91
  > from the draft PR. If you run directly in the person's session, continue in
  > that session with Protocol 91 from the draft PR.

  The plan files say "plan". The skills keep their opening words "When the
  branch is created," in place of "Once ambiguity is resolved,".
- [ ] In the `description` of the two commands, end the summary with "opens the
  draft PR, then returns to its dispatcher or, when run directly, continues
  with Protocol 91", and keep the `Usage:` part.

**Cursor rule** — `.cursor/rules/workflow.mdc` (AC2):

- [ ] Keep the bullet "Continue through the review gate, PR readiness, and CI
  unless the protocol surfaces a real human decision" word for word and add
  below it:

  > - Exception for specs and plans: open the draft PR first. If another session
  >   dispatched you, return the branch, the PR, the statement that the reviewer
  >   gate has not run, and the next step (Protocol 91 from the draft PR), and do
  >   not review your own spec or plan. If you run directly in the person's
  >   session, continue there with Protocol 91 from the draft PR.

### P2: `/run-epic`

- [ ] `.claude/commands/run-epic.md` (AC4): use the wording the Cursor command
  already has for the `description` (native GitHub epic, "For explicit item
  lists, use /run-items", and a `Usage:` with `--epic` only) and for the first
  two responsibilities ("Require `--epic <issue-number>`. For explicit item
  lists, use `/run-items`." and "Resolve native GitHub sub-issues for the
  epic.").
- [ ] `.agents/skills/run-epic/agents/openai.yaml` (AC4, AC5): remove "or
  explicit item list" from `short_description` and `default_prompt`. In both,
  add "For an explicit item list, use $run-items." after the first sentence. In
  `default_prompt`, after the sentence that prefers `$run-work <epic-number>`,
  add "$run-work prints the $run-epic command to run and changes nothing."
  (BR8). The rest of `default_prompt` stays word for word (V6).
- [ ] `.claude/commands/run-epic.md`, `.cursor/commands/run-epic.md` and
  `.agents/skills/run-epic/SKILL.md` (AC5): in the note at the top, replace "it
  will route to this protocol automatically when the target is epic-like" with:

  > when the target is epic-like, it prints the `/run-epic` command to run and
  > changes nothing

### P3: Tracker Classification

- [ ] `.claude/agents/orchestrator.md` and `.cursor/agents/orchestrator.md`
  (AC6): replace "Classify this repository's own" with "In a framework-mode
  repository, classify this repository's own". The rest of the section stays.

### P4: `/code-review`

`.claude/commands/code-review.md` (AC7 to AC10). The front matter, the
paragraph that names the artifact owner (V6) and the link format rules stay.
The numbered steps become:

- [ ] **1. Eligibility.** The same four conditions as today: closed, draft, no
  review needed, or already reviewed by you. If any holds, stop without a
  comment.
- [ ] **2. Contract.** The root `REVIEW.md`, with the checklist for this kind
  of pull request, plus the root `CLAUDE.md` and any `CLAUDE.md` in the
  directories the pull request changes. If there is no `REVIEW.md`, use the
  `CLAUDE.md` files and say so in the comment. Keep the note that not every
  `CLAUDE.md` instruction applies to a review.
- [ ] **3. Review.** Read the pull request and look at it from the five angles
  the command has today: compliance with the contract, bugs in the change, the
  history of the changed code, comments on earlier pull requests that touched
  these files, and guidance in code comments. State once:

  > Whether to use helper agents, how many, and with which model is up to
  > whoever runs this command. A small change can be reviewed with none.

- [ ] **4. Verify.** Check every finding against the code. Replace the 0 to 100
  scale and its threshold with:

  > Report a finding only if you confirmed it, and it either will be hit in
  > practice or breaks an explicit requirement of `REVIEW.md` or a relevant
  > `CLAUDE.md`. For the second case, check that the file really states that
  > requirement. Never report unconfirmed findings, problems that were there
  > before the change, or nitpicks.

- [ ] **5. Eligibility again**, before posting, as in step 1.
- [ ] **6. Comment.** Post one comment with `gh`. With no confirmed finding,
  post the "No issues found" comment. Keep "Keep your output brief", "Avoid
  emojis" and "Link and cite relevant code, files, and URLs".

The remaining sections:

- [ ] **False positives**: point to the review and verification steps instead
  of "steps 4 and 5". The general quality entry ends "unless explicitly
  required in `REVIEW.md` or a relevant `CLAUDE.md`". The entry about silenced
  issues names both files. Add below the list:

  > Something that `REVIEW.md` or a relevant `CLAUDE.md` explicitly requires,
  > such as tests, is not dismissed as a general quality issue or a nitpick. The
  > other entries still apply: an issue explicitly silenced in the code, or on
  > lines the pull request did not change, is not reported.

- [ ] **Notes**: "if referring to a CLAUDE.md, you must link it" names
  `REVIEW.md` too. Add that the command neither edits code nor pushes; this is
  what it does today, given its allowed tools.
- [ ] **Comment formats**: remove the robot icon from both attribution lines
  and write the feedback line as "If this code review was useful, please react
  with a thumbs up. Otherwise, react with a thumbs down." One of the three
  examples cites `REVIEW.md`. The message with no findings becomes:

  > No issues found. Checked for bugs and compliance with REVIEW.md and the
  > relevant CLAUDE.md files.

  When `REVIEW.md` is missing, either format adds "This repository has no
  REVIEW.md; checked against the relevant CLAUDE.md files." and the message
  with no findings leaves `REVIEW.md` out.

### P5: merge-session admission

**Files** (AC11):

- `.claude/agents/`: `orchestrator.md`, `item-orchestrator.md`
- `.claude/commands/`: `batch-merge.md`, `post-merge-cleanup.md`,
  `run-epic.md`, `run-item.md`, `run-items.md`
- `.claude/skills/post-merge-cleanup.md`
- `.cursor/agents/`: `orchestrator.md`, `item-orchestrator.md`
- `.cursor/commands/`: `batch-merge.md`, `post-merge-cleanup.md`,
  `run-epic.md`, `run-item.md`, `run-items.md`
- `.agents/skills/`: `run-epic/SKILL.md`, `run-item/SKILL.md`,
  `run-items/SKILL.md`
- `.codex/skills/`: `batch-merge/SKILL.md`, `post-merge-cleanup/SKILL.md`,
  `workflow-implementer/SKILL.md`, `workflow-item-orchestrator/SKILL.md`,
  `workflow-orchestrator/SKILL.md`

**Section 3.6 first** (AC12, AC13):

- [ ] In
  `docs/workflow/development-workflow/protocols/94-batch-merge-protocol.md`,
  add one paragraph right after the session outcome table of section 3.6.
  Change nothing else in the file:

  > Within a merge session, supply the same `--merge-session` to every mutating
  > merge and cleanup helper. Whatever the session outcome, report the session
  > recovery command together with the Ground-Truth Completion Verification
  > before claiming a workflow terminal outcome.

**Then the copies** (AC11, AC14):

- [ ] In each file above, keep the heading "Merge-session admission and
  recovery" and replace the two paragraphs below it with this one, keeping the
  link target the file has today:

  > After ordinary review, CI and readiness, and before any merge-related
  > mutation (a merge-operation audit comment, hold, bypass, merge or
  > follow-up), you must follow [Protocol 94 section 3.6]. It holds all the
  > admission, session outcome and recovery rules.

- [ ] Change no other merge-session line. In particular these stay: the
  `--merge-session` commands in the `batch-merge` and `run-epic` files, the
  audit options in the `run-epic` files, the existing-session and standalone
  rules in the `post-merge-cleanup` files, the stop rules in the Codex
  `batch-merge` skill, and the `merge_granted` / `merge_denied` outcomes.

**Statement match** (BR19). The implementation pull request shows this table,
checked again against the text at its head:

| Copied statement | Where section 3.6 says it |
| --- | --- |
| After review, CI and readiness; before any audit, hold, bypass, merge or follow-up | "After discovery, inclusion decisions and ordinary current-head readiness"; "This ordering includes disposition/ledger/bypass audits and hold writes, not only `gh pr merge`"; the pointer repeats it |
| Freeze the whole ordered set in one owner-bound session | "freeze the entire approved ordered set in one `workflow-merge-budget.py` session. The invocation artifact repository owns its durable journal" |
| An unaffordable set admits no prefix | "ordinary admission allows no affordable prefix" |
| Same `--merge-session` for merge and cleanup helpers | Stated for audit helpers and for the commands of Protocol 94 only. **Added** for every mutating merge and cleanup helper |
| `--operation merge` for operation-owned audits | "Supply explicit `--operation merge` and the same `--merge-session` to these audit helpers" |
| Direct `gh pr merge` runs through `run-step`, arguments unchanged | "Run every direct approved merge command through the unchanged-argv session executor", and the `run-step` example |
| Read-only risk classification is separate | "Read-only discovery/risk computation and pre-stage reviewer work do not mutate this merge operation" |
| Delegated merge needs the session plus all existing gates | "The delegated gate validates durable session/selected-head binding in addition to existing permission, risk, reviewer, CI, ownership and checkpoint gates" |
| Deferred: what it reports, no remote writes, what stays unmerged, what recovery keeps | Outcome table, "Deferred before execution" |
| Waiting: verified submission, later merges stop, follow-up stays pending | "Successful queue/auto-merge submission is Waiting when live structured evidence verifies it remains unmerged"; outcome table, "Waiting" |
| Interrupted: facts kept locally even if every API fails; later merges stop; explicit recovery | Outcome table, "Interrupted"; "Offline `report` remains usable with all APIs failing" |
| No duplicate submission, no replay of an uncertain mutation | "Recovery never blindly repeats an uncertain merge, comment, audit or deletion"; "with no duplicate submission" |
| Completed: all owned follow-up independently verified, tracker and audit included | Outcome table, "Completed" |
| Admission grants no risk, checkpoint, admin or deletion authority | "budget does not authorize an admin bypass or deletion"; "budget creates no additional authority"; the delegated gate sentence above for risk and checkpoint |
| Recovery command together with Ground-Truth Completion Verification before any terminal outcome | Stated only for some outcomes. **Added** for every outcome |

---

## Testing Strategy

**Test types**: existing automated tests, lints, and a manual read-through.

No new automated test. The change is prose, and a scanner to guard it is out
of scope in the spec.

| Criteria | Evidence |
| --- | --- |
| AC1 to AC10 | Runbook steps 1 to 4 |
| AC11 to AC14 | Runbook step 5 and the statement match table |
| AC15 | Existing tests and lints, unchanged (Implementation Order step 8) |
| AC16 | Runbook step 6: the list of changed files |

**Residual check**: the searches V1 to V4, run again at the implementation
head, plus the same search as V4 for "Deferred reports quota/reset", which
finds the second copied paragraph. The old wording must be gone, and any
remaining match must be one the "Result" column explains. The implementation
pull request records the output.

---

## Seed Data

None.

---

## Documentation Updates

- [ ] `docs/workflow/development-workflow/protocols/94-batch-merge-protocol.md`
  — the paragraph described in P5.

No other project document changes. `AGENTS.md` and the other workflow documents
with the same text are out of scope in the spec and proposed there as
follow-ups.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A merge rule is lost when the copies go | Low | High | Section 3.6 gets its additions before the copies are removed; the statement match table is checked at review; the pointer is an obligation, not a reference |
| An agent does not open the link | Low | High | The pointer says "must" and names the moment. The helpers still enforce the session: the delegated gate answers `budget_deferred` without one |
| A draft pull request is left waiting because the author stopped | Medium | Low | The author's answer says that the gate has not run and gives the next step |
| `/code-review` loses a behavior in the rewrite | Low | Medium | Runbook step 4 checks each behavior of BR15 |
| A consumer edited one of these files | Medium | Low | It sees a normal difference in its next sync; no option, tool or permission is removed |

---

## Reversal

Every change is text in versioned files; there is no stored data to restore.

- **Before the merge**: drop the commit of the point.
- **After the merge or a release**: open a pull request to `develop` that
  reverts the merged change, or only the edits of one point. Consumers receive the earlier text in their next
  sync after the release that carries it. A run already in progress keeps the
  text it loaded.
- **If P5 is reverted**: restore the copies. The paragraph added to section 3.6
  can stay, because it repeats what the copies say. Never remove that paragraph
  while the pointers are in place.

---

## Implementation Order

One commit per point, in this order. P5 is last because it touches files that
P2 and P3 also change.

1. P1. Read the changed files and confirm that agents always return, and that
   the commands, the rule and the skills state both cases.
2. P2. Confirm that every `/run-epic` file names `/run-items` for item lists.
3. P3. Read the section as a consumer and as the template; each reading gives
   one answer.
4. P4. Read the command from start to end and compare it with BR11 to BR16.
5. P5, section 3.6. Add the paragraph, then confirm that the diff of
   Protocol 94 only adds lines.
6. P5, the copies. Confirm that the link opens section 3.6 from one file of
   each folder depth.
7. Add `changelog.d/2351.fixed.agent-guidance-contradictions.md` with:

   ```markdown
   - **Agent and command files no longer contradict the protocols** (#2351): the `product-manager` and `tech-lead` agents open the draft pull request and return to their dispatcher instead of reviewing their own work; `/run-epic` asks for `--epic` and sends item lists to `/run-items`; `/code-review` reviews against `REVIEW.md` and the relevant `CLAUDE.md` files, leaves helper agents to the caller, uses no emojis and posts a comment when it finds nothing; and the merge-session rules live only in Protocol 94 section 3.6. No action is needed after a sync.
   ```

8. Run the existing tests that read these folders, without changing them, and
   the lints. Find the tests with
   `grep -lE '\.(claude|cursor|codex|agents)/|94-batch-merge-protocol' scripts/development-workflow/tests/*`.
   The lints are markdownlint, `scripts/lint/markdown-heuristic-lint.py`,
   `scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`,
   `scripts/lint/review-doctrine-lint.sh` and
   `scripts/development-workflow/changelog-fragments.sh validate`.
9. Run the smoke test runbook and the residual check, and put the statement
   match table in the pull request description.
