import json, statistics, subprocess, sys, time
from pathlib import Path

binary = Path(sys.argv[1]).resolve()
fixture = Path(__file__).parent / 'Fixture'
samples = {a: [] for a in sys.argv[2:]}
reference = None
for trial in range(5):
    for mode, times in samples.items():
        start = time.monotonic()
        result = subprocess.run([binary, '--coverage', '--json', *mode.split(), fixture],
                                stdout=subprocess.PIPE, check=True)
        elapsed = time.monotonic() - start
        report = json.loads(result.stdout)
        statuses = [row['outcome'] for row in report['results']]
        assert set(statuses) <= {'killed', 'survived'} and 'killed' in statuses
        if reference is None:
            reference = report
        assert reference == report
        times.append(elapsed)
        print(mode, trial, round(elapsed, 3), len(statuses), statuses.count('killed'), flush=True)
for mode, times in samples.items():
    print(mode, min(times), statistics.median(times), max(times))
