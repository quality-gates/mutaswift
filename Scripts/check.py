from collections import Counter
import json
from pathlib import Path
import sys

plan, report = (json.loads(Path(p).read_text()) for p in sys.argv[1:])
rows = report['results']
assert plan and plan == [row['mutation'] for row in rows]
assert len({m['id'] for m in plan}) == len(plan)
counts = Counter(row['outcome'] for row in rows)
assert not counts.keys() - {'killed', 'survived', 'invalid', 'timeout', 'uncovered'}
total = len(rows)
covered = total - counts['uncovered']
assert covered > 0
msi = counts['killed'] / total
covered_msi = counts['killed'] / covered
assert report['summary'] == dict(totalMutantsCount=total, killedCount=counts['killed'],
    escapedCount=counts['survived'], notCoveredCount=counts['uncovered'],
    skippedCount=counts['invalid'], timeOutCount=counts['timeout'],
    msi=msi, coveredCodeMsi=covered_msi)
print(total, dict(counts), f'MSI {msi:.2%}, covered MSI {covered_msi:.2%}')
assert msi >= .60 and covered_msi >= .80
