import Foundation
import FunctionContracts

/// OpenAI Chat Completions function declaration. Scalar properties accept their declared JSON type and its string representation.
public struct NativeToolDefinition: Codable, Sendable {
    public let type: String
    public let function: Function
    public struct Function: Codable, Sendable {
        public let name: String
        public let description: String
        public let parameters: ActionToolContext.Parameters
        public let strict: Bool?
    }
}

public struct ToolRegistration: Sendable {
    public let alias: String
    public let path: String
    public let requiredParameters: Set<String>
    public let optionalParameters: Set<String>
    public let definition: NativeToolDefinition?

    public func invalidParameter(in arguments: [String: ActionArgumentValue]) -> String? {
        arguments.keys.sorted().first { key in
            guard let value = arguments[key], let property = definition?.function.parameters.properties[key] else {
                return false
            }
            return !property.accepts(value)
        }
    }

    public init(alias: String, declaration: ActionDeclaration) {
        self.init(alias: alias, context: declaration.toolContext)
    }

    public init(alias: String, context: ActionToolContext) {
        let required = Set(context.parameters.required)
        self.init(
            alias: alias, path: context.path.description, requiredParameters: required,
            optionalParameters: Set(context.parameters.properties.keys).subtracting(required),
            definition: .init(
                type: "function",
                function: .init(
                    name: alias, description: context.description, parameters: context.parameters, strict: nil)))
    }

    public init(
        alias: String, path: String, requiredParameters: Set<String> = [], optionalParameters: Set<String> = [],
        definition: NativeToolDefinition? = nil
    ) {
        self.alias = alias
        self.path = path
        self.requiredParameters = requiredParameters
        self.optionalParameters = optionalParameters
        self.definition = definition
    }
}

/// Code-owned native Tool permission, excluded from model name resolution.
public struct InternalTool: Sendable {
    public let path: String
    public let requiredParameters: Set<String>
    public let optionalParameters: Set<String>

    public init(path: String, required: Set<String> = [], optional: Set<String> = []) {
        self.path = path
        requiredParameters = required
        optionalParameters = optional
    }

    public func call(_ arguments: [String: String]) throws -> ToolCall {
        try call(scalarArguments: arguments.mapValues(ActionArgumentValue.string))
    }

    public func call(scalarArguments: [String: ActionArgumentValue]) throws -> ToolCall {
        try CapabilityRegistry.validate(scalarArguments, required: requiredParameters, optional: optionalParameters)
        return ToolCall(id: UUID().uuidString, toolPath: path, scalarArguments: scalarArguments)
    }
}
