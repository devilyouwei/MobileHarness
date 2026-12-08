import FunctionContracts

public struct ActionRegistration: Sendable {
    public let documentation: CapabilityDocumentation?
    public let alias: String
    public let path: ActionPath
    public let tagForm: ActionTagForm
    public var defaultChannel: String { path.nodePath }
    public let runsInSession: Bool
    public let requiredParameters: Set<String>
    public let optionalParameters: Set<String>

    public init(alias: String, declaration: ActionDeclaration) {
        let path = declaration.path
        self.init(
            alias: alias, path: .init(domain: path.domain, module: path.module, function: path.function),
            requiredParameters: Set(declaration.parameters.filter(\.required).map(\.name)),
            optionalParameters: Set(declaration.parameters.filter { !$0.required }.map(\.name)),
            tagForm: declaration.tagForm ?? .single, runsInSession: declaration.route == .session)
    }

    public init(
        alias: String, path: ActionPath,
        requiredParameters: Set<String> = [], optionalParameters: Set<String> = [],
        tagForm: ActionTagForm = .single, documentation: CapabilityDocumentation? = nil,
        runsInSession: Bool = false
    ) {
        self.tagForm = tagForm
        self.documentation = documentation
        self.alias = alias
        self.path = path
        self.runsInSession = runsInSession
        self.requiredParameters = requiredParameters
        self.optionalParameters = optionalParameters
    }
}

/// Code-owned output permission. It has no model alias or prompt documentation.
public struct InternalAction: Sendable {
    public let path: ActionPath
    public var channel: String { path.nodePath }
    public let requiredParameters: Set<String>
    public let optionalParameters: Set<String>

    public init(
        domain: String, module: String, function: String,
        required: Set<String> = [], optional: Set<String> = []
    ) {
        path = ActionPath(domain: domain, module: module, function: function)
        requiredParameters = required
        optionalParameters = optional
    }

    public func call(_ parameters: [String: String] = [:]) throws -> ActionCall {
        try CapabilityRegistry.validate(parameters, required: requiredParameters, optional: optionalParameters)
        return ActionCall(actionPath: path, parameters: parameters)
    }
}
