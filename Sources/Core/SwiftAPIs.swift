import SwiftSyntax

class SwiftAPIs: CollectionLiterals {
    private static let roundingRules = [
        "toNearestOrEven": "toNearestOrAwayFromZero", "toNearestOrAwayFromZero": "toNearestOrEven",
        "towardZero": "awayFromZero", "awayFromZero": "towardZero"
    ]
    private static let calendarUnits = [
        "year": "month", "month": "year", "day": "weekday", "weekday": "day",
        "hour": "minute", "minute": "second", "second": "minute",
        "weekOfYear": "weekOfMonth", "weekOfMonth": "weekOfYear"
    ]
    private static let byteOrders = ["littleEndian": "bigEndian", "bigEndian": "littleEndian"]

    func apiCall(_ node: FunctionCallExprSyntax) {
        guard node.trailingClosure == nil else { return }
        let callee = node.calledExpression
        let member = callee.as(MemberAccessExprSyntax.self)
        if let member, member.base != nil {
            memberCall(member, node.arguments)
        }
        let name = member?.declName.baseName.text ?? callee.as(DeclReferenceExprSyntax.self)?.baseName.text
        if name == "zip", member == nil || member?.base?.trimmedDescription == "Swift" {
            zipInputs(node.arguments)
        }
    }

    private func memberCall(_ member: MemberAccessExprSyntax, _ arguments: LabeledExprListSyntax) {
        guard let first = arguments.first, first.label == nil else { return }
        switch (member.declName.baseName.text, arguments.count) {
        case ("rounded", 1):
            replaceCase(first.expression, "rounding", Self.roundingRules)
        case ("component", 2) where arguments.last?.label?.text == "from":
            replaceCase(first.expression, "calendar", Self.calendarUnits)
        default: break
        }
    }

    func apiMember(_ node: MemberAccessExprSyntax) {
        guard let alternate = Self.byteOrders[node.declName.baseName.text], node.base != nil,
              node.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id != node.id else { return }
        replaceMember(node, "endian", alternate)
    }

    private func replaceCase(_ expression: ExprSyntax, _ kind: String, _ cases: [String: String]) {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              let alternate = cases[member.declName.baseName.text] else { return }
        replaceMember(member, kind, alternate)
    }

    private func replaceMember(_ node: MemberAccessExprSyntax, _ kind: String, _ alternate: String) {
        var variant = node
        variant.declName.baseName.tokenKind = .identifier(alternate)
        change(node, kind, variant.trimmedDescription)
    }

    private func zipInputs(_ arguments: LabeledExprListSyntax) {
        guard arguments.count == 2, arguments.allSatisfy({ $0.label == nil }) else { return }
        for argument in arguments {
            if let call = argument.expression.as(FunctionCallExprSyntax.self) { align(call) }
        }
    }

    private func align(_ call: FunctionCallExprSyntax) {
        guard call.arguments.isEmpty, call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "dropFirst", let base = member.base,
              !base.is(OptionalChainingExprSyntax.self) else { return }
        change(call, "zip", base.trimmedDescription)
    }
}
