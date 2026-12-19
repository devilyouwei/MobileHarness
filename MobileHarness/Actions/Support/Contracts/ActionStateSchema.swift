import Foundation

/// Describes the public projection. Image and audio values refer to shared app-owned attachments.
public indirect enum ActionStateSchema: Encodable, Equatable, Sendable {
    case string, boolean, integer, number, image, audio
    case map(ActionStateSchema)
    case array(ActionStateSchema)
    case optional(ActionStateSchema)
    case object([Field])
    case constrained(ActionStateSchema, Limits)

    private enum CodingKeys: String, CodingKey { case type, fields, items, nullable, limits }

    public func encode(to encoder: any Encoder) throws {
        var output = encoder.container(keyedBy: CodingKeys.self)
        try write(into: &output)
    }
    private func write(into output: inout KeyedEncodingContainer<CodingKeys>) throws {
        switch self {
        case .string: try output.encode("string", forKey: .type)
        case .boolean: try output.encode("boolean", forKey: .type)
        case .integer: try output.encode("integer", forKey: .type)
        case .number: try output.encode("number", forKey: .type)
        case .image: try output.encode("image", forKey: .type)
        case .audio: try output.encode("audio", forKey: .type)
        case .map(let value):
            try output.encode("map", forKey: .type)
            try output.encode(value, forKey: .items)
        case .array(let item):
            try output.encode("array", forKey: .type)
            try output.encode(item, forKey: .items)
        case .object(let fields):
            try output.encode("object", forKey: .type)
            try output.encode(fields, forKey: .fields)
        case .optional(let value):
            try value.write(into: &output)
            try output.encode(true, forKey: .nullable)
        case .constrained(let value, let limits):
            try value.write(into: &output)
            try output.encode(limits, forKey: .limits)
        }
    }

    public struct Limits: Codable, Equatable, Sendable {
        public let unit: String?
        public let minimum: Double?
        public let maximum: Double?
        public let values: [String]?
        public init(unit: String? = nil, minimum: Double? = nil, maximum: Double? = nil, values: [String]? = nil) {
            self.unit = unit
            self.minimum = minimum
            self.maximum = maximum
            self.values = values
        }
    }
    public struct Field: Encodable, Equatable, Sendable {
        public let name: String
        public let doc: String
        public let type: ActionStateSchema
        public init(name: String, doc: String, type: ActionStateSchema) {
            self.name = name
            self.doc = doc
            self.type = type
        }
    }
}

extension ActionStateSchema {
    public func documentingFields(prefix: String = "fields", _ text: (String) -> String) -> Self {
        switch self {
        case .array(let item): return .array(item.documentingFields(prefix: prefix, text))
        case .optional(let item): return .optional(item.documentingFields(prefix: prefix, text))
        case .map(let item): return .map(item.documentingFields(prefix: prefix, text))
        case .constrained(let item, let limits):
            return .constrained(item.documentingFields(prefix: prefix, text), limits)
        case .object(let fields):
            return .object(
                fields.map { field in
                    let name = prefix + "." + field.name
                    return .init(
                        name: field.name, doc: text(name),
                        type: field.type.documentingFields(prefix: name + ".fields", text))
                })
        default: return self
        }
    }
}

public enum AppStateFields: Sendable { case reflected }

public protocol ActionStateReflecting: Encodable, Sendable {
    static var stateSchema: ActionStateSchema { get }
}
extension String: ActionStateReflecting { public static var stateSchema: ActionStateSchema { .string } }
extension Bool: ActionStateReflecting { public static var stateSchema: ActionStateSchema { .boolean } }
extension Int: ActionStateReflecting { public static var stateSchema: ActionStateSchema { .integer } }
extension UInt64: ActionStateReflecting { public static var stateSchema: ActionStateSchema { .integer } }
extension Double: ActionStateReflecting { public static var stateSchema: ActionStateSchema { .number } }
extension Array: ActionStateReflecting where Element: ActionStateReflecting {
    public static var stateSchema: ActionStateSchema { .array(Element.stateSchema) }
}
extension Optional: ActionStateReflecting where Wrapped: ActionStateReflecting {
    public static var stateSchema: ActionStateSchema { .optional(Wrapped.stateSchema) }
}

public struct AppStateDeclaration: Encodable, Equatable, Sendable {
    public let path: ActionIdentifier
    public let doc: String
    public let schema: ActionStateSchema
    public let hidden: Bool
    public init(path: ActionIdentifier, doc: String, schema: ActionStateSchema, hidden: Bool = false) {
        self.hidden = hidden
        self.path = path
        self.doc = doc
        self.schema = schema
    }

    func validateDocumentation() throws {
        guard path.isValid, doc.utf8.count <= FunctionContractLimits.declarationTextBytes else {
            throw ActionCapabilityError.invalidNode(path.description)
        }
    }

    private enum CodingKeys: String, CodingKey { case path, doc, schema, hidden }
    public func encode(to encoder: any Encoder) throws {
        var output = encoder.container(keyedBy: CodingKeys.self)
        try output.encode(path.description, forKey: .path)
        try output.encode(doc, forKey: .doc)
        try output.encode(schema, forKey: .schema)
        if hidden { try output.encode(true, forKey: .hidden) }
    }
}

/// A host mounts a declaration with a computed reader or a managed field factory.
public struct BoundAppState: Sendable {
    public let translations: [String: AppStateDeclaration]
    public private(set) var declaration: AppStateDeclaration
    public let read: @MainActor @Sendable () async throws -> MultimodalContextSnapshot
    public private(set) var changeSource: ActionStateChanges?
    var field: ManagedField?
    public var scope: StateScope { field?.scope ?? .shared }
    func storing(_ field: ManagedField) -> Self {
        var copy = self
        copy.field = field
        return copy
    }
    func installed(in domain: StateDomain) throws -> Self {
        guard let field, field.scope == .shared else { return self }
        return try field.bind(domain, nil).storing(field)
    }
    func resolved(for credential: OwnerCredential?) throws -> Self {
        guard let field, field.scope == .owner else { return self }
        guard let credential else { throw NodeError.unavailable }
        try credential.check()
        return try field.bind(credential.domain, credential).storing(field)
    }
    var native: (@MainActor @Sendable () async throws -> any Sendable)?

    @MainActor func value<N, T>(for key: StateKey<N, T>) async throws -> T {
        guard key.path == declaration.path, key.path.nodePath == N.path else { throw NodeError.unavailable }
        let value: any Sendable
        if let native {
            value = try await native()
        } else if T.self == MultimodalContextSnapshot.self {
            value = try await read()
        } else {
            throw NodeError.unavailable
        }
        guard let typed = value as? T else { throw NodeError.typeMismatch }
        return typed
    }

    public func reading<T: Sendable>(_ read: @escaping @MainActor @Sendable () async throws -> T) -> Self {
        var copy = self
        copy.native = { try await read() }
        return copy
    }

    public init(
        translations: [String: AppStateDeclaration], declaration: AppStateDeclaration,
        read: @escaping @MainActor @Sendable () async throws -> MultimodalContextSnapshot,
        changeSource: ActionStateChanges? = nil
    ) {
        self.translations = translations
        self.declaration = declaration
        self.read = read
        self.changeSource = changeSource
    }

    public func observing(_ source: ActionStateChanges) -> Self {
        var copy = self
        copy.changeSource = source
        return copy
    }

    public func localized(_ language: String) -> Self {
        var copy = self
        copy.declaration = translations[language] ?? declaration
        return copy
    }
}

/// Read app-owned shared State. Loading controls inclusion; readers take no caller identity.
public struct ReadOnlyAppState<Owner: Sendable>: Sendable {
    public let translations: [String: AppStateDeclaration]
    public let declaration: AppStateDeclaration
    public let read: @MainActor @Sendable (Owner) async throws -> MultimodalContextSnapshot
    public init(
        path: ActionIdentifier, doc: String, schema: ActionStateSchema, hidden: Bool = false,
        translations: [String: AppStateDeclaration] = [:],
        read: @escaping @MainActor @Sendable (Owner) async throws -> MultimodalContextSnapshot
    ) {
        self.translations = translations
        declaration = .init(path: path, doc: doc, schema: schema, hidden: hidden)
        self.read = read
    }
    public func bound(
        to owner: Owner
    ) -> BoundAppState {
        .init(
            translations: translations,
            declaration: declaration,
            read: { try await self.read(owner) })
    }
}
