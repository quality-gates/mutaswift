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
report = json.loads(args.report.read_text())
rows = report['results']
assert plan == [row['mutation'] for row in rows]
assert len({m['id'] for m in plan}) == len(plan)
counts = Counter(row['outcome'] for row in rows)
assert not counts.keys() - {'killed', 'survived', 'invalid', 'timeout', 'uncovered'}
total = len(rows)
covered = total - counts['uncovered']
assert covered > 0 or (args.allow_empty and total == 0)
msi = counts['killed'] / max(1, total)
covered_msi = counts['killed'] / max(1, covered)
assert report['summary'] == dict(totalMutantsCount=total, killedCount=counts['killed'],
    escapedCount=counts['survived'], notCoveredCount=counts['uncovered'],
    skippedCount=counts['invalid'], timeOutCount=counts['timeout'],
    msi=msi, coveredCodeMsi=covered_msi)
print(total, dict(counts), f'MSI {msi:.2%}, covered MSI {covered_msi:.2%}')
if total:
    assert msi >= .60 and covered_msi >= .80
