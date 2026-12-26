import XCTest
@testable import Core

final class SwiftAPITests: XCTestCase {
    private func edits(_ source: String, _ kind: String) throws -> [String] {
        try discover(source, path: "Rules.swift").filter { $0.kind == "extended." + kind }.map { edit in
            var bytes = Array(source.utf8)
            bytes.replaceSubrange(edit.start..<edit.end, with: edit.replacement.utf8)
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    func testRoundingRules() throws {
        XCTAssertEqual(try edits("x.rounded(.toNearestOrEven)", "rounding"), ["x.rounded(.toNearestOrAwayFromZero)"])
        XCTAssertEqual(try edits("π.rounded(FloatingPointRoundingRule.toNearestOrAwayFromZero)", "rounding"),
                       ["π.rounded(FloatingPointRoundingRule.toNearestOrEven)"])
        XCTAssertEqual(try edits("x.rounded(.towardZero)", "rounding"), ["x.rounded(.awayFromZero)"])
        XCTAssertEqual(try edits("x.rounded(.awayFromZero)", "rounding"), ["x.rounded(.towardZero)"])
        for source in ["x.rounded(.up)", "x.rounded()", "rounded(.toNearestOrEven)", "x.rounded(to: .towardZero)"] {
            XCTAssertEqual(try edits(source, "rounding"), [])
        }
    }

    func testCalendarComponents() throws {
        XCTAssertEqual(try edits("cal.component(.month, from: date)", "calendar"), ["cal.component(.year, from: date)"])
        XCTAssertEqual(try edits("cal.component(Calendar.Component.year, from: date)", "calendar"),
                       ["cal.component(Calendar.Component.month, from: date)"])
        for source in ["cal.component(.hour, to: end)", "cal.component(.era, from: date)", "f(.month, from: date)"] {
            XCTAssertEqual(try edits(source, "calendar"), [])
        }
    }

    func testByteOrder() throws {
        XCTAssertEqual(try edits("UInt32(x).littleEndian", "endian"), ["UInt32(x).bigEndian"])
        XCTAssertEqual(try edits("Int(word.bigEndian)", "endian"), ["Int(word.littleEndian)"])
        XCTAssertEqual(try edits("wire.littleEndian()", "endian"), [])
        XCTAssertEqual(try edits("let order: Order = .bigEndian", "endian"), [])
    }

    func testZipAlignmentChangesOneSequenceAtATime() throws {
        XCTAssertEqual(try edits("Swift.zip(a.dropFirst(), b.dropFirst())", "zip"),
                       ["Swift.zip(a, b.dropFirst())", "Swift.zip(a.dropFirst(), b)"])
        XCTAssertEqual(try edits("zip(a, [4,8].dropFirst())", "zip"), ["zip(a, [4,8])"])
        for source in ["a.dropFirst()", "zip(a, b.dropFirst(0))", "other.zip(a.dropFirst(), b)", "zip(a.dropFirst())"] {
            XCTAssertEqual(try edits(source, "zip"), [])
        }
    }
}
