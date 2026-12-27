import Foundation

struct XcodeSummary: Decodable {
    let passedTests: Int
    let failedTests: Int
    let result: String

    func outcome(_ status: Int32) throws -> Outcome {
        if status == 0, result == "Passed", passedTests > 0, failedTests == 0 { return .survived }
        if status == 65, result == "Failed", failedTests > 0 { return .killed }
        throw Failure("Xcode did not report a completed test run with executed tests")
    }
}

struct XcodeBuild: Decodable {
    struct Issue: Decodable { let issueType: String }
    let errors: [Issue]

    var rejectedSource: Bool {
        errors.contains { $0.issueType == "Swift Compiler Error" }
    }
}

struct XcodeRunner {
    let project: Project
    let plan: XcodePlan
    let timeout: Double
    let execute: ([String], Double) throws -> Execution

    func run(_ edits: [Mutation], coverage: XcodeCoverage) throws -> [ResultRow] {
        try edits.map { edit in
            let outcome = try coverage.skips(edit) ? Outcome.uncovered : mutate(edit)
            return ResultRow(mutation: edit, outcome: outcome)
        }
    }

    func baseline(coverage: Bool) throws -> XcodeCoverage {
        try test { result, bundle in
            guard result.status == 0 else { throw Failure("Xcode baseline failed.\n" + result.output) }
            let summary: XcodeSummary = try read(["xcresulttool", "get", "test-results", "summary", "--path", bundle])
            _ = try summary.outcome(0)
            let report: XcodeCoverage.Report = try read(["xccov", "view", "--report", "--json", bundle])
            let lines: [String: [XcodeCoverage.Line]] = coverage
                ? try read(["xccov", "view", "--archive", "--json", bundle]) : [:]
            return XcodeCoverage(root: project.root, report: report, archive: lines)
        }
    }

    private func mutate(_ edit: Mutation) throws -> Outcome {
        let file = try project.local(edit.path)
        let original = try Data(contentsOf: file)
        guard edit.start >= 0, edit.start < edit.end, edit.end <= original.count else {
            throw Failure("Invalid edit range in " + edit.path)
        }
        var data = original
        data.replaceSubrange(edit.start..<edit.end, with: edit.replacement.utf8)
        try data.write(to: file, options: .atomic)
        let outcome = Result { try test(classify) }
        try original.write(to: file, options: .atomic)
        return try outcome.get()
    }

    private func classify(_ result: Execution, _ bundle: String) throws -> Outcome {
        guard let status = result.status else { return .timeout }
        guard !result.signaled, status == 0 || status == 65 else { throw Failure(result.output) }
        if status == 65 {
            let build: XcodeBuild = try read(["xcresulttool", "get", "build-results", "--path", bundle])
            if build.rejectedSource { return .invalid }
        }
        let summary: XcodeSummary = try read(["xcresulttool", "get", "test-results", "summary", "--path", bundle])
        return try summary.outcome(status)
    }

    private func test<T>(_ assess: (Execution, String) throws -> T) throws -> T {
        let data = project.root.appendingPathComponent(".mutaswift-data")
        let bundle = project.root.appendingPathComponent(UUID().uuidString + ".xcresult")
        defer { try? FileManager.default.removeItem(at: bundle) }
        let result = try execute(plan.arguments(data: data, result: bundle), timeout)
        return try assess(result, bundle.path)
    }

    private func read<T: Decodable>(_ arguments: [String]) throws -> T {
        let output = try execute(["xcrun"] + arguments, 120).checked()
        return try JSONDecoder().decode(T.self, from: Data(output.utf8))
    }
}
