import Foundation

struct XcodeCoverage {
    struct File: Decodable { let path: String }
    struct Target: Decodable {
        let name: String
        let files: [File]
    }
    struct Report: Decodable { let targets: [Target] }
    struct Line: Decodable {
        let line: Int
        let executionCount: Int?
    }

    let sources: Set<String>
    private let missed: [String: Set<Int>]

    init(root: URL, report: Report, archive: [String: [Line]]) {
        let prefix = root.resolvingSymlinksInPath().path + "/"
        var paths = Set<String>()
        var uncovered = [String: Set<Int>]()
        for target in report.targets where !target.name.hasSuffix(".xctest") {
            for file in target.files where file.path.hasSuffix(".swift") {
                let path = URL(fileURLWithPath: file.path).resolvingSymlinksInPath().path
                guard path.hasPrefix(prefix) else { continue }
                let relative = String(path.dropFirst(prefix.count))
                paths.insert(relative)
                if let lines = archive[file.path] {
                    uncovered[relative] = Set(lines.filter { $0.executionCount == 0 }.map(\.line))
                }
            }
        }
        sources = paths
        missed = uncovered
    }

    func skips(_ edit: Mutation) -> Bool {
        missed[edit.path]?.contains(edit.line) == true
    }
}
