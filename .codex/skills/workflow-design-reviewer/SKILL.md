---
name: workflow-design-reviewer
description: Design review of an implementation PR for Codex and DSH. Acts only when the repository's .ai-dev-workflow.yaml has the design block (HTML Mockup Framework); without it the skill does nothing. Opted in, it reviews the item's declared screen states and posts a Design Review Summary comment (Approved / Needs Revision / Skipped / Blocked).
---

# Workflow Design Reviewer

Recommended model tier: `balanced`

1. Read `AGENTS.md` for repository-wide rules.
2. The Work Item Runner invokes this skill from Protocol 91's Design Review
   Gate (`docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md`,
   `Declared states (opted-in repositories)`). It passes `PR_NUMBER`,
   `BRANCH_NAME` (the item's branch, never derived from the PR number),
   `FRONTEND_FILES` (may be empty), `PREVIEW_URL` (optional),
   `ARTIFACT_REPO_ROOT`, `ITEM_SPEC` and `ITEM_PLAN` (a path, or `none`
   for each), and `ITEM_RUNBOOK` (the smoke runbook the plan links, or `none`;
   when it names several applications, the runner also states the preview of
   each one by name, when it has it).
3. Before running any script from the checkout, apply "Keep sign-in variables
   away from PR code" in `.claude/agents/design-reviewer.md`. It reads the
   optional sign-in file with `git` and `gh` only. If that read fails, stop and
   report it. Every script this skill names, here and in later steps, runs
   without the variables that file names.
   Then read the opt-in, before anything else in the review: in a separate
   shell started without those variables, source
   `scripts/development-workflow/workflow-lib.sh` and run
   `workflow_design_opt_in "$ARTIFACT_REPO_ROOT"`.
   - **Not opted in** (`DESIGN_OPT_IN=not_opted_in`): the skill does nothing.
     Post no comment and return `No review: no design block`. The runner
     continues as it does today.
   - **Any non-zero exit, or no `DESIGN_OPT_IN` line**: stop and report the
     failed call; never read it as Not opted in.
   - **Invalid configuration** (`DESIGN_OPT_IN=invalid`): post Blocked naming
     every `DESIGN_PROBLEM` line, without checking the browser provider.
   - **Opted in** (`DESIGN_OPT_IN=opted_in`): carry out the whole design
     review. Follow Protocol 91's `Declared states (opted-in repositories)`
     subsection and the shared procedure in `.claude/agents/design-reviewer.md`
     (Steps 0 to 8), whose body `.cursor/agents/design-reviewer.md` mirrors.
     This includes today's review for an item with no affected screen.
4. Rules the review keeps (short form; Protocol 91 and
   [Protocol 04 §3b](../../../docs/workflow/development-workflow/protocols/04-smoke-test-protocol.md#3b-declared-state-steps-opted-in-repositories)
   are canonical):
   - Read the declared set, never infer it: run `design-reference-check.sh`
     on the item's spec and plan at the PR head and use only a current clean
     result. Declarations that cannot be read are Blocked.
   - An item with neither a spec nor a plan, or whose check answers No screens
     affected, is reviewed as today; with no frontend file changed, post
     nothing and return `No review`.
   - Open every declaration at every declared viewport with the canonical
     address `#screen=<screen_id>&state=<state_id>&viewport=<viewport_id>&chrome=off`.
   - A declared state is reached only when the host page reports
     `data-mockup-ready="1"`, no `data-mockup-error`, and `data-mockup-screen`,
     state, viewport and chrome equal the requested ones.
   - An unreachable design is Blocked, never Approved, and never compared
     against a substitute. So is every other Stopped conformance result.
   - Open the implementation at the same size and reach the declared state by
     following the runbook step and nothing else; in a case the check does not
     cover, the Design Mapping's implementation paths also help. Run the
     conformance check of
     [Implementation conformance](../../../docs/workflow/development-workflow/mockup-framework.md#implementation-conformance)
     (`mockup-conformance.sh`, from the base branch copy) on both open pages,
     then compare by eye against the declaration's "What changes" note. A
     Finding, or a difference seen by eye, is Needs Revision. No pixel
     threshold or image difference is used, and the conformance check never
     decides how the screen looks.
   - A state not reached in the implementation is `Not compared: <cause>`, with
     the cause its conformance result gives; it is Differs only under result
     row 10. In a case the check does not cover (Not applicable), an
     implementation that cannot be brought to the declared state is Differs.
   - The reader (`readCase`) captures both sides from the pages already opened at that size;
     never re-open one with a one-shot screenshot command, which starts a fresh
     page at the default size.
   - Console-error and accessibility checks run on every implementation page
     opened.
   - The verdict is Skipped, never Approved, naming every declaration not
     compared, when any conformance result is Skipped (no browser provider, no
     preview confirmed to serve the PR head, or a session or test data the step
     names is missing), or in a case the check does not cover a page could not
     be opened or asks for a login without a session, or the console or accessibility check did not run on any one of the opened pages.
     Needs Revision comes first: a conformance result is a Finding, a
     declaration differs, or the PR introduces a blocking finding seen in the browser or proved by the source.
   - The comment keeps `## Design Review Summary` and
     `**Verdict**: <Approved|Needs Revision|Skipped|Blocked>`, and adds a
     `### Declared states` table (Mockup address, Implementation address,
     both screenshots side by side, by-eye result and `Conformance` result per
     declaration and viewport), the `**Conformance**` line with both commits
     and every application's address, and the report's findings.
5. Posting the comment is a PR mutation. Verify PR ownership with
   `scripts/development-workflow/pr-ownership-guard.sh` first, as the shared
   procedure's Step 7 does.
6. Follow the worktree assignment rule at the end of this file before the first mutation.

**Stage-role access denial**: Apply Protocol 91’s stage-role denial report and receiver contract. A reached role’s tool/path denial stops the item; preserve the same owning role and do not use the Work Item Runner inline fallback.

<!-- worktree-assignment:start -->
**Worktree assignment (read first)**: the worktree assignment decides where you
work. `BATCH_CONTEXT` does not. You have an assignment when the handoff carries
both `isolation: "worktree"` and the worktree path. Before the first file edit,
branch-changing command, commit, push, PR mutation, tracker mutation or handoff
to another agent, find the row for what the handoff carries:

| `isolation` and worktree path | `BATCH_CONTEXT` | What to do |
| --- | --- | --- |
| `isolation: "worktree"` and the path | Any value, or absent | Work in the worktree: pass the self-check, then keep the worktree limits |
| Only one of the two, or any other `isolation` value | Any value, or absent | Incomplete assignment: stop and report |
| Neither | `true` | Batch run without an assignment: stop and report |
| Neither | `false` | The dispatcher said this is not a batch run: work in the main checkout |
| Neither | Absent | Nothing was said about a batch: work in the main checkout |
| Neither | Any other value | Unclear handoff: stop and report |

An empty value counts as missing. A branch or a base alone is not an assignment.

If your row says to work in the main checkout but you created or entered the
item's own worktree yourself, you have an assignment with the values of that
worktree: set the supporting fields yourself, including the mutation
classification, and follow the first row. This never completes a partial handoff
and never changes a row that says to stop.

**Self-check**: the expected branch, artifact repo root, approved base branch
and mutation classification are present; the worktree path is absolute and is
not the main checkout; `pwd -P` equals the worktree path or begins with it
followed by `/`; and `git rev-parse --abbrev-ref HEAD` is the expected branch.
`BATCH_CONTEXT` is exempt from this list: it does not decide where you work, so
its absence never stops an agent that has a complete assignment. If any part
fails, stop before any change. If the worktree does not exist, stop and do not
use the main checkout instead; only the item runner of a batch creates it, as
Protocol 91 Step 3 says. If something may already have changed outside the
worktree, escalate for human inspection and repair nothing.

**Worktree limits**: never run `git checkout`, `git switch`, `git reset` or
`git restore` against the main checkout. Skip the branching steps of the stage
protocol: the worktree is already on the expected branch. Every `Write` and
`Edit` path begins with the worktree path followed by `/`.

**Stop and report**: use `unclear_requirements`. Name the item, each missing,
unrecognized or mismatched value, and what the dispatcher must correct before
sending the handoff again. When a person started you directly, ask them for the
missing values.

**Read-only agents**: when the handoff classifies you as `read_only`, a "stop
and report" row or a missing self-check field does not stop you; continue
without changing anything. With an assignment and the wrong directory or branch,
read only through the worktree path and report the mismatch. Stop if that path
does not exist or holds another branch. Without a classification, act as an
agent that may make changes.
<!-- worktree-assignment:end -->
