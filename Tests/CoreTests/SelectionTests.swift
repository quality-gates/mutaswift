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

    func testDeletionNeighboursStayWithinNewFile() throws {
        XCTAssertEqual(try Array(addedLines("@@ -2 +1,0 @@", lineCount: 2)), [1, 2])
        XCTAssertTrue(try addedLines("@@ -6 +5,0 @@", lineCount: 3).isEmpty)
    }

    func testDeletionAtEOFDoesNotInventAnotherLine() throws {
        let deletion = "@@ -3 +2,0 @@"
        for source in ["one\ntwo\n", "one\r\ntwo\r\n", "one\ntwo", "\ntwo"] {
            let file = try ChangedFile(source: Data(source.utf8), patch: deletion)
            XCTAssertEqual(Array(file.lines), [2], String(reflecting: source))
        }
        let empty = try ChangedFile(source: Data(), patch: "@@ -1 +0,0 @@")
        XCTAssertTrue(empty.lines.isEmpty)
    }

    func testIncompleteAndInvalidHeadersAreDiagnosed() {
        for header in ["@@ -1 +1", "@@ 1 +1 @@", "@@ -1 1 @@", "@@ -1 +1 invalid"] {
            XCTAssertThrowsError(try addedLines(header, lineCount: 1)) { error in
                XCTAssertEqual(String(describing: error), "Invalid git hunk header", header)
            }
        }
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

final class GitChangesTests: XCTestCase {
    private func repo(_ originals: [String: String]) throws -> GitChanges {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        for (path, source) in originals {
            try Data(source.utf8).write(to: root.appendingPathComponent(path))
        }
        let git = ["git", "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
                   "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "-c", "core.autocrlf=false"]
        for args in [["init", "-q"], ["add", "."], ["commit", "-qm", "base"]] {
            _ = try Command(root: root, arguments: git + args).run(10).checked()
        }
        return GitChanges(root: root)
    }

    func testOnlyIntersectingSpansInTrackedFilesAreSelected() throws {
        let path = "Price [1].swift"
        let source = "// €\r\nlet tax = true\r\nlet total = net +\r\n    fee\r\nlet paid = false\r\n"
        let stable = "let stable = true\n"
        let changes = try repo([path: source, "Other.swift": stable])
        let updated = source.replacingOccurrences(of: "fee", with: "taxAmount")
        try Data(updated.utf8).write(to: changes.root.appendingPathComponent(path))
        let edits = try discover(updated, path: path)
        let other = try discover(stable, path: "Other.swift")
        let expected = edits.filter { $0.line == 3 }
        XCTAssertTrue(expected.contains { $0.kind == "arithmetic" })
        XCTAssertEqual(try changes.filter(other + edits, base: "HEAD"), expected)
    }

    func testNewlineAfterExpressionIsOutsideItsByteRange() throws {
        let path = "Flags.swift"
        let changes = try repo([path: "let first = true\nlet second = true\n"])
        let updated = "let first = true\nlet second = false\n"
        try Data(updated.utf8).write(to: changes.root.appendingPathComponent(path))
        let edits = try discover(updated, path: path)
        XCTAssertEqual(try changes.filter(edits, base: "HEAD").map(\.line), [2])
    }

    func testDeletionBeforeUnterminatedFinalLineIncludesBothNeighbours() throws {
        let path = "Flags.swift"
        let source = "let first = false\nlet before = true\n// removed\nlet after = false"
        let changes = try repo([path: source])
        let updated = source.replacingOccurrences(of: "// removed\n", with: "")
        try Data(updated.utf8).write(to: changes.root.appendingPathComponent(path))
        let edits = try discover(updated, path: path)
        XCTAssertEqual(try changes.filter(edits, base: "HEAD").map(\.line), [2, 3])
    }

    func testSourceShortenedAfterDiscoveryFailsWithPath() throws {
        let path = "Flags.swift"
        let source = "let flag = false\n"
        let changes = try repo([path: source])
        let edits = try discover(source, path: path)
        try Data().write(to: changes.root.appendingPathComponent(path))
        XCTAssertThrowsError(try changes.filter(edits, base: "HEAD")) { error in
            XCTAssertEqual(String(describing: error), "Source changed during selection: Flags.swift")
        }
    }

    func testMissingRefFailsEvenWithNoEdits() throws {
        let changes = try repo(["Empty.swift": ""])
        XCTAssertThrowsError(try changes.filter([], base: "missing-branch")) { error in
            XCTAssertTrue(String(describing: error).hasPrefix("Cannot find merge base of HEAD and missing-branch: "))
        }
    }
}
