import XCTest
@testable import Core

final class SelectionTests: XCTestCase {
    func testAnnotationScope() throws {
        let source = """
        // mutator-disable-next-line
        let first = true
        let next = true // mutator-disable-next-line *
        let omitted = 2
        // mutator-disable-next-line comparison, extended.comparison.*, integer.dec*, extended.integer.negate
        let valid = a < 7
        // mutator-disable-next-lineXYZ
        let last = false
        """
        let edits = try discover(source, path: "input")
        XCTAssertEqual(edits.map(\.line), [3, 6, 8])
        XCTAssertEqual(edits.map(\.kind), ["boolean", "integer.increment", "boolean"])
    }

    func testOnlyLineCommentsCanSuppress() throws {
        let code = #"""
        let s = """
        // mutator-disable-next-line
        \(true)
        """
        /* // mutator-disable-next-line */
        let value = false
        """#
        XCTAssertEqual(try discover(code, path: "input").map(\.line), [1, 3, 6])
    }

    func testDiffHunks() throws {
        let patch = """
        --- a/Sources/A.swift
        +++ b/Sources/A.swift
        @@ -0,0 +1,2 @@
        +@@ -0,0 +100 @@
        +line
        @@ -3,2 +4,0 @@
        -gone
        -gone
        @@ -18 +19 @@ func name() {
        -old
        +new
        """
        XCTAssertEqual(try Array(addedLines(patch, lineCount: 19)), [1, 2, 4, 5, 19])
        XCTAssertTrue(try addedLines("", lineCount: 0).isEmpty)
        let crlf = "@@ -1 +1 @@\n-a\r\n+b\r\n@@ -5 +5 @@\n-c\r\n+d\r\n"
        XCTAssertEqual(try Array(addedLines(crlf, lineCount: 5)), [1, 5])
        XCTAssertEqual(try Array(addedLines("@@ -1 +0,0 @@", lineCount: 3)), [1])
        XCTAssertEqual(try Array(addedLines("@@ -4 +3,0 @@", lineCount: 3)), [3])
        XCTAssertTrue(try addedLines("@@ -1 +0,0 @@", lineCount: 0).isEmpty)
    }

    func testMalformedHunks() throws {
        for malformed in ["@@ -1 +2, @@", "@@ -1 +2,1,0 @@", "@@ -1 +2 broken",
                          "@@ a", "@@ -1 -1 @@", "@@ -1 +a @@", "@@ -1 +2,X @@",
                          "@@ -1 +-1 @@", "@@ -1 +2,-1 @@", "@@ -1 +2,\(Int.max) @@"] {
            XCTAssertThrowsError(try addedLines(malformed, lineCount: 5))
        }
        XCTAssertThrowsError(try Options(["--git-diff-lines", "--git-diff-base=-c"]))
        XCTAssertThrowsError(try Options(["--git-diff-base", "A", "--git-diff-base", "B"]))
        let parsed = try Options(["--git-diff-lines", "--git-diff-base", "master"])
        XCTAssertTrue(parsed.args.flags.contains(.diff))
        XCTAssertEqual(parsed.args.values[.base], ["master"])
    }
}
