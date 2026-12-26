struct Mutation: Codable, Hashable, Sendable {
    let path: String
    let line: Int
    let column: Int
    let kind: String
    let start: Int
    let end: Int
    let replacement: String
}

enum Outcome: String, Codable, Sendable {
    case killed, survived, uncovered, invalid, timeout
}

struct ResultRow: Codable, Sendable {
    let mutation: Mutation
    let outcome: Outcome
}
