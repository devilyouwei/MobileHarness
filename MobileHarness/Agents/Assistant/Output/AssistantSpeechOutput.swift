import AgentCore
import UI

import struct Actions.SpeechOutputActions
import enum Actions.SpeechQueueError
import struct Actions.SpeechReplySession

/// Converts role identity and presents the lifecycle reported by Speech.
actor AssistantSpeechOutput: AssistantSpeechProducing {
    struct Snapshot: Sendable {
        let installed: Bool
        let queued: Int
        let processed: Int
        let presentationFailure: String?
    }
    private let island = AgentIslandPublication()
    let actions: SpeechOutputActions

    init() {
        actions = SpeechOutputActions(source: AgentID.assistant.rawValue) { [island] phase in
            let content: IslandContent?
            if phase == .idle {
                content = nil
            } else if phase == .playing {
                content = .init(
                    title: "Speaking", primary: .symbol(name: "speaker.wave.2.fill"),
                    tone: .blue, priority: .high, secondary: .spectrum, localizedLabels: true)
            } else {
                content = .init(
                    title: "Synthesizing speech", primary: .symbol(name: "waveform"), priority: .low,
                    secondary: .loading, localizedLabels: true)
            }
            await island.submit(content)
        }
    }

    func bindPresentation(_ consumer: AgentExecutionPort) async {
        await island.bind(consumer: consumer, source: .assistant)
        await island.start()
    }

    func snapshot() async -> Snapshot {
        let state = await actions.snapshot()
        return await Snapshot(
            installed: state.installed, queued: state.queued, processed: state.processed,
            presentationFailure: island.lastFailure)
    }

    private func scope(_ input: AgentInput) -> SpeechOutputActions.Scope {
        .init(session: input.sessionID, input: input.id)
    }

    private func adapt<T: Sendable>(_ operation: () async throws -> T) async throws -> T {
        do { return try await operation() } catch SpeechQueueError.notRunning {
            throw HarnessError.notRunning
        } catch SpeechQueueError.queueFull { throw HarnessError.queueFull } catch SpeechQueueError.invalidTransition {
            throw HarnessError.invalidTransition
        }
    }

    func configure(_ session: SpeechReplySession) async throws {
        try await adapt { try await actions.bind(session) }
    }
    func isPlaying(sessionID: String) async -> Bool? { await actions.isPlaying(sessionID: sessionID) }
    func prepare(text: String, input: AgentInput) async throws -> String {
        try await adapt { try await actions.enqueue(text: text, input: scope(input)) }
    }
    func cancel(audioID: String, input: AgentInput) async throws {
        try await adapt { try await actions.cancel(audioID: audioID, input: scope(input)) }
    }
    func cancel(input: AgentInput) async { await actions.cancelAll(input: scope(input)) }
    func endSession() async { await actions.endSession() }
    func stop() async {
        await actions.stop()
        await island.stop()
    }
}

/// A role-owned text-to-audio boundary. Admission reserves a handle, not audible completion.
public protocol AssistantSpeechProducing: Sendable {
    func isPlaying(sessionID: String) async -> Bool?
    func prepare(text: String, input: AgentInput) async throws -> String
    func cancel(audioID: String, input: AgentInput) async throws
    func cancel(input: AgentInput) async
    func stop() async
}

extension AssistantSpeechProducing {
    public func isPlaying(sessionID: String) async -> Bool? { nil }
}
