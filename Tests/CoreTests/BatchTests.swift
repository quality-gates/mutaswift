import XCTest
@testable import Core

final class BatchTests: XCTestCase {
    private func edits(_ kinds: [String]) -> [Edit] {
        kinds.enumerated().map { id, kind in
            Edit(id: id, mutation: Mutation(path: "Base.swift", line: 1, column: id + 1,
                                            kind: kind, start: id, end: id + 1, replacement: "0"))
        }
    }

    func testMixedBuildsKeepDiscoveryOrderAndBoundedWindows() throws {
        let sites = edits(["extended.operator", "extended.comparison.true", "arithmetic",
                           "extended.integer.negate", "extended.unknown", "extended.condition.negate",
                           "extended.assignment.remove"])
        var batches = [[Int]]()
        var singles = [Int]()
        let rows = try Runner.execute(sites, limit: 3) { batch in
            batches.append(batch.map(\.id))
            return batch.map { ResultRow(mutation: $0.mutation, outcome: .killed) }
        } individual: { edit in
            singles.append(edit.id)
            return ResultRow(mutation: edit.mutation, outcome: .survived)
        }
        XCTAssertEqual(batches, [[1, 2], [3, 5], [6]])
        XCTAssertEqual(singles, [0, 4])
        XCTAssertEqual(rows.map(\.mutation), sites.map(\.mutation))
        XCTAssertEqual(rows.map(\.outcome), [.survived, .killed, .killed, .killed, .survived, .killed, .killed])
    }

    func testOnlyKnownExpressionsJoinSchema() throws {
        let sites = edits(["comparison.false", "integer.boundary", "float.boundary", "operand.left",
                           "operand.right", "operand.swap", "operand.swap.more", "stride.boundary",
                           "assignment.reverse"].map { "extended." + $0 })
        let rows = try Runner.execute(sites, limit: .max) { batch in
            batch.map { ResultRow(mutation: $0.mutation, outcome: .killed) }
        } individual: { edit in
            ResultRow(mutation: edit.mutation, outcome: .invalid)
        }
        XCTAssertEqual(rows.map(\.outcome), Array(repeating: Outcome.killed, count: 6) + [.invalid, .invalid, .invalid])
    }
}
