import XCTest
@testable import Core

final class DiscoveryTests: XCTestCase {
    private func expect(
        _ source: String, _ original: String, _ expected: [String: [String]],
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let edits = try discover(source, path: "Library.swift")
        let bytes = Array(source.utf8)
        let matching = edits.filter {
            String(decoding: bytes[$0.start..<$0.end], as: UTF8.self) == original
        }
        XCTAssertEqual(Dictionary(grouping: matching, by: \.kind).mapValues { $0.map(\.replacement) },
                       expected, source, file: file, line: line)
    }

    func testNestedCollectionTypes() throws {
        for source in ["[[Int]].self.init()", "[[Int]].init()", "[[String]]()", "[[String: Int]]()", "[String: [[Int]]]()"] {
            XCTAssertTrue(try discover(source, path: "A.swift").isEmpty, source)
        }
        try expect("[[Int]](repeating: [1], count: 2)", "[1]", ["array": ["[]"]])
        try expect("[[1]].self", "[1]", ["array": ["[]"]])
    }

    func testBinaryOperators() throws {
        let examples = [
            ("comparison", "== !=,!= ==,=== !==,!== ===,< >= <=,<= > <,> <= >=,>= < >"),
            ("logical", "&& ||,|| &&"),
            ("arithmetic", "+ -,- +,* /,/ *,% /"),
            ("overflow", "&+ &-,&- &+,&* &+"),
            ("bitwise", "| &,& |,^ &"),
            ("shift", "<< >>,>> <<,&<< &>>,&>> &<<"),
            ("assignment", "+= -=,-= +=,*= /=,/= *=,%= /=,|= &=,&= |=,^= &=,<<= >>=,>>= <<=")
        ]
        for (kind, row) in examples {
            for entry in row.split(separator: ",") {
                let operators = entry.split(separator: " ")
                let source = "a \(operators[0]) b"
                var expected = [kind: operators.dropFirst().map { "a \($0) b" }]
                if kind == "logical" {
                    expected["logical.left"] = ["a"]
                    expected["logical.right"] = ["b"]
                }
                if kind == "comparison" {
                    expected["extended.comparison.true"] = ["true"]
                    expected["extended.comparison.false"] = ["false"]
                }
                if kind == "arithmetic" || kind == "overflow" {
                    expected["extended.operand.left"] = ["a"]
                    expected["extended.operand.right"] = ["b"]
                    if ["-", "/", "%", "&-"].contains(String(operators[0])) {
                        expected["extended.operand.swap"] = ["b \(operators[0]) a"]
                    }
                }
                if kind == "assignment", !["<<=", ">>="].contains(String(operators[0])) {
                    expected["extended.assignment.remove"] = ["()"]
                }
                try expect(source, source, expected)
            }
        }
    }

    func testNestedExpressions() throws {
        let code = "// 👋\nlet π = a+b * c // result"
        let edits = try discover(code, path: "π.swift")
        XCTAssertEqual(Array(edits.prefix(2)), [
            Mutation(path: "π.swift", line: 2, column: 10, kind: "arithmetic",
                     start: 17, end: 24, replacement: "a - b * c"),
            Mutation(path: "π.swift", line: 2, column: 12, kind: "arithmetic",
                     start: 19, end: 24, replacement: "b / c")
        ])
        XCTAssertEqual(edits.dropFirst(2).map(\.replacement), ["a", "b * c", "(a + b) * c", "b", "c"])
        try expect("a ?? b", "a ?? b", ["coalescing": ["b"]])
        try expect("x ? y : z", "x ? y : z", ["ternary.then": ["y"], "ternary.else": ["z"], "ternary.swap": ["x ? z : y"]])
        for op in ["!", "-", "+", "~"] {
            try expect("\(op)foo", "\(op)foo", ["prefix": ["foo"]])
        }
        try expect("...i", "...i", [:])
    }

    func testControlFlow() throws {
        for code in ["if flag {}", "guard flag else { return }", "if let x, flag {}"] {
            try expect(code, "flag", ["condition.false": ["false"], "condition.true": ["true"]])
        }
        try expect("if true {}", "true", ["boolean": ["false"]])
        try expect("while ready {}", "ready", ["condition.false": ["false"]])
        try expect("repeat {} while ready", "ready", ["repeat": ["false"]])
        try expect("for item in items where test(item) {}", "test(item)", ["where": ["false"], "extended.where.true": ["true"]])
        try expect("if let value = maybe {}", "maybe", [:])
    }

    func testLiterals() throws {
        try expect("false", "false", ["boolean": ["true"]])
        try expect("1_000", "1_000", ["integer.decrement": ["999"], "integer.increment": ["1001"], "extended.integer.negate": ["-1_000"]])
        try expect("0", "0", ["integer.increment": ["1"]])
        try expect("1", "1", ["integer.decrement": ["0"], "integer.increment": ["2"]])
        let max = String(Int.max)
        try expect(max, max, ["integer.decrement": [String(Int.max - 1)], "extended.integer.negate": ["-" + max]])
        try expect("1.5", "1.5", ["float": ["-1.5"], "extended.float.boundary": ["0.0", "1.5.nextUp", "1.5.nextDown"]])
        try expect(#""x""#, #""x""#, ["string": [#""y""#]])
        try expect(#""\n""#, #""\n""#, ["string": [#""x""#]])
        try expect(#""ab""#, #""ab""#, ["string": [#""""#]])
        try expect(#""hey""#, #""hey""#, ["string": [#""""#]])
        try expect(#""""#, #""""#, ["string": [#""x""#], "extended.text": [#"" ""#]])
        try expect(#""hello \(1)""#, "1", ["integer.decrement": ["0"], "integer.increment": ["2"]])
        try expect("[a]", "[a]", ["array": ["[]"]])
        try expect("[a: b]", "[a: b]", ["dictionary": ["[:]"]])
        try expect("[]", "[]", [:])
        try expect("[:]", "[:]", [:])
    }

    func testSyntaxBoundaries() throws {
        XCTAssertThrowsError(try discover("let = !", path: "Invalid.swift")) { error in
            guard case DiscoveryError.invalidSyntax("Invalid.swift") = error else { return XCTFail() }
        }
        for source in [
            "// 1 + 2", "/* true */", "enum A: Int { case item = 1 }",
            "switch x { case 4: break; default: break }", "@available(*, deprecated, message: \"text\") func f() {}",
            #"#macro(true)"#, #"\A.values[0]"#
        ] {
            XCTAssertTrue(try discover(source, path: "Input.swift").isEmpty, source)
        }
        let code = "#if swift(>=6.0)\nlet flag = true\n#else\nlet flag = false\n#endif"
        XCTAssertEqual(try discover(code, path: "Flag.swift").map(\.replacement), ["false", "true"])
        for expression in [#""Hi" + name"#, #"s += "abc""#, "a + [b]", "[a] + b"] {
            XCTAssertFalse(try discover(expression, path: "input").contains { ["arithmetic", "assignment"].contains($0.kind) })
        }
    }

    func testMethods() throws {
        for (a, b) in [
            ("uppercased", "lowercased"), ("hasPrefix", "hasSuffix"), ("dropFirst", "dropLast"),
            ("prefix", "suffix"), ("min", "max")
        ] {
            for (before, after) in [(a, b), (b, a)] {
                let source = "value.\(before)()"
                try expect(source, source, ["method": ["value.\(after)()"]])
            }
        }
        for name in ["append", "removeAll", "sort", "reverse", "shuffle", "toggle",
                     "formUnion", "formIntersection", "subtract", "swapAt"] {
            let call = "data.\(name)()"
            try expect(call, call, ["call.remove": ["()"]])
            try expect("return \(call)", call, [:])
        }
        try expect("try? read()", "try? read()", ["try.optional": ["nil"]])
        try expect("try! read()", "try! read()", [:])
        try expect("try read()", "try read()", [:])
        try expect("min(a,b)", "min(a,b)", ["extremum": ["max(a,b)"]])
        try expect("max(a,b)", "max(a,b)", ["extremum": ["min(a,b)"]])
        try expect("a.first", "a.first", ["collection": ["a.last"]])
        try expect("a.last", "a.last", ["collection": ["a.first"]])
        try expect("f(a.first)", "a.first", ["collection": ["a.last"]])
        try expect("a.first(where: f)", "a.first(where: f)", ["collection": ["a.last(where: f)"]])
        try expect("a.last { $0 }", "a.last { $0 }", ["collection": ["a.first { $0 }"]])
        try expect("a.prefix(upTo: i)", "a.prefix(upTo: i)", [:])
        try expect(".first", ".first", [:])
        try expect("f(a)", "f(a)", [:])
    }

    func testRadixAndOverflow() throws {
        for literal in ["0xa", "0o12", "0b1010"] {
            try expect(literal, literal, ["integer.decrement": ["9"], "integer.increment": ["11"], "extended.integer.negate": ["-" + literal]])
        }
        try expect("18446744073709551615", "18446744073709551615", [:])
    }
}

extension DiscoveryTests {
    func testExhaustive() throws {
        XCTAssertFalse(try Options([]).exhaustive)
        XCTAssertTrue(try Options(["--exhaustive"]).exhaustive)
        func changes(_ source: String) throws -> [String] {
            try discover(source, path: "input", exhaustive: true).filter { !$0.kind.hasPrefix("extended.") }.map(\.replacement)
        }
        for family in [["<","<=",">",">=","==","!="], ["+","-","*","/","%"], ["|","&","^"]] {
            for symbol in family {
                let expected = family.filter { $0 != symbol }.map { "a \($0) b" }
                XCTAssertEqual(try changes("a \(symbol) b"), expected)
            }
        }
        XCTAssertEqual(try changes("0"), ["-1","1"])
        XCTAssertEqual(try changes("1"), ["-1","0","2"])
        XCTAssertEqual(try changes("2"), ["-1","0","1","3"])
        XCTAssertEqual(try changes("3"), ["-1","0","1","2","4"])
        XCTAssertEqual(try changes("a && b"), ["a || b", "a", "b"])
        XCTAssertEqual(try changes("a << b"), ["a >> b"])
        for source in ["[String]()", "[T].self", "[String:Int]()", "[A:B].self"] {
            XCTAssertEqual(try changes(source), [])
        }
        XCTAssertEqual(try changes("[x].first"), ["[x].last","[]"])
        XCTAssertEqual(try changes("a + String(b)"), [])
        XCTAssertEqual(try changes(#"a + "hello" + c"#), [#""""#])
    }
}
