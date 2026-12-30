import json
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
binary = root / '.build/release/mutaswift'

def run(*args, expected=0):
    result = subprocess.run([binary, '--coverage', '--json', *args, package],
                            stdout=subprocess.PIPE)
    assert result.returncode == expected, (args, result.returncode)
    return json.loads(result.stdout)

with tempfile.TemporaryDirectory() as tmp:
    package = Path(tmp) / 'Pricing'
    shutil.copytree(root / 'Benchmarks/Fixture', package, ignore=shutil.ignore_patterns('.build'))
    plan = run('--dry-run')
    assert len(plan) == len({m['id'] for m in plan}) == 43
    extended = run('--dry-run', '--extended')
    assert all(edit in extended for edit in plan)
    assert len({m['id'] for m in extended}) == len(extended)
    regular = run('--update-baseline', '--logger-gitlab', '--logger-summary-json')
    assert [r['mutation'] for r in regular['results']] == plan
    assert regular['summary']['killedCount'] == 41
    issues = json.loads((package / 'mutaswift-gitlab.json').read_text())
    assert len(issues) == 2
    assert json.loads((package / 'mutaswift-summary.json').read_text()) == regular['summary']
    assert run('--per-test', '--baseline', 'mutaswift-baseline.json') == regular
    assert run('--jobs', '1', '--batch-size', '1', '--limit', '6')['results'] == regular['results'][:6]
    replay = run('--run-mutant-id', issues[0]['fingerprint'], '--fail-on-escaped', expected=4)
    assert len(replay['results']) == 1 and replay['results'][0]['outcome'] == 'survived'
    wide = run('--exhaustive', '--min-msi', '100', expected=4)
    assert len(wide['results']) == 70 and wide['summary']['killedCount'] == 66
    assert wide['summary']['escapedCount'] == 4
    print('XCTest, replay, baseline, reporting, gates and exhaustive catalog passed', flush=True)
    tests, = (package / 'Tests').rglob('*.swift')
    tests.write_text('''import Testing
@testable import Pricing
@Test func boundary() { #expect(eligible(units: 3, member: true)) }
''')
    summary = run()['summary']
    assert min(summary[key] for key in ('killedCount', 'escapedCount', 'notCoveredCount')) > 0
    print('Swift Testing passed', summary)
    running = Path(tmp) / 'running'
    running.mkdir()
    tests.write_text(f'''import Foundation
import Testing
@testable import Pricing
@Test func boundary() throws {{
    #expect(eligible(units: 3, member: true))
    guard let id = ProcessInfo.processInfo.environment["MUTASWIFT_ID"] else {{ return }}
    let folder = "{running}/", files = FileManager.default
    try Data().write(to: URL(fileURLWithPath: folder + id))
    for _ in 0..<40 where try files.contentsOfDirectory(atPath: folder).count < 2 {{
        Thread.sleep(forTimeInterval: 0.05)
    }}
    if try files.contentsOfDirectory(atPath: folder).count > 1 {{
        try Data().write(to: URL(fileURLWithPath: "{tmp}/overlapped"))
    }}
    try files.removeItem(atPath: folder + id)
}}
''')
    alone = run('--jobs', '1', '--limit', '4')['results']
    assert not (Path(tmp) / 'overlapped').exists() and not any(running.iterdir())
    assert 'timeout' not in [r['outcome'] for r in alone]
    assert run('--jobs', '2', '--limit', '4')['results'] == alone
    assert (Path(tmp) / 'overlapped').exists(), 'Swift Testing workers ran one at a time'
    print('Swift Testing workers overlap', flush=True)
