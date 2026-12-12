#!/usr/bin/env python3
"""Render, add and read the `## Model Used` section of a workflow PR body (#2111).

The section records which runner and model contributed to an implementation
PR. It is informational only: nothing in the workflow gates on it (#2110 owns
any enforcement). The format and the rules for choosing values are defined in
docs/workflow/development-workflow/model-used-section.md.

Subcommands:

  render --stage S --runner R --how-known reported|configured|unknown
         [--model M] [--effort E] [--reason T]
      Print the heading, the table header and one row.

  add --body-file PATH|- [entry options]
      Print the body with the entry added. One stderr line
      MODEL_USED_RESULT=created|appended|unchanged, exit 0. An unreadable
      section exits 3 with MODEL_USED_RESULT=unreadable and
      MODEL_USED_REASON=<code> on stderr and nothing on stdout.

  add --pr N --expected-branch B [--repo OWNER/NAME] [entry options]
      Update a live PR body in place. Detects a concurrent overwrite from the
      PR's edit history, repairs it once, and otherwise reports `conflict`.
      Prints nothing on stdout; one MODEL_USED_RESULT line (plus
      MODEL_USED_REASON when there is a reason) on stderr.

  read --body-file PATH|- | --pr N [--repo OWNER/NAME]
      Print {"result", "reason", "entries"} as JSON, exit 0. A `gh` failure
      exits 4.

Exit codes: 0 success, 2 usage, 3 unreadable, 4 gh failure, 5 ownership
refused, 6 conflict.

Standard library only. Start it as `python3 -I -B`.
"""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

HEADING_RE = re.compile(r"^ {0,3}## Model Used[ \t]*$")
FENCE_OPEN_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})")
HEADER_CELLS = ["Stage", "Runner", "Model", "Effort", "How known"]
HEADER_ROW = "| Stage | Runner | Model | Effort | How known |"
SEPARATOR_ROW = "| --- | --- | --- | --- | --- |"
SEPARATOR_CELL_RE = re.compile(r"^:?-+:?$")
KNOWN_MODEL_RE = re.compile(r"^`([^`]+)`$")
UNKNOWN_MODEL_RE = re.compile(r"^Unknown \((.+)\)$")
HOW_KNOWN_LABELS = {
    "reported": "Reported by runner",
    "configured": "Configured",
    "unknown": "Unknown",
}
LABEL_TO_CODE = {label: code for code, label in HOW_KNOWN_LABELS.items()}
NOT_REPORTED = "not reported"

EXIT_OK = 0
EXIT_USAGE = 2
EXIT_UNREADABLE = 3
EXIT_GH = 4
EXIT_OWNERSHIP = 5
EXIT_CONFLICT = 6

HISTORY_PAGE = 21
HEAD_QUERY = (
    "query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name)"
    "{pullRequest(number:$number){userContentEdits(first: 1){nodes{id editedAt}}}}}"
)
PAGE_QUERY = (
    "query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name)"
    "{pullRequest(number:$number){userContentEdits(first: %d){pageInfo{hasNextPage}"
    "nodes{id editedAt diff}}}}}" % HISTORY_PAGE
)


class UsageError(Exception):
    """Invalid options; exit 2 with nothing on stdout."""


class GhError(Exception):
    """A `gh` call failed; exit 4."""

    def __init__(self, reason: str, detail: str = "") -> None:
        super().__init__(detail or reason)
        self.reason = reason


@dataclass
class Entry:
    stage: str
    runner: str
    how_known: str  # code: reported | configured | unknown
    model: str | None
    effort: str
    unknown_reason: str | None

    def identity(self) -> tuple[str, str, str]:
        model = "Unknown" if self.how_known == "unknown" else (self.model or "")
        return (self.stage.casefold(), self.runner.casefold(), model)

    def row(self) -> str:
        if self.how_known == "unknown":
            model_cell = f"Unknown ({self.unknown_reason})"
        else:
            model_cell = f"`{self.model}`"
        label = HOW_KNOWN_LABELS[self.how_known]
        return f"| {self.stage} | {self.runner} | {model_cell} | {self.effort} | {label} |"

    def as_json(self) -> dict:
        return {
            "stage": self.stage,
            "runner": self.runner,
            "model": self.model,
            "effort": self.effort,
            "howKnown": self.how_known,
            "unknownReason": self.unknown_reason,
        }


@dataclass
class Parsed:
    result: str  # recorded | not_recorded | unreadable
    reason: str | None = None
    entries: list[Entry] = field(default_factory=list)
    last_row_index: int | None = None  # index into lines of the last data row


# --------------------------------------------------------------------------
# Parsing


def normalize(text: str) -> str:
    return text.replace("\r\n", "\n")


def split_cells(line: str) -> list[str] | None:
    stripped = line.strip()
    if not stripped.startswith("|") or not stripped.endswith("|") or len(stripped) < 2:
        return None
    return [cell.strip() for cell in stripped[1:-1].split("|")]


def open_block_at_end(lines: list[str]) -> str | None:
    """`unclosed_fence` or `unclosed_comment` when the text ends inside one."""
    return _scan_blocks(lines)[1]


def heading_lines(lines: list[str]) -> list[int]:
    """Indexes of `## Model Used` headings outside fenced code blocks and HTML comments."""
    return _scan_blocks(lines)[0]


def _scan_blocks(lines: list[str]) -> tuple[list[int], str | None]:
    found: list[int] = []
    fence_char = ""
    fence_len = 0
    in_comment = False
    for index, line in enumerate(lines):
        if in_comment:
            if "-->" in line:
                in_comment = "<!--" in line.rsplit("-->", 1)[1]
            continue
        if fence_char:
            stripped = line.strip()
            if (
                stripped
                and set(stripped) == {fence_char}
                and len(stripped) >= fence_len
                and len(line) - len(line.lstrip(" ")) <= 3
            ):
                fence_char = ""
                fence_len = 0
            continue
        match = FENCE_OPEN_RE.match(line)
        if match:
            marker = match.group(1)
            fence_char = marker[0]
            fence_len = len(marker)
            continue
        if HEADING_RE.match(line):
            found.append(index)
            continue
        opened = line.rfind("<!--")
        if opened != -1 and "-->" not in line[opened + 4:]:
            in_comment = True
    if fence_char:
        return found, "unclosed_fence"
    return found, "unclosed_comment" if in_comment else None


def parse_row(cells: list[str]) -> Entry | None:
    if len(cells) != 5:
        return None
    stage, runner, model_cell, effort, label = cells
    if not stage or not runner or not effort or not model_cell:
        return None
    for value in (stage, runner, effort, label):
        if "`" in value:
            return None
    code = LABEL_TO_CODE.get(label)
    if code is None:
        return None
    if code == "unknown":
        match = UNKNOWN_MODEL_RE.match(model_cell)
        if not match or "`" in match.group(1):
            return None
        return Entry(stage, runner, code, None, effort, match.group(1))
    match = KNOWN_MODEL_RE.match(model_cell)
    if not match:
        return None
    return Entry(stage, runner, code, match.group(1), effort, None)


def parse(text: str) -> Parsed:
    lines = normalize(text).split("\n")
    headings = heading_lines(lines)
    if not headings:
        return Parsed("not_recorded")
    if len(headings) > 1:
        return Parsed("unreadable", "duplicate_heading")
    index = headings[0] + 1
    while index < len(lines) and not lines[index].strip():
        index += 1
    if index >= len(lines):
        return Parsed("unreadable", "empty_table")
    header = lines[index]
    if not header.lstrip().startswith("|"):
        return Parsed("unreadable", "unexpected_content")
    if split_cells(header) != HEADER_CELLS:
        return Parsed("unreadable", "bad_header")
    index += 1
    separator = split_cells(lines[index]) if index < len(lines) else None
    if separator is None or len(separator) != 5 or not all(SEPARATOR_CELL_RE.match(c) for c in separator):
        return Parsed("unreadable", "bad_header")
    index += 1
    entries: list[Entry] = []
    last_row: int | None = None
    while index < len(lines) and lines[index].lstrip().startswith("|"):
        cells = split_cells(lines[index])
        entry = parse_row(cells) if cells is not None else None
        if entry is None:
            return Parsed("unreadable", "bad_row")
        entries.append(entry)
        last_row = index
        index += 1
    if not entries:
        return Parsed("unreadable", "empty_table")
    return Parsed("recorded", None, entries, last_row)


# --------------------------------------------------------------------------
# Entry validation and body edits


def check_cell(name: str, value: str) -> None:
    if not value or not value.strip():
        raise UsageError(f"--{name} must not be empty")
    if value != value.strip():
        raise UsageError(f"--{name} must not start or end with whitespace")
    for forbidden, label in (("|", "a pipe"), ("`", "a backtick"), ("\n", "a line break"), ("\r", "a line break")):
        if forbidden in value:
            raise UsageError(f"--{name} must not contain {label}")


def build_entry(options: dict[str, str | None]) -> Entry:
    stage = options.get("stage")
    runner = options.get("runner")
    how_known = options.get("how-known")
    model = options.get("model")
    effort = options.get("effort")
    reason = options.get("reason")
    if stage is None or runner is None or how_known is None:
        raise UsageError("--stage, --runner and --how-known are required")
    check_cell("stage", stage)
    check_cell("runner", runner)
    if how_known not in HOW_KNOWN_LABELS:
        raise UsageError("--how-known must be reported, configured or unknown")
    if effort is None:
        effort = NOT_REPORTED
    check_cell("effort", effort)
    if how_known == "unknown":
        if model is not None:
            raise UsageError("--model is refused with --how-known unknown; never guess a model")
        if reason is None:
            raise UsageError("--reason is required with --how-known unknown")
        check_cell("reason", reason)
        return Entry(stage, runner, how_known, None, effort, reason)
    if reason is not None:
        raise UsageError("--reason is only accepted with --how-known unknown")
    if model is None:
        raise UsageError(f"--model is required with --how-known {how_known}")
    check_cell("model", model)
    return Entry(stage, runner, how_known, model, effort, None)


def render_section(entry: Entry) -> str:
    return "\n".join(["## Model Used", "", HEADER_ROW, SEPARATOR_ROW, entry.row()])


def add_to_body(text: str, entry: Entry) -> tuple[str, str, str | None]:
    """Return (result, new_body, reason). result: created|appended|unchanged|unreadable."""
    parsed = parse(text)
    if parsed.result == "unreadable":
        return "unreadable", text, parsed.reason
    if parsed.result == "not_recorded":
        open_block = open_block_at_end(normalize(text).split("\n"))
        if open_block:
            # A section appended here would be hidden inside the code block or
            # comment and never read back, so refuse rather than report success.
            return "unreadable", text, open_block
        body = normalize(text).rstrip("\n")
        section = render_section(entry)
        new_body = f"{body}\n\n{section}\n" if body else f"{section}\n"
        return "created", new_body, None
    wanted = entry.identity()
    if any(existing.identity() == wanted for existing in parsed.entries):
        return "unchanged", normalize(text), None
    lines = normalize(text).split("\n")
    assert parsed.last_row_index is not None
    lines.insert(parsed.last_row_index + 1, entry.row())
    return "appended", "\n".join(lines), None


def holds_identity(text: str, entry: Entry) -> bool:
    parsed = parse(text)
    return parsed.result == "recorded" and any(e.identity() == entry.identity() for e in parsed.entries)


# --------------------------------------------------------------------------
# gh access


def run_gh(args: list[str]) -> str:
    try:
        completed = subprocess.run(
            ["gh", *args], capture_output=True, text=True, encoding="utf-8", check=False,
        )
    except OSError as exc:
        raise GhError("gh_error", f"gh could not be started: {exc}") from exc
    if completed.returncode != 0:
        detail = (completed.stderr or completed.stdout or "").strip().splitlines()
        raise GhError("gh_error", detail[0] if detail else f"gh exited {completed.returncode}")
    return completed.stdout


def gh_json(args: list[str]) -> dict:
    output = run_gh(args)
    try:
        return json.loads(output)
    except json.JSONDecodeError as exc:
        raise GhError("gh_error", "gh returned malformed JSON") from exc


def resolve_repo(repo: str | None) -> str:
    if repo:
        return repo
    data = gh_json(["repo", "view", "--json", "owner,name"])
    try:
        return f"{data['owner']['login']}/{data['name']}"
    except (KeyError, TypeError) as exc:
        raise GhError("gh_error", "gh repo view returned no owner/name") from exc


def read_live_body(pr: int, repo: str) -> str:
    data = gh_json(["pr", "view", str(pr), "--repo", repo, "--json", "body"])
    body = data.get("body")
    if not isinstance(body, str):
        raise GhError("gh_error", "gh pr view returned no body")
    return body


def graphql(query: str, pr: int, repo: str) -> dict:
    owner, _, name = repo.partition("/")
    data = gh_json([
        "api", "graphql",
        "-f", f"query={query}",
        "-f", f"owner={owner}",
        "-f", f"name={name}",
        "-F", f"number={pr}",
    ])
    try:
        return data["data"]["repository"]["pullRequest"]["userContentEdits"]
    except (KeyError, TypeError) as exc:
        raise GhError("gh_error", "GraphQL response has no userContentEdits") from exc


def write_body(pr: int, repo: str, body: str) -> None:
    try:
        tmp_dir = tempfile.mkdtemp(prefix="model-used-")
    except OSError as exc:
        raise GhError("gh_error", f"cannot stage the body file: {exc.strerror or exc}") from exc
    path = Path(tmp_dir) / "body.md"
    try:
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                handle.write(body)
        except OSError as exc:
            raise GhError("gh_error", f"cannot stage the body file: {exc.strerror or exc}") from exc
        run_gh(["pr", "edit", str(pr), "--repo", repo, "--body-file", str(path)])
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


def run_guard(pr: int, branch: str, repo: str) -> None:
    guard = Path(__file__).resolve().parent / "pr-ownership-guard.sh"
    try:
        completed = subprocess.run(
            ["bash", str(guard), "--pr", str(pr), "--expected-branch", branch, "--repo", repo],
            capture_output=True, text=True, encoding="utf-8", check=False,
        )
    except OSError as exc:
        raise GhError("gh_error", f"ownership guard could not be started: {exc}") from exc
    if completed.returncode == 0:
        return
    if completed.returncode == 1:
        raise Outcome("ownership_refused", EXIT_OWNERSHIP, "not_owned")
    if completed.returncode == 2:
        raise GhError("guard_usage", "ownership guard reported a usage error")
    raise GhError("gh_error", f"ownership guard exited {completed.returncode}")


# --------------------------------------------------------------------------
# add --pr


class Outcome(Exception):
    def __init__(self, result: str, code: int, reason: str | None = None) -> None:
        super().__init__(result)
        self.result = result
        self.code = code
        self.reason = reason


@dataclass
class Check:
    matched_id: str
    predecessor: str
    newest: str
    newer: bool


def node_text(node: dict) -> str | None:
    diff = node.get("diff")
    return None if diff is None else normalize(diff)


def inspect_history(
    pr: int, repo: str, written: str, floor_id: str | None, empty_at_start: bool,
    first_read: str, is_first_write: bool, sleep: Callable[[float], None],
) -> Check:
    """Step 5: locate this write in the edit history and read both sides of it."""
    retry_used = False
    while True:
        page = graphql(PAGE_QUERY, pr, repo)
        nodes = page.get("nodes") or []
        has_next = bool((page.get("pageInfo") or {}).get("hasNextPage"))
        stamps = [node.get("editedAt") or "" for node in nodes]
        if any(stamps[i] <= stamps[i + 1] for i in range(len(stamps) - 1)):
            raise Outcome("conflict", EXIT_CONFLICT, "history_unordered")
        above = nodes
        if floor_id is not None:
            for index, node in enumerate(nodes):
                if node.get("id") == floor_id:
                    above = nodes[:index]
                    break
        matched = next(
            (i for i, node in enumerate(above) if node_text(node) is not None and node_text(node) == written),
            None,
        )
        failure: str | None = None
        check: Check | None = None
        if matched is None:
            failure = "revision_not_found"
        else:
            j = matched + 1
            while j < len(nodes) and node_text(nodes[j]) is not None and node_text(nodes[j]) == written:
                j += 1
            predecessor: str | None
            if j < len(nodes):
                predecessor = node_text(nodes[j])
                if predecessor is None:
                    raise Outcome("conflict", EXIT_CONFLICT, "revision_not_found")
            elif has_next:
                raise Outcome("conflict", EXIT_CONFLICT, "history_truncated")
            elif is_first_write and empty_at_start and all(node_text(n) == written for n in nodes):
                predecessor = first_read
            else:
                raise Outcome("conflict", EXIT_CONFLICT, "revision_not_found")
            newest = node_text(nodes[0])
            if newest is None:
                raise Outcome("conflict", EXIT_CONFLICT, "revision_not_found")
            live = normalize(read_live_body(pr, repo))
            if live != newest:
                failure = "history_stale"
            else:
                check = Check(nodes[matched]["id"], predecessor, newest, matched > 0)
        if check is not None:
            return check
        if retry_used:
            raise Outcome("conflict", EXIT_CONFLICT, failure)
        retry_used = True
        sleep(1.0)


def add_to_pr(
    pr: int, branch: str, repo_option: str | None, entry: Entry,
    sleep: Callable[[float], None] = time.sleep,
) -> tuple[str, int, str | None]:
    repo = resolve_repo(repo_option)
    head_nodes = graphql(HEAD_QUERY, pr, repo).get("nodes") or []
    floor_id = head_nodes[0].get("id") if head_nodes else None
    empty_at_start = not head_nodes
    first_read = normalize(read_live_body(pr, repo))
    result, new_body, reason = add_to_body(first_read, entry)
    if result == "unreadable":
        return "unreadable", EXIT_UNREADABLE, reason
    if result == "unchanged":
        return "unchanged", EXIT_OK, None
    run_guard(pr, branch, repo)

    first_result = result
    expected = first_read
    written = new_body
    write_body(pr, repo, written)
    check = inspect_history(pr, repo, written, floor_id, empty_at_start, first_read, True, sleep)
    predecessor_ok = check.predecessor == expected
    if predecessor_ok and (not check.newer or holds_identity(check.newest, entry)):
        return first_result, EXIT_OK, None
    if not predecessor_ok and check.newer:
        return "conflict", EXIT_CONFLICT, "concurrent_writes"
    repair_base = check.newest if predecessor_ok else check.predecessor
    repair_result, repair_body, _ = add_to_body(repair_base, entry)
    if repair_result == "unreadable":
        return "conflict", EXIT_CONFLICT, "repair_unreadable"
    reported = "created" if parse(repair_base).result == "not_recorded" else "appended"
    expected = check.newest
    floor_id = check.matched_id
    written = normalize(repair_body)
    write_body(pr, repo, written)
    recheck = inspect_history(pr, repo, written, floor_id, False, first_read, False, sleep)
    if recheck.predecessor == expected and (not recheck.newer or holds_identity(recheck.newest, entry)):
        return reported, EXIT_OK, None
    return "conflict", EXIT_CONFLICT, "repair_overwritten"


# --------------------------------------------------------------------------
# CLI


ENTRY_OPTIONS = ("stage", "runner", "how-known", "model", "effort", "reason")


def parse_options(argv: list[str], allowed: tuple[str, ...]) -> dict[str, str | None]:
    options: dict[str, str | None] = {}
    index = 0
    while index < len(argv):
        arg = argv[index]
        if not arg.startswith("--"):
            raise UsageError(f"unexpected argument: {arg}")
        name = arg[2:]
        if name not in allowed:
            raise UsageError(f"unknown option: {arg}")
        if name in options:
            raise UsageError(f"repeated option: {arg}")
        if index + 1 >= len(argv):
            raise UsageError(f"{arg} needs a value")
        options[name] = argv[index + 1]
        index += 2
    return options


def read_body_file(path: str) -> str:
    try:
        if path == "-":
            return sys.stdin.buffer.read().decode("utf-8")
        return Path(path).read_text(encoding="utf-8")
    except OSError as exc:
        raise UsageError(f"cannot read --body-file: {exc.strerror or exc}") from exc
    except UnicodeDecodeError as exc:
        raise UsageError("--body-file is not UTF-8 text") from exc


def parse_pr_number(value: str | None) -> int:
    if value is None or not value.isdigit() or int(value) <= 0:
        raise UsageError("--pr must be a positive integer")
    return int(value)


def emit(result: str, reason: str | None = None) -> None:
    print(f"MODEL_USED_RESULT={result}", file=sys.stderr)
    if reason:
        print(f"MODEL_USED_REASON={reason}", file=sys.stderr)


def cmd_render(argv: list[str]) -> int:
    try:
        entry = build_entry(parse_options(argv, ENTRY_OPTIONS))
    except UsageError as exc:
        print(f"model-used-section: {exc}", file=sys.stderr)
        return EXIT_USAGE
    sys.stdout.buffer.write((render_section(entry) + "\n").encode("utf-8"))
    return EXIT_OK


def cmd_add(argv: list[str]) -> int:
    allowed = ENTRY_OPTIONS + ("body-file", "pr", "expected-branch", "repo")
    try:
        options = parse_options(argv, allowed)
        has_file = "body-file" in options
        has_pr = "pr" in options
        if has_file == has_pr:
            raise UsageError("give exactly one of --body-file or --pr")
        if has_file and ("expected-branch" in options or "repo" in options):
            raise UsageError("--expected-branch and --repo apply only to --pr")
        if has_pr and not options.get("expected-branch"):
            raise UsageError("--pr requires --expected-branch")
        entry = build_entry({k: options.get(k) for k in ENTRY_OPTIONS})
        pr = parse_pr_number(options["pr"]) if has_pr else 0
        text = read_body_file(options["body-file"] or "") if has_file else ""
    except UsageError as exc:
        print(f"model-used-section: {exc}", file=sys.stderr)
        emit("usage", "bad_option")
        return EXIT_USAGE
    if has_file:
        result, body, reason = add_to_body(text, entry)
        if result == "unreadable":
            emit("unreadable", reason)
            return EXIT_UNREADABLE
        sys.stdout.flush()
        sys.stdout.buffer.write(body.encode("utf-8"))
        sys.stdout.flush()
        emit(result)
        return EXIT_OK
    try:
        result, code, reason = add_to_pr(pr, options["expected-branch"] or "", options.get("repo"), entry)
    except Outcome as outcome:
        result, code, reason = outcome.result, outcome.code, outcome.reason
    except GhError as exc:
        print(f"model-used-section: {exc}", file=sys.stderr)
        result, code, reason = "gh_failed", EXIT_GH, exc.reason
    emit(result, reason)
    return code


def cmd_read(argv: list[str]) -> int:
    try:
        options = parse_options(argv, ("body-file", "pr", "repo"))
        has_file = "body-file" in options
        has_pr = "pr" in options
        if has_file == has_pr:
            raise UsageError("give exactly one of --body-file or --pr")
        if has_file and "repo" in options:
            raise UsageError("--repo applies only to --pr")
        if has_file:
            text = read_body_file(options["body-file"] or "")
        else:
            pr = parse_pr_number(options["pr"])
            try:
                text = read_live_body(pr, resolve_repo(options.get("repo")))
            except GhError as exc:
                print(f"model-used-section: gh failed: {exc}", file=sys.stderr)
                return EXIT_GH
    except UsageError as exc:
        print(f"model-used-section: {exc}", file=sys.stderr)
        return EXIT_USAGE
    parsed = parse(text)
    print(json.dumps({
        "result": parsed.result,
        "reason": parsed.reason,
        "entries": [entry.as_json() for entry in parsed.entries],
    }))
    return EXIT_OK


def main(argv: list[str]) -> int:
    commands = {"render": cmd_render, "add": cmd_add, "read": cmd_read}
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return EXIT_OK if argv else EXIT_USAGE
    command = commands.get(argv[0])
    if command is None:
        print(f"model-used-section: unknown subcommand: {argv[0]}", file=sys.stderr)
        return EXIT_USAGE
    return command(argv[1:])


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
