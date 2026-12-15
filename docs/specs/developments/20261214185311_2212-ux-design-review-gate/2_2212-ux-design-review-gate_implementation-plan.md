# Mockup framework: UX/design gate in the review contract — Implementation Plan

**Spec**: [1_2212-ux-design-review-gate_specs.md](1_2212-ux-design-review-gate_specs.md)
**Smoke test runbook**: [2212-ux-design-review-gate.smoke-test.md](../../../testing/workflow/2212-ux-design-review-gate.smoke-test.md)
**Depends on**: #2206 (manifest verification), #2209 (declarations and
reference check) and #2211 (design opt-in block), all merged.

---

## Summary

**Approach**: Documentation and agent-surface work plus one parity suite.
`REVIEW.md` gains one gate section that holds the rules and the spec's two
decision tables. The two review checklists and every internal plan review and
code review surface point at it, and Protocol 91 Step 7a gains one paragraph for
hosted reviewers (P6). No new workflow script, parser or capture
tool: the gate calls `design-reference-check.sh` and
`mockup-manifest-verify.sh` as they are.

**Estimated complexity**: M

**Rationale**: All prose plus a token-presence suite, but it changes a
readiness-relevant review gate across several mirrored surfaces.

**Dependencies**: see the header. If the two design scripts or
`workflow_design_opt_in` are missing from the implementation branch's base,
implementation stops and reports it.

**Reversal**: revert the implementation pull request; no data, configuration or
stored state changes.

This repository is not opted in (Verification Log V1), so this plan has no
design mapping and the gate does nothing on the template's own reviews.

---

## Settled decisions

The spec's D1 to D11 and BR1 to BR13 are inputs to this plan and are not
restated or reopened here. **Decisiones 1A, 2A y 3A decididas por Luis el
2026-12-14** (spec D1 to D3). D8 to D11 stand as merged. D1, D7, BR13 and
AC14 are read as amended by the spec amendment (#2329), which merges before
this plan is implemented. If #2329 is not merged into the implementation
branch's base when implementation starts, implementation stops and reports it.

**Reviewer hosted: aplica el gate el agente que conduce la sesión, decidido
por Luis el 2026-12-14 (opción A).** It governs the Step 7a passes whose
configured reviewer is hosted (`coderabbit` or `codex-github`), for plan and
implementation pull requests. It is consistent with D1: the hosted service
may report findings, and the agent conducting the session applies the gate and
records the gate result. P1 places the rule and P6 puts it on the dispatch
path.

Párrafo en Protocol 91 Step 7a y enmienda de spec (reviewer hosted: aplica el
gate el agente que conduce la sesión) autorizados por Luis el 2026-12-14
(opción A), ciclo 5 de Step 7a.

---

## Plan decisions

### P1 — One home: a gate section in `REVIEW.md`

A new section `## UX/Design Gate (opted-in repositories)` goes between
`## Code Review Checklist` and `## Workflow Policy Review Checklist`. It is
the only statement of the gate's rules. It holds, in this order:

1. **Who decides**: spec D1 and BR12, plus the hosted-reviewer rule above. The
   text is addressed to automated reviewers too, because they are told to
   apply `REVIEW.md` in full: they may report findings, do not decide the
   gate, write no gate line and never report Blocked for being unable to run a
   check.
2. **When it applies**: opted in (BR1) and the change touches the interface
   (BR3).
3. **How to read the evidence**: P2.
4. **Which path the item is on**: P3.
5. **Rules**: BR2 and BR4 to BR11, keeping their spec numbers so the tables'
   references resolve.
6. **The plan review table, the code review table and the gate result
   table**, copied from the spec.
7. **Severities and output**: P4.

Both review checklists get one bullet that links to the section. The Code
Review Checklist bullet sits in the checklist's introduction, above
`### Pass 1: Spec Compliance`, and says that every pass evaluates the gate at
the commit it reviews. That satisfies BR2 when a trivial fix restarts Pass 2
only, without changing how Protocol 91 restarts passes.

### P2 — Reading the evidence

The gate section gives these commands and readings. `<tool-root>` is the
checkout that holds the workflow scripts (the hub in `workflow_hub` mode) and
`<root>` is a new detached checkout of the item's artifact repository at the
commit BR2 names, made for the review in a new temporary directory (for example
`git worktree add --detach <dir> <commit>`) and removed afterwards.

<!-- workflow-shell-contract: bash -->
```bash
# Illustrative — adapt during implementation
bash -c 'source "$1/scripts/development-workflow/workflow-lib.sh" && workflow_design_opt_in "$2"' _ <tool-root> <root>
bash <tool-root>/scripts/development-workflow/design-reference-check.sh spec <spec> --repo-root <root>
bash <tool-root>/scripts/development-workflow/design-reference-check.sh plan <plan> --repo-root <root>
bash <tool-root>/scripts/development-workflow/mockup-manifest-verify.sh tree --repo-root <root>
```

`<spec>` and `<plan>` are the documents inside `<root>`; the reference check
rejects a document outside its `--repo-root`.

A command that exits 2, or cannot be run, is a check that cannot run: the gate
is Blocked. A failed opt-in read is Blocked too (BR1).

All four commands read files from disk, so none of them runs in a working tree
that someone edits: an untracked or ignored file there can change a result
without appearing in `git status` (V13). The new checkout holds only committed
files, which also covers the opt-in read and the tree verification, neither of
which prints the commit it read. A reference check result counts only when
`CHECKED_HEAD` is the commit `<root>` was checked out at, the commit BR2 names
(the PR head when the artifact repository holds the PR, otherwise the head of
its base branch), and `CHECKED_CLEAN=true`. A checkout that cannot be made, or
a reference result that fails that condition, is a check that could not run at
the commit BR2 names: the gate is Blocked.

Reference check answers, when the opt-in read says Opted in:

| `DESIGN_REFERENCES` | Gate reading |
| --- | --- |
| `resolved`, `no_screens` | The document was read |
| `broken` | Blocked, one finding per `DECLARATION_<n>` that does not resolve |
| `section_missing`, `invalid_configuration`, `not_applicable` | Blocked |
| `undeclared_reference`, `mapping_incomplete` | Ordinary blocking finding per `ACTION` line (BR11) |

The check stops at the first of these problems, so on any answer other than
`resolved` or `no_screens` the reviewer still compares the plan's mapping with
the declared set (BR11). The declared set is the spec check's
`DECLARATION_<n>` lines, or the plan check's for a refactor; a `broken` answer
still prints every line.

Tree verification answers: `conforms` and `no_mockups_found` pass;
`does_not_conform` is a BR9 finding (severity in P4) that names each
`MANIFEST_<n>_PROBLEM` and each `UNREADABLE_FOLDER` (BR9);
`invalid_configuration` and `not_opted_in` are Blocked.

Any answer of the reference check or the tree verification that these two
readings do not list, any `DESIGN_OPT_IN` other than `opted_in`,
`not_opted_in` or `invalid`, and any output that lacks its answer key
(`DESIGN_OPT_IN`, `DESIGN_REFERENCES` or `TREE_RESULT`), is a check that
cannot run: the gate is Blocked. To judge BR8, the
reviewer lists a manifest's ids with `mockup-manifest-verify.sh inventory
<manifest>`.

### P3 — The item's path and documents (D10)

The path comes from the pull request's head branch, never from the files
found:

| Head branch | Path | Documents expected |
| --- | --- | --- |
| `feature/<id>-<slug>-mockups` (or `feat/`) that meets every mockup-only condition below | Mockup-only pull request (BR10) | None |
| Any other `feature/*` or `feat/*` | Feature | Spec and plan |
| `refactor/*` | Refactor | Plan |
| `fix/*`, `hotfix/*` | Fast Track, hotfix | None |
| Anything else | Other | None |

Rows are evaluated in order. A pull request is mockup-only when all of these
hold, which is the identity `mockup-framework.md` "New screens and states"
gives the mockup's own item; a pull request that fails one of them is read by
the next row that matches:

- the branch name ends in `-mockups` and `<id>` is its item;
- `DESIGN_HOME` is the Product repository home;
- the diff changes at least one design tree file and otherwise only
  `changelog.d/` fragments ("design tree files" as "Spec pull request
  contents" defines them);
- item `<id>` has no spec or plan of its own: an item that has one is a
  declaring item, whatever its branch is called. The reviewer decides this by
  listing the development folders for `<id>` in `<root>`; when that listing
  cannot be made, this condition fails.

For a plan review the head branch is `implementation-plan/*`, so the path comes
from the work item's type in the tracker, or from its brief when there is no
tracker: a Refactor expects the plan only; any other item, including one whose
type cannot be read, expects a spec and a plan.

The documents are `1_<slug>_specs.md` and `2_<slug>_implementation-plan.md` in
the item's development folder, the one Protocol 03 reads.

### P4 — Findings and output

| Finding | Severity |
| --- | --- |
| Any Blocked finding (labelled `Blocked`) | blocking |
| Declaration with no implementation path or task (BR5) | blocking |
| Declared change missing, or delivered elsewhere without a documented deviation (BR6) | blocking |
| Unlisted screen or state the reviewer can name (BR7) | blocking |
| Shared change whose affected screens cannot be determined (BR7) | important |
| New or changed state no manifest holds (BR8) | blocking |
| Manifest verification failed (BR9) | blocking |

In an opted-in repository every internal plan review and code review writes
one line, `UX/design gate: <result>`, with `<result>` one of the spec's four
display labels.

### P5 — One pointer paragraph on every internal review surface (BR13)

Each surface below carries the same paragraph, and nothing else about the
gate:

> **UX/design gate (opted-in repositories)**: on every pass, also apply
> `REVIEW.md` → `UX/Design Gate (opted-in repositories)` and state
> `UX/design gate: <result>`. Read the opt-in first with
> `workflow_design_opt_in`, in the new detached checkout that section
> requires; when the repository is not opted in, do nothing and write no gate
> line.

The Files to modify table lists the surfaces. Codex and DSH share one copy
through the `.agents/skills/` symlinks (V5).

### P6 — Protocol 91 Step 7a: the hosted-reviewer paragraph

A hosted reviewer is dispatched straight from Protocol 91 and never reads a
wrapper surface, so the instruction to the session agent goes on the dispatch
path. This paragraph is added at the end of "Reviewer dispatch map", just
above "### Branch-type detection" (V14), with no other change to the protocol:

```markdown
**UX/design gate with a hosted reviewer**: when a configured reviewer of a
plan review or code review pass is hosted (`coderabbit` or `codex-github`),
the agent conducting the session applies
`REVIEW.md` → `UX/Design Gate (opted-in repositories)` on that pass, reading
the opt-in as that section says. In an opted-in repository it records
`UX/design gate: <result>` in the Step 7a summary comment; otherwise it does
nothing and writes no gate line. The hosted service does not decide the gate.
A Blocked or blocking gate result makes the pass `NEEDS REVISION`, whatever
the hosted verdict is.
```

It lands in the same pull request as the `REVIEW.md` section it names. The
documentation-stage alignment check does not allow a protocol change in a spec
or plan pull request (V15).

---

## Files to modify

| File | Change |
| --- | --- |
| `REVIEW.md` | The gate section (P1) and the two checklist bullets |
| `.claude/agents/implementation-plan-reviewer.md` | P5 paragraph |
| `.claude/agents/code-reviewer.md` | P5 paragraph |
| `.cursor/agents/implementation-plan-reviewer.md` | P5 paragraph |
| `.cursor/agents/code-reviewer.md` | P5 paragraph |
| `.cursor/commands/review-implementation-plan.md` | P5 paragraph |
| `.cursor/commands/review-code.md` | P5 paragraph |
| `.codex/skills/workflow-plan-reviewer/SKILL.md` | P5 paragraph |
| `.codex/skills/workflow-code-reviewer/SKILL.md` | P5 paragraph |
| `docs/workflow/development-workflow/protocols/02-review-implementation-plan-protocol.md` | P5 paragraph |
| `docs/workflow/development-workflow/protocols/03-review-implementation-protocol.md` | P5 paragraph |
| `docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` | The P6 paragraph |
| `docs/workflow/development-workflow/mockup-framework.md` | New `### UX/design gate` subsection after "Smoke and design review": one short description and a link to `REVIEW.md` |
| `scripts/development-workflow/tests/test-design-review-gate-parity.sh` | New suite (Testing Strategy) |
| `changelog.d/2212.added.ux-design-review-gate.md` | New fragment |

Cross-cutting checklist targets that do not change:

| Target | Reason |
| --- | --- |
| `03-implement-development-protocol.md`, both `developer.md` agents, `workflow-implementer` skill | The gate is a review gate (D1). The implementer already follows the approved plan, which carries the mapping |
| `02-generate-implementation-plan-protocol.md`, both `tech-lead.md` agents, `workflow-plan-writer` skill | #2209 already requires the mapping at plan authoring; no authoring rule changes |
| `.agents/skills/code-review/SKILL.md` | An alias that follows the `workflow-code-reviewer` skill (V2) |
| `.claude/commands/code-review.md` | A general pull request command that never reads `REVIEW.md` (V3); it is not a Step 7a surface |
| Design review and smoke surfaces, `.ai-dev-workflow.yaml`, CI workflows, `sync-manifest.yaml`, checkpoint policy, the two design scripts | Out of the spec's scope; the existing sync entries already carry every framework file above (V8) |

---

## Verification Log

Run on 2026-12-14 at revision `0100f797`. V1, V5 and V9 read the working
tree, so they reproduce only in a checkout of that revision.

| # | Command / query | Result |
| --- | --- | --- |
| V1 | `bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_design_opt_in "$PWD"'` | `DESIGN_OPT_IN=not_opted_in` |
| V2 | `git grep -l -e 02-review-implementation-plan-protocol -e 03-review-implementation-protocol -e workflow-plan-reviewer/SKILL -e workflow-code-reviewer/SKILL 0100f797 -- .claude .cursor .codex .agents` | `.agents/skills/code-review/SKILL.md`; `.claude/agents/` `code-reviewer.md` and `implementation-plan-reviewer.md`; `.cursor/agents/` the same two; `.cursor/commands/` `review-code.md` and `review-implementation-plan.md`; `.codex/skills/` `workflow-code-reviewer/SKILL.md` and `workflow-plan-reviewer/SKILL.md` |
| V3 | `git grep -n -c "REVIEW.md" 0100f797 -- .claude/commands/code-review.md` | No match (exit 1) |
| V4 | `git grep -n -i "UX/design gate" 0100f797 -- REVIEW.md .claude .cursor .codex .agents docs/workflow scripts` | No match (exit 1): no surface carries the gate today |
| V5 | `git ls-files -s .agents/skills/workflow-plan-reviewer .agents/skills/workflow-code-reviewer` | Both are symlinks (mode `120000`) |
| V6 | `git grep -l -e 02-generate-implementation-plan-protocol -e 03-implement-development-protocol 0100f797 -- .claude/agents .cursor/agents .codex/skills` | The developer and tech-lead agents of both tools, and the `workflow-implementer` and `workflow-plan-writer` skills |
| V7 | Read `evaluate` and `run` in `design-reference-check.py` and `cmd_tree` in `mockup-manifest-verify.py` | The check answers and output keys P2 uses; `broken` returns before the undeclared and unmapped comparisons; `tree` prints no checked head |
| V8 | `git grep -n -A2 -e "path: REVIEW.md$" -e "path: docs/workflow/$" -e "path: scripts/development-workflow/$" -e "path: [.]claude/agents/$" -e "path: [.]cursor/agents/$" -e "path: [.]cursor/commands/$" -e "path: [.]codex/skills/$" -e "path: [.]agents/skills/$" 0100f797 -- sync-manifest.yaml` | `REVIEW.md` is `shared`; the other seven trees are whole-directory `hub_only` entries (the extra `new_path: docs/workflow/` match at line 495 is a rename note, not an entry) |
| V9 | `grep -n -A4 "runner:" .ai-dev-workflow.yaml` | `review.on_draft.runner` lists `claude` only |
| V10 | `git grep -l -e "" 0100f797 -- "scripts/development-workflow/tests/test-design-*-parity.sh"` | The design parity suites: `test-design-reference-surface-parity.sh` and `test-design-review-declared-states-parity.sh` |
| V11 | `git grep -n -e "^## Plan Review Checklist" -e "^## Code Review Checklist" 0100f797 -- REVIEW.md` | The two checklists that get a bullet, at lines 149 and 292 |
| V12 | `git grep -n -i "design mapping" 0100f797 -- docs/workflow/development-workflow/protocols/03-implement-development-protocol.md .claude/agents/developer.md` | No match (exit 1) |
| V13 | In a disposable opted-in repository built from `template/design-scaffold/`, add a `.gitignore` entry for `design/mockups/local-only/`, commit, put a broken `mockup-manifest.js` there, then run `git status --porcelain` and the tree verification, in place and in a detached checkout | `git status` prints nothing; in place `TREE_RESULT=does_not_conform` with `MANIFEST_COUNT=2`; detached `conforms` with `MANIFEST_COUNT=1` |
| V14 | `git grep -n -e "^### Reviewer dispatch map" -e "^### Branch-type detection" 0100f797 -- docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md` | Two matches, lines 2596 and 2646: the P6 insertion point |
| V15 | `git grep -n -e "contain only the expected" 0100f797 -- scripts/development-workflow/check-documentation-stage-alignment.sh` | Line 19: the check accepts only documentation-stage artifacts on `spec/*` and `implementation-plan/*` pull requests, so a protocol file there is unexpected |

---

## Cross-Cutting Operational Assumption Check

**Result**: `Not applicable` — the plan relies on no environment target, linked
resource, base branch change, artifact owner or configuration value that
concurrent work could change.

---

## Layer-by-Layer Changes

### Database / Backend / Frontend / Infrastructure

None.

### Review contract and agent surfaces

The changes in Files to modify, following P1 to P5.

---

## Complex workflow decision-gate matrix

| Element | Content |
| --- | --- |
| Gate inputs | Opt-in outcome; review stage (plan or code); the item's path (P3); whether the change touches the interface; reference check answers; tree verification answer; the diff or planned changes |
| Allowed outcomes | Passed, Findings, Blocked, No UI change; no line when not opted in |
| Required next action | Blocked and blocking findings: NEEDS REVISION until a later review reads the design at the new commit. Important: the contract's severity rule. No UI change and Passed: the rest of the review decides |
| Row order and precedence | The spec's two ordered tables and its result order, copied into `REVIEW.md` |
| Missing or malformed input | P2: any check that cannot run, a checkout that cannot be made, a stale or unclean reference result, an unlisted answer or missing answer key, or a failed opt-in read is Blocked. P3: an item identity or type that cannot be read is never read as mockup-only or as expecting no documents |
| Mirror surfaces | The P5 files; Protocol 91 (P6); `mockup-framework.md`; the parity suite |
| Examples | The smoke test runbook's cases |

---

## Testing Strategy

**Test types**: one automated consistency suite, and a manual smoke runbook.

**Parity suite** `test-design-review-gate-parity.sh`, in the form of the two
existing design parity suites, with `# covers:` lines for every file it reads
and `DESIGN_GATE_PARITY_ROOT` to point it at a mutated copy (AC1, AC11,
AC12). Coverage intent:

- `REVIEW.md` holds the section, both checklist links, a distinctive token for
  every row of the three tables, the output line, and the automated-reviewer
  and hosted-reviewer rules.
- Every P5 surface carries the pointer paragraph's section name, helper name,
  output line and not-opted-in clause.
- The two `.agents/skills/` symlinks resolve to the `.codex` copies.
- Protocol 91 has the P6 paragraph inside "Reviewer dispatch map", with both
  hosted reviewer names, the section name and the output line (AC14).
- `mockup-framework.md` has its subsection.

The volume is proportionate: a token check over the surfaces AC12 names. It
detects a surface that drops the gate, not whether a reviewer applies it.

**Planted-violation proof** (in the implementation pull request): for the new
suite, delete the pointer paragraph at a named file and line in a copy of the
tree, run with `DESIGN_GATE_PARITY_ROOT` and record the failure naming that
file; restore it and record the pass. Do the same once for one table row in
`REVIEW.md`.

**Reviewer behaviour** (AC2 to AC11): the gate is a reviewer's judgement, so
it is exercised by the runbook in a disposable opted-in repository built from
`template/design-scaffold/`, with an internal reviewer run against planted
cases.

**Regression** (AC13): run the new suite, the two design parity suites,
`test-plan-authoring-rigor-mirror.sh` and every suite
`select-test-suites.sh` selects for the changed files.

**Smoke test runbook**:
`docs/testing/workflow/2212-ux-design-review-gate.smoke-test.md`

---

## Seed Data

None. The runbook builds its own disposable repository.

---

## Documentation Updates

- [ ] `docs/workflow/development-workflow/mockup-framework.md` — the
  subsection listed in Files to modify.
- [ ] `REVIEW.md` — the deliverable itself.
- `docs/project/`, `docs/best-practices/` and `AGENTS.md`: none; no command,
  convention or architecture fact changes.

---

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
| --- | --- | --- | --- |
| A session with a hosted Step 7a reviewer skips the P6 paragraph, which is an instruction and not a script check | Low | Medium | It sits on the dispatch path, the parity suite keeps it there, and the Step 7a summary comment shows whether the gate line is present. The template configures no hosted Step 7a reviewer (V9) |
| Automated reviewers read the section and start deciding the gate | Medium | Low | The section's first item addresses them (P1) |
| Product repositories in `workflow_hub` receive `REVIEW.md` without the scripts | Low | Low | The commands run from `<tool-root>` against the artifact repository (P2) |

---

## Implementation Order

1. Add the gate section and the checklist bullets to `REVIEW.md` (P1 to P4);
   copy the three tables from the spec and compare them row by row.
2. Add the P5 paragraph to each surface in Files to modify.
3. Add the `mockup-framework.md` subsection and the P6 paragraph in Protocol
   91.
4. Write the parity suite, run it, and record the planted-violation proofs.
5. Add `changelog.d/2212.added.ux-design-review-gate.md`:

   ```markdown
   - **UX/design gate in the review contract** (#2212): in a repository opted in to the HTML Mockup Framework, the internal plan review and code review now check that declared screens and states are mapped and honoured, that unlisted screens are not changed, that new states exist in the manifest and that the manifest verification passes; a design that cannot be read is reported Blocked, never approved. Repositories without the `design` block see no change.
   ```

6. Run the regression suites, the markdown lint commands of `AGENTS.md` and
   the smoke runbook.
