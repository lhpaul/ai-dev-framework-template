#!/usr/bin/env python3
"""Lint risky shell patterns in newly added workflow script lines.

The checker intentionally operates on added diff lines by default. It prevents
new risky patterns without turning existing historical debt into an immediate
repository-wide failure.
"""

from __future__ import annotations

import argparse
import re
import shlex
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable


CHECKED_PATH = re.compile(r"^scripts/development-workflow/.*\.sh$")
TEST_PATH = re.compile(r"^scripts/(?:.*/)?tests/.*\.sh$")
SUPPRESSION_DIRECTIVE = re.compile(
    r"\bworkflow-shell-guard:\s*allow\s+(SH\d{3})\b"
)
CRITICAL_COMMANDS = re.compile(r"\b(?:gh|git|curl|haystack)\b")
ASSIGNMENT_MASKING = re.compile(
    r"^\s*(?:local|declare|export)\s+[A-Za-z_][A-Za-z0-9_]*=\$\("
)
GREP_PREFIXES = ("fix/", "feature/", "feat/", "refactor/", "hotfix/")


@dataclass
class AddedLine:
    path: str
    line: int
    content: str
    is_added: bool = True
    first_added_line: int | None = None


@dataclass
class Finding:
    rule: str
    path: str
    line: int
    message: str
    content: str


def run_git_diff(base_ref: str) -> str:
    result = subprocess.run(
        [
            "git",
            "diff",
            "--unified=2147483647",
            f"{base_ref}...HEAD",
            "--",
            "scripts",
        ],
        check=False,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if result.returncode != 0:
        sys.stderr.write(result.stderr)
        raise SystemExit(result.returncode)
    return result.stdout


def parse_added_lines(diff_text: str) -> list[AddedLine]:
    added: list[AddedLine] = []
    current_path = ""
    new_line = 0

    for raw_line in diff_text.splitlines():
        if raw_line.startswith("+++ b/"):
            current_path = raw_line[6:]
            continue

        hunk = re.match(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@", raw_line)
        if hunk:
            new_line = int(hunk.group(1)) - 1
            continue

        if raw_line.startswith("+") and not raw_line.startswith("+++"):
            new_line += 1
            if current_path and (CHECKED_PATH.match(current_path) or TEST_PATH.match(current_path)):
                added.append(AddedLine(current_path, new_line, raw_line[1:]))
            continue

        if raw_line.startswith(" ") or raw_line == "":
            new_line += 1
            if raw_line.startswith(" ") and TEST_PATH.match(current_path):
                added.append(AddedLine(current_path, new_line, raw_line[1:], is_added=False))

    return added


def lint_added_lines(lines: Iterable[AddedLine]) -> list[Finding]:
    lines = list(lines)
    findings: list[Finding] = []

    # Existing rules retain their added-workflow-line scope and joining behavior.
    workflow_additions = [
        line for line in lines if line.is_added and CHECKED_PATH.match(line.path)
    ]
    for line in logical_lines(workflow_additions):
        stripped = line.content.strip()
        if stripped and not stripped.startswith("#"):
            findings.extend(lint_logical_line(line))

    # Only SH006 sees unchanged context, to reconstruct partially edited commands.
    for line in logical_lines(lines, join_comment_lines=False):
        if not line.is_added or not TEST_PATH.match(line.path):
            continue
        if not line.content.strip() or line.content.lstrip().startswith("#"):
            continue
        if not has_suppression(line, "SH006") and has_pipe_quiet_grep(line.content):
            findings.append(
                Finding(
                    rule="SH006",
                    path=line.path,
                    line=line.first_added_line or line.line,
                    message=(
                        "pipe-fed quiet grep can cause SIGPIPE under pipefail; "
                        "use a here-string/file input or consuming grep with "
                        "stdout redirected to /dev/null"
                    ),
                    content=line.content,
                )
            )
    return findings


def has_suppression(line: AddedLine, rule: str) -> bool:
    return any(
        match == rule
        for match in SUPPRESSION_DIRECTIVE.findall(line.content)
    )


def lint_logical_line(line: AddedLine) -> list[Finding]:
    findings: list[Finding] = []
    content = line.content

    if not has_suppression(line, "SH001") and CRITICAL_COMMANDS.search(content) and "|| true" in content:
        findings.append(
            Finding(
                rule="SH001",
                path=line.path,
                line=line.line,
                message=(
                    "critical command failure is suppressed with `|| true`; "
                    "handle the expected failure explicitly or add an inline "
                    "`# workflow-shell-guard: allow SH001 - <reason>` suppression"
                ),
                content=content,
            )
        )

    sh002_triggered = not has_suppression(line, "SH002") and ASSIGNMENT_MASKING.search(content)
    if sh002_triggered:
        findings.append(
            Finding(
                rule="SH002",
                path=line.path,
                line=line.line,
                message=(
                    "command substitution inside local/declare/export can mask "
                    "failures; split the declaration and assignment"
                ),
                content=content,
            )
        )

    if not sh002_triggered and not has_suppression(line, "SH003") and is_unguarded_jq_r_assignment(content):
        findings.append(
            Finding(
                rule="SH003",
                path=line.path,
                line=line.line,
                message=(
                    "`jq -r` feeds control flow without `-e` or an explicit "
                    "exit-code guard; add `-e` or check the assignment result"
                ),
                content=content,
            )
        )

    if not has_suppression(line, "SH004") and has_unanchored_branch_prefix_grep(content):
        findings.append(
            Finding(
                rule="SH004",
                path=line.path,
                line=line.line,
                message=(
                    "unanchored branch-prefix grep can match substrings such "
                    "as `hotfix/`; anchor the prefix or use a case statement"
                ),
                content=content,
            )
        )

    if not has_suppression(line, "SH005") and re.search(r"^\s*(?:local|declare)\s+-A\b", content):
        findings.append(
            Finding(
                rule="SH005",
                path=line.path,
                line=line.line,
                message=(
                    "bash 4 associative arrays are unsupported here; use "
                    "parallel indexed arrays instead"
                ),
                content=content,
            )
        )

    return findings


def grep_has_quiet_option(arguments: str) -> bool:
    """Read only grep's option prefix, not pattern text or later commands."""
    lexer = shlex.shlex(arguments, posix=True, punctuation_chars="|;&()<>")
    lexer.whitespace_split = True
    short_arguments = set("efmABCDd")
    long_arguments = {
        "--regexp", "--file", "--max-count", "--after-context",
        "--before-context", "--context", "--devices", "--directories",
        "--label", "--include", "--exclude", "--exclude-from", "--exclude-dir",
        "--binary-files",
    }
    try:
        for token in lexer:
            if token == "--" or not token.startswith("-") or token == "-":
                break
            if token in {"--quiet", "--silent"}:
                return True
            if token in long_arguments:
                next(lexer, "")
            elif token.startswith("--"):
                continue
            else:
                for index, flag in enumerate(token[1:], 1):
                    if flag == "q":
                        return True
                    if flag in short_arguments:
                        if index == len(token) - 1:
                            next(lexer, "")
                        break
    except ValueError:
        # Added lines may be fragments of shell/fixture text. Do not crash.
        pass
    return False


def has_pipe_quiet_grep(content: str) -> bool:
    """Recognize pipe-fed quiet grep without claiming a full shell parse."""
    for consumer in re.finditer(r"(?<!\|)\|(?!\|)\s*grep\b", content):
        if grep_has_quiet_option(content[consumer.end():]):
            return True
    return False


def is_unguarded_jq_r_assignment(content: str) -> bool:
    if not re.search(
        r"^\s*(?:(?:local|declare|export)\s+)?[A-Za-z_][A-Za-z0-9_]*=\$\(",
        content,
    ):
        return False
    jq_match = re.search(r"\bjq\b", content)
    if not jq_match:
        return False

    jq_segment = content[jq_match.start() :]
    try:
        tokens = shlex.split(jq_segment, posix=True)
    except ValueError:
        return False

    jq_index = next((index for index, token in enumerate(tokens) if token == "jq"), -1)
    if jq_index == -1:
        return False

    shell_operators = {"||", "&&", "|", ";", "(", ")", "<<<", "<<", "<", ">", ">>"}
    command_tokens: list[str] = []
    for token in tokens[jq_index + 1 :]:
        if token in shell_operators:
            break
        command_tokens.append(token)

    flag_tokens: list[str] = []
    index = 0
    while index < len(command_tokens):
        token = command_tokens[index]
        next_token = command_tokens[index + 1] if index + 1 < len(command_tokens) else ""
        if token == "--":
            index += 1
            break
        if token in {"-r", "-e", "--exit-status", "-n", "--raw-input", "--null-input"}:
            if token in {"-e", "--exit-status"} and (not next_token or next_token in shell_operators):
                break
            flag_tokens.append(token)
            index += 1
            continue
        if token.startswith("-") and not token.startswith("--") and "r" in token[1:]:
            flag_tokens.append(token)
            index += 1
            continue
        if token.startswith("-") and not token.startswith("--") and "e" in token[1:]:
            flag_tokens.append(token)
            index += 1
            continue
        break

    has_raw_output = any(
        token == "-r"
        or (
            token.startswith("-")
            and not token.startswith("--")
            and "r" in token[1:]
        )
        for token in flag_tokens
    )
    if not has_raw_output:
        return False

    has_exit_status_guard = any(
        token == "-e"
        or token == "--exit-status"
        or (
            token.startswith("-")
            and not token.startswith("--")
            and "e" in token[1:]
        )
        for token in flag_tokens
    )
    if has_exit_status_guard:
        return False

    has_shell_level_guard = any(
        token == "||" for token in tokens[jq_index + 1 + len(command_tokens) :]
    )
    if has_shell_level_guard:
        return False

    return True


def has_unanchored_branch_prefix_grep(content: str) -> bool:
    if "grep" not in content:
        return False

    # Inspect grep pattern tokens after the command. This avoids treating
    # anchors that appear earlier in the same regex as missing just because
    # they are separated from the branch prefix by more than a few characters,
    # and it also handles attached-argument forms such as `--regexp=fix/foo`.
    grep_match = re.search(r"\bgrep\b", content)
    if not grep_match:
        return False

    try:
        tokens = shlex.split(content[grep_match.start() :], posix=True)
    except ValueError:
        return False

    grep_index = next((index for index, token in enumerate(tokens) if token == "grep"), -1)
    if grep_index == -1:
        return False

    shell_operators = {"||", "&&", "|", ";", "(", ")", "<<<", "<<", "<", ">", ">>"}
    command_tokens: list[str] = []
    for token in tokens[grep_index + 1 :]:
        if token in shell_operators:
            break
        command_tokens.append(token)

    patterns: list[str] = []
    first_bare_pattern = ""
    consume_next = False
    for token in command_tokens:
        if consume_next:
            patterns.append(token)
            consume_next = False
            continue
        if token in {"-e", "--regexp"}:
            consume_next = True
            continue
        if token == "-P":
            consume_next = True
            continue
        if token.startswith("--regexp="):
            patterns.append(token.split("=", 1)[1])
            continue
        if token.startswith("-e") and token != "-e":
            patterns.append(token[2:])
            continue
        if token.startswith("-P") and token != "-P":
            patterns.append(token[2:])
            continue
        if token.startswith("-"):
            continue
        if not first_bare_pattern:
            first_bare_pattern = token

    if not patterns and first_bare_pattern:
        patterns.append(first_bare_pattern)

    if not patterns:
        return False

    for pattern in patterns:
        pattern = pattern.strip("'\"")
        for prefix in GREP_PREFIXES:
            idx = pattern.find(prefix)
            if idx == -1:
                continue
            if "^" not in pattern[:idx]:
                return True
    return False


def has_shell_comment(content: str) -> bool:
    """Locate an unquoted comment at a shell word boundary."""
    quote = ""
    escaped = False
    word_start = True
    for char in content:
        if escaped:
            escaped = False
            word_start = False
        elif quote == "'":
            if char == "'":
                quote = ""
        elif char == "\\":
            escaped = True
        elif quote:
            if char == quote:
                quote = ""
        elif char in {"'", '"'}:
            quote = char
            word_start = False
        elif char == "#" and word_start:
            return True
        else:
            word_start = char.isspace() or char in ";|&()<>"
    return False


def logical_lines(
    lines: Iterable[AddedLine], *, join_comment_lines: bool = True
) -> list[AddedLine]:
    combined: list[AddedLine] = []
    pending: AddedLine | None = None
    pending_end_line = 0

    for line in lines:
        if pending is None:
            pending = line
            pending_end_line = line.line
        else:
            previous_continues = pending.content.rstrip().endswith("\\")
            same_file = pending.path == line.path
            consecutive = line.line == pending_end_line + 1
            if previous_continues and same_file and consecutive:
                first_added = pending.first_added_line
                if first_added is None and pending.is_added:
                    first_added = pending.line
                if first_added is None and line.is_added:
                    first_added = line.line
                pending = AddedLine(
                    pending.path,
                    pending.line,
                    f"{pending.content.rstrip()[:-1]} {line.content.strip()}",
                    is_added=pending.is_added or line.is_added,
                    first_added_line=first_added,
                )
                pending_end_line = line.line
            else:
                combined.append(pending)
                pending = line
                pending_end_line = line.line

        # A backslash inside a shell comment does not escape the newline.
        # Keep legacy joining for SH001–SH005; SH006 includes diff context.
        if pending.content.rstrip().endswith("\\") and (
            join_comment_lines or not has_shell_comment(pending.content)
        ):
            continue

        combined.append(pending)
        pending = None
        pending_end_line = 0

    if pending is not None:
        combined.append(pending)

    return combined


def format_findings(findings: list[Finding]) -> str:
    output = [
        "workflow-shell-guard-lint found risky added shell lines:",
        "",
    ]
    for finding in findings:
        output.append(f"{finding.path}:{finding.line}: {finding.rule}: {finding.message}")
        output.append(f"  {finding.content.strip()}")
    output.append("")
    output.append("See scripts/lint/README.md for suppression guidance.")
    return "\n".join(output)


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Lint risky added workflow lines and pipe-fed quiet grep in shell tests."
    )
    parser.add_argument(
        "--base-ref",
        default="origin/develop",
        help="base ref used for git diff mode (default: origin/develop)",
    )
    parser.add_argument(
        "--diff-file",
        help="read a unified diff from this file instead of invoking git diff",
    )
    args = parser.parse_args()

    if args.diff_file:
        diff_text = Path(args.diff_file).read_text(encoding="utf-8")
    else:
        diff_text = run_git_diff(args.base_ref)

    findings = lint_added_lines(parse_added_lines(diff_text))
    if findings:
        print(format_findings(findings), file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
