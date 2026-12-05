import Foundation

/// Static role classification; it does not grant capabilities or select an execution policy.
public enum AgentCategory: String, Codable, Sendable {
    case perception
    case cognition
}

public struct AgentDescriptor: Sendable {
    public let category: AgentCategory
    public let id: AgentID
    public let publicationChannels: [String: String]
    public let name: String
    public let version: String
    public let inputs: Set<InputKind>
    public let executionContracts: Set<String>
    public let outputs: Set<OutputKind>
    public let capabilities: CapabilityRegistry

    public init(
        category: AgentCategory, publicationChannels: [String: String] = [:], id: AgentID, name: String,
        version: String = "0.1.0", inputs: Set<InputKind>, executionContracts: Set<String>? = nil,
        outputs: Set<OutputKind>, capabilities: CapabilityRegistry = try! CapabilityRegistry()
    ) {
        self.category = category
        self.publicationChannels = publicationChannels
        self.id = id
        self.name = name
        self.version = version
        self.inputs = inputs
        var defaults: Set<String> = []
        if inputs.contains(.toolResult) { defaults.insert(ExecutionFeedback.toolResultContract) }
        if inputs.contains(.actionResult) { defaults.insert(ExecutionFeedback.actionResultContract) }
        if inputs.contains(.executionFeedback) {
            defaults.formUnion([
                ExecutionFeedback.contract, ExecutionFeedback.controlResultContract,
                ExecutionFeedback.actionResultContract,
            ])
        }
        self.executionContracts = executionContracts ?? defaults
        self.outputs = outputs
        self.capabilities = capabilities
    }
}

public struct AgentID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}
