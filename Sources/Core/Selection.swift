import Foundation
import SwiftSyntax

func applyDirectives(_ edits: [Mutation], tree: Syntax, locations: SourceLocationConverter) -> [Mutation] {
    var disabled: [Int: [String]] = [:]
    func scan(_ trivia: Trivia, from start: AbsolutePosition) {
        var cursor = start
        for piece in trivia {
            defer { cursor = cursor + piece.sourceLength }
            guard case let .lineComment(comment) = piece else { continue }
            let words = comment.dropFirst(2).split { $0.isWhitespace || $0 == "," }
            guard words.first == "mutator-disable-next-line" else { continue }
            let line = locations.location(for: cursor).line + 1
            disabled[line] = words.count == 1 ? ["*"] : words.dropFirst().map(String.init)
        }
    }
    for token in tree.tokens(viewMode: .sourceAccurate) {
        scan(token.leadingTrivia, from: token.position)
        scan(token.trailingTrivia, from: token.endPositionBeforeTrailingTrivia)
    }
    return edits.filter { !matches($0.kind, disabled[$0.line] ?? []) }
}

func addedLines(_ patch: String, lineCount: Int) throws -> IndexSet {
    var lines = IndexSet()
    for line in patch.split(whereSeparator: \.isNewline) where line.hasPrefix("@@ ") {
        let fields = line.split(separator: " ")
        guard fields.count >= 4, fields[1].first == "-", fields[2].first == "+", fields[3] == "@@" else {
            throw Failure("Invalid git hunk header")
        }
        let range = fields[2].dropFirst().split(separator: ",", omittingEmptySubsequences: false)
        guard range.count <= 2, let start = range.first.flatMap({ Int($0) }),
              let count = range.count == 1 ? 1 : Int(range[1]),
              start >= 0, count >= 0, count <= Int.max - start else { throw Failure("Invalid git hunk range") }
        if count == 0 {
            // Git anchors a deletion at the preceding new-side line (zero at BOF).
            if start > 0 && start <= lineCount { lines.insert(start) }
            if start < lineCount { lines.insert(start + 1) }
        } else {
            lines.insert(integersIn: start..<(start + count))
        }
    }
    return lines
}

struct GitChanges {
    let root: URL

    func filter(_ edits: [Mutation], base: String?) throws -> [Mutation] {
        let ref = base ?? (try? git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"])) ?? "master"
        let hash: String
        do {
            hash = try git(["merge-base", "HEAD", ref])
        } catch {
            throw Failure("Cannot find merge base of HEAD and \(ref): \(error)")
        }
        let names = try diff(hash, ["--name-only", "-z"], ".")
        let changed = Set(names.split(separator: "\0").map(String.init))
        var files: [String: ChangedFile] = [:]
        for path in Set(edits.map(\.path)).intersection(changed) {
            let patch = try diff(hash, ["--unified=0", "--inter-hunk-context=0"], path)
            let source = try Data(contentsOf: Project(root: root).local(path))
            files[path] = try ChangedFile(source: source, patch: patch)
        }
        return try edits.filter { try files[$0.path]?.intersects($0) == true }
    }

    private func git(_ args: [String]) throws -> String {
        let command = Command(root: root, arguments: ["git", "--literal-pathspecs"] + args)
        return try command.run(60).checked().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func diff(_ hash: String, _ options: [String], _ path: String) throws -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        // Treat renames as additions so every mutation at the new path is checked, even for unchanged content.
        var args = ["diff", "--relative", "--no-color", "--no-ext-diff", "--no-textconv",
                    "--no-renames", "--output=" + file.path]
        args.append(contentsOf: options)
        _ = try git(args + [hash, "--", path])
        return try String(contentsOf: file, encoding: .utf8)
    }
}

private struct ChangedFile {
    let size: Int
    let newlines: IndexSet
    let lines: IndexSet

    init(source: Data, patch: String) throws {
        size = source.count
        // Git splits at LF. Mutation offsets count UTF-8 bytes, including CR in CRLF.
        newlines = IndexSet(source.indices.filter { source[$0] == 10 })
        let unterminated = !source.isEmpty && source.last != 10
        lines = try addedLines(patch, lineCount: newlines.count + (unterminated ? 1 : 0))
    }

    func intersects(_ edit: Mutation) throws -> Bool {
        guard edit.end <= size else { throw Failure("Source changed during selection: " + edit.path) }
        let endLine = edit.line + newlines.count(in: edit.start..<edit.end)
        return lines.intersects(integersIn: edit.line...endLine)
    }
}
