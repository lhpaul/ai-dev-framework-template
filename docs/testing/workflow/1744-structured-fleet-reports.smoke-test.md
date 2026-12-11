# Smoke Test Runbook: Structured Fleet reports from /run-item and /run-items

**Feature**: One Fleet report per `/run-item` or `/run-items` run under Fleet (#1744)
**Spec**: [1_1744-structured-fleet-reports_specs.md](../../specs/developments/20261211094045_1744-structured-fleet-reports/1_1744-structured-fleet-reports_specs.md)
**Plan**: [2_1744-structured-fleet-reports_implementation-plan.md](../../specs/developments/20261211094045_1744-structured-fleet-reports/2_1744-structured-fleet-reports_implementation-plan.md)
**Created in**: Plan Ready stage
**Updated in**: In Development stage

---

## Prerequisites

- [ ] A checkout of this repository on the implementation branch (or on
      `develop` after merge), with `python3` and `git` on `PATH`. Run every
      step from the repository root (Step 0 builds `$H` from `$PWD`).
- [ ] Steps 0 to 12 never run the real `fleet` command: they put a stub
      `fleet` first on `PATH` and check it before any send. A real
      `fleet notify` messages the operator's phone.
- [ ] Step 13 is optional and runs under a real Fleet session the operator
      started on purpose.

---

## Test Data

| Item | Value |
| --- | --- |
| Helper | `./scripts/development-workflow/fleet-report.sh` |
| Scratch folder | `$S`, created in Step 0 with `mktemp -d` |
| Disposable repository | `$S/repo` (its Git directory receives the kept copies) |
| Stub reply file | `$S/stub-replies`: one word per call, `sent`, `not_sent`, `too_long`, `error` or `hang` |
| Stub call log | `$S/stub-calls.log` |
| Fleet project | `smoke-project` |

Every item input file below is one JSON object with `scope` `item` and a
non-blank `reason`, plus the keys the step names; a step that omits them
would make `check` report them missing. Keep every input and full report free of
`basic` or `bearer` followed by a word, words starting `sk-`, and a
secret-named word followed by a colon or `=`: the secret check treats such
wording as a possible secret (plan V23), which only Step 12 wants.

---

## Smoke Test Steps

### Step 0: Prepare the scratch folder, the stub and the disposable repository

<!-- workflow-shell-contract: bash-zsh -->
```bash
H="$PWD/scripts/development-workflow/fleet-report.sh"
S="$(mktemp -d)"
mkdir -p "$S/bin" "$S/py" "$S/repo"
ln -s "$(command -v python3)" "$S/py/python3"
git -C "$S/repo" init -q
cat > "$S/bin/fleet" <<'STUB'
#!/usr/bin/env bash
dir="$(dirname "$0")/.."
printf '%s\n' "$*" >> "$dir/stub-calls.log"
reply="$(head -n 1 "$dir/stub-replies")"
tail -n +2 "$dir/stub-replies" > "$dir/stub-replies.next"
mv "$dir/stub-replies.next" "$dir/stub-replies"
case "$reply" in
  sent) echo "Sent to the \"$2\" chat." ;;
  not_sent) echo "Not sent (no_chat). \"$2\" may have no bot registered or no bound chat." ;;
  too_long) echo "Error: Report is too long (4000 characters); the limit is 3900. (validation_failed)" >&2; exit 1 ;;
  error) echo "Error: something else" >&2; exit 1 ;;
  hang) sleep 30 ;;
esac
STUB
chmod +x "$S/bin/fleet"
PATH="$S/bin:$S/py:/usr/bin:/bin"
command -v fleet
printf 'Work Item Runner Summary\n\n- Item: example\n' > "$S/full-report.md"
```

**Expected result**: `command -v fleet` prints `$S/bin/fleet`. Stop here if it
prints any other path.

### Step 1: A decision report carries options and a matching recommendation

**Maps to**: AC3

1. Write `$S/decision.json` with `scope` `item`, `row` `decision`, a one-line
   `blocker`, two `options`, a `recommendation` equal to the first option, a
   `reason`, and one pull request link.
2. Run `"$H" check --input "$S/decision.json"`.

**Expected result**: `FLEET_REPORT_CHECK=ok`, `FLEET_REPORT_REDUCED=none`, and
after `---` a JSON payload with `status` starting `Needs a decision`,
`blocked_on`, both options, `recommendation` equal to the first option, `why`
and `links`.

### Step 2: A completed item sends one structured report and keeps the full report

**Maps to**: AC1, AC7

1. Write `$S/done.json`: `scope` `item`, `row` `done`, `detail` naming the
   issue, a `reason`, the issue link and two pull request links; no
   `blocker`.
2. Run `echo sent > "$S/stub-replies"`, then
   `"$H" send --input "$S/done.json" --full-report "$S/full-report.md" --project smoke-project --form structured --repo-root "$S/repo"`.
3. Read `$S/stub-calls.log` and the file named by `FLEET_REPORT_KEPT`.

**Expected result**: `FLEET_REPORT_OUTCOME=structured`,
`FLEET_REPORT_LABEL=Structured report sent`. The call log has one line,
starting `notify smoke-project {`; the payload has a `status` starting
`Done`, no `blocked_on`, three links, and a `why` ending with the kept file's
location. The kept file is under `$S/repo/.git/workflow-fleet-reports/` (on
macOS the printed path may start with `/private`, the resolved form of `$S`), has
mode `0600`, and holds the full report followed by the line
`Fleet report: Structured report sent`.

### Step 3: A ready pull request names it in the blocker and links it

**Maps to**: AC2

1. Write `$S/review.json` with `scope` `item`, `row` `review`, a `reason`, the blocker
   `Review and merge ai-dev-framework-template#2310`, and that pull request's
   link.
2. Run `"$H" check --input "$S/review.json"`.

**Expected result**: `ok`; `status` is `Ready for your review`; `blocked_on`
names the pull request by repository and number; `links` holds its URL.

### Step 4: Every row gives its state label and a blocker only when needed

**Maps to**: AC4

1. For each row key `done`, `review`, `blocked`, `decision`, `escalated`,
   `not_started` and `stopped`, run `check` once with a blocker and once
   without.

**Expected result**: `done` is `ok` only without a blocker; every other row is
`ok` only with one. Each `ok` payload's `status` starts with the row's state
label (`Done`, `Ready for your review`, `Blocked`, `Needs a decision`,
`Escalated`, `Not started`, `Stopped`).

### Step 5: Web addresses and slash lines never reach the text

**Maps to**: AC5

1. Run `check` on a `decision` row input with a blocker holding a GitHub
   pull request URL, a reason holding `https://example.com/x` and `t.me/abc`,
   and an option starting with `/`; add seven links, two of them invalid.

**Expected result**: the pull request URL reads `<repo>#<n>`; the other
addresses read `(see full report)`; the option starts with `- /`; `links`
holds five links.

### Step 6: Long fields are cut and the report stays under the limit

**Maps to**: AC6

1. Run `check` on a `decision` row input with a one-line blocker, a
   260-character option and a 600-character reason.

**Expected result**: `FLEET_REPORT_CHECK=ok`; the option is 200 characters ending ` (see full
report)`; the reason is at most 400 characters and ends with
`(see full report)` followed by the location placeholder;
`FLEET_REPORT_CHARS` is at most 3900.

### Step 7: No Fleet project means no report, even with the command installed

**Maps to**: AC8, AC13

1. Empty the call log, then run `send` as in Step 2 without `--project`.

**Expected result**: `FLEET_REPORT_OUTCOME=not_applicable`, no
`FLEET_REPORT_KEPT` line, an empty call log, and no new file under
`$S/repo/.git/workflow-fleet-reports/`.

### Step 8: An older Fleet gets a prose report

**Maps to**: AC9, AC7

1. Run `echo sent > "$S/stub-replies"`, then `send` as in Step 2 but with
   `$S/review.json` and `--form prose`.

**Expected result**: `FLEET_REPORT_OUTCOME=prose`. The payload in the call
log does not start with `{`; its first line is `Ready for your review`, its
second line starts `Blocked on:`, and its last line starts `Full report:`
followed by the kept file's location.

### Step 9: The protocols send from the top-level run only

**Maps to**: AC8, AC11, AC13

1. Read Protocol 91 Step 6 "Fleet report (sessions started by Fleet)" and
   Protocol 90 Step 6 "Fleet report for the batch".

**Expected result**: the run is under Fleet only when its start convention
names a project and `command -v fleet` succeeded at start; a run with
`BATCH_CONTEXT=true` sends none; a batch sends one report; a run not under
Fleet adds nothing to its summary; the context that ran the start check
sends, so when Cursor's `/run-item` hands off to `item-orchestrator` the
`/run-item` context sends after the handoff returns and the subagent sends
none (`.cursor/commands/run-item.md` says the same). Protocol 91 also
states the fill rules: fields come from the named terminal condition, short
plain wording aiming at about 600 characters, options only for a real choice,
the run's own pull requests and issue linked with operator-actionable ones
first, and no separate terminal `fleet notify` besides this report.

### Step 10: A failed send never changes the outcome of the run

**Maps to**: AC10

1. Run `send` with `$S/decision.json`, `--full-report "$S/full-report.md"`,
   `--project smoke-project`,
   `--form structured` and `--repo-root "$S/repo"`, writing one reply per line
   to `$S/stub-replies` before each run, for the reply sequences
   `too_long sent`, `too_long too_long`, `not_sent`, `error`, and `hang`
   (with `FLEET_REPORT_SEND_TIMEOUT=1`), and once with
   `PATH="$S/py:/usr/bin:/bin"` (no `fleet`).

**Expected result**: `shortened` (two calls, the second without `options`
and `why`), then `not_delivered` for every other case with a fixed reason
and no copy of Fleet's own text. The helper exits 0 every time, and each kept
copy ends with its outcome line.

### Step 11: A batch sends one report with counts and a reduced blocker

**Maps to**: AC11, AC16

1. Write `$S/batch.json` with `scope` `batch`, a `reason`, and 30 items:
   three `done`, then 27 `review` items each with a 200-character blocker.
2. Run `check` and then `check --form prose`.

**Expected result**: structured: `status` is `3 done, 27 to review`, `why`
is absent, `FLEET_REPORT_REDUCED=lines_reduced`, and `blocked_on` ends with
`<m> more items need you; the full report lists them`. Prose: the last line
starts `Full report:`. Both report `FLEET_REPORT_CHARS` at most 3900.

### Step 12: No configuration, no internal codes, nothing extra kept

**Maps to**: AC12, AC14, AC15

1. Run `git diff --stat origin/develop -- .ai-dev-workflow.yaml`.
2. Run `check` on a `blocked` row input with the blocker
   `Fix architecture_decision via pr-review-loop.sh`.
3. Compare a kept copy from Step 2 with `$S/full-report.md`.
4. Write `$S/secret-report.md` holding the Step 0 text plus the line
   `- Token: ghp_FAKEFAKEFAKE0000` (fabricated). Note the file count in
   `$S/repo/.git/workflow-fleet-reports/`, empty `$S/stub-calls.log`, write
   `sent` to `$S/stub-replies`, then run `"$H" check --input
   "$S/decision.json" --full-report "$S/secret-report.md"` and `send` with the
   same input and `--full-report "$S/secret-report.md"`, `--project
   smoke-project`, `--form structured` and `--repo-root "$S/repo"`.

**Expected result**: no configuration change; `FLEET_REPORT_CHECK=invalid`
with problems naming the internal code and the script name; the kept copy is
the full report plus one blank line and the outcome line only. For the
fabricated token: `check` reports `invalid` with `possible secret` naming
`full report`; `send` prints `FLEET_REPORT_OUTCOME=not_delivered` with the
reason `the report looked like it held a secret, so it was neither kept nor
sent` and no `FLEET_REPORT_KEPT` line; the kept-copy count is unchanged, the
stub was not called, and `ghp_FAKE` appears in no output.

### Step 13 (optional): A real run under Fleet

**Maps to**: AC1 or AC2, AC7

1. Under a Fleet session the operator started for this repository, run
   `/run-item` on a small item and let it reach its terminal condition.

**Expected result**: the run printed `Fleet context: project <project>, form
structured` early; the operator's phone shows one report with the state
first; the printed summary ends with a `Fleet report:` line naming the kept
copy.

### Last Step: Clean up

- Run `rm -rf "$S"` and restore your usual `PATH` (open a new shell).

---

## Checklist

- [ ] Steps 1 to 12 pass with the stub; the real `fleet` was never called.
- [ ] Step 13 passed, or was skipped and noted.
