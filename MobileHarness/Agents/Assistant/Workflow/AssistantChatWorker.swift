import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import OSLog
import StorageChat
import StorageCore
import StorageTasks
import Synchronization
import UI

struct AssistantChatRoundFailure: Error, CustomStringConvertible {
    let cause: any Error
    let cleanup: String
    var description: String {
        let detail = (cause as? any ChatFailureProviding)?.chatFailure.description ?? String(describing: cause)
        return "\(detail); round closure: \(cleanup)"
    }
}

/// Model-backed assistant; concrete model selection belongs exclusively to the composition root.
public actor AssistantChatWorker<State: AssistantChatState>: Agent {

    public nonisolated let descriptor: AgentDescriptor
    public nonisolated let outputs: AsyncStream<OutputEnvelope>
    public nonisolated let skillUpdates: AsyncStream<AgentTaskSkillState>
    let skillContinuation: AsyncStream<AgentTaskSkillState>.Continuation

    private(set) var speechOutput: (any AssistantSpeechProducing)?
    public func bindSpeechOutput(_ value: any AssistantSpeechProducing) throws {
        guard speechOutput == nil, worker == nil, lifecycle != .stopped else { throw HarnessError.invalidTransition }
        speechOutput = value
    }

    let taskRecords: (any AssistantTaskRepository)?
    let communications: (any AgentMessageRepository)?
    func requireCommunications() throws -> any AgentMessageRepository {
        guard let communications else { throw RecordStorageError.notReady }
        return communications
    }
    var taskControlInProgress = false
    let inputAdmission = AgentAdmissionGate(capacity: 32)
    let contextRepository: AgentContextRepository<State>
    let contextBuilder = AssistantChatRequestBuilder<State>()

    var resultInbox = ActionResultInbox()
    let continuation: AsyncStream<OutputEnvelope>.Continuation
    var messaging: AgentMessaging?
    struct TrackedTask {
        let token: UUID
        let producer: AgentID
        let sessionID: String
        var originDialog: String?
        var dynamicSubscription: AgentEventSubscription?
    }
    /// In-memory only: reports that arrive while untracked, including after a restart, are missed.
    var trackedTasks: [String: TrackedTask] = [:]
    public private(set) var messageRecordFailure: String?
    public var trackedTaskCount: Int { trackedTasks.count }
    public func bindMessaging(_ messaging: AgentMessaging) async throws {
        self.messaging = messaging
    }
    @discardableResult func trackTask(reference: String, producer: AgentID, sessionID: String) async throws
        -> Bool
    {
        if let existing = trackedTasks[reference] {
            guard existing.producer == producer, existing.sessionID == sessionID else {
                throw CommunicationError.unauthorized
            }
            return false
        }
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        guard let messaging, trackedTasks.count < 256 else { throw CommunicationError.capacityExceeded }
        let token = UUID()
        trackedTasks[reference] = .init(token: token, producer: producer, sessionID: sessionID)
        do {
            if !hasStaticTaskSubscription(from: producer) {
                guard let channel = communicationPolicy.eventChannels[AgentTaskResponse.contract] else {
                    throw CommunicationError.unsupportedContract
                }
                let subscription = try await messaging.subscribe(
                    .init(
                        channel: channel, protocolID: AgentTaskResponse.contract, sources: [producer],
                        scope: reference,
                        sessionID: sessionID))
                guard trackedTasks[reference]?.token == token else {
                    await subscription.cancel()
                    throw CancellationError()
                }
                trackedTasks[reference]?.dynamicSubscription = subscription
            }
            try Task.checkCancellation()
            return true
        } catch {
            if trackedTasks[reference]?.token == token { await stopTrackingTask(reference) }
            throw error
        }
    }
    func hasStaticTaskSubscription(from producer: AgentID) -> Bool {
        communicationPolicy.subscriptions.contains {
            $0.protocol == AgentTaskResponse.contract
                && $0.sources.contains(producer.rawValue)
        }
    }
    func stopTrackingTask(_ reference: String) async {
        if let owned = trackedTasks.removeValue(forKey: reference) { await owned.dynamicSubscription?.cancel() }
    }
    /// The receiver records each received peer message for tracing; the record never drives processing.
    func recordReceived(_ report: AgentTaskResponse, reference: String, input: AgentInput) async {
        do {
            let id =
                report.signal.flatMap { try? AgentTaskContent.decode($0).event?.eventID }
                ?? report.rejection?.eventID ?? input.id
            let records = try requireCommunications()
            try await records.enqueueAgentMessage(
                .init(
                    id: id, sender: input.metadata.source, receiver: descriptor.id.rawValue,
                    contract: AgentTaskResponse.contract, payload: try JSONEncoder().encode(report),
                    correlationID: reference, replyTo: report.rejection?.messageID ?? reference,
                    sourceSessionID: input.sessionID, dedupeKey: id))
            try await records.receiveAgentMessage(id, receiver: descriptor.id.rawValue, consumed: true)
            messageRecordFailure = nil
        } catch {
            messageRecordFailure = String(String(describing: error).prefix(1024))
        }
    }
    var containerFailures: [ContainerFailureEvent] = []
    public private(set) var containerFailureEvictions: UInt64 = 0
    public func receivedContainerFailures() -> [ContainerFailureEvent] { containerFailures }
    public func observeFailure(_ event: ContainerFailureEvent) throws {
        try event.validate()
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        if let index = containerFailures.firstIndex(where: { $0.id == event.id && $0.scopeID == event.scopeID }) {
            if event.occurrences >= containerFailures[index].occurrences { containerFailures[index] = event }
        } else {
            if containerFailures.count == 128 {
                containerFailures.removeFirst()
                containerFailureEvictions += 1
            }
            containerFailures.append(event)
        }
    }
    var executionCancellationBarrier = false
    /// Fills unadmitted call slots only once the execution owner has closed the round.
    func settleCancelledCalls(_ parked: inout PendingRound, roundID: String) async throws {
        for index in parked.calls.indices where parked.calls[index].result == nil {
            let result = ToolResult(
                callID: parked.calls[index].id,
                value: try AgentPrompts.text("Shared/ExecutionFeedback", "interrupted"),
                isError: true, failureCode: "cancelled", completion: .completed, roundID: roundID)
            if parked.calls[index].tool {
                try await conversations.recordToolOutcome(
                    result.callID, for: parked.input.id, state: .cancelled,
                    output: result.value, error: result.failureCode)
            }
            parked.calls[index].result = result
        }
    }

    struct ActiveInterruption {
        let id: String
        let sessionID: String
        let replyInputID: String
        let cause: AssistantReplyTruncation.Cause?
        let keywordUtterance: SpeechUtteranceIdentity?
        var replyActions: ReplyActions?
        var generationJoined = false
        var cleanupConfirmed = false
        var settling = false
    }
    var activeInterruption: ActiveInterruption?
    private struct WakeAcknowledgement {
        let input: AgentInput
        let generation: String
        let fileID: UUID
    }
    private var pendingWakeAcknowledgement: WakeAcknowledgement?
    private var interruptionCleanupWatchdog: Task<Void, Never>?
    func retireExecutionInterruption() {
        interruptionCleanupWatchdog?.cancel()
        interruptionCleanupWatchdog = nil
        activeInterruption = nil
        pendingWakeAcknowledgement = nil
        executionCancellationBarrier = false
    }
    var executionRoundSources: [String: ProcessingContext] = [:]
    var executionStartedCalls: [String: Set<String>] = [:]
    private var closedExecutionRounds: [String] = []
    func retireExecutionFeedback(_ id: String) {
        executionRoundSources[id] = nil
        executionStartedCalls[id] = nil
        closedExecutionRounds.append(id)
        if closedExecutionRounds.count > 128 { closedExecutionRounds.removeFirst() }
    }
    func hasClosedExecutionRound(_ id: String) -> Bool { closedExecutionRounds.contains(id) }
    var coordination: [String: AssistantInputCoordination] = [:]
    /// Replies cut off by an interrupt decision while still generating; consumed when their generation settles.
    var interruptedInputs: Set<String> = []
    var mergedResults: [String: [ChatMessage]] = [:]
    var semanticMessages: [String: AssistantInputMessage] = [:]
    var semanticAttachments: [String: [ChatMessage]] = [:]
    var semanticSequence: UInt64 = 0
    let clockDate = Date()
    let clockUptime = ProcessInfo.processInfo.systemUptime
    var blockedSessions: Set<String> = []
    var interruptionFeedback: (@Sendable (String) async -> Void)?
    func bindInterruptionFeedback(_ callback: @escaping @Sendable (String) async -> Void) {
        interruptionFeedback = callback
    }
    let inputQueueStatus: @Sendable (Int, Int) async -> Void
    func publishInputQueue() async { await inputQueueStatus(queue.count, await decisionQueue.count) }
    let fullDuplex: Bool
    let inputDecision: AssistantInputDecision?
    let decisionLog: (@MainActor @Sendable (InputDecisionSnapshot, InputDecisionOutcome, Duration) -> Void)?
    let keywordLog: (@MainActor @Sendable (DecisionLogItem) -> Void)?
    let controlLog: (any RuntimeLogWriting)?
    struct DecisionTurn {
        let id: UUID
        let inputID: String
        let sessionID: String
        let startedAt = SpeechSignalClock.offset(at: .now)
        var assistant: String = ""
        var replyActions: ReplyActions?
    }
    struct ReplyActions {
        struct Token {
            let actionCount: Int
            let paired: Bool
            var callIDs: [String] = []
            var closingSource: Range<Int>?
        }

        let requestID: String
        private var tokens: [Range<Int>: Token] = [:]
        private var openTokens: [Range<Int>] = []
        private var actionPaths: [String: ActionPath] = [:]
        private var completed: Set<String> = []

        init(requestID: String) { self.requestID = requestID }

        mutating func expect(_ source: Range<Int>, actionCount: Int, paired: Bool) {
            guard tokens[source] == nil else { return }
            tokens[source] = .init(actionCount: actionCount, paired: paired)
        }

        mutating func append(id: String, path: ActionPath, source: Range<Int>, opensScope: Bool) {
            actionPaths[id] = path
            tokens[source]?.callIDs.append(id)
            if opensScope { openTokens.append(source) }
        }

        mutating func close(_ source: Range<Int>) {
            guard let opening = openTokens.popLast() else { return }
            tokens[opening]?.closingSource = source
        }

        mutating func confirm(_ result: ActionResult) {
            guard result.roundID == requestID, result.status == .succeeded, result.effect == .contractCompleted,
                let id = result.callID, actionPaths[id] == result.path
            else { return }
            completed.insert(id)
        }

        var completedTokens: (callIDs: [String], fragments: [Range<Int>]) {
            let retained = tokens.sorted { $0.key.lowerBound < $1.key.lowerBound }.filter { _, token in
                token.actionCount > 0 && token.callIDs.count == token.actionCount
                    && token.callIDs.allSatisfy(completed.contains)
                    && (!token.paired || token.closingSource != nil)
            }
            return (
                retained.flatMap { $0.value.callIDs },
                retained.flatMap { source, token in
                    [source] + (token.closingSource.map { [$0] } ?? [])
                }.sorted { $0.lowerBound < $1.lowerBound }
            )
        }
    }
    func retirePlayback(_ result: ActionResult) {
        guard result.path == Self.playback.path, let id = result.executionID, id == activePlaybackExecutionID else {
            return
        }
        activePlaybackExecutionID = nil
        pendingPlaybackVolume = nil
        playbackNeedsResume = false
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
    var decisionTurn: DecisionTurn?
    let decisionQueue = AssistantDecisionQueue()
    var interruptReceipts: [String] = []
    struct SpeechUtteranceIdentity: Equatable {
        let generation: String
        let utterance: String
    }
    private struct SpeechInterruptionHistory {
        let utterance: SpeechUtteranceIdentity
        var inputID: String?
        var phrase: String?
        var keywordAdmitted = false
        var keywordConfirmed = false
    }
    private var speechInterruptionHistory: [SpeechInterruptionHistory] = []
    let allowsInterruptionKeyword: @Sendable (String, String) async throws -> Bool
    var speechTerminals: [String] = []
    private(set) var retiredSpeechGenerations: [String] = []
    var keywordCleanup: (id: String, task: Task<Void, Never>)?
    func beginDecisionTurn(_ input: AgentInput) {
        guard decisionTurn?.inputID != input.id else { return }
        activePlaybackExecutionID = nil
        pendingPlaybackVolume = nil
        playbackNeedsResume = false
        decisionTurn = .init(id: UUID(), inputID: input.id, sessionID: input.sessionID)
    }
    let speechSessionID: String?
    private var listeningEnabled: Bool
    private var listeningChangedAt: ContinuousClock.Instant?
    private var replyAtListeningRevocation: UUID?
    var speechUtterances: Set<String> = []
    private struct ContinuationObservation: Equatable {
        let id: UUID
        let since: Duration
    }
    private var continuationObservation: ContinuationObservation?
    var interruptionWait: UUID? { continuationObservation?.id }
    private var onsetCandidateActive = false
    private var continuationReady = false
    private var interruptionOnsetCandidate = false
    private var interruptionUtterances: Set<String> = []
    // Retained through the first speech batch dispatch to separate later finals from that batch.
    var interruptionBatchStartedAt: Duration?
    private(set) var speechCaptureGeneration: String?
    var activePlaybackExecutionID: String?
    var playbackStateVersion: UInt64 = 0
    private var playbackControlSequence: UInt64 = 0
    private var playbackNeedsResume = false
    private var pendingPlaybackVolume: String?
    private var speechEnergy: (utterance: String, energy: SpeechActivity.Energy)?
    private var continuationWatchdog: Task<Void, Never>?
    private var continuationNotice: Task<Void, Never>?

    func noteSpeechTerminal(_ input: AgentInput) -> Bool {
        guard input.sessionID == speechSessionID, let turn = input.turn,
            input.payload.speechRecognition?.kind == .final, !speechTerminals.contains(turn.id)
        else { return false }
        speechTerminals.append(turn.id)
        if speechTerminals.count > 128 { speechTerminals.removeFirst() }
        if continuationObservation != nil, let generation = input.payload.speechRecognition?.generation,
            speechCaptureGeneration == nil || speechCaptureGeneration == generation,
            !retiredSpeechGenerations.contains(generation), !isAfterSpeechWindow(input)
        {
            interruptionUtterances.insert(turn.id)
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
        interruptionUtterances.remove(id)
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
            speechInterruptionHistory.firstIndex { $0.utterance == utterance }.map {
                speechInterruptionHistory.remove(at: $0)
            } ?? SpeechInterruptionHistory(utterance: utterance)
        update(&history)
        speechInterruptionHistory.append(history)
        if speechInterruptionHistory.count > 128 { speechInterruptionHistory.removeFirst() }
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
            let phrase = speechInterruptionHistory.first(where: { $0.utterance == utterance })?.phrase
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
        return speechInterruptionHistory.contains { $0.utterance == utterance && $0.keywordAdmitted }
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
        onsetCandidateActive = false
        speechUtterances.removeAll()
        interruptionOnsetCandidate = false
        interruptionUtterances.removeAll()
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
            pendingWakeAcknowledgement = nil
        }
        continuationWatchdog?.cancel()
        continuationWatchdog = nil
        if let continuationNotice, let observation = continuationObservation, let uiHome {
            continuationNotice.cancel()
            let noticeID = observation.id.uuidString + ".interruption.capture"
            Task { @MainActor in uiHome.notices.dismissToast(id: noticeID) }
        }
        continuationNotice = nil
        continuationObservation = nil
        continuationReady = false
    }

    func updateListeningConsent(
        enabled: Bool, cancelsReply: Bool, sessionID: String, changedAt: ContinuousClock.Instant
    ) {
        guard sessionID == speechSessionID, listeningChangedAt.map({ changedAt > $0 }) ?? true else { return }
        listeningChangedAt = changedAt
        listeningEnabled = enabled
        if !enabled {
            if cancelsReply {
                replyAtListeningRevocation = decisionTurn?.sessionID == sessionID ? decisionTurn?.id : nil
            }
            cancelInterruptionWait()
            clearSpeechUtterances()
            drain()
        }
    }

    func interruptReplyAtListeningRevocation(sessionID: String) async throws {
        guard sessionID == speechSessionID, let target = replyAtListeningRevocation else { return }
        replyAtListeningRevocation = nil
        _ = try await admitInterrupt(
            .init(target: .reply(target)), sessionID: sessionID, source: "runtime", keyword: nil,
            observesContinuation: false)
    }

    func finishInterruptionWaitIfReady() {
        guard continuationObservation != nil, continuationReady, !executionCancellationBarrier,
            !interruptionOnsetCandidate, interruptionUtterances.isEmpty
        else { return }
        cancelInterruptionWait(preserveBatchCutoff: true)
        drain()
    }

    func submitWakeAcknowledgement(_ input: AgentInput, generation: String, fileID: UUID) throws {
        guard lifecycle == .running, listeningEnabled, speechCaptureGeneration == generation else { return }
        let acknowledgement = WakeAcknowledgement(input: input, generation: generation, fileID: fileID)
        if activeInterruption?.sessionID == input.sessionID {
            guard pendingWakeAcknowledgement == nil else { throw HarnessError.queueFull }
            pendingWakeAcknowledgement = acknowledgement
        } else {
            try publishWakeAcknowledgement(acknowledgement)
        }
    }

    private func publishWakeAcknowledgement(_ acknowledgement: WakeAcknowledgement) throws {
        guard lifecycle == .running, listeningEnabled, !hostCancellationInProgress, listening?.isSpeaking != false,
            speechCaptureGeneration == acknowledgement.generation
        else { return }
        let call = try Self.wakePlayback.call(["fileID": acknowledgement.fileID.uuidString])
        guard emit(.toolCall(call), for: acknowledgement.input, independentOfRound: true) else {
            throw HarnessError.queueFull
        }
    }

    var preservingInterruptionSpeechAdmissions: Bool {
        executionCancellationBarrier && continuationObservation != nil
    }

    func isTrackedSpeechFinal(_ input: AgentInput) -> Bool {
        guard input.sessionID == speechSessionID, input.metadata.origin == .agent,
            input.metadata.source == AgentID.speechPerception.rawValue,
            let recognition = input.payload.speechRecognition, recognition.kind == .final, let turn = input.turn
        else { return false }
        return speechUtterances.contains(turn.id)
            || (recognition.generation != nil && recognition.generation == speechCaptureGeneration)
    }

    /// Each activity message carries its own fact. Capture identity fences messages from a retired microphone stream.
    func receiveSpeechActivity(_ input: AgentInput, _ activity: SpeechActivity) async throws {
        guard input.sessionID == speechSessionID, lifecycle != .stopped,
            listeningEnabled || activity.kind == .captureStopped,
            !retiredSpeechGenerations.contains(activity.generation)
        else { return }
        if activity.kind != .captureStopped, speechCaptureGeneration != activity.generation {
            speechCaptureStarted(activity.generation)
            try releaseSpeechEnergy(input)
        }
        switch activity.kind {
        case .captureStarted:
            break
        case .captureStopped:
            if speechCaptureGeneration == activity.generation {
                speechCaptureStopped(activity.generation)
                try releaseSpeechEnergy(input)
            } else {
                retireSpeechGeneration(activity.generation)
            }
        case .energyChanged:
            guard let utterance = activity.utterance, let energy = activity.energy else { return }
            if energy == .low {
                if speechEnergy?.utterance == utterance { try releaseSpeechEnergy(input) }
            } else {
                speechEnergy = (utterance, energy)
                try applySpeechEnergy(energy, input: input)
            }
        case .vadProgress:
            if let sequence = activity.sequence, sequence > captureWindows {
                captureWindows = sequence
                if let recognized = activity.lastRecognitionWindow, recognized <= sequence {
                    lastRecognizedWindow = max(lastRecognizedWindow, recognized)
                }
                let seconds = quietTimeout()
                if lifecycle == .running, listening?.isSpeaking == true, seconds > 0,
                    sequence - lastRecognizedWindow >= (UInt64(seconds) * 1000 + 31) / 32
                {
                    lastRecognizedWindow = sequence
                    try await setHostState("speaking", to: "false")
                }
            }
            guard let observation = continuationObservation, let oldest = activity.oldestWindow,
                oldest >= observation.since
            else { return }
            continuationReady = true
            continuationWatchdog?.cancel()
            continuationWatchdog = nil
            finishInterruptionWaitIfReady()
        case .onsetStarted, .onsetCleared, .onsetConfirmed:
            if let utterance = activity.utterance { try speechStarted(utterance) }
            onsetCandidateActive = activity.kind == .onsetStarted
            if let observation = continuationObservation {
                let inWindow = activity.oldestWindowBeforeOnset.map { $0 < observation.since } ?? !continuationReady
                if let utterance = activity.utterance, interruptionOnsetCandidate || inWindow,
                    speechUtterances.contains(utterance)
                {
                    interruptionUtterances.insert(utterance)
                }
                interruptionOnsetCandidate = onsetCandidateActive && inWindow
            }
            finishInterruptionWaitIfReady()
        }
    }

    private func releaseSpeechEnergy(_ input: AgentInput) throws {
        guard speechEnergy != nil else { return }
        speechEnergy = nil
        try applySpeechEnergy(.low, input: input)
    }

    private func applySpeechEnergy(_ energy: SpeechActivity.Energy, input: AgentInput) throws {
        switch energy {
        case .high:
            guard !executionCancellationBarrier, !hostCancellationInProgress,
                let executionID = activePlaybackExecutionID, let turn = decisionTurn, turn.sessionID == input.sessionID
            else { return }
            pendingPlaybackVolume = nil
            playbackNeedsResume = true
            let reply = AgentInput(id: turn.inputID, sessionID: turn.sessionID, payload: .event("assistant.playback"))
            try emitPlaybackControl(.pause, executionID: executionID, input: reply)
        case .low, .medium:
            let call = try Self.playbackVolume.call(["volume": energy == .low ? "1" : "0.35"])
            guard emit(.toolCall(call), for: input, independentOfRound: true) else { throw HarnessError.queueFull }
            pendingPlaybackVolume = playbackNeedsResume ? call.id : nil
        }
    }

    private func emitPlaybackControl(
        _ command: ActionControl.Command, executionID: String, input: AgentInput
    ) throws {
        playbackControlSequence &+= 1
        let control = ActionControl(
            executionID: executionID, controlSequence: playbackControlSequence, command: command)
        guard emit(.actionControl(control), for: input) else { throw HarnessError.queueFull }
    }

    func settlePlaybackVolume(callID: String, outcome: OutputExecutionResult, envelope: OutputEnvelope) throws {
        guard pendingPlaybackVolume == callID else { return }
        pendingPlaybackVolume = nil
        guard playbackNeedsResume, !outcome.isError, outcome.tool?.completion == .completed,
            let executionID = activePlaybackExecutionID,
            !executionCancellationBarrier, !hostCancellationInProgress,
            let turn = decisionTurn, turn.sessionID == envelope.sessionID
        else { return }
        let input = AgentInput(id: turn.inputID, sessionID: turn.sessionID, payload: .event("assistant.playback"))
        try emitPlaybackControl(.resume, executionID: executionID, input: input)
        playbackNeedsResume = false
    }

    func bindPlaybackExecution(_ executionID: String, input: AgentInput) throws {
        guard !executionCancellationBarrier, !hostCancellationInProgress,
            let turn = decisionTurn, turn.sessionID == input.sessionID, turn.inputID == input.metadata.parentID,
            activePlaybackExecutionID != executionID
        else { return }
        activePlaybackExecutionID = executionID
        pendingPlaybackVolume = nil
        playbackNeedsResume = false
        playbackStateVersion = 0
        if input.sessionID == speechSessionID, speechEnergy?.energy == .high {
            try applySpeechEnergy(.high, input: input)
        }
    }

    private func speechCaptureStarted(_ generation: String) {
        guard speechCaptureGeneration != generation, !retiredSpeechGenerations.contains(generation) else { return }
        if let previous = speechCaptureGeneration { speechCaptureStopped(previous) }
        captureWindows = 0
        lastRecognizedWindow = 0
        speechCaptureGeneration = generation
        resetContinuationProgress()
    }

    private func speechCaptureStopped(_ generation: String) {
        guard speechCaptureGeneration == generation else { return }
        speechCaptureGeneration = nil
        recentWakeUtterances.removeAll(keepingCapacity: true)
        pendingWakeAcknowledgement = nil
        retireSpeechGeneration(generation)
        if continuationObservation != nil {
            reportInterruptionFailure("Speech capture stopped during interruption", presentsNotice: false)
        }
        resetContinuationProgress()
        clearSpeechUtterances()
    }

    private func retireSpeechGeneration(_ generation: String) {
        retiredSpeechGenerations.append(generation)
        if retiredSpeechGenerations.count > 32 { retiredSpeechGenerations.removeFirst() }
    }

    private func resetContinuationProgress() {
        continuationReady = false
        if continuationObservation != nil { startContinuationWatchdog() }
    }

    private func startContinuationWatchdog() {
        continuationWatchdog?.cancel()
        guard let probe = continuationObservation else { return }
        continuationWatchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            await self?.continuationStalled(probe)
        }
    }

    private func continuationStalled(_ probe: ContinuationObservation) {
        guard !Task.isCancelled, continuationObservation == probe, !continuationReady else { return }
        let notice = reportInterruptionFailure(
            "Speech interruption observation stalled", presentsNotice: continuationNotice == nil)
        if let notice { continuationNotice = notice }
    }

    @discardableResult
    private func reportInterruptionFailure(
        _ reason: String, cleanup: Bool = false, presentsNotice: Bool = true
    ) -> Task<Void, Never>? {
        let code = cleanup ? "interruption.cleanup" : "interruption.capture"
        let scope = cleanup ? activeInterruption?.id : continuationObservation?.id.uuidString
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
                let truncated = try await conversations.recordReplyTruncation(
                    .init(roundID: requestID, completedCallIDs: retained.callIDs, cause: current.cause),
                    fragments: retained.fragments, inputID: current.replyInputID, requestID: requestID)
                let key = requestID + ".tools"
                if let truncated, let queued = semanticAttachments[key]?.first, queued.role == .assistant {
                    let marker = try AgentPrompts.$language.withValue(AgentPrompts.normalizedLanguage(language())) {
                        try AgentPrompts.load(named: State.configurationName).render("replyInterruptedMarker")
                    }
                    semanticAttachments[key]?[0] = .init(
                        role: .assistant, content: AssistantHistoryProjection.replyText(truncated, marker: marker),
                        toolCalls: queued.toolCalls)
                    semanticAttachments[key]?.append(.init(role: .system, content: marker))
                }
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
        let wakeAcknowledgement = pendingWakeAcknowledgement
        retireExecutionInterruption()
        if let wakeAcknowledgement {
            do { try publishWakeAcknowledgement(wakeAcknowledgement) } catch {
                emitFailure(error, for: wakeAcknowledgement.input)
            }
        }
        finishInterruptionWaitIfReady()
        drain()
        await interruptionFeedback?(current.cause?.inputID ?? current.id)
    }

    var inputInterruption: (@Sendable (String, String) async throws -> Void)?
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
            guard lifecycle == .running, listeningEnabled, listening?.isSpeaking != false,
                !retiredSpeechGenerations.contains(keyword.generation),
                speechCaptureGeneration == nil || speechCaptureGeneration == keyword.generation,
                !speechInterruptionHistory.contains(where: { $0.utterance == keywordUtterance && $0.keywordAdmitted }),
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
        interruptionCleanupWatchdog?.cancel()
        interruptionCleanupWatchdog = Task { [weak self] in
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
        if observesContinuation, fullDuplex, listeningEnabled, sessionID == speechSessionID {
            let cutoff = SpeechSignalClock.offset(at: admittedAt)
            continuationObservation = .init(id: signal.id, since: cutoff)
            interruptionBatchStartedAt = cutoff
            interruptionOnsetCandidate = onsetCandidateActive
            interruptionUtterances = speechUtterances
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
                signalStatus: failure == nil ? "interrupted" : "interrupt_failed", reason: failure, requests: [],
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
                interruptionCleanupWatchdog?.cancel()
                interruptionCleanupWatchdog = nil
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

    public func currentReplyID(sessionID: String) async -> UUID? {
        guard let turn = decisionTurn, turn.sessionID == sessionID else { return nil }
        let active = await hasActiveReply(sessionID: sessionID)
        return active && decisionTurn?.id == turn.id ? turn.id : nil
    }

    func completeInputDecision(
        _ snapshot: InputDecisionSnapshot, outcome result: InputDecisionOutcome, duration: Duration
    ) async {
        guard !Task.isCancelled, lifecycle != .stopped else { return }
        let input = snapshot.input
        if result.signalStatus == "interrupt_failed" {
            emit(.control("decision.error: \(result.reason ?? "Interruption failed")"), for: input)
        }
        if var evidence = coordination[input.id], evidence.route != DecisionLogItem.Route.keyword.rawValue {
            evidence.interrupt = result.modelResult.map { _ in result.signalStatus == "interrupted" }
            evidence.route = result.route.rawValue
            coordination[input.id] = evidence
            do { try await conversations.recordCoordination(evidence, for: input.id) } catch {
                emit(.control("agent.historyError: \(error)"), for: input)
            }
        }
        await decisionLog?(snapshot, result, duration)
    }

    var lifecycle: AgentLifecycle = .registered
    var queue: SignalInbox
    var admitting = 0
    var admittingInputs: [String: String] = [:]
    var admittingSpeechFinals: Set<String> = []
    var cancelledAdmissions: Set<String> = []
    struct ContinuationRound: Sendable {
        let request: ChatRequest
        let inputText: String
        let ordinal: Int
        let budget: AgentTaskBudget
        let protectedSuffixCount: Int
        let readyAt: Date
        let capability: any ChatCapability
        let requestTaskID: String?
        let boundaryMessages: [ChatMessage]
        let language: String
    }
    var continuationRounds: [String: ContinuationRound] = [:]
    var currentOrdinal = 0
    var roundCoordinator: AgentRoundCoordinator?

    var processed = 0
    let capacity: Int
    let chatProvider: @Sendable () async throws -> any ChatCapability
    let communicationPolicy: CommunicationDeclaration
    var requestSkillIDs: [String] = []
    var modelCapabilities: CapabilityRegistry
    let usesSkills: Bool
    var requestCatalog: CapabilityRegistry?
    let language: @Sendable () -> String
    let prompt: @Sendable (CapabilityRegistry) throws -> String
    var hostCancellationInProgress = false
    var hostCancellationSession: String?
    var reportHostCancellationFailure = false
    var hostCancelledInput: (id: String, round: String?)?
    var worker: Task<Void, Never>?
    var activeInput: AgentInput?
    var begunInputID: String?
    var begunSession: String?
    var begunTurn: AgentTurn?
    var begunRoundID: String?
    var outputSequence: UInt64 = 0
    let conversations: AssistantHistoryStore
    let observations:
        @Sendable ([AssistantChatObservation], AgentInput, any ChatCapability) async throws -> [ChatMessage]
    let modelName: @Sendable () async throws -> String
    var generationFinishReason: String?
    struct RoundCall {
        let id: String
        let path: String
        let tool: Bool
        let native: ChatToolCall?
        var result: ToolResult?
        var actionResult: ActionResult?
        var rejection: CallRejection?
        var modelGenerated = true
        var forwarded = false
        var completedAt: Date?
    }
    struct RoundSuspended: Error {}
    struct PendingRound {
        let input: AgentInput
        let initial: ChatRequest
        let text: String
        let userIntent: String
        let chat: any ChatCapability
        let generationError: (any Error)?
        let ordinal: Int
        let budget: AgentTaskBudget?
        let requestTaskID: String?
        let catalog: CapabilityRegistry?
        let capabilities: CapabilityRegistry
        let skillIDs: [String]
        var coordinator: AgentRoundCoordinator?
        var calls: [RoundCall]
        var receipt: ExecutionEnd?
        var resultBytes: Int
        let finishReason: String?
        let bindings: [String: String]
        let imageScopes: [String: String]
        let imageIDs: Set<String>
        let language: String
        var cancelled = false
        var publishing = false
        var settling = false
    }
    var pendingRounds: [String: PendingRound] = [:]
    var readyRoundSettlements: [String] = []
    var settlementAdmissions: Set<String> = []
    var batchMembers: [String: [AgentInput]] = [:]
    var batchTexts: [String: String] = [:]
    var roundID: String?
    var roundCalls: [RoundCall] = []
    var roundReceipt: ExecutionEnd?
    var generationCalls = 0
    var roundContinuationInputText = ""
    var roundSuffixCount = 1
    var budget: AgentTaskBudget?
    var resultBytes = 0
    var feedbackFailure: String?

    var pendingInteractions: [String] = []
    var foregroundInteraction: String?
    let presentsReply: Bool
    var replyInputs: Set<String> = []
    var inputInteractions: [String: [AgentTaskView]] = [:]
    var immediateInputs: Set<String> = []
    var routingWorkers: [String: Task<Void, Never>] = [:]
    var routingSessions: [String: String] = [:]
    struct PeerTaskNotice {
        let input: AgentInput
        let scopeID: String
        let originDialog: String
        let kind: AgentTaskEvent.Kind?
        let interactionID: String?
        let text: String
    }
    var peerNotices: [PeerTaskNotice] = []
    var activePeerTaskNoticeID: String?

    // Beginning the model-generated reply must be scheduled before its captions on the Caption channel.
    static var beginReply: InternalAction {
        InternalAction(
            domain: "UI", module: "Caption", function: "beginReplyTurn", channel: "Caption")
    }
    var activeReplyWaitingID: String?
    var replyPresentation: (@Sendable (Bool) async -> Void)?
    /// Generic request-latency facts. The role owns content and calls its own presentation tools.
    var deliverWaitingTool: (@Sendable (OutputEnvelope) async -> Void)?
    func bindReplyWaiting(
        deliver: (@Sendable (OutputEnvelope) async -> Void)? = nil,
        _ callback: @escaping @Sendable (Bool) async -> Void
    ) {
        deliverWaitingTool = deliver
        replyPresentation = callback
    }
    static var replyWaiting: InternalTool {
        InternalTool(path: "UI.Expression.setReplyWaiting", required: ["enabled", "requestID"])
    }
    // The Speech channel schedules model-generated reply audio after text-to-speech preparation.
    static var playback: InternalAction {
        InternalAction(
            domain: "Speech", module: "Playback", function: "speak", channel: "Speech", required: ["audioID"])
    }
    static var wakePlayback: InternalTool {
        InternalTool(path: "Speech.Playback.speak", required: ["fileID"])
    }
    static var playbackVolume: InternalTool {
        InternalTool(path: "Speech.Playback.setVolume", required: ["volume"])
    }
    // Captions render model-generated text through the ordered Caption channel.
    static var caption: InternalAction {
        InternalAction(
            domain: "UI", module: "Caption", function: "print", channel: "Caption", required: ["text"])
    }

    let uiHome: UIHomeContainer?
    let uiSessionID: String?
    var uiInputs = AgentUIInputs()
    var uiTextOrdinal: UInt64 = 0
    let stateContext: AgentStateContext?
    let quietTimeout: @Sendable () -> Int
    var captureWindows: UInt64 = 0
    var lastRecognizedWindow: UInt64 = 0
    let savedWakeReply: @Sendable (UUID?) async throws -> (text: String, fileID: UUID)?
    let wakeIdentity: @Sendable () async throws -> (name: String?, revision: UUID?, wake: Bool, interrupt: Bool)
    var recentWakeUtterances: [(id: String, acknowledge: Bool)] = []
    let listening: (any ListeningControlling)?
    /// Handlers for the triggers `Agent.json` declares; installed at the end of initialization.
    private let triggerSlot = Mutex<AgentStateTriggers>(AgentStateTriggers())
    var stateTriggers: AgentStateTriggers { triggerSlot.withLock { $0 } }
    var ephemeralImageIDs: Set<String> = []
    var resourceBindings: [String: String] = [:]
    var imageScopes: [String: String] = [:]

    public init(
        stateContext: AgentStateContext? = nil,
        speechOutput: (any AssistantSpeechProducing)? = nil,
        inputDecision: AssistantInputDecision? = nil, fullDuplex: Bool = false,
        decisionLog: (@MainActor @Sendable (InputDecisionSnapshot, InputDecisionOutcome, Duration) -> Void)? = nil,
        keywordLog: (@MainActor @Sendable (DecisionLogItem) -> Void)? = nil,
        controlLog: (any RuntimeLogWriting)? = nil,
        inputQueueStatus: @escaping @Sendable (Int, Int) async -> Void = { _, _ in },
        uiHome: UIHomeContainer? = nil, uiSessionID: String? = nil, speechSessionID: String? = nil,
        listeningInitiallyEnabled: Bool = true,
        capacity: Int = 32, presentsReply: Bool = false,
        outputCapacity: Int = 256, chat: (any ChatCapability)? = nil,
        chatProvider: (@Sendable () async throws -> any ChatCapability)? = nil,
        configuration: AgentConfiguration? = nil,
        conversations: AssistantHistoryStore = AssistantHistoryStore(),
        communications: (any AgentMessageRepository)? = nil,
        listening: (any ListeningControlling)? = nil,
        allowsInterruptionKeyword: (@Sendable (String, String) async throws -> Bool)? = nil,
        wakeIdentity:
            @escaping @Sendable () async throws -> (name: String?, revision: UUID?, wake: Bool, interrupt: Bool) = {
                (nil, nil, false, false)
            },
        quietTimeout: @escaping @Sendable () -> Int = { 60 },
        savedWakeReply: @escaping @Sendable (UUID?) async throws -> (text: String, fileID: UUID)? = { _ in nil },
        modelName: @escaping @Sendable () async throws -> String = { "Unspecified model" },
        observations:
            @escaping @Sendable ([AssistantChatObservation], AgentInput, any ChatCapability) async throws ->
            [ChatMessage] =
            { _, _, _ in [] },
        context: AgentContextRepository<State>,
        capabilities: CapabilityRegistry? = nil,
        prompt: (@Sendable (CapabilityRegistry) throws -> String)? = nil,
        language: @escaping @Sendable () -> String = { "en" }
    ) throws {
        self.inputQueueStatus = inputQueueStatus
        self.fullDuplex = fullDuplex
        self.inputDecision = inputDecision
        self.decisionLog = decisionLog
        self.keywordLog = keywordLog
        self.controlLog = controlLog
        self.speechOutput = speechOutput
        self.uiHome = uiHome
        self.uiSessionID = uiSessionID
        self.speechSessionID = speechSessionID
        self.listeningEnabled = listeningInitiallyEnabled
        guard uiHome == nil || uiSessionID != nil else { throw CommunicationError.invalidPayload }
        guard (1...8191).contains(capacity), (1...8192).contains(outputCapacity) else {
            throw CommunicationError.invalidPayload
        }
        let skillStream = AsyncStream<AgentTaskSkillState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        skillUpdates = skillStream.stream
        skillContinuation = skillStream.continuation
        self.stateContext = stateContext
        self.presentsReply = presentsReply
        queue = try SignalInbox(capacity: capacity + 1)
        self.contextRepository = context
        guard contextRepository.agentID == State.agentID else { throw AgentConfigurationError.identityMismatch }
        let configuration = try configuration ?? AgentConfigurations.load(named: State.configurationName)
        guard configuration.agentID == State.agentID else { throw AgentConfigurationError.identityMismatch }
        let runtimeCapabilities = try State.runtimeCapabilities(capabilities ?? configuration.capabilities)
        descriptor = AgentDescriptor(
            category: configuration.category, publicationChannels: configuration.communication.publicationChannels,
            id: configuration.agentID, name: State.configurationName,
            inputs: configuration.communication.inputKinds.subtracting([.actionResult]),
            outputs: [.communication, .actionCall, .toolCall, .control],
            capabilities: runtimeCapabilities)
        self.capacity = capacity
        self.chatProvider =
            chatProvider ?? {
                guard let chat else { throw CapabilityError.unavailable("Chat capability not configured") }
                return chat
            }
        let supportsSkills = State.supportsSkills
        guard !supportsSkills || stateContext != nil else {
            throw AgentConfigurationError.invalidField("State context required")
        }
        usesSkills = supportsSkills
        if supportsSkills {
            // The `task` variable's trigger needs its declaration; a missing one is a configuration error.
            guard
                try AgentConfigurations.stateSchema(named: State.configurationName).declaration(boundTo: "task") != nil
            else { throw AgentConfigurationError.invalidField("task state declaration") }
        }
        if supportsSkills, let communications {
            guard conversations.tasks.storageScope == communications.storageScope else {
                throw RecordStorageError.invalidRecord
            }
        }
        taskRecords = supportsSkills ? conversations.tasks : nil
        self.communicationPolicy = configuration.communication
        let labels = State.agentID == .assistant ? try InterruptionKeywordPolicy.load() : []
        self.allowsInterruptionKeyword = allowsInterruptionKeyword ?? { label, _ in labels.contains(label) }
        self.quietTimeout = quietTimeout
        self.savedWakeReply = savedWakeReply
        self.wakeIdentity = wakeIdentity
        self.listening = listening
        self.modelCapabilities = runtimeCapabilities
        _ = try AgentPrompts.load(named: State.configurationName)
        self.language = language
        self.prompt = prompt ?? State.systemPrompt
        self.observations = observations
        self.conversations = conversations
        self.communications = communications
        self.modelName = modelName
        let stream = AsyncStream<OutputEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(outputCapacity))
        outputs = stream.stream
        continuation = stream.continuation
        let triggers = try makeStateTriggers()
        triggerSlot.withLock { $0 = triggers }
    }

    /// Shared with explicit model diagnostics; capability declarations remain in role JSON.
    public nonisolated static func systemPrompt(capabilities: CapabilityRegistry) throws -> String {
        try State.systemPrompt(capabilities)
    }

    /// Complete fixed capabilities, including the State's own grants and controls.
    public nonisolated static func runtimeCapabilities(_ model: CapabilityRegistry) throws -> CapabilityRegistry {
        try State.runtimeCapabilities(model)
    }

    /// Speech and caption grants shared by every chat State; States add their own on top.
    nonisolated static func chatRuntimeCapabilities(_ model: CapabilityRegistry) throws -> CapabilityRegistry {
        try model.adding(
            internalActions: [playback, beginReply, caption]
                .filter { grant in
                    !model.internalActions.contains { $0.path == grant.path }
                },
            internalTools: [wakePlayback, playbackVolume, replyWaiting].filter { grant in
                !model.internalTools.contains { $0.path == grant.path }
            })
    }

    /// Shared speech/caption latency policy, independent of shared lexical parsing.
    public nonisolated static var textSegmentation: TextSegmentationPolicy {
        get throws {
            try TextSegmentationPolicy(hanziLimit: 60, otherLimit: 120, firstHanziLimit: 20, firstOtherLimit: 60)
        }
    }

    /// Agent-owned text expansion. Speech text is replaced with an audioID before Gateway admission.
    public nonisolated static func mapText(_ text: String) throws -> [GenerationEvent] {
        [
            .action(
                ActionCall(actionPath: playback.path, channel: playback.channel, parameters: ["text": text])),
            .action(try caption.call(["text": text])),
        ]
    }
}
