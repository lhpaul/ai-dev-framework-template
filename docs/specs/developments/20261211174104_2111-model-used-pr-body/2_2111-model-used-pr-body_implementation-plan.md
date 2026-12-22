# Record the model used in workflow PR bodies — Implementation Plan

**Spec**: [1_2111-model-used-pr-body_specs.md](1_2111-model-used-pr-body_specs.md)
**Smoke test runbook**: [2111-model-used-pr-body.smoke-test.md](../../../testing/workflow/2111-model-used-pr-body.smoke-test.md)

---

## Summary

**Approach**: Add one shared definition document for the `## Model Used`
section (D1) and one standard-library Python helper that renders, adds to and
reads the section (D2). Protocol 03 gains one shared "Model Used section"
requirement that every implementation path references (D3). Protocol 91 gains
one subsection on contributor entries after a push to an open implementation
PR, and Protocol 93 points to it (D4). Protocol 06 reads the section back (D5).
The mirror surfaces carry short pointers (D6). Nothing evaluates or enforces
the section (D7).

**Estimated complexity**: M

**Rationale**: one new helper with a parser and its test suite, one new
document, and pointer edits on the existing surfaces enumerated in D3–D6.
There is no schema, CI or reviewer-gate change.

**Dependencies**: None. The spec merged in #2317. Follow-up #2316 depends on
this item, not the other way round.

**Delivery split** (operator decision, 2026-12-11): Protocols 01 and 02,
`REVIEW.md`, and the product-manager and tech-lead surfaces are off-limits
while epic #1470 edits them. This plan touches none of them. #2316 adopts the
shared definition for spec and plan PRs later.

---

## Verification Log

All rows were run at `d463d64e` (develop after the spec merge) unless the row
says otherwise.

| Check | Command / query | Result |
| --- | --- | --- |
| V1 Repo revision | `git rev-parse --short HEAD` | `d463d64e` |
| V2 Surfaces that name Protocol 03 (Rule 4, D6 enumeration) | `grep -rl "03-implement-development-protocol" .claude/agents/ .cursor/agents/ .codex/skills/ .agents/skills/ .cursor/commands/ .claude/commands/` | `.claude/agents/developer.md`, `.cursor/agents/developer.md`, `.codex/skills/workflow-implementer/SKILL.md`, `.cursor/commands/implement-development.md` |
| V3 Implementer skill mirror (Rule 4) | `ls -la .agents/skills/ \| grep workflow-implementer` | `.agents/skills/workflow-implementer` is a symlink to `../../.codex/skills/workflow-implementer`, so editing the `.codex` file updates both paths. `grep -r` does not follow it, which is why V2 lists only `.codex`. |
| V4 Surfaces that name the code review protocol (Rule 4, D6 enumeration) | `grep -rl "03-review-implementation-protocol" .claude/agents/ .cursor/agents/ .codex/skills/ .agents/skills/ .cursor/commands/` | `.claude/agents/code-reviewer.md`, `.cursor/agents/code-reviewer.md`, `.codex/skills/workflow-code-reviewer/SKILL.md`, `.cursor/commands/review-code.md` |
| V5 Skill symlinks (Rule 4) | `ls -la .agents/skills/ \| grep -E 'workflow-code-reviewer\|workflow-reviewer-loop\|run-reviewer-loop'` | `workflow-code-reviewer` and `workflow-reviewer-loop` are symlinks to their `.codex` directories, so D6 edits only the `.codex` files. `run-reviewer-loop` is a real directory whose `SKILL.md` has no fixer or push text (`grep -n -i 'fixer\|push'` finds nothing), so it only delegates and is excluded. |
| V6 Claude/Cursor agent mirrors (Rule 4) | `diff <(sed 1,12d .claude/agents/developer.md) <(sed 1,12d .cursor/agents/developer.md)`, same for `code-reviewer.md` | bodies identical apart from front matter. D6 edits must keep them identical. |
| V7 No surface restates `gh pr create` for implementation PRs (Rule 4) | `grep -rln 'gh pr create' .claude/agents .cursor/agents .cursor/commands .claude/commands .agents/skills .codex/skills` | only release and sync-template surfaces (`.claude/commands/prepare-release.md`, `.claude/commands/sync-template.md`, `.cursor/commands/sync-template.md`, `.codex/skills/workflow-sync-template/SKILL.md`), all out of scope |
| V8 No existing Model Used helper or section contract (Rule 4) | `ls scripts/development-workflow \| grep -i model`; `grep -rIil 'model used' --exclude-dir=.git .` | no helper. The only mentions are the #2111 spec and the unrelated #706 Claude Code Action docs ("the log must include … the model used"). |
| V9 Protocol 03 PR-description anchors | `grep -n '^## \|^### Step 8: Open PR\|^- \*\*Description\*\*' docs/workflow/development-workflow/protocols/03-implement-development-protocol.md` | `## PR Ownership Guard` (line 137); Path 1 Step 8 description list (line 1037); Path 2 step 12 description list (line 1423); Path 3 Step 8 "same structure as Path 1" (line 1726); Path 4 Step 8 "adapting Path 1" (line 2081); hotfix backport `gh pr create --body` (line 2175) |
| V10 Test selection convention | `sed -n 1,30p scripts/development-workflow/select-test-suites.sh` | a suite `tests/test-<name>.sh` covers `<name>.*` by naming convention. `# covers:` headers add more subjects. No workflow edit is needed. |
| V11 New files need no `sync-manifest.yaml` entry | `grep -n -A2 'path: docs/workflow/$\|path: scripts/development-workflow/$' sync-manifest.yaml` | both trees are `always_sync` with `glob: "**/*"`, so `sync-manifest.yaml` (off-limits) stays untouched |
| V12 Same-surface open PRs | `gh pr list --state open --json number,headRefName,files` filtered on the D3–D6 paths | #2311 (#2213) edits `91-orchestrate-work-protocol.md` (smoke and design review sections) and `integrations/dsh.md`. No open PR edits the D4 locations or any other D3–D6 file. |
| V13 Surfaces that restate Protocol 93's fixer push (Rule 4, D6 enumeration) | `grep -rl "93-automated-reviewer-loop-protocol\|fixer push" .claude .cursor .agents .codex` | `.claude/agents/automated-reviewer-loop.md`, `.cursor/agents/automated-reviewer-loop.md`, `.claude/commands/run-reviewer-loop.md`, `.cursor/commands/run-reviewer-loop.md`, `.codex/skills/workflow-reviewer-loop/SKILL.md` (and its `.agents` symlink, V5) |
| V14 Push sites (Rule 6 discharge points) | `grep -n -i 'push fixes\|push the fix\|push once\|commits and pushes\|address feedback, push\|wait for a push\|applies a fix and pushes\|pushes a fix commit' docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md`, plus the Step 5 heading and the fixer-dispatch block (`grep -n 'When dispatching a fixer agent'`) | Protocol 91 sites that get a pointer: Step 7a multi-reviewer rules (line 2473, "commits and pushes"); Step 7 `needs_fixes` row (2989); Step 7 inline fix rule item 3 (3077) and the fixer-dispatch block (3116); Step 8 `red` row (3368, "wait for a push"); Step 8a exit-4 failure handling (4155, "push fixes, and re-enter Step 8a"), which also covers the Step 8a Check-4 table row (3387) and its `echo` (3982) because all three describe the same fix pass; Step 9 item 4 (4333); Step 5 Resume Rules. Matches covered by an existing pointer and not given their own: line 3041 ("Push the fix commit") is the post-push thread sequence that follows the inline-fix and fixer-dispatch sites; line 619 (`needs-fixes` row in the Step 2 state table) routes to the Step 5 resume path; lines 2606 and 2608 (trivial-fix skip rule, Contexts A and B) describe the same pushes as the Step 7a (2473) and Step 7 `needs_fixes` (2989) pointers; line 3127 is item 4 inside the fixer-dispatch block (3116), which gets the block's own instruction line. Protocol 93 push sites: `### Inline fix rule` and `### Fixer agent batching rule (mandatory)` (post-push SHA check). Code review protocol push site: `grep -n 'Commit and push' docs/workflow/development-workflow/protocols/03-review-implementation-protocol.md` finds line 39, in the "If invoked in a fix loop for a pushed branch or open PR" bullets. |
| V15 DSH child hand-off today | `sed -n '/^\*\*Resolve, pass, and record\*\*/,/^$/p' docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` | The parent passes provider, model and effort to the dispatch backend and records the route in the Work Item Runner Summary. Nothing puts the route in the child's handoff, so D4 adds that. `tests/test-dsh-model-routing.sh` covers Protocol 91, `integrations/dsh.md` and `agent-model-config.md`. |
| V16 PR body edit history (D2 `add --pr`) | `gh api graphql -f query='query{repository(owner:"lhpaul",name:"ai-dev-framework-template"){pullRequest(number:2318){userContentEdits(first:4){totalCount nodes{editedAt diff}}}}}'`, run before and after two body edits made about two seconds apart on this item's own plan PR (2026-12-11) | Nodes are newest first; `last:` returns the oldest. The first node's `diff` equals the current body after `\r\n` normalization, so `diff` holds a revision's full text. The two edits produced two separate nodes (21:31:44 and 21:31:46), so rapid edits by one author are not merged. If GitHub ever merges them, the helper finds no node equal to its write and reports `conflict` (`revision_not_found`); nothing is lost silently. |
| V17 Edit-history sample (Rule 1) | One inline `gh api graphql -f query='query{repository(owner:"lhpaul",name:"ai-dev-framework-template"){p2318:pullRequest(number:2318){number body userContentEdits(first:5){totalCount nodes{id editedAt diff}}} …}}'`, with one aliased `pullRequest` per PR #2282–#2318 (30 PRs), run 2026-12-11 | Counted sample: six revisions of #2309, #2292 and #2314, embedded verbatim in the plan appendix. Supplementary screen: 22 PRs have history and 87 nodes were examined, all one variant (see Rule 1). PRs, with total revisions and newest node: #2318 (22, `UCE_lAHORWAxaM8AAAABnn3HNc8AAAABTsZy-A`), #2317 (2, `UCE_lAHORWAxaM8AAAABnnlQfs8AAAABTrQg9g`), #2314 (4, `UCE_lAHORWAxaM8AAAABnjp7Ps8AAAABTnHaEQ`), #2311 (3, `UCE_lAHORWAxaM8AAAABnhmoz88AAAABTlzoVA`), #2310 (16, `UCE_lAHORWAxaM8AAAABngFzTM8AAAABTkEOUg`), #2309 (7, `UCE_lAHORWAxaM8AAAABnfC8wM8AAAABTiiSUg`), #2307 (3, `UCE_lAHORWAxaM8AAAABndJp1s8AAAABTgY2nA`), #2306 (9, `UCE_lAHORWAxaM8AAAABncs_Tc8AAAABTiiywA`), #2305 (6, `UCE_lAHORWAxaM8AAAABnRJH8c8AAAABTTdEFQ`), #2304 (2, `UCE_lAHORWAxaM8AAAABnPRgWM8AAAABTRAu_Q`), #2303 (34, `UCE_lAHORWAxaM8AAAABnN7c6c8AAAABTSnYvQ`), #2302 (3, `UCE_lAHORWAxaM8AAAABnMsE2M8AAAABTOKD5w`), #2301 (3, `UCE_lAHORWAxaM8AAAABnLSHI88AAAABTNDFMg`), #2300 (9, `UCE_lAHORWAxaM8AAAABnLQKCc8AAAABTP8itw`), #2298 (7, `UCE_lAHORWAxaM8AAAABnImXQ88AAAABTJ2YoQ`), #2296 (9, `UCE_lAHORWAxaM8AAAABnHMKSc8AAAABTLMDeQ`), #2294 (6, `UCE_lAHORWAxaM8AAAABm5VbbM8AAAABS5EDKA`), #2292 (2, `UCE_lAHORWAxaM8AAAABm2KwlM8AAAABS1Eq5Q`), #2291 (4, `UCE_lAHORWAxaM8AAAABm18A_88AAAABS08D6g`), #2288 (3, `UCE_lAHORWAxaM8AAAABmuwLYc8AAAABStpgGg`), #2283 (8, `UCE_lAHORWAxaM8AAAABmEu6zc8AAAABSsH0eg`), #2282 (3, `UCE_lAHORWAxaM8AAAABmCojGc8AAAABR8ec4Q`). #2315, #2313, #2312, #2297, #2295, #2290, #2289 and #2287 have no history. The counted revisions are embedded verbatim, and the screen is listed as metadata, in this plan's "Appendix: V17 edit-history sample". |

Rule outcomes for this plan revision:

- **Rule 1**: Satisfied. Two outputs are produced outside this project.
  - The PR body text around the section. The helper binds only to the exact
    section format it writes; surrounding text never changes the result,
    and any departure from the format is classified `unreadable`.
  - GitHub's `userContentEdits` history, used by D2 `add --pr`. GitHub's
    GraphQL schema is a published contract for the field set (`id`,
    `editedAt: DateTime!`, nullable `diff: String`). It does not fix the
    list order or state that `diff` holds a revision's full text; it
    describes `diff` as "A summary of the changes for this edit" (schema
    introspection, `gh api graphql -f query='query{__type(name:"UserContentEdit"){fields{name description}}}'`,
    2026-12-11). The design
    therefore relies on a sampling record (V17) plus a tolerance strategy.
  - **Sampling record (V17)**:
    - Producer: GitHub GraphQL API, `pullRequest.userContentEdits`.
    - Population and window: the 30 most recent PRs in
      `lhpaul/ai-dev-framework-template` (#2282 through #2318), with edits
      from 2026-12-07 to 2026-12-11.
    - Counted occurrences: six revisions, the newest two nodes of #2309,
      #2292 and #2314. Each is embedded verbatim in "Appendix: V17
      edit-history sample", under "Counted occurrences", with its node id,
      `editedAt`, length and full sha256. GitHub lets authors delete
      revisions from an edit history, so the embedded text, not the live
      history, is the durable record.
    - Distinct variants: one. In all six, the two nodes are in descending
      `editedAt` order, the newer node's `diff` equalled the PR body at
      capture, each `diff` is a full body from the body's first line to its
      closing footer, and no `diff` is null.
    - Saturation: the second and third PRs added no new variant to the
      first.
    - Supplementary screen, not counted: the same query returned 87 nodes
      across 22 PRs (2 to 34 revisions each). The appendix lists them as
      metadata (node id, `editedAt`, length, line count, sha256 prefix,
      first line, heading outline and last line). Every one shows the same
      variant, and no PR has exactly one node.
  - **Adequacy rationale**: the design depends on three properties: full
    text in `diff`, the newest revision matching the live body, and a usable
    order. Six counted occurrences are enough because the design does not
    trust the sample at run time: every read re-checks all three properties
    and fails closed (Tolerance below). The sample only has to show that
    the normal path is reachable. The counted occurrences and the screen
    cover short and long histories and bodies edited by `gh pr edit` from
    agent runs, which is the writer class `add --pr` itself uses. Its known gap is revisions saved from the GitHub web
    editor, and deleted revisions. The design does not depend on those
    classes behaving the same way, because of the tolerance below.
  - **Relied on as stable**: newest-first list order (it selects the page
    and the history head), full revision text in `diff`, and the newest
    node matching the live body. All three are observed in V16 and V17, not
    contractual.
  - **Tolerance**: D2 step 5 states the checks normatively. In summary,
    each relied-on property is checked on every read and a failure stops
    with `conflict`:
    - no node equals its own write (a `diff` that is a patch rather than
      full text lands here): `revision_not_found`;
    - a null `diff` where a revision is needed: `revision_not_found`;
    - order (D2 step 5): `history_unordered`;
    - the newest node not equal to the live body (D2 step 5):
      `history_stale`.
    None of these can lose data silently; each is recorded by D4 and never
    stops a run.
- **Rule 2**: Satisfied. Each fact is asserted once, in the decision (D1–D7)
  or Verification Log row that owns it; other sections reference that label.
- **Rule 3**: Satisfied. The only artifact counts are the D6 enumerations,
  each backed by V2–V7 and V13.
- **Rule 4**: Satisfied. V2–V8 and V13–V17 record the existence searches.
- **Rule 5**: Not applicable. No existing unit with several consumers is
  changed. The helper is new, and every protocol edit adds text without
  changing an existing branch.
- **Rule 6**: Satisfied. See "Factual claim evidence".

---

## Factual claim evidence

**Rule 6 — scoped obligations**:

- "Add a contributor entry after pushing to an open implementation PR" (D4).
  It governs every push of one or more commits to a PR whose head branch is
  an implementation branch (`workflow_branch_is_implementation` in
  `workflow-lib.sh`: `feature/*`, `feat/*`, `fix/*`, `refactor/*`, `hotfix/*`,
  `backport/*`), by any agent, at each push site enumerated in V14
  (Protocols 91 and 93 and the code review protocol). It is discharged right after the push, before the next reviewer-loop
  or CI-loop invocation, by the D4 reference placed at that push site. `spec/*` and `implementation-plan/*`
  PRs are outside its scope until #2316.
- "Include the section when opening an implementation PR" (D3). It governs
  every `gh pr create` that Protocol 03 runs, on Paths 1–4 and the hotfix
  backport. It is discharged before `gh pr create` and checked by the
  Pre-Submission Self-Review Pass in the same path.
- "Record the effort when set explicitly for this run" (D1). It governs each
  entry as it is written, and is discharged by the writing agent when it
  calls `render` or `add`.

---

## Cross-Cutting Operational Assumption Check

### Applicable

| Assumption surface | Recorded value | Authoritative source | Verified at | Bounded cross-check scope | Result |
| --- | --- | --- | --- | --- | --- |
| Approved base for the implementation PR | `develop` | bounded prelude (`Base: develop`, no integration label) | 2026-12-11, `d463d64e` | current invocation item list (#2111) and V12 same-surface PRs | `Verified` |
| Files this item may edit | everything except Protocols 01/02, `REVIEW.md`, `design-assets.md`, `sync-manifest.yaml`, `template/design-scaffold/`, `design/`, and the smoke-tester, design-reviewer, product-manager and tech-lead surfaces | operator dispatch for this run (2026-12-11) | 2026-12-11, `d463d64e` | D3–D6 file list against the forbidden list; V12 | `Verified` (no D-listed file is forbidden) |
| Protocol 91 and `integrations/dsh.md` edit locations | new subsection at the end of Step 3, before `## Step 3.5`; one-line references at the V14 push sites; one sentence in DSH routing (V15) and in `dsh.md` | V12: #2311 edits Protocol 91's smoke and design review text and `dsh.md` | 2026-12-11, `d463d64e` | V12 | `Verified`. No overlapping semantic surface; a textual merge conflict is possible and is resolved by rebasing (Implementation Order step 1). |

---

## Layer-by-Layer Changes

### Shared Packages / Libraries

- [ ] **D1 — Shared definition**: new
  `docs/workflow/development-workflow/model-used-section.md`. It is the one
  normative statement of the spec's Business Rules (AC1, AC2). It holds:
  - **Format**: the heading `## Model Used`, then a five-column Markdown
    table `| Stage | Runner | Model | Effort | How known |` with one row per
    entry. The Model cell is the model identifier in backticks for Reported by
    runner and Configured entries, or `Unknown (<reason>)` for Unknown
    entries. The Effort cell is the effort or `not reported`. The How known
    cell is one of the display labels `Reported by runner`, `Configured` or
    `Unknown`. Cells cannot contain `|`, a backtick (outside the Model cell's
    own pair) or a line break.
  - **Stage names** used by this item: `Implementation`, `Review fix`,
    `CI fix`, `Resume` and `Backport`. #2316 will add `Spec` and `Plan`. The
    format accepts any single-line stage name, so later stages need no format
    change.
  - **Per-runner rules** table (AC2):
    - **Claude Code**: Reported by runner when the session states its exact
      model ID. Otherwise Configured from an exact model ID in the agent file
      or the `--model` option. The template's agent files use the aliases
      `opus`, `sonnet` and `haiku`; an alias or family name is not an exact
      pin, so it gives Unknown, with the alias named in the reason
      (spec-review suggestion carried from #2317).
    - **Cursor**: Configured from the resolved agent file's `model:` value
      when it is an exact ID. `auto` or `inherit` gives Unknown, with the
      setting in the reason. A model ID that encodes an effort (such as
      `claude-opus-5-5-high`) is recorded unchanged, and that effort goes in
      the Effort cell as explicitly set.
    - **Codex**: Configured from the model selected for the task or profile.
      A skill's tier is not a model and gives Unknown, with the tier in the
      reason.
    - **DSH**: Reported by runner, from the provider and model the parent
      dispatched and passed to the child. The child gives Unknown with the
      reason "parent did not pass the dispatched model" when the parent did
      not pass one, or when the dispatch fell back to the inherited session.
    - **Any other runner**: Reported by runner when the runtime states it,
      Configured when the invocation pins it, Unknown otherwise.
  - **Never guess, Effort, Informational only, No private data, Contributors
    are appended**: the spec's rules, restated once as operational
    instructions. The informational rule names #2110 as the owner of any
    enforcement. Agents do not correct entries in this item: `add` reports
    `unchanged` on an identity match, and correction support is out of
    scope (the spec says an agent *may* correct its entry, not that it
    must). A human may edit a row by hand.
  - **Contributor identity**: stage, runner and model compared
    case-insensitively for stage and runner and exactly for the model ID. All
    Unknown entries compare as the one model `Unknown`. How known is never
    compared.
  - **Helper usage**: a `bash-zsh` example for each D2 subcommand. The
    PR-body update that D4 uses is the single command `add --pr <n>
    --expected-branch <branch>` (D2). For a product-repository PR opened
    through the cross-repository flow, every `--pr` call (`add` and `read`)
    also passes `--repo OWNER/NAME`; without it `gh` resolves the hub
    repository. Agents never hand-roll a
    read-modify-edit of the PR body. Each body edit re-runs the advisory
    closing-keyword check, and Step 8 waits for it like any pending run. No
    gate changes.
  - **Placement**: when opening a PR, put the section after the main
    description, before the self-review log and any footer. Text that
    workflow steps append later stays below it.
- [ ] **D2 — Helper**: new `scripts/development-workflow/model-used-section.py`.
  It uses the standard library only, is started as `python3 -I -B`, reads no
  workflow configuration and has no network access except the `--pr` modes,
  which call `gh` (and, for `add --pr`, `pr-ownership-guard.sh`) (AC3–AC5). Subcommands:
  - `render --stage S --runner R --how-known reported|configured|unknown
    [--model M] [--effort E] [--reason T]` prints the heading, the table
    header and one row.
    - Reported/configured require `--model` and refuse `--reason`.
    - Unknown refuses `--model` and requires `--reason`.
    - `--effort` defaults to `not reported`.
    - Any other How known value, an empty value or a forbidden character is a
      usage error with exit `2` and nothing on stdout.
  - `add --body-file PATH|- [same entry options]` prints the full updated
    body on stdout and one line `MODEL_USED_RESULT=created|appended|unchanged`
    on stderr, with exit `0`.
    - `created`: the body has no section; one section holding only the new
      entry is appended after a blank line.
    - `appended`: the row is inserted right after the last data row; the
      rest of the body, including text after the section, is byte-identical
      apart from line-ending normalization.
    - `unchanged`: an entry with the same identity exists; the body is printed
      as read.
    - An unreadable section exits `3`, prints `MODEL_USED_RESULT=unreadable`
      and `MODEL_USED_REASON=<code>` on stderr and nothing on stdout, so a
      caller cannot write a half-edited body.
    - Evaluation order, first match wins: the entry options are validated
      first, exactly as for `render` (usage error, exit `2`). Then the body is
      classified with the `read` rules: `unreadable`, then `not_recorded`
      (gives `created`). For a `recorded` body, the result is `unchanged`
      when an entry with the same identity exists, otherwise `appended`. An
      empty body counts as `not_recorded`.
  - `add --pr N --expected-branch B [--repo OWNER/NAME] [same entry options]`
    updates a live PR body in place without silently losing a concurrent
    edit (plan review; local-ai-reviewer lost-update findings). GitHub offers
    no conditional body edit. It does keep every revision of a PR body: the
    GraphQL `pullRequest.userContentEdits` connection returns one node per
    revision, newest first, with the opening body as the oldest node (a
    PR's first edit adds two nodes; V17 screen: no sampled PR has exactly
    one node), and
    each node's `diff` field has been observed to hold that revision's full
    text (V16, V17; not contractual, see the Rule 1 tolerance). The
    helper uses that history to detect an overwrite, repair it once, and
    otherwise report it.

    Definitions: `F` is the body first read; `W` is the text of this
    invocation's most recent write; the expected predecessor `E` is `F`
    before the first write and, before the repair, the revision the repair
    is written on top of (see Repair).

    1. Resolve the repository once: `--repo` when given, otherwise
       `gh repo view --json owner,name`. Every later `gh` call, including the
       GraphQL history query, uses that one value. Read the live body
       (`gh pr view --json body`) as `F` and compute the `add` result on it.
       Before that body read, record the history head with one inline
       `gh api graphql -f query=…` call for
       `userContentEdits(first: 1) { nodes { id editedAt } }`: the `id` of the newest
       node, or none when the history is empty. Reading the head first means
       any revision written after it, including the helper's own, is newer
       than the head.
    2. When the result is `unchanged` or `unreadable`, stop with that result
       and write nothing.
    3. Run `pr-ownership-guard.sh --pr N --expected-branch B --repo
       OWNER/NAME` (found beside the helper), always passing the repository
       resolved in step 1, so the guard checks the same PR the helper reads
       and writes. The helper captures the guard's stdout and
       stderr and discards them. The guard's exit code maps to a result in
       the table below.
    4. Write `F` plus the new entry with `gh pr edit --body-file`; this text
       is `W`, and `E` is `F`.
    5. Read the newest revisions with one inline
       `gh api graphql -f query=…` call for
       `userContentEdits(first: 21) { pageInfo { hasNextPage } nodes { id editedAt diff } }`,
       using the owner and name resolved in step 1. Line endings are
       normalized before every comparison. The design relies on
       newest-first list order for choosing the page and the head (Rule 1).
       The helper checks it on every read: the returned nodes must be in
       strictly descending `editedAt` order. Any tie or out-of-order pair
       stops with `conflict` (`history_unordered`). `editedAt` has
       one-second resolution, so two concurrent writers landing in the same
       second also end in `history_unordered` instead of a repair. That is
       an accepted consequence: it fails closed and D4 records it.
       - Find the newest node whose text equals `W`, considering only nodes
         newer than the floor, so an older revision with identical text
         never matches. The floor starts at the history head recorded in
         step 1 (with no recorded head, every node is above the floor) and
         moves up to the matched node after each write whose node is matched,
         so a repair write must match a node newer than the first write's. When none matches,
         re-read once after one second. When it is still missing, stop with
         `conflict` (`revision_not_found`).
       - The predecessor `P` is the first older node whose text differs from
         `W`, skipping identical consecutive revisions. On a PR's first
         edit, `P` is normally the opening-body node (see the D2 intro). Two invocations that
         wrote byte-identical text therefore both see the shared base. When
         no such node exists on the page and `hasNextPage` is true, stop
         with `conflict` (`history_truncated`). When no such node exists and
         `hasNextPage` is false, the page is the whole history:
         - First write on a PR whose history was empty at step 1 (no
           recorded head): when the history holds only nodes equal to `W`, no other edit happened since step 1, because
           any other edit adds a node with different text; `P` is taken to be
           `F` and the check continues.
         - Any other case: stop with `conflict` (`revision_not_found`).
       - A node whose `diff` is null, for whatever reason, is skipped for
         matching. When the `P` candidate (the first older node not
         identical to `W`) has a null `diff`, stop with `conflict`
         (`revision_not_found`).
       - Let `N` be the newest node in the list. When `N`'s `diff` is null,
         stop with `conflict` (`revision_not_found`) first. Otherwise, right
         after the history read, read the live body (`gh pr view --json
         body`) and require it to equal `N`. On a mismatch, re-read both
         once after one second and re-evaluate every step 5 check on the
         new page; when they still differ, the history lags behind the live
         body: stop with `conflict` (`history_stale`). Each write's step 5
         does at most one delayed re-read in total; a check that still fails
         after it stops with its `conflict` reason. So `N` is the live body in
         every outcome below. The check
         has two sides: `P` against `E` (did this write overwrite someone?)
         and `N` against `W` (did someone overwrite this write after it
         landed?). The outcome is decided by the first matching row:

         | Write | `P` vs `E` | Newer nodes than the match | Outcome |
         | --- | --- | --- | --- |
         | first | equal | none | success |
         | first | equal | yes, `N` holds this entry's identity | success: the later writer kept the entry |
         | first | equal | yes, `N` lacks it | repair on `R` = `N` (overwritten after landing) |
         | first | differs | none | repair on `R` = `P` (this write overwrote `P`) |
         | first | differs | yes | `conflict` (`concurrent_writes`): this write overwrote `P` and was itself followed by other writes, so no single base preserves both |
         | repair | equal | none, or `N` holds the identity | success |
         | repair | equal | yes, `N` lacks the identity | `conflict` (`repair_overwritten`) |
         | repair | differs | any | `conflict` (`repair_overwritten`) |

         When `N` is not the matched node, an unreadable section in `N`
         counts as lacking the identity: on the `first | equal` row this leads
         to `repair_unreadable`, and on a repair write to
         `repair_overwritten`. The `first | differs | yes` row is
         deliberately conservative: it reports `concurrent_writes` even when
         `N` happens to hold every entry. That false positive is accepted,
         because D4 records it and never stops the run.

       - Success reports the result relative to `F` on the first write, or
         relative to `R` after a repair: `created` when `R` had no section,
         otherwise `appended` (also when `R` already held the identity,
         because this invocation wrote).
       - Repair: build the repair body by running `add` on `R`: `R` plus
         the new entry, or `R` itself when it already holds an entry with
         the same identity. When `add` on `R` gives `unreadable` (for
         example a human broke the table), write nothing more and stop with
         `conflict` (`repair_unreadable`); `R` stays in the edit history.
         Otherwise set `E` to the revision the repair is written on top of:
         `N`, the live body when step 5 read the history (this equals `W`
         when there were no newer nodes). Write the repair body (it becomes
         the new `W`), and repeat step 5 once. The helper writes at most twice, so a
         chain of repairs cannot drop an entry that an earlier repair
         restored.

    Guarantee, within what the history shows when step 5 reads it: a helper
    write that overwrites another edit, or is overwritten by a later one, is
    either repaired, so the lost text or entry comes back, or reported as
    `conflict` by at least one invocation. An overwrite that lands after
    the helper's last history read is checked by that later writer when it
    is a helper (its own step 5 sees this write as its predecessor); when it
    is an unchecked writer (below), it is accepted residual risk. Every overwritten
    revision stays in the PR's edit history, so nothing is destroyed.

    Two writers do not run this check, and their overwrites are accepted
    residual risk:
    - a human editing from a page loaded before a helper write. That edit is
      the human's own change to the description (D1 lets a human edit rows);
    - Protocol 91 Step 8a's `## Pre-merge Setup` body rewrite, a
      read-modify-write that this item does not change. Protocol 91 runs it
      only after fixer pushes, and their `add --pr` calls, have finished, so
      it does not overlap a helper write within one item run.

    Results, reasons and exit codes (`add --pr` prints nothing on stdout; on
    stderr it prints exactly one `MODEL_USED_RESULT=` line, and a
    `MODEL_USED_REASON=` line whenever the table gives a reason):

    | Result | Reason | Exit | When |
    | --- | --- | --- | --- |
    | `created`, `appended` | none | `0` | written and verified, possibly after one repair |
    | `unchanged` | none | `0` | identity already present at the first read |
    | `usage` | `bad_option` | `2` | invalid options; no `gh` call |
    | `unreadable` | parser reason (D2 parsing rules) | `3` | no write |
    | `gh_failed` | `gh_error` | `4` | a `gh` call failed, or any guard exit other than `0`, `1` or `2` (exit `4`, `branch_unknown`, cannot occur because `--expected-branch` is always passed) |
    | `gh_failed` | `guard_usage` | `4` | the guard exited `2` (a helper defect) |
    | `ownership_refused` | `not_owned` | `5` | the guard exited `1`; no write |
    | `conflict` | `revision_not_found`, `history_truncated`, `history_unordered`, `history_stale`, `concurrent_writes`, `repair_unreadable` or `repair_overwritten` | `6` | the write could not be verified or repaired |

    The helper never rolls back another writer's text. How a caller handles
    a non-zero exit is stated once, in D4.

    **Concurrency safety** (Protocol 02 concurrent-event signal: the live PR
    body is shared mutable state that several agents can write). Each item
    maps to a Testing Strategy scenario 3 stub-`gh` case:
    - Shared-state guard: write, then check both sides of the write in the
      history, the predecessor against the expected one and the newest
      revision against the entry. Repair once on top of the overwritten or
      overwriting revision, and report `conflict` if the repair is lost or
      no single base preserves both. Cases: clean write; an overwritten
      agent revision; an overwritten human revision; an overwritten revision
      that already holds the entry; an overwritten unreadable revision
      (`repair_unreadable`); a write overwritten after it landed; a newer
      revision that keeps the entry; an overwritten repair
      (`repair_overwritten`); a repair dropped by a newer revision;
      `concurrent_writes`; a missing own revision; a truncated history page;
      a null `diff`.
    - Re-entrancy: each invocation is stateless; it holds no lock, file or
      process between calls, so concurrent invocations interact only through
      the PR body and its history. Cases: two invocations whose writes
      interleave, in both scripted check orders (both entries end present;
      each invocation's expected result is stated in Testing Strategy
      scenario 3); two invocations that write identical text (both report
      `appended`, no repair); the three-writer interleaving in which a
      repair is overwritten (at least one invocation reports `conflict`).
    - Deduplication: an identity match on the first read gives `unchanged`
      and no write. Case: re-adding an existing entry.
    - Cleanup at teardown: no listeners or background work. The only
      temporary file is the private body file passed to `gh pr edit`, removed
      on every exit path. Case: no file remains in the scratch directory
      after success, `conflict` or `gh_failed`.
    - Races at initialization and teardown: not applicable. There is no
      start-up or shutdown phase; each call is one bounded sequence of at
      most two writes and their history checks.
    - Error propagation: every row of the results table, each with exactly
      one `MODEL_USED_RESULT=` stderr line. Case: one per row.
  - `read --body-file PATH|- | --pr N [--repo OWNER/NAME]` prints one JSON
    object `{"result": "recorded"|"not_recorded"|"unreadable", "reason":
    <code or null>, "entries": [...]}` and exits `0` for all three results.
    - Each entry is `{"stage","runner","model","effort","howKnown",
      "unknownReason"}`, where `model` is `null` for Unknown and `howKnown` is
      the code value.
    - A `gh` failure exits `4` with a one-line error. It is never reported as
      `not_recorded`.
  - **Parsing rules** (parser-risk; see the addendum below):
    - `\r\n` is normalized to `\n` on input.
    - Headings are recognized only outside fenced code blocks (backtick or
      tilde fences, with a closing fence of at least the opening length).
    - The section starts at a line that is exactly `## Model Used` (trailing
      spaces allowed). Between the heading and the table, only blank lines
      are allowed. The table is the exact header row, one separator row (five
      cells of `-`/`:`) and one or more data rows. The section ends at the
      first line after the last consecutive data row that does not start with
      `|`. That is usually a blank line, prose or a heading, or the end of the
      body.
    - Text after the section's end is outside the section and never affects
      the result. Workflow steps append text to PR descriptions after
      opening, such as Protocol 03's self-review log and mirrored review
      evidence, and that text must not make the section unreadable (plan
      review finding 1).
    - Zero headings means `not_recorded`. Two or more means `unreadable` with
      reason `duplicate_heading`.
    - Non-blank content between the heading and the header row gives
      `unexpected_content`. The other `unreadable` reasons are `bad_header`,
      `bad_row` and `empty_table`.
    - A data row with a How known label outside the three, or a Model cell
      that does not match its How known value, gives `bad_row`.

### Infrastructure / Configuration

- [ ] **D3 — Protocol 03** (`docs/workflow/development-workflow/protocols/03-implement-development-protocol.md`, AC6):
  - Add `## Model Used Section` directly after `## PR Ownership Guard` (V9).
    It is the protocol's one statement that every PR this protocol opens, on
    Paths 1–4 and the hotfix backport, carries the section rendered with D2.
    It covers product-repository PRs opened through the cross-repository flow
    in `workflow_hub` mode, and points to D1 for the rules.
  - Path 1 Step 8 and Path 2 step 12 description lists: add one bullet,
    "Model Used section (see [Model Used Section](#model-used-section))". Path
    3 and Path 4 inherit Path 1's structure (V9), so they need no list edit.
  - Pre-Submission Self-Review Pass: add a check line, "the PR description
    carries the Model Used section".
  - Hotfix backport (V9, line 2175): change the `bash-zsh` snippet to build
    the body in a private scratch file. It appends
    `model-used-section.py render --stage Backport …` and passes
    `--body-file`. The snippet keeps its shell contract marker and its
    post-create base assertion.
- [ ] **D4 — Protocol 91 and Protocol 93** (AC8):
  - Protocol 91: add `### Model Used entry after pushing to an open
    implementation PR` at the end of Step 3, before `## Step 3.5`. It states
    the D1 rule's trigger and scope, which is the Rule 6 statement in
    "Factual claim evidence". It points to D1's recipe and adds that every
    non-zero `add --pr` exit (every non-zero row of D2's results table:
    `usage`, `unreadable`, `gh_failed`, `ownership_refused`, `conflict`) is
    recorded in the Work Item Runner summary with its reason and never stops
    the run.
  - Protocol 91: add a one-line reference to that subsection at each
    Protocol 91 push site in V14:
    - the Step 7a "Multi-reviewer execution rules" paragraph;
    - the Step 7 `needs_fixes` row;
    - Step 7 `### Inline fix rule` item 3;
    - Step 8's `red` row;
    - Step 8a failure handling for exit 4 (unresolved threads: "push fixes,
      and re-enter Step 8a"), one pointer covering the Check-4 row and its
      `echo`;
    - Step 9 Feedback Loop item 4;
    - Step 5 Resume Rules.
  - In Protocol 91's quoted fixer-dispatch instruction block, add one
    instruction line telling the dispatched fixer to add its own Model Used
    entry with `model-used-section.py add` after its push, using the D1
    recipe. A dispatched fixer receives the rule from its instruction, so
    which agent type it is does not matter.
  - Protocol 93: in `### Inline fix rule (attempt before sub-agent
    dispatch)`, add a one-line pointer as a sub-bullet right after the
    post-push SHA verification step, before thread replies and the re-run. In
    `### Fixer agent batching rule (mandatory)`, add the same instruction line
    to the subagent instruction, next to the post-push SHA check.
  - `docs/workflow/development-workflow/protocols/03-review-implementation-protocol.md`
    (V14): add a one-line pointer next to the fix-loop "Commit and push"
    bullet. Every D6 code-reviewer surface points to this shared protocol,
    so a runner following it directly also sees the rule.
  - Protocol 91 `## DSH child model routing`, "Resolve, pass, and record"
    (V15): add one sentence. The parent also puts the actual route in the
    child's handoff: provider and model, plus `reasoning_effort` when one was
    passed, or `inherited` for an inherited dispatch. The child then records
    its Model Used entry as Reported by runner (D1). The routing table and
    gate rows are unchanged.
  - `docs/workflow/development-workflow/integrations/dsh.md`, project role
    and tier routing section: the same one-sentence hand-off note, pointing
    to D1. It is the "DSH integration guidance" mirror that Protocol 91 names.
    The DSH smoke runbook's examples are unchanged, so it is not edited.
  - Every pointer added by D3–D6 names `model-used-section.md` (D1) or
    `model-used-section.py` (D2) literally, so the smoke runbook's grep can
    find it.
- [ ] **D5 — Protocol 06**
  (`docs/workflow/development-workflow/protocols/06-retrospective-protocol.md`,
  AC9): Step 2a gains an extraction bullet. For each PR, run
  `model-used-section.py read --pr <n>` (plus `--repo OWNER/NAME` for a
  product-repository PR) and report its entries, "not
  recorded", or "unreadable (<reason>)". PRs merged before this feature are
  expected to be "not recorded". When it is useful, the retrospective relates
  models to review rounds. No new metrics-block field is added.
- [ ] **D6 — Mirror surfaces** (AC7, AC8). Short pointer bullets only: none
  restates D1. The paired files stay identical (V3, V5, V6).
  - Developer / implementer, on open, resume and fix pushes (V2, V3):
    - `.claude/agents/developer.md`
    - `.cursor/agents/developer.md`
    - `.codex/skills/workflow-implementer/SKILL.md` (also reached through the
      `.agents` symlink, V3)
    - `.cursor/commands/implement-development.md`
  - Code reviewer, on fix pushes (V4, V5):
    - `.claude/agents/code-reviewer.md`
    - `.cursor/agents/code-reviewer.md`
    - `.codex/skills/workflow-code-reviewer/SKILL.md` (and its `.agents`
      symlink)
    - `.cursor/commands/review-code.md`
  - Reviewer loop, on fixer pushes (V13):
    - `.claude/agents/automated-reviewer-loop.md`
    - `.cursor/agents/automated-reviewer-loop.md`
    - `.claude/commands/run-reviewer-loop.md`
    - `.cursor/commands/run-reviewer-loop.md`
    - `.codex/skills/workflow-reviewer-loop/SKILL.md` (and its `.agents`
      symlink)
    - `.agents/skills/run-reviewer-loop/SKILL.md` is excluded because it only
      delegates (V5).
  - Cross-repository flow:
    `docs/workflow/development-workflow/cross-repo-pr-flow.md`, one sentence
    next to the `open-product-pr.sh --body-file` usage.
  - Model configuration: `docs/workflow/development-workflow/agent-model-config.md`,
    one short subsection, "Recording the model in PR bodies", that links D1.
  - Helper index: `scripts/development-workflow/README.md`, a
    `### model-used-section.py` entry.
- [ ] **D7 — No enforcement** (AC10): no change to `REVIEW.md`,
  `pr-review-loop.sh`, `apply-readiness-labels.sh`, the Step 8a checklist,
  `run-epic-delegated-gate.sh`, CI workflows or `.ai-dev-workflow.yaml`. The
  smoke runbook checks this (AC10 step).

---

## Testing Strategy

**Test types**: Unit (helper), smoke (runbook), manual (this PR's own
section, AC11).

**Key scenarios to test**:

1. `render` for each How known value and each refused combination (AC3).
2. `add`: created, appended and unchanged results, including a
   different-stage same-model entry and two Unknown entries in one stage. A
   body with two headings or bad rows stays byte-identical and exits `3`
   (AC4).
3. `add --pr` against a stub `gh` first on `PATH` (no real GitHub call). The
   stub serves a scripted body sequence and history nodes, with ids,
   newest first, for each case. Every case's stub serves
   `gh pr view --json body` equal to that read's newest history node,
   unless the case tests `history_stale`:
   - a clean single write;
   - an edit history whose predecessor is another agent's revision (repair
     on top of it; both entries end present, and that revision's other text
     is kept);
   - an edit history whose predecessor is a human free-text edit (repair;
     the human text is kept);
   - an overwritten revision that already holds the entry (repair writes
     that revision unchanged; the result is still `appended`);
   - a repair write whose predecessor is the helper's own first write
     (success after one repair; result `appended`);
   - a first write on a PR with an empty history at step 1, where the
     history then holds the opening body and the write (success, `P` is
     the opening body), and where it holds only the write (success, `P` is
     taken to be `F`);
   - a written revision missing from the first history read (one delayed
     re-read, then success);
   - a written revision missing from both history reads (`conflict`,
     `revision_not_found`);
   - a repair write that is itself overwritten (`conflict`,
     `repair_overwritten`, exactly two writes);
   - a first write overwritten after it landed by a writer that dropped the
     entry (newer node lacks the identity: repair on the newest node; the
     re-check finds `P` equal to the newest node, so the result is
     `appended` after two writes, and both texts end present);
   - a null `diff` on a newer node `N` (`conflict`, `revision_not_found`);
   - a first write whose `P` equals `E`, followed by a newer node `N` with
     an unreadable section (`conflict`, `repair_unreadable`), and the
     repair-write variant (`conflict`, `repair_overwritten`);
   - a first write followed by a newer node that keeps the entry (success,
     no repair);
   - a repair write followed by a newer node that drops the entry
     (`conflict`, `repair_overwritten`);
   - a first write that overwrote `P` and was then followed by newer
     writes (`conflict`, `concurrent_writes`, one write);
   - a history longer than 21 revisions (the stub serves nodes newest
     first and the helper still finds its own write);
   - an own revision with no older differing node on the page and
     `hasNextPage` true (`conflict`, `history_truncated`), and the same with
     `hasNextPage` false (`conflict`, `revision_not_found`);
   - an overwritten human revision with a broken table (`conflict`,
     `repair_unreadable`, one write);
   - an overwritten human revision with the section deleted (repair;
     result `created`);
   - an older node with text identical to the write, below the recorded
     history head (not matched);
   - history nodes served out of `editedAt` order (`conflict`,
     `history_unordered`);
   - two nodes sharing one `editedAt` (`conflict`, `history_unordered`),
     including an interleaving of two writers in the same second. All other
     interleaving stubs use distinct timestamps;
   - a live body that differs from the newest history node on both reads
     (`conflict`, `history_stale`), and one that matches on the re-read
     (normal outcome);
   - a `diff` that is a patch rather than full text (no node matches;
     `conflict`, `revision_not_found`);
   - a null `diff` on the `P` candidate, behind one node identical to the
     write (`conflict`, `revision_not_found`);
   - a repair body equal to `R` whose repair node is missing from the first
     history read (the moved floor prevents matching the original `R`
     node; one delayed re-read, then success);
   - no `--repo`: the history query and the guard's `--repo` target the
     repository that `gh repo view` resolved, the same one `gh pr edit`
     writes;
   - two invocations that write identical text (both `appended`, no
     repair);
   - three writers in which a repair is overwritten (the overwritten
     repairer reports `conflict` with `repair_overwritten`, so the lost
     entry is never silent);
   - an ownership-guard refusal (exit `5`, no write);
   - a `gh` failure (exit `4`, no write);
   - a guard usage error (exit `4`, `guard_usage`, no write);
   - two invocations A and B that both read `F`, in two scripted check
     orders. The stub always serves history nodes newest first, as GitHub
     does (V16):
     - A writes and checks, then B writes and checks: A reports `appended`
       with no repair; B finds A's revision as its predecessor, repairs on
       it and reports `appended`. Both entries end present.
     - A writes, B writes, A checks, B checks, A re-checks: A finds B's
       revision newer and lacking its entry, repairs on it and reports
       `appended` after two writes; B finds A's revision as its predecessor
       followed by A's repair and reports `conflict` (`concurrent_writes`,
       the accepted false positive). Both entries end present;
   - re-adding an existing entry (`unchanged`, no write);
   - an unreadable live body (exit `3`, no write);
   - a usage error (exit `2`, no `gh` call);
   - no temporary file remains after success, `conflict` or `gh_failed`;
   - `--repo` given: the guard receives the same `--repo`, and every stub
     `gh` call, including the GraphQL history query, targets that
     repository.
4. `read`: recorded, not recorded, unreadable, a heading inside a code fence,
   and a CRLF body (AC5).
5. Docs: the D3–D6 edits exist and agree with D1, checked by the smoke
   runbook's grep steps (AC6–AC9). No gate references the section (AC10).

**Coverage intent**: the new suite
`scripts/development-workflow/tests/test-model-used-section.sh` (named by V10,
with `# covers:` for the helper) exercises:

- every `render` validation branch, once each;
- every `add` result, plus the unreadable refusal;
- every `add --pr` outcome in scenario 3, against a stub `gh`;
- every `read` result and every parser edge case in the addendum below, once
  each.

That is one case per branch or edge case, proportionate to one small helper.
The enumerations below are indicative. Each parser case is also a planted
proof at input level: the PR body records, for a fixture line, the outcome
with the violation present and with it removed. The local AI reviewer expects
this evidence for a new check.

**Smoke test runbook**: `docs/testing/workflow/2111-model-used-pr-body.smoke-test.md`

**Regression suite**: none beyond the unit suite; the repository has no e2e
regression suite for documentation helpers.

### Parser-risk addendum

Edge-case enumeration (indicative), with one unit case each in
`test-model-used-section.sh`:

- Boundary variants:
  - `## Model Used` with trailing spaces: recognized.
  - `### Model Used`, `## Model used` or `##Model Used`: not recognized, so
    `not_recorded`.
  - The section is the last thing in the body with no trailing newline:
    recognized.
- Negative look-alikes:
  - `## Model Used` inside a backtick fence, or inside a tilde fence closed by
    a longer fence: ignored.
  - A table with the same columns under another heading: ignored.
- Multiple occurrences: two real headings give `unreadable
  duplicate_heading`. One real heading plus one inside a fence gives
  `recorded`.
- Nested or overlapping constructs:
  - Prose or a level-3 heading between the heading and the table gives
    `unexpected_content`.
  - A paragraph, a level-3 heading or a level-2 heading right after the
    table ends the section, and the result is `recorded`.
  - `add` on a body with prose after the table inserts the row after the
    last data row and leaves the prose byte-identical.
- Rows:
  - A missing separator gives `bad_header`. A header row alone gives
    `empty_table`.
  - Wrong cell count, a How known label outside the three, or a Model cell
    that does not match How known gives `bad_row`.
  - A CRLF body is normalized, and the `add` output uses `\n`.

No suppression directives exist, so suppression semantics are not applicable.

---

## Seed Data

Not applicable. The helper works on PR-body text. The unit and smoke fixtures
are inline here-documents.

---

## Documentation Updates

The D3–D6 file edits above are the documentation work. No project docs under
`docs/project/` change. `AGENTS.md` is unchanged: it lists workflow commands,
not helper contracts.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A merge conflict with #2311 in Protocol 91 | Med | Low | The D4 subsection sits in Step 3, away from #2311's hunks. Rebase onto fresh `develop` before opening the PR. |
| Agents record the parent's model or a tier as a model | Med | Med | D1's per-runner table and the never-guess rule; Unknown is always available |
| A human edit makes the section unreadable and blocks a later `add` | Low | Low | `add` exits `3` without writing; D4 records it and continues; nothing blocks |
| Concurrent body edits lose an update | Low | Low | `add --pr` checks the PR's edit history after each write, repairs once on top of any revision it overwrote, and otherwise reports `conflict` (D2). Unchecked writers, accepted as residual risk: a human editing from a stale page, and Protocol 91 Step 8a's body rewrite, which runs only after fixer pushes have finished. Overwritten revisions stay in GitHub's edit history. |
| The edit-history check costs GraphQL quota | Low | Low | One small query per write. On quota exhaustion the helper exits `4` (`gh_failed`), which D4 records and never stops the run. |
| The informational section is read as a gate | Low | Med | D7, and AC10's smoke step |

---

## Code Samples

None. The section format in D1 is the contract; the implementation PR holds
the code.

---

## Implementation Order

1. Refresh the feature branch onto fresh `origin/develop` and re-check the
   Cross-Cutting Operational Assumption rows (`Still valid` before edits).
2. D2 helper and the D2/addendum unit suite. Commit.
3. D1 shared definition. Commit.
4. D3 Protocol 03, including the backport snippet. Run
   `python3 scripts/lint/workflow-shell-snippet-lint.py --base-ref origin/develop`
   and `python3 scripts/lint/workflow-shell-guard-lint.py --base-ref origin/develop`.
   Commit.
5. D4 Protocol 91 and 93 and D5 Protocol 06. Commit.
6. D6 mirror surfaces, keeping the pairs identical (V3, V5, V6). Commit.
7. Smoke runbook updates for anything the implementation changed. Run the
   markdown lints from `AGENTS.md`. Then run
   `scripts/development-workflow/select-test-suites.sh` against the branch
   diff and run every selected suite locally, including the suites that cover
   the edited protocols and agents (for example `test-dsh-model-routing.sh`).
   Fix any failure before opening the PR.
8. Add `changelog.d/2111.added.model-used-pr-body.md` with a single bullet in
   the project format: `- **Record the model used in implementation PR
   bodies** (#2111): …`. It names #2316 as the follow-up for spec and plan
   PRs.
9. Open the implementation PR with its own `## Model Used` section, rendered
   with D2 (AC11). The body states the #2316 split and carries the planted
   proof table.

## Appendix: V17 edit-history sample

### Counted occurrences (verbatim)

These six revisions are the Rule 1 counted sample. Each is embedded
verbatim, unredacted: it is this repository's own public PR text and
holds no protected content. Each is fenced with `~~~~text`. A reader can
compare each one with the PR's live edit history while the revision
exists, and with this capture after it is deleted. Length and sha256 are
computed over the live `diff` after `\r\n` is normalized to `\n`. The
newest #2292 revision ends with one extra trailing blank line that the
fence cannot show, so its fenced copy is one character shorter.

#### #2309, node `UCE_lAHORWAxaM8AAAABnfC8wM8AAAABTiiSUg`, 2026-12-11T13:08:57Z

Length 3701, sha256 `331da39b5bb20807526ed913b72b2b62b54246737a50618b013d1120d119395c`.

~~~~text
## Summary

Spec for issue #1744: when `/run-item` or `/run-items` ends under Fleet, send Fleet's structured agent report (state, blocker, options, recommendation, reason, links) filled from the terminal condition the run already names, keep the full report in a node-local file, and keep today's behavior when not under Fleet or when Fleet predates the structured form.

Spec: `docs/specs/developments/20261211094045_1744-structured-fleet-reports/1_1744-structured-fleet-reports_specs.md`

Refs #1744. Dependency lhpaul/dev-fleet#71 is closed (spec dev-fleet#73, plan dev-fleet#78, implementation dev-fleet#83 merged); the spec's "Fleet contract" section is taken from the merged dev-fleet sources.

## Alignment note

The operator approved this item on 2026-12-11 and asked for documented assumptions instead of a live alignment conversation. Assumptions A1–A8 are listed in the spec; none is a blocking product decision.

## Coverage Matrix

| Brief objective | Covered by |
| --- | --- |
| Structured report from Protocols 91 and 90 | Use Cases 1–3; BR-1, BR-2, BR-11, BR-13; AC1–AC3, AC11, AC13, AC15 |
| Terminal conditions map to state and blocker | Terminal condition mapping; BR-3–BR-5; AC2, AC4, AC14, AC16 |
| Full report kept on the node and referenced | BR-10; AC7; A4 |
| Degrade cleanly | Use Cases 4–5; BR-12, BR-14; AC8–AC10, AC12 |
| No cadence change | BR-2; Out of Scope (deferral: brief says so; no confirmation requested) |
| No Fleet-side change | Out of Scope (deferral: brief says so; no confirmation requested) |

## Document Quality Gate

- Brief coverage: Checked - all six brief objectives map to ACs or Out of Scope.
- Internal consistency: Checked - "under Fleet", "structured form available", "Fleet report", "full report" defined once in Terms and used consistently.
- Behavioral guarantees: Checked - detection (BR-1/AC13), plain words (BR-5/AC14), size, link, option, delivery-independence and no-secret (BR-11/AC15) rules each backed by a BR and an AC.
- Complex workflow decision-gate matrix: Checked - terminal condition mapping (inputs: named terminal condition or Protocol 90 batch result; outputs: state label, blocker, options) and the Fleet report outcome decision order; mirror surfaces named in the spec's Template-Fit section (Protocols 91 and 90 canonical; run-item, run-item-work, run-items commands, skills and orchestrator agents).
- Matrix coherence preflight: Checked - overlapping rows: none (one terminal condition per run, catch-all row last; in a batch, a recorded Protocol 90 batch result takes precedence over the runner's named condition, and an item with several pull requests takes the first operator-needing row in table order); missing states: catch-all "Any other stop"; precedence: decision order is first-match; malformed input: unknown conditions use the catch-all; stale vs current: the run's own final terminal condition governs; terminal vs waiting: every path ends in exactly one non-overlapping Fleet report outcome; batch outcomes map to rows with fixed count labels (re-audited after each internal and ready-loop cycle; size rule is now per-field limits plus the batch rule, verified arithmetically against Fleet's renderer and links block).
- Reviewer-risk categories: Checked - edge cases (refusal, missing command, older Fleet, batch), actors, testability, accidental implementation design (locations and detection mechanics deferred to the plan) reviewed.
- Placeholder cleanup: Checked - template placeholder grep returns no output.
- Not-applicable rationale: UX Rules and Design References removed - no UI; repository not opted in to the mockup framework.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
~~~~

#### #2309, node `UCE_lAHORWAxaM8AAAABnfC8wM8AAAABTibjSA`, 2026-12-11T13:03:19Z

Length 3609, sha256 `f03745168f0101e765b46eacbaf02833b4946c9f444cf6efa6d7a949a9964016`.

~~~~text
## Summary

Spec for issue #1744: when `/run-item` or `/run-items` ends under Fleet, send Fleet's structured agent report (state, blocker, options, recommendation, reason, links) filled from the terminal condition the run already names, keep the full report in a node-local file, and keep today's behavior when not under Fleet or when Fleet predates the structured form.

Spec: `docs/specs/developments/20261211094045_1744-structured-fleet-reports/1_1744-structured-fleet-reports_specs.md`

Refs #1744. Dependency lhpaul/dev-fleet#71 is closed (spec dev-fleet#73, plan dev-fleet#78, implementation dev-fleet#83 merged); the spec's "Fleet contract" section is taken from the merged dev-fleet sources.

## Alignment note

The operator approved this item on 2026-12-11 and asked for documented assumptions instead of a live alignment conversation. Assumptions A1–A8 are listed in the spec; none is a blocking product decision.

## Coverage Matrix

| Brief objective | Covered by |
| --- | --- |
| Structured report from Protocols 91 and 90 | Use Cases 1–3; BR-1, BR-2, BR-11, BR-13; AC1–AC3, AC11, AC13, AC15 |
| Terminal conditions map to state and blocker | Terminal condition mapping; BR-3–BR-5; AC2, AC4, AC14, AC16 |
| Full report kept on the node and referenced | BR-10; AC7; A4 |
| Degrade cleanly | Use Cases 4–5; BR-12, BR-14; AC8–AC10, AC12 |
| No cadence change | BR-2; Out of Scope (deferral: brief says so; no confirmation requested) |
| No Fleet-side change | Out of Scope (deferral: brief says so; no confirmation requested) |

## Document Quality Gate

- Brief coverage: Checked - all six brief objectives map to ACs or Out of Scope.
- Internal consistency: Checked - "under Fleet", "structured form available", "Fleet report", "full report" defined once in Terms and used consistently.
- Behavioral guarantees: Checked - detection (BR-1/AC13), plain words (BR-5/AC14), size, link, option, delivery-independence and no-secret (BR-11/AC15) rules each backed by a BR and an AC.
- Complex workflow decision-gate matrix: Checked - terminal condition mapping (inputs: named terminal condition or Protocol 90 batch result; outputs: state label, blocker, options) and the Fleet report outcome decision order; mirror surfaces named in the spec's Template-Fit section (Protocols 91 and 90 canonical; run-item, run-item-work, run-items commands, skills and orchestrator agents).
- Matrix coherence preflight: Checked - overlapping rows: none (one terminal condition per run, catch-all row last; in a batch, a recorded Protocol 90 batch result takes precedence over the runner's named condition); missing states: catch-all "Any other stop"; precedence: decision order is first-match; malformed input: unknown conditions use the catch-all; stale vs current: the run's own final terminal condition governs; terminal vs waiting: every path ends in exactly one non-overlapping Fleet report outcome; batch outcomes map to rows with fixed count labels (re-audited after each internal and ready-loop cycle; size rule is now per-field limits plus the batch rule, verified arithmetically against Fleet's renderer and links block).
- Reviewer-risk categories: Checked - edge cases (refusal, missing command, older Fleet, batch), actors, testability, accidental implementation design (locations and detection mechanics deferred to the plan) reviewed.
- Placeholder cleanup: Checked - template placeholder grep returns no output.
- Not-applicable rationale: UX Rules and Design References removed - no UI; repository not opted in to the mockup framework.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
~~~~

#### #2292, node `UCE_lAHORWAxaM8AAAABm2KwlM8AAAABS1Eq5Q`, 2026-12-09T17:41:32Z

Length 4831, sha256 `42364a393920a2dfc50a92d8df86856662a415cff4798fb6022c8eb6af866b18`.

~~~~text
## Summary

Fast Track fix for #2284. COUNT001 in `scripts/lint/markdown-heuristic-lint.py` compares a count phrase with the number of top-level list items in the next 30 lines. In `CHANGELOG.md`, every entry is itself a top-level list item, so a phrase in an entry's prose ("expand to 134 rules …") was compared against however many entries happened to follow it. That number has nothing to do with the sentence.

LH chose the narrowest of the issue's three options: COUNT001 no longer runs on `CHANGELOG.md` or on fragments under a `changelog.d/` directory.

- `_is_changelog_path()` matches a basename of exactly `CHANGELOG.md`, or a parent directory named exactly `changelog.d` (a lookalike such as `notchangelog.d/` does not match).
- `lint_file()` skips `check_count001` for those paths. GLOB001 still runs on them.
- Specs, plans and other documents are checked as before; the count logic itself is unchanged.
- The existing `<!-- markdown-heuristic-disable COUNT001 -->` suppressions in `CHANGELOG.md` are left in place: that file is assembled by Prepare Release and is out of scope.

Closes #2284

## Test plan

- `test-markdown-heuristic-lint.sh`: 14/14 pass (9 existing + 5 new), on bash 3.2 too. The new cases are:
  - (a) `CHANGELOG.md` entry with "134 rules" followed by 2 other entries: no finding.
  - (b) The same in `changelog.d/2284.fixed.example.md`: no finding.
  - Control for (a): the same content at a spec path still fails with `stated '134 rules' but found 2 items`, so the skip is bound to the path and not the content.
  - (c) A spec with "three acceptance criteria" over a 2-item list still fails.
  - A lookalike directory `notchangelog.d/` is still checked.
- **Planted proof:** with this branch's test file and the `origin/develop` linter, (a) and (b) fail (exit 1, a COUNT001 finding), and the other 12 pass. With this branch's linter, all 14 pass.
- Repo-wide run with the CI file set (`docs/specs/developments`, `docs/testing/workflow`, `docs/workflow`, `changelog.d`, `CHANGELOG.md`): 0 findings, both before and after.
- `select-test-suites.sh` selected 4 suites (`test-changelog-fragments`, `test-check-sync-manifest-coverage`, `test-markdown-heuristic-lint`, `test-step7a-surface-consistency`): all pass.
- `shellcheck --severity=warning` on the test: clean. `workflow-shell-guard-lint.py` and `workflow-shell-snippet-lint.py --base-ref origin/develop`: 0 findings.
- `changelog-fragments.sh validate`, `markdownlint-cli2` and `markdown-heuristic-lint.py` on the fragment: clean.

## Planted proof (input level, both directions, the changed check)

The changed check is the COUNT001 dispatch in `lint_file()` (`scripts/lint/markdown-heuristic-lint.py:399-400`). Each input is a real repository file, linted at its real relative path (so the path rule applies), with the `origin/develop` linter and with this branch's linter. **Present** means the count-phrase violation is in the input. **Removed** means the same file without it.

| Input (real file, planted line) | Violation | origin/develop: present / removed | This branch: present / removed |
| --- | --- | --- | --- |
| A. `CHANGELOG.md:3098` (#302 entry) with its existing `<!-- markdown-heuristic-disable COUNT001 -->` removed | entry prose read as a list header | **exit 1, COUNT001 at line 3098** / exit 0 | exit 0 / exit 0 |
| B. `changelog.d/2284.fixed.count001-skip-changelog.md:1`, with an entry "expands to 134 rules" planted above the real entry | "134 rules" against 1 following entry | **exit 1, COUNT001 at line 1** / exit 0 | exit 0 / exit 0 |
| C. `docs/specs/developments/20260518120000_656-agents-add-to-project-board/1_agents-add-to-project-board_specs.md:160`, with "three acceptance criteria:" planted above a 2-item list | real spec mismatch | **exit 1, COUNT001 at line 160** / exit 0 | **exit 1, COUNT001 at line 160** / exit 0 |

A and B: on develop, COUNT001 fires on changelog entry prose (the #2284 bug); on this branch it does not, and removing the violation gives exit 0 on both. C: outside the changelog paths the check is unchanged. It fails on both linters when the violation is present and passes on both once it is removed. The planted inputs were built in a scratch copy and are not committed.

## Self-review log

- Coverage: the issue's first suggested fix (skip COUNT001 in `CHANGELOG.md` and `changelog.d/`), plus all three tests from the brief.
- Files: the linter, its test and the changelog fragment (3). `scripts/lint/README.md` still describes COUNT001 correctly in general terms. The exclusion is documented in the linter's module docstring, so the change stays within the Fast Track three-file limit.
- No file owned by in-flight #2276 is touched.

## CHANGELOG fragment

`changelog.d/2284.fixed.count001-skip-changelog.md`

🤖 Generated with [Claude Code](https://claude.com/claude-code)
~~~~

#### #2292, node `UCE_lAHORWAxaM8AAAABm2KwlM8AAAABS1Eq4w`, 2026-12-09T17:38:06Z

Length 3124, sha256 `2f74cfb3ba2d79abdbb7cae06a1b8de72749ac79019ddaa9fa77e6f69ee5289f`.

~~~~text
## Summary

Fast Track fix for #2284. COUNT001 in `scripts/lint/markdown-heuristic-lint.py` compares a count phrase with the number of top-level list items in the next 30 lines. In `CHANGELOG.md`, every entry is itself a top-level list item, so a phrase in an entry's prose ("expand to 134 rules …") was compared against however many entries happened to follow it. That number has nothing to do with the sentence.

LH chose the narrowest of the issue's three options: COUNT001 no longer runs on `CHANGELOG.md` or on fragments under a `changelog.d/` directory.

- `_is_changelog_path()` matches a basename of exactly `CHANGELOG.md`, or a parent directory named exactly `changelog.d` (a lookalike such as `notchangelog.d/` does not match).
- `lint_file()` skips `check_count001` for those paths. GLOB001 still runs on them.
- Specs, plans and other documents are checked as before; the count logic itself is unchanged.
- The existing `<!-- markdown-heuristic-disable COUNT001 -->` suppressions in `CHANGELOG.md` are left in place: that file is assembled by Prepare Release and is out of scope.

Closes #2284

## Test plan

- `test-markdown-heuristic-lint.sh`: 14/14 pass (9 existing + 5 new), on bash 3.2 too. The new cases are:
  - (a) `CHANGELOG.md` entry with "134 rules" followed by 2 other entries: no finding.
  - (b) The same in `changelog.d/2284.fixed.example.md`: no finding.
  - Control for (a): the same content at a spec path still fails with `stated '134 rules' but found 2 items`, so the skip is bound to the path and not the content.
  - (c) A spec with "three acceptance criteria" over a 2-item list still fails.
  - A lookalike directory `notchangelog.d/` is still checked.
- **Planted proof:** with this branch's test file and the `origin/develop` linter, (a) and (b) fail (exit 1, a COUNT001 finding), and the other 12 pass. With this branch's linter, all 14 pass.
- Repo-wide run with the CI file set (`docs/specs/developments`, `docs/testing/workflow`, `docs/workflow`, `changelog.d`, `CHANGELOG.md`): 0 findings, both before and after.
- `select-test-suites.sh` selected 4 suites (`test-changelog-fragments`, `test-check-sync-manifest-coverage`, `test-markdown-heuristic-lint`, `test-step7a-surface-consistency`): all pass.
- `shellcheck --severity=warning` on the test: clean. `workflow-shell-guard-lint.py` and `workflow-shell-snippet-lint.py --base-ref origin/develop`: 0 findings.
- `changelog-fragments.sh validate`, `markdownlint-cli2` and `markdown-heuristic-lint.py` on the fragment: clean.

## Self-review log

- Coverage: the issue's first suggested fix (skip COUNT001 in `CHANGELOG.md` and `changelog.d/`), plus all three tests from the brief.
- Files: the linter, its test and the changelog fragment (3). `scripts/lint/README.md` still describes COUNT001 correctly in general terms. The exclusion is documented in the linter's module docstring, so the change stays within the Fast Track three-file limit.
- No file owned by in-flight #2276 is touched.

## CHANGELOG fragment

`changelog.d/2284.fixed.count001-skip-changelog.md`

🤖 Generated with [Claude Code](https://claude.com/claude-code)
~~~~

#### #2314, node `UCE_lAHORWAxaM8AAAABnjp7Ps8AAAABTnHaEQ`, 2026-12-11T17:03:23Z

Length 4095, sha256 `c55103397ce772cb79910d450323f7a9879a7cb668011b215778b67766fbf75c`.

~~~~text
## Summary

Implementation plan for #1813: swap-time guidance for expensive reviewers. The spec is merged in #2313.

- Plan: `docs/specs/developments/20261211133549_1813-expensive-reviewer-swap-docs/2_1813-expensive-reviewer-swap-docs_implementation-plan.md`
- Smoke runbook: `docs/testing/workflow/1813-expensive-reviewer-swap-docs.smoke-test.md`

The approach adds one `### Swapping a reviewer platform` subsection to `provider-contingency-runner-failover.md`, under Failure mode 1, covering:

- where the change takes effect (base-branch shared config plus local overrides);
- the `local-ai-reviewer` precondition;
- the `expensive_gate_local_reviewer_not_configured` escalation;
- the three ways out;
- the separate deferral case;
- links to the normative contract in Protocol 93 and the two integration guides.

It also adds a stale-wording search and one changelog fragment. There are no script, configuration or protocol changes. Complexity: S.

Template-fit check (Step 0): passed. This is generic workflow documentation and not tied to any stack.

Alignment: there was no human at the terminal, so the plan comes from the merged spec plus plan-time repository evidence (Verification Log). No technical question is open.

## Document Quality Gate

- Spec/brief coverage: Checked - AC1-AC7 each map to a Layer-by-Layer item and a smoke runbook step. Spec deferrals D1/D2 stay out of scope.
- Implementation-order consistency: Checked - file paths, the subsection title, the fragment name and the link targets agree across sections.
- Verification support: Checked - the platform list, the fail-fast reason, the config source, link anchors (verified by heading greps, because markdownlint link rules are disabled in this repository), both stale-wording searches (identifier and prose form) and the #2276 adjacency are each backed by a Verification Log command at `b598ce81`.
- Behavioral guarantees: Not applicable - the plan documents existing behavior and introduces no guarantee of its own.
- Complex workflow decision-gate matrix: Not applicable - the plan documents the existing expensive-reviewer gate without changing its inputs, outcomes or next actions. #2218 carries that gate's matrix.
- Matrix coherence preflight: Not applicable - no stateful contract in the plan or spec.
- Parser/API/concurrency checklist: Not applicable - prose-only deliverable with no parser, API surface or concurrency.
- CHANGELOG literal format: Checked - the fragment literal uses `- **Bold Title** (#1813): ...` and a valid `changed` kind.
- Cross-cutting operational assumption check: Checked - three rows `Verified` (gate behavior, expensive platform set, approved base). No open PR touches the gate script, Protocol 93, the two integration guides or the playbook.
- Not-applicable rationale: Design Mapping, Seed Data and Code Samples were removed because the repository is not opted in to design references and the change is documentation only.

### Plan authoring rigor — per-rule outcome record

Plan revision: `d740d8b4`

| Rule | Outcome | Rationale / first external inspection finding |
| --- | --- | --- |
| Rule 1 | Not applicable | No design depends on sampling external free-text output; the printed reason is a fixed script literal. |
| Rule 2 | Satisfied | Protocol 93 stays the single normative gate statement. The new subsection gives operator actions and links to it. |
| Rule 3 | Satisfied | Two counts (one `EXPENSIVE_REVIEWER_PLATFORMS` definition; three documents defining the fail-fast behavior) have derivation commands, revision `b598ce81` and counted population in the plan's Factual claim evidence. |
| Rule 4 | Satisfied | Absence of swap guidance and of stale wording is backed by recorded searches (terms, places, revision `b598ce81`). |
| Rule 5 | Not applicable | No contract or call site changes, so there are no consumers to enumerate. |
| Rule 6 | Satisfied | The conditional AC7 edit names its scope (`## Platform Configuration`) and its discharge point (Implementation Order step 3). |

Refs #1813

🤖 Generated with [Claude Code](https://claude.com/claude-code)
~~~~

#### #2314, node `UCE_lAHORWAxaM8AAAABnjp7Ps8AAAABTnDJGw`, 2026-12-11T17:00:03Z

Length 3934, sha256 `c5db79e89626114fc9d20e5792bc2b977eabed98a9f4854692caf69377712b6c`.

~~~~text
## Summary

Implementation plan for #1813: swap-time guidance for expensive reviewers. The spec is merged in #2313.

- Plan: `docs/specs/developments/20261211133549_1813-expensive-reviewer-swap-docs/2_1813-expensive-reviewer-swap-docs_implementation-plan.md`
- Smoke runbook: `docs/testing/workflow/1813-expensive-reviewer-swap-docs.smoke-test.md`

The approach adds one `### Swapping a reviewer platform` subsection to `provider-contingency-runner-failover.md`, under Failure mode 1, covering:

- where the change takes effect (base-branch shared config plus local overrides);
- the `local-ai-reviewer` precondition;
- the `expensive_gate_local_reviewer_not_configured` escalation;
- the three ways out;
- the separate deferral case;
- links to the normative contract in Protocol 93 and the two integration guides.

It also adds a stale-wording search and one changelog fragment. There are no script, configuration or protocol changes. Complexity: S.

Template-fit check (Step 0): passed. This is generic workflow documentation and not tied to any stack.

Alignment: there was no human at the terminal, so the plan comes from the merged spec plus plan-time repository evidence (Verification Log). No technical question is open.

## Document Quality Gate

- Spec/brief coverage: Checked - AC1-AC7 each map to a Layer-by-Layer item and a smoke runbook step. Spec deferrals D1/D2 stay out of scope.
- Implementation-order consistency: Checked - file paths, the subsection title, the fragment name and the link targets agree across sections.
- Verification support: Checked - the platform list, the fail-fast reason, the config source, link anchors (verified by heading greps, because markdownlint link rules are disabled in this repository), both stale-wording searches (identifier and prose form) and the #2276 adjacency are each backed by a Verification Log command at `b598ce81`.
- Behavioral guarantees: Not applicable - the plan documents existing behavior and introduces no guarantee of its own.
- Complex workflow decision-gate matrix: Not applicable - the plan documents the existing expensive-reviewer gate without changing its inputs, outcomes or next actions. #2218 carries that gate's matrix.
- Matrix coherence preflight: Not applicable - no stateful contract in the plan or spec.
- Parser/API/concurrency checklist: Not applicable - prose-only deliverable with no parser, API surface or concurrency.
- CHANGELOG literal format: Checked - the fragment literal uses `- **Bold Title** (#1813): ...` and a valid `changed` kind.
- Cross-cutting operational assumption check: Checked - three rows `Verified` (gate behavior, expensive platform set, approved base). No open PR touches the gate script, Protocol 93, the two integration guides or the playbook.
- Not-applicable rationale: Design Mapping, Seed Data and Code Samples were removed because the repository is not opted in to design references and the change is documentation only.

### Plan authoring rigor — per-rule outcome record

Plan revision: `859caa18`

| Rule | Outcome | Rationale / first external inspection finding |
| --- | --- | --- |
| Rule 1 | Not applicable | No design depends on sampling external free-text output; the printed reason is a fixed script literal. |
| Rule 2 | Satisfied | Protocol 93 stays the single normative gate statement. The new subsection gives operator actions and links to it. |
| Rule 3 | Not applicable | The plan states no counts of codebase artifacts. |
| Rule 4 | Satisfied | Absence of swap guidance and of stale wording is backed by recorded searches (terms, places, revision `b598ce81`). |
| Rule 5 | Not applicable | No contract or call site changes, so there are no consumers to enumerate. |
| Rule 6 | Satisfied | The conditional AC7 edit names its scope (`## Platform Configuration`) and its discharge point (Implementation Order step 3). |

Refs #1813

🤖 Generated with [Claude Code](https://claude.com/claude-code)
~~~~

### Supplementary screen (metadata, not counted)

This screen is supplementary metadata and is not part of the counted
sample; Rule 1 durability rests on the counted occurrences above.

Producer: GitHub GraphQL API, `pullRequest.userContentEdits`, repository
`lhpaul/ai-dev-framework-template`, captured 2026-12-11 with the V17 query
(newest five nodes per PR). Text is reduced to metadata for size only;
the content is not protected.

Each capture keeps the output's relevant shape:

- its length and line count;
- the first 16 hex digits of the sha256 of the text after `\r\n` is
  normalized to `\n`;
- its first non-blank line;
- every Markdown heading line, in order (the heading outline);
- its last non-blank line.

The first and last lines are truncated to 60 characters, marked with `…`
where cut. A complete body, which this design relies on, runs from the PR
body's first line through its closing footer line. A patch would show
diff markers or a fragment instead. A reader can re-check a node that
still exists by hashing its live `diff` the same way.

In every row:

- the `diff` is non-null;
- the `diff` is a full body, from the body's first line to its footer;
- each node is older than the row above it for the same PR.

The newest node of each PR equalled that PR's body at capture time: the
body's sha256 prefix, hashed the same way, equals the newest row's
`sha256 (16)` value for every PR.

| PR | Revisions | Node id | editedAt | Length | Lines | sha256 (16) | First line | Heading outline | Last line |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| #2318 | 22 | `UCE_lAHORWAxaM8AAAABnn3HNc8AAAABTsZy-A` | 2026-12-11T21:50:37Z | 6543 | 63 | `e9bbf4196cfd437e` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2318 |  | `UCE_lAHORWAxaM8AAAABnn3HNc8AAAABTsYKAQ` | 2026-12-11T21:49:04Z | 6543 | 63 | `d383f5fda00bec76` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2318 |  | `UCE_lAHORWAxaM8AAAABnn3HNc8AAAABTsWNJA` | 2026-12-11T21:47:15Z | 6543 | 63 | `5a58bf9e65bfed08` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2318 |  | `UCE_lAHORWAxaM8AAAABnn3HNc8AAAABTsUfOQ` | 2026-12-11T21:45:39Z | 6543 | 63 | `31e4e0db73af101d` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2318 |  | `UCE_lAHORWAxaM8AAAABnn3HNc8AAAABTsRc0w` | 2026-12-11T21:42:57Z | 6543 | 63 | `89e49389e866bece` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2317 | 2 | `UCE_lAHORWAxaM8AAAABnnlQfs8AAAABTrQg9g` | 2026-12-11T20:45:32Z | 5243 | 57 | `a06ca854ee64231b` | ## Summary | ## Summary · ## Coverage Matrix (summary) · ## Document Quality Gate | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2317 |  | `UCE_lAHORWAxaM8AAAABnnlQfs8AAAABTrQg8g` | 2026-12-11T20:42:58Z | 5137 | 57 | `997134e6eb5bbe2d` | ## Summary | ## Summary · ## Coverage Matrix (summary) · ## Document Quality Gate | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2314 | 4 | `UCE_lAHORWAxaM8AAAABnjp7Ps8AAAABTnHaEQ` | 2026-12-11T17:03:23Z | 4095 | 52 | `c55103397ce772cb` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2314 |  | `UCE_lAHORWAxaM8AAAABnjp7Ps8AAAABTnDJGw` | 2026-12-11T17:00:03Z | 3934 | 52 | `c5db79e89626114f` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2314 |  | `UCE_lAHORWAxaM8AAAABnjp7Ps8AAAABTm971w` | 2026-12-11T16:55:50Z | 3934 | 52 | `0a617591a562aa5f` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2314 |  | `UCE_lAHORWAxaM8AAAABnjp7Ps8AAAABTm971A` | 2026-12-11T16:52:27Z | 3810 | 52 | `944ce41b35a9977b` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2311 | 3 | `UCE_lAHORWAxaM8AAAABnhmoz88AAAABTlzoVA` | 2026-12-11T15:57:55Z | 12511 | 109 | `1b49588687e6b06c` | ## Summary | ## Summary · ## Scope extension (outside the plan) · ## Test plan and evidence (at `28f29043`) · ### Planted proofs for the parity suite (P10, input level) · ### Located planted proofs (re-run at `db6ad7fa`) · ### Step 7 fix · ## Complex workflow decision-gate matrix (consistency matrix) · ## Pre-Submission Self-Review · ## CHANGELOG fragment preview | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2311 |  | `UCE_lAHORWAxaM8AAAABnhmoz88AAAABTkyGGw` | 2026-12-11T15:07:30Z | 8880 | 74 | `29f8f17712adc5f0` | ## Summary | ## Summary · ## Scope extension (outside the plan) · ## Test plan and evidence (at `28f29043`) · ### Planted proofs for the parity suite (P10, input level) · ### Located planted proofs (re-run at `db6ad7fa`) · ### Step 7 fix · ## Pre-Submission Self-Review · ## CHANGELOG fragment preview | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2311 |  | `UCE_lAHORWAxaM8AAAABnhmoz88AAAABTkyGFA` | 2026-12-11T15:02:37Z | 7249 | 58 | `2f69e8fe9bf1fbef` | ## Summary | ## Summary · ## Scope extension (outside the plan) · ## Test plan and evidence (at `28f29043`) · ### Planted proofs for the parity suite (P10, input level) · ## Pre-Submission Self-Review · ## CHANGELOG fragment preview | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2310 | 16 | `UCE_lAHORWAxaM8AAAABngFzTM8AAAABTkEOUg` | 2026-12-11T14:31:47Z | 9148 | 61 | `e47b08664b958e18` | ## Summary | ## Summary · ### Approach · ### Key risks · ### Cross-Cutting Operational Assumption Check · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2310 |  | `UCE_lAHORWAxaM8AAAABngFzTM8AAAABTkDS9Q` | 2026-12-11T14:31:03Z | 9148 | 61 | `f24477ac5cfb97c2` | ## Summary | ## Summary · ### Approach · ### Key risks · ### Cross-Cutting Operational Assumption Check · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2310 |  | `UCE_lAHORWAxaM8AAAABngFzTM8AAAABTj_dGA` | 2026-12-11T14:27:55Z | 9064 | 61 | `1397c1405361fb0d` | ## Summary | ## Summary · ### Approach · ### Key risks · ### Cross-Cutting Operational Assumption Check · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2310 |  | `UCE_lAHORWAxaM8AAAABngFzTM8AAAABTj96yQ` | 2026-12-11T14:26:39Z | 9015 | 61 | `5b6cde7b1b92a6e9` | ## Summary | ## Summary · ### Approach · ### Key risks · ### Cross-Cutting Operational Assumption Check · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2310 |  | `UCE_lAHORWAxaM8AAAABngFzTM8AAAABTj5aig` | 2026-12-11T14:23:02Z | 8915 | 61 | `72f521be47e5d5d5` | ## Summary | ## Summary · ### Approach · ### Key risks · ### Cross-Cutting Operational Assumption Check · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2309 | 7 | `UCE_lAHORWAxaM8AAAABnfC8wM8AAAABTiiSUg` | 2026-12-11T13:08:57Z | 3701 | 36 | `331da39b5bb20807` | ## Summary | ## Summary · ## Alignment note · ## Coverage Matrix · ## Document Quality Gate | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2309 |  | `UCE_lAHORWAxaM8AAAABnfC8wM8AAAABTibjSA` | 2026-12-11T13:03:19Z | 3609 | 36 | `f03745168f0101e7` | ## Summary | ## Summary · ## Alignment note · ## Coverage Matrix · ## Document Quality Gate | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2309 |  | `UCE_lAHORWAxaM8AAAABnfC8wM8AAAABTiYMAA` | 2026-12-11T13:00:25Z | 3653 | 36 | `3e071f3e5932f6fb` | ## Summary | ## Summary · ## Alignment note · ## Coverage Matrix · ## Document Quality Gate | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2309 |  | `UCE_lAHORWAxaM8AAAABnfC8wM8AAAABTiSvDg` | 2026-12-11T12:55:23Z | 3486 | 36 | `b1477fcec191e51d` | ## Summary | ## Summary · ## Alignment note · ## Coverage Matrix · ## Document Quality Gate | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2309 |  | `UCE_lAHORWAxaM8AAAABnfC8wM8AAAABTiLdyg` | 2026-12-11T12:48:53Z | 3296 | 36 | `cb5ed29971e0c82b` | ## Summary | ## Summary · ## Alignment note · ## Coverage Matrix · ## Document Quality Gate | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2307 | 3 | `UCE_lAHORWAxaM8AAAABndJp1s8AAAABTgY2nA` | 2026-12-11T11:05:18Z | 21911 | 195 | `22e13a9fe9dd8eee` | ## Summary | ## Summary · ## Changes · ## Live validation · ## Carried-over nits · ## Planted proofs · ## Test results · ## Deviations · ## Pre-Submission Self-Review Pass · ### Complex workflow decision-gate matrix · ## Not changed | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2307 |  | `UCE_lAHORWAxaM8AAAABndJp1s8AAAABTgMhCg` | 2026-12-11T10:53:26Z | 18835 | 160 | `6276d00aa498c33d` | ## Summary | ## Summary · ## Changes · ## Carried-over nits · ## Planted proofs · ## Test results · ## Deviations · ## Pre-Submission Self-Review Pass · ### Complex workflow decision-gate matrix · ## Not changed | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2307 |  | `UCE_lAHORWAxaM8AAAABndJp1s8AAAABTgMhCA` | 2026-12-11T10:47:58Z | 18829 | 160 | `be0d6ffe0d00e886` | ## Summary | ## Summary · ## Changes · ## Carried-over nits · ## Planted proofs · ## Test results · ## Deviations · ## Pre-Submission Self-Review Pass · ### Complex workflow decision-gate matrix · ## Not changed | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2306 | 9 | `UCE_lAHORWAxaM8AAAABncs_Tc8AAAABTiiywA` | 2026-12-11T13:09:25Z | 9922 | 54 | `3707efb514d86c3c` | ## Summary | ## Summary · ## Consistency matrix (complex workflow decision gate) · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2306 |  | `UCE_lAHORWAxaM8AAAABncs_Tc8AAAABTh6zAQ` | 2026-12-11T12:33:54Z | 9774 | 54 | `637c7e07b558bb85` | ## Summary | ## Summary · ## Consistency matrix (complex workflow decision gate) · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2306 |  | `UCE_lAHORWAxaM8AAAABncs_Tc8AAAABThmDLA` | 2026-12-11T12:14:58Z | 9625 | 54 | `ed3d2075485052bc` | ## Summary | ## Summary · ## Consistency matrix (complex workflow decision gate) · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2306 |  | `UCE_lAHORWAxaM8AAAABncs_Tc8AAAABTf9zgA` | 2026-12-11T10:40:02Z | 9481 | 54 | `d70441f85fe5ea17` | ## Summary | ## Summary · ## Consistency matrix (complex workflow decision gate) · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2306 |  | `UCE_lAHORWAxaM8AAAABncs_Tc8AAAABTf7gfw` | 2026-12-11T10:37:58Z | 9287 | 54 | `45dd4d350943725b` | ## Summary | ## Summary · ## Consistency matrix (complex workflow decision gate) · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2305 | 6 | `UCE_lAHORWAxaM8AAAABnRJH8c8AAAABTTdEFQ` | 2026-12-10T21:15:00Z | 8542 | 59 | `23e12b89a8339c5b` | ## Summary | ## Summary · ## Decisions for review · ## Coverage Matrix (brief objectives) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2305 |  | `UCE_lAHORWAxaM8AAAABnRJH8c8AAAABTTT3Mg` | 2026-12-10T21:07:54Z | 8278 | 59 | `4af1d81d6e8b4d77` | ## Summary | ## Summary · ## Decisions for review · ## Coverage Matrix (brief objectives) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2305 |  | `UCE_lAHORWAxaM8AAAABnRJH8c8AAAABTTRMVQ` | 2026-12-10T21:05:51Z | 8167 | 59 | `ed9f8daefc2b03ea` | ## Summary | ## Summary · ## Decisions for review · ## Coverage Matrix (brief objectives) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2305 |  | `UCE_lAHORWAxaM8AAAABnRJH8c8AAAABTTNldg` | 2026-12-10T21:03:09Z | 7730 | 57 | `9dca28616274ba6c` | ## Summary | ## Summary · ## Decisions for review · ## Coverage Matrix (brief objectives) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2305 |  | `UCE_lAHORWAxaM8AAAABnRJH8c8AAAABTS-CIg` | 2026-12-10T20:50:53Z | 7109 | 57 | `cf038394cd294bc0` | ## Summary | ## Summary · ## Decisions for review · ## Coverage Matrix (brief objectives) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2304 | 2 | `UCE_lAHORWAxaM8AAAABnPRgWM8AAAABTRAu_Q` | 2026-12-10T19:13:53Z | 20966 | 191 | `9e28da29e5c425e5` | ## Summary | ## Summary · ## What changed, by plan layer · ## Implementation-start Operational Assumption Check · ## Test evidence · ## Planted fail-before / pass-after proofs (P14, AC11, `REVIEW.md` planted-violation proof) · ## Residual surface sweep (BR14, plan residual verification strategy) · ## Documentation updates · ## Complex workflow decision-gate matrix · ## Script-accuracy self-check · ## Pre-submission self-review · ## Deviations from the plan · ## CHANGELOG fragment preview | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2304 |  | `UCE_lAHORWAxaM8AAAABnPRgWM8AAAABTRAu-g` | 2026-12-10T19:06:17Z | 18175 | 170 | `2f079a114dd5ec5a` | ## Summary | ## Summary · ## What changed, by plan layer · ## Implementation-start Operational Assumption Check · ## Test evidence · ## Planted fail-before / pass-after proofs (P14, AC11, `REVIEW.md` planted-violation proof) · ## Residual surface sweep (BR14, plan residual verification strategy) · ## Documentation updates · ## Complex workflow decision-gate matrix · ## Script-accuracy self-check · ## Pre-submission self-review · ## Deviations from the plan · ## CHANGELOG fragment preview | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2303 | 34 | `UCE_lAHORWAxaM8AAAABnN7c6c8AAAABTSnYvQ` | 2026-12-10T20:33:01Z | 21402 | 46 | `8c1d6af1ab375410` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2303 |  | `UCE_lAHORWAxaM8AAAABnN7c6c8AAAABTSkiLg` | 2026-12-10T20:30:49Z | 20991 | 46 | `8875be3d5b98eae7` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2303 |  | `UCE_lAHORWAxaM8AAAABnN7c6c8AAAABTShc1g` | 2026-12-10T20:28:23Z | 20422 | 46 | `6e279b7403f30cee` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2303 |  | `UCE_lAHORWAxaM8AAAABnN7c6c8AAAABTSW9gw` | 2026-12-10T20:20:10Z | 19777 | 46 | `2eed919ee831219a` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2303 |  | `UCE_lAHORWAxaM8AAAABnN7c6c8AAAABTSUDsQ` | 2026-12-10T20:17:55Z | 19379 | 46 | `10d93b80421ec6d3` | ## Summary | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2302 | 3 | `UCE_lAHORWAxaM8AAAABnMsE2M8AAAABTOKD5w` | 2026-12-10T16:54:28Z | 8932 | 60 | `7701984bbaf04d96` | ## Summary | ## Summary · ## Key decisions · ## Coverage Matrix · ## Open Questions (non-blocking) · ## Document Quality Gate | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2302 |  | `UCE_lAHORWAxaM8AAAABnMsE2M8AAAABTOEb_A` | 2026-12-10T16:50:26Z | 7631 | 57 | `5bbf959d0be5239e` | ## Summary | ## Summary · ## Key decisions · ## Coverage Matrix · ## Open Questions (non-blocking) · ## Document Quality Gate | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2302 |  | `UCE_lAHORWAxaM8AAAABnMsE2M8AAAABTOEb9w` | 2026-12-10T16:44:22Z | 5525 | 52 | `fbd3f3a4ae3767e5` | ## Summary | ## Summary · ## Key decisions · ## Coverage Matrix · ## Open Questions (non-blocking) · ## Document Quality Gate | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2301 | 3 | `UCE_lAHORWAxaM8AAAABnLSHI88AAAABTNDFMg` | 2026-12-10T16:04:37Z | 5854 | 69 | `cab5844a402e79b5` | Closes #1809 | ## Problem · ## Change · ## Planted proof (input level, both directions) · ## Pre-Submission Self-Review — operational assumption re-verification · ## Verification · ## Self-review | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2301 |  | `UCE_lAHORWAxaM8AAAABnLSHI88AAAABTM_i1A` | 2026-12-10T16:02:18Z | 5854 | 69 | `b7e3d9ea82347ee8` | Closes #1809 | ## Problem · ## Change · ## Planted proof (input level, both directions) · ## Pre-Submission Self-Review — operational assumption re-verification · ## Verification · ## Self-review | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2301 |  | `UCE_lAHORWAxaM8AAAABnLSHI88AAAABTM_izw` | 2026-12-10T15:34:43Z | 4672 | 57 | `bd5f9b374dd1bc8d` | Closes #1809 | ## Problem · ## Change · ## Planted proof (input level, both directions) · ## Verification · ## Self-review | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2300 | 9 | `UCE_lAHORWAxaM8AAAABnLQKCc8AAAABTP8itw` | 2026-12-10T18:22:38Z | 8622 | 92 | `7daa2abd77ac9720` | ## Summary | ## Summary · ## Owner-requested refinements · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record · ## Decision-gate consistency matrix | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2300 |  | `UCE_lAHORWAxaM8AAAABnLQKCc8AAAABTN9IMw` | 2026-12-10T16:45:15Z | 8621 | 91 | `6def640415d02c0d` | ## Summary | ## Summary · ## Owner-requested refinements · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record · ## Decision-gate consistency matrix | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2300 |  | `UCE_lAHORWAxaM8AAAABnLQKCc8AAAABTNgAUw` | 2026-12-10T16:24:40Z | 8620 | 90 | `defa514b97e38d86` | ## Summary | ## Summary · ## Owner-requested refinements · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record · ## Decision-gate consistency matrix | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2300 |  | `UCE_lAHORWAxaM8AAAABnLQKCc8AAAABTNZufA` | 2026-12-10T16:20:17Z | 8619 | 89 | `c22ab1fa5e52c091` | ## Summary | ## Summary · ## Owner-requested refinements · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record · ## Decision-gate consistency matrix | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2300 |  | `UCE_lAHORWAxaM8AAAABnLQKCc8AAAABTNTO4A` | 2026-12-10T16:15:40Z | 8478 | 88 | `61f8fa3be4c67cd1` | ## Summary | ## Summary · ## Owner-requested refinements · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record · ## Decision-gate consistency matrix | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2298 | 7 | `UCE_lAHORWAxaM8AAAABnImXQ88AAAABTJ2YoQ` | 2026-12-10T13:39:20Z | 5699 | 49 | `679d46ffddcbb910` | Refs #1809 | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2298 |  | `UCE_lAHORWAxaM8AAAABnImXQ88AAAABTJx9XQ` | 2026-12-10T13:35:55Z | 5699 | 49 | `f96f6d7179af71cf` | Refs #1809 | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2298 |  | `UCE_lAHORWAxaM8AAAABnImXQ88AAAABTJuhLw` | 2026-12-10T13:33:17Z | 5699 | 49 | `93d82d426bd037bf` | Refs #1809 | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2298 |  | `UCE_lAHORWAxaM8AAAABnImXQ88AAAABTJq6pw` | 2026-12-10T13:30:33Z | 5699 | 49 | `309613c598439054` | Refs #1809 | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2298 |  | `UCE_lAHORWAxaM8AAAABnImXQ88AAAABTJmZIw` | 2026-12-10T13:27:03Z | 5601 | 49 | `0e407b3965c22389` | Refs #1809 | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2296 | 9 | `UCE_lAHORWAxaM8AAAABnHMKSc8AAAABTLMDeQ` | 2026-12-10T14:41:33Z | 8694 | 66 | `47ecb5f0f92a165b` | ## Summary | ## Summary · ## Decisions carried · ### Aprobada por Luis el 2026-12-10 · ## Open questions · ## Coverage Matrix (summary) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2296 |  | `UCE_lAHORWAxaM8AAAABnHMKSc8AAAABTLKzOw` | 2026-12-10T14:40:40Z | 8555 | 66 | `8f3e0aa30818c393` | ## Summary | ## Summary · ## Decisions carried · ### Aprobada por Luis el 2026-12-10 · ## Open questions · ## Coverage Matrix (summary) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2296 |  | `UCE_lAHORWAxaM8AAAABnHMKSc8AAAABTKbNuA` | 2026-12-10T14:06:58Z | 8525 | 66 | `123305b8e9e34dda` | ## Summary | ## Summary · ## Decisions carried · ### Human confirmation requested at spec review · ## Open questions · ## Coverage Matrix (summary) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2296 |  | `UCE_lAHORWAxaM8AAAABnHMKSc8AAAABTKZVxA` | 2026-12-10T14:05:37Z | 8185 | 66 | `78ffb937195f2ca1` | ## Summary | ## Summary · ## Decisions carried · ### Human confirmation requested at spec review · ## Open questions · ## Coverage Matrix (summary) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2296 |  | `UCE_lAHORWAxaM8AAAABnHMKSc8AAAABTISENQ` | 2026-12-10T12:19:37Z | 8094 | 66 | `3f189897e265fb39` | ## Summary | ## Summary · ## Decisions carried · ### Human confirmation requested at spec review · ## Open questions · ## Coverage Matrix (summary) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2294 | 6 | `UCE_lAHORWAxaM8AAAABm5VbbM8AAAABS5EDKA` | 2026-12-09T20:57:25Z | 7540 | 47 | `053d564d590117cc` | Implementation plan for #2276 (head-bound human waiver for a… | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2294 |  | `UCE_lAHORWAxaM8AAAABm5VbbM8AAAABS5AOlg` | 2026-12-09T20:54:26Z | 7540 | 47 | `6ea44ccdb59ed185` | Implementation plan for #2276 (head-bound human waiver for a… | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2294 |  | `UCE_lAHORWAxaM8AAAABm5VbbM8AAAABS44xqg` | 2026-12-09T20:48:38Z | 7163 | 47 | `460c4e73f1e7ef0f` | Implementation plan for #2276 (head-bound human waiver for a… | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2294 |  | `UCE_lAHORWAxaM8AAAABm5VbbM8AAAABS4yJsg` | 2026-12-09T20:43:22Z | 6773 | 47 | `08c3325fa44c656c` | Implementation plan for #2276 (head-bound human waiver for a… | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2294 |  | `UCE_lAHORWAxaM8AAAABm5VbbM8AAAABS4sEvQ` | 2026-12-09T20:38:31Z | 6773 | 47 | `0aa76eb4c73145e3` | Implementation plan for #2276 (head-bound human waiver for a… | ## Summary · ## Document Quality Gate · ### Plan authoring rigor — per-rule outcome record | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2292 | 2 | `UCE_lAHORWAxaM8AAAABm2KwlM8AAAABS1Eq5Q` | 2026-12-09T17:41:32Z | 4831 | 52 | `42364a393920a2df` | ## Summary | ## Summary · ## Test plan · ## Planted proof (input level, both directions, the changed check) · ## Self-review log · ## CHANGELOG fragment | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2292 |  | `UCE_lAHORWAxaM8AAAABm2KwlM8AAAABS1Eq4w` | 2026-12-09T17:38:06Z | 3124 | 39 | `2f74cfb3ba2d79ab` | ## Summary | ## Summary · ## Test plan · ## Self-review log · ## CHANGELOG fragment | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2291 | 4 | `UCE_lAHORWAxaM8AAAABm18A_88AAAABS08D6g` | 2026-12-09T17:34:53Z | 5921 | 67 | `13ef73d5126710e9` | ## Summary | ## Summary · ## Decisions carried · ## Open questions · ## Coverage Matrix (summary) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2291 |  | `UCE_lAHORWAxaM8AAAABm18A_88AAAABS04djw` | 2026-12-09T17:32:17Z | 5815 | 66 | `6496506fd92e6b9c` | ## Summary | ## Summary · ## Decisions carried · ## Open questions · ## Coverage Matrix (summary) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2291 |  | `UCE_lAHORWAxaM8AAAABm18A_88AAAABS00cXQ` | 2026-12-09T17:29:15Z | 5563 | 65 | `458ff752d92e15d4` | ## Summary | ## Summary · ## Decisions carried · ## Open questions · ## Coverage Matrix (summary) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2291 |  | `UCE_lAHORWAxaM8AAAABm18A_88AAAABS00cWg` | 2026-12-09T17:25:44Z | 4968 | 64 | `feba12042b6a0355` | ## Summary | ## Summary · ## Decisions carried · ## Open questions · ## Coverage Matrix (summary) · ## Document Quality Gate · ## Checks run locally | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2288 | 3 | `UCE_lAHORWAxaM8AAAABmuwLYc8AAAABStpgGg` | 2026-12-09T11:49:50Z | 5940 | 69 | `114eae0065bb30dd` | ## Summary | ## Summary · ## Test plan · ## Planted proof (input level, both directions, every changed check) · ### Guard-level proof (`workflow-branch-push-guard.sh`, real guard end to end) · ## Self-review log · ## CHANGELOG fragment | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2288 |  | `UCE_lAHORWAxaM8AAAABmuwLYc8AAAABStUgvQ` | 2026-12-09T11:31:21Z | 4359 | 53 | `c5ee30ef0194f14f` | ## Summary | ## Summary · ## Test plan · ## Planted proof (input level, both directions, every changed check) · ## Self-review log · ## CHANGELOG fragment | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2288 |  | `UCE_lAHORWAxaM8AAAABmuwLYc8AAAABStUgtw` | 2026-12-09T11:25:35Z | 2417 | 33 | `bde9f27aedc40420` | ## Summary | ## Summary · ## Test plan · ## Self-review log · ## CHANGELOG fragment | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2283 | 8 | `UCE_lAHORWAxaM8AAAABmEu6zc8AAAABSsH0eg` | 2026-12-09T10:27:52Z | 22617 | 232 | `af6e52788d2f0e81` | Closes #2208 | ## What changed · ## The two known risks from the plan · ## Test results · ## Step 7a fix cycle (authorized by Luis) · ## Step 7 fix: a root that begins with a hyphen (authorized by Luis) · ## Known observation (Step 7a cycle 2, accepted without a change) · ## Step 7 fix: the default root is tested for a named root too (authorized by Luis) · ## Known observations (Step 7a cycle 3, accepted without a change) · ## Known observations (Step 7a cycle 4, accepted without a change) · ## Step 7 gate on `919bd39f`: accepted by Luis by hand · ## Deviations from the plan, with reasons · ## Implementation-start re-verification · ## Observation (out of scope, from the plan's Risks) · ## Vault replacement text (AC19) · ### Where mockups live · ## Bootstrap checklist · ## Changelog fragment · ## Pre-submission self-review | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2283 |  | `UCE_lAHORWAxaM8AAAABmEu6zc8AAAABSELODQ` | 2026-12-07T20:14:13Z | 21239 | 224 | `b023218db9494607` | Closes #2208 | ## What changed · ## The two known risks from the plan · ## Test results · ## Step 7a fix cycle (authorized by Luis) · ## Step 7 fix: a root that begins with a hyphen (authorized by Luis) · ## Known observation (Step 7a cycle 2, accepted without a change) · ## Step 7 fix: the default root is tested for a named root too (authorized by Luis) · ## Known observations (Step 7a cycle 3, accepted without a change) · ## Known observations (Step 7a cycle 4, accepted without a change) · ## Deviations from the plan, with reasons · ## Implementation-start re-verification · ## Observation (out of scope, from the plan's Risks) · ## Vault replacement text (AC19) · ### Where mockups live · ## Bootstrap checklist · ## Changelog fragment · ## Pre-submission self-review | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2283 |  | `UCE_lAHORWAxaM8AAAABmEu6zc8AAAABSEKB1w` | 2026-12-07T20:13:19Z | 20471 | 216 | `058b9a10897612c5` | Closes #2208 | ## What changed · ## The two known risks from the plan · ## Test results · ## Step 7a fix cycle (authorized by Luis) · ## Step 7 fix: a root that begins with a hyphen (authorized by Luis) · ## Known observation (Step 7a cycle 2, accepted without a change) · ## Step 7 fix: the default root is tested for a named root too (authorized by Luis) · ## Known observations (Step 7a cycle 3, accepted without a change) · ## Deviations from the plan, with reasons · ## Implementation-start re-verification · ## Observation (out of scope, from the plan's Risks) · ## Vault replacement text (AC19) · ### Where mockups live · ## Bootstrap checklist · ## Changelog fragment · ## Pre-submission self-review | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2283 |  | `UCE_lAHORWAxaM8AAAABmEu6zc8AAAABSBVhXg` | 2026-12-07T17:53:16Z | 18999 | 197 | `7821e339175ec372` | Closes #2208 | ## What changed · ## The two known risks from the plan · ## Test results · ## Step 7a fix cycle (authorized by Luis) · ## Step 7 fix: a root that begins with a hyphen (authorized by Luis) · ## Known observation (Step 7a cycle 2, accepted without a change) · ## Known observations (Step 7a cycle 3, accepted without a change) · ## Deviations from the plan, with reasons · ## Implementation-start re-verification · ## Observation (out of scope, from the plan's Risks) · ## Vault replacement text (AC19) · ### Where mockups live · ## Bootstrap checklist · ## Changelog fragment · ## Pre-submission self-review | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2283 |  | `UCE_lAHORWAxaM8AAAABmEu6zc8AAAABSBTwQA` | 2026-12-07T17:51:53Z | 18367 | 189 | `0c6b3614d83e635f` | Closes #2208 | ## What changed · ## The two known risks from the plan · ## Test results · ## Step 7a fix cycle (authorized by Luis) · ## Step 7 fix: a root that begins with a hyphen (authorized by Luis) · ## Known observation (Step 7a cycle 2, accepted without a change) · ## Deviations from the plan, with reasons · ## Implementation-start re-verification · ## Observation (out of scope, from the plan's Risks) · ## Vault replacement text (AC19) · ### Where mockups live · ## Bootstrap checklist · ## Changelog fragment · ## Pre-submission self-review | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2282 | 3 | `UCE_lAHORWAxaM8AAAABmCojGc8AAAABR8ec4Q` | 2026-12-07T14:11:50Z | 4587 | 44 | `36699ed52ec50a9c` | ## Summary | ## Summary · ## Per-site semantics review · ## Test plan · ## Self-review log · ## CHANGELOG fragment | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2282 |  | `UCE_lAHORWAxaM8AAAABmCojGc8AAAABR8WwYg` | 2026-12-07T14:06:40Z | 3916 | 42 | `411f348d386d7904` | ## Summary | ## Summary · ## Per-site semantics review · ## Test plan · ## Self-review log · ## CHANGELOG fragment | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |
| #2282 |  | `UCE_lAHORWAxaM8AAAABmCojGc8AAAABR8WwWw` | 2026-12-07T14:06:27Z | 3913 | 42 | `1398ba08b766bb13` | ## Summary | ## Summary · ## Per-site semantics review · ## Test plan · ## Self-review log · ## CHANGELOG fragment | 🤖 Generated with [Claude Code](https://claude.com/claude-cod… |

PRs with no history at capture: #2315, #2313, #2312, #2297, #2295, #2290, #2289 and #2287.
