# Run item: expected merge risk in the policy confirmation — Implementation Plan

**Spec**: [1_1449-expected-risk-confirmation_specs.md](./1_1449-expected-risk-confirmation_specs.md) (issue #1449, merged in PR #2302)
**Smoke test runbook**: [1449-expected-risk-confirmation.smoke-test.md](../../../testing/workflow/1449-expected-risk-confirmation.smoke-test.md)

---

## Summary

**Approach**: The `/run-item` bounded prelude gains one read-only stage,
`expected_risk`, that runs after the policy recommender and before the
confirmation summary is assembled. A bounded child process gathers the item's
implementation evidence (open pull request, implementation branch, or plan)
and classifies the evidence paths with the merge gate's own classifier, called
in a new path-only mode (D3, D4, D5). The prelude then decides the outcome with
one jq function that implements the spec's decision matrix (D7) and adds an
"Expected merge risk" section to `confirmationSummary`, plus a machine-readable
`expectedRisk` object (D8). Nothing else in the policy output changes (D10).
Documentation gains the "map product paths to `low`" note, and every
`/run-item` surface describes the section as advisory (D12).

**Estimated complexity**: L

**Rationale**: new evidence-gathering logic with ten matrix outcomes, a new
path-only classifier mode, a plan path extractor (parser-risk), a bounded
child process inside an already supervised prelude (concurrency), four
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
  line 65, V5) gain `expected_risk`. The stage's share is
  `min(EXPECTED_RISK_SHARE_MAX_SECONDS, floor(budget / 3), budget - elapsed - EXPECTED_RISK_OUTPUT_RESERVE_SECONDS)`
  seconds, with `EXPECTED_RISK_SHARE_MAX_SECONDS=30`,
  `EXPECTED_RISK_OUTPUT_RESERVE_SECONDS=5`, `budget` from
  `BOUNDED_PRELUDE_TIMEOUT_SECONDS` (default 90, V6) and `elapsed` from the
  worker's `$SECONDS`. A share below 1 second skips the lookup and records
  "evidence lookup timed out" (row 2). With the default budget the share is
  30 seconds, which leaves the rest of the budget for the existing stages.
- **D3 — Bounded child, never fetching.** The prelude runs the evidence step
  as one child process under an inline Python runner (same pattern as the
  prelude supervisor, V5, and `resolve-reviewer-availability.sh`, V12). The
  runner is a quoted heredoc in `run-bounded-prelude.sh` with the marker
  `PY_EXPECTED_RISK_RUNNER`. It starts the child as a small launcher,
  `Popen([sys.executable, "-I", "-c", EXPECTED_RISK_LAUNCHER, <registry
  path>, <evidence argv>...], start_new_session=False)`, with no
  `preexec_fn` and the default `close_fds`. The launcher registers itself,
  makes itself the leader of its own process group (`os.setsid()`) and
  then `exec`s the evidence command (see the registration protocol below).
  `Popen` therefore returns as soon as the launcher interpreter has been
  `exec`ed, and the runner's share deadline, which starts before `Popen`,
  covers process creation, registration and execution. On expiry the
  runner sends TERM, then KILL, both to the pid (`os.kill(pid, ...)`) and
  to the group (`os.killpg(pid, ...)`), ignoring `ProcessLookupError` and
  `PermissionError`: before `setsid` the launcher is an ordinary member of
  the worker group (its group id is not its pid), and after `setsid` the
  group id equals the pid. It then applies the group id reuse ordering
  below and exits `124`, which the prelude maps to Unknown
  `evidence_timeout` within the share, so the prelude still completes
  successfully (AC14). It also installs TERM and INT handlers that, like
  share expiry, signal both the pid and the group before exiting, as a
  first line of cleanup only.
  **The outer supervisor owns the child group.** The runner's handlers are
  not the guarantee, because the supervisor kills the worker group, runner
  included, and a delayed runner or a child that ignores TERM would then be
  left running. The supervisor therefore also kills every child group,
  through a registry file and a lock protocol that does not depend on
  timing:
  - The supervisor creates an empty registry file in its own
    `TemporaryDirectory`, next to the stage file, and passes its path to the
    worker as `_BOUNDED_PRELUDE_CHILD_GROUPS_FILE` (alongside
    `_BOUNDED_PRELUDE_STAGE_FILE`). The registry holds one line per child
    (`<pid>\n`) and, once teardown starts, the sentinel line `closing\n`.
  - **Child registration** (in the launcher, a separate interpreter after
    `exec`, so no Python handler of the runner exists in it). The launcher
    is the fixed Python source string `EXPECTED_RISK_LAUNCHER` in the runner
    block, run with `python3 -I -c`. Its steps, in order:
    1. reset SIGTERM and SIGINT to `SIG_DFL` and unblock them with
       `signal.pthread_sigmask(SIG_UNBLOCK, ...)`, because a blocked mask
       survives `exec` (V28);
    2. `registry_lock`: open the registry (`O_RDWR | O_APPEND | O_CLOEXEC`)
       and take `fcntl.flock(fd, LOCK_EX | LOCK_NB)`, retried every 10 ms
       for at most `LOCK_WAIT_SECONDS` (0.5 s); on expiry,
       `os._exit(EXPECTED_RISK_REGISTRY_CLOSED_EXIT)` (fixed code `97`);
       the launcher never blocks on the lock;
    3. `registry_is_closing`: if the registry has a `closing` line,
       `os._exit(97)`;
    4. `registry_append_pid`: write `<own pid>\n` in one `os.write`; the
       pid becomes the group id at the next step;
    5. `become_group_leader`: `os.setsid()`;
    6. `registry_unlock`: release the lock and close the descriptor;
    7. `os.execvp` the evidence command, which keeps the same pid and
       group; an `OSError` from `execvp` is caught and ends the launcher
       with `os._exit(1)`, which the runner maps to `evidence_unavailable`
       (internal).
    Every open of the registry, by the launcher, the runner or the
    supervisor, uses `O_CLOEXEC`. The runner block defines its own helpers
    at module level and runs its main logic only under
    `if __name__ == "__main__":`; tests import the extracted block and
    replace `EXPECTED_RISK_LAUNCHER` with a test-only launcher variant that
    adds pause points between these steps, so no production test hook
    exists. **Invariant:** at every instant the launcher is either still
    in the worker group, or its pid is already in the registry, because the
    write (step 4) precedes `setsid` (step 5). The critical section does no
    I/O other than one local append, and `flock` is released by the kernel
    if the launcher dies holding it. A launcher stopped or delayed inside
    registration no longer holds up the runner: `Popen` has already
    returned, the share deadline still runs, and the runner's KILL to the
    pid ends it and releases the lock.
  - **Supervisor teardown.** The supervisor block is restructured so its
    body is `main(argv)` with module-level helpers, run under
    `if __name__ == "__main__": main(sys.argv)`; the prelude's
    `python3 - <script> ...` invocation runs it as `__main__`, so its
    behavior is unchanged, and a test can import it and wrap the helpers.
    `stop_tree()` first calls `registry_close_and_read(path)`, a bounded
    teardown made of named steps: `registry_try_lock(path, seconds)` (open
    with `O_RDWR | O_APPEND | O_CLOEXEC`, then `flock(LOCK_EX | LOCK_NB)`
    retried every 10 ms for at most `seconds`; it never blocks),
    `registry_mark_closing(fd)` (append `closing\n`),
    `registry_read_entries(fd)`, `registry_read_unlocked(path)` and
    `registry_unlock(fd)`, with `LOCK_WAIT_SECONDS = 0.5`:
    1. `registry_try_lock(path, LOCK_WAIT_SECONDS)`.
    2. **Acquired** (the normal case). The supervisor keeps the lock from
       acquisition until every signal is sent: append `closing`, read the
       entries, send TERM to every entry and then to the worker group,
       pause as today, send KILL to every entry and then to the worker
       group, and only then unlock. No child can register or call
       `setsid` after the sentinel: a launcher that reaches registration
       later sees `closing` (or cannot get the lock) and exits without
       `exec`. **Reservation:** every signalled id stays reserved until its
       KILL. A leader can be reaped only by its parent, the runner, which
       reaps only inside its own locked section (see "Group id reuse"),
       or by the system after the runner dies. The runner cannot take the
       lock while the supervisor holds it, and it dies only from the
       supervisor's KILL to the worker group, which comes after the KILL
       to every entry (or from its own exit, which follows its locked
       remove-and-reap).
    3. **Not acquired** (the holder is stopped, for example by SIGSTOP, or
       descheduled: a launcher inside registration, or the runner inside
       its remove-and-reap section). The fallback always uses this order:
       (0) send SIGSTOP to the worker group, which freezes the runner and
       any launcher still in the worker group; (i) read the registry
       without the lock (entries E0, complete lines only) and send KILL to
       every entry in E0; (ii) send KILL to the worker group; (iii) read
       again without the lock (E1) and send KILL to every entry in E1 but
       not in E0.
       **Reservation:** after (0) the runner can neither reap (it is
       stopped) nor die before (ii) (SIGSTOP does not end it, so its
       children are not handed to the system), so every leader named in
       E0 is unreaped when (i) signals it. The runner rewrites the file
       before it reaps, inside its locked section, so a leader it had
       already reaped before (0) is no longer in the file; and it removes
       an entry only after that child's group has exited and been killed,
       so an entry missing from a read of a half-rewritten file belongs to
       a group that is already dead.
       **No escape:** a launcher writes its pid before `setsid`. At the
       instant of (0) it is either still in the worker group, so it is
       frozen (it can neither write nor call `setsid`) and dies at (ii),
       or it has already called `setsid` after a completed write, so E0
       contains it and (i) kills it. This also covers the (e3) escape
       variant. (ii) kills the runner, so no new launcher can start after
       it. E1 but not E0 is therefore expected to be empty; (iii) is a
       defensive re-check, not a correctness step. SIGKILL also ends
       stopped processes.
       The kernel releases the `flock` when the holder dies, so
       `stop_tree()` then retries `registry_try_lock` for up to another
       `LOCK_WAIT_SECONDS`; this retry only serves to write `closing`. If
       it succeeds, it appends `closing`, re-reads the entries, sends KILL
       to any entry not yet signalled and unlocks. If the lock is still
       unavailable after that bound, the final fallback repeats steps (0)
       to (iii), skips `closing`, and continues.
    4. Reap the worker as described below and exit.
    Teardown time is bounded: at most about `0.5 + 0.1 + 0.5` seconds of
    lock waits and pause, plus the reap of a worker that has received
    KILL. Correctness depends neither on the pause length nor on the lock
    holder making progress. Parsing accepts
    only complete `\n`-terminated lines that are a decimal integer greater
    than 1 and not the supervisor's own process group; the `closing` line
    and malformed or partial lines are skipped. The registry read and
    every signal to a recorded group are wrapped in `try` and ignore
    `OSError` (including `ProcessLookupError` and `PermissionError`), so
    `stop_tree()` never raises and the timeout path still exits `124`. It
    never logs a group id or path, and the stderr contract is unchanged.
    The `interrupted` TERM/INT handler calls the same `stop_tree()`.
    **Re-entrancy.** A TERM or INT arriving while `stop_tree()` holds the
    lock would re-enter `stop_tree()` through `interrupted`, and a second
    `flock(LOCK_EX)` on a separate open in the same process blocks forever
    (V27). So `stop_tree()` first blocks SIGTERM and SIGINT with
    `signal.pthread_sigmask(SIG_BLOCK, ...)`, then sets a `stopping` flag,
    runs the whole locked section (or the fallback) through the last
    KILL and the unlock, stores the entries, and restores the previous
    mask in a `finally`. A nested call (a signal delivered after the mask
    is restored) sees `stopping` set, skips the lock and reuses the stored
    entries; their KILLs have already been sent, so it only repeats
    signals to the worker group. A signal that arrives before
    the mask is set simply makes that handler the first `stop_tree()` call.
    **Worker reaping without Popen's lock.** CPython's `Popen.wait()` and
    `Popen.poll()` take a non-reentrant internal lock (`_waitpid_lock`), so
    a nested `stop_tree()` that called them while the outer call was inside
    one would block forever. The supervisor therefore never calls
    `Popen.poll()`, `Popen.wait()` or `Popen.communicate()`:
    - the main path waits for the worker by polling
      `os.waitid(os.P_PID, pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)`
      every 50 ms until the budget expires, and on exit reaps it with
      `os.waitpid(pid, 0)`. With `code = os.waitstatus_to_exitcode(status)`,
      the supervisor exits `code if code >= 0 else 128 - code`, the same
      mapping as today's `result if result >= 0 else 128 - result`, so a
      worker killed by signal N (`code == -N`) still exits `128 + N`;
    - inside `stop_tree()`, the existing reap between TERM and KILL (for
      macOS's zombie-only group) uses `os.waitpid(pid, os.WNOHANG)`, and the
      final reap is the named step `reap_worker(pid)`, which calls
      `os.waitpid(pid, 0)`; both tolerate `ChildProcessError` and set a
      `worker_reaped` flag, so a second reap is a no-op;
    - a nested call (`stopping` already set) sends its signals and exits
      without any wait; the system reaps the worker after the supervisor
      exits.
    **Guarantee.** Teardown completes in bounded time even if the lock
    holder is stopped (SIGSTOP) or descheduled indefinitely, and it never
    loses a child: the holder is always in the worker group or in the
    registry, and both are sent KILL. A TERM or INT delivered at any point
    in `stop_tree()` ends the supervisor after at most the nested call's
    signals and the existing pause: no call path blocks on a lock the same process holds
    (neither the registry `flock`, which is only ever tried without
    blocking and never with TERM/INT unblocked, nor Popen's wait lock,
    which is never taken), and the nested call performs no blocking wait.
    **Unchanged contract.** `main()` sets `sys.excepthook` first, before
    parsing the budget, exactly as the current block does at its top, so an
    unexpected supervisor error still prints only
    `bounded-prelude: result=error stage=supervisor`. The timeout line stays
    `bounded-prelude: result=timeout stage=<stage> budget_seconds=<n>`, the
    JSON timeout object and exit `124` stay, invalid budgets still exit
    `64`, and a worker killed by signal N still maps to exit `128 + N`. T4
    pins each of these (see "Supervisor contract" in the Testing Strategy).
  - **Runner failures.** A `Popen` exception (the launcher interpreter
    could not be started) or a child exit status of
    `EXPECTED_RISK_REGISTRY_CLOSED_EXIT` (`97`: lock not acquired within
    its bound, or `closing` present) makes the runner exit nonzero, which
    maps to `evidence_unavailable` (internal). The runner still blocks
    SIGTERM and SIGINT around the `Popen` call, restoring its mask in a
    `try`/`finally`, for one reason only: the pid-known handoff, so a
    runner TERM/INT handler never runs while the child's pid is unknown (a
    signal sent in that interval stays pending and runs the handler, with
    the pid, right after). It is not needed for the child's sake, because
    no Python handler of the runner runs in the launcher; the launcher
    unblocks the inherited mask itself (step 1). **Share bound:** the
    share deadline covers creation, registration and execution, so a
    launcher that is stopped or delayed at any of its steps (1 to 7) yields
    Unknown within the share and the prelude still completes successfully.
    **Residual window:** `Popen` itself blocks for microseconds of C code
    between `fork` and the `exec` of the launcher interpreter, before the
    runner can apply any deadline. Only an outside actor stopping a pid it
    cannot know yet could hold the child there, and even then the outer
    prelude budget still bounds the run through the supervisor's bounded
    teardown.
  - **Group id reuse.** The runner never reaps the child's leader before
    its entry is removed. On every runner exit path (normal exit, share
    timeout, and the runner's TERM/INT handlers) it uses one ordering:
    1. detect that the leader has exited without reaping it, with
       `os.waitid(os.P_PID, pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)`
       polled every 50 ms (on the timeout and signal paths, after sending
       TERM, pausing and sending KILL to the pid and the group);
    2. send KILL to the group to sweep any leftover descendant, ignoring
       `ProcessLookupError` and `PermissionError` (macOS returns
       `PermissionError` for a group whose only member is an unreaped
       zombie, V25);
    3. `registry_remove_and_reap(path, pid)`: with SIGTERM and SIGINT
       blocked (as in `stop_tree()`), take `LOCK_EX` on an `O_RDWR |
       O_APPEND | O_CLOEXEC` descriptor, waiting without a bound; read
       every line; rewrite the file in place on that locked descriptor
       (`os.ftruncate(fd, 0)` and one `os.write` of the remaining lines,
       keeping every other line, including `closing`), never through a
       temporary file and rename; then reap the leader with
       `os.waitpid(pid, 0)` while still holding the lock; then unlock and
       restore the mask (in a `try`/`finally`). The reap is idempotent: it
       tolerates `ChildProcessError` and sets a `reaped` flag that later
       paths check first, and a `deregistered` flag lets a runner handler
       that runs afterwards skip the steps already done.
       **Lock invariant:** while any process holds the registry lock, the
       runner cannot reap a registered leader. The wait is unbounded on
       purpose: at this point the runner's only child has already exited,
       so the only process that can hold the lock is the supervisor, whose
       normal-path hold ends after its signals and whose teardown kills
       the runner anyway. A bound here would let the runner give up, exit
       and hand its unreaped child to the system, which could then reap it
       while the supervisor is still signalling.
    The runner never calls `Popen.poll()`, `Popen.wait()` or
    `Popen.communicate()` before step 3's reap, because each of those can
    reap the leader. Until step 3 reaps it, the unreaped leader keeps its
    pid, and with it the
    group id, from being reused, so every id in the registry belongs to a
    group this run created, and the supervisor's reads and signals happen
    either under the lock or with the runner frozen (step 3 of the
    supervisor teardown), so no id it signals can have been reaped in
    between. If the runner is killed before step 3, the entry stays; the
    runner is killed only by the supervisor's `stop_tree()`, after the KILL
    to every entry it read, and the registry is deleted with the run's
    temporary directory right after.
  `os.killpg` reaches only
  processes still in that group. The evidence step therefore calls `gh` and
  `git` directly and never through `gh_api_bounded`, `timeout` or `setsid`,
  because those can move a descendant into another process group or session
  and out of reach of the kill. The AC14 marker check (T4) enforces this: a
  stub that outlives the kill writes a marker file that the test asserts
  never appears. The child's stdout goes to a file under the
  prelude's existing `tmp_dir`. Its stderr goes to `/dev/null`, because the
  prelude's success path prints only stage metadata on stderr (V5). Every
  failure maps to an Unknown outcome. None fails the prelude (BR5, BR8).
- **D4 — Evidence step: `workflow_expected_risk_evidence`.** A new function in
  `workflow-lib.sh` (the prelude already sources it, and the existing
  single-item evidence helpers live there, V7). Arguments: the scope file, the
  effective base branch, and the repository root. It applies the steps in D6
  in order, makes only the lookups the next step needs, and prints one JSON
  object `{evidence, classification}` (shape in D8). It uses only read-only
  calls: `gh pr view`, `gh pr diff --name-only`, `gh api graphql` with a
  `query` (never a `mutation`) passed inline as `-f query=...`, so the query
  text (which contains `refPrefix` for the branch lookup) appears in the
  command's arguments, never through `--input` or a file, which the runbook's
  Step 7 shim relies on; `gh api` GET on
  `repos/{owner}/{repo}/compare/<base>...<oid>` (always pinned to a commit
  oid, D6 step 6) and `repos/{owner}/{repo}/contents/...?ref=<sha>`, and local `git for-each-ref`,
  `git rev-parse`, `git cat-file -e`, `git rev-list --count` and
  `git diff --name-only`. `gh pr view` covers both reads of an open pull
  request's `headRefOid` in D6 steps 4 and 8 (before and after the diff),
  and `git for-each-ref` and `git rev-parse` cover the pinned local tips and
  base; no other verb is added for the snapshot checks. The child-group
  registry (D3) is a local temporary file inside the prelude supervisor's
  own temporary directory, not repository or tracker state. It never runs `git fetch`, `git pull` or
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
  1. **Hub mode.** `workflow_repository_mode` returns `workflow_hub` →
     Unknown `product_repo_unresolved` (C1). If the mode cannot be read →
     Unknown `evidence_unavailable` (internal).
  2. **Map validity.** Run `workflow-risk-paths.py --repo-root <root>` with
     `{"changed_files": []}`. Any nonzero exit, whatever the cause (invalid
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
     the same commit (a plan file missing at A is a failed read). If no plan pull
     request is open, it comes from the local checkout: the development folder
     whose issue number matches (`extract_github_issue_number`, the same
     lookup the prelude's framework-mode gate uses, V7), file
     `2_*_implementation-plan.md`. The step extracts the plan's paths with
     `workflow-risk-paths.py --plan-paths --repo-root <root> --plan-path
     <repo-relative plan path>` (D11), a local read that makes no `gh` or
     network call. More than one open plan pull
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
  - Child output: `{"evidence": {"status": "selected"|"unknown"|"already_merged", "reasonCode": <code or null>, "reasonDetail": "pull_request"|"branch"|"plan"|"internal"|null, "moved": true|false, "source": {"kind": "pull_request"|"branch"|"plan"|"none", "number", "sha", "name", "path", "location"}, "paths": [...]}, "classification": {risk, files} | null}`.
  - Decision input: `{evidence, classification, delegatedMerge, ceiling: {value, source}, maxRiskLine, maxRiskFlagGiven}`.
  - Prelude output (additive): `policyRecommendation.expectedRisk` =
    `{advisory: true, outcome, outcomeLabel, level, reasonCode, reason, evidenceReasonCode, evidenceReasonDetail, evidenceMoved, evidenceReason, source: {kind, text, number, sha, name, path}, ceiling: {value, source, text}, maxRiskLine, delegatedMerge, contributingPaths: [{path, risk, reason, floor}], contributingPathsMore, mapPointer, floorNote, lowCeilingHint}`
    and `policyRecommendation.confirmationSummary.expectedRiskLines` (array of
    strings). `evidenceReasonDetail` copies the child's `reasonDetail`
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
  the child's JSON (object with `evidence` and `classification`, the D8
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
  this with well-formed child JSON whose `classification.files` has the
  wrong type.
- **D11 — Plan path extraction: `workflow-risk-paths.py --plan-paths`.** A new
  mode of the existing helper reads a plan document on stdin and prints
  `{"paths": [...]}`. `--repo-root` stays required, because rule 5 checks
  file existence under it. The only other argument is the optional
  `--plan-path <repo-relative path of the plan>`, used to resolve relative
  Markdown link targets (rule 5b); `--plan-path` is accepted only with
  `--plan-paths`, and its value must pass `relative_path`; otherwise the
  helper exits with its usage code `2`, which the evidence step maps to
  `evidence_unavailable` (plan). The helper
  already owns repository-relative
  path validation (`relative_path`), so every emitted path is one the
  classifier accepts. Rules, applied in this order (parser-risk; edge cases
  in the Testing Strategy):
  1. **Sections.** Only lines under an ATX heading of level 2 or 3 whose text,
     case-insensitive and after stripping closing `#`s, matches
     `layer[- ]by[- ]layer|layer changes|files to (create|modify|change|touch|add|update)|affected files`.
     The section ends at the next ATX heading of the same or a higher level.
     Deeper headings stay inside. Setext headings are not recognized.
  1a. **Every line in those sections counts.** Checklist items, plain
     bullets, prose, table rows and blockquotes are all read; only fenced
     blocks are skipped (rule 2). Both inline code spans (rules 3 to 5) and
     plain text (rule 5b) are read, so a file the plan names in any of these
     formats is extracted unless it falls in the exhaustive drop list below
     (BR2 "the files the plan names").
  2. **Fenced code blocks are skipped**, including their content and any
     heading-like lines inside them. A fence opens with three or more
     backticks or tildes, indented at most three spaces, and closes with a
     run of the same character at least as long. An unclosed fence runs to
     the end of the document.
  3. **Candidates are inline code spans**. A span opened by N backticks closes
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
     tokens mentioned in a change section are kept and classified as
     uncategorized paths (`medium`). So is a JSON field path whose last part
     looks like an extension (`confirmationSummary.text`); one whose last part
     is longer than ten characters (`policyRecommendation.expectedRisk`) is
     still dropped by step 2. That over-inclusion is accepted: it is
     advisory (D10) and in the safe direction (see "Conservative direction"
     below). A token that names an existing directory (with or without
     one trailing `/`) is also kept, because dropping it could drop a floor match such as
     `scripts/auth` (`*/auth`).
     **What can still be dropped.** This list is the complement of rules 1
     to 5b, so it is exhaustive by construction. Text is never extracted
     when it is outside a matching section (rule 1) or inside a fenced
     block (rule 2). A code span that wraps across lines is not recognized
     by rule 3; its unmatched backtick is literal, so its words are read as
     plain text under rule 5b. An inline code
     span in a matching section, after rule 4's normalization, is dropped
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
     Every other span is kept. For plain text (rule 5b), a token is dropped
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
  5b. **Plain-text candidates.** Text in a matching section that is outside
     fences and outside inline code spans (spans are replaced by a space
     before tokenizing) is also read, with stricter rules than code spans,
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
  Plans without a matching heading, or whose matching sections name no path,
  yield no paths (outcome `plan_names_no_files`), which fails toward Unknown
  rather than a guessed level (spec D3).
  **Conservative direction.** The extractor deliberately prefers including a
  path a plan only mentions (for example in a "Not changed, with reason"
  list) over dropping a path the plan will change. The expected risk is the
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
| V14 | Plan heading coverage | `ls docs/specs/developments/*/2_*_implementation-plan.md \| wc -l`; count of those with `^## Layer-by-Layer Changes`; headings of the rest | 177 plans; 168 have the exact heading; of the other 9, 5 use `Files to Modify`, `Files to create`/`Files to modify`, `Design Contracts and Layer Changes` or `Design Decisions and Layer Changes` (all matched by D11 rule 1), 4 have none (yield `plan_names_no_files`) |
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
| V25 | `os.waitid` and zombie group signalling on macOS | a scratch `python3 -I` script on this machine (Darwin, Python 3.14.8): `Popen(['sleep','0.3'], start_new_session=True)`, then `os.waitid(P_PID, pid, WEXITED \| WNOHANG \| WNOWAIT)` before and after exit, `os.killpg(pid, SIGKILL)` on the unreaped group, `wait()`, then `os.killpg(pid, 0)` | `os.waitid`, `WNOWAIT` and `P_PID` exist; `waitid` returns `None` while running and a result after exit without reaping; `killpg` on the zombie-only group raises `PermissionError`; after reaping, `killpg(pid, 0)` raises `ProcessLookupError` |
| V26 | `flock`, `setsid` in `preexec_fn` and the sentinel exit on macOS (recorded for an earlier revision that registered in `preexec_fn`; the `flock` and sentinel behavior still applies to the launcher, V28) | a scratch `python3 -I` script on this machine (Darwin, Python 3.14.8): a `preexec_fn` that opens a registry, takes `fcntl.flock(LOCK_EX)`, checks for `closing`, writes its pid, calls `os.setsid()` and unlocks; then the same after appending `closing` under the lock, with `Popen(['touch', 'marker'])` | first run: `os.getpgid(child) == child pid` and the registry holds that pid; sentinel run: the child exits `97` (the fixed code) and `marker` is never created, so `os._exit` in `preexec_fn` stops the child before `exec` and `Popen` returns normally |
| V27 | Signal reset in `preexec_fn` and `flock` self-deadlock on macOS (the signal-reset part was recorded for the earlier `preexec_fn` design; the launcher's reset is V28; the self-deadlock part still applies) | a scratch `python3 -I` script on this machine (Darwin, Python 3.14.8): the parent installs a SIGTERM handler and blocks SIGTERM/SIGINT around `Popen(['sleep','5'], preexec_fn=...)`, whose `preexec_fn` sets both to `SIG_DFL`, unblocks them and calls `setsid`; the parent restores its mask and sends TERM to the group; then two separate `os.open` descriptors on one file in one process, `LOCK_EX` on the first and `LOCK_EX \| LOCK_NB` on the second | the child is killed by SIGTERM (so the reset and unblock reach the exec'd command); the second lock raises `BlockingIOError`, so a blocking second lock in the same process would deadlock, as the 7a review found |
| V28 | Post-`exec` launcher on macOS | a scratch `python3 -I` script on this machine (Darwin, Python 3.14.8): the parent blocks SIGTERM/SIGINT, then runs `Popen([sys.executable, '-I', '-c', LAUNCHER, reg, 'sleep', '5'])`, where `LAUNCHER` resets TERM/INT to `SIG_DFL`, unblocks them, takes `flock(LOCK_EX \| LOCK_NB)` with a 0.5 s retry bound, checks for `closing`, writes its pid, calls `os.setsid()`, unlocks and calls `os.execvp`; the parent restores its mask and sends TERM to the group | `Popen` returned in about 1 ms; `os.getpgid(pid) == pid`; the registry holds exactly that pid; `ps` shows the process as `sleep` (the `exec` happened with the same pid); TERM to the group killed it, so the inherited blocked mask was unblocked after `exec` |
| V29 | Performance suite fixture copies the prelude | `grep -n "shutil.copy(SCRIPTS / 'run-bounded-prelude.sh'" scripts/development-workflow/tests/test-bounded-prelude-performance.py` | line 111, in `fixture()`, which copies `run-bounded-prelude.sh` into the test's temporary tree and writes a fixture `workflow-lib.sh` next to it, so a test can edit the copy's text without touching the real script |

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
| `workflow-risk-paths.py` (adds `--plan-paths`) | classifier 727 | stdin evidence plus `--repo-root` → `evaluate` | unchanged; `--plan-paths` absent selects the existing path |
| `workflow-risk-paths.py` | `test_config_error_diagnostics.py` 191, `test_runner_diagnostic_emitters.py` 2011-2026 | `--repo-root` plus `{}` or `[]` on stdin | unchanged exit codes and diagnostics (`{}` → 0, `[]` → 2) |
| prelude JSON (adds `expectedRisk`, `expectedRiskLines`) | `/run-item` surfaces (V15) reading `confirmationSummary` | agent prints the summary | the section appears; no existing field changes (D10) |
| prelude text output | human operator | `jq -r` renderer 810-823 | one section between `Effective policy:` and `Human checkpoints:` for item scope only (D1) |
| `read_guardrails_json` (emits internal `explicit_stage_keys`) | prelude guardrails stage; prelude `.guardrails` output for every scope mode; tests in `test-run-bounded-prelude.sh` reading `.guardrails.section`, `.mode`, `.stages.*` | Python block → JSON → flag copied to a shell variable → `del(.explicit_stage_keys)` → `json_get`, the D7 inputs and the output snapshot | `.guardrails` keys and values identical to today in item, epic and items runs; only the copied flag reaches the ceiling input. T4 asserts the epic and items `.guardrails` key sets equal today's |
| supervisor `stop_tree()` (adds registry groups) and worker env (adds `_BOUNDED_PRELUDE_CHILD_GROUPS_FILE`) | supervisor timeout path; `interrupted` TERM/INT handler; worker (reads only the stage, trace and new registry variables); `test-bounded-prelude-performance.py` timeout cases | `python3 - <script> ...` runs the block as `__main__` → `main(argv)`; timeout or signal → `stop_tree()` → signals blocked, `stopping` set → bounded `LOCK_NB` lock → append `closing`, read, TERM to the entries and the worker group, pause, KILL to the entries and the worker group, unlock (or, if the lock stays held: SIGSTOP to the worker group, unlocked read, KILL to every entry, KILL to the worker group, defensive re-read) → mask restored; an empty registry signals only the worker group | unchanged for epic, items and every run without an evidence child: the registry is empty, so only the worker group is signalled, as today; the one new step is an uncontended non-blocking lock on an empty local file before the signals; no new stderr text |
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
  Discharged by the D3 runner with the D2 share. Checked by T4 AC14.
- Lookups stay read-only. Scope: every command D4 issues. Discharged by D4's
  command list. Checked by T4 AC10 (gh call log, git wrapper log, unfetched
  ref and `FETCH_HEAD`).
- Branch evidence is complete before use. Scope: the GraphQL refs pages and
  the compare `files` list in D6 step 6. Discharged in D6 step 6 (page to the
  end; a list at or above 300 files maps to `evidence_unavailable`). Checked
  by the T4 pagination and cap cases.
- The prelude never fails on its own expected-risk steps. Scope: child JSON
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
      `expected_risk` to the supervisor's stage allowlist (D2); create the
      child-group registry, export `_BOUNDED_PRELUDE_CHILD_GROUPS_FILE` and
      extend `stop_tree()` with `registry_close_and_read()` and the signals to
      every recorded group, with the signal mask and `stopping` guard,
      replace `Popen.wait`/`poll` with `os.waitid`/`os.waitpid` and the named
      `reap_worker` step, and
      restructure the supervisor block as `main(argv)` with module-level
      helpers (D3); add the `PY_EXPECTED_RISK_RUNNER` runner
      block with the `EXPECTED_RISK_LAUNCHER` source string and its steps,
      the pid-and-group share kill, `registry_remove_and_reap()`
      and the reap ordering (D3); add the
      `expected_risk` stage for item scope (D1); compute the share and run the
      bounded child (D2, D3); compute `delegatedMerge`, `ceiling`,
      `maxRiskLine` and `maxRiskFlagGiven` (Delegated merge and ceiling
      inputs), including the internal `explicit_stage_keys` field in
      `read_guardrails_json`, removed from `guardrails_json` right after it is
      read; add `expected_risk_section` (D7); attach
      `expectedRisk` and `expectedRiskLines` behind the D10 guards with the
      fixed fallback (D8, D10); render the section (Section wording). Update
      `usage()` to mention the advisory section and its deadline share.
- [ ] `scripts/development-workflow/workflow-lib.sh`: add
      `workflow_expected_risk_evidence` (D4, D6) and receive the two moved
      constants (D9).
- [ ] `scripts/development-workflow/run-epic-risk-classifier.sh`: add
      `--paths-only` and the additive `files` output of `changed_file_risk`
      (D5); document the mode in `usage()`.
- [ ] `scripts/development-workflow/run-epic-scope-resolver.sh`: remove the
      two moved constant definitions and keep the comment that points to
      their new home (D9).
- [ ] `scripts/development-workflow/workflow-risk-paths.py`: add `--plan-paths`
      and its optional `--plan-path` (D11) and update the module docstring ("reads project-owned rules,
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
  for the `--epic`/`--items` cases) with stubs; (c) timeout and stage-list
  checks, including the outer-timeout race: extract the supervisor's
  Python block from `run-bounded-prelude.sh` with `awk`, between the line
  ending in `<<'PY_BUDGET'` and the line that is exactly `PY_BUDGET`, and
  the runner block the same way between `<<'PY_EXPECTED_RISK_RUNNER'` and
  `PY_EXPECTED_RISK_RUNNER` (following the function-extraction precedent,
  V9). Run the supervisor as `python3 - <fake-worker>`, which is how the
  prelude itself invokes it (its `sys.argv[1]` is the worker script), with
  `BOUNDED_PRELUDE_TIMEOUT_SECONDS=2`. The fake worker runs the extracted
  runner, whose child is a TERM-resistant descendant
  (`trap '' TERM; sleep 5; touch <marker>`), and then itself ignores TERM
  and sleeps past the budget, so the outer supervisor fires first.
  Assertions: the supervisor exits `124`; the marker is absent when checked
  about 8 seconds after the start (the primary assertion); polling
  `os.killpg(pgid, 0)` for up to about 2 seconds after exit ends in
  `ProcessLookupError` or `PermissionError` (macOS reaps orphaned zombies
  asynchronously, V25); stderr contains no group id or path.
  **Interruption inside registration.** Tests import the extracted runner
  and supervisor blocks as modules. On the runner module they replace the
  `EXPECTED_RISK_LAUNCHER` constant with a test-only launcher variant (the
  same steps plus pause points between them); on the supervisor module
  they wrap named steps. No production hook exists. Coordination uses
  go-files, not timing, and no threads. In cases (a) and (e) the fake
  worker passes the runner a share far above the supervisor's budget (for
  example 30 seconds against 2), so the supervisor's teardown, not the
  runner's share timeout, is what is tested; "the launcher" below is the
  test variant:
  (a) the supervisor runs with a 2-second budget over a fake worker that
  runs the runner. The launcher takes the lock, writes a
  `child-holds-lock` file and waits for a `go` file that the test never
  creates, in two variants: at the point between `registry_lock` and
  `registry_append_pid`, and between `registry_append_pid` and
  `become_group_leader`. With the 0.5-second lock bound the supervisor no
  longer waits for the holder; it kills it. Assertions: the supervisor
  exits `124` within about 3 seconds of its deadline without `go` being
  created; in the after-write variant, `registry_read_unlocked` returned
  the child's pid; the registry ends with `closing` (the lock was acquired
  on the retry after the holder died); the child's group is gone (polled,
  accepting `ProcessLookupError` or `PermissionError`); and the marker
  never appears;
  (b) the launcher waits for a `go` file before `registry_lock`. A
  separate test process calls the extracted `registry_close_and_read()` on
  the test-owned registry (so the directory still exists) and then creates
  `go`. Assertions: the child exits `97`
  (`EXPECTED_RISK_REGISTRY_CLOSED_EXIT`) without `exec`, the marker never
  appears, and the runner maps that exit to `evidence_unavailable`
  (internal);
  (c) re-entrancy: the supervisor's `registry_mark_closing` wrapper writes
  an `in-lock` file and waits for a `go` file. The test waits for
  `in-lock`, sends TERM to the supervisor, then creates `go`. Assertion:
  the supervisor exits within 5 seconds of `go` (the TERM stays pending
  while the lock is held, then the nested call runs without taking the
  lock, so it does not block on its own registry lock);
  (d) final-reap re-entrancy: the test wraps `os.waitpid` in the imported
  supervisor module so that a blocking call (`options == 0`) on the
  worker's pid writes an `in-reap` file and waits for a `go` file before
  delegating. The fake worker ignores TERM (`trap '' TERM`), so it
  survives the TERM and the pause, the non-blocking reap between TERM and
  KILL finds it still running, and it dies only on KILL; the blocking
  `os.waitpid` in `reap_worker` is therefore always reached. The test
  waits for `in-reap` (the outer `stop_tree()` is inside `reap_worker`),
  sends TERM to the supervisor, and asserts that `in-reap` appeared (so the
  case cannot pass without reaching the blocking reap) and that the
  supervisor exits within 5 seconds of the TERM, before `go` is created
  (the nested call performs no wait).
  (e) stopped or descheduled lock holder, in three variants:
  (e1) the launcher takes the lock and stops itself with
  `os.kill(os.getpid(), signal.SIGSTOP)` before `registry_append_pid`
  (it is still in the worker group);
  (e2) the launcher stops itself the same way after
  `become_group_leader`, still holding the lock (it has left the worker
  group and is in the registry);
  (e3) escape attempt: the launcher first writes its own pid to a
  `child-pid` file, takes the lock and waits, before
  `registry_append_pid`, for a `read-done` file; the supervisor's
  `registry_read_unlocked` wrapper calls the real read, writes
  `read-done` and waits for a `go` file; once the child sees `read-done`
  it appends its pid, calls `setsid`, writes `escaped`, and then keeps
  holding the lock by waiting on a file that is never created. The test
  reads `child-pid`, then polls `os.kill(pid, 0)` until it raises
  `ProcessLookupError` (the child is gone) or `escaped` exists, and only
  then creates `go`. With the correct order the worker-group SIGSTOP comes
  before the read, so the launcher is frozen before it can see
  `read-done`, dies at the worker-group KILL, and `escaped` is never
  created. Extra assertion for (e3): `escaped` never
  exists. The (e3) test's own teardown (a `finally`) sends KILL to the
  pid from `child-pid` and to its group, ignoring errors, so a failing run
  (for example under the planted proof) leaves no process behind.
  The supervisor's timeout fires in each variant. Assertions: the
  supervisor exits `124` within about 3 seconds of its deadline; the
  child's group is gone (polled, accepting `ProcessLookupError` or
  `PermissionError`); the registry ends with `closing` (the lock was
  released by the holder's death and taken on the retry); and the marker
  never appears.
  (f) lock-bound expiry paths: (i) a separate test process holds the
  registry lock for longer than 0.5 seconds while the runner starts its
  child: the child exits `97` without `exec`, the marker never appears,
  and the runner reports `evidence_unavailable` (internal); (ii) a
  separate test process takes the lock while the runner deregisters,
  coordinated by go-files: the test wraps the runner module's
  `registry_remove_and_reap` so that it writes `remove-start` and waits
  for `go` before calling the real step, and wraps `os.waitpid` to write
  `reaped`; the test process waits for `remove-start`, takes the lock,
  creates `go`, and holds the lock for 2 seconds. While the lock is held,
  the runner is still alive, the child's entry is still in the registry
  and `reaped` does not exist; after the test releases the lock, the
  runner removes the entry, reaps, and exits with its normal result.
  (g) launcher stopped inside registration, against the runner's own
  share, end to end through the prelude with the AC14 setup:
  `BOUNDED_PRELUDE_TIMEOUT_SECONDS=9`, which caps the share at 3 seconds
  (D2). The launcher is substituted in the fixture copy of
  `run-bounded-prelude.sh`, the way the suite's `fixture()` already copies
  that script into a temporary tree (V29): the test edits the copy's text,
  replacing only the `EXPECTED_RISK_LAUNCHER` assignment inside the
  `PY_EXPECTED_RISK_RUNNER` heredoc with a variant that takes the lock
  and stops itself with SIGSTOP, in two variants: before writing its pid
  (still in the worker group, group id not equal to its pid) and after
  `setsid`. The test variant first writes its pid to a `launcher-pid`
  file. The replaced text is located by sentinel comment lines that the
  production runner block carries around the literal,
  `# BEGIN EXPECTED_RISK_LAUNCHER` and `# END EXPECTED_RISK_LAUNCHER`,
  and the test asserts both sentinels occur exactly once. Fixture stubs:
  the suite's existing `fixture()` tree with its stub
  `run-item-scope-resolver.sh` (an item scope with an open implementation
  pull request) and a logging `gh` stub on `PATH` whose `pr view` and
  `pr diff` answer normally, so the evidence step reaches the launcher.
  Assertions: the prelude exits `0` in under 9 seconds and prints the
  section with Unknown and the timeout reason; the marker never appears;
  in the after-`setsid` variant the launcher's group is gone (polled,
  accepting `ProcessLookupError` or `PermissionError`); in the
  before-pid variant, whose group id is not its pid, the test polls
  `os.kill(<launcher-pid>, 0)` until it raises `ProcessLookupError` or
  `PermissionError` instead.
  (h) normal-path reservation race: the evidence child exits on TERM.
  The supervisor module's pause step (between the TERM and the KILL
  signals) is wrapped to write `in-pause` and wait for `go`, and its KILL
  step to write `entries-killed` after the KILL to the entries; the
  runner module's `registry_remove_and_reap` is wrapped to write
  `remove-start` before taking the lock, and `os.waitpid` to write
  `reaped`. The supervisor's timeout fires; it takes the lock, sends TERM
  to the entry and the worker group, and pauses. The runner's TERM path
  reaches `remove-start` and waits on the lock. The test waits for
  `in-pause` and `remove-start`, asserts `reaped` does not exist and the
  child's pid still exists (`os.kill(pid, 0)` succeeds on the unreaped
  zombie), then creates `go`. Assertions: `reaped`, if it ever appears,
  appears after `entries-killed`; the supervisor exits `124`; and the
  marker never appears.
  (i) fallback reservation race: the runner itself is the stuck holder.
  The runner module's registry rewrite (inside its locked section) is
  wrapped to wait for a `read-done` file, then do the real rewrite, and
  `os.waitpid` is wrapped to write `reaped`. The runner holds the lock
  while it waits, so the supervisor's `registry_try_lock` expires and
  the fallback runs. The supervisor module's `registry_read_unlocked` is
  wrapped to record the entries it read, write `read-done`, and then wait
  up to 1 second for `reaped` before continuing. Assertions: the read
  contains the child's pid; `reaped` never appears (the runner was frozen
  by the SIGSTOP before the read, so it cannot see `read-done`); the
  child's pid still exists when (i) signals it; the supervisor exits
  `124`; and the marker never appears.
  **Supervisor contract.** The performance suite asserts, on the
  restructured `main(argv)`: the exact timeout stderr line
  `bounded-prelude: result=timeout stage=<stage> budget_seconds=<n>` with
  exit `124`; the exact line `bounded-prelude: result=error stage=supervisor`
  when a supervisor helper raises (the test's wrapper raises from the first
  helper `main()` calls after the hook, so the hook must already be set);
  exit `64` for an invalid budget; and that a fake worker that kills itself
  with SIGTERM gives exit `143` (`128 + 15`) when it is reaped through
  `os.waitid` and `os.waitpid`.
  **Real-runner registration.** The AC14 end-to-end case's slow `gh` stub
  records whether its own process group id (`os.getpgid(0)`) appears as a
  line in the file named by `_BOUNDED_PRELUDE_CHILD_GROUPS_FILE`, and the
  test asserts it did.
  **Registry parsing.** The registry holds a partial last line naming the
  pid of a sacrificial live process group that the test started, plus a
  non-integer line, `0`, `1`, `closing`, a `<pid>closing` line (a
  `closing` appended after a partial pid line; it is one non-integer line
  and is skipped) and the supervisor's own group id.
  Assertions: `stop_tree()` signals none of them, the sacrificial group is
  still alive after the run (it must survive), and the run still exits
  `124`.
  **Runner order.** The runner runs with a logging wrapper around its
  `os.waitid`, `os.killpg`, `fcntl.flock` and `os.waitpid` calls and its
  registry rewrite, on the normal, share-timeout and TERM paths, and the
  test asserts the D3 order on each (`waitid` with `WNOWAIT`, `killpg`,
  lock, rewrite, `waitpid`, unlock), and that `Popen.poll`, `Popen.wait` and `Popen.communicate`
  are never called before `waitpid` (each is patched to record a call).
  For the `--epic` and `--items`
  fixtures it also asserts that the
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
  `contents` call, while A twice reads `contents` with `ref=<A>`; a
  local-only branch case without merged pull requests (the no-merge
  scenario, so the comparison point is the base) whose `git` wrapper log
  shows the same base SHA in `rev-list` and `diff`; and a child that
  prints well-formed JSON whose `classification.files` is a string, which
  gives the fixed D10 fallback with prelude exit 0. A plan scenario whose
  change section has a checklist item naming `docs/a.md` and a plain bullet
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
bounded child process, and each test protects one of those classes (Gate B
self-check: no prose-only deliverable gains a custom parser; the parser is
part of the product behavior, not a validator for docs).

### Acceptance criteria to tests

| AC | Test | Assertion |
| --- | --- | --- |
| AC1 | T3 row 9 case; T4 e2e open-PR case (text output) | section after `Effective policy:` and before `Human checkpoints:`; `medium`; PR label; `ceiling low (invocation flag)`; `Exceeds max risk`; reason line for the file; `--max-risk medium`; map pointer |
| AC2 | T3 row 10 case | `Within max risk`; merge-gate reminder; no exceeds advice |
| AC3 | T3 row 8 cases at `low` and `medium`; T4 Backlog Fast Track scenario | reason `no implementation plan, branch or pull request yet`; hint and pointer only at `low`; `level` null |
| AC4 | T4 plan scenarios; T1 E27 to E38 | plan source label; level from plan paths, including paths named in plain text and link targets (BR2); an open implementation PR wins over a plan; the mixed code-span plus prose-floor plan reports the floor risk, not Within max risk |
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
  risk"). Restore the checklist-only filter → E16 and E17 fail, and so does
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
  the plan A-then-B case fails; pass `<base>` by name to `git diff` → the
  local-only base case fails;
  remove the registry read from `stop_tree()` → the outer-timeout race case
  fails (the TERM-resistant descendant survives and the marker appears);
  remove the launcher's registration steps → the AC14 registration
  check fails (the stub's group id is not in the registry); send the
  share-expiry TERM/KILL only to the group (`os.killpg`), not to the pid →
  the before-`setsid` variant of case (g) fails (the stopped launcher is
  not a group leader, so `killpg(pid)` misses it, the runner waits for it,
  and the prelude ends by its outer timeout with `124` instead of `0`);
  start the share deadline only after `Popen` returns and a registration
  handshake (waiting for the pid in the registry) completes → case (g)
  misses its bound (the stopped launcher never completes the handshake,
  so the prelude ends with `124`); reap the leader
  before deregistering → the runner-order case fails; remove the
  `registry_is_closing` check → interruption case (b) fails (the child
  execs and the marker appears); remove the signal mask and `stopping`
  guard from `stop_tree()` → interruption case (c) hangs until the test's
  own timeout and fails; make `registry_try_lock` blocking again →
  case (e) hangs until the test's timeout and fails; unlock before
  signalling in the normal path → case (h) fails (the runner takes the
  lock during the pause, and `reaped` appears before `entries-killed`);
  reap before taking the lock in `registry_remove_and_reap` → case (h)
  fails (`reaped` appears during the pause, before `entries-killed`);
  remove the fallback's SIGSTOP → case (i) fails (`reaped` appears
  between the read and the KILL); make the launcher's
  `registry_lock` blocking again → case (f)(i) times out and fails; put
  a bound back on the runner's remove-and-reap lock → case (f)(ii) fails
  (the runner exits while the lock is held, handing its unreaped child to
  the system); reap before taking the lock → case (f)(ii) fails (`reaped`
  appears while the test holds the lock); skip the KILL after
  `registry_read_unlocked` → case (e2) fails (the stopped child has left
  the worker group, so nothing kills it, it keeps the lock, `closing` is
  never written and its group remains); remove the worker-group SIGSTOP
  from the fallback → case (e3) fails: the read misses the child,
  which then registers, calls `setsid` and writes `escaped`, so the
  `escaped` assertion fails; because the escaped child keeps the lock,
  the retry cannot take it, so `closing` is never written and the
  `closing` assertion fails too (the final fallback's unlocked read then
  finds and kills the child, so the group-gone assertion alone would not
  catch this plant); replace `reap_worker` with `process.wait()` and
  let the nested call wait too → interruption case (d) hangs on Popen's
  wait lock until the test's timeout and fails; move `sys.excepthook`
  below the budget parsing → the supervisor-contract error-line case
  fails; skip the lock retry after the fallback KILL → interruption case
  (a) fails on its `closing` assertion; move `registry_append_pid` after
  `become_group_leader` → the before-write variant of case (a) fails
  (the paused child has already called `setsid` but has not written its
  pid, so neither KILL reaches it and the group-gone assertion fails); parse a partial
  line as an entry → the registry-parsing case fails (the sacrificial
  group is killed); make the runner wait for the child without killing it on expiry → the AC14
  case fails (elapsed time and marker file). Removing only one of the share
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
markdown (headings, fences, code spans) to `workflow-risk-paths.py`.

**Edge-case enumeration and unit test mapping** (T1, `PlanPathsTests`; one
test per row):

| # | Input (inside a `## Layer-by-Layer Changes` section unless stated) | Expected paths |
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
| E11 | paths inside a fenced block (backticks and tildes) and a `## Layer-by-Layer` line inside the fence | none from the fence; a 4-backtick fence closed by 5 backticks also counts as closed |
| E12 | `### Files to modify ###` section, `## Affected Files` section, `## Design Decisions and Layer Changes` section | each section's paths |
| E13 | path under `## Summary`; path under `#### Sub` nested in a Layer-by-Layer section; path after the next `##` heading | only the nested one |
| E14 | a matching section with no code spans, or only placeholders | empty list |
| E15 | `` `.ai-dev-workflow.yaml` `` (root dotfile with extension, existing) and `` `.gitignore` `` (absent) | only `.ai-dev-workflow.yaml` |
| E16 | in a matching section: a plain bullet with `` `scripts/a.sh` ``, a prose line with `` `scripts/b.sh` ``, a table row with `` `scripts/c.sh` `` and a blockquote with `` `scripts/d.sh` `` | all four, in order (rule 1a) |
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

Rows E1 to E15 and E18 to E26 place their tokens on plain lines inside the section; the line
format does not matter (rule 1a).

**Suppression semantics**: not applicable. The extractor supports no inline
suppression directives.

### Concurrent-event-source addendum

Classification: applies. D3 adds a deadline timer and a child process inside
the existing supervised prelude, and teardown can race with the child's
completion and with the outer supervisor's timeout.

- **Shared mutable state guards**: the child writes only its own output file
  under `tmp_dir`. The prelude reads it only after the runner returns. On exit
  `124` the file is ignored, even if partly written, so a torn write is never
  parsed.
- **Re-entrancy / in-flight tracking**: the stage runs once, sequentially,
  so no second lookup can start while the first runs. Signal handlers can
  re-enter teardown: the supervisor's `stop_tree()` and the runner's
  `registry_remove_and_reap()` block SIGTERM and SIGINT while they hold the registry
  lock, and the `stopping` and `deregistered` flags make a nested call skip
  the lock and reuse what was already read or done (D3). T4 interruption
  case (c) checks the supervisor side.
- **Event deduplication**: not applicable. There is one child and one result.
- **Listener and resource cleanup**: on its deadline the runner sends TERM,
  then KILL, to the child's process group (`os.killpg`), then waits for it.
  On TERM or INT to the runner it does the same before exiting. On every exit
  path it follows D3's order: detect the leader's exit without reaping
  (`waitid` with `WNOWAIT`), KILL the group, then take the registry lock,
  remove the entry, reap and unlock, so the reap happens under the lock. The outer
  supervisor's `stop_tree()` kills every recorded child group as well as the
  worker group, so cleanup does not depend on the runner surviving. Temporary files are removed by the
  prelude's existing `EXIT` trap.
- **Race conditions at initialization**: not applicable. The child starts
  after its inputs (scope file, base, root) are written, and it reads nothing
  the prelude changes later.
- **Race conditions at teardown**: the outer supervisor's timeout or an
  interrupt runs `stop_tree()`. It tries the registry lock without
  blocking for up to 0.5 seconds. If it gets the lock, it appends the
  `closing` sentinel, reads every entry, signals every entry and then the
  worker group (runner included), TERM, pause, KILL, and unlocks only
  after the KILLs, so the runner, which reaps only under the lock, cannot
  reap a signalled leader in between. If it does not, the holder is
  stuck: it sends SIGSTOP to the worker group (freezing the runner and
  any launcher still in that group), reads the registry without the
  lock, sends KILL to every entry, sends KILL to the worker group,
  re-reads defensively, retries the lock for up to another 0.5 seconds
  to add `closing`, and continues either way (D3). In both paths every
  signalled id is reserved until its KILL. The child
  registers under the same lock and writes its pid before `setsid`, so at
  every instant it is either in the worker group or recorded (D3
  invariant), which is why both paths reach it. A child that reaches
  registration after the sentinel exits before `exec`. Teardown is
  bounded even if the holder is stopped or descheduled, a runner that is
  slow, blocked or killed first cannot leave the child behind, and a
  child that ignores TERM still gets KILL from the supervisor. The
  runner's own TERM forwarding remains as a first line only. Descendants stay in the child's
  process group because the evidence step never uses `gh_api_bounded`,
  `timeout` or `setsid` (D3). T4 checks that a child stalled past its share
  leaves no descendant behind (the AC14 marker file).
- **Error propagation across async boundaries**: the child's exit status is
  the only signal. `0` with valid JSON is used. `124` maps to
  `evidence_timeout`. Any other status, or invalid JSON, maps to
  `evidence_unavailable` (internal). Child stderr is discarded by design (D3),
  so the prelude's stderr contract holds.

**New concurrent pattern**: this nests a bounded child inside the prelude's
supervisor for the first time. It reuses the existing process-group kill pattern
(V12), which signals a process group, and adds the TERM/INT forwarding and
the supervisor-owned child-group registry described above.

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
| Plan extraction over-includes referenced but untouched files (for example a "Not changed" list) or a token that is not a file (an existing directory named in prose such as `scripts/development-workflow`, a branch name, ref, slug, `text/plain`, or a JSON field path such as `confirmationSummary.text`), so a prediction is too high | Medium | Low | Accepted by design, in the conservative direction (D11): an extra path can only raise the level, so the error is a false "Exceeds max risk", never a false "Within max risk". D11 keeps only syntactic filters, the label says "prediction", an actual change always wins (BR2), and the outcome is advisory (D10) |
| Plan extraction still drops a real path written in a form the syntactic filters reject | Low | Medium | Residual by design; this mirrors D11 "What can still be dropped", the complement of rules 1 to 5b. Not extracted: text outside a matching section or inside a fence. Dropped spans: any containing a character from R (whitespace, backtick, `<`, `>`, `*`, `?`, `:`, `#`, `{`, `}`, `~`, `"`); `relative_path` failures (blank, backslash, control or line-break character, empty, `.` or `..` segment, so a leading or doubled `/`; one trailing `/` is stripped first); digits-and-dots-only tokens; and absent root names without `/` that have no extension and are not a well-known root file name. Kept: brackets, `$`, parentheses and other characters outside R, absent slash paths with or without an extension, and absent root names with an extension or a well-known name (E5, E18, E19, E22 to E25). In plain text (rule 5b), absent extension-less tokens with `/` whose first segment is not an existing top-level entry, absent root names other than the well-known ones, tokens with an unpaired emphasis marker, and link targets with a scheme, fragment-only, unresolved `./`/`../` or escaping the repository are also dropped; inline code remains the reliable way to name such paths. An actual change always wins over a plan (BR2), and the outcome is advisory (D10) |
| Linear-backed items always report Unknown | High for Linear users | Low | The resolver defers PR lookups for Linear (`prEvidenceUnavailable: true`), so D6 step 3 reports `pull request evidence unavailable`, as BR5 requires. Gate 5 is unchanged |
| A stale local checkout misses a merged plan | Low | Low | D6 step 8 maps a merged plan PR without a local plan file to `evidence_unavailable` instead of `no_evidence` |
| Teardown race leaves a child process | Low | Low | D3 and the concurrency addendum: registration and teardown share one `flock`; the child writes its pid before `setsid`, and `stop_tree()` appends `closing`, reads entries and sends every signal while holding the lock, while the runner reaps only under the same lock, so no signalled id can be reaped and reused before its KILL; no timing assumption remains. A lock holder that never releases (stopped or descheduled) is handled by the bounded `LOCK_NB` teardown, which first freezes the worker group with SIGSTOP (so the runner can neither reap nor die) and then kills the holder through its registry entry or the worker group. T4 checks a TERM-resistant descendant under the outer timeout, interruptions inside the registration critical section, a stopped lock holder (case (e)), and both reservation races (cases (h) and (i)) |
| `changed_file_risk` change alters gate results | Low | High | The `files` field is additive and `classify_state` reads only `.risk`/`.reasons`. T2 has a regression case on the default output. `run-epic-risk-classifier.sh` is on the security-advisory enforcement-surface allowlist (`security-advisory-classifier.sh` line 155, V24), so a review finding on the implementation PR that touches it is treated as security-sensitive; expect that advisory and keep the change additive |

---

## Code Samples

```bash
# Illustrative — adapt during implementation. Share computation (D2).
budget="${BOUNDED_PRELUDE_TIMEOUT_SECONDS:-90}"
share=$(( budget / 3 ))
[ "$share" -gt "$EXPECTED_RISK_SHARE_MAX_SECONDS" ] && share="$EXPECTED_RISK_SHARE_MAX_SECONDS"
remaining=$(( budget - SECONDS - EXPECTED_RISK_OUTPUT_RESERVE_SECONDS ))
[ "$remaining" -lt "$share" ] && share="$remaining"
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
4. Add `workflow_expected_risk_evidence` (D4, D6) with the T4 evidence
   scenarios.
5. Add the `expected_risk` stage, the bounded runner, the inputs, and
   `expected_risk_section` to the prelude (D1 to D3, D7, D8, Section wording)
   with T3 and the T4 end-to-end and timeout scenarios. Run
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
