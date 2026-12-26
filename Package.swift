// swift-tools-version: 6.0
import PackageDescription
import Foundation

let host = ProcessInfo.processInfo.environment["SWIFT_HOST_LIB"] ?? {
    #if os(macOS)
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    task.arguments = ["--find", "swiftc"]
    let pipe = Pipe()
    task.standardOutput = pipe
    try! task.run()
    task.waitUntilExit()
    let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return URL(fileURLWithPath: path.trimmingCharacters(in: .whitespacesAndNewlines))
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/swift/host").path
    #else
    return "/usr/local/swift/usr/lib/swift/host"
    #endif
}()
let settings: [SwiftSetting] = [.unsafeFlags(["-I" + host])]
let package = Package(
    name: "mutaswift", platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Core", swiftSettings: settings, linkerSettings: [
            .unsafeFlags(["-L", host, "-Xlinker", "-rpath", "-Xlinker", host])
        ]),
        .executableTarget(name: "mutaswift", dependencies: ["Core"], swiftSettings: settings),
        .testTarget(name: "CoreTests", dependencies: ["Core"], swiftSettings: settings)
    ]
)
