import Foundation

struct Diagnostics {
    let errors: [(path: String, line: Int, column: Int)]

    init(_ output: String) {
        let native = #/^(/.+?):(\d+):(\d+): error: /#.anchorsMatchLineEndings()
        let swiftBuild = #/^error: (/.+?):(\d+):(\d+) /#.anchorsMatchLineEndings()
        errors = (output.matches(of: native) + output.matches(of: swiftBuild)).compactMap { match in
            guard let line = Int(match.2), let column = Int(match.3) else { return nil }
            return (String(match.1), line, column)
        }
    }

    func edits(in renderings: [String: Rendering]) -> Set<Int> {
        Set(errors.flatMap { error in
            let file = renderings.filter { error.path.hasSuffix("/" + $0.key) }.max { $0.key.count < $1.key.count }
            return file?.value.edits(line: error.line, column: error.column) ?? []
        })
    }
}
