#!/usr/bin/env bash
# test-design-adoption-apply.sh — the writing half of design-adoption.sh
# (#2214): the approved write, the exit check, every failure with its restore,
# the viewer change and the starter tree.
#
# Spec and plan: docs/specs/developments/20261217111849_2214-mockup-framework-adoption/
# Every case runs on a disposable repository with a disposable template source
# (tests/lib/design-adoption-fixture.sh). A failed run must leave the snapshot
# taken before it: every path, mode, content and the Git index.
# DESIGN_ADOPTION_MODULE=<path> runs the cases against another copy of the
# module (planted-violation proofs).
#
# Usage: bash scripts/development-workflow/tests/test-design-adoption-apply.sh
# covers: scripts/development-workflow/design-adoption.sh
# covers: scripts/development-workflow/design-adoption.py
# covers: scripts/development-workflow/tests/lib/design-adoption-fixture.sh
# covers: scripts/development-workflow/mockup-manifest-verify.*
# covers: docs/workflow/setup/protocol.md
# covers: template/design-scaffold/design/**
# duration: 60

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck source=scripts/development-workflow/tests/lib/design-adoption-fixture.sh
source "$SCRIPT_DIR/lib/design-adoption-fixture.sh"
CFG=.ai-dev-workflow.yaml
VERIFY=scripts/development-workflow/mockup-manifest-verify.sh
OLD="$WORK/old-viewer"
write_scaffold "$OLD" "0.9.0"
STARTER="--accept-change --product Shop --apps web"

changed_files() { git -C "$REPO" status --porcelain --untracked-files=all | cut -c4- | LC_ALL=C sort | tr '\n' ' '; }
# only_changed <name> <files...> — Git sees exactly these changes.
only_changed() {
  local name="$1"
  shift
  check "$name: only the expected files changed" test "$(changed_files)" = "$*${*:+ }"
}
no_block() { ! grep -q '^design:' "$REPO/$CFG"; }

# failed_run <name> <cause text> — the last run is Not completed and restored BEFORE.
failed_run() {
  check "$1: Not completed" has "ADOPTION_OUTCOME=not_completed"
  check "$1: the cause is named" shows "$2"
  check "$1: everything is as before the run" test "$BEFORE" = "$(snapshot "$REPO")"
}

# stub_verify <shell code> — the verify script runs this code first; `exit`
# there replaces the real answer, otherwise the real script answers.
stub_verify() {
  mv "$REPO/$VERIFY" "$REPO/${VERIFY%.sh}-real.sh"
  {
    printf '#!/usr/bin/env bash\n%s\n' "$1"
    # shellcheck disable=SC2016
    printf 'here="$(cd "$(dirname "$0")" && pwd)"\n'
    # shellcheck disable=SC2016
    printf 'sed "s/-real//" "$here/mockup-manifest-verify-real.sh" >/dev/null\n'
    # shellcheck disable=SC2016
    printf 'exec bash "$here/mockup-manifest-verify-real.sh" "$@"\n'
  } > "$REPO/$VERIFY"
  commit_all "$REPO" stub
}

# ── The block (AC9, AC10, AC12) ─────────────────────────────────────────────

new_repo adopt tree
chmod 600 "$REPO/$CFG"
cp "$REPO/$CFG" "$WORK/config"
# shellcheck disable=SC2086
approve $ANSWERS
expect "a conforming tree is Adopted" 0 "ADOPTION_OUTCOME=adopted" "ADOPTION_LABEL=Adopted" \
  "OPT_IN_CHECK_LABEL=Opted in" "DESIGN_HOME_LABEL=Product repository" \
  "DESIGN_KIND_LABEL=Design intent" "TREE_CHECK_LABEL=Conforms" "CHANGED_FILE=$CFG"
only_changed "adopted" "$CFG"
check "every earlier byte of the configuration is kept" \
  test "$(head -c "$(wc -c < "$WORK/config")" "$REPO/$CFG")" = "$(cat "$WORK/config")"
# shellcheck disable=SC2012
check "the configuration keeps its mode" test "$(ls -l "$REPO/$CFG" | cut -c1-10)" = "-rw-------"
check "the default root is not written" lacks "root:"
check "nothing is left in the temporary folder" test -z "$(ls -A "$TMPDIR")"

new_repo other-kind tree
approve --root design --type monorepo_apps --home product --kind reproduction
expect "a manifest of the other kind is no difference" 0 "ADOPTION_OUTCOME=adopted" \
  "DESIGN_KIND_LABEL=Reproduction"

new_repo other-root
write_scaffold "$REPO/ui/design" "0.10.0"
printf 'schema_version: 2' > "$REPO/$CFG"
commit_all "$REPO" root
approve --root 'ui\design' --type monorepo_apps --home product --kind design-intent
expect "another root is written and reported" 0 "ADOPTION_OUTCOME=adopted" "DESIGN_ROOT=ui/design" \
  "VIEWER_RESULT=not_available"
check "as a quoted value" grep -qx '  root: "ui/design"' "$REPO/$CFG"

new_repo root-dot
write_scaffold "$REPO" "0.10.0"
git -C "$REPO" rm -q "$CFG"
commit_all "$REPO" root
approve --root . --type monorepo_apps --home product --kind design-intent
expect "the repository root, with no configuration file" 0 "ADOPTION_OUTCOME=adopted" "DESIGN_ROOT=."
only_changed "a configuration is created" "$CFG"
check "with its schema version" test "$(sed -n 1p "$REPO/$CFG")" = "schema_version: 2"

# ── Pending differences (AC6, AC8, AC11, AC14) ──────────────────────────────

new_repo pending tree
mkdir -p "$REPO/design/mockups/bad"
printf 'window.__MOCKUP_MANIFEST__ = { a: 1 };\n' > "$REPO/design/mockups/bad/mockup-manifest.js"
commit_all "$REPO" bad
BEFORE="$(snapshot "$REPO")"
# shellcheck disable=SC2086
adopt compare $ANSWERS
expect "compare already gives the outcome when nothing can be written" 1 \
  "ADOPTION_OUTCOME=pending_differences" "WRITE_COUNT=0" "BLOCK_WRITE=no"
# shellcheck disable=SC2086
approve $ANSWERS
expect "apply gives the same outcome" 1 "ADOPTION_OUTCOME=pending_differences" \
  "ADOPTION_LABEL=Pending differences"
check "no block and no manifest changed" test "$BEFORE" = "$(snapshot "$REPO")"
write_manifest "$REPO/design/mockups/bad"
cp "$REPO/design/mockups/example-app/index.html" "$REPO/design/mockups/bad/"
commit_all "$REPO" corrected
# shellcheck disable=SC2086
approve $ANSWERS
expect "after the correction it is Adopted" 0 "ADOPTION_OUTCOME=adopted"
commit_all "$REPO" adopted

BEFORE="$(snapshot "$REPO")"
approve --type monorepo_apps
expect "a second run is Already adopted" 0 "ADOPTION_OUTCOME=already_adopted" \
  "ADOPTION_LABEL=Already adopted" "TREE_CHECK=conforms"
approve --type unknown
expect "also when the type was not confirmed" 0 "ADOPTION_OUTCOME=already_adopted"
check "and changes nothing" test "$BEFORE" = "$(snapshot "$REPO")"
printf 'broken\n' > "$REPO/design/mockups/bad/mockup-manifest.js"
approve --type monorepo_apps
expect "an adopted tree that stops conforming" 1 "ADOPTION_OUTCOME=pending_differences" \
  "OPT_IN_CHECK=opted_in" "TREE_CHECK=does_not_conform"

new_repo pending-root
add_block "$REPO" file
touch "$REPO/file"
approve --type single_app
expect "a bad design root of an adopted repository" 1 "ADOPTION_OUTCOME=pending_differences"

new_repo layout tree
git -C "$REPO" rm -q design/mockups/README.md
edit 's/framework text/edited/' "$REPO/design/README.md"
commit_all "$REPO" layout
# shellcheck disable=SC2086
approve $ANSWERS
expect "layout differences do not block Adopted" 0 "ADOPTION_OUTCOME=adopted" "LAYOUT_COUNT=2"

# ── The starter tree (AC13, AC14, AC20, AC23) ───────────────────────────────

new_repo starter
# shellcheck disable=SC2086
approve $ANSWERS $STARTER
expect "an accepted starter tree" 0 "ADOPTION_OUTCOME=adopted" "VIEWER_RESULT=installed" \
  "TREE_CHECK=conforms"
check "eight files and the configuration" test "$(changed_files | wc -w | tr -d ' ')" = 9

new_repo starter-refused
# shellcheck disable=SC2086
approve $ANSWERS
expect "a refused starter tree" 0 "ADOPTION_OUTCOME=adopted" "TREE_CHECK_LABEL=No mockups found" \
  "VIEWER_RESULT_LABEL=Not changed (refused)"
only_changed "a refused starter tree" "$CFG"
commit_all "$REPO" adopted
adopt compare --type monorepo_apps
expect "it is offered again" 0 "CHANGE_OFFER=starter_tree" "WRITE_COUNT=0"
approve --type monorepo_apps
expect "refusing it again" 0 "ADOPTION_OUTCOME=already_adopted" "VIEWER_RESULT=refused"
only_changed "refusing it again"
mkdir -p "$REPO/design/mockups/kept"
cp "$REPO/$CFG" "$WORK/config"
# shellcheck disable=SC2086
approve --type monorepo_apps $STARTER
expect "accepting it later" 0 "ADOPTION_OUTCOME=already_adopted" "VIEWER_RESULT=installed" \
  "TREE_CHECK=conforms"
check "leaves the block unchanged" cmp -s "$WORK/config" "$REPO/$CFG"

for recorded in "" v99.0.0; do
  new_repo "no-version-$recorded"
  edit "s/\"v0.10.0\"/\"$recorded\"/" "$REPO/$CFG"
  commit_all "$REPO" version
  # shellcheck disable=SC2086
  approve $ANSWERS
  expect "recorded version '$recorded' can still be Adopted" 0 "ADOPTION_OUTCOME=adopted" \
    "VIEWER_RESULT_LABEL=Not available"
done

# starter_usage <name> <args...>
new_repo starter-usage
starter_usage() {
  local name="$1"
  shift
  # shellcheck disable=SC2086
  adopt compare --root design --home product --kind design-intent "$@"
  check "a starter tree $name is a caller error" test "$RC" = 2
}
starter_usage "with no product" --type monorepo_apps --accept-change --apps web
starter_usage "with a blank product" --type monorepo_apps --accept-change --product ' ' --apps web
starter_usage "with no apps" --type monorepo_apps --accept-change --product P
starter_usage "with apps in Single app" --type single_app --accept-change --product P --apps web
starter_usage "with a line break in the product" --type single_app --accept-change --product $'P\nQ'

# ── The viewer (AC17, AC18, AC19, AC21, AC22) ───────────────────────────────

new_repo install tree
git -C "$REPO" rm -q -r design/mockups/shared
commit_all "$REPO" no-viewer
# shellcheck disable=SC2086
adopt compare $ANSWERS --accept-change
expect "the block waits for the viewer" 0 "BLOCK_WRITE=if_resolved" "WRITE_COUNT=3" "PENDING_COUNT=1"
# shellcheck disable=SC2086
approve $ANSWERS --accept-change
expect "a missing viewer is installed" 0 "ADOPTION_OUTCOME=adopted" "VIEWER_RESULT_LABEL=Installed" \
  "PENDING_COUNT=0"
only_changed "installed" "$CFG" design/mockups/shared/viewer.css design/mockups/shared/viewer.js
check "with the template's bytes" cmp -s "$REPO/design/mockups/shared/viewer.js" \
  "$TEMPLATE/$SCAFFOLD_DIR/mockups/shared/viewer.js"

new_repo install-pending tree
git -C "$REPO" rm -q -r design/mockups/shared
mkdir "$REPO/design/drafts"
printf 'x\n' > "$REPO/design/drafts/page.html"
commit_all "$REPO" no-viewer
# shellcheck disable=SC2086
approve $ANSWERS --accept-change
expect "it is installed with Pending differences too" 1 "ADOPTION_OUTCOME=pending_differences" \
  "VIEWER_RESULT=installed"
only_changed "installed, no block" design/mockups/shared/viewer.css design/mockups/shared/viewer.js

new_repo update tree
cp "$OLD"/mockups/shared/viewer.* "$REPO/design/mockups/shared/"
add_block "$REPO"
approve --type monorepo_apps --accept-change
expect "an earlier viewer is updated" 0 "ADOPTION_OUTCOME=already_adopted" \
  "VIEWER_RESULT_LABEL=Updated"
only_changed "updated" design/mockups/shared/viewer.css design/mockups/shared/viewer.js

# A version whose viewer.css gives a token another value (V7).
BREAKING="$WORK/template-breaking"
git clone -q "$TEMPLATE" "$BREAKING"
printf ':root { --color-primary: #000000; }\n' >> "$BREAKING/$SCAFFOLD_DIR/mockups/shared/viewer.css"
commit_all "$BREAKING" breaking
git -C "$BREAKING" tag v0.11.0
GOOD_TEMPLATE="$TEMPLATE"
TEMPLATE="$BREAKING"
new_repo breaking tree
edit 's/v0.10.0/v0.11.0/' "$REPO/$CFG"
commit_all "$REPO" version
# shellcheck disable=SC2086
approve $ANSWERS --accept-change
expect "a viewer that breaks a conforming manifest is taken back" 0 "ADOPTION_OUTCOME=adopted" \
  "VIEWER_RESULT_LABEL=Not changed (restored)" "PENDING_COUNT=0"
check "and the report says so" shows "conformed before the viewer change and not after it"
only_changed "taken back" "$CFG"
new_repo breaking-starter
edit 's/v0.10.0/v0.11.0/' "$REPO/$CFG"
commit_all "$REPO" version
BEFORE="$(snapshot "$REPO")"
# shellcheck disable=SC2086
approve $ANSWERS $STARTER
failed_run "a starter tree that does not conform" "the copied starter tree does not conform"
check "a starter tree that does not conform: exit 1" test "$RC" = 1
TEMPLATE="$GOOD_TEMPLATE"

new_repo own-viewer tree
printf 'mine\n' >> "$REPO/design/mockups/shared/viewer.js"
commit_all "$REPO" own
cp "$REPO/design/mockups/shared/viewer.js" "$WORK/own-viewer.js"
# shellcheck disable=SC2086
approve $ANSWERS
expect "the project's own viewer" 0 "ADOPTION_OUTCOME=adopted" "VIEWER_RESULT=unchanged_own"
check "is byte-identical afterwards" cmp -s "$WORK/own-viewer.js" "$REPO/design/mockups/shared/viewer.js"

new_repo second-root tree
git -C "$REPO" rm -q -r design/mockups/shared
write_scaffold "$REPO/ui" "0.10.0"
printf 'mine\n' >> "$REPO/ui/mockups/shared/viewer.js"
commit_all "$REPO" roots
# shellcheck disable=SC2086
adopt compare $ANSWERS --accept-change
FIRST_TOKEN="$(value APPROVAL_TOKEN)"
UI="--root ui --type monorepo_apps --home product --kind design-intent"
# shellcheck disable=SC2086
adopt compare $UI
expect "a corrected root has its own offer" 0 "CHANGE_OFFER=none" "VIEWER_STATE=own"
# shellcheck disable=SC2086
adopt apply $UI --approved "$FIRST_TOKEN"
check "the first token does not approve the corrected answers" has "ADOPTION_OUTCOME=not_completed"
only_changed "nothing is written with it"
# shellcheck disable=SC2086
approve $UI
only_changed "nothing is written under the first root" "$CFG"

# ── Changed since the approval (AC25, BR15) ─────────────────────────────────

# since <name> <tree or -> <cause> <shell code> [args...] — the code runs in the
# repository between the summary and the write.
since() {
  local name="$1" tree="$2" cause="$3" code="$4" token
  shift 4
  new_repo "since-$PASS-$FAIL" "$tree"
  if [ "$tree" = tree ]; then
    cp "$OLD"/mockups/shared/viewer.* "$REPO/design/mockups/shared/"
    commit_all "$REPO" old-viewer
  fi
  # shellcheck disable=SC2086
  adopt compare $ANSWERS "$@"
  token="$(value APPROVAL_TOKEN)"
  (cd "$REPO" && eval "$code")
  BEFORE="$(snapshot "$REPO")"
  # shellcheck disable=SC2086
  adopt apply $ANSWERS "$@" --approved "$token"
  if [ -n "$cause" ]; then
    failed_run "$name" "$cause"
    check "$name: exit 1" test "$RC" = 1
  fi
}
CHANGED="changed since the approval"
since "the configuration changes" tree "$CHANGED" "printf '# x\n' >> $CFG"
since "a manifest changes" tree "$CHANGED" \
  "printf '// x\n' >> design/mockups/example-app/mockup-manifest.js"
since "a viewer file changes" tree "$CHANGED" \
  "printf 'x\n' >> design/mockups/shared/viewer.js"  --accept-change
since "a link appears on the way" tree "$CHANGED" \
  "mv design/mockups/shared moved; ln -s ../../moved design/mockups/shared" --accept-change
since "a submodule appears on the way" tree "$CHANGED" \
  "git init -q design/mockups/shared" --accept-change
since "a wrong type appears on the way" tree "$CHANGED" \
  "mv design/mockups/shared moved; touch design/mockups/shared" --accept-change
# shellcheck disable=SC2086
since "the design root is no longer empty" - "$CHANGED" "mkdir design; touch design/note" $STARTER
# shellcheck disable=SC2086
since "a link appears at the design root" - "$CHANGED" "mkdir ui; ln -s ui design" $STARTER
since "the configuration becomes unreadable" tree "" "printf 'a: [1\n' > $CFG"
expect "then that row decides" 1 "ADOPTION_OUTCOME=config_unreadable"
check "and nothing is written" test "$BEFORE" = "$(snapshot "$REPO")"
since "the configuration becomes a link" tree "" "mv $CFG real.yaml; ln -s real.yaml $CFG"
expect "that row decides too" 1 "ADOPTION_OUTCOME=config_unreadable"
since "an invalid block appears" tree "" "printf 'design:\n  home: moon\n' >> $CFG"
expect "and so does an invalid block" 1 "ADOPTION_OUTCOME=block_invalid"
since "a valid block appears" tree "$CHANGED" \
  "printf 'design:\n  home: product\n  kind: design-intent\n' >> $CFG"

new_repo wrong-token tree
BEFORE="$(snapshot "$REPO")"
# shellcheck disable=SC2086
adopt apply $ANSWERS --approved 0000
failed_run "a token of another summary" "$CHANGED"

# uncommitted <name> <file> <shell code> [args...]
uncommitted() {
  local name="$1" file="$2" code="$3"
  shift 3
  new_repo "uncommitted-$PASS-$FAIL" tree
  cp "$OLD"/mockups/shared/viewer.* "$REPO/design/mockups/shared/"
  commit_all "$REPO" old-viewer
  (cd "$REPO" && eval "$code")
  BEFORE="$(snapshot "$REPO")"
  # shellcheck disable=SC2086
  adopt compare $ANSWERS "$@"
  check "$name: the summary says so" grep -q '_UNCOMMITTED=true$' <<<"$OUT"
  # shellcheck disable=SC2086
  approve $ANSWERS "$@"
  failed_run "$name" "uncommitted changes in $file"
}
uncommitted "an edited configuration" "$CFG" "printf '# x\n' >> $CFG"
uncommitted "a staged configuration" "$CFG" "printf '# x\n' >> $CFG; git add $CFG"
uncommitted "a deleted configuration" "$CFG" "mv $CFG ../moved-config"
uncommitted "an ignored viewer" design/mockups/shared/viewer.css \
  "git rm -q -r --cached design/mockups/shared; echo design/mockups/shared/ > .gitignore; git add .gitignore; git commit -qm ignored" \
  --accept-change

for flag in skip-worktree assume-unchanged; do
  new_repo "flag-$flag" tree
  git -C "$REPO" update-index "--$flag" "$CFG"
  printf '# local\n' >> "$REPO/$CFG"
  BEFORE="$(snapshot "$REPO")"
  # shellcheck disable=SC2086
  approve $ANSWERS
  failed_run "a configuration marked $flag" "Git is told not to report changes in $CFG"
done

# A write in place would also change the other names of a hard-linked file.
new_repo hard-link-config tree
ln "$REPO/$CFG" "$REPO.other"
BEFORE="$(snapshot "$REPO")"
# shellcheck disable=SC2086
approve $ANSWERS
failed_run "a configuration with another hard link" "$CFG has another hard link"
# shellcheck disable=SC2086
adopt compare $ANSWERS
check "the summary says so before the approval" shows "WRITE_1_PROBLEM=$CFG has another hard link"
check "its other name is unchanged" test -z "$(grep '^design:' "$REPO.other")"
new_repo hard-link-viewer tree
cp "$OLD"/mockups/shared/viewer.* "$REPO/design/mockups/shared/"
ln "$REPO/design/mockups/shared/viewer.css" "$REPO/design/screen.css"
commit_all "$REPO" linked-viewer
# shellcheck disable=SC2086
adopt compare $ANSWERS
expect "a viewer file with another hard link is not offered a change" 0 "VIEWER_STATE=own" \
  "CHANGE_OFFER=none" \
  "VIEWER_DETAIL=design/mockups/shared/viewer.css has another hard link, so a write would change that file too"

# A file Git ignores would be missing from the pull request.
new_repo ignored-target
printf 'exports/\n' > "$REPO/.gitignore"
commit_all "$REPO" ignore
IGNORED="Git ignores design/mockups/example-app/exports/overview.svg, so it would be missing from the pull request"
# shellcheck disable=SC2086
adopt compare $ANSWERS $STARTER
check "an ignored file of the starter tree is named in the summary" shows "_PROBLEM=$IGNORED"
check "and only that file" test "$(grep -c '_PROBLEM=' <<<"$OUT")" = 1
BEFORE="$(snapshot "$REPO")"
# shellcheck disable=SC2086
approve $ANSWERS $STARTER
failed_run "a starter tree with an ignored file" "$IGNORED"
new_repo ignored-odd-name
printf 'exports/\n' > "$REPO/.gitignore"
commit_all "$REPO" ignore
# shellcheck disable=SC2086
adopt compare --root ':ui [1]*' --type monorepo_apps --home product --kind design-intent $STARTER
check "also under a root with pathspec characters" shows \
  "_PROBLEM=Git ignores :ui [1]*/mockups/example-app/exports/overview.svg,"
new_repo ignored-but-tracked tree
printf '%s\n' "$CFG" > "$REPO/.gitignore"
commit_all "$REPO" ignore
# shellcheck disable=SC2086
approve $ANSWERS
expect "a tracked file that .gitignore names is written" 0 "ADOPTION_OUTCOME=adopted"

# A sparse checkout leaves the committed tree out: nothing may replace it.
new_repo sparse tree
printf '{ "color": { "primary": "#000000" } }\n' > "$REPO/design/tokens.json"
commit_all "$REPO" own-tokens
git -C "$REPO" sparse-checkout set scripts docs
check "sparse: the design folder is off the disk" test ! -e "$REPO/design"
BEFORE="$(snapshot "$REPO")"
# shellcheck disable=SC2086
approve $ANSWERS $STARTER
failed_run "a design root left out by a sparse checkout" "(sparse checkout)"
check "sparse: no design folder was written" test ! -e "$REPO/design"

# The same tree under a name in another letter case, left out or moved away.
# other_case <name> <tracked root> <answer> <shell code>
other_case() {
  new_repo "other-case-$PASS-$FAIL"
  write_scaffold "$REPO/$2" "0.10.0"
  printf '{ "color": { "primary": "#000000" } }\n' > "$REPO/$2/tokens.json"
  commit_all "$REPO" own-tokens
  (cd "$REPO" && eval "$4")
  BEFORE="$(snapshot "$REPO")"
  # shellcheck disable=SC2086
  approve --root "$3" --type monorepo_apps --home product --kind design-intent $STARTER
  expect "$1 is asked again" 1 "ROOT_CHECK=ask_again"
  check "$1: the tracked name is given" shows "which Git tracks as $2"
  check "$1: nothing is written" test "$BEFORE" = "$(snapshot "$REPO")"
}
other_case "a left out Design with the answer design" Design design \
  "git sparse-checkout set scripts docs"
other_case "a left out design with the answer Design" design Design \
  "git sparse-checkout set scripts docs"
other_case "a moved design with the answer Design" design Design "mv design ../moved-design"

# An edit made while the run checks its copy of the configuration.
# race <name> <sed code for the module> <file> [args...]
race() {
  local name="$1" code="$2" file="$3"
  shift 3
  new_repo "race-$PASS-$FAIL" tree
  cp "$OLD"/mockups/shared/viewer.* "$REPO/design/mockups/shared/"
  edit "$code" "$REPO/scripts/development-workflow/design-adoption.py"
  commit_all "$REPO" race
  # shellcheck disable=SC2086
  approve $ANSWERS "$@"
  expect "$name ends as Not completed" 1 "ADOPTION_OUTCOME=not_completed" \
    "CAUSE=$file changed since the approval"
  check "$name: the edit is kept" test "$(tail -n 1 "$REPO/$file")" = "# concurrent"
  check "$name: only that edit is left" test "$(git -C "$REPO" status --porcelain)" = " M $file"
}
APPEND='open(self.repo.abs(name), "a").write("# concurrent\\n")'
race "a configuration edited during the run" \
  "s/^        mismatch = opt_in_mismatch(read_facts(plan.repo.path, \"opt-in\", folder).*/        name = CONFIG; self.repo = plan.repo; $APPEND\\
&/" "$CFG"
race "a viewer file edited during the run" \
  "s/^                self.journal.write(name, data, .*/                if name.endswith(\"viewer.css\"): self.repo = plan.repo; $APPEND\\
&/" design/mockups/shared/viewer.css --accept-change

# A template source that serves partial clones: blobs are read one by one.
new_repo partial-source tree
cp "$OLD"/mockups/shared/viewer.* "$REPO/design/mockups/shared/"
commit_all "$REPO" old-viewer
git -C "$TEMPLATE" config uploadpack.allowFilter true
# shellcheck disable=SC2086
approve $ANSWERS --accept-change
git -C "$TEMPLATE" config --unset uploadpack.allowFilter
expect "a template source with partial clones works" 0 "ADOPTION_OUTCOME=adopted" \
  "VIEWER_RESULT=updated"

new_repo crlf tree
python3 -I - "$REPO/$CFG" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
open(sys.argv[1], "wb").write(data.replace(b"\n", b"\r\n"))
PY
commit_all "$REPO" crlf
# shellcheck disable=SC2086
approve $ANSWERS
expect "a configuration with CRLF line ends" 0 "ADOPTION_OUTCOME=adopted"
check "every line still ends with CRLF" test \
  "$(grep -c '' "$REPO/$CFG")" = "$(grep -c $'\r$' "$REPO/$CFG")"

# ── Failures after the first write (AC26, AC27, AC28, BR14) ─────────────────

# viewer_repo <name> [stub code] — a repository whose viewer can be installed.
viewer_repo() {
  new_repo "$1" tree
  git -C "$REPO" rm -q -r design/mockups/shared
  commit_all "$REPO" no-viewer
  if [ -n "${2:-}" ]; then stub_verify "$2"; fi
  BEFORE="$(snapshot "$REPO")"
}

if [ "$(id -u)" = 0 ]; then
  skip "a configuration that cannot be written (running as root)"
else
  viewer_repo read-only
  chmod 444 "$REPO/$CFG"
  BEFORE="$(snapshot "$REPO")"
  # shellcheck disable=SC2086
  approve $ANSWERS --accept-change
  failed_run "a configuration that cannot be written" "$CFG could not be written"
  check "the viewer change is undone" has "VIEWER_RESULT=restored"
fi

# shellcheck disable=SC2016
viewer_repo exit-check-fails 'if [ "$1" = tree ]; then exit 2; fi'
# shellcheck disable=SC2086
approve $ANSWERS --accept-change
failed_run "an exit check that cannot run" "the tree check could not run"
check "an exit check that cannot run: exit 2" test "$RC" = 2

# shellcheck disable=SC2016
viewer_repo exit-check-adopted 'if [ "$1" = tree ]; then exit 2; fi'
printf 'x\n' > "$REPO/design/page.html"
add_block "$REPO"
BEFORE="$(snapshot "$REPO")"
approve --type monorepo_apps
failed_run "the same with a pending difference in an adopted repository" "the tree check could not run"

# Not conforming after the block was written (AC28).
# shellcheck disable=SC2016
NOT_CONFORMING='if [ "$1" = tree ]; then
  printf "%s\n" TREE_RESULT=does_not_conform "TREE_RESULT_LABEL=Does not conform" UNREADABLE_FOLDER=design/x
  exit 1
fi'
viewer_repo tree-fails "$NOT_CONFORMING"
# shellcheck disable=SC2086
approve $ANSWERS --accept-change
expect "a tree check that does not conform takes the block back" 1 \
  "ADOPTION_OUTCOME=pending_differences" "VIEWER_RESULT=installed" \
  "TREE_PROBLEM=cannot be read: design/x"
check "the block is gone" no_block
only_changed "the viewer stays" design/mockups/shared/viewer.css design/mockups/shared/viewer.js
new_repo tree-fails-created tree
stub_verify "$NOT_CONFORMING"
git -C "$REPO" rm -q "$CFG"
commit_all "$REPO" no-config
# shellcheck disable=SC2086
approve $ANSWERS
expect "and a configuration this run created is removed" 1 "ADOPTION_OUTCOME=pending_differences"
only_changed "a created configuration"
new_repo tree-fails-starter
stub_verify "$NOT_CONFORMING"
BEFORE="$(snapshot "$REPO")"
# shellcheck disable=SC2086
approve $ANSWERS $STARTER
failed_run "after a starter tree everything is restored" "the copied starter tree does not conform"

# What cannot be restored is named, and nothing of someone else is removed.
# shellcheck disable=SC2016
viewer_repo foreign-file 'if [ "$1" = tree ]; then
  printf "theirs\n" > "$3/design/mockups/shared/theirs.txt"; exit 2
fi'
# shellcheck disable=SC2086
approve $ANSWERS --accept-change
expect "a folder that holds someone else's file is named" 2 "ADOPTION_OUTCOME=not_completed" \
  "LEFT_IN_PLACE=design/mockups/shared"
only_changed "someone else's file stays" design/mockups/shared/theirs.txt
RECORD="$(value ORIGINALS_KEPT_IN)"
check "the record with the originals is kept" test -f "$RECORD/originals/$CFG"
check "and holds the original configuration" cmp -s "$RECORD/originals/$CFG" "$REPO/$CFG"

# stopped <name> <signal> <args...> — a signal while the exit check waits.
stopped() {
  local name="$1" number="$2" token pid tries=0
  shift 2
  adopt compare "$@"
  token="$(value APPROVAL_TOKEN)"
  bash "$REPO/scripts/development-workflow/design-adoption.sh" apply --repo-root "$REPO" \
    --template-source "$TEMPLATE" "$@" --approved "$token" > "$WORK/stopped.out" 2>&1 &
  pid=$!
  while [ ! -e "$REPO.waiting" ] && [ "$tries" -lt 300 ]; do
    sleep 0.1
    tries=$((tries + 1))
  done
  check "$name: files were written before the stop" test "$BEFORE" != "$(snapshot "$REPO")"
  kill "-$number" "$pid"
  RC=0
  wait "$pid" || RC=$?
  OUT="$(cat "$WORK/stopped.out")"
  failed_run "$name" "the run was stopped"
}
# shellcheck disable=SC2016
WAITING='if [ "$1" = tree ]; then : > "$3.waiting"; sleep 60; fi'
viewer_repo stopped "$WAITING"
# shellcheck disable=SC2086
stopped "stopped with no block before" TERM $ANSWERS --accept-change
check "the result is Not changed (restored)" has "VIEWER_RESULT=restored"
viewer_repo stopped-adopted "$WAITING"
add_block "$REPO"
BEFORE="$(snapshot "$REPO")"
stopped "stopped with a block before" HUP --type monorepo_apps --accept-change
check "no temporary folder is left but the named record" \
  test "$(ls -A "$TMPDIR")" = "$(basename "$RECORD")"

# shellcheck disable=SC2016
viewer_repo foreign-edit 'if [ "$1" = tree ]; then
  printf "# theirs\n" >> "$3/.ai-dev-workflow.yaml"; exit 2
fi'
# shellcheck disable=SC2086
approve $ANSWERS --accept-change
expect "an edit someone else made during the run is kept and named" 2 \
  "ADOPTION_OUTCOME=not_completed" "LEFT_IN_PLACE=$CFG"
check "with their line in the file" grep -qx '# theirs' "$REPO/$CFG"
only_changed "the viewer is still undone" "$CFG"

# A file replaced during the run is someone else's, even with the same bytes.
# replaced <name> <copy command> — the tree check replaces the configuration.
replaced() {
  new_repo "replaced-$PASS-$FAIL" tree
  cp "$REPO/$CFG" "$REPO.original"
  # shellcheck disable=SC2016
  stub_verify 'if [ "$1" = tree ]; then
  '"$1"' "$3.new"; mv "$3.new" "$3/.ai-dev-workflow.yaml"; exit 2
fi'
  commit_all "$REPO" stub
  # shellcheck disable=SC2086
  approve $ANSWERS
}
# shellcheck disable=SC2016
replaced 'cp "$3/.ai-dev-workflow.yaml"'
expect "a file replaced by one with the same bytes is kept and named" 2 \
  "ADOPTION_OUTCOME=not_completed" "LEFT_IN_PLACE=$CFG"
check "the replacement is not overwritten" grep -q '^design:' "$REPO/$CFG"
check "and the original is kept" cmp -s "$REPO.original" "$(value ORIGINALS_KEPT_IN)/originals/$CFG"
# shellcheck disable=SC2016
replaced 'cp "$3.original"'
expect "a file someone else already put back needs no restore" 2 "ADOPTION_OUTCOME=not_completed"
check "nothing is named as left" lacks "LEFT_IN_PLACE="
only_changed "nothing differs"

# The journal alone: an interrupted write is undone, someone else's change is not.
mkdir "$WORK/journal"
OUT="$(python3 -I -B - "$BASE/scripts/development-workflow/design-adoption.py" "$WORK/journal" <<'PY'
import importlib.util
import os
import sys
import types
spec = importlib.util.spec_from_file_location("design_adoption", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
top = os.path.realpath(sys.argv[2])
OLD, NEW = b"old content\n", b"new content, longer\n"


def case(name, original, act, expected, left, fail_after=None):
    """Write one file, act as someone else, restore, and compare what is there."""
    folder = os.path.join(top, name.replace(" ", "-"))
    os.mkdir(folder)
    repo = types.SimpleNamespace(path=folder, real=folder,
                                 abs=lambda relative: os.path.join(folder, relative))
    relative = "a/b/file" if original is None else "file"
    path = os.path.join(folder, relative)
    if original is not None:
        with open(path, "wb") as handle:
            handle.write(original)
    journal = module.Journal(repo)
    real_write = os.write
    if fail_after is not None:
        calls = []

        def short_write(fd, data):
            if calls:
                raise OSError(28, "No space left on device")
            calls.append(1)
            return real_write(fd, bytes(data)[:fail_after])
        os.write = short_write
    try:
        journal.write(relative, NEW, original)
        failed = False
    except module.WriteFailed:
        failed = True
    finally:
        os.write = real_write
    act(path)
    journal.restore()
    if os.path.isfile(path):
        os.chmod(path, 0o644)
        with open(path, "rb") as handle:
            found = handle.read()
    else:
        found = "folder" if os.path.isdir(os.path.dirname(path)) else None
    good = (found == expected and journal.left == left and failed == (fail_after is not None))
    print("%s: %s" % ("ok" if good else "BAD %r %r" % (found, journal.left), name))


def put(data):
    def act(path):
        with open(path, "r+b") as handle:
            handle.truncate(0)
            handle.write(data)
    return act


def hide(path):
    put(NEW + b"theirs\n")(path)
    os.chmod(path, 0)


def new_folder(path):
    os.unlink(path)
    os.rename(os.path.dirname(path), os.path.dirname(path) + "-old")
    os.mkdir(os.path.dirname(path))


def drop(path):
    os.unlink(path)
    os.rmdir(os.path.dirname(path))


nothing = lambda path: None
case("a finished write", OLD, nothing, OLD, [])
case("an interrupted write", OLD, nothing, OLD, [], fail_after=5)
case("a write that never began", OLD, nothing, OLD, [], fail_after=0)
case("an interrupted new file", None, nothing, None, [], fail_after=5)
case("a file someone shortened", OLD, put(NEW[:5]), NEW[:5], ["file"])
case("a file someone emptied", OLD, put(b""), b"", ["file"])
case("an interrupted write someone completed", OLD, put(NEW), NEW, ["file"], fail_after=5)
case("a new file someone shortened", None, put(NEW[:5]), NEW[:5], ["a/b/file", "a/b", "a"])
case("a new file someone removed with its folder", None, drop, None, [])
case("a new folder someone replaced", None, new_folder, "folder", ["a/b", "a"])
if os.geteuid():
    case("a new file someone edited and hid", None, hide, NEW + b"theirs\n",
         ["a/b/file", "a/b", "a"])
linked = os.path.join(top, "linked")
os.mkdir(linked)
with open(os.path.join(linked, "file"), "wb") as handle:
    handle.write(OLD)
os.link(os.path.join(linked, "file"), os.path.join(linked, "other"))
journal = module.Journal(types.SimpleNamespace(
    path=linked, real=linked, abs=lambda relative: os.path.join(linked, relative)))
try:
    journal.write("file", NEW, OLD)
    result = "BAD written"
except module.WriteFailed:
    with open(os.path.join(linked, "other"), "rb") as handle:
        result = "ok" if handle.read() == OLD and not journal.files else "BAD changed"
print("%s: a file that got another hard link before the write" % result)
print("journal cases done")
PY
)" || true
check "the journal cases ran" has "journal cases done"
while IFS= read -r line; do
  case "$line" in
    "ok: "*) pass "journal: ${line#ok: }" ;;
    "BAD "*) fail "journal: $line" ;;
  esac
done <<<"$OUT"

# A stop while the template is read, before anything is approved.
new_repo stopped-fetch tree
BEFORE="$(snapshot "$REPO")"
LEFT_BEFORE="$(ls -A "$TMPDIR")"
mkdir -p "$WORK/slow-git"
{
  printf '#!/usr/bin/env bash\n'
  # shellcheck disable=SC2016
  printf 'case " $* " in *" fetch "*) : > "%s"; sleep 60 ;; esac\n' "$WORK/fetching"
  printf 'exec "%s" "$@"\n' "$(command -v git)"
} > "$WORK/slow-git/git"
chmod +x "$WORK/slow-git/git"
# shellcheck disable=SC2086
PATH="$WORK/slow-git:$PATH" bash "$REPO/scripts/development-workflow/design-adoption.sh" compare \
  --repo-root "$REPO" --template-source "$TEMPLATE" $ANSWERS > "$WORK/stopped.out" 2>&1 &
STOP_PID=$!
tries=0
while [ ! -e "$WORK/fetching" ] && [ "$tries" -lt 300 ]; do sleep 0.1; tries=$((tries + 1)); done
kill -TERM "$STOP_PID"
RC=0
wait "$STOP_PID" || RC=$?
OUT="$(cat "$WORK/stopped.out")"
failed_run "stopped while the template is read" "the run was stopped"
check "stopped while the template is read: exit 1" test "$RC" = 1
check "stopped while the template is read: no temporary folder is left" \
  test "$LEFT_BEFORE" = "$(ls -A "$TMPDIR")"

# ── The starter tree follows project setup (P10) ────────────────────────────

SETUP="$REPO_ROOT/docs/workflow/setup/protocol.md"
REAL="$REPO_ROOT/$SCAFFOLD_DIR"
if [ ! -d "$REAL" ] || [ ! -f "$SETUP" ]; then
  skip "the starter tree against project setup: no scaffold in this repository"
else
  OUT="$(python3 -I -B - "$BASE/scripts/development-workflow/design-adoption.py" <<'PY'
import importlib.util
import sys
spec = importlib.util.spec_from_file_location("design_adoption", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
print("\n".join(sorted(module.STARTER)))
PY
)"
  check "the file list is the scaffold's tracked files" test "$OUT" = \
    "$(git -C "$REPO_ROOT" ls-files "$SCAFFOLD_DIR" | sed "s#^$SCAFFOLD_DIR/##" | LC_ALL=C sort)"
  awk '/^### Write snippet/ { on = 1 } on && /^```$/ { exit } code { print } on && /^```bash$/ { code = 1 }' \
    "$SETUP" > "$WORK/setup-snippet.sh"
  check "setup's write snippet was found" grep -q 'DESIGN_WRITE=done' "$WORK/setup-snippet.sh"
  TEMPLATE="$WORK/template-real"
  mkdir -p "$TEMPLATE/$SCAFFOLD_DIR"
  git init -q "$TEMPLATE"
  cp -R "$REAL/." "$TEMPLATE/$SCAFFOLD_DIR/"
  commit_all "$TEMPLATE" real
  git -C "$TEMPLATE" tag v0.10.0
  # setup_parity <type> <home> <kind> <apps>
  setup_parity() {
    local by_setup apps=()
    new_repo "setup-$1"
    by_setup="$REPO"
    mkdir -p "$REPO/$SCAFFOLD_DIR"
    cp -R "$REAL/." "$REPO/$SCAFFOLD_DIR/"
    OUT="$(cd "$REPO" && DESIGN_ROOT_PATH=design DESIGN_HOME="$2" DESIGN_KIND="$3" \
      DESIGN_LAYOUT="$1" DESIGN_PRODUCT="Shop & Co" DESIGN_APPS="$4" bash "$WORK/setup-snippet.sh" 2>&1)" || true
    check "$1: setup wrote its tree" has "DESIGN_WRITE=done"
    new_repo "adoption-$1"
    [ -z "$4" ] || apps=(--apps "$4")
    approve --root design --type "$1" --home "$2" --kind "$3" --accept-change \
      --product "Shop & Co" ${apps[@]+"${apps[@]}"}
    expect "$1: adoption ends as Adopted" 0 "ADOPTION_OUTCOME=adopted" "TREE_CHECK=conforms"
    check "$1: both trees are byte-identical" diff -r "$by_setup/design" "$REPO/design"
  }
  setup_parity monorepo_apps product design-intent "web, admin"
  setup_parity single_app product reproduction ""
  setup_parity knowledge_repo knowledge design-intent "web"
fi

finish
