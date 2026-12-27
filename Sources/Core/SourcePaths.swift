import Foundation

extension Project {
    func validate(_ plan: XcodePlan?) throws {
        guard let plan else {
            guard FileManager.default.fileExists(atPath: "Package.swift") else {
                throw Failure("Expected Package.swift or --project or --workspace")
            }
            return
        }
        let container = try local(plan.path)
        let file = plan.path.hasSuffix(".xcodeproj") ? "project.pbxproj" : "contents.xcworkspacedata"
        guard FileManager.default.fileExists(atPath: container.appendingPathComponent(file).path) else {
            throw Failure("Cannot find Xcode container " + plan.path)
        }
    }

    func paths(_ options: Options) throws -> [String] {
        let roots = options.args.values[.sourceRoot] ?? []
        if roots.isEmpty {
            return try options.xcode == nil ? swiftFiles(in: "Sources") : swiftFiles(in: "", automatic: true)
        }
        var files = Set<String>()
        for path in roots {
            guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
                throw UsageError("Expected --source-root inside the project")
            }
            let parts = path.split(separator: "/").filter { $0 != "." }
            files.formUnion(try swiftFiles(in: parts.joined(separator: "/")))
        }
        return files.sorted()
    }

    func selected(_ paths: [String], _ options: Options) throws -> [Mutation] {
        let includes = options.args.values[.include] ?? []
        let excludes = options.args.values[.exclude] ?? []
        let selected = paths.filter { path in
            (includes.isEmpty || includes.contains(where: path.hasPrefix)) && !excludes.contains(where: path.hasPrefix)
        }
        let edits = try selected.flatMap {
            try discover(read($0), path: $0, exhaustive: options.exhaustive, extended: options.extended)
        }
        return try options.select(edits)
    }
}
