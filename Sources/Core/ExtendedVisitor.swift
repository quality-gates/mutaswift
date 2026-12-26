import SwiftSyntax

class ExtendedVisitor: SyntaxVisitor {
    let path: String
    let locations: SourceLocationConverter
    private(set) var changes = [Mutation]()

    init(path: String, tree: Syntax) {
        self.path = path
        locations = SourceLocationConverter(fileName: path, tree: tree)
        super.init(viewMode: .sourceAccurate)
    }

    func change(_ node: some SyntaxProtocol, _ kind: String, _ replacement: String, throughTrivia: Bool = false) {
        guard node.trimmedDescription != replacement else { return }
        let start = node.positionAfterSkippingLeadingTrivia
        let position = locations.location(for: start)
        let end = throughTrivia ? node.endPosition : node.endPositionBeforeTrailingTrivia
        changes.append(Mutation(path: path, line: position.line, column: position.column,
                                kind: "extended." + kind, start: start.utf8Offset,
                                end: end.utf8Offset, replacement: replacement))
    }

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
