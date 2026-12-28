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
6. When `BATCH_CONTEXT=true`, complete the isolation self-check before the first file edit, branch-changing command, commit, push, PR mutation, or tracker mutation: verify `isolation: "worktree"`, expected worktree path, expected branch, artifact repo root, approved base branch, and mutation classification are present; ensure `pwd -P` equals the expected worktree path or begins with the expected worktree path followed by `/` and compare only the expected branch to `git rev-parse --abbrev-ref HEAD`. Stop before mutation on missing metadata, wrong CWD, main-repo CWD, or wrong branch; escalate if mutation may already have occurred outside the assigned worktree.

**Stage-role access denial**: Apply Protocol 91’s stage-role denial report and receiver contract. A reached role’s tool/path denial stops the item; preserve the same owning role and do not use the Work Item Runner inline fallback.
