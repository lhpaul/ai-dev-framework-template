#!/usr/bin/env python3
"""Read project-owned rules, match evidence, and extract plan-named paths.

Default mode reads normalized classifier evidence on stdin and matches it
against the project path risk map. ``--plan-paths`` (#1449) instead reads an
implementation plan from ``--plan-file`` and prints the repository-relative
paths the plan names, for the /run-item expected-risk prediction. It never
reads stdin and makes no network call.

No classification, authority or remote writes live here. The shell classifier
owns built-in categories and independently enforces protected-path floors.
"""

from __future__ import annotations

import argparse
import importlib.util
import json
from pathlib import Path
import posixpath
import re
import sys
import subprocess
from typing import Any


class RiskPathError(ValueError):
    """A diagnostic that contains field locations, never configuration values."""


MISSING = object()
RANK = {"low": 1, "medium": 2, "high": 3}


def has_line_or_control(value: str) -> bool:
    return any(ord(c) < 32 or ord(c) == 127 or c in "\x85\u2028\u2029" for c in value)


def config_reader() -> Any:
    path = Path(__file__).with_name("workflow-config-resolver.py")
    spec = importlib.util.spec_from_file_location("workflow_risk_config", path)
    if spec is None or spec.loader is None:
        raise RiskPathError("workflow configuration reader is unavailable")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def map_node(data: dict[str, Any], location: str) -> Any:
    if "guardrails" not in data:
        return MISSING
    guardrails = data["guardrails"]
    if not isinstance(guardrails, dict):
        raise RiskPathError(f"{location}.guardrails must be a mapping")
    return guardrails.get("risk_paths", MISSING)


def select_map(reader: Any, shared: dict[str, Any], path: Path, root: Path,
               evidence: dict[str, Any], product: str) -> tuple[Any, str]:
    location = "guardrails.risk_paths"
    own_map = map_node(shared, "configuration")
    mode = reader.mode_from_shared(shared, path)
    if mode != "workflow_hub":
        return own_map, location
    hub = shared.get("workflow_hub", {})
    if not isinstance(hub, dict):
        raise RiskPathError("workflow_hub must be a mapping")
    raw_products = hub.get("product_repos", [])
    if not isinstance(raw_products, list) or any(not isinstance(p, dict) for p in raw_products):
        raise RiskPathError("workflow_hub.product_repos must be a list of mappings")
    product_maps = [map_node(p, f"workflow_hub.product_repos[{i}]")
                    for i, p in enumerate(raw_products)]
    if own_map is MISSING and all(node is MISSING for node in product_maps):
        # Preserve no-map consumers that classify remotely without a checkout
        # or target selector. No project policy can be confused in this case.
        return MISSING, location
    product_evidence = evidence.get("productRepo", {})
    if not isinstance(product_evidence, dict):
        raise RiskPathError("evidence.productRepo must be a mapping")
    selected = product or product_evidence.get("name", "") or evidence.get("productRepoName", "")
    slug = evidence.get("github_repo", "")
    if not isinstance(selected, str) or not isinstance(slug, str):
        raise RiskPathError("project identity must use strings")
    repos = reader.product_repos(shared, path)

    def repo_slug(repo: dict[str, Any]) -> str:
        return repo.get("github_repo") or reader.github_repo_from_url(str(repo.get("git_url", "")))

    if selected:
        candidates = [repo for repo in repos if repo["name"] == selected]
    elif slug:
        # Git resolves the common repository config for linked worktrees.
        try:
            remote = subprocess.run(
                ["git", "-C", str(root), "remote", "get-url", "origin"],
                check=True, capture_output=True, text=True, timeout=10,
            ).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            remote = ""
        if slug == reader.github_repo_from_url(remote):
            return own_map, location
        candidates = [repo for repo in repos if repo_slug(repo) == slug]
    elif all(node is MISSING for node in product_maps):
        return own_map, location
    else:
        raise RiskPathError("project risk map requires an unambiguous project identity")
    if len(candidates) != 1:
        raise RiskPathError("project risk map target is unknown or ambiguous")
    selected_repo = candidates[0]
    if slug and repo_slug(selected_repo) != slug:
        raise RiskPathError("project risk map selector and evidence repository disagree")
    location = "workflow_hub.product_repos[].guardrails.risk_paths"
    return map_node(selected_repo, "selected product"), location


def relative_path(value: Any, location: str, *, pattern: bool = False) -> str:
    if not isinstance(value, str) or not value.strip():
        raise RiskPathError(f"{location} must be a nonblank relative path")
    if ("\\" in value or has_line_or_control(value)
            or any(segment in {"", ".", ".."} for segment in value.split("/"))):
        raise RiskPathError(f"{location} must use relative POSIX paths without dot or empty segments")
    if pattern and any(c in value for c in "[]{}"):
        raise RiskPathError(f"{location} supports literals, *, ** and ? only")
    return value


def compile_glob(value: str) -> re.Pattern[str]:
    parts = []
    index = 0
    while index < len(value):
        if value[index:index + 2] == "**":
            parts.append(".*")
            index += 2
        elif value[index] == "*":
            parts.append("[^/]*")
            index += 1
        elif value[index] == "?":
            parts.append("[^/]")
            index += 1
        else:
            parts.append(re.escape(value[index]))
            index += 1
    return re.compile("".join(parts))


def rules_from_node(node: Any, location: str) -> list[tuple[dict[str, str], re.Pattern[str]]]:
    if node is MISSING:
        return []
    if not isinstance(node, list):
        raise RiskPathError(f"{location} must be a list (use [] for an empty map)")
    rules = []
    for index, rule in enumerate(node):
        field = f"{location}[{index}]"
        if not isinstance(rule, dict) or set(rule) != {"glob", "risk", "reason"}:
            raise RiskPathError(f"{field} must contain exactly glob, risk and reason")
        for key in ("glob", "risk", "reason"):
            if not isinstance(rule[key], str) or not rule[key].strip() or has_line_or_control(rule[key]):
                raise RiskPathError(f"{field}.{key} must be a nonblank single-line string")
        if rule["risk"] not in RANK:
            raise RiskPathError(f"{field}.risk must be low, medium or high")
        glob = relative_path(rule["glob"], f"{field}.glob", pattern=True)
        rules.append((rule, compile_glob(glob)))
    return rules


def evaluate(root: Path, product: str, evidence: Any) -> dict[str, Any]:
    if not isinstance(evidence, dict):
        raise RiskPathError("classifier evidence must be a JSON object")
    reader = config_reader()
    path = root / ".ai-dev-workflow.yaml"
    try:
        shared = reader.parse_review_yaml(path) if path.exists() else {}
    except reader.ConfigError as exc:
        if "requires PyYAML" in str(exc):
            raise RiskPathError("PyYAML is required; install the workflow tooling dependencies") from exc
        raise RiskPathError(reader.format_config_error(exc, key="guardrails.risk_paths")) from exc
    try:
        node, location = select_map(reader, shared, path, root, evidence, product)
    except reader.ConfigError as exc:
        raise RiskPathError("project workflow configuration or identity is invalid") from exc
    rules = rules_from_node(node, location)
    files = evidence.get("changed_files", [])
    if files is None:
        files = []  # Existing missing-file evidence compatibility.
    if not isinstance(files, list):
        raise RiskPathError("evidence.changed_files must be a list")
    matches = {}
    for index, path_value in enumerate(files):
        file = relative_path(path_value, f"evidence.changed_files[{index}]")
        matched = [rule for rule, regex in rules if regex.fullmatch(file)]
        if matched:
            matches[file] = {
                "risk": max((rule["risk"] for rule in matched), key=RANK.__getitem__),
                "reasons": [f"project risk path rule {rule['glob']}: {rule['reason']}: {file}"
                            for rule in matched],
            }
    return {"matches": matches}


# --- Plan path extraction (--plan-paths, #1449, plan D11) -------------------
#
# Syntactic only: a token is a candidate unless it holds a character from
# PLAN_REJECTED, fails relative_path, or is made only of digits and dots.
# Code spans (outside fences) are permissive; plain text, link targets and
# fenced content use the stricter keep conditions of rule 5b. Over-inclusion
# is accepted on purpose: an extra path can only raise the predicted risk.

PLAN_REJECTED = set("`<>*?:#{}~\"")
PLAN_EXTENSION_RE = re.compile(r"^.+\.[A-Za-z0-9]{1,10}$")
PLAN_DIGITS_DOTS_RE = re.compile(r"^[0-9.]+$")
PLAN_WELL_KNOWN_ROOT_FILES = frozenset(
    {"Dockerfile", "Makefile", "Procfile", "Gemfile", "Jenkinsfile", "LICENSE"})
PLAN_FENCE_OPEN_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
PLAN_FENCE_CLOSE_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})[ \t]*$")
PLAN_LINK_RE = re.compile(r"\[([^\[\]]*)\]\(\s*([^()\s]*)(?:\s+(?:\"[^\"]*\"|'[^']*'))?\s*\)")
PLAN_LINE_SUFFIX_RE = re.compile(r":(?:[0-9]+(?:-[0-9]+)?|L[0-9]+(?:-L?[0-9]+)?)$")
PLAN_LEAD_STRIP = "([<'\"`"
PLAN_TRAIL_STRIP = ")]>,.;:?!'\"|`"


def plan_syntax_ok(token: str) -> bool:
    if not token or any(c.isspace() or c in PLAN_REJECTED for c in token):
        return False
    try:
        relative_path(token, "plan path")
    except RiskPathError:
        return False
    return not PLAN_DIGITS_DOTS_RE.match(token)


def plan_exists(root: Path, token: str, kind: str) -> bool:
    try:
        target = root / token
        return target.is_file() if kind == "file" else (
            target.is_dir() if kind == "dir" else target.exists())
    except (OSError, ValueError):
        return False


def keep_code_span(root: Path, token: str) -> bool:
    """Rule 5: syntactic acceptance for an inline code span."""
    if not plan_syntax_ok(token):
        return False
    if plan_exists(root, token, "file") or "/" in token:
        return True
    return bool(PLAN_EXTENSION_RE.match(token)) or token in PLAN_WELL_KNOWN_ROOT_FILES


def keep_plain(root: Path, token: str) -> bool:
    """Rule 5b: stricter keep conditions (i) to (iv) for plain text."""
    if not plan_syntax_ok(token):
        return False
    has_slash = "/" in token
    if plan_exists(root, token, "file") or (has_slash and plan_exists(root, token, "dir")):
        return True
    if has_slash and PLAN_EXTENSION_RE.match(token.rsplit("/", 1)[1]):
        return True
    if token in PLAN_WELL_KNOWN_ROOT_FILES:
        return True
    return has_slash and plan_exists(root, token.split("/", 1)[0], "any")


def strip_one_trailing_slash(token: str) -> str:
    return token[:-1] if token.endswith("/") else token


def normalize_code_span(text: str) -> str:
    token = text.strip()
    if token.startswith("./"):
        token = token[2:]
    return strip_one_trailing_slash(token)


def normalize_plain_token(raw: str) -> str:
    token = raw
    while True:
        before = token
        token = token.lstrip(PLAN_LEAD_STRIP).rstrip(PLAN_TRAIL_STRIP)
        if token == before:
            break
    for marker in ("**", "__", "*", "_"):
        if len(token) > 2 * len(marker) and token.startswith(marker) and token.endswith(marker):
            token = token[len(marker):-len(marker)]
            break
    token = PLAN_LINE_SUFFIX_RE.sub("", token)
    if "#" in token:
        token = token.split("#", 1)[0]
    token = strip_one_trailing_slash(token)
    if token.startswith("./"):
        token = token[2:]
    return token


def resolve_link_target(target: str, plan_path: str | None) -> str | None:
    if not target or target.startswith("#") or ":" in target.split("/", 1)[0]:
        return None
    target = strip_one_trailing_slash(target.split("#", 1)[0])
    if not target:
        return None
    segments = target.split("/")
    if target.startswith(("./", "../")) or "." in segments or ".." in segments:
        if plan_path is None:
            return None
        resolved = posixpath.normpath(posixpath.join(posixpath.dirname(plan_path), target))
        # Deliberately redundant: containment, then relative_path below.
        if resolved == ".." or resolved.startswith("../") or resolved.startswith("/"):
            return None
        target = resolved
    return target


def split_code_spans(line: str) -> tuple[list[tuple[int, str]], str]:
    """Rule 3: return code spans (position, content) and the line with spans blanked."""
    spans: list[tuple[int, str]] = []
    chars = list(line)
    index = 0
    while index < len(line):
        if line[index] != "`":
            index += 1
            continue
        run_end = index
        while run_end < len(line) and line[run_end] == "`":
            run_end += 1
        width = run_end - index
        search = run_end
        closer = -1
        while search < len(line):
            if line[search] != "`":
                search += 1
                continue
            other_end = search
            while other_end < len(line) and line[other_end] == "`":
                other_end += 1
            if other_end - search == width:
                closer = search
                break
            search = other_end
        if closer < 0:
            index = run_end  # an unmatched opener is literal text
            continue
        spans.append((index, line[run_end:closer]))
        for blank in range(index, closer + width):
            chars[blank] = " "
        index = closer + width
    return spans, "".join(chars)


def plain_candidates(text: str, offset: int, plan_path: str | None) -> list[tuple[int, str, bool]]:
    """Rule 5b: link targets, then whitespace tokens, with positions."""
    found: list[tuple[int, str, bool]] = []
    chars = list(text)
    for match in PLAN_LINK_RE.finditer(text):
        target = resolve_link_target(match.group(2), plan_path)
        if target is not None:
            found.append((offset + match.start(), target, True))
        text_start, text_end = match.span(1)
        for blank in range(match.start(), match.end()):
            if not text_start <= blank < text_end:
                chars[blank] = " "
    for match in re.finditer(r"\S+", "".join(chars)):
        found.append((offset + match.start(), normalize_plain_token(match.group(0)), False))
    return found


def extract_plan_paths(document: str, root: Path, plan_path: str | None) -> list[str]:
    paths: list[str] = []
    seen: set[str] = set()

    def add(token: str, keep) -> None:
        if token not in seen and keep(root, token):
            seen.add(token)
            paths.append(token)

    fence: tuple[str, int] | None = None
    for raw_line in document.split("\n"):
        line = raw_line[:-1] if raw_line.endswith("\r") else raw_line
        if fence is not None:
            closer = PLAN_FENCE_CLOSE_RE.match(line)
            if closer and closer.group(1)[0] == fence[0] and len(closer.group(1)) >= fence[1]:
                fence = None
                continue
            # Fence content: plain-text rule only; backticks never open spans.
            for _, token, _ in sorted(plain_candidates(line, 0, plan_path), key=lambda c: c[0]):
                add(token, keep_plain)
            continue
        opener = PLAN_FENCE_OPEN_RE.match(line)
        if opener and not (opener.group(1)[0] == "`" and "`" in opener.group(2)):
            fence = (opener.group(1)[0], len(opener.group(1)))
            info_offset = opener.start(2)
            for _, token, _ in sorted(plain_candidates(opener.group(2), info_offset, plan_path),
                                      key=lambda c: c[0]):
                add(token, keep_plain)
            continue
        spans, rest = split_code_spans(line)
        candidates = [(pos, normalize_code_span(text), "span") for pos, text in spans]
        candidates += [(pos, token, "plain") for pos, token, _ in plain_candidates(rest, 0, plan_path)]
        for _, token, kind in sorted(candidates, key=lambda c: c[0]):
            add(token, keep_code_span if kind == "span" else keep_plain)
    return paths


def plan_paths_main(args: argparse.Namespace) -> int:
    try:
        plan_path = None
        if args.plan_path is not None:
            plan_path = relative_path(args.plan_path, "--plan-path")
        document = Path(args.plan_file).read_bytes().decode("utf-8", errors="replace")
        paths = extract_plan_paths(document, Path(args.repo_root).resolve(), plan_path)
    except (RiskPathError, OSError, ValueError) as exc:
        reason = "invalid --plan-path" if isinstance(exc, RiskPathError) else "unreadable --plan-file"
        print("ERROR: " + reason, file=sys.stderr)
        return 2
    print(json.dumps({"paths": paths}))
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--product-repo", default="")
    parser.add_argument("--plan-paths", action="store_true",
                        help="extract the paths an implementation plan names (reads --plan-file, never stdin)")
    parser.add_argument("--plan-file", help="plan document to read; only with --plan-paths")
    parser.add_argument("--plan-path", help="repository-relative plan path for relative links; only with --plan-paths")
    args = parser.parse_args()
    if not args.plan_paths and (args.plan_file is not None or args.plan_path is not None):
        parser.error("--plan-file and --plan-path are accepted only with --plan-paths")
    if args.plan_paths:
        if not args.plan_file:
            parser.error("--plan-paths requires --plan-file")
        return plan_paths_main(args)
    try:
        evidence = json.load(sys.stdin)
        result = evaluate(Path(args.repo_root).resolve(), args.product_repo, evidence)
    except (RiskPathError, OSError, ValueError, TypeError, KeyError, RecursionError) as exc:
        if isinstance(exc, RiskPathError):
            try:
                detail = config_reader().format_config_error(exc.__cause__ or exc, key="guardrails.risk_paths")
            except Exception:
                detail = "configuration: configuration validation error; key=guardrails.risk_paths"
            print("ERROR: " + detail, file=sys.stderr)
        else:
            print("ERROR: unreadable project configuration or classifier evidence", file=sys.stderr)
        return 2
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
