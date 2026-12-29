#!/usr/bin/env python3
"""Identify, resolve and publish deferrable local-ai-reviewer findings (#2344).

No network and no configuration reads. Every input arrives through standard
input or a file, because finding texts can be long. Callers read the comments,
the permissions and the head history; this module never grants that authority.

Commands:
  build    reviewer key=value output -> findings and their ledger record
  forms    marker candidates (JSON lines) -> the well-formed deferrals
  resolve  ledger record + valid deferrals -> what is covered and what is not
  insert   comment body + findings + deferrals -> body with the published block
  recover  earlier summaries + identifiers -> location and text, hash-checked
"""

import argparse
import hashlib
import json
import re
import sys

PLATFORM = "local-ai-reviewer"
FINDING = re.compile(r"lf-[0-9a-f]{16}")
SHA256 = re.compile(r"[0-9a-f]{64}")
OWNER = r"[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?"
REPO = r"[A-Za-z0-9._-]+"
NUMBER = r"[1-9][0-9]*"
LOCAL_ISSUE = re.compile(rf"#({NUMBER})")
QUALIFIED_ISSUE = re.compile(rf"({OWNER}/{REPO})#({NUMBER})")
ISSUE_URL = re.compile(rf"https://github\.com/({OWNER}/{REPO})/issues/({NUMBER})/?")
TRACKER_ID = re.compile(r"[A-Z][A-Z0-9]*-[1-9][0-9]*")
SLUG = re.compile(rf"{OWNER}/{REPO}")

SUMMARY_HEADER = "### Automated Reviewer Loop Summary"
FOOTER = "*Posted automatically by `pr-review-loop.sh`.*"
FINDING_MARKER = "<!-- reviewer-loop-finding:v1 "
FINDING_LINE = re.compile(r"^<!-- reviewer-loop-finding:v1 (\{[^\n]*\}) -->$", re.M)
PRE = re.compile(r"^<pre>(.*?)</pre>$", re.M | re.S)
ENTITY = re.compile(r"&#([0-9]{1,7});")
SAFE = re.compile(r"[A-Za-z0-9 ,.]")
GUARD_PHRASE = re.compile(r"no blocking pr feedback", re.I)
# Consumers strip "*" from the comment before they search it, so the ledger
# form of a reason must not hide the words behind one either.
LEDGER_RESULT = re.compile("(" + r"\**".join("result") + r"[*\s]*)[:=]", re.I)
LEDGER_PHRASE = re.compile(
    r"\**".join("no") + r"(\**) (?=[* ]*" + r"\**".join("blocking") + ")", re.I)

COLLAPSE_OVER = 500
COMMENT_LIMIT = 65000

WHY = {
    "framework_entry": "added by the framework",
    "unknown_origin": "its origin is unknown",
    "no_text": "it has no text",
    "shared_identifier": "another finding has the same identifier",
}


def digest(text):
    return hashlib.sha256(text.encode("utf-8", "replace")).hexdigest()


def positive_int(value):
    return type(value) is int and value > 0


def finding_id(path, line, text_sha):
    compact = json.dumps([path, line, text_sha], ensure_ascii=False,
                         separators=(",", ":"))
    return "lf-" + digest(compact)[:16]


# --- build ------------------------------------------------------------------

def build(output):
    """Findings of one verdict from the adapter's key=value output (P2, P3)."""
    values = {}
    for row in output.split("\n"):
        key, sep, value = row.partition("=")
        if sep:
            values.setdefault(key, value)

    def count(key):
        value = values.get(key, "")
        return int(value) if re.fullmatch(r"[0-9]{1,6}", value) else 0

    findings = []
    for index in range(1, count("BLOCKING_COUNT") + 1):
        prefix = "BLOCKING_%d_" % index
        text = values.get(prefix + "BODY", "").replace("\\n", "\n").strip()
        path, line = values.get(prefix + "PATH", ""), values.get(prefix + "LINE", "")
        findings.append({"id": finding_id(path, line, digest(text)), "path": path,
                         "line": line, "text": text,
                         "origin": values.get(prefix + "ORIGIN", "")})
    seen = {}
    for item in findings:
        seen[item["id"]] = seen.get(item["id"], 0) + 1
    for item in findings:
        origin = item.pop("origin")
        if origin == "framework":
            why = "framework_entry"
        elif origin != "reviewer":
            why = "unknown_origin"
        elif not item["text"]:
            why = "no_text"
        elif seen[item["id"]] > 1:
            why = "shared_identifier"
        else:
            why = ""
        item.update(deferrable=not why, why=why)
    record = {"reported": count("BLOCKING_REPORTED_COUNT"),
              "listed": count("BLOCKING_LISTED_COUNT"),
              "items": [{k: f[k] for k in ("id", "deferrable", "why")} for f in findings]}
    return {"findings": findings, "blocking_findings": record}


# --- forms ------------------------------------------------------------------

def follow_up_ok(value, repo, pr):
    """The accepted forms of BR6; the pull request itself is never one."""
    if not isinstance(value, str):
        return False
    if TRACKER_ID.fullmatch(value):
        return True
    match = LOCAL_ISSUE.fullmatch(value)
    if match:
        return int(match[1]) != pr
    match = QUALIFIED_ISSUE.fullmatch(value) or ISSUE_URL.fullmatch(value)
    if not match or match[1].split("/")[1] in (".", ".."):
        return False
    return match[1].lower() != repo.lower() or int(match[2]) != pr


def comment_link(repo, pr, comment_id):
    """Built only from checked values, never copied from a comment."""
    if not (isinstance(repo, str) and SLUG.fullmatch(repo)
            and positive_int(pr) and positive_int(comment_id)):
        return ""
    return "https://github.com/%s/pull/%d#issuecomment-%d" % (repo, pr, comment_id)


def ledger_text(value):
    """A reason stored as JSON must not read as a result line to a guard."""
    value = LEDGER_RESULT.sub(lambda m: m[1] + " ", value)
    return LEDGER_PHRASE.sub(lambda m: m[0][:-1], value)


def forms(lines, repo, pr):
    accepted = []
    for row in lines.split("\n"):
        if not row.strip():
            continue
        candidate = json.loads(row)
        payload = candidate.get("payload")
        if not isinstance(payload, dict) or payload.get("platform") != PLATFORM:
            continue
        finding, follow_up = payload.get("finding"), payload.get("follow_up")
        link = comment_link(repo, pr, candidate.get("comment_id"))
        if (not isinstance(finding, str) or not FINDING.fullmatch(finding)
                or not follow_up_ok(follow_up, repo, pr) or not link):
            continue
        accepted.append({"finding": finding, "by": candidate["by"],
                         "reason": ledger_text(candidate["reason"]),
                         "follow_up": follow_up,
                         "comment_id": candidate["comment_id"], "comment_url": link,
                         "created_at": candidate["created_at"]})
    return accepted


# --- resolve ----------------------------------------------------------------

def read_blocking(record):
    """The items of a well-formed blocking_findings object, else None."""
    data = record.get("blocking_findings")
    if not isinstance(data, dict) or not isinstance(data.get("items"), list):
        return None
    if any(type(data.get(k)) is not int for k in ("reported", "listed")):
        return None
    for item in data["items"]:
        if (not isinstance(item, dict) or not isinstance(item.get("id"), str)
                or not FINDING.fullmatch(item["id"])
                or type(item.get("deferrable")) is not bool):
            return None
    return data["items"]


def resolve(record, deferrals):
    """Dependence rule (P4) and coverage (P6) of one ledger record.

    `deferrals` is None when they could not be read: nothing is covered then.
    """
    if not isinstance(record, dict):
        raise ValueError("invalid record")
    result, items = record.get("result"), read_blocking(record)
    reason, applied = record.get("raw_reason"), record.get("finding_deferrals")
    has_deferrals = "finding_deferrals" in record
    counts = record.get("blocking_findings") if items is not None else {}
    countable = bool(items) and counts["reported"] == counts["listed"] == len(items)
    by_finding = {}
    for entry in deferrals or []:
        by_finding.setdefault(entry["finding"], entry)
    covered = [bool(countable and i["deferrable"] and i["id"] in by_finding)
               for i in items or []]
    named = ([d.get("finding") if isinstance(d, dict) else None for d in applied]
             if isinstance(applied, list) else [])
    known = {i["id"] for i in items or []}

    required, dependence = [], "unreadable"
    if result == "clean" and reason == "finding_deferral":
        if countable and named and known == set(named):
            dependence, required = "dependent", sorted(known)
    elif result == "clean":
        if not has_deferrals and "blocking_findings" not in record:
            dependence = "independent"
    elif result == "needs_fixes":
        if not has_deferrals or applied == []:
            dependence = "independent"
        elif countable and named and all(n in known for n in named):
            dependence, required = "dependent", sorted(set(named))
    covered_ids = {i["id"] for i, ok in zip(items or [], covered) if ok}
    return {"dependence": dependence, "countable": countable,
            "required_covered": all(r in covered_ids for r in required),
            "all_covered": bool(covered) and all(covered),
            "applied": [by_finding[i["id"]]
                        for i, ok in zip(items or [], covered) if ok],
            "remaining": [i for i, ok in enumerate(covered) if not ok]}


# --- encoding ---------------------------------------------------------------

def escape(value, special, keep=""):
    """Write every special character, and the start of a guard phrase, with
    `special`. Letters, digits, space, comma, period and `keep` stay as is."""
    starts = {m.start() for m in GUARD_PHRASE.finditer(value)}
    return "".join(
        c if i not in starts and (SAFE.fullmatch(c) or c in keep) else special(c)
        for i, c in enumerate(value))


def html(value, keep=""):
    return escape(value, lambda c: "&#%d;" % ord(c), keep)


def code(value):
    return "<code>" + html(value) + "</code>"


def json_string(value):
    def unit(char):
        raw = char.encode("utf-16-be", "surrogatepass")
        return "".join("\\u%02x%02x" % (raw[i], raw[i + 1]) for i in range(0, len(raw), 2))
    return '"' + escape(value, unit) + '"'


def decode(encoded):
    """The exact inverse of html(text, "\\n"); None for anything else."""
    encoded = encoded.replace("\r\n", "\n")
    if re.search(r"[^A-Za-z0-9 ,.\n]", ENTITY.sub("", encoded)):
        return None
    if any(int(n) > 0x10FFFF for n in ENTITY.findall(encoded)):
        return None
    return ENTITY.sub(lambda m: chr(int(m[1])), encoded)


# --- insert -----------------------------------------------------------------

def location(finding):
    if finding.get("path") is None:
        return "location not available"
    place = finding["path"] or "no path"
    return code(place + (":" + finding["line"] if finding["line"] else ""))


def published_text(finding, cut, repo, pr):
    text = finding.get("text")
    source = comment_link(repo, pr, finding.get("source_comment_id"))
    origin = " See the [summary](%s) that first published it." % source if source else ""
    if text is None:
        return ["The text was cut in an earlier summary and is not repeated here." + origin, ""]
    if not text:
        return ["The finding has no text.", ""]
    shown = text if cut is None or len(text) <= cut else text[:cut]
    rows = []
    if shown:
        rows = ["<pre>" + html(shown, "\n") + "</pre>", ""]
        if len(text) > COLLAPSE_OVER:
            rows = ["<details>", "<summary>Finding text, %d characters</summary>" % len(text),
                    ""] + rows + ["</details>", ""]
    if len(shown) < len(text):
        rows += ["The text was cut: %d characters are missing.%s"
                 % (len(text) - len(shown), origin), ""]
    return rows


def published_finding(finding, cut, repo, pr, deferral=None, countable=True):
    rows = []
    if finding.get("path") is not None:
        text_sha = finding.get("text_sha256") or digest(finding.get("text") or "")
        marker = ",".join('"%s":%s' % (k, json_string(v)) for k, v in (
            ("id", finding["id"]), ("path", finding["path"]),
            ("line", finding["line"]), ("text_sha256", text_sha)))
        rows += [FINDING_MARKER + "{" + marker + "} -->", ""]
    if deferral is not None:
        status = "deferred"
    elif not countable:
        status = "cannot be deferred: the verdict's list does not match its count"
    elif finding["deferrable"]:
        status = "can be deferred"
    else:
        status = "cannot be deferred: " + WHY.get(finding.get("why"), "unknown reason")
    rows += ["%s at %s, %s." % (code(finding["id"]), location(finding), status), ""]
    if deferral is not None:
        link = comment_link(repo, pr, deferral["comment_id"])
        if not link:
            raise ValueError("deferral without a usable comment link")
        rows += ["Deferred by %s to %s. Reason: %s ([comment](%s))" % (
            code(deferral["by"]), code(deferral["follow_up"]),
            code(deferral["reason"]), link), ""]
    return rows + published_text(finding, cut, repo, pr)


def block(data, cut):
    repo, pr = data["repository"], data["pr_number"]
    deferrals = {d["finding"]: d for d in data.get("deferrals") or []}
    countable = data.get("countable", True)
    blocking = [f for f in data["findings"] if f["id"] not in deferrals]
    deferred = [f for f in data["findings"] if f["id"] in deferrals]
    rows = []
    if blocking or not countable:
        rows += ["**Blocking findings from local-ai-reviewer:**", ""]
        for finding in blocking:
            rows += published_finding(finding, cut, repo, pr, countable=countable)
        if not countable:
            rows += ["The reviewer's list of findings does not match its own count, "
                     "so none of them can be deferred.", ""]
    if deferred:
        rows += ["**Deferred by human decision:**", ""]
        for finding in deferred:
            rows += published_finding(finding, cut, repo, pr, deferrals[finding["id"]])
    return "\n".join(rows) + "\n" if rows else ""


def insert_summary(data):
    """Place the block before the footer, with the texts cut to one common
    length, the largest that fits. Returns (body, fits)."""
    rows = data["body"].split("\n")
    if FOOTER not in rows:
        raise ValueError("summary without footer")
    at = rows.index(FOOTER)
    before, after = "\n".join(rows[:at]) + "\n", "\n".join(rows[at:])
    budget = data.get("limit", COMMENT_LIMIT) - len((before + after).encode("utf-8"))

    def size(cut):
        return len(block(data, cut).encode("utf-8"))

    cut = None
    if size(None) > budget:
        # Between two consecutive text lengths the set of cut texts is fixed
        # and the size grows with the cut, so each interval is searched alone.
        lengths = sorted({len(f["text"]) for f in data["findings"] if f.get("text")} | {0})
        cut = 0
        for low, high in reversed(list(zip(lengths, lengths[1:]))):
            if size(low) > budget:
                continue
            high -= 1
            while low < high:
                middle = (low + high + 1) // 2
                if size(middle) <= budget:
                    low = middle
                else:
                    high = middle - 1
            cut = low
            break
    return before + block(data, cut) + after, size(cut) <= budget


def insert_disposition(data):
    """Append the deferred findings to a disposition comment body (P13)."""
    deferrals = data.get("deferrals") or []
    if not deferrals:
        return data["body"]
    rows = ["## Deferred Reviewer Findings", "",
            "| Finding | Author | Reason | Follow-up | Comment |",
            "| --- | --- | --- | --- | --- |"]
    for entry in deferrals:
        link = comment_link(data["repository"], data["pr_number"], entry["comment_id"])
        if not link:
            raise ValueError("deferral without a usable comment link")
        rows.append("| %s | [comment](%s) |" % (" | ".join(
            code(entry[k]) for k in ("finding", "by", "reason", "follow_up")), link))
    return data["body"].rstrip("\n") + "\n\n" + "\n".join(rows) + "\n"


# --- recover ----------------------------------------------------------------

def recover(pages, wanted):
    """Location and text per identifier from earlier summaries.

    The identifier is a hash over location and text, so an altered summary
    cannot change what is shown under it."""
    comments = [c for page in pages for c in (page if isinstance(page, list) else [page])]
    comments = [c for c in comments if isinstance(c, dict) and isinstance(c.get("body"), str)
                and c["body"].startswith(SUMMARY_HEADER)]
    comments.sort(key=lambda c: (str(c.get("created_at") or ""),
                                 c["id"] if positive_int(c.get("id")) else 0))
    found = {}
    for comment in comments:
        body = comment["body"].replace("\r\n", "\n")
        marks = list(FINDING_LINE.finditer(body))
        for index, mark in enumerate(marks):
            try:
                data = json.loads(mark[1])
                ident, path, line, text_sha = (
                    data[k] for k in ("id", "path", "line", "text_sha256"))
            except (ValueError, KeyError, TypeError):
                continue
            if (ident not in wanted or any(not isinstance(v, str) for v in (path, line, text_sha))
                    or not SHA256.fullmatch(text_sha)
                    or finding_id(path, line, text_sha) != ident):
                continue
            entry = found.setdefault(ident, {
                "id": ident, "path": path, "line": line, "text": None,
                "text_sha256": text_sha, "source_comment_id": comment.get("id")})
            if entry["text"] is not None:
                continue
            if text_sha == digest(""):
                entry["text"] = ""
                continue
            end = marks[index + 1].start() if index + 1 < len(marks) else len(body)
            encoded = PRE.search(body, mark.end(), end)
            text = decode(encoded[1]) if encoded else None
            if text is not None and digest(text) == text_sha:
                entry["text"] = text
    return [found.get(ident) or {"id": ident, "path": None, "line": None, "text": None,
                                 "text_sha256": "", "source_comment_id": None}
            for ident in wanted]


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("build", "forms", "resolve", "insert", "recover"):
        command = commands.add_parser(name)
        command.add_argument("--input", default="-", help="file to read; - is standard input")
        if name == "forms":
            command.add_argument("--repo", required=True)
            command.add_argument("--pr", required=True, type=int)
        if name == "insert":
            command.add_argument("--into", choices=("summary", "disposition"), default="summary")
    args = parser.parse_args()
    status = 0
    try:
        if args.input == "-":
            raw = sys.stdin.buffer.read()
        else:
            with open(args.input, "rb") as source:
                raw = source.read()
        text = raw.decode("utf-8", "replace")
        if args.command == "build":
            output = build(text)
        elif args.command == "forms":
            output = forms(text, args.repo, args.pr)
        elif args.command == "resolve":
            data = json.loads(text)
            output = resolve(data["record"], data["deferrals"])
        elif args.command == "recover":
            data = json.loads(text)
            output = recover(data["pages"], data["ids"])
        else:
            data = json.loads(text)
            if args.into == "disposition":
                body = insert_disposition(data)
            else:
                body, fits = insert_summary(data)
                status = 0 if fits else 3
            sys.stdout.buffer.write(body.encode("utf-8"))
            return status
    except (ValueError, OSError, TypeError, KeyError, AttributeError, RecursionError):
        # Never include finding or comment text in diagnostics.
        print("local finding deferral: invalid or unavailable input", file=sys.stderr)
        return 2
    print(json.dumps(output, ensure_ascii=False, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
