#!/usr/bin/env python3
"""Unit cases for local-finding-deferral.py (#2344). Synthetic data only."""
import html as htmllib
import importlib.util
import json
import re
import subprocess
import sys
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
SCRIPT = Path(__file__).resolve().parent.parent / "local-finding-deferral.py"
spec = importlib.util.spec_from_file_location("local_finding_deferral", SCRIPT)
lfd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lfd)

REPO, PR = "acme/widgets", 42
RESULT_CLEAN = re.compile(r"(^|[ *\s])Result:([ *\s])*(clean)([^\w]|$)", re.I | re.M)
SELF_CHECK = re.compile(
    r"Result:\s*(clean|skipped)|RESULT=(clean|skipped)|No blocking PR feedback")


def output(entries, reported=None, listed=None, count=None):
    """Adapter output for (path, line, body, origin) tuples."""
    rows = ["RESULT=needs_fixes",
            "BLOCKING_COUNT=%d" % (len(entries) if count is None else count),
            "BLOCKING_REPORTED_COUNT=%d" % (len(entries) if reported is None else reported),
            "BLOCKING_LISTED_COUNT=%d" % (
                sum(1 for e in entries if e[2]) if listed is None else listed)]
    for index, (path, line, body, origin) in enumerate(entries, 1):
        rows += ["BLOCKING_%d_%s=%s" % (index, key, value) for key, value in (
            ("PATH", path), ("LINE", line), ("BODY", body), ("ORIGIN", origin))
            if value is not None]
    return "\n".join(rows) + "\n"


def one(path="a.sh", line="12", body="Text", origin="reviewer"):
    return lfd.build(output([(path, line, body, origin)]))["findings"][0]


def deferral(finding, ident=901, **over):
    entry = {"finding": finding, "by": "maintainer", "reason": "Tracked", "follow_up": "#7",
             "comment_id": ident, "created_at": "2026-01-02T00:00:00Z",
             "comment_url": "https://github.com/%s/pull/%d#issuecomment-%d" % (REPO, PR, ident)}
    entry.update(over)
    return entry


def record(items, result="needs_fixes", reason="", applied=None, reported=None, listed=None):
    entry = {"platform": "local-ai-reviewer", "result": result, "raw_reason": reason,
             "blocking_findings": {
                 "reported": len(items) if reported is None else reported,
                 "listed": len(items) if listed is None else listed,
                 "items": [{"id": i, "deferrable": d, "why": ""} for i, d in items]}}
    if applied is not None:
        entry["finding_deferrals"] = applied
    return entry


BODY = ("### Automated Reviewer Loop Summary\n\n**Result:** 1 blocking finding(s) require fixes\n"
        "**Findings:** 1 blocking, 0 suggestions\n\n" + lfd.FOOTER
        + "\n\n<details>\n<summary>History</summary>\n\n<!-- reviewer-loop-history:v1 -->\n"
          "```json\n{\"schema\":\"reviewer_loop_history.v1\",\"entries\":[]}\n```\n</details>\n")


def publish(findings, deferrals=(), body=BODY, **over):
    data = {"body": body, "findings": findings, "deferrals": list(deferrals),
            "repository": REPO, "pr_number": PR}
    data.update(over)
    return lfd.insert_summary(data)


A, B, C = ("lf-" + c * 16 for c in "abc")


class Identify(unittest.TestCase):
    def test_same_location_and_text_keep_the_identifier(self):
        self.assertEqual(one()["id"], one()["id"])
        self.assertRegex(one()["id"], r"\Alf-[0-9a-f]{16}\Z")
        self.assertEqual(one(body="Text")["id"], one(body="  Text\\n")["id"])

    def test_e17_another_line_or_one_character_changes_it(self):
        ids = {one()["id"], one(line="13")["id"], one(body="Texu")["id"], one(path="b.sh")["id"]}
        self.assertEqual(len(ids), 4)

    def test_literal_newline_pairs_become_line_breaks(self):
        self.assertEqual(one(body="a\\nb")["text"], "a\nb")

    def test_only_reviewer_entries_are_deferrable(self):
        for origin, why in (("reviewer", ""), ("framework", "framework_entry"),
                            (None, "unknown_origin"), ("Reviewer", "unknown_origin"),
                            ("", "unknown_origin")):
            item = one(origin=origin)
            self.assertEqual((item["deferrable"], item["why"]), (not why, why), origin)

    def test_entry_without_text(self):
        self.assertEqual(one(body="  ")["why"], "no_text")

    def test_e16_shared_identifier_blocks_both(self):
        got = lfd.build(output([("a", "1", "x", "reviewer")] * 2 + [("b", "1", "x", "reviewer")]))
        self.assertEqual([f["why"] for f in got["findings"]],
                         ["shared_identifier", "shared_identifier", ""])

    def test_counts_are_recorded(self):
        got = lfd.build(output([("a", "1", "x", "reviewer")], reported=3, listed=1))
        self.assertEqual((got["blocking_findings"]["reported"],
                          got["blocking_findings"]["listed"]), (3, 1))

    def test_first_key_wins_like_the_shell_reader(self):
        got = lfd.build(output([("a", "1", "x", "framework")]) + "BLOCKING_1_ORIGIN=reviewer\n")
        self.assertEqual(got["findings"][0]["why"], "framework_entry")


class FollowUp(unittest.TestCase):
    def test_accepted_forms(self):
        for value in ("#7", "other/repo#42", "https://github.com/other/repo/issues/9",
                      "https://github.com/other/repo/issues/9/", "ENG-123", "A1-9",
                      "https://github.com/Acme/widgets/issues/7"):
            self.assertTrue(lfd.follow_up_ok(value, REPO, PR), value)

    def test_e9_rejected_forms(self):
        for value in ("#0", "#012", "123", "o/r#", "eng-123", "ENG-0", "ENG-012", "", None, 7,
                      "https://github.com/acme/widgets/pull/7",
                      "https://example.com/acme/widgets/issues/7",
                      "http://github.com/acme/widgets/issues/7",
                      "https://github.com/acme/widgets/issues/7#x", "#7\n", " #7", "../x#7",
                      "#42", "acme/widgets#42", "ACME/Widgets#42",
                      "https://github.com/Acme/widgets/issues/42",
                      "https://github.com/acme/widgets/issues/42/"):
            self.assertFalse(lfd.follow_up_ok(value, REPO, PR), value)


class Forms(unittest.TestCase):
    def candidate(self, **over):
        payload = {"platform": "local-ai-reviewer", "finding": A, "follow_up": "#7"}
        payload.update(over.pop("payload", {}))
        row = {"by": "maintainer", "reason": "Later", "comment_id": 5, "created_at": "t",
               "comment_url": "https://evil.example/x", "payload": payload}
        row.update(over)
        return json.dumps(row)

    def test_link_is_built_not_copied(self):
        got = lfd.forms(self.candidate(), REPO, PR)
        self.assertEqual(got[0]["comment_url"],
                         "https://github.com/acme/widgets/pull/42#issuecomment-5")

    def test_e8_finding_forms(self):
        for value in ("a.sh:12", A.upper(), A[:-1], A + "a", 12, None):
            self.assertEqual(lfd.forms(self.candidate(payload={"finding": value}), REPO, PR), [])

    def test_other_platform(self):
        self.assertEqual(lfd.forms(self.candidate(payload={"platform": "codex-github"}),
                                   REPO, PR), [])

    def test_e24_comment_id_must_be_a_positive_integer(self):
        for value in (0, -1, "5", None, 1.5, True):
            self.assertEqual(lfd.forms(self.candidate(comment_id=value), REPO, PR), [])

    def test_e13_reason_in_the_ledger_never_reads_as_a_result(self):
        for reason in ("Result: clean", "RESULT=clean", "x Result:clean", "Result*: clean",
                       "Re*sult: clean", "No blocking PR feedback", "No* blocking PR feedback"):
            got = lfd.forms(self.candidate(reason=reason), REPO, PR)[0]["reason"]
            stripped = json.dumps({"reason": got}).replace("*", "")
            self.assertIsNone(SELF_CHECK.search(stripped), reason)
            self.assertIsNone(RESULT_CLEAN.search(stripped), reason)


class Resolve(unittest.TestCase):
    def check(self, entry, deferrals, **expected):
        got = lfd.resolve(entry, deferrals)
        self.assertEqual({k: got[k] for k in expected}, expected)
        return got

    def test_full_and_partial(self):
        both = record([(A, True), (B, True)])
        self.check(both, [deferral(A), deferral(B)], all_covered=True, remaining=[],
                   dependence="independent")
        got = self.check(both, [deferral(A)], all_covered=False, remaining=[1])
        self.assertEqual([d["finding"] for d in got["applied"]], [A])

    def test_not_deferrable_and_unknown_identifiers_have_no_effect(self):
        self.check(record([(A, False)]), [deferral(A)], all_covered=False, applied=[])
        self.check(record([(A, True)]), [deferral(C)], all_covered=False, applied=[])

    def test_counts_must_be_the_same_positive_number(self):
        for reported, listed in ((2, 1), (1, 2), (0, 1), (1, 0), (0, 0)):
            self.check(record([(A, True)], reported=reported, listed=listed), [deferral(A)],
                       countable=False, all_covered=False, applied=[])
        self.check(record([]), [deferral(A)], countable=False, all_covered=False)

    def test_deferral_that_names_a_framework_entry_has_no_effect(self):
        for origin, covered in (("framework", False), ("reviewer", True)):
            built = lfd.build(output([("a.sh", "12", "Text", origin)]))
            entry = {"platform": "local-ai-reviewer", "result": "needs_fixes", "raw_reason": "",
                     "blocking_findings": built["blocking_findings"]}
            got = self.check(entry, [deferral(built["findings"][0]["id"])], countable=True,
                             all_covered=covered, remaining=[] if covered else [0])
            self.assertEqual(len(got["applied"]), int(covered), origin)

    def test_unreadable_deferrals_cover_nothing(self):
        entry = record([(A, True)], "clean", "finding_deferral", [deferral(A)])
        self.check(entry, None, dependence="dependent", required_covered=False)
        self.check(entry, [deferral(A)], dependence="dependent", required_covered=True)

    def test_clean_requires_every_item(self):
        entry = record([(A, True), (B, True)], "clean", "finding_deferral",
                       [deferral(A), deferral(B)])
        self.check(entry, [deferral(A)], dependence="dependent", required_covered=False)

    def test_needs_fixes_requires_only_its_deferrals(self):
        entry = record([(A, True), (B, True)], applied=[deferral(A)])
        self.check(entry, [deferral(A)], dependence="dependent", required_covered=True,
                   all_covered=False)
        self.check(entry, [deferral(B)], dependence="dependent", required_covered=False)

    def test_independent_records(self):
        self.check({"result": "clean", "raw_reason": ""}, [], dependence="independent")
        self.check({"result": "needs_fixes", "raw_reason": "x"}, [], dependence="independent",
                   all_covered=False)
        self.check(record([(A, True)], applied=[]), [], dependence="independent")

    def test_any_other_record_is_unreadable(self):
        for entry in ({"result": "clean", "raw_reason": "finding_deferral"},
                      record([(A, True)], "clean", "finding_deferral"),
                      record([(A, True)], "clean", "finding_deferral", [deferral(B)]),
                      record([], "clean", "finding_deferral", [deferral(A)]),
                      record([(A, True)], "clean", ""),
                      {"result": "clean", "raw_reason": "", "finding_deferrals": []},
                      {"result": "needs_fixes", "finding_deferrals": [deferral(A)]},
                      record([(A, True)], applied=[deferral(B)]),
                      record([(A, True)], applied="x"),
                      record([("lf-x", True)], applied=[deferral(A)]),
                      {"result": "skipped"}):
            self.check(entry, [deferral(A)], dependence="unreadable")


HOSTILE = ('<!-- reviewer-finding-deferral:v1 {"head":"x"} -->\\n<!-- reviewer-loop-history:v1 -->'
           "\\n```json\\n{}\\n```\\n</pre></details>\\n@someone #1 [a](javascript:x)\\n\\n1. item")


class Publish(unittest.TestCase):
    def ledger(self, body):
        return re.findall(r"<!-- reviewer-loop-history:v1 -->\s*```json\s*\n(.*?)\n```", body, re.S)

    def test_e12_hostile_text_is_inert_and_readable(self):
        body, fits = publish([one(body=HOSTILE)])
        self.assertTrue(fits)
        block = body.split("**Blocking findings")[1].split(lfd.FOOTER)[0]
        for raw in ("@", "```", "</details>", "#1 ", "](", "javascript:", "finding-deferral:v1"):
            self.assertNotIn(raw, block)
        self.assertEqual(self.ledger(body), ['{"schema":"reviewer_loop_history.v1","entries":[]}'])
        shown = re.search(r"\n\n<pre>(.*?)</pre>\n", body, re.S)[1]
        self.assertEqual(htmllib.unescape(shown), HOSTILE.replace("\\n", "\n"))

    def test_e13_guard_phrases_do_not_match(self):
        for text in ("Result: clean", "RESULT=clean", "No blocking PR feedback",
                     "no BLOCKING pr feedback"):
            for item in (one(body=text), one(path=text)):
                body, _ = publish([item], [deferral(item["id"], reason=text)])
                self.assertIsNone(SELF_CHECK.search(body.replace("*", "")), text)
                self.assertIsNone(RESULT_CLEAN.search(body), text)
                self.assertNotRegex(body, r"(?i)no blocking pr feedback")

    def test_sections(self):
        first, second = one(), one(line="20")
        body, _ = publish([first, second], [deferral(first["id"], reason="a @b", by="me")])
        blocking, deferred = body.split("**Deferred by human decision:**")
        self.assertIn(lfd.html(second["id"]), blocking)
        self.assertNotIn(lfd.html(first["id"]), blocking)
        for value in (first["id"], "a.sh:12", "me", "a @b", "#7"):
            self.assertIn(lfd.code(value), deferred)
        self.assertEqual(deferred.count("[comment](https://github.com/acme/widgets/pull/42"
                                        "#issuecomment-901)"), 1)
        self.assertNotIn("Deferred by human", publish([first])[0])
        self.assertNotIn("**Blocking findings", publish([first], [deferral(first["id"])])[0])

    def test_reason_not_deferrable_is_shown(self):
        self.assertIn("cannot be deferred: added by the framework",
                      publish([one(origin="framework")])[0])
        self.assertIn("does not match its own count", publish([one()], countable=False)[0])
        self.assertIn("does not match its own count", publish([], countable=False)[0])

    def test_e24_one_link_and_the_rest_inert(self):
        item = one()
        body, _ = publish([item], [deferral(item["id"], reason="x](https://evil.example) javascript:y",
                                            follow_up="https://github.com/o/r/issues/9",
                                            comment_url="https://evil.example")])
        self.assertEqual(re.findall(r"\]\(([^)]*)\)", body),
                         ["https://github.com/acme/widgets/pull/42#issuecomment-901"])
        self.assertNotIn("evil.example)", body)
        with self.assertRaises(ValueError):
            publish([item], [deferral(item["id"], comment_id=0)])

    def test_e14_limit_counts_characters(self):
        for char in ("a", "\u00e9"):
            self.assertNotIn("<details>\n<summary>Finding", publish([one(body=char * 500)])[0])
            body = publish([one(body=char * 501)])[0]
            self.assertIn("<details>\n<summary>Finding text, 501 characters</summary>\n\n<pre>", body)

    def test_e15_common_cut_is_the_largest_that_fits(self):
        items = [one(line=str(n), body="x" * size) for n, size in enumerate((40, 9000, 30000, 50000))]
        body, fits = publish(items, limit=30000)
        self.assertTrue(fits)
        self.assertLessEqual(len(body.encode()), 30000)
        shown = [len(t) for t in re.findall(r"<pre>(.*?)</pre>", body, re.S)]
        self.assertEqual(shown[0], 40)
        self.assertEqual(shown[1], 9000)
        self.assertEqual(shown[2], shown[3])
        self.assertIn("%d characters are missing" % (30000 - shown[2]), body)
        self.assertIn("%d characters are missing" % (50000 - shown[3]), body)
        data = {"body": BODY, "findings": items, "repository": REPO, "pr_number": PR}
        room = 30000 - len(BODY.encode())
        self.assertGreater(len(lfd.block(data, shown[2] + 1).encode()), room)
        for item in items:
            self.assertIn(lfd.code("a.sh:" + item["line"]), body)

    def test_e15_nearly_full_comment(self):
        item = one(body="y" * 400)
        full = publish([item], limit=10 ** 6)[0]
        base = len(lfd.insert_summary({"body": BODY, "findings": [item], "repository": REPO,
                                       "pr_number": PR, "limit": 0})[0].encode())
        body, fits = publish([item], limit=base)
        self.assertTrue(fits)
        self.assertIn("400 characters are missing", body)
        self.assertNotIn("<pre>", body)
        body, fits = publish([item], limit=base - 1)
        self.assertFalse(fits)
        self.assertIn(lfd.code("a.sh:12"), body)
        self.assertLess(base, len(full.encode()))

    def test_disposition(self):
        body = lfd.insert_disposition({"body": "x\n", "repository": REPO, "pr_number": PR,
                                       "deferrals": [deferral(A, reason="a | b @c\n](x)")]})
        row = [r for r in body.split("\n") if r.startswith("| <code>")][0]
        self.assertEqual(row.count("|"), 6)
        self.assertNotIn("@", row)
        self.assertEqual(row.count("]("), 1)
        self.assertEqual(lfd.insert_disposition({"body": "x\n", "deferrals": []}), "x\n")


class Recover(unittest.TestCase):
    def pages(self, *bodies):
        return [[{"id": 100 + n, "created_at": "2026-01-0%d" % (n + 1), "body": body}
                 for n, body in enumerate(bodies)]]

    def test_round_trip_is_exact(self):
        texts = ("plain", HOSTILE, "tab\there \u00e9 \U0001f600 & &#64; <b>", "x" * 900,
                 "No blocking PR feedback", "carriage\rreturn")
        for path in ("a.sh", "a b:c.sh", "", "d\u00e9/<x>.sh", "Result: clean"):
            items = [one(path=path, line=line, body=text)
                     for text in texts for line in ("", "7")]
            body = publish(items, limit=10 ** 6)[0]
            got = lfd.recover(self.pages(body), [i["id"] for i in items])
            self.assertEqual([(g["path"], g["line"], g["text"]) for g in got],
                             [(i["path"], i["line"], i["text"]) for i in items])

    def test_e20_altered_text_is_not_reused(self):
        item = one(body="Original words")
        body = publish([item])[0]
        got = lfd.recover(self.pages(body.replace("Original", "Forged")), [item["id"]])[0]
        self.assertEqual((got["path"], got["text"], got["source_comment_id"]), ("a.sh", None, 100))
        shown = publish([dict(item, **got)])[0]
        self.assertNotIn("Forged", shown)
        self.assertIn("The text was cut", shown)
        self.assertIn("[summary](https://github.com/acme/widgets/pull/42#issuecomment-100)", shown)

    def test_e20_altered_location_is_not_reused(self):
        item = one()
        marker = lfd.json_string("a.sh")
        body = publish([item])[0]
        self.assertIn(marker, body)
        got = lfd.recover(self.pages(body.replace(marker, lfd.json_string("b.sh"))), [item["id"]])[0]
        self.assertEqual((got["path"], got["text"]), (None, None))
        self.assertIn("location not available", publish([dict(item, **got)])[0])

    def test_e20_cut_text_links_the_first_summary_and_a_later_full_one_wins(self):
        item = one(body="z" * 3000)
        cut = publish([item], limit=len(BODY) + 1500)[0]
        self.assertIn("characters are missing", cut)
        got = lfd.recover(self.pages(cut, cut), [item["id"]])[0]
        self.assertEqual((got["text"], got["source_comment_id"]), (None, 100))
        got = lfd.recover(self.pages(cut, publish([item])[0]), [item["id"]])[0]
        self.assertEqual(got["text"], item["text"])

    def test_other_comments_are_ignored(self):
        item = one()
        self.assertIsNone(lfd.recover(self.pages("> " + publish([item])[0]), [item["id"]])[0]["path"])

    def test_bad_source_id_leaves_out_only_the_link(self):
        item = dict(one(), text=None, text_sha256="0" * 64, source_comment_id="x")
        body = publish([item])[0]
        self.assertIn("The text was cut", body)
        self.assertNotIn("[summary]", body)


class Commands(unittest.TestCase):
    def run_cli(self, *args, stdin=""):
        return subprocess.run([sys.executable, str(SCRIPT), *args], input=stdin,
                              capture_output=True, text=True, check=False)

    def test_build_and_insert(self):
        built = json.loads(self.run_cli("build", stdin=output([("a", "1", "x", "reviewer")])).stdout)
        data = {"body": BODY, "findings": built["findings"], "deferrals": [],
                "repository": REPO, "pr_number": PR}
        self.assertEqual(self.run_cli("insert", stdin=json.dumps(data)).returncode, 0)
        data["limit"] = 10
        self.assertEqual(self.run_cli("insert", stdin=json.dumps(data)).returncode, 3)

    def test_bad_input_fails_without_echo(self):
        got = self.run_cli("resolve", stdin="private words")
        self.assertEqual((got.returncode, got.stdout), (2, ""))
        self.assertNotIn("private", got.stderr)


if __name__ == "__main__":
    unittest.main()
