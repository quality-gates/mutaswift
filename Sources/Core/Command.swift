import Foundation

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

struct Execution {
    let status: Int32?
    let output: String
    let signaled: Bool

    func checked() throws -> String {
        guard status == 0 else { throw Failure("Command failed (\(status.map(String.init) ?? "timeout"))\n\(output)") }
        return output
    }
}

struct Command: Sendable {
    let root: URL
    let arguments: [String]

    func run(_ seconds: Double, env: [String: String] = [:], json: Bool = false) throws -> Execution {
        let process = Process()
        process.currentDirectoryURL = root
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "MUTASWIFT_ID")
        environment.removeValue(forKey: "MUTASWIFT_TRACE")
        process.environment = environment.merging(env) { _, new in new }
        let log = root.appendingPathComponent(".mutaswift-" + UUID().uuidString)
        let file = try FileHandle(forWritingTo: create(log))
        defer { try? file.close(); try? FileManager.default.removeItem(at: log) }
        process.standardOutput = file
        if !json { process.standardError = file }
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try process.run()
        let finished = done.wait(timeout: .now() + seconds) == .success
        if !finished {
            let pid = process.processIdentifier
            if getpgid(pid) == pid { kill(-pid, SIGKILL) }
            if process.isRunning { kill(pid, SIGKILL) }
            process.waitUntilExit()
        }
        return Execution(status: finished ? process.terminationStatus : nil, output: try json ? String(contentsOf: log, encoding: .utf8) : tail(log),
                         signaled: process.terminationReason == .uncaughtSignal)
    }

    private func create(_ url: URL) throws -> URL {
        try Data().write(to: url, options: .withoutOverwriting)
        return url
    }

    private func tail(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        try file.seek(toOffset: max(size, 32768) - 32768)
        return String(decoding: try file.readToEnd() ?? Data(), as: UTF8.self)
    }
}
