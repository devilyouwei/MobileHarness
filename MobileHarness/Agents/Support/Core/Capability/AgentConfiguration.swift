public enum AgentConfigurationError: Error, Equatable, Sendable {
    case resourceMissing(String)
    case invalidFormat
    case unsupportedVersion(Int)
    case invalidField(String)
    case identityMismatch
}

/// Versioned model-callable catalog and communication policy; internal behavior is assembled by the Agent.
public struct AgentConfiguration: Sendable {
    public let version: Int
    public let executionFeedback: Set<String>
    public var inputKinds: Set<InputKind> {
        ExecutionFeedback.inputKinds(for: executionFeedback).union([.observation])
    }
    public let communication: CommunicationDeclaration
    public let agentID: AgentID
    public let category: AgentCategory
    public let capabilities: CapabilityRegistry

    /// Derive a smaller communication scope without adding authority or mutating the original configuration.
    public func restrictingCommunication(
        to allowed: Set<String>, contracts: CommunicationContracts = .standard
    ) throws -> AgentConfiguration {
        let declaration = CommunicationDeclaration(
            requests: communication.requests.filter(allowed.contains),
            publications: communication.publications.filter { allowed.contains($0.protocol) },
            subscriptions: communication.subscriptions.filter { allowed.contains($0.protocol) },
            sendChannels: communication.sendChannels.filter { allowed.contains($0.key) },
            eventChannels: communication.eventChannels.filter { allowed.contains($0.key) })
        try declaration.validate(contracts: contracts)
        return AgentConfiguration(
            version: version, communication: declaration, agentID: agentID, category: category,
            capabilities: capabilities, executionFeedback: executionFeedback)
    }

    public init(
        version: Int, communication: CommunicationDeclaration, agentID: AgentID, category: AgentCategory,
        capabilities: CapabilityRegistry, executionFeedback: Set<String> = []
    ) {
        self.executionFeedback = executionFeedback
        self.version = version
        self.communication = communication
        self.agentID = agentID
        self.category = category
        self.capabilities = capabilities
    }

}

public struct AgentProtocolStartupError: Error, Sendable, Equatable {
    public enum Reason: String, Sendable {
        case unknownProtocol, missingHandler, missingRequiredOperation, schemaMismatch, missingRequiredProtocol
    }
    public let agentID: AgentID
    public let field: String
    public let protocolID: String
    public let reason: Reason
    public init(agentID: AgentID, field: String, protocolID: String, reason: Reason) {
        self.agentID = agentID
        self.field = field
        self.protocolID = protocolID
        self.reason = reason
    }
}
