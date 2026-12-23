#!/usr/bin/env bash
# covers: scripts/development-workflow/model-used-section.py
# covers: scripts/development-workflow/tests/lib/model-used-gh-stub.py
#
# test-model-used-section.sh - Model Used section helper coverage (#2111).
#
# render validation, add on a body file (created / appended / unchanged /
# unreadable refusal), read classification, every parser edge case in the
# plan's parser-risk addendum, and every `add --pr` outcome against a stub
# `gh` (tests/lib/model-used-gh-stub.py) that simulates the PR body, its edit
# history and concurrent writers. No real GitHub call is made.

set -euo pipefail

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(CDPATH='' cd -- "$SCRIPT_DIR/../../.." && pwd)"

exec python3 -I -B - "$REPO_ROOT" <<'PYTEST'
import atexit
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

REPO_ROOT = Path(sys.argv[1])
HELPER_SRC = REPO_ROOT / "scripts/development-workflow/model-used-section.py"
STUB_SRC = REPO_ROOT / "scripts/development-workflow/tests/lib/model-used-gh-stub.py"
TMP = Path(tempfile.mkdtemp(prefix="test-model-used-"))
# Remove the scratch tree on every exit, including an uncaught exception.
atexit.register(shutil.rmtree, TMP, True)
PASS = 0
FAIL = 0

# The helper finds pr-ownership-guard.sh beside itself, so the suite runs a copy
# next to a stub guard that logs its arguments and exits with GUARD_EXIT.
BIN = TMP / "helper"
BIN.mkdir()
HELPER = BIN / "model-used-section.py"
shutil.copy(HELPER_SRC, HELPER)
GUARD_LOG = TMP / "guard.log"
(BIN / "pr-ownership-guard.sh").write_text(
    '#!/usr/bin/env bash\nprintf "%s\\n" "$*" >> "$GUARD_LOG"\nexit "${GUARD_EXIT:-0}"\n'
)
MOCK = TMP / "mock-bin"
MOCK.mkdir()
(MOCK / "gh").write_text(f'#!/usr/bin/env bash\nexec python3 -I -B "{STUB_SRC}" "$@"\n')
(MOCK / "gh").chmod(0o755)
HELPER_TMP = TMP / "helper-tmp"
HELPER_TMP.mkdir()


def check(name, condition, detail=""):
    global PASS, FAIL
    if condition:
        PASS += 1
        print(f"PASS {name}")
    else:
        FAIL += 1
        print(f"FAIL {name} {detail}")


def run(args, stdin=None, env=None):
    full_env = {"PATH": f"{MOCK}:{os.environ['PATH']}", "TMPDIR": str(HELPER_TMP),
                "GUARD_LOG": str(GUARD_LOG), "HOME": os.environ.get("HOME", str(TMP))}
    full_env.update(env or {})
    proc = subprocess.run(["python3", "-I", "-B", str(HELPER), *args], input=stdin,
                          capture_output=True, text=True, encoding="utf-8", env=full_env)
    return proc


def kv(stderr):
    out = {}
    for line in stderr.splitlines():
        if line.startswith("MODEL_USED_") and "=" in line:
            key, _, value = line.partition("=")
            out[key] = value
    return out


def body_file(text):
    path = TMP / f"body-{time.time_ns()}.md"
    path.write_text(text)
    return str(path)


A = ["--stage", "Implementation", "--runner", "Claude Code", "--how-known", "reported",
     "--model", "claude-opus-5-5"]
B = ["--stage", "Review fix", "--runner", "Codex", "--how-known", "unknown",
     "--reason", "only a tier is configured"]
ROW_A = "| Implementation | Claude Code | `claude-opus-5-5` | not reported | Reported by runner |"
ROW_B = "| Review fix | Codex | Unknown (only a tier is configured) | not reported | Unknown |"
TABLE = "| Stage | Runner | Model | Effort | How known |\n| --- | --- | --- | --- | --- |\n"
SEC_A = "## Model Used\n\n" + TABLE + ROW_A + "\n"
SEC_B = "## Model Used\n\n" + TABLE + ROW_B + "\n"
F = "## Summary\n\nIntro paragraph.\n"


def read_text(text):
    proc = run(["read", "--body-file", body_file(text)])
    return json.loads(proc.stdout) if proc.returncode == 0 else {"exit": proc.returncode}


def ids(text):
    data = read_text(text)
    return sorted((e["stage"], e["runner"], e["model"] or "Unknown") for e in data.get("entries", []))


# ---------------------------------------------------------------- render (AC3)
proc = run(["render", *A])
check("render reported", proc.returncode == 0 and proc.stdout == SEC_A, repr(proc.stdout))
proc = run(["render", "--stage", "CI fix", "--runner", "Cursor", "--how-known", "configured",
            "--model", "claude-opus-5-5-high", "--effort", "high"])
check("render configured with effort", proc.returncode == 0 and
      "| CI fix | Cursor | `claude-opus-5-5-high` | high | Configured |" in proc.stdout)
proc = run(["render", *B])
check("render unknown", proc.returncode == 0 and proc.stdout == SEC_B, repr(proc.stdout))
for name, args in [
    ("unknown refuses --model", ["--stage", "S", "--runner", "R", "--how-known", "unknown", "--model", "m", "--reason", "x"]),
    ("unknown requires --reason", ["--stage", "S", "--runner", "R", "--how-known", "unknown"]),
    ("reported requires --model", ["--stage", "S", "--runner", "R", "--how-known", "reported"]),
    ("reported refuses --reason", [*A, "--reason", "x"]),
    ("bad how-known value", ["--stage", "S", "--runner", "R", "--how-known", "guessed", "--model", "m"]),
    ("empty stage", ["--stage", "", "--runner", "R", "--how-known", "reported", "--model", "m"]),
    ("pipe in runner", ["--stage", "S", "--runner", "a|b", "--how-known", "reported", "--model", "m"]),
    ("backtick in model", ["--stage", "S", "--runner", "R", "--how-known", "reported", "--model", "m`x"]),
    ("line break in effort", [*A, "--effort", "hi\ngh"]),
    ("unknown option", [*A, "--colour", "x"]),
]:
    proc = run(["render", *args])
    check(f"render refuses: {name}", proc.returncode == 2 and proc.stdout == "", f"rc={proc.returncode}")

# ---------------------------------------------------------- add --body-file (AC4)
proc = run(["add", "--body-file", body_file(F), *A])
check("add created", proc.returncode == 0 and kv(proc.stderr).get("MODEL_USED_RESULT") == "created"
      and proc.stdout == F + "\n" + SEC_A, repr(proc.stdout))
proc = run(["add", "--body-file", body_file(""), *A])
check("add created on empty body", proc.returncode == 0 and proc.stdout == SEC_A)
trailer = "\nSelf-review log: ok\n"
proc = run(["add", "--body-file", body_file(F + "\n" + SEC_A + trailer), *B])
check("add appended keeps text after the table",
      kv(proc.stderr).get("MODEL_USED_RESULT") == "appended"
      and proc.stdout == F + "\n" + SEC_A + ROW_B + "\n" + trailer, repr(proc.stdout))
proc = run(["add", "--body-file", body_file(F + "\n" + SEC_A), *A])
check("add unchanged on same identity", kv(proc.stderr).get("MODEL_USED_RESULT") == "unchanged"
      and proc.stdout == F + "\n" + SEC_A)
proc = run(["add", "--body-file", body_file(F + "\n" + SEC_A), *A, "--effort", "high"])
check("identity ignores effort", kv(proc.stderr).get("MODEL_USED_RESULT") == "unchanged")
proc = run(["add", "--body-file", body_file(F + "\n" + SEC_A), "--stage", "implementation", "--runner",
            "claude code", "--how-known", "configured", "--model", "claude-opus-5-5"])
check("identity is case-insensitive for stage and runner and ignores how known",
      kv(proc.stderr).get("MODEL_USED_RESULT") == "unchanged")
proc = run(["add", "--body-file", body_file(F + "\n" + SEC_A), "--stage", "Review fix", "--runner",
            "Claude Code", "--how-known", "reported", "--model", "claude-opus-5-5"])
check("different stage, same model appends", kv(proc.stderr).get("MODEL_USED_RESULT") == "appended")
proc = run(["add", "--body-file", body_file(F + "\n" + SEC_B), "--stage", "Review fix", "--runner",
            "Codex", "--how-known", "unknown", "--reason", "another reason"])
check("two Unknown entries in one stage compare as one model",
      kv(proc.stderr).get("MODEL_USED_RESULT") == "unchanged")
dup = F + "\n" + SEC_A + "\n" + SEC_B
proc = run(["add", "--body-file", body_file(dup), *B])
check("add refuses duplicate heading", proc.returncode == 3 and proc.stdout == ""
      and kv(proc.stderr) == {"MODEL_USED_RESULT": "unreadable", "MODEL_USED_REASON": "duplicate_heading"})
proc = run(["add", "--body-file", body_file(F + "\n## Model Used\n\n" + TABLE + "| a | b |\n"), *A])
check("add refuses bad row", proc.returncode == 3 and proc.stdout == ""
      and kv(proc.stderr).get("MODEL_USED_REASON") == "bad_row")
proc = run(["add", "--body-file", body_file(F), "--stage", "S"])
check("add usage error validates entry first", proc.returncode == 2 and proc.stdout == ""
      and kv(proc.stderr) == {"MODEL_USED_RESULT": "usage", "MODEL_USED_REASON": "bad_option"})
proc = run(["add", "--body-file", body_file(dup), "--stage", "S"])
check("usage error wins over unreadable body", proc.returncode == 2)
crlf = (F + "\n" + SEC_A).replace("\n", "\r\n")
proc = run(["add", "--body-file", body_file(crlf), *B])
check("CRLF body is normalized and output uses LF",
      kv(proc.stderr).get("MODEL_USED_RESULT") == "appended" and "\r" not in proc.stdout)
for name, text, reason in [("backtick fence", F + "\n```bash\necho hi\n", "unclosed_fence"),
                           ("tilde fence", F + "\n~~~\ncode\n``` \n", "unclosed_fence"),
                           ("HTML comment", F + "\n<!-- note\nstill hidden\n", "unclosed_comment")]:
    proc = run(["add", "--body-file", body_file(text), *A])
    check(f"add refuses a body ending in an unclosed {name}", proc.returncode == 3 and proc.stdout == ""
          and kv(proc.stderr) == {"MODEL_USED_RESULT": "unreadable", "MODEL_USED_REASON": reason})
proc = run(["add", "--body-file", body_file(F + "\n<!-- one-line marker -->\n<!--\nblock\n-->\n"), *A])
check("add still creates after closed HTML comments", kv(proc.stderr).get("MODEL_USED_RESULT") == "created")
proc = run(["add", "--body-file", body_file(F + "\n```bash\necho hi\n```\n"), *A])
check("add still creates after a closed fence", kv(proc.stderr).get("MODEL_USED_RESULT") == "created"
      and read_text(proc.stdout)["result"] == "recorded")
proc = run(["add", "--body-file", "-", *A], stdin=F)
check("add reads stdin", kv(proc.stderr).get("MODEL_USED_RESULT") == "created")
proc = run(["add", "--body-file", "-", *A], stdin=F + "Emoji \U0001F916 text.\n")
check("add keeps UTF-8 text from stdin", "\U0001F916" in proc.stdout and proc.returncode == 0)
bad = TMP / "latin1.md"
bad.write_bytes(b"caf\xe9\n")
proc = run(["add", "--body-file", str(bad), *A])
check("non-UTF-8 body file is a usage error", proc.returncode == 2 and proc.stdout == "")
proc = run(["add", "--body-file", body_file(crlf), *A])
check("unchanged output is LF-normalized too", kv(proc.stderr).get("MODEL_USED_RESULT") == "unchanged"
      and "\r" not in proc.stdout)

# ------------------------------------------------------------------ read (AC5)
check("read recorded", read_text(F + "\n" + SEC_A)["result"] == "recorded")
data = read_text(F + "\n" + "## Model Used\n\n" + TABLE + ROW_A + "\n" + ROW_B + "\n")
check("read entries", data["result"] == "recorded" and data["entries"] == [
    {"stage": "Implementation", "runner": "Claude Code", "model": "claude-opus-5-5",
     "effort": "not reported", "howKnown": "reported", "unknownReason": None},
    {"stage": "Review fix", "runner": "Codex", "model": None, "effort": "not reported",
     "howKnown": "unknown", "unknownReason": "only a tier is configured"}], json.dumps(data))
check("read not recorded", read_text(F) == {"result": "not_recorded", "reason": None, "entries": []})
check("read unreadable", read_text(dup)["reason"] == "duplicate_heading")
check("read CRLF", read_text(crlf)["result"] == "recorded")

# ---------------------------------------------- parser-risk addendum, one each
cases = [
    ("trailing spaces on heading", "## Model Used   \n\n" + TABLE + ROW_A, "recorded", None),
    ("level-3 heading is not the section", "### Model Used\n\n" + TABLE + ROW_A, "not_recorded", None),
    ("lower-case heading is not the section", "## Model used\n\n" + TABLE + ROW_A, "not_recorded", None),
    ("heading without space is not the section", "##Model Used\n\n" + TABLE + ROW_A, "not_recorded", None),
    ("section last with no trailing newline", F + "\n## Model Used\n\n" + TABLE + ROW_A, "recorded", None),
    ("heading inside backtick fence is ignored", "```\n## Model Used\n```\n", "not_recorded", None),
    ("heading inside an HTML comment is ignored", "<!--\n## Model Used\n-->\n", "not_recorded", None),
    ("commented-out copy plus the real section", "<!--\n" + SEC_B + "-->\n\n" + SEC_A, "recorded", None),
    ("heading indented up to three spaces is the section", "   ## Model Used\n\n" + TABLE + ROW_A, "recorded", None),
    ("heading indented four spaces is code, not the section", "    ## Model Used\n", "not_recorded", None),
    ("heading inside tilde fence closed by a longer fence is ignored",
     "~~~\n## Model Used\n~~~~~\n", "not_recorded", None),
    ("same table under another heading is ignored", "## Other\n\n" + TABLE + ROW_A, "not_recorded", None),
    ("real heading plus fenced heading", "```\n## Model Used\n```\n\n" + SEC_A, "recorded", None),
    ("two real headings", SEC_A + "\n" + SEC_B, "unreadable", "duplicate_heading"),
    ("prose between heading and table", "## Model Used\n\nNote.\n\n" + TABLE + ROW_A, "unreadable", "unexpected_content"),
    ("level-3 heading between heading and table", "## Model Used\n\n### Sub\n" + TABLE + ROW_A, "unreadable", "unexpected_content"),
    ("paragraph after table ends the section", SEC_A + "Trailing prose.\n", "recorded", None),
    ("level-3 heading after table ends the section", SEC_A + "### Later\n", "recorded", None),
    ("level-2 heading after table ends the section", SEC_A + "## Later\n", "recorded", None),
    ("missing separator", "## Model Used\n\n| Stage | Runner | Model | Effort | How known |\n" + ROW_A, "unreadable", "bad_header"),
    ("wrong header", "## Model Used\n\n| Stage | Runner | Model | How known |\n| --- | --- | --- | --- |\n", "unreadable", "bad_header"),
    ("header and separator alone", "## Model Used\n\n" + TABLE, "unreadable", "empty_table"),
    ("heading alone", "## Model Used\n", "unreadable", "empty_table"),
    ("wrong cell count", "## Model Used\n\n" + TABLE + "| a | b | `m` | e |\n", "unreadable", "bad_row"),
    ("how known outside the three", "## Model Used\n\n" + TABLE + "| a | b | `m` | e | Guessed |\n", "unreadable", "bad_row"),
    ("model cell does not match how known", "## Model Used\n\n" + TABLE + "| a | b | Unknown (x) | e | Configured |\n", "unreadable", "bad_row"),
    ("unknown row with a backticked model", "## Model Used\n\n" + TABLE + "| a | b | `m` | e | Unknown |\n", "unreadable", "bad_row"),
]
for name, text, result, reason in cases:
    data = read_text(text)
    check(f"parser: {name}", data.get("result") == result and data.get("reason") == reason, json.dumps(data))
proc = run(["add", "--body-file", body_file(SEC_A + "Trailing prose.\n"), *B])
check("parser: add inserts after the last data row and keeps prose",
      proc.stdout == SEC_A + ROW_B + "\nTrailing prose.\n", repr(proc.stdout))

# -------------------------------------------------------------- add --pr (D2)
REPO = "o/n"


def state_for(revisions=None, opening=F, **extra):
    state = {"repo": REPO, "opening": opening, "revisions": [], "clock": 0, "seq": 0}
    for index, text in enumerate(revisions or []):
        state["clock"] += 2
        state["seq"] += 1
        state["revisions"].append({"id": f"R{index + 1}", "editedAt": f"2026-12-11T09:00:{index * 2:02d}Z",
                                   "text": text, "author": "seed"})
    state.update(extra)
    return state


def run_pr(state, args=A, tag="A", env=None, extra=None, state_path=None):
    path = state_path or (TMP / f"state-{time.time_ns()}.json")
    if state is not None:
        path.write_text(json.dumps(state))
    GUARD_LOG.write_text("")
    full_env = {"STUB_STATE": str(path), "STUB_TAG": tag}
    full_env.update(env or {})
    proc = run(["add", "--pr", "7", "--expected-branch", "feature/x", *(extra or []), *args], env=full_env)
    final = json.loads(path.read_text())
    return proc, kv(proc.stderr), final


def edits(final, tag="A"):
    return final.get("counters", {}).get(tag, {}).get("edit", 0)


def live_body(final):
    return final["revisions"][-1]["text"] if final["revisions"] else final["opening"]


def ev(kind, n, phase, action, tag="A"):
    return {"tag": tag, "kind": kind, "n": n, "phase": phase, "action": action}


FA = F + "\n" + SEC_A  # F with entry a, as the helper writes it
X = F + "\n" + SEC_B  # another agent's revision: F with entry b
H = F + "\nHuman note.\n"

proc, r, final = run_pr(state_for([F]))
check("pr: clean single write", r == {"MODEL_USED_RESULT": "created"} and proc.returncode == 0
      and edits(final) == 1 and live_body(final) == FA and proc.stdout == "", json.dumps(r))
check("pr: guard ran with resolved repo", "--repo o/n" in GUARD_LOG.read_text())

proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "before", {"inject": X})]))
check("pr: predecessor is another agent's revision -> repair",
      r.get("MODEL_USED_RESULT") == "appended" and edits(final) == 2
      and ids(live_body(final)) == sorted([("Implementation", "Claude Code", "claude-opus-5-5"),
                                           ("Review fix", "Codex", "Unknown")]), json.dumps(r))

proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "before", {"inject": H})]))
check("pr: predecessor is a human edit -> repair keeps the human text",
      r.get("MODEL_USED_RESULT") == "created" and "Human note." in live_body(final)
      and ids(live_body(final)) == [("Implementation", "Claude Code", "claude-opus-5-5")], json.dumps(r))

HELD = F + "\nOther text.\n\n" + SEC_A
proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "before", {"inject": HELD})]))
check("pr: overwritten revision already holds the entry -> restored unchanged, appended",
      r.get("MODEL_USED_RESULT") == "appended" and edits(final) == 2 and live_body(final) == HELD, json.dumps(r))

Y0 = F + "\nNewer edit.\n"
proc, r, final = run_pr(state_for([], opening=F))
check("pr: empty history, first edit adds opening node", r.get("MODEL_USED_RESULT") == "created"
      and len(final["revisions"]) == 2, json.dumps(r))
proc, r, final = run_pr(state_for([], opening=F, first_edit_single=True))
check("pr: empty history, single node, P taken to be the first read",
      r.get("MODEL_USED_RESULT") == "created", json.dumps(r))
proc, r, final = run_pr(state_for([], opening=F, first_edit_single=True,
                                  events=[ev("edit", 1, "after", {"inject": Y0})]))
check("pr: empty history, a newer differing node above the write -> revision_not_found",
      r.get("MODEL_USED_REASON") == "revision_not_found", json.dumps(r))

proc, r, final = run_pr(state_for([F], hide_newest={"A": [1]}))
check("pr: own revision missing on first read, found on re-read",
      r.get("MODEL_USED_RESULT") == "created" and edits(final) == 1, json.dumps(r))
proc, r, final = run_pr(state_for([F], hide_newest={"A": [1, 1]}))
check("pr: own revision missing on both reads",
      r == {"MODEL_USED_RESULT": "conflict", "MODEL_USED_REASON": "revision_not_found"} and proc.returncode == 6, json.dumps(r))

Y = F + "\nLater edit.\n"
proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "before", {"inject": X}),
                                               ev("edit", 2, "before", {"inject": Y})]))
check("pr: repair write overwrote another write -> repair_overwritten (two writes)",
      r == {"MODEL_USED_RESULT": "conflict", "MODEL_USED_REASON": "repair_overwritten"} and edits(final) == 2, json.dumps(r))

proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "after", {"inject": Y})]))
check("pr: overwritten after landing -> repair on the newest revision",
      r.get("MODEL_USED_RESULT") == "created" and edits(final) == 2 and "Later edit." in live_body(final)
      and ids(live_body(final)) == [("Implementation", "Claude Code", "claude-opus-5-5")], json.dumps(r))

proc, r, final = run_pr(state_for([F], null_ids=["Y1"], events=[ev("edit", 1, "after", {"inject": Y, "id": "Y1"})]))
check("pr: null diff on the newest node", r.get("MODEL_USED_REASON") == "revision_not_found", json.dumps(r))

UNREAD = F + "\n" + SEC_A + "\n" + SEC_B
proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "after", {"inject": UNREAD})]))
check("pr: newer node with an unreadable section -> repair_unreadable",
      r.get("MODEL_USED_REASON") == "repair_unreadable" and edits(final) == 1, json.dumps(r))
proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "before", {"inject": X}),
                                               ev("edit", 2, "after", {"inject": UNREAD})]))
check("pr: unreadable newer node after a repair -> repair_overwritten",
      r.get("MODEL_USED_REASON") == "repair_overwritten", json.dumps(r))

proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "after", {"inject": FA + "\nLater.\n"})]))
check("pr: newer node keeps the entry -> success, no repair",
      r.get("MODEL_USED_RESULT") == "created" and edits(final) == 1, json.dumps(r))

proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "before", {"inject": X}),
                                               ev("edit", 2, "after", {"inject": X + "\nDropped.\n"})]))
check("pr: repair dropped by a newer node -> repair_overwritten",
      r.get("MODEL_USED_REASON") == "repair_overwritten" and edits(final) == 2, json.dumps(r))

proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "before", {"inject": X}),
                                               ev("edit", 1, "after", {"inject": Y})]))
check("pr: overwrote P and was followed by newer writes -> concurrent_writes",
      r.get("MODEL_USED_REASON") == "concurrent_writes" and edits(final) == 1, json.dumps(r))

proc, r, final = run_pr(state_for([f"{F}rev {i}\n" for i in range(29)] + [F]))
check("pr: history longer than 21 revisions", r.get("MODEL_USED_RESULT") == "created", json.dumps(r))

proc, r, final = run_pr(state_for([F], truncate_page=1, force_has_next=True))
check("pr: no older node on page, more pages -> history_truncated",
      r.get("MODEL_USED_REASON") == "history_truncated", json.dumps(r))
proc, r, final = run_pr(state_for([F], truncate_page=1, force_has_next=False))
check("pr: no older node, no more pages, history was not empty -> revision_not_found",
      r.get("MODEL_USED_REASON") == "revision_not_found", json.dumps(r))

BROKEN = F + "\n## Model Used\n\nbroken\n"
proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "before", {"inject": BROKEN})]))
check("pr: overwritten human revision with a broken table -> repair_unreadable, one write",
      r.get("MODEL_USED_REASON") == "repair_unreadable" and edits(final) == 1, json.dumps(r))
proc, r, final = run_pr(state_for([X], events=[ev("edit", 1, "before", {"inject": F})]))
check("pr: overwritten human revision with the section deleted -> created",
      r.get("MODEL_USED_RESULT") == "created" and edits(final) == 2, json.dumps(r))

proc, r, final = run_pr(state_for([FA, F], hide_newest={"A": [1]}))
check("pr: older identical node below the head is never matched",
      r.get("MODEL_USED_RESULT") == "created" and edits(final) == 1, json.dumps(r))

proc, r, final = run_pr(state_for([F], swap_first_two=True))
check("pr: nodes out of editedAt order -> history_unordered",
      r.get("MODEL_USED_REASON") == "history_unordered", json.dumps(r))
proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "after", {"inject": Y, "same_second": True})]))
check("pr: two writers in the same second -> history_unordered",
      r.get("MODEL_USED_REASON") == "history_unordered", json.dumps(r))

proc, r, final = run_pr(state_for([F], view_overrides={"A": [None, "different", "different"]}))
check("pr: live body differs from the newest node twice -> history_stale",
      r.get("MODEL_USED_REASON") == "history_stale", json.dumps(r))
proc, r, final = run_pr(state_for([F], view_overrides={"A": [None, "different", None]}))
check("pr: live body matches on the re-read", r.get("MODEL_USED_RESULT") == "created", json.dumps(r))

proc, r, final = run_pr(state_for([F], patch_tags=["A"]))
check("pr: diff served as a patch -> revision_not_found",
      r.get("MODEL_USED_REASON") == "revision_not_found", json.dumps(r))

proc, r, final = run_pr(state_for([F], null_ids=["R1"], events=[ev("edit", 1, "before", {"inject": FA})]))
check("pr: null diff on the P candidate behind an identical node -> revision_not_found",
      r.get("MODEL_USED_REASON") == "revision_not_found", json.dumps(r))

proc, r, final = run_pr(state_for([F], hide_newest={"A": [0, 1]},
                                  events=[ev("edit", 1, "before", {"inject": HELD})]))
check("pr: repair equal to R, repair node late -> moved floor, re-read, success",
      r.get("MODEL_USED_RESULT") == "appended" and edits(final) == 2, json.dumps(r))

proc, r, final = run_pr(state_for([F]))
calls = [c for c in final["calls"] if c["kind"] in ("head", "page", "view", "edit")]
check("pr: no --repo resolves the repository once and uses it everywhere",
      any(c["kind"] == "repo_view" for c in final["calls"])
      and all(("-F" in c["argv"] and "owner=o" in c["argv"] and "name=n" in c["argv"]) or
              ("--repo" in c["argv"] and c["argv"][c["argv"].index("--repo") + 1] == "o/n") for c in calls)
      and "--repo o/n" in GUARD_LOG.read_text())
proc, r, final = run_pr(state_for([F]), extra=["--repo", "p/q"])
calls = [c for c in final["calls"] if c["kind"] in ("head", "page", "view", "edit")]
check("pr: --repo given targets that repository everywhere",
      not any(c["kind"] == "repo_view" for c in final["calls"])
      and all(("owner=p" in c["argv"] and "name=q" in c["argv"]) or
              ("--repo" in c["argv"] and c["argv"][c["argv"].index("--repo") + 1] == "p/q") for c in calls)
      and "--repo p/q" in GUARD_LOG.read_text())

proc, r, final = run_pr(state_for([F + "\n```\nopen\n"]))
check("pr: unclosed fence in the live body -> exit 3, no write",
      proc.returncode == 3 and r.get("MODEL_USED_REASON") == "unclosed_fence" and edits(final) == 0)
proc, r, final = run_pr(state_for([FA]))
check("pr: re-adding an existing entry -> unchanged, no write, no guard",
      r == {"MODEL_USED_RESULT": "unchanged"} and edits(final) == 0 and GUARD_LOG.read_text() == "")
proc, r, final = run_pr(state_for([dup]))
check("pr: unreadable live body -> exit 3, no write",
      proc.returncode == 3 and r.get("MODEL_USED_REASON") == "duplicate_heading" and edits(final) == 0)
proc, r, final = run_pr(state_for([F]), args=["--stage", "S"])
check("pr: usage error -> exit 2, no gh call", proc.returncode == 2 and not final.get("calls"))
proc = run(["add", "--pr", "7", *A], env={"STUB_STATE": str(TMP / "unused.json")})
check("pr: --pr without --expected-branch is a usage error", proc.returncode == 2)

proc, r, final = run_pr(state_for([F]), env={"GUARD_EXIT": "1"})
check("pr: ownership refused -> exit 5, no write",
      proc.returncode == 5 and r == {"MODEL_USED_RESULT": "ownership_refused", "MODEL_USED_REASON": "not_owned"}
      and edits(final) == 0)
proc, r, final = run_pr(state_for([F], fail_kinds=["edit"]))
check("pr: gh failure -> exit 4", proc.returncode == 4
      and r == {"MODEL_USED_RESULT": "gh_failed", "MODEL_USED_REASON": "gh_error"})
proc, r, final = run_pr(state_for([F], fail_kinds=["view"]))
check("pr: gh failure before any write -> exit 4, no write", proc.returncode == 4 and edits(final) == 0)
proc, r, final = run_pr(state_for([F]), env={"GUARD_EXIT": "2"})
check("pr: guard usage error -> exit 4 guard_usage, no write", proc.returncode == 4
      and r.get("MODEL_USED_REASON") == "guard_usage" and edits(final) == 0)
proc, r, final = run_pr(state_for([F]), env={"GUARD_EXIT": "3"})
check("pr: other guard exit -> gh_failed gh_error", proc.returncode == 4 and r.get("MODEL_USED_REASON") == "gh_error")

for label, state in [("success", state_for([F])),
                     ("conflict", state_for([F], hide_newest={"A": [1, 1]})),
                     ("gh_failed", state_for([F], fail_kinds=["edit"]))]:
    run_pr(state)
    check(f"pr: no temporary file remains after {label}", not any(HELPER_TMP.iterdir()))

# ------------------------------------------------- two real concurrent writers


def run_pair(state, events, args_a=A, args_b=B):
    path = TMP / f"pair-{time.time_ns()}.json"
    state["events"] = events
    path.write_text(json.dumps(state))
    procs = {}
    for tag, args in (("A", args_a), ("B", args_b)):
        env = {"PATH": f"{MOCK}:{os.environ['PATH']}", "TMPDIR": str(HELPER_TMP), "GUARD_LOG": str(GUARD_LOG),
               "HOME": os.environ.get("HOME", str(TMP)), "STUB_STATE": str(path), "STUB_TAG": tag}
        procs[tag] = subprocess.Popen(["python3", "-I", "-B", str(HELPER), "add", "--pr", "7",
                                       "--expected-branch", "feature/x", *args],
                                      env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                                      encoding="utf-8")
    results = {}
    try:
        for tag, p in procs.items():
            out, err = p.communicate(timeout=60)
            results[tag] = (p.returncode, kv(err))
    except subprocess.TimeoutExpired:
        for p in procs.values():
            p.kill()
            p.wait()
        raise
    return results, json.loads(path.read_text())


def flag(name):
    return str(TMP / f"flag-{name}-{time.time_ns()}")


both = sorted([("Implementation", "Claude Code", "claude-opus-5-5"), ("Review fix", "Codex", "Unknown")])

# Order 1: A writes and checks, then B (which read F before A wrote) writes and checks.
b_read, a_done = flag("b-read"), flag("a-done")
res, final = run_pair(state_for([F]), [
    ev("view", 1, "after", {"touch": b_read}, tag="B"),
    ev("edit", 1, "before", {"wait": b_read}, tag="A"),
    ev("view", 2, "after", {"touch": a_done}, tag="A"),
    ev("edit", 1, "before", {"wait": a_done}, tag="B"),
])
check("pair order 1: A created, B repairs on A's revision and appends, both entries present",
      res["A"][1].get("MODEL_USED_RESULT") == "created" and res["B"][1].get("MODEL_USED_RESULT") == "appended"
      and ids(live_body(final)) == both, json.dumps(res))

# Order 2: A writes, B writes, A checks (repairs), B checks, A re-checks.
b_read, a_e1, b_e1, a_e2, b_chk = (flag(n) for n in ("b-read", "a-e1", "b-e1", "a-e2", "b-chk"))
res, final = run_pair(state_for([F]), [
    ev("view", 1, "after", {"touch": b_read}, tag="B"),
    ev("edit", 1, "before", {"wait": b_read}, tag="A"),
    ev("edit", 1, "after", {"touch": a_e1}, tag="A"),
    ev("edit", 1, "before", {"wait": a_e1}, tag="B"),
    ev("edit", 1, "after", {"touch": b_e1}, tag="B"),
    ev("page", 1, "before", {"wait": b_e1}, tag="A"),
    ev("edit", 2, "after", {"touch": a_e2}, tag="A"),
    ev("page", 1, "before", {"wait": a_e2}, tag="B"),
    ev("view", 2, "after", {"touch": b_chk}, tag="B"),
    ev("page", 2, "before", {"wait": b_chk}, tag="A"),
])
check("pair order 2: A repairs and succeeds, B reports concurrent_writes, both entries present",
      res["A"][1].get("MODEL_USED_RESULT") == "appended"
      and res["B"][1] == {"MODEL_USED_RESULT": "conflict", "MODEL_USED_REASON": "concurrent_writes"}
      and ids(live_body(final)) == both, json.dumps(res))

# Identical text: A and B add the same entry from the same base. Each writer
# edits only after both have read F; one that read later would find the entry and
# report "unchanged". Orders 1 and 2 need no second barrier: B's first edit
# already waits for A's first edit, which follows A's read. In the delayed runs
# one writer's first read is held until the other has reached its first edit.
for label, late, early in [("", None, None), (", A's first read delayed", "A", "B"),
                           (", B's first read delayed", "B", "A")]:
    a_read, b_read, b_e1, at_edit = (flag(n) for n in ("a-read", "b-read", "b-e1", "at-edit"))
    events = [
        ev("view", 1, "after", {"touch": a_read}, tag="A"),
        ev("view", 1, "after", {"touch": b_read}, tag="B"),
        ev("edit", 1, "before", {"wait": b_read}, tag="A"),
        ev("edit", 1, "before", {"wait": a_read}, tag="B"),
        ev("edit", 1, "after", {"touch": b_e1}, tag="B"),
        ev("page", 1, "before", {"wait": b_e1}, tag="A"),
    ]
    if late:
        events += [ev("edit", 1, "before", {"touch": at_edit}, tag=early),
                   ev("view", 1, "before", {"wait": at_edit}, tag=late)]
    res, final = run_pair(state_for([F]), events, args_b=A)
    check(f"pair identical text{label}: both report success with no repair",
          res["A"][1].get("MODEL_USED_RESULT") == "created" and res["B"][1].get("MODEL_USED_RESULT") == "created"
          and final["counters"]["A"]["edit"] == 1 and final["counters"]["B"]["edit"] == 1, json.dumps(res))

# Three writers: A's repair is overwritten by C (simulated) -> A reports it.
proc, r, final = run_pr(state_for([F], events=[ev("edit", 1, "before", {"inject": X}),
                                               ev("edit", 2, "before", {"inject": X + "\nC wrote.\n"})]))
check("three writers: overwritten repair is reported, never silent",
      r == {"MODEL_USED_RESULT": "conflict", "MODEL_USED_REASON": "repair_overwritten"}, json.dumps(r))

# ------------------------------------------- a real GitHub edit-history response
# The helper relies on UserContentEdit.diff holding the full body text of each
# revision (the schema calls it "a summary of the changes"). This fixture is an
# unmodified capture from this item's own PR; if GitHub ever served a patch
# instead, add --pr fails closed with revision_not_found (the patch case above).
FIXTURE = json.loads((REPO_ROOT / "scripts/development-workflow/tests/fixtures/model-used-section/live-edit-history.json").read_text())
real_nodes = FIXTURE["graphql"]["data"]["repository"]["pullRequest"]["userContentEdits"]["nodes"]
real_live = FIXTURE["prView"]["body"].replace("\r\n", "\n")
check("real history: the newest node's diff is the full live body",
      real_nodes[0]["diff"].replace("\r\n", "\n") == real_live)
check("real history: every node is a full body with a readable section",
      all(read_text(node["diff"])["result"] == "recorded" for node in real_nodes))
seeded = state_for([node["diff"] for node in reversed(real_nodes)])
proc, r, final = run_pr(seeded, args=["--stage", "CI fix", "--runner", "Codex", "--how-known", "unknown",
                                      "--reason", "only a tier is configured"])
check("real history: add --pr on top of the captured revisions verifies and appends",
      r == {"MODEL_USED_RESULT": "appended"} and edits(final) == 1, json.dumps(r))

# --------------------------------------------------------------- read --pr
state = state_for([FA])
path = TMP / "read-state.json"
path.write_text(json.dumps(state))
proc = run(["read", "--pr", "7", "--repo", "o/n"], env={"STUB_STATE": str(path)})
check("read --pr", proc.returncode == 0 and json.loads(proc.stdout)["result"] == "recorded")
state["fail_kinds"] = ["view"]
path.write_text(json.dumps(state))
proc = run(["read", "--pr", "7", "--repo", "o/n"], env={"STUB_STATE": str(path)})
check("read --pr gh failure exits 4, never not_recorded", proc.returncode == 4 and proc.stdout == "")

shutil.rmtree(TMP, ignore_errors=True)
print(f"\n{PASS} passed, {FAIL} failed")
sys.exit(1 if FAIL else 0)
PYTEST
