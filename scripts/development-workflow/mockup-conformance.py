#!/usr/bin/env python3
"""Decide the conformance of an implementation with its declared mockup states.

Run by mockup-conformance.sh (#2216). Contract: "Implementation conformance" in
docs/workflow/development-workflow/mockup-framework.md. `prepare` writes one
case per declaration and viewport, `report` applies the result table to what
the browser reader and the actor recorded. Standard library only, Python 3.9+.
"""

import importlib.util
import json
import os
import re
import subprocess
import sys
from urllib.parse import urlsplit

VERSION = 1
SUPPORTED_PROVIDER = "playwright_cli"
TOOL_TIMEOUT = 60
# Room around the product window for the browser bar and the device frame.
WINDOW_MARGIN = 160
COLOR_TOLERANCE = 0.5 / 255 + 1e-6
LENGTH_TOLERANCE = 0.01
TOKEN_LIMIT = 10000

LABELS = {
    "conforms": "Conforms",
    "finding": "Finding",
    "skipped": "Skipped",
    "stopped": "Stopped",
    "not_applicable": "Not applicable",
}
# Result row: (result, action needed).
ROWS = {
    2: ("stopped", "Fix the design block, the declaration or the manifest"),
    4: ("not_applicable", ""),
    5: ("skipped", "Configure or install the browser provider"),
    6: ("stopped", "Complete the runbook step or the manifest's route"),
    7: ("stopped", "Fix the mockup or make it available"),
    8: ("skipped", "Supply what the reason names"),
    9: ("stopped", "Correct the route, or build the missing page"),
    10: ("finding", "Fix the implementation"),
    11: ("stopped", "Fix the named cause and run again"),
    12: ("finding", "Fix the implementation, or the design through its own path"),
    13: ("conforms", ""),
}
OUTCOMES = ("reached", "sign_in_page", "missing_prerequisite", "route_not_found",
            "application_error", "sign_not_shown")


class CallerError(Exception):
    """A caller or environment error: exit 2, nothing on standard output."""


class Incomplete(Exception):
    """A reading that cannot be used: result row 11."""


def load_verify(path):
    spec = importlib.util.spec_from_file_location("mockup_manifest_verify", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


# ── The request (strict) ────────────────────────────────────────────────────

def one_line(text, limit=None):
    text = " ".join(str(text).split())
    if limit is not None and len(text) > limit:
        text = text[:limit - 1] + "…"
    return text


def check_keys(value, place, keys):
    if not isinstance(value, dict):
        raise CallerError("%s: expected an object" % place)
    for key in value:
        if key not in keys:
            raise CallerError("%s: unknown key: %s" % (place, one_line(key, 80)))
    for key in keys:
        if key not in value:
            raise CallerError("%s: missing key: %s" % (place, key))


def check_text(value, place, optional=False):
    if value is None and optional:
        return
    if not isinstance(value, str) or not value.strip():
        raise CallerError("%s: expected text%s" % (place, " or null" if optional else ""))


def check_flag(value, place):
    if not isinstance(value, bool):
        raise CallerError("%s: expected true or false" % place)


def check_list(value, place):
    if not isinstance(value, list):
        raise CallerError("%s: expected a list" % place)


def no_repeated_keys(pairs):
    found = {}
    for key, value in pairs:
        if key in found:
            raise ValueError("repeated key: %s" % one_line(key, 80))
        found[key] = value
    return found


def read_request(path):
    try:
        with open(path, "rb") as handle:
            text = handle.read().decode("utf-8")
        request = json.loads(text, object_pairs_hook=no_repeated_keys)
    except OSError as exc:
        raise CallerError("the request cannot be read: %s" % (exc.strerror or exc))
    except UnicodeDecodeError:
        raise CallerError("the request is not UTF-8 text")
    except (ValueError, RecursionError) as exc:
        raise CallerError("the request is not valid JSON: %s" % exc)
    check_keys(request, "request", ("implementation_commit", "runbook", "provider",
                                    "provider_available", "applications", "declarations"))
    commit = request["implementation_commit"]
    if not isinstance(commit, str) or not re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", commit):
        raise CallerError("implementation_commit: expected a full commit id")
    check_text(request["runbook"], "runbook", optional=True)
    if request["provider"] is not None and not isinstance(request["provider"], str):
        raise CallerError("provider: expected text or null")
    check_flag(request["provider_available"], "provider_available")

    check_list(request["applications"], "applications")
    names = set()
    for index, item in enumerate(request["applications"]):
        place = "applications[%d]" % index
        check_keys(item, place, ("name", "address", "reason"))
        check_text(item["name"], place + ".name")
        if item["name"] in names:
            raise CallerError("%s: name given twice" % place)
        names.add(item["name"])
        check_text(item["address"], place + ".address", optional=True)
        check_text(item["reason"], place + ".reason", optional=item["address"] is not None)
        if item["address"] is not None:
            check_base(item["address"], place + ".address")

    check_list(request["declarations"], "declarations")
    seen = set()
    for index, item in enumerate(request["declarations"]):
        place = "declarations[%d]" % index
        check_keys(item, place, ("mockup", "screen", "state", "route", "application", "instructions",
                                 "visible_sign", "test_user_named", "leave_out", "not_web_application"))
        for key in ("mockup", "screen"):
            check_text(item[key], "%s.%s" % (place, key))
        for key in ("state", "route", "application", "instructions", "visible_sign"):
            check_text(item[key], "%s.%s" % (place, key), optional=True)
        for key in ("test_user_named", "not_web_application"):
            check_flag(item[key], "%s.%s" % (place, key))
        check_list(item["leave_out"], place + ".leave_out")
        for number, part in enumerate(item["leave_out"]):
            inner = "%s.leave_out[%d]" % (place, number)
            check_keys(part, inner, ("selector", "reason", "declared_change"))
            check_text(part["selector"], inner + ".selector")
            check_text(part["reason"], inner + ".reason")
            check_flag(part["declared_change"], inner + ".declared_change")
        identity = (item["mockup"], item["screen"], item["state"])
        if identity in seen:
            raise CallerError("%s: declaration listed twice" % place)
        seen.add(identity)
    return request


def check_base(address, place):
    try:
        parts = urlsplit(address)
        parts.port
    except ValueError:
        raise CallerError("%s: not an address" % place)
    if (parts.scheme not in ("http", "https") or not parts.hostname
            or re.search(r"[\s\x00-\x1f\\]", address)):
        raise CallerError("%s: expected an http or https address" % place)
    if "?" in address or "#" in address:
        raise CallerError("%s: a base address has no query and no fragment" % place)


# ── Routes and addresses ────────────────────────────────────────────────────

def opens_as_written(route):
    """BR4: starts with one `/` and has no variable part."""
    if not route.startswith("/") or route.startswith("//") or re.search(r"[\s\x00-\x1f\\]", route):
        return False
    before, _, fragment = route.partition("#")
    places = [before]
    if fragment.startswith("/"):
        places.append(fragment)
    for place in places:
        path, _, query = place.partition("?")
        for segment in path.split("/"):
            if segment[:1] in (":", "$") or re.search(r"[\[\]{}<>*]", segment):
                return False
        for pair in query.split("&"):
            value = pair.partition("=")[2]
            if value.startswith(":") or (value[:1] + value[-1:]) in ("[]", "{}", "<>"):
                return False
    return True


def clean_route(route):
    """A route for the report: the query is dropped."""
    before, mark, fragment = route.partition("#")
    shown = before.partition("?")[0]
    if mark and fragment.startswith("/"):
        shown += "#" + fragment.partition("?")[0]
    return shown


def clean_address(address):
    parts = urlsplit(address)
    host = parts.netloc.rpartition("@")[2]
    fragment = "#" + parts.fragment.partition("?")[0] if parts.fragment.startswith("/") else ""
    return "%s://%s%s%s" % (parts.scheme, host, parts.path, fragment)


# ── Tokens ──────────────────────────────────────────────────────────────────

def strip_comments(text):
    """A CSS comment outside a string counts as one space."""
    return re.sub(r"(\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*')|/\*.*?(?:\*/|\Z)",
                  lambda match: match.group(1) or " ", text, flags=re.S)


def split_references(text):
    """Return a list of plain strings and (name, fallback or None) references."""
    parts = []
    plain = []
    i = 0
    while i < len(text):
        char = text[i]
        if char in "\"'":
            end = i + 1
            while end < len(text) and text[end] != char:
                end += 2 if text[end] == "\\" else 1
            plain.append(text[i:end + 1])
            i = end + 1
            continue
        if text[i:i + 4].lower() == "var(" and not re.match(r"[\w-]", text[i - 1:i] or " "):
            depth, comma, end, quote = 1, None, i + 4, None
            while end < len(text):
                inner = text[end]
                if quote:
                    if inner == "\\":
                        end += 1
                    elif inner == quote:
                        quote = None
                elif inner in "\"'":
                    quote = inner
                elif inner in "([{":
                    depth += 1
                elif inner in ")]}":
                    depth -= 1
                    if depth == 0:
                        break
                elif inner == "," and depth == 1 and comma is None:
                    comma = end
                end += 1
            name = text[i + 4:comma if comma is not None else end].strip()
            fallback = text[comma + 1:end].strip() if comma is not None else None
            parts.extend(["".join(plain), (name, fallback)])
            plain = []
            i = end + 1
            continue
        plain.append(char)
        i += 1
    parts.append("".join(plain))
    return parts


def reference_names(text):
    names = set()
    for part in split_references(text):
        if isinstance(part, tuple):
            names.add(part[0])
            if part[1]:
                names |= reference_names(part[1])
    return names


def resolve_tokens(pairs):
    """Resolve var() from the token file alone (P7). Value None: no value."""
    texts = {"--" + "-".join(path): strip_comments(value).strip() for path, value in pairs}
    graph = {name: reference_names(text) & set(texts) for name, text in texts.items()}

    def in_cycle(start):
        waiting, seen = list(graph[start]), set()
        while waiting:
            name = waiting.pop()
            if name == start:
                return True
            if name not in seen:
                seen.add(name)
                waiting.extend(graph[name])
        return False

    known = {name: None for name in texts if in_cycle(name)}

    def expand(text):
        out = []
        for part in split_references(text):
            if isinstance(part, tuple):
                name, fallback = part
                value = lookup(name)
                if value is None and fallback is not None:
                    value = expand(fallback)
                if value is None:
                    return None
                part = value
            out.append(part)
        joined = "".join(out).strip()
        return joined if len(joined) <= TOKEN_LIMIT else None

    def lookup(name):
        if name not in texts:
            return None
        if name not in known:
            known[name] = expand(texts[name])
        return known[name]

    return [{"name": ".".join(path), "value": lookup("--" + "-".join(path)) or None} for path, _ in pairs]


def first_family(text):
    """The first named family, without quotes, in lower case; None when empty."""
    text = text.strip()
    match = re.match(r"\"((?:\\.|[^\"\\])*)\"|'((?:\\.|[^'\\])*)'", text, re.S)
    if match:
        name = match.group(1) if match.group(1) is not None else match.group(2)
    else:
        name = text.partition(",")[0]
    name = re.sub(r"\\(.)", r"\1", name, flags=re.S)
    return " ".join(name.split()).casefold() or None


# ── prepare ─────────────────────────────────────────────────────────────────

def run_tool(command):
    env = dict(os.environ, GIT_OPTIONAL_LOCKS="0")
    try:
        done = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, timeout=TOOL_TIMEOUT, env=env)
    except subprocess.TimeoutExpired:
        raise CallerError("%s did not finish" % os.path.basename(command[0]))
    except OSError as exc:
        raise CallerError("%s cannot run: %s" % (os.path.basename(command[0]), exc.strerror or exc))
    return done.returncode, done.stdout.decode("utf-8", "replace"), done.stderr.decode("utf-8", "replace")


def design_commit(root):
    status, out, _ = run_tool(["git", "-C", root, "rev-parse", "--verify", "HEAD^{commit}"])
    if status != 0:
        raise CallerError("--repo-root has no commit to read the design tree at")
    return out.strip()


def check_committed(root, paths, read):
    for path in paths:
        status, out, _ = run_tool(["git", "-C", root, "ls-files", "--", ":(literal)" + path])
        if status != 0 or not out.strip():
            raise CallerError("%s is not committed in the artifact repository" % path)
    # An ignored file is in no commit either, so none may be among the files the
    # run reads; only the system's own are harmless. Elsewhere in the design tree,
    # which may be the whole repository, ignored files are ordinary.
    entries = []
    for ignored, names in (("--ignored=no", paths + [".ai-dev-workflow.yaml"]), ("--ignored=matching", read)):
        status, out, _ = run_tool(["git", "-C", root, "status", "--porcelain", "-z", "--untracked-files=all",
                                   ignored, "--"] + [":(literal)" + name for name in names])
        if status != 0:
            raise CallerError("Git cannot read the state of the design tree")
        entries += out.split("\0")
    if [entry for entry in entries
            if entry and not (entry.startswith("!! ") and os.path.basename(entry) in (".DS_Store", "Thumbs.db"))]:
        raise CallerError("the design tree, the runbook or the configuration has uncommitted or ignored changes")


def write_json(path, value):
    part = path + ".part"
    with open(part, "w", encoding="utf-8") as handle:
        json.dump(value, handle, ensure_ascii=False, indent=1)
        handle.write("\n")
    os.replace(part, path)


def declaration_text(item):
    return "%s %s %s" % (item["mockup"], item["screen"], item["state"] or "whole screen")


def decided(row, reason):
    return {"row": row, "reason": reason}


def resolve_declaration(item, root, prefix, options):
    """Return (manifest path, problem or None)."""
    mockup = item["mockup"]
    if not re.fullmatch(r"mockups(?:/[^/\\\x00-\x1f]+)+", mockup) or any(
            part in (".", "..") for part in mockup.split("/")):
        return None, "the mockup is not a folder under mockups/"
    manifest = os.path.join(root, prefix + mockup, "mockup-manifest.js")
    command = [options["--bash"], options["--verify"], "resolve", manifest, "--screen", item["screen"],
               "--repo-root", root]
    if item["state"] is not None:
        command += ["--state", item["state"]]
    status, out, err = run_tool(command)
    answers = dict(line.partition("=")[::2] for line in out.splitlines() if "=" in line)
    if status not in (0, 1) or "CITATION_RESULT" not in answers:
        raise CallerError("the declaration check failed: %s" % one_line(err, 200))
    if answers["CITATION_RESULT"] == "resolves":
        return manifest, None
    detail = answers.get("CITATION_REASON", "").replace("_", " ")
    problem = next((line[8:] for line in out.splitlines() if line.startswith("PROBLEM=")), "")
    return None, "the declaration does not resolve: %s%s" % (detail, " (%s)" % problem if problem else "")


def early_row(item, kind, screen, request):
    """Rows 4 to 6, in order. Returns (decision or None, route, application).

    kind is the applied kind of the state the declaration opens (#2408)."""
    provider = (request["provider"] or "").strip()
    working = provider not in ("", "none") and request["provider_available"]
    if kind == "reproduction":
        return decided(4, "the declared state is a reproduction"), None, None
    if item["not_web_application"]:
        return decided(4, "the runbook step says the implementation is not a web application"), None, None
    if working and provider != SUPPORTED_PROVIDER:
        return decided(4, "the check does not support the browser provider %s" % one_line(provider, 80)), None, None
    if not working:
        reason = ("no browser provider is configured" if provider in ("", "none")
                  else "the browser provider %s is not available" % one_line(provider, 80))
        return decided(5, reason), None, None

    route = item["route"] or screen.get("route")
    if route is None:
        return decided(6, "the runbook step gives no route and the manifest has none"), None, None
    if not opens_as_written(route):
        source = "runbook step's" if item["route"] else "manifest's"
        return decided(6, "the %s route %s does not open as written"
                       % (source, one_line(clean_route(route), 120))), None, None
    names = [application["name"] for application in request["applications"]]
    if item["application"] is not None and item["application"] not in names:
        return decided(6, "the runbook step names an application the run does not have: %s"
                       % one_line(item["application"], 80)), route, None
    if item["application"] is None and len(names) > 1:
        return decided(6, "the runbook step does not say which application it means"), route, None
    application = next((entry for entry in request["applications"]
                        if item["application"] in (None, entry["name"])), None)
    states = screen.get("states") or []
    if item["state"] is not None and item["instructions"] is None:
        first = next((state for state in states if state.get("initial") is True), states[0])
        if first["state_id"] != item["state"]:
            return decided(6, "the runbook step does not say how to reach the state"), route, application
    if item["instructions"] is not None and item["visible_sign"] is None:
        return decided(6, "the runbook step gives instructions and no visible sign"), route, application
    for part in item["leave_out"]:
        if part["declared_change"]:
            return decided(6, "the runbook step leaves out %s, which the declaration says changes"
                           % one_line(part["selector"], 80)), route, application
    return None, route, application


def prepare(options, optin_lines, verify):
    out = options["--out"]
    answers = [line.partition("=")[::2] for line in optin_lines]
    optin = dict(answers).get("DESIGN_OPT_IN")
    if optin == "not_opted_in":
        verify.emit([("CONFORMANCE_RUN", "not_run"), ("CONFORMANCE_REASON", "Not opted in")])
        return 0
    if optin not in ("opted_in", "invalid"):
        raise CallerError("the design opt-in check gave no outcome")
    request = read_request(options["--request"])
    root = os.path.abspath(options["--repo-root"])
    problems = [verify.unescape(value) for key, value in answers if key == "DESIGN_PROBLEM"]
    if optin == "opted_in" and not request["declarations"]:
        verify.emit([("CONFORMANCE_RUN", "not_run"), ("CONFORMANCE_REASON", "No declared state")])
        return 0
    if os.path.lexists(out) and (not os.path.isdir(out) or os.listdir(out)):
        raise CallerError("--out must be a new or empty folder")

    commit = design_commit(root)
    resolved = []
    stopped = optin == "invalid"
    if optin == "opted_in":
        values = dict(answers)
        design_root, prefix = verify.unescape(values["DESIGN_ROOT"]), values["DESIGN_ROOT_PREFIX"]
        paths = [prefix.rstrip("/") or design_root]
        if request["runbook"] is not None:
            runbook = os.path.normpath(request["runbook"])
            if os.path.isabs(runbook) or runbook.split(os.sep)[0] == ".." or not os.path.isfile(
                    os.path.join(root, runbook)):
                raise CallerError("runbook: not a file in the artifact repository")
            paths.append(runbook)
        check_committed(root, paths, [prefix + "mockups", prefix + "tokens.json"] + paths[1:])
        for item in request["declarations"]:
            manifest_path, problem = resolve_declaration(item, root, prefix, options)
            resolved.append((manifest_path, problem))
            if problem is not None:
                stopped = True
                problems.append("%s: %s" % (declaration_text(item), problem))

    cases = []
    folder = os.path.abspath(out)
    for index, item in enumerate(request["declarations"]):
        base = {
            "version": VERSION, "declaration": item, "mockup": item["mockup"], "screen": item["screen"],
            "state": item["state"], "leave_out": item["leave_out"], "tokens": [], "decided": None,
            "viewport": None, "route": None, "manifest_route": None, "application": None,
        }
        if stopped:
            own = resolved[index][1] if resolved else None
            cases.append(dict(base, case_id="%02d" % (index + 1),
                              decided=decided(2, own or "the whole run is stopped: " + "; ".join(problems))))
            continue
        manifest_path = resolved[index][0]
        manifest, problem = verify.read_manifest(manifest_path)
        if problem is not None:
            raise CallerError("the manifest changed during the run")
        screen = next(entry for entry in manifest["screens"] if entry["screen_id"] == item["screen"])
        states = screen.get("states") or []
        reached = item["state"]
        if reached is None:
            reached = next((state["state_id"] for state in states if state.get("initial") is True),
                           states[0]["state_id"] if states else "")
        opened = next((state for state in states if state["state_id"] == reached), None)
        kind = verify.applied_kind(manifest, screen, opened)
        decision, route, application = early_row(item, kind, screen, request)
        if decision is None:
            base["tokens"] = read_token_values(manifest_path, root, verify)
        for viewport in manifest.get("viewports") or [None]:
            link = "#screen=%s" % item["screen"]
            if item["state"] is not None:
                link += "&state=%s" % item["state"]
            if viewport is not None:
                link += "&viewport=%s" % viewport["id"]
            page = os.path.relpath(os.path.join(os.path.dirname(manifest_path), "index.html"), root)
            size = viewport and {"id": viewport["id"], "width": viewport["width"], "height": viewport["height"]}
            address = None
            if application is not None and application["address"] is not None and route is not None:
                address = application["address"].rstrip("/") + route
            cases.append(dict(
                base, decided=decision, viewport=size, route=route, manifest_route=screen.get("route"),
                application=application, implementation_address=address,
                case_id="-".join(["%02d" % (index + 1), item["screen"]] + ([item["state"]] if item["state"] else [])
                                 + ([viewport["id"]] if viewport else [])),
                mockup_address=page + link + "&chrome=off", expected_state=reached,
                mockup_window=size and {"width": size["width"] + WINDOW_MARGIN,
                                        "height": size["height"] + WINDOW_MARGIN},
                implementation_window=size and {"width": size["width"], "height": size["height"]},
            ))

    try:
        for name in ("cases", "readings", "outcomes", "captures"):
            os.makedirs(os.path.join(folder, name))
        for case in cases:
            name = case["case_id"]
            case["reading_file"] = os.path.join(folder, "readings", name + ".json")
            case["outcome_file"] = os.path.join(folder, "outcomes", name + ".json")
            case["mockup_capture"] = os.path.join(folder, "captures", name + "-mockup.png")
            case["implementation_capture"] = os.path.join(folder, "captures", name + "-implementation.png")
            write_json(os.path.join(folder, "cases", name + ".json"), case)
        write_json(os.path.join(folder, "run.json"), {
            "version": VERSION, "implementation_commit": request["implementation_commit"],
            "design_commit": commit, "runbook": request["runbook"], "applications": request["applications"],
            "stopped": stopped, "problems": problems, "cases": [case["case_id"] for case in cases],
        })
    except OSError as exc:
        raise CallerError("--out cannot be written: %s" % (exc.strerror or exc))

    pairs = [("CONFORMANCE_RUN", "stopped" if stopped else "ready")]
    pairs += [("CONFORMANCE_PROBLEM", problem) for problem in problems]
    pairs.append(("CASE_COUNT", str(len(cases))))
    for number, case in enumerate(cases, 1):
        key = "CASE_%d" % number
        result = LABELS[ROWS[case["decided"]["row"]][0]] if case["decided"] else "Pending"
        pairs += [(key + "_FILE", os.path.join(folder, "cases", case["case_id"] + ".json")),
                  (key + "_DECLARATION", declaration_text(case["declaration"])),
                  (key + "_VIEWPORT", case["viewport"]["id"] if case["viewport"] else "none"),
                  (key + "_STATUS", result)]
        if case["decided"]:
            pairs.append((key + "_REASON", case["decided"]["reason"]))
    verify.emit(pairs)
    return 1 if stopped else 0


def read_token_values(manifest_path, root, verify):
    ctx = verify.Context(root)
    problems = verify.Problems()
    design = verify.find_design_dir(os.path.dirname(os.path.abspath(manifest_path)))
    tokens = verify.read_tokens(os.path.join(design, "tokens.json"), ctx, problems) if design else None
    pairs = verify.token_list(tokens, problems) if tokens is not None else []
    if tokens is None or problems.lines:
        raise CallerError("the token file cannot be read: %s" % "; ".join(problems.lines))
    return resolve_tokens(pairs)


# ── Comparing one case ──────────────────────────────────────────────────────

def normal_text(text):
    return " ".join(text.split()).casefold()


def close(a, b, tolerance):
    return abs(a - b) <= tolerance


def same_color(a, b):
    return all(close(x, y, COLOR_TOLERANCE) for x, y in zip(a, b))


def same_part(a, b):
    for unit in ("px", "percent"):
        if unit in a and unit in b:
            return close(a[unit], b[unit], LENGTH_TOLERANCE)
    return "other" in a and a.get("other") == b.get("other")


def token_parts(token, em):
    parts = []
    for item in token["items"]:
        if "em" in item:
            sizes = {float(size): px for size, px in item["em"].items()}
            parts.append({"px": sizes[float(em)]})
        else:
            parts.append(item)
    return parts


def judge(value, tokens, families, mockup_values):
    """BR9: `conforms`, `observation` or `finding`."""
    kind = value["kind"]
    same = [other for other in mockup_values if other["property"] == value["property"] and other["kind"] == kind]
    if kind == "color":
        if any(token["kind"] == "color" and same_color(value["rgba"], token["rgba"]) for token in tokens):
            return "conforms"
        used = any(same_color(value["rgba"], other["rgba"]) for other in same)
    elif kind == "family":
        family = first_family(value["text"])
        if family is None:
            raise Incomplete("the reading has an empty font family")
        if family in families:
            return "conforms"
        used = any(first_family(other["text"]) == family for other in same)
    elif kind == "length":
        parts = value["parts"]
        if not parts:
            raise Incomplete("the reading has a value with no length")
        allowed = [part for token in tokens if token["kind"] == "length" for part in token_parts(token, value["em"])]
        left = [part for part in parts if not any(same_part(part, other) for other in allowed)]
        if not left:
            return "conforms"
        shown = [part for other in same for part in other["parts"]]
        used = all(any(same_part(part, other) for other in shown) for part in left)
    else:
        raise Incomplete("the reading has a value of an unknown kind")
    return "observation" if used else "finding"


def shown_value(value):
    if value["kind"] == "color":
        rgba = value["rgba"]
        steps = [channel * 255 for channel in rgba[:3]]
        if rgba[3] == 1 and all(-0.01 <= step <= 255.01 and close(step, round(step), 0.01) for step in steps):
            return "#%02x%02x%02x" % tuple(round(step) for step in steps)
    return one_line(value["text"], 80)


def shown_property(value):
    name = value["name"]
    match = re.fullmatch(r"(?:padding|margin|border)-(top|right|bottom|left)(?:-color)?", name)
    if match:
        return "%s (%s)" % (value["property"], match.group(1))
    match = re.fullmatch(r"border-(\w+-\w+)-radius", name)
    if match:
        return "%s (%s)" % (value["property"], match.group(1).replace("-", " "))
    if name in ("row-gap", "column-gap"):
        return "%s (%s)" % (value["property"], name[:-4])
    return value["property"]


def grouped(values, ending):
    groups = {}
    for value in values:
        labels = groups.setdefault((shown_property(value), shown_value(value)), [])
        labels.append(one_line(value["label"], 120))
    lines = []
    for (name, shown), labels in groups.items():
        more = " and %d more" % (len(labels) - 5) if len(labels) > 5 else ""
        lines.append("%s%s, %s %s %s" % (", ".join(labels[:5]), more, name, shown, ending))
    return lines


def compare_values(case, reading, result):
    side = reading["implementation"]
    tokens = side["tokens"]
    if len(tokens) != len(case["tokens"]):
        raise Incomplete("the reading does not have every token")
    families = {first_family(token["value"]) for token in case["tokens"] if token["value"]} - {None}
    found = {"conforms": [], "observation": [], "finding": []}
    for value in side["values"]:
        found[judge(value, tokens, families, reading["mockup"]["values"])].append(value)
    result["findings"] += grouped(found["finding"], "matches no token")
    result["observations"] += grouped(found["observation"], "matches no token; the mockup uses it")
    result["values"] = {key: found[key] for key in ("finding", "observation")}


def compare_marks(reading, result):
    marks = reading["mockup"]["marks"]
    side = reading["implementation"]
    texts = {normal_text(text) for text in side["texts"]}
    controls = {(control["type"], normal_text(control["name"])) for control in side["controls"]}
    if not marks:
        result["observations"].append("No key texts or controls marked")
    for mark in marks:
        text = normal_text(mark["text"] or "")
        shown = one_line(mark["text"] or "", 80)
        if not text:
            lacks = "shows no text" if mark["type"] == "text" else "has no accessible name"
            line, target = "a marked %s in the mockup (%s) %s" % (mark["type"], mark["place"], lacks), "observations"
        elif mark["type"] == "text":
            if text in texts:
                continue
            line, target = 'text "%s" is marked in the mockup and not visible' % shown, "findings"
        else:
            if (mark["type"], text) in controls:
                continue
            line = '%s "%s" is marked in the mockup and no visible %s has that name' % (
                mark["type"], shown, mark["type"])
            target = "findings"
        if line not in result[target]:
            result[target].append(line)


def same_size(a, b):
    return all(isinstance(side, dict) for side in (a, b)) and all(
        close(a[key], b[key], 0.01) for key in ("width", "height"))


def capture_exists(side):
    return isinstance(side.get("capture"), dict) and os.path.isfile(side["capture"]["file"]) \
        and os.path.getsize(side["capture"]["file"]) > 0


def reached_problem(case, mockup):
    """Row 7: the reason, or None when the mockup shows the declared state."""
    found = mockup["attributes"]
    if found["error"]:
        return "the mockup page reports an error: %s" % one_line(found["error"], 80)
    if found["ready"] != "1":
        return "the mockup page is not ready"
    viewport = case["viewport"]["id"] if case["viewport"] else ""
    for name, expected in (("screen", case["screen"]), ("state", case["expected_state"]),
                           ("viewport", viewport), ("chrome", "off")):
        if (found[name] or "") != expected:
            return "the mockup page shows %s %s instead of %s" % (
                name, one_line(found[name] or "none", 80), expected or "none")
    return None


def read_outcome(case):
    """The actor's outcome, or (None, reason)."""
    try:
        with open(case["outcome_file"], encoding="utf-8") as handle:
            outcome = json.load(handle, object_pairs_hook=no_repeated_keys)
    except FileNotFoundError:
        return None, "no outcome was recorded for the implementation"
    except (OSError, ValueError, RecursionError):
        return None, "the recorded outcome cannot be read"
    if not isinstance(outcome, dict) or outcome.get("outcome") not in OUTCOMES:
        return None, "the recorded outcome is unknown"
    wanted = {"outcome", "detail"} | ({"session"} if outcome["outcome"] == "sign_in_page" else set())
    if set(outcome) != wanted or not isinstance(outcome["detail"], str) or (
            outcome["outcome"] != "reached" and not outcome["detail"].strip()) or (
            "session" in wanted and not isinstance(outcome["session"], bool)):
        return None, "the recorded outcome is incomplete"
    return outcome, ""


def read_reading(case):
    try:
        with open(case["reading_file"], encoding="utf-8") as handle:
            reading = json.load(handle)
    except FileNotFoundError:
        return None, "the pages were not read"
    except (OSError, ValueError, RecursionError):
        return None, "the reading cannot be read"
    if not isinstance(reading, dict) or reading.get("version") != VERSION or reading.get(
            "case_id") != case["case_id"] or not isinstance(reading.get("mockup"), dict):
        return None, "the reading is not one of this case"
    return reading, ""


def evaluate(case, result):
    """Rows 6 to 13, in order. Returns (row, reason)."""
    step = case["declaration"]
    application = case["application"]
    running = application is not None and application["address"] is not None
    outcome, outcome_problem = read_outcome(case)
    kind = outcome["outcome"] if outcome else None
    detail = one_line(outcome["detail"], 300) if outcome else ""
    if running and kind == "sign_in_page" and not step["test_user_named"]:
        return 6, "the page asks for a sign-in and the runbook step names no user: %s" % detail
    if running and kind == "sign_not_shown" and step["instructions"] is None:
        return 6, "the route does not show the state and the runbook step has no instructions: %s" % detail

    reading, reading_problem = read_reading(case)
    if reading is None:
        return 11, reading_problem
    mockup = reading["mockup"]
    result["mockup_capture"] = mockup["capture"]["file"] if capture_exists(mockup) else None
    side = reading.get("implementation")
    if isinstance(side, dict):
        result["implementation_capture"] = side["capture"]["file"] if capture_exists(side) else None
        result["implementation_opened"] = side["address"]
    if mockup["attributes"] is None:
        return 11, "the mockup page could not be read: %s" % one_line(mockup["error"], 200)
    problem = reached_problem(case, mockup)
    if problem is not None:
        return 7, problem
    if mockup["status"] != "read":
        return 11, "the mockup page could not be read: %s" % one_line(mockup["error"], 200)

    if not running:
        return 8, ("the application is not running: %s" % one_line(application["reason"], 200)
                   if application else "the run has no application")
    if outcome is None:
        return 11, outcome_problem
    if kind == "missing_prerequisite":
        return 8, detail
    if kind == "sign_in_page" and not outcome["session"]:
        return 8, "the run has no session for the page: %s" % detail
    if kind == "route_not_found":
        return 9, "the application has no page at the route: %s" % detail
    if kind == "application_error":
        return 10, "the page shows an error: %s" % detail
    if kind == "sign_not_shown":
        return 10, "the step was followed and its visible sign does not appear: %s" % detail
    if kind == "sign_in_page":
        return 10, "the page asks for a sign-in although the run has a session: %s" % detail

    if not isinstance(side, dict):
        return 11, "the implementation page was not read"
    if side["compared"] is True:
        for part, entry in zip(side["left_out"], step["leave_out"]):
            if not part["error"] and part["matched"] == 0:
                result["observations"].append("the part left out %s matches nothing on the page"
                                              % one_line(entry["selector"], 80))
        rejected = [part for part in side["left_out"] if part["error"]]
        if len(side["left_out"]) != len(step["leave_out"]):
            raise Incomplete("the reading does not have every part left out")
        if not rejected:
            compare_values(case, reading, result)
        compare_marks(reading, result)
        for address in side["frames"]:
            result["left_out"].append("content of another site: %s" % (one_line(address, 200) or "no address"))
        for token in case["tokens"]:
            if token["value"] is None:
                result["observations"].append("token %s has no value: its reference does not resolve" % token["name"])
        if rejected:
            return 11, "%s: %s" % (one_line(rejected[0]["selector"], 80), rejected[0]["error"])
    if side["status"] != "read" or side["compared"] is not True:
        return 11, "the implementation page could not be read: %s" % one_line(side["error"], 200)
    if not (capture_exists(mockup) and capture_exists(side)):
        return 11, "a capture is missing"
    expected = case["implementation_window"] or mockup["product"]
    if not same_size(mockup["product"], expected):
        return 11, "the mockup's product window does not have the size of the viewport"
    if not same_size(side["window"], expected):
        return 11, "the implementation window does not have the size of the mockup's product window"
    if not same_size(mockup["capture"], side["capture"]):
        return 11, "the two captures do not have the same size"
    if result["findings"]:
        return 12, "%d finding%s" % (len(result["findings"]), "" if len(result["findings"]) == 1 else "s")
    return 13, ""


def case_result(case):
    result = {
        "case_id": case["case_id"], "findings": [], "observations": [], "left_out": [], "values": {},
        "mockup_capture": None, "implementation_capture": None, "implementation_opened": None,
    }
    if case["decided"]:
        row, reason = case["decided"]["row"], case["decided"]["reason"]
    else:
        try:
            row, reason = evaluate(case, result)
        except Incomplete as exc:
            row, reason = 11, str(exc)
        except (KeyError, TypeError, ValueError, AttributeError, IndexError, OverflowError):
            row, reason = 11, "the reading is incomplete"
        result["left_out"] = ["%s (%s)" % (one_line(part["selector"], 80), one_line(part["reason"], 200))
                              for part in case["leave_out"]] + result["left_out"]
    if row == 10:
        result["findings"].insert(0, reason)
    code, action = ROWS[row]
    result.update(row=row, result=code, label=LABELS[code], reason=reason, action=action)
    return result


# ── The report ──────────────────────────────────────────────────────────────

def printable(text):
    return one_line(re.sub(r"[\x00-\x1f\x7f-\x9f]", " ", str(text)))


def markdown(text):
    """Page and runbook text as plain Markdown text: no markup, mention or issue link."""
    text = printable(text).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("@", "&#64;")
    text = re.sub(r"(?<!&)#(?=[0-9])", "&#35;", text)
    return re.sub(r"([\\`*_\[\]|~])", r"\\\1", text)


def code_span(text):
    return "`%s`" % printable(text).replace("`", "'")


def case_title(case):
    title = "%s %s" % (case["screen"], case["state"] or "(whole screen)")
    if case["viewport"]:
        title += ", %s (%d × %d)" % (case["viewport"]["id"], case["viewport"]["width"], case["viewport"]["height"])
    elif "mockup_address" in case:
        title += ", full window"
    return title


def application_text(application):
    if application["address"] is None:
        return "not running (%s)" % one_line(application["reason"], 200)
    return clean_address(application["address"])


def report_lines(run, cases, results):
    applications = []
    for application in run["applications"]:
        shown = application_text(application)
        applications.append("application " + (code_span(shown) if application["address"] else markdown(shown)))
    lines = ["**Conformance**: " + ", ".join(
        ["implementation %s" % code_span(run["implementation_commit"]),
         "design tree %s" % code_span(run["design_commit"])] + (applications or ["application not running (none given)"]))]
    if run["stopped"] and not cases:
        lines += ["", "**Whole run**: Stopped"] + ["- %s" % markdown(problem) for problem in run["problems"]]
    for case, result in zip(cases, results):
        lines += ["", "**%s**: %s" % (markdown(case_title(case)), result["label"])]
        if result["reason"] and result["row"] not in (10, 12):
            lines.append("- Reason: %s" % markdown(result["reason"]))
        if result["action"]:
            lines.append("- Action: %s" % result["action"])
        lines += ["- %s" % markdown(text) for text in result["findings"]]
        lines += ["- Observation: %s" % markdown(text) for text in result["observations"]]
        lines += ["- Left out: %s" % markdown(text) for text in result["left_out"]]
        lines.append("- Mockup: %s" % code_span(case.get("mockup_address") or case["mockup"]))
        opened = result["implementation_opened"] or (
            clean_address(case["implementation_address"]) if case.get("implementation_address") else None)
        lines.append("- Implementation: %s" % (code_span(opened) if opened else "not opened"))
        own, listed = case["declaration"]["route"], case["manifest_route"]
        if own and listed and own != listed:
            lines.append("- Route: %s from the runbook step; the manifest has %s"
                         % (code_span(clean_route(own)), code_span(clean_route(listed))))
        captures = [os.path.basename(result[key]) for key in ("mockup_capture", "implementation_capture") if result[key]]
        if captures:
            lines.append("- Captures: %s" % ", ".join(code_span(name) for name in captures))
    return lines


def report(options, _lines, verify):
    folder = os.path.abspath(options["--out"])
    try:
        with open(os.path.join(folder, "run.json"), encoding="utf-8") as handle:
            run = json.load(handle)
        if run["version"] != VERSION:
            raise ValueError("another version")
        cases = []
        for name in run["cases"]:
            with open(os.path.join(folder, "cases", name + ".json"), encoding="utf-8") as handle:
                cases.append(json.load(handle))
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise CallerError("--out holds no prepared run: %s" % one_line(exc, 200))
    results = [case_result(case) for case in cases]
    try:
        write_json(os.path.join(folder, "results.json"), results)
    except OSError as exc:
        raise CallerError("--out cannot be written: %s" % (exc.strerror or exc))

    pairs = [("CONFORMANCE_RUN", "stopped" if run["stopped"] else "completed")]
    pairs += [("CONFORMANCE_PROBLEM", problem) for problem in run["problems"]]
    pairs.append(("CASE_COUNT", str(len(cases))))
    for number, (case, result) in enumerate(zip(cases, results), 1):
        key = "CASE_%d" % number
        pairs += [(key + "_DECLARATION", declaration_text(case["declaration"])),
                  (key + "_VIEWPORT", case["viewport"]["id"] if case["viewport"] else "none"),
                  (key + "_RESULT", result["result"]), (key + "_RESULT_LABEL", result["label"]),
                  (key + "_ROW", str(result["row"])), (key + "_REASON", result["reason"]),
                  (key + "_ACTION", result["action"])]
        for name, texts in (("FINDING", result["findings"]), ("OBSERVATION", result["observations"]),
                            ("LEFT_OUT", result["left_out"])):
            pairs += [("%s_%s" % (key, name), text) for text in texts]
        for name in ("mockup_capture", "implementation_capture"):
            pairs.append(("%s_%s" % (key, name.upper()), result[name] or "none"))
    for code in LABELS:
        pairs.append(("TOTAL_" + code.upper(), str(sum(result["result"] == code for result in results))))
    pairs += [("IMPLEMENTATION_COMMIT", run["implementation_commit"]), ("DESIGN_COMMIT", run["design_commit"])]
    for number, application in enumerate(run["applications"], 1):
        pairs.append(("APPLICATION_%d" % number,
                      "%s %s" % (one_line(application["name"], 80), application_text(application))))
    verify.emit(pairs)
    text = "\n".join(["REPORT_BEGIN"] + report_lines(run, cases, results) + ["REPORT_END"]) + "\n"
    sys.stdout.buffer.write(text.encode("utf-8", "replace"))
    sys.stdout.buffer.flush()
    fine = all(result["result"] in ("conforms", "not_applicable") for result in results)
    return 0 if fine and not run["stopped"] else 1


def main(argv):
    command, rest = argv[0], argv[1:]
    options = dict(zip(rest[::2], rest[1::2]))
    try:
        verify = load_verify(options["--manifest-module"])
        lines = sys.stdin.buffer.read().decode("utf-8", "replace").splitlines() if command == "prepare" else []
        return {"prepare": prepare, "report": report}[command](options, lines, verify)
    except CallerError as exc:
        sys.stderr.write("mockup-conformance: %s\n" % exc)
        return 2
    except Exception as exc:  # exit 1 is a result, so a defect must not look like one
        sys.stderr.write("mockup-conformance: unexpected failure: %s: %s\n" % (type(exc).__name__, exc))
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
