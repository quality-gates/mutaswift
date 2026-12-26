import SwiftSyntax

class ExtendedVisitor: SyntaxVisitor {
    let extended: Bool
    let path: String
    let locations: SourceLocationConverter
    private(set) var changes = [Mutation]()

    init(path: String, locations: SourceLocationConverter, extended: Bool) {
        self.extended = extended
        self.path = path
        self.locations = locations
        super.init(viewMode: .sourceAccurate)
    }

    func change(_ node: some SyntaxProtocol, _ kind: String, _ replacement: String, throughTrivia: Bool = false,
                through last: Syntax? = nil) {
        guard extended || DefaultCatalog.includes(kind, node, replacement) else { return }
        guard last != nil || node.trimmedDescription != replacement else { return }
        let start = node.positionAfterSkippingLeadingTrivia
        let position = locations.location(for: start)
        let end = last?.endPositionBeforeTrailingTrivia ?? (throughTrivia ? node.endPosition : node.endPositionBeforeTrailingTrivia)
        changes.append(Mutation(path: path, line: position.line, column: position.column,
                                kind: "extended." + kind, start: start.utf8Offset,
                                end: end.utf8Offset, replacement: replacement))
    }

    override func visit(_ node: EnumCaseDeclSyntax) -> SyntaxVisitorContinueKind { extended ? .visitChildren : .skipChildren }
    override func visit(_ node: ExpressionPatternSyntax) -> SyntaxVisitorContinueKind { extended ? .visitChildren : .skipChildren }
    override func visit(_ node: KeyPathExprSyntax) -> SyntaxVisitorContinueKind { extended ? .visitChildren : .skipChildren }
    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: IfConfigClauseSyntax) -> SyntaxVisitorContinueKind {
        if let elements = node.elements { walk(elements) }
        return .skipChildren
    }
}

struct Patch: Hashable {
    let start: Int
    let end: Int
    let replacement: String

    init(_ edit: Mutation) {
        start = edit.start
        end = edit.end
        replacement = edit.replacement
    }
}
