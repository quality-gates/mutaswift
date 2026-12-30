import Foundation

struct Edit: Sendable {
    let id: Int
    let mutation: Mutation
}

struct Schema {
    let bytes: [UInt8]
    let edits: [Edit]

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
            output += "(__mutaswiftHit(\(edit.id)) ? (\(site.replacement)) : ("
            cursor = site.start
            ends.append(site.end)
        }
        for end in ends.reversed() {
            output.append(slice(cursor, end) + "))")
            cursor = end
        }
        return "\(output)\(slice(cursor, bytes.count))\(Self.probe)"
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
