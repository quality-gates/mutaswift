import XCTest
@testable import Core

final class DivideTests: XCTestCase {
    private func edits(_ count: Int) -> [Edit] {
        (0..<count).map { Edit(id: $0 + 10, mutation: Mutation(path: "A.swift", line: 1, column: $0 + 1, kind: "boolean",
                                                              start: $0, end: $0 + 1, replacement: "0")) }
    }

    /// Runs a batch in which `broken` never compiles and `hint` supplies the compiler's accusation.
    private func divide(_ count: Int, broken: Set<Int>, hint: ([Int]) -> Set<Int>) throws -> [[Int]] {
        var attempts = [[Int]]()
        let sites = edits(count)
        let rows = try Runner.divide(sites) { group in
            attempts.append(group.map(\.id))
            if broken.isDisjoint(with: group.map(\.id)) {
                return .completed(group.map { ResultRow(mutation: $0.mutation, outcome: .killed) })
            }
            return .rejected(hint(group.map(\.id)))
        } single: { ResultRow(mutation: $0.mutation, outcome: .invalid) }
        XCTAssertEqual(rows.map(\.mutation), sites.map(\.mutation))
        XCTAssertEqual(rows.map(\.outcome), sites.map { broken.contains($0.id) ? .invalid : .killed })
        for id in broken { XCTAssertTrue(attempts.contains([id]), "\(id) was never compiled alone") }
        return attempts
    }

    func testAccusedEditsCompileAloneAndTheRestTogether() throws {
        XCTAssertEqual(try divide(8, broken: [11, 15]) { _ in [11, 15] },
                       [Array(10...17), [10, 12, 13, 14, 16, 17], [11], [15]])
    }

    func testErrorsRevealedLaterSplitAgain() throws {
        XCTAssertEqual(try divide(6, broken: [11, 14]) { $0.contains(11) ? [11] : [14] },
                       [Array(10...15), [10, 12, 13, 14, 15], [10, 12, 13, 15], [14], [11]])
    }

    func testUnhelpfulErrorsFallBackToHalves() throws {
        let halves = [[10, 11, 12, 13], [10, 11], [12, 13], [12], [13]]
        XCTAssertEqual(try divide(4, broken: [13]) { _ in [] }, halves)
        XCTAssertEqual(try divide(4, broken: [13]) { Set($0) }, halves)
        XCTAssertEqual(try divide(4, broken: [13]) { _ in [99] }, halves)
    }

    func testWrongAccusationKeepsOutcomes() throws {
        XCTAssertEqual(try divide(4, broken: [13]) { $0.contains(10) ? [10] : [] },
                       [[10, 11, 12, 13], [11, 12, 13], [11], [12, 13], [12], [13], [10]])
    }

    func testCompilerPositionsMapToEdits() {
        let text = "let π = a + b\nlet c = d\nlet e = f"
        func edit(_ id: Int, _ target: String) -> Edit {
            let start = text.utf8.distance(from: text.startIndex, to: text.range(of: target)!.lowerBound)
            return Edit(id: id, mutation: Mutation(path: "Sources/A.swift", line: 1, column: 1, kind: "x",
                                                   start: start, end: start + target.utf8.count, replacement: "0"))
        }
        let rendering = Schema(bytes: Array(text.utf8), edits: [edit(1, "a + b"), edit(2, "b"), edit(3, "d")]).render()
        func column(_ target: String, _ line: Int) -> Int {
            let row = rendering.source.components(separatedBy: "\n")[line - 1]
            return row.utf8.distance(from: row.startIndex, to: row.range(of: target)!.lowerBound) + 1
        }
        XCTAssertEqual(rendering.edits(line: 1, column: column("a +", 1)), [1])
        XCTAssertEqual(rendering.edits(line: 1, column: column("(b)", 1)), [2])
        XCTAssertEqual(Set(rendering.edits(line: 1, column: 1)), [1, 2])
        XCTAssertEqual(rendering.edits(line: 2, column: 1), [3])
        XCTAssertEqual(rendering.edits(line: 3, column: 1), [])
        XCTAssertEqual(rendering.edits(line: 9999, column: 1), [])

        let native = "/tmp/x/Sources/A.swift:2:1: error: bad\n | `- error: bad\n"
        let swiftBuild = "error: /tmp/x y/Sources/A.swift:2:1 bad\n"
        let noise = "/tmp/x/Sources/A.swift:1:1: warning: odd\n/tmp/x/Sources/B.swift:2:1: error: other file\nerror: Build failed\n"
        for output in [native, swiftBuild] {
            XCTAssertEqual(Diagnostics(noise + output).edits(in: ["Sources/A.swift": rendering]), [3])
        }
        XCTAssertEqual(Diagnostics(noise).edits(in: ["Sources/A.swift": rendering]), [])
    }

    func testCodeThatReadsItsPositionIsNotSplitByErrors() {
        for (text, expected) in [("d; #line", []), ("d; #column", []), ("d; #lines", [3])] as [(String, Set<Int>)] {
            let site = Mutation(path: "A.swift", line: 1, column: 1, kind: "x", start: 0, end: 1, replacement: "0")
            let rendering = Schema(bytes: Array(text.utf8), edits: [Edit(id: 3, mutation: site)]).render()
            XCTAssertEqual(Diagnostics("/x/A.swift:1:1: error: bad").edits(in: ["A.swift": rendering]), expected)
        }
    }

    func testUnusualPositionsMapToEdits() {
        let text = "f(\n  a,\n  b\n)\ng(c)"
        func edit(_ id: Int, _ start: Int, _ end: Int) -> Edit {
            Edit(id: id, mutation: Mutation(path: "A.swift", line: 1, column: 1, kind: "x",
                                            start: start, end: end, replacement: "0"))
        }
        let whole = text.utf8.count
        let rendering = Schema(bytes: Array(text.utf8), edits: [edit(1, 0, whole - 5), edit(2, whole - 2, whole - 1)]).render()
        XCTAssertEqual(rendering.edits(line: 2, column: 3), [1])
        XCTAssertEqual(rendering.edits(line: 4, column: 1), [1])
        XCTAssertEqual(rendering.edits(line: 5, column: 1), [2])
        XCTAssertEqual(rendering.edits(line: 1, column: 500), [1])
        XCTAssertEqual(rendering.edits(line: 5, column: .max), [2])

        let other = Schema(bytes: Array("d".utf8), edits: [edit(3, 0, 1)]).render()
        for _ in 0..<20 {
            let files = ["Sources/A.swift": rendering, "Features/Sources/A.swift": other]
            XCTAssertEqual(Diagnostics("/x/Features/Sources/A.swift:1:1: error: bad").edits(in: files), [3])
            XCTAssertEqual(Diagnostics("/x/Sources/A.swift:5:1: error: bad").edits(in: files), [2])
        }
    }
}
