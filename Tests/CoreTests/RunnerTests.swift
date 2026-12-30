import Foundation
import XCTest
@testable import Core

final class RunnerTests: XCTestCase {
    private let manager = FileManager.default

    private func directory() throws -> URL {
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    func testOnlyProductionSwiftInIsolatedCopy() throws {
        let root = try directory()
        let project = Project(root: root)
        for path in ["Sources/Sub", "Tests", ".build"] {
            try manager.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        for path in ["Sources/Sub/B.swift", "Sources/A.swift", "Tests/Test.swift",
                     "Sources/.hidden.swift", "Sources/A.txt", ".build/C.swift"] {
            try Data("let choice = a < b".utf8).write(to: root.appendingPathComponent(path))
        }
        try manager.createSymbolicLink(at: root.appendingPathComponent("Sources/link.swift"),
                                       withDestinationURL: root.appendingPathComponent("Tests/Test.swift"))
        let files = try project.swiftFiles(in: "Sources")
        XCTAssertEqual(files, ["Sources/A.swift","Sources/Sub/B.swift"])
        XCTAssertEqual(try project.selected(files, Options([])).map(\.path), files.flatMap { Array(repeating: $0, count: 4) })
        XCTAssertEqual(try project.selected(files, Options(["--exhaustive"])).count, 14)
        let scratch = try project.isolated { copy in
            XCTAssertNotEqual(copy.root, root)
            XCTAssertFalse(manager.fileExists(atPath: copy.root.appendingPathComponent(".build").path))
            XCTAssertEqual(try copy.swiftFiles(in: "Sources"), files)
            try Data().write(to: copy.local(files[0]))
            return copy.root
        }
        XCTAssertFalse(manager.fileExists(atPath: scratch.path))
        XCTAssertEqual(try project.read(files[0]), "let choice = a < b")
    }

    func testLinkedRootRejectedBeforeMutation() throws {
        let root = try directory()
        let other = try directory()
        let path = other.appendingPathComponent("File.swift")
        try Data("let a = true".utf8).write(to: path)
        try manager.createSymbolicLink(at: root.appendingPathComponent("Sources"), withDestinationURL: other)
        let project = Project(root: root)
        XCTAssertThrowsError(try project.paths(Options([])))
        XCTAssertThrowsError(try project.isolated { try $0.local("Sources/File.swift") })
        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), "let a = true")
    }

    private func suite(_ script: String, timeout: Double = 3) -> Suite {
        let command = Command(root: manager.temporaryDirectory, arguments: ["sh","-c",script])
        return Suite(commands: [command], timeout: timeout)
    }

    func testLauncherFailuresAndTimeouts() throws {
        XCTAssertThrowsError(try suite("echo Executed 1 test; kill -TERM $$").outcome(3))
        XCTAssertThrowsError(try suite("exit 127").outcome(3))
        XCTAssertThrowsError(try suite("echo Executed 0 tests").outcome(3))
        XCTAssertThrowsError(try suite("echo Executed 1 test; exit 1").baseline())
        XCTAssertThrowsError(try suite("echo Executed 0 tests").baseline())
        try suite("echo Test run with 2 tests passed").baseline()
        XCTAssertEqual(try suite("sleep 1", timeout: 0.02).outcome(3), .timeout)
    }

    func testWorkerOrderingAndCoverage() throws {
        let test = suite("echo Executed 1 test; test \"$MUTASWIFT_ID\" != 23")
        let project = Project(root: manager.temporaryDirectory)
        let runner = Runner(project: project, options: try Options(["--jobs", "2"]))
        let edits = try discover("let x = [true, false]", path: "a").enumerated()
            .map { Edit(id: $0.offset + 22, mutation: $0.element) }
        let results = try runner.evaluate(edits, test, covered: [22,23])
        XCTAssertEqual(results.map(\.mutation), edits.map(\.mutation))
        XCTAssertEqual(results.map(\.outcome), [.survived, .killed, .uncovered])
        XCTAssertEqual(try runner.run([]).count, 0)
    }

    func testSwiftTestWorkersSkipTheBuildAndItsLock() throws {
        let commands = try Project(root: directory()).testCommands()
        #if os(macOS)
        let system = ["--build-system", "native"]
        #else
        let system = [String]()
        #endif
        XCTAssertEqual(commands.map(\.arguments), [["swift", "test"] + system + ["--skip-build", "--ignore-lock"]])
    }

    func testOneJobRunsOneMutantAtATime() throws {
        let busy = try directory().appendingPathComponent("busy").path
        let test = suite("echo Executed 1 test; mkdir '\(busy)' || exit 1; sleep 0.2; rmdir '\(busy)'")
        let runner = Runner(project: Project(root: manager.temporaryDirectory), options: try Options(["--jobs", "1"]))
        let edits = try discover("let x = [true, false]", path: "a").enumerated()
            .map { Edit(id: $0.offset, mutation: $0.element) }
        XCTAssertEqual(try runner.evaluate(edits, test, covered: nil).map(\.outcome), [.survived, .survived, .survived])
    }

    func testSlowMutantLeavesTheRestToOtherWorkers() throws {
        let last = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: last) }
        let test = suite("""
            echo Executed 1 test
            if [ $MUTASWIFT_ID = 2 ]; then touch '\(last.path)'; fi
            while [ $MUTASWIFT_ID = 0 ] && [ ! -e '\(last.path)' ]; do sleep 0.01; done
            """, timeout: 5)
        let runner = Runner(project: Project(root: manager.temporaryDirectory), options: try Options(["--jobs", "2"]))
        let edits = try discover("let x = [true, false]", path: "a").enumerated()
            .map { Edit(id: $0.offset, mutation: $0.element) }
        XCTAssertEqual(try runner.evaluate(edits, test, covered: nil).map(\.outcome), [.survived, .survived, .survived])
    }
}

extension RunnerTests {
    func testXCTestSelectionRequiresCompleteUniqueTests() throws {
        let root = manager.temporaryDirectory
        let command = Command(root: root, arguments: ["xctest","Project.xctest"])
        let first = "Test Case '-[A.First testX]' started.\n"
        let second = "Test Case '-[B.Other testY]' started.\n"
        let header = first + second + "Executed 2 tests, with 0 failures"
        let plan = try XCTUnwrap(TestSelection(commands: [command], output: header))
        XCTAssertEqual(plan.names, ["A.First/testX","B.Other/testY"])
        XCTAssertEqual(plan.select(plan.names, timeout: 5).commands.first?.arguments,
                       ["xctest","-XCTest","A.First/testX,B.Other/testY","Project.xctest"])
        XCTAssertNil(TestSelection(commands: [command], output: first + first + "Executed 2 tests,"))
        XCTAssertNil(TestSelection(commands: [command], output: first + "Executed 2 tests,"))
        XCTAssertNil(TestSelection(commands: [command], output: "Executed 0 tests,"))
        XCTAssertNil(TestSelection(commands: [command,command], output: header))
        XCTAssertNil(TestSelection(commands: [Command(root: root, arguments: ["swift","test"])], output: header))
        XCTAssertTrue(try Options(["--per-test"]).coverage)
    }
}
