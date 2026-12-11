#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"
LINTER="$REPO_ROOT/scripts/lint/workflow-shell-snippet-lint.py"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

PASS=0
FAIL=0

check() {
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    echo "PASS: $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL: $name expected=$expected actual=$actual"
    FAIL=$((FAIL + 1))
  fi
}

run_fixture() {
  local name="$1" expected="$2" content="$3"
  local doc="docs/workflow/snippet-$name.md"
  local diff="$TMP_DIR/$name.diff"
  mkdir -p "$REPO_ROOT/docs/workflow"
  printf '%s\n' "$content" > "$REPO_ROOT/$doc"
  {
    printf 'diff --git a/%s b/%s\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1,%s @@\n' "$doc" "$doc" "$doc" "$(wc -l < "$REPO_ROOT/$doc" | tr -d ' ')"
    sed 's/^/+/' "$REPO_ROOT/$doc"
  } > "$diff"
  if python3 "$LINTER" --input "$diff" > "$TMP_DIR/$name.out" 2>&1; then
    actual=pass
  else
    actual=fail
  fi
  check "$name" "$expected" "$actual"
  rm -f "$REPO_ROOT/$doc"
}

run_fixture missing_contract fail $'```bash\necho hello\n```'
run_fixture bash_boundary fail $'<!-- workflow-shell-contract: bash -->\n```bash\necho hello\n```'
run_fixture bash_contract_pass pass $'<!-- workflow-shell-contract: bash -->\n```bash\nbash -lc "echo hello"\n```'
run_fixture portable_for fail $'<!-- workflow-shell-contract: bash-zsh -->\n```shell\nfor item in $ITEMS; do echo "$item"; done\n```'
run_fixture portable_set fail $'<!-- workflow-shell-contract: bash-zsh -->\n```shell\nset -- $pair\n```'
run_fixture portable_pass pass $'<!-- workflow-shell-contract: bash-zsh -->\n```shell\nwhile IFS= read -r item; do echo "$item"; done <<EOF\na\nEOF\n```'
run_fixture typed_non_shell_boundary pass $'```text\nstatus only\n```\n\ngit status is referenced in prose, not a snippet.\n\n<!-- workflow-shell-contract: bash-zsh -->\n```bash\necho hello\n```'
run_fixture explicit_ts_tag_ignores_shell_signal pass $'```ts\nexport const DEFAULT_LOCALE = \'es\';\n\nexport function toLocale(code: string | null): string {\n  if (code === null) return DEFAULT_LOCALE;\n  return code;\n}\n```'
run_fixture explicit_typescript_tag_ignores_shell_signal pass $'```typescript\nexport function run(): void {\n  if (true) {\n    console.log("ok");\n  }\n}\n```'
run_fixture explicit_python_tag_ignores_shell_signal pass $'```python\nimport os\n\nif __name__ == "__main__":\n    export = os.environ.get("X")\n```'
run_fixture explicit_sql_tag_ignores_shell_signal pass $'```sql\nfor x in (1, 2, 3) loop\n  set y = x;\nend loop;\n```'
run_fixture untagged_shell_signal_still_flagged fail $'```\ngit status\n```'

contract_doc="docs/workflow/snippet-contract-only.md"
contract_diff="$TMP_DIR/contract-only.diff"
printf '%s\n' '<!-- workflow-shell-contract: bash -->' '```bash' 'echo hello' '```' > "$REPO_ROOT/$contract_doc"
printf '%s\n' "diff --git a/$contract_doc b/$contract_doc" "--- a/$contract_doc" "+++ b/$contract_doc" '@@ -0,0 +1 @@' '+<!-- workflow-shell-contract: bash -->' > "$contract_diff"
if python3 "$LINTER" --input "$contract_diff" > "$TMP_DIR/contract-only.out" 2>&1; then
  contract_only=pass
else
  contract_only=fail
fi
check contract_only_marker fail "$contract_only"
rm -f "$REPO_ROOT/$contract_doc"

# --- Issue #1658: a run that examined nothing must not read as a clean run ---
#
# Every case below distinguishes the three ways "zero examined" can arise:
# a git/subprocess failure, an input that is not a diff at all, and a diff that
# is genuinely empty. Before #1658 all three exited 0 in silence, and a real
# WS002 survived one of them on PR #1646.

run_linter() {
  # Prints "<exit-code>" and leaves combined output in $TMP_DIR/last.out.
  local rc=0
  "$@" > "$TMP_DIR/last.out" 2>&1 || rc=$?
  printf '%s' "$rc"
}

# git exits 1 with no output. Exit 1 is how `git diff --exit-code` reports
# differences, so it must NOT be treated as a subprocess error — but an empty
# diff is still nothing examined, so the refusal is the empty-diff one.
fake_git_dir="$TMP_DIR/fake-git"
mkdir -p "$fake_git_dir"
printf '%s\n' '#!/usr/bin/env sh' 'exit 1' > "$fake_git_dir/git"
chmod +x "$fake_git_dir/git"
check git_exit_one_refused 2 \
  "$(PATH="$fake_git_dir:$PATH" run_linter python3 "$LINTER" --base-ref ignored)"
if grep -q "the diff under examination is empty" "$TMP_DIR/last.out"; then
  check git_exit_one_reason empty_diff empty_diff
else
  check git_exit_one_reason empty_diff "$(head -1 "$TMP_DIR/last.out")"
fi
# ...and --allow-empty is the documented opt-out for exactly that case.
check git_exit_one_allow_empty 0 \
  "$(PATH="$fake_git_dir:$PATH" run_linter python3 "$LINTER" --base-ref ignored --allow-empty)"

# git fails for a real reason: that is a subprocess error, not an empty diff.
fake_git_fail_dir="$TMP_DIR/fake-git-fail"
mkdir -p "$fake_git_fail_dir"
printf '%s\n' '#!/usr/bin/env sh' 'echo "fatal: bad revision" >&2' 'exit 128' > "$fake_git_fail_dir/git"
chmod +x "$fake_git_fail_dir/git"
check git_hard_failure_errors 2 \
  "$(PATH="$fake_git_fail_dir:$PATH" run_linter python3 "$LINTER" --base-ref ignored)"
if grep -q "fatal: bad revision" "$TMP_DIR/last.out"; then
  check git_hard_failure_reason git_error git_error
else
  check git_hard_failure_reason git_error "$(head -1 "$TMP_DIR/last.out")"
fi

# --input given a PATH LIST (the PR #1646 misuse) errors instead of parsing as
# an empty diff. This is the case that produced false WS002-clean evidence.
printf '%s\n' 'scripts/lint/README.md' 'AGENTS.md' > "$TMP_DIR/pathlist.txt"
check path_list_input_errors 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/pathlist.txt")"
if grep -q "expects a unified diff" "$TMP_DIR/last.out"; then
  check path_list_input_reason not_a_diff not_a_diff
else
  check path_list_input_reason not_a_diff "$(head -1 "$TMP_DIR/last.out")"
fi
# --allow-empty does not rescue a non-diff input: it is malformed, not empty.
check path_list_input_allow_empty_still_errors 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/pathlist.txt" --allow-empty)"

# Empty and whitespace-only inputs are "empty", not "malformed".
: > "$TMP_DIR/empty.diff"
check empty_input_refused 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/empty.diff")"
check empty_input_allow_empty 0 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/empty.diff" --allow-empty)"
printf '   \n\t\n' > "$TMP_DIR/blank.diff"
check whitespace_input_refused 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/blank.diff")"
if grep -q "the diff under examination is empty" "$TMP_DIR/last.out"; then
  check whitespace_input_reason empty_diff empty_diff
else
  check whitespace_input_reason empty_diff "$(head -1 "$TMP_DIR/last.out")"
fi

# A well-formed diff that touches no in-scope guidance file is a legitimate
# zero: exit 0, but it says so out loud. CI runs --base-ref on every PR and
# most PRs are in exactly this state, so this must not fail closed.
printf '%s\n' 'diff --git a/scripts/lint/x.py b/scripts/lint/x.py' '--- a/scripts/lint/x.py' '+++ b/scripts/lint/x.py' '@@ -0,0 +1 @@' '+print("hi")' > "$TMP_DIR/out-of-scope.diff"
check out_of_scope_diff_passes 0 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/out-of-scope.diff")"
if grep -q "examined=0 files, 0 fences" "$TMP_DIR/last.out" && grep -q "not 'checks passed'" "$TMP_DIR/last.out"; then
  check out_of_scope_diff_summary announced announced
else
  check out_of_scope_diff_summary announced "$(cat "$TMP_DIR/last.out")"
fi

# Diff markers must be the syntax this parser consumes, not a prefix. A stray
# "@@ some prose" line or a Markdown rule is not a diff, and accepting either
# would restore the fail-open path this issue closes.
printf '%s\n' '@@ arbitrary text' 'not a diff at all' > "$TMP_DIR/bogus-marker.diff"
check isolated_marker_not_a_diff 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/bogus-marker.diff")"
if grep -q "expects a unified diff" "$TMP_DIR/last.out"; then
  check isolated_marker_reason not_a_diff not_a_diff
else
  check isolated_marker_reason not_a_diff "$(head -1 "$TMP_DIR/last.out")"
fi
printf -- '--- \nsome prose under a Markdown rule\n' > "$TMP_DIR/md-rule.diff"
check markdown_rule_not_a_diff 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/md-rule.diff")"

# Diff-shaped but with no target header this parser can read is its own refusal:
# "cannot read it" is not the same claim as "there was nothing in it".
printf '%s\n' 'diff --git docs/workflow/x.md docs/workflow/x.md' '--- docs/workflow/x.md' '+++ docs/workflow/x.md' '@@ -0,0 +1 @@' '+hi' > "$TMP_DIR/no-prefix.diff"
check no_prefix_diff_refused 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/no-prefix.diff")"
if grep -q "record this parser\|parser cannot read" "$TMP_DIR/last.out"; then
  check no_prefix_diff_reason unparseable unparseable
else
  check no_prefix_diff_reason unparseable "$(head -1 "$TMP_DIR/last.out")"
fi

# Validation is per record, not global. A diff whose first record is well formed
# would otherwise vouch for a later record this parser cannot read: the markers
# are all present *somewhere*, and changed_lines() would credit the unreadable
# record's lines to the previous record's path.
printf '%s\n' \
  'diff --git a/scripts/lint/x.py b/scripts/lint/x.py' '--- a/scripts/lint/x.py' '+++ b/scripts/lint/x.py' '@@ -0,0 +1 @@' '+print("hi")' \
  'diff --git docs/workflow/ws.md docs/workflow/ws.md' '--- docs/workflow/ws.md' '+++ docs/workflow/ws.md' '@@ -0,0 +1,3 @@' '+```bash' '+echo hello' '+```' \
  > "$TMP_DIR/mixed-records.diff"
check mixed_records_refused 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/mixed-records.diff")"
if grep -q "record this parser\|parser cannot read" "$TMP_DIR/last.out"; then
  check mixed_records_reason unparseable unparseable
else
  check mixed_records_reason unparseable "$(head -1 "$TMP_DIR/last.out")"
fi
# ...and the lines of an unreadable record are never credited to the previous
# record's path. Proven directly: put an in-scope, well-formed record FIRST, so
# a leaking parser would attribute the following unreadable record's fence to
# it and report a WS001 against the wrong file at the wrong line.
leak_doc="docs/workflow/snippet-leak-target.md"
mkdir -p "$REPO_ROOT/docs/workflow"
printf '%s\n' 'prose only, no fence here' > "$REPO_ROOT/$leak_doc"
printf '%s\n' \
  "diff --git a/$leak_doc b/$leak_doc" "--- /dev/null" "+++ b/$leak_doc" '@@ -0,0 +1 @@' '+prose only, no fence here' \
  'diff --git docs/workflow/other.md docs/workflow/other.md' '--- docs/workflow/other.md' '+++ docs/workflow/other.md' '@@ -0,0 +1,3 @@' '+```bash' '+echo hello' '+```' \
  > "$TMP_DIR/leak.diff"
check attribution_leak_refused 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/leak.diff")"
if grep -q "$leak_doc" "$TMP_DIR/last.out"; then
  check attribution_no_leak no_leak "leaked: $(cat "$TMP_DIR/last.out")"
else
  check attribution_no_leak no_leak no_leak
fi
rm -f "$REPO_ROOT/$leak_doc"

# The refusal above short-circuits before parsing, so assert the parser-level
# property directly: changed_lines() must credit an unreadable record's lines to
# nothing, not to the previous record's path. Without the per-record reset this
# returns {"docs/workflow/first.md": {1, 2, 3, 4}}.
attribution_probe="$(python3 - "$LINTER" <<'PYPROBE'
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("snippet_lint", sys.argv[1])
module = importlib.util.module_from_spec(spec)
# @dataclass resolves annotations through sys.modules; register before exec.
sys.modules["snippet_lint"] = module
spec.loader.exec_module(module)
diff = "\n".join([
    "diff --git a/docs/workflow/first.md b/docs/workflow/first.md",
    "--- /dev/null",
    "+++ b/docs/workflow/first.md",
    "@@ -0,0 +1 @@",
    "+prose",
    "diff --git docs/workflow/second.md docs/workflow/second.md",
    "--- docs/workflow/second.md",
    "+++ docs/workflow/second.md",
    "@@ -0,0 +1,3 @@",
    "+```bash",
    "+echo hello",
    "+```",
])
result = module.changed_lines(diff)
print(";".join(f"{path}={sorted(lines)}" for path, lines in sorted(result.items())))
PYPROBE
)"
check attribution_per_record "docs/workflow/first.md=[1]" "$attribution_probe"

# changed_lines() processes the bytes before the first `diff --git` header, so
# the shape check has to cover them too. An unreadable preamble followed by a
# valid metadata-only record must refuse, not pass on the record's strength.
printf '%s\n' '@@ -0,0 +1,3 @@' '+```bash' '+echo hello' '+```' \
  'diff --git a/docs/workflow/a.md b/docs/workflow/a.md' 'old mode 100644' 'new mode 100755' \
  > "$TMP_DIR/unreadable-preamble.diff"
check unreadable_preamble_refused 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/unreadable-preamble.diff")"
if grep -q "record this parser\|parser cannot read" "$TMP_DIR/last.out"; then
  check unreadable_preamble_reason unparseable unparseable
else
  check unreadable_preamble_reason unparseable "$(head -1 "$TMP_DIR/last.out")"
fi
# Order matters as much as presence: a hunk that precedes its own target header
# has its additions dropped by changed_lines(), which would report a false
# zero-examined clean.
printf '%s\n' 'diff --git a/docs/workflow/ooo.md b/docs/workflow/ooo.md' \
  '@@ -0,0 +1,3 @@' '+```bash' '+echo hello' '+```' \
  '--- /dev/null' '+++ b/docs/workflow/ooo.md' \
  > "$TMP_DIR/out-of-order.diff"
check out_of_order_headers_refused 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/out-of-order.diff")"
check out_of_order_headers_allow_empty_still_errors 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/out-of-order.diff" --allow-empty)"
# The normal order is unaffected.
printf '%s\n' 'diff --git a/docs/workflow/ok.md b/docs/workflow/ok.md' \
  '--- /dev/null' '+++ b/docs/workflow/ok.md' '@@ -0,0 +1 @@' '+prose' \
  > "$TMP_DIR/in-order.diff"
check in_order_headers_pass 0 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/in-order.diff")"

# A framed record with no hunk must carry the metadata that makes it a real
# change. A bare `diff --git a b` line is text shaped like a header.
printf '%s\n' 'diff --git a b' > "$TMP_DIR/bare-header.diff"
check bare_header_refused 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/bare-header.diff")"
check bare_header_allow_empty_still_errors 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/bare-header.diff" --allow-empty)"
# Each metadata form git actually emits keeps a header-only record valid.
for metadata_line in 'old mode 100644' 'new file mode 100644' 'deleted file mode 100644' \
    'index 0000000..8352675' 'similarity index 95%' 'rename from docs/workflow/a.md' \
    'Binary files /dev/null and b/docs/workflow/b.bin differ' 'GIT binary patch'; do
  printf '%s\n' 'diff --git a/docs/workflow/a.md b/docs/workflow/a.md' "$metadata_line" \
    > "$TMP_DIR/metadata-record.diff"
  check "metadata_record_${metadata_line%% *}" 0 \
    "$(run_linter python3 "$LINTER" --input "$TMP_DIR/metadata-record.diff")"
done

# Only a `diff --git`-framed record may legitimately carry neither a hunk nor a
# target header. Prose before one is not a metadata-only record; it is prose.
printf '%s\n' 'just some prose' 'more prose' \
  'diff --git a/docs/workflow/a.md b/docs/workflow/a.md' 'old mode 100644' 'new mode 100755' \
  > "$TMP_DIR/prose-preamble.diff"
check prose_preamble_refused 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/prose-preamble.diff")"
check prose_preamble_allow_empty_still_errors 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/prose-preamble.diff" --allow-empty)"
if grep -q "text that is not one" "$TMP_DIR/last.out"; then
  check prose_preamble_reason not_a_diff not_a_diff
else
  check prose_preamble_reason not_a_diff "$(head -1 "$TMP_DIR/last.out")"
fi

# A readable preamble — a bare `diff -u` record with no `diff --git` framing —
# is still valid input, and its path is still examined.
printf '%s\n' '--- a/docs/workflow/z.md' '+++ b/docs/workflow/z.md' '@@ -0,0 +1 @@' '+x' \
  'diff --git a/docs/workflow/a.md b/docs/workflow/a.md' 'old mode 100644' 'new mode 100755' \
  > "$TMP_DIR/readable-preamble.diff"
check readable_preamble_passes 0 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/readable-preamble.diff")"
if grep -q "examined=1 files" "$TMP_DIR/last.out"; then
  check readable_preamble_examined announced announced
else
  check readable_preamble_examined announced "$(cat "$TMP_DIR/last.out")"
fi

# A line that merely starts with "diff --git " is not a header: a complete one
# names two paths. Without that check, prose could stand in as evidence of a
# metadata-only Git record and exit 0.
printf '%s\n' 'diff --git notas' 'some prose' > "$TMP_DIR/partial-git-header.diff"
check partial_git_header_refused 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/partial-git-header.diff")"
check partial_git_header_allow_empty_still_errors 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/partial-git-header.diff" --allow-empty)"
if grep -q "expects a unified diff" "$TMP_DIR/last.out"; then
  check partial_git_header_reason not_a_diff not_a_diff
else
  check partial_git_header_reason not_a_diff "$(head -1 "$TMP_DIR/last.out")"
fi
# A path containing a space is not quoted in this header; the check must still
# accept it.
printf '%s\n' 'diff --git a/docs/workflow/a b.md b/docs/workflow/a b.md' 'old mode 100644' 'new mode 100755' > "$TMP_DIR/spaced-path.diff"
check spaced_path_metadata_only_passes 0 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/spaced-path.diff")"

# A genuine Git record with no textual changes — a mode-only change, a binary
# file, a pure rename — has no hunk and no `+++` header, and there is nothing
# for this parser to attribute. That is a legitimate zero, and refusing it would
# fail CI on any pull request containing one. Built with real git, not by hand,
# so the fixture cannot drift from what git actually emits.
mode_repo="$TMP_DIR/mode-repo"
mkdir -p "$mode_repo/docs/workflow"
(
  cd "$mode_repo"
  git init -q .
  git config user.email test@example.com
  git config user.name Test
  printf 'hi\n' > docs/workflow/a.md
  git add -A
  git commit -q -m seed
  git branch -M develop
  git checkout -q -b feat
  chmod +x docs/workflow/a.md
  git add -A
  git commit -q -m mode-only
)
check mode_only_diff_passes 0 "$(cd "$mode_repo" && run_linter python3 "$LINTER" --base-ref develop)"
if grep -q "examined=0 files, 0 fences" "$TMP_DIR/last.out"; then
  check mode_only_diff_summary announced announced
else
  check mode_only_diff_summary announced "$(cat "$TMP_DIR/last.out")"
fi
(
  cd "$mode_repo"
  printf '\000\001\002' > docs/workflow/b.bin
  git add -A
  git commit -q -m binary
)
check binary_diff_passes 0 "$(cd "$mode_repo" && run_linter python3 "$LINTER" --base-ref develop)"
# ...and out of scope too, which is where most such changes land.
(
  cd "$mode_repo"
  mkdir -p tools
  printf 'x\n' > tools/script.sh
  git add -A
  git commit -q -m seed-out-of-scope
  chmod +x tools/script.sh
  git add -A
  git commit -q -m mode-only-out-of-scope
)
check mode_only_out_of_scope_passes 0 "$(cd "$mode_repo" && run_linter python3 "$LINTER" --base-ref HEAD~1)"

# A new directory symlink in scope (issue #2213: the .agents/skills link to a
# .codex skill folder) is a changed path that is not a readable file. The
# linter must skip it, not crash with IsADirectoryError.
symlink_repo="$TMP_DIR/symlink-repo"
mkdir -p "$symlink_repo/.codex/skills/demo" "$symlink_repo/.agents/skills"
(
  cd "$symlink_repo"
  git init -q .
  git config user.email test@example.com
  git config user.name Test
  printf 'demo\n' > .codex/skills/demo/SKILL.md
  git add -A
  git commit -q -m seed
  git branch -M develop
  git checkout -q -b feat
  ln -s ../../.codex/skills/demo .agents/skills/demo
  git add -A
  git commit -q -m dir-symlink
)
check directory_symlink_skipped 0 "$(cd "$symlink_repo" && run_linter python3 "$LINTER" --base-ref develop)"
if grep -q "IsADirectoryError" "$TMP_DIR/last.out"; then
  check directory_symlink_no_crash absent present
else
  check directory_symlink_no_crash absent absent
fi

# A hunk with no target header is different: it carries changed lines this
# parser cannot attribute to a path, so it refuses rather than reporting zero.
# A lone target header is the mirror case — a path with no lines behind it.
printf '%s\n' '+++ b/docs/workflow/x.md' > "$TMP_DIR/lone-target.diff"
check lone_target_header_refused 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/lone-target.diff")"
if grep -q "record this parser\|parser cannot read" "$TMP_DIR/last.out"; then
  check lone_target_header_reason unparseable unparseable
else
  check lone_target_header_reason unparseable "$(head -1 "$TMP_DIR/last.out")"
fi
# --allow-empty does not rescue a fragment either: it is malformed, not empty.
check lone_target_header_allow_empty_still_errors 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/lone-target.diff" --allow-empty)"
printf '%s\n' '@@ -0,0 +1 @@' '+hi' > "$TMP_DIR/lone-hunk.diff"
check lone_hunk_refused 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/lone-hunk.diff")"
# A `diff --git` frame does not rescue a target header with no hunk behind it:
# in real output a target header exists to introduce a hunk, so this is a
# fragment, not a metadata-only record.
printf '%s\n' 'diff --git a/docs/workflow/x.md b/docs/workflow/x.md' '--- a/docs/workflow/x.md' '+++ b/docs/workflow/x.md' > "$TMP_DIR/framed-target-no-hunk.diff"
check framed_target_no_hunk_refused 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/framed-target-no-hunk.diff")"
check framed_target_no_hunk_allow_empty_still_errors 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/framed-target-no-hunk.diff" --allow-empty)"
if grep -q "record this parser\|parser cannot read" "$TMP_DIR/last.out"; then
  check framed_target_no_hunk_reason unparseable unparseable
else
  check framed_target_no_hunk_reason unparseable "$(head -1 "$TMP_DIR/last.out")"
fi

# A deletion-only diff has `+++ /dev/null` and nothing to examine behind it.
# That is a real diff with a legitimate zero, not a malformed one.
printf '%s\n' 'diff --git a/docs/workflow/x.md b/docs/workflow/x.md' 'deleted file mode 100644' '--- a/docs/workflow/x.md' '+++ /dev/null' '@@ -1 +0,0 @@' '-gone' > "$TMP_DIR/deletion.diff"
check deletion_only_diff_passes 0 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/deletion.diff")"

# The summary is printed before EVERY exit, refusals included: a refusal that
# printed only an error would still leave a run with no machine-readable
# statement of how much it examined.
for refusal_case in empty.diff pathlist.txt bogus-marker.diff no-prefix.diff lone-target.diff lone-hunk.diff framed-target-no-hunk.diff partial-git-header.diff mixed-records.diff unreadable-preamble.diff prose-preamble.diff bare-header.diff out-of-order.diff; do
  run_linter python3 "$LINTER" --input "$TMP_DIR/$refusal_case" > /dev/null
  if grep -q "examined=0 files, 0 fences, 0 changed-lines" "$TMP_DIR/last.out"; then
    check "summary_on_refusal_$refusal_case" announced announced
  else
    check "summary_on_refusal_$refusal_case" announced "$(cat "$TMP_DIR/last.out")"
  fi
done
PATH="$fake_git_fail_dir:$PATH" run_linter python3 "$LINTER" --base-ref ignored > /dev/null
if grep -q "examined=0 files, 0 fences, 0 changed-lines" "$TMP_DIR/last.out"; then
  check summary_on_refusal_git_failure announced announced
else
  check summary_on_refusal_git_failure announced "$(cat "$TMP_DIR/last.out")"
fi

# --all is exempt from the empty-diff refusal: it reads no diff, so it can only
# exit 0 (no findings) or 1 (findings), never 2 (nothing examined). It scans the
# whole repository, so the finding count here is whatever the repository holds —
# the assertion is on the refusal path, not on that count.
all_rc="$(run_linter python3 "$LINTER" --all)"
if [ "$all_rc" = "0" ] || [ "$all_rc" = "1" ]; then
  check all_mode_not_refused ok ok
else
  check all_mode_not_refused ok "rc=$all_rc: $(cat "$TMP_DIR/last.out")"
fi
if grep -qE "examined=[1-9][0-9]* files" "$TMP_DIR/last.out"; then
  check all_mode_examined_nonzero ok ok
else
  check all_mode_examined_nonzero ok "$(cat "$TMP_DIR/last.out")"
fi

# --- tests/fixtures/ exclusion (PR #1783 CI fix) ---
#
# A `tests/fixtures/` directory under any in-scope root legitimately holds
# deliberately malformed content (e.g. invalid UTF-8 bytes proving a guard
# rejects malformed input). This linter must not crash reading it in --all
# mode, and must not lint its content in diff-scoped mode either.

fixture_dir="$REPO_ROOT/scripts/development-workflow/tests/fixtures/ws-lint-selftest"
mkdir -p "$fixture_dir"

# --all mode: a real file with invalid UTF-8 bytes under tests/fixtures/ must
# not crash the whole-repository scan.
python3 - "$fixture_dir/invalid-utf8.fixture.md" <<'PYWRITE'
import sys
open(sys.argv[1], "wb").write(b"invalid bytes follow \xff\xfe end")
PYWRITE
all_fixture_rc="$(run_linter python3 "$LINTER" --all)"
if [ "$all_fixture_rc" = "0" ] || [ "$all_fixture_rc" = "1" ]; then
  check all_mode_ignores_invalid_utf8_fixture ok ok
else
  check all_mode_ignores_invalid_utf8_fixture ok "rc=$all_fixture_rc: $(cat "$TMP_DIR/last.out")"
fi
if grep -q "UnicodeDecodeError\|Traceback" "$TMP_DIR/last.out"; then
  check all_mode_no_crash_on_invalid_utf8_fixture clean "$(cat "$TMP_DIR/last.out")"
else
  check all_mode_no_crash_on_invalid_utf8_fixture clean clean
fi
rm -f "$fixture_dir/invalid-utf8.fixture.md"

# diff-scoped mode: a fixture that would otherwise trip WS001 (untagged fenced
# shell block, no adjacent contract marker) must be excluded from linting
# because it lives under tests/fixtures/, even though its parent root
# (scripts/development-workflow/) is in scope.
fixture_doc_rel="scripts/development-workflow/tests/fixtures/ws-lint-selftest/would-fail-ws001.md"
printf '%s\n' '```bash' 'echo hello' '```' > "$REPO_ROOT/$fixture_doc_rel"
fixture_diff="$TMP_DIR/fixture-exclusion.diff"
{
  printf 'diff --git a/%s b/%s\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1,%s @@\n' \
    "$fixture_doc_rel" "$fixture_doc_rel" "$fixture_doc_rel" \
    "$(wc -l < "$REPO_ROOT/$fixture_doc_rel" | tr -d ' ')"
  sed 's/^/+/' "$REPO_ROOT/$fixture_doc_rel"
} > "$fixture_diff"
check tests_fixtures_excluded_from_diff_scope 0 "$(run_linter python3 "$LINTER" --input "$fixture_diff" --allow-empty)"
if grep -q "examined=0 files" "$TMP_DIR/last.out"; then
  check tests_fixtures_excluded_examined_zero ok ok
else
  check tests_fixtures_excluded_examined_zero ok "$(cat "$TMP_DIR/last.out")"
fi
rm -f "$REPO_ROOT/$fixture_doc_rel"
rmdir "$fixture_dir" 2>/dev/null || true

# The summary line is printed on every run, clean or not, so "exit 0 + silence"
# can no longer exist.
summary_doc="docs/workflow/snippet-summary-clean.md"
mkdir -p "$REPO_ROOT/docs/workflow"
printf '%s\n' '<!-- workflow-shell-contract: bash -->' '```bash' 'bash -lc "echo hello"' '```' > "$REPO_ROOT/$summary_doc"
printf '%s\n' "diff --git a/$summary_doc b/$summary_doc" "--- /dev/null" "+++ b/$summary_doc" '@@ -0,0 +1,4 @@' '+<!-- workflow-shell-contract: bash -->' '+```bash' '+bash -lc "echo hello"' '+```' > "$TMP_DIR/summary-clean.diff"
check summary_clean_exit 0 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/summary-clean.diff")"
if grep -q "examined=1 files, 1 fences" "$TMP_DIR/last.out"; then
  check summary_clean_counts announced announced
else
  check summary_clean_counts announced "$(cat "$TMP_DIR/last.out")"
fi
rm -f "$REPO_ROOT/$summary_doc"

summary_bad_doc="docs/workflow/snippet-summary-finding.md"
printf '%s\n' '```bash' 'echo hello' '```' > "$REPO_ROOT/$summary_bad_doc"
printf '%s\n' "diff --git a/$summary_bad_doc b/$summary_bad_doc" "--- /dev/null" "+++ b/$summary_bad_doc" '@@ -0,0 +1,3 @@' '+```bash' '+echo hello' '+```' > "$TMP_DIR/summary-finding.diff"
check summary_finding_exit 1 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/summary-finding.diff")"
if grep -q "examined=1 files, 1 fences" "$TMP_DIR/last.out" && grep -q "findings=1" "$TMP_DIR/last.out"; then
  check summary_finding_counts announced announced
else
  check summary_finding_counts announced "$(cat "$TMP_DIR/last.out")"
fi
rm -f "$REPO_ROOT/$summary_bad_doc"

# End-to-end through --base-ref against a real repository: a branch carrying a
# known WS002 still fails. This is the documented happy path, and nothing
# covered it before.
e2e_repo="$TMP_DIR/e2e-repo"
mkdir -p "$e2e_repo/docs/workflow"
(
  cd "$e2e_repo"
  git init -q .
  git config user.email test@example.com
  git config user.name Test
  printf 'seed\n' > README.md
  git add README.md
  git commit -q -m seed
  git branch -M develop
  git checkout -q -b feature
  printf '%s\n' '<!-- workflow-shell-contract: bash -->' '```bash' 'echo hello' '```' > docs/workflow/ws002.md
  git add docs/workflow/ws002.md
  git commit -q -m ws002
)
check base_ref_e2e_ws002_fails 1 "$(cd "$e2e_repo" && run_linter python3 "$LINTER" --base-ref develop)"
if grep -q "WS002" "$TMP_DIR/last.out" && grep -q "examined=1 files, 1 fences" "$TMP_DIR/last.out"; then
  check base_ref_e2e_ws002_reason ws002 ws002
else
  check base_ref_e2e_ws002_reason ws002 "$(cat "$TMP_DIR/last.out")"
fi
# Same repo, no new commits on the branch tip vs itself: empty diff, refused.
check base_ref_e2e_empty_refused 2 "$(cd "$e2e_repo" && run_linter python3 "$LINTER" --base-ref feature)"

# --- Planted-violation proofs (REVIEW.md) ---
#
# Each plant is a copy of the shipped linter with one specific guard removed.
# The pair proves the assertions above are what separates correct behaviour from
# the defect, rather than passing either way: the plant must fail the same
# concrete input the shipped script handles correctly.

plant_linter() {
  # plant_linter <dest> <python-expression-file>: writes a modified copy.
  local dest="$1" edit="$2"
  python3 - "$LINTER" "$dest" "$edit" <<'PYPLANT'
import pathlib
import sys

source = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
old, new = pathlib.Path(sys.argv[3]).read_text(encoding="utf-8").split("\x00")
if old not in source:
    sys.exit("plant target not found: " + old[:60])
pathlib.Path(sys.argv[2]).write_text(source.replace(old, new, 1), encoding="utf-8")
PYPLANT
}

probe_changed_lines() {
  # probe_changed_lines <linter-path>: prints the parsed attribution map.
  python3 - "$1" <<'PYPROBE'
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("probe_lint", sys.argv[1])
module = importlib.util.module_from_spec(spec)
sys.modules["probe_lint"] = module
spec.loader.exec_module(module)
diff = "\n".join([
    "diff --git a/docs/workflow/first.md b/docs/workflow/first.md",
    "--- /dev/null",
    "+++ b/docs/workflow/first.md",
    "@@ -0,0 +1 @@",
    "+prose",
    "diff --git docs/workflow/second.md docs/workflow/second.md",
    "--- docs/workflow/second.md",
    "+++ docs/workflow/second.md",
    "@@ -0,0 +1,3 @@",
    "+```bash",
    "+echo hello",
    "+```",
])
result = module.changed_lines(diff)
print(";".join(f"{path}={sorted(lines)}" for path, lines in sorted(result.items())))
PYPROBE
}

# P1 — drop the per-record path reset in changed_lines(). The second record's
# lines are then credited to the first record's path.
printf '%s\x00%s' '        if DIFF_GIT_HEADER.match(row):
            path = ""
            continue
' '' > "$TMP_DIR/p1.edit"
plant_linter "$TMP_DIR/plant-p1.py" "$TMP_DIR/p1.edit"
check p1_plant_leaks_attribution "docs/workflow/first.md=[1, 2, 3]" "$(probe_changed_lines "$TMP_DIR/plant-p1.py")"
check p1_shipped_does_not_leak "docs/workflow/first.md=[1]" "$(probe_changed_lines "$LINTER")"

# P2 — validate the whole diff as one record instead of per record. The mixed
# diff then passes classification on the strength of its first record.
printf '%s\x00%s' '    records = split_diff_records(diff)
    if not records:
        records = [diff]
' '    records = [diff]
' > "$TMP_DIR/p2.edit"
plant_linter "$TMP_DIR/plant-p2.py" "$TMP_DIR/p2.edit"
check p2_plant_accepts_mixed 0 \
  "$(run_linter python3 "$TMP_DIR/plant-p2.py" --input "$TMP_DIR/mixed-records.diff")"
check p2_shipped_refuses_mixed 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/mixed-records.diff")"

# P3 — drop the header-order check. The out-of-order record then passes while
# its additions are silently dropped.
printf '%s\x00%s' '        if has_hunk and has_target and target_match.start() > hunk_match.start():
            return "unparseable"
' '' > "$TMP_DIR/p3.edit"
plant_linter "$TMP_DIR/plant-p3.py" "$TMP_DIR/p3.edit"
check p3_plant_accepts_out_of_order 0 \
  "$(run_linter python3 "$TMP_DIR/plant-p3.py" --input "$TMP_DIR/out-of-order.diff")"
check p3_shipped_refuses_out_of_order 2 \
  "$(run_linter python3 "$LINTER" --input "$TMP_DIR/out-of-order.diff")"

# P4 — drop the empty-diff refusal, restoring the original defect: exit 0 after
# examining nothing.
printf '%s\x00%s' '        if shape == "empty" and not args.allow_empty:' '        if False:' > "$TMP_DIR/p4.edit"
plant_linter "$TMP_DIR/plant-p4.py" "$TMP_DIR/p4.edit"
check p4_plant_passes_empty 0 "$(run_linter python3 "$TMP_DIR/plant-p4.py" --input "$TMP_DIR/empty.diff")"
check p4_shipped_refuses_empty 2 "$(run_linter python3 "$LINTER" --input "$TMP_DIR/empty.diff")"

# WS007: exercise the public CLI in an isolated repository-shaped directory.
# Old violations are intentionally untouched until #1924; only changed lines
# are checked in diff mode. Each plant must fail specifically with WS007.
python3 - "$LINTER" "$TMP_DIR" <<'PYARRAY'
import pathlib
import subprocess
import sys

linter = pathlib.Path(sys.argv[1])
root = pathlib.Path(sys.argv[2]) / "array-cases"
root.mkdir()
case_count = 0

def case(name, content, expected, changed=None, markdown=False, expected_lines=None, path=None):
    global case_count
    case_count += 1
    path = path or ("docs/workflow/array.md" if markdown else "scripts/example.sh")
    target = root / path
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(content)
    lines = content.splitlines()
    if changed is None:
        changed = list(range(1, len(lines) + 1))
    diff = f"diff --git a/{path} b/{path}\n--- a/{path}\n+++ b/{path}\n"
    for number in changed:
        diff += f"@@ -{number},0 +{number} @@\n+{lines[number - 1]}\n"
    input_file = root / "case.diff"
    input_file.write_text(diff)
    result = subprocess.run([sys.executable, str(linter), "--input", str(input_file)],
                            cwd=root, text=True, capture_output=True)
    assert result.returncode == (1 if expected else 0), (name, result.stdout, result.stderr)
    assert result.stdout.count("WS007:") == expected, (name, result.stdout)
    if expected_lines is not None:
        for number in expected_lines:
            assert f"{path}:{number}: WS007:" in result.stdout, (name, result.stdout)
    if expected:
        assert '${arr[@]+"${arr[@]}"}' in result.stdout, (name, result.stdout)
    print(f"PASS: array_{name}")

case("default_plant", 'echo "${arr[@]:-}"\n', 1)
case("default_corrected", 'echo ${arr[@]+"${arr[@]}"}\n', 0)
case("raw_plant_without_nounset", 'echo "${arr[@]}"\n', 1)
case("raw_corrected", 'echo ${arr[@]+"${arr[@]}"}\n', 0)
case("nounset_disabled_still_flags", 'set -u\nset +u\necho "${arr[@]}"\n', 1)
case("pipeline_subshell", 'cat | (set -u; echo "${arr[@]}")\n', 1)
case("pipeline_subshell_corrected", 'cat | (set -u; echo ${arr[@]+"${arr[@]}"})\n', 0)
case("pipeline_command_substitution", 'set -u; set +u "$(printf x)" | cat; echo "${arr[@]}"\n', 1)
case("pipeline_command_substitution_corrected", 'set -u; set +u "$(printf x)" | cat; echo ${arr[@]+"${arr[@]}"}\n', 0)
case("multiline_subshell", 'cat |\n(\nset -u\necho "${arr[@]}"\n)\necho "${arr[@]}"\n', 2, expected_lines=[4, 6])
case("same_line", 'set -u; echo "${arr[@]}"; set +u; echo "${arr[@]}"\n', 2)
case("safe_adjacent_unsafe", 'echo ${arr[@]+"${arr[@]}"} "${arr[@]}"\n', 1)
case("safe_colon_guard", 'echo ${arr[@]:+"${arr[@]}"}\n', 0)
case("different_guard_array", 'echo ${other[@]+"${arr[@]}"}\n', 1)
case("two_arrays", 'echo "${arr[@]:-}" "${other[@]}"\n', 2)
case("comment_text_still_flags", '# echo "${arr[@]}"\n', 1)
case("single_quoted_data_still_flags", "echo '\"${arr[@]:-}\"'\n", 1)
case("quoted_heredoc_data_still_flags", "cat <<'EOF'\n\"${arr[@]}\"\nEOF\n", 1)
case("intentional_corpus_allowlist", 'echo "${arr[@]}" "${arr[@]:-}"\n', 0,
     path="scripts/lint/tests/test-workflow-shell-snippet-lint.sh")
case("other_test_not_allowlisted", 'echo "${arr[@]}"\n', 1,
     path="scripts/lint/tests/another.sh")
case("changed_only", 'echo "${arr[@]:-}"\necho changed\n', 0, changed=[2])
case("old_false_positive", '# echo "${arr[@]}"\necho changed\n', 0, changed=[2])
case("shifted_old_line", '\n\necho "${arr[@]}"\necho changed\n', 0, changed=[4])
case("markdown_plant", '<!-- workflow-shell-contract: bash -->\n```bash\n#!/usr/bin/env bash\necho "${arr[@]}"\n```\n', 1, markdown=True, expected_lines=[4])
case("markdown_corrected", '<!-- workflow-shell-contract: bash -->\n```bash\n#!/usr/bin/env bash\necho ${arr[@]+"${arr[@]}"}\n```\n', 0, markdown=True)
case("markdown_old_line", '<!-- workflow-shell-contract: bash -->\n```bash\n#!/usr/bin/env bash\necho "${arr[@]:-}"\necho changed\n```\n', 0, changed=[5], markdown=True)
# --all explicitly checks existing script lines too; diff mode is the baseline.
result = subprocess.run([sys.executable, str(linter), "--all"], cwd=root, text=True, capture_output=True)
assert result.returncode == 1 and "scripts/example.sh:" in result.stdout, result.stdout
print("PASS: array_all_includes_scripts")
print(f"{case_count + 1} WS007 cases passed")
PYARRAY

# Issue #2015: a consumer's first release diffs against an empty main, so every
# inherited template line is an added line. WS007 must skip files the HEAD
# sync manifest marks always_sync, and still flag the repository's own files,
# project_specific carve-outs, and modified template code on a normal base.
empty_base_case() {
  local name="$1" base_kind="$2" with_manifest="$3" consumer_line="$4"
  local expect_exit="$5" expect_count="$6" expect_paths="$7" expect_note="$8"
  local repo="$TMP_DIR/empty-base-$name" out rc=0 path
  mkdir -p "$repo"
  (
    cd "$repo"
    git init -q -b main .
    git config user.email test@example.invalid
    git config user.name test
    printf 'readme\n' > README.md
    if [ "$base_kind" = template ]; then
      mkdir -p scripts/development-workflow
      printf '%s\n' '#!/usr/bin/env bash' 'echo ok' > scripts/development-workflow/tool.sh
      cp "$REPO_ROOT/sync-manifest.yaml" sync-manifest.yaml
    fi
    git add -A && git commit -q -m base
    git checkout -q -b develop
    mkdir -p scripts/development-workflow scripts/app
    printf '%s\n' '#!/usr/bin/env bash' 'echo ok' 'echo "${arr[@]:-}"' > scripts/development-workflow/tool.sh
    printf '%s\n' '#!/usr/bin/env bash' "$consumer_line" > scripts/app/build.sh
    if [ "$with_manifest" = yes ]; then
      cp "$REPO_ROOT/sync-manifest.yaml" sync-manifest.yaml
    else
      rm -f sync-manifest.yaml
    fi
    git add -A && git commit -q -m develop
  )
  out="$(cd "$repo" && python3 "$LINTER" --base-ref main 2>&1)" || rc=$?
  check "empty_base_${name}_exit" "$expect_exit" "$rc"
  check "empty_base_${name}_ws007_count" "$expect_count" "$(grep -c ': WS007:' <<< "$out" || true)"
  for path in $expect_paths; do
    check "empty_base_${name}_flags_${path//\//_}" yes "$(grep -q "^$path:[0-9]*: WS007:" <<< "$out" && echo yes || echo no)"
  done
  check "empty_base_${name}_note" yes "$(grep -Fq "$expect_note" <<< "$out" && echo yes || echo no)"
}

# Empty base: the inherited template file is skipped, the consumer's own violation is still flagged.
empty_base_case consumer_violation empty yes 'echo "${list[@]}"' 1 1 scripts/app/build.sh 'WS007 skipped 1 finding(s) in 1 template-owned'
# Empty base with only inherited violations: the run passes.
empty_base_case inherited_only empty yes 'echo ${list[@]+"${list[@]}"}' 0 0 '' 'WS007 skipped 1 finding(s)'
# Planted-violation proof, other direction: with the template on the base, a
# modified template line keeps WS007.
empty_base_case template_on_base template yes 'echo ok' 1 1 scripts/development-workflow/tool.sh 'findings=1'
# Fail closed: no manifest at HEAD means nothing is exempt.
empty_base_case no_manifest empty no 'echo "${list[@]}"' 1 2 'scripts/app/build.sh scripts/development-workflow/tool.sh' 'exempts no inherited template file'

if ! command -v zsh >/dev/null; then
  echo "FAIL: zsh is required for cross-shell fixture coverage"
  exit 1
fi
expected=$'one\ntwo\nowner repo 7\none\ntwo\nowner repo 7'
actual="$(bash -lc 'bash -lc '\''printf "one\\ntwo\\nowner repo 7\\n"'\''' && zsh -lc 'bash -lc '\''printf "one\\ntwo\\nowner repo 7\\n"'\''')"
check bash_and_zsh_launch_bash "$expected" "$actual"

echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
