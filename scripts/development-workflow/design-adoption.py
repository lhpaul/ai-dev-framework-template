#!/usr/bin/env python3
"""design-adoption.py - adopt the HTML Mockup Framework in a repository (#2214).

Spec and plan: docs/specs/developments/20261217111849_2214-mockup-framework-adoption/
Called by design-adoption.sh, which documents the command line and exit codes.

The module never edits a project's screens, manifests, tokens or READMEs. Only
`apply` writes in the repository, and only the `design` block, the two viewer
files or the starter tree, after checking the approval token of `compare`.
"BR", "row" and "D" labels in comments are the spec's; "P" labels the plan's.
Standard library only; Python 3.9+.
"""

import hashlib
import importlib.util
import json
import os
import pathlib
import posixpath
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import unicodedata

CONFIG = ".ai-dev-workflow.yaml"
MANIFEST = "mockup-manifest.js"
SCRIPTS = "scripts/development-workflow"
REFERENCE = "docs/workflow/development-workflow/mockup-framework.md"
TEMPLATE_REPO = "lhpaul/ai-dev-framework-template"
SCAFFOLD = "template/design-scaffold/design"
SHARED = "mockups/shared"
VIEWER = (SHARED + "/viewer.js", SHARED + "/viewer.css")
EXAMPLE = "mockups/example-app"
# The scaffold's tracked files (P10); setup's snippets list the same eight.
STARTER = ("README.md", "tokens.json", "mockups/README.md") + VIEWER + (
    EXAMPLE + "/index.html", EXAMPLE + "/" + MANIFEST, EXAMPLE + "/exports/overview.svg")
READMES = ("README.md", "mockups/README.md")
MARK_START = "<!-- TEMPLATE-OWNED-START -->"
MARK_END = "<!-- TEMPLATE-OWNED-END -->"
FETCH_TIMEOUT = 120
CHECK_TIMEOUT = 60

HOMES = {"knowledge": "Knowledge repository", "product": "Product repository"}
KINDS = {"design-intent": "Design intent", "reproduction": "Reproduction"}
TYPES = {"monorepo_apps": "Monorepo apps", "single_app": "Single app",
         "knowledge_repo": "Knowledge repo", "unknown": "Not confirmed"}
OUTCOMES = {
    "not_offered": "Not offered",
    "framework_not_available": "Not run (framework not available)",
    "config_unreadable": "Not run (configuration unreadable)",
    "block_invalid": "Not run (design block invalid)",
    "not_completed": "Not completed",
    "pending_differences": "Pending differences",
    "already_adopted": "Already adopted",
    "adopted": "Adopted",
}
VIEWER_STATES = {
    "not_available": "Not available", "missing": "Missing", "current": "Current",
    "earlier": "Earlier version", "own": "Project's own",
}
VIEWER_RESULTS = {
    "installed": "Installed",
    "updated": "Updated",
    "unchanged_current": "Already current",
    "unchanged_own": "Project's own, not changed",
    "refused": "Not changed (refused)",
    "restored": "Not changed (restored)",
    "not_available": "Not available",
}

# P7: titles and corrections of the manifest contract's rules (#2206).
CONTRACT = {
    "BR1": ("File form", "turn the file into the single data assignment of the manifest "
            "contract, keeping its valid screen and state ids"),
    "BR2": ("Top-level fields", "add or correct the field"),
    "BR3": ("Screen fields", "add or correct the field"),
    "BR4": ("State fields", "correct the state; one initial state per screen"),
    "BR5": ("Screen field on a state", "remove the field from the state"),
    "BR6": ("Ids", "rename the id as a slug and update what cites it"),
    "BR7": ("Navigation", "point the entry to an existing screen"),
    "BR8": ("Viewports", "correct the viewport"),
    "BR10": ("Token mirroring", "give the property the token's value in `:root`"),
    "BR11": ("Page and token files", "when the manifest is outside the mockups folder, move "
             "its mockup there first; then restore or repair any file still named"),
    "BR19": ("Value types", "use the expected type"),
}
OTHER_CONTRACT = ("Other contract rule", "change the place as its expected text says")

# Differences that belong to no manifest: title, correction, expected (P7).
PENDING_RULES = {
    "root": ("Design root", "make the design root a real folder of this repository, or "
             "correct `root` in the `design` block",
             "a readable folder inside this repository"),
    "root_submodule": ("Design root in another repository", "a design tree in another "
                       "repository is not supported yet; keep the tree in this repository, or "
                       "adopt the framework in the repository that holds it",
                       "a folder that belongs to this repository"),
    "mockups": ("Mockups folder", "replace it with a real folder of this repository; nothing "
                "under it was compared", "a real folder"),
    "pages": ("Pages without a manifest", "add a manifest to the folder, or say it is not a "
              "mockup", "a manifest in the folder or in one above it within the design root"),
    "linked_pages_folder": ("Linked folders", "keep these mockups in a real folder under the "
                            "mockups folder, with a manifest, or say it is not a mockup",
                            "a real folder"),
    "linked_folder": ("Linked folders in the mockups folder", "replace the link with a real "
                      "folder", "a real folder"),
    "submodule": ("Git submodules", "take the submodule out of the design root; a design tree "
                  "in another repository is not supported yet",
                  "a folder that belongs to this repository"),
    "unreadable": ("Folders that cannot be read", "give read access to the folder",
                   "a readable folder"),
    "linked_page": ("Linked pages in the mockups folder", "replace the link with the page "
                    "itself", "a regular file"),
    "link_out": ("Links out of the design root in the mockups folder", "replace the link with "
                 "the file itself, or remove it", "a file inside the design root"),
}
LAYOUT_RULES = {
    "missing_file": ("Missing file", "copy it from the template's scaffold", "a regular file"),
    "missing_folder": ("Missing folder", "create it as in the template's scaffold", "a folder"),
    "framework": ("Framework section", "copy the section between the `TEMPLATE-OWNED` markers "
                  "from the template's scaffold", "the template's Framework section, unchanged"),
    "placement": ("Mockup placement", "move the mockup to the place of the repository type, or "
                  "confirm another type", "the place the repository type gives"),
    "mixed": ("Mixed layouts", "keep one layout", "one repository-type layout"),
    "layout_link": ("Links out of the design root", "replace the link with the file itself, or "
                    "remove it", "a file inside the design root"),
}


class UsageError(Exception):
    """A caller error: exit 2, stderr only."""


class CannotRun(Exception):
    """A check that could not run: row 7, exit 2."""


class Changed(Exception):
    """Something changed since the approval (BR15): row 7, nothing written."""


class WriteFailed(Exception):
    """A write failed: row 7 after restoring."""


class NotConforming(Exception):
    """The starter tree or the opt-in did not check out (BR14): row 7 after restoring."""


class Stopped(Exception):
    """A stop signal arrived: row 7 after restoring (BR21)."""


# ── Output ──────────────────────────────────────────────────────────────────


def escape(text):
    out = []
    for char in text:
        code = ord(char)
        if char == "\\":
            out.append("\\\\")
        elif char in "\r\n\t":
            out.append({"\r": "\\r", "\n": "\\n", "\t": "\\t"}[char])
        elif code < 32 or code == 127:
            out.append("\\x%02x" % code)
        elif 128 <= code <= 159:
            out.append("\\u%04x" % code)
        else:
            out.append(char)
    return "".join(out)


ESCAPES = re.compile(r"\\(\\|r|n|t|x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4})")


def unescape(text):
    def one(match):
        code = match.group(1)
        if code[0] in "xu":
            return chr(int(code[1:], 16))
        return {"\\": "\\", "r": "\r", "n": "\n", "t": "\t"}[code]
    return ESCAPES.sub(one, text)


def write_out(text):
    sys.stdout.buffer.write(text.encode("utf-8", "replace"))
    sys.stdout.buffer.flush()


def emit(pairs, report=None):
    text = "".join("%s=%s\n" % (key, escape(str(value))) for key, value in pairs)
    if report is not None:
        text += "REPORT_BEGIN\n" + report + "REPORT_END\n"
    write_out(text)


def code_span(text):
    """Text as a Markdown code span, whatever backticks it holds."""
    text = escape(text)
    longest = max([len(run) for run in re.findall(r"`+", text)] or [0])
    fence = "`" * (longest + 1)
    pad = " " if text[:1] in "` " or text[-1:] in "` " else ""
    return fence + pad + text + pad + fence


def yes_no(value):
    return "true" if value else "false"


# ── Processes ───────────────────────────────────────────────────────────────

STOP = {"requested": False}


def request_stop(_signum, _frame):
    STOP["requested"] = True


def check_stop():
    if STOP["requested"]:
        raise Stopped("the run was stopped")


def child_env():
    env = dict(os.environ)
    for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_PREFIX",
                 "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_NAMESPACE",
                 "BASH_ENV", "AI_DEV_WORKFLOW_CONFIG_FILE",
                 "WORKFLOW_LOCAL_REVIEW_OVERRIDE_ROOT"):
        env.pop(name, None)
    env["GIT_OPTIONAL_LOCKS"] = "0"
    env["GIT_LITERAL_PATHSPECS"] = "1"
    env["GIT_TERMINAL_PROMPT"] = "0"
    env["GCM_INTERACTIVE"] = "never"
    env["GIT_ASKPASS"] = env["SSH_ASKPASS"] = "false"
    return env


def kill_group(process):
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except OSError:
        pass
    process.communicate()


def run(command, what, timeout=CHECK_TIMEOUT, data=None, cwd=None):
    """(exit code, stdout bytes). A stop signal or a time-out kills the whole group."""
    try:
        process = subprocess.Popen(
            command, cwd=cwd, env=child_env(),
            start_new_session=True,  # no terminal either, so nothing can ask for input
            stdin=subprocess.DEVNULL if data is None else subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError:
        raise CannotRun("%s could not start" % what) from None
    deadline = time.monotonic() + timeout
    while True:
        try:
            out, _ = process.communicate(data, timeout=0.2)
            return process.returncode, out
        except subprocess.TimeoutExpired:
            data = None
        if STOP["requested"]:
            kill_group(process)
            raise Stopped("the run was stopped")
        if time.monotonic() > deadline:
            kill_group(process)
            raise CannotRun("%s did not finish in %d seconds" % (what, timeout))


def git(repo, *args, **options):
    command = ["git", "-c", "core.fsmonitor=false", "-C", repo] + list(args)
    return run(command, "git " + args[0], **options)


# ── Paths ───────────────────────────────────────────────────────────────────


def path_kind(path):
    """absent, dir, file, link, other or denied; a link is never followed."""
    try:
        mode = os.lstat(path).st_mode
    except (FileNotFoundError, NotADirectoryError):
        return "absent"
    except (OSError, ValueError):
        return "denied"
    if stat.S_ISLNK(mode):
        return "link"
    if stat.S_ISDIR(mode):
        return "dir"
    return "file" if stat.S_ISREG(mode) else "other"


KIND_TEXT = {"absent": "nothing", "dir": "a folder", "file": "a file", "link": "a symbolic link",
             "other": "a path that is not a regular file or folder",
             "denied": "a path that cannot be read"}


def inside(path, folder):
    return path == folder or path.startswith(folder.rstrip(os.sep) + os.sep)


def join(*parts):
    """A repository-relative path; "." parts (the repository root) disappear."""
    return posixpath.normpath(posixpath.join(*parts))


def read_file(path):
    """Bytes of a regular file (links followed), or None. Never blocks on a FIFO."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
    except (OSError, ValueError):
        return None
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return None
        with os.fdopen(os.dup(fd), "rb") as handle:
            return handle.read()
    except OSError:
        return None
    finally:
        os.close(fd)


def composed(name):
    return unicodedata.normalize("NFC", name)


def folded(name):
    """The same text for names that some file systems take as one."""
    return composed(composed(name).casefold())


class Repo:
    """The repository, its submodule records (P5) and what Git does not watch."""

    def __init__(self, path):
        self.path = os.path.abspath(path)
        self.real = os.path.realpath(path)
        code, out = git(self.path, "rev-parse", "--show-toplevel")
        top = os.fsdecode(out[:-1]) if code == 0 else ""
        if not top or os.path.realpath(top) != self.real:
            raise UsageError("--repo-root is not the top folder of a Git repository")
        self.load_index()

    def load_index(self):
        code, out = git(self.path, "ls-files", "-s", "-v", "-z")
        if code != 0:
            raise CannotRun("the Git index could not be read")
        self.gitlinks = []
        self.unwatched = set()  # skip-worktree or assume-unchanged: git status is silent
        self.left_out = []      # tracked files a sparse checkout keeps off the disk
        self.tracked = {}       # folded path: spellings in the index, folders included
        folders = set()
        for entry in out.split(b"\0"):
            meta, _, name = entry.partition(b"\t")
            tag, _, meta = meta.partition(b" ")
            path = os.fsdecode(name)
            above = path
            while above and above not in folders:
                folders.add(above)
                self.tracked.setdefault(folded(above), set()).add(above)
                above = posixpath.dirname(above)
            if meta.startswith(b"160000 "):
                self.gitlinks.append(path)
            elif tag in (b"S", b"s") or tag.islower():
                self.unwatched.add(path)
                if tag in (b"S", b"s") and not os.path.lexists(self.abs(path)):
                    self.left_out.append(path)
        self.link_ids = set()
        for link in self.gitlinks:
            try:
                info = os.lstat(self.abs(link))
            except OSError:
                continue
            if stat.S_ISDIR(info.st_mode):
                self.link_ids.add((info.st_dev, info.st_ino))

    def abs(self, relative):
        return os.path.normpath(os.path.join(self.path, relative))

    def other_spelling(self, relative):
        """Why this path is not spelled as in Git or on disk, or "".

        A case-insensitive file system takes both spellings as one path, but Git
        and other systems do not. The index also knows files that are not on disk.
        """
        parts = [] if relative == "." else relative.split("/")
        folder = self.path
        for index, part in enumerate(parts):
            name = "/".join(parts[:index + 1])
            spellings = self.tracked.get(folded(name), ())
            if spellings and name not in spellings:
                return "%s, which Git tracks as %s: use exactly that spelling" % (
                    name, sorted(spellings)[0])
            if folder and os.path.lexists(os.path.join(folder, part)):
                try:
                    names = os.listdir(folder)
                except OSError:
                    names = [part]
                # macOS can store a name decomposed; Git records it composed.
                if part not in names and part not in map(composed, names):
                    actual = [entry for entry in names if folded(entry) == folded(part)]
                    return "%s, whose name on disk is %s: use exactly that spelling" % (
                        name, actual[0] if actual else "another one")
                folder = os.path.join(folder, part)
            else:
                folder = ""
        return ""

    def _under_submodule(self, path, top):
        if not inside(path, top):
            return False
        current = top
        for part in os.path.relpath(path, top).split(os.sep):
            if part == ".":
                continue
            current = os.path.join(current, part)
            if os.path.relpath(current, top) in self.gitlinks:
                return True
            try:
                info = os.lstat(current)
            except (OSError, ValueError):
                continue
            if (info.st_dev, info.st_ino) in self.link_ids:
                return True
            if stat.S_ISDIR(info.st_mode) and os.path.lexists(os.path.join(current, ".git")):
                return True
        return False

    def in_submodule(self, path):
        """The path, or what it resolves to, is a Git submodule or inside one."""
        return (self._under_submodule(path, self.path)
                or self._under_submodule(os.path.realpath(path), self.real))


# ── Design root (P5) ────────────────────────────────────────────────────────


class Root:
    """A design root and what stands there: accepted, submodule or a named problem."""

    def __init__(self, repo, relative):
        self.repo = repo
        self.rel = relative
        self.abs = repo.abs(relative)
        self.real = os.path.realpath(self.abs)
        self.is_repo = self.real == repo.real
        self.submodule = False
        self.exists = False
        self.problem = ""       # a pending difference in an adopted repository
        self.unacceptable = ""  # also asked again for a new answer
        self._refuse_left_out()
        self._classify()
        self.empty = self._empty()

    def at(self, relative):
        return os.path.join(self.abs, relative)

    def shown(self, relative):
        return join(self.rel, relative)

    def _refuse_left_out(self):
        """Files that a sparse checkout leaves out look absent, but they are the team's."""
        roots = [self.rel]
        if inside(self.real, self.repo.real):
            roots.append(os.path.relpath(self.real, self.repo.real))
        # Another spelling is rejected by _classify, which names the right one.
        roots = [root for root in roots
                 if self.repo.left_out and not self.repo.other_spelling(root)]
        for path in self.repo.left_out:
            for root in roots:
                tops = [root] if root != "." else ["README.md", "tokens.json", "mockups"]
                if any(inside(folded(path), folded(top)) or inside(folded(top), folded(path))
                       for top in tops):
                    raise CannotRun("%s is tracked but not in the working copy (sparse "
                                    "checkout); check out the whole design root, then run again"
                                    % path)

    def _classify(self):
        if self.repo.in_submodule(self.abs):
            self.submodule = True
            self.unacceptable = self.problem = "a Git submodule, or a path inside one"
            return
        spelling = self.repo.other_spelling(self.rel)
        if spelling:
            self.linked = ""
            self.unacceptable = self.problem = spelling
            return
        linked = ""
        current = self.repo.path
        parts = [] if self.rel == "." else self.rel.split("/")
        for index, part in enumerate(parts):
            current = os.path.join(current, part)
            name = "/".join(parts[:index + 1])
            kind = path_kind(current)
            if kind == "link":
                linked = linked or name
                if not os.path.exists(current):
                    self.problem = "%s, which is a broken symbolic link" % name
                    break
                kind = "dir" if os.path.isdir(current) else "file"
            if kind == "absent":
                break
            if kind == "denied":
                self.problem = "%s, which cannot be read" % name
                break
            if kind != "dir":
                self.problem = "%s, which is not a folder" % name
                break
        else:
            self.exists = True
        if not inside(self.real, self.repo.real):
            self.problem = "a path that resolves outside the repository"
        self.unacceptable = self.problem
        if not self.problem and not self.exists and linked:
            self.unacceptable = "%s, which is a symbolic link, with nothing at the path" % linked
        self.linked = linked

    def _empty(self):
        """Spec, Terms: nothing there, or a real folder with no file, link or submodule."""
        if self.problem or self.is_repo or self.linked:
            return False
        if any(inside(link, self.rel) for link in self.repo.gitlinks):
            return False
        stack = [self.abs] if self.exists else []
        while stack:
            folder = stack.pop()
            try:
                names = os.listdir(folder)
            except OSError:
                return False
            for name in names:
                path = os.path.join(folder, name)
                if path_kind(path) != "dir":
                    return False
                stack.append(path)
        return True


def root_answer(text):
    """(normalized relative path, "") or (None, reason): setup's text rules (P5)."""
    if not text.strip():
        return None, "the answer is empty"
    if any(ord(char) < 32 or ord(char) == 127 for char in text):
        return None, "the answer has a control character"
    try:
        text.encode("utf-8")
    except UnicodeEncodeError:
        return None, "the answer is not valid text"
    slashed = text.replace("\\", "/")
    if slashed.startswith("/") or re.match(r"[A-Za-z]:", text):
        return None, "the path is absolute"
    if ".." in slashed.split("/"):
        return None, "the path has a .. segment"
    path = posixpath.normpath(slashed)
    if ".git" in path.lower().split("/"):
        return None, "the path is inside Git's own folder"
    return path, ""


# ── The existing checks (P2: called, never changed) ─────────────────────────

FACTS = r"""
lib="$1/scripts/development-workflow/workflow-lib.sh"; cfg="$1/.ai-dev-workflow.yaml"
source "$lib" >/dev/null 2>&1
set +eu
if ! type workflow_design_opt_in >/dev/null 2>&1; then echo LIB=no; exit 0; fi
echo LIB=yes
if [ "$2" = all ]; then
  printf 'IS_TEMPLATE=%s\n' "$(workflow_template_is_template "$cfg")"
  printf 'ORIGIN=%s\n' "$(workflow_github_repo_from_git_url "$(git -C "$1" remote get-url origin)")"
  printf 'VERSION=%s\n' "$(workflow_config_field template last_synced_version "$cfg")"
  printf 'REPOSITORY=%s\n' "$(workflow_config_field template repository "$cfg")"
fi
workflow_design_opt_in "${3:-$1}" || echo OPT_IN_FAILED=yes
"""


def key_values(out):
    values = {}
    for line in out.decode("utf-8", "replace").split("\n"):
        key, sep, value = line.partition("=")
        if sep:
            values.setdefault(key, []).append(unescape(value))
    return values


def first(values, key, default=""):
    return values.get(key, [default])[0]


def read_facts(repo_path, scope="all", config_folder=""):
    code, out = run(["bash", "-c", FACTS, "design-adoption", repo_path, scope, config_folder],
                    "the design opt-in check", cwd=repo_path)
    values = key_values(out)
    if first(values, "LIB") == "yes" and (
            code != 0 or "OPT_IN_FAILED" in values or "DESIGN_OPT_IN" not in values):
        raise CannotRun("the design opt-in check could not run")
    return values


def first_content_line(path):
    raw = read_file(path)
    text = (raw or b"").decode("utf-8-sig", "replace")
    for line in text.split("\n"):
        line = line.strip()
        if line and not line.startswith("#"):
            return line
    return ""


def start_check(repo_path):
    """(outcome code, pairs, facts); the code is "" when no row from 1 to 4 matches (P4)."""
    scripts = os.path.join(repo_path, SCRIPTS)
    have_lib = os.path.isfile(os.path.join(scripts, "workflow-lib.sh"))
    config = os.path.join(repo_path, CONFIG)

    def unreadable(cause, correction):
        return "config_unreadable", [("CAUSE", cause), ("CORRECTION", correction)], {}

    facts = {}
    if have_lib:
        try:
            facts = read_facts(repo_path)
        except CannotRun as exc:
            return unreadable(str(exc), "fix the environment so that the check can run, then "
                              "run again")
    if (first(facts, "IS_TEMPLATE") == "true"
            and first(facts, "ORIGIN").lower() == TEMPLATE_REPO):
        return "not_offered", [("CAUSE", "this is the template repository itself")], facts
    missing = [name for name in (REFERENCE, SCRIPTS + "/mockup-manifest-verify.sh",
                                 SCRIPTS + "/mockup-manifest-verify.py")
               if not os.path.isfile(os.path.join(repo_path, name))]
    if first(facts, "LIB") != "yes":
        missing.append("the design opt-in check (%s/workflow-lib.sh)" % SCRIPTS)
    if missing:
        return "framework_not_available", [("CAUSE", "missing: " + ", ".join(missing))], facts
    state = first(facts, "DESIGN_OPT_IN")
    problems = facts.get("DESIGN_PROBLEM", [])
    unread = [problem for problem in problems if problem.startswith("configuration:")]
    if unread:
        if "could not run" in unread[0]:
            fix = "fix the environment so that the check can run, then run again"
        else:
            fix = "repair %s, then run again" % CONFIG
        return unreadable(unread[0], fix)
    if state == "not_opted_in":
        if os.path.islink(config):
            return unreadable("%s is a symbolic link" % CONFIG,
                              "replace the symbolic link with a file, then run again")
        if first_content_line(config)[:1] in ("{", "["):
            return unreadable("%s is not in block style" % CONFIG,
                              "rewrite it in block style, then run again")
    if state == "invalid":
        return ("block_invalid", [("CAUSE", "the design block is invalid")]
                + [("DESIGN_PROBLEM", problem) for problem in problems], facts)
    if state not in ("opted_in", "not_opted_in"):
        return unreadable("the design opt-in check gave an unexpected answer",
                          "fix the environment so that the check can run, then run again")
    return "", [], facts


def verify_manifest(repo, relative):
    """(kind, [(rule, text)]) from the verify script, the only judge of a manifest."""
    what = "the verify script on %s" % relative
    code, out = run(["bash", repo.abs(SCRIPTS + "/mockup-manifest-verify.sh"), "manifest",
                     repo.abs(relative), "--repo-root", repo.path], what)
    values = key_values(out)
    problems = values.get("PROBLEM", [])
    result = first(values, "MANIFEST_RESULT")
    if (code, result) not in ((0, "conforms"), (1, "does_not_conform")) \
            or first(values, "PROBLEM_COUNT") != str(len(problems)) \
            or bool(problems) != (code == 1):
        raise CannotRun("%s could not run" % what)
    parsed = []
    for problem in problems:
        rule, _, text = problem.partition(" ")
        parsed.append((rule, text))
    return first(values, "MANIFEST_KIND"), parsed


def token_rule_applies(repo, relative):
    """Whether the verify module holds this manifest's page to the token rule (#2408).

    No subcommand prints that answer. A manifest that cannot be read as data is not
    held to the rule; a module that fails is a check that could not run.
    """
    try:
        spec = importlib.util.spec_from_file_location(
            "mockup_manifest_verify", repo.abs(SCRIPTS + "/mockup-manifest-verify.py"))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        manifest, problem = module.read_manifest(repo.abs(relative))
        return problem is None and module.token_rule_applies(manifest)
    except Exception as exc:
        raise CannotRun("the token rule check on %s could not run" % relative) from exc


# ── Template version (P8) ───────────────────────────────────────────────────


def version_key(tag):
    match = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)", tag, re.ASCII)
    return tuple(int(part) for part in match.groups()) if match else None


class Template:
    """The template version of the last sync, read from a private bare repository."""

    def __init__(self, recorded, source, repository):
        self.folder = None
        self.files = {}
        self.cache = {}
        self.key = version_key(recorded)
        self.version = "v%d.%d.%d" % self.key if self.key else ""
        self.reason = ""
        if not self.key:
            self.reason = ("no template version is recorded by the last template sync "
                           "(template.last_synced_version)")
            return
        self.reason = "template version %s could not be read" % self.version
        self.folder = tempfile.mkdtemp(prefix="design-adoption-template.")
        try:
            self._fetch(self._source(source, repository))
        except CannotRun:
            pass
        except BaseException:  # a stop: leave no temporary folder
            self.close()
            raise

    @staticmethod
    def _source(source, repository):
        value = source or repository or TEMPLATE_REPO
        if source and os.path.isdir(source):
            # As a URL: Git cannot read blobs later from a remote named by a plain path.
            return pathlib.Path(os.path.abspath(source)).as_uri()
        if re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", value):
            return "https://github.com/%s.git" % value
        return value

    def _fetch(self, source):
        if git(self.folder, "init", "--bare", "-q")[0] != 0:
            return
        code, _ = git(self.folder, "fetch", "-q", "--depth", "1", "--filter=blob:none", "--",
                      source, "refs/tags/v*:refs/tags/v*", timeout=FETCH_TIMEOUT)
        if code != 0:
            return
        files = self._tree(self.version)
        if files is None:
            return
        self.files = files
        self.reason = ""

    def _tree(self, tag, *paths):
        code, out = git(self.folder, "ls-tree", "-r", "-z", "--full-tree", "refs/tags/" + tag,
                        "--", *(paths or (SCAFFOLD,)))
        if code != 0:
            return None
        files = {}
        for entry in out.split(b"\0"):
            meta, _, path = entry.partition(b"\t")
            fields = meta.split()
            if len(fields) == 3 and fields[0] in (b"100644", b"100755"):
                name = os.fsdecode(path)[len(SCAFFOLD) + 1:]
                files[name] = fields[2].decode("ascii")
        return files

    def read(self, name):
        """Bytes of a scaffold file of the version, or None."""
        if name not in self.files:
            return None
        if name not in self.cache:
            try:
                code, out = git(self.folder, "cat-file", "blob", self.files[name],
                                timeout=FETCH_TIMEOUT)
            except CannotRun:
                code, out = 1, b""
            self.cache[name] = out if code == 0 else None
        return self.cache[name]

    def missing(self, names):
        """Why the version cannot give these files, or ""."""
        if self.reason:
            return self.reason
        for name in names:
            if self.read(name) is None:
                return "%s of template version %s could not be read" % (name, self.version)
        return ""

    def published_earlier(self, contents):
        """The earlier version whose viewer pair has these bytes, or ""."""
        ids = []
        for data in contents:
            code, out = git(self.folder, "hash-object", "--no-filters", "--stdin", data=data)
            if code != 0:
                raise CannotRun("git hash-object could not run")
            ids.append(out.decode("ascii", "replace").strip())
        code, out = git(self.folder, "for-each-ref", "--format=%(refname:strip=2)", "refs/tags/v*")
        if code != 0:
            raise CannotRun("the template's versions could not be listed")
        tags = [tag for tag in out.decode("utf-8", "replace").split("\n")
                if tag.startswith("v") and version_key(tag) and version_key(tag) < self.key]
        for tag in sorted(tags, key=version_key, reverse=True):
            files = self._tree(tag, *(SCAFFOLD + "/" + name for name in VIEWER))
            if files and [files.get(name) for name in VIEWER] == ids:
                return tag
        return ""

    def close(self):
        if self.folder:
            shutil.rmtree(self.folder, ignore_errors=True)
            self.folder = None


# ── Comparison (P6) ─────────────────────────────────────────────────────────


class Comparison:
    def __init__(self, repo, root, repository_type, not_mockup, template):
        self.repo = repo
        self.root = root
        self.type = repository_type
        self.not_mockup = {posixpath.normpath(value) for value in not_mockup if value}
        self.template = template
        self.manifests = {}   # path -> [(rule key, title, correction, detail)]
        self.content_ok = {}  # path -> the verify script and the token file rule found nothing
        self.kinds = []
        self.pending = {}     # rule -> [(path, found)]
        self.layout = {}
        self.questions = []   # (path, "pages" or "linked_folder")
        self.answered = []    # folders the person said are not mockups
        self.placed = []      # manifests of the mockups folder, relative to it
        self.notes = []
        self.files = []
        self.submodules_seen = set()
        self._compare()

    # Recording

    def _add(self, group, rule, path, found):
        group.setdefault(rule, []).append((path, found))

    def _ask(self, rule, path, found, kind):
        if path in self.not_mockup or escape(path) in self.not_mockup:
            self.answered += [path, escape(path)]
            return
        self.questions.append((path, kind))
        self._add(self.pending, rule, path, found)

    @property
    def pending_count(self):
        return (sum(len(entries) for entries in self.manifests.values())
                + sum(len(items) for items in self.pending.values()))

    @property
    def layout_count(self):
        return sum(len(items) for items in self.layout.values())

    @property
    def no_mockups(self):
        return not self.manifests and not self.pending_count  # BR8

    # Walking

    def _compare(self):
        root = self.root
        if root.problem:
            rule = "root_submodule" if root.submodule else "root"
            self._add(self.pending, rule, root.rel, root.problem)
            self.notes.append("Nothing under the design root was compared.")
            return
        if root.exists and not os.access(root.abs, os.R_OK | os.X_OK):
            self._add(self.pending, "root", root.rel, "a folder that cannot be read")
            self.notes.append("Nothing under the design root was compared.")
            return
        self._layout_file("README.md")
        self._layout_file("tokens.json")
        mockups_ok = self._mockups_folder()
        if root.exists and not root.is_repo:
            self._walk("", mockups_ok)
        elif mockups_ok:
            self._walk("mockups", True)
        self._unseen_submodules(mockups_ok)
        self._framework_sections(mockups_ok)
        self._placement()
        if self.no_mockups:
            self.notes.append("There are no mockups yet.")
            self._name_files(mockups_ok)

    def _leads_outside(self, path):
        target = os.path.realpath(path)
        return not inside(target, self.root.real) or self.repo.in_submodule(target)

    def _layout_file(self, name):
        path = self.root.at(name)
        kind = path_kind(path)
        found = ""
        if kind == "link":
            if name == "tokens.json" and self._leads_outside(path):
                found = "a symbolic link that leads outside the design root (content not read)"
            elif not os.path.isfile(path) and not self._leads_outside(path):
                found = "a symbolic link that leads to no file"
        elif kind != "file":
            found = KIND_TEXT[kind]
        if found:
            self._add(self.layout, "missing_file", self.root.shown(name), found)

    def _mockups_folder(self):
        """True when the mockups folder can be compared."""
        path = self.root.at("mockups")
        shown = self.root.shown("mockups")
        kind = path_kind(path)
        if kind != "link" and self.repo.in_submodule(path):
            self._add(self.pending, "mockups", shown, "a Git submodule")
            return False
        if kind == "absent":
            self._add(self.layout, "missing_folder", shown, "nothing")
        elif kind != "dir":
            self._add(self.pending, "mockups", shown, KIND_TEXT[kind])
            return False
        elif not os.access(path, os.R_OK | os.X_OK):
            self._add(self.pending, "mockups", shown, "a folder that cannot be read")
            return False
        self._layout_file("mockups/README.md")
        shared = self.root.at(SHARED)
        if not os.path.isdir(shared) and not self.repo.in_submodule(shared):
            self._add(self.layout, "missing_folder", self.root.shown(SHARED),
                      KIND_TEXT[path_kind(shared)])
        return kind == "dir"

    def _walk(self, start, mockups_ok):
        """Folders below start, never through a link and never into a submodule."""
        stack = [(start, False)]
        while stack:
            folder, covered = stack.pop()
            check_stop()
            in_mockups = inside(folder, "mockups") if folder else False
            shown_folder = self.root.shown(folder)
            try:
                names = sorted(os.listdir(self.root.at(folder)))
                kinds = {name: path_kind(self.root.at(join(folder, name))) for name in names}
            except OSError:
                self._add(self.pending, "unreadable", shown_folder, "a folder that cannot be read")
                continue
            if "denied" in kinds.values():
                self._add(self.pending, "unreadable", shown_folder,
                          "a folder whose entries cannot be read")
                continue
            covered = covered or self._has_manifest(folder, kinds, in_mockups)
            pages, folders = [], []
            for name in names:
                entry = join(folder, name)
                if entry == SHARED or (entry == "mockups" and not mockups_ok):
                    continue
                kind = kinds[name]
                path = self.root.at(entry)
                if kind != "link" and self.repo.in_submodule(path):
                    self.submodules_seen.add(entry)
                    self._add(self.pending, "submodule", self.root.shown(entry), "a Git submodule")
                elif kind == "dir":
                    folders.append(entry)
                elif kind == "link" and os.path.isdir(path):
                    self._linked_folder(entry, in_mockups)
                elif name == MANIFEST:
                    self._manifest(entry, kind, in_mockups)
                elif re.search(r"\.html?\Z", name, re.IGNORECASE):
                    if kind == "link" and in_mockups:
                        self._add(self.pending, "linked_page", self.root.shown(entry),
                                  "a symbolic link (content not read)")
                    else:
                        pages.append(name if kind != "link"
                                     else name + " (a symbolic link, content not read)")
                elif kind == "link":
                    self._linked_file(entry, in_mockups)
            if pages and not covered:
                self._ask("pages", shown_folder, ", ".join(pages) + " and no manifest", "pages")
            stack.extend((entry, covered) for entry in reversed(folders))

    def _has_manifest(self, folder, kinds, in_mockups):
        kind = kinds.get(MANIFEST, "absent")
        if kind == "link":
            path = self.root.at(join(folder, MANIFEST))
            return not os.path.isdir(path) and (in_mockups or not self._leads_outside(path))
        return kind in ("file", "other")

    def _linked_folder(self, entry, in_mockups):
        found = "a symbolic link to a folder (content not read)"
        if in_mockups:
            self._add(self.pending, "linked_folder", self.root.shown(entry), found)
        else:
            self._ask("linked_pages_folder", self.root.shown(entry), found, "linked_folder")

    def _linked_file(self, entry, in_mockups):
        if entry == "tokens.json" or not self._leads_outside(self.root.at(entry)):
            return
        group, rule = (self.pending, "link_out") if in_mockups else (self.layout, "layout_link")
        self._add(group, rule, self.root.shown(entry),
                  "a symbolic link that leads outside the design root (content not read)")

    def _unseen_submodules(self, mockups_ok):
        """Submodules Git records whose folder is not there (P5)."""
        base = os.path.relpath(self.root.real, self.repo.real)
        for link in sorted(self.repo.gitlinks):
            if base != "." and not inside(link, base):
                continue
            entry = os.path.relpath(link, base)
            if entry in self.submodules_seen or inside(entry, SHARED) \
                    or (self.root.is_repo and not inside(entry, "mockups")) \
                    or (inside(entry, "mockups") and (not mockups_ok or entry == "mockups")):
                continue
            self._add(self.pending, "submodule", self.root.shown(entry),
                      "a Git submodule that Git records and that is not downloaded")

    # Manifests

    def _manifest(self, entry, kind, in_mockups):
        shown = self.root.shown(entry)
        if in_mockups:
            self.placed.append(entry[len("mockups/"):])
        if kind == "link":
            if in_mockups:
                self.manifests[shown] = [(
                    "link", "Symbolic link", "replace the link with the manifest itself",
                    "found a symbolic link (content not read); expected a regular file")]
                return
            if self._leads_outside(self.root.at(entry)):
                self._linked_file(entry, in_mockups)
                return
        manifest_kind, problems = verify_manifest(self.repo, shown)
        if manifest_kind in KINDS:
            self.kinds.append(manifest_kind)
        token = self._linked_token(entry) if token_rule_applies(self.repo, shown) else ""
        if token:
            # The token file counts as missing (BR6), so nothing is judged by its values.
            problems = [item for item in problems if item[0] != "BR10"]
            problems.append(("BR11", "manifest: token file %s: found a symbolic link that leads "
                             "outside the design root; expected a readable UTF-8 JSON object file"
                             % token))
        self.content_ok[shown] = not problems
        entries = []
        if not in_mockups:
            entries.append(("outside", "Outside the mockups folder", "move the mockup's folder "
                            "under `%s/`" % self.root.shown("mockups"),
                            "found in %s; expected under %s" % (
                                posixpath.dirname(shown) or ".", self.root.shown("mockups"))))
        for rule, text in problems:
            title, correction = CONTRACT.get(rule, OTHER_CONTRACT)
            if rule not in CONTRACT:
                title = "%s (%s)" % (title, rule)
            entries.append((rule, title, correction, text))
        if entries:
            self.manifests[shown] = entries
        else:
            self.manifests.setdefault(shown, [])

    def _linked_token(self, entry):
        """The token file of this manifest when it is a link out of the design root."""
        parts = entry.split("/")[:-1]
        if "mockups" not in parts:
            return ""
        nearest = len(parts) - 1 - parts[::-1].index("mockups")
        token = "/".join(parts[:nearest] + ["tokens.json"])
        path = self.root.at(token)
        if path_kind(path) == "link" and self._leads_outside(path):
            return self.root.shown(token)
        return ""

    # Layout

    def _framework_sections(self, mockups_ok):
        names = [name for name in READMES if name == "README.md" or mockups_ok]
        wanted = {}
        for name in names:
            reason = self.template.missing([name])
            section = None if reason else framework_section(self.template.read(name))
            if section is None:
                self.notes.append("The Framework sections were not compared: %s." % (
                    reason or "template version %s has none" % self.template.version))
                return
            wanted[name] = section
        for name in names:
            path = self.root.at(name)
            if not os.path.isfile(path) or (path_kind(path) == "link"
                                            and self._leads_outside(path)):
                continue  # reported as missing or as a link
            raw = read_file(path)
            section = framework_section(raw) if raw is not None else None
            if raw is None:
                found = "a file that cannot be read"
            elif section is None:
                found = "no Framework section"
            elif section != wanted[name]:
                found = "a Framework section that differs from template version %s" % (
                    self.template.version)
            else:
                continue
            self._add(self.layout, "framework", self.root.shown(name), found)

    def _placement(self):
        depths = [(name, name.count("/")) for name in self.placed]
        single = [name for name, depth in depths if depth == 0]
        if single and any(depth == 1 for _, depth in depths):
            self._add(self.layout, "mixed", self.root.shown("mockups"),
                      "mockups directly in the folder and in per-app folders")
        if self.type == "unknown":
            self.notes.append("Mockup placement was not compared: the repository type was not "
                              "confirmed.")
            return
        depth_wanted = 0 if self.type == "single_app" else 1
        place = "directly in %s" % self.root.shown("mockups") if depth_wanted == 0 \
            else "in %s/<app>" % self.root.shown("mockups")
        for name, depth in depths:
            if depth != depth_wanted:
                self._add(self.layout, "placement", self.root.shown("mockups/" + name),
                          "a mockup in %s; %s places it %s" % (
                              posixpath.dirname(self.root.shown("mockups/" + name)),
                              TYPES[self.type], place))

    def _name_files(self, mockups_ok):
        start = "mockups" if self.root.is_repo else ""
        if not self.root.exists or (start and not mockups_ok):
            return
        for folder, folders, names in os.walk(self.root.at(start)):
            folders[:] = sorted(name for name in folders
                                if not os.path.islink(os.path.join(folder, name)))
            for name in sorted(names):
                relative = os.path.relpath(os.path.join(folder, name), self.root.abs)
                self.files.append(self.root.shown(relative))


def framework_section(raw):
    """The text between the first pair of marker lines, CRLF read as LF, or None."""
    if raw is None:
        return None
    lines = raw.decode("utf-8", "replace").replace("\r\n", "\n").split("\n")
    marks = [line.strip() for line in lines]
    if MARK_START not in marks:
        return None
    start = marks.index(MARK_START)
    if MARK_END not in marks[start:]:
        return None
    return "\n".join(lines[start + 1:marks.index(MARK_END, start)])


# ── Report (P7) ─────────────────────────────────────────────────────────────


def plural(count, word):
    return "%d %s%s" % (count, word, "" if count == 1 else "s")


def sentence(text):
    return text[:1].upper() + text[1:]


def rule_number(rule):
    match = re.fullmatch(r"BR(\d+)", rule)
    return int(match.group(1)) if match else -1


def report_rules(lines, title, group, rules):
    if not group:
        return
    lines += ["", "## " + title]
    for rule, (heading, correction, expected) in rules.items():
        items = group.get(rule)
        if not items:
            continue
        lines += ["", "### %s — %d" % (heading, len(items)), "",
                  "Correction: %s. Expected: %s." % (correction, expected), ""]
        lines += ["- %s: found %s" % (code_span(path), found if path_safe(found)
                                      else code_span(found)) for path, found in items]


def path_safe(text):
    """Text that Markdown shows as it is."""
    return escape(text) == text and not re.search(r"[`*_<>\[\]\\]", text)


def build_report(comparison):
    total = comparison.pending_count + comparison.layout_count
    lines = ["**%s: %d pending, %d layout**" % (
        plural(total, "difference"), comparison.pending_count, comparison.layout_count)]
    for note in comparison.notes:
        lines += ["", note]
    if comparison.files:
        lines += ["", "Files found in the design root:", ""]
        lines += ["- " + code_span(name) for name in comparison.files]
    failing = {path: entries for path, entries in comparison.manifests.items() if entries}
    if failing:
        lines += ["", "## Pending differences by manifest"]
    for path, entries in failing.items():
        lines += ["", "### %s — %d" % (code_span(path), len(entries)), ""]
        rules = []
        for entry in entries:
            if entry[0] not in rules:
                rules.append(entry[0])
        for rule in sorted(rules, key=rule_number):
            places = [entry for entry in entries if entry[0] == rule]
            lines.append("- **%s** (%d). Correction: %s." % (
                places[0][1], len(places), places[0][2]))
            lines += ["  - " + code_span(entry[3]) for entry in places]
    report_rules(lines, "Pending differences by rule", comparison.pending, PENDING_RULES)
    report_rules(lines, "Layout differences by rule", comparison.layout, LAYOUT_RULES)
    return "\n".join(lines) + "\n"


# ── Viewer state (P9) ───────────────────────────────────────────────────────


def path_block(repo, relative):
    """Why a file at this path cannot be written safely, or "" (Viewer resolution, BR15)."""
    if repo.in_submodule(repo.abs(relative)):
        return "%s is in a Git submodule" % relative
    spelling = repo.other_spelling(relative)
    if spelling:
        return spelling
    parts = relative.split("/")
    for index in range(1, len(parts)):
        name = "/".join(parts[:index])
        kind = path_kind(repo.abs(name))
        if kind == "absent":
            return ""
        if kind != "dir":
            return "%s is %s, not a real folder" % (name, KIND_TEXT[kind])
        if not os.access(repo.abs(name), os.R_OK | os.X_OK):
            return "%s cannot be read" % name
    kind = path_kind(repo.abs(relative))
    if kind not in ("absent", "file"):
        return "%s is %s, not a regular file" % (relative, KIND_TEXT[kind])
    return ""


def link_block(repo, relative):
    """Why writing this file would change another path as well, or ""."""
    try:
        info = os.lstat(repo.abs(relative))
    except OSError:
        return ""
    if stat.S_ISREG(info.st_mode) and info.st_nlink > 1:
        return "%s has another hard link, so a write would change that file too" % relative
    return ""


def viewer_state(repo, root, template):
    """(state, detail) by the rows of the spec's Viewer resolution table."""
    missing = template.missing(VIEWER)
    if missing:
        return "not_available", missing
    names = [root.shown(name) for name in VIEWER]
    for name in names:
        block = path_block(repo, name)
        if block:
            return "own", block
    present = [name for name in names if path_kind(repo.abs(name)) == "file"]
    if not present:
        return "missing", "neither viewer file exists"
    if len(present) == 1:
        return "own", "only %s exists" % present[0]
    contents = [read_file(repo.abs(name)) for name in names]
    if None in contents:
        return "own", "%s cannot be read" % names[contents.index(None)]
    different = [name for name, data, source in zip(names, contents, VIEWER)
                 if data != template.read(source)]
    if not different:
        return "current", "both files are those of template version %s" % template.version
    earlier = template.published_earlier(contents)
    if earlier:
        for name in names:
            block = link_block(repo, name)
            if block:
                return "own", block
        return "earlier", "both files are those of template version %s" % earlier
    return "own", ("%s differ from template version %s and the pair is not that of an earlier "
                   "version" % (" and ".join(different), template.version))


# ── Starter tree (P10) ──────────────────────────────────────────────────────


def keep_framework(raw):
    lines = raw.decode("utf-8").split("\n")
    for index, line in enumerate(lines):
        if MARK_END in line:
            return "\n".join(lines[:index + 1]) + "\n"
    return raw.decode("utf-8")


def starter_files(template, repository_type, home, kind, product, apps):
    """{path below the design root: bytes}, as setup's Step 10.6 writes them."""
    files = {name: template.read(name) for name in STARTER}
    example = "mockups/index.html" if repository_type == "single_app" else EXAMPLE + "/"
    if repository_type == "single_app":
        files = {name.replace(EXAMPLE + "/", "mockups/"): data for name, data in files.items()}
        files["mockups/index.html"] = files["mockups/index.html"].replace(
            b'"../shared/', b'"shared/').replace(b"../../tokens.json", b"../tokens.json")
    design = [
        "", "## Project", "",
        "- Product name: %s" % product,
        "- Repository type: %s" % TYPES[repository_type],
        "- Home: %s" % HOMES[home],
        "- Kind: %s (the default for new mockups)" % KINDS[kind],
    ] + (["- Apps: %s" % apps] if apps else []) + [
        "- Mockups: the example mockup in `%s` is the starting point; replace it" % example,
        "  with the product's screens.",
        "- The values in `tokens.json` are examples; replace them with the product's",
        "  own tokens.",
    ]
    inventory = [
        "", "## Project", "",
        "- Screen inventory: the example mockup in `%s` is the starting" % example,
        "  point to replace. List each app and its screens here, one line per screen.",
    ]
    for name, text in zip(READMES, (design, inventory)):
        files[name] = (keep_framework(files[name]) + "\n".join(text) + "\n").encode("utf-8")
    return files


# ── One run's decisions, shared by compare and apply ────────────────────────


class Plan:
    """What a comparison with these inputs finds and would write."""

    def __init__(self, repo_path, options, facts, template):
        self.options = options
        self.template = template
        self.repo = Repo(repo_path)
        self.adopted = first(facts, "DESIGN_OPT_IN") == "opted_in"
        self.expected = {}
        self._inputs(facts)
        self.comparison = Comparison(self.repo, self.root, self.type, options["not_mockup"],
                                     template)
        self._offer()

    def _inputs(self, facts):
        options = self.options
        if self.adopted:
            for name in ("root", "home", "kind"):
                if options[name] is not None:
                    raise UsageError("--%s comes from the design block in an adopted repository"
                                     % name)
            self.home, self.kind = first(facts, "DESIGN_HOME"), first(facts, "DESIGN_KIND")
            self.block_root = first(facts, "DESIGN_ROOT")
            relative = posixpath.normpath(self.block_root.replace("\\", "/"))
        else:
            if options["root"] is None:
                raise UsageError("--root is required")
            relative, reason = root_answer(options["root"])
            if relative is None:
                raise RejectedRoot("ask_again", reason)
            self.home, self.kind = options["home"], options["kind"]
            self.block_root = "design/" if relative == "design" else relative
        self.root = Root(self.repo, relative)
        if not self.adopted and self.root.unacceptable:
            raise RejectedRoot("other_repository" if self.root.submodule else "ask_again",
                               self.root.unacceptable)
        self.type = options["type"]
        if self.type is None:
            raise UsageError("--type is required")
        if self.type == "unknown" and not self.adopted:
            raise UsageError("--type unknown is only for an adopted repository")
        if self.home == "knowledge":
            if self.type not in ("knowledge_repo", "unknown"):
                raise UsageError("with home Knowledge repository the repository type is "
                                 "Knowledge repo (--type knowledge_repo)")
            self.type = "knowledge_repo"
        elif self.home == "product" and self.type == "knowledge_repo":
            raise UsageError("with home Product repository the repository type is Monorepo apps "
                             "or Single app")
        self.expected = {"DESIGN_ROOT": self.block_root, "DESIGN_HOME": self.home,
                         "DESIGN_KIND": self.kind}
        self.decided = self.home is not None and self.kind is not None

    def _offer(self):
        options = self.options
        self.state, self.detail = "", ""
        self.offer = "none"
        if self.root.empty:
            self.detail = self.template.missing(STARTER)
            result = "not_available" if self.detail else "refused"
            self.offer = "none" if self.detail else "starter_tree"
        elif self.root.problem:
            self.state, self.detail = "own", self.root.problem
            missing = self.template.missing(VIEWER)
            if missing:
                self.state, self.detail = "not_available", missing
            result = {"own": "unchanged_own"}.get(self.state, self.state)
        else:
            self.state, self.detail = viewer_state(self.repo, self.root, self.template)
            self.offer = {"missing": "install_viewer", "earlier": "update_viewer"}.get(
                self.state, "none")
            result = {"missing": "refused", "earlier": "refused", "current": "unchanged_current",
                      "own": "unchanged_own"}.get(self.state, self.state)
        self.result = result
        self.accepted = options["accept_change"]
        self.changes = {}
        if not self.accepted:
            if options["product"] is not None or options["apps"] is not None:
                raise UsageError("--product and --apps are only for an accepted starter tree")
        elif self.offer == "none":
            raise UsageError("there is no viewer change or starter tree to accept")
        elif self.offer == "starter_tree":
            self._starter()
        else:
            self.changes = {self.root.shown(name): self.template.read(name) for name in VIEWER}
        self._writes()

    def _starter(self):
        product, apps = self.options["product"], self.options["apps"] or ""
        if not self.decided or self.type == "unknown":
            raise UsageError("a starter tree needs the home, the kind and the repository type")
        if not product or not product.strip():
            raise UsageError("a starter tree needs --product")
        if self.type == "single_app" and apps:
            raise UsageError("--apps is not used with Single app")
        if self.type != "single_app" and not apps.strip():
            raise UsageError("a starter tree needs --apps for this repository type")
        if any(ord(char) < 32 or ord(char) == 127 for char in product + apps):
            raise UsageError("--product and --apps cannot hold control characters")
        if any(0xD800 <= ord(char) <= 0xDFFF for char in product + apps):
            raise UsageError("--product and --apps must be valid UTF-8 text")
        files = starter_files(self.template, self.type, self.home, self.kind, product, apps)
        self.changes = {self.root.shown(name): data for name, data in files.items()}

    def _writes(self):
        """The files to write (P3): the configuration only when the block can follow."""
        self.block = "existing" if self.adopted else "no"
        if not self.adopted and self.decided:
            if not self.comparison.pending_count:
                self.block = "yes"
            elif self.accepted:
                self.block = "if_resolved"
        self.writes = list(self.changes) if self.decided else []
        if self.block in ("yes", "if_resolved"):
            self.writes.append(CONFIG)

    def uncommitted(self):
        """Which files to write have uncommitted changes, ignored files included (BR15)."""
        if not self.writes:
            return set()
        code, out = git(self.repo.path, "status", "--porcelain", "-z", "--ignored",
                        "--untracked-files=all", "--no-renames", "--", *self.writes)
        if code != 0:
            raise CannotRun("git status could not run")
        changed = [os.fsdecode(entry[3:]) for entry in out.split(b"\0") if entry]
        # Git can name an ignored or untracked folder instead of the file in it.
        return {name for name in self.writes if name in self.repo.unwatched
                or name in changed or (
            os.path.lexists(self.repo.abs(name))
            and any(entry.endswith("/") and name.startswith(entry) for entry in changed))}

    def write_problems(self):
        """{file to write: why it cannot be written}, for the summary and again before writing."""
        problems = {}
        for name in self.writes:
            block = path_block(self.repo, name) or link_block(self.repo, name)
            if block:
                problems[name] = block
        rest = [name for name in self.writes if name not in problems]
        if rest:
            # Tracked files are not named here, whatever .gitignore says.
            # It refuses literal pathspecs; "./" keeps a name from being read as magic.
            code, out = run(["git", "--no-literal-pathspecs", "-C", self.repo.path,
                             "check-ignore", "-z", "--stdin"], "git check-ignore",
                            data=b"".join(b"./" + os.fsencode(name) + b"\0" for name in rest))
            if code not in (0, 1):
                raise CannotRun("git check-ignore could not run")
            for entry in out.split(b"\0"):
                if entry:
                    name = os.fsdecode(entry)[2:]
                    problems[name] = ("Git ignores %s, so it would be missing from the pull "
                                      "request" % name)
        return problems

    def token(self):
        """SHA-256 over what the person approves (P11)."""
        if not self.writes:
            return ""

        def content(relative):
            path = self.repo.abs(relative)
            if path_kind(path) == "link":
                return "link:" + escape(os.readlink(path))
            data = read_file(path)
            return path_kind(path) if data is None else hashlib.sha256(data).hexdigest()

        options = self.options
        watched = [CONFIG] + sorted(self.comparison.manifests) + [
            self.root.shown(name) for name in VIEWER]
        approved = {
            "inputs": [self.root.rel, self.type, self.home, self.kind,
                       sorted(options["not_mockup"]), self.offer, self.accepted,
                       options["product"], options["apps"]],
            "writes": sorted(self.writes),
            "version": self.template.version,
            "source": sorted(self.template.files.items()),
            "content": [(name, content(name)) for name in watched],
        }
        return hashlib.sha256(json.dumps(approved, sort_keys=True).encode("ascii")).hexdigest()


class RejectedRoot(Exception):
    def __init__(self, answer, reason):
        super().__init__(reason)
        self.answer = answer


# ── Writing and restoring (P11) ─────────────────────────────────────────────


class Journal:
    """Every write of one run, so that each can be undone."""

    def __init__(self, repo):
        self.repo = repo
        self.record = tempfile.mkdtemp(prefix="design-adoption-record.")
        # [relative, original bytes or None, new bytes, how many were written, (dev, ino)]
        self.files = []
        self.folders = []  # [relative, (dev, ino)]
        self.left = []
        if inside(os.path.realpath(self.record), repo.real):
            shutil.rmtree(self.record, ignore_errors=True)
            raise CannotRun("the temporary folder is inside the repository")

    def _parent(self, relative, create):
        """A descriptor of the parent folder, opened part by part, never through a link."""
        flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
        fd = os.open(self.repo.path, os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)
        parts = relative.split("/")[:-1]
        try:
            for index, part in enumerate(parts):
                try:
                    child = os.open(part, flags, dir_fd=fd)
                except FileNotFoundError:
                    if not create:
                        raise
                    os.mkdir(part, dir_fd=fd)
                    folder = ["/".join(parts[:index + 1]), None]
                    self.folders.append(folder)
                    child = os.open(part, flags, dir_fd=fd)
                    folder[1] = self._identity(child)
                os.close(fd)
                fd = child
        except OSError:
            os.close(fd)
            raise
        return fd

    @staticmethod
    def _identity(fd):
        info = os.fstat(fd)
        return info.st_dev, info.st_ino

    @staticmethod
    def _read(fd):
        os.lseek(fd, 0, os.SEEK_SET)
        with os.fdopen(os.dup(fd), "rb") as handle:
            return handle.read()

    @staticmethod
    def _replace(fd, data, entry):
        """The content of an open file; `entry` always knows how much of it is there."""
        os.lseek(fd, 0, os.SEEK_SET)
        os.ftruncate(fd, 0)
        while entry[3] < len(data):
            entry[3] += os.write(fd, memoryview(data)[entry[3]:])

    def write(self, relative, data, original):
        """Create the file, or replace its content in place so that it keeps its mode.

        `original` is what the approved comparison read, None for no file. A file
        that holds anything else by now has someone's edit, and is left alone.
        """
        check_stop()
        name = posixpath.basename(relative)
        changed = Changed("%s changed since the approval" % relative)
        try:
            parent = self._parent(relative, True)
            try:
                if original is None:
                    fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW
                                 | os.O_CLOEXEC, 0o666, dir_fd=parent)
                else:
                    copy = os.path.join(self.record, "originals", relative)
                    os.makedirs(os.path.dirname(copy), exist_ok=True)
                    with open(copy, "wb") as handle:
                        handle.write(original)
                    fd = os.open(name, os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK
                                 | os.O_CLOEXEC, dir_fd=parent)
                try:
                    if not stat.S_ISREG(os.fstat(fd).st_mode):
                        raise OSError("not a regular file")
                    if original is not None and self._read(fd) != original:
                        raise changed
                    if os.fstat(fd).st_nlink > 1:
                        raise OSError("it has another hard link")
                    entry = [relative, original, data, 0, self._identity(fd)]
                    self.files.append(entry)
                    self._replace(fd, data, entry)
                finally:
                    os.close(fd)
            finally:
                os.close(parent)
        except FileExistsError:
            raise changed from None
        except OSError as exc:
            raise WriteFailed("%s could not be written (%s)" % (
                relative, exc.strerror or exc)) from None

    def _undo(self, entry):
        """Undo one write, only on the file this run wrote and with what it wrote there."""
        relative, original, data, written, identity = entry
        name = posixpath.basename(relative)
        flags = os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC
        try:
            parent = self._parent(relative, False)
        except FileNotFoundError:
            if original is None:
                return  # someone removed what this run created
            raise
        try:
            if original is not None and read_file(self.repo.abs(relative)) == original:
                return
            try:
                fd = os.open(name, flags | (os.O_RDONLY if original is None else os.O_RDWR),
                             dir_fd=parent)
            except FileNotFoundError:
                if original is None:
                    return
                raise
            try:
                # Someone else's file or edit stays, whatever its bytes are.
                if self._identity(fd) != identity or self._read(fd) != data[:written]:
                    raise OSError("changed by someone else")
                if original is None:
                    os.unlink(name, dir_fd=parent)
                    return
                self._replace(fd, original, [relative, None, original, 0, identity])
                if self._read(fd) != original:
                    raise OSError("not restored")
            finally:
                os.close(fd)
        finally:
            os.close(parent)

    def _remove_folder(self, relative, identity):
        name = posixpath.basename(relative)
        try:
            parent = self._parent(relative, False)
        except FileNotFoundError:
            return
        try:
            info = os.stat(name, dir_fd=parent, follow_symlinks=False)
            if identity and (info.st_dev, info.st_ino) != identity:
                raise OSError("replaced by someone else")
            os.rmdir(name, dir_fd=parent)
        except FileNotFoundError:
            pass
        finally:
            os.close(parent)

    def restore(self, only=None):
        """Undo the writes, newest first; what cannot be undone is kept in `left`."""
        for entry in list(reversed(self.files)):
            if only is not None and entry[0] not in only:
                continue
            self.files.remove(entry)
            try:
                self._undo(entry)
            except OSError:
                self.left.append(entry[0])
        for folder in list(reversed(self.folders)):
            if any(inside(entry[0], folder[0]) for entry in self.files):
                continue
            self.folders.remove(folder)
            try:
                self._remove_folder(*folder)
            except OSError:
                self.left.append(folder[0])

    def close(self):
        if not self.left:
            shutil.rmtree(self.record, ignore_errors=True)


def config_with_block(data, block_root, home, kind):
    """The configuration with the block appended, as setup's Step 10.6 appends it."""
    if data is None:
        data = b"schema_version: 2\n"
    end = b"\r\n" if b"\n" in data and data.count(b"\r\n") == data.count(b"\n") else b"\n"
    if data and not data.endswith(b"\n"):
        data += end
    lines = ["", "# HTML Mockup Framework opt-in, added by adoption in an existing repository.",
             "design:"]
    if block_root != "design/":
        lines.append("  root: " + json.dumps(block_root, ensure_ascii=False))
    lines += ["  home: " + home, "  kind: " + kind]
    return data + b"".join(line.encode("utf-8") + end for line in lines)


def opt_in_mismatch(values, expected):
    """What the opt-in check reports instead of the expected values, or ""."""
    if first(values, "DESIGN_OPT_IN") != "opted_in":
        return "the opt-in check reports %s" % (first(values, "DESIGN_OPT_IN_LABEL") or "nothing")
    for key, value in expected.items():
        if first(values, key) != value:
            return "the opt-in check reports another %s" % key[len("DESIGN_"):].lower()
    return ""


class Apply:
    """Steps 2 to 8 of P11 after the start checks."""

    def __init__(self, repo_path, options, facts, template):
        self.repo_path = repo_path
        self.options = options
        self.facts = facts
        self.template = template
        self.plan = None
        self.journal = None
        self.comparison = None
        self.before = {}  # content of each file to write, as the approval saw it
        self.exit_pairs = []
        self.result = "restored" if options["accept_change"] else ""
        self.code = ""
        self.cause = ""

    def run(self):
        exit_code = 1
        try:
            self._approved_plan()
            self._write_and_check()
            check_stop()
            exit_code = 1 if self.code == "pending_differences" else 0
        except (UsageError, RejectedRoot) as exc:
            if self.options["approved"] is None:
                raise
            self._fail("something changed since the approval: %s" % exc)
        except (Changed, WriteFailed, NotConforming, Stopped) as exc:
            self._fail(str(exc))
        except CannotRun as exc:
            self._fail("a check could not run: %s" % exc)
            exit_code = 2
        except Exception as exc:  # never leave half a write behind
            self._fail("an unexpected %s stopped the run" % type(exc).__name__)
            exit_code = 2
        self._print()
        return exit_code

    def _fail(self, cause):
        self.code, self.cause = "not_completed", cause
        if self.options["accept_change"]:
            self.result = "restored"
        if self.journal:
            for number in STOP_SIGNALS:
                signal.signal(number, signal.SIG_IGN)
            self.journal.restore()

    def _approved_plan(self):
        """Step 2: nothing changed since the approval."""
        self.plan = plan = Plan(self.repo_path, self.options, self.facts, self.template)
        self.comparison = plan.comparison
        if not plan.decided:
            raise UsageError("apply needs --home and --kind")
        if not self.options["accept_change"]:
            self.result = plan.result
        # Read before the token check, so that a match vouches for these bytes.
        for name in plan.writes:
            path = plan.repo.abs(name)
            self.before[name] = read_file(path)
            if self.before[name] is None and path_kind(path) == "file":
                raise WriteFailed("%s could not be read" % name)
        approved = self.options["approved"]
        if approved is None and plan.writes:
            raise UsageError("apply needs --approved with the token of the last comparison")
        if approved is not None and approved != plan.token():
            raise Changed("the configuration, a manifest, a viewer file or what would be written "
                          "changed since the approval")
        changed = plan.uncommitted()
        unwatched = sorted(changed & plan.repo.unwatched)
        if unwatched:
            raise Changed("Git is told not to report changes in %s (skip-worktree or "
                          "assume-unchanged)" % ", ".join(unwatched))
        if changed:
            raise Changed("uncommitted changes in %s" % ", ".join(sorted(changed)))
        problems = plan.write_problems()
        if problems:
            raise Changed("; ".join(problems[name] for name in plan.writes if name in problems))

    def _compare(self):
        plan = self.plan
        plan.repo.load_index()
        root = Root(plan.repo, plan.root.rel)
        self.comparison = Comparison(plan.repo, root, plan.type, self.options["not_mockup"],
                                     self.template)

    def _write_and_check(self):
        plan = self.plan
        if plan.writes:
            self.journal = Journal(plan.repo)
        starter = plan.accepted and plan.offer == "starter_tree"
        if plan.accepted:
            for name, data in plan.changes.items():
                self.journal.write(name, data, self.before[name])
            self.result = "updated" if plan.offer == "update_viewer" else "installed"
            if not starter:
                self._keep_conforming()
            self._compare()
            if starter and self.comparison.pending_count:
                raise NotConforming("the copied starter tree does not conform")
        wrote_block = False
        if plan.block in ("yes", "if_resolved") and not self.comparison.pending_count:
            self._write_block()
            wrote_block = True
        tree = "conforms"
        if plan.adopted or wrote_block:
            tree = self._exit_check()
            if starter and tree != "conforms":
                raise NotConforming("the copied starter tree does not conform")
            if tree == "does_not_conform" and wrote_block:
                self.journal.restore(only=(CONFIG,))
                if self.journal.left:
                    raise WriteFailed("%s could not be restored" % CONFIG)
        if self.comparison.pending_count or tree == "does_not_conform":
            self.code = "pending_differences"
        else:
            self.code = "already_adopted" if plan.adopted else "adopted"

    def _keep_conforming(self):
        """BR18: a viewer that breaks a conforming manifest is taken back."""
        for name, conformed in self.plan.comparison.content_ok.items():
            if conformed and verify_manifest(self.plan.repo, name)[1]:
                self.journal.restore()
                if self.journal.left:
                    raise WriteFailed("the previous viewer could not be restored")
                self.result = "restored"
                self.cause = ("%s conformed before the viewer change and not after it, so the "
                              "previous viewer state was restored" % name)
                return

    def _write_block(self):
        plan = self.plan
        data = config_with_block(self.before[CONFIG], plan.block_root, plan.home,
                                 plan.kind)
        folder = os.path.join(self.journal.record, "configuration")
        os.mkdir(folder)
        with open(os.path.join(folder, CONFIG), "wb") as handle:
            handle.write(data)
        mismatch = opt_in_mismatch(read_facts(plan.repo.path, "opt-in", folder), plan.expected)
        if mismatch:
            raise NotConforming("on a copy of the new configuration, " + mismatch)
        self.journal.write(CONFIG, data, self.before[CONFIG])

    def _exit_check(self):
        """Step 7 (BR13): both answers, printed whatever they are."""
        plan = self.plan
        values = read_facts(plan.repo.path, "opt-in")
        self.exit_pairs = [("OPT_IN_CHECK", first(values, "DESIGN_OPT_IN")),
                           ("OPT_IN_CHECK_LABEL", first(values, "DESIGN_OPT_IN_LABEL"))]
        self.exit_pairs += [(key, first(values, key)) for key in (
            "DESIGN_ROOT", "DESIGN_HOME_LABEL", "DESIGN_KIND_LABEL") if key in values]
        mismatch = opt_in_mismatch(values, plan.expected)
        if mismatch:
            raise NotConforming(mismatch)
        limit = CHECK_TIMEOUT * max(1, len(self.comparison.manifests))
        code, out = run(["bash", plan.repo.abs(SCRIPTS + "/mockup-manifest-verify.sh"), "tree",
                         "--repo-root", plan.repo.path], "the tree check", timeout=limit)
        values = key_values(out)
        tree = first(values, "TREE_RESULT")
        if (code, tree) not in ((0, "conforms"), (0, "no_mockups_found"),
                                (1, "does_not_conform")):
            raise CannotRun("the tree check could not run")
        self.exit_pairs += [("TREE_CHECK", tree),
                            ("TREE_CHECK_LABEL", first(values, "TREE_RESULT_LABEL"))]
        for key, found in values.items():
            if key == "UNREADABLE_FOLDER" or re.fullmatch(r"MANIFEST_\d+_PROBLEM", key):
                name = first(values, key[:-len("PROBLEM")] + "PATH") + ": " \
                    if key != "UNREADABLE_FOLDER" else "cannot be read: "
                self.exit_pairs += [("TREE_PROBLEM", name + text) for text in found]
        return tree

    def _print(self):
        pairs = [("ADOPTION_OUTCOME", self.code), ("ADOPTION_LABEL", OUTCOMES[self.code])]
        if self.cause:
            pairs.append(("CAUSE", self.cause))
        if self.result:
            pairs += [("VIEWER_RESULT", self.result),
                      ("VIEWER_RESULT_LABEL", VIEWER_RESULTS[self.result])]
        pairs.append(("TEMPLATE_VERSION", self.template.version or "none"))
        pairs += self.exit_pairs
        if self.journal:
            pairs += [("CHANGED_FILE", entry[0]) for entry in self.journal.files]
            pairs += [("LEFT_IN_PLACE", name) for name in self.journal.left]
            if self.journal.left:
                pairs.append(("ORIGINALS_KEPT_IN", self.journal.record))
            self.journal.close()
        report = None
        if self.comparison:
            pairs += [("PENDING_COUNT", self.comparison.pending_count),
                      ("LAYOUT_COUNT", self.comparison.layout_count)]
            report = build_report(self.comparison)
        emit(pairs, report)


# ── Subcommands ─────────────────────────────────────────────────────────────


def cmd_start(repo_path, _options):
    code, pairs, facts = start_check(repo_path)
    if code:
        emit([("ADOPTION_START", code), ("ADOPTION_LABEL", OUTCOMES[code])] + pairs)
        return 1
    if first(facts, "DESIGN_OPT_IN") == "opted_in":
        emit([("ADOPTION_START", "adopted")] + [(key, first(facts, key)) for key in (
            "DESIGN_ROOT", "DESIGN_HOME", "DESIGN_HOME_LABEL", "DESIGN_KIND",
            "DESIGN_KIND_LABEL")])
    else:
        emit([("ADOPTION_START", "awaiting_answers")])
    return 0


def cmd_check_root(repo_path, options):
    if options["root"] is None:
        raise UsageError("--root is required")
    relative, reason = root_answer(options["root"])
    if relative is None:
        raise RejectedRoot("ask_again", reason)
    root = Root(Repo(repo_path), relative)
    if root.unacceptable:
        raise RejectedRoot("other_repository" if root.submodule else "ask_again",
                           root.unacceptable)
    emit([("ROOT_CHECK", "accepted"), ("ROOT_PATH", root.rel), ("EMPTY", yes_no(root.empty))])
    return 0


def cmd_compare(repo_path, options):
    if options["approved"] is not None:
        raise UsageError("--approved is only for apply")
    code, pairs, facts = start_check(repo_path)
    if code:
        emit([("ADOPTION_OUTCOME", code), ("ADOPTION_LABEL", OUTCOMES[code])] + pairs)
        return 1
    template = Template(first(facts, "VERSION"), options["template_source"],
                        first(facts, "REPOSITORY"))
    try:
        plan = Plan(repo_path, options, facts, template)
        comparison = plan.comparison
        uncommitted = plan.uncommitted()
        problems = plan.write_problems()
        token = plan.token()
        pairs = [
            ("DESIGN_ROOT", plan.root.rel), ("EMPTY", yes_no(plan.root.empty)),
            ("REPOSITORY_TYPE_LABEL", TYPES[plan.type]),
            ("PENDING_COUNT", comparison.pending_count),
            ("LAYOUT_COUNT", comparison.layout_count),
            ("NO_MOCKUPS", yes_no(comparison.no_mockups)),
            ("MANIFEST_KINDS", ", ".join("%s (%d)" % (label, comparison.kinds.count(kind))
                                         for kind, label in KINDS.items()
                                         if kind in comparison.kinds) or "none"),
            ("QUESTION_COUNT", len(comparison.questions)),
        ]
        for number, (path, kind) in enumerate(comparison.questions, 1):
            pairs += [("QUESTION_%d_FOLDER" % number, path), ("QUESTION_%d_KIND" % number, kind)]
        pairs += [("NOT_MOCKUP_UNUSED", path) for path in sorted(comparison.not_mockup)
                  if path not in comparison.answered]
        pairs.append(("TEMPLATE_VERSION", template.version or "none"))
        if plan.state:
            pairs += [("VIEWER_STATE", plan.state),
                      ("VIEWER_STATE_LABEL", VIEWER_STATES[plan.state])]
        if plan.detail:
            pairs.append(("VIEWER_DETAIL", plan.detail))
        pairs += [("CHANGE_OFFER", plan.offer), ("VIEWER_RESULT", plan.result),
                  ("VIEWER_RESULT_LABEL", VIEWER_RESULTS[plan.result])]
        if plan.decided:
            pairs += [("BLOCK_WRITE", plan.block), ("WRITE_COUNT", len(plan.writes))]
            for number, name in enumerate(plan.writes, 1):
                pairs += [("WRITE_%d_FILE" % number, name),
                          ("WRITE_%d_UNCOMMITTED" % number, yes_no(name in uncommitted))]
                if name in problems:
                    pairs.append(("WRITE_%d_PROBLEM" % number, problems[name]))
            if token:
                pairs.append(("APPROVAL_TOKEN", token))
        exit_code = 0
        if plan.decided and not plan.adopted and not plan.writes:
            pairs += [("ADOPTION_OUTCOME", "pending_differences"),
                      ("ADOPTION_LABEL", OUTCOMES["pending_differences"])]
            exit_code = 1
        emit(pairs, build_report(comparison))
        return exit_code
    finally:
        template.close()


def cmd_apply(repo_path, options):
    code, pairs, facts = start_check(repo_path)
    if code:
        emit([("ADOPTION_OUTCOME", code), ("ADOPTION_LABEL", OUTCOMES[code])] + pairs)
        return 1
    template = Template(first(facts, "VERSION"), options["template_source"],
                        first(facts, "REPOSITORY"))
    try:
        return Apply(repo_path, options, facts, template).run()
    finally:
        template.close()


VALUES = {"--repo-root": "repo_root", "--root": "root", "--type": "type", "--home": "home",
          "--kind": "kind", "--product": "product", "--apps": "apps",
          "--template-source": "template_source", "--approved": "approved"}
CHOICES = {"type": TYPES, "home": HOMES, "kind": KINDS}
ALLOWED = {"start": ("--repo-root",), "check-root": ("--repo-root", "--root")}
COMMANDS = {"start": cmd_start, "check-root": cmd_check_root, "compare": cmd_compare,
            "apply": cmd_apply}
STOP_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)


def parse(command, argv):
    options = {name: None for name in VALUES.values()}
    options.update(not_mockup=[], accept_change=False)
    index = 0
    while index < len(argv):
        name = argv[index]
        index += 1
        if command in ALLOWED and name not in ALLOWED[command]:
            raise UsageError("unknown argument for %s: %s" % (command, name))
        if name == "--accept-change":
            options["accept_change"] = True
            continue
        if name not in VALUES and name != "--not-mockup":
            raise UsageError("unknown argument: %s" % name)
        if index >= len(argv):
            raise UsageError("%s needs a value" % name)
        value = argv[index]
        index += 1
        if name == "--not-mockup":
            options["not_mockup"].append(value)
            continue
        key = VALUES[name]
        if options[key] is not None:
            raise UsageError("%s given twice" % name)
        if key in CHOICES and value not in CHOICES[key]:
            raise UsageError("%s takes %s" % (name, ", ".join(CHOICES[key])))
        options[key] = value
    source = options["template_source"]
    if source is not None and (not source or source.startswith("-")):
        raise UsageError("--template-source needs a URL or a path")
    if not options["repo_root"] or not os.path.isdir(options["repo_root"]):
        raise UsageError("--repo-root is not a directory")
    return options


def main(argv):
    for number in STOP_SIGNALS:
        signal.signal(number, request_stop)
    try:
        if not argv or argv[0] not in COMMANDS:
            raise UsageError("unknown or missing subcommand")
        options = parse(argv[0], argv[1:])
        return COMMANDS[argv[0]](os.path.abspath(options["repo_root"]), options)
    except UsageError as exc:
        sys.stderr.write("design-adoption: %s\n" % escape(str(exc)))
        return 2
    except RejectedRoot as exc:
        emit([("ROOT_CHECK", exc.answer), ("ROOT_DETAIL", str(exc))])
        return 1
    except (CannotRun, Stopped) as exc:
        pairs = [("CAUSE", "a check could not run: %s" % exc if isinstance(exc, CannotRun)
                  else str(exc))]
        if argv[0] in ("compare", "apply"):
            pairs = [("ADOPTION_OUTCOME", "not_completed"),
                     ("ADOPTION_LABEL", OUTCOMES["not_completed"])] + pairs
        emit(pairs)
        return 2 if isinstance(exc, CannotRun) else 1
    except Exception as exc:  # reported as a run that ended, not as a caller error
        sys.stderr.write("design-adoption: unexpected %s: %s\n" % (
            type(exc).__name__, escape(str(exc))))
        pairs = [("CAUSE", "an unexpected %s stopped the run" % type(exc).__name__)]
        if argv[0] in ("compare", "apply"):
            pairs = [("ADOPTION_OUTCOME", "not_completed"),
                     ("ADOPTION_LABEL", OUTCOMES["not_completed"])] + pairs
        emit(pairs)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
