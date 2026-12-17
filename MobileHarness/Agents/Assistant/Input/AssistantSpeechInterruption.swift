import Actions
import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import StorageChat
import StorageCore
import UI

extension AssistantChatWorker {
    fileprivate struct WakeAcknowledgement {
        let input: AgentInput
        let generation: String
        let revision: UUID
    }

    fileprivate struct SpeechInterruptionHistory {
        let utterance: SpeechUtteranceIdentity
        var inputID: String?
        var phrase: String?
        var keywordAdmitted = false
        var keywordConfirmed = false
    }

    fileprivate struct ContinuationObservation: Equatable {
        let id: UUID
        let since: Duration
    }

    struct SpeechInterruptionState {
        fileprivate var pendingWakeAcknowledgement: WakeAcknowledgement?
        fileprivate var interruptionCleanupWatchdog: Task<Void, Never>?
        fileprivate var speechInterruptionHistory: [SpeechInterruptionHistory] = []
        fileprivate var retiredSpeechGenerations: [String] = []
        fileprivate var hasRevokedSpeech = false
        fileprivate var listeningEnabled: Bool
        fileprivate var listeningChangedAt: ContinuousClock.Instant?
        fileprivate var replyAtListeningRevocation: UUID?
        fileprivate var continuationObservation: ContinuationObservation?
        fileprivate var onsetCandidateActive = false
        fileprivate var continuationReady = false
        fileprivate var interruptionOnsetCandidate = false
        fileprivate var interruptionUtterances: Set<String> = []
        fileprivate var speechCaptureGeneration: String?
        fileprivate var playbackControlSequence: UInt64 = 0
        fileprivate var playbackNeedsResume = false
        fileprivate var pendingPlaybackVolume: String?
        fileprivate var speechEnergy: (utterance: String, energy: SpeechActivity.Energy)?
        fileprivate var continuationWatchdog: Task<Void, Never>?
        fileprivate var continuationNotice: Task<Void, Never>?

        init(listeningEnabled: Bool) { self.listeningEnabled = listeningEnabled }
    }

    var interruptionWait: UUID? { interruptionState.continuationObservation?.id }
    var retiredSpeechGenerations: [String] { interruptionState.retiredSpeechGenerations }
    var speechCaptureGeneration: String? { interruptionState.speechCaptureGeneration }

    func noteSpeechTerminal(_ input: AgentInput) -> Bool {
        guard input.sessionID == speechSessionID, let turn = input.turn,
            input.payload.speechRecognition?.kind == .final, !speechTerminals.contains(turn.id)
        else { return false }
        speechTerminals.append(turn.id)
        if speechTerminals.count > 128 { speechTerminals.removeFirst() }
        if interruptionState.continuationObservation != nil,
            let generation = input.payload.speechRecognition?.generation,
            interruptionState.speechCaptureGeneration == nil || interruptionState.speechCaptureGeneration == generation,
            !interruptionState.retiredSpeechGenerations.contains(generation), !isAfterSpeechWindow(input)
        {
            interruptionState.interruptionUtterances.insert(turn.id)
        }
        return true
    }

    func speechStarted(_ id: String) throws {
        guard lifecycle == .running, !speechTerminals.contains(id) else { return }
        guard speechUtterances.count < 32 || speechUtterances.contains(id) else {
            throw CommunicationError.capacityExceeded
        }
        speechUtterances.insert(id)
    }

    func speechEnded(_ id: String) {
        speechUtterances.remove(id)
        interruptionState.interruptionUtterances.remove(id)
        finishInterruptionWaitIfReady()
    }

    private func speechUtterance(for input: AgentInput) -> SpeechUtteranceIdentity? {
        guard input.sessionID == speechSessionID, input.metadata.origin == .agent,
            input.metadata.source == AgentID.speechPerception.rawValue, let turn = input.turn,
            let recognition = input.payload.speechRecognition, recognition.kind == .final,
            let generation = recognition.generation
        else { return nil }
        return .init(generation: generation, utterance: turn.id)
    }

    private func updateSpeechInterruptionHistory(
        _ utterance: SpeechUtteranceIdentity, _ update: (inout SpeechInterruptionHistory) -> Void
    ) -> SpeechInterruptionHistory {
        var history =
            interruptionState.speechInterruptionHistory.firstIndex { $0.utterance == utterance }.map {
                interruptionState.speechInterruptionHistory.remove(at: $0)
            } ?? SpeechInterruptionHistory(utterance: utterance)
        update(&history)
        interruptionState.speechInterruptionHistory.append(history)
        if interruptionState.speechInterruptionHistory.count > 128 {
            interruptionState.speechInterruptionHistory.removeFirst()
        }
        return history
    }

    func attachSpeechInterruption(to input: AgentInput, evidence: inout AssistantInputCoordination) {
        guard let utterance = speechUtterance(for: input) else { return }
        let history = updateSpeechInterruptionHistory(utterance) { $0.inputID = input.id }
        if history.keywordConfirmed {
            evidence.interrupt = true
            evidence.route = DecisionLogItem.Route.keyword.rawValue
        }
    }

    func isIsolatedInterruptKeyword(_ input: AgentInput, text: String) -> Bool {
        guard let utterance = speechUtterance(for: input),
            let phrase = interruptionState.speechInterruptionHistory.first(where: { $0.utterance == utterance })?.phrase
        else { return false }
        func words(_ value: String) -> [String] {
            value.lowercased().components(
                separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
            )
            .filter { !$0.isEmpty }
        }
        return words(text) == words(phrase)
    }

    func hasKeywordInterruption(for input: AgentInput) -> Bool {
        guard let utterance = speechUtterance(for: input) else { return false }
        return interruptionState.speechInterruptionHistory.contains { $0.utterance == utterance && $0.keywordAdmitted }
    }

    private func confirmKeywordHistory(
        _ utterance: SpeechUtteranceIdentity, cause: AssistantReplyTruncation.Cause
    ) async throws {
        let history = updateSpeechInterruptionHistory(utterance) {
            $0.keywordAdmitted = true
            $0.keywordConfirmed = true
        }
        guard let inputID = history.inputID else { return }
        coordination[inputID]?.interrupt = true
        coordination[inputID]?.route = cause.route
        try await conversations.recordConfirmedInputInterruption(cause, for: inputID)
    }

    func speechPublicationFailed(_ input: AgentInput, reason: String) {
        guard noteSpeechTerminal(input), let turn = input.turn else { return }
        emit(.control("agent.error: speech delivery failed: \(reason)"), for: input)
        speechEnded(turn.id)
    }

    func clearSpeechUtterances() {
        interruptionState.onsetCandidateActive = false
        speechUtterances.removeAll()
        interruptionState.interruptionOnsetCandidate = false
        interruptionState.interruptionUtterances.removeAll()
        finishInterruptionWaitIfReady()
    }

    func isAfterSpeechWindow(_ input: AgentInput) -> Bool {
        guard input.sessionID == speechSessionID, let cutoff = interruptionBatchStartedAt,
            let preceding = input.payload.speechRecognition?.oldestWindowBeforeOnset
        else { return false }
        return preceding >= cutoff
    }

    func cancelInterruptionWait(preserveBatchCutoff: Bool = false) {
        if !preserveBatchCutoff {
            interruptionBatchStartedAt = nil
            interruptionState.pendingWakeAcknowledgement = nil
        }
        interruptionState.continuationWatchdog?.cancel()
        interruptionState.continuationWatchdog = nil
        if let noticeTask = interruptionState.continuationNotice,
            let observation = interruptionState.continuationObservation, let uiHome
        {
            noticeTask.cancel()
            let noticeID = observation.id.uuidString + ".interruption.capture"
            Task { @MainActor in uiHome.notices.dismissToast(id: noticeID) }
        }
        interruptionState.continuationNotice = nil
        interruptionState.continuationObservation = nil
        interruptionState.continuationReady = false
    }

    func acceptsSpeechAfterStop(_ input: AgentInput) -> Bool {
        guard input.sessionID == speechSessionID, let recognition = input.payload.speechRecognition,
            interruptionState.hasRevokedSpeech
        else { return true }
        guard interruptionState.listeningEnabled, let generation = recognition.generation else { return false }
        return generation == speechCaptureGeneration && !retiredSpeechGenerations.contains(generation)
    }

    @discardableResult func updateListeningConsent(
        enabled: Bool, cancelsReply: Bool, sessionID: String, changedAt: ContinuousClock.Instant
    ) async throws -> Bool {
        guard sessionID == speechSessionID, interruptionState.listeningChangedAt.map({ changedAt > $0 }) ?? true else {
            return false
        }
        interruptionState.listeningChangedAt = changedAt
        interruptionState.listeningEnabled = enabled
        if !enabled {
            if cancelsReply {
                interruptionState.replyAtListeningRevocation =
                    decisionTurn.flatMap { turn in
                        turn.sessionID == sessionID
                            && (turn.includesSpeechFinal || turn.startedAt <= SpeechSignalClock.offset(at: changedAt))
                            ? turn.id : nil
                    }
            }
            // A provider can fail while the decision queue and history are being cleared.
            // Invalidate preparation before suspending so the old batch cannot requeue.
            if cancelsReply, let target = interruptionState.replyAtListeningRevocation,
                target == decisionTurn?.id, let preparingBatchID, preparingBatchID == activeInput?.id
            {
                self.preparingBatchID = nil
                worker?.cancel()
            }
            listeningInputEpoch = UUID()
            listening?.cancelJudgment()
            interruptionState.hasRevokedSpeech = true
            if let generation = speechCaptureGeneration { retireSpeechGeneration(generation) }
            let pending = queue.inputs.filter {
                $0.sessionID == sessionID && (cancelsReply || continuationRounds[$0.id] == nil)
            }
            var discarded: [AgentInput] = []
            for input in pending {
                queue.remove(id: input.id)
                continuationRounds[input.id] = nil
                batchTexts[input.id] = nil
                discarded += batchMembers.removeValue(forKey: input.id) ?? [input]
            }
            blockedSessions.remove(sessionID)
            cancelInterruptionWait()
            clearSpeechUtterances()
            await decisionQueue.remove(sessionID: sessionID)
            await publishInputQueue()
            defer { drain() }
            try await retireUndispatched(discarded)
        }
        return true
    }

    func interruptReplyAtListeningRevocation(sessionID: String) async throws {
        guard sessionID == speechSessionID, let target = interruptionState.replyAtListeningRevocation else { return }
        interruptionState.replyAtListeningRevocation = nil
        _ = try await admitInterrupt(
            .init(target: .reply(target)), sessionID: sessionID, source: "runtime", keyword: nil,
            observesContinuation: false)
    }

    func finishInterruptionWaitIfReady() {
        guard interruptionState.continuationObservation != nil, interruptionState.continuationReady,
            !executionCancellationBarrier,
            !interruptionState.interruptionOnsetCandidate, interruptionState.interruptionUtterances.isEmpty
        else { return }
        cancelInterruptionWait(preserveBatchCutoff: true)
        drain()
    }

    func submitWakeAcknowledgement(_ input: AgentInput, generation: String, revision: UUID) async throws {
        guard lifecycle == .running, interruptionState.listeningEnabled,
            interruptionState.speechCaptureGeneration == generation
        else { return }
        let acknowledgement = WakeAcknowledgement(input: input, generation: generation, revision: revision)
        if activeInterruption?.sessionID == input.sessionID {
            guard interruptionState.pendingWakeAcknowledgement == nil else { throw HarnessError.queueFull }
            interruptionState.pendingWakeAcknowledgement = acknowledgement
        } else {
            try await publishWakeAcknowledgement(acknowledgement)
        }
    }

    private func publishWakeAcknowledgement(_ acknowledgement: WakeAcknowledgement) async throws {
        guard let status = try await wakeNames?.read(Speech.WakeName.States.profile),
            status.revision == acknowledgement.revision.uuidString, status.wake,
            let fileID = status.replyFileID
        else { return }
        guard lifecycle == .running, interruptionState.listeningEnabled, !hostCancellationInProgress,
            listening?.isSpeaking != false,
            interruptionState.speechCaptureGeneration == acknowledgement.generation
        else { return }
        let call = Speech.Playback.speak(fileID: fileID).identified()
        guard emit(.nodeRequest(call), for: acknowledgement.input, independentOfRound: true) else {
            throw HarnessError.queueFull
        }
    }

    var preservingInterruptionSpeechAdmissions: Bool {
        executionCancellationBarrier && interruptionState.continuationObservation != nil
    }

    func isTrackedSpeechFinal(_ input: AgentInput) -> Bool {
        guard input.sessionID == speechSessionID, input.metadata.origin == .agent,
            input.metadata.source == AgentID.speechPerception.rawValue,
            let recognition = input.payload.speechRecognition, recognition.kind == .final, let turn = input.turn
        else { return false }
        return speechUtterances.contains(turn.id)
            || (recognition.generation != nil && recognition.generation == interruptionState.speechCaptureGeneration)
    }

    /// Each activity message carries its own fact. Capture identity fences messages from a retired microphone stream.
    func receiveSpeechActivity(_ input: AgentInput, _ activity: SpeechActivity) async throws {
        guard input.sessionID == speechSessionID, lifecycle != .stopped,
            interruptionState.listeningEnabled || activity.kind == .captureStopped,
            !interruptionState.retiredSpeechGenerations.contains(activity.generation)
        else { return }
        if activity.kind != .captureStopped, interruptionState.speechCaptureGeneration != activity.generation {
            speechCaptureStarted(activity.generation)
            try releaseSpeechEnergy(input)
        }
        switch activity.kind {
        case .captureStarted:
            break
        case .captureStopped:
            if interruptionState.speechCaptureGeneration == activity.generation {
                speechCaptureStopped(activity.generation)
                try releaseSpeechEnergy(input)
            } else {
                retireSpeechGeneration(activity.generation)
            }
        case .energyChanged:
            guard let utterance = activity.utterance, let energy = activity.energy else { return }
            if energy == .low {
                if interruptionState.speechEnergy?.utterance == utterance { try releaseSpeechEnergy(input) }
            } else {
                interruptionState.speechEnergy = (utterance, energy)
                try applySpeechEnergy(energy, input: input)
            }
        case .vadProgress:
            if let sequence = activity.sequence, sequence > captureWindows {
                captureWindows = sequence
                if let recognized = activity.lastRecognitionWindow, recognized <= sequence {
                    lastRecognizedWindow = max(lastRecognizedWindow, recognized)
                }
                let seconds = try await wakeNames?.read(Speech.WakeName.States.quietTimeoutSeconds) ?? 60
                guard activity.generation == speechCaptureGeneration, sequence == captureWindows,
                    interruptionState.listeningEnabled
                else { return }
                if lifecycle == .running, listening?.isSpeaking == true, seconds > 0, sequence >= lastRecognizedWindow,
                    sequence - lastRecognizedWindow >= (UInt64(seconds) * 1000 + 31) / 32
                {
                    lastRecognizedWindow = sequence
                    try await updateSpeakingFromHost(false)
                }
            }
            guard let observation = interruptionState.continuationObservation, let oldest = activity.oldestWindow,
                oldest >= observation.since
            else { return }
            interruptionState.continuationReady = true
            interruptionState.continuationWatchdog?.cancel()
            interruptionState.continuationWatchdog = nil
            finishInterruptionWaitIfReady()
        case .onsetStarted, .onsetCleared, .onsetConfirmed:
            if let utterance = activity.utterance { try speechStarted(utterance) }
            interruptionState.onsetCandidateActive = activity.kind == .onsetStarted
            if let observation = interruptionState.continuationObservation {
                let inWindow =
                    activity.oldestWindowBeforeOnset.map { $0 < observation.since } ?? !interruptionState
                    .continuationReady
                if let utterance = activity.utterance, interruptionState.interruptionOnsetCandidate || inWindow,
                    speechUtterances.contains(utterance)
                {
                    interruptionState.interruptionUtterances.insert(utterance)
                }
                interruptionState.interruptionOnsetCandidate = interruptionState.onsetCandidateActive && inWindow
            }
            finishInterruptionWaitIfReady()
        }
    }

    private func releaseSpeechEnergy(_ input: AgentInput) throws {
        guard interruptionState.speechEnergy != nil else { return }
        interruptionState.speechEnergy = nil
        try applySpeechEnergy(.low, input: input)
    }

    private func applySpeechEnergy(_ energy: SpeechActivity.Energy, input: AgentInput) throws {
        switch energy {
        case .high:
            guard !executionCancellationBarrier, !hostCancellationInProgress,
                let executionID = activePlaybackExecutionID, let turn = decisionTurn, turn.sessionID == input.sessionID
            else { return }
            try pausePlaybackForSpeech(executionID: executionID, turn: turn)
        case .low, .medium:
            let call = Speech.Playback.setVolume(volume: energy == .low ? 1 : 0.35).identified()
            guard emit(.nodeRequest(call), for: input, independentOfRound: true) else { throw HarnessError.queueFull }
            interruptionState.pendingPlaybackVolume = interruptionState.playbackNeedsResume ? call.id : nil
        }
    }

    private func pausePlaybackForSpeech(executionID: String, turn: DecisionTurn) throws {
        interruptionState.pendingPlaybackVolume = nil
        interruptionState.playbackNeedsResume = true
        let reply = AgentInput(id: turn.inputID, sessionID: turn.sessionID, payload: .event("assistant.playback"))
        try emitPlaybackControl(.pause, executionID: executionID, input: reply)
    }

    private func emitPlaybackControl(
        _ command: ActionControl.Command, executionID: String, input: AgentInput
    ) throws {
        interruptionState.playbackControlSequence &+= 1
        let control = ActionControl(
            executionID: executionID, controlSequence: interruptionState.playbackControlSequence, command: command)
        guard emit(.actionControl(control), for: input) else { throw HarnessError.queueFull }
    }

    func settlePlaybackVolume(callID: String, outcome: OutputExecutionResult, envelope: OutputEnvelope) throws {
        guard interruptionState.pendingPlaybackVolume == callID else { return }
        interruptionState.pendingPlaybackVolume = nil
        guard interruptionState.playbackNeedsResume, !outcome.isError, outcome.tool?.completion == .completed,
            let executionID = activePlaybackExecutionID,
            !executionCancellationBarrier, !hostCancellationInProgress,
            let turn = decisionTurn, turn.sessionID == envelope.sessionID
        else { return }
        let input = AgentInput(id: turn.inputID, sessionID: turn.sessionID, payload: .event("assistant.playback"))
        try emitPlaybackControl(.resume, executionID: executionID, input: input)
        interruptionState.playbackNeedsResume = false
    }

    func bindPlaybackExecution(_ executionID: String, input: ExecutionReceipt) throws {
        guard !executionCancellationBarrier, !hostCancellationInProgress,
            let turn = decisionTurn, turn.sessionID == input.sessionID, turn.inputID == input.causality.inputID,
            activePlaybackExecutionID != executionID
        else { return }
        activePlaybackExecutionID = executionID
        interruptionState.pendingPlaybackVolume = nil
        interruptionState.playbackNeedsResume = false
        playbackStateVersion = 0
        if input.sessionID == speechSessionID, interruptionState.speechEnergy?.energy == .high {
            try pausePlaybackForSpeech(executionID: executionID, turn: turn)
        }
    }

    private func speechCaptureStarted(_ generation: String) {
        guard interruptionState.speechCaptureGeneration != generation,
            !interruptionState.retiredSpeechGenerations.contains(generation)
        else { return }
        if let previous = interruptionState.speechCaptureGeneration { speechCaptureStopped(previous) }
        captureWindows = 0
        lastRecognizedWindow = 0
        interruptionState.speechCaptureGeneration = generation
        resetContinuationProgress()
    }

    private func speechCaptureStopped(_ generation: String) {
        guard interruptionState.speechCaptureGeneration == generation else { return }
        interruptionState.speechCaptureGeneration = nil
        recentWakeUtterances.removeAll(keepingCapacity: true)
        interruptionState.pendingWakeAcknowledgement = nil
        retireSpeechGeneration(generation)
        if interruptionState.continuationObservation != nil {
            reportInterruptionFailure("Speech capture stopped during interruption", presentsNotice: false)
        }
        resetContinuationProgress()
        clearSpeechUtterances()
    }

    private func retireSpeechGeneration(_ generation: String) {
        interruptionState.retiredSpeechGenerations.append(generation)
        if interruptionState.retiredSpeechGenerations.count > 32 {
            interruptionState.retiredSpeechGenerations.removeFirst()
        }
    }

    private func resetContinuationProgress() {
        interruptionState.continuationReady = false
        if interruptionState.continuationObservation != nil { startContinuationWatchdog() }
    }

    private func startContinuationWatchdog() {
        interruptionState.continuationWatchdog?.cancel()
        guard let probe = interruptionState.continuationObservation else { return }
        interruptionState.continuationWatchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            await self?.continuationStalled(probe)
        }
    }

    private func continuationStalled(_ probe: ContinuationObservation) {
        guard !Task.isCancelled, interruptionState.continuationObservation == probe,
            !interruptionState.continuationReady
        else { return }
        let notice = reportInterruptionFailure(
            "Speech interruption observation stalled", presentsNotice: interruptionState.continuationNotice == nil)
        if let notice { interruptionState.continuationNotice = notice }
    }

    @discardableResult
    private func reportInterruptionFailure(
        _ reason: String, cleanup: Bool = false, presentsNotice: Bool = true
    ) -> Task<Void, Never>? {
        let code = cleanup ? "interruption.cleanup" : "interruption.capture"
        let scope = cleanup ? activeInterruption?.id : interruptionState.continuationObservation?.id.uuidString
        let input = AgentInput(
            id: UUID().uuidString, sessionID: activeInterruption?.sessionID ?? speechSessionID ?? "assistant",
            payload: .event("interruption.failure"))
        let diagnostic = AgentFailureDiagnostic(category: .runtime, code: code, detail: reason)
        emit(.control("agent.error: \(reason)"), for: input, failure: diagnostic)
        guard presentsNotice, let uiHome else { return nil }
        let copy = AppLanguage(preferredLanguage: language())
        let issue = ExecutionIssue(
            id: (scope ?? input.id) + "." + code, title: copy.text("Assistant"), source: descriptor.id.rawValue,
            message: reason, failureCode: code, inputID: input.id,
            userMessage: cleanup
                ? copy.text("Automatic replies are paused because Action cleanup could not be confirmed.")
                : copy.text("Waiting for microphone capture to resume after interruption."))
        return Task { @MainActor in
            guard !Task.isCancelled else { return }
            uiHome.notices.offerToast(issue)
        }
    }

    func interruptionGenerationJoined(_ id: String) async throws {
        guard activeInterruption?.id == id else { return }
        activeInterruption?.generationJoined = true
        try await finishExecutionInterruption()
    }

    func finishExecutionInterruption() async throws {
        guard let current = activeInterruption, current.cleanupConfirmed, current.generationJoined, !current.settling
        else { return }
        activeInterruption?.settling = true
        do {
            let requestID: String?
            if let reply = current.replyActions {
                requestID = reply.requestID
            } else {
                let history = try await conversations.readCurrent()
                requestID =
                    history.current.turns.first {
                        $0.id == current.replyInputID
                    }?.modelRequests?.last { $0.awaitingDispatch != true }?.id
            }
            if let requestID {
                let retained = current.replyActions?.completedTokens ?? (callIDs: [], fragments: [])
                _ = try await conversations.recordReplyTruncation(
                    .init(roundID: requestID, completedCallIDs: retained.callIDs, cause: current.cause),
                    fragments: retained.fragments, inputID: current.replyInputID, requestID: requestID)

            }
            try await markInterruptedAfterCleanup(current.replyInputID)
            if let utterance = current.keywordUtterance, let cause = current.cause {
                try await confirmKeywordHistory(utterance, cause: cause)
            }
        } catch {
            if activeInterruption?.id == current.id { activeInterruption?.settling = false }
            throw error
        }
        guard activeInterruption?.id == current.id else { return }
        for (id, source) in executionRoundSources
        where source.sessionID == current.sessionID && pendingRounds[id] == nil {
            retireExecutionFeedback(id)
        }
        let wakeAcknowledgement = interruptionState.pendingWakeAcknowledgement
        retireExecutionInterruption()
        if let wakeAcknowledgement {
            do { try await publishWakeAcknowledgement(wakeAcknowledgement) } catch {
                emitFailure(error, for: wakeAcknowledgement.input)
            }
        }
        finishInterruptionWaitIfReady()
        drain()
        await interruptionFeedback?(current.cause?.inputID ?? current.id)
    }

    func bindInputInterruption(_ callback: @escaping @Sendable (String, String) async throws -> Void) {
        inputInterruption = callback
    }

    func canRunInterruptDecision(target: UUID, sessionID: String) -> Bool {
        lifecycle == .running && !executionCancellationBarrier && !hostCancellationInProgress
            && decisionTurn?.id == target && decisionTurn?.sessionID == sessionID
    }
    /// All interruption producers use this entry; execution cleanup is injected by the session owner.
    public func requestInterrupt(
        _ signal: AssistantInterrupt, sessionID: String, source: String = "runtime"
    ) async throws -> AssistantInterruptResult {
        try await admitInterrupt(signal, sessionID: sessionID, source: source, keyword: nil)
    }

    func admitInterrupt(
        _ signal: AssistantInterrupt, sessionID: String, source: String, keyword: (AgentInput, SpeechKeywordMatch)?,
        cause: AssistantReplyTruncation.Cause? = nil, observesContinuation: Bool = true
    ) async throws -> AssistantInterruptResult {
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        let key = "\(source)|\(sessionID)|\(signal.id)"
        guard !interruptReceipts.contains(key) else { return .duplicate }
        interruptReceipts.append(key)
        if interruptReceipts.count > 128 { interruptReceipts.removeFirst() }
        let target: UUID
        switch signal.target {
        case .current:
            guard let turn = decisionTurn, turn.sessionID == sessionID else { return .noTarget }
            target = turn.id
        case .reply(let id): target = id
        }
        guard !executionCancellationBarrier, !hostCancellationInProgress else { return .targetExpired }
        let active = await hasActiveReply(sessionID: sessionID)
        guard active, let turn = decisionTurn, turn.sessionID == sessionID, turn.id == target,
            !executionCancellationBarrier, !hostCancellationInProgress
        else { return .targetExpired }
        guard let inputInterruption else { throw CommunicationError.unavailableTarget }
        let keywordUtterance = keyword.map {
            SpeechUtteranceIdentity(generation: $0.1.generation, utterance: $0.1.utterance)
        }
        if let (_, keyword) = keyword, let keywordUtterance {
            guard lifecycle == .running, interruptionState.listeningEnabled, listening?.isSpeaking != false,
                !interruptionState.retiredSpeechGenerations.contains(keyword.generation),
                interruptionState.speechCaptureGeneration == nil
                    || interruptionState.speechCaptureGeneration == keyword.generation,
                !interruptionState.speechInterruptionHistory.contains(where: {
                    $0.utterance == keywordUtterance && $0.keywordAdmitted
                }),
                keyword.onset >= turn.startedAt
            else { return .targetExpired }
            try speechStarted(keyword.utterance)
            _ = updateSpeechInterruptionHistory(keywordUtterance) {
                $0.keywordAdmitted = true
                if keyword.wakeProfileRevision == nil { $0.phrase = keyword.keyword }
            }
        }
        // Install both gates at admission, before crossing any cleanup boundary.
        executionCancellationBarrier = true
        let victim = turn.inputID
        let id = signal.id.uuidString
        let admittedAt = ContinuousClock.now
        activeInterruption = ActiveInterruption(
            id: id, sessionID: sessionID, replyInputID: victim, cause: cause,
            keywordUtterance: keywordUtterance, replyActions: turn.replyActions)
        interruptionState.interruptionCleanupWatchdog?.cancel()
        interruptionState.interruptionCleanupWatchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            await self?.interruptionCleanupStalled(id)
        }
        for round in pendingRounds.keys where pendingRounds[round]?.input.sessionID == sessionID {
            pendingRounds[round]?.cancelled = true
        }
        decisionTurn = nil
        interruptedInputs.insert(victim)
        worker?.cancel()
        // Only an accepted interruption against an active reply opens the 64-window post-interruption buffer.
        if observesContinuation, fullDuplex, interruptionState.listeningEnabled, sessionID == speechSessionID {
            let cutoff = SpeechSignalClock.offset(at: admittedAt)
            interruptionState.continuationObservation = .init(id: signal.id, since: cutoff)
            interruptionBatchStartedAt = cutoff
            interruptionState.interruptionOnsetCandidate = interruptionState.onsetCandidateActive
            interruptionState.interruptionUtterances = speechUtterances
            resetContinuationProgress()
        }
        async let stopDecision: Void = decisionQueue.cancelClassification(target: target, sessionID: sessionID)
        if let (input, keyword) = keyword {
            keywordCleanup = (
                id,
                Task { [weak self] in
                    guard let self else { return }
                    await self.completeKeywordInterruption(
                        inputInterruption, input: input, match: keyword, id: id)
                }
            )
        } else {
            try await confirmInterruption(inputInterruption, sessionID: sessionID, id: id)
        }
        await stopDecision
        return .interrupted
    }

    private func completeKeywordInterruption(
        _ inputInterruption: @Sendable (String, String) async throws -> Void,
        input: AgentInput, match: SpeechKeywordMatch, id: String
    ) async {
        defer { if keywordCleanup?.id == id { keywordCleanup = nil } }
        var failure: String?
        do { try await confirmInterruption(inputInterruption, sessionID: input.sessionID, id: id) } catch {
            failure = String(describing: error)
        }
        guard lifecycle != .stopped, !Task.isCancelled else { return }
        let detection = match.detection
        await keywordLog?(
            .init(
                id: input.id + ".keyword", source: descriptor.id.rawValue, inputText: match.keyword,
                duration: (detection?.completedAt ?? match.matchedAt) - match.onset, route: .keyword, modelResult: nil,
                adoptedResult: failure == nil ? .interrupt : .enqueue,
                interruptStatus: failure == nil ? "interrupted" : "interrupt_failed", reason: failure, requests: [],
                modelName: detection?.modelName ?? detection?.modelID, modelID: detection?.modelID,
                inferenceDuration: detection?.inferenceDuration))
    }

    private func confirmInterruption(
        _ inputInterruption: @Sendable (String, String) async throws -> Void, sessionID: String, id: String
    ) async throws {
        do {
            try await inputInterruption(sessionID, id)
            guard activeInterruption?.id != id else { throw CommunicationError.unavailableTarget }
        } catch {
            if activeInterruption?.id == id {
                interruptionState.interruptionCleanupWatchdog?.cancel()
                interruptionState.interruptionCleanupWatchdog = nil
                reportInterruptionFailure("Could not confirm interruption cleanup: \(error)", cleanup: true)
            }
            throw error
        }
    }

    private func interruptionCleanupStalled(_ id: String) {
        guard activeInterruption?.id == id, lifecycle == .running else { return }
        reportInterruptionFailure("Action cleanup has not been confirmed. Automatic replies are paused.", cleanup: true)
    }

    /// Generation may have finished before the interrupt, leaving only playback to cut off; the reply then
    /// already holds a terminal state that must still read as interrupted.
    private func markInterruptedAfterCleanup(_ id: String) async throws {
        let state = try await conversations.readCurrent().current.turns.first { $0.id == id }?.state
        if state == .completed {
            interruptedInputs.remove(id)
            try await conversations.finish(id, state: .interrupted, reason: "interrupted")
        } else if state == .interrupted, activeInput?.id != id,
            !pendingRounds.values.contains(where: { $0.input.id == id })
        {
            interruptedInputs.remove(id)
        }
    }

    func retireExecutionInterruption() {
        interruptionState.interruptionCleanupWatchdog?.cancel()
        interruptionState.interruptionCleanupWatchdog = nil
        activeInterruption = nil
        interruptionState.pendingWakeAcknowledgement = nil
        executionCancellationBarrier = false
    }

    func retirePlayback(_ result: ActionResult) {
        guard result.path == Self.playback.path, let id = result.executionID, id == activePlaybackExecutionID else {
            return
        }
        activePlaybackExecutionID = nil
        interruptionState.pendingPlaybackVolume = nil
        interruptionState.playbackNeedsResume = false
    }

    func recordReplyActionCompletion(_ result: ActionResult) {
        retirePlayback(result)
        if activeInterruption?.replyInputID == result.inputID,
            activeInterruption?.sessionID == result.owner.sessionID,
            activeInterruption?.cleanupConfirmed == false
        {
            activeInterruption?.replyActions?.confirm(result)
        } else if decisionTurn?.inputID == result.inputID, decisionTurn?.sessionID == result.owner.sessionID {
            decisionTurn?.replyActions?.confirm(result)
        }
    }

    func beginDecisionTurn(_ input: AgentInput) {
        guard decisionTurn?.inputID != input.id else { return }
        activePlaybackExecutionID = nil
        interruptionState.pendingPlaybackVolume = nil
        interruptionState.playbackNeedsResume = false
        let members = batchMembers[input.id] ?? [input]
        decisionTurn = .init(
            id: UUID(), inputID: input.id, sessionID: input.sessionID,
            includesSpeechFinal: members.contains { $0.payload.speechRecognition?.kind == .final })
    }
}
