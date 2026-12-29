---
name: design-reviewer
model: opus
description: Design review stage. Use when an implementation PR includes frontend file changes. Launches a browser via the configured browser_automation.provider, renders affected pages or components, captures screenshots, checks for console errors, and runs an axe-core accessibility check. In a repository opted in to the HTML Mockup Framework, it reviews the item's declared screen states instead, opening each mockup state beside the implementation at the same size. Posts a structured PR comment with the verdict (Approved / Needs Revision / Skipped / Blocked).
tools: Read, Grep, Glob, Bash
---

# Design Review Protocol

This agent performs a Playwright-based design review for implementation PRs that include frontend file changes. It reads the repository's `browser_automation.provider` from `.ai-dev-workflow.yaml`, launches a browser, renders affected pages, captures screenshots, checks for console errors, and runs an axe-core accessibility check. It then posts a structured PR comment with its verdict.

In a repository opted in to the HTML Mockup Framework, the item's declared screen states decide what is opened (Steps 0, 0b and 4a), the [conformance check](../../docs/workflow/development-workflow/mockup-framework.md#implementation-conformance) runs on each one, and the verdict `Blocked` is added for every Stopped result: a declared design that cannot be read or opened, a route or runbook step that does not lead to the state, or a check that could not complete. A repository that is not opted in reviews exactly as described below without those steps.

---

## Invocation Context

The Work Item Runner invokes this agent during Step 7a of Protocol 91 when:

1. The PR branch is `feature/*`, `fix/*`, `refactor/*`, or `hotfix/*` (not `spec/*` or `implementation-plan/*`).
2. At least one frontend file is detected in the PR's changed files, or the repository is opted in or has an invalid design block (Protocol 91, `Declared states (opted-in repositories)`, routing rows G3 and G6). Under G6 the runner invokes the agent for an item with a spec or a plan even when no frontend file changed.

The runner passes:

- `PR_NUMBER`: the pull request number
- `BRANCH_NAME`: the item's branch, `<branch_name>` in the commands below. Never derive it from the PR number: the checks that use it would then compare the PR with itself. When it is missing, stop and ask the runner for it.
- `FRONTEND_FILES`: the list of changed frontend files (newline-separated; may be empty under G6)
- `PREVIEW_URL` (optional): a base URL for the running development server or preview environment
- `ARTIFACT_REPO_ROOT`: the item's artifact repository root, the one that owns its spec and plan
- `ITEM_SPEC` and `ITEM_PLAN`: the item's spec and plan paths, or `none` for each
- `ITEM_RUNBOOK`: the smoke runbook the plan links, or `none`; when it names several applications, the runner also states the preview of each one by name, when it has it

**Keep sign-in variables away from PR code.** Before Step 0, and before running or sourcing any script from the checkout, run Step 3a item 1 to read the optional sign-in file; it uses only `git` and `gh`. If that item fails, the names are unknown: run no checkout script, stop, and report the failed call to the runner. A missing file is not a failure. When it names variables, only the sign-in command of Step 3a may see them. Run every other command in this procedure that loads code or packages from the checkout (scripts, `npx`, the development server, the page check) without them, for example `env -u <NAME> npm run dev`. Never `source` a checkout script in a shell that has them: use `env -u <NAME> bash -c '...'`. This stops inheritance; it does not isolate hostile code running as the same user, so use only low-value test accounts.

---

## Step 0: Read the Design Opt-In

Before Step 1, read the opt-in of the artifact repository with `workflow_design_opt_in` (in a separate shell without the sign-in variables, source `scripts/development-workflow/workflow-lib.sh`, then run `workflow_design_opt_in "$ARTIFACT_REPO_ROOT"`):

- **Not opted in** (`DESIGN_OPT_IN=not_opted_in`): skip Steps 0b and 4a. Steps 1 to 8 run exactly as today.
- **Invalid configuration** (`DESIGN_OPT_IN=invalid`): post Blocked (Step 7) naming every `DESIGN_PROBLEM` line, without checking the provider or opening any page (Protocol 91 decision table row 2). Then run Step 8.
- **Any non-zero exit, or no `DESIGN_OPT_IN` line**: stop and report the failed call to the runner; never read it as Not opted in.
- **Opted in** (`DESIGN_OPT_IN=opted_in`): go to Step 0b. The design root is `DESIGN_ROOT`.

---

## Step 0b: Read the Declared Set

Follow "Reading the declared set" in Protocol 91's `Declared states (opted-in repositories)` subsection: read at the implementation PR's head (or the artifact base branch head when the artifact repository does not hold the PR), run `design-reference-check.sh spec <ITEM_SPEC>` and `design-reference-check.sh plan <ITEM_PLAN>` for the documents that exist, and accept a result only when its `CHECKED_HEAD` is that commit and `CHECKED_CLEAN=true`. The declared set is the `DECLARATION_<n>` lines (`<mockup> <screen_id> <state_id or whole screen>`); read each mockup's `viewports` and `frame` from `<DESIGN_ROOT><mockup>/mockup-manifest.js`.

- **Neither a spec nor a plan** (both `none`, a Fast Track item), **or a check answers No screens affected**: today's Steps 1 to 8 (decision table row 4). With an empty `FRONTEND_FILES`, post nothing and return `No review` to the runner.
- **The declarations cannot be read** (section missing or contradictory, any broken declaration, any result other than No screens affected or All references resolve, an exit 2, or no current clean result): post Blocked (Step 7), one line per problem from the check's `ACTION` lines with the action needed, without checking the provider (decision table row 3). Then run Step 8.
- **One or more declarations resolve**: continue to Step 1. Step 4a replaces Step 4's page inference: pages are never picked from changed file names.

---

## Step 1: Read Browser Automation Provider

Read `browser_automation.provider` from `.ai-dev-workflow.yaml`. Use a `sed` range to
extract the entire `browser_automation:` block and then grep for `provider:` within it,
so that comments or blank lines before `provider:` are tolerated:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -eu
CONFIG="$(git rev-parse --show-toplevel)/.ai-dev-workflow.yaml"
CONFIG_TEXT=""
# A file that exists but cannot be read stops the block.
if [ -e "$CONFIG" ]; then CONFIG_TEXT="$(cat "$CONFIG")"; fi
PROVIDER=$(printf '%s\n' "$CONFIG_TEXT" | sed -n '/^browser_automation:/,/^[a-z]/p' \
  | grep '^ *provider:' | head -1 | sed 's/.*provider: *//')
echo "Provider: $PROVIDER"
```

If the block fails, stop and report the failed call to the runner. If `PROVIDER` is empty, `none`, or missing:

- Open no page. Read the changed frontend source for blocking findings (Step 5.4), then go to Step 6.
- With no blocking finding the verdict is `Skipped`: post a skip notice (see "Skip Notice Format" below) with reason: provider not configured.

With declarations (Step 0b), still run `prepare` and `report` (Step 4a items 1 and 5), in the private directory of Step 2: they need no browser. The skip notice carries the result of each declaration (decision table row 6).

---

## Step 2: Check Provider Availability

For every configured provider, create the private directory `DESIGN_REVIEW_SCRATCH` as Step 7 describes, unless it already exists. Note its path, and set the variable to that path in every later shell call, because shell calls do not keep variables. Then install the browser packages there, so that the PR checkout's own copies never decide whether a browser is available or produce the check results:

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
npm install --prefix "${DESIGN_REVIEW_SCRATCH:?}" --ignore-scripts playwright axe-core
node "$DESIGN_REVIEW_SCRATCH/node_modules/playwright/cli.js" install chromium
```

If the install fails, there is no browser provider:

- Open no page. Read the changed frontend source for blocking findings (Step 5.4), then go to Step 6.
- With no blocking finding the verdict is `Skipped`: post a skip notice with the failed install as the reason.

For provider values other than `playwright_cli`: also attempt reachability using the equivalent CLI check for that provider, capturing the exit code explicitly (not via a pipeline). If the check fails, do the same with that provider's reason.

With declarations (Step 0b), do the same as in Step 1 with `provider_available` false: a failed install or check is decision table row 6, not an unreachable design.

---

## Step 3: Resolve Preview URL

Resolve the preview base URL in this order:

1. **`PREVIEW_URL` environment variable** — if set and non-empty, verify it is reachable (e.g., `curl -sf --max-time 5 "$PREVIEW_URL" > /dev/null`). If reachable, use it as the base URL. If set but unreachable, log a warning and fall through to step 2.
2. **Start a local development server** — if `PREVIEW_URL` is not set or was unreachable, attempt to start a dev server using any `package.json` `dev`, `start`, or `serve` script found in the repository root. Record the local address (e.g., `http://localhost:3000`) as the base URL.
3. **No preview available** — if neither (1) nor (2) yields a reachable base URL, skip preview navigation and note in the PR comment that no live preview was accessible. Still read the changed source (Step 5.4). Reading source never counts as reviewing a page.

Log each resolution attempt step.

The preview must serve the PR head, and that must be confirmed: a local server started from a checkout of the PR head commit, or a `PREVIEW_URL` tied to the head SHA (a deployment for that commit, a version the site reports, or the runner says so). When the commit behind `PREVIEW_URL` cannot be confirmed, use a local server instead. With no confirmed preview, its pages are not reviewed; give "preview commit not confirmed" as the reason.

With declarations (Step 0b), when `ITEM_RUNBOOK` names several applications, resolve one base address for each: the preview the runner states for it by name, else a local server started from that application's folder at the PR head, confirmed the same way. An application with no confirmed address has a `null` address and its reason in the request, and its mockups are still opened (Step 4a).

---

## Step 3a: Get a Signed-In Session

This step is optional. A project may say how to sign in, in the optional file `docs/testing/design-review-sign-in.md`. It names the test account's environment variables (names only, never values), the sign-in address or script, and how to tell that the sign-in worked.

1. **Read it from the PR's base branch, never from the PR head**, so a PR cannot change the sign-in instructions. Run this in a checkout of the repository that holds the PR, which in `workflow_hub` mode may not be `ARTIFACT_REPO_ROOT`:

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail
   # The same number may name another PR in another repository: check the branch.
   HEAD_BRANCH="$(gh pr view <PR_NUMBER> --json headRefName --jq '.headRefName')"
   [ "$HEAD_BRANCH" = "<branch_name>" ] || { echo "PR <PR_NUMBER> here is for branch ${HEAD_BRANCH}." >&2; exit 1; }
   BASE_BRANCH="$(gh pr view <PR_NUMBER> --json baseRefName --jq '.baseRefName')"
   # No hooks: a tracked hooks folder would run PR code here.
   git -c core.hooksPath=/dev/null fetch origin "+refs/heads/${BASE_BRANCH}:refs/remotes/origin/${BASE_BRANCH}"
   # Empty output means the file does not exist. A git error stops the block.
   SIGN_IN_ENTRY="$(git ls-tree --full-tree "origin/${BASE_BRANCH}" -- docs/testing/design-review-sign-in.md)"
   if [ -n "$SIGN_IN_ENTRY" ]; then
     git show "origin/${BASE_BRANCH}:docs/testing/design-review-sign-in.md"
   else
     echo "No sign-in file on ${BASE_BRANCH}: continue without a session."
   fi
   ```

   A script the file names is also run from its base branch copy, saved in the private directory.

2. **No file, an unset variable, or a failed sign-in**: continue without a session. Pages behind a login are then not reviewed; report which of these it was. With declarations (Step 0b), the conformance result decides instead: Stopped when the runbook step names no user, Skipped when it names one.
3. **Otherwise** run the sign-in from the private directory, with only its packages. Sign in once, only at the preview's own address or a sign-in address the file names, and save the browser session (Playwright `storageState`) to `$DESIGN_REVIEW_SCRATCH/session.json`.

Use test accounts only: signing in gives the account's password to the application the PR changed. Read credentials only from the named variables already set in the environment: never open an environment file to find them. Never print a value, or put one in a command line, a screenshot or the PR comment. When the file itself holds a secret value, do not use or repeat it, and report that a human must move it.

---

## Step 4: Detect Frontend Pages to Review

Derive the list of pages or components to navigate from `FRONTEND_FILES`. For each file:

- If the file path suggests a page route (e.g., `pages/index.tsx`, `app/dashboard/page.tsx`), construct the corresponding URL path from the base URL.
- If the file path is a component (e.g., `components/Button.tsx`), note it in the PR comment as a component change that cannot be directly navigated; include it in the review scope summary but skip browser navigation for it.
- If no navigable pages can be derived, skip browser navigation entirely and note this in the PR comment.

With declarations (Step 0b), skip this step: Step 4a decides the pages.

---

## Step 4a: Declared States (Opted-In Repositories)

Run this step only when Step 0b found one or more declarations. Write its scripts in the private directory and load `playwright` and `axe-core` only from there (Step 2). It follows Protocol 91's `Declared states (opted-in repositories)` subsection, and opens each declared state by the rules of [Protocol 04 §3b](../../docs/workflow/development-workflow/protocols/04-smoke-test-protocol.md#3b-declared-state-steps-opted-in-repositories).

1. **Prepare the conformance check.** Export the whole `scripts/development-workflow/` folder of the base branch to the private directory (Protocol 91, "Which copy of the check runs"):

   <!-- workflow-shell-contract: bash-zsh -->
   ```bash
   set -euo pipefail
   # Run in the repository that holds the workflow scripts, after fetching <base>.
   mkdir "${DESIGN_REVIEW_SCRATCH:?}/tools"
   git archive -o "$DESIGN_REVIEW_SCRATCH/tools.tar" "origin/<base>" scripts/development-workflow
   tar -xf "$DESIGN_REVIEW_SCRATCH/tools.tar" -C "$DESIGN_REVIEW_SCRATCH/tools"
   ```

   Write the request from the declared set, `ITEM_RUNBOOK` and Steps 1 to 3, and run `mockup-conformance.sh prepare` from that copy, with a clean checkout of the commit Step 0b read as `--repo-root`. A declaration with no runbook step carries empty lines. The request, the outcomes and the result table are in [Implementation conformance](../../docs/workflow/development-workflow/mockup-framework.md#implementation-conformance). An exit 2, or a base branch with no helper yet, is result row 11 (Blocked) unless an earlier result row applies; still do items 2 to 4 by eye.
2. **Mockup side first, for every declaration at every declared viewport.** Open the mockup folder's `index.html` under the design root with `#screen=<screen_id>&state=<state_id>&viewport=<viewport_id>&chrome=off`, leaving out `state` for a whole screen and `viewport` when the mockup declares none (one opening at full window). Wait at most 15 seconds, then read the host page's `<body>` attributes. The state is reached only when `data-mockup-ready="1"`, there is no `data-mockup-error`, and `data-mockup-screen`, `data-mockup-state`, `data-mockup-viewport` and `data-mockup-chrome` equal the requested screen, state (for a whole screen, its initial state), viewport (empty when none is declared) and `off`. A page that is ready but shows another target is not reached. Keep that page open: the reader captures it (item 4); never use the Step 5.1 command, which opens a fresh page at the default size. An unreachable design is Blocked, never Approved: record the declaration, the address tried and what was wrong, and continue with the others. Any unreachable declaration makes the verdict Blocked (decision table row 5), whatever the implementation side shows.
3. **Implementation side at the same size.** When Step 3 resolved an address, open the implementation at the route the case gives (with the saved session when Step 3a made one, and with the console listeners of Step 5.1 attached before navigating) at the viewport's width and height (with no declared viewport, at the size of the mockup's product window), and bring it to the declared state by following the runbook step and nothing else: the Design Mapping's implementation paths are not another way to reach it. In a case the check does not cover (Not applicable), the size with no declared viewport is the full window, or for a `phone` frame the device frame's size; the case gives no route: use the runbook step's or the manifest's route, and the Design Mapping's implementation paths also help to reach the state. Confirm the step's visible sign. With no address the mockup is still opened and read.
4. **Run the check on both open pages.** Call `readCase` from the exported copy with a `newCDPSession` of each page (`null` for an implementation that was not opened); it takes both captures. Then write the case's outcome file: what the implementation showed.
5. **Report.** Run `mockup-conformance.sh report`. For a Not applicable case capture both pages with `await page.screenshot({ path })` from the open pages and compare them as before. No pixel threshold or image difference is used, and the conformance check never decides how the screen looks.
6. **Compare by eye.** On the paired captures, record per declaration and viewport Matches, Differs (what differs from the declaration's "What changes" note), Blocked (why) or, when the state was not reached in the implementation, `Not compared: <cause>`, with the cause the conformance result gives. In a covered case a state not reached is Differs only under result row 10; in a case the check does not cover, an implementation that cannot be brought to the declared state is Differs. Small differences that do not contradict the declaration are observations, not findings, except what the check reports as a Finding: a value outside the tokens and the mockup, or a missing marked text or control.
7. **Undeclared changes.** A changed frontend file that no declaration covers is listed as an observation. It is never opened against a guessed screen and never a verdict input.

## Step 5: Browser Review Loop

For each navigable page URL. With declarations (Step 4a), the console and accessibility checks (Steps 5.2 and 5.3) run on every implementation page opened, in the page Step 4a already opened, after the reader ran, and Step 4a captures each side (Step 5.1's command is not used for declared states).

**What counts as a reviewed page.** The real application rendered that page at the PR head. These are **not** reviewed pages:

- A redirect to a login page, or a sign-in form shown in place of the page. A changed login page opened on purpose does count.
- An error page, such as an HTTP 4xx or 5xx response, shown in place of the page.
- A page still loading when the checks ran (`settled: false`), unless the screenshot shows its final content. Pages that poll never settle, so look before deciding. Its messages and violations still count as findings.
- A mockup on its own.
- Reading the source.

List every changed page that was not reviewed, with what stopped it.

With declarations (Step 4a), this list only decides whether the console and accessibility checks count; what a login or error page means for the declared state is its conformance result.

### 5.1 Navigate, Screenshot, and Run Both Checks

One script opens the page once, takes the screenshot, collects console messages and runs axe-core. It uses only the `playwright` and `axe-core` packages installed in the private directory (Step 2), never the checkout's.

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
# DESIGN_REVIEW_SCRATCH is this review's private directory (Step 7).
cat > "$DESIGN_REVIEW_SCRATCH/design-review-page.mjs" << 'EOF'
import { createRequire } from 'node:module';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
const [url, shot, session] = process.argv.slice(2);
const root = process.env.DESIGN_REVIEW_SCRATCH;
const find = (name) => {
  try { return createRequire(join(root, 'x.js')).resolve(name, { paths: [root] }); } catch { return null; }
};
// Drop query strings and tokens; keep a hash route such as #/login.
const clean = (value) => {
  const u = new URL(value);
  return u.origin + u.pathname + (u.hash.startsWith('#/') ? u.hash.split('?')[0] : '');
};
// The same for addresses inside messages, word by word so long messages stay fast.
// Also drop named secrets, bearer values and long random-looking words.
const redact = (text) => text.slice(0, 2000)
  .replace(/\b(bearer\s+|[\w-]*(?:token|secret|password|api[_-]?key)["']?\s*[=:]\s*["']?)[^\s"'`,;&]+/gi, '$1[removed]')
  .replace(/[\w.+=-]{32,}/g, (word) => (/\d/.test(word) && /[a-z]/i.test(word) ? '[removed]' : word))
  .replace(/[^\s"'`]+/g, (word) => {
  const w = word.replace(/\/\/[^/@]+@/g, '//').replace(/\?.+$/, '');
  const hash = w.indexOf('#');
  return hash >= 0 && (w.slice(0, hash).includes('/') || /^#[\w.-]+=/.test(w.slice(hash))) ? w.slice(0, hash) : w;
});
const reason = (e) => redact(e.message.split('\n')[0]);
const signedIn = Boolean(session) && existsSync(session);
const out = { requested: clean(url), session: signedIn, finalUrl: null, status: null, settled: null, screenshot: null, console: null, axe: null, notRun: {} };
const messages = [];
let browser;
try {
  const playwright = find('playwright');
  if (!playwright) throw new Error('Playwright Node API not found');
  browser = await createRequire(playwright)(playwright).chromium.launch();
  const context = await browser.newContext(signedIn ? { storageState: session } : {});
  const page = await context.newPage();
  page.on('console', (m) => { if (['error', 'warning'].includes(m.type())) messages.push({ type: m.type(), text: redact(m.text()), url: clean(page.url()) }); });
  page.on('pageerror', (e) => messages.push({ type: 'pageerror', text: redact(e.message), url: clean(page.url()) }));
  const response = await page.goto(url, { waitUntil: 'load', timeout: 30000 });
  out.settled = await page.waitForLoadState('networkidle', { timeout: 10000 }).then(() => true, () => false);
  out.status = response ? response.status() : null;
  out.finalUrl = clean(page.url());
  await page.screenshot({ path: shot });
  out.screenshot = shot;
  try {
    const axe = find('axe-core');
    if (!axe) throw new Error('axe-core not found');
    await page.evaluate(readFileSync(axe, 'utf8'));
    const { violations } = await page.evaluate(() => window.axe.run());
    out.axe = violations.map((v) => ({ id: v.id, impact: v.impact, help: v.help, targets: v.nodes.map((n) => redact(n.target.join(' '))) }));
  } catch (e) { out.notRun.axe = reason(e); }
  out.console = messages;
} catch (e) { out.notRun.page = reason(e); if (messages.length) out.partialConsole = messages; } finally { if (browser) await browser.close(); }
console.log(JSON.stringify(out, null, 2));
EOF
# Run from the repository root, without the sign-in variables (env -u <NAME>). A session file that does not exist is ignored (`session` is false).
DESIGN_REVIEW_SCRATCH="$DESIGN_REVIEW_SCRATCH" node "$DESIGN_REVIEW_SCRATCH/design-review-page.mjs" \
  "<PAGE_URL>" "$DESIGN_REVIEW_SCRATCH/<slug>.png" "$DESIGN_REVIEW_SCRATCH/session.json"
```

The script's redaction is best effort: read every message before it goes in the PR comment, and remove anything that could be a credential.

Compare `finalUrl` and `status` with the page requested, read `settled`, and look at the screenshot, before counting the page as reviewed.

If navigation fails (`notRun.page`):

- Log the failure.
- Note the page as not reviewed in the PR comment, with the reason.
- Continue to the next page rather than aborting.

### 5.2 Console Errors

The check ran only when `console` is a list; an empty list means no messages. `null` means it did not run: record the reason. When the page failed after it began loading, `partialConsole` holds the messages seen until then: they count as findings, so a `pageerror` or `error` there can be a blocking finding (Step 6, rule 1) even though the page was not reviewed, but the check did not run.

### 5.3 Accessibility Check

The check ran only when `axe` is a list; an empty list means no violations. `null` means it did not run: record `notRun.axe`. Never report a check that did not run as zero findings.

Group violations by severity:

- **Critical**: `impact: "critical"` — blocking (BR-6)
- **Serious**: `impact: "serious"` — blocking (BR-6)
- **Moderate**: `impact: "moderate"` — reported, non-blocking
- **Minor**: `impact: "minor"` — reported, non-blocking

### 5.4 Read the Changed Source

Read the changed frontend files, whether or not a page rendered. A defect the source itself proves, of a kind that blocks when seen in the browser (an uncaught error, or a Critical or Serious accessibility violation), is a blocking finding: name the file and line. A suspicion is an observation, not a finding.

### 5.5 Keep Only What the PR Introduces

A console error or a Critical or Serious violation blocks only when the PR introduces it. It is **pre-existing** when the same finding appears on the same page at the PR's base commit, or when the code that causes it is outside the PR's diff and the diff does not trigger it. Report pre-existing findings in the comment, marked `pre-existing`, without blocking. When the evidence does not settle it, treat the finding as introduced and say so.

With declarations (Step 4a), this limit is for console and accessibility findings only: a conformance Finding counts whoever introduced it.

---

## Step 6: Determine Verdict

After reviewing all pages, apply these in order; the first match decides. A **blocking finding** is one the PR introduces (Step 5.5), seen in the browser or proved by the source (Step 5.4): a console error (type `error` or `pageerror`), or a Critical or Serious accessibility violation.

1. **Needs Revision**: there is any blocking finding, even when no page was reviewed.
2. **Skipped**: no page was reviewed (Step 5), or the console check or the accessibility check did not run on any one of the reviewed pages. Name each such page and state what stopped it: no provider, no preview, a login, or the check that did not run and why.
3. **Approved**: at least one changed page was reviewed, both checks ran on every reviewed page, and nothing above applies. List the changed pages that were not reviewed.

A run in which no page rendered is never Approved. `Skipped` does not block the PR.

With declarations (Step 4a), apply Protocol 91's design review decision table rows 5 to 8, in order; the first match decides:

- **Blocked** (row 5): any declaration is unreachable at any viewport, or any conformance result is Stopped. Blocked is never folded into Approved or Skipped.
- **Skipped** (row 6): nothing in row 7 applies, and any conformance result is Skipped (no browser provider, no preview confirmed to serve the PR head, or a session or test data the step names is missing), or in a case the check does not cover a page could not be opened or asks for a login without a session, or either check did not run on any one of the implementation pages opened; the comment names every declaration not compared and what stopped it.
- **Needs Revision** (row 7): any conformance result is a Finding, any declaration Differs, or there is any blocking finding as defined above.
- **Approved** (row 8): every conformance result is Conforms or Not applicable, every declaration Matches at every declared viewport, both checks ran on every implementation page opened, and there is no blocking finding.

Without declarations, the three ordered rules above apply. Steps 0 and 0b post Blocked for an invalid design block (row 2) or declarations that cannot be read (row 3).

---

## Step 7: Post PR Comment

Post the design review comment to the PR via `gh`. Write the comment body to
`"$DESIGN_REVIEW_SCRATCH/design-review-comment-<PR_NUMBER>.md"`, where
`DESIGN_REVIEW_SCRATCH` is a private directory created once for this review
with `export DESIGN_REVIEW_SCRATCH="$(mktemp -d)"` — never a shared `/tmp` name
a parallel agent could overwrite — and verify PR ownership first (issue #1444):

<!-- workflow-shell-contract: bash-zsh -->
```bash
set -euo pipefail
./scripts/development-workflow/pr-ownership-guard.sh --pr <PR_NUMBER> --expected-branch <branch_name> || exit $?
gh pr comment <PR_NUMBER> \
  --body-file "${DESIGN_REVIEW_SCRATCH:?create it with mktemp -d and write the comment there first}/design-review-comment-<PR_NUMBER>.md"
```

### PR Comment Format

The comment **must** begin with this exact header and verdict line so the Work Item Runner can parse it:

```markdown
## Design Review Summary

**Verdict**: <Approved|Needs Revision|Skipped|Blocked>
```

`Blocked` is used only in a repository opted in to the HTML Mockup Framework or with an invalid design block.

Full comment structure:

```markdown
## Design Review Summary

**Verdict**: <Approved|Needs Revision|Skipped|Blocked>
**Provider**: <provider-value from .ai-dev-workflow.yaml>
**Pages reviewed**: N
**Changed pages not reviewed**: <none, or each page and what stopped it>
**Checks run**: console on N pages, accessibility on N pages
**Component-only changes (not navigated)**: M files

---

### Pages Reviewed

#### `<page-url>`

**Screenshot**: ![screenshot](screenshot-link-or-note)

**Console errors**: N errors found
| Type | Message | URL | Introduced by this PR |
|------|---------|-----|-----------------------|
| error | ... | ... | yes / pre-existing |

**Accessibility findings**:

| Severity | Count | Violation      | Introduced by this PR |
| -------- | ----- | -------------- | --------------------- |
| Critical | N     | Description... | yes / pre-existing    |
| Serious  | N     | Description... | yes / pre-existing    |
| Moderate | N     | Description... | yes / pre-existing    |
| Minor    | N     | Description... | yes / pre-existing    |

Write `not run: <reason>` in place of a count or table for a check that did not run.

---

### Source Findings

<!-- Step 5.4. Write "None" when there are none. -->

| File and line | Finding | Severity |
| ------------- | ------- | -------- |
| `<path>:<line>` | ... | blocking / observation |

---

### Summary

| Category             | Result      |
| -------------------- | ----------- |
| Screenshots captured | N / N pages |
| Console errors       | N           |
| Critical violations  | N           |
| Serious violations   | N           |
| Moderate violations  | N           |
| Minor violations     | N           |

**Verdict rationale**: <brief explanation>
```

### Declared States Section (Opted-In Repositories)

With declarations (Step 4a), the header block ends with the report's `**Conformance**` line, which names the implementation commit, the design tree commit and every application's address. A `### Declared states` table comes right after the header block and before today's sections, one row per declaration and viewport:

```markdown
### Declared states

| Mockup | Screen id | State id | Viewport | Mockup address | Implementation address | Mockup screenshot | Implementation screenshot | Result | Conformance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| mockups/<app> | <screen_id> | <state_id or whole screen> | <viewport_id or full window> | `<mockup address>` | `<implementation URL>` | ![mockup](link) | ![implementation](link) | Matches / Differs: <what differs> / Not compared: <cause> / Blocked: <why> | <Conforms / Finding / Skipped / Stopped / Not applicable> |
```

The report's findings, observations and parts left out, between `REPORT_BEGIN` and `REPORT_END`, follow the table. Read them before posting: they quote interface text.

Every row whose declaration was reached on both sides carries both screenshots side by side, mockup and implementation (a link to each capture satisfies this). A note replaces a screenshot only on a side that could not be opened: a mockup side not reached, where the row is Blocked with the reason, or an implementation that could not be opened, where the row is `Not compared`. An implementation page that opens but does not reach the declared state still gets its screenshot; the row is `Not compared: <cause>`, or Differs under result row 10 or in a case the check does not cover, and the `Conformance` cell gives the result. Outside this table, screenshots keep the "screenshot link or note" convention. Changed frontend files no declaration covers follow the table as observations.

A Blocked comment adds one line per problem, after the header block:

```markdown
### Blocked

- `<mockup> <screen_id> <state_id or whole screen>` at `<address tried>`: <what was wrong>; <action needed: the one the conformance result table gives>
```

### Skip Notice Format

When the verdict is `Skipped` and no page was opened (provider unavailable, preview unreachable, or no navigable pages). When pages were opened but none was reviewed, or the checks did not run, use the full comment structure with the `Skipped` verdict. With declarations (Step 0b), use this notice only when there is no browser provider, and add the report's `**Conformance**` line and the Skipped result of each declaration; any other Skipped review opened the mockup and uses the full comment:

```markdown
## Design Review Summary

**Verdict**: Skipped
**Reason**: <provider not configured | browser package install failed | preview URL unreachable | preview commit not confirmed | no navigable pages | login required and no session>
**Provider configured**: <value from .ai-dev-workflow.yaml or "none">

Design review was skipped. The PR is not blocked by this skip.
To enable design review: <guidance specific to the skip reason>.
```

---

## Step 8: Clean Up Temp Files

<!-- workflow-shell-contract: bash-zsh -->
```bash
# Set DESIGN_REVIEW_SCRATCH to the path noted when it was created.
if [ -n "${DESIGN_REVIEW_SCRATCH:-}" ]; then
  rm -rf "${DESIGN_REVIEW_SCRATCH:?}"
else
  echo "DESIGN_REVIEW_SCRATCH is not set. If this review created the directory, set it to that path and run this block again: it may hold a signed-in session."
fi
```

---

## Frontend File Detection Reference

For reference, the following file types are treated as frontend (same list as Protocol 91 Step 7a):

**Always frontend** (by extension):
`.html`, `.css`, `.scss`, `.sass`, `.less`, `.jsx`, `.tsx`, `.vue`, `.svelte`

**Frontend when under a frontend directory prefix**:
`.js`, `.ts` files under `src/`, `app/`, `pages/`, `components/`, `public/`, `static/`, or `assets/`

`.js`/`.ts` files at the repo root or under `scripts/` are **not** treated as frontend.

This list is extensible — downstream teams that need additional extensions or paths must update the list in Protocol 91 Step 7a (the canonical location) and keep this agent, its Cursor mirror and the `workflow-design-reviewer` Codex skill in sync.
