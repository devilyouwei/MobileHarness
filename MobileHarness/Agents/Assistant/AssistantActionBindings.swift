import Actions
import AgentCore
import Foundation
import FunctionContracts
import StorageChat
import Synchronization

/// Host callbacks are installed before the worker exists. No Action holds this mutable link.
final class AssistantActionBindings: Sendable {
    private let agent = Mutex<AssistantAgent?>(nil)
    let foregroundTaskChanges: ActionStateChanges?
    let speakingPolicyChanges: ActionStateChanges?

    @MainActor init() {
        foregroundTaskChanges = ActionStateChanges()
        speakingPolicyChanges = ActionStateChanges()
    }

    func bind(_ value: AssistantAgent?) { agent.withLock { $0 = value } }

    func speechPublicationFailed(_ input: AgentInput, reason: String) async {
        guard let assistant = agent.withLock({ $0 }) else { return }
        await assistant.speechPublicationFailed(input, reason: reason)
    }

    func updateSpeakingFromHost(_ enabled: Bool) async throws {
        guard let assistant = agent.withLock({ $0 }) else { throw CommunicationError.unavailableTarget }
        try await assistant.updateSpeakingFromHost(enabled)
    }

}

/// Scope authenticated writes to this exact worker. Never look up a replacement by role name.
final class AssistantInvocationPorts<State: AssistantChatState>: ForegroundTaskAccess, SpeakingPolicyAccess,
    PeerMessageSending
{
    private let worker: @Sendable () -> AssistantChatWorker<State>?
    let foregroundTaskChanges: ActionStateChanges?
    let speakingPolicyChanges: ActionStateChanges?

    init(_ worker: AssistantChatWorker<State>) {
        self.worker = { [weak worker] in worker }
        foregroundTaskChanges = worker.foregroundTaskChanges
        speakingPolicyChanges = worker.speakingPolicyChanges
    }

    func currentTask() async throws -> ForegroundTaskSnapshot? {
        guard let assistant = worker() else { throw CommunicationError.unavailableTarget }
        return try await assistant.contextRepository.snapshot().state.taskState?.current
    }

    func speakingPolicy() async throws -> SpeakingPolicySnapshot {
        guard let assistant = worker() else { throw CommunicationError.unavailableTarget }
        return try await assistant.contextRepository.snapshot().state.speakingPolicy
    }

    func beginTask(goal: String, previousSummary: String?, input: any FunctionInput) async throws {
        try await perform(input) { assistant, sessionID, inputID, decisionID in
            try await assistant.changeTask(
                goal: goal, summary: previousSummary, sessionID: sessionID,
                inputID: inputID, decisionID: decisionID)
        }
    }

    func finishTask(summary: String, input: any FunctionInput) async throws {
        try await perform(input) { assistant, sessionID, inputID, decisionID in
            try await assistant.changeTask(
                goal: nil, summary: summary, sessionID: sessionID,
                inputID: inputID, decisionID: decisionID)
        }
    }

    func setSpeaking(enabled: Bool, wakeCondition: String?, input: any FunctionInput) async throws {
        try await perform(input) { assistant, sessionID, inputID, decisionID in
            try await assistant.changeSpeaking(
                enabled, wakeCondition: wakeCondition, sessionID: sessionID,
                inputID: inputID, decisionID: decisionID)
        }
    }

    func send(to target: String, text: String, input: any FunctionInput) async throws {
        try await perform(input) { assistant, sessionID, inputID, decisionID in
            try await assistant.deliverPeerText(
                target: target, text: text, sessionID: sessionID,
                inputID: inputID, decisionID: decisionID)
        }
    }

    /// Forward the initiating identities unchanged for history association and peer replies.
    private func perform(
        _ input: any FunctionInput,
        operation: (AssistantChatWorker<State>, String, String, String?) async throws -> Void
    ) async throws {
        guard let assistant = worker() else { throw CommunicationError.unavailableTarget }
        let context = input.context
        guard let owner = input.executionOwner, owner.endpoint == context.source,
            owner.sessionID == context.sessionID, owner.endpoint == assistant.descriptor.id.rawValue,
            owner.endpoint == AgentID.assistant.rawValue
        else { throw CommunicationError.invalidPayload }
        try await operation(assistant, owner.sessionID, context.inputID, context.replyRequestID)
    }

}

final class AssistantDependencies: AgentDependencies, GatewayDependencies {
    let prompt: PromptTree?
    let tasks: (any ForegroundTaskAccess & AnyObject)?
    let speaking: (any SpeakingPolicyAccess & AnyObject)?
    let sender: (any PeerMessageSending & AnyObject)?

    init<State>(prompt: PromptTree?, ports: AssistantInvocationPorts<State>?) {
        self.prompt = prompt
        tasks = ports
        speaking = ports
        sender = ports
    }
}

extension AssistantChatWorker {
    func liveActionInput(sessionID: String, inputID: String, decisionID: String?) throws -> AgentInput? {
        guard lifecycle == .running else { throw CommunicationError.scopeClosed }
        try Task.checkCancellation()
        guard let decisionID else {
            let idle = (activeInput == nil && worker == nil) || activePeerTaskNoticeID != nil
            guard idle, !triggerWorkActive, queue.count == 0, admitting == 0 else { throw AssistantHistoryError.busy }
            return nil
        }
        let parked = pendingRounds[decisionID]
        guard parked?.cancelled != true else { throw CommunicationError.scopeClosed }
        guard let input = parked?.input ?? activeInput, input.id == inputID, input.sessionID == sessionID,
            decisionID == roundID || parked != nil
        else { throw CommunicationError.scopeClosed }
        return input
    }

    func validateTaskContinuity(_ decisionID: String?) async throws {
        if let decisionID, let parked = pendingRounds[decisionID] {
            guard parked.requestTaskID == (try await contextRepository.snapshot()).state.taskState?.activeTaskID
            else { throw CommunicationError.scopeClosed }
        }
    }
}
