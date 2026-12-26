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

func addedLines(_ patch: String) throws -> IndexSet {
    var lines = IndexSet()
    for line in patch.split(whereSeparator: \.isNewline) where line.hasPrefix("@@ ") {
        let fields = line.split(separator: " ")
        guard fields.count >= 4, fields[2].first == "+" else { throw Failure("Invalid git hunk header") }
        let range = fields[2].dropFirst().split(separator: ",")
        guard let start = range.first.flatMap({ Int($0) }),
              let count = range.count == 1 ? 1 : Int(range[1]),
              start >= 0, count >= 0, count <= Int.max - start else { throw Failure("Invalid git hunk range") }
        lines.insert(integersIn: start..<(start + count))
    }
    return lines
}

struct GitChanges {
    let root: URL

    func filter(_ edits: [Mutation], base: String?) throws -> [Mutation] {
        let ref = base ?? (try? git(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"])) ?? "master"
        let hash = try git(["merge-base", "HEAD", ref])
        let names = try diff(hash, ["--name-only", "-z"], "Sources")
        let changed = Set(names.split(separator: "\0").map(String.init))
        var lines: [String: IndexSet] = [:]
        for path in Set(edits.map(\.path)).intersection(changed) {
            lines[path] = try addedLines(diff(hash, ["--unified=0", "--inter-hunk-context=0"], path))
        }
        return edits.filter { lines[$0.path]?.contains($0.line) == true }
    }

    private func git(_ args: [String]) throws -> String {
        let command = Command(root: root, arguments: ["git", "--literal-pathspecs"] + args)
        return try command.run(60).checked().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func diff(_ hash: String, _ options: [String], _ path: String) throws -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var args = ["diff", "--relative", "--no-color", "--no-ext-diff", "--no-textconv",
                    "--no-renames", "--output=" + file.path]
        args.append(contentsOf: options)
        _ = try git(args + [hash, "--", path])
        return try String(contentsOf: file, encoding: .utf8)
    }
}
