import Foundation

/// Shared parameter validation; domain meaning, permissions and defaults belong to each Action.
public struct ActionArguments: Sendable {
    public enum ValidationError: LocalizedError, Equatable, Sendable, ActionExecutionFailureProviding {
        case invalidKeys
        case missing(String)
        case invalidValue(String)
        public var errorDescription: String? {
            switch self {
            case .invalidKeys: "Invalid Action argument keys."
            case .missing(let key): "Missing required Action argument '\(key)'."
            case .invalidValue(let key): "Invalid value for Action argument '\(key)'."
            }
        }
        public var executionFailureCode: ActionExecutionFailureCode { .invalidArguments }
    }

    private let values: [String: ActionArgumentValue]

    public init(_ values: [String: String]) { self.values = values.mapValues(ActionArgumentValue.string) }
    public init(_ call: FunctionRequest) { values = call.scalarArguments }

    public func argument<T: LosslessStringConvertible>(_ key: String, as type: T.Type) throws -> T {
        guard let raw = values[key] else { throw ValidationError.missing(key) }
        let decoded: T?
        switch raw {
        case .string(let text):
            decoded =
                type == String.self || text.utf8.count <= FunctionContractLimits.scalarArgumentBytes ? T(text) : nil
        case .integer(let value):
            decoded = type == Double.self ? Double(exactly: value) as? T : value as? T
        case .number(let value): decoded = value.isFinite ? value as? T : nil
        case .boolean(let value): decoded = value as? T
        }
        guard let value = decoded, (value as? Double)?.isFinite != false else {
            throw ValidationError.invalidValue(key)
        }
        return value
    }

    public func optionalArgument<T: LosslessStringConvertible>(_ key: String, as type: T.Type) throws -> T? {
        guard values[key] != nil else { return nil }
        return try argument(key, as: type)
    }

    public func validateAllowedKeys(_ allowed: Set<String>, required: Set<String> = []) throws {
        if let missing = required.subtracting(values.keys).min() { throw ValidationError.missing(missing) }
        guard Set(values.keys).isSubset(of: allowed) else { throw ValidationError.invalidKeys }
    }

    public func validateChoices(_ key: String, values: [String]) throws {
        guard !values.isEmpty, let value = try optionalArgument(key, as: String.self) else { return }
        guard values.contains(value) else { throw ValidationError.invalidValue(key) }
    }

    public func requiredString(_ key: String, maximumUTF8Bytes: Int, allowBlank: Bool = false) throws -> String {
        let value = try argument(key, as: String.self)
        guard value.utf8.count <= maximumUTF8Bytes,
            allowBlank || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw ValidationError.invalidValue(key) }
        return value
    }

    public func requiredInt(_ key: String, range: ClosedRange<Int>) throws -> Int {
        let value = try argument(key, as: Int.self)
        guard range.contains(value) else { throw ValidationError.invalidValue(key) }
        return value
    }

    public func requiredFiniteDouble(_ key: String, range: ClosedRange<Double>) throws -> Double {
        let value = try argument(key, as: Double.self)
        guard range.contains(value) else {
            throw ValidationError.invalidValue(key)
        }
        return value
    }

    public func requiredEnum<Value: RawRepresentable & Sendable>(_ key: String, as type: Value.Type) throws -> Value
    where Value.RawValue == String {
        let raw = try requiredString(key, maximumUTF8Bytes: FunctionContractLimits.scalarArgumentBytes)
        guard let value = Value(rawValue: raw) else { throw ValidationError.invalidValue(key) }
        return value
    }
}
