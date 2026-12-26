"""Compare instrumented outcomes with separate SwiftPM builds of actual source edits."""
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

if not __debug__:
    raise SystemExit('This check requires Python assertions. Run without -O.')

root = Path(__file__).resolve().parents[1]
binary = root / '.build/release/mutaswift'
fixture = root / 'Benchmarks/Fixture'
build = ['swift', 'build', '--build-system', 'native', '--build-tests', '--disable-index-store']

with tempfile.TemporaryDirectory() as tmp:
    package = Path(tmp) / 'Pricing'
    shutil.copytree(fixture, package, ignore=shutil.ignore_patterns('.build'))
    report = json.loads(subprocess.check_output(
        [binary, '--coverage', '--exhaustive', '--extended', '--json', package]))
    plan = json.loads(subprocess.check_output([binary, '--dry-run', '--exhaustive', '--extended', fixture]))
    assert len(plan) == len({m['id'] for m in plan}) == 80
    assert [r['mutation'] for r in report['results']] == plan
    source = package / 'Sources/Pricing/Pricing.swift'
    original = source.read_bytes()
    assert original == (fixture / source.relative_to(package)).read_bytes()

    def run_case():
        result = subprocess.run(build, cwd=package, capture_output=True, timeout=90)
        if result.returncode:
            return 'invalid'
        bundle, = (package / '.build/debug').glob('*.xctest')
        result = subprocess.run(['xcrun', 'xctest', bundle], cwd=package,
                                stderr=subprocess.STDOUT, stdout=subprocess.PIPE, timeout=20)
        assert b'Executed 4 tests' in result.stdout, result.returncode
        return 'survived' if result.returncode == 0 else 'killed'

    assert run_case() == 'survived'
    errors = []
    for row in report['results']:
        m = row['mutation']
        assert package / m['path'] == source
        start, end = m['start'], m['end']
        edited = original[:start] + m['replacement'].encode() + original[end:]
        assert edited != original
        source.write_bytes(edited)
        actual = run_case()
        if actual != row['outcome']:
            errors.append((m['line'], m['kind'], m['replacement'], actual, row['outcome']))
            print(errors[-1], flush=True)
    assert not errors, errors
    print(f'{len(plan)}/{len(plan)} CLI outcomes match individual SwiftPM builds')
