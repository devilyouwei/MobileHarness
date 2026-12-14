import Actions
import AgentCore
import Foundation

extension SpeechPerceptionAgent {
    public func startInput(sessionID: String) async throws {
        guard lifecycle == .running else { throw HarnessError.notRunning }
        if let detection = try await actions.detection(for: sessionID) {
            _ = try await detection.call(Speech.Detection.start())
        } else {
            // Isolated diagnostics have no resident listening grant.
            try await actions.startInput(sessionID: sessionID)
        }
    }
    public func waitForInput() async throws { try await actions.waitForInput() }
    public func stopInput() async {
        await actions.stopInput()
        await retireMicrophonePublications()
    }

    func parent(_ context: SpeechInputContext) -> AgentInput {
        let envelope = ProcessingContext(
            sessionID: context.sessionID, generation: context.generation,
            source: "phone.microphone", sequence: context.sequence)
        let value = envelope.input(.event("speech.input"))
        return AgentInput(
            id: value.id, sessionID: value.sessionID, payload: value.payload, metadata: value.metadata,
            turn: context.turn.map { AgentTurn(id: $0.id, ordinal: $0.ordinal) })
    }
}
