"""Compare discovery on Sources and time default coverage runs on Pricing."""
import argparse
import json
from pathlib import Path
import statistics
import subprocess
import time

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("before", type=Path)
parser.add_argument("after", type=Path)
parser.add_argument("--discovery-only", action="store_true")
args = parser.parse_args()
before, after = args.before.resolve(), args.after.resolve()


def discover(binary, *flags):
    edits = json.loads(subprocess.check_output([binary, "--dry-run", *flags, root], timeout=60))
    patches = {(e["path"], e["start"], e["end"], e["replacement"]) for e in edits}
    plan = {e["id"]: e for e in edits}
    if len(plan) != len(edits) or len(patches) != len(edits):
        raise ValueError("Duplicate edit")
    return plan


def check_catalogs():
    old = discover(before)
    new = discover(after)
    if old != discover(after, "--disable", "extended.*") or any(new.get(k) != v for k, v in old.items()):
        raise ValueError("An existing edit changed")
    for flags in [("--extended",), ("--exhaustive",), ("--extended", "--exhaustive")]:
        wide = discover(after, *flags)
        if any(wide.get(k) != v for k, v in new.items()):
            raise ValueError("A default edit changed", flags)
        print(*flags, len(wide))
    print("Sources", len(old), "previous edits preserved,", len(new) - len(old), "additional edits")


def measure():
    samples = {"before": [], "after": []}
    reference = {}
    for trial in range(5):
        order = [("before", before), ("after", after)]
        for name, binary in order[::(-1 if trial % 2 else 1)]:
            start = time.perf_counter()
            report = json.loads(subprocess.check_output(
                [binary, "--coverage", "--json", root / "Benchmarks/Fixture"], timeout=180))
            elapsed = time.perf_counter() - start
            if reference.setdefault(name, report) != report:
                raise ValueError("Unstable report", name)
            samples[name].append(elapsed)
            print(name, trial + 1, round(elapsed, 3), flush=True)
    old = reference["before"]["results"]
    new = reference["after"]["results"]
    added = [row for row in new if row not in old]
    if not added or any(row not in new for row in old) or any(row["outcome"] != "killed" for row in added):
        raise ValueError("Expected Pricing to preserve earlier outcomes and kill each additional mutant")
    for name, times in samples.items():
        print(name, statistics.median(times), reference[name]["summary"])


check_catalogs()
if not args.discovery_only:
    measure()
