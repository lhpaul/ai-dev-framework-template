#!/usr/bin/env bash
# test-no-pipe-fed-quiet-grep.sh - Whole-tree guard against pipe-fed quiet grep.
#
# Issues #2229 and #2341: Step 8a piped a 174 KB reviewer-loop summary into `grep -q`.
# Under `pipefail` (every workflow script runs `set -euo pipefail`), grep -q
# exits on the first match, the producer dies with SIGPIPE and the pipeline
# returns 141, so a match reads as "no match". The fix moved every such check
# to a here-string. This suite keeps the whole tree there: it runs the SH006
# detector from workflow-shell-guard-lint.py over every tracked shell script
# under scripts/, nested helpers such as tests/lib/ included, except the
# workflow test cases (scripts/development-workflow/tests/test-*.sh; the lint
# already checks their added lines),
# and requires zero unsuppressed hits, with a planted-violation proof in both
# directions.
#
# Issue #2343: agents run and copy the shell snippets in the workflow docs, so
# the executable fences of every tracked docs/workflow/**/*.md get the same
# check. Fences are read as workflow-shell-snippet-lint.py reads them, plus
# fences inside blockquotes; prose, and fences in other languages, may still
# name the pattern. workflow-tests.yml does not start on a docs-only PR, so
# there the scheduled full run, where enabled, reports a new hit instead.
#
# In a consumer repository (template.is_template not true) scripts/ also holds
# the product's own scripts, which this framework guard does not judge: the scan
# covers only the synced directories, scripts/development-workflow/ and
# scripts/lint/, and prints a SCOPED line (#2365).
#
# duration: 5
# covers: scripts/*.sh
# covers: scripts/**/*.sh
# covers: scripts/lint/workflow-shell-guard-lint.py
# covers: scripts/lint/workflow-shell-snippet-lint.py
# covers: docs/workflow/*.md
# covers: docs/workflow/**/*.md

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"

PASS_COUNT=0
FAIL_COUNT=0

run_test() {
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    echo "PASS: $name"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL: $name - expected '$expected', got '$actual'"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

# scan <file>... prints one "path:line: content" per unsuppressed hit, then
# "hits=<n> files=<n>". In a Markdown file only executable fences are scanned.
scan() {
  python3 - "$REPO_ROOT/scripts/lint" "$@" <<'PY'
import importlib.util
import re
import sys


def load(filename):
    name = filename.replace("-", "_")
    spec = importlib.util.spec_from_file_location(name, f"{sys.argv[1]}/{filename}.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


lint = load("workflow-shell-guard-lint")
snippets = load("workflow-shell-snippet-lint")


def executable_rows(rows):
    """Return the (number, content) rows inside executable fences."""
    kept = []
    index = 0
    while index < len(rows):
        opener = snippets.FENCE.match(rows[index][1])
        if not opener:
            index += 1
            continue
        closer = index + 1
        while closer < len(rows) and not rows[closer][1].lstrip().startswith("```"):
            closer += 1
        body = rows[index + 1 : closer]
        language = (opener.group("lang") or "").lower()
        if language:
            executable = language in snippets.SHELL_LANGS
        else:
            executable = bool(snippets.SHELL_SIGNAL.search("\n".join(row for _, row in body)))
        if executable:
            kept.extend(body)
        index = closer + 1
    return kept


hits = 0
paths = sys.argv[2:]
for path in paths:
    text = open(path, encoding="utf-8").read()
    rows = list(enumerate(text.split("\n"), start=1))
    if path.endswith(".md"):
        rows = executable_rows([(number, re.sub(r"^\s*(?:>\s?)+", "", content))
                                for number, content in rows])
    lines = [lint.AddedLine(path, number, content) for number, content in rows]
    for line in lint.logical_lines(lines, join_comment_lines=False):
        stripped = line.content.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if lint.has_suppression(line, "SH006"):
            continue
        if lint.has_pipe_quiet_grep(line.content):
            hits += 1
            print(f"{path}:{line.line}: {stripped[:160]}")
print(f"hits={hits} files={len(paths)}")
PY
}

# --- 1. The shipped tree has no pipe-fed quiet grep --------------------------
# collect_tree <root> sets TREE to the scripts to scan and TREE_SCOPE to
# "template" or "consumer". Only a repository that reads as a consumer is
# narrowed: one whose configuration cannot be read or parsed
# keeps the full scan (the strict reader runs first to detect that).
collect_tree() {
  local root="$1" tracked is_template
  local -a specs
  specs=('scripts/*.sh')
  TREE_SCOPE=template
  is_template="$(bash -c 'source "$1" && workflow_config_review_platforms "$2" >/dev/null &&
    workflow_template_is_template "$2"' _ \
    "$REPO_ROOT/scripts/development-workflow/workflow-lib.sh" "$root/.ai-dev-workflow.yaml")" \
    || is_template=unknown
  if [ "$is_template" = "false" ]; then
    specs=('scripts/development-workflow/*.sh' 'scripts/lint/*.sh')
    TREE_SCOPE=consumer
  fi
  TREE=()
  while IFS= read -r -d '' tracked; do
    case "$tracked" in
      scripts/development-workflow/tests/test-*.sh) continue ;;
    esac
    TREE+=("$root/$tracked")
  done < <(git -C "$root" ls-files -z -- ${specs[@]+"${specs[@]}"})
}
collect_tree "$REPO_ROOT"
if [ "$TREE_SCOPE" = "consumer" ]; then
  echo "SCOPED: consumer repository - scanning scripts/development-workflow/ and scripts/lint/ only, not the product's own scripts"
fi
tree_report="$(scan ${TREE[@]+"${TREE[@]}"})"
tree_summary="$(tail -n 1 <<<"$tree_report")"
if [ "$tree_summary" != "hits=0 files=${#TREE[@]}" ]; then
  printf '%s\n' "$tree_report"
fi
run_test "workflow_tree_has_no_pipe_fed_quiet_grep" "hits=0 files=${#TREE[@]}" "$tree_summary"
run_test "workflow_tree_scanned_scripts" "yes" "$([ "${#TREE[@]}" -gt 50 ] && echo yes || echo no)"
tree_listing="$(printf '%s\n' ${TREE[@]+"${TREE[@]}"})"
run_test "workflow_tree_includes_nested_helpers" "yes" \
  "$(grep -Fqx "$REPO_ROOT/scripts/development-workflow/tests/lib/workflow-portfolio-scan-parts.sh" <<<"$tree_listing" && echo yes || echo no)"
run_test "workflow_tree_excludes_test_cases" "no" \
  "$(grep -Fqx "$REPO_ROOT/scripts/development-workflow/tests/test-no-pipe-fed-quiet-grep.sh" <<<"$tree_listing" && echo yes || echo no)"

# --- 2. Planted-violation proof ---------------------------------------------
# Plant the exact #2229 defect in a copy of a real script: the guard must report
# it at the planted line, and the unmodified copy must stay clean.
PLANT_TMP="$(mktemp -d)"
trap 'rm -rf "$PLANT_TMP"' EXIT
clean_copy="$PLANT_TMP/changelog-fragments.sh"
cp "$REPO_ROOT/scripts/development-workflow/changelog-fragments.sh" "$clean_copy"
planted_copy="$PLANT_TMP/changelog-fragments-planted.sh"
cp "$clean_copy" "$planted_copy"
planted_line="$(($(wc -l < "$planted_copy") + 1))"
pipe='|'
printf 'if echo "$LOOP_SUMMARY_BODY" %s grep -Eiq "Result: clean"; then :; fi\n' "$pipe" >> "$planted_copy"

planted_report="$(scan "$planted_copy")"
run_test "plant_reported" "hits=1 files=1" "$(tail -n 1 <<<"$planted_report")"
run_test "plant_reported_at_planted_line" "yes" \
  "$(grep -Fq "$planted_copy:$planted_line:" <<<"$planted_report" && echo yes || echo no)"
run_test "plant_removed_clean" "hits=0 files=1" "$(tail -n 1 <<<"$(scan "$clean_copy")")"

# A same-line SH006 suppression is honored, so intentional fixtures stay possible.
suppressed_copy="$PLANT_TMP/changelog-fragments-suppressed.sh"
cp "$clean_copy" "$suppressed_copy"
printf 'if echo "$x" %s grep -q y; then :; fi  # workflow-shell-guard: allow SH006 - fixture\n' "$pipe" >> "$suppressed_copy"
run_test "suppressed_plant_allowed" "hits=0 files=1" "$(tail -n 1 <<<"$(scan "$suppressed_copy")")"

# Scope proof on a planted repository with one violation in a product script and
# one in each synced directory: a consumer reports only the synced ones, the
# template reports all three, and a consumer is clean once the synced ones go.
scope_repo="$PLANT_TMP/scope repo"
mkdir -p "$scope_repo/scripts/meta" "$scope_repo/scripts/lint" "$scope_repo/scripts/development-workflow/lib"
for planted_script in meta/product.sh lint/check.sh development-workflow/lib/helper.sh; do
  printf 'if echo "$x" %s grep -q y; then :; fi\n' "$pipe" > "$scope_repo/scripts/$planted_script"
done
git -C "$scope_repo" init -q
git -C "$scope_repo" add -A
scope_hits() {
  local report
  printf 'template:\n  is_template: %s\n' "$1" > "$scope_repo/.ai-dev-workflow.yaml"
  collect_tree "$scope_repo"
  report="$(scan ${TREE[@]+"${TREE[@]}"})"
  printf '%s %s' "$TREE_SCOPE" "$(tail -n 1 <<<"$report")"
}
run_test "scope_consumer_ignores_product_scripts" "consumer hits=2 files=2" "$(scope_hits false)"
run_test "scope_template_scans_every_script" "template hits=3 files=3" "$(scope_hits true)"
for planted_script in lint/check.sh development-workflow/lib/helper.sh; do
  printf 'if grep -q y <<<"$x"; then :; fi\n' > "$scope_repo/scripts/$planted_script"
done
run_test "scope_consumer_clean_without_synced_violations" "consumer hits=0 files=2" "$(scope_hits false)"
run_test "scope_template_still_reports_the_other_script" "template hits=1 files=3" "$(scope_hits true)"
printf 'template:\n  is_template: false\nbroken: [unclosed\n' > "$scope_repo/.ai-dev-workflow.yaml"
collect_tree "$scope_repo"
run_test "scope_malformed_configuration_keeps_the_full_scan" "template 3" "$TREE_SCOPE ${#TREE[@]}"
rm -f "${PLANT_TMP:?}/scope repo/.ai-dev-workflow.yaml"
mkdir "$scope_repo/.ai-dev-workflow.yaml"
collect_tree "$scope_repo"
run_test "scope_unreadable_configuration_keeps_the_full_scan" "template 3" "$TREE_SCOPE ${#TREE[@]}"

# --- 3. Workflow docs: executable snippets (#2343) ---------------------------
DOCS=()
while IFS= read -r -d '' tracked; do
  DOCS+=("$REPO_ROOT/$tracked")
done < <(git -C "$REPO_ROOT" ls-files -z -- 'docs/workflow/*.md')
docs_report="$(scan ${DOCS[@]+"${DOCS[@]}"})"
docs_summary="$(tail -n 1 <<<"$docs_report")"
if [ "$docs_summary" != "hits=0 files=${#DOCS[@]}" ]; then
  printf '%s\n' "$docs_report"
fi
run_test "workflow_docs_have_no_pipe_fed_quiet_grep" "hits=0 files=${#DOCS[@]}" "$docs_summary"
docs_listing="$(printf '%s\n' ${DOCS[@]+"${DOCS[@]}"})"
run_test "workflow_docs_include_setup_protocol" "yes" \
  "$(grep -Fqx "$REPO_ROOT/docs/workflow/setup/protocol.md" <<<"$docs_listing" && echo yes || echo no)"

# Revert one converted check in a copy of the real setup protocol: the guard
# must report that line, and the unmodified copy must stay clean.
clean_doc="$PLANT_TMP/protocol.md"
cp "$REPO_ROOT/docs/workflow/setup/protocol.md" "$clean_doc"
planted_doc="$PLANT_TMP/protocol-planted.md"
converted="grep -qx 'TREE_RESULT=conforms' <<<\"\$tree\""
reverted="printf '%s\\n' \"\$tree\" $pipe grep -qx 'TREE_RESULT=conforms'"
planted_doc_line="$(grep -nF -- "$converted" "$clean_doc" | cut -d: -f1)"
while IFS= read -r row; do
  case "$row" in
    *"$converted"*) printf '%s\n' "  elif ! $reverted; then" ;;
    *) printf '%s\n' "$row" ;;
  esac
done < "$clean_doc" > "$planted_doc"
planted_doc_report="$(scan "$planted_doc")"
run_test "doc_plant_reported" "hits=1 files=1" "$(tail -n 1 <<<"$planted_doc_report")"
run_test "doc_plant_reported_at_planted_line" "yes" \
  "$(grep -Fq "$planted_doc:$planted_doc_line:" <<<"$planted_doc_report" && echo yes || echo no)"
run_test "doc_plant_removed_clean" "hits=0 files=1" "$(tail -n 1 <<<"$(scan "$clean_doc")")"

# Fence selection: shell-tagged, shell-looking untagged, blockquoted and
# unclosed fences are scanned; prose, other languages, untagged fences without a
# shell signal and an empty file are not reported.
sample="echo \"\$x\" $pipe grep -q y"
fence_doc="$PLANT_TMP/fences.md"
: > "$fence_doc"
run_test "doc_empty_file_clean" "hits=0 files=1" "$(tail -n 1 <<<"$(scan "$fence_doc")")"
printf '%s\n' "Prose: $sample" '```text' "$sample" '```' '```' "$sample" '```' > "$fence_doc"
run_test "doc_prose_and_other_languages_ignored" "hits=0 files=1" "$(tail -n 1 <<<"$(scan "$fence_doc")")"
printf '%s\n' '```sh' "$sample" '```' '```' 'set -e' "$sample" '```' \
  '> ```bash' "> $sample" '> ```' '```bash' "$sample" >> "$fence_doc"
run_test "doc_shell_fences_scanned" "hits=4 files=1" "$(tail -n 1 <<<"$(scan "$fence_doc")")"

echo "${PASS_COUNT} passed, ${FAIL_COUNT} failed"
[ "$FAIL_COUNT" -eq 0 ]
