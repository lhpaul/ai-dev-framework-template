# Tracker reads follow the target repository's config — Implementation Plan

**Spec**: none (Refactor). The brief is [issue #1806](https://github.com/lhpaul/ai-dev-framework-template/issues/1806), a follow-up to PR #1803 (#1583).
**Smoke test runbook**: [runbook](../../../testing/workflow/1806-config-file-resolution.smoke-test.md)

---

## Summary

**Approach**: the tracker read functions in `workflow-lib.sh` take an optional config-file argument, and every script that already accepts `--repo-root` for the repository whose tracker it reads passes that repository's `.ai-dev-workflow.yaml` when it is not the checkout holding the script. Calls without the argument behave exactly as today. This is option (b) of the brief.

**Estimated complexity**: S

**Rationale**: one optional argument on a few functions, small edits at known call sites, one new test suite.

**Dependencies**: None.

---

## Decision to confirm

The brief asks for an architectural decision. This plan recommends **option (b)**. The decision belongs to the human reviewer: merging this plan confirms it, and asking for option (a) sends the plan back for revision.

| | (a) Make `workflow_config_file()` follow the working directory | (b) Pass the config file explicitly — recommended |
| --- | --- | --- |
| Closes the gaps in the brief | Yes. When `AI_DEV_WORKFLOW_CONFIG_FILE` is set, it still wins over `--repo-root` for the Type field name (probe H3), and for every setting if the two resolvers are folded into one, as the brief suggests | Yes |
| Size | One function | The functions and scripts listed in Layer-by-Layer Changes |
| Who changes behavior | Every caller of `workflow_config_file()` that runs in another directory, including review, guardrail and tracker-write paths | Only scripts called with a `--repo-root` that names another checkout |
| Workflow hub | A hub script working inside a product checkout reads the product's config instead of the hub's (probe H1) | Unchanged |
| Private local overrides | The functions that decide whether they apply compare a path with `workflow_config_file()`; the answer changes with the directory (probe H2) | Unchanged |
| Risk for consumers | A silent change for repositories that sync these scripts | None for calls without the new argument |

**Why not (a).** The brief expects it to be lower risk because only the resolver changes, and asks to verify that against the callers. The callers do not support it:

- `item-completion-self-check.sh` changes to the checkout being verified, which can be a product checkout, and then reads the tracker status. The tracker belongs to the repository that holds the scripts, as its own comment on the tracker repository says. Option (a) would read the product's config.
- `local-ai-reviewer.sh` documents that a direct run reads "the tooling checkout's" config ([integration guide](../../../workflow/development-workflow/integrations/local-ai-reviewer.md)). Option (a) would read the config of whatever directory the run starts in.
- `workflow_effective_config_file()` does not read the working directory, although the brief says so. It reads `AI_DEV_WORKFLOW_CONFIG_FILE` and otherwise returns `workflow_config_file()`. Folding one into the other would therefore not fix `--repo-root`.

Option (b) also follows a pattern the scripts already use: `run-item-scope-resolver.sh`, `run-work-router.sh`, `post-merge-cleanup.sh` and `list_open_framework_items.sh` pass a config file to `workflow_config_provider`.

**Variant considered**: a script could bind the config once in a shell variable that all tracker functions read. It needs fewer edits, but it hides the choice of repository in global state and would also redirect tracker writes. Not recommended.

---

## Rigor Rule Outcomes

| Rule | Outcome | Evidence or rationale |
| --- | --- | --- |
| 1 Sampling an external output | Not applicable | No design depends on free text produced outside the project |
| 2 One statement per fact | Satisfied | The argument, the call sites, the scripts left alone and the consumers each have one section |
| 3 Counts of artifacts | Not applicable | The plan states no quantity of codebase artifacts; work is driven by the tables, not by counts |
| 4 Existence claims | Satisfied | Searches and file reads in the Verification Log |
| 5 Composed call sites | Satisfied | Consumers of the changed functions, from S1 |
| 6 Conditional obligations | Satisfied | The argument contract names the calls it governs; the failing-first proof names its cases and is recorded in the implementation PR |

---

## Verification Log

All repository searches and probes ran at `origin/develop` `d7936f47`.

| Check | Command / query | Result |
| --- | --- | --- |
| Config resolvers | Read `workflow_config_file`, `workflow_effective_config_file`, `workflow_repo_root` in `workflow-lib.sh` | `workflow_config_file()` returns the merge session's owner root when a session binds one, otherwise the root of the checkout holding the script. Neither resolver reads the working directory |
| Consumers of the changed functions | S1 | Listed in Consumers of the changed functions |
| Scripts with `--repo-root` that read tracker config without passing a file | S2 | Listed in Scripts reviewed |
| Why PR #1803 left the gaps | Its two inline review replies of 2026-09-25 | #1583's plan forbade editing `list_open_workflow_type_issues`, and `get_tracker_type_for_issue` was shared code outside that item |
| Behavior today and under each option | Probes below | Results below |
| Existing suites under each option | Suite comparison below | Results below |

S1:

```bash
grep -rnE '\b(get_tracker_(type|status)_for_issue|list_open_workflow_type_issues|workflow_github_project_item_for_issue|workflow_issue_tracker_(provider_raw|project_number))\b' \
  scripts .github hooks template | grep -v '/tests/'
```

S2:

```bash
grep -lE -- '--repo-root\)' scripts/development-workflow/*.sh \
  | xargs grep -lE 'get_tracker_(type|status)_for_issue|list_open_workflow_type_issues|workflow_issue_tracker_(project_number|provider_raw)|workflow_config_provider issue_tracker\)|update_tracker_status_best_effort'
```

### Probes

Each option was prototyped in a disposable copy of the revision. The copy's config names board 11 and Type field `Tool Type`; a separate target repository names board 22 and `Target Type`. A fake `gh` recorded which board was queried. The target board holds an open Workflow item.

| Probe | Today | Option (a) | Option (b) |
| --- | --- | --- | --- |
| G1 `list_open_framework_items.sh --repo-root <consumer>` | board 11, `STATUS=ok` with an empty list | board 22, item found | board 22, item found |
| G2 `framework-mode-backlog-type-gate.sh --repo-root <framework repo>` | board 11, `pass` / `type_absent` | board 22, `hold` | board 22, `hold` |
| G3 `workflow-batch-plan.sh --repo-root <framework repo>` | board 11, check `deferred` | board 22, `hold` | board 22, `hold` |
| H1 config read without an argument from inside a product checkout | hub config | **product config** | hub config |
| H2 is the script checkout's config still the default one, from inside a product checkout | yes | **no** | yes |
| H3 `workflow_effective_config_file()` with `AI_DEV_WORKFLOW_CONFIG_FILE` naming the script checkout, from inside the target | script checkout | script checkout | script checkout |

The option (b) prototype passed the file for every root. The rule that passes nothing for the script checkout was tried separately: it printed nothing for that checkout and for a symlink to it, and the target's path for another directory.

G3 is not in the brief. It is the same defect in the portfolio scan, so this plan covers it.

### Suite comparison

These suites, under `scripts/development-workflow/tests/`, ran on an unmodified copy and on each prototype: `test-framework-mode-type-routing.sh`, `test-workflow-lib-github-projects.sh`, `test-item-completion-self-check.sh`, `test-local-ai-reviewer-backend.sh`, `test-run-bounded-prelude.sh`, `test-run-work-router.sh`, `test-workflow-batch-lanes.sh`, `test-tracker-status-mapping.sh`, `test-add-backlog-item.sh`, `test_private_source_authority.py` and `test_private_source_consumers.py`. All passed in every copy.

`test-workflow-orchestration-product-repo-aware.sh` stopped with exit 2 in every copy, the unmodified one included, so it says nothing about either option. The implementation runs it in a real checkout.

Option (a) passes these suites although probes H1 and H2 show that it changes behavior. Existing tests therefore do not protect the default, and the new suite must.

---

## Cross-Cutting Operational Assumption Check

### Not applicable

**Result**: `Not applicable` — the change sets no environment target, linked resource or configuration value. It changes which existing file a read uses.

---

## Layer-by-Layer Changes

All paths are under `scripts/development-workflow/` unless stated.

### Argument contract

This section is the only definition of the new argument, `[config_file]`, always the last one.

| Argument | Provider, project number and Type field name come from |
| --- | --- |
| Omitted or empty | The same sources as today |
| A path to an existing file | That file only. `AI_DEV_WORKFLOW_CONFIG_FILE` is not consulted. A setting that is missing or malformed there reads as it does today for the script checkout's file, with no fallback |
| A path to a missing file | Nothing: the read behaves as when no tracker is configured, and never falls back to the script checkout's config |

- `GITHUB_PROJECT_NUMBER` keeps winning over the project number of any file.
- The call sites get the argument from one new function, `workflow_target_config_file <repo_root>`. It prints `<repo_root>/.ai-dev-workflow.yaml` when that root is not the checkout holding the script, and nothing when it is. It returns 0 in both cases, because the callers run under `set -e`. It compares physical paths, so a symlink to the same checkout counts as the same one.
- That file is the versioned shared one. No private local file of another checkout is read or copied.
- The repository name and owner still come from `gh` and git in the working directory. The changed scripts already change to the target root before they read.

### Functions in `workflow-lib.sh`

| Function | Change |
| --- | --- |
| `workflow_issue_tracker_provider_raw`, `workflow_issue_tracker_project_number` | Accept `[config_file]` and pass it to the reader they wrap, which already accepts one |
| `workflow_github_project_item_for_issue <issue> <project_number>` | Accept `[config_file]` for the Type field name |
| `get_tracker_status_for_issue <issue>`, `get_tracker_type_for_issue <issue>` | Accept `[config_file]` and pass it to every config read and to the item lookup |
| `list_open_workflow_type_issues` | Accept `[config_file]` and pass it to every config read |
| `workflow_target_config_file <repo_root>` | New; defined in Argument contract |

Update the header comment of each changed function. `workflow_config_file()` and `workflow_effective_config_file()` do not change.

### Call sites

Each script passes the output of `workflow_target_config_file` for its target root to the reads below. The root is `$PWD` in `list_open_framework_items.sh` and `framework-mode-backlog-type-gate.sh`, which have already changed to it, and `$repo_root` in the others.

| Script | Change |
| --- | --- |
| `list_open_framework_items.sh` | Call to `list_open_workflow_type_issues` in the consumer branch. Its header and usage text call the function "unchanged"; say instead that its Workflow-only filtering is unchanged |
| `framework-mode-backlog-type-gate.sh` | Type read |
| `workflow-batch-plan.sh` | Project-number read and status read |
| `workflow-next-action.sh` | Type read in `implementation_item_is_hub_only` |
| `discover-workflow-state.sh` | Provider line |

In each of these scripts the root defaults to the checkout holding the script. A run without `--repo-root`, or with that same checkout as root, therefore passes nothing and keeps today's sources, including `AI_DEV_WORKFLOW_CONFIG_FILE` for the Type field name.

### Scripts reviewed

The other scripts S2 finds, which do not change:

| Script | Why it stays |
| --- | --- |
| `item-completion-self-check.sh` | `--repo-root` is the checkout being verified, not the tracker's repository |
| `post-merge-cleanup.sh` | Its tracker writes run in a merge session, which binds the config to the owner root, the same `--repo-root` |
| `prepare-release-post-merge-cleanup.sh` | Refuses a `--repo-root` that is not its own checkout |

### Consumers of the changed functions

Consumers found by S1, with the outcome after the change.

| Consumer | Outcome |
| --- | --- |
| The scripts in Call sites | With another repository's root, the read uses that repository's board. The result then takes the existing path: the gate answers `hold`, `stop` or `pass` from the real Type, the scan skips or holds from the real status, and `workflow-next-action.sh` treats the item as hub-only when its real Type is `Workflow` |
| `run-bounded-prelude.sh`, through the gate and `workflow-next-action.sh` | Unchanged: it passes its own root |
| `run-epic-scope-resolver.sh`, `run-item-scope-resolver.sh`, `run-work-router.sh`, `graduation-closeout.sh`, `add-backlog-item.sh`, `item-completion-self-check.sh`, `prepare-release-post-merge-cleanup.sh` | Unchanged: no argument |
| `workflow-merge-budget.py` | Unchanged: no argument, config bound by the merge session |
| Other functions in `workflow-lib.sh` (board membership, status, Type, Priority and Size writes, release markers, backlog destination) | Unchanged: no argument |

**Tracker writes are out of scope.** No write is reached with a foreign root and an unbound config, as Scripts reviewed shows.

---

## Testing Strategy

**Test types**: automated shell suite, existing suites, smoke runbook.

New suite `tests/test-tracker-config-root.sh`, with `# covers:` headers for `workflow-lib.sh` and the changed scripts. It uses disposable repositories, fabricated values and a fake `gh`, like the probes, and does not touch the real config.

**Coverage intent**:

- Each changed script with a target repository that differs in provider, project number or Type field name: assert the board and field queried and the result.
- Each row of the argument contract, plus `GITHUB_PROJECT_NUMBER` precedence and `AI_DEV_WORKFLOW_CONFIG_FILE` pointing at another file.
- A run without `--repo-root`, and one that names the script checkout itself, with `AI_DEV_WORKFLOW_CONFIG_FILE` pointing at a file with another Type field name: the Type field still comes from that file, as today.
- A Linear target: the status read returns the deferred-read line.
- Reads without an argument from inside another repository keep using the script checkout's config. This protects the hub behavior that option (a) would break.
- A fabricated private local file in the target with a different project number has no effect.

These classes are one per behavior the plan changes or promises to keep, so the suite stays small.

**Failing-first proof**: run the new suite with the `workflow-lib.sh` and call-site changes reverted, and record in the PR that the target-repository cases fail and the no-argument cases pass.

**Regression**: run the suites that `select-test-suites.sh` selects for the changed files.

---

## Seed Data

None. Fixtures are created by the suite.

---

## Documentation Updates

- [ ] `docs/workflow/development-workflow/integrations/github-projects.md` — in "One-shot Type update and discovery", document the optional argument and drop the statement that `list_open_workflow_type_issues` is unchanged; update the `workflow_github_project_item_for_issue` signature in the manual-debugging note.
- [ ] `scripts/development-workflow/README.md` — in the `discover-workflow-state.sh`, `workflow-next-action.sh` and `workflow-batch-plan.sh` sections, say that `--repo-root` also selects the tracker config.
- [ ] `docs/workflow/development-workflow/protocols/05-prepare-release-protocol.md` and `06-retrospective-protocol.md` — where they call `list_open_workflow_type_issues` unchanged, say that its filtering is unchanged.
- [ ] `tests/test-framework-mode-type-routing.sh` — correct the comments that say `--repo-root` does not select the config.

No `docs/project/`, `docs/best-practices/` or `AGENTS.md` change.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A later caller adds `--repo-root` and forgets the argument | Medium | Low | The function comments and the integration guide state the rule |
| A consumer relied on `--repo-root` reading the script checkout's board | Low | Medium | Release note names the change; `GITHUB_PROJECT_NUMBER` still overrides the board |
| A changed read alters default behavior | Low | High | No-argument tests and the existing suites |

**Reversal**: revert the implementation PR. It stores no data.

---

## Implementation Order

1. Write `tests/test-tracker-config-root.sh` and record its failures.
2. Add the argument and `workflow_target_config_file` to `workflow-lib.sh`.
3. Update the call sites.
4. Run the new suite and the selected suites; confirm all pass.
5. Run the smoke runbook.
6. Make the documentation updates.
7. Add `changelog.d/1806.fixed.tracker-config-root.md` with this body:

   ```markdown
   - **Tracker reads follow `--repo-root`** (#1806): `list_open_framework_items.sh`, `framework-mode-backlog-type-gate.sh`, `workflow-batch-plan.sh`, `workflow-next-action.sh` and `discover-workflow-state.sh` now read the tracker settings of the repository named by `--repo-root` instead of the checkout that holds the scripts. Runs without `--repo-root` are unchanged.
   ```
