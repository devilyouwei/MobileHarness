import Actions
import AgentCore
import Foundation
import FunctionContracts
import OSLog
import UI

extension SpeechPerceptionAgent {
    func startUIInputs() async throws {
        guard let uiHome, let interactionSessionID else { return }
        let source = await uiHome.listeningRequests
        let task = try await consumeUI(source, sessionID: interactionSessionID) { agent, value, context in
            let enabled: Bool?
            switch value {
            case .setEnabled(let value): enabled = value
            case .toggle: enabled = nil
            case .press(let pressed):
                let call = try InternalTool(path: "Speech.prepare", required: ["pressed"]).call([
                    "pressed": String(pressed)
                ])
                try await agent.emit(.toolCall(call), context: context)
                return
            }
            let intent = ListeningIntent(enabled: enabled)
            let input = try intent.input(sessionID: context.sessionID)
            guard case .observation(let message) = input.payload else { throw CommunicationError.invalidPayload }
            try await agent.receiveListening(context.input(.observation(message)), message: message)
        }
        uiInputs.append(task)
    }
    func stopUIInputs() async { await uiInputs.retire(for: descriptor.id)() }

    // MARK: - Context

    func prepareSignal(_ input: AgentInput) async throws {
        let snapshot = try await contextRepository.snapshot()
        _ = try preprocessor.classify(input, state: snapshot.state)
        try await contextRepository.recordSignal(
            input, admissionSequence: snapshot.revision + 1,
            consumed: true, retainingLast: SpeechPerceptionSignalPreprocessor.evidenceCapacity)
    }
}
