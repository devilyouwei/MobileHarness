import FunctionContracts

public struct ActionRegistration: Sendable {
    public let documentation: CapabilityDocumentation?
    public let alias: String
    public let path: ActionIdentifier
    public let tagForm: ActionTagForm
    public let route: ActionDeclaration.Route
    public let requiredParameters: Set<String>
    public let optionalParameters: Set<String>

    public init(alias: String, declaration: ActionDeclaration) {
        let path = declaration.path
        self.init(
            alias: alias, path: path,
            requiredParameters: Set(declaration.parameters.filter(\.required).map(\.name)),
            optionalParameters: Set(declaration.parameters.filter { !$0.required }.map(\.name)),
            tagForm: declaration.tagForm ?? .single, route: declaration.route ?? .scheduled)
    }

    public init(
        alias: String, path: ActionIdentifier,
        requiredParameters: Set<String> = [], optionalParameters: Set<String> = [],
        tagForm: ActionTagForm = .single, documentation: CapabilityDocumentation? = nil,
        route: ActionDeclaration.Route = .scheduled
    ) {
        self.tagForm = tagForm
        self.documentation = documentation
        self.alias = alias
        self.path = path
        self.route = route
        self.requiredParameters = requiredParameters
        self.optionalParameters = optionalParameters
    }
}

/// Code-owned output permission. It has no model alias or prompt documentation.
public struct InternalAction: Sendable {
    public let path: ActionIdentifier
    public let requiredParameters: Set<String>
    public let optionalParameters: Set<String>

    public init(
        domain: String, module: String, function: String,
        required: Set<String> = [], optional: Set<String> = []
    ) {
        path = ActionIdentifier(domain: domain, module: module, function: function)
        requiredParameters = required
        optionalParameters = optional
    }

    package init(_ declaration: ActionDeclaration, required: Set<String>? = nil) {
        let member = declaration.path
        self.init(
            domain: member.domain, module: member.module, function: member.function,
            required: required ?? Set(declaration.parameters.filter(\.required).map(\.name)))
    }
}
