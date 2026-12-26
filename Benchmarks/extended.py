"""Compare two release binaries on identical extended Pricing edits."""
import json
from pathlib import Path
import statistics
import subprocess
import sys
import time

fixture = Path(__file__).resolve().parent / "Fixture"
before, after = sys.argv[1:]
args = ["--extended", "--enable", "extended.*", "--json", fixture]
expected = json.loads(subprocess.check_output([before, "--dry-run", *args]))
if len(expected) != 20:
    raise ValueError("Expected 20 Pricing edits")
samples = {"before": [], "after": []}
reference = None
for trial in range(5):
    for side, exe in [("before", before), ("after", after)]:
        start = time.perf_counter()
        report = json.loads(subprocess.check_output([exe, *args], timeout=180))
        elapsed = time.perf_counter() - start
        if [row["mutation"] for row in report["results"]] != expected:
            raise ValueError("Plan changed")
        if report["summary"]["timeOutCount"] or report["summary"]["killedCount"] == 0:
            raise ValueError(report["summary"])
        if reference is None:
            reference = report
        if report != reference:
            raise ValueError("Different outcomes", report["summary"], reference["summary"])
        samples[side].append(elapsed)
        print(side, trial + 1, round(elapsed, 3), report["summary"], flush=True)
for side, times in samples.items():
    print(side, min(times), statistics.median(times), max(times))
