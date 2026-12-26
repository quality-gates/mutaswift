import XCTest
@testable import Core

final class EffectTests: XCTestCase {
    private func variants(_ source: String) throws -> [String: [String]] {
        let bytes = Array(source.utf8)
        let edits = try discover(source, path: "Example.swift", extended: true)
        return Dictionary(grouping: edits.filter { $0.kind.hasPrefix("extended.") }, by: \.kind)
            .mapValues { edits in edits.map { edit in
                var result = bytes
                result.replaceSubrange(edit.start..<edit.end, with: edit.replacement.utf8)
                return String(decoding: result, as: UTF8.self)
            } }
    }

    func testOptional() throws {
        XCTAssertEqual(try variants("x ?? 9 as Any")["extended.coalesce.left"], ["x as Any"])
        XCTAssertEqual(try variants("x ?? 8")["extended.coalesce.left"], ["x"])
        XCTAssertEqual(try variants("x ?? 7")["extended.coalesce.constant"], ["2"])
        XCTAssertNil(try variants("x ?? z")["extended.coalesce.constant"])
        XCTAssertEqual(try variants("n!")["extended.unwrap.increment"], ["(n ?? 0) + 1"])
        for (type, sample) in [("String", "\"\""), ("Int", "3"), ("Bool", "true")] {
            let prefix = "let n: \(type)? = nil; "
            let result = try variants(prefix + "n")
            XCTAssertEqual(result["extended.optional.some"], [prefix + "Optional.some(\(sample))"])
            XCTAssertEqual(result["extended.optional.none"], [prefix + "Optional<\(type)>.none"])
        }
        XCTAssertNil(try variants("let n: Int? = nil; do { let n = 3; print(n) }; obj.n")["extended.optional.none"])
        XCTAssertNil(try variants("do { let n: Int? = nil }; print(n)")["extended.optional.none"])
        XCTAssertEqual(try variants("arr.flatMap { x in f(x) }")["extended.flatMap.nil"], ["arr.flatMap { x in nil }"])
    }

    func testErrors() throws {
        for (type, other) in [("Int","String"), ("String","Int"), ("Bool","Int"), ("Double","Int")] {
            for op in ["as?", "as!", "is"] {
                XCTAssertEqual(try variants("x \(op) \(type)")["extended.cast"], ["x \(op) \(other)"])
            }
        }
        XCTAssertNil(try variants("x as Int")["extended.cast"])
        XCTAssertNil(try variants("x is Custom")["extended.cast"])
        let prefix = "enum E: Error { case a, b(Int), c }; let r: Result<Int,E> = "
        XCTAssertEqual(try variants(prefix + ".success(4)")["extended.result.failure"],
                       [prefix + ".failure(.a)", prefix + ".failure(.c)"])
        XCTAssertNil(try variants("let x = .success(4)")["extended.result.failure"])
        XCTAssertEqual(try variants("func f() throws -> Int { throw E.a }")["extended.throw.return"],
                       ["func f() throws -> Int { return 2 }"])
        XCTAssertNil(try variants("func f() throws { throw E.a }")["extended.throw.return"])
        XCTAssertEqual(try variants("do {} catch { return 4 }")["extended.catch.constant"], ["do {} catch { return 7 }"])
    }

    func testAsync() throws {
        XCTAssertEqual(try variants("await job.value")["extended.await.zero"], ["0"])
        XCTAssertNil(try variants("await job.run()")["extended.await.zero"])
        XCTAssertEqual(try variants("job.isCancelled")["extended.cancelled"], ["!job.isCancelled"])
        XCTAssertEqual(try variants("c.resume(returning: 3)")["extended.resume.constant"], ["c.resume(returning: 8)"])
        XCTAssertNil(try variants("c.resume(throwing: e)")["extended.resume.constant"])
        XCTAssertEqual(try variants(".bufferingOldest(1)")["extended.stream.buffer"], [".bufferingNewest(1)"])
        XCTAssertEqual(try variants(".bufferingNewest(1)")["extended.stream.buffer"], [".bufferingOldest(1)"])
    }
}

extension EffectTests {
    func testUniqueRangesAndDirectives() throws {
        XCTAssertTrue(try Options(["--extended"]).extended)
        XCTAssertFalse(try Options(["--exhaustive"]).extended)
        let text = "a.reduce(0, +); [a,b,c,d][1]; a.map { $0 + 1 }"
        let plan = try discover(text, path: "File.swift", extended: true)
        XCTAssertEqual(Set(plan.map(Patch.init)).count, plan.count)
        for (offset, value) in [(9, "1"), (26, "0"), (38, "$0")] {
            XCTAssertEqual(plan.filter { $0.start == offset && $0.replacement == value }.count, 1)
        }
        for code in ["// mutator-disable-next-line extended.*\nreturn 4", "#m(1 + 3)", "@test(3) func x() {}"] {
            XCTAssertTrue(try variants(code).isEmpty)
        }
        XCTAssertEqual(try variants("#if compiler(>=5.9)\nreturn 3\n#endif")["extended.integer.boundary"]?.count, 3)
    }
}
