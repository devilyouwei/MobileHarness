import Foundation

/// Output representation is encoded once and retains its validated immutable domain message.
public struct OutgoingAgentMessage: Sendable, Equatable {
    public let id: String
    public let message: AgentMessage
    public let target: AgentID?
    public let content: Data
    public init(id: String? = nil, message: AgentMessage, target: AgentID? = nil) throws {
        let identity =
            message.taskSignal.flatMap { $0.kind == .request ? $0.scope.id : nil }
            ?? message.id ?? id ?? UUID().uuidString
        self.id = identity
        self.message = message.identified(ifMissing: identity)
        self.target = target
        content = try message.encodedContent()
    }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.target == rhs.target && lhs.message.contract == rhs.message.contract
            && lhs.content == rhs.content
    }
}
