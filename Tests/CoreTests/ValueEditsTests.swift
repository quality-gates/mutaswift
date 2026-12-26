import XCTest
@testable import Core

final class ValueEditsTests: XCTestCase {
    private func edits(_ source: String, _ kind: String) throws -> [String] {
        try discover(source, path: "Values.swift").filter { $0.kind == "extended." + kind }.map { edit in
            var bytes = Array(source.utf8)
            bytes.replaceSubrange(edit.start..<edit.end, with: edit.replacement.utf8)
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    func testNestedOptionalRequiresTwoLayers() throws {
        for type in ["Int??", "Optional<String?>", "Optional<Optional<Bool>>"] {
            let binding = "let value: " + type + " = "
            XCTAssertEqual(try edits(binding + ".some(nil)", "nested.none"), [binding + "nil"])
        }
        for sample in ["let x: Int? = .some(nil)", "let x: Box = .some(nil)", "let x: Int?? = .some(1)",
                       "let x: Int?? = Box.some(nil)", "let x: Int?? = wrap(.some(nil))"] {
            XCTAssertEqual(try edits(sample, "nested.none"), [])
        }
    }

    func testImplicitObserverValue() throws {
        let prefix = "struct Item { var count = 1 { didSet { "
        let suffix = " } } }"
        for expression in ["seen = oldValue", "log(oldValue)"] {
            let source = prefix + expression + suffix
            XCTAssertEqual(try edits(source, "observer.current"),
                           [source.replacingOccurrences(of: "oldValue", with: "count")])
        }
        for expression in ["let oldValue = 4; seen = oldValue", "let count = 2; log(oldValue)", "seen = obj.oldValue",
                           "func capture() { log(oldValue) }", "consume { oldValue in log(oldValue) }"] {
            XCTAssertEqual(try edits(prefix + expression + suffix, "observer.current"), [])
        }
        for observer in ["didSet(previous)", "willSet"] {
            XCTAssertEqual(try edits("var x = 1 { " + observer + " { log(oldValue) } }", "observer.current"), [])
        }
    }

    func testTypedThrowUsesOnlyPayloadFreeSiblingCases() throws {
        let declarations = "enum Fault: Error { case lost, broken(Int); case late }; "
        let start = declarations + "func check() throws(Fault) { "
        XCTAssertEqual(try edits(start + "throw .lost }", "typed.error"), [start + "throw .late }"])
        XCTAssertEqual(try edits(start + "if failed { throw .late } }", "typed.error"),
                       [start + "if failed { throw .lost } }"])
        for body in ["throw .broken(3)", "throw .unknown", "func inner() throws { throw .lost }",
                     "let f = { throw .lost }", "do { throw .lost } catch {}"] {
            XCTAssertEqual(try edits(start + body + " }", "typed.error"), [])
        }
        for clause in ["throws", "throws(Other)"] {
            XCTAssertEqual(try edits(declarations + "func f() " + clause + " { throw .lost }", "typed.error"), [])
        }
    }
}
