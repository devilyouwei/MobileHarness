import AgentCore
import FunctionContracts
import StorageChat

public struct AssistantContextState: AssistantChatState {
    public static let agentID = AgentID.assistant
    public static let configurationName = "Assistant"
    public static func runtimeCapabilities(_ capabilities: CapabilityRegistry) throws -> CapabilityRegistry {
        return try AssistantChatWorker<Self>.chatRuntimeCapabilities(capabilities).adding(
            internalTools: AgentIslandPublication.permissions)
    }
    public static let acceptsDirectedUserInput = true
    public static let commitDependentTargets: Set<AgentID> = [.memory]
    public var speakingPolicy = SpeakingPolicySnapshot(enabled: true, wakeCondition: nil)
    public var peerReceipts: [String: AssistantPeerReceipt] = [:]
    public var history = AssistantArchive()
    public var admissionSequence: UInt64 = 0
    public init() {}
    public func validateContextState() throws {
        try validateChatState()
    }
    public mutating func recoverInterruptedWork() {
        recoverChatState()
    }

    private enum CodingKeys: String, CodingKey {
        case speakingPolicy, history, admissionSequence
        case peerReceipts = "taskViews"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        speakingPolicy =
            try values.decodeIfPresent(SpeakingPolicySnapshot.self, forKey: .speakingPolicy)
            ?? .init(enabled: true, wakeCondition: nil)
        peerReceipts = try values.decodeIfPresent([String: AssistantPeerReceipt].self, forKey: .peerReceipts) ?? [:]
        history = try values.decodeIfPresent(AssistantArchive.self, forKey: .history) ?? .init()
        admissionSequence = try values.decodeIfPresent(UInt64.self, forKey: .admissionSequence) ?? 0
    }
}
