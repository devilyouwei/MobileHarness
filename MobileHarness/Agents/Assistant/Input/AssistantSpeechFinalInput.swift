import Actions
import AgentCore
import Foundation
import UI

extension AssistantChatWorker {
    /// Handles a final transcript from the active speech session. Returns true when the transcript was consumed
    /// here and false when it continues as ordinary conversation input.
    func receiveSpeechFinal(_ input: AgentInput, recognition: SpeechRecognition, awakened: Bool) async throws -> Bool {
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        if let match = recognition.wakeMatch, match.utterance == input.turn?.id,
            let acknowledge = try await acceptWakeName(input, match: match)
        {
            let text = recognition.text.trimmingCharacters(
                in: .punctuationCharacters.union(.whitespacesAndNewlines))
            let name = match.keyword.lowercased()
            let transcript = text.lowercased()
            let hasAddressPrefix = transcript.hasPrefix(name) && transcript.count > name.count
            let separators = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
            let hasExtraWords =
                transcript.components(separatedBy: separators).filter { !$0.isEmpty }.count
                > name.components(separatedBy: separators).filter { !$0.isEmpty }.count
            if recognition.nameOnly == true && !hasAddressPrefix && !hasExtraWords {
                defer { if let turn = input.turn { speechEnded(turn.id) } }
                guard acknowledge, listening?.isSpeaking != false else { return true }
                guard let revision = match.wakeProfileRevision else { return true }
                try await submitWakeAcknowledgement(input, generation: match.generation, revision: revision)
                return true
            }
        }
        if let match = recognition.interruptionMatch, match.utterance == input.turn?.id {
            try await receiveSpeechKeyword(input, match)
        }
        if isIsolatedInterruptKeyword(input, text: recognition.text) {
            if let turn = input.turn { speechEnded(turn.id) }
            return true
        }
        if recognition.text.isEmpty {
            if let failure = recognition.failure {
                emit(.control("agent.error: speech recognition: \(failure)"), for: input)
            }
            if let turn = input.turn { speechEnded(turn.id) }
            return true
        }
        if !awakened, let listening, try await !allowsChat() {
            if let turn = input.turn { speechEnded(turn.id) }
            listening.receiveQuiet(recognition.text, input)
            return true
        }
        return false
    }

    func receiveSpeechKeyword(_ input: AgentInput, _ match: SpeechKeywordMatch) async throws {
        if match.wakeProfileRevision != nil {
            _ = try await acceptWakeName(input, match: match)
            return
        }
        guard input.sessionID == speechSessionID, fullDuplex, listening?.isSpeaking != false,
            try await allowsInterruptionKeyword(match.label, match.keyword), let reply = decisionTurn,
            match.onset >= reply.startedAt
        else { return }
        _ = try await admitInterrupt(
            .init(target: .reply(reply.id)), sessionID: input.sessionID, source: "keyword",
            keyword: (input, match),
            cause: .init(
                inputID: input.id, source: input.metadata.source,
                capturedAt: String(input.metadata.capturedAt), route: DecisionLogItem.Route.keyword.rawValue))
    }

    /// A valid match returns whether its isolated call should be acknowledged. Stale matches return nil.
    private func acceptWakeName(_ input: AgentInput, match: SpeechKeywordMatch) async throws -> Bool? {
        guard let policy = try await wakeNames?.read(Speech.WakeName.States.profile), policy.wake || policy.interrupt,
            let revision = match.wakeProfileRevision,
            input.sessionID == speechSessionID,
            input.turn?.id == match.utterance, policy.revision == revision.uuidString,
            lifecycle == .running, speechCaptureGeneration == match.generation
        else { return nil }
        if let receipt = recentWakeUtterances.first(where: { $0.id == match.utterance }) { return receipt.acknowledge }
        let reply = decisionTurn
        let acknowledge = policy.wake && (reply == nil || policy.interrupt)
        recentWakeUtterances.append((match.utterance, acknowledge))
        if recentWakeUtterances.count > 128 { recentWakeUtterances.removeFirst() }
        if policy.wake, listening?.isSpeaking == false {
            do { try await updateSpeakingFromHost(true) } catch {
                recentWakeUtterances.removeAll { $0.id == match.utterance }
                throw error
            }
        }
        if policy.interrupt, let reply, reply.startedAt <= match.onset {
            _ = try await admitInterrupt(
                .init(target: .reply(reply.id)), sessionID: input.sessionID,
                source: "wakeName", keyword: (input, match),
                cause: .init(
                    inputID: input.id, source: input.metadata.source,
                    capturedAt: String(input.metadata.capturedAt), route: DecisionLogItem.Route.keyword.rawValue))
        }
        return acknowledge
    }
}
