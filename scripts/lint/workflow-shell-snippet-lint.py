#!/usr/bin/env python3
"""Lint changed shell guidance and Bash 3.2 array expansions in scripts."""

from __future__ import annotations

import argparse
import fnmatch
import re
import runpy
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

ROOTS = ("AGENTS.md", "docs/workflow/", "docs/best-practices/", ".agents/skills/", ".codex/skills/", ".claude/commands/", ".claude/agents/", ".cursor/commands/", ".cursor/agents/", "scripts/development-workflow/")
FENCE = re.compile(r"^\s*```(?P<lang>[A-Za-z0-9_-]+)?\s*$", re.I)
CONTRACT = re.compile(r"^\s*<!--\s*workflow-shell-contract:\s*(bash|bash-zsh)\s*-->\s*$")
SHELL_SIGNAL = re.compile(r"(?m)^\s*(?:git|gh|bash|zsh|for|while|set|if|cd|export|source)\b")
SHELL_LANGS = {"bash", "sh", "shell", "zsh"}
PORTABLE_FOR = re.compile(r"\bfor\s+\w+\s+in\s+\$[A-Za-z_][A-Za-z0-9_]*\b")
PORTABLE_SET = re.compile(r"\bset\s+--\s+\$[A-Za-z_][A-Za-z0-9_]*\b")
BASH_ONLY = re.compile(r"BASH_SOURCE|<\(|\[\[|\$\{![^}]+\}|\b(?:readarray|mapfile)\b|\w+=\(")
BASH4 = re.compile(r"\b(?:declare|local)\s+-A\b|\b(?:readarray|mapfile)\b")
ARRAY = re.compile(r'"\$\{(?P<name>[A-Za-z_]\w*)\[@\](?::-)?\}"')
SAFE_ARRAY = re.compile(r'\$\{([A-Za-z_]\w*)\[@\](?:\+|:\+)"\$\{\1\[@\]\}"\}')
# Intentional WS007 pattern corpus; production occurrences use the changed-line
# baseline. Both exemptions are scoped to follow-up #1924, not line numbers.
WS007_ALLOWLIST = {"scripts/lint/tests/test-workflow-shell-snippet-lint.sh"}


@dataclass
class Finding:
    rule: str
    path: str
    line: int
    message: str


def in_test_fixtures(path: str) -> bool:
    """A path under any suite's `tests/fixtures/` directory.

    Fixtures deliberately hold malformed or non-prose content (e.g. invalid
    UTF-8 bytes proving a guard rejects malformed input) and are not
    framework-owned guidance surfaces. Excluding them keeps this linter's
    scope consistent with how markdownlint-cli2's globs and
    scripts/lint/markdown-heuristic-lint.py's invocation already treat test
    fixture directories as out of scope for prose/lint tooling.
    """
    parts = Path(path).parts
    return any(
        parts[index] == "tests" and index + 1 < len(parts) and parts[index + 1] == "fixtures"
        for index in range(len(parts))
    )


def in_scope(path: str) -> bool:
    if in_test_fixtures(path):
        return False
    if path.startswith("scripts/") and path.endswith(".sh"):
        return True
    return any(
        path == root.rstrip("/") or path.startswith(f"{root.rstrip('/')}/")
        for root in ROOTS
    )


def markdown_paths(root: str) -> list[Path]:
    candidate = Path(root)
    if candidate.is_file():
        return [candidate] if candidate.suffix == ".md" and not in_test_fixtures(str(candidate)) else []
    if not candidate.is_dir():
        return []
    return [path for path in candidate.rglob("*.md") if not in_test_fixtures(str(path))]


def diff_text(base_ref: str | None, input_file: str | None) -> str:
    if input_file:
        return Path(input_file).read_bytes().decode("utf-8", errors="replace")
    # Read the diff as bytes and decode leniently. A diff can legitimately carry
    # undecodable bytes -- for example when a commit deletes a fixture that holds
    # deliberately invalid UTF-8 -- and this linter must report on the rest of the
    # diff instead of crashing on it. Undecodable bytes are replaced, never raised:
    # they only ever appear inside content this linter already skips.
    result = subprocess.run(["git", "diff", "--unified=0", f"{base_ref}...HEAD"], capture_output=True)
    # `git diff --exit-code` uses 1 to report differences. The normal command
    # above does not request that behavior, but accepting it keeps this helper
    # correct if the invocation is ever extended with that option.
    if result.returncode not in (0, 1):
        raise RuntimeError(result.stderr.decode("utf-8", errors="replace").strip())
    return result.stdout.decode("utf-8", errors="replace")


# Structure this parser can actually consume. changed_lines() reads exactly two
# things: `+++ b/<path>` file headers and well-formed `@@ -a,b +c,d @@` hunk
# headers. `+++ /dev/null` is a deletion, which is a real header with nothing
# to examine behind it.
# A complete `diff --git` header names two paths. Requiring the second one keeps
# a prose line that merely starts with "diff --git " from standing in as
# evidence of a Git record. Paths are matched loosely on purpose: git does not
# quote a path containing spaces in this header, so "diff --git a/a b.txt
# b/a b.txt" is valid output and must not be rejected.
DIFF_GIT_HEADER = re.compile(r"(?m)^diff --git \S+ \S[^\n]*$")
DIFF_HUNK_HEADER = re.compile(r"(?m)^@@ -\d+(?:,\d+)? \+\d+(?:,\d+)? @@")
DIFF_TARGET_HEADER = re.compile(r"(?m)^\+\+\+ (?:b/\S|/dev/null\s*$)")
# What a Git record with no hunk must actually contain to be a real change:
# the metadata lines git emits for a mode change, a new/deleted file, a
# rename or copy, or a binary file. Without one of these, a bare
# `diff --git a b` line is just text that looks like a header.
DIFF_RECORD_METADATA = re.compile(
    r"(?m)^(?:old mode \d+"
    r"|new mode \d+"
    r"|(?:new|deleted) file mode \d+"
    r"|index [0-9a-f]+\.\.[0-9a-f]+"
    r"|(?:similarity|dissimilarity) index \d+%"
    r"|(?:rename|copy) (?:from|to) "
    r"|Binary files .* differ"
    r"|GIT binary patch)"
)


def split_diff_records(diff: str) -> list[str]:
    """Split a diff into records at each complete `diff --git` header.

    Any non-blank text before the first header is returned as its own leading
    record. changed_lines() processes those bytes, so the shape check must cover
    them too: validation and parsing have to see exactly the same input, or the
    unvalidated remainder is a hole.

    Returns an empty list when the text carries no `diff --git` header at all,
    which the caller treats as a single implicit record.
    """
    starts = [match.start() for match in DIFF_GIT_HEADER.finditer(diff)]
    if not starts:
        return []
    records: list[str] = []
    preamble = diff[: starts[0]]
    if preamble.strip():
        records.append(preamble)
    bounds = starts + [len(diff)]
    records.extend(diff[bounds[index] : bounds[index + 1]] for index in range(len(starts)))
    return records


def diff_shape(diff: str) -> str:
    """Classify what `diff` actually is, before trying to parse it.

    A path list, a file listing, or any other non-diff text parses as a diff
    with no hunks and yields an empty changed map, which reads exactly like a
    clean run (issue #1658, observed on PR #1646 where a real WS002 survived an
    `--input <path list>` invocation that exited 0).

    The markers are matched against the syntax this parser consumes, not against
    a prefix: a stray `@@ some prose` line or a Markdown `---` rule is not a
    diff. The classification then turns on whether the input carries changed
    lines this parser is failing to read, which is the only case worth refusing:

    * A hunk header means there ARE changed lines. Without a `+++` target header
      they cannot be attributed to a path, so the input is unreadable — a
      `git diff --no-prefix` output, for instance.
    * A `+++` target header with no hunk is a fragment either way: in real
      output a target header exists precisely to introduce a hunk, so a path
      with no lines behind it is malformed even when a `diff --git` line frames
      it. This case is checked before the metadata-only one.
    * No hunk header, no target header, and a `diff --git` line means a genuine
      Git record with no textual changes at all: a mode-only change, a binary
      file, a pure rename. There is nothing to attribute, so zero examined is
      the correct answer and the run passes. Refusing these would fail CI on any
      pull request that contains one.

    The check is **per record**, not global. A diff with several file records
    would otherwise pass on the strength of one well-formed record while another
    carried a hunk this parser cannot attribute: the markers would all be
    present *somewhere*, and changed_lines() would credit the unreadable
    record's lines to the previous record's path.

    Returns "empty", "not_a_diff", "unparseable", or "diff".
    """
    if not diff.strip():
        return "empty"
    records = split_diff_records(diff)
    if not records:
        records = [diff]
    shape = "diff"
    for record in records:
        framed = bool(DIFF_GIT_HEADER.match(record))
        hunk_match = DIFF_HUNK_HEADER.search(record)
        target_match = DIFF_TARGET_HEADER.search(record)
        has_hunk = bool(hunk_match)
        has_target = bool(target_match)
        # Order matters as much as presence: changed_lines() attributes a hunk's
        # additions to the path most recently seen, so a hunk that precedes its
        # own target header has its lines silently dropped.
        if has_hunk and has_target and target_match.start() > hunk_match.start():
            return "unparseable"
        if framed:
            # A Git record may legitimately carry neither hunk nor target: a
            # mode-only change, a binary file, a pure rename. It may not carry
            # only one, and when it carries neither it must carry the metadata
            # that makes it a real change — otherwise a bare `diff --git a b`
            # line is just text shaped like a header.
            if has_hunk != has_target:
                return "unparseable"
            if not has_hunk and not DIFF_RECORD_METADATA.search(record):
                return "unparseable"
            continue
        # An unframed record — the text before the first `diff --git` header, or
        # the whole input when there is none — has no header vouching for it, so
        # only the full `+++` plus hunk pair makes it a diff. Carrying neither is
        # not a metadata-only record; it is prose.
        if has_hunk and has_target:
            continue
        if has_hunk or has_target:
            return "unparseable"
        shape = "not_a_diff"
    return shape


def changed_lines(diff: str) -> dict[str, set[int]]:
    found: dict[str, set[int]] = {}
    path = ""
    number = 0
    for row in diff.splitlines():
        # Each file record starts fresh: without this reset, a record whose
        # `+++ b/<path>` header this parser cannot read would have its lines
        # credited to the previous record's path.
        if DIFF_GIT_HEADER.match(row):
            path = ""
            continue
        if row.startswith("+++ b/"):
            path = row[6:]
            continue
        match = re.match(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@", row)
        if match:
            number = int(match.group(1)) - 1
            continue
        if row.startswith("+") and not row.startswith("+++"):
            number += 1
            if path and in_scope(path):
                found.setdefault(path, set()).add(number)
        elif row.startswith(" "):
            number += 1
    return found


def contract_before(lines: list[str], opener: int) -> str | None:
    cursor = opener - 1
    while cursor >= 0 and not lines[cursor].strip():
        cursor -= 1
    if cursor >= 0:
        match = CONTRACT.match(lines[cursor])
        return match.group(1) if match else None
    return None


def array_findings(path: str, lines: list[str], changed: set[int], offset: int = 0) -> list[Finding]:
    """Report both unguarded patterns without interpreting shell context.

    Luis approved this conservative textual rule: comments, quoted data and
    disabled nounset may also match. Changed-line mode leaves existing uses
    and false positives untouched until #1924; the explicit allowlist holds
    the intentional test corpus. --all checks existing lines too.
    """
    if path in WS007_ALLOWLIST:
        return []
    findings: list[Finding] = []
    for number, row in enumerate(lines, offset + 1):
        if number not in changed:
            continue
        # Mask the safe guard so its nested quoted expansion is not reported.
        code = SAFE_ARRAY.sub(lambda match: " " * len(match.group()), row)
        for match in ARRAY.finditer(code):
            name = match.group("name")
            findings.append(Finding(
                "WS007", path, number,
                'Unguarded array expansion; use the Bash 3.2 safe form '
                + '${' + name + '[@]+"${' + name + '[@]}"}',
            ))
    return findings


def lint(path: str, changed: set[int]) -> tuple[list[Finding], int]:
    """Return this file's findings and the number of fences the rules evaluated.

    WS001–WS006 evaluate changed executable fences. WS007 also evaluates
    changed script lines; scripts therefore contribute files but no fences
    to the existing summary format.
    """
    file_path = Path(path)
    evaluated = 0
    if not file_path.exists():
        return [], evaluated
    if not file_path.is_file():
        return [], evaluated
    lines = file_path.read_text(encoding="utf-8").splitlines()
    findings: list[Finding] = []
    if file_path.suffix == ".sh":
        return array_findings(path, lines, changed), 0
    index = 0
    while index < len(lines):
        opener = FENCE.match(lines[index])
        if not opener:
            index += 1
            continue
        closer = index + 1
        while closer < len(lines) and not lines[closer].lstrip().startswith("```"):
            closer += 1
        fence_lines = lines[index + 1 : closer]
        # A changed contract marker immediately above the opener (whose
        # 1-based line number equals the opener's 0-based index) must also
        # validate the fence it declares.
        changed_here = any(index <= number < closer + 1 for number in changed)
        language = (opener.group("lang") or "").lower()
        content = "\n".join(fence_lines)
        # A fence with an explicit language tag is authoritative: an explicit
        # shell tag (bash/sh/shell/zsh) is always executable, and any other
        # explicit tag (ts, typescript, python, json, ...) is never executable
        # shell, regardless of whether its content happens to contain a line
        # that starts with a SHELL_SIGNAL keyword (e.g. idiomatic TypeScript
        # `export`/`if` statements). Only an untagged fence is genuinely
        # ambiguous and falls back to the content heuristic.
        if language:
            executable = language in SHELL_LANGS
        else:
            executable = bool(SHELL_SIGNAL.search(content))
        if changed_here and executable:
            evaluated += 1
            findings.extend(array_findings(path, fence_lines, changed, index + 1))
            contract = contract_before(lines, index)
            line = index + 1
            if contract is None:
                findings.append(Finding("WS001", path, line, "missing adjacent workflow-shell-contract marker (bash or bash-zsh)"))
            elif contract == "bash":
                first = next((row.strip() for row in fence_lines if row.strip()), "")
                launches_bash = any(re.match(r"^\s*bash(?:\s|$)", row) for row in fence_lines)
                if not (first.startswith("#!/") and "bash" in first or launches_bash):
                    findings.append(Finding("WS002", path, line, "bash contract must visibly launch Bash or start a complete Bash-shebang script"))
                if BASH4.search(content):
                    findings.append(Finding("WS006", path, line, "bash contract uses Bash 4+ syntax; repository supports Bash 3.2"))
            elif contract == "bash-zsh":
                if PORTABLE_FOR.search(content):
                    findings.append(Finding("WS003", path, line, "portable snippet uses implicit word splitting in a for loop"))
                if PORTABLE_SET.search(content):
                    findings.append(Finding("WS004", path, line, "portable snippet uses implicit positional-parameter splitting"))
                if BASH_ONLY.search(content):
                    findings.append(Finding("WS005", path, line, "portable snippet uses a Bash-only feature"))
        index = closer + 1
    return findings, evaluated


SYNC_MANIFEST = "sync-manifest.yaml"
MANIFEST_PARSER = Path(__file__).resolve().parent.parent / "development-workflow" / "select-sync-manifest-entries.py"


def base_lacks_template(base_ref: str) -> bool:
    """True when the merge base of `base_ref` and HEAD carries no sync manifest.

    That is a base that predates the template, such as the empty `main` of a
    consumer repository before its first release (issue #2015). Every template
    file then reads as an added line. Any git failure answers False, so the
    ordinary changed-line baseline stays in force.
    """
    merge_base = subprocess.run(["git", "merge-base", base_ref, "HEAD"], capture_output=True, text=True)
    if merge_base.returncode != 0 or not merge_base.stdout.strip():
        return False
    probe = subprocess.run(
        ["git", "cat-file", "-e", f"{merge_base.stdout.strip()}:{SYNC_MANIFEST}"],
        capture_output=True,
    )
    return probe.returncode != 0


def template_owned_matcher():
    """Return a predicate for paths the HEAD sync manifest marks always_sync.

    Only `always_sync` entries count as inherited template code: special_handling
    and project_specific files may carry the repository's own edits, so they
    keep WS007. An exact project_specific path wins over a directory entry, as
    the manifest's precedence rule says. Returns None, with the reason, when the
    manifest or its parser cannot be read; the caller then exempts nothing.
    """
    manifest = Path(SYNC_MANIFEST)
    if not manifest.is_file():
        return None, f"{SYNC_MANIFEST} is absent at HEAD"
    try:
        api = runpy.run_path(str(MANIFEST_PARSER))
        _, entries = api["parse_manifest"](manifest)
    except Exception as error:  # parser missing, unreadable or malformed manifest
        return None, f"{SYNC_MANIFEST} could not be read ({type(error).__name__})"
    owned = [entry for entry in entries if entry.category == "always_sync"]
    project_exact = {entry.path for entry in entries if entry.category == "project_specific" and not entry.path.endswith("/")}

    def matches(path: str) -> bool:
        if path in project_exact:
            return False
        for entry in owned:
            if not entry.path.endswith("/"):
                if path == entry.path:
                    return True
                continue
            if not path.startswith(entry.path):
                continue
            relative = path[len(entry.path):]
            glob = entry.glob or "*"
            if fnmatch.fnmatch(relative, glob) or (glob.startswith("**/") and fnmatch.fnmatch(relative, glob[3:])):
                return True
        return False

    return matches, ""


def emit_summary(files: int, fences: int, changed_line_count: int, source: str, findings: int) -> None:
    """Print the run summary. Called before EVERY exit, refusals included.

    A refusal that printed only an error would still leave a run with no
    machine-readable statement of how much it examined, which is the shape of
    evidence issue #1658 exists to remove.
    """
    print(
        f"examined={files} files, {fences} fences, {changed_line_count} changed-lines "
        f"(source: {source}); findings={findings}"
    )


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Lint changed shell fences and script array expansions (WS007, Bash 3.2). Existing script lines are excluded in diff mode; --all includes them. Against a base without sync-manifest.yaml (a consumer's first release), WS007 skips files the HEAD manifest marks always_sync.",
    )
    parser.add_argument("--base-ref", default="origin/develop")
    parser.add_argument(
        "--input",
        "--diff-file",
        dest="input_file",
        help="Read a UNIFIED DIFF from this file instead of running git diff. This is not a path list.",
    )
    parser.add_argument("--all", action="store_true")
    parser.add_argument(
        "--allow-empty",
        action="store_true",
        help="Exit 0 when the diff under examination is empty instead of failing closed.",
    )
    args = parser.parse_args()
    if args.all:
        source = "all"
        changed = {str(path): set(range(1, len(path.read_text(encoding="utf-8").splitlines()) + 1)) for root in ROOTS for path in markdown_paths(root)}
        changed.update({str(path): set(range(1, len(path.read_text(encoding="utf-8").splitlines()) + 1)) for path in Path("scripts").rglob("*.sh") if not in_test_fixtures(str(path))})
    else:
        source = "input" if args.input_file else f"base-ref {args.base_ref}"
        try:
            diff = diff_text(args.base_ref, args.input_file)
        except (OSError, RuntimeError) as error:
            emit_summary(0, 0, 0, source, 0)
            print(f"ERROR: {error}", file=sys.stderr)
            return 2
        # Issue #1658: a run that examined nothing must never be mistaken for a
        # clean run. Classify the input before parsing it — a path list, a
        # malformed diff, and an empty diff all parse to an empty changed map,
        # but they are different failures and only one of them is ever
        # legitimate.
        shape = diff_shape(diff)
        if shape == "not_a_diff":
            emit_summary(0, 0, 0, source, 0)
            print(
                f"ERROR: --input/--diff-file expects a unified diff; {args.input_file!r} contains "
                "text that is not one — either the whole file, or the lines before its first "
                "`diff --git` header, carry no hunk and no `+++` target header. Produce it with "
                "`git diff --unified=0 <base>...HEAD`, or use --base-ref to let this script run "
                "git diff itself.",
                file=sys.stderr,
            )
            return 2
        if shape == "unparseable":
            emit_summary(0, 0, 0, source, 0)
            print(
                f"ERROR: the diff under examination (source: {source}) has a record this parser "
                "cannot read: a hunk header with no `+++ b/<path>` target header to attribute it to, "
                "a target header that comes after the hunk it should introduce, a target header "
                "with no hunk behind it, or a `diff --git` header with neither and no "
                "mode/index/rename/binary metadata behind it. Produce it with "
                "`git diff --unified=0 <base>...HEAD` and keep the default a/ and b/ prefixes.",
                file=sys.stderr,
            )
            return 2
        if shape == "empty" and not args.allow_empty:
            emit_summary(0, 0, 0, source, 0)
            print(
                f"ERROR: the diff under examination is empty (source: {source}); nothing was examined, "
                "so this run is not evidence that WS rules pass.",
                file=sys.stderr,
            )
            if not args.input_file:
                print(
                    f"HINT: --base-ref diffs committed history ({args.base_ref}...HEAD), so uncommitted "
                    "work is invisible to it. Commit first, or check that the base ref exists and is "
                    "fetched.",
                    file=sys.stderr,
                )
            else:
                print(
                    f"HINT: {args.input_file!r} produced no diff content.",
                    file=sys.stderr,
                )
            print("Pass --allow-empty if an empty diff is genuinely expected here.", file=sys.stderr)
            return 2
        changed = changed_lines(diff)
    findings: list[Finding] = []
    fences = 0
    for path, lines in sorted(changed.items()):
        path_findings, path_fences = lint(path, lines)
        findings.extend(path_findings)
        fences += path_fences
    # Issue #2015: against a base without the template, every inherited
    # template line is an added line. WS007 then skips files the HEAD manifest
    # marks always_sync; the repository's own files, and every other rule,
    # are checked as before.
    if not args.all and not args.input_file and findings and base_lacks_template(args.base_ref):
        matcher, reason = template_owned_matcher()
        if matcher is None:
            print(
                f"NOTE: the base ({args.base_ref}) has no {SYNC_MANIFEST}, but {reason}; "
                "WS007 exempts no inherited template file.",
                file=sys.stderr,
            )
        else:
            inherited = [f for f in findings if f.rule == "WS007" and matcher(f.path)]
            if inherited:
                findings = [f for f in findings if not (f.rule == "WS007" and matcher(f.path))]
                print(
                    f"NOTE: the base ({args.base_ref}) has no {SYNC_MANIFEST}, so template files read as new. "
                    f"WS007 skipped {len(inherited)} finding(s) in "
                    f"{len({f.path for f in inherited})} template-owned (always_sync) file(s); "
                    "run --all to list them.",
                    file=sys.stderr,
                )
    for finding in findings:
        print(f"{finding.path}:{finding.line}: {finding.rule}: {finding.message}")
    emit_summary(
        len(changed),
        fences,
        sum(len(lines) for lines in changed.values()),
        source,
        len(findings),
    )
    if not changed:
        print(
            "NOTE: no in-scope guidance file changed in this diff, so no WS rule ran. "
            "Exit 0 here means 'nothing to check', not 'checks passed'.",
            file=sys.stderr,
        )
    return 1 if findings else 0


if __name__ == "__main__":
    raise SystemExit(main())
