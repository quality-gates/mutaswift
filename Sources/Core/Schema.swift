import Foundation

struct Edit: Sendable {
    let id: Int
    let mutation: Mutation
}

struct Rendering {
    let source: String
    let spans: [(id: Int, range: Range<Int>)]

    /// The innermost edit around a position, or every edit that shares its line.
    func edits(line: Int, column: Int) -> [Int] {
        let lines = source.utf8.split(separator: UInt8(ascii: "\n"), maxSplits: line, omittingEmptySubsequences: false)
        guard lines.indices.contains(line - 1) else { return [] }
        let text = lines[line - 1]
        let start = source.utf8.distance(from: source.startIndex, to: text.startIndex)
        if (1...text.count + 1).contains(column) {
            let around = spans.filter { $0.range.contains(start + column - 1) }
            if let inner = around.min(by: { $0.range.count < $1.range.count }) { return [inner.id] }
        }
        return spans.filter { $0.range.overlaps(start..<start + text.count) }.map(\.id)
    }
}

struct Schema {
    let bytes: [UInt8]
    let edits: [Edit]

    func render() -> Rendering {
        let ordered = edits.sorted { a, b in
            if a.mutation.start == b.mutation.start {
                return a.mutation.end > b.mutation.end
            }
            return a.mutation.start < b.mutation.start
        }
        var output = ""
        var cursor = 0
        var open = [(edit: Edit, start: Int)]()
        var spans = [(id: Int, range: Range<Int>)]()
        func close(_ item: (edit: Edit, start: Int)) {
            output.append(slice(cursor, item.edit.mutation.end) + "))")
            cursor = item.edit.mutation.end
            spans.append((item.edit.id, item.start..<output.utf8.count))
        }
        for edit in ordered {
            let site = edit.mutation
            while let last = open.last, last.edit.mutation.end <= site.start { close(open.removeLast()) }
            output.append(slice(cursor, site.start))
            open.append((edit, output.utf8.count))
            output += "(__mutaswiftHit(\(edit.id)) ? (\(site.replacement)) : ("
            cursor = site.start
        }
        while let last = open.popLast() { close(last) }
        return Rendering(source: "\(output)\(slice(cursor, bytes.count))\(Self.probe)", spans: spans)
    }

    private func slice(_ start: Int, _ end: Int) -> String {
        String(decoding: bytes[start..<end], as: UTF8.self)
    }

    static let probe = #"""

    import Foundation
    private let __mutaswiftID = ProcessInfo.processInfo.environment["MUTASWIFT_ID"]
    private let __mutaswiftTrace = ProcessInfo.processInfo.environment["MUTASWIFT_TRACE"]
    private func __mutaswiftHit(_ id: Int) -> Bool {
        if let folder = __mutaswiftTrace {
            let path = folder + "/" + String(id)
            if !FileManager.default.fileExists(atPath: path) {
                _ = FileManager.default.createFile(atPath: path, contents: nil)
            }
        }
        return __mutaswiftID == String(id)
    }

    """#
}
