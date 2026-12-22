# Mockup framework: smoke and design review open declared screen states — Implementation Plan

**Spec**: [1_2213-smoke-design-review-declared-states_specs.md](1_2213-smoke-design-review-declared-states_specs.md)
**Smoke test runbook**: [2213-smoke-design-review-declared-states.smoke-test.md](../../../testing/workflow/2213-smoke-design-review-declared-states.smoke-test.md)
**Depends on**: #2211 (design opt-in block), #2206 (manifest and verify
script), #2207 (viewer, chrome-off mode, viewport switch, test hooks) and
#2209 (declarations and reference check). All four are merged and closed.

---

## Summary

**Approach**: Documentation and agent-surface work plus one parity suite. No
new workflow script, parser or capture tool. Each rule of the spec gets one canonical
home in a protocol, and every surface points to it:

- Protocol 04 gains the declared-state smoke steps: how a declared state is
  opened, when it counts as reached, the same-size rule, and the smoke step
  and verdict table.
- Protocol 02 Step 4 requires one declared-state runbook step per
  declaration. The runbook template gains the section form.
- Protocol 91's Design Review Gate gains the opted-in routing, the design
  review decision table and the Blocked verdict, which holds readiness like
  Needs Revision does today.
- The Claude Code and Cursor `design-reviewer` agents learn the declared-state
  review. A new shared `workflow-design-reviewer` skill gives Codex and DSH a
  design review surface that acts only when the design block is present (D7).
- The smoke tester and plan-writer surfaces carry the rules in short form.
- A new parity suite fails when any surface drops them.

The opt-in is always read first, so a repository without the design block
reads none of the new text as applying to it (BR14).

**Estimated complexity**: M

**Rationale**: Every change is prose or a small token-check suite. The work
spans many mirrored surfaces (Verification Log V2, V4, V10) and a
readiness-relevant decision gate, so it is more than a one-day change. It
adds no executable logic beyond the parity suite.

**Dependencies**: #2211, #2206, #2207 and #2209 (see the header). No open pull
request touches the same surfaces (Cross-Cutting Operational Assumption
Check).

This repository is not opted in (V1). The plan has no design mapping of its
own, and none of the new opted-in text applies to the template itself.

---

## Settled decisions from the spec

D1 to D12 and BR1 to BR15 are settled by the merged spec (#2305) and are
inputs to this plan, not options. D7 (Codex and DSH get a surface that acts
only with the design block) and D10 / BR12 (Blocked follows the Needs
Revision release rule) were approved by the owner on 2026-12-10. The plan cites
them by number and does not restate or reopen them. The spec's wording
suggestions S1 to S4 from spec review stay unapplied.

---

## Plan decisions

### P1 — One canonical home per rule

| Rule set | Canonical home | Pointed to by |
| --- | --- | --- |
| Opening a declared state: address (BR5), every viewport (BR4), reached rule (BR6), same size (BR7) | Protocol 04, new `### 3b. Declared-state steps (opted-in repositories)` | Protocol 91 Declared states subsection, every design review and smoke tester surface, the runbook template |
| Reading the declared set for smoke (BR1 to BR3) and the smoke step and verdict table | Protocol 04 §3b (the spec's table copied verbatim) | smoke tester surfaces |
| Runbook coverage of the declared set (BR10, AC2) | Protocol 02 Step 4, new `### Declared-state steps (opted-in repositories)` | the runbook template section, plan-writer surfaces (P9) |
| Design review routing (D8, P2), reading the declared set (BR2, BR3, P3), the design review decision table, the Blocked verdict and the readiness hold (BR12, P7) | Protocol 91, new `#### Declared states (opted-in repositories)` under `### Design Review Gate (implementation PRs only)` | every design review surface |
| The viewer's address, viewport rules, chrome-off mode and test hooks (D3) | `mockup-framework.md`, unchanged | Protocol 04 §3b |

The two spec tables are copied verbatim, so the protocol text and the spec
cannot disagree. Every other surface carries only the short form P5, P6, P8
and P9 define, plus a pointer. `mockup-framework.md` gains a pointer only
(L5): its viewer, shell, manifest and reference-check contracts do not change
(spec Out of Scope).

### P2 — Design review routing in Protocol 91 (D8, BR1, BR11, BR14)

The runner reads the opt-in of the item's artifact repository with
`workflow_design_opt_in` before frontend-file detection. Rows are evaluated
in order; the first match decides:

| # | Opt-in outcome | Item documents | Frontend files changed | Runner action |
| --- | --- | --- | --- | --- |
| G1 | Not opted in | Any | None | Path A, unchanged: no review, no comment |
| G2 | Not opted in | Any | One or more | Paths B and C, unchanged. On Codex and DSH the surface is the `workflow-design-reviewer` skill, which does nothing there (D7): no comment, and the runner continues to "Reviewer dispatch map" |
| G3 | Invalid configuration | Any | Any | Invoke the design review surface; it posts Blocked (decision table row 2) |
| G4 | Opted in | Neither a spec nor a plan (Fast Track) | None | Path A, unchanged (BR11) |
| G5 | Opted in | Neither a spec nor a plan (Fast Track) | One or more | Paths B and C, unchanged (BR11) |
| G6 | Opted in | A spec, a plan, or both | Any | Invoke the design review surface with the spec and plan paths, even when no frontend file changed (D8). The surface applies decision table rows 3 to 8 (P5) |
| G7 | The opt-in read fails (exit 2, no output) | Any | Any | Stop the gate. Fix the call and run the gate again, or escalate to a human when it cannot be fixed; never read the failure as Not opted in. No reviewer is dispatched meanwhile |

G6 includes an item that states no screen is affected (decision table row 4).
The surface then reviews as today when frontend files changed. When none
changed, it posts no comment and returns `No review` to the runner, which
continues as in Path A.

The item's documents are found in its development folder, the one Protocol 03
reads. "Item documents" means `1_<slug>_specs.md` and
`2_<slug>_implementation-plan.md` there.

**Invocation inputs and verdict parsing (every invoking row: G2, G3, G5,
G6).** Whenever a row invokes the design review surface, the runner passes,
besides Path B's inputs, `ARTIFACT_REPO_ROOT` (the item's artifact repository
root, BR1) and `ITEM_SPEC` and `ITEM_PLAN` (a path, or `none` for each), so the
surface's own opt-in read (P5 Step 0, P6 step 4) reads the same repository the
runner read. The runner then handles the result with the Path B verdict table
as P7 extends it, whichever row invoked the surface. This is stated in the new
subsection; Path B's own text is unchanged (BR14).

### P3 — Reading the declared set (BR2, BR3)

Both stages read the declared set the same way. Protocol 04 §3b states it once
for smoke, and Protocol 91's Declared states subsection states it once for
design review:

1. **Commit (BR2).** Read at the implementation PR's head when the artifact
   repository holds the PR. Otherwise read at the current head of the
   artifact base branch, for example a hub's artifact base in
   `workflow_hub` mode.
2. **Checks.** Run `design-reference-check.sh spec <spec>` when the item has
   a spec, and `design-reference-check.sh plan <plan>` when it has a plan.
   Each check must answer No screens affected or All references resolve.
   Any other outcome, any exit 2, or a check that cannot run at that commit
   is BR3's case: Blocked (design review) or BLOCKED (smoke).
3. **Currency.** A result counts only when its `CHECKED_HEAD` is the step-1
   commit and `CHECKED_CLEAN=true`. Otherwise the reference check could not
   run at that commit, which is BR3's case. The stage never reuses a result
   recorded for another commit. The action named is to run the stage from a
   clean checkout of that commit.
4. **Declared set.** The `DECLARATION_<n>` lines of the spec check, or of the
   plan check for a refactor plan (no spec). Each line is
   `<mockup> <screen_id> <state_id or whole screen>`.
5. **Viewports.** For each mockup, read `viewports` (id, width, height) and
   `frame` from `<design root><mockup>/mockup-manifest.js`. The design root
   is the opt-in's `DESIGN_ROOT`.

### P4 — Opening a declared state (BR4 to BR7)

Protocol 04 §3b states this once; everything else points to it.

- **Address (BR5).** The mockup folder's `index.html`, repository-relative
  under the design root, followed by
  `#screen=<screen_id>&state=<state_id>&viewport=<viewport_id>&chrome=off`.
  Leave out `state` for a whole screen and `viewport` when the mockup
  declares none, and keep that key order. Open it under `file://` or over
  HTTP as `mockup-framework.md` "Opening a mockup" says.
- **Every viewport (BR4).** One opening per declared viewport. A mockup with
  none gets one opening at full window.
- **Reached (BR6).** Wait at most 15 seconds for the host page's
  `data-mockup-ready` or `data-mockup-error` (`mockup-framework.md`, Test
  hooks). The page has its own 10-second frame timeout. The state is reached
  only when all of these hold:
  - `data-mockup-ready="1"`, and no `data-mockup-error`;
  - `data-mockup-screen` is the screen id;
  - `data-mockup-state` is the state id. For a whole screen it is the
    screen's initial state, else its first state, else empty when the screen
    has no states;
  - `data-mockup-viewport` is the viewport id, or empty when none is
    declared;
  - `data-mockup-chrome="off"`.

  Anything else is unreachable. V14 shows that the viewer silently corrects
  a wrong state, an unknown screen or an undeclared viewport and still
  reports ready, so ready alone proves nothing.
- **Same size (BR7).** The implementation is opened at the viewport's width
  and height. With no declared viewport it is opened at the size the mockup
  shows: the same full window, or for a `phone` frame the device frame's
  size (393 × 852, `mockup-framework.md` "Frames and viewports"). It is then
  brought to the declared state, using the plan's Design Mapping
  implementation paths and the runbook step.
- **Compare.** Compare by eye. The implementation either shows what the
  declaration's "What changes" says, or does not (BR9). Small differences
  that do not contradict it are observations (D11).

### P5 — Claude Code and Cursor `design-reviewer` agents

Both files keep identical bodies (V3). Changes, in step order:

- **Frontmatter `description`.** Add declared states and the Blocked verdict.
- **Invocation Context.** Add P2 row G6: the runner may invoke the agent with
  an empty `FRONTEND_FILES`. On every invocation it passes `ITEM_SPEC` and
  `ITEM_PLAN` (a path, or `none` for each) and `ARTIFACT_REPO_ROOT` (P2,
  "Invocation inputs and verdict parsing").
- **New Step 0, "Read the design opt-in".** Run `workflow_design_opt_in` on
  `ARTIFACT_REPO_ROOT` before Step 1.
  - Not opted in: Steps 1 to 8 run exactly as today.
  - Invalid configuration: post Blocked naming every `DESIGN_PROBLEM`,
    without checking the provider (D12, row 2).
  - Exit 2: stop and report; never read it as Not opted in.
  - Opted in: go to Step 0b.
- **New Step 0b, "Read the declared set".** Follow P3.
  - Neither a spec nor a plan, or No screens affected: today's Steps 1 to 8.
    With no frontend file, post nothing and return `No review` (P2).
  - BR3's case: post Blocked (row 3).
  - Otherwise: the declared-state review below replaces Step 4's page
    inference (D8).
- **Steps 1 and 2.** With declarations resolved and no provider, post Skipped
  naming every declaration not compared (row 6).
- **New Step 4a, "Declared states".** Open the mockup side of every
  declaration at every viewport first (P4); row 5 takes precedence. Then
  open the implementation side at the same size. Record per declaration and
  viewport Matches, Differs (what differs) or Blocked (why). Steps 5.2 and
  5.3 (console errors, axe-core) run on every implementation page opened
  (BR13). A changed frontend file that no declaration covers is listed as an
  observation, never opened against a guessed screen and never a verdict
  input (spec Use Case 3; whether it should have been declared is #2212).
- **Step 6, verdict.** With declarations, apply Protocol 91's decision table
  rows 5 to 8, in order. Without declarations, today's rules.
- **Step 7, comment.**
  - The verdict line accepts `Blocked`:
    `**Verdict**: <Approved|Needs Revision|Skipped|Blocked>`. The header
    `## Design Review Summary` is unchanged.
  - With declarations, a `### Declared states` table comes before today's
    sections. Columns: Mockup, Screen id, State id, Viewport, Mockup address,
    Implementation address, Mockup screenshot, Implementation screenshot,
    Result.
  - A Blocked comment lists one line per declaration: the declaration, the
    address tried, what was wrong and the action needed (Use Case 4).
- **Frontend File Detection Reference.** Its sync sentence also names the
  Codex skill.
- **Rule tokens.** The new Step 0, 0b, 4a, 6 and 7 text names Protocol 91's
  `Declared states (opted-in repositories)` subsection and carries every
  design review token in the P10 rule table.

In the `### Declared states` table, every row whose declaration was reached
on both sides carries both screenshots side by side, mockup and
implementation (a link to each capture satisfies this). A note replaces a
screenshot only on a side that could not be opened: a mockup side not
reached (P4, BR6), where the row is Blocked with the reason, or an
implementation that could not be opened (no preview or no browser
provider), where the row is listed as not compared under the Skipped
verdict (decision table row 6). An implementation page that opens but
cannot be brought to the declared state still gets its screenshot, and the
row is Differs (decision table row 7). Outside that table, screenshots keep
today's convention ("screenshot link or note"). No capture or comparison
tool is added (AC12).

### P6 — Shared Codex and DSH skill `workflow-design-reviewer` (D7, AC11)

**Layout.** It follows the existing reviewer skills (V7):

- `.codex/skills/workflow-design-reviewer/SKILL.md`;
- `.codex/skills/workflow-design-reviewer/agents/openai.yaml`;
- `.agents/skills/workflow-design-reviewer`, a symlink to
  `../../.codex/skills/workflow-design-reviewer`, as the other `workflow-*`
  entries are.

DSH dispatches the same shared skills (V8), so one skill serves both runners.

**`SKILL.md` content**, in this order:

1. Frontmatter `name: workflow-design-reviewer` and a description that says it
   acts only when the design block is present.
2. `Recommended model tier: balanced`, the tier `design-reviewer` already has
   (V21).
3. Read `AGENTS.md`.
4. Read the opt-in first with the `workflow_design_opt_in` command:
   - Not opted in: do nothing. Post no comment and return
     `No review: no design block` (D7, BR14).
   - Exit 2: stop and report; never read it as Not opted in.
   - Invalid configuration: post Blocked naming every block problem (BR1).
   - Opted in: carry out the whole design review. Follow Protocol 91's
     `Declared states (opted-in repositories)` subsection and the shared
     procedure in `.claude/agents/design-reviewer.md`, whose body
     `.cursor/agents/design-reviewer.md` mirrors. This includes today's
     review for an item with no affected screen.
5. The short-form rules (P10 token list).
6. The `BATCH_CONTEXT` isolation self-check and the stage-role access denial
   sentence, worded as in `workflow-code-reviewer` (the skill posts a PR
   comment, a PR mutation).

`agents/openai.yaml` has `display_name: "Workflow Design Reviewer"`, a short
description, and a default prompt naming `$workflow-design-reviewer`. It sets
`allow_implicit_invocation: true`, as `workflow-code-reviewer` does.

**Why the procedure is a pointer.** Pointing at the agent body keeps a single
procedure text. A Claude/Cursor drift would break that, so P10 asserts the two
bodies stay identical.

### P7 — Verdict handling and the readiness hold (BR12, D10)

Protocol 91's Path B verdict table gains one row and one scoped sentence:

| Verdict | Action |
| --- | --- |
| `Blocked` | Treat as a review finding. Do not advance to `ready-for-human-review` until a later design review is `Approved` or a human explicitly accepts it (BR-5). The runner never changes a Blocked verdict and never accepts one itself. |

- **Scoped sentence.** In an opted-in repository, a later `Skipped` does not
  clear an earlier `Blocked` or `Needs Revision`, because it compared nothing.
  The latest `## Design Review Summary` comment on the PR whose verdict is not
  `Skipped` decides the hold; with none, nothing is held.
- **`No review`** (P2): the runner continues as in Path A.
- **Unparseable verdict.** In an opted-in repository, a verdict line missing
  or naming none of the four labels holds readiness. The runner invokes the
  surface once more; a second unparseable result escalates to a human.

The existing `Approved`, `Needs Revision` and `Skipped` rows, and every
non-opted-in path, keep their text (BR14).

### P8 — Smoke surfaces and the conditional report fields (BR10, BR14)

**Protocol 04 changes:**

- §1 Read Context: one bullet that sends opted-in repositories to §3b.
- §3b: the P3 and P4 rules, plus:
  - runbook coverage: a declaration with no step, or a step missing a
    declared viewport, is BLOCKED as runbook incomplete; the tester never
    writes the missing step;
  - the spec's smoke step and verdict table;
  - the run verdict rule;
  - declared-state steps run as visual comparisons under Path A and Path B
    alike (BR10).
- Report fields, stated in §3b for opted-in repositories only:
  - a `BLOCKED` result;
  - a `Blocked: N` summary line;
  - a `[ ] BLOCKED — see blocked steps above` verdict;
  - a blocked or failed declared-state row names its declaration and
    viewport.

  The Output Format block itself is unchanged. "Pass Criteria" gains one
  opted-in sentence: a BLOCKED run is not a pass.

**Surface text.** The Claude Code and Cursor `smoke-tester` agents and the
Cursor `/smoke-tester` command each gain one paragraph. It points to §3b,
reads the opt-in first, and carries the P10 smoke tokens.

### P9 — Plan-writer surfaces (cross-cutting checklist)

Protocol 02 Step 4 changes planning behaviour, so each plan-writer surface's
existing "Design mapping (opted-in repositories only)" paragraph (V11) gains
one sentence. It says that in Step 4 the plan writes one declared-state
runbook step per declaration with one mockup address per declared viewport,
and that a missing step leaves the plan not ready.

### P10 — Parity suite and planted proofs (AC11, BR15)

New suite `scripts/development-workflow/tests/test-design-review-declared-states-parity.sh`.
It follows the `test-design-reference-surface-parity.sh` pattern (V17):

- whitespace-flattened substring checks;
- every path read under an overridable root,
  `DESIGN_REVIEW_PARITY_ROOT` (default: the repository);
- `# covers:` lines for every file it reads.

It asserts the following (token lists are indicative; the implementer may
change a token if the protocol, every surface and the suite change together):

- **One check per declared-state rule.** Each design review surface
  (`.claude/agents/design-reviewer.md`, `.cursor/agents/design-reviewer.md`,
  `.codex/skills/workflow-design-reviewer/SKILL.md`) and each smoke surface
  (`.claude/agents/smoke-tester.md`, `.cursor/agents/smoke-tester.md`,
  `.cursor/commands/smoke-tester.md`) carries the tokens of every rule below
  that applies to its class, so a surface that drops any single rule fails the suite and the failure
  names the rule (BR15, AC11):

  | Rule | Design review token | Smoke token |
  | --- | --- | --- |
  | Opt-in read first (BR1, BR14) | `workflow_design_opt_in` | `workflow_design_opt_in` |
  | Declared set read and checked (BR2, BR3) | `design-reference-check` | `design-reference-check` |
  | Every declaration at every declared viewport (BR4) | `every declared viewport` | `every declared viewport` |
  | Canonical address, controls off (BR5) | `#screen=` and `chrome=off` | `#screen=` and `chrome=off` |
  | Reached only when the mockup reports it (BR6, D9) | `data-mockup-ready`, `data-mockup-error` and `data-mockup-screen` | `data-mockup-ready`, `data-mockup-error` and `data-mockup-screen` |
  | Compared at the same size (BR7) | `same size` | `same size` |
  | Unreachable design is Blocked, never approved (BR8, D4) | `Blocked` and `never Approved` | `BLOCKED` and `never PASS` |
  | A difference from the declaration is a finding (BR9) | `What changes` | `What changes` |
  | Runbook covers the declared set (BR10) | not applicable (smoke only) | `runbook incomplete` |
  | Opted-in items with no affected screen, and Fast Track items, behave as today (BR11) | `No screens affected` | `No screens affected` |
  | Compared by eye, never by tooling; console and accessibility checks on every implementation page opened (BR13, D5) | `by eye` and `every implementation page opened` | `by eye` |
  | No browser provider: Skipped, naming what was not compared (decision table row 6, D12) | `not compared` | not applicable (design review only) |
  | Declared-states table in the comment (AC5) | `Implementation address` | not applicable (design review only) |
  | Both screenshots side by side for every reached row (AC5, spec UX rules) | `both screenshots side by side` | not applicable (design review only) |

  BR12's readiness hold and the Skipped rule are the runner's, asserted on
  Protocol 91 below; BR14 is asserted by the opt-in-first order check and the
  Codex skill's `does nothing`.

  Each surface also carries its section heading:
  `Declared states (opted-in repositories)` for the design review surfaces
  and `Declared-state steps (opted-in repositories)` for the smoke surfaces.
- **The Codex skill** also carries `does nothing` (D7).
- **Plan-writer surfaces** (the four V11 files) carry `declared-state step`.
- **Each design review and smoke surface** names `workflow_design_opt_in`
  before its first `chrome=off`. The opt-in is read first.
- **Headings exist:**
  - Protocol 04: `### 3b. Declared-state steps (opted-in repositories)`;
  - Protocol 02: `### Declared-state steps (opted-in repositories)`;
  - Protocol 91: `#### Declared states (opted-in repositories)`;
  - the runbook template: `### Declared states (opted-in repositories only)`;
  - `mockup-framework.md`: `### Smoke and design review`.
- **Protocol 91** carries the `Blocked` verdict row text `never changes a
  Blocked verdict`.
- **Same text through the symlink.**
  `.agents/skills/workflow-design-reviewer/SKILL.md` resolves to the same
  text as the `.codex` copy.
- **Claude and Cursor bodies match.** The two `design-reviewer.md` bodies are
  identical below their frontmatter, and so are the two `smoke-tester.md`
  bodies (V3, V5).

**Planted proofs at the input level** (required before readiness, recorded in
the implementation PR description):

1. **Pass on real inputs.** Copy the real surfaces at the implementation head
   into a private `mktemp -d` root with
   `git archive HEAD <paths> | tar -x -C <tmp>`. Run the suite with
   `DESIGN_REVIEW_PARITY_ROOT=<tmp>`. It must PASS.
2. **Fail with the rules removed.** In that copy, delete the declared-state
   paragraph from one design review agent, separately from the Codex skill
   `SKILL.md` (the only design review surface the body-identity check does
   not also guard), and separately from one smoke surface. Each run must
   FAIL and name that file and the missing tokens. Then, one token at a time,
   remove every occurrence of that token of the table above from the Codex
   skill, and separately from `.cursor/commands/smoke-tester.md`, the only
  smoke surface the body-identity check does not also guard (one run per token that
   applies to that surface, on a fresh copy each time; a token can occur in
   several sentences, so removing one sentence may not remove it). Each run
   must FAIL and name the rule. This
   proves the suite catches the loss of any single rule, not only of the
   whole section.
3. **Fail before the change.** Extract the same top-level directories
   (`.claude .cursor .codex .agents docs/workflow`, as in Code Samples) from
   `origin/develop` into a second temp root and run the suite. Name
   directories, not the new files, because `git archive` rejects a path that
   does not exist at that revision. It must FAIL, because no surface carries
   the rules yet. That proves the check detects their absence.

### P11 — No tooling, and existing suites (AC12, AC13)

- **No tooling (AC12).** The only new executable file is the P10 suite. The
  implementation PR records `git diff --name-only origin/develop...HEAD`, and
  every path in it is in Layer-by-Layer Changes. Today's console-error and
  axe-core steps in the agents (Steps 5.2 and 5.3) are kept word for word,
  apart from the "every implementation page opened" scope sentence (P5).
- **Existing suites (AC13).** Run the suites
  `select-test-suites.sh --changed-files` selects for the PR's changed
  files, plus `test-install-codex-skills.sh`,
  `test-design-reference-surface-parity.sh`,
  `test-workflow-agent-product-repo-guidance.sh`,
  `test-check-sync-manifest-coverage.sh` and `test-mockup-viewer.sh`. All
  must pass; `test-mockup-viewer.sh` may report a visible skip without
  Chrome outside CI.

---

## Acceptance criteria coverage

| AC | Delivered by | Proved by |
| --- | --- | --- |
| AC1 | P1, P3, P4, P8; L1, L2 | parity headings; runbook Step 2 |
| AC2 | P1, P9; L3, L8 | parity heading and plan-writer token; runbook Steps 3 and 4 |
| AC3 | P4 | runbook Step 5 (disposable repository, `sign-in` / `invalid`, desktop and mobile) |
| AC4 | P3, P4, P8 | runbook Step 6 |
| AC5 | P3 to P6; L4, L6, L7 | parity tokens; runbook Step 7 |
| AC6 | P2, P7; L4 | parity heading and `Blocked` row; runbook Step 8 |
| AC7 | P4, P5 | runbook Step 9 |
| AC8 | P2 rows G4 to G6, P5 Step 0b | runbook Step 10 |
| AC9 | P2 rows G1 and G2, P6, P8 | V1; runbook Step 1 |
| AC10 | P2 row G3, P5 Step 0, P8 | runbook Step 11 |
| AC11 | P6, P10; L7, L9 | parity suite with planted proofs; runbook Step 12 |
| AC12 | P5, P11 | changed-file list; runbook Step 13 |
| AC13 | P11 | Implementation Order step 10; runbook Step 14 |

---

## Decision-Gate Consistency Matrix

This plan modifies one complex workflow decision gate (the Design Review Gate)
and adds two smaller ones (smoke declared-state steps, runbook coverage).
Their canonical rows are the spec's design review decision table, its smoke
step and verdict table, and BR10. This matrix records how the plan realizes
them.

**Gate 1 — Design review gate (Protocol 91, P2, P3, P5, P7).**

| Field | Content |
| --- | --- |
| Gate inputs | Opt-in outcome (`workflow_design_opt_in` at the artifact repository root); item documents (spec, plan, neither); frontend files changed; reference check outcome, `CHECKED_HEAD` and `CHECKED_CLEAN` (P3); browser provider availability; design-side reachability per declaration and viewport (P4); implementation reachability; comparison, console-error and accessibility findings; driving runner (Claude Code, Cursor, Codex, DSH) |
| Allowed outcomes | `Approved`, `Needs Revision`, `Skipped`, `Blocked` (new, opted-in only), `No review` (no comment: G1, G2 on Codex/DSH, row 4 without frontend files), gate stop (G7) |
| Required next actions | Approved: continue to the reviewer dispatch. Needs Revision and Blocked: hold readiness until a later Approved or an explicit human acceptance (P7). Skipped: continue; in an opted-in repository it does not clear an earlier hold. No review: continue as Path A. Gate stop: as P2 row G7 says. Unparseable verdict: hold, re-invoke once, then escalate (P7) |
| Mirror surfaces | Protocol 91 (canonical); `.claude/agents/design-reviewer.md`; `.cursor/agents/design-reviewer.md`; `.codex/skills/workflow-design-reviewer/SKILL.md` (and its `.agents` symlink); `integrations/dsh.md` stage table; `mockup-framework.md` pointer |
| Examples | Runbook Steps 7 to 11; the comment format in the agents (P5). Not applicable as code examples: the gate is prose with no script |

**Gate 2 — Smoke declared-state steps (Protocol 04 §3b, P3, P4, P8).**

| Field | Content |
| --- | --- |
| Gate inputs | Opt-in outcome; reference check outcome and currency (P3); runbook coverage per declaration and viewport; mockup reached (P4); implementation shows the declaration |
| Allowed outcomes | Step results PASS, FAIL, BLOCKED; run verdicts PASSED, FAILED, BLOCKED (the spec's verdict rule: FAILED over BLOCKED over PASSED) |
| Required next actions | FAILED: the developer fixes (Protocol 04 fail handling). BLOCKED: the named action per blocked step, then repeat the run. PASSED: continue |
| Mirror surfaces | Protocol 04 (canonical); `.claude/agents/smoke-tester.md`; `.cursor/agents/smoke-tester.md`; `.cursor/commands/smoke-tester.md`; runbook template |
| Examples | Runbook Steps 5 and 6 (`sign-in` / `invalid` reached, and BLOCKED cases) |

**Gate 3 — Runbook coverage at plan time (Protocol 02 Step 4, BR10).**

| Field | Content |
| --- | --- |
| Gate inputs | Opt-in outcome; the plan's declared set; declared viewports per mockup; runbook steps |
| Allowed outcomes | Ready (one step per declaration, one address per viewport; or the one-line no-screen statement); Not ready (a declaration without a step, or a step missing a viewport) |
| Required next actions | Not ready: write the missing step before the Document Quality Gate passes. Ready: record the Document Quality Gate row |
| Mirror surfaces | Protocol 02 (canonical); the runbook template section; the four plan-writer surfaces (P9) |
| Examples | Runbook Step 4 (a declared-state step written for `sign-in` / `invalid`) |

---

## Verification Log

All commands ran at repository revision `67be4b29` (origin/develop at plan
start, equal to HEAD of this branch), on 2026-12-11.

| ID | Check | Command / query | Result |
| --- | --- | --- | --- |
| V0 | Repo revision | `git rev-parse --short HEAD`; `git rev-parse --short origin/develop` | `67be4b29` both |
| V1 | Template opt-in (Design mapping step 1) | `bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_design_opt_in "$PWD"'` | `DESIGN_OPT_IN=not_opted_in`, exit 0. The template's `## Design Mapping` section is deleted from this plan and nothing is recorded for it (Protocol 02) |
| V2 | Every `design-reviewer` mention | `git grep -l "design-reviewer" -- ':!docs/specs/developments' ':!CHANGELOG.md' ':!changelog.d'` | `.claude/agents/design-reviewer.md`, `.claude/agents/smoke-tester.md`, `.cursor/agents/design-reviewer.md`, `.cursor/agents/smoke-tester.md`, `docs/testing/workflow/1282-graphical-design-assets-workflow.smoke-test.md`, `docs/testing/workflow/450-playwright-design-review.smoke-test.md`, `docs/workflow/development-workflow/agent-model-config.md`, `docs/workflow/development-workflow/design-assets.md`, `protocols/00-add-backlog-item-protocol.md`, `protocols/04-smoke-test-protocol.md`, `protocols/91-orchestrate-work-protocol.md`. No `.codex`, `.agents`, `.cursor/commands` or `.claude/commands` file |
| V3 | Claude and Cursor design reviewer bodies | `diff .claude/agents/design-reviewer.md .cursor/agents/design-reviewer.md` | only frontmatter differs (`model: opus` / `model: auto`, and the Claude `tools:` line) |
| V4 | Smoke surfaces | `git grep -l "04-smoke-test-protocol\|smoke-tester" -- .claude .cursor .codex .agents AGENTS.md docs/workflow/development-workflow/agent-model-config.md docs/workflow/development-workflow/README.md` | `.claude/agents/smoke-tester.md`, `.cursor/agents/smoke-tester.md`, `.cursor/commands/smoke-tester.md`, `AGENTS.md` (command table row only), workflow `README.md` (stage table rows only), `agent-model-config.md` (tier rows only). No Codex or DSH smoke surface (spec Deferral Notes) |
| V5 | Claude and Cursor smoke tester bodies | `diff .claude/agents/smoke-tester.md .cursor/agents/smoke-tester.md` | only frontmatter differs |
| V6 | No design review command wrapper or other mirror | `ls .cursor/commands .claude/commands .claude/skills`; `git grep -n -i "design.review\|design-review" -- .cursor/rules .claude/commands .cursor/commands .claude/skills .agents .codex REVIEW.md` | no design review command in any listing; grep exit 1 (no match). `.cursor/commands/smoke-tester.md` exists and only invokes the agent |
| V7 | Skill layout and absence of a design review skill | `ls .codex/skills`; `git ls-files -s .agents/skills` | 16 `.codex/skills` folders, none for design review. Each `workflow-*` entry under `.agents/skills` is mode `120000`. `readlink .agents/skills/workflow-code-reviewer` gives `../../.codex/skills/workflow-code-reviewer`. `workflow-code-reviewer` holds `SKILL.md` and `agents/openai.yaml` |
| V8 | DSH uses the shared skills | `sed -n 72,84p docs/workflow/development-workflow/integrations/dsh.md` | "Stage reviews dispatch the shared workflow skills Codex uses", with a Spec / Plan / Implementation table of `workflow-*-reviewer` skills |
| V9 | Sync coverage of the new files | `sed -n 73,112p sync-manifest.yaml` | Under `always_sync`, all `hub_only`: `docs/workflow/` `**/*`; `.claude/agents/` `*.md`; `.codex/skills/` `**/*`; `.agents/skills/` `**/*`; `.cursor/commands/` `*.md`; `.cursor/agents/` `*.md`; `scripts/development-workflow/` `**/*`. The new skill folder, its symlink and the suite fall under these globs, like the existing `workflow-plan-writer` symlink. The suite reads only files under these entries, so `check-sync-manifest-coverage.py` needs no exemption. **No `sync-manifest.yaml` change** (spec, Sync impact) |
| V10 | Cross-cutting live search (Protocol 02) | `grep -rl "02-generate-implementation-plan-protocol\|03-implement-development-protocol" .claude/agents/ .cursor/agents/ .codex/skills/` | `.claude/agents/tech-lead.md`, `.claude/agents/developer.md`, `.cursor/agents/developer.md`, `.cursor/agents/tech-lead.md`, `.codex/skills/workflow-plan-writer/SKILL.md`, `.codex/skills/workflow-implementer/SKILL.md` |
| V11 | Plan-writer design mapping paragraphs | `grep -n "Design mapping" .claude/agents/tech-lead.md .cursor/agents/tech-lead.md .cursor/commands/generate-implementation-plan.md .codex/skills/workflow-plan-writer/SKILL.md` | lines 110, 109, 14 and 71 respectively |
| V12 | Consumers of the design review comment and verdict | `git grep -n "Design Review Summary" -- ':!docs/specs/developments' ':!CHANGELOG.md'`; `git grep -n -i "design review\|design-review" -- docs/workflow/development-workflow/protocols/92-pr-readiness-signal-protocol.md scripts/development-workflow/apply-readiness-labels.sh scripts/development-workflow/pr-review-loop.sh` | first: the two agents (format block), runbook 450 (manual inspection) and Protocol 91 line 2239 (parser rule). Second: no match. No script parses the verdict |
| V13 | Consumers of the smoke report | `git grep -n "Smoke Test Report" -- ':!docs/specs/developments' ':!CHANGELOG.md' ':!docs/testing'` | only `protocols/04-smoke-test-protocol.md` line 104. Protocol 08 line 16 links Protocol 04 as "unchanged" pre-merge smoke |
| V14 | Viewer reached signals on the scaffold example | headless Chrome `--headless=new --virtual-time-budget=15000 --dump-dom "file://<repo>/template/design-scaffold/design/mockups/example-app/index.html<hash>"`, then the `<body>` tag | `#screen=sign-in&state=invalid&viewport=mobile&chrome=off` gives screen `sign-in`, state `invalid`, viewport `mobile`, chrome `off`, ready `1`. `state=nope` gives state `empty`, ready `1`. `screen=sign-up` gives screen `home`, ready `1`. `viewport=tablet` gives viewport empty, ready `1`. `#screen=sign-in&viewport=desktop&chrome=off` gives the initial state `empty`. With the manifest file moved away: `data-mockup-error="no-manifest"` and no ready |
| V15 | Scaffold example manifest | `grep -n "viewport\|sign-in\|invalid\|initial\|frame\|default_screen" template/design-scaffold/design/mockups/example-app/mockup-manifest.js` | `frame: browser`; `default_screen: home`. Viewports `desktop` 1440 × 900 and `mobile` 393 × 852. `sign-in` states `empty` (initial), `filled`, `invalid` (from `mockup-manifest-verify.sh inventory`) |
| V16 | Disposable opted-in repository resolves the example declaration | scratch `git init`; copy `template/design-scaffold/design` to `design/`; `.ai-dev-workflow.yaml` with `design:` `home: knowledge`, `kind: design-intent`; a spec declaring `mockups/example-app` `sign-in` `invalid`; commit; `design-reference-check.sh spec <spec>` | `DESIGN_REFERENCES=resolved`, `DECLARATION_1=mockups/example-app sign-in invalid`, `CHECKED_CLEAN=true`, exit 0. The same repository with `home: nowhere`, `kind: mood` gives `DESIGN_OPT_IN=invalid` with two `DESIGN_PROBLEM` lines |
| V17 | Existing parity suite pattern | `sed -n 1,40p scripts/development-workflow/tests/test-design-reference-surface-parity.sh` | `# covers:` header, `ROOT="${DESIGN_REFERENCE_PARITY_ROOT:-$REPO_ROOT}"` (line 33), whitespace-flattened token checks |
| V18 | Workflow test triggers | `sed -n 80,92p .github/workflows/workflow-tests.yml` | `pull_request` `paths:` are `scripts/development-workflow/**` and the workflow file; nightly `schedule` runs everything |
| V19 | Same-surface open PRs | `gh pr list --state open --limit 100 --json number,headRefName` at 2026-12-11T10:11Z | empty list |
| V20 | Design assets for this item | `gh issue view 2213 --json body --jq .body \| grep -c "## Design assets"`; `ls` of the development folder | `0`; the folder holds only the spec. No fidelity step (Protocol 02 Step 4) |
| V21 | Tier and listings for a new skill | `grep -n "design-reviewer" docs/workflow/development-workflow/agent-model-config.md`; `grep -n -i "design" AGENTS.md`; `grep -n "workflow-code-reviewer" docs/workflow/development-workflow/README.md AGENTS.md` | `agent-model-config.md` line 155 (`design-reviewer`, `balanced`, `auto`), Cursor table only. AGENTS.md has no design review row (one unrelated "design patterns" match), and neither file lists `workflow-*-reviewer` skills. The Codex tables in `integrations/codex-model-routing.md` use globs (`.codex/skills/workflow-*/SKILL.md`) |
| V22 | Skill enumeration in tests | `sed -n 216,245p scripts/development-workflow/tests/test-install-codex-skills.sh` | the `WORKFLOW_SKILLS` heredoc lists 12 `workflow-*` names to assert installed links |
| V23 | Protocol 03 obligations | `grep -n -i "runbook\|design-review\|design review\|smoke" docs/workflow/development-workflow/protocols/03-implement-development-protocol.md` | lines 724, 873 and 1199 only: read the runbook, keep committed specs in sync. No design review or declared-state obligation |
| V24 | Snippet lint scope | `sed -n 15p scripts/lint/workflow-shell-snippet-lint.py` | `ROOTS` covers `AGENTS.md`, `docs/workflow/`, `docs/best-practices/`, `.agents/skills/`, `.codex/skills/`, `.claude/commands/`, `.claude/agents/`, `.cursor/commands/`, `.cursor/agents/`, `scripts/development-workflow/`. Neither `docs/specs/` nor `docs/testing/` is in scope |
| V25 | Repository mode | `grep -n "^mode:" .ai-dev-workflow.yaml` | no top-level `mode` key: `single_repo` |

Residual verification strategy (surface sweep, BR15): at the implementation
head, the implementation PR re-runs V2, V4 and V6. The evidence source is the
re-run listing plus the parity suite output, both recorded in the PR
description before readiness. Every path the re-run lists must be one of:

- a surface in L6 to L8 that the parity suite covers;
- a historical runbook (`450-…`, `1282-…`), or this item's own runbook
  (`2213-…`), which V2 did not list because it was written after `67be4b29`;
- `agent-model-config.md`, `design-assets.md` or Protocol 00, which are
  verified and not changed under L10's rationale.

---

## Factual claim evidence

**Rule 5 — consumers of the changed Design Review Gate and smoke report.** The
consumer enumeration is V12 and V13, searched over the whole tracked tree
except historical development folders and the changelog. Outcome at each
consumer after the change:

| Consumer | Path through the chain | Outcome after the change |
| --- | --- | --- |
| Protocol 91 Path B verdict table (line 2239 parser rule) | header, then `**Verdict**:` line, then the action row | Not opted in: the same three rows and actions. Opted in: `Blocked` holds readiness (P7). `No review` continues as Path A |
| Protocol 91 Path A (no frontend files) | frontend detection, then skip | Not opted in, or Fast Track: unchanged (G1, G4). Opted in with a spec or plan: G6 invokes the surface first. That is the D8 change; it narrows Path A to the inputs G1 and G4 still send there |
| Protocol 92 and the readiness scripts | do not read the design review (V12) | Unchanged. The hold stays a runner action in Protocol 91, as Needs Revision is today |
| Runbook 450 (manual inspection of the header) | reads `## Design Review Summary` | Unchanged header, so it still holds |
| Protocol 04 report block (line 104), Protocol 08 link | no parser (V13) | The block is unchanged. Opted-in runs add the §3b fields |
| Codex and DSH runners | no design review surface today (V2, V6) | Not opted in: the skill does nothing (G2), the same as today. Opted in: a full design review (D7) |

**Rule 6 — scoped obligations.**

| Obligation | Governed scope | Discharge point |
| --- | --- | --- |
| Read the opt-in before any design review or smoke rule | Every Design Review Gate pass on an implementation PR, every design review surface invocation, every smoke run | Protocol 91 Declared states subsection (first step, P2); design-reviewer Step 0; skill step 4; Protocol 04 §3b first step |
| Read the declared set at the BR2 commit and use only a current result | Design reviews and smoke runs of opted-in items with a spec or plan | P3 steps 1 to 3, in Protocol 91 and Protocol 04 §3b |
| Write one declared-state step per declaration and viewport | Plans of opted-in items with one or more declarations | Protocol 02 Step 4 subsection and its Step 5 item 7 Document Quality Gate row |
| Hold readiness on Blocked or Needs Revision | Implementation PRs whose latest design review verdict is Blocked or Needs Revision; for the Skipped rule, opted-in repositories only | Protocol 91 Path B verdict table, before `ready-for-human-review` (P7) |
| Keep the surfaces aligned | Every file P10 reads | `test-design-review-declared-states-parity.sh` in every run that selects it (V18) |
| Record the planted proofs and the residual sweep | This item's implementation PR | Its description, before `ready-for-human-review` (P10, Verification Log residual strategy) |

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Repository mode and artifact owner | `single_repo`; this repository owns the plan | `.ai-dev-workflow.yaml` (V25); runner handoff | 2026-12-11T10:11Z, `67be4b29` | Current invocation (#2213 only); open PRs: none (V19) | `Verified` |
| Approved artifact base | `develop` | runner handoff; AGENTS.md branching | 2026-12-11T10:11Z, `67be4b29` | Current invocation; open PRs: none (V19) | `Verified` |
| Template opt-in state | Not opted in (V1) | `workflow_design_opt_in` on `.ai-dev-workflow.yaml` | 2026-12-11T10:11Z, `67be4b29` | Open PRs changing `.ai-dev-workflow.yaml`: none (V19) | `Verified` |
| Viewer test-hook and address contract | `data-mockup-*` attributes and the address rules (V14) | `mockup-framework.md` "Address", "Frames and viewports", "Test hooks" | 2026-12-11T10:11Z, `67be4b29` | Open PRs touching `mockup-framework.md` or the scaffold viewer: none (V19) | `Verified` |
| Reference check output | `DECLARATION_<n>`, `CHECKED_HEAD`, `CHECKED_CLEAN`, outcomes (V16) | `mockup-framework.md` "Reference check"; the script | 2026-12-11T10:11Z, `67be4b29` | Open PRs touching `design-reference-check.*`: none (V19) | `Verified` |
| Sync globs for the new files | the V9 entries | `sync-manifest.yaml` | 2026-12-11T10:11Z, `67be4b29` | Open PRs touching `sync-manifest.yaml`: none (V19) | `Verified` |

The implementation stage re-verifies these rows at its start (Protocol 03).

---

## Layer-by-Layer Changes

There is no database, backend, frontend or infrastructure change. Every layer
below is workflow documentation, agent and skill surfaces, or tests.

### L1 — `docs/workflow/development-workflow/protocols/04-smoke-test-protocol.md` (P1, P3, P4, P8; AC1, AC4, AC10)

- [ ] §1 Read Context: one bullet pointing opted-in repositories to §3b.
- [ ] New `### 3b. Declared-state steps (opted-in repositories)` after §3a:
  - the opt-in read first (BR1), the not opted in and invalid cases;
  - P3 (BR2, BR3) and P4 (BR4 to BR7);
  - runbook coverage (BR10);
  - the smoke step and verdict table and the run verdict rule, copied from
    the spec;
  - the conditional report fields (P8);
  - "never compare against a substitute" (D4).
- [ ] "Pass Criteria": the one opted-in sentence (P8).

### L2 — `docs/workflow/development-workflow/templates/smoke-test-runbook-template.md` (P1; AC1)

- [ ] Add `### Declared states (opted-in repositories only)` after the
  optional design-fidelity step. It holds:
  - a comment to delete the section unless `workflow_design_opt_in` reports
    Opted in;
  - the one-line form `No screens affected — no declared-state steps.`;
  - one placeholder step: mockup, screen id, state id or whole screen, a
    table of viewport, size and mockup address (BR5), the implementation
    route and how to reach the state, the expected result (the "What
    changes" note), and the PASS / FAIL / BLOCKED instruction pointing to
    Protocol 04 §3b.
- [ ] Show addresses in code spans, so no relative link is created.

### L3 — `docs/workflow/development-workflow/protocols/02-generate-implementation-plan-protocol.md` (P1; AC2)

- [ ] Step 4: new `### Declared-state steps (opted-in repositories)` after
  "Design-asset discovery and fidelity steps":
  - reuse the Step 3 opt-in outcome; not opted in: nothing applies;
  - one step per Design Mapping declaration, with one address per declared
    viewport read from the mockup's manifest (P3 step 5);
  - the no-screen line;
  - a missing step or viewport leaves the plan not ready (BR10).
- [ ] Step 5 item 7: one Document Quality Gate bullet and row example, for
  opted-in repositories only:
  `- Declared-state steps: Checked - <n> declarations, <n> runbook steps, every declared viewport covered.`

### L4 — `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` (P2, P3, P7; AC5, AC6, AC8, AC10)

- [ ] Under `### Design Review Gate (implementation PRs only)`, before
  "Frontend-file detection": new `#### Declared states (opted-in repositories)`
  with:
  - the P2 routing table and its invocation inputs and verdict parsing;
  - the P3 reading rules;
  - the spec's design review decision table and its notes, verbatim;
  - a pointer to Protocol 04 §3b for opening a declared state;
  - the surface per runner: `design-reviewer` agent (Claude Code, Cursor),
    `workflow-design-reviewer` skill (Codex, DSH).
- [ ] Path B verdict table: the `Blocked` row and the scoped sentences (P7).
- [ ] The extensibility sentence ("keep … in sync") also names
  `.codex/skills/workflow-design-reviewer/SKILL.md`.
- [ ] No other Step 7a text changes.

### L5 — Framework reference and index (P1)

- [ ] `docs/workflow/development-workflow/mockup-framework.md`: a short
  `### Smoke and design review` subsection at the end of "Citing designs from
  specs and plans". It says the declarations drive the smoke runbook and the
  design review in opted-in repositories, links Protocol 04 §3b and Protocol
  91's Declared states subsection, and says that the Address, Frames and
  viewports, Chrome-off mode and Test hooks sections are the contracts they
  use, unchanged. No other edit.
- [ ] `docs/workflow/development-workflow/README.md`: extend the
  `mockup-framework.md` bullet (Design Assets list) with "and how smoke and
  design review open declared states".

### L6 — Design review agents (P5; AC5, AC7, AC10, AC11, AC12)

- [ ] `.claude/agents/design-reviewer.md`
- [ ] `.cursor/agents/design-reviewer.md` (the same body; frontmatter
  unchanged apart from the description)

### L7 — Codex and DSH design review skill (P6; AC9, AC11)

- [ ] `.codex/skills/workflow-design-reviewer/SKILL.md` (new).
- [ ] `.codex/skills/workflow-design-reviewer/agents/openai.yaml` (new).
- [ ] `.agents/skills/workflow-design-reviewer` (new symlink to
  `../../.codex/skills/workflow-design-reviewer`).
- [ ] `docs/workflow/development-workflow/integrations/dsh.md`: add a row to
  the stage table (V8): `Design review (implementation PRs; acts only with
  the design block)` | `workflow-design-reviewer`.

### L8 — Smoke tester and plan-writer surfaces (P8, P9; AC1, AC2, AC11)

| File | Runner | Change |
| --- | --- | --- |
| `.claude/agents/smoke-tester.md` | Claude Code | smoke paragraph (P8) |
| `.cursor/agents/smoke-tester.md` | Cursor | smoke paragraph, same body (P8) |
| `.cursor/commands/smoke-tester.md` | Cursor | smoke paragraph (P8) |
| `.claude/agents/tech-lead.md` | Claude Code | one sentence (P9) |
| `.cursor/agents/tech-lead.md` | Cursor | one sentence (P9) |
| `.cursor/commands/generate-implementation-plan.md` | Cursor | one sentence (P9) |
| `.codex/skills/workflow-plan-writer/SKILL.md` | Codex; DSH through the `.agents` symlink | one sentence (P9) |

### L9 — Tests (P10, P11; AC11, AC13)

- [ ] `scripts/development-workflow/tests/test-design-review-declared-states-parity.sh`
  (new). Shell contract `bash`. `# covers:` lines for every surface file P10
  lists, Protocols 02, 04 and 91, the runbook template and
  `mockup-framework.md`. Each file it reads is under a synced path (V9).
- [ ] `scripts/development-workflow/tests/test-install-codex-skills.sh`: add
  `workflow-design-reviewer` to the `WORKFLOW_SKILLS` heredoc (V22).

### L10 — Verified and not changed (cross-cutting checklist enumeration)

- `REVIEW.md`: the review gate is #2212 (D6, Out of Scope).
- `design-assets.md` and the asset fidelity step: #2210 (D6). Its sentence
  that design review is not the primary fidelity gate for graphical design
  assets is unaffected.
- Protocol 03, `.claude/agents/developer.md`, `.cursor/agents/developer.md`,
  `.codex/skills/workflow-implementer/SKILL.md`: no developer obligation
  changes (V23). The developer keeps the runbook current as today.
- `protocols/00-add-backlog-item-protocol.md`: its design-reviewer sentence
  is about asset capture and stays true.
- `agent-model-config.md`, `AGENTS.md`, `integrations/codex-model-routing.md`:
  no table lists design review skills, or the table uses globs (V21).
- `sync-manifest.yaml`, CI workflows, `.ai-dev-workflow.yaml`, reviewer
  configuration, checkpoint policy: no change (V9; spec).
- The viewer, shell, manifest contract and reference check: no change (spec
  Out of Scope).
- Codex and DSH smoke tester surfaces: none exist and none is added (spec
  Deferral Notes).

### L11 — Release note

- [ ] `changelog.d/2213.added.smoke-design-review-declared-states.md`
  (Implementation Order step 9).

---

## Testing Strategy

**Test types**: doc-parity suite with input-level planted proofs, the
existing workflow suites, and the manual smoke runbook (disposable opted-in
repository).

**Coverage intent** (indicative; no list in this plan is a binding
enumeration):

- **Surface parity (AC11, BR15).** One assertion group per surface class
  (design review, smoke, plan writer), plus heading checks for the five
  canonical places. Also the symlink check and the Claude/Cursor body
  identity. This catches a surface that drops the rules, a missing canonical
  section, and drift between mirrors.
- **Planted proofs (P10).** Three runs on real file copies: the current
  surfaces pass; the same surfaces with the rules removed from one design
  review agent, the Codex skill or one smoke file fail; the same surfaces
  with every occurrence of one rule token removed fail once per token and name the rule (P10 rule table);
  the `origin/develop` surfaces fail. This
  proves the suite fails for the defect it guards, not by accident.
- **No regression (AC13).** The suites P11 names.
- **Behaviour (AC3, AC4, AC7, AC8, AC10).** The smoke runbook walks the
  protocols in a disposable opted-in repository with the scaffold example.
  These are human or agent procedures with no script under test, so they are
  exercised by the runbook, not by an automated suite (AC12 forbids capture
  or comparison tooling).

**Proportionality (Gate B self-check)**: the suite is one Bash file of
substring checks, modelled on the existing #2209 parity suite (V17). It is
much smaller than the mirrored surfaces and the canonical protocol and
template sections P10 lists. It adds no parser, scanner or matcher beyond fixed
substring matching.

**Smoke test runbook**: `docs/testing/workflow/2213-smoke-design-review-declared-states.smoke-test.md`

**Regression suite**: no e2e regression suite applies to workflow
documentation. The new suite is selected by its `# covers:` header and runs
on this PR because it lives under `scripts/development-workflow/` (V18).

### Parser-risk addendum

Not applicable. No file is added under a lint or parser path, no module is
named for parsing or scanning, and the only check is fixed-substring matching
over whole files, with no grammar or regex engine. Suppression semantics:
none.

### Concurrent-event-source addendum

Not applicable. The change is documentation plus a synchronous test script,
with no listeners, timers, queues or shared mutable state. The 15-second wait
in P4 is a single sequential bound inside a manual or agent procedure.

---

## Seed Data

None. The runbook builds a disposable repository from the scaffold
(`template/design-scaffold/design/`) in a scratch folder. The parity suite
reads repository files.

---

## Documentation Updates

- [ ] `docs/workflow/development-workflow/mockup-framework.md` — pointer
  subsection (L5).
- [ ] `docs/workflow/development-workflow/README.md` — Design Assets bullet
  (L5).
- [ ] `docs/workflow/development-workflow/integrations/dsh.md` — stage table
  row (L7).
- [ ] No change to `docs/project/`, `docs/best-practices/`, `AGENTS.md`,
  `agent-model-config.md` or `design-assets.md` (L10).

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| An item already in flight when a repository opts in has no design section, so its design review is Blocked (BR3) | Med | Med | Spec-defined. The Blocked comment names the action (add the declarations or the no-screen statement); a human may accept the verdict (P7) |
| The Codex skill points at the Claude agent body, so a Claude/Cursor drift would leave Codex following one of two procedures | Low | Med | P10 asserts the two bodies stay identical; Protocol 91's sync sentence names all three files |
| A later surface-only edit does not start the workflow tests on its PR (path filter, V18) | Med | Low | The nightly full run covers it; the same exposure as the #2209 parity suite. CI configuration is out of scope |
| The viewer's test hooks change in a later item | Low | Med | Protocol 04 §3b points to "Test hooks" instead of restating the attribute contract; the Cross-Cutting check records the contract |
| A Blocked hold stalls a PR because the mockup lives where the run cannot open it | Med | Low | Use Case 4 action "make the mockup available to the run"; explicit human acceptance remains (P7) |
| Readers expect pixel-level judgement | Low | Low | P4 and the surfaces say the comparison is by eye (BR13, D5) |

---

## Code Samples

```bash
# Illustrative — adapt during implementation. P4 reached rule, as a smoke
# tester or reviewer might read the host signals headlessly.
url="file://$PWD/design/mockups/example-app/index.html#screen=sign-in&state=invalid&viewport=desktop&chrome=off"
"$CHROME" --headless=new --disable-gpu --virtual-time-budget=15000 --dump-dom "$url" \
  | grep -o '<body[^>]*>'
# Reached only with data-mockup-ready="1", no data-mockup-error, and
# screen sign-in, state invalid, viewport desktop, chrome off.
```

```bash
# Illustrative — adapt during implementation. P10 planted proof, direction 2.
tmp="$(mktemp -d)"
git archive HEAD .claude .cursor .codex .agents docs/workflow | tar -x -C "$tmp"
# delete the declared-state paragraph from "$tmp/.cursor/agents/smoke-tester.md"
DESIGN_REVIEW_PARITY_ROOT="$tmp" \
  bash scripts/development-workflow/tests/test-design-review-declared-states-parity.sh \
  && echo "unexpected pass" || echo "failed as planted"
```

---

## Implementation Order

Commit after each completed step, so an interrupted run has a recoverable
checkpoint.

1. L1 and L2: Protocol 04 §3b and the runbook template section. Commit.
2. L3: Protocol 02 Step 4 subsection and the Step 5 item 7 bullet. Commit.
3. L4: Protocol 91 Declared states subsection, the Blocked row and the sync
   sentence. Commit.
4. L5: the `mockup-framework.md` pointer and the README bullet. Commit.
5. L6: both design review agents, with identical bodies. Confirm with
   `diff` that only the frontmatter differs. Commit.
6. L7: the skill, its metadata, the symlink
   (`ln -s ../../.codex/skills/workflow-design-reviewer .agents/skills/workflow-design-reviewer`),
   the `dsh.md` row, and L9's `test-install-codex-skills.sh` entry. Run that
   suite. Commit.
7. L8: the smoke tester and plan-writer surfaces. Commit.
8. L9: the parity suite. Confirm it passes. Then record the three P10 planted
   proofs in the PR description: real copy passes, rules removed fails
   (whole section, then each rule of the P10 table alone), `origin/develop`
   fails. Commit.
9. L11: add `changelog.d/2213.added.smoke-design-review-declared-states.md`
   with this body:

   ```markdown
   - **Smoke tests and design review open the declared mockup states** (#2213): in a repository opted in to the HTML Mockup Framework, each smoke runbook step for a declared screen state opens the mockup at every declared viewport with the viewer's controls off (`#screen=<id>&state=<id>&viewport=<id>&chrome=off`) beside the implementation at the same size, and the design review compares exactly the declared states instead of guessing pages from changed files. A design that cannot be opened is reported Blocked, never approved, and a Blocked design review keeps the pull request from readiness like Needs Revision does. Codex and DSH gain the shared `workflow-design-reviewer` skill, which does nothing in a repository without the `design` block. Repositories without the `design` block see no change.
   ```

   Commit.
10. Verify:
    - re-run V2, V4 and V6 and record the residual sweep (Verification Log);
    - run P11's suites and confirm each passes;
    - run `shellcheck` on the new suite;
    - run `markdownlint-cli2` and the heuristic lint on changed Markdown;
    - run `python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`;
    - walk the smoke runbook.
