import Foundation

public func main(_ args: [String]) throws -> Int32 {
    let options = try Options(args)
    if options.version {
        FileHandle.standardOutput.write(Data("mutaswift 0.2.0\n".utf8))
        return 0
    }
    if options.help {
        FileHandle.standardOutput.write(Data((Options.usage + "\n").utf8))
        return 0
    }
    guard FileManager.default.changeCurrentDirectoryPath(options.package) else {
        throw Failure("Cannot open project root " + options.package)
    }
    let project = Project(root: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    try project.validate(options.xcode)
    let paths = try project.paths(options)
    if options.dryRun {
        let edits = try project.selected(paths, options)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        FileHandle.standardOutput.write(try encoder.encode(edits))
        return 0
    }
    if let plan = options.xcode {
        let rows = try project.isolated(xcode: true) { copy in
            let runner = XcodeRunner(project: copy, plan: plan, timeout: options.timeout) { args, seconds in
                try Command(root: copy.root, arguments: args).run(seconds, json: args.first == "xcrun")
            }
            let coverage = try runner.baseline(coverage: options.coverage)
            guard !coverage.sources.isEmpty else {
                throw Failure("No production Swift files in Xcode coverage. Check the scheme and project root.")
            }
            let edits = try copy.selected(paths.filter(coverage.sources.contains), options)
            return try runner.run(edits, coverage: coverage)
        }
        return try options.report(rows)
    }
    let edits = try project.selected(paths, options)
    let rows = try project.isolated { try Runner(project: $0, options: options).run(edits) }
    return try options.report(rows)
}
