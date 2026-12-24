#!/usr/bin/env bash
# test-pr-review-loop-finding-deferral.sh - pr-review-loop.sh: human deferral
# of one local-ai-reviewer finding and publication of its findings (#2344).
# duration: 240
# covers: scripts/development-workflow/pr-review-loop.sh
# covers: scripts/development-workflow/tests/lib/pr-review-loop-harness.sh
# covers: scripts/development-workflow/workflow-lib.sh
# covers: scripts/development-workflow/local-finding-deferral.py
# covers: docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md
#
# Every case runs the whole loop script in a disposable checkout that holds a
# copy of the workflow scripts. The two reviewers are stubs, and gh is a
# synthetic program that keeps comments, timeline and labels in files. Nothing
# reaches GitHub, and no marker is ever posted there.
#
# Usage: bash scripts/development-workflow/tests/test-pr-review-loop-finding-deferral.sh [--area <scenario>]... [--list-areas]
# Exit code: 0 if all tests pass, 1 if any test fails, 2 on a usage error.
set -euo pipefail

_prl_harness="$(dirname -- "${TEST_PR_REVIEW_LOOP_ORIGIN:-$0}")/lib/pr-review-loop-harness.sh"
if [ ! -f "$_prl_harness" ]; then
  echo "ERROR: shared harness not found: $_prl_harness" >&2
  exit 2
fi
# shellcheck source=scripts/development-workflow/tests/lib/pr-review-loop-harness.sh
source "$_prl_harness" "$@"
unset _prl_harness

# These cases run whole programs, so they need the real git and their own gh.
# The harness removes MOCK_BIN, and with it TMP, on exit.
export PATH="$TEST_PR_REVIEW_LOOP_REAL_PATH"
SOURCE_ROOT="$REPO_ROOT"
mkdir "$MOCK_BIN/fd"
TMP="$(CDPATH='' cd -- "$MOCK_BIN/fd" && pwd -P)"

HEAD_A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
HEAD_B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

# --- Synthetic checkout, reviewers and gh -----------------------------------
mkdir -p "$TMP/base/scripts/development-workflow" "$TMP/bin"
cp "$SOURCE_ROOT"/scripts/development-workflow/*.sh "$SOURCE_ROOT"/scripts/development-workflow/*.py \
  "$TMP/base/scripts/development-workflow/"

cat >"$TMP/base/scripts/development-workflow/local-ai-reviewer.sh" <<'STUB'
#!/usr/bin/env bash
# Reports the findings in $FD_DIR/local: "path|line|text" per line; none = clean.
source "$(dirname "$0")/workflow-lib.sh"
echo run >>"$FD_DIR/local-runs"
head="$(cat "$FD_DIR/head")"
context="$(mktemp)"
workflow_collect_review_evidence "$2/$3" 42 "$head" "$context" || exit 2
if [ -e "$FD_DIR/local-escalate" ]; then
  rm -f "$context"
  printf 'RESULT=escalate\nREASON=malformed_output\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\nREVIEWED_HEAD=%s\n' "$head"
  exit 2
fi
count="$(grep -c . "$FD_DIR/local" || true)"
result=clean; [ "$count" -eq 0 ] || result=needs_fixes
printf 'RESULT=%s\nCOMMENT_COUNT=%s\nBLOCKING_COUNT=%s\nSUGGESTION_COUNT=0\nREVIEWED_HEAD=%s\n' \
  "$result" "$count" "$(cat "$FD_DIR/local-count" 2>/dev/null || echo "$count")" "$head"
printf 'EVIDENCE_SNAPSHOT_SHA256=%s\n' "$(jq -r .snapshot_sha256 "$context")"
rm -f "$context"
n=0
while IFS='|' read -r path line text; do
  [ -n "$text" ] || continue
  n=$((n + 1))
  printf 'BLOCKING_%s_PATH=%s\nBLOCKING_%s_LINE=%s\nBLOCKING_%s_BODY=%s\nBLOCKING_%s_ORIGIN=reviewer\n' \
    "$n" "$path" "$n" "$line" "$n" "$text" "$n"
done <"$FD_DIR/local"
[ "$count" -eq 0 ]
STUB

cat >"$TMP/base/scripts/development-workflow/coderabbit-cli-reviewer.sh" <<'STUB'
#!/usr/bin/env bash
echo run >>"$FD_DIR/peer-runs"
head="$(cat "$FD_DIR/head")"
if [ -s "$FD_DIR/peer" ]; then
  printf 'RESULT=needs_fixes\nCOMMENT_COUNT=1\nBLOCKING_COUNT=1\nSUGGESTION_COUNT=0\nREVIEWED_HEAD=%s\n' "$head"
  printf 'BLOCKING_1_PATH=peer.sh\nBLOCKING_1_LINE=1\nBLOCKING_1_BODY=%s\n' "$(cat "$FD_DIR/peer")"
  exit 1
fi
printf 'RESULT=clean\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\nREVIEWED_HEAD=%s\n' "$head"
STUB
chmod +x "$TMP/base/scripts/development-workflow/"*.sh

cat >"$TMP/bin/gh" <<'GH'
#!/usr/bin/env python3
import json, os, re, subprocess, sys

root = os.environ["FD_DIR"]
repo = os.environ["FD_REPO"]
args = sys.argv[1:]
joined = " ".join(args)


def path(name):
    return os.path.join(root, name)


def read(name, default):
    try:
        with open(path(name)) as handle:
            return json.load(handle)
    except FileNotFoundError:
        return default


def write(name, value):
    with open(path(name), "w") as handle:
        json.dump(value, handle)


def option(name):
    return args[args.index(name) + 1] if name in args else None


def done(value):
    text = json.dumps(value)
    if "--slurp" in args:
        text = json.dumps([value])
    if option("--jq"):
        text = subprocess.run(["jq", "-r", option("--jq")], input=text, text=True,
                              capture_output=True, check=True).stdout.rstrip("\n")
    print(text)
    sys.exit(0)


def add_comment(body, login):
    comments = read("comments.json", [])
    number = 1000 + len(read("timeline.json", []))
    stamp = "2026-01-01T%02d:%02d:%02dZ" % (number // 3600 % 24, number // 60 % 60, number % 60)
    comment = {"id": number, "user": {"login": login, "type": "User"}, "created_at": stamp,
               "updated_at": stamp, "html_url": "https://example.test/c/%d" % number, "body": body}
    write("comments.json", comments + [comment])
    write("timeline.json", read("timeline.json", []) + [{"__typename": "IssueComment", "databaseId": number}])
    return comment


with open(path("calls"), "a") as handle:
    handle.write(joined + "\n")
if args[:1] == ["synthetic-comment"]:
    done(add_comment(sys.stdin.read(), args[1]))
if args[:2] == ["pr", "view"]:
    head = open(path("head")).read().strip()
    data = {"headRefOid": head, "headRefName": "fix/1-synthetic", "baseRefName": "develop", "body": read("body.json", "Synthetic."),
            "isDraft": read("draft", True), "labels": [{"name": name} for name in read("labels", [])],
            "headRepositoryOwner": {"login": "acme"}, "headRepository": {"name": repo},
            "isCrossRepository": False, "statusCheckRollup": [], "updatedAt": "2026-01-01T00:00:00Z",
            "state": "OPEN", "number": 42, "files": []}
    done({key: data[key] for key in option("--json").split(",")})
if args[:2] == ["pr", "ready"]:
    write("draft", False)
    sys.exit(0)
if args[:2] == ["pr", "edit"]:
    labels = read("labels", [])
    if option("--add-label"):
        labels = sorted(set(labels) | {option("--add-label")})
    if option("--remove-label"):
        labels = [name for name in labels if name != option("--remove-label")]
    write("labels", labels)
    sys.exit(0)
if args[:1] == ["label"] or args[:2] == ["auth", "status"]:
    sys.exit(0)
if args[:1] == ["api"]:
    if "graphql" in args:
        if "HeadRefForcePushedEvent" in joined:
            if os.path.exists(path("timeline-fail")):
                sys.exit(1)
            nodes = read("timeline.json", [])
            done({"data": {"repository": {"pullRequest": {"timelineItems": {
                "pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": nodes}}}}})
        done({"data": {"repository": {"pullRequest": {"reviewThreads": {
            "pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": []}}}}})
    if "user" in args:
        done({"login": "loop-runner"})
    route = next((a for a in args if a.startswith("repos/")), "").split("?")[0]
    if route == "repos/acme/%s/issues/42/comments" % repo:
        if option("--input"):
            with open(option("--input")) as handle:
                done(add_comment(json.load(handle)["body"], "loop-runner"))
        done(read("comments.json", []))
    match = re.fullmatch(r"repos/acme/[^/]+/issues/comments/(\d+)", route)
    if match:
        done(next(c for c in read("comments.json", []) if c["id"] == int(match.group(1))))
    match = re.fullmatch(r"repos/acme/[^/]+/collaborators/([^/]+)/permission", route)
    if match:
        done({"permission": "read" if os.path.exists(path("read-only-" + match.group(1))) else "write"})
    if route == "repos/acme/%s/pulls/42" % repo:
        done({"changed_files": 1})
    if re.fullmatch(r"repos/acme/[^/]+/(pulls/42/(comments|reviews|files)|issues/42/(timeline|events)|labels/.*)", route):
        done([])
with open(path("unexpected"), "a") as handle:
    handle.write(joined + "\n")
sys.exit(1)
GH
chmod +x "$TMP/bin/gh"

git -C "$TMP/base" -c init.defaultBranch=main init -q
git -C "$TMP/base" symbolic-ref HEAD refs/heads/fix/1-synthetic

# --- Scenario helpers --------------------------------------------------------
check() { # <name> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "PASS $1"
  else echo "FAIL $1: expected [$2], got [$3]"; fi
}
gh_stub() { PATH="$TMP/bin:$PATH" FD_DIR="$FD_DIR" FD_REPO="$FD_REPO" gh "$@"; }
new_case() { # <phase: draft|ready|second>
  FD_DIR="$TMP/case-$scenario"
  # The loop holds one lock per repository and pull request, so each scenario
  # has its own repository name.
  FD_REPO="widgets-$$-$(printf '%s' "$scenario" | tr '_' '-')"
  mkdir -p "$FD_DIR"
  local draft='coderabbit-cli, local-ai-reviewer' ready=''
  case "$1" in
    ready) draft=coderabbit-cli; ready=local-ai-reviewer ;;
    second) draft=local-ai-reviewer; ready=coderabbit-cli ;;
  esac
  cat >"$FD_DIR/config.yaml" <<YAML
schema_version: 2
review:
  on_draft:
    github: [$draft]
  on_ready:
    github: [$ready]
YAML
  cp -R "$TMP/base" "$FD_DIR/repo"
  git -C "$FD_DIR/repo" remote add origin "https://github.com/acme/$FD_REPO.git"
  cp "$FD_DIR/config.yaml" "$FD_DIR/repo/.ai-dev-workflow.yaml"
  : >"$FD_DIR/local"; : >"$FD_DIR/peer"; : >"$FD_DIR/local-runs"; : >"$FD_DIR/peer-runs"
  set_head "$HEAD_A"
}
set_head() {
  printf '%s\n' "$1" >"$FD_DIR/head"
  [ -e "$FD_DIR/timeline.json" ] || echo '[]' >"$FD_DIR/timeline.json"
  jq -c --arg oid "$1" '. + [{__typename:"PullRequestCommit",commit:{oid:$oid}}]' \
    "$FD_DIR/timeline.json" >"$FD_DIR/timeline.new"
  mv "$FD_DIR/timeline.new" "$FD_DIR/timeline.json"
}
findings() { printf '%s\n' "$@" >"$FD_DIR/local"; }
# run_loop [VAR=value...] [-- loop options...]: output in $out, exit in $status.
run_loop() {
  local variables=()
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do variables+=("$1"); shift; done
  [ "$#" -eq 0 ] || shift
  status=0
  out="$(cd "$FD_DIR/repo" && env -u GH_REPO -u WORKFLOW_TARGET_GITHUB_REPO -u AI_DEV_WORKFLOW_CONFIG_FILE \
    -u PR_REVIEW_LOOP_DISABLE_STAGE_SKIP -u PR_REVIEW_LOOP_RUN_ID \
    PATH="$TMP/bin:$PATH" FD_DIR="$FD_DIR" FD_REPO="$FD_REPO" GIT_ALLOW_PROTOCOL=none TMPDIR="$FD_DIR" \
    POST_CLEAN_SETTLE_WINDOW=0 POST_CLEAN_SETTLE_QUIET=0 PR_REVIEW_LOOP_POLICY_DISPATCH=0 \
    ${variables[@]+"${variables[@]}"} \
    bash scripts/development-workflow/pr-review-loop.sh 42 --branch fix/1-synthetic "$@" 2>>"$FD_DIR/stderr")" || status=$?
  printf '%s\n--- exit %s\n' "$out" "$status" >>"$FD_DIR/stdout"
}
final() { printf '%s\n' "$out" | awk -F= -v key="$1" '$1 == key {sub(/^[^=]*=/, ""); value = $0} END {print value}'; }
runs() { wc -l <"$FD_DIR/$1-runs" | tr -d ' '; }
summary() { jq -r '[.[] | select(.body | contains("Automated Reviewer Loop Summary"))] | last | .body' "$FD_DIR/comments.json"; }
ledger() { # <jq filter over the latest ledger payload>
  summary | awk 'in_json && /^```/ {exit} in_json {print} /^```json$/ {in_json=1}' | jq -r "$1"
}
record() { ledger "[.entries[-1].platform_results[] | select(.platform == \"local-ai-reviewer\")] | last | $1"; }
finding_id() { record ".blocking_findings.items[$1].id"; }
defer() { # <finding id> [head]: posts a synthetic maintainer marker; prints its id
  printf '<!-- reviewer-finding-deferral:v1 %s -->\nSynthetic.\n' "$(jq -cn --arg finding "$1" --arg head "${2:-$HEAD_A}" \
    '{platform:"local-ai-reviewer",head:$head,finding:$finding,follow_up:"#7",reason:"Tracked separately"}')" |
    gh_stub synthetic-comment maintainer --jq .id
}
override() { # [author]
  printf '<!-- reviewer-loop-human-override:v1 %s -->\n' "$(jq -cn --arg head "$HEAD_A" \
    '{platform:"local-ai-reviewer",head:$head,reason:"Synthetic override"}')" |
    gh_stub synthetic-comment "${1:-maintainer}" >/dev/null
}
remove_comment() {
  jq -c --argjson id "$1" 'map(select(.id != $id))' "$FD_DIR/comments.json" >"$FD_DIR/comments.new"
  mv "$FD_DIR/comments.new" "$FD_DIR/comments.json"
}

# expect <name> <result> <local runs so far> <findings that still block> <deferrals applied>
expect() {
  check "$1" "$2 runs=$3 blocking=$4 deferred=$5" \
    "$(final RESULT) runs=$(runs local) blocking=$(final BLOCKING_COUNT) deferred=$(record '.finding_deferrals // [] | length')"
}
# The completion guard of pr-policy.yml, run on the comment the loop wrote.
guard() {
  sed -n '/^ *summarize_reviewer_loop_result() {$/,/^          }$/p' "$SOURCE_ROOT/.github/workflows/pr-policy.yml" >"$FD_DIR/guard.sh"
  # shellcheck disable=SC2034 # Read by the sourced guard function.
  (LATEST_SUMMARY_BODY="$(summary)"; HEAD_SHA="$HEAD_A"
    # shellcheck source=/dev/null
    source "$FD_DIR/guard.sh"; summarize_reviewer_loop_result
    printf '%s %s\n' "$LATEST_SUMMARY_RESULT" "$LATEST_SUMMARY_HEAD_MATCHES")
}
section() { summary | grep -cF "$1" || true; }
two_findings() { findings 'a.sh|3|First problem' 'b.sh|4|Second problem'; }

# --- Scenarios ---------------------------------------------------------------
# Reuse, partial cover and withdrawal where the reviewer is a draft reviewer.
scenario_flow_draft() {
  local first second f1 f2
  new_case draft; two_findings
  run_loop; expect draft_verdict needs_fixes 1 2 0
  f1="$(finding_id 0)"; f2="$(finding_id 1)"
  first="$(defer "$f1")"
  run_loop; expect draft_partial_reviews_again needs_fixes 2 1 1
  check draft_partial_keeps_full_verdict 2 "$(record '.blocking_findings.items | length')"
  second="$(defer "$f2")"
  run_loop; expect draft_full_reuses clean 2 0 2
  check draft_full_exit 0 "$status"
  check draft_full_record finding_deferral "$(record .raw_reason)"
  run_loop; expect draft_full_again clean 2 0 2
  check draft_full_never_stage_skipped "" "$(final STAGE_SKIPPED_PLATFORMS | grep -o local-ai-reviewer || true)"
  remove_comment "$second"
  run_loop; expect draft_withdrawn_blocks needs_fixes 2 1 1
  check draft_withdrawn_is_replay true "$(ledger '.entries[-1].deferral_replay')"
  check draft_withdrawn_names_finding "Second problem" "$(final PLATFORM_2_BLOCKING_1_BODY)"
  # Added while the other one is removed: the record keeps every finding.
  defer "$f2" >/dev/null; remove_comment "$first"
  run_loop; expect draft_swapped_deferrals needs_fixes 2 1 1
  check draft_swapped_blocks_first "First problem" "$(final PLATFORM_2_BLOCKING_1_BODY)"
  check draft_no_unexpected_calls "" "$(cat "$FD_DIR/unexpected" 2>/dev/null || true)"
}
# The same with the reviewer in the ready phase: the second local pass decides.
scenario_flow_ready() {
  new_case ready; two_findings
  run_loop; expect ready_verdict needs_fixes 1 2 0
  run_loop; expect ready_no_deferral_refused escalate 1 0 0
  check ready_no_deferral_reason failed_for_head "$(final REASON)"
}
scenario_flow_ready_deferred() {
  local first second
  new_case ready; two_findings
  run_loop PR_REVIEW_LOOP_RUN_ID=one
  first="$(defer "$(finding_id 0)")"; second="$(finding_id 1)"
  # Both limits are reached: a replay neither escalates nor is counted.
  run_loop PR_REVIEW_LOOP_RUN_ID=one PR_REVIEW_LOOP_MAX_CYCLES=1
  expect ready_partial_replay_at_run_cap needs_fixes 1 1 1
  check ready_partial_exit 1 "$status"
  check ready_partial_counts "1 1" "$(final CYCLE_COUNT) $(final TOTAL_CYCLE_COUNT)"
  run_loop PR_REVIEW_LOOP_RUN_ID=one PR_REVIEW_LOOP_MAX_TOTAL_CYCLES=1
  expect ready_partial_replay_at_total_cap needs_fixes 1 1 1
  check ready_partial_counts_unchanged "1 1" "$(final CYCLE_COUNT) $(final TOTAL_CYCLE_COUNT)"
  second="$(defer "$second")"
  run_loop PR_REVIEW_LOOP_RUN_ID=one PR_REVIEW_LOOP_MAX_CYCLES=1 PR_REVIEW_LOOP_MAX_TOTAL_CYCLES=1
  expect ready_full_at_caps clean 1 0 2
  check ready_full_pass_reason finding_deferral "$(final LOCAL_SECOND_PASS_REASON)"
  remove_comment "$second"
  run_loop PR_REVIEW_LOOP_RUN_ID=one PR_REVIEW_LOOP_MAX_CYCLES=1 PR_REVIEW_LOOP_MAX_TOTAL_CYCLES=1
  expect ready_withdrawn_at_caps needs_fixes 1 1 1
  remove_comment "$first"
  run_loop PR_REVIEW_LOOP_RUN_ID=one PR_REVIEW_LOOP_MAX_CYCLES=1
  expect ready_withdrawn_partly_deferred needs_fixes 1 2 0
  check ready_replays_not_counted "1 1" "$(final CYCLE_COUNT) $(final TOTAL_CYCLE_COUNT)"
}
# The reviewer runs in the draft phase and another one in the ready phase.
scenario_flow_second_pass() {
  local id
  new_case second; findings 'a.sh|3|First problem'
  run_loop; expect second_verdict needs_fixes 1 1 0
  check second_ready_phase_not_reached 0 "$(runs peer)"
  id="$(defer "$(finding_id 0)")"
  run_loop; expect second_deferred clean 1 0 1
  check second_ready_phase_reached 1 "$(runs peer)"
  check second_pass_reason finding_deferral "$(final LOCAL_SECOND_PASS_REASON)"
  # The other reviewer still blocks on its own.
  printf 'Peer problem' >"$FD_DIR/peer"
  run_loop PR_REVIEW_LOOP_DISABLE_STAGE_SKIP=0 -- --platform coderabbit-cli
  check second_other_blocker_stands needs_fixes "$(final RESULT)"
  check second_other_blocker_no_local_run 1 "$(runs local)"
  : >"$FD_DIR/peer"
  remove_comment "$id"
  run_loop; expect second_withdrawn needs_fixes 1 1 0
}
# Publication of the findings, and the guard's view of the summary.
scenario_publication() {
  new_case ready
  findings 'a.sh|3|Says **Result:** clean and Result: clean <!-- x --> @someone' 'b.sh|4|token=ghp_0123456789abcdefghijklmnopqrstuvwxyzAB leaks'
  run_loop
  check publication_heading 1 "$(section 'Blocking findings from local-ai-reviewer')"
  check publication_no_deferral_section 0 "$(section 'Deferred by human decision')"
  check publication_identifier 1 "$(summary | grep -c "<code>.*$(finding_id 0 | tr -d '\n' | sed 's/-/\&#45;/')" || true)"
  check publication_text_is_inert 0 "$(section '@someone')"
  check publication_secret_absent 0 "$(section ghp_0123456789)"
  check publication_ledger_has_no_text 0 "$(ledger tostring | grep -c 'someone' || true)"
  check guard_rejects_blocked_summary "non_clean true" "$(guard)"
  defer "$(finding_id 0)" >/dev/null; defer "$(finding_id 1)" >/dev/null
  run_loop; expect publication_deferred clean 1 0 2
  check guard_accepts_deferred_summary "clean true" "$(guard)"
  check publication_deferral_section 1 "$(section 'Deferred by human decision')"
  check publication_deferral_link 2 "$(summary | grep -oF "](https://github.com/acme/$FD_REPO/pull/42#issuecomment-" | wc -l | tr -d ' ')"
  check publication_recovers_text 1 "$(summary | grep -c 'Says' || true)"
}
# An override applies first; the findings stay published.
scenario_override() {
  new_case ready; two_findings
  run_loop PR_REVIEW_LOOP_RUN_ID=one
  defer "$(finding_id 0)" >/dev/null; defer "$(finding_id 1)" >/dev/null
  override
  run_loop PR_REVIEW_LOOP_RUN_ID=one
  check override_applies_before_deferrals "clean 1 human_override" "$(final RESULT) $(runs local) $(record .raw_reason)"
  run_loop PR_REVIEW_LOOP_RUN_ID=one PR_REVIEW_LOOP_MAX_CYCLES=1 PR_REVIEW_LOOP_MAX_TOTAL_CYCLES=1 -- --platform local-ai-reviewer
  check override_fresh_request_at_cap "clean 1 human_override" "$(final RESULT) $(runs local) $(record .raw_reason)"
  check override_not_promoted "" "$(final LOCAL_REVIEW_RETRY_HEAD)"
  check override_publishes_findings 1 "$(section 'Blocking findings from local-ai-reviewer')"
  check override_hides_deferrals 0 "$(section 'Deferred by human decision')"
}
# An override that becomes valid after the verdict changes no evidence, so the
# deferrals would decide the verdict: only the override keeps the request from
# being promoted to a retry, which a cap would refuse.
scenario_override_not_promoted() {
  new_case ready; two_findings
  : >"$FD_DIR/read-only-second"
  override second
  run_loop PR_REVIEW_LOOP_RUN_ID=one; expect promotion_verdict needs_fixes 1 2 0
  defer "$(finding_id 0)" >/dev/null; defer "$(finding_id 1)" >/dev/null
  rm "$FD_DIR/read-only-second"
  run_loop PR_REVIEW_LOOP_RUN_ID=one PR_REVIEW_LOOP_MAX_CYCLES=1 PR_REVIEW_LOOP_MAX_TOTAL_CYCLES=1 -- --platform local-ai-reviewer
  check override_wins_over_promotion "clean 1 human_override" "$(final RESULT) $(runs local) $(record .raw_reason)"
  check override_reserves_nothing "" "$(final LOCAL_REVIEW_RETRY_HEAD)"
}
# predicted_finding: the identifier of the finding "a.sh|3|First problem".
predicted_finding() {
  printf 'BLOCKING_COUNT=1\nBLOCKING_1_PATH=a.sh\nBLOCKING_1_LINE=3\nBLOCKING_1_BODY=First problem\nBLOCKING_1_ORIGIN=reviewer\n' |
    python3 "$SOURCE_ROOT/scripts/development-workflow/local-finding-deferral.py" build | jq -r '.findings[0].id'
}
# A deferral posted before the first verdict, then a request for a new review.
scenario_deferral_first() {
  new_case ready; findings 'a.sh|3|First problem'
  defer "$(predicted_finding)" >/dev/null
  run_loop PR_REVIEW_LOOP_RUN_ID=one; expect first_deferral_applies clean 1 0 1
  run_loop PR_REVIEW_LOOP_RUN_ID=one -- --platform local-ai-reviewer
  expect first_fresh_request_runs clean 2 0 1
  check first_fresh_request_reserved "$HEAD_A" "$(final LOCAL_REVIEW_RETRY_HEAD)"
  run_loop PR_REVIEW_LOOP_RUN_ID=one PR_REVIEW_LOOP_MAX_CYCLES=1 -- --platform local-ai-reviewer
  check first_fresh_request_refused_at_cap "escalate 2" "$(final RESULT) $(runs local)"
}
# With no reviewed needs_fixes round on the head, a counted replay shows. The
# replay leaves an ordinary failed verdict, which the loop refuses as it does
# without deferrals.
scenario_replay_counts() {
  local id finding
  new_case ready; findings 'a.sh|3|First problem'
  finding="$(predicted_finding)"
  id="$(defer "$finding")"
  run_loop PR_REVIEW_LOOP_RUN_ID=one; expect counts_deferral_applies clean 1 0 1
  remove_comment "$id"
  run_loop PR_REVIEW_LOOP_RUN_ID=one; expect counts_withdrawn_blocks needs_fixes 1 1 0
  run_loop PR_REVIEW_LOOP_RUN_ID=one
  check counts_then_existing_refusal "escalate failed_for_head 1" "$(final RESULT) $(final REASON) $(runs local)"
  check replays_not_counted "0 0" "$(final CYCLE_COUNT) $(final TOTAL_CYCLE_COUNT)"
  defer "$finding" >/dev/null
  run_loop PR_REVIEW_LOOP_RUN_ID=one; expect counts_deferred_again clean 1 0 1
}
# The same refusal for a failed verdict that never had a deferral.
scenario_ordinary_refusal() {
  new_case ready; findings 'a.sh|3|First problem'
  run_loop PR_REVIEW_LOOP_RUN_ID=one; expect ordinary_verdict needs_fixes 1 1 0
  run_loop PR_REVIEW_LOOP_RUN_ID=one
  check ordinary_refusal "escalate failed_for_head 1" "$(final RESULT) $(final REASON) $(runs local)"
}
# An older attempt without a verdict does not block a fresh request.
scenario_fresh_after_escalate() {
  new_case draft; findings 'a.sh|3|First problem'
  : >"$FD_DIR/local-escalate"
  run_loop; check older_attempt_escalates escalate "$(final RESULT)"
  rm "$FD_DIR/local-escalate"
  run_loop; expect older_attempt_then_verdict needs_fixes 2 1 0
  defer "$(finding_id 0)" >/dev/null
  run_loop; expect older_attempt_deferred clean 2 0 1
  : >"$FD_DIR/local"
  run_loop -- --platform local-ai-reviewer
  expect older_attempt_fresh_request clean 3 0 0
  check older_attempt_no_findings_left null "$(record .blocking_findings)"
}
# Small findings: deferring one must not let the other one through.
scenario_small_findings() {
  new_case ready
  findings 'docs/a.md|3|First typo' 'docs/b.md|4|Second typo'
  run_loop; expect small_verdict needs_fixes 1 2 0
  check small_findings_round 1 "$(final SMALL_FINDINGS_ONLY)"
  defer "$(finding_id 0)" >/dev/null
  run_loop; expect small_replay_still_blocks needs_fixes 1 1 1
  check small_replay_is_no_round "0 0" "$(final SMALL_FINDINGS_ONLY) $(final SMALL_FINDINGS_STOP)"
  run_loop; expect small_replay_again_blocks needs_fixes 1 1 1
}
# Another head, changed evidence, unreadable timeline and a wrong count.
scenario_not_applied_head() {
  new_case draft; findings 'a.sh|3|First problem'
  run_loop; defer "$(finding_id 0)" >/dev/null
  set_head "$HEAD_B"
  run_loop; expect other_head_not_deferred needs_fixes 2 1 0
  set_head "$HEAD_A"
  run_loop; expect returned_head_needs_new_deferral needs_fixes 3 1 0
}
scenario_not_applied_evidence() {
  new_case ready; findings 'a.sh|3|First problem'
  run_loop; defer "$(finding_id 0)" >/dev/null
  run_loop; expect evidence_deferred clean 1 0 1
  : >"$FD_DIR/timeline-fail"
  run_loop; check unreadable_deferrals_block "0" "$([ "$(final RESULT)" = clean ] && echo 1 || echo 0)"
  rm "$FD_DIR/timeline-fail"
  run_loop; expect readable_again clean "$(runs local)" 0 1
  # The fully deferred verdict reviewed another description: review it again.
  local before; before="$(runs local)"
  echo '"Another description."' >"$FD_DIR/body.json"
  run_loop; expect evidence_description_edited clean "$((before + 1))" 0 1
}
scenario_not_applied_count() {
  new_case ready; two_findings; echo 3 >"$FD_DIR/local-count"
  run_loop; defer "$(finding_id 0)" >/dev/null; defer "$(finding_id 1)" >/dev/null
  run_loop
  check count_mismatch_not_deferred "escalate failed_for_head 1" "$(final RESULT) $(final REASON) $(runs local)"
}
# Rules that no configuration reaches through one whole run.
scenario_functions() {
  set +e
  local payload verdict peer own
  own='{"platform":"local-ai-reviewer","result":"needs_fixes","raw_result":"needs_fixes"}'
  peer='{"platform":"pr-agent","result":"needs_fixes","raw_result":"needs_fixes"}'
  # shellcheck disable=SC2034 # Read by the sourced loop functions.
  reviewer_loop_local_replay=1 reviewer_loop_local_ran=0
  platform_result_records=("$own")
  check replay_alone_is_exempt yes "$(reviewer_loop_deferral_replay_only needs_fixes && echo yes || echo no)"
  # shellcheck disable=SC2034 # Read by the sourced loop functions.
  platform_result_records=("$own" "$peer")
  check replay_with_other_blocker_is_capped no "$(reviewer_loop_deferral_replay_only needs_fixes && echo yes || echo no)"
  # A deferred clean did report its finding: PR-Agent verification must not
  # read it as a verdict without findings.
  payload="$(jq -cn --arg head "$HEAD_A" '{schema:"reviewer_loop_history.v1",entries:[{iteration:1,
    reviewed_heads:[{platform:"local-ai-reviewer",reviewed_head:$head}],
    platform_results:[{platform:"local-ai-reviewer",result:"clean",raw_reason:"finding_deferral",
      blocking_findings:{reported:1,listed:1,items:[{id:"lf-1111111111111111",deferrable:true,why:""}]},
      finding_deferrals:[{finding:"lf-1111111111111111",author:"maintainer",reason:"r",follow_up:"#7",comment_id:5}]}]}]}')"
  verdict="$(reviewer_loop_local_latest_verdict "$payload" local-ai-reviewer)"
  check deferred_clean_is_marked true "$(printf '%s' "$verdict" | jq -r .deferral_dependent)"
  check deferred_clean_reads_as_reported "$(reviewer_loop_local_evidence_state \
    "$(printf '%s' "$verdict" | jq -c '.outcome = "needs_fixes" | del(.deferral_dependent)')" "$HEAD_A")" \
    "$(reviewer_loop_local_evidence_state "$verdict" "$HEAD_A")"
  # Applied deferrals whose record did not arrive are not applied.
  # shellcheck disable=SC2034 # Read by the sourced loop functions.
  reviewer_loop_deferral_file="$FD_TMP"
  : >"$FD_TMP"
  reviewer_loop_take_local_findings $'RESULT=clean\nREASON=finding_deferral\nFINDING_DEFERRAL_COUNT=1\nBLOCKING_COUNT=0' 0 2>/dev/null
  # shellcheck disable=SC2154 # Set by the sourced production function.
  check lost_record_blocks "needs_fixes finding_deferral_unavailable 1" \
    "$(kv_value RESULT "$platform_output") $(kv_value REASON "$platform_output") $platform_status"
}

# --- Runner ------------------------------------------------------------------
FD_TMP="$TMP/transport"
scenarios=()
run_scenario() {
  scenario="$1"
  if ! ("scenario_$scenario") >"$TMP/result-$scenario" 2>"$TMP/error-$scenario"; then
    printf 'FAIL %s: the scenario stopped early\n' "$scenario" >>"$TMP/result-$scenario"
  fi
}
# Each scenario has its own checkout and lock, so four run at a time.
start() {
  while [ "$(jobs -r | wc -l)" -ge "${FD_JOBS:-4}" ]; do sleep 0.2; done
  scenarios+=("$1")
  run_scenario "$1" &
}

echo "=== Area 2344: flow_ready_deferred ==="
start flow_ready_deferred
echo "=== Area 2344: flow_draft ==="
start flow_draft
echo "=== Area 2344: publication ==="
start publication
echo "=== Area 2344: flow_second_pass ==="
start flow_second_pass
echo "=== Area 2344: deferral_first ==="
start deferral_first
echo "=== Area 2344: replay_counts ==="
start replay_counts
echo "=== Area 2344: ordinary_refusal ==="
start ordinary_refusal
echo "=== Area 2344: override_not_promoted ==="
start override_not_promoted
echo "=== Area 2344: fresh_after_escalate ==="
start fresh_after_escalate
echo "=== Area 2344: not_applied_head ==="
start not_applied_head
echo "=== Area 2344: not_applied_evidence ==="
start not_applied_evidence
echo "=== Area 2344: small_findings ==="
start small_findings
echo "=== Area 2344: override ==="
start override
echo "=== Area 2344: flow_ready ==="
start flow_ready
echo "=== Area 2344: not_applied_count ==="
start not_applied_count
echo "=== Area 2344: functions ==="
start functions

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
wait
for name in ${scenarios[@]+"${scenarios[@]}"}; do
  echo "--- $name"
  cat "$TMP/result-$name"
  if grep -q '^FAIL' "$TMP/result-$name"; then
    tail -20 "$TMP/error-$name" >&2
    [ ! -f "$TMP/case-$name/stderr" ] || tail -20 "$TMP/case-$name/stderr" >&2
  fi
done
passed="$(cat "$TMP"/result-* | grep -c '^PASS' || true)"
failed="$(cat "$TMP"/result-* | grep -c '^FAIL' || true)"
echo "Tests: $passed passed, $failed failed"
[ "$failed" -eq 0 ] && [ "$passed" -gt 0 ]
