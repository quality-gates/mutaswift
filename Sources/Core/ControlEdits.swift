import SwiftSyntax

class ControlEdits: ExtendedVisitor {
    func regroup(_ node: InfixOperatorExprSyntax, _ op: String) {
        guard op == "+" || op == "-", let product = node.rightOperand.as(InfixOperatorExprSyntax.self),
              ["*", "/", "%"].contains(product.operator.trimmedDescription) else { return }
        let sum = node.leftOperand.trimmedDescription + " " + op + " " + product.leftOperand.trimmedDescription
        change(node, "precedence", "(\(sum)) \(product.operator.trimmedDescription) \(product.rightOperand.trimmedDescription)")
    }

    override func visit(_ node: ExpressionPatternSyntax) -> SyntaxVisitorContinueKind {
        if let call = node.expression.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.base == nil, member.declName.baseName.text == "some",
           call.arguments.count == 1, let value = call.arguments.first?.expression,
           value.is(IntegerLiteralExprSyntax.self) || value.is(BooleanLiteralExprSyntax.self) {
            change(value, "pattern.widen", "_")
        }
        return super.visit(node)
    }

    func redirect(_ node: BreakStmtSyntax) {
        guard let label = node.label else { return }
        var parent = node.parent
        var targets = 0
        while let current = parent {
            if let statement = current.as(LabeledStmtSyntax.self), statement.label.text == label.text {
                if targets > 1 { change(node, "break.label", "break") }
                return
            }
            if isTarget(current) { targets += 1 }
            parent = current.parent
        }
    }

    private func isTarget(_ node: Syntax) -> Bool {
        node.is(ForStmtSyntax.self) || node.is(WhileStmtSyntax.self) ||
            node.is(RepeatStmtSyntax.self) || node.is(SwitchExprSyntax.self)
    }

    override func visit(_ node: CodeBlockItemListSyntax) -> SyntaxVisitorContinueKind {
        var previous: DeferStmtSyntax?
        for item in node {
            let current = item.item.as(DeferStmtSyntax.self)
            if let previous, let current, previous.trimmedDescription != current.trimmedDescription {
                change(previous, "defer.order", current.trimmedDescription + "; " + previous.trimmedDescription,
                       through: Syntax(current))
            }
            previous = current
        }
        return .visitChildren
    }
}
