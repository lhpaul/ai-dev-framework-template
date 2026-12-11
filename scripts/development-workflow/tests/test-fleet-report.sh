#!/usr/bin/env bash
# test-fleet-report.sh — fleet-report.sh (#1744) turns a run's terminal
# condition into one Fleet report, keeps the full report under the Git common
# directory, sends through `fleet notify`, retries once when Fleet refuses a
# report as too long, and prints one outcome (suite T2).
#
# Spec: docs/specs/developments/20261211094045_1744-structured-fleet-reports/
# The real `fleet` command is never run: every case puts a stub `fleet` first
# on a minimal PATH and checks `command -v fleet` before any send. The stub
# reads its reply per call from a scripted file (sent, not_sent, too_long,
# error, hang) and records each call's arguments and the FLEET_CONFIG and
# TMUX_PANE it saw. The unit cases E1 to E22 run first from
# test-fleet-report.py.
# FLEET_REPORT_HELPER=<path> runs the cases against another copy of the helper
# (planted-violation proofs); the unit cases then load the fleet-report.py
# beside it.
#
# Usage: bash scripts/development-workflow/tests/test-fleet-report.sh
# covers: scripts/development-workflow/fleet-report.sh
# covers: scripts/development-workflow/fleet-report.py
# covers: scripts/development-workflow/tests/test-fleet-report.py
# duration: 60

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
SCRIPTS_DIR="$REPO_ROOT/scripts/development-workflow"
HELPER="${FLEET_REPORT_HELPER:-$SCRIPTS_DIR/fleet-report.sh}"
HELPER_DIR="$(CDPATH='' cd -- "$(dirname -- "$HELPER")" && pwd)"

PASS=0
FAIL=0
WORK_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT
WORK_DIR="$(CDPATH='' cd -- "$WORK_DIR" && pwd -P)"

pass() { printf 'PASS: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'FAIL: %s\n' "$1"; FAIL=$((FAIL + 1)); }
check_that() {
  # check_that <description> <command...>
  local description="$1"
  shift
  if "$@"; then pass "$description"; else fail "$description"; fi
}

# ── Unit cases (T1) ─────────────────────────────────────────────────────────

if FLEET_REPORT_PY="$HELPER_DIR/fleet-report.py" python3 -I -B "$SCRIPT_DIR/test-fleet-report.py" \
  >"$WORK_DIR/unit.log" 2>&1; then
  pass "unit cases E1-E22 (test-fleet-report.py)"
else
  fail "unit cases E1-E22 (test-fleet-report.py)"
  sed 's/^/    /' "$WORK_DIR/unit.log" | tail -40
fi

# ── Stub fleet and minimal PATH ─────────────────────────────────────────────

STUB_BIN="$WORK_DIR/stub-bin"
TOOLS_BIN="$WORK_DIR/tools-bin"
STUB_DIR="$WORK_DIR/stub"
mkdir -p "$STUB_BIN" "$TOOLS_BIN" "$STUB_DIR"
ln -s "$(command -v python3)" "$TOOLS_BIN/python3"
ln -s "$(command -v git)" "$TOOLS_BIN/git"
cat >"$STUB_BIN/fleet" <<STUB
#!/bin/bash
dir="$STUB_DIR"
n=\$(( \$(cat "\$dir/count" 2>/dev/null || echo 0) + 1 ))
echo "\$n" >"\$dir/count"
printf '%s\0' "\$@" >"\$dir/call-\$n.args"
printf 'FLEET_CONFIG=%s\nTMUX_PANE=%s\n' "\${FLEET_CONFIG-<unset>}" "\${TMUX_PANE-<unset>}" >"\$dir/call-\$n.env"
reply="\$(sed -n "\${n}p" "\$dir/replies" 2>/dev/null)"
case "\$reply" in
  sent) echo "Sent to the \"\$2\" chat." ;;
  not_sent) echo "Not sent (no_chat). \"\$2\" may have no bot registered or no bound chat." ;;
  too_long) echo "Error: Report is too long (4000 characters); the limit is 3900. (validation_failed)" >&2; exit 1 ;;
  error) echo "Error: FLEETSECRETTEXT something else" >&2; exit 1 ;;
  hang) sleep 30 ;;
  *) echo "unscripted call" >&2; exit 9 ;;
esac
STUB
chmod +x "$STUB_BIN/fleet"
MIN_PATH="$STUB_BIN:$TOOLS_BIN:/usr/bin:/bin"
NO_FLEET_PATH="$TOOLS_BIN:/usr/bin:/bin"
HOME_DIR="$WORK_DIR/home"
mkdir -p "$HOME_DIR"

assert_stub_first() {
  local found
  found="$(PATH="$1" command -v fleet || true)"
  [ "$found" = "$STUB_BIN/fleet" ]
}
if ! assert_stub_first "$MIN_PATH"; then
  printf 'FATAL: command -v fleet is not the stub; refusing to run any send\n' >&2
  exit 1
fi
pass "command -v fleet is the stub on the minimal PATH"

reset_stub() {
  # reset_stub <reply>... — one reply per expected call
  rm -f "$STUB_DIR"/call-* "$STUB_DIR/count"
  : >"$STUB_DIR/replies"
  local reply
  for reply in "$@"; do printf '%s\n' "$reply" >>"$STUB_DIR/replies"; done
}
stub_calls() {
  if [ -f "$STUB_DIR/count" ]; then cat "$STUB_DIR/count"; else echo 0; fi
}
stub_arg() {
  # stub_arg <call> <index, 1-based>
  python3 -c 'import sys; print(open(sys.argv[1], "rb").read().split(b"\0")[int(sys.argv[2]) - 1].decode())' \
    "$STUB_DIR/call-$1.args" "$2"
}
stub_argc() {
  python3 -c 'import sys; print(len(open(sys.argv[1], "rb").read().split(b"\0")) - 1)' "$STUB_DIR/call-$1.args"
}
file_mode() {
  python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777)[2:])' "$1"
}
json_get() {
  # json_get <json text> <key>
  python3 -c 'import json, sys; v = json.loads(sys.argv[1]).get(sys.argv[2]); print("" if v is None else (v if isinstance(v, str) else json.dumps(v)))' "$1" "$2"
}

OUT="$WORK_DIR/out"
ERR="$WORK_DIR/err"
RC=0
run_helper() {
  # run_helper <path> <args...> — runs the helper on the given PATH
  local path="$1"
  shift
  RC=0
  env -i PATH="$path" HOME="$HOME_DIR" FLEET_CONFIG="$WORK_DIR/fleet-config.yaml" TMUX_PANE="%42" \
    ${FLEET_REPORT_SEND_TIMEOUT:+FLEET_REPORT_SEND_TIMEOUT="$FLEET_REPORT_SEND_TIMEOUT"} \
    bash "$HELPER" "$@" >"$OUT" 2>"$ERR" || RC=$?
}
out_value() {
  sed -n "s/^$1=//p" "$OUT" | head -n 1
}
check_payload() {
  sed -n '/^---$/,$p' "$OUT" | sed '1d'
}

# ── Disposable repository and inputs ────────────────────────────────────────

export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME="Fleet Report Test" GIT_AUTHOR_EMAIL="fleet-report@example.invalid"
export GIT_COMMITTER_NAME="Fleet Report Test" GIT_COMMITTER_EMAIL="fleet-report@example.invalid"
REPO="$WORK_DIR/repo"
mkdir -p "$REPO"
git -C "$REPO" init -q
git -C "$REPO" commit -q --allow-empty -m init
COMMON="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)"
KEPT_DIR="$COMMON/workflow-fleet-reports"
kept_count() {
  if [ -d "$KEPT_DIR" ]; then find "$KEPT_DIR" -type f | wc -l | tr -d ' '; else echo 0; fi
}

IN="$WORK_DIR/in"
mkdir -p "$IN"
FULL="$IN/full-report.md"
printf 'Work Item Runner Summary\n\n- Item: example\n- Ground-Truth Completion Verification: passed\n' >"$FULL"
cat >"$IN/done.json" <<'JSON'
{"scope": "item", "row": "done", "detail": "ai-dev-framework-template#1744 closed, 2 PRs merged",
 "reason": "Merged after review and CI passed",
 "links": ["https://github.com/lhpaul/ai-dev-framework-template/issues/1744",
           "https://github.com/lhpaul/ai-dev-framework-template/pull/2310",
           {"url": "https://github.com/lhpaul/ai-dev-framework-template/pull/2309", "label": "Spec"},
           "https://example.com/not-a-link"]}
JSON
cat >"$IN/review.json" <<'JSON'
{"scope": "item", "row": "review", "blocker": "Review and merge ai-dev-framework-template#2310",
 "reason": "Review and CI are clean",
 "links": ["https://github.com/lhpaul/ai-dev-framework-template/pull/2310"]}
JSON
cat >"$IN/decision.json" <<'JSON'
{"scope": "item", "row": "decision", "blocker": "Pick the retry policy for ai-dev-framework-template#2310",
 "options": ["Retry once", "Never retry"], "recommendation": "Retry once",
 "reason": "One retry covers the transient failures seen in CI",
 "links": [{"url": "https://github.com/lhpaul/ai-dev-framework-template/pull/2310", "label": "Retry policy"}]}
JSON
printf '{"scope": "item", "row": "done", "blocker": "Nothing to do", "reason": "r"}\n' >"$IN/invalid.json"

# ── check ───────────────────────────────────────────────────────────────────

before="$(kept_count)"
run_helper "$MIN_PATH" check --input "$IN/decision.json"
payload="$(check_payload)"
check_that "check ok: exit 0, ok, size, reduced none" \
  test "$RC" = 0 -a "$(out_value FLEET_REPORT_CHECK)" = ok -a "$(out_value FLEET_REPORT_REDUCED)" = none
check_that "check payload: status, options, recommendation, why with placeholder location" \
  test "$(json_get "$payload" status)" = "Needs a decision" \
  -a "$(json_get "$payload" recommendation)" = "Retry once" \
  -a "$(json_get "$payload" options)" = '["Retry once", "Never retry"]'
case "$(json_get "$payload" why)" in
  *" Full report: ~/.git/workflow-fleet-reports/check.md") pass "check why ends with the placeholder location" ;;
  *) fail "check why ends with the placeholder location" ;;
esac
check_that "check reports the size it computed" test "$(out_value FLEET_REPORT_CHARS)" -gt 0
check_that "check wrote nothing and called nothing" test "$(kept_count)" = "$before" -a "$(stub_calls)" = 0

run_helper "$MIN_PATH" check --input "$IN/invalid.json"
check_that "check invalid: exit 1, invalid, a problem line, no payload" \
  test "$RC" = 1 -a "$(out_value FLEET_REPORT_CHECK)" = invalid \
  -a -n "$(out_value FLEET_REPORT_PROBLEM)" -a -z "$(check_payload)"

printf '{"scope": "item", "row": "blocked", "blocker": "Fix architecture_decision via pr-review-loop.sh", "reason": "r"}\n' \
  >"$IN/codes.json"
run_helper "$MIN_PATH" check --input "$IN/codes.json"
check_that "check names the internal code and the script name" \
  grep -q 'FLEET_REPORT_PROBLEM=blocker: holds an internal code.*(architecture_decision)' "$OUT"
check_that "check names the script name" grep -q 'FLEET_REPORT_PROBLEM=blocker: holds a script name.*(pr-review-loop.sh)' "$OUT"

run_helper "$MIN_PATH" check --input "$IN/decision.json" --full-report "$IN/missing-full-report.md"
check_that "check names an unreadable full report" \
  grep -q '^FLEET_REPORT_PROBLEM=the full report could not be read$' "$OUT"

# ── send: delivered outcomes ────────────────────────────────────────────────

reset_stub sent
run_helper "$MIN_PATH" send --input "$IN/done.json" --full-report "$FULL" --form structured \
  --project smoke-project --repo-root "$REPO"
kept="$(out_value FLEET_REPORT_KEPT)"
check_that "structured: exit 0, outcome and label" \
  test "$RC" = 0 -a "$(out_value FLEET_REPORT_OUTCOME)" = structured \
  -a "$(out_value FLEET_REPORT_LABEL)" = "Structured report sent"
check_that "structured: one call, argv exactly notify <project> <payload>" \
  test "$(stub_calls)" = 1 -a "$(stub_argc 1)" = 3 -a "$(stub_arg 1 1)" = notify -a "$(stub_arg 1 2)" = smoke-project
sent_payload="$(stub_arg 1 3 2>/dev/null || true)"
case "$sent_payload" in
  "{"*) pass "structured payload starts with {" ;;
  *) fail "structured payload starts with {" ;;
esac
check_that "structured: Done state, no blocker, three links, one dropped" \
  test "$(json_get "$sent_payload" status)" = "Done: ai-dev-framework-template#1744 closed, 2 PRs merged" \
  -a -z "$(json_get "$sent_payload" blocked_on)" \
  -a "$(python3 -c 'import json,sys; print(len(json.loads(sys.argv[1])["links"]))' "$sent_payload")" = 3 \
  -a "$(out_value FLEET_REPORT_LINKS_DROPPED)" = 1
case "$(json_get "$sent_payload" why)" in
  *" Full report: $kept") pass "structured why ends with the kept location" ;;
  *) fail "structured why ends with the kept location" ;;
esac
check_that "the stub saw the caller's FLEET_CONFIG and TMUX_PANE" \
  grep -qx "FLEET_CONFIG=$WORK_DIR/fleet-config.yaml" "$STUB_DIR/call-1.env"
check_that "the stub saw TMUX_PANE unchanged" grep -qx 'TMUX_PANE=%42' "$STUB_DIR/call-1.env"
case "$kept" in
  "$KEPT_DIR"/*-smoke-project-item-??????.md) pass "kept copy under <common dir>/workflow-fleet-reports with the D7 name" ;;
  *) fail "kept copy under <common dir>/workflow-fleet-reports with the D7 name ($kept)" ;;
esac
check_that "kept copy mode 0600, folder 0700" test "$(file_mode "$kept")" = 600 -a "$(file_mode "$KEPT_DIR")" = 700
{ cat "$FULL"; printf '\nFleet report: Structured report sent\n'; } >"$WORK_DIR/expected-kept"
check_that "kept copy is the full report, a blank line and the outcome line only" cmp -s "$kept" "$WORK_DIR/expected-kept"

reset_stub sent
run_helper "$MIN_PATH" send --input "$IN/review.json" --full-report "$FULL" --form prose \
  --project smoke-project --repo-root "$REPO"
prose_payload="$(stub_arg 1 3 2>/dev/null || true)"
check_that "prose: outcome prose, label" \
  test "$(out_value FLEET_REPORT_OUTCOME)" = prose -a "$(out_value FLEET_REPORT_LABEL)" = "Prose report sent"
check_that "prose: first line state, second Blocked on, last Full report" \
  test "$(printf '%s\n' "$prose_payload" | sed -n 1p)" = "Ready for your review" \
  -a "$(printf '%s\n' "$prose_payload" | sed -n 2p)" = "Blocked on: Review and merge ai-dev-framework-template#2310" \
  -a "$(printf '%s\n' "$prose_payload" | tail -n 1)" = "Full report: $(out_value FLEET_REPORT_KEPT)"

reset_stub too_long sent
run_helper "$MIN_PATH" send --input "$IN/decision.json" --full-report "$FULL" --form structured \
  --project smoke-project --repo-root "$REPO"
check_that "shortened: outcome, exactly two calls" \
  test "$(out_value FLEET_REPORT_OUTCOME)" = shortened -a "$(out_value FLEET_REPORT_LABEL)" = "Shorter report sent" \
  -a "$(stub_calls)" = 2
retry_payload="$(stub_arg 2 3 2>/dev/null || true)"
check_that "shortened: the retry keeps status, blocker, recommendation and links only" \
  test "$(python3 -c 'import json,sys; print(",".join(sorted(json.loads(sys.argv[1]))))' "$retry_payload")" \
  = "blocked_on,links,recommendation,status"
check_that "shortened: kept copy ends with its outcome" \
  test "$(tail -n 1 "$(out_value FLEET_REPORT_KEPT)")" = "Fleet report: Shorter report sent"

# ── send: not delivered ─────────────────────────────────────────────────────

assert_not_delivered() {
  # assert_not_delivered <case> <expected reason> <expected calls>
  local kept_file
  kept_file="$(out_value FLEET_REPORT_KEPT)"
  check_that "$1: exit 0, not_delivered, fixed reason" \
    test "$RC" = 0 -a "$(out_value FLEET_REPORT_OUTCOME)" = not_delivered \
    -a "$(out_value FLEET_REPORT_LABEL)" = "Fleet report not delivered" \
    -a "$(out_value FLEET_REPORT_REASON)" = "$2"
  check_that "$1: $3 stub call(s)" test "$(stub_calls)" = "$3"
  check_that "$1: kept copy ends with the outcome line" \
    test -n "$kept_file" -a "$(tail -n 1 "$kept_file" 2>/dev/null)" = "Fleet report: Fleet report not delivered ($2)"
  if grep -q FLEETSECRETTEXT "$OUT" "$ERR" "$kept_file" 2>/dev/null; then
    fail "$1: Fleet's own text copied"
  else
    pass "$1: Fleet's own text never copied"
  fi
}

reset_stub too_long too_long
run_helper "$MIN_PATH" send --input "$IN/decision.json" --full-report "$FULL" --form structured \
  --project smoke-project --repo-root "$REPO"
assert_not_delivered "too long twice" "Fleet refused both the report and its shorter retry" 2

reset_stub not_sent
run_helper "$MIN_PATH" send --input "$IN/decision.json" --full-report "$FULL" --form structured \
  --project smoke-project --repo-root "$REPO"
assert_not_delivered "Not sent" "Fleet did not send it" 1

reset_stub error
run_helper "$MIN_PATH" send --input "$IN/decision.json" --full-report "$FULL" --form structured \
  --project smoke-project --repo-root "$REPO"
assert_not_delivered "command error" "the Fleet command failed" 1

reset_stub hang
started="$(date +%s)"
FLEET_REPORT_SEND_TIMEOUT=1 run_helper "$MIN_PATH" send --input "$IN/decision.json" --full-report "$FULL" \
  --form structured --project smoke-project --repo-root "$REPO"
elapsed=$(($(date +%s) - started))
assert_not_delivered "timeout" "Fleet did not answer in time" 1
check_that "timeout: returned well before the stub's 30 seconds" test "$elapsed" -lt 15

# The stub must not be on this PATH; assert it before the missing-command case.
if PATH="$NO_FLEET_PATH" command -v fleet >/dev/null 2>&1; then
  fail "missing command: a fleet command is on the reduced PATH"
else
  pass "missing command: no fleet command on the reduced PATH"
  reset_stub sent
  run_helper "$NO_FLEET_PATH" send --input "$IN/decision.json" --full-report "$FULL" --form structured \
    --project smoke-project --repo-root "$REPO"
  assert_not_delivered "missing command" "the Fleet command is not available" 0
fi
assert_stub_first "$MIN_PATH" || { printf 'FATAL: stub no longer first\n' >&2; exit 1; }

reset_stub sent
run_helper "$MIN_PATH" send --input "$IN/invalid.json" --full-report "$FULL" --form structured \
  --project smoke-project --repo-root "$REPO"
assert_not_delivered "invalid input" "the report input or project name was not valid" 0

reset_stub sent
run_helper "$MIN_PATH" send --input "$IN/decision.json" --full-report "$FULL" --form structured \
  --project Bad_Project --repo-root "$REPO"
assert_not_delivered "invalid project" "the report input or project name was not valid" 0
case "$(out_value FLEET_REPORT_KEPT)" in
  */*-unknown-item-??????.md) pass "invalid project: kept file named with unknown" ;;
  *) fail "invalid project: kept file named with unknown" ;;
esac

reset_stub sent
run_helper "$MIN_PATH" send --input "$IN/decision.json" --full-report "$IN/missing-full-report.md" \
  --form structured --project smoke-project --repo-root "$REPO"
check_that "unreadable full report: not_delivered, keep reason, no copy, no call" \
  test "$(out_value FLEET_REPORT_REASON)" = "the full report could not be kept on this machine" \
  -a -z "$(out_value FLEET_REPORT_KEPT)" -a "$(stub_calls)" = 0

NOT_GIT="$WORK_DIR/not-a-repo"
mkdir -p "$NOT_GIT"
reset_stub sent
run_helper "$MIN_PATH" send --input "$IN/decision.json" --full-report "$FULL" --form structured \
  --project smoke-project --repo-root "$NOT_GIT"
check_that "no Git common directory: not_delivered, keep reason, no call" \
  test "$(out_value FLEET_REPORT_REASON)" = "the full report could not be kept on this machine" \
  -a "$(stub_calls)" = 0

# ── not_applicable (AC13) ───────────────────────────────────────────────────

before="$(kept_count)"
reset_stub sent
run_helper "$MIN_PATH" send --input "$IN/decision.json" --full-report "$FULL" --form structured --repo-root "$REPO"
check_that "no --project: not_applicable, no KEPT line, stub present and never called, nothing kept" \
  test "$RC" = 0 -a "$(out_value FLEET_REPORT_OUTCOME)" = not_applicable \
  -a "$(out_value FLEET_REPORT_LABEL)" = "Not under Fleet" -a -z "$(out_value FLEET_REPORT_KEPT)" \
  -a "$(stub_calls)" = 0 -a "$(kept_count)" = "$before"

# ── Worktree keeps its copy in the main common directory ────────────────────

git -C "$REPO" worktree add -q "$WORK_DIR/wt" -b wt-branch
reset_stub sent
run_helper "$MIN_PATH" send --input "$IN/review.json" --full-report "$FULL" --form structured \
  --project smoke-project --repo-root "$WORK_DIR/wt"
case "$(out_value FLEET_REPORT_KEPT)" in
  "$KEPT_DIR"/*) pass "worktree: copy kept in the main common directory" ;;
  *) fail "worktree: copy kept in the main common directory" ;;
esac

# ── HOME prefix shown as ~ ──────────────────────────────────────────────────

reset_stub sent
RC=0
env -i PATH="$MIN_PATH" HOME="$WORK_DIR" bash "$HELPER" send --input "$IN/review.json" --full-report "$FULL" \
  --form structured --project smoke-project --repo-root "$REPO" >"$OUT" 2>"$ERR" || RC=$?
TILDE='~'
TILDE_PREFIX="$TILDE/repo/.git/workflow-fleet-reports/"
case "$(out_value FLEET_REPORT_KEPT)" in
  "$TILDE_PREFIX"*) pass "kept location under HOME is shown with ~" ;;
  *) fail "kept location under HOME is shown with ~ ($(out_value FLEET_REPORT_KEPT))" ;;
esac

# ── Secret check (AC15) ─────────────────────────────────────────────────────

FAKE_TOKEN="ghp_FAKEFAKEFAKE0000"
assert_secret_refused() {
  # assert_secret_refused <case> <input> <full report> <field name>
  local before_count
  before_count="$(kept_count)"
  reset_stub sent
  run_helper "$MIN_PATH" send --input "$2" --full-report "$3" --form structured \
    --project smoke-project --repo-root "$REPO"
  check_that "$1: send not_delivered with the secret reason, no KEPT, nothing kept, no call" \
    test "$(out_value FLEET_REPORT_OUTCOME)" = not_delivered \
    -a "$(out_value FLEET_REPORT_REASON)" = "the report looked like it held a secret, so it was neither kept nor sent" \
    -a -z "$(out_value FLEET_REPORT_KEPT)" -a "$(kept_count)" = "$before_count" -a "$(stub_calls)" = 0
  if grep -qE 'FAKEFAKE|password: x|Bearer abc' "$OUT" "$ERR"; then
    fail "$1: send output holds the fabricated value"
  else
    pass "$1: send output never holds the fabricated value"
  fi
  run_helper "$MIN_PATH" check --input "$2" --full-report "$3"
  check_that "$1: check invalid naming the field ($4)" \
    grep -Fqx "FLEET_REPORT_PROBLEM=possible secret in $4" "$OUT"
  if grep -qE 'FAKEFAKE|password: x|Bearer abc' "$OUT" "$ERR"; then
    fail "$1: check output holds the fabricated value"
  else
    pass "$1: check output never holds the fabricated value"
  fi
}

{ cat "$FULL"; printf -- '- Token: %s\n' "$FAKE_TOKEN"; } >"$IN/secret-report.md"
assert_secret_refused "token in full report" "$IN/decision.json" "$IN/secret-report.md" "full report"

printf '{"scope": "item", "row": "review", "blocker": "Review r#1", "reason": "password: x"}\n' >"$IN/secret-reason.json"
assert_secret_refused "password in reason" "$IN/secret-reason.json" "$FULL" "reason"

printf '{"scope": "item", "row": "decision", "blocker": "Pick", "options": ["Use Bearer abc123", "Wait"], "reason": "r"}\n' \
  >"$IN/secret-option.json"
assert_secret_refused "Bearer in option" "$IN/secret-option.json" "$FULL" "options[0]"

printf '{"scope": "item", "row": "review", "blocker": "Review r#1", "reason": "r", "links": [{"url": "https://github.com/o/r/pull/1", "label": "%s"}]}\n' \
  "$FAKE_TOKEN" >"$IN/secret-label.json"
assert_secret_refused "token as top-level link label" "$IN/secret-label.json" "$FULL" "links[0].label"

printf '{"scope": "batch", "reason": "r", "items": [{"row": "done"}, {"row": "review", "blocker": "Review r#1", "links": [{"url": "https://github.com/o/r/pull/1", "label": "%s"}]}]}\n' \
  "$FAKE_TOKEN" >"$IN/secret-batch-label.json"
assert_secret_refused "token as batch item link label" "$IN/secret-batch-label.json" "$FULL" "items[1].links[0].label"

printf '{"scope": "item", "row": "review", "blocker": "Review r#1", "reason": "Added basic tests"}\n' >"$IN/basic.json"
run_helper "$MIN_PATH" check --input "$IN/basic.json"
check_that "ordinary wording the sanitizer matches (basic tests): check invalid, possible secret" \
  grep -qx 'FLEET_REPORT_PROBLEM=possible secret in reason' "$OUT"
printf '{"scope": "item", "row": "review", "blocker": "Review r#1 with risk-low and ask-first", "reason": "r"}\n' >"$IN/risk.json"
run_helper "$MIN_PATH" check --input "$IN/risk.json"
check_that "ordinary wording risk-low and ask-first passes" test "$(out_value FLEET_REPORT_CHECK)" = ok

# No --project decides first (D8 step 1 before step 2).
reset_stub sent
run_helper "$MIN_PATH" send --input "$IN/secret-reason.json" --full-report "$IN/secret-report.md" --form structured \
  --repo-root "$REPO"
check_that "no --project with a secret: not_applicable, not the secret outcome" \
  test "$(out_value FLEET_REPORT_OUTCOME)" = not_applicable -a "$(stub_calls)" = 0

# A failing or missing sanitizer refuses the report.
BAD_SAN="$WORK_DIR/bad-sanitizer"
mkdir -p "$BAD_SAN"
cp "$HELPER_DIR/fleet-report.sh" "$HELPER_DIR/fleet-report.py" "$BAD_SAN/"
printf 'import sys\nsys.exit(3)\n' >"$BAD_SAN/workflow-config-resolver.py"
before="$(kept_count)"
reset_stub sent
RC=0
env -i PATH="$MIN_PATH" HOME="$HOME_DIR" bash "$BAD_SAN/fleet-report.sh" send --input "$IN/decision.json" \
  --full-report "$FULL" --form structured --project smoke-project --repo-root "$REPO" >"$OUT" 2>"$ERR" || RC=$?
check_that "failing sanitizer: send not_delivered with the secret reason, nothing kept, no call" \
  test "$RC" = 0 -a "$(out_value FLEET_REPORT_REASON)" = "the report looked like it held a secret, so it was neither kept nor sent" \
  -a "$(kept_count)" = "$before" -a "$(stub_calls)" = 0
env -i PATH="$MIN_PATH" HOME="$HOME_DIR" bash "$BAD_SAN/fleet-report.sh" check --input "$IN/decision.json" \
  >"$OUT" 2>"$ERR" || true
check_that "failing sanitizer: check names the problem" \
  grep -qx 'FLEET_REPORT_PROBLEM=the secret check could not run' "$OUT"
rm -f "$BAD_SAN/workflow-config-resolver.py"
reset_stub sent
env -i PATH="$MIN_PATH" HOME="$HOME_DIR" bash "$BAD_SAN/fleet-report.sh" send --input "$IN/decision.json" \
  --full-report "$FULL" --form structured --project smoke-project --repo-root "$REPO" >"$OUT" 2>"$ERR" || true
check_that "missing sanitizer: send not_delivered with the secret reason, no call" \
  test "$(out_value FLEET_REPORT_REASON)" = "the report looked like it held a secret, so it was neither kept nor sent" \
  -a "$(stub_calls)" = 0

# ── Usage errors ────────────────────────────────────────────────────────────

before="$(kept_count)"
reset_stub sent
for args in "send --input $IN/decision.json --full-report $FULL" \
  "send --input $IN/decision.json --form structured --project smoke-project" \
  "send --full-report $FULL --form structured --project smoke-project" \
  "send --input $IN/decision.json --full-report $FULL --form html --project smoke-project" \
  "send --input $IN/decision.json --full-report $FULL --form structured --colour red" \
  "check" "nonsense"; do
  # shellcheck disable=SC2086 # word splitting builds the argument list on purpose
  run_helper "$MIN_PATH" $args --repo-root "$REPO"
  check_that "usage error exits 2, writes nothing, no call: $args" \
    test "$RC" = 2 -a ! -s "$OUT" -a "$(kept_count)" = "$before" -a "$(stub_calls)" = 0
done

# ── Batch through the CLI ───────────────────────────────────────────────────

python3 - "$IN/batch.json" <<'PY'
import json, sys
items = [{"row": "done"} for _ in range(3)]
items += [{"row": "review", "blocker": f"{i:03d} " + "b" * 196,
           "links": [f"https://github.com/o/r/pull/{i + 1}"]} for i in range(27)]
json.dump({"scope": "batch", "reason": "A batch reason", "items": items}, open(sys.argv[1], "w"))
PY
run_helper "$MIN_PATH" check --input "$IN/batch.json"
batch_payload="$(check_payload)"
check_that "batch structured: counts, reason removed, lines reduced, within 3900" \
  test "$(json_get "$batch_payload" status)" = "3 done, 27 to review" -a -z "$(json_get "$batch_payload" why)" \
  -a "$(out_value FLEET_REPORT_REDUCED)" = lines_reduced -a "$(out_value FLEET_REPORT_CHARS)" -le 3900
case "$(json_get "$batch_payload" blocked_on)" in
  *" more items need you; the full report lists them") pass "batch blocker ends with the more-items line" ;;
  *) fail "batch blocker ends with the more-items line" ;;
esac
run_helper "$MIN_PATH" check --input "$IN/batch.json" --form prose
check_that "batch prose: last line Full report, within 3900" \
  test "$(check_payload | tail -n 1 | cut -c1-13)" = "Full report: " -a "$(out_value FLEET_REPORT_CHARS)" -le 3900

# ── Protocol 91 snippet: a helper that cannot run never stops the run ───────

# Extract the Protocol 91 Fleet report snippet and run it against a wrapper
# that exits 2 without output (BR-12): it must record the fallback outcome and
# continue. The same snippet against a working stub must pass its outcome on.
SNIP_DIR="$WORK_DIR/snippet"
mkdir -p "$SNIP_DIR/scripts/development-workflow"
python3 - "$REPO_ROOT/docs/workflow/development-workflow/protocols/91-orchestrate-work-protocol.md" \
  "$SNIP_DIR/snippet.sh" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
blocks = [b for b in re.findall(r"```bash\n(.*?)```", text, re.S) if "fleet-report.sh send" in b]
assert len(blocks) == 1, len(blocks)
open(sys.argv[2], "w", encoding="utf-8").write(blocks[0] + "echo SNIPPET_CONTINUED\n")
PY
printf '#!/bin/bash\nexit 2\n' > "$SNIP_DIR/scripts/development-workflow/fleet-report.sh"
for snippet_shell in bash zsh; do
  command -v "$snippet_shell" >/dev/null 2>&1 || continue
  snippet_out="$(cd "$SNIP_DIR" && "$snippet_shell" snippet.sh 2>/dev/null)" || true
  case "$snippet_out" in
    *"FLEET_REPORT_OUTCOME=not_delivered"*"FLEET_REPORT_REASON=the report helper could not run"*SNIPPET_CONTINUED*)
      pass "protocol snippet ($snippet_shell): failing helper records not_delivered and continues" ;;
    *) fail "protocol snippet ($snippet_shell): failing helper records not_delivered and continues" ;;
  esac
done
printf '#!/bin/bash\n[ "$1" = send ] && printf "FLEET_REPORT_OUTCOME=structured\\n"\nexit 0\n' \
  > "$SNIP_DIR/scripts/development-workflow/fleet-report.sh"
snippet_out="$(cd "$SNIP_DIR" && bash snippet.sh 2>/dev/null)" || true
case "$snippet_out" in
  *"could not run"*) fail "protocol snippet: a printed outcome is passed on unchanged" ;;
  *"FLEET_REPORT_OUTCOME=structured"*SNIPPET_CONTINUED*) pass "protocol snippet: a printed outcome is passed on unchanged" ;;
  *) fail "protocol snippet: a printed outcome is passed on unchanged" ;;
esac

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
