"""Compare 16 additional Swift edits on macOS. Requires Swift 6 and Combine."""
import argparse
import json
import subprocess
import tempfile
from pathlib import Path
from typing import NamedTuple


class Probe(NamedTuple):
    area: str
    sample: str
    replacement: str
    original: int
    changed: int

    def function(self, index, mutate=False):
        prefix, mark = self.sample.split("«")
        old, suffix = mark.split("»")
        body = prefix + (self.replacement if mutate else old) + suffix
        mode = "async " if "await " in body else ""
        return f"func f{index}() {mode}-> Int {{\n{body}\n}}\n"


PROBES = [
    Probe("Numbers", "return Int(2.5.rounded(«.toNearestOrEven»))", ".toNearestOrAwayFromZero", 2, 3),
    Probe("Operators", "return «2 + 3» * 4", "(2 + 3)", 14, 20),
    Probe("Branches", "switch Optional(3) { case .some(«2»): return 8; default: return 9 }", "_", 9, 8),
    Probe("Iteration", "var n = 0; outer: for _ in 1...3 { for _ in 1...2 { n += 1; break« outer» } }; return n",
          "", 1, 3),
    Probe("Flow and effects", "var n = 1; do { «defer { n *= 2 }; defer { n += 3 }»; n += 1 }; return n",
          "defer { n += 3 }; defer { n *= 2 }", 10, 7),
    Probe("Error propagation", "enum Issue: Error { case early, late }; func check() throws(Issue) { throw «.early» }; "
          "do { try check(); return 0 } catch { return error == .early ? 1 : 2 }", ".late", 1, 2),
    Probe("Types", "let x: Int?? = «.some(nil)»; return x == nil ? 0 : 1", "nil", 1, 0),
    Probe("Value and reference semantics", "final class Log { var n = 0; func record() { n += 1 } }; "
          "final class Item { let log: Log; init(_ log: Log) { self.log = log }; deinit { «log.record()» } }; "
          "let log = Log(); var item: Item? = Item(log); withExtendedLifetime(item) {}; item = nil; return log.n",
          "()", 1, 0),
    Probe("Properties", "struct Box { var x = 1 { didSet { seen = «oldValue» } }; var seen = 0 }; "
          "var box = Box(); box.x = 4; return box.seen", "x", 1, 4),
    Probe("Sequences", "return zip([2,3],[4,8]«.dropFirst()»).reduce(0) { $0 + $1.0 * $1.1 }", "", 16, 32),
    Probe("Strings and patterns", 'return "ba".range(of: "«^»a", options: .regularExpression) == nil ? 0 : 1',
          "", 0, 1),
    Probe("Serialization", "return Int(UInt16(1).«littleEndian»)", "bigEndian", 1, 256),
    Probe("Foundation", "var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!; "
          "return cal.component(«.month», from: Date(timeIntervalSince1970: 0))", ".year", 1, 1970),
    Probe("Concurrency", "return await Local.$n.withValue(7) { await «Task» { Local.n }.value }",
          "Task.detached", 7, 1),
    Probe("UI and reactive code", "var n = 0; let subscription = [1,2,3].publisher.sink { n += $0 }; "
          "«[4].publisher.subscribe(Subscribers.Sink(receiveCompletion: { _ in }, receiveValue: { n += $0 }))»; "
          "return withExtendedLifetime(subscription) { n }", "()", 10, 6),
    Probe("Build and declarations", "#if os(«macOS»)\nreturn 1\n#else\nreturn 0\n#endif", "Linux", 1, 0),
]
CONTROL = Probe("Control", "return «true» ? 1 : 0", "false", 1, 0)
HEADER = "import Foundation\nimport Combine\nenum Local { @TaskLocal static var n: Int = 1 }\n"


def source(mutant=None):
    return (HEADER + "".join(p.function(i, i == mutant) for i, p in enumerate([*PROBES, CONTROL]))).encode()


def discover(directory, cli):
    folder = directory / "Sources/Examples"
    folder.mkdir(parents=True)
    (directory / "Package.swift").write_text(
        '// swift-tools-version: 6.0\nimport PackageDescription\n'
        'let package = Package(name: "Examples", platforms: [.macOS(.v14)], targets: [.target(name: "Examples")])\n')
    baseline = source()
    (folder / "Examples.swift").write_bytes(baseline)
    edits = json.loads(subprocess.check_output(
        [cli, "--dry-run", "--extended", "--exhaustive"], cwd=directory, timeout=30))
    targets = {source(i): p.area for i, p in enumerate([*PROBES, CONTROL])}
    found = {}
    for edit in edits:
        a, b = edit["start"], edit["end"]
        if not 0 <= a <= b <= len(baseline):
            raise ValueError(edit)
        changed = baseline[:a] + edit["replacement"].encode() + baseline[b:]
        if changed in targets:
            found[targets[changed]] = edit["kind"]
    if CONTROL.area not in found:
        raise ValueError("Boolean control missing")
    return found


def verify(directory):
    program = [HEADER]
    expected = []
    for i, probe in enumerate(PROBES):
        if probe.original == probe.changed:
            raise ValueError(probe)
        for j, value in enumerate([probe.original, probe.changed]):
            index = i * 2 + j
            program.append(probe.function(index, bool(j)))
            wait = "await " if "await " in probe.sample else ""
            program.append(f"print({wait}f{index}())")
            expected.append(value)
    (directory / "main.swift").write_text("\n".join(program))
    subprocess.run(["swiftc", "-swift-version", "6", "main.swift", "-o", "probe"],
                   cwd=directory, check=True, timeout=90)
    for _ in range(5):
        observed = subprocess.check_output(["./probe"], cwd=directory, timeout=10)
        if list(map(int, observed.splitlines())) != expected:
            raise ValueError(observed, expected)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path, nargs="?", default=Path(__file__).resolve().parents[1] / ".build/release/mutaswift")
    if len({p.area for p in PROBES}) != 16:
        raise ValueError("Expected 16 distinct areas")
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        matches = discover(root, parser.parse_args().cli.resolve())
        verify(root)
        for probe in PROBES:
            print(f"| {probe.area} | {probe.original} → {probe.changed} | {matches.get(probe.area, 'Missing')} |")
