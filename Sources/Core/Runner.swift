import Foundation

struct Suite: Sendable {
    let commands: [Command]
    let timeout: Double

    @discardableResult
    func baseline(_ env: [String: String] = [:]) throws -> String {
        var text = ""
        for command in commands {
            let result = try command.run(timeout, env: env)
            guard result.status == 0, executed(result.output) else {
                throw Failure("Expected a passing test suite. Run swift test to inspect failures.")
            }
            text.append(result.output)
        }
        return text
    }

    private func executed(_ output: String) -> Bool {
        let summary = #"(Executed|Test run with) [1-9][0-9]* tests?\b"#
        return output.range(of: summary, options: .regularExpression) != nil
    }

    func outcome(_ id: Int) throws -> Outcome {
        for command in commands {
            let run = try command.run(timeout, env: ["MUTASWIFT_ID": String(id)])
            guard let status = run.status else { return .timeout }
            if run.signaled {
                guard [SIGILL, SIGTRAP, SIGABRT, SIGFPE, SIGBUS, SIGSEGV].contains(status) else {
                    throw Failure("Test process interrupted by signal \(status)")
                }
                return .killed
            }
            guard executed(run.output) else {
                throw Failure("Missing test results for mutant \(id) (exit \(status))")
            }
            if status != 0 { return .killed }
        }
        return .survived
    }
}

private final class Rows: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: ArraySlice<Edit>
    private var results = [Int: Result<ResultRow, Error>]()

    init(_ edits: [Edit]) { pending = edits[...] }

    func next() -> Edit? { lock.withLock { pending.popFirst() } }

    func insert(_ result: Result<ResultRow, Error>, for id: Int) {
        lock.withLock { results[id] = result }
    }

    func sorted() throws -> [ResultRow] {
        try results.sorted { $0.key < $1.key }.map { try $0.value.get() }
    }
}

private extension Edit {
    static let expressions = Set([
        "extended.condition.negate", "extended.empty", "extended.cancelled", "extended.assignment.remove",
        "extended.integer.boundary", "extended.float.boundary",
        "extended.optional.none", "extended.bypass", "extended.text"
    ]).union(DefaultCatalog.expressions.map { "extended." + $0 })

    var batchable: Bool {
        !mutation.kind.hasPrefix("extended.") || Self.expressions.contains(mutation.kind)
    }
}

enum Attempt {
    case completed([ResultRow])
    case rejected(Set<Int>)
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
        return try Self.execute(edits, limit: options.batchSize, batch: { try batch($0, suite) },
                                individual: { try individual($0, suite) })
    }

    static func execute(_ edits: [Edit], limit: Int, batch: ([Edit]) throws -> [ResultRow],
                        individual: (Edit) throws -> ResultRow) throws -> [ResultRow] {
        try stride(from: 0, to: edits.count, by: limit).flatMap { start -> [ResultRow] in
            let group = edits[start...].prefix(limit)
            let expressions = group.filter(\.batchable)
            if expressions.isEmpty { return try group.map(individual) }
            var results = try batch(expressions)[...]
            return try group.map { edit in
                if !edit.batchable { return try individual(edit) }
                guard let row = results.popFirst() else { throw Failure("Missing batch result") }
                return row
            }
        }
    }

    func batch(_ edits: [Edit], _ suite: Suite) throws -> [ResultRow] {
        try Self.divide(edits, attempt: { try attempt($0, suite) }, single: { edit in
            if edit.mutation.kind.hasPrefix("extended.") { return try individual(edit, suite) }
            return ResultRow(mutation: edit.mutation, outcome: .invalid)
        })
    }

    /// Compiler errors only choose how to split a rejected batch. Every edit still compiles in a batch or fails alone.
    static func divide(_ edits: [Edit], attempt: ([Edit]) throws -> Attempt,
                       single: (Edit) throws -> ResultRow) throws -> [ResultRow] {
        let suspects: Set<Int>
        switch try attempt(edits) {
        case .completed(let rows): return rows
        case .rejected(let ids): suspects = ids
        }
        if edits.count < 2 { return try edits.map(single) }
        let accused = edits.filter { suspects.contains($0.id) }
        let parts: [[Edit]]
        if accused.isEmpty || accused.count == edits.count {
            let middle = edits.count / 2
            parts = [Array(edits.prefix(middle)), Array(edits.dropFirst(middle))]
        } else {
            parts = [edits.filter { !suspects.contains($0.id) }] + accused.map { [$0] }
        }
        let rows = try parts.flatMap { part in
            try zip(part, divide(part, attempt: attempt, single: single)).map { ($0.id, $1) }
        }
        return rows.sorted { $0.0 < $1.0 }.map(\.1)
    }

    private func individual(_ edit: Edit, _ suite: Suite) throws -> ResultRow {
        let site = edit.mutation
        let file = try project.local(site.path)
        let original = try Data(contentsOf: file)
        var data = original
        data.replaceSubrange(site.start..<site.end, with: site.replacement.utf8)
        try data.write(to: file, options: .atomic)
        let result = try build()
        guard let status = result.status else { throw Failure("Build timed out") }
        let outcome = try status == 0 ? suite.outcome(edit.id) : Outcome.invalid
        try original.write(to: file, options: .atomic)
        return ResultRow(mutation: site, outcome: outcome)
    }

    private func attempt(_ edits: [Edit], _ suite: Suite) throws -> Attempt {
        var originals = [URL: Data]()
        var renderings = [String: Rendering]()
        for (path, group) in Dictionary(grouping: edits, by: { $0.mutation.path }) {
            let url = try project.local(path)
            let data = try Data(contentsOf: url)
            originals[url] = data
            let rendering = Schema(bytes: Array(data), edits: group).render()
            renderings[path] = rendering
            try rendering.source.write(to: url, atomically: true, encoding: .utf8)
        }
        let result = try test(edits, suite, renderings)
        for (file, data) in originals { try data.write(to: file, options: .atomic) }
        return result
    }

    private func test(_ edits: [Edit], _ suite: Suite, _ renderings: [String: Rendering]) throws -> Attempt {
        let result = try build()
        if result.status == nil { throw Failure("Build timed out") }
        if result.status != 0 { return .rejected(Diagnostics(result.output).edits(in: renderings)) }
        let trace = project.root.appendingPathComponent(".trace-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: trace, withIntermediateDirectories: false)
        let output: String
        do {
            output = try suite.baseline(options.coverage ? ["MUTASWIFT_TRACE": trace.path] : [:])
        } catch { return .rejected([]) }
        let hits = try FileManager.default.contentsOfDirectory(atPath: trace.path).compactMap(Int.init)
        let mapping = selection(suite, output, trace)
        return .completed(try evaluate(edits, suite, covered: options.coverage ? Set(hits) : nil, mapping: mapping))
    }

    private func selection(_ suite: Suite, _ output: String, _ trace: URL) -> [Int: Suite] {
        guard options.perTest, let tests = TestSelection(commands: suite.commands, output: output) else { return [:] }
        return (try? tests.profile(in: trace, timeout: suite.timeout)) ?? [:]
    }

    func evaluate(_ edits: [Edit], _ suite: Suite, covered: Set<Int>?, mapping: [Int: Suite] = [:]) throws -> [ResultRow] {
        let rows = Rows(edits)
        DispatchQueue.concurrentPerform(iterations: min(options.jobs, edits.count)) { _ in
            while let edit = rows.next() {
                rows.insert(Result {
                    let skip = covered?.contains(edit.id) == false
                    let outcome = try skip ? Outcome.uncovered : (mapping[edit.id] ?? suite).outcome(edit.id)
                    return ResultRow(mutation: edit.mutation, outcome: outcome)
                }, for: edit.id)
            }
        }
        return try rows.sorted()
    }
}
