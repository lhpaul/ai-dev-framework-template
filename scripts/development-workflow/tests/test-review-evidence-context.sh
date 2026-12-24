#!/usr/bin/env bash
# duration: 15
# covers: scripts/development-workflow/tests/test-review-evidence-context.py
# covers: scripts/development-workflow/review-evidence-context.py
# covers: scripts/development-workflow/workflow-lib.sh
# covers: scripts/development-workflow/local-finding-deferral.py
set -euo pipefail
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
python3 "$SCRIPT_DIR/test-review-evidence-context.py"

# --- Finding deferrals are not review evidence (#2344) ---
# A stubbed gh serves synthetic comments and permissions through the real
# collector; nothing is posted.
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/../workflow-lib.sh"
FD_DIR="$(mktemp -d)"
export FD_DIR
trap 'rm -rf "${FD_DIR:?}"' EXIT
mkdir "$FD_DIR/bin"
cat >"$FD_DIR/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  "pr view 42 "*) printf '{"headRefOid":"%s","body":"Description"}' "$FD_HEAD" ;;
  *"issues/42/comments"*) cat "$FD_DIR/comments" ;;
  *"/collaborators/writer/permission"*) printf 'write\n' ;;
  *"/collaborators/reader/permission"*) printf 'read\n' ;;
  *"/collaborators/outsider/permission"*) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  *) echo 'gh: Bad Gateway (HTTP 502)' >&2; exit 1 ;;
esac
GH
chmod +x "$FD_DIR/bin/gh"
export FD_HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
PATH="$FD_DIR/bin:$PATH"
fd_failed=0
fd_check() { # <name> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "PASS $1"
  else fd_failed=1; echo "FAIL $1: expected [$2], got [$3]"; fi
}
fd_comment() { # <id> <login> <body> [updated_at] [type]
  jq -cn --argjson id "$1" --arg login "$2" --arg body "$3" --arg at "${4:-2026-01-01T00:00:00Z}" \
    --arg type "${5:-User}" '{id:$id,user:{login:$login,type:$type},created_at:$at,updated_at:$at,body:$body}'
}
# fd_sha <comment>... : the fingerprint, or "unavailable"
fd_sha() {
  { fd_comment 1 writer Feedback; [ "$#" -eq 0 ] || printf '%s\n' "$@"; } | jq -s '[.]' >"$FD_DIR/comments"
  if workflow_collect_review_evidence acme/widgets 42 "$FD_HEAD" "$FD_DIR/context" 2>/dev/null; then
    jq -r .snapshot_sha256 "$FD_DIR/context"
  else
    echo unavailable
  fi
}
fd_same() { fd_check "$1" "$2" "$3"; }
fd_differs() { fd_check "$1" different "$([ "$2" != "$3" ] && [ "$3" != unavailable ] && echo different || echo "same or unavailable")"; }
fd_marker() { # [reason] [head] [follow_up]
  jq -rn --arg reason "${1:-Tracked}" --arg head "${2:-$FD_HEAD}" --arg follow "${3:-#7}" \
    '"<!-- reviewer-finding-deferral:v1 \({platform:"local-ai-reviewer",head:$head,finding:"lf-1111111111111111",follow_up:$follow,reason:$reason} | tojson) -->"'
}
LATER=2026-01-02T00:00:00Z
base="$(fd_sha)"
M="$(fd_marker)"
fd_same deferral_posted "$base" "$(fd_sha "$(fd_comment 2 writer "$M")")"
fd_same deferral_edited "$base" "$(fd_sha "$(fd_comment 2 writer "$(fd_marker Other)" "$LATER")")"
fd_same deferral_with_blank_lines_after "$base" "$(fd_sha "$(fd_comment 2 broken "$M"$'\r\n \n')")"
fd_same deferral_with_text "$base" "$(fd_sha "$(fd_comment 2 writer "$M"$'\nWhy')")"
fd_same deferral_text_edited "$base" "$(fd_sha "$(fd_comment 2 writer "$M"$'\nWhy not' "$LATER")")"
fd_same deferral_for_an_earlier_head "$base" \
  "$(fd_sha "$(fd_comment 2 writer "$(fd_marker x bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb)")")"
fd_check reviewer_still_sees_the_deferral "$M" "$(fd_sha "$(fd_comment 2 writer "$M")" >/dev/null; jq -r '.review_comments[] | select(.id == 2) | .body' "$FD_DIR/context")"
# E3, E22: an ordinary comment until the marker is well formed.
for name in malformed blank_line bot by_mismatch; do
  login=writer type=User
  case "$name" in
    malformed) first="$(fd_marker x "$FD_HEAD" 123)" ;;
    blank_line) first=$'\n'"$M" ;;
    bot) first="$M" type=Bot ;;
    by_mismatch) first="${M/\"reason\"/\"by\":\"someone\",\"reason\"}" ;;
  esac
  posted="$(fd_sha "$(fd_comment 2 "$login" "$first"$'\nFeedback' "$LATER" "$type")")"
  fd_differs "${name}_is_evidence" "$base" "$posted"
  fd_differs "${name}_feedback_edited" "$posted" \
    "$(fd_sha "$(fd_comment 2 "$login" "$first"$'\nChanged' "$LATER" "$type")")"
done
fd_same corrected_typo_restores_the_fingerprint "$base" "$(fd_sha "$(fd_comment 2 writer "$M"$'\nFeedback' "$LATER")")"
# E23: the text behind a marker from someone without write access is evidence.
for login in reader outsider; do
  posted="$(fd_sha "$(fd_comment 2 "$login" "$M"$'\nFeedback')")"
  fd_differs "${login}_text_is_evidence" "$base" "$posted"
  fd_check "${login}_stored_text" 'Feedback deferral-text' "$(jq -r '.comments[] | select(.id == 2) | .body + " " + .updated_at' "$FD_DIR/context")"
  fd_check "${login}_second_snapshot_is_stable" "$posted" \
    "$(python3 "$SCRIPT_DIR/../review-evidence-context.py" snapshot --input "$FD_DIR/context" | jq -r .snapshot_sha256)"
  fd_same "${login}_marker_line_edited" "$posted" \
    "$(fd_sha "$(fd_comment 2 "$login" "$(fd_marker Other)"$'\nFeedback' "$LATER")")"
  fd_differs "${login}_text_edited" "$posted" "$(fd_sha "$(fd_comment 2 "$login" "$M"$'\nChanged')")"
done
fd_same unreadable_permission_makes_evidence_unavailable unavailable \
  "$(fd_sha "$(fd_comment 2 broken "$M"$'\nFeedback')")"
[ "$fd_failed" -eq 0 ]
