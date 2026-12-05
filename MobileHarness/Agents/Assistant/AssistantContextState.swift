import AgentCore
import FunctionContracts
import StorageChat

import struct Actions.ForegroundTaskJournal

public struct AssistantContextState: AssistantChatState {
    public static let usesActionTree = true
    public static func sessionControl(_ message: AgentMessage) throws -> AssistantChatControl? {
        guard message.contract == AssistantSessionControl.contract else { return nil }
        guard let control = message.assistantControl else { throw CommunicationError.invalidPayload }
        return control == .cancelSession ? .close : .interrupt
    }
    public static let agentID = AgentID.assistant
    public static let configurationName = "Assistant"
    public static func runtimeCapabilities(_ capabilities: CapabilityRegistry) throws -> CapabilityRegistry {
        return try AssistantChatWorker<Self>.chatRuntimeCapabilities(capabilities).adding(
            internalTools: [
                .init(path: "UI.presentActivity", required: ["activityID", "revision", "content"]),
                .init(path: "UI.endActivity", required: ["activityID", "revision"]),
            ])
    }
    public static let acceptsDirectedUserInput = true
    public static let commitDependentTargets: Set<AgentID> = [.memory]
    public var taskState: ForegroundTaskJournal?
    public var speakingPolicy = SpeakingPolicySnapshot(enabled: true, wakeCondition: nil)
    public var taskViews: [String: AgentTaskView]?
    public var history = AssistantArchive()
    public var admissionSequence: UInt64 = 0
    public init() {}
    public func validateContextState() throws {
        try validateChatState()
        try taskState?.validate()
    }
    public mutating func recoverInterruptedWork() {
        recoverChatState()
        taskState?.recover()
        reconcileTaskCompressions()
    }

    private enum CodingKeys: String, CodingKey {
        case taskState, speakingPolicy, taskViews, history, admissionSequence
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        taskState = try values.decodeIfPresent(ForegroundTaskJournal.self, forKey: .taskState)
        speakingPolicy =
            try values.decodeIfPresent(SpeakingPolicySnapshot.self, forKey: .speakingPolicy)
            ?? .init(enabled: true, wakeCondition: nil)
        taskViews = try values.decodeIfPresent([String: AgentTaskView].self, forKey: .taskViews)
        history = try values.decodeIfPresent(AssistantArchive.self, forKey: .history) ?? .init()
        admissionSequence = try values.decodeIfPresent(UInt64.self, forKey: .admissionSequence) ?? 0
    }
}
