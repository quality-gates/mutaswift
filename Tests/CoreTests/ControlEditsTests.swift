import XCTest
@testable import Core

final class ControlEditsTests: XCTestCase {
    private func edits(_ source: String, _ suffix: String) throws -> [String] {
        try discover(source, path: "Control.swift").filter { $0.kind == "extended." + suffix }.map { edit in
            var bytes = Array(source.utf8)
            bytes.replaceSubrange(edit.start..<edit.end, with: edit.replacement.utf8)
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    func testGroupingRespectsExplicitParentheses() throws {
        XCTAssertEqual(try edits("a - b / c", "precedence"), ["(a - b) / c"])
        for source in ["(a - b) / c", "a - (b / c)", "a * b + c", "a + b + c"] {
            XCTAssertEqual(try edits(source, "precedence"), [])
        }
    }

    func testOptionalPatternsOnly() throws {
        let source = "if case .some(false) = x { run() }"
        XCTAssertEqual(try edits(source, "pattern.widen"), ["if case .some(_) = x { run() }"])
        for input in ["let x = Optional.some(2)", "if case .some(let y) = x {}", "if case .other(1) = x {}"] {
            XCTAssertEqual(try edits(input, "pattern.widen"), [])
        }
    }

    func testBreakMustHaveAnotherTarget() throws {
        let source = "outer: for x in xs { for y in ys { break outer } }"
        XCTAssertEqual(try edits(source, "break.label"), ["outer: for x in xs { for y in ys { break } }"])
        XCTAssertEqual(try edits("outer: for x in xs { break outer }", "break.label"), [])
    }

    func testSwapOnlyDistinctAdjacentDefers() throws {
        let source = "do { defer { a() }\ndefer { b() }; work() }"
        XCTAssertEqual(try edits(source, "defer.order"), ["do { defer { b() }; defer { a() }; work() }"])
        for input in ["defer { a() }; defer { a() }", "defer { a() }; run(); defer { b() }"] {
            XCTAssertEqual(try edits(input, "defer.order"), [])
        }
    }
}
