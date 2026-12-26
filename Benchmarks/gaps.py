"""Check the Swift examples in gaps.md against both discovery modes."""
import json
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parents[1]
CLI = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / ".build/release/mutaswift"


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
    source = folder / "Sources/Examples.swift"
    lines = [pair.function(i, pair.before) for i, pair in enumerate(pairs)]
    source.write_text("\n".join(lines) + "\n")
    offsets = {}
    pos = 0
    for i, line in enumerate(lines):
        offsets[i + 1] = pos
        pos += len(line.encode()) + 1
    edits = json.loads(subprocess.check_output([CLI, "--dry-run", *flags], cwd=folder))
    found = set()
    for edit in edits:
        i = edit["line"] - 1
        row = lines[i].encode()
        offset = offsets[i + 1]
        a, b = edit["start"] - offset, edit["end"] - offset
        if not 0 <= a < b <= len(row):
            raise ValueError(edit)
        changed = row[:a] + edit["replacement"].encode() + row[b:]
        if changed.decode() == pairs[i].function(i, pairs[i].after):
            found.add(i)
    if found != {0, 1}:
        raise ValueError("Unexpected matches or missing controls", [pairs[i] for i in found ^ {0, 1}])
    print(flags or "default", len(edits), "edits, both controls found, no exact matches in list")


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


with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    (root / "Sources").mkdir()
    (root / "Package.swift").touch()
    cases = [Case("return true", "return false"), Case("return 2 + 3", "return 2 - 3"), *examples()]
    if len(cases) != 180 or len(cases) != len(set(cases)):
        raise ValueError("Missing or duplicate examples")
    check_plan(root, cases, [])
    check_plan(root, cases, ["--exhaustive"])
    check_behavior(root, cases)
