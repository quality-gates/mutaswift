import Foundation
import XCTest
@testable import Core

final class XcodeRunnerTests: XCTestCase {
    private let passed = #"{"passedTests":2,"failedTests":0,"result":"Passed"}"#
    private let failed = #"{"passedTests":1,"failedTests":1,"result":"Failed"}"#
    private let original = "let π = true\nlet b = false\nlet c = true\n"
    private let file = "Feature Flags.swift"

    private func project() throws -> Project {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        try Data(original.utf8).write(to: root.appendingPathComponent(file))
        return Project(root: root)
    }

    private func runner(_ project: Project, _ execute: @escaping ([String], Double) throws -> Execution) throws -> XcodeRunner {
        let options = try Options(["--project", "Demo.xcodeproj", "--scheme", "Demo",
                                   "--destination", "platform=iOS Simulator,name=iPhone 17"])
        return XcodeRunner(project: project, plan: try XCTUnwrap(options.xcode), timeout: 47, execute: execute)
    }

    private func success(_ output: String) -> Execution {
        Execution(status: 0, output: output, signaled: false)
    }

    private func bundle(_ args: [String], in project: Project) throws -> String {
        let index = try XCTUnwrap(args.firstIndex(of: "-resultBundlePath"))
        let path = try XCTUnwrap(args.dropFirst(index + 1).first)
        let url = URL(fileURLWithPath: path)
        XCTAssertEqual(url.pathExtension, "xcresult")
        let local = project.root.appendingPathComponent(url.lastPathComponent)
        XCTAssertEqual(local.path, path)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: false)
        return path
    }

    private func assertClean(_ project: Project) throws {
        XCTAssertEqual(try project.read(file), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: project.root.path), [file])
    }

    func testConsistentResultsRequireExecutedTests() throws {
        for (status, result, passed, failed) in [
            (0, "Passed", 0, 0), (0, "Passed", 1, 1), (0, "Failed", 1, 0),
            (65, "Passed", 1, 0), (65, "Failed", 1, 0), (65, "Incomplete", 0, 1),
            (1, "Failed", 0, 1), (1, "Passed", 1, 0)
        ] {
            let summary = XcodeSummary(passedTests: passed, failedTests: failed, result: result)
            XCTAssertThrowsError(try summary.outcome(Int32(status)))
        }
        XCTAssertFalse(XcodeBuild(errors: [.init(issueType: "Signing Error")]).rejectedSource)
        XCTAssertTrue(XcodeBuild(errors: [.init(issueType: "Swift Compiler Error")]).rejectedSource)
    }

    func testBaselineIncludesOnlyProductionFilesAndSkipsExplicitZeroes() throws {
        let project = try project()
        let dir = project.root.path
        let report = """
        {"targets":[
          {"name":"Demo.app","files":[{"path":"\(dir)/\(file)"},{"path":"\(dir)/App.m"},
            {"path":"\(dir)-other/File.swift"},{"path":"\(dir)/Sub/Other.swift"}]},
          {"name":"DemoTests.xctest","files":[{"path":"\(dir)/Test.swift"}]}]}
        """
        let archive = """
        {"\(dir)/\(file)":[{"line":1,"executionCount":2},{"line":2,"executionCount":0},{"line":3}]}
        """
        let edits = try discover(original, path: file)
        for tracing in [true, false] {
            var source = [String]()
            var path = ""
            let run = try runner(project) { args, seconds in
                if args.first == "xcodebuild" {
                    XCTAssertEqual(seconds, 47)
                    source.append(try project.read(self.file))
                    path = try self.bundle(args, in: project)
                    return self.success("")
                }
                XCTAssertEqual(args.last, path)
                XCTAssertTrue(FileManager.default.fileExists(atPath: path))
                switch Array(args.dropLast()) {
                case ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path"]:
                    return self.success(self.passed)
                case ["xcrun", "xccov", "view", "--report", "--json"]:
                    return self.success(report)
                case ["xcrun", "xccov", "view", "--archive", "--json"]:
                    XCTAssertTrue(tracing)
                    return self.success(archive)
                default: throw Failure("Unexpected command \(args)")
                }
            }
            let coverage = try run.baseline(coverage: tracing)
            XCTAssertEqual(coverage.sources, [file, "Sub/Other.swift"])
            XCTAssertEqual(edits.map(coverage.skips), [false, tracing, false])
            try assertClean(project)
            if tracing {
                let rows = try run.run(edits, coverage: coverage)
                XCTAssertEqual(rows.map(\.mutation), edits)
                XCTAssertEqual(rows.map(\.outcome), [.survived, .uncovered, .survived])
                XCTAssertEqual(source, [original, "let π = false\nlet b = false\nlet c = true\n",
                                        "let π = true\nlet b = false\nlet c = false\n"])
                try assertClean(project)
            }
        }
    }

    func testRejectsFailedOrEmptyBaseline() throws {
        let project = try project()
        for status: Int32? in [65, nil, 0] {
            let run = try runner(project) { args, _ in
                if args.first == "xcodebuild" {
                    _ = try self.bundle(args, in: project)
                    return Execution(status: status, output: "failed", signaled: false)
                }
                XCTAssertEqual(status, 0)
                XCTAssertTrue(args.contains("summary"))
                return self.success(#"{"passedTests":0,"failedTests":0,"result":"Passed"}"#)
            }
            XCTAssertThrowsError(try run.baseline(coverage: true))
            try assertClean(project)
        }
    }

    func testInvalidRangeCannotReachXcode() throws {
        let project = try project()
        let run = try runner(project) { _, _ in
            XCTFail("Expected an invalid source range to stop before launching Xcode")
            throw Failure("Unexpected launch")
        }
        let coverage = XcodeCoverage(root: project.root, report: .init(targets: []), archive: [:])
        for (start, end) in [(-1, 1), (0, 0), (3, 2), (0, original.utf8.count + 1)] {
            let edit = Mutation(path: file, line: 1, column: 1, kind: "boolean",
                                start: start, end: end, replacement: "false")
            XCTAssertThrowsError(try run.run([edit], coverage: coverage))
            try assertClean(project)
        }
    }

    func testRejectsInfrastructureErrorsAndRestoresSource() throws {
        let project = try project()
        let coverage = XcodeCoverage(root: project.root, report: .init(targets: []), archive: [:])
        let edit = try XCTUnwrap(discover(original, path: file).first)
        let build = #"{"errors":[]}"#
        let compiler = #"{"errors":[{"issueType":"Swift Compiler Error"}]}"#
        let rejection = Execution(status: 65, output: "", signaled: false)
        let scripts: [([Execution], Outcome?)] = [
            ([rejection, success(build), success(failed)], .killed),
            ([rejection, success(compiler)], .invalid),
            ([Execution(status: nil, output: "", signaled: false)], .timeout),
            ([Execution(status: 65, output: "", signaled: true)], nil),
            ([Execution(status: 70, output: "missing destination", signaled: false)], nil),
            ([rejection, success(build), success(passed)], nil),
            ([success(""), rejection], nil), ([success(""), success("{}")], nil), ([], nil)
        ]
        for (script, expected) in scripts {
            var replies = script[...]
            let run = try runner(project) { args, _ in
                if args.first == "xcodebuild" {
                    _ = try self.bundle(args, in: project)
                    XCTAssertEqual(try project.read(self.file), "let π = false\nlet b = false\nlet c = true\n")
                }
                guard let next = replies.popFirst() else { throw Failure("Launch failed") }
                return next
            }
            if let expected {
                XCTAssertEqual(try run.run([edit], coverage: coverage).map(\.outcome), [expected])
            } else {
                XCTAssertThrowsError(try run.run([edit], coverage: coverage))
            }
            XCTAssertTrue(replies.isEmpty)
            try assertClean(project)
        }
    }
}
