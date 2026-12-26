import XCTest
@testable import Core

final class FlowTests: XCTestCase {
    private func mutations(_ text: String, _ kind: String) throws -> [String] {
        let bytes = Array(text.utf8)
        return try discover(text, path: "Sample.swift", extended: true).compactMap { mutation in
            guard mutation.kind == "extended." + kind else { return nil }
            let result = bytes[..<mutation.start] + mutation.replacement.utf8 + bytes[mutation.end...]
            return String(decoding: result, as: UTF8.self)
        }
    }

    func testOperatorSubstitutions() throws {
        let mappings = """
        && !=,|| ==,... ..<,..< ...,&+ &*,&- &*,&* &-,<< &<<,>> &>>,&<< <<,&>> >>,
        &+= &-=,&-= &*=,&*= &+=,&<<= &>>=,&>>= &<<=,+= *=,-= /=,*= %=,/= +=,%= *=,|= ^=,&= ^=,^= |=,= +=
        """
        for pair in mappings.split(separator: ",") {
            let row = pair.split(whereSeparator: \.isWhitespace)
            let source = "left \(row[0]) right"
            XCTAssertEqual(try mutations(source, "operator"), ["left \(row[1]) right"])
            let removal = row[0].hasSuffix("=") ? ["()"] : []
            XCTAssertEqual(try mutations(source, "assignment.remove"), removal)
        }
        XCTAssertEqual(try mutations("...max", "range.open"), ["..<max"])
        XCTAssertEqual(try mutations("-max", "range.open"), [])
    }

    func testAssignmentBoundaries() throws {
        XCTAssertEqual(try mutations("x += 3", "assignment.reverse"), ["x -= 7"])
        XCTAssertEqual(try mutations("π -= 5", "assignment.reverse"), ["π += 11"])
        XCTAssertEqual(try mutations("x += \(Int.max / 2)", "assignment.reverse"), ["x -= \(Int.max)"])
        for source in ["x += \(Int.max)", "x += n", "x |= 2"] {
            XCTAssertEqual(try mutations(source, "assignment.reverse"), [])
        }
    }

    func testPruningAndSwappingOperands() throws {
        for op in ["+", "-", "*", "/", "%", "&+", "&-", "&*"] {
            let source = "return first \(op) second"
            XCTAssertEqual(try mutations(source, "operand.left"), ["return first"])
            XCTAssertEqual(try mutations(source, "operand.right"), ["return second"])
            let swaps = ["+", "*", "&+", "&*"].contains(op) ? [] : ["return second \(op) first"]
            XCTAssertEqual(try mutations(source, "operand.swap"), swaps)
        }
        XCTAssertEqual(try mutations("a - b * c", "operand.swap"), ["(b * c) - a"])
        XCTAssertEqual(try mutations("a * b - c", "operand.swap"), ["c - (a * b)"])
        XCTAssertEqual(try mutations(#""a" + "b""#, "operand.swap"), [#""b" + "a""#])
        XCTAssertEqual(try mutations("x - x", "operand.swap"), [])
        XCTAssertEqual(try mutations("x - x", "operand.right"), [])
        XCTAssertEqual(try mutations("x ?? y", "operand.left"), [])
    }

    func testComparisons() throws {
        for op in ["==", "!=", "<", "<=", ">", ">=", "===", "!=="] {
            let source = "return a \(op) b"
            XCTAssertEqual(try mutations(source, "comparison.true"), ["return true"])
            XCTAssertEqual(try mutations(source, "comparison.false"), ["return false"])
        }
        XCTAssertEqual(try mutations("x || y", "comparison.true"), [])
        XCTAssertEqual(try mutations(#""x == y""#, "comparison.false"), [])
    }

    func testTokenBoundaries() throws {
        XCTAssertEqual(try mutations("a+4", "integer.negate"), ["a+(-4)"])
        let source = "switch k { case 2: return a; /* keep */ default: return b }"
        XCTAssertEqual(try mutations(source, "case.remove"), ["switch k {  /* keep */ default: return b }"])
    }

    func testConstants() throws {
        XCTAssertEqual(try mutations("return 23", "integer.boundary"), ["return Int.min", "return Int.max", "return ~23"])
        XCTAssertEqual(try mutations("return 2", "integer.negate"), ["return -2"])
        XCTAssertEqual(try mutations("3.description", "integer.negate"), ["(-3).description"])
        XCTAssertEqual(try mutations("3[0]", "integer.negate"), ["(-3)[0]"])
        for text in ["-2", "1", "0", "0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF"] {
            XCTAssertEqual(try mutations(text, "integer.negate"), [])
            XCTAssertEqual(try mutations(text, "integer.boundary"), [])
        }
        XCTAssertEqual(try mutations("5.25", "float.boundary"), ["0.0", "5.25.nextUp", "5.25.nextDown", "Double.infinity", "Double.nan"])
        XCTAssertEqual(try mutations("if case 41 = x {}", "pattern.increment"), ["if case 42 = x {}"])
        XCTAssertEqual(try mutations("if case \(Int.max) = x {}", "pattern.increment"), [])
    }

    func testBranchConditions() throws {
        for keyword in ["if", "guard"] {
            let body = keyword == "if" ? "{}" : "else { return }"
            let source = "\(keyword) a, b \(body)"
            XCTAssertEqual(try mutations(source, "condition.drop"), ["\(keyword) b \(body)", "\(keyword) a \(body)"])
            XCTAssertEqual(try mutations(source, "condition.negate"), ["\(keyword) !(a), b \(body)", "\(keyword) a, !(b) \(body)"])
        }
        XCTAssertEqual(try mutations("if let x {}", "condition.negate"), [])
        XCTAssertEqual(try mutations("if a {}", "condition.drop"), [])
        XCTAssertEqual(try mutations("if a {}", "if.swap"), [])
        XCTAssertEqual(try mutations("if a { yes } else { no }", "if.swap"), ["if a { no } else { yes }"])
        XCTAssertEqual(try mutations("for i in all where ok {}", "where.true"), ["for i in all where true {}"])
    }

    func testSwitchCases() throws {
        let source = "switch k { case 2: return a; default: return b }"
        XCTAssertEqual(try mutations(source, "case.remove"), ["switch k { default: return b }"])
        XCTAssertEqual(try mutations(source, "case.fallthrough"), ["switch k { case 2: fallthrough; default: return b }"])
        XCTAssertEqual(try mutations("switch a { default: break }", "case.remove"), [])
        XCTAssertEqual(try mutations("switch a { case .a: f() \ncase .b: g() }", "case.fallthrough"),
                       ["switch a { case .a: fallthrough \ncase .b: g() }"])
    }

    func testLoopVariants() throws {
        for (sequence, base, empty) in [("[2,3]", "[2,3]", "[Int]()"), ("a...b", "(a...b)", "(a...b).prefix(0)"),
                                       ("[foo]", "[foo]", "[foo].prefix(0)")] {
            let source = "for i in \(sequence) {}"
            XCTAssertEqual(try mutations(source, "loop.reverse"), ["for i in \(base).reversed() {}"])
            XCTAssertEqual(try mutations(source, "loop.first"), ["for i in \(base).prefix(1) {}"])
            XCTAssertEqual(try mutations(source, "loop.empty"), ["for i in \(empty) {}"])
        }
        XCTAssertEqual(try mutations("for await i in s {}", "loop.reverse"), [])
        XCTAssertEqual(try mutations("while ok { f() }", "loop.once"), ["if ok { f() }"])
        XCTAssertEqual(try mutations("repeat { f() } while ok", "loop.pretest"), ["while ok { f() }"])
        XCTAssertEqual(try mutations("continue target", "continue.break"), ["break target"])
        XCTAssertEqual(try mutations("break", "break.remove"), ["()"])
        XCTAssertEqual(try mutations("defer { f() }", "defer.remove"), ["()"])
        XCTAssertEqual(try mutations("defer { f() }", "defer.eager"), ["f()"])
    }

    func testStride() throws {
        let to = "stride(from: a, to: b, by: step)"
        let through = "stride(from: a, through: b, by: step)"
        XCTAssertEqual(try mutations(to, "stride.boundary"), [through])
        XCTAssertEqual(try mutations(through, "stride.boundary"), [to])
        XCTAssertEqual(try mutations("other(to: n)", "stride.boundary"), [])
        XCTAssertEqual(try mutations("stride(from: n)", "stride.boundary"), [])
    }
}
