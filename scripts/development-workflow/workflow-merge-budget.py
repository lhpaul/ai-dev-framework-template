#!/usr/bin/env python3
"""Invocation-scoped heuristic admission and durable merge recovery.

GitHub quota is not reserved. The journal protects execution bookkeeping only.
All external evidence is fetched by gh (or the existing trusted Linear bridge).
"""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
import fcntl
from functools import cmp_to_key
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time
import uuid
from urllib.parse import quote

SCRIPT = Path(__file__).resolve().parent
SCHEMA = 1
# Longest wait for a finished mutation's exited descendants to be reaped.
GROUP_TEARDOWN_SECONDS = 10
TERMINAL = {"Deferred", "Waiting", "Interrupted", "Completed"}
PHASES = {"audit", "local_merge", "base_push", "merge_api", "merge_verify",
          "remote_delete", "local_cleanup", "issue_close", "tracker", "cleanup",
          "recheck", "hold", "policy_skip", "publication", "release_stamp", "release_finalize"}


PR_QUERY = """query MergeBudgetPR($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      number state headRefName headRefOid baseRefName isInMergeQueue
      autoMergeRequest { enabledAt }
      mergeCommit { oid }
    }
  }
}"""


class Stop(RuntimeError):
    def __init__(self, reason, evidence=None):
        super().__init__(reason)
        self.evidence = evidence



def pairs(values):
    result = {}
    for key, value in values:
        if key in result:
            raise Stop("duplicate JSON key: " + key)
        result[key] = value
    return result


def decode(text):
    try:
        return json.loads(text, object_pairs_hook=pairs,
                          parse_constant=lambda value: (_ for _ in ()).throw(Stop("nonfinite JSON")))
    except (ValueError, TypeError) as exc:
        raise Stop("unreadable JSON evidence") from exc


def inner_reason(stderr):
    """Return a nested helper's own Stop reason from its last stderr JSON line, if any."""
    for line in reversed((stderr or "").strip().splitlines()):
        try:
            value = json.loads(line)
        except ValueError:
            continue
        if isinstance(value, dict) and isinstance(value.get("reason"), str) and value["reason"].strip():
            return " ".join(value["reason"].split())[:300]
        return None
    return None


def execute(argv, cwd=None, env=None, answers=(0,)):
    """Run a command whose exit codes in `answers` are results; any other is a failure."""
    result = subprocess.run(argv, cwd=cwd, env=env, text=True, capture_output=True)
    if result.returncode not in answers:
        # Error wording is diagnostic, never an input to state classification.
        message = "external evidence unavailable (exit %s)" % result.returncode
        evidence = {"exitCode": result.returncode, "stderrPresent": bool(result.stderr), "source": Path(argv[0]).name}
        reason = inner_reason(result.stderr)
        if reason:
            message += ": " + reason
            evidence["reason"] = reason
        raise Stop(message, evidence)
    return result


def call(argv, cwd=None, env=None):
    return execute(argv, cwd, env).stdout.strip()


def asks(argv):
    """Ask git a yes/no question it answers by exit code: 0 is yes, 1 is no."""
    return execute(argv, answers=(0, 1)).returncode == 0


def gh(*argv, cwd=None):
    result = subprocess.run(["gh", *map(str, argv)], cwd=cwd, text=True, capture_output=True)
    if result.returncode:
        evidence = {"exitCode": result.returncode, "stderrPresent": bool(result.stderr), "source": "gh"}
        try:
            parsed = decode(result.stdout)
            if isinstance(parsed, dict):
                for field in ("errors", "message", "status"):
                    if field in parsed:
                        evidence[field] = parsed[field]
        except Stop:
            pass
        raise Stop("external GitHub evidence unavailable", evidence)
    value = decode(result.stdout)
    if isinstance(value, dict) and value.get("errors"):
        raise Stop("partial/error GitHub evidence", {"errors": value["errors"]})
    return value


def integer(value, name, positive=False):
    if isinstance(value, str) and re.fullmatch(r"[0-9]+", value):
        value = int(value)
    if type(value) is not int or value < (1 if positive else 0):
        raise Stop("invalid " + name)
    return value


def repo(value):
    if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", value):
        raise Stop("unresolved repository identity")
    return value.lower()


def now():
    return datetime.now(timezone.utc).isoformat()



def timestamp(value):
    if not isinstance(value, str):
        raise Stop("provider observation time unavailable")
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError as exc:
        raise Stop("malformed provider observation time") from exc
    if parsed.tzinfo is None or parsed.utcoffset() is None:
        raise Stop("provider observation time must include UTC offset")
    return parsed.astimezone(timezone.utc)


def newer(observed, *cutoffs):
    try:
        value = timestamp(observed)
        return value <= datetime.now(timezone.utc) and all(value > timestamp(cutoff) for cutoff in cutoffs if cutoff)
    except Stop:
        return False


def root(path):
    return Path(call(["git", "-C", str(path), "rev-parse", "--show-toplevel"])).resolve()


def common(path):
    value = Path(call(["git", "-C", str(path), "rev-parse", "--git-common-dir"]))
    return (value if value.is_absolute() else Path(path) / value).resolve()


def config(path):
    spec = importlib.util.spec_from_file_location("merge_budget_config", SCRIPT / "workflow-config-resolver.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    try:
        shared, local, _, _ = module.load_configs(Path(path))
    except (ValueError, OSError, module.ConfigError) as exc:
        raise Stop("owning configuration unreadable") from exc
    return shared, local


def reserve(path, override):
    shared, local = config(path)
    selected = 1000
    for source in (shared, local):
        if "merge_budget" in source:
            section = source["merge_budget"]
            if not isinstance(section, dict):
                raise Stop("invalid merge_budget configuration")
            if "graphql_reserve" in section:
                selected = section["graphql_reserve"]
    if override is not None:
        selected = override
    return integer(selected, "resolved reserve")


def budget():
    response = gh("api", "rate_limit")
    resources = response.get("resources") if isinstance(response, dict) else None
    value = resources.get("graphql") if isinstance(resources, dict) else None
    if not isinstance(value, dict):
        raise Stop("GraphQL quota unavailable; REST core is not a substitute")
    readable = {k: value.get(k) for k in ("remaining", "reset", "limit")}
    for field in ("remaining", "reset", "limit"):
        if type(value.get(field)) is not int or value[field] < 0:
            raise Stop("malformed GraphQL quota " + field, readable)
    if value["limit"] <= 0 or value["remaining"] > value["limit"] or value["reset"] <= time.time():
        raise Stop("inconsistent GraphQL quota window", readable)
    return {**{k: value[k] for k in ("remaining", "reset", "limit")}, "observedAt": now()}



def checkout_repo(path):
    environment = dict(os.environ)
    environment.pop("GH_REPO", None)
    evidence = decode(call(["gh", "repo", "view", "--json", "nameWithOwner"], cwd=path, env=environment))
    if not isinstance(evidence, dict):
        raise Stop("checkout repository identity unavailable")
    return repo(evidence.get("nameWithOwner"))


def pr_read(target):
    owner, name = target["repo"].split("/")
    response = gh("api", "graphql", "-f", "owner=" + owner, "-f", "name=" + name,
                  "-F", "number=" + str(target["pr"]), "-f", "query=" + PR_QUERY)
    data = response.get("data") if isinstance(response, dict) else None
    repository = data.get("repository") if isinstance(data, dict) else None
    value = repository.get("pullRequest") if isinstance(repository, dict) else None
    if not isinstance(value, dict) or type(value.get("number")) is not int or value.get("number") != target["pr"] or value.get("state") not in {"OPEN", "CLOSED", "MERGED"}:
        raise Stop("PR live identity/state unavailable")
    if not isinstance(value.get("headRefName"), str) or not value["headRefName"] or not isinstance(value.get("headRefOid"), str) or not re.fullmatch(r"[0-9a-f]{40}", value["headRefOid"]):
        raise Stop("PR head identity unavailable")
    if "autoMergeRequest" not in value or type(value.get("isInMergeQueue")) is not bool or (value.get("autoMergeRequest") is not None and not isinstance(value["autoMergeRequest"], dict)):
        raise Stop("PR queue evidence unavailable")
    if isinstance(value.get("autoMergeRequest"), dict):
        timestamp(value["autoMergeRequest"].get("enabledAt"))
    if value.get("baseRefName") != target["base"]:
        raise Stop("selected PR base changed")
    if value["state"] != "MERGED" and value.get("headRefOid") != target["head"]:
        raise Stop("selected reviewed PR head changed")
    return value


def inspect(target, owner):
    argv = ["bash", str(SCRIPT / "post-merge-cleanup.sh"), "--inspect-targets",
            "--repo-root", str(owner), "--cleanup-repo-root", target["root"]]
    if common(owner) != common(target["root"]):
        resolver = str(SCRIPT / "workflow-config-resolver.py")
        names = decode(call([sys.executable, resolver, "list-product-repos", "--repo-root", str(owner), "--json"]))
        if not isinstance(names, list):
            raise Stop("owning hub product identities unavailable")
        matches = []
        for name in names:
            resolved = decode(call([sys.executable, resolver, "resolve", "--repo-root", str(owner), "--repo", name, "--json"]))
            if str(resolved.get("TARGET_GITHUB_REPO", "")).lower() == target["repo"].lower():
                matches.append(name)
        if len(matches) != 1:
            raise Stop("selected checkout has no unique owning hub product route")
        argv += ["--repo", matches[0]]
    environment = dict(os.environ)
    environment.pop("GH_REPO", None)
    environment.pop("WORKFLOW_TARGET_GITHUB_REPO", None)
    response = decode(call([*argv, "--pr", str(target["pr"]), "--base", target["base"], target["branch"]], env=environment))
    if not isinstance(response, dict) or not isinstance(response.get("issues"), list):
        raise Stop("owned cleanup target projection unavailable")
    for issue in response["issues"]:
        if isinstance(issue, dict) and issue.get("repo"):
            issue["repo"] = repo(issue["repo"])
    return response


RELEASE_ITEMS_QUERY = """query ReleaseBudgetItems($projectId: ID!, $after: String) {
  node(id: $projectId) {
    ... on ProjectV2 {
      items(first: 100, after: $after, archivedStates: [ARCHIVED, NOT_ARCHIVED]) {
        nodes {
          content { __typename ... on Issue { number state stateReason repository { nameWithOwner } } }
          status: fieldValueByName(name: "Status") {
            ... on ProjectV2ItemFieldSingleSelectValue { name }
          }
        }
        pageInfo { hasNextPage endCursor }
      }
    }
  }
}"""

RELEASE_CLOSERS_QUERY = """query ReleaseBudgetClosers($owner: String!, $name: String!, $number: Int!, $after: String) {
  repository(owner: $owner, name: $name) {
    issue(number: $number) {
      timelineItems(first: 100, after: $after, itemTypes: [CLOSED_EVENT, CROSS_REFERENCED_EVENT]) {
        nodes {
          __typename
          ... on CrossReferencedEvent {
            source {
              __typename
              ... on PullRequest { number merged repository { nameWithOwner } mergeCommit { oid } }
            }
          }
          ... on ClosedEvent {
            closer {
              __typename
              ... on PullRequest { number merged repository { nameWithOwner } mergeCommit { oid } }
            }
          }
        }
        pageInfo { hasNextPage endCursor }
      }
    }
  }
}"""

RELEASE_TRACKER_QUERY = """query ReleaseBudgetTracker($owner: String!, $repo: String!, $issueNumber: Int!, $after: String) {
  repository(owner: $owner, name: $repo) {
    issue(number: $issueNumber) {
      projectItems(first: 100, after: $after, includeArchived: true) {
        nodes {
          project { id }
          status: fieldValueByName(name: "Status") {
            ... on ProjectV2ItemFieldSingleSelectValue { name }
          }
        }
        pageInfo { hasNextPage endCursor }
      }
    }
  }
}"""


def release_pages(query, variables, connection, limit):
    """Never turn missing pages, partial responses or cursor cycles into empty scope."""
    cursor, seen = None, set()
    for _ in range(limit):
        argv = ["api", "graphql", "-f", "query=" + query]
        for key, value in variables.items():
            argv += ["-F" if type(value) is int else "-f", key + "=" + str(value)]
        if cursor is not None:
            argv += ["-f", "after=" + cursor]
        response = gh(*argv)
        try:
            page = connection(response["data"])
        except (KeyError, TypeError) as exc:
            raise Stop("release scope connection unavailable") from exc
        if (not isinstance(page, dict) or not isinstance(page.get("nodes"), list)
                or not isinstance(page.get("pageInfo"), dict)
                or type(page["pageInfo"].get("hasNextPage")) is not bool):
            raise Stop("malformed release scope page")
        yield page["nodes"]
        if not page["pageInfo"]["hasNextPage"]:
            return
        cursor = page["pageInfo"].get("endCursor")
        if not isinstance(cursor, str) or not cursor or cursor in seen:
            raise Stop("release scope pagination cursor unavailable or repeated")
        seen.add(cursor)
    raise Stop("release scope pagination truncated")


def release_ancestor(checkout, commit, head):
    if not isinstance(commit, str) or not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise Stop("release membership merge commit unavailable")
    result = subprocess.run(["git", "-C", str(checkout), "merge-base", "--is-ancestor", commit, head], capture_output=True)
    if result.returncode not in {0, 1}:
        raise Stop("release membership ancestry unavailable")
    return result.returncode == 0


def release_omitted(checkout, head, issue_repo, release_repo, project_id, merged_status, known, excluded=None):
    candidates, not_planned, read_cost = set(), set(), 0
    for nodes in release_pages(RELEASE_ITEMS_QUERY, {"projectId": project_id}, lambda data: data["node"]["items"], 500):
        read_cost += 1
        for node in nodes:
            if not isinstance(node, dict) or "status" not in node or "content" not in node:
                raise Stop("release project item evidence unavailable")
            status = node["status"]
            if status is not None and (not isinstance(status, dict) or not isinstance(status.get("name"), str)):
                raise Stop("release project status evidence malformed")
            if not status or status["name"] != merged_status:
                continue
            content = node["content"]
            if not isinstance(content, dict) or not isinstance(content.get("__typename"), str):
                raise Stop("Merged item content unavailable")
            if content["__typename"] != "Issue":
                continue
            number = str(integer(content.get("number"), "release candidate issue", True))
            owning_repo = content.get("repository")
            if not isinstance(owning_repo, dict):
                raise Stop("release candidate repository unavailable")
            if repo(owning_repo.get("nameWithOwner")) == issue_repo and number not in known:
                candidates.add(number)
                # #1952: an issue closed as not planned can be left in Merged
                # (for example on a board without a Cancelled option).
                if content.get("state") == "CLOSED" and content.get("stateReason") == "NOT_PLANNED":
                    not_planned.add(number)
    owner, name = issue_repo.split("/")
    included = []
    for number in sorted(candidates, key=int):
        commits = set()
        unrelated = False
        for nodes in release_pages(RELEASE_CLOSERS_QUERY, {"owner": owner, "name": name, "number": int(number)},
                                   lambda data: data["repository"]["issue"]["timelineItems"], 20):
            read_cost += 1
            for node in nodes:
                if not isinstance(node, dict) or node.get("__typename") not in {"ClosedEvent", "CrossReferencedEvent"}:
                    raise Stop("release closing evidence malformed")
                edge = "closer" if node["__typename"] == "ClosedEvent" else "source"
                if edge not in node:
                    raise Stop("release closing/reference source unavailable")
                closer = node[edge]
                if closer is None:
                    continue
                if not isinstance(closer, dict) or not isinstance(closer.get("__typename"), str):
                    raise Stop("release closing identity malformed")
                if closer["__typename"] != "PullRequest":
                    continue
                if type(closer.get("merged")) is not bool:
                    raise Stop("release closing merge state unavailable")
                if not closer["merged"]:
                    continue
                if repo((closer.get("repository") or {}).get("nameWithOwner")) != release_repo:
                    unrelated = True
                    continue
                commit = (closer.get("mergeCommit") or {}).get("oid")
                if not isinstance(commit, str) or not re.fullmatch(r"[0-9a-f]{40}", commit):
                    raise Stop("release closing merge commit unavailable")
                commits.add(commit)
        if not commits:
            if unrelated:
                continue
            if number in not_planned:
                # No merge to ship and closed as not planned: out of scope, reported.
                if excluded is not None:
                    excluded.append(number)
                continue
            raise Stop("Merged candidate has no independently known closing/reference merge: " + number)
        membership = {release_ancestor(checkout, commit, head) for commit in commits}
        if len(membership) != 1:
            raise Stop("release candidate membership ambiguous: " + number)
        if True in membership:
            included.append(number)
    return included, read_cost


def release_changelog_digest(checkout, head, provider):
    # Branch on provider BEFORE hashing. GitHub providers keep origin/develop's
    # fingerprint (call() strips whitespace); Linear may hash raw stdout or empty.
    if provider != "linear":
        return hashlib.sha256(
            call(["git", "-C", str(checkout), "show", head + ":CHANGELOG.md"]).encode()
        ).hexdigest()
    result = subprocess.run(
        ["git", "-C", str(checkout), "show", head + ":CHANGELOG.md"],
        text=True,
        capture_output=True,
    )
    if result.returncode == 0:
        return hashlib.sha256(result.stdout.encode()).hexdigest()
    # Linear release scope may derive from merged PRs when CHANGELOG is absent.
    return hashlib.sha256(b"").hexdigest()


# SemVer 2.0.0 with optional non-digit prefix (bare, v, mobile-v, ...). Linear-only.
# GitHub providers keep develop's v?[0-9]+.[0-9]+.[0-9]+... regex in project_release.
_RELEASE_VERSION_RE = re.compile(
    r"^(?P<prefix>.*?)(?P<major>0|[1-9]\d*)\.(?P<minor>0|[1-9]\d*)\.(?P<patch>0|[1-9]\d*)"
    r"(?:-(?P<pre>[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?"
    r"(?:\+(?P<build>[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$"
)

# origin/develop project_release version pattern (GitHub / none providers).
_GITHUB_RELEASE_VERSION_RE = re.compile(
    r"v?[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.-]+)?(?:\+[A-Za-z0-9.-]+)?"
)


def _release_version_idents_ok(value, *, numeric_no_leading_zeros):
    if not value:
        return False
    for ident in value.split("."):
        if not ident or not re.fullmatch(r"[0-9A-Za-z-]+", ident):
            return False
        if numeric_no_leading_zeros and re.fullmatch(r"\d+", ident) and not re.fullmatch(r"0|[1-9]\d*", ident):
            return False
    return True


def release_version_accepted(version, provider="linear"):
    """Version gate for project_release.

    Linear: bare / v / component-prefixed SemVer 2.0.0 (stricter prerelease idents).
    GitHub providers and none: origin/develop's v?[digits].[digits].[digits]... regex
    verbatim (accepts v1.2.3-rc.01; rejects vmobile-v1.1.0 / mobile-v1.1.0).
    """
    if provider != "linear":
        return isinstance(version, str) and bool(_GITHUB_RELEASE_VERSION_RE.fullmatch(version))
    if not isinstance(version, str) or not version:
        return False
    match = _RELEASE_VERSION_RE.fullmatch(version)
    if not match:
        return False
    prefix = match.group("prefix")
    # Reject absorbed leading zeros (v01.0.0 → prefix "v0"). Bare/v keep
    # prefix ""/"v"; component prefixes must not end mid-number.
    if prefix not in ("", "v") and prefix[-1].isdigit():
        return False
    pre = match.group("pre")
    build = match.group("build")
    if pre is not None and not _release_version_idents_ok(pre, numeric_no_leading_zeros=True):
        return False
    if build is not None and not _release_version_idents_ok(build, numeric_no_leading_zeros=False):
        return False
    return True


def project_release(args):
    checkout = root(args.target_root or args.repo_root or Path.cwd())
    # Branch on provider BEFORE version validation so GitHub stays develop-identical.
    if args.provider == "linear":
        if not release_version_accepted(args.version, provider="linear"):
            raise Stop("release version unavailable or malformed")
    else:
        # origin/develop project_release version check (verbatim).
        if not isinstance(args.version, str) or not re.fullmatch(
            r"v?[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.-]+)?(?:\+[A-Za-z0-9.-]+)?",
            args.version,
        ):
            raise Stop("release version unavailable or malformed")
    for value in (args.branch, args.base):
        if not isinstance(value, str) or not value:
            raise Stop("release branch/base unavailable")
        call(["git", "check-ref-format", "--branch", value])
    head = args.head
    if not isinstance(head, str) or not re.fullmatch(r"[0-9a-f]{40}", head):
        raise Stop("reviewed release head required")
    if call(["git", "-C", str(checkout), "rev-parse", head + "^{commit}"]) != head:
        raise Stop("reviewed release commit unavailable")
    if args.provider not in {"github_projects", "github_issues", "linear", "none"}:
        raise Stop("unsupported owning release provider")
    issue_repo = repo(args.issue_repo)
    ids = list(dict.fromkeys(args.scope_issue or []))
    for identifier in ids:
        valid = (re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*-[1-9][0-9]*", identifier)
                 if args.provider == "linear" and not identifier.isdigit()
                 else re.fullmatch(r"[1-9][0-9]*", identifier))
        if not valid:
            raise Stop("invalid release scope issue")
    read_cost = 0
    excluded_not_planned = []
    if args.provider == "github_projects":
        if not args.project_id:
            raise Stop("owning release project unavailable")
        omitted, read_cost = release_omitted(checkout, head, issue_repo, repo(args.repo), args.project_id, args.merged_status, set(ids),
                                             excluded_not_planned)
        ids += omitted
    if not ids:
        raise Stop("finalized release issue scope unavailable")
    issues = []
    for identifier in ids:
        if args.provider in {"github_projects", "github_issues"}:
            live = gh("api", "repos/%s/issues/%s" % (issue_repo, identifier))
            if (not isinstance(live, dict) or live.get("number") != int(identifier)
                    or live.get("state") not in {"open", "closed"} or "pull_request" in live):
                raise Stop("finalized release issue identity unavailable")
            read_cost += 1
        issues.append({"id": identifier, "repo": issue_repo, "provider": args.provider,
                       "close": False, "tracker": args.provider in {"github_projects", "linear"},
                       "status": args.released_status, "statusPolicy": "exact",
                       "releaseStamp": args.provider != "none"})
    projection = {"schemaVersion": 1, "repo": repo(args.repo), "root": str(checkout),
            "version": args.version, "branch": args.branch, "head": head, "base": args.base,
            "issues": issues, "scopeReadCost": read_cost,
            "markerRepo": issue_repo, "markerProvider": args.provider,
            "projectId": args.project_id if args.provider == "github_projects" else None,
            "mergedStatus": args.merged_status,
            "excludedNotPlanned": excluded_not_planned,
            "changelogDigest": release_changelog_digest(checkout, head, args.provider)}
    if args.evidence:
        evidence = decode(Path(args.evidence).read_text())
        if not isinstance(evidence, dict) or not isinstance(evidence.get("target_binding"), dict):
            raise Stop("component release binding unavailable")
        projection["componentBinding"] = evidence["target_binding"]
        tag_name = evidence.get("component_tag")
        if not isinstance(tag_name, str) or not re.fullmatch(r"[A-Za-z0-9._-]+", tag_name):
            raise Stop("component publication tag unavailable")
        projection["publicationTag"] = tag_name
    if args.provider == "linear":
        projection["linearMarker"] = ({"kind": "field", "name": args.release_field, "value": args.version}
                                      if args.release_field else {"kind": "label", "name": (args.release_label_prefix or "release/") + args.version})
    return projection


def release_inspect(pair, target, owner, retained_scope=()):
    mode = decode(call([sys.executable, str(SCRIPT / "workflow-config-resolver.py"),
                        "mode", "--repo-root", str(owner), "--json"]))
    if not isinstance(mode, dict) or mode.get("WORKFLOW_MODE") not in {"single_repo", "workflow_hub", "product_repo"}:
        raise Stop("owning release repository mode unavailable")
    if mode["WORKFLOW_MODE"] == "workflow_hub" and checkout_repo(owner) != repo(target["repo"]):
        if any(not isinstance(pair.get(key), str) or not pair[key].strip() for key in ("productRepo", "evidenceFile")):
            raise Stop("separate product release requires component route and evidence")
    argv = ["bash", str(SCRIPT / "prepare-release-post-merge-cleanup.sh"), target["branch"],
            "--repo-root", str(owner), "--backport-base", target["base"],
            "--inspect-targets", "--release-head", target["head"], "--target-root", target["root"]]
    if pair.get("productRepo"):
        argv += ["--repo", pair["productRepo"], "--evidence-file", pair["evidenceFile"]]
    for issue in retained_scope:
        argv += ["--issue", str(issue["id"])]
    environment = dict(os.environ)
    for name in ("GH_REPO", "WORKFLOW_TARGET_GITHUB_REPO", "WORKFLOW_MERGE_BUDGET_SESSION", "WORKFLOW_MERGE_BUDGET_TOKEN"):
        environment.pop(name, None)
    value = decode(call(argv, cwd=owner, env=environment))
    if not isinstance(value, dict) or not isinstance(value.get("issues"), list) or not value["issues"]:
        raise Stop("complete release duty projection unavailable")
    if pair.get("productRepo") and (not isinstance(value.get("componentBinding"), dict) or not value["componentBinding"]):
        raise Stop("component release binding unavailable")
    expected = {"repo": target["repo"], "root": target["root"], "version": pair["version"],
                "head": target["head"], "branch": target["branch"], "base": target["base"]}
    if any(value.get(key) != item for key, item in expected.items()):
        raise Stop("release projection identity mismatch")
    integer(value.get("scopeReadCost"), "release projection reads")
    if value.get("markerProvider") not in {"github_projects", "github_issues", "linear", "none"}:
        raise Stop("release marker provider unavailable")
    repo(value.get("markerRepo"))
    ids = set()
    for issue in value["issues"]:
        if (not isinstance(issue, dict) or not isinstance(issue.get("id"), str) or issue["id"] in ids
                or issue.get("provider") != value["markerProvider"] or issue.get("repo") != value["markerRepo"]
                or type(issue.get("releaseStamp")) is not bool or type(issue.get("tracker")) is not bool
                or issue.get("close") is not False or not isinstance(issue.get("status"), str) or not issue["status"]
                or issue.get("statusPolicy") != "exact"):
            raise Stop("malformed release issue ownership/duties")
        if issue["releaseStamp"] != (issue["provider"] != "none") or issue["tracker"] != (issue["provider"] in {"github_projects", "linear"}):
            raise Stop("release provider duty omitted")
        ids.add(issue["id"])
    if not isinstance(value.get("changelogDigest"), str) or not re.fullmatch(r"[0-9a-f]{64}", value["changelogDigest"]):
        raise Stop("finalized changelog fingerprint unavailable")
    return value


def release_step(target, key, phase, issue=None):
    prior = target["steps"].get(key)
    if prior and (prior["phase"] != phase or prior.get("issue") != issue):
        raise Stop("release duty conflicts with declared step")
    target["steps"].setdefault(key, {"phase": phase, "status": "pending", **({"issue": issue} if issue else {})})


def release_remote_owned(target):
    # Ordinary cleanup also disables release branches by prefix. Distinguish
    # that route policy from the independent cross-repository ownership veto.
    value = gh("pr", "view", str(target["pr"]), "--repo", target["repo"],
               "--json", "isCrossRepository,headRefName,headRefOid")
    if (not isinstance(value, dict) or type(value.get("isCrossRepository")) is not bool
            or value.get("headRefName") != target["branch"] or value.get("headRefOid") != target["head"]):
        raise Stop("paired remote branch ownership unavailable or changed")
    return not value["isCrossRepository"]


def freeze_release_pair(declaration, state):
    if "releasePair" not in declaration:
        if any(s["phase"] in {"publication", "release_stamp", "release_finalize"} or "deferUntilPairCleanup" in s
               for p in state["prs"] for s in p["steps"].values()):
            raise Stop("release duties require explicit pairing")
        return
    pair = declaration["releasePair"]
    if not isinstance(pair, dict) or set(pair) - {"version", "productionPr", "backportPr", "productRepo", "evidenceFile"}:
        raise Stop("unknown or malformed releasePair declaration")
    pair = dict(pair)
    version = pair.get("version")
    if not isinstance(version, str) or not re.fullmatch(r"v?[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.-]+)?(?:\+[A-Za-z0-9.-]+)?", version):
        raise Stop("invalid paired release version")
    pair["version"] = "v" + (version[1:] if version.startswith("v") else version)
    pair["productionPr"] = integer(pair.get("productionPr"), "production PR", True)
    pair["backportPr"] = integer(pair.get("backportPr"), "backport PR", True)
    if len(state["prs"]) != 2 or [p["pr"] for p in state["prs"]] != [pair["productionPr"], pair["backportPr"]]:
        raise Stop("releasePair must bind exactly the ordered production/backport selection")
    production, backport = state["prs"]
    for target in (production, backport):
        target["releaseRemoteOwned"] = release_remote_owned(target)
    branch_version = production["branch"].rsplit("/", 1)[-1]
    version_identity = "v" + (branch_version[1:] if branch_version.startswith("v") else branch_version)
    if (production["pr"] == backport["pr"] or production["base"] != "main" or backport["base"] == "main"
            or any(production[k] != backport[k] for k in ("repo", "head", "branch", "root", "commonDir", "releaseRemoteOwned"))
            or version_identity != pair["version"]
            or set(production["policySkipped"]) != set(backport["policySkipped"])):
        raise Stop("paired release repository/head/branch/version/base/retention mismatch")
    # Preserve the validated branch's spelling for existing provider helpers
    # and component contracts; identity accepts their optional v prefix.
    pair["version"] = branch_version
    if bool(pair.get("productRepo")) != bool(pair.get("evidenceFile")):
        raise Stop("component pair requires both product route and evidence")
    if pair.get("productRepo"):
        if not isinstance(pair["productRepo"], str) or not isinstance(pair["evidenceFile"], str):
            raise Stop("malformed component pair route")
        pair["evidenceFile"] = str(Path(pair["evidenceFile"]).resolve())
    projection = release_inspect(pair, backport, state["ownerRoot"])
    pair.update(repo=production["repo"], root=production["root"], head=production["head"],
                branch=production["branch"], backportBase=backport["base"], projection=projection)
    state["releasePair"] = pair
    production["issues"] = []
    production["steps"] = {key: entry for key, entry in production["steps"].items()
                           if entry["phase"] not in {"remote_delete", "local_cleanup"}
                           and entry.get("skippedPhase") not in {"remote_delete", "local_cleanup"}}
    backport["issues"] = projection["issues"]
    for phase in ("remote_delete", "local_cleanup"):
        if phase == "remote_delete" and backport["releaseRemoteOwned"] is False:
            continue
        if not any(s["phase"] == phase or s.get("skippedPhase") == phase for s in backport["steps"].values()):
            release_step(backport, phase, phase)
            if phase in backport["policySkipped"]:
                backport["steps"][phase].update(phase="policy_skip", skippedPhase=phase)
    release_step(production, "publication", "publication")
    for issue in backport["issues"]:
        if issue["tracker"]:
            release_step(backport, "tracker:" + issue["id"] + ":pre", "tracker", issue["id"])
        if issue["releaseStamp"]:
            release_step(backport, "release_stamp:" + issue["id"], "release_stamp", issue["id"])
    if projection["markerProvider"] in {"github_projects", "github_issues"}:
        release_step(backport, "release_finalize", "release_finalize")
    for target in state["prs"]:
        for phase in ("merge_api", "merge_verify", "cleanup"):
            if sum(s["phase"] == phase for s in target["steps"].values()) != 1:
                raise Stop("paired route requires unique merge/verification/cleanup duties")
        for entry in target["steps"].values():
            if entry["phase"] in {"local_merge", "base_push", "issue_close"}:
                raise Stop("paired release requires regular PR merge route")
            if "deferUntilPairCleanup" in entry and (entry["phase"] != "audit"
                    or target is not production or type(entry["deferUntilPairCleanup"]) is not bool):
                raise Stop("invalid pair-owned deferred audit")
            if entry["phase"] == "publication" and target is not production:
                raise Stop("publication duty must belong to production")
            if entry["phase"] in {"release_stamp", "tracker"} and not any(
                    issue["id"] == str(entry.get("issue")) for issue in target["issues"]):
                raise Stop("release duty has no frozen owning issue")
            if entry["phase"] == "release_finalize" and target is not backport:
                raise Stop("shared finalization must belong to backport")
        if target["verifiedState"] == "merged":
            regular_release_merge(target)
    if sum(s["phase"] == "publication" for s in production["steps"].values()) != 1:
        raise Stop("release requires one production publication duty")
    for issue in backport["issues"]:
        for phase, required in (("tracker", issue["tracker"]), ("release_stamp", issue["releaseStamp"])):
            if sum(s["phase"] == phase and str(s.get("issue")) == issue["id"] for s in backport["steps"].values()) != int(required):
                raise Stop("release issue duty must have one exact owner")
    if sum(s["phase"] == "release_finalize" for s in backport["steps"].values()) != int(projection["markerProvider"] in {"github_projects", "github_issues"}):
        raise Stop("release marker duty must have one exact owner")


def regular_release_merge(target, live=None):
    live = live or pr_read(target)
    if live["headRefOid"] != target["head"] or live["headRefName"] != target["branch"]:
        raise Stop("reviewed release identity changed")
    if live["state"] != "MERGED":
        raise Stop("release merge not independently verified", {"knownOutstanding": True})
    commit = (live.get("mergeCommit") or {}).get("oid")
    if not isinstance(commit, str) or not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise Stop("release merge commit unavailable")
    value = gh("api", "repos/%s/git/commits/%s" % (target["repo"], commit))
    parents = value.get("parents") if isinstance(value, dict) else None
    if (not isinstance(value, dict) or value.get("sha") != commit or not isinstance(parents, list)
            or len(parents) != 2 or any(not isinstance(p, dict) or not isinstance(p.get("sha"), str)
                                      or not re.fullmatch(r"[0-9a-f]{40}", p["sha"]) for p in parents)
            or parents[1]["sha"] != target["head"] or parents[0]["sha"] == target["head"]):
        raise Stop("release requires a regular merge commit with the reviewed head parent")
    target["verifiedMerge"] = {"commit": commit, "parents": [p["sha"] for p in parents], "observedAt": now()}
    return commit


def publication_read(state):
    pair = state["releasePair"]
    production = state["prs"][0]
    commit = regular_release_merge(production)
    tag_name = pair["projection"].get("publicationTag", pair["version"])
    tag = gh("api", "repos/%s/git/ref/tags/%s" % (pair["repo"], quote(tag_name, safe="")))
    if not isinstance(tag, dict) or tag.get("ref") != "refs/tags/" + tag_name:
        raise Stop("release tag ref identity unavailable")
    obj = tag.get("object") if isinstance(tag, dict) else None
    seen = set()
    for _ in range(8):
        if (not isinstance(obj, dict) or obj.get("type") not in {"tag", "commit"}
                or not isinstance(obj.get("sha"), str) or not re.fullmatch(r"[0-9a-f]{40}", obj["sha"])):
            raise Stop("release tag target unavailable")
        if obj["type"] == "commit":
            break
        if obj["sha"] in seen:
            raise Stop("release tag dereference cycle")
        seen.add(obj["sha"])
        annotation = gh("api", "repos/%s/git/tags/%s" % (pair["repo"], obj["sha"]))
        if not isinstance(annotation, dict) or annotation.get("sha") != obj["sha"]:
            raise Stop("annotated release tag identity unavailable")
        obj = annotation.get("object")
    else:
        raise Stop("release tag dereference limit exceeded")
    if obj["sha"] != commit:
        raise Stop("release tag does not identify production merge")
    release = gh("api", "repos/%s/releases/tags/%s" % (pair["repo"], quote(tag_name, safe="")))
    if (not isinstance(release, dict) or type(release.get("id")) is not int or release["id"] <= 0
            or release.get("tag_name") != tag_name or type(release.get("draft")) is not bool):
        raise Stop("release publication identity unavailable")
    if release["draft"] or not release.get("published_at"):
        raise Stop("release publication still outstanding", {"knownOutstanding": True})
    if timestamp(release["published_at"]) > datetime.now(timezone.utc):
        raise Stop("release publication observation inconsistent")
    pair["verifiedPublication"] = {"productionMerge": commit, "tagCommit": obj["sha"],
                                   "tagName": tag_name, "releaseId": release["id"], "observedAt": now()}
    return True


def release_previous_allowed(state, target):
    return bool(state.get("releasePair") and target is state["prs"][1] and all(
        entry["status"] in {"completed", "skipped_by_policy"} or entry["phase"] == "cleanup"
        or (entry["phase"] == "audit" and entry.get("deferUntilPairCleanup") is True)
        for entry in state["prs"][0]["steps"].values()))


def release_scope_check(state):
    pair = state["releasePair"]
    backport = state["prs"][1]
    owner = proof_root(state, state["ownerCommonDir"], state["ownerRoot"])
    current = release_inspect(pair, backport, owner, pair["projection"]["issues"])
    fields = set(pair["projection"]) - {"scopeReadCost"}
    # Issue order is not scope: Linear discovery returns the retained IDs sorted,
    # while begin freezes them in CHANGELOG order. IDs are unique (release_inspect).
    def binding(projection):
        return {k: sorted(projection[k], key=lambda issue: issue["id"]) if k == "issues" else projection.get(k)
                for k in fields}
    if binding(current) != binding(pair["projection"]):
        raise Stop("release scope/provider binding changed since admission")


def release_product_cleanup_read(state):
    target = state["prs"][1]
    duties = [entry for entry in target["steps"].values()
              if entry["phase"] in {"remote_delete", "local_cleanup"}
              or entry.get("skippedPhase") in {"remote_delete", "local_cleanup"}]
    if any(entry["status"] not in {"completed", "skipped_by_policy"} or not verify(state, target, entry)
           for entry in duties):
        raise Stop("verified product branch cleanup/retention required before release reconciliation")


def release_provider_binding_read(state):
    # Cleanup can fast-forward the owner to a different tracker configuration.
    # Resolve just the executor's binding, without reprojecting the issue scope.
    projection = state["releasePair"]["projection"]
    owner = proof_root(state, state["ownerCommonDir"], state["ownerRoot"])
    environment = dict(os.environ, WORKFLOW_MERGE_BUDGET_SESSION=state["session"],
                       WORKFLOW_MERGE_BUDGET_OWNER_ROOT=owner,
                       GH_REPO=projection["markerRepo"], WORKFLOW_TARGET_GITHUB_REPO=projection["markerRepo"])
    script = '''set -euo pipefail
source "$1/workflow-lib.sh"
cd "$2"
provider="$(workflow_normalize_issue_tracker_provider "$(workflow_issue_tracker_provider_raw)")"
provider="${provider:-none}"
repository="$(workflow_resolve_github_repo_owner)/$(workflow_resolve_github_repo_name)"
project_id=""; release_field=""; release_prefix=""
if [ "$provider" = github_projects ]; then
  project_number="${GITHUB_PROJECT_NUMBER:-$(workflow_issue_tracker_project_number)}"
  project_owner="$(workflow_resolve_github_project_owner)"
  project_id="$(workflow_github_project_id "$project_owner" "$project_number")"
  [ -n "$project_id" ]
elif [ "$provider" = linear ]; then
  release_field="$(workflow_issue_tracker_custom_field release_field)"
  release_prefix="$(workflow_issue_tracker_custom_field release_label_prefix || true)"
fi
jq -n --arg provider "$provider" --arg repo "$repository" --arg project "$project_id" \\
  --arg field "$release_field" --arg prefix "${release_prefix:-release/}" --arg version "$3" \\
  '{markerProvider:$provider,markerRepo:$repo,projectId:(if $project == "" then null else $project end),
    linearMarker:(if $provider != "linear" then null elif $field != "" then
      {kind:"field",name:$field,value:$version} else {kind:"label",name:($prefix+$version)} end)}'
'''
    current = decode(call(["bash", "-c", script, "release-provider-binding", str(SCRIPT), owner,
                           state["releasePair"]["version"]], cwd=owner, env=environment))
    fields = ("markerProvider", "markerRepo", "projectId", "linearMarker")
    if isinstance(current, dict):
        current["markerRepo"] = repo(current.get("markerRepo"))
    if not isinstance(current, dict) or any(current.get(key) != projection.get(key) for key in fields):
        raise Stop("release provider binding changed since admission; refuse provider execution")


def release_remote_tip_read(state, target):
    pair = state["releasePair"]
    git_root = proof_root(state, target["commonDir"], target["root"])
    remote_ref = "refs/heads/" + pair["branch"]
    value = call(["git", "-C", git_root, "ls-remote", "origin", remote_ref])
    if value and value.split() != [pair["head"], remote_ref]:
        raise Stop("remote release branch tip changed; preserve new commits and restore the frozen head before explicit session recovery")
    return bool(value)


def release_remote_delete_check(state, target, argv):
    present = release_remote_tip_read(state, target)
    if not present and argv == ["true"]:
        return  # The owning cleanup journals already-absent deletion as a no-op.
    pair = state["releasePair"]
    git_root = proof_root(state, target["commonDir"], target["root"])
    expected = ["push", "origin", "--delete", pair["branch"],
                "--force-with-lease=refs/heads/" + pair["branch"] + ":" + pair["head"]]
    if (not argv or Path(argv[0]).name != "git"
            or argv[1:] not in (expected, ["-C", git_root, *expected])):
        raise Stop("paired remote deletion requires frozen origin/ref and expected-SHA condition; use the owning cleanup driver or exact conditional run-step argv")


def release_action_check(state, target, args, live):
    pair = state["releasePair"]
    if live["headRefOid"] != target["head"] or live["headRefName"] != target["branch"]:
        raise Stop("reviewed release head/branch changed")
    if args.phase == "remote_delete" and (target.get("releaseRemoteOwned") is False or not release_remote_owned(target)):
        raise Stop("cross-repository release branch is not owned by origin")
    if args.phase == "remote_delete":
        release_remote_delete_check(state, target, getattr(args, "argv", []))
    if args.phase == "merge_api":
        argv = getattr(args, "argv", [])
        message = "paired merge executor requires unchanged regular-merge argv without deletion"
        if (len(argv) < 4 or Path(argv[0]).name != "gh" or argv[1:3] != ["pr", "merge"]
                or argv[3] != str(target["pr"])):
            raise Stop(message)
        identity = {"--repo": target["repo"], "--match-head-commit": target["head"]}
        text_flags = {"--author-email", "-A", "--body", "-b", "--body-file", "-F", "--subject", "-t"}
        seen, index = set(), 4
        while index < len(argv):
            token = argv[index]
            flag, separator, value = token.partition("=")
            if flag in {"--merge", "--admin", "--auto"}:
                if flag in seen or (separator and value not in {"1", "t", "T", "TRUE", "true", "True", "0", "f", "F", "FALSE", "false", "False"}):
                    raise Stop(message)
                enabled = not separator or value in {"1", "t", "T", "TRUE", "true", "True"}
                if flag == "--merge" and not enabled:
                    raise Stop(message)
                seen.add(flag)
            elif token in identity or flag in text_flags:
                if token in identity:
                    if token in seen or index + 1 >= len(argv) or argv[index + 1] != identity[token]:
                        raise Stop("paired merge argv must bind the exact frozen repository and reviewed head")
                    seen.add(token)
                if not separator:
                    index += 1
                    if index >= len(argv):
                        raise Stop(message)
            else:
                # Refuse method/deletion aliases, assignments and clusters, plus
                # unknown CLI surfaces, before any provider mutation.
                raise Stop(message)
            index += 1
        if "--merge" not in seen:
            raise Stop(message)
        if not set(identity).issubset(seen):
            raise Stop("paired merge argv must bind the exact frozen repository and reviewed head")
        if live["state"] == "MERGED":
            raise Stop("release already merged; reconcile instead of duplicate submission")
        if live["state"] != "OPEN":
            raise Stop("release PR is not OPEN")
        if live["isInMergeQueue"] or live["autoMergeRequest"] is not None:
            state["outcome"] = "Waiting"
            target["steps"][step_key(args)]["submission"] = {"observedAt": now(), "state": "OPEN", "head": target["head"]}
            raise Stop("verified existing release submission; never resubmit")
        if target is state["prs"][1]:
            publication_read(state)
    followup = {"cleanup", "remote_delete", "local_cleanup", "policy_skip", "tracker", "release_stamp", "release_finalize"}
    if args.phase in followup:
        publication_read(state)
        regular_release_merge(state["prs"][1])
        if args.phase in {"release_stamp", "tracker", "release_finalize"}:
            release_product_cleanup_read(state)
            release_provider_binding_read(state)
        if args.phase == "cleanup":
            release_scope_check(state)
        if target is state["prs"][0] and args.phase == "cleanup":
            if any(s["status"] != "completed" for s in state["prs"][1]["steps"].values() if s["phase"] == "cleanup"):
                raise Stop("shared backport cleanup remains pending")
        if args.phase == "release_finalize" and any(s["status"] != "completed" for s in target["steps"].values()
                                                   if s["phase"] in {"tracker", "release_stamp"}):
            raise Stop("release stamping/tracker duties precede finalization")
    if args.phase == "publication" and target is not state["prs"][0]:
        raise Stop("publication is production-owned")
    if args.phase == "publication":
        regular_release_merge(target, live)
    if args.phase == "release_stamp" and args.status != pair["version"]:
        raise Stop("release stamp version differs from frozen intent")
    if target["steps"][step_key(args)].get("deferUntilPairCleanup"):
        if any(s["status"] != "completed" for s in state["prs"][1]["steps"].values() if s["phase"] == "cleanup"):
            raise Stop("final release audit requires shared cleanup")


def estimate(state):
    if state.get("releaseAdmission"):
        return estimate_stage(state)
    pieces = [{"kind": "shared", "count": 1, "weight": 25}]
    outstanding = [p for p in state["prs"] if any(s["status"] not in {"completed", "skipped_by_policy"} for s in p["steps"].values())]
    pieces.append({"kind": "pr", "count": len(outstanding), "weight": 50})
    for provider, weight in (("github_projects", 250), ("github_issues", 15), ("linear", 15)):
        count = sum(1 for p in outstanding for entry in p["steps"].values()
                    if entry["status"] not in {"completed", "skipped_by_policy"}
                    and entry["phase"] == ("issue_close" if provider == "github_issues" else "tracker")
                    and any(i["provider"] == provider and str(i["id"]) == str(entry.get("issue")) for i in p["issues"]))
        pieces.append({"kind": provider, "count": count, "weight": weight})
    remaining = sum(p["verifiedState"] == "unmerged" for p in state["prs"])
    pieces.append({"kind": "recheck", "count": remaining * (remaining - 1) // 2, "weight": 5})
    if state.get("releasePair"):
        pieces.append({"kind": "release_projection", "count": int(bool(outstanding) and not state["started"]),
                       # First definitive hook, shared cleanup admission,
                       # its owning child and production completion barrier.
                       "weight": max(100, state["releasePair"]["projection"]["scopeReadCost"] * 4)})
        # Provider actions independently recheck both branch duties before
        # mutation and on read-back. Shared cleanup, the production barrier
        # and recovery repeat those proofs even for completed provider steps.
        # Keep this pool until all work is complete; outstanding-only weights
        # would lose the reserve when a final audit is the sole pending duty.
        branch_proofs = sum(entry["phase"] in {"remote_delete", "local_cleanup"}
                            or entry.get("skippedPhase") in {"remote_delete", "local_cleanup"}
                            for entry in state["prs"][1]["steps"].values())
        pieces.append({"kind": "release_provider_proof", "count": sum(
            entry["phase"] in {"release_stamp", "tracker", "release_finalize"}
            for target in state["prs"] for entry in target["steps"].values()) if outstanding else 0,
            "weight": max(150, 75 * branch_proofs)})
        for phase, weight in (("publication", 25), ("release_stamp", 15), ("release_finalize", 15), ("cleanup", 30), ("audit", 10), ("hold", 10)):
            pieces.append({"kind": phase, "weight": weight, "count": sum(
                entry["phase"] == phase and entry["status"] not in {"completed", "skipped_by_policy"}
                for target in outstanding for entry in target["steps"].values())})
    raw = sum(p["count"] * p["weight"] for p in pieces)
    margin = max(50, (raw + 1) // 2)
    return {"version": 1, "heuristic": True, "components": pieces,
            "rawCost": raw, "estimationMargin": margin, "projectedCost": raw + margin}


def freeze_release_admission(declaration, state):
    """Opt in without weakening legacy whole-selection admission."""
    if "releaseAdmission" not in declaration:
        return
    policy = declaration["releaseAdmission"]
    if (not state.get("releasePair") or not isinstance(policy, dict)
            or set(policy) - {"mode", "trackerBatchSize"} or policy.get("mode") != "staged"):
        raise Stop("staged admission requires an explicit release pair and valid policy")
    size = integer(policy.get("trackerBatchSize", 1), "tracker batch size", True)
    if size > 100:
        raise Stop("tracker batch size exceeds 100")
    production, backport = state["prs"]
    stages = []
    assigned = set()

    def add(name, target, predicate):
        steps = []
        for key, entry in target["steps"].items():
            identity = (target["pr"], key)
            if identity not in assigned and predicate(entry):
                steps.append({"pr": target["pr"], "step": key})
                assigned.add(identity)
        if steps:
            stages.append({"id": name, "steps": steps})

    merge_phases = {"merge_api", "merge_verify", "recheck", "hold", "audit"}
    add("production", production, lambda e: e["phase"] in merge_phases and not e.get("deferUntilPairCleanup"))
    add("publication", production, lambda e: e["phase"] == "publication")
    add("backport", backport, lambda e: e["phase"] in merge_phases)
    add("branch-cleanup", backport, lambda e: e["phase"] in {"remote_delete", "local_cleanup", "policy_skip"})
    ids = [i["id"] for i in backport["issues"]]
    for offset in range(0, len(ids), size):
        batch = ids[offset:offset + size]
        add("tracker-%s" % (offset // size + 1), backport,
            lambda e: e["phase"] in {"release_stamp", "tracker"} and e.get("issue") in batch)
    add("finalization", backport, lambda e: e["phase"] == "release_finalize")
    add("shared-verification", backport, lambda e: e["phase"] == "cleanup")
    add("completion", production, lambda e: e["phase"] == "cleanup" or e.get("deferUntilPairCleanup") is True)
    if len(assigned) != sum(len(p["steps"]) for p in state["prs"]):
        raise Stop("release stage plan leaves unassigned duties")
    state["releaseAdmission"] = {"mode": "staged", "trackerBatchSize": size, "stages": stages}


def stage_entries(state, stage):
    for ref in stage["steps"]:
        target = next(p for p in state["prs"] if p["pr"] == ref["pr"])
        yield target, ref["step"], target["steps"][ref["step"]]


def pending_stage(state):
    for stage in state["releaseAdmission"]["stages"]:
        if any(e["status"] not in {"completed", "skipped_by_policy"} for _, _, e in stage_entries(state, stage)):
            return stage
    return None


def estimate_stage(state, stage=None, *, recovery=False):
    stage = stage or pending_stage(state)
    if not stage:
        return {"version": 2, "heuristic": True, "stage": None, "components": [],
                "rawCost": 0, "estimationMargin": 0, "projectedCost": 0}
    # Price only the current frozen stage, including independent read-back.
    # Provider branch proofs are Git/REST reads, not GraphQL tracker writes.
    # Legacy projection charged every completed provider duty again at every
    # later boundary, making a release permanently unaffordable.
    entries = [e for _, _, e in stage_entries(state, stage)
               if recovery or e["status"] not in {"completed", "skipped_by_policy"}]
    weights = {"tracker": 250, "release_stamp": 15, "release_finalize": 15,
               "cleanup": 30, "audit": 10, "hold": 10, "publication": 25}
    pieces = [{"kind": "stage_shared", "count": 1, "weight": 125},
              {"kind": "stage_scope", "count": 1,
               "weight": max(100, state["releasePair"]["projection"]["scopeReadCost"])}]
    for phase in sorted({e["phase"] for e in entries}):
        pieces.append({"kind": phase, "count": sum(e["phase"] == phase for e in entries),
                       "weight": weights.get(phase, 50)})
    # Each provider execution and its proof resolve the owning binding.
    pieces.append({"kind": "provider_binding", "count": sum(e["phase"] in
                   {"tracker", "release_stamp", "release_finalize"} for e in entries), "weight": 150})
    raw = sum(p["count"] * p["weight"] for p in pieces)
    margin = max(50, (raw + 1) // 2)
    return {"version": 2, "heuristic": True, "stage": stage["id"], "components": pieces,
            "rawCost": raw, "estimationMargin": margin, "projectedCost": raw + margin}


def safe_path(path):
    if ".." in Path(path).parts:
        raise Stop("session storage traversal refused")
    path = Path(os.path.abspath(path))
    for part in [path, *path.parents]:
        if part.is_symlink():
            raise Stop("symlinked session storage refused")
    return path


def check_storage(path):
    path = safe_path(path)
    if path.name != "state.json" or path.parent.parent.name != "workflow-merge-budget":
        raise Stop("session outside owner storage")
    for item in (path, path.parent, path.parent.parent):
        if not item.exists() or item.stat().st_uid != os.getuid() or item.stat().st_mode & 0o077:
            raise Stop("session storage is missing, foreign-owned, or not private")
    return path


def publish(path, state):
    fd, temporary = tempfile.mkstemp(prefix=".state-", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as stream:
            json.dump(state, stream, sort_keys=True, allow_nan=False)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
        fd = os.open(path.parent, os.O_RDONLY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


@contextmanager
def _journal_unmasked(path, write=True):
    path = check_storage(path)
    lockpath = safe_path(path.parent / "lock")
    fd = os.open(lockpath, os.O_RDWR | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0), 0o600)
    try:
        lockstat = os.fstat(fd)
        if lockstat.st_uid != os.getuid() or lockstat.st_mode & 0o077:
            raise Stop("lock storage is foreign-owned or not private")
        fcntl.flock(fd, fcntl.LOCK_EX)
        state = decode(path.read_text())
        if not isinstance(state, dict) or type(state.get("schemaVersion")) is not int or state.get("schemaVersion") != SCHEMA:
            raise Stop("unknown session schema; use retained compatible recovery reader")
        if str(path) != state.get("session") or path.parent.parent.parent != Path(state["ownerCommonDir"]):
            raise Stop("session owner binding mismatch")
        yield state
        if write:
            state["revision"] += 1
            publish(path, state)
    finally:
        os.close(fd)


@contextmanager
def journal(path, write=True):
    # A cancellation handler writes the journal before forwarding the signal.
    # Defer those handlers while this same thread owns its short file lock.
    previous = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM, signal.SIGINT})
    try:
        with _journal_unmasked(path, write) as state:
            yield state
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, previous)



def snapshot(path):
    with journal(path, write=False) as state:
        return decode(json.dumps(state))


def checked_snapshot(path):
    state = snapshot(path)
    context(state)  # git inspection happens outside the journal lock
    return state


def complete_if_ready(state):
    if state["outcome"] == "Admitted" and all(
            s["status"] in {"completed", "skipped_by_policy"}
            for p in state["prs"] for s in p["steps"].values()):
        state["outcome"] = "Completed"


def target_for(state, args):
    matches = [p for p in state["prs"] if repo(p["repo"]) == repo(args.repo) and p["pr"] == args.pr]
    if len(matches) != 1:
        raise Stop("step not in frozen selected set")
    return matches[0]


def context(state):
    current = str(root(Path.cwd()))
    claimed_owner = os.environ.get("WORKFLOW_MERGE_BUDGET_OWNER_ROOT")
    if claimed_owner:
        if Path(claimed_owner).is_dir():
            if str(root(claimed_owner)) not in state["participants"] or str(common(claimed_owner)) != state["ownerCommonDir"]:
                raise Stop("executor owning configuration differs from durable owner")
        elif claimed_owner != state["ownerRoot"] or str(common(current)) != state["ownerCommonDir"]:
            raise Stop("removed owner is not the frozen owner with a surviving owning checkout")
    if current not in state["participants"]:
        raise Stop("current checkout is not a declared session participant")


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def group_alive(group):
    try:
        os.killpg(group, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def group_ended(group):
    """Wait a bounded time for a process group to disappear; False if it is still there.

    An exited member keeps its group addressable until it is reaped: killpg then
    raises PermissionError on macOS and succeeds on Linux, exactly as for a
    running member. Only the kernel reporting no such group proves the end.
    """
    deadline = time.monotonic() + GROUP_TEARDOWN_SECONDS
    while group_alive(group):
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.02)
    return True


def executor_alive(active):
    if not active:
        return False
    executions = active.get("children", [])
    return alive(active["pid"]) or any(alive(item["pid"]) or group_alive(item["group"]) for item in executions) or (
        bool(active.get("childPid")) and alive(active["childPid"])) or (
        bool(active.get("childGroup")) and group_alive(active["childGroup"]))


def admission(state):
    state["estimate"] = estimate(state)
    try:
        sample = budget()
        state["initialSample"] = sample
        if state.get("releaseAdmission") and any(
                estimate_stage(state, stage)["projectedCost"] + state["reserve"] > sample["limit"]
                for stage in state["releaseAdmission"]["stages"]
                if any(e["status"] not in {"completed", "skipped_by_policy"}
                       for _, _, e in stage_entries(state, stage))):
            raise Stop("frozen release stage cannot fit a GraphQL quota window; use a smaller fresh plan")
        if sample["remaining"] < state["estimate"]["projectedCost"] + state["reserve"]:
            raise Stop("insufficient GraphQL quota for " + ("current frozen release stage" if state.get("releaseAdmission") else "entire outstanding selection"))
    except (Stop, OSError) as exc:
        state["outcome"], state["reason"] = "Deferred", str(exc)
        state["quotaEvidence"] = getattr(exc, "evidence", None)
        return False
    state["outcome"], state["reason"] = "Admitted", ""
    if state.get("releaseAdmission"):
        state["admittedStage"] = state["estimate"]["stage"]
    return True


def begin(args):
    declaration_error = None
    if args.input:
        try:
            declaration = decode(Path(args.input).read_text())
        except (Stop, OSError) as exc:
            declaration, declaration_error = {"prs": None}, str(exc)
    else:
        declaration = {
        "ownerRoot": args.repo_root or str(Path.cwd()), "prs": [{
            "repo": args.repo, "pr": args.pr, "head": args.head, "base": args.base, "branch": getattr(args, "branch", None),
            "root": getattr(args, "target_root", None) or args.repo_root or str(Path.cwd()),
            "phases": (["remote_delete", "local_cleanup", "cleanup"] if getattr(args, "followup_only", False) else ["local_merge", "base_push", "merge_api", "remote_delete", "local_cleanup", "cleanup"])}]}
    if not isinstance(declaration, dict):
        declaration = {"prs": None}
    owner_decl = args.repo_root or declaration.get("ownerRoot")
    malformed_owner = owner_decl is not None and not isinstance(owner_decl, str)
    owner = root(Path.cwd() if malformed_owner else owner_decl or Path.cwd())
    state = {"schemaVersion": SCHEMA, "revision": 0, "createdAt": now(), "ownerRoot": str(owner),
             "ownerCommonDir": str(common(owner)), "participants": [str(owner)], "prs": [],
             "outcome": "Deferred", "reason": "", "started": False, "active": None,
             "attempt": 1, "policy": declaration.get("policy", {}), "history": [],
             "projectionComplete": False,
             "selectedSet": [{k: item.get(k) for k in ("repo", "pr", "head", "base", "root")}
                             if isinstance(item, dict) else {"unknown": True}
                             for item in declaration.get("prs", [])] if isinstance(declaration.get("prs"), list) else []}
    store = safe_path(common(owner) / "workflow-merge-budget")
    store.mkdir(mode=0o700, exist_ok=True)
    if store.stat().st_mode & 0o077 or store.stat().st_uid != os.getuid():
        raise Stop("owner session store must be private")
    # Persist even an existing entry: a prior interrupted creator may not have.
    fd = os.open(store.parent, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)
    directory = store / str(uuid.uuid4())
    directory.mkdir(mode=0o700)
    fd = os.open(store, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)
    path = directory / "state.json"
    state["session"] = str(path)
    seen = set()
    try:
        if declaration_error:
            raise Stop(declaration_error)
        if malformed_owner or not isinstance(declaration.get("policy", {}), dict):
            raise Stop("malformed owner or policy declaration")
        state["reserve"] = reserve(owner, args.reserve)
        selected = declaration.get("prs")
        if not isinstance(selected, list) or not selected:
            raise Stop("unknown selected work projection")
        for item in selected:
            if not isinstance(item, dict):
                raise Stop("malformed selected PR identity")
            identity = (repo(item.get("repo")).lower(), integer(item.get("pr"), "PR", True))
            if identity in seen:
                raise Stop("duplicate selected PR")
            seen.add(identity)
            head = item.get("head")
            if not isinstance(head, str) or not re.fullmatch(r"[0-9a-f]{40}", head):
                raise Stop("invalid reviewed head")
            base = item.get("base")
            if not isinstance(base, str) or not base or any(c in base for c in " ?^~:\\\n"):
                raise Stop("invalid approved base")
            if not isinstance(item.get("root", str(owner)), str):
                raise Stop("malformed selected checkout path")
            target = {"repo": identity[0], "pr": identity[1], "head": head, "base": base,
                      "root": str(root(item.get("root", owner))), "steps": {}, "issues": [],
                      "verifiedState": "uncertain", "lastVerifiedAt": None}
            target["commonDir"] = str(common(target["root"]))
            if checkout_repo(target["root"]).lower() != target["repo"].lower():
                raise Stop("selected PR repository differs from checkout ownership")
            state["prs"].append(target)
            state["participants"].append(target["root"])
            live = pr_read(target)
            target["branch"] = live["headRefName"]
            if item.get("branch") is not None and item["branch"] != target["branch"]:
                raise Stop("PR branch differs from cleanup target; refusing cleanup and tracker updates")
            target["verifiedState"] = "merged" if live["state"] == "MERGED" else "unmerged"
            target["lastVerifiedAt"] = now()
            if "releasePair" in declaration and live["state"] not in {"OPEN", "MERGED"}:
                raise Stop("paired release PR must be OPEN or independently MERGED")
            if "releasePair" in declaration and live["state"] == "OPEN" and (live["isInMergeQueue"] or live["autoMergeRequest"] is not None):
                target["observedSubmission"] = {"observedAt": now(), "state": "OPEN", "head": head}
            inspected = inspect(target, owner)
            target["issues"] = inspected["issues"]
            target["worktrees"] = inspected.get("worktrees", [])
            target["remoteCleanup"] = inspected.get("remoteCleanup", True)
            if "releasePair" in declaration and type(inspected.get("remoteCleanup")) is not bool:
                raise Stop("paired remote branch ownership unavailable")
            for participant in inspected.get("participants", []):
                participant = root(participant)
                if common(participant) != common(target["root"]):
                    raise Stop("cleanup participant belongs to another repository")
                state["participants"].append(str(participant))
            for issue in target["issues"]:
                if not isinstance(issue, dict) or type(issue.get("close")) is not bool or type(issue.get("tracker")) is not bool:
                    raise Stop("malformed owned follow-up duties")
                if issue.get("provider") not in {"github_projects", "github_issues", "linear", "none"}:
                    raise Stop("unknown tracker provider projection")
                if issue.get("close") and not isinstance(issue.get("closeComment"), str):
                    raise Stop("unknown owned closure comment")
                if not issue.get("id") or not issue.get("status") or not issue.get("repo"):
                    raise Stop("unknown owned issue projection")
            phases = item.get("phases", ["merge_api", "cleanup"])
            if not isinstance(phases, list) or any(not isinstance(phase, str) for phase in phases):
                raise Stop("malformed planned phases")
            definitions = item.get("steps", [{"id": phase, "phase": phase} for phase in phases])
            if not isinstance(definitions, list) or any(not isinstance(definition, dict) or not isinstance(definition.get("phase"), str) for definition in definitions):
                raise Stop("malformed planned step definitions")
            if isinstance(definitions, list) and any(d.get("phase") in {"local_merge", "base_push", "merge_api"} for d in definitions if isinstance(d, dict)) and not any(d.get("phase") == "cleanup" for d in definitions if isinstance(d, dict)):
                definitions = [*definitions, {"id": "cleanup", "phase": "cleanup"}]
            if isinstance(definitions, list) and any(d.get("phase") == "merge_api" for d in definitions if isinstance(d, dict)) and not any(d.get("phase") == "merge_verify" for d in definitions if isinstance(d, dict)):
                definitions = [*definitions, {"id": "merge_verify", "phase": "merge_verify"}]
            if isinstance(definitions, list) and any(d.get("phase") == "cleanup" for d in definitions if isinstance(d, dict)):
                for required in ("remote_delete", "local_cleanup"):
                    if not any(d.get("phase") == required for d in definitions if isinstance(d, dict)):
                        definitions = [*definitions, {"id": required, "phase": required}]
            if not isinstance(definitions, list) or not definitions:
                raise Stop("empty or unknown planned steps")
            for definition in definitions:
                if not isinstance(definition, dict):
                    raise Stop("malformed planned step")
                phase, key = definition.get("phase"), definition.get("id")
                if phase == "remote_delete" and inspected.get("remoteCleanup") is False:
                    continue
                if not isinstance(phase, str) or phase not in PHASES or not isinstance(key, str) or not re.fullmatch(r"[A-Za-z0-9_.:-]+", key) or key in target["steps"]:
                    raise Stop("unknown or duplicate planned phase/step")
                if set(definition) - {"id", "phase", "auditTarget", "auditRepo", "marker", "issue", "deferUntilPairCleanup"}:
                    raise Stop("unsupported planned step fields; proof is journal-owned")
                entry = dict(definition, status="pending")
                if phase == "merge_api" and target.get("observedSubmission"):
                    entry["submission"] = target["observedSubmission"]
                if phase == "issue_close":
                    owned = [issue for issue in target["issues"] if str(issue["id"]) == str(entry.get("issue")) and issue.get("close")]
                    if len(owned) != 1:
                        raise Stop("closure step has no exact frozen owning issue")
                    entry["expectedComment"] = owned[0]["closeComment"]
                if target["verifiedState"] == "merged" and phase in {"local_merge", "base_push", "merge_api", "merge_verify"}:
                    entry.update(status="completed", verifiedAt=now(), existingMerge=True)
                if phase in {"audit", "hold"}:
                    if not isinstance(entry.get("marker"), str) or not entry["marker"] or type(entry.get("auditTarget")) is not int or entry["auditTarget"] <= 0:
                        raise Stop("audit step requires frozen target and stable marker")
                    entry["auditRepo"] = repo(entry.get("auditRepo", target["repo"]))
                target["steps"][key] = entry
            for issue in target["issues"] if any(d.get("phase") == "cleanup" for d in definitions) else []:
                if issue.get("tracker"):
                    for suffix in (("pre", "post") if issue.get("close") else ("pre",)):
                        key = "tracker:" + str(issue["id"]) + ":" + suffix
                        target["steps"].setdefault(key, {"status": "pending", "phase": "tracker", "issue": issue["id"]})
                if issue.get("close"):
                    key = "issue_close:" + str(issue["id"])
                    target["steps"].setdefault(key, {"status": "pending", "phase": "issue_close", "issue": issue["id"], "expectedComment": issue["closeComment"]})
            target["policySkipped"] = item.get("policySkipped", [])
            if not isinstance(target["policySkipped"], list) or any(not isinstance(x, str) or x not in {"remote_delete", "local_cleanup"} for x in target["policySkipped"]):
                raise Stop("invalid cleanup policy declaration")
            for phase in target["policySkipped"]:
                for entry in target["steps"].values():
                    if entry["phase"] == phase:
                        entry.update(phase="policy_skip", skippedPhase=phase)
        freeze_release_pair(declaration, state)
        freeze_release_admission(declaration, state)
        state["participants"] = sorted(set(state["participants"]))
        state["manifestFingerprint"] = hashlib.sha256(json.dumps(declaration, sort_keys=True).encode()).hexdigest()
        state["projectionComplete"] = True
        if admission(state) and state.get("releasePair") and any(p.get("observedSubmission") for p in state["prs"]):
            state["outcome"], state["reason"] = "Waiting", "verified existing release queue/auto-merge submission; never resubmit"
    except (Stop, OSError) as exc:
        state["outcome"], state["reason"] = "Deferred", str(exc)
    publish(path, state)
    return summary(state)


def step_key(args):
    return args.step or args.phase + (":" + str(args.issue) if args.issue is not None else "")


def before(args):
    image = checked_snapshot(args.session)
    target = target_for(image, args)
    key = step_key(args)
    if not image.get("projectionComplete"):
        raise Stop("frozen selected projection remains incomplete")
    if args.phase not in {"audit", "hold", "recheck"}:
        preceding = image["prs"][:image["prs"].index(target)]
        if any(step["status"] not in {"completed", "skipped_by_policy"} for prior in preceding for step in prior["steps"].values()) and not release_previous_allowed(image, target):
            raise Stop("preceding selected PR follow-up remains incomplete")
    if args.phase in {"base_push", "merge_api", "merge_verify"} and any(
            step["phase"] == "local_merge" and step["status"] == "pending" and step.get("retryVerifiedAt")
            for step in target["steps"].values()):
        raise Stop("recovery found that the local merge was not performed; retry it before any push or merge")
    old = target["steps"].get(key)
    if not old or old.get("phase") != args.phase:
        raise Stop("unknown step or phase outside frozen manifest")
    stage = pending_stage(image) if image.get("releaseAdmission") else None
    if image.get("releaseAdmission") and (not stage or not any(
            p is target and step == key for p, step, _ in stage_entries(image, stage))):
        raise Stop("step is outside the current frozen release stage")
    stage_changed = bool(stage and image.get("admittedStage") != stage["id"])
    if args.phase in target.get("policySkipped", []):
        raise Stop("cleanup forbidden by declared existing policy")
    if args.phase in {"tracker", "issue_close"} and not any(
            str(i["id"]) == str(args.issue) and i["status"] == args.status for i in target["issues"]):
        raise Stop("tracker target/status not in frozen ownership")
    if old.get("issue") is not None and str(old["issue"]) != str(args.issue):
        raise Stop("step issue differs from frozen intent")
    pid = args.executor_pid or os.getppid()
    supplied = os.environ.get("WORKFLOW_MERGE_BUDGET_TOKEN")
    token = supplied or str(uuid.uuid4())
    if getattr(args, "continue_intent", False):
        active = image.get("active")
        if args.phase not in {"cleanup", "local_cleanup"} or old["status"] != "in_flight" or not active or pid not in {active["pid"], *[child["pid"] for child in active.get("children", [])]} or active["token"] != supplied or old.get("token") != supplied:
            raise Stop("cleanup reentry has no same-process durable intent")
        return {"token": supplied, "step": key, "session": args.session}
    if image.get("active") and not alive(image["active"]["pid"]):
        with journal(args.session) as state:
            if state["revision"] != image["revision"]:
                raise Stop("session changed; retry current report")
            state["outcome"], state["reason"] = "Interrupted", "stale execution requires explicit live-verified resume"
        raise Stop("stale execution requires explicit live-verified resume")
    # Claim before remote reads so concurrent callers cannot both admit a mutation.
    with journal(args.session) as state:
        if state["revision"] != image["revision"]:
            raise Stop("session changed; retry after reading current report")
        if state["outcome"] != "Admitted":
            raise Stop("session requires explicit live-verified resume: " + state["outcome"])
        active = state.get("active")
        if active:
            if not executor_alive(active):
                raise Stop("stale execution requires explicit resume")
            if supplied != active["token"]:
                raise Stop("another executor is active")
        if old["status"] != "pending":
            raise Stop("step requires live recovery rather than repeat")
        state["active"] = active or {"pid": pid, "token": token}
    image = snapshot(args.session)
    target = target_for(image, args)
    failure = None
    try:
        if not image["started"] or stage_changed:
            if image.get("releasePair"):
                release_scope_check(image)
            for selected in image["prs"]:
                selected_root = proof_root(image, selected["commonDir"], selected["root"])
                if checkout_repo(selected_root).lower() != selected["repo"].lower():
                    raise Stop("frozen participant repository identity changed")
                current = pr_read(selected)
                selected["verifiedState"] = "merged" if current["state"] == "MERGED" else "unmerged"
                selected["lastVerifiedAt"] = now()
                if not image.get("releasePair"):
                    current_targets = inspect(dict(selected, root=selected_root), proof_root(image, image["ownerCommonDir"], image["ownerRoot"]))["issues"]
                    if current_targets != selected["issues"]:
                        raise Stop("owned follow-up targets changed since frozen projection")
            if not admission(image):
                raise Stop(image["reason"])
        current_root = proof_root(image, target["commonDir"], target["root"])
        if checkout_repo(current_root).lower() != target["repo"].lower():
            raise Stop("checkout repository identity changed")
        live = pr_read(target)
        target["verifiedState"] = "merged" if live["state"] == "MERGED" else "unmerged"
        target["lastVerifiedAt"] = now()
        if image.get("releasePair"):
            release_action_check(image, target, args, live)
        if args.phase in {"remote_delete", "local_cleanup", "cleanup", "issue_close", "tracker"} and target["verifiedState"] != "merged":
            raise Stop("merge-dependent follow-up requires verified MERGED")
        expected = Path(args.expected_file).read_text() if args.expected_file else None
        if args.phase in {"audit", "hold"}:
            if old.get("retryVerifiedAt") and expected != old.get("expectedBody"):
                raise Stop("retry content differs from independently outstanding frozen audit intent")
            if not expected or not old.get("marker") or old["marker"] not in expected:
                raise Stop("audit content lacks frozen stable marker")
        if args.phase == "issue_close":
            owned_issue = next(issue for issue in target["issues"] if str(issue["id"]) == str(args.issue))
            current_issue = issue_read(owned_issue)
            old.setdefault("issueStateBefore", current_issue["state"])
            old.setdefault("commentRequired", old["issueStateBefore"] == "OPEN")
            closure_read(owned_issue, old, current_issue)
        if args.phase in {"local_merge", "base_push"}:
            old["expectedCommit"] = old.get("expectedCommit") if old.get("retryVerifiedAt") and args.phase == "base_push" else call(["git", "-C", current_root, "rev-parse", "HEAD"])
    except (Stop, OSError) as exc:
        failure = str(exc)
    with journal(args.session) as state:
        if state["revision"] != image["revision"] or state.get("active", {}).get("token") != token:
            raise Stop("session changed during admission evidence collection")
        for selected in state["prs"]:
            fresh = next(p for p in image["prs"] if p["repo"] == selected["repo"] and p["pr"] == selected["pr"])
            selected["verifiedState"], selected["lastVerifiedAt"] = fresh["verifiedState"], fresh["lastVerifiedAt"]
            if fresh.get("verifiedMerge"):
                selected["verifiedMerge"] = fresh["verifiedMerge"]
            for step_id, entry in fresh["steps"].items():
                if entry.get("submission"):
                    selected["steps"][step_id]["submission"] = entry["submission"]
        if image.get("releasePair"):
            state["releasePair"] = image["releasePair"]
        for field in ("estimate", "initialSample", "quotaEvidence", "admittedStage"):
            if field in image:
                state[field] = image[field]
        if failure:
            state["outcome"] = ("Waiting" if image["outcome"] == "Waiting" else
                                "Deferred" if image.get("releaseAdmission") and image["outcome"] == "Deferred" else
                                "Interrupted" if state["started"] else "Deferred")
            state["reason"] = failure
            if not any(entry["status"] == "in_flight" for target in state["prs"] for entry in target["steps"].values()):
                state["active"] = None
        else:
            state["initialSample"] = image.get("initialSample")
            state["estimate"] = image.get("estimate")
            state["outcome"], state["reason"] = "Admitted", ""
            state["started"] = True
            current = target_for(state, args)
            for selected in state["prs"]:
                fresh = next(p for p in image["prs"] if p["repo"] == selected["repo"] and p["pr"] == selected["pr"])
                selected["verifiedState"], selected["lastVerifiedAt"] = fresh["verifiedState"], fresh["lastVerifiedAt"]
            entry = dict(old, status="in_flight", intentAt=now(), intentRevision=state["revision"] + 1, issue=args.issue,
                         expectedStatus=args.status, token=token)
            entry.pop("supersededBy", None)  # A newly issued intent owns its own read-back duty.
            if expected is not None:
                entry["expectedBody"] = expected
            current["steps"][key] = entry
    if failure:
        raise Stop(failure)
    args.execution_token = token
    return {"token": token, "step": key, "session": args.session}


def issue_read(issue):
    value = gh("issue", "view", issue["id"], "--repo", issue["repo"], "--json", "number,state")
    if not isinstance(value, dict) or type(value.get("number")) is not int or value.get("number") != int(issue["id"]) or value.get("state") not in {"OPEN", "CLOSED"}:
        raise Stop("owned issue state unavailable")
    return value



def comments_read(endpoint):
    pages = gh("api", "--paginate", "--slurp", endpoint)
    if not isinstance(pages, list) or any(not isinstance(page, list) for page in pages):
        raise Stop("comment pages evidence malformed")
    comments = [comment for page in pages for comment in page]
    if any(not isinstance(comment, dict) or not isinstance(comment.get("body"), str) for comment in comments):
        raise Stop("comment content evidence malformed")
    return comments


def closure_read(issue, entry, live=None):
    live = live or issue_read(issue)
    required = entry.get("commentRequired", entry.get("issueStateBefore") != "CLOSED")
    entry["commentRequired"] = required
    entry["currentIssueState"] = live["state"]
    comment = "not_required"
    if required:
        comments = comments_read("repos/%s/issues/%s/comments?per_page=100" % (issue["repo"], issue["id"]))
        comment = "completed" if any(item["body"] == entry.get("expectedComment") for item in comments) else "pending"
    entry["effects"] = {"closure": "completed" if live["state"] == "CLOSED" else "pending", "comment": comment}
    return entry["effects"]["closure"] == "completed" and comment in {"completed", "not_required"}


def proof_root(state, expected_common, preferred):
    for candidate in [preferred, *state["participants"]]:
        if Path(candidate).is_dir():
            try:
                if str(common(candidate)) == expected_common:
                    return candidate
            except Stop:
                pass
    raise Stop("no surviving declared checkout can verify owned git resources")


def tracker_read(state, issue):
    if issue["provider"] == "linear":
        proofs = [entry.get("providerEvidence", {}) for target in state["prs"] for entry in target["steps"].values()
                  if entry.get("phase") == "tracker" and str(entry.get("issue")) == str(issue["id"])]
        return any(proof.get("repo") == issue["repo"] and proof.get("issue") == issue["id"]
                   and proof.get("statusName") == issue["status"] and proof.get("statusId")
                   and newer(proof.get("observedAt"), state.get("recoveryStartedAt")) for proof in proofs)
    if issue["provider"] in {"none", "github_issues"}:
        return issue_read(issue)["state"] == "CLOSED"
    if state.get("releasePair"):
        project_id = state["releasePair"]["projection"].get("projectId")
        if not isinstance(project_id, str) or not project_id:
            raise Stop("frozen release project unavailable")
        owner, name = issue["repo"].split("/")
        statuses = set()
        for nodes in release_pages(RELEASE_TRACKER_QUERY,
                                   {"owner": owner, "repo": name, "issueNumber": int(issue["id"])},
                                   lambda data: data["repository"]["issue"]["projectItems"], 20):
            for node in nodes:
                if (not isinstance(node, dict) or not isinstance(node.get("project"), dict)
                        or not isinstance(node["project"].get("id"), str) or not node["project"]["id"].strip()):
                    raise Stop("release tracker project identity unavailable")
                if node["project"]["id"] != project_id:
                    continue
                status = node.get("status")
                if not isinstance(status, dict) or not isinstance(status.get("name"), str) or not status["name"]:
                    raise Stop("frozen release project status unavailable")
                statuses.add(status["name"])
        if not statuses:
            # Org boards can contain personal-repository issues absent from
            # issue.projectItems. Reuse the owning exact repo/number join,
            # without its short-lived cache, only after primary exhaustion.
            try:
                card = decode(call([sys.executable, str(SCRIPT / "workflow-project-reader.py"),
                                    "--fallback", "--number", str(issue["id"]),
                                    "--project-id", project_id, "--repo", issue["repo"], "--ttl", "0"]))
            except Stop as exc:
                raise Stop("frozen release project board fallback unavailable; restore owning card evidence before recovery") from exc
            if (not isinstance(card, dict) or card.get("project_id") != project_id
                    or not isinstance(card.get("item_id"), str) or not card["item_id"]
                    or not isinstance(card.get("status"), str) or not card["status"]):
                raise Stop("frozen release project board membership/status unavailable")
            statuses.add(card["status"])
        if len(statuses) != 1:
            raise Stop("frozen release project membership missing or conflicting")
        return statuses == {issue["status"]}
    script = 'source "$1/workflow-lib.sh"; cd "$2"; value=$(get_tracker_status_for_issue "$3"); printf "%s\n%s\n%s" "$value" "$(workflow_status_order "$value")" "$(workflow_status_order "$4")"'
    owner = proof_root(state, state["ownerCommonDir"], state["ownerRoot"])
    environment = dict(os.environ, WORKFLOW_MERGE_BUDGET_SESSION=state["session"], WORKFLOW_MERGE_BUDGET_OWNER_ROOT=owner,
                       WORKFLOW_TARGET_GITHUB_REPO=issue["repo"])
    environment.pop("GH_REPO", None)
    value = call(["bash", "-c", script, "budget-read", str(SCRIPT), owner, str(issue["id"]), issue["status"]], env=environment).splitlines()
    if len(value) != 3 or not value[0] or any(re.fullmatch(r"[0-9]+", rank) is None for rank in value[1:]):
        raise Stop("tracker read-back/order evidence unavailable")
    if value[0] == issue["status"]:
        return True
    return issue.get("statusPolicy") == "at_least" and re.fullmatch(r"[0-9]+", value[1]) is not None and re.fullmatch(r"[0-9]+", value[2]) is not None and int(value[1]) >= int(value[2])


def comment_scope(target, entry):
    if entry["phase"] not in {"audit", "hold"} or type(entry.get("auditTarget", target["pr"])) is not int or not isinstance(entry.get("marker"), str) or not entry["marker"]:
        raise Stop("invalid frozen comment scope")
    return (entry["phase"], repo(entry.get("auditRepo", target["repo"])),
            entry.get("auditTarget", target["pr"]), entry.get("marker"))


def comment_order(left, right):
    for entry in (left, right):
        timestamp(entry.get("intentAt"))
        if "intentRevision" in entry and (type(entry["intentRevision"]) is not int or entry["intentRevision"] <= 0):
            raise Stop("invalid comment intent revision")
    if "intentRevision" in left and "intentRevision" in right:
        a, b = left["intentRevision"], right["intentRevision"]
    else:
        a, b = timestamp(left["intentAt"]), timestamp(right["intentAt"])
    return (a > b) - (a < b)


def ordered_comment_group(group):
    for _, _, entry in group:
        comment_order(entry, entry)
    ordered = sorted(group, key=cmp_to_key(lambda a, b: comment_order(a[2], b[2])), reverse=True)
    # Mixed older timestamp/newer revision evidence must form one consistent order.
    for index, (_, _, later) in enumerate(ordered):
        for _, _, earlier in ordered[index + 1:]:
            if comment_order(later, earlier) <= 0:
                raise Stop("ambiguous comment execution chronology")
    return ordered


def supersede_verified_comment(state, target, key):
    latest = target["steps"][key]
    if latest["phase"] not in {"audit", "hold"} or latest["status"] != "completed":
        return
    timestamp(latest.get("verifiedAt"))
    comment_order(latest, latest)
    group = [(p, k, e) for p in state["prs"] for k, e in p["steps"].items()
             if e["phase"] in {"audit", "hold"} and e.get("intentAt")
             and comment_scope(p, e) == comment_scope(target, latest)]
    for previous_target, previous_key, previous in ordered_comment_group(group):
        if previous is not latest and comment_order(previous, latest) < 0:
            previous["supersededBy"] = {"repo": target["repo"], "pr": target["pr"], "step": key}


def supersession_target(state, target, entry):
    reference = entry["supersededBy"]
    if isinstance(reference, str):  # compatible earlier same-PR journal reference
        selected, key = target, reference
    elif isinstance(reference, dict) and set(reference) == {"repo", "pr", "step"} and type(reference["pr"]) is int:
        matches = [p for p in state["prs"] if p["repo"] == repo(reference["repo"]) and p["pr"] == reference["pr"]]
        if len(matches) != 1 or not isinstance(reference["step"], str):
            raise Stop("superseding intent has no frozen owner")
        selected, key = matches[0], reference["step"]
    else:
        raise Stop("invalid superseding intent reference")
    successor = selected["steps"].get(key)
    if (not successor or entry["phase"] not in {"audit", "hold"}
            or comment_scope(target, entry) != comment_scope(selected, successor)
            or successor["status"] != "completed" or not successor.get("verifiedAt")
            or comment_order(entry, successor) >= 0):
        raise Stop("superseding comment is not a later verified owning intent")
    timestamp(successor["verifiedAt"])
    return selected, successor


def release_stamp_read(state, target, entry):
    issue = next((i for i in target["issues"] if i["id"] == str(entry.get("issue"))), None)
    if not issue or not issue.get("releaseStamp"):
        raise Stop("release stamp has no frozen owning issue")
    if issue["provider"] == "linear":
        proof = entry.get("providerEvidence", {})
        if (proof.get("repo") != issue["repo"] or proof.get("issue") != issue["id"]
                or proof.get("releaseVersion") != state["releasePair"]["version"]
                or proof.get("releaseMarker") != state["releasePair"]["projection"].get("linearMarker")
                or not proof.get("markerId")
                or not newer(proof.get("observedAt"), entry.get("intentAt"), state.get("recoveryStartedAt"))):
            raise Stop("current owning Linear release-stamp bridge read-back required")
        return True
    value = gh("api", "repos/%s/issues/%s" % (issue["repo"], issue["id"]))
    if (not isinstance(value, dict) or value.get("number") != int(issue["id"])
            or value.get("state") not in {"open", "closed"} or "milestone" not in value or "pull_request" in value):
        raise Stop("release stamp issue evidence unavailable")
    milestone = value["milestone"]
    if milestone is None:
        return False
    if (not isinstance(milestone, dict) or type(milestone.get("number")) is not int or milestone["number"] <= 0
            or not isinstance(milestone.get("title"), str)):
        raise Stop("release stamp milestone evidence unavailable")
    if milestone["title"] != state["releasePair"]["version"]:
        return False
    entry["verifiedStamp"] = {"milestone": milestone["number"], "version": milestone["title"], "observedAt": now()}
    return True


def release_finalize_read(state, entry):
    projection = state["releasePair"]["projection"]
    if projection["markerProvider"] not in {"github_projects", "github_issues"}:
        raise Stop("release finalization has no owning GitHub marker")
    pages = gh("api", "--paginate", "--slurp", "repos/%s/milestones?state=all&per_page=100" % projection["markerRepo"])
    if not isinstance(pages, list) or any(not isinstance(page, list) for page in pages):
        raise Stop("release milestone pages unavailable")
    milestones = [m for page in pages for m in page]
    if any(not isinstance(m, dict) or not isinstance(m.get("title"), str) for m in milestones):
        raise Stop("release milestone identity unavailable")
    matches = [m for m in milestones if m["title"] == state["releasePair"]["version"]]
    if not matches:
        return False
    if len(matches) != 1:
        raise Stop("release milestone identity ambiguous")
    milestone = matches[0]
    if type(milestone.get("number")) is not int or milestone["number"] <= 0 or milestone.get("state") not in {"open", "closed"}:
        raise Stop("release milestone state unavailable")
    if milestone["state"] != "closed":
        return False
    entry["verifiedMarker"] = {"milestone": milestone["number"], "observedAt": now()}
    return True


def local_merge_absent(target, git_root):
    """Stop for a local merge not verified on the checked-out base; retryable only when nothing shows it ran."""
    ref = "refs/heads/" + target["base"]
    if asks(["git", "-C", git_root, "rev-parse", "--verify", "--quiet", "MERGE_HEAD"]):
        raise Stop("local merge is still in progress; commit or abort it before resume")
    if (asks(["git", "-C", git_root, "show-ref", "--verify", "--quiet", ref])
            and asks(["git", "-C", git_root, "merge-base", "--is-ancestor", target["head"], ref])):
        raise Stop("approved base already contains the PR head but is not checked out here; check it out before resume")
    if target.get("verifiedState") == "merged":
        raise Stop("PR is already merged but its local merge is absent")
    if any(step.get("intentAt") for step in target["steps"].values()
           if step["phase"] in {"base_push", "merge_api", "merge_verify"}):
        raise Stop("local merge is absent although a later merge step was attempted")
    raise Stop("local merge was not performed", {"knownOutstanding": True})


def verify(state, target, entry, seen=None):
    phase = entry["phase"]
    if state.get("releasePair") and phase in {"release_stamp", "tracker", "release_finalize"}:
        release_product_cleanup_read(state)
    git_root = proof_root(state, target["commonDir"], target["root"]) if phase in {"local_merge", "base_push", "remote_delete", "local_cleanup", "policy_skip"} else target["root"]
    if entry.get("supersededBy"):
        seen = set() if seen is None else seen
        identity = (target["repo"], target["pr"], next((k for k, v in target["steps"].items() if v is entry), None))
        if identity in seen:
            raise Stop("cyclic comment supersession")
        seen.add(identity)
        selected, successor = supersession_target(state, target, entry)
        return verify(state, selected, successor, seen)
    if phase in {"merge_api", "merge_verify", "cleanup", "remote_delete", "local_cleanup", "issue_close", "tracker", "policy_skip"}:
        live = pr_read(target)
        target["verifiedState"] = "merged" if live["state"] == "MERGED" else "unmerged"
        target["lastVerifiedAt"] = now()
        if phase in {"merge_api", "merge_verify"}:
            if live["state"] == "MERGED":
                if state.get("releasePair"):
                    regular_release_merge(target, live)
                return True
            if live["state"] == "OPEN" and (live.get("isInMergeQueue") is True or isinstance(live.get("autoMergeRequest"), dict)):
                state["outcome"], state["reason"] = "Waiting", "verified queued/auto-merge submission; resume after live MERGED"
                entry["submission"] = {"observedAt": now(), "state": live["state"], "head": live["headRefOid"]}
                return False
            if live["state"] == "OPEN" and entry.get("exitCode") is not None and entry["exitCode"] != 0:
                raise Stop("failed merge API remains independently OPEN without submission", {"knownOutstanding": True})
            raise Stop("merge outcome not verified")
        if live["state"] != "MERGED":
            raise Stop("follow-up requires verified MERGED")
        if state.get("releasePair") and phase in {"cleanup", "remote_delete", "local_cleanup", "policy_skip", "tracker"}:
            publication_read(state)
            regular_release_merge(state["prs"][1])
    if phase in {"publication", "release_stamp", "release_finalize"}:
        if not state.get("releasePair"):
            raise Stop("release proof has no frozen pair")
        publication_read(state)
        if phase == "publication":
            if target is not state["prs"][0]:
                raise Stop("publication proof has wrong owner")
            return True
        if target is not state["prs"][1]:
            raise Stop("shared release proof has wrong owner")
        regular_release_merge(target)
        return release_stamp_read(state, target, entry) if phase == "release_stamp" else release_finalize_read(state, entry)
    if entry.get("existingMerge") and phase in {"local_merge", "base_push"}:
        return pr_read(target)["state"] == "MERGED"
    if phase == "local_merge":
        # The merge can stop before it fetches the PR head; ancestry needs that commit.
        if not asks(["git", "-C", git_root, "cat-file", "-e", target["head"]]):
            call(["git", "-C", git_root, "fetch", "--no-write-fetch-head", "origin", target["head"]])
        recorded = entry.get("commit")
        if recorded and entry["status"] in {"completed", "uncertain", "in_flight"}:
            if not asks(["git", "-C", git_root, "merge-base", "--is-ancestor", target["head"], recorded]):
                raise Stop("recorded local merge commit does not contain the PR head")
            return True
        # Only the approved base proves the merge: the PR's own branch also contains its head.
        if (call(["git", "-C", git_root, "branch", "--show-current"]) != target["base"]
                or not asks(["git", "-C", git_root, "merge-base", "--is-ancestor", target["head"], "HEAD"])):
            local_merge_absent(target, git_root)
        entry["commit"] = call(["git", "-C", git_root, "rev-parse", "HEAD"])
        return True
    if phase == "base_push":
        commit = entry.get("commit") or entry.get("expectedCommit")
        if not isinstance(commit, str) or not re.fullmatch(r"[0-9a-f]{40}", commit):
            raise Stop("base push has no durable intended commit")
        remote = call(["git", "-C", git_root, "ls-remote", "origin", "refs/heads/" + target["base"]])
        match = re.fullmatch(r"([0-9a-f]{40})\trefs/heads/" + re.escape(target["base"]), remote)
        if not match:
            raise Stop("approved remote base evidence unavailable")
        remote_commit = match[1]
        if remote_commit != commit:
            present = subprocess.run(["git", "-C", git_root, "cat-file", "-e", remote_commit + "^{commit}"], capture_output=True)
            if present.returncode:
                call(["git", "-C", git_root, "fetch", "--no-write-fetch-head", "origin", remote_commit])
            ancestry = subprocess.run(["git", "-C", git_root, "merge-base", "--is-ancestor", commit, remote_commit],capture_output=True)
            if ancestry.returncode:
                behind = subprocess.run(["git", "-C", git_root, "merge-base", "--is-ancestor", remote_commit, commit],capture_output=True)
                if entry.get("exitCode") is not None and entry["exitCode"] != 0 and behind.returncode == 0:
                    raise Stop("failed push remains independently behind durable intended commit", {"knownOutstanding": True})
                raise Stop("durable pushed commit is not verified on current remote base")
        entry["commit"], entry["verifiedRemoteCommit"] = commit, remote_commit
        return True
    if phase in {"audit", "hold"}:
        endpoint = "repos/%s/issues/%s/comments?per_page=100" % (entry.get("auditRepo", target["repo"]), entry.get("auditTarget", target["pr"]))
        comments = comments_read(endpoint)
        expected = entry.get("expectedBody")
        if not expected or not any(c["body"] == expected for c in comments):
            raise Stop("audit body not independently verified", {"knownOutstanding": True})
        return True
    if phase == "remote_delete":
        if state.get("releasePair"):
            return not release_remote_tip_read(state, target)
        value = call(["git", "-C", git_root, "ls-remote", "--heads", "origin", target["branch"]])
        return not value
    if phase == "local_cleanup":
        if entry.get("policySkip") == "caller_worktree_detach_failed":
            callers = [item for item in target.get("worktrees", []) if item["caller"]]
            return bool(call(["git", "-C", git_root, "branch", "--list", target["branch"]])) and any(
                Path(item["root"]).is_dir() and call(["git", "-C", item["root"], "branch", "--show-current"]) == target["branch"]
                and (entry.get("status") == "skipped_by_policy" or bool(call(["git", "-C", item["root"], "status", "--porcelain"]))) for item in callers)
        listing = call(["git", "-C", git_root, "worktree", "list", "--porcelain"])
        for item in target.get("worktrees", []):
            if item["caller"]:
                if not Path(item["root"]).is_dir() or "worktree " + item["root"] not in listing:
                    raise Stop("caller-owned worktree was not retained")
                if call(["git", "-C", item["root"], "branch", "--show-current"]) == target["branch"]:
                    raise Stop("caller-owned worktree still holds deleted branch", {"knownOutstanding": True})
            elif state.get("releasePair"):
                if (not Path(item["root"]).is_dir() or "worktree " + item["root"] not in listing
                        or call(["git", "-C", item["root"], "branch", "--show-current"]) == target["branch"]):
                    raise Stop("release worktree must be retained and switched away", {"knownOutstanding": True})
            elif Path(item["root"]).exists() or "worktree " + item["root"] in listing:
                raise Stop("non-caller merged worktree cleanup not verified", {"knownOutstanding": True})
        return not call(["git", "-C", git_root, "branch", "--list", target["branch"]])
    if phase == "policy_skip":
        if entry.get("skippedPhase") == "remote_delete":
            return bool(call(["git", "-C", git_root, "ls-remote", "--heads", "origin", target["branch"]]))
        return bool(call(["git", "-C", git_root, "branch", "--list", target["branch"]]))
    if phase in {"tracker", "issue_close"}:
        matches = [i for i in target["issues"] if str(i["id"]) == str(entry["issue"])]
        if len(matches) != 1:
            raise Stop("unknown owning issue")
        if phase == "tracker":
            if matches[0]["provider"] == "linear":
                proof = entry.get("providerEvidence", {})
                valid = (proof.get("repo") == matches[0]["repo"] and proof.get("issue") == matches[0]["id"]
                         and proof.get("statusName") == matches[0]["status"] and bool(proof.get("statusId"))
                         and newer(proof.get("observedAt"), entry.get("intentAt"), state.get("recoveryStartedAt")))
                if not valid:
                    raise Stop("current owning Linear bridge read-back required")
                return True
            return tracker_read(state, matches[0])
        return closure_read(matches[0], entry)
    if phase == "cleanup":
        if state.get("releasePair") and target is state["prs"][0]:
            shared = state["prs"][1]
            cleanup = [s for s in shared["steps"].values() if s["phase"] == "cleanup"]
            if len(cleanup) != 1 or cleanup[0]["status"] != "completed":
                raise Stop("shared release cleanup remains unverified", {"knownOutstanding": True})
            return verify(state, shared, cleanup[0])
        if state.get("releaseAdmission"):
            # Each batch already performed its own independent live read-back.
            # The final barrier checks all journal-owned proofs, rather than
            # executing the entire tracker workload again in one window.
            duties = {"tracker", "release_stamp", "release_finalize", "remote_delete", "local_cleanup", "policy_skip"}
            if any(e["status"] not in {"completed", "skipped_by_policy"} or not e.get("verifiedAt")
                   for e in target["steps"].values() if e["phase"] in duties):
                raise Stop("staged release duties lack independent verification", {"knownOutstanding": True})
            return True
        for issue in target["issues"]:
            if issue.get("tracker") and not tracker_read(state, issue):
                raise Stop("owned tracker follow-up remains pending", {"knownOutstanding": True})
            if issue.get("close") and issue_read(issue)["state"] != "CLOSED":
                raise Stop("owned closure follow-up remains pending", {"knownOutstanding": True})
        duties = {"issue_close", "tracker", "remote_delete", "local_cleanup", "policy_skip"}
        if state.get("releasePair"):
            duties |= {"release_stamp", "release_finalize"}
        if any(entry["status"] not in {"completed", "skipped_by_policy"} for entry in target["steps"].values()
               if entry["phase"] in duties):
            raise Stop("individual owned follow-up duties remain unverified", {"knownOutstanding": True})
        for related in target["steps"].values():
            if related["phase"] in duties and not verify(state, target, related):
                raise Stop("completed individual duty no longer verifies")
        return True
    if phase == "recheck":
        pr_read(target)
        return True
    raise Stop("unverifiable phase")


def after(args):
    image = checked_snapshot(args.session)
    target = target_for(image, args)
    key = step_key(args)
    entry = target["steps"].get(key)
    if not entry or entry["status"] != "in_flight":
        raise Stop("completion without durable intent")
    supplied = getattr(args, "execution_token", None) or os.environ.get("WORKFLOW_MERGE_BUDGET_TOKEN")
    active = image.get("active")
    entry["exitCode"] = args.exit_code
    if args.phase != entry["phase"] or str(args.issue) != str(entry.get("issue")) or args.status != entry.get("expectedStatus"):
        raise Stop("completion differs from exact durable intent")
    if not active or supplied != entry.get("token") or supplied != active["token"]:
        raise Stop("completion has no owning execution token")
    if getattr(args, "policy_skip", None):
        if args.phase != "local_cleanup" or args.policy_skip != "caller_worktree_detach_failed":
            raise Stop("undeclared existing cleanup policy")
        entry["policySkip"] = args.policy_skip
    if getattr(args, "no_op", False):
        if args.phase not in {"tracker", "issue_close"}:
            raise Stop("no-op verification unavailable for this phase")
        entry["verifiedNoOp"] = args.phase != "issue_close" or entry.get("issueStateBefore") == "CLOSED"
    failure = None
    try:
        completed = verify(image, target, entry)
        if args.exit_code and image["outcome"] != "Waiting" and args.phase not in {"merge_api", "base_push", "issue_close", "tracker", "audit", "hold", "remote_delete"}:
            raise Stop("command failed; completion cannot follow zero-exit assumptions")
        if not completed and image["outcome"] != "Waiting":
            raise Stop("required follow-up pending or mismatched")
        entry["status"] = ("skipped_by_policy" if entry.get("skippedPhase") or entry.get("policySkip") else "completed") if completed else "pending"
        entry["verifiedAt"] = now()
    except (Stop, OSError) as exc:
        entry["status"] = "uncertain"
        image["outcome"], image["reason"] = "Interrupted", str(exc)
        failure = str(exc)
    with journal(args.session) as state:
        cancellation = state.get("cancellation")
        cancelled = bool(cancellation and cancellation.get("attempt") == image["attempt"])
        cancellation_only = (cancelled and state["revision"] == image["revision"] + 1
                             and cancellation.get("revisionBefore") == image["revision"]
                             and target_for(state, args)["steps"][key].get("token") == supplied)
        if state["revision"] != image["revision"] and not cancellation_only:
            raise Stop("session changed during independent verification")
        if cancelled:
            image["outcome"], image["reason"] = "Interrupted", "execution cancelled; explicit live-verified resume required"
        current = target_for(state, args)
        current["steps"] = target["steps"]
        current["steps"][key] = entry
        try:
            supersede_verified_comment(state, current, key)
        except Stop as exc:
            image["outcome"], image["reason"] = "Interrupted", str(exc)
            failure = str(exc)

        current["verifiedState"], current["lastVerifiedAt"] = target["verifiedState"], target["lastVerifiedAt"]
        if image.get("releasePair"):
            state["releasePair"] = image["releasePair"]
            for selected in state["prs"]:
                fresh = next(p for p in image["prs"] if p["pr"] == selected["pr"] and p["repo"] == selected["repo"])
                if fresh.get("verifiedMerge"):
                    selected["verifiedMerge"] = fresh["verifiedMerge"]
        state["outcome"], state["reason"] = image["outcome"], image["reason"]
        if not getattr(args, "retain_executor", False) and not any(s["status"] == "in_flight" for p in state["prs"] for s in p["steps"].values()):
            state["active"] = None
        complete_if_ready(state)
        if state["outcome"] in {"Interrupted", "Waiting"}:
            failure = state["reason"]
    if failure:
        raise Stop(failure)
    return {"step": key, "status": "completed"}


def resume(args):
    image = checked_snapshot(args.session)
    active = image.get("active")
    if executor_alive(active):
        raise Stop("recorded executor still active")
    if not image.get("projectionComplete"):
        return summary(image)
    linear_entries = [entry for target in image["prs"] for entry in target["steps"].values()
                      if entry["phase"] in {"tracker", "release_stamp"} and any(issue["provider"] == "linear" and str(issue["id"]) == str(entry.get("issue")) for issue in target["issues"])]
    continuation = bool(image.get("recoveryAwaitingProvider") and linear_entries and all(
        entry.get("providerEvidence", {}).get("recoveryGeneration") == image.get("recoveryGeneration")
        and newer(entry.get("providerEvidence", {}).get("observedAt"), image.get("recoveryStartedAt"))
        for entry in linear_entries if entry.get("intentAt")))
    staged_continuation = bool(image.get("releaseAdmission") and image.get("stagedRecoveryPending"))
    if not continuation and not staged_continuation:
        image["recoveryGeneration"] = image.get("recoveryGeneration", 0) + 1
        image["recoveryStartedAt"] = now()
    if image.get("releaseAdmission"):
        image["stagedRecoveryPending"] = True
    image["recoveryAwaitingProvider"] = False
    def recover_entry(target, key, entry):
        try:
            verified = verify(image, target, entry)
        except Stop as exc:
            if exc.evidence and exc.evidence.get("knownOutstanding") and entry["status"] in {"pending", "in_flight", "uncertain"} and entry["phase"] in {"local_cleanup", "cleanup", "audit", "hold", "merge_api", "local_merge", "base_push", "publication"}:
                entry.update(status="pending", retryVerifiedAt=now())
                return
            raise
        if not verified:
            if entry["status"] in {"in_flight", "uncertain"} and entry["phase"] in {"remote_delete", "local_cleanup", "tracker", "issue_close", "release_stamp", "release_finalize"}:
                entry.update(status="pending", retryVerifiedAt=now())
                return
            raise Stop("outstanding or previously completed action cannot be verified")
        entry["status"] = "skipped_by_policy" if entry.get("skippedPhase") or entry.get("policySkip") else "completed"
        entry["verifiedAt"] = now()
        supersede_verified_comment(image, target, key)
    try:
        groups = {}
        for target in image["prs"]:
            for key, entry in target["steps"].items():
                if entry["phase"] in {"audit", "hold"} and (entry.get("intentAt") or entry["status"] != "pending"):
                    groups.setdefault(comment_scope(target, entry), []).append((target, key, entry))
        for group in groups.values():
            for target, key, entry in ordered_comment_group(group):
                recover_entry(target, key, entry)
        for target in image["prs"]:
            live = pr_read(target)
            target["verifiedState"] = "merged" if live["state"] == "MERGED" else "unmerged"
            target["lastVerifiedAt"] = now()
            if live["state"] == "OPEN" and (live.get("isInMergeQueue") is True or isinstance(live.get("autoMergeRequest"), dict)):
                image["outcome"], image["reason"] = "Waiting", "submission remains queued; do not repeat"
                break
            if image.get("releasePair") and live["state"] == "MERGED":
                regular_release_merge(target, live)
                for entry in target["steps"].values():
                    if entry["phase"] in {"merge_api", "merge_verify"} and entry["status"] == "pending":
                        entry.update(status="completed", verifiedAt=now(), reconciledMerge=True)
            for key, entry in target["steps"].items():
                if entry["phase"] in {"audit", "hold"}:
                    continue
                if image.get("releaseAdmission") and entry["phase"] in {"tracker", "release_stamp", "release_finalize"}:
                    # Reconcile provider proofs by their frozen batch below.
                    # Do not read the entire completed prefix before quota.
                    continue
                if entry["status"] in {"in_flight", "uncertain", "completed", "skipped_by_policy"} or entry.get("submission"):
                    recover_entry(target, key, entry)
        else:
            if image.get("releaseAdmission"):
                recover_release_batches(image, recover_entry)
            image["active"], image["started"] = None, False
            image["attempt"] += 1
            admission(image)
            if image["outcome"] == "Admitted":
                if image.get("releaseAdmission"):
                    image["stagedRecoveryPending"] = False
                image.pop("cancellation", None)
            complete_if_ready(image)
    except (Stop, OSError) as exc:
        image["outcome"] = "Deferred"
        image["reason"] = str(exc) if getattr(exc, "evidence", None) == {"budgetDeferred": True} else "unknown outstanding work: " + str(exc)
        image["recoveryAwaitingProvider"] = bool(linear_entries)
    with journal(args.session) as state:
        if state["revision"] != image["revision"]:
            raise Stop("session changed during recovery evidence collection")
        image["history"].append({"outcome": state["outcome"], "at": now(), "initialSample": state.get("initialSample"), "cancellation": state.get("cancellation")})
        if "cancellation" not in image and image["outcome"] in {"Admitted", "Completed"}:
            state.pop("cancellation", None)
        state.update(image)
    return summary(snapshot(args.session))


def recover_release_batches(state, recover_entry):
    """Bound live reconciliation as well as mutations; persist each read-back."""
    generation = state["recoveryGeneration"]
    for stage in state["releaseAdmission"]["stages"]:
        entries = [(target, key, entry) for target, key, entry in stage_entries(state, stage)
                   if entry["phase"] in {"tracker", "release_stamp", "release_finalize"}
                   and entry["status"] in {"in_flight", "uncertain", "completed", "skipped_by_policy"}
                   and entry.get("recoveryVerifiedGeneration") != generation]
        if not entries:
            continue
        # Include completed duties here: their independent recovery reads are
        # real work, even though ordinary admission prices only future writes.
        state["recoveryEstimate"] = estimate_stage(state, stage, recovery=True)
        state["recoverySample"] = sample = budget()
        if sample["remaining"] < state["recoveryEstimate"]["projectedCost"] + state["reserve"]:
            raise Stop("insufficient GraphQL quota for frozen release recovery batch", {"budgetDeferred": True})
        for target, key, entry in entries:
            recover_entry(target, key, entry)
            entry["recoveryVerifiedGeneration"] = generation
    state.pop("recoveryEstimate", None)
    state.pop("recoverySample", None)


def summary(state, final=False):
    result = {k: state.get(k) for k in ("schemaVersion", "session", "revision", "outcome", "reason", "reserve", "estimate", "initialSample", "quotaEvidence", "selectedSet", "projectionComplete", "prs", "releasePair", "releaseAdmission", "admittedStage")}
    if state.get("releaseAdmission"):
        stage = pending_stage(state)
        result["pendingStage"] = stage["id"] if stage else None
        for field in ("stagedRecoveryPending", "recoveryGeneration", "recoveryEstimate", "recoverySample"):
            if field in state:
                result[field] = state[field]
    if result.get("prs") is not None:
        result["prs"] = decode(json.dumps(result["prs"]))
        for target in result["prs"]:
            for entry in target["steps"].values():
                entry.pop("token", None)
    if state["outcome"] == "Admitted" and state.get("active") and not alive(state["active"]["pid"]):
        result["outcome"], result["reason"] = "Interrupted", "stale execution claim; explicit live-verified resume required"
    result["recoveryAction"] = "python3 scripts/development-workflow/workflow-merge-budget.py resume --session " + state["session"]
    result["observedSpend"] = None
    result["spendReason"] = "final evidence unavailable"
    result["concurrentConsumption"] = "sample difference may include other consumers; quota is not reserved"
    if final:
        try:
            last = budget()
            result["finalSample"] = last
            first = state.get("initialSample")
            if not first:
                result["spendReason"] = "initial evidence unavailable"
            elif first["reset"] != last["reset"]:
                result["spendReason"] = "quota window reset"
            elif first["limit"] != last["limit"]:
                result["spendReason"] = "quota limit changed"
            elif last["remaining"] > first["remaining"]:
                result["spendReason"] = "remaining balance increased"
            else:
                result["observedSpend"] = first["remaining"] - last["remaining"]
                result["spendReason"] = None
        except (Stop, OSError) as exc:
            result["finalSample"] = None
            result["finalEvidence"] = getattr(exc, "evidence", None)
            result["spendReason"] = str(exc)
    return result


# updatedAt is Linear's clock and intentAt is ours; neither changes on a re-read.
PROVIDER_CLOCK_SKEW = timedelta(seconds=60)


def provider_evidence_level(evidence, entry):
    """Classify owning proof as request-ids or read-only; None refuses it.

    The official Linear MCP returns no request identifiers (#2267). Only a proof
    that omits both is read-only; a partial, empty or repeated pair is malformed.
    Read-only proof carries the issue's own updatedAt from the independent read:
    after the journaled intent (within PROVIDER_CLOCK_SKEW), unless the caller declares that the current state
    was not produced by this step (statusChange outside-session).
    """
    request_ids = ("mutationRequestId", "readRequestId")
    if any(field in evidence for field in request_ids):
        values = [evidence.get(field) for field in request_ids]
        return "request-ids" if all(isinstance(v, str) and v for v in values) and values[0] != values[1] else None
    outside = evidence.get("statusChange") == "outside-session"
    if "statusChange" in evidence and not outside:
        return None
    try:
        updated = timestamp(evidence.get("updatedAt"))
        coherent = updated <= timestamp(evidence.get("observedAt"))
        after_intent = outside or updated > timestamp(entry.get("intentAt")) - PROVIDER_CLOCK_SKEW
    except Stop:
        return None
    return "read-only" if coherent and after_intent else None


def provider(args):
    evidence = decode(Path(args.evidence).read_text())
    if not isinstance(evidence, dict):
        raise Stop("malformed provider evidence")
    checked_snapshot(args.session)
    with journal(args.session) as state:
        target = target_for(state, args)
        entry = target["steps"].get(step_key(args))
        issue = next((i for i in target["issues"] if str(i["id"]) == str(args.issue)), None)
        expected_status = state["releasePair"]["version"] if args.phase == "release_stamp" and state.get("releasePair") else (issue or {}).get("status")
        if (not entry or not issue or issue["provider"] != "linear" or args.phase not in {"tracker", "release_stamp"}
                or entry.get("phase") != args.phase or str(entry.get("issue")) != str(args.issue)
                or entry.get("expectedStatus") != expected_status
                or entry.get("status") not in {"in_flight", "uncertain", "completed"}):
            raise Stop("provider proof has no declared intent/owner")
        active = state.get("active") or {}
        if any(alive(child["pid"]) or group_alive(child["group"]) for child in active.get("children", [])):
            raise Stop("recorded mutating child still active; provider proof cannot release execution claim")
        fields = (("releaseVersion", "releaseMarker", "markerId") if args.phase == "release_stamp" else ("statusName", "statusId"))
        match = (evidence.get("releaseVersion") == expected_status and evidence.get("releaseMarker") == state["releasePair"]["projection"].get("linearMarker")
                 if args.phase == "release_stamp" else evidence.get("statusName") == issue["status"])
        level = provider_evidence_level(evidence, entry)
        valid = (evidence.get("provider") == "linear" and evidence.get("issue") == issue["id"] and
                 evidence.get("repo") == issue["repo"] and match and
                 isinstance(evidence.get(fields[-1]), str) and evidence[fields[-1]] and level and
                 newer(evidence.get("observedAt"), entry.get("intentAt"), state.get("recoveryStartedAt")))
        if not valid:
            entry["status"] = "uncertain"
            state["outcome"], state["reason"] = "Interrupted", "provider read-back unavailable or mismatched"
        else:
            proof_fields = (("mutationRequestId", "readRequestId") if level == "request-ids" else
                            ("updatedAt", *(["statusChange"] if "statusChange" in evidence else [])))
            entry["providerEvidence"] = {k: evidence[k] for k in ("provider", "issue", "repo", *fields, *proof_fields, "observedAt")}
            entry["providerEvidence"]["evidenceLevel"] = level
            entry["providerEvidence"]["recoveryGeneration"] = state.get("recoveryGeneration", 0)
            entry["status"] = "completed"
            entry["verifiedAt"] = now()
            if not any(s["status"] == "in_flight" for p in state["prs"] for s in p["steps"].values()):
                state["active"] = None
            complete_if_ready(state)
    if not valid:
        raise Stop("provider read-back unavailable or mismatched")
    return {"status": "completed"}


def release_cleanup(args):
    """Drive existing provider helpers inside the pair's declared cleanup child."""
    state = checked_snapshot(args.session)
    pair = state.get("releasePair")
    if not pair or not state.get("projectionComplete"):
        raise Stop("release cleanup requires a complete explicit pair session")
    if (args.version != pair["version"] or args.branch != pair["branch"] or args.base != pair["backportBase"]
            or args.product_repo != pair.get("productRepo")
            or (str(Path(args.evidence).resolve()) if args.evidence else None) != pair.get("evidenceFile")):
        raise Stop("release cleanup arguments differ from frozen owning pair")
    target = state["prs"][1]
    if set(args.scope_issue or []) - {i["id"] for i in target["issues"]}:
        raise Stop("release cleanup caller expands frozen scope")
    active = state.get("active") or {}
    cleanup_id, cleanup_entry = next((k, e) for k, e in target["steps"].items() if e["phase"] == "cleanup")
    nested = bool(cleanup_entry["status"] == "in_flight"
                  and os.environ.get("WORKFLOW_MERGE_BUDGET_TOKEN") == active.get("token") == cleanup_entry.get("token")
                  and any(c["pid"] == args.executor_pid and c["step"] == cleanup_id and c["repo"] == target["repo"]
                          and c["pr"] == target["pr"] for c in active.get("children", [])))
    remote_tip_error = "remote release branch tip changed; preserve new commits and restore the frozen head before explicit session recovery"

    def run(selected, key, entry, argv, status=None):
        invocation = [sys.executable, str(SCRIPT / "workflow-merge-budget.py"), "run-step", "--session", args.session,
                      "--repo", selected["repo"], "--pr", str(selected["pr"]), "--phase", entry["phase"], "--step", key]
        if entry.get("issue") is not None:
            invocation += ["--issue", str(entry["issue"]), "--status", status]
        try:
            call(invocation + ["--", *argv])
        except Stop:
            # Nested executor stderr is intentionally not trusted/forwarded.
            # Recover this diagnostic from fresh frozen-ref evidence instead.
            if entry["phase"] in {"cleanup", "remote_delete"} and any(
                    e["phase"] == "remote_delete" for e in selected["steps"].values()):
                git_root = proof_root(state, selected["commonDir"], selected["root"])
                remote_ref = "refs/heads/" + pair["branch"]
                remote_tip = call(["git", "-C", git_root, "ls-remote", "origin", remote_ref])
                if remote_tip and remote_tip.split() != [pair["head"], remote_ref]:
                    raise Stop(remote_tip_error)
            raise

    staged = bool(state.get("releaseAdmission"))
    if staged and active:
        raise Stop("staged cleanup requires no active executor; recover explicitly")
    if staged and (state.get("stagedRecoveryPending") or state["outcome"] not in {"Admitted", "Completed"}):
        raise Stop("staged cleanup requires completed explicit recovery and admission")
    if not nested and not staged:
        if active:
            raise Stop("release cleanup is not the owning child; explicit recovery required")
        if cleanup_entry["status"] == "pending":
            if not args.argv:
                raise Stop("release cleanup driver requires original helper argv")
            run(target, cleanup_id, cleanup_entry, args.argv + ["--release-head", pair["head"]])
        elif cleanup_entry["status"] != "completed" or not verify(state, target, cleanup_entry):
            raise Stop("shared cleanup requires explicit live-verified recovery")
        state = checked_snapshot(args.session)
        production = state["prs"][0]
        key, entry = next((k,e) for k,e in production["steps"].items() if e["phase"] == "cleanup")
        if entry["status"] == "pending":
            run(production, key, entry, ["true"])
        elif entry["status"] != "completed" or not verify(state, production, entry):
            raise Stop("production cleanup barrier requires explicit recovery")
        return summary(checked_snapshot(args.session), False)

    # Scope and publication are read again at the mutation boundary; inherited
    # environment or an old component cleanup JSON cannot discharge these duties.
    if not staged:
        # Staged mutation hooks already recheck this scope at admission. Avoid
        # another full projection before the pending stage's quota check.
        release_scope_check(state)
    publication_read(state)
    regular_release_merge(target)
    owner = proof_root(state, state["ownerCommonDir"], state["ownerRoot"])
    issue_by_id = {i["id"]: i for i in target["issues"]}
    phases = ("remote_delete", "local_cleanup", "policy_skip", "release_stamp", "tracker", "release_finalize")
    if staged:
        ordered = [(key, entry) for stage in state["releaseAdmission"]["stages"]
                   for selected, key, entry in stage_entries(state, stage)
                   if selected is target and entry["phase"] in phases]
    else:
        ordered = [(key, entry) for phase in phases for key, entry in target["steps"].items()
                   if entry["phase"] == phase]
    for key, original in ordered:
        phase = original["phase"]
        current = checked_snapshot(args.session)
        selected = current["prs"][1]
        entry = selected["steps"][key]
        if entry["status"] in {"completed", "skipped_by_policy"}:
            if staged and phase in {"tracker", "release_stamp", "release_finalize"}:
                # Normal execution or explicit recovery already read this duty
                # back independently. Reusing that journal-owned proof avoids
                # an unpriced, growing prefix before the next pending batch.
                if not entry.get("verifiedAt"):
                    raise Stop("completed release duty lacks durable proof; recover explicitly")
                continue
            if not verify(current, selected, entry):
                raise Stop("completed release duty no longer verifies")
            continue
        if entry["status"] != "pending":
            raise Stop("uncertain release duty requires explicit recovery")
        status = None
        argv = ["true"]
        if phase in {"release_stamp", "tracker", "release_finalize"}:
            if phase == "release_stamp":
                status = pair["version"]
                function, values = "record_release_for_issue_best_effort", [entry["issue"], status]
                if issue_by_id[entry["issue"]]["provider"] == "linear":
                    print("LINEAR_RELEASE_ACTION_REQUIRED issue=%s version=%s marker=%s" %
                          (entry["issue"], status, json.dumps(pair["projection"]["linearMarker"], sort_keys=True)), file=sys.stderr)
            elif phase == "tracker":
                status = issue_by_id[entry["issue"]]["status"]
                function, values = "update_tracker_status_best_effort", [entry["issue"], status, pair["projection"]["mergedStatus"]]
            else:
                function, values = "finalize_release_marker_best_effort", [pair["version"]]
            # Function names are fixed here; values are positional argv, never shell source.
            script = 'set -e; source "$1/workflow-lib.sh"; cd "$2"; shift 2; ' + function + ' "$@" >&2'
            argv = ["bash", "-c", script, "release-budget", str(SCRIPT), owner, *values]
        elif phase == "remote_delete":
            git_root = proof_root(current, selected["commonDir"], selected["root"])
            remote_ref = "refs/heads/" + pair["branch"]
            remote_tip = call(["git", "-C", git_root, "ls-remote", "origin", remote_ref])
            if remote_tip:
                if remote_tip.split() != [pair["head"], remote_ref]:
                    raise Stop(remote_tip_error)
                # Bind deletion to this exact SHA even if the ref advances
                # between the read and push; no history replacement occurs.
                argv = ["git", "-C", git_root, "push", "origin", "--delete", pair["branch"],
                        "--force-with-lease=" + remote_ref + ":" + pair["head"]]
        elif phase == "local_cleanup":
            git_root = proof_root(current, selected["commonDir"], selected["root"])
            # Preserve worktrees; reuse the frozen participant already on
            # the base, refusing tracked changes or ambiguous ownership.
            if call(["git", "-C", git_root, "branch", "--list", pair["branch"]]):
                if call(["git", "-C", git_root, "status", "--porcelain", "--untracked-files=no"]):
                    raise Stop("selected release worktree has tracked changes; local cleanup pending")
                listing = call(["git", "-C", git_root, "worktree", "list", "--porcelain"])
                bases = [block.splitlines()[0][9:] for block in listing.split("\n\n")
                         if "branch refs/heads/" + pair["backportBase"] in block.splitlines()]
                if len(bases) > 1:
                    raise Stop("release base worktree ownership ambiguous")
                base_root = str(root(bases[0])) if bases else git_root
                if base_root not in current["participants"] or str(common(base_root)) != selected["commonDir"]:
                    raise Stop("release base worktree is not a frozen participant")
                if call(["git", "-C", base_root, "status", "--porcelain", "--untracked-files=no"]):
                    raise Stop("release base worktree has tracked changes")
                if base_root != git_root:
                    # Keep both checkouts. Update the already occupied base,
                    # then detach the selected checkout onto that same ref.
                    script = 'set -e; git -C "$1" fetch origin; git -C "$1" pull --ff-only origin "$2"; git -C "$3" switch --detach "$2"; git -C "$1" branch -d "$4"'
                    argv = ["bash", "-c", script, "release-budget", base_root, pair["backportBase"], git_root, pair["branch"]]
                else:
                    script = 'set -e; git -C "$1" fetch origin; git -C "$1" switch "$2"; git -C "$1" pull --ff-only origin "$2"; git -C "$1" branch -d "$3"'
                    argv = ["bash", "-c", script, "release-budget", git_root, pair["backportBase"], pair["branch"]]
        run(selected, key, entry, argv, status)
    if staged:
        # All provider batches are verified before either cleanup barrier.
        for number in (pair["backportPr"], pair["productionPr"]):
            current = checked_snapshot(args.session)
            selected = next(p for p in current["prs"] if p["pr"] == number)
            key, entry = next((k, e) for k, e in selected["steps"].items() if e["phase"] == "cleanup")
            if entry["status"] == "pending":
                run(selected, key, entry, ["true"])
            elif entry["status"] != "completed" or not verify(current, selected, entry):
                raise Stop("staged cleanup barrier requires explicit recovery")
    return {"sharedDutiesVerified": True, "releasePair": pair}


def main():
    parser = argparse.ArgumentParser(description=__doc__, epilog=(
        'Release manifests may opt in with "releaseAdmission": '
        '{"mode":"staged","trackerBatchSize":1} alongside a complete releasePair. '
        'Batch size is 1–100; stages retain one journal and require fresh quota and verified recovery.'))
    parser.add_argument("command", choices=["begin", "before-step", "after-step", "run-step", "resume", "report", "check", "record-provider-result", "project-release", "release-cleanup"])
    parser.add_argument("--input")
    parser.add_argument("--repo-root")
    parser.add_argument("--target-root")
    parser.add_argument("--reserve")
    parser.add_argument("--session")
    parser.add_argument("--step")
    parser.add_argument("--repo")
    parser.add_argument("--pr", type=int)
    parser.add_argument("--phase", choices=sorted(PHASES))
    parser.add_argument("--issue")
    parser.add_argument("--status")
    parser.add_argument("--head")
    parser.add_argument("--base")
    parser.add_argument("--branch")
    parser.add_argument("--audit-repo")
    parser.add_argument("--audit-target", type=int)
    parser.add_argument("--marker")
    parser.add_argument("--expected-file")
    parser.add_argument("--exit-code", type=int, default=0)
    parser.add_argument("--executor-pid", type=int)
    parser.add_argument("--evidence")
    parser.add_argument("--version")
    parser.add_argument("--provider")
    parser.add_argument("--product-repo")
    parser.add_argument("--release-field", default="")
    parser.add_argument("--release-label-prefix", default="release/")
    parser.add_argument("--issue-repo")
    parser.add_argument("--project-id")
    parser.add_argument("--merged-status", default="Merged")
    parser.add_argument("--released-status", default="Released")
    parser.add_argument("--scope-issue", action="append")
    parser.add_argument("--followup-only", action="store_true")
    parser.add_argument("--require-merge-scope", action="store_true")
    parser.add_argument("--policy-skip", choices=["caller_worktree_detach_failed"])
    parser.add_argument("--no-op", action="store_true")
    parser.add_argument("--retain-executor", action="store_true")
    parser.add_argument("--continue-intent", action="store_true")
    parser.add_argument("--final", action="store_true")
    raw = sys.argv[1:]
    argv = raw[raw.index("--") + 1:] if "--" in raw else []
    args = parser.parse_args(raw[:raw.index("--")] if "--" in raw else raw)
    args.argv = argv
    previous_signals = {}
    cancelled_signal = None
    try:
        if args.repo is not None:
            args.repo = repo(args.repo)
        if args.audit_repo is not None:
            args.audit_repo = repo(args.audit_repo)
        if args.command == "project-release":
            result = project_release(args)
        elif args.command == "release-cleanup":
            result = release_cleanup(args)
        elif args.command == "begin":
            if not args.input and not (args.repo and args.pr and args.head and args.base):
                raise Stop("begin requires selected manifest or explicit single PR/repo/head/base")
            result = begin(args)
        elif args.command in {"resume", "report", "check"}:
            if not args.session:
                raise Stop("session required")
            if args.command == "resume":
                result = resume(args)
            else:
                state = snapshot(args.session)
                if args.command == "check":
                    context(state)
                    if args.repo_root is not None and (str(root(args.repo_root)) not in state["participants"] or str(common(args.repo_root)) != state["ownerCommonDir"]):
                        raise Stop("owner checkout differs from durable session binding")
                    if args.pr is None and args.phase == "audit":
                        candidates = [p for p in state["prs"] if any(
                            v["phase"] == "audit" and (args.step is None or v.get("id") == args.step) and v.get("auditTarget") == args.audit_target
                            and (args.audit_repo is None or repo(v.get("auditRepo")) == args.audit_repo)
                            and (args.marker is None or v.get("marker") == args.marker)
                            for v in p["steps"].values())]
                        if len(candidates) != 1:
                            raise Stop("audit destination does not have a unique frozen owner")
                        selected = candidates[0]
                    else:
                        selected = target_for(state, args)
                    if args.require_merge_scope:
                        phases = {entry["phase"] for entry in selected["steps"].values()}
                        if not state.get("projectionComplete") or not {"merge_api", "merge_verify", "cleanup"}.issubset(phases):
                            raise Stop("session has no complete frozen merge and mandatory follow-up scope")
                    if args.head is not None and args.head != selected["head"]:
                        raise Stop("reviewed head differs from frozen selection")
                    if args.branch is not None and args.branch != selected["branch"]:
                        raise Stop("cleanup branch differs from frozen selected PR")
                    if args.base is not None and args.base != selected["base"]:
                        raise Stop("approved base differs from frozen selection")
                    if args.phase is not None:
                        matches = [(k, v) for k, v in selected["steps"].items()
                                   if v["phase"] == args.phase
                                   and (args.step is None or k == args.step)
                                   and (args.audit_repo is None or repo(v.get("auditRepo")) == args.audit_repo)
                                   and (args.audit_target is None or v.get("auditTarget") == args.audit_target)
                                   and (args.marker is None or v.get("marker") == args.marker)
                                   and (args.issue is None or str(v.get("issue")) == str(args.issue))]
                        if args.phase == "tracker" and args.step is None:
                            active = state.get("active") or {}
                            owned = [x for x in matches if x[1]["status"] == "in_flight"
                                     and any(args.executor_pid == child["pid"] and child["step"] == x[0] for child in active.get("children", []))
                                     and os.environ.get("WORKFLOW_MERGE_BUDGET_TOKEN") == active.get("token") == x[1].get("token")]
                            matches = owned if len(owned) == 1 else [x for x in matches if x[1]["status"] == "pending"][:1]
                        if len(matches) != 1:
                            raise Stop("operation not uniquely frozen in manifest")
                result = summary(state, args.final)
                if args.command == "check" and args.phase is not None:
                    result["step"] = result["stepId"] = matches[0][0]
                    result["selectedRepo"], result["selectedPR"] = selected["repo"], selected["pr"]
                    resolved = matches[0][1]
                    active = state.get("active") or {}
                    result["stepStatus"] = resolved["status"]
                    result["nestedExecutionAuthorized"] = bool(
                        resolved["status"] == "in_flight"
                        and os.environ.get("WORKFLOW_MERGE_BUDGET_TOKEN") == active.get("token") == resolved.get("token")
                        and any(args.executor_pid == child["pid"] and child["step"] == matches[0][0] and child["repo"] == selected["repo"] and child["pr"] == selected["pr"] for child in active.get("children", []))
                        and (args.expected_file is None or Path(args.expected_file).read_text() == resolved.get("expectedBody")))
                if args.command == "check":
                    result["admissionValid"] = result["outcome"] == "Admitted"
                    result["definitiveAdmission"] = bool(state["started"])
        else:
            if not args.session or not args.repo or not args.pr or not args.phase:
                raise Stop("session and selected repo/PR/phase required")
            if args.command == "before-step":
                result = before(args)
            elif args.command == "after-step":
                result = after(args)
            elif args.command == "record-provider-result":
                result = provider(args)
            else:
                if not argv:
                    raise Stop("run-step requires argv after --")
                args.executor_pid = os.getpid()
                intent = before(args)
                child = None
                def interrupted(signum, frame):
                    nonlocal cancelled_signal
                    previous_mask = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM, signal.SIGINT})
                    try:
                        if cancelled_signal is None:
                            with journal(args.session) as state:
                                entry = target_for(state, args)["steps"][step_key(args)]
                                if entry.get("token") != intent["token"]:
                                    raise Stop("cancelled execution lost its durable intent")
                                state["cancellation"] = {"signal": signum, "at": now(), "attempt": state["attempt"],
                                    "revisionBefore": state["revision"]}
                                state["outcome"], state["reason"] = "Interrupted", "execution cancelled; explicit live-verified resume required"
                            cancelled_signal = signum
                        if child is not None:
                            try:
                                os.killpg(child.pid, signum)
                            except (ProcessLookupError, PermissionError):
                                # Gone, or on macOS only exited members left to reap.
                                pass
                    finally:
                        signal.pthread_sigmask(signal.SIG_SETMASK, previous_mask)
                for signum in (signal.SIGTERM, signal.SIGINT):
                    previous_signals[signum] = signal.signal(signum, interrupted)
                env = dict(os.environ, WORKFLOW_MERGE_BUDGET_SESSION=args.session,
                           WORKFLOW_MERGE_BUDGET_TOKEN=intent["token"])
                env.pop("GH_REPO", None)
                env.pop("WORKFLOW_TARGET_GITHUB_REPO", None)
                read_fd, write_fd = os.pipe()
                gate = ('import os,sys; fd=int(sys.argv[1]); permission=os.read(fd,1); '
                        'os.close(fd); '
                        'sys.exit(2) if permission != b"1" else os.execvpe(sys.argv[2],sys.argv[2:],os.environ)')
                try:
                    owner_binding = snapshot(args.session)
                    selected = target_for(owner_binding, args)
                    child_cwd = None
                    if args.phase in {"local_merge", "base_push", "merge_api", "merge_verify", "remote_delete"}:
                        child_cwd = proof_root(owner_binding, selected["commonDir"], selected["root"])
                        if checkout_repo(child_cwd) != selected["repo"]:
                            raise Stop("mutation checkout differs from frozen selected repository")
                        env["GH_REPO"] = selected["repo"]
                    elif args.phase in {"tracker", "issue_close", "release_stamp"}:
                        owning_issue = next(issue for issue in selected["issues"] if str(issue["id"]) == str(args.issue))
                        env["GH_REPO"] = owning_issue["repo"]
                        env["WORKFLOW_TARGET_GITHUB_REPO"] = owning_issue["repo"]
                    elif args.phase == "release_finalize":
                        env["GH_REPO"] = owner_binding["releasePair"]["projection"]["markerRepo"]
                        env["WORKFLOW_TARGET_GITHUB_REPO"] = env["GH_REPO"]
                    elif args.phase in {"audit", "hold"}:
                        env["GH_REPO"] = repo(selected["steps"][step_key(args)]["auditRepo"])
                    env["WORKFLOW_MERGE_BUDGET_OWNER_ROOT"] = proof_root(owner_binding, owner_binding["ownerCommonDir"], owner_binding["ownerRoot"])
                    env["WORKFLOW_MERGE_BUDGET_PR"] = str(args.pr)
                    env["WORKFLOW_MERGE_BUDGET_REPO"] = selected["repo"]
                    child = subprocess.Popen([sys.executable, "-c", gate, str(read_fd), *argv],
                                             env=env, cwd=child_cwd, pass_fds=(read_fd,), start_new_session=True)
                except (Stop, OSError) as exc:
                    os.close(read_fd)
                    os.close(write_fd)
                    with journal(args.session) as state:
                        entry = target_for(state, args)["steps"][step_key(args)]
                        if entry.get("token") != intent["token"] or entry["status"] != "in_flight":
                            raise Stop("execution intent changed during failed launch")
                        entry["status"] = "uncertain"
                        state["outcome"], state["reason"] = "Interrupted", "mutation child could not launch: " + str(exc)
                        if not any(step["status"] == "in_flight" for target in state["prs"] for step in target["steps"].values()):
                            state["active"] = None
                    raise Stop("mutation child could not launch") from exc
                os.close(read_fd)
                try:
                    with journal(args.session) as state:
                        if state.get("active", {}).get("token") != intent["token"] or state["outcome"] != "Admitted":
                            raise Stop("executor claim changed or cancelled before child publication")
                        state["active"]["childPid"] = child.pid
                        state["active"]["childGroup"] = child.pid
                        state["active"].setdefault("children", []).append({"pid": child.pid, "group": child.pid,
                            "step": step_key(args), "repo": args.repo, "pr": args.pr})
                    if cancelled_signal is not None:
                        raise Stop("execution cancelled before mutation permission")
                    os.write(write_fd, b"1")
                finally:
                    os.close(write_fd)
                args.exit_code = child.wait()
                try:
                    Path.cwd()
                except FileNotFoundError:
                    retained = snapshot(args.session)
                    os.chdir(proof_root(retained, retained["ownerCommonDir"], retained["ownerRoot"]))
                if not group_ended(child.pid):
                    with journal(args.session) as state:
                        state["outcome"], state["reason"] = "Interrupted", "mutating descendant still active; live verification must wait"
                        target_for(state, args)["steps"][step_key(args)]["status"] = "uncertain"
                    raise Stop("mutating descendant still active; live verification must wait")
                result = after(args)
                result["childExitCode"] = args.exit_code
        print(json.dumps(result, sort_keys=True))
        return 0 if cancelled_signal is None and (args.command == "report" or result.get("outcome") not in {"Deferred", "Waiting", "Interrupted"}) else 2
    except (Stop, OSError, KeyError, TypeError, ValueError) as exc:
        outcome = "Deferred" if args.command == "begin" else "Interrupted"
        if args.session:
            try:
                outcome = snapshot(args.session)["outcome"]
            except (Stop, OSError, KeyError):
                pass
        print(json.dumps({"outcome": outcome, "reason": str(exc), "session": args.session}), file=sys.stderr)
        return 2
    finally:
        for signum, previous in previous_signals.items():
            signal.signal(signum, previous)


if __name__ == "__main__":
    sys.exit(main())
