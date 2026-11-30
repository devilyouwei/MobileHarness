/// An explicitly registered three-level capability address; never a reflected source path.
public struct ActionIdentifier: Hashable, Codable, Sendable, CustomStringConvertible {
    public let domain: String
    public let module: String
    public let function: String

    public init(domain: String, module: String, function: String) {
        self.domain = domain
        self.module = module
        self.function = function
    }

    public var isValid: Bool { [domain, module, function].allSatisfy { Self.validName($0, allowDots: false) } }
    public static func validName(_ value: String, allowDots: Bool = true) -> Bool {
        let bytes = Array(value.utf8)
        func letter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) || b == 95 }
        guard let first = bytes.first, bytes.count <= FunctionContractLimits.identifierBytes, letter(first) else {
            return false
        }
        return bytes.dropFirst().allSatisfy {
            letter($0) || (48...57).contains($0) || $0 == 45 || (allowDots && $0 == 46)
        }
    }

    public var description: String { "\(domain).\(module).\(function)" }
}
