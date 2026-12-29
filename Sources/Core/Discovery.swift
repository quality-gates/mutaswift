import SwiftOperators
import SwiftParser
import SwiftSyntax

enum DiscoveryError: Error {
    case invalidSyntax(String)
}

func discover(_ source: String, path: String, exhaustive: Bool = false, extended: Bool = false) throws -> [Mutation] {
    let file = Parser.parse(source: source)
    guard !file.hasError else { throw DiscoveryError.invalidSyntax(path) }
    let tree = OperatorTable.standardOperators.foldAll(file) { _ in }
    let visitor = Discovery(path: path, tree: tree, exhaustive: exhaustive)
    visitor.walk(tree)
    let locations = visitor.locations
    var rules: [ExtendedVisitor] = [
        FlowVisitor(path: path, locations: locations, extended: extended),
        LibraryVisitor(path: path, locations: locations, extended: extended)
    ]
    if extended { rules.append(BindingVisitor(path: path, locations: locations, extended: true)) }
    rules.append(EffectVisitor(path: path, locations: locations, extended: extended))
    rules.append(ValueEdits(path: path, locations: locations, extended: extended))
    var seen = Set(visitor.mutations.map { Patch($0) })
    for rule in rules {
        rule.walk(tree)
        visitor.mutations += rule.changes.filter { seen.insert(Patch($0)).inserted }
    }
    guard source.contains("mutator-disable-next-line") else { return visitor.mutations }
    return applyDirectives(visitor.mutations, tree: tree, locations: visitor.locations)
}

private class MutationVisitor: SyntaxVisitor {
    let path: String
    let locations: SourceLocationConverter
    var mutations: [Mutation] = []

    let exhaustive: Bool

    init(path: String, tree: Syntax, exhaustive: Bool) {
        self.exhaustive = exhaustive
        self.path = path
        locations = SourceLocationConverter(fileName: path, tree: tree)
        super.init(viewMode: .sourceAccurate)
    }

    func emit(_ expression: some ExprSyntaxProtocol, _ kind: String, _ replacement: String) {
        let start = expression.positionAfterSkippingLeadingTrivia
        let position = locations.location(for: start)
        mutations.append(Mutation(
            path: path, line: position.line, column: position.column, kind: kind,
            start: start.utf8Offset, end: expression.endPositionBeforeTrailingTrivia.utf8Offset,
            replacement: replacement
        ))
    }

    override func visit(_ node: IfConfigClauseSyntax) -> SyntaxVisitorContinueKind {
        if let elements = node.elements { walk(elements) }
        return .skipChildren
    }

    override func visit(_ node: EnumCaseDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ExpressionPatternSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: KeyPathExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
}

private class Operators: MutationVisitor {
    static let operators: [String: (String, [String])] = [
        "==": ("comparison", ["!="]), "!=": ("comparison", ["=="]),
        "===": ("comparison", ["!=="]), "!==": ("comparison", ["==="]),
        "<": ("comparison", [">=", "<="]), "<=": ("comparison", [">", "<"]),
        ">": ("comparison", ["<=", ">="]), ">=": ("comparison", ["<", ">"]),
        "&&": ("logical", ["||"]), "||": ("logical", ["&&"]),
        "+": ("arithmetic", ["-"]), "-": ("arithmetic", ["+"]),
        "*": ("arithmetic", ["/"]), "/": ("arithmetic", ["*"]), "%": ("arithmetic", ["/"]),
        "&+": ("overflow", ["&-"]), "&-": ("overflow", ["&+"]), "&*": ("overflow", ["&+"]),
        "|": ("bitwise", ["&"]), "&": ("bitwise", ["|"]), "^": ("bitwise", ["&"]),
        "<<": ("shift", [">>"]), ">>": ("shift", ["<<"]),
        "&<<": ("shift", ["&>>"]), "&>>": ("shift", ["&<<"]),
        "+=": ("assignment", ["-="]), "-=": ("assignment", ["+="]),
        "*=": ("assignment", ["/="]), "/=": ("assignment", ["*="]),
        "%=": ("assignment", ["/="]), "|=": ("assignment", ["&="]),
        "&=": ("assignment", ["|="]), "^=": ("assignment", ["&="]),
        "<<=": ("assignment", [">>="]), ">>=": ("assignment", ["<<="])
    ]

    static let families = [
        ["<", "<=", ">", ">=", "==", "!="],
        ["+", "-", "*", "/", "%"],
        ["|", "&", "^"]
    ]

    func variants(_ symbol: String, _ standard: [String]) -> [String] {
        guard exhaustive, let family = Self.families.first(where: { $0.contains(symbol) }) else {
            return standard
        }
        return family.filter { $0 != symbol }
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        let symbol = node.operator.trimmedDescription
        let left = node.leftOperand
        let right = node.rightOperand
        if symbol == "??" {
            emit(node, "coalescing", right.trimmedDescription)
        } else if let (kind, alternatives) = Self.operators[symbol] {
            binary(node, kind, variants(symbol, alternatives))
            if kind == "logical" {
                emit(node, "logical.left", left.trimmedDescription)
                emit(node, "logical.right", right.trimmedDescription)
            }
        }
        return .visitChildren
    }

    func binary(_ node: InfixOperatorExprSyntax, _ kind: String, _ alternatives: [String]) {
        let left = node.leftOperand
        let right = node.rightOperand
        if node.operator.trimmedDescription.hasPrefix("+") && (isText(left) || isText(right)) { return }
        for op in alternatives {
            emit(node, kind, "\(left.trimmedDescription) \(op) \(right.trimmedDescription)")
        }
    }

    func isText(_ node: ExprSyntax) -> Bool {
        if let infix = node.as(InfixOperatorExprSyntax.self), infix.operator.trimmedDescription == "+" {
            return isText(infix.leftOperand) || isText(infix.rightOperand)
        }
        if let call = node.as(FunctionCallExprSyntax.self) {
            return call.calledExpression.trimmedDescription == "String"
        }
        return node.is(StringLiteralExprSyntax.self) || node.is(ArrayExprSyntax.self)
    }

    override func visit(_ node: PrefixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if ["!", "-", "~", "+"].contains(node.operator.text) {
            emit(node, "prefix", node.expression.trimmedDescription)
        }
        return .visitChildren
    }

    override func visit(_ node: TernaryExprSyntax) -> SyntaxVisitorContinueKind {
        emit(node, "ternary.then", node.thenExpression.trimmedDescription)
        emit(node, "ternary.else", node.elseExpression.trimmedDescription)
        let swap = "\(node.condition.trimmedDescription) ? \(node.elseExpression.trimmedDescription) : \(node.thenExpression.trimmedDescription)"
        emit(node, "ternary.swap", swap)
        return .visitChildren
    }
}

private class Branches: Operators {
    override func visit(_ node: ConditionElementSyntax) -> SyntaxVisitorContinueKind {
        if case let .expression(condition) = node.condition, !condition.is(BooleanLiteralExprSyntax.self) {
            emit(condition, "condition.false", "false")
            if node.parent?.parent?.is(WhileStmtSyntax.self) == false {
                emit(condition, "condition.true", "true")
            }
        }
        return .visitChildren
    }

    override func visit(_ node: WhereClauseSyntax) -> SyntaxVisitorContinueKind {
        emit(node.condition, "where", "false")
        return .visitChildren
    }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        emit(node.condition, "repeat", "false")
        return .visitChildren
    }
}

private class Calls: Branches {
    static let replacements = [
        "uppercased": "lowercased", "lowercased": "uppercased",
        "hasPrefix": "hasSuffix", "hasSuffix": "hasPrefix",
        "dropFirst": "dropLast", "dropLast": "dropFirst",
        "prefix": "suffix", "suffix": "prefix",
        "min": "max", "max": "min"
    ]
    static let sideEffects: Set<String> = [
        "append", "removeAll", "sort", "reverse", "shuffle", "toggle",
        "formUnion", "formIntersection", "subtract", "swapAt"
    ]

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let member = node.calledExpression.as(MemberAccessExprSyntax.self) {
            method(node, member)
        } else if let name = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            function(node, name)
        }
        return .visitChildren
    }

    func method(_ call: FunctionCallExprSyntax, _ member: MemberAccessExprSyntax) {
        let name = member.declName.baseName.text
        if Self.sideEffects.contains(name), call.parent?.is(CodeBlockItemSyntax.self) == true {
            emit(call, "call.remove", "()")
        }
        if let other = Self.replacements[name], call.arguments.first?.label == nil {
            var variant = member
            variant.declName.baseName.tokenKind = .identifier(other)
            emit(call, "method", call.with(\.calledExpression, ExprSyntax(variant)).trimmedDescription)
        }
    }

    func function(_ call: FunctionCallExprSyntax, _ reference: DeclReferenceExprSyntax) {
        let name = reference.baseName.text
        if name == "min" || name == "max" {
            var variant = reference
            variant.baseName.tokenKind = .identifier(name == "min" ? "max" : "min")
            emit(call, "extremum", call.with(\.calledExpression, ExprSyntax(variant)).trimmedDescription)
        }
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.declName.baseName.text
        if node.base != nil, name == "first" || name == "last" {
            var variant = node
            variant.declName.baseName.tokenKind = .identifier(name == "first" ? "last" : "first")
            if let call = node.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == node.id {
                emit(call, "collection", call.with(\.calledExpression, ExprSyntax(variant)).trimmedDescription)
            } else {
                emit(node, "collection", variant.trimmedDescription)
            }
        }
        return .visitChildren
    }

    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
        if node.questionOrExclamationMark?.text == "?" {
            emit(node, "try.optional", "nil")
        }
        return .visitChildren
    }
}

private final class Discovery: Calls {
    override func visit(_ node: BooleanLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        emit(node, "boolean", node.literal.text == "true" ? "false" : "true")
        return .skipChildren
    }

    override func visit(_ node: IntegerLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        guard let integer = node.representedLiteralValue else { return .skipChildren }
        if exhaustive { constants(node, integer) }
        if integer > 0 {
            emit(node, "integer.decrement", String(integer - 1))
        }
        if integer < Int.max {
            emit(node, "integer.increment", String(integer + 1))
        }
        return .skipChildren
    }

    func constants(_ node: IntegerLiteralExprSyntax, _ integer: Int) {
        emit(node, "integer.constant", "-1")
        for candidate in [0, 1] where candidate < integer - 1 {
            emit(node, "integer.constant", String(candidate))
        }
    }

    override func visit(_ node: FloatLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        emit(node, "float", "-\(node.literal.text)")
        return .skipChildren
    }

    override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        if let value = node.representedLiteralValue, value.count <= 1 {
            emit(node, "string", value == "x" ? #""y""# : #""x""#)
        } else {
            emit(node, "string", #""""#)
        }
        return .visitChildren
    }

    override func visit(_ node: ArrayExprSyntax) -> SyntaxVisitorContinueKind {
        if isConstructor(node) { return .skipChildren }
        if !node.elements.isEmpty, !isMetatype(node) { emit(node, "array", "[]") }
        return .visitChildren
    }

    override func visit(_ node: DictionaryExprSyntax) -> SyntaxVisitorContinueKind {
        if isConstructor(node) { return .skipChildren }
        if case .elements = node.content, !isMetatype(node) { emit(node, "dictionary", "[:]") }
        return .visitChildren
    }
}

private func isConstructor(_ node: some ExprSyntaxProtocol) -> Bool {
    if isMetatype(node), let member = node.parent?.as(MemberAccessExprSyntax.self) {
        return isConstructor(member)
    }
    return node.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id == node.id
        || node.parent?.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "init"
}

private func isMetatype(_ node: some ExprSyntaxProtocol) -> Bool {
    return node.parent?.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "self"
}
