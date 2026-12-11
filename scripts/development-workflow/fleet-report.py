#!/usr/bin/env python3
"""fleet-report.py — one Fleet report from a run's terminal condition (#1744).

Spec and plan:
docs/specs/developments/20261211094045_1744-structured-fleet-reports/
The canonical workflow contract is Protocol 91 Step 6, "Fleet report
(sessions started by Fleet)". Run through fleet-report.sh, which starts this
module as ``python3 -I -B``.

Two subcommands:

  check --input <report.json> [--form structured|prose] [--full-report <file>]
  send  --input <report.json> --full-report <file> --form structured|prose
        [--project <fleet-project>] [--repo-root <dir>]

``check`` validates the input, runs the secret check and prints the payload it
would send; it writes no file and runs no command other than the secret check.
``send`` runs the plan's D8 steps: keep the full report under the Git common
directory, send one report through ``fleet notify``, retry once with a shorter
report when Fleet refuses one as too long, and print the outcome.

Standard library only. The module reads no environment variable other than
PATH (to find ``fleet`` and ``git``), HOME (to show the kept file with ``~``)
and the test-only FLEET_REPORT_SEND_TIMEOUT, and never reads workflow
configuration. Every length is counted in UTF-16 code units, as Fleet counts.
"""

from __future__ import annotations

import json
import os
import re
import secrets
import shutil
import signal
import subprocess
import sys
import time
import unicodedata
from dataclasses import dataclass, field
from typing import Any, Optional

HERE = os.path.dirname(os.path.abspath(__file__))
SANITIZER = os.path.join(HERE, "workflow-config-resolver.py")

# ── Row table (plan D3; Protocol 91 Step 6 copies it) ───────────────────────
# key, state label, needs the operator, options allowed, batch count label
ROWS = (
    ("done", "Done", False, False, "done"),
    ("review", "Ready for your review", True, False, "to review"),
    ("blocked", "Blocked", True, False, "blocked"),
    ("decision", "Needs a decision", True, True, "need a decision"),
    ("escalated", "Escalated", True, True, "escalated"),
    ("not_started", "Not started", True, False, "not started"),
    ("stopped", "Stopped", True, True, "stopped"),
)
ROW_KEYS = tuple(row[0] for row in ROWS)
ROW_INDEX = {row[0]: index for index, row in enumerate(ROWS)}
ROW_LABEL = {row[0]: row[1] for row in ROWS}
ROW_NEEDS_OPERATOR = {row[0]: row[2] for row in ROWS}
ROW_OPTIONS_ALLOWED = {row[0]: row[3] for row in ROWS}
ROW_COUNT_LABEL = {row[0]: row[4] for row in ROWS}

# ── Limits (plan D4, D5, D6) ────────────────────────────────────────────────
FIELD_LIMIT = 200
REASON_LIMIT = 400
LABEL_LIMIT = 40
HARD_LIMIT = 3900
LINKS_MAX = 5
LINKS_BLOCK_MAX = 280
OPTIONS_MAX = 3
MARK = "(see full report)"
CUT_MARK = " " + MARK
LINKS_HEADER = "\n\nLinks:"
KEPT_FOLDER = "workflow-fleet-reports"
CHECK_LOCATION = "~/.git/workflow-fleet-reports/check.md"
SECRET_CHECK_TIMEOUT = 10
DEFAULT_SEND_TIMEOUT = 60.0

# ── Outcomes (spec Statuses; plan D8) ───────────────────────────────────────
OUTCOME_LABELS = {
    "structured": "Structured report sent",
    "prose": "Prose report sent",
    "shortened": "Shorter report sent",
    "not_delivered": "Fleet report not delivered",
    "not_applicable": "Not under Fleet",
}
REASON_SECRET = "the report looked like it held a secret, so it was neither kept nor sent"
REASON_KEEP = "the full report could not be kept on this machine"
REASON_INVALID = "the report input or project name was not valid"
REASON_NO_COMMAND = "the Fleet command is not available"
REASON_TOO_BIG = "the report could not be made short enough"
REASON_TIMEOUT = "Fleet did not answer in time"
REASON_NOT_SENT = "Fleet did not send it"
REASON_FAILED = "the Fleet command failed"
REASON_REFUSED_TWICE = "Fleet refused both the report and its shorter retry"
REASON_INTERNAL = "the report helper hit an unexpected error"

ITEM_KEYS = ("scope", "row", "detail", "blocker", "options", "recommendation", "reason", "links")
BATCH_KEYS = ("scope", "reason", "links", "items")
BATCH_ITEM_KEYS = ("row", "blocker", "links")
KNOWN_KEYS = frozenset(ITEM_KEYS + BATCH_KEYS + ("url", "label"))

PROJECT_RE = re.compile(r"[a-z][a-z0-9-]{0,63}")

USAGE = """usage: fleet-report.sh check --input <report.json> [--form structured|prose] [--full-report <file>]
       fleet-report.sh send  --input <report.json> --full-report <file> --form structured|prose
                             [--project <fleet-project>] [--repo-root <dir>]"""


# ── Counting and cutting (plan D4) ──────────────────────────────────────────


def utf16_len(text: str) -> int:
    """Length in UTF-16 code units, as JavaScript ``.length`` counts."""
    return len(text) + sum(1 for char in text if ord(char) > 0xFFFF)


def cut_units(text: str, budget: int) -> str:
    """Longest prefix of ``text`` within ``budget`` UTF-16 units.

    Python strings hold code points, so a cut between two code points never
    splits a surrogate pair.
    """
    total = 0
    for index, char in enumerate(text):
        width = 2 if ord(char) > 0xFFFF else 1
        if total + width > budget:
            return text[:index]
        total += width
    return text


# ── Text rules (plan D2, D4) ────────────────────────────────────────────────

LINE_BREAK_RE = re.compile(r"\r\n|\r|\n")

# JavaScript trim(): Python str.isspace() minus U+001C-U+001F and U+0085,
# plus U+FEFF (plan D4). Spelled out so it never depends on the Python version.
JS_WHITESPACE = (
    "\t\n\x0b\x0c\r \xa0 "
    + "".join(chr(code) for code in range(0x2000, 0x200B))
    + "    　﻿"
)

FLEET_ADDRESS_RE = re.compile(r"https?://|\bt\.me\b", re.IGNORECASE | re.ASCII)
URL_TOKEN_RE = re.compile(r"https?://\S*", re.IGNORECASE)
TME_TOKEN_RE = re.compile(r"\S*\bt\.me\b\S*", re.IGNORECASE | re.ASCII)
TRAILING_PUNCTUATION = ".,;:!?)]}'\""

GITHUB_URL_RE = re.compile(
    r"https://github\.com/([A-Za-z0-9-]{1,39})/([A-Za-z0-9._-]{1,100})/(pull|issues)/([1-9][0-9]{0,9})"
)
OWNER_RE = re.compile(r"[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}")
LABEL_PUNCTUATION = " _-#()',!?"

SNAKE_CODE_RE = re.compile(r"(?<![A-Za-z0-9_])[A-Za-z0-9]+(?:_[A-Za-z0-9]+)+(?![A-Za-z0-9_])(?!#[0-9])")
SCRIPT_NAME_RE = re.compile(r"[A-Za-z0-9_./-]*[A-Za-z0-9_-]\.(?:sh|py)(?![A-Za-z0-9_])")
LABEL_NAME_RE = re.compile(
    r"(?<![A-Za-z0-9-])(?:ready-for-human-review|needs-fixes|ready-for-regression|reviewer-failed"
    r"|multi-issue-intentional)(?![A-Za-z0-9-])|integration-branch:",
    re.IGNORECASE,
)


def collapse_breaks(text: str) -> str:
    """Each ``\\r\\n``, ``\\r`` or ``\\n`` becomes one space (plan D2).

    U+0085, U+2028 and U+2029 are not line breaks here: Fleet splits lines on
    ``\\n`` only.
    """
    return LINE_BREAK_RE.sub(" ", text)


def js_trim(text: str) -> str:
    return text.strip(JS_WHITESPACE)


def js_trim_start(text: str) -> str:
    return text.lstrip(JS_WHITESPACE)


def fleet_offense(text: str) -> int:
    """Index of the first thing Fleet's web-address check rejects, or -1.

    Mirrors Fleet's ``hasLinkOrSlashLine``: ``https?://`` or a whole-word
    ``t.me`` anywhere, or a line whose trimmed text starts with ``/``.
    """
    best = -1
    match = FLEET_ADDRESS_RE.search(text)
    if match:
        best = match.start()
    offset = 0
    for line in text.split("\n"):
        if js_trim_start(line).startswith("/"):
            if best < 0 or offset < best:
                best = offset
            break
        offset += len(line) + 1
    return best


def passes_fleet_check(text: str) -> bool:
    return fleet_offense(text) < 0


@dataclass(frozen=True)
class GitHubRef:
    owner: str
    repo: str
    kind: str
    number: str

    @property
    def url(self) -> str:
        return f"https://github.com/{self.owner}/{self.repo}/{self.kind}/{self.number}"

    @property
    def reference(self) -> str:
        return f"{self.repo}#{self.number}"

    @property
    def link_text(self) -> str:
        return f"{'PR' if self.kind == 'pull' else 'Issue'} {self.repo}#{self.number}"


def parse_github_url(value: Any) -> Optional[GitHubRef]:
    """Fleet's one accepted link shape (plan D5), or None."""
    if not isinstance(value, str):
        return None
    match = GITHUB_URL_RE.fullmatch(value)
    if match is None:
        return None
    owner, repo, kind, number = match.groups()
    if OWNER_RE.fullmatch(owner) is None or repo in (".", ".."):
        return None
    return GitHubRef(owner, repo, kind, number)


def sanitize_text(text: str) -> str:
    """Apply the plan D4 web-address rules, in order, before any cut.

    1. A GitHub pull request or issue URL becomes ``<repo>#<number>``.
    2. Any other ``https?://`` token, or a token holding a whole-word ``t.me``,
       becomes ``(see full report)``.
    3. A line whose first non-whitespace character is ``/`` loses its leading
       whitespace and gains the prefix ``- ``.
    """

    def replace_url(match: "re.Match[str]") -> str:
        token = match.group(0)
        core = token.rstrip(TRAILING_PUNCTUATION)
        tail = token[len(core):]
        ref = parse_github_url(core)
        return (ref.reference if ref else MARK) + tail

    text = URL_TOKEN_RE.sub(replace_url, text)
    text = TME_TOKEN_RE.sub(MARK, text)
    lines = []
    for line in text.split("\n"):
        stripped = js_trim_start(line)
        lines.append("- " + stripped if stripped.startswith("/") else line)
    return "\n".join(lines)


def cut_with_mark(text: str, limit: int) -> str:
    """Cut ``text`` so it plus `` (see full report)`` fits ``limit``.

    The result passes Fleet's check: a cut that creates a match (``t.mex`` cut
    to ``t.me``) is cut back to before the match and checked again.
    """
    head = cut_units(text, max(limit - utf16_len(CUT_MARK), 0))
    while True:
        candidate = head + CUT_MARK if head else MARK
        offense = fleet_offense(candidate)
        if offense < 0:
            return candidate
        head = head[:offense] if offense < len(head) else head[:-1]


def cut_field(text: str, limit: int) -> str:
    """A sanitized field within ``limit`` that passes Fleet's check."""
    if utf16_len(text) <= limit and passes_fleet_check(text):
        return text
    return cut_with_mark(text, limit)


def internal_codes(text: str) -> list[tuple[str, str]]:
    """Internal codes that must not reach a state or blocker (plan D4, BR-5)."""
    found: list[tuple[str, str]] = []
    for match in SNAKE_CODE_RE.finditer(text):
        found.append(("an internal code", match.group(0)))
    for match in SCRIPT_NAME_RE.finditer(text):
        found.append(("a script name", match.group(0)))
    for match in LABEL_NAME_RE.finditer(text):
        found.append(("a workflow label name", match.group(0)))
    return found


def label_allowed(label: str) -> bool:
    """Fleet's label rule: letters, numbers and `` _-#()',!?`` only."""
    return bool(label) and all(
        unicodedata.category(char)[0] in "LN" or char in LABEL_PUNCTUATION for char in label
    )


def accept_label(value: Any) -> Optional[str]:
    """A label cut per D4 and kept only when it passes Fleet's label rule."""
    if not isinstance(value, str):
        return None
    label = js_trim(value)
    if not label:
        return None
    label = js_trim(cut_field(label, LABEL_LIMIT))
    return label if label_allowed(label) else None


# ── Links (plan D5) ─────────────────────────────────────────────────────────


@dataclass(frozen=True)
class Link:
    ref: GitHubRef
    label: Optional[str]

    def payload(self) -> Any:
        if self.label is None:
            return self.ref.url
        return {"url": self.ref.url, "label": self.label}

    def block_line(self) -> str:
        return "\n" + self.ref.link_text + ("" if self.label is None else " · " + self.label)


def parse_links(entries: list) -> tuple[list[Link], int]:
    """Keep at most five valid, unique links in order; count every other entry.

    Mirrors Fleet's ``parseReportLinks``: an invalid entry, a duplicate
    (case-insensitive URL) and a valid entry past the cap are each dropped and
    counted.
    """
    links: list[Link] = []
    seen: set[str] = set()
    dropped = 0
    for entry in entries:
        url: Any = None
        label: Any = None
        if isinstance(entry, str):
            url = entry
        elif isinstance(entry, dict):
            url = entry.get("url")
            label = entry.get("label")
        ref = parse_github_url(url)
        if ref is None or ref.url.lower() in seen or len(links) >= LINKS_MAX:
            dropped += 1
            continue
        seen.add(ref.url.lower())
        links.append(Link(ref, accept_label(label)))
    return links, dropped


def links_block(links: list[Link]) -> str:
    """Fleet's links block: a line that would pass 280 units is left out."""
    if not links:
        return ""
    text = LINKS_HEADER
    for link in links:
        line = link.block_line()
        if utf16_len(text) + utf16_len(line) > LINKS_BLOCK_MAX:
            continue
        text += line
    return "" if text == LINKS_HEADER else text


# ── Validation (plan D2, D3, D4) ────────────────────────────────────────────


@dataclass
class Problem:
    field: str
    message: str
    detail: Optional[str] = None

    def render(self, secret_fields: set[str]) -> str:
        text = f"{self.field}: {self.message}" if self.field else self.message
        if self.detail is not None and self.field not in secret_fields:
            text += f" ({self.detail})"
        return collapse_breaks(text)


@dataclass
class Report:
    scope: str
    state: str
    blocker_lines: list[str]
    options: list[str]
    recommendation: Optional[str]
    reason_text: str
    links: list[Link]
    links_dropped: int


def _unsendable(text: str) -> bool:
    return "\x00" in text or any(0xD800 <= ord(char) <= 0xDFFF for char in text)


def _text(value: Any, name: str, problems: list[Problem], required: bool = False) -> Optional[str]:
    """One text value: line breaks collapsed and trimmed; None when absent."""
    if value is None:
        if required:
            problems.append(Problem(name, "is required"))
        return None
    if not isinstance(value, str):
        problems.append(Problem(name, "must be a string"))
        return None
    if _unsendable(value):
        problems.append(Problem(name, "holds a character that cannot be sent"))
        return None
    text = js_trim(collapse_breaks(value))
    if required and not text:
        problems.append(Problem(name, "must not be blank"))
    return text


def _unknown_keys(obj: dict, allowed: tuple, accepted_elsewhere: tuple, prefix: str,
                  where: str, problems: list[Problem]) -> None:
    """A key of another scope is named; an unknown key never is (it could hold anything)."""
    unknown = 0
    for key in obj:
        if key in allowed:
            continue
        if key in accepted_elsewhere:
            problems.append(Problem(f"{prefix}{key}", f"is not accepted in {where}"))
        else:
            unknown += 1
    if unknown:
        where_name = prefix.rstrip(".") or "the input"
        problems.append(Problem("", f"{where_name} holds {unknown} unknown key(s); allowed keys: "
                                + ", ".join(allowed)))


def _codes(text: str, name: str, problems: list[Problem]) -> None:
    for kind, token in internal_codes(text):
        problems.append(Problem(name, f"holds {kind}; reword it in plain words", token))


def _row(value: Any, name: str, problems: list[Problem]) -> Optional[str]:
    if value is None:
        problems.append(Problem(name, "is required"))
        return None
    if not isinstance(value, str) or value not in ROW_INDEX:
        problems.append(Problem(name, "is not a known row; use " + ", ".join(ROW_KEYS)))
        return None
    return value


def _blocker(value: Any, row: Optional[str], name: str, problems: list[Problem]) -> Optional[str]:
    text = _text(value, name, problems)
    if row is None:
        return text or None
    if ROW_NEEDS_OPERATOR[row]:
        if not text:
            problems.append(Problem(name, "is required for this row and must not be blank"))
            return None
        return text
    if text:
        problems.append(Problem(name, "must be absent or blank for this row"))
    return None


def _links_list(value: Any, name: str, problems: list[Problem]) -> list:
    if value is None:
        return []
    if not isinstance(value, list):
        problems.append(Problem(name, "must be a list"))
        return []
    return value


def _blocker_line(text: str, name: str, problems: list[Problem]) -> str:
    clean = sanitize_text(text)
    _codes(clean, name, problems)
    return cut_field(clean, FIELD_LIMIT)


def validate_input(data: Any) -> tuple[list[Problem], Optional[Report]]:
    """Validate one D2 input and build its report fields, or list problems."""
    problems: list[Problem] = []
    if not isinstance(data, dict):
        return [Problem("", "the input must be one JSON object")], None
    scope = data.get("scope")
    if scope not in ("item", "batch"):
        problems.append(Problem("scope", "is required and must be item or batch"))
        return problems, None
    if scope == "item":
        report = _validate_item(data, problems)
    else:
        report = _validate_batch(data, problems)
    return problems, (report if not problems else None)


def _validate_item(data: dict, problems: list[Problem]) -> Optional[Report]:
    _unknown_keys(data, ITEM_KEYS, BATCH_KEYS, "", "an item report", problems)
    row = _row(data.get("row"), "row", problems)
    detail = _text(data.get("detail"), "detail", problems)
    blocker = _blocker(data.get("blocker"), row, "blocker", problems)
    reason = _text(data.get("reason"), "reason", problems, required=True)
    raw_links = _links_list(data.get("links"), "links", problems)

    options_raw = data.get("options")
    options: list[str] = []
    if options_raw is not None:
        if row is not None and not ROW_OPTIONS_ALLOWED[row]:
            problems.append(Problem("options", "are not allowed for this row"))
        if not isinstance(options_raw, list):
            problems.append(Problem("options", "must be a list"))
        elif not 1 <= len(options_raw) <= OPTIONS_MAX:
            problems.append(Problem("options", f"must hold one to {OPTIONS_MAX} entries"))
        else:
            for index, value in enumerate(options_raw):
                text = _text(value, f"options[{index}]", problems, required=True)
                if text is not None:
                    options.append(text)
            if len({option for option in options}) != len(options):
                problems.append(Problem("options", "must not repeat an option"))

    recommendation = _text(data.get("recommendation"), "recommendation", problems)
    if recommendation:
        if options_raw is None:
            problems.append(Problem("recommendation", "is allowed only with options"))
        elif options and recommendation not in options:
            problems.append(Problem("recommendation", "must repeat one option exactly"))
    else:
        recommendation = None

    state = ROW_LABEL[row] if row else ""
    if detail:
        clean_detail = sanitize_text(detail)
        _codes(clean_detail, "detail", problems)
        state = f"{state}: {detail}"
    state = cut_field(sanitize_text(state), FIELD_LIMIT)
    blocker_lines = [_blocker_line(blocker, "blocker", problems)] if blocker else []
    out_options = [cut_field(sanitize_text(option), FIELD_LIMIT) for option in options]
    if len({js_trim(option) for option in out_options}) != len(out_options):
        problems.append(Problem("options", "become equal once shortened; make them differ earlier"))
    out_recommendation = cut_field(sanitize_text(recommendation), FIELD_LIMIT) if recommendation else None
    links, dropped = parse_links(raw_links)
    if problems or row is None or reason is None:
        return None
    return Report("item", state, blocker_lines, out_options, out_recommendation,
                  sanitize_text(reason), links, dropped)


def _validate_batch(data: dict, problems: list[Problem]) -> Optional[Report]:
    _unknown_keys(data, BATCH_KEYS, ITEM_KEYS, "", "a batch report", problems)
    reason = _text(data.get("reason"), "reason", problems, required=True)
    top_links = _links_list(data.get("links"), "links", problems)
    items = data.get("items")
    if not isinstance(items, list) or not items:
        problems.append(Problem("items", "is required for a batch and must be a non-empty list"))
        return None
    counts = {key: 0 for key in ROW_KEYS}
    needing: list[tuple[int, int, str, list]] = []
    others: list[list] = []
    for index, item in enumerate(items):
        prefix = f"items[{index}]"
        if not isinstance(item, dict):
            problems.append(Problem(prefix, "must be an object"))
            continue
        _unknown_keys(item, BATCH_ITEM_KEYS, ITEM_KEYS, prefix + ".", "a batch report", problems)
        row = _row(item.get("row"), prefix + ".row", problems)
        blocker = _blocker(item.get("blocker"), row, prefix + ".blocker", problems)
        item_links = _links_list(item.get("links"), prefix + ".links", problems)
        if row is None:
            continue
        counts[row] += 1
        if ROW_NEEDS_OPERATOR[row] and blocker:
            line = _blocker_line(blocker, prefix + ".blocker", problems)
            needing.append((ROW_INDEX[row], index, line, item_links))
        else:
            others.append(item_links)
    if problems or reason is None:
        return None
    needing.sort(key=lambda entry: (entry[0], entry[1]))
    state = ", ".join(f"{counts[key]} {ROW_COUNT_LABEL[key]}" for key in ROW_KEYS if counts[key])
    ordered: list = []
    for entry in needing:
        ordered.extend(entry[3])
    ordered.extend(top_links)
    for entry_links in others:
        ordered.extend(entry_links)
    links, dropped = parse_links(ordered)
    return Report("batch", state, [entry[2] for entry in needing], [], None,
                  sanitize_text(reason), links, dropped)


# ── Rendering, size and reduction (plan D6) ─────────────────────────────────


def build_reason(reason_text: str, location: str, short_location: str) -> str:
    """``<reason> Full report: <location>`` within 400 units; the location is never cut."""
    full = f"{reason_text} Full report: {location}"
    if utf16_len(full) <= REASON_LIMIT and passes_fleet_check(full):
        return full
    shown = location
    if utf16_len(CUT_MARK + " " + shown) >= REASON_LIMIT:
        shown = short_location
    head = cut_with_mark(reason_text, REASON_LIMIT - utf16_len(" " + shown))
    return f"{head} {shown}"


def build_structured(report: Report, why: Optional[str], blocker_lines: list[str],
                     shorter: bool = False) -> dict:
    payload: dict = {"status": report.state}
    if blocker_lines:
        payload["blocked_on"] = "\n".join(blocker_lines)
    if report.options and not shorter:
        payload["options"] = list(report.options)
    if report.recommendation:
        payload["recommendation"] = report.recommendation
    if why and not shorter:
        payload["why"] = why
    if report.links:
        payload["links"] = [link.payload() for link in report.links]
    return payload


def build_prose(report: Report, location: Optional[str], blocker_lines: list[str],
                shorter: bool = False) -> str:
    lines = [report.state]
    if blocker_lines:
        if report.scope == "batch":
            lines.append("Blocked on:")
            lines.extend(blocker_lines)
        else:
            lines.append("Blocked on: " + blocker_lines[0])
    if report.options and not shorter:
        lines.append("Options:")
        lines.extend(f"{index}. {option}" for index, option in enumerate(report.options, 1))
        if report.recommendation:
            lines.append("Recommend: " + report.recommendation)
    if location and not shorter:
        lines.append("Full report: " + location)
    return "\n".join(lines)


def structured_body(payload: dict) -> str:
    """Fleet's ``buildStructuredBody`` for the fields this helper sends."""
    parts = []
    if payload.get("status"):
        parts.append("Status: " + payload["status"])
    if payload.get("blocked_on"):
        parts.append("Blocked on: " + payload["blocked_on"])
    recommendation = payload.get("recommendation")
    matched = False
    options = payload.get("options") or []
    if options:
        lines = ["Options:"]
        for index, option in enumerate(options, 1):
            is_recommended = recommendation is not None and recommendation.strip() == option.strip()
            matched = matched or is_recommended
            lines.append(f"{index}. {option}{' (recommended)' if is_recommended else ''}")
        parts.append("\n".join(lines))
    if recommendation and not matched:
        parts.append("Recommend: " + recommendation)
    if payload.get("why"):
        parts.append("Why: " + payload["why"])
    return "\n".join(parts)


def rendered_size(form: str, payload: Any, links: list[Link]) -> int:
    """The size Fleet checks against 3,900: rendered body plus links block."""
    if form == "structured":
        return utf16_len(structured_body(payload)) + utf16_len(links_block(links))
    return utf16_len(payload)


def more_line(count: int) -> str:
    if count == 1:
        return "1 more item needs you; the full report lists it"
    return f"{count} more items need you; the full report lists them"


@dataclass
class Composition:
    payload: Any
    size: int
    reduced: str
    blocker_lines: list[str]
    form: str

    def text(self) -> str:
        return payload_text(self.form, self.payload)


def payload_text(form: str, payload: Any) -> str:
    if form == "structured":
        return json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    return payload


def reduce_batch(report: Report, form: str, location: str, short_location: str) -> Composition:
    """Build the first report; reduce a batch above 3,900 (BR-9)."""
    why = build_reason(report.reason_text, location, short_location) if form == "structured" else None
    include_why = True

    def render(lines: list[str]) -> tuple[Any, int]:
        if form == "structured":
            payload = build_structured(report, why if include_why else None, lines)
        else:
            payload = build_prose(report, location, lines)
        return payload, rendered_size(form, payload, report.links)

    lines = list(report.blocker_lines)
    payload, size = render(lines)
    reduced = "none"
    if size > HARD_LIMIT and report.scope == "batch":
        if form == "structured":
            include_why = False
            reduced = "reason_removed"
            payload, size = render(lines)
        if size > HARD_LIMIT and lines:
            reduced = "lines_reduced"
            total = len(lines)
            for keep in range(total - 1, -1, -1):
                trial = lines[:keep] + [more_line(total - keep)]
                payload, size = render(trial)
                if size <= HARD_LIMIT:
                    lines = trial
                    break
            else:
                lines = trial
    return Composition(payload, size, reduced, lines, form)


def build_shorter(report: Report, composition: Composition) -> str:
    """Use Case 5: structured keeps status, blocker, recommendation and links;
    prose keeps the state and blocker lines. Built from the reduced fields."""
    if composition.form == "structured":
        return payload_text("structured", build_structured(report, None, composition.blocker_lines, shorter=True))
    return build_prose(report, None, composition.blocker_lines, shorter=True)


# ── Secret check (plan D8 step 2) ───────────────────────────────────────────


def secret_values(data: Any, raw_text: Optional[str]) -> list[tuple[str, str]]:
    """Every string value of the input, with its field name.

    When the input cannot be parsed, the raw text is checked instead.
    """
    if data is None:
        return [("input", raw_text)] if raw_text else []
    found: list[tuple[str, str]] = []

    def walk(value: Any, path: str) -> None:
        if isinstance(value, str):
            found.append((path or "input", value))
        elif isinstance(value, list):
            for index, item in enumerate(value):
                walk(item, f"{path}[{index}]")
        elif isinstance(value, dict):
            for key, item in value.items():
                shown = key if key in KNOWN_KEYS else "<unknown key>"
                walk(item, f"{path}.{shown}" if path else shown)

    walk(data, "")
    return found


class SanitizerFailure(Exception):
    """The structural sanitizer is missing, failed or timed out."""


def sanitizer_changes(value: str) -> bool:
    """True when workflow-config-resolver.py redact-text changes ``value``."""
    if not os.path.isfile(SANITIZER):
        raise SanitizerFailure()
    try:
        encoded = value.encode("utf-8")
    except UnicodeEncodeError:
        return True
    try:
        result = subprocess.run(
            [sys.executable, "-I", "-B", "-X", "utf8", SANITIZER, "redact-text"],
            input=encoded, capture_output=True, timeout=SECRET_CHECK_TIMEOUT, check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        raise SanitizerFailure() from exc
    if result.returncode != 0:
        raise SanitizerFailure()
    return result.stdout != encoded


def secret_check(values: list[tuple[str, str]]) -> tuple[list[str], bool]:
    """Names of the fields that may hold a secret, and whether the check failed."""
    flagged: list[str] = []
    for name, value in values:
        if not value:
            continue
        try:
            if sanitizer_changes(value):
                if name not in flagged:
                    flagged.append(name)
        except SanitizerFailure:
            return flagged, True
    return flagged, False


# ── Kept copy (plan D7) ─────────────────────────────────────────────────────


def display_location(path: str, home: Optional[str]) -> str:
    if home:
        home = home.rstrip("/")
        if home and path.startswith(home + "/"):
            return "~" + path[len(home):]
    return path


def git_common_dir(repo_root: str) -> Optional[str]:
    try:
        result = subprocess.run(
            ["git", "-C", repo_root, "rev-parse", "--path-format=absolute", "--git-common-dir"],
            capture_output=True, text=True, timeout=10, check=False, stdin=subprocess.DEVNULL,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    common = result.stdout.strip()
    if result.returncode != 0 or not common or not os.path.isabs(common):
        return None
    return common


def keep_full_report(full_report: bytes, repo_root: str, project: str, scope: str) -> Optional[str]:
    """Write the full report under ``<git common dir>/workflow-fleet-reports/``.

    Returns the absolute path, or None when the copy could not be kept.
    """
    common = git_common_dir(repo_root)
    if common is None:
        return None
    folder = os.path.join(common, KEPT_FOLDER)
    try:
        if not os.path.isdir(folder):
            os.mkdir(folder, 0o700)
            os.chmod(folder, 0o700)
        stamp = time.strftime("%Y%m%dT%H%M%SZ", time.gmtime())
        for _attempt in range(20):
            name = f"{stamp}-{project}-{scope}-{secrets.token_hex(3)}.md"
            path = os.path.join(folder, name)
            try:
                handle = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0), 0o600)
            except FileExistsError:
                continue
            try:
                os.fchmod(handle, 0o600)
                view = memoryview(full_report)
                while view:
                    written = os.write(handle, view)
                    view = view[written:]
            finally:
                os.close(handle)
            return path
    except OSError:
        return None
    return None


def outcome_line(outcome: str, reason: Optional[str]) -> str:
    if outcome == "not_delivered" and reason:
        return f"Fleet report: {OUTCOME_LABELS[outcome]} ({reason})"
    return f"Fleet report: {OUTCOME_LABELS[outcome]}"


def append_outcome(path: str, ends_with_newline: bool, line: str) -> bool:
    separator = "\n" if ends_with_newline else "\n\n"
    try:
        handle = os.open(path, os.O_WRONLY | os.O_APPEND | getattr(os, "O_NOFOLLOW", 0))
        try:
            os.write(handle, (separator + line + "\n").encode("utf-8"))
        finally:
            os.close(handle)
    except OSError:
        return False
    return True


# ── Send and classification (plan D8) ───────────────────────────────────────


def classify_send(returncode: Optional[int], stdout: str, stderr: str, timed_out: bool) -> tuple[str, Optional[str]]:
    """``("delivered"|"too_long"|"failed", reason)`` per the plan D8 table."""
    if timed_out:
        return "failed", REASON_TIMEOUT
    if returncode == 0 and "Sent to the" in stdout:
        return "delivered", None
    if returncode != 0 and "too long" in (stdout + "\n" + stderr).lower():
        return "too_long", None
    if returncode == 0:
        return "failed", REASON_NOT_SENT
    return "failed", REASON_FAILED


def send_timeout() -> float:
    raw = os.environ.get("FLEET_REPORT_SEND_TIMEOUT", "")
    try:
        value = float(raw)
    except ValueError:
        return DEFAULT_SEND_TIMEOUT
    return value if value > 0 else DEFAULT_SEND_TIMEOUT


def run_fleet(fleet: str, project: str, payload: str) -> tuple[str, Optional[str]]:
    """Run ``fleet notify <project> <payload>`` once and classify it.

    No shell, stdin closed, the caller's environment unchanged. The child runs
    in its own process group so a timeout stops everything it started.
    """
    try:
        process = subprocess.Popen(
            [fleet, "notify", project, payload], stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True,
        )
    except OSError:
        return "failed", REASON_FAILED
    try:
        out, err = process.communicate(timeout=send_timeout())
    except subprocess.TimeoutExpired:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except OSError:
            process.kill()
        process.communicate()
        return classify_send(None, "", "", True)
    return classify_send(process.returncode, out.decode("utf-8", "replace"),
                         err.decode("utf-8", "replace"), False)


@dataclass
class SendResult:
    outcome: str
    reason: Optional[str] = None
    kept: Optional[str] = None
    links_dropped: int = 0
    kept_path: Optional[str] = field(default=None, repr=False)


def _read_bytes(path: str) -> Optional[bytes]:
    try:
        with open(path, "rb") as handle:
            return handle.read()
    except OSError:
        return None


def _decode(raw: Optional[bytes]) -> Optional[str]:
    if raw is None:
        return None
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        return None


def load_input(path: str) -> tuple[Optional[str], Any, Optional[Problem]]:
    """``(raw text, parsed data, problem)`` for the ``--input`` file."""
    raw = _read_bytes(path)
    if raw is None:
        return None, None, Problem("", "the input could not be read")
    text = _decode(raw)
    if text is None:
        return raw.decode("utf-8", "replace"), None, Problem("", "the input is not UTF-8 text")
    try:
        return text, json.loads(text), None
    except (ValueError, RecursionError):
        return text, None, Problem("", "the input is not valid JSON")


def send_report(input_path: str, full_report_path: str, form: str, project: Optional[str],
                repo_root: Optional[str]) -> SendResult:
    """Plan D8 steps 1-8."""
    # Step 1: not under Fleet.
    if project is None:
        return SendResult("not_applicable")

    # Step 2: secret check, then keep the full report.
    full_raw = _read_bytes(full_report_path)
    full_text = _decode(full_raw)
    raw_text, data, input_problem = load_input(input_path)
    values = secret_values(data, raw_text)
    if full_text is not None:
        values = [("full report", full_text)] + values
    flagged, failed = secret_check(values)
    if flagged or failed:
        return SendResult("not_delivered", REASON_SECRET)
    if full_raw is None or full_text is None:
        return SendResult("not_delivered", REASON_KEEP)
    project_ok = PROJECT_RE.fullmatch(project) is not None
    scope = data.get("scope") if isinstance(data, dict) else None
    file_scope = scope if scope in ("item", "batch") else "unknown"
    kept_path = keep_full_report(full_raw, repo_root or os.getcwd(), project if project_ok else "unknown", file_scope)
    if kept_path is None:
        return SendResult("not_delivered", REASON_KEEP)
    home = os.environ.get("HOME")
    shown = display_location(kept_path, home)
    short_location = f"{KEPT_FOLDER}/{os.path.basename(kept_path)}"
    # The location never starts a line, so only the web-address rule applies (D7).
    location = short_location if FLEET_ADDRESS_RE.search(shown) else shown
    result = SendResult("not_delivered", kept=shown, kept_path=kept_path)

    def finish(outcome: str, reason: Optional[str] = None) -> SendResult:
        result.outcome = outcome
        result.reason = reason
        # Step 8: the kept copy always ends with the outcome that was printed.
        if not append_outcome(kept_path, full_raw.endswith(b"\n"), outcome_line(outcome, reason)):
            print("fleet-report: the outcome line could not be added to the kept copy", file=sys.stderr)
        return result

    # Step 3: project and input.
    problems, report = ([input_problem], None) if input_problem else validate_input(data)
    if report is not None:
        result.links_dropped = report.links_dropped
    if not project_ok or problems or report is None:
        return finish("not_delivered", REASON_INVALID)

    # Step 4: the command.
    fleet = shutil.which("fleet")
    if fleet is None:
        return finish("not_delivered", REASON_NO_COMMAND)

    # Step 5: the first report.
    composition = reduce_batch(report, form, location, short_location)
    if composition.size > HARD_LIMIT:
        return finish("not_delivered", REASON_TOO_BIG)
    verdict, reason = run_fleet(fleet, project, composition.text())

    # Steps 6-7: classify; one shorter retry after a too-long refusal.
    if verdict == "delivered":
        return finish(form)
    if verdict == "too_long":
        retry, _ = run_fleet(fleet, project, build_shorter(report, composition))
        if retry == "delivered":
            return finish("shortened")
        return finish("not_delivered", REASON_REFUSED_TWICE)
    return finish("not_delivered", reason)


def check_report(input_path: str, form: str, full_report_path: Optional[str]) -> tuple[list[str], Optional[Composition]]:
    """Problems (rendered) and the composition ``check`` prints."""
    raw_text, data, input_problem = load_input(input_path)
    problems: list[Problem] = []
    values = secret_values(data, raw_text)
    if full_report_path is not None:
        full_text = _decode(_read_bytes(full_report_path))
        if full_text is None:
            problems.append(Problem("", "the full report could not be read"))
        else:
            values = [("full report", full_text)] + values
    flagged, failed = secret_check(values)
    if failed:
        problems.append(Problem("", "the secret check could not run"))
    for name in flagged:
        problems.append(Problem("", f"possible secret in {name}"))
    report = None
    if input_problem is not None:
        problems.append(input_problem)
    else:
        found, report = validate_input(data)
        problems.extend(found)
    secret_fields = set(flagged)
    composition = None
    if report is not None:
        short_location = f"{KEPT_FOLDER}/check.md"
        composition = reduce_batch(report, form, CHECK_LOCATION, short_location)
        if composition.size > HARD_LIMIT:
            problems.append(Problem("", REASON_TOO_BIG))
    if flagged or failed:
        composition = None
    rendered = [problem.render(secret_fields) for problem in problems]
    return rendered, (composition if not rendered else None)


# ── Command line ────────────────────────────────────────────────────────────


class UsageError(Exception):
    pass


ALLOWED_FLAGS = {
    "check": ("--input", "--form", "--full-report"),
    "send": ("--input", "--full-report", "--form", "--project", "--repo-root"),
}
REQUIRED_FLAGS = {"check": ("--input",), "send": ("--input", "--full-report", "--form")}


def parse_arguments(argv: list[str]) -> tuple[str, dict[str, str]]:
    if not argv:
        raise UsageError("missing subcommand")
    command = argv[0]
    if command not in ALLOWED_FLAGS:
        raise UsageError("unknown subcommand")
    options: dict[str, str] = {}
    index = 1
    while index < len(argv):
        flag = argv[index]
        if flag not in ALLOWED_FLAGS[command]:
            shown = flag if re.fullmatch(r"--[a-z-]{1,30}", flag) else "an argument"
            raise UsageError(f"unknown argument: {shown}")
        if index + 1 >= len(argv):
            raise UsageError(f"{flag} needs a value")
        if flag in options:
            raise UsageError(f"{flag} given twice")
        options[flag] = argv[index + 1]
        index += 2
    for flag in REQUIRED_FLAGS[command]:
        if not options.get(flag):
            raise UsageError(f"missing {flag}")
    if options.get("--form", "structured") not in ("structured", "prose"):
        raise UsageError("--form must be structured or prose")
    for flag in ("--full-report", "--repo-root"):
        if flag in options and not options[flag]:
            raise UsageError(f"{flag} needs a value")
    return command, options


def main(argv: list[str]) -> int:
    if argv and argv[0] in ("-h", "--help"):
        print(USAGE)
        return 0
    try:
        command, options = parse_arguments(argv)
    except UsageError as exc:
        print(f"fleet-report: {exc}", file=sys.stderr)
        print(USAGE, file=sys.stderr)
        return 2
    form = options.get("--form", "structured")
    if command == "check":
        problems, composition = check_report(options["--input"], form, options.get("--full-report"))
        lines = ["FLEET_REPORT_CHECK=" + ("invalid" if problems else "ok")]
        lines.extend("FLEET_REPORT_PROBLEM=" + problem for problem in problems)
        lines.append(f"FLEET_REPORT_CHARS={composition.size if composition else 0}")
        lines.append(f"FLEET_REPORT_REDUCED={composition.reduced if composition else 'none'}")
        lines.append("---")
        if composition is not None:
            lines.append(composition.text())
        sys.stdout.write("\n".join(lines) + "\n")
        return 1 if problems else 0

    try:
        result = send_report(options["--input"], options["--full-report"], form,
                             options.get("--project"), options.get("--repo-root"))
    except Exception:  # noqa: BLE001 - delivery never changes the run's outcome (BR-12)
        # An unexpected error still prints one outcome and exits 0, so the
        # caller's snippet reports it instead of stopping. Nothing from the
        # error is printed: it could echo the input.
        result = SendResult("not_delivered", REASON_INTERNAL)
    lines = [f"FLEET_REPORT_OUTCOME={result.outcome}", f"FLEET_REPORT_LABEL={OUTCOME_LABELS[result.outcome]}"]
    if result.kept is not None:
        lines.append(f"FLEET_REPORT_KEPT={result.kept}")
    if result.outcome == "not_delivered" and result.reason:
        lines.append(f"FLEET_REPORT_REASON={result.reason}")
    lines.append(f"FLEET_REPORT_LINKS_DROPPED={result.links_dropped}")
    sys.stdout.write("\n".join(lines) + "\n")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
    except Exception:  # noqa: BLE001 - never print a traceback that could echo input
        print("fleet-report: internal error", file=sys.stderr)
        sys.exit(1)
