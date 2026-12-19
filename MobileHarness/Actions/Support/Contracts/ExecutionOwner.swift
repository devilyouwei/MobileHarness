import Foundation

/// A fresh Actions operation for one producer. Copy the handle to join the same work.
/// It grants no State permissions. The host retains its own correlation independently.
public struct ExecutionOwner: Codable, Hashable, Sendable {
    public let endpoint: String
    public let incarnation: String
    private let operation: UUID

    public init(endpoint: String, incarnation: String) {
        self.endpoint = endpoint
        self.incarnation = incarnation
        operation = UUID()
    }
}
public enum ActionFeedback: Sendable { case none, terminal }
public enum ActionResultDelivery: Sendable, Equatable { case accepted, retry, closed }
public enum ActionHostError: Error, Sendable {
    case outOfOrder, unavailable, scopeClosed, unauthorized, unsupportedContract, staleIncarnation, invalidPayload
}

/// Host calls carry a local name. Agent calls carry the exact owner registered for direct execution.
public enum ExecutionSource: Hashable, Sendable {
    case host(String)
    case endpoint(ExecutionOwner)

    public init(source: String, owner: ExecutionOwner?) {
        self = owner.map(Self.endpoint) ?? .host(source)
    }

    public var name: String {
        switch self {
        case .host(let name): name
        case .endpoint(let owner): owner.endpoint
        }
    }
}
