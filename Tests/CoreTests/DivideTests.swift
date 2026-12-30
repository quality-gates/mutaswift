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

    func testAccusedHalvesAreSplitWithoutABuild() throws {
        XCTAssertEqual(try divide(8, broken: [11, 15]) { _ in [11, 15] },
                       [Array(10...17), [10], [11], [12, 13], [14], [15], [16, 17]])
    }

    func testErrorsRevealedLaterSplitAgain() throws {
        XCTAssertEqual(try divide(8, broken: [11, 14]) { $0.contains(11) ? [11] : [14] },
                       [Array(10...17), [10], [11], [12, 13], [14, 15, 16, 17], [14], [15], [16, 17]])
    }

    func testCorrectAccusationsKeepTheSuccessfulGroupsOfPlainHalving() throws {
        for broken in [[13], [10, 11], [12, 19, 25], [10, 14, 15, 26]] as [Set<Int>] {
            func successes(_ hint: ([Int]) -> Set<Int>) throws -> [[Int]] {
                try divide(17, broken: broken, hint: hint).filter { broken.isDisjoint(with: $0) }
            }
            let plain = try successes { _ in [] }
            XCTAssertEqual(try successes { broken.intersection($0) }, plain)
            XCTAssertEqual(try successes { [broken.intersection($0).min()!] }, plain)
        }
    }

    func testUnhelpfulErrorsFallBackToHalves() throws {
        let halves = [[10, 11, 12, 13], [10, 11], [12, 13], [12], [13]]
        XCTAssertEqual(try divide(4, broken: [13]) { _ in [] }, halves)
        XCTAssertEqual(try divide(4, broken: [13]) { _ in [99] }, halves)
    }

    func testWrongAccusationKeepsOutcomes() throws {
        XCTAssertEqual(try divide(4, broken: [13]) { $0.contains(10) ? [10] : [] },
                       [[10, 11, 12, 13], [10], [11], [12, 13], [12], [13]])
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
        XCTAssertEqual(rendering.edit(line: 1, column: column("a +", 1)), 1)
        XCTAssertEqual(rendering.edit(line: 1, column: column("(b)", 1)), 2)
        XCTAssertNil(rendering.edit(line: 1, column: 1))
        XCTAssertEqual(rendering.edit(line: 2, column: column("(d)", 2)), 3)
        XCTAssertNil(rendering.edit(line: 3, column: 1))
        XCTAssertNil(rendering.edit(line: 9999, column: 1))

        let native = "/tmp/x/Sources/A.swift:2:\(column("(d)", 2)): error: bad\n | `- error: bad\n"
        let swiftBuild = "error: /tmp/x y/Sources/A.swift:2:\(column("(d)", 2)) bad\n"
        let noise = "/tmp/x/Sources/A.swift:1:1: warning: odd\n/tmp/x/Sources/B.swift:2:1: error: other file\nerror: Build failed\n"
        for output in [native, swiftBuild] {
            XCTAssertEqual(Diagnostics(noise + output).edits(in: ["Sources/A.swift": rendering]), [3])
        }
        XCTAssertEqual(Diagnostics(noise).edits(in: ["Sources/A.swift": rendering]), [])
    }

    func testUnusualPositionsMapToEdits() {
        let text = "f(\n  a,\n  b\n)\ng(c)"
        func edit(_ id: Int, _ start: Int, _ end: Int) -> Edit {
            Edit(id: id, mutation: Mutation(path: "A.swift", line: 1, column: 1, kind: "x",
                                            start: start, end: end, replacement: "0"))
        }
        let whole = text.utf8.count
        let rendering = Schema(bytes: Array(text.utf8), edits: [edit(1, 0, whole - 5), edit(2, whole - 2, whole - 1)]).render()
        XCTAssertEqual(rendering.edit(line: 2, column: 3), 1)
        XCTAssertEqual(rendering.edit(line: 4, column: 1), 1)
        XCTAssertEqual(rendering.edit(line: 5, column: 3), 2)
        XCTAssertNil(rendering.edit(line: 1, column: 500))
        XCTAssertNil(rendering.edit(line: 5, column: .max))

        let other = Schema(bytes: Array("d".utf8), edits: [edit(3, 0, 1)]).render()
        for _ in 0..<20 {
            let files = ["Sources/A.swift": rendering, "Features/Sources/A.swift": other]
            XCTAssertEqual(Diagnostics("/x/Features/Sources/A.swift:1:1: error: bad").edits(in: files), [3])
            XCTAssertEqual(Diagnostics("/x/Sources/A.swift:5:3: error: bad").edits(in: files), [2])
        }
    }
}
