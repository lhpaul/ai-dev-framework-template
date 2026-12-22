#!/usr/bin/env python3
"""Parser unit tests for design-reference-check.py (#2209).

One method per edge case E1 to E21 of the plan's parser-risk addendum
(docs/specs/developments/20261210090529_2209-design-references-spec-plan/,
plan "Parser-risk addendum"). The module is loaded by path with importlib, so
nothing is run as a subprocess here; the CLI outcomes are covered by
test-design-reference-check.sh.
"""

import importlib.util
import os
import unittest

MODULE_PATH = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                           "design-reference-check.py")
_spec = importlib.util.spec_from_file_location("design_reference_check", MODULE_PATH)
drc = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(drc)

SPEC_HEADER = "| Mockup | Screen id | State id | Link | What changes |\n| --- | --- | --- | --- | --- |\n"
PLAN_HEADER = ("| Mockup | Screen id | State id | Link | Implementation paths | Tasks |\n"
               "| --- | --- | --- | --- | --- | --- |\n")
DOC_DIR = "docs/specs/developments/20260101000000_9-x"
PAGE = "../../../../design/mockups/intent-app/index.html"
PREFIX = "design/"


def link(fragment, path=PAGE):
    return "[open](%s#%s)" % (path, fragment)


def spec_row(screen="login-email", state="invalid", target=None, mockup="mockups/intent-app"):
    if target is None:
        target = link("screen=%s&state=%s" % (screen, state) if state else "screen=%s" % screen)
    return "| %s | %s | %s | %s | note |\n" % (mockup, screen, state, target)


def spec_doc(body):
    return "# Spec\n\n## Design References\n\n" + body + "\n## Statuses\n\nnone\n"


def cells(screen="login-email", state="invalid", target=None, mockup="mockups/intent-app"):
    row = spec_row(screen, state, target, mockup)
    return [drc.strip_backticks(c) for c in drc.split_cells(row)][:5]


def problem(row_cells):
    return drc.row_problem(row_cells, DOC_DIR, PREFIX)


class SectionGrammar(unittest.TestCase):
    def section(self, text, stage="spec"):
        return drc.parse_section(text, stage)

    def test_e1_heading_boundary(self):
        for heading in ("### Design References", "## Design References (mockups)",
                        "## design references"):
            with self.subTest(heading=heading):
                text = "# S\n\n%s\n\n%s%s" % (heading, SPEC_HEADER, spec_row())
                self.assertEqual(self.section(text).state, "missing")

    def test_e2_heading_variants(self):
        for heading in ("  ## Design References ##", "## Design References   "):
            with self.subTest(heading=heading):
                text = "# S\n\n%s\n\n%s%s" % (heading, SPEC_HEADER, spec_row())
                section = self.section(text)
                self.assertEqual(section.state, "present")
                self.assertEqual(len(section.rows), 1)

    def test_e3_heading_in_a_fence(self):
        fenced = "```\n## Design References\n\n" + SPEC_HEADER + spec_row() + "```\n"
        self.assertEqual(self.section("# S\n\n" + fenced).state, "missing")
        longer = "````\n## Design References\n```\nstill code\n`````\n"
        self.assertEqual(self.section("# S\n\n" + longer).state, "missing")
        after = longer + "\n## Design References\n\nNo screens affected.\n"
        self.assertEqual(self.section("# S\n\n" + after).state, "present")

    def test_e4_mismatched_fence(self):
        text = ("# S\n\n```\ncode\n~~~\n## Design References\n\n" + SPEC_HEADER + spec_row())
        self.assertEqual(self.section(text).state, "missing")

    def test_e5_comment_only_section(self):
        text = spec_doc("<!-- Delete this section unless .ai-dev-workflow.yaml has a design block.\n"
                        + SPEC_HEADER + spec_row() + "No screens affected.\n-->\n")
        self.assertEqual(self.section(text).state, "empty")

    def test_e6_duplicate_section(self):
        text = spec_doc(SPEC_HEADER + spec_row()) + "\n## Design References\n\nNo screens affected.\n"
        self.assertEqual(self.section(text).state, "duplicate")

    def test_e7_section_end(self):
        text = ("# S\n\n## Design References\n\n### Notes\n\nSee below.\n\n" + SPEC_HEADER
                + spec_row() + "\n## Statuses\n\n" + SPEC_HEADER + spec_row("home", ""))
        section = self.section(text)
        self.assertEqual(section.state, "present")
        self.assertEqual([row[1] for row in section.rows], ["login-email"])

    def test_e8_both(self):
        text = spec_doc(SPEC_HEADER + spec_row() + "\nNo screens affected.\n")
        self.assertEqual(self.section(text).state, "both")

    def test_e9_statement_lookalikes(self):
        accepted = self.section(spec_doc("No screens affected: docs only\n"))
        self.assertEqual(accepted.state, "present")
        self.assertTrue(accepted.no_screens)
        dash = self.section(spec_doc("No screens affected — workflow only\n"))
        self.assertTrue(dash.no_screens)
        for text in ("No screens affectedness\n", "no screens affected\n"):
            with self.subTest(text=text):
                self.assertEqual(self.section(spec_doc(text)).state, "empty")

    def test_e10_header_mismatch(self):
        wrong_case = SPEC_HEADER.replace("Screen id", "Screen ID")
        self.assertEqual(self.section(spec_doc(wrong_case + spec_row())).state,
                         "unrecognized_table")
        no_tasks = ("| Mockup | Screen id | State id | Link | Implementation paths |\n"
                    "| --- | --- | --- | --- | --- |\n| mockups/intent-app | home | | x | y |\n")
        text = "# P\n\n## Design Mapping\n\n" + no_tasks
        self.assertEqual(self.section(text, "plan").state, "unrecognized_table")

    def test_e11_pipes(self):
        escaped = "| mockups/intent-app | home | | %s | a \\| b |\n" % link("screen=home")
        section = self.section(spec_doc(SPEC_HEADER + escaped))
        self.assertEqual(section.rows[0][4], "a | b")
        bare = ("Mockup | Screen id | State id | Link | What changes\n--- | --- | --- | --- | ---\n"
                "mockups/intent-app | home | | %s | note\n" % link("screen=home"))
        section = self.section(spec_doc(bare))
        self.assertEqual(section.state, "present")
        self.assertEqual(section.rows[0][:2], ["mockups/intent-app", "home"])

    def test_e12_backticks(self):
        row = "| `mockups/intent-app` | `login-email` | `invalid` | %s | x |\n" % link(
            "screen=login-email&state=invalid")
        section = self.section(spec_doc(SPEC_HEADER + row))
        self.assertEqual(section.rows[0][:3], ["mockups/intent-app", "login-email", "invalid"])
        self.assertIsNone(problem(section.rows[0]))

    def test_e19_encoding(self):
        text = "﻿" + spec_doc(SPEC_HEADER + spec_row()).replace("\n", "\r\n")
        section = self.section(text)
        self.assertEqual(section.state, "present")
        self.assertEqual(section.rows[0][2], "invalid")


class DeclarationValidity(unittest.TestCase):
    def test_e13_several_tokens(self):
        for state in ("empty, invalid", "empty invalid", "empty&invalid"):
            with self.subTest(state=state):
                row = cells(state=state, target=link("screen=login-email&state=empty"))
                self.assertEqual(problem(row), "more than one state")
        row = cells(screen="home login-email", state="", target=link("screen=home"))
        self.assertEqual(problem(row), "more than one screen")

    def test_e14_whole_screen(self):
        for state in ("", "whole screen"):
            with self.subTest(state=state):
                row = cells(screen="home", state=state, target=link("screen=home"))
                self.assertIsNone(problem(row))
                self.assertEqual(drc.declaration_key(row)[2], "whole screen")

    def test_e15_key_order(self):
        row = cells(target=link("state=invalid&screen=login-email"))
        self.assertEqual(problem(row),
                         "link keys out of order: expected #screen=login-email&state=invalid")

    def test_e16_fragment_variants(self):
        for fragment in ("screen=login-email&screen=login-email&state=invalid", "screen=",
                         "login-email", "screen=login%2Demail&state=invalid",
                         "screen=login-email&state=invalid&viewport=phone"):
            with self.subTest(fragment=fragment):
                result = problem(cells(target=link(fragment)))
                self.assertIsNotNone(result)
                self.assertTrue(result.startswith("link fragment is not"), result)

    def test_e17_link_path(self):
        fragment = "#screen=login-email&state=invalid"
        cases = {
            PAGE + "?x=1" + fragment: "link path carries a query",
            "/design/mockups/intent-app/index.html" + fragment: "link path is absolute",
            "https://example.com/index.html" + fragment: "link has a URL scheme",
            "../../../../design/mockups/repro-app/index.html" + fragment:
                "link path does not open design/mockups/intent-app/index.html",
            "../../../../../../design/mockups/intent-app/index.html" + fragment:
                "link path leaves the repository",
        }
        for target, expected in cases.items():
            with self.subTest(target=target):
                self.assertEqual(problem(cells(target="[open](%s)" % target)), expected)
        equivalent = "./../../../../design/./mockups/x/../intent-app/index.html" + fragment
        self.assertIsNone(problem(cells(target="[open](%s)" % equivalent)))
        self.assertIsNone(problem(cells(target="[open](<%s>)" % (PAGE + fragment))))

    def test_e18_link_count(self):
        good = link("screen=login-email&state=invalid")
        self.assertEqual(problem(cells(target=good + " " + good)), "more than one link")
        bare = "https://example.com/" + PAGE + "#screen=login-email&state=invalid"
        self.assertEqual(problem(cells(target=bare)), "no link")
        self.assertEqual(problem(cells(target="")), "no link")
        titled = '[open](%s#screen=login-email&state=invalid "title")' % PAGE
        self.assertEqual(problem(cells(target=titled)),
                         "link has a title or spaces; a title is not allowed")

    def test_e20_empty_mapping_cells(self):
        for value in ("-", "—", "–", "TBD", "n/a", "N/A", "", "  "):
            with self.subTest(value=value):
                self.assertTrue(drc.mapping_empty(value))
        self.assertFalse(drc.mapping_empty("src/app/login.tsx"))

    def test_e21_mockup_cell(self):
        for mockup in ("mockups/web/extra", "mockups/..", "design/mockups/web", "", "mockups/."):
            with self.subTest(mockup=mockup):
                self.assertIsNotNone(problem(cells(mockup=mockup)))
        self.assertEqual(problem(cells(mockup="")), "no mockup")
        single = cells(screen="home", state="", mockup="mockups",
                       target="[open](../../../../design/mockups/index.html#screen=home)")
        self.assertIsNone(problem(single))


class Helpers(unittest.TestCase):
    def test_prefix_normalization(self):
        self.assertEqual(drc.normalized_prefix("."), "")
        self.assertEqual(drc.normalized_prefix("design/"), "design/")
        self.assertEqual(drc.normalized_prefix("a\\b"), "a/b/")

    def test_plan_table_parses_mapping_cells(self):
        text = ("# P\n\n## Design Mapping\n\n" + PLAN_HEADER
                + "| mockups/intent-app | home | | %s | src/home.tsx | Task 3 |\n" % link("screen=home"))
        section = drc.parse_section(text, "plan")
        self.assertEqual(section.state, "present")
        self.assertEqual(section.rows[0][4:], ["src/home.tsx", "Task 3"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
