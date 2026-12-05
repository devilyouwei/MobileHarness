import AgentCore
import Foundation

public enum AssistantSpeakingSource: Sendable { case model, host }

/// The Assistant's conversation gate. Native audio capture policy has its own owner.
public protocol ListeningControlling: Sendable {
    var isSpeaking: Bool { get }
    func apply(_ listening: Bool, source: AssistantSpeakingSource, wakeCondition: String?) async throws
    func receiveQuiet(_ text: String, _ input: AgentInput)
    func cancelJudgment()
}

extension ListeningControlling {
    public func apply(_ listening: Bool, source: AssistantSpeakingSource) async throws {
        try await apply(listening, source: source, wakeCondition: nil)
    }
    public var isSpeaking: Bool { true }
    public func receiveQuiet(_ text: String, _ input: AgentInput) {}
    public func cancelJudgment() {}
}
