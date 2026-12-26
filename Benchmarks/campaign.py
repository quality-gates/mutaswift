"""Time three installed release binaries on separate clean copies of Pricing."""
from collections import Counter
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parent
commands = {
    'mutaswift': ['--coverage', '--jobs', '4', '--json'],
    'mutaswift-wide': ['--exhaustive', '--coverage', '--jobs', '4', '--json'],
    'swift-mutation-testing': ['run', '--testing-framework', 'xctest', '--operator-tier',
                               'experimental', '--no-cache', '--no-warm-sandbox',
                               '--concurrency', '4', '--timing', '--output', 'result.json'],
    'muter': ['run', '--skip-coverage', '--skip-update-check', '--format', 'json',
              '--output', '../result.json']
}

def outcomes(tool, report):
    if tool.startswith('mutaswift'):
        return Counter(row['outcome'] for row in report['results'])
    if tool == 'swift-mutation-testing':
        return Counter(row['status'].lower() for file in report['files'].values()
                       for row in file['mutants'])
    return Counter('killed' if row['testSuiteOutcome'] == 'failed' else row['testSuiteOutcome']
                   for file in report['fileReports'] for row in file['appliedOperators'])

def run(tool, folder):
    project = folder / 'Fixture'
    project.mkdir()
    for item in ('Sources', 'Tests'):
        shutil.copytree(root / 'Fixture' / item, project / item)
    shutil.copyfile(root / 'Fixture/Package.swift', project / 'Package.swift')
    env = dict(os.environ, TMPDIR=str(folder))
    binary = str(root / 'tools' / tool.removesuffix('-wide'))
    if tool == 'muter':
        subprocess.run([binary, 'init'], cwd=project, env=env, check=True)
    start = time.perf_counter()
    proc = subprocess.run([binary] + commands[tool], cwd=project, env=env,
                          capture_output=True, text=True)
    elapsed = time.perf_counter() - start
    if proc.returncode:
        raise RuntimeError(proc.stdout[-1000:] + proc.stderr[-1000:])
    if tool.startswith('mutaswift'):
        report = json.loads(proc.stdout)
    else:
        source = folder if tool == 'muter' else project
        report = json.loads((source / 'result.json').read_text())
    counts = outcomes(tool, report)
    if not counts or set(counts) - {'killed', 'survived'}:
        raise RuntimeError(counts)
    print(tool, round(elapsed, 3), dict(counts), flush=True)
    return elapsed, counts

if __name__ == '__main__':
    times = {tool: [] for tool in commands}
    expected = {}
    for ordinal in range(5):
        for name in commands:
            with tempfile.TemporaryDirectory(dir=root) as tmp:
                seconds, counts = run(name, Path(tmp))
                if expected.setdefault(name, counts) != counts:
                    raise RuntimeError('Inconsistent outcomes')
                times[name].append(seconds)
    for name, samples in times.items():
        print(name, 'median', statistics.median(samples), 'range', min(samples), max(samples))
