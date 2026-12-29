import Foundation

struct Summary: Codable {
    let totalMutantsCount: Int
    let killedCount: Int
    let escapedCount: Int
    let skippedCount: Int
    let timeOutCount: Int
    let notCoveredCount: Int
    let msi: Double
    let coveredCodeMsi: Double

    init(_ rows: [ResultRow], coverage: Bool) {
        let counts = rows.reduce(into: [Outcome: Int]()) { $0[$1.outcome, default: 0] += 1 }
        totalMutantsCount = rows.count
        killedCount = counts[.killed, default: 0]
        escapedCount = counts[.survived, default: 0]
        skippedCount = counts[.invalid, default: 0]
        timeOutCount = counts[.timeout, default: 0]
        notCoveredCount = counts[.uncovered, default: 0]
        msi = Double(killedCount) / Double(max(1, rows.count))
        let covered = rows.count - notCoveredCount
        coveredCodeMsi = coverage ? Double(killedCount) / Double(max(1, covered)) : 0
    }

    var description: String {
        let counts = "\(totalMutantsCount) total, \(killedCount) killed, \(escapedCount) survived, "
            + "\(notCoveredCount) uncovered, \(skippedCount) invalid, \(timeOutCount) timed out"
        return counts + String(format: "\nMSI %.2f%%, covered MSI %.2f%%", msi * 100, coveredCodeMsi * 100)
    }
}

private struct Report: Encodable {
    let summary: Summary
    let results: [ResultRow]
}

extension Options {
    func report(
        _ rows: [ResultRow],
        output: FileHandle = .standardOutput,
        directory: URL = URL(fileURLWithPath: ".")
    ) throws -> Int32 {
        let stats = Summary(rows, coverage: coverage)
        try write(Report(summary: stats, results: rows), to: output, directory: directory)
        if rows.isEmpty {
            if args.flags.contains(.diff) {
                FileHandle.standardError.write(Data("No mutants were selected for the changed lines.\n".utf8))
            }
            return args.flags.contains(.allowEmpty) ? 0 : 4
        }
        let accepted = try acceptsSurvivors(rows, directory: directory)
        return accepted && passes(stats) ? 0 : 4
    }

    private func write(_ report: Report, to output: FileHandle, directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try report.files(options: self, directory: directory, encoder: encoder)
        if args.flags.contains(.json) {
            let data = try encoder.encode(report)
            try output.write(contentsOf: data + [10])
        } else {
            for row in report.results {
                if let message = render(row) { try output.write(contentsOf: Data((message + "\n").utf8)) }
            }
            try output.write(contentsOf: Data((report.summary.description + "\n").utf8))
        }
    }

    private func passes(_ stats: Summary) -> Bool {
        stats.msi >= minimum / 100 && stats.coveredCodeMsi >= coveredMinimum / 100
    }

    func render(_ row: ResultRow) -> String? {
        let edit = row.mutation
        let message = "\(row.outcome.rawValue) \(edit.kind) → \(String(reflecting: edit.replacement))"
        if row.outcome == .survived && args.flags.contains(.github) {
            let path = escape(edit.path).replacingOccurrences(of: ":", with: "%3A")
                .replacingOccurrences(of: ",", with: "%2C")
            return "::warning file=\(path),line=\(edit.line),col=\(edit.column)::\(escape(message))"
        }
        if args.flags.contains(.quiet) && row.outcome != .survived { return nil }
        return "\(escape(edit.path)):\(edit.line):\(edit.column) \(message)"
    }

    private func acceptsSurvivors(_ rows: [ResultRow], directory: URL) throws -> Bool {
        let survivors = rows.filter { $0.outcome == .survived }.map(\.mutation)
        let strict = args.flags.contains(.strict)
        guard baseline != nil || args.flags.contains(.update) else { return !strict || survivors.isEmpty }
        let url = URL(fileURLWithPath: baseline ?? "mutaswift-baseline.json", relativeTo: directory)
        let current = try Escape.snapshot(survivors)
        if args.flags.contains(.update) {
            try Escape.save(current, to: url)
            return !strict || survivors.isEmpty
        }
        let known = try JSONDecoder().decode([Escape].self, from: Data(contentsOf: url))
        return Set(current).isSubset(of: known) && (!strict || survivors.isEmpty)
    }
}

private func escape(_ text: String) -> String {
    text.replacingOccurrences(of: "%", with: "%25")
        .replacingOccurrences(of: "\r", with: "%0D")
        .replacingOccurrences(of: "\n", with: "%0A")
}

private struct Escape: Codable, Hashable {
    let mutation: Mutation
    let original: String

    static func save(_ edits: [Escape], to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try JSONDecoder().decode([Escape].self, from: Data(contentsOf: url))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(edits).write(to: url, options: .atomic)
    }

    static func snapshot(_ edits: [Mutation]) throws -> [Escape] {
        var files = [String: Data]()
        return try edits.map { edit in
            if files[edit.path] == nil { files[edit.path] = try Data(contentsOf: URL(fileURLWithPath: edit.path)) }
            guard let data = files[edit.path], edit.start >= 0, edit.end >= edit.start, edit.end <= data.count else {
                throw UsageError("Invalid source range in \(edit.path)")
            }
            return Escape(mutation: edit, original: String(decoding: data[edit.start..<edit.end], as: UTF8.self))
        }
    }
}

private extension Report {
    func files(options: Options, directory: URL, encoder: JSONEncoder) throws {
        func destination(_ name: String) throws -> URL {
            let url = directory.appendingPathComponent(name)
            if let baseline = options.baseline,
               URL(fileURLWithPath: baseline, relativeTo: directory).standardizedFileURL == url.standardizedFileURL {
                throw UsageError("The baseline and report require distinct paths")
            }
            return url
        }
        if options.args.flags.contains(.summary) {
            try encoder.encode(summary).write(to: destination("mutaswift-summary.json"), options: .atomic)
        }
        if options.args.flags.contains(.gitlab) {
            let issues = results.filter { $0.outcome == .survived }.map { $0.mutation.gitLabIssue }
            let data = try JSONSerialization.data(withJSONObject: issues, options: .sortedKeys)
            try data.write(to: destination("mutaswift-gitlab.json"), options: .atomic)
        }
    }
}

private extension Mutation {
    var gitLabIssue: [String: Any] {
        ["description": "Survived \(kind) → \(replacement)", "check_name": kind,
         "fingerprint": id, "severity": "major", "location": ["path": path, "lines": ["begin": line]]]
    }
}
