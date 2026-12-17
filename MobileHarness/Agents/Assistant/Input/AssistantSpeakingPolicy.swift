import Actions
import AgentCore
import Foundation
import FunctionContracts
import StorageChat

extension AssistantChatWorker {
    func allowsChat() async throws -> Bool {
        guard let speakingNode else { return listening?.isSpeaking != false }
        return try await speakingNode.read(Speech.States.speaking).enabled
    }

    func requireChatAdmission() async throws {
        guard try await allowsChat() else { throw CancellationError() }
    }

    /// The archive seeds a fresh installation. A running installation owns all later decisions.
    func connectSpeaking(_ saved: SpeakingPolicySnapshot) async throws {
        guard let tree = promptRegistry?.capabilities,
            let gate = try await SpeechGate.installed(in: tree.directory, key: Speech.States.speaking)
        else {
            try await listening?.apply(saved.enabled, source: .model, wakeCondition: saved.wakeCondition)
            return
        }
        let node = try tree.node(Speech.self)
        speakingNode = node
        guard descriptor.id == .assistant else { return }
        try await gate.bind(self) { [weak self] policy, input in
            guard let self else { throw CommunicationError.scopeClosed }
            try await self.applySpeakingPolicy(policy, input: input)
        }
        speakingGate = gate
        do {
            if await !gate.hasCommitted && !saved.enabled {
                try await node.call(Speech.setSpeaking(enabled: false, wakeCondition: saved.wakeCondition))
            } else {
                let policy = try await node.read(Speech.States.speaking)
                try await listening?.apply(policy.enabled, source: .model, wakeCondition: policy.wakeCondition)
            }
        } catch {
            await gate.unbind(self)
            throw error
        }
    }

    public func updateSpeakingFromHost(_ enabled: Bool) async throws {
        guard let speakingNode else { throw CommunicationError.unavailableTarget }
        try await speakingNode.call(Speech.setSpeaking(enabled: enabled))
    }

    private func applySpeakingPolicy(_ policy: SpeakingPolicySnapshot, input: any FunctionInput) async throws {
        guard lifecycle != .stopped else { throw CommunicationError.scopeClosed }
        let context = input.context
        let model = input.executionOwner?.endpoint == descriptor.id.rawValue && context.replyRequestID != nil
        let reply =
            model
            ? try liveActionInput(
                sessionID: context.sessionID,
                inputID: context.inputID, decisionID: context.replyRequestID) : nil
        let source: AssistantSpeakingSource = model || lifecycle == .registered ? .model : .host
        try await listening?.apply(policy.enabled, source: source, wakeCondition: policy.wakeCondition)
        lastRecognizedWindow = captureWindows
        if !policy.enabled, let reply {
            // Retire the initiating speech handles without joining the model's own round.
            await speechOutput?.cancel(input: reply)
        }
        if lifecycle != .registered {
            try await contextRepository.transaction { context in context.state.speakingPolicy = policy }
        }
    }
}
