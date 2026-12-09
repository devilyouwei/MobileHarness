import AgentCore
import Foundation

extension AssistantChatWorker {
    /// Handles peer publications that are not conversation input. Returns false for any other input.
    func receivePeerObservation(_ input: AgentInput) async throws -> Bool {
        guard case .observation(let message) = input.payload else { return false }
        switch message.contract {
        case AssistantInterrupt.contract:
            try await receiveInterruptObservation(input, message: message)
        case SpeechActivity.contract:
            let activity = try subscribedPublication(input, message, as: SpeechActivity.self)
            try await receiveSpeechActivity(input, activity)
        case SpeechKeywordMatch.contract:
            let match = try subscribedPublication(input, message, as: SpeechKeywordMatch.self) {
                input.turn?.id == $0.utterance
            }
            try await receiveSpeechKeyword(input, match)
        default:
            return false
        }
        return true
    }

    private func receiveInterruptObservation(_ input: AgentInput, message: AgentMessage) async throws {
        guard
            input.metadata.origin == .agent
                || (input.metadata.origin == .local && input.metadata.source == "runtime"),
            input.metadata.origin == .local
                || communicationPolicy.subscriptions.contains(where: {
                    $0.protocol == AssistantInterrupt.contract
                        && $0.sources.contains(input.metadata.source)
                        && input.metadata.incarnation != nil && input.metadata.topic == $0.channel
                }),
            let signal = message.content(as: AssistantInterrupt.self)
        else { throw CommunicationError.unauthorized }
        guard !input.metadata.expired else { throw CommunicationError.expired }
        guard input.metadata.contract == AssistantInterrupt.contract, input.metadata.version == 1 else {
            throw CommunicationError.invalidPayload
        }
        try input.validate(message)
        let result = try await requestInterrupt(signal, sessionID: input.sessionID, source: input.metadata.source)
        if input.metadata.origin == .agent { try await prepareSignal(input) }
        emit(.control("assistant.interrupt: \(result.rawValue)"), for: input)
    }

    /// Authorizes a publication from a subscribed peer channel and returns its decoded content.
    /// Expiry is rejected before the contract, version and caller-supplied checks.
    private func subscribedPublication<Content: Encodable & Sendable>(
        _ input: AgentInput, _ message: AgentMessage, as type: Content.Type,
        accepts: (Content) -> Bool = { _ in true }
    ) throws -> Content {
        guard input.metadata.origin == .agent, input.metadata.incarnation != nil,
            communicationPolicy.subscriptions.contains(where: {
                $0.protocol == message.contract && $0.sources.contains(input.metadata.source)
                    && input.metadata.topic == $0.channel
            }),
            let content = message.content(as: type)
        else { throw CommunicationError.unauthorized }
        guard !input.metadata.expired else { throw CommunicationError.expired }
        guard input.metadata.contract == message.contract, input.metadata.version == 1, accepts(content) else {
            throw CommunicationError.invalidPayload
        }
        try input.validate(message)
        return content
    }
}
