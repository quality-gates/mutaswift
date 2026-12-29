import Foundation

struct UsageError: Error, CustomStringConvertible {
    let description: String

    init(_ message: String) {
        description = message
    }
}

enum Flag: String {
    case perTest = "--per-test"
    case extended = "--extended"
    case exhaustive = "--exhaustive"
    case version = "--version"
    case help = "--help"
    case dryRun = "--dry-run"
    case coverage = "--coverage"
    case json = "--json"
    case quiet = "--quiet"
    case gitlab = "--logger-gitlab"
    case github = "--logger-github"
    case summary = "--logger-summary-json"
    case diff = "--git-diff-lines"
    case update = "--update-baseline"
    case strict = "--fail-on-escaped"
    case allowEmpty = "--ignore-msi-with-no-mutations"
}

enum Parameter: String {
    case project = "--project"
    case workspace = "--workspace"
    case scheme = "--scheme"
    case destination = "--destination"
    case configuration = "--configuration"
    case testPlan = "--test-plan"
    case sourceRoot = "--source-root"
    case jobs = "--jobs"
    case timeout = "--timeout"
    case batch = "--batch-size"
    case mutant = "--run-mutant-id"
    case limit = "--limit"
    case enable = "--enable"
    case disable = "--disable"
    case include = "--include"
    case exclude = "--exclude"
    case msi = "--min-msi"
    case covered = "--min-covered-msi"
    case base = "--git-diff-base"
    case baseline = "--baseline"
}

struct Arguments {
    var flags: Set<Flag> = []
    var values: [Parameter: [String]] = [:]
    var package: String?

    mutating func parse(_ args: [String]) throws {
        var remaining = args[...]
        while let arg = remaining.popFirst() {
            if arg.hasPrefix("-") {
                try option(arg, remaining: &remaining)
            } else {
                guard package == nil, !arg.isEmpty else { throw UsageError("Expected one project root") }
                package = arg
            }
        }
    }

    mutating func option(_ arg: String, remaining: inout ArraySlice<String>) throws {
        let parts = arg.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let aliases = ["-h": "--help", "--workers": "--jobs", "--exec-timeout": "--timeout"]
        let name = aliases[String(parts[0])] ?? String(parts[0])
        if let flag = Flag(rawValue: name), parts.count == 1 {
            flags.insert(flag)
            return
        }
        guard let key = Parameter(rawValue: name) else { throw UsageError("Unknown option \(arg)") }
        let value = parts.count == 2 ? String(parts[1]) : remaining.popFirst()
        guard let value, !value.isEmpty, !value.hasPrefix("-") else { throw UsageError("Missing value for \(name)") }
        values[key, default: []].append(value)
    }

    func number<T: LosslessStringConvertible & Comparable>(_ key: Parameter, _ fallback: T,
                                                         _ range: ClosedRange<T>) throws -> T {
        guard let items = values[key] else { return fallback }
        guard items.count == 1, let number = T(items[0]), range.contains(number) else {
            throw UsageError("Expected one \(key.rawValue) in \(range)")
        }
        return number
    }
}

struct Options {
    static let usage = """
    Usage: mutaswift [options] [root-directory]
      --project PATH | --workspace PATH   Xcode container relative to root
      --scheme NAME              Xcode scheme with tests
      --destination SPEC         xcodebuild destination, e.g. platform=macOS
      --configuration NAME       Override the scheme build configuration
      --test-plan NAME           Select an Xcode test plan
      --source-root PATH         Production directory relative to root (repeatable)
      --per-test                 Profile individual macOS XCTest cases and select covering tests
      --extended                 Add more Swift edits, including declaration changes
      --exhaustive               Expand comparisons, arithmetic, bitwise and integer constants
      --dry-run                  List selected edits as JSON without running tests
      --coverage                 Track unexecuted edits separately
      --jobs N                   Parallel test workers (--workers)
      --timeout SECONDS          Per test command (SwiftPM 10s, Xcode 300s)
      --batch-size N             Maximum edits compiled together
      --enable NAME | --disable NAME    Filter operators, trailing * matches a prefix
      --include PATH | --exclude PATH   Filter by root-relative path prefix
      --git-diff-lines           Select edits spanning tracked changes since the merge base
                                 Includes whitespace changes and both neighbours of deletions
                                 Renames count as additions. Untracked files are ignored.
      --git-diff-base REF        Compare against REF (default origin/HEAD or master)
      --run-mutant-id ID         Replay a JSON id (repeat for distinct edits)
      --limit N                  Run the first N selected edits
      --min-msi PERCENT          Require this score across all edits
      --min-covered-msi PERCENT  Require this score over covered edits
      --fail-on-escaped          Fail on any survivor
      --ignore-msi-with-no-mutations    Allow an empty selection
      --baseline FILE            Fail on survivors absent from this snapshot
      --update-baseline          Save survivors to FILE or mutaswift-baseline.json
      --json                     Print JSON results instead of text
      --quiet                    Show only survivors and totals in text
      --logger-gitlab            Write mutaswift-gitlab.json for Code Quality
      --logger-github            Annotate survivors in GitHub Actions
      --logger-summary-json      Write mutaswift-summary.json
      --version                  Show the mutaswift version
      --help, -h                 Show this help
    """

    let xcode: XcodePlan?
    let args: Arguments
    let jobs: Int
    let timeout: Double
    let batchSize: Int
    let minimum: Double
    let coveredMinimum: Double
    let baseline: String?
    private let limit: Int

    var perTest: Bool { args.flags.contains(.perTest) }
    var extended: Bool { args.flags.contains(.extended) }
    var exhaustive: Bool { args.flags.contains(.exhaustive) }
    var version: Bool { args.flags.contains(.version) }
    var help: Bool { args.flags.contains(.help) }
    var dryRun: Bool { args.flags.contains(.dryRun) }
    var coverage: Bool { perTest || args.flags.contains(.coverage) || coveredMinimum > 0 }
    let package: String

    init(_ arguments: [String]) throws {
        var parsed = Arguments()
        try parsed.parse(arguments)
        package = parsed.package ?? "."
        args = parsed
        xcode = try XcodePlan(parsed)
        jobs = try parsed.number(.jobs, 4, 1...256)
        timeout = try parsed.number(.timeout, xcode == nil ? 10 : 300, 0.001...86_400)
        batchSize = try parsed.number(.batch, 128, 1...Int.max)
        limit = try parsed.number(.limit, Int.max, 1...Int.max)
        minimum = try parsed.number(.msi, 0, 0...100)
        coveredMinimum = try parsed.number(.covered, 0, 0...100)
        baseline = parsed.values[.baseline]?.first
        if parsed.flags.isSuperset(of: [.json, .github]) { throw UsageError("Choose --json or --logger-github") }
        if let refs = parsed.values[.base], refs.count > 1 { throw UsageError("Expected one --git-diff-base") }
        if let files = parsed.values[.baseline], files.count > 1 { throw UsageError("Expected one --baseline") }
    }

    private func replay(_ ids: [String], in selected: some Sequence<Mutation>) throws -> [Mutation] {
        let requested = Set(ids)
        let matches = selected.filter { requested.contains($0.id) }
        guard ids.count == requested.count, matches.count == requested.count else {
            throw UsageError("Expected distinct matching mutant IDs")
        }
        if args.flags.contains(.diff) || args.flags.contains(.update) {
            throw UsageError("Replay runs cannot filter a diff or update baselines")
        }
        return matches
    }

    func select(_ mutations: [Mutation]) throws -> [Mutation] {
        let included = args.values[.include] ?? []
        let excluded = args.values[.exclude] ?? []
        let enabled = args.values[.enable] ?? []
        let disabled = args.values[.disable] ?? []
        let selected = mutations.lazy.filter { edit in
            (included.isEmpty || included.contains(where: edit.path.hasPrefix))
                && !excluded.contains(where: edit.path.hasPrefix)
                && (enabled.isEmpty || matches(edit.kind, enabled))
                && !matches(edit.kind, disabled)
        }
        if let ids = args.values[.mutant] { return try replay(ids, in: selected) }
        if args.flags.contains(.diff) {
            let changes = GitChanges(root: URL(fileURLWithPath: "."))
            return Array(try changes.filter(Array(selected), base: args.values[.base]?.first).prefix(limit))
        }
        return Array(selected.prefix(limit))
    }
}

func matches(_ kind: String, _ patterns: [String]) -> Bool {
    patterns.contains { $0.hasSuffix("*") ? kind.hasPrefix($0.dropLast()) : $0 == kind }
}
