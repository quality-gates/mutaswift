import Foundation

struct Project {
    let root: URL
    private var files: FileManager { .default }

    func local(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        let target = root.resolvingSymlinksInPath().appendingPathComponent(path)
        guard url.resolvingSymlinksInPath().path == target.path else {
            throw Failure("Refusing linked source path " + path)
        }
        return url
    }

    func swiftFiles(in folder: String) throws -> [String] {
        let directory = try local(folder)
        let children = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                     options: .skipsHiddenFiles)
        var paths = [String]()
        for child in children {
            let path = folder + "/" + child.lastPathComponent
            let info = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if info.isSymbolicLink == true { continue }
            if info.isDirectory == true {
                paths.append(contentsOf: try swiftFiles(in: path))
            } else if child.pathExtension == "swift" {
                paths.append(path)
            }
        }
        return paths.sorted()
    }

    func read(_ path: String) throws -> String {
        try String(contentsOf: local(path), encoding: .utf8)
    }

    func mutations(exhaustive: Bool = false, extended: Bool = false) throws -> [Mutation] {
        try swiftFiles(in: "Sources").flatMap { try discover(read($0), path: $0, exhaustive: exhaustive, extended: extended) }
    }

    func isolated<T>(_ body: (Project) throws -> T) throws -> T {
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let children = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                     options: .skipsHiddenFiles)
        for item in children where item != folder {
            try files.copyItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent))
        }
        return try body(Project(root: folder))
    }

    func testCommands() throws -> [Command] {
        #if os(macOS)
        let testing = try swiftFiles(in: "Tests").contains { try read($0).contains("import Testing") }
        if !testing {
            let dir = root.appendingPathComponent(".build/debug")
            let bundles = try files.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".xctest") }
            if !bundles.isEmpty {
                let tool = try Command(root: root, arguments: ["xcrun", "-f", "xctest"]).run(30).checked()
                return bundles.sorted().map {
                    Command(root: root, arguments: [tool.trimmingCharacters(in: .whitespacesAndNewlines),
                                                    dir.appendingPathComponent($0).path])
                }
            }
        }
        return [Command(root: root, arguments: ["swift", "test", "--build-system", "native", "--skip-build"])]
        #else
        return [Command(root: root, arguments: ["swift", "test", "--skip-build"])]
        #endif
    }
}
