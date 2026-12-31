#!/usr/bin/env bash
# covers: scripts/development-workflow/mockup-conformance.sh
# covers: scripts/development-workflow/mockup-conformance.py
# covers: scripts/development-workflow/mockup-conformance-read.mjs
# covers: scripts/development-workflow/mockup-manifest-verify.py
# covers: scripts/development-workflow/mockup-manifest-verify.sh
# duration: 20
#
# test-mockup-conformance.sh — the cases, results and report of the
# implementation conformance check (#2216), without a browser. It builds
# disposable repositories and gives `report` readings it writes itself; the
# reader is tested by test-mockup-conformance-browser.sh.
#
# Contract: "Implementation conformance" in
# docs/workflow/development-workflow/mockup-framework.md
#
# Needs Bash 3.2 or later, python3 and git. It writes only under a temporary
# directory and uses no network.

set -euo pipefail

script_dir="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mockup-conformance.XXXXXX")"
trap 'rm -rf "${WORK:?}"' EXIT

python3 -I -B - "$script_dir/.." "$WORK" "${BASH:-bash}" <<'PY'
import copy
import importlib.util
import json
import os
import shutil
import subprocess
import sys

tools, work, bash = os.path.abspath(sys.argv[1]), os.path.realpath(sys.argv[2]), sys.argv[3]
helper = os.path.join(tools, "mockup-conformance.sh")
spec = importlib.util.spec_from_file_location("conformance", os.path.join(tools, "mockup-conformance.py"))
unit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(unit)

passed, failed = 0, []


def check(name, actual, expected=True):
    global passed
    if actual == expected:
        passed += 1
        print("ok %s" % name)
    else:
        failed.append(name)
        print("FAIL %s: expected %r, found %r" % (name, expected, actual))


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)


def git(root, *args):
    subprocess.run(["git", "-C", root, "-c", "user.name=Test", "-c", "user.email=test@example.test",
                    "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", *args],
                   check=True, stdout=subprocess.DEVNULL)


TOKENS = {"$description": "not a token #00ff00", "color": {"text": "#1b1f24", "primary": "#2a5bd7"},
          "font": {"family": "\"Segoe UI\", sans-serif"}, "space": {"sm": "8px", "ghost": "var(--none)"}}
BLOCK = "design:\n  home: product\n  kind: design-intent\n"


def manifest(kind="design-intent", viewports=True):
    value = {
        "$kind": kind, "$status": "complete", "default_screen": "sign-in", "frame": "browser",
        "navigation": [{"label": "Main", "items": [{"screen_id": name} for name in ("sign-in", "item", "bare", "home")]}],
        "screens": [
            {"screen_id": "sign-in", "kind": "html", "route": "/sign-in",
             "states": [{"state_id": "empty", "initial": True}, {"state_id": "invalid"}]},
            {"screen_id": "item", "kind": "html", "route": "/items/:id"},
            {"screen_id": "bare", "kind": "html"},
            {"screen_id": "home", "kind": "html", "route": "/"},
        ],
    }
    if viewports:
        value["viewports"] = [{"id": "desktop", "label": "Desktop", "width": 1440, "height": 900},
                              {"id": "mobile", "label": "Mobile", "width": 393, "height": 852}]
    return "window.__MOCKUP_MANIFEST__ = %s;\n" % json.dumps(value)


def make_repo(name, block=BLOCK, at="design"):
    root = os.path.join(work, name)
    write(os.path.join(root, ".ai-dev-workflow.yaml"), "version: 1\n" + block)
    write(os.path.join(root, at, "tokens.json"), json.dumps(TOKENS))
    mirror = ("<style>:root { --color-text: #1b1f24; --color-primary: #2a5bd7; "
              "--font-family: \"Segoe UI\", sans-serif; --space-sm: 8px; --space-ghost: var(--none); }</style>")
    for app, args in (("app", {}), ("plain", {"viewports": False}), ("copy", {"kind": "reproduction"})):
        write(os.path.join(root, at, "mockups", app, "index.html"), mirror)
        write(os.path.join(root, at, "mockups", app, "mockup-manifest.js"), manifest(**args))
    write(os.path.join(root, "docs/run.smoke-test.md"), "# Runbook\n")
    git(root, "init", "-q")
    git(root, "add", "-A")
    git(root, "commit", "-qm", "base")
    return root


def step(screen="sign-in", state=None, **changes):
    value = {"mockup": "mockups/app", "screen": screen, "state": state, "route": None, "application": None,
             "instructions": None, "visible_sign": None, "test_user_named": False, "leave_out": [],
             "not_web_application": False}
    value.update(changes)
    return value


INVALID = {"state": "invalid", "instructions": "Send the empty form", "visible_sign": "The error message"}


def request(declarations, **changes):
    value = {"implementation_commit": "a" * 40, "runbook": "docs/run.smoke-test.md", "provider": "playwright_cli",
             "provider_available": True, "declarations": declarations,
             "applications": [{"name": "web", "address": "http://user:pw@127.0.0.1:8000/base/", "reason": None}]}
    value.update(changes)
    return value


counter = 0


def new_out():
    global counter
    counter += 1
    return os.path.join(work, "out%d" % counter)


def run(*args, env=None):
    done = subprocess.run([bash, helper, *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
    return done.returncode, done.stdout.decode(), done.stderr.decode()


def prepare(root, value, out=None, env=None):
    out = out or new_out()
    path = os.path.join(work, "request%d.json" % counter)
    if isinstance(value, bytes):
        with open(path, "wb") as handle:
            handle.write(value)
    else:
        write(path, value if isinstance(value, str) else json.dumps(value))
    return (out,) + run("prepare", "--request", path, "--repo-root", root, "--out", out, env=env)


def values_of(text):
    return dict(line.partition("=")[::2] for line in text.splitlines() if "=" in line)


def cases_of(out):
    with open(os.path.join(out, "run.json"), encoding="utf-8") as handle:
        names = json.load(handle)["cases"]
    found = []
    for name in names:
        with open(os.path.join(out, "cases", name + ".json"), encoding="utf-8") as handle:
            found.append(json.load(handle))
    return found


def early(value, root=None):
    """The row and reason `prepare` gives the first case."""
    out, status, _, err = prepare(root or repo, value)
    if status == 2:
        return "exit 2", err
    decided = cases_of(out)[0]["decided"]
    return (decided["row"], decided["reason"]) if decided else (None, "")


# ── Units: routes, families, tokens ─────────────────────────────────────────

for route, expected in (
        ("/", True), ("/sign-in", True), ("/#/login", True), ("/a?filter[x]=1", True), ("/a:b", True),
        ("/a?x=:id", False), ("/a?x={id}", False), ("/a?x=[id]", False), ("/#/u/:id", False),
        ("/#/a?x=<id>", False), ("//host/x", False), ("sign-in", False), ("", False), ("/u/:id", False),
        ("/u/[id]", False), ("/u/{id}/edit", False), ("/u/$id", False), ("/u/*", False), ("/u/<id>", False),
        ("/:org/:id", False), ("/sign in", False), ("https://x.test/a", False)):
    check("route %r" % route, unit.opens_as_written(route), expected)

for text, expected in (("\"Segoe UI\", sans-serif", "segoe ui"), ("'segoe ui'", "segoe ui"), ("Segoe UI", "segoe ui"),
                       ("\"A, B\", serif", "a, b"), ("", None), (" , serif", None)):
    check("family %r" % text, unit.first_family(text), expected)


def tokens(**pairs):
    return {item["name"]: item["value"] for item in unit.resolve_tokens([((key,), text) for key, text in pairs.items()])}


check("token reference", tokens(a="#2a5bd7", b="var(--a)", c="var( --b )")["c"], "#2a5bd7")
check("token reference in a list", tokens(a="8px", b="var(--a) 16px")["b"], "8px 16px")
check("token unknown, no fallback", tokens(a="var(--x)")["a"], None)
check("token unknown, fallback", tokens(a="var(--x, 4px)")["a"], "4px")
check("token nested fallback", tokens(a="var(--x, var(--b))", b="2px")["a"], "2px")
check("token cycle", tokens(a="var(--b, 1px)", b="var(--a)", c="var(--a, 9px)"), {"a": None, "b": None, "c": "9px"})
check("token text is not a reference", tokens(a="\"var(--b)\", serif", b="1px")["a"], "\"var(--b)\", serif")
check("token comment", tokens(a="8px /* var(--x) */")["a"], "8px")

# ── prepare ─────────────────────────────────────────────────────────────────

repo = make_repo("repo")
plain = make_repo("not-opted-in", block="")

# Row 1 needs no valid request, no Node and no browser (AC20).
bare_path = os.path.join(work, "bin")
os.makedirs(bare_path)
for tool in ("python3", "git", "dirname", "cat", "sed", "awk", "grep", "tr", "bash", "basename", "mktemp", "rm"):
    found = shutil.which(tool)
    if found:
        os.symlink(found, os.path.join(bare_path, tool))
out, status, text, _ = prepare(plain, "not json", env={"PATH": bare_path, "HOME": work})
check("row 1: not opted in", (status, values_of(text)["CONFORMANCE_RUN"], os.path.exists(out)), (0, "not_run", False))
out, status, text, _ = prepare(repo, request([]))
check("row 3: no declaration", (status, values_of(text)["CONFORMANCE_RUN"], os.path.exists(out)), (0, "not_run", False))

broken = make_repo("invalid", block="design:\n  home: moon\n  kind: design-intent\n")
out, status, text, _ = prepare(broken, request([step()]))
check("row 2: invalid block", (status, values_of(text)["CONFORMANCE_RUN"], cases_of(out)[0]["decided"]["row"]), (1, "stopped", 2))
status, text, _ = run("report", "--out", out)
check("row 2: reported", (status, values_of(text)["CASE_1_RESULT"], "accepted values" in text), (1, "stopped", True))
for name, item in (("screen", step("nope")), ("state", step(state="nope")), ("mockup", step(mockup="mockups/none")),
                   ("path", step(mockup="mockups/../../x"))):
    out, status, text, _ = prepare(repo, request([step(), item]))
    check("row 2: unknown %s stops the run" % name,
          (status, [case["decided"]["row"] for case in cases_of(out)]), (1, [2, 2]))

check("row 4: reproduction", early(request([step(mockup="mockups/copy")], provider="none"))[0], 4)
check("row 4: not a web application", early(request([step(not_web_application=True)], applications=[]))[0], 4)
check("row 4: other provider", early(request([step()], provider="playwright_mcp"))[0], 4)
for provider, works in (("none", True), ("", True), (None, True), ("playwright_cli", False), ("playwright_mcp", False)):
    check("row 5: provider %r %r" % (provider, works),
          early(request([step("item")], provider=provider, provider_available=works))[0], 5)

two = [{"name": "web", "address": "http://a.test", "reason": None}, {"name": "admin", "address": None, "reason": "no preview"}]
for name, value in (
        ("variable manifest route", request([step("item")])),
        ("no route", request([step("bare")])),
        ("variable step route", request([step("home", route="/u/:id")])),
        ("application not named", request([step()], applications=two)),
        ("application unknown", request([step(application="shop")], applications=two)),
        ("no instructions", request([step(state="invalid")])),
        ("no visible sign", request([step(state="invalid", instructions="Send it")])),
        ("declared change left out", request([step(leave_out=[
            {"selector": ".a", "reason": "x", "declared_change": True}])]))):
    check("row 6: %s" % name, early(value)[0], 6)
check("step route replaces a variable one", early(request([step("item", route="/items/7")]))[0], None)
check("named application", early(request([step(application="web")], applications=two))[0], None)
check("initial state needs no instructions", early(request([step(state="empty")]))[0], None)

# The kind of the declared state decides row 4 (#2408). Every other screen and
# state of these manifests is a Reproduction unless a case says otherwise.
mixed = make_repo("mixed")
REPRODUCED = (4, "the declared state is a reproduction")
COMPARED = (None, "")


def commit_kinds(file_kind, screens):
    """Give the mixed manifest these kinds: {screen: (own, {state: own})}."""
    value = json.loads(manifest().partition(" = ")[2].rstrip(";\n"))
    value["$kind"] = file_kind
    for entry in value["screens"]:
        own, states = screens.get(entry["screen_id"], ("reproduction", {}))
        for place, kind in [(entry, own)] + [(state, states.get(state["state_id"])) for state in entry.get("states", [])]:
            if kind is not None:
                place["$kind"] = kind
    write(os.path.join(mixed, "design/mockups/app/mockup-manifest.js"),
          "window.__MOCKUP_MANIFEST__ = %s;\n" % json.dumps(value))
    git(mixed, "commit", "-qam", "kinds", "--allow-empty")


for file_kind, own, state_kind, expected in (
        ("reproduction", None, "design-intent", COMPARED), ("reproduction", "design-intent", None, COMPARED),
        ("reproduction", "design-intent", "reproduction", REPRODUCED),
        ("design-intent", None, "reproduction", REPRODUCED), ("design-intent", None, None, COMPARED)):
    commit_kinds(file_kind, {"sign-in": (own, {"empty": "reproduction", "invalid": state_kind})})
    check("applied kind: %s, %s, %s" % (file_kind, own, state_kind), early(request([step(**INVALID)]), mixed), expected)
for file_kind, own, expected in (("reproduction", "design-intent", COMPARED), ("reproduction", None, REPRODUCED),
                                 ("design-intent", "reproduction", REPRODUCED), ("design-intent", None, COMPARED)):
    commit_kinds(file_kind, {"home": (own, {})})
    check("applied kind of a screen with no states: %s, %s" % (file_kind, own), early(request([step("home")]), mixed), expected)

commit_kinds("reproduction", {"sign-in": (None, {"invalid": "design-intent"})})
out, status, _, _ = prepare(mixed, request([step(**INVALID), step(state="empty")]))
cases = cases_of(out)
check("a proposal and a reproduced state in one run",
      (status, [case["decided"] and (case["decided"]["row"], case["decided"]["reason"]) for case in cases]),
      (0, [None, None, REPRODUCED, REPRODUCED]))
plain_out = prepare(repo, request([step(**INVALID)]))[0]
check("a proposal is prepared as a state of a Design intent mockup",
      json.dumps(cases[:2]).replace(out, "OUT"), json.dumps(cases_of(plain_out)).replace(plain_out, "OUT"))
check("whole screen: the initial state is a reproduction", early(request([step()]), mixed), REPRODUCED)
commit_kinds("reproduction", {"sign-in": (None, {"empty": "design-intent"})})
check("whole screen: the initial state is a proposal", early(request([step()]), mixed), COMPARED)
commit_kinds("reproduction", {"sign-in": (None, {"empty": "Design intent"})})
out, status, _, _ = prepare(mixed, request([step(**INVALID), step("home")]))
check("an invalid override stops the whole run", (status, [case["decided"]["row"] for case in cases_of(out)]), (1, [2, 2]))

good = request([step(**INVALID), step(screen="home", route="/start?key=secret", mockup="mockups/plain",
                                      leave_out=[{"selector": ".chat", "reason": "third party", "declared_change": False}])])
out, status, text, _ = prepare(repo, good)
cases = cases_of(out)
check("one case per viewport", (status, len(cases)), (0, 3))
check("mockup address", cases[1]["mockup_address"],
      "design/mockups/app/index.html#screen=sign-in&state=invalid&viewport=mobile&chrome=off")
check("implementation address", cases[1]["implementation_address"], "http://user:pw@127.0.0.1:8000/base/sign-in")
check("windows", (cases[1]["implementation_window"], cases[2]["mockup_window"]), ({"width": 393, "height": 852}, None))
check("tokens leave metadata out", [item["name"] for item in cases[0]["tokens"]],
      ["color.text", "color.primary", "font.family", "space.sm", "space.ghost"])


def strict(name, value, root=None, at=None):
    _, status, text, err = prepare(root or repo, value, out=at)
    check("exit 2: %s" % name, (status, text, bool(err)), (2, "", True))


def changed(change):
    value = copy.deepcopy(good)
    change(value)
    return value


strict("unknown key", changed(lambda v: v.update(extra=1)))
strict("missing key", changed(lambda v: v["declarations"][0].pop("route")))
strict("null for text", changed(lambda v: v["declarations"][0].update(screen=None)))
strict("wrong type", changed(lambda v: v["declarations"][0].update(test_user_named="no")))
strict("listed twice", changed(lambda v: v["declarations"].append(v["declarations"][0])))
strict("declared_change missing", changed(lambda v: v["declarations"][1]["leave_out"][0].pop("declared_change")))
strict("not JSON", "{")
strict("repeated key", '{"runbook": null, "runbook": null}')
strict("not UTF-8", b"\xff{}")
strict("short commit", changed(lambda v: v.update(implementation_commit="abc")))
strict("base address with a query", changed(lambda v: v["applications"][0].update(address="http://a.test/?x=1")))
strict("base address with a fragment", changed(lambda v: v["applications"][0].update(address="http://a.test/#x")))
strict("no reason for a missing address", changed(lambda v: v["applications"][0].update(address=None)))
strict("runbook missing", changed(lambda v: v.update(runbook="docs/none.md")))
strict("folder in use", good, at=out)
write(os.path.join(repo, "design/new.txt"), "x")
strict("uncommitted design tree", good)
os.remove(os.path.join(repo, "design/new.txt"))
exclude = os.path.join(repo, ".git/info/exclude")
write(exclude, "*.local\n.DS_Store\n")
write(os.path.join(repo, "design/mockups/app/a.local"), "x")
strict("ignored file among the mockups", good)
os.remove(os.path.join(repo, "design/mockups/app/a.local"))
# With the repository as the design root, ordinary ignored files stop nothing.
flat = make_repo("flat", BLOCK + "  root: .\n", at="")
write(os.path.join(flat, ".git/info/exclude"), "node_modules/\n*.local\n.DS_Store\n")
for name in ("node_modules/pkg/index.js", "settings.local", "mockups/.DS_Store"):
    write(os.path.join(flat, name), "x")
check("root .: ignored files outside the mockups", prepare(flat, good)[1], 0)
write(os.path.join(flat, "mockups/app/a.local"), "x")
strict("root .: ignored file among the mockups", good, root=flat)
os.remove(os.path.join(flat, "mockups/app/a.local"))
write(os.path.join(flat, "new.txt"), "x")
strict("root .: file in no commit", good, root=flat)
write(os.path.join(repo, "docs/run.smoke-test.md"), "# Changed\n")
strict("uncommitted runbook", good)
git(repo, "checkout", "-q", "--", "docs")
for args in ((), ("nope",), ("prepare",), ("report",), ("report", "--out", os.path.join(work, "none")),
             ("report", "--out", "a", "--out", "b")):
    status, text, _ = run(*args)
    check("exit 2: arguments %r" % (args[:2],), (status, text), (2, ""))

# A helper copied without its siblings cannot run: an environment error, never a result.
alone = os.path.join(work, "alone")
os.makedirs(alone)
for name in ("mockup-conformance.sh", "mockup-conformance.py"):
    shutil.copy(os.path.join(os.path.dirname(helper), name), alone)
for args in (("report", "--out", alone), ("prepare", "--request", "x", "--repo-root", repo, "--out", new_out())):
    done = subprocess.run([bash, os.path.join(alone, "mockup-conformance.sh"), *args], stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE)
    check("exit 2: %s without the sibling files" % args[0], (done.returncode, done.stdout, bool(done.stderr)), (2, b"", True))

# ── report ──────────────────────────────────────────────────────────────────

out, _, _, _ = prepare(repo, request([dict(step(**INVALID), leave_out=[
    {"selector": ".chat", "reason": "third party", "declared_change": False}])]))
both = cases_of(out)
case = both[1]
# Only the mobile case is under test; the desktop one always conforms.


def color(name, prop, rgba, text, label="p"):
    return {"element": 1, "label": label, "property": prop, "name": name, "kind": "color", "rgba": rgba, "text": text, "em": 16}


def length(name, prop, px, label="p", **more):
    return dict({"element": 1, "label": label, "property": prop, "name": name, "kind": "length",
                 "parts": [{"px": px}], "text": "%gpx" % px, "em": 16}, **more)


def reading(of):
    size = {"width": of["viewport"]["width"], "height": of["viewport"]["height"]}
    return {
        "version": 1, "case_id": of["case_id"],
        "mockup": {
            "status": "read", "error": "", "window": size, "product": dict(size),
            "attributes": {"ready": "1", "error": None, "screen": "sign-in", "state": "invalid",
                           "viewport": of["viewport"]["id"], "chrome": "off"},
            "capture": dict(size, file=of["mockup_capture"]),
            "values": [length("padding-right", "padding", 64)],
            "marks": [{"type": "text", "text": "Sign in", "place": "h1"}, {"type": "button", "text": "Continue", "place": "button"}],
        },
        "implementation": {
            "status": "read", "error": "", "compared": True, "address": "http://127.0.0.1:8000/base/sign-in",
            "window": size, "capture": dict(size, file=of["implementation_capture"]),
            "values": [length("padding-top", "padding", 8), color("color", "text color", [27 / 255, 31 / 255, 36 / 255, 1], "rgb(27, 31, 36)")],
            "texts": ["SIGN   in", "Continue now"], "controls": [{"type": "button", "name": "continue"}],
            "left_out": [{"selector": ".chat", "matched": 1, "error": ""}], "frames": [],
            "tokens": [{"kind": "color", "rgba": [27 / 255, 31 / 255, 36 / 255, 1]}, {"kind": "color", "rgba": [42 / 255, 91 / 255, 215 / 255, 1]},
                       {"kind": "other"}, {"kind": "length", "items": [{"px": 8}, {"percent": 50}, {"em": {"16": 24}}]}, {"kind": "other"}],
        },
    }


REACHED = {"outcome": "reached", "detail": ""}
for of in both:
    for key in ("mockup_capture", "implementation_capture"):
        write(of[key], "image")


def result(change=None, outcome=REACHED, of=case, keep=False):
    for each in both:
        write(each["reading_file"], json.dumps(reading(each)))
        write(each["outcome_file"], json.dumps(REACHED))
    value = reading(of)
    if change:
        change(value)
    write(of["reading_file"], json.dumps(value))
    if outcome is None:
        os.remove(of["outcome_file"])
    else:
        write(of["outcome_file"], outcome if isinstance(outcome, str) else json.dumps(outcome))
    status, text, err = run("report", "--out", out)
    if status == 2:
        return {"row": "exit 2", "text": err}
    with open(os.path.join(out, "results.json"), encoding="utf-8") as handle:
        found = json.load(handle)[both.index(of)]
    return dict(found, status=status, text=text)


def setter(path, value):
    def change(target):
        for key in path[:-1]:
            target = target[key]
        target[path[-1]] = value
    return change


fine = result()
check("row 13: conforms", (fine["row"], fine["status"], fine["findings"]), (13, 0, []))
check("report: both commits and the address, without user information",
      "**Conformance**: implementation `%s`, design tree `%s`, application `http://127.0.0.1:8000/base/`"
      % ("a" * 40, subprocess.run(["git", "-C", repo, "rev-parse", "HEAD"], stdout=subprocess.PIPE).stdout.decode().strip())
      in fine["text"])
check("report: no password", "pw@" in fine["text"], False)
check("report: parts left out", "- Left out: .chat (third party)" in fine["text"])
check("report: token without a value", "Observation: token space.ghost has no value" in fine["text"])
check("report: totals", values_of(fine["text"])["TOTAL_CONFORMS"], "2")


def outcome(kind, **more):
    return dict({"outcome": kind, "detail": "why"}, **more)


def row(name, expected, change=None, outcome=REACHED, contains=""):
    found = result(change, outcome)
    check(name, (found["row"], contains in found["text"], found.get("status")), (expected, True, 0 if expected == 13 else 1))
    return found


wrong_mockup = setter(["mockup", "attributes", "state"], "empty")
row("row 7: another state", 7, wrong_mockup)
row("row 7: page error", 7, setter(["mockup", "attributes", "error"], "frame-timeout"))
row("row 7: not ready", 7, setter(["mockup", "attributes", "ready"], None))
row("row 7: controls on", 7, setter(["mockup", "attributes", "chrome"], "on"))
row("row 7 before row 8", 7, wrong_mockup, outcome("missing_prerequisite"))
row("row 6 before row 7: sign-in page, no user named", 6, wrong_mockup, outcome("sign_in_page", session=False))
row("row 8: missing data although the page opened", 8, None, outcome("missing_prerequisite"), "Skipped")
row("row 9: no such route", 9, None, outcome("route_not_found"))
row("row 10: error page", 10, None, outcome("application_error"), "- the page shows an error: why")
row("row 10: sign not shown", 10, None, outcome("sign_not_shown"))
row("row 11: no outcome", 11, None, None)
row("row 11: unknown outcome", 11, None, outcome("fine"))
row("row 11: no detail", 11, None, {"outcome": "route_not_found", "detail": " "})
row("row 6: sign-in page with a session, no user named", 6, None, outcome("sign_in_page", session=True))
row("row 11: outcome not JSON", 11, None, "{")
row("row 11: implementation not read", 11, setter(["implementation"], None))
row("row 11: failed reading", 11, setter(["implementation", "status"], "failed"))
row("row 11: other window size", 11, setter(["implementation", "window", "width"], 400))
row("row 11: other capture size", 11, setter(["implementation", "capture", "height"], 851))
row("row 11: other product size", 11, setter(["mockup", "product", "width"], 400))
row("row 11: missing token", 11, lambda v: v["implementation"]["tokens"].pop())
row("row 11: missing field", 11, lambda v: v["implementation"].pop("controls"))
row("row 11: another case's reading", 11, setter(["case_id"], "x"))
row("row 11: selector refused", 11, setter(["implementation", "left_out", 0, "error"], "not accepted"))
found = result(lambda v: (setter(["implementation", "capture", "height"], 1)(v), setter(["implementation", "controls"], [])(v)))
check("row 11 lists the findings made", (found["row"], len(found["findings"])), (11, 1))
failed_mockup = setter(["mockup", "attributes"], None)
row("mockup reading failed: row 11 before row 8", 11, failed_mockup, outcome("missing_prerequisite"))
row("mockup reading failed: row 6 still applies", 6, failed_mockup, outcome("sign_in_page", session=False))
result()
os.remove(case["reading_file"])
status, text, _ = run("report", "--out", out)
check("row 11: no reading", (status, values_of(text)["CASE_2_ROW"]), (1, "11"))
result()
os.remove(case["implementation_capture"])
status, text, _ = run("report", "--out", out)
check("row 11: no capture file", values_of(text)["CASE_2_ROW"], "11")
write(case["implementation_capture"], "image")


def values(*items):
    return lambda v: v["implementation"]["values"].extend(items)


found = row("row 12: colour", 12, values(color("background-color", "background", [0.2, 0.4, 1, 1], "rgb(51, 102, 255)", 'button "Continue"')))
check("finding text", found["findings"], ['button "Continue", background #3366ff matches no token'])
row("colour with another alpha", 12, values(color("color", "text color", [27 / 255, 31 / 255, 36 / 255, 0.5], "rgba(27, 31, 36, 0.5)")))
row("colour within half a step", 13, values(color("color", "text color", [27.4 / 255, 31 / 255, 36 / 255, 1], "x")))
row("colour one step away", 12, values(color("color", "text color", [28 / 255, 31 / 255, 36 / 255, 1], "x")))
row("length outside", 12, values(length("padding-left", "padding", 13)))
row("length in em", 13, values(length("padding-left", "padding", 24)))
found = row("mockup value on another side", 13, values(length("padding-left", "padding", 64)))
check("observation text", "p, padding (left) 64px matches no token; the mockup uses it" in found["observations"])
row("mockup value of another property", 12, values(length("margin-left", "margin", 64)))
row("percent radius token", 13, values(dict(length("border-top-left-radius", "corner radius", 1), parts=[{"percent": 50}])))
row("percent is not pixels", 12, values(length("border-top-left-radius", "corner radius", 50)))
family = {"element": 1, "label": "p", "property": "font family", "name": "font-family", "kind": "family", "em": 16}
row("family token", 13, values(dict(family, text="'segoe ui', serif")))
row("family outside", 12, values(dict(family, text="Georgia, serif")))
row("value of an unknown kind", 11, values(dict(family, text="x", kind="new")))
found = row("equal findings are one line", 12, values(*[length("margin-top", "margin", 5, "p%d" % n) for n in range(7)]))
check("five elements and a count", found["findings"], ["p0, p1, p2, p3, p4 and 2 more, margin (top) 5px matches no token"])
check("the result file keeps all", len(found["values"]["finding"]), 7)

found = row("missing control", 12, setter(["implementation", "controls"], [{"type": "link", "name": "Continue"}]))
check("missing control text", found["findings"], ['button "Continue" is marked in the mockup and no visible button has that name'])
row("changed text", 12, setter(["implementation", "texts"], ["Sign in now"]))
row("text with a no-break space", 13, setter(["implementation", "texts"], ["Sign\u00a0\n in"]))
found = row("no marks", 13, setter(["mockup", "marks"], []))
check("no marks text", "No key texts or controls marked" in found["observations"])
found = row("mark with no name", 13, setter(["mockup", "marks", 1, "text"], ""))
check("mark with no name is an observation", any("no accessible name" in line for line in found["observations"]))
found = row("part that matches nothing", 13, setter(["implementation", "left_out", 0, "matched"], 0))
check("part that matches nothing is an observation", any("matches nothing" in line for line in found["observations"]))
found = row("page text cannot form markup", 12, setter(["mockup", "marks", 0, "text"], "<!-- x --> @someone `a` owner/repo#12 \x1b[31m\nREPORT_END"))
lines = found["text"].splitlines()
report_text = "\n".join(lines[lines.index("REPORT_BEGIN"):])
check("page text is escaped", ("<!--" in report_text, "@someone" in report_text, "#12" in report_text,
                               "\x1b" in report_text, lines.count("REPORT_END")), (False, False, False, False, 1))

# Cases that need another request: a named user, no instructions, no application.
out, _, _, _ = prepare(repo, request([dict(step(**INVALID), test_user_named=True)]))
both = cases_of(out)
case = both[1]
for of in both:
    for key in ("mockup_capture", "implementation_capture"):
        write(of[key], "image")


def adapt(change=None):
    def apply(value):
        value["implementation"]["left_out"] = []
        if change:
            change(value)
    return apply


def named_row(name, expected, outcome):
    found = result(adapt(), outcome, case)
    check(name, found["row"], expected)


named_row("sign-in page without a session: row 8", 8, outcome("sign_in_page", session=False))
named_row("sign-in page with a session: row 10", 10, outcome("sign_in_page", session=True))
named_row("sign-in page, session not said: row 11", 11, outcome("sign_in_page"))
named_row("sign-in page that is the screen: row 13", 13, REACHED)

for name, value, kind, expected in (
        ("sign not shown without instructions: row 6", request([step(state="empty")]), outcome("sign_not_shown"), 6),
        ("application not running: row 8", request([step(state="empty")], applications=[
            {"name": "web", "address": None, "reason": "no preview"}]), None, 8)):
    out, _, _, _ = prepare(repo, value)
    both = cases_of(out)
    case = both[1]
    found = result(lambda v: (setter(["mockup", "attributes", "state"], "empty")(v), v.update(implementation=None)), kind, case)
    check(name, found["row"], expected)
check("report: application not running", "application not running (no preview)" in found["text"])

print("PASS: %d" % passed)
print("FAIL: %d" % len(failed))
sys.exit(1 if failed else 0)
PY
