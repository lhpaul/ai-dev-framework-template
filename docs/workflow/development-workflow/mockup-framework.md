# HTML Mockup Framework

The HTML Mockup Framework is a convention for version-controlled, interactive
HTML mockups with no build step. This page is the framework's contract inside
the template: where the design tree lives, how a repository lays it out, where
tokens come from, how the design READMEs are split, which source wins a
disagreement, how a project opts in, and what a mockup manifest contains.

## Status and ownership

This page is the canonical contract for the layout, repository types, tokens,
README sections, source-of-truth hierarchy and the `design` opt-in block
(#2211), for the mockup manifest and its verify script (#2206), for the
viewer and shell (#2207), for how specs and plans cite screens and states
(#2209), for how an implementation is compared with the declared states
(#2216), and for adoption in an existing repository (#2214). The vault standard `HTML Mockup Framework.md` keeps the rationale
and history behind these rules and points here; when the two differ, this
page wins. Later changes to the contract are made here first.

The framework is opt-in. A repository that does not declare the `design` block
is not affected by anything on this page.

## Design tree

Paths are relative to the repository root and use the default design root
`design/`. A configured `design.root` relocates the whole tree; every path
below the root stays the same.

```text
design/                  # design root (default design/)
├── README.md            # design README: Framework section, then Project section
├── tokens.json          # token file
└── mockups/
    ├── README.md        # mockups README: Framework section, then Project section
    ├── shared/          # shared viewer assets
    └── <app>/           # one folder per app (Monorepo apps, Knowledge repo)
```

| Path (default root `design/`) | Purpose |
| --- | --- |
| `design/README.md` | Design README |
| `design/tokens.json` | Token file |
| `design/mockups/README.md` | Mockups README |
| `design/mockups/shared/` | Shared folder for viewer assets |
| `design/mockups/<app>/` | Per-app folder, one per app |

A Single app repository puts its mockups directly in `design/mockups/` instead
of a per-app folder (see Repository types).

## Repository types

Choose one layout per repository; do not mix them.

| Repository type | Mockup location | Shared viewer folder | Token file | Link from a mockup to the token file |
| --- | --- | --- | --- | --- |
| Monorepo apps | `design/mockups/<app>/`, one folder per app | `design/mockups/shared/` | `design/tokens.json` | `../../tokens.json` |
| Single app | `design/mockups/` | `design/mockups/shared/` | `design/tokens.json` | `../tokens.json` |
| Knowledge repo | `design/mockups/<app>/`, same as Monorepo apps | `design/mockups/shared/` | `design/tokens.json` | `../../tokens.json` |

Every layout has the design README `design/README.md`, the token file
`design/tokens.json` and the mockups README `design/mockups/README.md`. The
Knowledge repo layout has the same shape as Monorepo apps; it differs only in
where the tree lives (see Home below). Paths assume the default design root
`design/`.

## Mockup kinds and tokens

### Home

| Code value | Display label | Meaning |
| --- | --- | --- |
| `knowledge` | Knowledge repository | The design tree lives in a knowledge or specs repository; specs own UX and mockups change in the same PR as the spec. |
| `product` | Product repository | The design tree lives next to the app code; engineers are the daily consumers. |

### Kind

| Code value | Display label | Meaning |
| --- | --- | --- |
| `design-intent` | Design intent | Hand-authored from the spec before the code exists; the token file is the source; the mockup wins a disagreement. |
| `reproduction` | Reproduction | Generated from the running app; the app's stylesheet is the source; the app wins a disagreement. |

### Token rule by kind

- **Design intent**: the token file `design/tokens.json` is the source. Its
  values are mirrored in the mockup's root style block in the same commit.
- **Reproduction**: the source is the running app's stylesheet, harvested from
  it. The token file is not mirrored.

One mockup can hold screens and states of both kinds. They share one page, so
one Design intent screen or state makes the whole page mirror the token file
(see Applied kind).

### Kind precedence

The kind configured in the `design` block is the project's declared default
and the kind new mockups start as. A mockup's own declared kind governs that
mockup, except for the screens and states that state another one (see Applied
kind). So one repository, and one mockup, can hold both kinds side by side. A
difference between the configured kind and a mockup's own kind is not an error
at this level.

## Source-of-truth hierarchy

The order follows the applied kind of each screen or state (see Applied kind).
For Design intent, in order of precedence:

1. Product specifications.
2. The token file and the design-system screens.
3. Product mockup screens.
4. The design tool, when one is used.
5. Production code, which converges toward the sources above.

For a Reproduction the hierarchy is inverted: production code is the source and
the mockup converges toward it. When a Reproduction and the app disagree, the
mockup is wrong.

## README sections

The design README (`design/README.md`) and the mockups README
(`design/mockups/README.md`) each have two sections:

- **Framework** — template contract text. It sits between the
  `<!-- TEMPLATE-OWNED-START -->` and `<!-- TEMPLATE-OWNED-END -->` markers,
  the same HTML-comment markers template sync uses for template-owned text.
- **Project** — the product's own inventory (product name, repository type,
  home and kind, app list, screen inventory). It sits after the end marker.

The markers keep the two apart, so a later refresh of the Framework section can
leave the Project section untouched.

Structure text (headings, section names, folder names) is in English; mockup
content is in the product's language.

## Choosing the home and kind

A team that starts a design tree answers two questions first: where the tree
lives (its home) and what kind of mockups it holds by default. Both are
expensive to change later, so each option is shown with its consequences.
Anyone who asks these questions, in a new project or in an existing
repository, asks them in this wording and shows the options by their display
labels; the code values from the Home and Kind tables above appear only in the
written `design` block.

### Home question

> Where will the design tree live? Choose one. The same mockup tree is never
> kept in both places.
>
> - **Knowledge repository**: the tree lives in a knowledge or specs
>   repository. Specs own the user experience, and mockups change in the same
>   pull request as the spec they belong to.
> - **Product repository**: the tree lives next to the app code. Engineers are
>   its daily consumers, and mockups change alongside the code.

### Kind question

> What kind of mockups will this project start with? The kind is the default
> for new mockups; a mockup can declare its own kind later.
>
> - **Design intent**: authored by hand from the spec, before the code exists.
>   Its tokens come from the token file `tokens.json`. When the mockup and the
>   app disagree, the mockup wins and the code converges toward it. It lives
>   until the screen is built; then it is regenerated as a Reproduction.
> - **Reproduction**: generated from the running app. Its tokens come from the
>   app's stylesheet. When the mockup and the app disagree, the app wins and
>   the mockup is wrong. It lives as long as the screen exists. The template
>   provides no reproduction tooling; capturing and comparing the app is left
>   to the team.

The token rule, source-of-truth hierarchy and kind precedence behind these
consequences are in Mockup kinds and tokens and Source-of-truth hierarchy
above.

## Opting in

### The `design` block

A repository opts in with the top-level `design` key in its versioned
`.ai-dev-workflow.yaml`:

```yaml
design:
  root: design/        # optional; defaults to design/ when omitted
  home: knowledge
  kind: design-intent
```

| Field | Required | Accepted values |
| --- | --- | --- |
| `root` | No; defaults to `design/` | A non-empty string path relative to the repository root that stays inside the repository. A number, boolean, list or mapping, an absolute path, or a path that leaves the repository is invalid. |
| `home` | Yes | `knowledge` (Knowledge repository) or `product` (Product repository) |
| `kind` | Yes | `design-intent` (Design intent) or `reproduction` (Reproduction) |

Key names and values are matched exactly, including case, so `Home` or
`Knowledge` are not accepted. Fields the check does not define are ignored and
do not change the outcome, so later items can extend the block.

### Rules

- The block is the only opt-in record. Prose in project documentation, the
  presence of a design folder, or a copied scaffold never opts a project in,
  and workflow stages gate on the block, never on prose.
- When the configuration file or the block is absent, the project is not opted
  in and every workflow behaviour is unchanged.
- The opt-in is a repository decision, so it is read only from the versioned
  `.ai-dev-workflow.yaml`. Machine-local configuration
  (`.ai-dev-workflow.local.yaml`) can neither opt a project in nor out, nor
  change its design root (default `design/`), home or kind.
- The check reads configuration only. It does not create, change or inspect
  design files, and it reads the configuration again every time it is asked.

### Opt-in resolution table

Rows 1 to 4 are evaluated in order, and the first match decides the outcome.
If none of them match, rows 5 to 7 are all evaluated: when one or more match,
the outcome is Invalid configuration listing the problem of every matching row;
when none match, row 8 applies.

| # | Situation | Outcome |
| --- | --- | --- |
| 1 | The versioned workflow configuration file does not exist | Not opted in |
| 2 | The configuration file exists but cannot be read or parsed | Invalid configuration (configuration unreadable) |
| 3 | The configuration has no top-level `design` key at all | Not opted in |
| 4 | The `design` key is present but its value is empty, null, or not a set of fields | Invalid configuration (block has no usable fields) |
| 5 | `design.home` is missing or not one of the accepted values | Invalid configuration (names home) |
| 6 | `design.kind` is missing or not one of the accepted values | Invalid configuration (names kind) |
| 7 | `design.root` is present and is not a string (number, boolean, list or mapping), or is empty, null, absolute, or outside the repository | Invalid configuration (names design root) |
| 8 | None of rows 1 to 7 apply | Opted in, with design root (`design.root`, default `design/` when absent), home and kind |

### Outcomes

| Display label | Code value | Meaning |
| --- | --- | --- |
| Not opted in | `not_opted_in` | No configuration file or no design block; behaviour unchanged. |
| Opted in | `opted_in` | Valid design block; design-aware stages may apply. |
| Invalid configuration | `invalid` | Block present but unusable, or configuration unreadable; every problem is named. |

### Reading the outcome from a stage

Stages call `workflow_design_opt_in` from
`scripts/development-workflow/workflow-lib.sh`. It takes an optional
repository root (default: the checkout the library belongs to) and prints one
`KEY=value` line per field:

<!-- workflow-shell-contract: bash -->
```bash
bash -c 'source scripts/development-workflow/workflow-lib.sh && workflow_design_opt_in "$PWD"'
```

| Line | Not opted in | Opted in | Invalid configuration |
| --- | --- | --- | --- |
| `DESIGN_OPT_IN=` | `not_opted_in` | `opted_in` | `invalid` |
| `DESIGN_OPT_IN_LABEL=` | `Not opted in` | `Opted in` | `Invalid configuration` |
| `DESIGN_ROOT=` | — | configured string, or `design/` | — |
| `DESIGN_ROOT_SOURCE=` | — | `configured` or `default` | — |
| `DESIGN_HOME=` / `DESIGN_HOME_LABEL=` | — | code value / display label | — |
| `DESIGN_KIND=` / `DESIGN_KIND_LABEL=` | — | code value / display label | — |
| `DESIGN_PROBLEM_COUNT=` | — | — | number of problem lines |
| `DESIGN_PROBLEM=` (repeated) | — | — | `<field>: <detail>` |

- Every outcome exits 0. Exit 2 with no output means a caller error: the
  repository root argument is empty or not a directory, or the library could
  not resolve its own checkout.
- `<field>` is `configuration`, `design`, `design.home`, `design.kind` or
  `design.root`; field problems are listed in that order. Each detail names the
  value found, or says it is absent, and the accepted values. A configuration
  problem never echoes file content.
- Values are printed on one line with backslash, CR, LF, tab and other control
  characters escaped (`\\`, `\r`, `\n`, `\t`, `\xNN`, `\uNNNN`). Inside a
  problem detail a found string longer than 80 characters is cut to 80
  characters plus `…`, and a list or mapping is described by its type only.
- If `python3` or the configuration reader cannot run, the check fails closed:
  Not opted in when no file exists, otherwise Invalid configuration with a
  `configuration` problem saying the check could not run and the file may be
  valid.

## Starting from the scaffold

The template ships a starter design tree as an opt-in scaffold at
`template/design-scaffold/design/`, available on GitHub at
<https://github.com/lhpaul/ai-dev-framework-template/tree/develop/template/design-scaffold/design>.
Template sync never copies the scaffold into a project and never creates,
changes or deletes a project's own design tree.

For a new project, the optional design step of project setup performs the
steps below after asking the home and kind questions (see
[Step 8.5 of the setup protocol](../setup/protocol.md#step-85-design-mockups-optional)).

To start a design tree by hand:

1. Copy the scaffold into the project at the design root (default `design/`).
2. Keep the layout that matches the project's repository type: per-app folders
   (Monorepo apps, Knowledge repo) or a single mockups folder (Single app).
   Remove the other.
3. Fill in the Project sections of the design README and the mockups README,
   leaving the Framework sections untouched.
4. Replace the example tokens in `tokens.json` with the product's own.
5. Add the `design` block to `.ai-dev-workflow.yaml` with the home and kind,
   and the design root if it is not the default `design/`.

The scaffold includes the viewer, the shell and a working example mockup
(`mockups/example-app/`) to rename; see Viewer and shell.

Copying the scaffold does not by itself opt the project in; only step 5 does.

## Adopting the framework in an existing repository

Use this section when a repository that already exists wants to opt in, whether
or not it has a design tree, or when an adopted repository wants to be compared
again or to receive the viewer. It can be followed more than once. A new
project uses the design step of project setup instead
([Step 8.5 of the setup protocol](../setup/protocol.md#step-85-design-mockups-optional)).

Adoption runs only when a person asks for it; no workflow stage and no template
sync runs it. Say this in the first message:

> Adoption is optional. It starts by comparing this repository with the
> framework, which changes nothing, and it writes only after you approve a
> summary that names each file. It never edits your screens, manifests, tokens
> or READMEs, and never moves a design tree.

The helper `scripts/development-workflow/design-adoption.sh` does every check
and every write. Show its report and labels; do not judge a difference by hand
and do not write a file for it. When it exits 2 with nothing on standard
output, the call itself is wrong: read the error, correct the call and repeat it.
When it exits 2 with a `CAUSE`, a check could not run: the outcome is Not
completed, also when `check-root` printed it.
Show home, kind, repository types, outcomes and
viewer states by their display labels.

### 1. Start checks

Run this from the repository, before any question:

<!-- workflow-shell-contract: bash-zsh -->
```bash
repo="$(git rev-parse --show-toplevel)"
scripts="$repo/scripts/development-workflow"
if [ -f "$scripts/design-adoption.sh" ] && [ -f "$scripts/workflow-lib.sh" ]; then
  bash "$scripts/design-adoption.sh" start --repo-root "$repo" || true
else
  echo "ADOPTION_START=framework_not_available"
  echo "ADOPTION_LABEL=Not run (framework not available)"
fi
```

- `ADOPTION_START=awaiting_answers`: the repository has no `design` block.
  Continue with step 2.
- `ADOPTION_START=adopted`: the repository has a valid block. Take the design
  root, home and kind from the output, ask for none of them, and continue with
  the repository type in step 2.
- Any other value is one of rows 1 to 4 of
  [Outcome resolution](#outcome-resolution). Report its label, every `CAUSE`
  and `DESIGN_PROBLEM`, the `CORRECTION` and the row's next action, and stop.

### 2. Design root and repository type

1. Propose `design/` as the design root; the person keeps it or names another.
   Check the answer:

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   repo="$(git rev-parse --show-toplevel)"
   bash "$repo/scripts/development-workflow/design-adoption.sh" check-root \
     --repo-root "$repo" --root "<answer>"
   ```

   `ROOT_CHECK=accepted`: use it. `ask_again`: say the `ROOT_DETAIL` and ask
   again. `other_repository`: say that the path is a Git submodule or inside
   one, so that tree belongs to another repository; the person names another
   design root or answers that the tree does not live here (step 4).
2. Ask which [repository type](#repository-types) applies: Monorepo apps,
   Single app or Knowledge repo. In an adopted repository whose home is
   Knowledge repository, do not ask: it is Knowledge repo.

An answer outside the offered options is asked again.

### 3. Compare

<!-- workflow-shell-contract: bash-zsh -->
```bash
repo="$(git rev-parse --show-toplevel)"
bash "$repo/scripts/development-workflow/design-adoption.sh" compare \
  --repo-root "$repo" \
  --root "<design root>" --type "<monorepo_apps, single_app or knowledge_repo>"
```

In an adopted repository leave `--root` out: the block gives it. When the team
syncs from a fork, a mirror or a local clone of the template, add
`--template-source "<URL or path>"` here and to every later `compare` and
`apply`; the default is the repository in `template.repository`, or the public
template.

1. Show the text between `REPORT_BEGIN` and `REPORT_END` as it is. It lists
   every difference with where it is, what was found, what was expected and how
   to correct it. Pending differences come first, grouped by manifest and then
   by rule; they hold the block back. Layout differences never do.
2. For each `QUESTION_<n>_FOLDER`, ask whether it holds mockups. For
   `linked_folder`, say that it is a symbolic link whose content was not read.
   For each folder that does not hold mockups, run `compare` again with one
   `--not-mockup "<folder>"`. A question left open counts as a mockup.

### 4. Home and kind

Skip this step in an adopted repository.

1. Ask the home question exactly as
   [Choosing the home and kind](#choosing-the-home-and-kind) words it, and
   whether the tree lives in this repository.
2. When it does not live here, the outcome is Recorded for another repository.
   Ask no kind question, offer nothing and change nothing. Report the
   repository the person named, if any, and row 6's next action. When the last
   comparison found a design tree here, say that it is still here, that the
   same tree must not be kept in both places and that moving it is the team's
   decision. When the proposed root was a Git submodule, name the submodule
   instead.
3. Ask the kind question from the same section. Show `MANIFEST_KINDS`, the
   file kinds the existing manifests declare; kinds stated on their screens or
   states are not counted. A manifest of the other kind is not a difference.
4. Make the repository type agree with the home:
   - Home Knowledge repository with another type: say that the type is
     Knowledge repo, use it and compare again.
   - Home Product repository with type Knowledge repo: ask the type again, with
     Monorepo apps and Single app as the options.

### 5. The offered change

`CHANGE_OFFER` says what can be offered; the
[Viewer resolution](#viewer-resolution) table says why. Name the
`TEMPLATE_VERSION` and the files, and ask whether to make the change. It is
optional and independent of the opt-in.

- `install_viewer` or `update_viewer`: the two shared viewer files. Say that
  pages that use a viewer of their own under other file names keep using it and
  are not touched.
- `starter_tree`: the design root is empty, so the starter tree can be copied
  as project setup copies it, under the rules of
  [Step 8.5](../setup/protocol.md#step-85-design-mockups-optional) and
  [Step 10.6](../setup/protocol.md#step-106-set-up-the-design-tree-set-up-only)
  of the setup protocol. When the person accepts, ask for the product name and,
  unless the type is Single app, the app names.
- `none`: offer nothing. Say what `VIEWER_DETAIL` says. When the viewer is the
  project's own, the team may migrate to the template's viewer later.

### 6. Approval summary

Run `compare` once more with every answer. Add `--accept-change` when the
person accepted the change, and `--product` and `--apps` with a starter tree:

<!-- workflow-shell-contract: bash-zsh -->
```bash
repo="$(git rev-parse --show-toplevel)"
bash "$repo/scripts/development-workflow/design-adoption.sh" compare \
  --repo-root "$repo" \
  --root "<design root>" --type "<type>" \
  --home "<knowledge or product>" --kind "<design-intent or reproduction>"
```

In an adopted repository leave out `--root`, `--home` and `--kind`. Show:

- the design root, home, kind and repository type;
- every `WRITE_<n>_FILE`, and that no other file is written;
- the template version, when a change was accepted;
- each file whose `WRITE_<n>_UNCOMMITTED` is `true`, because the run would end
  as Not completed until it is committed or reverted. A file that Git is told
  not to report (skip-worktree or assume-unchanged) also shows `true`, even
  unchanged, until the person removes that mark with
  `git update-index --no-skip-worktree` or
  `git update-index --no-assume-unchanged`;
- each `WRITE_<n>_PROBLEM`: why that file cannot be written, such as a linked
  path, another hard link or a file that Git ignores. The run would end as Not
  completed until it is resolved;
- what happens to the block, from `BLOCK_WRITE`: `yes`, it is written if the
  manifests still conform; `if_resolved`, it is written only if the approved
  viewer change resolves the pending differences; `no`, the pending differences
  hold it back; `existing`, the block is there and does not change.

When `WRITE_COUNT` is `0`, say that nothing would be written and ask for no
approval. If the output has an `ADOPTION_OUTCOME`, that is the run's outcome;
otherwise run step 7 without `--approved`.

Until the summary is approved or shown with nothing to write, the person may
correct any answer of this run. Decide again what depends on it, compare again
and show the summary again; only the last summary can be approved.

- Design root: ask about the new root's pages and offer the change that applies
  to it. Earlier answers about pages and the change no longer count.
- Repository type, home or kind: an accepted starter tree follows the new
  answer. Ask for a product or app name it now needs, and leave `--apps` out when
  the type becomes Single app. When the home stops being Knowledge repository,
  ask the repository type again.
- The place of the tree: when it becomes another repository, step 4.2 applies.
- In an adopted repository the root, home and kind are not corrected here.
  Changing them is a human edit of the block.

### 7. Write and check

After the approval, run `apply` with the same arguments as the last `compare`
and its `APPROVAL_TOKEN`:

<!-- workflow-shell-contract: bash-zsh -->
```bash
repo="$(git rev-parse --show-toplevel)"
bash "$repo/scripts/development-workflow/design-adoption.sh" apply \
  --repo-root "$repo" \
  --root "<design root>" --type "<type>" \
  --home "<knowledge or product>" --kind "<design-intent or reproduction>" \
  --approved "<APPROVAL_TOKEN>"
```

`apply` writes nothing when the configuration, a manifest or a viewer file
changed since the summary, when a file to be written has uncommitted changes or
cannot be written safely, or when the starter tree was approved and the
design root is no longer empty. Otherwise it makes the
approved change, compares again, writes the block when no pending difference
remains, and runs the exit check: the opt-in check and the verify script's tree
check. When it fails or is stopped it restores what it wrote.

### When the person stops

- Before the summary is settled (approved, or shown with nothing to write), with
  no block: the outcome is Declined and nothing is written. Leaving only the
  question about pages open is not declining.
- Before the approval, with a valid block: the stop only refuses the change.
  Run `compare`, then step 7 without `--accept-change`, passing `--type unknown`
  when the type was not confirmed; the checks decide the outcome.
- After a summary with nothing to write: there is nothing to refuse. Finish the
  remaining checks; they decide the outcome.
- After the approval and before `apply` starts: do not run it. The outcome is
  Not completed. When the approved summary had a viewer change or the starter
  tree, the viewer result is Not changed (restored), whatever `compare` printed.
- While `apply` runs: stop the command with an interrupt and let it finish
  restoring. The outcome is Not completed.
- When the session is cut off and nothing can be restored, the changes stay
  uncommitted in the working copy. The next run judges the repository as it
  finds it.

### Outcome resolution

Every run ends in exactly one outcome: the first row that matches. The agent
decides rows 5 and 6 from the person's answers; the helper decides the others.

| # | Situation | Outcome | Next action for the person |
| --- | --- | --- | --- |
| 1 | The repository is the template itself | Not offered | None |
| 2 | The framework reference, the opt-in check or the verify script is missing | Not run (framework not available) | Run template sync first. A product repository driven by a workflow hub is not covered yet |
| 3 | The workflow configuration cannot be read; or it has no `design` block and is not in block style, or is a symbolic link | Not run (configuration unreadable) | Resolve the named problem, then run again: repair the configuration, rewrite it in block style, replace the symbolic link with a file, or fix the environment when the check could not run |
| 4 | The `design` block exists and is invalid | Not run (design block invalid) | Repair each named problem, then run again |
| 5 | No block exists, and the person stops answering, stops the run or refuses the summary before it is settled | Declined | None; adoption can run again |
| 6 | No block exists, and the tree does not live in this repository | Recorded for another repository | Run adoption there, or project setup when that repository is new. Neither is available yet in a product repository driven by a workflow hub |
| 7 | Something changed since the approval, the person stopped the run after approving, a write failed, a check could not run, the copied starter tree does not conform, or the opt-in check does not report the expected values | Not completed | Resolve the named cause, then run again |
| 8 | At least one pending difference remains, or the tree check does not conform | Pending differences | Correct the listed differences in the team's own pull request, then run again. When this run changed the viewer files, open a pull request with them |
| 9 | The block existed before this run | Already adopted | Open a pull request when this run changed files; layout differences are optional work |
| 10 | None of rows 1 to 9 apply | Adopted | Open the pull request with the changes |

### Viewer resolution

The helper decides the viewer state from the first row that matches, when the
design root is not empty. Rows 2 to 4 also need every existing part of the path
to be a real folder, and each existing viewer file to be a regular file, that
can be read; otherwise row 5 applies.

| # | Situation | Viewer state | Offered to the person |
| --- | --- | --- | --- |
| 1 | The last template sync recorded no version, or that version or one of its viewer files cannot be read | Not available | Nothing; the report says why |
| 2 | Neither viewer file exists | Missing | Install |
| 3 | Both files are identical to those of the recorded version | Current | Nothing |
| 4 | Both files are identical to those of one earlier published version | Earlier version | Update |
| 5 | Anything else, such as an edited file, the project's own viewer, only one of the files, or a linked or blocked path | Project's own | Nothing; the report says what differs, and the team may migrate to the template's viewer |

The viewer result is part of the final report:

| Viewer result | Meaning |
| --- | --- |
| Installed | The viewer files were added, alone or with the starter tree |
| Updated | An earlier template version was replaced |
| Already current | The files are those of the recorded version |
| Project's own, not changed | The viewer is not an unmodified template pair, or its path is linked, in a Git submodule or blocked |
| Not changed (refused) | A change could be offered, and the person refused it or stopped before approving it |
| Not changed (restored) | The approved change was undone, or not made because the run stopped first |
| Not available | No version is recorded, or that version or a needed file could not be read |

### Final report

Report, using the labels:

- the outcome, its cause when there is one, and the row's next action;
- the viewer result with the template version, except for Recorded for another
  repository;
- the exit check, when it ran: the opt-in check with the design root, home and
  kind, and the tree check;
- the files this run changed, and any `LEFT_IN_PLACE` path that could not be
  restored, with `ORIGINALS_KEPT_IN`, the folder that holds the originals;
- the last comparison, with every pending difference and the remaining layout
  differences. With Pending differences, repeat the home and kind chosen and
  say that they are not stored.

After a viewer change, tell the team to open a mockup and confirm it still
looks right. The changes stay uncommitted: they reach the integration branch
through the repository's normal pull request path, with this report in the
description. Adoption never merges.

## Manifest

Every mockup folder has a manifest, `mockup-manifest.js`, that names each
screen and its local states (#2206). Specs, reviews and tooling cite designs
by these ids. The verify script
`scripts/development-workflow/mockup-manifest-verify.sh` checks the manifest,
so a reviewer does not check ids or token mirroring by hand.

### File form

A manifest is data, never code. The file contains exactly one assignment of a
plain JSON object to the global name `window.__MOCKUP_MANIFEST__`. Comments
(`//` and `/* … */`) may come before and after it, and a closing semicolon is
allowed:

```js
// Mockups for the sign-in flow.
window.__MOCKUP_MANIFEST__ = {
  "$kind": "design-intent",
  "$status": "complete",
  "default_screen": "login-email",
  "frame": "phone",
  "navigation": [
    { "label": "Authentication", "items": [{ "screen_id": "login-email" }] }
  ],
  "screens": [
    {
      "screen_id": "login-email",
      "kind": "html",
      "states": [
        { "state_id": "empty", "initial": true },
        { "state_id": "invalid", "label": "Validation error" }
      ]
    }
  ]
};
```

The file is not readable as data when it holds any other code (a function
wrapper, a second statement, a different global name), when the assigned value
is not valid JSON (a JavaScript object literal with unquoted keys, single
quotes or trailing commas, comments inside the value, `NaN`, a duplicate key),
or when the file is not UTF-8. The assigned value must be a JSON object. The
verify script reads the file as data and never runs, imports or evaluates it,
so it needs no JavaScript runtime.

### Top-level fields

| Field | Required | Accepted values |
| --- | --- | --- |
| `$kind` | Yes | `design-intent` (Design intent) or `reproduction` (Reproduction): the file kind, which is the default for every screen and state (see Applied kind). |
| `$status` | Yes | `complete` (Complete: every screen is listed) or `skeleton` (Skeleton: a partial inventory). It records completeness and changes no check. |
| `default_screen` | Yes | A `screen_id` that exists in `screens`. |
| `frame` | Yes | `phone` (Phone), `desktop` (Desktop) or `browser` (Browser, which can show a `url`). |
| `viewports` | No | A non-empty list of review presets, each with `id`, `label`, `width` and `height`. |
| `navigation` | Yes | The flow-drawer navigation tree: a list of groups. It may be empty. |
| `screens` | Yes | A non-empty list of the real screens. |

### Screen fields

| Field | Required | Accepted values |
| --- | --- | --- |
| `screen_id` | Yes | An English kebab-case slug, unique across the manifest's screens. |
| `kind` | Yes | `html` (HTML) or `image` (Image, an exported image): the screen's content type, not the mockup kind. |
| `$kind` | No | `design-intent` or `reproduction`: the mockup kind of this screen, when it is not the file kind (see Applied kind). |
| `export` | When `kind` is `image` | The path of the exported image. |
| `route` | No | The app router path. |
| `nav_screen` | No | The `screen_id` the flow drawer highlights; it must exist in `screens`. |
| `dom_id` | No | The screen's page element id, needed only when it differs from `s-<screen_id>`. |
| `title` | No | A readable metadata title. |
| `url` | No | The address shown in a `browser` frame. |
| `design_ref` | No | The design-tool frame name. It is never used as the `screen_id`. |
| `state_label` | No | A title for the screen's state group. |
| `states` | No | The screen's local states. When present it is a non-empty list. |

### State fields

| Field | Required | Accepted values |
| --- | --- | --- |
| `state_id` | Yes | A slug, unique within its screen. The same id may appear under other screens. |
| `initial` | No | `true` or `false`. Exactly one state of the screen sets it to `true`. |
| `label` | No | A readable state-selector label. |
| `title` | No | A metadata title that temporarily replaces the screen title. |
| `$kind` | No | `design-intent` or `reproduction`: the mockup kind of this state, when it is not its screen's (see Applied kind). |

**Value types.** Every entry of `screens`, `states` and `viewports` is an
object. Every text field (`export`, `route`, `nav_screen`, `dom_id`, `title`,
`url`, `design_ref`, `state_label`, and the `label` of a state, a navigation
group, a navigation entry or a viewport) is a non-empty string when present.

### Applied kind

A mockup that reproduces the application can also hold **proposals**: screens
or states designed before their code exists. This section is the only statement
of how their kinds work.

- **Where it is stated.** `$kind` is required for the file and optional on a
  screen and on a state. It accepts the same two values in every place, and a
  value that repeats what would be inherited is valid. Any other value, an
  empty one or `null` included, makes the manifest not conform. `$kind` is not
  `kind`, the screen's content type, which a state never declares.
- **Which one wins.** The most specific one. The kind that results is the
  **applied kind**, and a proposal is a state, or a screen with no states,
  whose applied kind is Design intent.

  | State's `$kind` | Screen's `$kind` | Applied kind |
  | --- | --- | --- |
  | Stated | Any | The state's |
  | Not stated, or the screen has no states | Stated | The screen's |
  | Not stated, or the screen has no states | Not stated | The file kind |

- **Whole screen.** A declaration of a whole screen takes the applied kind of
  the state it opens, the screen's initial state. To have a proposal in another
  state compared, declare that state by its id.
- **Tokens.** Every screen and state shares one page and its `:root` rules, so
  one proposal holds the whole page to the token rule (see Token mirroring).
  When every applied kind is Reproduction the page is not checked, whatever the
  file kind is. A page that reproduces an application usually does not mirror
  the token file. The first proposal then makes the manifest not conform until
  the tokens are added, and until then every citation of that manifest answers
  Cannot check, those of its reproduced states included.
- **A name the application already uses.** When the application's stylesheet
  declares a token's property with another value, both cannot stand in `:root`.
  Give the application's property another name in the mockup's page.
- **Comparison.** The implementation is compared with each declared proposal. A
  declared reproduction answers Not applicable (see Conformance results).
- **Viewer.** The viewer follows the file kind, for proposals too: its default
  size and its inspector rows do not change with a screen's or state's `$kind`.
- **Life of a proposal.** It stays Design intent through implementation, review
  and smoke test. After the implementation is merged, a later design change
  regenerates the state from the application and makes its applied kind
  Reproduction, by removing its `$kind` or by stating `reproduction`. The
  mockup's author changes it by hand. Do not change it in the pull request that
  implements the proposal: when the design tree lives next to the code, the
  comparison would answer Not applicable for the commit under review. When a
  later work item changes a reproduced state before its code exists, mark the
  state as a proposal again. No check enforces this.
- **Earlier versions.** A template version without this section ignores `$kind`
  on a screen or state and says nothing, so its comparison still answers Not
  applicable for a proposal in a Reproduction file. Sync the template before
  relying on it. `mockup-manifest-verify.sh inventory` tells: it lists the
  applied kinds only in a version that reads them.

### Rules

- **A state is not a screen.** A visual variant (an empty form, a validation
  error, an open modal) is a state of the screen that owns it, never another
  screen; `navigation` and `screens` name real destinations only. A state
  never declares a screen-level field: `screen_id`, `kind`, `export`, `route`,
  `nav_screen`, `dom_id`, `url`, `design_ref`, `state_label` or `states`. Only
  `title` is shared, because a state has its own `title`. `$kind`, the mockup
  kind, is not one of these fields: a state may state its own.
- **Slugs.** A `screen_id`, a `state_id` and a viewport `id` are lowercase
  ASCII letters and digits in hyphen-separated groups, starting with a letter,
  for example `login-email`, `resend-ready` or `step-2`. A design-tool frame
  name is never a valid `screen_id`.
- **Navigation.** `navigation` is a list of groups. A group is an object with
  a required `label` and a required `items` list of entries. An entry is an
  object with a required `screen_id`, an optional `label` and an optional
  `items` list of nested entries, to any depth. Any `items` list may be empty.
  Every `screen_id` cited at any depth exists in `screens`; a screen need not
  appear in the navigation. A navigation label may name a router path or a
  product section.
- **Viewports.** When present, `viewports` is a non-empty list. Viewport ids
  are unique slugs, every viewport has a `label`, and `width` and `height` are
  positive whole numbers. A viewport is a review setting, never a state.
- **Unknown fields.** Fields this contract does not define, such as notes or
  timestamps, are ignored and do not change the outcome. The one exception is
  the screen-level fields a state must not declare.
- **Language.** Structure text (ids, labels, navigation entries, state group
  titles) is English, and a `label` is left out when it would only restate
  its id. Content is in the product's language. The verify script checks only
  the slug form of ids; whether a label is English is not machine-checkable.

### Links

A screen and state are linked as `#screen=<screen_id>&state=<state_id>`. A
link without `state` opens the screen's initial state, or the screen itself
when it has no states. The viewer may add review settings such as the
viewport; they never change which screen or state is named.

### Token mirroring

A page is held to the token rule when at least one applied kind in its manifest
is Design intent (see Applied kind): it mirrors every token of the token file in
its `:root` style rules. A page whose applied kinds are all Reproduction is not
checked, because it harvests the running app's stylesheet.

- **Where the files are.** The page is `index.html` in the manifest's folder.
  The token file is `tokens.json` in the folder that contains the `mockups`
  folder holding the manifest: `design/tokens.json` for every repository type,
  or `<design root>/tokens.json` under a configured design root.
- **Names and values.** A token is a value at any depth of the token file that
  is not an object. Keys starting with `$` are metadata, and nothing under
  them is a token. The property name is `--` followed by the token's path
  joined by hyphens, so `color.primary` becomes `--color-primary`. The value
  must equal the token's value, ignoring only surrounding whitespace. A CSS
  comment counts as one space, as in a browser, so a comment around a value is
  ignored and a comment inside it (`#ff/**/ffff`) is a mismatch. A token
  whose value is not a string is a problem. Extra properties are allowed.
- **What is read.** Plain `:root` rules (a style rule whose selector list has
  `:root` as one of its selectors) in the page's own `<style>` blocks and in
  stylesheets the page links with a relative path inside the repository,
  including declarations nested in at-rules such as media queries, and the
  root element's `style` attribute. Every declaration of a token's property
  there must carry the token's value, and a declaration marked `!important` is
  a problem.
- **Stated limitation.** The check is static: it reads declarations and does
  not model the cascade or render the page. Other selectors that can match the
  root element (such as `html`, `:root.dark` or an attribute selector),
  stylesheets brought in by `@import` or from outside the repository, and
  scripts that change properties at run time are not read, so a token declared
  only there is reported missing.
- **Problems.** For a page held to the token rule, a missing or unreadable page, a
  linked in-repository stylesheet that is missing or unreadable, a missing or
  unreadable token file, a token file that is not a JSON object, and a
  manifest that is not inside a `mockups` folder are each a problem.

### Checklist and verify script

The checklist below is what `mockup-manifest-verify.sh` performs:

1. Navigation ids exist in `screens`.
2. States are local to their screen and unique within it.
3. Every screen with states has exactly one initial state.
4. No state carries a screen-level field.
5. When the page is held to the token rule, every token is mirrored in `:root`.

Beyond the checklist, the script checks every field rule on this page: the
file form, required fields, accepted values, value types, slugs and
viewports. It reports every problem in one run, once the file is readable as
data, and changes no file.

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/mockup-manifest-verify.sh manifest design/mockups/<app>/mockup-manifest.js
```

| Subcommand | Arguments | Answers |
| --- | --- | --- |
| `manifest` | `<manifest-path> [--repo-root <dir>]` | Whether one manifest conforms. Works whether or not the project is opted in. |
| `tree` | `[--repo-root <dir>]` | Whether every manifest under the design root's `mockups` folder conforms, except the shared viewer folder `mockups/shared/`. Runs only when the project is opted in. |
| `inventory` | `<manifest-path> [--repo-root <dir>]` | The screen and state ids a spec may cite, the initial state of each screen, each link, and the applied kind of each state and of each screen with no states. |
| `resolve` | `<manifest-path> --screen <id> [--state <id>] [--repo-root <dir>]` | Whether one citation resolves. |

Output is `KEY=value` lines. Each problem is one
`PROBLEM=<rule> <place>: <detail>` line naming the rule, the place (screen,
state, viewport or navigation entry), the value found or its absence, and
what was expected.
Exit 0 is a non-failing outcome, 1 a failing one, and 2 a caller or
environment error. The scripts README lists every key.

| Code value | Display label | Failing | Meaning |
| --- | --- | --- | --- |
| `conforms` | Conforms | No | The manifest, or every manifest in the tree, passes every check. |
| `does_not_conform` | Does not conform | Yes | At least one problem; every problem is named. |
| `not_opted_in` | Not opted in | No | Tree check only: the project is not opted in; nothing was checked. |
| `invalid_configuration` | Invalid configuration | Yes | Tree check only: the `design` block is unusable; nothing was checked. |
| `no_mockups_found` | No mockups found | No | Tree check only: opted in, with no manifest yet. |

A tree check also fails when a folder under `mockups` cannot be read, or is a
symlink, because the search would be incomplete; each such folder is named.

| Code value | Display label | Meaning |
| --- | --- | --- |
| `resolves` | Resolves | The screen, or the screen and state pair, exists. |
| `does_not_resolve` | Does not resolve | Unknown screen, or a state the named screen does not have. |
| `cannot_check` | Cannot check | The manifest does not conform, so no inventory or citation answer is given. |

A caller treats Does not resolve and Cannot check as a broken citation. A
manifest that does not conform never yields an inventory.

Worked examples, valid and invalid, are the
[verify script's fixtures](../../../scripts/development-workflow/tests/fixtures/mockup-manifest-verify/).

## Citing designs from specs and plans

In an opted-in repository, a spec declares every screen and state its work
item affects, and a plan maps each one to the implementation paths and tasks
that build it (#2209). Every declaration must resolve in its mockup's manifest
before the stage opens or updates its pull request. A declaration that does
not resolve stops the stage: the stage never substitutes a similar screen, a
screenshot, a design-tool frame name or framework defaults for a missing
design. A repository that is not opted in is not affected by this section.

Protocol 01 ([Design references](protocols/01-generate-spec-protocol.md#design-references-opted-in-repositories))
and Protocol 02 ([Design mapping](protocols/02-generate-implementation-plan-protocol.md#design-mapping-opted-in-repositories))
describe the stage steps. This section is the single statement of the form,
the outcomes and their order.

### Declarations

A spec's `## Design References` section holds one table:

| Mockup | Screen id | State id | Link | What changes |
| --- | --- | --- | --- | --- |
| `mockups/web` | `login-email` | `invalid` | `[open](../../../../design/mockups/web/index.html#screen=login-email&state=invalid)` | Error copy under the email field |

A plan's `## Design Mapping` section holds the same first four columns,
followed by `Implementation paths` and `Tasks`. The header cells are exactly
these words.

- **Mockup** is the mockup folder relative to the design root:
  `mockups/<app>` for Monorepo apps and Knowledge repo, `mockups` for Single
  app.
- **Screen id** is one screen id, spelled as the manifest spells it.
- **State id** is one state id of that screen, or empty or `whole screen` for
  the screen as a whole, which opens its initial state and takes that state's
  applied kind.
- **Link** is one inline link `[text](target)` with no title. The target is
  the path of the mockup folder's `index.html`, relative to the document,
  followed by `#screen=<screen_id>&state=<state_id>`, or `#screen=<screen_id>`
  for a whole screen. `screen` comes first, both ids are the declared ids, and
  the link carries no other key (no `viewport` or `chrome`). This is the
  `CITATION_LINK` that `mockup-manifest-verify.sh resolve` prints and the
  order of the canonical address (see Address).
- **What changes** is a one-line note in the document's language.
- **Implementation paths** and **Tasks** (plan only) name the route, page or
  component paths and the plan tasks that build the declaration. Neither may
  be blank, `-`, `TBD` or `N/A`.

A work item that changes no screen says so in the same section, with a line
that starts `No screens affected`. A section holds declarations or that
statement, never both and never neither. Ids are cited as the manifest spells
them; a design-tool frame name, a file name or a screenshot is never a
declaration. Use `mockup-manifest-verify.sh inventory <manifest>` to list the
ids a mockup offers.

Living mockups are cited, never copied: a declaration points at the design
tree, and the stage does not copy a mockup into the development folder's
`assets/`.

A plan copies its spec's declarations and maps each one. It adds none: a
screen or state the plan finds affected but the spec did not declare stops the
plan for a spec amendment. A refactor plan has no spec, so it declares and maps
its own screens under the same rules, or states that no screen is affected.

### New screens and states

A declaration is written only after its screen or state exists in the
manifest.

- **Knowledge repository home**: the spec pull request adds the screen or
  state to the mockup and manifest itself. The documentation-stage check
  accepts design tree files in that pull request (see Spec pull request
  contents).
- **Product repository home**: the mockup change is its own backlog item,
  created through the normal backlog path before the spec stage continues.
  With `<mockup-item-id>` for that item and `<issue-id>` for the item whose
  spec declares the design:
  - the branch is `feature/<mockup-item-id>-<slug>-mockups`, created from the
    artifact base branch and merged into it;
  - the pull request says `Refs #<issue-id>` and never uses a closing keyword
    for `<issue-id>`; it may close `<mockup-item-id>`;
  - it is an ordinary `feature/*` pull request, with its release-note
    fragment, that changes only design tree files otherwise;
  - the spec stage of `<issue-id>` waits until it is merged.

  Never name the branch `feature/<issue-id>-<slug>-mockups`: post-merge
  cleanup reads the issue from the branch name and would close the declaring
  item before its spec exists.

Citing a design tree that lives in another repository is not supported yet; the
opt-in and the manifests are read from the repository that owns the spec and
plan.

### Reference check

`design-reference-check.sh` reads the opt-in, parses the section, and asks the
verify script whether each declaration resolves:

<!-- workflow-shell-contract: bash -->
```bash
bash scripts/development-workflow/design-reference-check.sh spec docs/specs/developments/<folder>/1_<slug>_specs.md
bash scripts/development-workflow/design-reference-check.sh plan docs/specs/developments/<folder>/2_<slug>_implementation-plan.md
```

A plan's spec is the `1_<slug>_specs.md` file in the plan's own development
folder; a plan without one is a refactor plan. The scripts README lists every
output key.

| Code value | Display label | Exit | Meaning |
| --- | --- | --- | --- |
| `not_applicable` | Not applicable | 0 | The repository is not opted in; nothing is checked. |
| `no_screens` | No screens affected | 0 | Opted in, and the document says the item changes no screen. |
| `resolved` | All references resolve | 0 | Every declaration resolves. |
| `section_missing` | Section missing | 1 | Opted in, and the section is missing, duplicated, holds an unrecognized table, or has neither or both of declarations and the statement; the stage is not ready. |
| `broken` | Broken references | 1 | One or more declarations are malformed, do not resolve or cannot be checked; the stage stops. |
| `undeclared_reference` | Undeclared reference | 1 | Plan only: the plan maps a screen or state its spec did not declare; the stage stops for a spec amendment. |
| `mapping_incomplete` | Mapping incomplete | 1 | Plan only: a declaration is not mapped, or has no path or no task; the stage is not ready. |
| `invalid_configuration` | Invalid configuration | 1 | The design block is unusable; every block problem is named and the stage stops. |

Exit 2, with nothing on stdout, is a caller or environment error: a usage
error, a missing or non-UTF-8 document, a document outside the repository
root, more than one spec beside a plan, a missing `python3`, a failed opt-in
read, or a verify script that failed or timed out. It is never read as Not
applicable; fix the call or the environment and run the check again.

**Stage decision table.** Rows are evaluated in order and the first match
decides. For a refactor plan the declared set is the plan's own declarations,
so rows 5 and 6 compare its mapping with those declarations, and row 5's
action is to add the screen or state to the plan's own declarations.

| # | Opt-in outcome | Document | Check result | Stage outcome |
| --- | --- | --- | --- | --- |
| 1 | Not opted in | Any | Not run | Continues as today (Not applicable) |
| 2 | Invalid configuration | Any | Not run | Stopped (Invalid configuration; names every block problem) |
| 3 | Opted in | Section missing, present with neither a declaration nor a statement that no screen is affected, or present with both | Not run | Not ready (Section missing) |
| 4 | Opted in | One or more declarations | Any declaration malformed, Does not resolve or Cannot check | Stopped (Broken references; names each broken declaration) |
| 5 | Opted in | Plan only: the mapping lists, or the plan would change, a screen or state its spec did not declare | Any other | Stopped (Undeclared reference; asks for a spec amendment) |
| 6 | Opted in | Plan only: a declaration of the spec is missing from the mapping, or is mapped with no path or no task | Any other | Not ready (Mapping incomplete) |
| 7 | Opted in | Section states no screen is affected | Nothing to check | Continues (No screens affected) |
| 8 | Opted in | One or more declarations | Every declaration Resolves | Continues (All references resolve) |

Not ready means the author completes the document and runs the check again;
the pull request is not opened or updated meanwhile. Stopped means the stage
stops before opening or updating its pull request and reports the named
action. Because row 4 comes before row 5, a plan entry that is both undeclared
and unresolvable is reported as Broken references first. The check detects a
mapping entry the spec did not declare; a screen the plan would change without
mapping it is the plan author's judgement, recorded the same way.

A declaration is malformed when it names no mockup or a mockup that is not
`mockups` or `mockups/<folder>`, names no screen or more than one, names more
than one state, or has no link, more than one link, or a link that does not
open the declared mockup, screen and state in the form above (an absolute
path, a URL scheme, a `?` query, keys out of order, a repeated or empty key,
the legacy `#<screen_id>` form, percent-encoding or any extra key). A missing
or unreadable manifest answers Cannot check, never an empty inventory.

**Stop message.** Each item needing action is one line:

```text
ACTION=<document>: <mockup> <screen_id> <state_id or whole screen>: <what is wrong>; <label>; <action needed>
```

The label is the verify script's answer (Does not resolve, Cannot check), or
Malformed, Undeclared reference or Mapping incomplete. The action is to fix
the declaration or add the screen or state to the mockup and manifest, fix the
manifest, correct the declaration, amend the spec to declare it (or, for a
refactor plan, add it to the plan's own declarations), or map it with paths
and tasks.

**Head currency.** The check prints `CHECKED_HEAD`, the commit it ran on, and
`CHECKED_CLEAN`, which is `true` only when Git reports no uncommitted change
to the paths the result depends on: the document, its spec, the design root
and `.ai-dev-workflow.yaml` (when not opted in, only the document and the
configuration file apply). The check runs again whenever the declarations or
the manifest change and before every push of the document. When
`CHECKED_CLEAN=false`, commit or revert the document, spec or design tree
changes; revert a `.ai-dev-workflow.yaml` edit or move it to its own pull
request; then run the check again. An opted-in spec or plan pull request
records one Document Quality Gate row:

```text
- Design references: <label> - <n> declarations checked at <CHECKED_HEAD short SHA>.
```

A row naming an older head is stale and decides nothing.

### Spec pull request contents

The documentation-stage check (`check-documentation-stage-alignment.sh`)
applies this table to a spec pull request. A design tree file is the design
README, the token file, or a file under the mockups folder, all under the
configured design root.

| # | Repository | Changed file | Accepted |
| --- | --- | --- | --- |
| 1 | Any | The spec document, or its development folder's assets | Yes |
| 2 | Opted in, Knowledge repository home, spec document changed in the same pull request | A design tree file | Yes |
| 3 | Not opted in, Product repository home, Invalid configuration, or no spec document changed | A design tree file | No (unexpected, as today) |
| 4 | Any | Any other file, including any other file under the design root | No (unexpected, as today) |

Rows are evaluated in order; the first match decides. The opt-in, home and
design root are read from `.ai-dev-workflow.yaml` at the pull request's head,
and only when a spec pull request that changes a spec document still has a
file today's rules reject. A pull request that changes the configuration file
itself is unexpected under row 4. When the configuration at the head cannot be
read, the check keeps today's result and says so in its reason. With the
design root at the repository root (`root: .`), the project `README.md` is the
design README, so a spec pull request may change it.

### Smoke and design review

In an opted-in repository, the declarations drive the smoke runbook and the
design review of the implementation: each declared state is opened at every
declared viewport with the controls off and compared with the implementation
at the same size. The [conformance check](#implementation-conformance) runs
before that comparison. Every Stopped result is reported Blocked, never
approved: a declared design that cannot be opened, a route that does not
resolve or does not exist, an incomplete runbook step, or a check that could
not complete.
[Protocol 04 §3b](protocols/04-smoke-test-protocol.md#3b-declared-state-steps-opted-in-repositories)
states how a declared state is opened and compared, and Protocol 91's
[Declared states](protocols/91-orchestrate-work-protocol.md#declared-states-opted-in-repositories)
subsection states how the design review is routed and decided. They use the
[Address](#address), [Frames and viewports](#frames-and-viewports),
[Chrome-off mode](#chrome-off-mode-and-captures) and
[Test hooks](#test-hooks) sections below, unchanged.

### UX/design gate

In an opted-in repository, the internal plan review and code review also check
the declarations: every declared screen and state is mapped and delivered, no
unlisted screen or state changes, new states exist in the manifest, and the
manifest verification passes. A design that cannot be read is reported Blocked,
never approved, and so is a Stopped result the design review recorded for the
same commits. The gate only reads a recorded
[conformance result](#implementation-conformance); it never runs the check. The rules, decision tables and result line are in the review
contract's
[UX/Design Gate](../../../REVIEW.md#uxdesign-gate-opted-in-repositories).

## Implementation conformance

In an opted-in repository, the smoke test and the design review run a
conformance check on every declared screen, state and viewport of a web
application (#2216). The check captures the mockup and the implementation as a
pair, judges the implementation's values against the design tokens, and looks
for the texts and controls the mockup marks. It uses no pixel threshold and no
image difference, asserts no layout, and never decides how the screen looks:
the by-eye comparison, on the paired captures, still does. It adds no gate.

[`mockup-conformance.sh`](../../../scripts/development-workflow/README.md#mockup-conformancesh)
runs it: `prepare` writes one case per declaration and viewport, the browser
reader `mockup-conformance-read.mjs` reads the two open pages, and `report`
applies the result table. Its browser provider is `playwright_cli`.

### Which text decides

A case is **covered** when the check runs and its result is not Not
applicable. In a covered case the [result table](#conformance-results) and
[what each stage does with it](#what-each-stage-does-with-a-result) prevail over
any earlier sentence, wherever it is written. In every other case the earlier
sentences keep their meaning.

### The mark

The mockup author adds `data-mockup-key`, with no value, to the key texts and
primary controls of a page:

- On a button, link or form field, by element or by `role`, it marks a
  **control**. On any other element it marks a **text**.
- Mark only text the product fixes, never sample data such as names, amounts
  or table rows.
- Only marks visible in the declared state at the viewport compared count. A
  state with none reports "No key texts or controls marked", which is an
  observation and not a finding. An image screen can have none.
- A marked text is present when the whole visible text of one element or one
  text node of the implementation equals it, ignoring letter case and repeated
  spaces. "Continue now" is not "Continue". Text is visible when a person can
  see it or scroll to it: not in a closed `<details>`, transparent, cut off by
  its container or placed where no scrolling reaches. **Known limit**: while a
  modal locks the scrolling of the page (`overflow: hidden` on `html` or
  `body`), the text and controls of the page below the window count as not
  visible, although closing the modal would bring them back. A mark on one of
  them is then reported as missing.
- A marked control is present when a visible control of the same type has the
  same accessible name, compared the same way. A link does not stand in for a
  button. A marked control with no accessible name, or a marked element that
  shows no text, is an observation: the mockup has the defect.

The example mockup of the scaffold carries marks. The mark is not part of the
manifest, and the viewer ignores it.

### The request

The actor (the design reviewer or the smoke tester) writes one JSON file from
the declared set, the runbook and the run. Every key is required; an unknown
key, a missing key, a wrong type or a declaration listed twice is an error
(exit 2), so nothing is assumed. A state the documents declare more than once
is one entry.

| Field | Content |
| --- | --- |
| `implementation_commit` | The full id of the implementation commit reviewed, also when no application is running; every running application serves it |
| `runbook` | The runbook's path in the artifact repository, or `null` |
| `provider`, `provider_available` | The configured browser provider, or `null`, and whether it works in this run |
| `applications` | One entry per application: `name`, base `address` or `null`, and the `reason` it is not running or `null` |
| `declarations` | One entry per declaration: `mockup`, `screen`, `state` (`null` for a whole screen), and the runbook step's `route`, `application`, `instructions`, `visible_sign` (each `null` when the step has no such line), `test_user_named`, `leave_out` and `not_web_application` |

Each entry of `leave_out` has a `selector`, a `reason` and `declared_change`:
the actor's answer to "does the declaration say this part changes?".

`--repo-root` is the artifact repository: the mockup, manifest, tokens and
runbook are read there, at its current commit, and uncommitted changes to them
or ignored files among them are an error. The base addresses are the running applications, which may come
from another repository. The check never looks for application source.

### Finding the screen

The first that applies is used:

1. the `Route` of the declaration's runbook step;
2. the manifest's `route` for the screen;
3. otherwise the route does not resolve.

A route opens as written when it starts with one `/` and has no variable part,
such as `:id`, `[id]`, `{id}`, `<id>`, `$id` or `*`. A runbook route that does
not open as written is Stopped; the manifest's is not tried instead. The
address opened is the application's base address followed by the route.

The state is reached only by following the runbook step. A whole screen or a
screen's initial state needs no instructions when opening the route is enough;
any other state needs them, and instructions always come with the visible sign
that shows the state was reached. The page is never edited to look like the
state, and a similar state is never used instead. The Design Mapping's
implementation paths say which code builds the screen; they are not another
way to reach it.

### The outcome the actor records

For every case `prepare` leaves pending, the actor opens the mockup, and the
implementation when the application runs, and calls the reader:

```js
const { readCase } = await import(`${tools}/mockup-conformance-read.mjs`);
await readCase(casePath, {
  mockup: await context.newCDPSession(mockupPage),
  implementation: await context.newCDPSession(implementationPage),
});
```

`implementation` is `null` when no implementation page could be opened; the
mockup is still read. The windows have the sizes the case gives in
`mockup_window` and `implementation_window`. When the mockup declares no
viewport both are `null`: open the mockup at full window, and the
implementation at the size of the mockup's **product window**, the frame
element that holds the product page without the browser bar or the device
frame.

The actor then writes the case's `outcome_file`, a JSON object with
`outcome`, a one-line `detail` (it may be empty only for `reached`) and, only
for `sign_in_page`, `session`: whether the run had a session for the page.

| `outcome` | Meaning |
| --- | --- |
| `reached` | The declared state is shown, with its visible sign when the step has one. A sign-in or "not found" page that is itself the declared screen is `reached` |
| `sign_in_page` | A sign-in page is shown in place of the screen |
| `missing_prerequisite` | The application did not answer at its address, or the test data, the user or the simulated answer the step names was not available, also when the page opened; the detail names it |
| `route_not_found` | The application answers that the route does not exist |
| `application_error` | The page opens with any other application error |
| `sign_not_shown` | The state is not shown although everything the step names was available |

A case with no outcome, or an unknown one, is never Conforms.

### Conformance results

Evaluated for each declaration and viewport; the first row that matches
decides. A row that names the whole run applies to every declaration.

| # | Situation | Result | Action needed |
| --- | --- | --- | --- |
| 1 | Not opted in | The check does not run | None |
| 2 | Whole run: the design block is invalid or cannot be read, or a declaration cannot be read or does not resolve | Stopped | Fix the design block, the declaration or the manifest |
| 3 | The item declares no affected screen, or has neither a spec nor a plan | The check does not run | None |
| 4 | The declared state is a reproduction (see Applied kind), the runbook step says the implementation is not a web application, or the configured browser provider works but the check does not support it | Not applicable | None; the declared state is compared by eye as before and the report says why the check did not run |
| 5 | Whole run: no browser provider is configured or available | Skipped | Configure or install the provider |
| 6 | The route does not resolve, the step does not say which of several applications it means, the instructions the state needs or their visible sign are missing, or the step leaves out a part the declaration says changes | Stopped | Complete the runbook step or the manifest's route |
| 7 | The mockup state is not reached | Stopped | Fix the mockup or make it available |
| 8 | The application is not running or not reachable, or the run lacks something the step names, such as a session or test data | Skipped | Supply what the reason names |
| 9 | The application answers that the route does not exist | Stopped | Correct the route, or build the missing page |
| 10 | The page opens with any other application error, or the step is followed and its visible sign does not appear | Finding | Fix the implementation |
| 11 | The check cannot complete, for example a capture or a page reading fails | Stopped | Fix the named cause and run again |
| 12 | A value that matches neither a token nor the mockup, or a marked text or control that is missing | Finding | Fix the implementation, or the design through its own path |
| 13 | None of the above | Conforms | None |

- A sign-in page in place of the screen is row 6 when the step names no user,
  row 8 when it names one and the run has no session for it, and row 10 when
  the run has the session.
- A step with no instructions whose route does not show the declared state
  needs them, so it is row 6.
- When the mockup reading is missing or failed, row 7 is undecided and the
  case is row 11, unless row 6 already applies.
- A row 11 result still lists the findings already made. An exit 2 of the
  helper is row 11.
- A result belongs to the implementation commit, the design tree commit and
  the application address it names. For any other commit it decides nothing.

### What each stage does with a result

The design review verdict comes from all the item's results together; the
first row that matches decides.

| # | Results of the item | Design review |
| --- | --- | --- |
| 1 | Any Stopped, or any other reason for Blocked | Blocked |
| 2 | Any Finding, or any other reason for Needs Revision | Needs Revision |
| 3 | Any Skipped, or any other reason for Skipped | Skipped, naming each declaration not compared |
| 4 | Every result is Conforms or Not applicable, and the by-eye comparison and the other checks find nothing | Approved |

| Result | Smoke step | UX/design gate at code review |
| --- | --- | --- |
| Conforms | Decided by eye | Nothing to add |
| Finding | FAIL, with expected versus actual | A blocking finding; gate result Findings |
| Stopped | BLOCKED | A Blocked finding; gate result Blocked |
| Skipped | Row 8: a prerequisite is missing, so the step records neither PASS nor FAIL and the run stops at its prerequisites, unless another step is FAIL or BLOCKED. Row 5: a person who can open both pages decides by eye, and the step says the check was skipped and why | Nothing to add; never read as a pass |
| Not applicable | Decided by eye | Nothing to add |

In a covered case, when a declared state is not reached in the implementation,
the conformance result gives the cause and the by-eye result is
`Not compared: <cause>`. It is Differs only under result row 10. A Not
applicable result changes nothing: a page that cannot be brought to the
declared state is still Differs in the design review and FAIL in the smoke
test, and a page that cannot be opened, or a login without a session, is still
Skipped in the design review.

### Values compared

On the visible elements of the implementation: text, background and border
colour; font family and font size; padding, margin and gap; and corner radius.
Each side, corner or gap is judged by itself. Nothing else is compared: not
size, position, line height, font weight, shadow or animation.

Only values the product sets are compared. Left out, and never a finding:

- a value the browser gives when the product sets none;
- an inherited value, which is compared once, where it is set;
- zero, transparent and none;
- space the layout works out, such as automatic margins and percentages;
- the corner radius of a radio button the browser draws itself, which is always
  round;
- content of another site embedded in the page;
- the parts the runbook step leaves out, with everything inside them. A marked
  text or control inside one is still required, and a part that matches
  nothing on the page is an observation.

Generated content (`::before`, `::after`) and placeholders are not read, and
neither is the value typed in a field.

Values are compared by meaning: one colour in two notations is equal, relative
lengths are resolved at the viewport compared, and a font family is its first
named family, ignoring case and quotes. The first row that matches decides:

| # | The implementation's value | Judged as |
| --- | --- | --- |
| 1 | Equals the value of any token in the token file | Conforms |
| 2 | Equals a value the mockup shows for the same property, on any side, corner or gap, in that state | Observation: the mockup uses a value outside the tokens |
| 3 | Anything else | Finding |

A token that is a list of lengths counts for each of them. A token written
with `var()` is resolved from the token file alone; one whose reference does
not resolve has no value, matches nothing and is an observation.

### The report

`report` prints the result of every case and, between `REPORT_BEGIN` and
`REPORT_END`, the Markdown every runner shows. Its first line, once for the
whole run, names what was compared:

```markdown
**Conformance**: implementation `<sha>`, design tree `<sha>`, application `<address>`
```

A case names its result, the action, the findings, the observations and the
parts left out:

```markdown
**sign-in invalid, mobile (393 × 852)**: Finding
- Action: Fix the implementation, or the design through its own path
- button "Continue", background #3366ff matches no token
- text "Sign in" is marked in the mockup and not visible
- Left out: .chat-widget (third-party component)
```

Reported addresses drop user information and query. The report quotes interface
text, so read it before posting it.

## Viewer and shell

A mockup page built on the shell shows the product full-bleed, with a pages
drawer on the left and an inspector drawer on the right, both rendered from the
manifest (#2207). The viewer is `mockups/shared/viewer.js` and its styles are
`mockups/shared/viewer.css`. The scaffold's `mockups/example-app/` is a working
example.

### Opening a mockup

A mockup opens in two ways, with no build step, no install and no network:

- **`file://`**: double-click the app's `index.html`.
- **HTTP**: serve the mockups folder and open the app's folder.

<!-- workflow-shell-contract: bash-zsh -->
```bash
cd design/mockups && python3 -m http.server 8765 --bind 127.0.0.1
```

Then open `http://127.0.0.1:8765/<app>/#screen=<screen_id>&state=<state_id>`.

The manifest is loaded as a classic script, so no data request is needed under
`file://`. Share the whole mockups folder (the shared viewer folder, the app
folders and their assets) together.

### The viewer and the page

The viewer renders the pages drawer, the state list, the inspector rows, the
viewport switch and the chrome-off mode from the manifest. The page owns its
product: its screens, their styles and any product behaviour. The viewer never
edits product content and does not check the manifest; the verify script does.

A page provides:

- one element with class `screen` per HTML screen, with the id `s-<screen_id>`
  or the manifest's `dom_id`;
- one empty `<div id="mockup-viewer"></div>`;
- at the end of `<body>`, the viewer script, the manifest script and a boot
  script:

```html
<div id="mockup-viewer"></div>
<script src="../shared/viewer.js"></script>
<script src="./mockup-manifest.js"></script>
<script>
  MockupViewer.loadManifest()
    .then((manifest) => MockupViewer.init(manifest, { appName: 'Example app' }))
    .catch(() => MockupViewer.init(null, { appName: 'Example app' }));
</script>
```

One page plays two roles, decided once at load from the window name. Opened
directly, it is the **host**: it reads the address, hides its own screen
elements, paints the reviewer shell and shows the product in a frame. Loaded in
that frame, it is the **product**: it shows one screen element, hides the rest
with the `hidden` attribute and sets `data-state="<state_id>"` on the one shown,
so a page styles its states with selectors such as `[data-state="invalid"]`.
The product has its own window at the size shown, so its media queries behave as
in a window of that size.

### Interface

The viewer defines one global, `MockupViewer`:

| Operation | Signature | Purpose |
| --- | --- | --- |
| `loadManifest` | `(url?)`, returns a promise of the manifest | Load the manifest: the one the manifest script defined, else an embedded `<script type="application/json" id="mockup-manifest">` block, else `url` by `fetch`. Rejects when none is found. |
| `init` | `(manifest, options)`, returns the viewer | Initialise the page in its role: build the shell, or show the product. `options`: `appName` (the pages drawer heading), `navHandlers`, `onShow`. A `null` manifest shows the no-manifest message. |
| `buildNav` | `(manifest, navRoot, onNavigate, navHandlers)` | Build the pages navigation into `navRoot`. A click runs `navHandlers[screen_id]` when there is one, else `onNavigate(screen_id)`. |
| `buildDomMap` | `(manifest)`, returns `{ screen_id: dom_id }` | Map each screen to its page element. |
| `getTargetFromUrl` | `(manifest, domMap, hash?)`, returns `{ screenId, stateId, viewportId, chromeOff, canonicalHash, corrected }` | Read what an address opens. It changes nothing; without `hash` it reads the page's. |
| `updatePanels` | `(manifest, screenId, stateId)` | Update the drawers' highlighted entry and state list for a screen and state. |
| `updateMeta` | `(manifest, screenId, stateId, options?)` | Update the inspector's metadata rows (`options.root` replaces `#meta-panel`). |

`init` returns an object with `show(screenId, stateId)`. In the product it moves
the product to a screen and state; in the host it does nothing.

Two optional page hooks run in the product:

- `onShow(screenId, stateId)` runs after the viewer switches the screen or
  state, for product side effects. It does not run again for the target already
  shown.
- `navHandlers[screen_id]()` runs instead of the default switch when a reviewer
  selects that screen in the pages drawer, and for no other navigation. It moves
  the product with `viewer.show`. A handler that shows something later, after it
  returns, counts as a navigation the product started.

### Rules for product code

- Put all product content inside `.screen` elements, and scope product styles
  to them so they do not restyle the shell.
- Address your own window: the product runs in a frame.
- Move only through `viewer.show` or links whose `href` starts with
  `#screen=`. Never assign `location` or `location.hash`: a fragment navigation
  inside the frame adds a browser history entry of its own.
- Do not redirect from `onShow` while the page loads: that is a navigation the
  product started, so it adds a history entry that Back returns through.

### Address

The page's hash is the whole review state:
`#screen=<screen_id>&state=<state_id>&viewport=<viewport_id>&chrome=off`.

- `screen` is a screen id, `state` a state id of that screen, `viewport` a
  declared viewport id; only `chrome=off` has a meaning.
- Every key is optional. A key with an empty value counts as not given, the
  first occurrence of a repeated key counts, and other keys are ignored.
- A hash with no `=` is the legacy form `#<screen_id>`. A screen id is never
  read as carrying a state.
- After every resolution the address is replaced with the canonical form of
  what is shown: the keys in the order above, `state` only when the screen has
  states, `viewport` only when the size shown is a viewport, and `chrome=off`
  only in chrome-off mode. Replacing it adds no history entry.

The screen is decided first, then the state, the viewport and the chrome mode.
The default screen is the manifest's `default_screen`, or its first screen when
that names none. Rows 1 to 5 decide the screen and exactly one matches; rows 6
to 8 then decide the state and exactly one matches.

| # | Address | Screen opened | State opened |
| --- | --- | --- | --- |
| 1 | No screen given, and no legacy form | Default screen | Rows 6 to 8, as if no state were given |
| 2 | A screen given that exists | That screen | Rows 6 to 8 |
| 3 | A screen given that does not exist | Default screen | Rows 6 to 8, as if no state were given |
| 4 | Legacy form naming a screen that exists | That screen | Rows 6 to 8, as if no state were given |
| 5 | Legacy form naming no screen | Default screen | Rows 6 to 8, as if no state were given |
| 6 | The opened screen has no states | | None, and any state given is dropped |
| 7 | A state given that exists in the opened screen | | That state |
| 8 | No state given, or one the screen does not have | | The initial state, or the first state when none is marked initial |

### Shell

- The product canvas fills the window. The two drawers and the scrim are
  overlays fixed to the window; opening or closing one never resizes, moves or
  reflows the product. The product is never placed inside a drawer. The shell's
  controls use a neutral style of their own and sit above the product.
- Both drawers start closed, and opening one closes the other. A scrim covers
  the product while either drawer is open. A drawer closes when a screen or state
  is selected in it, by its close button, by the scrim and by `Escape`. The edge
  controls stay reachable at every viewport and in narrow windows; a drawer is at
  most `min(320px, 92vw)` wide.
- Accessibility: the edge controls are buttons named `Open pages` and
  `Open inspector` that say whether their drawer is open. The drawers are
  labelled `Pages` and `Inspector` and are hidden from assistive technology
  while closed. Opening a drawer focuses its close button; closing it returns
  focus to the edge control that opened it. Every control is a button.
- Drawer headers: the pages drawer has a level-two heading with the mockup's
  name (`appName`) and, under it, the link format `#screen=…&state=…` verbatim.
  The inspector has the level-two heading `Inspector` and no subtitle. Each
  header has a close button.
- The shell's structure text is English. Each shell message says what is
  missing in one sentence, so the canvas is never blank.

### Pages drawer and state list

- The pages drawer shows each navigation group under its label with its entries
  in manifest order, nested entries indented under their parent. An entry with
  no label shows its screen id.
- The highlighted screen is the current screen's `nav_screen` when it names a
  screen, otherwise the current screen. Every entry citing it is highlighted,
  and the entries above each are marked as its parents. When no entry cites it,
  nothing is highlighted.
- For a screen with states, the inspector lists every state in manifest order
  under the screen's `state_label`, else its `title`, else its id, with the
  current state marked. A state with no label shows its state id. A screen with
  no states shows a message that it has no local states.
- The browser tab's title is the state's `title`, else the screen's `title`,
  else the screen id.

### Inspector rows

Rows appear in this order, labelled with these names. The value elements have
the ids `meta-<row>`.

| Row | Value | When |
| --- | --- | --- |
| `screen` | The screen id | Always |
| `state` | The state id, or `—` when the screen has no states | Always |
| `route` | The screen's `route`, or `—` | Always |
| `url` | The screen's `url`, or `—` | `browser` frame only |
| `kind` | The screen's content type, `html` when absent | Always |
| `persona` | The current state's `persona` value | Reproduction only, and only when present |
| `forced` | The current state's `forced` value | Reproduction only, and only when present |
| `updated` | The manifest's top-level `synced_at` as written, or `—` | Always |

`persona`, `forced` and `synced_at` are not fields of the manifest contract
above: the verify script ignores them, and the viewer shows them when they exist.
A generated manifest omits `synced_at`. "Reproduction only" means the file kind.

### Frames and viewports

The manifest's `frame` decides how the product is framed. `desktop` and
`browser` render it full-bleed, and `browser` adds a browser bar that shows the
current screen's URL. `phone` centres a device frame in the canvas. The browser
bar and the device frame are part of the product frame, not the shell.

A mockup that declares more than one viewport shows a persistent viewport
switch, outside the drawers and above the product, listing each viewport by its
label and marking the active one. The viewport is part of the address, so a size
can be linked. It is a review setting, never a state, and every declared
viewport is available for every state. "Design intent" and "Reproduction" below
mean the file kind. Row 8 is checked first; otherwise exactly one of rows 1 to 7
matches.

| # | Manifest and address | Size shown | Switch |
| --- | --- | --- | --- |
| 1 | No viewports declared | Full window (any viewport given is dropped) | None |
| 2 | One viewport declared, Design intent | Full window, or that viewport when the address names it | None |
| 3 | One viewport declared, Reproduction | That viewport | None |
| 4 | Several declared, Design intent, none given | Full window | Shown, none active |
| 5 | Several declared, Design intent, a declared one given | That viewport | Shown, that one active |
| 6 | Several declared, Reproduction, none given | The first declared viewport | Shown, that one active |
| 7 | Several declared, Reproduction, a declared one given | That viewport | Shown, that one active |
| 8 | Viewports declared, and the address names an undeclared one | As if none were given (rows 2, 3, 4 or 6), and the value is dropped | As in that row |

**Full window** means the product fills the canvas, except a `phone` frame,
which shows its device frame at the first declared viewport's size, or at
393 × 852 when none is declared. **That viewport** means the product is rendered
at exactly that width and height, centred and never scaled; when it is larger
than the window, the canvas scrolls. The canvas is a keyboard focus stop, a
region named `<appName> canvas` that comes before the product in tab order, so
the arrow keys scroll it.

### Navigation and history

Every selection in the shell (a screen, a state, a viewport) updates the address
and adds one history entry, even when it names what is already shown. Selecting
a screen opens its initial state. A navigation the product starts adds one entry
unless it names the target already shown. Editing the address by hand, and going
back or forward, update the canvas and the drawers by the same tables and add no
entry of the viewer's own.

### Chrome-off mode and captures

With `chrome=off` the page paints no edge control, viewport switch, drawer or
scrim, and `Escape` opens nothing. The browser bar and device frame stay, and
the size shown is the same as with the shell. Every navigation keeps
`chrome=off` in the address. Any other value is dropped and the shell is shown.

Screenshots and comparisons use `chrome=off`: closing the drawers is not enough,
because the edge controls stay painted over the product. A capture tool opens
the full address, then waits for `data-mockup-ready` (see Test hooks).

### Images and messages

- An image screen (`kind` `image`) needs no page element: the product shows the
  image at its `export` path, read from the app folder, with the screen's title,
  or its id, as the text alternative.
- With no manifest, or a manifest that lists no screens, the canvas shows a
  message saying so.
- When the page has no element for a screen, the product shows a message naming
  the screen id.

### Test hooks

These `<body>` attributes are read-only signals for tests and capture tools:

| Attribute | Set on | Meaning |
| --- | --- | --- |
| `data-mockup-ready="1"` | Host and product | The product has shown a target (the host sets it after the first product report it applies). |
| `data-mockup-error` | Host: `no-manifest`, `frame-timeout`. Product: `no-manifest`, `on-show`. | Something failed: no manifest, no answer from the product frame within 10 seconds, or `onShow` threw. |
| `data-mockup-screen`, `data-mockup-state`, `data-mockup-hash` | Host and product | The target shown and its hash. |
| `data-mockup-viewport`, `data-mockup-chrome` | Host | The viewport shown (empty for Full window) and `on` or `off`. |

### Message protocol

Informative. Host and product talk over `postMessage` (`mockup-viewer/1`),
exchanging ids only. Under `file://` every origin is `null`, so each side
accepts a message only from the other window.

| Direction | `type` | Fields | Effect |
| --- | --- | --- | --- |
| Host to product | `mockup-viewer:show` | `seq`, `screen`, `state`, `handler` | The product shows the target, or runs the page's handler. |
| Product to host | `mockup-viewer:shown` | `seq` (when answering), `screen`, `state` | The host updates the address, drawers and title. A reply to an older `seq` is ignored. |
| Product to host | `mockup-viewer:key` | `key` (`Escape`) | The host closes the open drawer. |

A selection or address edit made before the product's first report is kept: the
host does not apply that report, and sends the target it holds again.

### Automated test coverage

`scripts/development-workflow/tests/test-mockup-viewer.sh` opens the example in
headless Chrome. It reports Not applicable in a repository without the scaffold,
fails when Chrome is missing in CI, and reports a visible skip when Chrome is
missing elsewhere. The suite runs on a pull request only when the workflow test
harness starts, so a pull request changing only scaffold files is covered by the
nightly full run.
