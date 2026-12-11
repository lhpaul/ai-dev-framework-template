# Run item: expected merge risk in the policy confirmation — Implementation Plan

**Spec**: [1_1449-expected-risk-confirmation_specs.md](./1_1449-expected-risk-confirmation_specs.md) (issue #1449, merged in PR #2302)
**Smoke test runbook**: [1449-expected-risk-confirmation.smoke-test.md](../../../testing/workflow/1449-expected-risk-confirmation.smoke-test.md)

---

## Summary

**Approach**: The `/run-item` bounded prelude gains one read-only stage,
`expected_risk`, that runs after the policy recommender and before the
confirmation summary is assembled. It gathers the item's implementation
evidence (open pull request, implementation branch, or plan) inside the
prelude's own worker process group, with a deadline on every external command
(D3), and classifies the evidence paths with the merge gate's own classifier,
called in a new path-only mode (D4, D5). The prelude then decides the outcome with
one jq function that implements the spec's decision matrix (D7) and adds an
"Expected merge risk" section to `confirmationSummary`, plus a machine-readable
`expectedRisk` object (D8). Nothing else in the policy output changes (D10).
Documentation gains the "map product paths to `low`" note, and every
`/run-item` surface describes the section as advisory (D12).

**Estimated complexity**: L

**Rationale**: new evidence-gathering logic with ten matrix outcomes, a new
path-only classifier mode, a plan path extractor (parser-risk), per-call
deadlines on child commands inside an already supervised prelude
(concurrency), four
extended test suites, and about a dozen guidance surfaces.

**Dependencies**: #1949 (project path risk maps) and #1048 (orchestration
command refactor) are both closed (V2), and their code is on `develop`
(`workflow-risk-paths.py`, `run-bounded-prelude.sh`).

**Template-Fit Check (Protocol 02 Step 0)**: passed. `template.is_template` is
`true` (V3). The change is to the template's own workflow tooling and is
stack-agnostic.

**Repository mode**: `single_repo`. `.ai-dev-workflow.yaml` has no top-level
`mode:` key (V3), so this repository owns the plan.

**Confirmed decisions (formerly the spec's Open Questions)**: the maintainer
confirmed all three spec defaults on 2026-12-10 in the issue #1449 comment
"Spec open questions — confirmed by the maintainer (2026-12-10)" (V22): no
pause on "Exceeds max risk" (D10), `/run-item` only (D1), and no prelude
product routing in `workflow_hub` this iteration (C1). The plan treats them as
settled decisions, not open questions.

---

## Plan decisions

Each decision is stated here once. Every other section refers to it by label.

### Clarifications carried from spec review

- **C1 — Hub mode is unconditional.** In `workflow_hub` mode this iteration
  always reports Unknown with reason "product repository not resolved" (BR5
  third bullet, BR9, matrix row 3). The evidence step makes no pull request,
  branch, plan or map lookup in hub mode. It does not check whether a product
  or the hub owns any evidence. With delegated merge off, row 1 still wins
  and shows this reason as the evidence note (AC15).
- **C2 — Follow-up branches after merges.** When one or more implementation
  pull requests for the item are merged, the excluded branch set is the head
  branches of **all** merged implementation pull requests, not only the
  latest. The merge point is the merge commit of the merged implementation
  pull request with the **latest** `mergedAt`. A remaining branch is a
  follow-up candidate only when it has commits ahead of that latest merge
  point (BR2 item 2, BR6, AC17).

### Architecture

- **D1 — Scope of the new stage.** The `expected_risk` stage runs only when
  the prelude's scope mode is `item` (`--target`, `--issue`, `--branch`,
  `--pr` or `--development`). `--epic` and `--items` runs skip it entirely, so
  their JSON and text output stay byte-identical (AC12, spec D5). The
  deprecated `/run-item-work` alias calls the same prelude with the same
  flags, so it behaves identically (AC11).
- **D2 — Stage placement and deadline share.** The stage runs after `policy`
  (it needs the effective policy and base) and before the summary is
  assembled. The supervisor's allowed stage names (`run-bounded-prelude.sh`
  line 65, V5) gain `expected_risk`; that is the only change to the
  supervisor block. The stage's share, computed by one prelude function
  `expected_risk_share_seconds`, is
  `min(EXPECTED_RISK_SHARE_MAX_SECONDS, floor(budget / 3), budget - elapsed - EXPECTED_RISK_OUTPUT_RESERVE_SECONDS)`
  seconds, with `EXPECTED_RISK_SHARE_MAX_SECONDS=30`,
  `EXPECTED_RISK_OUTPUT_RESERVE_SECONDS=5`, `budget` from
  `BOUNDED_PRELUDE_TIMEOUT_SECONDS` (default 90, V6) and `elapsed` from the
  worker's `$SECONDS`. A share below 1 second skips the lookup and records
  "evidence lookup timed out" (row 2). With the default budget the share is
  30 seconds, which leaves the rest of the budget for the existing stages.
- **D3 — In-group evidence with per-call deadlines, never fetching.** The
  evidence step runs inside the prelude's worker, in the worker's own process
  group, and bounds every external command it runs by the D2 share.
  - **Share deadline.** Before its first command, the stage computes one
    absolute deadline in epoch seconds, `now + share` (D2), and passes it to
    every call. A call that would start at or after the deadline does not
    start and counts as a timeout.
  - **Per-call helper.** Every external command of the evidence step (each
    `gh` and `git` call, the classifier in `--paths-only` mode and
    `workflow-risk-paths.py --plan-paths`) runs through one helper,
    `workflow_expected_risk_call [--stdin-file <file>] <deadline> <output-file> <argv>...`, in
    `workflow-lib.sh`. It is a bash function that runs a short inline Python
    block as an ordinary child of the worker shell. It reads the quoted
    heredoc `PY_EXPECTED_RISK_CALL` into a local variable (`src`) and runs
    `python3 -I -c "$src" "$deadline" "$out" "$stdin_file" "$@" </dev/null >/dev/null 2>&1 || status=$?`
    (`$stdin_file` is the `--stdin-file` value, or empty)
    after `status=0`, so a nonzero status never trips `set -e` and nothing
    the helper starts inherits the prelude's own output. The deadline is
    computed once by the stage as `$(( $(date +%s) + share ))` (bash 3.2 has
    no `EPOCHSECONDS`; the whole-second floor can only shorten the share by
    under a second, the safe direction). The Python block:
    1. returns `124` without starting anything when
       `deadline - time.time() <= 0`;
    2. starts the command with `subprocess.Popen(argv, stdin=<stdin>,
       stdout=<output file>, stderr=DEVNULL, start_new_session=False)`,
       where `<stdin>` is the `--stdin-file` file opened read-only when one
       is given and `DEVNULL` otherwise: no
       shell, no `preexec_fn`, default `close_fds`; the output file is a
       regular file in the prelude's own `tmp_dir`, never a pipe;
    3. waits with `proc.wait(timeout=deadline - time.time())`;
    4. on `subprocess.TimeoutExpired` calls `proc.kill()` (SIGKILL by pid to
       its own child, which it has not reaped, so the pid cannot have been
       reused), then `proc.wait()`, and returns `124`;
    5. otherwise returns the command's exit status, except that a command's
       own `124`, or death by a signal, becomes `1`, so `124` means only
       "the share expired"; a command that cannot start (`OSError`) gives
       `127`.
    Every input of an evidence command is an argument or a file, including
    any stdin, which is either `/dev/null` or a `--stdin-file` in the work
    directory. **Stdin audit of every D6 helper call** (V27):
    - step 1: the configuration resolver command that
      `workflow_repository_mode` wraps (`python3 <resolver> mode
      --repo-root <root>`, V7) runs through the helper with arguments only,
      and its `KEY=VALUE` output is read from the output file;
    - step 2: `workflow-risk-paths.py --repo-root <root>` reads its
      evidence JSON from stdin, so the step writes `{"changed_files": []}`
      to `map-check.json` in the work directory and passes it with
      `--stdin-file`; the only stdin-reading call;
    - steps 4, 5 and 8: `gh pr view` and `gh pr diff --name-only` take
      arguments only;
    - step 6 and `gh repo view`: `gh api graphql` passes the query inline
      with `-f`/`-F` (never `--input`), and the compare and `contents`
      GETs take arguments only; `git for-each-ref`, `git rev-parse`,
      `git cat-file -e`, `git rev-list --count` and `git diff --name-only`
      take arguments only;
    - step 8: the base64 decode reads its input file by argument, and the
      extractor reads the plan through `--plan-file` (D11);
    - classification: `run-epic-risk-classifier.sh --paths-only --input
      <file> --json` reads its input file by argument (V27); its own
      internal pipe into `workflow-risk-paths.py` is inside its process
      and not the helper's stdin.
    It never
    calls `communicate()`, never signals a process group, and
    installs no Python signal handlers, so the default action of SIGTERM
    and SIGINT applies to it.
  - **Output paths.** Each helper call gets its own output path in the
    work directory: calls that can repeat (the `gh pr view` head reads,
    refs pages, compares) use a name with a per-run call counter (for
    example `call-07.out`), and a call made at most once per run may use a
    fixed name (`plan.b64`, `plan.md`, `plan-paths.json`). An output path
    is never reused, so a later call cannot overwrite or be confused with
    an earlier call's output.
  - **Mapping.** The evidence step reads an output file only after a zero
    status. On the first `124` it stops, skips the remaining steps and
    prints the Unknown `evidence_timeout` result (D8). Other statuses follow
    D6 (for example a missing ref or a failed lookup). None fails the prelude
    (BR5, BR8, AC14).
  - **Why this bounds the stage.** Every external command shares the one
    deadline, and the bash steps between commands only run `jq` over output
    already read. SIGKILL also ends a stopped command (V26). Because output
    goes to a regular file, a descendant that keeps the descriptor open
    cannot delay the wait, which ends when the direct child exits; a pipe
    read with `communicate()` would wait for end of file instead (V26).
  - **The outer supervisor stays as it is.** The helper and its command
    stay in the worker's process group: no new session, and the evidence
    step never uses `setsid`, the `timeout` command or `gh_api_bounded`,
    which could move a descendant out of that group. The supervisor's
    existing kill of the worker group on its timeout or on an interrupt
    (V5) therefore reaches them. `run-bounded-prelude.sh` gains only
    `expected_risk` in the stage allowlist (D2); its supervisor block,
    `stop_tree()` and worker environment are unchanged.
  - **Accepted residual.** Any descendant of a killed call can outlive it,
    because the SIGKILL goes to the direct child only: for example a helper
    that `gh` spawns, or the `python3` and `jq` children of the classifier
    or `git`'s own subprocesses. Each stays in the worker group, so on an
    outer timeout the supervisor's teardown reaches it; after a successful
    prelude run it may finish after the prelude exits. It holds none of the
    prelude's descriptors (it inherits only `/dev/null` and the call's
    output file). To keep each call self-contained, every `gh pr`
    call passes `-R <owner>/<repo>`, and every `gh api` call names the
    repository explicitly (`repos/<owner>/<repo>/...` paths and GraphQL
    `owner`/`name` variables, never the `{owner}`/`{repo}` placeholders).
    The slug comes from `WORKFLOW_TARGET_GITHUB_REPO` when set and valid,
    as in `repo_slug` (V7), otherwise from one
    `gh repo view --json nameWithOwner` call made through the helper; an
    unresolved slug maps to `evidence_unavailable`. For example, with
    `WORKFLOW_TARGET_GITHUB_REPO` unset in a checkout that has several
    remotes and no `gh repo set-default`, `gh repo view` fails without
    prompting (stdin is `/dev/null`) and the section reports Unknown;
    setting `WORKFLOW_TARGET_GITHUB_REPO` or running `gh repo set-default`
    resolves it.
- **D4 — Evidence step: `workflow_expected_risk_evidence`.** A new function in
  `workflow-lib.sh` (the prelude already sources it, and the existing
  single-item evidence helpers live there, V7). Arguments: the scope file, the
  effective base branch, the repository root, the absolute share deadline
  and a work directory inside the prelude's `tmp_dir` for the per-call output
  files. Every external command goes through `workflow_expected_risk_call`
  (D3). It applies the steps in D6
  in order, makes only the lookups the next step needs, and prints one JSON
  object `{evidence, classification}` (shape in D8). It uses only read-only
  calls: `gh repo view --json nameWithOwner` (only when the slug is not
  configured, D3), `gh pr view`, `gh pr diff --name-only`, `gh api graphql` with a
  `query` (never a `mutation`) passed inline as `-f query=...`, so the query
  text (which contains `refPrefix` for the branch lookup) appears in the
  command's arguments, never through `--input` or a file, which the runbook's
  Step 7 shim relies on; `gh api` GET on
  `repos/<owner>/<repo>/compare/<base>...<oid>` (always pinned to a commit
  oid, D6 step 6) and `repos/<owner>/<repo>/contents/...?ref=<sha>`, and local `git for-each-ref`,
  `git rev-parse`, `git cat-file -e`, `git rev-list --count` and
  `git diff --name-only`, plus the fixed local `python3 -I -c` base64
  decode of a remote plan (D6 step 8), which reads and writes only files
  in the work directory. `gh pr view` covers both reads of an open pull
  request's `headRefOid` in D6 steps 4 and 8 (before and after the diff),
  and `git for-each-ref` and `git rev-parse` cover the pinned local tips and
  base; no other verb is added for the snapshot checks. The per-call output
  files (D3) are local temporary files in the prelude's `tmp_dir`, not
  repository or tracker state. It never runs `git fetch`, `git pull` or
  `git remote update` (BR8, AC10).
- **D5 — Reuse the classifier's path logic: `--paths-only` mode.**
  `run-epic-risk-classifier.sh` gains `--paths-only`, valid only with
  `--input <file>` and `--json`. It rejects `--pr`, `--why-safe-file` and
  `--merge-session` with exit `64`, and ignores `--max-risk`. In this mode the
  classifier rebuilds project map matches with `workflow-risk-paths.py`
  exactly as today (V8), then calls the unchanged `changed_file_risk`. It
  skips blockers, CI policy, why-safe evidence and merge-session metadata, and
  prints `{risk, reasons, files, read_only_guarantee}`.
  `changed_file_risk` gains one additive output field, `files`: one entry per
  path, `{path, risk, reasons, floor}`. `floor` is `true` exactly when the
  function set `floor_reason` for that path (protected paths and non-test or
  lint CI workflows, V8). The default mode reads only `.risk` and `.reasons`
  from `changed_file_risk`, so its output keys and values do not change (see
  Rule 5 table). No category, floor or rank is added, removed or re-ranked
  (spec D4). Categories stay defined only in the classifier and the map stays
  defined only in `workflow-risk-paths.py`.
- **D6 — Evidence selection order (implements matrix rows 3 to 8 and BR2).**
  `workflow_expected_risk_evidence` stops at the first step that decides:
  1. **Hub mode.** The resolver's output file holds `KEY=VALUE` lines
     (for example `WORKFLOW_MODE=single_repo`); the step reads the mode
     with `workflow_context_value WORKFLOW_MODE "$(cat <output file>)"`.
     A mode of `workflow_hub` → Unknown `product_repo_unresolved` (C1). A
     failed call or a missing or empty value → Unknown
     `evidence_unavailable` (internal).
  2. **Map validity.** Run `workflow-risk-paths.py --repo-root <root>` with
     `{"changed_files": []}` as its stdin, written to `map-check.json` in
     the work directory and passed through the helper's `--stdin-file` (D3;
     with `/dev/null` as stdin the helper exits `2`, V27). Any nonzero exit, whatever the cause (invalid
     map, unreadable YAML, missing PyYAML for the review parser, an identity
     error), → Unknown `risk_map_invalid` with the general reason "path risk
     configuration cannot be read" (Section wording).
     This runs before any remote lookup, so an invalid map wins over rows 4
     to 8 (row 3 precedes them).
  3. **Pull request evidence available.** No numeric `resolvedIssueNumber`
     (for example a Linear deferred scope), `trackerReadDeferred: true`, or
     `items[0].prEvidenceUnavailable: true` → Unknown `evidence_unavailable`
     (pull request).
  4. **Open implementation pull requests.** From `items[0].pullRequests.open`,
     keep entries whose `headRefName` starts with an implementation kind
     (`HEAD_REF_IMPL_KIND_RE`, D9). More than one → Unknown
     `multiple_open_prs`. Exactly one → read `headRefOid` with `gh pr view`
     (head A), then changed files with `gh pr diff --name-only` (the merge
     gate's own file source, V8), then `headRefOid` again with
     `gh pr view --json headRefOid` (head B). `gh pr diff` cannot be pinned to
     a commit, so this re-read is the single-snapshot check (BR10): when head
     B differs from head A, the files may belong to either revision →
     Unknown `evidence_unavailable` with `moved: true` and detail
     `pull_request` (reason "evidence moved during lookup"). There is no
     retry. When
     they match, head A is the source SHA. A failed read (any of the three)
     → Unknown `evidence_unavailable` (pull request). No changed files → Unknown `empty_change`. Otherwise the pull
     request is the selected source.
  5. **Merged implementation pull requests.** From
     `items[0].pullRequests.merged`, keep implementation-kind heads. When any
     exist, read the merge commit of the one with the latest `mergedAt` with
     `gh pr view <n> --json mergeCommit` (C2). A failed read → Unknown
     `evidence_unavailable` (pull request).
  6. **Candidate branches.** Remote branches come from the GraphQL connection
     `repository.refs(refPrefix: "refs/heads/", query: "<issue>", first: 100)`
     (name and target oid). Because `query` is a substring match (issue `14`
     also matches `fix/1449-x`), the step pages through
     `pageInfo.hasNextPage`/`endCursor` until the last page, all inside the
     D2 share. A failed page, or a page response without `pageInfo`, →
     Unknown `evidence_unavailable` (branch). If the share expires while
     paging, the outcome is `evidence_timeout` (D3). A partial list is never
     used. Each remote branch's tip is the `target.oid` its page returned.
     Local-only branches come from one
     `git for-each-ref --format='%(refname) %(objectname)' refs/heads/` read,
     keeping entries whose name is not on the remote list; each one's tip is
     the `objectname` from that same output (no separate `git rev-parse` of
     the branch). Remote-tracking refs are ignored as candidates, because the
     hosting service reports the current remote state (BR10). A branch is
     an implementation branch for the item when its name matches
     `^HEAD_REF_IMPL_KIND_RE/HEAD_REF_TEAM_PREFIX_RE<issue>(-|$)`. Remove the
     head branches of all merged implementation pull requests (C2). A
     remaining branch is a candidate when it has commits ahead of its
     comparison point: the latest merge point (a commit SHA from step 5) if
     step 5 found merged pull requests, otherwise the effective base.
     **Remote branches.** Without merged pull requests, each branch gets
     exactly one compare call, `compare/<base>...<oid>`, and both `ahead_by`
     (candidacy) and `files[].filename` (the changed files, if this branch
     is selected) come from that same response. With merged pull requests,
     candidacy uses `compare/<merge SHA>...<oid>`, which is pinned on both
     sides to commits and so cannot change; only the single selected
     candidate then gets one `compare/<base>...<oid>` call for its files.
     The head side is always pinned to the oid, never the branch name; the
     base side is read once, in the same response as the files.
     **Local-only branches.** The base is resolved once with
     `git rev-parse --verify` of `refs/remotes/origin/<base>`, else
     `refs/heads/<base>`, to a SHA, and the merge commit is used only if
     `git cat-file -e` finds it locally. Candidacy uses
     `git rev-list --count <point SHA>..<tip SHA>` and the changed files use
     `git diff --name-only <base SHA>...<tip SHA>`, so each read uses
     commits resolved once.
     The changed files and the source label's tip therefore always describe
     one commit, even if the branch or the base moves during the lookup
     (BR10). Any failed query, missing base or ref, or null effective base
     when a comparison is needed → Unknown `evidence_unavailable` (branch).
     More than one candidate → Unknown `multiple_branches`.
     GitHub's compare response lists at most 300 changed files and does not
     page them (V23). When the files response has 300 or more entries in
     `files`, or the field is missing on a response that reports commits
     ahead, the list may be truncated → Unknown `evidence_unavailable`
     (branch), never a classification of a partial list. No changed files →
     Unknown `empty_change`. Otherwise the branch is the selected source.
  7. **Already merged.** Step 5 found merged pull requests and step 6 found no
     candidate → `already_merged` (row 5).
  8. **Plan.** The plan document comes from exactly one open pull request
     whose head starts with `implementation-plan/`, read with step 4's
     pattern: `headRefOid` with `gh pr view` (head A), the changed paths with
     `gh pr diff --name-only`, then `headRefOid` again (head B). When B
     differs from A → Unknown `evidence_unavailable` with `moved: true` and
     detail `plan` (reason "evidence moved during lookup"), no retry.
     Otherwise the plan path is the single changed path matching
     `workflow_is_plan_document_path`, and its content is read with the
     `contents` API at `ref=<A>`, so the path list and the content describe
     the same commit (a plan file missing at A is a failed read). The
     `contents` call runs through the helper with
     `--jq 'if .encoding == "base64" then .content else error("encoding") end'`,
     so its output file holds the base64 text. Any other encoding is a
     failed read, including the `encoding: "none"` response GitHub returns
     for a file larger than 1 MB, which gives Unknown rather than a
     prediction from partial content (the safe direction); a second helper call runs a fixed
     `python3 -I -c` decode (`base64.b64decode` of that file, written to
     its own output file `plan.md` in the work directory). Before it
     builds `repos/<owner>/<repo>/contents/<path>?ref=<A>`, the step checks
     that the path uses only `[A-Za-z0-9._/-]`; any other character (for
     example `?`, `&`, `#`, `%` or a space, which could change the request)
     is a failed read, with no `contents` call. This check is stricter
     than `workflow_is_plan_document_path` and D11's accepted characters,
     in the safe direction: an unusual but valid plan path gives Unknown,
     never a request whose query the path could change. If no plan pull
     request is open, it comes from the local checkout: the development folder
     whose issue number matches (`extract_github_issue_number`, the same
     lookup the prelude's framework-mode gate uses, V7), file
     `2_*_implementation-plan.md`. The step extracts the plan's paths with
     `workflow-risk-paths.py --plan-paths --repo-root <root> --plan-file
     <file> --plan-path <repo-relative plan path>` (D11), a local read that
     makes no `gh` or network call. `<file>` is the checkout path
     `<root>/<repo-relative plan path>` for a local plan, and the decoded
     `plan.md` in the work directory for a remote plan; `--plan-path` is
     the repository-relative path in both cases, used only to resolve
     relative links. More than one open plan pull
     request, more
     than one matching folder or plan file, a failed read, or a merged
     `implementation-plan/` pull request in scope with no local plan file (a
     stale checkout) → Unknown `evidence_unavailable` (plan). No plan → Unknown
     `no_evidence`. A plan whose extracted paths (D11) are empty → Unknown
     `plan_names_no_files`. Otherwise the plan is the selected source, labeled
     as a prediction.
  **Snapshot scan (BR10).** Every pair of reads that must describe one
  revision is pinned or re-checked:
  - open implementation pull request (step 4) and open plan pull request
    (step 8): head read before and after the unpinnable diff; plan content
    read at head A;
  - merged pull requests (step 5): a merge commit SHA is immutable, so the
    merge point cannot drift;
  - remote branches (step 6): head side pinned to the page's oid; the
    candidacy and files values come from one response, or the candidacy
    compare is commit-to-commit;
  - local-only branches (step 6): tips from one `for-each-ref` output, base
    resolved once to a SHA.
  The remaining reads are not pinned to one commit; each is accepted, with
  the reason:
  - The scope's pull request lists come from the prelude's own scope
    resolution, one input taken once; a pull request that closes after it
    still yields a consistent head and diff through the A/B check.
  - The GraphQL branch pages are separate requests with no shared snapshot,
    so a branch created or deleted while paging may be missed or listed;
    each listed branch is still pinned to its own oid, so its files never
    mix revisions.
  - The local `for-each-ref` names and the remote GraphQL list are read at
    different moments. A branch pushed in between may be treated as
    local-only or as remote. Either way it is pinned to one commit (the
    `objectname` or the `target.oid`), so its files never mix revisions.
  - Plan content is read at commit A (or once from the local file), but
    D11's existence checks (rule 5 steps 1 and 2) read the local working
    tree. Only an absent root token with no `/`, no extension and no
    well-known name depends on existence, so a mismatch can only move such a
    token into or out of D11's documented drop list; it is a local read of
    the operator's checkout.
  - The risk map is read by step 2 and again by the classifier; both are
    local reads of the operator's checkout, and a map that breaks in between
    makes the classifier fail, which maps to `evidence_unavailable`
    (internal), never to a mixed result.
  The local plan file is read once.
  When a source is selected, the function calls the classifier in
  `--paths-only` mode on the evidence paths (D5). A classifier failure →
  Unknown `evidence_unavailable` (internal). A lookup that a decided step does
  not need is never made. For example, with two open implementation pull
  requests no branch or plan lookup runs, so an unreadable branch cannot
  change the outcome.
- **D7 — Decision function `expected_risk_section`.** A new function in
  `run-bounded-prelude.sh`, beside `guardrails_scope_max_risk` (V4), so
  tests can extract and table-test it the same way (V9). It is one jq program
  over the inputs in D8 and returns `{expectedRisk, lines}`. Rows, first match
  wins (the spec matrix, unchanged):
  1. delegated merge off → `not_compared`, reason "a human merges in this
     run". The expected risk shown follows the evidence: the level when a
     source was classified, otherwise "unknown" with the evidence reason as an
     extra line. For `already_merged` evidence the merged sentence is the extra
     line.
  2. evidence `evidence_timeout` → `unknown`.
  3. evidence `evidence_unavailable`, `product_repo_unresolved` or
     `risk_map_invalid` → `unknown`.
  4. `multiple_open_prs` → `unknown`.
  5. `already_merged` → `not_compared`.
  6. `multiple_branches` → `unknown`.
  7. `empty_change` → `unknown`.
  8. `no_evidence` or `plan_names_no_files` → `unknown`, with the low-ceiling
     hint only when the ceiling is `low`.
  9. classified level ranks above the ceiling → `exceeds_max_risk`.
  10. otherwise → `within_max_risk`.
  Rows 9 and 10 are reachable only with a selected source and a
  classification (D6 never selects a source without paths).
- **D8 — Data shapes.**
  - Evidence step output: `{"evidence": {"status": "selected"|"unknown"|"already_merged", "reasonCode": <code or null>, "reasonDetail": "pull_request"|"branch"|"plan"|"internal"|null, "moved": true|false, "source": {"kind": "pull_request"|"branch"|"plan"|"none", "number", "sha", "name", "path", "location"}, "paths": [...]}, "classification": {risk, files} | null}`.
  - Decision input: `{evidence, classification, delegatedMerge, ceiling: {value, source}, maxRiskLine, maxRiskFlagGiven}`.
  - Prelude output (additive): `policyRecommendation.expectedRisk` =
    `{advisory: true, outcome, outcomeLabel, level, reasonCode, reason, evidenceReasonCode, evidenceReasonDetail, evidenceMoved, evidenceReason, source: {kind, text, number, sha, name, path}, ceiling: {value, source, text}, maxRiskLine, delegatedMerge, contributingPaths: [{path, risk, reason, floor}], contributingPathsMore, mapPointer, floorNote, lowCeilingHint}`
    and `policyRecommendation.confirmationSummary.expectedRiskLines` (array of
    strings). `evidenceReasonDetail` copies the evidence step's `reasonDetail`
    (`pull_request`, `branch`, `plan`, `internal` or `null`) and
    `evidenceMoved` copies its `moved` boolean, so a consumer can tell a
    moved pull request from a moved plan. Neither field is added for `--epic` or `--items` (D1).
    `preludeVersion` stays `1` because the change is additive. The display
    strings live under the key `text`, never `label`: jq before 1.7 cannot
    read an unquoted `.label`, and `test-run-bounded-prelude.sh` already
    guards the prelude against `label` bindings (#1523).
  - **Binding enumeration** — machine values. `outcome`: `within_max_risk`,
    `exceeds_max_risk`, `unknown`, `not_compared` (display labels from the
    spec's Statuses table). `reasonCode`: `delegated_merge_off`,
    `evidence_timeout`, `evidence_unavailable`, `product_repo_unresolved`,
    `risk_map_invalid`, `multiple_open_prs`, `already_merged`,
    `multiple_branches`, `empty_change`, `no_evidence`, `plan_names_no_files`,
    and `null` for rows 9 and 10. `ceiling.source`: `invocation_flag`,
    `guardrails`, `guardrails_default`, `conservative_defaults`. `source.kind`: `pull_request`,
    `branch`, `plan`, `none`.
- **D9 — Shared branch patterns.** Move `HEAD_REF_TEAM_PREFIX_RE` and
  `HEAD_REF_IMPL_KIND_RE` (V10) from `run-epic-scope-resolver.sh` to
  `workflow-lib.sh`, unchanged, so the resolver and the evidence step use one
  definition. The resolver sources `workflow-lib.sh` at line 7 (V10), before
  any use. `HEAD_REF_KIND_RE` and `HEAD_REF_KIND_PREFIXES` stay in the
  resolver because only it uses them.
- **D10 — Advisory only.** The stage never changes `requiresConfirmation`,
  `confirmationReason`, `effectivePolicy`, `selectedPolicy`, `fieldSources`,
  `copyPasteCommand`, `copyPasteCheckpointCommand`, or
  `confirmationSummary.invocationBinding`, and never makes the prelude exit
  nonzero (BR1, AC8). With all flags explicit and "Exceeds max risk",
  Protocol 91 proceeds as before; the surfaces say so (D12). Confirming the
  summary does not waive a later Gate 5 risk stop.
  The prelude runs under `set -euo pipefail`, so its own steps for this
  stage are guarded too. Each of them is wrapped in an `if !` guard: validating
  the evidence step's JSON (object with `evidence` and `classification`, the D8
  value types, `classification.files` an array of objects with string
  `path` and `risk`, and `moved: true` only together with status `unknown`,
  reason code `evidence_unavailable` and detail `pull_request` or `plan`;
  any other combination fails validation and gets the fallback), computing the D7 inputs, running
  `expected_risk_section`, and attaching `expectedRisk` and
  `expectedRiskLines` to the policy file. On any failure the prelude does
  not call `error_exit`. It attaches a fixed fallback instead: outcome
  `unknown`, reason code `evidence_unavailable`, detail `internal`, reason
  `evidence could not be read`, and exactly these two lines:
  `- Expected risk: unknown; evidence: none; ceiling unknown; outcome: Unknown`
  and `- Reason: evidence could not be read`. The fallback does not read the
  ceiling, because computing it is one of the guarded steps that may have
  failed.
  The fallback is built with constant `jq -n` arguments only, so it cannot
  fail on bad input. If even attaching it fails, the stage leaves the policy
  file as it was and the prelude continues without the section. This is a
  deliberate exception to the spec's UX rule that the section appears in
  every `/run-item` summary: a summary without the section is preferred over
  a failed prelude (BR5, BR8 "never makes the prelude fail"). T4 checks
  this with well-formed evidence JSON whose `classification.files` has the
  wrong type.
- **D11 — Plan path extraction: `workflow-risk-paths.py --plan-paths`.** A new
  mode of the existing helper reads a plan document from the file named by
  the required `--plan-file <path>` and prints `{"paths": [...]}`. It never
  reads stdin. The file is opened read-only and decoded as UTF-8 with
  `errors="replace"`; a missing or unreadable file (including a directory)
  exits with the usage code `2`, which the evidence step maps to
  `evidence_unavailable` (plan). `--plan-file` is accepted only with
  `--plan-paths`. `--repo-root` stays required, because rule 5 checks
  file existence under it. The only other argument is the optional
  `--plan-path <repo-relative path of the plan>`, which may differ from
  `--plan-file` (a remote plan's content lives in the prelude's temporary
  directory) and is used only to resolve relative
  Markdown link targets (rule 5b); `--plan-path` is accepted only with
  `--plan-paths`, and its value must pass `relative_path`; otherwise the
  helper exits with its usage code `2`, which the evidence step maps to
  `evidence_unavailable` (plan). The helper
  already owns repository-relative
  path validation (`relative_path`), so every emitted path is one the
  classifier accepts. Rules, applied in this order (parser-risk; edge cases
  in the Testing Strategy):
  1. **Scope: the whole document.** Every line of the plan is read, under
     any heading or none. There is no section filter: a plan can name a
     file anywhere (a change list, a context section, a shell example), and
     the prediction must cover every file it names (BR2, BR4).
  1a. **Every line counts.** Checklist items, plain bullets, prose, table
     rows, blockquotes and fenced block content are all read. Outside
     fences, both inline code spans (rules 3 to 5) and plain text (rule 5b)
     are read, so a file the plan names in any of these formats is
     extracted unless it falls in the exhaustive drop list below (BR2 "the
     files the plan names").
  2. **Fenced code blocks are read as plain text.** Fences follow the
     CommonMark rules:
     - an opener is a run of three or more backticks or three or more
       tildes, indented at most three spaces, optionally followed by an
       info string; a backtick opener's info string must not contain a
       backtick, so a line such as ```` ```scripts/a.sh``` ```` is not a
       fence (it is an inline code span, rule 3);
     - a closer is a line holding only a run of the opener's character at
       least as long as the opener, indented at most three spaces and
       followed only by optional spaces; a line with any other text after
       the run (for example ```` ```bash ```` inside a 3-backtick fence)
       is content, not a closer;
     - a tilde line never closes a backtick fence, and a backtick line
       never closes a tilde fence;
     - an unclosed fence runs to the end of the document, and its content
       is still read.
     Only the bare marker runs are not tokenized. An opener's info string
     is read as plain text under rule 5b, so a path in it (for example
     ```` ```bash scripts/a.sh ````) is kept. Each content line is
     read exactly as a plain-text line under rule 5b (link targets, then
     tokens, with the strict keep conditions (i) to (iv)); backticks inside
     a fence never open a code span, so the permissive code-span rule 5
     never applies to fence content. Shell examples and placeholders such
     as `<placeholder>`, `$VAR/x` or `foo/bar` therefore add nothing, while
     a protected path in a shell example, such as
     `scripts/development-workflow/delete-branch.sh` in a `bash` fence, is
     kept.
  3. **Candidates are inline code spans** (outside fences). A span opened by N backticks closes
     at the next run of exactly N backticks on the same line. An unmatched
     opener is literal. Every span on a line is a candidate.
  4. **Normalization.** Trim the span text. Strip one leading `./`. Strip
     one trailing `/` (a directory mention such as `app/auth/` becomes
     `app/auth`, which matches the floor pattern `*/auth`). The same
     one-slash strip applies to all three sources: code spans, plain-text
     tokens and Markdown link targets (rule 5b).
  5. **Acceptance (syntactic only).** The token is defined negatively. Let
     the rejected character set R be: any character for which Python's
     `str.isspace()` is true, the backtick, `<`, `>`, `*`, `?`, `:`, `#`,
     `{`, `}`, `~` and `"`. A token is a candidate only when all of these
     hold:
     - it contains no character from R;
     - it passes the helper's existing `relative_path`: nonblank, no
       backslash, no control or line-break character (code points below 32,
       127, U+0085, U+2028, U+2029), and no empty, `.` or `..` segment when
       split on `/` (so a leading or doubled `/`, or a second trailing `/`
       left after rule 4, rejects it);
     - it is not made only of digits and dots (`^[0-9.]+$`).
     Every other character is allowed, including `$`, `(`, `)`, `,`, `=`,
     `!`, `%`, `'`, `&`, `[`, `]`, `@`, `+` and non-ASCII letters. So
     framework route files such as `app/api/auth/[...nextauth]/route.ts`,
     `app/routes/auth/$provider.tsx` (both floors under `*/auth/*`) and
     `app/(marketing)/page.tsx` are kept, and a bracket placeholder such as
     `docs/specs/developments/[timestamp]_x/1.md` is classified by its
     directory, which is harmless. A candidate is then:
     1. kept when `<repo-root>/<token>` is an existing file. This covers root
        files such as `REVIEW.md` and existing extension-less files such as
        `hooks/pre-commit`;
     2. for a token without `/` that is not an existing file: kept when its
        name has an extension (matches `^.+\.[A-Za-z0-9]{1,10}$`, for example
        a new `delete-branch.sh` or `NOTES.md`) or is one of the well-known
        extension-less root file names `Dockerfile`, `Makefile`, `Procfile`,
        `Gemfile`, `Jenkinsfile` and `LICENSE`; dropped otherwise (bare
        words, `.gitignore`-style dotfiles without an extension);
     3. kept in every other case: any token with a `/`, with or without an
        extension, whether or not it exists. A plan's new extension-less file
        (`auth/session`, `.github/workflows/new`) therefore reaches the
        classifier although the checkout does not have it yet (BR2).
     There are no semantic rejections. Branch names (`fix/1449-x`), git refs
     (`origin/develop`), repository slugs (`owner/repo`) and similar slash
     tokens mentioned anywhere in the plan are kept and classified as
     uncategorized paths (`medium`). So is a JSON field path whose last part
     looks like an extension (`confirmationSummary.text`); one whose last part
     is longer than ten characters (`policyRecommendation.expectedRisk`) is
     still dropped by step 2. That over-inclusion is accepted: it is
     advisory (D10) and in the safe direction (see "Conservative direction"
     below). A token that names an existing directory (with or without
     one trailing `/`) is also kept, because dropping it could drop a floor match such as
     `scripts/auth` (`*/auth`).
     **What can still be dropped.** This list is the complement of rules 1
     to 5b, so it is exhaustive by construction. No text is excluded by its
     position: every line is read, including fence info strings and fenced
     content (rules 1 and 2); the only characters never tokenized are the
     fence marker runs themselves (the opening and closing runs of
     backticks or tildes). Otherwise only the token-level rules below drop
     anything. A code span that wraps across lines is not recognized
     by rule 3; its unmatched backtick is literal, so its words are read as
     plain text under rule 5b. An inline code
     span outside a fence, after rule 4's normalization, is dropped
     exactly when one of these holds:
     - it contains a character from R (this covers `<...>` placeholders,
       globs with `*` or `?`, URLs with a scheme through `:`, anchors and
       line suffixes through `#` and `:`, and any whitespace);
     - it fails `relative_path`: blank, a backslash, a control or line-break
       character, or an empty, `.` or `..` segment (this covers a leading
       `/`, a doubled `/` or a second trailing `/`, and `../` paths; one
       trailing `/` is stripped by rule 4 and is not a drop);
     - it is made only of digits and dots;
     - it has no `/`, is not an existing file, does not match
       `^.+\.[A-Za-z0-9]{1,10}$` and is not one of the six well-known root
       file names.
     Every other span is kept. For plain text (rule 5b), including every
     fenced content line, a token is dropped
     exactly when, after rule 5b's stripping, it fails the R,
     `relative_path` or digits-and-dots checks, or none of rule 5b's keep
     conditions holds: that is, it is not an existing file or (with `/`)
     an existing directory, it has no `/` or its last segment has no
     extension, it is not a well-known root file name, and it has no `/`
     or its first segment is not an existing top-level entry. In practice
     plain text drops absent extension-less tokens with `/` whose first
     segment is not an existing top-level entry (for example
     `newtop/auth/session` in a repository without `newtop/`, or
     `app/auth/` when `app/` does not exist), absent root names other than
     the well-known ones (for example a new `delete-branch.sh` named only
     in prose), tokens with an unpaired emphasis marker that then fail a
     check, and Markdown link targets with a scheme, a fragment-only
     target, a `./`/`../` target without `--plan-path`, or a target that
     resolves outside the repository. Inline
     code remains the reliable way to name such paths. The Risks table
     mirrors this list.
  5b. **Plain-text candidates.** Text outside inline code spans (spans are
     replaced by a space before tokenizing) and every fenced content line
     (rule 2) are also read, with stricter rules than code spans,
     so that prose such as "and/or" or "client/server" does not become a
     path:
     - **Link targets.** Each Markdown link `[text](target)` (optionally
       with a quoted title) contributes `target` as a candidate when it has
       no scheme (no `:` before the first `/`) and is not fragment-only
       (does not start with `#`). Any `#anchor` is removed, then one
       trailing `/` is stripped (rule 4), before resolution. A target that
       starts with `./` or `../`, or contains `.` or `..` segments, is
       resolved against the directory of `--plan-path` with
       `posixpath.normpath`, and kept only if the result stays inside the
       repository and passes `relative_path` (the two checks are
       deliberately redundant on the resolved target: a result that escapes
       the repository starts with `..`, which `relative_path` also
       rejects); without `--plan-path`, such a target is dropped. Any other target (no `./` or `../`) is read as
       repository-root-relative. The link text itself is tokenized like
       other plain text.
     - **Tokens.** The rest of the line is split on whitespace. From each
       token, strip leading `(`, `[`, `<`, `'`, `"` and backticks, and
       trailing `)`, `]`, `>`, `,`, `.`, `;`, `:`, `?`, `!`, `'`, `"`, `|`
       and backticks, repeatedly; strip a pair of emphasis markers (`*`,
       `**`, `_` or `__`) only when the same run appears at both ends; then
       strip a trailing line suffix `:<digits>(-<digits>)?` or
       `:L<digits>(-L?<digits>)?` and a `#anchor` suffix, as for link
       targets; then strip one trailing `/` (rule 4); then strip one leading `./`. A leading `.` is kept,
       so `.github/...` survives. An unpaired emphasis marker is not
       stripped, so the token then fails the R check (`*`) or keeps a
       leading or trailing `_` and is dropped unless a keep condition still
       holds.
     - **Keep** a plain-text candidate only when it passes the same R,
       `relative_path` and digits-and-dots checks as a code span and one of
       these holds: (i) it is an existing file, or it contains `/` and is
       an existing directory; (ii) it contains `/` and its last segment
       matches `^.+\.[A-Za-z0-9]{1,10}$`; (iii) it is one of the six
       well-known root file names; (iv) it contains `/` and its first
       segment is an existing top-level entry (file or directory) of
       `--repo-root`. Condition (iv) keeps new extension-less paths under
       an existing top-level directory, such as `app/auth/session` (when
       `app/` exists), `.github/workflows/release` or `hooks/pre-push`,
       while prose such as "and/or", "client/server" or "TCP/IP" stays out
       because `and`, `client` and `TCP` are not top-level entries. An existing directory without `/` (for
       example the bare word `docs`) is not kept, so common prose words
       that happen to name root directories do not become paths.
     Plain-text and code-span paths share rule 6's ordering and
     de-duplication.
  6. **Order.** Keep the first occurrence of each path, in document order.
  Plans written before this change are read with these rules as they are.
  A plan that names no path anywhere yields no paths (outcome
  `plan_names_no_files`), which fails toward Unknown
  rather than a guessed level (spec D3).
  **Conservative direction.** The extractor deliberately prefers including a
  path a plan only mentions (for example in a "Not changed, with reason"
  list) over dropping a path the plan will change. It reads the whole
  document: an earlier revision read only change sections and skipped
  fenced blocks, and was changed because a plan could name a low-risk file
  in a change section and a protected file elsewhere (or in a shell
  example) and receive a misleading low prediction. The prediction
  therefore covers every file the plan names, including context files it
  only reads, such as protocols, so it can predict higher than the actual
  change. Once an implementation pull request exists, its actual diff
  supersedes the plan (D6 order, BR2). The expected risk is the
  highest risk among the evidence paths (BR4), so an extra path can only
  keep the level or raise it, never lower it. The section is advisory (D10):
  a false "Exceeds max risk" costs the operator a look, while a false
  "Within max risk" would hide a merge-gate stop. An earlier revision of this
  plan read checklist items only; it was reverted because a plan mixing
  checklist items with plain bullets or tables could then classify only the
  checklist subset and report a misleading "Within max risk". For the same
  reason, rule 5 step 3 keeps extension-less slash tokens that do not exist
  yet: an earlier revision required them to exist, which dropped a plan's
  new extension-less floor path and could report "Within max risk" from the
  remaining low-risk files. A later revision added semantic rejections
  (branch, ref, slug and host prefixes); they were removed because each one
  could still drop a real floor path (`feature/auth`, `org/secrets`,
  `conf.d/secrets`), and the slug rule needed a `gh` call outside D4. A path the plan only mentions can also change the
  section's advice text, not only its level. A mentioned floor path adds the
  floor note and appears as a contributing path, and a mentioned mappable
  path can add the map pointer (D7). That text is advisory (D10) and errs in
  the same direction: it can only name more risk than the change carries,
  never hide a floor.
- **D12 — Surfaces describe the section once.** Protocol 91's bounded-prelude
  section and `bounded-run-prelude.md` carry the normative description: what
  the section shows, that it is advisory, and that Gate 5 stays
  authoritative. Both texts link
  [`guardrails.md#mapping-product-paths-to-low`](../../../workflow/development-workflow/guardrails.md#mapping-product-paths-to-low)
  as the way to map product paths to `low` (AC9). Each `/run-item` command,
  skill and agent surface adds one sentence that points to them (file list in
  Layer-by-Layer Changes). T3 asserts both links, and runbook Step 11 checks
  them by hand.
- **D13 — Changelog fragment.** One fragment,
  `changelog.d/1449.added.expected-merge-risk-confirmation.md`. Body in
  Implementation Order step 9.

### Section wording

The section header is `Expected merge risk:`. The prelude's text renderer
prints it with its lines directly after the `Effective policy:` lines and
before `Human checkpoints:` (V4).

The section is plain text and contains no backtick characters. This
includes risk levels, flags, guardrail keys and paths, in both the text
output and `expectedRiskLines`. Where the spec writes a value in backticks
(for example "uncategorized files default to `medium`"), the backticks are
Markdown formatting in the spec, not part of the output, so tests assert
`uncategorized files default to medium`. The backticks in the indicative
wording below follow the same convention.

**Binding enumeration** — strings tests assert (quoted from the spec where the
spec quotes them):

| Element | Text |
| --- | --- |
| First line (except the D10 fallback, whose two lines D10 pins) | `- Expected risk: <level or unknown>; evidence: <source label>; ceiling <value> (<ceiling source label>); outcome: <outcome label>` |
| Source labels | `open pull request #<n> at <7-char head>`, `implementation branch <name> at <7-char tip>`, `implementation plan (prediction)`, `none` |
| Ceiling source labels | `invocation flag`, `guardrails stages.implementation.max_merge_risk`, `default; stages.implementation.max_merge_risk not set`, `conservative defaults` |
| Reason line | `- Reason: <reason>` |
| Reasons | `a human merges in this run`; `evidence lookup timed out`; `pull request evidence unavailable`; `implementation branch cannot be read`; `implementation plan cannot be read`; `evidence could not be read`; `evidence moved during lookup` (when `moved` is true; detail `pull_request` or `plan` keeps which source moved); `product repository not resolved`; `path risk configuration cannot be read; the merge gate will stop on the same error until it is repaired`; `more than one open implementation pull request`; `implementation change already merged; no implementation merge remains`; `more than one implementation branch`; `implementation change has no changed files yet`; `no implementation plan, branch or pull request yet`; `plan does not name the files to change` |
| Contributing path line | `  - <reason>` with the path's reason (its floor reason when `floor` is true, else its first reason), at most five, highest risk first then path ascending, then `  - and <N> more` |
| Map pointer | contains `docs/workflow/development-workflow/guardrails.md#mapping-product-paths-to-low` |
| Low-ceiling hint | contains `uncategorized files default to medium` and the map pointer |

Indicative wording (implementers may reword while keeping the meaning and the
named flag or guardrail):

- Exceeds advice with a flag ceiling: "A delegated merge of this change will
  stop for a human at the merge gate: expected medium is above ceiling low. To
  avoid that, re-run with `--max-risk medium`. Raising the ceiling widens what
  the runner may merge without a human."
- Exceeds advice with a `guardrails` or `guardrails_default` ceiling: the same, naming
  "raise `stages.implementation.max_merge_risk` to medium in
  `.ai-dev-workflow.yaml`, or pass `--max-risk medium` for one run".
- Floor note: "`<path>` is a floor path; the project path risk map cannot
  lower it."
- Within reminder: "The merge gate classifies the actual change at merge
  time; the change can still grow."
- Unknown reminder (rows 2 to 4, 6 to 8): "The merge gate will classify the
  actual change." Row 7 adds "The merge gate rates a change with no
  changed-file evidence as high."
- Ceiling differs from the "Max risk" line (delegated merge on): "The
  implementation merge uses ceiling medium, not the Max risk line (low)." With
  no `--max-risk` flag it adds "The copy-paste equivalent pins
  `--max-risk low`, which would become the ceiling if re-run; pass
  `--max-risk medium` to keep the current implementation ceiling."

### Delegated merge and ceiling inputs

These are computed in the prelude after the policy stage, from values the
prelude already holds (V4):

- `delegatedMerge` is true when all of these hold:
  `effectivePolicy.delegateReview` is true; `effectivePolicy.mayMerge` is
  true; `guardrails.mode` is `delegated` or `autonomous` (an invocation flag
  never grants merge that the mode forbids, `guardrails-enforcement.md` § 1,
  V11); and either `--may-merge` was explicit (`may_merge_source` empty) or
  `guardrails.stages.implementation.may_merge_pr` is true.
- `ceiling`: the `--max-risk` value with source `invocation_flag` when the
  flag was explicit (`max_risk_source` empty). Otherwise
  `guardrails.stages.implementation.max_merge_risk`, whose source depends on
  whether the key is actually set. `read_guardrails_json` fills a missing
  stage key from `DEFAULT_STAGE` (`max_merge_risk: "low"`), defined in the
  Python block of `run-bounded-prelude.sh` at lines 201-206, so the resolved
  value alone cannot tell. Its Python block therefore emits one internal
  field, `explicit_stage_keys` (for each stage, the list of keys present in
  the configuration). The field stays internal. Right after the guardrails
  stage reads the snapshot, the prelude copies the one flag it needs
  (`implementation` lists `max_merge_risk`) into a shell variable and
  replaces `guardrails_json` with `jq -c 'del(.explicit_stage_keys)'` of
  itself. Every later use of `guardrails_json`, including the prelude
  output's `.guardrails`, therefore sees exactly today's keys for every scope
  mode, so `--epic` and `--items` output stays byte-identical (D1). If the
  `del` fails, the error path is the existing `guardrails_config_unreadable`
  stop, unchanged. The source is `guardrails` when
  `implementation` lists `max_merge_risk`. It is `guardrails_default` when
  the `guardrails` section is present but the key is not set. It is
  `conservative_defaults` when the section is absent. The value is `low` in
  the last two cases.
- `maxRiskLine` is `effectivePolicy.maxRisk`. `maxRiskFlagGiven` is whether
  `--max-risk` was explicit.

---

## Verification Log

All commands run in the plan worktree at revision `91b4caf9` (V1) on
2026-12-10.

| ID | Check | Command / query | Result |
| --- | --- | --- | --- |
| V1 | Repo revision | `git rev-parse --short HEAD` | `91b4caf9`, equal to `origin/develop` |
| V2 | Dependencies | `gh issue view 1949 --json state`; `gh issue view 1048 --json state` | both `CLOSED` |
| V3 | Template flag and repository mode | `grep -n "is_template" .ai-dev-workflow.yaml`; `grep -n "^mode:" .ai-dev-workflow.yaml` | line 299 `is_template: true`; no top-level `mode:` (only `guardrails.mode: delegated` at line 338) |
| V4 | Prelude anchors | `grep -n "guardrails_scope_max_risk\|guardrails_scope_may_merge\|\"Effective policy:\"\|\"Human checkpoints:\"" scripts/development-workflow/run-bounded-prelude.sh`; read lines 534-551, 643-791 | `guardrails_scope_may_merge` 324, `guardrails_scope_max_risk` 342; sources are blank for explicit flags (534-551, 644-651); summary assembly 693-779 with `invocationBinding` 763-774; text renderer prints `Effective policy:` 815 then `Human checkpoints:` 817 |
| V5 | Supervisor and stderr contract | read `run-bounded-prelude.sh` lines 9-78 | single Python supervisor, `start_new_session=True`, TERM then KILL to the group; allowed stage names on line 65: `startup, configuration, guardrails, scope, artifacts, policy, output`; stage trace printed to stderr only on success |
| V6 | Deadline value | `sed -n 22,26p scripts/development-workflow/run-bounded-prelude.sh` | `BOUNDED_PRELUDE_TIMEOUT_SECONDS` default `90`, range 1..3600 |
| V7 | Existing single-item helpers in the library | `grep -n "^workflow_branch_pr_evidence_single_item\|^extract_github_issue_number\|^workflow_repository_mode\|^workflow_is_plan_document_path\|^gh_api_bounded\|^repo_slug" scripts/development-workflow/workflow-lib.sh` | `repo_slug` 313, `gh_api_bounded` 333, `workflow_repository_mode` 1848, `extract_github_issue_number` 4900, `workflow_branch_pr_evidence_single_item` 5117, `workflow_is_plan_document_path` 5153; the prelude calls `extract_github_issue_number` at line 609 |
| V8 | Classifier path logic | read `run-epic-risk-classifier.sh` 339-456 and 724-739 | `ci_workflow_is_test_or_lint` 339, `protected_risk_path` 363, `changed_file_risk` 378 (sets `floor_reason` for protected paths and non-test/lint workflows, applies project matches, then floors); `--input` rebuilds matches via `workflow-risk-paths.py` (727-736); live mode reads files with `gh pr diff --name-only` (187) |
| V9 | Test precedent for extracting a prelude function | `grep -n "awk '/^guardrails_scope_max_risk/" scripts/development-workflow/tests/test-run-bounded-prelude.sh` | line 263 |
| V10 | Branch pattern constants | `grep -rn "HEAD_REF_TEAM_PREFIX_RE\|HEAD_REF_IMPL_KIND_RE\|HEAD_REF_KIND_RE" --include=*.sh --include=*.py scripts/development-workflow`; `grep -n "source.*workflow-lib" scripts/development-workflow/run-epic-scope-resolver.sh` | defined only in `run-epic-scope-resolver.sh` (379, 386, 387); used there at 428, 486, 594, 610, 758; `test-bounded-prelude-performance.py` line 96 sets its own copies in a function-extraction harness; the resolver sources the library at line 7 |
| V11 | Mode bounds overrides | `sed -n 40,46p docs/workflow/development-workflow/guardrails-enforcement.md` | "An override may never grant authority that the mode forbids" (`assisted` plus `--may-merge` does not grant merge) |
| V12 | Bounded child pattern | `grep -n "start_new_session" scripts/development-workflow/*.sh` | `resolve-reviewer-availability.sh` 121 and `run-bounded-prelude.sh` 36; no generic bounded-command helper in `workflow-lib.sh` (only the `gh api`-specific `gh_api_bounded`) |
| V13 | No existing path-only mode, plan extractor or expected-risk code | `grep -rn -i "paths-only\|plan-paths\|expectedRisk\|expected merge risk\|expected_risk" scripts .claude .cursor .agents .codex docs/workflow AGENTS.md REVIEW.md`; `grep -rn -i "layer-by-layer\|files to modify" scripts/development-workflow/*.sh scripts/development-workflow/*.py`; `grep -rn "compare/\|refs(refPrefix\|matching-refs" scripts/development-workflow/*.sh scripts/development-workflow/*.py` | no matches for any of the three searches |
| V14 | Plan heading coverage | `ls docs/specs/developments/*/2_*_implementation-plan.md \| wc -l`; count of those with `^## Layer-by-Layer Changes`; headings of the rest | 177 plans; 168 have the exact heading; of the other 9, 5 use `Files to Modify`, `Files to create`/`Files to modify`, `Design Contracts and Layer Changes` or `Design Decisions and Layer Changes`; D11 now reads the whole document, so these headings no longer affect extraction (row kept for context) |
| V15 | `/run-item` surfaces | `grep -rl "confirmationSummary" .claude .cursor .agents .codex docs/workflow \| sort`; `ls .agents/skills/run-item-work/` | `.agents/skills/run-item/SKILL.md`, `.agents/skills/run-item/agents/openai.yaml`, `.claude/agents/item-orchestrator.md`, `.claude/commands/run-item-work.md`, `.claude/commands/run-item.md`, `.codex/skills/workflow-item-orchestrator/SKILL.md`, `.codex/skills/workflow-item-orchestrator/agents/openai.yaml`, `.cursor/agents/item-orchestrator.md`, `.cursor/commands/run-item-work.md`, `.cursor/commands/run-item.md`, `docs/workflow/development-workflow/README.md`, `bounded-run-prelude.md`, Protocol 91 (line 394); `.agents/skills/run-item-work/SKILL.md` delegates to `.agents/skills/run-item/SKILL.md` and does not name the summary |
| V16 | Frozen YAML corpus | `sed -n 1,5p scripts/development-workflow/tests/fixtures/1993-selected-yaml-parity.json` | `"base": "25e702d2..."` with a pinned-corpus oracle; it holds raw copies of the two `openai.yaml` files frozen at that base, not a live parity check |
| V17 | Sync coverage for new files | `sed -n 106,112p sync-manifest.yaml`; `grep -c "path: docs/testing/" sync-manifest.yaml`; `ls docs/testing/workflow/*.md \| wc -l` | `scripts/development-workflow/` is synced with glob `**/*`; 6 manifest entries under `docs/testing/` against 183 runbooks in `docs/testing/workflow/`, so item runbooks are not listed by convention; `changelog.d/` has only `README.md` listed |
| V18 | Expected implementation PR risk | `run-epic-risk-classifier.sh --input <scratch file listing the Layer-by-Layer files with clean CI and complete why-safe> --max-risk medium --json` | `risk: medium`, `merge_permitted: true`; medium paths: the four `.sh` files (workflow script), `workflow-risk-paths.py` and the two `openai.yaml` files (uncategorized); no floor path |
| V19 | Open PRs (bounded) | `gh pr list --state open --json number,headRefName,baseRefName`; `gh pr view 2300 --json files` at 2026-12-10T17:43Z | one open PR, #2300 (`implementation-plan/2209-design-references-spec-plan` into `develop`), touching only its own plan and runbook |
| V20 | Design assets | `gh issue view 1449 --json body` searched for `## Design assets`; `ls` of this development folder | no heading, no `assets/` folder; the runbook has no fidelity step |
| V21 | Suite selection | `sed -n 11,30p scripts/development-workflow/select-test-suites.sh` | suites declare `# covers:` lines; a suite without them covers `scripts/development-workflow/<name>.sh` and `.py` |
| V22 | Open Questions confirmed | `gh issue view 1449 --json comments` filtered on the comment title | comment by the maintainer at 2026-12-10T17:50:54Z, [issuecomment-7595191873](https://github.com/lhpaul/ai-dev-framework-template/issues/1449#issuecomment-7595191873): confirms no pause on exceeds, `/run-item` (and `/run-item-work`) only, and hub-mode Unknown "product repository not resolved" |
| V23 | Compare API file cap | GitHub REST documentation, "Compare two commits" (`https://docs.github.com/en/rest/commits/commits#compare-two-commits`), as cited in the Step 7a plan review; not re-inspected from this worktree | the changed-file list is limited to 300 files for the whole comparison and is not paged. The design does not depend on the exact number being current: any list at or above 300, or a missing list, maps to `evidence_unavailable` |
| V24 | Enforcement-surface allowlist | `sed -n 145,160p scripts/development-workflow/security-advisory-classifier.sh` | `ENFORCEMENT_SURFACE_FILES` includes `scripts/development-workflow/run-epic-risk-classifier.sh` (line 155) |
| V25 | A copied prelude finds symlinked siblings | `grep -n 'SCRIPT_DIR' scripts/development-workflow/run-bounded-prelude.sh`; `grep -n 'SCRIPT_DIR=\|workflow-risk-paths.py' scripts/development-workflow/run-epic-risk-classifier.sh` | the prelude sets `SCRIPT_DIR` from `dirname "$0"` (line 5), sources `$SCRIPT_DIR/workflow-lib.sh` (87) and calls the resolvers, gate and recommender through `$SCRIPT_DIR` (560-665); the classifier does the same (5) and runs `$SCRIPT_DIR/workflow-risk-paths.py` (727). A prelude copied into a tree whose other scripts are symlinks therefore uses that tree's siblings |
| V26 | Per-call wait and kill on macOS | a scratch `python3 -I` script on this machine (Darwin 27.0.0, Python 3.14.8): `Popen(argv, stdin=DEVNULL, stdout=<regular file>, stderr=DEVNULL, start_new_session=False)`, then `wait(timeout=...)` and, on `TimeoutExpired`, `kill()` and `wait()`, for (a) a child that stops itself with SIGSTOP (timeout 1 s), (b) `sleep 30` (timeout 1 s), (c) a child that starts `sleep 5` and prints a line (timeout 3 s); (d) the same as (c) with `stdout=PIPE` and `communicate(timeout=3)` | (a) timed out after 1.01 s and `os.kill(pid, 0)` then raised `ProcessLookupError`; (b) timed out after 1.0 s, pid gone; (c) exit `0` after 0.02 s although the grandchild still held the output file; (d) `TimeoutExpired` after 3.0 s, because the grandchild held the pipe open |
| V27 | Stdin dependencies of the evidence commands | `python3 scripts/development-workflow/workflow-risk-paths.py --repo-root . </dev/null`, then the same with stdin from a scratch file holding `{"changed_files": []}`; `sed -n 154,160p scripts/development-workflow/run-epic-risk-classifier.sh`; `sed -n 1848,1858p scripts/development-workflow/workflow-lib.sh` | exit `2` with `/dev/null`, exit `0` with the file; the classifier's `--input` value is read as a file by `normalize_fixture` (154-160); `workflow_repository_mode` runs `python3 <resolver> mode --repo-root <root>` with arguments only (1857) |

---

## Factual claim evidence

**Rule 5 — consumers of changed units** (searches V8, V10, V15 and the
consumer greps below at `91b4caf9`, across `scripts/`, `.github/`, `.claude/`,
`.cursor/`, `.agents/`, `.codex/`, `docs/workflow/` and `AGENTS.md`):

- `grep -rln "run-bounded-prelude.sh" scripts .github | grep -v /tests/` →
  `run-bounded-prelude.sh`, `framework-mode-backlog-type-gate.sh` (comment
  only).
- `grep -rn "changed_file_risk" scripts | grep -v /tests/` →
  `run-epic-risk-classifier.sh` 378 (definition) and 540 (`classify_state`).
- `git grep -l "workflow-risk-paths.py" 91b4caf9 -- scripts .github .claude .cursor .agents .codex docs/workflow AGENTS.md`
  (no filter applied; every hit is listed) →
  `scripts/development-workflow/README.md`,
  `scripts/development-workflow/run-epic-risk-classifier.sh`, and the tests
  `test-config-error-diagnostics.sh`, `test-runner-diagnostic-emitters.sh`,
  `test-workflow-risk-paths.sh`, `test_config_error_diagnostics.py`,
  `test_pr_agent_runtime.py`, `test_runner_diagnostic_emitters.py`. The two
  `.sh` test wrappers run the `.py` suites of the same name.
- `git grep -l "run-epic-risk-classifier.sh" 91b4caf9 -- scripts .github .claude .cursor .agents .codex docs/workflow AGENTS.md | grep -v /tests/`
  (filter: test files excluded; 21 test-file hits are not consumers of the
  CLI contract) → `.agents/skills/run-epic/SKILL.md`,
  `.agents/skills/run-items/SKILL.md`, `.agents/skills/run-items/agents/openai.yaml`,
  `.claude/agents/orchestrator.md`, `.claude/commands/run-epic.md`,
  `.claude/commands/run-items.md`, `.cursor/agents/orchestrator.md`,
  `.cursor/commands/run-epic.md`, `.cursor/commands/run-items.md`,
  `docs/workflow/development-workflow/guardrails-enforcement.md`,
  `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md`,
  `docs/workflow/development-workflow/protocols/95-run-epic-protocol.md`,
  `docs/workflow/retro-metrics.md`, `scripts/development-workflow/README.md`,
  `scripts/development-workflow/run-epic-delegated-gate.sh`,
  `scripts/development-workflow/run-epic-risk-classifier.sh` (itself), and
  `scripts/development-workflow/security-advisory-classifier.sh`.

| Changed unit | Consumer site | Path through the chain | Outcome after the change |
| --- | --- | --- | --- |
| `changed_file_risk` (adds `files`) | `classify_state` (540) | blockers first; only with no blockers → `changed_file_risk` → reads `.risk` and `.reasons` | unchanged: same risk, reasons, gate reason and output keys |
| `changed_file_risk` | new `--paths-only` branch | `--input` → map matches → `changed_file_risk` → prints `risk`, `reasons`, `files` | new output used only by D4 |
| classifier CLI (adds `--paths-only`) | `run-epic-delegated-gate.sh`, `security-advisory-classifier.sh`, Gate 5 (`--pr ... --why-safe-file`), Protocol 91 Step 8, Protocol 95, `run-epic`/`run-items` surfaces, `retro-metrics.md` | none passes `--paths-only` → existing argument parsing → existing mode | unchanged |
| `workflow-risk-paths.py` (adds `--plan-paths`, `--plan-file`, `--plan-path`) | classifier 727 | stdin evidence plus `--repo-root` → `evaluate` | unchanged; `--plan-paths` absent selects the existing path, which still reads stdin; only `--plan-paths` reads `--plan-file` |
| `workflow-risk-paths.py` | `test_config_error_diagnostics.py` 191, `test_runner_diagnostic_emitters.py` 2011-2026 | `--repo-root` plus `{}` or `[]` on stdin | unchanged exit codes and diagnostics (`{}` → 0, `[]` → 2) |
| prelude JSON (adds `expectedRisk`, `expectedRiskLines`) | `/run-item` surfaces (V15) reading `confirmationSummary` | agent prints the summary | the section appears; no existing field changes (D10) |
| prelude text output | human operator | `jq -r` renderer 810-823 | one section between `Effective policy:` and `Human checkpoints:` for item scope only (D1) |
| `read_guardrails_json` (emits internal `explicit_stage_keys`) | prelude guardrails stage; prelude `.guardrails` output for every scope mode; tests in `test-run-bounded-prelude.sh` reading `.guardrails.section`, `.mode`, `.stages.*` | Python block → JSON → flag copied to a shell variable → `del(.explicit_stage_keys)` → `json_get`, the D7 inputs and the output snapshot | `.guardrails` keys and values identical to today in item, epic and items runs; only the copied flag reaches the ceiling input. T4 asserts the epic and items `.guardrails` key sets equal today's |
| supervisor stage allowlist | timeout diagnostic, `test-bounded-prelude-performance.py` 155 and 171 | timeout → stage name read from the stage file | `expected_risk` is reported instead of `unknown` |
| `HEAD_REF_TEAM_PREFIX_RE`, `HEAD_REF_IMPL_KIND_RE` (moved, D9) | resolver 428, 486, 594, 610, 758; performance test 96 (own copies) | resolver sources `workflow-lib.sh` at line 7 → constants defined before use | identical values, so resolver output is unchanged |

No branch is removed or narrowed. Every change adds a field, a mode or a
stage.

**Rule 6 — scoped obligations**:

- The section is present. Scope: prelude runs with scope mode `item`.
  Discharged by D1 in the renderer and summary assembly. Checked by T3 (cases
  for each outcome) and T4 e2e (`/run-epic` and `/run-items` fixtures show no
  section).
- The map pointer is shown. Scope: rows 9 (when no contributing path has
  `floor: true`) and 8 (low-ceiling hint, ceiling `low` only). Discharged in
  `expected_risk_section`. Checked by T3 cases for AC1, AC3, AC7 and AC16.
- The floor note is shown. Scope: row 9 when at least one contributing path
  has `floor: true`. Discharged in `expected_risk_section`. Checked by the T3
  AC7 cases.
- The copy-paste note is shown. Scope: `delegatedMerge` true,
  `maxRiskFlagGiven` false, and `ceiling.value != maxRiskLine`. Discharged in
  `expected_risk_section`. Checked by the T3 AC13 case.
- The evidence lookup stays bounded. Scope: every item-scope prelude run.
  Discharged by D3's per-call deadlines with the D2 share. Checked by T4
  AC14 and cases (A) to (D).
- Lookups stay read-only. Scope: every command D4 issues. Discharged by D4's
  command list. Checked by T4 AC10 (gh call log, git wrapper log, unfetched
  ref and `FETCH_HEAD`).
- Branch evidence is complete before use. Scope: the GraphQL refs pages and
  the compare `files` list in D6 step 6. Discharged in D6 step 6 (page to the
  end; a list at or above 300 files maps to `evidence_unavailable`). Checked
  by the T4 pagination and cap cases.
- The prelude never fails on its own expected-risk steps. Scope: evidence JSON
  validation, input computation, `expected_risk_section` and attachment in
  the prelude. Discharged by the D10 `if !` guards and fixed fallback.
  Checked by the T4 wrongly typed `classification.files` case.
- `--paths-only` rejects unsupported flags. Scope: classifier invocations
  that combine `--paths-only` with `--pr`, `--why-safe-file`,
  `--merge-session`, or no `--json`. Discharged in argument validation. Checked
  by T2.

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Approved artifact base | `develop` | Work Item Runner handoff; `origin/develop` equals worktree HEAD (V1) | 2026-12-10T17:43Z, `91b4caf9` | this invocation's single item; open PRs into `develop` (V19) | `Verified` |
| Repository mode of this repository | `single_repo` | `.ai-dev-workflow.yaml` (V3) | 2026-12-10T17:43Z, `91b4caf9` | open PRs (V19): #2300 does not touch configuration | `Verified` |
| Prelude deadline | `BOUNDED_PRELUDE_TIMEOUT_SECONDS`, default 90 | `run-bounded-prelude.sh` lines 22-26 (V6) | 2026-12-10T17:43Z, `91b4caf9` | open PRs (V19): none touches the prelude | `Verified` |
| Implementation merge ceiling of this repository | `stages.implementation.max_merge_risk: medium`, `mode: delegated` | `.ai-dev-workflow.yaml` lines 338-358 | 2026-12-10T17:43Z, `91b4caf9` | open PRs (V19): none touches configuration | `Verified` |

---

## Layer-by-Layer Changes

### Workflow scripts

- [ ] `scripts/development-workflow/run-bounded-prelude.sh`: add
      `expected_risk` to the supervisor's stage allowlist (D2), the only
      change to the supervisor block; add the `expected_risk` stage for item
      scope (D1); add `expected_risk_share_seconds` and compute the absolute
      share deadline before the first evidence command (D2, D3); call
      `workflow_expected_risk_evidence` in the worker, with its output in
      `tmp_dir` (D3, D4); compute `delegatedMerge`, `ceiling`,
      `maxRiskLine` and `maxRiskFlagGiven` (Delegated merge and ceiling
      inputs), including the internal `explicit_stage_keys` field in
      `read_guardrails_json`, removed from `guardrails_json` right after it is
      read; add `expected_risk_section` (D7); attach
      `expectedRisk` and `expectedRiskLines` behind the D10 guards with the
      fixed fallback (D8, D10); render the section (Section wording). Update
      `usage()` to mention the advisory section and its deadline share.
- [ ] `scripts/development-workflow/workflow-lib.sh`: add
      `workflow_expected_risk_evidence` (D4, D6) and the per-call helper
      `workflow_expected_risk_call` with its `PY_EXPECTED_RISK_CALL` block
      (D3), and receive the two moved constants (D9).
- [ ] `scripts/development-workflow/run-epic-risk-classifier.sh`: add
      `--paths-only` and the additive `files` output of `changed_file_risk`
      (D5); document the mode in `usage()`.
- [ ] `scripts/development-workflow/run-epic-scope-resolver.sh`: remove the
      two moved constant definitions and keep the comment that points to
      their new home (D9).
- [ ] `scripts/development-workflow/workflow-risk-paths.py`: add `--plan-paths`
      with its required `--plan-file` and optional `--plan-path` (D11) and update the module docstring ("reads project-owned rules,
      matches evidence, and extracts plan-named paths").

### Tests

- [ ] `scripts/development-workflow/tests/test-workflow-risk-paths.sh` (T1).
- [ ] `scripts/development-workflow/tests/test-run-epic-risk-classifier.sh` (T2).
- [ ] `scripts/development-workflow/tests/test-run-bounded-prelude.sh` (T3);
      add `# covers:` lines for `run-epic-risk-classifier.sh` and
      `workflow-risk-paths.py`.
- [ ] `scripts/development-workflow/tests/test-bounded-prelude-performance.py`
      (T4); update its module docstring to name #1449.

### Workflow documentation and guidance surfaces

- [ ] `docs/workflow/development-workflow/guardrails.md`: new subsection
      `### Mapping product paths to low` at the end of "Project Path Risk
      Maps" (AC9). It contains a `risk_paths` example mapping product source
      paths to `low` and these cautions: floor paths stay `high` and cannot be
      lowered; a `low` mapping widens what delegated merge may land without a
      human; and the mapping applies to Gate 5 and the `/run-item` expected
      risk alike. One sentence says the `/run-item` summary points here.
- [ ] `docs/workflow/development-workflow/guardrails-enforcement.md` Gate 5:
      one paragraph saying `/run-item` prints an advisory expected merge risk
      before mutation, that Gate 5 classifies the real change and stays
      authoritative, and pointing to the guardrails note (AC9).
- [ ] `docs/workflow/development-workflow/bounded-run-prelude.md`: JSON output
      bullets for `policyRecommendation.expectedRisk` and
      `confirmationSummary.expectedRiskLines`; a new Contract item "Expected
      merge risk (advisory, `/run-item` only)" naming evidence precedence,
      outcomes, the deadline share, the read-only and no-fetch guarantee, and
      the hub-mode reason (D12, C1), and a link to
      `guardrails.md#mapping-product-paths-to-low`.
- [ ] `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md`
      "Bounded prelude (read-only gate)": the summary also contains the
      "Expected merge risk" section; it is advisory, does not change the
      confirmation rule or the binding, does not pause the run, and does not
      waive Gate 5 (D10, D12). It links
      `../guardrails.md#mapping-product-paths-to-low`.
- [ ] One sentence each, pointing to Protocol 91 and `bounded-run-prelude.md`
      (D12): `.claude/commands/run-item.md`, `.claude/commands/run-item-work.md`,
      `.cursor/commands/run-item.md`, `.cursor/commands/run-item-work.md`,
      `.agents/skills/run-item/SKILL.md`,
      `.agents/skills/run-item/agents/openai.yaml` (`default_prompt` clause),
      `.codex/skills/workflow-item-orchestrator/SKILL.md`,
      `.codex/skills/workflow-item-orchestrator/agents/openai.yaml`
      (`default_prompt` clause), `.claude/agents/item-orchestrator.md`,
      `.cursor/agents/item-orchestrator.md`, plus the Gate 5 pointer named
      above (AC9 asks the surfaces to point to the note).
- [ ] `scripts/development-workflow/README.md` § `workflow-risk-paths.py`:
      describe `--plan-paths` and the classifier's `--paths-only` mode.
- [ ] `docs/testing/workflow/1449-expected-risk-confirmation.smoke-test.md`:
      update only if implemented wording differs from the runbook.

Not changed, with reason: `.agents/skills/run-item-work/SKILL.md` delegates
to `.agents/skills/run-item/SKILL.md` (V15); `docs/workflow/development-workflow/README.md`
line 285 and `AGENTS.md` describe the summary generically, and the section
is part of it; the frozen corpus `fixtures/1993-selected-yaml-parity.json`
is pinned to an older base (V16) and must not be regenerated; `/run-items`
and `/run-epic` surfaces stay unchanged (AC12).

### Release notes

- [ ] `changelog.d/1449.added.expected-merge-risk-confirmation.md` (D13).

### Infrastructure / Configuration

None. No configuration key, environment variable or CI workflow is added.
`.ai-dev-workflow.yaml` is not changed.

### Forbidden-file and new-file flags

- No change is needed to `REVIEW.md`, Protocols 01 or 02, `design-assets.md`,
  `sync-manifest.yaml`, `template/design-scaffold/`, `design/`,
  `checkpoint-policy.json`, or `.ai-dev-workflow.local.*`.
- No new script or test file. New files are this plan, its runbook (this plan
  PR) and the changelog fragment (implementation PR). Item runbooks and
  changelog fragments are not listed in `sync-manifest.yaml` by convention
  (V17), so no manifest change is needed.

---

## Testing Strategy

**Test types**: unit (parser, classifier mode, decision table), integration
(evidence step with a `gh` stub and real temporary git repositories), and
end-to-end prelude runs (symlinked script tree with a stub scope resolver),
plus the smoke runbook.

**Suites**:

- **T1 — `test-workflow-risk-paths.sh`**: a new `PlanPathsTests` class with
  one test per parser edge case (parser-risk addendum).
- **T2 — `test-run-epic-risk-classifier.sh`**: `--paths-only` cases: an
  uncategorized file is `medium` with `floor: false`; `auth/x.py` stays
  `high` with `floor: true` even with a project rule mapping it to `low`; a
  test or lint workflow is `medium` and not a floor; a deploy workflow is
  `high` and a floor; docs are `low`; a mixed set reports the highest risk
  and one `files` entry per path; the flag rejections from Rule 6; and a
  regression case: the default `--input --json` output for an existing
  fixture has the same keys and values as before.
- **T3 — `test-run-bounded-prelude.sh`**: extract `expected_risk_section` with
  `awk` (V9) and table-test it. Cover every matrix row, every Binding wording
  element, path sorting and the five-path cap with "and N more", the pointer,
  floor and hint conditions, and the AC13 ceiling-differs notes. Also
  extract and test the delegated-merge and ceiling computation for AC6 (flag
  without delegated review, implementation stage without merge, `assisted`
  mode with `--may-merge`) and AC13, including the `guardrails_default`
  source when the section is present but
  `stages.implementation.max_merge_risk` is not set. A doc-surface check
  asserts that Protocol 91 and `bounded-run-prelude.md` contain the link
  target `guardrails.md#mapping-product-paths-to-low`, and that
  `guardrails.md` has the heading `### Mapping product paths to low` (AC9,
  D12).
- **T4 — `test-bounded-prelude-performance.py`**: (a) `workflow_expected_risk_evidence`
  scenarios with a Python `gh` stub on `PATH` that logs every call, and real
  temporary git repositories; (b) end-to-end prelude runs over a temporary
  tree whose `scripts/development-workflow/` symlinks the real scripts and
  replaces only `run-item-scope-resolver.sh` (and `run-epic-scope-resolver.sh`
  for the `--epic`/`--items` cases) with stubs; (c) the per-call deadline
  cases (A) to (D) below. They run on the (b) tree, because the evidence
  step needs the real library (with the moved `HEAD_REF_*` constants), the
  classifier and `workflow-risk-paths.py`; the suite's existing `fixture()`
  tree has only a prelude copy and a stub `workflow-lib.sh`, so it cannot
  reach the evidence calls. In that tree `run-bounded-prelude.sh` is a
  copy, not a symlink, so case (D) can edit its own copy; the copy finds
  its symlinked siblings because the prelude resolves `SCRIPT_DIR` from
  its own path and calls every sibling through it (V25). The stub
  `run-item-scope-resolver.sh` returns an item scope with an open
  implementation pull request, and a `gh` stub on `PATH` writes its pid to
  a pid file when it starts. "The stub is gone" means: the test reads the
  pid file and polls `os.kill(pid, 0)` until it raises
  `ProcessLookupError`, for at most 5 seconds. Each test's `finally` sends
  SIGKILL to every pid it recorded, ignoring errors, so a failing run
  leaves no process behind.
  (A) slow call: `BOUNDED_PRELUDE_TIMEOUT_SECONDS=9`, so the share is 3
  seconds (D2); the stub sleeps 60 seconds on every call. Assertions: the
  prelude exits `0` in under 9 seconds; the section is Unknown with reason
  `evidence lookup timed out`; the stub is gone.
  (B) stopped call: the same budget; the stub stops itself with
  `os.kill(os.getpid(), signal.SIGSTOP)`. The same assertions as (A).
  (C) descendant holds the output: the same budget; on its first
  `pr view` call the stub starts a grandchild that inherits its stdout,
  writes its own pid to a second pid file and sleeps 60 seconds; the stub
  then prints a normal answer and exits, and answers later calls normally.
  Assertions: the prelude exits `0` in under 9 seconds, and the section
  names the open pull request as its source with a level, not
  `evidence lookup timed out`. The grandchild outliving the run is the D3
  accepted residual; the `finally` kills it.
  (D) outer timeout during the stage: `BOUNDED_PRELUDE_TIMEOUT_SECONDS=4`.
  The test edits the tree's copy of the prelude so that
  `expected_risk_share_seconds` prints `60` (it replaces that function's
  definition, located by its name, and asserts the definition occurs
  exactly once), so the share outlasts the budget; the stub sleeps 60
  seconds. Assertions: the prelude exits `124` with the exact stderr line
  `bounded-prelude: result=timeout stage=expected_risk budget_seconds=4`,
  and the stub is gone. This exercises today's supervisor teardown
  unchanged.
  For the `--epic` and `--items`
  fixtures T4 also asserts that the
  `.guardrails` key set (top level and per stage) equals today's, with no
  `explicit_stage_keys`. Added cases beyond the AC table: GraphQL refs with
  `hasNextPage: true` where the second page holds the only candidate
  (selected), and where the second page request fails
  (`evidence_unavailable`, branch); a compare response with 300 `files` for
  the single candidate (`evidence_unavailable`, branch); single-snapshot
  cases (BR10): a `gh` stub whose `pr view --json headRefOid` answers head A
  on the first call and head B on the second, around a normal `pr diff`,
  gives Unknown with reason "evidence moved during lookup", `moved: true`,
  detail `pull_request`, no classification and exactly one diff call (no retry), while the same
  stub answering A twice selects the pull request at A; and a branch case
  whose compare stub logs its URLs, asserting every compare URL ends in the
  GraphQL `target.oid` and never in the branch name, and that a candidate
  without merged pull requests gets exactly one compare call; an open plan
  pull request whose `headRefOid` answers A then B around its diff, which
  gives Unknown "evidence moved during lookup" with `moved: true` and
  detail `plan`, and makes no
  `contents` call, while A twice reads `contents` with `ref=<A>`; an open
  plan pull request whose plan path is
  `docs/specs/developments/x?ref=main/2_x_implementation-plan.md`, which
  gives Unknown `evidence_unavailable` with detail `plan` and makes no
  `contents` call; a
  local-only branch case without merged pull requests (the no-merge
  scenario, so the comparison point is the base) whose `git` wrapper log
  shows the same base SHA in `rev-list` and `diff`; and an evidence step
  that prints well-formed JSON whose `classification.files` is a string, which
  gives the fixed D10 fallback with prelude exit 0. Every scenario with a
  valid map asserts that the outcome is not `risk_map_invalid`. A plan scenario whose
  `## Layer-by-Layer Changes` section has a checklist item naming `docs/a.md` and a plain bullet
  naming `auth/x.py`, with `--max-risk medium` and delegated merge on, must
  report level `high` and `Exceeds max risk` with the floor note: a
  high-risk path in a plain bullet raises the outcome. A second plan scenario
  names `docs/a.md` and the new extension-less `auth/session`, which does not
  exist in the fixture checkout, with the same flags: it must report level
  `high`, `Exceeds max risk`, the floor note and `auth/session` as the
  contributing path. A third plan scenario has a code-span `docs/a.md`
  and, in prose without backticks,
  `scripts/development-workflow/delete-branch.sh` (absent), with the same
  flags: it must report level `high`, `Exceeds max risk` and the floor
  note (BR2, AC4). A variant names `app/auth/session` in prose instead,
  with an existing `app/` directory in the fixture checkout and the file
  absent: it must also report `high` with the floor note (rule 5b (iv)).
  A fourth plan scenario names `docs/a.md` under `## Files to change` and
  `scripts/development-workflow/delete-branch.sh` (absent) only in a code
  span under `## Context`, with the same flags: it must report level
  `high`, `Exceeds max risk` and the floor note (rule 1, BR2, BR4).
  Plan-only source cases, one per source, each with no implementation pull
  request or branch: (local) a development folder in the fixture checkout
  whose plan names `auth/x.py`; (remote) one open plan pull request whose
  `contents` stub returns `{"encoding": "base64", "content": <base64 of a
  plan naming auth/x.py>}`, with no local plan. Each must select the plan
  source, labeled as a prediction, with level `high`; the remote case's
  `gh` log shows one `contents` call with `ref=<A>`.

**Coverage intent**: T1 covers every parser rule in D11 and each negative
lookalike class that would otherwise inflate the risk. T2 covers every
built-in category class (uncategorized, workflow script, test or lint
workflow, other workflow, protected path, docs and tests) once, plus the map
and floor interaction. T3 covers each of the ten matrix rows at least once and
each conditional line on both its shown and hidden side. T4 covers each D6
step's decisive branch once on real git state, plus the cross-cutting
guarantees: read-only, no fetch, deadline, unchanged epic/items output and
policy invariance. The case lists below are indicative. An implementer may
merge or split cases when the same classes stay covered. This volume is
proportionate: the deliverable adds a ten-outcome decision, a parser and a
per-call deadline, and each test protects one of those classes (Gate B
self-check: no prose-only deliverable gains a custom parser; the parser is
part of the product behavior, not a validator for docs).

### Acceptance criteria to tests

| AC | Test | Assertion |
| --- | --- | --- |
| AC1 | T3 row 9 case; T4 e2e open-PR case (text output) | section after `Effective policy:` and before `Human checkpoints:`; `medium`; PR label; `ceiling low (invocation flag)`; `Exceeds max risk`; reason line for the file; `--max-risk medium`; map pointer |
| AC2 | T3 row 10 case | `Within max risk`; merge-gate reminder; no exceeds advice |
| AC3 | T3 row 8 cases at `low` and `medium`; T4 Backlog Fast Track scenario | reason `no implementation plan, branch or pull request yet`; hint and pointer only at `low`; `level` null |
| AC4 | T4 plan scenarios; T1 E11 to E14, E27 to E45 | plan source label; level from every path the plan names anywhere in the document, including fenced content under the plain-text rule, plain text and link targets (BR2, BR4); a protected path outside the change sections raises the level (fourth plan scenario); an open implementation PR wins over a plan; the mixed code-span plus prose-floor plan reports the floor risk, not Within max risk |
| AC5 | T4 scenarios for rows 3, 4, 6, 7 and 8; prelude exit 0 | each reason; no plan fallback for an empty PR; merged PR with its own head branch still present gives `already_merged` |
| AC6 | T3 delegated-merge computation cases plus a row 1 case at `high` | `Not compared`; no exceeds or raise-ceiling wording |
| AC7 | T3 floor-only, floor-plus-uncategorized, workflow-script-only, test-workflow-only cases | floor note and no pointer; pointer for mappable-only sets |
| AC8 | T4 e2e invariance | `policyRecommendation` minus `expectedRisk` and `confirmationSummary.expectedRiskLines` is identical across exceeds, within, unknown and not-compared fixtures; `copyPasteCommand` equals a direct recommender call with the same flags; prelude exit 0 |
| AC9 | T3 pointer string and doc-surface check; runbook Step 11 | heading `### Mapping product paths to low` exists in `guardrails.md`; Protocol 91, `bounded-run-prelude.md` and Gate 5 link `guardrails.md#mapping-product-paths-to-low` |
| AC10 | T4 read-only scenario | the fixture repository is a clone of a local bare `origin` to which a new branch was pushed after cloning, so it holds an unfetched ref; a logging `git` wrapper on `PATH` forwards to the real `git`. Assertions: the `gh` call log has only D4 verbs, GraphQL bodies contain no `mutation`, no `-X`/`--method` other than GET; the `git` log has no `fetch`, `pull` or `remote update`; `git for-each-ref` output is unchanged (the unfetched branch has no remote-tracking ref); `FETCH_HEAD` is still absent |
| AC11 | doc steps in the runbook | each D12 surface names the section and its advisory nature |
| AC12 | T4 e2e `--epic` and `--items` fixtures | no `expectedRisk`, no `expectedRiskLines`, no section in text output |
| AC13 | T3 ceiling-differs cases (`within` and `exceeds`) plus computation case | `ceiling medium (guardrails stages.implementation.max_merge_risk)`; differs-from-Max-risk note; copy-paste note naming `--max-risk low` and `--max-risk medium`; `copyPasteCommand` unchanged |
| AC14 | T4 timeout scenario | `BOUNDED_PRELUDE_TIMEOUT_SECONDS=9` (share at most 3 s); the `gh` stub logs its call for the evidence GraphQL query together with its own start time (`time.time()`), sleeps 12 s, then writes a marker file. Assertions: the call log shows the evidence query was made (so the sub-1-second skip cannot pass alone); the prelude exits 0 in under 9 seconds; the reason is `evidence lookup timed out`; and the marker file is absent when checked no earlier than the logged stub start + 12 s + a 3 s margin, and no earlier than 16 s after the prelude started |
| AC15 | T4 hub scenarios (delegated on and off) | `product repository not resolved` with no hint; `Not compared` when off; `gh` call log has no evidence lookup |
| AC16 | T3 rows 2 and 7 at `low` | no hint, no pointer |
| AC17 | T4 follow-up scenario with two merged PRs | both merged PRs were squash-merged, so the earlier merged head is not an ancestor of the latest merge point, and the compare stub reports `ahead_by > 0` for it against that point; assertions: branch source is the follow-up branch, the latest merge point is used, both merged heads are excluded |

### Planted-proof expectations

For each new check, the implementation PR description records one planted
failure on a real input and its pass after revert, per the repository's
planted-proof practice:

- T1: re-add a branch-kind rejection (`feature`, `fix`, ...) → E6 and the
  `feature/auth` side of E21 fail; re-add a slug or git-ref rejection → E6
  fails. Reject `[` and `]` again → E5 and E22 fail. Narrow the token class back to `[A-Za-z0-9._@+\[\]-]` → E24 and E25 fail. Drop plain-text extraction (rule 5b) → E27, E29 to E33 and the T4 mixed prose scenario fail (the scenario reports `low` and "Within max risk"). Accept absent extension-less slash tokens in plain text → E28 fails. Strip a leading `.` in plain text → E33 fails. Remove keep condition (iv) → E34 and the T4 `app/auth/session` prose variant fail (it reports `low` and "Within max risk"). Remove both target-side checks, containment and `relative_path` on the resolved link target → E35's first half fails (it emits `../outside.md`); the two checks are deliberately redundant on the target, so removing only one does not fail E35. Remove the `relative_path` validation of `--plan-path` → E35's second half fails (the helper no longer exits `2`). Remove the one-trailing-slash strip from any of the three sources → E9 or the matching part of E37 (code span, prose or link) fails. Remove the range and `L` line-suffix stripping → E38 fails. Keep existing directories without `/` in plain text → E31 fails (`docs` and `scripts` are emitted). Remove the `?`/`!` stripping or the line-suffix and anchor stripping → E36 fails. Drop absent root tokens
  in step 2 again → E8, E19 and E23 fail. Restore the existence check for
  extension-less slash tokens → the absent side of E7 and E18 fail, and so
  does the T4 `auth/session` scenario (it reports `low` and "Within max
  risk"). Restore section scoping → E12, E13 and the T4 fourth plan scenario fail
  (it reports `low` and "Within max risk"). Restore fence exclusion → E39,
  E41 and the fence half of E11 fail. Apply the code-span rule to fence
  content → E40 fails (`$VAR/x` and `foo/bar` are emitted). Allow text
  after a closer → E43 fails (`foo/bar` becomes a code span and the later
  bare run opens an unclosed fence, so `foo/baz` is lost). Allow a backtick
  in a backtick opener's info string → E44 fails (the line opens an
  unclosed fence and `foo/bar` is dropped). Let either marker close the
  other's fence → E45 fails. Skip the info string → E42 fails. Restore the checklist-only filter → E16 and E17 fail, and so does
  the T4 plain-bullet scenario (it reports `low` and "Within max risk").
- T2: drop `floor` from the `files` entries → the protected-path case fails.
- T3: show the map pointer regardless of floors → the AC7 floor cases fail;
  compare ceiling against `maxRiskLine` instead of `ceiling.value` → the AC13
  case fails.
- T4: exclude only the latest merged head instead of all of them → the AC17
  case fails (the earlier squash-merged head becomes a second candidate);
  remove the post-diff `headRefOid` re-read → the A-then-B case fails (it
  selects a source instead of reporting the moved change); compare against
  the branch name instead of the oid → the pinned-compare case fails; issue
  a second compare call for `files` → the one-call case fails; remove the
  plan pull request's head re-read, or read `contents` at the branch name →
  the plan A-then-B case fails; feed the map check through stdin piping
  again instead of `--stdin-file` → every scenario reports
  `risk_map_invalid` (stdin is `/dev/null`, exit `2`); read the plan from stdin again instead of
  `--plan-file` → both plan-only source cases fail with empty extraction
  (Unknown `plan_names_no_files`, because stdin is `/dev/null`); remove the plan-path character check → the
  `?ref=main` plan case fails (a `contents` call appears in the `gh` log and
  the injected `ref` decides what is read); pass `<base>` by name to `git diff` → the
  local-only base case fails;
  wait without a timeout (`proc.wait()` before the deadline) → cases (A)
  and (B) hang until the outer supervisor ends the prelude with `124`
  instead of `0` within 9 seconds; read output through `stdout=PIPE` and
  `communicate()` → case (C) fails (the grandchild holds the pipe open, so
  the call runs to the share and the section reports `evidence lookup timed
  out` instead of the pull request, or hangs to the outer `124` without a
  timeout); start the command with `start_new_session=True` → case (D)
  fails (the stub is outside the worker group, so the supervisor's kill
  misses it and it stays alive); make the helper wait for the command
  without killing it on expiry → the AC14 case fails (elapsed time and
  marker file). Removing only one of the share
  bounds is not a valid plant, because with a 9-second budget
  `floor(9 / 3) = 3` already caps the share. Add `git fetch origin` to the
  evidence step → the AC10 case fails (wrapper log, new remote-tracking ref,
  `FETCH_HEAD`); drop the paging loop → the pagination case fails; classify
  a 300-file compare list → the cap case fails; replace the D10 `if !` guard
  with plain execution → the wrongly typed `classification.files` case
  fails with a nonzero prelude exit.

**Smoke test runbook**: `docs/testing/workflow/1449-expected-risk-confirmation.smoke-test.md`.

**Regression suite**: no separate regression suite exists beyond the workflow
test suites selected by `select-test-suites.sh` (V21).

### Parser-risk addendum

Classification: parser-risk applies. D11 adds structured-text scanning of
markdown (fences, code spans, link targets and prose, over the whole
document) to `workflow-risk-paths.py`.

**Edge-case enumeration and unit test mapping** (T1, `PlanPathsTests`; one
test per row):

| # | Input (anywhere in the plan document, outside fences, unless stated) | Expected paths |
| --- | --- | --- |
| E1 | `` `scripts/a.sh` and `docs/b.md` `` on one line | both, in order |
| E2 | the same path twice | one entry |
| E3 | `` `./scripts/a.sh` `` | `scripts/a.sh` |
| E4 | `` `scripts/a.sh:12` ``, `` `docs/b.md#anchor` `` | none |
| E5 | `` `docs/specs/developments/[timestamp]_x/1.md` ``, `` `changelog.d/<item>.md` ``, `` `scripts/*.sh` `` | only the bracket path (brackets allowed; `<...>` placeholders and globs rejected) |
| E6 | `` `fix/1449-x` ``, `` `implementation-plan/1449-x` ``, `` `owner/repo` ``, `` `origin/develop` ``, `` `refs/heads/main` ``, `` `github.com/a/b` `` (all absent), `` `confirmationSummary.text` `` and `` `policyRecommendation.expectedRisk` `` | every slash token and `confirmationSummary.text`, in order (kept as uncategorized over-inclusion, rule 5 steps 2 and 3); not `policyRecommendation.expectedRisk` (its last part is longer than ten characters, step 2) |
| E7 | `` `hooks/pre-commit` `` existing in the temp root; same token absent | accepted in both cases (step 1, then step 3) |
| E8 | `` `REVIEW.md` `` existing at the temp root; `` `NOTES.md` `` absent; `` `notes` `` absent | `REVIEW.md` and `NOTES.md` (step 2 keeps an absent root name with an extension); not `notes` |
| E9 | `` `docs/workflow/` `` (one trailing slash), `` `docs//x.md` ``, `` `https://x/y.md` ``, `` `1.0.1` ``, `` `../x.md` `` | only `docs/workflow` (rule 4 strips one trailing `/`; the doubled `/` fails `relative_path`) |
| E10 | ` `` `a/b.md` `` ` (double-backtick span) and an unmatched single backtick before `` `c/d.md` `` on one line | `a/b.md` and `c/d.md` |
| E11 | a backtick fence and a tilde fence each holding the line ``cp `foo/bar` scripts/a.sh``; then a 4-backtick fence closed by 5 backticks, followed by the code span `` `foo/baz` `` outside it | `scripts/a.sh` (fence content follows the plain-text rule; the backticked `foo/bar` inside a fence is not a code span and its first segment does not exist) and `foo/baz` (the fence closed, so the span follows rule 5) |
| E12 | code-span paths before any heading, under `## Summary`, under `### Not changed` and under `#### Sub` | all four, in document order (rule 1: no section filter) |
| E13 | `` `docs/a.md` `` under `## Files to change` and `` `scripts/development-workflow/delete-branch.sh` `` (absent) under `## Context` | both, in order (the protected path outside the change section is kept; the T4 fourth plan scenario reports the floor) |
| E14 | a document with no code spans and no path-like prose, or only placeholders | empty list |
| E15 | `` `.ai-dev-workflow.yaml` `` (root dotfile with extension, existing) and `` `.gitignore` `` (absent) | only `.ai-dev-workflow.yaml` |
| E16 | a plain bullet with `` `scripts/a.sh` ``, a prose line with `` `scripts/b.sh` ``, a table row with `` `scripts/c.sh` `` and a blockquote with `` `scripts/d.sh` `` | all four, in order (rule 1a) |
| E17 | a checklist item `- [ ] edit` with `` `docs/b.md` `` on its continuation line, followed by a nested plain bullet with `` `auth/x.py` `` | `docs/b.md` and `auth/x.py` |
| E18 | `` `docs/a.md` `` (low) plus `` `auth/session` `` and `` `.github/workflows/new` ``, all absent from the temp root | all three, in order (step 3: new extension-less floor paths are kept) |
| E19 | `` `Makefile` `` existing at the temp root; `` `Dockerfile` `` and `` `Procfile` `` absent; `` `Buildfile` `` absent | `Makefile`, `Dockerfile` and `Procfile` (steps 1 and 2: well-known names are kept when absent); not `Buildfile` |
| E20 | `` `scripts/auth` `` where `scripts/auth/` is an existing temp-root directory | `scripts/auth` (an existing directory without a trailing `/` is kept, rule 5) |
| E21 | `` `feature/auth` `` and `` `text/plain` `` (both absent) | both (no semantic rejection; `feature/auth` is a floor path) |
| E22 | `` `app/api/auth/[...nextauth]/route.ts` `` (absent) | kept (brackets allowed; a floor path under `*/auth/*`) |
| E23 | `` `delete-branch.sh` `` and `` `Dockerfile` `` absent at the temp root, with `` `docs/a.md` `` | all three (step 2); `delete-branch.sh` is a floor path (`*delete-branch*`) and `Dockerfile` is uncategorized `medium` |
| E24 | `` `app/routes/auth/$provider.tsx` `` (absent) | kept (`$` is outside R; a floor path under `*/auth/*`) |
| E25 | `` `app/(marketing)/page.tsx` `` and `` `docs/café.md` `` (absent) | both (parentheses and non-ASCII letters are outside R) |
| E26 | `` `a/b.md:3` ``, `` `"a/b.md"` ``, `` `/abs/x.md` ``, `` `a\b.md` `` | none (R, `relative_path`) |
| E27 | `` `docs/a.md` `` in a code span, then prose: "also update scripts/development-workflow/delete-branch.sh as described" (absent) | `docs/a.md` and `scripts/development-workflow/delete-branch.sh` (rule 5b (ii)); the T4 mixed scenario then reports the floor risk |
| E28 | prose "use and/or, client/server and e.g. TCP/IP" | none (no extension, not existing) |
| E29 | with `--plan-path docs/specs/developments/f/2_x.md`: `[guide](../../../workflow/x.md#sec)`, `[ext](https://x/y.md)`, `[top](#anchor)`; and `[guide](../../../workflow/x.md)` without `--plan-path` | `docs/workflow/x.md` only for the first link; nothing from the others; nothing without `--plan-path` |
| E30 | prose "see path/x.md." and "(path/y.md)" and "**path/z.md**" and "path/w.md," | `path/x.md`, `path/y.md`, `path/z.md`, `path/w.md` |
| E31 | prose bare words `docs` and `scripts` (existing directories), `README.md` (existing file), `notes.md` (absent), `Dockerfile` (absent) | `README.md` and `Dockerfile` only |
| E32 | prose "scripts/auth" (existing directory in the temp root) and "app/auth" (absent; the temp root has no `app/`) | `scripts/auth` only (an absent extension-less slash token under a missing top-level entry is the documented plain-text residual) |
| E33 | prose ".github/workflows/x.yml," | `.github/workflows/x.yml` (leading `.` kept, trailing `,` stripped) |
| E34 | `` `docs/a.md` `` in a code span, then prose "add app/auth/session and hooks/pre-push" with `app/` and `hooks/` existing as temp-root directories (the two files absent) | `docs/a.md`, `app/auth/session` and `hooks/pre-push` (rule 5b (iv)) |
| E35 | with `--plan-path docs/specs/developments/f/2_x.md`: `[x](../../../../../outside.md)`; and `--plan-path ../x.md` | nothing from the escaping link; with the invalid `--plan-path` the helper exits `2` |
| E36 | prose "see a/b.md?", "a/c.md!", "a/d.md:12", "a/e.md#sec" | `a/b.md`, `a/c.md`, `a/d.md`, `a/e.md` |
| E37 | code span `` `app/auth/` `` (absent); prose "app/auth/" with `app/` existing; link `[auth](app/auth/)` | `app/auth` from each source (one trailing `/` stripped; it matches the floor pattern `*/auth`) |
| E38 | prose "a/d.md:12-20", "a/f.md:L12", "a/g.md:L12-L20", "a/h.md:L3-9" | `a/d.md`, `a/f.md`, `a/g.md`, `a/h.md` |
| E39 | a ```` ```bash ```` fence with `bash scripts/development-workflow/delete-branch.sh --dry-run` (absent) | `scripts/development-workflow/delete-branch.sh` (rule 5b (ii)) |
| E40 | a fence with `<placeholder>`, `$VAR/x` and `foo/bar` (no `foo/` or `$VAR/` at the temp root) | none (plain-text rule; the code-span rule would keep `$VAR/x` and `foo/bar`) |
| E41 | an unclosed ```` ``` ```` fence, followed to the end of the document by `scripts/b.sh` and `` `foo/bar` `` | `scripts/b.sh` only (the unclosed fence runs to the end and its content is read as plain text) |
| E42 | an opener ```` ```bash scripts/a.sh ```` with content `echo` and a closer | `scripts/a.sh` (the info string is read as plain text) |
| E43 | a 3-backtick fence whose content is a ```` ```bash ```` line and then `` `foo/bar` ``, closed by ```` ``` ```` followed by two spaces; then `` `foo/baz` `` outside | `foo/baz` only (the ```` ```bash ```` line has text after the run, so it does not close the fence; `foo/bar` is fence content under the plain-text rule; the closer with trailing spaces closes) |
| E44 | the line ```` ```scripts/a.sh``` ````, then `` `foo/bar` `` on the next line | `scripts/a.sh` and `foo/bar` (a backtick in the info string means the line is not a fence: it is an inline code span, and the next line's span follows rule 5) |
| E45 | a backtick fence containing a `~~~` line and `` `foo/bar` ``, closed by ```` ``` ````; then a tilde fence containing a ```` ``` ```` line and `` `foo/qux` ``, closed by `~~~`; then `` `foo/baz` `` outside | `foo/baz` only (a tilde line never closes a backtick fence and vice versa, so `foo/bar` and `foo/qux` stay fence content) |
| E46 | `--plan-paths` with `--plan-file` naming a missing file, then a directory | exit `2` in both cases, no output |

Rows E1 to E10, E15 and E18 to E26 place their tokens on plain lines
outside fences; the heading and line format do not matter (rules 1 and 1a).

**Suppression semantics**: not applicable. The extractor supports no inline
suppression directives.

### Concurrent-event-source addendum

Classification: applies. D3 adds a deadline on each child command inside the
existing supervised prelude, and the outer supervisor's timeout can fire
while a command runs.

- **Shared mutable state guards**: each command writes only its own output
  file under `tmp_dir`. The evidence step reads it only after the helper
  returns `0`; on `124` or any other status the file is ignored, so a torn
  write is never parsed.
- **Re-entrancy / in-flight tracking**: the stage runs once and its commands
  run one at a time, so no second lookup can start while one runs. The
  helper installs no signal handlers, so nothing re-enters.
- **Event deduplication**: not applicable. Each command has one result.
- **Listener and resource cleanup**: on the deadline the helper sends
  SIGKILL to its own unreaped child and then reaps it (D3). Temporary files
  are removed by the prelude's existing `EXIT` trap.
- **Race conditions at initialization**: not applicable. The stage starts
  after its inputs (scope file, base, root, deadline) are written, and it
  reads nothing the prelude changes later.
- **Race conditions at teardown**: the outer supervisor's timeout or an
  interrupt kills the worker's process group with today's `stop_tree()`.
  The helper and its command are in that group (no new session), so the
  same kill reaches them, and the helper's default signal actions apply.
  T4 case (D) checks this. Any descendant of a killed call that outlives it
  stays in the group too; it is the accepted residual in D3.
- **Error propagation across async boundaries**: the helper's exit status is
  the only signal. `0` means the output file is complete; `124` maps to
  `evidence_timeout`; other statuses follow D6. Command stderr is discarded
  by design (D3), so the prelude's stderr contract holds.

**New concurrent pattern**: none beyond a deadline-bounded `Popen.wait` on a
child in the caller's own process group. The supervisor's existing
process-group kill (V5, V12) is reused unchanged.

### Complex workflow decision-gate matrix

Classification: applies. The `/run-item` summary gains a ten-row advisory
decision with four outcomes, mirrored across the D12 surfaces.

| Field | Content |
| --- | --- |
| Gate inputs | scope mode; repository mode; map validity; PR evidence availability; open and merged implementation PRs; the open implementation or plan PR's head before and after the diff (BR10); candidate branches; plan and its extracted paths; classifier result; `delegatedMerge`; ceiling value and source; Max risk line; whether `--max-risk` was explicit; lookup deadline |
| Allowed outcomes | `within_max_risk`, `exceeds_max_risk`, `unknown`, `not_compared` (D8); no outcome stops the run (D10) |
| Required next actions | none required. Exceeds: the operator may accept, raise the ceiling, or drop delegated merge (spec Use Case 1). Unknown at row 8 with `low`: the operator may map paths or raise the ceiling. The run continues per the existing confirmation rule in every case |
| Mirror surfaces | Protocol 91, `bounded-run-prelude.md`, `guardrails.md`, `guardrails-enforcement.md` Gate 5, and the ten `/run-item` surfaces in Layer-by-Layer Changes; `/run-items` and `/run-epic` surfaces are not applicable (spec D5) |
| Examples | the Binding wording table; the runbook's live steps for exceeds, within, unknown, not compared and timeout |

### Matrix coherence preflight

Six-check audit of the plan's own stateful contracts (D6 order, D7 rows):

1. **Overlapping rows** — pass. D7 is first-match. D6 is first-decide, and it
   states that undecided lookups never run, so row 3 "unreadable" applies only
   to lookups a decision needs.
2. **Missing states** — pass. Every D6 step ends in a selected source or a
   named reason code. Unreadable mode, missing issue number, null base,
   multiple plan pull requests or folders, an open pull request head that
   moved during the lookup (`moved: true`), and classifier failure each map
   to `evidence_unavailable`.
3. **Precedence / order ambiguity** — pass. Hub before map before PR
   availability before PRs, branches and plan. Row 1 before all. Row 1 still
   shows the evidence note.
4. **Malformed / unknown input handling** — pass. Invalid child JSON, an
   unknown reason code or a missing classification maps to
   `evidence_unavailable`. The decision function treats any reason code
   outside D8 as `evidence_unavailable` (internal).
5. **Stale vs current evidence** — pass. Single snapshot (BR10): the PR head
   at lookup, re-read after the diff (a moved head → `evidence_unavailable`,
   `moved: true`; D6 steps 4 and 8), the remote tip pinned by oid in every compare
   call (see the D6 snapshot scan, which also covers the plan pull request
   and local-only branches), the remote tip from the hosting service, a local-only branch's
   local ref, and the plan's latest revision (open plan PR head first).
   Remote-tracking refs are never used. A stale local plan for a merged plan
   PR maps to `evidence_unavailable`, not `no_evidence`.
6. **Terminal vs waiting vs escalation** — pass. Every path ends in one of the
   four outcomes. None waits or escalates, by design (D10). The prelude always
   continues.

---

## Seed Data

None. Tests build synthetic scopes, `gh` stub responses and temporary git
repositories. No production data, tracker items or real pull requests are
needed. The runbook's live steps use real items and are read-only.

---

## Documentation Updates

The developer updates these after implementation (Layer-by-Layer Changes has
what to change):

- [ ] `docs/workflow/development-workflow/guardrails.md`
- [ ] `docs/workflow/development-workflow/guardrails-enforcement.md`
- [ ] `docs/workflow/development-workflow/bounded-run-prelude.md`
- [ ] `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md`
- [ ] `scripts/development-workflow/README.md`
- [ ] `AGENTS.md` and `docs/project/`: none. Their `/run-item` text stays
      accurate, and the feature adds no command, convention or project fact.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| Extra remote reads slow every `/run-item` prelude | Medium | Low | D2 caps the share at 30 seconds by default, and D6 stops at the first decision (one GraphQL query for a fresh Backlog item) |
| Plan extraction over-includes referenced but untouched files (for example a "Not changed" list, or context files such as protocols the plan only reads, anywhere in the document) or a token that is not a file (an existing directory named in prose such as `scripts/development-workflow`, a branch name, ref, slug, `text/plain`, or a JSON field path such as `confirmationSummary.text`), so a prediction is too high | Medium | Low | Accepted by design, in the conservative direction (D11): an extra path can only raise the level, so the error is a false "Exceeds max risk", never a false "Within max risk". The prediction covers every file the plan names (D11 rule 1), so it can be higher than the actual change; once an implementation pull request exists, its actual diff supersedes the plan (D6 order). D11 keeps only syntactic filters, the label says "prediction", and the outcome is advisory (D10) |
| Plan extraction still drops a real path written in a form the syntactic filters reject | Low | Medium | Residual by design; this mirrors D11 "What can still be dropped", the complement of rules 1 to 5b. No text is excluded by position (the whole document, including fenced content under the plain-text rule, is read). Dropped spans: any containing a character from R (whitespace, backtick, `<`, `>`, `*`, `?`, `:`, `#`, `{`, `}`, `~`, `"`); `relative_path` failures (blank, backslash, control or line-break character, empty, `.` or `..` segment, so a leading or doubled `/`; one trailing `/` is stripped first); digits-and-dots-only tokens; and absent root names without `/` that have no extension and are not a well-known root file name. Kept: brackets, `$`, parentheses and other characters outside R, absent slash paths with or without an extension, and absent root names with an extension or a well-known name (E5, E18, E19, E22 to E25). In plain text and fenced content (rule 5b), absent extension-less tokens with `/` whose first segment is not an existing top-level entry, absent root names other than the well-known ones, tokens with an unpaired emphasis marker, and link targets with a scheme, fragment-only, unresolved `./`/`../` or escaping the repository are also dropped; inline code remains the reliable way to name such paths. An actual change always wins over a plan (BR2), and the outcome is advisory (D10) |
| Linear-backed items always report Unknown | High for Linear users | Low | The resolver defers PR lookups for Linear (`prEvidenceUnavailable: true`), so D6 step 3 reports `pull request evidence unavailable`, as BR5 requires. Gate 5 is unchanged |
| A stale local checkout misses a merged plan | Low | Low | D6 step 8 maps a merged plan PR without a local plan file to `evidence_unavailable` instead of `no_evidence` |
| A descendant of a killed call (a helper `gh` spawns, the classifier's `python3` or `jq` children, `git` subprocesses) outlives the call | Low | Low | Accepted residual (D3). It stays in the worker group, so on an outer timeout the supervisor's existing teardown kills it; after a successful run it may finish after the prelude exits. It holds none of the prelude's descriptors (helper and command output go to files or `/dev/null`), so it cannot hold the caller's pipe open. Every `gh` call names the repository explicitly. T4 cases (C) and (D) cover a lingering descendant and the outer-timeout kill |
| `changed_file_risk` change alters gate results | Low | High | The `files` field is additive and `classify_state` reads only `.risk`/`.reasons`. T2 has a regression case on the default output. `run-epic-risk-classifier.sh` is on the security-advisory enforcement-surface allowlist (`security-advisory-classifier.sh` line 155, V24), so a review finding on the implementation PR that touches it is treated as security-sensitive; expect that advisory and keep the change additive |

---

## Code Samples

```bash
# Illustrative — adapt during implementation. Share computation (D2).
expected_risk_share_seconds() {
  local budget="${BOUNDED_PRELUDE_TIMEOUT_SECONDS:-90}" share remaining
  share=$(( budget / 3 ))
  [ "$share" -gt "$EXPECTED_RISK_SHARE_MAX_SECONDS" ] && share="$EXPECTED_RISK_SHARE_MAX_SECONDS"
  remaining=$(( budget - SECONDS - EXPECTED_RISK_OUTPUT_RESERVE_SECONDS ))
  [ "$remaining" -lt "$share" ] && share="$remaining"
  printf '%s\n' "$share"
}
```

```python
# Illustrative — adapt during implementation. PY_EXPECTED_RISK_CALL body (D3).
# argv: <deadline epoch seconds> <output file> <stdin file or ""> <command argv...>
import subprocess, sys, time
deadline, out, stdin_file, argv = float(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4:]
if deadline - time.time() <= 0:
    sys.exit(124)
try:
    stdin = open(stdin_file, "rb") if stdin_file else subprocess.DEVNULL
except OSError:
    sys.exit(127)
with open(out, "wb") as output:
    try:
        proc = subprocess.Popen(argv, stdin=stdin, stdout=output,
                                stderr=subprocess.DEVNULL, start_new_session=False)
    except OSError:
        sys.exit(127)
    try:
        status = proc.wait(timeout=max(0, deadline - time.time()))
    except subprocess.TimeoutExpired:
        proc.kill()   # SIGKILL by pid; our own unreaped child
        proc.wait()
        sys.exit(124)
sys.exit(1 if status < 0 or status == 124 else status)
```

```bash
# Illustrative — adapt during implementation. Remote plan to --plan-file (D6 step 8, D11).
# Each call is checked: 124 → evidence_timeout (D3); any other nonzero → failed read.
# expected_risk_stop stands for printing the D8 Unknown result with that code and detail.
expected_risk_step() {
  local status=0
  workflow_expected_risk_call "$@" || status=$?
  case "$status" in
    0) return 0 ;;
    124) expected_risk_stop evidence_timeout ;;
    *) expected_risk_stop evidence_unavailable plan ;;
  esac
  return 1
}
expected_risk_step "$deadline" "$work/plan.b64" gh api \
  "repos/$slug/contents/$plan_path?ref=$head_a" \
  --jq 'if .encoding == "base64" then .content else error("encoding") end' || return 0
expected_risk_step "$deadline" "$work/plan.md" python3 -I -c \
  'import base64, sys; sys.stdout.buffer.write(base64.b64decode(open(sys.argv[1], "rb").read()))' \
  "$work/plan.b64" || return 0
expected_risk_step "$deadline" "$work/plan-paths.json" python3 "$SCRIPT_DIR/workflow-risk-paths.py" \
  --plan-paths --repo-root "$root" --plan-file "$work/plan.md" --plan-path "$plan_path" || return 0
```

```jq
# Illustrative — adapt during implementation. Contributing paths and pointer (D7).
def rank: {"low":1,"medium":2,"high":3}[.] // 3;
($classification.files // [])
| map(select((.risk | rank) > ($ceiling.value | rank)))
| sort_by([-(.risk | rank), .path]) as $contrib
| {contributing: $contrib[0:5],
   more: ([($contrib | length) - 5, 0] | max),
   mapPointer: (($contrib | length) > 0 and all($contrib[]; .floor | not))}
```

---

## Implementation Order

Commit after each numbered step that leaves the suites green.

1. Move `HEAD_REF_TEAM_PREFIX_RE` and `HEAD_REF_IMPL_KIND_RE` to
   `workflow-lib.sh` (D9). Run `test-run-epic-scope-resolver.sh` and
   `test-bounded-prelude-performance.py`, and confirm they still pass.
2. Add `--plan-paths` to `workflow-risk-paths.py` (D11) with T1. Run
   `test-workflow-risk-paths.sh`, `test_config_error_diagnostics.py` and
   `test_runner_diagnostic_emitters.py`, and confirm the existing cases are
   unchanged.
3. Add `--paths-only` and the `files` field to the classifier (D5) with T2.
   Run `test-run-epic-risk-classifier.sh` and `test-run-epic-delegated-gate.sh`.
4. Add `workflow_expected_risk_call` (D3) and
   `workflow_expected_risk_evidence` (D4, D6) with the T4 evidence
   scenarios.
5. Add the `expected_risk` stage, the share deadline, the inputs, and
   `expected_risk_section` to the prelude (D1 to D3, D7, D8, Section wording)
   with T3 and the T4 end-to-end and per-call deadline cases (A) to (D). Run
   `test-run-bounded-prelude.sh`, which also runs the performance file.
6. Update the guidance surfaces and documentation (Layer-by-Layer Changes,
   D12). Run `test-may-merge-terminal-contract.sh`,
   `test-cursor-dispatch-profile-pointers.sh` and
   `test-check-sync-manifest-coverage.sh`, and confirm they still pass.
7. Run `python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`
   and the Markdown lints from `AGENTS.md`.
8. Walk the smoke runbook and update it only where implemented wording differs.
9. Add `changelog.d/1449.added.expected-merge-risk-confirmation.md` with this
   body:

   ```markdown
   - **Run item shows the expected merge risk before it starts** (#1449): the `/run-item` policy confirmation now has an "Expected merge risk" section. It predicts the risk of the item's implementation change from its open pull request, implementation branch, or plan, classifies those paths with the merge gate's own rules, and compares the result with the ceiling the merge gate will apply to that change. It reports "Within max risk", "Exceeds max risk" (naming the flag or guardrail that would raise the ceiling), "Unknown" with the reason, or "Not compared". The section is advisory and read-only: it never changes the policy, the copy-paste command or the confirmation, and the merge gate stays authoritative. `guardrails.md` gains a note on mapping product paths to `low` with the project path risk map. `/run-items` and `/run-epic` are unchanged.
   ```

10. Before readiness, record the residual verification evidence named below in
    the implementation PR description.

**Residual verification strategy**: this is not a sweep. The one
pattern-completeness claim is the D12 surface list. Before readiness, re-run
`grep -rl "confirmationSummary" .claude .cursor .agents .codex docs/workflow`
and confirm that every listed file either names the new section or is on the
"Not changed, with reason" list. Record the output and the per-file outcome
in the implementation PR description.
