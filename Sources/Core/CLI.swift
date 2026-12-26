import Foundation

public func main(_ args: [String]) throws -> Int32 {
    let options = try Options(args)
    if options.version {
        FileHandle.standardOutput.write(Data("mutaswift 0.1.2\n".utf8))
        return 0
    }
    if options.help {
        FileHandle.standardOutput.write(Data((Options.usage + "\n").utf8))
        return 0
    }
    guard FileManager.default.changeCurrentDirectoryPath(options.package),
          FileManager.default.fileExists(atPath: "Package.swift") else {
        throw Failure("Expected a Swift package at " + options.package)
    }
    let project = Project(root: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    let edits = try options.select(project.mutations(exhaustive: options.exhaustive, extended: options.extended))
    if options.dryRun {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        FileHandle.standardOutput.write(try encoder.encode(edits))
        return 0
    }
    let rows = try project.isolated { try Runner(project: $0, options: options).run(edits) }
    return try options.report(rows)
}
