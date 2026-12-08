import AgentCore
import Foundation
import FunctionContracts
import StorageChat

import enum Actions.SpeakingPolicyTransition

extension AssistantChatWorker {
    func allowsChat() async throws -> Bool {
        guard usesActionTree else { return listening?.isSpeaking != false }
        guard let actionSessions else { throw CommunicationError.invalidPayload }
        let state = try await actionSessions.readState(path: "Speech.speaking")
        return try JSONDecoder().decode(SpeakingPolicySnapshot.self, from: state.facts).enabled
    }

    func requireChatAdmission() async throws {
        guard try await allowsChat() else { throw CancellationError() }
    }

    func changeSpeaking(
        _ enabled: Bool, wakeCondition: String?, sessionID: String, inputID: String, decisionID: String?
    ) async throws {
        let input = try liveActionInput(sessionID: sessionID, inputID: inputID, decisionID: decisionID)
        guard !taskControlInProgress else { throw AssistantHistoryError.busy }
        taskControlInProgress = true
        defer { taskControlInProgress = false }
        try await validateTaskContinuity(decisionID)
        try await applySpeakingPolicy(enabled, wakeCondition: wakeCondition, reply: input)
    }

    /// Native quiet-mode entry and wake gestures apply the same policy as Speech.setSpeaking.
    public func updateSpeakingFromHost(_ enabled: Bool) async throws {
        try await applySpeakingPolicy(enabled, wakeCondition: nil, reply: nil)
    }

    private func applySpeakingPolicy(_ enabled: Bool, wakeCondition: String?, reply: AgentInput?) async throws {
        guard !speakingChangeInProgress else { throw AssistantHistoryError.busy }
        speakingChangeInProgress = true
        defer { speakingChangeInProgress = false }
        let previous = try await contextRepository.snapshot().state.speakingPolicy
        let policy = SpeakingPolicyTransition.project(enabled: enabled, condition: wakeCondition, previous: previous)
        if let listening {
            let shouldCancelSpeech = !enabled && listening.isSpeaking
            try await listening.apply(enabled, source: reply == nil ? .host : .model, wakeCondition: wakeCondition)
            lastRecognizedWindow = captureWindows
            if shouldCancelSpeech, let reply {
                // Join only audio production. The initiating round owns its generation and settlement.
                await speechOutput?.cancel(input: reply)
            }
        }
        try await contextRepository.transaction { context in
            context.state.speakingPolicy = policy
        }
        if policy.enabled != previous.enabled || policy.wakeCondition != previous.wakeCondition {
            await speakingPolicyChanges?.publish()
        }
    }
}
