import SwiftSyntax

class OptionalVisitor: ExtendedVisitor {
    private var optionals = [[String: String]()]

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        var scope = [String: String]()
        if let function = node.parent?.as(FunctionDeclSyntax.self) {
            for parameter in function.signature.parameterClause.parameters {
                let name = parameter.secondName ?? parameter.firstName
                scope[name.text] = parameter.type.as(OptionalTypeSyntax.self)?.wrappedType.trimmedDescription ?? ""
            }
        }
        optionals.append(scope)
        return .visitChildren
    }

    override func visitPost(_ node: CodeBlockSyntax) {
        optionals.removeLast()
    }

    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        if let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text {
            optionals[optionals.count - 1][name] = node.typeAnnotation?.type
                .as(OptionalTypeSyntax.self)?.wrappedType.trimmedDescription ?? ""
        }
        return .visitChildren
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        guard extended || node.parent?.parent?.is(OptionalBindingConditionSyntax.self) == true,
              node.parent?.is(MemberAccessExprSyntax.self) != true,
              let type = optionals.reversed().lazy.compactMap({ $0[node.baseName.text] }).first,
              !type.isEmpty else { return .visitChildren }
        change(node, "optional.none", "Optional<\(type)>.none")
        if let sample = ["String": "\"\"", "Int": "3", "Bool": "true"][type] {
            change(node, "optional.some", "Optional.some(\(sample))")
        }
        return .visitChildren
    }

    override func visit(_ node: ForceUnwrapExprSyntax) -> SyntaxVisitorContinueKind {
        change(node, "unwrap.increment", "(\(node.expression.trimmedDescription) ?? 0) + 1")
        return .visitChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if node.operator.trimmedDescription == "??" {
            let left = node.leftOperand.trimmedDescription
            if let cast = node.rightOperand.as(AsExprSyntax.self) {
                var variant = cast
                variant.expression = node.leftOperand.trimmed.with(\.trailingTrivia, cast.expression.trailingTrivia)
                change(node, "coalesce.left", variant.trimmedDescription)
            } else {
                change(node, "coalesce.left", left)
            }
            if node.rightOperand.is(IntegerLiteralExprSyntax.self) {
                change(node, "coalesce.constant", "2")
            }
        }
        return .visitChildren
    }

}

class CastVisitor: OptionalVisitor {
    override func visit(_ node: IsExprSyntax) -> SyntaxVisitorContinueKind {
        alternate(node.type)
        return .visitChildren
    }

    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        if node.questionOrExclamationMark != nil { alternate(node.type) }
        return .visitChildren
    }

    private func alternate(_ type: TypeSyntax) {
        if let other = ["String": "Int", "Int": "String", "Bool": "Int", "Double": "Int"][type.trimmedDescription] {
            change(type, "cast", other)
        }
    }

}

final class EffectVisitor: CastVisitor {
    override func visit(_ node: ThrowStmtSyntax) -> SyntaxVisitorContinueKind {
        var enclosing = node.parent
        while let parent = enclosing {
            if let function = parent.as(FunctionDeclSyntax.self) {
                if function.signature.returnClause?.type.trimmedDescription == "Int" {
                    change(node, "throw.return", "return 2")
                }
                break
            }
            enclosing = parent.parent
        }
        return .visitChildren
    }

    override func visit(_ node: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
        for item in node.body.statements {
            if let value = item.item.as(ReturnStmtSyntax.self)?.expression, value.is(IntegerLiteralExprSyntax.self) {
                change(value, "catch.constant", "7")
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let member = node.calledExpression.as(MemberAccessExprSyntax.self) {
            let name = member.declName.baseName.text
            if name == "success" { failure(node) }
            if name == "flatMap", let item = node.trailingClosure?.statements.first?.item.as(ExprSyntax.self) {
                change(item, "flatMap.nil", "nil")
            }
            if name == "resume", let arg = node.arguments.first, arg.label?.text == "returning",
               arg.expression.is(IntegerLiteralExprSyntax.self) {
                change(arg.expression, "resume.constant", "8")
            }
        }
        return .visitChildren
    }

    private func failure(_ call: FunctionCallExprSyntax) {
        guard let binding = call.parent?.parent?.as(PatternBindingSyntax.self),
              let type = binding.typeAnnotation?.type.as(IdentifierTypeSyntax.self),
              type.name.text == "Result", let error = type.genericArgumentClause?.arguments.last,
              let items = binding.parent?.parent?.parent?.parent?.as(CodeBlockItemListSyntax.self) else { return }
        for item in items {
            guard let declaration = item.item.as(EnumDeclSyntax.self),
                  declaration.name.text == error.trimmedDescription else { continue }
            emitFailures(call, in: declaration)
        }
    }

    private func emitFailures(_ call: FunctionCallExprSyntax, in declaration: EnumDeclSyntax) {
        for member in declaration.memberBlock.members {
            if let cases = member.decl.as(EnumCaseDeclSyntax.self) {
                for element in cases.elements where element.parameterClause == nil {
                    change(call, "result.failure", ".failure(.\(element.name.text))")
                }
            }
        }
    }

    override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
        if node.expression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "value" {
            change(node, "await.zero", "0")
        }
        return .visitChildren
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.declName.baseName
        if name.text == "isCancelled" {
            change(node, "cancelled", "!" + node.trimmedDescription)
        }
        if let other = ["bufferingNewest": "bufferingOldest", "bufferingOldest": "bufferingNewest"][name.text] {
            change(name, "stream.buffer", other)
        }
        return .visitChildren
    }
}
