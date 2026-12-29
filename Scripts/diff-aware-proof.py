"""Run with python3 Scripts/diff-aware-proof.py after building the release binary."""
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / '.build/release/mutaswift'
DIFF = ['--git-diff-lines', '--git-diff-base', 'origin/main']
ALLOW = '--ignore-msi-with-no-mutations'
GATES = ['--min-msi', '60', '--min-covered-msi', '80', '--json']
SOURCE = 'Sources/Pricing/A.swift'
TEST = 'Tests/PricingTests/Check.swift'


class Repository(unittest.TestCase):
    verbose = False

    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        (self.root / SOURCE).parent.mkdir(parents=True)
        (self.root / TEST).parent.mkdir(parents=True)
        shutil.copy(ROOT / 'Benchmarks/Fixture/Package.swift', self.root)
        self.command('git', 'init', '-q', '-b', 'main')
        for key, value in [('user.name', 'Fixture'), ('user.email', 'test@example.invalid'),
                           ('commit.gpgsign', 'false'), ('core.hooksPath', '/dev/null'),
                           ('core.autocrlf', 'false')]:
            self.command('git', 'config', key, value)

    def command(self, *args, rc=0):
        result = subprocess.run(args, cwd=self.root, capture_output=True, timeout=180)
        if self.verbose:
            print('$', shlex.join(map(str, args)), 'rc=', result.returncode, flush=True)
            if result.stderr:
                print(result.stderr.decode().strip())
            if result.stdout:
                if args[0] == BINARY:
                    data = json.loads(result.stdout)
                    if isinstance(data, list):
                        print('plan count', len(data))
                    else:
                        print(data['summary'])
                else:
                    print(result.stdout.decode().strip())
        self.assertEqual(result.returncode, rc, (args, result.stderr))
        if args[0] == BINARY and rc == 3:
            self.assertEqual(result.stdout, b'')
        return result

    def commit(self, message):
        self.command('git', 'add', '.')
        self.command('git', 'commit', '-qm', message)

    def branch(self):
        self.commit('base')
        self.command('git', 'update-ref', 'refs/remotes/origin/main', 'HEAD')
        self.command('git', 'switch', '-qc', 'feature')

    def plan(self):
        return self.command(BINARY, '--dry-run', *DIFF).stdout

    def gate(self, rc=0):
        return self.command(BINARY, '--coverage', *DIFF, ALLOW, *GATES, rc=rc)


class Proof(Repository):
    verbose = True

    def setUp(self):
        super().setUp()
        self.source = self.root / SOURCE
        self.source.write_text('func enabled() -> Bool { false }\n' +
                               ''.join(f'func other{i}() -> Bool {{ true }}\n' for i in range(9)))
        self.test = self.root / TEST
        self.test.write_text('import XCTest\n@testable import Pricing\n'
                             'final class Check: XCTestCase {\n'
                             '    func testFlag() { XCTAssertFalse(enabled()); _ = other0() }\n}\n')
        (self.root / 'README').write_text('base\n')
        self.branch()

    def checked(self):
        self.command('git', 'merge-base', 'HEAD', 'origin/main')
        plan = self.command(BINARY, '--dry-run', *DIFF, ALLOW).stdout
        report = self.gate()
        build = self.root / '.build'
        build.mkdir(exist_ok=True)
        (build / 'plan.json').write_bytes(plan)
        (build / 'self.json').write_bytes(report.stdout)
        self.command('python3', ROOT / 'Scripts/check.py', '.build/plan.json', '.build/self.json', '--allow-empty')
        return json.loads(plan), report

    def enable(self):
        self.source.write_text(self.source.read_text().replace('false', 'true'))
        self.test.write_text(self.test.read_text().replace('XCTAssertFalse', 'XCTAssertTrue'))
        self.commit('enable feature')

    def test_E1_N13_changed_only(self):
        self.enable()
        self.command('git', 'diff', '-U0', 'origin/main', '--', SOURCE)
        full = json.loads(self.command(BINARY, '--dry-run').stdout)
        plan, report = self.checked()
        self.assertEqual(len(full), 10)
        self.assertEqual([(m['path'], m['line']) for m in plan], [(SOURCE, 1)])
        self.assertEqual(json.loads(report.stdout)['results'][0]['outcome'], 'killed')
        print('Changed line 1 selected 1 of 10 mutants')
        rows = json.loads(self.command(BINARY, '--coverage', '--json').stdout)['results']
        self.assertEqual([r['mutation']['line'] for r in rows if r['outcome'] == 'survived'], [2])
        print('Unchanged survivor on line 2 confirmed by full fixture run')

    def test_E2_N12_survivor(self):
        self.enable()
        plan = json.loads(self.plan())
        self.test.write_text(self.test.read_text().replace('XCTAssertTrue(enabled())', '_ = enabled()'))
        self.commit('weaken test')
        report = self.gate(rc=4)
        (self.root / 'plan.json').write_text(json.dumps(plan))
        (self.root / 'self.json').write_bytes(report.stdout)
        check = self.command('python3', ROOT / 'Scripts/check.py', 'plan.json', 'self.json', '--allow-empty', rc=1)
        self.assertIn(b'Selected 1 | killed 0 | survived 1 | MSI 0.00% | covered MSI 0.00%', check.stdout)
        self.assertIn(f'Survived {SOURCE}:1 boolean'.encode(), check.stdout)
        rows = json.loads(report.stdout)['results']
        self.assertEqual(rows, [dict(mutation=plan[0], outcome='survived')])
        self.assertEqual(plan[0]['line'], 1)
        print(rows)

    def test_E3_N8_readme(self):
        (self.root / 'README').write_text('docs\n')
        self.commit('docs')
        plan, report = self.checked()
        self.assertEqual(plan, [])
        self.assertIn(b'No mutants were selected for the changed lines.', report.stderr)
        self.command(BINARY, '--coverage', *DIFF, *GATES, rc=4)

    def test_E4_N4_missing_base(self):
        error = self.command(BINARY, '--coverage', '--git-diff-lines', '--git-diff-base',
                             'missing-ref', ALLOW, *GATES, rc=3)
        self.assertIn(b'missing-ref', error.stderr)


class Selection(Repository):
    def setUp(self):
        super().setUp()
        self.a = self.root / SOURCE
        self.b = self.a.with_name('B.swift')
        self.a.write_text('let a = true\nlet b = false\nlet c = true\nlet d = false\n')
        self.b.write_text('let e = true\nlet f = false\n')
        self.a.with_name('Stable.swift').write_text('let stable = true\n')
        (self.root / TEST).write_text('let test = true\n')
        self.branch()

    def golden(self, name, data):
        path = ROOT / 'Tests/Golden' / (name + '.json')
        if os.getenv('UPDATE_GOLDEN') == '1' and not os.getenv('CI'):
            path.write_bytes(data)
        self.assertEqual(path.read_bytes(), data)
        return json.loads(data)

    def test_G1_N1_N2_two_files(self):
        self.a.write_text(self.a.read_text().replace('true', 'false'))
        self.b.write_text('let e = false\nlet f = true\n')
        self.commit('two files')
        rows = self.golden('two-files', self.plan())
        self.assertEqual([(Path(m['path']).name, m['line']) for m in rows],
                         [('A.swift', 1), ('A.swift', 3), ('B.swift', 1), ('B.swift', 2)])
        self.assertFalse(any(m['path'].endswith('Stable.swift') for m in rows))
        self.assertFalse(any(m['path'] == SOURCE and m['line'] in (2, 4) for m in rows))

    def test_G2_deletion(self):
        self.a.write_text(self.a.read_text().replace('let b = false\n', ''))
        self.commit('delete line')
        rows = self.golden('deletion', self.plan())
        self.assertEqual([m['line'] for m in rows], [1, 2])

    def test_G3_N7_rename(self):
        self.b.rename(self.b.with_name('Moved.swift'))
        self.commit('rename')
        plan = self.plan()
        self.command('git', 'config', 'diff.renames', 'copies')
        self.assertEqual(self.plan(), plan)
        rows = self.golden('rename', plan)
        self.assertEqual([m['path'] for m in rows], ['Sources/Pricing/Moved.swift'] * 2)

    def test_G4_multiline(self):
        self.a.write_text('func sum(_ x: Int, _ y: Int) -> Int { x +\n    y }\n')
        self.commit('expression')
        self.command('git', 'update-ref', 'refs/remotes/origin/main', 'HEAD')
        self.a.write_text(self.a.read_text().replace('    y', '    x'))
        self.commit('second operand')
        rows = self.golden('multiline', self.plan())
        self.assertEqual([(m['line'], m['kind']) for m in rows],
                         [(1, 'arithmetic'), (1, 'extended.operand.left')])

    def test_G6_workflow(self):
        workflow = (ROOT / '.github/workflows/mutation.yml').read_text()
        for event in ('pull_request', 'push'):
            self.assertIn(f'  {event}:\n    branches: [main]', workflow)
        setup, steps = workflow.split("if: github.event_name == 'pull_request'")
        pr, push = steps.split("if: github.event_name == 'push'")
        push, upload = push.split('if: always()')
        self.assertRegex(upload, r'uses: actions/upload-artifact@[0-9a-f]{40}\b')
        self.assertIn('include-hidden-files: true', upload)
        self.assertIn('path: |\n            .build/plan.json\n            .build/self.json', upload)
        self.assertNotIn('setup-swift', workflow)
        self.assertNotIn('if:', setup)
        for text in ('fetch-depth: 0', 'git merge-base HEAD origin/main', 'sha256sum -c -',
                     'swift-6.4.4-RELEASE-ubuntu24.04.tar.gz', 'GITHUB_PATH', 'SWIFT_HOST_LIB'):
            self.assertIn(text, setup)
        commands = [line.strip().removeprefix('run: ') for line in setup.splitlines()]
        required = ['swift --version', 'swift build --disable-automatic-resolution',
                    'swift test --disable-automatic-resolution',
                    'swift build --disable-automatic-resolution -c release',
                    'python3 Scripts/diff-aware-proof.py']
        self.assertEqual([cmd for cmd in commands if cmd in required], required)
        self.assertIn('selection=(--git-diff-lines --git-diff-base origin/main --ignore-msi-with-no-mutations)', pr)
        for step, selection, suffix in [(pr, ' "${selection[@]}"', ' --allow-empty'), (push, '', '')]:
            binary = '.build/release/mutaswift'
            self.assertIn(f'{binary} --dry-run{selection} > .build/plan.json', step)
            self.assertIn(f'{binary} --coverage{selection} --min-msi 60 --min-covered-msi 80 --json > .build/self.json', step)
            self.assertIn('python3 Scripts/check.py .build/plan.json .build/self.json' + suffix, step)
            self.assert_gate_status(step)
        for flag in ('--git-diff', '--ignore-msi-with-no-mutations', '--allow-empty'):
            self.assertNotIn(flag, setup + push)

    def assert_gate_status(self, step):
        # Run the workflow shell with stand-ins so neither event can mutate this repository.
        script = textwrap.dedent(step.split('run: |\n', 1)[1].split('      - name:', 1)[0])
        binary = self.root / '.build/release/mutaswift'
        binary.parent.mkdir(parents=True, exist_ok=True)
        checker = self.root / 'Scripts/check.py'
        checker.parent.mkdir(exist_ok=True)
        for gate, check in [(0, 0), (0, 1), (4, 1), (3, 0)]:
            binary.write_text(f'#!/bin/sh\nif [ "$1" = --dry-run ]; then exit 0; fi\nexit {gate}\n')
            binary.chmod(0o755)
            checker.write_text(f'print("checked")\nraise SystemExit({check})\n')
            result = self.command('bash', '-eo', 'pipefail', '-c', script, rc=gate or check)
            self.assertIn(b'checked', result.stdout)

    def test_merge_base_and_defaults(self):
        self.command('git', 'switch', '-q', 'main')
        self.b.write_text('let e = false\n')
        self.commit('advance main independently')
        self.command('git', 'update-ref', 'refs/remotes/origin/main', 'HEAD')
        self.command('git', 'switch', '-q', 'feature')
        self.a.write_text(self.a.read_text().replace('a = true', 'a = false'))
        self.commit('feature')
        explicit = self.plan()
        self.assertEqual([(m['path'], m['line']) for m in json.loads(explicit)], [(SOURCE, 1)])
        self.command('git', 'branch', 'master', 'HEAD')
        default = [BINARY, '--dry-run', '--git-diff-lines']
        self.assertEqual(self.command(*default).stdout, b'[]')
        self.command('git', 'symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/main')
        self.assertEqual(self.command(*default).stdout, explicit)

    def test_N5_shallow(self):
        self.a.write_text('let a = false\n')
        self.commit('head')
        # A shallow boundary makes both refs resolvable but hides the parent edge.
        (self.root / '.git/shallow').write_bytes(self.command('git', 'rev-parse', 'HEAD').stdout)
        self.command('git', 'rev-parse', '--verify', 'origin/main')
        self.command('git', 'merge-base', 'HEAD', 'origin/main', rc=1)
        self.assertIn(b'origin/main', self.gate(rc=3).stderr)

    def test_N6_deleted_file(self):
        self.b.unlink()
        self.commit('delete file')
        self.assertEqual(self.plan(), b'[]')

    def test_N8_makefile(self):
        (self.root / 'Makefile').write_text('all:\n')
        self.commit('makefile')
        self.assertEqual(self.plan(), b'[]')
        report = self.gate()
        self.command(BINARY, '--coverage', *DIFF, *GATES, rc=4)
        (self.root / 'plan.json').write_bytes(b'[]')
        (self.root / 'report.json').write_bytes(report.stdout)
        check = ['python3', ROOT / 'Scripts/check.py', 'plan.json', 'report.json']
        self.command(*check, rc=1)
        (self.root / 'plan.json').write_bytes(b'[{}]')
        self.command(*check, '--allow-empty', rc=1)

    def test_N9_tests_only(self):
        (self.root / TEST).write_text('let test = false\n')
        self.commit('tests')
        self.assertEqual(self.plan(), b'[]')

    def test_N10_whitespace_and_worktree(self):
        self.a.write_text(self.a.read_text().replace('a =', 'a  ='))
        self.commit('spacing')
        self.a.write_text(self.a.read_text().replace('d =', 'd  ='))
        self.assertEqual([m['line'] for m in json.loads(self.plan())], [1, 4])

    def test_N11_untracked(self):
        self.a.with_name('New.swift').write_text('let added = true\n')
        self.assertEqual(self.plan(), b'[]')

    def test_N14_default(self):
        # Capture this reference only with the unmodified base binary.
        reference = ROOT / 'Tests/Golden/default-0728b93.json'
        if os.getenv('UPDATE_GOLDEN') == '1' and not os.getenv('CI'):
            reference.write_bytes(self.command(os.environ['BASE_MUTASWIFT'], '--dry-run').stdout)
        self.assertEqual(reference.read_bytes(), self.command(BINARY, '--dry-run').stdout)


if __name__ == '__main__':
    unittest.main(verbosity=2)
