import Foundation

struct TestSelection {
    let command: Command
    let names: [String]

    init?(commands: [Command], output: String) {
        guard commands.count == 1, let command = commands.first,
              command.arguments.count == 2, command.arguments.last?.hasSuffix(".xctest") == true else {
            return nil
        }
        let pattern = /Test Case '-\[([^ ]+) ([^\]]+)\]' started\./
        let tests = output.matches(of: pattern).map { "\($0.1)/\($0.2)" }
        let counts = output.matches(of: /Executed (\d+) tests?,/).compactMap { Int($0.1) }
        guard !tests.isEmpty, counts.last == tests.count, Set(tests).count == tests.count else { return nil }
        self.command = command
        names = tests
    }

    func select(_ tests: [String], timeout: Double) -> Suite {
        var args = command.arguments
        args.insert(contentsOf: ["-XCTest", tests.joined(separator: ",")], at: 1)
        return Suite(commands: [Command(root: command.root, arguments: args)], timeout: timeout)
    }

    func profile(in directory: URL, timeout: Double) throws -> [Int: Suite] {
        var cases = [Int: [String]]()
        for (index, test) in names.enumerated() {
            let trace = directory.appendingPathComponent("test-\(index)")
            try FileManager.default.createDirectory(at: trace, withIntermediateDirectories: false)
            let suite = select([test], timeout: timeout)
            let output = try suite.baseline(["MUTASWIFT_TRACE": trace.path])
            guard TestSelection(commands: [command], output: output)?.names == [test] else { return [:] }
            for path in try FileManager.default.contentsOfDirectory(atPath: trace.path) {
                if let id = Int(path) { cases[id, default: []].append(test) }
            }
        }
        return cases.mapValues { select($0, timeout: timeout) }
    }
}
