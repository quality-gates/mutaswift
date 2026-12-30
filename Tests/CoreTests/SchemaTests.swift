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
        let rendered = Schema(bytes: bytes, edits: edits).render().source
        XCTAssertEqual(rendered.components(separatedBy: "\n")[0],
          "(__mutaswiftHit(1) ? (0) : ((__mutaswiftHit(3) ? (0) : (π)) + (__mutaswiftHit(2) ? (0) : ((__mutaswiftHit(5) ? (0) : (3))))));(__mutaswiftHit(4) ? (0) : (4))")
        XCTAssertTrue(rendered.contains("private func __mutaswiftHit"))
        XCTAssertEqual(Schema(bytes: bytes, edits: []).render().source, "π + 3;4" + Schema.probe)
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
