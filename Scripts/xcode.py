import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


def fixture(root: Path):
    root.mkdir(parents=True, exist_ok=True)
    (root / "App").mkdir()
    (root / "DemoTests").mkdir()
    (root / "App/DemoApp.swift").write_text("""import SwiftUI

@main
struct DemoApp: App {
    var body: some Scene { WindowGroup { Text("Demo") } }
}
""")
    (root / "App/Flags.swift").write_text("""func enabled() -> Bool { return true }
func visible() -> Bool { return false }
func unused() -> Bool { return true }
""")
    (root / "DemoTests/FlagsTests.swift").write_text("""import XCTest
@testable import Demo

final class FlagsTests: XCTestCase {
    func testFlags() {
        XCTAssertEqual(enabled(), true)
        XCTAssertNotNil(visible() as Bool?)
    }
}
""")
    (root / "project.yml").write_text("""name: Demo
options:
  bundleIdPrefix: org.qualitygates.mutaswift.fixture
  deploymentTarget:
    iOS: "17.0"
settings:
  GENERATE_INFOPLIST_FILE: YES
  SWIFT_VERSION: "5.0"
targets:
  Demo:
    type: application
    platform: iOS
    sources: [App]
    settings:
      INFOPLIST_KEY_UILaunchScreen_Generation: YES
      INFOPLIST_KEY_UIApplicationSceneManifest_Generation: YES
    scheme:
      testTargets: [DemoTests]
  DemoTests:
    type: bundle.unit-test
    platform: iOS
    sources: [DemoTests]
    dependencies:
      - target: Demo
""")
    subprocess.run(["xcodegen", "generate"], cwd=root, check=True, timeout=30)
    workspace = root / "Demo.xcworkspace"
    workspace.mkdir()
    (workspace / "contents.xcworkspacedata").write_text("""<?xml version="1.0" encoding="UTF-8"?>
<Workspace version="1.0">
  <FileRef location="group:Demo.xcodeproj"/>
</Workspace>
""")


BINARY = Path(__file__).resolve().parents[1] / ".build/release/mutaswift"
DESTINATION = os.environ.get("DESTINATION", "platform=iOS Simulator,name=iPhone 17")
PROJECT = ("--project", "Demo.xcodeproj")
WORKSPACE = ("--workspace", "Demo.xcworkspace")


class XcodeAcceptance(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name) / "Sample app"
        fixture(self.root)
        self.tests = self.root / "DemoTests/FlagsTests.swift"

    def snapshot(self):
        return {p.relative_to(self.root): p.read_bytes() if p.is_file() else None
                for p in self.root.rglob("*")}

    def cli(self, *args, code=0, kind="boolean"):
        before = self.snapshot()
        result = subprocess.run([BINARY, "--json", "--coverage", "--scheme", "Demo",
                                 "--destination", DESTINATION, "--enable", kind,
                                 *args, self.root],
                                capture_output=True, timeout=600)
        self.assertEqual(before, self.snapshot())
        self.assertEqual(result.returncode, code, (args, result.stderr.decode(errors="replace")[-2000:]))
        if code == 3:
            self.assertIn(b"mutaswift:", result.stderr)
            self.assertEqual(result.stdout, b"")
            return
        return json.loads(result.stdout)

    def test_project_and_workspace(self):
        plan = self.cli(*PROJECT, "--dry-run")
        self.assertEqual(self.cli(*WORKSPACE, "--dry-run"), plan)
        self.assertEqual([(m["path"], m["line"], m["replacement"]) for m in plan], [
            ("App/Flags.swift", 1, "false"), ("App/Flags.swift", 2, "true"),
            ("App/Flags.swift", 3, "false")])
        (self.root / "App/OutsideTarget.swift").write_text("let unavailable = true")
        self.assertEqual(self.cli(*PROJECT, "--dry-run")[-1]["path"], "App/OutsideTarget.swift")
        report = self.cli("--project", "./Demo.xcodeproj/", "--fail-on-escaped", code=4)
        self.assertEqual([row["mutation"] for row in report["results"]], plan)
        self.assertEqual([row["outcome"] for row in report["results"]],
                         ["killed", "survived", "uncovered"])
        self.assertAlmostEqual(report["summary"]["msi"], 1 / 3)
        self.assertAlmostEqual(report["summary"]["coveredCodeMsi"], 1 / 2)

        self.tests.write_text(self.tests.read_text().replace(
            "XCTAssertNotNil(visible() as Bool?)", "XCTAssertFalse(visible())"))
        replay = self.cli(*WORKSPACE, "--run-mutant-id", plan[1]["id"], "--fail-on-escaped")
        self.assertEqual(replay["results"], [{"mutation": plan[1], "outcome": "killed"}])

    def test_compiler_rejection(self):
        flags = self.root / "App/Flags.swift"
        flags.write_text(flags.read_text() + "func limit() -> UInt8 { 255 }")
        self.tests.write_text(self.tests.read_text().replace(
            "XCTAssertEqual(enabled(), true)", "XCTAssertEqual(limit(), 255)"))
        report = self.cli(*PROJECT, "--configuration", "Debug", "--source-root", "App",
                          kind="integer.increment")
        row, = report["results"]
        self.assertEqual(row["mutation"]["replacement"], "256")
        self.assertEqual(row["outcome"], "invalid")

    def test_invalid_selection(self):
        for args in [(*PROJECT, *WORKSPACE), ("--project", "Missing.xcodeproj"),
                     ("--workspace", "Missing.xcworkspace"), (*PROJECT, "--run-mutant-id", "unknown")]:
            with self.subTest(args=args):
                self.cli("--dry-run", *args, code=3)

    def test_failing_baseline(self):
        self.tests.write_text(self.tests.read_text().replace("enabled(), true", "enabled(), false"))
        self.cli(*PROJECT, "--limit", "1", code=3)


class MacFramework(unittest.TestCase):
    def test_swift_testing_without_line_filter(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Features").mkdir()
            (root / "Checks").mkdir()
            (root / "Features/Library.swift").write_text("public func allowed() -> Bool { true }")
            (root / "Checks/Check.swift").write_text("""import Testing
import Library
@Test func access() { #expect(allowed() == true) }
""")
            (root / "project.yml").write_text("""name: Library
options:
  bundleIdPrefix: org.qualitygates.mutaswift.fixture
settings:
  GENERATE_INFOPLIST_FILE: YES
  SWIFT_VERSION: "6.0"
  MACOSX_DEPLOYMENT_TARGET: "15.0"
targets:
  Library:
    type: framework
    platform: macOS
    sources: [Features]
    scheme:
      testTargets: [Checks]
  Checks:
    type: bundle.unit-test
    platform: macOS
    sources: [Checks]
    dependencies:
      - target: Library
""")
            subprocess.run(["xcodegen", "generate"], cwd=root, check=True, timeout=30)
            output = subprocess.check_output(
                [BINARY, "--project", "./Library.xcodeproj/", "--scheme", "Library",
                 "--destination", "platform=macOS", "--enable", "boolean", "--json", root],
                timeout=600)
            row, = json.loads(output)["results"]
            self.assertEqual(row["mutation"]["path"], "Features/Library.swift")
            self.assertEqual(row["outcome"], "killed")


if __name__ == "__main__":
    unittest.main(verbosity=2)
