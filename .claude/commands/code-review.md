---
allowed-tools: Bash(gh issue view:*), Bash(gh search:*), Bash(gh issue list:*), Bash(gh pr comment:*), Bash(gh pr diff:*), Bash(gh pr view:*), Bash(gh pr list:*)
description: Code review a pull request
disable-model-invocation: false
---

Provide a code review for the given pull request.

Resolve and report the implementation artifact owner before reviewing. In
`workflow_hub`, product implementation PRs are reviewed in the selected product
repository while hub-only workflow PRs remain hub-owned.

To do this, follow these steps precisely:

1. **Check eligibility.** Check if the pull request (a) is closed, (b) is a draft, (c) does not need a code review (eg. because it is an automated pull request, or is very simple and obviously ok), or (d) already has a code review from you from earlier. If any of these holds, stop without a comment.
2. **Find the review contract.** The contract is the root `REVIEW.md`, with the checklist for this kind of pull request, plus the relevant `CLAUDE.md` files: the root `CLAUDE.md` file (if one exists), as well as any `CLAUDE.md` files in the directories whose files the pull request modified. If there is no `REVIEW.md`, use the `CLAUDE.md` files and say so in the comment. Note that `CLAUDE.md` is guidance for Claude as it writes code, so not all instructions will be applicable during code review.
3. **Review the change.** Read the pull request, then look at it from these five angles. For each issue, note the reason it was flagged (eg. `REVIEW.md` or `CLAUDE.md` adherence, bug, historical git context, etc.):
   a. Compliance: check that the changes comply with the review contract from step 2.
   b. Bugs: scan the changes themselves for bugs. Focus on large bugs, and avoid small issues and nitpicks. Ignore likely false positives.
   c. History: read the git blame and history of the code modified, to identify any bugs in light of that historical context.
   d. Earlier pull requests: read previous pull requests that touched these files, and check for any comments on those pull requests that may also apply to the current pull request.
   e. Code comments: read code comments in the modified files, and make sure the changes in the pull request comply with any guidance in the comments.

   Whether to use helper agents, how many, and with which model is up to whoever runs this command. A small change can be reviewed with none.
4. **Verify each finding.** Check every finding against the code. Report a finding only if you confirmed it, and it either will be hit in practice or breaks an explicit requirement of `REVIEW.md` or a relevant `CLAUDE.md`. For the second case, check that the file really states that requirement. Never report unconfirmed findings, problems that were there before the change, or nitpicks.
5. **Check eligibility again.** Repeat the check from step 1, to make sure that the pull request is still eligible for code review.
6. **Comment.** Use the gh bash command to post one comment on the pull request with the result. If no finding was confirmed, post the "No issues found" comment. When writing your comment, keep in mind to:
   a. Keep your output brief
   b. Avoid emojis
   c. Link and cite relevant code, files, and URLs

Examples of false positives, for the review and verification steps (3 and 4):

- Pre-existing issues
- Something that looks like a bug but is not actually a bug
- Pedantic nitpicks that a senior engineer wouldn't call out
- Issues that a linter, typechecker, or compiler would catch (eg. missing or incorrect imports, type errors, broken tests, formatting issues, pedantic style issues like newlines). No need to run these build steps yourself -- it is safe to assume that they will be run separately as part of CI.
- General code quality issues (eg. lack of test coverage, general security issues, poor documentation), unless explicitly required in `REVIEW.md` or a relevant `CLAUDE.md`
- Issues that are called out in `REVIEW.md` or a relevant `CLAUDE.md`, but explicitly silenced in the code (eg. due to a lint ignore comment)
- Changes in functionality that are likely intentional or are directly related to the broader change
- Real issues, but on lines that the user did not modify in their pull request

Something that `REVIEW.md` or a relevant `CLAUDE.md` explicitly requires, such as tests, is not dismissed as a general quality issue or a nitpick. The other entries still apply: an issue explicitly silenced in the code, or on lines the pull request did not change, is not reported.

Notes:

- Do not check build signal or attempt to build or typecheck the app. These will run separately, and are not relevant to your code review.
- Use `gh` to interact with GitHub (eg. to fetch a pull request, or to create inline comments), rather than web fetch
- This command neither edits code nor pushes. It only reads the pull request and posts the comment
- Make a todo list first
- You must cite and link each bug (eg. if referring to `REVIEW.md` or a `CLAUDE.md`, you must link it)
- For your final comment, follow the following format precisely (assuming for this example that you found 3 issues):

---

### Code review

Found 3 issues:

1. <brief description of bug> (CLAUDE.md says "<...>")

<link to file and line with full sha1 + line range for context, note that you MUST provide the full sha and not use bash here, eg. https://github.com/anthropics/claude-code/blob/1d54823877c4de72b2316a64032a54afc404e619/README.md#L13-L17>

2. <brief description of bug> (REVIEW.md says "<...>")

<link to file and line with full sha1 + line range for context>

3. <brief description of bug> (bug due to <file and code snippet>)

<link to file and line with full sha1 + line range for context>

Generated with [Claude Code](https://claude.ai/code)

<sub>- If this code review was useful, please react with a thumbs up. Otherwise, react with a thumbs down.</sub>

---

- Or, if you found no issues:

---

### Code review

No issues found. Checked for bugs and compliance with REVIEW.md and the relevant CLAUDE.md files.

Generated with [Claude Code](https://claude.ai/code)

---

- If the repository has no `REVIEW.md`, add this sentence to either format: "This repository has no REVIEW.md; checked against the relevant CLAUDE.md files." In that case the message with no findings leaves `REVIEW.md` out: "No issues found. Checked for bugs and compliance with the relevant CLAUDE.md files."
- When linking to code, follow the following format precisely, otherwise the Markdown preview won't render correctly: https://github.com/anthropics/claude-cli-internal/blob/c21d3c10bc8e898b7ac1a2d745bdc9bc4e423afe/package.json#L10-L15
  - Requires full git sha
  - You must provide the full sha. Commands like `https://github.com/owner/repo/blob/$(git rev-parse HEAD)/foo/bar` will not work, since your comment will be directly rendered in Markdown.
  - Repo name must match the repo you're code reviewing
  - # sign after the file name
  - Line range format is L[start]-L[end]
  - Provide at least 1 line of context before and after, centered on the line you are commenting about (eg. if you are commenting about lines 5-6, you should link to `L4-7`)
