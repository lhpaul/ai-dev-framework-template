#!/usr/bin/env bash
# covers: scripts/development-workflow/workflow-risk-paths.py
# covers: scripts/development-workflow/run-epic-risk-classifier.sh
# covers: scripts/development-workflow/workflow-config-resolver.py
set -euo pipefail
SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
python3 - "$SCRIPT_DIR/../workflow-risk-paths.py" <<'PY'
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

helper = Path(sys.argv.pop())
spec = importlib.util.spec_from_file_location("risk_paths", helper)
module = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = module
spec.loader.exec_module(module)


class RiskPathsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.config = self.root / ".ai-dev-workflow.yaml"

    def evaluate(self, config=None, paths=None, **identity):
        if config is not None:
            self.config.write_text(config)
        return module.evaluate(self.root, identity.pop("product", ""),
                               dict(changed_files=paths if paths is not None else ["docs/a.md"], **identity))

    def rule_config(self, rules):
        return "guardrails:\n  risk_paths:\n" + "".join(
            f"    - glob: {json.dumps(glob)}\n      risk: {risk}\n      reason: {json.dumps(reason)}\n"
            for glob, risk, reason in rules)

    def test_absent_and_empty_maps(self):
        self.assertEqual(self.evaluate(), {"matches": {}})
        for config in ("", "guardrails: {}\n", "guardrails:\n  risk_paths: []\n"):
            with self.subTest(config=config):
                self.assertEqual(self.evaluate(config), {"matches": {}})

    def test_overlap_order_and_tie_reasons(self):
        rules = [("docs/**", "low", "Docs"), ("docs/store/**", "high", "Store"),
                 ("docs/store/*", "high", "Second reason")]
        for ordered in (rules, list(reversed(rules))):
            result = self.evaluate(self.rule_config(ordered), ["docs/store/x.md"])["matches"]["docs/store/x.md"]
            self.assertEqual(result["risk"], "high")
            self.assertEqual(len(result["reasons"]), 3)
            self.assertTrue(all(any(reason in text for text in result["reasons"])
                                for reason in ("Docs", "Store", "Second reason")))

    def test_glob_boundaries_and_literal_strings(self):
        cases = [("docs/*", "docs/a.md", True), ("docs/*", "docs/sub/a.md", False),
                 ("docs/**", "docs/sub/a.md", True), ("docs/a?b.md", "docs/acb.md", True),
                 ("docs/a?b.md", "docs/a/b.md", False), ("docs/*", "docs/.hidden", True),
                 ("docs/**", "Docs/a.md", False), ("**/file", "file", False),
                 ("**/file", "dir/file", True), ("file", "file", True),
                 ("docs/a+b.md", "docs/ab.md", False), ("docs/a+b.md", "docs/a+b.md", True),
                 ("docs/a b.md", "docs/a b.md", True)]
        for glob, path, expected in cases:
            with self.subTest(glob=glob, path=path):
                result = self.evaluate(self.rule_config([(glob, "low", "Literal reason with spaces")]), [path])
                self.assertEqual(path in result["matches"], expected)

    def test_invalid_map_shapes(self):
        for value in ("null", "", "{}", "low", "true", "1"):
            with self.subTest(value=value), self.assertRaises(module.RiskPathError):
                self.evaluate(f"guardrails:\n  risk_paths: {value}\n")

    def test_invalid_rule_shapes(self):
        invalid = [None, {}, {"glob": "**", "risk": "low"},
                   {"glob": "**", "risk": "low", "reason": "x", "extra": "x"}]
        good = {"glob": "docs/**", "risk": "low", "reason": "Docs"}
        for key in good:
            for value in (None, True, 1, "", "   ", "line\nbreak", "line\u2028break"):
                invalid.append(dict(good, **{key: value}))
        invalid.append(dict(good, risk="critical"))
        for rule in invalid:
            with self.subTest(rule=rule), self.assertRaises(module.RiskPathError):
                module.rules_from_node([rule], "guardrails.risk_paths")

    def test_invalid_unmatched_rule_still_fails(self):
        with self.assertRaises(module.RiskPathError):
            self.evaluate(self.rule_config([("docs/**", "low", "Docs"),
                                            ("apps/**", "unknown", "Unmatched")]))

    def test_invalid_patterns_and_changed_paths(self):
        invalid = ["/docs/**", "./docs/**", "docs/../x", "docs//x", "docs/", "docs\\x", "docs/\nx"]
        for value in invalid:
            with self.subTest(value=value), self.assertRaises(module.RiskPathError):
                self.evaluate(self.rule_config([(value, "low", "Docs")]))
            with self.subTest(path=value), self.assertRaises(module.RiskPathError):
                self.evaluate("", [value])
        for value in ("docs/[ab]", "docs/{a,b}"):
            with self.subTest(value=value), self.assertRaises(module.RiskPathError):
                self.evaluate(self.rule_config([(value, "low", "Docs")]))
        for value in (None, 1, False, "", " "):
            with self.subTest(value=value), self.assertRaises(module.RiskPathError):
                self.evaluate("", [value])

    def test_strict_yaml_diagnostic_redaction(self):
        documents = ["guardrails:\n  risk_paths: []\n  risk_paths: []\n",
                     "guardrails:\n  risk_paths: &rules []\n",
                     "guardrails:\n  risk_paths: *missing\n",
                     "guardrails:\n  risk_paths: !!str hidden-sensitive-value\n",
                     "guardrails:\n  risk_paths: |\n    hidden-sensitive-value\n",
                     "guardrails: [hidden-sensitive-value\n"]
        for config in documents:
            with self.subTest(config=config):
                self.config.write_text(config)
                proc = subprocess.run([sys.executable, str(helper), "--repo-root", str(self.root)],
                                      input='{"changed_files":["docs/a.md"]}', text=True, capture_output=True)
                self.assertEqual(proc.returncode, 2)
                self.assertEqual(proc.stdout, "")
                self.assertNotIn("hidden-sensitive-value", proc.stderr)
                self.assertIn("ERROR:", proc.stderr)

    def hub_config(self, maps=True):
        root_map = "guardrails:\n  risk_paths:\n    - glob: docs/**\n      risk: high\n      reason: Hub\n" if maps else ""
        product_map = "      guardrails:\n        risk_paths:\n          - glob: docs/**\n            risk: low\n            reason: Product\n" if maps else ""
        return ("mode: workflow_hub\n" + root_map + "workflow_hub:\n  product_repos:\n"
                "    - name: one\n      github_repo: example/one\n" + product_map +
                "    - name: two\n      github_repo: example/two\n")

    def test_project_isolation_and_explicit_priority(self):
        config = self.hub_config()
        result = self.evaluate(config, product="one", productRepo={"name": "two"}, github_repo="example/one")
        self.assertEqual(result["matches"]["docs/a.md"]["risk"], "low")
        self.assertEqual(self.evaluate(config, product="two")["matches"], {})
        self.assertEqual(self.evaluate(config, github_repo="example/one")["matches"]["docs/a.md"]["risk"], "low")
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        subprocess.run(["git", "-C", str(self.root), "remote", "add", "origin", "https://github.com/example/hub.git"], check=True)
        self.assertEqual(self.evaluate(config, github_repo="example/hub")["matches"]["docs/a.md"]["risk"], "high")

    def test_hub_identity_in_linked_worktree(self):
        self.config.write_text(self.hub_config())
        def git(*args):
            return subprocess.run(["git", "-C", str(self.root), *args],
                                  check=True, capture_output=True, text=True)
        git("init", "-q")
        git("remote", "add", "origin", "https://github.com/example/hub.git")
        git("add", ".ai-dev-workflow.yaml")
        git("-c", "user.name=Test", "-c", "user.email=test@example.invalid",
            "-c", "commit.gpgsign=false", "commit", "-qm", "Fixture")
        linked = self.root / "linked"
        git("worktree", "add", "--detach", str(linked))
        self.assertTrue((linked / ".git").is_file())
        evidence = {"changed_files": ["docs/a.md"], "github_repo": "example/hub"}
        expected = module.evaluate(self.root, "", evidence)
        self.assertEqual(module.evaluate(linked, "", evidence), expected)
        self.assertEqual(expected["matches"]["docs/a.md"]["risk"], "high")
        with self.assertRaises(module.RiskPathError):
            module.evaluate(linked, "", dict(evidence, github_repo="example/unknown"))

    def test_project_selection_errors_and_no_map_compatibility(self):
        for identity in ({}, {"product": "missing"}, {"github_repo": "example/missing"},
                         {"product": "one", "github_repo": "example/two"}):
            with self.subTest(identity=identity), self.assertRaises(module.RiskPathError):
                self.evaluate(self.hub_config(), **identity)
        self.assertEqual(self.evaluate(self.hub_config(False))["matches"], {})

    def test_invalid_project_metadata_cli_has_no_traceback(self):
        for config in ("mode: {}\n", "mode: []\n", "guardrails: false\n",
                       "mode: workflow_hub\nworkflow_hub: []\n"):
            with self.subTest(config=config):
                self.config.write_text(config)
                proc = subprocess.run([sys.executable, str(helper), "--repo-root", str(self.root)],
                                      input='{"changed_files":[]}', text=True, capture_output=True)
                self.assertEqual(proc.returncode, 2)
                self.assertEqual(proc.stdout, "")
                self.assertNotIn("Traceback", proc.stderr)
                self.assertIn("ERROR:", proc.stderr)

    def test_product_mode_and_no_local_override(self):
        self.config.write_text("mode: product_repo\n" + self.rule_config([("docs/**", "medium", "Project")]))
        (self.root / ".ai-dev-workflow.local.yaml").write_text(self.rule_config([("docs/**", "low", "Machine")]))
        self.assertEqual(self.evaluate()["matches"]["docs/a.md"]["risk"], "medium")

    def test_evidence_boundary_and_untrusted_matches(self):
        for evidence in ([], None, "", {"changed_files": "docs/a.md"}):
            with self.subTest(evidence=evidence), self.assertRaises(module.RiskPathError):
                module.evaluate(self.root, "", evidence)
        for evidence in ({}, {"changed_files": []}, {"changed_files": None}):
            self.assertEqual(module.evaluate(self.root, "", evidence), {"matches": {}})
        self.assertEqual(module.evaluate(self.root, "", {"changed_files": ["docs/a.md"],
                          "risk_path_matches": {"docs/a.md": {"risk": "low"}}}), {"matches": {}})


FENCE = "`" * 3


class PlanPathsTests(unittest.TestCase):
    """#1449 D11: --plan-paths extraction edge cases E1 to E46 (parser-risk)."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "root"
        self.root.mkdir()
        self.plan = Path(self.temp.name) / "plan.md"

    def touch(self, *paths):
        for rel in paths:
            target = self.root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text("x\n")

    def mkdir(self, *paths):
        for rel in paths:
            (self.root / rel).mkdir(parents=True, exist_ok=True)

    def run_cli(self, document, plan_path=None, plan_file=None):
        if document is not None:
            self.plan.write_text(document)
        argv = [sys.executable, str(helper), "--plan-paths", "--repo-root", str(self.root),
                "--plan-file", str(plan_file or self.plan)]
        if plan_path is not None:
            argv += ["--plan-path", plan_path]
        # stdin is /dev/null, as under the evidence step's per-call helper.
        return subprocess.run(argv, stdin=subprocess.DEVNULL, text=True, capture_output=True)

    def paths(self, document, plan_path=None):
        proc = self.run_cli(document, plan_path)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        return json.loads(proc.stdout)["paths"]

    def test_e01_two_spans_in_order(self):
        self.assertEqual(self.paths("`scripts/a.sh` and `docs/b.md`\n"), ["scripts/a.sh", "docs/b.md"])

    def test_e02_duplicate_once(self):
        self.assertEqual(self.paths("`scripts/a.sh`\nagain `scripts/a.sh`\n"), ["scripts/a.sh"])

    def test_e03_leading_dot_slash(self):
        self.assertEqual(self.paths("`./scripts/a.sh`\n"), ["scripts/a.sh"])

    def test_e04_line_and_anchor_suffix_in_span(self):
        self.assertEqual(self.paths("`scripts/a.sh:12`, `docs/b.md#anchor`\n"), [])

    def test_e05_brackets_kept_placeholders_and_globs_rejected(self):
        self.assertEqual(self.paths(
            "`docs/specs/developments/[timestamp]_x/1.md`, `changelog.d/<item>.md`, `scripts/*.sh`\n"),
            ["docs/specs/developments/[timestamp]_x/1.md"])

    def test_e06_no_semantic_rejection(self):
        doc = ("`fix/1449-x` `implementation-plan/1449-x` `owner/repo` `origin/develop` "
               "`refs/heads/main` `github.com/a/b` `confirmationSummary.text` "
               "`policyRecommendation.expectedRisk`\n")
        self.assertEqual(self.paths(doc), [
            "fix/1449-x", "implementation-plan/1449-x", "owner/repo", "origin/develop",
            "refs/heads/main", "github.com/a/b", "confirmationSummary.text"])

    def test_e07_extensionless_slash_token_existing_or_absent(self):
        self.assertEqual(self.paths("`hooks/pre-commit`\n"), ["hooks/pre-commit"])
        self.touch("hooks/pre-commit")
        self.assertEqual(self.paths("`hooks/pre-commit`\n"), ["hooks/pre-commit"])

    def test_e08_root_names(self):
        self.touch("REVIEW.md")
        self.assertEqual(self.paths("`REVIEW.md` `NOTES.md` `notes`\n"), ["REVIEW.md", "NOTES.md"])

    def test_e09_trailing_slash_and_invalid_shapes(self):
        self.assertEqual(self.paths(
            "`docs/workflow/` `docs//x.md` `https://x/y.md` `1.0.1` `../x.md`\n"), ["docs/workflow"])

    def test_e10_double_backtick_span_and_unmatched_backtick(self):
        self.assertEqual(self.paths("``a/b.md`` then ` stray then `c/d.md`\n"), ["a/b.md", "c/d.md"])

    def test_e11_fences_read_as_plain_text(self):
        doc = (FENCE + "\ncp `foo/bar` scripts/a.sh\n" + FENCE + "\n"
               "~~~\ncp `foo/bar` scripts/a.sh\n~~~\n"
               "````\ninside\n`````\n`foo/baz`\n")
        self.assertEqual(self.paths(doc), ["scripts/a.sh", "foo/baz"])

    def test_e12_no_section_filter(self):
        doc = ("`a/0.md`\n## Summary\n`a/1.md`\n### Not changed\n`a/2.md`\n#### Sub\n`a/3.md`\n")
        self.assertEqual(self.paths(doc), ["a/0.md", "a/1.md", "a/2.md", "a/3.md"])

    def test_e13_protected_path_outside_change_section(self):
        doc = ("## Files to change\n- `docs/a.md`\n## Context\n"
               "- `scripts/development-workflow/delete-branch.sh`\n")
        self.assertEqual(self.paths(doc), ["docs/a.md", "scripts/development-workflow/delete-branch.sh"])

    def test_e14_no_paths(self):
        self.assertEqual(self.paths("A plan that says nothing concrete.\n`<placeholder>` `*`\n"), [])

    def test_e15_root_dotfiles(self):
        self.touch(".ai-dev-workflow.yaml")
        self.assertEqual(self.paths("`.ai-dev-workflow.yaml` `.gitignore`\n"), [".ai-dev-workflow.yaml"])

    def test_e16_every_line_format(self):
        doc = ("- `scripts/a.sh`\nProse `scripts/b.sh`.\n| x | `scripts/c.sh` |\n> `scripts/d.sh`\n")
        self.assertEqual(self.paths(doc), ["scripts/a.sh", "scripts/b.sh", "scripts/c.sh", "scripts/d.sh"])

    def test_e17_checklist_continuation_and_nested_bullet(self):
        doc = "- [ ] edit\n      `docs/b.md`\n  - plain `auth/x.py`\n"
        self.assertEqual(self.paths(doc), ["docs/b.md", "auth/x.py"])

    def test_e18_new_extensionless_floor_paths(self):
        self.assertEqual(self.paths("`docs/a.md` `auth/session` `.github/workflows/new`\n"),
                         ["docs/a.md", "auth/session", ".github/workflows/new"])

    def test_e19_well_known_root_names(self):
        self.touch("Makefile")
        self.assertEqual(self.paths("`Makefile` `Dockerfile` `Procfile` `Buildfile`\n"),
                         ["Makefile", "Dockerfile", "Procfile"])

    def test_e20_existing_directory_span(self):
        self.mkdir("scripts/auth")
        self.assertEqual(self.paths("`scripts/auth`\n"), ["scripts/auth"])

    def test_e21_floor_lookalikes_kept(self):
        self.assertEqual(self.paths("`feature/auth` `text/plain`\n"), ["feature/auth", "text/plain"])

    def test_e22_bracket_route(self):
        self.assertEqual(self.paths("`app/api/auth/[...nextauth]/route.ts`\n"),
                         ["app/api/auth/[...nextauth]/route.ts"])

    def test_e23_absent_root_names(self):
        self.assertEqual(self.paths("`delete-branch.sh` `Dockerfile` `docs/a.md`\n"),
                         ["delete-branch.sh", "Dockerfile", "docs/a.md"])

    def test_e24_dollar_route(self):
        self.assertEqual(self.paths("`app/routes/auth/$provider.tsx`\n"), ["app/routes/auth/$provider.tsx"])

    def test_e25_parentheses_and_non_ascii(self):
        self.assertEqual(self.paths("`app/(marketing)/page.tsx` `docs/café.md`\n"),
                         ["app/(marketing)/page.tsx", "docs/café.md"])

    def test_e26_rejected_spans(self):
        self.assertEqual(self.paths('`a/b.md:3` `"a/b.md"` `/abs/x.md` `a\\b.md`\n'), [])

    def test_e27_prose_floor_path(self):
        doc = "`docs/a.md`\nalso update scripts/development-workflow/delete-branch.sh as described\n"
        self.assertEqual(self.paths(doc), ["docs/a.md", "scripts/development-workflow/delete-branch.sh"])

    def test_e28_prose_slash_words(self):
        self.assertEqual(self.paths("use and/or, client/server and e.g. TCP/IP\n"), [])

    def test_e29_link_targets(self):
        plan = "docs/specs/developments/f/2_x.md"
        doc = "[guide](../../../workflow/x.md#sec) [ext](https://x/y.md) [top](#anchor)\n"
        self.assertEqual(self.paths(doc, plan), ["docs/workflow/x.md"])
        self.assertEqual(self.paths("[guide](../../../workflow/x.md)\n"), [])

    def test_e30_prose_punctuation(self):
        doc = "see path/x.md. and (path/y.md) and **path/z.md** and path/w.md,\n"
        self.assertEqual(self.paths(doc), ["path/x.md", "path/y.md", "path/z.md", "path/w.md"])

    def test_e31_prose_root_words(self):
        self.mkdir("docs", "scripts")
        self.touch("README.md")
        self.assertEqual(self.paths("docs scripts README.md notes.md Dockerfile\n"), ["README.md", "Dockerfile"])

    def test_e32_prose_extensionless(self):
        self.mkdir("scripts/auth")
        self.assertEqual(self.paths("scripts/auth and app/auth\n"), ["scripts/auth"])

    def test_e33_prose_leading_dot_kept(self):
        self.assertEqual(self.paths(".github/workflows/x.yml,\n"), [".github/workflows/x.yml"])

    def test_e34_prose_under_existing_top_level(self):
        self.mkdir("app", "hooks")
        doc = "`docs/a.md`\nadd app/auth/session and hooks/pre-push\n"
        self.assertEqual(self.paths(doc), ["docs/a.md", "app/auth/session", "hooks/pre-push"])

    def test_e35_escaping_link_and_invalid_plan_path(self):
        self.assertEqual(self.paths("[x](../../../../../outside.md)\n", "docs/specs/developments/f/2_x.md"), [])
        proc = self.run_cli("`docs/a.md`\n", "../x.md")
        self.assertEqual(proc.returncode, 2)
        self.assertEqual(proc.stdout, "")

    def test_e36_prose_trailing_marks_and_suffixes(self):
        self.assertEqual(self.paths("see a/b.md? a/c.md! a/d.md:12 a/e.md#sec\n"),
                         ["a/b.md", "a/c.md", "a/d.md", "a/e.md"])

    def test_e37_one_trailing_slash_from_each_source(self):
        self.assertEqual(self.paths("`app/auth/`\n"), ["app/auth"])
        self.mkdir("app")
        self.assertEqual(self.paths("see app/auth/ now\n"), ["app/auth"])
        self.assertEqual(self.paths("[auth](app/auth/)\n"), ["app/auth"])

    def test_e38_line_ranges(self):
        self.assertEqual(self.paths("a/d.md:12-20 a/f.md:L12 a/g.md:L12-L20 a/h.md:L3-9\n"),
                         ["a/d.md", "a/f.md", "a/g.md", "a/h.md"])

    def test_e39_shell_example_floor_path(self):
        doc = FENCE + "bash\nbash scripts/development-workflow/delete-branch.sh --dry-run\n" + FENCE + "\n"
        self.assertEqual(self.paths(doc), ["scripts/development-workflow/delete-branch.sh"])

    def test_e40_fence_placeholders(self):
        doc = FENCE + "\n<placeholder> $VAR/x foo/bar\n" + FENCE + "\n"
        self.assertEqual(self.paths(doc), [])

    def test_e41_unclosed_fence(self):
        self.assertEqual(self.paths(FENCE + "\nscripts/b.sh\n`foo/bar`\n"), ["scripts/b.sh"])

    def test_e42_info_string(self):
        self.assertEqual(self.paths(FENCE + "bash scripts/a.sh\necho\n" + FENCE + "\n"), ["scripts/a.sh"])

    def test_e43_text_after_closer_run_is_content(self):
        doc = FENCE + "\n" + FENCE + "bash\n`foo/bar`\n" + FENCE + "  \n`foo/baz`\n"
        self.assertEqual(self.paths(doc), ["foo/baz"])

    def test_e44_backtick_in_info_string_is_not_a_fence(self):
        self.assertEqual(self.paths(FENCE + "scripts/a.sh" + FENCE + "\n`foo/bar`\n"),
                         ["scripts/a.sh", "foo/bar"])

    def test_e45_marker_kinds_do_not_close_each_other(self):
        doc = (FENCE + "\n~~~\n`foo/bar`\n" + FENCE + "\n"
               "~~~\n" + FENCE + "\n`foo/qux`\n~~~\n`foo/baz`\n")
        self.assertEqual(self.paths(doc), ["foo/baz"])

    def test_e46_missing_or_directory_plan_file(self):
        for plan_file in (Path(self.temp.name) / "missing.md", self.root):
            with self.subTest(plan_file=plan_file):
                proc = self.run_cli(None, plan_file=plan_file)
                self.assertEqual(proc.returncode, 2)
                self.assertEqual(proc.stdout, "")

    def test_plan_flags_only_with_plan_paths(self):
        for extra in (["--plan-file", str(self.plan)], ["--plan-path", "docs/a.md"]):
            with self.subTest(extra=extra):
                proc = subprocess.run([sys.executable, str(helper), "--repo-root", str(self.root), *extra],
                                      input='{"changed_files":[]}', text=True, capture_output=True)
                self.assertEqual(proc.returncode, 2)
                self.assertEqual(proc.stdout, "")

    def test_default_mode_unchanged_with_stdin(self):
        proc = subprocess.run([sys.executable, str(helper), "--repo-root", str(self.root)],
                              input='{"changed_files":[]}', text=True, capture_output=True)
        self.assertEqual((proc.returncode, json.loads(proc.stdout)), (0, {"matches": {}}))
        proc = subprocess.run([sys.executable, str(helper), "--repo-root", str(self.root)],
                              stdin=subprocess.DEVNULL, text=True, capture_output=True)
        self.assertEqual(proc.returncode, 2)


unittest.main()
PY
