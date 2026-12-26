import XCTest
@testable import Core

final class DefaultCatalogTests: XCTestCase {
    func testCatalogsPreserveSharedEdits() throws {
        let source = """
        func add(_ value: Int?, to items: inout [Int]) {
            guard let x = value else { return }
            if x > 0 { items.append(x - 1) }
        }
        """
        let baseline = try discover(source, path: "Cart.swift")
        let expected = ["optional.none", "prepend", "operand.swap"]
        for suffix in expected {
            XCTAssertTrue(baseline.contains { $0.kind == "extended." + suffix }, suffix)
        }
        XCTAssertTrue(baseline.contains { $0.kind == "condition.true" })
        for exhaustive in [false, true] {
            for extended in [false, true] {
                let edits = try discover(source, path: "Cart.swift", exhaustive: exhaustive, extended: extended)
                XCTAssertEqual(Set(edits.map(Patch.init)).count, edits.count)
                XCTAssertTrue(Set(baseline.map(\.id)).isSubset(of: Set(edits.map(\.id))))
            }
        }
    }

    func testPredicateArgumentLabel() throws {
        let edits = try discover("xs.allSatisfy(isValid)", path: "A.swift")
        XCTAssertTrue(edits.contains { $0.replacement == "xs.contains(where: isValid)" })
    }

    func testRiskierEditsRequireOptIn() throws {
        for (source, suffix) in [
            ("while x < y { x += 1 }", "comparison.true"),
            ("while (x < y) { x += 1 }", "comparison.true"),
            ("repeat { x += 1 } while ((x < y))", "comparison.true"),
            ("while x < y || ready { x += 1 }", "comparison.true"),
            ("repeat { x += 1 } while x < y", "comparison.true"),
            ("x = y", "assignment.remove"),
            ("let result = xs.compactMap { $0 }", "method")
        ] {
            let kind = "extended." + suffix
            XCTAssertFalse(try discover(source, path: "A.swift").contains { $0.kind == kind }, source)
            XCTAssertTrue(try discover(source, path: "A.swift", extended: true).contains { $0.kind == kind }, source)
        }
    }
}
