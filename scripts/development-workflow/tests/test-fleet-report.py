#!/usr/bin/env python3
"""Unit tests for fleet-report.py (#1744), suite T1.

One method per edge case E1 to E22 of the plan's parser-risk addendum
(docs/specs/developments/20261211094045_1744-structured-fleet-reports/,
plan "Testing Strategy"), plus the D8 classification table. The module is
loaded by path; FLEET_REPORT_PY=<path> loads a planted copy instead
(planted-violation proofs). The CLI outcomes are covered by
test-fleet-report.sh, which runs this file first.
"""

import importlib.util
import json
import os
import sys
import unittest

MODULE_PATH = os.environ.get("FLEET_REPORT_PY") or os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "fleet-report.py")
_spec = importlib.util.spec_from_file_location("fleet_report", MODULE_PATH)
fr = importlib.util.module_from_spec(_spec)
sys.modules[_spec.name] = fr
_spec.loader.exec_module(fr)

LOCATION = "~/.git/workflow-fleet-reports/20261211T000000Z-smoke-project-item-abcdef.md"
SHORT = "workflow-fleet-reports/20261211T000000Z-smoke-project-item-abcdef.md"


def item(**fields):
    data = {"scope": "item", "reason": "A short reason"}
    data.update(fields)
    return data


def build(data):
    problems, report = fr.validate_input(data)
    return [p.render(set()) for p in problems], report


def compose(data, form="structured", location=LOCATION):
    problems, report = build(data)
    assert not problems, problems
    return report, fr.reduce_batch(report, form, location, SHORT)


def pr(n, owner="o", repo="r"):
    return f"https://github.com/{owner}/{repo}/pull/{n}"


class TextRules(unittest.TestCase):
    def test_github_url_in_text_becomes_reference(self):  # E1
        problems, report = build(item(row="review", blocker="Merge https://github.com/o/r/pull/12 now"))
        self.assertEqual(problems, [])
        self.assertEqual(report.blocker_lines, ["Merge r#12 now"])
        self.assertEqual(fr.sanitize_text("(see https://github.com/o/r/issues/7)."), "(see r#7).")

    def test_other_urls_replaced_case_insensitive(self):  # E2
        out = fr.sanitize_text("see HTTP://example.com/x and https://a.b")
        self.assertEqual(out, "see (see full report) and (see full report)")
        self.assertTrue(fr.passes_fleet_check(out))

    def test_bare_tme_word_boundary(self):  # E3
        self.assertEqual(fr.sanitize_text("join t.me/join now"), "join (see full report) now")
        self.assertEqual(fr.sanitize_text("end t.me."), "end (see full report)")
        self.assertEqual(fr.sanitize_text("keep t.mex here"), "keep t.mex here")
        self.assertEqual(fr.sanitize_text("keep at.me here"), "keep at.me here")
        self.assertTrue(fr.passes_fleet_check("t.mex at.me"))
        self.assertFalse(fr.passes_fleet_check("x t.me. y"))

    def test_slash_lines_prefixed_only_at_line_start(self):  # E4
        self.assertEqual(fr.sanitize_text("  /merge now"), "- /merge now")
        self.assertEqual(fr.sanitize_text("use a/b here"), "use a/b here")
        data = {"scope": "batch", "reason": "r", "items": [
            {"row": "review", "blocker": "Review r#1"},
            {"row": "review", "blocker": "/tmp"},
        ]}
        problems, report = build(data)
        self.assertEqual(problems, [])
        self.assertEqual(report.blocker_lines, ["Review r#1", "- /tmp"])
        _, comp = compose(item(row="decision", blocker="Pick one", options=["  /merge now", "Wait"],
                               recommendation="Wait"))
        self.assertEqual(comp.payload["options"][0], "- /merge now")
        body = fr.build_prose(report, LOCATION, report.blocker_lines)
        self.assertTrue(fr.passes_fleet_check(body))

    def test_github_url_with_extra_segment_not_a_link(self):  # E5
        url = "https://github.com/o/r/pull/12/files"
        self.assertEqual(fr.sanitize_text(f"see {url}"), "see (see full report)")
        links, dropped = fr.parse_links([url])
        self.assertEqual((links, dropped), ([], 1))

    def test_link_validation_and_cap(self):  # E6
        entries = [
            "https://github.com/o/r/pull/12345678901",  # 11 digits: dropped first
            pr(1234567890),                               # 10 digits: kept
            pr("012"),                                    # leading zero
            "http://github.com/o/r/pull/2",               # http
            pr(3) + "/",                                  # trailing slash
            "https://github.com/o/./pull/4",              # repo "."
            pr(5), pr(5).upper().replace("HTTPS://GITHUB.COM", "https://github.com"),
            "https://github.com/o/R/pull/5",              # case-only duplicate
            pr(6), pr(7), pr(8), pr(9),
        ]
        links, dropped = fr.parse_links(entries)
        self.assertEqual([link.ref.number for link in links], ["1234567890", "5", "6", "7", "8"])
        self.assertEqual(dropped, len(entries) - 5)

    def test_label_rules(self):  # E7
        forty = "a" * 40
        links, _ = fr.parse_links([{"url": pr(1), "label": forty}])
        self.assertEqual(links[0].label, forty)
        links, _ = fr.parse_links([{"url": pr(1), "label": "b" * 41}])
        self.assertTrue(links[0].label.endswith(" (see full report)"))
        self.assertLessEqual(fr.utf16_len(links[0].label), 40)
        for bad in ("v1.2", "a:b", "me@x", "ok \U0001F600"):
            links, dropped = fr.parse_links([{"url": pr(1), "label": bad}])
            self.assertEqual((len(links), dropped, links[0].label), (1, 0, None), bad)
        links, _ = fr.parse_links([{"url": pr(1), "label": "Fix #12 (now), ok? it's_fine-ish!"}])
        self.assertEqual(links[0].label, "Fix #12 (now), ok? it's_fine-ish!")

    def test_recommendation_must_repeat_option(self):  # E8
        problems, report = build(item(row="decision", blocker="Pick", options=["Retry once", "Never"],
                                      recommendation="  Retry once "))
        self.assertEqual(problems, [])
        self.assertEqual(report.recommendation, "Retry once")
        problems, _ = build(item(row="decision", blocker="Pick", options=["Retry once", "Never"],
                                 recommendation="retry once"))
        self.assertTrue(any("recommendation" in p for p in problems))
        problems, _ = build(item(row="decision", blocker="Pick", recommendation="Retry"))
        self.assertTrue(any("only with options" in p for p in problems))

    def test_field_cut_with_marker(self):  # E9
        _, comp = compose(item(row="decision", blocker="Pick", options=["x" * 201, "y"], recommendation="y"))
        option = comp.payload["options"][0]
        self.assertEqual(fr.utf16_len(option), 200)
        self.assertTrue(option.endswith(" (see full report)"))

    def test_utf16_counting_and_surrogate_safe_cut(self):  # E10
        emoji = "\U0001F600"
        self.assertEqual(fr.utf16_len("a" + emoji), 3)
        state = fr.cut_field("a" * 199 + emoji, 200)
        self.assertLessEqual(fr.utf16_len(state), 200)
        self.assertTrue(state.endswith("(see full report)"))
        self.assertFalse(any(0xD800 <= ord(c) <= 0xDFFF for c in state))
        self.assertEqual(fr.cut_units("ab" + emoji, 3), "ab")
        self.assertEqual(fr.cut_units("ab" + emoji, 4), "ab" + emoji)
        _, comp = compose(item(row="done", detail="x" * 193 + emoji))
        self.assertLessEqual(fr.utf16_len(comp.payload["status"]), 200)
        self.assertTrue(comp.payload["status"].endswith("(see full report)"))

    def test_cut_never_creates_web_address(self):  # E11
        # The 182-unit cut budget (200 minus " (see full report)") ends right
        # after "t.me", which the marker's space turns into a whole word.
        text = "a" * 177 + " t.mexyz" + "b" * 30
        self.assertTrue(fr.passes_fleet_check(text))
        self.assertFalse(fr.passes_fleet_check(fr.cut_units(text, 182) + " (see full report)"))
        out = fr.cut_field(text, 200)
        self.assertTrue(fr.passes_fleet_check(out), out)
        self.assertLessEqual(fr.utf16_len(out), 200)
        self.assertNotIn("t.me", out)

    def test_internal_codes_rejected(self):  # E12
        for blocker in ("Fix architecture_decision now", "Label ready-for-human-review is set",
                        "Rerun pr-review-loop.sh please", "Branch integration-branch:foo"):
            problems, _ = build(item(row="blocked", blocker=blocker))
            self.assertTrue(problems, blocker)
        problems, _ = build(item(row="blocked", blocker="Waiting on my_repo#12"))
        self.assertEqual(problems, [])
        problems, _ = build(item(row="done", detail="ran select_suites"))
        self.assertTrue(problems)

    def test_row_table_validation(self):  # E13
        for key, label, needs, options_ok, _count in fr.ROWS:
            ok_with = build(item(row=key, blocker="Act now"))
            ok_without = build(item(row=key))
            if needs:
                self.assertEqual(ok_with[0], [], key)
                self.assertTrue(ok_with[1].state.startswith(label))
                self.assertTrue(ok_without[0], key)
            else:
                self.assertTrue(ok_with[0], key)
                self.assertEqual(ok_without[0], [], key)
                self.assertTrue(ok_without[1].state.startswith(label))
            problems, _ = build(item(row=key, blocker="Act", options=["a", "b"], recommendation="a"))
            self.assertEqual(problems == [], options_ok and needs, key)
        self.assertTrue(build(item(row="decision", blocker="P", options=["a", "b", "c", "d"]))[0])
        self.assertTrue(build(item(row="decision", blocker="P", options=["a", " a "]))[0])
        self.assertTrue(build(item(row="decision", blocker="P", options=["a", ""]))[0])
        self.assertTrue(build(item(row="unknown_row", blocker="P"))[0])
        same_after_cut = ["z" * 190 + "-one-" + "x" * 10, "z" * 190 + "-two-" + "x" * 10]
        self.assertTrue(any("shortened" in p for p in build(
            item(row="decision", blocker="P", options=same_after_cut))[0]))


class Rendering(unittest.TestCase):
    def batch_input(self, count, blocker_len=200):
        return {"scope": "batch", "reason": "r" * 300, "items": [
            {"row": "review", "blocker": f"{i:03d} " + "b" * (blocker_len - 4), "links": [pr(i + 1)]}
            for i in range(count)]}

    def test_batch_reduction(self):  # E14
        report, comp = compose(self.batch_input(30))
        self.assertNotIn("why", comp.payload)
        self.assertEqual(comp.reduced, "lines_reduced")
        self.assertLessEqual(comp.size, 3900)
        lines = comp.payload["blocked_on"].split("\n")
        self.assertRegex(lines[-1], r"^\d+ more items need you; the full report lists them$")
        kept = len(lines) - 1
        self.assertEqual(int(lines[-1].split()[0]), 30 - kept)
        self.assertEqual(comp.size, fr.rendered_size("structured", comp.payload, report.links))
        # One more line would not fit: k is the largest that fits.
        bigger = fr.build_structured(report, None, report.blocker_lines[:kept + 1] + [fr.more_line(30 - kept - 1)])
        self.assertGreater(fr.rendered_size("structured", bigger, report.links), 3900)
        # Reason removal alone is enough for a smaller batch.
        _, comp = compose(self.batch_input(18))
        self.assertEqual(comp.reduced, "reason_removed")
        self.assertNotIn("why", comp.payload)
        # Prose has no reason: it reduces lines at once and keeps Full report.
        _, prose = compose(self.batch_input(30), form="prose")
        self.assertEqual(prose.reduced, "lines_reduced")
        self.assertLessEqual(prose.size, 3900)
        self.assertTrue(prose.payload.split("\n")[-1].startswith("Full report: "))
        self.assertEqual(fr.more_line(1), "1 more item needs you; the full report lists it")

    def test_single_item_maximum_fits(self):  # E15
        data = item(row="decision", detail="d" * 300, blocker="b" * 300,
                    options=["1" * 300, "2" * 300, "3" * 300], recommendation="1" * 300,
                    reason="r" * 600,
                    links=[{"url": pr(i), "label": "L" * 40} for i in range(1, 6)])
        report, comp = compose(data)
        self.assertEqual(comp.reduced, "none")
        self.assertLessEqual(comp.size, 3900)
        _, prose = compose(data, form="prose")
        self.assertLessEqual(prose.size, 3900)

    def test_reason_keeps_location(self):  # E16
        why = fr.build_reason("r" * 500, LOCATION, SHORT)
        self.assertLessEqual(fr.utf16_len(why), 400)
        self.assertTrue(why.endswith(" (see full report) " + LOCATION))
        long_location = "~/" + "x" * 390 + "/file.md"
        why = fr.build_reason("r" * 500, long_location, SHORT)
        self.assertLessEqual(fr.utf16_len(why), 400)
        self.assertTrue(why.endswith(" (see full report) " + SHORT))
        self.assertEqual(fr.build_reason("short", LOCATION, SHORT), "short Full report: " + LOCATION)

    def test_rendered_size_mirrors_fleet(self):  # E17
        data = item(row="decision", blocker="Pick", options=["A", "B"], recommendation="B",
                    reason="Why not",
                    links=[{"url": pr(n, repo="repository-name-long"), "label": "L" * 40} for n in range(1, 6)])
        report, comp = compose(data, location="~/k.md")
        body = ("Status: Needs a decision\nBlocked on: Pick\nOptions:\n1. A\n2. B (recommended)\n"
                "Why: Why not Full report: ~/k.md")
        self.assertEqual(fr.structured_body(comp.payload), body)
        line = "\nPR repository-name-long#1 · " + "L" * 40
        block = "\n\nLinks:"
        for n in range(1, 6):
            candidate = line.replace("#1", f"#{n}")
            if len(block) + len(candidate) <= 280:
                block += candidate
        self.assertEqual(fr.links_block(report.links), block)
        self.assertLess(block.count("\nPR "), 5)
        self.assertEqual(comp.size, len(body) + len(block))

    def test_batch_state_counts(self):  # E18
        rows = ["review", "done", "blocked", "done", "review", "done"]
        data = {"scope": "batch", "reason": "r", "items": [
            {"row": row, "blocker": "Act" if row != "done" else ""} for row in rows]}
        problems, report = build(data)
        self.assertEqual(problems, [])
        self.assertEqual(report.state, "3 done, 2 to review, 1 blocked")
        self.assertEqual(len(report.blocker_lines), 3)

    def test_batch_link_order(self):
        data = {"scope": "batch", "reason": "r", "links": [pr(50)], "items": [
            {"row": "done", "links": [pr(1)]},
            {"row": "blocked", "blocker": "Wait", "links": [pr(2)]},
            {"row": "review", "blocker": "Merge", "links": [pr(3)]},
        ]}
        _, report = build(data)
        self.assertEqual([link.ref.number for link in report.links], ["3", "2", "50", "1"])


class Classification(unittest.TestCase):
    def test_classify_send(self):  # E19
        self.assertEqual(fr.classify_send(0, 'Sent to the "p" chat.\n', "", False), ("delivered", None))
        self.assertEqual(fr.classify_send(1, "", "Error: Report is too long (4000)", False), ("too_long", None))
        self.assertEqual(fr.classify_send(1, "TOO LONG", "", False), ("too_long", None))
        self.assertEqual(fr.classify_send(None, "", "", True), ("failed", "Fleet did not answer in time"))
        self.assertEqual(fr.classify_send(0, "Not sent (no_chat).", "", False), ("failed", "Fleet did not send it"))
        self.assertEqual(fr.classify_send(0, "something new", "", False), ("failed", "Fleet did not send it"))
        self.assertEqual(fr.classify_send(1, "", "Error: other", False), ("failed", "the Fleet command failed"))
        self.assertEqual(fr.classify_send(0, "", "too long", False), ("failed", "Fleet did not send it"))


class InputShape(unittest.TestCase):
    def test_unknown_and_misplaced_keys(self):  # E20
        problems, _ = build(item(row="done", colour="red"))
        self.assertTrue(problems)
        self.assertFalse(any("colour" in p for p in problems))
        self.assertTrue(build({"row": "done", "reason": "r"})[0])
        problems, _ = build({"scope": "batch", "reason": "r", "options": ["a"],
                             "items": [{"row": "done"}]})
        self.assertTrue(any("options" in p for p in problems))
        problems, _ = build({"scope": "batch", "reason": "r", "items": [{"row": "done", "detail": "x"}]})
        self.assertTrue(any("items[0].detail" in p for p in problems))
        self.assertTrue(build({"scope": "batch", "reason": "r", "items": []})[0])
        self.assertTrue(build(item(row="done", items=[]))[0])
        self.assertTrue(build(item(row="done", reason="  "))[0])
        self.assertTrue(build([1, 2])[0])

    def test_newlines_collapsed_and_js_boundaries(self):  # E21
        problems, report = build(item(row="review", blocker="Review\r\nand\rmerge\nr#1"))
        self.assertEqual(problems, [])
        self.assertEqual(report.blocker_lines, ["Review and merge r#1"])
        problems, report = build({"scope": "batch", "reason": "a\nb", "items": [
            {"row": "review", "blocker": "one\ntwo"}]})
        self.assertEqual(report.blocker_lines, ["one two"])
        self.assertEqual(report.reason_text, "a b")
        self.assertEqual(fr.sanitize_text("ét.me"), "(see full report)")
        self.assertEqual(fr.sanitize_text("\t/tmp"), "- /tmp")
        self.assertEqual(fr.sanitize_text("﻿/tmp"), "- /tmp")
        self.assertEqual(fr.sanitize_text("x\t/tmp"), "x\t/tmp")
        self.assertEqual(fr.sanitize_text("\x85/tmp"), "\x85/tmp")
        self.assertEqual(fr.collapse_breaks("a\x85b c"), "a\x85b c")
        _, comp = compose(item(row="decision", blocker="P", options=["\t/tmp", "﻿/var", "\x85/x"]))
        self.assertEqual(comp.payload["options"], ["- /tmp", "- /var", "\x85/x"])
        expected = {chr(c) for c in range(0x110000) if chr(c).isspace()} - {
            "\x1c", "\x1d", "\x1e", "\x1f", "\x85"} | {"﻿"}
        self.assertEqual(set(fr.JS_WHITESPACE), expected)

    def test_project_slug_and_owner_rule(self):  # E22
        for good in ("smoke-project", "a" * 64):
            self.assertIsNotNone(fr.PROJECT_RE.fullmatch(good), good)
        for bad in ("9abc", "Abc", "a" * 65, ""):
            self.assertIsNone(fr.PROJECT_RE.fullmatch(bad), bad)
        for owner in ("-o", "o-", "o--p"):
            self.assertIsNone(fr.parse_github_url(pr(1, owner=owner)), owner)
        self.assertIsNotNone(fr.parse_github_url(pr(1, owner="o-p")))

    def test_shorter_report_fields(self):
        report, comp = compose(item(row="decision", blocker="Pick", options=["A", "B"], recommendation="A",
                                    links=[pr(1)]))
        shorter = json.loads(fr.build_shorter(report, comp))
        self.assertEqual(sorted(shorter), ["blocked_on", "links", "recommendation", "status"])
        report, comp = compose(item(row="decision", blocker="Pick", options=["A", "B"], recommendation="A"),
                               form="prose")
        self.assertEqual(fr.build_shorter(report, comp), "Needs a decision\nBlocked on: Pick")

    def test_prose_body_shape(self):
        report, comp = compose(item(row="review", blocker="Review and merge r#1"), form="prose")
        lines = comp.payload.split("\n")
        self.assertEqual(lines[0], "Ready for your review")
        self.assertEqual(lines[1], "Blocked on: Review and merge r#1")
        self.assertEqual(lines[-1], "Full report: " + LOCATION)
        self.assertFalse(comp.payload.startswith("{"))

    def test_send_internal_error_reports_not_delivered(self):
        import contextlib
        import io
        original = fr.send_report

        def boom(*_args):
            raise RuntimeError("SECRETISH-TEXT")

        fr.send_report = boom
        out = io.StringIO()
        try:
            with contextlib.redirect_stdout(out):
                code = fr.main(["send", "--input", "i", "--full-report", "f", "--form", "prose",
                                "--project", "p"])
        finally:
            fr.send_report = original
        self.assertEqual(code, 0)
        text = out.getvalue()
        self.assertIn("FLEET_REPORT_OUTCOME=not_delivered", text)
        self.assertIn("FLEET_REPORT_REASON=" + fr.REASON_INTERNAL, text)
        self.assertNotIn("SECRETISH", text)


if __name__ == "__main__":
    unittest.main(verbosity=1)
