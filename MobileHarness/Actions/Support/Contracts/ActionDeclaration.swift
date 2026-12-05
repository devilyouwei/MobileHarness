import Foundation

/// Canonical argument documentation. Both transports encode values as strings.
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
    /// Empty is outside the grammar for a named business channel.
    public static let sourceMain = ""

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
    /// Installed dispatch route. Scheduled Actions use their node path at admission.
    public enum Route: Codable, Sendable, Equatable {
        case scheduled
        case mounted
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
    public init(
        path: ActionIdentifier, doc: String, parameters: [ActionParameter] = [],
        tagForm: ActionTagForm? = nil, docTable: String? = nil, resultType: String? = nil, resultDoc: String? = nil,
        controls: [String]? = nil, route: Route? = nil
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
    }
    public func supportingControls(_ commands: Set<String>) -> Self {
        .init(
            path: path, doc: doc, parameters: parameters, tagForm: tagForm, docTable: docTable,
            resultType: resultType, resultDoc: resultDoc, controls: commands.sorted(), route: route)
    }

    public func routed(_ route: Route) -> Self {
        .init(
            path: path, doc: doc, parameters: parameters, tagForm: tagForm, docTable: docTable,
            resultType: resultType, resultDoc: resultDoc, controls: controls, route: route)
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
            resultDoc: translation.resultDoc ?? resultDoc, controls: controls, route: route)
    }
}
