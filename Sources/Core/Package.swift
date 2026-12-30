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

    func swiftFiles(in folder: String, automatic: Bool = false) throws -> [String] {
        let directory = try folder.isEmpty ? root : local(folder)
        let children = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                     options: .skipsHiddenFiles)
        var paths = [String]()
        for child in children {
            let name = child.lastPathComponent
            if automatic && excluded(name) { continue }
            let path = folder.isEmpty ? name : folder + "/" + name
            let info = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if info.isSymbolicLink == true { continue }
            if info.isDirectory == true {
                paths.append(contentsOf: try swiftFiles(in: path, automatic: automatic))
            } else if child.pathExtension == "swift" {
                paths.append(path)
            }
        }
        return paths.sorted()
    }

    private func excluded(_ name: String) -> Bool {
        ["Pods", "Carthage", "DerivedData", "build", "Package.swift"].contains(name)
            || name.hasSuffix("Tests") || name.hasSuffix("Tests.swift") || name.hasSuffix(".xcodeproj")
            || name.hasSuffix(".xcworkspace")
    }

    func read(_ path: String) throws -> String {
        try String(contentsOf: local(path), encoding: .utf8)
    }

    func isolated<T>(xcode: Bool = false, _ body: (Project) throws -> T) throws -> T {
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let children = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                     options: .skipsHiddenFiles)
        for item in children where item != folder {
            if xcode && ["DerivedData", "build"].contains(item.lastPathComponent) { continue }
            try files.copyItem(at: item, to: folder.appendingPathComponent(item.lastPathComponent))
        }
        return try body(Project(root: folder))
    }

    func testCommands() throws -> [Command] {
        // SwiftPM holds its lock for the whole test run, so workers would queue and time out waiting.
        let shared = ["--skip-build", "--ignore-lock"]
        #if os(macOS)
        let testing = try !files.fileExists(atPath: root.appendingPathComponent("Tests").path) || swiftFiles(in: "Tests").contains { try read($0).contains("import Testing") }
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
        return [Command(root: root, arguments: ["swift", "test", "--build-system", "native"] + shared)]
        #else
        return [Command(root: root, arguments: ["swift", "test"] + shared)]
        #endif
    }
}
