import XCTest
@testable import Core

final class LibraryTests: XCTestCase {
    private func check(_ source: String, _ kind: String, _ expected: String...,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let edits = try discover(source, path: "Input.swift", extended: true)
        let results = edits.filter { $0.kind == "extended." + kind }.map { edit in
            var bytes = Array(source.utf8)
            bytes.replaceSubrange(edit.start..<edit.end, with: edit.replacement.utf8)
            return String(decoding: bytes, as: UTF8.self)
        }
        XCTAssertEqual(results.sorted(), expected.sorted(), source, file: file, line: line)
    }

    func testMethods() throws {
        for (name, arguments, alternate) in [
            ("allSatisfy", " { $0.ready }", "contains"), ("firstIndex", "(of: 5)", "lastIndex"),
            ("lastIndex", "(where: valid)", "firstIndex"), ("compactMap", "(Int.init)", "map"),
            ("flatMap", " { $0 }", "map"), ("removeFirst", "()", "removeLast"),
            ("removeLast", "()", "removeFirst"), ("union", "(more)", "intersection"),
            ("intersection", "(other)", "symmetricDifference"), ("symmetricDifference", "(other)", "intersection"),
            ("subtracting", "(pending)", "union"), ("seconds", "(42)", "milliseconds"),
            ("milliseconds", "(1)", "seconds"), ("prefix", "(while: valid)", "drop"), ("drop", "(while: valid)", "prefix")
        ] {
            try check("a.\(name)\(arguments)", "method", "a.\(alternate)\(arguments)")
        }
        try check("a.isSubset(of: b)", "method", "a.isSuperset(of: b)", "a.isStrictSubset(of: b)")
        try check("a.isSuperset(of: b)", "method", "a.isSubset(of: b)", "a.isStrictSuperset(of: b)")
        try check("a.prefix(upTo: i)", "method")
        try check("a.drop(first: i)", "method")
    }

    func testProperties() throws {
        for (a, b) in [("offset", "element"), ("pathExtension", "lastPathComponent"),
                       ("timeIntervalSince1970", "timeIntervalSinceReferenceDate")] {
            try check("v." + a, "property", "v." + b)
            try check("v." + b, "property", "v." + a)
        }
        try check("μ.isEmpty", "empty", "!μ.isEmpty")
        try check("v.count", "count", "v.count - 1")
        try check("v.count()", "count")
        try check("v.offset(x)", "property")
        try check(".offset", "property")
        try check(#""🫶".count"#, "unicode", #""🫶".utf8.count"#, #""🫶".utf16.count"#, #""🫶".unicodeScalars.count"#)
        try check("a.count", "unicode")
    }

    func testSequenceOperations() throws {
        try check("a.reversed()", "bypass", "a")
        try check("a.filter(valid)", "bypass", "a")
        try check("a.filter { $0.ok }", "predicate", "a.filter { !($0.ok) }")
        try check("a.filter({ return valid($0) })", "predicate", "a.filter({ return !(valid($0)) })")
        try check("a.filter { tick(); return $0.ok }", "predicate")
        try check("a.append(value)", "prepend", "a.insert(value, at: 0)")
        try check("a.append(contentsOf: more)", "prepend")
        try check("a.append(one,two)", "prepend")
        try check("a.removeAll()", "remove", "a.removeLast()")
        try check("a.removeAll { $0.ok }", "remove")
        try check("a.removeAll(keepingCapacity: true)", "remove")
        try check("a.map { $0 + 1 }", "operand.left", "a.map { $0 }")
        try check("a.map { x in x * 4 }", "operand.left", "a.map { x in x }")
        try check("a.map { f($0) }", "identity", "a.map { $0 }")
        try check("a.map { x in abs(x) }", "identity", "a.map { x in x }")
        try check("a.map { _ in 0 }", "identity")
        try check("a.map { $0 }", "identity")
        try check("a.merging(b) { l,r in r }", "merge", "a.merging(b) { l,r in l }")
        try check("a.merge(b) { $0 }", "merge", "a.merge(b) { $1 }")
    }

    func testArgumentChanges() throws {
        for (a,b) in [("s.reduce(0, +)", "s.reduce(0, *)"), ("s.sorted(by: <)", "s.sorted(by: >)"),
                      ("a.rounded(.up)", "a.rounded(.down)"),
                      ("v.trimmingCharacters(in: .newlines)", "v.trimmingCharacters(in: .whitespaces)")] {
            try check(a, "argument", b)
            try check(b, "argument", a)
        }
        try check("a.reduce(5, +)", "seed", "a.reduce(0, +)", "a.reduce(1, +)", "a.reduce(8, +)")
        try check("a.reduce(0, +)", "seed", "a.reduce(8, +)")
        try check("a.reduce(into: 5) { $0 += $1 }", "seed")
        try check("s.joined(separator: spacer)", "separator", "s.joined()")
        try check("s.split(separator: sep, omittingEmptySubsequences: false)", "split", "s.split(separator: sep)")
        try check("String(x, radix: 10)", "radix", "String(x, radix: 16)")
        try check("String(x, radix: 2)", "radix", "String(x, radix: 10)")
        try check("Int(3.9)", "round", "Int(3.9.rounded())")
        try check("Int(x)", "round")
        try check("Foo(3.9)", "round")
        for type in ["Int","Int8","Int16","Int32","Int64","UInt","UInt8","UInt16","UInt32","UInt64"] {
            try check(type + "(clamping: v)", "conversion", type + "(truncatingIfNeeded: v)")
            try check(type + "(truncatingIfNeeded: v)", "conversion", type + "(clamping: v)")
        }
        try check("Int(exactly: v)", "conversion")
    }

    func testText() throws {
        try check(#"" ""#, "text", #""""#)
        try check(#""""#, "text", #"" ""#)
        try check(#""  ab cd  ""#, "trim", #""ab cd""#)
        try check(#""é\(name)!""#, "interpolation", #""é!""#)
        try check("s.compare(t, options: flags)", "options", "s.compare(t, options: [])")
        try check("data.base64EncodedString(options: flags)", "options", "data.base64EncodedString(options: [])")
        try check("f(options: flags)", "options")
        let regex = #".range(of: "[A-Z]+", options: .regularExpression)"#
        try check("s" + regex, "options", #"s.range(of: "[A-Z]+", options: [])"#)
        func find(_ pattern: String) -> String { "s.range(of: \"\(pattern)\", options: .regularExpression)" }
        try check(find("[A-Z]+"), "pattern", find("[0-9]+"), find("[A-Z]{2}"))
        try check(find("[0-9]"), "pattern", find("[A-Z]"))
        try check(find("foo"), "anchor", find("^foo"))
        try check(find("^foo"), "anchor", find("foo"))
        try check(find(#"\\+"#), "pattern")
        try check(#"s.range(of: "[0-9]", options: .caseInsensitive)"#, "pattern")
    }

    func testLiteralsAndIndices() throws {
        try check("[a,b,c]", "omit", "[b,c]")
        try check("[a,b,c]", "repeat", "[a,b,c,c]")
        try check("[a,b,c]", "swap", "[b,a,c]")
        try check("[a,a]", "swap")
        try check("[x]", "omit")
        try check("[a: b, c: d]", "omit", "[c: d]")
        try check("[a: b]", "omit")
        try check("[a,b,c,d][1]", "index", "[a,b,c,d][3]")
        try check("[a,b,c,d][3]", "index", "[a,b,c,d][0]")
        try check("[a: b,c: d][a]", "key", "[a: b,c: d][c]")
        try check("d[k] = v", "erase", "d[k] = nil")
        try check("d[k] == v", "erase")
        try check("v = d[k]", "erase")
    }
}
