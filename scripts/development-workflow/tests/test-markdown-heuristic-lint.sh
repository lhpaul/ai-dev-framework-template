#!/usr/bin/env bash
# test-markdown-heuristic-lint.sh - Unit tests for COUNT001 list-boundary
# handling in scripts/lint/markdown-heuristic-lint.py.
#
# covers: scripts/lint/markdown-heuristic-lint.py
#
# #1812: COUNT001 treated any indented line after a list as item continuation,
# so a blank-line-separated, indented prose paragraph between two checklists
# merged them into one count and reported a spurious disagreement. Per
# CommonMark, such a paragraph continues the item only when indented to the
# item's content column; otherwise it starts a new block and ends the list.
#
# #2284: COUNT001 does not run on CHANGELOG.md or changelog.d/ fragments,
# where every entry is a top-level list item and a count phrase in an entry's
# prose is unrelated to the number of entries that follow it.

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
LINTER="$REPO_ROOT/scripts/lint/markdown-heuristic-lint.py"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

PASS_COUNT=0
FAIL_COUNT=0

# expect_lint <name> <expected-exit> <expected-substring-or-empty> <markdown>
expect_lint() {
  local name="$1" expected_rc="$2" needle="$3" body="$4"
  local file="$TMP_DIR/$name.md" output rc=0
  printf '%s\n' "$body" > "$file"
  output="$(python3 "$LINTER" "$file" 2>&1)" || rc=$?
  if [ "$rc" -ne "$expected_rc" ]; then
    echo "FAIL: $name - expected exit $expected_rc, got $rc: $output"
    FAIL_COUNT=$((FAIL_COUNT + 1))
    return
  fi
  if [ -n "$needle" ] && ! grep -Fq -- "$needle" <<<"$output"; then
    echo "FAIL: $name - expected output to contain '$needle', got: $output"
    FAIL_COUNT=$((FAIL_COUNT + 1))
    return
  fi
  echo "PASS: $name"
  PASS_COUNT=$((PASS_COUNT + 1))
}

# expect_lint_at <name> <relative-path> <expected-exit> <expected-substring-or-empty> <markdown>
# Like expect_lint, but writes the markdown to <relative-path> under a
# per-case directory, so path-dependent rules can be exercised.
expect_lint_at() {
  local name="$1" rel_path="$2" expected_rc="$3" needle="$4" body="$5"
  local file="$TMP_DIR/$name/$rel_path" output rc=0
  mkdir -p "$(dirname "$file")"
  printf '%s\n' "$body" > "$file"
  output="$(python3 "$LINTER" "$file" 2>&1)" || rc=$?
  if [ "$rc" -ne "$expected_rc" ]; then
    echo "FAIL: $name - expected exit $expected_rc, got $rc: $output"
    FAIL_COUNT=$((FAIL_COUNT + 1))
    return
  fi
  if [ -n "$needle" ] && ! grep -Fq -- "$needle" <<<"$output"; then
    echo "FAIL: $name - expected output to contain '$needle', got: $output"
    FAIL_COUNT=$((FAIL_COUNT + 1))
    return
  fi
  echo "PASS: $name"
  PASS_COUNT=$((PASS_COUNT + 1))
}

# 1. The #1812 defect: indented prose between two checklists ends the first.
expect_lint "indented_prose_between_checklists_ends_list" 0 "" \
"The review runs three checks:

   - First check.
   - Second check.
   - Third check.

   Before the PR is opened, verify:

   - Unrelated item one.
   - Unrelated item two."

# 2. Same shape with unindented prose already ended the list (unchanged).
expect_lint "unindented_prose_between_checklists_ends_list" 0 "" \
"The review runs three checks:

- First check.
- Second check.
- Third check.

Before the PR is opened, verify:

- Unrelated item one.
- Unrelated item two."

# 3. A continuation paragraph indented to the content column stays in the
#    item, and the items after it are still counted.
expect_lint "content_column_paragraph_is_continuation" 0 "" \
"Follow these three steps:

- Step one.

  More detail about step one, part of the same item.

- Step two.
- Step three."

# 4. Ordered lists use the wider marker: content column is after '1. '.
expect_lint "ordered_list_content_column_paragraph" 0 "" \
"Follow these three steps:

1. Step one.

   Detail for step one at the content column.

2. Step two.
3. Step three."

# 5. Indented continuation lines with no blank line still continue the item.
expect_lint "lazy_indented_continuation_kept" 0 "" \
"There are two rules:

- Rule one wraps
 onto an indented line.
- Rule two."

# 5b. Extra spaces after the marker widen the content column: prose indented
#     less than the item text still ends the list.
expect_lint "extra_space_marker_prose_ends_list" 0 "" \
"The review runs three checks:

-   First check.
-   Second check.
-   Third check.

  Before the PR is opened, verify:

-   Unrelated item one.
-   Unrelated item two."

# 5c. A paragraph indented for a nested sub-item stays inside the list.
expect_lint "nested_item_paragraph_is_continuation" 0 "" \
"There are two rules:

- Rule one.
  - Sub-point.

    Detail for the sub-point.

- Rule two."

# 6. A real disagreement is still reported, prose boundary or not.
expect_lint "real_disagreement_still_reported" 1 "stated 'three checks' but found 2 items" \
"The review runs three checks:

   - First check.
   - Second check.

   Before the PR is opened, verify:

   - Unrelated item one."

# 7. Inline suppression still silences a finding.
expect_lint "suppression_still_honoured" 0 "" \
"The review runs three checks: <!-- markdown-heuristic-disable COUNT001 -->

- First check.
- Second check."

# 8. #2284: a CHANGELOG.md entry whose prose says "134 rules", followed by a
#    different number of entries, is not a COUNT001 finding.
CHANGELOG_ENTRIES="## [Unreleased]

### Fixed

- The stylesheet audit now expands to 134 rules once @media blocks are counted.
- Second unrelated entry.
- Third unrelated entry."

expect_lint_at "changelog_entry_prose_not_counted" "CHANGELOG.md" 0 "" \
"$CHANGELOG_ENTRIES"

# 9. #2284: the same holds for a fragment under changelog.d/.
expect_lint_at "changelog_fragment_prose_not_counted" \
"changelog.d/2284.fixed.example.md" 0 "" \
"- The stylesheet audit now expands to 134 rules once @media blocks are counted.
- Second unrelated entry.
- Third unrelated entry."

# 10. Control for 8: the same content in a spec still fails, so the skip is
#     bound to the changelog path and not to the content.
expect_lint_at "spec_with_changelog_content_still_counted" \
"docs/specs/developments/example/1_example_specs.md" 1 \
"stated '134 rules' but found 2 items" \
"$CHANGELOG_ENTRIES"

# 11. #2284: a spec whose count phrase disagrees with its list still fails.
expect_lint_at "spec_count_mismatch_still_reported" \
"docs/specs/developments/example/1_example_specs.md" 1 \
"stated 'three acceptance criteria' but found 2 items" \
"## Acceptance Criteria

This change has three acceptance criteria:

- First criterion.
- Second criterion."

# 12. #2284: a directory merely containing "changelog.d" in a longer name is
#     not a fragment directory, so COUNT001 still runs there.
expect_lint_at "changelog_d_lookalike_dir_still_counted" \
"notchangelog.d/example.md" 1 "stated 'three checks' but found 2 items" \
"The review runs three checks:

- First check.
- Second check."

echo
echo "Passed: $PASS_COUNT"
echo "Failed: $FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
