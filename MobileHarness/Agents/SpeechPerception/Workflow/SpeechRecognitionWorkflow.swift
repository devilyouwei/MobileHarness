import Actions
import AgentCore
import Foundation
import FunctionContracts
import OSLog
import UI

extension SpeechPerceptionAgent {
    func receiveSpeech(_ event: SpeechInputEvent) async throws {
        switch event {
        case .listening(let policy, let userInitiated):
            await forwardListening(policy, userInitiated: userInitiated)
        case .activity(let activity):
            await publishSpeech(activity)
        case .keyword(let match, let turn):
            guard let interactionSessionID, !residentListening || actions.listeningEnabled else { return }
            let input = AgentInput(
                id: UUID().uuidString, sessionID: interactionSessionID, payload: .event("speech.keyword"),
                turn: .init(id: turn.id, ordinal: turn.ordinal))
            try await communicate(match.message(), parent: input)
        case .direction(let direction, let context, let time):
            enqueueSound(direction, parent: parent(context), capturedAt: time)
        case .phase(let next, let context, let present):
            recognitionSuspended = next == .processing
            try await transition(to: next, input: parent(context), present: present)
        case .preview(let text, let context, let generation):
            guard lifecycle == .running, !residentListening || actions.listeningEnabled else { return }
            let input = parent(context)
            try presentTranscript(text, input: input)
            if input.turn != nil, let generation {
                do {
                    try await communicate(
                        SpeechRecognition(.partial, text: text, generation: generation).message(),
                        parent: input, evidence: .none)
                } catch { reportError(error, input: input) }
            }
        case .result(let result, let context):
            guard lifecycle == .running, !residentListening || actions.listeningEnabled else { return }
            let input = parent(context)
            let notice = result.error.flatMap(SpeechRecognitionNotice.init)
            let failure = result.error.map { String(decoding: String(describing: $0).utf8.prefix(496), as: UTF8.self) }
            if result.error == nil {
                try emit(
                    .nodeRequest(Avatar.setTranscript(text: String(result.text.suffix(320))).identified()),
                    input: input
                )
            }
            try emit(.nodeRequest(Avatar.finishTranscript().identified()), input: input)
            try emit(.control("agent.finished"), input: input)
            try await communicate(
                SpeechRecognition(
                    .final, text: result.text, generation: result.generation,
                    failure: notice == nil ? failure : nil, oldestWindowBeforeOnset: result.precedingWindow,
                    wakeMatch: result.name, nameOnly: result.nameOnly, interruptionMatch: result.interruption
                ).message(), parent: input)
            if let notice {
                presentNotice(notice, input: input)
            } else if let error = result.error {
                reportError(error, input: input)
            }
        case .fault(let error, let context): reportError(error, input: parent(context))
        }
    }

    func transition(
        to next: SpeechPhase, input: AgentInput, present: Bool = true
    ) async throws {
        // Empty ends the current turn and returns capture to listening.
        let storedPhase = next == .empty ? SpeechPhase.listening : next
        try await contextRepository.update {
            $0.state.phase = storedPhase.rawValue
            if next == .speaking { $0.state.utteranceCount += 1 }
            try $0.append(
                .init(taskID: input.turn?.id, kind: "recognition.phase", data: Data(next.rawValue.utf8)),
                retainingLast: SpeechPerceptionSignalPreprocessor.evidenceCapacity)
        }
        phase = storedPhase
        await refreshIsland()
        if present { try presentPhase(next, input: input) }
    }
    func reportError(_ error: any Error, input: AgentInput) {
        outputSequence += 1
        continuation.yield(
            OutputEnvelope(
                source: descriptor.id, context: input.context,
                output: .control("agent.error: speech perception: \(error)"), sequence: outputSequence,
                taskScope: input.taskScope))
    }

}
