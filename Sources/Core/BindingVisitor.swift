import SwiftParser
import SwiftSyntax

final class BindingScope {
    var values = [String: PatternBindingSyntax]()
    var constructors = [String: String]()
    var functions = [String: FunctionDeclSyntax]()
    var fields = [String: [String]]()
    var cases = [String: [String]]()

    func nested() -> BindingScope {
        let child = BindingScope()
        child.functions = functions
        child.fields = fields
        child.cases = cases
        return child
    }
}

class BindingContext: ExtendedVisitor {
    private var scopes = [BindingScope()]
    var scope: BindingScope { scopes.last! }

    override func visit(_ node: CodeBlockItemListSyntax) -> SyntaxVisitorContinueKind {
        scopes.append(scope.nested())
        return .visitChildren
    }

    override func visitPost(_ node: CodeBlockItemListSyntax) { scopes.removeLast() }

    override func visit(_ node: MemberBlockItemListSyntax) -> SyntaxVisitorContinueKind {
        scopes.append(scope.nested())
        return .visitChildren
    }

    override func visitPost(_ node: MemberBlockItemListSyntax) { scopes.removeLast() }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        scope.fields[node.name.text] = node.memberBlock.members.compactMap {
            $0.decl.as(VariableDeclSyntax.self)
        }.flatMap { $0.bindings.compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text } }
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        scope.cases[node.name.text] = node.memberBlock.members.compactMap {
            $0.decl.as(EnumCaseDeclSyntax.self)
        }.flatMap { $0.elements.filter { $0.parameterClause == nil }.map { $0.name.text } }
        return .visitChildren
    }

    override func visitPost(_ node: PatternBindingSyntax) {
        guard let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { return }
        let value = node.initializer?.value
        if let call = value?.as(FunctionCallExprSyntax.self), call.arguments.isEmpty, call.trailingClosure == nil {
            let callee = call.calledExpression.trimmedDescription
            if let twin = scope.constructors[callee] { change(call, "alias", twin) }
            scope.constructors[callee] = name
        }
        if let reference = value?.as(DeclReferenceExprSyntax.self),
           let previous = scope.values[reference.baseName.text]?.initializer?.value,
           node.parent?.parent?.as(VariableDeclSyntax.self)?.modifiers.contains(where: { $0.name.text == "lazy" }) == true {
            change(reference, "lazy", previous.trimmedDescription)
        }
        scope.values[name] = node
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.text
        if name == "newValue", node.parent?.is(InfixOperatorExprSyntax.self) == true {
            change(node, "setter", "0")
        }
        guard node.parent?.is(ReturnStmtSyntax.self) == true || node.parent?.is(AwaitExprSyntax.self) == true ||
            node.parent?.parent?.parent?.is(ExpressionSegmentSyntax.self) == true,
              let binding = scope.values[name] else { return .visitChildren }
        if binding.initializer?.value.is(BooleanLiteralExprSyntax.self) == true {
            change(node, "negate", "!" + name)
        }
        for other in scope.values.keys.sorted() where other != name {
            change(node, "binding", other)
        }
        return .visitChildren
    }
}

class BindingProperties: BindingContext {
    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        let member = node.declName.baseName
        if let base = node.base?.as(DeclReferenceExprSyntax.self), let value = scope.values[base.baseName.text]?.initializer?.value {
            if let tuple = value.as(TupleExprSyntax.self), Int(member.text) != nil {
                (0..<tuple.elements.count).forEach { change(member, "tuple.index", String($0)) }
            } else if let type = value.as(FunctionCallExprSyntax.self)?.calledExpression.trimmedDescription {
                for field in scope.fields[type] ?? [] { change(member, "property", field) }
            }
        } else if let type = node.parent?.parent?.as(PatternBindingSyntax.self)?.typeAnnotation?.type.trimmedDescription {
            for sibling in scope.cases[type] ?? [] { change(member, "case", sibling) }
        }
        return .visitChildren
    }

    override func visit(_ node: KeyPathPropertyComponentSyntax) -> SyntaxVisitorContinueKind {
        let name = node.declName.baseName
        let siblings = scope.fields.values.filter { $0.contains(name.text) }.flatMap { $0 }
        for field in Set(siblings).sorted() { change(name, "keypath", field) }
        return .visitChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        if node.modifiers.contains(where: { $0.name.text == "weak" }) {
            var strong = node
            strong.modifiers = node.modifiers.filter { $0.name.text != "weak" }
            change(node, "retain", strong.trimmedDescription)
        }
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        if let signature = node.signature, signature.capture != nil, signature.parameterClause == nil {
            var revised = node
            revised.signature = nil
            change(node, "capture", revised.trimmedDescription)
        }
        return .visitChildren
    }
}

class BindingDeclarations: BindingProperties {
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        let name = node.name.text
        scope.functions[name] = node
        let parameters = node.signature.parameterClause.parameters
        defaults(parameters)
        guard let statements = node.body?.statements, !statements.isEmpty else { return .visitChildren }
        if node.signature.returnClause?.type.trimmedDescription == "Int", statements.count == 1,
           let expression = statements.first?.item.as(ExprSyntax.self) {
            change(expression, "return", "0")
        }
        if parameters.isEmpty, node.modifiers.contains(where: { $0.name.text == "override" }) {
            change(statements, "dispatch", "super.\(name)()")
        }
        return .visitChildren
    }

    private func defaults(_ parameters: FunctionParameterListSyntax) {
        for parameter in parameters {
            if let value = parameter.defaultValue?.value, value.is(IntegerLiteralExprSyntax.self) {
                change(value, "default", "8")
            }
        }
    }

    override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind {
        if node.returnClause.type.trimmedDescription == "Int",
           case .getter(let statements) = node.accessorBlock?.accessors {
            change(statements, "subscript", "0")
        }
        return .visitChildren
    }

    override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind {
        if node.expression?.is(NilLiteralExprSyntax.self) == true {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(FunctionDeclSyntax.self) || current.is(ClosureExprSyntax.self) { break }
                if let initializer = current.as(InitializerDeclSyntax.self) {
                    if initializer.optionalMark != nil { change(node, "initializer", "return") }
                    break
                }
                ancestor = current.parent
            }
        }
        return .visitChildren
    }

    override func visit(_ node: EnumCaseElementSyntax) -> SyntaxVisitorContinueKind {
        if let raw = node.rawValue?.value {
            if let value = raw.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue, value < Int.max {
                change(raw, "raw", String(value + 1))
            } else if let text = raw.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                      let last = text.utf8.last, (97..<122).contains(last) {
                change(raw, "raw", String(reflecting: String(text.dropLast()) + String(Unicode.Scalar(last + 1))))
            }
        }
        return .visitChildren
    }
}

final class BindingVisitor: BindingDeclarations {
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        swap(node.arguments)
        if node.arguments.count == 1, let function = scope.functions[node.calledExpression.trimmedDescription],
           function.signature.parameterClause.parameters.count == 1,
           let parameter = function.signature.parameterClause.parameters.first, let argument = node.arguments.first {
            if parameter.defaultValue != nil { change(node.arguments, "omit", "") }
            if function.signature.returnClause?.type.trimmedDescription == parameter.type.trimmedDescription {
                change(node, "bypass", argument.expression.trimmedDescription)
            }
        }
        return .visitChildren
    }

    override func visit(_ node: CodeBlockItemSyntax) -> SyntaxVisitorContinueKind {
        guard let expression = node.item.as(ExprSyntax.self) else { return .visitChildren }
        let target = expression.as(AwaitExprSyntax.self)?.expression ?? expression
        if let call = target.as(FunctionCallExprSyntax.self) {
            let method = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
            if method == "resume" || method == "finish" { return .visitChildren }
            let text = expression.trimmedDescription
            change(expression, "remove", "()")
            change(expression, "duplicate", text + "; " + text)
        }
        return .visitChildren
    }

    override func visit(_ node: TupleExprSyntax) -> SyntaxVisitorContinueKind {
        swap(node.elements)
        return .visitChildren
    }

    private func swap(_ values: LabeledExprListSyntax) {
        for (i, (a, b)) in zip(values, values.dropFirst()).enumerated() {
            let x = a.expression, y = b.expression
            guard x.trimmedDescription != y.trimmedDescription else { continue }
            var swapped = Array(values)
            swapped[i] = a.with(\.expression, y.trimmed.with(\.leadingTrivia, x.leadingTrivia)
                .with(\.trailingTrivia, x.trailingTrivia))
            swapped[i + 1] = b.with(\.expression, x.trimmed.with(\.leadingTrivia, y.leadingTrivia)
                .with(\.trailingTrivia, y.trailingTrivia))
            change(values, "swap", LabeledExprListSyntax(swapped).trimmedDescription)
        }
    }
}
