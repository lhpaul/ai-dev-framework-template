# Mockup framework: adopt the framework in an existing repository — Spec

**Depends on**: 2211-mockup-framework-layout, 2206-mockup-manifest-contract, 2207-mockup-viewer-shell, 2208-setup-design-bootstrap

---

## Overview

Project setup can start a design tree and record the design opt-in, but it
only runs for new projects. Repositories that already exist, some with their
own design tree, have no documented way to adopt the HTML Mockup Framework.
This item adds that way: a protocol section in the workflow documentation that
any agent or person can follow, more than once. It compares what the
repository has with the framework, reports every difference with how to
correct it, optionally installs or updates the shared viewer, and records the
opt-in only when the repository's manifests conform or it has no mockups yet.
It never edits the project's own screens, manifests, tokens or READMEs, and
never moves a design tree.

Source: issue #2214 (no comments), epic #1470, and the human decisions recorded
for this item on 2026-12-17, 2026-12-18 and 2026-12-19.

---

## Resolved Decisions

Decided by Luis (LH) on 2026-12-17, 2026-12-18 and 2026-12-19, and not reopened
here:

- **D1 — Adoption is a protocol section (LH, 2026-12-17, option 1A).** It
  lives in the workflow documentation, which template sync already delivers to
  existing repositories. It is neither a `/sync-template` hook nor its own
  command.
- **D2 — A design tree in another repository is out of scope (LH, 2026-12-17,
  option 2A).** Citing it from this repository is proposed as a separate item
  (see Proposed Follow-up Item). This item does not create that item.
- **D3 — Manifests that do not conform are reported, never edited (LH,
  2026-12-17, option 3A).** Each difference is reported with how to correct
  it. Each team, for example RADAR or Leasity, migrates its manifests in its
  own pull request.
- **D4 — The `design` block is written only when the manifests conform or
  there are no mockups yet (LH, 2026-12-17, option 4A).** Otherwise adoption
  ends as Pending differences.
- **D11 — Product repositories driven by a workflow hub are not covered (LH,
  2026-12-17, option 2A of the review questions).** Template sync does not
  deliver the framework reference or the verify script to them. That delivery
  joins the separate item proposed under D2. Adoption stops there and says
  why.
- **D12 — The starter tree is offered again in an adopted repository whose
  design root is empty (LH, 2026-12-17, option 1A of the review questions).**
  This happens when the starter tree was refused on an earlier run. It adds no
  new outcome and no new viewer result.
- **D13 — A design root in a Git submodule is not accepted (LH, 2026-12-17,
  option A of the cycle 4 questions).** It belongs to another repository, so D2
  applies, whether or not the submodule has been downloaded.
- **D14 — The viewer and the starter tree come only from the template version
  of the last template sync (LH, 2026-12-18, option A of the cycle 6
  questions).** That is the version the repository records as synced
  (`template.last_synced_version`), so the viewer always matches the framework
  reference the repository has. When no version is recorded, neither the viewer
  nor the starter tree is offered.
- **D15 — A Git submodule elsewhere under the design root is a pending
  difference (LH, 2026-12-18, option A of the reviewer loop question).** A Git
  submodule under the design root and outside the mockups folder, downloaded or
  not, is always a pending difference, as one under the mockups folder is. Its
  content is not read, since it belongs to another repository (D2, D13). This
  holds only when the design root is not the repository root (D16).
- **D16 — D15 does not apply when the design root is the repository root (LH,
  2026-12-19, option A of the reviewer loop question).** There the comparison
  looks only at the mockups folder (BR5), so a Git submodule elsewhere in the
  repository is not a pending difference. A Git submodule under the mockups
  folder still is one.

Taken from the brief and the framework contract:

- **D5 — One copy of the home and kind questions (#2214, #2208 D4).** Adoption
  links to the framework reference's "Choosing the home and kind" section and
  does not restate the questions, options or consequences.
- **D6 — Adoption never moves a tree (#2214).** A home change is a human
  decision made outside adoption.
- **D7 — The framework contract is unchanged (#2211, #2206, #2207).** The
  layout, the `design` block, the manifest contract, the verify script and the
  viewer are used as they are.

Derived by this spec, and open to override at spec review:

- **D8 — A viewer the project changed is never replaced.** Existing
  repositories have viewers of their own whose pages depend on them, so
  replacing one would break the project's screens. Adoption installs the
  viewer where there is none and updates only an unmodified copy of an earlier
  template version. Any other viewer is reported and left alone.
- **D9 — A mockup page with no manifest is a pending difference.** D4 allows
  the block when there are no mockups *yet*. Pages without a manifest are
  mockups that no stage can cite, so they count as not conforming, unless the
  person says the page is not a mockup. A symbolic link under the design root,
  outside the mockups folder, that leads to a folder is treated the same way
  when the design root is not the repository root; with the repository root,
  only the mockups folder is compared (D16).
  For the same reason, a manifest outside the mockups folder is a pending
  difference even when its content conforms, and so is a folder that cannot be
  compared (BR5, items 2 and 4).
- **D10 — Layout differences do not block adoption.** D4 names manifests
  only. A missing README, for example, is reported but does not hold the
  opt-in back.

---

## Terms

- **Design root**: the folder of the design tree, `design/` by default.
- **Git submodule**: a folder inside this repository, other than the repository
  root, that Git records as a submodule, downloaded or not. Such a folder that
  holds a Git repository of its own without being recorded is treated the same
  way. A design root is a Git submodule, or is inside one, also when a symbolic
  link at it or above it leads there.
- **Real folder**: a folder that is not a symbolic link, is not a Git submodule
  and is not inside one.
- **Empty design root**: nothing exists at the design root, or it is a real
  folder that can be read in full and holds no file, no symbolic link and no
  Git submodule at any depth. A design root that is a symbolic link, or that
  has a symbolic link or a file above it inside the repository, is never empty.
  Neither is one that is a Git submodule or is inside one, even when the
  submodule has not been downloaded.
- **Comparison report**: the list of differences one run finds.
- **Pending difference**: a difference that keeps the opt-in from being
  recorded (BR5). Every other difference is a **layout difference** (BR6).
- **Viewer files**: the framework's two shared files, the viewer and its
  styles, in the shared folder of the mockups folder.
- **Starter tree**: the template's design scaffold, as project setup copies it.

---

## Use Cases

### Use Case 1: Adopt a repository whose manifests conform

**Actor**: A team lead or maintainer, with the agent following the section.
**Preconditions**: The repository received the framework through template
sync, has a design tree, and has no `design` block.

**Steps**:

1. The person asks the agent to adopt the framework. The agent runs the start
   checks (Outcome resolution, rows 1 to 4).
2. The agent proposes `design/` as the design root; the person keeps it or
   names another.
3. The person confirms the repository type: Monorepo apps, Single app or
   Knowledge repo.
4. The agent compares the tree with the framework and shows the comparison
   report. It changes nothing. For each folder of pages without a manifest, and
   each linked folder treated as one (BR5), it asks whether they are mockups.
5. The agent asks the home question, whether the tree lives in this
   repository, and the kind question, using the single copy of the home and
   kind questions. It shows the kinds the existing manifests declare.
6. When the viewer can be installed or updated, the agent offers it (Use Case
   4).
7. The agent shows the approval summary, and the person approves it.
8. The agent makes the approved viewer change, if any, checks the manifests
   again, writes the `design` block, and runs the exit check.

**Postconditions**: The repository is opted in with the chosen design root,
home and kind. Only the workflow configuration and the approved viewer files
changed. The outcome is Adopted.

**Information shown**:

- The comparison report: each difference, where it is, what was found, what
  was expected and how to correct it.
- The approval summary: design root, home, kind, repository type, the exact
  files that will be written, and that the block is written only if the
  manifests conform.
- The final report: the outcome, the viewer result, the exit check's answer
  and the remaining layout differences.

**Actions available**:

- Answer, correct an answer at the approval summary, refuse the viewer change
  only, or stop at any point (BR20, BR21).

**Considerations**:

- A correction decides again everything that depends on the corrected answer,
  then shows the summary again (BR20).
- The changes reach the integration branch through the repository's normal
  pull request path. Adoption never merges.

### Use Case 2: Adopt a repository whose manifests do not conform

**Actor**: A team lead or maintainer, with the agent.
**Preconditions**: As Use Case 1, but at least one pending difference exists,
for example a manifest written as a JavaScript object literal or wrapped in a
function.

**Steps**:

1. Steps 1 to 7 of Use Case 1 run. The summary says which pending differences
   hold the block back. When there is no viewer change to make, nothing would
   be written, so no approval is asked.
2. After any approved viewer change, the agent checks the manifests again and
   finds pending differences.
3. The agent does not write the `design` block and shows the outcome Pending
   differences with the full list.

**Postconditions**: The repository is not opted in and no manifest changed.
The team corrects the differences in its own pull request and runs adoption
again.

**Considerations**:

- Every problem the verify script names is reported, not only the first one.
- The home and kind chosen are repeated in the report but stored nowhere, so
  the next run asks again.

### Use Case 3: Adopt a repository with no design tree

**Actor**: A team lead or maintainer of an existing repository, for example
one that declined the design step during setup.
**Preconditions**: The design root is empty, and the repository has no
`design` block.

**Steps**:

1. Steps 1 to 5 of Use Case 1 run. The comparison reports that there are no
   mockups yet.
2. The agent offers the starter tree, as project setup would copy it.
3. The person accepts or refuses it. On accepting, the agent asks for the
   product name and the app names that project setup records in the Project
   sections. The person approves the summary.
4. The agent copies the starter tree if accepted, writes the `design` block
   and runs the exit check.

**Postconditions**: The outcome is Adopted. The exit check answers Conforms
with the starter tree, or No mockups found without it.

**Considerations**:

- Without the starter tree, the missing layout files are listed as layout
  differences.
- When the design root is not empty, the starter tree is not offered. The
  report names the files found when there is no mockup, so a person who wants
  the starter tree can remove a placeholder such as `.gitkeep` and run again.
- A starter tree refused here is offered again on a later run while the design
  root is still empty (Use Case 5).

### Use Case 4: Install or update the viewer

**Actor**: A team lead or maintainer, with the agent.
**Preconditions**: The design root is not empty.

**Steps**:

1. The agent compares the viewer files with the template's and determines the
   viewer state (Viewer resolution).
2. When the state allows a change, the agent names the template version, the
   files and the change, and asks whether to make it.
3. On yes, the change is listed in the approval summary and made after
   approval.

**Postconditions**: The viewer files are the template's, or exactly as they
were. No other file under the design root changed.

**Considerations**:

- The viewer change is optional and independent of the opt-in: it can be made
  when the outcome is Pending differences or Already adopted.
- The offer says that pages using a viewer of their own under other file names
  keep using it, and that the change does not touch them.
- After a change the agent tells the team to open a mockup to confirm it still
  looks right.

### Use Case 5: Run adoption again on an adopted repository

**Actor**: A maintainer, with the agent.
**Preconditions**: The repository has a valid `design` block.

**Steps**:

1. The agent reads the design root, home and kind from the block and asks for
   none of them. It confirms the repository type, unless the home is Knowledge
   repository (BR4).
2. It shows the comparison report, asks about folders of pages without a
   manifest as in Use Case 1 (earlier answers are stored nowhere), and offers
   the viewer change when one applies. When the design root is empty, it offers
   the starter tree instead, as in steps 2 and 3 of Use Case 3.
3. After the person approves the summary, the agent makes the approved change,
   if any.
4. It runs the exit check.

**Postconditions**: The block is unchanged. The outcome is Already adopted, or
Pending differences when the tree no longer conforms.

**Considerations**:

- Refusing the starter tree again leaves the repository as it was, and the
  outcome is Already adopted.
- Stopping before the approval does not end the run early: the comparison and
  the exit check still run and decide the outcome (BR21).
- When the block's design root is a Git submodule or is inside one, the run
  ends as Pending differences (BR5, item 4). The report says that a design tree
  in another repository is not supported yet (D2).

### Use Case 6: The design tree belongs in another repository

**Actor**: A team lead or maintainer, with the agent.
**Preconditions**: The repository has no `design` block.

**Steps**:

1. The person answers that the design tree does not live in this repository,
   optionally naming the repository.
2. The agent asks no kind question and offers no viewer or starter tree.
3. The agent shows the outcome Recorded for another repository and says to run
   adoption there, or project setup when that repository is new. It also says
   that a product repository driven by a workflow hub is not covered yet (D11).

**Postconditions**: This repository is unchanged. If it holds a design tree,
the report says the tree is still here, that the same tree must not be kept in
both places, and that moving it is the team's decision.

**Considerations**:

- A design root that is a Git submodule, or is inside one, belongs to another
  repository. The agent says so as soon as it is proposed or named, and does
  not accept it (BR4). When the person then answers that the tree does not live
  here, the report names the submodule instead of saying that a tree is still
  here.

---

## Business Rules

### Running adoption

- BR1 (on request only): Adoption runs only when a person asks for it. Project
  setup, template sync and the workflow stages may point to it; none of them
  runs it.
- BR2 (read-only until approved): Nothing is written before the person
  approves the summary. Only files named in the approved summary are written.
- BR3 (what it may write): Adoption writes only the `design` block in the
  versioned workflow configuration, the viewer files, and the starter tree
  where the design root is empty. It never edits, moves, renames or
  deletes any other file, including the project's screens, manifests, tokens
  and READMEs.
- BR4 (answers): An answer outside the offered options is asked again. In a
  repository with no block, a person who stops answering has declined (BR21
  covers the other cases); leaving only the question about pages without a
  manifest open is not declining (BR5, item 3). The design root follows the
  framework's rules for it, so the repository root is accepted as a design
  root, as the opt-in check allows (project setup refuses it because it creates
  a new tree there). It must be an existing folder that resolves inside the
  repository, or a path where nothing exists and every existing part above it
  inside the repository is a real folder. A design root that is a Git
  submodule, or is inside one, belongs to another repository (D13) and is not
  accepted: the person names another design root, or answers that the tree does
  not live in this repository (row 6). Any other design root, the proposed
  default included, is asked again with the reason. As in project setup, the
  repository type is always Knowledge repo when the home is Knowledge
  repository: when the person confirmed another type, the agent says so, uses
  Knowledge repo and repeats the comparison before the summary. When the person
  confirmed Knowledge repo and the home is Product repository, the repository
  type is asked again, with Monorepo apps and Single app as the options.

### Comparison

- BR5 (pending differences): These are the pending differences:
  1. A manifest under the design root does not conform. Each manifest is
     checked by the verify script, which works before the opt-in exists.
  2. A manifest is outside the mockups folder, where the stages would not find
     it.
  3. An HTML page under the design root has no manifest in its own folder or in
     a folder above it within the design root, and the person has not said it
     is not a mockup. Pages are reported by folder. An unanswered question
     counts as a mockup.
  4. The design root resolves outside the repository, is a Git submodule or is
     inside one, is a broken symbolic link or is under one, exists and is not a
     folder, or has a file above it where a folder is expected; the design root
     or a folder under it cannot be read; the mockups folder is a symbolic
     link, a Git submodule or not a folder; a folder under the mockups folder
     is a symbolic link or a Git submodule; a folder under the design root and
     outside the mockups folder is a Git submodule, downloaded or not (D15,
     D16);
     or, under the mockups folder, a manifest or an HTML page is a symbolic
     link, or another file is a symbolic link that leads outside the design
     root. In each case the comparison would
     be incomplete or would judge another repository's files.

  When the design root is not the repository root, these rules apply under the
  design root and outside the mockups folder. A symbolic link there that leads
  to a folder, wherever that folder is, is not followed. It is reported by
  name and treated as a folder of pages without a manifest (item 3): the agent
  asks whether it holds mockups, and an unanswered question counts as yes. The
  correction is to keep those mockups in a real folder under the mockups
  folder, with a manifest. A Git submodule there, downloaded or
  not, is a pending difference (item 4, D15) and its content is not read: the
  correction is to take it out of the design root. A symbolic link there that
  leads to a file outside the design root is reported by name and its content
  is not read: when it is the token file, the token file counts as missing
  (BR6); when it is an HTML page, it still counts as a page (item 3); any other
  is a layout difference.

  The shared viewer folder is excluded from items 1 to 4, as it is from the
  verify script's tree check. When the design root is the repository root,
  items 1 to 4 look only at the mockups folder and the paragraph above does not
  apply (D16). A Git submodule, a symbolic link or an HTML page elsewhere in
  the repository is not asked about, is not a pending difference and is not
  reported. A Git submodule under the mockups folder still is a pending
  difference. The one exception is the token file: when it is a symbolic link
  that leads out of the repository, it counts as missing (BR6).
- BR6 (layout differences): A missing design README, token file, mockups
  README, mockups folder or shared folder; a Framework section that is missing
  or differs from the template's; mockups placed differently from the chosen
  repository type; and two layouts mixed in one tree are layout differences. A
  file where a folder is expected, or a folder where a file is expected, counts
  as missing, except at the mockups folder, where it is a pending difference
  (BR5, item 4). They are reported and never block the opt-in by themselves. A
  missing token file also makes every Design intent manifest not conform, which
  is a pending difference (BR5, item 1). When the template version cannot be
  read, the report says the Framework sections were not compared.
- BR7 (complete and actionable report): The report lists every difference of
  the run. Each entry names the file or folder, the place inside it when there
  is one, what was found, what was expected and how to correct it. Pending
  differences come first. For a manifest that is code instead of data, the
  correction says to turn it into the single data assignment of the manifest
  contract, keeping its screen and state ids when they are valid.
- BR8 (no mockups yet): A repository has no mockups yet when the design root
  is empty, or when the tree has no manifest and no pending difference.

### Recording the opt-in

- BR9 (when the block is written): The `design` block is written only when the
  repository has no block, the person chose this repository as the tree's
  place and approved the summary, and no pending difference (BR5) remains when
  the comparison is repeated after the approved viewer or starter tree
  change.
- BR10 (what is written): The block holds the home, the kind and, when it is
  not the default, the design root. Every other value of the workflow
  configuration is unchanged. When no configuration file exists, one is created
  to hold the block. A configuration that is a symbolic link is not extended
  (Outcome resolution, row 3), wherever it leads: as with the viewer files,
  adoption never writes through a symbolic link.
- BR11 (existing block): A valid block is never changed or removed. An invalid
  block is reported problem by problem for a person to repair. Changing the
  home or kind is a human edit outside adoption.
- BR12 (kinds may differ): The configured kind is the default for new
  mockups. A manifest that declares the other kind is not a difference.
- BR13 (exit check): After the block is written, and on every run in an
  adopted repository, the opt-in check must report Opted in with the expected
  design root, home and kind, and the verify script's tree check must answer
  Conforms or No mockups found. The report shows both answers.
- BR14 (failed run): When a write fails, a check cannot run, the starter tree
  this run copied does not conform, the opt-in check does not report the
  expected values, or the person stops the run after approving, the run
  restores everything it wrote and the outcome is Not completed. Restoring
  returns each file to its earlier content and removes the files and folders
  the run created. When this run did not copy the starter tree and the tree
  check does not conform after it wrote the block, the block is taken back and
  the outcome is Pending differences. Anything that could not be restored is
  named.
- BR15 (nothing changed since approval): Immediately before writing, rows 1 to
  4 are evaluated again, and a match decides the outcome with nothing written.
  Otherwise the files to be written are compared with what the person approved.
  If a file to be written has uncommitted changes, or the configuration, the
  manifests or the viewer files changed since the summary, or the design root
  is no longer empty when the starter tree was approved, or a symbolic link, a
  Git submodule or a path of the wrong type now stands on the way to a file to
  be written, nothing is written and the outcome is Not completed.

### Viewer and starter tree

- BR16 (source): The viewer files and the starter tree come only from the
  template version recorded by the last template sync (D14), called the named
  template version here. The report names it, and the person sees it before
  approving. How the files of that version are obtained is decided in the plan.
  When no version is recorded, or the recorded version cannot be read, both are
  Not available and neither is offered. When only a file that one of them needs
  is missing, that one is Not available. Adoption continues without what is not
  available.
- BR17 (both files together): The two viewer files are installed or updated
  together, never one alone.
- BR18 (no harm to conforming mockups): When a manifest that conformed before
  the viewer change does not conform after it, the previous viewer state is
  restored, the report says so, and the manifests are judged without the
  change.
- BR19 (starter tree as in setup): The starter tree follows the project setup
  rules: one repository-type layout, Framework sections unchanged, Project
  sections filled in. It is offered whenever the design root is empty and the
  tree belongs in this repository, also when the repository is already adopted
  (D12). Adoption refers to those rules and does not restate them. It includes
  the viewer files.

### Corrections and stops

- BR20 (corrections): Until the summary is settled (approved, or shown with
  nothing to write), the person may correct any answer given in this run.
  Everything that depends on it is decided again and the summary is shown
  again. Only the last summary counts as approved.
  - Design root: the comparison is repeated, the viewer state is decided for
    the new root, and earlier answers about pages, the viewer change and the
    starter tree no longer count. The agent asks about the new root's pages
    and offers the change that applies to it.
  - Repository type or an answer about pages: the comparison is repeated.
  - Repository type, home or kind: an accepted starter tree follows the new
    answer, and a product or app name it now needs is asked for.
  - Home: when it stops being Knowledge repository, the repository type is
    confirmed again (BR4).
  - The place of the tree: when it becomes another repository, row 6 applies.

  In an adopted repository the design root, home and kind come from the block
  and are not corrected here (BR11).
- BR21 (stops): What a stop does depends on when it happens.
  - Before approval, with no block: the outcome is Declined and nothing is
    written.
  - Before approval, with a valid block: stopping only refuses the viewer
    change or the starter tree, also when it was not offered yet. The
    comparison and the exit check still run, and rows 7 to 9 decide. Open
    questions about pages count as unanswered. Without a repository type, the
    report says mockup placement was not compared, unless the home gives the
    type (BR4).
  - After approval, with or without a block: the agent stops writing, restores
    what the run wrote and the outcome is Not completed (BR14).
  - After a summary with nothing to write: there is nothing to refuse or
    restore, so the remaining checks finish and decide the outcome.
  - When the session is cut off and the agent cannot restore, the changes stay
    uncommitted in the working copy. The next run judges the repository as it
    finds it.

### Outcome resolution

Every run ends in exactly one outcome. Rows are evaluated in order and the
first match decides.

| # | Situation | Outcome | Next action for the person |
| --- | --- | --- | --- |
| 1 | The repository is the template itself, by the same test project setup uses | Not offered | None |
| 2 | The framework reference, the opt-in check or the verify script is missing from the repository | Not run (framework not available) | Run template sync first; a product repository driven by a workflow hub is not covered yet (D11) |
| 3 | The workflow configuration exists but cannot be read; or it has no `design` block and is in a form project setup cannot safely extend, or is a symbolic link (BR10) | Not run (configuration unreadable) | Resolve the problem the report names, then run again: repair the configuration, rewrite it in block style when project setup cannot safely extend it, replace a symbolic link with a file, or fix the environment when the check could not run |
| 4 | The `design` block exists and is invalid | Not run (design block invalid) | Repair each named problem, then run again |
| 5 | No block exists, and the person stops answering, stops the run or refuses the summary before the summary is settled (approved, or shown with nothing to write) | Declined | None; adoption can run again |
| 6 | No block exists, and the person answers that the tree does not live in this repository | Recorded for another repository | Run adoption or project setup there. If it is a product repository driven by a workflow hub, neither is available there yet (D11) |
| 7 | Something changed since approval (BR15), the person stopped the run after approving (BR21), a write failed, a check could not run, the copied starter tree does not conform, or the opt-in check does not report the expected values (BR14) | Not completed | Resolve the named cause, then run again |
| 8 | At least one pending difference (BR5) remains in the run's last comparison, or the tree check does not conform | Pending differences | Correct the listed differences in the team's own pull request, then run again; when this run changed the viewer files, open a pull request with them |
| 9 | The block existed before this run | Already adopted | Open a pull request when this run changed files; layout differences are optional work |
| 10 | None of rows 1 to 9 apply | Adopted | Open the pull request with the changes |

- **When the run starts**, only rows 1 to 4 are evaluated. A match ends the
  run before any question.
- **From then until the summary is settled** (approved, or shown with nothing
  to write), row 5 applies as soon as the person stops or refuses, row 6 as
  soon as the person gives that answer, and row 7 as soon as a check cannot
  run.
- **After approval**, rows 1 to 4 are evaluated again immediately before
  writing (BR15). From then on, or after a summary with nothing to write, row 7
  applies as soon as its situation occurs. Rows 8 to 10 are decided by the
  checks made after the last write, or by the run's last checks when nothing
  was written.
- In an adopted repository a person who stops the run before approval or
  refuses the summary only refuses the viewer change or the starter tree, so
  rows 7 to 9 decide, always after a comparison made in this run (BR21).
- In a repository with no block, when the summary has nothing to write, the
  comparison shown with it is the run's last comparison.
- Only checks made in the current run decide. An earlier run's report decides
  nothing.

### Viewer resolution

The viewer state is decided before the approval summary, when the design root
is not empty. In an adopted repository where the person stopped before it was
decided, it is decided before the exit check. When a correction changes the
design root, it is decided again for the new root, and only the last decision
counts (BR20). Rows are evaluated in order and the first match decides. Rows 2
to 4 match only when every existing part of the path to the viewer files inside
the repository is a real folder that can be read, and each viewer file that
exists is a regular file that can be read. Otherwise row 5 applies, so a change
never writes through a symbolic link, into a Git submodule or onto a path that
is blocked.

| # | Situation | Viewer state | Offered to the person |
| --- | --- | --- | --- |
| 1 | No template version is recorded by the last template sync, or the named template version or one of its viewer files cannot be read (BR16) | Not available | Nothing; the report says why |
| 2 | Neither viewer file exists | Missing | Install |
| 3 | Both files are identical to the named template version's | Current | Nothing |
| 4 | Both files are identical to those of one published template version earlier than the named one | Earlier version | Update |
| 5 | Anything else: an edited file, the project's own viewer, only one of the files, files from different versions, a template version that is unpublished or newer than the named one, a symbolic link, a path in a Git submodule, a file where a folder is expected or the reverse, a path that cannot be read, or a version that cannot be established | Project's own | Nothing; the report says what differs and that the team may migrate to the template's viewer |

---

## UX Rules

- The first message says that adoption is optional, that it starts by
  comparing without changing anything, and that it never edits the project's
  screens or manifests.
- Home, kind, repository types, outcomes and viewer states are shown by their
  display labels. Code values appear only in the written configuration.
- The approval summary lists the exact files to be written. When nothing would
  be written, it says so, asks for no approval and the run finishes its
  checks; correcting an answer then takes a new run.
- When a file to be written already has uncommitted changes, the summary says
  so, because the run would end as Not completed (BR15).
- When pending differences exist, the summary says the block will not be
  written unless the approved viewer change resolves them.
- The section's text is English, like the rest of the workflow documentation.

---

## Statuses / Enum Values

**Adoption outcomes** (shown in the final report and, when there is one, in
the pull request description; stored nowhere else):

| Code value | Display label | Description |
| --- | --- | --- |
| `not_offered` | Not offered | The repository is the template itself. |
| `framework_not_available` | Not run (framework not available) | The framework reference or its checks are missing. |
| `config_unreadable` | Not run (configuration unreadable) | The workflow configuration cannot be read or safely extended. |
| `block_invalid` | Not run (design block invalid) | The existing block is unusable; every problem is named. |
| `declined` | Declined | The person stopped or refused; nothing changed. |
| `recorded_elsewhere` | Recorded for another repository | The tree does not live here; nothing changed. |
| `not_completed` | Not completed | The run stopped safely and restored what it wrote. |
| `pending_differences` | Pending differences | At least one pending difference remains; this run leaves no new block. |
| `already_adopted` | Already adopted | The block existed and the exit check passes. |
| `adopted` | Adopted | This run wrote the block and the exit check passes. |

**Viewer results** (shown in the final report of every run that reaches the
approval summary or the exit check, except a run that ends as Recorded for
another repository, which shows none):

| Code value | Display label | Description |
| --- | --- | --- |
| `installed` | Installed | The viewer files were added, alone or with the starter tree. |
| `updated` | Updated | An earlier template version was replaced. |
| `unchanged_current` | Already current | The files are the named template version's. |
| `unchanged_own` | Project's own, not changed | The viewer is not an unmodified pair of files from the named template version or an earlier published one, or its path is linked, in a Git submodule or blocked. |
| `refused` | Not changed (refused) | The person refused the offered viewer change or starter tree, refused the summary that included it, or stopped before approving it, also when the stop came before the offer. It applies only when the viewer state is Missing or Earlier version, or the starter tree could be offered; otherwise the state's own result (Already current; Project's own, not changed; Not available) is shown. |
| `restored` | Not changed (restored) | The approved change was undone, or was not made because the run stopped first (BR14, BR15, BR18). |
| `not_available` | Not available | No template version is recorded by the last template sync, or the named template version or a needed file could not be read. |

Home, kind and repository type use the labels of the framework reference.

**Valid transitions**: none are stored; each run decides its outcome again
from its own checks, whatever an earlier run ended in. After Adopted, once the
block is in the repository, a later run no longer ends in Adopted, Declined or
Recorded for another repository while the block exists.

---

## Template-Fit Check and Consumer Sync Impact

**Template-Fit Check (Protocol 02 Step 0, pre-assessed here):** passes. The
section is stack-agnostic, optional and inert until a person asks for it. The
plan stage runs the check again.

| Surface | Effect on a consumer |
| --- | --- |
| The adoption section in the workflow documentation | Arrives with template sync in a single repository and in a workflow hub. Nothing runs by itself. |
| Project setup | Its pointers to adoption link to the section. Its steps do not change. |
| Template sync | Its instructions gain one static sentence pointing to the section. It runs no check, asks nothing and changes no file because of it (D1). |
| Framework reference and design-assets convention | Adoption is no longer listed as forthcoming. Text that defers citing another repository's tree to #2214 says it is not supported yet. |
| Design scaffold | Still never delivered by sync. Adoption copies from the template version of the last template sync, and offers nothing when none is recorded (D14). |
| `design` block, manifest contract, verify script, viewer | Unchanged (D7). |

---

## Dependencies and Related Items

- **Depends on**: #2211, #2206, #2207 and #2208, all merged.
- **Orthogonal** (spec-dispatch relationship check, 2026-12-17): #2215,
  #2216, #2330, #2331 and #2332. The pilot (#2215) may use this item or project
  setup to opt a repository in, as #1470 states.

### Proposed Follow-up Item

Proposed by this spec and not created by it (D2, D11). Luis decides whether to file
it.

- **Title**: Mockup framework: cite a design tree that lives in another
  repository
- **Problem**: A repository whose mockups live elsewhere, such as a workflow
  hub with a product repository or a product with a knowledge repository,
  cannot cite them from its specs and plans. A product repository driven by a
  hub does not receive the framework reference or the verify script.
- **Includes**: delivering the framework reference and the verify script to
  those product repositories, so that they can run adoption (D11).
- **To decide there**: how a repository names another repository's tree, which
  version of it a citation means, how the checks read it, and how that delivery
  works.
- **Deferred to it by**: the specs of #2208 (D3), #2209 (D10), #2210 (D9),
  #2211 and this item, and the plan of #2206 (P1).

---

## Acceptance Criteria

### The section

- [ ] AC1: The workflow documentation contains one adoption section that
  states when to use it, its steps, the Outcome resolution and Viewer
  resolution tables and the labels of this spec. No new command, and no check
  or prompt inside template sync, exists.
- [ ] AC2: The section links to the single copy of the home and kind questions
  and does not restate the questions, options or consequences.
- [ ] AC3: Project setup's pointers to adoption and template sync's static
  sentence link to the section, and the framework reference no longer lists
  adoption as forthcoming. The framework reference and the design-assets
  convention say that citing a design tree in another repository is not
  supported yet, and no longer defer it to #2214.

### Comparing

- [ ] AC4: In a disposable repository with a tree that follows the framework
  and no block, a run that is stopped after the comparison report leaves every
  file unchanged and ends as Declined.
- [ ] AC5: In a disposable repository with one manifest written as a
  JavaScript object literal, one wrapped in a function and one data manifest
  with two contract problems, the report names each file and every problem the
  verify script can read, with what was found, what was expected and how to
  correct it.
- [ ] AC6: With the default design root, and outside the shared viewer folder,
  each of these is reported as a pending difference: a manifest outside the
  mockups folder, an unreadable folder, a symbolic link to a folder or a Git
  submodule under the mockups folder, a Git submodule under the design root
  and outside the mockups folder, downloaded or not, a mockups folder that is
  itself a symbolic link or a Git submodule, and a manifest, or an HTML page
  beside it, that is a symbolic link. In a repository with a valid block, a
  design root that is a file, a path under a file, a broken symbolic link, a
  path under one, a link to a folder outside the repository, a link into a Git
  submodule, or a Git submodule, downloaded or not, is also reported as a
  pending difference, and the run ends as Pending differences. With the
  repository root as the design root, a Git submodule outside the mockups
  folder is not a pending difference and is not reported, and a Git submodule
  under the mockups folder still is a pending difference (D16).
- [ ] AC7: In the folders BR5 compares, a folder of HTML pages with no manifest
  is a pending difference when the person says they are mockups or leaves only
  that question unanswered, and is not one when the person says they are not
  mockups. With the default design root, the same holds for a symbolic link
  under the design root, outside the mockups folder, that leads to a folder
  inside or outside the repository: it is named in the report and its content
  is not read. With the repository root as the design root, a symbolic link to
  a folder outside the mockups folder is not asked about, is not a pending
  difference and is not reported (D16).
- [ ] AC8: With a readable template version, a missing mockups README and an
  edited Framework section are reported as layout differences, and the run can
  still end as Adopted.

### Recording

- [ ] AC9: In a repository with conforming manifests and no other pending
  difference, a run with home Product repository and kind Design intent writes
  a block with those values, keeps every other configuration value, changes no
  file under the design root when no viewer change was approved, and ends as
  Adopted. The opt-in check reports Opted in with those values and the tree
  check answers Conforms.
- [ ] AC10: The same run with a design root other than the default writes that
  design root, and the opt-in check reports it. In a repository with no
  configuration file, the run creates one holding the block. A named design
  root that has a file or a symbolic link above it, with nothing at the path,
  is asked again, and so is the default when it is not acceptable. A design
  root that is a Git submodule, is inside one, or is a symbolic link into one
  is asked again too, downloaded or not, and nothing is written in it.
- [ ] AC11: The repository of AC5 ends as Pending differences with no
  `design` block and every manifest byte-identical. After the manifests are
  corrected, a second run ends as Adopted.
- [ ] AC12: A manifest that declares the kind not chosen in the block does not
  prevent Adopted.
- [ ] AC13: In a repository with no block, a readable named template version
  and an empty design root (as defined in Terms: nothing there, or a real folder
  with no file, symbolic link or Git submodule at any depth),
  accepting the starter tree ends as Adopted with the tree check answering
  Conforms, and refusing it ends as Adopted with the tree check answering No
  mockups found.
- [ ] AC14: In a repository with a valid block, a run asks for no design root,
  home or kind, leaves the block unchanged, and ends as Already adopted, or as
  Pending differences when a manifest no longer conforms. When the design root
  is empty and the template version can be read, the run offers the starter
  tree: accepting it adds the tree, leaves the block unchanged and ends as
  Already adopted with the tree check answering Conforms; refusing it changes
  nothing and ends as Already adopted with the tree check answering No mockups
  found. A run stopped at the repository type question still compares the tree
  and ends by the same rows.
- [ ] AC15: When the tree belongs in another repository, the run changes
  nothing, asks no kind question and ends as Recorded for another repository.
  The next action says that a product repository driven by a workflow hub is
  not covered yet. When a tree exists here, the report says it is still here
  and that moving it is the team's decision.
- [ ] AC16: With home Knowledge repository and a confirmed repository type of
  Single app, the agent says the type is Knowledge repo, uses it and repeats
  the comparison before the summary. With home Product repository and a
  confirmed type of Knowledge repo, the type is asked again with Monorepo apps
  and Single app as the options. When a correction at the summary changes the
  home away from Knowledge repository, the type is confirmed again (BR4, BR20).

### Viewer

- [ ] AC17: With both viewer files missing and the change approved, in a
  completed run where no manifest stops conforming (AC21), both are added, no
  other file under the design root changes, and the viewer result is Installed.
  This also holds when the outcome is Pending differences.
- [ ] AC18: With an unmodified earlier template version and the change
  approved, in a run like that of AC17 (a disposable template source with two
  versions is enough), both files become the named template version's and the
  result is Updated.
- [ ] AC19: With a readable template version and an edited viewer file, or only
  one of the two files, no change is offered, the files are byte-identical
  afterwards and the result is Project's own, not changed. The same holds when
  the shared folder is a symbolic link or a Git submodule, and nothing is
  written through it, and when a file stands where the mockups folder or the
  shared folder is expected, or the shared folder cannot be read.
- [ ] AC20: With no template version recorded by the last template sync, and
  also with a recorded version that cannot be read, neither the viewer change
  nor the starter tree is offered, the viewer result is Not available, and a
  run in a repository with no block and no pending difference can still end as
  Adopted.
- [ ] AC21: When a manifest that conformed stops conforming because of the
  viewer change (a disposable template source can cause it), the previous
  viewer state is restored and the result is Not changed (restored).
- [ ] AC22: When the design root is corrected at the approval summary, the
  comparison, the viewer state and the offer are those of the new root, a
  viewer of the project's own there is byte-identical afterwards, and nothing
  is written under the first root.
- [ ] AC23: When the design root is empty and a file only the starter tree
  needs is missing from the template version, the starter tree is not offered,
  the viewer result is Not available and the run can still end as Adopted.

### Stops and safety

- [ ] AC24: Each of these ends before any question, changes nothing and shows
  its outcome and next action: the template repository (Not offered), a
  repository without the verify script (Not run (framework not available)), an
  unparseable configuration, and a readable one with no `design` block that is
  not in block style or is a symbolic link (all Not run (configuration
  unreadable), each with its own correction), and an invalid block (Not run
  (design block invalid), naming every problem).
- [ ] AC25: When a file to be written has uncommitted changes, or the
  configuration changes between the summary and the write, or a symbolic link
  appears on the way to a file to be written, nothing is written and the
  outcome is Not completed. When the change makes one of rows 1 to 4 match, for
  example an unreadable configuration or an invalid block, nothing is written
  and that row decides the outcome instead (BR15).
- [ ] AC26: When the configuration write fails after a viewer change, the
  configuration and the viewer files return to their earlier content, the
  outcome is Not completed, and anything that could not be restored is named.
  When the verify script cannot run during the comparison, nothing is written
  and the outcome is Not completed.
- [ ] AC27: A run stopped after the approval restores every file it wrote,
  removes what it created and ends as Not completed, with and without a block
  before the run.
- [ ] AC28: When the tree check does not conform after the block was written,
  in a run that did not copy the starter tree, the block is taken back, the
  configuration returns to its earlier content, or is removed when this run
  created it, and the outcome is Pending differences.
- [ ] AC29: The workflow test suites that passed before this change still
  pass, and no CI workflow, reviewer configuration, checkpoint policy or the
  template's own workflow configuration changes.

---

## Brief Coverage

### Brief Objective List

| # | Objective (from #2214) |
| --- | --- |
| O1 | A documented, repeatable path to adopt the framework in an existing repository |
| O2 | Detect an existing design tree and manifest, and compare them with the layout (#2211) and the manifest contract (#2206) |
| O3 | Report the differences instead of overwriting |
| O4 | Record the home and kind and write the `design` block |
| O5 | Optionally install or update the viewer without touching the project's own screens |
| O6 | Run the #2206 verify script as the exit check |
| O7 | Reuse the decision steps from #2208; no second copy of the home and kind questions |
| O8 | Decide whether this is a protocol section, a `/sync-template` hook or its own command |
| O9 | Never move an existing tree between repositories; a home change is a human decision |

### Coverage Matrix

| Objective | Covered by |
| --- | --- |
| O1 | AC1, AC3, AC11, AC14, Outcome resolution |
| O2 | AC5, AC6, AC7, AC8, BR5, BR6 |
| O3 | AC4, AC5, AC11, BR3, BR7, D3 |
| O4 | AC9, AC10, AC11, AC13, AC16, AC28, BR4, BR9, BR10, D4 |
| O5 | AC17, AC18, AC19, AC20, AC21, AC22, AC23, BR20, Viewer resolution, D8 |
| O6 | AC9, AC13, AC14, BR13 |
| O7 | AC2, D5 |
| O8 | AC1, D1 |
| O9 | AC15, BR3, BR11, D6 |

### Deferral Notes

- **Citing a design tree in another repository**: not an objective of the
  brief, but deferred to this item by earlier specs. Out of scope by human
  decision (LH, 2026-12-17, D2) and proposed as a separate item.
- **Migrating manifests that do not conform**: deferred to this item or the
  pilot by #2206 (D3). Adoption reports them and each team migrates its own, by
  human decision (LH, 2026-12-17, D3).
- **Adoption in product repositories driven by a workflow hub**: out of scope
  by human decision (LH, 2026-12-17, D11). Its delivery joins the proposed
  follow-up item.

---

## Out of Scope (MVP)

- Citing or reading a design tree held in another repository, a Git submodule
  included, and any new field in the `design` block (D2, D13).
- Delivering the framework reference or the verify script to product
  repositories driven by a workflow hub (D11).
- Editing or converting the project's manifests, screens, tokens or READMEs
  (D3).
- Migrating a project's own viewer to the template's (D8).
- Moving a design tree, or changing the home or kind of an adopted repository
  (D6).
- A command, a `/sync-template` hook or any automatic run (D1).
- Opting a repository out of the framework.
- Adopting any specific repository, such as RADAR, Leasity or Zeki, as part of
  this item.
- Reproduction tooling, and comparing the implementation with the mockup
  (#1470, #2216).
