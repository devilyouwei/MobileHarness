/// A canonical app capability address. Root members have an empty domain and module.
public struct ActionIdentifier: Hashable, Codable, Sendable, CustomStringConvertible {
    public let domain: String
    public let module: String
    public let function: String

    public init(domain: String, module: String, function: String) {
        self.domain = domain
        self.module = module
        self.function = function
    }

    public init?(path: String) {
        let parts = path.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        if parts.count == 1 {
            self.init(domain: "", module: "", function: parts[0])
        } else if parts.count == 2 {
            self.init(domain: parts[0], module: "", function: parts[1])
        } else if parts.count >= 3, parts.dropFirst().dropLast().allSatisfy({ !$0.isEmpty }) {
            self.init(
                domain: parts[0], module: parts.dropFirst().dropLast().joined(separator: "."),
                function: parts[parts.count - 1])
        } else {
            return nil
        }
        guard isValid else { return nil }
    }

    public var isValid: Bool {
        (domain.isEmpty ? module.isEmpty : Self.validName(domain, allowDots: false))
            && Self.validName(function, allowDots: false)
            && description.utf8.count <= 256
            && (module.isEmpty
                || module.split(separator: ".", omittingEmptySubsequences: false)
                    .allSatisfy { Self.validName(String($0), allowDots: false) })
    }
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

    /// The complete owning node address. Root functions belong to the empty root path.
    public var nodePath: String {
        module.isEmpty ? domain : domain + "." + module
    }

    public var description: String {
        if domain.isEmpty && module.isEmpty { return function }
        return module.isEmpty ? "\(domain).\(function)" : "\(domain).\(module).\(function)"
    }
}
