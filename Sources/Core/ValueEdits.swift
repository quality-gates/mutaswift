import SwiftSyntax

class NestedOptionalEdits: ExtendedVisitor {
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard isSomeNil(node),
              let type = node.parent?.parent?.as(PatternBindingSyntax.self)?.typeAnnotation?.type,
              let wrapped = unwrap(type), unwrap(wrapped) != nil else { return .visitChildren }
        change(node, "nested.none", "nil")
        return .visitChildren
    }

    private func isSomeNil(_ node: FunctionCallExprSyntax) -> Bool {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "some", member.base == nil,
              node.arguments.count == 1, let argument = node.arguments.first, argument.label == nil,
              argument.expression.is(NilLiteralExprSyntax.self), node.trailingClosure == nil else { return false }
        return true
    }

    private func unwrap(_ type: TypeSyntax) -> TypeSyntax? {
        if let optional = type.as(OptionalTypeSyntax.self) { return optional.wrappedType }
        guard let name = type.as(IdentifierTypeSyntax.self), name.name.text == "Optional",
              let arguments = name.genericArgumentClause?.arguments, arguments.count == 1 else { return nil }
        return arguments.first?.argument.as(TypeSyntax.self)
    }
}

class ObserverEdits: NestedOptionalEdits {
    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind {
        guard node.accessorSpecifier.text == "didSet", node.parameters == nil,
              let binding = node.parent?.parent?.parent?.as(PatternBindingSyntax.self),
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              name != "oldValue", let body = node.body else { return .visitChildren }
        replaceReferences(in: body, with: name)
        return .visitChildren
    }

    private func replaceReferences(in body: CodeBlockSyntax, with name: String) {
        for item in body.statements {
            guard let expression = item.item.as(ExprSyntax.self) else { break }
            if let assignment = expression.as(InfixOperatorExprSyntax.self) {
                replaceOldValue(assignment.rightOperand, with: name)
            } else if let call = expression.as(FunctionCallExprSyntax.self) {
                for argument in call.arguments { replaceOldValue(argument.expression, with: name) }
            }
        }
    }

    private func replaceOldValue(_ expression: ExprSyntax, with name: String) {
        if expression.as(DeclReferenceExprSyntax.self)?.baseName.text == "oldValue" {
            change(expression, "observer.current", name)
        }
    }
}

final class ValueEdits: ObserverEdits {
    override func visit(_ node: ThrowStmtSyntax) -> SyntaxVisitorContinueKind {
        guard let value = node.expression.as(MemberAccessExprSyntax.self), value.base == nil,
              let function = enclosingFunction(node),
              let type = function.signature.effectSpecifiers?.throwsClause?.type?.as(IdentifierTypeSyntax.self),
              let items = function.parent?.parent?.as(CodeBlockItemListSyntax.self) else { return .visitChildren }
        for item in items {
            guard let error = item.item.as(EnumDeclSyntax.self), error.name.text == type.name.text else { continue }
            replaceCase(value, in: error)
        }
        return .visitChildren
    }

    private func replaceCase(_ value: MemberAccessExprSyntax, in error: EnumDeclSyntax) {
        guard error.inheritanceClause?.inheritedTypes.contains(where: {
            ["Error", "Swift.Error"].contains($0.type.trimmedDescription)
        }) == true else { return }
        let names = error.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }
            .flatMap { $0.elements.filter { $0.parameterClause == nil }.map { $0.name.text } }
        let original = value.declName.baseName.text
        if names.contains(original) {
            for name in names where name != original { change(value, "typed.error", "." + name) }
        }
    }

    private func enclosingFunction(_ node: ThrowStmtSyntax) -> FunctionDeclSyntax? {
        var ancestor = node.parent
        while let current = ancestor {
            if let function = current.as(FunctionDeclSyntax.self) { return function }
            if current.is(ClosureExprSyntax.self) || current.is(DoStmtSyntax.self) || current.as(DeclSyntax.self) != nil {
                return nil
            }
            ancestor = current.parent
        }
        return nil
    }
}
