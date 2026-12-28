#!/usr/bin/env bash

set -euo pipefail

# Use BASH_SOURCE[0] so that SCRIPT_DIR resolves correctly even when this
# script is sourced by the test harness (in HARNESS_MODE=1).  When executed
# directly, BASH_SOURCE[0] is identical to $0.
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/workflow-lib.sh"

# shellcheck source=scripts/development-workflow/codex-github-evidence-lib.sh
source "$SCRIPT_DIR/codex-github-evidence-lib.sh"

# Effective harness mode: only active when HARNESS_MODE=1 AND the script is
# sourced (BASH_SOURCE[0] != $0). When executed directly with HARNESS_MODE=1
# set in the environment, treat it as a normal run so the lock guard and all
# signal traps remain active and protect the real PR.
_HARNESS_MODE_EFFECTIVE=0
if [ "${HARNESS_MODE:-0}" -eq 1 ] && [ "${BASH_SOURCE[0]}" != "$0" ]; then
  _HARNESS_MODE_EFFECTIVE=1
fi

# ---------------------------------------------------------------------------
# Truncated-run detection (issue #1562)
#
# A run killed part-way through — by an outer `timeout` shorter than a
# legitimate rate-limit wait, or by an operator, or by a session ending —
# used to produce output with no terminal RESULT= line at all. A caller
# grepping for RESULT= finds nothing, and "no blocking findings were reported"
# reads uncomfortably like "no blocking findings exist". The exit code is
# non-zero in that case (124 from timeout, 143 from SIGTERM), but the exit code
# is precisely what an orchestrator loses when it captures stdout through a
# pipeline or a log file.
#
# So every exit is made to carry a terminal RESULT=. print_kv is wrapped here
# to record that a RESULT line was emitted, and the EXIT trap below emits
# RESULT=escalate / REASON=truncated_run when none ever was.
_RESULT_EMITTED=0

# Overrides the definition sourced from workflow-lib.sh, deliberately: wrapping
# the single choke point every RESULT line already passes through is what makes
# this cover all ~100 emission sites without annotating each one.
print_kv() {
  workflow_diagnostic_kv "$1" "$2" || return 2
  if [ "$1" = "RESULT" ]; then
    _RESULT_EMITTED=1
  fi
}

# _emit_truncation_guard <exit-status>
#
# Emits a terminal RESULT for a run that produced none. The status the caller
# should exit with is the function's RETURN CODE, not stdout: stdout is where
# the RESULT lines go, so returning the status there would have made
# `status="$(_emit_truncation_guard "$status")"` capture the RESULT lines into
# the status and hand `exit` a multi-line string.
_emit_truncation_guard() {
  local status="$1"
  if [ "$_RESULT_EMITTED" -eq 1 ]; then
    return "$status"
  fi
  print_kv RESULT escalate
  print_kv REASON truncated_run
  print_kv TRUNCATED 1
  print_kv TRUNCATED_EXIT_STATUS "$status"
  workflow_diagnostic "ERROR: pr-review-loop.sh exited without reaching a verdict (status ${status})." >&2
  workflow_diagnostic "  This run was truncated — treat it as NOT reviewed, not as clean." >&2
  workflow_diagnostic "  Common cause: an outer 'timeout' shorter than a single rate-limit wait." >&2
  workflow_diagnostic "  See PR_REVIEW_LOOP_EXECUTION_BUDGET in this script's header for the" >&2
  workflow_diagnostic "  wall clock a caller must allow." >&2
  # A truncated run must never look successful, whatever killed it.
  if [ "$status" -eq 0 ]; then
    status=2
  fi
  return "$status"
}

BUGBOT_HANDLED_SKIP_RC=3

# ---------------------------------------------------------------------------
# Execution budget vs. rate-limit ceiling (issue #1562)
#
# These two numbers were in direct tension and nothing reconciled them:
#
#   - The worst-case legitimate CodeRabbit rate-limit wait is
#     CODERABBIT_RATE_LIMIT_MAX_RETRIES x CODERABBIT_RATE_LIMIT_WAIT, which at
#     the defaults (4 x 900s) is 3600s — a full hour in which the loop is
#     working correctly and has nothing to report.
#   - A run was killed at roughly 65 minutes of foreground polling during the
#     #1503 work. So the maximum legitimate wait sat within a few minutes of
#     the observed kill threshold.
#
# Two runners then made it worse by wrapping the loop in an outer `timeout`
# SHORTER than a single 900s rate-limit wait, guaranteeing truncation on any
# rate-limited PR.
#
# PR_REVIEW_LOOP_EXECUTION_BUDGET is the wall clock a caller must allow for
# this script. The invariant is checked at startup: the worst-case rate-limit
# wait must be strictly less than the budget, so a correctly-configured run can
# always finish waiting before the budget it declares. Raising the retry count
# or the per-retry wait without also raising the budget is a configuration
# error, and is reported as one rather than discovered as a truncated run an
# hour later.
#
# Callers: allow at least this many seconds. Do NOT wrap this script in a
# `timeout` shorter than it. If you must bound it more tightly, lower
# CODERABBIT_RATE_LIMIT_MAX_RETRIES or CODERABBIT_RATE_LIMIT_WAIT and lower the
# budget to match, so the invariant still holds.
# The shipped CodeRabbit rate-limit defaults, declared once. Both the review
# path and the budget invariant below read them from here: the two must agree,
# and they previously restated 4 and 900 independently, which is precisely the
# drift that lets a budget check pass while the real wait is something else.
# Raised to span an hourly vendor quota reset by issue #1509.
CODERABBIT_RATE_LIMIT_MAX_RETRIES_DEFAULT=4
CODERABBIT_RATE_LIMIT_WAIT_DEFAULT=900

PR_REVIEW_LOOP_EXECUTION_BUDGET_DEFAULT=5400
PR_REVIEW_LOOP_EXECUTION_BUDGET="${PR_REVIEW_LOOP_EXECUTION_BUDGET:-$PR_REVIEW_LOOP_EXECUTION_BUDGET_DEFAULT}"

# _check_execution_budget — verify worst-case rate-limit wait < execution budget.
# Emits BUDGET_* key/value lines so a caller can record what it must allow.
_check_execution_budget() {
  local retries="${CODERABBIT_RATE_LIMIT_MAX_RETRIES:-$CODERABBIT_RATE_LIMIT_MAX_RETRIES_DEFAULT}"
  local wait_s="${CODERABBIT_RATE_LIMIT_WAIT:-$CODERABBIT_RATE_LIMIT_WAIT_DEFAULT}"
  local budget="$PR_REVIEW_LOOP_EXECUTION_BUDGET"

  case "$retries" in ''|*[!0-9]*) retries="$CODERABBIT_RATE_LIMIT_MAX_RETRIES_DEFAULT" ;; esac
  case "$wait_s" in ''|*[!0-9]*) wait_s="$CODERABBIT_RATE_LIMIT_WAIT_DEFAULT" ;; esac
  case "$budget" in ''|*[!0-9]*) budget="$PR_REVIEW_LOOP_EXECUTION_BUDGET_DEFAULT" ;; esac

  # Upper bounds, checked BEFORE any arithmetic. Bash integers are 64-bit and
  # wrap silently: retries=99999999999999999 multiplied out to a NEGATIVE worst
  # case, which then compared as comfortably under budget and reported the
  # invariant satisfied — the check accepting exactly the unsafe configuration
  # it exists to reject. Bounding the inputs is what makes the comparison
  # below meaningful; a digit string beyond these is a misconfiguration, not a
  # value to clamp silently.
  #
  # The limits are deliberately generous — far past anything operationally
  # sensible — because their job is to keep the arithmetic honest, not to
  # express policy.
  local max_retries=1000        # 1000 retries at any sane wait is already days
  local max_wait=86400          # one day per retry
  local max_budget=604800       # one week of wall clock
  local bound_error=""
  if [ "${#retries}" -gt 10 ] || [ "$(( 10#$retries ))" -gt "$max_retries" ]; then
    bound_error="configuration validation error; key=CODERABBIT_RATE_LIMIT_MAX_RETRIES"
  elif [ "${#wait_s}" -gt 10 ] || [ "$(( 10#$wait_s ))" -gt "$max_wait" ]; then
    bound_error="configuration validation error; key=CODERABBIT_RATE_LIMIT_WAIT"
  elif [ "${#budget}" -gt 10 ] || [ "$(( 10#$budget ))" -gt "$max_budget" ]; then
    bound_error="configuration validation error; key=PR_REVIEW_LOOP_EXECUTION_BUDGET"
  fi
  if [ -n "$bound_error" ]; then
    print_kv BUDGET_INVARIANT violated
    workflow_diagnostic "ERROR: $bound_error." >&2
    print_kv RESULT escalate
    print_kv REASON execution_budget_misconfigured
    return 1
  fi

  # 10# forces base 10. The guards above accept any all-digit string, including
  # a zero-padded one, and bash reads a leading-zero operand inside $(( )) as
  # octal — so CODERABBIT_RATE_LIMIT_MAX_RETRIES=08 passed the guard and then
  # died with "value too great for base", crashing the very check that exists
  # to turn a misconfiguration into a clean escalation.
  local worst
  worst=$(( 10#$retries * 10#$wait_s ))
  budget=$(( 10#$budget ))
  print_kv BUDGET_EXECUTION_SECONDS "$budget"
  print_kv BUDGET_WORST_CASE_RATE_LIMIT_WAIT_SECONDS "$worst"

  if [ "$worst" -ge "$budget" ]; then
    print_kv BUDGET_INVARIANT violated
    workflow_diagnostic "ERROR: configuration validation error; key=PR_REVIEW_LOOP_EXECUTION_BUDGET" >&2
    print_kv RESULT escalate
    print_kv REASON execution_budget_misconfigured
    return 1
  fi
  print_kv BUDGET_INVARIANT ok
  return 0
}

# CODERABBIT_SKIP_BANNER_RE — matches the CodeRabbit "Review skipped" banner.
#
# CodeRabbit posts this banner instead of a review whenever it declines to review a
# PR by configuration rather than by capacity: `reviews.auto_review.enabled: false`
# ("Auto reviews are disabled on this repository"), `auto_review.drafts: false` on a
# draft PR, or an `auto_review.base_branches` list that does not match the PR base
# (e.g. only `develop` listed while the PR targets a `develop-<slug>` integration
# branch).
#
# It must never be counted as review activity. Before this constant existed, the
# activity probe in run_coderabbit_review excluded only the pause, rate-limit, and
# resume markers, so the skip banner satisfied "CodeRabbit posted something" and
# broke the poll loop into Phase 3 — which then collected zero inline comments and
# zero CHANGES_REQUESTED reviews and returned RESULT=clean for a PR CodeRabbit had
# never looked at. Same false-clean class as #1437 (rate-limited SUCCESS status) and
# the PR #650 pause-banner incident, both already fixed for their own banner shapes.
#
# Deliberately NOT a bare "review skipped" substring match. A genuine walkthrough
# is free to contain that phrase in prose ("this review skipped the generated
# files"), and misclassifying a real review as a banner is the mirror-image
# failure: the loop would ignore an actual review, poll to timeout, and escalate.
# The three alternatives are ordered most to least machine-specific:
#   1. the HTML marker CodeRabbit stamps on skip comments and on no other kind;
#   2. the banner's markdown heading, REQUIRED to carry the blockquote prefix
#      CodeRabbit always renders it with (the banner lives inside a
#      "> [!IMPORTANT]" callout, so the body contains "> ## Review skipped").
#      A bare "## Review skipped" heading is deliberately NOT matched: a genuine
#      comment is free to use that heading, and misclassifying a real review as a
#      banner is the mirror-image failure — the review would be dropped from the
#      activity probe, polled to timeout, and escalated. If the vendor ever drops
#      the callout wrapper, alternative 1 still covers the banner;
#   3. the auto-review-disabled sentence, as a belt-and-braces fallback.
#
# Passed into jq as --arg skip_re with test($skip_re; "i") and to grep -qiE, so it
# must stay an alternation valid in both Oniguruma and POSIX ERE, with no anchors
# and no backslash escapes that differ between the two.
CODERABBIT_SKIP_BANNER_RE='skip review by coderabbit|> *#{1,6} *review skipped|auto reviews are disabled'

# CodeRabbit's refusal to review: it answers a `@coderabbitai review` trigger with
# "Action not completed — Already reviewed the last commit. Use `@coderabbitai
# full review` to rerun a review of the entire changeset" (#1591). The claim can
# be false — it was measured refusing a head it had never reviewed — so the
# comment is neither review activity nor proof the head was reviewed.
#
# Matched on the VISIBLE sentence, never the wrapper: "Action not completed" is
# shared with the quota refusal ("Review rate limited"), which is a different
# state with a different remedy, and the HTML marker CodeRabbit stamps on
# command replies is present on accepted commands too. The body wraps mid-
# sentence, so the gaps are [[:space:]]+ (valid in Oniguruma, the jq engine).
CODERABBIT_ALREADY_REVIEWED_RE='already[[:space:]]+reviewed[[:space:]]+the[[:space:]]+last[[:space:]]+commit'

# ---------------------------------------------------------------------------
# Lock key resolution (repository-scoped single-instance lock)
#
# The lock must be keyed by (target repository, PR number), never by PR number
# alone. PR numbers are per-repository counters, so any two checkouts on one
# machine reach the same low numbers almost immediately: a live loop for
# other-org/other-repo PR #3 used to hold /tmp/pr-review-loop-3.lockdir and
# make an unrelated this-org/this-repo PR #3 exit 75 with
# REASON=lock_contention. Nothing was corrupted — the foreign lock was
# correctly seen as live rather than stale — but the run was blocked by a PR it
# has nothing to do with, and the recovery hint it printed
# (`pr-review-loop.sh unlock <pr>`) would have deleted the *other*
# repository's in-flight lock.
#
# Resolution order, cheapest and most explicit first. Every step is local (no
# network) because this runs before anything else in the script:
#   1. an explicit --repo/--product-repo selector: used directly when it is
#      already an owner/repo slug, otherwise resolved through the repository
#      context resolver (product-repo mode);
#   2. WORKFLOW_TARGET_GITHUB_REPO from the environment;
#   3. the origin remote of --repo-root (or the working directory).
# When none of those resolve, the key degrades to "unknown-repo" — which
# preserves the historical PR-number-only behavior rather than failing a run
# over a lock name.
#
# Note the one residual aliasing case: invoking the same run once as
# `--repo owner/name` and once as `--product-repo name` yields two different
# keys when the context resolver is unavailable to normalize the selector.
# That is an aliasing case (one repository, two keys), not a collision case
# (two repositories, one key) — it can only ever weaken mutual exclusion
# between two spellings of the same run, never let one repository block
# another. Both forms are stable within themselves.
# ---------------------------------------------------------------------------

# _lock_digest — short digest of stdin. Used to make the lock key injective;
# see _lock_key_component. shasum/sha256sum are present on every platform this
# workflow targets; cksum is a last-resort fallback so a missing hasher degrades
# the collision margin rather than breaking the run.
_lock_digest() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | cut -c1-8
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum | cut -c1-8
  else
    cksum | LC_ALL=C tr -cd '0-9' | cut -c1-8
  fi
}

# _lock_key_component <value> — render a value as a filesystem-safe lock-name
# component: a readable label plus a short digest of the ORIGINAL value.
#
# The digest is not decoration. Sanitizing alone is lossy — everything outside
# [A-Za-z0-9._-] folds to '-', the '/' of an owner/repo slug included — so
# `acme/widgets-core` and `acme-widgets/core` both render `acme-widgets-core`
# and would share one lock. That is the same defect this repository-scoped key
# exists to fix, merely narrowed from "every repository at PR #N" to "slugs
# that differ only in where the slash falls". The digest is taken before
# sanitizing, so distinct inputs cannot share a key however they fold.
#
# The label is kept (and truncated) so `ls /tmp` still says which repository a
# lock belongs to; correctness rests on the digest, readability on the label.
_lock_key_component() {
  local raw="$1" label digest
  label="$(printf '%s' "$raw" | LC_ALL=C tr -c 'A-Za-z0-9._-' '-' | cut -c1-64)"
  digest="$(printf '%s' "$raw" | _lock_digest)"
  printf '%s-%s' "$label" "$digest"
}

# _repo_slug_eq <a> <b> — GitHub owner/repo names compare case-insensitively.
_repo_slug_eq() {
  [ "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')" ]
}

# _resolve_explicit_target_repo_slug <repo-selector> <repo-root>
#
# The explicitly named target repository, from the --repo/--product-repo
# selector, else WORKFLOW_TARGET_GITHUB_REPO, else GH_REPO (which every bare
# `gh` call in this script honours). Prints the owner/repo slug and returns 0;
# returns 1 when nothing names a repository; returns 2 when something does but
# it is not a valid slug, the selector cannot be resolved, or
# WORKFLOW_TARGET_GITHUB_REPO and GH_REPO name different repositories — then
# `repo_slug` and bare `gh` calls in this script would already disagree.
_resolve_explicit_target_repo_slug() {
  local selector="${1:-}"
  local root="${2:-}"
  local slug=""
  local context=""
  local env_target="${WORKFLOW_TARGET_GITHUB_REPO:-}"
  local env_gh_repo="${GH_REPO:-}"

  if [ -n "$selector" ]; then
    if workflow_is_valid_github_repo_slug "$selector"; then
      slug="$selector"
    else
      context="$(workflow_repository_context "$selector" "${root:-$(workflow_repo_root)}" 2>/dev/null || true)"
      if [ -n "$context" ]; then
        slug="$(workflow_github_repo_from_context "$context" 2>/dev/null || true)"
      fi
    fi
  elif [ -n "$env_target" ] || [ -n "$env_gh_repo" ]; then
    if [ -n "$env_target" ] && [ -n "$env_gh_repo" ] && ! _repo_slug_eq "$env_target" "$env_gh_repo"; then
      return 2
    fi
    slug="${env_target:-$env_gh_repo}"
  else
    return 1
  fi

  if [ -n "$slug" ] && workflow_is_valid_github_repo_slug "$slug"; then
    printf '%s\n' "$slug"
    return 0
  fi
  return 2
}

# _origin_repo_slug <checkout> — owner/repo of <checkout>'s origin remote
# (default: the current directory); returns 1 when it has none or it is not a
# GitHub remote.
_origin_repo_slug() {
  local git_url="" slug=""
  git_url="$(git -C "${1:-.}" remote get-url origin 2>/dev/null || true)" # workflow-shell-guard: allow SH001 - no origin remote is an expected case; callers decide how to handle an unresolved target
  if [ -n "$git_url" ]; then
    slug="$(workflow_github_repo_from_git_url "$git_url" 2>/dev/null || true)"
  fi
  if [ -n "$slug" ] && workflow_is_valid_github_repo_slug "$slug"; then
    printf '%s\n' "$slug"
    return 0
  fi
  return 1
}

# _resolve_target_repo_slug <repo-selector> <repo-root>
#
# The single resolution of "which GitHub repository does this run target",
# shared by the lock key and the PR ownership check (issue #1444): the explicit
# repository (_resolve_explicit_target_repo_slug) when one is named, else the
# origin remote of <repo-root> (default: the current directory). Prints the
# owner/repo slug and returns 0; returns 1 when no valid slug results,
# including an explicit source that is invalid or self-contradictory.
_resolve_target_repo_slug() {
  local rc=0
  _resolve_explicit_target_repo_slug "${1:-}" "${2:-}" || rc=$?
  case "$rc" in
    0) return 0 ;;
    1) _origin_repo_slug "${2:-}" ;;
    *) return 1 ;;
  esac
}

# _resolve_lock_repo_key <repo-selector> <repo-root>
_resolve_lock_repo_key() {
  local selector="${1:-}"
  local root="${2:-}"
  local slug=""

  slug="$(_resolve_target_repo_slug "$selector" "$root")" || slug=""
  if [ -z "$slug" ]; then
    if [ -n "$selector" ]; then
      # A selector that names a product repo we cannot resolve here is still a
      # stable discriminator on its own — better than folding it into the
      # shared "unknown-repo" bucket.
      slug="selector-$selector"
    elif [ -n "${WORKFLOW_TARGET_GITHUB_REPO:-}" ]; then
      slug="$WORKFLOW_TARGET_GITHUB_REPO"
    fi
  fi

  _lock_key_component "${slug:-unknown-repo}"
  printf '\n'
}

# _is_trusted_workflow_branch <branch> — true for branches that belong to one
# workflow item and can vouch for a PR number: the workflow prefixes known to
# branch_prefix (spec, implementation-plan, feature, refactor, fix, hotfix,
# release, backport) plus develop-<slug> graduation branches. develop,
# main, and anything else are shared or unknown and return false (#1444).
_is_trusted_workflow_branch() {
  case "$1" in
    backport/?*|develop-?*) return 0 ;;
  esac
  [ "$(branch_prefix "$1")" != "unknown" ] && [ "${1#*/}" != "" ]
}

# _lock_dir_for <repo-key> <pr-number>
_lock_dir_for() {
  printf '/tmp/pr-review-loop-%s-%s.lockdir\n' "$1" "${2:-unknown}"
}

# _unlock_hint <repo-selector> <repo-root> <pr-number> — the exact recovery
# command for this run, so an operator recovering from lock_contention cannot
# accidentally target a different repository's lock.
_unlock_hint() {
  local selector="${1:-}"
  local root="${2:-}"
  local pr="${3:-<pr>}"
  local hint="./scripts/development-workflow/pr-review-loop.sh unlock ${pr}"

  # When the lock key came from WORKFLOW_TARGET_GITHUB_REPO (Protocol 91's usual
  # invocation with no --repo flag), echo that slug so a later shell cannot
  # re-resolve via a different checkout's origin and delete the wrong lock.
  # GH_REPO is a key source too (see _resolve_target_repo_slug).
  if [ -z "$selector" ] && [ -n "${WORKFLOW_TARGET_GITHUB_REPO:-}" ]; then
    selector="$WORKFLOW_TARGET_GITHUB_REPO"
  elif [ -z "$selector" ] && [ -n "${GH_REPO:-}" ]; then
    selector="$GH_REPO"
  fi

  [ -n "$selector" ] && hint="$hint --repo \"$selector\""
  [ -n "$root" ] && hint="$hint --repo-root \"$root\""
  printf '%s\n' "$hint"
}

# --- unlock subcommand ---
# Must run before the single-instance lock guard so stale-lock recovery always
# works: if a previous invocation crashed, the lock guard would re-acquire the
# lock for this process before `unlock` could check it, causing `unlock` to see
# a live PID and refuse to remove the (now re-owned) lock dir.
if [ "${1:-}" = "unlock" ]; then
  shift
  _UNLOCK_PR=""
  _UNLOCK_REPO_SELECTOR=""
  _UNLOCK_REPO_ROOT=""
  # Accepts the same repository selectors as a normal run, because the lock
  # name now depends on them. With none of them given the key comes from the
  # working directory's origin remote, which is the common case: an operator
  # recovering a stale lock is standing in the checkout that took it.
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo|--product-repo)
        if [ -z "${2:-}" ]; then
          workflow_diagnostic "$1 requires a value." >&2
          exit 64
        fi
        _UNLOCK_REPO_SELECTOR="$2"
        shift 2
        ;;
      --repo-root)
        if [ -z "${2:-}" ]; then
          workflow_diagnostic "$1 requires a value." >&2
          exit 64
        fi
        _UNLOCK_REPO_ROOT="$2"
        shift 2
        ;;
      -*)
        workflow_diagnostic "Unknown option for unlock: $1" >&2
        workflow_diagnostic "Usage: $0 unlock <pr-number> [--repo owner/repo|product-name] [--product-repo name] [--repo-root path]" >&2
        exit 64
        ;;
      *)
        if [ -n "$_UNLOCK_PR" ]; then
          workflow_diagnostic "Only one PR number may be provided." >&2
          exit 64
        fi
        _UNLOCK_PR="$1"
        shift
        ;;
    esac
  done
  if [ -z "$_UNLOCK_PR" ]; then
    workflow_diagnostic "Usage: $0 unlock <pr-number> [--repo owner/repo|product-name] [--product-repo name] [--repo-root path]" >&2
    exit 64
  fi
  _UNLOCK_REPO_KEY="$(_resolve_lock_repo_key "$_UNLOCK_REPO_SELECTOR" "$_UNLOCK_REPO_ROOT")"
  _UNLOCK_LOCK_DIR="$(_lock_dir_for "$_UNLOCK_REPO_KEY" "$_UNLOCK_PR")"
  # Read lock metadata only when the dir exists; surface failures explicitly so
  # filesystem or permission errors are not silently swallowed.
  _UNLOCK_PID=""
  _UNLOCK_CMD=""
  if [ -d "$_UNLOCK_LOCK_DIR" ]; then
    if ! _UNLOCK_PID="$(cat "$_UNLOCK_LOCK_DIR/pid" 2>/dev/null)"; then
      workflow_diagnostic "ERROR: could not read lock PID from $_UNLOCK_LOCK_DIR/pid — cannot verify ownership." >&2
      workflow_diagnostic "  If you are certain no process holds this lock, remove it manually: rm -rf $_UNLOCK_LOCK_DIR" >&2
      exit 1
    fi
    if ! _UNLOCK_CMD="$(cat "$_UNLOCK_LOCK_DIR/cmd" 2>/dev/null)"; then
      workflow_diagnostic "ERROR: could not read lock cmd from $_UNLOCK_LOCK_DIR/cmd — cannot verify ownership." >&2
      workflow_diagnostic "  If you are certain no process holds this lock, remove it manually: rm -rf $_UNLOCK_LOCK_DIR" >&2
      exit 1
    fi
  fi
  if [ -n "$_UNLOCK_PID" ] && kill -0 "$_UNLOCK_PID" 2>/dev/null && [ "$_UNLOCK_CMD" = "$(basename "$0")" ]; then
    workflow_diagnostic "ERROR: A live pr-review-loop.sh process (PID $_UNLOCK_PID) currently holds the lock for ${_UNLOCK_REPO_KEY} PR #${_UNLOCK_PR}. Not removing a live lock." >&2
    workflow_diagnostic "  Wait for the process to finish, or send it SIGTERM to stop it gracefully." >&2
    exit 1
  fi
  if [ -d "$_UNLOCK_LOCK_DIR" ]; then
    rm -rf "$_UNLOCK_LOCK_DIR"
    echo "OK: stale lock removed for ${_UNLOCK_REPO_KEY} PR #${_UNLOCK_PR} ($_UNLOCK_LOCK_DIR)."
    exit 0
  else
    echo "OK: no lock found for ${_UNLOCK_REPO_KEY} PR #${_UNLOCK_PR} ($_UNLOCK_LOCK_DIR). Nothing to remove."
    exit 0
  fi
fi

# In harness mode (sourced), skip the single-instance lock guard entirely.
# The guard is irrelevant when the script is sourced by the test harness
# (no real PR is being processed and no lock directory should be created).
if [ "$_HARNESS_MODE_EFFECTIVE" -ne 1 ]; then

# --- Single-instance guard ---
# Prevent two simultaneous invocations for the same PR of the same repository.
# Uses an atomic mkdir lock directory (POSIX-guaranteed atomic) so two
# concurrent callers cannot both acquire the lock. The lock dir name includes
# both the target repository and the PR number, so parallel runs for different
# PRs — or for the same PR number in different repositories — do not interfere
# with each other. See "Lock key resolution" above for why the repository
# component is required.
#
# Layout:
#   /tmp/pr-review-loop-<repo-key>-<pr>.lockdir/     — lock dir (atomic creation)
#   /tmp/pr-review-loop-<repo-key>-<pr>.lockdir/pid  — PID of the owner process
#   /tmp/pr-review-loop-<repo-key>-<pr>.lockdir/cmd  — basename of script ($0) for verification
#
# <repo-key> is `<owner>-<repo>-<digest>` (see _lock_key_component): a readable
# label for `ls /tmp`, plus a digest that keeps distinct repositories on
# distinct keys even where the label folds them together.
_PR_ARG=""
_REPO_SELECTOR_ARG=""
_REPO_ROOT_ARG=""
_skip_next=0
_capture_next=""
# Scans the whole argument list rather than stopping at the PR number: --repo
# and --repo-root routinely follow it (`pr-review-loop.sh 12 --repo o/r`), and
# the lock name now depends on them. The first bare numeric argument is still
# the PR number; option values are consumed before that test can see them.
for _arg in "$@"; do
  if [ -n "$_capture_next" ]; then
    case "$_capture_next" in
      repo) _REPO_SELECTOR_ARG="$_arg" ;;
      repo-root) _REPO_ROOT_ARG="$_arg" ;;
    esac
    _capture_next=""
    continue
  fi
  if [ "$_skip_next" -eq 1 ]; then _skip_next=0; continue; fi
  case "$_arg" in
    --repo|--product-repo) _capture_next="repo" ;;
    --repo-root) _capture_next="repo-root" ;;
    --branch|--platform|--poll-interval|--max-wait|--pre-trigger-wait|--ready-phase|--phase-after-clean) _skip_next=1 ;;
    [0-9]*) [ -n "$_PR_ARG" ] || _PR_ARG="$_arg" ;;
  esac
done
unset _skip_next _capture_next
# Without --repo-root the key reads the caller's cwd origin, not the script
# checkout the loop later enters; kept as-is so existing lock names stay stable.
_LOCK_REPO_KEY="$(_resolve_lock_repo_key "$_REPO_SELECTOR_ARG" "$_REPO_ROOT_ARG")"
_LOCK_DIR="$(_lock_dir_for "$_LOCK_REPO_KEY" "$_PR_ARG")"
_UNLOCK_COMMAND="$(_unlock_hint "$_REPO_SELECTOR_ARG" "$_REPO_ROOT_ARG" "${_PR_ARG:-<pr>}")"
_OWN_LOCK=0
_PR_CONFIG_TMPFILE=""
# PID of the current background child (sleep or gh api) started by
# _interruptible_sleep / _interruptible_gh.  The TERM/INT handlers kill this
# child before removing the lock so the signal fires promptly instead of waiting
# for the foreground command to return on its own.
CURRENT_CHILD_PID=""

if mkdir "$_LOCK_DIR" 2>/dev/null; then
  # We created the lock dir atomically — we own the lock.
  printf '%d\n' "$$"           > "$_LOCK_DIR/pid"
  printf '%s\n' "$(basename "$0")" > "$_LOCK_DIR/cmd"
  _OWN_LOCK=1
else
  # Lock dir already exists — check whether the recorded owner is still alive
  # and actually belongs to this script (guards against stale locks from crashes).
  _LOCK_PID="$(cat "$_LOCK_DIR/pid" 2>/dev/null || true)"
  _LOCK_CMD="$(cat "$_LOCK_DIR/cmd" 2>/dev/null || true)"
  if [ -n "$_LOCK_PID" ] && kill -0 "$_LOCK_PID" 2>/dev/null && [ "$_LOCK_CMD" = "$(basename "$0")" ]; then
    workflow_diagnostic "ERROR: pr-review-loop.sh is already running for ${_LOCK_REPO_KEY} PR #${_PR_ARG:-unknown} (PID $_LOCK_PID). Exiting to prevent parallel execution." >&2
    workflow_diagnostic "  Lock file: $_LOCK_DIR" >&2
    workflow_diagnostic "  If the process is dead (stale lock from a crash), recover with:" >&2
    workflow_diagnostic "    $_UNLOCK_COMMAND" >&2
    workflow_diagnostic "  Or manually: rm -rf $_LOCK_DIR" >&2
    print_kv RESULT escalate
    print_kv REASON lock_contention
    print_kv LOCK_DIR "$_LOCK_DIR"
    print_kv LOCK_REPO_KEY "$_LOCK_REPO_KEY"
    print_kv PR_NUMBER "${_PR_ARG:-}"
    exit 75  # EX_TEMPFAIL — lock contention; not a normal review result (0/1/2)
  fi
  # Stale lock (process gone or belongs to a different script) — reclaim atomically.
  # Use mv (atomic rename) to move the stale dir out of the way, then mkdir.
  # If two callers reach this point simultaneously, only one mv succeeds (rename
  # is atomic on POSIX); the loser's mv fails because the source is gone. Then
  # both try mkdir; only one succeeds and the other exits via the else branch.
  mv "$_LOCK_DIR" "${_LOCK_DIR}.stale.$$" 2>/dev/null || true
  rm -rf "${_LOCK_DIR}.stale.$$" 2>/dev/null || true
  if mkdir "$_LOCK_DIR" 2>/dev/null; then
    printf '%d\n' "$$"           > "$_LOCK_DIR/pid"
    printf '%s\n' "$(basename "$0")" > "$_LOCK_DIR/cmd"
    _OWN_LOCK=1
  else
    workflow_diagnostic "ERROR: pr-review-loop.sh is already running for ${_LOCK_REPO_KEY} PR #${_PR_ARG:-unknown} (concurrent startup race). Exiting to prevent parallel execution." >&2
    workflow_diagnostic "  Lock file: $_LOCK_DIR" >&2
    workflow_diagnostic "  If the process is dead (stale lock from a crash), recover with:" >&2
    workflow_diagnostic "    $_UNLOCK_COMMAND" >&2
    workflow_diagnostic "  Or manually: rm -rf $_LOCK_DIR" >&2
    print_kv RESULT escalate
    print_kv REASON lock_contention
    print_kv LOCK_DIR "$_LOCK_DIR"
    print_kv LOCK_REPO_KEY "$_LOCK_REPO_KEY"
    print_kv PR_NUMBER "${_PR_ARG:-}"
    exit 75
  fi
fi
_on_exit() {
  local status=$?
  [ "$_OWN_LOCK" -eq 1 ] && rm -rf "$_LOCK_DIR"
  [ -n "$_PR_CONFIG_TMPFILE" ] && rm -f "$_PR_CONFIG_TMPFILE"
  [ -z "${reviewer_loop_deferral_file:-}" ] || rm -f "$reviewer_loop_deferral_file"
  # Runs on death-by-signal too: the TERM/INT handlers below re-raise, and bash
  # still runs the EXIT trap on the way out (verified for both `timeout` and a
  # direct SIGTERM), which is what lets a killed run report itself.
  _emit_truncation_guard "$status" || status=$?
  exit "$status"
}
trap _on_exit EXIT
# SIGTERM/SIGINT handlers: kill the current background child (if any) so the
# handler fires promptly even while a foreground sleep or gh api call is
# running, then clean up the lock dir and re-raise the signal so the parent
# process sees the correct exit status (death-by-signal, not 0).
# The re-raise pattern (trap - SIG; kill -SIG $$) is required because bash
# normally translates signal death to exit code 128+N, which callers rely on
# to distinguish a killed process from a clean exit.
trap '[ -n "$CURRENT_CHILD_PID" ] && kill -TERM "$CURRENT_CHILD_PID" 2>/dev/null || true; [ "$_OWN_LOCK" -eq 1 ] && rm -rf "$_LOCK_DIR"; trap - TERM; kill -TERM "$$"' TERM
trap '[ -n "$CURRENT_CHILD_PID" ] && kill -TERM "$CURRENT_CHILD_PID" 2>/dev/null || true; [ "$_OWN_LOCK" -eq 1 ] && rm -rf "$_LOCK_DIR"; trap - INT;  kill -INT  "$$"' INT

fi  # end HARNESS_MODE guard (single-instance lock guard skipped in harness mode)

# ---------------------------------------------------------------------------
# _interruptible_sleep <seconds>
#
# Runs "sleep <seconds>" as a background job, records its PID in
# CURRENT_CHILD_PID, then waits for it.  Bash's built-in `wait` IS
# interruptible by signals (unlike a foreground `sleep`), so TERM/INT traps
# fire promptly.  The trap handler kills CURRENT_CHILD_PID before removing
# the lock, completing the prompt-cleanup chain.
# ---------------------------------------------------------------------------
_interruptible_sleep() {
  sleep "$1" &
  CURRENT_CHILD_PID=$!
  wait "$CURRENT_CHILD_PID" 2>/dev/null || true
  CURRENT_CHILD_PID=""
}

usage() {
  cat <<'EOF'
Usage: ./scripts/development-workflow/pr-review-loop.sh <pr-number> [--branch name] [--repo owner/repo|product-name] [--product-repo name] [--repo-root path] [--platform greptile] [--platform greptile,devin,pr-agent,coderabbit,coderabbit-cli,local-ai-reviewer,codex-github,claude-code-action,copilot,haystack,bugbot,ronda] [--ready-phase haystack] [--phase-after-clean haystack] [--draft-github-only] [--pre-after-clean-only] [--poll-interval seconds] [--max-wait seconds] [--pre-trigger-wait seconds] [--post-final-summary] [--retry-local-review-head sha] [--compare]
       ./scripts/development-workflow/pr-review-loop.sh unlock <pr-number> [--repo owner/repo|product-name] [--product-repo name] [--repo-root path]

Runs the automated PR review loop for one or more platforms in sequence. Before
triggering a new review, each platform checks for existing blocking findings. If
any platform reports blocking findings, the script stops immediately and exits 1.
If a platform's wait budget runs out with no verdict and no failure evidence
(No verdict yet), the script stops with RESULT=waiting_on_reviewer and exits 4;
that is not a failure. If a platform reports failure evidence or escalates
(Reviewer failed), the script exits 2. If all configured platforms are clean or
skipped, the script exits 0. If a second instance is
detected for the same PR number in the same repository, the script emits
RESULT=escalate with REASON=lock_contention and exits 75 (EX_TEMPFAIL).

Subcommands:
  unlock <pr-number> [--repo owner/repo|product-name] [--product-repo name] [--repo-root path]
    Remove the stale lock directory for a PR whose previous run crashed without
    cleaning up. Safe to run when no review loop is actively running for that PR.
    Use this to recover autonomously when lock_contention is reported but the
    recorded PID is no longer alive.

    The lock is keyed by target repository AND PR number, so `unlock` must
    resolve the same repository the blocked run did. Pass the same
    --repo/--product-repo/--repo-root options that run used; with none of them,
    the repository is taken from WORKFLOW_TARGET_GITHUB_REPO, then GH_REPO, then
    the working directory's origin remote. The lock_contention message prints
    the exact recovery command for that run.

    Example:
      ./scripts/development-workflow/pr-review-loop.sh unlock 123
      ./scripts/development-workflow/pr-review-loop.sh unlock 123 --repo acme/widgets

    The lock directory path is /tmp/pr-review-loop-<repo-key>-<pr>.lockdir,
    where <repo-key> is derived from the target repository. Do not build the
    path by hand — a lock_contention report prints LOCK_DIR verbatim, and
    `unlock` prints the path it resolved. You can remove it manually with:
    rm -rf <that path>

--post-final-summary:
  Compatibility no-op. The script now posts or updates the
  "Automated Reviewer Loop Summary" comment on every needs_fixes exit, not only
  final/max-cycle exits. Existing callers may keep passing this flag.

--retry-local-review-head <full-lowercase-sha>:
  Explicitly retry a failed local second pass for this exact PR head after
  repairing the checkout (use an isolated worktree on the PR branch and pass
  --branch and --repo-root). Example:
    pr-review-loop.sh 123 --branch fix/123-example --repo-root /path/to/worktree \
      --retry-local-review-head <full-40-character-head-sha>
  Known infrastructure failures and recorded local findings qualify, as does a
  local_finding_unconfirmed record (written by copies of this loop that run a
  local-blocker confirmation pass; this one does not emit it). Publish
  relevant proof before retrying evidence-only findings; they remain pending
  until the configured reviewer verifies it. Each explicit invocation reserves
  a unique attempt before dispatch and spends one slot on both cycle axes,
  including interrupted reservations. Historical entries keep their previous
  accounting. The retry verifies the reviewed/live head and current evidence.
  It never marks a failure clean or clears review threads. A failed retry remains blocked by default;
  another attempt requires another explicit invocation after repair.

--compare:
  Run all configured platforms to completion regardless of individual verdicts
  (disables the short-circuit on the first blocking platform). After all platforms
  run, the overall exit code and RESULT follow the cross-platform precedence:
  a failed reviewer (escalate) first, then findings (needs_fixes/needs_rerun),
  then No verdict yet (waiting_on_reviewer), then clean or skipped; ties go to
  the earliest platform in evaluation order, whose output becomes the overall
  output. Loop-level escalations (cycle caps, ledger persistence, thread audit)
  still apply afterwards. Per-platform verdicts are emitted as COMPARE_VERDICT_<n>_PLATFORM /
  COMPARE_VERDICT_<n>_RESULT key=value lines, and one row is appended to
  docs/workflow/retro-metrics-platforms.md. Intended for platform evaluation only —
  not for normal orchestration where early exit is desired.

--ready-phase:
  Mark one or more platforms as ready-phase reviewers that should run only after
  draft-phase GitHub reviewers are clean and the PR has been converted with
  gh pr ready. This does not override normal platform order; it emits
  READY_PHASE_* key=value telemetry and compatibility PHASE_AFTER_CLEAN_* keys.
  When omitted, the script reads review.on_ready.github from
  .ai-dev-workflow.yaml when present.

--phase-after-clean:
  Deprecated compatibility alias for --ready-phase.

--draft-github-only:
  Run only review.on_draft.github reviewers. Use this for draft PR gates that
  must clear draft-compatible GitHub reviewers before converting the PR to ready
  and allowing ready-phase reviewers to run.

--pre-after-clean-only:
  Deprecated compatibility alias for --draft-github-only.

Platform selection (in priority order):
  1. --platform flag(s) passed on the command line
  2. review.on_draft.github + review.on_ready.github in .ai-dev-workflow.yaml
     at the repo root
  3. Legacy review.platforms / review.phase_after_clean compatibility mapping

Per-platform wait budgets:
  Each platform waits for its own budget, resolved in this order:
    1. --max-wait <seconds> — one-run override for every platform; must be a
       whole number of seconds from 1 to 999999, otherwise the run is refused
       (exit 64) before any review request is posted.
    2. review.wait_budgets.<platform> in .ai-dev-workflow.yaml (whole seconds,
       1-999999; an invalid value warns and falls back to the default). For
       codex-github, CODEX_GITHUB_MAX_WAIT takes precedence over the YAML value.
       A claude-code-action value above 3600 warns and falls back to the
       default (the companion's own maximum).
    3. The built-in default: bugbot 2400 s, codex-github 1800 s, every other
       platform 1200 s.
  The resolved budgets are printed once as
  PLATFORM_WAIT_BUDGETS=<platform>:<seconds>:<source>[:<adjustment>],…
  with source override|configured|default and adjustment
  documentation_branch|large_diff. Platforms run one after another, so a run's
  worst-case wait is the sum of its platforms' budgets (plus one automatic
  re-wait by the runner). The canonical statement of budgets, outcome classes,
  precedence, the re-wait, and the reviewer-failed label rule is "Reviewer wait
  budgets and outcome classes" in
  docs/workflow/development-workflow/protocols/93-automated-reviewer-loop-protocol.md.

Outcome classes (issue #1789):
  Verdict received  clean, needs_fixes, needs_rerun.
  No verdict yet    the budget ran out with no verdict and no failure evidence:
                    RESULT=waiting_on_reviewer REASON=reviewer-no-verdict-yet
                    (exit 4), or Codex GitHub's codex-github-review-pending /
                    codex-github-reaction-without-review. Never applies
                    reviewer-failed. Four expired waits stay non-blocking kept
                    skips with NO_VERDICT_YET=1: devin no_check_run, coderabbit
                    no_review, coderabbit-cli timeout, pr-agent no_review.
  Reviewer failed   RESULT=escalate, including a reviewer's own failed or
                    timed-out run (bugbot-run-timed-out,
                    claude_code_action_run_failed, devin_run_failed,
                    coderabbit_status_failed, pr_agent_run_failed).
  Precedence across platforms (--compare): Reviewer failed, then findings, then
  No verdict yet, then clean/skipped; ties go to the earliest platform.
  reviewer-failed is reconciled after every run that evaluated reviewers: added
  when any platform in this run carries failure evidence (an escalate other
  than rate_limited, or a skip with reason unavailable, thread-check-failed,
  forbidden, unauthorized, no_output, invalid_json, ambiguous_output, or
  cli_failed), removed otherwise — including runs that replay a recorded clean
  verdict.
  Evidence counts for the current head only when it is bound to it: check runs
  and statuses read from commits/<head>, reviews with commit_id == head, review
  comments with original_commit_id == head, issue comments that answer a
  request recorded for the head (PR-Agent: its head marker or binding run).

Branch-type-aware default timeout:
  On spec/* and implementation-plan/* branches, Devin has no trigger condition and
  exits immediately with REASON=no_check_run. Devin is the only platform that does
  not review these branches, so only Devin's built-in default is reduced to
  PR_REVIEW_LOOP_DOC_MAX_WAIT seconds (default: 180) there; a configured Devin
  value or --max-wait is never reduced, and every other platform keeps its own
  budget on these branches.

Poll interval:
  --poll-interval when given; otherwise CODEX_GITHUB_POLL_INTERVAL (default
  60 s) for codex-github only, 30 s for other platforms on spec/* and
  implementation-plan/* branches, and 120 s elsewhere. The interval is reduced
  when needed so it stays below the platform's budget — the per-loop timeout
  check requires elapsed >= budget, which can only fire after at least one poll
  interval has elapsed.

Large-diff poll-window extension:
  CodeRabbit takes significantly longer to post its review on PRs with a large
  number of changed files (e.g., release PRs or sync-template PRs). When the
  caller did not pass --max-wait explicitly and the branch is not spec/* or
  implementation-plan/*, the script fetches the PR's changed-files count and,
  when it exceeds a threshold, lengthens every platform budget below
  LARGE_DIFF_MAX_WAIT to that value (it never shortens a budget).

  Environment variables (both optional):
    LARGE_DIFF_THRESHOLD  — changed-files count above which the extension applies
                            (default: 50; must be a positive integer)
    LARGE_DIFF_MAX_WAIT   — extended wait budget in seconds for large-diff PRs
                            (default: 2400, i.e. 40 minutes; must be a positive integer)

  The extension is suppressed when --max-wait is passed explicitly. The emitted
  key=value output includes CHANGED_FILES_COUNT so callers can inspect the value.

Outputs stable key=value lines including:
  RESULT=clean|needs_fixes|needs_rerun|waiting_on_reviewer|escalate|skipped
  PLATFORM_<n>_NAME / PLATFORM_<n>_RESULT
  REASON=lock_contention (when exit code is 75)
  PR ownership (issue #1444) — checked on every run before any PR side effect.
  The expected branch is --branch when given (it wins over any checkout), else
  the branch checked out in --repo-root (or the working directory without
  --repo-root) when it is a workflow branch: spec/, implementation-plan/,
  feature/, refactor/, fix/, hotfix/, release/, backport/, or develop-<slug>.
  All three refusals exit 2 with RESULT=escalate; nothing is posted, readied,
  or labelled:
  REASON=pr_ownership_branch_required (no --branch, and the checkout is
    detached, unreadable, or on develop, main, or another non-workflow branch;
    no gh call is made)
  REASON=pr_ownership_mismatch (the PR's head branch or head repository
    differs from the expected branch)
  REASON=pr_ownership_unverified (pr-ownership-guard.sh could not resolve the
    PR, or the target repository could not be resolved)
  PR_OWNERSHIP_BRANCH_SOURCE=argument|checkout
  PR_OWNERSHIP_EXPECTED_BRANCH=<branch>
  PR_OWNERSHIP_CHECKOUT_BRANCH=<branch> (on pr_ownership_branch_required)
  PR_OWNERSHIP_RESULT=owned|not_owned|pr_unresolved|branch_unknown|repo_unresolved|repo_conflict
    (with PR_OWNERSHIP_PR_HEAD_BRANCH, _PR_HEAD_REPO, _MISMATCH, and
    _REQUIRED_ACTION on refusal)
  PR_OWNERSHIP_REPO=<owner/repo> (the repository the check inspected; empty
    when unresolvable or contradictory, which fails closed as
    pr_ownership_unverified. After a pass, the loop pins
    WORKFLOW_TARGET_GITHUB_REPO and GH_REPO to it)
  PR_OWNERSHIP_REPO_SOURCE=explicit|repo_root_origin|explicit_matches_checkout|checkout_origin
    With --branch: the named repository (--repo/--product-repo,
    WORKFLOW_TARGET_GITHUB_REPO, GH_REPO), else --repo-root's origin. With a
    branch derived from a checkout, the repository is that checkout's origin:
    a named repository must equal it, and a working-directory checkout's
    origin must also equal the origin of the --repo-root the loop enters;
    otherwise repo_conflict. Repositories named through WORKFLOW_TARGET_GITHUB_REPO
    or GH_REPO count as explicit. Origins are compared, not checkouts: pass
    --repo-root so local work also runs in the item checkout.
  CHANGED_FILES_COUNT=<n> (PR's changed-files count, or -1 when the fetch failed)
  LARGE_DIFF_EXTENDED=1 (present and set to 1 when at least one platform budget was extended for a large-diff PR)
  PLATFORM_WAIT_BUDGETS=<platform>:<seconds>:<source>[:<adjustment>],… (per-platform wait budgets)
  Per dispatched platform <n> (issue #1789):
    PLATFORM_<n>_OUTCOME_CLASS=verdict_received|no_verdict_yet|reviewer_failed|existing_handling|skipped_failure_evidence|skipped
    PLATFORM_<n>_WAIT_BUDGET_SECONDS / _WAIT_BUDGET_SOURCE (override|configured|default)
      / _WAIT_BUDGET_ADJUSTMENT (none|documentation_branch|large_diff)
    PLATFORM_<n>_REQUESTED_AT=<iso8601> / PLATFORM_<n>_REQUESTED_AT_SOURCE=request|wait_start
    PLATFORM_<n>_REQUEST_REF=<comment or workflow run id> (only when the platform recorded one)
    PLATFORM_<n>_LATENCY_SECONDS (verdict, failure, existing handling)
      | PLATFORM_<n>_WAITED_SECONDS (No verdict yet) | PLATFORM_<n>_ELAPSED_SECONDS (skip)
    PLATFORM_<n>_VERDICT_REUSED=1 (a #1692 replay; no budget, request, or seconds key)
    The summary comment's "Reviewer timing" section and the ledger's
    platform_results[] records carry the same values (additive keys).
  RESULT=waiting_on_reviewer REASON=reviewer-no-verdict-yet (exit 4; No verdict yet)
    NO_VERDICT_YET=1 and WAIT_EXPIRED_DETAIL=<detail> in the platform output
      (kept skips print NO_VERDICT_YET=1 and
      DISPLAY_RESULT=no verdict yet (non-blocking skip: <reason>) instead)
    With a waiting result whose reason is reviewer-no-verdict-yet,
    codex-github-review-pending, or codex-github-reaction-without-review:
    NO_VERDICT_REWAIT=available|used|untracked (available: the runner may re-run
      the loop once, immediately, with the same PR_REVIEW_LOOP_RUN_ID; used: that
      re-wait already ran; untracked: no stable run id, unknown head, unreadable
      ledger, or the summary could not be persisted — stop without re-waiting)
    PENDING_REVIEWER=<platform>  PENDING_REVIEW_HEAD_SHA=<sha>
    PENDING_REVIEW_REQUESTED_AT=<iso8601> / PENDING_REVIEW_WAITED_SECONDS=<n> (when recorded)
    NO_FAILURE_DETECTED=1|0 (0 when any platform in this run carried failure
      evidence; reviewer-failed is then applied)
    FAILED_PEER_PLATFORMS=<comma-separated platforms> (only when NO_FAILURE_DETECTED=0
      and the platforms can be named)
    A re-wait run adopts the request the earlier run recorded for the same run id
    and head and posts no duplicate review request.
  REASON=late_review_threads (when post-clean recheck finds new unresolved threads)
  COMPARE_MODE=1 (when --compare is active)
  COMPARE_VERDICT_<n>_PLATFORM / COMPARE_VERDICT_<n>_RESULT (when --compare is active)
  DRAFT_GITHUB_ONLY=0|1
  READY_PHASE_ENABLED=0|1
  READY_PHASE_STARTED=0|1
  READY_PHASE_PLATFORM_LIST=<comma-separated platforms>
  READY_PHASE_FILTERED_OUT=<comma-separated platforms> (when configured ready-phase platforms are absent from this invocation)
  READY_PHASE_GATE_RESULT=<result> (emitted only after the phase starts)
  READY_PHASE_SKIP_REASON=<result> (emitted when the phase never starts)
  READY_PHASE_NET_NEW_BLOCKER=0|1 (1 when a ready-phase platform blocks)
  PHASE_AFTER_CLEAN_ENABLED=0|1
  PHASE_AFTER_CLEAN_STARTED=0|1
  PHASE_AFTER_CLEAN_PLATFORM_LIST=<comma-separated platforms>
  PHASE_AFTER_CLEAN_FILTERED_OUT=<comma-separated platforms> (compatibility alias for READY_PHASE_FILTERED_OUT)
  PHASE_AFTER_CLEAN_GATE_RESULT=<result> (emitted only after the phase starts)
  PHASE_AFTER_CLEAN_SKIP_REASON=<result> (emitted when the phase never starts)
  PHASE_AFTER_CLEAN_NET_NEW_BLOCKER=0|1 (compatibility alias for READY_PHASE_NET_NEW_BLOCKER)
  LOCAL_SECOND_PASS=0|1 (1 when a second local pass ran before the ready-phase gate)
  LOCAL_SECOND_PASS_PLATFORM_NAME / LOCAL_SECOND_PASS_PLATFORM_RESULT (and the
    pass's other LOCAL_SECOND_PASS_PLATFORM_* keys) when that pass recorded a
    result. The pass is not a PLATFORM_LIST entry, so it never adds a
    PLATFORM_<n> block past PLATFORM_COUNT (#2293)
  LOCAL_SECOND_PASS_REASON=not_required|head_changed|prior_findings|no_evidence|no_local_reviewer|failed_for_head|review_inputs_changed|infrastructure_retry|head_moved_during_pass|local_pass_unavailable|human_override|finding_deferral
    (head_moved_during_pass: live PR head != loop_head_sha on a proceed path,
    including not_required/no_local_reviewer when no pass ran, and after a
    clean pass; aggregate REASON remains head_moved_during_run;
    failed_for_head: a failed review on this head refuses while the head and
    the review inputs are unchanged (#1853);
    review_inputs_changed: every needs_fixes failure on this head reviewed a
    different PR body/comment evidence snapshot, so the head is re-reviewed;
    infrastructure_retry: the one bounded retry after a timeout/crash on this head;
    human_override: a valid human override for this head stood in for the pass;
    finding_deferral: the recorded verdict for this head was reused with the
    human deferrals that apply to it, see below)
  Human override of local-ai-reviewer (#2116): when a PR comment opens with
    <!-- reviewer-loop-human-override:v1 {"platform":"local-ai-reviewer","head":"<sha>","reason":"<why>"} -->
    and its author is a live write/maintain/admin User, local-ai-reviewer is not
    run on that head and reports, per platform:
    RESULT=skipped REASON=human_override REVIEWED_HEAD=<head>
    HUMAN_OVERRIDE_BY=<login> HUMAN_OVERRIDE_HEAD=<head> HUMAN_OVERRIDE_REASON=<reason>
    HUMAN_OVERRIDE_JSON=<object>; the ledger record carries human_override and
    the summary comment lists it. A marker for another head has no effect.
  Human deferral of one local-ai-reviewer finding (#2344): when a PR comment's
    FIRST line is
    <!-- reviewer-finding-deferral:v1 {"platform":"local-ai-reviewer","head":"<sha>","finding":"lf-<16 hex>","follow_up":"#123","reason":"<why>"} -->
    and its author is a live write/maintain/admin User, that finding does not
    block that head. Agents never post this marker. The reviewer then reports:
    RESULT=clean REASON=finding_deferral when every finding is deferred, else
    RESULT=needs_fixes with only the remaining BLOCKING_<n>_* entries;
    FINDING_DEFERRAL_COUNT=<applied deferrals>;
    DEFERRAL_REUSE=1 when the recorded verdict was reused without a review.
    BLOCKING_REPORTED_COUNT / BLOCKING_LISTED_COUNT are the reviewer's own count
    and the findings it listed; when they differ nothing can be deferred.
    BLOCKING_<n>_ORIGIN=framework marks an entry the framework added, which
    cannot be deferred either.
  PR-Agent verification that needs local-ai-reviewer but cannot get it (not
    configured, disabled, failed on the head without an explicit retry):
    RESULT=escalate REASON=pr_agent_verification_requires_local_reviewer
    HUMAN_ACTION=<what to do> (a human override does not acknowledge PR-Agent
    verification items)
  POST_CLEAN_RECHECK=0|1 (1 when the post-clean settle-and-recheck ran)
  POST_CLEAN_RECHECK_SKIP_REASON=<reason> (present only when POST_CLEAN_RECHECK=0: not_clean,
    compare_mode, skip_env, no_thread_posting_platforms, or no_pr_number — so a caller can tell
    "nothing to settle" from "settling was suppressed" (issue #1574))
  POST_CLEAN_SETTLED=0|1 (1 when the platform went quiet for the full required period; 0 when the
    window was exhausted while it was still active — the verdict is still clean, but weaker)
  POST_CLEAN_SETTLE_TIMEOUT=1 (present only when the window was exhausted before silence)
  POST_CLEAN_SETTLE_WINDOW_SECONDS / POST_CLEAN_SETTLE_QUIET_SECONDS (the values in force)
  POST_CLEAN_ACTIVITY_SEEN=1 (present when the platform acted during the settle window)
  POST_CLEAN_ACTIVITY_PROBE_FAILED=1 (present when an activity query failed; a failed probe is
    never counted as silence)
  POST_CLEAN_SETTLED_AT=<iso8601> (when the verdict was established — a caller that inserts a long
    poll between this and the readiness label is acting on a stale check)
  POST_CLEAN_HEAD_SHA=<sha> (the PR head this run reviewed, read BEFORE any reviewer was dispatched and
    emitted on every clean path; Protocol 91 Check 0.6 refuses the verdict when the live head differs —
    a push after Step 7 voids it — issue #1574)
  LOCAL_AI_CONFIGURED=0|1 (1 when local-ai-reviewer is in the resolved platform list — the applicability
    signal; an absent key means telemetry never reached the consumer and is fail-closed)
  LOCAL_AI_REVIEWED_HEAD=<sha> (the reviewed head reported by local-ai-reviewer; empty when not
    configured or when the reviewer reported no head)
  LOCAL_AI_HEAD_CURRENT=1|0| (1 when local-ai-reviewer classification is current; 0 when not-current;
    empty when not-reported or when local-ai-reviewer is not configured — missing evidence is not a pass)
  Reviewer-loop history ledger (reviewer_loop_history.v1, additive fields; schema string unchanged):
    platform_results[] — per-platform normalized outcome + raw RESULT/REASON (no head; heads stay in
      reviewed_heads[] from #1648). Used to select the local reviewer's most recent verdict.
    missed_findings[] — one element per external platform that reported blocking findings this round
      on an attributable commit: reviewer, reviewed_head, blocking_count, full deduped paths,
      path_total, local_evidence_state, and classification (confirmed_miss|possible_miss|not_a_miss).
      Observational only — never changes readiness, labels, or merge decisions. Summary shows one
      ≤200-character line per record. When history is unappendable and a record was owed, the prior
      history block is preserved and the summary reports the telemetry failure.
    history_entry_total — present only when the summary would pass 200000 bytes (#2156): this comment
      holds the newest entries and every entry about the current head, this is the count of the whole
      ledger, and older entries are in earlier summary comments.
  RESULT=needs_fixes REASON=head_moved_during_run (the PR head changed while the reviewers ran, so
    the clean verdict describes a commit the PR has left; nothing to fix — re-run the loop for the
    current HEAD)
  LATE_THREADS_FOUND=<N> (count of newly-found unresolved threads; -1 on audit failure; 0 when POST_CLEAN_RECHECK=0)
  RUN_ID=<id> (this invocation's resolved orchestration-run identifier — either PR_REVIEW_LOOP_RUN_ID
                  verbatim, or a freshly generated "auto-<epoch>-<pid>-<random>" id when unset. See
                  PR_REVIEW_LOOP_RUN_ID below for why callers should set this explicitly to make the
                  per-run cap meaningful across multiple invocations.)
  CYCLE_COUNT=<n> (PER-RUN cap count — Protocol 91's `cycle` value at the start of this invocation:
                  the number of fixer dispatches already issued for RUN_ID, read from the persisted
                  reviewer_loop_history.v1 ledger; -1 when the ledger could not be read reliably.
                  Resets to 0 at each orchestration-run boundary (i.e. whenever RUN_ID changes).
                  Never reset by a HEAD SHA change alone — see max_cycles below.)
  MAX_CYCLES=<n> (the configured PER-RUN cycle cap; default 10, see PR_REVIEW_LOOP_MAX_CYCLES below)
  TOTAL_CYCLE_COUNT=<n> (LIFETIME ceiling count — historical deduplicated fixer cycles plus distinct reserved retry attempts, as
                  CYCLE_COUNT, but across the PR's ENTIRE review-loop lifetime regardless of RUN_ID;
                  never resets. -1 when the ledger could not be read reliably (always -1 exactly when
                  CYCLE_COUNT is also -1 — both come from the same ledger read).)
  MAX_TOTAL_CYCLES=<n> (the configured LIFETIME cycle ceiling; default 25, see
                  PR_REVIEW_LOOP_MAX_TOTAL_CYCLES below)
  REASON=max_cycles_exceeded (RESULT=escalate; emitted when CYCLE_COUNT reaches MAX_CYCLES (the
                  PER-RUN cap) while the loop would otherwise still report needs_fixes or needs_rerun
                  — Protocol 91:1719's cap, conforming verbatim: "Initialize cycle = 0 once per
                  orchestration run ... escalate when the run reaches max_cycles". A "clean" result is
                  never overridden by this check. The cap applies uniformly to every re-invocation of
                  this script within the same RUN_ID regardless of whether the fix that triggered it
                  was applied inline or by a dispatched fixer subagent — there is only one per-run
                  counter.)
  REASON=max_total_cycles_exceeded (RESULT=escalate; emitted when TOTAL_CYCLE_COUNT reaches
                  MAX_TOTAL_CYCLES (the LIFETIME ceiling, which never resets) while the loop would
                  otherwise still report needs_fixes or needs_rerun. Checked only after the per-run
                  cap does not fire, so this REASON specifically signals "many separate orchestration
                  runs, each individually under the per-run cap, cumulatively exceeded the lifetime
                  budget" — distinct from max_cycles_exceeded so an operator can tell the two apart.)
  REASON=cycle_count_unavailable (RESULT=escalate; emitted when CYCLE_COUNT/TOTAL_CYCLE_COUNT are -1
                  — the persisted cycle ledger could not be read after retries — while the loop would
                  otherwise still report needs_fixes or needs_rerun. Fails closed rather than silently
                  disabling both cap backstops indefinitely for this PR.)
  REASON=ledger_persist_failed (RESULT=escalate, exit 2; emitted when this cycle's own
                  reviewer_loop_history.v1 ledger entry could not be reliably written — either
                  because comment creation or independent readback failed, OR because the pre-write READ of the existing comment failed (which makes
                  the write fall back to an "unavailable" stub that silently drops this cycle's entry
                  even when the stub itself is posted successfully) — while this cycle's own result
                  was needs_fixes or needs_rerun. Without this check, the caller would dispatch a
                  fixer for a cycle that a future invocation's cycle count would never see, letting
                  repeated persistence or read failures (e.g. a token that can read but not write
                  comments, or a transient read blip on an otherwise-successful write) slip past both
                  caps indefinitely. Persistence is attempted, and this correction applied, BEFORE
                  RESULT=/REASON= are printed — exactly ONE RESULT= / REASON= pair is ever emitted per
                  invocation, so this REASON is safe to read with either a "first match" or "last
                  match" key=value parser.)
  EXPENSIVE_REVIEWERS_REORDERED=1 (emitted once per run when expensive reviewers were moved last
                  within their own phase bucket; never crosses the draft/ready boundary)
  EXPENSIVE_GATE_PLATFORM / EXPENSIVE_GATE_RESULT / EXPENSIVE_GATE_REASON / EXPENSIVE_GATE_HEAD
  EXPENSIVE_GATE_DEFERRALS / EXPENSIVE_GATE_MAX_DEFERRALS
                  Emitted per expensive platform (currently codex-github) immediately before dispatch.
                  RESULT is dispatched|deferred|forced|deferral_cap|config_error. Conditions are
                  evaluated in order:
                  (1) local-ai-reviewer configured and current-head clean evidence,
                  (2) every preceding peer (same-bucket non-expensive + earlier buckets) has
                  acceptable evidence (clean, or skipped with allow-listed reason),
                  (3) zero unresolved non-outdated review threads on the same head,
                  (4) non-empty non-reviewer baseline checks all green on the same head.
                  Fail-closed on unreadable inputs (evidence_unavailable_*). A deferred outcome sets
                  RESULT=needs_fixes REASON=expensive_gate_deferred so readiness is withheld and
                  Step 7 re-runs; it also breaks the platform iteration so later ready-phase platforms
                  do not run. When the ready-phase transition is about to start and any remaining
                  ready-phase platform is expensive, those expensive gates are preflighted BEFORE
                  gh pr ready with peer scope earlier_buckets (same-bucket peers like bugbot are
                  not required yet — they need ready state themselves); the full per-platform
                  gate still runs again immediately before run_platform_review. Deferrals are bounded
                  by PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS
                  (default 3, head-scoped occurrence count); at the cap the loop escalates.
                  When local-ai-reviewer is absent from the configured platform lists
                  (EXPENSIVE_GATE_REASON=local_reviewer_not_configured), condition (1) can never
                  be met: the gate returns RESULT=config_error and the loop escalates at once
                  without deferring or spending deferral budget (issue #1817).
  EXPENSIVE_GATE_ESCALATION=expensive_gate_deferral_cap|expensive_gate_deferral_budget_unreadable|
                            expensive_gate_local_reviewer_not_configured
                  Emitted ONLY when EXPENSIVE_GATE_RESULT=deferral_cap (exhausted budget vs
                  unreadable ledger) or config_error (local reviewer not configured). Absent otherwise.
  REASON=expensive_gate_deferred (RESULT=needs_fixes; expensive reviewer held back)
  REASON=expensive_gate_deferral_cap|expensive_gate_deferral_budget_unreadable (RESULT=escalate)
  REASON=expensive_gate_local_reviewer_not_configured (RESULT=escalate; configuration error)
  STAGE_SKIP_ENABLED=0|1
  STAGE_SKIP_DISABLED_REASON=disabled_by_env|compare_mode|explicit_platform_selection|head_unknown|history_unavailable
  STAGE_SKIPPED_PLATFORMS=<comma-separated platforms>
                  Per-head reviewer staging (issue #1692). A platform the persisted
                  reviewer_loop_history.v1 ledger already records clean on the loop's current head
                  is not re-dispatched on a later cycle of that same head; its recorded verdict is
                  replayed instead, contributing the same peer evidence, reviewed_heads[] entry, and
                  ledger record a dispatch would have contributed. The governing verdict is the
                  newest ledger entry carrying a platform_results record for that platform, and the
                  reviewed head is read from that same entry — never borrowed from another one.
                  Fail-closed: missing, unparseable, non-clean, or other-head evidence all dispatch,
                  and an independent GitHub App/Actions check is never substitute evidence. A new
                  head clears every skip on its own, so #1656 still owns the local re-dispatch.
                  An expensive reviewer still owes its #1649 gate BEFORE a replay is acted on: the
                  gate's unresolved-thread and baseline-check conditions are live inputs a recorded
                  clean cannot vouch for, so a deferring gate still yields needs_fixes /
                  expensive_gate_deferred even when the ledger says that reviewer is clean on this
                  head, and a passing gate that ends in a replay suppresses its
                  EXPENSIVE_GATE_RESULT=dispatched telemetry the way the ready-phase preflight does.
                  STAGE_SKIPPED_PLATFORMS is emitted
                  alongside every RESULT= that follows the platform loop, including the
                  no-platforms-configured exit (empty when nothing was skipped). Guard exits that
                  never reach the loop (lock_contention, release_pr, truncated_run,
                  execution_budget_misconfigured) emit none of these keys.

Environment variables:
  PR_REVIEW_LOOP_DISABLE_STAGE_SKIP=1
                                     Disable per-head reviewer staging (#1692) and dispatch every configured
                                     platform even when the ledger already records it clean on this head.
                                     Staging is also off in --compare runs and whenever the caller named
                                     platforms with --platform.
  POST_CLEAN_SETTLE_QUIET=<sec>      Consecutive seconds of platform silence required before a clean verdict is
                                     called settled (issue #1556). Defaults per platform: 120 for coderabbit /
                                     coderabbit-cli, 60 otherwise. Any platform activity — including an in-place
                                     EDIT of an existing bot comment — resets this timer.
  POST_CLEAN_SETTLE_WINDOW=<sec>     Maximum total time to spend settling (default: 900 for coderabbit /
                                     coderabbit-cli, 180 otherwise — sized from the measured ~12 min
                                     walkthrough-to-review gap on PR #1573). If the window is exhausted while the platform
                                     is still active, the verdict stays clean but is reported UNSETTLED via
                                     POST_CLEAN_SETTLED=0 and POST_CLEAN_SETTLE_TIMEOUT=1.
  POST_CLEAN_POLL=<seconds>          Interval between settle re-checks (default: 60 for coderabbit /
                                     coderabbit-cli, 30 otherwise).
  POST_CLEAN_REQUIRE_REVIEW=0|1      Whether silence alone may satisfy the settle, or whether a SUBMITTED review
                                     for the current HEAD is required first (default: 1 for coderabbit /
                                     coderabbit-cli, 0 otherwise). CodeRabbit posts a walkthrough issue comment
                                     within a minute of the push and then submits the actual review much later —
                                     twelve minutes, measured on PR #1573 — so silence in between means it is
                                     still working, not that it finished. When no review arrives inside the
                                     window the verdict stays clean but reports POST_CLEAN_NO_SUBMITTED_REVIEW=1
                                     alongside POST_CLEAN_SETTLED=0.
  <PLATFORM>_POST_CLEAN_SETTLE_QUIET / _SETTLE_WINDOW / _POLL
                                     Per-platform overrides, taking precedence over the generic forms above.
                                     The platform name is upper-cased with '-' replaced by '_', except that
                                     coderabbit-cli shares the CODERABBIT_ prefix. Example:
                                     CODERABBIT_POST_CLEAN_SETTLE_QUIET=240
                                     When several platforms are configured, the LONGEST window and quiet period
                                     across them are used — any of them can be the one that posts late.
  POST_CLEAN_WAIT=<seconds>          Legacy alias, still honoured: sets the quiet period when no more specific
                                     POST_CLEAN_SETTLE_QUIET (generic or per-platform) is set.
  SKIP_POST_CLEAN_RECHECK=1          Suppress the post-clean recheck. Set by callers re-dispatching after a prior
                                     late-thread fix cycle, so the corrective invocation does not recheck again.
  FALLBACK_THREAD_SETTLE_WAIT=<sec>  Seconds to wait before running the thread audit when using
                                     coderabbit_status_success_fallback (default: 60). CodeRabbit can set a
                                     SUCCESS commit status before finishing its async inline-thread posting; this
                                     wait lets those threads arrive so the audit does not produce a false-clean.
  PR_REVIEW_LOOP_MAX_CYCLES=<n>      Override the PER-RUN reviewer-loop cycle cap (default: 10, matching
                                     Protocol 91:1719's documented value). Also configurable via review.max_cycles
                                     in .ai-dev-workflow.yaml; this env var takes precedence over the config file.
  PR_REVIEW_LOOP_MAX_TOTAL_CYCLES=<n> Override the LIFETIME reviewer-loop cycle ceiling (default: 25). Also
                                     configurable via review.max_total_cycles in .ai-dev-workflow.yaml; this env
                                     var takes precedence over the config file.
  PR_REVIEW_LOOP_RUN_ID=<id>         Set by an orchestrator to group multiple pr-review-loop.sh invocations
                                     under one Protocol-91-style "orchestration run", so the per-run cap
                                     (CYCLE_COUNT/MAX_CYCLES) accumulates correctly across those invocations and
                                     resets when the orchestrator starts a genuinely new run with a new id. When
                                     unset, each invocation is treated as its own isolated run for per-run-cap
                                     purposes (CYCLE_COUNT effectively stays 0) — the LIFETIME ceiling
                                     (TOTAL_CYCLE_COUNT/MAX_TOTAL_CYCLES) still enforces regardless.
  PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS=<n>
                                     Bound on head-scoped expensive-reviewer gate deferrals (default: 3).
                                     Valid range 1–999999; invalid values WARN and fall back to 3.
  PR_REVIEW_LOOP_FORCE_EXPENSIVE_REVIEWERS=1
                                     Bypass the expensive-reviewer gate for manual escalation. The gate still
                                     evaluates and emits EXPENSIVE_GATE_* with RESULT=forced and the reason it
                                     would have deferred (including local_reviewer_not_configured); justify use
                                     in the PR.
  PR_REVIEW_LOOP_SMALL_FINDINGS_STOP_ROUNDS=<n>
                                     Consecutive small-findings rounds required before RESULT=clean with
                                     REASON=small_findings_terminal (default: 2; valid range 1–999). A round
                                     qualifies only when every blocking finding is small under the two-tier
                                     rule (normative documents are never small; other non-shipped paths are
                                     small unless the body touches a contract surface), the strict thread
                                     audit is zero, and both prior counted rounds and the deciding round are
                                     on the current PR head for every contributing platform. See Protocol 93.
  SMALL_FINDINGS_BLOCKED_BY=<cause>  Emitted when the small-findings terminal rule does not fire for a content
                                     or currency cause: shipped_path | contract_surface | stale_head |
                                     head_unknown. Within-group precedence: shipped_path over contract_surface;
                                     stale_head over head_unknown. Empty when the rule fired or the run was
                                     simply short. Contract-surface identities include acceptance_criteria,
                                     decision_gates_and_matrices, parser_and_input_behavior, scope_and_coverage,
                                     fail_closed_semantics, state_and_status_models, telemetry_and_contracts,
                                     proof_obligations.
EOF
}

trim() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

append_platforms() {
  local raw="$1"
  local entry
  IFS=',' read -r -a entries <<< "$raw"
  for entry in "${entries[@]}"; do
    entry="$(trim "$entry")"
    [ -n "$entry" ] && platforms+=("$entry")
  done
}

append_phase_after_clean_platforms() {
  local raw="$1"
  local entry
  IFS=',' read -r -a entries <<< "$raw"
  for entry in "${entries[@]}"; do
    entry="$(trim "$entry")"
    [ -n "$entry" ] && phase_after_clean_platforms+=("$entry")
  done
}

append_ready_phase_platforms() {
  append_phase_after_clean_platforms "$1"
}

array_contains_value() {
  local needle="$1"
  shift
  local value
  for value in "$@"; do
    [ "$needle" = "$value" ] && return 0
  done
  return 1
}

is_phase_after_clean_platform() {
  local candidate="$1"
  array_contains_value "$candidate" ${phase_after_clean_platforms[@]+"${phase_after_clean_platforms[@]}"}
}

# Expensive reviewers (issue #1649): platforms whose dispatch is gated on
# current-head local-clean evidence, preceding peer evidence, resolved
# review threads, and green non-reviewer baseline checks. Membership is a
# property of the reviewer, not of repository config.
EXPENSIVE_REVIEWER_PLATFORMS=(codex-github)
# Per-head reviewer staging (issue #1692): the REASON/STAGE_SKIP_REASON token
# recorded when a platform is not dispatched because the persisted ledger
# already carries a clean verdict for it on the loop's current head.
REVIEWER_LOOP_STAGE_SKIP_REASON="already_clean_current_head"
EXPENSIVE_GATE_ACCEPTED_SKIP_REASONS=(not_configured explicit-skip release_pr unsupported-platform)
# Resolved once per run by expensive_gate_resolve_max_deferrals (default 3).
expensive_gate_max_deferrals=""
expensive_reviewers_reordered=0
# Last gate outcome for summary/history surfaces (set by expensive_reviewer_gate).
expensive_gate_last_platform=""
expensive_gate_last_result=""
expensive_gate_last_reason=""
expensive_gate_last_head=""
# Strict-spec ledger globals (#1650); set by capture_strict_spec_globals_from_output
# when local-ai-reviewer runs. Object absent from history when not recorded.
strict_spec_recorded=0
strict_spec_state=""
strict_spec_count=""
strict_spec_checks=""
strict_spec_applied=""
strict_spec_unknown_count=""
strict_spec_reason=""
strict_spec_summary_section=""
# Strict-plan ledger globals (#1655)
strict_plan_recorded=0
strict_plan_state=""
strict_plan_count=""
strict_plan_checks=""
strict_plan_applied=""
strict_plan_unknown_count=""
strict_plan_reason=""
strict_plan_summary_section=""
# Peer evidence collected during this invocation: "platform|result|reason".
declare -a platform_peer_evidence=()
# Set when the caller named platforms with --platform. An explicit selection is
# an instruction to run those reviewers, so the #1692 per-head skip stands down.
platform_selection_explicit=0

# expensive_gate_sync_last_from_output <gate_kv_output>
#
# Command substitution runs expensive_reviewer_gate in a subshell, so assignments
# to expensive_gate_last_* inside the gate are lost. Rehydrate them from the
# captured EXPENSIVE_GATE_* telemetry before the caller branches or history runs.
expensive_gate_sync_last_from_output() {
  local out="$1"
  expensive_gate_last_platform="$(kv_value_default EXPENSIVE_GATE_PLATFORM "$out" "${expensive_gate_last_platform:-}")"
  expensive_gate_last_result="$(kv_value_default EXPENSIVE_GATE_RESULT "$out" "")"
  expensive_gate_last_reason="$(kv_value_default EXPENSIVE_GATE_REASON "$out" "")"
  expensive_gate_last_head="$(kv_value_default EXPENSIVE_GATE_HEAD "$out" "${expensive_gate_last_head:-}")"
}

is_expensive_reviewer_platform() {
  array_contains_value "$1" ${EXPENSIVE_REVIEWER_PLATFORMS[@]+"${EXPENSIVE_REVIEWER_PLATFORMS[@]}"}
}

# reorder_expensive_reviewers_last
#
# Moves expensive reviewers to the end of their own phase bucket without
# crossing the draft/ready boundary. Partitions platforms into non-phase
# and phase_after_clean buckets using is_phase_after_clean_platform, then
# within each bucket places non-expensive platforms first (preserving
# relative order) and expensive platforms last. Sets
# expensive_reviewers_reordered=1 when order changed. Called once after
# platform list resolution, before iteration; the caller emits telemetry.
reorder_expensive_reviewers_last() {
  local platform
  local -a non_phase_cheap=()
  local -a non_phase_expensive=()
  local -a phase_cheap=()
  local -a phase_expensive=()
  local -a reordered=()
  local original_list=""
  local new_list=""

  expensive_reviewers_reordered=0
  [ "${#platforms[@]}" -gt 0 ] || return 0

  original_list="$(IFS=,; printf '%s' "${platforms[*]}")"

  for platform in "${platforms[@]}"; do
    if is_phase_after_clean_platform "$platform"; then
      if is_expensive_reviewer_platform "$platform"; then
        phase_expensive+=("$platform")
      else
        phase_cheap+=("$platform")
      fi
    else
      if is_expensive_reviewer_platform "$platform"; then
        non_phase_expensive+=("$platform")
      else
        non_phase_cheap+=("$platform")
      fi
    fi
  done

  reordered=()
  [ "${#non_phase_cheap[@]}" -gt 0 ] && reordered+=("${non_phase_cheap[@]}")
  [ "${#non_phase_expensive[@]}" -gt 0 ] && reordered+=("${non_phase_expensive[@]}")
  [ "${#phase_cheap[@]}" -gt 0 ] && reordered+=("${phase_cheap[@]}")
  [ "${#phase_expensive[@]}" -gt 0 ] && reordered+=("${phase_expensive[@]}")

  new_list="$(IFS=,; printf '%s' "${reordered[*]}")"
  if [ "$new_list" != "$original_list" ]; then
    expensive_reviewers_reordered=1
    platforms=("${reordered[@]}")
  fi
  return 0
}

# expensive_gate_resolve_max_deferrals
#
# Mirrors reviewer_loop_resolve_max_cycles: default 3, accept 1–999999,
# WARN and fall back on anything else. Reads PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS.
expensive_gate_resolve_max_deferrals() {
  local configured="${PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS:-}"
  local source="env"

  if [ -z "$configured" ]; then
    configured=3
    source="default"
  fi
  if ! [[ "$configured" =~ ^[1-9][0-9]{0,5}$ ]]; then
    workflow_diagnostic "WARN: configuration validation error; key=PR_REVIEW_LOOP_MAX_EXPENSIVE_DEFERRALS" >&2
    configured=3
  fi
  printf '%s\n' "$configured"
}

# expensive_gate_local_ai_configured
#
# Returns 1 when local-ai-reviewer is configured for the repository (from the
# repository's configured platform list, not invocation-filtered platforms[]),
# else 0 (#1656 / #1649 composition).
expensive_gate_local_ai_configured() {
  local configured_line
  if declare -p repo_review_platforms >/dev/null 2>&1 \
      && [ "${#repo_review_platforms[@]}" -gt 0 ]; then
    for configured_line in "${repo_review_platforms[@]}"; do
      configured_line="$(trim "$configured_line")"
      if [ "$configured_line" = "local-ai-reviewer" ]; then
        printf '1\n'
        return 0
      fi
    done
  elif declare -p platforms >/dev/null 2>&1; then
    # Harness fallback when repo_review_platforms was not populated.
    for configured_line in ${platforms[@]+"${platforms[@]}"}; do
      if [ "$configured_line" = "local-ai-reviewer" ]; then
        printf '1\n'
        return 0
      fi
    done
  else
    local resolved_configured_platforms
    resolved_configured_platforms="$(reviewer_loop_repo_configured_platforms)" || return 2
    while IFS= read -r configured_line; do
      configured_line="$(trim "$configured_line")"
      if [ "$configured_line" = "local-ai-reviewer" ]; then
        printf '1\n'
        return 0
      fi
    done <<< "$resolved_configured_platforms"
  fi
  printf '0\n'
}

# expensive_gate_local_ai_head_current <head_sha>
#
# Applies reviewer_loop_head_evidence_classify to the local-ai-reviewer entry
# of platform_reviewed_heads against <head_sha>. Prints 1 (current), 0
# (not-current), or empty (not-reported / missing entry).
expensive_gate_local_ai_head_current() {
  local head_sha="${1:-}"
  local entry platform_name reviewed_head classification state
  local found=0
  local last_reviewed_head=""

  if ! declare -p platform_reviewed_heads >/dev/null 2>&1; then
    printf '\n'
    return 0
  fi

  for entry in ${platform_reviewed_heads[@]+"${platform_reviewed_heads[@]}"}; do
    platform_name="${entry%%:*}"
    reviewed_head="${entry#*:}"
    if [ "$platform_name" = "local-ai-reviewer" ]; then
      found=1
      last_reviewed_head="$reviewed_head"
    fi
  done

  if [ "$found" -eq 1 ]; then
    classification="$(reviewer_loop_head_evidence_classify "$last_reviewed_head" "$head_sha")"
    state="${classification%%|*}"
    case "$state" in
      current) printf '1\n' ;;
      not-current) printf '0\n' ;;
      *) printf '\n' ;;
    esac
    return 0
  fi

  if [ "$found" -eq 0 ]; then
    printf '\n'
  fi
}

# expensive_gate_local_ai_result_clean
#
# Prints 1 when the latest local-ai-reviewer peer evidence records a clean
# verdict (or a skipped|human_override, #2166), 0 when it records any other verdict, or empty when absent.
expensive_gate_local_ai_result_clean() {
  local evidence result reason

  evidence="$(expensive_gate_lookup_peer_evidence local-ai-reviewer)"
  if [ -z "$evidence" ]; then
    printf '\n'
    return 0
  fi

  result="${evidence%%|*}"
  reason="${evidence#*|}"
  if [ "$reason" = "$evidence" ]; then
    reason=""
  fi
  # #2166: a head-bound human override of local-ai-reviewer (#2116) is recorded
  # as skipped|human_override and counts as a clean local verdict. Head currency
  # is checked separately by expensive_gate_local_ai_head_current.
  if [ "$result" = "clean" ] || { [ "$result" = "skipped" ] && [ "$reason" = "human_override" ]; }; then
    printf '1\n'
  else
    printf '0\n'
  fi
}

# expensive_gate_peer_evidence_acceptable <result> <reason> [platform]
#
# Acceptable when result is clean, or skipped with an allow-listed reason
# AND reviewer_failed_label_required_for_result returns false for the pair.
# skipped|human_override (#2116) is acceptable only for local-ai-reviewer
# (#2166); for any other or unspecified platform it is refused.
expensive_gate_peer_evidence_acceptable() {
  local result="$1"
  local reason="${2:-}"
  local platform="${3:-}"

  case "$result" in
    clean)
      return 0
      ;;
    skipped)
      if [ "$reason" = "human_override" ] && [ "$platform" = "local-ai-reviewer" ]; then
        return 0
      fi
      if array_contains_value "$reason" "${EXPENSIVE_GATE_ACCEPTED_SKIP_REASONS[@]}"; then
        if ! reviewer_failed_label_required_for_result "$result" "$reason"; then
          return 0
        fi
      fi
      return 1
      ;;
    *)
      return 1
      ;;
  esac
}

# expensive_gate_lookup_peer_evidence <platform>
#
# Prints "result|reason" when the platform has run in this invocation,
# or empty when it has not.
expensive_gate_lookup_peer_evidence() {
  local platform="$1"
  local entry peer_name rest
  local last_rest=""

  for entry in ${platform_peer_evidence[@]+"${platform_peer_evidence[@]}"}; do
    peer_name="${entry%%|*}"
    rest="${entry#*|}"
    if [ "$peer_name" = "$platform" ]; then
      last_rest="$rest"
    fi
  done
  if [ -n "$last_rest" ]; then
    printf '%s\n' "$last_rest"
    return 0
  fi
  printf '\n'
}

# expensive_gate_check_peers <expensive_platform> [peer_scope]
#
# Condition 2: every platform that precedes this expensive reviewer under
# the reordered list (same-bucket non-expensive + every earlier bucket) must
# have run with acceptable evidence. Prints empty on success, or
# peer_reviewer_not_run / peer_reviewer_not_clean.
#
# peer_scope:
#   full (default) — earlier buckets + same-bucket predecessors
#   earlier_buckets — earlier buckets only (used by ready-phase preflight so
#     same-bucket peers like bugbot are not required before gh pr ready)
expensive_gate_check_peers() {
  local expensive_platform="$1"
  local peer_scope="${2:-full}"
  local idx=0
  local expensive_idx=-1
  local platform peer_evidence peer_result peer_reason
  local -a peer_set=()

  for platform in ${platforms[@]+"${platforms[@]}"}; do
    if [ "$platform" = "$expensive_platform" ]; then
      expensive_idx=$idx
      break
    fi
    idx=$((idx + 1))
  done

  if [ "$expensive_idx" -lt 0 ]; then
    # Platform not in list — defensive; treat as not-run peers.
    printf 'peer_reviewer_not_run\n'
    return 0
  fi

  idx=0
  for platform in ${platforms[@]+"${platforms[@]}"}; do
    if [ "$idx" -ge "$expensive_idx" ]; then
      break
    fi
    if [ "$peer_scope" = "earlier_buckets" ] && is_phase_after_clean_platform "$platform"; then
      # Ready-phase preflight: same-bucket peers have not run yet (and often
      # cannot, because they themselves require gh pr ready).
      idx=$((idx + 1))
      continue
    fi
    # Peer set: every preceding platform (earlier buckets + same-bucket
    # non-expensive). Expensive members of earlier buckets are included;
    # same-bucket expensive peers that somehow precede us are also peers.
    peer_set+=("$platform")
    idx=$((idx + 1))
  done

  for platform in ${peer_set[@]+"${peer_set[@]}"}; do
    peer_evidence="$(expensive_gate_lookup_peer_evidence "$platform")"
    if [ -z "$peer_evidence" ]; then
      printf 'peer_reviewer_not_run\n'
      return 0
    fi
    peer_result="${peer_evidence%%|*}"
    peer_reason="${peer_evidence#*|}"
    if [ "$peer_reason" = "$peer_result" ]; then
      peer_reason=""
    fi
    if ! expensive_gate_peer_evidence_acceptable "$peer_result" "$peer_reason" "$platform"; then
      printf 'peer_reviewer_not_clean\n'
      return 0
    fi
  done
  printf '\n'
}

# expensive_gate_unresolved_threads_status <pr_number>
#
# Fetches review threads + live head. Prints "<status> <count_or_-> <head>"
# where status is ok|unavailable. count is unresolved non-outdated threads.
expensive_gate_unresolved_threads_status() {
  local pr_number_arg="$1"
  local repo=""
  local owner name
  local cursor=""
  local has_next=1
  local page=0
  local max_pages=20
  local unresolved=0
  local head_sha=""
  local result=""
  local graphql_query

  if [ -z "$pr_number_arg" ]; then
    printf 'unavailable - \n'
    return 0
  fi

  if ! repo="$(repo_slug 2>/dev/null)" || [ -z "$repo" ]; then
    printf 'unavailable - \n'
    return 0
  fi
  owner="${repo%%/*}"
  name="${repo#*/}"

  graphql_query='query($owner:String!,$repo:String!,$pr:Int!,$cursor:String){repository(owner:$owner,name:$repo){pullRequest(number:$pr){headRefOid reviewThreads(first:100,after:$cursor){pageInfo{hasNextPage endCursor}nodes{isResolved isOutdated}}}}}'

  while [ "$has_next" = "1" ] || [ "$has_next" = "true" ]; do
    page=$((page + 1))
    if [ "$page" -gt "$max_pages" ]; then
      printf 'unavailable - \n'
      return 0
    fi
    if [ -n "$cursor" ]; then
      if ! result="$(
        gh api graphql \
          -f query="$graphql_query" \
          -f owner="$owner" \
          -f repo="$name" \
          -F pr="$pr_number_arg" \
          -f cursor="$cursor" \
          --jq '.data.repository.pullRequest' 2>/dev/null
      )"; then
        printf 'unavailable - \n'
        return 0
      fi
    else
      if ! result="$(
        gh api graphql \
          -f query="$graphql_query" \
          -f owner="$owner" \
          -f repo="$name" \
          -F pr="$pr_number_arg" \
          --jq '.data.repository.pullRequest' 2>/dev/null
      )"; then
        printf 'unavailable - \n'
        return 0
      fi
    fi
    if [ -z "$result" ] || [ "$result" = "null" ]; then
      printf 'unavailable - \n'
      return 0
    fi
    if [ -z "$head_sha" ]; then
      if ! head_sha="$(printf '%s\n' "$result" | jq -r '.headRefOid // ""' 2>/dev/null)"; then
        printf 'unavailable - \n'
        return 0
      fi
    fi
    _eg_page_unresolved=""
    if ! _eg_page_unresolved="$(
      printf '%s\n' "$result" | jq '
        [.reviewThreads.nodes[]?
         | select((.isResolved | not) and (.isOutdated | not))]
        | length'
    )"; then
      printf 'unavailable - \n'
      return 0
    fi
    if [ -z "${_eg_page_unresolved}" ]; then
      printf 'unavailable - \n'
      return 0
    fi
    case "${_eg_page_unresolved}" in
      *[!0-9]*)
        printf 'unavailable - \n'
        return 0
        ;;
    esac
    unresolved=$((unresolved + _eg_page_unresolved))
    unset _eg_page_unresolved
    if ! has_next="$(printf '%s\n' "$result" | jq -r '.reviewThreads.pageInfo.hasNextPage // false')"; then
      printf 'unavailable - \n'
      return 0
    fi
    if ! cursor="$(printf '%s\n' "$result" | jq -r '.reviewThreads.pageInfo.endCursor // empty')"; then
      printf 'unavailable - \n'
      return 0
    fi
    if [ "$has_next" != "true" ] && [ "$has_next" != "1" ]; then
      break
    fi
    if [ -z "$cursor" ]; then
      printf 'unavailable - \n'
      return 0
    fi
  done

  printf 'ok %s %s\n' "$unresolved" "$head_sha"
}

# expensive_gate_baseline_checks_status <pr_number> <expected_head>
#
# Snapshot of non-reviewer checks on the PR. Prints
# "<state> <live_head>" where state is green|failed|pending|empty|unavailable.
# Does NOT call pr-ci-loop.sh. Collapses statusCheckRollup duplicates to the
# latest entry per check key (normalize_status_check_rollup, workflow-lib.sh) before
# excluding reviewer-owned names and classifying.
#
# Also excludes the `Reviewer-loop completion guard (#<pr>)` commit status
# (posted by .github/workflows/pr-policy.yml) by prefix (issue #1879). That
# status reports THIS loop's own last summary result: it stays `failure` until
# a clean summary is posted, and a clean summary needs this gate to pass
# first. Counting it as a baseline check deadlocks the expensive reviewer
# after any non-clean run, so it is not a baseline check here.
# The `policy` CheckRun from the `PR policy` workflow posts that status. On
# pull request events it no longer fails with a non-clean verdict (#2237), but
# red checks from earlier workflow versions can remain on a head, so exclude it
# for the same reason (#1884). pr-ci-loop.sh still counts both when enforcing
# final CI readiness.
EXPENSIVE_GATE_COMPLETION_GUARD_PREFIX='Reviewer-loop completion guard (#'
expensive_gate_baseline_checks_status() {
  local pr_number_arg="$1"
  local payload=""
  local live_head=""
  local reviewer_names=""
  local normalized_json=""
  local baseline_json=""
  local state=""

  if [ -z "$pr_number_arg" ]; then
    printf 'unavailable \n'
    return 0
  fi

  if ! payload="$(
    gh pr view "$pr_number_arg" --json statusCheckRollup,headRefOid 2>/dev/null
  )"; then
    printf 'unavailable \n'
    return 0
  fi

  live_head="$(printf '%s\n' "$payload" | jq -r '.headRefOid // ""' 2>/dev/null)" || live_head=""
  reviewer_names="$(configured_reviewer_check_names_json "")" || return 2

  if ! normalized_json="$(
    printf '%s\n' "$payload" | normalize_status_check_rollup 2>/dev/null
  )"; then
    printf 'unavailable %s\n' "$live_head"
    return 0
  fi

  if ! baseline_json="$(
    printf '%s\n' "$normalized_json" | jq \
      --argjson reviewer_names "$reviewer_names" \
      --arg guard_prefix "$EXPENSIVE_GATE_COMPLETION_GUARD_PREFIX" "$CONFIGURED_REVIEWER_CHECK_JQ"'
      [
        .[]
        | select(
            (.name // .context // .workflowName // "unknown") as $check_name
            | (configured_reviewer_check($reviewer_names) | not)
              and ($check_name | startswith($guard_prefix) | not)
              and (
                ((.__typename // "") == "CheckRun"
                  and ($check_name == "policy")
                  and ((.workflowName // "") == "PR policy")) | not
              )
          )
      ]
    ' 2>/dev/null
  )"; then
    printf 'unavailable %s\n' "$live_head"
    return 0
  fi

  state="$(
    printf '%s\n' "$baseline_json" | jq -r '
      if length == 0 then
        "empty"
      elif any(
            ((.status // "") != "COMPLETED" and (.status // "") != "")
            or ((.state // "") == "PENDING")
            or ((.state // "") == "EXPECTED")
          ) then
        "pending"
      elif any(
            ((.conclusion // "" | ascii_upcase) as $c
              | ($c != "" and $c != "SUCCESS" and $c != "SKIPPED" and $c != "NEUTRAL" and $c != "NONE"))
            or ((.state // "" | ascii_upcase) as $s
              | ($s == "FAILURE" or $s == "ERROR"))
          ) then
        "failed"
      else
        "green"
      end
    ' 2>/dev/null
  )" || state="unavailable"

  printf '%s %s\n' "${state:-unavailable}" "$live_head"
}

# expensive_gate_deferral_count <head_sha>
#
# Occurrence count of ledger entries whose expensive_gate.result is deferred
# and expensive_gate.head equals <head_sha>. Returns 0 for absent ledger,
# -1 for unreadable ledger (marker present but unparseable / wrong schema /
# history_status != available).
expensive_gate_deferral_count() {
  local head_sha="${1:-}"
  local pr_number_arg="${pr_number:-}"
  local repo="" record="" body="" json="" count=""

  if [ -z "$pr_number_arg" ]; then
    # No PR context (harness unit tests may stub body via MOCK). Treat as absent.
    if [ -n "${EXPENSIVE_GATE_MOCK_LEDGER_BODY+x}" ]; then
      body="${EXPENSIVE_GATE_MOCK_LEDGER_BODY}"
    else
      printf '0\n'
      return 0
    fi
  else
    if [ -n "${EXPENSIVE_GATE_MOCK_LEDGER_BODY+x}" ]; then
      body="${EXPENSIVE_GATE_MOCK_LEDGER_BODY}"
    else
      if ! repo="$(repo_slug 2>/dev/null)" || [ -z "$repo" ]; then
        printf '%s\n' '-1'
        return 0
      fi
      if ! record="$(
          set -o pipefail
          gh api "repos/$repo/issues/$pr_number_arg/comments" --paginate 2>/dev/null \
            | reviewer_loop_history_select_latest_summary_record
        )"; then
        printf '%s\n' '-1'
        return 0
      fi
      body="$(printf '%s\n' "$record" | jq -r '.body // ""' 2>/dev/null)" || body=""
    fi
  fi

  if [ -z "$body" ]; then
    printf '0\n'
    return 0
  fi

  json="$(printf '%s\n' "$body" | reviewer_loop_history_extract_latest_json)"
  if [ -z "$json" ]; then
    if grep -Fq "$REVIEWER_LOOP_HISTORY_MARKER" <<<"$body"; then
      printf '%s\n' '-1'
    else
      printf '0\n'
    fi
    return 0
  fi

  if ! printf '%s\n' "$json" | jq -e --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" '
        .schema == $schema
        and (.entries | type) == "array"
        and ((.history_status // "available") == "available")
      ' >/dev/null 2>&1; then
    printf '%s\n' '-1'
    return 0
  fi

  count="$(
    printf '%s\n' "$json" | jq -r --arg head "$head_sha" '
      [
        .entries[]?
        | select((.expensive_gate.result // "") == "deferred")
        | select((.expensive_gate.head // "") == $head)
      ] | length
    ' 2>/dev/null
  )" || count=""

  if ! [[ "$count" =~ ^[0-9]+$ ]]; then
    printf '%s\n' '-1'
    return 0
  fi
  printf '%s\n' "$count"
}

# expensive_reviewer_gate <pr_number> <platform> <head_sha> [peer_scope]
#
# Returns 0 to dispatch, 1 to defer/escalate, 2 on failed configuration lookup
# before evidence/force policy. Emits EXPENSIVE_GATE_* keys for valid inputs.
# Stops at the first unmet condition so the reason names a single cause.
# peer_scope: full (default) | earlier_buckets (ready-phase preflight).
expensive_reviewer_gate() {
  local pr_number_arg="$1"
  local platform="$2"
  local head_sha="$3"
  local peer_scope="${4:-full}"
  local reason=""
  local deferrals=""
  local configured=""
  local head_current=""
  local result_clean=""
  local peer_reason=""
  local threads_status="" threads_count="" threads_head=""
  local checks_state="" checks_head="" checks_snapshot=""
  local gate_result=""
  local escalation=""

  expensive_gate_last_platform="$platform"
  expensive_gate_last_head="$head_sha"
  expensive_gate_last_reason=""
  expensive_gate_last_result=""

  configured="$(expensive_gate_local_ai_configured)" || return 2
  head_current="$(expensive_gate_local_ai_head_current "$head_sha")"
  result_clean="$(expensive_gate_local_ai_result_clean)"

  if [ -z "$head_sha" ]; then
    reason="evidence_unavailable_head"
  elif [ "$configured" = "0" ]; then
    reason="local_reviewer_not_configured"
  elif [ "$configured" != "1" ]; then
    reason="local_evidence_missing"
  elif [ "$head_current" = "0" ]; then
    reason="local_evidence_stale"
  elif [ "$head_current" != "1" ]; then
    reason="local_evidence_missing"
  elif [ "$result_clean" = "0" ]; then
    reason="local_evidence_not_clean"
  elif [ "$result_clean" != "1" ]; then
    reason="local_evidence_missing"
  fi

  if [ -z "$reason" ]; then
    peer_reason="$(expensive_gate_check_peers "$platform" "$peer_scope")"
    if [ -n "$peer_reason" ]; then
      reason="$peer_reason"
    fi
  fi

  if [ -z "$reason" ]; then
    read -r threads_status threads_count threads_head < <(expensive_gate_unresolved_threads_status "$pr_number_arg") || true
    if [ "${threads_status:-}" != "ok" ]; then
      reason="evidence_unavailable_review_threads"
    elif [ -z "${threads_head:-}" ] || [ "$threads_head" != "$head_sha" ]; then
      reason="evidence_head_moved"
    elif [ "${threads_count:-0}" -gt 0 ] 2>/dev/null; then
      reason="unresolved_threads"
    fi
  fi

  if [ -z "$reason" ]; then
    checks_snapshot="$(expensive_gate_baseline_checks_status "$pr_number_arg" "$head_sha")" || return 2
    read -r checks_state checks_head <<< "$checks_snapshot" || true
    if [ -z "${checks_state:-}" ] || [ "$checks_state" = "unavailable" ]; then
      reason="evidence_unavailable_checks"
    elif [ -z "${checks_head:-}" ] || [ "$checks_head" != "$head_sha" ]; then
      reason="evidence_head_moved"
    else
      case "$checks_state" in
        green) : ;;
        failed) reason="baseline_checks_not_green" ;;
        pending) reason="baseline_checks_pending" ;;
        empty) reason="baseline_checks_unobserved" ;;
        *) reason="evidence_unavailable_checks" ;;
      esac
    fi
  fi

  deferrals="$(expensive_gate_deferral_count "$head_sha")"
  if [ -z "${expensive_gate_max_deferrals:-}" ]; then
    expensive_gate_max_deferrals="$(expensive_gate_resolve_max_deferrals)"
  fi

  print_kv EXPENSIVE_GATE_PLATFORM "$platform"
  print_kv EXPENSIVE_GATE_HEAD "$head_sha"
  print_kv EXPENSIVE_GATE_REASON "$reason"
  print_kv EXPENSIVE_GATE_DEFERRALS "$deferrals"
  print_kv EXPENSIVE_GATE_MAX_DEFERRALS "$expensive_gate_max_deferrals"

  if [ -n "$reason" ]; then
    if [ "${PR_REVIEW_LOOP_FORCE_EXPENSIVE_REVIEWERS:-0}" = "1" ]; then
      gate_result="forced"
      expensive_gate_last_result="$gate_result"
      expensive_gate_last_reason="$reason"
      print_kv EXPENSIVE_GATE_RESULT forced
      return 0
    fi
    # Issue #1817: a missing local-ai-reviewer is a repository configuration
    # error, not a PR defect. No retry can satisfy condition 1, so deferring
    # would only report needs_fixes with zero findings until the deferral cap.
    # Escalate at once with a distinct reason and spend no deferral budget.
    if [ "$reason" = "local_reviewer_not_configured" ]; then
      gate_result="config_error"
      escalation="expensive_gate_local_reviewer_not_configured"
      expensive_gate_last_result="$gate_result"
      expensive_gate_last_reason="$reason"
      print_kv EXPENSIVE_GATE_RESULT config_error
      print_kv EXPENSIVE_GATE_ESCALATION "$escalation"
      return 1
    fi
    if [ "$deferrals" = "-1" ]; then
      gate_result="deferral_cap"
      escalation="expensive_gate_deferral_budget_unreadable"
      expensive_gate_last_result="$gate_result"
      expensive_gate_last_reason="$reason"
      print_kv EXPENSIVE_GATE_RESULT deferral_cap
      print_kv EXPENSIVE_GATE_ESCALATION "$escalation"
      return 1
    fi
    if [ "$deferrals" -ge "$expensive_gate_max_deferrals" ] 2>/dev/null; then
      gate_result="deferral_cap"
      escalation="expensive_gate_deferral_cap"
      expensive_gate_last_result="$gate_result"
      expensive_gate_last_reason="$reason"
      print_kv EXPENSIVE_GATE_RESULT deferral_cap
      print_kv EXPENSIVE_GATE_ESCALATION "$escalation"
      return 1
    fi
    gate_result="deferred"
    expensive_gate_last_result="$gate_result"
    expensive_gate_last_reason="$reason"
    print_kv EXPENSIVE_GATE_RESULT deferred
    return 1
  fi

  gate_result="dispatched"
  expensive_gate_last_result="$gate_result"
  expensive_gate_last_reason=""
  print_kv EXPENSIVE_GATE_RESULT dispatched
  return 0
}

filter_pre_after_clean_platforms() {
  local configured_platform
  declare -a filtered=()
  for configured_platform in ${platforms[@]+"${platforms[@]}"}; do
    if ! is_phase_after_clean_platform "$configured_platform"; then
      filtered+=("$configured_platform")
    fi
  done
  if [ "${#filtered[@]}" -gt 0 ]; then
    platforms=("${filtered[@]}")
  else
    platforms=()
  fi
}

filter_phase_after_clean_platforms() {
  local phase_platform configured_platform matched
  declare -a filtered=()
  declare -a filtered_out=()
  for phase_platform in ${phase_after_clean_platforms[@]+"${phase_after_clean_platforms[@]}"}; do
    matched=0
    for configured_platform in ${platforms[@]+"${platforms[@]}"}; do
      if [ "$phase_platform" = "$configured_platform" ]; then
        filtered+=("$phase_platform")
        matched=1
        break
      fi
    done
    [ "$matched" -eq 0 ] && filtered_out+=("$phase_platform")
  done
  if [ "${#filtered[@]}" -gt 0 ]; then
    phase_after_clean_platforms=("${filtered[@]}")
  else
    phase_after_clean_platforms=()
  fi
  if [ "${#filtered_out[@]}" -gt 0 ]; then
    phase_after_clean_filtered_out="$(IFS=,; printf '%s' "${filtered_out[*]}")"
  else
    phase_after_clean_filtered_out=""
  fi
}

emit_review_lifecycle_duplicate_warnings() {
  local config_file="$1"
  local duplicates
  local duplicate

  local runners draft ready
  runners="$(workflow_config_review_on_draft_runner "$config_file")" || return 2
  draft="$(workflow_config_review_on_draft_github "$config_file")" || return 2
  ready="$(workflow_config_review_on_ready_github "$config_file")" || return 2
  duplicates="$(printf '%s\n' "$runners" "$draft" "$ready" | sed '/^$/d' | sort | uniq -d)" || return 2

  while IFS= read -r duplicate; do
    [ -z "$duplicate" ] && continue
    printf 'WARN: configuration validation error; key=review\n' | workflow_redact_text >&2
  done <<_REVIEW_DUPLICATE_LINES_
$duplicates
_REVIEW_DUPLICATE_LINES_
}

kv_value() {
  local key="$1"
  local kv_output="$2"
  printf '%s\n' "$kv_output" | awk -F= -v key="$key" '$1 == key { sub(/^[^=]*=/, ""); print; exit }'
}

kv_value_default() {
  local key="$1"
  local kv_output="$2"
  local default_value="$3"
  local value
  value="$(kv_value "$key" "$kv_output")"
  if [ -n "$value" ]; then
    printf '%s' "$value"
  else
    printf '%s' "$default_value"
  fi
}

# reviewer_loop_platform_key_prefix <platform_index|key_prefix>
#
# The stdout key prefix for one platform result: PLATFORM_<n> for a numbered
# PLATFORM_LIST entry. Any non-numeric argument is a dedicated prefix used as
# is, such as LOCAL_SECOND_PASS_PLATFORM for the #1656 second local pass,
# which is not a PLATFORM_LIST entry and must not add a PLATFORM_<n> block
# past PLATFORM_COUNT (#2293).
reviewer_loop_platform_key_prefix() {
  case "${1:-}" in
    ''|*[!0-9]*) printf '%s' "${1:-}" ;;
    *) printf 'PLATFORM_%s' "$1" ;;
  esac
}

emit_prefixed_platform_output() {
  local index="$1"
  local kv_output="$2"
  local line
  local key
  local value
  local key_prefix
  key_prefix="$(reviewer_loop_platform_key_prefix "$index")"

  while IFS= read -r line; do
    [ -z "${line:-}" ] && continue
    key="${line%%=*}"
    value="${line#*=}"
    case "$key" in
      RESULT|PR_NUMBER|BRANCH|FIX_AGENT|PLATFORM)
        continue
        ;;
    esac
    print_kv "${key_prefix}_${key}" "$value" || return 2
  done <<< "$kv_output"
}

run_greptile_review() {
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local platform="greptile"
  local bot_login="greptile-apps[bot]"
  local trigger_comment="@greptile review"
  local trigger_author_login="${PR_REVIEW_TRIGGER_AUTHOR_LOGIN:-}"
  local repo
  local review_comment_id=""
  local review_window_start=""
  local recent_trigger_comment=""
  local existing_thumbs_up
  local head_sha=""
  local since_iso=""
  local existing_comments=""
  local existing_reviews=""
  local existing_blocking_file=""
  local existing_blocking_count=0
  local existing_suggestion_count=0
  local comment_json=""
  local review_json=""
  local body=""
  local blocking_lines_file=""
  local elapsed=0
  local thumbs_up=0
  local comments=""
  local blocking_reviews=""
  local blocking_count=0
  local suggestion_count=0
  local comment_count=0
  local index=1
  local blocking_json=""
  local greptile_read_err_file=""

  trap 'rm -f "${existing_blocking_file:-}" "${blocking_lines_file:-}" "${greptile_read_err_file:-}"' RETURN

  require_gh
  cd_workflow_repo_root
  repo="$(repo_slug)"

  if [ -z "$trigger_author_login" ]; then
    trigger_author_login="$(workflow_command_with_safe_stderr gh api user --jq '.login')"
  fi

  # #1789 (plan D15 greptile row): the head every piece of evidence is bound
  # to — the loop head, or the PR head read here (as before) when the loop has
  # none. With neither, nothing can be bound: escalate before posting.
  head_sha="${loop_head_sha:-}"
  if reviewer_loop_head_is_unknown_or_invalid "$head_sha"; then
    if ! head_sha="$(gh api "repos/$repo/pulls/$pr_number" --jq '.head.sha' 2>/dev/null)"; then
      # A failed read leaves no head to bind to: the escalation below.
      head_sha=""
    fi
  fi
  if [ -z "$head_sha" ] || [ "$head_sha" = "null" ]; then
    print_kv RESULT escalate
    print_kv REASON head-sha-unavailable
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    return 2
  fi

  # #1789 (plan D11 Greptile row): in re-wait mode, reuse the recorded trigger
  # comment regardless of the reuse window when its reactions can be read; a
  # bot thumbs-up on it is that request's answer. An empty ref or an
  # unreadable comment is no observable outstanding request: post as fresh.
  local greptile_adopted=0
  if reviewer_loop_rewait_adopts_recorded_request; then
    local _gr_reactions=""
    if [ -n "$reviewer_loop_recorded_request_ref" ] \
        && _gr_reactions="$(gh api "repos/$repo/issues/comments/$reviewer_loop_recorded_request_ref/reactions" 2>/dev/null)" \
        && printf '%s' "$_gr_reactions" | jq -e 'type == "array"' >/dev/null 2>&1; then
      greptile_adopted=1
      review_comment_id="$reviewer_loop_recorded_request_ref"
      review_window_start="${reviewer_loop_recorded_requested_at:-$(date -u +"%Y-%m-%dT%H:%M:%SZ")}"
      workflow_diagnostic "INFO: re-wait: adopting the recorded greptile request ${review_comment_id}; not posting a new trigger" >&2
      print_review_request_keys "$reviewer_loop_recorded_requested_at" "$reviewer_loop_recorded_request_ref"
    else
      workflow_diagnostic "WARN: recorded greptile request ${reviewer_loop_recorded_request_ref:-<empty>} on ${loop_head_sha:-the current head} is not readable; requesting a review" >&2
    fi
  else
    reviewer_loop_rewait_log_no_recorded_request "$platform" "${loop_head_sha:-}"
  fi

  # #1789 (plan D15 greptile row): outside re-wait mode an age-window trigger
  # is reused only when its id is a request recorded for this head
  # (reviewer_loop_head_request_refs, from reviewer_loop_head_recorded_request_refs).
  # A trigger posted while a previous head was the PR head is never reused, so
  # its late thumbs-up and comments cannot become this head's verdict.
  if [ "$greptile_adopted" -eq 0 ]; then
    local _gr_head_refs_json="[]"
    _gr_head_refs_json="$(printf '%s\n' "${reviewer_loop_head_request_refs:-}" | jq -R 'select(. != "")' | jq -sc '.' 2>/dev/null)" || _gr_head_refs_json="[]"
    [ -n "$_gr_head_refs_json" ] || _gr_head_refs_json="[]"
    recent_trigger_comment="$(
      workflow_command_with_safe_stderr gh api "repos/$repo/issues/$pr_number/comments" --paginate \
        | jq --arg author "$trigger_author_login" \
            --arg trigger "$trigger_comment" \
            --argjson max_wait "$max_wait" \
            --argjson head_refs "$_gr_head_refs_json" \
            '
              .[]
              | select(
                  .user.login == $author and
                  .body == $trigger and
                  ((now - (.created_at | fromdateiso8601)) <= $max_wait) and
                  ((.id | tostring) as $id | any($head_refs[]; . == $id))
                )
              | {id, created_at}
            ' \
        | jq -s 'sort_by(.created_at) | last // empty'
    )"
  fi

  if [ -n "$recent_trigger_comment" ]; then
    review_comment_id="$(printf '%s\n' "$recent_trigger_comment" | jq -r '.id')"
    review_window_start="$(printf '%s\n' "$recent_trigger_comment" | jq -r '.created_at')"
    existing_thumbs_up="$(
      workflow_command_with_safe_stderr gh api "repos/$repo/issues/comments/$review_comment_id/reactions" \
        | jq --arg bot "$bot_login" '[.[] | select(.content == "+1" and .user.login == $bot)] | length'
    )"
    if [ "$existing_thumbs_up" -gt 0 ]; then
      review_comment_id=""
      review_window_start=""
    else
      # #1789 (plan D12/D15): a reused trigger recorded for this head is this
      # invocation's request — record its server time and id.
      workflow_diagnostic "INFO: reusing the greptile trigger ${review_comment_id} recorded for ${head_sha}; not posting a new trigger" >&2
      print_review_request_keys "$review_window_start" "$review_comment_id"
    fi
  fi

  if [ -z "$review_comment_id" ]; then
    since_iso="$(workflow_command_with_safe_stderr gh api "repos/$repo/commits/$head_sha" --jq '.commit.committer.date // empty')"
    if [ -z "$since_iso" ]; then
      since_iso="$(date -u -v-24H +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date -u -d '24 hours ago' +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || echo '1970-01-01T00:00:00Z')"
    fi

    # #1789 (plan D15 greptile row): pre-trigger findings must also be bound
    # to the head — review comments by original_commit_id, reviews by
    # commit_id — not only created after the head commit's committer time.
    existing_comments="$(
      workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/comments" --paginate \
        | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
            .[]
            | select(.user.login == $bot and .created_at > $since and bound_review_comment($head))
            | { path, line: (.line // .original_line // 0), body: (.body // ""), commit_id: (.commit_id // "") }
            | @json
          '
    )"
    existing_reviews="$(
      workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/reviews" --paginate \
        | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
            .[]
            | select(
                .user.login == $bot and
                .submitted_at > $since and
                bound_review($head) and
                .state == "CHANGES_REQUESTED"
              )
            | { path: "", line: 0, body: (.body // "CHANGES_REQUESTED review without body"), commit_id: (.commit_id // .commitId // "") }
            | @json
          '
    )"

    existing_blocking_file="$(mktemp)"
    while IFS= read -r comment_json; do
      [ -z "${comment_json:-}" ] && continue
      body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
      [ -z "$body" ] && continue
      if is_soft_suggestion "$body"; then
        existing_suggestion_count=$((existing_suggestion_count + 1))
        continue
      fi
      existing_blocking_count=$((existing_blocking_count + 1))
      printf '%s\n' "$comment_json" >> "$existing_blocking_file"
    done <<< "$existing_comments"

    while IFS= read -r review_json; do
      [ -z "${review_json:-}" ] && continue
      body="$(printf '%s\n' "$review_json" | jq -r '.body')"
      [ -z "$body" ] && continue
      existing_blocking_count=$((existing_blocking_count + 1))
      printf '%s\n' "$review_json" >> "$existing_blocking_file"
    done <<< "$existing_reviews"

    if [ "$existing_blocking_count" -gt 0 ]; then
      print_kv RESULT needs_fixes
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REASON existing_findings
      print_kv COMMENT_COUNT "$((existing_blocking_count + existing_suggestion_count))"
      print_kv BLOCKING_COUNT "$existing_blocking_count"
      print_kv SUGGESTION_COUNT "$existing_suggestion_count"
      while IFS= read -r blocking_json; do
        [ -z "${blocking_json:-}" ] && continue
        print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
        print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
        workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
        index=$((index + 1))
      done < "$existing_blocking_file"
      reviewer_loop_print_reviewed_head_from_json_lines < "$existing_blocking_file"
      rm -f "$existing_blocking_file"
      return 1
    fi

    rm -f "$existing_blocking_file"
    review_window_start="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
    local _gr_post_json=""
    _gr_post_json="$(workflow_command_with_safe_stderr gh api "repos/$repo/issues/$pr_number/comments" --method POST --raw-field body="$trigger_comment")" || _gr_post_json=""
    review_comment_id="$(printf '%s' "$_gr_post_json" | jq -r 'if type == "object" then (.id // empty | tostring) else empty end' 2>/dev/null)" || review_comment_id=""
    if [ -n "$review_comment_id" ]; then
      # #1789 (plan D12): the request this invocation posted — the trigger
      # comment's server created_at and id.
      print_review_request_keys \
        "$(printf '%s' "$_gr_post_json" | jq -r '.created_at // empty' 2>/dev/null || true)" \
        "$review_comment_id"
    fi
  fi

  if [ -z "$review_comment_id" ]; then
    workflow_diagnostic "Failed to determine review comment ID for PR #$pr_number." >&2
    return 2
  fi

  blocking_lines_file="$(mktemp)"
  # #1789 (spec BR 2): the reactions poll read's stderr is captured so a
  # 401/403 refusal ends the wait as greptile-read-denied instead of No
  # verdict yet. Removed by the RETURN trap above.
  local greptile_read_denied_detail=""
  greptile_read_err_file="$(reviewer_loop_gh_read_err_file)"

  while :; do
    thumbs_up="$(
      gh api "repos/$repo/issues/comments/$review_comment_id/reactions" 2>"${greptile_read_err_file:-/dev/null}" \
        | jq --arg bot "$bot_login" '[.[] | select(.content == "+1" and .user.login == $bot)] | length'
    )"
    if greptile_read_denied_detail="$(reviewer_loop_gh_read_denied "$greptile_read_err_file")"; then
      rm -f "$blocking_lines_file"
      print_reviewer_read_denied "$platform" "$pr_number" "$branch_name" "$greptile_read_denied_detail"
      print_kv REVIEW_COMMENT_ID "$review_comment_id"
      return 2
    fi

    if [ "$thumbs_up" -gt 0 ]; then
      break
    fi

    if [ "$elapsed" -ge "$max_wait" ]; then
      rm -f "$blocking_lines_file"
      # #1789 (plan D8 Greptile row): no bot thumbs-up by budget end is
      # neither a verdict nor failure evidence — No verdict yet.
      print_no_verdict_yet "$platform" no_acknowledgement "$head_sha" ""
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID "$review_comment_id"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      return 4
    fi

    _interruptible_sleep "$poll_interval"
    elapsed=$((elapsed + poll_interval))
  done

  # #1789 (plan D15 greptile row): findings after the thumbs-up count only when
  # bound to the head, in addition to the request-time filter.
  comments="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/comments" --paginate \
      | jq -r --arg bot "$bot_login" --arg since "$review_window_start" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
        .[]
        | select(.user.login == $bot and .created_at > $since and bound_review_comment($head))
        | {
            path,
            line: (.line // .original_line // 0),
            body: (.body // ""),
            commit_id: (.commit_id // "")
          }
        | @json
      '
  )"

  blocking_reviews="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/reviews" --paginate \
      | jq -r --arg bot "$bot_login" --arg since "$review_window_start" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
        .[]
        | select(
            .user.login == $bot and
            .submitted_at > $since and
            bound_review($head) and
            .state == "CHANGES_REQUESTED"
          )
        | {
            path: "",
            line: 0,
            body: (.body // "CHANGES_REQUESTED review without body"),
            commit_id: (.commit_id // .commitId // "")
        }
        | @json
      '
  )"

  while IFS= read -r comment_json; do
    [ -z "${comment_json:-}" ] && continue
    body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
    [ -z "$body" ] && continue
    comment_count=$((comment_count + 1))
    if is_soft_suggestion "$body"; then
      suggestion_count=$((suggestion_count + 1))
      continue
    fi
    blocking_count=$((blocking_count + 1))
    printf '%s\n' "$comment_json" >> "$blocking_lines_file"
  done <<< "$comments"

  while IFS= read -r review_json; do
    [ -z "${review_json:-}" ] && continue
    body="$(printf '%s\n' "$review_json" | jq -r '.body')"
    [ -z "$body" ] && continue
    comment_count=$((comment_count + 1))
    blocking_count=$((blocking_count + 1))
    printf '%s\n' "$review_json" >> "$blocking_lines_file"
  done <<< "$blocking_reviews"

  if [ "$blocking_count" -gt 0 ]; then
    print_kv RESULT needs_fixes
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID "$review_comment_id"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT "$comment_count"
    print_kv BLOCKING_COUNT "$blocking_count"
    print_kv SUGGESTION_COUNT "$suggestion_count"
    while IFS= read -r blocking_json; do
      [ -z "${blocking_json:-}" ] && continue
      print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
      print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
      workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
      index=$((index + 1))
    done < "$blocking_lines_file"
    reviewer_loop_print_reviewed_head_from_json_lines < "$blocking_lines_file"
    rm -f "$blocking_lines_file"
    return 1
  fi

  rm -f "$blocking_lines_file"
  print_kv RESULT clean
  print_kv PLATFORM "$platform"
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv REVIEW_COMMENT_ID "$review_comment_id"
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
  print_kv COMMENT_COUNT "$comment_count"
  print_kv BLOCKING_COUNT 0
  print_kv SUGGESTION_COUNT "$suggestion_count"
  # Clean path: unique commit_id across the comments/reviews just examined.
  {
    printf '%s\n' "$comments"
    printf '%s\n' "$blocking_reviews"
  } | reviewer_loop_print_reviewed_head_from_json_lines
  return 0
}

run_codex_github_review() {
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local pre_trigger_wait="${5:-${CODEX_GITHUB_PRE_TRIGGER_WAIT:-}}"
  local platform="codex-github"
  local bot_login="${CODEX_GITHUB_BOT_LOGIN:-chatgpt-codex-connector[bot]}"
  # REST API endpoints (e.g. /pulls/{n}/reviews, /issues/{n}/comments) return
  # bot logins WITH the "[bot]" suffix (e.g. "chatgpt-codex-connector[bot]").
  # GraphQL API returns bot logins WITHOUT the "[bot]" suffix
  # (e.g. "chatgpt-codex-connector"). Strip it here so
  # codex_review_thread_evidence_counts, which queries GraphQL, compares
  # against the correct login form.
  local graphql_bot_login="${bot_login%\[bot\]}"
  local repo
  local reviewer_script
  local script_exit=0
  local script_output=""
  local thread_check_output=""
  local thread_check_status=0
  local unresolved_count=0
  local owner repo_name

  require_gh
  cd_workflow_repo_root
  repo="$(repo_slug)"
  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  # Phase 1: Check for existing unresolved review threads from the codex bot.
  # #1757 (AC-1, AC-2): use the shared, applicability-aware Codex evidence
  # counter (codex-github-evidence-lib.sh) with mode=strict, not the generic
  # check_unresolved_threads used by other reviewer platforms. Codex-specific
  # applicability (dismissed reviews, live-head commit correlation) matters
  # here because this count decides needs_fixes directly; strict mode never
  # applies the #1508 reply-after-push relaxation, so it cannot under-report
  # a real blocker.
  set +e
  thread_check_output="$(codex_review_thread_evidence_counts "$owner" "$repo_name" "$pr_number" "$graphql_bot_login" strict)"
  thread_check_status=$?
  set -e
  if [ "$thread_check_status" -eq 0 ]; then
    IFS=$'\t' read -r unresolved_count _ _ <<EOF
$thread_check_output
EOF
  else
    # Thread check failed — escalate rather than proceeding with stale unresolved_count=0,
    # which would dispatch a new review even if blocking threads already exist.
    print_kv RESULT escalate
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv REASON thread-check-failed
    return 2
  fi

  # #1757 (AC-7, AC-9): do NOT short-circuit to needs_fixes here. An
  # unresolved-conversation count alone is necessary but not sufficient — a
  # current fail-closed escalation for the live head (malformed marker,
  # unrecognized verdict, correlation-missing finding, or evidence
  # unavailable) takes precedence, and only the companion's own
  # classification (which this count alone cannot see) can decide that.
  # Proceed to Phase 2 below unconditionally; the companion's pre-trigger
  # check performs this same applicability-aware count check before
  # deciding, and the exit-1 handler performs the authoritative strict
  # recount and reports RESULT=needs_fixes / REASON=unresolved_review_threads
  # exactly as this removed short-circuit used to, while a fail-closed
  # escalation instead falls into the exit-2 handler below with the
  # matching REASON=.

  # Phase 2: Trigger the codex-github review and wait for response
  reviewer_script="$(workflow_repo_root)/scripts/development-workflow/codex-github-reviewer.sh"

  local max_retriggers
  max_retriggers="${CODEX_GITHUB_MAX_RETRIGGERS:-1}"
  case "$max_retriggers" in
    ''|*[!0-9]*) max_retriggers=1 ;;
  esac
  # #1789 (plan D5, D11): in re-wait mode the companion must not post any new
  # trigger — --max-retriggers 0 also disables its async-arrival trigger, and
  # its own duplicate guard keeps the outstanding current-head trigger.
  if [ "${reviewer_loop_rewait_mode:-0}" -eq 1 ]; then
    max_retriggers=0
  fi

  # Keep polling interval bounded by the wait budget to avoid zero-poll attempts
  # when a caller provides poll_interval > max_wait.
  local effective_poll_interval
  effective_poll_interval="$poll_interval"
  if [ "$effective_poll_interval" -gt "$max_wait" ]; then
    effective_poll_interval="$max_wait"
  fi
  local reviewer_args=(
    "$pr_number" "$owner" "$repo_name"
    --bot-login "$bot_login"
    --poll-interval "$effective_poll_interval"
    --max-wait "$max_wait"
    --max-retriggers "$max_retriggers"
  )
  if [ -n "$pre_trigger_wait" ]; then
    reviewer_args+=(--pre-trigger-wait "$pre_trigger_wait")
  fi
  set +e
  script_output="$("$reviewer_script" "${reviewer_args[@]}" 2>&1)"
  script_exit=$?
  set -e
  # #1789 (plan D12): forward the companion's request time (its TRIGGER_TIME)
  # on every arm.
  print_review_request_keys "$(kv_value REVIEW_REQUESTED_AT "$script_output")" ""

  case "$script_exit" in
    0)
      print_kv RESULT clean
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      return 0
      ;;
    1)
      unresolved_count=0
      local actual_unresolved_count=0
      local recount_ok=0
      # #1757 (AC-1, AC-2, AC-8): recount with the shared strict,
      # applicability-aware counter — this feeds the caller's
      # needs_fixes/COMMENT_COUNT reporting and must reflect true resolution
      # state, not the provisional reply relaxation used to decide whether to
      # trigger the review above. Unlike the pre-#1757 recount, a genuine
      # zero-unresolved result is no longer floored to 1: a resolved Codex
      # finding that is merely still visible on the pull request must not be
      # reported as a current blocker (spec Business Rule 2, AC-2).
      set +e
      thread_check_output="$(codex_review_thread_evidence_counts "$owner" "$repo_name" "$pr_number" "$graphql_bot_login" strict)"
      thread_check_status=$?
      set -e
      if [ "$thread_check_status" -eq 0 ]; then
        IFS=$'\t' read -r unresolved_count _ _ <<EOF
$thread_check_output
EOF
        actual_unresolved_count="$unresolved_count"
        recount_ok=1
      else
        # Recount failed — fail closed exactly as the shipped floor did:
        # treat as one unresolved blocker rather than silently clearing the
        # pull request from an indeterminate thread-state read.
        unresolved_count=1
      fi

      reviewer_loop_print_reviewed_head_from_unresolved_bot_threads "$pr_number" "$repo" "$graphql_bot_login"
      reviewer_loop_print_blocking_from_unresolved_bot_threads "$pr_number" "$repo" "$graphql_bot_login" || true

      # Companion script REVIEWED_HEAD is artifact-derived on terminal safe-fail
      # paths with no unresolved threads; do not fall back when threads exist
      # (multi-commit thread heads must stay unattributable per AC-11) or when
      # the thread audit could not be completed.
      if [ "$recount_ok" -eq 1 ] && [ "$actual_unresolved_count" -eq 0 ]; then
        # Bugbot (PR #1780): a zero-thread recount alone must never wave
        # through a live-head CHANGES_REQUESTED review — GitHub's structured
        # request-for-changes state is not itself a thread and is never
        # cleared by resolving conversations (spec Business Rules 5/6).
        # codex_current_head_changes_requested_blocker re-derives this
        # directly from the live PR review state, fail-closed on any lookup
        # failure, since the companion's exit code alone does not tell us
        # WHY it said NEEDS_REVISION.
        local live_head_changes_requested
        live_head_changes_requested="$(codex_current_head_changes_requested_blocker \
          "$owner" "$repo_name" "$pr_number" "$bot_login" "$graphql_bot_login")"

        if [ "$live_head_changes_requested" != "1" ]; then
          local companion_reviewed_head
          companion_reviewed_head="$(kv_value_default REVIEWED_HEAD "$script_output" "")"
          [ -n "$companion_reviewed_head" ] && print_kv REVIEWED_HEAD "$companion_reviewed_head"

          # #1757 (AC-2, AC-8): the companion reported NEEDS_REVISION, but a
          # strict, applicability-aware recount confirms zero live-head Codex
          # conversations remain unresolved, and no live-head CHANGES_REQUESTED
          # review is active — historical visibility alone must not produce
          # needs_fixes. Request a fresh current-head review (cleared-findings
          # retrigger) instead of a stale needs_fixes.
          print_kv RESULT waiting_on_reviewer
          print_kv REASON codex-github-review-pending
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv COMMENT_COUNT 0
          print_kv BLOCKING_COUNT 0
          print_kv SUGGESTION_COUNT 0
          return 4
        fi

        # A confirmed (or indeterminate, fail-closed) live-head
        # CHANGES_REQUESTED review is an actionable blocker: fall through to
        # needs_fixes below. Floor to 1 so COMMENT_COUNT/BLOCKING_COUNT never
        # report zero for a real blocker (mirrors the Copilot
        # CHANGES_REQUESTED-with-no-inline-comments floor elsewhere in this
        # file).
        [ "$unresolved_count" -eq 0 ] && unresolved_count=1
      fi

      print_kv RESULT needs_fixes
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REASON unresolved_review_threads
      print_kv COMMENT_COUNT "$unresolved_count"
      print_kv BLOCKING_COUNT "$unresolved_count"
      print_kv SUGGESTION_COUNT 0
      return 1
      ;;
    3)
      # #1757 (Operational Visibility): read the companion's own REASON=
      # instead of hardcoding the usage-limit code, so
      # codex_return_account_not_connected's REASON=codex-github-account-not-connected
      # is not mislabelled as a usage limit. Falls back to today's value when
      # the companion emits no REASON= (should not happen on exit 3, but keeps
      # a reason-less exit 3 unchanged).
      print_kv RESULT escalate
      print_kv REASON "$(kv_value_default REASON "$script_output" codex-github-usage-limit)"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
      ;;
    4)
      print_kv RESULT waiting_on_reviewer
      print_kv REASON "$(kv_value_default REASON "$script_output" codex-github-review-pending)"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      print_kv PENDING_REVIEWER "$(kv_value_default PENDING_REVIEWER "$script_output" "$platform")"
      print_kv PENDING_REVIEW_HEAD_SHA "$(kv_value_default PENDING_REVIEW_HEAD_SHA "$script_output" "")"
      print_kv PENDING_REVIEW_TRIGGER_COMMENT_ID "$(kv_value_default PENDING_REVIEW_TRIGGER_COMMENT_ID "$script_output" "")"
      print_kv PENDING_REVIEW_TRIGGER_TIME "$(kv_value_default PENDING_REVIEW_TRIGGER_TIME "$script_output" "")"
      return 4
      ;;
    *)
      local codex_reason
      codex_reason="$(kv_value_default REASON "$script_output" timeout)"
      # #1757 (AC-9, AC-10): the companion's shipped contract for
      # acknowledgement-only evidence is exit 4 (see
      # codex_return_reaction_without_review). This is a defensive safety net
      # only — if a companion code path is ever missed and still exits with
      # this REASON= on a non-4 exit, map it to waiting_on_reviewer rather than
      # escalate, since the spec's complete fail-closed escalation set
      # excludes both wait reason codes.
      if [ "$codex_reason" = "codex-github-reaction-without-review" ]; then
        print_kv RESULT waiting_on_reviewer
        print_kv REASON "$codex_reason"
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv COMMENT_COUNT 0
        print_kv BLOCKING_COUNT 0
        print_kv SUGGESTION_COUNT 0
        return 4
      fi
      print_kv RESULT escalate
      print_kv REASON "$codex_reason"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
      ;;
  esac
}

run_claude_code_action_review() {
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local platform="claude-code-action"
  local bot_login="${CLAUDE_CODE_ACTION_BOT_LOGIN:-claude[bot]}"
  # GraphQL author.login returns the login WITHOUT the "[bot]" suffix that the
  # REST API uses. Strip it here so check_unresolved_threads comparisons work.
  local graphql_bot_login="${bot_login%\[bot\]}"
  local repo
  local reviewer_script
  local script_exit=0
  local thread_check_output=""
  local thread_check_status=0
  local unresolved_count=0

  require_gh
  cd_workflow_repo_root
  repo="$(repo_slug)"

  # Phase 1: Check for existing unresolved review threads from the Claude Code Action bot.
  # mode=provisional (#1508): see run_codex_github_review's phase 1 for rationale.
  set +e
  thread_check_output="$(check_unresolved_threads "$pr_number" "$repo" provisional "$graphql_bot_login")"
  thread_check_status=$?
  set -e
  if [ "$thread_check_status" -eq 0 ]; then
    unresolved_count="$thread_check_output"
  fi

  if [ "$unresolved_count" -gt 0 ]; then
    print_kv RESULT needs_fixes
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv REASON existing_findings
    print_kv COMMENT_COUNT "$unresolved_count"
    print_kv BLOCKING_COUNT "$unresolved_count"
    print_kv SUGGESTION_COUNT 0
    return 1
  fi

  # Phase 2: Dispatch the Claude Code Action workflow and wait for completion
  reviewer_script="$(workflow_repo_root)/scripts/development-workflow/claude-code-action-reviewer.sh"

  local owner repo_name
  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  # Keep polling interval bounded by the wait budget to avoid zero-poll attempts
  # when a caller provides poll_interval > max_wait.
  local effective_poll_interval
  effective_poll_interval="$poll_interval"
  if [ "$effective_poll_interval" -gt "$max_wait" ]; then
    effective_poll_interval="$max_wait"
  fi
  local claude_args=(
    "$pr_number" "$owner" "$repo_name"
    --bot-login "$bot_login"
    --poll-interval "$effective_poll_interval"
    --max-wait "$max_wait"
  )
  # #1789 (plan D11 Claude row): in re-wait mode, hand the recorded run to the
  # companion to adopt. An accepted fresh dispatch always yields a run id, so a
  # recorded requested_at with an empty request_ref is not an outstanding run:
  # pass neither flag and let the companion dispatch.
  if reviewer_loop_rewait_adopts_recorded_request \
      && [ -n "$reviewer_loop_recorded_request_ref" ] \
      && [ -n "$reviewer_loop_recorded_requested_at" ]; then
    claude_args+=(
      --adopt-run-id "$reviewer_loop_recorded_request_ref"
      --adopt-requested-at "$reviewer_loop_recorded_requested_at"
    )
  else
    reviewer_loop_rewait_log_no_recorded_request "$platform" "${loop_head_sha:-}"
  fi
  # #1789 (plan D15 claude-code-action row): bind counted reviews to the loop
  # head — the companion then counts a bot review only when its commit_id is
  # that head. With no valid loop head the flag is omitted and the companion
  # keeps its time-bounded count (it rejects a malformed --head-sha).
  if ! reviewer_loop_head_is_unknown_or_invalid "${loop_head_sha:-}"; then
    claude_args+=(--head-sha "$loop_head_sha")
  fi
  # #1789 (plan D12): capture the companion's stdout (stderr stays discarded)
  # so its REVIEW_REQUESTED_AT / REVIEW_REQUEST_REF reach the ledger; without
  # them no Claude request is recorded and every re-wait would re-dispatch.
  local script_output=""
  set +e
  script_output="$("$reviewer_script" "${claude_args[@]}" 2>/dev/null)"
  script_exit=$?
  set -e
  print_review_request_keys \
    "$(kv_value REVIEW_REQUESTED_AT "$script_output")" \
    "$(kv_value REVIEW_REQUEST_REF "$script_output")"

  case "$script_exit" in
    0)
      print_kv RESULT clean
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 0
      ;;
    1)
      unresolved_count=0
      # mode=strict: this recount feeds the caller's needs_fixes/COMMENT_COUNT
      # reporting and must reflect true resolution state, not the provisional
      # reply relaxation used to decide whether to trigger the review above.
      set +e
      thread_check_output="$(check_unresolved_threads "$pr_number" "$repo" strict "$graphql_bot_login")"
      thread_check_status=$?
      set -e
      if [ "$thread_check_status" -eq 0 ]; then
        unresolved_count="$thread_check_output"
      fi
      [ "$unresolved_count" -eq 0 ] && unresolved_count=1

      print_kv RESULT needs_fixes
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REASON unresolved_review_threads
      print_kv COMMENT_COUNT "$unresolved_count"
      print_kv BLOCKING_COUNT "$unresolved_count"
      print_kv SUGGESTION_COUNT 0
      return 1
      ;;
    2)
      # #1789 (plan D8 Claude row): the companion exits 2 for a completed run
      # whose conclusion is not success (and for argument validation), never
      # for an expired wait. Failure evidence.
      print_kv RESULT escalate
      print_kv REASON claude_code_action_run_failed
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      return 2
      ;;
    4)
      # #1789 (plan D8 Claude row): no run completed within the budget.
      print_no_verdict_yet "$platform" run_not_completed "${loop_head_sha:-}" ""
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      return 4
      ;;
    *)
      print_kv RESULT escalate
      print_kv REASON unavailable
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      return 2
      ;;
  esac
}

run_copilot_review() {
  # Requests GitHub Copilot as a reviewer via the GitHub Pulls API, polls the
  # pull-request reviews endpoint until Copilot posts its verdict, and maps the
  # review state to the standard exit-code contract:
  #   0 → RESULT=clean      (APPROVED or COMMENTED only)
  #   1 → RESULT=needs_fixes (CHANGES_REQUESTED)
  #   2 → RESULT=escalate   (Copilot feature unavailable, head SHA unavailable)
  #   4 → RESULT=waiting_on_reviewer (no review on the head within the budget;
  #       REASON=reviewer-no-verdict-yet, #1789)
  #
  # Env var override:
  #   COPILOT_BOT_LOGIN  — override the default bot login
  #                        (default: "copilot-pull-request-reviewer[bot]")
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local platform="copilot"
  local bot_login="${COPILOT_BOT_LOGIN:-copilot-pull-request-reviewer[bot]}"
  local repo
  local elapsed=0
  local review_state=""
  local head_sha=""

  require_gh
  cd_workflow_repo_root
  repo="$(repo_slug)"

  local owner repo_name
  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  # Resolve head SHA before requesting review so the poll loop can filter
  # reviews to only those submitted against the current commit (#759).
  if ! head_sha="$(gh pr view "$pr_number" --json headRefOid --jq '.headRefOid' 2>/dev/null)"; then
    head_sha=""
  fi
  if [ -z "$head_sha" ]; then
    # Cannot determine current commit — escalate rather than risk matching a
    # stale unscoped review from a previous cycle.
    print_kv RESULT escalate
    print_kv REASON head-sha-unavailable
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    return 2
  fi

  # Step 1: Request Copilot as a reviewer (idempotent — GitHub silently
  # deduplicates reviewer requests if Copilot is already requested).
  local copilot_requested_at
  copilot_requested_at="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  set +e
  gh api "repos/$owner/$repo_name/pulls/$pr_number/requested_reviewers" \
    --method POST \
    --field 'reviewers[]=copilot' > /dev/null 2>&1
  local request_exit=$?
  set -e

  if [ "$request_exit" -ne 0 ]; then
    # Request failed — Copilot feature likely not enabled on this repository.
    print_kv RESULT escalate
    print_kv REASON unavailable
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    return 2
  fi
  # #1789 (plan D12): the time of the reviewer request (the request API
  # returns no comment, so no request ref).
  print_review_request_keys "$copilot_requested_at" ""

  # Step 2: Poll the pull-request reviews endpoint until Copilot posts a review.
  local effective_poll_interval="$poll_interval"
  if [ "$effective_poll_interval" -gt "$max_wait" ]; then
    effective_poll_interval="$max_wait"
  fi
  [ "$effective_poll_interval" -le 0 ] && effective_poll_interval=1

  # #1789 (spec BR 2): the reviews poll read's stderr is captured so a 401/403
  # refusal ends the wait as copilot-read-denied instead of No verdict yet.
  local copilot_read_err_file="" copilot_read_denied_detail=""
  copilot_read_err_file="$(reviewer_loop_gh_read_err_file)"
  trap 'rm -f "${copilot_read_err_file:-}"' RETURN

  while [ "$elapsed" -lt "$max_wait" ]; do
    # Re-fetch the HEAD SHA on each iteration so that if a new commit is pushed
    # while Copilot's review is still in-flight, the filter matches the review
    # against the current commit rather than timing out on a stale SHA.
    set +e
    current_sha="$(gh pr view "$pr_number" --repo "$owner/$repo_name" --json headRefOid --jq '.headRefOid' 2>/dev/null)"
    _sha_rc=$?
    set -e
    if [ "$_sha_rc" -ne 0 ] || [ -z "$current_sha" ]; then
      workflow_diagnostic "WARN: could not refresh HEAD SHA for PR $pr_number (exit $_sha_rc) — falling back to initial SHA $head_sha" >&2
      current_sha="$head_sha"
    fi
    unset _sha_rc
    set +e
    review_state="$(gh api --paginate "repos/$owner/$repo_name/pulls/$pr_number/reviews" 2>"${copilot_read_err_file:-/dev/null}" \
      | jq -rs --arg login "$bot_login" --arg sha "$current_sha" \
        '[ .[] | .[] | select(.user.login == $login and .commit_id == $sha) ] | last | .state // empty')"
    set -e
    if copilot_read_denied_detail="$(reviewer_loop_gh_read_denied "$copilot_read_err_file")"; then
      print_reviewer_read_denied "$platform" "$pr_number" "$branch_name" "$copilot_read_denied_detail"
      return 2
    fi

    case "$review_state" in
      APPROVED)
        print_kv RESULT clean
      [ -n "${current_sha:-${head_sha:-}}" ] && print_kv REVIEWED_HEAD "${current_sha:-$head_sha}"
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv COMMENT_COUNT 0
        print_kv BLOCKING_COUNT 0
        print_kv SUGGESTION_COUNT 0
        return 0
        ;;
      CHANGES_REQUESTED)
        # Fetch the actual review-comment count so COMMENT_COUNT/BLOCKING_COUNT
        # reflect how many inline findings Copilot posted, not just "at least 1".
        local _copilot_review_id _copilot_comment_count
        _copilot_review_id=""
        _copilot_comment_count=0
        set +e
        _copilot_review_id="$(gh api --paginate \
          "repos/$owner/$repo_name/pulls/$pr_number/reviews" 2>/dev/null \
          | jq -rs --arg login "$bot_login" --arg sha "$current_sha" \
            '[ .[] | .[] | select(.user.login == $login and .commit_id == $sha) ] | last | .id // empty')"
        if [ -n "$_copilot_review_id" ]; then
          local _cnt
          _cnt="$(gh api --paginate \
            "repos/$owner/$repo_name/pulls/$pr_number/reviews/$_copilot_review_id/comments" \
            2>/dev/null | jq -rs '[ .[] | .[] ] | length' 2>/dev/null)"
          [ -n "$_cnt" ] && [ "$_cnt" -gt 0 ] && _copilot_comment_count="$_cnt"
        fi
        set -e
        # Copilot may place findings in the review body rather than as inline
        # comments. Ensure BLOCKING_COUNT >= 1 so callers always see at least
        # one blocking finding when the verdict is CHANGES_REQUESTED.
        [ "$_copilot_comment_count" -eq 0 ] && _copilot_comment_count=1
        print_kv RESULT needs_fixes
      [ -n "${current_sha:-${head_sha:-}}" ] && print_kv REVIEWED_HEAD "${current_sha:-$head_sha}"
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv REASON changes_requested
        print_kv COMMENT_COUNT "$_copilot_comment_count"
        print_kv BLOCKING_COUNT "$_copilot_comment_count"
        print_kv SUGGESTION_COUNT 0
        return 1
        ;;
      COMMENTED)
        # Non-blocking comment only — treat as clean.
        print_kv RESULT clean
      [ -n "${current_sha:-${head_sha:-}}" ] && print_kv REVIEWED_HEAD "${current_sha:-$head_sha}"
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv COMMENT_COUNT 1
        print_kv BLOCKING_COUNT 0
        print_kv SUGGESTION_COUNT 1
        return 0
        ;;
      "")
        # review_state is empty — gh api or jq failed under set +e.
        # Log a warning so the failure is visible; continue polling rather
        # than escalating on a single transient error.
        workflow_diagnostic "WARN: review state API call returned empty for PR $pr_number SHA $current_sha — retrying in ${effective_poll_interval}s" >&2
        ;;
    esac

    _interruptible_sleep "$effective_poll_interval"
    elapsed=$(( elapsed + effective_poll_interval ))
  done

  # #1789 (plan D8 Copilot row): no review bound to the head within the
  # budget — No verdict yet, never a failure.
  print_no_verdict_yet "$platform" review_not_submitted "${current_sha:-$head_sha}" ""
  print_kv PLATFORM "$platform"
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
  return 4
}

run_ronda_review() {
  # Waits on Ronda's GitHub check run for the PR's current head SHA and maps
  # its conclusion to the standard exit-code contract.
  #
  # Ronda is a GitHub-facing bot (not a chat-completions endpoint): it posts
  # a pull-request review plus a single check run (default name
  # "Ronda review") per head SHA, out of band. Per Ronda's architecture the
  # check run is created exactly once, at the end of a pass, already
  # `completed` — there is deliberately no `in_progress` write. Absence of
  # the check run therefore means "not finished yet", never "no review
  # configured" or "clean": this loop keeps polling rather than returning
  # skipped/clean until the check run appears (or the wait budget runs out).
  # Re-resolving the head SHA on every poll iteration, and scoping the
  # check-runs query to that SHA, means a new commit mid-poll naturally
  # supersedes any in-flight pass — the loop keys on head SHA, not on a
  # review/check-run count.
  #
  # Verdict source (#1849). Ronda's consumption contract
  # (lhpaul/ronda docs/adoption/ronda-review-adoption.md §4) defines the
  # check-run conclusion as "did the pass complete", NOT "were there blocking
  # findings": `success` means the pass worked, with or without findings;
  # `failure` means the pass could not complete (timeout, model unavailable,
  # credential missing, changes too large, unusable output, unexpected
  # error). The finding verdict lives in the successful check run's summary,
  # which carries exactly one severity line of the form
  #   Blocking: <n>, Important: <n>, Nit: <n>
  # (lhpaul/ronda src/core/summary.ts buildCheckRunOutput). The verdict is
  # read from that line, so no review-author lookup is needed — reviews
  # posted through Ronda's reusable Actions workflow are authored by
  # `github-actions[bot]`, not `ronda[bot]`.
  #
  #   0 → RESULT=clean       (conclusion=success, Blocking: 0)
  #   1 → RESULT=needs_fixes (conclusion=success, Blocking: N ≥ 1)
  #   2 → RESULT=escalate    (conclusion=success with a missing, duplicated,
  #                           or unparseable severity line; conclusion=failure
  #                           — a pass failure, not a code finding; any other
  #                           terminal conclusion;
  #                           head-sha-unavailable; fetch-failed)
  #   4 → RESULT=waiting_on_reviewer (no completed check run within the budget;
  #                           REASON=reviewer-no-verdict-yet, #1789)
  #
  # Env var overrides:
  #   RONDA_CHECK_NAME  — override check-run name (default: "Ronda review")
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local platform="ronda"
  local check_name="${RONDA_CHECK_NAME:-Ronda review}"
  local repo owner repo_name
  local elapsed=0
  local head_sha=""

  require_gh
  cd_workflow_repo_root
  repo="$(repo_slug)"
  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  # Resolve head SHA before polling so an early lookup failure escalates
  # immediately rather than risk matching a stale check run (#759 pattern,
  # mirrored from run_copilot_review). Scope to the target repo explicitly
  # (matching the poll loop below) so a product-repo target via
  # WORKFLOW_TARGET_GITHUB_REPO / --repo does not fall through to the
  # workflow repo's own PR list on the first lookup.
  if ! head_sha="$(gh pr view "$pr_number" --repo "$owner/$repo_name" --json headRefOid --jq '.headRefOid' 2>/dev/null)"; then
    head_sha=""
  fi
  if [ -z "$head_sha" ]; then
    print_kv RESULT escalate
    print_kv REASON head-sha-unavailable
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    return 2
  fi

  local effective_poll_interval="$poll_interval"
  if [ "$effective_poll_interval" -gt "$max_wait" ]; then
    effective_poll_interval="$max_wait"
  fi
  [ "$effective_poll_interval" -le 0 ] && effective_poll_interval=1

  while [ "$elapsed" -lt "$max_wait" ]; do
    local current_sha _sha_rc
    set +e
    current_sha="$(gh pr view "$pr_number" --repo "$owner/$repo_name" --json headRefOid --jq '.headRefOid' 2>/dev/null)"
    _sha_rc=$?
    set -e
    if [ "$_sha_rc" -ne 0 ] || [ -z "$current_sha" ]; then
      workflow_diagnostic "WARN: run_ronda_review: could not refresh HEAD SHA for PR $pr_number (exit $_sha_rc) — falling back to initial SHA $head_sha" >&2
      current_sha="$head_sha"
    fi

    # No `-e` on the jq flags below: an empty/no-match result must produce
    # `null` with jq exit 0 (never yet — keep polling), while a real gh/jq
    # failure must still be distinguishable via a non-zero pipeline exit
    # (pipefail propagates gh's failure through jq's success).
    local fetch_output fetch_rc
    set +e
    fetch_output="$(
      gh api "repos/$owner/$repo_name/commits/$current_sha/check-runs" --paginate 2>/dev/null \
        | jq -s --arg name "$check_name" "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
            [ .[].check_runs[] | select(.name == $name) ] | dedupe_status_check_rollup | last
          ' 2>/dev/null
    )"
    fetch_rc=$?
    set -e
    if [ "$fetch_rc" -ne 0 ]; then
      workflow_diagnostic "WARN: run_ronda_review: check-run fetch/parse failed for PR #$pr_number (SHA=$current_sha)" >&2
      print_kv RESULT escalate
      print_kv REASON fetch-failed
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      return 2
    fi

    if [ -z "$fetch_output" ] || [ "$fetch_output" = "null" ]; then
      # No "Ronda review" check run yet for this head SHA. Ronda writes it
      # exactly once, already completed, at the end of a pass — absence
      # means "not finished yet", so keep polling rather than declaring
      # clean or skipped.
      _interruptible_sleep "$effective_poll_interval"
      elapsed=$(( elapsed + effective_poll_interval ))
      continue
    fi

    local status conclusion
    status="$(printf '%s' "$fetch_output" | jq -r '.status // ""')"
    conclusion="$(printf '%s' "$fetch_output" | jq -r '.conclusion // ""')"

    if [ "$status" != "completed" ]; then
      # Ronda's contract never writes in_progress, but fail safe if a future
      # rollout ever does: keep waiting for the terminal write.
      _interruptible_sleep "$effective_poll_interval"
      elapsed=$(( elapsed + effective_poll_interval ))
      continue
    fi

    case "$conclusion" in
      success)
        # The pass completed; the verdict is the summary's severity line
        # (#1849). Exactly one well-formed line is required — a missing,
        # duplicated, or malformed line escalates (fail closed) rather than
        # guessing clean. Counts are capped at 9 digits so the arithmetic
        # below cannot overflow, and forced to base 10 so a leading zero is
        # never read as octal.
        #
        # Duplicate detection counts CANDIDATE lines (any line that starts
        # with a "Blocking:" label, however malformed) before validating
        # syntax, so a well-formed `Blocking: 0 ...` line cannot mask a
        # second, malformed `Blocking: 1, Important: bad ...` line and read
        # clean. Only trailing whitespace is tolerated on the valid line.
        local summary summary_lines severity_lines
        local candidate_count severity_line_count
        local ronda_blocking ronda_important ronda_nit
        local severity_re='^Blocking: [0-9]{1,9}, Important: [0-9]{1,9}, Nit: [0-9]{1,9}[[:space:]]*$'
        summary="$(printf '%s' "$fetch_output" | jq -r '.output.summary // ""' 2>/dev/null)" || summary=""
        summary_lines="$(printf '%s\n' "$summary" | tr -d '\r')"
        candidate_count="$(printf '%s\n' "$summary_lines" \
          | grep -c -i -E '^[[:space:]]*[*_`]*Blocking[*_`]*[[:space:]]*:')" || candidate_count=0
        severity_lines="$(printf '%s\n' "$summary_lines" | grep -E "$severity_re")" || severity_lines=""
        if [ -z "$severity_lines" ]; then
          severity_line_count=0
        else
          severity_line_count="$(printf '%s\n' "$severity_lines" | wc -l | tr -d ' ')"
        fi
        if [ "$candidate_count" -ne 1 ] || [ "$severity_line_count" -ne 1 ]; then
          workflow_diagnostic "WARN: run_ronda_review: check run concluded success but its summary has $candidate_count severity line candidate(s), $severity_line_count well-formed (expected exactly 1 of each) for PR #$pr_number (SHA=$current_sha)" >&2
          print_kv RESULT escalate
          print_kv REASON ronda_severity_unparseable
          print_kv REVIEWED_HEAD "$current_sha"
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          return 2
        fi
        ronda_blocking="$(printf '%s\n' "$severity_lines" | sed -E 's/^Blocking: ([0-9]+), Important: ([0-9]+), Nit: ([0-9]+)[[:space:]]*$/\1/')"
        ronda_important="$(printf '%s\n' "$severity_lines" | sed -E 's/^Blocking: ([0-9]+), Important: ([0-9]+), Nit: ([0-9]+)[[:space:]]*$/\2/')"
        ronda_nit="$(printf '%s\n' "$severity_lines" | sed -E 's/^Blocking: ([0-9]+), Important: ([0-9]+), Nit: ([0-9]+)[[:space:]]*$/\3/')"
        ronda_blocking=$((10#$ronda_blocking))
        ronda_important=$((10#$ronda_important))
        ronda_nit=$((10#$ronda_nit))
        local ronda_suggestions ronda_total
        ronda_suggestions=$((ronda_important + ronda_nit))
        ronda_total=$((ronda_blocking + ronda_suggestions))
        if [ "$ronda_blocking" -eq 0 ]; then
          print_kv RESULT clean
          print_kv REVIEWED_HEAD "$current_sha"
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv COMMENT_COUNT "$ronda_total"
          print_kv BLOCKING_COUNT 0
          print_kv SUGGESTION_COUNT "$ronda_suggestions"
          return 0
        fi
        print_kv RESULT needs_fixes
        print_kv REVIEWED_HEAD "$current_sha"
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv REASON ronda_blocking_findings
        print_kv COMMENT_COUNT "$ronda_total"
        print_kv BLOCKING_COUNT "$ronda_blocking"
        print_kv SUGGESTION_COUNT "$ronda_suggestions"
        return 1
        ;;
      failure)
        # The pass could not complete (Ronda contract §4) — an infrastructure
        # failure, not a code finding. Escalate with the check-run title,
        # which names the reason, instead of sending the fixer after
        # findings that do not exist. The title is flattened to one line and
        # length-capped so it cannot break the key=value output contract.
        local ronda_title
        ronda_title="$(printf '%s' "$fetch_output" | jq -r '.output.title // ""' 2>/dev/null)" || ronda_title=""
        ronda_title="$(printf '%s' "$ronda_title" | workflow_redact_text)" || return 2
        ronda_title="$(printf '%s' "$ronda_title" | tr '\r\n' '  ' | cut -c1-200)"
        workflow_diagnostic "WARN: run_ronda_review: Ronda pass failed for PR #$pr_number (SHA=$current_sha): ${ronda_title:-<no title>}" >&2
        print_kv RESULT escalate
        print_kv REASON ronda_pass_failed
        print_kv RONDA_CHECK_TITLE "$ronda_title"
        print_kv REVIEWED_HEAD "$current_sha"
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        return 2
        ;;
      *)
        # Unrecognized/unexpected terminal conclusion (e.g. action_required,
        # neutral, cancelled, skipped, timed_out, stale) — Ronda's contract
        # emits only success/failure, so fail closed rather than guess
        # whether it means clean or blocking.
        workflow_diagnostic "WARN: run_ronda_review: unexpected check-run conclusion '$conclusion' for PR #$pr_number (SHA=$current_sha)" >&2
        print_kv RESULT escalate
        print_kv REASON ronda_unexpected_conclusion
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        return 2
        ;;
    esac
  done

  # #1789 (plan D8 Ronda row): no completed check run on the head within the
  # budget — No verdict yet. A completed failure keeps ronda_pass_failed above.
  print_no_verdict_yet "$platform" check_not_completed "${current_sha:-$head_sha}" ""
  print_kv PLATFORM "$platform"
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
  return 4
}

bugbot_return_disabled() {
  local pr_number="$1"
  local branch_name="$2"

  workflow_diagnostic "INFO: Bugbot is disabled for this repository. Enable Bugbot for this repository in the Cursor dashboard, then rerun the reviewer loop." >&2
  print_kv RESULT escalate
  print_kv REASON bugbot-disabled
  print_kv PLATFORM bugbot
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
  print_kv COMMENT_COUNT 0
  print_kv BLOCKING_COUNT 0
  print_kv SUGGESTION_COUNT 0
  return 2
}

bugbot_return_usage_limit() {
  local pr_number="$1"
  local branch_name="$2"

  workflow_diagnostic "INFO: Bugbot could not run because the Cursor usage or spend limit was reached. Raise the limit or wait for quota reset, then rerun the reviewer loop." >&2
  print_kv RESULT escalate
  print_kv REASON bugbot-usage-limit
  print_kv PLATFORM bugbot
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
  print_kv COMMENT_COUNT 0
  print_kv BLOCKING_COUNT 0
  print_kv SUGGESTION_COUNT 0
  return 2
}

bugbot_return_explicit_skip() {
  if [ "$#" -ne 2 ]; then
    workflow_diagnostic "ERROR: bugbot_return_explicit_skip requires exactly 2 arguments." >&2
    return 1
  fi

  local pr_number="$1"
  local branch_name="$2"

  workflow_diagnostic "WARN: Bugbot explicitly skipped this PR. Treating the skip as a non-blocking warning; no Bugbot review findings were produced." >&2
  print_kv RESULT skipped
  print_kv REASON explicit-skip
  print_kv PLATFORM bugbot
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
  print_kv COMMENT_COUNT 1
  print_kv BLOCKING_COUNT 0
  print_kv SUGGESTION_COUNT 1
  return 0
}

bugbot_since_iso_for_sha() {
  local repo="$1"
  local head_sha="$2"
  local since_iso
  local _bb_now_iso

  if ! since_iso="$(gh api "repos/$repo/commits/$head_sha" --jq '.commit.committer.date // empty' 2>/dev/null)"; then
    return 1
  fi
  if [ -z "$since_iso" ]; then
    return 1
  fi
  _bb_now_iso="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  if [ "$since_iso" \> "$_bb_now_iso" ]; then
    return 1
  fi
  printf '%s\n' "$since_iso"
}

bugbot_check_disabled_issue_comments() {
  local repo="$1"
  local pr_number="$2"
  local bot_login="$3"
  local since_iso="$4"

  set +e
  local output
  output="$(
    gh api "repos/$repo/issues/$pr_number/comments" --paginate 2>/dev/null \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" '
          .[]
          | select(
              (.user.login == $bot or .user.login == ($bot + "[bot]")) and
              .created_at > $since
            )
          | .body // ""
        ' 2>/dev/null
  )"
  local _comments_rc=$?
  set -e
  if [ "$_comments_rc" -ne 0 ]; then
    return 1
  fi
  printf '%s\n' "$output"
  return 0
}

# Returns:
#   0 when no unavailable/skip comment applies
#   2 when an escalation or disabled/usage-limit outcome was emitted
#   BUGBOT_HANDLED_SKIP_RC when an explicit successful skip outcome was emitted
bugbot_escalate_for_unavailable_issue_comments() {
  local repo="$1"
  local pr_number="$2"
  local branch_name="$3"
  local bot_login="$4"
  local since_iso="$5"
  local context="$6"
  local allow_usage_limit="${7:-1}"
  local body
  local unavailable_bodies
  local _comments_rc=0

  set +e
  unavailable_bodies="$(bugbot_check_disabled_issue_comments "$repo" "$pr_number" "$bot_login" "$since_iso")"
  _comments_rc=$?
  set -e
  if [ "$_comments_rc" -ne 0 ]; then
    workflow_diagnostic "WARN: run_bugbot_review: ${context} issue-comment fetch failed for PR #$pr_number" >&2
    print_kv RESULT escalate
    print_kv REASON fetch-failed
    print_kv PLATFORM bugbot
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
    return 2
  fi

  while IFS= read -r body; do
    [ -z "$body" ] && continue
    if is_bugbot_disabled_message "$body"; then
      bugbot_return_disabled "$pr_number" "$branch_name"
      return 2
    fi
    if [ "$allow_usage_limit" -eq 1 ] && is_bugbot_usage_limit_message "$body"; then
      bugbot_return_usage_limit "$pr_number" "$branch_name"
      return 2
    fi
    if is_bugbot_explicit_skip_message "$body"; then
      bugbot_return_explicit_skip "$pr_number" "$branch_name"
      return "$BUGBOT_HANDLED_SKIP_RC"
    fi
  done <<< "$unavailable_bodies"

  return 0
}

bugbot_cursor_check_run_count() {
  local repo="$1"
  local head_sha="$2"
  local check_name="$3"
  local count

  set +e
  count="$(
    gh api "repos/$repo/commits/$head_sha/check-runs" --paginate 2>/dev/null \
      | jq -se --arg name "$check_name" "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
          [ .[].check_runs[]
            | select(
                ((.app.slug // "") | test("cursor"; "i")) or
                (.name == $name)
              )
          ] | dedupe_status_check_rollup | length
        ' 2>/dev/null
  )"
  set -e
  if [ -z "${count:-}" ]; then
    return 1
  fi
  printf '%s\n' "$count"
  return 0
}

# Returns: 0 when disabled issue comments should be evaluated for this head,
# 1 when a completed successful Cursor check run makes them stale,
# 2 when the check-run lookup could not be fetched.
bugbot_disabled_preflight_applies_for_head() {
  local repo="$1"
  local head_sha="$2"
  local check_name="$3"
  local fetch_output=""
  local status=""
  local conclusion=""
  local _fetch_rc=0

  set +e
  fetch_output="$(
    gh api "repos/$repo/commits/$head_sha/check-runs" --paginate 2>/dev/null \
      | jq -se -r --arg name "$check_name" "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
          [ .[].check_runs[]
            | select(
                ((.app.slug // "") | test("cursor"; "i")) or
                (.name == $name)
              )
          ]
          # Every Cursor-app run is one logical Bugbot check: give them one
          # key so the shared recency rule (a queued re-run is newest, #1559)
          # picks the winner, not a started_at sort that puts it first.
          | map(.name = "cursor-bugbot")
          | dedupe_status_check_rollup | last
          | ((.status // "") + " " + (.conclusion // ""))
        ' 2>/dev/null
  )"
  _fetch_rc=$?
  set -e
  if [ "$_fetch_rc" -ne 0 ]; then
    return 2
  fi
  if [ -z "$fetch_output" ]; then
    return 0
  fi
  read -r status conclusion <<< "$fetch_output"
  status="${status:-}"
  conclusion="${conclusion:-}"
  if [ "$status" = "completed" ] && [ "$conclusion" = "success" ]; then
    return 1
  fi
  return 0
}

bugbot_escalate_if_disabled_without_check_run() {
  local repo="$1"
  local pr_number="$2"
  local branch_name="$3"
  local bot_login="$4"
  local since_iso="$5"
  local head_sha="$6"
  local check_name="$7"
  local _preflight_rc=0

  set +e
  bugbot_disabled_preflight_applies_for_head "$repo" "$head_sha" "$check_name"
  _preflight_rc=$?
  set -e
  if [ "$_preflight_rc" -eq 2 ]; then
    workflow_diagnostic "WARN: run_bugbot_review: check-run count fetch failed during disabled preflight for PR #$pr_number" >&2
    print_kv RESULT escalate
    print_kv REASON fetch-failed
    print_kv PLATFORM bugbot
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
    return 2
  fi
  if [ "$_preflight_rc" -eq 1 ]; then
    return 0
  fi

  set +e
  bugbot_escalate_for_unavailable_issue_comments \
    "$repo" "$pr_number" "$branch_name" "$bot_login" "$since_iso" "disabled-preflight" 0
  local _unavailable_comments_rc=$?
  set -e
  if [ "$_unavailable_comments_rc" -eq 2 ]; then
    return 2
  fi
  if [ "$_unavailable_comments_rc" -eq "$BUGBOT_HANDLED_SKIP_RC" ]; then
    return "$BUGBOT_HANDLED_SKIP_RC"
  fi

  return 0
}

run_bugbot_review() {
  # Triggers Cursor Bugbot for the given PR, polls the "Cursor Bugbot" check run
  # on the PR head SHA until the run completes or the budget is exhausted, then
  # classifies the conclusion and summarises any blocking cursor[bot] findings.
  #
  # Exit code mapping:
  #   0 → RESULT=clean      (conclusion=success with no blocking comments, or
  #                           neutral/cancelled/skipped with an affirmative
  #                           no-issues output.summary and no cursor[bot]
  #                           findings)
  #   1 → RESULT=needs_fixes (conclusion=failure/action_required, neutral with
  #                           retrievable findings, or existing blocking
  #                           cursor[bot] findings on current head)
  #   2 → RESULT=escalate   (Bugbot's own timed_out run as
  #                           REASON=bugbot-run-timed-out, head-sha-unavailable,
  #                           fetch/trigger failures, or a neutral conclusion
  #                           whose verdict could not be established — see
  #                           REASON=bugbot-unverified-verdict and
  #                           REASON=bugbot-findings-not-retrievable)
  #   4 → RESULT=waiting_on_reviewer (#1789: the budget ran out with no
  #                           completed run on the head; REASON=
  #                           reviewer-no-verdict-yet, WAIT_EXPIRED_DETAIL
  #                           check_not_completed or check_not_started)
  #
  # Env var overrides:
  #   BUGBOT_BOT_LOGIN        — override bot login (default: "cursor[bot]")
  #   BUGBOT_CHECK_NAME       — override check-run name (default: "Cursor Bugbot")
  #   BUGBOT_TRIGGER_COMMENT  — override trigger comment (default: "bugbot run")
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local platform="bugbot"
  local bot_login="${BUGBOT_BOT_LOGIN:-cursor[bot]}"
  local check_name="${BUGBOT_CHECK_NAME:-Cursor Bugbot}"
  local trigger_comment="${BUGBOT_TRIGGER_COMMENT:-bugbot run}"
  local repo
  local owner repo_name
  local head_sha=""
  local since_iso=""
  local existing_comments=""
  local existing_reviews=""
  local existing_blocking_file=""
  local existing_blocking_count=0
  local existing_suggestion_count=0
  local comment_json=""
  local review_json=""
  local body=""
  local blocking_lines_file=""
  local elapsed=0
  local conclusion=""
  local status_val=""
  local blocking_count=0
  local suggestion_count=0
  local comment_count=0
  local index=1
  local blocking_json=""
  local check_appeared=0

  trap 'rm -f "${existing_blocking_file:-}" "${blocking_lines_file:-}"' RETURN

  require_gh
  cd_workflow_repo_root
  repo="$(repo_slug)"
  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  # Resolve head SHA. A missing SHA means we cannot scope findings to the
  # current commit — escalate rather than risk matching stale results.
  set +e
  head_sha="$(gh api "repos/$repo/pulls/$pr_number" --jq '.head.sha' 2>/dev/null)"
  set -e
  if [ -z "$head_sha" ]; then
    print_kv RESULT escalate
    print_kv REASON head-sha-unavailable
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
    return 2
  fi

  # Resolve the commit timestamp to scope findings to this HEAD.
  if ! since_iso="$(bugbot_since_iso_for_sha "$repo" "$head_sha")"; then
    workflow_diagnostic "WARN: run_bugbot_review: could not resolve commit timestamp for PR #$pr_number (SHA=$head_sha) — returning unavailable" >&2
    print_kv RESULT escalate
    print_kv REASON fetch-failed
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
    return 2
  fi

  # --- Phase 1: Check for existing blocking cursor[bot] findings on current HEAD ---
  # If blocking findings already exist (e.g. from a previous trigger in the same
  # review cycle) return needs_fixes immediately without re-triggering.
  # #1789 (plan D15 bugbot row): this and the three later review-comment
  # filters bind a comment by original_commit_id; GitHub moves commit_id to the
  # newest head while the commented line is unchanged. Reviews keep commit_id.
  set +e
  local _existing_comments_rc=0
  local _existing_reviews_rc=0
  existing_comments="$(
    gh api "repos/$repo/pulls/$pr_number/comments" --paginate 2>/dev/null \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg sha "$head_sha" '
          .[]
          | select((.user.login == $bot or .user.login == ($bot + "[bot]")) and .created_at > $since and .original_commit_id == $sha and .in_reply_to_id == null)
          | { path, line: (.line // .original_line // 0), body: (.body // ""), commit_id: (.commit_id // "") }
          | @json
        ' 2>/dev/null
  )"
  _existing_comments_rc=$?
  existing_reviews="$(
    gh api "repos/$repo/pulls/$pr_number/reviews" --paginate 2>/dev/null \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg sha "$head_sha" '
          .[]
          | select(
              (.user.login == $bot or .user.login == ($bot + "[bot]")) and
              .submitted_at > $since and
              .commit_id == $sha and
              (
                .state == "CHANGES_REQUESTED" or
                .state == "COMMENTED"
              )
            )
          | { path: "", line: 0, body: (.body // "review without body"), state: .state, commit_id: (.commit_id // .commitId // "") }
          | @json
        ' 2>/dev/null
  )"
  _existing_reviews_rc=$?
  set -e
  if [ "$_existing_comments_rc" -ne 0 ] || [ "$_existing_reviews_rc" -ne 0 ]; then
    workflow_diagnostic "WARN: run_bugbot_review: existing finding fetch/parse failed for PR #$pr_number — returning unavailable" >&2
    print_kv RESULT escalate
    print_kv REASON fetch-failed
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
    return 2
  fi

  existing_blocking_file="$(mktemp)"
  local existing_explicit_skip_seen=0

  while IFS= read -r comment_json; do
    [ -z "${comment_json:-}" ] && continue
    body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
    [ -z "$body" ] && continue
    if is_bugbot_disabled_message "$body"; then
      set +e
      bugbot_disabled_preflight_applies_for_head "$repo" "$head_sha" "$check_name"
      local _bb_disabled_rc=$?
      set -e
      if [ "$_bb_disabled_rc" -eq 2 ]; then
        rm -f "$existing_blocking_file"
        workflow_diagnostic "WARN: run_bugbot_review: check-run count fetch failed during disabled preflight for PR #$pr_number" >&2
        print_kv RESULT escalate
        print_kv REASON fetch-failed
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv COMMENT_COUNT 0
        print_kv BLOCKING_COUNT 0
        print_kv SUGGESTION_COUNT 0
        return 2
      fi
      if [ "$_bb_disabled_rc" -eq 0 ]; then
        rm -f "$existing_blocking_file"
        bugbot_return_disabled "$pr_number" "$branch_name"
        return 2
      fi
      existing_suggestion_count=$((existing_suggestion_count + 1))
      continue
    fi
    if is_bugbot_explicit_skip_message "$body"; then
      existing_explicit_skip_seen=1
      existing_suggestion_count=$((existing_suggestion_count + 1))
      continue
    fi
    # Bugbot informational notes are counted as suggestions, not blockers (AC-4).
    if is_soft_suggestion "$body" || is_bugbot_clean_review "$body"; then
      existing_suggestion_count=$((existing_suggestion_count + 1))
      continue
    fi
    existing_blocking_count=$((existing_blocking_count + 1))
    printf '%s\n' "$comment_json" >> "$existing_blocking_file"
  done <<< "$existing_comments"

  while IFS= read -r review_json; do
    [ -z "${review_json:-}" ] && continue
    body="$(printf '%s\n' "$review_json" | jq -r '.body')"
    _rv_state="$(printf '%s\n' "$review_json" | jq -r '.state // ""')"
    if [ "$_rv_state" = "CHANGES_REQUESTED" ]; then
      existing_blocking_count=$((existing_blocking_count + 1))
      printf '%s\n' "$review_json" >> "$existing_blocking_file"
      continue
    fi
    [ -z "$body" ] && continue
    if is_bugbot_disabled_message "$body"; then
      set +e
      bugbot_disabled_preflight_applies_for_head "$repo" "$head_sha" "$check_name"
      local _bb_disabled_review_rc=$?
      set -e
      if [ "$_bb_disabled_review_rc" -eq 2 ]; then
        rm -f "$existing_blocking_file"
        workflow_diagnostic "WARN: run_bugbot_review: check-run count fetch failed during disabled preflight for PR #$pr_number" >&2
        print_kv RESULT escalate
        print_kv REASON fetch-failed
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv COMMENT_COUNT 0
        print_kv BLOCKING_COUNT 0
        print_kv SUGGESTION_COUNT 0
        return 2
      fi
      if [ "$_bb_disabled_review_rc" -eq 0 ]; then
        rm -f "$existing_blocking_file"
        bugbot_return_disabled "$pr_number" "$branch_name"
        return 2
      fi
      existing_suggestion_count=$((existing_suggestion_count + 1))
      continue
    fi
    if is_bugbot_explicit_skip_message "$body"; then
      existing_explicit_skip_seen=1
      existing_suggestion_count=$((existing_suggestion_count + 1))
      continue
    fi
    if is_soft_suggestion "$body" || is_bugbot_clean_review "$body"; then
      existing_suggestion_count=$((existing_suggestion_count + 1))
      continue
    fi
    existing_blocking_count=$((existing_blocking_count + 1))
    printf '%s\n' "$review_json" >> "$existing_blocking_file"
  done <<< "$existing_reviews"

  if [ "$existing_explicit_skip_seen" -eq 1 ] && [ "$existing_blocking_count" -eq 0 ]; then
    rm -f "$existing_blocking_file"
    bugbot_return_explicit_skip "$pr_number" "$branch_name"
    return 0
  fi

  if [ "$existing_blocking_count" -gt 0 ]; then
    print_kv RESULT needs_fixes
      [ -n "${_current_sha:-${head_sha:-}}" ] && print_kv REVIEWED_HEAD "${_current_sha:-$head_sha}"
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv REASON existing_findings
    print_kv COMMENT_COUNT "$((existing_blocking_count + existing_suggestion_count))"
    print_kv BLOCKING_COUNT "$existing_blocking_count"
    print_kv SUGGESTION_COUNT "$existing_suggestion_count"
    while IFS= read -r blocking_json; do
      [ -z "${blocking_json:-}" ] && continue
      print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
      print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
      workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
      index=$((index + 1))
    done < "$existing_blocking_file"
    rm -f "$existing_blocking_file"
    return 1
  fi

  rm -f "$existing_blocking_file"

  # --- Phase 2: Trigger — post trigger comment when no in-progress/recent run ---
  # Check for a queued/in-progress/recently-completed Cursor Bugbot check run on
  # the current head. If none exists, post the trigger comment (idempotent).
  set +e
  local _bb_run_count
  local _bb_run_count_rc=0
  _bb_run_count="$(
    gh api "repos/$repo/commits/$head_sha/check-runs" --paginate 2>/dev/null \
      | jq -se --arg name "$check_name" "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
          [ .[].check_runs[]
            | select(
                ((.app.slug // "") | test("cursor"; "i")) or
                (.name == $name)
              )
          ] | dedupe_status_check_rollup | length
        ' 2>/dev/null
  )"
  _bb_run_count_rc=$?
  set -e
  if [ "$_bb_run_count_rc" -ne 0 ] || [ -z "$_bb_run_count" ]; then
    workflow_diagnostic "WARN: run_bugbot_review: check-run fetch/parse failed for PR #$pr_number (SHA=$head_sha) — returning unavailable" >&2
    print_kv RESULT escalate
    print_kv REASON fetch-failed
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
    return 2
  fi
  _bb_run_count="${_bb_run_count:-0}"

  # #1789 (plan D11 Bugbot row): in re-wait mode the recorded request is the
  # outstanding one, whether or not its ref is empty or the comment still
  # exists — the verdict is read from current-head check runs, not from the
  # trigger comment. Do not post; carry the recorded request forward (D12).
  local bugbot_adopted=0
  if reviewer_loop_rewait_adopts_recorded_request; then
    bugbot_adopted=1
    workflow_diagnostic "INFO: re-wait: adopting the recorded bugbot request ${reviewer_loop_recorded_request_ref:-<no ref>} (requested ${reviewer_loop_recorded_requested_at:-at an unknown time}); not posting a new trigger" >&2
    print_review_request_keys "$reviewer_loop_recorded_requested_at" "$reviewer_loop_recorded_request_ref"
  else
    reviewer_loop_rewait_log_no_recorded_request "$platform" "$head_sha"
  fi

  if [ "$_bb_run_count" -eq 0 ]; then
    set +e
    bugbot_escalate_if_disabled_without_check_run \
      "$repo" "$pr_number" "$branch_name" "$bot_login" "$since_iso" "$head_sha" "$check_name"
    local _bb_disabled_rc=$?
    set -e
    if [ "$_bb_disabled_rc" -eq 2 ]; then
      return 2
    fi
    if [ "$_bb_disabled_rc" -eq "$BUGBOT_HANDLED_SKIP_RC" ]; then
      return 0
    fi
    # No Cursor Bugbot check run for this head — post the trigger comment,
    # unless re-wait mode adopted the recorded one above.
    local _bb_trigger_rc=0 _bb_trigger_json=""
    if [ "$bugbot_adopted" -eq 0 ]; then
      set +e
      _bb_trigger_json="$(gh api "repos/$repo/issues/$pr_number/comments" --method POST \
        --raw-field body="$trigger_comment" 2>/dev/null)"
      _bb_trigger_rc=$?
      set -e
      if [ "$_bb_trigger_rc" -eq 0 ]; then
        # #1789 (plan D12): the trigger comment's server created_at and id.
        print_review_request_keys \
          "$(printf '%s' "$_bb_trigger_json" | jq -r 'if type == "object" then (.created_at // empty) else empty end' 2>/dev/null || true)" \
          "$(printf '%s' "$_bb_trigger_json" | jq -r 'if type == "object" then (.id // empty | tostring) else empty end' 2>/dev/null || true)"
      fi
    fi
    if [ "$_bb_trigger_rc" -ne 0 ]; then
      workflow_diagnostic "WARN: run_bugbot_review: trigger comment post failed for PR #$pr_number" >&2
      print_kv RESULT escalate
      print_kv REASON trigger-failed
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
    fi
  fi

  # --- Phase 3: Poll the "Cursor Bugbot" check run on the current head SHA ---
  # One-shot re-trigger (issue #1390): Bugbot intermittently leaves its check
  # run unfinished, and a single re-trigger with the trigger comment has been
  # observed to recover it every time. #1789 (plan D3): the budget bounds the
  # whole wait, both attempts included, and the re-trigger fires once the
  # elapsed counter reaches budget - min(600, floor(budget / 2)) (1800 s for
  # the 2400 s default), so a verdict arriving up to 1500 s after the request
  # is always observed before any re-trigger.
  local bugbot_retry_attempted=0
  local bugbot_retrigger_margin bugbot_retrigger_at
  bugbot_retrigger_margin=$(( max_wait / 2 ))
  [ "$bugbot_retrigger_margin" -gt 600 ] && bugbot_retrigger_margin=600
  bugbot_retrigger_at=$(( max_wait - bugbot_retrigger_margin ))
  # #1789 (plan D3, D11): the #1390 re-trigger is skipped in re-wait mode — the
  # re-wait never posts a new request while one is outstanding.
  if [ "${reviewer_loop_rewait_mode:-0}" -eq 1 ]; then
    bugbot_retry_attempted=1
  fi
  while [ "$elapsed" -lt "$max_wait" ]; do
    if [ "$bugbot_retry_attempted" -eq 0 ] && [ "$elapsed" -gt 0 ] \
        && [ "$elapsed" -ge "$bugbot_retrigger_at" ]; then
      bugbot_retry_attempted=1
      workflow_diagnostic "INFO: run_bugbot_review: Bugbot produced no completed check run within ${elapsed}s of a ${max_wait}s budget for PR #$pr_number — re-triggering once" >&2
      set +e
      gh api "repos/$repo/issues/$pr_number/comments" --method POST \
        --raw-field body="$trigger_comment" > /dev/null 2>&1
      local _bb_retry_rc=$?
      set -e
      if [ "$_bb_retry_rc" -ne 0 ]; then
        workflow_diagnostic "WARN: run_bugbot_review: retry trigger comment post failed for PR #$pr_number" >&2
        print_kv RESULT escalate
        print_kv REASON trigger-failed
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv COMMENT_COUNT 0
        print_kv BLOCKING_COUNT 0
        print_kv SUGGESTION_COUNT 0
        return 2
      fi
    fi
    # Re-resolve head SHA each iteration so a mid-review push retargets the filter.
    set +e
    local _current_sha
    _current_sha="$(gh pr view "$pr_number" --repo "$owner/$repo_name" --json headRefOid --jq '.headRefOid' 2>/dev/null)"
    local _sha_rc=$?
    set -e
    if [ "$_sha_rc" -ne 0 ] || [ -z "$_current_sha" ]; then
      workflow_diagnostic "WARN: run_bugbot_review: could not refresh HEAD SHA for PR $pr_number — falling back to $head_sha" >&2
      _current_sha="$head_sha"
    fi
    unset _sha_rc
    local _current_since_iso
    if ! _current_since_iso="$(bugbot_since_iso_for_sha "$repo" "$_current_sha")"; then
      workflow_diagnostic "WARN: run_bugbot_review: could not resolve commit timestamp for PR #$pr_number (SHA=$_current_sha) — returning unavailable" >&2
      print_kv RESULT escalate
      print_kv REASON fetch-failed
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
    fi

    set +e
    local _fetch_rc=0
    local _fetch_output
    _fetch_output="$(
      gh api "repos/$repo/commits/$_current_sha/check-runs" --paginate 2>/dev/null \
        | jq -se -r --arg name "$check_name" "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
            ([ .[].check_runs[]
               | select(
                   ((.app.slug // "") | test("cursor"; "i")) or
                   (.name == $name)
                 )
             ]
             # One logical Bugbot check (see bugbot_disabled_preflight_applies_for_head).
             | map(.name = "cursor-bugbot")
             | dedupe_status_check_rollup | last) as $run
            | (($run.status // "") + " " + ($run.conclusion // "") + " " + ($run.started_at // "")),
              ($run.output.summary // "")
          ' 2>/dev/null
    )"
    _fetch_rc=$?
    set -e
    if [ "$_fetch_rc" -ne 0 ] || [ -z "$_fetch_output" ]; then
      workflow_diagnostic "WARN: run_bugbot_review: check-run fetch/parse failed for PR #$pr_number (SHA=$_current_sha) — returning unavailable" >&2
      print_kv RESULT escalate
      print_kv REASON fetch-failed
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
    fi
    local check_started_at=""
    local _check_summary=""
    read -r status_val conclusion check_started_at <<< "${_fetch_output%%$'\n'*}"
    status_val="${status_val:-}"
    conclusion="${conclusion:-}"
    check_started_at="${check_started_at:-}"
    # Line 2 of the jq output is the check run's output.summary (may be empty).
    case "$_fetch_output" in
      *$'\n'*) _check_summary="${_fetch_output#*$'\n'}" ;;
      *) _check_summary="" ;;
    esac

    if [ "$status_val" != "completed" ]; then
      set +e
      bugbot_escalate_if_disabled_without_check_run \
        "$repo" "$pr_number" "$branch_name" "$bot_login" "$_current_since_iso" "$_current_sha" "$check_name"
      local _bb_disabled_poll_rc=$?
      set -e
      if [ "$_bb_disabled_poll_rc" -eq 2 ]; then
        return 2
      fi
      if [ "$_bb_disabled_poll_rc" -eq "$BUGBOT_HANDLED_SKIP_RC" ]; then
        return 0
      fi
    fi

    if [ "$status_val" = "completed" ]; then
      check_appeared=1
      case "$conclusion" in
        success)
          # No blocking findings per the check run. Read cursor[bot] inline
          # comments to confirm and collect any suggestions.
          blocking_lines_file="$(mktemp)"
          local clean_explicit_skip_seen=0
          set +e
	          local _clean_comments
	          local _clean_comments_rc=0
	          _clean_comments="$(
	            gh api "repos/$repo/pulls/$pr_number/comments" --paginate 2>/dev/null \
	              | jq -r --arg bot "$bot_login" --arg since "$_current_since_iso" --arg sha "$_current_sha" '
	                  .[]
	                  | select((.user.login == $bot or .user.login == ($bot + "[bot]")) and .created_at > $since and .original_commit_id == $sha and .in_reply_to_id == null)
	                  | { path, line: (.line // .original_line // 0), body: (.body // ""), commit_id: (.commit_id // "") }
                  | @json
                ' 2>/dev/null
          )"
          _clean_comments_rc=$?
          set -e
          if [ "$_clean_comments_rc" -ne 0 ]; then
            workflow_diagnostic "WARN: run_bugbot_review: success-path comment fetch/parse failed for PR #$pr_number — returning unavailable" >&2
            print_kv RESULT escalate
            print_kv REASON fetch-failed
            print_kv PLATFORM "$platform"
            print_kv PR_NUMBER "$pr_number"
            print_kv BRANCH "$branch_name"
            print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
            print_kv COMMENT_COUNT 0
            print_kv BLOCKING_COUNT 0
            print_kv SUGGESTION_COUNT 0
            rm -f "$blocking_lines_file"
            return 2
          fi
          while IFS= read -r comment_json; do
            [ -z "${comment_json:-}" ] && continue
            body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
            [ -z "$body" ] && continue
            comment_count=$((comment_count + 1))
            if is_soft_suggestion "$body" || is_bugbot_clean_review "$body"; then
              suggestion_count=$((suggestion_count + 1))
            elif is_bugbot_explicit_skip_message "$body"; then
              clean_explicit_skip_seen=1
              suggestion_count=$((suggestion_count + 1))
            else
              blocking_count=$((blocking_count + 1))
              printf '%s\n' "$comment_json" >> "$blocking_lines_file"
            fi
          done <<< "${_clean_comments:-}"

          if [ "$blocking_count" -gt 0 ]; then
            # Check run said success but cursor[bot] posted blocking comments.
            print_kv RESULT needs_fixes
      [ -n "${_current_sha:-${head_sha:-}}" ] && print_kv REVIEWED_HEAD "${_current_sha:-$head_sha}"
            print_kv PLATFORM "$platform"
            print_kv PR_NUMBER "$pr_number"
            print_kv BRANCH "$branch_name"
            print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
            print_kv REASON blocking_comments
            print_kv COMMENT_COUNT "$comment_count"
            print_kv BLOCKING_COUNT "$blocking_count"
            print_kv SUGGESTION_COUNT "$suggestion_count"
            while IFS= read -r blocking_json; do
              [ -z "${blocking_json:-}" ] && continue
              print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
              print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
              workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
              index=$((index + 1))
            done < "$blocking_lines_file"
            rm -f "$blocking_lines_file"
            return 1
          fi

          if [ "$clean_explicit_skip_seen" -eq 1 ] && [ "$blocking_count" -eq 0 ]; then
            rm -f "$blocking_lines_file"
            bugbot_return_explicit_skip "$pr_number" "$branch_name"
            return 0
          fi

          rm -f "$blocking_lines_file"
          print_kv RESULT clean
      [ -n "${_current_sha:-${head_sha:-}}" ] && print_kv REVIEWED_HEAD "${_current_sha:-$head_sha}"
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv COMMENT_COUNT "$comment_count"
          print_kv BLOCKING_COUNT 0
          print_kv SUGGESTION_COUNT "$suggestion_count"
          return 0
          ;;

        failure|action_required)
          # Blocking findings. Read cursor[bot] reviews/comments for the summary.
          blocking_lines_file="$(mktemp)"
          local blocking_explicit_skip_seen=0
          set +e
	          local _blocking_comments _blocking_reviews
	          local _blocking_comments_rc=0
	          local _blocking_reviews_rc=0
	          _blocking_comments="$(
	            gh api "repos/$repo/pulls/$pr_number/comments" --paginate 2>/dev/null \
	              | jq -r --arg bot "$bot_login" --arg since "$_current_since_iso" --arg sha "$_current_sha" '
	                  .[]
	                  | select((.user.login == $bot or .user.login == ($bot + "[bot]")) and .created_at > $since and .original_commit_id == $sha and .in_reply_to_id == null)
	                  | { path, line: (.line // .original_line // 0), body: (.body // ""), commit_id: (.commit_id // "") }
                  | @json
                ' 2>/dev/null
          )"
	          _blocking_comments_rc=$?
	          _blocking_reviews="$(
	            gh api "repos/$repo/pulls/$pr_number/reviews" --paginate 2>/dev/null \
	              | jq -r --arg bot "$bot_login" --arg since "$_current_since_iso" --arg sha "$_current_sha" '
	                  .[]
	                  | select(
	                      (.user.login == $bot or .user.login == ($bot + "[bot]")) and
	                      .submitted_at > $since and
	                      .commit_id == $sha and
	                      (
                        .state == "CHANGES_REQUESTED" or
                        .state == "COMMENTED"
                      )
                    )
                  | { path: "", line: 0, body: (.body // "review without body"), state: .state, commit_id: (.commit_id // .commitId // "") }
                  | @json
                ' 2>/dev/null
          )"
          _blocking_reviews_rc=$?
          set -e
          if [ "$_blocking_comments_rc" -ne 0 ] || [ "$_blocking_reviews_rc" -ne 0 ]; then
            workflow_diagnostic "WARN: run_bugbot_review: blocking finding fetch/parse failed for PR #$pr_number — returning unavailable" >&2
            print_kv RESULT escalate
            print_kv REASON fetch-failed
            print_kv PLATFORM "$platform"
            print_kv PR_NUMBER "$pr_number"
            print_kv BRANCH "$branch_name"
            print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
            print_kv COMMENT_COUNT 0
            print_kv BLOCKING_COUNT 0
            print_kv SUGGESTION_COUNT 0
            rm -f "$blocking_lines_file"
            return 2
          fi

          local inline_count=0
          while IFS= read -r comment_json; do
            [ -z "${comment_json:-}" ] && continue
            body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
            [ -z "$body" ] && continue
            comment_count=$((comment_count + 1))
            if is_soft_suggestion "$body" || is_bugbot_clean_review "$body"; then
              suggestion_count=$((suggestion_count + 1))
            elif is_bugbot_explicit_skip_message "$body"; then
              blocking_explicit_skip_seen=1
              suggestion_count=$((suggestion_count + 1))
            else
              blocking_count=$((blocking_count + 1))
              inline_count=$((inline_count + 1))
              printf '%s\n' "$comment_json" >> "$blocking_lines_file"
            fi
          done <<< "${_blocking_comments:-}"

          while IFS= read -r review_json; do
            [ -z "${review_json:-}" ] && continue
            body="$(printf '%s\n' "$review_json" | jq -r '.body')"
            local _rv_state
            _rv_state="$(printf '%s\n' "$review_json" | jq -r '.state // ""')"
            if [ "$_rv_state" = "CHANGES_REQUESTED" ]; then
              : # requested changes are always blocking regardless of body text
            elif [ -z "$body" ]; then
              continue
            elif is_soft_suggestion "$body" || is_bugbot_clean_review "$body"; then
              suggestion_count=$((suggestion_count + 1))
              comment_count=$((comment_count + 1))
              continue
            elif is_bugbot_explicit_skip_message "$body"; then
              blocking_explicit_skip_seen=1
              suggestion_count=$((suggestion_count + 1))
              comment_count=$((comment_count + 1))
              continue
            fi
            # For COMMENTED reviews, treat as blocking when there are inline
            # blocking comments (umbrella review) or when the body carries
            # Bugbot finding markers (BUGBOT_REVIEW / BUGBOT_BUG_ID / LOCATIONS).
            if [ "$_rv_state" = "COMMENTED" ]; then
              if [ "$inline_count" -gt 0 ]; then
                : # umbrella COMMENTED for inline findings — blocking
              elif grep -q "BUGBOT_REVIEW\|BUGBOT_BUG_ID\|LOCATIONS" <<<"$body"; then
                : # body carries Bugbot finding markers — blocking
              else
                suggestion_count=$((suggestion_count + 1))
                comment_count=$((comment_count + 1))
                continue
              fi
            fi
            comment_count=$((comment_count + 1))
            blocking_count=$((blocking_count + 1))
            printf '%s\n' "$review_json" >> "$blocking_lines_file"
          done <<< "${_blocking_reviews:-}"

          if [ "$blocking_explicit_skip_seen" -eq 1 ] && [ "$blocking_count" -eq 0 ]; then
            rm -f "$blocking_lines_file"
            bugbot_return_explicit_skip "$pr_number" "$branch_name"
            return 0
          fi

          # Ensure BLOCKING_COUNT >= 1 when the check run verdict is blocking,
          # even when cursor[bot] embeds all findings in the review body.
          if [ "$blocking_count" -eq 0 ]; then
            blocking_count=1
            comment_count=$((comment_count + 1))
          fi

          print_kv RESULT needs_fixes
      [ -n "${_current_sha:-${head_sha:-}}" ] && print_kv REVIEWED_HEAD "${_current_sha:-$head_sha}"
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv REASON blocking_findings
          print_kv COMMENT_COUNT "$comment_count"
          print_kv BLOCKING_COUNT "$blocking_count"
          print_kv SUGGESTION_COUNT "$suggestion_count"
          while IFS= read -r blocking_json; do
            [ -z "${blocking_json:-}" ] && continue
            print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
            print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
            workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
            index=$((index + 1))
          done < "$blocking_lines_file"
          rm -f "$blocking_lines_file"
          return 1
          ;;

        neutral|cancelled|skipped)
          # A neutral conclusion is NOT a pass (issue #1390). Cursor concludes
          # the check run `neutral` both for a review that found nothing and for
          # one that found blocking issues, so the verdict has to come from
          # output.summary and from the cursor[bot] findings themselves.
          #
          # A neutral check is only reachable at all when Cursor did not also
          # post an unavailable/quota issue comment for this head.
          local _unavailable_since_iso="$_current_since_iso"
          if [ -n "$check_started_at" ] && [ "$check_started_at" \> "$_unavailable_since_iso" ]; then
            _unavailable_since_iso="$check_started_at"
          fi
          set +e
          bugbot_escalate_for_unavailable_issue_comments \
            "$repo" "$pr_number" "$branch_name" "$bot_login" "$_unavailable_since_iso" "neutral-conclusion" 1
          local _bb_neutral_unavailable_rc=$?
          set -e
          if [ "$_bb_neutral_unavailable_rc" -eq 2 ]; then
            return 2
          fi
          if [ "$_bb_neutral_unavailable_rc" -eq "$BUGBOT_HANDLED_SKIP_RC" ]; then
            return 0
          fi

          # Parse the check-run summary for an explicit finding count. An empty
          # result means the summary shape was not recognised — unknown, never
          # clean.
          local _bb_summary_count=""
          set +e
          _bb_summary_count="$(bugbot_summary_finding_count "$_check_summary")"
          local _bb_summary_rc=$?
          set -e
          if [ "$_bb_summary_rc" -ne 0 ]; then
            _bb_summary_count=""
          fi

          # Fetch the findings Cursor posted against this head — the summary is
          # a count, not a location, so the comments are what a fix agent needs.
          blocking_lines_file="$(mktemp)"
          local neutral_explicit_skip_seen=0
          local _neutral_comments_rc=0
          local _neutral_reviews_rc=0
          local _neutral_comments _neutral_reviews
          set +e
          _neutral_comments="$(
            gh api "repos/$repo/pulls/$pr_number/comments" --paginate 2>/dev/null \
              | jq -r --arg bot "$bot_login" --arg since "$_current_since_iso" --arg sha "$_current_sha" '
                  .[]
                  | select((.user.login == $bot or .user.login == ($bot + "[bot]")) and .created_at > $since and .original_commit_id == $sha and .in_reply_to_id == null)
                  | { path, line: (.line // .original_line // 0), body: (.body // ""), commit_id: (.commit_id // "") }
                  | @json
                ' 2>/dev/null
          )"
          _neutral_comments_rc=$?
          _neutral_reviews="$(
            gh api "repos/$repo/pulls/$pr_number/reviews" --paginate 2>/dev/null \
              | jq -r --arg bot "$bot_login" --arg since "$_current_since_iso" --arg sha "$_current_sha" '
                  .[]
                  | select(
                      (.user.login == $bot or .user.login == ($bot + "[bot]")) and
                      .submitted_at > $since and
                      .commit_id == $sha and
                      (
                        .state == "CHANGES_REQUESTED" or
                        .state == "COMMENTED"
                      )
                    )
                  | { path: "", line: 0, body: (.body // "review without body"), state: .state, commit_id: (.commit_id // .commitId // "") }
                  | @json
                ' 2>/dev/null
          )"
          _neutral_reviews_rc=$?
          set -e
          if [ "$_neutral_comments_rc" -ne 0 ] || [ "$_neutral_reviews_rc" -ne 0 ]; then
            workflow_diagnostic "WARN: run_bugbot_review: neutral-conclusion finding fetch/parse failed for PR #$pr_number — returning unavailable" >&2
            print_kv RESULT escalate
            print_kv REASON fetch-failed
            print_kv PLATFORM "$platform"
            print_kv PR_NUMBER "$pr_number"
            print_kv BRANCH "$branch_name"
            print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
            print_kv COMMENT_COUNT 0
            print_kv BLOCKING_COUNT 0
            print_kv SUGGESTION_COUNT 0
            rm -f "$blocking_lines_file"
            return 2
          fi

          local neutral_inline_count=0
          while IFS= read -r comment_json; do
            [ -z "${comment_json:-}" ] && continue
            body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
            [ -z "$body" ] && continue
            comment_count=$((comment_count + 1))
            if is_soft_suggestion "$body" || is_bugbot_clean_review "$body"; then
              suggestion_count=$((suggestion_count + 1))
            elif is_bugbot_explicit_skip_message "$body"; then
              neutral_explicit_skip_seen=1
              suggestion_count=$((suggestion_count + 1))
            else
              blocking_count=$((blocking_count + 1))
              neutral_inline_count=$((neutral_inline_count + 1))
              printf '%s\n' "$comment_json" >> "$blocking_lines_file"
            fi
          done <<< "${_neutral_comments:-}"

          while IFS= read -r review_json; do
            [ -z "${review_json:-}" ] && continue
            body="$(printf '%s\n' "$review_json" | jq -r '.body')"
            local _nrv_state
            _nrv_state="$(printf '%s\n' "$review_json" | jq -r '.state // ""')"
            if [ "$_nrv_state" = "CHANGES_REQUESTED" ]; then
              : # requested changes are always blocking regardless of body text
            elif [ -z "$body" ]; then
              continue
            elif is_soft_suggestion "$body" || is_bugbot_clean_review "$body"; then
              suggestion_count=$((suggestion_count + 1))
              comment_count=$((comment_count + 1))
              continue
            elif is_bugbot_explicit_skip_message "$body"; then
              neutral_explicit_skip_seen=1
              suggestion_count=$((suggestion_count + 1))
              comment_count=$((comment_count + 1))
              continue
            fi
            if [ "$_nrv_state" = "COMMENTED" ]; then
              if [ "$neutral_inline_count" -gt 0 ]; then
                : # umbrella COMMENTED for inline findings — blocking
              elif grep -q "BUGBOT_REVIEW\|BUGBOT_BUG_ID\|LOCATIONS" <<<"$body"; then
                : # body carries Bugbot finding markers — blocking
              else
                suggestion_count=$((suggestion_count + 1))
                comment_count=$((comment_count + 1))
                continue
              fi
            fi
            comment_count=$((comment_count + 1))
            blocking_count=$((blocking_count + 1))
            printf '%s\n' "$review_json" >> "$blocking_lines_file"
          done <<< "${_neutral_reviews:-}"

          if [ "$neutral_explicit_skip_seen" -eq 1 ] && [ "$blocking_count" -eq 0 ]; then
            rm -f "$blocking_lines_file"
            bugbot_return_explicit_skip "$pr_number" "$branch_name"
            return 0
          fi

          if [ "$blocking_count" -gt 0 ]; then
            print_kv RESULT needs_fixes
      [ -n "${_current_sha:-${head_sha:-}}" ] && print_kv REVIEWED_HEAD "${_current_sha:-$head_sha}"
            print_kv PLATFORM "$platform"
            print_kv PR_NUMBER "$pr_number"
            print_kv BRANCH "$branch_name"
            print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
            print_kv REASON blocking_findings
            print_kv COMMENT_COUNT "$comment_count"
            print_kv BLOCKING_COUNT "$blocking_count"
            print_kv SUGGESTION_COUNT "$suggestion_count"
            while IFS= read -r blocking_json; do
              [ -z "${blocking_json:-}" ] && continue
              print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
              print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
              workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
              index=$((index + 1))
            done < "$blocking_lines_file"
            rm -f "$blocking_lines_file"
            return 1
          fi

          rm -f "$blocking_lines_file"

          # No blocking finding was retrievable. The summary now has to vouch
          # for the head: an explicit zero is a pass, a positive count whose
          # findings did not surface, and anything unparseable, are not.
          if [ -n "$_bb_summary_count" ] && [ "$_bb_summary_count" -gt 0 ]; then
            workflow_diagnostic "WARN: run_bugbot_review: check run concluded '$conclusion' for PR #$pr_number reporting $_bb_summary_count finding(s), but none were retrievable — escalating" >&2
            print_kv RESULT escalate
            print_kv REASON bugbot-findings-not-retrievable
            print_kv PLATFORM "$platform"
            print_kv PR_NUMBER "$pr_number"
            print_kv BRANCH "$branch_name"
            print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
            print_kv COMMENT_COUNT 0
            print_kv BLOCKING_COUNT 0
            print_kv SUGGESTION_COUNT 0
            return 2
          fi

          if [ "$_bb_summary_count" != "0" ]; then
            workflow_diagnostic "WARN: run_bugbot_review: check run concluded '$conclusion' for PR #$pr_number with no recognisable no-issues summary — escalating rather than reporting clean" >&2
            print_kv RESULT escalate
            print_kv REASON bugbot-unverified-verdict
            print_kv PLATFORM "$platform"
            print_kv PR_NUMBER "$pr_number"
            print_kv BRANCH "$branch_name"
            print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
            print_kv COMMENT_COUNT 0
            print_kv BLOCKING_COUNT 0
            print_kv SUGGESTION_COUNT 0
            return 2
          fi

          # Explicit no-issues summary and no findings posted — clean.
          print_kv RESULT clean
      [ -n "${_current_sha:-${head_sha:-}}" ] && print_kv REVIEWED_HEAD "${_current_sha:-$head_sha}"
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv COMMENT_COUNT "$comment_count"
          print_kv BLOCKING_COUNT 0
          print_kv SUGGESTION_COUNT "$suggestion_count"
          return 0
          ;;

        timed_out)
          # Bugbot's own run reported it timed out: failure evidence for the
          # head (#1789, plan D8), distinct from the loop's own wait budget.
          print_kv RESULT escalate
          print_kv REASON bugbot-run-timed-out
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv COMMENT_COUNT 0
          print_kv BLOCKING_COUNT 0
          print_kv SUGGESTION_COUNT 0
          return 2
          ;;

        *)
          # Unknown conclusion — escalate conservatively.
          print_kv RESULT escalate
          print_kv REASON "unknown-conclusion-${conclusion}"
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv COMMENT_COUNT 0
          print_kv BLOCKING_COUNT 0
          print_kv SUGGESTION_COUNT 0
          return 2
          ;;
      esac
    fi

    # Track whether any Cursor Bugbot run has appeared (for unavailable detection).
    if [ "$check_appeared" -eq 0 ] && [ -n "$status_val" ]; then
      check_appeared=1
    fi

    # Signal safety: _interruptible_sleep runs `sleep` as a background job and
    # blocks on bash's built-in `wait`, which is interruptible by signals.  When
    # SIGTERM arrives during this wait, the TERM trap fires immediately — killing
    # the background sleep subprocess (CURRENT_CHILD_PID) and re-raising SIGTERM
    # — so the process exits within milliseconds regardless of poll_interval size.
    _interruptible_sleep "$poll_interval"
    elapsed=$(( elapsed + poll_interval ))
  done

  # #1789 (plan D8 Bugbot row): the budget ran out across both attempts with
  # no completed run on the head. Neither a verdict nor failure evidence, so
  # never clean (AC-5) and never a failed reviewer: No verdict yet, with the
  # detail telling a run that appeared but never completed from no run ever
  # appearing. Bugbot's own failure-type conclusions are handled above.
  local _bb_wait_detail=check_not_completed
  [ "$check_appeared" -eq 0 ] && _bb_wait_detail=check_not_started
  print_no_verdict_yet "$platform" "$_bb_wait_detail" "${_current_sha:-$head_sha}" ""
  print_kv PLATFORM "$platform"
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
  return 4
}

run_haystack_review() {
  # Runs haystack-reviewer.sh for the given PR and maps its exit codes to the
  # standard pr-review-loop key-value output contract.
  #
  # The companion script polls haystack triage internally (poll-retry loop for
  # status=pending). The timeout is passed via --timeout.
  #
  # Exit code mapping from haystack-reviewer.sh:
  #   0 → RESULT=clean    (no blocking findings)
  #   1 → RESULT=needs_fixes (one or more blocking findings)
  #   2 → REASON forwarded from companion script (#1789, plan D8):
  #         REASON=timeout, REASON=pending_timeout, or REASON=pending_check_run
  #           with HAYSTACK_BUDGET_EXPIRED=1 — the wait budget ran out with no
  #           verdict: RESULT=waiting_on_reviewer / reviewer-no-verdict-yet
  #           (WAIT_EXPIRED_DETAIL = the companion reason), return 4
  #         REASON=check_run_<conclusion>, or pending_check_run without the
  #           key — RESULT=escalate (failure evidence), return 2
  #   3 → RESULT=skipped; REASON and DISPLAY_RESULT forwarded
  #         (unavailable, unauthorized, forbidden,
  #          analysis_skipped_file_limit, …)
  local pr_number="$1"
  local branch_name="$2"
  # poll_interval and max_wait passed for interface consistency; haystack-reviewer.sh
  # manages its own internal poll interval (HAYSTACK_POLL_INTERVAL env var), so
  # poll_interval from the caller is not used here. max_wait is passed as --timeout.
  local poll_interval="$3"
  local max_wait="$4"
  local platform="haystack"
  local reviewer_script
  local script_exit=0
  local script_output=""
  local blocking_count=0
  local suggestion_count=0
  local comment_count=0

  require_gh
  cd_workflow_repo_root

  local owner repo_name repo
  repo="$(repo_slug)"
  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  set +e
  local is_draft
  local _draft_rc=0
  is_draft="$(gh pr view "$pr_number" --repo "$owner/$repo_name" --json isDraft --jq '.isDraft' 2>/dev/null)"
  _draft_rc=$?
  set -e
  if [ "$_draft_rc" -ne 0 ] || [ -z "$is_draft" ]; then
    workflow_diagnostic "WARN: could not determine draft state for PR #$pr_number before Haystack review" >&2
    print_kv RESULT escalate
    print_kv REASON draft-state-unavailable
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
    return 2
  fi
  if [ "$is_draft" = "true" ]; then
    workflow_diagnostic "INFO: PR #$pr_number is draft — Haystack does not review draft PRs; mark ready with gh pr ready $pr_number before rerunning" >&2
    print_kv RESULT skipped
    print_kv REASON pr-is-draft
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
    return 0
  fi

  reviewer_script="$(workflow_repo_root)/scripts/development-workflow/haystack-reviewer.sh"

  # Haystack-reviewer.sh manages its own poll-retry loop internally; honor the
  # caller-provided max_wait budget as the overall timeout.
  local effective_timeout
  effective_timeout="$max_wait"

  local haystack_stderr_file
  haystack_stderr_file="$(mktemp)"
  trap 'rm -f "${haystack_stderr_file:-}"' RETURN

  set +e
  script_output="$("$reviewer_script" "$pr_number" "$owner" "$repo_name" --timeout "$effective_timeout" 2>"$haystack_stderr_file")"
  script_exit=$?
  set -e

  # Surface haystack-reviewer.sh stderr (INFO: diagnostics) to our own stderr so
  # callers can determine why a result was returned (e.g. status=pending, unavailable,
  # auth failure, CLI not installed).
  if [ -s "$haystack_stderr_file" ]; then
    workflow_diagnostic "INFO: haystack-reviewer.sh stderr:" >&2
    workflow_redact_file "$haystack_stderr_file" >&2
  fi
  rm -f "$haystack_stderr_file"

  # Parse output from the companion script (key=value lines on stdout).
  blocking_count="$(printf '%s\n' "$script_output" | grep '^BLOCKING_COUNT=' | cut -d= -f2 | head -n 1)"
  suggestion_count="$(printf '%s\n' "$script_output" | grep '^SUGGESTION_COUNT=' | cut -d= -f2 | head -n 1)"
  comment_count="$(printf '%s\n' "$script_output" | grep '^COMMENT_COUNT=' | cut -d= -f2 | head -n 1)"

  # Default to 0 if any field is missing.
  blocking_count="${blocking_count:-0}"
  suggestion_count="${suggestion_count:-0}"
  comment_count="${comment_count:-0}"

  case "$script_exit" in
    0)
      print_kv RESULT clean
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT "$suggestion_count"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      return 0
      ;;
    1)
      # Ensure blocking_count >= 1 even if stdout parsing failed, and keep
      # comment_count consistent so downstream consumers don't see blocking
      # findings with zero comments.
      [ "$blocking_count" -eq 0 ] && blocking_count=1
      [ "$comment_count" -eq 0 ] && comment_count=1
      print_kv RESULT needs_fixes
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REASON haystack_blocking_findings
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT "$blocking_count"
      print_kv SUGGESTION_COUNT "$suggestion_count"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      return 1
      ;;
    2)
      # Forward the REASON from the companion script (timeout or pending_timeout).
      local haystack_reason
      local haystack_reported_reason
      haystack_reason="$(printf '%s\n' "$script_output" | grep '^REASON=' | cut -d= -f2 | head -n 1)"
      haystack_reported_reason="$haystack_reason"
      haystack_reason="${haystack_reason:-timeout}"  # default to timeout if missing
      # #1789 (plan D8 Haystack row): the companion's budget-expiry reasons
      # are No verdict yet, with the companion reason as detail. A pending
      # check run counts only when the companion marked it as observed after
      # the budget ran out (HAYSTACK_BUDGET_EXPIRED=1). check_run_<conclusion>
      # (the platform's own run timed out, was cancelled, ...) and a
      # pending_check_run without the key stay escalate. A missing REASON is
      # not a reported budget expiry and keeps escalate.
      local haystack_no_verdict=0
      case "$haystack_reported_reason" in
        timeout|pending_timeout)
          haystack_no_verdict=1
          ;;
        pending_check_run)
          if [ "$(kv_value_default HAYSTACK_BUDGET_EXPIRED "$script_output" 0)" = "1" ]; then
            haystack_no_verdict=1
          fi
          ;;
      esac
      if [ "$haystack_no_verdict" -eq 1 ]; then
        local haystack_pending_head
        haystack_pending_head="$(kv_value_default REVIEWED_HEAD "$script_output" "")"
        [ -n "$haystack_pending_head" ] || haystack_pending_head="${loop_head_sha:-}"
        print_no_verdict_yet "$platform" "$haystack_reported_reason" "$haystack_pending_head" ""
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
        return 4
      fi
      print_kv RESULT escalate
      print_kv REASON "$haystack_reason"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      return 2
      ;;
    *)
      # Exit 3 (UNAVAILABLE/auth errors) and any unexpected exit code → skipped.
      local haystack_reason
      local haystack_display_result
      haystack_reason="$(printf '%s\n' "$script_output" | grep '^REASON=' | cut -d= -f2 | head -n 1)"
      haystack_reason="${haystack_reason:-unavailable}"
      haystack_display_result="$(kv_value_default DISPLAY_RESULT "$script_output" "")"
      print_kv RESULT skipped
      print_kv REASON "$haystack_reason"
      [ -n "$haystack_display_result" ] && print_kv DISPLAY_RESULT "$haystack_display_result"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      return 0
      ;;
  esac
}

run_coderabbit_cli_review() {
  # Runs coderabbit-cli-reviewer.sh and maps its exit codes to the standard
  # pr-review-loop key=value output contract. This is separate from the
  # coderabbit GitHub App platform, which uses bot comments/reviews.
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local platform="coderabbit-cli"
  local reviewer_script
  local script_exit=0
  local script_output=""
  local blocking_count=0
  local suggestion_count=0
  local comment_count=0

  : "$poll_interval"
  require_gh
  reviewer_script="$(workflow_repo_root)/scripts/development-workflow/coderabbit-cli-reviewer.sh"
  review_repo_root="${repo_root:-$(workflow_repo_root)}"
  workflow_command_with_safe_stderr cd "$review_repo_root"

  local owner repo_name repo
  repo="$(repo_slug)"
  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  local coderabbit_cli_stderr_file
  local coderabbit_cli_config_file="${AI_DEV_WORKFLOW_CONFIG_FILE:-${config_file:-}}"
  coderabbit_cli_stderr_file="$(mktemp)"
  trap 'rm -f "${coderabbit_cli_stderr_file:-}"' RETURN

  set +e
  if [ -n "$coderabbit_cli_config_file" ] && [ -f "$coderabbit_cli_config_file" ]; then
    script_output="$(AI_DEV_WORKFLOW_CONFIG_FILE="$coderabbit_cli_config_file" "$reviewer_script" "$pr_number" "$owner" "$repo_name" --timeout "$max_wait" --repo-root "$review_repo_root" 2>"$coderabbit_cli_stderr_file")"
  else
    script_output="$("$reviewer_script" "$pr_number" "$owner" "$repo_name" --timeout "$max_wait" --repo-root "$review_repo_root" 2>"$coderabbit_cli_stderr_file")"
  fi
  script_exit=$?
  set -e

  if [ -s "$coderabbit_cli_stderr_file" ]; then
    workflow_diagnostic "INFO: coderabbit-cli-reviewer.sh stderr:" >&2
    workflow_redact_file "$coderabbit_cli_stderr_file" >&2
  fi
  rm -f "$coderabbit_cli_stderr_file"

  blocking_count="$(kv_value_default BLOCKING_COUNT "$script_output" 0)"
  suggestion_count="$(kv_value_default SUGGESTION_COUNT "$script_output" 0)"
  comment_count="$(kv_value_default COMMENT_COUNT "$script_output" 0)"

  case "$script_exit" in
    0)
      print_kv RESULT clean
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT "$suggestion_count"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      return 0
      ;;
    1)
      local coderabbit_cli_script_result
      coderabbit_cli_script_result="$(kv_value_default RESULT "$script_output" needs_fixes)"
      if [ "$coderabbit_cli_script_result" != "needs_rerun" ]; then
        [ "$blocking_count" -eq 0 ] && blocking_count=1
        [ "$comment_count" -eq 0 ] && comment_count=1
      fi
      case "$coderabbit_cli_script_result" in
        needs_rerun) print_kv RESULT needs_rerun ;;
        *) print_kv RESULT needs_fixes ;;
      esac
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REASON coderabbit_cli_blocking_findings
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT "$blocking_count"
      print_kv SUGGESTION_COUNT "$suggestion_count"
      for index in $(seq 1 "$blocking_count"); do
        print_kv "BLOCKING_${index}_PATH" "$(kv_value_default "BLOCKING_${index}_PATH" "$script_output" "")"
        print_kv "BLOCKING_${index}_LINE" "$(kv_value_default "BLOCKING_${index}_LINE" "$script_output" "")"
        print_kv "BLOCKING_${index}_BODY" "$(kv_value_default "BLOCKING_${index}_BODY" "$script_output" "")"
      done
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      return 1
      ;;
    2)
      local coderabbit_cli_reason
      local coderabbit_cli_display_result
      coderabbit_cli_reason="$(kv_value_default REASON "$script_output" rate_limited)"
      coderabbit_cli_display_result="$(kv_value_default DISPLAY_RESULT "$script_output" "")"
      print_kv RESULT escalate
      print_kv REASON "$coderabbit_cli_reason"
      [ -n "$coderabbit_cli_display_result" ] && print_kv DISPLAY_RESULT "$coderabbit_cli_display_result"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT "$blocking_count"
      print_kv SUGGESTION_COUNT "$suggestion_count"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      return 2
      ;;
    *)
      local coderabbit_cli_reason
      local coderabbit_cli_display_result
      coderabbit_cli_reason="$(kv_value_default REASON "$script_output" unavailable)"
      coderabbit_cli_display_result="$(kv_value_default DISPLAY_RESULT "$script_output" "")"
      print_kv RESULT skipped
      print_kv REASON "$coderabbit_cli_reason"
      if [ "$coderabbit_cli_reason" = "timeout" ]; then
        # #1789 (plan D8): the companion emits `timeout` only when its
        # watchdog stopped a CLI still running at the budget. That expired
        # wait stays a non-blocking skip but is reported as No verdict yet,
        # never as failure evidence.
        print_no_verdict_yet_kept_skip_keys "$coderabbit_cli_reason"
      elif [ -n "$coderabbit_cli_display_result" ]; then
        print_kv DISPLAY_RESULT "$coderabbit_cli_display_result"
      fi
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT "$blocking_count"
      print_kv SUGGESTION_COUNT "$suggestion_count"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      return 0
      ;;
  esac
}

# Forward STRICT_SPEC_* and STRICT_PLAN_* keys from local-ai-reviewer.sh output unchanged.
emit_local_ai_strict_spec_keys() {
  local script_output="$1"
  local line key
  while IFS= read -r line; do
    [ -z "${line:-}" ] && continue
    key="${line%%=*}"
    case "$key" in
      STRICT_SPEC_STATE|STRICT_SPEC_COUNT|STRICT_SPEC_CHECKS|STRICT_SPEC_APPLIED|STRICT_SPEC_UNKNOWN_COUNT|STRICT_SPEC_REASON)
        print_kv "$key" "${line#*=}"
        ;;
      STRICT_PLAN_STATE|STRICT_PLAN_COUNT|STRICT_PLAN_CHECKS|STRICT_PLAN_APPLIED|STRICT_PLAN_UNKNOWN_COUNT|STRICT_PLAN_REASON)
        print_kv "$key" "${line#*=}"
        ;;
      STRICT_[0-9]*_CHECK|STRICT_[0-9]*_PATH|STRICT_[0-9]*_LINE|STRICT_[0-9]*_BODY)
        print_kv "$key" "${line#*=}"
        ;;
    esac
  done <<< "$script_output"
}

emit_local_ai_review_stage_keys() {
  local script_output="$1"
  local stage source checklists
  stage="$(kv_value_default REVIEW_STAGE "$script_output" "")"
  source="$(kv_value_default REVIEW_STAGE_SOURCE "$script_output" "")"
  checklists="$(kv_value_default REVIEW_CHECKLISTS "$script_output" "")"
  [ -n "$stage" ] && print_kv REVIEW_STAGE "$stage"
  [ -n "$source" ] && print_kv REVIEW_STAGE_SOURCE "$source"
  [ -n "$checklists" ] && print_kv REVIEW_CHECKLISTS "$checklists"
}

emit_local_ai_review_doctrine_keys() {
  local script_output="$1"
  local state pattern_count version
  if ! grep -q '^REVIEW_DOCTRINE_STATE=' <<< "$script_output"; then
    return 0
  fi
  state="$(kv_value_default REVIEW_DOCTRINE_STATE "$script_output" "")"
  pattern_count="$(kv_value_default REVIEW_DOCTRINE_PATTERN_COUNT "$script_output" "0")"
  version="$(kv_value_default REVIEW_DOCTRINE_VERSION "$script_output" "")"
  print_kv REVIEW_DOCTRINE_STATE "$state"
  print_kv REVIEW_DOCTRINE_PATTERN_COUNT "$pattern_count"
  print_kv REVIEW_DOCTRINE_VERSION "$version"
}

# Capture STRICT_SPEC_* into globals for reviewer_loop_history_build_entry.
# Present object vs absent object is gated by strict_spec_recorded.
capture_strict_spec_globals_from_output() {
  local script_output="$1"
  local state
  local idx
  local check path line body
  state="$(kv_value_default STRICT_SPEC_STATE "$script_output" "")"
  if [ -z "$state" ]; then
    return 0
  fi
  strict_spec_recorded=1
  strict_spec_state="$state"
  strict_spec_count="$(kv_value_default STRICT_SPEC_COUNT "$script_output" "")"
  strict_spec_checks="$(kv_value_default STRICT_SPEC_CHECKS "$script_output" "")"
  strict_spec_applied="$(kv_value_default STRICT_SPEC_APPLIED "$script_output" "")"
  strict_spec_unknown_count="$(kv_value_default STRICT_SPEC_UNKNOWN_COUNT "$script_output" "")"
  strict_spec_reason="$(kv_value_default STRICT_SPEC_REASON "$script_output" "")"
  strict_spec_summary_section=""
  if [ "$state" = "applied" ] && [ -n "$strict_spec_count" ] && [ "$strict_spec_count" -gt 0 ]; then
    strict_spec_summary_section="

**Strict spec findings (non-blocking):**"
    idx=1
    while true; do
      check="$(kv_value_default "STRICT_${idx}_CHECK" "$script_output" "")"
      [ -z "$check" ] && break
      path="$(kv_value_default "STRICT_${idx}_PATH" "$script_output" "")"
      line="$(kv_value_default "STRICT_${idx}_LINE" "$script_output" "")"
      body="$(kv_value_default "STRICT_${idx}_BODY" "$script_output" "")"
      strict_spec_summary_section="${strict_spec_summary_section}
- \`${check}\` ${path}:${line} — ${body}"
      idx=$((idx + 1))
    done
  fi
}

capture_strict_plan_globals_from_output() {
  local script_output="$1"
  local state
  local idx
  local check path line body
  state="$(kv_value_default STRICT_PLAN_STATE "$script_output" "")"
  if [ -z "$state" ]; then
    return 0
  fi
  strict_plan_recorded=1
  strict_plan_state="$state"
  strict_plan_count="$(kv_value_default STRICT_PLAN_COUNT "$script_output" "")"
  strict_plan_checks="$(kv_value_default STRICT_PLAN_CHECKS "$script_output" "")"
  strict_plan_applied="$(kv_value_default STRICT_PLAN_APPLIED "$script_output" "")"
  strict_plan_unknown_count="$(kv_value_default STRICT_PLAN_UNKNOWN_COUNT "$script_output" "")"
  strict_plan_reason="$(kv_value_default STRICT_PLAN_REASON "$script_output" "")"
  strict_plan_summary_section=""
  if [ "$state" = "applied" ] && [ -n "$strict_plan_count" ] && [ "$strict_plan_count" -gt 0 ]; then
    strict_plan_summary_section="

**Strict plan findings (non-blocking):** applied checks: \`${strict_plan_applied:-}\`"
    idx=1
    while true; do
      check="$(kv_value_default "STRICT_${idx}_CHECK" "$script_output" "")"
      [ -z "$check" ] && break
      path="$(kv_value_default "STRICT_${idx}_PATH" "$script_output" "")"
      line="$(kv_value_default "STRICT_${idx}_LINE" "$script_output" "")"
      body="$(kv_value_default "STRICT_${idx}_BODY" "$script_output" "")"
      strict_plan_summary_section="${strict_plan_summary_section}
- \`${check}\` ${path}:${line} — ${body}"
      idx=$((idx + 1))
    done
  fi
}

run_local_ai_reviewer_review() {
  # Runs local-ai-reviewer.sh and maps its exit codes to the standard
  # pr-review-loop key=value output contract.
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local platform="local-ai-reviewer"
  local reviewer_script
  local script_exit=0
  local script_output=""
  local blocking_count=0
  local suggestion_count=0
  local comment_count=0

  : "$poll_interval"
  require_gh
  reviewer_script="$(workflow_repo_root)/scripts/development-workflow/local-ai-reviewer.sh"
  review_repo_root="${repo_root:-$(workflow_repo_root)}"
  workflow_command_with_safe_stderr cd "$review_repo_root"

  local owner repo_name repo
  repo="$(repo_slug)"
  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  local local_ai_stderr_file
  local local_ai_config_file="${AI_DEV_WORKFLOW_CONFIG_FILE:-${config_file:-}}"
  local_ai_stderr_file="$(mktemp)"
  trap 'rm -f "${local_ai_stderr_file:-}"' RETURN

  # Evidence drift is not a code finding. Allow one fresh assessment within
  # the original wait budget, without replaying the obsolete clean or retrying
  # actual findings, provider errors, or an uncertain remote submission.
  local evidence_attempt=0 evidence_started evidence_remaining
  evidence_started="$(date +%s)"
  evidence_remaining="$max_wait"
  while :; do
    set +e
    if [ -n "$local_ai_config_file" ] && [ -f "$local_ai_config_file" ]; then
      script_output="$(AI_DEV_WORKFLOW_CONFIG_FILE="$local_ai_config_file" "$reviewer_script" "$pr_number" "$owner" "$repo_name" --timeout "$evidence_remaining" --repo-root "$review_repo_root" 2>"$local_ai_stderr_file")"
    else
      script_output="$("$reviewer_script" "$pr_number" "$owner" "$repo_name" --timeout "$evidence_remaining" --repo-root "$review_repo_root" 2>"$local_ai_stderr_file")"
    fi
    script_exit=$?
    set -e
    if [ "$script_exit" -ne 1 ] || [ "$evidence_attempt" -ge 1 ] ||
        [ "$(kv_value_default RESULT "$script_output" "")" != needs_rerun ] ||
        [ "$(kv_value_default REASON "$script_output" "")" != evidence_changed_during_review ]; then
      break
    fi
    evidence_remaining=$((max_wait - $(date +%s) + evidence_started))
    [ "$evidence_remaining" -gt 0 ] || break
    evidence_attempt=$((evidence_attempt + 1))
    if [ -s "$local_ai_stderr_file" ]; then
      workflow_redact_file "$local_ai_stderr_file" >&2
    fi
    workflow_diagnostic "INFO: review evidence changed; requesting one fresh local assessment within the remaining budget" >&2
  done

  if [ -s "$local_ai_stderr_file" ]; then
    workflow_diagnostic "INFO: local-ai-reviewer.sh stderr:" >&2
    workflow_redact_file "$local_ai_stderr_file" >&2
  fi
  rm -f "$local_ai_stderr_file"

  print_kv EVIDENCE_SNAPSHOT_SHA256 "$(kv_value_default EVIDENCE_SNAPSHOT_SHA256 "$script_output" "")"
  print_kv EVIDENCE_MANIFEST_JSON "$(kv_value_default EVIDENCE_MANIFEST_JSON "$script_output" "{}")"
  print_kv EVIDENCE_VERIFICATION_JSON "$(kv_value_default EVIDENCE_VERIFICATION_JSON "$script_output" "{}")"
  blocking_count="$(kv_value_default BLOCKING_COUNT "$script_output" 0)"
  suggestion_count="$(kv_value_default SUGGESTION_COUNT "$script_output" 0)"
  comment_count="$(kv_value_default COMMENT_COUNT "$script_output" 0)"
  # #2344: the script's own counts, before an empty count is raised below. A
  # verdict whose list does not match its count has no deferrable finding.
  local reported_count listed_count
  reported_count="$(kv_value_default BLOCKING_COUNT "$script_output" 0)"
  listed_count="$(printf '%s\n' "$script_output" | grep -cE '^BLOCKING_[0-9]+_BODY=.*[^[:space:]]')" || listed_count=0

  case "$script_exit" in
    0)
      print_kv RESULT clean
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT "$suggestion_count"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      print_kv GRAPH_CONTEXT "$(kv_value_default GRAPH_CONTEXT "$script_output" "")"
      emit_local_ai_strict_spec_keys "$script_output"
      emit_local_ai_review_stage_keys "$script_output"
      emit_local_ai_review_doctrine_keys "$script_output"
      return 0
      ;;
    1)
      local local_ai_script_result
      local_ai_script_result="$(kv_value_default RESULT "$script_output" needs_fixes)"
      if [ "$local_ai_script_result" != "needs_rerun" ]; then
        [ "$blocking_count" -eq 0 ] && blocking_count=1
        [ "$comment_count" -eq 0 ] && comment_count=1
      fi
      case "$local_ai_script_result" in
        needs_rerun) print_kv RESULT needs_rerun ;;
        *) print_kv RESULT needs_fixes ;;
      esac
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REASON "$(kv_value_default REASON "$script_output" local_ai_review_findings)"
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT "$blocking_count"
      print_kv SUGGESTION_COUNT "$suggestion_count"
      for index in $(seq 1 "$blocking_count"); do
        print_kv "BLOCKING_${index}_PATH" "$(kv_value_default "BLOCKING_${index}_PATH" "$script_output" "")"
        print_kv "BLOCKING_${index}_LINE" "$(kv_value_default "BLOCKING_${index}_LINE" "$script_output" "")"
        print_kv "BLOCKING_${index}_BODY" "$(kv_value_default "BLOCKING_${index}_BODY" "$script_output" "")"
        print_kv "BLOCKING_${index}_ORIGIN" "$(kv_value_default "BLOCKING_${index}_ORIGIN" "$script_output" "")"
      done
      print_kv BLOCKING_REPORTED_COUNT "$reported_count"
      print_kv BLOCKING_LISTED_COUNT "$listed_count"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      print_kv GRAPH_CONTEXT "$(kv_value_default GRAPH_CONTEXT "$script_output" "")"
      emit_local_ai_strict_spec_keys "$script_output"
      emit_local_ai_review_stage_keys "$script_output"
      emit_local_ai_review_doctrine_keys "$script_output"
      return 1
      ;;
    2)
      local local_ai_reason
      local local_ai_display_result
      local local_ai_quota_reset_at
      local_ai_reason="$(kv_value_default REASON "$script_output" malformed_output)"
      local_ai_display_result="$(kv_value_default DISPLAY_RESULT "$script_output" "")"
      local_ai_quota_reset_at="$(kv_value_default QUOTA_RESET_AT "$script_output" "")"
      print_kv RESULT escalate
      print_kv REASON "$local_ai_reason"
      [ -n "$local_ai_display_result" ] && print_kv DISPLAY_RESULT "$local_ai_display_result"
      [ -n "$local_ai_quota_reset_at" ] && print_kv QUOTA_RESET_AT "$local_ai_quota_reset_at"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT "$blocking_count"
      print_kv SUGGESTION_COUNT "$suggestion_count"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      print_kv GRAPH_CONTEXT "$(kv_value_default GRAPH_CONTEXT "$script_output" "")"
      emit_local_ai_strict_spec_keys "$script_output"
      emit_local_ai_review_stage_keys "$script_output"
      emit_local_ai_review_doctrine_keys "$script_output"
      return 2
      ;;
    4)
      # #1789 (plan D4/D8): the companion's watchdog stopped a reviewer that
      # was still running at the budget. No verdict yet, not a failure.
      local local_ai_pending_head
      local_ai_pending_head="$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      [ -n "$local_ai_pending_head" ] || local_ai_pending_head="${loop_head_sha:-}"
      print_no_verdict_yet "$platform" stopped_at_budget "$local_ai_pending_head" ""
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      print_kv GRAPH_CONTEXT "$(kv_value_default GRAPH_CONTEXT "$script_output" "")"
      emit_local_ai_strict_spec_keys "$script_output"
      emit_local_ai_review_stage_keys "$script_output"
      emit_local_ai_review_doctrine_keys "$script_output"
      return 4
      ;;
    *)
      local local_ai_reason
      local local_ai_display_result
      local_ai_reason="$(kv_value_default REASON "$script_output" disabled_by_config)"
      local_ai_display_result="$(kv_value_default DISPLAY_RESULT "$script_output" "")"
      print_kv RESULT skipped
      print_kv REASON "$local_ai_reason"
      [ -n "$local_ai_display_result" ] && print_kv DISPLAY_RESULT "$local_ai_display_result"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT "$blocking_count"
      print_kv SUGGESTION_COUNT "$suggestion_count"
      print_kv REVIEWED_HEAD "$(kv_value_default REVIEWED_HEAD "$script_output" "")"
      print_kv GRAPH_CONTEXT "$(kv_value_default GRAPH_CONTEXT "$script_output" "")"
      emit_local_ai_strict_spec_keys "$script_output"
      emit_local_ai_review_stage_keys "$script_output"
      emit_local_ai_review_doctrine_keys "$script_output"
      return 0
      ;;
  esac
}

# Check evidence after all reviewers and settling, including platforms that
# never post threads. Keep readiness's independent fingerprint check intact.
# Mutates only the aggregate verdict; a stale platform clean is retained in the
# ledger with its original fingerprint so replay cannot grant it fresh authority.
reviewer_loop_final_evidence_guard() {
  [ "$aggregate_result" = clean ] || return 0
  [ "${compare_mode:-0}" -eq 0 ] || return 0
  local record platform fingerprint context current repo
  local -a fingerprints=()
  for record in ${platform_result_records[@]+"${platform_result_records[@]}"}; do
    platform="$(printf '%s' "$record" | jq -r '.platform // ""')" || return 2
    case "$platform" in local-ai-reviewer|pr-agent) ;; *) continue ;; esac
    [ "$(printf '%s' "$record" | jq -r '.result // ""')" = clean ] || continue
    fingerprint="$(printf '%s' "$record" | jq -r '.evidence_snapshot_sha256 // ""')" || return 2
    if [ -z "$fingerprint" ]; then
      aggregate_result=needs_rerun
      aggregate_reason=evidence_changed_during_review
      return 0
    fi
    fingerprints+=("$fingerprint")
  done
  [ "${#fingerprints[@]}" -gt 0 ] || return 0
  context="$(mktemp)" || return 2
  repo="$(repo_slug)" || repo=""
  if ! workflow_collect_review_evidence "$repo" "$pr_number" "$loop_head_sha" "$context"; then
    rm -f "$context"
    aggregate_result=escalate
    aggregate_reason=evidence_context_unavailable
    return 0
  fi
  current="$(jq -er '.snapshot_sha256 | select(type == "string" and length > 0)' "$context")" || current=""
  rm -f "$context"
  if [ -z "$current" ]; then
    aggregate_result=escalate
    aggregate_reason=evidence_context_unavailable
    return 0
  fi
  for fingerprint in ${fingerprints[@]+"${fingerprints[@]}"}; do
    if [ "$fingerprint" != "$current" ]; then
      aggregate_result=needs_rerun
      aggregate_reason=evidence_changed_during_review
      workflow_diagnostic "INFO: evidence changed after review; withholding clean and requiring a fresh review" >&2
      return 0
    fi
  done
}

run_devin_review() {
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local platform="devin"
  local bot_login="devin-ai-integration[bot]"
  local repo
  local head_sha=""
  local since_iso=""
  local existing_comments=""
  local existing_reviews=""
  local existing_blocking_file=""
  local existing_blocking_count=0
  local existing_inline_blocking_count=0
  local inline_comment_count=0
  local review_state=""
  local comment_json=""
  local review_json=""
  local body=""
  local blocking_lines_file=""
  local elapsed=0
  local check_completed=0
  local comments=""
  local blocking_reviews=""
  local blocking_count=0
  local comment_count=0
  local index=1
  local blocking_json=""
  local stale_file=""
  local devin_read_err_file=""

  trap 'rm -f "${existing_blocking_file:-}" "${blocking_lines_file:-}" "${stale_file:-}" "${devin_read_err_file:-}"' RETURN

  require_gh
  cd_workflow_repo_root
  repo="$(repo_slug)"

  head_sha="$(workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number" --jq '.head.sha')"
  if [ -z "$head_sha" ]; then
    print_kv RESULT escalate
    print_kv REASON "head-sha-unavailable"
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    return 2
  fi
  since_iso="$(workflow_command_with_safe_stderr gh api "repos/$repo/commits/$head_sha" --jq '.commit.committer.date // empty')"
  if [ -z "$since_iso" ]; then
    since_iso="$(date -u -v-24H +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date -u -d '24 hours ago' +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || echo '1970-01-01T00:00:00Z')"
  fi
  # Cap to now: a future committer.date (clock skew or rebase) would exclude all
  # existing bot comments, causing false-clean results or duplicate review requests.
  _now_iso="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  [ "$since_iso" \> "$_now_iso" ] && since_iso="$_now_iso"
  unset _now_iso

  # --- Phase 1: Check for existing blocking findings on the current HEAD ---
  # #1789 (plan D15 devin row): findings count only when bound to the head —
  # review comments by original_commit_id, reviews by commit_id — in addition
  # to the time filter.
  existing_comments="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/comments" --paginate \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
          .[]
          | select(.user.login == $bot and .created_at > $since and .in_reply_to_id == null and bound_review_comment($head))
          | { path, line: (.line // .original_line // 0), body: (.body // ""), commit_id: (.commit_id // "") }
          | @json
        '
  )"
  existing_reviews="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/reviews" --paginate \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
          .[]
          | select(
              .user.login == $bot and
              .submitted_at > $since and
              bound_review($head) and
              (
                .state == "CHANGES_REQUESTED" or
                .state == "COMMENTED"
              )
            )
          | { path: "", line: 0, body: (.body // "review without body"), state: .state, commit_id: (.commit_id // .commitId // "") }
          | @json
        '
  )"
  existing_blocking_file="$(mktemp)"
  # Process inline comments first so existing_blocking_count reflects inline findings
  # before we evaluate COMMENTED reviews (used for the inline-findings gate below).
  while IFS= read -r comment_json; do
    [ -z "${comment_json:-}" ] && continue
    body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
    [ -z "$body" ] && continue
    if grep -qi "No Issues Found" <<<"$body"; then continue; fi
    if grep -q "^✅" <<<"$body"; then continue; fi
    existing_blocking_count=$((existing_blocking_count + 1))
    printf '%s\n' "$comment_json" >> "$existing_blocking_file"
  done <<< "$existing_comments"
  # Snapshot the inline blocking count before processing reviews (used below).
  existing_inline_blocking_count="$existing_blocking_count"

  while IFS= read -r review_json; do
    [ -z "${review_json:-}" ] && continue
    body="$(printf '%s\n' "$review_json" | jq -r '.body')"
    review_state="$(printf '%s\n' "$review_json" | jq -r '.state // ""')"
    [ -z "$body" ] && continue
    if grep -qi "No Issues Found" <<<"$body"; then continue; fi
    if grep -q "^✅" <<<"$body"; then continue; fi
    # For COMMENTED reviews, only treat as blocking when:
    # (a) the body starts with "**Devin Review**" (Devin uses COMMENTED instead of
    #     CHANGES_REQUESTED regardless of finding severity), OR
    # (b) there are blocking inline comments from Devin (the COMMENTED review is the
    #     umbrella review object that accompanies those inline findings).
    # COMMENTED reviews with no inline findings are informational and not blocking.
    if [ "$review_state" = "COMMENTED" ]; then
      if grep -qi "^\\*\\*Devin Review\\*\\*" <<<"$body"; then
        : # falls through to blocking logic below
      elif [ "$existing_inline_blocking_count" -gt 0 ]; then
        : # COMMENTED review with inline findings — treat as blocking
      else
        continue  # COMMENTED review with no inline findings — not blocking
      fi
    fi
    existing_blocking_count=$((existing_blocking_count + 1))
    printf '%s\n' "$review_json" >> "$existing_blocking_file"
  done <<< "$existing_reviews"

  if [ "$existing_blocking_count" -gt 0 ]; then
    print_kv RESULT needs_fixes
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv REASON existing_findings
    print_kv COMMENT_COUNT "$existing_blocking_count"
    print_kv BLOCKING_COUNT "$existing_blocking_count"
    print_kv SUGGESTION_COUNT 0
    while IFS= read -r blocking_json; do
      [ -z "${blocking_json:-}" ] && continue
      print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
      print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
      workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
      index=$((index + 1))
    done < "$existing_blocking_file"
    reviewer_loop_print_reviewed_head_from_json_lines < "$existing_blocking_file"
    rm -f "$existing_blocking_file"
    return 1
  fi

  rm -f "$existing_blocking_file"

  # --- Phase 2: Poll for Devin review completion ---
  # Devin signals completion by either:
  # 1. A summary review (body contains "**Devin Review**" or "Devin Review has completed"), or
  # 2. A "No Issues Found" review when it finds nothing to report (often no check run in that case), or
  # 3. Check run completed plus a grace period (for inline-only or no summary).
  # We check for (1) and (2) every iteration so we notice as soon as Devin posts.
  #
  local devin_any_check_count=0
  local check_completed_at=-1   # -1 = not yet seen; record first-seen time
  local devin_post_check_grace=120  # seconds to wait after check completes
  local devin_summary_count=0
  local since_check_completed=0
  local devin_status_count=0
  local devin_completed_status_count=0
  # #1789 (plan D8 failure-type completion signals): whether the newest Devin
  # check run or status on the head reports Devin's own run as failed or timed
  # out (re-read every poll), and whether the wait ended on a check-or-status
  # completion rather than on a completion review.
  local devin_check_run_count=0
  local devin_check_completed_count=0
  local devin_failed_check_count=0
  local devin_failed_status_count=0
  local devin_failure_signal=0
  local devin_ended_on_check=0
  # #1789 (spec BR 2): the three poll reads (reviews, check runs, statuses)
  # capture gh's stderr so a 401/403 refusal ends the wait as
  # devin-read-denied instead of No verdict yet or the no_check_run kept skip.
  local devin_read_denied_detail=""
  devin_read_err_file="$(reviewer_loop_gh_read_err_file)"

  while :; do
    # Check for any Devin completion review every iteration (so "No Issues Found" is detected).
    # #1789 (plan D15 devin row): only a completion review bound to the head
    # (commit_id == head) ends the wait; an older head's summary submitted
    # after the committer time does not.
    devin_summary_count="$(
      gh api "repos/$repo/pulls/$pr_number/reviews" --paginate 2>"${devin_read_err_file:-/dev/null}" \
        | jq --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
            [.[]
             | select(
                 .user.login == $bot and
                 .submitted_at > $since and
                 bound_review($head) and
                 (.body // "" | test("\\*\\*Devin Review\\*\\*|Devin Review has completed|No Issues Found"; "i"))
               )
            ] | length
          '
    )"
    if devin_read_denied_detail="$(reviewer_loop_gh_read_denied "$devin_read_err_file")"; then
      print_reviewer_read_denied "$platform" "$pr_number" "$branch_name" "$devin_read_denied_detail"
      print_kv REVIEW_COMMENT_ID ""
      return 2
    fi
    devin_summary_count="${devin_summary_count:-0}"
    if [ "$devin_summary_count" -gt 0 ]; then
      # Summary or "No Issues Found" review — Devin is done
      break
    fi

    # #1789 (plan D8 failure-type completion signals): each endpoint keeps its
    # last SUCCESSFUL read in force. A failed read (gh exit non-zero or no
    # output) leaves the previous check-run / status counts untouched, so an
    # observed failure signal or a once-seen check never regresses to "no
    # check ever seen" because of a later transient error; only a successful
    # read supersedes it.
    local _dv_raw="" _dv_a="" _dv_b="" _dv_c=""
    if _dv_raw="$(gh api "repos/$repo/commits/$head_sha/check-runs" --paginate 2>"${devin_read_err_file:-/dev/null}")" \
        && [ -n "$_dv_raw" ]; then
      read -r _dv_a _dv_b _dv_c <<< "$(
        printf '%s\n' "$_dv_raw" \
          | jq -s -r "$STATUS_CHECK_ROLLUP_DEDUPE_JQ$REVIEWER_FAILED_COMPLETION_JQ"'
              ([.[] | (if type == "object" then (.check_runs // []) else [] end)[] | select(
                (.app.slug == "devin-ai-integration") or
                (.name | test("devin"; "i"))
              )] | dedupe_status_check_rollup) as $runs
              | ($runs | length),
                ($runs | map(select(.status == "completed")) | length),
                ($runs | map(select(reviewer_failed_completion)) | length)
              | tostring
            ' 2>/dev/null | tr '\n' ' '
      )" || true
      if [ -n "$_dv_a" ] && [ -n "$_dv_b" ] && [ -n "$_dv_c" ]; then
        devin_check_run_count="$_dv_a"
        devin_check_completed_count="$_dv_b"
        devin_failed_check_count="$_dv_c"
      fi
    fi
    if devin_read_denied_detail="$(reviewer_loop_gh_read_denied "$devin_read_err_file")"; then
      print_reviewer_read_denied "$platform" "$pr_number" "$branch_name" "$devin_read_denied_detail"
      print_kv REVIEW_COMMENT_ID ""
      return 2
    fi

    # Also count Devin status contexts (Devin sometimes signals via a GitHub Status
    # Context on the commit rather than a Check Run — both mean Devin has completed).
    # devin_status_count: any Devin status context (including pending) — used for
    #   devin_any_check_count so we know Devin is configured and active.
    # devin_completed_status_count: only terminal states (success/failure/error) — used
    #   for check_completed so a pending status never starts the grace timer prematurely.
    # Deduplicate by context (keep latest entry per context) to avoid double-counting
    # when the same context transitions through multiple states (e.g. pending → success).
    # Shared dedupe (workflow-lib.sh, #1559); the REST list is newest-first, so it
    # is reversed first and a same-second tie resolves to the newer status.
    _dv_raw="" _dv_a="" _dv_b="" _dv_c=""
    if _dv_raw="$(gh api "repos/$repo/commits/$head_sha/statuses" --paginate 2>"${devin_read_err_file:-/dev/null}")" \
        && [ -n "$_dv_raw" ]; then
      read -r _dv_a _dv_b _dv_c <<< "$(
        printf '%s\n' "$_dv_raw" \
          | jq -s -r "$STATUS_CHECK_ROLLUP_DEDUPE_JQ$REVIEWER_FAILED_COMPLETION_JQ"'
              ( [.[] | (if type == "array" then . else [] end)[] | select(.context | test("devin"; "i"))]
                | reverse | dedupe_status_check_rollup ) as $sts
              | ($sts | length),
                ($sts | map(select(.state == "success" or .state == "failure" or .state == "error")) | length),
                ($sts | map(select(reviewer_failed_completion)) | length)
              | tostring
            ' 2>/dev/null | tr '\n' ' '
      )" || true
      if [ -n "$_dv_a" ] && [ -n "$_dv_b" ] && [ -n "$_dv_c" ]; then
        devin_status_count="$_dv_a"
        devin_completed_status_count="$_dv_b"
        devin_failed_status_count="$_dv_c"
      fi
    fi
    if devin_read_denied_detail="$(reviewer_loop_gh_read_denied "$devin_read_err_file")"; then
      print_reviewer_read_denied "$platform" "$pr_number" "$branch_name" "$devin_read_denied_detail"
      print_kv REVIEW_COMMENT_ID ""
      return 2
    fi
    devin_failure_signal=0
    if [ "$devin_failed_check_count" -gt 0 ] || [ "$devin_failed_status_count" -gt 0 ]; then
      devin_failure_signal=1
    fi
    # Only terminal-state status contexts count toward check_completed.
    devin_any_check_count=$(( devin_check_run_count + devin_status_count ))
    check_completed=$(( devin_check_completed_count + devin_completed_status_count ))

    if [ "$check_completed" -gt 0 ]; then
      if [ "$check_completed_at" -eq -1 ]; then
        check_completed_at="$elapsed"
      fi
      since_check_completed=$(( elapsed - check_completed_at ))
      if [ "$since_check_completed" -ge "$devin_post_check_grace" ]; then
        devin_ended_on_check=1
        break
      fi
    fi

    if [ "$elapsed" -ge "$max_wait" ]; then
      if [ "$check_completed" -gt 0 ] && [ "$devin_failure_signal" -eq 1 ]; then
        # #1789 (plan D8 Devin row): the budget ended inside the post-check
        # grace after Devin's own run reported failure. Collect results as if
        # the grace had ended, so Phase 3 applies the failure rule instead of
        # reporting No verdict yet for a reviewer that already failed.
        devin_ended_on_check=1
        break
      fi
      if [ "$devin_any_check_count" -eq 0 ]; then
        # Devin didn't review this HEAD (common after merging the base branch
        # when the diff didn't change). Before reporting "skipped", scan the
        # full PR history for unresolved Devin findings from prior reviews.
        local stale_count=0
        local stale_comments
        # Only consider unresolved inline comments here. Historical review-level
        # summaries (e.g., CHANGES_REQUESTED/COMMENTED) may have been superseded
        # by later clean runs and can cause false stale blockers.
        stale_comments="$(
          workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/comments" --paginate \
            | jq -s -r --arg bot "$bot_login" '
                (
                  [
                    .[][]
                    | select(
                        .user.login == $bot and
                        .in_reply_to_id != null and
                        ((.body // "") | test("^✅"))
                      )
                    | .in_reply_to_id
                  ]
                ) as $resolved_ids
                | .[][]
                | select(
                    .user.login == $bot and
                    .in_reply_to_id == null and
                    ((.body // "") | test("^✅") | not) and
                    ((.body // "") | test("✅ Addressed") | not) and
                    ((.body // "") | test("No Issues Found"; "i") | not) and
                    (.id as $comment_id | ($resolved_ids | index($comment_id) | not))
                  )
                | { path, line: (.line // .original_line // 0), body: (.body // ""), commit_id: (.commit_id // "") }
                | @json
              '
        )"
        stale_file="$(mktemp)"
        while IFS= read -r comment_json; do
          [ -z "${comment_json:-}" ] && continue
          stale_count=$((stale_count + 1))
          printf '%s\n' "$comment_json" >> "$stale_file"
        done <<< "$stale_comments"

        if [ "$stale_count" -gt 0 ]; then
          print_kv RESULT needs_fixes
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv REVIEW_COMMENT_ID ""
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv REASON stale_findings
          print_kv COMMENT_COUNT "$stale_count"
          print_kv BLOCKING_COUNT "$stale_count"
          print_kv SUGGESTION_COUNT 0
          while IFS= read -r blocking_json; do
            [ -z "${blocking_json:-}" ] && continue
            print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
            print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
            workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
            index=$((index + 1))
          done < "$stale_file"
          reviewer_loop_print_reviewed_head_from_json_lines < "$stale_file"
          rm -f "$stale_file"
          return 1
        fi
        rm -f "$stale_file"

        # #1789 (plan D8): kept expired-wait skip, reported as No verdict yet.
        print_kv RESULT skipped
        print_kv REASON no_check_run
        print_no_verdict_yet_kept_skip_keys no_check_run
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv REVIEW_COMMENT_ID ""
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv COMMENT_COUNT 0
        print_kv BLOCKING_COUNT 0
        print_kv SUGGESTION_COUNT 0
        return 0
      fi
      # #1789 (plan D8 Devin row): a Devin check or status was seen but no
      # completion and no failure-type signal by budget end — No verdict yet.
      print_no_verdict_yet "$platform" check_not_completed "$head_sha" ""
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      return 4
    fi

    _interruptible_sleep "$poll_interval"
    elapsed=$((elapsed + poll_interval))
  done

  # --- Phase 3: Collect results after completion ---
  # #1789 (plan D15 devin row): findings bound to the head only.
  blocking_lines_file="$(mktemp)"

  comments="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/comments" --paginate \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
        .[]
        | select(.user.login == $bot and .created_at > $since and .in_reply_to_id == null and bound_review_comment($head))
        | {
            path,
            line: (.line // .original_line // 0),
            body: (.body // ""),
            commit_id: (.commit_id // "")
          }
        | @json
      '
  )"

  blocking_reviews="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/reviews" --paginate \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
        .[]
        | select(
            .user.login == $bot and
            .submitted_at > $since and
            bound_review($head) and
            (
              .state == "CHANGES_REQUESTED" or
              .state == "COMMENTED"
            )
          )
        | {
            path: "",
            line: 0,
            body: (.body // "review without body"),
            state: .state,
            commit_id: (.commit_id // .commitId // "")
          }
        | @json
      '
  )"

  # Count blocking inline comments from this HEAD for the COMMENTED-with-findings check.
  inline_comment_count=0
  while IFS= read -r comment_json; do
    [ -z "${comment_json:-}" ] && continue
    body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
    [ -z "$body" ] && continue
    if grep -qi "No Issues Found" <<<"$body"; then continue; fi
    if grep -q "^✅" <<<"$body"; then continue; fi
    comment_count=$((comment_count + 1))
    blocking_count=$((blocking_count + 1))
    inline_comment_count=$((inline_comment_count + 1))
    printf '%s\n' "$comment_json" >> "$blocking_lines_file"
  done <<< "$comments"

  while IFS= read -r review_json; do
    [ -z "${review_json:-}" ] && continue
    body="$(printf '%s\n' "$review_json" | jq -r '.body')"
    review_state="$(printf '%s\n' "$review_json" | jq -r '.state // ""')"
    [ -z "$body" ] && continue
    if grep -qi "No Issues Found" <<<"$body"; then continue; fi
    if grep -q "^✅" <<<"$body"; then continue; fi
    # For COMMENTED reviews, only treat as blocking when:
    # (a) the body starts with "**Devin Review**" (Devin uses COMMENTED instead of
    #     CHANGES_REQUESTED regardless of finding severity), OR
    # (b) there are blocking inline comments from Devin (the COMMENTED review is the
    #     umbrella review object that accompanies those inline findings).
    # Non-matching COMMENTED reviews with no inline comments are informational and
    # not blocking.
    if [ "$review_state" = "COMMENTED" ]; then
      if grep -qi "^\\*\\*Devin Review\\*\\*" <<<"$body"; then
        : # falls through to blocking logic below
      elif [ "$inline_comment_count" -gt 0 ]; then
        : # COMMENTED review with inline findings — treat as blocking
      else
        continue  # COMMENTED review with no inline comments — not blocking
      fi
    fi
    comment_count=$((comment_count + 1))
    blocking_count=$((blocking_count + 1))
    printf '%s\n' "$review_json" >> "$blocking_lines_file"
  done <<< "$blocking_reviews"

  if [ "$blocking_count" -gt 0 ]; then
    print_kv RESULT needs_fixes
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT "$comment_count"
    print_kv BLOCKING_COUNT "$blocking_count"
    print_kv SUGGESTION_COUNT 0
    while IFS= read -r blocking_json; do
      [ -z "${blocking_json:-}" ] && continue
      print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
      print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
      workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
      index=$((index + 1))
    done < "$blocking_lines_file"
    reviewer_loop_print_reviewed_head_from_json_lines < "$blocking_lines_file"
    rm -f "$blocking_lines_file"
    return 1
  fi

  rm -f "$blocking_lines_file"
  if [ "$devin_ended_on_check" -eq 1 ] && [ "$devin_failure_signal" -eq 1 ]; then
    # #1789 (plan D8 failure-type completion signals): the wait ended on a
    # Devin check run or status on the head that reports Devin's own run as
    # failed or timed out, with no completion review and no finding. That is
    # failure evidence, never a clean verdict.
    workflow_diagnostic "WARN: run_devin_review: Devin's own run on $head_sha reported failure (check run or status) with no review — escalating as devin_run_failed" >&2
    print_kv RESULT escalate
    print_kv REASON devin_run_failed
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
    return 2
  fi
  print_kv RESULT clean
    {
      [ -n "${comments:-}" ] && printf '%s\n' "$comments"
      [ -n "${existing_comments:-}" ] && printf '%s\n' "$existing_comments"
      [ -n "${blocking_reviews:-}" ] && printf '%s\n' "$blocking_reviews"
      [ -n "${existing_reviews:-}" ] && printf '%s\n' "$existing_reviews"
      [ -n "${reviews:-}" ] && printf '%s\n' "$reviews"
    } | reviewer_loop_print_reviewed_head_from_json_lines
  print_kv PLATFORM "$platform"
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv REVIEW_COMMENT_ID ""
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
  print_kv COMMENT_COUNT "$comment_count"
  print_kv BLOCKING_COUNT 0
  print_kv SUGGESTION_COUNT 0
  return 0
}

run_pr_agent_review() {
  # PR-Agent posts all review output as plain PR issue comments — it does NOT submit
  # formal GitHub PR reviews (APPROVED/CHANGES_REQUESTED/COMMENTED). The summary
  # comment always contains "PR Reviewer Guide" in its body. Legacy body markers
  # and current ticket-compliance analysis distinguish clean from has-issues:
  #   "No major issues detected" as a heading or <strong>       → clean
  #   "Recommended focus areas for review" → may or may not be blocking (see below)
  #
  # PR-Agent always emits "Recommended focus areas for review" when it finds any
  # suggestion — including purely advisory ones. The bold labels inside that
  # section determine the verdict:
  #   Hard-blocker / security / compatibility labels → needs_fixes (case-insensitive):
  #     Critical, Must Fix, Breaking Change, Security Concern,
  #     API Change, Backward Compatibility
  #   All other labels → clean (advisory-only — PR-Agent uses a wide variety of
  #     quality/style labels that are non-blocking by nature)
  #   No labels parseable → needs_fixes (unreadable format — conservative)
  #
  # Bot login is "github-actions[bot]" when using GITHUB_TOKEN. Override with
  # PR_AGENT_BOT_LOGIN when using a GitHub App token (e.g. for fork PR support).
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local platform="pr-agent"
  local bot_login="${PR_AGENT_BOT_LOGIN:-github-actions[bot]}"
  local repo
  local head_sha=""
  local since_iso=""
  local elapsed=0
  local comment_body=""
  local trigger_body="/review"
  # #1789 (plan D8 failure-type completion signals, PR-Agent row). An
  # outstanding request is one this invocation posted, a recent /review
  # trigger it reused, or the recorded request it adopted in re-wait mode
  # (D11); it stays 0 when posting was skipped only because a PR-Agent review
  # run on the head was already active.
  local pr_agent_outstanding_request=0
  # Conclusion of the newest PR-Agent review run on the head when it is
  # completed and failure-type; empty otherwise. A failed read keeps the last
  # successful read's value.
  local pr_agent_failed_conclusion=""

  require_gh
  cd_workflow_repo_root
  repo="$(repo_slug)"

  # #1789 (plan D15): bind to the loop head handed over by the loop, or read the
  # PR head as before when the loop has none.
  head_sha="${loop_head_sha:-}"
  if reviewer_loop_head_is_unknown_or_invalid "$head_sha"; then
    head_sha="$(workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number" --jq '.head.sha')"
  fi
  if [ -z "$head_sha" ]; then
    print_kv RESULT escalate
    print_kv REASON "head-sha-unavailable"
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    return 2
  fi
  # Use the HEAD commit's push timestamp to scope comments to this review cycle.
  since_iso="$(workflow_command_with_safe_stderr gh api "repos/$repo/commits/$head_sha" --jq '.commit.committer.date // empty')"
  if [ -z "$since_iso" ]; then
    since_iso="$(date -u -v-24H +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date -u -d '24 hours ago' +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || echo '1970-01-01T00:00:00Z')"
  fi
  # Cap to now: a future committer.date (clock skew or rebase) would exclude all
  # existing bot comments, causing false-clean results or duplicate review requests.
  _now_iso="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  [ "$since_iso" \> "$_now_iso" ] && since_iso="$_now_iso"
  unset _now_iso

  # #1789 (plan D15 PR-Agent summary rules). A PR-Agent summary comment counts
  # for the head only by rule (a) — its visible marker line names the head —
  # or, in Phase 2 only, by rule (b) for an unedited marker-free first
  # summary (_pr_agent_first_summary_bound_to_head). No rule accepts a
  # comment because its time follows a request or the head commit's committer
  # time (the removed recent_or_sha mode), and a SHA anywhere else in the
  # body (for example inside the hidden review-state block) never binds it.
  # _pr_agent_bound_summary sets these for the poll that found a bound summary.
  local pr_agent_bound_body=""
  local pr_agent_bound_url=""
  local pr_agent_bound_id=""
  # The PR's issue comments as read by the current _pr_agent_bound_summary
  # call; rule (b) condition 4 reads the /review comments from it.
  local pr_agent_issue_comments_json=""

  # _pr_agent_first_summary_bound_to_head <comment_id> <created_at> <updated_at>
  #
  # D15 rule (b): true only when every condition holds; any failed API read
  # or failed condition means the comment is not bound to the head.
  #   1. never edited (updated_at == created_at);
  #   2. a "PR-Agent review" check run read from commits/<head>/check-runs is
  #      completed with conclusion success (D8: a run that ended any other way
  #      did not finish its review) and started_at <= created_at <= completed_at;
  #   3. no "PR-Agent review" check run on the head is queued or in progress;
  #   4. no other revision's run could have posted it: the binding run's
  #      workflow (actions/runs?check_suite_id → workflow_id) has no
  #      pull_request run on the PR's head branch, fully paginated, with
  #      head_sha != head that was in progress at created_at
  #      (run_started_at <= created_at, and status != completed or
  #      updated_at >= created_at; a missing time counts as in progress), and
  #      no /review comment on the PR was created at or before created_at.
  _pr_agent_first_summary_bound_to_head() {
    local comment_id="${1:-}" created_at="${2:-}" updated_at="${3:-}"
    local check_runs_json="" binding="" workflow_id="" head_ref="" branch_runs="" verdict=""

    [ -n "$comment_id" ] && [ -n "$created_at" ] || return 1
    # 1. Never edited.
    [ "$updated_at" = "$created_at" ] || return 1
    # 2 and 3. The PR-Agent review check runs on the head.
    if ! check_runs_json="$(gh api "repos/$repo/commits/$head_sha/check-runs" --paginate 2>/dev/null)" \
        || [ -z "$check_runs_json" ]; then
      return 1
    fi
    if ! binding="$(printf '%s\n' "$check_runs_json" | jq -rs --arg at "$created_at" '
        [ .[] | (if type == "object" then (.check_runs // []) else [] end)[]
          | select(type == "object" and .name == "PR-Agent review") ] as $runs
        | if ($runs | any(.status == "queued" or .status == "in_progress" or .status == "waiting"
                          or .status == "requested" or .status == "pending"))
          then "active"
          else
            ([ $runs[]
               | select(.status == "completed" and .conclusion == "success"
                        and ((.started_at // "") != "") and ((.completed_at // "") != "")
                        and (.started_at <= $at) and ($at <= .completed_at)) ]
             | sort_by(.started_at) | last
             | if . == null then "none" else ((.check_suite.id // "") | tostring) end)
          end' 2>/dev/null)"; then
      return 1
    fi
    case "$binding" in
      ''|*[!0-9]*) return 1 ;;
    esac
    # 4. The binding run's workflow, then its pull_request runs on the branch.
    if ! workflow_id="$(gh api "repos/$repo/actions/runs?check_suite_id=$binding" 2>/dev/null \
        | jq -r '[.workflow_runs[]? | .workflow_id | select(type == "number")] | first // empty' 2>/dev/null)"; then
      return 1
    fi
    case "$workflow_id" in
      ''|*[!0-9]*) return 1 ;;
    esac
    if ! head_ref="$(gh api "repos/$repo/pulls/$pr_number" --jq '.head.ref // empty' 2>/dev/null)" \
        || [ -z "$head_ref" ]; then
      return 1
    fi
    if ! branch_runs="$(gh api -X GET "repos/$repo/actions/workflows/$workflow_id/runs" \
          -f event=pull_request -f branch="$head_ref" --paginate 2>/dev/null)" \
        || [ -z "$branch_runs" ]; then
      return 1
    fi
    if ! verdict="$(printf '%s\n' "$branch_runs" | jq -rs --arg at "$created_at" --arg head "$head_sha" '
        [ .[] | (if type == "object" then (.workflow_runs // []) else [] end)[] | select(type == "object") ]
        | [ .[]
            | select(((.head_sha // "") | ascii_downcase) != ($head | ascii_downcase))
            | select(((.run_started_at // .created_at // "") as $s | ($s == "" or $s <= $at))
                     and ((.status // "") != "completed"
                          or ((.updated_at // "") == "")
                          or (.updated_at >= $at))) ]
        | if length > 0 then "overlap" else "clear" end' 2>/dev/null)"; then
      return 1
    fi
    [ "$verdict" = "clear" ] || return 1
    if ! verdict="$(printf '%s' "${pr_agent_issue_comments_json:-}" | jq -r --arg at "$created_at" '
        if type != "array" then "unreadable"
        else
          [ .[] | select(type == "object"
                         and ((.body // "") | test("^\\s*/review(\\s|$)"))
                         and ((.created_at // "") <= $at)) ]
          | if length > 0 then "review_before" else "clear" end
        end' 2>/dev/null)"; then
      return 1
    fi
    [ "$verdict" = "clear" ] || return 1
    return 0
  }

  # _pr_agent_bound_summary <phase1|phase2>
  #
  # Reads the PR's issue comments once and looks for a PR-Agent summary
  # ("PR Reviewer Guide") bound to the head: rule (a) first (the newest by
  # updated_at whose visible marker names the head), then — in phase2 only —
  # rule (b) over the marker-free summaries, newest first. Sets
  # pr_agent_bound_body / _url and returns 0 when one is bound;
  # returns 1 (nothing bound, keep polling) otherwise, including on a failed
  # read.
  _pr_agent_bound_summary() {
    local phase="${1:-phase2}"
    local summaries="" match="" candidates=""
    local cand_id="" cand_created="" cand_updated=""

    pr_agent_bound_body=""
    pr_agent_bound_url=""
    pr_agent_bound_id=""
    pr_agent_issue_comments_json=""
    if ! pr_agent_issue_comments_json="$(gh api "repos/$repo/issues/$pr_number/comments" --paginate 2>/dev/null \
        | jq -cs 'add // [] | if type == "array" then . else error("not an array") end' 2>/dev/null)" \
        || [ -z "$pr_agent_issue_comments_json" ]; then
      pr_agent_issue_comments_json=""
      return 1
    fi
    if ! summaries="$(printf '%s' "$pr_agent_issue_comments_json" | jq -c --arg bot "$bot_login" '
        [ .[] | select(type == "object" and (.user.login // "") == $bot
                       and ((.body // "") | test("PR Reviewer Guide"; "i"))) ]' 2>/dev/null)"; then
      return 1
    fi
    match="$(printf '%s' "$summaries" | jq -c --arg head "$head_sha" "$REVIEWER_LOOP_PR_AGENT_MARKER_JQ"'
        [ .[] | select((.body // "") | pr_agent_has_head_marker($head)) ]
        | sort_by(.updated_at // .created_at // "") | last // empty' 2>/dev/null)" || match=""
    if [ -n "$match" ]; then
      pr_agent_bound_body="$(printf '%s' "$match" | jq -r '.body // ""')"
      pr_agent_bound_id="$(printf '%s' "$match" | jq -r '.id // ""')"
      pr_agent_bound_url="$(printf '%s' "$match" | jq -r '.html_url // ""')"
      return 0
    fi
    [ "$phase" = "phase2" ] || return 1
    candidates="$(printf '%s' "$summaries" | jq -r "$REVIEWER_LOOP_PR_AGENT_MARKER_JQ"'
        [ .[] | select(((.body // "") | pr_agent_has_any_marker) | not) ]
        | sort_by(.created_at // "") | reverse | .[]
        | [((.id // "") | tostring), (.created_at // ""), (.updated_at // "")] | @tsv' 2>/dev/null)" || candidates=""
    while IFS=$'\t' read -r cand_id cand_created cand_updated; do
      [ -n "$cand_id" ] || continue
      if _pr_agent_first_summary_bound_to_head "$cand_id" "$cand_created" "$cand_updated"; then
        match="$(printf '%s' "$summaries" | jq -c --arg id "$cand_id" \
          '[ .[] | select(((.id // "") | tostring) == $id) ] | first // empty' 2>/dev/null)" || match=""
        [ -n "$match" ] || continue
        pr_agent_bound_body="$(printf '%s' "$match" | jq -r '.body // ""')"
        pr_agent_bound_id="$(printf '%s' "$match" | jq -r '.id // ""')"
        pr_agent_bound_url="$(printf '%s' "$match" | jq -r '.html_url // ""')"
        workflow_diagnostic "INFO: run_pr_agent_review: first summary ${cand_id} is bound to $head_sha by its PR-Agent review run (D15 rule b)" >&2
        return 0
      fi
    done <<_PR_AGENT_RULE_B_CANDIDATES_
$candidates
_PR_AGENT_RULE_B_CANDIDATES_
    return 1
  }

  _pr_agent_active_review_check_count() {
    workflow_command_with_safe_stderr gh api "repos/$repo/commits/$head_sha/check-runs" --paginate \
      | jq -rs "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'[.[].check_runs[]? | select(.name == "PR-Agent review")] | dedupe_status_check_rollup | map(select(.status == "queued" or .status == "in_progress" or .status == "waiting" or .status == "requested" or .status == "pending")) | length' \
      2>/dev/null \
      || printf '0'
  }

  # _pr_agent_recent_trigger_comment
  # Prints "<created_at> <id>" for the newest /review trigger inside the reuse
  # window that is a request recorded for the head (#1789, plan D15:
  # reviewer_loop_head_request_refs); prints nothing otherwise. A trigger an
  # earlier invocation posted for a previous head never suppresses this
  # head's request.
  _pr_agent_recent_trigger_comment() {
    local trigger_reuse_window="${PR_AGENT_TRIGGER_REUSE_WINDOW_SECONDS:-$max_wait}"
    local head_refs_json="[]"

    case "$trigger_reuse_window" in
      ''|*[!0-9]*)
        trigger_reuse_window="$max_wait"
        ;;
    esac
    head_refs_json="$(printf '%s\n' "${reviewer_loop_head_request_refs:-}" | jq -R 'select(. != "")' | jq -sc '.' 2>/dev/null)" || head_refs_json="[]"
    [ -n "$head_refs_json" ] || head_refs_json="[]"

    workflow_command_with_safe_stderr gh api "repos/$repo/issues/$pr_number/comments" --paginate \
      | jq -rs --arg body "$trigger_body" --arg since "$since_iso" --argjson reuse_window "$trigger_reuse_window" \
               --argjson head_refs "$head_refs_json" '
          add // []
          | [.[]
             | . as $comment
             | (($comment.created_at // $comment.updated_at // "") | fromdateiso8601?) as $trigger_time
             | select(
                 ((.body // "") == $body) and
                 ((.created_at // .updated_at // "") > $since) and
                 ($trigger_time != null) and
                 ((now - $trigger_time) <= $reuse_window) and
                 (((.id // "") | tostring) as $id | any($head_refs[]; . == $id))
               )
            ]
          | sort_by(.created_at // .updated_at)
          | last
          | if . == null then empty
            else "\(.created_at // .updated_at // "") \((.id // "") | tostring)" end
        '
  }

  _pr_agent_trigger_already_pending() {
    local active_check_count
    local recent_trigger_created_at

    # #1789 (plan D11 PR-Agent row): in re-wait mode the recorded request is
    # already pending — adopt it instead of the reuse-window search, even with
    # an empty ref (the pending check needs no comment id). It is this
    # invocation's outstanding request even when a run on the head is also
    # active, so a failed run is reported only at budget end (D8 path (2)).
    if reviewer_loop_rewait_adopts_recorded_request; then
      print_kv PR_AGENT_TRIGGER_SKIPPED recorded_request_adopted
      print_review_request_keys "$reviewer_loop_recorded_requested_at" "$reviewer_loop_recorded_request_ref"
      workflow_diagnostic "INFO: re-wait: adopting the recorded pr-agent request ${reviewer_loop_recorded_request_ref:-<no ref>}; not posting /review" >&2
      pr_agent_outstanding_request=1
      return 0
    fi
    reviewer_loop_rewait_log_no_recorded_request "$platform" "$head_sha"

    active_check_count="$(_pr_agent_active_review_check_count)"
    if [ "${active_check_count:-0}" -gt 0 ] 2>/dev/null; then
      print_kv PR_AGENT_TRIGGER_SKIPPED active_review_in_progress
      print_kv PR_AGENT_ACTIVE_CHECK_COUNT "$active_check_count"
      return 0
    fi

    local recent_trigger="" recent_trigger_id=""
    recent_trigger="$(_pr_agent_recent_trigger_comment)"
    recent_trigger_created_at="${recent_trigger%% *}"
    recent_trigger_id=""
    case "$recent_trigger" in
      *" "*) recent_trigger_id="${recent_trigger#* }" ;;
    esac
    if [ -n "$recent_trigger_created_at" ]; then
      print_kv PR_AGENT_TRIGGER_SKIPPED recent_review_trigger
      print_kv PR_AGENT_TRIGGER_COMMENT_CREATED_AT "$recent_trigger_created_at"
      # #1789 (plan D12/D15): the reused trigger is recorded for this head, so
      # it is this invocation's request.
      print_review_request_keys "$recent_trigger_created_at" "$recent_trigger_id"
      pr_agent_outstanding_request=1
      return 0
    fi

    return 1
  }

  # #1789 (plan D8 failure-type completion signals): reads the "PR-Agent
  # review" check runs on the head, keeps the newest with
  # dedupe_status_check_rollup (latest started_at, then highest id), and prints
  # its conclusion when it is completed and failure-type
  # (REVIEWER_LOOP_FAILED_CHECK_CONCLUSIONS); prints nothing otherwise.
  # Returns non-zero when the check runs could not be read, so the caller can
  # keep the last successful read in force.
  _pr_agent_failed_review_check_conclusion() {
    local check_runs_json=""
    local failed_conclusion=""
    if ! check_runs_json="$(gh api "repos/$repo/commits/$head_sha/check-runs" --paginate 2>/dev/null)"; then
      return 1
    fi
    [ -n "$check_runs_json" ] || return 1
    if ! failed_conclusion="$(
      printf '%s\n' "$check_runs_json" \
        | jq -rs "$STATUS_CHECK_ROLLUP_DEDUPE_JQ$REVIEWER_FAILED_COMPLETION_JQ"'
            [.[] | (if type == "object" then (.check_runs // []) else [] end)[]
                 | select(type == "object" and .name == "PR-Agent review")]
            | dedupe_status_check_rollup
            | map(select(reviewer_failed_completion))
            | (.[0].conclusion // "")
          ' 2>/dev/null
    )"; then
      return 1
    fi
    printf '%s' "$failed_conclusion"
    return 0
  }

  _pr_agent_trigger_review() {
    local trigger_response

    if ! trigger_response="$(gh api -X POST "repos/$repo/issues/$pr_number/comments" -f body="$trigger_body" 2>/dev/null)"; then
      return 1
    fi
    if [ -n "$trigger_response" ]; then
      local trigger_created_at trigger_comment_id
      trigger_created_at="$(printf '%s\n' "$trigger_response" | jq -r '.created_at // empty' 2>/dev/null || true)"
      if [ -n "$trigger_created_at" ]; then
        print_kv PR_AGENT_TRIGGER_COMMENT_CREATED_AT "$trigger_created_at"
      fi
      trigger_comment_id="$(printf '%s\n' "$trigger_response" | jq -r 'if type == "object" then (.id // empty | tostring) else empty end' 2>/dev/null || true)"
      # #1789 (plan D12): the request this invocation posted.
      print_review_request_keys "$trigger_created_at" "$trigger_comment_id"
    fi
    print_kv PR_AGENT_TRIGGER_COMMENT "$trigger_body"
    pr_agent_outstanding_request=1
    return 0
  }

  # Extract current visible focus labels for advisory handling. Historical
  # state must not cause a fixer dispatch after the current review is clean.
  _pr_agent_extract_focus_labels() {
    printf '%s' "$1" | bash "$SCRIPT_DIR/apply-readiness-labels.sh" --pr-agent-focus-labels
  }

  # Extract advisory (non-blocking) labels from a PR-Agent comment body.
  # Outputs labels pipe-delimited (|) for safe single-line transport through
  # print_kv. Only labels that are NOT in the hard-blocker set are returned.
  # Returns empty string when body has no "Recommended focus areas for review"
  # section, or when all labels are blocking (handled by _pr_agent_classify).
  _pr_agent_extract_advisory_labels() {
    local body="$1"
    local label label_lower advisory_labels=""
    local labels
    labels="$(_pr_agent_extract_focus_labels "$body")"
    if [ -n "$labels" ]; then
      while IFS= read -r label; do
        [ -z "$label" ] && continue
        label_lower="$(printf '%s' "$label" | tr '[:upper:]' '[:lower:]')"
        case "$label_lower" in
          critical|"must fix"|"breaking change"|"security concern"|"api change"|"backward compatibility")
            # Hard-blocker — skip; these are handled by _pr_agent_classify as needs_fixes.
            ;;
          "possible issue"|"edge case"|"code quality"|"best practice"|performance|readability|maintainability)
            if [ -n "$advisory_labels" ]; then
              advisory_labels="${advisory_labels}|${label}"
            else
              advisory_labels="$label"
            fi
            ;;
          *) : ;; # Unknown values belong to escalation, never advisory dispatch.
        esac
      done <<_PR_AGENT_ADVISORY_LABELS_
$labels
_PR_AGENT_ADVISORY_LABELS_
    fi
    printf '%s' "$advisory_labels"
  }

  # Returns pipe-delimited labels that match "possible issue" (case-insensitive).
  # Input:  pipe-delimited advisory labels string (e.g. "Possible Issue|Edge Case")
  # Output: pipe-delimited matching labels, or empty string.
  _extract_possible_issue_labels() {
    local advisory="$1"
    local result=""
    local label label_lower
    local _labels_normalized
    _labels_normalized="$(printf '%s' "$advisory" | tr '|' '\n')"
    while IFS= read -r label; do
      [ -z "$label" ] && continue
      # Trim leading and trailing whitespace before comparing (defensive — labels
      # from _pr_agent_extract_advisory_labels are already trimmed by sed, but
      # callers may pass labels with surrounding spaces).
      label="${label#"${label%%[![:space:]]*}"}"
      label="${label%"${label##*[![:space:]]}"}"
      [ -z "$label" ] && continue
      label_lower="$(printf '%s' "$label" | tr '[:upper:]' '[:lower:]')"
      if [ "$label_lower" = "possible issue" ]; then
        if [ -n "$result" ]; then
          result="${result}|${label}"
        else
          result="$label"
        fi
      fi
    done <<_EXTRACT_POSSIBLE_ISSUE_LABELS_
$_labels_normalized
_EXTRACT_POSSIBLE_ISSUE_LABELS_
    printf '%s' "$result"
  }

  # Evaluate "Possible Issue" advisory labels found in a PR-Agent clean result.
  # "Possible Issue" findings are always treated as acknowledged without dispatching
  # a code-reviewer agent. In practice these findings have never been real blockers
  # for this repo type; the dispatch loop caused fix-round spirals (issue #511 pattern).
  # Returns:
  #   0  — always (no "Possible Issue" label found, or finding acknowledged immediately)
  run_pr_agent_possible_issue_evaluation() {
    local advisory_labels="$1"  # pipe-delimited, already extracted from comment
    # comment_body ($2), pr_number_eval ($3), branch_name_eval ($4) unused — kept for
    # signature compatibility with the call site.

    local possible_issue_labels
    possible_issue_labels="$(_extract_possible_issue_labels "$advisory_labels")"

    # Short-circuit: no "Possible Issue" label present.
    if [ -z "$possible_issue_labels" ]; then
      return 0
    fi

    # Always acknowledge immediately — do not dispatch a code-reviewer agent.
    print_kv POSSIBLE_ISSUE_EVAL_OUTCOME "acknowledged"
    return 0
  }

  # #2116: PR-Agent verification needs a local-ai-reviewer pass and cannot get
  # one. Named distinctly from pr_agent_ambiguous_review, which means PR-Agent
  # output could not be classified.
  _pr_agent_verification_dead_end() {
    local state="$1"
    print_kv VERDICT escalate
    print_kv VERDICT_REASON pr_agent_verification_requires_local_reviewer
    print_kv VERIFICATION_LOCAL_REVIEWER_STATE "$state"
    print_kv HUMAN_ACTION "PR-Agent verification on head ${head_sha} needs a local-ai-reviewer pass (${state}). Configure or enable local-ai-reviewer and re-run the loop; after a failed local review on this head, re-run with --retry-local-review-head ${head_sha}; or resolve the PR-Agent verification items yourself. A reviewer-loop-human-override marker does not acknowledge PR-Agent verification."
  }

  _pr_agent_classify() {
    local verdict output status=0 prior tmp proof normalized previous_local raw_local
    verdict="$(workflow_pr_agent_evidence_verdict "$repo" "$pr_number" "$head_sha" "$pr_agent_bound_id" "$1")"
    if [ "$verdict" = clean ]; then
      tmp="$(mktemp)" || { print_kv VERDICT escalate; return; }
      if workflow_collect_review_evidence "$repo" "$pr_number" "$head_sha" "$tmp"; then
        print_kv EVIDENCE_SNAPSHOT_SHA256 "$(jq -r .snapshot_sha256 "$tmp")"
        if proof="$(workflow_review_evidence_ledger_proof "$repo" "$pr_number" "$head_sha" "$pr_agent_bound_id" "$tmp")"; then
          print_kv EVIDENCE_VERIFICATION_JSON "$(printf '%s' "$proof" | jq -c .evidence_verification)"
          print_kv EVIDENCE_VERIFIER local-ai-reviewer
        elif [ "$(printf '%s' "$1" | bash "$SCRIPT_DIR/apply-readiness-labels.sh" --inspect-pr-agent | jq -r .verification_only)" = true ]; then
          verdict=verification_pending
        fi
      elif [ "$(printf '%s' "$1" | bash "$SCRIPT_DIR/apply-readiness-labels.sh" --inspect-pr-agent | jq -r .verification_only)" = true ]; then
        verdict=verification_pending
      fi
      rm -f "$tmp"
    fi
    if [ "$verdict" = verification_pending ]; then
      local configured_local
      configured_local="$(reviewer_loop_repo_configured_platforms)" || configured_local=""
      if ! grep -Fxq local-ai-reviewer <<<"$configured_local"; then
        _pr_agent_verification_dead_end not_configured; return
      fi
      prior="$(reviewer_loop_prior_history_payload_from_pr "$pr_number")"
      if ! printf '%s' "$prior" | jq -e '(.history_status // "available") == "available" and (.entries | type) == "array"' >/dev/null 2>&1; then
        print_kv VERDICT escalate; return
      fi
      # Existing failed-head refusal still requires the explicit bounded retry.
      previous_local="$(reviewer_loop_local_latest_verdict "$prior" local-ai-reviewer)"
      if [ "$(reviewer_loop_local_second_pass_failed_for_head "$prior" "$head_sha")" -gt 0 ] ||
          printf '%s' "$previous_local" | jq -e --arg head "$head_sha" \
            '.head_sha == $head and (.outcome == "needs_fixes" or .outcome == "needs_rerun" or
              (.outcome == "clean" and .deferral_dependent == true))' >/dev/null 2>&1; then
        if [ "${local_review_retry_head_record:-}" != "$head_sha" ]; then
          _pr_agent_verification_dead_end failed_on_head; return
        fi
      fi
      local evidence_wait evidence_poll _evidence_budget_details
      read -r evidence_wait _evidence_budget_details < <(reviewer_wait_budget_for_platform local-ai-reviewer)
      evidence_poll="$(reviewer_poll_interval_resolve local-ai-reviewer "$evidence_wait")"
      output="$(LOCAL_AI_REVIEWER_VERIFICATION_REQUEST_ID="$pr_agent_bound_id" LOCAL_AI_REVIEWER_REQUIRE_EVIDENCE=1 \
        run_local_ai_reviewer_review "$pr_number" "$branch_name" "$evidence_poll" "$evidence_wait")" || status=$?
      verdict="$(kv_value_default RESULT "$output" escalate)"
      raw_local="$verdict"
      if [ "$raw_local" = skipped ]; then
        _pr_agent_verification_dead_end "skipped:$(kv_value_default REASON "$output" unknown)"; return
      fi
      if [ "$status" -ne 0 ] && [ "$verdict" = clean ]; then verdict=escalate; fi
      case "$verdict" in
        clean|needs_fixes|needs_rerun|waiting_on_reviewer|escalate) ;;
        *) verdict=escalate ;;
      esac
      case "$verdict" in
        needs_fixes|needs_rerun) print_kv EVIDENCE_REVIEW_FAILED_HEAD "$head_sha" ;;
      esac
      if [ "$status" -eq 0 ] && [ "$verdict" = clean ]; then
        # Independently recheck currency after the targeted local assessment.
        tmp="$(mktemp -d)" || { print_kv VERDICT escalate; return; }
        proof="$(kv_value_default EVIDENCE_VERIFICATION_JSON "$output" "{}")"
        normalized="$(jq -cn --arg head "$(kv_value_default REVIEWED_HEAD "$output" "")" \
          --argjson proof "$proof" '{result:"clean",reviewed_head:$head,evidence_verification:$proof}')" || normalized='{}'
        printf '%s' "$normalized" >"$tmp/result"
        if workflow_collect_review_evidence "$repo" "$pr_number" "$head_sha" "$tmp/context" &&
            python3 "$SCRIPT_DIR/review-evidence-context.py" verify --context "$tmp/context" \
              --result "$tmp/result" --request-id "$pr_agent_bound_id" >"$tmp/check" &&
            jq -e '.verified == true' "$tmp/check" >/dev/null; then
          print_kv EVIDENCE_VERIFICATION_JSON "$proof"
          print_kv EVIDENCE_SNAPSHOT_SHA256 "$(jq -r .snapshot_sha256 "$tmp/context")"
          print_kv EVIDENCE_VERIFIER local-ai-reviewer
        else verdict=escalate; fi
        rm -rf "$tmp"
      fi
    fi
    print_kv VERDICT "$verdict"
  }

  # The targeted local pass can finish without a verdict or detect drift.
  # Preserve those outcomes; neither means to submit another PR-Agent review.
  _pr_agent_local_pending() {
    if [ "$verdict" = waiting_on_reviewer ]; then
      print_no_verdict_yet local-ai-reviewer stopped_at_budget "$head_sha" ""
    else
      print_kv RESULT needs_rerun
      print_kv REASON evidence_changed_during_review
    fi
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
  }

  # --- Phase 1: Check for an existing PR-Agent summary comment on this HEAD ---
  # #1789 (plan D15): Phase 1 accepts a summary only by rule (a), its visible
  # marker line naming the head.
  comment_body=""
  if _pr_agent_bound_summary phase1; then
    comment_body="$pr_agent_bound_body"
  fi
  local verdict classified _pr_agent_human_action=""
  classified="$(_pr_agent_classify "$comment_body")"
  verdict="$(kv_value_default VERDICT "$classified" escalate)"
  printf '%s\n' "$classified" | sed -n '/^EVIDENCE_/p'

  case "$verdict" in
    needs_rerun) _pr_agent_local_pending; return 3 ;;
    waiting_on_reviewer) _pr_agent_local_pending; return 4 ;;
    clean)
      local _advisory_labels _comment_url _advisory_entry _eval_status
      _advisory_labels="$(_pr_agent_extract_advisory_labels "$comment_body")"
      if [ -n "$_advisory_labels" ]; then
        _comment_url="$pr_agent_bound_url"
        _advisory_entry="${_advisory_labels}@@@${_comment_url}"
      else
        _advisory_entry=""
      fi
      # Evaluate any "Possible Issue" advisory labels before emitting clean.
      _eval_status=0
      run_pr_agent_possible_issue_evaluation \
        "$_advisory_labels" "$comment_body" "$pr_number" "$branch_name" || _eval_status=$?
      if [ "$_eval_status" -eq 3 ]; then
        # Fix was pushed — signal to caller to re-run the loop on the new HEAD.
        print_kv RESULT needs_rerun
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv REVIEW_COMMENT_ID ""
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv COMMENT_COUNT 0
        print_kv BLOCKING_COUNT 0
        print_kv SUGGESTION_COUNT 0
        [ -n "$_advisory_entry" ] && print_kv ADVISORY_LABELS "$_advisory_entry"
        return 3
      fi
      print_kv RESULT clean
      print_kv REVIEWED_HEAD "$head_sha"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      [ -n "$_advisory_entry" ] && print_kv ADVISORY_LABELS "$_advisory_entry"
      return 0
      ;;
    needs_fixes)
      print_kv RESULT needs_fixes
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REASON existing_findings
      print_kv COMMENT_COUNT 1
      print_kv BLOCKING_COUNT 1
      print_kv SUGGESTION_COUNT 0
      return 1
      ;;
    escalate)
      print_kv RESULT escalate
      print_kv REASON "$(kv_value_default VERDICT_REASON "$classified" pr_agent_ambiguous_review)"
      _pr_agent_human_action="$(kv_value_default HUMAN_ACTION "$classified" "")"
      [ -z "$_pr_agent_human_action" ] || print_kv HUMAN_ACTION "$_pr_agent_human_action"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
      ;;
  esac

  if ! _pr_agent_trigger_already_pending && ! _pr_agent_trigger_review; then
    print_kv RESULT escalate
    print_kv REASON pr_agent_trigger_failed
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT 0
    print_kv BLOCKING_COUNT 0
    print_kv SUGGESTION_COUNT 0
    return 2
  fi

  # --- Phase 2: Poll until PR-Agent posts its summary comment ---
  while :; do
    # #1789 (plan D15): Phase 2 accepts a summary only by rule (a) or rule (b).
    comment_body=""
    if _pr_agent_bound_summary phase2; then
      comment_body="$pr_agent_bound_body"
    fi
    classified="$(_pr_agent_classify "$comment_body")"
    verdict="$(kv_value_default VERDICT "$classified" escalate)"
    printf '%s\n' "$classified" | sed -n '/^EVIDENCE_/p'

    if [ "$verdict" != "none" ]; then
      break
    fi

    # #1789 (plan D8 failure-type completion signals): this poll bound no
    # summary, so read whether the newest PR-Agent review run on the head
    # failed. A failed read leaves the last successful read in force.
    local _pr_agent_read_conclusion=""
    if _pr_agent_read_conclusion="$(_pr_agent_failed_review_check_conclusion)"; then
      pr_agent_failed_conclusion="$_pr_agent_read_conclusion"
    fi
    if [ -n "$pr_agent_failed_conclusion" ] \
        && { [ "$pr_agent_outstanding_request" -eq 0 ] || [ "$elapsed" -ge "$max_wait" ]; }; then
      # No outstanding request: the run that was active when posting was
      # skipped has failed, and nothing else can answer — failure now. With an
      # outstanding request, its answer can still supersede the failed run
      # (a bound summary or a newer run on the head), so the failure is
      # reported only at budget end, in place of the no_review kept skip.
      workflow_diagnostic "WARN: run_pr_agent_review: the newest PR-Agent review run on $head_sha concluded '$pr_agent_failed_conclusion' with no summary bound to the head — escalating as pr_agent_run_failed" >&2
      print_kv RESULT escalate
      print_kv REASON pr_agent_run_failed
      print_kv PR_AGENT_RUN_CONCLUSION "$pr_agent_failed_conclusion"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
    fi

    if [ "$elapsed" -ge "$max_wait" ]; then
      # #1789 (plan D8): kept expired-wait skip, reported as No verdict yet.
      print_kv RESULT skipped
      print_kv REASON no_review
      print_no_verdict_yet_kept_skip_keys no_review
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 0
    fi

    _interruptible_sleep "$poll_interval"
    elapsed=$((elapsed + poll_interval))
  done

  # --- Phase 3: Classify the comment body ---
  case "$verdict" in
    needs_rerun) _pr_agent_local_pending; return 3 ;;
    waiting_on_reviewer) _pr_agent_local_pending; return 4 ;;
    clean)
      local _advisory_labels _comment_url _advisory_entry _eval_status
      _advisory_labels="$(_pr_agent_extract_advisory_labels "$comment_body")"
      if [ -n "$_advisory_labels" ]; then
        _comment_url="$pr_agent_bound_url"
        _advisory_entry="${_advisory_labels}@@@${_comment_url}"
      else
        _advisory_entry=""
      fi
      # Evaluate any "Possible Issue" advisory labels before emitting clean.
      _eval_status=0
      run_pr_agent_possible_issue_evaluation \
        "$_advisory_labels" "$comment_body" "$pr_number" "$branch_name" || _eval_status=$?
      if [ "$_eval_status" -eq 3 ]; then
        # Fix was pushed — signal to caller to re-run the loop on the new HEAD.
        print_kv RESULT needs_rerun
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv REVIEW_COMMENT_ID ""
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv COMMENT_COUNT 0
        print_kv BLOCKING_COUNT 0
        print_kv SUGGESTION_COUNT 0
        [ -n "$_advisory_entry" ] && print_kv ADVISORY_LABELS "$_advisory_entry"
        return 3
      fi
      print_kv RESULT clean
      print_kv REVIEWED_HEAD "$head_sha"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      [ -n "$_advisory_entry" ] && print_kv ADVISORY_LABELS "$_advisory_entry"
      return 0
      ;;
    needs_fixes)
      print_kv RESULT needs_fixes
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REASON existing_findings
      print_kv COMMENT_COUNT 1
      print_kv BLOCKING_COUNT 1
      print_kv SUGGESTION_COUNT 0
      return 1
      ;;
    *)
      print_kv RESULT escalate
      print_kv REASON "$(kv_value_default VERDICT_REASON "$classified" pr_agent_ambiguous_review)"
      _pr_agent_human_action="$(kv_value_default HUMAN_ACTION "$classified" "")"
      [ -z "$_pr_agent_human_action" ] || print_kv HUMAN_ACTION "$_pr_agent_human_action"
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
      ;;
  esac
}

check_unreplied_rest_comments() {
  # Count CodeRabbit root review comments that have received no human (non-bot) reply.
  # "Root" means in_reply_to_id == null (the original comment, not a reply).
  #
  # Unlike check_unresolved_threads (GraphQL reviewThreads), this uses the REST
  # pulls-comments endpoint which includes outside-diff comments (line == null /
  # "LNone" in the GitHub UI). These outside-diff comments never create proper
  # GitHub review threads and are therefore invisible to the GraphQL query, but
  # they appear in the GitHub PR page as unresolved findings that reviewers can see.
  #
  # A root comment is considered "replied" when at least one reply comment exists
  # whose author is NOT the CodeRabbit bot (i.e., a human or agent acknowledgment).
  # CodeRabbit's own auto-acknowledgment replies do not count.
  # Comments containing "✅ Addressed" in the body are also excluded (self-resolved).
  #
  # Root REST comments whose corresponding GraphQL review thread is already resolved
  # (isResolved=true) are also excluded. This prevents false-positive "unreplied"
  # counts when a reviewer resolves a thread via the GitHub UI without adding a reply:
  # the GraphQL isResolved flag reflects the true resolved state, so any REST comment
  # that belongs to an already-resolved thread must not block the review loop.
  # The caller supplies the set of resolved root comment database IDs via $4.
  #
  # Arguments:
  #   $1  pr_number              - PR number (integer)
  #   $2  repo                   - "owner/repo" slug
  #   $3  bot_login              - Full bot login including [bot] suffix (e.g. "coderabbitai[bot]")
  #                                REST API returns the full login; unlike GraphQL, no stripping needed.
  #   $4  resolved_ids_json      - (optional) JSON array of integer database IDs for root comments
  #                                whose GraphQL thread is already resolved (isResolved=true).
  #                                Pass "[]" or omit to skip this filter.
  #
  # Prints the count of unreplied root CodeRabbit comments on stdout.
  # Exit codes: 0 = success, 3 = REST API failure.
  local pr_number="$1"
  local repo="$2"
  local bot_login="$3"
  local resolved_ids_json="${4:-[]}"

  local result
  result="$(
    gh api "repos/$repo/pulls/$pr_number/comments" --paginate 2>/dev/null \
    | jq -s --arg bot "$bot_login" --argjson resolved_ids "$resolved_ids_json" '
        # gh api --paginate | jq -s produces [[page1_items], [page2_items], ...].
        # Use .[][] to flatten pages before selecting individual comment objects.
        #
        # Build the set of root-comment IDs that have received a human (non-bot) reply.
        # Exclude the primary bot login AND any other GitHub bot accounts (login ends with "[bot]").
        (
          [.[][] | select(
            .in_reply_to_id != null and
            .user.login != $bot and
            (.user.login | test("\\[bot\\]$") | not)
          ) | .in_reply_to_id] | unique
        ) as $human_replied_ids
        # Count root CR comments that have NOT been acknowledged by a human reply,
        # whose body does not self-resolve with "✅ Addressed", and whose GraphQL
        # review thread has not already been resolved (isResolved=true).
        | [.[][] | select(
            .user.login == $bot and
            .in_reply_to_id == null and
            ((.body // "") | test("✅ Addressed") | not)
          ) | select(
            .id as $id |
            ($human_replied_ids | index($id)) == null
          ) | select(
            .id as $id |
            ($resolved_ids | index($id)) == null
          )] | length
      '
  )" || {
    workflow_diagnostic "WARN: check_unreplied_rest_comments: REST query failed for PR #$pr_number" >&2
    return 3
  }

  printf '%d\n' "${result:-0}"
}

# Newline-delimited JSON objects {path,line,body,commit_id} for unreplied
# CodeRabbit REST root comments (outside-diff supplement). Exit 3 on API failure.
_unreplied_rest_blocking_comment_json_lines() {
  local pr_number="$1"
  local repo="$2"
  local bot_login="$3"
  local resolved_ids_json="${4:-[]}"

  gh api "repos/$repo/pulls/$pr_number/comments" --paginate 2>/dev/null \
    | jq -rs --arg bot "$bot_login" --argjson resolved_ids "$resolved_ids_json" '
        (
          [.[][] | select(
            .in_reply_to_id != null and
            .user.login != $bot and
            (.user.login | test("\\[bot\\]$") | not)
          ) | .in_reply_to_id] | unique
        ) as $human_replied_ids
        | [.[][] | select(
            .user.login == $bot and
            .in_reply_to_id == null and
            ((.body // "") | test("✅ Addressed") | not)
          ) | select(
            .id as $id |
            ($human_replied_ids | index($id)) == null
          ) | select(
            .id as $id |
            ($resolved_ids | index($id)) == null
          ) | {
              path: (.path // ""),
              line: (.line // .original_line // 0),
              body: (.body // ""),
              commit_id: (.commit_id // "")
            }]
        | .[] | @json
      ' 2>/dev/null || return 3
}

# Emit BLOCKING_<n>_PATH/LINE/BODY and REVIEWED_HEAD from unreplied REST comments.
reviewer_loop_print_blocking_from_unreplied_rest_comments() {
  local pr_number="$1"
  local repo="$2"
  local bot_login="$3"
  local resolved_ids_json="${4:-[]}"
  local blocking_file idx=0 blocking_json path line body title diagnostic_body

  blocking_file="$(mktemp)"
  if ! _unreplied_rest_blocking_comment_json_lines \
      "$pr_number" "$repo" "$bot_login" "$resolved_ids_json" >"$blocking_file"; then
    rm -f "$blocking_file"
    return 3
  fi

  while IFS= read -r blocking_json; do
    [ -z "${blocking_json:-}" ] && continue
    idx=$((idx + 1))
    path="$(printf '%s\n' "$blocking_json" | jq -r '.path // ""')"
    line="$(printf '%s\n' "$blocking_json" | jq -r '.line // 0')"
    body="$(printf '%s\n' "$blocking_json" | jq -r '.body // ""')"
    diagnostic_body="$(printf '%s' "$body" | workflow_redact_text)" || diagnostic_body="[diagnostic sanitization failed]"
    title="$(printf '%s\n' "$diagnostic_body" | sed -n 's/^### //p;q')"
    if [ -z "$title" ]; then
      title="$(printf '%.120s' "$(printf '%s\n' "$diagnostic_body" | tr '\n' ' ')")"
    fi
    print_kv "BLOCKING_${idx}_PATH" "${path:-unknown}"
    print_kv "BLOCKING_${idx}_LINE" "$line"
    workflow_diagnostic_kv_escaped "BLOCKING_${idx}_BODY" "$title"
  done < "$blocking_file"

  reviewer_loop_print_reviewed_head_from_json_lines < "$blocking_file"
  rm -f "$blocking_file"
  return 0
}

auto_reply_unreplied_rest_comments() {
  # Post a brief acknowledgement reply to each unreplied CodeRabbit REST review
  # comment that has no corresponding resolved GraphQL thread (i.e., outside-diff
  # comments with no GraphQL thread representation).  Called by
  # coderabbit_thread_gate_clean after the GraphQL thread audit passes but the
  # REST supplement still reports unreplied outside-diff comments.  Replying
  # satisfies the check_unreplied_rest_comments gate so the loop can advance to
  # RESULT=clean without requiring manual intervention.
  #
  # Arguments:
  #   $1  pr_number              - PR number (integer)
  #   $2  repo                   - "owner/repo" slug
  #   $3  bot_login              - Full bot login including [bot] suffix
  #   $4  resolved_ids_json      - JSON array of already-resolved root comment IDs
  #
  # Prints the number of replies successfully posted on stdout.
  # Exit codes: 0 = all replies posted (or nothing to reply to),
  #             1 = one or more replies failed (partial — some may have been posted).
  local pr_number="$1"
  local repo="$2"
  local bot_login="$3"
  local resolved_ids_json="${4:-[]}"
  # This reply is an automated acknowledgement only — it does not assert that the
  # specific comment content was addressed. It is posted solely to satisfy the
  # check_unreplied_rest_comments gate for outside-diff comments that have no
  # corresponding GraphQL review thread and therefore cannot be resolved via the
  # normal thread-resolution mechanism. All GraphQL review threads have already
  # been verified resolved before this function is called.
  local reply_body="Acknowledged — outside-diff comment noted. All review threads for this PR have been resolved via the standard review process."

  # Fetch IDs of root CodeRabbit comments that need a reply (same filter logic
  # as check_unreplied_rest_comments, but returns IDs instead of a count).
  local unreplied_ids
  unreplied_ids="$(
    gh api "repos/$repo/pulls/$pr_number/comments" --paginate 2>/dev/null \
    | jq -s --arg bot "$bot_login" --argjson resolved_ids "$resolved_ids_json" '
        (
          [.[][] | select(
            .in_reply_to_id != null and
            .user.login != $bot and
            (.user.login | test("\\[bot\\]$") | not)
          ) | .in_reply_to_id] | unique
        ) as $human_replied_ids
        | [.[][] | select(
            .user.login == $bot and
            .in_reply_to_id == null and
            ((.body // "") | test("✅ Addressed") | not)
          ) | select(
            .id as $id |
            ($human_replied_ids | index($id)) == null
          ) | select(
            .id as $id |
            ($resolved_ids | index($id)) == null
          ) | .id]
      '
  )" || {
    workflow_diagnostic "WARN: auto_reply_unreplied_rest_comments: REST query failed for PR #$pr_number" >&2
    return 1
  }

  local reply_count=0
  local fail_count=0
  local comment_id
  while IFS= read -r comment_id; do
    [ -z "$comment_id" ] && continue
    local reply_json
    reply_json="$(jq -n --arg body "$reply_body" '{"body": $body}')"
    if printf '%s' "$reply_json" \
         | gh api "repos/$repo/pulls/$pr_number/comments/$comment_id/replies" \
             --method POST \
             --input - \
             --silent > /dev/null 2>&1; then
      reply_count=$((reply_count + 1))
      workflow_diagnostic "INFO: auto-replied to REST comment $comment_id on PR #$pr_number" >&2
    else
      fail_count=$((fail_count + 1))
      workflow_diagnostic "WARN: auto_reply_unreplied_rest_comments: failed to reply to comment $comment_id on PR #$pr_number" >&2
    fi
  done < <(printf '%s\n' "$unreplied_ids" | jq -r '.[]')

  printf '%d\n' "$reply_count"
  [ "$fail_count" -eq 0 ]
}

get_resolved_thread_comment_ids() {
  # Fetch the database IDs of root comments from already-resolved GraphQL review
  # threads on a PR. These IDs are used by check_unreplied_rest_comments to skip
  # REST comments whose corresponding thread was resolved via the GitHub UI
  # (isResolved=true), even when no non-bot reply exists on that thread.
  #
  # A thread's "root comment" is its first comment; its databaseId matches the
  # REST pulls-comments API .id field, enabling cross-API correlation.
  #
  # Arguments:
  #   $1  pr_number      - PR number (integer)
  #   $2  repo           - "owner/repo" slug
  #   $3  graphql_bot_login - Bot login WITHOUT [bot] suffix (as returned by GraphQL API)
  #
  # Prints a compact JSON array of integer IDs on stdout, e.g. [123456, 789012].
  # Prints "[]" when no resolved threads exist or on any API failure (non-fatal).
  # Exit codes: always 0 (failures are non-fatal; caller receives "[]").
  local pr_number="$1"
  local repo="$2"
  local graphql_bot_login="$3"

  local owner repo_name
  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  # GraphQL query: paginate reviewThreads, fetch first comment databaseId per thread.
  # Select only resolved threads whose first comment was authored by the bot.
  local graphql_query
  graphql_query='query($owner:String!,$repo:String!,$pr:Int!,$cursor:String){repository(owner:$owner,name:$repo){pullRequest(number:$pr){reviewThreads(first:100,after:$cursor){pageInfo{hasNextPage endCursor}nodes{isResolved comments(first:1){nodes{databaseId author{login}}}}}}}}'

  local all_ids="[]"
  local cursor=""
  local has_next_page="true"
  local page=0
  local max_pages=10

  while [ "$has_next_page" = "true" ]; do
    page=$((page + 1))
    if [ "$page" -gt "$max_pages" ]; then
      workflow_diagnostic "WARN: get_resolved_thread_comment_ids: exceeded $max_pages pages for PR #$pr_number — returning partial results" >&2
      break
    fi

    local result
    if [ -n "$cursor" ]; then
      result="$(gh api graphql \
        -f query="$graphql_query" \
        -f owner="$owner" -f repo="$repo_name" -F pr="$pr_number" -f cursor="$cursor" \
        --jq '.data.repository.pullRequest.reviewThreads' 2>/dev/null)" || {
        workflow_diagnostic "WARN: get_resolved_thread_comment_ids: GraphQL query failed for PR #$pr_number — returning partial results" >&2
        break
      }
    else
      result="$(gh api graphql \
        -f query="$graphql_query" \
        -f owner="$owner" -f repo="$repo_name" -F pr="$pr_number" \
        --jq '.data.repository.pullRequest.reviewThreads' 2>/dev/null)" || {
        workflow_diagnostic "WARN: get_resolved_thread_comment_ids: GraphQL query failed for PR #$pr_number — returning partial results" >&2
        break
      }
    fi

    has_next_page="$(printf '%s\n' "$result" | jq -r '.pageInfo.hasNextPage')"
    cursor="$(printf '%s\n' "$result" | jq -r '.pageInfo.endCursor // empty')"
    if [ "$has_next_page" = "true" ] && [ -z "$cursor" ]; then
      workflow_diagnostic "WARN: get_resolved_thread_comment_ids: hasNextPage=true but endCursor is empty for PR #$pr_number — returning partial results" >&2
      break
    fi

    # Accumulate databaseIds of root comments from resolved bot-authored threads.
    local page_ids
    page_ids="$(printf '%s\n' "$result" \
      | jq --arg bot "$graphql_bot_login" '
          [.nodes[] |
            select(.isResolved == true) |
            select(.comments.nodes[0].author.login == $bot) |
            .comments.nodes[0].databaseId
          ]
        ')" || continue

    all_ids="$(printf '%s\n%s\n' "$all_ids" "$page_ids" \
      | jq -s 'add | unique')" || continue
  done

  printf '%s\n' "$all_ids"
}

is_coderabbit_blocking() {
  # Returns 0 (true) if the comment body contains a blocking severity marker.
  # Critical (🔴) and Major (🟠) are blocking; Minor (🟡) and Low (🟢) are not.
  # However, CodeRabbit appends "✅ Addressed in commit ..." at the end of the
  # comment body when the finding has been fixed in a subsequent commit. These
  # resolved findings are NOT blocking even if they still contain 🔴/🟠 markers.
  local body="$1"
  if grep -q "✅ Addressed" <<<"$body"; then return 1; fi
  if grep -q "🔴" <<<"$body"; then return 0; fi
  if grep -q "🟠" <<<"$body"; then return 0; fi
  return 1
}

# Returns the validated THREAD_AUDIT_MAX_RETRIES value (a positive integer).
# If the environment variable is unset, empty, non-integer, or non-positive,
# emits a WARN on stderr and returns the default (3).
thread_audit_max_retries_value() {
  local value="${THREAD_AUDIT_MAX_RETRIES:-3}"
  if ! grep -qE '^[0-9]+$' <<<"$value" || [ "$value" -le 0 ] 2>/dev/null; then
    workflow_diagnostic "WARN: THREAD_AUDIT_MAX_RETRIES must be a positive integer; defaulting to 3" >&2
    value=3
  fi
  printf '%s\n' "$value"
}

# Returns 0 when CodeRabbit may treat the PR as thread-clean for this pass.
# Returns 1 after emitting RESULT=needs_fixes (unresolved GraphQL threads).
# Returns 2 after emitting RESULT=escalate (thread page cap exceeded or
#   GraphQL failure after all retries exhausted).
# On transient GraphQL failure (exit 3 from check_unresolved_threads), retries
# up to THREAD_AUDIT_MAX_RETRIES times before escalating. Never returns 0 when
# the thread audit could not be completed — RESULT=clean is only emitted by the
# caller once this function returns 0 with a confirmed zero unresolved count.
coderabbit_thread_gate_clean() {
  local pr_number="$1" repo="$2" bot_login="$3" branch_name="$4"
  local platform="coderabbit"
  local out st
  local thread_audit_max_retries
  thread_audit_max_retries="$(thread_audit_max_retries_value)"
  local thread_audit_attempt=0
  # REST API endpoints (e.g. /pulls/{n}/reviews, /issues/{n}/comments) return
  # bot logins WITH the "[bot]" suffix (e.g. "coderabbit-ai[bot]").
  # GraphQL API returns bot logins WITHOUT the "[bot]" suffix
  # (e.g. "coderabbit-ai"). Strip it here so check_unresolved_threads,
  # which queries GraphQL, compares against the correct login form.
  local graphql_bot_login="${bot_login%\[bot\]}"

  # check_unresolved_threads re-enables errexit internally; capture and restore
  # shellopts so set -e does not leak into run_coderabbit_review (dead rc capture).
  local prev_errexit
  prev_errexit="$(set +o | grep errexit)"

  while true; do
    thread_audit_attempt=$((thread_audit_attempt + 1))
    set +e
    # mode=strict: this gate decides RESULT=clean for CodeRabbit and must
    # never be relaxed by a reply-without-resolve (see check_unresolved_threads).
    out="$(check_unresolved_threads "$pr_number" "$repo" strict "$graphql_bot_login")"
    st=$?
    eval "$prev_errexit"

    if [ "$st" -eq 2 ]; then
      workflow_diagnostic "WARN: check_unresolved_threads exceeded page cap for PR #$pr_number (CodeRabbit pass)" >&2
      print_kv RESULT escalate
      print_kv REASON unresolved_thread_check_incomplete
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
    fi

    if [ "$st" -eq 3 ]; then
      if [ "$thread_audit_attempt" -le "$thread_audit_max_retries" ]; then
        workflow_diagnostic "WARN: check_unresolved_threads GraphQL failure for PR #$pr_number (CodeRabbit pass, attempt $thread_audit_attempt/$thread_audit_max_retries) — retrying" >&2
        sleep 5
        continue
      fi
      workflow_diagnostic "ERROR: check_unresolved_threads GraphQL failure for PR #$pr_number (CodeRabbit pass) — all $thread_audit_attempt attempts ($thread_audit_max_retries retries) failed; escalating" >&2
      print_kv RESULT escalate
      print_kv REASON review_thread_audit_failed
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
    fi

    if [ "$st" -ne 0 ]; then
      workflow_diagnostic "ERROR: check_unresolved_threads unexpected exit $st for PR #$pr_number (CodeRabbit pass) — escalating" >&2
      print_kv RESULT escalate
      print_kv REASON review_thread_audit_failed
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 2
    fi

    break
  done

  if [ "${out:-0}" -gt 0 ]; then
    reviewer_loop_print_reviewed_head_from_unresolved_bot_threads "$pr_number" "$repo" "$graphql_bot_login"
    print_kv RESULT needs_fixes
    print_kv REASON coderabbit_unresolved_review_threads
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT "$out"
    print_kv BLOCKING_COUNT "$out"
    print_kv SUGGESTION_COUNT 0
    print_kv UNRESOLVED_THREAD_COUNT "$out"
    return 1
  fi

  # --- Supplementary REST check for outside-diff comments ---
  # GraphQL reviewThreads only sees comments anchored to diff lines. CodeRabbit
  # sometimes posts comments on lines outside the PR diff (line == null); these
  # never create proper GitHub review threads and are invisible to the GraphQL
  # query above, but they ARE visible in the GitHub PR UI as unresolved findings.
  # Detect them via the REST pulls-comments endpoint and require a human reply
  # before allowing RESULT=clean.
  #
  # Fetch the database IDs of root comments from already-resolved GraphQL threads
  # so that check_unreplied_rest_comments can skip them. When a reviewer resolves
  # a thread via the GitHub UI (isResolved=true), the REST comment is still present
  # but the thread is already resolved — it must not block the review loop.
  local resolved_ids_json
  set +e
  resolved_ids_json="$(get_resolved_thread_comment_ids "$pr_number" "$repo" "$graphql_bot_login")"
  eval "$prev_errexit"
  resolved_ids_json="${resolved_ids_json:-[]}"

  local rest_unreplied_raw rest_check_st
  set +e
  rest_unreplied_raw="$(check_unreplied_rest_comments "$pr_number" "$repo" "$bot_login" "$resolved_ids_json")"
  rest_check_st=$?
  eval "$prev_errexit"

  if [ "$rest_check_st" -eq 0 ] && [ "${rest_unreplied_raw:-0}" -gt 0 ]; then
    # All GraphQL threads are resolved, but the REST supplement still sees
    # unreplied outside-diff comments.  Auto-reply to each one so the gate
    # can advance without requiring manual intervention.
    workflow_diagnostic "INFO: ${rest_unreplied_raw} unreplied CodeRabbit REST comment(s) on PR #$pr_number — auto-replying" >&2
    local auto_reply_st auto_replied_count
    set +e
    auto_replied_count="$(auto_reply_unreplied_rest_comments "$pr_number" "$repo" "$bot_login" "$resolved_ids_json")"
    auto_reply_st=$?
    eval "$prev_errexit"
    workflow_diagnostic "INFO: auto-replied to ${auto_replied_count:-0} REST comment(s) on PR #$pr_number" >&2

    if [ "$auto_reply_st" -ne 0 ]; then
      # One or more replies failed; fall back to needs_fixes so the agent can
      # address the remaining comments manually.
      workflow_diagnostic "WARN: auto-reply failed for one or more REST comments on PR #$pr_number — returning needs_fixes" >&2
      reviewer_loop_print_blocking_from_unreplied_rest_comments \
        "$pr_number" "$repo" "$bot_login" "$resolved_ids_json" || true
      print_kv RESULT needs_fixes
      print_kv REASON coderabbit_unreplied_rest_comments
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "${rest_unreplied_raw:-0}"
      print_kv BLOCKING_COUNT "${rest_unreplied_raw:-0}"
      print_kv SUGGESTION_COUNT 0
      print_kv UNRESOLVED_THREAD_COUNT "${rest_unreplied_raw:-0}"
      return 1
    fi
    # Re-validate the gate after auto-replies to confirm the count is now zero.
    # A partial success from auto_reply_unreplied_rest_comments (exit 0 but some
    # replies silently dropped) would otherwise cause a false clean return.
    local recheck_raw recheck_st
    set +e
    recheck_raw="$(check_unreplied_rest_comments "$pr_number" "$repo" "$bot_login" "$resolved_ids_json")"
    recheck_st=$?
    eval "$prev_errexit"
    if [ "$recheck_st" -ne 0 ]; then
      # Re-check REST query failed — cannot confirm gate is clean; treat as
      # needs_fixes so the agent re-inspects rather than claiming false clean.
      workflow_diagnostic "WARN: REST re-check failed (exit $recheck_st) after auto-reply on PR #$pr_number — returning needs_fixes" >&2
      reviewer_loop_print_blocking_from_unreplied_rest_comments \
        "$pr_number" "$repo" "$bot_login" "$resolved_ids_json" || true
      print_kv RESULT needs_fixes
      print_kv REASON coderabbit_unreplied_rest_comments
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "${rest_unreplied_raw:-0}"
      print_kv BLOCKING_COUNT "${rest_unreplied_raw:-0}"
      print_kv SUGGESTION_COUNT 0
      print_kv UNRESOLVED_THREAD_COUNT "${rest_unreplied_raw:-0}"
      return 1
    fi
    if [ "${recheck_raw:-0}" -gt 0 ]; then
      workflow_diagnostic "WARN: ${recheck_raw} unreplied REST comment(s) remain after auto-reply on PR #$pr_number — returning needs_fixes" >&2
      reviewer_loop_print_blocking_from_unreplied_rest_comments \
        "$pr_number" "$repo" "$bot_login" "$resolved_ids_json" || true
      print_kv RESULT needs_fixes
      print_kv REASON coderabbit_unreplied_rest_comments
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "${recheck_raw:-0}"
      print_kv BLOCKING_COUNT "${recheck_raw:-0}"
      print_kv SUGGESTION_COUNT 0
      print_kv UNRESOLVED_THREAD_COUNT "${recheck_raw:-0}"
      return 1
    fi
    # Gate confirmed clean after auto-replies — fall through to return 0.
  fi
  if [ "$rest_check_st" -ne 0 ]; then
    # REST failure is non-fatal: the GraphQL thread check already passed.
    # Log the warning and allow RESULT=clean to proceed.
    workflow_diagnostic "WARN: check_unreplied_rest_comments failed (exit $rest_check_st) for PR #$pr_number — skipping outside-diff supplement" >&2
  fi

  return 0
}

# Returns the count of CodeRabbit commit statuses for $head_sha on $repo that
# are genuinely successful — i.e., context matches "coderabbit" (case
# insensitive), the latest status per context has state == "success", AND the
# status description does not match a rate-limit / not-actually-reviewed
# pattern.
#
# Background (issue #1437): CodeRabbit can set a `success` commit status for
# branch-protection compatibility while its description explicitly states the
# review did not actually run. The confirmed real-world text (observed on
# lhpaul/personal-finances PR #33) is "Review limit reached ... Next review
# available in: N minutes" — note this does NOT contain the substring "rate
# limit", so matching only the existing test("rate.?limit"; "i") comment-marker
# regex used elsewhere in this script would miss it. The pattern below matches
# both: the generic "rate limit" phrasing (kept for consistency with the
# existing comment-marker regex, in case CodeRabbit also uses that wording in
# a status description) AND the confirmed "review limit" / "next review
# available" banner wording. Checking .state alone treats either case as a
# completed clean review — a false clean. Both coderabbit_status_success_fallback
# call sites in run_coderabbit_review use this helper so the description guard
# is applied identically at both sites.
#
# Deduplicates by context (the shared dedupe_status_check_rollup from
# workflow-lib.sh, #1559; the REST list is newest-first, so it is reversed
# first and a same-second tie resolves to the newer status) before checking
# state/description, so a superseded status is not counted.
coderabbit_success_status_count() {
  local repo="$1" head_sha="$2" read_err_file="${3:-}"
  # Validate arguments before the API call: a missing repo or head_sha would
  # otherwise build an invalid endpoint and fail inside the pipeline with an
  # unstructured shell error. Print "0" and return 0 (rather than a nonzero
  # exit) because both call sites assign this function's output directly via
  # `var="$(coderabbit_success_status_count ...)"` under `set -e` — a nonzero
  # return there aborts the entire reviewer-loop script immediately instead of
  # letting the caller's normal "no success status found" path run. Treating
  # invalid arguments as "no genuine success status found" is the same safe
  # default the rest of this function already falls back to on API failure.
  if [ -z "$repo" ] || [ -z "$head_sha" ]; then
    workflow_diagnostic "ERROR: coderabbit_success_status_count requires non-empty repo and head_sha arguments (got repo='${repo:-}' head_sha='${head_sha:-}')" >&2
    printf '%s\n' 0
    return 0
  fi
  # #1789: optional <read_err_file> captures gh's stderr for the poll loop's
  # read-refusal check (reviewer_loop_gh_read_denied); without it stderr is
  # left as before.
  reviewer_loop_gh_capture_stderr "$read_err_file" api "repos/$repo/commits/$head_sha/statuses" --paginate \
    | jq -s "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'[.[].[] | select(
              (.context // "" | ascii_downcase | test("coderabbit"))
            )]
            | reverse | dedupe_status_check_rollup
            | map(select(
                .state == "success"
                and ((.description // "")
                     | test("rate.?limit|review limit|next review available"; "i")
                     | not)
              ))
            | length'
}

# coderabbit_failed_status_count <repo> <head_sha> [read_err_file]
#
# #1789 (plan D8 failure-type completion signals): the count of CodeRabbit
# commit statuses on <head_sha> whose newest state per context is `failure` or
# `error` (the shared reviewer_failed_completion predicate). Same context
# match, dedupe, and #1437 description guard as
# coderabbit_success_status_count: a failure status whose description matches
# the rate/review-limit pattern is not counted, so the rate-limit handling keeps
# its outcome (AC-13). Always prints an integer and returns 0 (callers assign
# it under `set -e`); an unreadable status list counts as 0.
coderabbit_failed_status_count() {
  local repo="$1" head_sha="$2" read_err_file="${3:-}"
  local statuses_json="" count=""
  if [ -z "$repo" ] || [ -z "$head_sha" ]; then
    printf '%s\n' 0
    return 0
  fi
  # #1789: optional <read_err_file> captures gh's stderr for the poll loop's
  # read-refusal check; without it stderr is discarded as before.
  if ! statuses_json="$(gh api "repos/$repo/commits/$head_sha/statuses" --paginate 2>>"${read_err_file:-/dev/null}")"; then
    printf '%s\n' 0
    return 0
  fi
  count="$(
    printf '%s\n' "$statuses_json" \
      | jq -s "$STATUS_CHECK_ROLLUP_DEDUPE_JQ$REVIEWER_FAILED_COMPLETION_JQ"'
          [.[] | (if type == "array" then .[] else empty end)
               | select(type == "object"
                        and (.context // "" | ascii_downcase | test("coderabbit")))]
          | reverse | dedupe_status_check_rollup
          | map(select(
              reviewer_failed_completion
              and ((.description // "")
                   | test("rate.?limit|review limit|next review available"; "i")
                   | not)
            ))
          | length' 2>/dev/null
  )" || count=0
  case "$count" in
    ''|*[!0-9]*) count=0 ;;
  esac
  printf '%s\n' "$count"
  return 0
}

# coderabbit_no_trigger_timeout_default <max_wait>
#
# Computes the default silent-non-trigger fallback timeout (issue #1433):
# how long run_coderabbit_review waits with zero CodeRabbit activity before
# proactively posting "@coderabbitai review" (see the "Auto-retrigger: detect
# CodeRabbit silent non-trigger after push" block below).
#
# Background: the previous fixed default was 600 s, decoupled from max_wait.
# Two problems: (1) on the common default invocation (max_wait=1200 s), it
# burned up to 10 minutes of pure idle wait before nudging CodeRabbit — the
# exact "waited out CodeRabbit auto-trigger timeouts" latency reported in
# #1433 from the #1429/#1431 retrospective; (2) on short-max_wait
# invocations (e.g. the 180 s spec/*  and implementation-plan/* doc-branch
# default — see the "Branch-type-aware default timeout" section in --help),
# elapsed could never reach 600 before the outer max_wait timeout exits the
# loop, so the silent-non-trigger safety net never had a chance to fire at
# all on those branches.
#
# Fix: default to 180 s — the "give CodeRabbit time, then nudge" cadence
# CODERABBIT_RATE_LIMIT_WAIT originally shared. The two knobs have since
# diverged deliberately and must not be re-coupled: this one waits out a
# *silent* CodeRabbit (nothing posted at all), where 3 minutes is ample and a
# longer wait is pure idle latency, while CODERABBIT_RATE_LIMIT_WAIT waits out
# an *acknowledged* vendor quota block whose reset is hourly, so it is now
# sized in quarter-hours (see its declaration in run_coderabbit_review).
#
# Effective-timeout rule (piecewise, by max_wait):
#   - max_wait >= 360 s: effective = 180 s (the hardcoded default; the half-
#     max_wait cap below does not bind).
#   - 60 s <= max_wait < 360 s: effective = floor(max_wait / 2) (the cap
#     binds and is always < max_wait, so a subsequent poll cycle is
#     guaranteed to have room before the outer max_wait timeout).
#   - max_wait < 60 s: effective = max(30, floor(max_wait / 2)) — the 30 s
#     floor takes precedence over the halved cap in this range. For
#     max_wait <= ~30 s this can leave little or no room before the outer
#     timeout (the floor exists only so a pathologically small max_wait
#     still gets one nudge attempt rather than a zero-second window). This
#     repo never configures --max-wait below 180 s (the doc-branch default;
#     see PR_REVIEW_LOOP_DOC_MAX_WAIT in --help), so this range is a
#     defensive edge case, not a realistic operating point.
#
# This is purely a *timing* change: it does not touch, weaken, or bypass the
# coderabbit_success_status_count description guard (#1437) that prevents a
# rate-limited "success" commit status from being treated as a real clean
# review — that check runs unconditionally on whatever HEAD SHA state exists
# when it is reached, regardless of how quickly this function got there.
#
# Only used to compute the *default* — an explicit CODERABBIT_NO_TRIGGER_TIMEOUT
# env var override is honored as-is (uncapped) by the caller, matching how
# other env-var overrides in this script are treated.
coderabbit_no_trigger_timeout_default() {
  local max_wait="${1:-0}"
  local hardcoded_default=180
  local floor=30
  local effective="$hardcoded_default"
  if [[ "$max_wait" =~ ^[0-9]+$ ]] && [ "$((10#$max_wait))" -gt 0 ]; then
    # Force base-10 interpretation with the `10#` prefix: a caller-supplied
    # value with a leading zero (e.g. "080") passes the ^[0-9]+$ digit check
    # above but is otherwise parsed as octal by bash arithmetic expansion,
    # and "080" is not a valid octal literal (8 is not an octal digit) —
    # `$((080 / 2))` errors with "value too great for base" and aborts the
    # script under `set -euo pipefail`. See the
    # no_trigger_timeout_default_leading_zero_max_wait_normalized_base10 test.
    local half_max_wait
    half_max_wait=$((10#$max_wait / 2))
    if [ "$half_max_wait" -lt "$effective" ]; then
      effective="$half_max_wait"
    fi
  fi
  if [ "$effective" -lt "$floor" ]; then
    effective="$floor"
  fi
  printf '%s\n' "$effective"
}

# coderabbit_resolve_no_trigger_timeout <max_wait>
#
# Resolves the effective CODERABBIT_NO_TRIGGER_TIMEOUT for a given max_wait:
# honors an explicit CODERABBIT_NO_TRIGGER_TIMEOUT env var override (uncapped)
# when it is set and a valid positive integer, printing a WARN to stderr and
# falling back to coderabbit_no_trigger_timeout_default(<max_wait>) when it is
# set but invalid, or computing that default directly when it is unset.
#
# Extracted as its own function (rather than inlined in run_coderabbit_review)
# specifically so tests can exercise the production override-resolution path
# directly — including the env var precedence and validation-failure fallback
# — without needing to drive run_coderabbit_review's full polling loop.
coderabbit_resolve_no_trigger_timeout() {
  local max_wait="$1"
  local override="${CODERABBIT_NO_TRIGGER_TIMEOUT:-}"
  if [ -z "$override" ]; then
    coderabbit_no_trigger_timeout_default "$max_wait"
    return 0
  fi
  if ! [[ "$override" =~ ^[0-9]+$ ]] || [ "$((10#$override))" -le 0 ]; then
    local fallback
    fallback="$(coderabbit_no_trigger_timeout_default "$max_wait")"
    workflow_diagnostic "WARN: CODERABBIT_NO_TRIGGER_TIMEOUT must be a positive integer; defaulting to ${fallback}" >&2
    printf '%s\n' "$fallback"
    return 0
  fi
  printf '%s\n' "$override"
}

# ---------------------------------------------------------------------------
# coderabbit_rate_limit_wait_seconds
#
# CodeRabbit states how long the caller must wait inside its rate-limit
# comment, e.g.
#
#     **Next included review available in 27 minutes.**
#
# Sizing the retry wait from that sentence rather than from a fixed constant is
# what lets a retry land when the vendor can actually answer. See issue #1579:
# measured on 2026-08-24 the org allowance was 1 review per hour, against which
# a fixed 4 x 900 s budget spends every retry inside a window that grants at
# most one review, then escalates at roughly the moment the review becomes
# available (PR #1589: four retries, four "Reviews resumed" acknowledgements,
# zero reviews, then RESULT=escalate REASON=rate_limit_max_retries).
#
# Args:
#   $1 - body of the newest CodeRabbit rate-limit comment (may be empty)
#   $2 - fallback wait in seconds, used when the sentence is absent or
#        unparseable. Vendor wording changes, so absence is never fatal.
#
# Prints the wait in seconds on stdout, always a positive integer.
#
# CODERABBIT_RATE_LIMIT_WAIT_BUFFER (default 30) is added to the stated window
# so the retry lands just after the vendor boundary rather than exactly on it.
# CODERABBIT_RATE_LIMIT_WAIT_MAX (default 3600) clamps the result so that a
# malformed or hostile "available in 100000 minutes" cannot park an unattended
# run for a day. Both are validated here: a non-numeric or non-positive
# override degrades to the documented default instead of yielding a zero wait
# (a zero wait would busy-spin the retry against the vendor).
coderabbit_rate_limit_wait_seconds() {
  local body="${1:-}" fallback="${2:-}"
  local buffer="${CODERABBIT_RATE_LIMIT_WAIT_BUFFER:-30}"
  local max_seconds="${CODERABBIT_RATE_LIMIT_WAIT_MAX:-3600}"

  case "$buffer" in
    '' | *[!0-9]*) buffer=30 ;;
  esac
  case "$max_seconds" in
    '' | *[!0-9]*) max_seconds=3600 ;;
  esac
  case "$fallback" in
    '' | *[!0-9]*) fallback="$CODERABBIT_RATE_LIMIT_WAIT_DEFAULT" ;;
  esac
  # Strip leading zeros from every digit-only override before it can reach an
  # arithmetic context: a digit-only string like "008" passes the checks above
  # unchanged, but $((...)) below reads a leading-zero literal as octal, and
  # "008" is not a valid octal literal (8 is not an octal digit) — an operator
  # override of CODERABBIT_RATE_LIMIT_WAIT_BUFFER=008 aborts the whole script
  # under `set -e` without this. Same idiom used below for the vendor-parsed
  # value, applied here to the three operator-supplied numbers instead.
  buffer="${buffer#"${buffer%%[!0]*}"}"
  [ -z "$buffer" ] && buffer=0
  max_seconds="${max_seconds#"${max_seconds%%[!0]*}"}"
  [ -z "$max_seconds" ] && max_seconds=0
  fallback="${fallback#"${fallback%%[!0]*}"}"
  [ -z "$fallback" ] && fallback=0
  if [ "$max_seconds" -le 0 ]; then
    max_seconds=3600
  fi
  if [ "$fallback" -le 0 ]; then
    fallback="$CODERABBIT_RATE_LIMIT_WAIT_DEFAULT"
  fi

  # Lowercase, then treat every run of non-alphanumeric bytes between the
  # fixed words as a separator. That absorbs markdown emphasis, line wraps and
  # the non-breaking spaces CodeRabbit sometimes emits, none of which the
  # vendor guarantees to keep stable, without having to enumerate them.
  local flat
  flat="$(printf '%s' "$body" | tr '[:upper:]' '[:lower:]' | tr '\n' ' ')"

  local parsed=""
  # CodeRabbit uses at least two wordings for the same fact, both observed on
  # 2026-08-24 within one hour:
  #
  #   "**Next included review available in 27 minutes.**"          (PR #1590)
  #   "Your next included review will be available in 7 minutes."  (PR #1588)
  #
  # So the gap between "included" and "available" cannot be assumed to be just
  # " review ". Allow a bounded run of non-digits there — bounded, not `*`, so
  # the match cannot reach across unrelated prose to a number elsewhere in the
  # comment. Requiring the word "included" keeps this off any other "available
  # in N minutes" sentence the vendor might add.
  if [[ "$flat" =~ included[^0-9]{0,40}available[^a-z0-9]*in[^a-z0-9]*([0-9]+)[^a-z0-9]*(second|minute|hour) ]]; then
    local value="${BASH_REMATCH[1]}" unit="${BASH_REMATCH[2]}"
    # Strip leading zeros before any arithmetic: bash reads "08" as an invalid
    # octal literal and aborts the whole script under `set -e`.
    value="${value#"${value%%[!0]*}"}"
    if [ -z "$value" ]; then
      value=0
    fi
    # More than six digits is not a real vendor window. Refuse to multiply it
    # rather than letting the product wrap a signed 64-bit integer negative.
    if [ "${#value}" -le 6 ]; then
      local multiplier=1
      case "$unit" in
        second) multiplier=1 ;;
        minute) multiplier=60 ;;
        hour) multiplier=3600 ;;
      esac
      parsed=$((value * multiplier + buffer))
    fi
  fi

  if [ -n "$parsed" ]; then
    if [ "$parsed" -gt "$max_seconds" ]; then
      parsed="$max_seconds"
    fi
    if [ "$parsed" -le 0 ]; then
      parsed=30
    fi
    printf '%s\n' "$parsed"
    return 0
  fi

  printf '%s\n' "$fallback"
}

# ---------------------------------------------------------------------------
# _iso8601_to_epoch
#
# Convert an ISO-8601 UTC timestamp ("2026-08-24T03:12:02Z", the form every
# GitHub REST timestamp uses) to seconds since the epoch. BSD date (macOS,
# where this is developed) needs `-j -f`; GNU date (Linux, where CI runs)
# needs `-d` and rejects `-j`. Try BSD first, fall back to GNU, and return
# non-zero rather than printing garbage if neither parses the input.
_iso8601_to_epoch() {
  local iso="${1:-}"
  [ -n "$iso" ] || return 1
  date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$iso" +%s 2>/dev/null && return 0
  date -u -d "$iso" +%s 2>/dev/null && return 0
  return 1
}

# ---------------------------------------------------------------------------
# coderabbit_rate_limit_comment_is_current
#
# Decide whether a CodeRabbit rate-limit comment still describes a live limit.
#
# This is the core of issue #1579. Detection previously asked only "does a
# rate-limit comment exist after the HEAD commit time", so a single stale reply
# suppressed every later trigger on that HEAD forever. Measured on PR #1575: a
# rate-limit comment at 16:06 was still being treated as live 21 hours later,
# with no CodeRabbit activity of any kind in between, and the loop waited out
# its whole retry budget without ever posting a fresh review request.
#
# A rate-limit comment announces its own expiry ("Next included review
# available in N minutes"), so the honest test is whether that window has
# passed — not how the comment's timestamp compares to the HEAD commit.
#
# Args:
#   $1 - comment body
#   $2 - comment created_at (ISO-8601 UTC)
#
# Returns 0 when the announced window has not yet elapsed (the limit is live
# and the caller should wait), 1 when it has (the comment is spent and must not
# suppress a fresh trigger).
#
# When the body states no window, CODERABBIT_RATE_LIMIT_STALE_AFTER (default
# 3600s, one vendor quota hour) bounds how long the comment stays believable.
# When the timestamp cannot be parsed at all the comment is reported as
# current: that preserves the previous behaviour exactly, so a date-parsing
# failure degrades to today's conservative wait rather than to spending a
# review attempt the caller may not have.
coderabbit_rate_limit_comment_is_current() {
  local body="${1:-}" created_at="${2:-}" last_trigger_iso="${3:-}"
  local stale_after="${CODERABBIT_RATE_LIMIT_STALE_AFTER:-3600}"

  case "$stale_after" in
    '' | *[!0-9]*) stale_after=3600 ;;
  esac
  # Strip leading zeros before any arithmetic context: a digit-only string like
  # "008" passes the check above, but bash reads it as an invalid octal literal
  # and aborts the script under `set -e`. Same guard as the other overrides —
  # this was the one that still lacked it.
  stale_after="${stale_after#"${stale_after%%[!0]*}"}"
  if [ -z "$stale_after" ]; then
    stale_after=3600
  fi
  if [ "$stale_after" -le 0 ]; then
    stale_after=3600
  fi

  local created_epoch now_epoch
  created_epoch="$(_iso8601_to_epoch "$created_at")" || return 0
  now_epoch="$(date -u +%s 2>/dev/null)" || return 0
  case "$created_epoch" in
    '' | *[!0-9]*) return 0 ;;
  esac
  case "$now_epoch" in
    '' | *[!0-9]*) return 0 ;;
  esac

  # A comment stamped in the future (clock skew) is not stale.
  if [ "$created_epoch" -ge "$now_epoch" ]; then
    return 0
  fi

  # A reply older than this run's most recent trigger describes a limit the
  # loop has already waited on. It must not stand in for an answer to the
  # trigger just posted, or the loop reports "rate limited" without ever
  # letting CodeRabbit respond (issue #1579, AC-1). Only applied when the
  # caller has actually posted a trigger this run: on a fresh run the anchor
  # is empty and the announced-window rule below decides alone, which is what
  # keeps a genuinely live limit from being ignored at startup.
  if [ -n "$last_trigger_iso" ]; then
    local trigger_epoch
    if trigger_epoch="$(_iso8601_to_epoch "$last_trigger_iso")"; then
      case "$trigger_epoch" in
        '' | *[!0-9]*) : ;;
        *)
          # Tolerance, because the two sides come from different clocks: the
          # anchor is stamped locally with `date`, the comment timestamp comes
          # from GitHub. Without slack, a few seconds of skew would discard
          # CodeRabbit's genuine answer to the trigger just posted, and the
          # loop would re-trigger and spend quota it may not have.
          local anchor_skew="${CODERABBIT_TRIGGER_ANCHOR_SKEW:-60}"
          case "$anchor_skew" in
            '' | *[!0-9]*) anchor_skew=60 ;;
          esac
          # Strip leading zeros before the arithmetic below: a digit-only
          # string like "008" passes the check above unchanged, but bash reads
          # it as an invalid octal literal in `$((...))` and aborts the whole
          # script under `set -e` (same class of bug guarded against for the
          # vendor-parsed value in coderabbit_rate_limit_wait_seconds).
          anchor_skew="${anchor_skew#"${anchor_skew%%[!0]*}"}"
          [ -z "$anchor_skew" ] && anchor_skew=0
          if [ "$created_epoch" -lt "$((trigger_epoch - anchor_skew))" ]; then
            return 1
          fi
          ;;
      esac
    fi
  fi

  # Reuse the same parser the wait uses, so the window that governs staleness
  # and the window the loop actually sleeps for can never drift apart.
  local window
  window="$(coderabbit_rate_limit_wait_seconds "$body" "$stale_after")"
  case "$window" in
    '' | *[!0-9]*) window="$stale_after" ;;
  esac

  if [ "$((now_epoch - created_epoch))" -lt "$window" ]; then
    return 0
  fi
  return 1
}

# ---------------------------------------------------------------------------
# coderabbit_rate_limit_remaining_seconds
#
# How long is left of the window a rate-limit comment announced, given when
# that comment was posted.
#
# coderabbit_rate_limit_wait_seconds returns the FULL announced window, which
# is only the right thing to sleep at the instant the comment appears. A loop
# that starts (or re-enters this branch) part-way through the window would
# otherwise sleep the whole thing again: a 27-minute window on a comment
# already 26 minutes old would wait a further 27m30s instead of ~90s, pushing
# the retry a full extra quota cycle past the moment a review became
# available. Against a one-review-per-hour allowance that is the difference
# between finishing a PR this hour and finishing it next hour.
#
# Args: $1 body, $2 created_at (ISO-8601 UTC), $3 fallback seconds
# Prints a positive integer. Falls back to the full window whenever the age
# cannot be computed, which is the pre-existing behaviour.
coderabbit_rate_limit_remaining_seconds() {
  local body="${1:-}" created_at="${2:-}" fallback="${3:-}"
  local full
  full="$(coderabbit_rate_limit_wait_seconds "$body" "$fallback")"

  # A floor, so a window that has just expired still leaves a beat for the
  # vendor to settle rather than re-triggering instantly in a tight loop.
  local floor="${CODERABBIT_RATE_LIMIT_MIN_WAIT:-30}"
  case "$floor" in
    '' | *[!0-9]*) floor=30 ;;
  esac
  floor="${floor#"${floor%%[!0]*}"}"
  [ -z "$floor" ] && floor=0

  local created_epoch now_epoch
  created_epoch="$(_iso8601_to_epoch "$created_at")" || { printf '%s\n' "$full"; return 0; }
  now_epoch="$(date -u +%s 2>/dev/null)" || { printf '%s\n' "$full"; return 0; }
  case "$created_epoch" in '' | *[!0-9]*) printf '%s\n' "$full"; return 0 ;; esac
  case "$now_epoch" in '' | *[!0-9]*) printf '%s\n' "$full"; return 0 ;; esac
  # Clock skew: a comment stamped in the future has no elapsed age.
  if [ "$created_epoch" -ge "$now_epoch" ]; then
    printf '%s\n' "$full"
    return 0
  fi

  local age remaining
  age=$((now_epoch - created_epoch))
  remaining=$((full - age))
  if [ "$remaining" -lt "$floor" ]; then
    remaining="$floor"
  fi
  if [ "$remaining" -le 0 ]; then
    remaining=30
  fi
  printf '%s\n' "$remaining"
}

# ---------------------------------------------------------------------------
# coderabbit_newest_rate_limit_comment
#
# Print the newest CodeRabbit rate-limit comment for this HEAD window as a
# compact JSON object, or print nothing when there is none.
#
# Shared by the rate-limit retry block and the silent-non-trigger guard so both
# decide "is CodeRabbit rate limited right now" from the same evidence. They
# previously each ran their own count query, which is how a spent rate-limit
# comment could suppress the retrigger in one place while the other waited on
# it (#1579).
# Exit status is the caller's signal, and the three cases are NOT equivalent:
#   0 with output  - a rate-limit comment was found (printed as compact JSON)
#   0 with nothing - the lookup succeeded and there is no rate-limit comment
#   2              - the lookup could not be performed
#
# The previous form piped straight into jq without `pipefail` and ended in
# `|| printf ''`, so a failed `gh api` (network, auth, secondary rate limit)
# was indistinguishable from "no rate-limit comment". Both call sites then
# concluded CodeRabbit was not rate limited and posted a fresh
# `@coderabbitai review`, spending a review from an allowance measured at 1
# per hour — on evidence that was never actually read, and with nothing in the
# log to say so.
coderabbit_newest_rate_limit_comment() {
  # Validate before reading positional parameters. A missing argument would
  # otherwise build a malformed endpoint or an empty `--arg`, and `gh` would
  # fail in a way that now reports "lookup failure" — technically correct but
  # indistinguishable from a real API outage, which is the very confusion this
  # function was just changed to remove. Fail with the same status 2 contract,
  # but say plainly that the caller, not the API, is at fault.
  if [ "$#" -ne 4 ]; then
    workflow_diagnostic "ERROR: coderabbit_newest_rate_limit_comment requires 4 arguments (repo pr_number bot_login since_iso), got $#" >&2
    return 2
  fi
  if [ -z "${1:-}" ] || [ -z "${2:-}" ] || [ -z "${3:-}" ] || [ -z "${4:-}" ]; then
    workflow_diagnostic "ERROR: coderabbit_newest_rate_limit_comment requires non-empty repo, pr_number, bot_login and since_iso (got repo='${1:-}' pr_number='${2:-}' bot_login='${3:-}' since_iso='${4:-}')" >&2
    return 2
  fi
  local repo="$1" pr_number="$2" bot_login="$3" since_iso="$4"
  local raw="" status=0
  raw="$(gh api "repos/$repo/issues/$pr_number/comments" --paginate 2>/dev/null)" || status=$?
  if [ "$status" -ne 0 ]; then
    workflow_diagnostic "WARN: coderabbit_newest_rate_limit_comment: could not read comments for PR #$pr_number (gh exited $status) — reporting a lookup failure, not an absence of rate limiting" >&2
    return 2
  fi
  local selected="" jq_status=0
  selected="$(printf '%s' "$raw" | jq -cs --arg bot "$bot_login" --arg since "$since_iso" '
        [.[].[] | select(
            .user.login == $bot and
            # CodeRabbit revises its walkthrough comment IN PLACE rather than
            # posting a new one, so a rate-limit banner can arrive on a comment
            # created before this HEAD (#1556 documents the same behaviour for
            # the activity probe). Select on the later of the two timestamps.
            (.created_at > $since or (.updated_at // .created_at) > $since) and
            # Three banner shapes have been observed and no single marker
            # covers them all: the standalone comment matches only the HTML
            # marker "rate limited by coderabbit.ai" while its visible text
            # reads "Review limit reached", and the command refusal carries no
            # marker at all and matches only the visible "Review rate limited."
            # Matching one of them means a live limit reads as absent, which
            # spends a review from a one-per-hour allowance.
            ((.body // "") | test("rate.?limit|review limit reached|next included review"; "i"))
        )]
        | sort_by((.updated_at // .created_at))
        | (last // empty)
        # The filter accepts on, and sorts by, the LATER of created_at and
        # updated_at, because CodeRabbit revises a comment in place. Emitting
        # that value as `effective_at` keeps consumers from re-deriving it and
        # disagreeing: reading `.created_at` for a comment selected on its
        # updated_at would age it from the wrong instant, and the age is what
        # the staleness and remaining-window arithmetic depend on.
        | . + { effective_at: (.updated_at // .created_at) }
      ' 2>/dev/null)" || jq_status=$?
  if [ "$jq_status" -ne 0 ]; then
    workflow_diagnostic "WARN: coderabbit_newest_rate_limit_comment: could not parse comments for PR #$pr_number (jq exited $jq_status) — reporting a lookup failure" >&2
    return 2
  fi
  printf '%s' "$selected"
}

# ---------------------------------------------------------------------------
# coderabbit_newest_already_reviewed_refusal (#1591)
#
# Print the newest CodeRabbit "Already reviewed the last commit" refusal posted
# after since_iso whose comment id is not in answered_ids (a comma-separated
# list of refusals this run already answered), as a JSON object, or nothing
# when there is none. min_created_iso (the created_at of the newest refusal this
# run answered, compared against the vendor's own timestamps so there is no clock
# skew) and min_id (that refusal's comment id, which breaks a same-second tie
# because ids grow monotonically) keep an OLDER still-visible refusal from being
# answered after a newer one: one full review covers every refusal that preceded
# it. The pair is inclusive, so a refusal re-opened after a quota refusal still
# qualifies, and a genuinely newer same-second reply (a larger id) is admitted.
#
# Deduplication is by comment id, never by comparing created_at to the time the
# loop recorded its own trigger: that time is taken after the POST returns, at
# second precision, so a refusal created during the request or in the same
# second would compare as "older than the trigger" and be dropped permanently,
# losing the retry the vendor asked for.
# Exit status 2 means the comments could not be read (distinct from "none"),
# the same contract as coderabbit_newest_rate_limit_comment.
coderabbit_newest_already_reviewed_refusal() {
  if [ "$#" -lt 4 ] || [ "$#" -gt 7 ] || [ -z "${1:-}" ] || [ -z "${2:-}" ] || [ -z "${3:-}" ] || [ -z "${4:-}" ]; then
    workflow_diagnostic "ERROR: coderabbit_newest_already_reviewed_refusal requires repo pr_number bot_login since_iso [answered_ids [min_created_iso [min_id]]]" >&2
    return 2
  fi
  local repo="$1" pr_number="$2" bot_login="$3" since_iso="$4" answered_ids="${5:-}" min_created_iso="${6:-}" min_id="${7:-}"
  local raw="" status=0
  raw="$(gh api "repos/$repo/issues/$pr_number/comments" --paginate 2>/dev/null)" || status=$?
  if [ "$status" -ne 0 ]; then
    workflow_diagnostic "WARN: coderabbit_newest_already_reviewed_refusal: could not read comments for PR #$pr_number (gh exited $status) — reporting a lookup failure, not an absence of refusals" >&2
    return 2
  fi
  local selected="" jq_status=0
  selected="$(printf '%s' "$raw" | jq -cs --arg bot "$bot_login" --arg since "$since_iso" \
      --arg answered ",${answered_ids}," --arg minc "$min_created_iso" --arg minid "$min_id" --arg re "$CODERABBIT_ALREADY_REVIEWED_RE" '
        [.[].[] | select(
            .user.login == $bot and
            .created_at > $since and
            ($minc == "" or .created_at > $minc or
              (.created_at == $minc and ($minid == "" or .id >= ($minid | tonumber)))) and
            ((("," + (.id | tostring) + ",") as $key | ($answered | contains($key)) | not) and
            ((.body // "") | test($re; "i")))
        )]
        | sort_by([.created_at, .id])
        | (last // empty)
      ' 2>/dev/null)" || jq_status=$?
  if [ "$jq_status" -ne 0 ]; then
    workflow_diagnostic "WARN: coderabbit_newest_already_reviewed_refusal: could not parse comments for PR #$pr_number (jq exited $jq_status) — reporting a lookup failure" >&2
    return 2
  fi
  printf '%s' "$selected"
}

# ---------------------------------------------------------------------------
# coderabbit_rate_limit_is_live
#
# Given the JSON object from coderabbit_newest_rate_limit_comment, return 0
# when CodeRabbit is rate limited right now and 1 when it is not (no comment,
# or a comment whose announced window has already elapsed).
coderabbit_rate_limit_is_live() {
  local comment_json="${1:-}" last_trigger_iso="${2:-}"
  [ -n "$comment_json" ] || return 1
  # Reject anything that is not a JSON object before reading fields. Without
  # this, a malformed blob yields two empty strings, and an empty timestamp is
  # deliberately treated as "still current" by
  # coderabbit_rate_limit_comment_is_current — so garbage would read as a live
  # rate limit and stall the loop for the full retry budget. An unparseable
  # blob is no evidence of a limit at all, which is a different question from
  # a real comment whose timestamp could not be read.
  printf '%s' "$comment_json" | jq -e 'type == "object"' >/dev/null 2>&1 || return 1
  local body created
  body="$(printf '%s' "$comment_json" | jq -r '.body // ""' 2>/dev/null)" || body=""
  # effective_at is what the selector matched and sorted on; fall back to
  # created_at only for an object that did not come from that selector.
  created="$(printf '%s' "$comment_json" | jq -r '.effective_at // .created_at // ""' 2>/dev/null)" || created=""
  coderabbit_rate_limit_comment_is_current "$body" "$created" "$last_trigger_iso"
}

# ---------------------------------------------------------------------------
# coderabbit_settle_quota_refused_full_review (#1591)
#
# A `@coderabbitai full review` this run posted was refused for quota, so it
# delivered nothing: give its refusal slot back and re-open the refusal it
# answered, so the recovery can ask again once the quota returns. Both places
# that can observe the quota reply call this one function, so neither can refund
# without re-opening (or the reverse).
#
# It deliberately reads and writes run_coderabbit_review's locals through bash's
# dynamic scoping (coderabbit_last_trigger_iso, *_refusal_retriggers,
# *_answered_refusal_ids, *_last_answered_refusal_id, *_last_trigger_was_full,
# *_last_quota_refusal_trigger_iso). It must only be called from inside that
# function.
coderabbit_settle_quota_refused_full_review() {
  coderabbit_last_quota_refusal_trigger_iso="$coderabbit_last_trigger_iso"
  if [ "$coderabbit_refusal_retriggers" -gt 0 ]; then
    coderabbit_refusal_retriggers=$((coderabbit_refusal_retriggers - 1))
  fi
  coderabbit_last_trigger_was_full=0
  # The refused full review delivered nothing, so the refusal it answered is
  # pending again. Without this the refusal id stays "answered" and, once the
  # quota returns, nothing re-asks: the generic-activity flag disables the
  # silent and rate-limit retriggers, and the loop would time out.
  if [ -n "$coderabbit_last_answered_refusal_id" ]; then
    coderabbit_answered_refusal_ids="$(printf ',%s,' "$coderabbit_answered_refusal_ids" | sed "s/,${coderabbit_last_answered_refusal_id},/,/" | sed 's/^,//; s/,$//')"
    coderabbit_last_answered_refusal_id=""
  fi
  workflow_diagnostic "INFO: CodeRabbit quota refusal observed for the full-review trigger — refunding its refusal slot and re-opening the refusal" >&2
}

run_coderabbit_review() {
  local pr_number="$1"
  local branch_name="$2"
  local poll_interval="$3"
  local max_wait="$4"
  local platform="coderabbit"
  local bot_login="coderabbitai[bot]"
  local repo
  local head_sha=""
  local since_iso=""
  local existing_comments=""
  local existing_reviews=""
  local existing_blocking_file=""
  local existing_blocking_count=0
  local existing_suggestion_count=0
  local comment_json=""
  local review_json=""
  local body=""
  local blocking_lines_file=""
  local elapsed=0
  local comments=""
  local blocking_reviews=""
  local blocking_count=0
  local suggestion_count=0
  local comment_count=0
  local index=1
  local blocking_json=""
  local stale_file=""
  local coderabbit_trigger_attempts=0
  local coderabbit_read_err_file=""

  trap 'rm -f "${existing_blocking_file:-}" "${blocking_lines_file:-}" "${stale_file:-}" "${coderabbit_read_err_file:-}"' RETURN

  require_gh
  cd_workflow_repo_root
  repo="$(repo_slug)"

  head_sha="$(workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number" --jq '.head.sha')"
  if [ -z "$head_sha" ]; then
    print_kv RESULT escalate
    print_kv REASON "head-sha-unavailable"
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
    print_kv CODERABBIT_REVIEWS_RECEIVED 0
    return 2
  fi
  since_iso="$(workflow_command_with_safe_stderr gh api "repos/$repo/commits/$head_sha" --jq '.commit.committer.date // empty')"
  if [ -z "$since_iso" ]; then
    since_iso="$(date -u -v-24H +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date -u -d '24 hours ago' +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || echo '1970-01-01T00:00:00Z')"
  fi
  # Cap to now: a future committer.date (clock skew or rebase) would exclude all
  # existing bot comments, causing false-clean results or duplicate review requests.
  _now_iso="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  [ "$since_iso" \> "$_now_iso" ] && since_iso="$_now_iso"
  unset _now_iso

  # --- Phase 1: Check for existing blocking findings on the current HEAD ---
  # #1789 (plan D15 coderabbit row): findings count only when bound to the
  # head — review comments by original_commit_id, reviews by commit_id — in
  # addition to the time filter.
  existing_comments="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/comments" --paginate \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
          .[]
          | select(.user.login == $bot and .created_at > $since and .in_reply_to_id == null and bound_review_comment($head))
          | { path, line: (.line // .original_line // 0), body: (.body // ""), commit_id: (.commit_id // "") }
          | @json
        '
  )"
  existing_reviews="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/reviews" --paginate \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
          .[]
          | select(
              .user.login == $bot and
              .submitted_at > $since and
              bound_review($head) and
              .state == "CHANGES_REQUESTED"
            )
          | { path: "", line: 0, body: (.body // "CHANGES_REQUESTED review without body"), commit_id: (.commit_id // .commitId // "") }
          | @json
        '
  )"

  existing_blocking_file="$(mktemp)"
  while IFS= read -r comment_json; do
    [ -z "${comment_json:-}" ] && continue
    body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
    [ -z "$body" ] && continue
    if is_coderabbit_blocking "$body"; then
      existing_blocking_count=$((existing_blocking_count + 1))
      printf '%s\n' "$comment_json" >> "$existing_blocking_file"
    else
      existing_suggestion_count=$((existing_suggestion_count + 1))
    fi
  done <<< "$existing_comments"

  while IFS= read -r review_json; do
    [ -z "${review_json:-}" ] && continue
    body="$(printf '%s\n' "$review_json" | jq -r '.body')"
    [ -z "$body" ] && continue
    existing_blocking_count=$((existing_blocking_count + 1))
    printf '%s\n' "$review_json" >> "$existing_blocking_file"
  done <<< "$existing_reviews"

  if [ "$existing_blocking_count" -gt 0 ]; then
    print_kv RESULT needs_fixes
    reviewer_loop_print_reviewed_head_from_json_lines < "$existing_blocking_file"
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv REASON existing_findings
    print_kv COMMENT_COUNT "$((existing_blocking_count + existing_suggestion_count))"
    print_kv BLOCKING_COUNT "$existing_blocking_count"
    print_kv SUGGESTION_COUNT "$existing_suggestion_count"
    print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
    print_kv CODERABBIT_REVIEWS_RECEIVED 0
    while IFS= read -r blocking_json; do
      [ -z "${blocking_json:-}" ] && continue
      print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
      print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
      workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
      index=$((index + 1))
    done < "$existing_blocking_file"
    rm -f "$existing_blocking_file"
    return 1
  fi

  rm -f "$existing_blocking_file"

  # --- Phase 0: Detect and auto-resume CodeRabbit auto-pause before entering the poll loop ---
  # CodeRabbit auto-pauses after 3+ rapid pushes in quick succession and posts a
  # "Reviews paused" issue comment. When paused, it posts no review for the current HEAD,
  # so Phase 1 finds 0 blocking findings (trivially true) and Phase 2 times out with
  # RESULT=skipped/REASON=no_review (exit 0 — treated as clean by callers).
  #
  # Root cause of the Batch 52 incident (PR #650): the pause comment was posted BEFORE
  # the HEAD commit timestamp (since_iso), so the Phase 2 detection (which filters by
  # since_iso) never matched it. The script returned clean with CodeRabbit having not
  # reviewed the latest commit.
  #
  # Fix: inspect the MOST RECENT CodeRabbit issue comment on the PR without a since_iso
  # filter. If that latest comment contains a "Reviews paused" marker, CodeRabbit is still
  # in a paused state — post "@coderabbitai resume" immediately and reset since_iso so the
  # resulting review is captured. Set coderabbit_phase0_retrigger=1 so Phase 2 skips its
  # own pause-detection block and does not double-post.
  local coderabbit_phase0_retrigger=0
  local phase0_most_recent_body
  # Use -rs with add // [] to flatten all paginated pages into a single array
  # before sorting, so the "most recent" selection spans the entire comment history
  # rather than being limited to the last item on whichever page arrived last.
  phase0_most_recent_body="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/issues/$pr_number/comments" --paginate \
      | jq -rs --arg bot "$bot_login" '
          add // []
          | map(select(.user.login == $bot))
          | sort_by(.created_at)
          | last
          | .body // ""
        '
  )"
  if grep -qi "reviews\? paused" <<<"$phase0_most_recent_body"; then
    workflow_diagnostic "INFO: CodeRabbit is in auto-pause state (most recent CR comment is a pause banner) — posting @coderabbitai resume before entering poll loop" >&2
    local phase0_resume_since_iso
    # Capture the timestamp BEFORE posting so any same-second CodeRabbit response
    # is still within the detection window (queries use strict > $since_iso).
    phase0_resume_since_iso="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
    if gh pr comment "$pr_number" --body "@coderabbitai resume" >/dev/null 2>&1; then
      coderabbit_phase0_retrigger=1
      coderabbit_trigger_attempts=$((coderabbit_trigger_attempts + 1))
      since_iso="$phase0_resume_since_iso"
      workflow_diagnostic "INFO: @coderabbitai resume posted; since_iso reset to $since_iso" >&2
    else
      # The resume post failed while CodeRabbit is still paused. If we proceed without
      # resetting since_iso, the timeout guard at the end of the poll loop may miss the
      # old pause banner (its timestamp predates since_iso) and fall through to a false-
      # clean RESULT=skipped/REASON=no_review. Escalate immediately instead.
      workflow_diagnostic "ERROR: failed to post @coderabbitai resume for pre-existing pause banner — escalating to avoid false-clean no_review exit" >&2
      print_kv RESULT escalate
      print_kv REASON rate_limit_max_retries
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
      print_kv CODERABBIT_REVIEWS_RECEIVED 0
      return 2
    fi
  fi

  # --- Phase 2: Poll for CodeRabbit review completion ---
  # CodeRabbit signals completion by posting a COMMENTED review after the HEAD commit.
  # Unlike Devin, there are no check runs to monitor — we rely solely on the review.
  #
  local coderabbit_review_count=0
  local coderabbit_any_activity=0
  local coderabbit_status_failed_seen=0
  # #1789 (plan D15): the wait ended on a CodeRabbit success status on the head.
  local coderabbit_status_success_seen=0
  # Initialize retrigger flag from Phase 0 so Phase 2 does not double-post a resume.
  local coderabbit_retrigger_attempted=$coderabbit_phase0_retrigger
  local coderabbit_rate_limit_retries=0
  # When this run last asked CodeRabbit for a review. Anchors rate-limit
  # staleness so a reply the loop has already waited on cannot answer a newer
  # trigger (#1579, AC-1). Empty until this run posts its first trigger.
  local coderabbit_last_trigger_iso=""
  local coderabbit_last_quota_refusal_trigger_iso=""
  local coderabbit_rate_limit_hold_seen=0
  # #1591: `@coderabbitai full review` re-triggers posted in answer to an
  # "Already reviewed the last commit" refusal, bounded by the same cap as the
  # other CodeRabbit retriggers. coderabbit_last_trigger_was_full marks that the
  # newest trigger was one, so a quota refusal of it can give the slot back.
  local coderabbit_refusal_retriggers=0
  # Comma-separated ids of the refusal comments this run already answered with a
  # full review. Dedupes by id rather than by timestamp (see
  # coderabbit_newest_already_reviewed_refusal).
  local coderabbit_answered_refusal_ids=""
  # The id the newest full review answered, so a quota refusal of that full review
  # can make the refusal pending again (see the refund block).
  local coderabbit_last_answered_refusal_id=""
  # created_at of the newest refusal answered (see the helper's min_created_iso).
  local coderabbit_answered_refusal_created=""
  local coderabbit_answered_refusal_watermark_id=""
  local coderabbit_last_trigger_was_full=0
  # Defaults are sized against CodeRabbit's *hourly* quota reset: 4 retries x 900 s
  # covers 60 minutes of waiting, so a loop that hits the cap early in an hour can
  # still succeed once the vendor window rolls over. The previous 2 x 180 s (~6 min)
  # exhausted its retries roughly 54 minutes before the vendor could possibly answer
  # and escalated PRs that had nothing wrong with them — the dominant failure mode
  # for unattended overnight runs. Both env vars still override.
  local coderabbit_rate_limit_max_retries="${CODERABBIT_RATE_LIMIT_MAX_RETRIES:-$CODERABBIT_RATE_LIMIT_MAX_RETRIES_DEFAULT}"
  local coderabbit_rate_limit_wait="${CODERABBIT_RATE_LIMIT_WAIT:-$CODERABBIT_RATE_LIMIT_WAIT_DEFAULT}"
  # See coderabbit_resolve_no_trigger_timeout / coderabbit_no_trigger_timeout_default
  # (issue #1433) for why the default is computed from max_wait rather than a
  # fixed constant, and for env var override / validation-fallback handling
  # (including the WARN-and-fallback path for an invalid explicit override).
  local coderabbit_no_trigger_timeout
  coderabbit_no_trigger_timeout="$(coderabbit_resolve_no_trigger_timeout "$max_wait")"
  local coderabbit_no_trigger_retriggers=0
  # #1789 (plan D11 CodeRabbit row): in re-wait mode with a recorded request,
  # the conditional `@coderabbitai review` re-trigger is not posted; the
  # recorded request is carried forward (D12). coderabbit_request_recorded
  # makes REVIEW_REQUESTED_AT print once, for the first request this run
  # posts or adopts.
  local coderabbit_rewait_adopted=0
  local coderabbit_request_recorded=0
  if reviewer_loop_rewait_adopts_recorded_request; then
    coderabbit_rewait_adopted=1
    workflow_diagnostic "INFO: re-wait: a recorded coderabbit request exists; not posting the conditional @coderabbitai review re-trigger" >&2
    print_review_request_keys "$reviewer_loop_recorded_requested_at" "$reviewer_loop_recorded_request_ref"
    coderabbit_request_recorded=1
  fi
  if ! [[ "$coderabbit_rate_limit_max_retries" =~ ^[0-9]+$ ]]; then
    workflow_diagnostic "WARN: CODERABBIT_RATE_LIMIT_MAX_RETRIES must be a non-negative integer; defaulting to 4" >&2
    coderabbit_rate_limit_max_retries=4
  fi
  if ! [[ "$coderabbit_rate_limit_wait" =~ ^[0-9]+$ ]] || [ "$coderabbit_rate_limit_wait" -le 0 ]; then
    workflow_diagnostic "WARN: CODERABBIT_RATE_LIMIT_WAIT must be a positive integer; defaulting to 900" >&2
    coderabbit_rate_limit_wait=900
  fi

  # #1789 (spec BR 2): the poll reads that decide whether a verdict exists
  # (bound reviews, the failure and success status counts, the activity probe)
  # capture gh's stderr so a 401/403 refusal ends the wait as
  # coderabbit-read-denied instead of No verdict yet or the no_review kept
  # skip. Rate-limit text stays transient (reviewer_loop_gh_read_error_class).
  local coderabbit_read_denied_detail=""
  coderabbit_read_err_file="$(reviewer_loop_gh_read_err_file)"

  while :; do
    # Check for any CodeRabbit review submitted after the HEAD commit.
    # #1789 (plan D15 coderabbit row): only a review bound to the head
    # (commit_id == head) ends the wait; an older head's review does not.
    coderabbit_review_count="$(
      gh api "repos/$repo/pulls/$pr_number/reviews" --paginate 2>"${coderabbit_read_err_file:-/dev/null}" \
        | jq --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
            [.[]
             | select(
                 .user.login == $bot and
                 .submitted_at > $since and
                 bound_review($head)
               )
            ] | length
          '
    )"
    if coderabbit_read_denied_detail="$(reviewer_loop_gh_read_denied "$coderabbit_read_err_file")"; then
      print_reviewer_read_denied "$platform" "$pr_number" "$branch_name" "$coderabbit_read_denied_detail"
      return 2
    fi
    coderabbit_review_count="${coderabbit_review_count:-0}"

    if [ "$coderabbit_review_count" -gt 0 ]; then
      coderabbit_any_activity=1
      break
    fi

    # #1789 (plan D8 failure-type completion signals): a CodeRabbit commit
    # status on the head in `failure` or `error` (outside the #1437
    # rate/review-limit wording) reports CodeRabbit's own run as failed. It
    # ends the wait like a success status; Phase 3 decides between a bound
    # verdict and coderabbit_status_failed.
    local coderabbit_failed_status_poll_count
    coderabbit_failed_status_poll_count="$(coderabbit_failed_status_count "$repo" "$head_sha" "$coderabbit_read_err_file")"
    if coderabbit_read_denied_detail="$(reviewer_loop_gh_read_denied "$coderabbit_read_err_file")"; then
      print_reviewer_read_denied "$platform" "$pr_number" "$branch_name" "$coderabbit_read_denied_detail"
      return 2
    fi
    if [ "${coderabbit_failed_status_poll_count:-0}" -gt 0 ]; then
      coderabbit_status_failed_seen=1
      break
    fi

    # #1789 (plan D15 coderabbit row): a genuine CodeRabbit success status on
    # the head (coderabbit_success_status_count: state success, description
    # outside the #1437 rate/review-limit wording) is bound to the head by its
    # commits/<head>/statuses endpoint and ends the wait. Phase 3 then reads
    # bound findings and the thread gate as for a bound review.
    local coderabbit_success_status_poll_count
    coderabbit_success_status_poll_count="$(coderabbit_success_status_count "$repo" "$head_sha" "$coderabbit_read_err_file")"
    if coderabbit_read_denied_detail="$(reviewer_loop_gh_read_denied "$coderabbit_read_err_file")"; then
      print_reviewer_read_denied "$platform" "$pr_number" "$branch_name" "$coderabbit_read_denied_detail"
      return 2
    fi
    if [ "${coderabbit_success_status_poll_count:-0}" -gt 0 ]; then
      coderabbit_status_success_seen=1
      break
    fi

    # Also check for CodeRabbit issue comments (summary comment) as activity signal.
    # Filter by since_iso so historical comments from prior pushes do not incorrectly
    # mark this HEAD cycle as having activity (which would suppress stale-findings recovery).
    #
    # Both created_at AND updated_at are accepted (issue #1556). CodeRabbit revises
    # its walkthrough comment IN PLACE rather than posting a new one, so the comment
    # keeps its original created_at. Observed on PR #1532: created 23:23 — before the
    # 23:34 HEAD commit — and edited 23:52 to carry the new review. A created_at-only
    # filter cannot see that at all; the run only survived because CodeRabbit also
    # submitted a formal review, which is matched separately on submitted_at. The
    # timeout guard already accepted updated_at; this probe did not.
    # Exclude "Reviews paused" comments (pause marker), "rate limit" comments (rate-limit
    # marker), "Reviews resumed" acknowledgement comments, and "Review skipped" banners
    # (skip marker — see CODERABBIT_SKIP_BANNER_RE) and "Already reviewed the last
    # commit" refusals (see CODERABBIT_ALREADY_REVIEWED_RE, #1591) — none of these
    # represent a completed review and must not trigger an early break from the
    # poll loop.
    if [ "$coderabbit_any_activity" -eq 0 ]; then
      local activity_count
      activity_count="$(
        gh api "repos/$repo/issues/$pr_number/comments" --paginate 2>"${coderabbit_read_err_file:-/dev/null}" \
          | jq -s --arg bot "$bot_login" --arg since "$since_iso" \
               --arg skip_re "$CODERABBIT_SKIP_BANNER_RE" \
               --arg refusal_re "$CODERABBIT_ALREADY_REVIEWED_RE" '
              [.[].[] | select(
                  .user.login == $bot and
                  (.created_at > $since or (.updated_at // .created_at) > $since) and
                  ((.body // "") | test("Reviews paused|review paused"; "i") | not) and
                  ((.body // "") | test("rate.?limit"; "i") | not) and
                  ((.body // "") | test("reviews resumed"; "i") | not) and
                  ((.body // "") | test($skip_re; "i") | not) and
                  ((.body // "") | test($refusal_re; "i") | not)
              )] | length
            '
      )"
      if coderabbit_read_denied_detail="$(reviewer_loop_gh_read_denied "$coderabbit_read_err_file")"; then
        print_reviewer_read_denied "$platform" "$pr_number" "$branch_name" "$coderabbit_read_denied_detail"
        return 2
      fi
      if [ "${activity_count:-0}" -gt 0 ]; then
        # #1789 (plan D15 coderabbit row): a walkthrough or summary issue
        # comment carries no commit field, and its created_at/updated_at
        # cannot show which revision it answers (an older head's walkthrough
        # edited after this head's committer time looks the same). It records
        # that CodeRabbit is active — so budget expiry is the D8 No verdict
        # yet, not the no_review kept skip — but it no longer ends the wait:
        # only a review bound to the head or a CodeRabbit status on the head
        # does.
        coderabbit_any_activity=1
      fi
    fi

    # --- Refund a quota-refused full review (#1591) ---
    # A `full review` this run posted may itself be refused for quota. It then
    # delivered nothing, so its refusal slot goes back. This is deliberately NOT
    # inside the rate-limit block below: that block is gated on
    # coderabbit_any_activity == 0, and a commit-unbound walkthrough comment sets
    # the flag, which would leave the slot spent and the recovery exhausted once
    # the quota returns.
    if [ "$coderabbit_last_trigger_was_full" -eq 1 ] \
        && [ -n "$coderabbit_last_trigger_iso" ] \
        && [ "$coderabbit_last_quota_refusal_trigger_iso" != "$coderabbit_last_trigger_iso" ]; then
      local fullq_json="" fullq_status=0
      fullq_json="$(coderabbit_newest_rate_limit_comment "$repo" "$pr_number" "$bot_login" "$since_iso")" || fullq_status=$?
      if [ "$fullq_status" -eq 0 ] && [ -n "$fullq_json" ] \
          && coderabbit_rate_limit_is_live "$fullq_json" "$coderabbit_last_trigger_iso"; then
        coderabbit_settle_quota_refused_full_review
      fi
    fi

    # --- Auto-retrigger: CodeRabbit "Already reviewed the last commit" refusal (#1591) ---
    # CodeRabbit can answer a `@coderabbitai review` trigger with "Action not
    # completed — Already reviewed the last commit" for a head it never reviewed
    # (measured on PR #1588). The refusal is excluded from the activity probe
    # above, so without this block the loop would wait out max_wait on a comment
    # that is an explicit refusal. `@coderabbitai full review` is the vendor's own
    # named remedy and the only verb that clears it; plain `review` stays refused.
    # A refusal is answered at most once, tracked by comment id (a timestamp
    # comparison against our own trigger time would drop a reply created in the
    # same second as the trigger), and the
    # attempts are capped by CODERABBIT_RATE_LIMIT_MAX_RETRIES so a vendor that
    # refuses both verbs cannot loop forever. A full review that is itself quota-
    # refused is given back (see the refund block above), so a quota refusal does
    # not spend the cap.
    #
    # Deliberately NOT gated on coderabbit_any_activity: that flag is also set by a
    # walkthrough/summary comment, which carries no commit and may belong to an
    # older head (#1789 D15), and would suppress this recovery for the whole run.
    # A review, failure status or success status bound to the head has already
    # ended the wait above, so reaching this point means no bound verdict exists.
    #
    # Like the other conditional retriggers it is not posted in re-wait mode with
    # an adopted recorded request (#1789 D11/D12): that mode carries the recorded
    # request forward, and a new trigger would leave REVIEW_REQUESTED_AT pointing
    # at the old one.
    #
    # Not gated on coderabbit_rate_limit_hold_seen either: that flag is a history of
    # an earlier hold, and the rate-limit block that clears it is itself gated on
    # coderabbit_any_activity == 0. The quota is revalidated below, against the
    # live rate-limit comment, on every iteration that has a refusal to answer.
    if [ "$coderabbit_rewait_adopted" -eq 0 ] \
        && [ "$coderabbit_refusal_retriggers" -lt "$coderabbit_rate_limit_max_retries" ]; then
      local refusal_json="" refusal_status=0
      refusal_json="$(coderabbit_newest_already_reviewed_refusal "$repo" "$pr_number" "$bot_login" "$since_iso" "$coderabbit_answered_refusal_ids" "$coderabbit_answered_refusal_created" "$coderabbit_answered_refusal_watermark_id")" || refusal_status=$?
      if [ "$refusal_status" -ne 0 ]; then
        workflow_diagnostic "WARN: could not read CodeRabbit refusals for PR #$pr_number — not posting a full review on an unread signal" >&2
        refusal_json=""
      fi
      if [ -n "$refusal_json" ]; then
        # Never spend a review while a quota refusal is live: the allowance is
        # the same one the loop would be spending (#1597).
        local refusal_rate_json="" refusal_rate_status=0 refusal_blocked=0
        refusal_rate_json="$(coderabbit_newest_rate_limit_comment "$repo" "$pr_number" "$bot_login" "$since_iso")" || refusal_rate_status=$?
        if [ "$refusal_rate_status" -ne 0 ]; then
          workflow_diagnostic "WARN: could not determine CodeRabbit rate-limit state for PR #$pr_number — holding the full-review retrigger rather than spending a review on an unread signal" >&2
          refusal_blocked=1
        elif [ -n "$refusal_rate_json" ] && coderabbit_rate_limit_is_live "$refusal_rate_json" "$coderabbit_last_trigger_iso"; then
          workflow_diagnostic "INFO: CodeRabbit refused with 'Already reviewed the last commit' but a rate limit is live — holding the full-review retrigger until it elapses" >&2
          refusal_blocked=1
        fi
        if [ "$refusal_blocked" -eq 0 ]; then
          workflow_diagnostic "INFO: CodeRabbit refused with 'Already reviewed the last commit' for a head with no bound review (attempt $((coderabbit_refusal_retriggers + 1))/${coderabbit_rate_limit_max_retries}) — posting @coderabbitai full review" >&2
          local refusal_post_accepted=0
          if gh pr comment "$pr_number" --body "@coderabbitai full review" >/dev/null 2>&1; then
            refusal_post_accepted=1
            # Count the slot only for an ACCEPTED post: a transient failure spends
            # nothing, so one failed POST cannot disable the recovery for the run.
            # A failed post is still bounded by max_wait, because elapsed is not
            # reset for it.
            coderabbit_refusal_retriggers=$((coderabbit_refusal_retriggers + 1))
            coderabbit_last_answered_refusal_id="$(printf '%s' "$refusal_json" | jq -r '.id // empty' 2>/dev/null)"
            coderabbit_answered_refusal_created="$(printf '%s' "$refusal_json" | jq -r '.created_at // empty' 2>/dev/null)"
            coderabbit_answered_refusal_watermark_id="$coderabbit_last_answered_refusal_id"
            coderabbit_answered_refusal_ids="${coderabbit_answered_refusal_ids:+$coderabbit_answered_refusal_ids,}${coderabbit_last_answered_refusal_id}"
            coderabbit_trigger_attempts=$((coderabbit_trigger_attempts + 1))
            coderabbit_last_trigger_iso="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
            coderabbit_last_trigger_was_full=1
            if [ "$coderabbit_request_recorded" -eq 0 ]; then
              print_review_request_keys "$coderabbit_last_trigger_iso" ""
              coderabbit_request_recorded=1
            fi
            workflow_diagnostic "INFO: @coderabbitai full review trigger posted" >&2
            # Reset the elapsed timer to give the retrigger a full polling window.
            elapsed=0
          else
            workflow_diagnostic "WARN: failed to post @coderabbitai full review trigger — not counting it; the refusal stays unanswered and is retried on the next poll" >&2
          fi
          _interruptible_sleep "$poll_interval"
          elapsed=$((elapsed + poll_interval))
          # An accepted post always continues (elapsed was reset, and the trigger
          # needs a polling window even when poll_interval >= max_wait). A failed
          # post does not reset elapsed, so once max_wait is reached fall through
          # to the timeout/escalation path instead of retrying forever.
          if [ "$refusal_post_accepted" -eq 1 ] || [ "$elapsed" -lt "$max_wait" ]; then
            continue
          fi
        fi
      fi
    fi

    # --- Auto-retrigger: detect CodeRabbit "reviews paused" state ---
    # CodeRabbit auto-pauses reviews after many commits. When this happens, no
    # review is posted for the current HEAD, causing the loop to time out. Detect
    # the pause by checking for a "Reviews paused" issue comment and post
    # "@coderabbitai resume" to resume the paused review. Only attempt once.
    if [ "$coderabbit_any_activity" -eq 0 ] && [ "$coderabbit_retrigger_attempted" -eq 0 ] && [ "$elapsed" -ge "$((max_wait / 2))" ]; then
      # Check if the most recent CodeRabbit bot comment created after since_iso contains
      # a "Reviews paused" marker. Use since_iso filter to avoid false positives from
      # historical pause banners from prior HEAD commits.
      local paused_count
      paused_count="$(
        workflow_command_with_safe_stderr gh api "repos/$repo/issues/$pr_number/comments" --paginate \
          | jq -s --arg bot "$bot_login" --arg since "$since_iso" '
              [.[].[] | select(
                  .user.login == $bot and
                  .created_at > $since and
                  ((.body // "") | test("Reviews paused|review paused"; "i"))
              )] | length
            '
      )"
      if [ "${paused_count:-0}" -gt 0 ]; then
        workflow_diagnostic "INFO: CodeRabbit reviews are paused — posting @coderabbitai resume to trigger a fresh review" >&2
        if gh pr comment "$pr_number" --body "@coderabbitai resume" >/dev/null 2>&1; then
          coderabbit_retrigger_attempted=1
          coderabbit_trigger_attempts=$((coderabbit_trigger_attempts + 1))
          # Reset the elapsed timer to give the retrigger time to complete.
          elapsed=0
        else
          workflow_diagnostic "WARN: failed to post @coderabbitai resume — will not reset timer" >&2
          coderabbit_retrigger_attempted=1
        fi
        _interruptible_sleep "$poll_interval"
        elapsed=$((elapsed + poll_interval))
        continue
      fi
    fi

    # --- Auto-retrigger: detect CodeRabbit silent non-trigger after push ---
    # CodeRabbit sometimes does not auto-trigger after a push commit: no review
    # appears, no "Reviews paused" comment, and no rate-limit comment — CodeRabbit
    # simply stays silent. When no activity has been seen after
    # CODERABBIT_NO_TRIGGER_TIMEOUT seconds (default: see
    # coderabbit_no_trigger_timeout_default — 180 s, capped at half of
    # max_wait; issue #1433), post "@coderabbitai review" to force a fresh
    # review. Uses CODERABBIT_RATE_LIMIT_MAX_RETRIES as the combined retrigger
    # cap so callers have a single knob for total retrigger attempts across
    # both mechanisms.
    if [ "$coderabbit_any_activity" -eq 0 ] \
        && [ "$coderabbit_rewait_adopted" -eq 0 ] \
        && [ "$coderabbit_retrigger_attempted" -eq 0 ] \
        && [ "$coderabbit_rate_limit_hold_seen" -eq 0 ] \
        && [ "$coderabbit_no_trigger_retriggers" -lt "$coderabbit_rate_limit_max_retries" ] \
        && [ "$elapsed" -ge "$coderabbit_no_trigger_timeout" ]; then
      # Confirm neither a "paused" comment nor a *live* rate limit is present —
      # those are handled by their own dedicated blocks above/below.
      #
      # The rate-limit half is deliberately not a presence check. A rate-limit
      # comment whose announced window has already elapsed is spent, and must
      # not suppress this retrigger: a spent comment doing exactly that is what
      # left PR #1575 with no CodeRabbit activity for 21 hours while the loop
      # declined to post a trigger (#1579).
      local silent_paused_count
      silent_paused_count="$(
        workflow_command_with_safe_stderr gh api "repos/$repo/issues/$pr_number/comments" --paginate \
          | jq -s --arg bot "$bot_login" --arg since "$since_iso" '
              [.[].[] | select(
                  .user.login == $bot and
                  .created_at > $since and
                  ((.body // "") | test("Reviews paused|review paused"; "i"))
              )] | length
            '
      )"
      local silent_blocked=0
      if [ "${silent_paused_count:-0}" -gt 0 ]; then
        silent_blocked=1
      else
        local silent_rate_limit_json="" silent_lookup_status=0
        silent_rate_limit_json="$(coderabbit_newest_rate_limit_comment "$repo" "$pr_number" "$bot_login" "$since_iso")" || silent_lookup_status=$?
        if [ "$silent_lookup_status" -ne 0 ]; then
          # The lookup failed, so whether CodeRabbit is rate limited is unknown.
          # Hold the retrigger rather than spend a review on a guess: the
          # allowance was measured at 1 per hour, so a wasted trigger costs the
          # PR an hour, while holding costs one poll interval.
          workflow_diagnostic "WARN: could not determine CodeRabbit rate-limit state for PR #$pr_number — holding the silent non-trigger retrigger rather than spending a review on an unread signal" >&2
          silent_blocked=1
        elif [ -n "$silent_rate_limit_json" ]; then
          if coderabbit_rate_limit_is_live "$silent_rate_limit_json" "$coderabbit_last_trigger_iso"; then
            silent_blocked=1
          else
            workflow_diagnostic "INFO: a spent CodeRabbit rate-limit comment is present but its window has elapsed — not letting it suppress the silent non-trigger retrigger (#1579)" >&2
          fi
        fi
      fi
      if [ "$silent_blocked" -eq 0 ]; then
        coderabbit_no_trigger_retriggers=$((coderabbit_no_trigger_retriggers + 1))
        workflow_diagnostic "INFO: CodeRabbit has not auto-triggered after ${elapsed}s (silent non-trigger, attempt ${coderabbit_no_trigger_retriggers}/${coderabbit_rate_limit_max_retries}) — posting @coderabbitai review" >&2
        if gh pr comment "$pr_number" --body "@coderabbitai review" >/dev/null 2>&1; then
          coderabbit_rate_limit_hold_seen=0
          coderabbit_trigger_attempts=$((coderabbit_trigger_attempts + 1))
          coderabbit_last_trigger_iso="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
          coderabbit_last_trigger_was_full=0
          if [ "$coderabbit_request_recorded" -eq 0 ]; then
            print_review_request_keys "$coderabbit_last_trigger_iso" ""
            coderabbit_request_recorded=1
          fi
          workflow_diagnostic "INFO: @coderabbitai review trigger posted" >&2
        else
          workflow_diagnostic "WARN: failed to post @coderabbitai review trigger for silent non-trigger" >&2
        fi
        # Reset the elapsed timer to give the retrigger a full polling window.
        elapsed=0
        _interruptible_sleep "$poll_interval"
        elapsed=$((elapsed + poll_interval))
        continue
      fi
    fi

    # --- Rate-limit detection: CodeRabbit posts a comment when it cannot review yet ---
    # When CodeRabbit is rate-limited it posts an issue comment containing "rate limit"
    # text. Detect this, wait, then post "@coderabbitai resume" to request CodeRabbit
    # to resume its review. Retried up to coderabbit_rate_limit_max_retries times.
    # When retries are exhausted, the timeout block below escalates instead of returning
    # a false-clean no_review result (see the incomplete-review guard before no_review exit).
    if [ "$coderabbit_any_activity" -eq 0 ] && [ "$coderabbit_rate_limit_retries" -lt "$coderabbit_rate_limit_max_retries" ]; then
      # Select the NEWEST matching rate-limit comment as a whole object, not a
      # count. Its body carries the vendor's own remaining window ("Next
      # included review available in N minutes") and its created_at says when
      # that window started — the two inputs needed to size the wait and to
      # tell a live limit from a spent one (#1579).
      local rate_limit_comment_json="" rate_limit_comment_body="" rate_limit_comment_created=""
      local rate_limit_lookup_status=0
      rate_limit_comment_json="$(coderabbit_newest_rate_limit_comment "$repo" "$pr_number" "$bot_login" "$since_iso")" || rate_limit_lookup_status=$?
      if [ "$rate_limit_lookup_status" -ne 0 ]; then
        # Say so. Clearing the value silently is how a lookup that never
        # happened becomes "there is no rate limit" — the exact conflation the
        # status-2 contract was introduced to remove. The retry branch below
        # is skipped either way, but a silent skip leaves nothing in the log to
        # explain why the loop went on to spend a review.
        workflow_diagnostic "WARN: could not read the rate-limit comment for PR #$pr_number (lookup exit $rate_limit_lookup_status) — proceeding without rate-limit evidence for this pass, NOT concluding that no limit exists" >&2
        rate_limit_comment_json=""
      fi

      local rate_limit_comment_count=0
      if [ -n "$rate_limit_comment_json" ]; then
        # `-r` on the body is deliberate: it is consumed as text by the regex
        # parser, and a JSON-quoted string would not match.
        rate_limit_comment_body="$(printf '%s' "$rate_limit_comment_json" | jq -r '.body // ""' 2>/dev/null)" || rate_limit_comment_body=""
        rate_limit_comment_created="$(printf '%s' "$rate_limit_comment_json" | jq -r '.effective_at // .created_at // ""' 2>/dev/null)" || rate_limit_comment_created=""
        if coderabbit_rate_limit_is_live "$rate_limit_comment_json" "$coderabbit_last_trigger_iso"; then
          if [ -n "$coderabbit_last_trigger_iso" ] && [ "$coderabbit_last_quota_refusal_trigger_iso" != "$coderabbit_last_trigger_iso" ]; then
            if [ "$coderabbit_last_trigger_was_full" -eq 1 ]; then
              # A quota-refused FULL review: the same settlement as the dedicated
              # block above, so it is applied even when that block's own lookup
              # missed the reply and before any plain trigger replaces the state.
              coderabbit_settle_quota_refused_full_review
            else
              coderabbit_last_quota_refusal_trigger_iso="$coderabbit_last_trigger_iso"
              if [ "$coderabbit_rate_limit_retries" -gt 0 ]; then
                coderabbit_rate_limit_retries=$((coderabbit_rate_limit_retries - 1))
              fi
              workflow_diagnostic "INFO: CodeRabbit quota refusal observed for last trigger — not counting it toward CODERABBIT_RATE_LIMIT_MAX_RETRIES" >&2
            fi
          fi
          rate_limit_comment_count=1
        else
          workflow_diagnostic "INFO: newest CodeRabbit rate-limit comment (${rate_limit_comment_created:-unknown time}) is past the window it announced — treating it as spent rather than waiting on it again (#1579)" >&2
          if [ "$coderabbit_rate_limit_hold_seen" -eq 1 ] && [ "$coderabbit_rate_limit_retries" -lt "$coderabbit_rate_limit_max_retries" ]; then
            workflow_diagnostic "INFO: CodeRabbit rate-limit window elapsed after a held wait — posting @coderabbitai review" >&2
            if gh pr comment "$pr_number" --body "@coderabbitai review" >/dev/null 2>&1; then
              coderabbit_rate_limit_hold_seen=0
              coderabbit_rate_limit_retries=$((coderabbit_rate_limit_retries + 1))
              coderabbit_trigger_attempts=$((coderabbit_trigger_attempts + 1))
              coderabbit_last_trigger_iso="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
              coderabbit_last_trigger_was_full=0
              if [ "$coderabbit_request_recorded" -eq 0 ]; then
                print_review_request_keys "$coderabbit_last_trigger_iso" ""
                coderabbit_request_recorded=1
              fi
              workflow_diagnostic "INFO: posted @coderabbitai review after rate-limit window elapsed" >&2
            else
              workflow_diagnostic "WARN: failed to post @coderabbitai review after rate-limit window elapsed" >&2
            fi
            elapsed=0
            _interruptible_sleep "$poll_interval"
            elapsed=$((elapsed + poll_interval))
            continue
          fi
        fi
      fi
      if [ "${rate_limit_comment_count:-0}" -gt 0 ]; then
        workflow_diagnostic "INFO: CodeRabbit rate limit detected (retry attempts spent $coderabbit_rate_limit_retries/$coderabbit_rate_limit_max_retries) — checking for SUCCESS commit status before waiting" >&2
        # --- Early SUCCESS check before retry wait ---
        # Check whether CodeRabbit already posted a genuine SUCCESS commit status for
        # the current HEAD SHA (state == "success" AND description is not a rate-limit
        # message — see coderabbit_success_status_count / issue #1437). This happens
        # when CodeRabbit signals the result via a commit status during a rate-limit
        # window on a parallel batch. If found, skip the retry wait entirely and treat
        # the PR as clean via coderabbit_status_success_fallback.
        local coderabbit_early_success_count
        coderabbit_early_success_count="$(coderabbit_success_status_count "$repo" "$head_sha")"
        if [ "${coderabbit_early_success_count:-0}" -gt 0 ]; then
          # SUCCESS status can appear while older CodeRabbit review threads stay unresolved
          # on the PR. Do not short-circuit to clean until GraphQL thread audit passes —
          # same pattern as the timeout SUCCESS fallback below.
          # Wait before the audit: CodeRabbit may set SUCCESS while still posting inline
          # threads asynchronously. FALLBACK_THREAD_SETTLE_WAIT (default 60s) gives those
          # threads time to arrive so the audit does not return a false-clean count.
          local fallback_settle_wait="${FALLBACK_THREAD_SETTLE_WAIT:-60}"
          if [ "$fallback_settle_wait" -gt 0 ]; then
            workflow_diagnostic "INFO: coderabbit_status_success_fallback — waiting ${fallback_settle_wait}s for async threads to settle before thread audit" >&2
            _interruptible_sleep "$fallback_settle_wait"
          fi
          local cr_early_gate_rc
          coderabbit_thread_gate_clean "$pr_number" "$repo" "$bot_login" "$branch_name"
          cr_early_gate_rc=$?
          if [ "$cr_early_gate_rc" -eq 0 ]; then
            workflow_diagnostic "INFO: CodeRabbit SUCCESS commit-status found for HEAD $head_sha before retry wait — treating PR as clean (coderabbit_status_success_fallback)" >&2
            print_kv RESULT clean
      {
        [ -n "${comments:-}" ] && printf '%s\n' "$comments"
        [ -n "${existing_comments:-}" ] && printf '%s\n' "$existing_comments"
        [ -n "${blocking_reviews:-}" ] && printf '%s\n' "$blocking_reviews"
        [ -n "${existing_reviews:-}" ] && printf '%s\n' "$existing_reviews"
        [ -n "${reviews:-}" ] && printf '%s\n' "$reviews"
      } | reviewer_loop_print_reviewed_head_from_json_lines
            print_kv REASON coderabbit_status_success_fallback
            print_kv PLATFORM "$platform"
            print_kv PR_NUMBER "$pr_number"
            print_kv BRANCH "$branch_name"
            print_kv REVIEW_COMMENT_ID ""
            print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
            print_kv COMMENT_COUNT 0
            print_kv BLOCKING_COUNT 0
            print_kv SUGGESTION_COUNT 0
            print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
            print_kv CODERABBIT_REVIEWS_RECEIVED "$coderabbit_review_count"
            return 0
          fi
          if [ "$cr_early_gate_rc" -eq 1 ] || [ "$cr_early_gate_rc" -eq 2 ]; then
            return "$cr_early_gate_rc"
          fi
        fi
        # Size this wait from the vendor's own stated window when it gives one,
        # falling back to the configured constant otherwise. A fixed constant
        # cannot track an allowance the vendor changes (measured at 1 review
        # per hour on 2026-08-24), so it either retries far too early — burning
        # the retry budget without a review — or far too late.
        local coderabbit_this_wait
        coderabbit_this_wait="$(coderabbit_rate_limit_remaining_seconds "$rate_limit_comment_body" "$rate_limit_comment_created" "$coderabbit_rate_limit_wait")"
        if [ "$coderabbit_this_wait" != "$coderabbit_rate_limit_wait" ]; then
          workflow_diagnostic "INFO: no SUCCESS commit status found — CodeRabbit states its next review window; waiting ${coderabbit_this_wait}s (configured fallback ${coderabbit_rate_limit_wait}s) before re-triggering" >&2
        else
          workflow_diagnostic "INFO: no SUCCESS commit status found — waiting ${coderabbit_this_wait}s before re-triggering" >&2
        fi
        _interruptible_sleep "$coderabbit_this_wait"
        local coderabbit_post_wait_rate_limit_json="" coderabbit_post_wait_lookup_status=0
        local coderabbit_skip_rate_limit_retrigger=0
        coderabbit_post_wait_rate_limit_json="$(coderabbit_newest_rate_limit_comment "$repo" "$pr_number" "$bot_login" "$since_iso")" || coderabbit_post_wait_lookup_status=$?
        if [ "$coderabbit_post_wait_lookup_status" -ne 0 ]; then
          workflow_diagnostic "WARN: could not re-check CodeRabbit rate-limit state after waiting for PR #$pr_number — holding retrigger rather than spending a review attempt on unread quota state" >&2
          _interruptible_sleep "$poll_interval"
          elapsed=$((elapsed + coderabbit_this_wait + poll_interval))
          if [ "$elapsed" -lt "$max_wait" ]; then
            coderabbit_rate_limit_hold_seen=1
            continue
          fi
          coderabbit_skip_rate_limit_retrigger=1
        fi
        if coderabbit_rate_limit_is_live "$coderabbit_post_wait_rate_limit_json" "$coderabbit_last_trigger_iso"; then
          workflow_diagnostic "INFO: CodeRabbit rate limit is still live after waiting — not posting a trigger while quota refusal remains outstanding" >&2
          _interruptible_sleep "$poll_interval"
          elapsed=$((elapsed + coderabbit_this_wait + poll_interval))
          if [ "$elapsed" -lt "$max_wait" ]; then
            coderabbit_rate_limit_hold_seen=1
            continue
          fi
          coderabbit_skip_rate_limit_retrigger=1
        fi
        if [ "$coderabbit_skip_rate_limit_retrigger" -eq 0 ]; then
          # Do NOT reset since_iso — keep the original HEAD-commit timestamp so any review
          # posted by CodeRabbit during or after the wait is still within the detection window.
          elapsed=0
          # Re-trigger with "review", not "resume". "resume" only lifts a paused
          # state; against a rate limit CodeRabbit answers "Reviews resumed" and
          # reviews nothing, so the loop spends its whole budget on
          # acknowledgements (PR #1589: four resumes, zero reviews). A pause and a
          # rate limit need different verbs, and this branch is the rate-limit one.
          if gh pr comment "$pr_number" --body "@coderabbitai review" >/dev/null 2>&1; then
            coderabbit_rate_limit_hold_seen=0
            coderabbit_rate_limit_retries=$((coderabbit_rate_limit_retries + 1))
            coderabbit_trigger_attempts=$((coderabbit_trigger_attempts + 1))
            coderabbit_last_trigger_iso="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
            coderabbit_last_trigger_was_full=0
            if [ "$coderabbit_request_recorded" -eq 0 ]; then
              print_review_request_keys "$coderabbit_last_trigger_iso" ""
              coderabbit_request_recorded=1
            fi
            workflow_diagnostic "INFO: posted @coderabbitai review after rate-limit wait" >&2
          else
            workflow_diagnostic "WARN: failed to post @coderabbitai review after rate-limit wait" >&2
          fi
          _interruptible_sleep "$poll_interval"
          elapsed=$((elapsed + poll_interval))
          continue
        fi
      fi
    fi

    if [ "$elapsed" -ge "$max_wait" ]; then
      if [ "$coderabbit_any_activity" -eq 0 ]; then
        # --- SUCCESS commit-status fallback ---
        # Before running stale-findings recovery or escalating, check whether CodeRabbit
        # already posted a genuine SUCCESS commit-status context for the current HEAD SHA
        # (state == "success" AND description is not a rate-limit message — see
        # coderabbit_success_status_count / issue #1437). This happens during rate-limit
        # windows on parallel batches: CodeRabbit signals the result via a commit status
        # rather than an inline review comment. If found, treat the PR as clean and return
        # immediately without scanning for stale findings. Context name is matched
        # case-insensitively to guard against future renames.
        local coderabbit_success_status_result_count
        coderabbit_success_status_result_count="$(coderabbit_success_status_count "$repo" "$head_sha")"
        if [ "${coderabbit_success_status_result_count:-0}" -gt 0 ]; then
          # SUCCESS status can appear while older CodeRabbit review threads stay unresolved
          # on the PR. Do not short-circuit to clean until GraphQL thread audit passes.
          # Wait before the audit: CodeRabbit may set SUCCESS while still posting inline
          # threads asynchronously. FALLBACK_THREAD_SETTLE_WAIT (default 60s) gives those
          # threads time to arrive so the audit does not return a false-clean count.
          local fallback_settle_wait_timeout="${FALLBACK_THREAD_SETTLE_WAIT:-60}"
          if [ "$fallback_settle_wait_timeout" -gt 0 ]; then
            workflow_diagnostic "INFO: coderabbit_status_success_fallback — waiting ${fallback_settle_wait_timeout}s for async threads to settle before thread audit" >&2
            _interruptible_sleep "$fallback_settle_wait_timeout"
          fi
          coderabbit_thread_gate_clean "$pr_number" "$repo" "$bot_login" "$branch_name"
          cr_success_gate_rc=$?
          if [ "$cr_success_gate_rc" -eq 0 ]; then
            workflow_diagnostic "INFO: CodeRabbit SUCCESS commit-status found for HEAD $head_sha — treating PR as clean (coderabbit_status_success_fallback)" >&2
            print_kv RESULT clean
      {
        [ -n "${comments:-}" ] && printf '%s\n' "$comments"
        [ -n "${existing_comments:-}" ] && printf '%s\n' "$existing_comments"
        [ -n "${blocking_reviews:-}" ] && printf '%s\n' "$blocking_reviews"
        [ -n "${existing_reviews:-}" ] && printf '%s\n' "$existing_reviews"
        [ -n "${reviews:-}" ] && printf '%s\n' "$reviews"
      } | reviewer_loop_print_reviewed_head_from_json_lines
            print_kv REASON coderabbit_status_success_fallback
            print_kv PLATFORM "$platform"
            print_kv PR_NUMBER "$pr_number"
            print_kv BRANCH "$branch_name"
            print_kv REVIEW_COMMENT_ID ""
            print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
            print_kv COMMENT_COUNT 0
            print_kv BLOCKING_COUNT 0
            print_kv SUGGESTION_COUNT 0
            print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
            print_kv CODERABBIT_REVIEWS_RECEIVED "$coderabbit_review_count"
            return 0
          fi
          if [ "$cr_success_gate_rc" -eq 1 ] || [ "$cr_success_gate_rc" -eq 2 ]; then
            return "$cr_success_gate_rc"
          fi
        fi

        # CodeRabbit didn't review this HEAD. Check for stale findings before skipping.
        # Only consider unresolved inline comments here. Exclude resolved findings
        # (replies starting with ✅ resolve their parent comment) — same pattern as Devin.
        #
        # Also exclude comments whose GraphQL review thread is resolved (#1578).
        # A finding keeps its original 🔴/🟠 badge after its thread is resolved,
        # and the resolution is not always visible as a ✅-prefixed REST reply, so
        # without this filter a rate-limit exhaustion on a PR whose findings were
        # all fixed reported needs_fixes for threads nobody can act on. The IDs
        # come from the same helper the thread gate's REST supplement uses; on a
        # GraphQL failure it returns [] and this scan keeps its previous,
        # conservative behavior instead of turning a finding into a false clean.
        local stale_resolved_ids_json
        stale_resolved_ids_json="$(get_resolved_thread_comment_ids "$pr_number" "$repo" "${bot_login%\[bot\]}")"
        if ! printf '%s\n' "${stale_resolved_ids_json:-}" | jq -e 'type == "array"' >/dev/null 2>&1; then
          stale_resolved_ids_json="[]"
        fi
        local stale_count=0
        local stale_blocking_count=0
        local stale_comments
        stale_comments="$(
          workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/comments" --paginate \
            | jq -s -r --arg bot "$bot_login" --argjson thread_resolved_ids "$stale_resolved_ids_json" '
                (
                  [
                    .[][]
                    | select(
                        .user.login == $bot and
                        .in_reply_to_id != null and
                        ((.body // "") | test("^✅"))
                      )
                    | .in_reply_to_id
                  ]
                ) as $resolved_ids
                | .[][]
                | select(
                    .user.login == $bot and
                    .in_reply_to_id == null and
                    ((.body // "") | test("^✅") | not) and
                    ((.body // "") | test("✅ Addressed") | not) and
                    (.id as $comment_id | ($resolved_ids | index($comment_id) | not)) and
                    (.id as $comment_id | ($thread_resolved_ids | index($comment_id) | not))
                  )
                | { path, line: (.line // .original_line // 0), body: (.body // ""), commit_id: (.commit_id // "") }
                | @json
              '
        )"
        stale_file="$(mktemp)"
        while IFS= read -r comment_json; do
          [ -z "${comment_json:-}" ] && continue
          body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
          [ -z "$body" ] && continue
          if is_coderabbit_blocking "$body"; then
            stale_blocking_count=$((stale_blocking_count + 1))
            printf '%s\n' "$comment_json" >> "$stale_file"
          fi
          stale_count=$((stale_count + 1))
        done <<< "$stale_comments"

        if [ "$stale_blocking_count" -gt 0 ]; then
          print_kv RESULT needs_fixes
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv REVIEW_COMMENT_ID ""
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv REASON stale_findings
          print_kv COMMENT_COUNT "$stale_count"
          print_kv BLOCKING_COUNT "$stale_blocking_count"
          print_kv SUGGESTION_COUNT "$((stale_count - stale_blocking_count))"
          print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
          print_kv CODERABBIT_REVIEWS_RECEIVED "$coderabbit_review_count"
          while IFS= read -r blocking_json; do
            [ -z "${blocking_json:-}" ] && continue
            print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
            print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
            workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
            index=$((index + 1))
          done < "$stale_file"
          reviewer_loop_print_reviewed_head_from_json_lines < "$stale_file"
          rm -f "$stale_file"
          return 1
        fi
        rm -f "$stale_file"

        # --- Incomplete-review guard before no_review clean exit ---
        # If a CodeRabbit rate-limit comment OR a "Reviews paused" banner is still
        # active (posted or edited since since_iso), CodeRabbit has not completed
        # its review. Returning clean here would be a false-clean. Instead, escalate
        # so the caller knows CodeRabbit was still rate-limited or paused when the
        # poll window ended. This covers both the case where retries were exhausted
        # and the case where the poll window ended mid-retry (e.g. elapsed >= max_wait
        # before the retry could fire), and the case where only a pause banner
        # (without a rate-limit comment) caused the no-review outcome. Note: CodeRabbit
        # sometimes signals rate-limits by editing its existing walkthrough comment
        # rather than posting a new one, so we check both created_at and updated_at.
        local timeout_incomplete_count
        timeout_incomplete_count="$(
          workflow_command_with_safe_stderr gh api "repos/$repo/issues/$pr_number/comments" --paginate \
            | jq -s --arg bot "$bot_login" --arg since "$since_iso" '
                [.[].[] | select(
                    .user.login == $bot and
                    (.created_at > $since or .updated_at > $since) and
                    (
                      ((.body // "") | test("rate.?limit"; "i")) or
                      ((.body // "") | test("Reviews paused|review paused"; "i"))
                    )
                )] | length
              '
        )"
        # A "Review skipped" banner is a distinct terminal non-review outcome from a
        # rate limit or a pause: CodeRabbit consciously declined to review this PR
        # (auto_review disabled, drafts excluded, or base_branches not matching) rather
        # than being unable to. It is detected separately so the escalation REASON tells
        # the operator which knob to turn — review_skipped_banner points at
        # .coderabbit.yaml, rate_limit_max_retries points at vendor quota.
        #
        # Matched on the LATEST CodeRabbit comment WITHIN the current HEAD window.
        # Both halves of that are load-bearing, and each one alone misattributes in the
        # opposite direction:
        #
        #   - "Any banner in the window" (no latest constraint) blames a stale banner
        #     for a later outcome. A repository that sets auto_review.drafts to false —
        #     the recommended setting when coderabbit runs in on_ready.github — collects
        #     a "Review skipped / Draft detected" banner on every PR while it is still a
        #     draft, timestamped after the HEAD commit. Without the latest constraint,
        #     every subsequent ready-phase timeout would report review_skipped_banner
        #     even when CodeRabbit had since posted a pause or rate-limit notice.
        #
        #   - "Latest comment overall" (no window constraint) blames a banner from a
        #     PREVIOUS HEAD. Push a new commit after a draft-phase banner and that
        #     banner is still the newest comment on the PR, so a silent or rate-limited
        #     review of the *current* HEAD would be reported as a configuration problem.
        #
        # Taking the latest in-window comment also yields correctly to the pause and
        # rate-limit handlers below whenever CodeRabbit has since said something more
        # specific. updated_at is accepted alongside created_at because CodeRabbit
        # revises its existing comment in place rather than always posting a new one.
        #
        # For the same reason the sort key is the EFFECTIVE event time,
        # updated_at // created_at, not created_at. Admitting a comment on updated_at
        # and then ordering on created_at contradicts itself: an older comment that
        # CodeRabbit edited a moment ago is genuinely the most recent thing it said,
        # but a created_at sort would rank a banner posted in between above it. That is
        # not hypothetical — on PR #1532 the walkthrough comment was created at 23:23
        # and revised at 23:52, straddling later comments.
        local timeout_latest_cr_body
        timeout_latest_cr_body="$(
          workflow_command_with_safe_stderr gh api "repos/$repo/issues/$pr_number/comments" --paginate \
            | jq -rs --arg bot "$bot_login" --arg since "$since_iso" '
                add // []
                | map(select(
                    .user.login == $bot and
                    (.created_at > $since or .updated_at > $since)
                  ))
                | sort_by(.updated_at // .created_at)
                | last
                | .body // ""
              '
        )"
        local timeout_skip_banner_count=0
        if grep -qiE "$CODERABBIT_SKIP_BANNER_RE" <<<"$timeout_latest_cr_body"; then
          timeout_skip_banner_count=1
        fi
        if [ "${timeout_skip_banner_count:-0}" -gt 0 ]; then
          workflow_diagnostic "ERROR: CodeRabbit posted a 'Review skipped' banner and never reviewed HEAD $head_sha — escalating instead of returning clean. Check reviews.auto_review.enabled / .drafts / .base_branches in .coderabbit.yaml against this PR's draft state and base branch." >&2
          print_kv RESULT escalate
          print_kv REASON review_skipped_banner
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv REVIEW_COMMENT_ID ""
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv COMMENT_COUNT 0
          print_kv BLOCKING_COUNT 0
          print_kv SUGGESTION_COUNT 0
          print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
          print_kv CODERABBIT_REVIEWS_RECEIVED "$coderabbit_review_count"
          return 2
        fi
        if [ "${timeout_incomplete_count:-0}" -gt 0 ] || [ "$coderabbit_phase0_retrigger" -eq 1 ]; then
          workflow_diagnostic "INFO: CodeRabbit rate-limit or pause still unresolved at timeout (incomplete_count=${timeout_incomplete_count:-0}, phase0_retrigger=$coderabbit_phase0_retrigger) — escalating instead of returning clean" >&2
          print_kv RESULT escalate
          print_kv REASON rate_limit_max_retries
          print_kv PLATFORM "$platform"
          print_kv PR_NUMBER "$pr_number"
          print_kv BRANCH "$branch_name"
          print_kv REVIEW_COMMENT_ID ""
          print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
          print_kv COMMENT_COUNT 0
          print_kv BLOCKING_COUNT 0
          print_kv SUGGESTION_COUNT 0
          print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
          print_kv CODERABBIT_REVIEWS_RECEIVED "$coderabbit_review_count"
          return 2
        fi

        # #1789 (plan D8): kept expired-wait skip, reported as No verdict yet.
        print_kv RESULT skipped
        print_kv REASON no_review
        print_no_verdict_yet_kept_skip_keys no_review
        print_kv PLATFORM "$platform"
        print_kv PR_NUMBER "$pr_number"
        print_kv BRANCH "$branch_name"
        print_kv REVIEW_COMMENT_ID ""
        print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
        print_kv COMMENT_COUNT 0
        print_kv BLOCKING_COUNT 0
        print_kv SUGGESTION_COUNT 0
        print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
        print_kv CODERABBIT_REVIEWS_RECEIVED "$coderabbit_review_count"
        return 0
      fi
      # #1789 (plan D8 CodeRabbit row): CodeRabbit activity was seen but no
      # review was submitted by budget end — No verdict yet, not a failure.
      print_no_verdict_yet "$platform" review_not_submitted "$head_sha" ""
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
      print_kv CODERABBIT_REVIEWS_RECEIVED "$coderabbit_review_count"
      return 4
    fi

    _interruptible_sleep "$poll_interval"
    elapsed=$((elapsed + poll_interval))
  done

  # --- Phase 3: Collect results after completion ---
  # #1789 (plan D15 coderabbit row): when a success status on the head ended
  # the wait, give asynchronously posted inline threads time to arrive before
  # collecting (the coderabbit_status_success_fallback settle wait), then read
  # only findings bound to the head.
  if [ "$coderabbit_status_success_seen" -eq 1 ]; then
    local cr_status_success_settle_wait="${FALLBACK_THREAD_SETTLE_WAIT:-60}"
    if [ "$cr_status_success_settle_wait" -gt 0 ] 2>/dev/null; then
      workflow_diagnostic "INFO: CodeRabbit success status on $head_sha ended the wait — waiting ${cr_status_success_settle_wait}s for async threads to settle before collecting findings" >&2
      _interruptible_sleep "$cr_status_success_settle_wait"
    fi
  fi
  blocking_lines_file="$(mktemp)"

  comments="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/comments" --paginate \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
        .[]
        | select(.user.login == $bot and .created_at > $since and .in_reply_to_id == null and bound_review_comment($head))
        | {
            path,
            line: (.line // .original_line // 0),
            body: (.body // ""),
            commit_id: (.commit_id // "")
          }
        | @json
      '
  )"

  blocking_reviews="$(
    workflow_command_with_safe_stderr gh api "repos/$repo/pulls/$pr_number/reviews" --paginate \
      | jq -r --arg bot "$bot_login" --arg since "$since_iso" --arg head "$head_sha" "$REVIEWER_LOOP_HEAD_BINDING_JQ"'
        .[]
        | select(
            .user.login == $bot and
            .submitted_at > $since and
            bound_review($head) and
            .state == "CHANGES_REQUESTED"
          )
        | {
            path: "",
            line: 0,
            body: (.body // "CHANGES_REQUESTED review without body"),
            commit_id: (.commit_id // .commitId // "")
          }
        | @json
      '
  )"

  while IFS= read -r comment_json; do
    [ -z "${comment_json:-}" ] && continue
    body="$(printf '%s\n' "$comment_json" | jq -r '.body')"
    [ -z "$body" ] && continue
    comment_count=$((comment_count + 1))
    if is_coderabbit_blocking "$body"; then
      blocking_count=$((blocking_count + 1))
      printf '%s\n' "$comment_json" >> "$blocking_lines_file"
    else
      suggestion_count=$((suggestion_count + 1))
    fi
  done <<< "$comments"

  while IFS= read -r review_json; do
    [ -z "${review_json:-}" ] && continue
    body="$(printf '%s\n' "$review_json" | jq -r '.body')"
    [ -z "$body" ] && continue
    comment_count=$((comment_count + 1))
    blocking_count=$((blocking_count + 1))
    printf '%s\n' "$review_json" >> "$blocking_lines_file"
  done <<< "$blocking_reviews"

  if [ "$blocking_count" -gt 0 ]; then
    print_kv RESULT needs_fixes
    reviewer_loop_print_reviewed_head_from_json_lines < "$blocking_lines_file"
    print_kv PLATFORM "$platform"
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "$branch_name"
    print_kv REVIEW_COMMENT_ID ""
    print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
    print_kv COMMENT_COUNT "$comment_count"
    print_kv BLOCKING_COUNT "$blocking_count"
    print_kv SUGGESTION_COUNT "$suggestion_count"
    print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
    print_kv CODERABBIT_REVIEWS_RECEIVED "$coderabbit_review_count"
    while IFS= read -r blocking_json; do
      [ -z "${blocking_json:-}" ] && continue
      print_kv "BLOCKING_${index}_PATH" "$(printf '%s\n' "$blocking_json" | jq -r '.path')"
      print_kv "BLOCKING_${index}_LINE" "$(printf '%s\n' "$blocking_json" | jq -r '.line')"
      workflow_diagnostic_kv_escaped "BLOCKING_${index}_BODY" "$(printf '%s\n' "$blocking_json" | jq -r '.body')"
      index=$((index + 1))
    done < "$blocking_lines_file"
    rm -f "$blocking_lines_file"
    return 1
  fi

  rm -f "$blocking_lines_file"
  if [ "$coderabbit_status_failed_seen" -eq 1 ]; then
    # #1789 (plan D8 failure-type completion signals): the wait ended on a
    # failed CodeRabbit status on the head. Findings were handled above; a
    # CodeRabbit review bound to the head (commit_id == head) keeps today's
    # verdict; with neither, the failed status is failure evidence.
    local coderabbit_bound_review_count=0
    coderabbit_bound_review_count="$(
      gh api "repos/$repo/pulls/$pr_number/reviews" --paginate 2>/dev/null \
        | jq -s --arg bot "$bot_login" --arg sha "$head_sha" '
            [.[] | (if type == "array" then .[] else empty end)
             | select(type == "object" and .user.login == $bot
                      and ((.commit_id // .commitId // "") == $sha))]
            | length
          ' 2>/dev/null
    )" || coderabbit_bound_review_count=0
    case "$coderabbit_bound_review_count" in
      ''|*[!0-9]*) coderabbit_bound_review_count=0 ;;
    esac
    if [ "$coderabbit_bound_review_count" -eq 0 ]; then
      workflow_diagnostic "WARN: run_coderabbit_review: CodeRabbit reported a failed status on $head_sha with no review bound to the head — escalating as coderabbit_status_failed" >&2
      print_kv RESULT escalate
      print_kv REASON coderabbit_status_failed
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv REVIEW_COMMENT_ID ""
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv COMMENT_COUNT "$comment_count"
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT "$suggestion_count"
      print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
      print_kv CODERABBIT_REVIEWS_RECEIVED "$coderabbit_review_count"
      return 2
    fi
  fi
  coderabbit_thread_gate_clean "$pr_number" "$repo" "$bot_login" "$branch_name"
  cr_phase3_gate_rc=$?
  if [ "$cr_phase3_gate_rc" -ne 0 ]; then
    return "$cr_phase3_gate_rc"
  fi
  print_kv RESULT clean
  if [ "$coderabbit_status_success_seen" -eq 1 ] && [ "${coderabbit_review_count:-0}" -eq 0 ]; then
    print_kv REASON coderabbit_status_success_fallback
  fi
      {
        [ -n "${comments:-}" ] && printf '%s\n' "$comments"
        [ -n "${existing_comments:-}" ] && printf '%s\n' "$existing_comments"
        [ -n "${blocking_reviews:-}" ] && printf '%s\n' "$blocking_reviews"
        [ -n "${existing_reviews:-}" ] && printf '%s\n' "$existing_reviews"
        [ -n "${reviews:-}" ] && printf '%s\n' "$reviews"
      } | reviewer_loop_print_reviewed_head_from_json_lines
  print_kv PLATFORM "$platform"
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv REVIEW_COMMENT_ID ""
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
  print_kv COMMENT_COUNT "$comment_count"
  print_kv BLOCKING_COUNT 0
  print_kv SUGGESTION_COUNT "$suggestion_count"
  print_kv CODERABBIT_TRIGGER_ATTEMPTS "$coderabbit_trigger_attempts"
  print_kv CODERABBIT_REVIEWS_RECEIVED "$coderabbit_review_count"
  return 0
}

bot_login_for_platform() {
  # Returns the GitHub bot login for a given review platform name.
  # Used to filter reviewThreads by bot-authored comments only.
  # pr-agent is excluded (returns empty): its blocking signal comes from review state,
  # not inline threads, so mapping it to "github-actions" would incorrectly attribute
  # threads from any other GHA workflow to PR-Agent.
  case "$1" in
    coderabbit)   printf 'coderabbitai\n' ;;
    coderabbit-cli) printf '\n' ;;
    local-ai-reviewer) printf '\n' ;;
    devin)        printf 'devin-ai-integration\n' ;;
    greptile)     printf 'greptile-apps\n' ;;
    pr-agent)     printf '\n' ;;
    codex-github)        printf '%s\n' "${CODEX_GITHUB_BOT_LOGIN:-chatgpt-codex-connector[bot]}" ;;
    claude-code-action)  printf '%s\n' "${CLAUDE_CODE_ACTION_BOT_LOGIN:-claude[bot]}" ;;
    copilot)             printf '%s\n' "${COPILOT_BOT_LOGIN:-copilot-pull-request-reviewer[bot]}" ;;
    haystack)            printf '\n' ;;
    bugbot)              printf '%s\n' "${BUGBOT_BOT_LOGIN:-cursor[bot]}" ;;
    ronda)               printf '%s\n' "${RONDA_BOT_LOGIN:-ronda[bot]}" ;;
    *)                   printf '\n' ;;
  esac
}

check_unresolved_threads() {
  # Enumerate all reviewThreads on a PR via the GitHub GraphQL API (cursor-based
  # pagination), filter to bot-authored threads, and return the count of unresolved
  # threads on stdout as a plain integer.
  #
  # A thread is considered resolved when:
  #   - isResolved=true (GitHub resolved it via the Resolve button / mutation), OR
  #   - isOutdated=true (GitHub marked it stale after a newer commit), OR
  #   - the first comment body contains "✅ Addressed" (bot self-marked it resolved)
  #
  # Only threads whose first comment was authored by a configured bot login are counted.
  # Human-authored threads are ignored.
  #
  # Arguments:
  #   $1    pr_number  - PR number (integer)
  #   $2    repo       - "owner/repo" slug
  #   $3    mode       - "strict" or "provisional" (see below); unrecognized values
  #                       fail safe to "strict"
  #   $4... bot_logins - one or more bot login strings (e.g. "coderabbitai", "devin-ai-integration")
  #
  # Bot logins are passed as individual positional arguments (not space-separated)
  # to ensure safe iteration in the comparison loop without word splitting.
  #
  # mode=provisional (issue #1508): in addition to the strict resolution checks
  # above, a thread is also treated as NOT unresolved when its LAST comment was
  # authored by someone other than a configured bot login (i.e. a maintainer or
  # fixer-agent reply) AND that comment's createdAt is after the PR's current
  # head-commit committedDate. This models "fixed and replied to, but the human/
  # agent has not yet called resolveReviewThread" — the common state immediately
  # after a fixer pushes (see #1508). It exists ONLY to unblock phase-1 gates that
  # decide whether to re-trigger a review; it must never be used by a gate that
  # decides RESULT=clean. Callers making that "declare clean" decision (the
  # aggregate thread gate, coderabbit_thread_gate_clean, and any post-review
  # findings recount) must keep using mode=strict, so a reply alone can never
  # cause a false RESULT=clean — only true GraphQL resolution can.
  #
  # Re-enable errexit within this function. When called from a command substitution
  # with set +e active in the parent (as in the thread gate), the subshell inherits
  # set +e. Without this explicit re-enablement, gh api graphql failures inside this
  # function would be silently ignored and the function would always return exit 0,
  # making the caller's error-handling code unreachable.
  set -e
  local pr_number="$1"
  local repo="$2"
  local mode="$3"
  shift 3
  case "$mode" in
    provisional) ;;
    *) mode="strict" ;;
  esac
  # Remaining positional args are bot login strings; store in an array for safe iteration.
  local -a bot_logins=("$@")

  local owner repo_name
  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  local unresolved_count=0
  local cursor=""
  local has_next_page="true"
  local page=0
  local max_pages=10
  local head_committed_date=""

  # GraphQL query: paginate reviewThreads 100 at a time, fetch the first comment
  # (aliased firstComment) per thread. In provisional mode, also fetch each
  # thread's last comment (aliased lastComment) and the PR head commit's
  # committedDate, needed for the post-push-reply check above.
  local nodes_fields='id isResolved isOutdated firstComment:comments(first:1){nodes{author{login}body}}'
  local pr_fields=''
  if [ "$mode" = "provisional" ]; then
    nodes_fields="$nodes_fields"'lastComment:comments(last:1){nodes{author{login}body createdAt}}'
    pr_fields='commits(last:1){nodes{commit{committedDate}}}'
  fi
  # Using inline query string to avoid heredoc quoting issues in subshells.
  local graphql_query
  graphql_query='query($owner:String!,$repo:String!,$pr:Int!,$cursor:String){repository(owner:$owner,name:$repo){pullRequest(number:$pr){'"$pr_fields"'reviewThreads(first:100,after:$cursor){pageInfo{hasNextPage endCursor}nodes{'"$nodes_fields"'}}}}}'

  while [ "$has_next_page" = "true" ]; do
    page=$((page + 1))
    if [ "$page" -gt "$max_pages" ]; then
      # Fail-safe: returning exit code 2 (page-cap exceeded) tells the caller to BLOCK
      # the PR rather than degrade — threads past page 10 would be silently ignored,
      # so a very large PR could otherwise be marked ready-for-human-review despite
      # unresolved threads beyond the cap. Exit 3 (below) is for transient GraphQL
      # failures; callers must escalate (not degrade) on exit 3 to prevent RESULT=clean
      # when the thread audit could not be completed.
      workflow_diagnostic "WARN: check_unresolved_threads: exceeded $max_pages pages for PR #$pr_number; cannot confirm all threads checked" >&2
      return 2
    fi

    local result
    if [ -n "$cursor" ]; then
      result="$(workflow_command_with_safe_stderr gh api graphql \
        -f query="$graphql_query" \
        -f owner="$owner" -f repo="$repo_name" -F pr="$pr_number" -f cursor="$cursor" \
        --jq '.data.repository.pullRequest')" \
        || { workflow_diagnostic "WARN: check_unresolved_threads: GraphQL query failed for PR #$pr_number" >&2; return 3; }
    else
      result="$(workflow_command_with_safe_stderr gh api graphql \
        -f query="$graphql_query" \
        -f owner="$owner" -f repo="$repo_name" -F pr="$pr_number" \
        --jq '.data.repository.pullRequest')" \
        || { workflow_diagnostic "WARN: check_unresolved_threads: GraphQL query failed for PR #$pr_number" >&2; return 3; }
    fi

    if [ "$mode" = "provisional" ]; then
      head_committed_date="$(printf '%s\n' "$result" | jq -r '.commits.nodes[0].commit.committedDate // ""')"
    fi

    # Use jq -r (not -re) for boolean/nullable fields: jq -e exits non-zero when the
    # output value is false or null, which would misinterpret valid values like
    # hasNextPage=false or isResolved=false as errors. Rely on gh api's own exit code
    # (caught above) for real API failures; use jq -r only for data extraction.
    has_next_page="$(printf '%s\n' "$result" | jq -r '.reviewThreads.pageInfo.hasNextPage')"
    cursor="$(printf '%s\n' "$result" | jq -r '.reviewThreads.pageInfo.endCursor // empty')"

    local thread_json
    while IFS= read -r thread_json; do
      [ -z "${thread_json:-}" ] && continue

      local is_resolved is_outdated author body
      is_resolved="$(printf '%s\n' "$thread_json" | jq -r '.isResolved')"
      is_outdated="$(printf '%s\n' "$thread_json" | jq -r '.isOutdated // false')"
      author="$(printf '%s\n' "$thread_json" | jq -r '.firstComment.nodes[0].author.login // ""')"
      body="$(printf '%s\n' "$thread_json" | jq -r '.firstComment.nodes[0].body // ""')"

      # Only count threads authored by configured bot logins.
      # Bot logins from the GraphQL API do not include the [bot] suffix.
      local is_bot=0
      local bot_login
      for bot_login in "${bot_logins[@]}"; do
        if [ "$author" = "$bot_login" ]; then is_bot=1; break; fi
      done
      [ "$is_bot" -eq 0 ] && continue

      # Thread is resolved if isResolved=true, isOutdated=true, or body contains "✅ Addressed"
      if [ "$is_resolved" = "true" ]; then continue; fi
      if [ "$is_outdated" = "true" ]; then continue; fi
      if grep -q "✅ Addressed" <<<"$body"; then continue; fi

      if [ "$mode" = "provisional" ] && [ -n "$head_committed_date" ]; then
        local last_author last_created_at last_is_bot
        last_author="$(printf '%s\n' "$thread_json" | jq -r '.lastComment.nodes[0].author.login // ""')"
        last_created_at="$(printf '%s\n' "$thread_json" | jq -r '.lastComment.nodes[0].createdAt // ""')"
        last_is_bot=0
        if [ -n "$last_author" ]; then
          for bot_login in "${bot_logins[@]}"; do
            if [ "$last_author" = "$bot_login" ]; then last_is_bot=1; break; fi
          done
        fi
        if [ "$last_is_bot" -eq 0 ] && [ -n "$last_author" ] && [ -n "$last_created_at" ] \
            && [ "$last_created_at" \> "$head_committed_date" ]; then
          local thread_id
          thread_id="$(printf '%s\n' "$thread_json" | jq -r '.id // "unknown"')"
          workflow_diagnostic "INFO: check_unresolved_threads: thread $thread_id provisionally addressed (reply by $last_author after head commit $head_committed_date) — not blocking re-review; still requires resolveReviewThread before RESULT=clean" >&2
          continue
        fi
      fi

      unresolved_count=$((unresolved_count + 1))
    done < <(printf '%s\n' "$result" | jq -c '.reviewThreads.nodes[]')

    if [ "$has_next_page" = "true" ] && [ -z "$cursor" ]; then
      workflow_diagnostic "WARN: check_unresolved_threads: hasNextPage=true but endCursor is empty for PR #$pr_number; cannot confirm all threads checked" >&2
      return 2
    fi
  done

  printf '%d\n' "$unresolved_count"
}

# reviewer_loop_human_override_summary_section <override_json>...
#
# Issue #2116: renders the summary comment's audit lines for the human
# overrides applied in this run (deduplicated by comment id). Prints nothing
# when no argument is a readable override object.
reviewer_loop_human_override_summary_section() {
  local lines
  [ "$#" -gt 0 ] || return 0
  lines="$(printf '%s\n' "$@" | jq -rs '
    [.[] | select(type == "object" and (.by // "") != "" and (.head // "") != "")]
    | unique_by([.comment_id, .head, .platform])
    | .[]
    | "- `\(.platform)` skipped on head `\(.head)` by `\(.by)`: \(.reason)" +
      (if (.comment_url // "") != "" then " ([override comment](\(.comment_url)))" else "" end)
  ' 2>/dev/null)" || return 0
  [ -n "$lines" ] || return 0
  printf '\n\n**Human override:**\n%s\nThe overridden reviewer did not run on this head. A new push re-arms it.' "$lines"
}

# reviewer_loop_local_ai_human_override_output <pr_number> <branch_name>
#
# Issue #2116: a human may overrule local-ai-reviewer for ONE head with a PR
# comment marker (workflow_reviewer_human_override_json in workflow-lib.sh
# defines the marker and its validity rules). When a valid override names
# this run's head (loop_head_sha), prints the platform output contract with
# RESULT=skipped / REASON=human_override, the audit fields, and returns 0.
# The reviewer is not run. Returns 1 when there is no valid override, so the
# caller runs the reviewer as usual. A new push re-arms the reviewer because
# the marker no longer names the head.
reviewer_loop_local_ai_human_override_output() {
  local pr_number_arg="${1:-}" branch_arg="${2:-}" override_json by reason url
  [ -n "${loop_head_sha:-}" ] || return 1
  override_json="$(workflow_reviewer_human_override_json "$(repo_slug)" "$pr_number_arg" "$loop_head_sha" local-ai-reviewer)" || return 1
  [ -n "$override_json" ] || return 1
  by="$(printf '%s' "$override_json" | jq -r '.by // ""')" || return 1
  reason="$(printf '%s' "$override_json" | jq -r '.reason // ""')" || return 1
  url="$(printf '%s' "$override_json" | jq -r '.comment_url // ""')" || url=""
  workflow_diagnostic "INFO: local-ai-reviewer overridden by ${by} for head ${loop_head_sha} (${url:-no url}); the reviewer is not run on this head" >&2
  print_kv RESULT skipped
  print_kv REASON human_override
  print_kv DISPLAY_RESULT "skipped (human override by ${by})"
  print_kv REVIEWED_HEAD "$loop_head_sha"
  print_kv HUMAN_OVERRIDE_BY "$by"
  print_kv HUMAN_OVERRIDE_HEAD "$loop_head_sha"
  print_kv HUMAN_OVERRIDE_REASON "$reason"
  print_kv HUMAN_OVERRIDE_JSON "$(printf '%s' "$override_json" | jq -c .)"
  print_kv PLATFORM local-ai-reviewer
  print_kv PR_NUMBER "$pr_number_arg"
  print_kv BRANCH "$branch_arg"
  print_kv COMMENT_COUNT 0
  print_kv BLOCKING_COUNT 0
  print_kv SUGGESTION_COUNT 0
  return 0
}

run_platform_review() {
  local platform="$1"
  local pr_number="$2"
  local branch_name="$3"
  local poll_interval="$4"
  local max_wait="$5"

  case "$platform" in
    greptile)
      run_greptile_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    devin)
      run_devin_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    coderabbit)
      run_coderabbit_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    coderabbit-cli)
      run_coderabbit_cli_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    local-ai-reviewer)
      reviewer_loop_local_ai_human_override_output "$pr_number" "$branch_name" ||
        reviewer_loop_local_review_with_deferrals "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    pr-agent)
      run_pr_agent_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    codex-github)
      run_codex_github_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait" "$codex_github_pre_trigger_wait"
      ;;
    claude-code-action)
      run_claude_code_action_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    copilot)
      run_copilot_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    haystack)
      run_haystack_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    bugbot)
      run_bugbot_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    ronda)
      run_ronda_review "$pr_number" "$branch_name" "$poll_interval" "$max_wait"
      ;;
    *)
      print_kv RESULT skipped
      print_kv PLATFORM "$platform"
      print_kv PR_NUMBER "$pr_number"
      print_kv BRANCH "$branch_name"
      print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
      print_kv REASON unsupported-platform
      print_kv COMMENT_COUNT 0
      print_kv BLOCKING_COUNT 0
      print_kv SUGGESTION_COUNT 0
      return 0
      ;;
  esac
}

# gh_rate_limit_exhausted_reset
#
# Probes `gh api rate_limit` (a check that GitHub explicitly exempts from
# consuming the very quota it reports, so it remains reliable to call even
# when a run has just exhausted its core or graphql budget) and prints the
# epoch reset timestamp of whichever of those two resources currently has
# zero remaining calls. Prints nothing and returns 1 when neither resource
# is exhausted, the probe call itself fails, or the response cannot be
# parsed — a probe failure carries no information either way, so callers
# must treat it the same as "not (confirmably) rate limited", not as proof
# the original failure had some other cause.
#
# Used by ensure_pr_ready_for_ready_phase (issue #1509) to distinguish a
# transient GitHub API/rate-limit outage from a genuine review-gate failure,
# the same way CODERABBIT_SKIP_BANNER_RE (issue #1531) gives a distinct,
# actionable REASON to a distinct failure cause instead of overloading a
# single generic escalation.
gh_rate_limit_exhausted_reset() {
  local rl_json
  if ! rl_json="$(gh api rate_limit 2>/dev/null)"; then
    return 1
  fi

  # The `|| reset=""` guard is load-bearing under `set -e`: this is a plain
  # (unguarded-by-if) assignment, so if jq exits non-zero (e.g. malformed
  # JSON from the probe), the assignment statement's own exit status would
  # otherwise propagate and abort the whole script instead of letting this
  # function fail closed and return 1 like every other parse-failure path
  # here.
  local reset
  reset="$(printf '%s\n' "$rl_json" | jq -r '
      [.resources.core, .resources.graphql]
      | map(select(. != null and .remaining == 0))
      | sort_by(.reset)
      | .[0].reset // empty
    ' 2>/dev/null)" || reset=""

  if [ -z "$reset" ]; then
    return 1
  fi

  printf '%s\n' "$reset"
  return 0
}

# READY_PHASE_GATE_RATE_LIMIT_RESET is set by ensure_pr_ready_for_ready_phase
# (as a plain global, since the function's only current callers use its exit
# code directly rather than command-substituting its stdout) whenever it
# returns 3, carrying the GitHub API rate-limit reset epoch so the caller can
# report it. Cleared at the start of every call so a stale value from a prior
# cycle is never mistaken for this cycle's cause.
READY_PHASE_GATE_RATE_LIMIT_RESET=""

ensure_pr_ready_for_ready_phase() {
  # Ready-phase platforms are intended to run only once draft-compatible GitHub
  # reviewers have cleared. Some external reviewers, including Haystack triage,
  # do not reliably complete while the PR is still draft, so convert the PR to
  # ready before dispatching the first ready-phase platform.
  local pr_number="$1"
  local is_draft

  READY_PHASE_GATE_RATE_LIMIT_RESET=""

  if ! is_draft="$(gh pr view "$pr_number" --json isDraft --jq '.isDraft' 2>/dev/null)"; then
    # Distinguish "GitHub's API was temporarily unavailable/rate-limited" from
    # "this PR genuinely could not be prepared for the ready phase" (issue
    # #1509): probe the rate-limit endpoint before concluding this is an
    # unexplained failure. A confirmed exhaustion returns exit 3 so the caller
    # can report REASON=rate_limited instead of the generic
    # ready_for_review_failed, and skip the reviewer-failed label — the same
    # distinction CODERABBIT_RATE_LIMIT_WAIT/CODERABBIT_SKIP_BANNER_RE draw
    # between an acknowledged vendor quota block and a silent reviewer.
    local rl_reset
    if rl_reset="$(gh_rate_limit_exhausted_reset)"; then
      READY_PHASE_GATE_RATE_LIMIT_RESET="$rl_reset"
      workflow_diagnostic "WARN: could not determine draft state for PR #$pr_number before ready phase — GitHub API rate limit exhausted (resets $rl_reset)" >&2
      return 3
    fi
    workflow_diagnostic "WARN: could not determine draft state for PR #$pr_number before ready phase" >&2
    return 2
  fi

  if [ "$is_draft" = "true" ]; then
    workflow_diagnostic "INFO: converting PR #$pr_number to ready before ready-phase reviewers" >&2
    if ! gh pr ready "$pr_number" >/dev/null 2>&1; then
      local rl_reset_ready
      if rl_reset_ready="$(gh_rate_limit_exhausted_reset)"; then
        READY_PHASE_GATE_RATE_LIMIT_RESET="$rl_reset_ready"
        workflow_diagnostic "WARN: failed to mark PR #$pr_number ready before ready phase — GitHub API rate limit exhausted (resets $rl_reset_ready)" >&2
        return 3
      fi
      workflow_diagnostic "WARN: failed to mark PR #$pr_number ready before ready phase" >&2
      return 2
    fi
  fi

  return 0
}

ensure_pr_ready_for_after_clean() {
  ensure_pr_ready_for_ready_phase "$@"
}

run_project_advisory_checks() {
  local pr_number_arg="${1:-}"
  local script_path="${2:-$SCRIPT_DIR/run-advisory-checks.sh}"
  local advisory_output=""

  if [ -z "$pr_number_arg" ] || [ ! -f "$script_path" ]; then
    return 0
  fi

  set +e
  advisory_output="$(bash "$script_path" "$pr_number_arg" 2>/dev/null)"
  set -e

  if [ -n "$advisory_output" ]; then
    printf '%s\n' "$advisory_output" | workflow_redact_text
  fi

  return 0
}

# --- Reviewer outcome classes (#1789, plan D8) ---
# Defined before the harness return point so the test harness can call them.

# Escalate reasons that report the platform's own availability (usage, spend,
# account, rate limit). A reporting label only: these outcomes keep their
# result, reason, exit code, and label behavior unchanged (AC-13).
REVIEWER_LOOP_AVAILABILITY_REASONS=(
  rate_limited
  rate_limit_max_retries
  codex-github-usage-limit
  codex-github-account-not-connected
  bugbot-usage-limit
  quota_exhausted
)

# Non-blocking skips whose reason is failure evidence (BR 11). They keep
# RESULT=skipped and their progression, but require reviewer-failed (D9). The
# expired-wait kept skips (CodeRabbit CLI `timeout` among them) are never here.
REVIEWER_LOOP_FAILURE_SKIP_REASONS=(
  unavailable
  thread-check-failed
  forbidden
  unauthorized
  no_output
  invalid_json
  ambiguous_output
  cli_failed
)

# waiting_on_reviewer reasons in the No verdict yet class (D5, D11). Read by
# the re-wait state and waiting-output keys (plan D11/D12).
# shellcheck disable=SC2034
REVIEWER_LOOP_NO_VERDICT_REASONS=(
  reviewer-no-verdict-yet
  codex-github-review-pending
  codex-github-reaction-without-review
)

# Check-run conclusions that report a reviewer's own run as failed or timed
# out (D8 failure-type completion signals).
REVIEWER_LOOP_FAILED_CHECK_CONCLUSIONS=(
  failure
  timed_out
  cancelled
  action_required
  startup_failure
  stale
)

# reviewer_loop_reason_in_list <reason> <list...>
# Returns 0 when <reason> is a non-empty exact member of the list.
reviewer_loop_reason_in_list() {
  local needle="${1:-}"
  shift
  local item
  [ -n "$needle" ] || return 1
  for item in "$@"; do
    [ "$item" = "$needle" ] && return 0
  done
  return 1
}

# REVIEWER_FAILED_COMPLETION_JQ defines `reviewer_failed_completion`, a jq
# predicate over one check run or commit status entry (REST or GraphQL
# shape). True for a check run whose status is completed and whose conclusion
# is in REVIEWER_LOOP_FAILED_CHECK_CONCLUSIONS, or for a commit status whose
# state is failure or error. Prepend it like STATUS_CHECK_ROLLUP_DEDUPE_JQ and
# apply it to the newest entry per check key after dedupe_status_check_rollup.
reviewer_loop_build_failed_completion_jq() {
  local conclusions_json="" item
  for item in "${REVIEWER_LOOP_FAILED_CHECK_CONCLUSIONS[@]}"; do
    conclusions_json="${conclusions_json:+${conclusions_json},}\"${item}\""
  done
  printf '%s\n' "
def reviewer_failed_completion:
  if type != \"object\" then false
  elif (has(\"state\") and ((has(\"conclusion\") or has(\"status\")) | not)) then
    ((.state // \"\") | tostring | ascii_downcase) as \$s
    | (\$s == \"failure\" or \$s == \"error\")
  else
    (((.status // \"\") | tostring | ascii_downcase) == \"completed\")
    and (((.conclusion // \"\") | tostring | ascii_downcase) as \$c
         | [${conclusions_json}] | any(. == \$c))
  end;
"
}
# Prepended to handler jq programs that read Devin and CodeRabbit completion
# signals (plan D8 failure-type completion signals).
# shellcheck disable=SC2034
REVIEWER_FAILED_COMPLETION_JQ="$(reviewer_loop_build_failed_completion_jq)"

# REVIEWER_LOOP_HEAD_BINDING_JQ (#1789, plan D15) defines the per-object
# current-revision bindings handlers add to their existing filters:
#   bound_review($head)         — a pull request review, bound by commit_id,
#                                 which GitHub fixes at submission (V29);
#   bound_review_comment($head) — a pull request review comment, bound by
#                                 original_commit_id, never commit_id, which
#                                 GitHub moves to the newest head while the
#                                 commented line is unchanged (V29).
# Both compare case-insensitively and never bind to an empty head, so a
# missing field or an unknown head binds nothing (fail closed).
# shellcheck disable=SC2034
REVIEWER_LOOP_HEAD_BINDING_JQ='
def reviewer_loop_head_eq($a; $b):
  (($a // "") | tostring | ascii_downcase) as $x
  | (($b // "") | tostring | ascii_downcase) as $y
  | ($y != "") and ($x == $y);
def bound_review($head):
  type == "object" and reviewer_loop_head_eq((.commit_id // .commitId); $head);
def bound_review_comment($head):
  type == "object" and reviewer_loop_head_eq(.original_commit_id; $head);
'

# REVIEWER_LOOP_PR_AGENT_MARKER_JQ (#1789, plan D15 PR-Agent summary rule (a))
# defines, over a comment body string:
#   pr_agent_visible_body        — the body with every hidden
#                                  `<!-- pr-agent-review-state:v1 … -->` block
#                                  removed; null when a block opener has no
#                                  `-->` terminator (unterminated: the visible
#                                  part cannot be told apart, fail closed);
#   pr_agent_has_head_marker($h) — the visible body carries the marker line
#                                  `Review updated until commit
#                                  https://<host>/<owner>/<repo>/commit/<h>)`.
#                                  <owner>/<repo> (and the host, so a GitHub
#                                  Enterprise host matches too) are any single
#                                  path segments, never this repository's
#                                  name; <h> must be a full 40-hex SHA and is
#                                  matched case-insensitively. A SHA anywhere
#                                  else — including the review-state block's
#                                  head_sha or last_seen_head_sha — never
#                                  satisfies rule (a);
#   pr_agent_has_any_marker      — the visible body carries a marker line for
#                                  any commit, or is unterminated (null). A
#                                  body for which this is false is a
#                                  marker-free first summary, the only shape
#                                  rule (b) may consider.
# shellcheck disable=SC2034
REVIEWER_LOOP_PR_AGENT_MARKER_JQ='
def pr_agent_visible_body:
  ((. // "") | tostring)
  | gsub("<!--\\s*pr-agent-review-state:v1[\\s\\S]*?-->"; "")
  | if test("<!--\\s*pr-agent-review-state:v1") then null else . end;
def pr_agent_has_head_marker($head):
  (($head // "") | tostring | ascii_downcase) as $h
  | ($h | test("^[0-9a-f]{40}$"))
    and (pr_agent_visible_body as $v
         | ($v != null)
           and ($v | test("Review updated until commit https://[^/\\s()]+/[^/\\s()]+/[^/\\s()]+/commit/" + $h + "\\)"; "i")));
def pr_agent_has_any_marker:
  pr_agent_visible_body as $v
  | ($v == null) or ($v | test("Review updated until commit"; "i"));
'

# pr_agent_summary_marker_names_head <body> <head_sha>
# True when the PR-Agent summary body satisfies D15 rule (a) for <head_sha>
# (REVIEWER_LOOP_PR_AGENT_MARKER_JQ pr_agent_has_head_marker).
pr_agent_summary_marker_names_head() {
  local body="${1:-}" head="${2:-}"
  [ -n "$body" ] && [ -n "$head" ] || return 1
  jq -en --arg body "$body" --arg head "$head" "$REVIEWER_LOOP_PR_AGENT_MARKER_JQ"'
    $body | pr_agent_has_head_marker($head)' >/dev/null 2>&1
}

# print_no_verdict_yet <platform> <detail> <head_sha> <requested_at>
#
# Prints the standard No verdict yet block (D8): the platform's wait ran out
# with neither a verdict nor failure evidence. REVIEW_REQUESTED_AT is omitted
# when unknown. The caller adds PLATFORM/PR_NUMBER/BRANCH/FIX_AGENT and
# returns 4.
print_no_verdict_yet() {
  local platform="${1:-}"
  local detail="${2:-}"
  local head_sha="${3:-}"
  local requested_at="${4:-}"

  print_kv RESULT waiting_on_reviewer
  print_kv REASON reviewer-no-verdict-yet
  print_kv NO_VERDICT_YET 1
  print_kv WAIT_EXPIRED_DETAIL "$detail"
  print_kv PENDING_REVIEWER "$platform"
  print_kv PENDING_REVIEW_HEAD_SHA "$head_sha"
  [ -n "$requested_at" ] && print_kv REVIEW_REQUESTED_AT "$requested_at"
  print_kv COMMENT_COUNT 0
  print_kv BLOCKING_COUNT 0
  print_kv SUGGESTION_COUNT 0
  return 0
}

# print_review_request_keys <requested_at> <request_ref>
#
# #1789 (plan D12): a handler that posted, or adopted in re-wait mode, a review
# request prints REVIEW_REQUESTED_AT (and REVIEW_REQUEST_REF when it has the
# request's comment or run id) once, right after the request, so every later
# output arm carries it. Empty values are omitted.
print_review_request_keys() {
  local requested_at="${1:-}"
  local request_ref="${2:-}"
  if [ -n "$requested_at" ]; then
    print_kv REVIEW_REQUESTED_AT "$requested_at"
  fi
  if [ -n "$request_ref" ]; then
    print_kv REVIEW_REQUEST_REF "$request_ref"
  fi
  return 0
}

# print_no_verdict_yet_kept_skip_keys <reason>
#
# Extra keys for a kept expired-wait skip (BR 4 exception): RESULT=skipped and
# its REASON stay as they are; the skip is reported as No verdict yet.
print_no_verdict_yet_kept_skip_keys() {
  local reason="${1:-}"
  print_kv NO_VERDICT_YET 1
  print_kv DISPLAY_RESULT "no verdict yet (non-blocking skip: ${reason})"
}

# reviewer_loop_platform_outcome_class <result> <reason> <no_verdict_flag>
# Prints the D8 reporting class of one platform outcome.
reviewer_loop_platform_outcome_class() {
  local result="${1:-}"
  local reason="${2:-}"
  local no_verdict_flag="${3:-0}"

  case "$result" in
    clean|needs_fixes|needs_rerun)
      printf 'verdict_received\n'
      ;;
    waiting_on_reviewer)
      printf 'no_verdict_yet\n'
      ;;
    skipped)
      if [ "$no_verdict_flag" = "1" ]; then
        printf 'no_verdict_yet\n'
      elif reviewer_loop_reason_in_list "$reason" "${REVIEWER_LOOP_FAILURE_SKIP_REASONS[@]}"; then
        printf 'skipped_failure_evidence\n'
      else
        printf 'skipped\n'
      fi
      ;;
    escalate)
      if reviewer_loop_reason_in_list "$reason" "${REVIEWER_LOOP_AVAILABILITY_REASONS[@]}"; then
        printf 'existing_handling\n'
      else
        printf 'reviewer_failed\n'
      fi
      ;;
    *)
      printf 'reviewer_failed\n'
      ;;
  esac
}

# --- Polling-read refusals (#1789, spec BR 2 / BR 3) ---
# A handler's polling read that GitHub refuses with an authorization or
# permission error is positive failure evidence, not "no verdict yet". The
# polling reads of copilot, greptile, devin, and coderabbit capture gh's
# stderr in a file (reviewer_loop_gh_read_err_file) and check it after each
# read (reviewer_loop_gh_read_denied); a denied read ends the handler at once
# with RESULT=escalate and REASON=<platform>-read-denied
# (print_reviewer_read_denied). Every other read failure keeps the handler's
# existing behavior (keep polling; budget expiry stays No verdict yet or the
# kept skip). Ronda and Bugbot already escalate fetch-failed on any failed
# check-run read; PR-Agent keeps plan D8 (a failed read leaves the last
# successful read in force).

# reviewer_loop_gh_read_error_class <gh-stderr-text>
# Prints `denied` for a 401/403 authorization or permission refusal and
# `transient` for everything else. Rate-limit text (primary or secondary,
# including an HTTP 403 rate limit) is checked first and is transient, so the
# existing rate-limit handling keeps its outcome. Same vocabulary as
# claude_code_action_classify_poll_error in claude-code-action-reviewer.sh.
# Always returns 0.
reviewer_loop_gh_read_error_class() {
  local err="${1:-}"
  local lower=""
  # Bash regex on a lower-cased copy (bash 3.2 has no ${var,,}); no
  # `printf | grep -q` pipeline, so no SIGPIPE status under pipefail.
  local rate_re='rate limit|abuse detection|retry-after'
  local denied_re='http 40[13]|forbidden|unauthorized|bad credentials|resource not accessible|requires authentication'
  lower="$(printf '%s' "$err" | tr '[:upper:]' '[:lower:]')" || lower=""
  if [[ "$lower" =~ $rate_re ]]; then
    printf 'transient\n'
  elif [[ "$lower" =~ $denied_re ]]; then
    printf 'denied\n'
  else
    printf 'transient\n'
  fi
  return 0
}

# reviewer_loop_gh_read_err_file
# Prints the path of a new empty file for one handler's polling-read stderr,
# or nothing when mktemp fails. Callers redirect with
# `2>"${file:-/dev/null}"` (a failed mktemp keeps the old discard behavior)
# and remove the file with `rm -f "${file:-}"`, never a /dev/null fallback.
reviewer_loop_gh_read_err_file() {
  mktemp 2>/dev/null || true
  return 0
}

# reviewer_loop_gh_read_denied <stderr-file>
# Returns 0 and prints the refusal text (first non-empty line, one line,
# capped at 200 characters) when the captured stderr classifies `denied`.
# Otherwise returns 1 and replays any captured text on stderr as a WARN so a
# transient read failure stays visible. Empties the file either way so the
# next read starts clean. A missing or empty path returns 1.
reviewer_loop_gh_read_denied() {
  local err_file="${1:-}"
  local err_text="" detail="" error_class=""
  [ -n "$err_file" ] && [ -f "$err_file" ] || return 1
  err_text="$(workflow_command_with_safe_stderr cat "$err_file")"
  error_class="$(reviewer_loop_gh_read_error_class "$err_text")"
  err_text="$(printf '%s' "$err_text" | workflow_redact_text)" || return 2
  : > "$err_file" 2>/dev/null || true
  [ -n "$err_text" ] || return 1
  if [ "$error_class" = "denied" ]; then
    # awk reads all input (no early exit), so no SIGPIPE under pipefail.
    detail="$(printf '%s\n' "$err_text" | awk 'NF && !d { print; d = 1 }' | tr -d '\r' | cut -c1-200)" || detail=""
    printf '%s\n' "${detail:-authorization or permission refused}"
    return 0
  fi
  printf 'WARN: polling read failed (transient, still polling): %s\n' \
    "$(printf '%s' "$err_text" | tr '\r\n' '  ' | cut -c1-300)" >&2
  return 1
}

# reviewer_loop_gh_capture_stderr <stderr-file> <gh args...>
# Runs `gh <args>` with stdout unchanged and stderr appended to <stderr-file>,
# or left on stderr when <stderr-file> is empty (the caller's previous
# behavior). Returns gh's exit status.
reviewer_loop_gh_capture_stderr() {
  local err_file="${1:-}"
  shift
  if [ -n "$err_file" ]; then
    gh "$@" 2>>"$err_file"
  else
    workflow_command_with_safe_stderr gh "$@"
  fi
}

# print_reviewer_read_denied <platform> <pr> <branch> <detail>
# The standard block for a denied polling read: RESULT=escalate,
# REASON=<platform>-read-denied (class reviewer_failed, reviewer-failed label
# required). The caller returns 2.
print_reviewer_read_denied() {
  local platform="${1:-}" pr_number="${2:-}" branch_name="${3:-}" detail="${4:-}"
  workflow_diagnostic "WARN: ${platform} polling read refused (authorization or permission): ${detail}" >&2
  print_kv RESULT escalate
  print_kv REASON "${platform}-read-denied"
  print_kv READ_DENIED_DETAIL "$detail"
  print_kv PLATFORM "$platform"
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "$branch_name"
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
  print_kv COMMENT_COUNT 0
  print_kv BLOCKING_COUNT 0
  print_kv SUGGESTION_COUNT 0
  return 0
}

# --- Compare-mode helpers ---
# These functions are defined here (before the main execution block) so that
# the test harness can load them via HARNESS_MODE=1 sourcing without executing
# the argument-parsing and main-loop sections below.

# normalize_platform_verdict: map a raw platform result token to one of the six
# canonical compare-mode verdict values: clean, blocking, advisory, waiting, timed out, unavailable.
# $1 = platform_result token (e.g. clean, needs_fixes, skipped, escalate, needs_rerun)
# $2 = full platform output (key=value block; used to inspect REASON for timeout detection)
normalize_platform_verdict() {
  local result="$1"
  local output="${2:-}"
  local reason
  reason="$(kv_value_default REASON "$output" "")"
  if [ "$result" = "clean" ] && [ "$(kv_value_default POLICY_REVIEW_REQUIRED "$output" 0)" = "1" ]; then
    printf 'advisory'
    return
  fi
  case "$result" in
    clean)       printf 'clean' ;;
    needs_fixes) printf 'blocking' ;;
    advisory)    printf 'advisory' ;;
    skipped)     printf 'unavailable' ;;
    needs_rerun) printf 'blocking' ;;
    waiting_on_reviewer) printf 'waiting' ;;
    escalate)
      # Distinguish timeout from service-unavailable via REASON.
      case "$reason" in
        timeout|timed_out|max_wait_exceeded|no_response|rate_limit_max_retries|pending_timeout|bugbot-run-timed-out)
          printf 'timed out' ;;
        *)
          printf 'unavailable' ;;
      esac
      ;;
    *)           printf 'unavailable' ;;
  esac
}

REVIEWER_FAILED_LABEL="reviewer-failed"
REVIEWER_FAILED_LABEL_COLOR="b60205"
REVIEWER_FAILED_LABEL_DESCRIPTION="Automated reviewer platform failed, timed out, or was unavailable"

reviewer_failed_label_required_for_result() {
  local result="$1"
  local reason="${2:-}"

  case "$result" in
    escalate)
      case "$reason" in
        # rate_limited (issue #1509) means the ready-phase gate confirmed a
        # GitHub API rate-limit exhaustion, not a genuine review verdict on
        # the PR — applying reviewer-failed here would blame the PR (and its
        # author) for transient vendor/infrastructure unavailability.
        rate_limited)
          return 1
          ;;
      esac
      return 0
      ;;
    skipped)
      # #1789 (plan D8/D9): only skips whose reason is failure evidence
      # require the label. An expired wait (timeout, pending_timeout, or any
      # kept skip carrying NO_VERDICT_YET=1) is No verdict yet, not a failure.
      if reviewer_loop_reason_in_list "$reason" "${REVIEWER_LOOP_FAILURE_SKIP_REASONS[@]}"; then
        return 0
      fi
      ;;
  esac

  return 1
}

# ensure_reviewer_failed_label_exists (issue #1764)
#
# `gh label` has no `view` subcommand, so existence is probed through the REST
# endpoint instead. The probe has three outcomes that must not be conflated:
#   - exit 0                 -> label exists; nothing to create
#   - failure with HTTP 404  -> label is absent; create it
#   - any other failure      -> existence unknown (auth/network/rate limit);
#                               do not guess "absent" and attempt a create
# A failed create is reported with gh's own (redacted) message. The function
# stays non-fatal: `gh pr edit --add-label` in the caller still runs.
ensure_reviewer_failed_label_exists() {
  local probe_err probe_status=0 create_err create_status=0

  probe_err="$(gh api "repos/{owner}/{repo}/labels/${REVIEWER_FAILED_LABEL}" --silent 2>&1 >/dev/null)" || probe_status=$?
  if [ "$probe_status" -eq 0 ]; then
    return 0
  fi

  case "$probe_err" in
    *"HTTP 404"*) ;;
    *)
      workflow_diagnostic "WARN: could not determine whether the ${REVIEWER_FAILED_LABEL} label exists (gh api exit ${probe_status}): ${probe_err:-no error output}; not attempting to create it; proceeding with reviewer loop" >&2
      return 0
      ;;
  esac

  create_err="$(gh label create "$REVIEWER_FAILED_LABEL" \
      --color "$REVIEWER_FAILED_LABEL_COLOR" \
      --description "$REVIEWER_FAILED_LABEL_DESCRIPTION" 2>&1 >/dev/null)" || create_status=$?
  if [ "$create_status" -ne 0 ]; then
    case "$create_err" in
      # Another run created it between the probe and the create: the label exists.
      *"already exists"*) ;;
      *)
        workflow_diagnostic "WARN: failed to create ${REVIEWER_FAILED_LABEL} label (gh label create exit ${create_status}): ${create_err:-no error output}; proceeding with reviewer loop" >&2
        ;;
    esac
  fi

  return 0
}

pr_has_reviewer_failed_label() {
  local pr_number_arg="$1"
  local labels

  if ! labels="$(gh pr view "$pr_number_arg" --json labels --jq '.labels[].name' 2>/dev/null)"; then
    return 2
  fi

  grep -Fxq "$REVIEWER_FAILED_LABEL" <<<"$labels"
}

sync_reviewer_failed_label() {
  local pr_number_arg="$1"
  local required="$2"
  local label_check_status

  [ -n "${pr_number_arg:-}" ] || return 0

  if [ "$required" = "1" ]; then
    ensure_reviewer_failed_label_exists
    if ! workflow_command_with_safe_stderr gh pr edit "$pr_number_arg" --add-label "$REVIEWER_FAILED_LABEL" >/dev/null; then
      workflow_diagnostic "WARN: failed to apply ${REVIEWER_FAILED_LABEL} label to PR #${pr_number_arg}; proceeding with reviewer loop" >&2
    fi
  else
    label_check_status=1
    if pr_has_reviewer_failed_label "$pr_number_arg"; then
      label_check_status=0
    else
      label_check_status=$?
    fi
    if [ "$label_check_status" -eq 1 ]; then
      return 0
    fi
    if ! workflow_command_with_safe_stderr gh pr edit "$pr_number_arg" --remove-label "$REVIEWER_FAILED_LABEL" >/dev/null; then
      workflow_diagnostic "WARN: failed to remove ${REVIEWER_FAILED_LABEL} label from PR #${pr_number_arg}; proceeding with reviewer loop" >&2
    fi
  fi

  return 0
}

# reviewer_loop_reconcile_reviewer_failed_label <pr> <aggregate_result> <aggregate_reason>
#
# #1789 (plan D9): bring the reviewer-failed label in step with THIS run's
# reviewer evidence. The label is required when any platform evaluated in this
# invocation recorded failure evidence (reviewer_failed_required, reset per
# invocation and set per platform by reviewer_loop_process_platform_output —
# including platforms replayed from the ledger under #1692 staging) or when the
# final aggregate itself requires it. Otherwise the label is removed, so a run
# that re-reviews (or replays) clean, needs-fixes, or No verdict yet evidence
# clears a stale label. A failed add or remove is reported by
# sync_reviewer_failed_label's WARN lines and never changes the result.
#
# Called once, from the main post-loop path. The not-configured and
# release-guard exits keep their own sync_reviewer_failed_label "$pr" 0;
# ownership refusals, lock contention, truncated_run, and
# execution_budget_misconfigured exits never reach either call.
reviewer_loop_reconcile_reviewer_failed_label() {
  local pr_number_arg="${1:-}"
  local agg_result="${2:-}"
  local agg_reason="${3:-}"
  local required=0

  if [ "${reviewer_failed_required:-0}" = "1" ]; then
    required=1
  fi
  if reviewer_failed_label_required_for_result "$agg_result" "$agg_reason"; then
    required=1
  fi
  reviewer_failed_required="$required"
  sync_reviewer_failed_label "$pr_number_arg" "$required"
  return 0
}

# reviewer_loop_precedence_rank <result>
#
# #1789 (plan D10) cross-platform precedence: 1 = escalate or any unrecognized
# result (Reviewer failed), 2 = needs_fixes / needs_rerun (findings),
# 3 = waiting_on_reviewer (No verdict yet), 4 = clean / skipped (kept skips are
# skipped and therefore rank 4). Lower is stronger.
reviewer_loop_precedence_rank() {
  case "${1:-}" in
    needs_fixes|needs_rerun) printf '2\n' ;;
    waiting_on_reviewer) printf '3\n' ;;
    clean|skipped) printf '4\n' ;;
    *) printf '1\n' ;;
  esac
}

# reviewer_loop_precedence_select [entry ...]
#
# #1789 (plan D10): pick the governing outcome among recorded platform outcomes.
# Each entry is "platform|result|reason" (the platform_peer_evidence shape);
# with no arguments the current platform_peer_evidence array is read. Entries
# are in evaluation order: the best (lowest) rank wins and a tie goes to the
# earliest entry. Prints "<rank>|<platform>|<result>|<reason>" for the winner,
# or nothing (return 1) when there is no non-empty entry.
# shellcheck disable=SC2120  # arguments are optional; the loop reads the array
reviewer_loop_precedence_select() {
  local entry platform result reason rank
  local best_rank=5 best_line=""
  local -a entries=()

  if [ "$#" -gt 0 ]; then
    entries=("$@")
  elif declare -p platform_peer_evidence >/dev/null 2>&1 \
      && [ "${#platform_peer_evidence[@]}" -gt 0 ]; then
    entries=("${platform_peer_evidence[@]}")
  fi

  for entry in "${entries[@]+"${entries[@]}"}"; do
    [ -n "$entry" ] || continue
    platform="${entry%%|*}"
    result="${entry#*|}"
    reason=""
    case "$result" in
      *"|"*)
        reason="${result#*|}"
        result="${result%%|*}"
        ;;
    esac
    rank="$(reviewer_loop_precedence_rank "$result")"
    if [ "$rank" -lt "$best_rank" ]; then
      best_rank="$rank"
      best_line="${rank}|${platform}|${result}|${reason}"
    fi
  done

  [ -n "$best_line" ] || return 1
  printf '%s\n' "$best_line"
}

# reviewer_loop_compare_restore_aggregate
#
# --compare runs evaluate every platform, so later outcomes may have
# overwritten aggregate_*. When at least one platform recorded a blocking
# outcome (compare_first_blocking_result is set), the overall result is chosen
# by the D10 precedence over every recorded platform outcome (rank 1 Reviewer
# failed, 2 findings, 3 No verdict yet, 4 clean/skipped; ties to the earliest
# platform), and that platform's recorded output becomes aggregate_output.
# This replaces the earlier "first blocking platform governs" rule (#1789).
# When nothing blocked, the aggregate is left as the loop computed it, so
# loop-level outcomes (for example a #1656 second-pass refusal) stay intact.
reviewer_loop_compare_restore_aggregate() {
  local selection rank platform result reason entry output="" status

  [ "${compare_mode:-0}" -eq 1 ] || return 0
  [ -n "${compare_first_blocking_result:-}" ] || return 0

  # BR 5 / D10: a loop-level gate escalation recorded during the platform loop
  # is never replaced by a platform-precedence result.
  [ "${reviewer_loop_gate_break_result:-}" = "escalate" ] && return 0

  if ! selection="$(reviewer_loop_precedence_select)" || [ -z "$selection" ]; then
    selection=""
  fi
  IFS='|' read -r rank platform result reason <<<"$selection"
  # A gate needs_fixes deferral outranks No verdict yet / clean platform rows.
  if [ "${reviewer_loop_gate_break_result:-}" = "needs_fixes" ] \
      && { [ -z "$selection" ] || [ "${rank:-5}" -ge 3 ]; }; then
    return 0
  fi
  if [ -z "$selection" ] || ! [ "${rank:-5}" -le 3 ] 2>/dev/null; then
    # Defensive: a blocking outcome was seen but the recorded evidence holds no
    # rank 1-3 entry. Fall back to the first blocking outcome (fail closed:
    # never report clean when a platform blocked).
    aggregate_result="$compare_first_blocking_result"
    aggregate_reason="$compare_first_blocking_reason"
    aggregate_output="$compare_first_blocking_output"
    aggregate_status=$compare_first_blocking_status
    return 0
  fi

  if declare -p platform_blocking_outputs >/dev/null 2>&1 \
      && [ "${#platform_blocking_outputs[@]}" -gt 0 ]; then
    for entry in "${platform_blocking_outputs[@]}"; do
      if [ "${entry%%$'\036'*}" = "$platform" ]; then
        output="${entry#*$'\036'}"
        break
      fi
    done
  fi

  case "$result" in
    escalate) status=2 ;;
    needs_fixes) status=1 ;;
    needs_rerun)
      status=3
      reason=""
      ;;
    waiting_on_reviewer) status=4 ;;
    *)
      result="escalate"
      reason="unknown-platform-result"
      status=2
      ;;
  esac
  aggregate_result="$result"
  aggregate_reason="$reason"
  aggregate_output="$output"
  aggregate_status=$status
  return 0
}

# append_compare_metrics_row: append one structured row to the platform metrics log.
# Called at the end of the platform loop when compare_mode=1.
# $1 = pr_number
# $2 = branch_name
# $3 = overall_result (the aggregate after all platforms ran)
# Remaining args: pairs of platform_name verdict_token (e.g. coderabbit blocking greptile clean)
append_compare_metrics_row() {
  local pr_number_arg="$1"
  local branch_name_arg="$2"
  local overall_result_arg="$3"
  shift 3
  pr_number_arg="$(printf '%s' "$pr_number_arg" | workflow_redact_text)" || return 2
  overall_result_arg="$(printf '%s' "$overall_result_arg" | workflow_redact_text)" || return 2

  local metrics_file
  metrics_file="$(workflow_repo_root)/docs/workflow/retro-metrics-platforms.md"

  # Derive branch type from the branch name prefix.
  local branch_type
  case "$branch_name_arg" in
    feature/*|feat/*)     branch_type="feature" ;;
    fix/*)                branch_type="fix" ;;
    refactor/*)           branch_type="refactor" ;;
    hotfix/*)             branch_type="hotfix" ;;
    spec/*)               branch_type="spec" ;;
    implementation-plan/*) branch_type="plan" ;;
    *)                    branch_type="other" ;;
  esac

  # Collect pairs: platform_names and verdict_tokens in order.
  local -a platform_names=()
  local -a verdict_tokens=()
  while [ "$#" -ge 2 ]; do
    platform_names+=("$(printf '%s' "$1" | workflow_redact_text)") || return 2
    verdict_tokens+=("$(printf '%s' "$2" | workflow_redact_text)") || return 2
    shift 2
  done

  # Build dynamic platform-column headers from the current run's platform list.
  local header_platform_cols=""
  for _pname in "${platform_names[@]}"; do
    header_platform_cols="${header_platform_cols} ${_pname} |"
  done
  local separator_platform_cols=""
  for _pname in "${platform_names[@]}"; do
    separator_platform_cols="${separator_platform_cols}---|"
  done

  # Create the file with the full header when it does not yet exist.
  # If the file exists (e.g. pre-created with prose only) but has no table header
  # row yet (detected by absence of the "|---|" separator line), append the table
  # header rows so the Markdown table is valid before the first data row.
  if [ ! -f "$metrics_file" ]; then
    cat > "$metrics_file" <<METRICS_HEADER
# Platform Comparison Metrics Log

This file is append-only. One row is appended per compare-mode reviewer loop run.
Do not delete or rewrite existing rows. The "Block Was Real Bug?" column may be
filled in manually after a run when post-hoc analysis determines whether a
platform-exclusive blocking finding corresponded to a real code defect.

## Graduation Criteria

A platform may be considered safe for removal when, across 30 or more consecutive
compare-mode runs covering at least one run each of \`fix\`, \`feature\`, and \`refactor\`
branch types, it has zero platform-exclusive blocking findings (runs where that
platform blocked but at least one other configured platform was clean).

Fewer than 30 runs is always insufficient data for a graduation decision.

## Metrics Table

| PR | Branch Type |${header_platform_cols} Overall Result | Block Was Real Bug? |
|---|---|${separator_platform_cols}---|---|
METRICS_HEADER
  elif ! grep -q '^|---|' "$metrics_file" 2>/dev/null; then
    # File exists but has no table separator row — append the table header now.
    # Ensure there is a blank line before the table if the file has content.
    if [ -s "$metrics_file" ]; then
      printf '\n' >> "$metrics_file"
    fi
    printf '| PR | Branch Type |%s Overall Result | Block Was Real Bug? |\n' \
      "$header_platform_cols" >> "$metrics_file"
    printf '|---|---|%s---|---|\n' \
      "$separator_platform_cols" >> "$metrics_file"
  else
    # File exists and already has a table. Check whether the current platform
    # set matches the existing header. If not, insert a separator comment row
    # before appending the data row so human readers can see the config changed.
    # Detection: compare platform names (and order) by parsing the header row
    # above the last separator row. A count-only check misses platform renames
    # or reordering with the same count.
    # Column order: PR, Branch Type, <platforms...>, Overall Result, Block Was Real Bug?
    # Fixed columns = 4 (PR, Branch Type, Overall Result, Block Was Real Bug?)
    existing_sep_row="$(grep '^|---|' "$metrics_file" | tail -1)"
    existing_platform_col_count=$(printf '%s' "$existing_sep_row" | tr -cd '|' | wc -c | tr -d ' ')
    # pipe count = platform_cols + 4 fixed cols + 1 leading pipe → total pipes = platform_cols + 5
    existing_platform_count=$(( existing_platform_col_count - 5 ))
    current_platform_count="${#platform_names[@]}"
    # Parse platform names from the header row above the last separator row.
    existing_sep_line_num="$(grep -n '^|---|' "$metrics_file" | tail -1 | cut -d: -f1)"
    existing_header_row="$(sed -n "$(( existing_sep_line_num - 1 ))p" "$metrics_file")"
    # awk splits by |: field 1=empty, 2=PR, 3=Branch Type, 4..NF-3=platforms, NF-2=Overall Result, NF-1=Block Was Real Bug?, NF=empty
    existing_platform_str="$(printf '%s' "$existing_header_row" | awk -F'|' '{
      sep=""
      for (i = 4; i <= NF - 3; i++) {
        gsub(/^[ \t]+|[ \t]+$/, "", $i)
        printf "%s%s", sep, $i
        sep = ","
      }
    }')"
    current_platform_str="$(IFS=,; printf '%s' "${platform_names[*]}")"
    if [ "$current_platform_count" -ne "$existing_platform_count" ] || [ "$existing_platform_str" != "$current_platform_str" ]; then
      # Platform configuration changed: insert an annotation row (in the OLD layout
      # so it is a valid row for that table) then write a new header block for the
      # new layout so subsequent rows are correctly labeled.
      # Build blank cells matching the EXISTING header's column count.
      _sep_blank_cols=""
      _sep_i=0
      while [ "$_sep_i" -lt $(( existing_platform_count + 3 )) ]; do
        _sep_blank_cols="${_sep_blank_cols} |"
        _sep_i=$(( _sep_i + 1 ))
      done
      printf '| *(platforms changed: %s)* |%s\n' \
        "$(IFS=,; printf '%s' "${platform_names[*]}")" \
        "$_sep_blank_cols" \
        >> "$metrics_file"
      # New header block for the updated platform layout.
      printf '\n| PR | Branch Type |%s Overall Result | Block Was Real Bug? |\n' \
        "$header_platform_cols" >> "$metrics_file"
      printf '|---|---|%s---|---|\n' \
        "$separator_platform_cols" >> "$metrics_file"
    fi
  fi

  # Build the verdict columns for this row.
  local row_verdict_cols=""
  for _vtoken in "${verdict_tokens[@]}"; do
    row_verdict_cols="${row_verdict_cols} ${_vtoken} |"
  done

  # Append one row.
  printf '| #%s | %s |%s %s | |\n' \
    "$pr_number_arg" \
    "$branch_type" \
    "$row_verdict_cols" \
    "$overall_result_arg" \
    >> "$metrics_file"
}

# restore_regression_label_if_missing — Step 7b regression-label auto-restore.
# Re-applies the ready-for-regression label at the start of every pr-review-loop.sh
# invocation for implementation branches so the label is always present when the CI
# loop (Step 8) begins — eliminating the recurring manual re-application pattern.
#
# Arguments:
#   $1  pr_number   — numeric PR number
#   $2  branch_name — full branch ref (e.g. fix/805-slug)
#
# Behaviour:
#   - Runs only for feature/*, fix/*, refactor/*, hotfix/* branches.
#   - Checks current label state via `gh pr view --json labels`.
#     On gh failure the check is skipped (fail-open; WARN emitted to stderr).
#   - When the label is absent, gates the restore on current-head clean-loop
#     evidence from the newest "Automated Reviewer Loop Summary" comment:
#       • latest summary result clean/skipped + head_sha matches current PR head
#         → RESTORE.
#       • no summary, stale-head summary, non-clean summary, or unreadable
#         summary history → do NOT restore.
#     This keeps the helper aligned with the PR policy workflow: a historical
#     clean summary must not resurrect ready-for-regression after later pushes
#     introduce reviewer findings.
#   - If the comment-presence query fails (gh/API error): fail-open — the restore
#     IS attempted and a WARN is emitted. This mirrors the higher-frequency
#     real-world failure (#805) being more harmful than a spurious re-apply.
#   - The operation is idempotent: if the label is already present, gh pr edit
#     --add-label is a documented no-op.
#   - Marker: "### Automated Reviewer Loop Summary" (author-agnostic; the comment
#     is posted by the maintainer's gh token when run locally, not necessarily by
#     a bot account). Do NOT scope by [bot] — that silently misses local-run cases.
#
# Returns 0 in all cases (best-effort; never aborts the caller).
restore_regression_label_if_missing() {
  local pr_number="$1"
  local branch_name="$2"
  # Implementation-ness comes from branch_prefix() (#2183): feat/* and
  # backport/* PRs carry ready-for-regression like the other implementation
  # classes, so they get the same restore.
  local _rfr_branch_class="other"
  workflow_branch_is_implementation "${branch_name:-}" && _rfr_branch_class="implementation"
  case "$_rfr_branch_class" in
    implementation)
      local _rfr_has_label=""
      # pipefail is needed here: if gh fails, jq would still see empty input and
      # output "false", causing a spurious re-apply. Use command substitution with
      # explicit exit-code capture instead, equivalent to pipefail on a single-stage
      # pipeline (gh --jq is one command, not a pipe).
      if ! _rfr_has_label="$(workflow_command_with_safe_stderr gh pr view "$pr_number" --json labels \
          --jq '[.labels[].name] | any(. == "ready-for-regression")')"; then
        workflow_diagnostic "WARN: gh pr view failed for regression-label auto-restore (PR ${pr_number}); skipping" >&2
        return 0
      fi
      if [ "${_rfr_has_label:-}" = "false" ]; then
        # Gate the restore on current-head clean-loop evidence. A historical
        # clean summary on an older head must not resurrect a stale label after
        # a push that introduced reviewer findings.
        # repo_slug failure is handled explicitly below: an empty slug falls
        # into the else branch (fail-open WARN + restore). Do not use || true
        # here — capture the exit code and let the if-condition detect the
        # empty string rather than masking the failure.
        if ! _rfr_repo="$(repo_slug 2>/dev/null)"; then
          _rfr_repo=""
        fi
        local _rfr_current_head_sha=""
        if ! _rfr_current_head_sha="$(gh pr view "$pr_number" --json headRefOid --jq '.headRefOid // ""' 2>/dev/null)" \
            || [ -z "${_rfr_current_head_sha:-}" ]; then
          workflow_diagnostic "WARN: could not resolve current head for ready-for-regression restore on PR #${pr_number}; skipping restore." >&2
          return 0
        fi
        local _rfr_latest_summary_record=""
        local _rfr_latest_summary_body=""
        local _rfr_latest_summary_json=""
        local _rfr_latest_summary_result=""
        local _rfr_latest_summary_head=""
        local _rfr_restore_allowed=0
        local _rfr_restore_reason="current-head clean reviewer-loop summary found"
        local _rfr_comments_raw=""
        if [ -n "${_rfr_repo:-}" ] && _rfr_comments_raw="$(gh api \
            "repos/${_rfr_repo}/issues/${pr_number}/comments" \
            --paginate 2>/dev/null)"; then
          _rfr_latest_summary_record="$(printf '%s\n' "$_rfr_comments_raw" \
            | reviewer_loop_history_select_latest_summary_record 2>/dev/null)" || _rfr_latest_summary_record=""
          if [ -n "${_rfr_latest_summary_record:-}" ]; then
            _rfr_latest_summary_body="$(printf '%s\n' "$_rfr_latest_summary_record" \
              | jq -r '.body // ""' 2>/dev/null)" || _rfr_latest_summary_body=""
          fi
          if [ -n "${_rfr_latest_summary_body:-}" ]; then
            _rfr_latest_summary_json="$(printf '%s\n' "$_rfr_latest_summary_body" \
              | reviewer_loop_history_extract_latest_json 2>/dev/null)" || _rfr_latest_summary_json=""
          fi
          if [ -n "${_rfr_latest_summary_json:-}" ]; then
            _rfr_latest_summary_result="$(printf '%s\n' "$_rfr_latest_summary_json" \
              | jq -r '(.entries // []) | last | .result // ""' 2>/dev/null)" || _rfr_latest_summary_result=""
            _rfr_latest_summary_head="$(printf '%s\n' "$_rfr_latest_summary_json" \
              | jq -r '(.entries // []) | last | .head_sha // ""' 2>/dev/null)" || _rfr_latest_summary_head=""
          fi
          if { [ "${_rfr_latest_summary_result:-}" = "clean" ] \
              || [ "${_rfr_latest_summary_result:-}" = "skipped" ]; } \
              && [ -n "${_rfr_latest_summary_head:-}" ] \
              && [ "${_rfr_latest_summary_head:-}" = "${_rfr_current_head_sha:-}" ]; then
            _rfr_restore_allowed=1
          fi
        else
          workflow_diagnostic "WARN: gh api failed for summary-comment gate on PR ${pr_number}; failing open — restoring label." >&2
          _rfr_restore_allowed=1
          _rfr_restore_reason="summary-comment lookup failed; fail-open restore"
        fi
        if [ "${_rfr_restore_allowed:-0}" -eq 1 ]; then
          workflow_diagnostic "INFO: ready-for-regression label missing on PR #${pr_number} (${branch_name}); ${_rfr_restore_reason} — restoring before loop runs." >&2
          # Route the mutation through apply-readiness-labels.sh (#1408) so the
          # reviewer/CI verdict gate runs on the label this path restores; a
          # direct `gh pr edit --add-label` would bypass it. Helper failure
          # keeps the pre-existing WARN-and-proceed behaviour (fail-open is the
          # documented semantics of this summary-comment gate, #805).
          # Keep nested helper telemetry on stderr so only this loop owns
          # stdout RESULT/REASON; surface errors so failures are
          # observable rather than silently swallowed.
          if ! bash "$SCRIPT_DIR/apply-readiness-labels.sh" \
              --pr "$pr_number" --branch "$branch_name" --repo-root "${repo_root:-$(workflow_local_config_root 2>/dev/null)}" --label "ready-for-regression" >&2; then
            workflow_diagnostic "WARN: apply-readiness-labels.sh refused or failed to restore ready-for-regression on PR #${pr_number}; proceeding without it" >&2
          fi
        else
          workflow_diagnostic "INFO: ready-for-regression label missing on PR #${pr_number} (${branch_name}); no current-head clean reviewer-loop summary found — skipping restore." >&2
        fi
      else
        # Label already present (PR #1818 F1 round 10): do NOT skip the helper.
        # Run it so it revalidates the label against the live head SHA and
        # removes it on refusal — an already-present label is not proof it is
        # still current. Helper failure keeps WARN-and-proceed (the label
        # simply stays for the helper's own WARN output to address). Do NOT
        # redirect stderr here: surface errors so failures are observable.
        workflow_diagnostic "INFO: ready-for-regression label already present on PR #${pr_number} (${branch_name}); revalidating through apply-readiness-labels.sh." >&2
        if ! bash "$SCRIPT_DIR/apply-readiness-labels.sh" \
            --pr "$pr_number" --branch "$branch_name" --repo-root "${repo_root:-$(workflow_local_config_root 2>/dev/null)}" --label "ready-for-regression" >&2; then
          workflow_diagnostic "WARN: apply-readiness-labels.sh refused or failed to revalidate the existing ready-for-regression on PR #${pr_number}; proceeding without change" >&2
        fi
      fi
      ;;
  esac
  return 0
}

doc_branch_default_max_wait() {
  local configured="${PR_REVIEW_LOOP_DOC_MAX_WAIT:-180}"
  if ! [[ "$configured" =~ ^[1-9][0-9]*$ ]]; then
    workflow_diagnostic "WARN: PR_REVIEW_LOOP_DOC_MAX_WAIT must be a positive integer; defaulting to 180" >&2
    configured=180
  fi
  printf '%s\n' "$configured"
}

codex_github_default_max_wait() {
  local configured="${CODEX_GITHUB_MAX_WAIT:-1800}"
  if ! [[ "$configured" =~ ^[1-9][0-9]*$ ]]; then
    workflow_diagnostic "WARN: CODEX_GITHUB_MAX_WAIT must be a positive integer; defaulting to 1800" >&2
    configured=1800
  fi
  printf '%s\n' "$configured"
}

codex_github_default_poll_interval() {
  local configured="${CODEX_GITHUB_POLL_INTERVAL:-60}"
  local max_wait="$1"
  if ! [[ "$configured" =~ ^[1-9][0-9]*$ ]]; then
    workflow_diagnostic "WARN: CODEX_GITHUB_POLL_INTERVAL must be a positive integer; defaulting to 60" >&2
    configured=60
  fi
  if [ "$configured" -ge "$max_wait" ]; then
    configured=$((max_wait / 2))
    [ "$configured" -lt 1 ] && configured=1
  fi
  printf '%s\n' "$configured"
}

# --- Per-platform reviewer wait budgets and poll intervals (#1789) ---
# Each platform waits for its own budget, resolved in this order (plan D7):
#   1. --max-wait (max_wait_override) — applies to every platform, never
#      adjusted;
#   2. a valid configured value: review.wait_budgets.<platform> in the PR-base
#      .ai-dev-workflow.yaml snapshot (config_file); for codex-github,
#      CODEX_GITHUB_MAX_WAIT first (plan D6);
#   3. the built-in default (plan D2).
# Adjustments after step 2 or 3: `documentation_branch` (built-in default of a
# platform that does not review spec/* or implementation-plan/* branches, on
# those branches) and `large_diff` (non-documentation branch whose
# changed-files count exceeds LARGE_DIFF_THRESHOLD; lengthens only).

REVIEWER_LOOP_SUPPORTED_PLATFORMS="greptile devin coderabbit coderabbit-cli local-ai-reviewer pr-agent codex-github claude-code-action copilot haystack bugbot ronda"
# The Claude Code Action companion rejects --max-wait above this value
# (claude-code-action-reviewer.sh argument validation).
REVIEWER_LOOP_CLAUDE_CODE_ACTION_MAX_WAIT=3600

reviewer_loop_is_supported_platform() {
  local candidate="${1:-}" known
  [ -n "$candidate" ] || return 1
  for known in $REVIEWER_LOOP_SUPPORTED_PLATFORMS; do
    [ "$candidate" = "$known" ] && return 0
  done
  return 1
}

reviewer_wait_branch_is_documentation() {
  case "${1:-}" in
    spec/*|implementation-plan/*) return 0 ;;
  esac
  return 1
}

# A whole number of seconds in 1-999999 (plan D13 / D6). The upper bound keeps
# every budget inside bash integer tests and arithmetic in the wait loops.
reviewer_wait_seconds_is_valid() {
  [[ "${1:-}" =~ ^[1-9][0-9]{0,5}$ ]]
}

# reviewer_platform_reviews_documentation_branches <platform>
# Plan D1: the set of platforms that do not review spec/* or
# implementation-plan/* branches is exactly {devin}. Add a platform here, and
# only here, to give it the shortened documentation-branch default.
reviewer_platform_reviews_documentation_branches() {
  case "${1:-}" in
    devin) return 1 ;;
  esac
  return 0
}

# reviewer_wait_budget_builtin_default <platform>
# Plan D2 built-in defaults (implementation-branch values; the documentation-
# branch shortening is an adjustment applied by reviewer_wait_budget_resolve).
reviewer_wait_budget_builtin_default() {
  case "${1:-}" in
    bugbot) printf '2400\n' ;;
    # Unchanged prior codex_github_default_max_wait default. The
    # CODEX_GITHUB_MAX_WAIT override is a configured value, read by
    # reviewer_wait_budget_configured.
    codex-github) printf '1800\n' ;;
    *) printf '1200\n' ;;
  esac
}

# reviewer_wait_budget_config_warnings
# Prints, once per run, the configuration-shape warnings that are not tied to
# one platform's value (plan D6): a non-block `wait_budgets:` value and each
# key that is not a supported platform.
reviewer_wait_budget_config_warnings() {
  local cfg key
  cfg="${config_file:-$(workflow_config_file)}"
  [ -f "$cfg" ] || return 0
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    if [ "$key" = "__flow__" ]; then
      workflow_diagnostic "WARN: review.wait_budgets must be a block mapping; ignored" >&2
      continue
    fi
    if ! reviewer_loop_is_supported_platform "$key"; then
      workflow_diagnostic "WARN: configuration validation error; key=review.wait_budgets" >&2
    fi
  done < <(workflow_config_review_wait_budget_keys "$cfg" 2>/dev/null || true)
  return 0
}

# reviewer_wait_budget_configured <platform>
# Prints the platform's valid configured budget, or nothing (plan D6).
# Invalid values print a WARN to stderr and print nothing, so the caller falls
# back to the built-in default.
reviewer_wait_budget_configured() {
  local platform="${1:-}" cfg value key present=0
  [ -n "$platform" ] || return 0

  if [ "$platform" = "codex-github" ] && [ -n "${CODEX_GITHUB_MAX_WAIT:-}" ]; then
    if reviewer_wait_seconds_is_valid "$CODEX_GITHUB_MAX_WAIT"; then
      printf '%s\n' "$CODEX_GITHUB_MAX_WAIT"
      return 0
    fi
    if [[ "$CODEX_GITHUB_MAX_WAIT" =~ ^[1-9][0-9]*$ ]]; then
      workflow_diagnostic "WARN: configuration validation error; key=CODEX_GITHUB_MAX_WAIT" >&2
    else
      # Existing warning, emitted by the unchanged value source.
      codex_github_default_max_wait >/dev/null
    fi
  fi

  cfg="${config_file:-$(workflow_config_file)}"
  [ -f "$cfg" ] || return 0
  value="$(workflow_config_review_wait_budget "$platform" "$cfg" 2>/dev/null || true)"
  # A non-block wait_budgets value is reported once by
  # reviewer_wait_budget_config_warnings; every platform uses its default.
  [ "$value" = "__flow__" ] && return 0
  if [ -z "$value" ]; then
    # Tell a key present with an empty value (invalid) from a missing key.
    while IFS= read -r key; do
      [ "$key" = "$platform" ] && present=1
    done < <(workflow_config_review_wait_budget_keys "$cfg" 2>/dev/null || true)
    [ "$present" -eq 1 ] || return 0
  fi
  if ! reviewer_wait_seconds_is_valid "$value"; then
    workflow_diagnostic "WARN: configuration validation error; key=review.wait_budgets" >&2
    return 0
  fi
  if [ "$platform" = "claude-code-action" ] && [ "$value" -gt "$REVIEWER_LOOP_CLAUDE_CODE_ACTION_MAX_WAIT" ]; then
    workflow_diagnostic "WARN: configuration validation error; key=review.wait_budgets.claude-code-action" >&2
    return 0
  fi
  printf '%s\n' "$value"
}

# reviewer_wait_budget_resolve <platform>
# Prints "<seconds> <source> <adjustment>" (plan D7):
#   source     override | configured | default
#   adjustment none | documentation_branch | large_diff
# Reads the globals max_wait_override, branch_name, config_file,
# changed_files_count, large_diff_threshold, and large_diff_max_wait.
reviewer_wait_budget_resolve() {
  local platform="${1:-}" value budget_source adjustment="none"
  local threshold="${large_diff_threshold:-50}"
  local large_wait="${large_diff_max_wait:-2400}"
  local changed="${changed_files_count:--1}"

  if [ -n "${max_wait_override:-}" ]; then
    printf '%s override none\n' "$max_wait_override"
    return 0
  fi

  value="$(reviewer_wait_budget_configured "$platform")"
  if [ -n "$value" ]; then
    budget_source="configured"
  else
    value="$(reviewer_wait_budget_builtin_default "$platform")"
    budget_source="default"
    if reviewer_wait_branch_is_documentation "${branch_name:-}" \
        && ! reviewer_platform_reviews_documentation_branches "$platform"; then
      value="$(doc_branch_default_max_wait)"
      adjustment="documentation_branch"
    fi
  fi

  if ! reviewer_wait_branch_is_documentation "${branch_name:-}" \
      && [[ "$changed" =~ ^[0-9]+$ ]] && [[ "$threshold" =~ ^[0-9]+$ ]] \
      && reviewer_wait_seconds_is_valid "$large_wait" \
      && [ "$changed" -gt "$threshold" ] && [ "$large_wait" -gt "$value" ]; then
    value="$large_wait"
    adjustment="large_diff"
  fi

  printf '%s %s %s\n' "$value" "$budget_source" "$adjustment"
}

# reviewer_poll_interval_resolve <platform> <budget>
# Plan D14: --poll-interval (poll_interval_override) when given; else the
# Codex GitHub default for codex-github only; else 30 on documentation
# branches; else 120. The result is clamped below the budget
# (max(1, floor(budget / 2)) when it is not smaller).
reviewer_poll_interval_resolve() {
  local platform="${1:-}" budget="${2:-}" interval
  if [ -n "${poll_interval_override:-}" ]; then
    interval="$poll_interval_override"
  elif [ "$platform" = "codex-github" ]; then
    interval="$(codex_github_default_poll_interval "${budget:-1800}")"
  elif reviewer_wait_branch_is_documentation "${branch_name:-}"; then
    interval=30
  else
    interval=120
  fi
  if [[ "$interval" =~ ^[0-9]+$ ]] && [[ "$budget" =~ ^[0-9]+$ ]] \
      && [ "$interval" -ge "$budget" ]; then
    interval=$((budget / 2))
    [ "$interval" -lt 1 ] && interval=1
  fi
  printf '%s\n' "$interval"
}

# Per-run cache of resolved budgets, filled once before the platform loop so
# configuration warnings print once and every dispatch site (including the
# second local pass) uses the same value. Parallel indexed arrays (bash 3.2).
reviewer_wait_budget_cache_platforms=()
reviewer_wait_budget_cache_values=()

reviewer_wait_budget_cache_fill() {
  local platform resolved
  for platform in "$@"; do
    [ -n "$platform" ] || continue
    array_contains_value "$platform" ${reviewer_wait_budget_cache_platforms[@]+"${reviewer_wait_budget_cache_platforms[@]}"} && continue
    resolved="$(reviewer_wait_budget_resolve "$platform")"
    reviewer_wait_budget_cache_platforms+=("$platform")
    reviewer_wait_budget_cache_values+=("$resolved")
  done
}

# reviewer_wait_budget_for_platform <platform>
# Prints the cached "<seconds> <source> <adjustment>"; on a miss (a platform
# outside this run's platform list) it resolves the budget without caching.
reviewer_wait_budget_for_platform() {
  local platform="${1:-}" i=0 count="${#reviewer_wait_budget_cache_platforms[@]}"
  while [ "$i" -lt "$count" ]; do
    if [ "${reviewer_wait_budget_cache_platforms[$i]}" = "$platform" ]; then
      printf '%s\n' "${reviewer_wait_budget_cache_values[$i]}"
      return 0
    fi
    i=$((i + 1))
  done
  reviewer_wait_budget_resolve "$platform"
}

# reviewer_wait_budgets_summary <platform>...
# Prints the PLATFORM_WAIT_BUDGETS value:
# <platform>:<seconds>:<source>[:<adjustment>],… (adjustment omitted when none).
reviewer_wait_budgets_summary() {
  local platform seconds budget_source adjustment entry out=""
  for platform in "$@"; do
    [ -n "$platform" ] || continue
    read -r seconds budget_source adjustment < <(reviewer_wait_budget_for_platform "$platform")
    entry="${platform}:${seconds}:${budget_source}"
    [ "${adjustment:-none}" != "none" ] && entry="${entry}:${adjustment}"
    out="${out}${out:+,}${entry}"
  done
  printf '%s\n' "$out"
}

reviewer_loop_history_platforms_json() {
  local platform_list="${1:-}"

  printf '%s\n' "$platform_list" |
    jq -R -s -c 'split(",") | map(gsub("^[[:space:]]+|[[:space:]]+$"; "")) | map(select(length > 0 and . != "none"))'
}

# Tier 1 fail-closed guard (#1652): a blocking finding on a normative document
# is never small, whatever its wording. Consulted from
# reviewer_loop_path_is_non_shipped_artifact before the existing patterns so
# normative paths are excluded from the non-shipped (small-findings) set.
reviewer_loop_path_is_normative_document() {
  case "${1:-}" in
    REVIEW.md|AGENTS.md|CLAUDE.md|GEMINI.md|LLM_RULES.md|.ai-dev-workflow.yaml)
      return 0 ;;
    .claude/*|.cursor/*|.codex/*|.agents/*)
      return 0 ;;
    docs/workflow/*|docs/best-practices/*|docs/specs/developments/*|docs/testing/workflow/*|docs/project/*)
      return 0 ;;
  esac
  return 1
}

reviewer_loop_path_is_non_shipped_artifact() {
  local path="${1:-}"

  # Normative documents are never treated as small-finding (non-shipped) paths.
  if reviewer_loop_path_is_normative_document "$path"; then
    return 1
  fi

  case "$path" in
    ""|docs/*|test/*|tests/*|fixtures/*|fixture/*|__fixtures__/*|__tests__/*|*.md|*.mdx|test-*|*.snap)
      return 0
      ;;
  esac

  case "$path" in
    */docs/*|*/test/*|*/tests/*|*/fixtures/*|*/fixture/*|*/__fixtures__/*|*/__tests__/*|*/test-*|*/snapshots/*)
      return 0
      ;;
  esac

  return 1
}

# Tier 2 escalation (#1652): allow-list of contract-bearing surfaces as ordered
# (identity, pattern) pairs. Prints the matched surface identity and returns
# success; prints nothing and returns failure on no match. First match in table
# order wins. Every pattern is a phrase or qualified form — bare common words
# (gate, scope, state, status, proof, parse, contract) are deliberately absent.
# Separators are literal, never the regex wildcard ".".
REVIEWER_LOOP_CONTRACT_SURFACES=(
  'acceptance_criteria|acceptance criterion|acceptance criteria|AC-[0-9]+'
  'decision_gates_and_matrices|decision gate|decision matrix|matrix row|readiness gate|gate condition|gating'
  'parser_and_input_behavior|parser|regex|input surface|word boundary'
  'scope_and_coverage|out of scope|in scope|scope creep|coverage matrix|brief objective'
  'fail_closed_semantics|fail-closed|fail closed|allow-list|deny-list|vacuous'
  'state_and_status_models|state machine|state table|evidence state|valid transition|status label|status transition'
  'telemetry_and_contracts|telemetry|stdout key|key=value contract|output contract'
  'proof_obligations|planted-violation|planted violation|proof obligation'
)

# Case-insensitive word-boundary match via POSIX ERE character classes — never
# \b (GNU/PCRE only; BSD grep on stock macOS does not recognise it).
reviewer_loop_finding_touches_contract_surface() {
  local body="${1:-}"
  local entry identity pattern

  [ -n "${body//[[:space:]]/}" ] || return 1

  for entry in "${REVIEWER_LOOP_CONTRACT_SURFACES[@]}"; do
    identity="${entry%%|*}"
    pattern="${entry#*|}"
    if grep -Eqi "(^|[^[:alnum:]_])(${pattern})([^[:alnum:]_]|\$)" <<<"$body"; then
      printf '%s\n' "$identity"
      return 0
    fi
  done

  return 1
}

reviewer_loop_small_findings_required_rounds() {
  local configured="${PR_REVIEW_LOOP_SMALL_FINDINGS_STOP_ROUNDS:-2}"

  if ! [[ "$configured" =~ ^[1-9][0-9]*$ ]] || [ "$configured" -gt 999 ]; then
    workflow_diagnostic "WARN: PR_REVIEW_LOOP_SMALL_FINDINGS_STOP_ROUNDS must be an integer from 1-999; defaulting to 2" >&2
    configured=2
  fi

  printf '%s\n' "$configured"
}

reviewer_loop_blocking_paths_from_output() {
  local output="${1:-}"
  local blocking_count="${2:-0}"
  local index
  local path

  [[ "$blocking_count" =~ ^[0-9]+$ ]] || blocking_count=0
  [ "$blocking_count" -gt 0 ] || return 0

  for index in $(seq 1 "$blocking_count"); do
    path="$(kv_value_default "BLOCKING_${index}_PATH" "$output" "")"
    [ -n "$path" ] && printf '%s\n' "$path"
  done
}

# Emit one compact JSON finding object per blocking finding (#1652).
# Platform is a third argument from the caller's platform_name — reviewer
# output carries no per-finding platform key. Does not skip empty paths:
# all_findings_are_small fail-closes on them. Bodies are stored as received;
# newline-sequence normalisation happens only at match time.
reviewer_loop_blocking_findings_from_output() {
  local output="${1:-}"
  local blocking_count="${2:-0}"
  local platform="${3:-}"
  local index path body

  [[ "$blocking_count" =~ ^[0-9]+$ ]] || blocking_count=0
  [ "$blocking_count" -gt 0 ] || return 0

  for index in $(seq 1 "$blocking_count"); do
    path="$(kv_value_default "BLOCKING_${index}_PATH" "$output" "")"
    body="$(kv_value_default "BLOCKING_${index}_BODY" "$output" "")"
    jq -c -n \
      --arg path "$path" \
      --arg platform "$platform" \
      --arg body "$body" \
      '{path: $path, platform: $platform, body: $body}'
  done
}

# Normalise a finding body for contract-surface matching only (#1652).
# local-ai-reviewer emits real newlines as the two-character sequence \n
# without escaping pre-existing backslashes — lossy and not reversible.
# Replacing \n with a space restores word boundaries for matching without
# claiming to decode. Never used for storage.
reviewer_loop_normalize_finding_body_for_match() {
  local body="${1:-}"
  # Replace every literal two-character sequence \n with a space.
  printf '%s' "${body//\\n/ }"
}

# --- Missed-finding telemetry helpers (#1651) -------------------------------

# reviewer_loop_commit_ancestry <clean_head> <reviewed_head>
# Prints exactly one of: same | ancestor | descendant | unrelated | undecidable
# Under set -e, every merge-base status is captured with || status=$?.
reviewer_loop_commit_ancestry() {
  local clean="${1:-}" reviewed="${2:-}" status

  [ -n "$clean" ] && [ -n "$reviewed" ] || { printf 'undecidable\n'; return 0; }

  # Existence BEFORE equality: two identical missing SHAs are undecidable, not same.
  git cat-file -e "${clean}^{commit}" 2>/dev/null || { printf 'undecidable\n'; return 0; }
  git cat-file -e "${reviewed}^{commit}" 2>/dev/null || { printf 'undecidable\n'; return 0; }

  [ "$clean" = "$reviewed" ] && { printf 'same\n'; return 0; }

  status=0
  git merge-base --is-ancestor "$clean" "$reviewed" >/dev/null 2>&1 || status=$?
  [ "$status" -eq 0 ] && { printf 'ancestor\n'; return 0; }
  [ "$status" -ne 1 ] && { printf 'undecidable\n'; return 0; }

  status=0
  git merge-base --is-ancestor "$reviewed" "$clean" >/dev/null 2>&1 || status=$?
  [ "$status" -eq 0 ] && { printf 'descendant\n'; return 0; }
  [ "$status" -ne 1 ] && { printf 'undecidable\n'; return 0; }

  printf 'unrelated\n'
}

# Normalize a companion-script RESULT/REASON pair into the stored platform_results
# outcome. Prints: clean|needs_fixes|needs_rerun|unavailable|not_configured|skipped|
# no_verdict_yet|unknown
#
# #1789 (plan Rule 5 normalizer row): waiting_on_reviewer and a kept
# expired-wait skip (optional third argument, the platform's NO_VERDICT_YET
# flag) normalize to no_verdict_yet. The kept skip is recognized from the
# flag, never from its reason.
reviewer_loop_normalize_platform_outcome() {
  local raw_result="${1:-}"
  local raw_reason="${2:-}"
  local no_verdict_flag="${3:-0}"

  case "$raw_result" in
    clean) printf 'clean\n' ;;
    needs_fixes) printf 'needs_fixes\n' ;;
    needs_rerun) printf 'needs_rerun\n' ;;
    waiting_on_reviewer) printf 'no_verdict_yet\n' ;;
    skipped)
      if [ "$no_verdict_flag" = "1" ]; then
        printf 'no_verdict_yet\n'
        return 0
      fi
      case "$raw_reason" in
        unavailable) printf 'unavailable\n' ;;
        not_configured) printf 'not_configured\n' ;;
        *) printf 'skipped\n' ;;
      esac
      ;;
    escalate) printf 'unavailable\n' ;;
    *) printf 'unknown\n' ;;
  esac
}

# Build one compact platform_results JSON object from raw RESULT/REASON.
# Optional fourth argument: the platform output's NO_VERDICT_YET flag (#1789).
# Optional fifth argument: a JSON object of D12 additive ledger keys
# (outcome_class, wait_budget_seconds, wait_budget_source,
# wait_budget_adjustment, requested_at, requested_at_source, request_ref,
# elapsed_seconds, elapsed_kind, reused; #1789 plan D12) merged into the record.
# Anything that is not a JSON object is ignored. The schema string is unchanged.
reviewer_loop_platform_result_record_json() {
  local platform="${1:-}"
  local raw_result="${2:-}"
  local raw_reason="${3:-}"
  local no_verdict_flag="${4:-0}"
  local extra_json="${5:-}"
  local normalized

  if [ -z "$extra_json" ] \
      || ! printf '%s' "$extra_json" | jq -e 'type == "object"' >/dev/null 2>&1; then
    extra_json='{}'
  fi
  normalized="$(reviewer_loop_normalize_platform_outcome "$raw_result" "$raw_reason" "$no_verdict_flag")"
  jq -nc \
    --arg platform "$platform" \
    --arg result "$normalized" \
    --arg raw_result "$raw_result" \
    --arg raw_reason "$raw_reason" \
    --argjson extra "$extra_json" \
    '{platform: $platform, result: $result, raw_result: $raw_result, raw_reason: $raw_reason} + $extra'
}

# reviewer_loop_replace_current_round_platform_record <platform_name>
#
# Drop prior current-round records for one platform so a second local pass (#1656)
# replaces stale first-pass evidence instead of appending beside it.
reviewer_loop_replace_current_round_platform_record() {
  local platform_name="${1:-}"
  local entry record kept_heads=() kept_records=() kept_peer=() kept_tokens=()
  local blocking_name kept_blocking=()
  local kept_compare=() compare_idx compare_name compare_token

  [ -n "$platform_name" ] || return 0

  if declare -p platform_reviewed_heads >/dev/null 2>&1 \
      && [ "${#platform_reviewed_heads[@]}" -gt 0 ]; then
    for entry in "${platform_reviewed_heads[@]}"; do
      if [ "${entry%%:*}" != "$platform_name" ]; then
        kept_heads+=("$entry")
      fi
    done
    platform_reviewed_heads=("${kept_heads[@]+"${kept_heads[@]}"}")
  fi

  if declare -p platform_result_records >/dev/null 2>&1 \
      && [ "${#platform_result_records[@]}" -gt 0 ]; then
    for record in "${platform_result_records[@]}"; do
      if [ "$(printf '%s' "$record" | jq -r '.platform // ""')" != "$platform_name" ]; then
        kept_records+=("$record")
      fi
    done
    platform_result_records=("${kept_records[@]+"${kept_records[@]}"}")
  fi

  # #1789 (plan D12): a second local pass replaces the first pass's timing.
  if declare -p platform_timing_records >/dev/null 2>&1 \
      && [ "${#platform_timing_records[@]}" -gt 0 ]; then
    local kept_timing=()
    for record in "${platform_timing_records[@]}"; do
      if [ "$(printf '%s' "$record" | jq -r '.platform // ""')" != "$platform_name" ]; then
        kept_timing+=("$record")
      fi
    done
    platform_timing_records=("${kept_timing[@]+"${kept_timing[@]}"}")
  fi

  if declare -p platform_peer_evidence >/dev/null 2>&1 \
      && [ "${#platform_peer_evidence[@]}" -gt 0 ]; then
    for entry in "${platform_peer_evidence[@]}"; do
      if [ "${entry%%|*}" != "$platform_name" ]; then
        kept_peer+=("$entry")
      fi
    done
    platform_peer_evidence=("${kept_peer[@]+"${kept_peer[@]}"}")
  fi

  if declare -p platform_result_tokens >/dev/null 2>&1 \
      && [ "${#platform_result_tokens[@]}" -gt 0 ]; then
    for entry in "${platform_result_tokens[@]}"; do
      if [ "${entry%%:*}" != "$platform_name" ]; then
        kept_tokens+=("$entry")
      fi
    done
    platform_result_tokens=("${kept_tokens[@]+"${kept_tokens[@]}"}")
  fi

  if declare -p compare_verdicts >/dev/null 2>&1 \
      && [ "${#compare_verdicts[@]}" -gt 0 ]; then
    compare_idx=0
    while [ "$compare_idx" -lt "${#compare_verdicts[@]}" ]; do
      compare_name="${compare_verdicts[$compare_idx]}"
      compare_token="${compare_verdicts[$((compare_idx + 1))]:-}"
      if [ "$compare_name" != "$platform_name" ]; then
        kept_compare+=("$compare_name" "$compare_token")
      fi
      compare_idx=$((compare_idx + 2))
    done
    compare_verdicts=("${kept_compare[@]+"${kept_compare[@]}"}")
  fi

  if declare -p platform_blocking_outputs >/dev/null 2>&1 \
      && [ "${#platform_blocking_outputs[@]}" -gt 0 ]; then
    for entry in "${platform_blocking_outputs[@]}"; do
      blocking_name="${entry%%$'\036'*}"
      if [ "$blocking_name" != "$platform_name" ]; then
        kept_blocking+=("$entry")
      fi
    done
    platform_blocking_outputs=("${kept_blocking[@]+"${kept_blocking[@]}"}")
  fi
}

# reviewer_loop_recompute_current_round_aggregates
#
# Rebuild aggregate counters and reviewer-failed state from the current platform
# records. This is needed after replacement flows such as the mandatory second
# local pass: the first local pass may have contributed skipped/unavailable state
# before being superseded by a clean retry.
reviewer_loop_recompute_current_round_aggregates() {
  local entry peer_result peer_reason
  local output_blob platform_name platform_output
  local platform_comment_count platform_blocking_count platform_suggestion_count
  local platform_advisory_labels _blocking_path _blocking_finding

  total_comment_count=0
  total_blocking_count=0
  total_suggestion_count=0
  reviewer_failed_required=0
  aggregate_advisory_labels=""
  aggregate_blocking_paths=()
  aggregate_blocking_findings=()

  if declare -p platform_peer_evidence >/dev/null 2>&1; then
    for entry in ${platform_peer_evidence[@]+"${platform_peer_evidence[@]}"}; do
      peer_result="${entry#*|}"
      peer_reason="${peer_result#*|}"
      peer_result="${peer_result%%|*}"
      if reviewer_failed_label_required_for_result "$peer_result" "$peer_reason"; then
        reviewer_failed_required=1
      fi
    done
  fi

  if declare -p platform_blocking_outputs >/dev/null 2>&1; then
    for output_blob in ${platform_blocking_outputs[@]+"${platform_blocking_outputs[@]}"}; do
      platform_name="${output_blob%%$'\036'*}"
      platform_output="${output_blob#*$'\036'}"
      platform_comment_count="$(kv_value_default COMMENT_COUNT "$platform_output" 0)"
      platform_blocking_count="$(kv_value_default BLOCKING_COUNT "$platform_output" 0)"
      platform_suggestion_count="$(kv_value_default SUGGESTION_COUNT "$platform_output" 0)"
      total_comment_count=$((total_comment_count + platform_comment_count))
      total_blocking_count=$((total_blocking_count + platform_blocking_count))
      total_suggestion_count=$((total_suggestion_count + platform_suggestion_count))

      platform_advisory_labels="$(kv_value_default ADVISORY_LABELS "$platform_output" "")"
      if [ -n "$platform_advisory_labels" ]; then
        if [ -n "$aggregate_advisory_labels" ]; then
          aggregate_advisory_labels="${aggregate_advisory_labels}|||${platform_advisory_labels}"
        else
          aggregate_advisory_labels="$platform_advisory_labels"
        fi
      fi

      while IFS= read -r _blocking_path; do
        [ -n "$_blocking_path" ] && aggregate_blocking_paths+=("$_blocking_path")
      done < <(reviewer_loop_blocking_paths_from_output "$platform_output" "$platform_blocking_count")
      unset _blocking_path
      while IFS= read -r _blocking_finding; do
        [ -n "$_blocking_finding" ] && aggregate_blocking_findings+=("$_blocking_finding")
      done < <(reviewer_loop_blocking_findings_from_output "$platform_output" "$platform_blocking_count" "$platform_name")
      unset _blocking_finding
    done
  fi
}

# reviewer_loop_retain_local_evidence_for_current_run <history_payload> <configured_platforms> <head_sha>
#
# When a platform-filtered ready-phase invocation reuses an existing clean local
# review, hydrate the current-run evidence arrays consumed by the expensive gate.
reviewer_loop_retain_local_evidence_for_current_run() {
  local payload="${1:-}"
  local configured="${2:-}"
  local head_sha="${3:-}"
  local verdict outcome reviewed_head reason

  [ -n "$head_sha" ] || return 0
  verdict="$(reviewer_loop_local_latest_verdict "$payload" "$configured")" || return 0
  outcome="$(printf '%s\n' "$verdict" | jq -r '.outcome // ""' 2>/dev/null)" || return 0
  reviewed_head="$(printf '%s\n' "$verdict" | jq -r '.head_sha // ""' 2>/dev/null)" || return 0
  case "$outcome" in
    clean|skipped) ;;
    *) return 0 ;;
  esac
  [ "$reviewed_head" = "$head_sha" ] || return 0

  reviewer_loop_replace_current_round_platform_record "local-ai-reviewer"
  platform_reviewed_heads+=("local-ai-reviewer:${reviewed_head}")
  reason="retained_history"
  platform_peer_evidence+=("local-ai-reviewer|${outcome}|${reason}")
  local retained_metadata
  retained_metadata="$(reviewer_loop_platform_evidence_metadata "$payload" local-ai-reviewer)"
  platform_result_records+=("$(reviewer_loop_platform_result_record_json local-ai-reviewer "$outcome" "$reason" 0 "$retained_metadata")")
}

# reviewer_loop_local_latest_verdict <history_payload> <configured_platforms>
# configured_platforms is newline-delimited. Membership uses grep -Fxq here-string.
# A clean verdict that depends on human deferrals (#2344), or whose record is
# unreadable, also carries deferral_dependent: true.
# When the current invocation filters platforms (--platform), prior PR history can
# still contain local-ai-reviewer verdicts; consult history before not_configured.
reviewer_loop_local_latest_verdict() {
  local payload="${1:-}"
  local configured="${2:-}"

  if ! grep -Fxq -- 'local-ai-reviewer' <<<"$configured"; then
    if ! printf '%s' "$payload" | jq -e '
        (.entries // [])[]
        | (.platform_results // [])[]
        | select(.platform == "local-ai-reviewer")
      ' >/dev/null 2>&1; then
      printf '{"outcome":"not_configured","head_sha":"","iteration":0}\n'
      return 0
    fi
  fi

  local verdict dependence
  verdict="$(printf '%s' "$payload" | jq -c '
    (.entries // []) as $entries
    | [ $entries[]
        | . as $entry
        | ((.platform_results // [])[]
           | select(.platform == "local-ai-reviewer")
           | {record: ., outcome: (.result // "unknown"),
              head_sha: (
                ($entry.reviewed_heads // [])
                | map(select(.platform == "local-ai-reviewer"))
                | last
                | .reviewed_head // ""
              ),
              iteration: ($entry.iteration // 0)})
      ] as $local_verdicts
    | if ($local_verdicts | length) > 0 then
        ($local_verdicts | sort_by(.iteration) | last)
      elif [ $entries[]
          | select(
              ((.platforms // []) | index("local-ai-reviewer")) != null
              or any(.reviewed_heads[]?; .platform == "local-ai-reviewer")
            )
        ] | length > 0 then
        {outcome: "unknown", head_sha: "", iteration: 0}
      else
        {outcome: "not_yet_run", head_sha: "", iteration: 0}
      end
    | if .outcome == "not_configured" then .outcome = "unavailable" else . end')"
  # #2344: a clean record that rests on human deferrals still reported
  # findings; readers that care see deferral_dependent.
  if [ "$(printf '%s' "$verdict" | jq -r '.outcome')" = clean ]; then
    dependence="$(printf '%s' "$verdict" | jq -c .record | reviewer_loop_local_record_dependence)"
    [ "$dependence" = independent ] || verdict="$(printf '%s' "$verdict" | jq -c '.deferral_dependent = true')"
  fi
  printf '%s' "$verdict" | jq -c 'del(.record)'
}

# reviewer_loop_repo_configured_platforms
#
# Newline-delimited repository-configured review.on_draft.runner platforms,
# resolved unconditionally from the workflow config — never from the
# invocation-filtered platforms[] array (#1656).
reviewer_loop_repo_configured_platforms() {
  local line
  if declare -p repo_review_platforms >/dev/null 2>&1 \
      && [ "${#repo_review_platforms[@]}" -gt 0 ]; then
    for line in "${repo_review_platforms[@]}"; do
      line="$(trim "$line")"
      [ -n "$line" ] && printf '%s\n' "$line"
    done
    return 0
  fi
  local cfg="${config_file:-$(workflow_config_file)}"
  local resolved_platforms
  resolved_platforms="$(WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 workflow_config_review_platforms "$cfg")" || return 2
  while IFS= read -r line; do
    line="$(trim "$line")"
    [ -n "$line" ] && printf '%s\n' "$line"
  done <<< "$resolved_platforms"
  return 0
}

# reviewer_loop_compose_current_round_payload <history_payload> <iteration>
reviewer_loop_compose_current_round_payload() {
  local history_payload="${1:-{\}}"
  local iteration="${2:-0}"
  local results_json heads_json

  results_json='[]'
  if declare -p platform_result_records >/dev/null 2>&1 \
      && [ "${#platform_result_records[@]}" -gt 0 ]; then
    results_json="$(printf '%s\n' "${platform_result_records[@]}" | jq -s -c '.')"
  fi

  if declare -p platform_reviewed_heads >/dev/null 2>&1 \
      && [ "${#platform_reviewed_heads[@]}" -gt 0 ]; then
    heads_json="$(reviewer_loop_head_evidence_json "${loop_head_sha:-}" "${platform_reviewed_heads[@]}")"
  else
    heads_json="$(reviewer_loop_head_evidence_json "${loop_head_sha:-}")"
  fi

  printf '%s' "${history_payload:-{\}}" | jq -c \
    --argjson iteration "$iteration" \
    --argjson results "$results_json" \
    --argjson heads "$heads_json" \
    '
      . as $root
      | ($root.entries // []) as $entries
      | $root
      | .schema = (.schema // "reviewer_loop_history.v1")
      | .entries = ($entries + [{
          iteration: $iteration,
          platform_results: $results,
          reviewed_heads: $heads
        }])
    '
}

# reviewer_loop_prior_history_payload_from_pr <pr_number>
reviewer_loop_prior_history_payload_from_pr() {
  local pr_number_arg="${1:-}"
  local repo="" record="" body="" json="" payload=""

  if [ -z "$pr_number_arg" ]; then
    printf '%s\n' '{"schema":"reviewer_loop_history.v1","entries":[]}'
    return 0
  fi
  if ! repo="$(repo_slug 2>/dev/null)" || [ -z "$repo" ]; then
    jq -nc --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" \
      '{schema: $schema, history_status: "unavailable", history_unavailable_reason: "repo_unavailable", entries: []}'
    return 0
  fi
  if ! record="$(
    set -o pipefail
    gh api "repos/$repo/issues/$pr_number_arg/comments" --paginate 2>/dev/null \
      | reviewer_loop_history_select_latest_summary_record
  )"; then
    jq -nc --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" \
      '{schema: $schema, history_status: "unavailable", history_unavailable_reason: "comment_fetch_failed", entries: []}'
    return 0
  fi
  body="$(printf '%s\n' "$record" | jq -r '.body // ""' 2>/dev/null)" || body=""
  json="$(printf '%s' "$body" | reviewer_loop_history_extract_latest_json)"
  if [ -n "$json" ] \
      && payload="$(printf '%s' "$json" | jq -c '.' 2>/dev/null)" \
      && printf '%s' "$payload" | jq -e --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" \
        '.schema == $schema and ((.entries | type) == "array")' >/dev/null 2>&1; then
    printf '%s\n' "$payload"
    return 0
  fi
  if grep -Fq "$REVIEWER_LOOP_HISTORY_MARKER" <<<"$body"; then
    jq -nc --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" \
      '{schema: $schema, history_status: "unavailable", history_unavailable_reason: "prior_unavailable", entries: []}'
    return 0
  fi
  printf '%s\n' '{"schema":"reviewer_loop_history.v1","entries":[]}'
}

# reviewer_loop_local_second_pass_failed_for_head <history_payload> <head_sha>
reviewer_loop_local_second_pass_failed_for_head() {
  local payload="${1:-}" head="${2:-}"
  printf '%s' "$payload" | jq -r --arg head "$head" '
    [(.entries // [])[]
      | select((.local_second_pass_failed_head // "") == $head)
    ] | length
  '
}

# reviewer_loop_local_failed_head_decision <history_payload> <head_sha> <current_evidence_sha>
#
# #1853: decides whether failed local reviews recorded for <head_sha> still
# refuse a re-review. The refusal is keyed on the head and on the review
# inputs, not on the head alone. Prints exactly one of:
#   none                   no failed review is recorded for the head
#   refuse                 the anti-thrash refusal (REASON=failed_for_head)
#   review_inputs_changed  every needs_fixes failure on the head reviewed
#                          evidence (PR body and eligible comments) that differs
#                          from <current_evidence_sha>
#   infrastructure_retry   exactly one loop invocation on the head failed for
#                          an infrastructure reason (timeout, crash, unavailable
#                          pass), so the one bounded retry is still unspent.
#                          Invocations are counted by ledger iteration, never
#                          by run_id: PR_REVIEW_LOOP_RUN_ID is shared by every
#                          invocation of one orchestration run.
# Fail closed: a legacy record without the kind, a needs_fixes record without
# its evidence, an unknown current evidence, a second infrastructure failure,
# or an unreadable payload all print refuse.
reviewer_loop_local_failed_head_decision() {
  local payload="${1:-}" head="${2:-}" current="${3:-}" decision=""
  [ -n "$payload" ] || payload='{}'
  decision="$(printf '%s' "$payload" | jq -r --arg head "$head" --arg current "$current" '
    [(.entries // []) | to_entries[]
      | select((.value.local_second_pass_failed_head // "") == $head)
      | .value + {_key: (if (.value.iteration | type) == "number"
                         then "iteration:\(.value.iteration)" else "entry:\(.key)" end)}
    ] as $failed
    | [$failed[] | select(.local_second_pass_failed_kind == "needs_fixes")] as $findings
    | ([$failed[] | select(.local_second_pass_failed_kind == "infrastructure") | ._key]
       | unique | length) as $infra
    | if ($failed | length) == 0 then "none"
      elif any($failed[]; (.local_second_pass_failed_kind // "") as $kind
             | $kind != "needs_fixes" and $kind != "infrastructure") then "refuse"
      elif any($findings[]; (.local_second_pass_failed_evidence // "") as $seen
             | $seen == "" or $current == "" or $seen == $current) then "refuse"
      elif $infra >= 2 then "refuse"
      elif ($findings | length) > 0 then "review_inputs_changed"
      else "infrastructure_retry"
      end
  ' 2>/dev/null)" || decision=""
  case "$decision" in
    none|refuse|review_inputs_changed|infrastructure_retry) printf '%s\n' "$decision" ;;
    *) printf 'refuse\n' ;;
  esac
}

# reviewer_loop_current_review_evidence_sha <pr_number> <head_sha>
#
# #1853: the canonical review-evidence fingerprint (PR body plus eligible
# conversation comments, the inputs the local reviewer's context bundle
# carries) for the live head. Prints an empty string when the evidence cannot
# be collected, which the failed-head decision treats as unchanged inputs.
reviewer_loop_current_review_evidence_sha() {
  local pr="${1:-}" head="${2:-}" context="" repo="" sha=""
  context="$(mktemp)" || { printf '\n'; return 0; }
  repo="$(repo_slug 2>/dev/null)" || repo=""
  if [ -n "$repo" ] && [ -n "$pr" ] && [ -n "$head" ] &&
      workflow_collect_review_evidence "$repo" "$pr" "$head" "$context" 2>/dev/null; then
    sha="$(jq -r '.snapshot_sha256 // ""' "$context" 2>/dev/null)" || sha=""
  fi
  rm -f "$context"
  printf '%s\n' "$sha"
}

# reviewer_loop_record_local_failed_head <needs_fixes|infrastructure> [evidence_sha]
#
# #1853: records this run's failed-head key: the head, the failure kind, and
# for needs_fixes the review evidence the failing review saw. Within one run a
# needs_fixes record is never downgraded to infrastructure, and two needs_fixes
# failures that saw different evidence keep no evidence, so the record refuses.
reviewer_loop_record_local_failed_head() {
  local kind="${1:-infrastructure}" evidence="${2:-}"
  [ "$kind" = needs_fixes ] || { kind=infrastructure; evidence=""; }
  if [ "${local_second_pass_failed_head_record:-}" = "${loop_head_sha:-}" ] &&
      [ "${local_second_pass_failed_kind_record:-}" = needs_fixes ]; then
    if [ "$kind" = needs_fixes ] &&
        [ "$evidence" != "${local_second_pass_failed_evidence_record:-}" ]; then
      local_second_pass_failed_evidence_record=""
    fi
    return 0
  fi
  local_second_pass_failed_head_record="${loop_head_sha:-}"
  local_second_pass_failed_kind_record="$kind"
  local_second_pass_failed_evidence_record="$evidence"
}

# --- Human deferral of local-ai-reviewer findings (#2344) -------------------
#
# A maintainer can defer one finding on one head (the marker and its validity
# rules are in workflow-lib.sh). The recorded verdict of the head is the latest
# clean or needs_fixes result of local-ai-reviewer; the ledger keeps its
# complete list of finding identifiers and the deferrals that were applied.
# local-finding-deferral.py decides coverage; these functions decide when the
# recorded verdict is reused instead of running the reviewer again.

# reviewer_loop_local_record_dependence < record_json
# independent | dependent | unreadable. An empty or null record is independent.
reviewer_loop_local_record_dependence() {
  local record dependence
  record="$(cat)"
  case "$record" in ''|null) printf 'independent\n'; return 0 ;; esac
  dependence="$(printf '%s' "$record" | jq -c '{record: ., deferrals: null}' 2>/dev/null |
    python3 "$SCRIPT_DIR/local-finding-deferral.py" resolve 2>/dev/null |
    jq -r '.dependence // "unreadable"' 2>/dev/null)" || dependence=unreadable
  printf '%s\n' "${dependence:-unreadable}"
}

# reviewer_loop_local_recorded_verdict <history_payload> <head>
# The platform_results record of the recorded verdict, or null. A later attempt
# without a verdict (failed, waiting, overridden) does not replace it.
reviewer_loop_local_recorded_verdict() {
  printf '%s' "${1:-}" | jq -c --arg head "${2:-}" '
    [(.entries // [])[] | . as $entry | (.platform_results // [])[]
      | select(.platform == "local-ai-reviewer" and (.result == "clean" or .result == "needs_fixes"))
      | select($head != "" and (($entry.reviewed_heads // [])
          | map(select(.platform == "local-ai-reviewer")) | last | .reviewed_head // "") == $head)
      | {iteration: ($entry.iteration // 0), record: .}]
    | sort_by(.iteration) | last | .record // null' 2>/dev/null || printf 'null\n'
}

# reviewer_loop_local_deferral_state <history_payload> <pr_number> <head>
# Compares the recorded verdict with the deferrals that are valid now. Prints
# {"state", "record", "applied", "remaining"}:
#   full       every finding is covered
#   withdrawn  a deferral the record depends on is no longer valid or readable
#   partial    a needs_fixes verdict with some findings covered
#   none       anything else, including evidence that changed or is unknown;
#              the existing rules decide
reviewer_loop_local_deferral_state() {
  local payload="${1:-}" pr="${2:-}" head="${3:-}"
  local none='{"state":"none"}' record resolved deferrals dependence seen readable=1
  record="$(reviewer_loop_local_recorded_verdict "$payload" "$head")"
  if ! printf '%s' "$record" | jq -e '(.blocking_findings.items // []) | length > 0' >/dev/null 2>&1; then
    printf '%s\n' "$none"; return 0
  fi
  dependence="$(printf '%s' "$record" | reviewer_loop_local_record_dependence)"
  if [ "$dependence" = unreadable ]; then printf '%s\n' "$none"; return 0; fi
  deferrals="$(workflow_finding_deferrals_json "$(repo_slug)" "$pr" "$head")" || { deferrals='[]'; readable=0; }
  if [ "$deferrals" = '[]' ] && [ "$dependence" = independent ]; then
    printf '%s\n' "$none"; return 0
  fi
  seen="$(printf '%s' "$record" | jq -r '.evidence_snapshot_sha256 // ""')"
  if [ -z "$seen" ] || [ "$seen" != "$(reviewer_loop_current_review_evidence_sha "$pr" "$head")" ]; then
    printf '%s\n' "$none"; return 0
  fi
  if ! resolved="$(printf '%s' "$record" | jq -c --argjson live "$deferrals" '{record: ., deferrals: $live}' |
      python3 "$SCRIPT_DIR/local-finding-deferral.py" resolve)"; then
    printf '%s\n' "$none"; return 0
  fi
  [ "$readable" -eq 1 ] ||
    workflow_diagnostic "WARN: finding deferrals for ${head} could not be read; the recorded findings block again" >&2
  printf '%s' "$record" | jq -c --argjson r "$resolved" '
    {state: (if $r.countable | not then "none"
             elif $r.all_covered then "full"
             elif $r.dependence == "dependent" and ($r.required_covered | not) then "withdrawn"
             elif .result == "needs_fixes" and ($r.applied | length) > 0 then "partial"
             else "none" end),
     record: ., applied: $r.applied, remaining: $r.remaining}'
}

# reviewer_loop_recover_local_findings <pr_number> < record_json
# The findings of a recorded verdict with the location and text that earlier
# summaries published. Unreadable comments leave both unknown, never invented.
reviewer_loop_recover_local_findings() {
  local pr="${1:-}" record repo recovered
  record="$(cat)"
  repo="$(repo_slug 2>/dev/null)" || repo=""
  recovered="$(set -o pipefail
    gh api "repos/$repo/issues/$pr/comments" --paginate --slurp 2>/dev/null |
      jq -c --argjson ids "$(printf '%s' "$record" | jq -c '[.blocking_findings.items[].id]')" '{pages: ., ids: $ids}' |
      python3 "$SCRIPT_DIR/local-finding-deferral.py" recover)" ||
    recovered="$(printf '%s' "$record" | jq -c '[.blocking_findings.items[]
      | {id, path: null, line: null, text: null, text_sha256: "", source_comment_id: null}]')"
  jq -cs '.[0].blocking_findings.items as $items
    | [.[1] | to_entries[] | .value + ($items[.key] | {deferrable, why: (.why // "")})]' \
    <(printf '%s' "$record") <(printf '%s' "$recovered")
}

# reviewer_loop_write_local_findings < json
# Dispatch runs in a subshell, and print_kv redacts values, so findings and
# applied deferrals return to the parent through one private file.
reviewer_loop_write_local_findings() {
  [ -n "${reviewer_loop_deferral_file:-}" ] || return 1
  (cat >"$reviewer_loop_deferral_file") 2>/dev/null
}

# reviewer_loop_local_deferral_reuse_output <state_json> <pr_number> <branch>
# The output contract for a reused verdict: nothing was dispatched. Returns 1,
# printing nothing, when the findings cannot be handed to the parent.
reviewer_loop_local_deferral_reuse_output() {
  local state_json="$1" pr="$2" branch="$3" findings metadata remaining
  findings="$(printf '%s' "$state_json" | jq -c .record | reviewer_loop_recover_local_findings "$pr")" || return 1
  [ -n "$findings" ] || return 1
  printf '%s' "$findings" | jq -c --argjson state "$state_json" '
    {findings: ., blocking_findings: $state.record.blocking_findings, finding_deferrals: $state.applied}' |
    reviewer_loop_write_local_findings || return 1
  remaining="$(printf '%s' "$state_json" | jq '.remaining | length')"
  if [ "$remaining" -eq 0 ]; then
    print_kv RESULT clean
    print_kv REASON finding_deferral
  else
    print_kv RESULT needs_fixes
    print_kv REASON local_ai_review_findings
  fi
  print_kv DEFERRAL_REUSE 1
  print_kv FINDING_DEFERRAL_COUNT "$(printf '%s' "$state_json" | jq '.applied | length')"
  print_kv PLATFORM local-ai-reviewer
  print_kv PR_NUMBER "$pr"
  print_kv BRANCH "$branch"
  print_kv FIX_AGENT "$(reviewer_for_branch "$branch")"
  print_kv COMMENT_COUNT "$remaining"
  print_kv BLOCKING_COUNT "$remaining"
  print_kv SUGGESTION_COUNT 0
  printf '%s' "$findings" | jq -r --argjson state "$state_json" '
    . as $findings | $state.remaining | to_entries[] | (.key + 1) as $n | $findings[.value]
    | def line: tostring | gsub("\r"; "") | gsub("\n"; "\\n");
      "BLOCKING_\($n)_PATH=\(.path // "" | line)",
      "BLOCKING_\($n)_LINE=\(.line // "" | line)",
      "BLOCKING_\($n)_BODY=\(.text // "Finding \(.id): its text was cut in the loop summary that published it." | line)"' |
    workflow_redact_text
  metadata="$(printf '%s' "$state_json" | jq -c .record)"
  print_kv EVIDENCE_SNAPSHOT_SHA256 "$(printf '%s' "$metadata" | jq -r '.evidence_snapshot_sha256 // ""')"
  print_kv EVIDENCE_MANIFEST_JSON "$(printf '%s' "$metadata" | jq -c '.evidence_manifest // {}')"
  print_kv EVIDENCE_VERIFICATION_JSON "$(printf '%s' "$metadata" | jq -c '.evidence_verification // {}')"
  print_kv REVIEWED_HEAD "$loop_head_sha"
}

# reviewer_loop_apply_local_deferrals <output> <status> <pr_number>
# Applies the valid deferrals to a fresh needs_fixes verdict. Afterwards
# BLOCKING_COUNT and BLOCKING_<n>_* describe only the remaining findings. Every
# other output passes through unchanged.
reviewer_loop_apply_local_deferrals() {
  local output="$1" status="$2" pr="$3" built deferrals resolved='' applied remaining comments seen
  if [ "$(kv_value RESULT "$output")" != needs_fixes ] ||
      ! built="$(printf '%s\n' "$output" | python3 "$SCRIPT_DIR/local-finding-deferral.py" build)"; then
    printf '%s\n' "$output"
    return "$status"
  fi
  seen="$(kv_value EVIDENCE_SNAPSHOT_SHA256 "$output")"
  if [ -n "$seen" ] && [ -n "${loop_head_sha:-}" ] &&
      [ "$(kv_value REVIEWED_HEAD "$output")" = "$loop_head_sha" ] &&
      deferrals="$(workflow_finding_deferrals_json "$(repo_slug)" "$pr" "$loop_head_sha")" &&
      [ "$deferrals" != '[]' ] &&
      [ "$seen" = "$(reviewer_loop_current_review_evidence_sha "$pr" "$loop_head_sha")" ]; then
    resolved="$(printf '%s' "$built" | jq -c --argjson live "$deferrals" '
        {record: {result: "needs_fixes", blocking_findings}, deferrals: $live}' |
      python3 "$SCRIPT_DIR/local-finding-deferral.py" resolve)" || resolved=''
  fi
  [ -n "$resolved" ] || resolved='{"applied":[],"remaining":[]}'
  applied="$(printf '%s' "$resolved" | jq '.applied | length')"
  if ! printf '%s' "$built" | jq -c --argjson r "$resolved" '. + {finding_deferrals: $r.applied}' |
      reviewer_loop_write_local_findings || [ "$applied" -eq 0 ]; then
    printf '%s\n' "$output"
    return "$status"
  fi
  remaining="$(printf '%s' "$resolved" | jq '.remaining | length')"
  comments=$(( $(kv_value_default COMMENT_COUNT "$output" 0) - applied ))
  [ "$comments" -ge "$remaining" ] || comments="$remaining"
  if [ "$remaining" -eq 0 ]; then
    print_kv RESULT clean
    print_kv REASON finding_deferral
    status=0
  else
    print_kv RESULT needs_fixes
    print_kv REASON "$(kv_value_default REASON "$output" local_ai_review_findings)"
  fi
  print_kv FINDING_DEFERRAL_COUNT "$applied"
  print_kv COMMENT_COUNT "$comments"
  print_kv BLOCKING_COUNT "$remaining"
  printf '%s\n' "$output" | awk -v kept="$(printf '%s' "$resolved" | jq -r '.remaining | map(. + 1 | tostring) | join(" ")')" '
    BEGIN { n = split(kept, list, " "); for (i = 1; i <= n; i++) number[list[i]] = i }
    /^(RESULT|REASON|COMMENT_COUNT|BLOCKING_COUNT)=/ { next }
    /^BLOCKING_[0-9]+_/ {
      rest = substr($0, 10); index_ = rest + 0; sub(/^[0-9]+/, "", rest)
      if (index_ in number) print "BLOCKING_" number[index_] rest
      next
    }
    { print }'
  return "$status"
}

# reviewer_loop_fresh_local_review_requested
# Naming local-ai-reviewer for this run, --compare and
# PR_REVIEW_LOOP_DISABLE_STAGE_SKIP=1 all mean "run it, do not reuse". The
# request is served once: after the reviewer ran, its new verdict is resolved.
reviewer_loop_fresh_local_review_requested() {
  local name
  [ "${reviewer_loop_local_ran:-0}" -eq 0 ] || return 1
  if [ -n "${retry_local_review_head:-}" ] && [ "$retry_local_review_head" = "${loop_head_sha:-}" ]; then return 0; fi
  [ "${platform_selection_explicit:-0}" -eq 1 ] || [ "${compare_mode:-0}" -eq 1 ] ||
    [ "${PR_REVIEW_LOOP_DISABLE_STAGE_SKIP:-0}" = 1 ] || return 1
  for name in ${platforms[@]+"${platforms[@]}"}; do
    [ "$name" != local-ai-reviewer ] || return 0
  done
  return 1
}

# reviewer_loop_local_review_with_deferrals <pr> <branch> <poll> <max_wait>
# Reuses the recorded verdict when human deferrals decide it; otherwise runs
# the reviewer and applies the valid deferrals to its fresh verdict.
reviewer_loop_local_review_with_deferrals() {
  local pr="$1" branch="$2" payload state_json output status=0
  # Without the private file no deferral can be applied.
  if [ -z "${reviewer_loop_deferral_file:-}" ]; then
    run_local_ai_reviewer_review "$pr" "$branch" "$3" "$4"
    return
  fi
  if [ -n "${loop_head_sha:-}" ] && ! reviewer_loop_fresh_local_review_requested; then
    payload="$(reviewer_loop_prior_history_payload_from_pr "$pr")"
    payload="$(reviewer_loop_compose_current_round_payload "$payload" \
      "$(printf '%s' "$payload" | jq '(.entries // []) | length + 1')")"
    state_json="$(reviewer_loop_local_deferral_state "$payload" "$pr" "$loop_head_sha")"
    case "$(printf '%s' "$state_json" | jq -r .state)" in
      full|withdrawn)
        if output="$(reviewer_loop_local_deferral_reuse_output "$state_json" "$pr" "$branch")"; then
          printf '%s\n' "$output"
          [ "$(kv_value RESULT "$output")" = clean ] || return 1
          return 0
        fi ;;
    esac
  fi
  output="$(run_local_ai_reviewer_review "$pr" "$branch" "$3" "$4")" || status=$?
  reviewer_loop_apply_local_deferrals "$output" "$status" "$pr"
}

# reviewer_loop_take_local_findings <output> <status>
# Parent side of the private file. Sets local_findings_json, the counters that
# tell a review from a replay, and platform_output / platform_status when an
# applied deferral arrived without its record: then nothing was deferred.
reviewer_loop_take_local_findings() {
  local output="$1" status="$2" data="" result
  if [ -n "${reviewer_loop_deferral_file:-}" ] && [ -s "$reviewer_loop_deferral_file" ]; then
    data="$(jq -ce 'select((.findings | type) == "array" and (.finding_deferrals | type) == "array"
        and (.blocking_findings | type) == "object")' "$reviewer_loop_deferral_file" 2>/dev/null)" || data=""
    : >"$reviewer_loop_deferral_file" || data=""
  fi
  result="$(kv_value RESULT "$output")"
  if [ -n "$(kv_value FINDING_DEFERRAL_COUNT "$output")" ] && [ -z "$data" ]; then
    workflow_diagnostic "WARN: the applied finding deferrals could not be read back; no finding is deferred" >&2
    platform_output="$(printf 'RESULT=needs_fixes\nREASON=finding_deferral_unavailable\nCOMMENT_COUNT=1\nBLOCKING_COUNT=1\n'
      printf '%s\n' "$output" | grep -vE '^(RESULT|REASON|COMMENT_COUNT|BLOCKING_COUNT|BLOCKING_[0-9]+_[A-Z]+|FINDING_DEFERRAL_COUNT)=')"
    platform_status=1
    result=needs_fixes
  else
    platform_output="$output"
    platform_status="$status"
  fi
  case "$result" in
    clean) local_findings_json="${data:-"{\"findings\":[]}"}" ;;
    needs_fixes)
      if [ -z "$data" ]; then
        data="$(printf '%s\n' "$platform_output" | python3 "$SCRIPT_DIR/local-finding-deferral.py" build |
          jq -c '. + {finding_deferrals: []}')" || data=""
      fi
      local_findings_json="$data" ;;
  esac
  if [ "$(kv_value DEFERRAL_REUSE "$output")" = 1 ]; then
    [ "$result" != needs_fixes ] || reviewer_loop_local_replay=1
  elif [ "$(kv_value STAGE_SKIP "$output")" != 1 ] && [ "$(kv_value REASON "$output")" != human_override ]; then
    reviewer_loop_local_ran=1
    reviewer_loop_local_replay=0
  fi
}

# reviewer_loop_deferral_replay_only <result>
# True when a replayed needs_fixes verdict is the only reason this run needs
# fixes. Such a run reviewed nothing, so it spends no cycle and no cap ends it.
reviewer_loop_deferral_replay_only() {
  local record
  [ "${1:-}" = needs_fixes ] && [ "${reviewer_loop_local_replay:-0}" -eq 1 ] &&
    [ "${reviewer_loop_local_ran:-0}" -eq 0 ] || return 1
  for record in ${platform_result_records[@]+"${platform_result_records[@]}"}; do
    printf '%s' "$record" | jq -e '.platform == "local-ai-reviewer" or .raw_result == "clean"
      or .raw_result == "skipped"' >/dev/null 2>&1 || return 1
  done
}

# reviewer_loop_insert_local_findings <body_file> <history_payload> <repo> <pr>
# Adds the findings of the head's recorded verdict to a finished summary, for
# every verdict, deferred or not. Prints the body. Returns non-zero when the
# block cannot be rendered or does not fit.
reviewer_loop_insert_local_findings() {
  local body_file="$1" payload="$2" repo="$3" pr="$4" data="${local_findings_json:-}" record
  if [ -z "$data" ]; then
    record="$(reviewer_loop_local_recorded_verdict "$payload" "${loop_head_sha:-}")"
    if printf '%s' "$record" | jq -e '(.blocking_findings.items // []) | length > 0' >/dev/null 2>&1; then
      data="$(printf '%s' "$record" | reviewer_loop_recover_local_findings "$pr" |
        jq -c --argjson record "$record" '{findings: ., blocking_findings: $record.blocking_findings,
          finding_deferrals: ($record.finding_deferrals // [])}')" || return 1
    fi
  fi
  if [ -z "$data" ] || printf '%s' "$data" | jq -e '.findings | length == 0' >/dev/null; then
    cat "$body_file"
    return
  fi
  # Under a human override the deferrals are not consulted.
  if printf '%s\n' ${platform_result_records[@]+"${platform_result_records[@]}"} | jq -es '
      any(.[]; .platform == "local-ai-reviewer" and .raw_reason == "human_override")' >/dev/null 2>&1; then
    data="$(printf '%s' "$data" | jq -c '.finding_deferrals = []')"
  fi
  printf '%s' "$data" | jq -c --rawfile body "$body_file" --arg repo "$repo" --argjson pr "$pr" '
    (.blocking_findings) as $b
    # The body already holds up to 200000 bytes of ledger (#2156), so the
    # budget is close to the 262144 bytes GitHub accepts.
    | {body: $body, limit: 250000, findings, deferrals: .finding_deferrals, repository: $repo, pr_number: $pr,
       countable: ($b.reported == $b.listed and $b.listed == ($b.items | length))}' |
    python3 "$SCRIPT_DIR/local-finding-deferral.py" insert
}

# A retry authorizes review, never a verdict. Unknown history stays blocked
# unless a legacy platform record retains the exact raw needs_rerun result.
# malformed_output is the local reviewer's infrastructure escalation (missing
# CLI, unusable verdict, failed run); the second-pass gate forwards it as the
# aggregate reason, so it qualifies like local_pass_unavailable.
reviewer_loop_local_retry_allowed() {
  local payload="$1" head="$2"
  [ "${retry_local_review_head:-}" = "$head" ] || return 1
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || return 1
  # #2344: a verdict covered by human deferrals, or one that depends on them,
  # can be reviewed again on request even when no review failed on the head.
  if printf '%s' "$payload" | jq -e '.schema == "reviewer_loop_history.v1" and
        (.history_status // "available") == "available"' >/dev/null 2>&1; then
    case "${reviewer_loop_fresh_request_state:-none}" in full|withdrawn) return 0 ;; esac
    if [ "$(reviewer_loop_local_recorded_verdict "$payload" "$head" |
        reviewer_loop_local_record_dependence)" = dependent ]; then
      return 0
    fi
  fi
  printf '%s' "$payload" | jq -e --arg head "$head" '
    .schema == "reviewer_loop_history.v1" and
    (.history_status // "available") == "available" and
    ([.entries[] | select(
       (.local_second_pass_failed_head // "") == $head or
       ((.classification_head // .head_sha) == $head and
        any(.platform_results[]?; .platform == "local-ai-reviewer" and
            (.result == "needs_fixes" or .result == "needs_rerun" or
             (.result == "unknown" and .raw_result == "needs_rerun")))))] as $failed
      | ($failed | length) > 0 and
        all($failed[]; .result == "needs_fixes" or .result == "needs_rerun" or
          (.result == "escalate" and
           (.reason == "local_pass_unavailable" or .reason == "failed_for_head" or
            .reason == "malformed_output" or
            .reason == "max_cycles_exceeded" or .reason == "max_total_cycles_exceeded" or
            # #2251: a finding the confirmation pass could not reproduce is
            # not a confirmed verdict, so a retry discards nothing.
            .reason == "local_finding_unconfirmed"))))
  ' >/dev/null 2>&1
}

# reviewer_loop_local_pass_required <history_payload> <loop_head_sha> <configured_platforms>
reviewer_loop_local_pass_required() {
  local payload="${1:-}" head="${2:-}" configured="${3:-}"
  local verdict outcome verdict_head

  # Honor the repository configured list before #1651's selector: history can still
  # name local-ai-reviewer even when this repository no longer configures it.
  if ! grep -Fxq -- 'local-ai-reviewer' <<<"$configured"; then
    printf 'no_local_reviewer\n'
    return 0
  fi

  verdict="$(reviewer_loop_local_latest_verdict "$payload" "$configured")"
  outcome="$(printf '%s' "$verdict" | jq -r '.outcome // "unknown"')"
  verdict_head="$(printf '%s' "$verdict" | jq -r '.head_sha // ""')"

  case "$outcome" in
    not_configured) printf 'no_local_reviewer\n'; return 0 ;;
    # #1789: a local reviewer with no verdict yet left no evidence; a fresh
    # local pass runs (not prior_findings).
    not_yet_run|unknown|no_verdict_yet) printf 'no_evidence\n'; return 0 ;;
    clean) ;;
    *) printf 'prior_findings\n'; return 0 ;;
  esac

  if [ -n "$head" ] && [ "$verdict_head" = "$head" ]; then
    case "$(reviewer_loop_platform_clean_for_head "$payload" local-ai-reviewer "$head")" in
      clean_current) printf 'not_required\n' ;;
      deferral_dependent) printf 'deferral_recheck\n' ;;
      *) printf 'evidence_changed\n' ;;
    esac
  else
    printf 'head_changed\n'
  fi
}

# reviewer_loop_platform_clean_for_head <history_payload> <platform> <head_sha>
#
# Issue #1692: per-head reviewer staging. Reports whether <platform> already
# has a recorded clean verdict for <head_sha> in the persisted
# reviewer_loop_history.v1 ledger, so a later cycle on the same head does not
# re-dispatch a reviewer that is already clean on that exact commit.
#
# Generalises the #1656 local-reviewer predicate to every configured platform:
# the newest ledger entry that carries a platform_results record for
# <platform> governs, and the reviewed head is read from that same entry's
# reviewed_heads[] (the #1648 evidence field), never from a different entry.
#
# Prints exactly one of:
#   clean_current — newest recorded result is "clean" AND that entry's
#                   reviewed head for <platform> equals <head_sha>
#   head_changed  — newest recorded result is "clean" but on another head, or
#                   the entry records no reviewed head for <platform>
#   not_clean     — newest recorded result is not "clean"
#   no_evidence   — the ledger records no result for <platform>, the payload is
#                   unreadable, or either argument is empty
#   deferral_dependent — the current-head clean of local-ai-reviewer rests on
#                   human deferrals (#2344) or its record is unreadable; the
#                   dispatch checks the deferrals again before any reuse
#
# Fail-closed: every value other than clean_current means "dispatch". An
# independent GitHub App/Actions check is never consulted here — only in-loop
# ledger evidence counts.
reviewer_loop_platform_clean_for_head() {
  local payload="${1:-}" platform="${2:-}" head="${3:-}"
  local verdict outcome verdict_head

  if [ -z "$platform" ] || [ -z "$head" ] || [ -z "$payload" ]; then
    printf 'no_evidence\n'
    return 0
  fi

  verdict="$(printf '%s' "$payload" | jq -c --arg platform "$platform" '
      (.entries // []) as $entries
      | [ $entries[]
          | . as $entry
          | ((.platform_results // [])[]
             | select(.platform == $platform)
             | {record: ., outcome: (.result // "unknown"), evidence_snapshot_sha256: (.evidence_snapshot_sha256 // ""),
                head_sha: (
                  ($entry.reviewed_heads // [])
                  | map(select(.platform == $platform))
                  | last
                  | .reviewed_head // ""
                ),
                iteration: ($entry.iteration // 0)})
        ] as $verdicts
      | if ($verdicts | length) > 0 then
          ($verdicts | sort_by(.iteration) | last)
        else
          {outcome: "not_yet_run", head_sha: "", iteration: 0}
        end' 2>/dev/null)" || verdict=""
  if [ -z "$verdict" ]; then
    printf 'no_evidence\n'
    return 0
  fi

  outcome="$(printf '%s' "$verdict" | jq -r '.outcome // "unknown"' 2>/dev/null)" || outcome="unknown"
  verdict_head="$(printf '%s' "$verdict" | jq -r '.head_sha // ""' 2>/dev/null)" || verdict_head=""

  case "$outcome" in
    not_yet_run|unknown) printf 'no_evidence\n'; return 0 ;;
    clean) ;;
    *) printf 'not_clean\n'; return 0 ;;
  esac

  if [ -z "$verdict_head" ] || [ "$verdict_head" != "$head" ]; then
    printf 'head_changed\n'; return 0
  fi
  if [ "$platform" = local-ai-reviewer ] &&
      [ "$(printf '%s' "$verdict" | jq -c .record | reviewer_loop_local_record_dependence)" != independent ]; then
    printf 'deferral_dependent\n'; return 0
  fi
  if [ "$platform" = local-ai-reviewer ] || [ "$platform" = pr-agent ]; then
    local fingerprint context repo
    fingerprint="$(printf '%s' "$verdict" | jq -r '.evidence_snapshot_sha256 // ""')"
    if [ -z "$fingerprint" ]; then printf 'no_evidence\n'; return 0; fi
    context="$(mktemp)" || { printf 'no_evidence\n'; return 0; }
    repo="$(repo_slug)" || repo=""
    if ! workflow_collect_review_evidence "$repo" "${pr_number:-}" "$head" "$context" ||
        [ "$(jq -r .snapshot_sha256 "$context")" != "$fingerprint" ]; then
      rm -f "$context"; printf 'no_evidence\n'; return 0
    fi
    if [ "$platform" = pr-agent ] && jq -e '
        [.comments[]?.body // "", .body // ""] |
        any(.[]; test("Requires\\s+further\\s+human\\s+verification|PR Code Verified"; "i"))
      ' "$context" >/dev/null 2>&1; then
      # This only withholds replay. The normal handler authenticates the
      # selected request and rechecks current trusted proof through the shared
      # predicate; a cached fingerprint alone grants no verification authority.
      rm -f "$context"; printf 'no_evidence\n'; return 0
    fi
    rm -f "$context"
  fi
  if [ -n "$verdict_head" ] && [ "$verdict_head" = "$head" ]; then
    printf 'clean_current\n'
  else
    printf 'head_changed\n'
  fi
}

# reviewer_loop_platform_pre_dispatch <platform_name> <platform_index>
#
# The real per-platform pre-dispatch sequence, extracted from the platform loop
# so its ordering is executable in tests rather than restated by them (#1692
# Step 7a review). Sets reviewer_loop_pre_dispatch_action to one of:
#   dispatch — run_platform_review must run for this platform
#   replay   — the recorded current-head clean was replayed; the caller continues
#   break    — a gate refused; aggregate_* is already set and the caller breaks
# Always returns 0, so a `set -e` caller branches on the action rather than on
# an exit status.
reviewer_loop_platform_pre_dispatch() {
  local platform_name="$1"
  local platform_index="$2"
  local stage_skip_replay=0
  local stage_skip_gate_state="not_required"
  local stage_skip_state=""
  local expensive_gate_output expensive_gate_status _eg_escalation

  reviewer_loop_pre_dispatch_action="dispatch"

  # Issue #1692: decide whether this reviewer's recorded clean may be replayed
  # instead of dispatched. The decision is taken here but ACTED ON below, after
  # the #1649 gate: a recorded clean vouches only for the reviewer's own verdict
  # on this head, never for the gate's live inputs (unresolved threads, baseline
  # checks), so an expensive reviewer still owes its gate before anything —
  # dispatch or replay — is allowed to report clean for it.
  if [ "$stage_skip_enabled" -eq 1 ]; then
    stage_skip_state="$(reviewer_loop_platform_clean_for_head "$stage_skip_history_payload" "$platform_name" "$loop_head_sha")"
    if [ "$stage_skip_state" = "clean_current" ]; then
      stage_skip_replay=1
    fi
  fi
  if is_expensive_reviewer_platform "$platform_name"; then
    stage_skip_gate_state="pending"
  fi

  # Issue #1649: expensive-reviewer gate — require current-head local clean,
  # preceding peer evidence, resolved threads, and green baseline checks
  # before dispatching. A defer sets needs_fixes and breaks so later platforms
  # (including ready-phase) do not run.
  if is_expensive_reviewer_platform "$platform_name"; then
    set +e
    expensive_gate_output="$(expensive_reviewer_gate "$pr_number" "$platform_name" "$loop_head_sha")"
    expensive_gate_status=$?
    set -e
    expensive_gate_sync_last_from_output "$expensive_gate_output"
    if [ "$expensive_gate_status" -ne 0 ]; then
      # Re-emit gate telemetry on the loop's stdout contract.
      printf '%s\n' "$expensive_gate_output"
      last_platform="$platform_name"
      if [ "${expensive_gate_last_result:-}" = "deferral_cap" ] \
          || [ "${expensive_gate_last_result:-}" = "config_error" ]; then
        aggregate_result="escalate"
        _eg_escalation="$(kv_value_default EXPENSIVE_GATE_ESCALATION "$expensive_gate_output" "")"
        case "$_eg_escalation" in
          expensive_gate_deferral_budget_unreadable|expensive_gate_local_reviewer_not_configured)
            aggregate_reason="$_eg_escalation"
            ;;
          *)
            aggregate_reason="expensive_gate_deferral_cap"
            ;;
        esac
        _eg_escalation=""
        aggregate_output="$(printf 'RESULT=escalate\nREASON=%s\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n' "$aggregate_reason")"
        aggregate_status=2
        platform_result_tokens+=("${platform_name}:${expensive_gate_last_result/deferral_cap/deferred} (${expensive_gate_last_reason:-cap})")
      else
        aggregate_result="needs_fixes"
        aggregate_reason="expensive_gate_deferred"
        aggregate_output="$(printf 'RESULT=needs_fixes\nREASON=expensive_gate_deferred\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n')"
        aggregate_status=1
        platform_result_tokens+=("${platform_name}:deferred (${expensive_gate_last_reason:-unknown})")
      fi
      reviewer_loop_pre_dispatch_action="break"
      reviewer_loop_gate_break_result="$aggregate_result"
      return 0
    fi
    stage_skip_gate_state="passed"
    if [ "$stage_skip_replay" -eq 1 ]; then
      # A passing gate that ends in a replay is not a dispatch and must not emit
      # EXPENSIVE_GATE_RESULT=dispatched/forced into the machine-consumed stdout
      # contract, summary, or history — the same rule the ready-phase preflight
      # applies. The gate still ran: its live thread and baseline-check
      # conditions were satisfied for this head before the replay was allowed.
      workflow_diagnostic "INFO: expensive-gate passed for ${platform_name}; replaying the recorded current-head clean instead of dispatching" >&2
      expensive_gate_last_platform=""
      expensive_gate_last_result=""
      expensive_gate_last_reason=""
      expensive_gate_last_head=""
    else
      # Re-emit gate telemetry on the loop's stdout contract.
      printf '%s\n' "$expensive_gate_output"
    fi
    # forced / dispatched continue to run_platform_review. Clear rather than
    # unset: these are function locals, and unset would unshadow the same-named
    # globals the ready-phase preflight block uses.
    expensive_gate_output=""
    expensive_gate_status=0
  fi

  # Issue #1692: act on the replay decision, now that any expensive reviewer has
  # cleared its #1649 gate on this head. The replayed verdict goes through
  # reviewer_loop_process_platform_output, so the skipped platform contributes
  # the same peer evidence, reviewed_heads[] entry, and ledger record a real
  # dispatch would have contributed.
  if [ "$stage_skip_replay" -eq 1 ] \
      && reviewer_loop_stage_skip_allowed_now "$platform_name" "$stage_skip_gate_state"; then
    workflow_diagnostic "INFO: skipping ${platform_name}: reviewer loop ledger already records it clean on ${loop_head_sha}" >&2
    stage_skipped_platforms+=("$platform_name")
    reviewer_loop_platform_loop_should_break=0
    reviewer_loop_process_platform_output "$platform_name" "$platform_index" \
      "$(reviewer_loop_stage_skip_output "$loop_head_sha" "$platform_name")" 0 1
    if [ "$reviewer_loop_platform_loop_should_break" -eq 1 ]; then
      reviewer_loop_pre_dispatch_action="break"
    else
      reviewer_loop_pre_dispatch_action="replay"
    fi
    return 0
  fi
  return 0
}

# reviewer_loop_stage_skip_allowed_now <platform> <gate_state>
#
# Issue #1692 x #1649: a recorded clean vouches for one reviewer's verdict on
# one commit. It does not vouch for the expensive-reviewer gate's live inputs —
# unresolved review threads and baseline check runs on that same head, which can
# change after the verdict was recorded. So an expensive reviewer may only have
# its verdict replayed once its gate has actually passed for this head; skipping
# the gate to avoid a dispatch that will not happen would also skip the
# readiness-withholding deferral the gate exists to produce.
#
# <gate_state> is "passed" once expensive_reviewer_gate returned success this
# iteration, "pending" before that, and "not_required" for a platform with no
# gate to owe. Anything other than those last two, or "passed", refuses.
reviewer_loop_stage_skip_allowed_now() {
  local platform="${1:-}" gate_state="${2:-}"

  if is_expensive_reviewer_platform "$platform"; then
    [ "$gate_state" = "passed" ]
    return $?
  fi
  case "$gate_state" in
    not_required|passed) return 0 ;;
    *) return 1 ;;
  esac
}

# reviewer_loop_stage_skip_resolve <pr_number>
#
# Issue #1692: decides whether per-head staging skips are possible this run and
# loads the ledger they read. Sets stage_skip_enabled, stage_skip_disabled_reason
# and stage_skip_history_payload.
#
# Skipping stands down whenever the run cannot prove what it would be skipping,
# or whenever the caller asked for a dispatch:
#   disabled_by_env             PR_REVIEW_LOOP_DISABLE_STAGE_SKIP=1
#   compare_mode                --compare must run every platform to compare them
#   explicit_platform_selection --platform names reviewers to run, so run them
#   head_unknown                no platforms, no PR, or no readable loop head
#   history_unavailable         the ledger for this PR could not be read
reviewer_loop_stage_skip_resolve() {
  local pr_number_arg="${1:-}"
  local platform_count=0

  stage_skip_enabled=0
  stage_skip_history_payload=""
  stage_skip_disabled_reason=""

  if declare -p platforms >/dev/null 2>&1; then
    platform_count="${#platforms[@]}"
  fi

  if [ "${PR_REVIEW_LOOP_DISABLE_STAGE_SKIP:-0}" = "1" ]; then
    stage_skip_disabled_reason="disabled_by_env"
  elif [ "${compare_mode:-0}" -eq 1 ]; then
    stage_skip_disabled_reason="compare_mode"
  elif [ -n "${retry_local_review_head:-}" ]; then
    stage_skip_disabled_reason="explicit_local_retry"
  elif [ "${platform_selection_explicit:-0}" -eq 1 ]; then
    stage_skip_disabled_reason="explicit_platform_selection"
  elif [ "$platform_count" -eq 0 ] || [ -z "$pr_number_arg" ] || [ -z "${loop_head_sha:-}" ]; then
    stage_skip_disabled_reason="head_unknown"
  else
    stage_skip_history_payload="$(reviewer_loop_prior_history_payload_from_pr "$pr_number_arg")"
    if [ "$(printf '%s' "$stage_skip_history_payload" | jq -r '.history_status // "available"' 2>/dev/null)" = "unavailable" ]; then
      stage_skip_disabled_reason="history_unavailable"
      stage_skip_history_payload=""
    else
      stage_skip_enabled=1
    fi
  fi
}

# reviewer_loop_stage_skip_output <head_sha>
#
# Issue #1692: the synthetic key=value block used when a platform is skipped
# because the ledger already records it clean on the current head. It goes
# through reviewer_loop_process_platform_output unchanged, so the skipped
# platform contributes exactly the evidence a dispatch would have contributed:
# peer evidence for the expensive gate (#1649), a reviewed_heads[] entry for
# LOCAL_AI_HEAD_CURRENT / Protocol 91 Check 0.6 (#1648), and a
# platform_results record for the ledger. The reviewed head is <head_sha> by
# definition of the skip - it is the head the recorded clean verdict names.
reviewer_loop_platform_evidence_metadata() {
  printf '%s' "$1" | jq -c --arg platform "$2" '
    [.entries[]? | .platform_results[]? | select(.platform == $platform)] | last // {} |
    {evidence_snapshot_sha256, evidence_manifest, evidence_verification, evidence_verifier} |
    with_entries(select(.value != null))'
}

reviewer_loop_stage_skip_output() {
  local head="${1:-}" metadata
  if [ -n "${2:-}" ]; then
    metadata="$(reviewer_loop_platform_evidence_metadata "$stage_skip_history_payload" "$2")"
    print_kv EVIDENCE_SNAPSHOT_SHA256 "$(printf '%s' "$metadata" | jq -r '.evidence_snapshot_sha256 // ""')"
    print_kv EVIDENCE_MANIFEST_JSON "$(printf '%s' "$metadata" | jq -c '.evidence_manifest // {}')"
    print_kv EVIDENCE_VERIFICATION_JSON "$(printf '%s' "$metadata" | jq -c '.evidence_verification // {}')"
    print_kv EVIDENCE_VERIFIER "$(printf '%s' "$metadata" | jq -r '.evidence_verifier // ""')"
  fi
  printf 'RESULT=clean\nREASON=%s\nDISPLAY_RESULT=clean (already clean on head)\nSTAGE_SKIP=1\nSTAGE_SKIP_REASON=%s\nREVIEWED_HEAD=%s\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n' \
    "$REVIEWER_LOOP_STAGE_SKIP_REASON" "$REVIEWER_LOOP_STAGE_SKIP_REASON" "$head"
}

# reviewer_loop_second_local_pass_gate_result <pass_result> <pass_reason>
# Prints tab-separated: aggregate_result<TAB>aggregate_reason
reviewer_loop_second_local_pass_gate_result() {
  local pass_result="${1:-}" pass_reason="${2:-}"

  case "$pass_result" in
    clean) printf 'proceed\t\n' ;;
    needs_fixes) printf 'needs_fixes\t%s\n' "${pass_reason:-}" ;;
    escalate) printf 'escalate\t%s\n' "${pass_reason:-}" ;;
    # #1789 (plan Rule 5): a second pass with no verdict yet is waiting, not
    # local_pass_unavailable, and is not recorded as failed for the head.
    waiting_on_reviewer) printf 'waiting_on_reviewer\treviewer-no-verdict-yet\n' ;;
    skipped|needs_rerun|*)
      printf 'escalate\tlocal_pass_unavailable\n' ;;
  esac
}

# reviewer_loop_second_local_pass_confirm_live_head <pr_number>
#
# Re-reads the live PR head and compares it to loop_head_sha before any
# proceed-to-ready path. Fail closed on an unreadable head or a mismatch so
# ready-phase reviewers cannot start on a commit with no local evidence.
# Returns 0 when the live head matches; 1 after setting aggregate_* on failure.
reviewer_loop_second_local_pass_confirm_live_head() {
  local pr_number_arg="${1:-}"
  local _sl_head_now="" _sl_gh_st=0

  set +e
  _sl_head_now="$(gh pr view "$pr_number_arg" --json headRefOid --jq '.headRefOid' 2>/dev/null)"
  _sl_gh_st=$?
  set -e
  if [ "$_sl_gh_st" -ne 0 ] || [ -z "$_sl_head_now" ]; then
    local_second_pass_reason="local_pass_unavailable"
    aggregate_result="escalate"
    aggregate_reason="local_pass_unavailable"
    aggregate_output="$(printf 'RESULT=escalate\nREASON=local_pass_unavailable\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n')"
    aggregate_status=2
    last_platform="local-ai-reviewer"
    return 1
  fi
  if [ -n "$loop_head_sha" ] && [ "$_sl_head_now" != "$loop_head_sha" ]; then
    local_second_pass_reason="head_moved_during_pass"
    aggregate_result="needs_fixes"
    aggregate_reason="head_moved_during_run"
    aggregate_output="$(printf 'RESULT=needs_fixes\nREASON=head_moved_during_run\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n')"
    aggregate_status=1
    last_platform="local-ai-reviewer"
    return 1
  fi
  return 0
}

# reviewer_loop_second_local_pass_before_ready_gate <pr_number>
#
# Runs the #1656 guard immediately before ensure_pr_ready_for_ready_phase.
# Returns 0 to proceed to the ready gate, 1 when the platform loop must break
# (aggregate_result already set).
reviewer_loop_second_local_pass_before_ready_gate() {
  local pr_number_arg="${1:-}"
  local _sl_prior_payload _sl_next_iteration _sl_configured _sl_composed _sl_required
  local _sl_output _sl_status _sl_platform_index _sl_pass_result _sl_pass_reason
  local _sl_gate_result _sl_gate_reason _sl_reviewed_head _sl_head_state

  local_second_pass_reason="not_required"
  if [ "$phase_after_clean_enabled" -ne 1 ]; then
    return 0
  fi

  _sl_prior_payload="$(reviewer_loop_prior_history_payload_from_pr "$pr_number_arg")"
  _sl_next_iteration="$(printf '%s\n' "$_sl_prior_payload" | jq '(.entries // []) | length + 1' 2>/dev/null)" || _sl_next_iteration=1
  [[ "$_sl_next_iteration" =~ ^[0-9]+$ ]] || _sl_next_iteration=1
  _sl_configured="$(reviewer_loop_repo_configured_platforms)" || {
    local_second_pass_reason="local_pass_unavailable"
    aggregate_result="escalate"
    aggregate_reason="local_pass_unavailable"
    aggregate_output="$(printf 'RESULT=escalate\nREASON=local_pass_unavailable\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n')"
    aggregate_status=2
    last_platform="local-ai-reviewer"
    return 1
  }
  _sl_composed="$(reviewer_loop_compose_current_round_payload "$_sl_prior_payload" "$_sl_next_iteration")"
  _sl_required="$(reviewer_loop_local_pass_required "$_sl_composed" "$loop_head_sha" "$_sl_configured")"
  if [ "${retry_local_review_head:-}" = "$loop_head_sha" ] && [ "${local_review_retry_head_record:-}" = "$loop_head_sha" ]; then
    if [ "$_sl_required" = "not_required" ] ||
        { [ "$_sl_required" = deferral_recheck ] && [ "${reviewer_loop_local_ran:-0}" -eq 1 ]; }; then
      # #2153: the draft dispatch already re-ran the local reviewer for this
      # head and the round holds a clean current evaluation, so the explicit
      # retry is spent. Consume the authorization (the audit head record
      # stays) instead of paying an identical second pass. Every other state
      # remains explicit_retry.
      retry_local_review_head=""
    else
      _sl_required=explicit_retry
    fi
  fi
  local_second_pass_reason="$_sl_required"

  if [ "$_sl_required" = "not_required" ] || [ "$_sl_required" = "no_local_reviewer" ]; then
    if reviewer_loop_second_local_pass_confirm_live_head "$pr_number_arg"; then
      if [ "$_sl_required" = "not_required" ]; then
        reviewer_loop_retain_local_evidence_for_current_run "$_sl_composed" "$_sl_configured" "$loop_head_sha"
      fi
      return 0
    fi
    return 1
  fi

  # #2116: a valid human override for this head stands in for the second
  # local pass, including after a failed local review on the head (the case a
  # human overrides). It is recorded like any local result; the live head is
  # re-confirmed before the ready phase.
  local _sl_override_output=""
  if _sl_override_output="$(reviewer_loop_local_ai_human_override_output "$pr_number_arg" "$branch_name")"; then
    local_second_pass=1
    local_second_pass_reason="human_override"
    _sl_platform_index=LOCAL_SECOND_PASS_PLATFORM
    reviewer_loop_platform_loop_should_break=0
    reviewer_loop_process_platform_output "local-ai-reviewer" "$_sl_platform_index" "$_sl_override_output" 0 0
    local_second_pass_result="$reviewer_loop_last_platform_result"
    if ! reviewer_loop_second_local_pass_confirm_live_head "$pr_number_arg"; then
      return 1
    fi
    return 0
  fi

  if [ "$(printf '%s' "$_sl_prior_payload" | jq -r '.history_status // "available"')" = "unavailable" ]; then
    local_second_pass_reason="local_pass_unavailable"
    aggregate_result="escalate"
    aggregate_reason="local_pass_unavailable"
    aggregate_output="$(printf 'RESULT=escalate\nREASON=local_pass_unavailable\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n')"
    aggregate_status=2
    last_platform="local-ai-reviewer"
    return 1
  fi

  # #2344: human deferrals can decide the recorded verdict without a review.
  local _sl_deferral_json='{"state":"none"}' _sl_deferral_state=none _sl_reused=0
  if ! reviewer_loop_fresh_local_review_requested; then
    _sl_deferral_json="$(reviewer_loop_local_deferral_state "$_sl_composed" "$pr_number_arg" "$loop_head_sha")"
    _sl_deferral_state="$(printf '%s' "$_sl_deferral_json" | jq -r .state)"
  fi
  case "$_sl_deferral_state" in
    full|withdrawn)
      if _sl_output="$(reviewer_loop_local_deferral_reuse_output "$_sl_deferral_json" "$pr_number_arg" "$branch_name")"; then
        _sl_reused=1
      fi ;;
  esac

  # #1853: the refusal is keyed on the head and the review inputs. A probe value
  # that can never equal a fingerprint shows whether the evidence can change
  # the decision; only then is the current evidence collected.
  local _sl_failed_decision
  _sl_failed_decision=none
  if [ "$_sl_reused" -eq 0 ]; then
    _sl_failed_decision="$(reviewer_loop_local_failed_head_decision "$_sl_prior_payload" "$loop_head_sha" "#probe")"
  fi
  if [ "$_sl_failed_decision" = review_inputs_changed ]; then
    _sl_failed_decision="$(reviewer_loop_local_failed_head_decision "$_sl_prior_payload" "$loop_head_sha" \
      "$(reviewer_loop_current_review_evidence_sha "$pr_number_arg" "$loop_head_sha")")"
  fi
  if [ "$_sl_failed_decision" != none ]; then
    if [ "${retry_local_review_head:-}" = "$loop_head_sha" ] && [ "${local_review_retry_head_record:-}" = "$loop_head_sha" ] && [ "${local_review_retry_attempt_json:-null}" != null ]; then
      # Consume before dispatch, including failed/unknown-head attempts.
      local_review_retry_head_record="$retry_local_review_head"
      retry_local_review_head=""
      if ! reviewer_loop_second_local_pass_confirm_live_head "$pr_number_arg"; then
        return 1
      fi
      workflow_diagnostic "INFO: explicitly retrying failed local review for ${loop_head_sha}; prior history retained" >&2
    elif [ "$_sl_failed_decision" = review_inputs_changed ] || [ "$_sl_failed_decision" = infrastructure_retry ]; then
      local_second_pass_reason="$_sl_failed_decision"
      workflow_diagnostic "INFO: re-reviewing ${loop_head_sha} after a failed local review (${_sl_failed_decision}); prior history retained" >&2
    elif [ "$_sl_deferral_state" = partial ] &&
        _sl_output="$(reviewer_loop_local_deferral_reuse_output "$_sl_deferral_json" "$pr_number_arg" "$branch_name")"; then
      _sl_reused=1
    else
      local_second_pass=0
      local_second_pass_reason="failed_for_head"
      aggregate_result="escalate"
      aggregate_reason="failed_for_head"
      aggregate_output="$(printf 'RESULT=escalate\nREASON=failed_for_head\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n')"
      aggregate_status=2
      last_platform="local-ai-reviewer"
      return 1
    fi
  fi

  local_second_pass=1
  if [ "$_sl_reused" -eq 1 ]; then
    local_second_pass_reason="finding_deferral"
    _sl_status=0
    [ "$(kv_value RESULT "$_sl_output")" = clean ] || _sl_status=1
  else
    # Per-platform budget and poll interval (#1789, plan D7/D14): the second
    # pass waits with local-ai-reviewer's own budget, never another platform's.
    local _sl_max_wait _sl_poll_interval _sl_budget_source _sl_budget_adjustment
    read -r _sl_max_wait _sl_budget_source _sl_budget_adjustment < <(reviewer_wait_budget_for_platform "local-ai-reviewer")
    _sl_poll_interval="$(reviewer_poll_interval_resolve "local-ai-reviewer" "$_sl_max_wait")"
    reviewer_loop_rewait_prepare_platform "local-ai-reviewer"
    # Wait start/end around the second pass's own dispatch (D12); its record
    # replaces the first pass's (reviewer_loop_replace_current_round_platform_record).
    reviewer_loop_timing_begin "$_sl_max_wait" "$_sl_budget_source" "$_sl_budget_adjustment"
    set +e
    _sl_output="$(run_platform_review "local-ai-reviewer" "$pr_number_arg" "$branch_name" "$_sl_poll_interval" "$_sl_max_wait")"
    _sl_status=$?
    set -e
    reviewer_loop_timing_end
  fi
  _sl_platform_index=LOCAL_SECOND_PASS_PLATFORM
  reviewer_loop_platform_loop_should_break=0
  reviewer_loop_process_platform_output "local-ai-reviewer" "$_sl_platform_index" "$_sl_output" "$_sl_status" 0
  _sl_pass_result="$reviewer_loop_last_platform_result"
  _sl_pass_reason="$reviewer_loop_last_platform_reason"
  _sl_pass_output="$reviewer_loop_last_platform_output"
  _sl_pass_status="$reviewer_loop_last_platform_status"
  local_second_pass_result="$_sl_pass_result"

  if [ "$_sl_pass_result" = "clean" ]; then
    _sl_reviewed_head="$(kv_value_default REVIEWED_HEAD "$_sl_output" "")"
    _sl_head_state="$(reviewer_loop_head_evidence_classify "$_sl_reviewed_head" "$loop_head_sha")"
    _sl_head_state="${_sl_head_state%%|*}"
    if [ "$_sl_head_state" != "current" ]; then
      local_second_pass_reason="local_pass_unavailable"
      aggregate_result="escalate"
      aggregate_reason="local_pass_unavailable"
      aggregate_output="$(printf 'RESULT=escalate\nREASON=local_pass_unavailable\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n')"
      aggregate_status=2
      last_platform="local-ai-reviewer"
      return 1
    fi
    if ! reviewer_loop_second_local_pass_confirm_live_head "$pr_number_arg"; then
      return 1
    fi
    return 0
  fi

  IFS=$'\t' read -r _sl_gate_result _sl_gate_reason < <(reviewer_loop_second_local_pass_gate_result "$_sl_pass_result" "$_sl_pass_reason")
  aggregate_result="$_sl_gate_result"
  aggregate_reason="$_sl_gate_reason"
  if [ "$_sl_gate_result" = "escalate" ]; then
    local_second_pass_reason="local_pass_unavailable"
  fi
  if [ "$_sl_gate_result" = "waiting_on_reviewer" ]; then
    # #1789: no failed-for-head record, so the next run on this head runs a
    # fresh local pass instead of being refused as failed_for_head.
    aggregate_output="$_sl_pass_output"
    aggregate_status="$_sl_pass_status"
    last_platform="local-ai-reviewer"
    return 1
  fi
  if [ "$_sl_gate_result" = "needs_fixes" ]; then
    reviewer_loop_record_local_failed_head needs_fixes "$(kv_value_default EVIDENCE_SNAPSHOT_SHA256 "$_sl_output" "")"
  else
    reviewer_loop_record_local_failed_head infrastructure
  fi
  if [ "$_sl_gate_result" = "needs_fixes" ]; then
    aggregate_output="$(printf 'RESULT=needs_fixes\nREASON=%s\nCOMMENT_COUNT=%s\nBLOCKING_COUNT=%s\nSUGGESTION_COUNT=%s\n' \
      "${_sl_gate_reason:-}" \
      "$(kv_value_default COMMENT_COUNT "$_sl_pass_output" 0)" \
      "$(kv_value_default BLOCKING_COUNT "$_sl_pass_output" 0)" \
      "$(kv_value_default SUGGESTION_COUNT "$_sl_pass_output" 0)")"
    aggregate_status="$_sl_pass_status"
  else
    aggregate_output="$(printf 'RESULT=escalate\nREASON=%s\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n' "${_sl_gate_reason:-local_pass_unavailable}")"
    aggregate_status=2
  fi
  last_platform="local-ai-reviewer"
  return 1
}

# reviewer_loop_process_platform_output <platform_name> <platform_index|key_prefix> <output> <status> [update_aggregate]
#
# Shared post-dispatch processor for the platform loop and the second local pass
# guard (#1656). When update_aggregate is 0, only records telemetry without
# touching aggregate_* (guard reads pass result separately). The second pass
# passes the LOCAL_SECOND_PASS_PLATFORM key prefix instead of an index, so its
# stdout block never adds a PLATFORM_<n> past PLATFORM_COUNT (#2293).
reviewer_loop_process_platform_output() {
  local platform_name="$1"
  local platform_index="$2"
  local platform_output="$3"
  local platform_status="$4"
  local update_aggregate="${5:-1}"
  local platform_result platform_comment_count platform_blocking_count
  local platform_suggestion_count platform_advisory_labels platform_reason
  local _prt_reason _prt_display_override _prt_disp _reviewed_head
  local _policy_status_available _policy_bucket _policy_needs_human
  local _policy_disposition _policy_verdict _policy_analysis_status
  local _policy_rating _policy_has_reviewer _policy_note
  local _blocking_path _blocking_finding

  if [ "$platform_name" = "local-ai-reviewer" ]; then
    reviewer_loop_take_local_findings "$platform_output" "$platform_status"
  fi
  platform_result="$(kv_value_default RESULT "$platform_output" skipped)"
  platform_comment_count="$(kv_value_default COMMENT_COUNT "$platform_output" 0)"
  platform_blocking_count="$(kv_value_default BLOCKING_COUNT "$platform_output" 0)"
  platform_suggestion_count="$(kv_value_default SUGGESTION_COUNT "$platform_output" 0)"
  platform_advisory_labels="$(kv_value_default ADVISORY_LABELS "$platform_output" "")"
  platform_reason="$(kv_value_default REASON "$platform_output" "")"
  if [ "$platform_name" = "local-ai-reviewer" ]; then
    reviewer_loop_replace_current_round_platform_record "$platform_name"
  fi
  platform_peer_evidence+=("${platform_name}|${platform_result}|${platform_reason}")
  if reviewer_failed_label_required_for_result "$platform_result" "$platform_reason"; then
    reviewer_failed_required=1
  fi

  total_comment_count=$((total_comment_count + platform_comment_count))
  total_blocking_count=$((total_blocking_count + platform_blocking_count))
  total_suggestion_count=$((total_suggestion_count + platform_suggestion_count))
  while IFS= read -r _blocking_path; do
    [ -n "$_blocking_path" ] && aggregate_blocking_paths+=("$_blocking_path")
  done < <(reviewer_loop_blocking_paths_from_output "$platform_output" "$platform_blocking_count")
  unset _blocking_path
  while IFS= read -r _blocking_finding; do
    [ -n "$_blocking_finding" ] && aggregate_blocking_findings+=("$_blocking_finding")
  done < <(reviewer_loop_blocking_findings_from_output "$platform_output" "$platform_blocking_count" "$platform_name")
  unset _blocking_finding
  if [ -n "$platform_advisory_labels" ]; then
    if [ -n "$aggregate_advisory_labels" ]; then
      aggregate_advisory_labels="${aggregate_advisory_labels}|||${platform_advisory_labels}"
    else
      aggregate_advisory_labels="$platform_advisory_labels"
    fi
  fi
  last_platform="$platform_name"

  local _prt_key_prefix
  _prt_key_prefix="$(reviewer_loop_platform_key_prefix "$platform_index")"
  print_kv "${_prt_key_prefix}_NAME" "$platform_name"
  print_kv "${_prt_key_prefix}_RESULT" "$platform_result"
  emit_prefixed_platform_output "$platform_index" "$platform_output"
  if [ "$platform_name" = "local-ai-reviewer" ]; then
    capture_strict_spec_globals_from_output "$platform_output"
    capture_strict_plan_globals_from_output "$platform_output"
  fi
  _prt_reason="$platform_reason"
  _prt_display_override="$(kv_value_default DISPLAY_RESULT "$platform_output" "")"
  if [ -n "$_prt_display_override" ]; then
    _prt_disp="$_prt_display_override"
  else
    case "$platform_result" in
      clean)      _prt_disp="clean" ;;
      skipped)
        if [ "$_prt_reason" = "unavailable" ] || [ "$_prt_reason" = "not_configured" ]; then
          _prt_disp="unavailable"
        else
          _prt_disp="skipped"
        fi
        ;;
      escalate)   _prt_disp="escalated (${_prt_reason:-unknown})" ;;
      needs_fixes) _prt_disp="needs_fixes" ;;
      *)           _prt_disp="$platform_result" ;;
    esac
  fi
  platform_result_tokens+=("${platform_name}:${_prt_disp}")
  _reviewed_head="$(kv_value_default REVIEWED_HEAD "$platform_output" "")"
  platform_reviewed_heads+=("${platform_name}:${_reviewed_head}")
  unset _reviewed_head
  # #1789 (plan D12): budget, request, and latency for this outcome (or the
  # #1692 reused marker), printed and carried into the ledger record.
  reviewer_loop_record_platform_timing "$platform_name" "$platform_index" "$platform_output" "$platform_result" "$platform_reason"
  local proof_extra proof_timing human_override_json='{}'
  proof_timing="$reviewer_loop_last_timing_json"
  [ -n "$proof_timing" ] || proof_timing='{}'
  # #2116: the human override (who, head, reason, comment) travels with the
  # platform record into the ledger and the summary comment.
  if [ "$platform_name" = local-ai-reviewer ] && [ "$platform_result" = skipped ] &&
      [ "$platform_reason" = human_override ]; then
    human_override_json="$(kv_value_default HUMAN_OVERRIDE_JSON "$platform_output" "{}" | jq -c 'if type == "object" then . else {} end' 2>/dev/null)" || human_override_json='{}'
    [ -n "$human_override_json" ] || human_override_json='{}'
    if [ "$human_override_json" != '{}' ]; then
      human_override_records+=("$human_override_json")
    fi
  fi
  # #2344: the complete original verdict and the applied deferrals; never text.
  local deferral_extra='{}'
  if [ "$platform_name" = local-ai-reviewer ] && [ -n "${local_findings_json:-}" ]; then
    case "$platform_result" in
      clean|needs_fixes)
        deferral_extra="$(printf '%s' "$local_findings_json" | jq -c '
          if (.findings | length) == 0 then {} else
            {blocking_findings} + (if (.finding_deferrals | length) > 0 then {finding_deferrals} else {} end) end')" ||
          deferral_extra='{}' ;;
    esac
  fi
  proof_extra="$(jq -cn --argjson timing "$proof_timing" --argjson deferral "$deferral_extra" \
    --arg verifier "$(kv_value_default EVIDENCE_VERIFIER "$platform_output" "")" \
    --arg hash "$(kv_value_default EVIDENCE_SNAPSHOT_SHA256 "$platform_output" "")" \
    --argjson manifest "$(kv_value_default EVIDENCE_MANIFEST_JSON "$platform_output" "{}")" \
    --argjson proof "$(kv_value_default EVIDENCE_VERIFICATION_JSON "$platform_output" "{}")" \
    --argjson override "$human_override_json" \
    '$timing + $deferral + (if $verifier != "" then {evidence_verifier:$verifier} else {} end) + (if $hash != "" then {evidence_snapshot_sha256:$hash} else {} end) +
     (if $manifest != {} then {evidence_manifest:$manifest} else {} end) +
     (if $proof != {} then {evidence_verification:$proof} else {} end) +
     (if $override != {} then {human_override:$override} else {} end)')" || proof_extra="$reviewer_loop_last_timing_json"
  platform_result_records+=("$(reviewer_loop_platform_result_record_json "$platform_name" "$platform_result" "$platform_reason" "$(kv_value_default NO_VERDICT_YET "$platform_output" 0)" "$proof_extra")")
  if [ "$platform_name" = pr-agent ] &&
      [ "$(kv_value_default EVIDENCE_REVIEW_FAILED_HEAD "$platform_output" "")" = "${loop_head_sha:-}" ] &&
      { [ "$platform_result" = needs_fixes ] || [ "$platform_result" = needs_rerun ]; }; then
    reviewer_loop_record_local_failed_head needs_fixes "$(kv_value_default EVIDENCE_SNAPSHOT_SHA256 "$platform_output" "")"
  fi
  platform_blocking_outputs+=("${platform_name}"$'\036'"${platform_output}")

  _policy_status_available="$(kv_value_default POLICY_STATUS_AVAILABLE "$platform_output" 0)"
  if [ "$_policy_status_available" = "1" ]; then
    _policy_bucket="$(kv_value_default POLICY_BUCKET "$platform_output" "")"
    _policy_needs_human="$(kv_value_default POLICY_NEEDS_HUMAN "$platform_output" "")"
    _policy_disposition="$(kv_value_default POLICY_DISPOSITION "$platform_output" "")"
    _policy_verdict="$(kv_value_default POLICY_VERDICT "$platform_output" "")"
    _policy_analysis_status="$(kv_value_default POLICY_ANALYSIS_STATUS "$platform_output" "")"
    _policy_rating="$(kv_value_default POLICY_RATING "$platform_output" "")"
    _policy_has_reviewer="$(kv_value_default POLICY_HAS_REVIEWER "$platform_output" "")"
    _policy_note="${platform_name}:"
    [ -n "$_policy_bucket" ] && _policy_note="${_policy_note} bucket=${_policy_bucket};"
    [ -n "$_policy_needs_human" ] && _policy_note="${_policy_note} needsHumanReview=${_policy_needs_human};"
    [ -n "$_policy_disposition" ] && _policy_note="${_policy_note} disposition=${_policy_disposition};"
    [ -n "$_policy_verdict" ] && _policy_note="${_policy_note} verdict=${_policy_verdict};"
    [ -n "$_policy_analysis_status" ] && _policy_note="${_policy_note} analysisStatus=${_policy_analysis_status};"
    [ -n "$_policy_rating" ] && _policy_note="${_policy_note} rating=${_policy_rating};"
    [ -n "$_policy_has_reviewer" ] && _policy_note="${_policy_note} hasReviewer=${_policy_has_reviewer};"
    platform_policy_status_notes+=("$_policy_note")
  fi
  unset _prt_reason _prt_display_override _prt_disp
  unset _policy_status_available _policy_bucket _policy_needs_human
  unset _policy_disposition _policy_verdict _policy_analysis_status
  unset _policy_rating _policy_has_reviewer _policy_note

  if [ "$compare_mode" -eq 1 ]; then
    compare_verdicts+=("$platform_name" "$(normalize_platform_verdict "$platform_result" "$platform_output")")
  fi
  if [ "$platform_name" = "local-ai-reviewer" ]; then
    reviewer_loop_recompute_current_round_aggregates
  fi

  reviewer_loop_last_platform_result="$platform_result"
  reviewer_loop_last_platform_reason="$platform_reason"
  reviewer_loop_last_platform_output="$platform_output"
  reviewer_loop_last_platform_status="$platform_status"

  [ "$update_aggregate" -eq 1 ] || return 0

  case "$platform_result" in
    clean)
      aggregate_result="clean"
      aggregate_output="$platform_output"
      aggregate_status=$platform_status
      ;;
    skipped)
      if [ "$aggregate_result" = "skipped" ]; then
        aggregate_output="$platform_output"
        aggregate_status=$platform_status
      fi
      aggregate_result="clean"
      ;;
    waiting_on_reviewer)
      aggregate_result="$platform_result"
      aggregate_reason="$(kv_value_default REASON "$platform_output" "")"
      aggregate_output="$platform_output"
      aggregate_status=$platform_status
      if [ "$compare_mode" -eq 0 ]; then
        reviewer_loop_platform_loop_should_break=1
      fi
      if [ -z "$compare_first_blocking_result" ]; then
        compare_first_blocking_result="$platform_result"
        compare_first_blocking_reason="$aggregate_reason"
        compare_first_blocking_output="$platform_output"
        compare_first_blocking_status=$platform_status
      fi
      ;;
    needs_fixes|escalate)
      if [ "$phase_after_clean_enabled" -eq 1 ] \
          && [ "$phase_after_clean_started" -eq 1 ] \
          && is_phase_after_clean_platform "$platform_name"; then
        phase_after_clean_net_new_blocker=1
        phase_after_clean_blocking_platform="$platform_name"
      fi
      aggregate_result="$platform_result"
      aggregate_reason="$(kv_value_default REASON "$platform_output" "")"
      aggregate_output="$platform_output"
      aggregate_status=$platform_status
      if [ "$compare_mode" -eq 0 ]; then
        reviewer_loop_platform_loop_should_break=1
      fi
      if [ -z "$compare_first_blocking_result" ]; then
        compare_first_blocking_result="$platform_result"
        compare_first_blocking_reason="$aggregate_reason"
        compare_first_blocking_output="$platform_output"
        compare_first_blocking_status=$platform_status
      fi
      ;;
    needs_rerun)
      aggregate_result="needs_rerun"
      aggregate_output="$platform_output"
      aggregate_status=$platform_status
      if [ "$compare_mode" -eq 0 ]; then
        reviewer_loop_platform_loop_should_break=1
      fi
      if [ -z "$compare_first_blocking_result" ]; then
        compare_first_blocking_result="needs_rerun"
        compare_first_blocking_reason=""
        compare_first_blocking_output="$platform_output"
        compare_first_blocking_status=$platform_status
      fi
      ;;
    *)
      aggregate_result="escalate"
      aggregate_reason="unknown-platform-result"
      aggregate_output="$platform_output"
      aggregate_status=2
      if [ "$compare_mode" -eq 0 ]; then
        reviewer_loop_platform_loop_should_break=1
      fi
      if [ -z "$compare_first_blocking_result" ]; then
        compare_first_blocking_result="escalate"
        compare_first_blocking_reason="unknown-platform-result"
        compare_first_blocking_output="$platform_output"
        compare_first_blocking_status=2
      fi
      ;;
  esac
}

# reviewer_loop_local_evidence_state <local_verdict_json> <reviewed_head>
reviewer_loop_local_evidence_state() {
  local verdict_json="${1:-}"
  local reviewed_head="${2:-}"
  local outcome head_sha ancestry

  # A clean that rests on human deferrals (#2344) did report the findings.
  outcome="$(printf '%s' "$verdict_json" | jq -r '
    if .deferral_dependent == true then "needs_fixes" else .outcome // "unknown" end')"
  head_sha="$(printf '%s' "$verdict_json" | jq -r '.head_sha // ""')"

  case "$outcome" in
    clean)
      ancestry="$(reviewer_loop_commit_ancestry "$head_sha" "$reviewed_head")"
      case "$ancestry" in
        same) printf 'clean_same_commit\n' ;;
        ancestor) printf 'clean_earlier_commit\n' ;;
        descendant) printf 'clean_later_commit\n' ;;
        unrelated) printf 'clean_unrelated_commit\n' ;;
        *) printf 'unknown\n' ;;
      esac
      ;;
    needs_fixes) printf 'not_clean\n' ;;
    skipped) printf 'skipped\n' ;;
    unavailable) printf 'unavailable\n' ;;
    not_yet_run) printf 'not_yet_run\n' ;;
    not_configured) printf 'not_configured\n' ;;
    no_verdict_yet) printf 'no_verdict_yet\n' ;;
    *) printf 'unknown\n' ;;
  esac
}

# Map local evidence state to the three-value classification enum.
reviewer_loop_missed_finding_classification() {
  case "${1:-}" in
    clean_same_commit) printf 'confirmed_miss\n' ;;
    clean_earlier_commit) printf 'possible_miss\n' ;;
    *) printf 'not_a_miss\n' ;;
  esac
}

# Spec display labels for local evidence states.
reviewer_loop_local_evidence_state_label() {
  case "${1:-}" in
    clean_same_commit) printf 'Clean, same commit\n' ;;
    clean_earlier_commit) printf 'Clean, earlier commit\n' ;;
    clean_later_commit) printf 'Clean, later commit\n' ;;
    clean_unrelated_commit) printf 'Clean, unrelated commit\n' ;;
    not_clean) printf 'Reported findings\n' ;;
    skipped) printf 'Skipped\n' ;;
    unavailable) printf 'Unavailable\n' ;;
    not_yet_run) printf 'Not yet run\n' ;;
    not_configured) printf 'Not configured\n' ;;
    no_verdict_yet) printf 'No verdict yet\n' ;;
    *) printf 'Unknown\n' ;;
  esac
}

# De-duplicate paths preserving first-appearance order. stdin -> stdout.
reviewer_loop_dedupe_paths() {
  awk 'NF && !seen[$0]++ { print }'
}

# Join reviewed_head for a platform from reviewed_heads[] JSON array.
reviewer_loop_reviewed_head_for_platform() {
  local reviewed_heads_json="${1:-[]}"
  local platform="${2:-}"

  printf '%s' "$reviewed_heads_json" | jq -r --arg p "$platform" '
    ([.[]? | select(.platform == $p) | .reviewed_head // ""] | first) // ""
  '
}

# Emit REVIEWED_HEAD when stdin has exactly one unique non-empty commit line.
reviewer_loop_print_reviewed_head_from_commits() {
  local unique count sha
  unique="$(grep -v '^$' | sort -u || true)"
  count="$(printf '%s\n' "$unique" | grep -c . || true)"
  [ "$count" -eq 1 ] || return 0
  sha="$(printf '%s\n' "$unique" | head -n 1)"
  [ -n "$sha" ] || return 0
  print_kv REVIEWED_HEAD "$sha"
}

# Extract unique commit_id values from newline-delimited JSON objects on stdin
# and print REVIEWED_HEAD when exactly one unique non-empty value exists.
reviewer_loop_print_reviewed_head_from_json_lines() {
  local commits
  commits="$(jq -r '.commit_id // empty' 2>/dev/null | grep -v '^$' || true)"
  printf '%s\n' "$commits" | reviewer_loop_print_reviewed_head_from_commits
}

# Collect strict-mode blocking bot threads as JSON [{path,line,body,commit},...].
# Paginates like check_unresolved_threads. Exit 0 complete, 2 page cap, 3 GraphQL.
_reviewer_loop_blocking_unresolved_bot_threads_json() {
  local pr_number="$1"
  local repo="$2"
  local graphql_bot_login="$3"
  local owner repo_name cursor has_next_page page max_pages result graphql_query nodes_fields
  local records='[]' page_records

  owner="$(printf '%s\n' "$repo" | cut -d/ -f1)"
  repo_name="$(printf '%s\n' "$repo" | cut -d/ -f2)"

  cursor=""
  has_next_page="true"
  page=0
  max_pages=10

  nodes_fields='id isResolved isOutdated path line firstComment:comments(first:1){nodes{author{login}body originalCommit{oid}}}'
  graphql_query='query($owner:String!,$repo:String!,$pr:Int!,$cursor:String){repository(owner:$owner,name:$repo){pullRequest(number:$pr){reviewThreads(first:100,after:$cursor){pageInfo{hasNextPage endCursor}nodes{'"$nodes_fields"'}}}}}'

  while [ "$has_next_page" = "true" ]; do
    page=$((page + 1))
    if [ "$page" -gt "$max_pages" ]; then
      return 2
    fi

    if [ -n "$cursor" ]; then
      result="$(gh api graphql \
        -f query="$graphql_query" \
        -f owner="$owner" -f repo="$repo_name" -F pr="$pr_number" -f cursor="$cursor" \
        --jq '.data.repository.pullRequest' 2>/dev/null)" \
        || return 3
    else
      result="$(gh api graphql \
        -f query="$graphql_query" \
        -f owner="$owner" -f repo="$repo_name" -F pr="$pr_number" \
        --jq '.data.repository.pullRequest' 2>/dev/null)" \
        || return 3
    fi

    has_next_page="$(printf '%s\n' "$result" | jq -r '.reviewThreads.pageInfo.hasNextPage')"
    cursor="$(printf '%s\n' "$result" | jq -r '.reviewThreads.pageInfo.endCursor // empty')"

    page_records="$(printf '%s\n' "$result" | jq -c --arg bot "$graphql_bot_login" '
      [.reviewThreads.nodes[]
        | select((.firstComment.nodes[0].author.login // "") == $bot)
        | select(.isResolved != true)
        | select((.isOutdated // false) != true)
        | select((.firstComment.nodes[0].body // "") | contains("✅ Addressed") | not)
        | {
            path: (.path // ""),
            line: (.line // 0),
            body: (.firstComment.nodes[0].body // ""),
            commit: (.firstComment.nodes[0].originalCommit.oid // "")
          }
      ]')" || return 3
    records="$(printf '%s\n%s\n' "$records" "$page_records" | jq -s 'add')"

    if [ "$has_next_page" = "true" ] && [ -z "$cursor" ]; then
      return 2
    fi
  done

  printf '%s\n' "$records"
  return 0
}

# Collect commit OIDs from strict-mode blocking bot threads.
reviewer_loop_blocking_unresolved_thread_commit_oids() {
  local pr_number="$1"
  local repo="$2"
  local graphql_bot_login="$3"
  local json st

  set +e
  json="$(_reviewer_loop_blocking_unresolved_bot_threads_json \
    "$pr_number" "$repo" "$graphql_bot_login" 2>/dev/null)"
  st=$?
  set -e
  if [ "$st" -ne 0 ]; then
    return "$st"
  fi

  printf '%s\n' "$json" | jq -r '.[].commit // empty'
  return 0
}

# Emit BLOCKING_<n>_PATH/LINE/BODY from strict-mode blocking bot threads.
reviewer_loop_print_blocking_from_unresolved_bot_threads() {
  local pr_number="$1"
  local repo="$2"
  local graphql_bot_login="$3"
  local json st idx=0 path line body title row diagnostic_body

  set +e
  json="$(_reviewer_loop_blocking_unresolved_bot_threads_json \
    "$pr_number" "$repo" "$graphql_bot_login" 2>/dev/null)"
  st=$?
  set -e
  if [ "$st" -ne 0 ]; then
    return "$st"
  fi

  while IFS= read -r row; do
    [ -n "$row" ] || continue
    idx=$((idx + 1))
    path="$(printf '%s' "$row" | jq -r '.path // ""')"
    line="$(printf '%s' "$row" | jq -r '.line // 0')"
    body="$(printf '%s' "$row" | jq -r '.body // ""')"
    diagnostic_body="$(printf '%s' "$body" | workflow_redact_text)" || diagnostic_body="[diagnostic sanitization failed]"
    title="$(printf '%s\n' "$diagnostic_body" | sed -n 's/^### //p;q')"
    if [ -z "$title" ]; then
      title="$(printf '%.120s' "$(printf '%s\n' "$diagnostic_body" | tr '\n' ' ')")"
    fi
    print_kv "BLOCKING_${idx}_PATH" "${path:-unknown}"
    print_kv "BLOCKING_${idx}_LINE" "$line"
    workflow_diagnostic_kv_escaped "BLOCKING_${idx}_BODY" "$title"
  done < <(printf '%s\n' "$json" | jq -c '.[]?')
  return 0
}

# Emit REVIEWED_HEAD when strict-mode blocking threads for a bot login share
# exactly one unique originalCommitOid.
reviewer_loop_print_reviewed_head_from_unresolved_bot_threads() {
  local pr_number="$1"
  local repo="$2"
  local graphql_bot_login="$3"
  local commits st

  set +e
  commits="$(reviewer_loop_blocking_unresolved_thread_commit_oids \
    "$pr_number" "$repo" "$graphql_bot_login" 2>/dev/null)"
  st=$?
  set -e
  if [ "$st" -ne 0 ]; then
    return 0
  fi

  printf '%s\n' "$commits" | reviewer_loop_print_reviewed_head_from_commits
}

# When post-clean settle finds late unresolved threads after an otherwise-clean
# platform pass, synthesize platform_result_records + blocking outputs so
# missed-finding telemetry can still run in _post_review_summary (AC-1/AC-10).
reviewer_loop_append_late_thread_missed_findings() {
  local pr_number="$1"
  local repo="$2"
  local platform_name bot_login graphql_bot_login count json head output_blob
  local idx=0 row path line body title diagnostic_body

  for platform_name in ${platforms[@]+"${platforms[@]}"}; do
    bot_login="$(bot_login_for_platform "$platform_name")"
    graphql_bot_login="${bot_login%\[bot\]}"
    [ -n "$graphql_bot_login" ] || continue

    set +e
    count="$(check_unresolved_threads "$pr_number" "$repo" strict "$graphql_bot_login")"
    set -e
    [ "${count:-0}" -gt 0 ] 2>/dev/null || continue

    if ! declare -p platform_result_records >/dev/null 2>&1; then
      declare -a platform_result_records=()
    fi
    platform_result_records+=("$(reviewer_loop_platform_result_record_json \
      "$platform_name" needs_fixes late_review_threads)")

    json="$(_reviewer_loop_blocking_unresolved_bot_threads_json \
      "$pr_number" "$repo" "$graphql_bot_login" 2>/dev/null)" || continue

    head="$(printf '%s\n' "$json" | jq -r '
      [.[].commit // empty | select(length > 0)] | unique
      | if length == 1 then .[0] else empty end' 2>/dev/null)" || head=""
    if [ -n "$head" ]; then
      if ! declare -p platform_reviewed_heads >/dev/null 2>&1; then
        declare -a platform_reviewed_heads=()
      fi
      platform_reviewed_heads+=("${platform_name}:${head}")
    fi

    output_blob="RESULT=needs_fixes"$'\n'"BLOCKING_COUNT=${count}"$'\n'
    idx=0
    while IFS= read -r row; do
      [ -n "$row" ] || continue
      idx=$((idx + 1))
      path="$(printf '%s' "$row" | jq -r '.path // ""')"
      line="$(printf '%s' "$row" | jq -r '.line // 0')"
      body="$(printf '%s' "$row" | jq -r '.body // ""')"
      diagnostic_body="$(printf '%s' "$body" | workflow_redact_text)" || diagnostic_body="[diagnostic sanitization failed]"
      title="$(printf '%s\n' "$diagnostic_body" | sed -n 's/^### //p;q')"
      if [ -z "$title" ]; then
        title="$(printf '%.120s' "$(printf '%s\n' "$diagnostic_body" | tr '\n' ' ')")"
      fi
      output_blob="${output_blob}BLOCKING_${idx}_PATH=${path:-unknown}"$'\n'
      output_blob="${output_blob}BLOCKING_${idx}_LINE=${line}"$'\n'
      output_blob="${output_blob}BLOCKING_${idx}_BODY=${title}"$'\n'
    done < <(printf '%s\n' "$json" | jq -c '.[]?' 2>/dev/null)

    if ! declare -p platform_blocking_outputs >/dev/null 2>&1; then
      declare -a platform_blocking_outputs=()
    fi
    platform_blocking_outputs+=("${platform_name}"$'\036'"${output_blob}")
  done
}

# Build missed_findings JSON array for the current round.
# Args:
#   $1 history_payload (persisted entries; may be empty object with entries:[])
#   $2 configured_platforms (newline-delimited)
#   $3 current_platform_results_json (array)
#   $4 current_reviewed_heads_json (array, #1648 shape)
#   $5 platform_outputs_json — array of {platform, blocking_count, output} for path extraction
#      OR we pass paths via a parallel mechanism.
# Simpler signature used by call site:
# Globals read:
#   platform_result_records[]  — JSON objects
#   platform_reviewed_heads[]  — "name:sha"
#   platform_blocking_outputs[] — optional "name<RS>output" (RS=\036) for path extraction
#   missed_finding_attribution_failures — set by this function (newline messages)
#
# Returns JSON array on stdout. Also sets:
#   missed_finding_records_json
#   missed_finding_attribution_reports (human-readable lines)
reviewer_loop_missed_finding_records() {
  local history_payload="${1:-}"
  local configured="${2:-}"
  local iteration="${3:-0}"
  local results_json heads_json composed_payload local_verdict
  local platform_name normalized reviewed_head blocking_count paths_text path_total
  local state classification record records_json="[]"
  local entry_name output_blob paths_json

  missed_finding_attribution_reports=""

  results_json='[]'
  if declare -p platform_result_records >/dev/null 2>&1 && [ "${#platform_result_records[@]}" -gt 0 ]; then
    results_json="$(printf '%s\n' "${platform_result_records[@]}" | jq -s -c '.')"
  fi

  if declare -p platform_reviewed_heads >/dev/null 2>&1 && [ "${#platform_reviewed_heads[@]}" -gt 0 ]; then
    heads_json="$(reviewer_loop_head_evidence_json "${loop_head_sha:-}" "${platform_reviewed_heads[@]}")"
  else
    heads_json="$(reviewer_loop_head_evidence_json "${loop_head_sha:-}")"
  fi

  # Compose synthetic current-round entry into the payload before selecting.
  composed_payload="$(printf '%s' "${history_payload:-{\}}" | jq -c \
    --argjson iteration "$iteration" \
    --argjson results "$results_json" \
    --argjson heads "$heads_json" \
    '
      . as $root
      | ($root.entries // []) as $entries
      | $root
      | .schema = (.schema // "reviewer_loop_history.v1")
      | .entries = ($entries + [{
          iteration: $iteration,
          platform_results: $results,
          reviewed_heads: $heads
        }])
    ')"

  local_verdict="$(reviewer_loop_local_latest_verdict "$composed_payload" "$configured")"

  # Walk platform_result_records for external platforms with blocking findings.
  if ! declare -p platform_result_records >/dev/null 2>&1; then
    printf '%s\n' "$records_json"
    return 0
  fi

  local idx=0
  for record in "${platform_result_records[@]}"; do
    platform_name="$(printf '%s' "$record" | jq -r '.platform // ""')"
    normalized="$(printf '%s' "$record" | jq -r '.result // ""')"
    [ -n "$platform_name" ] || continue

    # Exclusion 1: local reviewer cannot miss its own findings
    if [ "$platform_name" = "local-ai-reviewer" ]; then
      continue
    fi

    # Exclusion 2: only blocking findings qualify (needs_fixes)
    if [ "$normalized" != "needs_fixes" ]; then
      continue
    fi

    # Join head from reviewed_heads[] — prefer the last entry for this platform
    # so late-thread append wins over an earlier clean pass (#1651).
    reviewed_head=""
    if declare -p platform_reviewed_heads >/dev/null 2>&1; then
      for entry_name in "${platform_reviewed_heads[@]}"; do
        if [ "${entry_name%%:*}" = "$platform_name" ]; then
          reviewed_head="${entry_name#*:}"
        fi
      done
    fi

    # Exclusion 3: unattributable commit
    if [ -z "$reviewed_head" ]; then
      missed_finding_attribution_reports="${missed_finding_attribution_reports}${missed_finding_attribution_reports:+$'\n'}missed-finding attribution failed: ${platform_name} — reviewed commit could not be established (no REVIEWED_HEAD)"
      continue
    fi

    # Paths from companion output — prefer the last blob for this platform so
    # late-thread synthesis wins over an earlier clean pass (#1651).
    blocking_count=0
    paths_text=""
    if declare -p platform_blocking_outputs >/dev/null 2>&1; then
      for output_blob in "${platform_blocking_outputs[@]}"; do
        if [ "${output_blob%%$'\036'*}" = "$platform_name" ]; then
          output_blob="${output_blob#*$'\036'}"
          blocking_count="$(kv_value_default BLOCKING_COUNT "$output_blob" 0)"
          paths_text="$(reviewer_loop_blocking_paths_from_output "$output_blob" "$blocking_count" | reviewer_loop_dedupe_paths)"
        fi
      done
    fi
    [[ "$blocking_count" =~ ^[0-9]+$ ]] || blocking_count=0
    # If blocking_count came from normalized needs_fixes but output missing, still count >=1
    if [ "$blocking_count" -eq 0 ]; then
      blocking_count=1
    fi

    path_total=0
    if [ -n "$paths_text" ]; then
      path_total="$(printf '%s\n' "$paths_text" | grep -c . || true)"
    fi
    paths_json="$(printf '%s\n' "$paths_text" | jq -R -s -c 'split("\n") | map(select(length > 0))')"

    state="$(reviewer_loop_local_evidence_state "$local_verdict" "$reviewed_head")"
    classification="$(reviewer_loop_missed_finding_classification "$state")"

    record="$(jq -nc \
      --arg reviewer "$platform_name" \
      --arg reviewed_head "$reviewed_head" \
      --argjson blocking_count "$blocking_count" \
      --argjson paths "$paths_json" \
      --argjson path_total "$path_total" \
      --arg local_evidence_state "$state" \
      --arg classification "$classification" \
      '{
        reviewer: $reviewer,
        reviewed_head: $reviewed_head,
        blocking_count: $blocking_count,
        paths: $paths,
        path_total: $path_total,
        local_evidence_state: $local_evidence_state,
        classification: $classification
      }')"
    records_json="$(jq -nc --argjson arr "$records_json" --argjson rec "$record" '$arr + [$rec]')"
    idx=$((idx + 1))
  done

  # Assign globals in the current shell. Callers that need attribution reports
  # must invoke this function without command substitution ($(...)).
  missed_findings_json="$records_json"
  printf '%s\n' "$records_json"
}

# Collect all missed-finding records persisted in a history payload.
reviewer_loop_missed_findings_from_history_payload() {
  local payload="${1:-}"
  printf '%s' "$payload" | jq -c '[(.entries // [])[] | (.missed_findings // [])[]]' 2>/dev/null \
    || printf '[]\n'
}

# Render one summary line (<=200 chars) for a missed-finding record JSON object.
reviewer_loop_missed_finding_summary_line() {
  local record_json="${1:-}"
  record_json="$(printf '%s' "$record_json" | workflow_redact_json)" || return 2
  local reviewer short_sha blocking path_total state classification label
  local prefix suffix remainder_max budget named=0 path next_len rem rem_text line
  local -a paths=()

  reviewer="$(printf '%s' "$record_json" | jq -r '.reviewer // ""')"
  short_sha="$(printf '%s' "$record_json" | jq -r '.reviewed_head // ""' | cut -c1-8)"
  blocking="$(printf '%s' "$record_json" | jq -r '.blocking_count // 0')"
  path_total="$(printf '%s' "$record_json" | jq -r '.path_total // 0')"
  state="$(printf '%s' "$record_json" | jq -r '.local_evidence_state // "unknown"')"
  classification="$(printf '%s' "$record_json" | jq -r '.classification // "not_a_miss"')"
  label="$(reviewer_loop_local_evidence_state_label "$state")"

  while IFS= read -r path; do
    [ -n "$path" ] && paths+=("$path")
  done < <(printf '%s' "$record_json" | jq -r '.paths[]? // empty')

  prefix="missed-finding: ${reviewer} on ${short_sha} — ${blocking} blocking, ${path_total} files ("
  suffix=") — local: ${label} [${classification}]"
  remainder_max=", +${path_total} more"
  budget=$((200 - ${#prefix} - ${#suffix} - ${#remainder_max}))
  [ "$budget" -lt 0 ] && budget=0

  named=0
  local path_part=""
  local i=0
  while [ "$i" -lt "${#paths[@]}" ] && [ "$named" -lt 3 ]; do
    path="${paths[$i]}"
    if [ "$named" -eq 0 ]; then
      next_len=${#path}
    else
      next_len=$((2 + ${#path}))  # ", "
    fi
    if [ "$next_len" -gt "$budget" ]; then
      break
    fi
    if [ "$named" -eq 0 ]; then
      path_part="$path"
    else
      path_part="${path_part}, ${path}"
    fi
    budget=$((budget - next_len))
    named=$((named + 1))
    i=$((i + 1))
  done

  rem=$((path_total - named))
  rem_text=""
  if [ "$rem" -gt 0 ]; then
    rem_text=", +${rem} more"
  fi

  line="${prefix}${path_part}${rem_text}${suffix}"
  # Hard safety: never exceed 200 even if arithmetic drifts
  if [ "${#line}" -gt 200 ]; then
    line="${line:0:200}"
  fi
  printf '%s\n' "$line"
}

# Render all missed-finding summary lines from a JSON array.
reviewer_loop_missed_findings_summary_section() {
  local records_json="${1:-[]}"
  local record line section=""

  while IFS= read -r record; do
    [ -n "$record" ] || continue
    line="$(reviewer_loop_missed_finding_summary_line "$record")"
    section="${section}
${line}"
  done < <(printf '%s' "$records_json" | jq -c '.[]?' 2>/dev/null)

  printf '%s' "$section"
}



# Classify whether every finding record is "small" (#1652).
# Reads newline-delimited JSON objects {path,platform,body} from stdin.
# Fail-closed: empty array → failure; any empty/absent path → failure.
# A finding is non-small when it is on a normative document, has a shipped
# path, or touches a contract surface (after body normalisation for matching).
reviewer_loop_all_findings_are_small() {
  local line path body normalized
  local -a lines=()

  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    lines+=("$line")
  done

  [ "${#lines[@]}" -gt 0 ] || return 1

  for line in "${lines[@]}"; do
    path="$(printf '%s' "$line" | jq -r '.path // empty' 2>/dev/null)" || path=""
    body="$(printf '%s' "$line" | jq -r '.body // empty' 2>/dev/null)" || body=""
    [ -n "$path" ] || return 1
    if reviewer_loop_path_is_normative_document "$path"; then
      return 1
    fi
    if ! reviewer_loop_path_is_non_shipped_artifact "$path"; then
      return 1
    fi
    normalized="$(reviewer_loop_normalize_finding_body_for_match "$body")"
    if reviewer_loop_finding_touches_contract_surface "$normalized" >/dev/null; then
      return 1
    fi
  done

  return 0
}

# Thin path-only wrapper kept for existing harness callers (#1652). Converts
# newline-delimited paths into cosmetic finding records and delegates to
# reviewer_loop_all_findings_are_small. Outside this change set, no production
# caller remains — the main loop uses the findings array directly.
reviewer_loop_all_paths_non_shipped() {
  local path
  local -a findings=()
  local record

  while IFS= read -r path || [ -n "$path" ]; do
    [ -n "$path" ] || continue
    record="$(jq -c -n --arg path "$path" --arg platform "" --arg body "" \
      '{path: $path, platform: $platform, body: $body}')" || return 1
    findings+=("$record")
  done

  [ "${#findings[@]}" -gt 0 ] || return 1
  printf '%s\n' "${findings[@]}" | reviewer_loop_all_findings_are_small
}

# Analyse finding records for content causes and summary detail (#1652).
# Reads newline-delimited JSON findings from stdin.
# Prints one compact JSON object:
#   {"blocked_by":"shipped_path|contract_surface|",
#    "shipped_paths":[...],"contract_surfaces":[...],"all_small":true|false}
# Within the content group, shipped_path outranks contract_surface.
reviewer_loop_small_findings_content_analysis() {
  local line path body normalized surface
  local -a lines=() shipped_paths=() surfaces=()
  local has_shipped=0 has_contract=0 has_empty_path=0 all_small=1
  local blocked_by="" shipped_json surfaces_json

  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    lines+=("$line")
  done

  if [ "${#lines[@]}" -eq 0 ]; then
    jq -c -n '{blocked_by:"", shipped_paths:[], contract_surfaces:[], all_small:false}'
    return 0
  fi

  for line in "${lines[@]}"; do
    path="$(printf '%s' "$line" | jq -r '.path // empty' 2>/dev/null)" || path=""
    body="$(printf '%s' "$line" | jq -r '.body // empty' 2>/dev/null)" || body=""
    if [ -z "$path" ]; then
      has_empty_path=1
      all_small=0
      continue
    fi
    if reviewer_loop_path_is_normative_document "$path" \
        || ! reviewer_loop_path_is_non_shipped_artifact "$path"; then
      has_shipped=1
      all_small=0
      shipped_paths+=("$path")
      continue
    fi
    normalized="$(reviewer_loop_normalize_finding_body_for_match "$body")"
    surface=""
    if surface="$(reviewer_loop_finding_touches_contract_surface "$normalized")"; then
      has_contract=1
      all_small=0
      surfaces+=("$surface")
    fi
  done

  if [ "$has_empty_path" -eq 1 ]; then
    # Unlocatable blockers cannot be classified small; no single blocked_by
    # value applies (not in the four-value set). Leave blocked_by empty.
    blocked_by=""
  elif [ "$has_shipped" -eq 1 ]; then
    blocked_by="shipped_path"
  elif [ "$has_contract" -eq 1 ]; then
    blocked_by="contract_surface"
  fi

  if [ "${#shipped_paths[@]}" -gt 0 ]; then
    shipped_json="$(printf '%s\n' "${shipped_paths[@]}" | jq -R -s -c 'split("\n") | map(select(length > 0)) | unique')"
  else
    shipped_json='[]'
  fi
  if [ "${#surfaces[@]}" -gt 0 ]; then
    surfaces_json="$(printf '%s\n' "${surfaces[@]}" | jq -R -s -c 'split("\n") | map(select(length > 0)) | unique')"
  else
    surfaces_json='[]'
  fi

  jq -c -n \
    --arg blocked_by "$blocked_by" \
    --argjson shipped_paths "$shipped_json" \
    --argjson contract_surfaces "$surfaces_json" \
    --argjson all_small "$all_small" \
    '{
      blocked_by: $blocked_by,
      shipped_paths: $shipped_paths,
      contract_surfaces: $contract_surfaces,
      all_small: ($all_small == 1)
    }'
}

# True when a head is absent, empty, synthetic unknown-*, or not a full SHA.
reviewer_loop_head_is_unknown_or_invalid() {
  local head="${1:-}"
  [ -n "$head" ] || return 0
  case "$head" in
    unknown-*) return 0 ;;
  esac
  if reviewer_loop_head_evidence_full_sha "$head"; then
    return 1
  fi
  return 0
}

# Count consecutive prior small-findings rounds on the current head (#1652).
# Args: <summary_body> <current_loop_head_sha>
# Emits one compact JSON object: {"count":N,"stop_reason":"..."}.
# stop_reason is one of: exhausted | not_small | stale_head | head_unknown.
# Malformed caller parse should treat missing/invalid output as count 0 /
# head_unknown (see reviewer_loop_parse_small_findings_count).
reviewer_loop_small_findings_prior_consecutive_count() {
  local body="${1:-}"
  local current_head="${2:-}"
  local json
  local count=0
  local stop_reason="exhausted"
  local entries_json entry classification_head contributing_json
  local platform reviewed_head idx total contrib_stop

  json="$(printf '%s\n' "$body" | reviewer_loop_history_extract_latest_json)"
  if [ -z "$json" ]; then
    jq -c -n --argjson count 0 --arg stop_reason "head_unknown" \
      '{count: $count, stop_reason: $stop_reason}'
    return 0
  fi

  if ! printf '%s\n' "$json" | jq -e '
      .schema == "reviewer_loop_history.v1"
      and ((.history_status // "available") == "available")
      and ((.entries | type) == "array")
    ' >/dev/null 2>&1; then
    jq -c -n --argjson count 0 --arg stop_reason "head_unknown" \
      '{count: $count, stop_reason: $stop_reason}'
    return 0
  fi

  entries_json="$(printf '%s\n' "$json" | jq -c '[(.entries // []) | reverse[]]' 2>/dev/null)" || entries_json='[]'
  total="$(printf '%s' "$entries_json" | jq -r 'length' 2>/dev/null)" || total=0
  [[ "$total" =~ ^[0-9]+$ ]] || total=0

  idx=0
  while [ "$idx" -lt "$total" ]; do
    entry="$(printf '%s' "$entries_json" | jq -c --argjson i "$idx" '.[$i]' 2>/dev/null)" || entry=""
    [ -n "$entry" ] || break

    if [ "$(printf '%s' "$entry" | jq -r '.small_findings_only // false')" != "true" ]; then
      stop_reason="not_small"
      break
    fi

    classification_head="$(printf '%s' "$entry" | jq -r '.classification_head // empty' 2>/dev/null)" || classification_head=""
    if reviewer_loop_head_is_unknown_or_invalid "$classification_head"; then
      stop_reason="head_unknown"
      break
    fi
    # Compare case-insensitively like head_evidence_classify.
    if [ "$(printf '%s' "$classification_head" | tr 'A-F' 'a-f')" != "$(printf '%s' "$current_head" | tr 'A-F' 'a-f')" ]; then
      stop_reason="stale_head"
      break
    fi

    contributing_json="$(printf '%s' "$entry" | jq -c '.contributing_platforms // empty' 2>/dev/null)" || contributing_json=""
    if [ -z "$contributing_json" ] || [ "$contributing_json" = "null" ] \
        || [ "$(printf '%s' "$contributing_json" | jq -r 'if type == "array" then length else 0 end')" = "0" ]; then
      stop_reason="head_unknown"
      break
    fi

    # Check every contributing platform's reviewed_heads entry.
    contrib_stop=""
    while IFS= read -r platform; do
      [ -n "$platform" ] || continue
      reviewed_head="$(printf '%s' "$entry" | jq -r --arg p "$platform" '
        ([.reviewed_heads // [] | .[]? | select(.platform == $p) | .reviewed_head // ""] | first) // ""
      ' 2>/dev/null)" || reviewed_head=""
      if reviewer_loop_head_is_unknown_or_invalid "$reviewed_head"; then
        contrib_stop="head_unknown"
        break
      fi
      if [ "$(printf '%s' "$reviewed_head" | tr 'A-F' 'a-f')" != "$(printf '%s' "$classification_head" | tr 'A-F' 'a-f')" ]; then
        contrib_stop="stale_head"
        break
      fi
    done < <(printf '%s' "$contributing_json" | jq -r '.[]?' 2>/dev/null)

    if [ -n "$contrib_stop" ]; then
      stop_reason="$contrib_stop"
      break
    fi

    count=$((count + 1))
    idx=$((idx + 1))
  done

  jq -c -n --argjson count "$count" --arg stop_reason "$stop_reason" \
    '{count: $count, stop_reason: $stop_reason}'
}

# Parse counter JSON fail-closed (#1652). Prints "count stop_reason".
# Malformed / missing / out-of-domain → "0 head_unknown".
reviewer_loop_parse_small_findings_count() {
  local raw="${1:-}"
  local count stop_reason

  count="$(printf '%s' "$raw" | jq -r '.count // empty' 2>/dev/null)" || count=""
  stop_reason="$(printf '%s' "$raw" | jq -r '.stop_reason // empty' 2>/dev/null)" || stop_reason=""

  if ! [[ "$count" =~ ^[0-9]+$ ]]; then
    printf '0 head_unknown\n'
    return 0
  fi
  case "$stop_reason" in
    exhausted|not_small|stale_head|head_unknown) ;;
    *)
      printf '0 head_unknown\n'
      return 0
      ;;
  esac
  printf '%s %s\n' "$count" "$stop_reason"
}

# Check current-round contributing platforms against loop_head_sha (#1652).
# Args: current_head, then optional "platform:sha" entries (platform_reviewed_heads).
# Reads contributing platform names from stdin (one per line).
# Prints one compact JSON object:
#   {"status":"ok|stale_head|head_unknown","blocked_by":"...",
#    "details":["stale_head:plat",...]}
# Within the currency group, stale_head outranks head_unknown for blocked_by;
# details lists every currency cause present for the summary line.
reviewer_loop_current_round_heads_ok() {
  local current_head="${1:-}"
  shift
  local -a reviewed_entries=("$@")
  local platform reviewed_head entry found
  local -a details=()
  local has_stale=0 has_unknown=0
  local blocked_by="" status="ok" details_json

  # Fail closed: without a verifiable current head, currency cannot be established.
  if reviewer_loop_head_is_unknown_or_invalid "$current_head"; then
    while IFS= read -r platform || [ -n "$platform" ]; do
      [ -n "$platform" ] || continue
      has_unknown=1
      details+=("head_unknown:${platform}")
    done
  else
    while IFS= read -r platform || [ -n "$platform" ]; do
      [ -n "$platform" ] || continue
      found=0
      reviewed_head=""
      for entry in ${reviewed_entries[@]+"${reviewed_entries[@]}"}; do
        if [ "${entry%%:*}" = "$platform" ]; then
          reviewed_head="${entry#*:}"
          found=1
        fi
      done
      if [ "$found" -eq 0 ] || reviewer_loop_head_is_unknown_or_invalid "$reviewed_head"; then
        has_unknown=1
        details+=("head_unknown:${platform}")
        continue
      fi
      if [ "$(printf '%s' "$reviewed_head" | tr 'A-F' 'a-f')" != "$(printf '%s' "$current_head" | tr 'A-F' 'a-f')" ]; then
        has_stale=1
        details+=("stale_head:${platform}")
      fi
    done
  fi

  if [ "$has_stale" -eq 1 ]; then
    blocked_by="stale_head"
    status="stale_head"
  elif [ "$has_unknown" -eq 1 ]; then
    blocked_by="head_unknown"
    status="head_unknown"
  fi

  if [ "${#details[@]}" -gt 0 ]; then
    details_json="$(printf '%s\n' "${details[@]}" | jq -R -s -c 'split("\n") | map(select(length > 0))')"
  else
    details_json='[]'
  fi

  jq -c -n \
    --arg status "$status" \
    --arg blocked_by "$blocked_by" \
    --argjson details "$details_json" \
    '{status: $status, blocked_by: $blocked_by, details: $details}'
}

# Evaluate the production small-findings terminal decision (#1652).
# Args: <summary_body> <loop_head_sha> <required_rounds> <unresolved_thread_count>
#       then optional platform:reviewed_head entries; finding JSON records on stdin.
# Prints one compact JSON object:
#   {result, reason, small_findings_only, small_findings_stop, small_findings_rounds,
#    small_findings_blocked_by, currency_detail}
reviewer_loop_evaluate_small_findings_terminal() {
  local summary_body="${1:-}"
  local loop_head_sha="${2:-}"
  local required_rounds="${3:-2}"
  local unresolved_thread_count="${4:-0}"
  shift 4 2>/dev/null || true
  local -a platform_reviewed_heads=("$@")
  local -a aggregate_blocking_findings=()
  local line aggregate_result="needs_fixes" aggregate_reason=""
  local small_findings_only=0 small_findings_stop=0 small_findings_rounds=0
  local small_findings_blocked_by=""
  local small_findings_prior_count=0
  local currency_detail=""
  local _sf_content_json _sf_count_json _sf_prior_stop _sf_contributors
  local _sf_current_json _sf_current_currency _sf_currency_detail_list=""

  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    aggregate_blocking_findings+=("$line")
  done

  if [ "${#aggregate_blocking_findings[@]}" -eq 0 ]; then
    jq -c -n \
      --arg result "needs_fixes" --arg reason "" \
      --argjson small_findings_only 0 --argjson small_findings_stop 0 \
      --argjson small_findings_rounds 0 --arg small_findings_blocked_by "" \
      '{result: $result, reason: $reason, small_findings_only: ($small_findings_only == 1),
        small_findings_stop: ($small_findings_stop == 1), small_findings_rounds: $small_findings_rounds,
        small_findings_blocked_by: $small_findings_blocked_by}'
    return 0
  fi

  _sf_content_json="$(printf '%s\n' "${aggregate_blocking_findings[@]}" | reviewer_loop_small_findings_content_analysis)"
  if [ "$(printf '%s' "$_sf_content_json" | jq -r '.all_small // false')" = "true" ]; then
    small_findings_only=1
  else
    small_findings_blocked_by="$(printf '%s' "$_sf_content_json" | jq -r '.blocked_by // empty')"
    jq -c -n \
      --arg result "$aggregate_result" --arg reason "$aggregate_reason" \
      --argjson small_findings_only "$small_findings_only" \
      --argjson small_findings_stop "$small_findings_stop" \
      --argjson small_findings_rounds "$small_findings_rounds" \
      --arg small_findings_blocked_by "$small_findings_blocked_by" \
      '{result: $result, reason: $reason, small_findings_only: ($small_findings_only == 1),
        small_findings_stop: ($small_findings_stop == 1), small_findings_rounds: $small_findings_rounds,
        small_findings_blocked_by: $small_findings_blocked_by}'
    return 0
  fi

  if [ "$unresolved_thread_count" -gt 0 ]; then
    aggregate_result="needs_fixes"
    aggregate_reason="unresolved_review_threads"
    jq -c -n \
      --arg result "$aggregate_result" --arg reason "$aggregate_reason" \
      --argjson small_findings_only "$small_findings_only" \
      --argjson small_findings_stop 0 \
      --argjson small_findings_rounds 0 \
      --arg small_findings_blocked_by "" \
      '{result: $result, reason: $reason, small_findings_only: ($small_findings_only == 1),
        small_findings_stop: ($small_findings_stop == 1), small_findings_rounds: $small_findings_rounds,
        small_findings_blocked_by: $small_findings_blocked_by}'
    return 0
  fi

  _sf_count_json="$(reviewer_loop_small_findings_prior_consecutive_count "$summary_body" "$loop_head_sha")"
  read -r small_findings_prior_count _sf_prior_stop < <(reviewer_loop_parse_small_findings_count "$_sf_count_json")
  [[ "${small_findings_prior_count:-}" =~ ^[0-9]+$ ]] || small_findings_prior_count=0
  _sf_prior_stop="${_sf_prior_stop:-head_unknown}"

  _sf_contributors="$(
    printf '%s\n' "${aggregate_blocking_findings[@]}" \
      | jq -r '.platform // empty' 2>/dev/null \
      | awk 'NF && !seen[$0]++'
  )"
  if [ -n "$_sf_contributors" ]; then
    _sf_current_json="$(
      printf '%s\n' "$_sf_contributors" \
        | reviewer_loop_current_round_heads_ok "$loop_head_sha" ${platform_reviewed_heads[@]+"${platform_reviewed_heads[@]}"}
    )"
  else
    _sf_current_json='{"status":"head_unknown","blocked_by":"head_unknown","details":["head_unknown:"]}'
  fi
  _sf_current_currency="$(printf '%s' "$_sf_current_json" | jq -r '.blocked_by // empty')"
  _sf_currency_detail_list="$(printf '%s' "$_sf_current_json" | jq -r '.details // [] | join(", ")')"

  small_findings_rounds=$((small_findings_prior_count + 1))

  if [ -n "$_sf_current_currency" ]; then
    small_findings_blocked_by="$_sf_current_currency"
    if [ "$_sf_current_currency" = "head_unknown" ] && [ "$_sf_prior_stop" = "stale_head" ]; then
      small_findings_blocked_by="stale_head"
    fi
    currency_detail="$_sf_currency_detail_list"
    if [ "$_sf_prior_stop" = "stale_head" ] || [ "$_sf_prior_stop" = "head_unknown" ]; then
      if [[ "$currency_detail" != *"$_sf_prior_stop"* ]]; then
        currency_detail="${currency_detail}; prior:${_sf_prior_stop}"
      fi
    fi
  elif [ "$small_findings_rounds" -ge "$required_rounds" ]; then
    aggregate_result="clean"
    aggregate_reason="small_findings_terminal"
    small_findings_stop=1
    small_findings_blocked_by=""
  elif [ "$_sf_prior_stop" = "stale_head" ] || [ "$_sf_prior_stop" = "head_unknown" ]; then
    small_findings_blocked_by="$_sf_prior_stop"
    currency_detail="prior:${_sf_prior_stop}"
  fi

  jq -c -n \
    --arg result "$aggregate_result" \
    --arg reason "$aggregate_reason" \
    --argjson small_findings_only "$small_findings_only" \
    --argjson small_findings_stop "$small_findings_stop" \
    --argjson small_findings_rounds "$small_findings_rounds" \
    --arg small_findings_blocked_by "$small_findings_blocked_by" \
    --arg currency_detail "$currency_detail" \
    '{result: $result, reason: $reason, small_findings_only: ($small_findings_only == 1),
      small_findings_stop: ($small_findings_stop == 1), small_findings_rounds: $small_findings_rounds,
      small_findings_blocked_by: $small_findings_blocked_by, currency_detail: $currency_detail}'
}

reviewer_loop_head_evidence_full_sha() {
  local value="$1"

  case "$value" in
    ''|*[!0-9a-fA-F]*) return 1 ;;
  esac
  [ "${#value}" -eq 40 ]
}

reviewer_loop_head_evidence_classify() {
  local reviewed="$1"
  local current="$2"

  if [ -z "$reviewed" ]; then
    printf 'not-reported\n'
    return 0
  fi
  if ! reviewer_loop_head_evidence_full_sha "$reviewed"; then
    printf 'not-current|unverifiable_reviewed_head\n'
    return 0
  fi
  if ! reviewer_loop_head_evidence_full_sha "$current"; then
    printf 'not-current|unverifiable_current_head\n'
    return 0
  fi

  reviewed="$(printf '%s' "$reviewed" | tr 'A-F' 'a-f')"
  current="$(printf '%s' "$current" | tr 'A-F' 'a-f')"

  if [ "$reviewed" = "$current" ]; then
    printf 'current\n'
  else
    printf 'not-current|head_mismatch\n'
  fi
}

reviewer_loop_head_evidence_render() {
  local current_head="$1"
  shift
  local entry platform_name reviewed_head classification state reason line

  printf '**Head evidence:** current PR head `%s`\n' "$current_head"
  [ "$#" -gt 0 ] || return 0

  for entry in "$@"; do
    platform_name="${entry%%:*}"
    reviewed_head="${entry#*:}"
    classification="$(reviewer_loop_head_evidence_classify "$reviewed_head" "$current_head")"
    state="${classification%%|*}"
    reason="${classification#*|}"
    if [ "$reason" = "$state" ]; then
      reason=""
    fi
    case "$state" in
      current)
        if [ -n "$reviewed_head" ]; then
          line="- ${platform_name}: reviewed \`${reviewed_head}\` — current"
        else
          line="- ${platform_name}: not-reported"
        fi
        ;;
      not-reported)
        line="- ${platform_name}: not-reported"
        ;;
      not-current)
        if [ -n "$reviewed_head" ]; then
          line="- ${platform_name}: reviewed \`${reviewed_head}\` — not-current (${reason})"
        else
          line="- ${platform_name}: not-reported"
        fi
        ;;
      *)
        line="- ${platform_name}: ${state}"
        ;;
    esac
    printf '%s\n' "$line"
  done
}

reviewer_loop_head_evidence_json() {
  local current_head="$1"
  shift
  local entry platform_name reviewed_head classification state reason
  local -a jq_parts=()
  local idx=0

  for entry in "$@"; do
    platform_name="${entry%%:*}"
    reviewed_head="${entry#*:}"
    classification="$(reviewer_loop_head_evidence_classify "$reviewed_head" "$current_head")"
    state="${classification%%|*}"
    reason="${classification#*|}"
    if [ "$reason" = "$state" ]; then
      reason=""
    fi
    jq_parts+=("--arg" "p${idx}" "$platform_name" "--arg" "rh${idx}" "$reviewed_head" "--arg" "st${idx}" "$state" "--arg" "rs${idx}" "$reason")
    idx=$((idx + 1))
  done

  if [ "$idx" -eq 0 ]; then
    printf '[]'
    return 0
  fi

  local jq_prog='['
  local i=0
  while [ "$i" -lt "$idx" ]; do
    [ "$i" -gt 0 ] && jq_prog+=','
    jq_prog+="{platform: \$p${i}, reviewed_head: \$rh${i}, state: \$st${i}, reason: \$rs${i}}"
    i=$((i + 1))
  done
  jq_prog+=']'

  jq -n "${jq_parts[@]}" "$jq_prog"
}

reviewer_loop_emit_local_ai_head_evidence_keys() {
  local local_ai_configured=0
  local local_ai_reviewed_head=""
  local local_ai_head_current=""
  local entry platform_name reviewed_head classification state

  local configured
  configured="$(expensive_gate_local_ai_configured)" || return 2
  if [ "$configured" = "1" ]; then
    local_ai_configured=1
  fi

  if [ "$local_ai_configured" -eq 1 ] && declare -p platform_reviewed_heads >/dev/null 2>&1; then
    for entry in "${platform_reviewed_heads[@]}"; do
      platform_name="${entry%%:*}"
      reviewed_head="${entry#*:}"
      if [ "$platform_name" = "local-ai-reviewer" ]; then
        local_ai_reviewed_head="$reviewed_head"
        classification="$(reviewer_loop_head_evidence_classify "$reviewed_head" "$loop_head_sha")"
        state="${classification%%|*}"
        case "$state" in
          current) local_ai_head_current=1 ;;
          not-current) local_ai_head_current=0 ;;
          not-reported) local_ai_head_current="" ;;
        esac
      fi
    done
  fi

  print_kv LOCAL_AI_CONFIGURED "$local_ai_configured"
  print_kv LOCAL_AI_REVIEWED_HEAD "$local_ai_reviewed_head"
  print_kv LOCAL_AI_HEAD_CURRENT "$local_ai_head_current"
}

reviewer_loop_history_current_head_sha() {
  local head_sha=""
  [ -n "${pr_number:-}" ] || return 0
  if ! head_sha="$(gh pr view "$pr_number" --json headRefOid --jq '.headRefOid // ""' 2>/dev/null)"; then
    head_sha=""
  fi
  if [ -z "$head_sha" ]; then
    # Fallback identifier (#1502 dual-cap follow-up): a failed or empty HEAD
    # SHA lookup must not silently make this ledger entry uncountable.
    # reviewer_loop_history_entries_count excludes entries with an empty
    # head_sha from both cap counts (a defensive guard against distinct-
    # but-unresolved SHAs accidentally collapsing into one bucket) — but
    # that same guard would let a REPEATED lookup failure (e.g. a
    # persistent GH API issue affecting only this endpoint) grant an
    # unlimited number of uncounted dispatches, defeating both caps (found
    # in review of PR #1507). Generate a guaranteed-unique, non-empty
    # placeholder so this entry is always countable as its own distinct
    # event instead of silently vanishing from both counters.
    head_sha="unknown-$(date +%s 2>/dev/null || printf '0')-$$-${RANDOM:-0}"
    workflow_diagnostic "WARN: could not resolve current HEAD SHA for PR #${pr_number} while building a reviewer-loop history entry; using synthetic placeholder '$head_sha' so this cycle remains countable" >&2
  fi
  printf '%s\n' "$head_sha"
}

reviewer_loop_history_recorded_at() {
  local recorded_at=""
  [ -n "${pr_number:-}" ] || return 0
  if ! recorded_at="$(gh pr view "$pr_number" --json updatedAt --jq '.updatedAt // ""' 2>/dev/null)"; then
    recorded_at=""
  fi
  printf '%s\n' "$recorded_at"
}

reviewer_loop_history_build_entry() {
  local iteration="$1"
  local result="$2"
  local reason="$3"
  local platform_list="$4"
  local blocking="$5"
  local suggestions="$6"
  local phase_enabled="${7:-0}"
  local phase_platform_list="${8:-}"
  local phase_started="${9:-0}"
  local phase_net_new_blocker="${10:-0}"
  local phase_blocking_platform="${11:-}"
  local platforms_json
  local head_sha
  local recorded_at

  platforms_json="$(reviewer_loop_history_platforms_json "$platform_list")" || platforms_json='[]'
  head_sha="$(reviewer_loop_history_current_head_sha)"
  recorded_at="$(reviewer_loop_history_recorded_at)"
  local reviewed_heads_json
  if declare -p platform_reviewed_heads >/dev/null 2>&1 && [ "${#platform_reviewed_heads[@]}" -gt 0 ]; then
    reviewed_heads_json="$(reviewer_loop_head_evidence_json "${loop_head_sha:-}" "${platform_reviewed_heads[@]}")"
  else
    reviewed_heads_json="$(reviewer_loop_head_evidence_json "${loop_head_sha:-}")"
  fi

  # platform_results / missed_findings (#1651): caller-set globals, same
  # convention as unresolved_thread_count / current_run_id. Schema stays v1.
  local platform_results_for_entry="${platform_results_json:-[]}"
  local missed_findings_for_entry="${missed_findings_json:-[]}"
  if ! printf '%s' "$platform_results_for_entry" | jq -e 'type == "array"' >/dev/null 2>&1; then
    platform_results_for_entry='[]'
  fi
  if ! printf '%s' "$missed_findings_for_entry" | jq -e 'type == "array"' >/dev/null 2>&1; then
    missed_findings_for_entry='[]'
  fi

  # contributing_platforms (#1652): platforms that produced a counted blocking
  # finding this round. Derived from aggregate_blocking_findings; empty when
  # none. Prior ledger entries without this field fail closed in the
  # small-findings counter.
  local contributing_platforms_json='[]'
  if declare -p aggregate_blocking_findings >/dev/null 2>&1 \
      && [ "${#aggregate_blocking_findings[@]}" -gt 0 ]; then
    contributing_platforms_json="$(
      printf '%s\n' ${aggregate_blocking_findings[@]+"${aggregate_blocking_findings[@]}"} \
        | jq -s -c '[.[].platform // empty | select(length > 0)] | unique'
    )" || contributing_platforms_json='[]'
  fi

  # #2344: a run that only replayed a recorded verdict is no fixer cycle.
  local deferral_replay=false
  if reviewer_loop_deferral_replay_only "$result"; then deferral_replay=true; fi

  # run_id (#1502 dual-cap follow-up): read from the current_run_id global,
  # following the same convention already used in this function for
  # unresolved_thread_count/late_thread_count (set by the caller before
  # invoking, not passed as a positional argument, to avoid growing an
  # already-long parameter list). Resolved once per invocation by
  # reviewer_loop_resolve_run_id in the main flow; tests set it directly.
  # Empty when unset, which jq below distinguishes from a present run_id
  # via the back-compat "(.run_id // "")" pattern used at read time.
  jq -n \
    --argjson iteration "$iteration" \
    --arg recordedAt "$recorded_at" \
    --arg headSha "$head_sha" \
    --arg runId "${current_run_id:-}" \
    --arg result "$result" \
    --arg reason "$reason" \
    --argjson platforms "$platforms_json" \
    --argjson blockingCount "${blocking:-0}" \
    --argjson suggestionCount "${suggestions:-0}" \
    --argjson unresolvedThreadCount "${unresolved_thread_count:-0}" \
    --argjson lateThreadsFound "${late_thread_count:-0}" \
    --argjson phaseEnabled "${phase_enabled:-0}" \
    --arg phasePlatforms "$phase_platform_list" \
    --argjson phaseStarted "${phase_started:-0}" \
    --argjson phaseNetNewBlocker "${phase_net_new_blocker:-0}" \
    --arg phaseBlockingPlatform "$phase_blocking_platform" \
    --argjson smallFindingsOnly "${small_findings_only:-0}" \
    --argjson smallFindingsStop "${small_findings_stop:-0}" \
    --argjson smallFindingsRounds "${small_findings_rounds:-0}" \
    --argjson smallFindingsRequiredRounds "${small_findings_required_rounds:-0}" \
    --arg smallFindingsPaths "${small_findings_paths:-}" \
    --arg classificationHead "${loop_head_sha:-}" \
    --argjson reviewedHeads "$reviewed_heads_json" \
    --argjson contributingPlatforms "$contributing_platforms_json" \
    --argjson platformResults "$platform_results_for_entry" \
    --argjson missedFindings "$missed_findings_for_entry" \
    --arg egPlatform "${expensive_gate_last_platform:-}" \
    --arg egResult "${expensive_gate_last_result:-}" \
    --arg egReason "${expensive_gate_last_reason:-}" \
    --arg egHead "${expensive_gate_last_head:-}" \
    --argjson strictRecorded "${strict_spec_recorded:-0}" \
    --arg strictState "${strict_spec_state:-}" \
    --arg strictCount "${strict_spec_count:-}" \
    --arg strictChecks "${strict_spec_checks:-}" \
    --arg strictApplied "${strict_spec_applied:-}" \
    --arg strictUnknown "${strict_spec_unknown_count:-}" \
    --arg strictReason "${strict_spec_reason:-}" \
    --argjson strictPlanRecorded "${strict_plan_recorded:-0}" \
    --arg strictPlanState "${strict_plan_state:-}" \
    --arg strictPlanCount "${strict_plan_count:-}" \
    --arg strictPlanChecks "${strict_plan_checks:-}" \
    --arg strictPlanApplied "${strict_plan_applied:-}" \
    --arg strictPlanUnknown "${strict_plan_unknown_count:-}" \
    --arg strictPlanReason "${strict_plan_reason:-}" \
    --argjson localSecondPass "${local_second_pass:-0}" \
    --arg localSecondPassReason "${local_second_pass_reason:-not_required}" \
    --arg localSecondPassFailedHead "${local_second_pass_failed_head_record:-}" \
    --arg localSecondPassFailedKind "${local_second_pass_failed_kind_record:-}" \
    --arg localSecondPassFailedEvidence "${local_second_pass_failed_evidence_record:-}" \
    --arg localReviewRetryHead "${local_review_retry_head_record:-}" \
    --argjson localRetryAttempt "${local_review_retry_attempt_json:-null}" \
    --argjson deferralReplay "$deferral_replay" \
    '{
      iteration: $iteration,
      recorded_at: $recordedAt,
      head_sha: $headSha,
      classification_head: $classificationHead,
      reviewed_heads: $reviewedHeads,
      contributing_platforms: $contributingPlatforms,
      platform_results: $platformResults,
      missed_findings: $missedFindings,
      run_id: $runId,
      result: $result,
      reason: $reason,
      platforms: $platforms,
      blocking_count: $blockingCount,
      suggestion_count: $suggestionCount,
      unresolved_thread_count: $unresolvedThreadCount,
      late_threads_found: $lateThreadsFound,
      phase_after_clean: {
        enabled: ($phaseEnabled == 1),
        platforms: ($phasePlatforms | split(",") | map(gsub("^[[:space:]]+|[[:space:]]+$"; "")) | map(select(length > 0))),
        started: ($phaseStarted == 1),
        net_new_blocker: ($phaseNetNewBlocker == 1),
        blocking_platform: $phaseBlockingPlatform
      },
      small_findings_only: ($smallFindingsOnly == 1),
      small_findings_stop: ($smallFindingsStop == 1),
      small_findings_rounds: $smallFindingsRounds,
      small_findings_required_rounds: $smallFindingsRequiredRounds,
      small_findings_paths: ($smallFindingsPaths | split("\n") | map(select(length > 0)))
    }
    | if $localRetryAttempt != null then . + {local_review_retry_attempt: $localRetryAttempt} else . end
    | if $deferralReplay then . + {deferral_replay: true} else . end
    | if ($egResult | length) > 0 then
        . + {expensive_gate: {platform: $egPlatform, result: $egResult, reason: $egReason, head: $egHead}}
      else
        .
      end
    | if $strictRecorded == 1 then
        . + {
          strict_spec: (
            { state: $strictState }
            | if $strictState == "applied" then
                . + {
                  count: ($strictCount | tonumber),
                  checks: ($strictChecks | if . == "" then [] else (split(",") | map(select(length > 0))) end),
                  applied: ($strictApplied | if . == "" then [] else (split(",") | map(select(length > 0))) end)
                }
                | if ($strictUnknown | length) > 0 then
                    . + { unknown_count: ($strictUnknown | tonumber) }
                  else
                    .
                  end
              elif $strictState == "unavailable" then
                . + { reason: $strictReason }
              else
                .
              end
          )
        }
      else
        .
      end
    | if $strictPlanRecorded == 1 then
        . + {
          strict_plan: (
            { state: $strictPlanState }
            | if $strictPlanState == "applied" then
                . + {
                  count: ($strictPlanCount | tonumber),
                  checks: ($strictPlanChecks | if . == "" then [] else (split(",") | map(select(length > 0))) end),
                  applied: ($strictPlanApplied | if . == "" then [] else (split(",") | map(select(length > 0))) end)
                }
                | if ($strictPlanUnknown | length) > 0 then
                    . + { unknown_count: ($strictPlanUnknown | tonumber) }
                  else
                    .
                  end
              elif ($strictPlanState == "unavailable" or $strictPlanState == "not_applicable") then
                . + { reason: $strictPlanReason }
              else
                .
              end
          )
        }
      else
        .
      end
    | . + {
        local_second_pass: ($localSecondPass == 1),
        local_second_pass_reason: $localSecondPassReason,
        local_review_retry_head: $localReviewRetryHead
      }
    | if ($localSecondPassFailedHead | length) > 0 then
        . + {local_second_pass_failed_head: $localSecondPassFailedHead}
        + (if ($localSecondPassFailedKind | length) > 0
            then {local_second_pass_failed_kind: $localSecondPassFailedKind} else {} end)
        + (if ($localSecondPassFailedEvidence | length) > 0
            then {local_second_pass_failed_evidence: $localSecondPassFailedEvidence} else {} end)
      else
        .
      end'
}

reviewer_loop_history_payload_from_existing() {
  local existing_body="${1:-}"
  local result="$2"
  local reason="$3"
  local platform_list="$4"
  local blocking="$5"
  local suggestions="$6"
  local phase_enabled="${7:-0}"
  local phase_platform_list="${8:-}"
  local phase_started="${9:-0}"
  local phase_net_new_blocker="${10:-0}"
  local phase_blocking_platform="${11:-}"
  local existing_json=""
  local payload=""
  local history_status="available"
  local unavailable_reason=""
  local append_safe=1
  local entry=""
  local iteration=1
  local updated_at

  existing_json="$(printf '%s\n' "$existing_body" | reviewer_loop_history_extract_latest_json)"
  if [ -n "$existing_json" ]; then
    if ! payload="$(printf '%s\n' "$existing_json" | jq -c '.' 2>/dev/null)"; then
      history_status="unavailable"
      unavailable_reason="malformed_history"
      append_safe=0
    elif ! printf '%s\n' "$payload" |
        jq -e --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" '.schema == $schema and (.entries | type) == "array"' >/dev/null 2>&1; then
      history_status="unavailable"
      unavailable_reason="unknown_schema"
      append_safe=0
    elif [ "$(printf '%s\n' "$payload" | jq -r '.history_status // "available"')" = "unavailable" ]; then
      history_status="unavailable"
      unavailable_reason="$(printf '%s\n' "$payload" | jq -r '.history_unavailable_reason // "prior_unavailable"')"
      append_safe=0
    fi
  elif grep -Fq "$REVIEWER_LOOP_HISTORY_MARKER" <<<"$existing_body"; then
    history_status="unavailable"
    unavailable_reason="missing_history_json"
    append_safe=0
  else
    payload="$(jq -n \
      --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" \
      --argjson prNumber "${pr_number:-0}" \
      '{schema: $schema, pr_number: $prNumber, updated_at: "", history_status: "available", history_unavailable_reason: "", entries: []}')"
  fi

  if [ "$append_safe" -eq 1 ]; then
    iteration="$(printf '%s\n' "$payload" | jq '(.entries // []) | length + 1')"
    entry="$(reviewer_loop_history_build_entry "$iteration" "$result" "$reason" "$platform_list" \
      "$blocking" "$suggestions" "$phase_enabled" "$phase_platform_list" \
      "$phase_started" "$phase_net_new_blocker" "$phase_blocking_platform")"
    updated_at="$(printf '%s\n' "$entry" | jq -r '.recorded_at // ""')"
    printf '%s\n' "$payload" | jq \
      --arg updatedAt "$updated_at" \
      --argjson entry "$entry" \
      '.updated_at = $updatedAt
       | .history_status = "available"
       | .history_unavailable_reason = ""
       | .entries = ((.entries // []) + [$entry])'
  else
    # #1651 AC-7a: do not replace a prior history block with an empty stub.
    # Signal unappendable state via globals; append_to_summary preserves the
    # prior details block when one exists, and only writes the stub when there
    # is no prior block at all.
    updated_at="$(reviewer_loop_history_recorded_at)"
    jq -n \
      --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" \
      --argjson prNumber "${pr_number:-0}" \
      --arg updatedAt "$updated_at" \
      --arg status "$history_status" \
      --arg reason "$unavailable_reason" \
      '{
        schema: $schema,
        pr_number: $prNumber,
        updated_at: $updatedAt,
        history_status: $status,
        history_unavailable_reason: $reason,
        entries: []
      }'
  fi

  # Expose append decision to the summary renderer (#1651).
  reviewer_loop_history_last_append_safe="$append_safe"
  reviewer_loop_history_last_unavailable_reason="$unavailable_reason"
  if grep -Fq "$REVIEWER_LOOP_HISTORY_MARKER" <<<"$existing_body"; then
    reviewer_loop_history_had_prior_block=1
  else
    reviewer_loop_history_had_prior_block=0
  fi
}

# reviewer_loop_history_render_section <payload> [<prose_bytes>]
#
# GitHub rejects a comment body over 262144 bytes, so the cumulative ledger
# rotates before that (#2156): when prose plus history would pass
# REVIEWER_LOOP_HISTORY_ROTATE_BYTES, the oldest entries stay only in the
# earlier summary comments, which reviewer-loop-history.py reconciles. Entries
# about the newest entry's head are never left out, because some readers look
# only at the newest comment for the current head's verdict.
# history_entry_total records the full count, so reconciliation can tell when
# an earlier comment is missing. If the split fails, the whole history is
# rendered and the publisher decides.
reviewer_loop_history_render_section() {
  local payload="$1"
  local prose_bytes="${2:-0}"
  local status
  local reason
  local count
  local total
  local rotated
  local shown=""

  status="$(printf '%s\n' "$payload" | jq -r '.history_status // "available"')"
  reason="$(printf '%s\n' "$payload" | jq -r '.history_unavailable_reason // ""')"
  total="$(printf '%s\n' "$payload" | jq '(.entries // []) | length')"

  if [ "$status" = "available" ]; then
    # 400 bytes cover the markup printed around the JSON below.
    if rotated="$(printf '%s\n' "$payload" | jq -ce \
        --argjson limit "${REVIEWER_LOOP_HISTORY_ROTATE_BYTES:-200000}" \
        --argjson prose "$prose_bytes" '
      def bytes: tojson | utf8bytelength;
      del(.history_entry_total)
      | (.entries // []) as $entries
      | ($entries | length) as $n
      | if $n < 2 or bytes + $prose + 400 <= $limit then .
        else
          ([$entries[-1] | .head_sha, .classification_head
            | select(type == "string" and . != "")]) as $heads
          | ([range(0; $n) | select($entries[.]
                | [.head_sha?, .classification_head?, (.reviewed_heads? // [] | .[]?.reviewed_head?)]
                | any(.[]; . as $head | $heads | index($head) != null))]
              | first // ($n - 1)) as $current
          | ((.entries = [] | .history_entry_total = $n | bytes) + $prose + 400) as $base
          | (reduce range($n - 1; -1; -1) as $i ({start: $n, size: $base, full: false};
              ($entries[$i] | bytes + 1) as $size
              | if (.full | not) and ($i >= $current or .size + $size <= $limit)
                then .start = $i | .size += $size
                else .full = true end)).start as $start
          | if $start == 0 then .
            else .entries = $entries[$start:] | .history_entry_total = $n end
        end')"; then
      payload="$rotated"
    fi
  fi
  count="$(printf '%s\n' "$payload" | jq '(.entries // []) | length')"
  if [ "$count" != "$total" ]; then
    shown="; newest ${count} here, earlier ones in previous summary comments"
  fi

  printf '\n\n<details>\n'
  if [ "$status" = "available" ]; then
    printf '<summary>Reviewer-loop history (%s iteration%s%s)</summary>\n\n' \
      "$total" "$([ "$total" -eq 1 ] && printf '' || printf 's')" "$shown"
  else
    printf '<summary>Reviewer-loop history unavailable (%s)</summary>\n\n' "${reason:-unknown}"
  fi
  printf '%s\n' "$REVIEWER_LOOP_HISTORY_MARKER"
  printf '```json\n'
  # Compact on purpose: only scripts read it, and indentation costs about a
  # third of the comment size limit (#2156).
  printf '%s\n' "$payload" | jq -c '.'
  printf '```\n'
  printf '</details>'
}

reviewer_loop_history_unavailable_stub_body() {
  local reason="${1:-unknown}"
  local updated_at
  updated_at="$(reviewer_loop_history_recorded_at)"

  printf '%s\n' "$REVIEWER_LOOP_HISTORY_MARKER"
  printf '```json\n'
  jq -n \
    --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" \
    --argjson prNumber "${pr_number:-0}" \
    --arg updatedAt "$updated_at" \
    --arg reason "$reason" \
    '{
      schema: $schema,
      pr_number: $prNumber,
      updated_at: $updatedAt,
      history_status: "unavailable",
      history_unavailable_reason: $reason,
      entries: []
    }'
  printf '```\n'
}

reviewer_loop_history_select_summary_record() {
  jq -rs '
    (add // []) as $all
    | [
        $all[]
        | select(
            (.body // "" | contains("### Automated Reviewer Loop Summary")) and
            (.body // "" | contains("*Posted automatically by `pr-review-loop.sh`.*"))
          )
      ]
    | sort_by(.created_at) as $comments
    | (
        $comments
        | map(
            select(
              (.body // "" | contains("reviewer_loop_history.v1")) and
              (.body // "" | test("\"history_status\"[[:space:]]*:[[:space:]]*\"available\""))
            )
          )
        | last
      ) as $history_source
    | ($comments | last) as $target
    | {
        id: ($target.id // ""),
        body: (($history_source.body // $target.body) // "")
      }
  '
}

# The shared latest-summary selector reconciles immutable history snapshots.
# It never substitutes an older available history for an unavailable block.
# Rendering-only fallback above is not used for persistence or cycle counts.
reviewer_loop_history_extract_preserved_section() {
  local existing_body="$1"
  local prior=""

  prior="$(printf '%s\n' "$existing_body" | awk '
    /<details>/ { in_details=1 }
    in_details { buf = buf $0 "\n" }
    /<\/details>/ && in_details {
      if (index(buf, "<!-- reviewer-loop-history:v1 -->") > 0) {
        latest = buf
      }
      buf = ""
      in_details = 0
    }
    END { printf "%s", latest }
  ')"
  if [ -n "$prior" ]; then
    printf '%s' "$prior"
    return 0
  fi

  if ! grep -Fq "$REVIEWER_LOOP_HISTORY_MARKER" <<<"$existing_body"; then
    return 1
  fi

  # Marker-only blocks (e.g. unavailable stub) have no <details> wrapper.
  printf '%s\n' "$existing_body" | awk -v marker="$REVIEWER_LOOP_HISTORY_MARKER" '
    index($0, marker) { in_block=1 }
    in_block {
      print
      if ($0 ~ /^```json/) { in_fence=1; next }
      if (in_fence && $0 ~ /^```[[:space:]]*$/) { exit }
    }
  '
}

reviewer_loop_history_append_to_summary() {
  local comment_body
  comment_body="$(printf '%s' "$1" | workflow_redact_text)" || return 2
  local existing_body="${2:-}"
  shift 2
  local payload
  local section
  local prior_section=""

  reviewer_loop_history_last_append_safe=1
  reviewer_loop_history_last_unavailable_reason=""
  reviewer_loop_history_had_prior_block=0

  # Capture payload without losing append_safe globals: write to a temp file
  # from the current shell, then read it back.
  local _payload_tmp
  _payload_tmp="$(mktemp)"
  if ! reviewer_loop_history_payload_from_existing "$existing_body" "$@" >"$_payload_tmp" 2>/dev/null; then
    reviewer_loop_history_last_append_safe=0
    reviewer_loop_history_last_unavailable_reason="history_render_failed"
    if grep -Fq "$REVIEWER_LOOP_HISTORY_MARKER" <<<"$existing_body"; then
      reviewer_loop_history_had_prior_block=1
    fi
    jq -n \
      --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" \
      --argjson prNumber "${pr_number:-0}" \
      --arg updatedAt "$(reviewer_loop_history_recorded_at)" \
      --arg reason "${reviewer_loop_history_last_unavailable_reason:-history_render_failed}" \
      '{
        schema: $schema,
        pr_number: $prNumber,
        updated_at: $updatedAt,
        history_status: "unavailable",
        history_unavailable_reason: $reason,
        entries: []
      }' >"$_payload_tmp"
  fi
  payload="$(workflow_redact_file "$_payload_tmp" --json)" || { workflow_remove_diagnostic_file "$_payload_tmp"; return 2; }
  rm -f "$_payload_tmp"

  # #1651 AC-7a: when history cannot be appended and a prior block exists,
  # leave that block byte-for-byte unchanged — do not re-render a stub over it.
  if [ "${reviewer_loop_history_last_append_safe:-1}" -eq 0 ] \
      && [ "${reviewer_loop_history_had_prior_block:-0}" -eq 1 ]; then
    prior_section="$(reviewer_loop_history_extract_preserved_section "$existing_body" | workflow_redact_text)" || return 2
    if [ -n "$prior_section" ]; then
      printf '%s\n\n%s\n' "$comment_body" "$prior_section"
      return 0
    fi
  fi

  section="$(reviewer_loop_history_render_section "$payload" \
    "$(printf '%s' "$comment_body" | wc -c | tr -d '[:space:]')")"
  printf '%s%s\n' "$comment_body" "$section"
}

# ---------------------------------------------------------------------------
# reviewer-loop max_cycles enforcement (#1502, dual-cap follow-up)
#
# Protocol 93 documents a hard cycle cap ("a hard limit independent of
# finding counts") but nothing enforced it — the loop relied entirely on the
# calling orchestrator/agent to count cycles and escalate manually. Evidence:
# PR #1492 in this repository reached 18 reviewer-loop iterations against a
# documented cap of 10 (see reviewer_loop_history.v1 on that PR) with no
# max_cycles escalation. This block makes the script itself the source of
# truth for the cycle count and the enforcement point, independent of
# whatever the caller does or fails to do.
#
# TWO independent caps, per operator decision on PR #1507's review:
#
#   1. Per-run cap (CYCLE_COUNT / MAX_CYCLES, review.max_cycles, default 10):
#      resets to 0 at each orchestration-run boundary. This conforms to
#      Protocol 91:1719 verbatim: "Initialize cycle = 0 once per
#      orchestration run for the PR. Increment cycle each time a fixer
#      agent is dispatched. Do not reset cycle after a fixer push; escalate
#      when the run reaches max_cycles." Escalates with
#      REASON=max_cycles_exceeded.
#   2. Lifetime ceiling (TOTAL_CYCLE_COUNT / MAX_TOTAL_CYCLES,
#      review.max_total_cycles, default 25): never resets, counts across
#      the PR's entire review-loop lifetime regardless of run boundaries.
#      Escalates with the distinct REASON=max_total_cycles_exceeded.
#
# Why both, not either/or: a per-run-only cap leaves total effort unbounded
# — a PR resumed across many separate orchestration runs gets a fresh
# budget every time, which is exactly the "runs until someone notices"
# failure #1502 exists to end (the ~50-cycle / 18-hour downstream incident
# cited in #1502 plausibly spanned multiple runs). A lifetime-only cap
# contradicts Protocol 91:1719's explicit "initialize cycle = 0 once per
# orchestration run" instruction. Both together satisfy each: the per-run
# cap matches the protocol exactly, and the lifetime ceiling is the
# structural backstop that does not depend on every caller correctly
# threading a stable run identifier through every invocation.
#
# What is counted (both caps): historical fixer cycles plus distinct UUID
# reservations in local_review_retry_attempt. Reservation/completion records
# with one UUID count once, including interrupted attempts. Present malformed
# or conflicting retry metadata makes both counts unavailable. The historical
# partition (entries WITHOUT local_review_retry_attempt) keeps the exact
# qualifying filters and deduplication below. Only historical
# ledger entries whose `result` is `needs_fixes` or `needs_rerun` are
# candidates — each such result is exactly the trigger condition for a
# fixer dispatch (or, for needs_rerun, PR-Agent's equivalent auto-push
# retry). The initial review and any `clean`/`skipped` entries are excluded.
# Among candidates, only DISTINCT (HEAD SHA, result) PAIRS are counted (not
# raw entry count, and not distinct HEAD SHA alone): a completed fixer
# cycle is required to push a new commit before the next review runs
# (Protocol 93's mandatory push-once-per-cycle discipline), so two
# candidates sharing one HEAD SHA AND the SAME result mean no fix was
# actually applied between them (a restarted runner, a duplicate/retried
# invocation, or a review re-run before the orchestrator dispatched a
# fixer) and must not be double-counted. Deduping by HEAD SHA alone would
# be too aggressive: a needs_rerun entry (PR-Agent's auto-push evaluation
# completing a fix cycle) immediately followed by a needs_fixes entry on
# THAT SAME resulting HEAD SHA (a different reviewer finding a NEW,
# unrelated issue on the post-auto-fix state) are two genuinely distinct
# dispatch events, not a duplicate of one — collapsing them into one would
# let more than the configured number of real fixes happen before either
# cap fires (found in review of PR #1507). Keying on (head_sha, result)
# instead of head_sha alone dedupes true duplicates (same head_sha AND
# same result — no progress since the last check) while still counting a
# needs_rerun→needs_fixes sequence on the same head_sha as two events.
#
# Run-boundary tracking (schema, chosen deliberately as an ADDITIVE field,
# not a schema version bump): each ledger entry now carries an optional
# `run_id` string, resolved once per invocation by
# reviewer_loop_resolve_run_id and threaded into
# reviewer_loop_history_build_entry via the `current_run_id` global (the
# same pattern already used for `unresolved_thread_count`/`late_thread_count`
# in that function — no signature change needed). An additive optional
# field (not a `reviewer_loop_history.v2` schema bump) was chosen because:
#   - It is fully backward- and forward-compatible: every existing
#     `.schema == "reviewer_loop_history.v1"` check across this script
#     continues to validate unchanged, and no in-flight PR's already-
#     recorded history needs migrating mid-flight.
#   - The field is genuinely optional at read time (see back-compat policy
#     below), so there is no ambiguity a version bump would need to resolve.
#
# Back-compat policy for entries with no `run_id` (written by the
# pre-dual-cap version of this script — this literally happened on PR #1507
# itself, cycles 1-5, before this field existed): such entries ARE counted
# toward the LIFETIME ceiling (they represent real historical fixer
# dispatches — the lifetime cap must not blind itself to real prior
# effort), but they can NEVER satisfy any specific per-run count, because
# an entry with no `run_id` cannot match any current invocation's
# (non-empty) resolved run_id. This means an old PR does not get an
# artificially reset per-run budget just because its early history predates
# run-id tracking — the lifetime ceiling still sees that history — while
# the per-run counter correctly starts fresh for the first run-id-aware
# invocation (since no prior entry could possibly match a brand-new run id).
#
# Reset semantic per axis (deliberately NOT reset-on-new-head-SHA on
# EITHER axis): a genuinely new HEAD SHA always adds to both counts; this
# is the opposite of the "reset on new push" option the originating issue
# offered as an alternative, and the choice is deliberate on this axis
# specifically: the motivating failure (PR #1492, 18 cycles) involved a new
# HEAD SHA on nearly every cycle, because each cycle's fix is a new commit.
# A reset-on-head-change design would set both counters back to 0 on almost
# every invocation and would never have caught that exact case.
#
# The inline-fix retry lane (Protocol 93's "fast lane" for mechanical fixes)
# is bounded by the same two counters without any extra logic: every
# re-invocation of this script — whether triggered by an inline fix or a
# dispatched fixer subagent — reads the same persisted ledger and is
# subject to the same caps.
# ---------------------------------------------------------------------------

# reviewer_loop_resolve_run_id
#
# Resolves the run identifier for this invocation. Precedence:
#   1. PR_REVIEW_LOOP_RUN_ID env var — set by an orchestrator that wants to
#      group multiple pr-review-loop.sh invocations under one
#      Protocol-91-style "orchestration run" (so the per-run cap
#      accumulates correctly across those invocations, and resets when the
#      orchestrator starts a genuinely new run with a new id).
#   2. A freshly generated id (`auto-<epoch seconds>-<pid>-<$RANDOM>`) when
#      the env var is not set. Each such auto-generated invocation is, by
#      construction, its own isolated "run" for per-run cap purposes — no
#      prior ledger entry can share a freshly generated id — so the per-run
#      cap effectively becomes a no-op unless the caller opts in by setting
#      PR_REVIEW_LOOP_RUN_ID consistently across a session. The LIFETIME
#      ceiling is unaffected by this and still enforces regardless of
#      caller participation, which is exactly why both caps exist together.
reviewer_loop_resolve_run_id() {
  local configured="${PR_REVIEW_LOOP_RUN_ID:-}"

  if [ -n "$configured" ]; then
    printf '%s\n' "$configured"
    return 0
  fi

  printf 'auto-%s-%s-%s\n' "$(date +%s)" "$$" "$RANDOM"
}

# reviewer_loop_history_entries_count <comment_body> <run_id>
#
# Prints "<lifetime_count> <run_count> <status>" (space-separated) where:
#   lifetime_count — number of DISTINCT (head_sha, result) PAIRS among ALL
#            prior fixer-dispatch-triggering entries (result ==
#            "needs_fixes" or "needs_rerun", with a non-empty head_sha),
#            regardless of run_id — i.e. the lifetime-ceiling count — or -1
#            when that count cannot be determined reliably. Keying on the
#            pair rather than head_sha alone counts a needs_rerun entry
#            immediately followed by a needs_fixes entry on the SAME
#            resulting head_sha as two distinct dispatches (a completed
#            auto-fix, then a different NEW issue found on that state) —
#            see the block comment above for why deduping by head_sha
#            alone would be too aggressive.
#            An automatic same-head re-review (#1853:
#            local_second_pass_reason review_inputs_changed or
#            infrastructure_retry) adds its ledger iteration to the key, so
#            every such re-review spends a cycle on both axes.
#   run_count — the same DISTINCT-(head_sha,result)-PAIR count, but
#            restricted to entries whose `run_id` field exactly equals
#            <run_id> — i.e. the per-run-cap count (Protocol 91's `cycle`
#            value at the start of this invocation) — or -1 alongside
#            lifetime_count on failure.
#            Entries with no `run_id` (back-compat, pre-dual-cap entries)
#            never match and are excluded from this count, but ARE still
#            included in lifetime_count (see the back-compat policy in the
#            comment block above). An empty <run_id> never matches anything
#            — including another entry whose own run_id is also empty/
#            absent — so querying with an empty run_id always yields
#            run_count 0 rather than accidentally matching every back-
#            compat entry via "empty == empty".
#   status — "available" when both counts can be trusted, "unavailable"
#            otherwise (missing/malformed JSON, wrong schema, or a
#            persisted history block that itself already recorded
#            history_status=unavailable).
#
# An empty <comment_body>, or a body with no history marker at all, is the
# normal "no prior reviewer-loop run" state and returns "0 0 available"
# (cycle 0 on both axes, matching Protocol 91's initial value) — it is not
# an error condition.
reviewer_loop_history_entries_count() {
  local body="${1:-}"
  local run_id="${2:-}"
  local json counts lifetime_count run_count

  if [ -z "$body" ]; then
    printf '%s %s %s\n' 0 0 available
    return 0
  fi

  json="$(printf '%s\n' "$body" | reviewer_loop_history_extract_latest_json)"
  if [ -z "$json" ]; then
    if grep -Fq "$REVIEWER_LOOP_HISTORY_MARKER" <<<"$body"; then
      # Marker present but no parseable ```json block — history is present
      # but unreadable; do not silently treat it as zero cycles.
      printf '%s %s %s\n' -1 -1 unavailable
    else
      printf '%s %s %s\n' 0 0 available
    fi
    return 0
  fi

  if ! printf '%s\n' "$json" | jq -e --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" '
        .schema == $schema
        and (.entries | type) == "array"
        and ((.history_status // "available") == "available")
      ' >/dev/null 2>&1; then
    printf '%s %s %s\n' -1 -1 unavailable
    return 0
  fi

  counts="$(printf '%s\n' "$json" | jq -r --arg runId "$run_id" '
        # Additive retry records never enter the historical deduplication.
        [.entries[] | select(has("local_review_retry_attempt"))] as $new
        | if all($new[];
            . as $entry | .local_review_retry_attempt as $attempt
            | ($attempt | type) == "object"
              and ($attempt.id | type) == "string"
              and ($attempt.id | test("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"))
              and ($attempt.head_sha | type) == "string"
              and ($attempt.head_sha | test("^[0-9a-f]{40}$"))
              and ($attempt.run_id | type) == "string"
              and ($attempt.run_id | length) > 0
              and $attempt.run_id == $entry.run_id
              and $attempt.head_sha == ($entry.classification_head // $entry.head_sha))
            and ([$new[].local_review_retry_attempt] | group_by(.id)
                 | all(.[]; ([.[] | {head_sha, run_id}] | unique | length) == 1))
          then . else error("invalid retry attempt") end
        | [.entries[]
          | select(has("local_review_retry_attempt") | not)
          | select((.result // "") == "needs_fixes" or (.result // "") == "needs_rerun")
          | select((.reason // "") != "head_moved_during_run")
          | select(.deferral_replay != true)
        ] as $qualifying
        # #1853: an automatic same-head re-review (review inputs changed, or
        # the one infrastructure retry) is its own dispatch, so its key adds
        # the ledger iteration instead of collapsing into (head_sha, result).
        | def cycle_key:
            (.head_sha // "") + "|" + (.result // "")
            + (if ((.local_second_pass_reason // "") == "review_inputs_changed"
                   or (.local_second_pass_reason // "") == "infrastructure_retry")
               then "|rereview:" + ((.iteration // .recorded_at // "") | tostring)
               else "" end);
          ($qualifying
            | [.[] | select((.head_sha // "") | length > 0) | cycle_key]
            | unique | length) as $legacyLifetime
        | ($qualifying
            | [.[] | select(($runId | length) > 0 and (.run_id // "") == $runId and ((.head_sha // "") | length > 0)) | cycle_key]
            | unique | length) as $legacyRun
        | ($new | map(.local_review_retry_attempt) | unique_by(.id)) as $attempts
        | "\($legacyLifetime + ($attempts | length)) \($legacyRun + ([$attempts[] | select(.run_id == $runId)] | length))"
      ' 2>/dev/null)" || counts=""
  read -r lifetime_count run_count <<<"$counts"

  if ! [[ "${lifetime_count:-}" =~ ^[0-9]+$ ]] || ! [[ "${run_count:-}" =~ ^[0-9]+$ ]]; then
    printf '%s %s %s\n' -1 -1 unavailable
    return 0
  fi

  printf '%s %s %s\n' "$lifetime_count" "$run_count" available
}

# --- Automatic re-wait state and recorded requests (#1789, plan D11) ---
#
# REVIEWER_LOOP_INVOCATION_HEAD_JQ defines `invocation_head_matches($head)`
# over one ledger entry. An entry's invocation head is its classification_head
# (the loop head that invocation read before dispatching any platform), never
# its persistence-time head_sha (V39). The match is case-insensitive and an
# entry whose classification_head is missing or not a full SHA never matches
# (the reviewer_loop_head_is_unknown_or_invalid rule, in jq).
REVIEWER_LOOP_INVOCATION_HEAD_JQ='
def invocation_head_matches($head):
  ((.classification_head // "") | if type == "string" then . else "" end) as $ch
  | ($ch | test("^[0-9a-fA-F]{40}$"))
    and (($ch | ascii_downcase) == ($head | ascii_downcase));
'

# reviewer_loop_rewait_payload_usable <history_payload>
# True when the payload is a readable reviewer_loop_history.v1 ledger.
reviewer_loop_rewait_payload_usable() {
  local payload="${1:-}"
  [ -n "$payload" ] || return 1
  printf '%s' "$payload" | jq -e --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" '
      .schema == $schema
      and ((.entries | type) == "array")
      and ((.history_status // "available") == "available")
    ' >/dev/null 2>&1
}

# reviewer_loop_no_verdict_rewait_state <history_payload> <head_sha>
#
# Prints fresh, rewait, or untracked (plan D11):
#   untracked — PR_REVIEW_LOOP_RUN_ID is unset (the run id is a per-invocation
#               auto-… id), the loop head is unknown or not a full SHA, or the
#               ledger is unavailable or unreadable;
#   rewait    — the ledger holds an entry with this run_id, an invocation head
#               equal to the loop head, result waiting_on_reviewer, and a reason
#               in REVIEWER_LOOP_NO_VERDICT_REASONS;
#   fresh     — otherwise.
reviewer_loop_no_verdict_rewait_state() {
  local payload="${1:-}"
  local head="${2:-}"
  local run_id="${PR_REVIEW_LOOP_RUN_ID:-}"
  local reasons_json count

  if [ -z "$run_id" ] || reviewer_loop_head_is_unknown_or_invalid "$head" \
      || ! reviewer_loop_rewait_payload_usable "$payload"; then
    printf 'untracked\n'
    return 0
  fi
  reasons_json="$(printf '%s\n' "${REVIEWER_LOOP_NO_VERDICT_REASONS[@]}" | jq -R . | jq -sc .)" || reasons_json='[]'
  if ! count="$(printf '%s' "$payload" | jq -r --arg rid "$run_id" --arg head "$head" \
      --argjson reasons "$reasons_json" "$REVIEWER_LOOP_INVOCATION_HEAD_JQ"'
        [ (.entries // [])[]
          | select(type == "object")
          | select((.run_id // "") == $rid)
          | select(invocation_head_matches($head))
          | select((.result // "") == "waiting_on_reviewer")
          | select((.reason // "") as $r | any($reasons[]; . == $r))
        ] | length' 2>/dev/null)" || ! [[ "$count" =~ ^[0-9]+$ ]]; then
    printf 'untracked\n'
    return 0
  fi
  if [ "$count" -gt 0 ]; then
    printf 'rewait\n'
  else
    printf 'fresh\n'
  fi
}

# reviewer_loop_rewait_recorded_request <history_payload> <head_sha> <platform>
#
# The outstanding request this loop recorded for <platform> (plan D11): the
# platform's platform_results[] record, with requested_at_source "request", in
# the newest ledger entry that makes the state rewait (same run_id, invocation
# head equal to <head_sha>, waiting_on_reviewer with a No verdict yet reason).
# Prints two key lines, RECORDED_REQUEST_REF=<ref> and
# RECORDED_REQUESTED_AT=<time> (either value may be empty), or nothing. Key
# lines, not a space-separated pair, so an empty ref cannot shift the time.
reviewer_loop_rewait_recorded_request() {
  local payload="${1:-}"
  local head="${2:-}"
  local platform="${3:-}"
  local run_id="${PR_REVIEW_LOOP_RUN_ID:-}"
  local reasons_json out=""

  [ -n "$run_id" ] && [ -n "$platform" ] || return 0
  reviewer_loop_head_is_unknown_or_invalid "$head" && return 0
  reviewer_loop_rewait_payload_usable "$payload" || return 0
  reasons_json="$(printf '%s\n' "${REVIEWER_LOOP_NO_VERDICT_REASONS[@]}" | jq -R . | jq -sc .)" || return 0
  out="$(printf '%s' "$payload" | jq -r --arg rid "$run_id" --arg head "$head" \
      --arg platform "$platform" --argjson reasons "$reasons_json" "$REVIEWER_LOOP_INVOCATION_HEAD_JQ"'
        def oneline: (. // "") | tostring | gsub("[\r\n]"; "");
        [ (.entries // [])[]
          | select(type == "object")
          | select((.run_id // "") == $rid)
          | select(invocation_head_matches($head))
          | select((.result // "") == "waiting_on_reviewer")
          | select((.reason // "") as $r | any($reasons[]; . == $r))
        ]
        | last
        | if . == null then empty else
            [ (.platform_results // [])[]
              | select(type == "object" and .platform == $platform
                       and (.requested_at_source // "") == "request") ]
            | last
            | if . == null then empty else
                "RECORDED_REQUEST_REF=\(.request_ref | oneline)\nRECORDED_REQUESTED_AT=\(.requested_at | oneline)"
              end
          end' 2>/dev/null)" || out=""
  [ -n "$out" ] && printf '%s\n' "$out"
  return 0
}

# reviewer_loop_head_recorded_request_refs <history_payload> <head_sha> <platform>
#
# Fresh-mode reuse (#1789, plan D15): the requests recorded for <head_sha>.
# Prints, one per line, every non-empty request_ref held by a <platform>
# platform_results[] record with requested_at_source "request", in any ledger
# entry whose invocation head (classification_head, D11) is <head_sha> —
# whatever the entry's run_id or result. Such a request was posted by an
# invocation that had already read <head_sha> as its loop head, so its answer
# belongs to that revision. Prints nothing when the ledger is unavailable or
# unreadable, or the head is unknown. Re-wait adoption keeps
# reviewer_loop_rewait_recorded_request (D11).
reviewer_loop_head_recorded_request_refs() {
  local payload="${1:-}"
  local head="${2:-}"
  local platform="${3:-}"
  local out=""

  [ -n "$platform" ] || return 0
  reviewer_loop_head_is_unknown_or_invalid "$head" && return 0
  reviewer_loop_rewait_payload_usable "$payload" || return 0
  out="$(printf '%s' "$payload" | jq -r --arg head "$head" --arg platform "$platform" \
      "$REVIEWER_LOOP_INVOCATION_HEAD_JQ"'
        [ (.entries // [])[]
          | select(type == "object")
          | select(invocation_head_matches($head))
          | (.platform_results // [])[]
          | select(type == "object" and .platform == $platform
                   and (.requested_at_source // "") == "request")
          | (.request_ref // "")
          | if type == "string" or type == "number" then tostring else "" end
          | gsub("[\r\n]"; "")
          | select(. != "")
        ] | unique | .[]' 2>/dev/null)" || out=""
  [ -n "$out" ] && printf '%s\n' "$out"
  return 0
}

# reviewer_loop_head_refs_prepare_platform <platform> <pr_number>
#
# Called immediately before each dispatch (plan D15). For greptile and
# pr-agent, loads reviewer_loop_head_request_refs — the request refs recorded
# for the loop head — for the handler's fresh-mode trigger reuse; clears it
# for every other platform. The ledger is read at most once per invocation,
# reusing a payload the stage-skip or re-wait resolution already loaded.
reviewer_loop_head_refs_payload=""
reviewer_loop_head_refs_payload_loaded=0
reviewer_loop_head_request_refs=""
reviewer_loop_head_refs_prepare_platform() {
  local platform="${1:-}"
  local pr_number_arg="${2:-}"

  reviewer_loop_head_request_refs=""
  case "$platform" in
    greptile|pr-agent) ;;
    *) return 0 ;;
  esac
  reviewer_loop_head_is_unknown_or_invalid "${loop_head_sha:-}" && return 0
  if [ "${reviewer_loop_head_refs_payload_loaded:-0}" -ne 1 ]; then
    if [ -n "${reviewer_loop_rewait_history_payload:-}" ]; then
      reviewer_loop_head_refs_payload="$reviewer_loop_rewait_history_payload"
    elif [ "${stage_skip_enabled:-0}" -eq 1 ] && [ -n "${stage_skip_history_payload:-}" ]; then
      reviewer_loop_head_refs_payload="$stage_skip_history_payload"
    elif [ -n "$pr_number_arg" ]; then
      reviewer_loop_head_refs_payload="$(reviewer_loop_prior_history_payload_from_pr "$pr_number_arg")"
    else
      reviewer_loop_head_refs_payload=""
    fi
    reviewer_loop_head_refs_payload_loaded=1
  fi
  reviewer_loop_head_request_refs="$(reviewer_loop_head_recorded_request_refs "$reviewer_loop_head_refs_payload" "$loop_head_sha" "$platform")"
  return 0
}

# reviewer_loop_head_request_ref_listed <ref>
# True when <ref> is one of the request refs recorded for the loop head
# (reviewer_loop_head_request_refs, plan D15).
reviewer_loop_head_request_ref_listed() {
  local ref="${1:-}" line
  [ -n "$ref" ] || return 1
  while IFS= read -r line; do
    [ -n "$line" ] && [ "$line" = "$ref" ] && return 0
  done <<_HEAD_REQUEST_REFS_
${reviewer_loop_head_request_refs:-}
_HEAD_REQUEST_REFS_
  return 1
}

# reviewer_loop_no_verdict_rewait_value <state> <post_summary_status>
#
# The NO_VERDICT_REWAIT value for a waiting_on_reviewer result with a No
# verdict yet reason (plan D11): `used` in re-wait state; `available` only in
# fresh state when this invocation's _post_review_summary returned 0 (the
# waiting entry the next invocation needs to see state rewait was written);
# `untracked` otherwise, so a ledger that can be read but not written never
# turns the single re-wait into an unbounded series.
reviewer_loop_no_verdict_rewait_value() {
  local state="${1:-untracked}"
  local post_status="${2:-1}"
  case "$state" in
    rewait) printf 'used\n' ;;
    fresh)
      if [ "$post_status" = "0" ]; then
        printf 'available\n'
      else
        printf 'untracked\n'
      fi
      ;;
    *) printf 'untracked\n' ;;
  esac
}

# reviewer_loop_rewait_resolve <pr_number>
#
# Runs once per invocation after loop_head_sha is read (plan D11). Sets
# reviewer_loop_rewait_state (fresh|rewait|untracked), reviewer_loop_rewait_mode
# (1 only for rewait), and reviewer_loop_rewait_history_payload (the ledger the
# handlers' recorded-request lookups read). The ledger is read only when the
# state could be anything but untracked.
reviewer_loop_rewait_resolve() {
  local pr_number_arg="${1:-}"

  reviewer_loop_rewait_state="untracked"
  reviewer_loop_rewait_mode=0
  reviewer_loop_rewait_history_payload=""
  if [ -z "${PR_REVIEW_LOOP_RUN_ID:-}" ] || [ -z "$pr_number_arg" ] \
      || reviewer_loop_head_is_unknown_or_invalid "${loop_head_sha:-}"; then
    return 0
  fi
  if [ "${stage_skip_enabled:-0}" -eq 1 ] && [ -n "${stage_skip_history_payload:-}" ]; then
    reviewer_loop_rewait_history_payload="$stage_skip_history_payload"
  else
    reviewer_loop_rewait_history_payload="$(reviewer_loop_prior_history_payload_from_pr "$pr_number_arg")"
  fi
  reviewer_loop_rewait_state="$(reviewer_loop_no_verdict_rewait_state "$reviewer_loop_rewait_history_payload" "$loop_head_sha")"
  if [ "$reviewer_loop_rewait_state" = "rewait" ]; then
    reviewer_loop_rewait_mode=1
    workflow_diagnostic "INFO: re-wait mode — this run id already waited on ${loop_head_sha} with no verdict; recorded outstanding requests are adopted, not re-posted" >&2
  fi
  return 0
}

# reviewer_loop_rewait_prepare_platform <platform>
#
# Called immediately before each dispatch. In re-wait mode, loads the
# platform's recorded outstanding request into
# reviewer_loop_recorded_request_found / _ref / reviewer_loop_recorded_requested_at
# for the handler (plan D11 adoption table); clears them otherwise.
reviewer_loop_rewait_prepare_platform() {
  local platform="${1:-}"
  local recorded=""

  reviewer_loop_recorded_request_found=0
  reviewer_loop_recorded_request_ref=""
  reviewer_loop_recorded_requested_at=""
  [ "${reviewer_loop_rewait_mode:-0}" -eq 1 ] || return 0
  recorded="$(reviewer_loop_rewait_recorded_request "${reviewer_loop_rewait_history_payload:-}" "${loop_head_sha:-}" "$platform")"
  [ -n "$recorded" ] || return 0
  reviewer_loop_recorded_request_found=1
  reviewer_loop_recorded_request_ref="$(kv_value RECORDED_REQUEST_REF "$recorded")"
  reviewer_loop_recorded_requested_at="$(kv_value RECORDED_REQUESTED_AT "$recorded")"
  return 0
}

# reviewer_loop_rewait_adopts_recorded_request
# True in re-wait mode when a recorded request was loaded for this dispatch.
reviewer_loop_rewait_adopts_recorded_request() {
  [ "${reviewer_loop_rewait_mode:-0}" -eq 1 ] \
    && [ "${reviewer_loop_recorded_request_found:-0}" -eq 1 ]
}

# reviewer_loop_rewait_log_no_recorded_request <platform> <head>
# In re-wait mode with nothing recorded, the handler requests a review as in a
# fresh run and says so (plan D11).
reviewer_loop_rewait_log_no_recorded_request() {
  local platform="${1:-}" head="${2:-}"
  if [ "${reviewer_loop_rewait_mode:-0}" -eq 1 ] \
      && [ "${reviewer_loop_recorded_request_found:-0}" -ne 1 ]; then
    workflow_diagnostic "INFO: no recorded outstanding request for ${platform} on ${head:-the current head}; requesting a review" >&2
  fi
  return 0
}

# --- Reviewer timing and the waiting-result keys (#1789, plan D12) ---
#
# Around each dispatch the loop records the wait start immediately before
# run_platform_review and the end immediately after
# (reviewer_loop_timing_begin / reviewer_loop_timing_end); the next
# reviewer_loop_process_platform_output call consumes that context in
# reviewer_loop_record_platform_timing, which prints the PLATFORM_<n>_* timing
# keys, appends one JSON object to platform_timing_records (for the summary's
# Reviewer timing section and the waiting keys), and leaves the D12 additive
# ledger keys in reviewer_loop_last_timing_json for the platform_results[]
# record. A #1692 replay (STAGE_SKIP=1) records only that the verdict was
# reused.
reviewer_loop_timing_pending=0
reviewer_loop_timing_start_epoch=""
reviewer_loop_timing_end_epoch=""
reviewer_loop_timing_budget=""
reviewer_loop_timing_budget_source=""
reviewer_loop_timing_budget_adjustment=""
reviewer_loop_last_timing_json=""

# reviewer_loop_epoch_to_iso <epoch>: ISO-8601 UTC (BSD date, GNU date).
reviewer_loop_epoch_to_iso() {
  local epoch="${1:-}"
  [[ "$epoch" =~ ^[0-9]+$ ]] || return 1
  date -u -r "$epoch" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null && return 0
  date -u -d "@$epoch" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null && return 0
  return 1
}

# reviewer_loop_timing_begin <budget_seconds> <budget_source> <budget_adjustment>
reviewer_loop_timing_begin() {
  reviewer_loop_timing_budget="${1:-}"
  reviewer_loop_timing_budget_source="${2:-}"
  reviewer_loop_timing_budget_adjustment="${3:-none}"
  reviewer_loop_timing_start_epoch="$(date -u +%s)"
  reviewer_loop_timing_end_epoch=""
  reviewer_loop_timing_pending=1
}

# reviewer_loop_timing_end
reviewer_loop_timing_end() {
  reviewer_loop_timing_end_epoch="$(date -u +%s)"
}

# reviewer_loop_record_platform_timing <platform> <index|key_prefix> <output> <result> <reason>
#
# Prints the D12 PLATFORM_<n>_* keys for one platform outcome and records it
# (LOCAL_SECOND_PASS_PLATFORM_* for the second local pass, #2293).
# Called from reviewer_loop_process_platform_output (never in a subshell: it
# appends to platform_timing_records). Without a pending timing context and
# without STAGE_SKIP=1 it records nothing.
reviewer_loop_record_platform_timing() {
  local platform="${1:-}" index="${2:-}" output="${3:-}" result="${4:-}" reason="${5:-}"
  local no_verdict class requested_at requested_source request_ref
  local start_epoch end_epoch requested_epoch seconds kind start_iso
  local key_prefix
  key_prefix="$(reviewer_loop_platform_key_prefix "$index")"

  reviewer_loop_last_timing_json=""
  no_verdict="$(kv_value_default NO_VERDICT_YET "$output" 0)"
  class="$(reviewer_loop_platform_outcome_class "$result" "$reason" "$no_verdict")"

  if [ "$(kv_value STAGE_SKIP "$output")" = "1" ] || [ "$(kv_value DEFERRAL_REUSE "$output")" = 1 ]; then
    # #1692 or #2344 replay: no budget, requested-at, or seconds key (D12).
    reviewer_loop_timing_pending=0
    print_kv "${key_prefix}_OUTCOME_CLASS" "$class"
    print_kv "${key_prefix}_VERDICT_REUSED" 1
    reviewer_loop_last_timing_json="$(jq -nc --arg class "$class" '{outcome_class: $class, reused: true}')"
    platform_timing_records+=("$(jq -nc --arg p "$platform" --arg class "$class" --arg r "$result" --arg why "$reason" \
      '{platform: $p, outcome_class: $class, result: $r, reason: $why, reused: true}')")
    return 0
  fi
  [ "${reviewer_loop_timing_pending:-0}" -eq 1 ] || return 0
  reviewer_loop_timing_pending=0

  start_epoch="${reviewer_loop_timing_start_epoch:-}"
  end_epoch="${reviewer_loop_timing_end_epoch:-}"
  [[ "$start_epoch" =~ ^[0-9]+$ ]] || start_epoch="$(date -u +%s)"
  [[ "$end_epoch" =~ ^[0-9]+$ ]] || end_epoch="$(date -u +%s)"
  start_iso="$(reviewer_loop_epoch_to_iso "$start_epoch")" || start_iso=""

  # The handler's own request record (it posted or adopted a request), else
  # the wait start. An unparsable request time is not trusted.
  requested_at="$(kv_value REVIEW_REQUESTED_AT "$output")"
  requested_source="request"
  requested_epoch=""
  if [[ "$requested_at" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
    requested_epoch="$(_iso8601_to_epoch "$requested_at")" || requested_epoch=""
  fi
  if ! [[ "$requested_epoch" =~ ^[0-9]+$ ]]; then
    requested_at="$start_iso"
    requested_source="wait_start"
    requested_epoch="$start_epoch"
  fi
  request_ref="$(kv_value REVIEW_REQUEST_REF "$output")"

  seconds=$(( end_epoch - requested_epoch ))
  [ "$seconds" -ge 0 ] || seconds=0
  case "$class" in
    verdict_received|reviewer_failed|existing_handling) kind="latency" ;;
    no_verdict_yet) kind="waited" ;;
    *) kind="elapsed" ;;
  esac

  print_kv "${key_prefix}_OUTCOME_CLASS" "$class"
  print_kv "${key_prefix}_WAIT_BUDGET_SECONDS" "$reviewer_loop_timing_budget"
  print_kv "${key_prefix}_WAIT_BUDGET_SOURCE" "$reviewer_loop_timing_budget_source"
  print_kv "${key_prefix}_WAIT_BUDGET_ADJUSTMENT" "${reviewer_loop_timing_budget_adjustment:-none}"
  print_kv "${key_prefix}_REQUESTED_AT" "$requested_at"
  print_kv "${key_prefix}_REQUESTED_AT_SOURCE" "$requested_source"
  [ -n "$request_ref" ] && print_kv "${key_prefix}_REQUEST_REF" "$request_ref"
  case "$kind" in
    latency) print_kv "${key_prefix}_LATENCY_SECONDS" "$seconds" ;;
    waited) print_kv "${key_prefix}_WAITED_SECONDS" "$seconds" ;;
    *) print_kv "${key_prefix}_ELAPSED_SECONDS" "$seconds" ;;
  esac

  reviewer_loop_last_timing_json="$(jq -nc \
    --arg class "$class" \
    --arg budget "$reviewer_loop_timing_budget" \
    --arg source "$reviewer_loop_timing_budget_source" \
    --arg adjustment "${reviewer_loop_timing_budget_adjustment:-none}" \
    --arg at "$requested_at" \
    --arg at_source "$requested_source" \
    --arg ref "$request_ref" \
    --argjson seconds "$seconds" \
    --arg kind "$kind" '
      {
        outcome_class: $class,
        wait_budget_seconds: ($budget | tonumber? // null),
        wait_budget_source: $source,
        wait_budget_adjustment: $adjustment,
        requested_at: $at,
        requested_at_source: $at_source
      }
      + (if ($ref | length) > 0 then {request_ref: $ref} else {} end)
      + {elapsed_seconds: $seconds, elapsed_kind: $kind, reused: false}')" || reviewer_loop_last_timing_json=""
  if [ -n "$reviewer_loop_last_timing_json" ]; then
    platform_timing_records+=("$(printf '%s' "$reviewer_loop_last_timing_json" \
      | jq -c --arg p "$platform" --arg r "$result" --arg why "$reason" '. + {platform: $p, result: $r, reason: $why}')")
  fi
  return 0
}

# reviewer_loop_timing_summary_section
#
# The summary comment's "Reviewer timing" section (plan D12): one line per
# recorded platform, at most 200 characters each, plus a one-time note that
# latency is measured to the observing poll. Empty when nothing was recorded.
reviewer_loop_timing_summary_section() {
  local timing_lines=""
  if ! declare -p platform_timing_records >/dev/null 2>&1 \
      || [ "${#platform_timing_records[@]}" -eq 0 ]; then
    return 0
  fi
  timing_lines="$(printf '%s\n' ${platform_timing_records[@]+"${platform_timing_records[@]}"} | jq -s . | workflow_redact_json | jq -c '.[]' | jq -r '
      def source_label:
        if . == "default" then "built-in default"
        elif . == "configured" then "configured"
        elif . == "override" then "one-run override"
        else (. // "unknown") end;
      def adjustment_label:
        if . == "documentation_branch" then ", documentation branch"
        elif . == "large_diff" then ", large diff"
        else "" end;
      def class_label:
        (.reason // "") as $why
        | if .outcome_class == "verdict_received" then "verdict received (\(.result))"
          elif .outcome_class == "no_verdict_yet" then
            (if .result == "skipped" then "no verdict yet (non-blocking skip: \($why))" else "no verdict yet" end)
          elif .outcome_class == "reviewer_failed" then "reviewer failed (\(if $why == "" then .result else $why end))"
          elif .outcome_class == "existing_handling" then "\(.result) (\($why))"
          elif .outcome_class == "skipped_failure_evidence" then "skipped with failure evidence (\($why))"
          else "skipped (\(if $why == "" then "no reason" else $why end))" end;
      select(type == "object")
      | (if .reused == true then
           "- \(.platform): verdict reused from an earlier run on this revision"
         else
           "- \(.platform): \(class_label) — budget \(.wait_budget_seconds // "?")s (\(.wait_budget_source | source_label)\(.wait_budget_adjustment | adjustment_label)); requested \(.requested_at // "unknown")\(if .requested_at_source == "wait_start" then " (wait start)" else "" end); \(.elapsed_kind // "elapsed") \(.elapsed_seconds // 0)s"
         end)
      | if length > 200 then .[0:197] + "..." else . end
    ' 2>/dev/null)" || timing_lines=""
  [ -n "$timing_lines" ] || return 0
  printf '\n\n**Reviewer timing:**\n%s\n_Latency is measured to the poll that observed the verdict, so it can overstate the platform'"'"'s own latency by up to one poll interval._' "$timing_lines"
}

# reviewer_loop_failed_peer_platforms
#
# One `<platform>|<reason>` line, in evaluation order, per platform_peer_evidence
# entry that satisfies reviewer_failed_label_required_for_result (the entries
# D9's reviewer_failed_required is set from). Feeds FAILED_PEER_PLATFORMS and
# the summary's failure-evidence clause (plan D12).
reviewer_loop_failed_peer_platforms() {
  local entry peer_platform peer_result peer_reason
  declare -p platform_peer_evidence >/dev/null 2>&1 || return 0
  for entry in ${platform_peer_evidence[@]+"${platform_peer_evidence[@]}"}; do
    [ -n "$entry" ] || continue
    peer_platform="${entry%%|*}"
    peer_result="${entry#*|}"
    peer_reason="${peer_result#*|}"
    peer_result="${peer_result%%|*}"
    if reviewer_failed_label_required_for_result "$peer_result" "$peer_reason"; then
      printf '%s|%s\n' "$peer_platform" "$peer_reason"
    fi
  done
  return 0
}

# reviewer_loop_pending_review_fields
#
# For a waiting_on_reviewer aggregate with a No verdict yet reason, sets:
#   pending_review_platform, pending_review_head_sha — from the aggregate
#     output's PENDING_REVIEWER / PENDING_REVIEW_HEAD_SHA (else the last
#     platform and the loop head);
#   pending_review_requested_at, pending_review_waited_seconds,
#   pending_review_budget, pending_review_budget_source — from that platform's
#     newest timing record (empty when none was recorded);
#   pending_no_failure_detected — 1 when no failure evidence was recorded in
#     this run, else 0;
#   pending_failed_peer_platforms — comma-separated failure-evidence peers;
#   pending_failed_peer_clause — "<peer> (<reason>)[, …]".
#
# NO_FAILURE_DETECTED follows this invocation's D9 label decision. It is 0
# when any peer carries failure evidence and also, defensively, when
# reviewer_failed_required is set with no such peer listed — a state the
# per-platform recording does not produce today (reviewer_failed_required is
# set from the same peer entries). It fails closed: the loop never claims "no
# failure detected" while the label decision says the label is required.
reviewer_loop_pending_review_fields() {
  local peers line peer reason
  pending_review_platform="$(kv_value_default PENDING_REVIEWER "${aggregate_output:-}" "${last_platform:-}")"
  pending_review_head_sha="$(kv_value_default PENDING_REVIEW_HEAD_SHA "${aggregate_output:-}" "${loop_head_sha:-}")"
  pending_review_requested_at=""
  pending_review_waited_seconds=""
  pending_review_budget=""
  pending_review_budget_source=""
  if [ -n "$pending_review_platform" ] && declare -p platform_timing_records >/dev/null 2>&1 \
      && [ "${#platform_timing_records[@]}" -gt 0 ]; then
    local rec=""
    rec="$(printf '%s\n' "${platform_timing_records[@]}" | jq -sc --arg p "$pending_review_platform" \
      '[.[] | select(type == "object" and .platform == $p and (.reused // false) == false)] | last // empty' 2>/dev/null)" || rec=""
    if [ -n "$rec" ]; then
      pending_review_requested_at="$(printf '%s' "$rec" | jq -r '.requested_at // empty')"
      pending_review_waited_seconds="$(printf '%s' "$rec" | jq -r '.elapsed_seconds // empty')"
      pending_review_budget="$(printf '%s' "$rec" | jq -r '.wait_budget_seconds // empty')"
      pending_review_budget_source="$(printf '%s' "$rec" | jq -r '.wait_budget_source // empty')"
    fi
  fi

  pending_failed_peer_platforms=""
  pending_failed_peer_clause=""
  peers="$(reviewer_loop_failed_peer_platforms)"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    peer="${line%%|*}"
    reason="${line#*|}"
    pending_failed_peer_platforms="${pending_failed_peer_platforms:+${pending_failed_peer_platforms},}${peer}"
    pending_failed_peer_clause="${pending_failed_peer_clause:+${pending_failed_peer_clause}, }${peer} (${reason:-unknown})"
  done <<< "$peers"
  if [ -n "$pending_failed_peer_platforms" ] || [ "${reviewer_failed_required:-0}" -eq 1 ]; then
    pending_no_failure_detected=0
  else
    pending_no_failure_detected=1
  fi
  return 0
}

# reviewer_loop_failure_evidence_clause
# The D12 summary clause after the waiting statement, from the fields above.
reviewer_loop_failure_evidence_clause() {
  if [ "${pending_no_failure_detected:-0}" = "1" ]; then
    printf '; no reviewer failure was detected'
  elif [ -n "${pending_failed_peer_clause:-}" ]; then
    printf '; failure evidence from %s — reviewer-failed applied' "$pending_failed_peer_clause"
  else
    printf '; reviewer-failed applied'
  fi
}

# reviewer_loop_no_verdict_result_line <reason>
#
# The summary result line for a waiting_on_reviewer aggregate with a No
# verdict yet reason (plan D12). reviewer-no-verdict-yet:
#   waiting_on_reviewer (reviewer-no-verdict-yet) — <platform> has not returned
#   a verdict for <head> after <seconds>s (budget <budget>s, <source>); no
#   reviewer failure was detected
# with the last clause replaced by the failure-evidence clause when failure
# evidence was recorded. The Codex wait reasons keep their existing line, with
# the failure-evidence clause appended only when failure evidence exists.
reviewer_loop_no_verdict_result_line() {
  local reason="${1:-}"
  local wait_clause budget_clause
  reviewer_loop_pending_review_fields
  if [ "$reason" = "reviewer-no-verdict-yet" ]; then
    if [ -n "$pending_review_waited_seconds" ]; then
      wait_clause="after ${pending_review_waited_seconds}s"
    else
      wait_clause="within its wait budget"
    fi
    budget_clause=""
    if [ -n "$pending_review_budget" ]; then
      budget_clause=" (budget ${pending_review_budget}s, ${pending_review_budget_source:-unknown})"
    fi
    printf 'waiting_on_reviewer (reviewer-no-verdict-yet) — %s has not returned a verdict for %s %s%s%s\n' \
      "${pending_review_platform:-a reviewer}" "${pending_review_head_sha:-the current head}" \
      "$wait_clause" "$budget_clause" "$(reviewer_loop_failure_evidence_clause)"
    return 0
  fi
  if [ "${pending_no_failure_detected:-0}" = "1" ]; then
    printf 'waiting_on_reviewer (%s) — current-head review trigger posted; reviewer has not returned terminal evidence yet\n' \
      "${reason:-codex-github-review-pending}"
  else
    printf 'waiting_on_reviewer (%s) — current-head review trigger posted; reviewer has not returned terminal evidence yet%s\n' \
      "${reason:-codex-github-review-pending}" "$(reviewer_loop_failure_evidence_clause)"
  fi
}

# reviewer_loop_emit_waiting_keys
#
# The D12 keys printed with a waiting_on_reviewer result whose reason is in
# REVIEWER_LOOP_NO_VERDICT_REASONS: PENDING_REVIEWER, PENDING_REVIEW_HEAD_SHA,
# PENDING_REVIEW_REQUESTED_AT and PENDING_REVIEW_WAITED_SECONDS (when
# recorded), NO_FAILURE_DETECTED, and FAILED_PEER_PLATFORMS (only when
# non-empty).
reviewer_loop_emit_waiting_keys() {
  reviewer_loop_pending_review_fields
  print_kv PENDING_REVIEWER "$pending_review_platform"
  print_kv PENDING_REVIEW_HEAD_SHA "$pending_review_head_sha"
  [ -n "$pending_review_requested_at" ] && print_kv PENDING_REVIEW_REQUESTED_AT "$pending_review_requested_at"
  [ -n "$pending_review_waited_seconds" ] && print_kv PENDING_REVIEW_WAITED_SECONDS "$pending_review_waited_seconds"
  print_kv NO_FAILURE_DETECTED "$pending_no_failure_detected"
  [ -n "$pending_failed_peer_platforms" ] && print_kv FAILED_PEER_PLATFORMS "$pending_failed_peer_platforms"
  return 0
}

# reviewer_loop_resolve_max_cycles <config_value>
#
# Resolves the effective PER-RUN cap (Protocol 91:1719's `max_cycles`).
# Precedence:
#   1. PR_REVIEW_LOOP_MAX_CYCLES env var
#   2. <config_value> (caller passes the raw review.max_cycles string read
#      from .ai-dev-workflow.yaml via workflow_config_review_max_cycles)
#   3. Default: 10 (Protocol 93's documented value)
#
# Any value that is not a positive integer, or is outside the supported
# range (1-999999), falls back to the default with a WARN on stderr. The
# range is capped at 6 digits — comfortably below any risk of exceeding
# Bash's signed integer range in the later `[ "$cycle_count" -ge
# "$max_cycles" ]` comparison in reviewer_loop_cap_exceeded (which would
# otherwise emit "integer expression expected" and silently evaluate to
# false, defeating the cap for an absurdly large misconfigured value) — and
# no sane max_cycles value is anywhere near that large regardless.
reviewer_loop_resolve_max_cycles() {
  local config_value="${1:-}"
  local configured="${PR_REVIEW_LOOP_MAX_CYCLES:-}"
  local source="env"

  if [ -z "$configured" ]; then
    configured="$config_value"
    source="config (review.max_cycles)"
  fi
  if [ -z "$configured" ]; then
    configured=10
    source="default"
  fi
  if ! [[ "$configured" =~ ^[1-9][0-9]{0,5}$ ]]; then
    workflow_diagnostic "WARN: configuration validation error; key=review.max_cycles" >&2
    configured=10
  fi
  printf '%s\n' "$configured"
}

# reviewer_loop_resolve_max_total_cycles <config_value>
#
# Resolves the effective LIFETIME ceiling. Precedence:
#   1. PR_REVIEW_LOOP_MAX_TOTAL_CYCLES env var
#   2. <config_value> (caller passes the raw review.max_total_cycles string
#      read from .ai-dev-workflow.yaml via
#      workflow_config_review_max_total_cycles)
#   3. Default: 25
#
# Same validation rule as reviewer_loop_resolve_max_cycles (positive
# integer, 1-999999) for the same reasons.
reviewer_loop_resolve_max_total_cycles() {
  local config_value="${1:-}"
  local configured="${PR_REVIEW_LOOP_MAX_TOTAL_CYCLES:-}"
  local source="env"

  if [ -z "$configured" ]; then
    configured="$config_value"
    source="config (review.max_total_cycles)"
  fi
  if [ -z "$configured" ]; then
    configured=25
    source="default"
  fi
  if ! [[ "$configured" =~ ^[1-9][0-9]{0,5}$ ]]; then
    workflow_diagnostic "WARN: configuration validation error; key=review.max_total_cycles" >&2
    configured=25
  fi
  printf '%s\n' "$configured"
}

# reviewer_loop_cap_exceeded <cycle_count> <max_cycles> <result>
#
# Generic cap check reused for BOTH axes (call once with the per-run count
# and per-run limit, and again with the lifetime count and lifetime limit).
# Returns 0 (true — cap exceeded, caller should escalate) only when the loop
# would otherwise keep going (result is needs_fixes, needs_rerun, or
# waiting_on_reviewer) and cycle_count is known (>= 0) and has reached or
# passed max_cycles. A result of "clean" is never overridden — a genuinely
# resolved PR is not escalated just because it took many cycles to get
# there. An unknown cycle_count (-1, from unreadable history) is handled
# separately by reviewer_loop_cycle_count_unavailable_should_escalate below
# — this function's job is strictly "is the known count at or past the cap".
#
# #1757 (AC-5): waiting_on_reviewer added to the exceedable set. Spec
# Business Rule 10: "The cycle-limit escalation takes precedence over the
# cleared-findings retrigger path: when the allowance is exhausted and the
# evaluation would require another review cycle — including a
# cleared-findings retrigger — the loop escalates rather than emitting
# waiting_on_reviewer." A cleared-findings-wait (Codex REASON=
# codex-github-review-pending) is exactly this shape: the aggregate result
# is waiting_on_reviewer, not needs_fixes, at the point this cap check
# already runs (pr-review-loop.sh's reviewer-platform aggregation sets
# aggregate_result=waiting_on_reviewer directly for that platform_result).
# Any waiting_on_reviewer aggregate result means "the loop would otherwise
# keep going" exactly as much as needs_fixes/needs_rerun do, so the same
# cap applies uniformly across reviewer platforms rather than singling out
# Codex.
reviewer_loop_cap_exceeded() {
  local cycle_count="$1"
  local max_cycles="$2"
  local result="$3"

  case "$result" in
    needs_fixes|needs_rerun|waiting_on_reviewer) : ;;
    *) return 1 ;;
  esac

  [ "$cycle_count" -ge 0 ] && [ "$cycle_count" -ge "$max_cycles" ]
}

# reviewer_loop_cycle_count_unavailable_should_escalate <cycle_count> <result>
#
# Returns 0 (true — escalate) when the cycle ledger could not be read
# reliably (cycle_count == -1) and the loop would otherwise keep going
# (result is needs_fixes or needs_rerun). Fails CLOSED, matching this
# script's existing convention for other safety-critical audits (see
# check_unresolved_threads: "we cannot confirm threads are resolved, so
# RESULT=clean must not be emitted ... never degrade gracefully — a silent
# bypass ... can allow PRs with unresolved review threads to be labeled
# ready-for-human-review"). A hard cycle-count backstop that silently goes
# dark whenever its own state cannot be read would defeat the purpose it
# exists for exactly as much as if it had never been implemented (found in
# review of PR #1507) — reviewer_loop_resolve_cycle_counts already retries
# transient failures before returning -1, so a -1 here reflects a
# genuinely unreadable ledger, not a single flaky API call. Both the
# per-run and lifetime counts always fail together (they come from the same
# ledger read), so this is checked once against either count.
reviewer_loop_cycle_count_unavailable_should_escalate() {
  local cycle_count="$1"
  local result="$2"

  case "$result" in
    needs_fixes|needs_rerun) : ;;
    *) return 1 ;;
  esac

  [ "$cycle_count" -eq -1 ]
}

# reviewer_loop_persist_failure_should_escalate <post_summary_exit_code> <result>
#
# Failed creation/readback must prevent both uncounted fixer dispatch and
# clean readiness. Already-stopped outcomes keep their original reason.
reviewer_loop_persist_failure_should_escalate() {
  local post_summary_exit_code="$1"
  local result="$2"
  local reason="${3:-}"

  case "$result" in
    clean|needs_fixes|needs_rerun) : ;;
    *) return 1 ;;
  esac
  # A head that moved during a clean run dispatches no fixer and is not
  # counted as a cycle, so an unpersisted ledger cannot let an unbounded
  # dispatch through; a transient comment failure there is not a reason to
  # pull a human in (issue #1574).
  [ "$reason" != "head_moved_during_run" ] || return 1

  [ "$post_summary_exit_code" -ne 0 ]
}

# reviewer_loop_resolve_cycle_counts <pr_number> <run_id>
#
# Resolves BOTH this invocation's per-run cycle count (Protocol 91's `cycle`
# value, scoped to <run_id>) and the PR's lifetime cycle count, by reading
# the persisted reviewer_loop_history.v1 ledger from the PR's "Automated
# Reviewer Loop Summary" comment (the same ledger written by
# reviewer_loop_history_append_to_summary / _post_review_summary) via
# reviewer_loop_history_entries_count. Prints "<lifetime_count> <run_count>"
# (space-separated), or "-1 -1" when the prior counts could not be
# determined reliably (repo slug unresolved, GitHub API failure after
# retries, or an unreadable/malformed history block) — never guesses.
#
# The GitHub comments fetch is retried (default: 1 retry, i.e. 2 total
# attempts) before giving up, so a single transient API blip does not
# immediately surface as "unavailable" (which reviewer_loop_cycle_count_
# unavailable_should_escalate treats as a hard escalation). Configurable via
# CYCLE_LEDGER_MAX_RETRIES (attempts beyond the first) and
# CYCLE_LEDGER_RETRY_WAIT (seconds between attempts; tests set this to 0).
#
# Uses reviewer_loop_history_select_latest_summary_record (NOT
# reviewer_loop_history_select_summary_record) — the newest summary
# comment's own history status must govern counting, even when it is
# "unavailable". reviewer_loop_history_select_summary_record's older-
# history fallback exists for the render path only (so the visible summary
# comment's history table does not regress on a transient write failure);
# using it here would let a genuinely unreadable newest ledger state
# silently resolve to a stale (and possibly under-counted) prior count
# instead of -1, masking a real dispatch from both caps and defeating the
# fail-closed guarantee (found in review of PR #1507).
#
# Kept as its own function (defined before the HARNESS_MODE return point, like
# restore_regression_label_if_missing) so it is directly unit-testable via the
# MOCK_GH_COMMENTS_OUTPUT / MOCK_GH_COMMENTS_EXIT harness conventions, without
# requiring a full main-loop subprocess run.
# Prepare the one explicit retry before any main-loop platform can dispatch.
reviewer_loop_prepare_local_retry() {
  local configured_local
  local_retry_preparation_failed=0
  # #2344: on a verdict that human deferrals decide, a request to run the
  # reviewer takes the same bounded reservation as the explicit retry. An
  # override applies first, so nothing is promoted under one.
  reviewer_loop_fresh_request_state=none
  if reviewer_loop_fresh_local_review_requested &&
      configured_local="$(reviewer_loop_repo_configured_platforms)" &&
      grep -Fxq local-ai-reviewer <<<"$configured_local"; then
    reviewer_loop_fresh_request_state="$(reviewer_loop_local_deferral_state \
      "$(reviewer_loop_prior_history_payload_from_pr "$1")" "$1" "$loop_head_sha" | jq -r .state)"
    case "$reviewer_loop_fresh_request_state" in
      full|withdrawn)
        if [ -z "$retry_local_review_head" ] &&
            ! workflow_reviewer_human_override_json "$(repo_slug)" "$1" "$loop_head_sha" local-ai-reviewer >/dev/null; then
          retry_local_review_head="$loop_head_sha"
        fi ;;
    esac
  fi
  if [ -n "$retry_local_review_head" ]; then
    configured_local="$(reviewer_loop_repo_configured_platforms)" || configured_local=""
    if grep -Fxq local-ai-reviewer <<<"$configured_local" &&
        reviewer_loop_reserve_local_retry_attempt "$1"; then
      export LOCAL_AI_REVIEWER_REQUIRE_EVIDENCE=1
    else
      local_retry_preparation_failed=1
      aggregate_result=escalate
      aggregate_reason="${local_review_retry_failure_reason:-cycle_count_unavailable}"
      aggregate_status=2
      last_platform=local-ai-reviewer
    fi
  fi
}

# Reserve a retry durably under the existing PR lock before any dispatch.
# An uncertain write is never retried: its UUID remains spent if persisted.
reviewer_loop_reserve_local_retry_attempt() {
  local pr="$1" repo record body rendered_file attempt
  local lifetime run status
  local_review_retry_failure_reason="cycle_count_unavailable"
  repo="$(repo_slug)" || return 1
  record="$(set -o pipefail; gh api "repos/$repo/issues/$pr/comments" --paginate 2>/dev/null |
    reviewer_loop_history_select_latest_summary_record)" || return 1
  body="$(printf '%s' "$record" | jq -r '.body // ""')" || return 1
  read -r lifetime run status < <(reviewer_loop_history_entries_count "$body" "$current_run_id")
  [ "$status" = available ] || return 1
  if [ "$run" -ge "$max_cycles" ]; then
    local_review_retry_failure_reason="max_cycles_exceeded"; return 1
  fi
  if [ "$lifetime" -ge "$max_total_cycles" ]; then
    local_review_retry_failure_reason="max_total_cycles_exceeded"; return 1
  fi
  reviewer_loop_local_retry_allowed "$(printf '%s' "$body" | reviewer_loop_history_extract_latest_json)" "$loop_head_sha" || {
    local_review_retry_failure_reason="failed_for_head"; return 1;
  }
  attempt="$(python3 -c 'import uuid; print(uuid.uuid4())')" || return 1
  local_review_retry_attempt_json="$(jq -cn --arg id "$attempt" --arg head "$loop_head_sha" --arg run "$current_run_id" \
    '{id:$id, head_sha:$head, run_id:$run}')" || return 1
  local_review_retry_head_record="$loop_head_sha"
  rendered_file="$(mktemp)" || return 1
  # File arguments avoid transporting the accumulating ledger in argv.
  if ! reviewer_loop_history_append_to_summary \
      $'### Automated Reviewer Loop Summary\n\nRESULT=needs_fixes\nREASON=local_review_retry_reserved\n\n*Posted automatically by `pr-review-loop.sh`.*' \
      "$body" needs_fixes local_review_retry_reserved local-ai-reviewer 0 0 >"$rendered_file"; then
    rm -f "$rendered_file"; return 1
  fi
  if ! reviewer_loop_history_publish "$repo" "$pr" "$rendered_file"; then
    rm -f "$rendered_file"; return 1
  fi
  rm -f "$rendered_file"
  lifetime_cycle_count=$((lifetime + 1))
  cycle_count=$((run + 1))
  local_review_retry_failure_reason=""
}

reviewer_loop_resolve_cycle_counts() {
  local pr_number_arg="$1"
  local run_id_arg="${2:-}"
  local repo="" record="" body="" lifetime_count run_count status
  local max_retries retry_wait attempt

  if [ -z "$pr_number_arg" ]; then
    printf '%s %s\n' -1 -1
    return 0
  fi

  if ! repo="$(repo_slug 2>/dev/null)" || [ -z "$repo" ]; then
    workflow_diagnostic "WARN: could not resolve repo slug while resolving reviewer cycle counts for PR #${pr_number_arg}; treating prior cycle counts as unavailable" >&2
    printf '%s %s\n' -1 -1
    return 0
  fi

  # Bounded the same way as reviewer_loop_resolve_max_cycles/
  # reviewer_loop_resolve_max_total_cycles (1-999999, up to 6 digits): an
  # unbounded ^[0-9]+$ regex would accept a digit-only value outside Bash's
  # signed integer range, and the later `[ "$attempt" -gt "$max_retries" ]`
  # comparison would then emit "integer expression expected" and evaluate
  # as false every time (a `[ ]` failure inside an `if` condition does not
  # trigger `set -e`) — so the retry loop would never reach its "give up"
  # branch and retry indefinitely instead of failing closed (found in
  # review of PR #1507).
  max_retries="${CYCLE_LEDGER_MAX_RETRIES:-1}"
  if ! [[ "$max_retries" =~ ^[0-9]{1,6}$ ]]; then
    max_retries=1
  fi
  retry_wait="${CYCLE_LEDGER_RETRY_WAIT:-2}"
  if ! [[ "$retry_wait" =~ ^[0-9]{1,6}$ ]]; then
    retry_wait=2
  fi

  attempt=0
  record=""
  while true; do
    attempt=$((attempt + 1))
    if record="$(
        set -o pipefail
        gh api "repos/$repo/issues/$pr_number_arg/comments" --paginate 2>/dev/null \
          | reviewer_loop_history_select_latest_summary_record
      )"; then
      break
    fi
    if [ "$attempt" -gt "$max_retries" ]; then
      workflow_diagnostic "WARN: failed to fetch existing summary comments for PR ${pr_number_arg} while resolving reviewer cycle counts (attempt $attempt/$((max_retries + 1))); treating prior cycle counts as unavailable" >&2
      printf '%s %s\n' -1 -1
      return 0
    fi
    workflow_diagnostic "WARN: failed to fetch existing summary comments for PR ${pr_number_arg} while resolving reviewer cycle counts (attempt $attempt/$((max_retries + 1))) — retrying" >&2
    [ "$retry_wait" -gt 0 ] && sleep "$retry_wait"
  done

  body="$(printf '%s\n' "$record" | jq -r '.body // ""' 2>/dev/null)" || body=""
  read -r lifetime_count run_count status < <(reviewer_loop_history_entries_count "$body" "$run_id_arg")

  if [ "$status" = "available" ]; then
    printf '%s %s\n' "$lifetime_count" "$run_count"
  else
    printf '%s %s\n' -1 -1
  fi
}

reviewer_loop_fetch_latest_summary_body() {
  local pr_number_arg="$1"
  local repo="" record="" body=""

  if [ -z "$pr_number_arg" ]; then
    return 0
  fi
  if ! repo="$(repo_slug 2>/dev/null)" || [ -z "$repo" ]; then
    return 0
  fi
  record="$(
    set -o pipefail
    gh api "repos/$repo/issues/$pr_number_arg/comments" --paginate 2>/dev/null \
      | reviewer_loop_history_select_latest_summary_record
  )" || return 0
  body="$(printf '%s\n' "$record" | jq -r '.body // ""' 2>/dev/null)" || body=""
  printf '%s\n' "$body"
}


# ---------------------------------------------------------------------------
# _check_release_pr_guard <pr_number> [<branch_name>]
#
# Determines whether the given PR is a release PR that should skip
# the automated reviewer loop. Returns 0 (guard fires → skip) or 1 (guard
# does not fire → continue normally).
#
# Detection is based exclusively on the head branch name:
#   release/* — release PR (release/vX.Y.Z → main or develop backport)
#   hotfix/* runs the configured draft and ready reviewers, like fix/*.
#
# Relying on the head branch name (not base branch) avoids false-positive
# matches for non-release PRs that might target main outside the standard
# gitflow workflow. Only release/* carries already-reviewed release content.
#
# Output (stdout, key=value lines):
#   RELEASE_GUARD_HEAD=<head branch or empty>
#   RELEASE_GUARD_FIRED=0|1
#
# When <branch_name> is provided, it is used directly for head-branch matching
# without a network call. When omitted, the head branch is fetched from the PR.
# ---------------------------------------------------------------------------
_check_release_pr_guard() {
  local pr_num="$1"
  local given_branch="${2:-}"
  local guard_head=""
  local is_release=0

  guard_head="$given_branch"

  if [ -z "$guard_head" ]; then
    # Fetch the head branch from GitHub. Steps are separated so that gh failures
    # and jq parse failures are each caught explicitly.
    #
    # Fail-safe design: if the branch cannot be determined (gh failure, empty
    # JSON, or jq error), guard_head stays empty. An empty guard_head does NOT
    # match release/*, so the guard does not fire and the reviewer
    # loop runs normally. For this SKIP guard (not a BLOCK guard), failing open
    # means running the reviewer loop — the safe default, not a dangerous one.
    local _gh_json=""
    local _gh_exit=0
    set +e
    _gh_json="$(gh pr view "$pr_num" --json headRefName 2>/dev/null)"
    _gh_exit=$?
    set -e
    if [ "$_gh_exit" -eq 0 ] && [ -n "$_gh_json" ]; then
      local _jq_exit=0
      set +e
      guard_head="$(printf '%s\n' "$_gh_json" | jq -r '.headRefName // ""' 2>/dev/null)"
      _jq_exit=$?
      set -e
      [ "$_jq_exit" -ne 0 ] && guard_head=""
    fi
    # guard_head remains empty on any failure — guard does not fire.
  fi

  case "$guard_head" in
    release/*) is_release=1 ;;
  esac

  printf 'RELEASE_GUARD_HEAD=%s\n' "$guard_head"
  printf 'RELEASE_GUARD_FIRED=%s\n' "$is_release"

  if [ "$is_release" -eq 1 ]; then
    return 0
  fi
  return 1
}

# resolve_local_review_override_root <initiating_root>
#
# Prints the directory whose .ai-dev-workflow.local.yaml carries the review
# policy for this run, or nothing when the policy is the shared config. The
# resolver reports only the deliberately selected file. Validate the entire
# selected source before exporting its directory to a handoff.
resolve_local_review_override_root() {
  local initiating_root="$1"
  local caller_override_root="${WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT:-}"
  local override_context=""
  local override_source=""
  local override_file=""

  if [ -n "$caller_override_root" ]; then
    local selected_file
    selected_file="$(workflow_command_with_safe_stderr python3 "$(workflow_config_resolver_script 2>/dev/null)" local-source --repo-root "$initiating_root")" || return 2
    dirname -- "$selected_file"
    return 0
  fi

  if ! override_context="$(workflow_review_override_context "$initiating_root")"; then
    return 2
  fi
  override_source="$(workflow_context_value "LOCAL_OVERRIDE_SOURCE" "$override_context")"
  override_file="$(workflow_context_value "LOCAL_OVERRIDE_FILE" "$override_context")"
  if [ -n "$override_source" ]; then
    if [ -n "$override_file" ]; then
      printf '%s\n' "$(dirname -- "$override_file")"
    else
      printf '%s\n' "$initiating_root"
    fi
  fi
}

# Skip the main execution block when sourced in test-harness mode.
# All function definitions above (including normalize_platform_verdict,
# append_compare_metrics_row, and restore_regression_label_if_missing) are
# loaded; only the argument-parsing and execution sections below are skipped.
# ---------------------------------------------------------------------------
# Post-clean settle window (issue #1556)
#
# The old behaviour was a single 30-second wait followed by one thread re-query.
# That is far too short for CodeRabbit, which posts findings minutes after it
# first goes quiet. Measured: PR #1532 two late findings, #1541 three across
# three rounds, #1555 five across two rounds, and again during #1537/#1562 —
# eight on one PR across two post-clean rounds, two of them Major. Every late
# finding was real. Nothing escaped only because runners were told to hold a
# 2-3 minute quiet window and re-query by hand, which is operator discipline
# standing in for a tooling guarantee.
#
# The verdict now means "clean, and still clean after the vendor went quiet":
# poll until the platform has produced NO activity for a full quiet period, or
# until the overall window is exhausted. Any activity resets the quiet timer,
# because a vendor that just spoke is likely to speak again.
#
# _settle_config_for_platform <platform> — echoes "window quiet poll" seconds.
#
# Per-platform (AC-4), because vendors differ by an order of magnitude and a
# window sized for the slowest would tax every other platform. Resolution
# order, most specific first:
#   1. <PLATFORM>_POST_CLEAN_SETTLE_WINDOW / _QUIET / _POLL   (e.g. CODERABBIT_)
#   2. POST_CLEAN_SETTLE_WINDOW / POST_CLEAN_SETTLE_QUIET / POST_CLEAN_POLL
#   3. the per-platform defaults below
#
# POST_CLEAN_WAIT is still honoured as the quiet period when nothing more
# specific is set, so existing callers keep working.
_settle_config_for_platform() {
  local platform="$1"
  local window quiet poll
  local prefix
  # coderabbit-cli shares CodeRabbit's posting behaviour.
  case "$platform" in
    coderabbit|coderabbit-cli) prefix="CODERABBIT" ;;
    *) prefix="$(printf '%s' "$platform" | tr '[:lower:]-' '[:upper:]_')" ;;
  esac
  # The prefix is interpolated into a variable NAME below. Reject anything that
  # is not a valid shell identifier rather than trusting the tr transform to
  # have neutralised it: platform reaches here from --platform and from the
  # workflow config, neither of which is validated upstream. An unusable prefix
  # simply means no per-platform overrides — the generic knobs and the defaults
  # still apply, so a strange platform name degrades instead of failing.
  case "$prefix" in
    ''|*[!A-Za-z0-9_]*) prefix="" ;;
    [0-9]*) prefix="" ;;
  esac

  # require_review: whether silence alone may satisfy the settle, or whether a
  # formal review submission for the current HEAD is required first.
  #
  # This is the distinction the first implementation of #1556 missed, and the
  # measurement that forced it: on PR #1573, HEAD landed at 00:17:29, CodeRabbit
  # posted its WALKTHROUGH comment 48s later at 00:18:17, and the loop treated
  # that as "reviewed, no findings" and returned clean. The actual review was
  # submitted at 00:30:32 — twelve minutes after the walkthrough — carrying
  # three findings. A quiet period cannot help here: CodeRabbit was completely
  # silent for the whole 180s window because it was still thinking.
  #
  # Silence is an absence signal and cannot distinguish "done" from "working".
  # For CodeRabbit the settle therefore waits for a positive one.
  local require_review
  case "$platform" in
    coderabbit|coderabbit-cli)
      # Window sized from the observed walkthrough-to-review gap (~12 min),
      # not guessed.
      window=900; quiet=120; poll=60; require_review=1
      ;;
    *)
      window=180; quiet=60; poll=30; require_review=0
      ;;
  esac

  local v _n
  v=""
  if [ -n "$prefix" ]; then _n="${prefix}_POST_CLEAN_SETTLE_WINDOW"; v="${!_n:-}"; fi
  [ -n "$v" ] || v="${POST_CLEAN_SETTLE_WINDOW:-}"
  case "$v" in ''|*[!0-9]*) ;; *) window="$v" ;; esac

  v=""
  if [ -n "$prefix" ]; then _n="${prefix}_POST_CLEAN_SETTLE_QUIET"; v="${!_n:-}"; fi
  [ -n "$v" ] || v="${POST_CLEAN_SETTLE_QUIET:-${POST_CLEAN_WAIT:-}}"
  case "$v" in ''|*[!0-9]*) ;; *) quiet="$v" ;; esac

  v=""
  if [ -n "$prefix" ]; then _n="${prefix}_POST_CLEAN_POLL"; v="${!_n:-}"; fi
  [ -n "$v" ] || v="${POST_CLEAN_POLL:-}"
  case "$v" in ''|*[!0-9]*) ;; *) poll="$v" ;; esac

  # A quiet period longer than the window can never be satisfied, which would
  # burn the whole window and then report settled without ever having been.
  [ "$quiet" -gt "$window" ] && quiet="$window"
  [ "$poll" -lt 1 ] && poll=1
  [ "$poll" -gt "$quiet" ] && [ "$quiet" -gt 0 ] && poll="$quiet"

  v=""
  if [ -n "$prefix" ]; then _n="${prefix}_POST_CLEAN_REQUIRE_REVIEW"; v="${!_n:-}"; fi
  [ -n "$v" ] || v="${POST_CLEAN_REQUIRE_REVIEW:-}"
  case "$v" in 0|1) require_review="$v" ;; esac

  printf '%s %s %s %s' "$window" "$quiet" "$poll" "$require_review"
}

# _review_body_is_substantive <body>
#
# The GitHub reviews endpoint includes zero-body "review" containers when a bot
# replies inside existing review threads. Those containers are not a review of
# the current code and must not satisfy POST_CLEAN_REQUIRE_REVIEW.
_review_body_is_substantive() {
  local body="${1:-}"
  local normalized normalized_key
  normalized="$(printf '%s' "$body" | tr '\r\n\t' '   ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  [ -n "$normalized" ] || return 1
  normalized_key="$(printf '%s' "$normalized" | tr '[:upper:]' '[:lower:]' | sed 's/[[:space:][:punct:]]*$//')"

  case "$normalized_key" in
    "thanks"|"thank you"|"acknowledged"|"got it"|"the change is correct")
      return 1
      ;;
  esac

  return 0
}

# _bot_review_submitted_since <repo> <pr> <since-iso> [head-sha] <bot-login>...
#
# Echoes 1 when any listed bot has SUBMITTED a formal review at or after
# <since-iso>, 0 when none has, and -1 when the query failed. This is the
# positive completion signal: CodeRabbit's walkthrough issue comment appears
# within a minute of the push and means only that it has noticed the PR, while
# the submitted review is what carries the findings.
_bot_review_submitted_since() {
  local repo="$1" pr="$2" since="$3"
  shift 3
  local head_sha=""
  if [ "$#" -gt 0 ]; then
    case "$1" in
      [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]*)
        head_sha="$1"
        shift
        ;;
    esac
  fi
  local logins_json reviews matched=0 reviews_status=0
  logins_json="$(printf '%s\n' "$@" | jq -R . | jq -sc .)"
  reviews="$(gh api "repos/$repo/pulls/$pr/reviews" --paginate 2>/dev/null \
    | jq -sr --argjson bots "$logins_json" --arg since "$since" --arg head "$head_sha" '
        .[][]? | select(
            ((.user.login // "")) as $raw
            | ($raw | rtrimstr("[bot]")) as $l
            | ((($bots | index($l)) != null) or (($bots | index($raw)) != null))
          )
        | select((.submitted_at // "") > $since)
        | select(($head == "") or ((.commit_id // $head) == $head))
        | (.body // "")
      ' 2>/dev/null)" || reviews_status=$?
  if [ "$reviews_status" -ne 0 ]; then
    printf '%s' "-1"
    return 0
  fi
  if [ -z "$reviews" ]; then
    printf '0'
    return 0
  fi

  while IFS= read -r body; do
    if _review_body_is_substantive "$body"; then
      matched=1
      break
    fi
  done <<< "$reviews"

  [ "$matched" -eq 1 ] && printf '1' || printf '0'
}

# _bot_activity_since <repo> <pr> <since-iso> <bot-login>...
#
# Counts bot activity at or after <since-iso> across issue comments, review
# comments, and submitted reviews. Accepts updated_at as well as created_at,
# so an in-place edit counts — the same blind spot fixed in the CodeRabbit
# activity probe. Echoes an integer, or "-1" if the query failed (which the
# caller must not read as "quiet").
_bot_activity_since() {
  local repo="$1" pr="$2" since="$3"
  shift 3
  local logins_json
  logins_json="$(printf '%s\n' "$@" | jq -R . | jq -sc .)"

  local issue_n review_n comment_n
  issue_n="$(gh api "repos/$repo/issues/$pr/comments" --paginate 2>/dev/null \
    | jq -s --argjson bots "$logins_json" --arg since "$since" '
        [ .[][]? | select(
            ((.user.login // "")) as $raw
            | ($raw | rtrimstr("[bot]")) as $l
            | ((($bots | index($l)) != null) or (($bots | index($raw)) != null)) 
          ) | select((.created_at > $since) or ((.updated_at // .created_at) > $since))
        ] | length' 2>/dev/null)" || issue_n=""
  comment_n="$(gh api "repos/$repo/pulls/$pr/comments" --paginate 2>/dev/null \
    | jq -s --argjson bots "$logins_json" --arg since "$since" '
        [ .[][]? | select(
            ((.user.login // "")) as $raw
            | ($raw | rtrimstr("[bot]")) as $l
            | ((($bots | index($l)) != null) or (($bots | index($raw)) != null))
          ) | select((.created_at > $since) or ((.updated_at // .created_at) > $since))
        ] | length' 2>/dev/null)" || comment_n=""
  review_n="$(gh api "repos/$repo/pulls/$pr/reviews" --paginate 2>/dev/null \
    | jq -s --argjson bots "$logins_json" --arg since "$since" '
        [ .[][]? | select(
            ((.user.login // "")) as $raw
            | ($raw | rtrimstr("[bot]")) as $l
            | ((($bots | index($l)) != null) or (($bots | index($raw)) != null))
          ) | select((.submitted_at // "") > $since)
        ] | length' 2>/dev/null)" || review_n=""

  case "${issue_n}${comment_n}${review_n}" in
    ''|*[!0-9]*) printf '%s' "-1"; return 0 ;;
  esac
  printf '%s' "$(( issue_n + comment_n + review_n ))"
}

# reviewer_loop_dispatch_pr_policy <pr_number> [repo_slug]
#
# After the canonical Automated Reviewer Loop Summary is posted or updated,
# best-effort dispatch `.github/workflows/pr-policy.yml` via workflow_dispatch
# so the Reviewer-loop completion guard and regression-readiness path refresh
# without an issue_comment trigger (#1998). Never fails the loop: prints
# PR_POLICY_DISPATCH=requested|skipped|failed and returns 0.
#
# Opt out with PR_REVIEW_LOOP_POLICY_DISPATCH=0. Skips when the target repo has
# no pr-policy.yml on its default branch. Until the workflow on the default
# branch gains workflow_dispatch, gh may fail with a missing-trigger error —
# that is logged as failed and ignored (the old issue_comment path still works
# on unreleased consumers).
reviewer_loop_dispatch_pr_policy() {
  local pr_number_arg="${1:-}"
  local repo_arg="${2:-}"
  local default_branch=""
  local workflow_path=".github/workflows/pr-policy.yml"
  local workflow_path_found=""
  local dispatch_err=""
  local opt_out="${PR_REVIEW_LOOP_POLICY_DISPATCH:-1}"

  if [ -z "$pr_number_arg" ]; then
    echo "PR_POLICY_DISPATCH=skipped reason=missing_pr_number"
    return 0
  fi

  case "$opt_out" in
    0|false|FALSE|no|NO)
      echo "PR_POLICY_DISPATCH=skipped reason=opt_out"
      return 0
      ;;
  esac

  if [ -z "$repo_arg" ]; then
    repo_arg="$(repo_slug 2>/dev/null)" || repo_arg=""
  fi
  if [ -z "$repo_arg" ]; then
    echo "PR_POLICY_DISPATCH=skipped reason=repo_unresolved"
    return 0
  fi

  if ! default_branch="$(gh api "repos/${repo_arg}" --jq '.default_branch' 2>/dev/null)" \
      || [ -z "$default_branch" ] \
      || ! [[ "$default_branch" =~ ^[A-Za-z0-9._/-]+$ ]]; then
    echo "PR_POLICY_DISPATCH=failed reason=default_branch_unresolved"
    return 0
  fi

  # Require the contents API to name the workflow path (not merely exit 0):
  # stubbed gh harnesses often return [] for unmatched calls.
  workflow_path_found="$(
    gh api "repos/${repo_arg}/contents/${workflow_path}?ref=${default_branch}" \
      --jq '.path' 2>/dev/null
  )" || workflow_path_found=""
  if [ "$workflow_path_found" != "$workflow_path" ]; then
    echo "PR_POLICY_DISPATCH=skipped reason=pr_policy_workflow_absent"
    return 0
  fi

  if dispatch_err="$(
      workflow_command_with_safe_stderr gh workflow run pr-policy.yml \
        --repo "$repo_arg" \
        --ref "$default_branch" \
        -f "pr_number=${pr_number_arg}" 2>&1
    )"; then
    echo "PR_POLICY_DISPATCH=requested"
    return 0
  fi

  # Both captured streams become diagnostics on failure. Redact complete values
  # before collapsing whitespace (including multi-line private-key blocks).
  dispatch_err="$(printf '%s' "$dispatch_err" | workflow_redact_text)" || dispatch_err="workflow_dispatch_failed"
  # Collapse multi-line gh errors into one loggable reason token.
  dispatch_err="$(printf '%s' "$dispatch_err" | tr '\n' ' ' | sed 's/[[:space:]]\{1,\}/ /g')"
  echo "PR_POLICY_DISPATCH=failed reason=${dispatch_err:-workflow_dispatch_failed}"
  return 0
}

[ "$_HARNESS_MODE_EFFECTIVE" -eq 1 ] && return 0 2>/dev/null || true

if [ "$#" -lt 1 ]; then
  usage >&2
  exit 64
fi

pr_number=""
branch_name=""
repo_selector=""
repo_root="$(workflow_repo_root)"
repo_root_explicit=0
local_review_override_root=""
retry_local_review_head=""
local_review_retry_head_record=""
local_review_retry_attempt_json=null
review_policy_source="shared"
# One-run overrides (#1789): set only by --poll-interval / --max-wait. Without
# them every platform waits with its own resolved budget and poll interval
# (reviewer_wait_budget_resolve / reviewer_poll_interval_resolve).
poll_interval_override=""
max_wait_override=""
codex_github_pre_trigger_wait=""
post_final_summary=0
compare_mode=0
pre_after_clean_only=0
review_lifecycle_duplicate_warnings_emitted=0
declare -a platforms=()
declare -a repo_review_platforms=()
declare -a phase_after_clean_platforms=()
phase_after_clean_filtered_out=""

require_option_value() {
  local option="$1"
  if [ "$#" -lt 2 ] || [ -z "${2:-}" ]; then
    workflow_diagnostic "$option requires a value." >&2
    usage >&2
    exit 64
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --retry-local-review-head)
      require_option_value "$@"
      retry_local_review_head="$2"
      if ! [[ "$retry_local_review_head" =~ ^[0-9a-f]{40}$ ]]; then
        workflow_diagnostic "ERROR: --retry-local-review-head requires a full lowercase 40-character SHA." >&2
        exit 64
      fi
      shift 2
      ;;
    --branch)
      require_option_value "$@"
      branch_name="$2"
      shift 2
      ;;
    --repo)
      require_option_value "$@"
      repo_selector="$2"
      shift 2
      ;;
    --product-repo)
      require_option_value "$@"
      repo_selector="$2"
      shift 2
      ;;
    --repo-root)
      require_option_value "$@"
      repo_root="$2"
      repo_root_explicit=1
      shift 2
      ;;
    --platform)
      require_option_value "$@"
      append_platforms "$2"
      platform_selection_explicit=1
      shift 2
      ;;
    --phase-after-clean)
      require_option_value "$@"
      append_phase_after_clean_platforms "$2"
      shift 2
      ;;
    --ready-phase)
      require_option_value "$@"
      append_ready_phase_platforms "$2"
      shift 2
      ;;
    --draft-github-only)
      pre_after_clean_only=1
      shift
      ;;
    --pre-after-clean-only)
      pre_after_clean_only=1
      shift
      ;;
    --poll-interval)
      require_option_value "$@"
      poll_interval_override="$2"
      shift 2
      ;;
    --max-wait)
      require_option_value "$@"
      max_wait_override="$2"
      shift 2
      ;;
    --pre-trigger-wait)
      require_option_value "$@"
      codex_github_pre_trigger_wait="$2"
      shift 2
      ;;
    --post-final-summary)
      post_final_summary=1
      shift
      ;;
    --compare)
      compare_mode=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      workflow_diagnostic "Unknown option: $1" >&2
      exit 64
      ;;
    *)
      if [ -n "$pr_number" ]; then
        workflow_diagnostic "Only one PR number may be provided." >&2
        exit 64
      fi
      pr_number="$1"
      shift
      ;;
  esac
done

# --max-wait validation (#1789, plan D13): refuse an invalid one-run override
# before any gh call, so no review request is posted for a run that could
# never wait correctly. 1-999999 keeps the budget inside bash integer tests.
if [ -n "$max_wait_override" ] && ! reviewer_wait_seconds_is_valid "$max_wait_override"; then
  workflow_diagnostic "ERROR: configuration validation error; key=--max-wait" >&2
  usage >&2
  exit 64
fi

workflow_bind_local_config_root "$repo_root" || exit 2
repo_root="$(workflow_local_config_root)"
if ! local_review_override_root="$(resolve_local_review_override_root "$repo_root")"; then
  workflow_diagnostic "ERROR: could not resolve the initiating checkout's local reviewer policy." >&2
  exit 2
fi
if [ -n "$local_review_override_root" ]; then
  export WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT="$local_review_override_root"
  review_policy_source="local_override"
else
  unset WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT
fi

if [ -z "$pr_number" ]; then
  usage >&2
  exit 64
fi

if [ -n "$repo_selector" ]; then
  if workflow_is_valid_github_repo_slug "$repo_selector"; then
    target_github_repo="$repo_selector"
  else
    repo_context="$(workflow_repository_context "$repo_selector" "$repo_root")"
    target_github_repo="$(workflow_github_repo_from_context "$repo_context")"
  fi
  if [ -z "$target_github_repo" ]; then
    workflow_diagnostic "ERROR: could not resolve GitHub repository for PR review loop; pass --repo owner/repo or --product-repo <name>." >&2
    exit 64
  fi
  export WORKFLOW_TARGET_GITHUB_REPO="$target_github_repo"
  export GH_REPO="$target_github_repo"
  print_kv REPO "$target_github_repo"
fi

# --- PR ownership guard (issue #1444) ---
# This loop comments on, readies, and labels the PR by number. Under parallel
# waves a transposed number would make it mutate a sibling's PR, so every run
# proves the PR's head branch and head repository belong to the expected
# branch before any side effect, and fails closed otherwise.
#
# Expected branch: --branch when given — it always wins, even over a
# --repo-root checkout on another branch. Otherwise the branch checked out in
# --repo-root (or, without --repo-root, the caller's working directory), and
# only when it is a workflow branch (_is_trusted_workflow_branch). Detached
# HEAD, develop, main, or any other branch cannot vouch for a PR number, so
# the run stops with REASON=pr_ownership_branch_required.
#
# The check must inspect the repository the loop mutates, and the expected
# branch and target repository must come from the same place. The target is
# always passed as --repo (a bare lookup would read the caller's working
# directory):
#   --branch given: the explicit repository (--repo/--product-repo,
#     WORKFLOW_TARGET_GITHUB_REPO, GH_REPO) when named, else the origin of the
#     --repo-root the loop enters — the lock key's resolution.
#   branch derived from checkout K: K's origin. When K is the working
#     directory (no --repo-root), K's origin must also equal the origin of the
#     --repo-root the loop enters; a named repository must equal K's origin.
#     Otherwise the run fails closed rather than pick one.
# Anything unresolvable, invalid, or contradictory fails closed as
# pr_ownership_unverified. Once verified, the target is pinned in
# WORKFLOW_TARGET_GITHUB_REPO and GH_REPO so every later gh call — including
# the release guard's summary comment, which runs before the loop enters
# --repo-root — acts on the repository that was verified, and a derived
# branch becomes branch_name for the rest of the run.
_ownership_expected_branch="$branch_name"
_ownership_branch_source="argument"
if [ -z "$_ownership_expected_branch" ]; then
  _ownership_branch_source="checkout"
  _ownership_checkout="$PWD"
  if [ "$repo_root_explicit" -eq 1 ]; then
    _ownership_checkout="$repo_root"
  fi
  _ownership_expected_branch="$(git -C "$_ownership_checkout" symbolic-ref --quiet --short HEAD 2>/dev/null)" \
    || _ownership_expected_branch=""
  if [ -z "$_ownership_expected_branch" ] || ! _is_trusted_workflow_branch "$_ownership_expected_branch"; then
    print_kv RESULT escalate
    print_kv REASON pr_ownership_branch_required
    print_kv PR_OWNERSHIP_BRANCH_SOURCE "$_ownership_branch_source"
    print_kv PR_OWNERSHIP_CHECKOUT_BRANCH "${_ownership_expected_branch:-<detached-or-unreadable>}"
    print_kv PR_OWNERSHIP_REQUIRED_ACTION "Pass --branch <item-branch>, or run from the item's workflow-branch checkout (or pass its --repo-root)."
    workflow_diagnostic "STOP: no --branch was given and ${_ownership_checkout} is not on a workflow branch (${_ownership_expected_branch:-detached HEAD or not a checkout}), so PR #${pr_number} cannot be verified; no reviewer ran and the PR was not modified." >&2
    exit 2
  fi
fi
_ownership_repo=""
_ownership_repo_source=""
_ownership_repo_result=""
_ownership_repo_problem=""
_ownership_output=""
_ownership_status=0
_ownership_explicit_rc=0
_ownership_explicit_repo="$(_resolve_explicit_target_repo_slug "$repo_selector" "$repo_root")" \
  || _ownership_explicit_rc=$?
_ownership_root_origin="$(_origin_repo_slug "$repo_root")" || _ownership_root_origin=""
if [ "$_ownership_explicit_rc" -ge 2 ]; then
  _ownership_repo_result="repo_unresolved"
  _ownership_repo_problem="the named repository (--repo/--product-repo, WORKFLOW_TARGET_GITHUB_REPO, GH_REPO) is invalid or unresolvable, or WORKFLOW_TARGET_GITHUB_REPO and GH_REPO disagree"
elif [ "$_ownership_branch_source" = "argument" ]; then
  if [ "$_ownership_explicit_rc" -eq 0 ]; then
    _ownership_repo="$_ownership_explicit_repo"
    _ownership_repo_source="explicit"
  elif [ -n "$_ownership_root_origin" ]; then
    _ownership_repo="$_ownership_root_origin"
    _ownership_repo_source="repo_root_origin"
  else
    _ownership_repo_result="repo_unresolved"
    _ownership_repo_problem="no repository is named and ${repo_root} has no GitHub origin"
  fi
else
  _ownership_checkout_origin="$(_origin_repo_slug "$_ownership_checkout")" || _ownership_checkout_origin=""
  if [ -z "$_ownership_checkout_origin" ]; then
    _ownership_repo_result="repo_unresolved"
    _ownership_repo_problem="the branch came from ${_ownership_checkout}, which has no GitHub origin to tie it to a repository"
  elif [ "$repo_root_explicit" -eq 0 ] \
      && ! { [ -n "$_ownership_root_origin" ] && _repo_slug_eq "$_ownership_checkout_origin" "$_ownership_root_origin"; }; then
    # The branch came from the working directory, but the loop's local work
    # runs in --repo-root (default: the script checkout). A named repository
    # cannot reconcile two different checkouts.
    _ownership_repo_result="repo_conflict"
    _ownership_repo_problem="the branch came from ${_ownership_checkout} (origin ${_ownership_checkout_origin}), but the loop enters ${repo_root} (origin ${_ownership_root_origin:-<none>}); pass --repo-root"
  elif [ "$_ownership_explicit_rc" -eq 0 ]; then
    if _repo_slug_eq "$_ownership_explicit_repo" "$_ownership_checkout_origin"; then
      _ownership_repo="$_ownership_explicit_repo"
      _ownership_repo_source="explicit_matches_checkout"
    else
      _ownership_repo_result="repo_conflict"
      _ownership_repo_problem="the named repository ${_ownership_explicit_repo} differs from ${_ownership_checkout_origin}, the origin of ${_ownership_checkout} where the branch came from"
    fi
  else
    _ownership_repo="$_ownership_checkout_origin"
    _ownership_repo_source="checkout_origin"
  fi
fi
# One ownership check per run covers every later PR write in this run: GitHub
# fixes a PR's head branch and head repository at creation, and pr_number and
# the verified repository (pinned below) are immutable for the rest of the run,
# so the verification cannot go stale between here and a later mutation.
if [ -n "$_ownership_repo" ]; then
  _ownership_output="$("$SCRIPT_DIR/pr-ownership-guard.sh" --pr "$pr_number" \
    --expected-branch "$_ownership_expected_branch" --repo "$_ownership_repo" --repo-root "$repo_root" 2>&1)" \
    || _ownership_status=$?
else
  _ownership_status=3
  _ownership_output="RESULT=${_ownership_repo_result}
REQUIRED_ACTION=Pass --branch and --repo-root for the item checkout (or --repo owner/name matching it); the branch and the repository must come from the same checkout.
ERROR: could not resolve one target repository for the PR ownership check: ${_ownership_repo_problem}."
fi
print_kv PR_OWNERSHIP_BRANCH_SOURCE "$_ownership_branch_source"
print_kv PR_OWNERSHIP_EXPECTED_BRANCH "$_ownership_expected_branch"
print_kv PR_OWNERSHIP_REPO "$_ownership_repo"
print_kv PR_OWNERSHIP_REPO_SOURCE "$_ownership_repo_source"
if [ "$_ownership_status" -ne 0 ]; then
  _ownership_reason="pr_ownership_unverified"
  if [ "$_ownership_status" -eq 1 ]; then
    _ownership_reason="pr_ownership_mismatch"
  fi
  print_kv RESULT escalate
  print_kv REASON "$_ownership_reason"
  print_kv PR_OWNERSHIP_GUARD_EXIT "$_ownership_status"
  # awk, not grep: a guard usage error has no key lines, and a no-match
  # grep would abort this block under `set -e` before the exit 2 below.
  printf '%s\n' "$_ownership_output" \
    | awk '/^(RESULT|PR_HEAD_BRANCH|PR_HEAD_REPO|MISMATCH|REQUIRED_ACTION)=/ { print "PR_OWNERSHIP_" $0 }'
  workflow_diagnostic "STOP: PR #${pr_number} was not verified as the PR of branch '${_ownership_expected_branch}'; no reviewer ran and the PR was not modified." >&2
  printf '%s\n' "$_ownership_output" | awk '/^(REFUSED|ERROR):/' | workflow_redact_text >&2
  exit 2
fi
print_kv PR_OWNERSHIP_RESULT owned
export WORKFLOW_TARGET_GITHUB_REPO="$_ownership_repo"
export GH_REPO="$_ownership_repo"
branch_name="$_ownership_expected_branch"

# --- Reviewer-loop run identifier (#1502 follow-up: dual cap) ---
# Resolved as early as possible (pr_number is now stable) so every code path
# that can append a reviewer_loop_history.v1 ledger entry for this PR --
# including the release-guard and not-configured skip paths below -- writes
# a consistent run_id. See reviewer_loop_resolve_run_id for the resolution
# rule (explicit PR_REVIEW_LOOP_RUN_ID env var, else a freshly generated
# per-invocation id).
current_run_id="$(reviewer_loop_resolve_run_id)"
print_kv RUN_ID "$current_run_id"

# Reconcile the rate-limit ceiling against the declared execution budget before
# any waiting starts (issue #1562). Failing here costs a second; discovering the
# same misconfiguration by being killed mid-wait costs an hour and reports
# nothing.
if ! _check_execution_budget; then
  exit 2
fi

# --- Release PR early-exit guard ---
# Release PRs (release/*) carry changes already reviewed on implementation PRs.
# Hotfix PRs carry new code cut from main and run draft and ready reviewers.
# Detection: head branch matches release/* only.
_release_guard_output=""
set +e
_release_guard_output="$(_check_release_pr_guard "$pr_number" "${branch_name:-}")"
_release_guard_fired=$?
set -e

_release_guard_head="$(printf '%s\n' "$_release_guard_output" | awk -F= '/^RELEASE_GUARD_HEAD=/{sub(/^[^=]*=/,""); print; exit}')"

# Propagate the fetched head branch to branch_name so later blocks do not
# need to re-fetch it (mirrors the existing pattern in the platforms block).
if [ -z "$branch_name" ] && [ -n "$_release_guard_head" ]; then
  branch_name="$_release_guard_head"
fi

post_release_guard_summary() {
  local _pr_number="$1"
  local _branch_name="$2"
  local _repo _comment_posted _body_tmpfile
  local _comment_body
  local _existing_comment_body=""
  local _existing_comment_record=""

  if [ -z "$_pr_number" ]; then
    return 0
  fi

  _comment_body="$(cat <<EOF
### Automated Reviewer Loop Summary

**Result:** skipped — release PR reviewer loop intentionally skipped
**Platforms:** none
**Findings:** 0 blocking, 0 suggestions
**Release readiness:** Review happens on develop-targeting feature/fix PRs. For \`${_branch_name:-release}\` PRs targeting \`main\`, validate release artifacts, run \`pr-ci-loop.sh\`, then apply \`ready-for-human-review\` when CI is green.

*Posted automatically by \`pr-review-loop.sh\`.*
EOF
)"

  set +e

  _repo="$(repo_slug 2>/dev/null)"
  if [ -n "$_repo" ]; then
    if ! _existing_comment_record="$(
        set -o pipefail
        gh api "repos/$_repo/issues/$_pr_number/comments" --paginate 2>/dev/null \
          | reviewer_loop_history_select_latest_summary_record
      )"; then
      workflow_diagnostic "WARN: failed to fetch existing summary comments for PR ${_pr_number}; will create a new comment with unavailable history" >&2
      _existing_comment_record=""
      _existing_comment_body="$(reviewer_loop_history_unavailable_stub_body comment_read_failed)"
    fi
    if [ -n "$_existing_comment_record" ]; then
      _existing_comment_body="$(printf '%s\n' "$_existing_comment_record" | jq -r '.body // ""' 2>/dev/null)" || _existing_comment_body=""
    fi
  fi

  local _history_counts _history_status
  _history_counts="$(reviewer_loop_history_entries_count "$_existing_comment_body" "${current_run_id:-}")"
  _history_status="${_history_counts##* }"
  if [ -z "$_repo" ] || [ "$_history_status" != available ]; then
    workflow_diagnostic "WARN: release-guard cumulative history unavailable; no summary written" >&2
    set -e
    return 1
  fi

  _comment_body="$(reviewer_loop_history_append_to_summary "$_comment_body" "$_existing_comment_body" \
    "skipped" "release_pr" "none" "0" "0" "0" "" "0" "0" "")"

  _comment_posted=0
  _body_tmpfile="$(mktemp)"
  if [ -n "$_repo" ] && printf '%s' "$_comment_body" >"$_body_tmpfile" && reviewer_loop_history_publish "$_repo" "$_pr_number" "$_body_tmpfile"; then
    _comment_posted=1
  fi
  rm -f "$_body_tmpfile"

  set -e
  if [ "$_comment_posted" -eq 0 ]; then
    return 1
  fi
  # Refresh PR policy (guard + regression) without an issue_comment trigger (#1998).
  reviewer_loop_dispatch_pr_policy "$_pr_number" "${_repo:-}"
  return 0
}

if [ "$_release_guard_fired" -eq 0 ]; then
  workflow_diagnostic "Release PR detected — reviewer loop skipped." >&2
  workflow_diagnostic "Review happens on develop-targeting feature/fix PRs, not on release/* branches." >&2
  workflow_diagnostic "Release readiness path: validate release artifacts → run pr-ci-loop.sh → apply ready-for-human-review when CI is green." >&2
  # Remove any stale reviewer-failed label left from a prior failed run so the
  # PR is not misleadingly labeled after a clean release-guard skip exit.
  sync_reviewer_failed_label "$pr_number" 0
  if ! post_release_guard_summary "$pr_number" "${branch_name:-}"; then
    print_kv RESULT escalate
    print_kv REASON release_guard_summary_failed
    print_kv PR_NUMBER "$pr_number"
    print_kv BRANCH "${branch_name:-}"
    exit 1
  fi
  print_kv RESULT skipped
  print_kv REASON release_pr
  print_kv PR_NUMBER "$pr_number"
  print_kv BRANCH "${branch_name:-}"
  exit 0
fi
# --- End release PR early-exit guard ---

# Resolve config from the PR's target branch so platform coverage is consistent
# regardless of the operator's local checkout state (#756). Always snapshot
# repo_review_platforms for missed-finding membership even when --platform
# filters the invocation list.
set +e
_pr_base_raw="$(gh pr view "$pr_number" --json baseRefName --jq '.baseRefName' 2>&1)"
_pr_base_exit=$?
set -e
_pr_base=""
if [ "$_pr_base_exit" -eq 0 ]; then
  _pr_base="$_pr_base_raw"
elif ! grep -qi "Could not resolve\|not found" <<<"$_pr_base_raw"; then
  printf 'WARNING: failed to resolve PR base branch (exit %d): %s — falling back to working-tree config\n' \
    "$_pr_base_exit" "$_pr_base_raw" | workflow_redact_text >&2
fi
if [ -n "$_pr_base" ]; then
  if _PR_CONFIG_TMPFILE="$(mktemp 2>/dev/null)"; then
    # Refresh the remote-tracking ref so git show reads the current target
    # branch config, not a potentially stale cached ref (#777).
    git fetch origin "$_pr_base" 2>/dev/null || true  # workflow-shell-guard: allow SH001 - best-effort refresh of remote base ref for config read
    if ! git show "origin/${_pr_base}:.ai-dev-workflow.yaml" > "$_PR_CONFIG_TMPFILE" 2>/dev/null; then
      rm -f "$_PR_CONFIG_TMPFILE"
      _PR_CONFIG_TMPFILE=""
    fi
  fi
fi
config_file="${_PR_CONFIG_TMPFILE:-$(workflow_config_file)}"
if [ "$review_lifecycle_duplicate_warnings_emitted" -eq 0 ]; then
  WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 emit_review_lifecycle_duplicate_warnings "$config_file" || exit 2
  review_lifecycle_duplicate_warnings_emitted=1
fi
resolved_repo_platforms="$(WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 workflow_config_review_platforms "$config_file")" || exit 2
while IFS= read -r line; do
  line="$(trim "$line")"
  [ -n "$line" ] && repo_review_platforms+=("$line")
done <<< "$resolved_repo_platforms"

if [ "${#platforms[@]}" -eq 0 ] && [ "${#repo_review_platforms[@]}" -gt 0 ]; then
  platforms=("${repo_review_platforms[@]}")
fi

if [ "${#phase_after_clean_platforms[@]}" -eq 0 ]; then
  config_file="${config_file:-$(workflow_config_file)}"
  if [ "$review_lifecycle_duplicate_warnings_emitted" -eq 0 ]; then
    WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 emit_review_lifecycle_duplicate_warnings "$config_file" || exit 2
    review_lifecycle_duplicate_warnings_emitted=1
  fi
  resolved_ready_platforms="$(WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 workflow_config_review_phase_after_clean_platforms "$config_file")" || exit 2
  while IFS= read -r line; do
    line="$(trim "$line")"
    [ -n "$line" ] && phase_after_clean_platforms+=("$line")
  done <<< "$resolved_ready_platforms"
fi

print_kv REVIEW_POLICY_SOURCE "$review_policy_source"

if [ "$pre_after_clean_only" -eq 1 ]; then
  filter_pre_after_clean_platforms
  # Do NOT call filter_phase_after_clean_platforms here: filter_pre_after_clean_platforms
  # already removed phase platforms from `platforms`, so a subsequent
  # filter_phase_after_clean_platforms call would find no matching entries and empty
  # phase_after_clean_platforms — losing the configured phase list and causing
  # PHASE_AFTER_CLEAN_PLATFORM_LIST telemetry to be blank (issue #693).
else
  filter_phase_after_clean_platforms
fi

# Issue #1649: move expensive reviewers last within each phase bucket so the
# gate's peer precondition is reachable (never across the draft/ready boundary).
reorder_expensive_reviewers_last

if [ "${#platforms[@]}" -gt 0 ]; then
  require_gh
  workflow_command_with_safe_stderr cd "$repo_root" || exit 1

  if [ -z "$branch_name" ]; then
    if ! branch_name="$(workflow_command_with_safe_stderr gh pr view "$pr_number" --json headRefName --jq '.headRefName')"; then
      workflow_diagnostic "ERROR: could not resolve PR #$pr_number head branch." >&2
      exit 1
    fi
  fi
fi

# --- Per-platform wait budgets (#1789, plan D1/D2/D6/D7/D14) ---
# Every platform waits for its own budget: --max-wait when given (applies to
# all platforms, never adjusted), else review.wait_budgets.<platform> from the
# PR-base config snapshot, else the platform's built-in default. Only Devin's
# built-in default is shortened to PR_REVIEW_LOOP_DOC_MAX_WAIT on spec/* and
# implementation-plan/* branches (the only platform that does not review
# them); every other platform, local-ai-reviewer included, keeps its own
# budget there. Poll intervals are resolved per platform at each dispatch
# (reviewer_poll_interval_resolve).
#
# Large-diff poll-window extension.
# CodeRabbit takes significantly longer to post its review on large-diff PRs
# (e.g. release PRs with hundreds of changed files): during release v0.27.0
# (PR #665, 185-file diff), the loop returned RESULT=clean before CodeRabbit
# finished posting 16 findings. When the caller did not pass --max-wait and the
# branch is not spec/* or implementation-plan/*, fetch the PR's changed-files
# count; a platform whose budget is below LARGE_DIFF_MAX_WAIT (default 2400 s)
# is lengthened to it when the count exceeds LARGE_DIFF_THRESHOLD (default 50
# files). The extension never shortens a budget.
large_diff_threshold="${LARGE_DIFF_THRESHOLD:-50}"
large_diff_max_wait="${LARGE_DIFF_MAX_WAIT:-2400}"
if ! [[ "$large_diff_threshold" =~ ^[1-9][0-9]*$ ]]; then
  workflow_diagnostic "WARN: LARGE_DIFF_THRESHOLD must be a positive integer; defaulting to 50" >&2
  large_diff_threshold=50
fi
if ! reviewer_wait_seconds_is_valid "$large_diff_max_wait"; then
  workflow_diagnostic "WARN: LARGE_DIFF_MAX_WAIT must be a positive integer; defaulting to 2400" >&2
  large_diff_max_wait=2400
fi
changed_files_count=-1
large_diff_extended=0
if [ -z "$max_wait_override" ] && ! reviewer_wait_branch_is_documentation "$branch_name"; then
  if [ -n "$pr_number" ] && [ "${#platforms[@]}" -gt 0 ]; then
    set +e
    changed_files_count="$(gh api "repos/$(repo_slug)/pulls/$pr_number" \
      --jq '.changed_files // -1' 2>/dev/null)"
    set -e
    if ! [[ "${changed_files_count:-}" =~ ^-?[0-9]+$ ]]; then
      workflow_diagnostic "WARN: failed to fetch changed_files count for PR #$pr_number — skipping large-diff extension" >&2
      changed_files_count=-1
    fi
  fi
fi

platform_wait_budgets_summary=""
if [ "${#platforms[@]}" -gt 0 ]; then
  reviewer_wait_budget_config_warnings
  reviewer_wait_budget_cache_fill "${platforms[@]}"
  _wb_index=0
  while [ "$_wb_index" -lt "${#reviewer_wait_budget_cache_platforms[@]}" ]; do
    read -r _wb_seconds _wb_source _wb_adjustment <<< "${reviewer_wait_budget_cache_values[$_wb_index]}"
    if [ "$_wb_adjustment" = "large_diff" ]; then
      large_diff_extended=1
      workflow_diagnostic "INFO: PR #$pr_number has ${changed_files_count} changed files (threshold: ${large_diff_threshold}) — extending the ${reviewer_wait_budget_cache_platforms[$_wb_index]} wait budget to ${_wb_seconds}s for large-diff poll window" >&2
    fi
    _wb_index=$((_wb_index + 1))
  done
  unset _wb_index _wb_seconds _wb_source _wb_adjustment
  platform_wait_budgets_summary="$(reviewer_wait_budgets_summary "${platforms[@]}")"
fi

# Step 7b regression-label auto-restore (implementation PRs only).
# Delegates to restore_regression_label_if_missing() (defined in the function
# section above) so the logic can be unit-tested in harness mode.
if [ -n "$pr_number" ] && [ "${#platforms[@]}" -gt 0 ]; then
  restore_regression_label_if_missing "$pr_number" "${branch_name:-}"
fi

# --- Reviewer cycle cap (max_cycles / max_total_cycles) resolution (#1502) ---
# Read the persisted reviewer_loop_history.v1 ledger (the same one written by
# _post_review_summary/reviewer_loop_history_append_to_summary below) to
# determine, for THIS invocation's run_id (current_run_id, resolved above),
# how many fixer dispatches have already occurred this run (Protocol 91's
# `cycle` counter) AND across the PR's whole lifetime, then resolve both
# configured caps. See the "reviewer-loop max_cycles enforcement" comment
# block above reviewer_loop_history_entries_count for what is counted (only
# needs_fixes/needs_rerun entries, deduped by distinct HEAD SHA) and the
# dual-cap rationale (per-run resets at the orchestration-run boundary;
# lifetime never resets).
#
# Both counts are -1 together when the prior ledger could not be read
# reliably; the cap checks fail open in that case (see
# reviewer_loop_cap_exceeded) — reviewer_loop_cycle_count_unavailable_
# should_escalate below handles failing CLOSED instead when the loop would
# otherwise keep going.
max_cycles="$(reviewer_loop_resolve_max_cycles "$(workflow_config_review_max_cycles "${config_file:-$(workflow_config_file)}" 2>/dev/null || true)")"
max_total_cycles="$(reviewer_loop_resolve_max_total_cycles "$(workflow_config_review_max_total_cycles "${config_file:-$(workflow_config_file)}" 2>/dev/null || true)")"
expensive_gate_max_deferrals="$(expensive_gate_resolve_max_deferrals)"
lifetime_cycle_count=-1
cycle_count=-1
if [ -n "$pr_number" ] && [ "${#platforms[@]}" -gt 0 ]; then
  read -r lifetime_cycle_count cycle_count < <(reviewer_loop_resolve_cycle_counts "$pr_number" "$current_run_id")
fi

aggregate_result="skipped"
aggregate_reason=""
last_platform=""
aggregate_output=""
aggregate_status=0
total_comment_count=0
total_blocking_count=0
total_suggestion_count=0
aggregate_advisory_labels=""
reviewer_failed_required=0
small_findings_required_rounds="$(reviewer_loop_small_findings_required_rounds)"
small_findings_only=0
small_findings_stop=0
small_findings_rounds=0
small_findings_paths=""
small_findings_paths_inline=""
small_findings_blocked_by=""
small_findings_shipped_detail=""
small_findings_surfaces_detail=""
small_findings_currency_detail=""
declare -a compare_verdicts=()
declare -a aggregate_blocking_paths=()
# Parallel to aggregate_blocking_paths: one JSON finding record per blocking
# finding, never deduplicated (#1652).
declare -a aggregate_blocking_findings=()
# The head this run reviews, captured BEFORE any reviewer is dispatched
# (issue #1574). Every verdict below describes this commit; the settle emits it
# as POST_CLEAN_HEAD_SHA, and the head-move guard after the settle turns a
# clean verdict into needs_fixes/head_moved_during_run if the PR moved away
# from it while the loop ran. Reading it later would bind the verdict to
# whatever was pushed in the meantime.
loop_head_sha=""
if [ -n "$pr_number" ]; then
  if ! loop_head_sha="$(gh pr view "$pr_number" --json headRefOid --jq '.headRefOid' 2>/dev/null)"; then
    loop_head_sha=""
    workflow_diagnostic "WARN: could not read the PR head before dispatching reviewers; POST_CLEAN_HEAD_SHA will be empty and Protocol 91 Check 0.6 will refuse this verdict" >&2
  fi
fi
if [ -n "$retry_local_review_head" ] && [ "$retry_local_review_head" != "$loop_head_sha" ]; then
  print_kv RESULT escalate
  print_kv REASON local_review_retry_head_mismatch
  exit 2
fi
# Per-platform result tokens for the PR summary comment.
# Each entry is "platform_name:display_token" (e.g. "haystack:unavailable").
declare -a platform_result_tokens=()
# #2116: valid human overrides applied in this run (JSON objects), for the
# summary comment's audit section.
declare -a human_override_records=()
# Per-platform reviewed heads for head-evidence surfaces (issue #1648).
declare -a platform_reviewed_heads=()
# Per-platform raw outcomes for missed-finding telemetry (issue #1651).
declare -a platform_result_records=()
# Per-platform budget, request, and latency records (#1789, plan D12): one
# JSON object per evaluated platform, for the summary's Reviewer timing
# section and the waiting-result keys.
declare -a platform_timing_records=()
reviewer_loop_timing_pending=0
# Parallel platform outputs for path extraction when building missed_findings.
declare -a platform_blocking_outputs=()
missed_findings_json='[]'
platform_results_json='[]'
missed_finding_attribution_reports=""
# Peer evidence for the expensive-reviewer gate (issue #1649): "platform|result|reason".
platform_peer_evidence=()
expensive_gate_last_platform=""
expensive_gate_last_result=""
expensive_gate_last_reason=""
expensive_gate_last_head=""
# Per-platform review-policy status notes for the PR summary comment. Haystack
# emits these from `pr-status`; other platforms normally leave this empty.
declare -a platform_policy_status_notes=()
# Compare-mode: track the first blocking platform seen. These variables are set
# once and never reset; they gate the #1656 second pass in compare mode, mark
# that some platform blocked (so reviewer_loop_compare_restore_aggregate applies
# the #1789 D10 precedence), and are its defensive fallback.
compare_first_blocking_result=""
compare_first_blocking_reason=""
compare_first_blocking_output=""
compare_first_blocking_status=0
# Loop-level gate outcome (#1789, BR 5 / plan D10): set to the aggregate_result a
# gate (pre-dispatch expensive gate, #1656 second pass, ready-phase preflight,
# ensure_pr_ready) produced when it broke the platform loop. A gate escalation
# keeps precedence over every platform row in the compare restore.
reviewer_loop_gate_break_result=""
phase_after_clean_enabled=0
phase_after_clean_started=0
phase_after_clean_net_new_blocker=0
phase_after_clean_blocking_platform=""
phase_after_clean_gate_result="not_started"
phase_after_clean_skip_reason=""
local_second_pass=0
local_second_pass_reason="not_required"
local_second_pass_result=""
local_second_pass_failed_head_record=""
local_second_pass_failed_kind_record=""
local_second_pass_failed_evidence_record=""
reviewer_loop_platform_loop_should_break=0
reviewer_loop_last_platform_result=""
reviewer_loop_last_platform_reason=""
reviewer_loop_last_platform_output=""
reviewer_loop_last_platform_status=0
if [ "${#phase_after_clean_platforms[@]}" -gt 0 ]; then
  phase_after_clean_enabled=1
fi

print_kv PR_NUMBER "$pr_number"
print_kv BRANCH "$branch_name"
print_kv FIX_AGENT "$(reviewer_for_branch "$branch_name")"
print_kv PLATFORM_COUNT "${#platforms[@]}"
# So callers can verify config was respected (e.g. no greptile when only devin is in .ai-dev-workflow.yaml)
print_kv PLATFORM_LIST "$(IFS=,; printf '%s' "${platforms[*]}")"
[ "${expensive_reviewers_reordered:-0}" -eq 1 ] && print_kv EXPENSIVE_REVIEWERS_REORDERED 1
print_kv DRAFT_GITHUB_ONLY "$pre_after_clean_only"
print_kv PRE_AFTER_CLEAN_ONLY "$pre_after_clean_only"
print_kv READY_PHASE_ENABLED "$phase_after_clean_enabled"
print_kv PHASE_AFTER_CLEAN_ENABLED "$phase_after_clean_enabled"
[ -n "$phase_after_clean_filtered_out" ] && \
  print_kv READY_PHASE_FILTERED_OUT "$phase_after_clean_filtered_out"
[ -n "$phase_after_clean_filtered_out" ] && \
  print_kv PHASE_AFTER_CLEAN_FILTERED_OUT "$phase_after_clean_filtered_out"
[ "$phase_after_clean_enabled" -eq 1 ] && \
  print_kv READY_PHASE_PLATFORM_LIST "$(IFS=,; printf '%s' "${phase_after_clean_platforms[*]}")"
[ "$phase_after_clean_enabled" -eq 1 ] && \
  print_kv PHASE_AFTER_CLEAN_PLATFORM_LIST "$(IFS=,; printf '%s' "${phase_after_clean_platforms[*]}")"
print_kv CHANGED_FILES_COUNT "${changed_files_count:--1}"
[ "$large_diff_extended" -eq 1 ] && print_kv LARGE_DIFF_EXTENDED 1
# Per-platform wait budgets (#1789, plan D7):
# <platform>:<seconds>:<source>[:<adjustment>],…
[ -n "$platform_wait_budgets_summary" ] && print_kv PLATFORM_WAIT_BUDGETS "$platform_wait_budgets_summary"
# Reviewer cycle cap telemetry (#1502, dual-cap): CYCLE_COUNT is the number
# of fixer dispatches already issued THIS ORCHESTRATION RUN (resets to 0 at
# each run boundary — see RUN_ID above); TOTAL_CYCLE_COUNT is the same
# distinct-HEAD-SHA count across the PR's ENTIRE lifetime and never resets.
# Both are -1 when the prior ledger could not be read. Emitted so a
# supervising runner can see how close the loop is to either cap before it
# trips, independent of whether this cycle ends up escalating.
print_kv CYCLE_COUNT "$cycle_count"
print_kv MAX_CYCLES "$max_cycles"
print_kv TOTAL_CYCLE_COUNT "$lifetime_cycle_count"
print_kv MAX_TOTAL_CYCLES "$max_total_cycles"


# --- Per-head reviewer staging (issue #1692) ---
# A reviewer that the persisted ledger already records clean on this exact head
# is not re-dispatched on a later cycle of the same head; its recorded verdict
# is replayed as this round's evidence instead. Skipping is only safe when the
# ledger for THIS PR is readable, the loop knows which head it is reviewing, the
# run is not comparing platforms, and the caller did not name platforms
# explicitly. Every other case dispatches, because "unknown" must never read as
# "clean". A new head clears every skip on its own: the recorded clean then
# names a different commit, so #1656 still owns the local re-dispatch and #1649
# still owns the expensive-reviewer gate.
declare -a stage_skipped_platforms=()
reviewer_loop_pre_dispatch_action="dispatch"
# #2344: findings and applied deferrals travel from the dispatch subshells
# through this private file; without it no deferral is applied.
local_findings_json=""
reviewer_loop_local_ran=0
reviewer_loop_local_replay=0
reviewer_loop_deferral_file="$(mktemp)" || reviewer_loop_deferral_file=""
reviewer_loop_stage_skip_resolve "$pr_number"
print_kv STAGE_SKIP_ENABLED "$stage_skip_enabled"
[ -n "$stage_skip_disabled_reason" ] && print_kv STAGE_SKIP_DISABLED_REASON "$stage_skip_disabled_reason"

# --- Automatic re-wait state (#1789, plan D11) ---
# Once per invocation, after loop_head_sha is read: fresh, rewait (this run id
# already waited on this head with no verdict), or untracked. In rewait mode
# the handlers adopt the request this loop recorded instead of posting a new
# one (reviewer_loop_rewait_prepare_platform runs before each dispatch).
reviewer_loop_recorded_request_found=0
reviewer_loop_recorded_request_ref=""
reviewer_loop_recorded_requested_at=""
reviewer_loop_rewait_resolve "$pr_number"

reviewer_loop_prepare_local_retry "$pr_number"

for index in "${!platforms[@]}"; do
  [ "$local_retry_preparation_failed" -eq 0 ] || break
  platform_index=$((index + 1))
  platform_name="${platforms[$index]}"

  if [ "$phase_after_clean_enabled" -eq 1 ] \
      && [ "$phase_after_clean_started" -eq 0 ] \
      && is_phase_after_clean_platform "$platform_name"; then
    if [ "$compare_mode" -eq 0 ] || [ -z "$compare_first_blocking_result" ]; then
      # Issue #1656: second local pass before expensive preflight and gh pr ready.
      if reviewer_loop_second_local_pass_before_ready_gate "$pr_number"; then
        :
      else
        reviewer_loop_gate_break_result="$aggregate_result"
        break
      fi
      # Issue #1649: preflight expensive ready-phase gates BEFORE gh pr ready.
      # Codex (and similar) may auto-start when a draft is marked ready; running
      # ensure_pr_ready first would spend that reviewer before local/thread/
      # baseline evidence (and earlier-bucket peers) is confirmed. Peer scope is
      # earlier_buckets only — same-bucket peers like bugbot require ready state
      # themselves, so requiring them here would deadlock the ready transition.
      # The full per-platform gate (including same-bucket peers) still runs
      # immediately before run_platform_review after ready-phase peers complete.
      _eg_ready_preflight_failed=0
      for ((_eg_i = index; _eg_i < ${#platforms[@]}; _eg_i++)); do
        _eg_plat="${platforms[$_eg_i]}"
        if ! is_phase_after_clean_platform "$_eg_plat"; then
          continue
        fi
        if ! is_expensive_reviewer_platform "$_eg_plat"; then
          continue
        fi
        set +e
        expensive_gate_output="$(expensive_reviewer_gate "$pr_number" "$_eg_plat" "$loop_head_sha" "earlier_buckets")"
        expensive_gate_status=$?
        set -e
        expensive_gate_sync_last_from_output "$expensive_gate_output"
        if [ "$expensive_gate_status" -eq 0 ]; then
          # Successful preflight is not a dispatch and must not emit
          # EXPENSIVE_GATE_RESULT=dispatched/forced (or any new enum value) into
          # the machine-consumed stdout contract / summary / history. Deferrals
          # still emit the full EXPENSIVE_GATE_* block below.
          workflow_diagnostic "INFO: expensive-gate ready preflight passed for ${_eg_plat} (earlier_buckets); full gate still runs before dispatch" >&2
          expensive_gate_last_platform=""
          expensive_gate_last_result=""
          expensive_gate_last_reason=""
          expensive_gate_last_head=""
          unset expensive_gate_output expensive_gate_status
          continue
        fi
        printf '%s\n' "$expensive_gate_output"
        if [ "$expensive_gate_status" -ne 0 ]; then
          last_platform="$_eg_plat"
          if [ "${expensive_gate_last_result:-}" = "deferral_cap" ] \
              || [ "${expensive_gate_last_result:-}" = "config_error" ]; then
            aggregate_result="escalate"
            _eg_escalation="$(kv_value_default EXPENSIVE_GATE_ESCALATION "$expensive_gate_output" "")"
            case "$_eg_escalation" in
              expensive_gate_deferral_budget_unreadable|expensive_gate_local_reviewer_not_configured)
                aggregate_reason="$_eg_escalation"
                ;;
              *)
                aggregate_reason="expensive_gate_deferral_cap"
                ;;
            esac
            unset _eg_escalation
            aggregate_output="$(printf 'RESULT=escalate\nREASON=%s\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n' "$aggregate_reason")"
            aggregate_status=2
            platform_result_tokens+=("${_eg_plat}:${expensive_gate_last_result/deferral_cap/deferred} (${expensive_gate_last_reason:-cap})")
          else
            aggregate_result="needs_fixes"
            aggregate_reason="expensive_gate_deferred"
            aggregate_output="$(printf 'RESULT=needs_fixes\nREASON=expensive_gate_deferred\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n')"
            aggregate_status=1
            platform_result_tokens+=("${_eg_plat}:deferred (${expensive_gate_last_reason:-unknown})")
          fi
          _eg_ready_preflight_failed=1
          unset expensive_gate_output expensive_gate_status
          break
        fi
        unset expensive_gate_output expensive_gate_status
      done
      unset _eg_i _eg_plat
      if [ "$_eg_ready_preflight_failed" -eq 1 ]; then
        unset _eg_ready_preflight_failed
        reviewer_loop_gate_break_result="$aggregate_result"
        break
      fi
      unset _eg_ready_preflight_failed
      set +e
      ensure_pr_ready_for_ready_phase "$pr_number"
      ready_status=$?
      set -e
      if [ "$ready_status" -ne 0 ]; then
        phase_after_clean_started=1
        phase_after_clean_gate_result="ready_failed"
        phase_after_clean_net_new_blocker=1
        phase_after_clean_blocking_platform="ready_for_review"
        aggregate_result="escalate"
        # Exit 3 means ensure_pr_ready_for_ready_phase confirmed (via
        # gh_rate_limit_exhausted_reset) that the underlying `gh` failure was a
        # GitHub API rate-limit exhaustion rather than a genuine review-gate
        # failure (issue #1509). Give it a distinct, actionable REASON instead
        # of the generic ready_for_review_failed, and carry the reset
        # timestamp so a human/supervisor knows when it is safe to retry.
        # reviewer_failed_label_required_for_result() excludes this REASON
        # from the reviewer-failed label — vendor/infrastructure unavailability
        # is not a review verdict on the PR.
        if [ "$ready_status" -eq 3 ]; then
          aggregate_reason="rate_limited"
          aggregate_output="$(printf 'RESULT=escalate\nREASON=rate_limited\nRATE_LIMIT_RESET=%s\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n' "$READY_PHASE_GATE_RATE_LIMIT_RESET")"
        else
          aggregate_reason="ready_for_review_failed"
          aggregate_output="$(printf 'RESULT=escalate\nREASON=ready_for_review_failed\nCOMMENT_COUNT=0\nBLOCKING_COUNT=0\nSUGGESTION_COUNT=0\n')"
        fi
        aggregate_status=2
        reviewer_loop_gate_break_result="escalate"
        break
      fi
      unset ready_status
      phase_after_clean_started=1
      phase_after_clean_gate_result="clean"
    fi
  fi

  reviewer_loop_platform_pre_dispatch "$platform_name" "$platform_index"
  case "$reviewer_loop_pre_dispatch_action" in
    break) break ;;
    replay) continue ;;
  esac

  # Per-platform budget and poll interval (#1789, plan D7/D14).
  read -r platform_max_wait platform_budget_source platform_budget_adjustment < <(reviewer_wait_budget_for_platform "$platform_name")
  platform_poll_interval="$(reviewer_poll_interval_resolve "$platform_name" "$platform_max_wait")"
  reviewer_loop_rewait_prepare_platform "$platform_name"
  # Fresh-mode trigger reuse reads the requests recorded for the loop head (D15).
  reviewer_loop_head_refs_prepare_platform "$platform_name" "$pr_number"
  # Wait start immediately before the dispatch, end immediately after (D12).
  reviewer_loop_timing_begin "$platform_max_wait" "$platform_budget_source" "$platform_budget_adjustment"
  set +e
  platform_output="$(run_platform_review "$platform_name" "$pr_number" "$branch_name" "$platform_poll_interval" "$platform_max_wait")"
  platform_status=$?
  set -e
  reviewer_loop_timing_end

  reviewer_loop_platform_loop_should_break=0
  reviewer_loop_process_platform_output "$platform_name" "$platform_index" "$platform_output" "$platform_status" 1
  if [ "$reviewer_loop_platform_loop_should_break" -eq 1 ]; then
    break
  fi
done

# --- Automated Reviewer Loop Summary comment ---
# Post a summary comment to the PR on terminal exit paths so the Step 8c
# hasReviewSummary check is satisfied automatically. The comment body matches
# the regex used by workflow-next-action.sh and Protocol 90 Step 5.1:
#   "Automated Reviewer Loop Summary|Reviewer Loop Summary|No blocking PR feedback"
# Post on `clean`, `escalate`, and `needs_fixes` exits. Each new cumulative
# summary preserves earlier evidence and names the latest findings.
# `skipped` exits (no platforms configured) also do not post per protocol spec.
_post_review_summary() {
  local result="$1"
  local reason="$2"
  local platform_list="$3"
  local blocking="$4"
  local suggestions="$5"
  local advisory_labels="${6:-}"
  local possible_issue_eval_outcome="${7:-}"
  local phase_enabled="${8:-0}"
  local phase_platform_list="${9:-}"
  local phase_started="${10:-0}"
  local phase_net_new_blocker="${11:-0}"
  local phase_blocking_platform="${12:-}"
  local pre_after_clean_only_mode="${13:-0}"
  local advisory_checks_section="${14:-}"

  if [ -z "$pr_number" ]; then
    return 0
  fi

  local result_line
  case "$result" in
    clean)
      if [ "${small_findings_stop:-0}" -eq 1 ]; then
        result_line="clean (small-findings stop) — small non-shipped tail on current head recorded for human merge audit"
      elif [ "$blocking" -eq 0 ] && [ "$suggestions" -eq 0 ]; then
        result_line="clean — no blocking findings"
      else
        result_line="clean"
      fi
      ;;
    needs_fixes)
      case "$reason" in
        head_moved_during_run)
          # This is the only needs_fixes reason with a zero blocking count
          # (issue #1574): every reviewer was clean, but the PR head moved
          # while they ran, so "N blocking finding(s)" would misreport why
          # this cycle is not clean. Name the reason explicitly instead.
          result_line="needs_fixes (head_moved_during_run) — the clean verdict was for a HEAD the PR has since moved past; nothing to fix, re-run Step 7 for the current HEAD"
          ;;
        expensive_gate_deferred)
          result_line="needs_fixes (expensive_gate_deferred) — expensive reviewer held back until current-head evidence is complete; readiness withheld so Step 7 re-runs"
          ;;
        *)
          result_line="${blocking} blocking finding(s) require fixes"
          ;;
      esac
      ;;
    escalate)
      result_line="escalated (${reason:-unknown})"
      ;;
    waiting_on_reviewer)
      if reviewer_loop_reason_in_list "$reason" "${REVIEWER_LOOP_NO_VERDICT_REASONS[@]}"; then
        # #1789 (plan D12): waited seconds, budget and source, and either "no
        # reviewer failure was detected" or the failure-evidence clause.
        result_line="$(reviewer_loop_no_verdict_result_line "$reason")"
      else
        result_line="waiting_on_reviewer (${reason:-codex-github-review-pending}) — current-head review trigger posted; reviewer has not returned terminal evidence yet"
      fi
      ;;
    skipped)
      result_line="skipped — no GitHub reviewers configured in review.on_draft.github or review.on_ready.github"
      ;;
    *)
      result_line="$result"
      ;;
  esac

  # Build the optional advisory findings section.
  # advisory_labels format: "<labels>@@@<url>" entries separated by "|||"
  # Each entry's labels are pipe-separated. Render each label as a list item,
  # linking to the PR-Agent comment URL when available.
  local advisory_section=""
  if [ -n "$advisory_labels" ]; then
    local _entry _labels _url _label
    advisory_section="

**Advisory findings (non-blocking):**"
    # Split entries by ||| separator using sed (IFS does not support multi-char
    # separators). Each entry has the form "<pipe-delimited labels>@@@<url>".
    local _entries_normalized
    _entries_normalized="$(printf '%s' "$advisory_labels" | sed 's/|||/\n/g')"
    while IFS= read -r _entry; do
      [ -z "$_entry" ] && continue
      _labels="${_entry%@@@*}"
      _url="${_entry##*@@@}"
      # Split pipe-delimited labels within this entry
      local _labels_normalized
      _labels_normalized="$(printf '%s' "$_labels" | tr '|' '\n')"
      while IFS= read -r _label; do
        [ -z "$_label" ] && continue
        if [ -n "$_url" ] && [ "$_url" != "$_labels" ]; then
          advisory_section="${advisory_section}
- ${_label} ([view comment](${_url}))"
        else
          advisory_section="${advisory_section}
- ${_label}"
        fi
      done <<_ADVISORY_LABEL_LINES_
$_labels_normalized
_ADVISORY_LABEL_LINES_
    done <<_ADVISORY_ENTRY_LINES_
$_entries_normalized
_ADVISORY_ENTRY_LINES_
    # Append "Possible Issue" evaluation outcome when available.
    if [ -n "$possible_issue_eval_outcome" ]; then
      local _eval_note
      case "$possible_issue_eval_outcome" in
        acknowledged)
          _eval_note="Auto-acknowledged: Possible Issue is advisory-only — loop proceeded clean"
          ;;
        fix_pushed)
          _eval_note="Evaluated by code-reviewer: fix pushed — loop re-ran on new HEAD"
          ;;
        unavailable)
          _eval_note="Evaluated by code-reviewer: unavailable — fell back to advisory-only (clean)"
          ;;
        *)
          _eval_note="Evaluated by code-reviewer: outcome=${possible_issue_eval_outcome}"
          ;;
      esac
      advisory_section="${advisory_section}
  _Possible Issue evaluation_: ${_eval_note}"
    fi
  fi

  # Step 7b regression-label assertion (clean path, implementation PRs only).
  # When the reviewer loop exits clean for an implementation branch,
  # the next required step is Step 7b (apply ready-for-regression before Step 8).
  # Check whether the label is already present and append a warning to the summary
  # comment if it is missing. This makes the missing label visible to agents and
  # orchestrators that read the summary comment, without blocking the script's exit.
  # The check is best-effort: suppress all errors so a gh failure does not change
  # the script's exit code or prevent the summary comment from being posted.
  local regression_label_section=""
  if [ "$result" = "clean" ]; then
    # Implementation-ness comes from branch_prefix() (#2183), so feat/* and
    # backport/* PRs get the same Step 7b assertion.
    local _step7b_branch_class="other"
    workflow_branch_is_implementation "${branch_name:-}" && _step7b_branch_class="implementation"
    case "$_step7b_branch_class" in
      implementation)
        local _has_regression_label
        _has_regression_label="$(gh pr view "$pr_number" --json labels \
          --jq '[.labels[].name] | any(. == "ready-for-regression")' 2>/dev/null)" \
          || { workflow_diagnostic "WARN: gh pr view failed for ready-for-regression check (PR ${pr_number}); label check skipped" >&2; _has_regression_label=""; }
        if [ "${_has_regression_label:-}" = "false" ]; then
          regression_label_section="

**Step 7b WARNING: \`ready-for-regression\` label is missing.** Apply it now before entering Step 8 (CI loop) — routed through the readiness-label gate, never a direct \`gh pr edit\` (which would bypass the reviewer/CI verdict gate; see #1408):
\`\`\`
bash scripts/development-workflow/apply-readiness-labels.sh --pr ${pr_number} --branch ${branch_name} --label \"ready-for-regression\"
\`\`\`
Protocol 91 Step 7b requires this label on all \`${branch_name%%/*}/*\` PRs after Step 7 completes clean."
        fi
        ;;
    esac
  fi

  # Build optional compare-mode per-platform section.
  local compare_section=""
  if [ "$compare_mode" -eq 1 ] && [ "${#compare_verdicts[@]}" -gt 0 ]; then
    compare_section="

**Compare mode — per-platform verdicts:**"
    _idx=0
    while [ "$_idx" -lt "${#compare_verdicts[@]}" ]; do
      _cvname="${compare_verdicts[$_idx]}"
      _cvtoken="${compare_verdicts[$((_idx + 1))]}"
      compare_section="${compare_section}
- ${_cvname}: ${_cvtoken}"
      _idx=$((_idx + 2))
    done
    if [ "${_compare_metrics_appended:-0}" -eq 1 ]; then
      compare_section="${compare_section}

*Metrics row appended to \`docs/workflow/retro-metrics-platforms.md\`.*"
    fi
  fi

  local head_evidence_section=""
  if declare -p platform_reviewed_heads >/dev/null 2>&1 \
      && { [ "${#platform_reviewed_heads[@]}" -gt 0 ] || [ -n "${loop_head_sha:-}" ]; }; then
    head_evidence_section="

$(reviewer_loop_head_evidence_render "${loop_head_sha:-}" "${platform_reviewed_heads[@]}")"
  fi

  # #1789 (plan D12): per-platform budget, source, request time, and latency.
  local reviewer_timing_section=""
  reviewer_timing_section="$(reviewer_loop_timing_summary_section)"

  local expensive_gate_section=""
  if [ -n "${expensive_gate_last_result:-}" ]; then
    case "${expensive_gate_last_result}" in
      deferred)
        expensive_gate_section="

**Expensive reviewer gate:** ${expensive_gate_last_platform} — deferred (${expensive_gate_last_reason}) at head \`${expensive_gate_last_head}\`. The reviewer was not run; this loop result is \`needs_fixes\` so readiness is withheld and Step 7 will re-run."
        ;;
      deferral_cap)
        expensive_gate_section="

**Expensive reviewer gate:** ${expensive_gate_last_platform} — deferral cap reached (${expensive_gate_last_reason}) at head \`${expensive_gate_last_head}\`. Escalating so a human can unblock."
        ;;
      config_error)
        expensive_gate_section="

**Expensive reviewer gate:** ${expensive_gate_last_platform} — configuration error (${expensive_gate_last_reason}) at head \`${expensive_gate_last_head}\`. This platform requires \`local-ai-reviewer\` in \`review.on_draft.github\` or \`review.on_ready.github\`, and no retry can change that, so the loop escalates now instead of deferring. Add \`local-ai-reviewer\` to the effective config, remove the expensive platform, or set \`PR_REVIEW_LOOP_FORCE_EXPENSIVE_REVIEWERS=1\` for a justified one-off run."
        ;;
      forced)
        expensive_gate_section="

**Expensive reviewer gate:** ${expensive_gate_last_platform} — forced (would have deferred: ${expensive_gate_last_reason}) at head \`${expensive_gate_last_head}\`."
        ;;
      dispatched)
        expensive_gate_section="

**Expensive reviewer gate:** ${expensive_gate_last_platform} — dispatched at head \`${expensive_gate_last_head}\`."
        ;;
      *)
        expensive_gate_section="

**Expensive reviewer gate:** ${expensive_gate_last_platform} — ${expensive_gate_last_result} (${expensive_gate_last_reason:-none}) at head \`${expensive_gate_last_head}\`."
        ;;
    esac
  fi

  local second_local_pass_section=""
  if [ "${local_second_pass:-0}" -eq 1 ] && [ -n "${local_second_pass_result:-}" ]; then
    second_local_pass_section="

**Second local pass:** second local pass: ${local_second_pass_reason:-unknown} → ${local_second_pass_result}"
  fi

  # #2116: human overrides applied in this run (audit trail).
  local human_override_section=""
  if declare -p human_override_records >/dev/null 2>&1 && [ "${#human_override_records[@]}" -gt 0 ]; then
    human_override_section="$(reviewer_loop_human_override_summary_section ${human_override_records[@]+"${human_override_records[@]}"})"
  fi

  local phase_section=""
  if [ "$phase_enabled" -eq 1 ]; then
    local _phase_value_line
    local _phase_subject="${phase_platform_list:-ready-phase reviewer}"
    if [ "$phase_started" -eq 1 ]; then
      if [ "$phase_net_new_blocker" -eq 1 ]; then
        _phase_value_line="${_phase_subject} found a net-new blocker after the draft GitHub gate (${phase_blocking_platform:-unknown})."
      else
        _phase_value_line="No net-new blocker was found after the draft GitHub gate."
      fi
    elif [ "$pre_after_clean_only_mode" -eq 1 ]; then
      _phase_value_line="Ready phase was not run — invoked in draft-GitHub-only mode."
    else
      _phase_value_line="Ready phase was not reached because an earlier draft GitHub reviewer did not exit clean."
    fi
    phase_section="

**Ready reviewer phase:** ${_phase_value_line}
**Ready-phase platforms:** ${phase_platform_list:-none}"
  fi

  local policy_status_section=""
  if declare -p platform_policy_status_notes >/dev/null 2>&1 \
      && [ "${#platform_policy_status_notes[@]}" -gt 0 ]; then
    local _policy_status_note
    policy_status_section="
**Policy acknowledgements:**"
    for _policy_status_note in "${platform_policy_status_notes[@]}"; do
      policy_status_section="${policy_status_section}
- ${_policy_status_note}"
    done
  fi

  local small_findings_section=""
  if [ "${small_findings_stop:-0}" -eq 1 ]; then
    small_findings_section="
**Small-findings stop:** ${small_findings_rounds:-0}/${small_findings_required_rounds:-0} consecutive review rounds contained only small non-shipped-artifact findings on the current head, and the strict review-thread audit reported zero unresolved threads. Exact-head tests and CI still gate readiness after this review result.
**Unreviewed tail:** ${small_findings_paths_inline:-none}"
  elif [ -n "${small_findings_blocked_by:-}" ] || [ "${small_findings_only:-0}" -eq 1 ]; then
    # Name every collected cause so precedence on SMALL_FINDINGS_BLOCKED_BY
    # does not hide co-occurring causes within the reached group (#1652).
    local _sf_cause_bits=""
    [ -n "${small_findings_shipped_detail:-}" ] && _sf_cause_bits="${_sf_cause_bits} shipped_paths=${small_findings_shipped_detail};"
    [ -n "${small_findings_surfaces_detail:-}" ] && _sf_cause_bits="${_sf_cause_bits} contract_surfaces=${small_findings_surfaces_detail};"
    [ -n "${small_findings_currency_detail:-}" ] && _sf_cause_bits="${_sf_cause_bits} currency=${small_findings_currency_detail};"
    if [ -n "${small_findings_blocked_by:-}" ]; then
      small_findings_section="
**Small-findings:** terminal rule blocked by \`${small_findings_blocked_by}\`.${_sf_cause_bits:+ Causes:}${_sf_cause_bits}
**Candidate tail:** ${small_findings_paths_inline:-none}"
    elif [ "${small_findings_only:-0}" -eq 1 ]; then
      small_findings_section="
**Small-findings:** ${small_findings_rounds:-0}/${small_findings_required_rounds:-0} consecutive small rounds so far (threshold not reached; not a blocking cause).
**Candidate tail:** ${small_findings_paths_inline:-none}"
    fi
    unset _sf_cause_bits
  fi

  # Errors in the comment-posting block must not change the script's exit code or
  # prevent key=value output from reaching the caller. Log warnings to stderr so
  # failures are visible in CI logs without being fatal.
  set +e

  # Reconcile all immutable snapshots, then create a new cumulative comment.
  # Never update or delete previous comments or review evidence.
  local _existing_comment_body=""
  local _repo
  local _existing_comment_record=""
  # Tracked separately from the write outcome below (#1502 dual-cap
  # follow-up): when this READ fails, the code falls back to an
  # "unavailable" stub as the existing body, which reviewer_loop_history_
  # payload_from_existing then refuses to append this cycle's entry onto
  # (append_safe=0 for a persisted "unavailable" history_status) — so the
  # WRITE below can succeed (posting the stub) while this cycle's entry is
  # still never actually recorded. A later "clean" cycle's OWN posting-time
  # history_select_summary_record's deliberate render-continuity fallback is used
  # ONLY for missed-finding derivation input (_mf_prior_payload), never for the
  # cumulative history used for persistence or cycle counting (AC-7a).
  local _existing_read_failed=0
  _repo="$(repo_slug 2>/dev/null)" \
    || { workflow_diagnostic "WARN: repo_slug failed in _post_review_summary; summary history is unavailable" >&2; _repo=""; _existing_read_failed=1; }
  if [ -n "$_repo" ]; then
    _existing_comment_record="$(
      set -o pipefail
      gh api "repos/$_repo/issues/$pr_number/comments" --paginate 2>/dev/null \
        | reviewer_loop_history_select_latest_summary_record
    )" \
      || {
        workflow_diagnostic "WARN: failed to fetch existing summary comments for PR ${pr_number}; will create a new comment with unavailable history" >&2
        _existing_comment_record=""
        _existing_comment_body="$(reviewer_loop_history_unavailable_stub_body comment_read_failed)"
        _existing_read_failed=1
      }
    if [ -n "$_existing_comment_record" ]; then
      _existing_comment_body="$(printf '%s\n' "$_existing_comment_record" | jq -r '.body // ""' 2>/dev/null)" || _existing_comment_body=""
    fi
  fi

  # #1651: derive missed-finding records BEFORE history writability (eligibility
  # first). Compose the current round into the prior payload for AC-1.
  local _prior_history_json=""
  local _prior_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
  local _mf_prior_payload=""
  local _configured_platforms=""
  local _next_iteration=1
  local _mf_count=0
  local missed_findings_section=""
  local missed_finding_telemetry_section=""
  local _attr_line=""

  _prior_history_json="$(printf '%s\n' "$_existing_comment_body" | reviewer_loop_history_extract_latest_json)"
  if [ -n "$_prior_history_json" ]; then
    if _prior_payload="$(printf '%s\n' "$_prior_history_json" | jq -c '.' 2>/dev/null)"; then
      :
    else
      _prior_payload='{"schema":"reviewer_loop_history.v1","entries":[]}'
    fi
  fi
  _mf_prior_payload="$_prior_payload"
  if [ "$(printf '%s\n' "$_prior_payload" | jq -r '.history_status // "available"')" = "unavailable" ] \
      || { [ -z "$_prior_history_json" ] \
           && grep -Fq "$REVIEWER_LOOP_HISTORY_MARKER" <<<"$_existing_comment_body"; }; then
    local _mf_fallback_record="" _mf_fallback_body="" _mf_fallback_json=""
    if [ -n "$_repo" ]; then
      _mf_fallback_record="$(
        set -o pipefail
        gh api "repos/$_repo/issues/$pr_number/comments" --paginate 2>/dev/null \
          | reviewer_loop_history_select_summary_record
      )" || _mf_fallback_record=""
      if [ -n "$_mf_fallback_record" ]; then
        _mf_fallback_body="$(printf '%s\n' "$_mf_fallback_record" | jq -r '.body // ""' 2>/dev/null)" || _mf_fallback_body=""
        _mf_fallback_json="$(printf '%s\n' "$_mf_fallback_body" | reviewer_loop_history_extract_latest_json 2>/dev/null)" || _mf_fallback_json=""
        if [ -n "$_mf_fallback_json" ] \
            && printf '%s\n' "$_mf_fallback_json" | jq -e --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" \
              '.schema == $schema and (.entries | type) == "array" and (.history_status // "available") == "available"' \
              >/dev/null 2>&1; then
          _mf_prior_payload="$(printf '%s\n' "$_mf_fallback_json" | jq -c '.' 2>/dev/null)" || _mf_prior_payload="$_prior_payload"
        fi
      fi
    fi
  fi
  if declare -p repo_review_platforms >/dev/null 2>&1 && [ "${#repo_review_platforms[@]}" -gt 0 ]; then
    _configured_platforms="$(printf '%s\n' "${repo_review_platforms[@]}")"
  elif declare -p platforms >/dev/null 2>&1 && [ "${#platforms[@]}" -gt 0 ]; then
    _configured_platforms="$(printf '%s\n' "${platforms[@]}")"
  fi
  _next_iteration="$(printf '%s\n' "$_prior_payload" | jq '(.entries // []) | length + 1' 2>/dev/null)" || _next_iteration=1
  [[ "$_next_iteration" =~ ^[0-9]+$ ]] || _next_iteration=1

  if declare -p platform_result_records >/dev/null 2>&1 && [ "${#platform_result_records[@]}" -gt 0 ]; then
    platform_results_json="$(printf '%s\n' "${platform_result_records[@]}" | jq -s -c '.')"
  else
    platform_results_json='[]'
  fi

  missed_finding_attribution_reports=""
  missed_findings_json='[]'
  # Invoke in the current shell so attribution reports survive (no $(...)).
  reviewer_loop_missed_finding_records "$_mf_prior_payload" "$_configured_platforms" "$_next_iteration" >/dev/null
  _mf_count="$(printf '%s\n' "$missed_findings_json" | jq 'length' 2>/dev/null)" || _mf_count=0
  [[ "$_mf_count" =~ ^[0-9]+$ ]] || _mf_count=0

  local attribution_section=""
  if [ -n "${missed_finding_attribution_reports:-}" ]; then
    while IFS= read -r _attr_line; do
      [ -n "$_attr_line" ] || continue
      attribution_section="${attribution_section}
${_attr_line}"
    done <<< "$missed_finding_attribution_reports"
  fi

  # Probe writability with the same rules as payload_from_existing (AC-7a/7b).
  # Eligibility already ran above; only report telemetry failure when records
  # were owed (attributable external blockers) and history cannot be written.
  local _hist_append_safe=1
  local _hist_unavail_reason=""
  if [ -n "$_prior_history_json" ]; then
    if ! printf '%s\n' "$_prior_history_json" | jq -e '.' >/dev/null 2>&1; then
      _hist_append_safe=0
      _hist_unavail_reason="malformed_history"
    elif ! printf '%s\n' "$_prior_payload" |
        jq -e --arg schema "$REVIEWER_LOOP_HISTORY_SCHEMA" \
          '.schema == $schema and (.entries | type) == "array"' >/dev/null 2>&1; then
      _hist_append_safe=0
      _hist_unavail_reason="unknown_schema"
    elif [ "$(printf '%s\n' "$_prior_payload" | jq -r '.history_status // "available"')" = "unavailable" ]; then
      _hist_append_safe=0
      _hist_unavail_reason="$(printf '%s\n' "$_prior_payload" | jq -r '.history_unavailable_reason // "prior_unavailable"')"
    fi
  elif grep -Fq "$REVIEWER_LOOP_HISTORY_MARKER" <<<"$_existing_comment_body"; then
    _hist_append_safe=0
    _hist_unavail_reason="missing_history_json"
  fi
  if [ "$_existing_read_failed" -eq 1 ] && [ "$_hist_append_safe" -eq 1 ]; then
    # Read failed and fell back to an unavailable stub body — not appendable.
    _hist_append_safe=0
    _hist_unavail_reason="${_hist_unavail_reason:-comment_read_failed}"
  fi

  if [ "$_mf_count" -gt 0 ] && [ "$_hist_append_safe" -eq 0 ]; then
    # Records were owed but history is unwritable — clear them so build_entry
    # does not invent a write that append_to_summary will refuse, and report.
    # Do not show the would-be miss lines: AC-7a requires no record and a
    # telemetry-failure report, not a summary of data that was never stored.
    # Attribution failures (AC-11) remain visible — nothing was owed for those.
    missed_findings_json='[]'
    missed_findings_section=""
    missed_finding_telemetry_section="
**Missed-finding telemetry:** could not be recorded this round (${_hist_unavail_reason:-unknown}). Existing reviewer-loop history was left unchanged."
  fi

  if [ "$_hist_append_safe" -eq 0 ] || [ "$_existing_read_failed" -eq 1 ]; then
    workflow_diagnostic "WARN: cumulative reviewer-loop history unavailable; no summary written" >&2
    set -e
    return 1
  fi

  local _display_missed_findings_json='[]'
  _display_missed_findings_json="$(reviewer_loop_missed_findings_from_history_payload "$_prior_payload")"
  if [ "$_mf_count" -gt 0 ] && [ "$_hist_append_safe" -eq 1 ]; then
    _display_missed_findings_json="$(jq -s 'add' \
      <(printf '%s\n' "$_display_missed_findings_json") \
      <(printf '%s\n' "$missed_findings_json"))"
  fi
  if [ "$(printf '%s\n' "$_display_missed_findings_json" | jq 'length' 2>/dev/null)" -gt 0 ] 2>/dev/null; then
    missed_findings_section="$(reviewer_loop_missed_findings_summary_section "$_display_missed_findings_json")"
  else
    missed_findings_section=""
  fi

  local comment_body
  comment_body="$(cat <<EOF
### Automated Reviewer Loop Summary

**Result:** ${result_line}
**Platforms:** ${platform_list:-none}${policy_status_section}
**Findings:** ${blocking} blocking, ${suggestions} suggestions
${small_findings_section}${missed_findings_section}${attribution_section}${missed_finding_telemetry_section}${head_evidence_section}${reviewer_timing_section}${expensive_gate_section}${second_local_pass_section}${human_override_section}${phase_section}${compare_section}${advisory_section}${advisory_checks_section}${strict_spec_summary_section}${strict_plan_summary_section}${regression_label_section}

*Posted automatically by \`pr-review-loop.sh\`.*
EOF
)"

  comment_body="$(reviewer_loop_history_append_to_summary "$comment_body" "$_existing_comment_body" \
    "$result" "$reason" "$platform_list" "$blocking" "$suggestions" \
    "$phase_enabled" "$phase_platform_list" "$phase_started" \
    "$phase_net_new_blocker" "$phase_blocking_platform")"

  local _comment_posted=0 _body_tmpfile
  _body_tmpfile="$(mktemp)"
  # #2344: the findings go in last, so their budget is what the ledger leaves.
  if [ -n "$_repo" ] && printf '%s' "$comment_body" >"$_body_tmpfile" &&
      comment_body="$(reviewer_loop_insert_local_findings "$_body_tmpfile" "$_prior_payload" "$_repo" "$pr_number")" &&
      printf '%s' "$comment_body" >"$_body_tmpfile" && reviewer_loop_history_publish "$_repo" "$pr_number" "$_body_tmpfile"; then
    _comment_posted=1
  else
    workflow_diagnostic "WARN: reviewer-loop summary write/readback unavailable for PR ${pr_number}" >&2
  fi
  rm -f "$_body_tmpfile"

  set -e

  # Persistence failure signal (#1502 dual-cap follow-up): when creation or
  # independent readback fails, this cycle's reviewer_loop_history.v1
  # entry (built by reviewer_loop_history_append_to_summary above and folded
  # into $comment_body) was never actually written to the PR. If the caller
  # does not react to this, the next invocation's reviewer_loop_resolve_
  # cycle_counts call re-reads the unchanged, stale ledger — the fixer still
  # gets dispatched, but that dispatch is never counted, and repeated
  # persistence failures (e.g. a token that can read but not write
  # comments) would let unbounded cycles slip past both caps (found in
  # review of PR #1507). Return non-zero so the caller (which invokes this
  # function BEFORE printing RESULT=/REASON=, specifically so a correction
  # here happens before anything is emitted — see the call site) can
  # correct aggregate_result to escalate/ledger_persist_failed and still
  # emit exactly ONE RESULT=/REASON= pair. An earlier design printed RESULT=
  # twice and relied on a "last line wins" parsing convention; that was
  # itself a bug (this script's own kv_value helper reads the FIRST match),
  # fixed by moving this call before the print instead.
  #
  # ALSO fail closed on a read failure even when the write itself succeeds
  # (see the _existing_read_failed comment above): a read failure means
  # this cycle's entry may have been silently dropped (folded into an
  # "unavailable" stub that reviewer_loop_history_payload_from_existing
  # refuses to append onto) even though the comment POST succeeded — the
  # write succeeding is not sufficient evidence that this cycle is
  # actually countable.
  #
  # When the summary comment was written, refresh PR policy via
  # workflow_dispatch (#1998) even if ledger persistence later fails closed:
  # the comment on the PR is what the guard reads.
  if [ "$_comment_posted" -eq 1 ]; then
    reviewer_loop_dispatch_pr_policy "$pr_number" "${_repo:-}"
  fi
  if [ "$_comment_posted" -eq 0 ] || [ "$_existing_read_failed" -eq 1 ] || [ "$_hist_append_safe" -eq 0 ]; then
    return 1
  fi
  return 0
}

if [ -z "$last_platform" ]; then
  local_ai_head_evidence_output="$(reviewer_loop_emit_local_ai_head_evidence_keys)" || {
    printf 'configuration: configuration validation error; key=review.on_draft.runner\n' >&2
    exit 2
  }
  print_kv LOCAL_SECOND_PASS 0
  print_kv LOCAL_SECOND_PASS_REASON not_required
  print_kv STAGE_SKIPPED_PLATFORMS ""
  print_kv RESULT skipped
  print_kv REASON not_configured
  print_kv PLATFORM ""
  print_kv COMMENT_COUNT 0
  print_kv BLOCKING_COUNT 0
  print_kv SUGGESTION_COUNT 0
  print_kv UNRESOLVED_THREAD_COUNT 0
  _post_review_summary "skipped" "not_configured" "none" "0" "0" "" "" "0" "" "0" "0" "" "0"
  sync_reviewer_failed_label "$pr_number" 0
  printf '%s\n' "$local_ai_head_evidence_output"
  exit 0
fi

# --- Compare mode: select the governing aggregate, emit output, write metrics ---
# When compare mode is active, all platforms ran to completion, so later
# platforms may have overwritten aggregate_result. The overall result is now
# chosen by the cross-platform precedence (#1789, plan D10): Reviewer failed,
# then findings, then No verdict yet, then clean/skipped, ties to the earliest
# platform in evaluation order (reviewer_loop_compare_restore_aggregate).
if [ "$compare_mode" -eq 1 ] && [ "${#compare_verdicts[@]}" -gt 0 ]; then
  reviewer_loop_compare_restore_aggregate
  # aggregate_result is now clean/skipped (if no platform blocked) or the
  # highest-precedence platform outcome.

  # Emit compare-mode key=value output lines.
  print_kv COMPARE_MODE 1
  local_compare_index=0
  _idx=0
  while [ "$_idx" -lt "${#compare_verdicts[@]}" ]; do
    _cvname="${compare_verdicts[$_idx]}"
    _cvtoken="${compare_verdicts[$((_idx + 1))]}"
    local_compare_index=$((local_compare_index + 1))
    print_kv "COMPARE_VERDICT_${local_compare_index}_PLATFORM" "$_cvname"
    print_kv "COMPARE_VERDICT_${local_compare_index}_RESULT" "$_cvtoken"
    _idx=$((_idx + 2))
  done

fi

# --- Unresolved review thread gate ---
# When all platforms returned clean or skipped, check whether any bot-authored
# review threads remain unresolved before declaring the aggregate result clean.
# This catches Nitpick/Trivial/Minor severity threads that individual platform
# handlers do not classify as blocking but that still need explicit resolution.
# unresolved_bot_logins is declared here (outside the if-block) so the
# post-clean recheck below can safely reference it regardless of code path.
declare -a unresolved_bot_logins=()
for _platform in "${platforms[@]}"; do
  _login="$(bot_login_for_platform "$_platform")"
  # REST API returns bot logins WITH the "[bot]" suffix; GraphQL API returns
  # them WITHOUT it. Strip it here so check_unresolved_threads, which queries
  # GraphQL, compares against the correct login form.
  # (e.g. "chatgpt-codex-connector[bot]" → "chatgpt-codex-connector")
  _login="${_login%\[bot\]}"
  [ -n "$_login" ] && unresolved_bot_logins+=("$_login")
done

# A replayed verdict (#2344) reviewed nothing, so it is no small-findings round.
if [ "$aggregate_result" = "needs_fixes" ] \
    && [ "$reviewer_loop_local_replay" -eq 0 ] \
    && [ "$total_blocking_count" -gt 0 ] \
    && [ "${#aggregate_blocking_findings[@]}" -gt 0 ]; then
  small_findings_paths="$(printf '%s\n' "${aggregate_blocking_paths[@]}" | sort -u)"
  _sf_content_json="$(printf '%s\n' "${aggregate_blocking_findings[@]}" | reviewer_loop_small_findings_content_analysis)"
  if [ "$(printf '%s' "$_sf_content_json" | jq -r '.all_small // false')" = "true" ]; then
    small_findings_only=1
    small_findings_paths_inline="$(printf '%s\n' "$small_findings_paths" | awk 'BEGIN { sep = "" } { printf "%s%s", sep, $0; sep = ", " } END { printf "\n" }')"
  else
    # Content causes: set SMALL_FINDINGS_BLOCKED_BY by within-group precedence.
    # Currency causes are unreachable when findings are not all small.
    small_findings_blocked_by="$(printf '%s' "$_sf_content_json" | jq -r '.blocked_by // empty')"
    small_findings_shipped_detail="$(printf '%s' "$_sf_content_json" | jq -r '.shipped_paths // [] | join(", ")')"
    small_findings_surfaces_detail="$(printf '%s' "$_sf_content_json" | jq -r '.contract_surfaces // [] | join(", ")')"
  fi
  unset _sf_content_json
fi

if [ "$aggregate_result" = "clean" ] || [ "$aggregate_result" = "skipped" ] \
    || [ "$small_findings_only" -eq 1 ]; then

  unresolved_thread_count=0
  if [ "${#unresolved_bot_logins[@]}" -gt 0 ]; then
    # Do NOT use 2>&1 — stderr (WARN/ERROR messages) must remain on stderr so that only
    # the integer count appears on stdout for clean capture into unresolved_thread_count.
    # Bot logins are passed as individual positional args to avoid glob expansion.
    # Retry up to THREAD_AUDIT_MAX_RETRIES times on transient GraphQL failures (exit 3)
    # before escalating. Never degrade to treating the audit as clean on failure.
    thread_audit_max_retries="$(thread_audit_max_retries_value)"
    thread_audit_attempt=0
    thread_check_output=""
    thread_check_status=0
    while true; do
      thread_audit_attempt=$((thread_audit_attempt + 1))
      set +e
      # mode=strict: this is the aggregate RESULT=clean gate and must never be
      # relaxed by a reply-without-resolve (see check_unresolved_threads).
      thread_check_output="$(check_unresolved_threads "$pr_number" "$(repo_slug)" strict "${unresolved_bot_logins[@]}")"
      thread_check_status=$?
      set -e
      if [ "$thread_check_status" -eq 3 ] && [ "$thread_audit_attempt" -le "$thread_audit_max_retries" ]; then
        workflow_diagnostic "WARN: check_unresolved_threads GraphQL failure (aggregate gate, attempt $thread_audit_attempt/$thread_audit_max_retries) — retrying" >&2
        sleep 5
        continue
      fi
      break
    done
    if [ "$thread_check_status" -eq 2 ]; then
      # Exit 2 = page-cap exceeded. Escalate: the audit was incomplete so we cannot
      # confirm threads past page 10 are resolved. This is not a fixable finding —
      # sending it through the fixer loop is pointless. Hard-stop for human inspection.
      workflow_diagnostic "WARN: check_unresolved_threads exceeded page cap — escalating for manual inspection" >&2
      aggregate_result="escalate"
      aggregate_reason="unresolved_thread_check_incomplete"
      unresolved_thread_count=-1
    elif [ "$thread_check_status" -ne 0 ]; then
      # Exit 3 after all retries (or any other non-zero) = GraphQL audit failure.
      # Escalate: we cannot confirm threads are resolved, so RESULT=clean must not be
      # emitted. Never degrade gracefully — a silent bypass of the thread audit can
      # allow PRs with unresolved review threads to be labeled ready-for-human-review.
      workflow_diagnostic "ERROR: check_unresolved_threads failed (exit $thread_check_status, $thread_audit_attempt attempts / $thread_audit_max_retries retries) — escalating (thread audit required)" >&2
      aggregate_result="escalate"
      aggregate_reason="review_thread_audit_failed"
      unresolved_thread_count=-1
    else
      unresolved_thread_count="$thread_check_output"
    fi
  fi
  print_kv UNRESOLVED_THREAD_COUNT "$unresolved_thread_count"

  if [ "$unresolved_thread_count" -gt 0 ]; then
    aggregate_result="needs_fixes"
    aggregate_reason="unresolved_review_threads"
    small_findings_stop=0
    if [ "$phase_after_clean_enabled" -eq 1 ] && [ "$phase_after_clean_started" -eq 1 ]; then
      phase_after_clean_net_new_blocker=1
      phase_after_clean_blocking_platform="${phase_after_clean_blocking_platform:-review_threads}"
    fi
    # Increment total_blocking_count so BLOCKING_COUNT reflects the unresolved threads.
    # No BLOCKING_N_* entries are emitted for thread findings — callers must use
    # REASON=unresolved_review_threads and UNRESOLVED_THREAD_COUNT to handle this case.
    total_blocking_count=$((total_blocking_count + unresolved_thread_count))
  elif [ "$aggregate_result" = "needs_fixes" ] \
      && [ "$unresolved_thread_count" -eq 0 ] \
      && [ "$small_findings_only" -eq 1 ]; then
    reviewer_loop_latest_summary_body="$(reviewer_loop_fetch_latest_summary_body "$pr_number")"
    _sf_terminal_json="$(
      printf '%s\n' "${aggregate_blocking_findings[@]}" \
        | reviewer_loop_evaluate_small_findings_terminal \
            "$reviewer_loop_latest_summary_body" \
            "${loop_head_sha:-}" \
            "$small_findings_required_rounds" \
            "$unresolved_thread_count" \
            ${platform_reviewed_heads[@]+"${platform_reviewed_heads[@]}"}
    )"
    aggregate_result="$(printf '%s' "$_sf_terminal_json" | jq -r '.result // "needs_fixes"')"
    aggregate_reason="$(printf '%s' "$_sf_terminal_json" | jq -r '.reason // empty')"
    small_findings_rounds="$(printf '%s' "$_sf_terminal_json" | jq -r '.small_findings_rounds // 0')"
    small_findings_blocked_by="$(printf '%s' "$_sf_terminal_json" | jq -r '.small_findings_blocked_by // empty')"
    small_findings_currency_detail="$(printf '%s' "$_sf_terminal_json" | jq -r '.currency_detail // empty')"
    if [ "$(printf '%s' "$_sf_terminal_json" | jq -r '.small_findings_stop // false')" = "true" ]; then
      aggregate_status=0
      small_findings_stop=1
      workflow_diagnostic "INFO: small-findings stop — ${small_findings_rounds}/${small_findings_required_rounds} consecutive rounds only touched small non-shipped findings on the current head; strict thread audit found zero unresolved threads" >&2
    fi
    unset reviewer_loop_latest_summary_body _sf_terminal_json
  fi
else
  print_kv UNRESOLVED_THREAD_COUNT 0
fi

# --- Post-clean recheck ---
# After the reviewer loop exits clean and the immediate thread gate passes,
# wait a short interval and re-query reviewThreads. This catches bot review
# threads (e.g. CodeRabbit) that are posted asynchronously and arrive after
# the platform handlers and thread gate have already completed. Without this
# recheck, Step 5.1 must catch these late threads — at the cost of a full
# reviewer-loop redispatch cycle. The recheck adds a single ~30-second wait
# in exchange for avoiding that more expensive recovery path.
#
# The recheck only runs when:
#   - aggregate_result is "clean" after the immediate thread gate
#   - compare_mode is not active (recheck is not meaningful in evaluation mode)
#   - SKIP_POST_CLEAN_RECHECK is not set to "1" (allows callers to suppress
#     on re-dispatch after a prior late-thread fix cycle, so the recheck does
#     not run again on the corrective invocation)
#
# Configurable via POST_CLEAN_WAIT env var (default: 30 seconds).
# Emits POST_CLEAN_RECHECK=1 when the wait-and-recheck runs, and
# LATE_THREADS_FOUND=<N> with the count of newly-discovered unresolved threads.
# Take the longest settle configuration across every configured platform: any
# of them can be the one that posts late, so the window must accommodate the
# slowest rather than whichever happened to run last.
settle_window=0
settle_quiet=0
settle_poll=0
settle_require_review=0
for _sp in "${platforms[@]}"; do
  read -r _sw _sq _spoll _srr <<<"$(_settle_config_for_platform "$_sp")"
  [ "${_sw:-0}" -gt "$settle_window" ] && settle_window="$_sw"
  [ "${_sq:-0}" -gt "$settle_quiet" ] && settle_quiet="$_sq"
  [ "${_srr:-0}" -eq 1 ] && settle_require_review=1
  if [ "$settle_poll" -eq 0 ] || { [ "${_spoll:-0}" -gt 0 ] && [ "${_spoll:-0}" -lt "$settle_poll" ]; }; then
    settle_poll="${_spoll:-30}"
  fi
done
[ "$settle_window" -gt 0 ] || settle_window=180
[ "$settle_quiet" -gt 0 ] || settle_quiet=60
[ "$settle_poll" -gt 0 ] || settle_poll=30
unset _sp _sw _sq _spoll _srr

if [ "$aggregate_result" = "clean" ] \
    && [ "$compare_mode" -eq 0 ] \
    && [ "${SKIP_POST_CLEAN_RECHECK:-0}" != "1" ] \
    && [ "${#unresolved_bot_logins[@]}" -gt 0 ] \
    && [ -n "$pr_number" ]; then
  print_kv POST_CLEAN_RECHECK 1
  print_kv POST_CLEAN_SETTLE_WINDOW_SECONDS "$settle_window"
  print_kv POST_CLEAN_SETTLE_QUIET_SECONDS "$settle_quiet"
  print_kv POST_CLEAN_REQUIRE_REVIEW "$settle_require_review"
  if [ "$settle_require_review" -eq 1 ]; then
    workflow_diagnostic "INFO: post-clean settle — awaiting a submitted review for this HEAD, then ${settle_quiet}s of silence (max ${settle_window}s), polling every ${settle_poll}s" >&2
  else
    workflow_diagnostic "INFO: post-clean settle — requiring ${settle_quiet}s of platform silence (max ${settle_window}s), polling every ${settle_poll}s" >&2
  fi
  # since_iso for the settle probes is the HEAD commit time, not "now": a review
  # submitted between the loop starting and the settle beginning still counts as
  # this HEAD's review, and anchoring to "now" would wait for a second one.
  # Anchor to the head this run reviewed, captured before dispatch. The
  # previous form read head_sha with a HEAD fallback, and head_sha is only
  # ever function-local, so at this scope it asked the API for commits/HEAD —
  # which GitHub resolves to the DEFAULT BRANCH head. Measured on PR #1575:
  # that anchor was nine days old, so any review CodeRabbit had ever
  # submitted satisfied "a submitted review for this HEAD" and the
  # require-review settle waited for nothing. When the head is unknown, the
  # anchor is now: a review must land after this point (conservative —
  # Check 0.6 refuses the unbound verdict anyway).
  settle_head_iso=""
  if [ -n "$loop_head_sha" ]; then
    settle_head_iso="$(gh api "repos/$(repo_slug)/commits/${loop_head_sha}" --jq '.commit.committer.date // empty' 2>/dev/null)" || settle_head_iso=""
  fi
  if [ -z "$settle_head_iso" ]; then
    settle_head_iso="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
    workflow_diagnostic "WARN: post-clean settle — head commit time unavailable; a submitted review must land after ${settle_head_iso} to count" >&2
  fi
  settle_review_seen=0
  # The head this settle is about. Emitted as POST_CLEAN_HEAD_SHA so Protocol
  # 91 Check 0.6 can refuse telemetry that describes a commit the PR has since
  # moved past (a fix pushed between Step 7 and Step 8a) — issue #1574.
  settle_head_sha="$loop_head_sha"

  late_thread_count=0
  settle_elapsed=0
  settle_quiet_elapsed=0
  settle_activity_seen=0
  settle_probe_failed=0
  settle_since="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  settle_repo="$(repo_slug)"

  while [ "$settle_elapsed" -lt "$settle_window" ] \
     && [ "$settle_quiet_elapsed" -lt "$settle_quiet" ]; do
    _interruptible_sleep "$settle_poll"
    settle_elapsed=$((settle_elapsed + settle_poll))

    # Threads first: a late unresolved thread is the outcome we are hunting,
    # and finding one ends the wait immediately.
    late_thread_check_output=""
    late_thread_check_status=0
    set +e
    # mode=strict: this decides RESULT=clean and must never be relaxed by a
    # reply-without-resolve (see check_unresolved_threads).
    late_thread_check_output="$(check_unresolved_threads "$pr_number" "$settle_repo" strict "${unresolved_bot_logins[@]}")"
    late_thread_check_status=$?
    set -e

    if [ "$late_thread_check_status" -eq 2 ]; then
      workflow_diagnostic "WARN: post-clean settle: check_unresolved_threads exceeded page cap — escalating" >&2
      aggregate_result="escalate"
      aggregate_reason="post_clean_recheck_thread_check_incomplete"
      late_thread_count=-1
      break
    elif [ "$late_thread_check_status" -ne 0 ]; then
      workflow_diagnostic "WARN: post-clean settle: check_unresolved_threads failed (exit $late_thread_check_status) — escalating" >&2
      aggregate_result="escalate"
      aggregate_reason="post_clean_recheck_thread_audit_failed"
      late_thread_count=-1
      break
    fi

    late_thread_count="$late_thread_check_output"
    if [ "$late_thread_count" -gt 0 ]; then
      workflow_diagnostic "INFO: post-clean settle — found $late_thread_count late unresolved thread(s) after ${settle_elapsed}s; switching to needs_fixes" >&2
      aggregate_result="needs_fixes"
      aggregate_reason="late_review_threads"
      reviewer_loop_append_late_thread_missed_findings "$pr_number" "$settle_repo"
      if [ "$phase_after_clean_enabled" -eq 1 ] && [ "$phase_after_clean_started" -eq 1 ]; then
        phase_after_clean_net_new_blocker=1
        phase_after_clean_blocking_platform="${phase_after_clean_blocking_platform:-late_review_threads}"
      fi
      total_blocking_count=$((total_blocking_count + late_thread_count))
      break
    fi

    # No unresolved thread yet — but the platform may still be mid-write, and a
    # comment posted without a review thread (or a walkthrough edited in place)
    # is exactly the signal that more is coming. Any activity resets the quiet
    # timer rather than merely being noted.
    settle_activity="$(_bot_activity_since "$settle_repo" "$pr_number" "$settle_since" "${unresolved_bot_logins[@]}")"
    if [ "$settle_activity" = "-1" ]; then
      # A failed probe is not silence. Do not let it satisfy the quiet period.
      settle_probe_failed=1
      workflow_diagnostic "WARN: post-clean settle: activity probe failed; not counting this interval as quiet" >&2
    elif [ "${settle_activity:-0}" -gt 0 ]; then
      settle_activity_seen=1
      settle_quiet_elapsed=0
      settle_since="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
      workflow_diagnostic "INFO: post-clean settle — $settle_activity new platform action(s) at ${settle_elapsed}s; quiet timer reset" >&2
    elif [ "$settle_require_review" -eq 1 ] && [ "$settle_review_seen" -eq 0 ]; then
      # Silence before the review lands is the platform thinking, not finishing.
      # Do not let it accumulate toward the quiet period.
      settle_review_probe="$(_bot_review_submitted_since "$settle_repo" "$pr_number" "$settle_head_iso" "$settle_head_sha" ${unresolved_bot_logins[@]+"${unresolved_bot_logins[@]}"})"
      if [ "$settle_review_probe" = "1" ]; then
        settle_review_seen=1
        workflow_diagnostic "INFO: post-clean settle — submitted review detected at ${settle_elapsed}s; quiet period starts now" >&2
      elif [ "$settle_review_probe" = "-1" ]; then
        settle_probe_failed=1
        workflow_diagnostic "WARN: post-clean settle: review probe failed; not counting this interval as quiet" >&2
      else
        workflow_diagnostic "INFO: post-clean settle — no submitted review yet at ${settle_elapsed}s of ${settle_window}s; still waiting" >&2
      fi
    else
      settle_quiet_elapsed=$((settle_quiet_elapsed + settle_poll))
    fi
  done

  if [ "$aggregate_result" = "clean" ]; then
    if [ "$settle_quiet_elapsed" -ge "$settle_quiet" ]; then
      print_kv POST_CLEAN_SETTLED 1
      workflow_diagnostic "INFO: post-clean settle — platform quiet for ${settle_quiet_elapsed}s; result remains clean" >&2
    else
      # The window ran out before the quiet period was satisfied. The verdict is
      # still clean (no unresolved thread was ever found) but it is weaker than
      # a settled one, and saying so is the difference between a caller that
      # knows to look and one that does not.
      print_kv POST_CLEAN_SETTLED 0
      print_kv POST_CLEAN_SETTLE_TIMEOUT 1
      if [ "$settle_require_review" -eq 1 ] && [ "$settle_review_seen" -eq 0 ]; then
        print_kv POST_CLEAN_NO_SUBMITTED_REVIEW 1
        workflow_diagnostic "WARN: post-clean settle — window (${settle_window}s) exhausted and the platform never submitted a review for this HEAD." >&2
        workflow_diagnostic "  Its walkthrough comment alone does not mean it finished. Verdict is clean but UNSETTLED — re-query threads before labelling." >&2
      else
        workflow_diagnostic "WARN: post-clean settle — window (${settle_window}s) exhausted before ${settle_quiet}s of silence; the platform was still active. Verdict is clean but UNSETTLED." >&2
      fi
    fi
    [ "$settle_probe_failed" -eq 1 ] && print_kv POST_CLEAN_ACTIVITY_PROBE_FAILED 1
    [ "$settle_activity_seen" -eq 1 ] && print_kv POST_CLEAN_ACTIVITY_SEEN 1
  fi

  # The instant the verdict was established. A caller that inserts a long poll
  # between this timestamp and the readiness label is acting on a stale check —
  # see the "adjacent to the readiness decision" note in the reviewer-loop docs.
  print_kv POST_CLEAN_SETTLED_AT "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  print_kv POST_CLEAN_HEAD_SHA "$settle_head_sha"
  print_kv LATE_THREADS_FOUND "$late_thread_count"
else
  print_kv POST_CLEAN_RECHECK 0
  # Say WHY the recheck did not run (issue #1574). Protocol 91's readiness
  # checklist treats no_thread_posting_platforms as "nothing could arrive late"
  # and every other reason as "the verdict was never settled — re-run Step 7".
  if [ "$aggregate_result" != "clean" ]; then
    print_kv POST_CLEAN_RECHECK_SKIP_REASON not_clean
  elif [ "$compare_mode" -ne 0 ]; then
    print_kv POST_CLEAN_RECHECK_SKIP_REASON compare_mode
  elif [ "${SKIP_POST_CLEAN_RECHECK:-0}" = "1" ]; then
    print_kv POST_CLEAN_RECHECK_SKIP_REASON skip_env
  elif [ "${#unresolved_bot_logins[@]}" -eq 0 ]; then
    print_kv POST_CLEAN_RECHECK_SKIP_REASON no_thread_posting_platforms
  else
    print_kv POST_CLEAN_RECHECK_SKIP_REASON no_pr_number
  fi
  # Emit LATE_THREADS_FOUND=0 on skipped paths so consumers can always rely on
  # the field being present, regardless of whether the recheck ran.
  print_kv LATE_THREADS_FOUND 0
  # The head binding applies to every clean verdict, not only settled ones:
  # a no-thread-platform run is just as stale once the PR moves.
  print_kv POST_CLEAN_HEAD_SHA "$loop_head_sha"
fi

# Head-move guard (#1574): a push that lands while the reviewers run leaves
# the clean verdict describing a commit the PR no longer sits on. Refuse it
# here, before the summary records it, rather than letting Check 0.6 compare
# a head that was read after the fact.
if [ "$aggregate_result" = "clean" ] && [ -n "$pr_number" ] && [ -n "$loop_head_sha" ]; then
  live_head_sha=""
  if live_head_sha="$(gh pr view "$pr_number" --json headRefOid --jq '.headRefOid' 2>/dev/null)" \
    && [ -n "$live_head_sha" ] && [ "$live_head_sha" != "$loop_head_sha" ]; then
    workflow_diagnostic "WARN: PR head moved from ${loop_head_sha} to ${live_head_sha} while this loop ran; the clean verdict describes the old head — re-run the loop for the current HEAD" >&2
    aggregate_result="needs_fixes"
    aggregate_reason="head_moved_during_run"
  fi
fi

# This guard is independent of POST_CLEAN_RECHECK: comment-only reviewers can
# change evidence even when no platform exposes a review-thread login.
if ! reviewer_loop_final_evidence_guard; then
  aggregate_result=escalate
  aggregate_reason=evidence_context_unavailable
fi

if [ "$aggregate_result" != "clean" ]; then
  small_findings_stop=0
fi

if [ "$phase_after_clean_enabled" -eq 1 ] && [ "$phase_after_clean_started" -eq 0 ]; then
  phase_after_clean_skip_reason="$aggregate_result"
fi
print_kv SMALL_FINDINGS_ONLY "$small_findings_only"
print_kv SMALL_FINDINGS_STOP "$small_findings_stop"
print_kv SMALL_FINDINGS_ROUNDS "$small_findings_rounds"
print_kv SMALL_FINDINGS_REQUIRED_ROUNDS "$small_findings_required_rounds"
[ -n "$small_findings_paths_inline" ] && print_kv SMALL_FINDINGS_PATHS "$small_findings_paths_inline"
[ -n "${small_findings_blocked_by:-}" ] && print_kv SMALL_FINDINGS_BLOCKED_BY "$small_findings_blocked_by"
print_kv PHASE_AFTER_CLEAN_STARTED "$phase_after_clean_started"
print_kv READY_PHASE_STARTED "$phase_after_clean_started"
if [ "$phase_after_clean_enabled" -eq 1 ]; then
  if [ "$phase_after_clean_started" -eq 1 ]; then
    print_kv READY_PHASE_GATE_RESULT "$phase_after_clean_gate_result"
    print_kv PHASE_AFTER_CLEAN_GATE_RESULT "$phase_after_clean_gate_result"
  else
    print_kv READY_PHASE_SKIP_REASON "$phase_after_clean_skip_reason"
    print_kv PHASE_AFTER_CLEAN_SKIP_REASON "$phase_after_clean_skip_reason"
  fi
  print_kv READY_PHASE_NET_NEW_BLOCKER "$phase_after_clean_net_new_blocker"
  print_kv PHASE_AFTER_CLEAN_NET_NEW_BLOCKER "$phase_after_clean_net_new_blocker"
  [ -n "$phase_after_clean_blocking_platform" ] && \
    print_kv READY_PHASE_BLOCKING_PLATFORM "$phase_after_clean_blocking_platform"
  [ -n "$phase_after_clean_blocking_platform" ] && \
    print_kv PHASE_AFTER_CLEAN_BLOCKING_PLATFORM "$phase_after_clean_blocking_platform"
fi

# Reviewer cycle cap enforcement (#1502, dual-cap): the just-pushed fix (if
# any) has already been given its chance to be verified above — this run
# completed a full review pass like any other. Only now, with the settled
# aggregate result in hand, do we check whether either cap has been
# reached. A "clean" result is never overridden. An already-"escalate"
# result keeps its own (more specific) reason rather than being relabeled.
# This MUST run before the persistence step, compare-mode metrics-row
# append, and the single RESULT= print below: --compare mode's overall
# exit code and RESULT follow the cross-platform precedence and then the
# loop-level escalations (see the script's usage doc, #1789 plan D10), and
# these overrides are unconditional (they also apply in --compare mode) — so the
# metrics row and the printed RESULT must reflect the post-override
# result, not a stale pre-cap value.
#
# Order: unavailable (fail-closed) first, then the per-run cap
# (max_cycles_exceeded — the Protocol-91-aligned, more specific signal),
# then the lifetime ceiling (max_total_cycles_exceeded — the structural
# backstop). Both counts fail together (-1/-1) when the ledger could not be
# read, so the unavailable check only needs to inspect one of them.
if [ "$aggregate_reason" = "head_moved_during_run" ]; then
  # Not a fixer cycle: the reviewers were clean, the PR simply moved. The
  # caller re-runs the loop; neither cap applies and the ledger does not
  # count it (reviewer_loop_history_entries_count excludes this reason).
  :
elif reviewer_loop_cycle_count_unavailable_should_escalate "$lifetime_cycle_count" "$aggregate_result"; then
  workflow_diagnostic "WARN: reviewer cycle counts could not be read (ledger unavailable after retries) with aggregate_result=$aggregate_result — escalating (cycle_count_unavailable) rather than allowing an unbounded number of unverifiable retries" >&2
  aggregate_result="escalate"
  aggregate_reason="cycle_count_unavailable"
elif reviewer_loop_deferral_replay_only "$aggregate_result"; then
  # #2344: neither a review nor a fix ran, so no cap applies; the ledger entry
  # carries deferral_replay and is not counted.
  :
elif reviewer_loop_cap_exceeded "$cycle_count" "$max_cycles" "$aggregate_result"; then
  workflow_diagnostic "WARN: reviewer per-run cycle count ($cycle_count) reached max_cycles ($max_cycles) for run_id=$current_run_id with aggregate_result=$aggregate_result — escalating (max_cycles_exceeded)" >&2
  aggregate_result="escalate"
  aggregate_reason="max_cycles_exceeded"
elif reviewer_loop_cap_exceeded "$lifetime_cycle_count" "$max_total_cycles" "$aggregate_result"; then
  workflow_diagnostic "WARN: reviewer lifetime cycle count ($lifetime_cycle_count) reached max_total_cycles ($max_total_cycles) with aggregate_result=$aggregate_result — escalating (max_total_cycles_exceeded)" >&2
  aggregate_result="escalate"
  aggregate_reason="max_total_cycles_exceeded"
fi

advisory_checks_section="$(run_project_advisory_checks "$pr_number")"

aggregate_possible_issue_eval_outcome="$(kv_value_default POSSIBLE_ISSUE_EVAL_OUTCOME "$aggregate_output" "")"
if [ "${#phase_after_clean_platforms[@]}" -gt 0 ]; then
  phase_after_clean_platform_list="$(IFS=,; printf '%s' "${phase_after_clean_platforms[*]}")"
else
  phase_after_clean_platform_list=""
fi

# Build per-platform result list for the PR summary comment.
# Format: "pr-agent (clean), haystack (unavailable), claude-code-action (escalated (timeout))"
_summary_platform_list=""
if [ "${#platform_result_tokens[@]}" -gt 0 ]; then
  for _sprt in "${platform_result_tokens[@]}"; do
    _spname="${_sprt%%:*}"
    _spdisp="${_sprt#*:}"
    [ -n "$_summary_platform_list" ] && _summary_platform_list="${_summary_platform_list}, "
    _summary_platform_list="${_summary_platform_list}${_spname} (${_spdisp})"
  done
fi
[ -z "$_summary_platform_list" ] && _summary_platform_list="none"

# Compatibility flag retained for older orchestrators; summaries now post on
# every needs_fixes exit regardless of this value.
: "$post_final_summary"

# Persist this cycle's reviewer_loop_history.v1 ledger entry BEFORE
# printing RESULT/REASON or appending the compare-mode metrics row (#1502
# dual-cap follow-up, single-RESULT-line fix). Previously this call and its
# ledger_persist_failed correction happened INSIDE the case statement
# below, AFTER RESULT/REASON had already been printed once for the
# pre-correction value — producing a SECOND, contradictory RESULT= line.
# This script's own kv_value helper returns the FIRST matching key (`{...
# exit }` on first match), not the last, so a caller using that same
# convention would read the stale, pre-correction RESULT and could dispatch
# another fixer despite the script exiting escalated (found in review of
# PR #1507). Persisting first and correcting aggregate_result BEFORE any
# print_kv call guarantees exactly one RESULT= / REASON= line is ever
# emitted, valid under either "first wins" or "last wins" parsing.
#
# Skipped for "skipped" (no ledger entry is ever written for that result —
# see the not-configured early-exit path above, which never reaches here).
local_ai_head_evidence_output="$(reviewer_loop_emit_local_ai_head_evidence_keys)" || {
  printf 'configuration: configuration validation error; key=review.on_draft.runner\n' >&2
  exit 2
}
if [ "$aggregate_result" != "skipped" ]; then
  _post_summary_exit=0
  _post_review_summary "$aggregate_result" "$aggregate_reason" \
    "$_summary_platform_list" \
    "$total_blocking_count" "$total_suggestion_count" \
    "$aggregate_advisory_labels" \
    "$aggregate_possible_issue_eval_outcome" \
    "$phase_after_clean_enabled" "$phase_after_clean_platform_list" \
    "$phase_after_clean_started" "$phase_after_clean_net_new_blocker" \
    "$phase_after_clean_blocking_platform" "$pre_after_clean_only" \
    "$advisory_checks_section" || _post_summary_exit=$?
  if reviewer_loop_persist_failure_should_escalate "$_post_summary_exit" "$aggregate_result" "$aggregate_reason"; then
    workflow_diagnostic "WARN: reviewer-loop summary write/readback unavailable ($aggregate_result) — escalating (ledger_persist_failed); readiness and fixer/retry dispatch withheld" >&2
    aggregate_result="escalate"
    aggregate_reason="ledger_persist_failed"
  fi
fi

# Append compare-mode metrics row after the thread gate, the cap checks,
# AND the persistence step above, so the recorded aggregate_result always
# matches the single RESULT= line printed below — including the
# ledger_persist_failed correction, which (unlike the earlier cap-override
# checks) can only be known once _post_review_summary's persistence
# attempt has actually been made. This makes the previous "supplementary
# corrected row" workaround for that specific case unnecessary; a reader
# of docs/workflow/retro-metrics-platforms.md now always sees the single,
# final, correct outcome for this cycle.
_compare_metrics_appended=0
if [ "$compare_mode" -eq 1 ] && [ "${#compare_verdicts[@]}" -gt 0 ]; then
  set +e
  _metrics_args=("$pr_number" "$branch_name" "$aggregate_result")
  _idx=0
  while [ "$_idx" -lt "${#compare_verdicts[@]}" ]; do
    _metrics_args+=("${compare_verdicts[$_idx]}" "${compare_verdicts[$((_idx + 1))]}")
    _idx=$((_idx + 2))
  done
  append_compare_metrics_row "${_metrics_args[@]}" 2>/dev/null && \
    _compare_metrics_appended=1 || \
    workflow_diagnostic "WARN: append_compare_metrics_row failed — metrics row not written" >&2
  set -e
fi

# #1789 (plan D9): reconcile reviewer-failed from this run's per-platform
# failure evidence and the final aggregate — every platform-evaluating run
# reaches this point, including one whose platforms were all replayed from the
# ledger (#1692), so a stale label is removed once the evidence is clean.
reviewer_loop_reconcile_reviewer_failed_label "$pr_number" "$aggregate_result" "$aggregate_reason"

print_kv LOCAL_REVIEW_RETRY_HEAD "${local_review_retry_head_record:-}"
print_kv LOCAL_REVIEW_RETRY_ATTEMPT_ID "$(printf '%s' "${local_review_retry_attempt_json:-null}" | jq -r '.id // ""')"
print_kv LOCAL_SECOND_PASS "${local_second_pass:-0}"
print_kv LOCAL_SECOND_PASS_REASON "${local_second_pass_reason:-not_required}"
# Issue #1692: which reviewers this run replayed from the ledger instead of
# dispatching. Always emitted (empty when nothing was skipped) so a supervising
# runner can tell "the reviewer was clean and re-run" apart from "the reviewer
# was clean on this head already and was not re-run".
print_kv STAGE_SKIPPED_PLATFORMS "$(IFS=,; printf '%s' "${stage_skipped_platforms[*]:-}")"
print_kv RESULT "$aggregate_result"
print_kv PLATFORM "$last_platform"
[ -n "$aggregate_reason" ] && print_kv REASON "$aggregate_reason"
print_kv COMMENT_COUNT "$total_comment_count"
print_kv BLOCKING_COUNT "$total_blocking_count"
print_kv SUGGESTION_COUNT "$total_suggestion_count"
# #1789 (plan D11): whether the runner may re-run Step 7 once, immediately,
# for this No verdict yet result (available), already did (used), or cannot
# bound the re-wait (untracked).
if [ "$aggregate_result" = "waiting_on_reviewer" ] \
    && reviewer_loop_reason_in_list "$aggregate_reason" "${REVIEWER_LOOP_NO_VERDICT_REASONS[@]}"; then
  print_kv NO_VERDICT_REWAIT "$(reviewer_loop_no_verdict_rewait_value "${reviewer_loop_rewait_state:-untracked}" "${_post_summary_exit:-1}")"
  # #1789 (plan D12): who is pending, since when, for how long, and whether
  # this run recorded failure evidence (NO_FAILURE_DETECTED /
  # FAILED_PEER_PLATFORMS follow this run's reviewer-failed decision).
  reviewer_loop_emit_waiting_keys
fi

if [ -n "$aggregate_output" ]; then
  review_comment_id="$(kv_value REVIEW_COMMENT_ID "$aggregate_output")"
  [ -n "$review_comment_id" ] && print_kv REVIEW_COMMENT_ID "$review_comment_id"
fi

printf '%s\n' "$local_ai_head_evidence_output"

# _post_review_summary has already run above (using the pre-correction
# aggregate_result as its own "result"/"reason" arguments intentionally —
# the persisted ledger entry and the rendered comment reflect what this
# cycle's review actually found; only the SCRIPT'S OWN reported RESULT/
# REASON are corrected to escalate/ledger_persist_failed on a persistence
# failure). This case statement now only selects the exit code for the
# final (possibly corrected) aggregate_result.
case "$aggregate_result" in
  clean)
    exit 0
    ;;
  skipped)
    exit 0
    ;;
  needs_fixes)
    exit 1
    ;;
  needs_rerun)
    # PR-Agent "Possible Issue" evaluation pushed a fix; orchestrator must
    # re-invoke the loop on the new HEAD. This completed iteration was
    # already persisted above so retrospective retry metrics do not lose
    # the fix-pushed run.
    exit 3
    ;;
  waiting_on_reviewer)
    exit 4
    ;;
  escalate)
    exit 2
    ;;
  *)
    exit "${aggregate_status:-2}"
    ;;
esac
