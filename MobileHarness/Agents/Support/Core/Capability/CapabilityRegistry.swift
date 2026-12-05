import Foundation
import FunctionContracts

/// Immutable Agent-local capability snapshot, shared by prompt exposure, resolution and validation.
public struct CapabilityRegistry: Sendable {
    public let actions: [ActionRegistration]
    public let tools: [ToolRegistration]
    public let internalActions: [InternalAction]
    public let internalTools: [InternalTool]
    public let channels: Set<String>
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
                    && (!$0.usesMount || $0.tagForm == .single)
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
        self.actions = actions
        self.tools = tools
        self.channels = Set(actions.map(\.defaultChannel)).union(internalActions.map(\.channel)).subtracting(
            [ActionTagRuntime.sourceMain])
    }

    public func resolveAction(_ alias: String, parameters: [String: String], scope: CallScope? = nil) throws
        -> ActionCall
    {
        guard let action = actions.first(where: { $0.alias == alias }) else { throw GenerationError.unknownCapability }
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

    public func resolveTool(_ alias: String, arguments: [String: String], id: String? = nil) throws -> ToolCall {
        guard let tool = tools.first(where: { $0.alias == alias }) else { throw GenerationError.unknownCapability }
        try Self.validate(arguments, required: tool.requiredParameters, optional: tool.optionalParameters)
        guard Self.permitsValues(arguments, definition: tool.definition) else {
            throw GenerationError.invalidParameters
        }
        return ToolCall(id: id ?? UUID().uuidString, toolPath: tool.path, arguments: arguments)
    }

    public func adding(
        internalActions: [InternalAction] = [], internalTools: [InternalTool] = []
    ) throws -> Self {
        try Self(
            actions: actions, tools: tools,
            internalActions: self.internalActions + internalActions, internalTools: self.internalTools + internalTools)
    }

    public func permits(_ call: ActionCall) -> Bool {
        return actions.contains {
            guard !$0.usesMount, $0.path == call.actionPath,
                let resolved = try? resolveAction($0.alias, parameters: call.parameters, scope: call.scope)
            else { return false }
            return Set(resolved.parameters.keys) == Set(call.parameters.keys)
        }
            || internalActions.contains {
                call.scope == nil && $0.path == call.actionPath
                    && (try? Self.validate(
                        call.parameters,
                        required: $0.requiredParameters, optional: $0.optionalParameters)) != nil
            }
    }

    public func permits(_ call: ToolCall) -> Bool {
        tools.contains {
            $0.path == call.toolPath
                && (try? Self.validate(
                    call.arguments,
                    required: $0.requiredParameters, optional: $0.optionalParameters)) != nil
                && Self.permitsValues(call.arguments, definition: $0.definition)
        }
            || internalTools.contains {
                $0.path == call.toolPath
                    && (try? Self.validate(
                        call.arguments,
                        required: $0.requiredParameters, optional: $0.optionalParameters)) != nil
            }
    }

    private static func permitsValues(_ arguments: [String: String], definition: NativeToolDefinition?) -> Bool {
        arguments.allSatisfy { name, value in
            guard let allowed = definition?.function.parameters.properties[name]?.enum else { return true }
            return allowed.contains(value)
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

    static func validate(
        _ values: [String: String], required: Set<String>, optional: Set<String>, ignoringUnknownKeys: Bool = false
    ) throws {
        let keys = Set(values.keys)
        guard required.isSubset(of: keys), ignoringUnknownKeys || keys.isSubset(of: required.union(optional)),
            values.count <= 32, values.allSatisfy({ validName($0.key) })
        else { throw GenerationError.invalidParameters }
    }
}
