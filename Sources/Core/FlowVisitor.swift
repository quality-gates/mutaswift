import SwiftSyntax

class FlowValues: ControlEdits {
    private static let substitutions = [
        "&&": "!=", "||": "==", "...": "..<", "..<": "...",
        "&+": "&*", "&-": "&*", "&*": "&-",
        "<<": "&<<", ">>": "&>>", "&<<": "<<", "&>>": ">>",
        "&+=": "&-=", "&-=": "&*=", "&*=": "&+=",
        "&<<=": "&>>=", "&>>=": "&<<=",
        "+=": "*=", "-=": "/=", "*=": "%=", "/=": "+=", "%=": "*=",
        "|=": "^=", "&=": "^=", "^=": "|=", "=": "+="
    ]

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        let op = node.operator.trimmedDescription
        if let alternative = Self.substitutions[op] {
            change(node.operator, "operator", alternative)
            if op.hasSuffix("=") {
                assignment(node, op)
            }
        }
        if ["==", "!=", "<", "<=", ">", ">=", "===", "!=="].contains(op) {
            change(node, "comparison.true", "true")
            change(node, "comparison.false", "false")
        }
        if ["+", "-", "*", "/", "%", "&+", "&-", "&*"].contains(op) {
            arithmetic(node, op)
            regroup(node, op)
        }
        return .visitChildren
    }

    private func assignment(_ node: InfixOperatorExprSyntax, _ op: String) {
        change(node, "assignment.remove", "()")
        guard op == "+=" || op == "-=", let integer = node.rightOperand.as(IntegerLiteralExprSyntax.self),
              let value = integer.representedLiteralValue, value <= Int.max / 2 else { return }
        let reversed = op == "+=" ? "-=" : "+="
        change(node, "assignment.reverse", "\(node.leftOperand.trimmedDescription) \(reversed) \(2 * value + 1)")
    }

    private func arithmetic(_ node: InfixOperatorExprSyntax, _ op: String) {
        let left = node.leftOperand.trimmedDescription
        let right = node.rightOperand.trimmedDescription
        change(node, "operand.left", left)
        guard left != right else { return }
        change(node, "operand.right", right)
        if ["-", "/", "%", "&-"].contains(op) || node.leftOperand.is(StringLiteralExprSyntax.self) {
            let first = node.rightOperand.is(InfixOperatorExprSyntax.self) ? "(\(right))" : right
            let last = node.leftOperand.is(InfixOperatorExprSyntax.self) ? "(\(left))" : left
            change(node, "operand.swap", "\(first) \(op) \(last)")
        }
    }

    override func visit(_ node: PrefixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if node.operator.text == "..." { change(node.operator, "range.open", "..<") }
        return .visitChildren
    }

    override func visit(_ node: IntegerLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        guard let value = node.representedLiteralValue else { return .skipChildren }
        if node.parent?.is(ExpressionPatternSyntax.self) == true, value < Int.max {
            change(node, "pattern.increment", String(value + 1))
        }
        if node.parent?.is(ReturnStmtSyntax.self) == true {
            for constant in ["Int.min", "Int.max", "~" + node.literal.text] {
                change(node, "integer.boundary", constant)
            }
        }
        if value > 1, node.parent?.is(PrefixOperatorExprSyntax.self) == false {
            let negative = "-" + node.literal.text
            change(node, "integer.negate", node.parent?.as(ExprSyntax.self) != nil ? "(\(negative))" : negative)
        }
        return .skipChildren
    }

    override func visit(_ node: FloatLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        let literal = node.literal.text
        for value in ["0.0", literal + ".nextUp", literal + ".nextDown", "Double.infinity", "Double.nan"] {
            change(node, "float.boundary", value)
        }
        return .skipChildren
    }
}

class FlowBranches: FlowValues {
    override func visit(_ node: ConditionElementSyntax) -> SyntaxVisitorContinueKind {
        if case let .expression(expr) = node.condition {
            change(expr, "condition.negate", "!(\(expr.trimmedDescription))")
        }
        return .visitChildren
    }

    override func visit(_ node: ConditionElementListSyntax) -> SyntaxVisitorContinueKind {
        guard extended, node.count > 1 else { return .visitChildren }
        for index in node.indices {
            var remaining = node
            remaining.remove(at: index)
            if var last = remaining.last {
                last.trailingComma = nil
                remaining[remaining.index(before: remaining.endIndex)] = last
            }
            change(node, "condition.drop", remaining.trimmedDescription)
        }
        return .visitChildren
    }

    override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
        if extended, case let .codeBlock(other) = node.elseBody {
            var variant = node
            variant.body = other.trimmed
            variant.body.trailingTrivia = node.body.trailingTrivia
            variant.elseBody = .codeBlock(node.body.trimmed)
            change(node, "if.swap", variant.trimmedDescription)
        }
        return .visitChildren
    }

    override func visit(_ node: SwitchCaseListSyntax) -> SyntaxVisitorContinueKind {
        guard extended, node.count > 1 else { return .visitChildren }
        for index in node.indices {
            guard let entry = node[index].as(SwitchCaseSyntax.self), entry.label.is(SwitchCaseLabelSyntax.self) else { continue }
            change(entry, "case.remove", "", throughTrivia: entry.trailingTrivia == .space)
            if node.index(after: index) != node.endIndex {
                let suffix = entry.statements.last?.semicolon == nil ? "" : ";"
                change(entry.statements, "case.fallthrough", "fallthrough" + suffix)
            }
        }
        return .visitChildren
    }

    override func visit(_ node: WhereClauseSyntax) -> SyntaxVisitorContinueKind {
        change(node.condition, "where.true", "true")
        return .visitChildren
    }
}

final class FlowVisitor: FlowBranches {
    override func visit(_ node: LabeledExprSyntax) -> SyntaxVisitorContinueKind {
        if let label = node.label, let call = node.parent?.parent?.as(FunctionCallExprSyntax.self),
           call.calledExpression.trimmedDescription == "stride", ["through", "to"].contains(label.text) {
            change(label, "stride.boundary", label.text == "to" ? "through" : "to")
        }
        return .visitChildren
    }

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        guard node.awaitKeyword == nil else { return .visitChildren }
        let sequence = node.sequence
        let raw = sequence.trimmedDescription
        let base = sequence.is(InfixOperatorExprSyntax.self) ? "(\(raw))" : raw
        change(sequence, "loop.reverse", base + ".reversed()")
        change(sequence, "loop.first", base + ".prefix(1)")
        let integerList = sequence.as(ArrayExprSyntax.self)?.elements.allSatisfy { $0.expression.is(IntegerLiteralExprSyntax.self) }
        change(sequence, "loop.empty", integerList == true ? "[Int]()" : base + ".prefix(0)")
        return .visitChildren
    }

    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        change(node.whileKeyword, "loop.once", "if")
        return .visitChildren
    }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        change(node, "loop.pretest", "while \(node.condition.trimmedDescription) \(node.body.trimmedDescription)")
        return .visitChildren
    }

    override func visit(_ node: ContinueStmtSyntax) -> SyntaxVisitorContinueKind {
        change(node.continueKeyword, "continue.break", "break")
        return .visitChildren
    }

    override func visit(_ node: BreakStmtSyntax) -> SyntaxVisitorContinueKind {
        redirect(node)
        change(node, "break.remove", "()")
        return .visitChildren
    }

    override func visit(_ node: DeferStmtSyntax) -> SyntaxVisitorContinueKind {
        change(node, "defer.remove", "()")
        change(node, "defer.eager", node.body.statements.trimmedDescription)
        return .visitChildren
    }
}
