import Foundation

struct Suite: Sendable {
    let commands: [Command]
    let timeout: Double

    func baseline(_ env: [String: String] = [:]) throws {
        var output = ""
        for command in commands { output.append(try command.run(timeout, env: env).checked()) }
        guard output.range(of: #"(Executed|with) [1-9][0-9]* tests?\b"#, options: .regularExpression) != nil else {
            throw Failure("No passing tests detected\n" + output)
        }
    }

    func outcome(_ id: Int) throws -> Outcome {
        for command in commands {
            let run = try command.run(timeout, env: ["MUTASWIFT_ID": String(id)])
            guard let status = run.status else { return .timeout }
            if status != 0 { return .killed }
        }
        return .survived
    }
}

private final class Rows: @unchecked Sendable {
    private let lock = NSLock()
    private var results = [Int: Result<ResultRow, Error>]()

    func insert(_ result: Result<ResultRow, Error>, for id: Int) {
        lock.withLock { results[id] = result }
    }

    func sorted() throws -> [ResultRow] {
        try results.sorted { $0.key < $1.key }.map { try $0.value.get() }
    }
}

struct Runner {
    let project: Project
    let options: Options

    func build() throws -> Execution {
        var arguments = ["swift", "build", "--build-tests"]
        #if os(macOS)
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("mutaswift/ModuleCache")
        arguments += ["--build-system", "native", "--disable-index-store",
                      "-Xswiftc", "-module-cache-path", "-Xswiftc", cache.path]
        #endif
        return try Command(root: project.root, arguments: arguments).run(300)
    }

    func run(_ mutations: [Mutation]) throws -> [ResultRow] {
        if mutations.isEmpty { return [] }
        _ = try build().checked()
        let suite = Suite(commands: try project.testCommands(), timeout: options.timeout)
        try suite.baseline()
        let edits = mutations.enumerated().map { Edit(id: $0.offset, mutation: $0.element) }
        return try stride(from: 0, to: edits.count, by: options.batchSize).flatMap {
            try batch(Array(edits[$0...].prefix(options.batchSize)), suite)
        }
    }

    func batch(_ edits: [Edit], _ suite: Suite) throws -> [ResultRow] {
        if let rows = try attempt(edits, suite) { return rows }
        if edits.count == 1 { return [ResultRow(mutation: edits[0].mutation, outcome: .invalid)] }
        let middle = edits.count / 2
        var left = try batch(Array(edits.prefix(middle)), suite)
        left.append(contentsOf: try batch(Array(edits.dropFirst(middle)), suite))
        return left
    }

    private func attempt(_ edits: [Edit], _ suite: Suite) throws -> [ResultRow]? {
        var originals = [URL: Data]()
        defer {
            for (file, data) in originals { try? data.write(to: file, options: .atomic) }
        }
        for (path, group) in Dictionary(grouping: edits, by: { $0.mutation.path }) {
            let url = project.root.appendingPathComponent(path)
            let data = try Data(contentsOf: url)
            originals[url] = data
            let source = Schema(bytes: Array(data), edits: group).render()
            try source.write(to: url, atomically: true, encoding: .utf8)
        }
        let result = try build()
        if result.status == nil { throw Failure("Build timed out") }
        if result.status != 0 { return nil }
        let trace = project.root.appendingPathComponent(".trace-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: trace, withIntermediateDirectories: false)
        do {
            try suite.baseline(options.coverage ? ["MUTASWIFT_TRACE": trace.path] : [:])
        } catch { return nil }
        let hits = try FileManager.default.contentsOfDirectory(atPath: trace.path).compactMap(Int.init)
        return try evaluate(edits, suite, covered: options.coverage ? Set(hits) : nil)
    }

    func evaluate(_ edits: [Edit], _ suite: Suite, covered: Set<Int>?) throws -> [ResultRow] {
        let rows = Rows()
        let jobs = min(options.jobs, edits.count)
        DispatchQueue.concurrentPerform(iterations: jobs) { worker in
            for index in stride(from: worker, to: edits.count, by: jobs) {
                let edit = edits[index]
                rows.insert(Result {
                    let skip = covered?.contains(edit.id) == false
                    let outcome = try skip ? Outcome.uncovered : suite.outcome(edit.id)
                    return ResultRow(mutation: edit.mutation, outcome: outcome)
                }, for: edit.id)
            }
        }
        return try rows.sorted()
    }
}
