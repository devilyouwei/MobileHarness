import Foundation
import FunctionContracts

/// Immutable Agent-local capability snapshot, shared by prompt exposure, resolution and validation.
public struct CapabilityRegistry: Sendable {
    public let actions: [ActionRegistration]
    private let byAlias: [String: ActionRegistration]
    private let byPath: [ActionIdentifier: ActionRegistration]
    private var installed: InstalledActionIndex?
    var pairedAliases: Set<String> {
        installed?.pairedPaths ?? Set(actions.filter { $0.tagForm.acceptsPair }.map(\.alias))
    }

    public func action(named alias: String) -> ActionRegistration? {
        if let registration = byAlias[alias] { return registration }
        guard installed != nil, let path = ActionIdentifier(path: alias) else { return nil }
        return action(at: path)
    }

    public func action(at path: ActionIdentifier) -> ActionRegistration? {
        if let registration = byPath[path] { return registration }
        guard let entry = installed?.entries[path] else { return nil }
        return ActionRegistration(alias: path.description, declaration: entry.declaration)
    }
    public let tools: [ToolRegistration]
    public let internalActions: [InternalAction]
    public let internalTools: [InternalTool]
    public init(
        actions: [ActionRegistration] = [], tools: [ToolRegistration] = [],
        internalActions: [InternalAction] = [], internalTools: [InternalTool] = []
    )
        throws
    {
        let otherRegistrations = tools.count + internalActions.count + internalTools.count
        guard otherRegistrations <= 128, actions.count + otherRegistrations <= FunctionContractLimits.catalogFunctions
        else { throw GenerationError.limitExceeded }
        let paths = actions.map { $0.path.description } + tools.map(\.path)
        guard Set(paths).count == paths.count else { throw GenerationError.duplicateAlias }
        let aliases = actions.map(\.alias) + tools.map(\.alias)
        guard Set(aliases).count == aliases.count else { throw GenerationError.duplicateAlias }
        guard aliases.allSatisfy({ Self.validName($0) }),
            actions.allSatisfy({
                $0.path.isValid
                    && ($0.route != .context || $0.tagForm == .single)
            }),
            tools.allSatisfy({ Self.validPath($0.path) })
        else { throw GenerationError.invalidParameters }
        for action in actions {
            try Self.validateSchema(required: action.requiredParameters, optional: action.optionalParameters)
        }
        for tool in tools {
            try Self.validateSchema(required: tool.requiredParameters, optional: tool.optionalParameters)
        }
        for action in internalActions {
            guard action.path.isValid
            else { throw GenerationError.invalidParameters }
            try Self.validateSchema(required: action.requiredParameters, optional: action.optionalParameters)
        }
        for tool in internalTools {
            guard Self.validPath(tool.path) else { throw GenerationError.invalidParameters }
            try Self.validateSchema(required: tool.requiredParameters, optional: tool.optionalParameters)
        }
        self.internalActions = internalActions
        self.internalTools = internalTools
        byAlias = Dictionary(uniqueKeysWithValues: actions.map { ($0.alias, $0) })
        byPath = Dictionary(uniqueKeysWithValues: actions.map { ($0.path, $0) })
        self.actions = actions
        self.tools = tools
    }

    /// The advertised inventory remains scoped to the view. Only tree-backed XML uses installed paths.
    package init(view: ActionCapabilityView, grants: CapabilityRegistry) throws {
        try self.init(
            actions: view.declarations.map { .init(alias: $0.path.description, declaration: $0) },
            internalActions: grants.internalActions, internalTools: grants.internalTools)
        installed = view.installed
    }

    public func resolveAction(_ alias: String, parameters: [String: String], scope: CallScope? = nil) throws
        -> ActionCall
    {
        guard let action = action(named: alias) else { throw GenerationError.unknownCapability }
        guard scope == nil || action.tagForm.acceptsPair else {
            throw GenerationError.invalidParameters
        }
        if scope == .end {
            guard parameters.isEmpty else { throw GenerationError.invalidParameters }
        } else {
            try Self.validate(
                parameters, required: action.requiredParameters, optional: action.optionalParameters,
                ignoringUnknownKeys: scope == nil)
        }
        let values = parameters.filter { action.requiredParameters.union(action.optionalParameters).contains($0.key) }
        return ActionCall(actionPath: action.path, parameters: values, scope: scope)
    }

    public func resolveTool(_ alias: String, arguments: [String: String], id: String? = nil) throws -> NodeInvocation {
        try resolveTool(alias, scalarArguments: arguments.mapValues(ActionArgumentValue.string), id: id)
    }

    public func resolveTool(
        _ alias: String, scalarArguments arguments: [String: ActionArgumentValue], id: String? = nil
    ) throws -> NodeInvocation {
        guard let tool = tools.first(where: { $0.alias == alias }) else { throw GenerationError.unknownCapability }
        try Self.validate(arguments, required: tool.requiredParameters, optional: tool.optionalParameters)
        guard tool.invalidParameter(in: arguments) == nil else {
            throw GenerationError.invalidParameters
        }
        guard let member = ActionIdentifier(path: tool.path) else { throw GenerationError.unknownCapability }
        return NodeInvocation(
            id: id ?? UUID().uuidString, request: .init(actionPath: member, scalarArguments: arguments))
    }

    public func adding(
        internalActions: [InternalAction] = [], internalTools: [InternalTool] = []
    ) throws -> Self {
        var result = try Self(
            actions: actions, tools: tools,
            internalActions: self.internalActions + internalActions, internalTools: self.internalTools + internalTools)
        result.installed = installed
        return result
    }

    public func permits(_ call: ActionCall, allowContext: Bool = false) -> Bool {
        if let installed, let resolved = call.resolved {
            // A resolved XML call must still belong to this round's installation.
            guard installed.entries[call.actionPath]?.member == resolved.member else { return false }
            return resolved.route != .context || (allowContext && call.scope == nil)
        }
        return byPath[call.actionPath].map {
            guard $0.route != .context || (allowContext && call.scope == nil), $0.path == call.actionPath,
                let resolved = try? resolveAction($0.alias, parameters: call.parameters, scope: call.scope)
            else { return false }
            return Set(resolved.parameters.keys) == Set(call.parameters.keys)
        } == true
            || internalActions.contains {
                call.scope == nil && $0.path == call.actionPath
                    && (try? Self.validate(
                        call.parameters,
                        required: $0.requiredParameters, optional: $0.optionalParameters)) != nil
            }
    }

    public func permits(_ call: NodeInvocation) -> Bool {
        tools.contains {
            $0.path == call.path
                && (try? Self.validate(
                    call.scalarArguments,
                    required: $0.requiredParameters, optional: $0.optionalParameters)) != nil
                && $0.invalidParameter(in: call.scalarArguments) == nil
        }
            || internalTools.contains {
                $0.path == call.path
                    && (try? Self.validate(
                        call.scalarArguments,
                        required: $0.requiredParameters, optional: $0.optionalParameters)) != nil
            }
    }

    static func validPath(_ path: String) -> Bool {
        ActionIdentifier(path: path) != nil
    }

    static func validName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        func letter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) || b == 95 }
        guard !bytes.isEmpty, bytes.count <= 64, letter(bytes[0]) else { return false }
        return bytes.dropFirst().allSatisfy { letter($0) || (48...57).contains($0) || $0 == 46 || $0 == 45 }
    }

    private static func validateSchema(required: Set<String>, optional: Set<String>) throws {
        guard required.isDisjoint(with: optional), required.count + optional.count <= 32,
            required.union(optional).allSatisfy(validName)
        else { throw GenerationError.invalidParameters }
    }

    static func validate<Value>(
        _ values: [String: Value], required: Set<String>, optional: Set<String>, ignoringUnknownKeys: Bool = false
    ) throws {
        let keys = Set(values.keys)
        guard required.isSubset(of: keys), ignoringUnknownKeys || keys.isSubset(of: required.union(optional)),
            values.count <= 32, values.allSatisfy({ validName($0.key) })
        else { throw GenerationError.invalidParameters }
    }
}
