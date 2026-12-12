#!/usr/bin/env python3
"""Stub `gh` for test-model-used-section.sh (#2111). Never calls GitHub.

State lives in the JSON file named by STUB_STATE and is shared by every
process (guarded by an flock), so several helper invocations can run against
one simulated PR. STUB_TAG names the calling process ("A" by default).

State keys:
  repo            "owner/name" served by `gh repo view`
  opening         PR body when the edit history is empty
  revisions       [{id, editedAt, text}] oldest first (the edit history)
  first_edit_single  when true, a first edit on an empty history adds one node
                  (by default it adds the opening body and the new text, as
                  GitHub does)
  events          [{tag, kind, n, phase: before|after, action}] where action is
                  {inject: text, id?, same_second?} | {wait: file} | {touch: file}
  view_overrides  {tag: [text|null, ...]} consumed per `pr view` call
  hide_newest     {tag: [k, ...]} consumed per history page read
  truncate_page   keep only this many newest nodes on a page
  force_has_next  hasNextPage value when set
  swap_first_two  serve the two newest nodes in the wrong order
  null_ids        node ids whose diff is null
  patch_tags      tags whose written revisions are served as a patch, not text
  fail_kinds      call kinds that exit 1
Call kinds: repo_view, head, page, view, edit. Every call is logged in `calls`.
"""

from __future__ import annotations

import datetime as dt
import fcntl
import json
import os
import sys
import time
from pathlib import Path

STATE = Path(os.environ["STUB_STATE"])
TAG = os.environ.get("STUB_TAG", "A")
BASE = dt.datetime(2026, 12, 11, 10, 0, 0, tzinfo=dt.timezone.utc)


def load() -> dict:
    return json.loads(STATE.read_text())


def save(state: dict) -> None:
    STATE.write_text(json.dumps(state))


def stamp(state: dict, same_second: bool = False) -> str:
    if not same_second:
        state["clock"] = state.get("clock", 0) + 2
    return (BASE + dt.timedelta(seconds=state.get("clock", 0))).strftime("%Y-%m-%dT%H:%M:%SZ")


def new_revision(state: dict, text: str, author: str, rev_id: str | None = None, same_second: bool = False) -> None:
    state["seq"] = state.get("seq", 0) + 1
    state["revisions"].append({
        "id": rev_id or f"UCE_{state['seq']}",
        "editedAt": stamp(state, same_second),
        "text": text,
        "author": author,
    })


def live(state: dict) -> str:
    return state["revisions"][-1]["text"] if state["revisions"] else state.get("opening", "")


def classify(argv: list[str]) -> str:
    if argv[:2] == ["repo", "view"]:
        return "repo_view"
    if argv[:2] == ["api", "graphql"]:
        query = next((a for a in argv if a.startswith("query=")), "")
        return "head" if "first: 1)" in query else "page"
    if argv[:2] == ["pr", "view"]:
        return "view"
    if argv[:2] == ["pr", "edit"]:
        return "edit"
    return "other"


def run_events(state: dict, kind: str, n: int, phase: str) -> list[str]:
    waits: list[str] = []
    for event in state.get("events", []):
        if event.get("tag", "A") != TAG or event["kind"] != kind or event["n"] != n or event["phase"] != phase:
            continue
        action = event["action"]
        if "inject" in action:
            new_revision(state, action["inject"], "other", action.get("id"), action.get("same_second", False))
        elif "touch" in action:
            Path(action["touch"]).touch()
        elif "wait" in action:
            waits.append(action["wait"])
    return waits


def wait_for(files: list[str]) -> None:
    deadline = time.time() + 20
    for name in files:
        while not Path(name).exists():
            if time.time() > deadline:
                sys.exit("stub: barrier timeout waiting for " + name)
            time.sleep(0.02)


def with_lock(fn):
    lock = open(str(STATE) + ".lock", "w")
    fcntl.flock(lock, fcntl.LOCK_EX)
    try:
        state = load()
        result = fn(state)
        save(state)
        return result
    finally:
        fcntl.flock(lock, fcntl.LOCK_UN)
        lock.close()


def main(argv: list[str]) -> int:
    kind = classify(argv)

    def begin(state: dict):
        counters = state.setdefault("counters", {}).setdefault(TAG, {})
        counters[kind] = counters.get(kind, 0) + 1
        state.setdefault("calls", []).append({"tag": TAG, "kind": kind, "argv": argv})
        return counters[kind], run_events(state, kind, counters[kind], "before")

    n, waits = with_lock(begin)
    wait_for(waits)

    def act(state: dict):
        if kind in state.get("fail_kinds", []):
            return 1, "", "stub: simulated gh failure"
        if kind == "repo_view":
            owner, _, name = state["repo"].partition("/")
            return 0, json.dumps({"owner": {"login": owner}, "name": name}), ""
        if kind == "view":
            overrides = state.setdefault("view_overrides", {}).get(TAG, [])
            body = live(state)
            if overrides:
                override = overrides.pop(0)
                if override is not None:
                    body = override
            return 0, json.dumps({"body": body}), ""
        if kind == "edit":
            path = argv[argv.index("--body-file") + 1]
            text = Path(path).read_text()
            if not state["revisions"] and not state.get("first_edit_single"):
                new_revision(state, state.get("opening", ""), "opening")
            new_revision(state, text, TAG)
            return 0, "", ""
        if kind in ("head", "page"):
            nodes = []
            for rev in reversed(state["revisions"]):
                diff = rev["text"]
                if rev["id"] in state.get("null_ids", []):
                    diff = None
                elif rev["author"] in state.get("patch_tags", []):
                    diff = "@@ -1 +1 @@\n-old\n+new\n"
                nodes.append({"id": rev["id"], "editedAt": rev["editedAt"], "diff": diff})
            if kind == "head":
                return 0, json.dumps({"data": {"repository": {"pullRequest": {"userContentEdits": {
                    "nodes": [{"id": x["id"], "editedAt": x["editedAt"]} for x in nodes[:1]]}}}}}), ""
            hide = state.setdefault("hide_newest", {}).get(TAG, [])
            if hide:
                nodes = nodes[hide.pop(0):]
            if state.get("swap_first_two") and len(nodes) >= 2:
                nodes[0], nodes[1] = nodes[1], nodes[0]
            limit = state.get("truncate_page", 21)
            has_next = len(nodes) > limit
            nodes = nodes[:limit]
            if "force_has_next" in state:
                has_next = state["force_has_next"]
            return 0, json.dumps({"data": {"repository": {"pullRequest": {"userContentEdits": {
                "pageInfo": {"hasNextPage": has_next}, "nodes": nodes}}}}}), ""
        return 1, "", f"stub: unsupported gh call {argv}"

    code, out, err = with_lock(act)

    def finish(state: dict):
        return run_events(state, kind, n, "after")

    wait_for(with_lock(finish))
    if out:
        sys.stdout.write(out)
    if err:
        sys.stderr.write(err + "\n")
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
