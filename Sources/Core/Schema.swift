import Foundation

struct Edit: Sendable {
    let id: Int
    let mutation: Mutation
}

struct TraceFailure: Error, CustomStringConvertible {
    static let prefix = "Cannot write mutation coverage to "
    let folder: String
    var description: String { Self.prefix + folder }
}

struct Schema {
    let bytes: [UInt8]
    let edits: [Edit]
    let probeName = "__Mutaswift_\(UInt64.random(in: .min ... .max))"

    func render() -> String {
        let ordered = edits.sorted { a, b in
            if a.mutation.start == b.mutation.start {
                return a.mutation.end > b.mutation.end
            }
            return a.mutation.start < b.mutation.start
        }
        var output = ""
        var cursor = 0
        var ends = [Int]()
        for edit in ordered {
            let site = edit.mutation
            while let end = ends.last, end <= site.start {
                output.append(slice(cursor, end) + "))")
                cursor = end
                ends.removeLast()
            }
            output.append(slice(cursor, site.start))
            output += "(\(probeName).hit_\(edit.id) ? (\(site.replacement)) : ("
            cursor = site.start
            ends.append(site.end)
        }
        for end in ends.reversed() {
            output.append(slice(cursor, end) + "))")
            cursor = end
        }
        return "\(output)\(slice(cursor, bytes.count))\(probe)"
    }

    private func slice(_ start: Int, _ end: Int) -> String {
        String(decoding: bytes[start..<end], as: UTF8.self)
    }

    private var probe: String {
        let sites = edits.map { "    nonisolated static let hit_\($0.id) = hit(\($0.id))" }
        return #"""

        import Foundation
        private enum \#(probeName) {
            nonisolated static let active = ProcessInfo.processInfo.environment["MUTASWIFT_ID"]
            nonisolated static let trace = ProcessInfo.processInfo.environment["MUTASWIFT_TRACE"]

            nonisolated static func hit(_ id: Int) -> Bool {
                if let folder = trace {
                    let path = folder + "/" + String(id)
                    guard FileManager.default.createFile(atPath: path, contents: nil) else {
                        print("\#(TraceFailure.prefix)" + folder, terminator: "\n")
                        let terminate: (Int32) -> Never = exit
                        terminate(1)
                    }
                }
                return active == String(id)
            }

        \#(sites.joined(separator: "\n"))
        }

        """#
    }
}
