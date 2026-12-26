import Foundation

struct Mutation: Codable, Hashable, Sendable {
    let path: String
    let line: Int
    let column: Int
    let kind: String
    let start: Int
    let end: Int
    let replacement: String
    let id: String

    init(path: String, line: Int, column: Int, kind: String, start: Int, end: Int, replacement: String) {
        self.path = path
        self.line = line
        self.column = column
        self.kind = kind
        self.start = start
        self.end = end
        self.replacement = replacement
        let variant = Data(replacement.utf8).base64EncodedString()
        id = "\(path)@\(start)-\(end):\(kind):\(variant)"
    }
}

enum Outcome: String, Codable, Sendable {
    case killed, survived, uncovered, invalid, timeout
}

struct ResultRow: Codable, Sendable {
    let mutation: Mutation
    let outcome: Outcome
}
