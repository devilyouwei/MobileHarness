import Foundation

/// Scalar values carried by native Tool calls. XML attributes enter as strings.
public enum ActionArgumentValue: Equatable, Sendable, Codable, ExpressibleByStringLiteral,
    ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral
{
    case string(String)
    case integer(Int)
    case number(Double)
    case boolean(Bool)
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .integer(value) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(booleanLiteral value: Bool) { self = .boolean(value) }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(Bool.self) {
            self = .boolean(value)
        } else if let value = try? container.decode(Int.self),
            let exact = try? container.decode(Decimal.self), Decimal(value) == exact
        {
            // Foundation can round a fractional JSON number when decoding Int.
            if value == 0, try container.decode(Double.self).sign == .minus {
                self = .number(-0.0)
            } else {
                self = .integer(value)
            }
        } else {
            self = .number(try container.decode(Double.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .boolean(let value): try container.encode(value)
        }
    }

    public var text: String {
        switch self {
        case .string(let value): value
        case .integer(let value): String(value)
        case .number(let value): String(value)
        case .boolean(let value): String(value)
        }
    }

    public func accepts(_ type: ActionParameter.ValueType) -> Bool {
        switch self {
        case .string: true
        case .boolean: type == .boolean
        case .integer(let value): type == .integer || (type == .number && Double(exactly: value) != nil)
        case .number(let value): type == .number && value.isFinite
        }
    }
}

/// Resolved business address and parameters; scheduling remains outside the function contract.
public struct FunctionRequest: Equatable, Sendable {
    package internal(set) var member: ActionMemberRef?
    public let actionPath: ActionIdentifier
    public let scalarArguments: [String: ActionArgumentValue]
    public var parameters: [String: String] { scalarArguments.mapValues(\.text) }
    package init(actionPath: ActionIdentifier, parameters: [String: String]) {
        self.init(actionPath: actionPath, scalarArguments: parameters.mapValues(ActionArgumentValue.string))
    }
    public init(actionPath: ActionIdentifier, scalarArguments: [String: ActionArgumentValue] = [:]) {
        self.actionPath = actionPath
        self.scalarArguments = scalarArguments
    }
}

/// Immutable arguments, captured before effects. Attachments and credential/service objects stay out of this value.
public struct ActionInvocationSnapshot: Codable, Sendable, Equatable {
    public static let protocolID = "action.invocation.v1"
    public static let maximumBytes = FunctionContractLimits.snapshotBytes
    public static let inlineBytes = FunctionContractLimits.inlineSnapshotBytes
    public let function: ActionIdentifier
    public let scalarArguments: [String: ActionArgumentValue]?
    public var arguments: [String: String]? { scalarArguments?.mapValues(\.text) }
    public let reference: String?
    public let encodedBytes: Int
    public var retainedBytes: Int {
        (scalarArguments ?? [:]).reduce(function.description.utf8.count) {
            $0 + $1.key.utf8.count + $1.value.text.utf8.count
        }
    }
    public enum InvalidSnapshot: Error, Sendable { case invalidFunction, capacityExceeded, missingArchive }
    public init(_ request: FunctionRequest) throws {
        guard request.actionPath.isValid else { throw InvalidSnapshot.invalidFunction }
        for (key, value) in request.scalarArguments {
            if case .number(let number) = value, !number.isFinite {
                throw ActionArguments.ValidationError.invalidValue(key)
            }
        }
        function = request.actionPath
        scalarArguments = request.scalarArguments
        reference = nil
        encodedBytes = try JSONEncoder().encode(request.scalarArguments).count + function.description.utf8.count
        guard request.scalarArguments.count <= FunctionContractLimits.snapshotArguments,
            encodedBytes <= Self.maximumBytes
        else {
            throw InvalidSnapshot.capacityExceeded
        }
    }
    private init(
        function: ActionIdentifier, arguments: [String: ActionArgumentValue]?, reference: String, encodedBytes: Int
    ) {
        self.function = function
        self.scalarArguments = arguments
        self.reference = reference
        self.encodedBytes = encodedBytes
    }
    public func archived(at reference: String) throws -> Self {
        guard UUID(uuidString: reference) != nil else { throw InvalidSnapshot.missingArchive }
        return Self(function: function, arguments: scalarArguments, reference: reference, encodedBytes: encodedBytes)
    }
    private enum CodingKeys: String, CodingKey { case function, arguments, reference, encodedBytes, floatingPointKeys }
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        function = try fields.decode(ActionIdentifier.self, forKey: .function)
        encodedBytes = try fields.decode(Int.self, forKey: .encodedBytes)
        var decoded = try fields.decodeIfPresent([String: ActionArgumentValue].self, forKey: .arguments)
        for key in try fields.decodeIfPresent([String].self, forKey: .floatingPointKeys) ?? [] {
            switch decoded?[key] {
            case .integer(let value): decoded?[key] = .number(Double(value))
            case .number: break
            default: throw InvalidSnapshot.invalidFunction
            }
        }
        scalarArguments = decoded
        reference = try fields.decodeIfPresent(String.self, forKey: .reference)
        guard function.isValid, (1...Self.maximumBytes).contains(encodedBytes),
            (scalarArguments != nil) != (reference != nil), reference.map({ UUID(uuidString: $0) != nil }) ?? true
        else {
            throw InvalidSnapshot.invalidFunction
        }
        if let arguments = scalarArguments {
            guard try JSONEncoder().encode(arguments).count + function.description.utf8.count == encodedBytes else {
                throw InvalidSnapshot.capacityExceeded
            }
        }
    }
    public func restoring(from data: Data) throws -> Self {
        let original = try JSONDecoder().decode(Self.self, from: data)
        guard let reference, original.reference == nil, original.function == function,
            original.encodedBytes == encodedBytes
        else { throw InvalidSnapshot.missingArchive }
        return Self(
            function: function, arguments: original.scalarArguments, reference: reference, encodedBytes: encodedBytes)
    }
    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(function, forKey: .function)
        try fields.encode(encodedBytes, forKey: .encodedBytes)
        if let reference {
            try fields.encode(reference, forKey: .reference)
        } else {
            try fields.encodeIfPresent(scalarArguments, forKey: .arguments)
            let keys =
                scalarArguments?.compactMap { key, value -> String? in
                    if case .number = value { return key }
                    return nil
                }.sorted() ?? []
            if !keys.isEmpty { try fields.encode(keys, forKey: .floatingPointKeys) }
        }
    }
}
