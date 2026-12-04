#!/usr/bin/env python3
"""Fit final PR-Agent reviews before GitHub publication; no live work on import."""

import argparse
from dataclasses import dataclass, field
from html import escape, unescape
from html.parser import HTMLParser
import inspect
import json
import logging
from pathlib import Path
import re
import runpy
import sys


IMAGE = "pragent/pr-agent@sha256:31b9aac6ab067bada9a0c1b001d30ebc500ea4487e00a93c18c59b9ef5fa66db"
RUNNER = "/app/pr_agent/servers/github_action_runner.py"
LOGGER = logging.getLogger("pr_agent_publication")
VOID_TAGS = {"br", "hr", "img", "wbr", "input", "meta", "link"}
STATUS_WORDS = re.compile(
    r"summary|verdict|security|compliance|verification|risk|merge|approval|"
    r"block(?:ing|er|ed)?|requires?\s+(?:fix|human)|needs?\s+fix|unknown|pending|"
    r"must\s+fix|critical|breaking\s+change|api\s+change|backward\s+compatibility",
    re.I,
)


@dataclass
class Span:
    tag: str
    start: int
    open_end: int
    close_start: int = 0
    end: int = 0
    parent: object = None
    children: list = field(default_factory=list)
    attrs: tuple = ()


def fence_spans(source):
    """Locate complete producer code fences; all surrounding prose is protected."""
    fence = None
    offset = 0
    start = 0
    spans = []
    for line in source.splitlines(keepends=True):
        match = re.match(r"^[ \t]*(`{3,}|~{3,})", line)
        if fence is None and match:
            fence = match.group(1)
            start = offset
        elif fence is not None:
            if (match and match.group(1)[0] == fence[0]
                    and len(match.group(1)) >= len(fence)
                    and not line[match.end():].rstrip("\r\n").strip(" \t")):
                spans.append((start, offset + len(line)))
                fence = None
        offset += len(line)
    if fence is not None:
        raise ValueError("unclosed source fence")
    # The classifier removes HTML comments before recognizing fences. A span
    # touching a comment can therefore cover live prose on its parser surface.
    # Keep offsets intact and fail closed rather than masking that evidence.
    comments = list(re.finditer(r"<!--[\s\S]*?-->", source))
    if source.count("<!--") != len(comments) or source.count("-->") != len(comments):
        raise ValueError("ambiguous source comment")
    if any(start < comment.end() and comment.start() < end
           for start, end in spans for comment in comments):
        raise ValueError("source fence intersects HTML comment")
    return spans


def read_inline_code_span(source, start):
    """Read matching one/two-backtick spans; the guard rejects mixed-width internal runs."""
    if start > 0 and source[start - 1] == "\\":
        raise ValueError("ambiguous escaped backtick")
    width = len(re.match(r"`+", source[start:]).group())
    if width not in (1, 2):
        raise ValueError("unsupported inline delimiter")
    for run in re.finditer(r"`+", source[start + width:]):
        if len(run.group()) != width:
            raise ValueError("mismatched inline delimiter")
        closing = start + width + run.start()
        content = source[start + width:closing]
        if (not content or re.search(r"[\r\n\v\f\x85\u2028\u2029]", content)
                or content.endswith("\\")):
            raise ValueError("ambiguous inline span")
        return closing + width, content
    raise ValueError("unmatched inline delimiter")


def read_producer_inline_code_span(source, start):
    """Producer-only reader: also accept GFM spans with internal runs of the other width.

    The shared reader above stays the guard's contract. Here, a complete one- or
    two-backtick span may hold runs of the other supported width (#2078), e.g.
    `source.startswith("``", end)`. GFM closes it at the first run of exactly the
    opening width. A boundary touching a word character is not clear, because
    an author's longer span may have been cut short there: the field stays
    unchanged. Returns (end, content, mixed).
    """
    try:
        end, content = read_inline_code_span(source, start)
        return end, content, False
    except ValueError as error:
        if str(error) != "mismatched inline delimiter":
            raise
    width = len(re.match(r"`+", source[start:]).group())
    for run in re.finditer(r"`+", source[start + width:]):
        if len(run.group()) == width:
            break
        if len(run.group()) not in (1, 2):
            raise ValueError("mismatched inline delimiter")
    else:
        raise ValueError("unmatched inline delimiter")
    closing = start + width + run.start()
    end = closing + width
    content = source[start + width:closing]
    if (re.search(r"[\r\n\v\f\x85\u2028\u2029]", content) or content.endswith("\\")
            or not content.strip(" ")
            or (start > 0 and re.match(r"\w", source[start - 1]))
            or (end < len(source) and re.match(r"\w", source[end]))):
        raise ValueError("ambiguous inline span")
    return end, content, True


def inline_code_text(content):
    """GFM single-line code strips one padding space at both ends, unless all spaces."""
    if content.startswith(" ") and content.endswith(" ") and content.strip(" "):
        return content[1:-1]
    return content


def normalize_finding_inline_code(source):
    """Format supported source spans only after proving the whole field boundary.

    Ambiguous delimiters keep the field unchanged. Raw markup anywhere outside
    supported spans (including fenced examples) also vetoes all replacements.
    This helper never receives a composed HTML review.
    """
    spans = []
    fence = None
    offset = 0
    for line in source.splitlines(keepends=True):
        marker = re.match(r"^ {0,3}(`{3,}|~{3,})([^\r\n]*)", line)
        if fence is not None or marker:
            if re.search(r"<\s*(?:/?\s*[A-Za-z]|!|\?|/?\s*$)", line):
                return source
            if fence is None:
                fence = marker.group(1)
                if fence[0] == "`" and "`" in marker.group(2):
                    return source
            elif (marker and marker.group(1)[0] == fence[0]
                  and len(marker.group(1)) >= len(fence)
                  and not marker.group(2).strip()):
                fence = None
            offset += len(line)
            continue
        index = 0
        while index < len(line):
            if line[index] == "`":
                try:
                    end, content, mixed = read_producer_inline_code_span(line, index)
                except ValueError:
                    return source
                # The guard still rejects mixed-width backtick runs, so such a
                # span always leaves the producer as escaped HTML code.
                if mixed or re.search(r"<\s*/", content):
                    spans.append((offset + index, offset + end,
                                  "<code>" + escape(inline_code_text(content)).replace("`", "&#96;") + "</code>"))
                index = end
                continue
            if (line[index] == "<"
                    and re.match(r"<\s*(?:/?\s*[A-Za-z]|!|\?|/?\s*$)", line[index:])):
                return source
            index += 1
        offset += len(line)
    if fence is not None:
        return source
    for start, end, replacement in reversed(spans):
        source = source[:start] + replacement + source[end:]
    return source


def normalize_review_render_data(output_data):
    """Copy only the recognized rendering path; state and caller data stay intact."""
    if not isinstance(output_data, dict) or not isinstance(output_data.get("review"), dict):
        return output_data
    review = output_data["review"]
    findings = review.get("key_issues_to_review")
    if not isinstance(findings, list):
        return output_data
    copied = []
    for finding in findings:
        if isinstance(finding, dict) and isinstance(finding.get("issue_content"), str):
            finding = dict(finding, issue_content=normalize_finding_inline_code(finding["issue_content"]))
        copied.append(finding)
    return dict(output_data, review=dict(review, key_issues_to_review=copied))


def mask_review_code(source, preserve_offsets=True):
    """Exclude supported single-line code and closed fences; reject ambiguity."""
    # GFM ends a line at a lone CR as well, and this scanner only follows LF.
    # Any such line end could hide a fence opener or a line-leading tag (#2257).
    if re.search(r"\r(?!\n)", source):
        raise ValueError("lone carriage return in review source")
    parts = []
    index = 0
    html_depth = []
    # Parallel to html_depth: whether the tag opened a line, so only a real
    # block-level table or details can grant the fence exception (#2257).
    html_lead = []
    html_block = None
    producer_table_closed = False
    resolved_history = False
    review_state_seen = False
    inline_tags = {"table", "tbody", "thead", "tfoot", "tr", "td", "th",
                   "details", "summary", "strong", "a", "b", "em", "span"}
    opener = re.compile(r"[ \t]*(`{3,}|~{3,})[^\r\n]*(?:\r?\n|$)")
    html = re.compile(r"<\s*/?\s*[A-Za-z]|<!|<\?")

    block_start = re.compile(r"(?:[ \t]*(?:[-+*]|[0-9]{1,9}[.)])[ \t]+)*[ \t]*")

    def starts_block(prefix):
        # An HTML block opens after a list marker too; the scanner does not
        # follow list containers, so it treats the marker as indentation (#2257).
        return block_start.fullmatch(prefix) is not None

    def opens_line(prefix):
        # Four columns of indentation make indented code, not a block opener.
        return re.fullmatch(r" {0,3}", prefix) is not None

    def masked(start, end):
        content = source[start:end]
        if preserve_offsets:
            return re.sub(r"[^\r\n]", " ", content)
        return " " + "".join(char for char in content if char in "\r\n")

    def html_markup_only(content):
        # Quoted HTML may be a fragment: do not require balanced tags here.
        # Text between tags is part of an element; prose outside is a mixture.
        if content.strip() in {"<", "</", "<!", "<!--", "<?"}:
            return True
        depth = 0
        end = 0
        # A quoted attribute value may hold "<", ">" or comment delimiters
        # (#1979). An unterminated quote never matches, so the tag fails
        # recognition and the content stays a mixture.
        tag_token = (r"<!--.*?-->|<\?.*?\?>"
                     r"|</?[A-Za-z](?:[^<>\"']|\"[^\"]*\"|'[^']*')*>")
        for token in re.finditer(tag_token, content):
            if content[end:token.start()].strip() and depth == 0:
                return False
            tag = token.group()
            if tag.startswith("</"):
                depth = max(0, depth - 1)
            elif not tag.startswith(("<!", "<?")) and not tag.endswith("/>"):
                name = re.match(r"<([A-Za-z][A-Za-z0-9-]*)", tag).group(1).lower()
                if name not in VOID_TAGS:
                    depth += 1
            end = token.end()
        return end > 0 and not content[end:].strip()

    while index < len(source):
        if index == 0 or source[index - 1] == "\n":
            line_end = source.find("\n", index)
            line_end = len(source) if line_end < 0 else line_end
            # GFM ends a block only at a line of spaces and tabs. A form feed or
            # other whitespace leaves the HTML block open (#2046).
            if not source[index:line_end].strip(" \t\r"):
                html_block = None
            if re.match(r"[ \t]*(?:[-+*]|[0-9]{1,9}[.)])[ \t]+~~~", source[index:line_end]):
                raise ValueError("unsupported fence on a list marker line")
            fence = opener.match(source, index)
            if fence:
                producer_tags = {"table", "tbody", "thead", "tfoot", "tr", "td", "th", "details"}
                # The producer fences code inside its table or details. An HTML
                # block with neither open carries no such exception, whichever
                # tag started its last line (#2046).
                if (any(tag not in producer_tags for tag in html_depth)
                        or (html_block is not None
                            and not {"table", "details"}
                            & {tag for tag, lead in zip(html_depth, html_lead) if lead})
                        or (html_block not in producer_tags | {None, "summary"}
                            and not (html_depth and html_block == "strong"))):
                    raise ValueError("ambiguous fence in raw HTML")
                indent = re.match(r"[ \t]*", source[index:]).group()
                if "\t" in indent or len(indent) > 3:
                    raise ValueError("unsupported source fence indentation")
                marker = fence.group(1)
                if marker[0] == "`" and "`" in source[fence.end(1):fence.end()]:
                    raise ValueError("invalid source fence info string")
                closing = re.compile(
                    r"^ {0,3}" + re.escape(marker[0]) + r"{" + str(len(marker))
                    + r",}[ \t]*(?:\r?\n|$)", re.M,
                ).search(source, fence.end())
                if closing is None:
                    raise ValueError("unclosed source fence")
                # GFM also ends a line at a lone CR, which the closer search
                # above does not see (#2046).
                if re.search(r"\r(?!\n)", source[index:closing.end()]):
                    raise ValueError("lone carriage return in source fence")
                # An indented fence may belong to a list item, which a dedented
                # line ends together with the fence; what follows is live. In a
                # list, a closer may also sit more than three spaces in (#2046).
                if indent and (
                        any(line.strip(" \t\r") and not line.startswith(indent)
                            for line in source[fence.end():closing.end()].split("\n"))
                        or re.search(r"^[ \t]*" + re.escape(marker[0]) + r"{" + str(len(marker))
                                     + r",}[ \t]*\r?$", source[fence.end():closing.start()], re.M)):
                    raise ValueError("source fence leaves its indented container")
                parts.append(masked(index, closing.end()))
                index = closing.end()
                continue
        if source.startswith("<!--", index):
            if re.match(r"<!--\s*pr-agent-review-state", source[index:]):
                if review_state_seen:
                    raise ValueError("duplicate review-state marker")
                end = review_state_comment_end(source, index)
                review_state_seen = True
                # Only the in-memory parser view changes. Preserve offsets for
                # publication spans; JSON strings are opaque to HTML scanning.
                parts.append("<!--" + masked(index + 4, end - 3) + "-->")
                index = end
                continue
            end = source.find("-->", index + 4)
            if end < 0:
                raise ValueError("unclosed source comment")
            end += 3
            # Complete comments are opaque; their fence-like text is never code.
            parts.append(source[index:end])
            index = end
            continue
        if source[index] == "`":
            in_html = bool(html_depth or html_block)
            history_markdown = (resolved_history and html_depth == ["details"]
                                and html_block is None)
            # The producer emits inline Markdown in its table and in the
            # canonical resolved-history details body after that table. Raw
            # standalone HTML remains unsupported.
            if (any(tag not in inline_tags for tag in html_depth)
                    or html_block not in inline_tags | {None}
                    or (in_html and "table" not in html_depth and not history_markdown)):
                raise ValueError("ambiguous backticks in HTML")
            end, content = read_inline_code_span(source, index)
            # Complete HTML-only code is literal, including tag fragments.
            # A quoted comment opener is literal too, even in an expression.
            # Mixed prose/HTML still cannot swallow closing tags, declarations
            # or processing instructions across raw container boundaries.
            if (in_html and not history_markdown and not html_markup_only(content)
                    and re.search(r"<\s*/|<!(?!--)|<\?", content)):
                raise ValueError("inline span crosses HTML markup")
            parts.append(masked(index, end))
            index = end
            continue
        if html.match(source, index):
            end = index + 1
            quote = None
            while end < len(source):
                char = source[end]
                if quote:
                    if char == quote:
                        quote = None
                elif char in ("\"", "'"):
                    quote = char
                elif char == ">":
                    end += 1
                    break
                end += 1
            tag = source[index:end]
            if "`" in tag:
                raise ValueError("ambiguous backticks in HTML tag")
            line_start = source.rfind("\n", 0, index) + 1
            name = re.match(r"<\s*(/?)\s*([A-Za-z][A-Za-z0-9-]*)", tag)
            if name:
                closing, tag_name = name.group(1), name.group(2).lower()
                history = None
                if not closing and tag_name == "details" and not html_depth and producer_table_closed:
                    history = re.match(r"<details>\s*<summary>✅ Resolved findings</summary>"
                                       r"[ \t]*\r?\n[ \t]*\r?\n", source[index:])
                if history:
                    resolved_history = True
                    history_end = resolved_history_trailer_end(source, index)
                    if history_end is not None:
                        # The canonical final history is ignored for
                        # classification (#2177): keep its own container
                        # tags, mask every byte of its body, and let the
                        # line-leading closing tag end it normally.
                        body_start = index + history.end()
                        if starts_block(source[line_start:index]):
                            html_block = tag_name
                        html_depth.append(tag_name)
                        html_lead.append(opens_line(source[line_start:index]))
                        parts.append(source[index:body_start])
                        parts.append(masked(body_start, history_end))
                        index = history_end
                        continue
                if starts_block(source[line_start:index]):
                    html_block = tag_name
                if closing:
                    if html_depth and html_depth[-1] == tag_name:
                        html_depth.pop()
                        html_lead.pop()
                        if not html_depth:
                            if tag_name == "table":
                                producer_table_closed = True
                            if tag_name == "details":
                                resolved_history = False
                elif tag_name not in VOID_TAGS:
                    html_depth.append(tag_name)
                    html_lead.append(opens_line(source[line_start:index]))
            parts.append(tag)
            index = end
            continue
        parts.append(source[index])
        index += 1
    return "".join(parts)


def resolved_history_trailer_end(source, start):
    """Offset of the canonical history's own ``</details>``, else None.

    The producer appends resolved history after the visible review and before
    its optional state marker. Only that final block qualifies: closed by a
    line-leading tag after a blank line and followed by nothing but whitespace
    and one valid state marker. Any live content after it disqualifies it.
    """
    rest = source[start:]
    markers = [m.start() for m in re.finditer(r"<!--\s*pr-agent-review-state", rest)]
    if len(markers) > 1:
        return None
    visible = rest
    if markers:
        try:
            end = review_state_comment_end(source, start + markers[0])
        except ValueError:
            return None
        if source[end:].strip():
            return None
        visible = rest[:markers[0]]
    closing = re.search(r"\r?\n[ \t]*\r?\n(</details>)\s*\Z", visible)
    if closing is None:
        return None
    # The final closer must belong to this opener. Any other details tag text
    # in the body, quoted or raw, could close the section early and expose
    # (or hide) live content; such a body keeps the strict parse instead.
    if re.search(r"<\s*/?\s*details\b", visible[len("<details>"):closing.start(1)], re.I):
        return None
    return start + closing.start(1)


def review_state_comment_end(source, start):
    """Read a v1 JSON object without interpreting delimiters in its strings."""
    header = re.match(r"<!--\s*pr-agent-review-state:v1\s+", source[start:])
    if header is None:
        raise ValueError("unknown review-state marker")

    def unique_object(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError("duplicate review-state key")
            result[key] = value
        return result

    def invalid_constant(value):
        raise ValueError("invalid review-state constant")

    decoder = json.JSONDecoder(object_pairs_hook=unique_object,
                               parse_constant=invalid_constant)
    try:
        state, end = decoder.raw_decode(source, start + header.end())
    except RecursionError as error:
        raise ValueError("review-state nesting exceeds decoder limits") from error
    if (not isinstance(state, dict)
            or ("schema_version" in state
                and (type(state["schema_version"]) is not int
                     or state["schema_version"] != 1))):
        raise ValueError("unsupported review-state payload")
    closing = re.match(r"\s*-->", source[end:])
    if closing is None:
        raise ValueError("unclosed review-state marker")
    return end + closing.end()


def has_status_evidence(source):
    # Unknown emphasis may carry a classifier heading or label. Protect it too.
    return (STATUS_WORDS.search(plain_text(source))
            or re.search(r"recommended\s+focus\s+areas\s+for\s+review|key\s+issues\s+to\s+review|"
                         r"ticket\s+compliance\s+analysis|(?:non-)?compliant\s+requirements",
                         plain_text(source), re.I)
            or re.search(r"\*\*|__|<(?:strong|b|em)\b", source, re.I))


class ReviewSpans(HTMLParser):
    """Collect balanced producer HTML spans; never regenerate review text."""

    def __init__(self, source):
        super().__init__(convert_charrefs=False)
        self.source = source
        self.offsets = [0]
        for match in re.finditer("\n", source):
            self.offsets.append(match.end())
        self.stack = []
        self.nodes = []
        self.feed(mask_review_code(source))
        self.close()
        if self.stack:
            raise ValueError("unbalanced review markup")

    def position(self):
        line, column = self.getpos()
        return self.offsets[line - 1] + column

    def handle_starttag(self, tag, attrs):
        start = self.position()
        node = Span(tag, start, start + len(self.get_starttag_text()))
        node.attrs = tuple(attrs)
        if self.stack:
            node.parent = self.stack[-1]
            node.parent.children.append(node)
        self.nodes.append(node)
        if tag in VOID_TAGS:
            node.close_start = node.end = node.open_end
        else:
            self.stack.append(node)

    def handle_startendtag(self, tag, attrs):
        if tag not in VOID_TAGS:
            raise ValueError("unexpected self-closing review tag")
        self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        if not self.stack or self.stack[-1].tag != tag:
            raise ValueError("mismatched review tag")
        node = self.stack.pop()
        node.close_start = self.position()
        end = self.source.find(">", node.close_start)
        if end < 0:
            raise ValueError("unclosed review tag")
        node.end = end + 1


def plain_text(source):
    # Match the classifier: comments disappear without splitting status words.
    source = re.sub(r"<!--[\s\S]*?-->", "", source)
    return " ".join(unescape(re.sub(r"<[^>]*>", " ", source)).split())


FINDING_MARKER = "data-pr-agent-finding"
FINDING_FIELDS = {FINDING_MARKER, "data-category", "data-severity"}
FINDING_LEVELS = {"advisory": {"low", "medium"}, "blocking": {"high", "critical"}}


def finding_prompt_schema(template):
    """Extend the pinned producer schema, never classify a free-text title."""
    anchor = "class KeyIssuesComponentLink(BaseModel):\n"
    fields = (
        '    category: Literal["advisory", "blocking"] = Field(description="Explicit finding category: '
        'blocking for an actionable defect requiring a fix before merge, advisory otherwise. Never encode this in issue_header.")\n'
        '    severity: Literal["low", "medium", "high", "critical"] = Field(description="Explicit finding severity: '
        'low or medium for advisory; high or critical for blocking. Use exactly these English literals.")\n'
    )
    if template.count(anchor + fields) == 1:
        return template
    if template.count(anchor) != 1:
        raise RuntimeError("incompatible PR-Agent finding schema")
    return template.replace(anchor, anchor + fields).replace(
        "      issue_header: |", "      category: advisory\n      severity: low\n      issue_header: |")


def focus_title_nodes(source):
    """Find the producer focus cell and its visible emphasized fields."""
    parsed = ReviewSpans(source)
    headings = [n for n in parsed.nodes if n.tag == "strong"
                and plain_text(source[n.open_end:n.close_start]) in
                {"Recommended focus areas for review", "Key issues to review"}]
    if len(headings) != 1 or headings[0].parent is None or headings[0].parent.tag != "td":
        raise ValueError("unsupported finding cell")
    heading = headings[0]
    cell = heading.parent
    return parsed, [n for n in parsed.nodes if n.tag == "strong"
                    and heading.end <= n.start < cell.close_start]


def annotate_finding_metadata(source, output_data):
    """Bind explicit source fields to each rendered title; unknown stays unknown."""
    if not isinstance(output_data, dict) or not isinstance(output_data.get("review"), dict):
        return source
    findings = output_data["review"].get("key_issues_to_review")
    if not isinstance(findings, list) or not findings:
        return source
    try:
        _, titles = focus_title_nodes(source)
        if len(titles) != len(findings):
            raise ValueError("finding count mismatch")
        replacements = []
        for node, finding in zip(titles, findings):
            if not isinstance(finding, dict) or not isinstance(finding.get("issue_header"), str):
                raise ValueError("invalid finding source")
            title = finding["issue_header"].strip()
            if title.lower() == "possible bug":
                title = "Possible Issue"  # The pinned renderer normalizes this label.
            if node.attrs or plain_text(source[node.open_end:node.close_start]) != title:
                raise ValueError("finding title mismatch")
            category, severity = finding.get("category"), finding.get("severity")
            if (not isinstance(category, str) or not isinstance(severity, str)
                    or severity not in FINDING_LEVELS.get(category, set())):
                category = severity = "unknown"
            opening = (f'<strong {FINDING_MARKER}="v1" data-category="{category}" '
                       f'data-severity="{severity}">')
            replacements.append((node.start, node.open_end, opening))
        for start, end, opening in reversed(replacements):
            source = source[:start] + opening + source[end:]
        return source
    except ValueError:
        # A producer layout mismatch must not publish an unmarked clean finding.
        return source + "\n\nVerification: required\nFinding metadata could not be bound.\n"


def explicit_finding_labels(source):
    """Validate the fixed per-title marker before returning category labels."""
    if not re.search(r"data-(?:pr-agent-finding|category|severity)\b", source):
        return None  # Existing closed-label reviews retain their separate grammar.
    parsed, titles = focus_title_nodes(source)
    tables = [n for n in parsed.nodes if n.tag == "table"]
    markers = re.findall(r"^#### \(Review updated until commit https://[^\s()]+/commit/([0-9a-f]{40})\)$", source, re.M)
    if len(tables) != 1 or len(markers) != 1 or not titles:
        raise ValueError("unbound finding metadata")
    for title in titles:
        parent = title.parent
        while parent is not None and parent.tag != "table":
            parent = parent.parent
        if parent is not tables[0]:
            raise ValueError("finding outside review table")
    marked = [n for n in parsed.nodes if any(k in FINDING_FIELDS for k, _ in n.attrs)]
    if marked != titles:
        raise ValueError("partial or misplaced finding metadata")
    labels = []
    for node in titles:
        attrs = dict(node.attrs)
        if len(attrs) != len(node.attrs) or set(attrs) != FINDING_FIELDS or attrs[FINDING_MARKER] != "v1":
            raise ValueError("invalid finding metadata marker")
        category, severity = attrs["data-category"], attrs["data-severity"]
        if severity not in FINDING_LEVELS.get(category, set()):
            raise ValueError("unknown or contradictory finding metadata")
        if category == "blocking":
            raise ValueError("explicit blocking finding requires escalation")
        labels.append("Possible Issue")
    return labels


def remove_spans(source, spans):
    for start, end in sorted(spans, reverse=True):
        source = source[:start] + source[end:]
    return source


def ancillary_candidates(source):
    """Ordered, conservative removals for the pinned renderer's GFM layout."""
    parsed = ReviewSpans(source)
    tables = [n for n in parsed.nodes if n.tag == "table" and n.parent is None]
    if len(tables) != 1:
        raise ValueError("unsupported review table layout")
    table = tables[0]
    if any(n.tag == "table" and n is not table for n in parsed.nodes):
        raise ValueError("nested review table")
    rows = [n for n in table.children if n.tag == "tr"]
    if not rows or len(rows) != len(table.children):
        raise ValueError("unsupported review rows")
    trailers, excerpts, metadata = [], [], []
    for node in parsed.nodes:
        if node.tag == "details" and node.parent is None and node.start > table.end:
            summaries = [n for n in node.children if n.tag == "summary"]
            if (len(summaries) == 1 and node.children[0] is summaries[0]
                    and plain_text(source[summaries[0].open_end:summaries[0].close_start])
                    == "💡 Tool usage guide:"
                    and not has_status_evidence(source[summaries[0].end:node.close_start])):
                trailers.append((node.start, node.end))
    for row in rows:
        if len(row.children) != 1 or row.children[0].tag != "td":
            raise ValueError("unsupported review cell")
        cell = row.children[0]
        labels = [n for n in cell.children if n.tag == "strong"]
        if not labels:
            continue  # Unknown rows are protected, never inferred as ancillary.
        label = plain_text(source[labels[0].open_end:labels[0].close_start])
        descendants = [n for n in parsed.nodes if row.start < n.start < row.end]
        if label == "Recommended focus areas for review":
            for detail in [n for n in cell.children if n.tag == "details"]:
                summaries = [n for n in detail.children if n.tag == "summary"]
                if len(summaries) != 1 or detail.children[0] is not summaries[0]:
                    raise ValueError("unsupported finding summary layout")
                summary = summaries[0]
                # Other detail/summary nodes after the issue summary are ambiguous.
                if any(n.tag in {"summary", "details"} and summary.end <= n.start < detail.close_start
                       for n in descendants):
                    raise ValueError("ambiguous source excerpt")
                # Only the producer's fenced source is ancillary. Never remove
                # unfenced text, irrespective of its HTML/Markdown status syntax.
                excerpt = source[summary.end:detail.close_start]
                excerpts.extend((summary.end + start, summary.end + end)
                                for start, end in fence_spans(excerpt))
        safe_labels = {"Estimated effort to review", "No relevant tests", "PR contains tests",
                       "Contribution time estimate", "Priority files"}
        if (label not in safe_labels or sum(n.tag == "strong" for n in descendants) != 1
                or has_status_evidence(source[labels[0].end:cell.close_start])):
            continue
        tags = {n.tag for n in descendants}
        if (not tags <= {"td", "strong", "br", "ul", "li"}
                or row.attrs or any(n.attrs for n in descendants)):
            continue
        tail = plain_text(source[labels[0].end:cell.close_start])
        if label == "Estimated effort to review" and not re.fullmatch(r":\s*[1-5]\s*[🔵⚪]{5}", tail):
            continue
        if label in {"No relevant tests", "PR contains tests"} and tail:
            continue
        if label == "Contribution time estimate" and not re.fullmatch(
                r"\(best, average, worst case\):\s*[\d.]+\s*(?:minutes?|hours?)\s*\|\s*"
                r"[\d.]+\s*(?:minutes?|hours?)\s*\|\s*[\d.]+\s*(?:minutes?|hours?)", tail):
            continue
        metadata.append((row.start, row.end))
    return trailers, excerpts, metadata


def notice(body, limit, visible_reduced):
    messages = (
        "\n\n> Review history/ancillary content omitted to preserve the current summary and verdict."
        if visible_reduced else "\n\n> Review history omitted to preserve the current summary and verdict.",
        "\n\n> Content omitted." if visible_reduced else "\n\n> History omitted.",
    )
    for message in messages:
        if len(body) + len(message) <= limit:
            return body + message
    return body


def diagnostic(body, limit, headers):
    message = "\n\nVerification: required\nReview content exceeded the publication limit or was unsafe. Manual review required."
    metadata = []
    for line in body.splitlines():
        if (any(line.startswith(header) for header in headers)
                or re.fullmatch(r"<!-- pr-agent:review:(?:full|incremental) -->", line)
                or re.fullmatch(r"#### \(Review updated until commit https://[^\s)]+\)", line)):
            metadata.append(line)
    prefix = "\n\n".join(metadata)
    if len(prefix + message) <= limit:
        return prefix + message
    if len(message) <= limit:
        return message
    short = "Verification: required"
    return short if len(short) <= limit else "?"


def fit_review(body, limit, state_api, headers):
    if isinstance(limit, bool) or not isinstance(limit, int) or limit <= 0:
        raise ValueError("publication limit must be a positive integer")
    if len(body) <= limit:
        return body
    reason = "history"
    parsed = state_api.parse_review_state(body)
    if not parsed.valid:
        result = diagnostic(body, limit, headers)
        reason = "unsafe_state"
    else:
        visible, marker = state_api.split_review_state_marker(body)
        current = visible
        if parsed.state is not None:
            resolved = state_api._render_resolved_section(parsed.state)
            if resolved and current.endswith("\n\n" + resolved):
                current = current[:-(len(resolved) + 2)]
        with_marker = current + ("\n\n" + marker + "\n" if marker else "")
        if len(with_marker) <= limit:
            result = notice(with_marker, limit, False)
        elif len(current) <= limit:
            result = notice(current, limit, False)
        else:
            try:
                groups = ancillary_candidates(current)
                spans = []
                reduced = current
                for group in groups:
                    spans.extend(group)
                    reduced = remove_spans(current, spans)
                    if len(reduced) <= limit:
                        break
                if len(reduced) <= limit:
                    result = notice(reduced, limit, True)
                    reason = "history_and_ancillary"
                else:
                    result = diagnostic(body, limit, headers)
                    reason = "protected_content_exceeds_limit"
            except ValueError:
                result = diagnostic(body, limit, headers)
                reason = "unsafe_visible_layout"
    LOGGER.warning("PR-Agent publication omission: reason=%s original_chars=%d published_chars=%d limit=%d",
                   reason, len(body), len(result), limit)
    return result


def require_signature(function, names):
    parameters = list(inspect.signature(function).parameters.values())
    if ([p.name for p in parameters] != names
            or any(p.kind not in {p.POSITIONAL_ONLY, p.POSITIONAL_OR_KEYWORD} for p in parameters)):
        raise RuntimeError("incompatible PR-Agent runtime hook: " + function.__qualname__)


def is_review_body(body, headers):
    if not isinstance(body, str):
        return False
    first_line = body.split("\n", 1)[0]
    return any(first_line == header or first_line.startswith(header + " ") for header in headers)


def bind_review_record(provider, body, state_api, headers):
    """Bind newly generated output to the provider's reviewed commit, never a prior comment."""
    head = getattr(getattr(provider, "last_commit_id", None), "sha", None)
    repo = getattr(provider, "repo", None)
    if not isinstance(head, str) or not re.fullmatch(r"[0-9a-f]{40}", head):
        raise RuntimeError("review publication: reviewed SHA unavailable")
    if not isinstance(repo, str) or not re.fullmatch(r"[^/\s]+/[^/\s]+", repo):
        raise RuntimeError("review publication: repository identity unavailable")
    url = provider.get_latest_commit_url()
    if not isinstance(url, str) or not re.fullmatch(
            r"https://[^/\s()]+/" + re.escape(repo) + "/commit/" + head, url):
        raise RuntimeError("review publication: commit URL identity mismatch")
    parsed = state_api.parse_review_state(body)
    if not parsed.valid:
        raise RuntimeError("review publication: review state unavailable")
    if parsed.state is not None and parsed.state.get("last_run", {}).get("head_sha") != head:
        raise RuntimeError("review publication: review state SHA mismatch")
    # The provider's commit object is the reviewed context. Refresh the PR only
    # as a drift check; never relabel an older review with the new live head.
    if not provider.pr or provider.issue_main:
        raise RuntimeError("review publication: PR context unavailable")
    provider.pr.update()
    if provider.pr.head.sha != head:
        raise RuntimeError("review publication: head moved during review")
    first_line, separator, remainder = body.partition("\n")
    marker = f"#### (Review updated until commit {url})"
    bound = first_line + "\n\n" + marker + "\n" + (remainder if separator else "")
    fitted = fit_review(bound, provider.max_comment_chars, state_api, headers)
    if marker not in fitted:
        raise RuntimeError("review publication: head binding cannot fit")
    return fitted


def publish_review_record(provider, body, publisher, state_api, headers):
    expected = bind_review_record(provider, body, state_api, headers)
    # One create, then an independent read. Failure/uncertainty is terminal;
    # never edit an old record or retry a possibly completed creation.
    response = publisher(provider, expected, is_temporary=False)
    comment_id = getattr(response, "id", None)
    if isinstance(comment_id, bool) or not isinstance(comment_id, int) or comment_id <= 0:
        raise RuntimeError("review publication: creation identity unavailable")
    readback = provider.pr.get_issue_comment(comment_id)
    if type(readback.id) is not int or readback.id != comment_id or readback.body != expected:
        raise RuntimeError("review publication: readback mismatch")
    return response


def install_hooks():
    import pr_agent.algo.review_finding_state as state_api
    import pr_agent.algo.utils as utils
    from pr_agent.algo.comment_identity import PRReviewHeader
    from pr_agent.git_providers.github_provider import GithubProvider
    import pr_agent.tools.pr_reviewer as reviewer

    renderer = utils.convert_to_markdown_v2
    composer = state_api.append_review_state
    limiter = GithubProvider.limit_output_characters
    publisher = GithubProvider.publish_comment
    editor = GithubProvider.edit_comment
    persistent = GithubProvider.publish_persistent_comment_full
    require_signature(renderer, ["output_data", "gfm_supported", "incremental_review", "git_provider", "files"])
    if reviewer.convert_to_markdown_v2 is not renderer:
        raise RuntimeError("incompatible PR-Agent renderer alias")
    require_signature(composer, ["review_body", "state", "max_chars"])
    require_signature(limiter, ["self", "output", "max_chars"])
    require_signature(state_api.parse_review_state, ["comment_body"])
    require_signature(state_api.split_review_state_marker, ["comment_body"])
    require_signature(state_api._render_resolved_section, ["state"])
    require_signature(GithubProvider.publish_comment, ["self", "pr_comment", "is_temporary"])
    require_signature(GithubProvider.edit_comment, ["self", "comment", "body"])
    require_signature(persistent, ["self", "pr_comment", "initial_header", "update_header", "name",
                                   "final_update_message", "as_thread", "identity_marker",
                                   "legacy_initial_header", "require_agent_authorship", "fallback_on_error"])
    if reviewer.append_review_state is not composer or not Path(RUNNER).is_file():
        raise RuntimeError("incompatible PR-Agent composer alias or action runner")
    headers = tuple(header.value for header in PRReviewHeader)
    if len(headers) != 2 or not all(isinstance(h, str) and h.startswith("## ") for h in headers):
        raise RuntimeError("incompatible PR-Agent review identities")
    if getattr(GithubProvider, "_workflow_immutable_review_hook", False):
        return

    # The pinned model forbids extra fields. Extend the actual validation tree
    # as well as the prompt, retaining all existing types and extra-field guards.
    from pydantic import create_model
    from typing import Literal
    import pr_agent.algo.output_models as models
    finding_model = create_model(
        "WorkflowFinding", __base__=models.KeyIssuesComponentLink,
        category=(Literal["advisory", "blocking"], ...),
        severity=(Literal["low", "medium", "high", "critical"], ...),
    )
    review_model = create_model(
        "WorkflowReview", __base__=models.Review,
        key_issues_to_review=(list[finding_model], ...),
    )
    output_model = create_model(
        "WorkflowPRReview", __base__=models.PRReview, review=(review_model, ...),
    )
    from pr_agent.config_loader import get_settings
    settings = get_settings()
    settings.set("pr_review_prompt.system", finding_prompt_schema(settings.pr_review_prompt.system))

    def source_renderer(output_data, gfm_supported=True, incremental_review=None,
                        git_provider=None, files=None):
        rendering_data = normalize_review_render_data(output_data) if gfm_supported else output_data
        rendered = renderer(rendering_data, gfm_supported, incremental_review, git_provider, files)
        return annotate_finding_metadata(rendered, output_data) if gfm_supported else rendered

    def deferred_composer(review_body, state, max_chars=None):
        return composer(review_body, state, max_chars=None)

    def publication_limiter(self, output, max_chars):
        first_line = output.split("\n", 1)[0]
        if any(first_line == header or first_line.startswith(header + " ") for header in headers):
            return fit_review(output, max_chars, state_api, headers)
        return limiter(self, output, max_chars)

    def immutable_publication(self, pr_comment, is_temporary=False):
        if is_review_body(pr_comment, headers):
            if is_temporary:
                raise RuntimeError("review publication: temporary review unsupported")
            return publish_review_record(self, pr_comment, publisher, state_api, headers)
        return publisher(self, pr_comment, is_temporary)

    def immutable_edit(self, comment, body):
        if is_review_body(body, headers):
            return publish_review_record(self, body, publisher, state_api, headers)
        if is_review_body(getattr(comment, "body", None), headers):
            raise RuntimeError("review publication: prior review cannot be overwritten")
        return editor(self, comment, body)

    def immutable_persistent(self, pr_comment, initial_header, update_header=True, name="review",
                             final_update_message=True, as_thread=False, identity_marker=None,
                             legacy_initial_header=None, require_agent_authorship=False,
                             fallback_on_error=True):
        if is_review_body(pr_comment, headers):
            if as_thread:
                raise RuntimeError("review publication: issue-comment record required")
            return publish_review_record(self, pr_comment, publisher, state_api, headers)
        return persistent(self, pr_comment, initial_header, update_header, name, final_update_message,
                          as_thread, identity_marker, legacy_initial_header,
                          require_agent_authorship, fallback_on_error)

    utils.convert_to_markdown_v2 = source_renderer
    reviewer.convert_to_markdown_v2 = source_renderer
    reviewer.PRReview = output_model
    state_api.append_review_state = deferred_composer
    reviewer.append_review_state = deferred_composer
    GithubProvider.limit_output_characters = publication_limiter
    GithubProvider.publish_comment = immutable_publication
    GithubProvider.edit_comment = immutable_edit
    GithubProvider.publish_persistent_comment_full = immutable_persistent
    GithubProvider._workflow_immutable_review_hook = True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", action="store_true", help="print immutable image without importing PR-Agent")
    args = parser.parse_args()
    if args.image:
        print(IMAGE)
        return
    sys.path.insert(0, "/app")
    install_hooks()
    runpy.run_path(RUNNER, run_name="__main__")


if __name__ == "__main__":
    main()
