#!/usr/bin/env python3
"""design-reference-check.py - check a spec's or plan's design references (#2209).

Spec: docs/specs/developments/20261210090529_2209-design-references-spec-plan/
Contract: "Citing designs from specs and plans" in
docs/workflow/development-workflow/mockup-framework.md

Called by design-reference-check.sh, which owns the command-line contract:

    spec <spec-document> --repo-root <dir> --verify <verify-script> [--bash <bash>]
    plan <plan-document> --repo-root <dir> --verify <verify-script> [--bash <bash>]

stdin carries the lines of workflow_design_opt_in (#2211) and, when opted in, a
DESIGN_ROOT_PREFIX=<prefix> line from workflow_design_root_prefix.

Output is KEY=value lines on stdout, escaped like workflow_design_opt_in. Exit
0 is a continuing outcome, 1 a not-ready or stopped one, 2 a caller or
environment error (stderr only, empty stdout).

Every citation is answered by the #2206 verify script through its CLI
(`mockup-manifest-verify.sh resolve`); this module never imports it. The only
subprocesses are that script and read-only Git probes run with
GIT_OPTIONAL_LOCKS=0. The module writes no file and uses no network. Standard
library only; Python 3.9+.
"""

import os
import posixpath
import re
import subprocess
import sys

VERIFY_TIMEOUT_SECONDS = 60
GIT_TIMEOUT_SECONDS = 30
CONFIG_FILE = ".ai-dev-workflow.yaml"
WHOLE_SCREEN = "whole screen"

SECTION_HEADINGS = {"spec": "Design References", "plan": "Design Mapping"}
TABLE_HEADERS = {
    "spec": ("Mockup", "Screen id", "State id", "Link", "What changes"),
    "plan": ("Mockup", "Screen id", "State id", "Link", "Implementation paths", "Tasks"),
}

OUTCOME_LABELS = {
    "not_applicable": "Not applicable",
    "no_screens": "No screens affected",
    "resolved": "All references resolve",
    "section_missing": "Section missing",
    "broken": "Broken references",
    "undeclared_reference": "Undeclared reference",
    "mapping_incomplete": "Mapping incomplete",
    "invalid_configuration": "Invalid configuration",
}
CONTINUING = ("not_applicable", "no_screens", "resolved")
RESULT_LABELS = {
    "resolves": "Resolves",
    "does_not_resolve": "Does not resolve",
    "cannot_check": "Cannot check",
    "malformed": "Malformed",
}
ACTIONS = {
    "does_not_resolve": "fix the declaration, or add the screen or state to the mockup and manifest",
    "cannot_check": "fix the manifest",
    "malformed": "correct the declaration",
    "undeclared_spec": "amend the spec to declare it",
    "undeclared_refactor": "add it to the plan's own declarations",
    "mapping_incomplete": "map it with paths and tasks",
}
EMPTY_MAPPING_VALUES = ("", "-", "–", "—", "tbd", "n/a")
USAGE = """usage: design-reference-check.sh spec <spec-document> [--repo-root <dir>]
       design-reference-check.sh plan <plan-document> [--repo-root <dir>]"""


class UsageError(Exception):
    """A caller or environment error: exit 2, stderr only, empty stdout."""


# ── Output (#2211 escaping) ─────────────────────────────────────────────────


def escape(text):
    out = []
    for char in text:
        code = ord(char)
        if char == "\\":
            out.append("\\\\")
        elif char == "\r":
            out.append("\\r")
        elif char == "\n":
            out.append("\\n")
        elif char == "\t":
            out.append("\\t")
        elif code < 32 or code == 127:
            out.append("\\x%02x" % code)
        elif 128 <= code <= 159:
            out.append("\\u%04x" % code)
        else:
            out.append(char)
    return "".join(out)


def unescape(text):
    out = []
    i = 0
    n = len(text)
    while i < n:
        char = text[i]
        if char == "\\" and i + 1 < n:
            nxt = text[i + 1]
            if nxt == "\\":
                out.append("\\")
                i += 2
                continue
            if nxt in "rnt":
                out.append({"r": "\r", "n": "\n", "t": "\t"}[nxt])
                i += 2
                continue
            if nxt == "x" and re.match(r"[0-9a-fA-F]{2}\Z", text[i + 2:i + 4]):
                out.append(chr(int(text[i + 2:i + 4], 16)))
                i += 4
                continue
            if nxt == "u" and re.match(r"[0-9a-fA-F]{4}\Z", text[i + 2:i + 6]):
                out.append(chr(int(text[i + 2:i + 6], 16)))
                i += 6
                continue
        out.append(char)
        i += 1
    return "".join(out)


def render(pairs):
    """KEY=value lines: (key, value) tuples are escaped; a plain string is an
    already-escaped line (the opt-in's DESIGN_PROBLEM lines) and passes through."""
    out = []
    for item in pairs:
        if isinstance(item, tuple):
            out.append("%s=%s\n" % (item[0], escape(item[1])))
        else:
            out.append(item + "\n")
    return "".join(out)


# ── Document text (P4) ──────────────────────────────────────────────────────


def normalize_text(text):
    """Drop a leading BOM and normalize CRLF line endings."""
    if text.startswith("﻿"):
        text = text[1:]
    return text.replace("\r\n", "\n")


FENCE_OPEN = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")


def visible_lines(text):
    """One entry per line: its text with HTML comments removed, or None when the
    line is inside a fenced code block, is a fence line, or held only a comment.

    A fence is three or more backticks or tildes and closes only with the same
    character, at least as long as the opening fence (CommonMark). HTML
    comments may span lines.
    """
    result = []
    fence = None  # (char, length) of the open fence
    in_comment = False
    for line in normalize_text(text).split("\n"):
        if fence is not None:
            char, length = fence
            stripped = line.strip(" ")
            if (len(line) - len(line.lstrip(" ")) <= 3 and stripped
                    and set(stripped.rstrip(" \t")) == {char}
                    and len(stripped.rstrip(" \t")) >= length):
                fence = None
            result.append(None)
            continue
        kept = []
        rest = line
        had_comment = False
        while rest:
            if in_comment:
                end = rest.find("-->")
                had_comment = True
                if end < 0:
                    rest = ""
                    break
                rest = rest[end + 3:]
                in_comment = False
                continue
            start = rest.find("<!--")
            if start < 0:
                kept.append(rest)
                break
            kept.append(rest[:start])
            rest = rest[start + 4:]
            in_comment = True
            had_comment = True
        visible = "".join(kept)
        if had_comment and not visible.strip():
            result.append(None)
            continue
        match = FENCE_OPEN.match(visible)
        if match:
            marker = match.group(1)
            if not (marker[0] == "`" and "`" in match.group(2)):
                fence = (marker[0], len(marker))
                result.append(None)
                continue
        result.append(visible)
    return result


HEADING = re.compile(r"^ {0,3}(#{1,6})(?=[ \t]|$)(.*)$")
CLOSING_SEQUENCE = re.compile(r"(?:^|[ \t]+)#+[ \t]*$")


def heading(line):
    """(level, text) of an ATX heading line, or None."""
    if line is None:
        return None
    match = HEADING.match(line)
    if not match:
        return None
    content = match.group(2).strip(" \t")
    content = CLOSING_SEQUENCE.sub("", content).strip(" \t")
    return len(match.group(1)), content


DELIMITER_CELL = re.compile(r"^:?-+:?$")


def split_cells(line):
    """Cells of a GFM pipe-table row; only \\| escapes a pipe."""
    body = line.strip()
    if body.startswith("|"):
        body = body[1:]
    if body.endswith("|") and not body.endswith("\\|"):
        body = body[:-1]
    cells = []
    current = []
    i = 0
    while i < len(body):
        char = body[i]
        if char == "\\" and i + 1 < len(body) and body[i + 1] == "|":
            current.append("|")
            i += 2
            continue
        if char == "|":
            cells.append("".join(current))
            current = []
        else:
            current.append(char)
        i += 1
    cells.append("".join(current))
    return [cell.strip() for cell in cells]


def has_unescaped_pipe(line):
    return re.search(r"(?<!\\)\|", line) is not None


def is_delimiter_row(line):
    if line is None or "-" not in line:
        return False
    cells = split_cells(line)
    return bool(cells) and all(DELIMITER_CELL.match(cell) for cell in cells)


def strip_backticks(value):
    if len(value) >= 2 and value.startswith("`") and value.endswith("`"):
        return value[1:-1].strip()
    return value


STATEMENT = re.compile("^No screens affected(?:$|[.: —])")


class Section:
    def __init__(self, state, rows=(), no_screens=False):
        self.state = state
        self.rows = list(rows)
        self.no_screens = no_screens


def parse_section(text, stage):
    """The design section of a document (P4): its SECTION state and rows.

    Each row is a list of cell values with one pair of backticks removed,
    padded or cut to the header's column count (GFM).
    """
    title = SECTION_HEADINGS[stage]
    expected = TABLE_HEADERS[stage]
    lines = visible_lines(text)
    starts = [i for i, line in enumerate(lines) if heading(line) == (2, title)]
    if not starts:
        return Section("missing")
    if len(starts) > 1:
        return Section("duplicate")
    body = []
    for line in lines[starts[0] + 1:]:
        found = heading(line)
        if found is not None and found[0] <= 2:
            break
        body.append(line)

    rows = []
    tables = 0
    unrecognized = False
    statement = False
    i = 0
    while i < len(body):
        line = body[i]
        if line is None:
            i += 1
            continue
        if (has_unescaped_pipe(line) and i + 1 < len(body)
                and is_delimiter_row(body[i + 1])):
            tables += 1
            header = tuple(split_cells(line))
            if header != expected or len(split_cells(body[i + 1])) != len(header) or tables > 1:
                unrecognized = True
            i += 2
            while i < len(body):
                row = body[i]
                if row is None:
                    i += 1
                    continue
                if not row.strip() or not has_unescaped_pipe(row):
                    break
                cells = [strip_backticks(cell) for cell in split_cells(row)]
                cells = (cells + [""] * len(expected))[:len(expected)]
                rows.append(cells)
                i += 1
            continue
        if STATEMENT.match(line.strip()):
            statement = True
        i += 1

    if unrecognized:
        return Section("unrecognized_table")
    if rows and statement:
        return Section("both")
    if not rows and not statement:
        return Section("empty")
    return Section("present", rows, no_screens=statement and not rows)


# ── Declarations (P5) ───────────────────────────────────────────────────────

TOKEN_SPLIT = re.compile(r"[\s,;&]+")
INLINE_LINK = re.compile(r"(!?)\[((?:[^\[\]\\]|\\.)*)\]\(([^()]*)\)")
SCHEME = re.compile(r"^[A-Za-z][A-Za-z0-9+.\-]*:")


def tokens(value):
    return [token for token in TOKEN_SPLIT.split(value.strip()) if token]


def state_key(value):
    value = value.strip()
    return WHOLE_SCREEN if value in ("", WHOLE_SCREEN) else value


def declaration_key(cells):
    return (cells[0].strip(), cells[1].strip(), state_key(cells[2]))


def describe_key(key):
    return "%s %s %s" % tuple(part if part else "(empty)" for part in key)


def mockup_problem(mockup):
    if not mockup:
        return "no mockup"
    if mockup == "mockups":
        return None
    if not mockup.startswith("mockups/"):
        return "mockup is not mockups or mockups/<folder>"
    folder = mockup[len("mockups/"):]
    if folder in ("", ".", "..") or "/" in folder or "\\" in folder or tokens(folder) != [folder]:
        return "mockup is not mockups or mockups/<folder>"
    return None


def link_target(cell):
    """(target, problem): the single inline link target of a link cell."""
    links = [m for m in INLINE_LINK.finditer(cell) if not m.group(1)]
    if not links:
        return None, "no link"
    if len(links) > 1:
        return None, "more than one link"
    target = links[0].group(3).strip()
    if target.startswith("<") and target.endswith(">"):
        target = target[1:-1]
        if "<" in target or ">" in target:
            return None, "link target is not a single path"
    elif re.search(r"\s", target):
        return None, "link has a title or spaces; a title is not allowed"
    if not target:
        return None, "empty link target"
    return target, None


def expected_fragment(screen, state):
    if state == WHOLE_SCREEN:
        return "screen=%s" % screen
    return "screen=%s&state=%s" % (screen, state)


def fragment_problem(fragment, screen, state):
    want = expected_fragment(screen, state)
    if fragment == want:
        return None
    if state != WHOLE_SCREEN and fragment == "state=%s&screen=%s" % (state, screen):
        return "link keys out of order: expected #%s" % want
    return "link fragment is not #%s" % want


def link_problem(cell, mockup, screen, state, document_dir, prefix):
    target, problem = link_target(cell)
    if problem:
        return problem
    path, hash_sign, fragment = target.partition("#")
    if SCHEME.match(path):
        return "link has a URL scheme"
    if path.startswith("/") or path.startswith("\\"):
        return "link path is absolute"
    if "?" in path:
        return "link path carries a query"
    if not path:
        return "link has no path to the mockup page"
    resolved = posixpath.normpath(posixpath.join(document_dir, path))
    if resolved == ".." or resolved.startswith("../"):
        return "link path leaves the repository"
    page = "%s%s/index.html" % (prefix, mockup)
    if resolved != page:
        return "link path does not open %s" % page
    if not hash_sign:
        return "link has no #%s fragment" % expected_fragment(screen, state)
    return fragment_problem(fragment, screen, state)


def row_problem(cells, document_dir, prefix):
    """The first reason a declaration row is malformed, or None (P5)."""
    mockup, screen_cell, state_cell, link_cell = cells[0], cells[1], cells[2], cells[3]
    problem = mockup_problem(mockup)
    if problem:
        return problem
    screen_tokens = tokens(screen_cell)
    if not screen_tokens:
        return "no screen"
    if len(screen_tokens) > 1:
        return "more than one screen"
    state = state_key(state_cell)
    if state != WHOLE_SCREEN and len(tokens(state)) > 1:
        return "more than one state"
    return link_problem(link_cell, mockup, screen_tokens[0], state, document_dir, prefix)


def mapping_empty(value):
    return value.strip().lower() in EMPTY_MAPPING_VALUES


# ── Citation through the verify script (D3) ─────────────────────────────────


class Resolver:
    def __init__(self, bash, verify, repo_root, prefix):
        self.bash = bash
        self.verify = verify
        self.repo_root = repo_root
        self.prefix = prefix
        self.cache = {}

    def resolve(self, mockup, screen, state):
        key = (mockup, screen, state)
        if key not in self.cache:
            self.cache[key] = self._run(mockup, screen, state)
        return self.cache[key]

    def _run(self, mockup, screen, state):
        manifest = os.path.join(self.repo_root, self.prefix + mockup, "mockup-manifest.js")
        argv = [self.bash, self.verify, "resolve", manifest, "--screen=" + screen]
        if state != WHOLE_SCREEN:
            argv.append("--state=" + state)
        argv += ["--repo-root", self.repo_root]
        try:
            done = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, timeout=VERIFY_TIMEOUT_SECONDS,
                                  check=False)
        except subprocess.TimeoutExpired:
            raise UsageError("the manifest verify script timed out after %d seconds"
                             % VERIFY_TIMEOUT_SECONDS)
        except OSError as exc:
            raise UsageError("the manifest verify script could not run (%s)" % exc.strerror)
        if done.returncode not in (0, 1):
            raise UsageError("the manifest verify script failed with exit %d" % done.returncode)
        fields = {}
        for line in done.stdout.decode("utf-8", "replace").split("\n"):
            name, sep, value = line.partition("=")
            if sep:
                fields.setdefault(name, value)
        code = fields.get("CITATION_RESULT")
        if code not in ("resolves", "does_not_resolve", "cannot_check"):
            raise UsageError("the manifest verify script gave no citation answer")
        if (code == "resolves") != (done.returncode == 0):
            raise UsageError("the manifest verify script gave an inconsistent answer")
        reason = unescape(fields.get("CITATION_REASON", "")).replace("_", " ")
        return code, reason


# ── Git probes (BR8) ────────────────────────────────────────────────────────


def git(repo_root, args):
    env = dict(os.environ)
    env["GIT_OPTIONAL_LOCKS"] = "0"
    try:
        done = subprocess.run(["git", "-C", repo_root] + args, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              timeout=GIT_TIMEOUT_SECONDS, check=False, env=env)
    except (OSError, subprocess.SubprocessError):
        return None
    if done.returncode != 0:
        return None
    return done.stdout.decode("utf-8", "replace")


def checked_head(repo_root):
    out = git(repo_root, ["rev-parse", "--verify", "-q", "HEAD"])
    head = out.strip() if out else ""
    return head if re.match(r"^[0-9a-f]{40,64}$", head) else "unknown"


def checked_clean(repo_root, paths):
    """true when git status reports nothing for the paths that apply."""
    out = git(repo_root, ["status", "--porcelain", "--untracked-files=all", "--"] + paths)
    if out is None:
        return "unknown"
    return "true" if out.strip() == "" else "false"


# ── Arguments and inputs ────────────────────────────────────────────────────


def parse_args(argv):
    if len(argv) < 2 or argv[0] not in SECTION_HEADINGS:
        raise UsageError("expected spec or plan and a document path")
    stage, document = argv[0], argv[1]
    values = {}
    i = 2
    while i < len(argv):
        name = argv[i]
        if name not in ("--repo-root", "--verify", "--bash") or i + 1 >= len(argv):
            raise UsageError("unknown option or missing value: %s" % escape(name))
        if name in values or argv[i + 1] == "":
            raise UsageError("%s given twice or empty" % name)
        values[name] = argv[i + 1]
        i += 2
    for name in ("--repo-root", "--verify"):
        if name not in values:
            raise UsageError("%s is required" % name)
    return stage, document, values


def inside(path, root):
    return path == root or path.startswith(root.rstrip(os.sep) + os.sep)


def read_document(path):
    try:
        with open(path, "rb") as handle:
            raw = handle.read()
    except OSError:
        raise UsageError("cannot read %s" % escape(path))
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        raise UsageError("%s is not valid UTF-8" % escape(path))


SPEC_NAME = re.compile(r"^1_.+_specs(?:\.doc)?\.md$")


def find_spec(folder):
    try:
        names = sorted(os.listdir(folder))
    except OSError:
        raise UsageError("cannot list the plan's development folder")
    specs = [name for name in names if SPEC_NAME.match(name)
             and os.path.isfile(os.path.join(folder, name))]
    if len(specs) > 1:
        raise UsageError("more than one spec beside the plan: %s" % ", ".join(specs))
    return os.path.join(folder, specs[0]) if specs else None


def read_opt_in(stream):
    lines = stream.read().decode("utf-8", "replace").split("\n")
    while lines and lines[-1] == "":
        lines.pop()
    if not lines or not lines[0].startswith("DESIGN_OPT_IN="):
        raise UsageError("the design opt-in check gave no DESIGN_OPT_IN= outcome")
    fields = {}
    problems = []
    for line in lines:
        key, _, value = line.partition("=")
        if key in ("DESIGN_PROBLEM_COUNT", "DESIGN_PROBLEM"):
            problems.append(line)
        fields.setdefault(key, value)
    return fields, problems


def normalized_prefix(root):
    normal = posixpath.normpath(root.replace("\\", "/"))
    return "" if normal == "." else normal + "/"


# ── Evaluation (P6, P7) ─────────────────────────────────────────────────────


def evaluate(stage, document, text, spec_text, has_spec, prefix, resolver):
    """(outcome, section_state, declarations, actions) for an opted-in document.

    declarations: list of (description, result, label, detail).
    """
    section = parse_section(text, stage)
    if section.state != "present":
        return "section_missing", section.state, None, []
    document_dir = posixpath.dirname(document)

    declarations = []
    broken = []
    for cells in section.rows:
        key = declaration_key(cells)
        problem = row_problem(cells, document_dir, prefix)
        if problem:
            result, detail = "malformed", problem
        else:
            screen = tokens(cells[1])[0]
            result, detail = resolver.resolve(key[0], screen, key[2])
            if result == "resolves":
                detail = ""
        declarations.append((describe_key(key), result, RESULT_LABELS[result], detail))
        if result != "resolves":
            broken.append((key, result, detail))
    if broken:
        actions = ["%s: %s: %s; %s; %s" % (document, describe_key(key), detail,
                                           RESULT_LABELS[result], ACTIONS[result])
                   for key, result, detail in broken]
        return "broken", section.state, declarations, actions

    if stage == "spec":
        return ("no_screens" if section.no_screens else "resolved",
                section.state, declarations, [])

    plan_keys = [declaration_key(cells) for cells in section.rows]
    if has_spec:
        spec_section = parse_section(spec_text, "spec") if spec_text is not None else Section("missing")
        declared = []
        if spec_section.state == "present":
            for cells in spec_section.rows:
                if cells[0].strip() and cells[1].strip():
                    key = declaration_key(cells)
                    if key not in declared:
                        declared.append(key)
        undeclared = [key for key in plan_keys if key not in declared]
        if undeclared:
            actions = ["%s: %s: not declared in the spec; Undeclared reference; %s"
                       % (document, describe_key(key), ACTIONS["undeclared_spec"])
                       for key in undeclared]
            return "undeclared_reference", section.state, declarations, actions
    else:
        declared = []
        for key in plan_keys:
            if key not in declared:
                declared.append(key)

    actions = []
    for key in declared:
        if key not in plan_keys:
            actions.append("%s: %s: not mapped; Mapping incomplete; %s"
                           % (document, describe_key(key), ACTIONS["mapping_incomplete"]))
    for cells in section.rows:
        empty = [name for name, value in (("Implementation paths", cells[4]), ("Tasks", cells[5]))
                 if mapping_empty(value)]
        if empty:
            actions.append("%s: %s: empty %s; Mapping incomplete; %s"
                           % (document, describe_key(declaration_key(cells)),
                              " and ".join(empty), ACTIONS["mapping_incomplete"]))
    if actions:
        return "mapping_incomplete", section.state, declarations, actions
    return ("no_screens" if section.no_screens else "resolved",
            section.state, declarations, [])


def run(argv, stdin):
    stage, document_arg, values = parse_args(argv)
    if not os.path.isdir(values["--repo-root"]):
        raise UsageError("--repo-root is not a directory")
    repo_root = os.path.realpath(values["--repo-root"])
    if not os.path.isfile(document_arg):
        raise UsageError("document not found: %s" % escape(document_arg))
    document_path = os.path.realpath(document_arg)
    if not inside(document_path, repo_root) or document_path == repo_root:
        raise UsageError("the document is outside the repository root")
    document = os.path.relpath(document_path, repo_root).replace(os.sep, "/")

    fields, problems = read_opt_in(stdin)
    optin = fields["DESIGN_OPT_IN"]
    pairs = []
    clean_paths = [document, CONFIG_FILE]

    def finish(outcome, extra):
        head = checked_head(repo_root)
        clean = checked_clean(repo_root, clean_paths)
        out = [("DESIGN_REFERENCES", outcome), ("DESIGN_REFERENCES_LABEL", OUTCOME_LABELS[outcome]),
               ("STAGE", stage), ("DOCUMENT", document)]
        out += extra
        out += [("CHECKED_HEAD", head), ("CHECKED_CLEAN", clean)]
        return render(out), (0 if outcome in CONTINUING else 1)

    if optin == "not_opted_in":
        return finish("not_applicable", [])
    if optin == "invalid":
        return finish("invalid_configuration", problems)
    if optin != "opted_in" or "DESIGN_ROOT" not in fields or "DESIGN_ROOT_PREFIX" not in fields:
        raise UsageError("the design opt-in check gave an unexpected outcome")
    design_root = unescape(fields["DESIGN_ROOT"])
    prefix = unescape(fields["DESIGN_ROOT_PREFIX"])
    if prefix != normalized_prefix(design_root):
        raise UsageError("the design root prefix does not match the design root")
    if "--bash" not in values:
        values["--bash"] = "bash"

    text = read_document(document_path)
    spec_text = None
    has_spec = False
    if stage == "plan":
        spec_path = find_spec(os.path.dirname(document_path))
        if spec_path is not None:
            has_spec = True
            spec_text = read_document(spec_path)
            spec_shown = os.path.relpath(spec_path, repo_root).replace(os.sep, "/")
            pairs.append(("SPEC_DOCUMENT", spec_shown))
            clean_paths.append(spec_shown)
        else:
            pairs.append(("SPEC_DOCUMENT", "none"))
    clean_paths.append(prefix.rstrip("/") or ".")
    pairs += [("DESIGN_ROOT", design_root), ("DESIGN_HOME", unescape(fields.get("DESIGN_HOME", "")))]

    resolver = Resolver(values["--bash"], values["--verify"], repo_root, prefix)
    outcome, section_state, declarations, actions = evaluate(
        stage, document, text, spec_text, has_spec, prefix, resolver)
    pairs.append(("SECTION", section_state))
    if declarations is not None:
        pairs.append(("DECLARATION_COUNT", str(len(declarations))))
        for n, (described, result, label, detail) in enumerate(declarations, 1):
            pairs += [("DECLARATION_%d" % n, described), ("DECLARATION_%d_RESULT" % n, result),
                      ("DECLARATION_%d_RESULT_LABEL" % n, label)]
            if result != "resolves":
                pairs.append(("DECLARATION_%d_DETAIL" % n, detail))
    if actions:
        pairs.append(("ACTION_COUNT", str(len(actions))))
        pairs += [("ACTION", action) for action in actions]
    return finish(outcome, pairs)


def main(argv):
    try:
        output, status = run(argv, sys.stdin.buffer)
    except UsageError as exc:
        sys.stderr.write("design-reference-check: %s\n%s\n" % (exc, USAGE))
        return 2
    sys.stdout.buffer.write(output.encode("utf-8", "replace"))
    sys.stdout.buffer.flush()
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
