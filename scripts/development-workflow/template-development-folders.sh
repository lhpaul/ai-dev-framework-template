#!/usr/bin/env bash
# Keeps template-development-folders.txt complete (#2308). Template repository
# only: it reads the folders under docs/specs/developments/ of this checkout.
#
#   template-development-folders.sh --check   exit 1 and name unlisted folders
#   template-development-folders.sh --write   append the unlisted folders
#
# --write appends and never removes: a repository created from an older
# template still holds folders the template has since renamed or deleted.
set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/workflow-lib.sh"

mode="${1:-}"
case "$mode" in
  --check | --write) ;;
  *)
    echo "Usage: template-development-folders.sh --check|--write" >&2
    exit 64
    ;;
esac

repo_root="$(workflow_repo_root)"
if ! workflow_repo_is_framework_template "$repo_root"; then
  echo "TEMPLATE_FOLDERS_RESULT=not_template"
  exit 0
fi

list="$SCRIPT_DIR/template-development-folders.txt"
missing=()
for folder in "$repo_root"/docs/specs/developments/*/; do
  [ -d "$folder" ] || continue
  folder="${folder%/}"
  grep -qxF -- "${folder##*/}" "$list" || missing+=("${folder##*/}")
done

if [ "${#missing[@]}" -eq 0 ]; then
  echo "TEMPLATE_FOLDERS_RESULT=complete"
  exit 0
fi

printf 'UNLISTED_FOLDER=%s\n' ${missing[@]+"${missing[@]}"}
if [ "$mode" = "--check" ]; then
  echo "TEMPLATE_FOLDERS_RESULT=incomplete"
  echo "Run: scripts/development-workflow/template-development-folders.sh --write"
  exit 1
fi
printf '%s\n' ${missing[@]+"${missing[@]}"} >> "$list"
echo "TEMPLATE_FOLDERS_RESULT=updated"
