#!/usr/bin/env bash
# covers: template/design-scaffold/design/mockups/shared/viewer.js
# covers: template/design-scaffold/design/mockups/shared/viewer.css
# covers: template/design-scaffold/design/mockups/example-app/index.html
# covers: template/design-scaffold/design/mockups/example-app/mockup-manifest.js
# covers: template/design-scaffold/design/mockups/example-app/exports/overview.svg
# covers: scripts/development-workflow/tests/fixtures/mockup-viewer/**
# duration: 60
#
# test-mockup-viewer.sh — opens the design scaffold's example mockup in headless
# Chrome and checks the viewer and shell contract (#2207).
#
# Spec: docs/specs/developments/20261127063857_2207-mockup-viewer-shell/
# Contract: "Viewer and shell" in
# docs/workflow/development-workflow/mockup-framework.md
#
# Outcomes:
#   NOT APPLICABLE  the repository has no design scaffold (exit 0)
#   FAILED          Chrome not found in CI (exit 1), or any failed case (exit 1)
#   SKIPPED         Chrome not found outside CI (exit 0)
#   otherwise       every case passed (exit 0)
#
# Environment:
#   MOCKUP_VIEWER_CHROME  when non-empty, the only Chrome candidate
#   CI, GITHUB_ACTIONS    "true" marks a CI run
#   MOCKUP_VIEWER_PLANT   "title" breaks that case on purpose
#   MOCKUP_VIEWER_CHILD   set by this suite on its own child runs
#
# Needs Bash 3.2 or later, python3 and Chrome. It installs nothing, writes only
# under a temporary directory and uses no network beyond 127.0.0.1.

set -euo pipefail

script_dir="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$script_dir/../../.." && pwd)"
SELF="$script_dir/test-mockup-viewer.sh"
MOCKUPS="$REPO_ROOT/template/design-scaffold/design/mockups"
EXAMPLE="$REPO_ROOT/template/design-scaffold/design/mockups/example-app/index.html"
FIXTURES="$script_dir/fixtures/mockup-viewer"
VERIFY="$REPO_ROOT/scripts/development-workflow/mockup-manifest-verify.sh"

if [ ! -f "$EXAMPLE" ]; then
  echo "NOT APPLICABLE: no design scaffold in this repository"
  exit 0
fi

find_chrome() {
  local name candidate mac="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
  if [ -n "${MOCKUP_VIEWER_CHROME:-}" ]; then
    if [ -f "$MOCKUP_VIEWER_CHROME" ] && [ -x "$MOCKUP_VIEWER_CHROME" ]; then
      printf '%s\n' "$MOCKUP_VIEWER_CHROME"
    fi
    return 0
  fi
  for name in google-chrome google-chrome-stable chromium chromium-browser; do
    if candidate="$(command -v "$name" 2>/dev/null)"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  if [ -x "$mac" ]; then
    printf '%s\n' "$mac"
  fi
  return 0
}

CHROME="$(find_chrome)"
if [ -z "$CHROME" ]; then
  if [ "${CI:-}" = "true" ] || [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    echo "FAILED: Chrome not found"
    exit 1
  fi
  echo "SKIPPED: Chrome not found"
  exit 0
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "FAILED: python3 not found"
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/mockup-viewer.XXXXXX")"
SERVER_PID=""

stop_server() {
  if [ -n "$SERVER_PID" ]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
    SERVER_PID=""
  fi
}

cleanup() {
  stop_server
  rm -rf "$WORK" 2>/dev/null || true
}
trap cleanup EXIT

echo "Chrome: $CHROME"
echo "Version: $("$CHROME" --version 2>/dev/null || echo unknown)"

PASSED=0
FAILED=0
FAILED_NAMES=""

pass() {
  PASSED=$((PASSED + 1))
  echo "ok $1"
}

fail() {
  FAILED=$((FAILED + 1))
  FAILED_NAMES="$FAILED_NAMES $1"
  echo "FAIL $1: $2"
}

file_url() {
  python3 -c 'import pathlib, sys; print(pathlib.Path(sys.argv[1]).as_uri())' "$1"
}

# run_chrome <dump-file> <url> [extra flag...]: dump the page's DOM under a
# 60-second watchdog, with a fresh profile. Chrome's stderr goes to <dump>.err.
run_chrome() {
  local out="$1" url="$2" profile
  shift 2
  profile="$(mktemp -d "$WORK/profile.XXXXXX")"
  python3 - "$out" "$CHROME" "--user-data-dir=$profile" "$url" ${1+"$@"} <<'PY'
import os, signal, subprocess, sys

out, chrome, profile, url, *extra = sys.argv[1:]
flags = ["--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check"]
if os.geteuid() == 0:
    flags.append("--no-sandbox")
argv = [chrome, *flags, profile, "--virtual-time-budget=15000", *extra, "--dump-dom", url]
with open(out, "wb") as dom, open(out + ".err", "wb") as err:
    process = subprocess.Popen(argv, stdout=dom, stderr=err, start_new_session=True)
    try:
        status = process.wait(timeout=60)
    except subprocess.TimeoutExpired:
        err.write(b"\nwatchdog: Chrome did not finish within 60 seconds\n")
        status = 124
    finally:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
raise SystemExit(status)
PY
}

chrome_error() {
  local text=""
  if [ -f "$1.err" ]; then
    text="$(tail -n 3 "$1.err" | tr '\n' ' ')"
  fi
  printf '%s' "${text:-no output from Chrome}"
}

# check_open <dump> <screen> <state> <hash> <title>: assert a plain DOM dump of
# the example. Prints the problems; prints nothing when it matches.
check_open() {
  python3 - "$@" <<'PY'
import sys
from html.parser import HTMLParser

path, screen, state, canonical, title = sys.argv[1:]

class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.body, self.nodes, self.title, self.in_title = {}, {}, "", False
    def handle_starttag(self, tag, attrs):
        values = {key: value or "" for key, value in attrs}
        if tag == "body":
            self.body = values
        if tag == "title" and not self.title:
            self.in_title = True
        if "id" in values:
            self.nodes[values["id"]] = values
    def handle_endtag(self, tag):
        if tag == "title":
            self.in_title = False
    def handle_data(self, data):
        if self.in_title:
            self.title += data

page = Page()
with open(path, encoding="utf-8", errors="replace") as handle:
    page.feed(handle.read())
problems = []
wanted = {"screen": screen, "state": state, "viewport": "", "chrome": "on", "hash": canonical, "ready": "1"}
for name, value in wanted.items():
    seen = page.body.get("data-mockup-" + name)
    if seen != value:
        problems.append(f"{name}: saw {seen!r}, expected {value!r}")
for node in ("open-nav-drawer", "open-meta-drawer", "mockup-viewports"):
    if node not in page.nodes:
        problems.append(f"{node} is missing")
    elif "hidden" in page.nodes[node]:
        problems.append(f"{node} is hidden")
if page.title != title:
    problems.append(f"title: saw {page.title!r}, expected {title!r}")
print("; ".join(problems))
PY
}

# open_case <name> <base url>: the default screen and a screen-and-state
# address, with no browser flag.
open_case() {
  local name="$1" base="$2" dump="$WORK/$1" problems="" seen
  if ! run_chrome "$dump.default" "$base"; then
    fail "$name" "$(chrome_error "$dump.default")"
    return 0
  fi
  if ! run_chrome "$dump.state" "$base#screen=sign-in&state=invalid"; then
    fail "$name" "$(chrome_error "$dump.state")"
    return 0
  fi
  if ! seen="$(check_open "$dump.default" home "" "#screen=home" "Home")"; then
    seen="the default page could not be checked"
  fi
  [ -n "$seen" ] && problems="default: $seen. "
  if ! seen="$(check_open "$dump.state" sign-in invalid "#screen=sign-in&state=invalid" "Sign in: validation error")"; then
    seen="the state page could not be checked"
  fi
  [ -n "$seen" ] && problems="${problems}state: $seen"
  if [ -z "$problems" ]; then
    pass "$name"
  else
    fail "$name" "$problems"
  fi
}

# ── T-files and T-verify ─────────────────────────────────────────────────────

files_case() {
  local missing="" path
  for path in \
    "$REPO_ROOT/template/design-scaffold/design/mockups/shared/viewer.js" \
    "$REPO_ROOT/template/design-scaffold/design/mockups/shared/viewer.css" \
    "$REPO_ROOT/template/design-scaffold/design/mockups/example-app/index.html" \
    "$REPO_ROOT/template/design-scaffold/design/mockups/example-app/mockup-manifest.js" \
    "$REPO_ROOT/template/design-scaffold/design/mockups/example-app/exports/overview.svg"; do
    [ -f "$path" ] || missing="$missing missing:${path#"$REPO_ROOT/"}"
  done
  for path in "$MOCKUPS/shared/.gitkeep" "$MOCKUPS/example-app/.gitkeep"; do
    [ ! -e "$path" ] || missing="$missing still-present:${path#"$REPO_ROOT/"}"
  done
  if [ -z "$missing" ]; then pass files; else fail files "$missing"; fi
}

verify_case() {
  local out status=0
  out="$(bash "$VERIFY" manifest "$MOCKUPS/example-app/mockup-manifest.js" --repo-root "$REPO_ROOT" 2>&1)" || status=$?
  if [ "$status" -eq 0 ] && grep -qx 'MANIFEST_RESULT=conforms' <<<"$out"; then
    pass verify
  else
    fail verify "exit $status: $(tr '\n' ' ' <<<"$out")"
  fi
}

# ── Harness groups ───────────────────────────────────────────────────────────

# harness_group <group> <case...>: one Chrome run; each case must report.
harness_group() {
  local group="$1" url dump results line name query
  shift
  query="case=$group"
  if [ "${MOCKUP_VIEWER_PLANT:-}" = "title" ]; then
    query="$query&plant=title"
  fi
  dump="$WORK/harness.$group"
  url="$(file_url "$FIXTURES/harness.html")?$query"
  if ! run_chrome "$dump" "$url" --allow-file-access-from-files; then
    for name in "$@"; do fail "$name" "$(chrome_error "$dump")"; done
    return 0
  fi
  results="$(python3 - "$dump" <<'PY'
import html, re, sys

with open(sys.argv[1], encoding="utf-8", errors="replace") as handle:
    found = re.search(r'<pre id="results">(.*?)</pre>', handle.read(), re.S)
print(html.unescape(found.group(1)) if found else "")
PY
)"
  for name in "$@"; do
    if grep -qxF "PASS $name" <<<"$results"; then
      pass "$name"
      continue
    fi
    line="$(awk -v prefix="FAIL $name: " 'index($0, prefix) == 1 { print substr($0, length(prefix) + 1); exit }' <<<"$results")"
    if [ -z "$line" ]; then
      line="the harness reported no result; $(chrome_error "$dump")"
    fi
    fail "$name" "$line"
  done
}

# ── T-http ───────────────────────────────────────────────────────────────────

start_server() {
  local port tries
  port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  case "$port" in
    ''|*[!0-9]*) return 1 ;;
  esac
  (cd "$MOCKUPS" && exec python3 -m http.server "$port" --bind 127.0.0.1) >/dev/null 2>&1 &
  SERVER_PID=$!
  HTTP_URL="http://127.0.0.1:$port/example-app/"
  for ((tries = 0; tries < 100; tries++)); do
    kill -0 "$SERVER_PID" 2>/dev/null || break
    if python3 - "$HTTP_URL" >/dev/null 2>&1 <<'PY'
import sys, urllib.request

opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
raise SystemExit(0 if opener.open(sys.argv[1], timeout=1).status == 200 else 1)
PY
    then
      return 0
    fi
    sleep 0.1
  done
  stop_server
  return 1
}

http_case() {
  if ! start_server && ! start_server; then
    fail http "server did not start"
    return 0
  fi
  open_case http "$HTTP_URL"
  stop_server
}

# ── T-outcomes ───────────────────────────────────────────────────────────────

# expect_child <label> <status> <text> <command...>
expect_child() {
  local label="$1" wanted="$2" text="$3" out status=0
  shift 3
  out="$("$@" 2>&1)" || status=$?
  if [ "$status" -eq "$wanted" ] && grep -qF -- "$text" <<<"$out"; then
    return 0
  fi
  OUTCOME_PROBLEMS="$OUTCOME_PROBLEMS [$label: exit $status, expected $wanted with '$text'; saw: $(tail -n 4 <<<"$out" | tr '\n' ' ')]"
}

outcomes_case() {
  local minimal="$WORK/minimal"
  OUTCOME_PROBLEMS=""
  expect_child "no Chrome, CI" 1 "FAILED: Chrome not found" \
    env MOCKUP_VIEWER_CHILD=1 MOCKUP_VIEWER_CHROME=/nonexistent CI=true bash "$SELF"
  expect_child "no Chrome, GitHub Actions" 1 "FAILED: Chrome not found" \
    env -u CI MOCKUP_VIEWER_CHILD=1 MOCKUP_VIEWER_CHROME=/nonexistent GITHUB_ACTIONS=true bash "$SELF"
  expect_child "no Chrome, not CI" 0 "SKIPPED: Chrome not found" \
    env -u CI -u GITHUB_ACTIONS MOCKUP_VIEWER_CHILD=1 MOCKUP_VIEWER_CHROME=/nonexistent bash "$SELF"
  # A root holding only the suite and its fixtures, as a synced consumer does.
  mkdir -p "$minimal/scripts/development-workflow/tests/fixtures"
  cp "$SELF" "$minimal/scripts/development-workflow/tests/"
  cp -R "$FIXTURES" "$minimal/scripts/development-workflow/tests/fixtures/"
  expect_child "no scaffold" 0 "NOT APPLICABLE: no design scaffold in this repository" \
    env MOCKUP_VIEWER_CHILD=1 CI=true bash "$minimal/scripts/development-workflow/tests/test-mockup-viewer.sh"
  expect_child "planted failure" 1 "FAIL title: " \
    env MOCKUP_VIEWER_CHILD=1 MOCKUP_VIEWER_CHROME="$CHROME" MOCKUP_VIEWER_PLANT=title bash "$SELF"
  if [ -z "$OUTCOME_PROBLEMS" ]; then
    pass outcomes
  else
    fail outcomes "$OUTCOME_PROBLEMS"
  fi
}

# ── Run ──────────────────────────────────────────────────────────────────────

files_case
verify_case
open_case open "$(file_url "$EXAMPLE")"
harness_group resolve resolve operations
harness_group address address
harness_group title title
harness_group select select
harness_group race race
harness_group history history
harness_group early early
harness_group drawers drawers
harness_group a11y a11y canvas-focus
harness_group inspector headers rows
harness_group nav nav
harness_group screens states image
harness_group messages no-manifest missing-content
harness_group timeout frame-timeout
harness_group viewport viewport
harness_group chrome-off chrome-off
harness_group chrome-off-nav chrome-off-nav
http_case
if [ -z "${MOCKUP_VIEWER_CHILD:-}" ]; then
  outcomes_case
fi

echo "PASS: $PASSED"
echo "FAIL: $FAILED"
if [ "$FAILED" -gt 0 ]; then
  echo "Failed cases:$FAILED_NAMES"
  exit 1
fi
