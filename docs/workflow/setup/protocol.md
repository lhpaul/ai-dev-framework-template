# Protocol: Project Setup (Onboarding)

**Agent role**: Project Setup
**Purpose**: Guide a structured conversation to generate all project-specific documentation and configure the framework for a new project.

This protocol is **tool-agnostic**. It is invoked via:

- Claude Code: `project-setup` agent
- Cursor: `/setup-project` command
- Any other AI tool: "Follow the setup protocol at `docs/workflow/setup/protocol.md`"

---

## Overview

When a team clones this template, the project-specific docs (`docs/project/`) are empty placeholders, `AGENTS.md` has a generic project description, and `docs/best-practices/STACK-SPECIFIC.md` is empty.

This protocol fills all of that in through a structured conversation with the human. At the end, the AI commits the generated docs to a setup branch and opens a PR.

Setup includes an optional design step (Step 8.5) that can start the project's HTML mockup tree and record the design opt-in; a project without a user interface answers no and is unaffected.

Estimated time: 20–45 minutes depending on project complexity.

---

## Step 0: Repository Mode Selection

Before asking project-specific questions, determine which repository mode this
setup run is targeting:

| Mode | Use when | Skeleton to inspect |
| --- | --- | --- |
| `single_repo` | One repository owns tracker work, specs, plans, implementation branches, PRs, CI, reviewer-loop checks, and releases. This is the default path. | Current repository root |
| `workflow_hub` | One repository coordinates workflow for one or more product repositories. | `template/workflow-hub/` |
| `product_repo` | A product repository receives routed implementation work from a workflow hub and owns product code validation. | `template/product-repo-injection/` |

Ask:

> "Which repository mode are we setting up: `single_repo`, `workflow_hub`, or
> `product_repo`?"

If the user is unsure, recommend `single_repo` unless they already have a
separate workflow hub or are explicitly splitting workflow coordination from
product code repositories.

Rules:

- The current root template remains the valid `single_repo` setup path.
- `workflow_hub` setup should inspect `template/workflow-hub/` and
  `docs/workflow/development-workflow/repository-modes.md` before generating
  docs or configuration.
- `product_repo` setup should inspect `template/product-repo-injection/` and
  must not copy hub-owned tracker artifacts, historical specs, implementation
  plans, or hub-only smoke runbooks unless a later workflow explicitly marks a
  specific artifact as required.
- Skeleton inspection is passive. It must not run sync, copy files, update a
  tracker, or inject content by itself.
- Record the selected mode in `.ai-dev-workflow.yaml` when workflow
  configuration is generated. Omitting `mode` remains equivalent to
  `single_repo`.

---

## Step 1: Introduction

Begin the conversation with:

> "Welcome! I'll help you set up the AI dev framework for your project. We'll
> first confirm whether this is a `single_repo`, `workflow_hub`, or
> `product_repo` setup, then go through the questions needed to generate your
> project documentation. You can answer as much or as little as you know right
> now — we can refine everything later.
>
> Let's start with the basics. What is the name of this project and what does it do?"

---

## Step 2: Business Domain

Ask the following questions to fill `docs/project/1-business-domain.md`. Ask them conversationally — not as a checklist dump. Adapt based on answers.

**Core questions**:

- What does this product do? What problem does it solve?
- Who are the main users? What roles exist?
- What are the core entities (the main "things" the system manages)?
- What are the key business rules or constraints that always apply?
- Is there any domain-specific vocabulary the team uses that I should know?
- What is explicitly **out of scope** for this product (now or ever)?

**Probe if needed**:

- Are there different user permissions or access levels?
- Are there any status lifecycles (e.g., an order goes from pending → active → completed)?
- Are there any third-party systems this integrates with?

---

## Step 3: Repository Architecture

Ask the following to fill `docs/project/2-repo-architecture.md`:

- Is this a monorepo or a single app?
- What are the top-level directories and what does each contain?
- Are there shared packages or libraries? What do they do and who uses them?
- What are the key development commands (install, dev server, build, test, lint)?
- How is the project deployed? Any special deployment steps?

---

## Step 4: Software Architecture & Tech Stack

Ask the following to fill `docs/project/3-software-architecture.md`:

**Stack**:

- What language(s) are used?
- What frameworks or runtimes? (e.g., Next.js, Django, Rails, Spring Boot)
- What does the frontend use? (framework, styling, component library)
- What does the backend use? (framework, ORM, API style)
- How is authentication handled?
- Where is the project hosted?
- What CI/CD tooling is used?

**Architecture decisions**:

- Any major architectural decisions already made that I should know about?
- How are environments structured (local / staging / production)?
- Any external services or third-party APIs integrated?

**Security**:

- Where is authorization enforced? (database level, API layer, frontend)
- Any specific security model I should know about?

---

## Step 5: Database Model (Conditional)

Ask:

- Does this project use a database?

If yes:

- What database engine? (PostgreSQL, MySQL, MongoDB, SQLite, etc.)
- How is the schema managed? (migrations, ORM, manual)
- What are the main tables/collections and their purpose?
- How is data access controlled? (RLS, application-level auth, etc.)
- Is there seed data? How is it loaded?

If no: skip this section and note that `docs/project/4-database-model.md` can be deleted.

---

## Step 6: Stack-Specific Best Practices

Based on the tech stack identified in Step 4 and the database info from Step 5, generate stack-specific best practices using the coordinator + detail-files pattern.

Ask:

- Are there any coding conventions already established on the team I should document?
- Any patterns you want to enforce or avoid?
- Any linting rules or formatters configured?

Then generate the following files:

**`docs/best-practices/STACK-SPECIFIC.md`** (always generated) — coordinator document with:

- **Stack Summary**: one-line list of all technologies used
- **Best Practices by Technology**: table linking to the `stack/` files below
- **Quick Reference**: the 5–10 most important cross-cutting rules for the project (the "always remember" list)

**`docs/best-practices/stack/[technology].md`** (one file per technology area) — detail documents covering:

- Naming conventions specific to that technology
- Recommended patterns and when to use them
- Anti-patterns to avoid and why
- Concrete examples where the rule isn't obvious

Generate one file per distinct technology area. Typical areas:

| Area                                                 | Generate if...                                               |
| ---------------------------------------------------- | ------------------------------------------------------------ |
| Language (e.g., `typescript.md`, `python.md`)        | Always                                                       |
| Primary framework (e.g., `nextjs.md`, `django.md`)   | Always                                                       |
| Styling system (e.g., `tailwind.md`, `scss.md`)      | Project has a UI layer                                       |
| Database/ORM (e.g., `postgresql.md`, `prisma.md`)    | Project has a database                                       |
| API style (e.g., `rest.md`, `graphql.md`, `trpc.md`) | Project has an API with design conventions worth documenting |

Name each file after the specific technology, not the category (e.g., `typescript.md` not `language.md`).

---

## Step 7: Optional Integrations

Ask:

- If this is a `workflow_hub`, what product repositories should it know about?
  Capture stable non-secret identity only: `name`, `github_repo` or `git_url`,
  default branch, role, scope, and tracker hints.
- If this is a `product_repo`, which workflow hub owns portfolio state for this
  product repository? Capture `github_repo` or `git_url`.
- Do you use an issue tracker? (Linear, GitHub Issues, Jira, Notion, other, none)
- What Git hosting / pull-request platform do you use? (GitHub, GitLab, Bitbucket, other)
- What browser automation tool, if any, should the workflow assume for smoke tests? (Cursor browser MCP, Playwright MCP, Playwright CLI, other, none)
- Do you want to use automated PR review? (Greptile, Devin, both, other, none)
- Which internal AI reviewers should run on draft PRs before external review? (Claude, Codex, both, other, none — default: Claude only)
- Do you want branch-based CI/CD deployments? (yes/no)
  - If yes: what is the deploy branch strategy (`develop` -> non-production, `main` -> production, or custom)?
  - What deployment provider/tool should downstream repos wire in? (or `TBD`)
  - What GitHub Environments and secret names are required? (names only, never secret values)
- Do you use any MCP servers with your AI tool? (for context: Supabase, database access, etc.)

Document the answers and point to the relevant integration docs:

- Issue tracker → `docs/workflow/development-workflow/integrations/linear.md` (or note the alternative)
- Automated review → `docs/workflow/development-workflow/integrations/greptile.md` and/or `docs/workflow/development-workflow/integrations/devin.md`
- CI/CD deployment placeholders → `docs/workflow/development-workflow/integrations/ci-cd-deployment.md` (if enabled)

If the user selects any workflow integration providers, generate `.ai-dev-workflow.yaml` at the repo root. Prefer the versioned nested schema:

```yaml
schema_version: 2

mode: single_repo

review:
  on_draft:
    runner:
      - codex
    github:
      - pr-agent
  on_ready:
    github:
      - greptile

issue_tracker:
  provider: linear

vcs:
  provider: github

browser_automation:
  provider: cursor_ide_browser_mcp
```

Rules:

- Include only the sections the user actually chose.
- Include `mode` when the user selected `workflow_hub` or `product_repo`. For
  `single_repo`, including `mode: single_repo` is allowed but not required.
- For `workflow_hub`, include `workflow_hub.product_repos[]` only with stable
  non-secret fields.
- For `product_repo`, include `product_repo.workflow_hub` with the hub identity.
- Keep the file declarative; do not store secrets or tokens in it.
- `review.on_draft.runner` is consumed by the Step 7a internal review gate protocol.
- `review.on_draft.github` and `review.on_ready.github` are consumed by
  `pr-review-loop.sh` for external automated PR review.
- If the file is absent, or both GitHub review lists are omitted or empty,
  automated PR review is treated as not configured and the review loop reports
  `skipped`.

---

## Step 8: Workflow Configuration

Ask:

- Do you have a `develop` branch or do you work directly off `main`?
  - If `develop`: the workflow uses `develop` as the base branch
  - If `main` only: replace `develop` with `main` throughout the workflow docs
- Is there anything in the workflow (spec stage, plan stage, fast track criteria) you want to adjust for your team?

Note any customizations needed in `AGENTS.md` or the workflow docs.

---

## Step 8.5: Design Mockups (Optional)

This step is optional. It asks whether the project has a user interface and,
if the team wants HTML mockups, sets up the project's design tree from the
template's scaffold and records the opt-in `design` block (see the
[HTML Mockup Framework](../development-workflow/mockup-framework.md)).
Answering no leaves the project exactly as setup leaves it without this step.
The step writes nothing before the approval gate (Step 9); the only writes
happen in Step 10.6. It never runs in the template repository itself.

### Outcomes

Every run of the step ends in exactly one outcome. The rows are evaluated in
order and the first match decides:

| # | Situation | Outcome |
| --- | --- | --- |
| 1 | Setup runs in the template repository itself, not in a project created from it | Not offered |
| 2 | The workflow configuration file exists but cannot be read or parsed, or is not in block style | Not set up (configuration unreadable) |
| 3 | The project already has a `design` block (valid or invalid), or a file or folder at the design root (the default `design/`, and also a named root once it is named) | Already present |
| 4 | The person answers that the project has no UI, or is not sure | Skipped (no UI) |
| 5 | The person declines the step, gives no valid answer, or drops the design step at the approval gate | Declined |
| 6 | The chosen home is another repository | Recorded for another repository |
| 7 | The home is this repository and the scaffold is absent or incomplete | Not set up (scaffold unavailable) |
| 8 | None of rows 1 to 7 apply | Set up |

Only Set up changes the repository's design files or workflow configuration.

The table is applied at three points:

1. **When the step starts**, only rows 1 to 3 are evaluated, with the start
   snippet below. If one matches, that is the outcome and no design question
   is asked. Otherwise the step is awaiting answers; row 8 is never decided
   here.
2. **When the answers are complete** (each question answered with a valid
   option, or ended because the person stopped answering), rows 3 to 7 are
   evaluated with the answers check below. If one matches, that is the
   outcome. Otherwise the approval summary shows Set up as pending approval.
3. **Immediately before setup writes files after approval**, rows 2, 3 and 7
   are evaluated again by the Step 10.6 write snippet. If one matches, that
   row's outcome applies and nothing is written. Otherwise the outcome is Set
   up.

At every point, row 3 tests the default `design/`; at points 2 and 3 it also
tests a named root. Something at `design/` is Already present even when the
person named another root.

**Template repository.** Row 1 matches only when the versioned configuration
declares `template.is_template: true` **and** the GitHub repository of the
`origin` remote is `lhpaul/ai-dev-framework-template`, in any letter case. A
project created from the template keeps the inherited `is_template: true`
until setup replaces it, but has its own remote, so it is offered the step.

**Configuration not in block style.** A configuration whose first line that
is neither blank nor a comment starts with `{` or `[` (a flow mapping) is
row 2 even when it can be read, because setup only appends to a
configuration and never rewrites one.

### Start snippet (evaluation point 1)

Run from the repository root:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
source scripts/development-workflow/workflow-lib.sh
is_template="$(workflow_template_is_template .ai-dev-workflow.yaml)"
origin_repo="$(workflow_github_repo_from_git_url "$(git remote get-url origin 2>/dev/null || true)" || true)"
origin_repo="$(printf '%s' "$origin_repo" | tr '[:upper:]' '[:lower:]')"
if [ "$is_template" = true ] && [ "$origin_repo" = "lhpaul/ai-dev-framework-template" ]; then
  echo "DESIGN_STEP_START=not_offered"; exit 0
fi
first=""
if [ -f .ai-dev-workflow.yaml ]; then
  bom=$'\357\273\277'
  first="$( { IFS= read -r l1 || [ -n "$l1" ]; printf '%s\n' "${l1#"$bom"}"; cat; } \
    < .ai-dev-workflow.yaml | awk 'NF && substr($1, 1, 1) != "#" { print; exit }' || true)"
  first="${first#"${first%%[![:space:]]*}"}"
fi
opt_in="$(workflow_design_opt_in "$PWD")"
if grep -q '^DESIGN_PROBLEM=configuration:' <<<"$opt_in"; then
  echo "DESIGN_STEP_START=config_unreadable"
elif case "$first" in '{'*|'['*) true ;; *) false ;; esac; then
  echo "DESIGN_STEP_START=config_unreadable"
elif grep -Eq '^DESIGN_OPT_IN=opted_in$|^DESIGN_OPT_IN=invalid$' <<<"$opt_in" \
  || [ -e design ] || [ -L design ]; then
  echo "DESIGN_STEP_START=already_present"
else
  echo "DESIGN_STEP_START=awaiting_answers"
fi
```

`not_offered`, `config_unreadable` and `already_present` end the step with
that outcome; ask no design question. `awaiting_answers` continues with the
questions.

### Questions

Ask one question at a time, in this order. An answer that is not one of the
offered options is asked again. If the person stops answering, or gives no
valid answer, the outcome is Declined.

1. **User interface.** "Does this project have a user interface? (yes / no /
   not sure)". No or not sure ends the step as Skipped (no UI).
2. **Set up now.** "Do you want to set up HTML design mockups now? This step is
   optional; answering no leaves the project unchanged. (yes / no)". No ends
   the step as Declined.
3. **Home.** Ask the home question from
   [Choosing the home and kind](../development-workflow/mockup-framework.md#choosing-the-home-and-kind),
   with its options and consequences as written there.
4. **This repository.** "Will the design tree live in this repository? (yes /
   no)". On no, ask for the home repository's name (optional, any text) and
   skip questions 5 to 7: the outcome will be Recorded for another
   repository.
5. **Design root.** "The design tree goes in `design/`. Keep `design/`, or
   name another folder (a path relative to the repository root)?" For a named
   folder, run the answers check below with `DESIGN_ROOT_ANSWER` set to the
   answer, at once:
   - `already_present`: the outcome is Already present; ask nothing more.
   - `ask_again`: say why (`DESIGN_DETAIL`) and ask again. An absolute path, a
     drive prefix such as `C:design`, a `..` segment (with `/` or `\` as the
     separator, as in `..\outside`), a folder under a symlink, or a path that
     resolves outside the repository is never accepted.
   - `ready`: use `DESIGN_ROOT_PATH` as the design root from now on. A
     backslash is read as a folder separator, so `ui\design` becomes
     `ui/design`.
6. **Kind.** Ask the kind question from
   [Choosing the home and kind](../development-workflow/mockup-framework.md#choosing-the-home-and-kind).
7. **Repository type.** Confirm one layout from the Step 3 answers: Monorepo
   apps (a monorepo), Single app (a single app) or Knowledge repo (always,
   when the home is Knowledge repository). Ask when Step 3 does not settle
   it. For Monorepo apps and Knowledge repo, ask for the app names; they are
   recorded in the Project sections only.

### Answers check (evaluation point 2)

When the answers are complete, run the answers check, with
`DESIGN_ROOT_ANSWER` set to the named design root, or unset for the default
`design/`:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
source scripts/development-workflow/workflow-lib.sh
answer="${DESIGN_ROOT_ANSWER-design}"
root_check="$(python3 -I -c '
import os, posixpath, re, sys
repo, answer = sys.argv[1], sys.argv[2]
def say(result, detail):
    print("ROOT_CHECK=" + result)
    print("ROOT_DETAIL=" + detail)
    sys.exit(0)
if not answer.strip():
    say("invalid", "the answer is empty")
if any(ord(c) < 32 or ord(c) == 127 for c in answer):
    say("invalid", "the answer has a control character")
slashed = answer.replace("\\", "/")
if slashed.startswith("/") or re.match(r"[A-Za-z]:", answer):
    say("invalid", "the path is absolute")
if ".." in slashed.split("/"):
    say("invalid", "the path has a .. segment")
path = posixpath.normpath(slashed)
if path == ".":
    say("invalid", "the path is the repository root")
if os.path.lexists(os.path.join(repo, path)):
    say("exists", path)
parts = path.split("/")
for i in range(1, len(parts)):
    prefix = "/".join(parts[:i])
    if os.path.islink(os.path.join(repo, prefix)):
        say("symlink", prefix + " is a symlink")
    if os.path.lexists(os.path.join(repo, prefix)) and not os.path.isdir(os.path.join(repo, prefix)):
        say("invalid", prefix + " is not a folder")
real_repo = os.path.realpath(repo)
if not os.path.realpath(os.path.join(repo, path)).startswith(real_repo + os.sep):
    say("outside", "the path resolves outside the repository")
say("ok", path)
' "$PWD" "$answer")"
result="$(printf '%s\n' "$root_check" | sed -n 's/^ROOT_CHECK=//p')"
detail="$(printf '%s\n' "$root_check" | sed -n 's/^ROOT_DETAIL=//p')"
opt_in="$(workflow_design_opt_in "$PWD")"
if grep -q '^DESIGN_OPT_IN=opted_in$' <<<"$opt_in" \
  || { grep -q '^DESIGN_OPT_IN=invalid$' <<<"$opt_in" \
       && ! grep -q '^DESIGN_PROBLEM=configuration:' <<<"$opt_in"; }; then
  echo "DESIGN_ANSWERS_CHECK=already_present"
  echo "DESIGN_DETAIL=the configuration already has a design block"
  exit 0
fi
# Row 3 for the default root too, also when a named root was given.
if [ -e design ] || [ -L design ]; then
  echo "DESIGN_ANSWERS_CHECK=already_present"
  echo "DESIGN_DETAIL=something already exists at design"
  exit 0
fi
case "$result" in
  exists)
    echo "DESIGN_ANSWERS_CHECK=already_present"
    echo "DESIGN_DETAIL=something already exists at $detail"
    exit 0 ;;
  ok) ;;
  *)
    echo "DESIGN_ANSWERS_CHECK=ask_again"
    echo "DESIGN_DETAIL=$detail"
    exit 0 ;;
esac
echo "DESIGN_ANSWERS_CHECK=ready"
echo "DESIGN_ROOT_PATH=$detail"
missing=""
for f in README.md tokens.json mockups/README.md mockups/shared/viewer.js \
  mockups/shared/viewer.css mockups/example-app/index.html \
  mockups/example-app/mockup-manifest.js mockups/example-app/exports/overview.svg; do
  p="template/design-scaffold/design/$f"
  if [ ! -f "$p" ] || [ -L "$p" ]; then missing="$p"; break; fi
done
if [ -n "$missing" ]; then
  echo "DESIGN_SCAFFOLD=incomplete"
  echo "DESIGN_SCAFFOLD_MISSING=$missing"
else
  echo "DESIGN_SCAFFOLD=complete"
fi
```

Then decide, in order:

1. `DESIGN_ANSWERS_CHECK=already_present`: Already present.
2. The person answered no UI or not sure: Skipped (no UI).
3. The person declined, or gave no valid answer: Declined.
4. The home is another repository: Recorded for another repository.
5. `DESIGN_SCAFFOLD=incomplete`: Not set up (scaffold unavailable), naming
   `DESIGN_SCAFFOLD_MISSING`.
6. Otherwise: Set up, pending approval.

The scaffold is complete when every file tracked under
`template/design-scaffold/design/` is present as a regular file. The answers
check and the Step 10.6 write snippet list those eight files; update both
lists whenever the scaffold's tracked files change.

### What each outcome reports

- **Not offered**: the step does not run in the template repository itself.
  If this is a new project whose `origin` still points at the template,
  re-point `origin` to the project's own repository and run the start
  snippet again.
- **Not set up (configuration unreadable)**: repair `.ai-dev-workflow.yaml`
  first, then opt in. When the file is readable but not in block style,
  rewrite it in block style and run setup again.
- **Already present**: nothing was changed. [Adoption in an
  existing repository](../development-workflow/mockup-framework.md#adopting-the-framework-in-an-existing-repository)
  compares an existing design tree and block with the framework.
- **Skipped (no UI)** and **Declined**: nothing was changed. The team can opt
  in later through
  [adoption in an existing repository](../development-workflow/mockup-framework.md#adopting-the-framework-in-an-existing-repository).
- **Recorded for another repository**: the home, the named home repository
  when given, and the instruction to run the design step there: project setup
  when that repository is new,
  [adoption in an existing repository](../development-workflow/mockup-framework.md#adopting-the-framework-in-an-existing-repository)
  when it already exists.
- **Not set up (scaffold unavailable)**: the home and kind chosen, the reason
  (a missing scaffold file, or the failing command after approval), and where
  to get the scaffold: the reference's
  [Starting from the scaffold](../development-workflow/mockup-framework.md#starting-from-the-scaffold)
  section and its scaffold link.
- **Set up**: the design root, home, kind, repository type, apps and the
  files created, and the Step 12 bootstrap checklist.

---

## Step 9: Approval Gate

Summarize everything collected:

> "Here's what I've gathered:
>
> - **Project**: [name and description]
> - **Stack**: [summary]
> - **Repo structure**: [summary]
> - **Database**: [yes/no + engine]
> - **Integrations**: [list]
> - **Branch strategy**: [develop / main]
> - **Deployment strategy**: [enabled/disabled + branch->environment mapping + provider/tool + required environment secret names]
> - **Design**: [Step 8.5 outcome label; when they apply: home, kind, design root, repository type, apps, named home repository; and the outcome's instruction or reason from "What each outcome reports" in Step 8.5]
>
> I'll now generate the following files:
>
> - `docs/project/1-business-domain.md`
> - `docs/project/2-repo-architecture.md`
> - `docs/project/3-software-architecture.md`
> - `docs/project/4-database-model.md` (or note deletion if no DB)
> - `docs/best-practices/STACK-SPECIFIC.md` (coordinator)
> - `docs/best-practices/stack/[technology].md` × [N] files (one per technology area)
> - Updated `AGENTS.md`
> - `.ai-dev-workflow.yaml` (if integrations were selected, or to hold the design block)
> - Design tree at [design root] and the `design` block in `.ai-dev-workflow.yaml` (Set up only)
>
> Shall I proceed?"

Wait for explicit approval.

**Design answers at the gate.** The person may correct a design answer here.
A correction runs the Step 8.5 answers check again on the full set of answers
(and the named-root check for a new root) before the summary is shown again,
so a corrected home, root or kind cannot skip an outcome row. Dropping the
design step here makes its outcome Declined.

---

## Step 10: Generate Files

Generate all files using the information collected. Follow the placeholder structure in each file.

**Quality rules**:

- Fill in real content based on the conversation — do not leave placeholder text where real content is known
- Where information is missing, use `> TODO: [specific question]` so the team knows what to fill in
- Keep docs concise — they will be read by AI agents on every task, so clarity and brevity matter
- Cross-reference between docs where relevant (e.g., `3-software-architecture.md` references `4-database-model.md`)
- `STACK-SPECIFIC.md` must have a complete table with working links to all `stack/` files generated
- Each `stack/[technology].md` must contain real conventions for that technology — not generic placeholders
- The Quick Reference section in `STACK-SPECIFIC.md` must reflect the project's actual priorities, not generic advice

**Update `AGENTS.md`**:

- Fill in the Project Overview section with the project description
- Fill in the Repository Structure section with a real directory tree
- Fill in the Common Commands section with the actual commands
- Update the Troubleshooting section with any project-specific tips mentioned
- Remove the "template overrides" block from the Git & Branching section (the "No `develop` branch" rule), as that only applies to the framework repository itself

---

## Step 10.5: Reset Inherited Retrospective Metrics Logs

**Self-protection (check this first, before anything else in this step)**:
this step only ever applies within a freshly bootstrapped downstream
project's own working copy. It is never appropriate to run this step against
the upstream template repository itself.

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
if grep -Eq '^\s*is_template:\s*true\s*$' .ai-dev-workflow.yaml 2>/dev/null; then
  echo "template.is_template: true — skipping Step 10.5 entirely (this is the template repository itself)."
  exit 0
fi
```

If `template.is_template` is `true`, **stop here and skip the rest of this
step** regardless of row counts — do not run the count, prompt, archive, or
reset commands below. The template's own rows are its genuine history, not
inherited data. Only continue past this point when the flag is absent or
`false`.

The template repository's own `docs/workflow/retro-metrics.md` and
`docs/workflow/retro-metrics-platforms.md` describe the **template
repository's own** batch/retrospective history. When a project is bootstrapped
from the template (cloned, or created via "Use this template"), these files
are copied verbatim along with everything else, so a freshly bootstrapped
project may already contain rows that describe someone else's PR history, not
this project's. Left in place, `06b-meta-retrospective-protocol.md` would
trend that inherited data as if it were this project's own, and the project's
first genuine retrospective row would be silently appended after it with
nothing distinguishing the two (see issue reference: retro-metrics.md ships to
downstream projects with another project's history).

**Check for inherited data** (a freshly-initialized file has 0 rows). Fails
closed — a missing file is reported explicitly rather than silently skipped.
`retro-metrics-platforms.md` can accumulate more than one header/separator
block over time (a new one is written whenever the configured platform set
changes — see `append_compare_metrics_row` in `pr-review-loop.sh`), so the
counter locates the **most recent** separator line and counts only the rows
below it — the ones that describe this project's actual runs under the
current schema:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
for f in docs/workflow/retro-metrics.md docs/workflow/retro-metrics-platforms.md; do
  if [ ! -f "$f" ]; then
    echo "$f: not found (skipping)"
    continue
  fi
  last_sep_line="$(grep -nE '^\| *-+' "$f" | tail -1 | cut -d: -f1 || true)"
  if [ -z "$last_sep_line" ]; then
    echo "$f: no table header found yet (0 data rows)"
    continue
  fi
  total_lines="$(wc -l < "$f" | tr -d ' ')"
  echo "$f: $(( total_lines - last_sep_line )) existing data row(s)"
done
```

**If both files report 0 rows**: nothing to do — skip the rest of this step.

**If either file reports 1 or more rows**: tell the human, for example:

> "`docs/workflow/retro-metrics.md` already contains N row(s) describing PR/batch
> history. Since this is a fresh project, these almost certainly describe the
> template repository's own history, not yours — carrying them forward would
> mislead the meta-retrospective protocol's trend analysis. I recommend
> archiving them to `docs/workflow/retro-metrics.inherited-<date>.md` (nothing
> is deleted) and resetting the tracked file to header-only so your own
> retrospectives start a clean, accurate log. Proceed? (recommended: yes)"

Ask the same question for `retro-metrics-platforms.md` if it also reports rows.
**Do not archive or reset either file without an explicit "yes" from the human
for that specific file** — this is a project-owned log, and a human who
deliberately wants to keep the inherited rows (for example, a fork of an
established downstream project rather than a fresh bootstrap) must be able to
decline.

**On explicit approval**, for each approved file: archive first, refusing to
overwrite an existing archive from an earlier attempt, and only reset once the
archive is confirmed written — if archiving fails or an archive already
exists, stop before touching the tracked file:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
today="$(date +%Y-%m-%d)"
archive="docs/workflow/retro-metrics.inherited-${today}.md"
if [ -e "$archive" ]; then
  echo "ERROR: archive destination already exists: $archive — refusing to overwrite. Resolve manually (e.g. rename the prior archive) before re-running this step." >&2
  exit 1
fi
cp docs/workflow/retro-metrics.md "$archive"
# Reset: keep the preamble and the MOST RECENT header/separator block (the
# current schema — do not assume there is only one; retro-metrics-platforms.md
# in particular can have several when platform configuration changed over
# time), and drop everything below that block. Keeping only the first block
# would leave a stale schema and orphan a later, currently-active header.
last_sep_line="$(grep -nE '^\| *-+' docs/workflow/retro-metrics.md | tail -1 | cut -d: -f1 || true)"
if [ -z "$last_sep_line" ]; then
  echo "ERROR: no table header separator found in docs/workflow/retro-metrics.md — refusing to reset an unexpected file format." >&2
  exit 1
fi
sed -n "1,${last_sep_line}p" docs/workflow/retro-metrics.md > docs/workflow/retro-metrics.md.tmp \
  && mv docs/workflow/retro-metrics.md.tmp docs/workflow/retro-metrics.md
```

Apply the equivalent commands for `docs/workflow/retro-metrics-platforms.md`
when approved (same archive-then-reset pattern, substituting the file name).
Verify each reset file still has its header/preamble intact and zero data
rows before continuing, then include the archive file(s) and reset file(s) in
the Step 11 commit below.

---

## Step 10.6: Set Up the Design Tree (Set up only)

Skip this step unless the Step 8.5 outcome is Set up, pending approval. Run it
after the Step 10 files are written, so a `.ai-dev-workflow.yaml` generated in
Step 10 already exists and receives the block.

Set the answers as environment variables for both snippets:

| Variable | Value |
| --- | --- |
| `DESIGN_ROOT_PATH` | `design`, or the `DESIGN_ROOT_PATH` the answers check reported for a named root |
| `DESIGN_HOME` | `knowledge` or `product` |
| `DESIGN_KIND` | `design-intent` or `reproduction` |
| `DESIGN_LAYOUT` | `monorepo_apps`, `single_app` or `knowledge_repo` |
| `DESIGN_PRODUCT` | The product name |
| `DESIGN_APPS` | The app names, comma-separated (Monorepo apps and Knowledge repo; empty otherwise) |

### Write snippet

The write snippet first evaluates rows 2, 3 and 7 again (evaluation point 3)
and repeats the design root tests, because something can appear between the
answer and the write. When one of them matches it prints
`DESIGN_STEP_OUTCOME=<code>` with `DESIGN_DETAIL` and writes nothing: a
symlink, a non-folder or a path outside the repository at this point is Not
set up (scaffold unavailable), naming the failed test; nothing is asked again
after approval.

Otherwise, before anything that can need a rollback, it takes a record in a
temporary directory (`design-setup.*`, printed as `DESIGN_RECORD`): whether
`.ai-dev-workflow.yaml` existed and, when it did, a copy of its bytes named
`orig`, plus the empty lists the rollback reads. When the record cannot be
taken, it removes what it made of the record and prints Not set up
(scaffold unavailable) with nothing written. It then:

1. copies the scaffold into a staging folder inside the record;
2. applies the layout: Monorepo apps and Knowledge repo keep
   `mockups/example-app/`; Single app moves the example's `index.html`,
   `mockup-manifest.js` and `exports/` into `mockups/`, removes the empty
   `example-app/` and rewrites the page's links from `../shared/` to
   `shared/` and its token comment from `../../tokens.json` to
   `../tokens.json`;
3. fills the Project sections of the design README and the mockups README
   (product name, repository type, home, kind, apps, the example mockup as
   the starting point to replace, and the token values as a team item); the
   Framework sections, between the `TEMPLATE-OWNED` markers, stay
   byte-identical to the scaffold;
4. copies the staged tree to the design root, creating missing parent folders
   of a named root and recording which ones it created;
5. builds the new configuration in the record: the original bytes, a newline
   if the file did not end with one, then a comment line and the `design`
   block appended as a new top-level key (`root` only for a root other than
   `design/`, as a quoted JSON string). With no configuration file, the copy
   holds `schema_version: 2` and the block. It runs the opt-in check on the
   copy and continues only when the copy reports Opted in with the chosen
   values; then it writes the copy over `.ai-dev-workflow.yaml` with
   `cat copy > .ai-dev-workflow.yaml`, which keeps the file's mode. Every
   other byte of the configuration stays unchanged, so a diff shows only
   added lines.

If any command fails it prints `DESIGN_WRITE=failed` and
`DESIGN_FAILED_COMMAND`, and stops; otherwise it prints `DESIGN_WRITE=done`.
Either way, run the verification snippet next with `DESIGN_RECORD` set.

<!-- workflow-shell-contract: bash-zsh -->
```bash
# No -e on purpose: every command that can fail is checked and reported,
# so a failure is recorded for the rollback instead of ending the script early.
# workflow-lib.sh turns -e on when sourced, so set +e follows it.
set -uo pipefail
source scripts/development-workflow/workflow-lib.sh
set +e
root="${DESIGN_ROOT_PATH:?}"; home="${DESIGN_HOME:?}"; kind="${DESIGN_KIND:?}"
layout="${DESIGN_LAYOUT:?}"; product="${DESIGN_PRODUCT:?}"; apps="${DESIGN_APPS:-}"
cfg=.ai-dev-workflow.yaml
scaffold=template/design-scaffold/design
stop() { # evaluation point 3 matched a row: nothing is written
  echo "DESIGN_STEP_OUTCOME=$1"; echo "DESIGN_DETAIL=$2"; exit 0
}
# Evaluation point 3, row 2: configuration unreadable or not in block style.
first=""
if [ -f "$cfg" ]; then
  bom=$'\357\273\277'
  first="$( { IFS= read -r l1 || [ -n "$l1" ]; printf '%s\n' "${l1#"$bom"}"; cat; } \
    < "$cfg" | awk 'NF && substr($1, 1, 1) != "#" { print; exit }' || true)"
  first="${first#"${first%%[![:space:]]*}"}"
fi
opt_in="$(workflow_design_opt_in "$PWD")"
if grep -q '^DESIGN_PROBLEM=configuration:' <<<"$opt_in"; then
  stop config_unreadable "the configuration cannot be read"
fi
case "$first" in '{'*|'['*) stop config_unreadable "the configuration is not in block style" ;; esac
# Row 3: a design block, or something at the design root.
if grep -Eq '^DESIGN_OPT_IN=opted_in$|^DESIGN_OPT_IN=invalid$' <<<"$opt_in"; then
  stop already_present "the configuration already has a design block"
fi
# Row 3 for the default root too, also when a named root was given.
if [ -e design ] || [ -L design ]; then
  stop already_present "something already exists at design"
fi
root_check="$(python3 -I -c '
import os, posixpath, re, sys
repo, answer = sys.argv[1], sys.argv[2]
def say(result, detail):
    print("ROOT_CHECK=" + result)
    print("ROOT_DETAIL=" + detail)
    sys.exit(0)
if not answer.strip():
    say("invalid", "the answer is empty")
if any(ord(c) < 32 or ord(c) == 127 for c in answer):
    say("invalid", "the answer has a control character")
slashed = answer.replace("\\", "/")
if slashed.startswith("/") or re.match(r"[A-Za-z]:", answer):
    say("invalid", "the path is absolute")
if ".." in slashed.split("/"):
    say("invalid", "the path has a .. segment")
path = posixpath.normpath(slashed)
if path == ".":
    say("invalid", "the path is the repository root")
if os.path.lexists(os.path.join(repo, path)):
    say("exists", path)
parts = path.split("/")
for i in range(1, len(parts)):
    prefix = "/".join(parts[:i])
    if os.path.islink(os.path.join(repo, prefix)):
        say("symlink", prefix + " is a symlink")
    if os.path.lexists(os.path.join(repo, prefix)) and not os.path.isdir(os.path.join(repo, prefix)):
        say("invalid", prefix + " is not a folder")
real_repo = os.path.realpath(repo)
if not os.path.realpath(os.path.join(repo, path)).startswith(real_repo + os.sep):
    say("outside", "the path resolves outside the repository")
say("ok", path)
' "$PWD" "$root")"
result="$(printf '%s\n' "$root_check" | sed -n 's/^ROOT_CHECK=//p')"
detail="$(printf '%s\n' "$root_check" | sed -n 's/^ROOT_DETAIL=//p')"
case "$result" in
  exists) stop already_present "something already exists at $detail" ;;
  ok) root="$detail" ;;
  *) stop scaffold_unavailable "containment check failed before any write: $detail" ;;
esac
# Row 7: every tracked scaffold file is present.
for f in README.md tokens.json mockups/README.md mockups/shared/viewer.js \
  mockups/shared/viewer.css mockups/example-app/index.html \
  mockups/example-app/mockup-manifest.js mockups/example-app/exports/overview.svg; do
  if [ ! -f "$scaffold/$f" ] || [ -L "$scaffold/$f" ]; then
    stop scaffold_unavailable "scaffold file missing: $scaffold/$f"
  fi
done
# P9: the configuration record, taken before anything can need a rollback.
tmp="${TMPDIR:-/tmp}"
rec="$(mktemp -d "${tmp%/}/design-setup.XXXXXX")" \
  || stop scaffold_unavailable "mktemp -d failed before any write"
drop_record() { # nothing is written yet: remove the record, file by file
  rm -f -- "$rec/orig" "$rec/existed" "$rec/root" "$rec/files" "$rec/dirs" \
    "$rec/parents" 2>/dev/null
  rmdir -- "$rec" 2>/dev/null || true
}
made=yes
if [ -e "$cfg" ] || [ -L "$cfg" ]; then
  cp -p "$cfg" "$rec/orig" && echo yes > "$rec/existed" || made=no
else
  echo no > "$rec/existed" || made=no
fi
# The lists start empty, so a rollback after an early failure can read them.
[ "$made" = yes ] && printf '%s\n' "$root" > "$rec/root" && : > "$rec/files" \
  && : > "$rec/dirs" && : > "$rec/parents" || made=no
if [ "$made" = no ]; then
  drop_record
  stop scaffold_unavailable "could not record $cfg in $rec before any write"
fi
echo "DESIGN_RECORD=$rec"
fail() { # a write command failed: the verification snippet rolls back
  printf '%s\n' "$1" > "$rec/failed"
  echo "DESIGN_WRITE=failed"; echo "DESIGN_FAILED_COMMAND=$1"; exit 0
}
# Stage the scaffold and apply the layout (P6).
stage="$rec/stage"
mkdir "$stage" && cp -R "$scaffold/." "$stage/" || fail "cp -R $scaffold/. $stage/"
m="$stage/mockups"
case "$layout" in
  monorepo_apps|knowledge_repo) ;;
  single_app)
    mv "$m/example-app/index.html" "$m/index.html" \
      && mv "$m/example-app/mockup-manifest.js" "$m/mockup-manifest.js" \
      && mv "$m/example-app/exports" "$m/exports" \
      && rmdir "$m/example-app" || fail "move the example mockup to mockups/"
    sed -e 's#"\.\./shared/#"shared/#g' -e 's#\.\./\.\./tokens\.json#../tokens.json#g' \
      "$m/index.html" > "$m/index.html.new" && mv "$m/index.html.new" "$m/index.html" \
      || fail "rewrite the links in mockups/index.html" ;;
  *) fail "unknown layout: $layout" ;;
esac
# Fill the Project sections; the Framework sections stay as in the scaffold.
case "$home" in knowledge) home_label="Knowledge repository" ;; *) home_label="Product repository" ;; esac
case "$kind" in reproduction) kind_label="Reproduction" ;; *) kind_label="Design intent" ;; esac
case "$layout" in
  monorepo_apps) type_label="Monorepo apps"; example="mockups/example-app/" ;;
  knowledge_repo) type_label="Knowledge repo"; example="mockups/example-app/" ;;
  *) type_label="Single app"; example="mockups/index.html" ;;
esac
keep_framework() {
  awk '{ print } /<!-- TEMPLATE-OWNED-END -->/ { exit }' "$1" > "$1.new"
}
keep_framework "$stage/README.md" && {
  printf '\n## Project\n\n'
  printf -- '- Product name: %s\n' "$product"
  printf -- '- Repository type: %s\n' "$type_label"
  printf -- '- Home: %s\n' "$home_label"
  printf -- '- Kind: %s (the default for new mockups)\n' "$kind_label"
  if [ -n "$apps" ]; then printf -- '- Apps: %s\n' "$apps"; fi
  printf -- '- Mockups: the example mockup in `%s` is the starting point; replace it\n' "$example"
  printf '  with the product'"'"'s screens.\n'
  printf -- '- The values in `tokens.json` are examples; replace them with the product'"'"'s\n'
  printf '  own tokens.\n'
} >> "$stage/README.md.new" && mv "$stage/README.md.new" "$stage/README.md" \
  || fail "fill the Project section of README.md"
keep_framework "$m/README.md" && {
  printf '\n## Project\n\n'
  printf -- '- Screen inventory: the example mockup in `%s` is the starting\n' "$example"
  printf '  point to replace. List each app and its screens here, one line per screen.\n'
} >> "$m/README.md.new" && mv "$m/README.md.new" "$m/README.md" \
  || fail "fill the Project section of mockups/README.md"
( cd "$stage" && find . -type f | sed 's#^\./##' ) > "$rec/files" \
  && ( cd "$stage" && find . -mindepth 1 -type d | sed 's#^\./##' | sort -r ) > "$rec/dirs" \
  || fail "list the staged files"
# Copy the staged tree to the design root, recording the parent folders created.
p="$(dirname -- "$root")"; : > "$rec/parents"
while [ "$p" != "." ] && [ ! -e "$p" ] && [ ! -L "$p" ]; do
  printf '%s\n' "$p" >> "$rec/parents"; p="$(dirname -- "$p")"
done
mkdir -p -- "$(dirname -- "$root")" || fail "mkdir -p $(dirname -- "$root")"
mkdir -- "$root" && echo yes > "$rec/tree" || fail "mkdir $root"
cp -R "$stage/." "./$root/" || fail "cp -R $stage/. $root/"
# P7: build the new configuration in the record, check it, then write it.
new="$rec/cfg/.ai-dev-workflow.yaml"
mkdir "$rec/cfg" || fail "mkdir $rec/cfg"
if [ -f "$rec/orig" ]; then
  cat "$rec/orig" > "$new" || fail "copy the configuration"
  if [ -s "$new" ] && [ -n "$(tail -c 1 "$new")" ]; then printf '\n' >> "$new"; fi
else
  printf 'schema_version: 2\n' > "$new" || fail "create the configuration"
fi
{
  printf '\n# HTML Mockup Framework opt-in, added by project setup (Step 10.6).\n'
  printf 'design:\n'
  if [ "$root" != design ]; then
    printf '  root: %s\n' "$(python3 -I -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$root")"
  fi
  printf '  home: %s\n  kind: %s\n' "$home" "$kind"
} >> "$new" || fail "append the design block"
want_root="$root"; [ "$root" = design ] && want_root="design/"
copy_check="$(workflow_design_opt_in "$rec/cfg")"
grep -qx 'DESIGN_OPT_IN=opted_in' <<<"$copy_check" \
  && grep -qxF "DESIGN_ROOT=$want_root" <<<"$copy_check" \
  && grep -qx "DESIGN_HOME=$home" <<<"$copy_check" \
  && grep -qx "DESIGN_KIND=$kind" <<<"$copy_check" \
  || fail "opt-in check on the configuration copy"
{ cat "$new" > "$cfg"; } 2>/dev/null || fail "cat $new > $cfg"
echo "DESIGN_WRITE=done"
```

### Verification snippet

With `DESIGN_RECORD`, `DESIGN_HOME` and `DESIGN_KIND` set, the verification
snippet runs the opt-in check and the mockup tree check. When the write
succeeded, the opt-in check reports Opted in with the chosen root, home and
kind, and the tree check reports Conforms, it removes the record and prints
`DESIGN_STEP_OUTCOME=set_up`.

Otherwise it rolls back in this order and prints
`DESIGN_STEP_OUTCOME=scaffold_unavailable` with the failing command:

1. **Configuration first, from the record.** When the file existed, it is
   restored with `cat orig > .ai-dev-workflow.yaml` whenever `cmp` shows it
   differs from `orig` (including an empty or partial write), and `cmp` then
   checks that it matches. When the file did not exist, the file created by
   this run is deleted and its absence checked.
2. **Tree only when the configuration is back.** It removes the files and
   folders this run copied to the design root, one by one from the record's
   lists (never a recursive delete), then the design root and any parent
   folders it created. `DESIGN_ROLLBACK=complete` means nothing this run
   created is left; a design root this run did not create is never touched
   and never reported as left. When something cannot be removed, it prints
   `DESIGN_ROLLBACK=tree_not_removed` with the design root path
   (`DESIGN_LEFT_IN_PLACE`), the number of entries left and the files left
   (`DESIGN_LEFT_FILE`): the configuration is back, but those files are still
   in the project and must be deleted by hand.
3. **Otherwise, keep the tree.** When the configuration could not be returned
   to its recorded state, it leaves the design tree and the record in place
   and prints `DESIGN_ROLLBACK=config_not_restored` with the design root
   (`DESIGN_LEFT_IN_PLACE`) and `DESIGN_CONFIG_ORIGINAL` (the `orig` path) or
   `DESIGN_CONFIG_LEFTOVER` (the file that could not be deleted), so the
   person can finish by hand. A block is never left without its tree.

The staging folder is removed in every case. Report Not set up (scaffold
unavailable) with the failing command and, when the rollback was not
complete, every path it printed.

<!-- workflow-shell-contract: bash-zsh -->
```bash
# No -e on purpose: every command that can fail is checked and reported,
# so a failure is recorded for the rollback instead of ending the script early.
# workflow-lib.sh turns -e on when sourced, so set +e follows it.
set -uo pipefail
source scripts/development-workflow/workflow-lib.sh
set +e
rec="${DESIGN_RECORD:?}"; home="${DESIGN_HOME:?}"; kind="${DESIGN_KIND:?}"
cfg=.ai-dev-workflow.yaml
case "$(basename "$rec")" in design-setup.*) ;; *) rec="" ;; esac
if [ -z "$rec" ] || [ ! -d "$rec" ] || [ ! -f "$rec/existed" ] || [ ! -f "$rec/root" ]; then
  echo "DESIGN_VERIFY=error"; echo "DESIGN_DETAIL=not a design record: ${DESIGN_RECORD}"; exit 1
fi
root="$(cat "$rec/root")"
failed=""; [ -f "$rec/failed" ] && failed="$(cat "$rec/failed")"
if [ -z "$failed" ]; then
  want_root="$root"; [ "$root" = design ] && want_root="design/"
  opt_in="$(workflow_design_opt_in "$PWD")"
  tree="$(bash scripts/development-workflow/mockup-manifest-verify.sh tree --repo-root "$PWD" 2>&1 || true)"
  if ! { grep -qx 'DESIGN_OPT_IN=opted_in' <<<"$opt_in" \
      && grep -qxF "DESIGN_ROOT=$want_root" <<<"$opt_in" \
      && grep -qx "DESIGN_HOME=$home" <<<"$opt_in" \
      && grep -qx "DESIGN_KIND=$kind" <<<"$opt_in"; }; then
    failed="opt-in check: not Opted in with the chosen root, home and kind"
  elif ! grep -qx 'TREE_RESULT=conforms' <<<"$tree"; then
    failed="tree check: $(printf '%s\n' "$tree" | grep -m1 '^TREE_RESULT=' || echo 'no result')"
  fi
fi
if [ -z "$failed" ]; then
  rm -rf -- "$rec"
  echo "DESIGN_STEP_OUTCOME=set_up"; echo "DESIGN_ROOT_PATH=$root"; exit 0
fi
# P9 rollback, step 1: the configuration first, from the record.
config_back=no
if [ "$(cat "$rec/existed")" = yes ]; then
  cmp -s "$rec/orig" "$cfg" || { cat "$rec/orig" > "$cfg"; } 2>/dev/null || true
  cmp -s "$rec/orig" "$cfg" && config_back=yes
else
  if [ -e "$cfg" ] || [ -L "$cfg" ]; then rm -f -- "$cfg" 2>/dev/null || true; fi
  [ ! -e "$cfg" ] && [ ! -L "$cfg" ] && config_back=yes
fi
rm -rf -- "$rec/stage"
echo "DESIGN_STEP_OUTCOME=scaffold_unavailable"
echo "DESIGN_FAILED_COMMAND=$failed"
if [ "$config_back" = no ]; then
  # Step 3: keep the tree, so a block is never left without its tree.
  echo "DESIGN_ROLLBACK=config_not_restored"
  if [ -f "$rec/tree" ]; then echo "DESIGN_LEFT_IN_PLACE=$PWD/$root"; fi
  if [ "$(cat "$rec/existed")" = yes ]; then
    echo "DESIGN_CONFIG_ORIGINAL=$rec/orig"
  else
    echo "DESIGN_CONFIG_LEFTOVER=$PWD/$cfg"
  fi
  exit 0
fi
# Step 2: remove only what this run created, file by file, never recursively.
if [ -f "$rec/tree" ]; then
  while IFS= read -r f; do
    if [ -e "$root/$f" ] || [ -L "$root/$f" ]; then rm -f -- "$root/$f" 2>/dev/null || true; fi
  done < "$rec/files"
  while IFS= read -r d; do
    if [ -d "$root/$d" ]; then rmdir -- "$root/$d" 2>/dev/null || true; fi
  done < "$rec/dirs"
  rmdir -- "$root" 2>/dev/null || true
fi
while IFS= read -r p; do
  if [ -d "$p" ]; then rmdir -- "$p" 2>/dev/null || true; fi
done < "$rec/parents"
if [ -f "$rec/tree" ] && { [ -e "$root" ] || [ -L "$root" ]; }; then
  echo "DESIGN_ROLLBACK=tree_not_removed"
  echo "DESIGN_LEFT_IN_PLACE=$PWD/$root"
  echo "DESIGN_LEFT_COUNT=$(find "./$root" 2>/dev/null | wc -l | tr -d ' ')"
  find "./$root" -type f 2>/dev/null | head -20 | sed -e 's#^\./##' -e 's/^/DESIGN_LEFT_FILE=/'
else
  echo "DESIGN_ROLLBACK=complete"
fi
rm -rf -- "$rec"
```

On Set up, list the created design files and the configuration change in the
Step 11 pull request, and show the Step 12 bootstrap checklist.

---

## Step 11: Git Execution

After generating all files:

1. Create branch: `git checkout -b setup/project-documentation` from the default branch
2. Write all generated files (including any retro-metrics archive/reset files from Step 10.5)
3. Stage everything generated in this run, including the Step 10.5 archive and
   reset files (`git commit` only picks up staged changes — untracked archive
   files and the reset log would otherwise be silently omitted): `git add -A`
4. Commit: `docs: initialize project documentation via setup agent`
5. Push and open PR targeting the default branch with:
   - Title: `docs: initialize project documentation`
   - Body: summary of what was generated, list of TODOs for the team to review,
     and the design line: `Design: <final Step 8.5 outcome label>` (the
     outcome after evaluation point 3 and the verification snippet, which can
     differ from the one approved at Step 9), followed, when they apply, by
     the home, kind, design root, repository type, the design files created
     and the configuration change, or the named home repository and the
     instruction to run the design step there, or the outcome's reason

---

## Step 12: Next Steps

After the PR is opened, tell the human:

> "The setup PR is open. Before merging, review the generated docs and fill in any `TODO` items.
>
> Once merged, you're ready to start development. To kick off your first feature:
>
> - Claude Code: use the `product-manager` agent
> - Cursor: run `/generate-new-feature`
> - Any other tool: ask your AI to follow `docs/workflow/development-workflow/protocols/01-generate-spec-protocol.md`"

### Design bootstrap checklist

Show this checklist when the Step 8.5 outcome is Set up. It carries every item
of the HTML Mockup Framework standard's bootstrap checklist, each with what
setup did about it. Show the reproduction items only when the kind is
Reproduction.

| # | Checklist item | Status | What setup did, or what is left |
| --- | --- | --- | --- |
| 1 | Choose the home | Done by setup | Home recorded in the `design` block |
| 2 | Add `design/tokens.json` | Done by setup | Copied; replacing the example values is left for the team |
| 3 | Add `design/README.md` with Framework and Project sections | Done by setup | Copied, Project section filled |
| 4 | Add `mockups/<app>/` with viewer, `mockup-manifest.js`, `assets/` | Done by setup | Example mockup copied in the chosen layout; renaming it and adding the product's assets is left for the team |
| 5 | Add `mockups/shared/viewer.js` and the full-bleed shell | Done by setup | `shared/viewer.js`, `shared/viewer.css` and the shell in the example page copied |
| 6 | For responsive web, copy the shell from a reference implementation | Replaced by template reference | The scaffold's example page and the reference's [Viewer and shell](../development-workflow/mockup-framework.md#viewer-and-shell) section |
| 7 | Verify drawers overlay the product and close by selection, close button, scrim and `Escape` | Done by setup | The copied shell's drawers are covered by the template's viewer test suite; checking again after changing the shell is left for the team |
| 8 | Keep real screens only in `navigation`; put variants in `screens[].states` | Left for the team | The verify script checks that navigation entries name existing screens; whether a variant was modelled as a screen is the team's judgement |
| 9 | Give every screen with states exactly one `initial: true` | Left for the team | The verify script checks it |
| 10 | For responsive web, declare review viewports and inspect changed critical states at each | Left for the team | — |
| 11 | Capture product screenshots with both drawers closed | Left for the team | Use the viewer's chrome-off mode |
| 12 | Document `file://` open and optional HTTP serve | Done by setup | The mockups README Framework section documents both |
| 13 | Add `ds-*` design-system screens | Left for the team | — |
| 14 | Link specs to `#screen=` when UX changes | Left for the team | — |
| 15 | Decide the kind | Done by setup | Kind recorded in the `design` block |

For Reproduction only, add this line and the items after it:

> Setup provides no reproduction tooling. For a reproduction, additionally:

| # | Checklist item | Status |
| --- | --- | --- |
| 16 | Prove one screen captures identically twice before authoring anything | Left for the team |
| 17 | Pin viewport, locale, timezone, colour scheme, motion and the rasterizer | Left for the team |
| 18 | Pin the data: a fixed instant, with every fixture write ordered before the pinning sweep | Left for the team |
| 19 | Scaffold sources from a DOM snapshot; harvest the stylesheet from the running app | Left for the team |
| 20 | Run both gates: pixel compare and byte-level regeneration | Left for the team |
| 21 | Show each new reference differs from its neighbours, not merely that it reproduces | Left for the team |
| 22 | File every app defect the reproduction surfaces, and say in the state's entry why the mockup looks wrong | Left for the team |
| 23 | Record unreachable states as known gaps with reasons | Left for the team |
| 24 | Add a CI audit that needs no database, server or browser; say in the workflow why the pixel gate is or is not among its checks | Left for the team |
