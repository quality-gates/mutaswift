import Foundation
import SwiftParser
import SwiftSyntax

final class LibraryVisitor: SwiftAPIs {
    private static let methods: [String: [String]] = [
        "allSatisfy": ["contains"], "firstIndex": ["lastIndex"], "lastIndex": ["firstIndex"],
        "compactMap": ["map"], "flatMap": ["map"], "removeFirst": ["removeLast"],
        "removeLast": ["removeFirst"], "union": ["intersection"],
        "intersection": ["symmetricDifference"], "symmetricDifference": ["intersection"],
        "subtracting": ["union"], "isSubset": ["isSuperset", "isStrictSubset"],
        "isSuperset": ["isSubset", "isStrictSuperset"], "seconds": ["milliseconds"],
        "milliseconds": ["seconds"]
    ]
    private static let properties = [
        "offset": "element", "element": "offset", "lastPathComponent": "pathExtension",
        "pathExtension": "lastPathComponent", "timeIntervalSince1970": "timeIntervalSinceReferenceDate",
        "timeIntervalSinceReferenceDate": "timeIntervalSince1970"
    ]
    private static let integerTypes: Set<String> = [
        "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64"
    ]

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        apiMember(node)
        guard let base = node.base, node.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id != node.id
        else { return .visitChildren }
        let name = node.declName.baseName
        if let alternate = Self.properties[name.text] { change(name, "property", alternate) }
        switch name.text {
        case "isEmpty": change(node, "empty", "!" + node.trimmedDescription)
        case "count":
            change(node, "count", node.trimmedDescription + " - 1")
            if base.is(StringLiteralExprSyntax.self) {
                for view in ["utf8", "utf16", "unicodeScalars"] { change(name, "unicode", view + ".count") }
            }
        default: break
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        apiCall(node)
        if let member = node.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base {
            let name = member.declName.baseName
            methods(node, member, name)
            collection(node, name, base)
            arguments(node, name.text)
        } else if let name = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text {
            if Self.integerTypes.contains(name) { conversion(node) }
            if name == "String" { arguments(node, name) }
        }
        return .visitChildren
    }
}

private extension LibraryVisitor {
    func methods(_ node: FunctionCallExprSyntax, _ member: MemberAccessExprSyntax, _ name: TokenSyntax) {
        if name.text == "allSatisfy", let argument = node.arguments.first, argument.label == nil {
            var variant = node
            var callee = member
            callee.declName.baseName.tokenKind = .identifier("contains")
            variant.calledExpression = ExprSyntax(callee)
            variant.arguments = [LabeledExprSyntax(label: .keyword(.where), colon: .colonToken(trailingTrivia: .space), expression: argument.expression)]
            change(node, "predicate", variant.trimmedDescription)
        } else {
            for alternate in Self.methods[name.text] ?? [] { change(name, "method", alternate) }
        }
    }

    func conversion(_ node: FunctionCallExprSyntax) {
        guard node.arguments.count == 1, let arg = node.arguments.first else { return }
        if let label = arg.label {
            switch label.text {
            case "clamping": change(label, "conversion", "truncatingIfNeeded")
            case "truncatingIfNeeded": change(label, "conversion", "clamping")
            default: break
            }
        } else if arg.expression.is(FloatLiteralExprSyntax.self) {
            change(arg.expression, "round", arg.expression.trimmedDescription + ".rounded()")
        }
    }

    func collection(_ call: FunctionCallExprSyntax, _ name: TokenSyntax, _ base: ExprSyntax) {
        switch (name.text, call.arguments.first?.label?.text) {
        case ("prefix", "while"): change(name, "method", "drop")
        case ("drop", "while"): change(name, "method", "prefix")
        case ("filter", _), ("reversed", _): change(call, "bypass", base.trimmedDescription)
        case ("append", nil): prepend(call, base)
        case ("removeAll", nil) where call.arguments.isEmpty && call.trailingClosure == nil:
            change(name, "remove", "removeLast")
        default: break
        }
        if let closure = call.trailingClosure ?? call.arguments.last?.expression.as(ClosureExprSyntax.self) {
            transform(closure, name.text)
        }
    }

    func prepend(_ call: FunctionCallExprSyntax, _ base: ExprSyntax) {
        guard let first = call.arguments.first, call.arguments.count == 1 else { return }
        change(call, "prepend", "\(base.trimmedDescription).insert(\(first.expression.trimmedDescription), at: 0)")
    }

    func transform(_ closure: ClosureExprSyntax, _ method: String) {
        guard closure.statements.count == 1, let item = closure.statements.first?.item,
              let value = item.as(ExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression else { return }
        switch method {
        case "filter": change(value, "predicate", "!(\(value.trimmedDescription))")
        case "map", "merging", "merge":
            let names = closure.signature?.parameterClause?.as(ClosureShorthandParameterListSyntax.self)?.map(\.name.text)
            if method == "map" {
                if names?.first != "_" { change(value, "identity", names?.first ?? "$0") }
            } else {
                let inputs = names ?? ["$0", "$1"]
                for input in inputs where input != "_" { change(value, "merge", input) }
            }
        default: break
        }
    }
}

class LibraryArguments: ExtendedVisitor {
    func arguments(_ call: FunctionCallExprSyntax, _ method: String) {
        for arg in call.arguments {
            let value = arg.expression
            let label = arg.label?.text
            switch (method, label) {
            case ("joined", "separator"): change(call.arguments, "separator", "")
            case ("split", "omittingEmptySubsequences") where arg.id == call.arguments.last?.id:
                let rest = LabeledExprListSyntax(call.arguments.dropLast()).trimmedDescription
                change(call.arguments, "split", String(rest.dropLast()))
            case ("String", "radix"): change(value, "radix", value.trimmedDescription == "10" ? "16" : "10")
            case ("compare", "options"), ("range", "options"), ("base64EncodedString", "options"):
                options(call, value, method)
            case ("sorted", "by"), ("sort", "by"), ("reduce", nil), ("rounded", nil),
                 ("trimmingCharacters", "in"):
                alternative(value, method)
            default: break
            }
        }
    }

    private func options(_ call: FunctionCallExprSyntax, _ value: ExprSyntax, _ method: String) {
        change(value, "options", "[]")
        if method == "range", value.trimmedDescription == ".regularExpression",
           let pattern = call.arguments.first?.expression.as(StringLiteralExprSyntax.self) {
            regex(pattern)
        }
    }

    private func alternative(_ value: ExprSyntax, _ method: String) {
        if method == "reduce", value.is(IntegerLiteralExprSyntax.self) {
            for seed in ["0", "1", "8"] { change(value, "seed", seed) }
            return
        }
        let pairs = ["+": "*", "*": "+", "<": ">", ">": "<", ".up": ".down", ".down": ".up",
                     ".whitespaces": ".newlines", ".newlines": ".whitespaces"]
        if let alternate = pairs[value.trimmedDescription] { change(value, "argument", alternate) }
    }

    override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        if let literal = node.representedLiteralValue {
            if literal.count <= 1 { change(node, "text", literal.isEmpty ? #"" ""# : #""""#) }
            let trimmed = literal.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != literal, !trimmed.isEmpty { change(node, "trim", String(reflecting: trimmed)) }
        }
        return .visitChildren
    }

    override func visit(_ node: ExpressionSegmentSyntax) -> SyntaxVisitorContinueKind {
        change(node, "interpolation", "")
        return .visitChildren
    }

    private func regex(_ node: StringLiteralExprSyntax) {
        guard let pattern = node.representedLiteralValue else { return }
        let anchor = pattern.hasPrefix("^") ? String(pattern.dropFirst()) : "^" + pattern
        change(node, "anchor", String(reflecting: anchor))
        for (part, alternate) in [("[0-9]", "[A-Z]"), ("[A-Z]", "[0-9]"), ("+", "{2}")] {
            if let range = pattern.range(of: part), !pattern[..<range.lowerBound].hasSuffix("\\") {
                let variant = pattern.replacingCharacters(in: range, with: alternate)
                change(node, "pattern", String(reflecting: variant))
            }
        }
    }
}

class CollectionLiterals: LibraryArguments {
    override func visit(_ node: ArrayExprSyntax) -> SyntaxVisitorContinueKind {
        let items = node.elements
        guard items.count > 1, let first = items.first, let second = items.dropFirst().first,
              let last = items.last else { return .visitChildren }
        change(items, "omit", ArrayElementListSyntax(items.dropFirst()).trimmedDescription)
        let a = first.expression.trimmedDescription
        let b = second.expression.trimmedDescription
        if a != b {
            var swapped = items
            swapped[items.startIndex].expression = second.expression.trimmed
            swapped[items.index(after: items.startIndex)].expression = first.expression.trimmed
            change(items, "swap", swapped.trimmedDescription)
        }
        let value = last.expression.trimmedDescription
        change(last.expression, "repeat", "\(value),\(value)")
        return .visitChildren
    }

    override func visit(_ node: DictionaryExprSyntax) -> SyntaxVisitorContinueKind {
        if case let .elements(items) = node.content, items.count > 1 {
            change(items, "omit", DictionaryElementListSyntax(items.dropFirst()).trimmedDescription)
        }
        return .visitChildren
    }

    override func visit(_ node: SubscriptCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.arguments.count == 1, let index = node.arguments.first?.expression else { return .visitChildren }
        if let array = node.calledExpression.as(ArrayExprSyntax.self), !array.elements.isEmpty {
            change(index, "index", String(array.elements.count - 1))
            change(index, "index", "0")
        }
        if let dict = node.calledExpression.as(DictionaryExprSyntax.self), case let .elements(items) = dict.content,
           let last = items.last {
            change(index, "key", last.key.trimmedDescription)
        }
        return .visitChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if node.operator.is(AssignmentExprSyntax.self), node.leftOperand.is(SubscriptCallExprSyntax.self) {
            change(node.rightOperand, "erase", "nil")
        }
        return .visitChildren
    }
}
