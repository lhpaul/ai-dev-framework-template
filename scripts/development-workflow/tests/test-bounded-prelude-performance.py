#!/usr/bin/env python3
"""Synthetic regression tests for #2089 and #1449; no real config, repository or API reads.

#1449 adds the /run-item expected merge risk cases: evidence scenarios, the
per-call deadline cases (A) to (D) and AC14, all run end to end through a
copied prelude in a temporary tree with a gh stub and a temporary git repo.
"""
import base64
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[3]
SCRIPTS = ROOT / 'scripts/development-workflow'


def function(name, source):
    text = source.read_text()
    start = text.index(name + '() {')
    return text[start:text.index('\n}', start) + 2] + '\n'


class PreludeRegression(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.path = Path(self.temp.name)
        self.env = dict(os.environ)
        for key in list(self.env):
            if key.startswith(('AI_DEV_WORKFLOW', '_BOUNDED_PRELUDE')):
                del self.env[key]
        self.env['BOUNDED_PRELUDE_TIMEOUT_SECONDS'] = '15'

    def shell(self, text, *args):
        return subprocess.run(['bash', '-c', 'set -euo pipefail\n' + text, '--', *map(str, args)],
                              cwd=self.path, env=self.env, capture_output=True, text=True, timeout=20)

    def test_extractor_rules_and_large_documents(self):
        extract = function('extract_github_issue_number', SCRIPTS / 'workflow-lib.sh')
        cases = [
            ('20260101010101_77-slug', [('a.md', '**Issue**: #00042\n')], '00042'),
            ('77-slug', [('a.md', '**Issue**:\t[#123](url) #999\n')], '123'),
            ('77-slug', [('b.md', '**Issue**: #2\n'), ('a.md', '**Issue**: #1\n')], '1'),
            ('77-slug', [('a.md', ' **Issue**: #1\n**Issue**: #8\n**Issue**: #9\n')], '8'),
            ('20260101010101_77-slug', [('a.md', '**Issue**: 123\n**issue**: #4\n')], '77'),
            ('88-slug', [('a.txt', '**Issue**: #1\n'), ('nested/a.md', '**Issue**: #2\n')], '88'),
            ('no-id', [('a.md', '**Issue**: #3')], ''),  # preserve incomplete-line rule
            ('2026010101010_77-slug', [], ''),
            ('no-id', [('a.md', 'x' * 1000 + '\n')], ''),
            ('no-id', [('a.md', ('ordinary line\n' * 10000) + '**Issue**: [#95](url)\n')], '95'),
        ]
        for i, (slug, docs, expected) in enumerate(cases):
            folder = self.path / str(i) / slug
            folder.mkdir(parents=True)
            for name, contents in docs:
                target = folder / name
                target.parent.mkdir(exist_ok=True)
                target.write_text(contents)
            result = self.shell(extract + 'extract_github_issue_number "$1"', folder)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, expected, slug)

    def test_head_search_argv_cache_and_filtering(self):
        source = SCRIPTS / 'run-epic-scope-resolver.sh'
        code = '\n'.join(function(name, source) for name in (
            'discover_prs_via_head_search', 'discover_prs_via_head_search_uncached',
            'discover_integration_bases_for_issue'))
        mock = self.path / 'gh'
        mock.write_text('''#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
with open(os.environ['CALL_LOG'], 'a') as log:
    log.write(json.dumps(args) + '\\n')
if args[:2] == ['pr', 'list']:
    print('[]')
elif args[:2] == ['search', 'prs']:
    assert args[2] == '321 in:head'
    assert args[args.index('--repo') + 1] == 'synthetic/repo'
    assert args[args.index('--head') + 1] in [p + '/' for p in ['spec','implementation-plan','feature','feat','fix','refactor','hotfix']]
    if args[args.index('--head') + 1] == 'fix/' and os.environ['HAS_PR'] == '1':
        print('7\\n8')
elif args[:2] == ['pr', 'view']:
    head = 'fix/321-correct' if args[2] == '7' else 'fix/3210-unrelated'
    print(json.dumps(dict(number=int(args[2]), title='Synthetic', state='OPEN', headRefName=head,
                         baseRefName='develop-synthetic', isDraft=True, labels=[], mergedAt=None)))
else:
    sys.exit(99)
''')
        mock.chmod(0o755)
        self.env.update(PATH=str(self.path) + os.pathsep + self.env['PATH'], CALL_LOG=str(self.path / 'calls'))
        for has_pr in ('0', '1'):
            with self.subTest(has_pr=has_pr):
                cache = self.path / ('cache' + has_pr)
                cache.mkdir()
                self.env['HAS_PR'] = has_pr
                (self.path / 'calls').write_text('')
                result = self.shell('tmp_dir="$1"\nrepo=synthetic/repo\nHEAD_REF_TEAM_PREFIX_RE=""\nHEAD_REF_KIND_RE="(spec|implementation-plan|feature|feat|fix|refactor|hotfix)"\nHEAD_REF_KIND_PREFIXES="spec implementation-plan feature feat fix refactor hotfix"\n' + code + '''
first="$(discover_prs_via_head_search 321)"
second="$(discover_prs_via_head_search 321)"
[ "$first" = "$second" ]
discover_integration_bases_for_issue 321 >/dev/null
printf '%s' "$second"
''', cache)
                self.assertEqual(result.returncode, 0, result.stderr)
                data = json.loads(result.stdout)
                self.assertEqual([p['number'] for p in data['open']], [7] if has_pr == '1' else [])
                calls = [json.loads(line) for line in (self.path / 'calls').read_text().splitlines()]
                self.assertEqual(sum(c[:2] == ['search', 'prs'] for c in calls), 7)
                self.assertEqual(sum(c[:2] == ['pr', 'list'] for c in calls), 1)

    def fixture(self, stall=''):
        shutil.copy(SCRIPTS / 'run-bounded-prelude.sh', self.path)
        extract = function('extract_github_issue_number', SCRIPTS / 'workflow-lib.sh')
        (self.path / 'workflow-lib.sh').write_text('''
workflow_effective_config_file() { return 1; }
workflow_template_is_template() { printf true; }
workflow_repo_root() { printf '%s' "$FIXTURE_ROOT"; }
workflow_branch_pr_evidence_single_item() { printf none; }
''' + extract + ('sleep 40\n' if stall == 'configuration' else ''))
        scope = dict(scopeSource='item', resolvedIssueNumber=999, baseBranch='develop',
                     items=[dict(number=999, title='Synthetic', status='In Development', type='Bug')])
        self.env['FIXTURE_ROOT'] = str(self.path)
        self.env['SCOPE_JSON'] = json.dumps(scope)
        resolver = self.path / 'run-item-scope-resolver.sh'
        resolver.write_text('#!/usr/bin/env bash\n' + (
            # Descendant ignores TERM; the supervisor must also send KILL.
            'bash -c \'trap "" TERM; sleep 3; touch "$FIXTURE_ROOT/escaped"\' &\nwait\n'
            if stall == 'scope' else 'printf "%s" "$SCOPE_JSON"\n'))
        resolver.chmod(0o755)
        gate = self.path / 'framework-mode-backlog-type-gate.sh'
        gate.write_text('#!/usr/bin/env bash\nprintf "RESULT=continue\\n"\n')
        gate.chmod(0o755)
        policy = self.path / 'run-epic-policy-recommender.sh'
        policy.write_text('#!/usr/bin/env bash\nprintf \'%s\' \'{"effectivePolicy":{"base":"develop","mayMerge":false,"maxRisk":"medium","delegateReview":true,"mayStartBacklog":true},"fieldSources":{},"requiresConfirmation":true}\'\n')
        policy.chmod(0o755)

    def prelude(self, budget='15'):
        self.env['BOUNDED_PRELUDE_TIMEOUT_SECONDS'] = budget
        return subprocess.run(['bash', str(self.path / 'run-bounded-prelude.sh'), '--original-command',
                               '/run-item 999 fabricated-sensitive-marker', '--issue', '999', '--json'],
                              cwd=self.path, env=self.env, capture_output=True, text=True, timeout=20)

    def test_global_timeout_during_configuration_and_scope(self):
        for stage in ('configuration', 'scope', 'artifacts'):
            with self.subTest(stage=stage):
                self.fixture(stage)
                if stage == 'artifacts':
                    folder = self.path / 'docs/specs/developments/1-synthetic'
                    folder.mkdir(parents=True)
                    with (self.path / 'workflow-lib.sh').open('a') as lib:
                        lib.write('extract_github_issue_number() { while :; do :; done; }\n')
                started = time.monotonic()
                result = self.prelude('1')
                self.assertEqual(result.returncode, 124, result.stderr)
                self.assertLess(time.monotonic() - started, 3)
                self.assertEqual(json.loads(result.stdout)['stage'], stage)
                self.assertNotIn('fabricated-sensitive-marker', result.stdout + result.stderr)
                self.assertNotIn(str(self.path), result.stdout + result.stderr)
                if stage == 'scope':
                    time.sleep(3)
                    self.assertFalse((self.path / 'escaped').exists(), 'descendant survived global timeout')

    def test_many_folders_finish_and_stdout_stays_json(self):
        self.fixture()
        for i in range(40):
            folder = self.path / 'docs/specs/developments' / ('20260101010101_%s-synthetic' % (i + 1))
            folder.mkdir(parents=True)
            (folder / 'a.md').write_text('ordinary synthetic line\n' * 500)
        result = self.prelude()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)['scope']['resolvedIssueNumber'], 999)
        for stage in ('configuration', 'guardrails', 'scope', 'artifacts', 'policy', 'output'):
            self.assertIn('stage=' + stage, result.stderr)
        self.assertNotIn('fabricated-sensitive-marker', result.stderr)

    def test_invalid_budget_is_safe(self):
        self.fixture()
        result = self.prelude('fabricated-sensitive-marker')
        self.assertEqual(result.returncode, 64)
        self.assertNotIn('fabricated-sensitive-marker', result.stdout + result.stderr)


# ---------------------------------------------------------------------------
# #1449 T4: expected merge risk, end to end through a copied prelude.
#
# Every case runs the real evidence step: the tree's run-bounded-prelude.sh is
# a copy (so case (D) can edit it), its sibling scripts are symlinks to the
# real ones (the prelude calls them through SCRIPT_DIR, V25), and only the
# scope resolvers are stubs. A logging gh stub and a logging git wrapper sit
# first on PATH; git itself is real, over a real temporary repository.
# ---------------------------------------------------------------------------

GH_STUB = r'''#!/usr/bin/env python3
import json, os, signal, subprocess, sys, time
args = sys.argv[1:]
scen = json.load(open(os.environ['GH_SCENARIO']))
started = time.time()
with open(os.environ['GH_LOG'], 'a') as log:
    log.write(json.dumps({'argv': args, 'pid': os.getpid(), 'start': started}) + '\n')
with open(os.environ['GH_PIDS'], 'a') as pids:
    pids.write('%d\n' % os.getpid())
joined = ' '.join(args)

def count(key):
    path = os.environ['GH_STATE']
    state = json.load(open(path)) if os.path.exists(path) else {}
    state[key] = state.get(key, 0) + 1
    json.dump(state, open(path, 'w'))
    return state[key]

behavior = scen.get('behavior', '')
if behavior and scen.get('match', '') in joined:
    if behavior == 'sleep':
        time.sleep(scen.get('sleep', 60))
        if scen.get('marker'):
            open(scen['marker'], 'w').write('late')
        sys.exit(0)
    if behavior == 'sigstop':
        os.kill(os.getpid(), signal.SIGSTOP)
    if behavior == 'grandchild' and args[:2] == ['pr', 'view'] and count('grandchild') == 1:
        subprocess.Popen([sys.executable, '-c',
                          'import os, sys, time\nopen(sys.argv[1], "w").write(str(os.getpid()))\ntime.sleep(60)',
                          scen['grandchild_pidfile']])

def number_after(verb):
    return args[2]

if args[:2] == ['repo', 'view']:
    print(json.dumps({'nameWithOwner': scen.get('slug', 'example/repo')}))
elif args[:2] == ['pr', 'view'] and 'headRefOid' in args:
    heads = scen['heads'][args[2]]
    print(json.dumps({'headRefOid': heads[min(count('head-' + args[2]), len(heads)) - 1]}))
elif args[:2] == ['pr', 'view'] and 'mergeCommit' in args:
    print(json.dumps({'mergeCommit': {'oid': scen['merge'][args[2]]}}))
elif args[:2] == ['pr', 'diff']:
    for path in scen['diff'][args[2]]:
        print(path)
elif args[:2] == ['api', 'graphql']:
    cursor = next((a.split('=', 1)[1] for a in args if a.startswith('cursor=')), '')
    index = int(cursor[1:]) if cursor else 0
    if index in scen.get('refs_fail_pages', []):
        sys.exit(1)
    pages = scen.get('refs_pages', [{'nodes': [], 'pageInfo': {'hasNextPage': False, 'endCursor': None}}])
    print(json.dumps({'data': {'repository': {'refs': pages[index]}}}))
elif args[:1] == ['api'] and '/compare/' in args[1]:
    key = args[1].split('/compare/', 1)[1]
    if key not in scen.get('compare', {}):
        sys.exit(1)
    print(json.dumps(scen['compare'][key]))
elif args[:1] == ['api'] and '/contents/' in args[1]:
    key = args[1].split('/contents/', 1)[1]
    if key not in scen.get('contents', {}):
        sys.exit(1)
    body = json.dumps(scen['contents'][key])
    if '--jq' in args:
        jq = subprocess.run(['jq', '-r', args[args.index('--jq') + 1]], input=body, text=True, capture_output=True)
        sys.stdout.write(jq.stdout)
        sys.exit(1 if jq.returncode else 0)
    print(body)
else:
    sys.exit(99)
'''

GIT_WRAPPER = '''#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$GIT_LOG"
exec "$REAL_GIT" "$@"
'''

CONFIG = '''schema_version: 2
issue_tracker:
  provider: github_projects
guardrails:
  mode: delegated
  stages:
    implementation:
      may_merge_pr: true
      max_merge_risk: medium
'''

SHA_A = 'a' * 40
SHA_B = 'b' * 40
SHA_M = 'c' * 40
FLAGS_LOW = ['--delegate-review', '--may-merge', '--may-start-backlog', 'true', '--max-risk', 'low']
FLAGS_MEDIUM = ['--delegate-review', '--may-merge', '--may-start-backlog', 'true', '--max-risk', 'medium']
POINTER = 'docs/workflow/development-workflow/guardrails.md#mapping-product-paths-to-low'


def page(nodes, next_cursor=None):
    return {'nodes': [{'name': name, 'target': {'oid': oid}} for name, oid in nodes],
            'pageInfo': {'hasNextPage': next_cursor is not None, 'endCursor': next_cursor}}


def compare(files, ahead=1):
    return {'ahead_by': ahead, 'files': [{'filename': f} for f in files]}


class ExpectedRiskTree(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.real_git = shutil.which('git')
        self.repo = self.base / 'repo'
        self.repo.mkdir()
        self.git_env = dict(os.environ, GIT_AUTHOR_NAME='T', GIT_AUTHOR_EMAIL='t@example.invalid',
                            GIT_COMMITTER_NAME='T', GIT_COMMITTER_EMAIL='t@example.invalid')
        self.git('init', '-q', '-b', 'develop')
        (self.repo / '.ai-dev-workflow.yaml').write_text(CONFIG)
        (self.repo / 'docs').mkdir()
        (self.repo / 'docs/a.md').write_text('a\n')
        (self.repo / 'app').mkdir()
        (self.repo / 'app/keep.txt').write_text('k\n')
        self.git('add', '-A')
        self.git('commit', '-qm', 'base')
        self.build_tree()
        self.pids = []
        self.addCleanup(self.kill_recorded)

    def git(self, *args, cwd=None):
        return subprocess.run([self.real_git, '-c', 'commit.gpgsign=false', *args], cwd=cwd or self.repo,
                              env=self.git_env, check=True, capture_output=True, text=True).stdout

    def build_tree(self):
        self.tree = self.repo / 'scripts/development-workflow'
        self.tree.mkdir(parents=True)
        for source in SCRIPTS.iterdir():
            if not source.is_file():
                continue
            target = self.tree / source.name
            if source.name == 'run-bounded-prelude.sh':
                shutil.copy(source, target)
            elif source.name in ('run-item-scope-resolver.sh', 'run-epic-scope-resolver.sh'):
                target.write_text('#!/usr/bin/env bash\nprintf "%s" "$SCOPE_JSON"\n')
                target.chmod(0o755)
            else:
                target.symlink_to(source)
        self.bin = self.base / 'bin'
        self.bin.mkdir()
        (self.bin / 'gh').write_text(GH_STUB)
        (self.bin / 'git').write_text(GIT_WRAPPER)
        for name in ('gh', 'git'):
            (self.bin / name).chmod(0o755)
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(('AI_DEV_WORKFLOW', '_BOUNDED_PRELUDE'))}
        self.env.update(PATH=str(self.bin) + os.pathsep + self.env['PATH'], REAL_GIT=self.real_git,
                        GH_LOG=str(self.base / 'gh.log'), GH_STATE=str(self.base / 'gh.state'),
                        GH_PIDS=str(self.base / 'gh.pids'), GH_SCENARIO=str(self.base / 'scenario.json'),
                        GIT_LOG=str(self.base / 'git.log'), WORKFLOW_TARGET_GITHUB_REPO='example/repo',
                        BOUNDED_PRELUDE_TIMEOUT_SECONDS='30')
        for key in ('GH_LOG', 'GIT_LOG', 'GH_PIDS'):
            Path(self.env[key]).write_text('')

    def kill_recorded(self):
        pids = list(self.pids)
        for name in ('gh.pids', 'grandchild.pid'):
            path = self.base / name
            if path.exists():
                pids += [int(x) for x in path.read_text().split() if x.strip()]
        for pid in pids:
            try:
                os.kill(pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass

    def scope(self, open_prs=(), merged=(), status='In Development', unavailable=False, number=1449):
        item = dict(number=number, title='Synthetic', status=status, type='Feature', labels=[],
                    pullRequests=dict(open=list(open_prs), merged=list(merged)))
        if unavailable:
            item['prEvidenceUnavailable'] = True
        groups = dict(eligible=[item], blocked=[], already_merged=[], in_review=[], ambiguous=[], out_of_scope=[])
        return dict(scopeSource='item', epicNumber=None, itemInput=str(number), resolvedIssueNumber=number,
                    baseBranch='develop', baseAmbiguous=False, baseReason='default integration branch',
                    policy=dict(delegateReview=True, mayMerge=True, mayStartBacklog=True, maxRisk='low'),
                    groups=groups, items=[item])

    def run_prelude(self, scope, scenario=None, flags=FLAGS_LOW, json_output=True, selector=('--issue', '1449'),
                    budget=None, timeout=60):
        (self.base / 'scenario.json').write_text(json.dumps(scenario or {}))
        self.env['SCOPE_JSON'] = json.dumps(scope)
        if budget:
            self.env['BOUNDED_PRELUDE_TIMEOUT_SECONDS'] = budget
        argv = ['bash', str(self.tree / 'run-bounded-prelude.sh'), '--original-command',
                '/run-item 1449 ' + ' '.join(flags), *selector, *flags] + (['--json'] if json_output else [])
        started = time.monotonic()
        proc = subprocess.run(argv, cwd=self.repo, env=self.env, capture_output=True, text=True, timeout=timeout)
        self.elapsed = time.monotonic() - started
        return proc

    def risk(self, scope, scenario=None, flags=FLAGS_LOW):
        proc = self.run_prelude(scope, scenario, flags)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        er = data['policyRecommendation']['expectedRisk']
        self.assertNotEqual(er['evidenceReasonCode'], 'risk_map_invalid')
        return er, data

    def gh_calls(self):
        return [json.loads(line) for line in Path(self.env['GH_LOG']).read_text().splitlines()]

    def git_calls(self):
        return Path(self.env['GIT_LOG']).read_text().splitlines()

    def pr(self, number, head, merged_at=None):
        entry = dict(number=number, title='x', headRefName=head, baseRefName='develop')
        if merged_at:
            entry['mergedAt'] = merged_at
        return entry

    def write_plan(self, body, folder='20260101000000_1449-synthetic'):
        path = self.repo / 'docs/specs/developments' / folder
        path.mkdir(parents=True, exist_ok=True)
        (path / '1_1449-synthetic_specs.md').write_text('**Issue**: #1449\n')
        (path / '2_1449-synthetic_implementation-plan.md').write_text(body)

    def wait_gone(self, pid, seconds=5):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                return True
            time.sleep(0.05)
        return False


class ExpectedRiskEvidence(ExpectedRiskTree):
    def open_pr_scenario(self, files, heads=(SHA_A, SHA_A)):
        return {'heads': {'12': list(heads)}, 'diff': {'12': list(files)}}

    def test_ac1_open_pr_exceeds_text_and_json(self):
        scope = self.scope(open_prs=[self.pr(12, 'feature/1449-x')])
        er, _ = self.risk(scope, self.open_pr_scenario(['app/main.py']))
        self.assertEqual((er['outcome'], er['level'], er['source']['text']),
                         ('exceeds_max_risk', 'medium', 'open pull request #12 at aaaaaaa'))
        self.assertEqual(er['ceiling']['text'], 'ceiling low (invocation flag)')
        text = self.run_prelude(scope, self.open_pr_scenario(['app/main.py']), json_output=False)
        self.assertEqual(text.returncode, 0, text.stderr)
        out = text.stdout
        self.assertLess(out.index('Effective policy:'), out.index('Expected merge risk:'))
        self.assertLess(out.index('Expected merge risk:'), out.index('Human checkpoints:'))
        self.assertIn('outcome: Exceeds max risk', out)
        self.assertIn('  - uncategorized implementation file: app/main.py', out)
        self.assertIn('--max-risk medium', out)
        self.assertIn(POINTER, out)
        verbs = {tuple(c['argv'][:2]) for c in self.gh_calls()}
        self.assertEqual(verbs, {('pr', 'view'), ('pr', 'diff')})
        self.assertTrue(all('-R' in c['argv'] for c in self.gh_calls()))

    def test_ac2_within(self):
        scope = self.scope(open_prs=[self.pr(12, 'fix/1449-x')])
        er, _ = self.risk(scope, self.open_pr_scenario(['app/main.py']), FLAGS_MEDIUM)
        self.assertEqual(er['outcome'], 'within_max_risk')

    def test_pr_snapshot_moved_and_stable(self):
        scope = self.scope(open_prs=[self.pr(12, 'feature/1449-x')])
        er, _ = self.risk(scope, self.open_pr_scenario(['app/main.py'], heads=(SHA_A, SHA_B)))
        self.assertEqual((er['outcome'], er['reason'], er['evidenceMoved'], er['evidenceReasonDetail'], er['level']),
                         ('unknown', 'evidence moved during lookup', True, 'pull_request', None))
        self.assertEqual(sum(c['argv'][:2] == ['pr', 'diff'] for c in self.gh_calls()), 1)

    def test_ac3_backlog_fast_track_no_evidence(self):
        for flags, hint in ((FLAGS_LOW, True), (FLAGS_MEDIUM, False)):
            with self.subTest(flags=flags):
                Path(self.env['GH_LOG']).write_text('')
                er, data = self.risk(self.scope(status='Backlog'), {}, flags)
                self.assertEqual((er['outcome'], er['reason'], er['level']),
                                 ('unknown', 'no implementation plan, branch or pull request yet', None))
                lines = '\n'.join(data['policyRecommendation']['confirmationSummary']['expectedRiskLines'])
                self.assertEqual('uncategorized files default to medium' in lines, hint)
                self.assertEqual(POINTER in lines, hint)
                self.assertTrue(any(c['argv'][:2] == ['api', 'graphql'] for c in self.gh_calls()))

    def plan_case(self, body, flags=FLAGS_MEDIUM, scope=None):
        self.write_plan(body)
        er, _ = self.risk(scope or self.scope(), {}, flags)
        self.assertEqual(er['source']['text'], 'implementation plan (prediction)')
        return er

    def test_ac4_plan_scenarios(self):
        cases = [
            ('## Layer-by-Layer Changes\n- [ ] `docs/a.md`\n- also `auth/x.py`\n', 'auth/x.py'),
            ('## Layer-by-Layer Changes\n- [ ] `docs/a.md`\n- [ ] `auth/session`\n', 'auth/session'),
            ('`docs/a.md`\nalso update scripts/development-workflow/delete-branch.sh as described\n',
             'scripts/development-workflow/delete-branch.sh'),
            ('`docs/a.md`\nadd app/auth/session next\n', 'app/auth/session'),
            ('## Files to change\n- `docs/a.md`\n## Context\n- `scripts/development-workflow/delete-branch.sh`\n',
             'scripts/development-workflow/delete-branch.sh'),
        ]
        for body, floor_path in cases:
            with self.subTest(floor_path=floor_path):
                er = self.plan_case(body)
                self.assertEqual((er['outcome'], er['level'], er['floorNote']), ('exceeds_max_risk', 'high', True))
                self.assertIn(floor_path, [p['path'] for p in er['contributingPaths']])

    def test_plan_only_local_source(self):
        er = self.plan_case('Change `auth/x.py`.\n')
        self.assertEqual((er['level'], er['source']['path']),
                         ('high', 'docs/specs/developments/20260101000000_1449-synthetic/2_1449-synthetic_implementation-plan.md'))

    def test_plan_only_remote_source(self):
        plan = 'docs/specs/developments/20260101000000_1449-x/2_1449-x_implementation-plan.md'
        scenario = {'heads': {'30': [SHA_A, SHA_A]}, 'diff': {'30': [plan, 'docs/testing/x.md']},
                    'contents': {plan + '?ref=' + SHA_A: {'encoding': 'base64',
                                                          'content': base64.b64encode(b'Change `auth/x.py`.\n').decode()}}}
        er, _ = self.risk(self.scope(open_prs=[self.pr(30, 'implementation-plan/1449-x')]), scenario, FLAGS_MEDIUM)
        self.assertEqual((er['source']['text'], er['level']), ('implementation plan (prediction)', 'high'))
        contents = [c['argv'][1] for c in self.gh_calls() if '/contents/' in ' '.join(c['argv'])]
        self.assertEqual(contents, ['repos/example/repo/contents/' + plan + '?ref=' + SHA_A])

    def test_plan_pr_moved_and_unsafe_path(self):
        plan = 'docs/specs/developments/20260101000000_1449-x/2_1449-x_implementation-plan.md'
        unsafe = 'docs/specs/developments/x?ref=main/2_x_implementation-plan.md'
        scope = self.scope(open_prs=[self.pr(30, 'implementation-plan/1449-x')])
        for path, heads, moved in ((plan, (SHA_A, SHA_B), True), (unsafe, (SHA_A, SHA_A), False)):
            with self.subTest(path=path):
                Path(self.env['GH_LOG']).write_text('')
                Path(self.env['GH_STATE']).unlink(missing_ok=True)
                er, _ = self.risk(scope, {'heads': {'30': list(heads)}, 'diff': {'30': [path]}})
                self.assertEqual((er['evidenceReasonCode'], er['evidenceReasonDetail'], er['evidenceMoved']),
                                 ('evidence_unavailable', 'plan', moved))
                self.assertEqual(er['reason'], 'evidence moved during lookup' if moved else 'implementation plan cannot be read')
                self.assertFalse(any('/contents/' in ' '.join(c['argv']) for c in self.gh_calls()))

    def test_ac4_pr_wins_over_plan(self):
        self.write_plan('Change `auth/x.py`.\n')
        er, _ = self.risk(self.scope(open_prs=[self.pr(12, 'feature/1449-x')]),
                          self.open_pr_scenario(['docs/a.md']), FLAGS_MEDIUM)
        self.assertEqual((er['source']['text'], er['level']), ('open pull request #12 at aaaaaaa', 'low'))

    def test_ac5_reasons(self):
        self.write_plan('Change `auth/x.py`.\n')
        cases = [
            (self.scope(unavailable=True), {}, 'pull request evidence unavailable'),
            (self.scope(open_prs=[self.pr(12, 'feature/1449-x'), self.pr(13, 'fix/1449-y')]), {},
             'more than one open implementation pull request'),
            (self.scope(open_prs=[self.pr(12, 'feature/1449-x')]), self.open_pr_scenario([]),
             'implementation change has no changed files yet'),
            (self.scope(merged=[self.pr(20, 'feature/1449-x', '2026-01-01T00:00:00Z')]),
             {'merge': {'20': SHA_M}, 'refs_pages': [page([('feature/1449-x', SHA_A)])]},
             'implementation change already merged; no implementation merge remains'),
            (self.scope(), {'refs_pages': [page([('fix/1449-a', SHA_A), ('fix/1449-b', SHA_B)])],
                            'compare': {'develop...' + SHA_A: compare(['app/a.py']),
                                        'develop...' + SHA_B: compare(['app/b.py'])}},
             'more than one implementation branch'),
        ]
        for scope, scenario, reason in cases:
            with self.subTest(reason=reason):
                Path(self.env['GH_LOG']).write_text('')
                Path(self.env['GH_STATE']).unlink(missing_ok=True)
                er, _ = self.risk(scope, scenario)
                self.assertEqual(er['reason'], reason)
        self.assertEqual(self.gh_calls()[0]['argv'][:2], ['api', 'graphql'])

    def test_ac5_plan_names_no_files_and_invalid_map(self):
        self.write_plan('Nothing concrete here.\n')
        er, _ = self.risk(self.scope())
        self.assertEqual(er['reason'], 'plan does not name the files to change')
        (self.repo / '.ai-dev-workflow.yaml').write_text(CONFIG + '  risk_paths: low\n')
        Path(self.env['GH_LOG']).write_text('')
        proc = self.run_prelude(self.scope())
        self.assertEqual(proc.returncode, 0, proc.stderr)
        er = json.loads(proc.stdout)['policyRecommendation']['expectedRisk']
        self.assertEqual(er['evidenceReasonCode'], 'risk_map_invalid')
        self.assertIn('the merge gate will stop on the same error until it is repaired', er['reason'])
        self.assertEqual(self.gh_calls(), [])

    def test_branch_pagination_cap_and_pinned_compare(self):
        files = compare(['app/main.py'])
        ok = {'refs_pages': [page([('fix/14490-other', SHA_B)], 'c1'), page([('fix/1449-x', SHA_A)])],
              'compare': {'develop...' + SHA_A: files}}
        er, _ = self.risk(self.scope(), ok)
        self.assertEqual(er['source']['text'], 'implementation branch fix/1449-x at aaaaaaa')
        compares = [c['argv'][1] for c in self.gh_calls() if '/compare/' in ' '.join(c['argv'])]
        self.assertEqual(compares, ['repos/example/repo/compare/develop...' + SHA_A])
        self.assertTrue(all(url.endswith(SHA_A) for url in compares))
        graphql = [c['argv'] for c in self.gh_calls() if c['argv'][:2] == ['api', 'graphql']]
        self.assertEqual(len(graphql), 2)
        for scenario, label in ((dict(ok, refs_fail_pages=[1]), 'page'),
                                (dict(ok, compare={'develop...' + SHA_A: compare(['f%d' % i for i in range(300)])}), 'cap')):
            with self.subTest(label=label):
                Path(self.env['GH_STATE']).unlink(missing_ok=True)
                er, _ = self.risk(self.scope(), scenario)
                self.assertEqual((er['evidenceReasonCode'], er['evidenceReasonDetail']), ('evidence_unavailable', 'branch'))

    def test_ac17_follow_up_after_two_squash_merges(self):
        merged = [self.pr(20, 'fix/1449-a', '2026-01-01T00:00:00Z'), self.pr(21, 'fix/1449-b', '2026-02-01T00:00:00Z')]
        sha_c = 'd' * 40
        scenario = {'merge': {'21': SHA_M},
                    'refs_pages': [page([('fix/1449-a', SHA_A), ('fix/1449-b', SHA_B), ('fix/1449-c', sha_c)])],
                    'compare': {SHA_M + '...' + SHA_A: compare(['app/a.py'], 3),
                                SHA_M + '...' + SHA_B: compare([], 0),
                                SHA_M + '...' + sha_c: compare(['app/c.py'], 2),
                                'develop...' + sha_c: compare(['app/c.py'], 2)}}
        er, _ = self.risk(self.scope(merged=merged), scenario)
        self.assertEqual(er['source']['text'], 'implementation branch fix/1449-c at ddddddd')
        self.assertNotEqual(er['outcome'], 'not_compared')
        compares = [c['argv'][1].split('/compare/')[1] for c in self.gh_calls() if '/compare/' in ' '.join(c['argv'])]
        self.assertEqual(compares, [SHA_M + '...' + sha_c, 'develop...' + sha_c])
        views = [c['argv'] for c in self.gh_calls() if c['argv'][:2] == ['pr', 'view']]
        self.assertEqual([v[2] for v in views], ['21'])

    def test_local_only_branch_uses_one_base_sha(self):
        self.git('checkout', '-qb', 'fix/1449-local')
        (self.repo / 'app/main.py').write_text('x\n')
        self.git('add', 'app/main.py')
        self.git('commit', '-qm', 'change')
        self.git('checkout', '-q', 'develop')
        base_sha = self.git('rev-parse', 'develop').strip()
        er, _ = self.risk(self.scope(), {})
        self.assertEqual((er['source']['name'], er['level']), ('fix/1449-local', 'medium'))
        rev_list = [line for line in self.git_calls() if ' rev-list ' in ' ' + line]
        diff = [line for line in self.git_calls() if ' diff ' in ' ' + line]
        self.assertTrue(rev_list and diff)
        self.assertIn(base_sha + '..', rev_list[0])
        self.assertIn(base_sha + '...', diff[0])

    def test_ac10_read_only_and_no_fetch(self):
        origin = self.base / 'origin.git'
        subprocess.run([self.real_git, 'clone', '-q', '--bare', str(self.repo), str(origin)], check=True)
        clone = self.base / 'clone'
        subprocess.run([self.real_git, 'clone', '-q', str(origin), str(clone)], check=True, env=self.git_env)
        other = self.base / 'other'
        subprocess.run([self.real_git, 'clone', '-q', str(origin), str(other)], check=True, env=self.git_env)
        self.git('checkout', '-qb', 'fix/1449-unfetched', cwd=other)
        self.git('push', '-q', 'origin', 'fix/1449-unfetched', cwd=other)
        shutil.move(str(self.tree.parent), str(clone / 'scripts'))
        self.repo, self.tree = clone, clone / 'scripts/development-workflow'
        refs_before = self.git('for-each-ref')
        er, _ = self.risk(self.scope(), {})
        self.assertEqual(er['reason'], 'no implementation plan, branch or pull request yet')
        allowed = {('pr', 'view'), ('pr', 'diff'), ('api', 'graphql'), ('repo', 'view')}
        for call in self.gh_calls():
            argv = call['argv']
            self.assertTrue(tuple(argv[:2]) in allowed or (argv[0] == 'api' and argv[1].startswith('repos/')), argv)
            self.assertNotIn('mutation', ' '.join(argv))
            self.assertFalse({'-X', '--method'} & set(argv))
        for line in self.git_calls():
            self.assertNotRegex(' ' + line, r' (fetch|pull|remote update)( |$)')
        self.assertEqual(self.git('for-each-ref'), refs_before)
        self.assertFalse((clone / '.git/FETCH_HEAD').exists())

    def test_ac15_hub_mode(self):
        (self.repo / '.ai-dev-workflow.yaml').write_text('mode: workflow_hub\n' + CONFIG)
        scope = self.scope(open_prs=[self.pr(12, 'feature/1449-x')])
        er, data = self.risk(scope, self.open_pr_scenario(['app/main.py']))
        self.assertEqual((er['outcome'], er['reason']), ('unknown', 'product repository not resolved'))
        self.assertFalse(er['lowCeilingHint'])
        self.assertEqual(self.gh_calls(), [])
        er, _ = self.risk(scope, self.open_pr_scenario(['app/main.py']),
                          ['--no-delegate-review', '--may-merge', '--may-start-backlog', 'true', '--max-risk', 'low'])
        self.assertEqual((er['outcome'], er['evidenceReason']), ('not_compared', 'product repository not resolved'))

    def test_ac8_policy_invariance(self):
        flags = FLAGS_LOW
        fixtures = [
            (self.scope(open_prs=[self.pr(12, 'feature/1449-x')]), self.open_pr_scenario(['app/main.py']), 'exceeds_max_risk'),
            (self.scope(open_prs=[self.pr(12, 'feature/1449-x')]), self.open_pr_scenario(['docs/a.md']), 'within_max_risk'),
            (self.scope(), {}, 'unknown'),
            (self.scope(merged=[self.pr(20, 'feature/1449-x', '2026-01-01T00:00:00Z')]),
             {'merge': {'20': SHA_M}}, 'not_compared'),
        ]
        stripped = []
        for scope, scenario, outcome in fixtures:
            Path(self.env['GH_STATE']).unlink(missing_ok=True)
            er, data = self.risk(scope, scenario, flags)
            self.assertEqual(er['outcome'], outcome)
            policy = data['policyRecommendation']
            policy.pop('expectedRisk')
            policy['confirmationSummary'].pop('expectedRiskLines')
            stripped.append(policy)
        self.assertTrue(all(p == stripped[0] for p in stripped))
        scope_file = self.base / 'scope.json'
        scope_file.write_text(json.dumps(fixtures[0][0]))
        direct = subprocess.run([str(SCRIPTS / 'run-epic-policy-recommender.sh'), '--scope', str(scope_file),
                                 '--original-command', '/run-item 1449 ' + ' '.join(flags), '--delegate-review=true',
                                 '--may-merge=true', '--may-start-backlog', 'true', '--max-risk', 'low', '--json'],
                                cwd=self.repo, env=self.env, capture_output=True, text=True, check=True)
        self.assertEqual(stripped[0]['copyPasteCommand'], json.loads(direct.stdout)['copyPasteCommand'])

    def test_ac12_epic_and_items_unchanged(self):
        expected_keys = ['audit', 'backlog_start', 'mode', 'section', 'stages', 'stop_conditions']
        stage_keys = ['max_merge_risk', 'may_merge_pr', 'may_open_pr', 'required_evidence']
        scope = dict(self.scope(), scopeSource='epic', epicNumber=1)
        for selector in (('--epic', '1'), ('--items', '1449,1450')):
            with self.subTest(selector=selector):
                proc = self.run_prelude(scope, {}, selector=selector)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                data = json.loads(proc.stdout)
                self.assertNotIn('expectedRisk', data['policyRecommendation'])
                self.assertNotIn('expectedRiskLines', data['policyRecommendation']['confirmationSummary'])
                self.assertEqual(sorted(data['guardrails']), expected_keys)
                for stage in data['guardrails']['stages'].values():
                    self.assertEqual(sorted(stage), stage_keys)
                text = self.run_prelude(scope, {}, selector=selector, json_output=False)
                self.assertNotIn('Expected merge risk:', text.stdout)
                self.assertNotIn('stage=expected_risk', text.stderr)
        self.assertEqual(self.gh_calls(), [])

    def test_d10_wrongly_typed_classification_gives_fallback(self):
        lib = self.tree / 'workflow-lib.sh'
        lib.unlink()
        bad = {'evidence': {'status': 'selected', 'reasonCode': None, 'reasonDetail': None, 'moved': False,
                            'source': {'kind': 'pull_request', 'number': 12, 'sha': SHA_A},
                            'paths': ['app/main.py']},
               'classification': {'risk': 'medium', 'files': 'app/main.py'}}
        lib.write_text('source "%s"\nworkflow_expected_risk_evidence() { printf %%s %s; }\n'
                       % (SCRIPTS / 'workflow-lib.sh', shlex.quote(json.dumps(bad))))
        proc = self.run_prelude(self.scope(), {})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        summary = json.loads(proc.stdout)['policyRecommendation']['confirmationSummary']
        self.assertEqual(summary['expectedRiskLines'],
                         ['- Expected risk: unknown; evidence: none; ceiling unknown; outcome: Unknown',
                          '- Reason: evidence could not be read'])


class ExpectedRiskDeadlines(ExpectedRiskTree):
    """Per-call deadline cases (A) to (D) and AC14, all on the copied tree."""

    def deadline_scope(self):
        return self.scope(open_prs=[self.pr(12, 'feature/1449-x')])

    def stub_pids(self):
        return [int(x) for x in Path(self.env['GH_PIDS']).read_text().split()]

    def assert_timed_out_within(self, proc, budget):
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertLess(self.elapsed, budget)
        self.assertEqual(json.loads(proc.stdout)['policyRecommendation']['expectedRisk']['reason'],
                         'evidence lookup timed out')

    def test_a_slow_call(self):
        proc = self.run_prelude(self.deadline_scope(), {'behavior': 'sleep', 'sleep': 60}, budget='9')
        self.assert_timed_out_within(proc, 9)
        self.assertTrue(self.stub_pids() and all(self.wait_gone(pid) for pid in self.stub_pids()))

    def test_b_stopped_call(self):
        proc = self.run_prelude(self.deadline_scope(), {'behavior': 'sigstop'}, budget='9')
        self.assert_timed_out_within(proc, 9)
        self.assertTrue(self.stub_pids() and all(self.wait_gone(pid) for pid in self.stub_pids()))

    def test_c_descendant_holds_output(self):
        scenario = {'behavior': 'grandchild', 'grandchild_pidfile': str(self.base / 'grandchild.pid'),
                    'heads': {'12': [SHA_A, SHA_A]}, 'diff': {'12': ['app/main.py']}}
        proc = self.run_prelude(self.deadline_scope(), scenario, budget='9')
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertLess(self.elapsed, 9)
        er = json.loads(proc.stdout)['policyRecommendation']['expectedRisk']
        self.assertEqual((er['source']['text'], er['level']), ('open pull request #12 at aaaaaaa', 'medium'))

    def test_d_outer_timeout_during_stage(self):
        prelude = self.tree / 'run-bounded-prelude.sh'
        text = prelude.read_text()
        start = text.index('expected_risk_share_seconds() {')
        self.assertEqual(text.count('expected_risk_share_seconds() {'), 1)
        end = text.index('\n}\n', start) + 3
        prelude.write_text(text[:start] + 'expected_risk_share_seconds() {\n  printf "60\\n"\n}\n' + text[end:])
        proc = self.run_prelude(self.deadline_scope(), {'behavior': 'sleep', 'sleep': 60}, budget='4')
        self.assertEqual(proc.returncode, 124)
        self.assertIn('bounded-prelude: result=timeout stage=expected_risk budget_seconds=4', proc.stderr.splitlines())
        self.assertTrue(self.stub_pids() and all(self.wait_gone(pid) for pid in self.stub_pids()))

    def test_ac14_timeout_bounds_the_prelude(self):
        marker = self.base / 'marker'
        started = time.time()
        proc = self.run_prelude(self.scope(), {'behavior': 'sleep', 'sleep': 12, 'match': 'graphql',
                                               'marker': str(marker)}, budget='9')
        self.assert_timed_out_within(proc, 9)
        calls = [c for c in self.gh_calls() if c['argv'][:2] == ['api', 'graphql']]
        self.assertEqual(len(calls), 1)
        self.assertIn('refPrefix', ' '.join(calls[0]['argv']))
        wait_until = max(calls[0]['start'] + 15, started + 16)
        time.sleep(max(0, wait_until - time.time()))
        self.assertFalse(marker.exists(), 'the killed call kept running past its deadline')


# Writes its own pid, then builds one shape of process tree and stalls.
TREE_COMMAND = r"""
import os, signal, subprocess, sys, time
shape, pids = sys.argv[1], sys.argv[2]
def record(pid):
    with open(pids, 'a') as f:
        f.write('%s\n' % pid)
nap = [sys.executable, '-c', 'import time; time.sleep(60)']
record(os.getpid())
if shape == 'child':
    record(subprocess.Popen(nap).pid)
elif shape == 'nested':
    code = ('import subprocess, sys, time; p = subprocess.Popen(sys.argv[2:]); '
            'open(sys.argv[1], "a").write("%s\\n" % p.pid); time.sleep(60)')
    record(subprocess.Popen([sys.executable, '-c', code, pids, *nap]).pid)
elif shape == 'new_session':
    record(subprocess.Popen(nap, start_new_session=True).pid)
elif shape in ('orphan', 'daemon'):
    code = ('import subprocess, sys; p = subprocess.Popen(sys.argv[2:], start_new_session=%s); ' % (shape == 'daemon') +
            'open(sys.argv[1], "a").write("%s\\n" % p.pid)')
    subprocess.run([sys.executable, '-c', code, pids, *nap], check=True)
elif shape == 'stopped':
    child = subprocess.Popen(nap)
    record(child.pid)
    os.kill(child.pid, signal.SIGSTOP)
time.sleep(60)
"""


class ExpectedRiskCallTimeout(unittest.TestCase):
    """#2359: a timed-out call leaves no descendant and signals nobody else."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.pids = self.base / 'pids'
        self.pids.write_text('')
        self.addCleanup(self.kill_recorded)
        self.call = function('workflow_expected_risk_call', SCRIPTS / 'workflow-lib.sh')

    def kill_recorded(self):
        for path in self.base.glob('pids*'):
            for pid in self.recorded(path):
                try:
                    os.kill(pid, signal.SIGKILL)
                except (ProcessLookupError, PermissionError):
                    pass

    def recorded(self, path=None):
        return [int(x) for x in (path or self.pids).read_text().split()]

    def alive(self, pid):
        # A zombie still has a pid but no longer runs.
        stat = subprocess.run(['ps', '-o', 'stat=', '-p', str(pid)], capture_output=True, text=True).stdout.strip()
        return bool(stat) and not stat.startswith('Z')

    def run_call(self, seconds, *argv, before='', env=None):
        # Same layout as the prelude: a session of its own whose leader is the
        # calling shell, plus a sibling the cleanup must not touch.
        script = (self.call + 'sleep 60 >/dev/null & sibling=$!\n' + before +
                  'status=0\nworkflow_expected_risk_call "$@" || status=$?\n'
                  'kill -0 "$sibling" && echo "status=$status"\nkill "$sibling"\n')
        return subprocess.run(['bash', '-c', script, '--', str(time.time() + seconds), str(self.base / 'out'), *argv],
                              env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                              start_new_session=True, timeout=30)

    def tree(self, shape, path=None):
        return [shutil.which('python3'), '-c', TREE_COMMAND, shape, str(path or self.pids)]

    def test_no_descendant_survives_the_timeout(self):
        shapes = {'alone': 1, 'child': 2, 'nested': 3, 'new_session': 2, 'orphan': 2, 'daemon': 2,
                  'stopped': 2}

        def run(shape):
            path = self.base / ('pids-' + shape)
            proc = self.run_call(8, *self.tree(shape, path))
            pids = self.recorded(path)
            return proc, pids, [pid for pid in pids if self.alive(pid)]

        # Each call has its own session, so the shapes can run side by side.
        with ThreadPoolExecutor(len(shapes)) as pool:
            results = dict(zip(shapes, pool.map(run, shapes)))
        for shape, count in shapes.items():
            with self.subTest(shape=shape):
                proc, pids, survivors = results[shape]
                self.assertEqual((proc.returncode, proc.stdout), (0, 'status=124\n'))
                self.assertEqual(len(pids), count)
                self.assertEqual(survivors, [])

    @unittest.skipUnless(sys.platform.startswith('linux'), 'child subreapers are Linux only')
    def test_orphan_adopted_by_a_subreaper_is_stopped(self):
        # As under `systemd --user`: orphans get a parent other than pid 1.
        script = self.call + 'status=0\nworkflow_expected_risk_call "$@" || status=$?\necho "status=$status"\n'
        reaper = ('import ctypes, subprocess, sys; assert ctypes.CDLL(None).prctl(36, 1, 0, 0, 0) == 0; '
                  'sys.exit(subprocess.run(sys.argv[1:], start_new_session=True).returncode)')
        proc = subprocess.run([sys.executable, '-c', reaper, 'bash', '-c', script, '--', str(time.time() + 8),
                               str(self.base / 'out'), *self.tree('orphan')],
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=30)
        self.assertEqual((proc.returncode, proc.stdout), (0, 'status=124\n'))
        self.assertEqual(len(self.recorded()), 2)
        self.assertEqual([pid for pid in self.recorded() if self.alive(pid)], [])

    def test_cancel_during_cleanup_leaves_nothing_frozen(self):
        # Listing 1 finds the new-session child. Listing 2 stalls, after that
        # child was frozen.
        stub, stalled = self.base / 'bin', self.base / 'stalled'
        stub.mkdir()
        (stub / 'ps').write_text('#!/bin/sh\ncount="%s.count"\necho >> "$count"\n'
                                 'if [ "$(wc -l < "$count")" -ge 2 ]; then : > "%s"; exec sleep 20; fi\n'
                                 'exec "%s" "$@"\n' % (stalled, stalled, shutil.which('ps')))
        (stub / 'ps').chmod(0o755)
        env = dict(os.environ, PATH=str(stub) + os.pathsep + os.environ['PATH'])
        script = self.call + 'workflow_expected_risk_call "$@"\n'
        proc = subprocess.Popen(['bash', '-c', script, '--', str(time.time() + 6), str(self.base / 'out'),
                                 *self.tree('new_session')], env=env, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, start_new_session=True)
        try:
            deadline = time.monotonic() + 15
            while not stalled.exists() and time.monotonic() < deadline:
                time.sleep(0.01)
            self.assertTrue(stalled.exists())
            self.assertEqual(len(self.recorded()), 2)
        finally:
            # Same order as the supervisor's stop_tree(), with a longer grace
            # than its 0.1 s so that a loaded runner can schedule the cleanup.
            os.killpg(proc.pid, signal.SIGTERM)
            time.sleep(1)
            proc.poll()
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
            proc.wait()
        time.sleep(0.2)
        self.assertEqual([pid for pid in self.recorded() if self.alive(pid)], [])

    def test_unusable_ps_still_kills_the_command(self):
        stub = self.base / 'bin'
        stub.mkdir()
        (stub / 'ps').write_text('#!/bin/sh\necho garbage\nexit 1\n')
        (stub / 'ps').chmod(0o755)
        env = dict(os.environ, PATH=str(stub) + os.pathsep + os.environ['PATH'])
        proc = self.run_call(2, *self.tree('alone'), env=env)
        self.assertEqual((proc.returncode, proc.stdout), (0, 'status=124\n'))
        self.assertEqual([pid for pid in self.recorded() if self.alive(pid)], [])

    def test_unrelated_orphans_in_the_group_are_not_signalled(self):
        # One starts right before the command and one while it runs.
        other = self.base / 'pids-other'
        before = ('(sleep 60 >/dev/null & echo $! >> "%s")\n'
                  '( (sleep 1; sleep 60 >/dev/null & echo $! >> "%s") & )\n' % (other, other))
        proc = self.run_call(5, *self.tree('alone'), before=before)
        self.assertEqual((proc.returncode, proc.stdout), (0, 'status=124\n'))
        self.assertEqual([self.alive(pid) for pid in self.recorded(other)], [True, True])
        self.assertEqual([self.alive(pid) for pid in self.recorded()], [False])

    def test_slow_ps_still_stops_the_whole_tree(self):
        # Each listing takes a second, so only a few fit in the time limit.
        stub = self.base / 'bin'
        stub.mkdir()
        (stub / 'ps').write_text('#!/bin/sh\nsleep 1\nexec "%s" "$@"\n' % shutil.which('ps'))
        (stub / 'ps').chmod(0o755)
        env = dict(os.environ, PATH=str(stub) + os.pathsep + os.environ['PATH'])
        proc = self.run_call(4, *self.tree('nested'), env=env)
        self.assertEqual((proc.returncode, proc.stdout), (0, 'status=124\n'))
        self.assertEqual([self.alive(pid) for pid in self.recorded()], [False] * 3)

    def test_reused_orphan_pid_is_not_killed(self):
        # The first listing shows a sibling's pid with the id, as if an orphan
        # had exited after the listing and the sibling had got its pid. The id
        # is read from this call's own command, the child of the stub's parent.
        # The second listing works in one case and fails in the other.
        for second in (0, 1):
            with self.subTest(second_listing_exit=second):
                base = self.base / str(second)
                stub, other = base / 'bin', self.base / ('pids-other-%d' % second)
                stub.mkdir(parents=True)
                (stub / 'ps').write_text(
                    '#!/bin/sh\nout="$("%s" "$@")" || exit 1\nprintf "%%s\\n" "$out"\n[ -e "%s/listed" ] && exit %d\n'
                    ': > "%s/listed"\nid="$(printf "%%s\\n" "$out" | sed -n '
                    '"s/^ *[0-9]*  *$PPID .*WORKFLOW_RISK_CALL_ID=\\([0-9a-f-]\\{36\\}\\).*/\\1/p" | head -n 1)"\n'
                    '[ -n "$id" ] && : > "%s/faked"\necho "$(cat "%s") 1 fake $id"\n'
                    % (shutil.which('ps'), base, second, base, base, other))
                (stub / 'ps').chmod(0o755)
                env = dict(os.environ, PATH=str(stub) + os.pathsep + os.environ['PATH'])
                self.pids.write_text('')
                proc = self.run_call(4, *self.tree('alone'), env=env,
                                     before='(sleep 60 >/dev/null & echo $! > "%s")\n' % other)
                self.assertEqual((proc.returncode, proc.stdout), (0, 'status=124\n'))
                self.assertTrue((base / 'faked').exists())
                [pid] = self.recorded(other)
                stat = subprocess.run(['ps', '-o', 'stat=', '-p', str(pid)], capture_output=True, text=True).stdout.strip()
                self.assertTrue(stat and stat[0] not in 'ZT', stat)
                self.assertEqual([self.alive(pid) for pid in self.recorded()], [False])

    def test_other_exit_codes_are_unchanged(self):
        for argv, seconds, expected in ((['sh', '-c', 'exit 0'], 20, 0), (['sh', '-c', 'exit 7'], 20, 7),
                                        (['sh', '-c', 'exit 124'], 20, 1), (['sh', '-c', 'kill -9 $$'], 20, 1),
                                        ([str(self.base / 'missing')], 20, 127), (['sh', '-c', 'exit 0'], -1, 124)):
            with self.subTest(argv=argv, seconds=seconds):
                self.assertEqual(self.run_call(seconds, *argv).stdout, 'status=%s\n' % expected)

    def test_group_kill_still_stops_the_whole_call(self):
        # The outer supervisor cancels the prelude by signalling its group.
        script = self.call + 'workflow_expected_risk_call "$@"\n'
        proc = subprocess.Popen(['bash', '-c', script, '--', str(time.time() + 60), str(self.base / 'out'),
                                 *self.tree('nested')], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                start_new_session=True)
        try:
            deadline = time.monotonic() + 10
            while len(self.recorded()) < 3 and time.monotonic() < deadline:
                time.sleep(0.05)
            self.assertEqual(len(self.recorded()), 3)
        finally:
            os.killpg(proc.pid, signal.SIGKILL)
            proc.wait()
        deadline = time.monotonic() + 5
        while any(self.alive(pid) for pid in self.recorded()) and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertEqual([pid for pid in self.recorded() if self.alive(pid)], [])


if __name__ == '__main__':
    unittest.main()
