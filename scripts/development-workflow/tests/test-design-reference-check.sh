#!/usr/bin/env bash
# test-design-reference-check.sh — design-reference-check.sh (#2209) checks a
# spec's Design References section and a plan's Design Mapping section, resolves
# every declaration through mockup-manifest-verify.sh, and reports one stage
# outcome from the spec's stage decision table.
#
# Spec: docs/specs/developments/20261210090529_2209-design-references-spec-plan/
# Every case builds a disposable Git repository in mktemp -d, copies the #2206
# fixture design tree into it, writes the spec or plan inline, commits, and
# runs the check. Each run snapshots the case repository (sorted find listing
# with cksum, .git/index included) before and after and fails when anything
# changed, and stub gh, curl and wget early in PATH record any call (AC13).
# The parser edge cases E1 to E21 run from test-design-reference-check.py.
# DESIGN_REFERENCE_CHECK=<path> runs the cases against another copy of the
# check (planted-violation proofs).
#
# Usage: bash scripts/development-workflow/tests/test-design-reference-check.sh
# covers: scripts/development-workflow/design-reference-check.sh
# covers: scripts/development-workflow/design-reference-check.py
# covers: scripts/development-workflow/workflow-lib.sh
# covers: scripts/development-workflow/mockup-manifest-verify.sh
# covers: scripts/development-workflow/mockup-manifest-verify.py
# covers: scripts/development-workflow/tests/fixtures/mockup-manifest-verify/**
# covers: scripts/development-workflow/tests/test-design-reference-check.py
# duration: 60

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"
SCRIPTS_DIR="$REPO_ROOT/scripts/development-workflow"
CHECK="${DESIGN_REFERENCE_CHECK:-$SCRIPTS_DIR/design-reference-check.sh}"
MODULE="$(dirname -- "$CHECK")/design-reference-check.py"
LIB="$SCRIPTS_DIR/workflow-lib.sh"
FXD="$SCRIPT_DIR/fixtures/mockup-manifest-verify/design"
FX_INVALID="$SCRIPT_DIR/fixtures/mockup-manifest-verify/invalid-examples"

PASS=0
FAIL=0
SKIP=0
WORK_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

pass() { printf 'PASS: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'FAIL: %s\n' "$1"; FAIL=$((FAIL + 1)); }
skip() { printf 'SKIP: %s\n' "$1"; SKIP=$((SKIP + 1)); }

# ── Network stubs (AC13) ────────────────────────────────────────────────────

STUB_BIN="$WORK_DIR/stub-bin"
NET_LOG="$WORK_DIR/network-calls.log"
mkdir -p "$STUB_BIN"
: > "$NET_LOG"
for tool in gh curl wget; do
  cat > "$STUB_BIN/$tool" <<STUB
#!/usr/bin/env bash
printf '%s %s\n' "$tool" "\$*" >> "$NET_LOG"
exit 97
STUB
  chmod +x "$STUB_BIN/$tool"
done

export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME="Design Check Test" GIT_AUTHOR_EMAIL="design-check@example.invalid"
export GIT_COMMITTER_NAME="Design Check Test" GIT_COMMITTER_EMAIL="design-check@example.invalid"

# ── Disposable repositories ─────────────────────────────────────────────────

DEV="docs/specs/developments/20260101000000_9-x"
SPEC="$DEV/1_9-x_specs.md"
PLAN="$DEV/2_9-x_implementation-plan.md"
PAGE="../../../../design/mockups/intent-app/index.html"

KNOWLEDGE_CONFIG='design:
  home: knowledge
  kind: design-intent'

# new_repo <name> [config-text] — prints the repository path.
new_repo() {
  local name="$1" config="${2-$KNOWLEDGE_CONFIG}" repo
  repo="$WORK_DIR/cases/$name"
  mkdir -p "$repo/$DEV"
  git -C "$repo" init -q
  cp -R "$FXD" "$repo/design"
  if [ -n "$config" ]; then
    printf '%s\n' "$config" > "$repo/.ai-dev-workflow.yaml"
  fi
  commit_all "$repo" "base"
  printf '%s\n' "$repo"
}

commit_all() {
  git -C "$1" add -A
  git -C "$1" commit -q --allow-empty -m "$2"
}

# write_doc <repo> <path> <heading> <body>
write_doc() {
  mkdir -p "$(dirname -- "$1/$2")"
  printf '# Document\n\n## Overview\n\nText.\n\n%s\n\n%s\n\n## Statuses\n\nNone.\n' "$3" "$4" > "$1/$2"
}

SPEC_HEAD='| Mockup | Screen id | State id | Link | What changes |
| --- | --- | --- | --- | --- |'
PLAN_HEAD='| Mockup | Screen id | State id | Link | Implementation paths | Tasks |
| --- | --- | --- | --- | --- | --- |'

# srow <mockup> <screen> <state> <fragment> [page] — one spec row.
srow() {
  printf '| %s | %s | %s | [open](%s#%s) | changes |\n' "$1" "$2" "$3" "${5:-$PAGE}" "$4"
}

# prow <mockup> <screen> <state> <fragment> <paths> <tasks> — one plan row.
prow() {
  printf '| %s | %s | %s | [open](%s#%s) | %s | %s |\n' "$1" "$2" "$3" "$PAGE" "$4" "$5" "$6"
}

ROW_LOGIN="$(srow mockups/intent-app login-email invalid 'screen=login-email&state=invalid')"
ROW_HOME="$(srow mockups/intent-app home 'whole screen' 'screen=home')"
PROW_LOGIN="$(prow mockups/intent-app login-email invalid 'screen=login-email&state=invalid' src/login.tsx 'Task 2')"
PROW_HOME="$(prow mockups/intent-app home '' 'screen=home' src/home.tsx 'Task 3')"

# ── Running the check ───────────────────────────────────────────────────────

snapshot() {
  (cd "$1" && find . -print | LC_ALL=C sort && find . -type f -exec cksum {} + | LC_ALL=C sort)
}

OUT=""
ERR=""
RC=0
# run_in <repo> <args...> — runs the check from inside the repository.
run_in() {
  local repo="$1" before after
  shift
  before="$(snapshot "$repo")"
  : > "$WORK_DIR/stderr"
  OUT="$(cd "$repo" && PATH="$STUB_BIN:$PATH" bash "$CHECK" "$@" 2>"$WORK_DIR/stderr")" && RC=0 || RC=$?
  ERR="$(cat "$WORK_DIR/stderr")"
  after="$(snapshot "$repo")"
  if [ "$before" != "$after" ]; then
    fail "AC13 the check changed a file in $(basename -- "$repo") ($*)"
  fi
}

value() {
  printf '%s\n' "$OUT" | sed -n "s/^$1=//p" | sed -n 1p
}

count() {
  printf '%s\n' "$OUT" | grep -c "^$1=" || true
}

expect() {
  local name="$1" outcome="$2" rc="$3"
  if [ "$(value DESIGN_REFERENCES)" = "$outcome" ] && [ "$RC" = "$rc" ]; then
    pass "$name"
  else
    fail "$name - expected $outcome exit $rc, got $(value DESIGN_REFERENCES) exit $RC"
    printf '%s\n%s\n' "$OUT" "$ERR" | sed 's/^/    /'
  fi
}

expect_eq() {
  local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then
    pass "$name"
  else
    fail "$name - expected '$want', got '$got'"
  fi
}

expect_exit2() {
  local name="$1"
  if [ "$RC" = 2 ] && [ -z "$OUT" ] && [ -n "$ERR" ]; then
    pass "$name"
  else
    fail "$name - expected exit 2 with empty stdout, got exit $RC"
    printf '%s\n%s\n' "$OUT" "$ERR" | sed 's/^/    /'
  fi
}

has_line() {
  printf '%s\n' "$OUT" | grep -Fqx -- "$1"
}

# ── Parser unit tests ───────────────────────────────────────────────────────

if python3 -I -B "$SCRIPT_DIR/test-design-reference-check.py" >"$WORK_DIR/unit.log" 2>&1; then
  pass "parser edge cases E1-E21 (test-design-reference-check.py)"
else
  fail "parser edge cases E1-E21 (test-design-reference-check.py)"
  sed 's/^/    /' "$WORK_DIR/unit.log"
fi

# ── Configuration outcomes (AC9, AC10, AC14) ────────────────────────────────

if [ "$(bash -c 'source "$1"; workflow_template_is_template "$2"' _ "$LIB" "$REPO_ROOT/.ai-dev-workflow.yaml")" = "true" ]; then
  template_spec="docs/specs/developments/20261210090529_2209-design-references-spec-plan/1_2209-design-references-spec-plan_specs.md"
  OUT="$(bash "$CHECK" spec "$REPO_ROOT/$template_spec")" && RC=0 || RC=$?
  expect "T-template the template repository answers Not applicable" not_applicable 0
else
  skip "T-template: not the template repository (template.is_template is not true)"
fi

R="$(new_repo not-opted-in "")"
write_doc "$R" "$SPEC" "## UX Rules" "None."
run_in "$R" spec "$SPEC"
expect "AC9 not opted in answers Not applicable" not_applicable 0
expect_eq "AC9 not opted in prints only the always keys" \
  "DESIGN_REFERENCES DESIGN_REFERENCES_LABEL STAGE DOCUMENT CHECKED_HEAD CHECKED_CLEAN" \
  "$(printf '%s\n' "$OUT" | sed 's/=.*//' | tr '\n' ' ' | sed 's/ $//')"
printf '\377\376 not utf-8\n' > "$R/$DEV/2_9-x_implementation-plan.md"
cp "$R/$SPEC" "$R/$DEV/1_9-x_specs.doc.md"
commit_all "$R" "not read when not opted in"
run_in "$R" plan "$PLAN"
expect "AC9 not opted in never reads the document or looks for its spec" not_applicable 0

R="$(new_repo invalid 'design:
  home: nowhere
  root: /abs')"
write_doc "$R" "$SPEC" "## UX Rules" "None."
commit_all "$R" "spec"
run_in "$R" spec "$SPEC"
expect "AC10 invalid block answers Invalid configuration" invalid_configuration 1
expect_eq "AC10 every block problem is named" "3 3" "$(value DESIGN_PROBLEM_COUNT) $(count DESIGN_PROBLEM)"
optin_problems="$(bash -c 'source "$1"; workflow_design_opt_in "$2"' _ "$LIB" "$R" | grep '^DESIGN_PROBLEM')"
expect_eq "AC10 problem lines pass through unchanged" "$optin_problems" "$(printf '%s\n' "$OUT" | grep '^DESIGN_PROBLEM')"

# ── Spec stage (AC1, AC2, AC3) ──────────────────────────────────────────────

R="$(new_repo spec-ok)"
write_doc "$R" "$SPEC" "## Design References" "$SPEC_HEAD
$ROW_LOGIN
$ROW_HOME"
commit_all "$R" "spec"
run_in "$R" spec "$SPEC"
expect "AC1 resolving declarations answer All references resolve" resolved 0
expect_eq "AC1 every declaration is named Resolves" "2 resolves resolves" \
  "$(value DECLARATION_COUNT) $(value DECLARATION_1_RESULT) $(value DECLARATION_2_RESULT)"
expect_eq "AC1 declarations are listed by mockup, screen and state" \
  "mockups/intent-app login-email invalid|mockups/intent-app home whole screen" \
  "$(value DECLARATION_1)|$(value DECLARATION_2)"
expect_eq "BR8 CHECKED_HEAD is the committed head" "$(git -C "$R" rev-parse HEAD)" "$(value CHECKED_HEAD)"
expect_eq "BR8 CHECKED_CLEAN is true on a committed head" true "$(value CHECKED_CLEAN)"
expect_eq "opted-in keys report the design root and home" "design/ knowledge" "$(value DESIGN_ROOT) $(value DESIGN_HOME)"
if [ -x /bin/bash ]; then
  OUT="$(cd "$R" && /bin/bash "$CHECK" spec "$SPEC")" && RC=0 || RC=$?
  expect "AC1 under /bin/bash ($(/bin/bash -c 'printf %s "$BASH_VERSION"'))" resolved 0
fi

# Head currency (BR8): an uncommitted configuration change makes the result unclean.
printf '# local edit\n' >> "$R/.ai-dev-workflow.yaml"
run_in "$R" spec "$SPEC"
expect_eq "BR8 an uncommitted .ai-dev-workflow.yaml edit gives CHECKED_CLEAN=false" false "$(value CHECKED_CLEAN)"
git -C "$R" checkout -q -- .ai-dev-workflow.yaml
printf 'other: 1\n' > "$R/.ai-dev-workflow.yaml"
run_in "$R" spec "$SPEC"
expect "BR8 a removed design block answers Not applicable" not_applicable 0
expect_eq "BR8 a removed design block is still reported unclean" false "$(value CHECKED_CLEAN)"
git -C "$R" checkout -q -- .ai-dev-workflow.yaml
run_in "$R" spec "$SPEC"
expect_eq "BR8 reverting the configuration gives CHECKED_CLEAN=true" true "$(value CHECKED_CLEAN)"
printf '# committed edit\n' >> "$R/.ai-dev-workflow.yaml"
commit_all "$R" "config"
run_in "$R" spec "$SPEC"
expect_eq "BR8 committing the configuration gives CHECKED_CLEAN=true" true "$(value CHECKED_CLEAN)"
printf '\nMore text.\n' >> "$R/$SPEC"
run_in "$R" spec "$SPEC"
expect_eq "BR8 an uncommitted document edit gives CHECKED_CLEAN=false" false "$(value CHECKED_CLEAN)"

# AC2: every broken kind in one run (BR6).
R="$(new_repo spec-broken)"
mkdir -p "$R/design/mockups/bad-app"
cp "$FX_INVALID/several-problems.js" "$R/design/mockups/bad-app/mockup-manifest.js"
printf '<!doctype html>\n' > "$R/design/mockups/bad-app/index.html"
BAD_PAGE="../../../../design/mockups/bad-app/index.html"
MISSING_PAGE="../../../../design/mockups/missing-app/index.html"
write_doc "$R" "$SPEC" "## Design References" "$SPEC_HEAD
$ROW_LOGIN
$(srow mockups/intent-app nope '' 'screen=nope')
$(srow mockups/intent-app login-email locked 'screen=login-email&state=locked')
$(srow mockups/intent-app home x 'screen=home&state=x')
$(srow mockups/bad-app home '' 'screen=home' "$BAD_PAGE")
$(srow mockups/missing-app home '' 'screen=home' "$MISSING_PAGE")
| | home | | [open]($PAGE#screen=home) | no mockup |
| mockups/intent-app | | | [open]($PAGE#screen=home) | no screen |
$(srow mockups/intent-app login-email 'empty, invalid' 'screen=login-email&state=empty')
| mockups/intent-app | home | | no link here | no link |
$(srow mockups/intent-app home '' 'screen=home' ../../../../design/mockups/repro-app/index.html)
$(srow mockups/intent-app home '' 'screen=login-email')
$(srow mockups/intent-app login-email invalid 'screen=login-email&state=empty')
$(srow mockups/intent-app login-email invalid 'screen=login-email&state=invalid&viewport=phone')
$(srow mockups/intent-app login-email invalid 'state=invalid&screen=login-email')"
commit_all "$R" "spec"
run_in "$R" spec "$SPEC"
expect "AC2 broken declarations answer Broken references" broken 1
expect_eq "AC2 BR6 every broken declaration is named in one run" "15 14 14" \
  "$(value DECLARATION_COUNT) $(value ACTION_COUNT) $(count ACTION)"
expect_eq "AC2 the resolving declaration is still Resolves" resolves "$(value DECLARATION_1_RESULT)"
expect_eq "AC2 unknown screen" "does_not_resolve|unknown screen" "$(value DECLARATION_2_RESULT)|$(value DECLARATION_2_DETAIL)"
expect_eq "AC2 unknown state" "does_not_resolve|unknown state" "$(value DECLARATION_3_RESULT)|$(value DECLARATION_3_DETAIL)"
expect_eq "AC2 a state on a screen without states" "does_not_resolve|unknown state" "$(value DECLARATION_4_RESULT)|$(value DECLARATION_4_DETAIL)"
expect_eq "AC2 a non-conforming manifest" "cannot_check|manifest does not conform" "$(value DECLARATION_5_RESULT)|$(value DECLARATION_5_DETAIL)"
expect_eq "AC2 a missing manifest" "cannot_check" "$(value DECLARATION_6_RESULT)"
expect_eq "AC2 no mockup" "malformed|no mockup" "$(value DECLARATION_7_RESULT)|$(value DECLARATION_7_DETAIL)"
expect_eq "AC2 no screen" "malformed|no screen" "$(value DECLARATION_8_RESULT)|$(value DECLARATION_8_DETAIL)"
expect_eq "AC2 more than one state" "malformed|more than one state" "$(value DECLARATION_9_RESULT)|$(value DECLARATION_9_DETAIL)"
expect_eq "AC2 no link" "malformed|no link" "$(value DECLARATION_10_RESULT)|$(value DECLARATION_10_DETAIL)"
expect_eq "AC2 a link naming a different mockup" "malformed|link path does not open design/mockups/intent-app/index.html" \
  "$(value DECLARATION_11_RESULT)|$(value DECLARATION_11_DETAIL)"
expect_eq "AC2 a link naming a different screen" "malformed|link fragment is not #screen=home" \
  "$(value DECLARATION_12_RESULT)|$(value DECLARATION_12_DETAIL)"
expect_eq "AC2 a link naming a different state" "malformed" "$(value DECLARATION_13_RESULT)"
expect_eq "AC2 a link carrying another key" "malformed" "$(value DECLARATION_14_RESULT)"
expect_eq "AC2 reversed link keys" "malformed|link keys out of order: expected #screen=login-email&state=invalid" \
  "$(value DECLARATION_15_RESULT)|$(value DECLARATION_15_DETAIL)"
if has_line "ACTION=$SPEC: mockups/intent-app nope whole screen: unknown screen; Does not resolve; fix the declaration, or add the screen or state to the mockup and manifest" &&
  has_line "ACTION=$SPEC: mockups/bad-app home whole screen: manifest does not conform; Cannot check; fix the manifest" &&
  has_line "ACTION=$SPEC: mockups/intent-app login-email invalid: link keys out of order: expected #screen=login-email&state=invalid; Malformed; correct the declaration"; then
  pass "AC2 ACTION lines name the document, declaration, problem, label and action"
else
  fail "AC2 ACTION lines name the document, declaration, problem, label and action"
  printf '%s\n' "$OUT" | grep '^ACTION=' | sed 's/^/    /'
fi

# AC3: section states.
R="$(new_repo spec-sections)"
section_case() {
  local name="$1" heading="$2" body="$3" outcome="$4" rc="$5" section="$6"
  write_doc "$R" "$SPEC" "$heading" "$body"
  commit_all "$R" "$name"
  run_in "$R" spec "$SPEC"
  expect "AC3 $name" "$outcome" "$rc"
  expect_eq "AC3 $name SECTION" "$section" "$(value SECTION)"
}
section_case "no section is Section missing" "## UX Rules" "None." section_missing 1 missing
section_case "an empty section is Section missing" "## Design References" "Nothing yet." section_missing 1 empty
section_case "rows and a statement are Section missing" "## Design References" "$SPEC_HEAD
$ROW_LOGIN

No screens affected." section_missing 1 both
section_case "a duplicate section is Section missing" "## Design References" "No screens affected.

## Design References

No screens affected." section_missing 1 duplicate
section_case "an unrecognized table is Section missing" "## Design References" "| Mockup | Screen | State | Link | What changes |
| --- | --- | --- | --- | --- |
$ROW_LOGIN" section_missing 1 unrecognized_table
section_case "a statement answers No screens affected" "## Design References" "No screens affected. Workflow tooling only." no_screens 0 present
expect_eq "AC3 a statement has zero declarations" 0 "$(value DECLARATION_COUNT)"

# Design root at the repository root (root: .).
R="$(new_repo root-dot 'design:
  home: knowledge
  kind: design-intent
  root: .')"
git -C "$R" mv -k design/mockups mockups
git -C "$R" mv -k design/tokens.json tokens.json
write_doc "$R" "$SPEC" "## Design References" "$SPEC_HEAD
$(srow mockups/intent-app home '' 'screen=home' ../../../../mockups/intent-app/index.html)"
commit_all "$R" "root dot"
run_in "$R" spec "$SPEC"
expect "root . resolves links against the repository root" resolved 0

# ── Plan stage (AC6, AC7, AC8) ──────────────────────────────────────────────

R="$(new_repo plan)"
write_doc "$R" "$SPEC" "## Design References" "$SPEC_HEAD
$ROW_LOGIN
$ROW_HOME"
commit_all "$R" "spec"
plan_case() {
  local name="$1" heading="$2" body="$3" outcome="$4" rc="$5"
  write_doc "$R" "$PLAN" "$heading" "$body"
  commit_all "$R" "$name"
  run_in "$R" plan "$PLAN"
  expect "$name" "$outcome" "$rc"
}
plan_case "AC6 a plan with no mapping section is Section missing" "## Testing" "None." section_missing 1
expect_eq "AC6 the plan names its spec" "$SPEC" "$(value SPEC_DOCUMENT)"
plan_case "AC6 an empty mapping section is Section missing" "## Design Mapping" "TBD." section_missing 1
plan_case "AC6 a mapping with rows and a statement is Section missing" "## Design Mapping" "$PLAN_HEAD
$PROW_LOGIN

No screens affected." section_missing 1
plan_case "AC6 a missing declaration is Mapping incomplete" "## Design Mapping" "$PLAN_HEAD
$PROW_LOGIN" mapping_incomplete 1
if has_line "ACTION=$PLAN: mockups/intent-app home whole screen: not mapped; Mapping incomplete; map it with paths and tasks"; then
  pass "AC6 the unmapped declaration is named"
else
  fail "AC6 the unmapped declaration is named"
fi
plan_case "AC6 an empty Tasks cell is Mapping incomplete" "## Design Mapping" "$PLAN_HEAD
$PROW_LOGIN
$(prow mockups/intent-app home '' 'screen=home' src/home.tsx '—')" mapping_incomplete 1
plan_case "AC6 an empty Implementation paths cell is Mapping incomplete" "## Design Mapping" "$PLAN_HEAD
$PROW_LOGIN
$(prow mockups/intent-app home '' 'screen=home' 'TBD' 'Task 3')" mapping_incomplete 1
plan_case "AC6 an undeclared mapping row is Undeclared reference" "## Design Mapping" "$PLAN_HEAD
$PROW_LOGIN
$PROW_HOME
$(prow mockups/intent-app login-code '' 'screen=login-code' src/code.tsx 'Task 4')" undeclared_reference 1
if has_line "ACTION=$PLAN: mockups/intent-app login-code whole screen: not declared in the spec; Undeclared reference; amend the spec to declare it"; then
  pass "AC6 the undeclared row asks for a spec amendment"
else
  fail "AC6 the undeclared row asks for a spec amendment"
fi
plan_case "row 4 before row 5: an undeclared and unresolvable row is Broken references" "## Design Mapping" "$PLAN_HEAD
$PROW_LOGIN
$PROW_HOME
$(prow mockups/intent-app nope '' 'screen=nope' src/nope.tsx 'Task 4')" broken 1
plan_case "AC6 a complete mapping answers All references resolve" "## Design Mapping" "$PLAN_HEAD
$PROW_LOGIN
$PROW_HOME" resolved 0
expect_eq "AC6 a complete mapping names both declarations" 2 "$(value DECLARATION_COUNT)"

# AC8: the manifest at the plan head decides.
python3 -I -B - "$R/design/mockups/intent-app/mockup-manifest.js" <<'PY'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
start = text.index('        {\n          "state_id": "invalid"')
end = text.index("}", text.index('"title": "Sign in - check your email"')) + 1
text = text[:start].rstrip().rstrip(",") + "\n" + text[end:].lstrip(",")
open(path, "w", encoding="utf-8").write(text)
PY
commit_all "$R" "drop invalid state"
run_in "$R" plan "$PLAN"
expect "AC8 a state removed after the spec merged is Broken references at plan time" broken 1
expect_eq "AC8 the removed state is unknown" "does_not_resolve|unknown state" \
  "$(value DECLARATION_1_RESULT)|$(value DECLARATION_1_DETAIL)"

# Spec states no screens; spec without a section.
R="$(new_repo plan-no-screens)"
write_doc "$R" "$SPEC" "## Design References" "No screens affected."
write_doc "$R" "$PLAN" "## Design Mapping" "No screens affected."
commit_all "$R" "docs"
run_in "$R" plan "$PLAN"
expect "AC6 a plan and spec that both state no screens answer No screens affected" no_screens 0
write_doc "$R" "$SPEC" "## UX Rules" "Merged before the opt-in."
commit_all "$R" "spec without section"
run_in "$R" plan "$PLAN"
expect "a spec without a section and a no-screen plan answer No screens affected" no_screens 0
write_doc "$R" "$PLAN" "## Design Mapping" "$PLAN_HEAD
$PROW_HOME"
commit_all "$R" "plan maps a screen"
run_in "$R" plan "$PLAN"
expect "D7 a spec without a section declares nothing, so a mapped screen is Undeclared reference" undeclared_reference 1
write_doc "$R" "$SPEC" "## Design References" "$SPEC_HEAD
$ROW_HOME"
write_doc "$R" "$PLAN" "## Design Mapping" "No screens affected."
commit_all "$R" "plan omits"
run_in "$R" plan "$PLAN"
expect "a no-screen plan whose spec declares a screen is Mapping incomplete" mapping_incomplete 1

# AC7: refactor plans declare for themselves.
R="$(new_repo refactor)"
REFACTOR_PLAN="docs/specs/developments/20260101000001_10-y/2_10-y_implementation-plan.md"
write_doc "$R" "$REFACTOR_PLAN" "## Design Mapping" "$PLAN_HEAD
$PROW_LOGIN
$PROW_HOME"
commit_all "$R" "refactor plan"
run_in "$R" plan "$REFACTOR_PLAN"
expect "AC7 a complete refactor plan answers All references resolve" resolved 0
expect_eq "AC7 a refactor plan has no spec" none "$(value SPEC_DOCUMENT)"
write_doc "$R" "$REFACTOR_PLAN" "## Design Mapping" "$PLAN_HEAD
$PROW_LOGIN
$(prow mockups/intent-app home '' 'screen=home' src/home.tsx 'N/A')"
commit_all "$R" "refactor empty task"
run_in "$R" plan "$REFACTOR_PLAN"
expect "AC7 a refactor plan with an empty task cell is Mapping incomplete" mapping_incomplete 1
write_doc "$R" "$REFACTOR_PLAN" "## Design Mapping" "$PLAN_HEAD
$(prow mockups/intent-app nope '' 'screen=nope' src/x.tsx 'Task 1')"
commit_all "$R" "refactor broken"
run_in "$R" plan "$REFACTOR_PLAN"
expect "AC7 a refactor plan declaration that does not resolve is Broken references" broken 1

# ── Caller and environment errors (exit 2) ──────────────────────────────────

R="$(new_repo errors)"
write_doc "$R" "$SPEC" "## Design References" "No screens affected."
commit_all "$R" "spec"
run_in "$R"
expect_exit2 "exit 2 with no subcommand"
run_in "$R" review "$SPEC"
expect_exit2 "exit 2 for an unknown subcommand"
run_in "$R" spec "$DEV/missing.md"
expect_exit2 "exit 2 for a missing document"
OTHER="$WORK_DIR/cases/other-root"
mkdir -p "$OTHER"
run_in "$R" spec "$SPEC" --repo-root "$OTHER"
expect_exit2 "exit 2 for a document outside the root"
printf '\377\376 not utf-8\n' > "$R/$DEV/1_9-x_specs.md"
commit_all "$R" "binary spec"
run_in "$R" spec "$SPEC"
expect_exit2 "exit 2 for a non-UTF-8 document when opted in"
write_doc "$R" "$SPEC" "## Design References" "No screens affected."
cp "$R/$SPEC" "$R/$DEV/1_9-x_specs.doc.md"
write_doc "$R" "$PLAN" "## Design Mapping" "No screens affected."
commit_all "$R" "two specs"
run_in "$R" plan "$PLAN"
expect_exit2 "exit 2 for more than one spec beside a plan when opted in"
NO_PY_BIN="$WORK_DIR/no-python-bin"
mkdir -p "$NO_PY_BIN"
for tool in git dirname bash env cat sed; do
  if command -v "$tool" >/dev/null 2>&1; then
    ln -s "$(command -v "$tool")" "$NO_PY_BIN/$tool"
  fi
done
OUT="$(cd "$R" && PATH="$NO_PY_BIN" "$NO_PY_BIN/bash" "$CHECK" spec "$SPEC" 2>"$WORK_DIR/stderr")" && RC=0 || RC=$?
ERR="$(cat "$WORK_DIR/stderr")"
expect_exit2 "exit 2 when python3 is missing"
STUB_VERIFY="$WORK_DIR/verify-exit-2.sh"
printf '#!/usr/bin/env bash\nexit 2\n' > "$STUB_VERIFY"
write_doc "$R" "$SPEC" "## Design References" "$SPEC_HEAD
$ROW_HOME"
rm -f "$R/$DEV/1_9-x_specs.doc.md" "$R/$PLAN"
commit_all "$R" "one spec"
OUT="$(cd "$R" && printf 'DESIGN_OPT_IN=opted_in\nDESIGN_ROOT=design/\nDESIGN_HOME=knowledge\nDESIGN_ROOT_PREFIX=design/\n' |
  python3 -I -B "$MODULE" spec "$SPEC" --repo-root "$R" --verify "$STUB_VERIFY" 2>"$WORK_DIR/stderr")" && RC=0 || RC=$?
ERR="$(cat "$WORK_DIR/stderr")"
expect_exit2 "exit 2 when the verify script exits 2"
OUT="$(cd "$R" && printf '' | python3 -I -B "$MODULE" spec "$SPEC" --repo-root "$R" \
  --verify "$SCRIPTS_DIR/mockup-manifest-verify.sh" 2>"$WORK_DIR/stderr")" && RC=0 || RC=$?
ERR="$(cat "$WORK_DIR/stderr")"
expect_exit2 "exit 2 when the opt-in read gave no outcome"

# ── Safety (AC13) ───────────────────────────────────────────────────────────

if [ -s "$NET_LOG" ]; then
  fail "AC13 no network tool was called"
  sed 's/^/    /' "$NET_LOG"
else
  pass "AC13 no network tool was called"
fi

imports="$(python3 -I -B - "$MODULE" <<'PY'
import ast
import sys

allowed = {"os", "posixpath", "re", "subprocess", "sys"}
banned = {"socket", "http", "urllib", "ssl", "ftplib"}
tree = ast.parse(open(sys.argv[1], encoding="utf-8").read())
names = set()
for node in ast.walk(tree):
    if isinstance(node, ast.Import):
        names.update(alias.name.split(".")[0] for alias in node.names)
    elif isinstance(node, ast.ImportFrom):
        names.add((node.module or "").split(".")[0])
    elif isinstance(node, ast.Call) and getattr(node.func, "id", "") == "__import__":
        names.add("__import__")
bad = sorted(names - allowed) + sorted(names & banned)
print(" ".join(bad) if bad else "ok")
PY
)"
expect_eq "AC13 the module imports only allowlisted standard-library modules" ok "$imports"

printf '\nPassed: %s  Failed: %s  Skipped: %s\n' "$PASS" "$FAIL" "$SKIP"
[ "$FAIL" -eq 0 ]
