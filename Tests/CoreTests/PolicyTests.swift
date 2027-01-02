import XCTest
@testable import Core

final class PolicyTests: XCTestCase {
    private func edit(_ path: String, _ kind: String = "logic/and", start: Int = 0, end: Int = 1) -> Mutation {
        Mutation(path: path, line: 2, column: 3, kind: kind, start: start, end: end, replacement: "a%\nb")
    }

    func testDefaultsAndAliases() throws {
        let defaults = try Options([])
        XCTAssertEqual(defaults.package, ".")
        XCTAssertFalse(defaults.version)
        XCTAssertTrue(try Options(["--version"]).version)
        XCTAssertFalse(defaults.help)
        XCTAssertFalse(defaults.dryRun)
        XCTAssertFalse(defaults.coverage)
        XCTAssertEqual(defaults.jobs, 4)
        XCTAssertEqual(defaults.timeout, 10)
        XCTAssertEqual(defaults.batchSize, 128)
        XCTAssertEqual(defaults.minimum, 0)
        XCTAssertEqual(defaults.coveredMinimum, 0)
        XCTAssertNil(defaults.baseline)
        XCTAssertTrue(Options.usage.hasPrefix("Usage: mutaswift"))
        let cli = try Options(["-h", "a=b", "--dry-run", "--workers=1", "--exec-timeout", "1.5", "--batch-size=1"])
        XCTAssertTrue(cli.help)
        XCTAssertTrue(cli.dryRun)
        XCTAssertEqual(cli.package, "a=b")
        XCTAssertEqual(cli.jobs, 1)
        XCTAssertEqual(cli.timeout, 1.5)
        XCTAssertEqual(cli.batchSize, 1)
        XCTAssertTrue(try Options(["--help"]).help)
        XCTAssertTrue(try Options(["--coverage"]).coverage)
        XCTAssertTrue(try Options(["--min-covered-msi", "0.001"]).coverage)
        XCTAssertFalse(try Options(["--min-covered-msi", "0"]).coverage)
    }

    func testBoundsAndInvalidInputs() throws {
        XCTAssertEqual(try Options(["--timeout=.001"]).timeout, 0.001)
        XCTAssertEqual(try Options(["--timeout=86400"]).timeout, 86_400)
        XCTAssertEqual(try Options(["--jobs", "256"]).jobs, 256)
        XCTAssertEqual(try Options(["--batch-size", "5"]).batchSize, 5)
        XCTAssertEqual(try Options(["--min-msi", "100"]).minimum, 100)
        XCTAssertEqual(try Options(["--min-covered-msi", "100"]).coveredMinimum, 100)
        XCTAssertEqual(try Options(["--min-msi=0"]).minimum, 0)
        for input in [
            ["--bad"], ["-"], [""], ["--help=yes"], ["--jobs"], ["--jobs="], ["--jobs=0"],
            ["--jobs", "257"], ["--jobs", "1.5"], ["--jobs=1", "--workers=2"], ["--limit=0"],
            ["--batch-size=0"], ["--timeout=0.0001"], ["--timeout=86401"], ["--timeout=nan"],
            ["--timeout=inf"], ["--min-msi", "-1"], ["--min-msi=100.01"], ["--min-covered-msi=101"],
            ["--include", "--coverage"], ["--disable="], ["--baseline=a", "--baseline=b"],
            ["--logger-github", "--json"], ["a", "b"]
        ] {
            XCTAssertThrowsError(try Options(input), "\(input)") { error in
                XCTAssertFalse(String(describing: error).isEmpty)
            }
        }
        XCTAssertThrowsError(try Options(["--unknown"])) { error in
            XCTAssertEqual(String(describing: error), "Unknown option --unknown")
        }
        XCTAssertThrowsError(try Options(["--enable"])) { error in
            XCTAssertEqual(String(describing: error), "Missing value for --enable")
        }
        XCTAssertThrowsError(try Options(["--jobs=1000"])) { error in
            XCTAssertEqual(String(describing: error), "Expected one --jobs in 1...256")
        }
    }

    func testSelectionPreservesOrderAndLimitsAfterFiltering() throws {
        let a = edit("Other")
        let b = edit("Src/A", "logic/or")
        let c = edit("Src/B")
        let d = edit("Src/C", "cmp")
        let all = [a,b,c,d]
        XCTAssertEqual(try Options([]).select(all), all)
        XCTAssertEqual(try Options(["--limit=1"]).select(all), [a])
        XCTAssertEqual(try Options(["--include", "Src", "--exclude=Src/A", "--limit=1"]).select(all), [c])
        XCTAssertEqual(try Options(["--include=Src/C", "--include=Other"]).select(all), [a,d])
        XCTAssertEqual(try Options(["--enable=logic/*", "--disable=logic/or"]).select(all), [a,c])
        XCTAssertEqual(try Options(["--enable=logic/and", "--enable=cmp"]).select(all), [a,c,d])
        XCTAssertEqual(try Options(["--enable=logic"]).select(all), [])
        XCTAssertEqual(try Options(["--disable=*"]).select(all), [])
        XCTAssertEqual(try Options(["--disable=logic/*"]).select(all), [d])
        XCTAssertEqual(try Options(["--baseline=a=b"]).baseline, "a=b")
    }

    private var rows: [ResultRow] {
        [Outcome.killed, .killed, .killed, .survived, .timeout, .invalid, .uncovered, .uncovered]
            .enumerated().map { ResultRow(mutation: edit("Src/\($0.offset)"), outcome: $0.element) }
    }

    func testScoresAndGates() throws {
        let summary = Summary(rows, coverage: true)
        XCTAssertEqual(summary.totalMutantsCount, 8)
        XCTAssertEqual(summary.killedCount, 3)
        XCTAssertEqual(summary.notCoveredCount, 2)
        XCTAssertEqual(summary.escapedCount, 1)
        XCTAssertEqual(summary.skippedCount, 1)
        XCTAssertEqual(summary.timeOutCount, 1)
        XCTAssertEqual(summary.msi, 0.375)
        XCTAssertEqual(summary.coveredCodeMsi, 0.5)
        XCTAssertEqual(Summary(rows, coverage: false).coveredCodeMsi, 0)
        XCTAssertEqual(Summary([], coverage: true).msi, 0)
        XCTAssertEqual(Summary([rows.last!], coverage: true).coveredCodeMsi, 0)
        XCTAssertEqual(Summary([rows[0]], coverage: true).coveredCodeMsi, 1)
        let sink = try FileHandle(forWritingTo: URL(fileURLWithPath: "/dev/null"))
        XCTAssertEqual(try Options([]).report(rows, output: sink), 0)
        XCTAssertEqual(try Options([]).report([], output: sink), 4)
        XCTAssertEqual(try Options(["--ignore-msi-with-no-mutations", "--min-msi=100"]).report([], output: sink), 0)
        XCTAssertEqual(try Options(["--fail-on-escaped"]).report(rows, output: sink), 4)
        XCTAssertEqual(try Options(["--fail-on-escaped"]).report([rows[0]], output: sink), 0)
        XCTAssertEqual(try Options(["--min-msi=37.5", "--min-covered-msi=50"]).report(rows, output: sink), 0)
        XCTAssertEqual(try Options(["--min-msi=37.50001"]).report(rows, output: sink), 4)
        XCTAssertEqual(try Options(["--min-covered-msi=50.00001"]).report(rows, output: sink), 4)
        XCTAssertEqual(try Options(["--min-covered-msi=100"]).report([rows[0]], output: sink), 0)
    }

    private func capture(_ descriptor: Int32, run: () throws -> Void) throws -> String {
        let pipe = Pipe()
        let saved = dup(descriptor)
        guard saved >= 0 else { throw Failure("Cannot save file descriptor") }
        defer { close(saved) }
        do {
            guard dup2(pipe.fileHandleForWriting.fileDescriptor, descriptor) >= 0 else {
                throw Failure("Cannot redirect file descriptor")
            }
            defer { dup2(saved, descriptor) }
            try run()
        }
        try pipe.fileHandleForWriting.close()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    func testVersionPrintsOneLineWithoutOpeningAProject() throws {
        let output = try capture(STDOUT_FILENO) {
            XCTAssertEqual(try Core.main(["--version", "/dev/null"]), 0)
        }
        XCTAssertNotNil(output.wholeMatch(of: /mutaswift [0-9]+\.[0-9]+\.[0-9]+\n/))
    }

    func testEmptyDiffDiagnosticIsSeparateFromReport() throws {
        func diagnostic(_ flags: [String], _ results: [ResultRow], status: Int32) throws -> String {
            try capture(STDERR_FILENO) {
                let code = try Options(flags + ["--json"]).report(results, output: .nullDevice)
                XCTAssertEqual(code, status)
            }
        }

        let diff = ["--git-diff-lines", "--git-diff-base", "origin/main"]
        let message = "No mutants were selected for the changed lines.\n"
        XCTAssertEqual(try diagnostic(diff, [], status: 4), message)
        XCTAssertEqual(try diagnostic(diff + ["--ignore-msi-with-no-mutations"], [], status: 0), message)
        XCTAssertEqual(try diagnostic([], [], status: 4), "")
        XCTAssertEqual(try diagnostic(diff, rows, status: 0), "")
    }

    func testGitHubAnnotations() throws {
        let warning = ResultRow(mutation: edit("a%,:\r\n.swift"), outcome: .survived)
        let cli = try Options(["--logger-github", "--quiet"])
        XCTAssertNil(cli.render(rows[0]))
        XCTAssertEqual(cli.render(warning), #"::warning file=a%25%2C%3A%0D%0A.swift,line=2,col=3::survived logic/and → "a%25\nb""#)
        XCTAssertEqual(try Options(["--logger-github"]).render(rows[0]), #"Src/0:2:3 killed logic/and → "a%\nb""#)
        XCTAssertEqual(try Options([]).render(warning), #"a%25,:%0D%0A.swift:2:3 survived logic/and → "a%\nb""#)
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testReports() throws {
        let dir = try directory()
        func capture(_ args: [String]) throws -> String {
            let pipe = Pipe()
            let status = try Options(args).report(rows, output: pipe.fileHandleForWriting, directory: dir)
            XCTAssertEqual(status, 0)
            try pipe.fileHandleForWriting.close()
            return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        let text = try capture(["--quiet", "--coverage"])
        XCTAssertEqual(text, """
        Src/3:2:3 survived logic/and → "a%\\nb"
        8 total, 3 killed, 1 survived, 2 uncovered, 1 invalid, 1 timed out
        MSI 37.50%, covered MSI 50.00%

        """)
        let json = try capture(["--coverage", "--json", "--logger-summary-json"])
        XCTAssertTrue(json.hasSuffix("\n"))
        XCTAssertTrue(json.hasPrefix(#"{"results":[{"mutation":{"column":3"#))
        XCTAssertTrue(json.contains("Src/0"))
        struct Document: Decodable {
            let summary: Summary
            let results: [ResultRow]
        }
        let decoded = try JSONDecoder().decode(Document.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.results.map(\.mutation), rows.map(\.mutation))
        XCTAssertEqual(decoded.results.map(\.outcome), rows.map(\.outcome))
        XCTAssertEqual(decoded.summary.msi, 0.375)
        let summary = try Data(contentsOf: dir.appendingPathComponent("mutaswift-summary.json"))
        XCTAssertEqual(try JSONDecoder().decode(Summary.self, from: summary).coveredCodeMsi, 0.5)
    }

    func testBaseline() throws {
        let sink = try FileHandle(forWritingTo: URL(fileURLWithPath: "/dev/null"))
        let dir = try directory()
        let source = dir.appendingPathComponent("Demo.swift")
        try Data("12".utf8).write(to: source)
        let old = ResultRow(mutation: edit(source.path), outcome: .survived)
        let new = ResultRow(mutation: edit(source.path, "different"), outcome: .survived)
        func run(_ args: [String], _ results: [ResultRow]) throws -> Int32 {
            try Options(args).report(results, output: sink, directory: dir)
        }
        let read = ["--baseline", "mutaswift-baseline.json"]
        let write = ["--update-baseline"]
        XCTAssertThrowsError(try run(read, [old]))
        XCTAssertThrowsError(try run(write + ["--baseline", source.path], [old]))
        XCTAssertEqual(try Data(contentsOf: source), Data("12".utf8))
        let collision = ["--baseline", "./mutaswift-summary.json", "--logger-summary-json"]
        XCTAssertThrowsError(try run(collision + write, [old]))
        XCTAssertEqual(try run(write, [old, rows[0]]), 0)
        XCTAssertEqual(try run(read, [old]), 0)
        XCTAssertEqual(try run(read + ["--fail-on-escaped"], [old]), 4)
        XCTAssertEqual(try run(read, [old,new]), 4)
        XCTAssertEqual(try run(read, [rows[0]]), 0)
        XCTAssertEqual(try run(read + ["--fail-on-escaped"], [rows[0]]), 0)
        XCTAssertEqual(try run(read + ["--min-msi=1"], [old]), 4)
        try Data("22".utf8).write(to: source)
        XCTAssertEqual(try run(read, [old]), 4)
        let custom = ["--baseline", "custom.json"]
        XCTAssertEqual(try run(write + custom + ["--fail-on-escaped"], [old,new]), 4)
        XCTAssertEqual(try run(custom, [old,new]), 0)
        for (start, end) in [(-1,1), (2,1), (1,3)] {
            let invalid = ResultRow(mutation: edit(source.path, start: start, end: end), outcome: .survived)
            XCTAssertThrowsError(try run(write, [invalid]))
        }
        let eof = ResultRow(mutation: edit(source.path, start: 2, end: 2), outcome: .survived)
        XCTAssertEqual(try run(write, [eof]), 0)
    }
}

extension PolicyTests {
    func testReplayAndCodeQuality() throws {
        let mutation = edit("Example.swift", "arithmetic")
        XCTAssertEqual(mutation.id, "Example.swift@0-1:arithmetic:YSUKYg==")
        let replay = ["--run-mutant-id", mutation.id]
        XCTAssertEqual(try Options(replay).select([edit("B"),mutation]), [mutation])
        let other = edit("B")
        let multiple = try Options(replay + ["--run-mutant-id", other.id])
        XCTAssertEqual(try multiple.select([other, mutation]), [other, mutation])
        XCTAssertThrowsError(try multiple.select([mutation]))
        for args in [replay + replay,replay + ["--update-baseline"],replay + ["--git-diff-lines"]] {
            XCTAssertThrowsError(try Options(args).select([mutation]))
        }
        XCTAssertThrowsError(try Options(replay).select([edit("A")]))
        let dir = try directory()
        let sink = try FileHandle(forWritingTo: URL(fileURLWithPath: "/dev/null"))
        let cli = try Options(["--logger-gitlab"])
        let results = [ResultRow(mutation: mutation, outcome: .survived), rows[0]]
        XCTAssertEqual(try cli.report(results, output: sink, directory: dir), 0)
        let data = try Data(contentsOf: dir.appendingPathComponent("mutaswift-gitlab.json"))
        let issues = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String:Any]])
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?["fingerprint"] as? String, mutation.id)
        XCTAssertEqual(issues.first?["check_name"] as? String, "arithmetic")
        XCTAssertEqual(issues.first?["severity"] as? String, "major")
        XCTAssertEqual(issues.first?["description"] as? String, "Survived arithmetic → a%\nb")
        let whereFound = try XCTUnwrap(issues.first?["location"] as? [String:Any])
        XCTAssertEqual(whereFound["path"] as? String, "Example.swift")
        XCTAssertEqual(whereFound["lines"] as? [String:Int], ["begin":2])
    }
}
