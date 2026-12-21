#!/usr/bin/env bash
# workflow-portfolio-scan-parts.sh — split runner for test-workflow-portfolio-scan.py.
#
# Sourced (never executed) by test-workflow-portfolio-scan.sh and
# test-workflow-portfolio-scan-2.sh … -4.sh. The Python fixture suite took about
# 580 s locally as one suite, 20 s under the 600 s per-suite CI cap
# (SUITE_TIMEOUT_SECONDS), and timed out on slower runners (#2341). Its
# test methods now run across the parts listed in portfolio_scan_part_tests.
#
# test-workflow-portfolio-scan.py itself is not edited: the selected-YAML parity
# fixture (tests/fixtures/1993-selected-yaml-parity.json) pins its line numbers.
# Each part instead passes its test names to unittest. Before running, every part
# checks that each test in the .py (any TestCase class) is assigned to exactly
# one part, so a new upstream test cannot silently stop running: assign it to
# the last part. test-workflow-portfolio-scan-partition.sh proves that check.

PORTFOLIO_SCAN_PART_COUNT=4

# portfolio_scan_part_tests <part> — print the part's tests as Class.method, one
# per line. Parts follow source order and balance measured durations so each stays
# well under the cap.
portfolio_scan_part_tests() {
  case "$1" in
    1)
      # Scan budget, configuration, reader and lane gates.
      printf '%s\n' \
        Fixture.test_large_history_and_growth \
        Fixture.test_budget_matrix_and_reserve \
        Fixture.test_config_validation \
        Fixture.test_effective_project_scope_and_empty_owner \
        Fixture.test_local_only_workflow_branch_full_and_partial \
        Fixture.test_priority_due_date_creation_and_ordering_guards \
        Fixture.test_tool_fix_and_overlap_gates_before_lane_caps \
        Fixture.test_unreadable_reset_other_consumers \
        Fixture.test_midscan_atomic_and_errors \
        Fixture.test_cache_types_and_malformed_cursor \
        Fixture.test_fallback_identity_escape_archived_cap \
        Fixture.test_type_precedence_framework_and_pr
      ;;
    2)
      # Snapshots, bounded start, dependency contract and producer boundaries.
      printf '%s\n' \
        Fixture.test_snapshot_artifact_scope_before_reads \
        Fixture.test_snapshot_repository_ownership \
        Fixture.test_snapshot_batch_repo_selection_and_doc_stage \
        Fixture.test_snapshot_planted_scope_violation \
        Fixture.test_snapshot_membership_and_pr_completeness \
        Fixture.test_same_window_bounded_start_and_epic \
        Fixture.test_local_and_tracker_dependency_contract \
        Fixture.test_mixed_dependency_members_preserved \
        Fixture.test_dependency_producer_boundaries
      ;;
    3)
      # Dependency declarations, tracker fields and descriptive producers.
      printf '%s\n' \
        Fixture.test_committed_none_declaration_compatibility \
        Fixture.test_none_explanations_preserve_other_sources \
        Fixture.test_tracker_dependency_field_absence_and_unknown \
        Fixture.test_malformed_dependency_field_atomicity \
        Fixture.test_bounded_dependency_field_consumer_compatibility \
        Fixture.test_dependency_field_framing_cache_epoch \
        Fixture.test_wrapped_dependency_source_completeness \
        Fixture.test_dependency_paragraph_boundaries_and_existing_wraps \
        Fixture.test_committed_non_none_declaration_compatibility \
        Fixture.test_descriptive_dependencies_actual_producers
      ;;
    4)
      # Mixed continuations, review-fix lanes and stale backlog reconciliation.
      printf '%s\n' \
        Fixture.test_mixed_continuation_member_grammar \
        Fixture.test_mixed_continuation_actual_producers \
        Fixture.test_dependency_private_framing_rejection \
        Fixture.test_review_fix_loop_lane_composition \
        Fixture.test_merged_implementation_reconciles_stale_backlog \
        Fixture.test_retained_document_branches_and_stale_backlog
      ;;
    *) return 1 ;;
  esac
}

# portfolio_scan_check_partition <py> — exit non-zero, listing every problem,
# unless each test unittest.main would run from <py> (every TestCase class, as
# Class.method) is assigned to exactly one part and every assigned name exists.
portfolio_scan_check_partition() {
  local py="$1" index assigned=""
  index=1
  while [ "$index" -le "$PORTFOLIO_SCAN_PART_COUNT" ]; do
    assigned="$assigned$(portfolio_scan_part_tests "$index")"$'\n'
    index=$((index + 1))
  done
  PORTFOLIO_SCAN_ASSIGNED="$assigned" python3 - "$py" <<'PY'
import collections
import importlib.util
import os
import sys
import unittest

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('portfolio_scan_tests', sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def flatten(suite):
    for item in suite:
        if isinstance(item, unittest.TestSuite):
            yield from flatten(item)
        else:
            yield item


# The same discovery unittest.main uses when run with no test names.
prefix = module.__name__ + '.'
defined = {test.id()[len(prefix):] if test.id().startswith(prefix) else test.id()
           for test in flatten(unittest.defaultTestLoader.loadTestsFromModule(module))}
assigned = [name for name in os.environ['PORTFOLIO_SCAN_ASSIGNED'].split() if name]
counts = collections.Counter(assigned)
problems = []
problems += [f'unassigned test: {name}' for name in sorted(defined - set(counts))]
problems += [f'assigned but not defined: {name}' for name in sorted(set(counts) - defined)]
problems += [f'assigned to {count} parts: {name}' for name, count in sorted(counts.items()) if count > 1]
if problems:
    print(f'workflow-portfolio-scan-parts.sh: partition does not match {os.path.basename(sys.argv[1])}:', file=sys.stderr)
    for problem in problems:
        print('  ' + problem, file=sys.stderr)
    sys.exit(1)
PY
}

# run_workflow_portfolio_scan_part <part> <tests-dir> — verify the partition,
# then replace the shell with unittest running only this part's tests.
run_workflow_portfolio_scan_part() {
  local part="$1" tests_dir="$2" name
  local py="$tests_dir/test-workflow-portfolio-scan.py"
  portfolio_scan_check_partition "$py" || return 1
  local selectors=()
  while IFS= read -r name; do
    [ -n "$name" ] && selectors+=("$name")
  done < <(portfolio_scan_part_tests "$part")
  [ "${#selectors[@]}" -gt 0 ] || {
    printf 'workflow-portfolio-scan-parts.sh: part %s has no tests\n' "$part" >&2
    return 1
  }
  exec python3 "$py" ${selectors[@]+"${selectors[@]}"}
}
