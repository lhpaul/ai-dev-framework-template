# Smoke Test Runbook: Smoke and design review open declared screen states

**Feature**: Declared-state smoke steps (Protocol 04 §3b), declared-state
runbook steps (Protocol 02 Step 4), the declared-state design review and its
Blocked verdict (Protocol 91), the `workflow-design-reviewer` skill for Codex
and DSH, and the surface parity suite (#2213)
**Spec**: [1_2213-smoke-design-review-declared-states_specs.md](../../specs/developments/20261210174755_2213-smoke-design-review-declared-states/1_2213-smoke-design-review-declared-states_specs.md)
**Plan**: [2_2213-smoke-design-review-declared-states_implementation-plan.md](../../specs/developments/20261210174755_2213-smoke-design-review-declared-states/2_2213-smoke-design-review-declared-states_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch, with Bash,
  `python3` and `git`.
- [ ] Chrome or Chromium for the headless reads in Steps 5, 6 and 9 (any
  browser with developer tools works for a manual run: read
  `document.body.dataset` in its console instead).
- [ ] Playwright CLI reachable (`npx playwright --version` succeeds) for
  Step 9 case 3: without a browser provider the review opens no page and is
  Skipped (decision table row 6, D12), so record that case as not run, never
  as passed.
- [ ] `T` exported as the absolute path of this checkout
  (`export T="$(git rev-parse --show-toplevel)"`), because the helpers below
  are also run from inside the disposable repository, which has no
  `scripts/` folder.
- [ ] A scratch directory from `mktemp -d` for the disposable repository.
  Never opt this repository in: do not edit its `.ai-dev-workflow.yaml`, and
  never open any `.ai-dev-workflow.local.*` file.

No application is started: the template has no interface. No design assets
exist for this item (the issue has no `## Design assets` section and the
development folder has no `assets/`), so this runbook has no design-fidelity
step. The template is not opted in, so this runbook has no declared-state
step of its own; Steps 4 to 11 exercise the rules in a disposable repository.

---

## Test Data

| Item | Value |
| --- | --- |
| Opt-in helper | `bash -c 'source "$T/scripts/development-workflow/workflow-lib.sh" && workflow_design_opt_in "$PWD"'` (`OPTIN` below, run from the repository it reads) |
| Reference check | `$T/scripts/development-workflow/design-reference-check.sh` (`CHECK` below) |
| Parity suite | `$T/scripts/development-workflow/tests/test-design-review-declared-states-parity.sh` (`PARITY` below) |
| Scaffold | `template/design-scaffold/design/` (example mockup `mockups/example-app`) |
| Declaration | `mockups/example-app`, screen `sign-in`, state `invalid` |
| Declared viewports | `desktop` (1440 × 900), `mobile` (393 × 852) |
| Headless read | `"$CHROME" --headless=new --disable-gpu --user-data-dir="$(mktemp -d)" --virtual-time-budget=15000 --dump-dom "<url>" \| grep -o '<body[^>]*>'` (`READ <url>` below) |

**Disposable opted-in repository (`R`)**:

1. `git init` in a scratch folder.
2. Copy the scaffold's `design/` folder to `R/design/`.
3. Write `R/.ai-dev-workflow.yaml` with a `design:` block holding
   `home: knowledge` and `kind: design-intent`, and a
   `browser_automation:` block holding `provider: playwright_cli`, which the
   design review reads in its Steps 1 and 2.
4. Create `R/docs/specs/developments/20260101000000_9-x/`. Write
   `1_9-x_specs.md` there with a `## Design References` table holding one
   row: `mockups/example-app`, `sign-in`, `invalid`, link
   `[open](../../../../design/mockups/example-app/index.html#screen=sign-in&state=invalid)`,
   what changes "Error under the email field".
5. Write `2_9-x_implementation-plan.md` beside it with a `## Design Mapping`
   table mapping that row to `app/sign-in` and task "L1".
6. Commit.

In `R`, `bash CHECK spec <spec>` and `bash CHECK plan <plan>` both answer All
references resolve with `CHECKED_CLEAN=true`.

---

## Smoke Test Steps

### Step 1: Repositories without the design block see no change

**Maps to**: AC9

1. In this repository, run `OPTIN`.
2. Read the Design Review Gate in Protocol 91. Compare with
   `git diff origin/develop...HEAD -- docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md`.
3. Read Protocol 04 §3b's first paragraph, the runbook template's new
   section comment, and `.codex/skills/workflow-design-reviewer/SKILL.md`.

**Expected result**:

- `DESIGN_OPT_IN=not_opted_in`; the template is not opted in.
- Paths A, B and C, the frontend-file detection list and the `Approved`,
  `Needs Revision` and `Skipped` rows keep their text. The new subsection
  sends a not opted in repository straight to them.
- Protocol 04 §3b and the template section say they apply only when the opt-in
  reports Opted in. The base Output Format block is unchanged.
- The skill says that without the design block it does nothing: no comment,
  and `No review: no design block`.

### Step 2: Protocol 04 and the runbook template describe declared-state steps

**Maps to**: AC1

1. Read `### 3b. Declared-state steps (opted-in repositories)` in Protocol 04.
2. Read `### Declared states (opted-in repositories only)` in the runbook
   template.

**Expected result**:

- §3b reads the opt-in first and gives the address form with `chrome=off`
  (BR5). It opens every declared viewport, or once at full window (BR4).
- It gives the reached rule on `data-mockup-ready`, `data-mockup-error` and
  the screen, state, viewport and chrome attributes (BR6), and the same-size
  rule (BR7).
- It gives runbook coverage (BR10), the smoke step and verdict table, the run
  verdict rule (FAILED, then BLOCKED, then PASSED), and the BLOCKED result and
  verdict fields.
- The template shows one step per declaration with one address per viewport,
  and the one-line no-screen form.

### Step 3: Protocol 02 requires the runbook steps

**Maps to**: AC2

1. Read `### Declared-state steps (opted-in repositories)` in Protocol 02
   Step 4, and the new Step 5 item 7 bullet.

**Expected result**: one declared-state step per declaration with one mockup
address per declared viewport is required. A missing step or viewport leaves
the plan not ready. An item with no affected screen writes no such step and
says so in one line. Not opted in: nothing applies.

### Step 4: Write the runbook step in the disposable repository

**Maps to**: AC2, AC3

1. In `R`, follow Protocol 02 Step 4's subsection for the plan's single
   declaration. Read the viewports from
   `R/design/mockups/example-app/mockup-manifest.js`.
2. Write the step into a scratch runbook from the template section.

**Expected result**: exactly one step for `sign-in` / `invalid`, with these
two addresses and the expected result "Error under the email field":

- `design/mockups/example-app/index.html#screen=sign-in&state=invalid&viewport=desktop&chrome=off`
- `design/mockups/example-app/index.html#screen=sign-in&state=invalid&viewport=mobile&chrome=off`

### Step 5: The declared state is reached at both viewports

**Maps to**: AC3

1. For each Step 4 address, run `READ file://<R>/<address>`.
2. Apply Protocol 04 §3b's reached rule.

**Expected result**: for each viewport, the body reports
`data-mockup-ready="1"`, no `data-mockup-error`, `data-mockup-screen="sign-in"`,
`data-mockup-state="invalid"`, `data-mockup-viewport` equal to `desktop` or
`mobile`, and `data-mockup-chrome="off"`. Both are reached.

### Step 6: An unreachable declared state is BLOCKED, never PASS

**Maps to**: AC4

1. In a copy of the Step 4 runbook step, change the state to `locked`, which
   the manifest does not have. Also change the spec and plan rows to
   `locked`, commit, and run `CHECK spec` and `CHECK plan`. Revert.
2. `READ` these addresses and apply the reached rule:
   - `…#screen=sign-in&state=nope&viewport=desktop&chrome=off`;
   - `…#screen=sign-up&state=invalid&viewport=desktop&chrome=off`;
   - `…#screen=sign-in&state=invalid&viewport=tablet&chrome=off`.
3. Delete the Step 4 runbook step while the declaration stays, and apply
   §3b's runbook coverage rule.
4. Record each case with the smoke step and verdict table.

**Expected result**:

- Step 6.1: Broken references, so smoke table row 1: BLOCKED, naming the
  problem.
- Step 6.2: each page reports ready, but with state `empty`, screen `home` or
  an empty viewport. Each is BLOCKED (row 3), naming the address and what was
  wrong.
- Step 6.3: BLOCKED, runbook incomplete (row 2).
- No case is PASS, and the run verdict is BLOCKED.

### Step 7: The design review surfaces describe the declared-state review

**Maps to**: AC5

1. Read `.claude/agents/design-reviewer.md`,
   `.cursor/agents/design-reviewer.md` and
   `.codex/skills/workflow-design-reviewer/SKILL.md`.
2. Run `diff` on the two agent files.

**Expected result**:

- The agents read the opt-in first (Step 0) and read the declared set at the
  BR2 commit with a current reference check result (Step 0b).
- They open every declaration at every declared viewport with `chrome=off`
  and use the reached rule and the same-size rule (Protocol 04 §3b).
- The comment gains a `### Declared states` table (Matches, Differs, Blocked)
  and the verdict `Blocked`.
- Every row reached on both sides carries both screenshots side by side, mockup and implementation.
- The verdicts follow Protocol 91's design review decision table.
- The skill points to the same procedure.
- `diff` shows only frontmatter differences.

### Step 8: Protocol 91 routes, reads Blocked and holds readiness

**Maps to**: AC6

1. Read `#### Declared states (opted-in repositories)` and the Path B verdict
   table in Protocol 91.

**Expected result**:

- An opted-in item with a spec or plan invokes the design review surface even
  when no frontend file changed.
- The verdict table has a `Blocked` row that holds `ready-for-human-review`
  until a later Approved or an explicit human acceptance, and the runner never
  changes or accepts Blocked itself.
- In an opted-in repository, a later Skipped does not clear an earlier
  Blocked or Needs Revision.

### Step 9: The design review reports Blocked for an unreachable design

**Maps to**: AC7

Follow the design review procedure in `R` up to the verdict. No PR is
needed: write the comment body to a scratch file instead of posting it.

1. With the declaration changed to `locked` (as in Step 6.1).
2. With the manifest moved away from `R/design/mockups/example-app/`. The
   page then reports `data-mockup-error="no-manifest"` (`READ` it), and the
   reference check no longer resolves the declaration at a clean commit, so
   the review is Blocked when it reads the declared set (decision table
   row 3), before any page is opened.
3. With the viewer sent to another target (Step 6.2's `screen=sign-up`
   address used as the mockup address).

**Expected result**: each run gives `**Verdict**: Blocked`. Each names the
declaration, the address tried, what was wrong and the action: fix the
declaration, fix the mockup or manifest, or make the mockup available. No run
gives Approved. Restore the manifest afterwards.

### Step 10: Items with no affected screen, and Fast Track items, are reviewed as today

**Maps to**: AC8

1. In `R`, replace the spec's table with `No screens affected.` and the
   plan's mapping with the same line. Commit, run `CHECK spec` and
   `CHECK plan`, and follow the design review routing.
2. Follow the routing for an item with neither a spec nor a plan.

**Expected result**:

- Step 10.1: both checks give No screens affected.
- In both cases the review uses frontend-file detection and page choice, and
  only the verdicts Approved, Needs Revision and Skipped.
- With no frontend file changed there is no review and no comment.

### Step 11: An invalid design block blocks both stages

**Maps to**: AC10

1. In `R`, set `home: nowhere` and `kind: mood` in the design block. Run
   `OPTIN` in `R`.
2. Follow Protocol 04 §3b and Protocol 91's subsection for this outcome.

**Expected result**: `DESIGN_OPT_IN=invalid` with two `DESIGN_PROBLEM`
lines. The smoke run is BLOCKED and the design review is Blocked, each naming
both problems, before any browser or provider check. Revert the block.

### Step 12: The parity suite fails when a surface drops the rules

**Maps to**: AC11

1. Run `bash PARITY` in this repository.
2. Planted proofs on real file copies (plan P10), in private `mktemp -d`
   folders:
   - extract the implementation head's surfaces with `git archive HEAD … | tar -x`
     and run with `DESIGN_REVIEW_PARITY_ROOT` set to that folder;
   - in that copy, delete the declared-state paragraph from
     `.cursor/agents/design-reviewer.md` and run again;
   - restore it, delete the paragraph from
     `.codex/skills/workflow-design-reviewer/SKILL.md` and run again;
   - restore it, delete the paragraph from `.claude/agents/smoke-tester.md`
     and run again;
   - for each token in the plan's P10 rule table, on a fresh copy, remove
     every occurrence of that token from
     `.codex/skills/workflow-design-reviewer/SKILL.md` and run again, then do
     the same in `.cursor/commands/smoke-tester.md` for each smoke token;
   - extract the same top-level directories (`.claude .cursor .codex .agents
     docs/workflow`) from `origin/develop` into a second folder and run
     against it.
3. Confirm `.agents/skills/workflow-design-reviewer` is a symlink to
   `../../.codex/skills/workflow-design-reviewer`, and that
   `docs/workflow/development-workflow/integrations/dsh.md` lists the skill.

**Expected result**:

- Step 12.1 and the unmodified copy pass.
- Each removal fails and names the file and the missing tokens; each
  single-rule removal fails and names that rule.
- The `origin/develop` copy fails.
- Claude Code, Cursor, Codex and DSH each have a design review surface.

### Step 13: No capture or comparison tooling

**Maps to**: AC12

1. Run `git diff --name-only origin/develop...HEAD`.
2. Read Steps 5.2 and 5.3 of `.claude/agents/design-reviewer.md`.

**Expected result**:

- The only new executable file is the parity suite. No image-diff, pixel or
  capture script, and no threshold, appears anywhere.
- The console-error and axe-core checks are still there, for every
  implementation page opened.

### Step 14: The existing workflow suites still pass

**Maps to**: AC13

1. Run `git diff --name-only origin/develop...HEAD | bash scripts/development-workflow/select-test-suites.sh --changed-files -`.
2. Run each listed suite.
3. Also run `test-install-codex-skills.sh`,
   `test-design-reference-surface-parity.sh`,
   `test-workflow-agent-product-repo-guidance.sh`,
   `test-check-sync-manifest-coverage.sh` and `test-mockup-viewer.sh`.

**Expected result**: every suite passes. `test-mockup-viewer.sh` may report a
visible skip when Chrome is missing outside CI.

### Last Step: Clean up

- Delete the scratch folders you created (each by its own path).
- Confirm `git status` in this repository shows only the implementation
  branch's intended changes.

---

## Assertions Checklist

- [ ] AC1: Protocol 04 and the runbook template carry, for opted-in
  repositories only, the declared-state steps, the reached rule, the BLOCKED
  result and verdict, and the smoke step and verdict table (Step 2).
- [ ] AC2: Protocol 02 requires one declared-state step per declaration with
  one address per viewport. A missing one leaves the plan not ready, and a
  no-screen item writes none (Steps 3 and 4).
- [ ] AC3: `sign-in` / `invalid` opens at `desktop` and `mobile` with
  `chrome=off`, and both are reached (Steps 4 and 5).
- [ ] AC4: an unknown state, or an address the viewer corrects, is BLOCKED
  with the address and what was wrong, never PASS (Step 6).
- [ ] AC5: the design review surfaces carry the declared-state review and
  verdicts (Step 7).
- [ ] AC6: Protocol 91 runs the review without frontend files for opted-in
  declaring items, reads Blocked, and holds readiness (Step 8).
- [ ] AC7: an unresolved, erroring or mis-targeted declaration yields
  Blocked, never Approved (Step 9).
- [ ] AC8: no-screen and Fast Track items are reviewed as today (Step 10).
- [ ] AC9: repositories without the block see no change, the Codex and DSH
  skill does nothing there, and the template stays not opted in (Step 1).
- [ ] AC10: an invalid block makes the review Blocked and the smoke run
  BLOCKED, naming every problem (Step 11).
- [ ] AC11: four runners have a design review surface, and the parity suite
  fails when a surface drops the rules (Step 12).
- [ ] AC12: no capture or comparison tooling; console and accessibility
  checks kept (Step 13).
- [ ] AC13: the existing workflow suites pass (Step 14).

---

## Seed Data Reference

| Entity | Scenario | How to load |
| --- | --- | --- |
| Disposable repository `R` | Opted in, Knowledge home, Design intent, scaffold example mockup, one declaration | Test Data, steps 1 to 6 |

---

## Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| The `<body>` tag has no `data-mockup-*` attribute | Chrome stopped before the page finished | Raise `--virtual-time-budget`; use a fresh `--user-data-dir` |
| `CHECK` answers Section missing in `R` | The spec or plan section heading or table header differs from `mockup-framework.md` "Declarations" | Copy the header cells exactly |
| `CHECKED_CLEAN=false` | Uncommitted change in `R` | Commit or revert, then run again |
| The parity suite passes on a copy with a paragraph removed | Another sentence on that surface still carries every token | Remove every occurrence of one token, or report the gap as a suite defect |

---

## Known Limitations

- The design review steps (Steps 9 and 10) are followed by hand or by an
  agent without a real pull request; they check the verdict and comment body,
  not posting.
- No implementation side exists in `R`, so Steps 5 and 9 check the mockup
  side and the Blocked verdict only. The same-size comparison (BR7) is
  checked by reading the protocol text (Step 2).
