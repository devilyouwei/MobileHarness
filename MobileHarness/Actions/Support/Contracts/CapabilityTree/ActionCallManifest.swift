import Foundation

/// The inventory and byte costs describe one rendering. Calls resolve against its installation.
public struct ActionCallManifest: Sendable {
    public struct Node: Sendable, Equatable {
        public let path: String
        public let expanded: Bool
        /// Bytes of this Node's own section, excluding child Node sections.
        public let utf8Bytes: Int
    }

    public struct Action: Sendable {
        public let member: ActionMemberRef
        public let declaration: ActionDeclaration
        /// The Node section that presented the Action.
        public let node: String
        public let utf8Bytes: Int
        public var path: ActionIdentifier { declaration.path }
    }

    public struct State: Sendable, Equatable {
        public let path: ActionIdentifier
        public let node: String
        public let utf8Bytes: Int
    }

    public enum VerificationError: Error, Equatable, Sendable {
        case unknownAction(String)
        case unsupportedScope(String)
        case missingArgument(String)
        case unexpectedArgument(String)
        case invalidArgument(String)
    }

    public let nodes: [Node]
    public let actions: [Action]
    public let states: [State]
    private let index: [ActionIdentifier: Int]
    private let installed: InstalledActionIndex?

    init(nodes: [Node], actions: [Action], states: [State], installed: InstalledActionIndex?) {
        self.installed = installed
        self.nodes = nodes
        self.actions = actions
        self.states = states
        index = Dictionary(actions.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func action(at path: ActionIdentifier) -> Action? { index[path].map { actions[$0] } }

    /// Confirm that a resolved call names an installed Action with a supported form and well-typed arguments.
    /// A closing phase carries no arguments. Reads no caller state.
    public func resolve(_ request: FunctionRequest, scope: CallScope? = nil) throws -> ResolvedAction {
        try verify(request, scope: scope)
        guard let entry = installed?.entries[request.actionPath] else {
            throw VerificationError.unknownAction(request.actionPath.description)
        }
        var bound = request
        bound.member = entry.member
        return ResolvedAction(member: entry.member, request: bound, scope: scope, route: entry.declaration.route)
    }

    public func verify(_ request: FunctionRequest, scope: CallScope? = nil) throws {
        let name = request.actionPath.description
        guard let declaration = installed?.entries[request.actionPath]?.declaration else {
            throw VerificationError.unknownAction(name)
        }
        if scope != nil, declaration.tagForm?.acceptsPair != true { throw VerificationError.unsupportedScope(name) }
        if scope == .end {
            if let key = request.scalarArguments.keys.min() { throw VerificationError.unexpectedArgument(key) }
            return
        }
        let parameters = Dictionary(uniqueKeysWithValues: declaration.parameters.map { ($0.name, $0) })
        if let key = request.scalarArguments.keys.sorted().first(where: { parameters[$0] == nil }) {
            throw VerificationError.unexpectedArgument(key)
        }
        if let missing = declaration.parameters.first(where: { $0.required && request.scalarArguments[$0.name] == nil })
        {
            throw VerificationError.missingArgument(missing.name)
        }
        for (key, value) in request.scalarArguments.sorted(by: { $0.key < $1.key }) {
            guard let parameter = parameters[key], parameter.accepts(value) else {
                throw VerificationError.invalidArgument(key)
            }
        }
    }
}

extension ActionParameter {
    /// XML attributes arrive as text; native Tool arguments may carry typed scalars.
    fileprivate func accepts(_ value: ActionArgumentValue) -> Bool {
        let literal: String
        switch value {
        case .string(let text):
            let parsed: Bool =
                switch valueType {
                case .string: true
                case .integer: Int(text) != nil
                case .number: Double(text)?.isFinite == true
                case .boolean: Bool(text) != nil
                }
            guard parsed else { return false }
            literal = text
        case .integer, .number, .boolean:
            guard value.accepts(valueType) else { return false }
            literal = value.text
        }
        return values.isEmpty || values.contains(literal)
    }
}

/// Immutable proof of resolution against one installation. Live dispatch still checks authority.
public struct ResolvedAction: Sendable, Equatable {
    public let member: ActionMemberRef
    public let request: FunctionRequest
    public let scope: CallScope?
    public let route: ActionDeclaration.Route?
    fileprivate init(
        member: ActionMemberRef, request: FunctionRequest, scope: CallScope?, route: ActionDeclaration.Route?
    ) {
        self.route = route
        self.member = member
        self.request = request
        self.scope = scope
    }
}
