import XCTest
@testable import Core

final class BindingTests: XCTestCase {
    private func edits(_ source: String, _ kind: String) throws -> [String] {
        let bytes = Array(source.utf8)
        return try discover(source, path: "Witness.swift", extended: true)
            .filter { $0.kind == "extended." + kind }
            .map { edit in
                var result = bytes
                result.replaceSubrange(edit.start..<edit.end, with: edit.replacement.utf8)
                return String(decoding: result, as: UTF8.self)
            }
    }

    private func expect(_ source: String, _ kind: String, _ expected: String...,
                        file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try edits(source, kind), expected, file: file, line: line)
    }

    func testArguments() throws {
        try expect("draw(a: 1, b: 2, c: 3)", "swap", "draw(a: 2, b: 1, c: 3)", "draw(a: 1, b: 3, c: 2)")
        try expect("return (left, right)", "swap", "return (right, left)")
        try expect("f(x,x)", "swap")
        try expect("a(1)", "swap")
        try expect("use(α, /*β*/ 7)", "swap", "use(7, /*β*/ α)")
        let fn = "func add(_ value: Int = 4) -> Int { value + 5 }; "
        try expect(fn + "return add(9)", "omit", fn + "return add()")
        try expect(fn + "return add(9)", "bypass", fn + "return 9")
        try expect(fn + "func g() { add(3) }", "omit", fn + "func g() { add() }")
        try expect(fn, "default", "func add(_ value: Int = 8) -> Int { value + 5 }; ")
        try expect(fn, "return", "func add(_ value: Int = 4) -> Int { 0 }; ")
        let text = "func name(_ x: Int) -> String { String(x) }; return name(3)"
        for kind in ["default", "omit", "return", "bypass"] { try expect(text, kind) }
        try expect("func f(_ x: Int, _ y: Int = 5) -> Int { x }; f(7)", "omit")
    }

    func testCalls() throws {
        for call in ["send()", "await user.save()", "group.addTask { 4 }", "queue.cancel()", "swap(&a, &b)"] {
            try expect(call, "remove", "()")
            try expect(call, "duplicate", call + "; " + call)
        }
        for source in ["return run()", "let a = task()", "c.resume()", "stream.finish()", "return await run()"] {
            try expect(source, "remove")
            try expect(source, "duplicate")
        }
    }

    func testLocals() throws {
        let locals = "let cat = 3, dog = 4; "
        try expect(locals + "return dog", "binding", locals + "return cat")
        try expect(locals + "return await cat", "binding", locals + "return await dog")
        try expect(locals + #""v\(dog)""#, "binding", locals + #""v\(cat)""#)
        try expect(locals + "return external", "binding")
        try expect(locals + "return cat", "negate")
        try expect(locals + "func f() { let bird = 2; return bird }; return cat", "binding",
                   locals + "func f() { let bird = 2; return bird }; return dog")
        try expect("let flag = false; return flag", "negate", "let flag = false; return !flag")
        try expect("let a = A(), b = A()", "alias", "let a = A(), b = a")
        try expect("let a = A(1), b = A(1)", "alias")
        try expect("let a = A { 1 }, b = A { 1 }", "alias")
        try expect("let a = A(), b = B()", "alias")
        try expect("let a = 2, b = a", "lazy")
        try expect("struct P { var z = 8; lazy var y = z }", "lazy", "struct P { var z = 8; lazy var y = 8 }")
        try expect("var z = 8; struct P { var z = 2 }; return z", "binding")
        try expect("weak var output = input", "retain", "var output = input")
        try expect("var output = input", "retain")
        try expect("let f = { [a] in a }", "capture", "let f = { a }")
        try expect("let f = { [a] x in a + x }", "capture")
        try expect("let f = { a }", "capture")
    }

    func testProperties() throws {
        let point = "struct Point { let row, col: Int }; let p = Point(row: 2, col: 3); "
        try expect(point + #"func f() { list.map(\.col) }"#, "keypath", point + #"func f() { list.map(\.row) }"#)
        try expect(point + "return p.row", "property", point + "return p.col")
        try expect(point + "return q.row", "property")
        try expect(point + #"return list.map(\.col)"#, "keypath", point + #"return list.map(\.row)"#)
        try expect(point + #"return list.map(\.other)"#, "keypath")
        try expect("let x = (a,b,c); x.1", "tuple.index", "let x = (a,b,c); x.0", "let x = (a,b,c); x.2")
        try expect("enum E { case a,b,c(Int) }; let item: E = .a", "case",
                   "enum E { case a,b,c(Int) }; let item: E = .b")
        try expect("enum E: Int { case a = 17 }", "raw", "enum E: Int { case a = 18 }")
        try expect(#"enum E: String { case key = "foo" }"#, "raw", #"enum E: String { case key = "fop" }"#)
        try expect(#"enum E: String { case key = "z" }"#, "raw")
        try expect("enum E: Int { case max = 9223372036854775807 }", "raw")
    }

    func testDeclarations() throws {
        try expect("override func cost() -> Int { 8 }", "dispatch", "override func cost() -> Int { super.cost() }")
        try expect("override func cost(_ x: Int) -> Int { x }", "dispatch")
        try expect("func cost() -> Int { 8 }", "dispatch")
        try expect("subscript(_ x: Int) -> Int { x }", "subscript", "subscript(_ x: Int) -> Int { 0 }")
        try expect("subscript(_ x: Int) -> String { name }", "subscript")
        try expect("init?() { if bad { return nil } }", "initializer", "init?() { if bad { return } }")
        try expect("init() { return nil }", "initializer")
        try expect("init?() { let f = { return nil } }", "initializer")
        try expect("init?() { func f() -> Int? { return nil } }", "initializer")
        try expect("x = newValue", "setter", "x = 0")
        try expect("return newValue", "setter")
    }
}
