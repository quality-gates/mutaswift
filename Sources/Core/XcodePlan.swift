import Foundation

struct XcodePlan {
    let path: String
    let scheme: String
    let destination: String
    let testPlan: String?
    let configuration: String?

    init?(_ args: Arguments) throws {
        let project = try args.single(.project)
        let workspace = try args.single(.workspace)
        let scheme = try args.single(.scheme)
        let destination = try args.single(.destination)
        configuration = try args.single(.configuration)
        testPlan = try args.single(.testPlan)
        guard let container = project ?? workspace else {
            if [scheme, destination, configuration, testPlan].contains(where: { $0 != nil }) {
                throw UsageError("Specify --project or --workspace for Xcode options")
            }
            return nil
        }
        guard project == nil || workspace == nil, let scheme, let destination else {
            throw UsageError("Choose one --project or --workspace and provide --scheme and --destination")
        }
        path = try Self.relative(container, suffix: project == nil ? ".xcworkspace" : ".xcodeproj")
        self.scheme = scheme
        self.destination = destination
        try validate(args)
    }

    private static func relative(_ container: String, suffix: String) throws -> String {
        let parts = container.split(separator: "/").filter { $0 != "." }
        guard !container.hasPrefix("/"), !parts.contains(".."), parts.last?.hasSuffix(suffix) == true else {
            throw UsageError("Expected an Xcode container relative to the project root")
        }
        return parts.joined(separator: "/")
    }

    private func validate(_ args: Arguments) throws {
        if args.flags.contains(.perTest) || args.values[.batch] != nil || args.values[.jobs] != nil {
            throw UsageError("Xcode runs one edit at a time. Omit --per-test, --jobs and --batch-size")
        }
    }

    func arguments(data: URL, result: URL) -> [String] {
        let flag = path.hasSuffix(".xcodeproj") ? "-project" : "-workspace"
        var args = ["xcodebuild", "test", flag, path, "-scheme", scheme, "-destination", destination,
                    "-derivedDataPath", data.path, "-resultBundlePath", result.path,
                    "-parallel-testing-enabled", "NO", "-enableCodeCoverage", "YES", "-quiet"]
        if let testPlan { args += ["-testPlan", testPlan] }
        if let configuration { args += ["-configuration", configuration] }
        return args
    }
}

extension Arguments {
    func single(_ key: Parameter) throws -> String? {
        guard let items = values[key] else { return nil }
        guard items.count == 1 else { throw UsageError("Expected one " + key.rawValue) }
        return items.first
    }
}
