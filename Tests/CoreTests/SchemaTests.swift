import Foundation
import XCTest
@testable import Core

final class SchemaTests: XCTestCase {
    func testNestedAlternativesAndUnicode() {
        let bytes = Array("π + 3;4".utf8)
        func edit(_ id: Int, _ start: Int, _ end: Int) -> Edit {
            Edit(id: id, mutation: Mutation(path: "x", line: 1, column: 1, kind: "lit",
                                           start: start, end: end, replacement: "0"))
        }
        let edits = [edit(2,5,6),edit(1,0,6),edit(3,0,2),edit(4,7,8),edit(5,5,6)]
        let schema = Schema(bytes: bytes, edits: edits)
        let name = schema.probeName
        XCTAssertTrue(name.hasPrefix("__Mutaswift_"))
        let lines = schema.render().components(separatedBy: "\n")
        XCTAssertEqual(lines[0],
          "(\(name).hit_1 ? (0) : ((\(name).hit_3 ? (0) : (π)) + (\(name).hit_2 ? (0) : ((\(name).hit_5 ? (0) : (3))))));(\(name).hit_4 ? (0) : (4))")
        XCTAssertTrue(lines.contains("private enum \(name) {"))
        for edit in edits {
            XCTAssertTrue(lines.contains { $0.hasSuffix("static let hit_\(edit.id) = hit(\(edit.id))") })
        }
        XCTAssertTrue(Schema(bytes: bytes, edits: []).render().hasPrefix("π + 3;4\n"))
    }

    func testTraceFailureIsDistinctFromARejectedBatch() throws {
        let root = FileManager.default.temporaryDirectory
        let command = Command(root: root, arguments: ["sh", "-c", "echo 'Cannot write mutation coverage to /trace'; exit 1"])
        let suite = Suite(commands: [command], timeout: 3)
        XCTAssertThrowsError(try suite.baseline(["MUTASWIFT_TRACE": "/trace"])) {
            XCTAssertTrue($0 is TraceFailure)
            XCTAssertEqual(String(describing: $0), "Cannot write mutation coverage to /trace")
        }
        XCTAssertThrowsError(try suite.baseline(["MUTASWIFT_TRACE": "/other"])) {
            XCTAssertTrue($0 is Failure)
        }
    }

    func testProcess() throws {
        let root = FileManager.default.temporaryDirectory
        func run(_ args: [String], _ seconds: Double = 3) throws -> Execution {
            try Command(root: root, arguments: args).run(seconds, env: ["MUTASWIFT_ID":"12"])
        }
        XCTAssertEqual(try run(["sh","-c","printf $MUTASWIFT_ID; printf err >&2"]).checked(), "12err")
        let failed = try run(["sh","-c","echo broken; exit 3"])
        XCTAssertEqual(failed.status, 3)
        XCTAssertThrowsError(try failed.checked()) { XCTAssertEqual(String(describing: $0), "Command failed (3)\nbroken\n") }
        XCTAssertNil(try run(["sleep","0.25"],0.03).status)
        XCTAssertEqual(try run(["head","-c","33000","/dev/zero"]).output.count, 32768)
    }
}
