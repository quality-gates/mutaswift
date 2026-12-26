import SwiftSyntax

enum DefaultCatalog {
    static let expressions: Set<String> = [
        "comparison.true", "comparison.false", "integer.negate", "operand.left", "operand.right",
        "operand.swap", "where.true", "trim", "predicate", "merge", "radix", "options",
        "anchor", "pattern", "result.failure", "prepend", "rounding", "calendar", "endian", "zip",
        "nested.none", "observer.current", "typed.error", "precedence"
    ]

    static func includes(_ kind: String, _ node: some SyntaxProtocol, _ replacement: String) -> Bool {
        switch kind {
        case "operator": return operators.contains(replacement)
        case "method": return replacement != "map"
        case "text": return replacement == #"" ""#
        case "property": return properties.contains(replacement)
        case "argument", "conversion", "stride.boundary", "separator", "split", "stream.buffer",
             "pattern.widen", "break.label", "defer.order", "unicode", "range.open", "continue.break", "defer.remove": return true
        case "loop.first": return node.is(ArrayExprSyntax.self) || node.is(InfixOperatorExprSyntax.self)
        default: return expression(kind, node, replacement)
        }
    }

    private static let operators: Set<String> = [
        "...", "..<", "&-=", "&*=", "&+=", "&>>=", "&<<=", "&<<", "&>>", "<<", ">>"
    ]
    private static let properties: Set<String> = [
        "timeIntervalSince1970", "timeIntervalSinceReferenceDate", "pathExtension", "lastPathComponent"
    ]

    private static func loopCondition(_ node: some SyntaxProtocol) -> Bool {
        var parent = node.parent
        while let current = parent {
            if current.is(WhileStmtSyntax.self) || current.is(RepeatStmtSyntax.self) { return true }
            if current.is(CodeBlockSyntax.self) || current.is(ClosureExprSyntax.self) { break }
            parent = current.parent
        }
        return false
    }

    private static func expression(_ kind: String, _ node: some SyntaxProtocol, _ replacement: String) -> Bool {
        switch kind {
        case "empty", "cancelled":
            return node.parent?.as(ExprSyntax.self) == nil &&
                node.as(MemberAccessExprSyntax.self)?.base?.is(OptionalChainingExprSyntax.self) != true
        case "comparison.true": return !loopCondition(node)
        case "assignment.remove":
            return node.as(InfixOperatorExprSyntax.self)?.operator.trimmedDescription != "="
        case "float.boundary":
            return !replacement.hasPrefix("Double.") && node.parent?.is(PrefixOperatorExprSyntax.self) != true
        case "optional.none": return node.parent?.parent?.is(OptionalBindingConditionSyntax.self) == true
        case "bypass":
            return node.as(FunctionCallExprSyntax.self)?.calledExpression
                .as(MemberAccessExprSyntax.self)?.declName.baseName.text == "filter"
        default: return expressions.contains(kind)
        }
    }
}
