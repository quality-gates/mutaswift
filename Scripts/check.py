from collections import Counter
import json
from pathlib import Path
import argparse

parser = argparse.ArgumentParser()
parser.add_argument('plan', type=Path)
parser.add_argument('report', type=Path)
parser.add_argument('--allow-empty', action='store_true')
args = parser.parse_args()
plan = json.loads(args.plan.read_text())
try:
    report = json.loads(args.report.read_text())
    rows = report['results']
    counts = Counter(row['outcome'] for row in rows)
except (OSError, ValueError, KeyError, TypeError) as error:
    raise SystemExit(f'Selected {len(plan)} | mutation results unavailable: {error}')

total = len(rows)
covered = total - counts['uncovered']
msi = counts['killed'] / max(1, total)
covered_msi = counts['killed'] / max(1, covered)
print(f"Selected {len(plan)} | killed {counts['killed']} | survived {counts['survived']} | "
      f"MSI {msi:.2%} | covered MSI {covered_msi:.2%}", flush=True)
for row in rows:
    if row['outcome'] == 'survived':
        edit = row['mutation']
        print(f"Survived {edit['path']}:{edit['line']} {edit['kind']}", flush=True)

assert plan == [row['mutation'] for row in rows]
assert len({m['id'] for m in plan}) == len(plan)
assert not counts.keys() - {'killed', 'survived', 'invalid', 'timeout', 'uncovered'}
assert covered > 0 or (args.allow_empty and total == 0)
assert report['summary'] == dict(totalMutantsCount=total, killedCount=counts['killed'],
    escapedCount=counts['survived'], notCoveredCount=counts['uncovered'],
    skippedCount=counts['invalid'], timeOutCount=counts['timeout'],
    msi=msi, coveredCodeMsi=covered_msi)
if total:
    assert msi >= .60 and covered_msi >= .80
