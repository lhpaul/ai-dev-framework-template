#!/usr/bin/env bash
# test-feat-branch-prefix-consumers.sh - feat/ behaves like feature/ on existing
# branches at every consumer, and a new feat/ name is rejected (#2146).
#
# covers: scripts/development-workflow/run-item-scope-resolver.sh
# covers: scripts/development-workflow/run-work-router.sh
# covers: scripts/development-workflow/run-nested-artifact-guard.sh
# covers: scripts/development-workflow/validate-branch-reuse.sh
# covers: scripts/development-workflow/validate-workflow-branch-name.sh
# covers: scripts/development-workflow/discover-workflow-state.sh
# covers: scripts/development-workflow/workflow-lib.sh
# covers: scripts/development-workflow/workflow-next-action.sh
# covers: scripts/development-workflow/post-merge-qa-scope.sh
# covers: scripts/development-workflow/validate-closing-keyword-scope.sh
# covers: scripts/development-workflow/workflow-batch-plan.sh
# covers: scripts/development-workflow/workflow-portfolio-scan.py
# covers: scripts/development-workflow/pr-review-loop.sh
# covers: scripts/development-workflow/check-tracker-merge-mapping.sh
# covers: scripts/lint/workflow-shell-guard-lint.py
# covers: .github/workflows/pr-policy.yml
# covers: .github/workflows/closing-keyword-scope.yml
# covers: .github/workflows/update-tracker-on-merge.yml
#
# FEAT_PREFIX_SOURCE_ROOT points the same cases at another checkout, to prove
# that they fail without the change.

set -uo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
ROOT="${FEAT_PREFIX_SOURCE_ROOT:-$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)}"
S="$ROOT/scripts/development-workflow"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
PASS_COUNT=0
FAIL_COUNT=0

check() {
  local name="$1" expected="$2" actual="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'PASS: %s\n' "$name"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    printf "FAIL: %s - expected '%s', got '%s'\n" "$name" "$expected" "$actual"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

# Print the source of one top-level shell function.
fn() { sed -n "/^$2() {/,/^}/p" "$1"; }

# Disposable repository with a local bare origin. The base branch is "trunk";
# extra arguments are branches that exist locally and on the origin.
make_repo() {
  local repo="$TMP_ROOT/$1/repo" origin="$TMP_ROOT/$1/origin.git" branch
  shift
  mkdir -p "${repo%/repo}"
  git init -q --bare "$origin"
  git init -q -b trunk "$repo"
  git -C "$repo" config user.email test@example.com
  git -C "$repo" config user.name Test
  git -C "$repo" commit -q --allow-empty -m initial
  git -C "$repo" remote add origin "$origin"
  git -C "$repo" push -q -u origin trunk
  for branch in "$@"; do
    git -C "$repo" branch "$branch"
    git -C "$repo" push -q origin "$branch"
  done
  printf '%s\n' "$repo"
}

# gh stub: every PR list returns the given head, as JSON or as a count.
mkdir -p "$TMP_ROOT/bin"
cat > "$TMP_ROOT/bin/gh" <<'GH'
#!/usr/bin/env bash
head=""
while [ "$#" -gt 0 ]; do [ "$1" = "--head" ] && head="$2"; shift; done
if [ -n "$head" ]; then
  [ "$head" = "$STUB_HEAD" ] && echo 1 || echo 0
else
  printf '[{"number":7,"headRefName":"%s","labels":[]}]\n' "$STUB_HEAD"
fi
GH
chmod +x "$TMP_ROOT/bin/gh"

repo="$(make_repo consumers feat/42-thing)"
export STUB_HEAD=feat/42-thing

out="$(eval "$(fn "$S/run-item-scope-resolver.sh" issue_from_branch)"; issue_from_branch feat/42-thing; issue_from_branch feat/ENG-43-thing)"
check "scope resolver: issue from feat/ branch" "42 43" "$(echo $out)"
out="$(cd "$repo" && eval "$(fn "$S/run-item-scope-resolver.sh" resolve_token_kind)"; tracker_provider() { echo github_projects; }; is_positive_int() { [[ "$1" =~ ^[0-9]+$ ]]; }; resolve_token_kind feat/42-thing)"
check "scope resolver: feat/ target is a branch" "branch" "$out"
out="$(cd "$repo" && eval "$(fn "$S/run-work-router.sh" resolve_token)"; tracker_provider() { echo github_projects; }; is_linear_identifier() { return 1; }; is_positive_int() { [[ "$1" =~ ^[0-9]+$ ]]; }; resolve_token feat/42-thing >/dev/null 2>&1; echo "${RESOLVED_KIND:-}")"
check "work router: feat/ token is a branch" "branch" "$out"

# The guard also lists open PRs; answer "none" so the case needs no network.
mkdir -p "$TMP_ROOT/nopr"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$TMP_ROOT/nopr/gh"
chmod +x "$TMP_ROOT/nopr/gh"
guard() { PATH="$TMP_ROOT/nopr:$PATH" "$S/run-nested-artifact-guard.sh" --mode pre-create --issue 42 --repo-root "$repo" --approved-base trunk --expected-branch "$1" 2>&1; }
out="$(guard feature/42-thing)"
check "nested guard: existing feat/ branch is a duplicate" "RESULT=blocked_duplicate" "$(grep -m1 '^RESULT=' <<< "$out")"
out="$(guard feat/42-thing)"
check "nested guard: existing feat/ expected branch is accepted" "RESULT=clean" "$(grep -m1 '^RESULT=' <<< "$out")"
out="$(guard feat/42-new)"; status=$?
check "nested guard: new feat/ name is rejected" "2 1" "$status $(grep -c 'new workflow branches use feature/' <<< "$out")"
git -C "$repo" branch -q -D feat/42-thing
out="$(guard feat/42-thing)"
check "nested guard: branch that exists only on the remote is accepted" "RESULT=clean" "$(grep -m1 '^RESULT=' <<< "$out")"
git -C "$repo" remote set-url origin "$TMP_ROOT/missing.git"
out="$(guard feat/42-new)"
check "nested guard: failed ref read is not reported as absent" "SCAN=expected_branch_existence" "$(grep -m1 '^SCAN=' <<< "$out")"
git -C "$repo" remote set-url origin "$TMP_ROOT/consumers/origin.git"
git -C "$repo" branch -q feat/42-thing

reuse() { "$S/validate-branch-reuse.sh" --issue 42 --branch "$1" --approved-base trunk --repo-root "$repo" 2>&1; }
out="$(reuse feat/42-thing)"
check "branch reuse: existing feat/ branch is compatible" "RESULT=compatible" "$(grep -m1 '^RESULT=' <<< "$out")"
out="$(reuse feat/42-new)"; status=$?
check "branch reuse: new feat/ name is rejected" "2 1" "$status $(grep -c 'new workflow branches use feature/' <<< "$out")"
git -C "$repo" push -q origin trunk:refs/heads/feat/42-unfetched
git -C "$repo" update-ref -d refs/remotes/origin/feat/42-unfetched
out="$(reuse feat/42-unfetched)"
check "branch reuse: unfetched remote feat/ branch is not rejected as new" "RESULT=verification_blocked" "$(grep -m1 '^RESULT=' <<< "$out")"
git -C "$repo" push -q origin --delete feat/42-unfetched
# Fetched once, then gone from the remote: the stale tracking ref proves nothing.
git -C "$repo" push -q origin trunk:refs/heads/feat/42-stale
git -C "$repo" fetch -q origin
out="$(reuse feat/42-stale)"
check "branch reuse: remote-only feat/ branch that was fetched is compatible" "RESULT=compatible" "$(grep -m1 '^RESULT=' <<< "$out")"
git -C "$TMP_ROOT/consumers/origin.git" update-ref -d refs/heads/feat/42-stale
out="$(reuse feat/42-stale)"; status=$?
check "branch reuse: stale tracking ref of a deleted feat/ branch is rejected as new" "2 1" "$status $(grep -c 'new workflow branches use feature/' <<< "$out")"
git -C "$repo" update-ref -d refs/remotes/origin/feat/42-stale
mkdir -p "$TMP_ROOT/badgit"
printf '#!/usr/bin/env bash\ncase "$*" in *show-ref*) exit 128 ;; esac\nexec %s "$@"\n' "$(command -v git)" > "$TMP_ROOT/badgit/git"
chmod +x "$TMP_ROOT/badgit/git"
out="$(PATH="$TMP_ROOT/badgit:$PATH" reuse feat/42-new)"
check "branch reuse: failed ref read is verification_blocked" "RESULT=verification_blocked" "$(grep -m1 '^RESULT=' <<< "$out")"

validate() { "$S/validate-workflow-branch-name.sh" "$@" >/dev/null 2>&1; echo $?; }
check "validator: new feat/ name exits 2" "2" "$(validate feat/42-thing)"
check "validator: --existing accepts feat/" "0" "$(validate --existing feat/42-thing)"
check "validator: --existing keeps the slug rules" "2" "$(validate --existing feat/42-Bad_Slug)"
check "validator: unknown prefix still rejected" "2" "$(validate --existing chore/42-thing)"

out="$("$S/discover-workflow-state.sh" --repo-root "$repo" 2>/dev/null | sed -n '/== workflow branches ==/,$p' | grep -c 'feat/42-thing')"
check "discover state: feat/ branch is listed" "yes" "$([ "$out" -gt 0 ] && echo yes || echo no)"

lib() { (cd "$repo" && PATH="$TMP_ROOT/bin:$PATH" bash -c 'source "$1/workflow-lib.sh"; shift; "$@"' _ "$S" "$@"); }
check "evidence: feat/ ref is present" "present" "$(lib workflow_branch_ref_evidence 42)"
check "evidence: feat/ PR head in scope JSON is present" "present" "$(lib workflow_branch_pr_evidence_from_json 42 '{"open":[{"headRefName":"feat/42-thing"}]}')"
check "evidence: feat/ PR head from gh is present" "present" "$(lib workflow_gh_pr_evidence 42 open)"

mkdir -p "$repo/docs/specs/developments/20260101000000_widget"
touch "$repo/docs/specs/developments/20260101000000_widget/1_widget_specs.md" \
  "$repo/docs/specs/developments/20260101000000_widget/2_widget_implementation-plan.md"
next() {
  WORKFLOW_SKIP_FETCH=1 PATH="$TMP_ROOT/bin:$PATH" "$S/workflow-next-action.sh" --repo-root "$repo" \
    --development "$repo/docs/specs/developments/20260101000000_widget" 2>/dev/null | grep -m1 '^NEXT_ACTION='
}
absent="$(STUB_HEAD=none next)"
git -C "$repo" branch -q feat/widget && git -C "$repo" push -q origin feat/widget && git -C "$repo" fetch -q origin
live="$(STUB_HEAD=none next)"
git -C "$repo" push -q origin --delete feat/widget && git -C "$repo" branch -q -D feat/widget
merged="$(STUB_HEAD=feat/widget next)"
merged_issue="$(STUB_HEAD=feat/43-widget next)"
check "next action: live feat/ branch is not offered for implementation" "different" "$([ "$live" != "$absent" ] && echo different || echo same)"
check "next action: merged feat/<slug> head is found" "different" "$([ "$merged" != "$absent" ] && echo different || echo same)"
check "next action: merged feat/<issue>-<slug> head is found" "different" "$([ "$merged_issue" != "$absent" ] && echo different || echo same)"

printf '[{"number":42}]' > "$TMP_ROOT/issues.json"
printf '[{"headRefName":"feat/42-thing","title":"t","body":""}]' > "$TMP_ROOT/prs.json"
eval "$(fn "$S/post-merge-qa-scope.sh" filter_issues_referenced_by_merged_prs)"
eval "$(fn "$S/post-merge-qa-scope.sh" filter_merged_prs_for_issues)"
filter_issues_referenced_by_merged_prs "$TMP_ROOT/issues.json" "$TMP_ROOT/prs.json" "$TMP_ROOT/o1.json"
filter_merged_prs_for_issues "$TMP_ROOT/prs.json" "$TMP_ROOT/issues.json" "$TMP_ROOT/o2.json"
check "QA scope: issue of a merged feat/ PR is kept" "1" "$(jq length "$TMP_ROOT/o1.json")"
check "QA scope: merged feat/ PR is kept" "1" "$(jq length "$TMP_ROOT/o2.json")"

out="$(eval "$(grep -E '^(IMPLEMENTATION_BRANCH_PREFIXES|BRANCH_OWNS_ISSUE_PATTERN_PREFIX)=' "$S/validate-closing-keyword-scope.sh")"
  eval "$(fn "$S/validate-closing-keyword-scope.sh" is_implementation_branch)"
  eval "$(fn "$S/validate-closing-keyword-scope.sh" branch_owns_issue)"
  is_implementation_branch feat/42-thing && printf 'impl '; branch_owns_issue feat/42-thing 42 && printf 'owns')"
check "closing keywords: feat/ is checked and owns its issue" "impl owns" "$out"

batch_lookup() {
  eval "$(fn "$S/workflow-batch-plan.sh" open_implementation_pr_metadata)"
  eval "$(fn "$S/workflow-batch-plan.sh" ere_escape)"
  print_kv() { printf '%s=%s\n' "$1" "$2"; }
  gh_available() { return 0; }
  PATH="$TMP_ROOT/bin:$PATH" open_implementation_pr_metadata 42 "$1" ""
}
check "batch plan: feat/<slug> PR is found" "PR_NUMBER=7" "$(STUB_HEAD=feat/thing batch_lookup thing | grep -m1 '^PR_NUMBER=')"
check "batch plan: feat/<issue>-<slug> PR is found" "PR_NUMBER=7" "$(batch_lookup thing | grep -m1 '^PR_NUMBER=')"

out="$(python3 -I - "$S/workflow-portfolio-scan.py" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1].rsplit('/', 1)[0])
spec = importlib.util.spec_from_file_location('scan', sys.argv[1])
scan = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scan)
def attempt(call):
    try:
        return call()
    except Exception as error:
        return type(error).__name__
print(attempt(lambda: scan.issue_number('feat/42-thing')))
print(attempt(lambda: scan.branch_identity({'prs': [], 'branches': ['feat/42-thing'], 'number': 42})))
print(attempt(lambda: scan.dependency_references('DependsOn: feat/thing', {'thing': 42})))
PY
)"
check "portfolio scan: issue number, identity and dependency of feat/" "42 feat/42-thing {42}" "$(echo $out)"

row="$(
  eval "$(fn "$S/pr-review-loop.sh" append_compare_metrics_row)"
  workflow_redact_text() { cat; }
  workflow_diagnostic() { :; }
  workflow_repo_root() { echo "$TMP_ROOT/metrics"; }
  mkdir -p "$TMP_ROOT/metrics/docs/workflow"
  append_compare_metrics_row 7 feat/42-thing clean local-ai-reviewer clean >/dev/null 2>&1
  cat "$TMP_ROOT/metrics/docs/workflow/retro-metrics-platforms.md" 2>/dev/null
)"
check "compare metrics: feat/ row says feature" "yes" "$(grep -q '| *feature *|' <<< "$row" && echo yes || echo no)"

# Built with printf so this file does not itself carry the flagged line.
{
  f=scripts/development-workflow/example.sh
  printf 'diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -0,0 +1 @@\n' "$f" "$f" "$f" "$f"
  printf '+git branch --list | grep "%s"\n' feat/
} > "$TMP_ROOT/lint.diff"
out="$(python3 "$ROOT/scripts/lint/workflow-shell-guard-lint.py" --diff-file "$TMP_ROOT/lint.diff" 2>&1)"; status=$?
check "shell guard lint: unanchored grep feat/ is flagged" "flagged" "$([ "$status" -ne 0 ] && echo flagged || echo clean)"
# Violation removed: the same line with the pattern anchored passes.
sed 's#grep "feat/"#grep "^feat/"#' "$TMP_ROOT/lint.diff" > "$TMP_ROOT/lint-clean.diff"
out="$(python3 "$ROOT/scripts/lint/workflow-shell-guard-lint.py" --diff-file "$TMP_ROOT/lint-clean.diff" 2>&1)"; status=$?
check "shell guard lint: anchored grep ^feat/ passes" "clean" "$([ "$status" -eq 0 ] && echo clean || echo flagged)"

prefixes="$(sed -n 's/^ *IN_SCOPE_PREFIXES: "\(.*\)"$/\1/p' "$ROOT/.github/workflows/pr-policy.yml")"
check "pr-policy: feat/ is in scope of the reviewer-loop guard" "yes" "$(case " $prefixes " in (*" feat/ "*) echo yes ;; (*) echo no ;; esac)"
# A consumer may not ship closing-keyword-scope.yml (#2365). closing_sibling
# <root> prints the issue the workflow reads from a feat/ branch, or "skip" when
# the workflow is absent and <root> is a consumer (a repository without
# .ai-dev-workflow.yaml reads as one). Anything else, a failed mode lookup
# included, runs the check, so a missing file fails.
closing_sibling() {
  local workflow="$1/.github/workflows/closing-keyword-scope.yml" is_template pattern
  is_template="$(bash -c 'source "$1" && workflow_config_review_platforms "$2" >/dev/null &&
    workflow_template_is_template "$2"' _ \
    "$S/workflow-lib.sh" "$1/.ai-dev-workflow.yaml" 2>/dev/null)" \
    || is_template=unknown
  if [ ! -f "$workflow" ] && [ "$is_template" = "false" ]; then
    echo skip
    return 0
  fi
  pattern="$(grep -m1 -o "sed -nE 's#[^']*'" "$workflow" 2>/dev/null | sed "s/^sed -nE '//; s/'$//")"
  [ -n "$pattern" ] || { echo "no pattern"; return 0; }
  echo feat/42-thing | sed -nE "$pattern"
}
sibling="$(closing_sibling "$ROOT")"
if [ "$sibling" = "skip" ]; then
  echo "SKIP: closing-keyword workflow: sibling issue from feat/ - this consumer repository does not ship closing-keyword-scope.yml"
else
  check "closing-keyword workflow: sibling issue from feat/" "42" "$sibling"
fi
# Planted repositories: the skip needs both a consumer and a missing file.
for mode in true false; do
  mkdir -p "$TMP_ROOT/closing $mode/.github/workflows"
  printf 'template:\n  is_template: %s\n' "$mode" > "$TMP_ROOT/closing $mode/.ai-dev-workflow.yaml"
done
check "planted consumer without the workflow is skipped" "skip" "$(closing_sibling "$TMP_ROOT/closing false")"
check "planted template without the workflow is not skipped" "no pattern" "$(closing_sibling "$TMP_ROOT/closing true")"
mkdir -p "$TMP_ROOT/closing unreadable/.ai-dev-workflow.yaml"
check "planted unreadable configuration is not skipped" "no pattern" "$(closing_sibling "$TMP_ROOT/closing unreadable")"
mkdir -p "$TMP_ROOT/closing malformed"
printf 'template:\n  is_template: false\nbroken: [unclosed\n' > "$TMP_ROOT/closing malformed/.ai-dev-workflow.yaml"
check "planted malformed configuration is not skipped" "no pattern" "$(closing_sibling "$TMP_ROOT/closing malformed")"
planted_workflow="$TMP_ROOT/closing false/.github/workflows/closing-keyword-scope.yml"
printf "issue=\"\$(sed -nE 's#^(feature|fix)/([0-9]+)(-.*)?\$#\\\\2#p')\"\n" > "$planted_workflow"
check "planted consumer workflow without feat/ is caught" "" "$(closing_sibling "$TMP_ROOT/closing false")"
printf "issue=\"\$(sed -nE 's#^(feature|feat|fix)/([0-9]+)(-.*)?\$#\\\\2#p')\"\n" > "$planted_workflow"
check "planted consumer workflow with feat/ passes" "42" "$(closing_sibling "$TMP_ROOT/closing false")"
detect="$(grep -m1 'elif .*"\$BRANCH" == feature/\*' "$ROOT/.github/workflows/update-tracker-on-merge.yml" | sed 's/^ *elif //; s/; then$//')"
check "tracker workflow: a feat/ merge is an implementation merge" "yes" "$(export BRANCH=feat/42-thing; eval "$detect" && echo yes || echo no)"
out="$("$S/check-tracker-merge-mapping.sh" 2>&1 | grep -c "OK: branch 'feat/\*'")"
check "tracker mapping check covers feat/" "1" "$out"

printf '\n%s passed, %s failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
