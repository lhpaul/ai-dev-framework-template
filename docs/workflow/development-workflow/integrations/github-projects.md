# Integration: GitHub Projects (Tracker Work Items)

This document describes how to connect the AI development workflow with [GitHub Projects (v2)](https://docs.github.com/en/issues/planning-and-tracking-with-projects) as the tracker system for workflow work items.

GitHub Projects is **optional**. The workflow functions without it — the **Portfolio Orchestrator** simply requires human input to determine what to work on next.

---

## What GitHub Projects Adds

- The **Portfolio Orchestrator** can read work item status, priority, and iteration autonomously via `gh` CLI
- A custom **Status** field on the project board maps directly to workflow stages
- Custom fields (Priority, Due date, Type / Custom Type) drive automated
  prioritization
- Labels on issues map to work item types and scope
- Agents will read the **current brief** following tracker-agnostic rules in [`issue-tracker.md`](issue-tracker.md)

---

## Concepts

GitHub Projects v2 sits on top of GitHub Issues:

- **Issues** are the work items (title, body, comments, labels, assignees)
- **Project** is the workflow layer (custom fields like Status, Priority, Due date, views)
- Each issue added to the project gets project-specific field values (e.g., Status = "Spec Ready")
- The `gh` CLI and GraphQL API are used to read and update both issues and project fields

---

## Project Setup

### 1. Create the Project

Create a GitHub Project (v2) linked to your repository:

```bash
# Create a project owned by the repo owner (user or org)
gh project create --owner <OWNER> --title "<Project Name>"
```

Note the **project number** returned — you will use it in all `gh project` commands.

### 2. Configure the Status Field

GitHub Projects v2 creates a default **Status** single-select field. Configure it with the following options to match workflow stages. Option names must match the canonical vocabulary in [`tracker-status-mapping.md`](../tracker-status-mapping.md) exactly. Add a `Cancelled` option as well for abandoned items.

| Status Option         | Workflow Stage                                               |
| --------------------- | ------------------------------------------------------------ |
| Backlog               | Backlog                                                      |
| Writing Spec          | Spec is being drafted                                        |
| Spec in Review        | Spec PR is ready for human review / merge                    |
| Spec Ready            | Spec approved and merged. Implementation plan pending        |
| Writing Plan          | Implementation plan is being drafted                         |
| Plan in Review        | Plan PR is ready for human review / merge                    |
| Plan Ready            | Implementation plan approved and merged. Development pending |
| In Development        | Development in progress                                      |
| Development in Review | Development PR is ready for human review / merge             |
| Merged                | Development PR merged to `develop`                           |
| Released              | Released to production                                       |

To add or rename status options, use the project settings UI at `https://github.com/users/<OWNER>/projects/<NUMBER>/settings` (or the equivalent org URL).

### 2.1 Configure Built-In Project Workflows

GitHub Projects can run its own built-in workflow when an item is closed. Configure
that workflow so it does not override the AI development workflow's merge state
or claim delivery for work that was never delivered:

- Preferred: disable the built-in "item closed" Status update entirely. The
  repository already sets `Merged` explicitly on the merge path (see the
  sequence below), so the built-in update adds nothing there.
- Also acceptable: point the built-in "item closed" workflow at `Cancelled`.
  Check merged items when you choose this. `update-tracker-on-merge.yml` writes
  `Merged` after the close regardless of the current Status, but
  `post-merge-cleanup.sh` does not move an item out of `Cancelled`: it skips its
  `Merged` reassert for that status. A merged item can therefore stay at
  `Cancelled` when the built-in update lands after the workflow's `Merged`
  write, or when only `post-merge-cleanup.sh` runs.
- Do not configure the built-in workflow to set Status to `Merged` or `Released`
  when an item is closed.

The built-in workflow sets one fixed Status for every close. It cannot tell a
delivered item from one closed as not planned (`NOT_PLANNED`: duplicate,
superseded, won't do), so a blanket close-to-`Merged` mapping makes cancelled
work read as delivered on the board. Set `Cancelled` on items closed as not
planned, either by hand or by pointing the built-in workflow at it as above.

Implementation PR merges follow this sequence:

1. The workflow closes the GitHub issue for the merged implementation branch.
2. `update-tracker-on-merge.yml` or `post-merge-cleanup.sh` sets the issue's
   project Status to `Merged` after the close action, so this repo-owned update
   is the last write in the normal merge path.
3. A later release workflow moves shipped issues from `Merged` to `Released`.

If the built-in "item closed" workflow sets Status to `Released`, it races with
and overrides the intended `Merged` status immediately after every implementation
merge. The repository merge-cleanup paths now compensate by reasserting `Merged`
after closing implementation issues, but the Project workflow should still be
configured correctly so UI-driven closes and downstream projects do not drift.

### 3. Add Custom Fields

Add these custom fields to the project (via project settings UI or GraphQL):

| Field    | Type                                                         | Purpose                                                                                 |
| -------- | ------------------------------------------------------------ | --------------------------------------------------------------------------------------- |
| Priority | Single select: `Urgent`, `High`, `Medium`, `Low`             | Drives orchestrator prioritization                                                      |
| Size     | Single select: `XS`, `S`, `M`, `L`, `XL`                    | Drives work sizing and sprint planning                                                  |
| Due date | Date                                                         | Items due within 2 weeks get priority boost                                             |
| Type     | Single select: `Feature`, `Bug`, `Refactor`, `Workflow`      | Source of truth for work-item classification and workflow path routing                  |

The classification field is the source of truth for GitHub Projects
integrations. By default the workflow looks for `Custom Type`, `CustomType`,
then `Type`. If your board uses a different name, set
`issue_tracker.custom_fields.type_field` in `.ai-dev-workflow.yaml`.

- `Feature` routes through the full pipeline: spec, plan, implementation.
- `Bug` routes through the fast-track fix path when the scope check allows it.
- `Refactor` routes through the plan-only refactor path.
- `Workflow` marks AI-development-framework/tooling work — in a **consumer
  repository** (`template.is_template` not `true`): reserve `Feature` and
  `Bug` for product work and use `Workflow` for framework/process/tooling
  items. In a **framework-mode repository** (`template.is_template: true` —
  this template repository is one), `Workflow` is refused before creation
  and an existing Backlog item typed `Workflow` is stopped or held — not
  routed to a pipeline — via a single-item run (`/run-item`) or a portfolio
  scan (`/run-work`); `/run-items` and `/run-epic` are unchanged and do not
  consult this gate (deferred to #1779), and a stale Backlog item that
  already has development-folder artifacts or branch/PR evidence continues
  unaffected (#1583). This repository's own framework/process/tooling items
  are classified `Feature`, `Bug`, or `Refactor` instead.

### 4. Issue Labels (on the Repository)

Labels live on the repository, not the project. Keep labels for operational
automation and optional scope markers:

```bash
gh label create "scope:api" --description "API / backend"
gh label create "scope:frontend" --description "Frontend / UI"
# Add more as needed for your project's components
```

Operational labels such as `ready-for-human-review`, `needs-fixes`,
`ready-for-regression`, `reviewer-failed`, `feedback-staging`, and
`integration-branch:<slug>` remain labels because workflow automation consumes
them directly.

Do **not** use repository labels as classification source of truth when
GitHub Projects is configured. Labels such as `bug`, `enhancement`,
`type:feature`, `type:bug`, `type:refactor`, and `workflow` are legacy
classification labels; new workflow automation should set/read the project
**Type** field instead.

Migration checklist:

1. Add the `Workflow` option to the project **Type** field.
2. Backfill Type values for open items from current labels and issue context.
3. Verify open workflow/framework items have `Type = Workflow` in a
   **consumer repository**; in a **framework-mode repository**
   (`template.is_template: true`), verify they have `Type = Feature`,
   `Type = Bug`, or `Type = Refactor` instead — never `Workflow` (#1583).
4. Remove retired classification labels from open issues after Type is set.

---

## Status: Tracker as Source of Truth

Workflow status (Spec Ready, Plan Ready, In Development) is **not** stored in the spec document. The project item's Status field is the source of truth. The helper script `workflow-next-action.sh --development <path>` derives the next action from **repo state** (presence of implementation plan file, feature branch) so it works without reading a status field from the spec. See `scripts/development-workflow/README.md` and `workflow-next-action.sh` for the logic. Orchestrators and agents with `gh` CLI access should read and update work item status in the project at stage transitions.

When `gh` is available, the script detects merged PRs via `gh pr list --state merged` and returns `NEXT_ACTION=skip` for items whose branch has already been merged — so calling it on Merged or Released items is safe in that configuration. Without `gh` CLI access, the script cannot distinguish a not-yet-created branch from a deleted one; in that case, prefer filtering work items by tracker status (e.g. exclude Merged/Released) before invoking the script.

---

## CLI Update Patterns for Agents and Subagents

GitHub Projects status updates can be performed entirely via `gh` CLI and Bash — no MCP server is required. This means subagent Work Item Runners dispatched from parallel batch runs can update tracker status directly at Step 8b without deferring to the orchestrator.

For workflow-hub product releases, tracker reconciliation evidence is
hub-owned. Product repositories may own product branch, PR, deployment, tag, and
GitHub Release evidence, but the project Status transition and durable tracker
reconciliation note stay with the hub tracker item.

### Board membership check (ensure_on_project_board)

Before updating tracker status, each stage agent (spec-writer, plan-writer, developer) must ensure the issue is registered on the project board. The `ensure_on_project_board` function in `scripts/development-workflow/workflow-lib.sh` handles this idempotently:

```bash
# Source workflow-lib.sh to get ensure_on_project_board
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source scripts/development-workflow/workflow-lib.sh

# Call before tracker status update in the agent completion sequence.
# initial_status: "Writing Spec" (spec agent), "Writing Plan" (plan agent), "In Development" (developer agent)
ensure_on_project_board "$ISSUE_NUMBER" "$INITIAL_STATUS"
```

The function is **fail-open**: if the issue is already on the board it returns 0 immediately without modifying the existing status; if the board-add API call fails for any reason (rate limit, permissions error) it logs a warning and returns 0 so the agent can continue to open the PR. The initial status is only applied when the issue is newly added to the board — the subsequent `update_tracker_status_best_effort` call handles the normal stage-progression update independently.

### One-shot status update (recommended pattern)

Use the shared helper when a stage completes and the tracker status must advance. It performs a targeted `repository.issue(...).projectItems` lookup for the single issue and avoids `gh project item-list`, which paginates the whole board and can drain the GraphQL rate-limit bucket.

#### Organization project with an unlinked personal repository

An organization-owned project cannot be linked to a repository in a personal
account. Cards for that repository's issues can still be added with
`gh project item-add`, and `gh project item-list` shows their Status and Type,
but `repository.issue(...).projectItems` returns no nodes for them. The
targeted lookup alone would report every such issue as "not on the board", so
Status and Type reads would come back empty and `/run-epic` would classify each
child as `ambiguous` (#1801).

When the successful primary lookup exhausts membership without the configured
card, `workflow_github_project_item_for_issue` makes one filtered
`ProjectV2.items(first:100, query:...)` candidate request. A fresh REST issue title
is safely escaped with repository/type/open-state filters. Title matching is
only a selector: the exact repository and issue number establish identity.
Foreign same-number cards cannot match; conflicting exact cards are unreadable.
No exact match with another page is unknown, never absence, and there is no
unfiltered retry or extra candidate page. Unsupported schemas and failed reads
warn and retain unknown membership; `ensure_on_project_board` skips board-add.

Private per-process cache entries are keyed by repository, project, target,
selector and archival mode under `${TMPDIR:-/tmp}/workflow-gh-item-list-<uid>/`
(override `WORKFLOW_GH_ITEM_LIST_CACHE_DIR`).
`WORKFLOW_GH_ITEM_LIST_CACHE_TTL_MINUTES` defaults to 5; 0 disables reuse.
Successful Status/Type/Priority/Size updates and item-add invalidate this
process's target caches; failures do not. Old private entries are swept after
an hour. Type precedence remains configured field, native Issue Type,
Custom Type, CustomType, then Type. Set `WORKFLOW_GH_ITEM_LIST_FALLBACK=0` to
skip fallback; an empty primary then remains unknown rather than proving absence.

Archived primary membership is explicit. For an archived org-project card
invisible there, the host must support archived-aware filtered candidates and
return its exact identity within the 100-candidate cap. Otherwise restore or
reconcile it manually before advancement; no automatic restoration occurs.

<!-- workflow-shell-contract: bash-zsh -->
```bash
# Source workflow-lib.sh to get the targeted GitHub Projects helpers.
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source scripts/development-workflow/workflow-lib.sh

ISSUE_NUMBER="${ISSUE_NUMBER:?set ISSUE_NUMBER to the GitHub issue number}"
BRANCH="${BRANCH:?set BRANCH to the stage PR head branch}"
# Resolve the Status from the canonical mapping (tracker-status-mapping.md)
# rather than typing it; see "Status values by workflow stage" below.
TARGET_STATUS="$(workflow_tracker_status_for_event ready-for-human-review \
  "$(workflow_tracker_stage_for_branch "$BRANCH")")"

update_tracker_status_best_effort "$ISSUE_NUMBER" "$TARGET_STATUS"
```

Called this way, the helper stays best-effort. It still names the board's
valid options when the Status is not one of them, but it returns `0`.
Orchestrated runners (Protocols 90 and 91) should use
`tracker-status-for.sh --apply` instead, or export
`WORKFLOW_TRACKER_STATUS_STRICT=true`. Then an option the board lacks is a
failure, which the run reports as a `missing_tracker_context` stop instead of
silent drift. See
[`tracker-status-mapping.md`](../tracker-status-mapping.md).

For manual debugging, call `workflow_github_project_item_for_issue <issue> <project-number> [config-file]` after sourcing `workflow-lib.sh`; it returns the project item ID, project ID, current Status, and current Type for exactly one issue.

### One-shot Type update and discovery

Use the shared Type helpers when GitHub Projects is the configured tracker:

<!-- workflow-shell-contract: bash-zsh -->
```bash
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source scripts/development-workflow/workflow-lib.sh

get_tracker_type_for_issue "$ISSUE_NUMBER"
# "Workflow" is a consumer-repository value here. In a framework-mode
# repository (template.is_template: true), pass "Feature", "Bug", or
# "Refactor" instead — add-backlog-item.sh and this helper's callers refuse
# Workflow in framework mode (#1583).
update_tracker_type_best_effort "$ISSUE_NUMBER" "Workflow"
list_open_workflow_type_issues
```

`get_tracker_type_for_issue` and `update_tracker_type_best_effort` use the same
targeted `repository.issue(...).projectItems` lookup as the Status helpers.
The targeted Type read honors `issue_tracker.custom_fields.type_field`, then
GitHub's native Issue Type, then `Custom Type`, `CustomType`, and `Type`.
Type writes remain limited to configured project fields; this does not add
native Issue Type mutation support.

The read helpers `get_tracker_status_for_issue`, `get_tracker_type_for_issue`
and `list_open_workflow_type_issues` accept an optional config file as their
last argument (#1806). With it, the provider, project number and Type field name
come from that file only: `AI_DEV_WORKFLOW_CONFIG_FILE` is not consulted, and a
file that does not exist reads as no tracker configured.
`GITHUB_PROJECT_NUMBER` still overrides the project number. Without the
argument, they use the config of the checkout that holds the scripts, and
`AI_DEV_WORKFLOW_CONFIG_FILE` can still select the Type field name. A script
that accepts `--repo-root` for the repository whose tracker it reads must pass
`"$(workflow_target_config_file "$repo_root")"` to each of these calls. That
function prints nothing for the scripts' own checkout, so a default run keeps
its sources.

`list_open_workflow_type_issues` fetches open issues first and then
cross-references a single project item-list result, so callers do not perform
one full-board scan per issue. It keeps Workflow-only filtering in every
repository mode; for release/retrospective "open
framework items" reads, use `list_open_framework_items.sh` instead — the
wrapper that returns every open item regardless of Type in a framework-mode
repository (see `05-prepare-release-protocol.md` and
`06-retrospective-protocol.md`).

Both reads are exhaustive (#1804). `gh issue list --limit` and
`gh project item-list --limit` are fetch caps, not complete queries, so the
shared helpers `workflow_gh_list_open_issues_exhaustive` and
`workflow_gh_project_items_exhaustive` repeat the read with a larger cap until
the result is complete. The project read uses the top-level `totalCount` that
`gh project item-list --format json` reports. That count reflects `--query`,
and a full fetch returns exactly that many items. When `totalCount` is
present, only it decides completeness: a response with fewer items than
`totalCount` is never accepted as complete. The hard bound is 64,000 records.
Past it, or when gh returns fewer items than its own `totalCount`, the wrapper
reports `issue_list_truncated` or `item_list_truncated`, and
`list_open_workflow_type_issues` warns and returns `[]`. Neither returns a
partial list. Board items join open issues by
repository and number, never by number alone. The item's repository comes
from `content.repository` (`owner/repo` in the live output), then from
`content.url`. An item from another repository on a shared organization
board never matches, and neither does an item that names no repository.

### Status values by workflow stage (Step 8b targets)

Do not type a target Status by hand. The canonical mapping in
[`tracker-status-mapping.md`](../tracker-status-mapping.md) defines it for every
workflow event. `tracker-status-for.sh` resolves it, and with `--apply` it also
performs the update above in strict mode:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/tracker-status-for.sh \
  --event ready-for-human-review --branch "$BRANCH" --apply --issue "$ISSUE_NUMBER"
```

When a requested Status is not one of the board's options, the helper prints
the board's valid options and a
`TRACKER_STATUS_UNRESOLVED ... reason=unknown_status_option` line.

### Caching field and option IDs

Field IDs and option IDs are stable within a project.
`update_tracker_status_best_effort` and `update_tracker_type_best_effort` cache
field metadata in memory for the current shell process after the first targeted
lookup, so repeated updates in the same run do not need repeated field metadata
queries. The Type cache is scoped by the configured classification field name.
Re-run the helper in a fresh shell if the project field configuration changes.

---

## Orchestrator Instructions (with GitHub Projects)

When the **Portfolio Orchestrator** has `gh` CLI access, it should:

1. Query project items by status to find items eligible for advancement
2. Check for linked issues or task lists for dependencies
3. Sort eligible items: due within 2 weeks -> priority -> creation date
4. Update the project item's Status field as stages complete

### Reading Project Items

**Performance note**: No-target discovery uses current open-issue identities,
bounded target reads and invocation-only classification, so retained terminal
history does not determine board-read cost. Use
`bash scripts/development-workflow/workflow-portfolio-scan.sh` rather than
cross-referencing an unrestricted board listing. Its report includes coverage,
reason, observed GraphQL spend/remaining/reset, skipped work and the usual
portfolio categories. The reserve defaults to 1000 via
`portfolio_scan.graphql_reserve`; partial/deferred outcomes preserve bounded
command capacity when the before budget is readable and no other consumer spends.

See [Protocol 90 Step 1a and adjacent terminal-item archival hygiene](../protocols/90-batch-orchestrate-work-protocol.md#terminal-item-archival-hygiene-beside-step-1a)
for the ordered budget matrix, unavailable/reset/concurrent-spend behavior,
safe Released/Cancelled archival, Merged/in-flight exclusions and restoration
of reopened cards. Archived org cards invisible to primary membership remain
unreadable on unsupported hosts or when outside the capped fallback response;
restore/reconcile manually. Exhaustive release/retrospective readers retain
their separate complete-board contract and are not portfolio scan entrypoints.

### Updating Status via GraphQL

Updating project item fields requires GraphQL. For agent and script use, prefer `update_tracker_status_best_effort` from `workflow-lib.sh`; it resolves the item ID through a targeted single-issue query and caches Status field metadata for the run.

If you must issue the GraphQL manually, do not use `gh project item-list` for a single issue. Resolve the item through the issue's projectItems connection:

```bash
gh api graphql \
  -f owner=<REPO_OWNER> \
  -f repo=<REPO_NAME> \
  -F issueNumber=<ISSUE_NUMBER> \
  -F projectNumber=<PROJECT_NUMBER> \
  -f query='
    query($owner: String!, $repo: String!, $issueNumber: Int!, $projectNumber: Int!) {
      repository(owner: $owner, name: $repo) {
        issue(number: $issueNumber) {
          projectItems(first: 50) {
            nodes {
              id
              project { id number }
              status: fieldValueByName(name: "Status") {
                ... on ProjectV2ItemFieldSingleSelectValue { name }
              }
              type: fieldValueByName(name: "Type") {
                ... on ProjectV2ItemFieldSingleSelectValue { name }
              }
            }
          }
        }
      }
    }' \
  | jq --argjson projectNumber <PROJECT_NUMBER> \
    '.data.repository.issue.projectItems.nodes[]
     | select(.project.number == $projectNumber)
     | {item_id: .id, project_id: .project.id, status: .status.name, type: .type.name}'
```

Then use the returned `project_id` with a Status field/option lookup and apply the mutation:

```bash
gh api graphql -f query='
  mutation {
    updateProjectV2ItemFieldValue(input: {
      projectId: "<PROJECT_ID>"
      itemId: "<ITEM_ID>"
      fieldId: "<STATUS_FIELD_ID>"
      value: { singleSelectOptionId: "<OPTION_ID>" }
    }) {
      projectV2Item { id }
    }
  }'
```

### Closing Issues

When a work item reaches **Merged** status, close the corresponding GitHub issue:

```bash
gh issue close <ISSUE_NUMBER>
```

### Release Milestones

For GitHub Issues and GitHub Projects providers, the release-stamp operation uses
GitHub Milestones as the native "shipped in version" marker.

Convention:

- Milestone titles match production tags, for example `v1.2.0`.
- `prepare-release-post-merge-cleanup.sh` creates a missing milestone when an
  explicit released issue set is supplied.
- The helper assigns the milestone to each shipped issue before or alongside the
  `Merged` -> `Released` project Status transition.
- After at least one issue is stamped, the helper closes the release milestone as
  part of post-merge cleanup.
- GitHub Projects can display the built-in Milestone field in board views, so no
  custom project field is required to group or filter shipped issues by release.

Release stamping is best effort. A milestone create or assignment failure is
reported in the cleanup summary as `STAMP_FAILED`, but it does not block the
existing tracker Status transition.

---

## Branch Naming with GitHub Issues

When a GitHub issue exists, use the issue number as the branch slug prefix:

| Branch type         | Pattern                                     | Example                            |
| ------------------- | ------------------------------------------- | ---------------------------------- |
| Spec                | `spec/<issue-number>-<slug>`                | `spec/42-user-auth`                |
| Implementation plan | `implementation-plan/<issue-number>-<slug>` | `implementation-plan/42-user-auth` |
| Feature             | `feature/<issue-number>-<slug>`             | `feature/42-user-auth`             |
| Refactor            | `refactor/<issue-number>-<slug>`            | `refactor/33-extract-auth-service` |
| Bug fix             | `fix/<issue-number>-<slug>`                 | `fix/56-login-redirect`            |
| Hotfix              | `hotfix/<issue-number>-<slug>`              | `hotfix/89-payment-crash`          |

The `<slug>` is a short kebab-case description derived from the issue title.

---

## Workflow: Advancing Statuses

The **Portfolio Orchestrator**, **Work Item Runner**, or stage agent updates the
project item Status at each stage transition. The transitions are defined once
in [`tracker-status-mapping.md`](../tracker-status-mapping.md): `dispatch`,
`ready-for-human-review`, `merged`, and `released`, each mapped per stage.
Resolve them with `scripts/development-workflow/tracker-status-for.sh`. Refactor
items have no spec, so they move from Backlog straight to Writing Plan.

---

## Automated Tracker Updates on PR Merge (GitHub Projects + GitHub Actions)

GitHub Projects-backed repositories may include a GitHub Actions workflow
(`.github/workflows/update-tracker-on-merge.yml`) that automatically updates the
GitHub Projects status whenever a workflow PR is merged to `develop`. This
automation applies only when `.ai-dev-workflow.yaml` declares
`issue_tracker.provider: github_projects` and the repository has configured the
project variables listed below.

For Linear-backed repositories, do not add this GitHub Projects workflow. Use
the Linear MCP/API closeout path described in [`linear.md`](linear.md) instead.
For GitHub Issues without Projects, PR merge cleanup can close issues, but there
is no Project Status field to update. This provider-specific scoping avoids the
stale-status problem that occurs between orchestrator runs in GitHub Projects
repositories without implying equivalent behavior for every tracker provider.

### Branch-to-status mapping

| Branch prefix           | Status after merge | Issue closed? |
| ----------------------- | ------------------ | ------------- |
| `spec/*`                | Spec Ready         | No            |
| `implementation-plan/*` | Plan Ready         | No            |
| `feature/*`             | Merged             | Yes           |
| `fix/*`                 | Merged             | Yes           |
| `refactor/*`            | Merged             | Yes           |
| `hotfix/*`              | Merged             | Yes           |
| `develop-<slug>`        | Graduation closeout fallback (same reconciler as Protocol 05b Step 5) | Via closeout helper |

Non-graduation mappings above are unchanged. Graduation heads no longer silently
skip: the workflow runs
`scripts/development-workflow/graduation-closeout-from-merged-pr.sh`, which
discovers slug/epic/deferral signals and invokes `graduation-closeout.sh`.

### How it works

1. Triggered on `pull_request` closed events targeting `develop` where `merged == true`
2. Extracts the branch prefix to determine the stage type
3. For non-graduation branches: extracts the issue number from the branch name (e.g., `fix/463-some-slug` → `463`)
4. Queries the GitHub Projects v2 GraphQL API to find the project item for that issue
5. Updates the `Status` field to the appropriate value
6. For implementation branches (`feature/*`, `fix/*`, `refactor/*`, `hotfix/*`): also closes the GitHub issue
7. For graduation heads (`develop-<slug>`): checks out the repo and runs the
   graduation closeout fallback instead of the per-issue status mapping

### Required configuration (GitHub Projects only)

This is a **bootstrap step**: a repository created from the template has none of
these set. Configure them once, before the first merge to `develop`.

Two repository variables (not sensitive):

| Variable         | Required | Description                                                                                    |
| ---------------- | -------- | ---------------------------------------------------------------------------------------------- |
| `PROJECT_NUMBER` | Yes      | The integer project number — the number in the project URL, e.g. `1` in `/users/<owner>/projects/1` |
| `PROJECT_OWNER`  | No       | The GitHub user or org owning the project (falls back to `github.repository_owner` when unset) |

<!-- workflow-shell-contract: bash-zsh -->

```bash
gh variable set PROJECT_NUMBER --body "1"
gh variable set PROJECT_OWNER --body "<your-github-username-or-org>"
```

One repository secret:

| Secret             | Required | Description                                                                          |
| ------------------ | -------- | -------------------------------------------------------------------------------------- |
| `GH_PROJECT_TOKEN` | Yes      | A personal access token with the `project` scope. The built-in `GITHUB_TOKEN` cannot write Projects v2 fields, so a PAT is required. |

Create the token at **Settings → Developer settings → Personal access tokens**,
then add it under **repository Settings → Secrets and variables → Actions → New
repository secret**, named exactly `GH_PROJECT_TOKEN`:

- **Classic token**: select the `project` scope (add `repo` if the repository is private).
- **Fine-grained token**: grant the organization or user permission
  **Projects: Read and write**, and scope it to this repository.

Verify with `gh variable list` and `gh secret list` — all three names must appear.

### Behavior when the project is not configured

Not configuring a project is a supported state. When `GH_PROJECT_TOKEN` or
`PROJECT_NUMBER` is missing, the workflow's `Check tracker configuration` step
records the gap as a job warning and step-summary note, and the tracker-update
and graduation-closeout steps are skipped — the merge check stays green.

This check must remain a separate step. `github-token` is a **required input**
of `actions/github-script`, so an empty `GH_PROJECT_TOKEN` makes the action fail
with `Input required and not supplied: github-token` before any guard inside the
`script:` body can run.

### Security model

- Projects v2 field writes use the `GH_PROJECT_TOKEN` PAT; everything else
  (reading PR metadata, closing issues) uses the built-in `GITHUB_TOKEN`
- Workflow permissions: `contents: read`, `pull-requests: read`, `issues: write`
- All external action SHAs are pinned to exact commit hashes (no floating `@v7` tags)

### Relationship to `post-merge-cleanup` (GitHub Projects only)

The GitHub Actions workflow and the `post-merge-cleanup` CLI command perform the same tracker
update logic. They are complementary:

- **GitHub Actions workflow**: runs automatically on every PR merge, no human action needed
- **`post-merge-cleanup` command**: run manually by a developer or orchestrator after merging;
  also handles local branch deletion and `develop` pull

If both are active, the tracker update from `post-merge-cleanup` is idempotent (same status
written twice is harmless). For implementation branches, cleanup also reasserts `Merged` after
closing the issue so a built-in "item closed" Project workflow cannot leave the item at
`Released`.

---

## Post-Merge Cleanup

When a PR is merged, the `post-merge-cleanup` command will:

1. Extract the issue number from the branch name (e.g., `feature/42-user-auth` -> `42`)
2. Apply the action appropriate for the branch type:
   - `spec/*`: issue stays open; update project item Status to **Spec Ready**
   - `implementation-plan/*`: issue stays open; update project item Status to **Plan Ready**
   - `feature/*`, `fix/*`, `refactor/*`, `hotfix/*`: close the GitHub issue (`gh issue close 42`) and update project item Status to **Merged** after close
3. Each tracker update is best-effort: if `GITHUB_PROJECT_NUMBER` is unset or the API call fails, a warning is logged and the script continues without aborting

---

## Release Post-Merge Cleanup

After a release branch has merged to both `main` and `develop`, use:

```bash
./scripts/development-workflow/prepare-release-post-merge-cleanup.sh vX.Y.Z --issues 101,102
```

This script:

1. Verifies both release PRs are merged before any branch deletion
2. Deletes `release/vX.Y.Z` on `origin` and locally (when safe)
3. Transitions explicit scoped issues from merged-to-integration to released-to-production

Status label defaults and overrides:

- `GITHUB_PROJECT_STATUS_MERGED` (default: `Merged`)
- `GITHUB_PROJECT_STATUS_RELEASED` (default: `Released`)

Use explicit issue numbers to avoid accidental broad transitions. Items not included in the shipped release should remain unchanged.

---

## Graduation Closeout Status

After an integration branch graduation PR merges from `develop-<slug>` to
`develop`, Protocol 05b Step 5 remains the **primary** closeout path:

<!-- workflow-shell-contract: bash-zsh -->
```bash
./scripts/development-workflow/graduation-closeout.sh \
  --slug <slug> \
  --graduation-pr <graduation-pr-number> \
  --epic <epic-id>
```

`--epic` is a GitHub issue number for this GitHub Projects integration. When a
repository uses `issue_tracker.provider: linear` instead, pass a native Linear
ID (e.g. `LEA-326`); a bare number fails closed so closeout cannot treat the
numeric suffix as a GitHub issue. Both closeout scripts accept `--dry-run` to
print planned mutations without applying them.

Merge-time automation is a **fallback**: `update-tracker-on-merge.yml` invokes
`graduation-closeout-from-merged-pr.sh` for merged graduation heads, which
discovers the slug/epic and calls the same reconciler (no workflow argument
change; GitHub Projects behavior stays identical). Operator controls:

- CLI `--defer-epic-close` / `--exclude-issue` / `--dry-run` on Step 5
- Durable epic label `defer-epic-close` (applied automatically when Step 5 uses
  `--defer-epic-close`; also honored when present before automation runs)
- Sub-item skip labels already honored by the reconciler (`optional`,
  `deferred`, `cancelled`, `excluded-from-graduation`,
  `exclude-from-graduation`)

The helper validates that the graduation PR already merged from
`develop-<slug>` to `develop`, then reconciles delivered planned sub-items
before closing the parent epic. Under GitHub Projects it discovers planned work
from native GitHub sub-issues, the legacy `integration-branch:<slug>` label
fallback, and **live** closing keywords in merged PRs that targeted
`develop-<slug>`. For those keywords, closeout renders each merged PR title and
body separately through GitHub's GFM markdown API (`gh api markdown`), extracts
visible text outside `<pre>` / `<code>`, then applies the shared
`closing_keyword_live_refs` matcher (same regex as post-merge cleanup). Keywords
inside rendered code and cross-repo `owner/repo#N` are ignored; plain-prose
`Closes #N` still counts. When the markdown API fails or returns unusable output
for a PR, that PR contributes no text-derived references
(`CLOSEOUT_TEXT_REFS_UNAVAILABLE`) — closeout never falls back to scanning raw
markdown. This path requires markdown API access; post-merge cleanup behavior is
unchanged. If discovery is incomplete or no delivered sub-items can be
identified, closeout fails and holds the parent epic open.

For each delivered sub-item, it closes the GitHub issue when needed and then
reasserts the terminal Project status so built-in GitHub Projects close
automation cannot leave stale tracker state behind. Closed but non-terminal
items receive only the Project status update. Already terminal items are
reported without moving them backward. Optional, deferred, cancelled, or
explicitly excluded sub-items remain open and are listed for human disposition.

Terminal status is resolved in this order:

- `GITHUB_PROJECT_STATUS_GRADUATED`
- `GITHUB_PROJECT_STATUS_MERGED`
- `Merged`

Use `GITHUB_PROJECT_STATUS_GRADUATED=Done` or
`GITHUB_PROJECT_STATUS_GRADUATED=Released` in repositories whose Project board
uses those labels for completed graduation work. The configured option must
exist in the Project `Status` field. If closeout prints
`GRADUATION_CLOSEOUT_RESULT=failed`, repair the listed `failed` items or
discovery problem and rerun the helper before treating the graduation as
complete.

---

## Prerequisites

- **`gh` CLI** authenticated with a token that has `project` and `repo` scopes:
  ```bash
  gh auth login
  # Verify access:
  gh project list --owner <OWNER>
  ```
- **Project number** — find it via `gh project list --owner <OWNER>` or from the project URL

---

## Custom Fields

The `issue_tracker.custom_fields` flat map in `.ai-dev-workflow.yaml` is
available for provider-specific configuration extensions. For the
`github_projects` provider, workflow scripts currently recognize:

| Key | Purpose |
| --- | --- |
| `type_field` | Overrides the GitHub Projects classification field name used by Type helpers, for example `Custom Type`. |

Key points:

- The `project_number` field is a standard top-level `issue_tracker` field — it is not a custom field and must remain under `issue_tracker` directly, not under `custom_fields`.
- Unrecognized keys placed under `custom_fields` are silently ignored by current GitHub Projects scripts.
- Future provider-specific fields (e.g., additional project metadata) may be added here as the integration evolves.

Read the `workflow_issue_tracker_custom_field` helper documentation in `scripts/development-workflow/workflow-lib.sh` for the parsing API available to future consumers.

---

## Without GitHub Projects

If you don't use GitHub Projects, the **Portfolio Orchestrator** asks the human:

> "What should I work on next? Please provide:
>
> - Feature name and slug
> - Path: Full Pipeline / Refactor / Fast Track / Hotfix
> - Priority context (if any)
> - Dependencies (if any)"

This works fine for small teams or early-stage projects.
