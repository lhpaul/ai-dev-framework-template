#!/usr/bin/env bash
# test-design-adoption-compare.sh — the read-only half of design-adoption.sh
# (#2214): the start checks, the design root, the comparison and its grouped
# report, the viewer state and the offers.
#
# Spec and plan: docs/specs/developments/20261217111849_2214-mockup-framework-adoption/
# Every case runs on a disposable repository with a disposable template source
# (tests/lib/design-adoption-fixture.sh); `read_only` fails a case when the run
# changed any path, mode, content or the Git index.
# DESIGN_ADOPTION_MODULE=<path> runs the cases against another copy of the
# module (planted-violation proofs).
#
# Usage: bash scripts/development-workflow/tests/test-design-adoption-compare.sh
# covers: scripts/development-workflow/design-adoption.sh
# covers: scripts/development-workflow/design-adoption.py
# covers: scripts/development-workflow/tests/lib/design-adoption-fixture.sh
# covers: scripts/development-workflow/mockup-manifest-verify.*
# covers: scripts/development-workflow/tests/fixtures/mockup-manifest-verify/**
# covers: docs/workflow/development-workflow/mockup-framework.md
# duration: 60

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck source=scripts/development-workflow/tests/lib/design-adoption-fixture.sh
source "$SCRIPT_DIR/lib/design-adoption-fixture.sh"
INVALID="$SCRIPT_DIR/fixtures/mockup-manifest-verify/invalid-examples"
CFG=.ai-dev-workflow.yaml

# section <heading text> — the report lines of one heading, up to the next one.
section() {
  awk -v want="$1" '/^##/ { on = (index($0, want) > 0) } on { print }' <<<"$OUT"
}
# under <heading text> <text> — the text is under that heading.
under() { grep -qF -- "$2" <<<"$(section "$1")"; }

# ── Start checks, rows 1 to 4 (AC24) ────────────────────────────────────────

new_repo start-ready
read_only "start in a consumer" start
expect "a consumer with no block awaits answers" 0 "ADOPTION_START=awaiting_answers"

new_repo start-template
printf 'template:\n  is_template: true\n' > "$REPO/$CFG"
git -C "$REPO" remote add origin https://github.com/LHPaul/ai-dev-framework-template.git
read_only "start in the template" start
expect "the template repository is Not offered, in any letter case" 1 \
  "ADOPTION_START=not_offered" "ADOPTION_LABEL=Not offered"
adopt compare --root design --type single_app
expect "compare stops on the same row" 1 "ADOPTION_OUTCOME=not_offered"
git -C "$REPO" remote set-url origin git@github.com:someone/project.git
adopt start
expect "is_template with another origin is a consumer" 0 "ADOPTION_START=awaiting_answers"

new_repo start-no-verify
git -C "$REPO" rm -q scripts/development-workflow/mockup-manifest-verify.sh
read_only "start without the verify script" start
expect "no verify script: framework not available" 1 "ADOPTION_START=framework_not_available" \
  "ADOPTION_LABEL=Not run (framework not available)" \
  "CAUSE=missing: scripts/development-workflow/mockup-manifest-verify.sh"
new_repo start-no-lib
printf 'true\n' > "$REPO/scripts/development-workflow/workflow-lib.sh"
adopt start
expect "a library without the opt-in check: framework not available" 1 \
  "ADOPTION_START=framework_not_available"

# config_case <name> <config text> <expected code> <expected lines...>
config_case() {
  local name="$1" text="$2"
  shift 2
  new_repo "config-$PASS-$FAIL"
  printf '%b' "$text" > "$REPO/$CFG"
  read_only "$name" start
  expect "$name" "$@"
}
config_case "an unparseable configuration" 'a: [1\n' 1 "ADOPTION_START=config_unreadable" \
  "CORRECTION=repair .ai-dev-workflow.yaml, then run again"
BLOCK_STYLE="CORRECTION=rewrite it in block style, then run again"
config_case "a flow mapping" '{schema_version: 2}\n' 1 "ADOPTION_START=config_unreadable" "$BLOCK_STYLE"
config_case "a byte-order mark before a flow mapping" '\0357\0273\0277{schema_version: 2}\n' 1 \
  "ADOPTION_START=config_unreadable" "$BLOCK_STYLE"
config_case "a comment, then a flow mapping" '# c\n\n{schema_version: 2}\n' 1 \
  "ADOPTION_START=config_unreadable" "$BLOCK_STYLE"
config_case "an indented flow mapping, which the reader itself refuses" \
  '# c\n\n  {schema_version: 2}\n' 1 "ADOPTION_START=config_unreadable" \
  "CORRECTION=repair .ai-dev-workflow.yaml, then run again"
config_case "block style with a later flow value" 'schema_version: 2\na: {b: 1}\n' 0 \
  "ADOPTION_START=awaiting_answers"
config_case "an invalid block names every problem" 'design:\n  home: moon\n  kind: other\n' 1 \
  "ADOPTION_START=block_invalid" "ADOPTION_LABEL=Not run (design block invalid)"
check "both block problems are named" test "$(grep -c '^DESIGN_PROBLEM=' <<<"$OUT")" = 2
config_case "a valid block" 'design:\n  root: ui\n  home: product\n  kind: reproduction\n' 0 \
  "ADOPTION_START=adopted" "DESIGN_ROOT=ui" "DESIGN_HOME=product" "DESIGN_KIND=reproduction"

new_repo start-link
mv "$REPO/$CFG" "$REPO/real.yaml"
ln -s real.yaml "$REPO/$CFG"
read_only "a linked configuration" start
expect "a linked configuration has its own correction" 1 "ADOPTION_START=config_unreadable" \
  "CORRECTION=replace the symbolic link with a file, then run again"

new_repo start-no-python
mkdir -p "$WORK/no-python"
for tool in bash dirname; do ln -sf "$(command -v "$tool")" "$WORK/no-python/$tool"; done
# shellcheck disable=SC2034  # read by expect, in the fixture library
RC=0
# shellcheck disable=SC2034
OUT="$(PATH="$WORK/no-python" bash "$REPO/scripts/development-workflow/design-adoption.sh" start \
  --repo-root "$REPO" 2>&1)" || RC=$?
expect "no Python: configuration unreadable, naming the environment" 1 \
  "ADOPTION_START=config_unreadable" \
  "CAUSE=the checks could not run: python3 (3.9 or later) is required"

# ── Design root (AC10, P5) ──────────────────────────────────────────────────

new_repo roots
mkdir -p "$REPO/real/inner" "$REPO/hollow/a/b" "$REPO/keep" "$REPO/linked-in" "$REPO/nested/.git" \
  "$REPO/with space"
touch "$REPO/keep/.gitkeep" "$REPO/a-file"
ln -s ../a-file "$REPO/linked-in/x"
ln -s real "$REPO/link"
ln -s nowhere "$REPO/broken"
ln -s "$WORK" "$REPO/outside"
add_submodule "$REPO" sub
ln -s sub "$REPO/into-sub"
commit_all "$REPO" links

# root_case <answer> <exit> <result> [EMPTY]
root_case() {
  adopt check-root --root "$1"
  if [ -n "${4:-}" ]; then
    expect "root '$1' is $3, EMPTY=$4" "$2" "ROOT_CHECK=$3" "EMPTY=$4"
  else
    expect "root '$1' is $3" "$2" "ROOT_CHECK=$3"
  fi
}
root_case design 0 accepted true
root_case . 0 accepted false
root_case 'ui\design' 0 accepted true
check "a backslash is a separator" has "ROOT_PATH=ui/design"
root_case hollow 0 accepted true
root_case keep 0 accepted false
root_case linked-in 0 accepted false
root_case "with space/design" 0 accepted true
root_case -design 0 accepted true
root_case link 0 accepted false
root_case link/inner 0 accepted false
root_case link/new 1 ask_again
root_case a-file 1 ask_again
root_case a-file/design 1 ask_again
root_case broken 1 ask_again
root_case broken/design 1 ask_again
root_case outside 1 ask_again
root_case /tmp 1 ask_again
root_case C:design 1 ask_again
root_case '..\x' 1 ask_again
root_case '' 1 ask_again
root_case '  ' 1 ask_again
root_case $'a\nb' 1 ask_again
root_case .git/design 1 ask_again
root_case sub 1 other_repository
root_case sub/design 1 other_repository
root_case into-sub 1 other_repository
root_case into-sub/new 1 other_repository
root_case nested 1 other_repository
git clone -q "$REPO" "$WORK/cases/not-downloaded"
REPO="$WORK/cases/not-downloaded"
root_case sub 1 other_repository
rmdir "${REPO:?}/sub"
root_case sub 1 other_repository
adopt compare --root sub --type single_app
expect "compare rejects the same root" 1 "ROOT_CHECK=other_repository"

# Names that differ only in letter case. The index tells on every file system.
new_repo letter-case tree
root_case Design 1 ask_again
check "the tracked name is given" shows "which Git tracks as design: use exactly that spelling"
root_case Design/new 1 ask_again
root_case design 0 accepted false
mv "$REPO/design" "$REPO/moved"
root_case Design 1 ask_again
check "also when the folder is not on disk" shows "which Git tracks as design"
mv "$REPO/moved" "$REPO/design"
git -C "$REPO" mv design/mockups/shared design/mockups/moved
git -C "$REPO" mv design/mockups/moved design/mockups/Shared
commit_all "$REPO" renamed
# shellcheck disable=SC2086
read_only "a viewer folder in another letter case" compare $OPEN
check "its viewer is not offered a change" has "CHANGE_OFFER=none"
check "the reason is given" shows "which Git tracks as design/mockups/Shared"
mkdir "$REPO/Loose"
if [ -e "$REPO/loose" ]; then
  root_case loose 1 ask_again
  check "the name on disk is given" shows "whose name on disk is Loose"
else
  skip "the letter case of an untracked folder (the file system tells the difference)"
fi
new_repo letter-case-adopted tree
add_block "$REPO" Design
adopt compare --type monorepo_apps
check "in an adopted repository it is a pending difference" has "PENDING_COUNT=1"

# Committed files that a sparse checkout leaves out are not absent.
new_repo sparse tree
printf 'junk\n' > "$REPO/design/mockups/example-app/mockup-manifest.js"
commit_all "$REPO" junk
git -C "$REPO" sparse-checkout set scripts docs
adopt check-root --root design
expect "check-root in a sparse checkout" 2
check "it names the sparse checkout" shows "(sparse checkout)"
# shellcheck disable=SC2086
read_only "a sparse checkout" compare $ANSWERS
expect "a design root left out by a sparse checkout" 2 "ADOPTION_OUTCOME=not_completed"
check "no write is offered" lacks "APPROVAL_TOKEN="
git -C "$REPO" sparse-checkout set scripts docs design/mockups/shared
# shellcheck disable=SC2086
read_only "a partly left out design root" compare $ANSWERS
expect "a design root left out in part" 2 "ADOPTION_OUTCOME=not_completed"
adopt check-root --root ui
expect "another design root is not affected" 0 "ROOT_CHECK=accepted" "EMPTY=true"

# ── A conforming tree (AC4) ─────────────────────────────────────────────────

new_repo conforming tree
# shellcheck disable=SC2086
read_only "comparing a conforming tree" compare $OPEN
expect "a conforming tree has no difference" 0 "PENDING_COUNT=0" "LAYOUT_COUNT=0" \
  "MANIFEST_KINDS=Design intent (1)" "NO_MOCKUPS=false" \
  "**0 differences: 0 pending, 0 layout**"
check "no files to write before the home and kind are known" lacks "APPROVAL_TOKEN="
# shellcheck disable=SC2086
read_only "comparing with every answer" compare $ANSWERS
expect "only the configuration would be written" 0 "WRITE_COUNT=1" "WRITE_1_FILE=$CFG" \
  "WRITE_1_UNCOMMITTED=false" "BLOCK_WRITE=yes"

# ── Manifests that do not conform, grouped (AC5, P7) ────────────────────────

new_repo bad-manifests tree
for name in object-literal function-wrapper several-problems; do
  mkdir -p "$REPO/design/mockups/$name"
  cp "$INVALID/$name.js" "$REPO/design/mockups/$name/mockup-manifest.js"
done
mkdir -p "$REPO/design/old/web"
cp "$INVALID/object-literal.js" "$REPO/design/old/web/mockup-manifest.js"
commit_all "$REPO" bad
# shellcheck disable=SC2086
read_only "comparing manifests that do not conform" compare $OPEN
for name in mockups/object-literal mockups/function-wrapper mockups/several-problems old/web; do
  check "one heading for $name" \
    test "$(grep -cF "### \`design/$name/mockup-manifest.js\` — " <<<"$OUT")" = 1
done
check "the file form rule is under each manifest" \
  under "mockups/object-literal/" "**File form** (1). Correction: turn the file into the single data"
check "and under the other one too" under "mockups/function-wrapper/" "**File form** (1)."
check "outside the mockups folder is an entry of that manifest" \
  under "old/web/" "**Outside the mockups folder** (1)."
check "with its file form entry" under "old/web/" "**File form** (1)."
check "each manifest heading counts its places" \
  shows '### `design/old/web/mockup-manifest.js` — 2'
check "every place says what was found and expected" test -z \
  "$(grep '^  - ' <<<"$OUT" | grep -Ev '(found|absent|not readable as data).*expected' || true)"
OUT_REPORT="$OUT"
OUT="$(bash "$REPO/scripts/development-workflow/mockup-manifest-verify.sh" manifest \
  "$REPO/design/mockups/several-problems/mockup-manifest.js" --repo-root "$REPO" || true)"
missing=""
problem_lines=0
while IFS= read -r line; do
  problem_lines=$((problem_lines + 1))
  line="$(sed 's/^PROBLEM=BR[0-9]* //' <<<"$line")"
  grep -qF -- "$line" <<<"$OUT_REPORT" || missing="$line"
done < <(grep '^PROBLEM=' <<<"$OUT")
OUT="$OUT_REPORT"
check "all $problem_lines problems of the verify script are in the report" \
  test "$problem_lines:$missing" != "0:" -a -z "$missing"

# ── The verify script's lines (parser-risk addendum) ────────────────────────

new_repo parser tree
cat > "$REPO/scripts/development-workflow/mockup-manifest-verify.sh" <<'STUB'
#!/usr/bin/env bash
cat <<'LINES'
MANIFEST_RESULT=does_not_conform
MANIFEST_KIND=design-intent
PROBLEM_COUNT=5
PROBLEM=BR10 token a.b.c: --a in index.html line 3: found "x: y=z; expected w"; expected "q"
PROBLEM=BR3 screen one: title: found "a\nb"; expected a non-empty string
PROBLEM=BR10 token d: --d: absent; expected --d: 1
PROBLEM=BR99 manifest: new: found 1; expected 2
PROBLEM=BR2 manifest: frame: found "`x`"; expected phone
LINES
exit 1
STUB
commit_all "$REPO" stub
# shellcheck disable=SC2086
adopt compare $OPEN
expect "a stub's five problems are five differences" 0 "PENDING_COUNT=5"
check "a value with separators stays whole" \
  shows '`token a.b.c: --a in index.html line 3: found "x: y=z; expected w"; expected "q"`'
check "an escaped newline stays escaped" shows 'title: found "a\nb"; expected'
check "two problems of one rule are one entry with two places" shows "**Token mirroring** (2)."
check "an unknown rule is never dropped" shows "**Other contract rule (BR99)** (1)."
check "backticks do not break the code span" shows '``manifest: frame: found "`x`"; expected phone``'
check "rules are ordered by number" test \
  "$(sed -n 's/^- \*\*\([A-Za-z -]*\).*/\1/p' <<<"$OUT" | tr '\n' ',')" = \
  "Top-level fields,Screen fields,Token mirroring,Other contract rule ,"

printf '#!/usr/bin/env bash\nexit 2\n' > "$REPO/scripts/development-workflow/mockup-manifest-verify.sh"
# shellcheck disable=SC2086
read_only "a verify script that cannot run" compare $OPEN
expect "a check that cannot run is Not completed (AC26)" 2 "ADOPTION_OUTCOME=not_completed" \
  "CAUSE=a check could not run: the verify script on design/mockups/example-app/mockup-manifest.js could not run"

# ── Inside the mockups folder (AC6, P6) ─────────────────────────────────────

new_repo inside tree
M="$REPO/design/mockups"
write_manifest "$M/linked-manifest"
mv "$M/linked-manifest/mockup-manifest.js" "$REPO/elsewhere.js"
ln -s ../../../elsewhere.js "$M/linked-manifest/mockup-manifest.js"
ln -s ../../../elsewhere.js "$M/example-app/linked.html"
ln -s ../../../elsewhere.js "$M/example-app/out.png"
ln -s index.html "$M/example-app/in.png"
ln -s example-app "$M/linked-app"
mkdir -p "$M/drafts"
printf 'x\n' > "$M/drafts/Index.HTML"
printf 'x\n' > "$M/drafts/page.html.bak"
cp "$M/example-app/index.html" "$M/example-app/other.htm"
add_submodule "$REPO" design/mockups/ext
# shellcheck disable=SC2086
read_only "comparing the mockups folder" compare $OPEN
check "a linked manifest is an entry of that manifest" under "linked-manifest/" "**Symbolic link** (1)."
check "a linked page" under "Linked pages in the mockups folder" '`design/mockups/example-app/linked.html`'
check "a link out of the root" under "Links out of the design root in the mockups folder" "example-app/out.png"
check "a link inside the root is no difference" lacks "in.png"
check "a linked folder" under "Linked folders in the mockups folder" "design/mockups/linked-app"
check "a submodule" under "Git submodules" "design/mockups/ext"
check "a page in any letter case, not a .bak file" \
  under "Pages without a manifest" '`design/mockups/drafts`: found Index.HTML and no manifest'
check "a page beside a manifest is covered" lacks "other.htm"
expect "six differences, one question" 0 "PENDING_COUNT=6" "QUESTION_COUNT=1" \
  "QUESTION_1_FOLDER=design/mockups/drafts" "QUESTION_1_KIND=pages"
# shellcheck disable=SC2086
adopt compare $OPEN --not-mockup design/mockups/drafts/ --not-mockup design/mockups/linked-app
expect "an answer settles a page folder, never a link in the mockups folder" 0 "PENDING_COUNT=5" \
  "QUESTION_COUNT=0" "NOT_MOCKUP_UNUSED=design/mockups/linked-app"

# mockups_case <name> <found> — the mockups folder itself is the difference.
mockups_case() {
  # shellcheck disable=SC2086
  read_only "$1" compare $OPEN
  check "$1" under "### Mockups folder — 1" "\`design/mockups\`: found $2"
}
new_repo mockups-link tree
mv "$REPO/design/mockups" "$REPO/moved"
ln -s ../moved "$REPO/design/mockups"
mockups_case "a linked mockups folder" "a symbolic link"
new_repo mockups-file
mkdir "$REPO/design"
touch "$REPO/design/mockups"
mockups_case "a mockups folder that is a file" "a file"
expect "nothing under it is compared" 0 "PENDING_COUNT=1"
new_repo mockups-sub
add_submodule "$REPO" design/mockups
mockups_case "a mockups folder that is a submodule" "a Git submodule"

if [ "$(id -u)" = 0 ]; then
  skip "unreadable folders (running as root)"
else
  new_repo unreadable tree
  mkdir -p "$REPO/design/mockups/locked" "$REPO/design/notes"
  chmod 000 "$REPO/design/mockups/locked" "$REPO/design/notes"
  # shellcheck disable=SC2086
  adopt compare $OPEN
  expect "folders that cannot be read, on both sides" 0 "PENDING_COUNT=2" \
    "### Folders that cannot be read — 2"
  chmod 755 "$REPO/design/mockups/locked" "$REPO/design/notes"
  chmod 000 "$REPO/design/mockups"
  # shellcheck disable=SC2086
  adopt compare $OPEN
  chmod 755 "$REPO/design/mockups"
  expect "a mockups folder that cannot be read" 0 "PENDING_COUNT=1" "### Mockups folder — 1"
fi

# ── Outside the mockups folder (AC6, AC7, D15) ──────────────────────────────

new_repo around tree
D="$REPO/design"
mkdir -p "$D/drafts" "$D/covered/deep" "$D/linkpage" "$REPO/pages" "$D/half" "$D/inner-link"
printf 'x\n' > "$D/drafts/page.html"
write_manifest "$D/covered"
printf 'x\n' > "$D/covered/deep/page.html"
ln -s ../../pages/p.html "$D/linkpage/p.html"
ln -s ../pages "$D/linked-in"
ln -s "$WORK" "$D/linked-out"
ln -s ../../pages/m.js "$D/half/mockup-manifest.js"
printf 'x\n' > "$D/half/half.html"
ln -s ../mockups/example-app/mockup-manifest.js "$D/inner-link/mockup-manifest.js"
ln -s ../pages/logo.png "$D/logo.png"
ln -s README.md "$D/readme-link"
add_submodule "$REPO" design/external
# shellcheck disable=SC2086
read_only "comparing around the mockups folder" compare $OPEN
check "pages without a manifest" under "Pages without a manifest — 3" "design/drafts"
check "a linked page counts as a page" under "Pages without a manifest" \
  "p.html (a symbolic link, content not read)"
check "a manifest linked out of the root covers no page" under "Pages without a manifest" "design/half"
check "and is a layout difference" under "### Links out of the design root — 2" "half/mockup-manifest.js"
check "so is any other file linked out" under "### Links out of the design root — 2" "design/logo.png"
check "a manifest above covers a page" lacks "design/covered/deep"
check "a manifest outside the mockups folder" under "design/covered/" "**Outside the mockups folder** (1)."
check "a manifest linked inside the root is read as a file" \
  under "design/inner-link/" "**Outside the mockups folder** (1)."
check "linked folders are asked about, inside or outside the repository" \
  under "### Linked folders — 2" "design/linked-out"
check "a submodule" under "Git submodules — 1" "design/external"
check "links inside the root are no difference" lacks "readme-link"
expect "five questions" 0 "QUESTION_COUNT=5"
# shellcheck disable=SC2086
adopt compare $OPEN --not-mockup design/drafts --not-mockup design/linkpage \
  --not-mockup design/half --not-mockup design/linked-in --not-mockup design/linked-out
check "answers take the folders out of the report" lacks "Pages without a manifest"
check "the submodule stays" under "Git submodules — 1" "design/external"
expect "no question is left" 0 "QUESTION_COUNT=0"

git clone -q "$REPO" "$WORK/cases/around-clone"
REPO="$WORK/cases/around-clone"
# shellcheck disable=SC2086
adopt compare $OPEN
check "a submodule that is not downloaded" under "Git submodules — 1" "design/external"
rmdir "${REPO:?}/design/external"
# shellcheck disable=SC2086
adopt compare $OPEN
check "a submodule whose folder is gone" under "Git submodules — 1" "design/external"

new_repo odd-names tree
NEWLINE_NAME=$'new\nline'
for folder in -x "a b" "$NEWLINE_NAME" ñu; do
  mkdir -p "$REPO/design/$folder"
  printf 'x\n' > "$REPO/design/$folder/p.html"
done
# shellcheck disable=SC2086
adopt compare $OPEN
expect "names with a hyphen, space, newline or accent" 0 "QUESTION_COUNT=4" \
  'QUESTION_1_FOLDER=design/-x' 'QUESTION_2_FOLDER=design/a b' 'QUESTION_3_FOLDER=design/new\nline'
FOURTH="$(value QUESTION_4_FOLDER)"
# shellcheck disable=SC2086
adopt compare $OPEN --not-mockup design/-x --not-mockup "design/a b" --not-mockup "$FOURTH" \
  --not-mockup 'design/new\nline'
expect "each can be answered" 0 "QUESTION_COUNT=0" "PENDING_COUNT=0"

# ── The repository root as design root (D16) ────────────────────────────────

new_repo repo-root
write_scaffold "$REPO" "0.10.0"
mkdir "$REPO/drafts"
printf 'x\n' > "$REPO/drafts/page.html"
ln -s "$WORK" "$REPO/linked"
add_submodule "$REPO" external
adopt compare --root . --type monorepo_apps
expect "nothing outside the mockups folder is asked or reported" 0 "PENDING_COUNT=0" \
  "LAYOUT_COUNT=0" "QUESTION_COUNT=0"
add_submodule "$REPO" mockups/ext
mv "$REPO/tokens.json" "$WORK/tokens-outside.json"
ln -s "$WORK/tokens-outside.json" "$REPO/tokens.json"
adopt compare --root . --type monorepo_apps
check "a submodule under the mockups folder still is one" under "Git submodules — 1" "mockups/ext"
check "a token file linked out of the repository counts as missing" \
  under "Missing file — 1" "tokens.json"

# ── A bad design root in an adopted repository (AC6) ────────────────────────

new_repo bad-root
touch "$REPO/file"
ln -s nowhere "$REPO/broken"
ln -s "$WORK" "$REPO/outside"
add_submodule "$REPO" sub
ln -s sub "$REPO/into-sub"
commit_all "$REPO" roots
cp "$REPO/$CFG" "$WORK/config-original"
for root in file file/x broken broken/x outside sub sub/x into-sub; do
  cp "$WORK/config-original" "$REPO/$CFG"
  add_block "$REPO" "$root"
  read_only "block root '$root'" compare --type single_app
  expect "block root '$root' is the only difference" 0 "PENDING_COUNT=1" \
    "Nothing under the design root was compared."
done
check "a submodule says another repository is not supported yet" \
  shows "a design tree in another repository is not supported yet"

# ── Layout differences (AC8, BR6) ───────────────────────────────────────────

new_repo layout tree
git -C "$REPO" rm -q design/mockups/README.md
edit 's/framework text/edited text/' "$REPO/design/README.md"
# shellcheck disable=SC2086
adopt compare $ANSWERS
expect "a missing README and an edited section do not hold the block" 0 "PENDING_COUNT=0" \
  "LAYOUT_COUNT=2" "BLOCK_WRITE=yes"
check "the missing README" under "Missing file — 1" '`design/mockups/README.md`: found nothing'
check "the edited section" under "Framework section — 1" "design/README.md"
mv "$REPO/design/README.md" "$WORK/moved-readme"
mkdir "$REPO/design/README.md"
# shellcheck disable=SC2086
adopt compare $OPEN
check "a folder in the place of a file counts as missing" under "Missing file — 2" "found a folder"

# markers <name> <edit> <expected layout count>
markers() {
  new_repo "markers-$PASS-$FAIL" tree
  python3 -I - "$REPO/design/README.md" "$2" <<'PY'
import sys
path, edit = sys.argv[1:]
text = open(path, encoding="utf-8").read()
start, end = "<!-- TEMPLATE-OWNED-START -->", "<!-- TEMPLATE-OWNED-END -->"
if edit == "no-start":
    text = text.replace(start, "")
elif edit == "no-end":
    text = text.replace(end, "")
elif edit == "two-pairs":
    text += "\n%s\nother\n%s\n" % (start, end)
elif edit == "crlf":
    text = text.replace("\n", "\r\n")
elif edit == "sentence":
    text = "The %s marker opens it.\n" % start + text
open(path, "w", encoding="utf-8", newline="").write(text)
PY
  # shellcheck disable=SC2086
  adopt compare $OPEN
  expect "markers: $1" 0 "LAYOUT_COUNT=$3"
}
markers "no start" no-start 1
markers "no end" no-end 1
markers "two pairs, the first is used" two-pairs 0
markers "CRLF reads as LF" crlf 0
markers "a marker inside a sentence is not one" sentence 0

new_repo placement tree
adopt compare --root design --type single_app
expect "a per-app mockup is misplaced in Single app" 0 "LAYOUT_COUNT=1" "### Mockup placement — 1"
cp -R "$REPO/design/mockups/example-app/." "$REPO/design/mockups/"
mkdir -p "$REPO/design/mockups/group"
cp -R "$REPO/design/mockups/example-app" "$REPO/design/mockups/group/app"
adopt compare --root design --type knowledge_repo
check "a mockup in the mockups folder and one two folders deep" \
  under "Mockup placement — 2" "group/app"
check "both shapes are reported once" under "Mixed layouts — 1" '`design/mockups`'
add_block "$REPO"
adopt compare --type unknown
check "with no confirmed type placement is not compared" \
  shows "Mockup placement was not compared: the repository type was not confirmed."

new_repo linked-token tree
mv "$REPO/design/tokens.json" "$REPO/tokens.json"
ln -s ../tokens.json "$REPO/design/tokens.json"
# shellcheck disable=SC2086
adopt compare $OPEN
expect "a linked token file is missing and its manifest does not conform" 0 "PENDING_COUNT=1" \
  "LAYOUT_COUNT=1"
check "as a problem of the manifest" under "example-app/" "**Page and token files** (1)."

# Kinds per screen and state (#2408). write_kinds <file kind> <own kind of
# home> <own kind of home's state>: the second screen, about, inherits.
write_kinds() {
  cat > "$REPO/design/mockups/example-app/mockup-manifest.js" <<DOC
window.__MOCKUP_MANIFEST__ = {
  "\$kind": "$1", "\$status": "complete", "default_screen": "home",
  "frame": "browser", "navigation": [],
  "screens": [{ "screen_id": "home", "kind": "html", "\$kind": "$2",
    "states": [{ "state_id": "empty", "initial": true, "\$kind": "$3" }] },
    { "screen_id": "about", "kind": "html" }]
};
DOC
}
new_repo mixed-kinds tree
write_kinds reproduction reproduction design-intent
# shellcheck disable=SC2086
read_only "comparing a mixed manifest" compare $OPEN
expect "a mixed manifest is counted once, under its file kind" 0 "PENDING_COUNT=0" \
  "MANIFEST_KINDS=Reproduction (1)"
mv "$REPO/design/tokens.json" "$REPO/tokens.json"
ln -s ../tokens.json "$REPO/design/tokens.json"
# shellcheck disable=SC2086
adopt compare $OPEN
expect "its linked token file is missing, as for a Design intent one" 0 "PENDING_COUNT=1" \
  "LAYOUT_COUNT=1" "MANIFEST_KINDS=Reproduction (1)"
check "as a problem of the mixed manifest" under "example-app/" "**Page and token files** (1)."
write_kinds reproduction reproduction reproduction
# shellcheck disable=SC2086
adopt compare $OPEN
expect "a linked token file is no problem when every kind is Reproduction" 0 "PENDING_COUNT=0" \
  "LAYOUT_COUNT=1"
write_kinds reproduction Reproduction ""
# shellcheck disable=SC2086
adopt compare $OPEN
check "an invalid kind on a screen is under its heading" under "example-app/" "**Screen fields** (1)."
check "an invalid kind on a state is under its heading" under "example-app/" "**State fields** (1)."

# The verify script still answers, through a copy; the module itself is broken.
SCRIPTS="$REPO/scripts/development-workflow"
write_kinds reproduction reproduction design-intent
cp "$SCRIPTS/mockup-manifest-verify.py" "$SCRIPTS/verify-copy.py"
edit 's/mockup-manifest-verify\.py/verify-copy.py/g' "$SCRIPTS/mockup-manifest-verify.sh"
# shellcheck disable=SC2086
adopt compare $OPEN
expect "the copied verify script answers" 0 "PENDING_COUNT=1"
printf 'raise RuntimeError("broken")\n' > "$SCRIPTS/mockup-manifest-verify.py"
# shellcheck disable=SC2086
read_only "a verify module that cannot be loaded" compare $OPEN
expect "a verify module that cannot be loaded is a check that could not run" 2 \
  "ADOPTION_OUTCOME=not_completed"
check "no write is offered then" lacks "APPROVAL_TOKEN="

new_repo no-mockups
mkdir "$REPO/design"
touch "$REPO/design/.gitkeep"
# shellcheck disable=SC2086
adopt compare $OPEN
expect "a tree with no mockup names its files" 0 "NO_MOCKUPS=true" "EMPTY=false" \
  'There are no mockups yet.' '- `design/.gitkeep`' "CHANGE_OFFER=install_viewer"

# ── Repository type and inputs (AC16, BR4) ──────────────────────────────────

# usage_case <name> <args...> — exit 2 with nothing on stdout.
usage_case() {
  local name="$1" rc=0
  shift
  OUT="$(bash "$REPO/scripts/development-workflow/design-adoption.sh" "$@" 2>/dev/null)" || rc=$?
  check "caller error: $name" test "$rc:$OUT" = "2:"
}
new_repo inputs tree
# usage_inputs <name> <subcommand> <args...> — the same, on REPO with a source.
usage_inputs() {
  local name="$1" sub="$2"
  shift 2
  usage_case "$name" "$sub" --repo-root "$REPO" --template-source "$TEMPLATE" "$@"
}
usage_case "no subcommand"
usage_case "an unknown subcommand" other
usage_case "no repository" start
usage_case "a repository that is not a folder" start --repo-root "$REPO/none"
usage_case "a folder that is not the top of the repository" check-root --repo-root "$REPO/design" --root x
usage_inputs "an unknown option" compare --root design --type single_app --other x
usage_case "an option of another subcommand" start --repo-root "$REPO" --root design
usage_inputs "a missing value" compare --root
usage_inputs "no type" compare --root design
usage_inputs "an unknown type" compare --root design --type other
usage_inputs "an unconfirmed type with no block" compare --root design --type unknown
usage_inputs "Knowledge repository with Single app" compare --root design --type single_app --home knowledge
usage_inputs "Product repository with Knowledge repo" compare --root design --type knowledge_repo --home product
usage_inputs "accepting a change that is not offered" compare --root design --type single_app --accept-change
usage_inputs "a product with no starter tree" compare --root design --type single_app --product P
usage_inputs "apply with no token" apply --root design --type monorepo_apps --home product --kind design-intent
add_block "$REPO"
usage_inputs "a root in an adopted repository" compare --root design --type single_app
usage_inputs "a type the block's home excludes" compare --type knowledge_repo

# ── Viewer state (AC17 to AC20, AC22, Viewer resolution) ────────────────────

# viewer_case <name> <state> <offer> <result> — REPO's design root.
viewer_case() {
  # shellcheck disable=SC2086
  read_only "viewer: $1" compare $OPEN
  expect "viewer: $1" 0 "VIEWER_STATE=$2" "CHANGE_OFFER=$3" "VIEWER_RESULT=$4"
}
OLD="$WORK/old-viewer"
write_scaffold "$OLD" "0.9.0"
new_repo viewer tree
SHARED_DIR="$REPO/design/mockups/shared"
viewer_case "current" current none unchanged_current
cp "$OLD"/mockups/shared/viewer.* "$SHARED_DIR/"
viewer_case "an earlier version, ordered by number" earlier update_viewer refused
check "the earlier version is named" shows "template version v0.9.0"
edit 's/v0.10.0/v0.9.0/' "$REPO/$CFG"
cp "$TEMPLATE/$SCAFFOLD_DIR"/mockups/shared/viewer.* "$SHARED_DIR/"
viewer_case "a version newer than the named one" own none unchanged_own
git -C "$REPO" checkout -q -- "$CFG"
cp "$OLD/mockups/shared/viewer.js" "$SHARED_DIR/"
viewer_case "files of different versions" own none unchanged_own
printf 'mine\n' >> "$SHARED_DIR/viewer.js"
viewer_case "an edited file" own none unchanged_own
rm "${SHARED_DIR:?}/viewer.js"
viewer_case "only one file" own none unchanged_own
rm "${SHARED_DIR:?}/viewer.css"
viewer_case "neither file" missing install_viewer refused
check "a page that links the missing stylesheet does not conform" has "PENDING_COUNT=1"
rmdir "${SHARED_DIR:?}"
viewer_case "no shared folder" missing install_viewer refused
touch "$SHARED_DIR"
viewer_case "a file where the shared folder is expected" own none unchanged_own
rm "${SHARED_DIR:?}"
ln -s ../../.. "$SHARED_DIR"
viewer_case "a linked shared folder" own none unchanged_own

new_repo viewer-submodule
add_submodule "$REPO" design/mockups/shared
viewer_case "a shared folder that is a submodule" own none unchanged_own
check "which the comparison leaves out" lacks "Git submodules"
if [ "$(id -u)" = 0 ]; then
  skip "viewer: a shared folder that cannot be read (running as root)"
else
  new_repo viewer-locked tree
  chmod 000 "$REPO/design/mockups/shared"
  # shellcheck disable=SC2086
  adopt compare $OPEN
  chmod 755 "$REPO/design/mockups/shared"
  expect "viewer: a shared folder that cannot be read" 0 "VIEWER_STATE=own" "CHANGE_OFFER=none"
fi
new_repo viewer-blocked
mkdir "$REPO/design"
touch "$REPO/design/mockups"
viewer_case "a file where the mockups folder is expected" own none unchanged_own
new_repo viewer-link tree
mv "$REPO/design" "$REPO/ui"
ln -s ui "$REPO/design"
viewer_case "a linked design root" own none unchanged_own

# version_case <recorded> <TEMPLATE_VERSION> <offer>
version_case() {
  new_repo "version-$PASS-$FAIL"
  edit "s/\"v0.10.0\"/\"$1\"/" "$REPO/$CFG"
  # shellcheck disable=SC2086
  read_only "recorded version '$1'" compare $ANSWERS
  expect "recorded version '$1'" 0 "TEMPLATE_VERSION=$2" "CHANGE_OFFER=$3" "BLOCK_WRITE=yes"
}
version_case v0.10.0 v0.10.0 starter_tree
version_case 0.10.0 v0.10.0 starter_tree
for recorded in "" v0.10 v0.10.0-rc1 latest; do
  version_case "$recorded" none none
  check "'$recorded' is not a recorded version" shows "no template version is recorded"
done
version_case v99.0.0 v99.0.0 none
check "an unreadable version is Not available" has "VIEWER_RESULT=not_available"
check "and the Framework sections are said not to be compared" \
  shows "The Framework sections were not compared: template version v99.0.0 could not be read."

new_repo no-source tree
GOOD_TEMPLATE="$TEMPLATE"
TEMPLATE="$WORK/secret-token-source"
# shellcheck disable=SC2086
adopt compare $OPEN
expect "a source that cannot be read" 0 "VIEWER_STATE=not_available" "CHANGE_OFFER=none"
check "the source is never printed" lacks secret-token-source

# A version that lacks a file only the starter tree needs (AC23).
TEMPLATE="$WORK/template-incomplete"
git clone -q "$GOOD_TEMPLATE" "$TEMPLATE"
git -C "$TEMPLATE" rm -q "$SCAFFOLD_DIR/tokens.json"
commit_all "$TEMPLATE" incomplete
git -C "$TEMPLATE" tag v0.11.0
new_repo incomplete
edit 's/v0.10.0/v0.11.0/' "$REPO/$CFG"
# shellcheck disable=SC2086
adopt compare $ANSWERS
expect "no starter tree without one of its files" 0 "CHANGE_OFFER=none" \
  "VIEWER_RESULT=not_available" "BLOCK_WRITE=yes"
write_scaffold "$REPO/design" "0.9.0"
viewer_case "but the viewer needs only its own files" earlier update_viewer refused
TEMPLATE="$GOOD_TEMPLATE"

# An unexpected error is a run that ended, never a silent caller error.
new_repo unexpected tree
edit 's/^def build_report(comparison):$/def build_report(comparison):\
    raise KeyError("planted")/' "$REPO/scripts/development-workflow/design-adoption.py"
# shellcheck disable=SC2086
read_only "an unexpected error" compare $OPEN
expect "an unexpected error ends as Not completed" 2 "ADOPTION_OUTCOME=not_completed" \
  "CAUSE=an unexpected KeyError stopped the run"

# ── Labels (Outcome coverage) ───────────────────────────────────────────────

OUT="$(python3 -I -B - "$BASE/scripts/development-workflow/design-adoption.py" \
  "$REPO_ROOT/docs/workflow/development-workflow/mockup-framework.md" <<'PY'
import importlib.util
import sys
spec = importlib.util.spec_from_file_location("design_adoption", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
text = open(sys.argv[2], encoding="utf-8").read()
_, found, rest = text.partition("\n## Adopting the framework in an existing repository\n")
section = rest.split("\n## ")[0]
if not found:
    print("no adoption section")
for table in (module.OUTCOMES, module.VIEWER_STATES, module.VIEWER_RESULTS):
    for label in table.values():
        if "| %s |" % label not in section:
            print("not in the section's tables: " + label)
PY
)"
check "every label the module can print is in the section's tables" test -z "$OUT"

finish
