#!/usr/bin/env bash
# hermetic-review-origin.sh — shared fixture helpers for the local reviewer
# suites (#2169).
#
# A consumer may harden the Codex/Claude review presets so they fail closed
# unless `origin` is reachable and a review doctrine file is present. The
# bundled presets need neither, so fixtures that only matched them broke on
# such a consumer. These helpers give every fixture both preconditions without
# network access or a real GitHub:
#
#   hermetic_doctrine_write <fixture-dir>
#       Writes a minimal review doctrine file. Call it before the base commit.
#   hermetic_origin_prepare <fixture-dir> <scratch-dir>
#       Serves the fixture's `origin` (kept as git@github.com:owner/repo.git, so
#       the owner/repo slug still matches) from a throwaway local bare repo
#       through a stand-in `core.sshCommand`. Call it after the base commit
#       exists and `refs/remotes/origin/<base>` points at it.

hermetic_doctrine_write() {
  local dir="$1"
  mkdir -p "$dir/docs/workflow/development-workflow"
  printf '# Review Doctrine\n\n### Fixture pattern\n\n**Shape**: fixture.\n\n**Example**: fixture.\n\n**Detect**: fixture.\n' \
    > "$dir/docs/workflow/development-workflow/review-doctrine.md"
}

hermetic_origin_prepare() {
  local dir="$1" scratch="$2" bare ssh_stub base_ref="${3:-develop}"
  bare="$(mktemp -d "$scratch/origin-bare.XXXXXX")"
  git init -q --bare "$bare"
  # Seed the throwaway bare repo (never a real remote) with the base commit.
  git -C "$dir" push -q "$bare" "refs/remotes/origin/${base_ref}:refs/heads/${base_ref}"
  git -C "$bare" symbolic-ref HEAD "refs/heads/${base_ref}"
  ssh_stub="$scratch/hermetic-ssh.sh"
  if [ ! -f "$ssh_stub" ]; then
    cat > "$ssh_stub" <<'STUB'
#!/bin/sh
# usage: hermetic-ssh.sh <bare-repo> <host> <remote command>
# Ignores the host and the repository path the URL names; runs the requested
# git service against the local bare repository.
bare="$1"; shift
# Skip ssh options git adds (for example `-o SendEnv=GIT_PROTOCOL`), then the host.
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o|-p|-i|-l|-F) shift 2 ;;
    -*) shift ;;
    *) break ;;
  esac
done
shift
service="${1%% *}"
case "$service" in
  git-upload-pack|git-receive-pack) exec "$service" "$bare" ;;
  *) echo "hermetic ssh: refused: $service" >&2; exit 127 ;;
esac
STUB
    chmod +x "$ssh_stub"
  fi
  git -C "$dir" config core.sshCommand "$ssh_stub $bare"
}
