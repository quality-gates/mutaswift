"""Check the Swift examples in gaps.md against all catalogs, optionally running SwiftPM tests."""
import argparse
import json
import subprocess
import tempfile
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("cli", type=Path, nargs="?", default=ROOT / ".build/release/mutaswift")
parser.add_argument("--execute", action="store_true")
args = parser.parse_args()
CLI = args.cli.resolve()


class Case(NamedTuple):
    before: str
    after: str
    asynchronous: bool = False

    def function(self, index, body):
        mode = "async " if self.asynchronous else ""
        return f"func f{index}() {mode}-> Any {{ {body} }}"


def examples():
    asynchronous = False
    for line in Path(__file__).with_name("gaps.md").read_text().splitlines():
        if line.startswith("## "):
            asynchronous = line == "## Concurrency"
        if line.startswith("- `"):
            before, after = line.split("`")[1::2]
            prefix, marked = before.split("«")
            old, suffix = marked.split("»")
            replacement = "" if after == "∅" else after
            yield Case(prefix + old + suffix, prefix + replacement + suffix, asynchronous)


def check_plan(folder, pairs, flags):
    source = folder / "Sources/Pricing/Examples.swift"
    lines = [pair.function(i, pair.before) for i, pair in enumerate(pairs)]
    source.write_text("\n".join(lines) + "\nimport Foundation\n")
    offsets = {}
    pos = 0
    for i, line in enumerate(lines):
        offsets[i + 1] = pos
        pos += len(line.encode()) + 1
    edits = json.loads(subprocess.check_output([CLI, "--dry-run", *flags], cwd=folder))
    found = {}
    for edit in edits:
        i = edit["line"] - 1
        row = lines[i].encode()
        offset = offsets[i + 1]
        a, b = edit["start"] - offset, edit["end"] - offset
        if not 0 <= a < b <= len(row):
            raise ValueError(edit)
        changed = row[:a] + edit["replacement"].encode() + row[b:]
        if changed.decode() == pairs[i].function(i, pairs[i].after):
            found[i] = edit["id"]
    documented = [line for line in Path(__file__).with_name("gaps.md").read_text().splitlines()
                  if line.startswith("- `")]
    expected = {0, 1} | {i for i, line in enumerate(documented, 2) if line.endswith(" **Default**")}
    if "--extended" in flags:
        expected = set(range(len(pairs)))
    if unexpected := found.keys() - expected:
        raise ValueError("Missing default labels", [pairs[i] for i in unexpected])
    if missing := expected - found.keys():
        raise ValueError("Missing edits", [pairs[i] for i in missing])
    print(flags or "default", len(edits), "edits, both controls found,", len(found) - 2, "matches", flush=True)
    return [found[i] for i in sorted(found) if i >= 2]


def check_behavior(folder, pairs):
    program = ["import Foundation"]
    for i, pair in enumerate(pairs):
        for j, body in enumerate((pair.before, pair.after)):
            number = i * 2 + j
            wait = "await " if pair.asynchronous else ""
            program.extend([pair.function(number, body), f"print(String(reflecting: {wait}f{number}()))"])
    path = folder / "main.swift"
    path.write_text("\n".join(program))
    subprocess.run(["swiftc", "-suppress-warnings", "-swift-version", "6", "main.swift", "-o", "probe"], cwd=folder, check=True)
    values = subprocess.check_output(["./probe"], cwd=folder, text=True, timeout=10).splitlines()
    for _ in range(4):
        repeat = subprocess.check_output(["./probe"], cwd=folder, text=True, timeout=10).splitlines()
        if repeat != values:
            raise ValueError("Unstable output")
    if len(values) != 2 * len(pairs):
        raise ValueError("Expected one output line per function")
    for i, pair in enumerate(pairs):
        if values[2 * i] == values[2 * i + 1]:
            raise ValueError("Same result", pair)
    print(len(pairs) - 2, "examples plus two controls compiled and changed output")


    return values[::2]


def execute(folder, pairs, ids, expected, primary):
    tests = folder / "Tests/PricingTests"
    tests.mkdir(parents=True)
    source = folder / "Sources/Pricing/Examples.swift"
    swift = ["import XCTest", "@testable import Pricing", "final class Checks: XCTestCase {"]
    with source.open("a") as output:
        for i, case in enumerate(pairs):
            mode = "async " if case.asynchronous else ""
            wait = "await " if case.asynchronous else ""
            print(f"func value{i}() {mode}-> String {{ String(reflecting: {wait}f{i}()) }}", file=output)
            literal = json.dumps(expected[i], ensure_ascii=False)
            swift.append(f"func test{i}() {mode}{{ let s = {wait}value{i}(); XCTAssertEqual(s, {literal}) }}")
    (tests / "Checks.swift").write_text("\n".join(swift + ["}"]))
    replay_edits(folder, source, primary, [])
    extra = set(ids) - set(primary)
    replay_edits(folder, source, [mid for mid in ids if mid in extra], ["--extended"])


def replay_edits(folder, source, ids, flags):
    original = source.read_bytes()
    replay = [word for mid in ids for word in ("--run-mutant-id", mid)]
    result = json.loads(subprocess.check_output(
        [CLI, *flags, "--json", *replay], cwd=folder, timeout=1800))
    outcomes = {r["mutation"]["id"]: r["outcome"] for r in result["results"]}
    if len(result["results"]) != len(set(ids)) or source.read_bytes() != original or outcomes != dict.fromkeys(ids, "killed"):
        raise ValueError("Replay mismatch", [(i, outcomes.get(mid)) for i, mid in enumerate(ids, 1)
                                             if outcomes.get(mid) != "killed"])
    print(flags or "default", len(ids), "edits killed by SwiftPM tests", flush=True)


with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    (root / "Sources/Pricing").mkdir(parents=True)
    manifest = (ROOT / "Benchmarks/Fixture/Package.swift").read_text()
    (root / "Package.swift").write_text(manifest.replace("targets: [", "platforms: [.macOS(.v14)], targets: ["))
    cases = [Case("return true", "return false"), Case("return 2 + 3", "return 2 - 3"), *examples()]
    if len(cases) != 180 or len(cases) != len(set(cases)):
        raise ValueError("Missing or duplicate examples")
    primary = check_plan(root, cases, [])
    exhaustive = check_plan(root, cases, ["--exhaustive"])
    selected = check_plan(root, cases, ["--extended"])
    combined = check_plan(root, cases, ["--extended", "--exhaustive"])
    if len(primary) < 78 or primary != exhaustive or not set(primary) <= set(selected) or selected != combined:
        raise ValueError("Catalog flags changed shared mutation IDs")
    results = check_behavior(root, cases)
    if args.execute:
        execute(root, cases, selected, results, primary)
