import Foundation

/// Canonical argument documentation. XML attributes are strings. Native Tool calls also accept matching scalar values.
public struct ActionParameter: Codable, Sendable, Equatable {
    public enum ValueType: String, Codable, Sendable { case string, integer, number, boolean }
    public let name: String
    public let valueType: ValueType
    public let required: Bool
    public let description: String
    public let constraints: String
    public let values: [String]
    public init(
        _ name: String, type: ValueType = .string, required: Bool = true,
        description: String = "", constraints: String = "", values: [String] = []
    ) {
        self.name = name
        self.valueType = type
        self.required = required
        self.description = description
        self.constraints = constraints
        self.values = values
    }
}

/// XML forms accepted by the canonical handler. Omitted metadata means single-call only.
public enum ActionTagForm: String, Codable, Sendable {
    case single, both
    public var acceptsPair: Bool { self == .both }
}

/// A handler sees its own phase and lexical owners. Direct invocations use the single-call defaults.
public struct ActionTagRuntime: Sendable {
    @TaskLocal public static var current = ActionTagRuntime()
    public let boundary: CallScope?
    public let owner: String?
    public let ancestors: [String]

    public init(
        boundary: CallScope? = nil, owner: String? = nil, ancestors: [String] = []
    ) {
        self.boundary = boundary
        self.owner = owner
        self.ancestors = ancestors
    }
}

/// Immutable atomic metadata of the owning @Action. Nodes supply paths; Instructions teach workflows.
public struct ActionDeclaration: Codable, Sendable, Equatable {
    /// Round admission schedules business Actions by Node path and runs System context commands in order.
    public enum Route: String, Codable, Sendable, Equatable {
        case scheduled
        case context
    }

    public let path: ActionIdentifier
    public let doc: String
    public let controls: [String]?
    public let resultType: String?
    public let resultDoc: String?
    public let docTable: String?
    public let tagForm: ActionTagForm?
    public let parameters: [ActionParameter]
    /// Source declarations may leave routing to their App's assembly.
    public let route: Route?
    // Preserve decoding of historical declarations that predate visibility metadata.
    private enum CodingKeys: String, CodingKey {
        case path, doc, controls, resultType, resultDoc, docTable, tagForm, parameters, route
        case hiddenFromModel = "hidden"
    }
    private let hiddenFromModel: Bool?
    public var hidden: Bool { hiddenFromModel == true }
    public init(
        path: ActionIdentifier, doc: String, parameters: [ActionParameter] = [],
        tagForm: ActionTagForm? = nil, docTable: String? = nil, resultType: String? = nil, resultDoc: String? = nil,
        controls: [String]? = nil, route: Route? = nil, hidden: Bool = false
    ) {
        self.controls = controls
        self.resultType = resultType
        self.resultDoc = resultDoc
        self.docTable = docTable
        self.tagForm = tagForm
        self.path = path
        self.doc = doc
        self.parameters = parameters
        self.route = route
        hiddenFromModel = hidden ? true : nil
    }
    public func supportingControls(_ commands: Set<String>) -> Self {
        .init(
            path: path, doc: doc, parameters: parameters, tagForm: tagForm, docTable: docTable,
            resultType: resultType, resultDoc: resultDoc, controls: commands.sorted(), route: route, hidden: hidden)
    }

    public func routed(_ route: Route) -> Self {
        .init(
            path: path, doc: doc, parameters: parameters, tagForm: tagForm, docTable: docTable,
            resultType: resultType, resultDoc: resultDoc, controls: controls, route: route, hidden: hidden)
    }
    public func validate() throws {
        guard path.isValid, (resultDoc?.utf8.count ?? 0) <= FunctionContractLimits.declarationTextBytes,
            doc.utf8.count <= FunctionContractLimits.declarationTextBytes,
            parameters.count <= FunctionContractLimits.parameters,
            Set(parameters.map(\.name)).count == parameters.count,
            parameters.allSatisfy({
                ActionIdentifier.validName($0.name)
                    && $0.description.utf8.count <= FunctionContractLimits.declarationTextBytes
                    && $0.constraints.utf8.count <= FunctionContractLimits.declarationTextBytes
                    && $0.values.count <= FunctionContractLimits.parameterChoices
                    && Set($0.values).count == $0.values.count
            })
        else { throw ActionExecutionError.invalidDefinition(path) }
    }

}

/// Translated model-facing prose for one function. Names, types, requirements and enum values are never translated.
public struct ActionTranslation: Codable, Sendable, Equatable {
    public struct Parameter: Codable, Sendable, Equatable {
        public let description: String
        public let constraints: String?
        public init(description: String, constraints: String? = nil) {
            self.description = description
            self.constraints = constraints
        }
    }
    public let description: String
    public let resultDoc: String?
    public let parameters: [String: Parameter]
    public init(description: String, parameters: [String: Parameter] = [:], resultDoc: String? = nil) {
        self.resultDoc = resultDoc
        self.description = description
        self.parameters = parameters
    }
}

extension ActionDeclaration {
    /// Overlay a translation; absent parameter entries keep the declaration's default-language text.
    public func localized(_ translation: ActionTranslation) -> ActionDeclaration {
        ActionDeclaration(
            path: path, doc: translation.description,
            parameters: parameters.map { parameter in
                let text = translation.parameters[parameter.name]
                return ActionParameter(
                    parameter.name, type: parameter.valueType, required: parameter.required,
                    description: text?.description ?? parameter.description,
                    constraints: text?.constraints ?? parameter.constraints, values: parameter.values)
            }, tagForm: tagForm, docTable: docTable, resultType: resultType,
            resultDoc: translation.resultDoc ?? resultDoc, controls: controls, route: route, hidden: hidden)
    }
}

/// Provider-independent function input reflected from a localized Action declaration.
public struct ActionToolContext: Sendable {
    public let path: ActionIdentifier
    public let description: String
    public let parameters: Parameters
    public struct Parameters: Codable, Sendable {
        public let type: String
        public let properties: [String: Property]
        public let required: [String]
        public let additionalProperties: Bool
    }
    public struct Property: Codable, Sendable {
        public let type: String
        public let description: String?
        public let `enum`: [String]?

        init(type: String, description: String?, enum values: [String]?) {
            self.type = type
            self.description = description
            self.enum = values
        }
        private func nativeLiteral(_ text: String) -> ActionArgumentValue? {
            switch type {
            case "integer": Int(text).map(ActionArgumentValue.integer)
            case "number": Double(text).flatMap { $0.isFinite ? .number($0) : nil }
            case "boolean": Bool(text).map(ActionArgumentValue.boolean)
            default: nil
            }
        }

        public func accepts(_ value: ActionArgumentValue) -> Bool {
            guard let kind = ActionParameter.ValueType(rawValue: type), value.accepts(kind) else { return false }
            guard let literals = self.enum else { return true }
            if case .string(let text) = value { return literals.contains(text) }
            let comparable: ActionArgumentValue
            if kind == .number, case .integer(let number) = value {
                comparable = .number(Double(number))
            } else {
                comparable = value
            }
            return literals.contains { nativeLiteral($0) == comparable }
        }
        private enum CodingKeys: String, CodingKey { case type, description, `enum` }
        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            if let single = try? fields.decode(String.self, forKey: .type) {
                type = single
            } else {
                let types = try fields.decode([String].self, forKey: .type)
                guard types.count == 2, types.contains("string"), let scalar = types.first(where: { $0 != "string" }),
                    ["number", "integer", "boolean"].contains(scalar)
                else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .type, in: fields, debugDescription: "Invalid scalar types")
                }
                type = scalar
            }
            description = try fields.decodeIfPresent(String.self, forKey: .description)
            let literals = try fields.decodeIfPresent([ActionArgumentValue].self, forKey: .enum)
            self.enum = literals?.compactMap { if case .string(let text) = $0 { text } else { nil } }
            if let literals, self.enum?.isEmpty == true, !literals.isEmpty {
                throw DecodingError.dataCorruptedError(
                    forKey: .enum, in: fields, debugDescription: "Expected string enum literals")
            }
        }
        public func encode(to encoder: any Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            if type == "string" {
                try fields.encode(type, forKey: .type)
            } else {
                try fields.encode([type, "string"], forKey: .type)
            }
            try fields.encodeIfPresent(description, forKey: .description)
            if let literals = self.enum {
                try fields.encode(
                    literals.map(ActionArgumentValue.string) + literals.compactMap(nativeLiteral), forKey: .enum)
            }
        }
    }
}

extension ActionDeclaration {
    public var toolContext: ActionToolContext {
        var properties: [String: ActionToolContext.Property] = [:]
        for parameter in parameters {
            let text = [parameter.description, parameter.constraints].filter { !$0.isEmpty }.joined(separator: " ")
            properties[parameter.name] = .init(
                type: parameter.valueType.rawValue, description: text.isEmpty ? nil : text,
                enum: parameter.values.isEmpty ? nil : parameter.values)
        }
        return .init(
            path: path, description: doc,
            parameters: .init(
                type: "object", properties: properties, required: parameters.filter(\.required).map(\.name),
                additionalProperties: false))
    }
}
