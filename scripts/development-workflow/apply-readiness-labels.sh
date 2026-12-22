#!/usr/bin/env bash
# Helper-gated readiness labels (issue #1408).
#
# Readiness labels (`ready-for-human-review`, `ready-for-regression`) are input
# to the merge gates (`run-epic-delegated-gate.sh`, `batch-merge.sh`,
# `workflow-next-action.sh`), not cosmetics. Delegated runners have applied them
# by hand before the ready-phase reviewer finished, asserting readiness no
# reviewer verdict supports (PR #2097 on a downstream repo; PR #77 on another).
# This script is the only sanctioned way to apply them: it refuses unless every
# configured ready-phase reviewer check run is `completed` for the *current* head
# SHA, the reviewer posted no blocking findings on that SHA, and no
# non-reviewer check is still pending or failing.
#
# An absent reviewer check run is treated as NOT clean — Cursor "Restrict
# Access" can make Bugbot refuse to run, and "no check run" must never read as
# "reviewer clean". The same applies to a `neutral` check run that accompanies a
# Bugbot usage/spend-limit notice: the reviewer never actually reviewed.
#
# The reviewer leg applies to implementation branches as classified by
# workflow_branch_is_implementation() (workflow-lib.sh, from branch_prefix()):
# feature/* (and its feat/* alias), fix/*, refactor/*, hotfix/* and backport/*
# (including backport/hotfix/*). A bare `backport/` is not an implementation
# branch. Hotfixes and backports carry production code and require the same
# reviewer evidence as fixes. Documentation, graduation and release branches
# skip the reviewer leg; the CI leg still applies.
#
# `ready-for-regression` blocks on failing non-reviewer checks but permits
# pending ones: that label is what *starts* the configured regression workflow,
# so requiring green CI before it is applied would make Step 7b depend on checks
# the label itself triggers. `ready-for-human-review` — the merge-gate input —
# blocks on pending as well.
#
# Findings are read from `pulls/N/comments` (inline review comments) and
# `pulls/N/reviews`, never from issue comments: Bugbot reports through a
# `COMMENTED` PR review with inline comments, the same surface
# `run_bugbot_review()` in pr-review-loop.sh reads.
#
# Issue comments are read for exactly one purpose: when a reviewer check run
# finishes `neutral`, `cancelled`, or `skipped`, Bugbot's own usage/spend-limit
# and restricted-access notices arrive as a `cursor[bot]` issue comment for that
# head. A bare `neutral` therefore reads as clean only when no such notice
# exists — otherwise the verdict is `refused` / `reviewer-unavailable`. Same
# rule as `run_bugbot_review()` (pr-review-loop.sh ~3838).
set -euo pipefail

# Pure stdin classifier shared with pr-review-loop.sh (#1946). Keeping this
# entry before workflow setup lets both callers use one verdict contract without
# loading another command runner or performing any GitHub operation.
classify_pr_agent_review() {
  python3 -c '
import json
import re
import runpy
import sys
from html import unescape
from html.parser import HTMLParser

body = sys.stdin.read()
runtime = runpy.run_path(sys.argv[2])
mask_review_code = runtime["mask_review_code"]
blockers = {"critical", "must fix", "breaking change", "security concern",
            "api change", "backward compatibility"}
# Verdict-bearing values are closed sets. Descriptive requirement bullets are
# evidence under these known headings, never additional status values.
negative_values = {"no", "none", "false", "n/a", "not applicable"}
security_negatives = negative_values | {"no security concerns identified", "no security concerns detected"}
security_findings = blockers | {"yes", "true", "unsafe input execution"}
focus_negatives = {"no major issues detected", "no issues detected", "no issues found", "none"}
focus_advisories = {"possible issue", "edge case", "code quality", "best practice",
                    "performance", "readability", "maintainability"}
compliance_values = {"fully compliant", "partially compliant",
                     "not compliant", "pr code verified"}
analysis_headings = {"Compliant requirements", "Non-compliant requirements",
                     "Requires further human verification"}

verification_heading = r"^[ \t]*(?:(?:#{1,6}|[-*]|[0-9]+[.)])\s+)?(?:[^\w\s]*\s*)?(?:(?:Review status|Review metadata)\s*[—:-]\s*)?(?:Human\s+verification|Verification\s+status|Verification)\b"

def value_verdict(value, negatives, findings):
    value = " ".join(value.split()).lower().rstrip(".")
    if value in negatives:
        return "clean"
    if value in findings:
        return "needs_fixes"
    return "escalate"

class ReviewStructure(HTMLParser):
    void_tags = {"area", "base", "br", "col", "embed", "hr", "img", "input",
                 "link", "meta", "param", "source", "track", "wbr"}
    start_syntax = re.compile(r"<[A-Za-z][A-Za-z0-9:-]*(?:\s+[^\s/=>\"\x27<\x00-\x1f]+(?:\s*=\s*(?:\"[^\"]*\"|\x27[^\x27]*\x27|[^\s\"\x27=<>`]+))?)*\s*/?>")

    def __init__(self, source):
        super().__init__()
        self.stack = []
        self.source = source
        self.line_offsets = [0] + [match.end() for match in re.finditer(r"\n", source)]
        self.valid = True

    def handle_starttag(self, tag, attrs):
        # HTMLParser is tolerant of malformed attributes; the verdict is not.
        if not self.start_syntax.fullmatch(self.get_starttag_text()):
            self.valid = False
        names = [name for name, _ in attrs]
        if len(names) != len(set(names)):
            self.valid = False
        if tag not in self.void_tags:
            if tag == "table" and tag in self.stack:
                self.valid = False  # Unknown nested-table rendering.
            self.stack.append(tag)

    def handle_startendtag(self, tag, attrs):
        if tag not in self.void_tags:
            self.valid = False  # A non-void HTML heading cannot self-close.
        self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        line, column = self.getpos()
        offset = self.line_offsets[line - 1] + column
        if not re.match(r"</" + re.escape(tag) + r"\s*>", self.source[offset:], re.I):
            self.valid = False
        if tag in self.void_tags or not self.stack or self.stack.pop() != tag:
            self.valid = False


    def unknown_decl(self, data):
        self.valid = False  # Unsupported marked declarations are not evidence.

    def source_tail(self):
        line, column = self.getpos()
        return self.source[self.line_offsets[line - 1] + column:]

    def handle_comment(self, data):
        if not self.source_tail().startswith("<!--"):
            self.valid = False  # Bogus declarations parsed as comments are invalid.

    def handle_data(self, data):
        # Inspect literal data positions, never quoted attributes or opaque comments.
        if re.match(r"<\s+/?\s*(?:h[1-6]|strong|b|em|span|p|div|summary|header)\b", self.source_tail(), re.I):
            self.valid = False

    def handle_decl(self, decl):
        if self.stack:
            self.valid = False

    def handle_pi(self, data):
        if self.stack:
            self.valid = False


def structurally_valid(body):
    structure = ReviewStructure(body)
    try:
        structure.feed(body)
    except (AssertionError, ValueError):
        return False
    return structure.valid and not structure.stack and not structure.rawdata.strip()


class FocusLabels(HTMLParser):
    def __init__(self):
        super().__init__()
        self.labels = []
        self.current = None
        self.count = 0

    def handle_starttag(self, tag, attrs):
        if tag == "strong":
            self.count += 1
            self.current = []

    def handle_data(self, data):
        if self.current is not None:
            self.current.append(data)

    def handle_endtag(self, tag):
        if tag == "strong" and self.current is not None:
            self.labels.append("".join(self.current))
            self.current = None



class ReviewText(HTMLParser):
    """Render status fields once; inline markup does not change their values."""
    def __init__(self):
        super().__init__()
        self.parts = []

    def handle_starttag(self, tag, attrs):
        if tag in {"br", "p", "div", "table", "tr", "td", "li", "summary", "details", "h1", "h2", "h3", "h4", "h5", "h6"}:
            self.parts.append("\n")

    def handle_endtag(self, tag):
        self.handle_starttag(tag, [])

    def handle_data(self, data):
        self.parts.append(data)


def independent_ticket_control(text):
    """Match decoded whitespace in place, preserving rendered label offsets."""
    text = re.sub(r"[*_]", "", text)
    return re.match(verification_heading, text, re.I) or re.match(
        r"^[ \t]*(?:(?:[-*]|[0-9]+[.)])\s+)?[^\w]*"
        r"(?:Security\s+concerns|Recommended\s+focus\s+areas\s+for\s+review|Key\s+issues\s+to\s+review)\b", text, re.I)


def styled_ticket_control(text, html_spans=()):
    """Refuse control labels overlapping Markdown or allowed inline HTML."""
    # Map rendered characters back to the raw line so ordinary emphasis after
    # a prose mention does not turn that mention into a control label.
    offsets = [index for index, char in enumerate(text) if char not in "*_"]
    rendered = "".join(text[index] for index in offsets)
    ticket_requests = list(re.finditer(r"\bRequires\s+further\s+human\s+verification\b", rendered, re.I))
    for word in re.finditer(r"\b(?:Verification|Human|Review|Security|Recommended|Key)\b", rendered, re.I):
        control = independent_ticket_control(rendered[word.start():])
        if not control:
            continue
        # Preserve the approved ticket-only request, including inline styling.
        if any(request.start() <= word.start()
               and word.start() + control.end() <= request.end()
               for request in ticket_requests):
            continue
        start = offsets[word.start()]
        end = offsets[word.start() + control.end() - 1] + 1
        if (re.search(r"[*_]", text[start:end])
                or (start > 0 and text[start - 1] in "*_")
                # A boundary within the label is partial label formatting;
                # an element enclosing descriptive prose is not a new heading.
                or any(start <= span_start < end or start < span_end <= end
                       for span_start, span_end in html_spans)):
            return True
    return False


class TicketBulletText(HTMLParser):
    """Positive inline grammar for one complete requirement bullet line."""
    inline_tags = {"em", "strong", "b", "span"}

    def __init__(self):
        super().__init__()
        self.parts = []
        self.length = 0
        self.spans = []
        self.stack = []
        self.valid = True

    def handle_starttag(self, tag, attrs):
        if tag not in self.inline_tags or attrs:
            self.valid = False
        self.stack.append((tag, self.length))

    def handle_endtag(self, tag):
        if not self.stack or self.stack[-1][0] != tag:
            self.valid = False
            return
        _, start = self.stack.pop()
        self.spans.append((start, self.length))
        label = " ".join("".join(self.parts)[start:].split())
        # Inline emphasis may format prose, never an independent status label.
        if independent_ticket_control(label):
            self.valid = False

    def handle_data(self, data):
        self.parts.append(data)
        self.length += len(data)

    def handle_comment(self, data):
        self.valid = False

    def handle_decl(self, decl):
        self.valid = False

    def handle_pi(self, data):
        self.valid = False


def valid_ticket_requirements(requirements):
    """Consume the whole slice: known headers and their complete data lines."""
    heading = None
    kind = None
    seen = set()
    for source_line in requirements.splitlines():
        line = source_line.strip()
        if not line:
            continue
        if line in {name + ":" for name in analysis_headings}:
            if (heading is not None and kind is None) or line in seen:
                return False
            heading, kind = line, None
            seen.add(line)
            continue
        if heading is None:
            return False
        inline = TicketBulletText()
        inline.feed(line)
        rendered = "".join(inline.parts)
        text = rendered.strip()
        if not inline.valid or inline.stack or len(text.splitlines()) != 1:
            return False
        normalized = " ".join(text.split()).lower().rstrip(".")
        if normalized in negative_values:
            if kind is not None:
                return False
            kind = "negative"
            continue
        bullet = re.fullmatch(r"(?:[-*]|[0-9]+[.)])[ \t]+(\S.*)", text)
        if bullet is None or kind == "negative":
            return False
        content = bullet.group(1)
        if (not re.sub(r"[\s*#_`-]", "", content)
                or re.fullmatch(r"[A-Za-z][A-Za-z -]*:", content)):
            return False  # An empty field heading is not requirement data.
        # Use the independent gate grammar, including bullet/number prefixes.
        if independent_ticket_control(text) or styled_ticket_control(rendered, inline.spans):
            return False
        if re.fullmatch(r"(?:unknown|tbd|unavailable|undetermined|pending|not assessed)[.!?]?", content, re.I):
            return False
        kind = "bullets"
    return heading is not None and kind is not None


def visible_review(body):
    try:
        body = mask_review_code(body, preserve_offsets=False)
    except ValueError:
        return None
    # Validate HTML after masking code, before comment removal can join tags.
    if not structurally_valid(body):
        return None
    if body.count("<!--") != body.count("-->"):
        return None
    return re.sub(r"<!--[\s\S]*?-->", "", body)


def focus_labels(body):
    try:
        explicit = runtime["explicit_finding_labels"](body)
    except ValueError:
        return [""]
    # Focus prefixes are presentation; a known hard blocker still counts.
    focus_name = "Recommended focus areas for review"
    parts = []
    end = 0
    html_headings = r"(?=(<(?P<tag>h[1-6]|strong|b|em|span|p|div|summary)\b[^>]*>(?P<title>[\s\S]*?)</(?P=tag)\s*>))"
    for heading in re.finditer(html_headings, body, re.I):
        # A containing review section is not itself a heading: never discard
        # nested sections or findings while normalizing a presentation prefix.
        if re.search(r"<(?:h[1-6]|p|div|br|table|tr|td|li|details|summary)\b", heading.group("title"), re.I):
            continue
        title_reader = ReviewText()
        title_reader.feed(heading.group("title"))
        title = " ".join("".join(title_reader.parts).split())
        if heading.start() < end or not re.search(re.escape(focus_name) + r"\s*:?$", title, re.I):
            continue
        parts.extend([body[end:heading.start()], "<strong>" + focus_name + "</strong>"])
        end = heading.end(1)
    body = "".join(parts) + body[end:]
    # Complete plain/Markdown headings can carry the same prefix.
    body = re.sub(r"^[ \t]*(?:#{1,6}[ \t]+|\*\*)?[^<>\n]*?" + re.escape(focus_name) + r":?(?:\*\*)?[ \t]*(?:\n|$)", focus_name + "\n", body, flags=re.M | re.I)
    names = r"Recommended focus areas for review|Key issues to review"
    headings = list(re.finditer(r"<strong>(?:" + names + r"):?</strong>|^[ \t]*(?:#{1,6}[ \t]+(?:⚡[ \t]*)?)?(?:" + names + r"):?[ \t]*(?:\n|$)", body, re.M))
    rendered_headings = FocusLabels()
    rendered_headings.feed(body)
    html_candidates = sum(bool(re.search(r"(?:" + names + r"):?$", " ".join(label.split()))) for label in rendered_headings.labels)
    markdown_candidates = len(re.findall(r"^[ \t]*(?:#{1,6}|\*\*)[^\n]*(?:" + names + r")", body, re.M))
    focus_reader = ReviewText()
    focus_reader.feed(body)
    rendered_candidates = len(re.findall(r"^[ \t]*[^\n]*?(?:" + names + r"):?[ \t]*$", "".join(focus_reader.parts), re.M | re.I))
    if max(html_candidates + markdown_candidates, rendered_candidates) > len(headings) or len(headings) > 1:
        return [""]  # A valid section cannot hide a later unknown section.
    if not headings:
        return None
    # Structured findings own the complete HTML cell. Markdown headings/rules
    # inside that cell cannot terminate evidence scanning (#2086).
    if explicit is not None:
        try:
            parsed, _ = runtime["focus_title_nodes"](body)
        except ValueError:
            return [""]
        cells = [node for node in parsed.nodes if node.tag == "td"
                 and node.open_end <= headings[0].start() < node.close_start]
        if len(cells) != 1:
            return [""]
        # Only marked strong titles carry structured finding metadata. Other
        # HTML emphasis cannot inherit their advisory verdict (#2086).
        if any(node.tag in {"b", "em"}
               and headings[0].end() <= node.start < cells[0].close_start
               for node in parsed.nodes):
            return [""]
        content = body[headings[0].end():cells[0].close_start]
    else:
        # Legacy Markdown sections still end at their next section boundary.
        content = re.split(r"</td>|^[ \t]*#{1,6}[ \t]+\S|^---$", body[headings[0].end():], maxsplit=1, flags=re.M)[0]
    rendered = FocusLabels()
    rendered.feed(content)
    html_labels = rendered.labels
    markdown_labels = re.findall(r"\*\*([^*\n]*)\*\*", content)
    if len(html_labels) != rendered.count or content.count("**") != 2 * len(markdown_labels):
        return [""]  # A complete earlier label must not hide a broken one.
    if explicit is not None:
        # Metadata may replace title interpretation, never hide extra evidence.
        return [""] if markdown_labels else explicit
    return [" ".join(label.split()) for label in html_labels] + [" ".join(unescape(label).split()) for label in markdown_labels]


def classify(body):
    if not body:
        return "none"
    body = visible_review(body)
    # Sanitization must not create invalid markup from otherwise valid input.
    if body is None or not structurally_valid(body):
        return "escalate"
    ticket_matches = list(re.finditer(r"^[ \t]*\*\*[^*\n]*Ticket compliance analysis[^*\n]*\*\*[ \t]*$|^### [^\n]*Ticket compliance analysis[^\n]*$|<strong>Ticket compliance analysis</strong>", body, re.M))
    if len(ticket_matches) > 1:
        return "escalate"
    ticket = bool(ticket_matches)
    rendered_headers = FocusLabels()
    rendered_headers.feed(body)
    ticket_candidates = len(re.findall(r"^[ \t]*(?:\*\*|#{1,6})[^\n]*Ticket compliance analysis", body, re.M))
    ticket_candidates += sum("Ticket compliance analysis" in label for label in rendered_headers.labels)
    if ticket_candidates != len(ticket_matches):
        return "escalate"  # A malformed heading is not just a prose mention.
    if ticket:
        section = body[ticket_matches[0].end():]
        section = re.split(r"</td>|^### ", section, maxsplit=1, flags=re.M)[0]
        tickets = re.findall(r"\*\*(?:\[[^\]\n<>]+\]\([^\n<>]*?\)|Untracked ticket) - ([^*\n]+)\*\*([\s\S]*?)(?=\*\*(?:\[|Untracked ticket)|\Z)", section)
        candidates = re.findall(r"^[ \t]*\*\*(?:\[|Untracked ticket)", section, re.M)
        first_ticket = re.search(r"\*\*(?:\[|Untracked ticket)", section)
        if (not tickets or len(tickets) != len(candidates) or first_ticket is None
                or not re.fullmatch(r"(?:\s|<br\s*/?>)*", section[:first_ticket.start()], re.I)):
            return "escalate"
        for level, requirements in tickets:
            level = level.strip().lower()
            if level not in compliance_values:
                return "escalate"
            if not valid_ticket_requirements(requirements):
                return "escalate"
        # Only fully validated ticket commentary is informational (#2064).
        # Keep the surrounding markup and all outside sections for the existing
        # independent verification, security and code checks below.
        start = ticket_matches[0].end()
        body = body[:start] + re.sub(r"[^\r\n]", " ", section) + body[start + len(section):]
    rendered_headers = FocusLabels()
    rendered_headers.feed(body)
    if (any(re.match(r"Requires further human verification\b", " ".join(label.split()), re.I) for label in rendered_headers.labels) or re.search(r"^[ \t]*(?:#{1,6}[ \t]+|\*\*)?Requires further human verification\b", body, re.M | re.I)):
        return "escalate"
    verification_reader = ReviewText()
    verification_reader.feed(body)
    # Markdown emphasis is presentation; HTMLParser decodes entities once.
    def render_emphasis(match):
        text = match.group(2)
        if re.match(verification_heading, text, re.I):
            return "\n" + text + "\n"
        return text
    verification_text = re.sub(r"(\*\*|__)([\s\S]*?)\1", render_emphasis, "".join(verification_reader.parts))
    verification_text = re.sub(r"[*_]", "", verification_text)
    # Rendered HTML headings carry the same manual request as plain text.
    # Anchor the known phrase so custom prefixes remain outside this scope.
    if re.search(r"^[ \t]*Requires\s+further\s+human\s+verification\b", verification_text, re.M | re.I):
        return "escalate"
    verification_sections = list(re.finditer(verification_heading + r"\s*:?\s*([^\n]*)(?:\n|$)", verification_text, re.M | re.I))
    verification_candidates = len(re.findall(verification_heading, verification_text, re.M | re.I))
    styled_candidates = sum(bool(re.match(verification_heading, re.sub(r"[*_]", "", label), re.I)) for label in rendered_headers.labels)
    styled_candidates += len(re.findall(r"^[ \t]*(?:#{1,6}|\*\*|__)[^\n]*Verification\s+status\b", body, re.M | re.I))
    verification_candidates = max(verification_candidates, styled_candidates)
    if len(verification_sections) != verification_candidates or len(verification_sections) > 1:
        return "escalate"
    if verification_sections:
        verification_value = verification_sections[0].group(1)
        if value_verdict(verification_value, negative_values | {"not required", "no further human verification required"}, {"yes", "true", "required", "pending"}) != "clean":
            return "escalate"  # Known requests and unknown statuses both need a human.
    needs_fixes = False
    # An explicit security section cannot be overridden by clean compliance.
    # Normalize only the known unprefixed HTML heading, retaining its body.
    security_parts = []
    security_end = 0
    html_headings = r"(?=(<(?P<tag>h[1-6]|strong|b|em|span|p|div|summary)\b[^>]*>(?P<title>[\s\S]*?)</(?P=tag)\s*>))"
    for heading in re.finditer(html_headings, body, re.I):
        title_reader = ReviewText()
        title_reader.feed(heading.group("title"))
        title = " ".join("".join(title_reader.parts).split())
        if heading.start() < security_end or not re.fullmatch(r"Security concerns\s*:?", title, re.I):
            continue
        security_parts.extend([body[security_end:heading.start()], "<strong>Security concerns</strong>"])
        security_end = heading.end(1)
    security_body = "".join(security_parts) + body[security_end:]
    security_sections = list(re.finditer(r"(?:<strong>Security concerns</strong>|^#{1,6}[ \t]+(?:🔒[ \t]*)?Security concerns)[ :]*(?:<br>)*([\s\S]*?)(?=</td>|^#{1,6} |<h[1-6]\b|\Z)", security_body, re.M | re.I))
    security_candidates = sum(bool(re.match(r"Security concerns\b", " ".join(label.split()), re.I)) for label in rendered_headers.labels)
    security_candidates += len(re.findall(r"^[ \t]*(?:#{1,6}|\*\*)[^\n]*(?<!No )Security concerns", body, re.M | re.I))
    security_candidates += len(re.findall(r"^[ \t]*Security concerns\b", body, re.M | re.I))
    # An unreadable/unclosed HTML heading must not disappear from the gate.
    security_candidates = max(security_candidates, len(re.findall(r"^[ \t]*Security\s+concerns\b", verification_text, re.M | re.I)))
    if security_candidates != len(security_sections) or len(security_sections) > 1:
        return "escalate"
    if security_sections:
        value = unescape(re.sub(r"<[^>]*>", "", security_sections[0].group(1))).strip()
        security_verdict = value_verdict(value, security_negatives, security_findings)
        if security_verdict == "escalate":
            return "escalate"
        if security_verdict == "needs_fixes" and "data-pr-agent-finding" in body:
            return "escalate"
        needs_fixes = needs_fixes or security_verdict == "needs_fixes"
    # Both rendered focus headings use the same hard-blocker/advisory labels.
    labels = focus_labels(body)
    if labels is not None:
        labels = [label.lower() for label in labels]
        if any(not label for label in labels):
            return "escalate"
        if not labels:
            return "escalate"  # An unreadable section cannot establish a fix.
        focus_verdicts = [value_verdict(label, focus_negatives | focus_advisories, blockers) for label in labels]
        if "escalate" in focus_verdicts:
            return "escalate"
        if "needs_fixes" in focus_verdicts:
            return "needs_fixes"
        return "needs_fixes" if needs_fixes else "clean"
    no_major = re.search(r"<strong>No major issues detected</strong>|^[ \t]*(?:#{1,6}[ \t]+(?:⚡[ \t]*)?)?No major issues detected[.]?[ \t]*$", body, re.M)
    if needs_fixes:
        return "needs_fixes"
    if ticket or no_major:
        return "clean"
    return "escalate"

if sys.argv[1] == "labels":
    visible = visible_review(body)
    if visible is not None:
        print("\n".join(focus_labels(visible) or []), end="")
elif sys.argv[1] == "inspect":
    verdict = classify(body)
    print(json.dumps({"verdict": verdict, "verification_only": False}), end="")
else:
    print(classify(body), end="")
' "${1:-verdict}" "$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/pr-agent-runtime.py"
}

case "${1:-}" in
  --classify-pr-agent|--pr-agent-focus-labels|--inspect-pr-agent)
    [ "$#" -eq 1 ] || { echo "Usage: apply-readiness-labels.sh --classify-pr-agent|--pr-agent-focus-labels|--inspect-pr-agent < review.txt" >&2; exit 64; }
    if [ "$1" = --pr-agent-focus-labels ]; then
      classify_pr_agent_review labels
    elif [ "$1" = --inspect-pr-agent ]; then
      classify_pr_agent_review inspect
    else
      classify_pr_agent_review
    fi
    exit 0
    ;;
esac

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck source=scripts/development-workflow/workflow-lib.sh
source "$SCRIPT_DIR/workflow-lib.sh"

# This entry emits diagnostic reports; shared config/control transport stays raw.
print_kv() { workflow_diagnostic_kv "$@"; }

usage() {
  cat <<'USAGE'
Usage: apply-readiness-labels.sh --classify-pr-agent|--pr-agent-focus-labels|--inspect-pr-agent < review.txt
       apply-readiness-labels.sh --pr <number> [--repo <owner/repo>] \
  --label <ready-for-human-review|ready-for-regression> \
  [--branch <branch>] [--repo-root <path>] [--dry-run] [--json]

Refuses to apply the label unless every configured ready-phase reviewer check
run is `completed` for the current head SHA, the reviewer posted no blocking
findings on that SHA, and no other check is pending or failing. A `neutral`
reviewer check run with a Bugbot usage/spend-limit notice is refused as well:
the reviewer never reviewed.

Before reading any further PR state, an ownership guard (issue #1837, the
same pr-ownership-guard.sh helper pr-review-loop.sh's --branch guard (#1444)
calls) verifies the PR's head branch belongs to --branch (or, when omitted,
the branch currently checked out in this repo root). This addresses a PR by
number only; under parallel waves a wrong --pr would otherwise label a
sibling's PR. A mismatch refuses `ownership-mismatch`; an unresolvable
check (gh/jq failure, no --branch and a detached/non-workflow checkout)
escalates `ownership-unverified` — never a silent pass.

--dry-run prints the decision (RESULT/REASON and every other verdict field)
and applies nothing: no label add, no stale-label removal, no `needs-fixes`
annotation. RESULT is `would-label` in place of `labeled` when the gate
would otherwise pass; `refused` and `escalate` verdicts are unchanged
(neither mutates a passing PR) but DRY_RUN=true shows no removal ran even
when the PR already carried the label.

Ownership x dry-run outcome table (every combination the ownership guard and
--dry-run introduce; the pre-existing reviewer/CI gate rows below are
unchanged by either):
  owned      + not dry-run -> labeled/refused/escalate (existing gate), mutates as before
  owned      + --dry-run   -> would-label/refused/escalate (existing gate), never mutates
  not_owned  + either      -> refused, REASON=ownership-mismatch, never mutates
                              (branch mismatch OR cross-repository PR with the
                              same branch name); re-resolve the PR number, do
                              not redispatch a reviewer/CI fix
  unresolved + either      -> escalate, REASON=ownership-unverified, never
                              mutates (gh/jq failure, or no --branch on a
                              non-workflow checkout); fix gh/jq or pass --branch

Human reviewer waiver (#2276): a codex-github reviewer that never ran for the
head (no review and no verdict comment: reviewer-check-absent) does not refuse
when a PR conversation comment whose FIRST line is
  <!-- reviewer-waiver:v1 {"platform":"codex-github","head":"<40-hex head>","reason":"<why>"} -->
(only spaces or tabs before it) is for the CURRENT head, was posted during the
head's current occupancy, and its author is a GitHub User with live admin,
maintain or write permission (optional "by" must equal the author). A blocking
verdict, an open codex finding (blocking-findings), an unavailability notice in
the current occupancy (reviewer-unavailable), another head or platform, an
earlier occupancy of the head, a head with no recorded transition, a bot
author, an author without that permission, or an unreadable comment/permission
read keeps the refusal (fail closed; a 404 permission read only drops that
author). The occupancy timeline read escalates
codex-occupancy-timeline-fetch-failed (failed or empty read) or
codex-occupancy-timeline-parse-failed (GraphQL errors, no pull request,
non-list nodes, no pages, a comment or review node without an id) for every
comment-only reviewer. The waiver is re-read in the pre-apply revalidation and
grants no merge authority. The verdict then reports
REVIEWER_REPORT=codex-github:waived plus REVIEWER_WAIVER_PLATFORM and
REVIEWER_WAIVER_JSON (who, head, reason, comment) — with --json:
reviewerWaiverPlatform, reviewerWaiver. Agents never post this marker.

Prints RESULT=<labeled|would-label|refused|escalate> and REASON=<slug>.
Exit codes: 0 labeled, 1 refused, 2 escalate (state could not be read).
Refusal reasons: reviewer-check-absent, reviewer-check-not-completed,
reviewer-unavailable, reviewer-check-name-unresolved,
reviewer-evidence-unreadable,
reviewer-check-unknown-conclusion, reviewer-policy-empty, blocking-findings,
reviewer-state-changed, ci-pending, ci-failing, head-changed-before-apply,
ownership-mismatch.
Escalation reasons:
head-revalidate-failed, head-changed-after-apply, ready-config-unreadable,
base-config-unreadable, revalidation-unreadable, ownership-unverified.
The ready-phase reviewer list is read from the PR head's own
.ai-dev-workflow.yaml; an unreadable head configuration escalates (fail-closed)
rather than falling back to this checkout's configuration. The required
reviewer set is the BASE branch policy — the loop dispatches ready-phase
platforms from the base configuration, so head-only additions are never
required, but a head cannot waive a base-configured reviewer. The base policy
is resolved with local review overrides applied (the same effective policy
the loop dispatches); an absent .ai-dev-workflow.local.yaml falls back to the
shared policy. hotfix/* branches require reviewer evidence like fix/*;
release/* branches skip the reviewer leg but still require CI.
USAGE
}

pr_number=""
repo=""
label=""
json_output="false"
branch_name=""
dry_run="false"
repo_root=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --pr)
      [ "$#" -ge 2 ] && [ -n "${2:-}" ] || { workflow_diagnostic_printf 'ERROR: missing value for --pr\n' >&2; exit 2; }
      [ -z "$pr_number" ] || { workflow_diagnostic_printf 'ERROR: repeated option: --pr\n' >&2; exit 2; }
      pr_number="$2"
      shift 2
      ;;
    --repo)
      [ "$#" -ge 2 ] && [ -n "${2:-}" ] || { workflow_diagnostic_printf 'ERROR: missing value for --repo\n' >&2; exit 2; }
      [ -z "$repo" ] || { workflow_diagnostic_printf 'ERROR: repeated option: --repo\n' >&2; exit 2; }
      repo="$2"
      shift 2
      ;;
    --repo-root)
      [ "$#" -ge 2 ] && [ -n "${2:-}" ] || { workflow_diagnostic_printf 'ERROR: missing value for --repo-root\n' >&2; exit 2; }
      [ -z "$repo_root" ] || { workflow_diagnostic_printf 'ERROR: repeated option: --repo-root\n' >&2; exit 2; }
      repo_root="$2"
      shift 2
      ;;
    --label)
      [ "$#" -ge 2 ] && [ -n "${2:-}" ] || { workflow_diagnostic_printf 'ERROR: missing value for --label\n' >&2; exit 2; }
      [ -z "$label" ] || { workflow_diagnostic_printf 'ERROR: repeated option: --label\n' >&2; exit 2; }
      label="$2"
      shift 2
      ;;
    --branch)
      [ "$#" -ge 2 ] && [ -n "${2:-}" ] || { workflow_diagnostic_printf 'ERROR: missing value for --branch\n' >&2; exit 2; }
      [ -z "$branch_name" ] || { workflow_diagnostic_printf 'ERROR: repeated option: --branch\n' >&2; exit 2; }
      branch_name="$2"
      shift 2
      ;;
    --dry-run) dry_run="true"; shift ;;
    --json) json_output="true"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) workflow_diagnostic_printf 'ERROR: unknown argument: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
done

if [ -z "$pr_number" ] || [ -z "$label" ]; then
  usage >&2
  exit 2
fi
case "$label" in
  ready-for-human-review|ready-for-regression) ;;
  *) workflow_diagnostic_printf 'ERROR: --label must be ready-for-human-review or ready-for-regression\n' >&2; exit 2 ;;
esac
case "$pr_number" in
  ''|*[!0-9]*) workflow_diagnostic_printf 'ERROR: --pr must be a number\n' >&2; exit 2 ;;
esac

# Bind explicit checkout authority before any private-source or remote operation.
# The default remains this tool checkout; children pass their selected root.
[ -n "$repo_root" ] || repo_root="$(workflow_repo_root 2>/dev/null)"
workflow_bind_local_config_root "$repo_root" || exit 2
repo_root="$(workflow_local_config_root)"

require_gh
cd -- "$repo_root" 2>/dev/null || { root_status=$?; printf 'configuration: checkout access error\n' >&2; exit "$root_status"; }
[ -n "$repo" ] || repo="$(repo_slug)"

# Readiness gate verdict.
result="refused"
reason=""
head_sha=""
reviewer_report=""
blocking_count=0
pending_count=0
failing_count=0
# label_initially_present is read by refuse()/escalate() (defined below) even
# when those functions fire before the PR-state read sets its real value
# (e.g. the ownership guard, which runs before any label-presence capture) —
# default "0" so an early refusal/escalation never attempts a removal.
label_initially_present="0"
# Human reviewer waiver state (#2276). Empty means no ready-phase reviewer was
# waived on this run; emit_verdict then prints nothing extra.
reviewer_waiver_platform=""
reviewer_waiver_json='null'

# configured_ready_reviewer_platforms — the platforms whose check run gates
# readiness. Mirrors item-completion-self-check.sh's configured_review_platforms:
# the repo-local override file wins when it declares the list.
configured_ready_reviewer_platforms() {
  local config_file
  config_file="$(workflow_effective_config_file 2>/dev/null || workflow_config_file)"
  if [ "$config_file" = "$(workflow_config_file)" ]; then
    WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 workflow_config_review_on_ready_github "$config_file"
  else
    workflow_config_review_on_ready_github "$config_file"
  fi
}

# pr_head_config_ready_platforms <repo> <sha> — `review.on_ready.github` read
# from the PR's own head commit, not this checkout. The target PR may itself
# modify `.ai-dev-workflow.yaml` (drop the configured ready reviewer, add
# one); reading the local file would gate the label on a list the PR's own
# configuration no longer declares. Fail closed: a fetch/parse failure
# escalates rather than falling back to the local checkout silently — the
# reviewer set is the gate, so an unreadable one is an unreadable gate.
# For both head and base, resolve the effective policy with the same explicitly
# selected local source and precedence that pr-review-loop.sh uses for its base
# snapshot
# (WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 on workflow_config_review_platforms,
# pr-review-loop.sh ~12423-12449): a local `.ai-dev-workflow.local.yaml` that
# declares `review.on_ready.github` REPLACES the shared list, and the loop
# dispatches that replaced list — so this helper must gate on it too, or a
# local ronda-over-bugbot override would have the helper wait forever for a
# Bugbot check the loop never runs (PR #1818 finding 2, round 7). The override
# file is gitignored and absent from agent worktrees; an absent file falls
# back to the shared policy exactly as the loop itself does in a worktree
# (workflow_config_review_local_list_if_declared returns 1 when the local
# file is absent) — never fail, never resolve a different policy than the
# loop dispatched.
pr_head_config_ready_platforms() {
  local repo_arg="$1" sha_arg="$2"
  local content_b64 config_body head_config_file rc=0
  content_b64="$(gh api "repos/$repo_arg/contents/.ai-dev-workflow.yaml?ref=$sha_arg" \
      --jq '.content // ""' 2>/dev/null)" || return 1
  [ -n "$content_b64" ] || return 1
  config_body="$(printf '%s\n' "$content_b64" | tr -d '\n' | base64 -d 2>/dev/null)" || return 1
  [ -n "$config_body" ] || return 1
  head_config_file="$(mktemp)" || return 1
  printf '%s\n' "$config_body" >"$head_config_file"
  WORKFLOW_APPLY_LOCAL_REVIEW_OVERRIDES=1 workflow_config_review_on_ready_github "$head_config_file" || rc=$?
  rm -f "$head_config_file"
  return "$rc"
}

# reviewer_check_name_for_platform <platform> — the check-run name a ready-phase
# reviewer publishes. Same mapping configured_reviewer_check_names_json applies
# (workflow-lib.sh), narrowed to the ready-phase list and kept separate so that
# helper's existing behavior is left untouched (#1559 audits its consumers).
reviewer_check_name_for_platform() {
  case "$1" in
    haystack) printf '%s\n' "${HAYSTACK_CHECK_NAME:-Haystack / Review}" ;;
    bugbot) printf '%s\n' "${BUGBOT_CHECK_NAME:-Cursor Bugbot}" ;;
    ronda) printf '%s\n' "${RONDA_CHECK_NAME:-Ronda review}" ;;
    *) printf '\n' ;;
  esac
}

# codex_unavailability_notice_present <bot> <since> <clean_created> — round 22
# (PRRT_kwDORWAxaM6m6led, PRRT_kwDORWAxaM6m6vDx): a same-head rerun that later
# posts an unavailability notice (usage limit, no environment, account not
# connected) carries no "Reviewed commit" marker, so the terminal-evidence
# adapter ignores it — yet the reviewer is CURRENTLY unavailable and an older
# review OR an older clean SHA-pinned root comment must not certify the head.
# Mirrors the canonical evidence selection (codex_combine_terminal_evidence
# counts these ancillary outcomes): any unmarked bot root comment created at
# or after <since> AND at or after <clean_created> (the newest clean
# SHA-pinned root verdict, empty when none) matching the canonical
# unavailability wording counts. Deliberately broader than the canonical
# classifier (no fence guard): a false refusal is recoverable, a false clean
# is not. Returns 0 when such a notice exists; an unreadable comment surface
# escalates (fail closed).
#
# The optional 4th argument <occupancy_json> bounds the scan to a JSON array
# of issue-comment database ids GitHub recorded after the current head last
# became the PR head (codex_current_occupancy_comment_ids), so a notice from
# an earlier head does not block a waiver for the current head. "null" (or no
# argument) keeps the unbounded scan that the other callers rely on.
codex_unavailability_notice_present() {
  local bot_arg="$1" since_arg="$2" clean_arg="${3:-}" occ_arg="${4:-null}" comments_json count
  if ! comments_json="$(gh api "repos/$repo/issues/$pr_number/comments" --paginate --slurp 2>/dev/null)"; then
    escalate issue-comment-fetch-failed
  fi
  if ! count="$(printf '%s\n' "${comments_json:-[]}" | jq -r --arg bot "$bot_arg" --arg plain "${bot_arg%\[bot\]}" --arg since "$since_arg" --arg clean "$clean_arg" --argjson occ "$occ_arg" '
        [ .[]?[]
          | select(
              (((.user.login // "") == $bot) or ((.user.login // "") == $plain) or ((.user.login // "") == ($bot + "[bot]")))
              and ((.created_at // "") >= $since)
              and (($clean == "") or ((.created_at // "") >= $clean))
              and (($occ == null) or (((.id // 0) as $cid | $occ | index($cid)) != null))
              and ((.body // "") | contains("Reviewed commit") | not)
              and ((.body // "") | test("usage[[:space:]]+limits?|create[[:space:]]+an[[:space:]]+environment[[:space:]]+for[[:space:]]+this[[:space:]]+repo|create[[:space:]]+a[[:space:]]+codex[[:space:]]+account"; "i"))
            )
        ] | length
      ' 2>/dev/null)"; then
    escalate issue-comment-parse-failed
  fi
  [ "${count:-0}" -gt 0 ]
}

# waiver_in_current_occupancy <waiver_json> — true only when GitHub recorded a
# head transition for head_sha (_occupancy_boundary_found is 1, set by the
# caller's codex_current_occupancy_comment_ids call) and the waiver's comment
# id is one of the current occupancy's issue-comment ids. A missing boundary,
# a missing comment id or unreadable JSON is false (fail closed).
waiver_in_current_occupancy() {
  [ "${_occupancy_boundary_found:-0}" = 1 ] || return 1
  printf '%s\n' "$1" | jq -e --argjson occ "${_occupancy_out:-[]}" '
    (.comment_id // -1) as $cid | ($occ | index($cid)) != null' >/dev/null 2>&1
}

# comment_only_reviewer_verdict <platform> <bot_login> — the verdict path for
# ready-phase reviewers that publish NO check run (codex-github, coderabbit,
# claude-code-action, copilot, devin, greptile — every documented platform
# besides haystack/bugbot/ronda). Rounds 11-13 routed every readiness-label
# producer through this helper, so refusing those platforms
# `reviewer-check-name-unresolved` was a permanent deadlock: a repository
# configured with codex-github (this PR's own ready-phase reviewer) could
# never reach either readiness label even though pr-review-loop.sh fully
# supports the platform (PR #1818 thread PRRT_kwDORWAxaM6m1Dec, round 14).
#
# Evidence semantics mirror the loop's comment-only readers
# (run_codex_github_review / run_devin_review / run_coderabbit_review): the
# "reviewer ran and was clean" verdict is the latest PR review the platform
# bot submitted against the CURRENT head SHA. Fail closed — no bot review on
# the head refuses `reviewer-check-absent`, never a silent pass. Findings are
# then counted by the shared count_reviewer_blocking_findings, time-bounded
# to that review's submitted_at (the comment-only analogue of the check run's
# started_at). Sets reviewer_started_at and scan_blocking_count; refuses or
# escalates directly on failure.
#
# Round 15 (PR #1818 thread PRRT_kwDORWAxaM6m1pF_): when no review exists,
# platform completion adapters run first — codex-github publishes its clean
# result as a SHA-pinned root PR comment (issue comment) and Greptile
# completes by reacting to its trigger comment, so a `pulls/N/reviews`-only
# read stayed `reviewer-check-absent` forever even after the loop returned
# clean. The adapters accept exactly the evidence surfaces those loop
# implementations accept (see comment_only_completion_evidence below); fail
# closed still applies when none is present.
#
# Round 15 (PR #1818 thread PRRT_kwDORWAxaM6m1pGF): the inline-comment scan
# bound is the EARLIEST of the review's submitted_at and the earliest
# created_at of that review's OWN inline comments (matched by
# pull_request_review_id) — inline comments created while the review was
# pending have created_at < submitted_at, so a submitted_at-only bound
# excluded the review's own findings. The review-body scan keeps the
# submitted_at bound, and inline comments from PREVIOUS reviews carry the
# previous review's id, so earlier-run findings stay excluded.
comment_only_reviewer_verdict() {
  local platform_arg="$1" bot_login_arg="$2"
  local reviews_json latest_review
  # A waiver is decided afresh on every call (main gate and revalidation):
  # never carry one over from an earlier call for the SAME platform (#2276).
  # A waiver recorded for codex-github is kept when a later comment-only
  # platform in the same run enters this function, so the verdict still
  # reports its author, reason and comment.
  if [ "${reviewer_waiver_platform:-}" = "$platform_arg" ]; then
    reviewer_waiver_platform=""
    reviewer_waiver_json='null'
  fi
  # Round 17 (PRRT_kwDORWAxaM6m260s): the coderabbit-cli / local-ai-reviewer
  # ledger adapter may have ALREADY resolved this platform's verdict before
  # this function was entered (the loop's persisted reviewer_loop_history.v1
  # ledger is the platform's one current-head-pinned durable evidence
  # surface). Its outcomes short-circuit the review fetch entirely.
  if [ "${_adapter_run_head_sha:-}" = "$head_sha" ] && [ "${_adapter_run_platform:-}" = "$platform_arg" ]; then
    if [ "${_adapter_ledger_clean:-0}" = "1" ]; then
      reviewer_started_at="${_adapter_ledger_started_at:-}"
      count_reviewer_blocking_findings "$bot_login_arg" "$reviewer_started_at" "$reviewer_started_at" "$platform_arg" 1
      return
    fi
    result="refused"
    reason="${_adapter_refusal_reason:-reviewer-evidence-unreadable}"
    reviewer_report="$platform_arg"
    refuse "$reason"
  fi
  if ! reviews_json="$(gh api "repos/$repo/pulls/$pr_number/reviews" --paginate --slurp 2>/dev/null)"; then
    escalate review-fetch-failed
  fi
  # Round 32 (PRRT_kwDORWAxaM6nCoxI): bind formal reviews to the head's
  # current occupancy as well — a review submitted during an earlier
  # occupancy of the same SHA (force-push A -> B -> A) is not a verdict on
  # the second. Reviews GitHub recorded after the last head transition only.
  _occupancy_out="[]"
  _occupancy_reviews_out="[]"
  codex_current_occupancy_comment_ids
  local _occ_reviews="$_occupancy_reviews_out"
  if ! latest_review="$(printf '%s\n' "${reviews_json:-[]}" | jq -c --arg bot "$bot_login_arg" --arg sha "$head_sha" --argjson occr "$_occ_reviews" '
        [ .[]?[]
          | select(
              (((.user.login // "") == $bot) or ((.user.login // "") == ($bot | sub("\\[bot\\]$"; ""))) or ((.user.login // "") == ($bot + "[bot]")))
              and ((.commit_id // .commitId // "") == $sha)
              and ((.id // 0) as $rid | ($occr | index($rid)) != null)
              # Round 30 (PRRT_kwDORWAxaM6nCAK8): only a live review verdict
              # is completion evidence. A DISMISSED (or PENDING / unknown
              # state) review is no verdict at all and must not become
              # latest_review.
              and (((.state // "") == "APPROVED") or ((.state // "") == "COMMENTED") or ((.state // "") == "CHANGES_REQUESTED"))
            )
        ]
        | sort_by(.submitted_at // "")
        | last
      ' 2>/dev/null)"; then
    escalate review-parse-failed
  fi
  # Round 25 (PRRT_kwDORWAxaM6m6_DC): PR-Agent publishes ONLY a SHA-pinned
  # "PR Reviewer Guide" issue comment and shares the default github-actions[bot]
  # identity with unrelated automation, so a formal review by that login is
  # never PR-Agent completion evidence — always take the adapter path.
  if [ "$platform_arg" = "pr-agent" ]; then
    latest_review=""
  fi
  if [ -z "$latest_review" ] || [ "$latest_review" = "null" ]; then
    # Round 16: the completion adapters return 0 (clean evidence — findings
    # are then counted through the shared scan), 1 (no readable evidence —
    # fail closed below), or 2 (blocking evidence on the current head —
    # refuse blocking-findings with the needs-fixes annotation).
    _adapter_rc=0
    comment_only_completion_evidence "$platform_arg" "$bot_login_arg" || _adapter_rc=$?
    if [ "$_adapter_rc" -eq 0 ] && [ "$platform_arg" = "codex-github" ] \
        && codex_unavailability_notice_present "$bot_login_arg" "$reviewer_started_at" "$reviewer_started_at"; then
      result="refused"
      reason="reviewer-unavailable"
      reviewer_report="${platform_arg}:review"
      refuse "reviewer-unavailable"
    fi
    if [ "$_adapter_rc" -eq 0 ]; then
      count_reviewer_blocking_findings "$bot_login_arg" "$reviewer_started_at" "$reviewer_started_at" "$platform_arg" 1
      return
    fi
    if [ "$_adapter_rc" -eq 2 ]; then
      annotate_needs_fixes_best_effort
      result="refused"
      reason="blocking-findings"
      blocking_count=1
      refuse "blocking-findings"
    fi
    # Human waiver (#2276): codex-github left no review and no verdict
    # comment on this head (a blocking verdict was refused above, a clean one
    # returned). An unavailability notice is never waived: the reviewer is
    # currently unavailable, which the waiver does not cover. Only a notice
    # posted during the CURRENT head's occupancy counts, so an old notice
    # from an earlier head does not block this head forever; when GitHub
    # recorded no head transition for head_sha the scan stays unbounded
    # (fail closed).
    if [ "$platform_arg" = "codex-github" ]; then
      _occupancy_out="[]"
      _occupancy_reviews_out="[]"
      codex_current_occupancy_comment_ids
      if [ "$_occupancy_boundary_found" = 1 ]; then
        _waiver_notice_occupancy="$_occupancy_out"
      else
        _waiver_notice_occupancy="null"
      fi
      if codex_unavailability_notice_present "$bot_login_arg" "" "" "$_waiver_notice_occupancy"; then
        result="refused"
        reason="reviewer-unavailable"
        reviewer_report="${platform_arg}:review"
        refuse "reviewer-unavailable"
      fi
    fi
    # A waiver is bound to the head SHA AND to the current head occupancy:
    # after A -> B -> A, a waiver recorded during A's first occupancy must
    # not become valid again, so its comment must sit in the server-ordered
    # occupancy set. No recorded head transition accepts no waiver. A failed
    # comment or permission read inside the lookup grants no waiver.
    if [ "$platform_arg" = "codex-github" ] &&
        reviewer_waiver_json="$(workflow_reviewer_waiver_json "$repo" "$pr_number" "$head_sha" codex-github)"; then
      if waiver_in_current_occupancy "$reviewer_waiver_json"; then
        # A waiver covers a reviewer that never ran, not findings it already
        # left. Count the bot's inline findings, reviews and unresolved
        # non-outdated threads on this head exactly as every other evidence
        # path does (persist=1, no time bound), and refuse on any, so a
        # dismissed review cannot hide an open finding behind a waiver. A
        # failed read escalates inside the scan.
        count_reviewer_blocking_findings "$bot_login_arg" "" "" "$platform_arg" 1
        if [ "$scan_blocking_count" -gt 0 ]; then
          reviewer_waiver_json='null'
          annotate_needs_fixes_best_effort
          result="refused"
          reason="blocking-findings"
          blocking_count="$scan_blocking_count"
          reviewer_report="${platform_arg}:review"
          refuse "blocking-findings"
        fi
        reviewer_waiver_platform="$platform_arg"
        reviewer_started_at=""
        return
      fi
      reviewer_waiver_json='null'
    fi
    # Clear only this platform's own waiver: a later comment-only platform
    # refusing here must not erase codex-github's waiver fields from the same
    # run's verdict.
    if [ "${reviewer_waiver_platform:-}" = "$platform_arg" ]; then
      reviewer_waiver_platform=""
      reviewer_waiver_json='null'
    fi
    result="refused"
    reason="reviewer-check-absent"
    reviewer_report="${platform_arg}:review"
    refuse "reviewer-check-absent"
  fi
  reviewer_started_at="$(printf '%s\n' "$latest_review" | jq -r '.submitted_at // ""' 2>/dev/null)" || escalate review-parse-failed
  # Round 21 (PRRT_kwDORWAxaM6m6dJ1): a review existing for this head does not
  # exempt the platform's root-comment surface — codex-github-reviewer.sh
  # combines review and SHA-pinned root-comment evidence by timestamp. A
  # blocking SHA-pinned root verdict at or after this review (a same-head
  # rerun) refuses; an older one is superseded by the newer review. An
  # unreadable root-comment surface escalates inside the adapter (fail closed).
  # Round 28 (PRRT_kwDORWAxaM6nBlmk): claude-code-action-reviewer.sh requires
  # the NEWEST dispatched Actions run to complete successfully with a log that
  # proves a review executed. An older formal review must not certify the head
  # while a newer same-head rerun is queued, failed, or a no-op, so the run
  # adapter is consulted even when a review exists; anything but clean run
  # evidence refuses (fail closed). Findings are still scanned below.
  if [ "$platform_arg" = "claude-code-action" ]; then
    _saved_started_at="$reviewer_started_at"
    _adapter_rc=0
    comment_only_completion_evidence "$platform_arg" "$bot_login_arg" || _adapter_rc=$?
    reviewer_started_at="$_saved_started_at"
    if [ "$_adapter_rc" -ne 0 ]; then
      result="refused"
      reason="reviewer-check-absent"
      reviewer_report="${platform_arg}:review"
      refuse "reviewer-check-absent"
    fi
  fi
  if [ "$platform_arg" = "codex-github" ]; then
    _root_blocking_created=""
    _saved_started_at="$reviewer_started_at"
    _adapter_rc=0
    comment_only_completion_evidence "$platform_arg" "$bot_login_arg" || _adapter_rc=$?
    # rc 0: the newest SHA-pinned root verdict is clean — its created_at
    # bounds unavailability notices (a clean re-run after a notice clears it).
    _root_clean_created=""
    if [ "$_adapter_rc" -eq 0 ]; then
      _root_clean_created="$reviewer_started_at"
    fi
    reviewer_started_at="$_saved_started_at"
    # Round 26 (PRRT_kwDORWAxaM6m7JN-): codex_combine_terminal_evidence makes
    # the STRICTLY newer of review / SHA-pinned root verdict authoritative. A
    # strictly newer clean root verdict supersedes the older review (even a
    # CHANGES_REQUESTED one) — the findings scan then starts at the root
    # verdict with no persisted change request. An equal timestamp is a tie
    # and stays fail-closed (the review still governs).
    _root_supersedes=0
    if [ "$_adapter_rc" -eq 0 ] && [ -n "$_root_clean_created" ] && [ "$reviewer_started_at" \< "$_root_clean_created" ]; then
      _root_supersedes=1
    fi
    if [ "$_adapter_rc" -eq 2 ] && [ -n "$_root_blocking_created" ] && ! [ "$_root_blocking_created" \< "$reviewer_started_at" ]; then
      annotate_needs_fixes_best_effort
      result="refused"
      reason="blocking-findings"
      blocking_count=1
      refuse "blocking-findings"
    fi
    # Round 22 (PRRT_kwDORWAxaM6m6led): see codex_unavailability_notice_present.
    if codex_unavailability_notice_present "$bot_login_arg" "$reviewer_started_at" "$_root_clean_created"; then
      result="refused"
      reason="reviewer-unavailable"
      reviewer_report="${platform_arg}:review"
      refuse "reviewer-unavailable"
    fi
    if [ "$_root_supersedes" -eq 1 ]; then
      reviewer_started_at="$_root_clean_created"
      count_reviewer_blocking_findings "$bot_login_arg" "$reviewer_started_at" "$reviewer_started_at" "$platform_arg" 0
      return
    fi
  fi
  # Inline bound (thread PRRT_kwDORWAxaM6m1pGF): earliest of submitted_at and
  # the review's own inline comments' earliest created_at. Comments fetch
  # failures escalate fail-closed — an unreadable finding surface is an
  # unreadable verdict.
  local review_id comments_json inline_earliest inline_bound
  review_id="$(printf '%s\n' "$latest_review" | jq -r '.id // 0' 2>/dev/null)" || escalate review-parse-failed
  if ! comments_json="$(gh api "repos/$repo/pulls/$pr_number/comments" --paginate --slurp 2>/dev/null)"; then
    escalate review-comment-fetch-failed
  fi
  inline_earliest="$(printf '%s\n' "${comments_json:-[]}" | jq -r --argjson rid "$review_id" '
        [ .[]?[]
          | select(((.pull_request_review_id // 0) == $rid))
          | (.created_at // "")
        ]
        | min // empty
      ' 2>/dev/null)" || inline_earliest=""
  inline_bound="$reviewer_started_at"
  if [ -n "$inline_earliest" ] && [ "$inline_earliest" \< "$reviewer_started_at" ]; then
    inline_bound="$inline_earliest"
  fi
  count_reviewer_blocking_findings "$bot_login_arg" "$reviewer_started_at" "$inline_bound" "$platform_arg" 1
}

# codex_root_comment_body_is_approved <body> — round 17 (PRRT_kwDORWAxaM6m2604).
# The canonical Codex clean classifier, replicated EXACTLY (with provenance)
# from codex-github-reviewer.sh rather than invented here: the loop script
# sources codex-github-evidence-lib.sh at line 93 with no library-mode gate
# (its $0 argv parsing would break under a `source`), so the
# CODEX_APPROVED_TEMPLATES / codex_response_is_approved definitions are
# reproduced byte-for-byte below. Provenance: codex-github-reviewer.sh
# CODEX_APPROVED_TEMPLATES (~line 823), codex_response_is_approved (~line
# 842), CODEX_BLOCKING_PATTERN (~lines 475-521),
# codex_normalize_whitespace (~line 725), codex_strip_quoted_spans /
# codex_strip_not_only_idiom / codex_response_is_blocking (~lines 640-685).
# DO NOT simplify this into a substring test: the classifier's guarantee is
# that after complete leading HTML metadata comments (#1980), the ENTIRE
# remaining whitespace-normalized body reproduces the approved template exactly
# — a clean sentence plus injected blocking text
# ("Must fix ...") matches the sentence but never the whole-body template,
# and blocking markers are checked FIRST so a disguised rejection always
# loses.
CODEX_BLOCKING_PATTERN='(changes[[:space:]]+requested|blocking[[:space:]]+issues?[[:space:]]*:|blocking[[:space:]]+finding|blocking:|must[[:space:]]+fix|action[[:space:]]+required|required:|❌)'
CODEX_NEGATION_WORDS='(not|isn.t|is[[:space:]]+not|are[[:space:]]+not|aren.t|was[[:space:]]+not|wasn.t|were[[:space:]]+not|weren.t|cannot|can.t|could[[:space:]]+not|couldn.t|will[[:space:]]+not|won.t|would[[:space:]]+not|wouldn.t|does[[:space:]]+not|doesn.t|do[[:space:]]+not|don.t|has[[:space:]]+not|hasn.t|have[[:space:]]+not|haven.t|had[[:space:]]+not|hadn.t|should[[:space:]]+not|shouldn.t|must[[:space:]]+not|mustn.t|never|unable[[:space:]]+to)'
CODEX_MERGE_REFUSAL_PATTERN="${CODEX_NEGATION_WORDS}[^.!?;,]*(be[[:space:]]+)?merged?"
CODEX_BLOCKING_PATTERN="${CODEX_BLOCKING_PATTERN%)}|${CODEX_MERGE_REFUSAL_PATTERN})"

codex_normalize_whitespace() {
  local text
  text=$(tr '\n\t\r' '   ' <<< "$1" | tr -s ' ')
  sed -E 's/^ //; s/ $//' <<< "$text"
}

codex_strip_not_only_idiom() {
  local body="$1"
  sed -E 's/[Nn][Oo][Tt][[:space:]]+[Oo][Nn][Ll][Yy]//g' <<< "$body"
}

# Strip quoted spans (straight double-quotes, single-quotes, and backtick
# pairs; blockquote lines deleted first), replicated EXACTLY from
# codex-github-reviewer.sh's codex_strip_quoted_spans — the blocking
# classifier runs on the stripped body so quoted example text does not
# produce a blocking false positive. Provenance: codex-github-reviewer.sh
# ~lines 594-640.
codex_strip_quoted_spans() {
  local body="$1"
  local sq="'"
  local no_blockquotes
  no_blockquotes=$(sed -E '/^[[:space:]]*>/d' <<< "$body")
  local nl_placeholder=$'\x01'
  local flattened stripped
  flattened=$(printf '%s' "$no_blockquotes" | tr '\n' "$nl_placeholder")
  stripped=$(sed -E "s/\"[^\"]*\"//g; s/\`[^\`]*\`//g; s/(^|[[:space:]]|${nl_placeholder})${sq}[^${sq}]*${sq}([[:space:].,;:!?]|${nl_placeholder}|\$)/\\1\\2/g" <<< "$flattened")
  printf '%s' "$stripped" | tr "$nl_placeholder" '\n'
}

codex_response_is_blocking() {
  local body="$1" normalized_body
  normalized_body=$(codex_strip_not_only_idiom "$(codex_strip_quoted_spans "$body")")
  grep -qiE "$CODEX_BLOCKING_PATTERN" <<< "$normalized_body"
}

# Must stay byte-identical to codex-github-reviewer.sh's
# CODEX_APPROVED_TEMPLATES (flavor-slot cap 60 since issue #1878, optional
# closing footer paragraph since issue #2354; see that script's comment block
# for both). A parity test in test-pr-review-loop-failure-paths-4.sh fails if
# the two copies drift.
CODEX_APPROVED_TEMPLATES=(
  '^Codex Review: Didn'"'"'t find any major issues\. [^*`[:cntrl:]]{1,60} \*\*Reviewed commit:\*\* `[0-9a-f]{7,40}` <details> <summary>ℹ️ About Codex in GitHub</summary> <br/> \[Your team has set up Codex to review pull requests in this repo\]\(https://chatgpt\.com/codex/cloud/settings/general\)\. Reviews are triggered when you - Open a pull request for review - Mark a draft as ready - Comment "@codex review"\. If Codex has suggestions, it will comment; otherwise it will react with 👍\.( Codex can also answer questions or update the PR\. Try commenting "@codex address that feedback"\.)? </details>$'
)

codex_response_is_approved() {
  local body="$1" normalized template
  normalized=$(codex_normalize_whitespace "$body")
  # #1980: receipts and other HTML metadata may precede the verdict. Consume
  # only complete leading comments, through their FIRST closing delimiter.
  # Never drop inner/trailing content or any part of the visible verdict/footer.
  while [[ "$normalized" == '<!--'* ]]; do
    [[ "$normalized" == *'-->'* ]] || return 1
    normalized=${normalized#*-->}
    normalized=${normalized# }
  done
  for template in "${CODEX_APPROVED_TEMPLATES[@]}"; do
    if grep -qE "$template" <<< "$normalized"; then
      return 0
    fi
  done
  return 1
}

# Blocking-first canonical order (codex-github-reviewer.sh's tiering): a
# blocking marker always wins over an approval, and approval requires the
# whole-body exact-template match.
codex_root_comment_body_is_approved() {
  local body="$1"
  [ -n "$body" ] || return 1
  if codex_response_is_blocking "$body"; then
    return 1
  fi
  codex_response_is_approved "$body"
}

# claude_action_run_log_shows_execution <run_id> — round 17
# (PRRT_kwDORWAxaM6m260z). Mirrors claude-code-action-reviewer.sh's
# verify_claude_code_action_run_log + classify_claude_code_action_log
# acceptance (the call at its line ~413-417): a successful Actions run is
# not proof Claude actually reviewed — claude-code-action exits
# successfully on a no-op (no prompt/trigger). The run log is fetched and
# classified with the same patterns: "noop" (1) and "unknown" (2) both
# fail closed here (return 1); only an explicit execution marker
# ("Trigger result: true" / a context prompt, with no NO PROMPT marker)
# passes. A log-fetch failure also returns 1 (no positive evidence — fail
# closed, never a pass), mirroring verify_claude_code_action_run_log's
# UNAVAILABLE verdict.
claude_action_run_log_shows_execution() {
  local run_id_arg="$1"
  local run_log run_log_status
  run_log="$(mktemp)" || return 1
  run_log_status=0
  # Same fetch as verify_claude_code_action_run_log (claude-code-action-
  # reviewer.sh): `gh run view --log`, not the raw logs-download API (which
  # returns a zip). A fetch failure means no positive execution evidence —
  # fail closed (its UNAVAILABLE verdict), never a pass.
  gh run view "$run_id_arg" --repo "$repo" --log >"$run_log" 2>/dev/null || run_log_status=$?
  if [ "$run_log_status" -ne 0 ]; then
    rm -f "$run_log"
    return 1
  fi
  # classify_claude_code_action_log, verbatim patterns.
  if grep -Eqi 'Context prompt: NO PROMPT|Trigger result: false|No trigger found, skipping remaining steps|"prompt": ""' "$run_log"; then
    rm -f "$run_log"
    return 1
  fi
  if grep -Eqi 'Trigger result: true|Context prompt: .+' "$run_log" \
      && ! grep -Eqi 'Context prompt: NO PROMPT' "$run_log"; then
    rm -f "$run_log"
    return 0
  fi
  rm -f "$run_log"
  return 1
}

# coderabbit_cli_local_ai_ledger_verdict <platform> — round 17
# (PRRT_kwDORWAxaM6m260s). The loop's DURABLE current-head evidence for the
# two pure-CLI ready-phase reviewers (coderabbit-cli, local-ai-reviewer):
# their verdicts persist in the reviewer_loop_history.v1 ledger the loop
# posts as (part of) the "### Automated Reviewer Loop Summary" issue
# comment (workflow-lib.sh's shared render/extract helpers —
# REVIEWER_LOOP_HISTORY_MARKER "<!-- reviewer-loop-history:v1 -->",
# reviewer_loop_history_extract_latest_json,
# reviewer_loop_history_select_latest_summary_record). Each entry's
# platform_results[] carries {platform, result} and the SAME entry's
# reviewed_heads[] carries that platform's reviewed_head — exactly the
# head-pinned per-platform verdict pr-review-loop.sh's own
# reviewer_loop_platform_clean_for_head (#1692) replays clean verdicts
# from, so this is the loop's canonical current-head-pinned surface, not
# a new one. A current-head clean entry (newest for the platform, result
# "clean", reviewed_head == current head) sets _adapter_ledger_clean=1 and
# the entry's updated_at as the findings-window start; anything else —
# absent evidence, a verdict on another head, a not-clean verdict, or an
# unreadable ledger — refuses. Never a silent pass. The bot_login for both
# platforms is empty (workflow-lib.sh bot_login_for_platform), so the
# findings scan for a clean ledger verdict finds nothing (that is the
# round-16 semantics: these reviewers post no GitHub findings surface).
coderabbit_cli_local_ai_ledger_verdict() {
  local platform_arg="$1"
  _adapter_run_head_sha="$head_sha"
  _adapter_run_platform="$platform_arg"
  _adapter_ledger_clean=0
  _adapter_refusal_reason="reviewer-evidence-unreadable"
  _adapter_ledger_started_at=""
  _adapter_evidence_diff=""
  local summary_record ledger_body ledger_started_at payload verdict outcome verdict_head
  local invoker_login
  # Round 18 (thread PRRT_kwDORWAxaM6m36Wn): the marker strings are public,
  # so body-marker selection alone lets ANY PR participant forge a
  # reviewer_loop_history.v1 payload recording `clean` for the current head
  # and gate a merge-label with no reviewer run. The accepted ledger
  # comment must come from a TRUSTED actor: the login pr-review-loop.sh
  # itself posts the summary under (gh pr comment / the comments PATCH run
  # with this same gh token — `gh api user` is that login) OR a comment
  # whose author_association GitHub reports as OWNER / MEMBER /
  # COLLABORATOR (the repo's write-trust domain; the loop can be run by any
  # collaborator, so the trust check must not pin only THIS invoker's
  # login). The author filter lives in THIS caller's jq, not in
  # workflow-lib.sh's shared reviewer_loop_history_select_latest_summary_
  # record — that helper's other callers (pr-review-loop.sh's own cycle
  # counting and label restore) operate inside the loop's own trust domain
  # where the comment was posted by the loop itself, so their semantics
  # stay unchanged. Fail closed: an unreadable invoker lookup or a fetch/
  # parse failure with no trusted comment refuses (absent), never passes.
  if ! invoker_login="$(gh api user --jq '.login // ""' 2>/dev/null)"; then
    invoker_login=""
  fi
  local _candidates _cand _cand_login _perm
  summary_record=""
  if ! _candidates="$(gh api "repos/$repo/issues/$pr_number/comments" --paginate --slurp 2>/dev/null | jq -c '
        [ .[]?[]
          | select(
              (.body // "" | contains("### Automated Reviewer Loop Summary")) and
              (.body // "" | contains("*Posted automatically by `pr-review-loop.sh`.*"))
            )
        ]
        | sort_by(.created_at)
        | reverse
        | .[]
      ' 2>/dev/null)"; then
    _candidates=""
  fi
  # Round 19 (thread PRRT_kwDORWAxaM6m5slC): author_association MEMBER /
  # COLLABORATOR describes a relationship, not write capability. Trust is
  # the invoker's own login (the token that posts the loop summary) or a
  # live repository-permission lookup — the same
  # repos/{repo}/collaborators/{user}/permission the repository's own
  # authorization gates query — returning admin / maintain / write. A
  # failed lookup leaves that candidate untrusted (fail closed). Newest
  # trusted candidate wins; untrusted newer forgeries are skipped.
  while IFS= read -r _cand; do
    [ -n "$_cand" ] || continue
    _cand_login="$(printf '%s\n' "$_cand" | jq -r '.user.login // ""' 2>/dev/null)" || continue
    [ -n "$_cand_login" ] || continue
    if [ -n "$invoker_login" ] && [ "$_cand_login" = "$invoker_login" ]; then
      summary_record="$_cand"
      break
    fi
    if _perm="$(gh api "repos/$repo/collaborators/$_cand_login/permission" --jq '.permission // ""' 2>/dev/null)"; then
      case "$_perm" in
        admin|maintain|write) summary_record="$_cand"; break ;;
      esac
    fi
  done <<<"$_candidates"
  if [ -z "$summary_record" ]; then
    # No TRUSTED summary comment (only forged/untrusted bodies, or none at
    # all), or a fetch/parse failure: absent evidence.
    _adapter_refusal_reason="reviewer-check-absent"
    return
  fi
  ledger_started_at="$(printf '%s\n' "$summary_record" | jq -r '.created_at // ""' 2>/dev/null)"
  ledger_body="$(printf '%s\n' "$summary_record" | jq -r '.body // ""' 2>/dev/null)"
  payload="$(printf '%s\n' "$ledger_body" | reviewer_loop_history_extract_latest_json 2>/dev/null)"
  [ -n "$payload" ] || { _adapter_refusal_reason="reviewer-check-absent"; return; }
  if ! printf '%s\n' "$payload" | jq -e --arg schema "reviewer_loop_history.v1" \
        '.schema == $schema and ((.entries | type) == "array")' >/dev/null 2>&1; then
    _adapter_refusal_reason="reviewer-evidence-unreadable"
    return
  fi
  verdict="$(printf '%s\n' "$payload" | jq -c --arg platform "$platform_arg" '
      . as $root
      | (.entries // []) as $entries
      | [ $entries[]
          | . as $entry
          | ((.platform_results // [])[]
             | select(.platform == $platform)
             | {outcome: (.result // "unknown"), raw_reason: (.raw_reason // ""),
                evidence_snapshot_sha256: (.evidence_snapshot_sha256 // ""),
                evidence_manifest: (.evidence_manifest // {}),
                head_sha: (
                  ($entry.reviewed_heads // [])
                  | map(select(.platform == $platform))
                  | last
                  | .reviewed_head // ""
                ),
                iteration: ($entry.iteration // 0)})
        ] as $verdicts
      | if ($verdicts | length) > 0 then
          ($verdicts | sort_by(.iteration) | last)
        else
          {outcome: "not_yet_run", head_sha: "", iteration: 0}
        end
      ' 2>/dev/null)" || verdict=""
  [ -n "$verdict" ] && [ "$verdict" != "null" ] || { _adapter_refusal_reason="reviewer-evidence-unreadable"; return; }
  outcome="$(printf '%s\n' "$verdict" | jq -r '.outcome // "unknown"' 2>/dev/null)"
  verdict_head="$(printf '%s\n' "$verdict" | jq -r '.head_sha // ""' 2>/dev/null)"
  case "$outcome" in
    clean) ;;
    # #1789: no_verdict_yet (a waiting record or a kept expired-wait skip) is
    # an absent verdict, never a pass.
    not_yet_run|unknown|no_verdict_yet) _adapter_refusal_reason="reviewer-check-absent"; return ;;
    # #2116: a local-ai-reviewer skip recorded as a human override passes only
    # when the ledger names THIS head and the live override marker is still
    # valid for it now (author still has write access, marker not removed).
    # The ledger record alone is not trusted; any other skip still refuses.
    skipped)
      if [ "$platform_arg" = local-ai-reviewer ] &&
          [ "$(printf '%s\n' "$verdict" | jq -r '.raw_reason // ""' 2>/dev/null)" = human_override ] &&
          [ -n "$verdict_head" ] && [ "$verdict_head" = "$head_sha" ] &&
          workflow_reviewer_human_override_json "$repo" "$pr_number" "$head_sha" local-ai-reviewer >/dev/null; then
        _adapter_ledger_started_at="${ledger_started_at:-}"
        _adapter_ledger_clean=1
        return
      fi
      _adapter_refusal_reason="reviewer-evidence-unreadable"; return ;;
    *) _adapter_refusal_reason="reviewer-evidence-unreadable"; return ;;
  esac
  if [ -z "$verdict_head" ] || [ "$verdict_head" != "$head_sha" ]; then
    # Clean, but on another head (or no head recorded) — stale evidence.
    _adapter_refusal_reason="reviewer-check-absent"
    return
  fi
  if [ "$platform_arg" = local-ai-reviewer ]; then
    local context fingerprint
    fingerprint="$(printf '%s' "$verdict" | jq -r '.evidence_snapshot_sha256 // ""')"
    [ -n "$fingerprint" ] || { _adapter_refusal_reason=reviewer-evidence-unreadable; return; }
    context="$(mktemp)" || return
    if ! workflow_collect_review_evidence "$repo" "$pr_number" "$head_sha" "$context"; then
      _adapter_evidence_diff='{"status":"context_unavailable","changes":[]}'
      rm -f "$context"; _adapter_refusal_reason=reviewer-evidence-unreadable; return
    fi
    if [ "$(jq -r .snapshot_sha256 "$context")" != "$fingerprint" ]; then
      _adapter_evidence_diff='{"status":"diagnostic_unavailable","changes":[]}'
      local manifest_file
      manifest_file="$(mktemp)" || { rm -f "$context"; return; }
      if ! printf '%s' "$verdict" | jq '.evidence_manifest // {}' >"$manifest_file" ||
          ! _adapter_evidence_diff="$(python3 "$SCRIPT_DIR/review-evidence-context.py" diff \
            --context "$context" --manifest "$manifest_file" --expected-sha "$fingerprint")"; then
        _adapter_evidence_diff='{"status":"diagnostic_unavailable","changes":[]}'
      fi
      rm -f "$manifest_file"
      rm -f "$context"; _adapter_refusal_reason=reviewer-evidence-unreadable; return
    fi
    rm -f "$context"
  fi
  _adapter_ledger_started_at="${ledger_started_at:-}"
  _adapter_ledger_clean=1
}

# codex_current_occupancy_comment_ids — round 31 (PRRT_kwDORWAxaM6nCTd8).
# Sets _occupancy_out (issue-comment ids) and _occupancy_reviews_out (review
# ids) to JSON arrays of the database ids that GitHub recorded
# AFTER the current head last became the PR head. A force-push A -> B -> A
# leaves A's first-occupancy Codex root comment (SHA-pinned to A) on the PR;
# the marker alone matches the current head again although no review ran
# during the second occupancy. codex_scan_comment_evidence bounds evidence by
# an occupancy boundary; this mirrors it with the server-ordered timeline: the
# boundary is the LAST PullRequestCommit for the head oid or
# HeadRefForcePushedEvent whose afterCommit is the head oid, and only
# IssueComment nodes after it qualify. A failed or empty fetch escalates
# codex-occupancy-timeline-fetch-failed. A response with GraphQL errors, no
# pull request, timeline nodes that are not a list, no pages, or an
# IssueComment / PullRequestReview node after the boundary without a
# databaseId escalates codex-occupancy-timeline-parse-failed: an unreadable
# timeline is never read as an empty one. When no boundary is found, the
# sets are empty and _occupancy_boundary_found is 0; the codex-github waiver
# path then accepts no waiver and falls back to the unbounded notice scan,
# while the greptile path treats an empty set as no current-occupancy
# evidence.
codex_current_occupancy_comment_ids() {
  local _o_owner="${repo%%/*}" _o_name="${repo#*/}" _o_json
  if ! _o_json="$(gh api graphql --paginate --slurp \
        -f query='query($owner:String!,$repo:String!,$pr:Int!,$endCursor:String){repository(owner:$owner,name:$repo){pullRequest(number:$pr){timelineItems(first:100,after:$endCursor){pageInfo{hasNextPage endCursor} nodes{__typename ...on PullRequestCommit{commit{oid}} ...on HeadRefForcePushedEvent{afterCommit{oid}} ...on IssueComment{databaseId} ...on PullRequestReview{databaseId}}}}}}' \
        -f owner="$_o_owner" -f repo="$_o_name" -F pr="$pr_number" 2>/dev/null)" \
      || [ -z "$_o_json" ]; then
    escalate codex-occupancy-timeline-fetch-failed
  fi
  # A GraphQL error, a null pullRequest, or a page without an array of
  # timeline nodes is an UNREADABLE timeline, never an empty one, so the shape
  # guard errors before any node is read.
  if ! _occupancy_out="$(printf '%s\n' "$_o_json" | jq -c --arg sha "$head_sha" '
        . as $pages
        | if ($pages | length) == 0
             or ([ $pages[]? | select(((.errors // null) != null) or (((.data.repository.pullRequest.timelineItems.nodes) | type) != "array")) ] | length) > 0
          then error("occupancy timeline unreadable") else . end
        | [ .[]?.data.repository.pullRequest.timelineItems.nodes[]? ] as $n
        | ([ $n | to_entries[]
             | select(
                 (.value.__typename == "PullRequestCommit" and ((.value.commit.oid // "" | ascii_downcase) == ($sha | ascii_downcase)))
                 or (.value.__typename == "HeadRefForcePushedEvent" and ((.value.afterCommit.oid // "" | ascii_downcase) == ($sha | ascii_downcase)))
               )
             | .key
           ] | last) as $b
        | if $b == null then {b: false, c: [], r: []}
          else {
            b: true,
            c: [ $n[($b + 1):][] | select(.__typename == "IssueComment") | (.databaseId // error("occupancy timeline node without databaseId")) ],
            r: [ $n[($b + 1):][] | select(.__typename == "PullRequestReview") | (.databaseId // error("occupancy timeline node without databaseId")) ]
          }
          end
      ' 2>/dev/null)"; then
    escalate codex-occupancy-timeline-parse-failed
  fi
  # _occupancy_boundary_found is 1 when GitHub recorded a head transition for
  # head_sha and 0 when none was found.
  _occupancy_boundary_found="$(printf '%s\n' "$_occupancy_out" | jq -r 'if .b then 1 else 0 end' 2>/dev/null)" || escalate codex-occupancy-timeline-parse-failed
  _occupancy_reviews_out="$(printf '%s\n' "$_occupancy_out" | jq -c '.r' 2>/dev/null)" || escalate codex-occupancy-timeline-parse-failed
  _occupancy_out="$(printf '%s\n' "$_occupancy_out" | jq -c '.c' 2>/dev/null)" || escalate codex-occupancy-timeline-parse-failed
}

# comment_only_completion_evidence <platform> <bot_login> — round 15 (PR
# #1818 thread PRRT_kwDORWAxaM6m1pF_): non-review completion evidence for
# hosted comment-only reviewers, mirroring exactly what the loop's own
# platform readers accept. Round 16 (threads PRRT_kwDORWAxaM6m2Os_,
# PRRT_kwDORWAxaM6m2OtD, PRRT_kwDORWAxaM6m2OtK) tightened the codex-github
# adapter and added three more:
#   - codex-github: a root PR comment (issue comment) by the bot whose body
#     is SHA-pinned terminal evidence — a backticked "Reviewed commit"
#     marker whose token pins the current head (offset-zero prefix in
#     either direction, the same prefix classification codex_marker_classify
#     accepts) AND the approved clean sentence ("Didn't find any major
#     issues", the approved-template verdict sentence
#     codex-github-reviewer.sh matches). A SHA-pinned body WITHOUT the clean
#     sentence is the loop classifier's unrecognized/needs-fixes verdict
#     (every other terminal body safe-fails) — returned as rc 2, never a
#     pass (round-15's OR over the two markers let a "Codex Review: Needs
#     fixes ... Reviewed commit: <HEAD>" body pass clean).
#   - greptile: a `+1` reaction by the bot on the latest "@greptile review"
#     trigger comment — run_greptile_review's completion signal.
#   - claude-code-action: the loop's claude-code-action-reviewer.sh accepts
#     a successful GitHub Actions run (workflow_dispatch, the configured
#     workflow file, run-name "PR #<n>"-scoped when any candidate carries
#     one, newest by created_at) with no CHANGES_REQUESTED review from the
#     bot — the findings leg is the shared review scan the caller runs.
#   - pr-agent: run_pr_agent_review's completion surface — the latest issue
#     comment by the bot whose body contains "PR Reviewer Guide" and the
#     visible head marker, classified by the shared stdin classifier
#     that _pr_agent_classify applies ("No major issues detected" clean; hard-blocker focus-area
#     labels needs-fixes; unreadable section needs-fixes).
#   - coderabbit-cli / local-ai-reviewer: both reviewer scripts are pure-CLI
#     readers (coderabbit-cli-reviewer.sh and local-ai-reviewer.sh make no
#     `gh api` write call — only `gh pr view` / `gh pr diff`), so neither
#     leaves a review/comment/issue-comment surface of its own; since round
#     17 (PRRT_kwDORWAxaM6m260s) their ONE readable durable surface — the
#     loop's reviewer_loop_history.v1 ledger — IS consumed: a
#     current-head-pinned clean verdict from that ledger (the same
#     #1692-per-head replay evidence pr-review-loop.sh trusts) passes,
#     and absent/stale/not-clean/unreadable ledger evidence still refuses
#     fail-closed (reviewer-check-absent / reviewer-evidence-unreadable).
# On a clean match: sets reviewer_started_at (the evidence's timestamp —
# the comment's created_at / the trigger comment's created_at / the run's
# created_at, the same window start the loop scans findings from) and
# returns 0. Returns 1 when the platform has no readable evidence (caller
# refuses reviewer-check-absent — fail closed for genuinely absent
# evidence). Returns 2 when the platform's own readable evidence is a
# BLOCKING verdict for the current head (caller refuses blocking-findings
# with the needs-fixes annotation). Fetch/parse failures escalate
# fail-closed; a reactions read failure returns 1 (refusal), never a pass.
comment_only_completion_evidence() {
  local platform_arg="$1" bot_login_arg="$2"
  local issue_comments_json entries entry body created token trigger reactions_json
  case "$platform_arg" in
    codex-github|greptile|claude-code-action|pr-agent) ;;
    *) return 1 ;;
  esac
  if ! issue_comments_json="$(gh api "repos/$repo/issues/$pr_number/comments" --paginate --slurp 2>/dev/null)"; then
    escalate issue-comment-fetch-failed
  fi
  case "$platform_arg" in
    codex-github)
      _occupancy_out="[]"
      codex_current_occupancy_comment_ids
      local _occupancy_ids="$_occupancy_out"
      if ! entries="$(printf '%s\n' "${issue_comments_json:-[]}" | jq -c --arg bot "$bot_login_arg" --arg plain "${bot_login_arg%\[bot\]}" --argjson occ "$_occupancy_ids" '
            [ .[]?[]
              | select(
                  (((.user.login // "") == $bot) or ((.user.login // "") == $plain) or ((.user.login // "") == ($bot + "[bot]")))
                  and ((.id // 0) as $cid | ($occ | index($cid)) != null)
                )
              | {created_at: (.created_at // ""), body: (.body // "")}
            ]
            | sort_by(.created_at)
            | reverse
            | .[]
          ' 2>/dev/null)"; then
        escalate issue-comment-parse-failed
      fi
      local _clean_seen_created=""
      while IFS= read -r entry; do
        [ -n "$entry" ] || continue
        body="$(printf '%s\n' "$entry" | jq -r '.body // ""' 2>/dev/null)"
        created="$(printf '%s\n' "$entry" | jq -r '.created_at // ""' 2>/dev/null)"
        # Only SHA-pinned terminal evidence ("Reviewed commit" + backticked
        # token naming the current head) participates; offset-zero prefix in
        # either direction, the same prefix classification
        # codex_marker_classify accepts.
        case "$body" in
          *"Reviewed commit"*) ;;
          *) continue ;;
        esac
        # shellcheck disable=SC2016  # single quotes deliberate: the sed program must not expand
        token="$(printf '%s\n' "$body" | sed -n 's/.*Reviewed commit:\{0,1\}[^`]*`\([^`]*\)`.*/\1/p' | tail -n1)"
        [ -n "$token" ] || continue
        if [ "${head_sha#"$token"}" != "$head_sha" ] || [ "${token#"$head_sha"}" != "$token" ]; then
          # SHA-pinned terminal evidence — the verdict is classified with
          # codex-github-reviewer.sh's CANONICAL classifier, not a substring
          # test (PRRT_kwDORWAxaM6m2604): a body carrying the clean sentence
          # PLUS injected/later blocking text ("Must fix ...") passes the
          # sentence but never the canonical whole-body exact-template match.
          # codex_root_comment_body_is_approved below mirrors the canonical
          # blocking-first, approved-template-exact order.
          # Round 31 (PRRT_kwDORWAxaM6nCTd8 sibling, tie-break): entries are
          # newest-first; on an exact created_at tie (second resolution) any
          # non-approved verdict must outrank an approval, as the canonical
          # selector ranks non-clean evidence ahead of approval on ties.
          if [ -n "$_clean_seen_created" ] && [ "$created" != "$_clean_seen_created" ]; then
            reviewer_started_at="$_clean_seen_created"
            return 0
          fi
          if codex_root_comment_body_is_approved "$body"; then
            if [ -z "$_clean_seen_created" ]; then
              _clean_seen_created="$created"
            fi
            continue
          fi
          _root_blocking_created="$created"
          return 2
        fi
      done <<< "$entries"
      if [ -n "$_clean_seen_created" ]; then
        reviewer_started_at="$_clean_seen_created"
        return 0
      fi
      return 1
      ;;
    claude-code-action)
      # claude-code-action-reviewer.sh's Phase 2/3 completion signal: a
      # workflow_dispatch run of the configured workflow file, PR-scoped by
      # run-name when any candidate carries one (concurrent dispatch — the
      # #808 run-name mechanism), newest by created_at, status=completed
      # AND conclusion=success — AND, since round 17, bound to the current
      # head and verified to have actually run (PRRT_kwDORWAxaM6m260w /
      # PRRT_kwDORWAxaM6m260z): the run's head_sha (the Actions runs API
      # carries it — the field claude-code-action-reviewer.sh's Phase 1
      # selection has always dispatched against) must equal the current
      # head, and the run log must carry a positive execution marker, the
      # same classify_claude_code_action_log acceptance
      # claude-code-action-reviewer.sh:413-417 applies through
      # verify_claude_code_action_run_log (no-op successes are real).
      # Fail closed: absent, in-progress, failed, stale-head, or no-op
      # runs return 1 (reviewer-check-absent), never a pass.
      local runs_json selected run_created run_head run_id
      runs_json="$(gh api "repos/$repo/actions/runs?event=workflow_dispatch&per_page=100" --paginate --slurp 2>/dev/null)" \
        || escalate workflow-run-fetch-failed
      selected="$(printf '%s\n' "${runs_json:-[]}" | jq -c --arg wf "${CLAUDE_CODE_ACTION_WORKFLOW_FILE:-claude-code-review.yml}" --arg pr "$pr_number" '
          [ .[]?[]?[]? | objects ]
          | [ .[] | select(((.path // "")) | endswith($wf)) ] as $candidates
          # Round 20 (PRRT_kwDORWAxaM6m6Vnb): the Runs API exposes the run-name
          # as display_title (name stays the workflow name); fixtures carrying
          # the run-name in name fall back.
          | ($candidates | if ([ $candidates[] | select(((.display_title // .name) // "") | capture("PR #(?<pr>[0-9]+)(?:[^0-9]|$)")?) ] | length > 0) then
              [ .[] | select((((.display_title // .name) // "") | capture("PR #(?<pr>[0-9]+)(?:[^0-9]|$)")? | .pr) == $pr) ]
            else . end)
          | sort_by(.created_at)
          | reverse
          | first
        ' 2>/dev/null)" || escalate workflow-run-parse-failed
      [ -n "$selected" ] && [ "$selected" != "null" ] || return 1
      if [ "$(printf '%s\n' "$selected" | jq -r '.status // ""')" != "completed" ] \
          || [ "$(printf '%s\n' "$selected" | jq -r '.conclusion // ""')" != "success" ]; then
        return 1
      fi
      # Round 17 (PRRT_kwDORWAxaM6m260w): a successful run whose head_sha is
      # not the current head is STALE — it certifies a prior (already
      # superseded) head, never the unreviewed new one.
      run_head="$(printf '%s\n' "$selected" | jq -r '.head_sha // ""')"
      [ -n "$run_head" ] || return 1
      [ "$run_head" = "$head_sha" ] || return 1
      # Round 17 (PRRT_kwDORWAxaM6m260z): conclusion=success alone is not
      # proof the reviewer actually ran — claude-code-action exits
      # successfully on a no-op (no prompt/trigger). Fetch the run log and
      # apply the SAME acceptance verify_claude_code_action_run_log applies
      # (classify_claude_code_action_log): fail closed on a no-op, an
      # unreadable, or an execution-marker-less log.
      run_id="$(printf '%s\n' "$selected" | jq -r '.id // ""')"
      [ -n "$run_id" ] || return 1
      claude_action_run_log_shows_execution "$run_id" || return 1
      run_created="$(printf '%s\n' "$selected" | jq -r '.created_at // ""')"
      reviewer_started_at="$run_created"
      return 0
      ;;
    pr-agent)
      # run_pr_agent_review's strict_sha completion surface: the bot's
      # latest issue comment carrying the head SHA and "PR Reviewer Guide",
      # classified with _pr_agent_classify's rules. A hard-blocker
      # focus-area label (Critical / Must Fix / Breaking Change / Security
      # Concern / API Change / Backward Compatibility) or an unreadable
      # focus section is needs_fixes → rc 2 (blocking). "No major issues
      # detected" is clean.
      local pragent_entry
      pragent_entry="$(printf '%s\n' "${issue_comments_json:-[]}" | jq -c --arg bot "$bot_login_arg" --arg sha "$head_sha" '
          [ .[]?[]
            | select(
                (((.user.login // "") == $bot) or ((.user.login // "") == ($bot | sub("\\[bot\\]$"; ""))) or ((.user.login // "") == ($bot + "[bot]")))
              )
            | select(((.body // "") | gsub("<!--[\\s\\S]*?-->"; "")) as $visible
                  | ($visible | test("PR Reviewer Guide"; "i"))
                    and ($visible | split("\n") | any(test("^(?:#### \\(Review updated until commit https://[^/[:space:]]+/[^/[:space:]]+/[^/[:space:]]+/commit/" + $sha + "\\)|commit: " + $sha + ")[[:space:]]*$"))))
          ]
          | sort_by(.updated_at // .created_at)
          | last // empty
        ' 2>/dev/null)" || escalate issue-comment-parse-failed
      [ -n "$pragent_entry" ] || return 1
      body="$(printf '%s\n' "$pragent_entry" | jq -r '.body // ""')"
      created="$(printf '%s\n' "$pragent_entry" | jq -r '.created_at // ""')"
      local pragent_verdict
      pragent_verdict="$(workflow_pr_agent_evidence_verdict "$repo" "$pr_number" "$head_sha" "$(printf '%s' "$pragent_entry" | jq -r .id)" "$body")" || escalate issue-comment-parse-failed
      case "$pragent_verdict" in
        clean) reviewer_started_at="$created"; return 0 ;;
        needs_fixes) return 2 ;;
        *) return 1 ;;
      esac
      ;;
    greptile)
      # Round 18 (thread PRRT_kwDORWAxaM6m36Wu): the trigger must belong to
      # the CURRENT review cycle — run_greptile_review clears an
      # already-reacted recent trigger and posts a new one, so a `+1` on a
      # trigger from a PRIOR cycle certifies the prior head's already-
      # consumed cycle, not this head. Round 17 bound this to the head
      # commit's `.commit.committer.date`, but that is AUTHOR-CONTROLLED
      # metadata: a commit created (or backdated via GIT_COMMITTER_DATE)
      # before an already-reacted trigger and pushed afterwards satisfies
      # the round-17 comparison while the push was never observed. The
      # binding is now GitHub's SERVER-RECORDED timeline: the GraphQL PR
      # timelineItems list, where GitHub appends a PullRequestCommit node
      # for the head SHA only when it OBSERVES the push. The trigger's
      # IssueComment node must appear AFTER the head commit's
      # PullRequestCommit node in that server-ordered list — an ordering
      # no committer-date forgery can move (pushedDate itself is null on
      # this repository's commits, so node order is the only server-side
      # push observation available). A timeline fetch/parse failure
      # escalates fail-closed; a trigger the server ordered before the
      # head commit refuses (absent evidence).
      # Round 32 (PRRT_kwDORWAxaM6nCoxN): the trigger must be an issue comment
      # GitHub recorded AFTER the LAST head transition (latest PullRequestCommit
      # / HeadRefForcePushedEvent for the head oid), not the first — after a
      # force-push A -> B -> A the first-occupancy trigger sits in the suffix of
      # the first matching commit node and would certify the second occupancy.
      # The occupancy set is the shared server-ordered boundary; a
      # timeline read failure escalates fail-closed.
      _occupancy_out="[]"
      _occupancy_reviews_out="[]"
      codex_current_occupancy_comment_ids
      trigger="$(printf '%s\n' "${issue_comments_json:-[]}" | jq -c --argjson occ "$_occupancy_out" '
        [ .[]?[]
          | select((.body // "") == "@greptile review")
          | select((.id // 0) as $cid | ($occ | index($cid)) != null)
          | {id: (.id // 0), created_at: (.created_at // "")}
        ]
        | sort_by(.created_at)
        | last // empty
      ' 2>/dev/null)"
      [ -n "$trigger" ] || return 1
      local trigger_id
      trigger_id="$(printf '%s\n' "$trigger" | jq -r '.id // 0' 2>/dev/null)"
      [ "$trigger_id" != "0" ] || return 1
      if ! reactions_json="$(gh api "repos/$repo/issues/comments/$trigger_id/reactions" 2>/dev/null)" || [ -z "$reactions_json" ]; then
        return 1
      fi
      if printf '%s\n' "$reactions_json" | jq -e --arg bot "$bot_login_arg" --arg plain "${bot_login_arg%\[bot\]}" '
        [ .[]
          | select(
              (((.user.login // "") == $bot) or ((.user.login // "") == $plain) or ((.user.login // "") == ($bot + "[bot]")))
              and ((.content // "") == "+1")
            )
        ] | length > 0
      ' >/dev/null 2>&1; then
        reviewer_started_at="$(printf '%s\n' "$trigger" | jq -r '.created_at // ""' 2>/dev/null)"
        return 0
      fi
      return 1
      ;;
  esac
  return 1
}

# commented_review_body_blocks <body> <platform> — round 15 (PR #1818 thread
# PRRT_kwDORWAxaM6m1pF4): per-platform classification of a COMMENTED review
# body, mirroring the platform's own loop reader. The pre-round-15 rule
# exempted ANY COMMENTED body without Bugbot markers, so Devin's
# "**Devin Review**" findings summary (run_devin_review treats exactly that
# body shape as blocking, pr-review-loop.sh ~4620) and a codex terminal
# verdict body (codex-github-reviewer.sh safe-fails every unrecognized
# terminal body) never blocked. A body a platform's own classifier treats as
# blocking blocks here; a genuinely informational/umbrella body (completion
# summary, soft suggestion, ancillary comment) stays non-blocking.
commented_review_body_blocks() {
  local body_arg="$1" platform_arg="$2"
  case "$platform_arg" in
    devin)
      # run_devin_review: a COMMENTED body starting "**Devin Review**" is
      # Devin's findings summary — blocking regardless of severity (Devin
      # uses COMMENTED instead of CHANGES_REQUESTED). Any other COMMENTED
      # body (completion text, "No Issues Found") is informational.
      if grep -qi '^\*\*Devin Review\*\*' <<<"$body_arg"; then
        return 0
      fi
      return 1
      ;;
    codex-github)
      # codex-github-reviewer.sh classifies the whole terminal body: the
      # approved clean template ("Didn't find any major issues") is clean;
      # every other "Codex Review:" verdict body safe-fails (unrecognized is
      # never clean). Bodies without the verdict prefix are ancillary
      # (acknowledgement/trigger text) — informational.
      case "$body_arg" in
        "Codex Review:"*)
          # Canonical blocking-first whole-body classifier (the same one the
          # root-comment adapter uses): a clean sentence followed by later
          # text such as "Must fix ..." is NOT the approved template and
          # blocks; only an exact approved-template body is clean.
          if codex_root_comment_body_is_approved "$body_arg"; then
            return 1
          fi
          return 0
          ;;
      esac
      return 1
      ;;
    bugbot|haystack|ronda|"")
      # Bugbot's umbrella COMMENTED review carries its own finding markers
      # (the pre-round-15 rule, unchanged for the check-run-bearing
      # platforms); haystack/ronda publish findings inline, counted by the
      # inline loop.
      if grep -q "BUGBOT_REVIEW\|BUGBOT_BUG_ID\|LOCATIONS" <<<"$body_arg"; then
        return 0
      fi
      return 1
      ;;
    *)
      # greptile / coderabbit / copilot / claude-code-action loop readers
      # block only on CHANGES_REQUESTED reviews or inline findings; a
      # COMMENTED body is the informational umbrella.
      return 1
      ;;
  esac
}

emit_verdict() {
  workflow_diagnostic_kvs \
    RESULT "$result" \
    REASON "$reason" \
    PR_NUMBER "$pr_number" \
    REPO "$repo" \
    LABEL "$label" \
    HEAD_SHA "$head_sha" \
    REVIEWER_REPORT "$reviewer_report" \
    BLOCKING_FINDING_COUNT "$blocking_count" \
    PENDING_CHECK_COUNT "$pending_count" \
    FAILING_CHECK_COUNT "$failing_count" \
    DRY_RUN "$dry_run"
  if [ -n "${reviewer_waiver_platform:-}" ]; then
    workflow_diagnostic_kvs \
      REVIEWER_WAIVER_PLATFORM "$reviewer_waiver_platform" \
      REVIEWER_WAIVER_JSON "${reviewer_waiver_json:-null}"
  fi
  if [ -n "${_adapter_evidence_diff:-}" ]; then
    local evidence_recovery_command
    printf -v evidence_recovery_command \
      'bash scripts/development-workflow/pr-review-loop.sh %q --repo %q --branch %q' \
      "$pr_number" "$repo" "$head_ref_name"
    workflow_diagnostic_kvs EVIDENCE_DIFF_JSON "$_adapter_evidence_diff" \
      EVIDENCE_RECOVERY "Inspect the named comment IDs at https://github.com/$repo/pull/$pr_number#issuecomment-ID (body means PR description). Keep readiness withheld. Restore unintended changes if possible; revision changes remain evidence changes. From the PR branch checkout, run the standard ready review: $evidence_recovery_command . Then retry readiness; do not edit evidence comments after review. Missing or inconsistent manifests cannot reliably identify changed sources and require a fresh standard review to establish a diagnosable baseline."
  fi
  if [ "$json_output" = "true" ]; then
    python3 -c 'import json,sys
d = dict(result=sys.argv[1], reason=sys.argv[2], prNumber=sys.argv[3], repo=sys.argv[4], label=sys.argv[5], headSha=sys.argv[6], reviewerReport=sys.argv[7], blockingFindingCount=int(sys.argv[8]), pendingCheckCount=int(sys.argv[9]), failingCheckCount=int(sys.argv[10]), dryRun=(sys.argv[11] == "true"))
if sys.argv[12]:
    d.update(reviewerWaiverPlatform=sys.argv[12], reviewerWaiver=json.loads(sys.argv[13]))
print(json.dumps(d))' \
      "$result" "$reason" "$pr_number" "$repo" "$label" "$head_sha" "$reviewer_report" "$blocking_count" "$pending_count" "$failing_count" "$dry_run" \
      "${reviewer_waiver_platform:-}" "${reviewer_waiver_json:-null}" | workflow_redact_json
  fi
}

escalate() {
  result="escalate"
  reason="$1"
  # Same stale-label contract as refuse() (PR #1818 finding 1, round 9): an
  # escalation after the initial state read means a label the PR already
  # carried at run start has no readable verdict behind it — an
  # API/parse failure mid-rerun must not leave that stale label for the
  # delegated/batch merge gates to consume. Guarded on the flag being
  # explicitly 1: several escalations fire BEFORE the initial label-presence
  # capture (pr-state-unavailable, ready-config-unreadable, ...), and an
  # unset/empty flag must never trigger removal.
  if [ "${label_initially_present:-0}" = "1" ]; then
    remove_readiness_label_best_effort "$label"
  fi
  emit_verdict
  exit 2
}

# refuse <reason> — the single pre-apply refusal exit (PR #1818 finding 1,
# round 8). When the PR ALREADY carried the requested label when this run
# started (label_initially_present=1), the refusal verdict means that label
# no longer certifies a verified state — remove it best-effort so the
# delegated/batch merge gates cannot consume a stale readiness label on the
# strength of a refusal. WARN-and-refuse on removal failure. No removal when
# the label was not already present.
# annotate_needs_fixes_best_effort — idempotent `needs-fixes` annotation on a
# blocking verdict (PR #1818 F2, round 11; reused by the comment-only
# completion-adapter rc=2 path in round 16). Best-effort: a failure here must
# not mask the blocking verdict about to be emitted.
annotate_needs_fixes_best_effort() {
  if [ "$dry_run" = "true" ]; then
    # --dry-run applies nothing, including this best-effort annotation.
    return 0
  fi
  if [ "$applied_notified" -eq 0 ]; then
    applied_notified=1
    applied_labels="$(printf '%s
' "$pr_json" | jq -r '.labels[]?.name' 2>/dev/null)" || applied_labels=""
    if ! grep -qx 'needs-fixes' <<<"$applied_labels"; then
      gh pr edit "$pr_number" --repo "$repo" --add-label 'needs-fixes' >/dev/null 2>&1 || true  # workflow-shell-guard: allow SH001 - best-effort annotation; a failure here must not mask the blocking verdict about to be emitted.
    fi
  fi
}

refuse() {
  reason="$1"
  if [ "$label_initially_present" = "1" ]; then
    remove_readiness_label_best_effort "$label"
  fi
  result="refused"
  emit_verdict
  exit 1
}

# remove_readiness_label_best_effort <label> — after a post-apply escalation,
# the label no longer certifies a verified state, so strip it before
# escalating so no unreviewed/undrifting head carries it between the refusal
# and whatever re-runs the gate. Best-effort only: a failed removal logs a
# WARN and the caller still escalates, so a human sees the problem either way.
remove_readiness_label_best_effort() {
  local label_to_remove="$1"
  if [ "$dry_run" = "true" ]; then
    # --dry-run applies nothing, including stale-label removal.
    return 0
  fi
  if ! gh pr edit "$pr_number" --repo "$repo" --remove-label "$label_to_remove" >/dev/null 2>&1; then
    workflow_diagnostic_printf 'WARN: %s\n' "failed to remove $label_to_remove on PR #$pr_number — remove it manually" >&2
  fi
}

# reviewer_check_conclusion_is_clean <conclusion> — shared conclusion→verdict
# logic for the main reviewer gate and the pre-apply revalidation (PR #1818
# finding 2, round 5). The allow-list is explicit: `success` is clean; the
# four blocking conclusions are not; `neutral`/`cancelled`/`skipped` are not
# (they carry the unavailable handling in the main loop and are simply "no
# longer a clean completed run" at revalidation); ANY other non-empty
# conclusion is not (mirrors run_ronda_review()'s fail-closed default arm).
reviewer_check_conclusion_is_clean() {
  case "$1" in
    success) return 0 ;;
    *) return 1 ;;
  esac
}

# bugbot_unavailable_notice_present <bot_login> <since> — returns 0 (true)
# when a Bugbot usage/spend-limit or restricted-access notice was posted by
# the bot at/after <since> (inclusive, PR #1818 finding 3, round 8: a notice
# created in the SAME second as the check run's start belongs to that run;
# a strict > dropped it and read the non-review as clean). Shared by the main
# gate's unavailable handling and the pre-apply revalidation (PR #1818
# finding 2, round 6), so a rerun's quota refusal is caught at revalidation
# too. Escalates fail-closed on a fetch or parse failure.
bugbot_unavailable_notice_present() {
  local bot_login_arg="$1" since_arg="$2"
  local issue_comments_json unavailable_bodies notice
  issue_comments_json=""
  if ! issue_comments_json="$(gh api "repos/$repo/issues/$pr_number/comments" --paginate --slurp 2>/dev/null)"; then
    escalate issue-comment-fetch-failed
  fi
  unavailable_bodies=""
  if ! unavailable_bodies="$(printf '%s\n' "${issue_comments_json:-[]}" | jq -r --arg bot "$bot_login_arg" --arg since "$since_arg" '
        [ .[]?[]
          | select(
              ((.user.login // "") == $bot or (.user.login // "") == ($bot + "[bot]"))
              and (($since == "") or ((.created_at // "") >= $since))
            )
          | .body // ""
        ] | .[]
      ' 2>/dev/null)"; then
    escalate issue-comment-parse-failed
  fi
  while IFS= read -r notice; do
    [ -n "$notice" ] || continue
    if is_bugbot_disabled_message "$notice" || is_bugbot_usage_limit_message "$notice"; then
      return 0
    fi
  done <<< "$unavailable_bodies"
  return 1
}

# count_reviewer_blocking_findings <bot_login> <since_body> [<since_inline>]
# [<platform>] — fetches the PR review surfaces (inline comments + reviews)
# and classifies the reviewer bot's findings on the current head, setting the
# global scan_blocking_count. Review bodies count at/after <since_body>;
# inline comments at/after <since_inline> (round 15, thread
# PRRT_kwDORWAxaM6m1pGF: the comment-only path passes the selected review's
# own start — the earliest of its submitted_at and its inline comments' min
# created_at — so a pending-review inline comment is counted; the check-run
# path passes the run's started_at for both, unchanged). <platform> routes
# the COMMENTED-body classifier (round 15, thread PRRT_kwDORWAxaM6m1pF4).
# A body carrying "✅ Addressed" (the reviewer's own resolved marker) never
# blocks — the same resolution signal check_unresolved_threads and
# codex_review_thread_evidence_counts read. Shared by the main gate and the
# pre-apply revalidation (PR #1818 finding 2, round 6): a same-SHA rerun that
# completes between the initial scan and the label mutation can post findings
# the first scan never saw, so the revalidation rescans the same surfaces
# with the same filters against the reselected run's timestamp instead of
# trusting the earlier pass. Escalates fail-closed on a fetch or parse
# failure.
count_reviewer_blocking_findings() {
  local bot_login_arg="$1" since_arg="$2"
  local inline_since_arg="${3:-$2}" review_platform="${4:-}" cr_persist="${5:-0}"
  local comments_json reviews_json inline_json review_json inline_count entry body state inline
  scan_blocking_count=0
  comments_json=""
  reviews_json=""
  # Findings/comment fetches use `--paginate --slurp` and flatten in jq: an
  # unslurped paginated response is one JSON document per page, so a jq
  # pipeline runs per page and a downstream consumer sees a multiline
  # concatenation instead of one array (same defect class as the check-runs
  # read in the main loop).
  if ! comments_json="$(gh api "repos/$repo/pulls/$pr_number/comments" --paginate --slurp 2>/dev/null)"; then
    escalate review-comment-fetch-failed
  fi
  if ! reviews_json="$(gh api "repos/$repo/pulls/$pr_number/reviews" --paginate --slurp 2>/dev/null)"; then
    escalate review-fetch-failed
  fi

  # Inline comments on this SHA, posted top-level by the reviewer bot.
  inline_json=""
  if ! inline_json="$(printf '%s\n' "${comments_json:-[]}" | jq -c --arg bot "$bot_login_arg" --arg sha "$head_sha" --arg since "$inline_since_arg" '
        [ .[]?[]
          | select(
              ((.user.login // "") == $bot or (.user.login // "") == ($bot | sub("\\[bot\\]$"; "")) or (.user.login // "") == ($bot + "[bot]"))
              and ((.commit_id // "") == $sha)
              and ((.in_reply_to_id // null) == null)
              and ((.created_at // "") >= $since)
            )
          | { body: (.body // "") }
        ]
      ' 2>/dev/null)"; then
    escalate review-comment-parse-failed
  fi
  inline_count="$(printf '%s\n' "$inline_json" | jq 'length' 2>/dev/null)" || escalate review-comment-parse-failed

  # Reviews submitted against this SHA. `CHANGES_REQUESTED` is always blocking;
  # a `COMMENTED` review is blocking when its body carries the platform's
  # blocking content (commented_review_body_blocks) — Bugbot's finding
  # markers, Devin's "**Devin Review**" summary, a codex terminal verdict.
  review_json=""
  if ! review_json="$(printf '%s\n' "${reviews_json:-[]}" | jq -c --arg bot "$bot_login_arg" --arg sha "$head_sha" --arg since "$since_arg" --arg persist "$cr_persist" --argjson inline "$inline_count" '
        [ .[]?[]
          | select(
              (((.user.login // "") == $bot) or ((.user.login // "") == ($bot | sub("\\[bot\\]$"; ""))) or ((.user.login // "") == ($bot + "[bot]")))
              and ((.commit_id // .commitId // "") == $sha)
            )
        ] as $mine
        | [ $mine[]
          | . as $r
          | select(
              (((.submitted_at // "") >= $since))
              # Comment-only reviewers (persist=1): a structured
              # CHANGES_REQUESTED on this head stays active across a later
              # informational COMMENTED review; only a LATER APPROVED review
              # by the same bot supersedes it (a dismissal changes the state
              # itself, so it is no longer CHANGES_REQUESTED here).
              or ($persist == "1" and ((.state // "") == "CHANGES_REQUESTED")
                  and ([ $mine[] | select((.state // "") == "APPROVED" and ((.submitted_at // "") > ($r.submitted_at // ""))) ] | length == 0))
            )
          | { state: (.state // ""), body: (.body // ""), inline: $inline }
        ]
      ' 2>/dev/null)"; then
    escalate review-parse-failed
  fi

  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    body="$(printf '%s\n' "$entry" | jq -r '.body')"
    state="$(printf '%s\n' "$entry" | jq -r '.state')"
    # `inline` was consumed by the pre-round-14 "COMMENTED with inline" arm;
    # the informational-umbrella rule no longer reads it (the inline loop
    # below counts inline findings on its own).
    # shellcheck disable=SC2034
    inline="$(printf '%s\n' "$entry" | jq -r '.inline')"
    if [ "$state" = "CHANGES_REQUESTED" ]; then
      scan_blocking_count=$((scan_blocking_count + 1))
      continue
    fi
    [ -n "$body" ] || continue
    # Round 24 (PRRT_kwDORWAxaM6m63Su): run_copilot_review() treats an
    # APPROVED review state as clean regardless of body content, so a
    # nonempty Copilot approval body is not a blocking finding; round 30
    # (PRRT_kwDORWAxaM6nCAK_): claude-code-action-reviewer.sh treats every
    # post-dispatch state except CHANGES_REQUESTED as approved, so the same
    # holds there. Scoped to those two: every other platform keeps the
    # generic body scan.
    if [ "$state" = "APPROVED" ] && { [ "$review_platform" = "copilot" ] || [ "$review_platform" = "claude-code-action" ]; }; then
      continue
    fi
    if is_soft_suggestion "$body" || is_bugbot_clean_review "$body" || is_bugbot_explicit_skip_message "$body"; then
      continue
    fi
    if grep -q "✅ Addressed" <<<"$body"; then
      continue
    fi
    if [ "$state" = "COMMENTED" ]; then
      # Round 15 (thread PRRT_kwDORWAxaM6m1pF4): per-platform body
      # classification. Pre-round-15 this exempted ANY body without Bugbot
      # markers, so Devin's "**Devin Review**" findings summary and a codex
      # terminal verdict body (bodies the platforms' own loop classifiers
      # treat as blocking) never blocked. A genuinely informational umbrella
      # (completion summary, soft suggestion, ancillary comment) stays
      # non-blocking — its inline findings are counted in the inline loop
      # below, so the umbrella itself must not double-count or block alone
      # after its inline finding was resolved ("✅ Addressed").
      if commented_review_body_blocks "$body" "$review_platform"; then
        scan_blocking_count=$((scan_blocking_count + 1))
      fi
      continue
    fi
    scan_blocking_count=$((scan_blocking_count + 1))
  done < <(printf '%s\n' "$review_json" | jq -c '.[]' 2>/dev/null)

  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    body="$(printf '%s\n' "$entry" | jq -r '.body')"
    [ -n "$body" ] || continue
    if is_soft_suggestion "$body" || is_bugbot_clean_review "$body" || is_bugbot_explicit_skip_message "$body"; then
      continue
    fi
    if grep -q "✅ Addressed" <<<"$body"; then
      continue
    fi
    scan_blocking_count=$((scan_blocking_count + 1))
  done < <(printf '%s\n' "$inline_json" | jq -c '.[]' 2>/dev/null)

  # Round 27 (PRRT_kwDORWAxaM6m7SZu): the timestamp-bounded scans above drop an
  # older bot inline finding once a later review/check run exists for the same
  # SHA, even while its review thread is still open. pr-review-loop.sh audits
  # ALL bot-authored threads (check_unresolved_threads strict), so an
  # unresolved bot thread stays blocking until its GraphQL thread is
  # resolved, regardless of which commit or run it belongs to. The thread
  # count and the scan count overlap (an in-window comment is also a thread),
  # so the larger of the two is used rather than their sum. A thread-read
  # failure escalates (fail closed).
  local _threads_json _thread_count _t_owner="${repo%%/*}" _t_name="${repo#*/}"
  [ -n "$bot_login_arg" ] || return 0
  if ! _threads_json="$(gh api graphql --paginate --slurp \
        -f query='query($owner:String!,$repo:String!,$pr:Int!,$endCursor:String){repository(owner:$owner,name:$repo){pullRequest(number:$pr){reviewThreads(first:100,after:$endCursor){pageInfo{hasNextPage endCursor} nodes{isResolved isOutdated comments(first:1){nodes{author{login} body}}}}}}}' \
        -f owner="$_t_owner" -f repo="$_t_name" -F pr="$pr_number" 2>/dev/null)" \
      || [ -z "$_threads_json" ]; then
    escalate review-thread-fetch-failed
  fi
  if ! _thread_count="$(printf '%s\n' "$_threads_json" | jq -r --arg bot "$bot_login_arg" --arg plain "${bot_login_arg%\[bot\]}" '
        [ .[]?.data.repository.pullRequest.reviewThreads.nodes[]?
          | select((.isResolved // false) == false)
          # Same resolved-equivalents check_unresolved_threads applies in
          # pr-review-loop.sh: an outdated thread, or one whose first comment
          # carries the bot Addressed marker, is not blocking.
          | select((.isOutdated // false) == false)
          | select((.comments.nodes[0].body // "") | contains("✅ Addressed") | not)
          | select(
              ((.comments.nodes[0].author.login // "") == $bot)
              or ((.comments.nodes[0].author.login // "") == $plain)
              or ((.comments.nodes[0].author.login // "") == ($bot + "[bot]"))
            )
        ] | length
      ' 2>/dev/null)"; then
    escalate review-thread-parse-failed
  fi
  if [ "${_thread_count:-0}" -gt "$scan_blocking_count" ]; then
    scan_blocking_count="$_thread_count"
  fi
}

# --- 0. PR ownership guard (issue #1837) ------------------------------------
# This helper mutates a PR by number (label add/remove). Under parallel waves
# a wrong --pr labels a sibling's PR — the observed incident this issue files
# (#1825 was labeled by a run meant for a different PR). Verify the PR's head
# branch belongs to --branch (or, when omitted, the branch checked out in
# this repo root) before reading any further PR state, the same
# pr-ownership-guard.sh helper pr-review-loop.sh's --branch guard (#1444)
# calls. Read-only: the guard itself performs one `gh pr view` and never
# mutates anything.
ownership_status=0
ownership_cmd=("$SCRIPT_DIR/pr-ownership-guard.sh" --pr "$pr_number" --repo "$repo" --repo-root "$PWD")
if [ -n "$branch_name" ]; then
  ownership_cmd+=(--expected-branch "$branch_name")
fi
ownership_output="$("${ownership_cmd[@]}" 2>&1)" || ownership_status=$?
printf '%s\n' "$ownership_output" \
  | awk '/^(RESULT|EXPECTED_BRANCH|EXPECTED_BRANCH_SOURCE|PR_HEAD_BRANCH|PR_HEAD_REPO|MISMATCH|REQUIRED_ACTION)=/ { print "OWNERSHIP_" $0 }'
case "$ownership_status" in
  0) ;;
  1) refuse "ownership-mismatch" ;;
  *) escalate "ownership-unverified" ;;
esac

# --- 1. PR state -----------------------------------------------------------
pr_json=""
if ! pr_json="$(gh pr view "$pr_number" --repo "$repo" --json headRefOid,headRefName,baseRefOid,labels,statusCheckRollup 2>/dev/null)" || [ -z "$pr_json" ]; then
  escalate pr-state-unavailable
fi
head_sha="$(printf '%s\n' "$pr_json" | jq -r '.headRefOid // ""' 2>/dev/null)" || escalate pr-state-parse-failed
if [ -z "$head_sha" ]; then
  escalate head-sha-unavailable
fi
head_ref_name="$(printf '%s\n' "$pr_json" | jq -r '.headRefName // ""' 2>/dev/null)" || escalate pr-state-parse-failed
base_ref_oid="$(printf '%s\n' "$pr_json" | jq -r '.baseRefOid // ""' 2>/dev/null)" || escalate pr-state-parse-failed
# Whether the requested label is already on the PR at the START of this run
# (PR #1818 finding 1, round 8): a rerun (same-SHA reviewer rerun, new push)
# can hit a refusal path while the PR still carries the label from an earlier
# successful gate — that stale label is a merge-gate input, so every refusal
# below removes it (refuse()); a clean rerun re-adds it.
label_initially_present="0"
if printf '%s\n' "$pr_json" | jq -e --arg l "$label" '[.labels[]?.name | select(. == $l)] | length > 0' >/dev/null 2>&1; then
  label_initially_present="1"
fi

# Implementation branches are the ones that carry a ready-phase reviewer check
# run and a required `ready-for-regression` label (Protocol 91's label derivation
# table). Doc-stage, graduation, and release PRs are not reviewer-gated.
# Hotfixes run the same reviewer gate as other new implementation code.
# Implementation-ness comes from branch_prefix() via
# workflow_branch_is_implementation (#2183), so feat/* and backport/* PRs stay
# reviewer-gated and no second glob list can drift from it.
if workflow_branch_is_implementation "$head_ref_name"; then
  is_implementation_pr="true"
else
  is_implementation_pr="false"
fi

# --- 2. Ready-phase reviewer check runs for the current head ----------------

# supported_comment_only_reviewer_platform <platform> — true when the platform
# is a DOCUMENTED ready-phase reviewer that publishes its verdict through PR
# reviews/comments instead of a check run. The list is the documented
# pr-review-loop.sh platform set (.ai-dev-workflow.yaml's on_ready comment)
# minus the check-run-bearing three (haystack/bugbot/ronda) and the two
# pure-CLI no-GitHub-surface ones (coderabbit-cli, local-ai-reviewer — both
# reviewer scripts are read-only against GitHub, so the verdict comes from
# the loop's reviewer_loop_history.v1 ledger, the surface their own loop
# persists; since round 17 a current-head-pinned clean ledger entry passes
# and anything else refuses — see
# coderabbit_cli_local_ai_ledger_verdict). pr-agent posts its verdict as a
# bot issue comment, so its completion adapter reads that surface (the same
# one run_pr_agent_review reads). An unknown string still refuses
# reviewer-check-name-unresolved above, which is the typo guard.
supported_comment_only_reviewer_platform() {
  case "$1" in
    # Round 17: coderabbit-cli / local-ai-reviewer are LEDGER-read platforms
    # — the main gate's verdict comes from the loop's
    # reviewer_loop_history.v1 ledger
    # (coderabbit_cli_local_ai_ledger_verdict), not from a bot review or a
    # completion adapter — but they are documented supported platforms, so
    # the typo guard must not fire for them.
    coderabbit-cli|local-ai-reviewer) return 0 ;;
    codex-github|coderabbit|claude-code-action|copilot|devin|greptile|pr-agent) return 0 ;;
    *) return 1 ;;
  esac
}

reviewer_blocking=0
verdict_blocking=0
applied_notified=0
reviewer_names_seen=""
platform=""
# Per-platform record of the first finding scan: "platform:started_at" and
# "platform:bot_login" lines, newline-separated. The pre-apply revalidation
# compares the reselected check run's timestamp against these (PR #1818
# finding 2, round 6).
first_scan_started_at=""
first_scan_bot_logins=""
scan_blocking_count=0
if [ "$is_implementation_pr" = "true" ]; then
  # The PR's own head configuration is the source of truth (see
  # pr_head_config_ready_platforms). An explicit AI_DEV_WORKFLOW_CONFIG_FILE
  # (test harness or deliberate override) short-circuits the head fetch; a
  # head fetch/parse failure escalates — fail closed — instead of silently
  # gating on this checkout's configuration, which the PR may have changed.
  if [ -n "${AI_DEV_WORKFLOW_CONFIG_FILE:-}" ]; then
    ready_platforms="$(configured_ready_reviewer_platforms)" || escalate ready-config-unreadable
  elif ! ready_platforms="$(pr_head_config_ready_platforms "$repo" "$head_sha" 2>/dev/null)"; then
    escalate ready-config-unreadable
  fi
  # An empty resolved platform list would waive every reviewer gate: the
  # while loop below would run zero times and the label would apply with
  # REVIEWER_REPORT=none (PR #1818 Codex finding 1, round 4). A PR that drops
  # the ready-phase reviewer from its own `.ai-dev-workflow.yaml` must not be
  # able to un-gate its own readiness label: an empty head list is only
  # legitimate when the base branch declares no ready-phase reviewers either.
  # For implementation PRs the base-branch policy is ALWAYS fetched (an
  # unreadable one escalates `base-config-unreadable`) and the gate validates
  # the BASE policy (PR #1818 finding 3, round 6): the required reviewer set
  # is exactly what the base branch declares — pr-review-loop.sh dispatches
  # ready-phase platforms from the BASE configuration, so a head-only ADDED
  # reviewer never runs and requiring its check run would permanently refuse
  # `reviewer-check-absent`. The head cannot waive what the base requires:
  # a head that removes or replaces a base reviewer still has every base
  # platform gated (a base platform absent from the head list is required
  # regardless), so `reviewer-policy-empty` / `reviewer-check-absent` fire
  # instead of the base reviewer being dropped. Head-only additions are
  # validated only when they happen to carry a completed clean check run
  # alongside the base set; they are never required. (An explicit
  # AI_DEV_WORKFLOW_CONFIG_FILE is a deliberate override surface and is
  # trusted as resolved; no base policy is fetched there.)
  if [ -z "${AI_DEV_WORKFLOW_CONFIG_FILE:-}" ]; then
    _base_ready_platforms=""
    # Apply the same selected local override to both snapshots, matching the
    # effective base policy dispatched by pr-review-loop.sh (#2006).
    if ! _base_ready_platforms="$(pr_head_config_ready_platforms "$repo" "$base_ref_oid" 2>/dev/null)"; then
      escalate base-config-unreadable
    fi
    if [ -z "$(printf '%s\n' "$ready_platforms" | tr -d '[:space:]')" ]; then
      # Round-4 semantics: an empty head list is a dropped reviewer, refused
      # unless the base policy is empty too (CI-only gate then applies).
      if [ -n "$(printf '%s\n' "$_base_ready_platforms" | tr -d '[:space:]')" ]; then
        result="refused"
        reason="reviewer-policy-empty"
        reviewer_report="base-declares:$(printf '%s\n' "$_base_ready_platforms" | paste -sd, -)"
        refuse "reviewer-policy-empty"
      fi
    else
      # Nonempty head list: gate on the base policy alone (see the comment
      # block above). Head-only additions are not required.
      ready_platforms="$_base_ready_platforms"
    fi
  fi
else
  ready_platforms=""
fi
while IFS= read -r platform; do
  [ -n "$platform" ] || continue
  check_name="$(reviewer_check_name_for_platform "$platform")"
  # Fail closed for an unsupported/unknown platform string only (a typo or an
  # undocumented value): every DOCUMENTED ready-phase platform is either
  # check-run-bearing (haystack/bugbot/ronda — reviewer_check_name_for_platform
  # above) or comment-only (the list in supported_comment_only_reviewer_platform
  # below). Before round 14 any non-mapped platform refused here, which
  # deadlocked every documented comment-only platform (codex-github,
  # coderabbit, ...) — rounds 11-13 routed every readiness-label producer
  # through this helper, so the fail-closed default became a permanent refusal
  # even though pr-review-loop.sh fully supports those platforms (PR #1818
  # thread PRRT_kwDORWAxaM6m1Dec).
  # Round 16 named this surface; round 17 (thread PRRT_kwDORWAxaM6m260s)
  # consumes it: coderabbit-cli and local-ai-reviewer are documented,
  # dispatchable ready-phase platforms whose reviewer scripts leave no
  # review/comment surface of their own (pure-CLI readers), so their
  # verdict is read from the loop's persisted reviewer_loop_history.v1
  # ledger — a current-head-pinned clean entry passes, and absent/stale/
  # not-clean/unreadable ledger evidence refuses fail-closed. Never a
  # silent pass.
  case "$platform" in
    coderabbit-cli|local-ai-reviewer)
      coderabbit_cli_local_ai_ledger_verdict "$platform"
      ;;
  esac
  # Fail closed for an unsupported/unknown platform string (a typo or an
  # undocumented value): every DOCUMENTED ready-phase platform is either
  # check-run-bearing (haystack/bugbot/ronda) or comment-only (the list in
  # supported_comment_only_reviewer_platform above). Before round 14 any
  # non-mapped platform refused here, which deadlocked every documented
  # comment-only platform (PR #1818 thread PRRT_kwDORWAxaM6m1Dec). The
  # two documented pure-CLI platforms (coderabbit-cli, local-ai-reviewer)
  # are handled just above with their named refusal.
  if [ -z "$check_name" ] && ! supported_comment_only_reviewer_platform "$platform"; then
    result="refused"
    reason="reviewer-check-name-unresolved"
    reviewer_report="$platform"
    refuse "reviewer-check-name-unresolved"
  fi
  bot_login="$(bot_login_for_platform "$platform")"
  # Comment-only reviewer: no check run exists, so the verdict comes from the
  # bot's latest review against the head SHA (same evidence surface the loop's
  # comment-only platform readers use). comment_only_reviewer_verdict refuses
  # (reviewer-check-absent) or escalates itself, and sets
  # reviewer_started_at/scan_blocking_count for the shared machinery below.
  if [ -z "$check_name" ]; then
    comment_only_reviewer_verdict "$platform" "$bot_login"
    reviewer_blocking=$((reviewer_blocking + scan_blocking_count))
    first_scan_started_at="${first_scan_started_at}${first_scan_started_at:+
}${platform}:${reviewer_started_at}"
    first_scan_bot_logins="${first_scan_bot_logins}${first_scan_bot_logins:+
}${platform}:${bot_login}"
    if [ "$reviewer_waiver_platform" = "$platform" ]; then
      reviewer_names_seen="${reviewer_names_seen}${reviewer_names_seen:+,}${platform}:waived"
    else
      reviewer_names_seen="${reviewer_names_seen}${reviewer_names_seen:+,}${platform}:review"
    fi
    # Set here, not after the loop: the in-loop refusal paths below still emit
    # a verdict, and an empty REVIEWER_REPORT there would read as "no reviewer".
    reviewer_report="$reviewer_names_seen"
    continue
  fi
  reviewer_names_seen="${reviewer_names_seen}${reviewer_names_seen:+,}${check_name}"
  # Set here, not after the loop: the in-loop refusal paths below still emit a
  # verdict, and an empty REVIEWER_REPORT there would read as "no reviewer".
  reviewer_report="$reviewer_names_seen"

  # `--slurp` merges the paginated responses into one array; without it `gh`
  # emits one JSON object per page and the jq below runs once per page, making
  # `check_state` multiline (a first-page "completed failure" then reads
  # conclusion "failure\n " and misses the blocking case).
  check_runs_json=""
  if ! check_runs_json="$(gh api "repos/$repo/commits/$head_sha/check-runs" --paginate --slurp 2>/dev/null)" || [ -z "$check_runs_json" ]; then
    escalate check-run-fetch-failed
  fi
  # Latest run of this check only (shared dedupe, workflow-lib.sh, #1559):
  # check-runs' default filter=latest is per check suite, so a re-run keeps
  # the superseded run in the response.
  if ! check_state="$(printf '%s\n' "$check_runs_json" | jq -r --arg name "$check_name" "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
        [ .[].check_runs[]? | select(.name == $name) ]
        | dedupe_status_check_rollup
        | last
        | (if . == null then " " else ((.status // "") + " " + (.conclusion // "")) end)
      ' 2>/dev/null)"; then
    escalate check-run-parse-failed
  fi
  status_val="${check_state%% *}"
  conclusion="${check_state#* }"

  # started_at of the selected (latest) check run. Findings are time-bounded
  # to it: a stale same-SHA review comment from an *earlier* reviewer run must
  # not block forever — same rule pr-review-loop.sh applies (~3704-3729),
  # where `.created_at > $since` scopes the verdict read.
  reviewer_started_at="$(printf '%s\n' "$check_runs_json" | jq -r --arg name "$check_name" '
        [ .[].check_runs[]? | select(.name == $name) ]
        | sort_by(.started_at // .completed_at // .created_at // "9999-12-31T23:59:59Z")
        | last
        | (.started_at // .completed_at // .created_at // "")
      ' 2>/dev/null)" || escalate check-run-parse-failed

  # Absent check run is not clean: the reviewer may have refused to run.
  if [ -z "$status_val" ] || [ "$status_val" = "null" ] || [ "$status_val" = " " ]; then
    result="refused"
    reason="reviewer-check-absent"
    refuse "reviewer-check-absent"
  fi
  if [ "$status_val" != "completed" ]; then
    result="refused"
    reason="reviewer-check-not-completed"
    refuse "reviewer-check-not-completed"
  fi
  # A non-success conclusion is itself a blocking verdict, even when no inline
  # finding survives classification — the loop applies the same rule. The
  # allow-list lives in reviewer_check_conclusion_is_clean (shared with the
  # pre-apply revalidation): `success` is clean, the four blocking conclusions
  # and neutral/cancelled/skipped are handled below, and ANY other non-empty
  # conclusion (e.g. `stale`) refuses fail-closed instead of falling through
  # as clean — mirrors run_ronda_review()'s default arm
  # (pr-review-loop.sh ~2894-2905).
  if ! reviewer_check_conclusion_is_clean "$conclusion"; then
    case "$conclusion" in
      failure|action_required|timed_out|startup_failure)
        verdict_blocking=$((verdict_blocking + 1))
        ;;
      neutral|cancelled|skipped) ;;
      *)
        result="refused"
        reason="reviewer-check-unknown-conclusion"
        reviewer_report="$check_name conclusion:$conclusion"
        refuse "reviewer-check-unknown-conclusion"
        ;;
    esac
  fi

  # `neutral` / `cancelled` / `skipped` are informational ONLY when the reviewer
  # did not also post an unavailable notice for this head. Bugbot reports a
  # usage/spend limit and a restricted-access refusal through a `neutral` check
  # run plus an issue comment, so a bare `neutral` must never read as clean —
  # that is the exact shape of "reviewer did not actually run" this gate exists
  # to catch. `run_bugbot_review()` applies the same rule (pr-review-loop.sh
  # ~3838). This is the only issue-comment read in this helper, and it is an
  # availability probe, not a finding source: findings come from
  # `pulls/N/comments` and `pulls/N/reviews`.
  # Only Bugbot reports unavailability this way, and only through an issue
  # comment authored by its own bot login, so the probe is scoped to both.
  # The probe itself is shared (bugbot_unavailable_notice_present) with the
  # pre-apply revalidation, so a rerun that concluded `neutral` with a quota
  # notice is caught at revalidation too.
  case "$conclusion" in
    neutral|cancelled|skipped)
      if [ "$platform" = "bugbot" ] && [ -n "$bot_login" ]; then
        if bugbot_unavailable_notice_present "$bot_login" "$reviewer_started_at"; then
          result="refused"
          reason="reviewer-unavailable"
          refuse "reviewer-unavailable"
        fi
      else
        # Non-Bugbot platforms report nothing through issue comments, so a
        # `neutral`/`cancelled`/`skipped` completed run cannot be cleared by
        # any notice: the reviewer never finished a successful review. Fail
        # closed — same refusal shape as the notice path above. Mirrors
        # `run_ronda_review()`'s escalation of these conclusions
        # (pr-review-loop.sh ~2894-2905).
        result="refused"
        reason="reviewer-unavailable"
        refuse "reviewer-unavailable"
      fi
      ;;
  esac

  # Read findings only where a login exists (haystack reviews through its own
  # CLI and publishes no GitHub review surface). The scan itself is shared
  # (count_reviewer_blocking_findings) with the pre-apply revalidation. The
  # per-platform timestamp the first scan ran against is recorded
  # (first_scan_started_at) so the revalidation can detect a *newer* selected
  # run — one whose findings the first scan never saw (PR #1818 finding 2,
  # round 6).
  [ -n "$bot_login" ] || continue
  count_reviewer_blocking_findings "$bot_login" "$reviewer_started_at" "$reviewer_started_at" "$platform"
  reviewer_blocking=$((reviewer_blocking + scan_blocking_count))
  first_scan_started_at="${first_scan_started_at}${first_scan_started_at:+
}${platform}:${reviewer_started_at}"
  first_scan_bot_logins="${first_scan_bot_logins}${first_scan_bot_logins:+
}${platform}:${bot_login}"
done < <(printf '%s\n' "$ready_platforms")

reviewer_report="${reviewer_names_seen:-none}"

if [ "$reviewer_blocking" -gt 0 ] || [ "$verdict_blocking" -gt 0 ]; then
  # The reviewer already flagged this SHA — annotate the PR `needs-fixes`
  # before refusing. Read the PR's existing labels so the annotation is
  # idempotent (no duplicate add when `needs-fixes` is already present).
  # Runs here, AFTER `count_reviewer_blocking_findings` accumulates, so the
  # comment-only shape is covered too: a check run concluding `success`
  # while the reviewer posted blocking inline comments refuses as
  # `blocking-findings` with the annotation applied (PR #1818 F2, round 11)
  # — the per-platform verdict block alone fired only on non-`success`
  # conclusions and missed it. Best-effort: a failure here must not mask
  # the blocking verdict about to be emitted.
  annotate_needs_fixes_best_effort
  result="refused"
  reason="blocking-findings"
  blocking_count="$reviewer_blocking"
  [ "$blocking_count" -ge 1 ] || blocking_count=1
  refuse "blocking-findings"
fi

# --- 3. Non-reviewer checks must not be pending or failing ------------------
normalized=""
if ! normalized="$(printf '%s\n' "$pr_json" | normalize_status_check_rollup 2>/dev/null)" || [ -z "$normalized" ]; then
  escalate check-rollup-parse-failed
fi

# Release policy excludes reviewers configured in either phase. Other heads
# retain their existing ready-phase name exclusions and reviewer requirements.
ci_reviewer_names="$(printf '%s\n' "$reviewer_names_seen" | tr ',' '\n' | jq -R . | jq -s '.')"
ci_release_reviewers=false
case "$head_ref_name" in
  release/*)
    ci_release_reviewers=true
    if ! ci_reviewer_names="$(configured_reviewer_check_names_json "")"; then
      escalate ready-config-unreadable
    fi
    ;;
esac

baseline_json=""
if ! baseline_json="$(printf '%s\n' "$normalized" | jq -c --argjson names "$ci_reviewer_names" --argjson release "$ci_release_reviewers" "$CONFIGURED_REVIEWER_CHECK_JQ"'
      [ .[]
        | (.name // .context // .workflowName // "unknown") as $n
        | select((if $release then configured_reviewer_check($names) else ($names | index($n)) != null end) | not)
      ]
    ' 2>/dev/null)"; then
  escalate check-rollup-parse-failed
fi

pending_count="$(printf '%s\n' "$baseline_json" | jq '
  [ .[] | select(
      (((.status // "") != "") and ((.status // "") != "COMPLETED"))
      or (((.state // "") | ascii_upcase) == "EXPECTED")
      or (((.state // "") | ascii_upcase) == "PENDING")
      or (((.state // "") | ascii_upcase) == "IN_PROGRESS")
      or (((.state // "") | ascii_upcase) == "QUEUED")
    ) ] | length
' 2>/dev/null)" || escalate check-rollup-parse-failed

failing_count="$(printf '%s\n' "$baseline_json" | jq '
  [ .[] | select(
      (((.conclusion // "") | ascii_upcase) == "FAILURE")
      or (((.conclusion // "") | ascii_upcase) == "CANCELLED")
      or (((.conclusion // "") | ascii_upcase) == "TIMED_OUT")
      or (((.conclusion // "") | ascii_upcase) == "ACTION_REQUIRED")
      or (((.conclusion // "") | ascii_upcase) == "STARTUP_FAILURE")
      or (((.state // "") | ascii_upcase) == "FAILURE")
      or (((.state // "") | ascii_upcase) == "ERROR")
    ) ] | length
' 2>/dev/null)" || escalate check-rollup-parse-failed

# `ready-for-regression` is applied at Step 7b — *before* the Step 8 CI loop — so
# a pending check is normal there and must not block. `ready-for-human-review` is
# the merge-gate input and has no such excuse: pending refuses.
if [ "$pending_count" -gt 0 ] && [ "$label" != "ready-for-regression" ]; then
  result="refused"
  reason="ci-pending"
  refuse "ci-pending"
fi
if [ "$failing_count" -gt 0 ]; then
  result="refused"
  reason="ci-failing"
  refuse "ci-failing"
fi

# --- 4. Apply ---------------------------------------------------------------
# `--add-label` binds nothing to a commit: a push landing between the state
# read at the top and this mutation would leave every reviewer/CI verdict
# describing the old head while the label certifies the new one. Re-fetch the
# head immediately before the mutation and refuse on any drift. A *rerun*
# check is equally stale: if the reviewer check run was re-triggered on this
# same head (success → pending/failure) after the verdicts above were read,
# the verdicts describe a superseded run, and re-checking only `headRefOid`
# would apply the label from stale success data (PR #1818 finding 2, round 5).
# A failed or empty revalidation fetch escalates fail-closed as
# `revalidation-unreadable` — never success (PR #1818 finding 1, round 6) —
# and a rerun that completes between the first scan and the revalidation is
# rescanned for findings and availability notices against the newly selected
# run's timestamp, because a same-SHA rerun can conclude `success` while
# posting blocking comments (PR #1818 finding 2, round 6). The same applies
# to CI: a statusCheckRollup re-read must still satisfy the pending/failing
# rules applied at the main gate. The same conclusion→verdict logic is
# reused (reviewer_check_conclusion_is_clean) so the two gates cannot drift
# apart.
revalidate_reviewer_state() {
  local platform_arg check_name_arg check_runs_arg status_arg conclusion_arg
  local started_at_arg first_scan_login
  while IFS= read -r platform_arg; do
    [ -n "$platform_arg" ] || continue
    check_name_arg="$(reviewer_check_name_for_platform "$platform_arg")"
    # Comment-only platforms revalidate on the same review surface the main
    # gate gated on (comment_only_reviewer_verdict): if the bot's latest
    # head review is unchanged and still carries zero blocking findings, the
    # verdict still stands; a new review or a new finding refuses (fail
    # closed, never a silent pass).
    if [ -z "$check_name_arg" ]; then
      if [ "$platform_arg" = "coderabbit-cli" ] || [ "$platform_arg" = "local-ai-reviewer" ]; then
        # Round 17 (thread PRRT_kwDORWAxaM6m260s): re-run the ledger adapter
        # on the same durable surface the main gate gated on — the ledger
        # comment body is mutable, so the current-head clean verdict is
        # re-read, not remembered. A changed/stale ledger refuses here
        # (reviewer-state-changed at the caller).
        coderabbit_cli_local_ai_ledger_verdict "$platform_arg"
        if [ "$_adapter_ledger_clean" != "1" ]; then
          result="refused"
          reason="${_adapter_refusal_reason:-reviewer-evidence-unreadable}"
          reviewer_report="$platform_arg"
          refuse "${_adapter_refusal_reason:-reviewer-evidence-unreadable}"
        fi
        continue
      fi
      if ! supported_comment_only_reviewer_platform "$platform_arg"; then
        continue
      fi
      _revalidate_login="$(printf '%s\n' "$first_scan_bot_logins" | sed -n "s/^${platform_arg}://p" | head -1)"
      [ -n "$_revalidate_login" ] || return 1
      comment_only_reviewer_verdict "$platform_arg" "$_revalidate_login"
      [ "$scan_blocking_count" -eq 0 ] || return 1
      continue
    fi
    # Fail closed (PR #1818 finding 1, round 6): a failed or EMPTY re-fetch of
    # the check runs cannot confirm the earlier verdict still describes this
    # head — treat it as an unreadable state, never as "unchanged" success.
    if ! check_runs_arg="$(gh api "repos/$repo/commits/$head_sha/check-runs" --paginate --slurp 2>/dev/null)" || [ -z "$check_runs_arg" ]; then
      escalate revalidation-unreadable
    fi
    if ! check_state_arg="$(printf '%s\n' "$check_runs_arg" | jq -r --arg name "$check_name_arg" "$STATUS_CHECK_ROLLUP_DEDUPE_JQ"'
          [ .[].check_runs[]? | select(.name == $name) ]
          | dedupe_status_check_rollup
          | last
          | (if . == null then " " else ((.status // "") + " " + (.conclusion // "")) end)
        ' 2>/dev/null)" || [ -z "$check_state_arg" ]; then
      escalate revalidation-unreadable
    fi
    status_arg="${check_state_arg%% *}"
    conclusion_arg="${check_state_arg#* }"
    # started_at of the reselected (latest) check run — the notice probe and
    # the finding rescan below are both time-bounded to it.
    started_at_arg="$(printf '%s\n' "$check_runs_arg" | jq -r --arg name "$check_name_arg" '
          [ .[].check_runs[]? | select(.name == $name) ]
          | sort_by(.started_at // .completed_at // .created_at // "9999-12-31T23:59:59Z")
          | last
          | (.started_at // .completed_at // .created_at // "")
        ' 2>/dev/null)" || escalate revalidation-unreadable
    # Same conclusion classes the main gate treats as a live verdict: `success`
    # plus Bugbot's `neutral`/`cancelled`/`skipped` — for those, a Bugbot
    # availability notice at/after the run timestamp must ALSO be absent (the
    # notice probe is the same one the main gate uses, so a rerun that hit a
    # quota limit mid-window is caught here too). Non-Bugbot
    # neutral/cancelled/skipped and every other non-success conclusion mean the
    # verdict no longer reads clean, so the state is stale.
    if [ "$status_arg" != "completed" ]; then
      return 1
    fi
    case "$conclusion_arg:$platform_arg" in
      success:*) ;;
      neutral:bugbot|cancelled:bugbot|skipped:bugbot)
        if bugbot_unavailable_notice_present "$(bot_login_for_platform bugbot)" "$started_at_arg"; then
          return 1
        fi
        ;;
      *) return 1 ;;
    esac
    # Rescan guard (PR #1818 finding 2, round 6): the first scan's findings
    # may belong to a superseded run — a same-SHA rerun can conclude success
    # while posting blocking comments, and the earlier scan never saw them.
    # Even when the reselected run is the same one, comment bodies are
    # mutable, so rescan unconditionally against the selected run's
    # timestamp, reusing the same fetch + filter functions as the main gate,
    # and refuse when anything blocks.
    first_scan_login="$(printf '%s\n' "$first_scan_bot_logins" | sed -n "s/^${platform_arg}://p" | head -1)"
    if [ -n "$first_scan_login" ]; then
      count_reviewer_blocking_findings "$first_scan_login" "$started_at_arg" "$started_at_arg" "$platform_arg"
      [ "$scan_blocking_count" -eq 0 ] || return 1
    fi
  done <<<"$ready_platforms"
  return 0
}

revalidate_ci_state() {
  local revalidate_pr_json normalized_arg baseline_arg pending_arg failing_arg
  if ! revalidate_pr_json="$(gh pr view "$pr_number" --repo "$repo" --json headRefOid,headRefName,baseRefOid,labels,statusCheckRollup 2>/dev/null)" || [ -z "$revalidate_pr_json" ]; then
    return 1
  fi
  normalized_arg=""
  if ! normalized_arg="$(printf '%s\n' "$revalidate_pr_json" | normalize_status_check_rollup 2>/dev/null)" || [ -z "$normalized_arg" ]; then
    return 1
  fi
  baseline_arg=""
  if ! baseline_arg="$(printf '%s\n' "$normalized_arg" | jq -c --argjson names "$ci_reviewer_names" --argjson release "$ci_release_reviewers" "$CONFIGURED_REVIEWER_CHECK_JQ"'
        [ .[]
          | (.name // .context // .workflowName // "unknown") as $n
          | select((if $release then configured_reviewer_check($names) else ($names | index($n)) != null end) | not)
        ]
      ' 2>/dev/null)"; then
    return 1
  fi
  pending_arg="$(printf '%s\n' "$baseline_arg" | jq '
    [ .[] | select(
        (((.status // "") != "") and ((.status // "") != "COMPLETED"))
        or (((.state // "") | ascii_upcase) == "EXPECTED")
        or (((.state // "") | ascii_upcase) == "PENDING")
        or (((.state // "") | ascii_upcase) == "IN_PROGRESS")
        or (((.state // "") | ascii_upcase) == "QUEUED")
      ) ] | length
  ' 2>/dev/null)" || return 1
  failing_arg="$(printf '%s\n' "$baseline_arg" | jq '
    [ .[] | select(
        (((.conclusion // "") | ascii_upcase) == "FAILURE")
        or (((.conclusion // "") | ascii_upcase) == "CANCELLED")
        or (((.conclusion // "") | ascii_upcase) == "TIMED_OUT")
        or (((.conclusion // "") | ascii_upcase) == "ACTION_REQUIRED")
        or (((.conclusion // "") | ascii_upcase) == "STARTUP_FAILURE")
        or (((.state // "") | ascii_upcase) == "FAILURE")
        or (((.state // "") | ascii_upcase) == "ERROR")
      ) ] | length
  ' 2>/dev/null)" || return 1
  if [ "$failing_arg" -gt 0 ]; then
    return 1
  fi
  if [ "$pending_arg" -gt 0 ] && [ "$label" != "ready-for-regression" ]; then
    return 1
  fi
  return 0
}

# --- Final pre-apply block (PR #1818 findings 2 and 3, round 9) --------------
# ONE ordered sequence, run once, immediately before the mutation. The
# invariant: every API-touching revalidation (reviewer revalidation, its
# finding rescan, the CI re-read) runs BEFORE the final headRefOid
# comparison, and that comparison is the LAST API call before `gh pr edit`
# — nothing may sit between the head check and the mutation.
# [reviewer revalidation + finding rescan] → [CI re-read] → [final head
# check] → [mutation].
# Rationale for the CI re-read's position: a CI rerun to pending/failure
# during the reviewer rescan window is missed by an earlier CI read, and
# unlike head drift it cannot be caught by the post-apply verification —
# the label already certified a red build. A failed/empty revalidation
# fetch escalates fail-closed inside revalidate_reviewer_state
# (`revalidation-unreadable`, round 6), never success.
if [ "$is_implementation_pr" = "true" ] && ! revalidate_reviewer_state; then
  refuse "reviewer-state-changed"
fi
if ! revalidate_ci_state; then
  refuse "reviewer-state-changed"
fi
current_head="$(gh pr view "$pr_number" --repo "$repo" --json headRefOid --jq '.headRefOid' 2>/dev/null)" || escalate head-revalidate-failed
if [ -z "$current_head" ]; then
  escalate head-revalidate-failed
fi
if [ "$current_head" != "$head_sha" ]; then
  refuse "head-changed-before-apply"
fi

# --dry-run stops here: every check above (ownership, reviewer, CI, the final
# head comparison) has already run against live state, so the verdict is
# accurate, but nothing is mutated — no label add, no post-apply re-read.
if [ "$dry_run" = "true" ]; then
  result="would-label"
  reason="gate-passed"
  emit_verdict
  exit 0
fi

if ! gh pr edit "$pr_number" --repo "$repo" --add-label "$label" >/dev/null 2>&1; then
  escalate label-apply-failed
fi

# Re-read so a silently-dropped label is not reported as applied, and so a
# push that landed during the mutation is still caught: the label then
# certifies a head no verdict describes.
post_apply_json="$(gh pr view "$pr_number" --repo "$repo" --json labels,headRefOid 2>/dev/null)" || {
  # `--add-label` may have succeeded while this read failed: the label is on
  # the PR but unverified, so strip it before escalating (PR #1818 finding 3,
  # round 5) — never leave an unverified readiness label attached.
  remove_readiness_label_best_effort "$label"
  escalate label-verify-failed
}
applied_labels="$(printf '%s\n' "$post_apply_json" | jq -r '.labels[].name' 2>/dev/null)" || {
  remove_readiness_label_best_effort "$label"
  escalate label-verify-failed
}
if ! grep -qx "$label" <<<"$applied_labels"; then
  remove_readiness_label_best_effort "$label"
  escalate label-not-applied
fi
applied_head="$(printf '%s\n' "$post_apply_json" | jq -r '.headRefOid // ""' 2>/dev/null)" || {
  remove_readiness_label_best_effort "$label"
  escalate label-verify-failed
}
if [ "$applied_head" != "$head_sha" ]; then
  # The label now certifies a head no verdict describes. Remove it before
  # escalating so the new, unreviewed head does not carry a readiness label
  # between this refusal and whatever re-runs the gate. Best-effort only: a
  # failed removal logs a WARN and still escalates, so the human sees the
  # drift either way.
  remove_readiness_label_best_effort "$label"
  escalate head-changed-after-apply
fi

result="labeled"
reason="gate-passed"
emit_verdict
exit 0
