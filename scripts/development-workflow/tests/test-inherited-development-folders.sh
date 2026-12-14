#!/usr/bin/env bash
# Development folders inherited from the template are ignored elsewhere (#2308).
# covers: scripts/development-workflow/workflow-lib.sh
# covers: scripts/development-workflow/workflow-portfolio-scan.py
# covers: scripts/development-workflow/discover-workflow-state.sh
# covers: scripts/development-workflow/workflow-next-action.sh
# covers: scripts/development-workflow/workflow-batch-plan.sh
# covers: scripts/development-workflow/changelog-fragments.sh
# covers: scripts/development-workflow/template-development-folders.sh
# covers: scripts/development-workflow/template-development-folders.txt
set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"
S="$REPO_ROOT/scripts/development-workflow"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

passed=0
failed=0
check() {
  if [ "$2" = "$3" ]; then
    passed=$((passed + 1))
    echo "PASS: $1"
  else
    failed=$((failed + 1))
    echo "FAIL: $1 - expected '$2', got '$3'"
  fi
}

# A real entry of the list, so the case fails if the list loses it.
INHERITED="$(grep -m1 -E '^[0-9]{14}_[0-9]+-' "$S/template-development-folders.txt")"
rest="${INHERITED#*_}"
NUMBER="${rest%%-*}"

# Offline ssh: only the "github-work" alias is configured to reach GitHub.
mkdir -p "$TMP_ROOT/sshbin"
cat > "$TMP_ROOT/sshbin/ssh" <<'MOCK_SSH'
#!/usr/bin/env bash
host="${*: -1}"
[ "$host" = "github-work" ] && host=github.com
printf 'hostname %s\n' "$host"
MOCK_SSH
chmod +x "$TMP_ROOT/sshbin/ssh"
PATH="$TMP_ROOT/sshbin:$PATH"

# new_repo <name> <origin-url>: a repository holding only the inherited folder.
new_repo() {
  local repo="$TMP_ROOT/$1" folder
  git init -q "$repo"
  git -C "$repo" remote add origin "$2"
  folder="$repo/docs/specs/developments/$INHERITED"
  mkdir -p "$folder"
  printf '**Issue**: #%s\n' "$NUMBER" > "$folder/1_x_specs.md"
  printf '%s\n' "$repo"
}
CONSUMER="$(new_repo consumer https://github.com/acme/product.git)"
TEMPLATE="$(new_repo template https://github.com/LHPaul/AI-dev-framework-template)"
ALIAS="$(new_repo alias git@github-work:lhpaul/ai-dev-framework-template.git)"

number_of() {
  bash -c 'source "$1/workflow-lib.sh"; extract_github_issue_number "$2"' _ "$S" "$1/docs/specs/developments/$2"
}
MIRROR="$(new_repo mirror https://git.example.com/lhpaul/ai-dev-framework-template.git)"
SSH_URL="$(new_repo sshurl ssh://git@github.com/lhpaul/ai-dev-framework-template.git)"
check "consumer: inherited folder has no issue number" "" "$(number_of "$CONSUMER" "$INHERITED")"
check "template: the same folder keeps its number" "$NUMBER" "$(number_of "$TEMPLATE" "$INHERITED")"
check "template through an SSH alias keeps its number" "$NUMBER" "$(number_of "$ALIAS" "$INHERITED")"

check "template through an ssh:// URL keeps its number" "$NUMBER" "$(number_of "$SSH_URL" "$INHERITED")"
check "a same-named mirror on another host is a consumer" "" "$(number_of "$MIRROR" "$INHERITED")"
for origin in git://server/lhpaul/ai-dev-framework-template.git git@server:lhpaul/ai-dev-framework-template.git; do
  git -C "$MIRROR" remote set-url origin "$origin"
  check "a dotless host that is not GitHub is a consumer: $origin" "" "$(number_of "$MIRROR" "$INHERITED")"
  check "scan agrees for $origin" "False" "$(python3 -c '
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("scan", Path(sys.argv[1]) / "workflow-portfolio-scan.py")
scan = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scan)
print(scan.is_framework_template(sys.argv[2].removesuffix(".git")))
' "$S" "$origin")"
done
git -C "$MIRROR" remote set-url origin https://git.example.com/lhpaul/ai-dev-framework-template.git

OWN="20990101000000_${NUMBER}-own-work"
mkdir -p "$CONSUMER/docs/specs/developments/$OWN"
check "consumer: own folder keeps its number" "$NUMBER" "$(number_of "$CONSUMER" "$OWN")"

# discover reads the repository holding the script, so run a copy from there.
mkdir -p "$CONSUMER/scripts/development-workflow"
find "$S" -maxdepth 1 -type f -exec cp {} "$CONSUMER/scripts/development-workflow/" \;
listing="$(cd "$CONSUMER" && bash scripts/development-workflow/discover-workflow-state.sh 2>/dev/null | sed -n '/== development folders ==/,$p')" || true
check "discover: lists the own folder only" "docs/specs/developments/$OWN" \
  "$(printf '%s\n' "$listing" | grep '^docs/specs' || true)"

# The other readers, run from the copy of the scripts inside the consumer.
for script in workflow-next-action.sh workflow-batch-plan.sh; do
  flag=()
  [ "$script" = workflow-next-action.sh ] && flag=(--development)
  rc=0
  out="$(cd "$CONSUMER" && WORKFLOW_SKIP_FETCH=1 bash "scripts/development-workflow/$script" \
    ${flag[@]+"${flag[@]}"} "docs/specs/developments/$INHERITED" 2>&1)" || rc=$?
  check "$script: does not act on an inherited folder" "yes" \
    "$(case "$out" in (*"inherited from the framework template"* | *"Skipping inherited template"*) echo yes ;; (*) echo "no: rc=$rc $out" ;; esac)"
done

# Portfolio scan local evidence, without network: ls-remote reads a local ref set.
scan() {
  python3 - "$S" "$1" "$NUMBER" <<'PY'
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location('scan', Path(sys.argv[1]) / 'workflow-portfolio-scan.py')
scan = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scan)
real = scan.run
scan.run = lambda args, root: '' if args[1] == 'ls-remote' else real(args, root)
try:
    folder = scan.current_local_evidence(Path(sys.argv[2]))[0].get(int(sys.argv[3]), {})
except scan.ReadError as exc:
    print(f'error: {exc}')
    raise SystemExit
name = Path(folder.get('development_path', 'none')).name
print(f"{name} spec={folder.get('spec')} duplicates={len(folder.get('duplicates', []))}")
PY
}
check "scan: inherited folder does not collide with own work" "$OWN spec=False duplicates=0" "$(scan "$CONSUMER")"
check "scan: template still reads its folder" "$INHERITED spec=True duplicates=0" "$(scan "$TEMPLATE")"
check "scan: template through an SSH alias reads its folder" "$INHERITED spec=True duplicates=0" "$(scan "$ALIAS")"
check "scan: a same-named mirror ignores the folder" "none spec=None duplicates=0" "$(scan "$MIRROR")"
mkdir -p "$CONSUMER/docs/specs/developments/20990102000000_${NUMBER}-second"
check "scan: two own folders are reported, not fatal" "$OWN spec=False duplicates=2" "$(scan "$CONSUMER")"
held="$(python3 -c '
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("scan", Path(sys.argv[1]) / "workflow-portfolio-scan.py")
scan = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scan)
card = {"item_id": "i", "project_id": "p", "status": "Backlog", "type": "Bug"}
try:
    scan.complete_record(None, "acme/product", {"number": 7, "created_at": "2026-01-01T00:00:00Z"}, card,
                         {7: {"duplicates": ["a", "b"]}}, {}, [], Path(sys.argv[2]))
except scan.EvidenceIncomplete as exc:
    print(exc)
' "$S" "$CONSUMER")"
check "scan: the duplicated item alone is held" "Duplicate development folders for #7: a, b" "$held"

# Completeness script, on a copy of the scripts inside a fake template.
mkdir -p "$TEMPLATE/scripts/development-workflow"
cp "$S/workflow-lib.sh" "$S/template-development-folders.sh" "$S/template-development-folders.txt" \
  "$TEMPLATE/scripts/development-workflow/"
tool="$TEMPLATE/scripts/development-workflow/template-development-folders.sh"
mkdir -p "$TEMPLATE/docs/specs/developments/20990101000000_9999-new"
rc=0
out="$(bash "$tool" --check)" || rc=$?
check "check: an unlisted folder fails" "1 UNLISTED_FOLDER=20990101000000_9999-new" "$rc $(printf '%s\n' "$out" | head -1)"
bash "$tool" --write >/dev/null
check "write then check: complete" "TEMPLATE_FOLDERS_RESULT=complete" "$(bash "$tool" --check)"
# The CI gate: the command markdown-lint.yml runs, on a PR to main.
cp "$S/changelog-fragments.sh" "$TEMPLATE/scripts/development-workflow/"
gate() {
  local rc=0
  GITHUB_BASE_REF="$1" bash "$TEMPLATE/scripts/development-workflow/changelog-fragments.sh" validate >/dev/null 2>&1 || rc=$?
  printf '%s\n' "$rc"
}
mkdir -p "$TEMPLATE/docs/specs/developments/20990103000000_9998-later"
check "gate: an unlisted folder fails a PR to main" "1" "$(gate main)"
check "gate: a PR to develop is not asked to list it" "0" "$(gate develop)"
bash "$tool" --write >/dev/null
check "gate: passes once the folder is listed" "0" "$(gate main)"
git -C "$TEMPLATE" remote set-url origin https://github.com/acme/product.git
check "check: does nothing outside the template" "TEMPLATE_FOLDERS_RESULT=not_template" "$(bash "$tool" --check)"

# Enforced for what reaches main, where repositories are created and synced
# from; spec and plan PRs into develop do not have to touch the list.
if [ "${GITHUB_BASE_REF:-${GITHUB_REF_NAME:-}}" = "main" ]; then
  rc=0
  out="$(bash "$S/template-development-folders.sh" --check)" || rc=$?
  check "this checkout: every template folder is listed ($out)" "0" "$rc"
fi

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
