import XCTest
@testable import Core

final class XcodePlanTests: XCTestCase {
    let base = ["--scheme", "My App", "--destination", "platform=iOS Simulator,name=iPhone 17"]
    let container = ["--project", "Apps/My App.xcodeproj"]

    func testInvocation() throws {
        let root = URL(fileURLWithPath: "/tmp")
        let options = try Options(base + container + ["--configuration", "Debug", "--test-plan", "Unit tests"])
        let plan = try XCTUnwrap(options.xcode)
        XCTAssertEqual(options.timeout, 300)
        let data = root.appendingPathComponent("cache")
        let bundle = root.appendingPathComponent("test.xcresult")
        XCTAssertEqual(plan.arguments(data: data, result: bundle), [
            "xcodebuild", "test", "-project", container[1], "-scheme", base[1], "-destination", base[3],
            "-derivedDataPath", data.path, "-resultBundlePath", bundle.path,
            "-parallel-testing-enabled", "NO", "-enableCodeCoverage", "YES", "-quiet",
            "-testPlan", "Unit tests", "-configuration", "Debug"
        ])
        let workspace = try Options(["--workspace", "Demo.xcworkspace", "--timeout", "60"] + base)
        XCTAssertEqual(workspace.timeout, 60)
        XCTAssertEqual(try XCTUnwrap(workspace.xcode).arguments(data: data, result: bundle),
                       ["xcodebuild", "test", "-workspace", "Demo.xcworkspace", "-scheme", base[1],
                        "-destination", base[3], "-derivedDataPath", data.path, "-resultBundlePath", bundle.path,
                        "-parallel-testing-enabled", "NO", "-enableCodeCoverage", "YES", "-quiet"])
    }

    func testContainerPaths() throws {
        for (key, name) in [("--project", "Demo.xcodeproj"), ("--workspace", "Demo.xcworkspace")] {
            let options = try Options(base + [key, "./Apps//./" + name + "/"])
            XCTAssertEqual(options.xcode?.path, "Apps/" + name)
            XCTAssertThrowsError(try Options(base + [key, "./../" + name + "/"]))
        }
    }

    func testInvalidOptions() {
        for invalid in [base, container, ["--test-plan", "Plan"], ["--configuration", "Debug"],
                        container + ["--scheme", "A"], container + ["--destination", "d"],
                        base + ["--workspace", "Demo.xcodeproj"], base + ["--project", "/Test.xcodeproj"],
                        base + ["--project", "Apps/../Test.xcodeproj"]] {
            XCTAssertThrowsError(try Options(invalid))
        }
        for extra in [container, base, ["--workspace", "Demo.xcworkspace"], ["--per-test"],
                      ["--jobs", "3"], ["--batch-size", "1"]] {
            XCTAssertThrowsError(try Options(base + container + extra))
        }
    }

    func testSources() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let project = Project(root: root)
        let app = try Options(base + container)
        XCTAssertThrowsError(try project.validate(app.xcode))
        let paths = ["App/Logic/A.swift", "UI/B.swift", "AppTests/A.swift", "OtherTests.swift",
                     "build/T.swift", "DerivedData/J.swift", "Pods/P.swift", "Carthage/C.swift",
                     "Package.swift", "Apps/My App.xcodeproj/project.pbxproj", "Demo.xcworkspace/Input.swift"]
        for path in paths {
            let file = root.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("let enabled = true".utf8).write(to: file)
        }
        try project.validate(app.xcode)
        XCTAssertEqual(try project.paths(app), Array(paths.prefix(2)))
        let custom = try Options(["--source-root", "./App/", "--source-root", "UI", "--source-root", "App/Logic"])
        XCTAssertEqual(try project.paths(custom), Array(paths.prefix(2)))
        let select = try Options(["--include", "App/", "--exclude", "App/Logic/Other"])
        XCTAssertEqual(try project.selected(project.paths(custom), select).map(\.path), [paths[0]])
        for path in ["/", "App/..", "../UI"] {
            XCTAssertThrowsError(try project.paths(Options(["--source-root", path])))
        }
        try project.isolated(xcode: true) { copy in
            try copy.validate(app.xcode)
            XCTAssertEqual(try copy.paths(app), Array(paths.prefix(2)))
            XCTAssertTrue(files.fileExists(atPath: try copy.local("Pods/P.swift").path))
            XCTAssertFalse(files.fileExists(atPath: try copy.local("build").path))
            XCTAssertFalse(files.fileExists(atPath: try copy.local("DerivedData").path))
        }
    }
}
