"""Black-box CLI contracts for disposable Swift packages. Run with Python 3.9+."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

root = Path(__file__).resolve().parents[1]
binary = root / '.build/release/mutaswift'
fixture = root / 'Benchmarks/Fixture'


class Acceptance(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.package = Path(scratch.name) / 'Sample package'
        self.source = self.package / 'Sources/Pricing/A.swift'
        self.test = self.package / 'Tests/PricingTests/Check.swift'
        for file in (self.source, self.test):
            file.parent.mkdir(parents=True)
        (self.package / 'Package.swift').write_bytes((fixture / 'Package.swift').read_bytes())
        self.source.write_text('func enabled() -> Bool { true }')
        self.case('XCTAssertTrue(enabled())')

    def case(self, body):
        method = '' if body is None else 'func testIt() { ' + body + ' }'
        self.test.write_text('import XCTest\n@testable import Pricing\n'
                             'final class Check: XCTestCase { ' + method + ' }')

    def cli(self, *args, code=0):
        original = self.source.read_bytes()
        result = subprocess.run([binary, '--json', *args, self.package],
                                capture_output=True, timeout=90)
        self.assertEqual(result.returncode, code, args)
        self.assertEqual(self.source.read_bytes(), original)
        self.assertFalse((self.package / '.build').exists())
        if code == 3:
            self.assertIn(b'mutaswift:', result.stderr)
            self.assertEqual(result.stdout, b'')
            return
        return json.loads(result.stdout)

    def test_custom_layout(self):
        manifest = self.package / 'Package.swift'
        manifest.write_text(manifest.read_text().replace(
            '.target(name: "Pricing")', '.target(name: "Pricing", path: "Features")').replace(
            'dependencies: ["Pricing"])', 'dependencies: ["Pricing"], path: "Checks")'))
        self.source = self.source.parent.rename(self.package / 'Features') / self.source.name
        self.test = self.test.parent.rename(self.package / 'Checks') / self.test.name
        for empty in ['Sources', 'Tests']:
            (self.package / empty).rmdir()
        args = ['--source-root', 'Features']
        self.cli('--source-root', '../', '--dry-run', code=3)
        edit, = self.cli(*args, *args, '--dry-run')
        self.assertEqual(edit['path'], 'Features/A.swift')
        self.assertEqual(self.cli(*args, '--coverage')['results'],
                         [{'mutation': edit, 'outcome': 'killed'}])

    def test_order_survivor(self):
        self.source.write_text('func record(_ item: String, in cart: inout [String]) { cart.append(item) }')
        setup = 'var cart = ["milk"]; Pricing.record("tea", in: &cart); '
        self.case(setup + 'XCTAssertTrue(cart.contains("tea"))')
        previous = self.cli('--disable', 'extended.*')['results']
        self.assertEqual([r['outcome'] for r in previous], ['killed'])
        rows = self.cli('--coverage')['results']
        survivor, = [r['mutation'] for r in rows if r['outcome'] == 'survived']
        self.assertEqual(survivor['kind'], 'extended.prepend')
        self.assertIn(survivor, self.cli('--dry-run', '--extended'))
        self.case(setup + 'XCTAssertEqual(cart, ["milk", "tea"])')
        replay = self.cli('--run-mutant-id', survivor['id'])['results']
        self.assertEqual(replay, [{'mutation': survivor, 'outcome': 'killed'}])

    def test_extended_selection(self):
        self.source.write_text('func enabled() -> Bool { var x=0; do { defer { x += 1 }; x += 2 }; return x == 3 }')
        args = ['--extended', '--enable', 'extended.defer.*', '--enable', 'extended.comparison.false']
        plan = self.cli('--dry-run', *args)
        self.assertEqual(len(plan), 3)
        ids = [row['id'] for row in reversed(plan)]
        replay = [arg for mid in ids for arg in ('--run-mutant-id', mid)]
        self.cli('--dry-run', *replay, code=3)
        self.cli('--dry-run', *args, *replay, '--run-mutant-id', ids[0], code=3)
        for flag in ('--coverage', '--per-test'):
            rows = self.cli(*args, *replay, flag)['results']
            self.assertEqual([row['mutation'] for row in rows], plan)
            self.assertEqual({r['mutation']['kind']: r['outcome'] for r in rows},
                             {'extended.defer.remove': 'killed', 'extended.defer.eager': 'survived',
                              'extended.comparison.false': 'killed'})

    def test_extended_invalid(self):
        self.source.write_text('func enabled() -> Bool { var x=false; x=true; return x }')
        rows = self.cli('--extended', '--enable', 'extended.operator')['results']
        self.assertEqual([r['outcome'] for r in rows], ['invalid'])

    def test_extended_timeout(self):
        self.source.write_text('func enabled() -> Bool { while true { break }; return true }')
        rows = self.cli('--extended', '--enable', 'extended.break.remove', '--timeout', '1')['results']
        self.assertEqual([r['outcome'] for r in rows], ['timeout'])

    def test_usage_errors(self):
        for option in ('--jobs=0', '--timeout=NaN', '--timeout=inf', '--min-msi=101',
                       '--unknown', '--jobs=2.5', '--limit=0', '--min-covered-msi=-5',
                       '--jobs=9223372036854775808', '--run-mutant-id=bogus',
                       '--batch-size=0', '--json=true', '--logger-github', '--include=',
                       '--git-diff-lines', '--workers=-1', '--exec-timeout=0'):
            with self.subTest(option=option):
                self.cli('--dry-run', option, code=3)

    def test_bad_inputs(self):
        valid = self.source.read_bytes()
        for source in (b'func broken( {', b'\xff'):
            self.source.write_bytes(source)
            self.cli('--dry-run', code=3)
        self.source.write_bytes(valid)
        (self.package / 'Package.swift').unlink()
        self.cli('--dry-run', code=3)

    def test_empty_selection_preserves_baseline(self):
        snapshot = self.package / 'known.json'
        record = dict(original='true', mutation=self.cli('--dry-run')[0])
        saved = json.dumps([record]).encode()
        snapshot.write_bytes(saved)
        args = ['--exclude', 'Sources', '--baseline', 'known.json', '--update-baseline']
        self.assertEqual(self.cli(*args, code=4)['results'], [])
        self.assertEqual(self.cli(*args, '--ignore-msi-with-no-mutations')['results'], [])
        self.assertEqual(snapshot.read_bytes(), saved)

    def test_git_selection(self):
        directory = self.package.parent

        def git(*args):
            subprocess.run(['git', '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid',
                            '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null',
                            '-c', 'core.autocrlf=false', *args], cwd=directory, check=True)

        git('init', '-q')
        self.source = self.source.rename(self.package / '🦊 Price [1].swift')
        self.source.write_bytes(b'let a = false\r\nlet b = true\r\nlet c = false\r\n')
        git('add', '.')
        git('commit', '-qm', 'before')
        args = ['--source-root', '.', '--dry-run', '--git-diff-lines', '--git-diff-base', 'HEAD']
        self.assertEqual(self.cli(*args), [])
        self.source.write_bytes(self.source.read_bytes().replace(b'false', b'true'))
        self.source.with_name('Other.swift').write_text('let d = true')
        self.assertEqual([row['line'] for row in self.cli(*args)], [1, 3])

    def test_invalid_baselines(self):
        for body in ('XCTAssertFalse(enabled())', None):
            with self.subTest(body=body):
                self.case(body)
                self.cli('--coverage', code=3)

    def test_outcomes(self):
        cases = [('timeout', 'if !enabled() { Thread.sleep(forTimeInterval: 4) }'),
                 ('uncovered', 'XCTAssertTrue(true)'), ('survived', '_ = enabled()'),
                 ('killed', 'XCTAssertTrue(enabled())')]
        for outcome, body in cases:
            with self.subTest(outcome=outcome):
                self.case(body)
                killed = int(outcome == 'killed')
                report = self.cli('--coverage', '--timeout', '2', '--min-msi', '100',
                                  '--min-covered-msi', '100', code=0 if killed else 4)
                self.assertEqual([r['outcome'] for r in report['results']], [outcome])
                self.assertEqual(report['summary']['msi'], killed)
                self.assertEqual(report['summary']['coveredCodeMsi'], killed)

    def test_concurrent_hits_leave_untaken_branches_uncovered(self):
        self.source.write_text('extension Item { func choose(_ first: Bool) -> Bool { first ? true : false } }')
        self.source.with_name('B.swift').write_text('''
struct Flag { let hit_0: Bool }
struct Item { let __Mutaswift: Flag }
struct Data {}
struct Foundation {}
private enum __Mutaswift {}
func second() -> Bool { false }
''')
        tests = '''import Dispatch
import XCTest
@testable import Pricing
final class Check: XCTestCase {
    func record(_ name: String) {
        if let id = ProcessInfo.processInfo.environment["MUTASWIFT_ID"] {
            _ = FileManager.default.createFile(atPath: RUNS + "/" + id + name, contents: nil)
        }
    }
    func testFirst() {
        record("first")
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            let item = Item(__Mutaswift: Flag(hit_0: false))
            _ = item.choose(true)
            XCTAssertTrue(item.choose(true))
        }
    }
    func testSecond() {
        record("second")
        XCTAssertFalse(second())
    }
}
'''
        for flag in ('--coverage', '--per-test'):
            runs = self.package.parent / flag
            runs.mkdir()
            self.test.write_text(tests.replace('RUNS', json.dumps(str(runs), ensure_ascii=False)))
            rows = self.cli(flag, '--enable', 'boolean')['results']
            self.assertEqual([r['outcome'] for r in rows], ['killed', 'uncovered', 'killed'])
            expected = ['0first', '0second', '2first', '2second']
            if flag == '--per-test' and sys.platform == 'darwin':
                expected = ['0first', '2second']
            self.assertEqual(sorted(p.name for p in runs.iterdir()), expected)

    def test_lost_trace_is_not_reported_as_uncovered(self):
        self.source.with_name('Log.swift').write_text(r'''
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {}
func exit(_ code: Int) {}
''')
        self.case('''
            if let path = ProcessInfo.processInfo.environment["MUTASWIFT_TRACE"] {
                let files = FileManager.default
                try! files.moveItem(atPath: path, toPath: path + ".away")
                _ = enabled()
                try! files.moveItem(atPath: path + ".away", toPath: path)
            }
            XCTAssertTrue(enabled())
        ''')
        self.cli('--coverage', code=3)

    def test_batch_recovery(self):
        self.source.write_text(
            'struct Value { static func + (a: Value, b: Value) -> Bool { true } }\n'
            'func enabled() -> Bool { Value() + Value() }')
        report = self.cli('--coverage', '--min-msi', '33', '--min-covered-msi', '33')
        self.assertEqual([(r['mutation']['kind'], r['outcome']) for r in report['results']],
                         [('boolean', 'killed'), ('arithmetic', 'invalid'), ('extended.operand.left', 'invalid')])
        self.assertEqual(report['summary']['msi'], 1 / 3)
        self.assertEqual(report['summary']['coveredCodeMsi'], 1 / 3)
        self.assertEqual(report['summary']['skippedCount'], 2)

    def test_corrupt_snapshot(self):
        snapshot = self.package / 'known.json'
        snapshot.write_bytes(b'broken')
        self.case('_ = enabled()')
        for args in [[], ['--update-baseline']]:
            with self.subTest(args=args):
                result = subprocess.run([binary, '--baseline', 'known.json', *args, self.package],
                                        capture_output=True, timeout=90)
                self.assertEqual(result.returncode, 3)
                self.assertEqual(snapshot.read_bytes(), b'broken')

    def test_utf8_ranges(self):
        values = ['1', '0', '2', '0x0', '0b1', '1_2', 'UInt64.max', '-1', '-2',
                  '1.0', '0.0', 'true', 'false', '""', '"x"', '"y"', '"🍋"', '"\\""',
                  '0x7fff_ffff_ffff_ffff', '18446744073709551615', 'Float.nan',
                  '[1,2,3]', '["k":1]', 'nil ?? 0']
        lines = [f'let café{i} = {value}\r\n' for i, value in enumerate(values)]
        data = ''.join(lines).encode()
        self.source.write_bytes(data)
        for args in [[], ['--exhaustive']]:
            plan = self.cli('--dry-run', *args)
            self.assertGreater(len(plan), len(values))
            self.assertEqual(len(plan), len({m['id'] for m in plan}))
            for m in plan:
                token = data[m['start']:m['end']].decode()
                self.assertNotEqual(token, m['replacement'])
                offset = len(''.join(lines[:m['line'] - 1]).encode()) + m['column'] - 1
                self.assertEqual(offset, m['start'])
                self.assertIn(token, lines[m['line'] - 1])

    def test_mixed_frameworks(self):
        self.case('XCTAssertTrue(true)')
        self.test.with_name('Modern.swift').write_text(
            'import   Testing\n@testable import Pricing\n@Test func check() { #expect(enabled()) }')
        self.assertEqual(self.cli('--coverage')['summary']['killedCount'], 1)


if __name__ == '__main__':
    unittest.main(verbosity=2)
