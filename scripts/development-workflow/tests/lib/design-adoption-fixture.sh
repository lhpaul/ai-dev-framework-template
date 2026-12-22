#!/usr/bin/env bash
# design-adoption-fixture.sh — disposable repositories and a disposable
# template source for test-design-adoption-compare.sh and
# test-design-adoption-apply.sh (#2214). Sourced, never run.
#
# The template source is a local Git repository with a small synthetic
# scaffold, so the suites use no network and also run in a synced repository
# that has no scaffold. It has two versions, v0.9.0 and v0.10.0, that differ in
# the viewer pair and in the Framework sections; comparing them as text would
# give the wrong order.

set -euo pipefail

FIXTURE_LIB_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$FIXTURE_LIB_DIR/../../../.." && pwd)"
SCRIPTS_DIR="$REPO_ROOT/scripts/development-workflow"
WORK="$(CDPATH='' cd -- "$(mktemp -d)" && pwd -P)"
SCAFFOLD_DIR="template/design-scaffold/design"
TEMPLATE="$WORK/template-source"
PASS=0
FAIL=0
SKIP=0
OUT=""
RC=0

# Remove only the folder this run created: the module refuses any path that
# does not hold the marker written here, so an empty or wrong value deletes
# nothing.
printf 'design-adoption fixture\n' > "${WORK:?}/.design-adoption-fixture"
fixture_cleanup() {
  chmod -R u+rwX "${WORK:?}" 2>/dev/null || true
  python3 -I - "${WORK:?}" <<'PY'
import os
import shutil
import sys

folder = os.path.realpath(sys.argv[1])
if (os.path.isfile(os.path.join(folder, ".design-adoption-fixture"))
        and os.path.basename(folder).startswith("tmp")
        and os.path.dirname(folder) not in ("", os.sep)):
    shutil.rmtree(folder, ignore_errors=True)
PY
}
trap fixture_cleanup EXIT

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME="Adoption Test" GIT_AUTHOR_EMAIL="adoption@example.invalid"
export GIT_COMMITTER_NAME="Adoption Test" GIT_COMMITTER_EMAIL="adoption@example.invalid"
export TMPDIR="$WORK/tmp"
mkdir -p "$TMPDIR"

pass() { printf 'PASS: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() {
  printf 'FAIL: %s\n' "$1"
  printf '%s\n' "$OUT" | sed 's/^/    | /'
  FAIL=$((FAIL + 1))
}
skip() { printf 'NOT APPLICABLE: %s\n' "$1"; SKIP=$((SKIP + 1)); }

finish() {
  printf '\n%d passed, %d failed, %d not applicable\n' "$PASS" "$FAIL" "$SKIP"
  [ "$FAIL" -eq 0 ] && [ "$PASS" -gt 0 ]
}

# check <name> <command...> — passes when the command succeeds.
check() {
  local name="$1"
  shift
  if "$@"; then pass "$name"; else fail "$name"; fi
}

# has <line> — the last output has exactly this line.
has() { grep -qxF -- "$1" <<<"$OUT"; }
lacks() { ! grep -qF -- "$1" <<<"$OUT"; }
shows() { grep -qF -- "$1" <<<"$OUT"; }

# expect <name> <exit code> <line>... — the exit code and every whole line.
expect() {
  local name="$1" code="$2" line missing=""
  shift 2
  [ "$RC" = "$code" ] || missing="exit $RC instead of $code"
  for line in "$@"; do
    has "$line" || missing="$missing; no line: $line"
  done
  if [ -z "$missing" ]; then pass "$name"; else fail "$name ($missing)"; fi
}

# value <key> — the first value of a key in the last output.
value() { sed -n "s/^$1=//p" <<<"$OUT" | sed -n 1p; }

# edit <sed expression> <file> — in place, keeping the mode, with no backup file.
edit() {
  local text
  text="$(sed "$1" "$2")"
  printf '%s\n' "$text" > "$2"
}

commit_all() {
  git -C "$1" add -A
  git -C "$1" commit -q --allow-empty -m "${2:-change}"
}

# Every path, its type, mode and content, .git/index included.
snapshot() {
  (
    cd "$1"
    find . -path ./.git -prune -o -print | LC_ALL=C sort | while IFS= read -r path; do
      # shellcheck disable=SC2012
      printf '%s %s\n' "$(ls -ld -- "$path" | cut -c1-10)" "$path"
    done
    find . -path ./.git -prune -o -type f -exec cksum {} + 2>/dev/null | LC_ALL=C sort
    find . -path ./.git -prune -o -type l -exec ls -l {} + | awk '{ print $(NF-2), $NF }' | LC_ALL=C sort
    cksum .git/index
  )
}

# ── Template source ─────────────────────────────────────────────────────────

write_scaffold() { # <folder> <version text>
  local d="$1" v="$2"
  mkdir -p "$d/mockups/shared" "$d/mockups/example-app/exports"
  cat > "$d/README.md" <<DOC
# Design

<!-- TEMPLATE-OWNED-START -->
## Framework

Design framework text, version $v.
<!-- TEMPLATE-OWNED-END -->

## Project

Guidance to replace.
DOC
  cat > "$d/mockups/README.md" <<DOC
# Mockups

<!-- TEMPLATE-OWNED-START -->
## Framework

Mockups framework text, version $v.
<!-- TEMPLATE-OWNED-END -->

## Project

Guidance to replace.
DOC
  printf '{ "color": { "primary": "#2a5bd7", "surface": "#ffffff" } }\n' > "$d/tokens.json"
  printf '// viewer %s\n' "$v" > "$d/mockups/shared/viewer.js"
  printf '/* viewer %s */\n.shell { margin: 0; }\n' "$v" > "$d/mockups/shared/viewer.css"
  printf '<svg xmlns="http://www.w3.org/2000/svg"/>\n' > "$d/mockups/example-app/exports/overview.svg"
  cat > "$d/mockups/example-app/index.html" <<'DOC'
<!doctype html>
<html lang="en"><head>
<link rel="stylesheet" href="../shared/viewer.css">
<style>
/* Mirrors ../../tokens.json. */
:root { --color-primary: #2a5bd7; --color-surface: #ffffff; }
</style></head>
<body><section class="screen" id="s-home">Home</section>
<script src="../shared/viewer.js"></script></body></html>
DOC
  write_manifest "$d/mockups/example-app"
}

# write_manifest <folder> [kind] — a manifest that conforms beside its page.
write_manifest() {
  mkdir -p "$1"
  cat > "$1/mockup-manifest.js" <<DOC
window.__MOCKUP_MANIFEST__ = {
  "\$kind": "${2:-design-intent}", "\$status": "complete", "default_screen": "home",
  "frame": "browser", "navigation": [],
  "screens": [{ "screen_id": "home", "kind": "html" }]
};
DOC
}

make_template() { # <folder>
  git init -q "$1"
  write_scaffold "$1/$SCAFFOLD_DIR" "0.9.0"
  commit_all "$1" "v0.9.0"
  git -C "$1" tag v0.9.0
  write_scaffold "$1/$SCAFFOLD_DIR" "0.10.0"
  commit_all "$1" "v0.10.0"
  git -C "$1" tag v0.10.0
}

# ── Consumer repositories ───────────────────────────────────────────────────

make_base() {
  local name
  BASE="$WORK/base"
  git init -q "$BASE"
  mkdir -p "$BASE/scripts/development-workflow" "$BASE/docs/workflow/development-workflow"
  for name in workflow-lib.sh workflow-config-resolver.py mockup-manifest-verify.sh \
    mockup-manifest-verify.py design-adoption.sh design-adoption.py; do
    cp -p "$SCRIPTS_DIR/$name" "$BASE/scripts/development-workflow/"
  done
  cp "$REPO_ROOT/docs/workflow/development-workflow/mockup-framework.md" \
    "$BASE/docs/workflow/development-workflow/"
  # A planted-violation proof runs the cases against another copy of the module.
  if [ -n "${DESIGN_ADOPTION_MODULE:-}" ]; then
    cp "$DESIGN_ADOPTION_MODULE" "$BASE/scripts/development-workflow/design-adoption.py"
  fi
  printf 'schema_version: 2\n\ntemplate:\n  # kept comment\n  last_synced_version: "v0.10.0"\n' \
    > "$BASE/.ai-dev-workflow.yaml"
  commit_all "$BASE" base
}

# new_repo <name> [tree] — REPO is a consumer; "tree" adds a conforming tree.
new_repo() {
  REPO="$WORK/cases/$1"
  mkdir -p "$WORK/cases"
  cp -Rp "$BASE" "$REPO"
  if [ "${2:-}" = tree ]; then
    write_scaffold "$REPO/design" "0.10.0"
    commit_all "$REPO" tree
  fi
}

add_block() { # <repo> [root]
  {
    printf '\ndesign:\n'
    [ -z "${2:-}" ] || printf '  root: "%s"\n' "$2"
    printf '  home: product\n  kind: design-intent\n'
  } >> "$1/.ai-dev-workflow.yaml"
  commit_all "$1" block
}

# add_submodule <repo> <path> — a downloaded submodule holding one page.
add_submodule() {
  if [ ! -d "$WORK/other" ]; then
    git init -q "$WORK/other"
    printf 'page\n' > "$WORK/other/page.html"
    commit_all "$WORK/other" other
  fi
  git -C "$1" -c protocol.file.allow=always submodule --quiet add "$WORK/other" "$2"
  commit_all "$1" submodule
}

# ── Running the helper ──────────────────────────────────────────────────────

# adopt <subcommand> [args...] — runs REPO's helper on REPO.
adopt() {
  local sub="$1"
  shift
  case "$sub" in
    compare | apply) set -- --template-source "$TEMPLATE" "$@" ;;
  esac
  RC=0
  OUT="$(bash "$REPO/scripts/development-workflow/design-adoption.sh" "$sub" \
    --repo-root "$REPO" "$@" 2>&1)" || RC=$?
}

# read_only <name> <subcommand> [args...] — the same, and nothing may change.
read_only() {
  local name="$1" before
  shift
  before="$(snapshot "$REPO")"
  adopt "$@"
  if [ "$before" = "$(snapshot "$REPO")" ]; then pass "$name: nothing changed"; else
    fail "$name: the repository changed"
  fi
}

# approve <args...> — compare, then apply the same inputs with its token.
approve() {
  local token
  adopt compare "$@"
  token="$(value APPROVAL_TOKEN)"
  if [ -n "$token" ]; then
    adopt apply "$@" --approved "$token"
  else
    adopt apply "$@"
  fi
}

# The arguments of most cases, used unquoted by the suites.
# shellcheck disable=SC2034
ANSWERS="--root design --type monorepo_apps --home product --kind design-intent"
# shellcheck disable=SC2034
OPEN="--root design --type monorepo_apps"

make_template "$TEMPLATE"
make_base
