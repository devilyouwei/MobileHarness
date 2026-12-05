import FunctionContracts

/// An explicitly registered capability address; never a reflected source path.
public struct ActionPath: Codable, Hashable, Sendable, CustomStringConvertible {
    public let domain: String
    public let module: String
    public let function: String

    public init(domain: String, module: String, function: String) {
        self.domain = domain
        self.module = module
        self.function = function
    }

    private var identifier: ActionIdentifier { .init(domain: domain, module: module, function: function) }
    public var nodePath: String { identifier.nodePath }
    public var isValid: Bool { identifier.isValid }
    public var description: String { identifier.description }
}
