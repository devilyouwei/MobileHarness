import Actions
import AgentCore
import Foundation
import FunctionContracts
import OSLog
import UI

extension SpeechPerceptionAgent {
    func presentTranscript(_ text: String, input: AgentInput) throws {
        try Task.checkCancellation()
        guard lifecycle == .running || lifecycle == .paused else { throw CancellationError() }
        // Presentation is bounded separately from the complete shared transcription.
        let call = Nodes.Avatar.setTranscript(text: String(text.suffix(320))).identified()
        try emit(.nodeRequest(call), input: input)
        // Close output bookkeeping after this immediate display update completes.
        try emit(.control("agent.finished"), input: input)
    }
    func presentPhase(_ phase: SpeechPhase, input: AgentInput) throws {
        let state = phase == .processing ? "processing" : phase == .speaking ? "hearing" : "listening"
        let call = Nodes.Avatar.setVoiceState(state: state).identified()
        try emit(.nodeRequest(call), input: input)
        try emit(.control("agent.finished"), input: input)
    }
    /// Tells the user to repeat an utterance: a toast with the notice and a transient confused face.
    func presentNotice(_ notice: SpeechRecognitionNotice, input: AgentInput) {
        do {
            try emit(.nodeRequest(Nodes.UI.Toast.show(text: try notice.text()).identified()), input: input)
            try emit(.nodeRequest(Nodes.Expression.express(emotion: "confused").identified()), input: input)
            try emit(.control("agent.finished"), input: input)
        } catch {
            reportError(error, input: input)
        }
    }
    // MARK: - Output

    func emit(_ output: AgentOutput, input: AgentInput) throws {
        try emit(output, context: input.context, taskScope: input.taskScope)
    }

    func emit(_ output: AgentOutput, context: ProcessingContext, taskScope: AgentTaskScope? = nil) throws {
        outputSequence += 1
        switch continuation.yield(
            OutputEnvelope(
                source: descriptor.id, context: context, output: output, sequence: outputSequence,
                taskScope: taskScope))
        {
        case .enqueued: return
        case .dropped, .terminated: throw HarnessError.queueFull
        @unknown default: throw HarnessError.queueFull
        }
    }

    func publishSpeech(_ activity: SpeechActivity) async {
        guard let interactionSessionID else { return }
        let parent = AgentInput(
            id: UUID().uuidString, sessionID: interactionSessionID, payload: .event("speech.activity"))
        do {
            try await communicate(
                activity.message(), parent: parent,
                evidence: activity.kind == .vadProgress || activity.kind == .energyChanged ? .none : .afterPublication)
        } catch {
            Logger(subsystem: "dev.mobileharness", category: "SpeechActivity").error(
                "\(activity.kind.rawValue, privacy: .public) not published: \(String(describing: error), privacy: .public)"
            )
        }
    }

    // MARK: - Communication output

    enum PublicationEvidence: Equatable {
        case beforePublication, afterPublication, none
    }

    func communicate(
        _ message: AgentMessage, parent: AgentInput, evidence: PublicationEvidence = .afterPublication
    ) async throws {
        var parent = parent
        if let interactionSessionID, message.contract == SpeechRecognition.contract {
            parent = AgentInput(
                id: parent.id, sessionID: interactionSessionID, payload: parent.payload,
                metadata: parent.metadata, turn: parent.turn, taskScope: parent.taskScope)
        }
        let action = try OutgoingAgentMessage(message: message)
        if evidence == .beforePublication {
            try await recordCommunication(action, parent: parent)
            try Task.checkCancellation()
            guard !parent.metadata.expired else { throw CommunicationError.expired }
        }
        try emit(.communication(action), input: parent)
        if evidence == .afterPublication {
            do {
                try await recordCommunication(action, parent: parent)
            } catch {
                Logger(subsystem: "dev.mobileharness", category: "SpeechActivity").error(
                    "Could not record \(message.contract, privacy: .public): \(String(describing: error), privacy: .public)"
                )
            }
        }
    }

    private func recordCommunication(_ action: OutgoingAgentMessage, parent: AgentInput) async throws {
        try await contextRepository.recordOutgoing(
            action, parent: parent, retainingLast: SpeechPerceptionSignalPreprocessor.evidenceCapacity)
    }
}
