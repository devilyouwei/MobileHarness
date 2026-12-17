import Actions
import AgentCore
import Foundation
import FunctionContracts
import ModelKit
import OSLog
import StorageChat
import StorageCore
import StorageTasks
import UI

struct InterruptionKeywordPolicy: Decodable {
    private let version: Int
    private let labels: [String]

    static func load() throws -> Set<String> {
        let path = try AgentConfigurations.roleAsset("Assistant", "Input/InterruptionKeywords.json")
        let policy = try JSONDecoder().decode(Self.self, from: AgentConfigurations.data(path))
        let labels = Set(policy.labels)
        guard policy.version == 1, (1...32).contains(labels.count), labels.count == policy.labels.count,
            labels.allSatisfy({ (1...128).contains($0.utf8.count) })
        else { throw AgentConfigurationError.invalidField(path) }
        return labels
    }
}

extension AssistantChatWorker {
    public func receive(_ input: AgentInput) async throws {
        switch input.payload {
        case .observation(let message) where message.contract == UserTextInput.contract:
            try validatePublication(input, message: message, from: .applicationControl)
            guard let value = message.content(as: UserTextInput.self) else { throw CommunicationError.invalidPayload }
            try value.validate()
            guard uiTextOrdinal < UInt64.max else { throw CommunicationError.capacityExceeded }
            uiTextOrdinal += 1
            try await receive(
                AgentInput(
                    id: input.id, sessionID: input.sessionID, payload: .text(value.text),
                    metadata: input.metadata, turn: AgentTurn(id: input.id, ordinal: uiTextOrdinal)), awakened: false)
        case .observation(let message) where message.contract == ListeningPolicyChange.contract:
            try validatePublication(input, message: message, from: .speechPerception)
            guard let policy = message.content(as: ListeningPolicyChange.self) else {
                throw CommunicationError.invalidPayload
            }
            try policy.validate()
            if try await updateListeningConsent(
                enabled: policy.enabled, cancelsReply: policy.cancelsReply,
                sessionID: input.sessionID, changedAt: policy.changedAt)
            {
                if policy.cancelsReply { try await interruptReplyAtListeningRevocation(sessionID: input.sessionID) }
                if policy.resumeSpeaking, try await !allowsChat() { try await updateSpeakingFromHost(true) }
            }
        default: try await receive(input, awakened: false)
        }
    }

    private func validatePublication(_ input: AgentInput, message: AgentMessage, from source: AgentID) throws {
        guard input.metadata.origin == .agent, input.metadata.incarnation != nil,
            input.metadata.source == source.rawValue,
            communicationPolicy.subscriptions.contains(where: {
                $0.protocol == message.contract && $0.sources.contains(source.rawValue)
                    && $0.channel == input.metadata.topic
            })
        else { throw CommunicationError.unauthorized }
        guard input.metadata.contract == message.contract, input.metadata.version == 1 else {
            throw CommunicationError.invalidPayload
        }
        guard !input.metadata.expired else { throw CommunicationError.expired }
        try input.validate(message)
    }

    func receiveAwakeningInput(_ input: AgentInput) async throws {
        try await receive(input, awakened: true)
    }

    private func receive(_ input: AgentInput, awakened: Bool) async throws {
        if input.metadata.origin == .local {
            try input.context.validate()
            if case .text(let text) = input.payload, text.utf8.count > 16_384 {
                throw CommunicationError.invalidPayload
            }
        }
        guard acceptsSpeechAfterStop(input) else { return }
        let recognition = input.payload.speechRecognition
        if let recognition, input.sessionID == speechSessionID {
            if !input.metadata.expired, recognition.generation == speechCaptureGeneration,
                input.metadata.source == AgentID.speechPerception.rawValue, input.metadata.origin == .agent,
                recognition.text.contains(where: { $0.isLetter || $0.isNumber })
            {
                lastRecognizedWindow = captureWindows
            }
            guard recognition.kind == .final else { return }
            guard !input.metadata.expired else { throw CommunicationError.expired }
            if case .observation(let message) = input.payload { try input.validate(message) }
            if let match = recognition.wakeMatch ?? recognition.interruptionMatch {
                guard input.metadata.origin == .agent, input.metadata.incarnation != nil,
                    communicationPolicy.subscriptions.contains(where: {
                        $0.protocol == SpeechRecognition.contract && $0.sources.contains(input.metadata.source)
                            && input.metadata.topic == $0.channel
                    })
                else { throw CommunicationError.unauthorized }
                guard input.metadata.contract == SpeechRecognition.contract, input.metadata.version == 1,
                    input.turn?.id == match.utterance
                else { throw CommunicationError.invalidPayload }
            }
            if recognition.wakeMatch != nil, let generation = recognition.generation,
                retiredSpeechGenerations.contains(generation)
            {
                return
            }
            if !awakened, input.turn != nil, !noteSpeechTerminal(input) { return }
        }
        let admissionEpoch = listeningInputEpoch
        let ordered: Bool
        if case .text = input.payload {
            ordered = true
        } else if recognition?.kind == .final {
            ordered = true
        } else if case .observation(let message) = input.payload,
            message.content(as: SpeechKeywordMatch.self)?.wakeProfileRevision != nil
                || message.content(as: AgentTaskResponse.self) != nil
                || message.content(as: AgentTaskSignal.self).map({ AgentTaskMessaging.isPeer($0.scope.executor) })
                    == true
        {
            ordered = true
        } else {
            ordered = false
        }
        do {
            let serial = ordered
            if serial { try await inputAdmission.acquire() }
            defer { if serial { inputAdmission.release() } }
            guard input.sessionID != speechSessionID || admissionEpoch == listeningInputEpoch else { return }
            try await receiveSignal(input, awakened: awakened)
        } catch {
            if input.sessionID == speechSessionID, recognition?.kind == .final, let turn = input.turn {
                speechEnded(turn.id)
            }
            if (error as? CommunicationError) == .invalidPayload {
                ContainerInputMetrics.rejected(input, role: "ChatWorker")
            }
            if input.metadata.origin == .local || recognition?.kind == .final,
                (error as? CommunicationError) != .unauthorized,
                (error as? HarnessError) != .notRunning,
                descriptor.inputs.contains(input.payload.kind)
            {
                emit(.control("agent.error: input rejected: \(error)"), for: input)
            }
            throw error
        }
    }

    func receiveSignal(
        _ input: AgentInput, semantic: AssistantInputMessage? = nil,
        awakened: Bool = false
    ) async throws {
        let epoch = listeningInputEpoch
        guard acceptsSpeechAfterStop(input) else { return }
        if try await receivePeerObservation(input) { return }
        if let recognition = input.payload.speechRecognition, recognition.kind == .final,
            input.sessionID == speechSessionID,
            try await receiveSpeechFinal(input, recognition: recognition, awakened: awakened)
        {
            return
        }
        if !awakened, AssistantInputMessage.isUser(input), case .text(let text) = input.payload,
            try await !allowsChat()
        {
            guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                listening?.receiveQuiet(text, input)
            }
            return
        }
        let arrivedAt = ContinuousClock.now
        let turnAtArrival = executionCancellationBarrier ? nil : decisionTurn
        let replyAtArrival = turnAtArrival != nil && hasReplyWork(sessionID: input.sessionID)
        let playbackAtArrival =
            inputDecision == nil || turnAtArrival == nil
            ? nil : await speechOutput?.isPlaying(sessionID: input.sessionID)
        let arrival = InputArrival(
            instant: arrivedAt, turn: turnAtArrival, hasReplyWork: replyAtArrival, isPlaying: playbackAtArrival)
        if case .observation(let message) = input.payload, message.contract == ContainerFailureEvent.contract {
            throw CommunicationError.unauthorized
        }

        if State.isContextObservation(input) {
            guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
            try await contextRepository.update { try $0.state.applyContextObservation(input) }
            return
        }
        if case .observation(let message) = input.payload,
            let report = message.content(as: AgentTaskResponse.self)
        {
            guard try await receiveTaskReport(report, input: input) else { return }
            if report.signal.kind == .result { await stopTrackingTask(report.signal.scope.id) }
            return
        }
        if case .observation(let message) = input.payload,
            let signal = message.content(as: AgentTaskSignal.self)
        {
            guard
                !AgentTaskMessaging.isPeer(signal.scope.executor)
                    || (signal.kind != .progress && signal.kind != .result)
            else { throw CommunicationError.unauthorized }
            try await receiveTask(signal, input: input)
            if signal.kind == .result { await stopTrackingTask(signal.scope.id) }
            return
        }
        if State.acceptsDirectedUserInput, case .observation(let message) = input.payload,
            let intent = message.content(as: AgentTaskInputIntent.self)
        {
            try await forwardDirectedInput(intent, input: input)
            return
        }
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        guard
            semantic != nil || AssistantInputMessage.isUser(input) || input.metadata.origin == .local
                || descriptor.inputs.contains(input.payload.kind)
        else {
            throw HarnessError.unsupportedInput
        }
        if case .event = input.payload { throw HarnessError.unsupportedInput }
        guard !input.metadata.expired else { throw CommunicationError.expired }
        guard input.sessionID != speechSessionID || epoch == listeningInputEpoch else { return }
        try await admitInput(input, semantic: semantic, awakened: awakened, arrival: arrival)
    }

    /// Reply and playback state sampled when an input arrives, before admission can suspend.
    struct InputArrival {
        let instant: ContinuousClock.Instant
        let turn: DecisionTurn?
        let hasReplyWork: Bool
        let isPlaying: Bool?
    }

    private func admitInput(
        _ input: AgentInput, semantic: AssistantInputMessage?, awakened: Bool, arrival: InputArrival
    ) async throws {
        if case .observation(let observation) = input.payload {
            guard case .transcript(_, final: true)? = observation.perception else {
                throw HarnessError.unsupportedInput
            }
            _ = try observation.validatedSize()
        }
        let epoch = listeningInputEpoch
        let isUser = semantic == nil && AssistantInputMessage.isUser(input)
        if isUser {
            let views = try await interactionViews(sessionID: input.sessionID)
            if !views.isEmpty {
                guard inputInteractions[input.id] != nil || inputInteractions.count < capacity + 1 else {
                    throw CommunicationError.capacityExceeded
                }
                inputInteractions[input.id] = views
            }
        }
        let trackedSpeechFinal = isTrackedSpeechFinal(input)
        guard
            hostCancellationSession != input.sessionID
                || (preservingInterruptionSpeechAdmissions && trackedSpeechFinal)
        else { throw HarnessError.invalidTransition }
        do {
            try await checkAdmissionCapacity(for: input, semantic: semantic)
        } catch {
            inputInteractions[input.id] = nil
            throw error
        }
        guard input.sessionID != speechSessionID || epoch == listeningInputEpoch else {
            inputInteractions[input.id] = nil
            return
        }
        if fullDuplex {
            guard semanticMessages[input.id] == nil else { throw CommunicationError.outOfOrder }
            guard semantic != nil || isUser else { throw CommunicationError.unauthorized }
            semanticMessages[input.id] =
                try semantic
                ?? makeSemanticMessage(
                    input: input, role: .user,
                    channel: input.payload.kind == .text ? "input" : "speechPerception",
                    content: Self.inputText(input) ?? "")
        }
        var admitted = false
        defer {
            if !admitted {
                semanticMessages[input.id] = nil
            }
        }
        admitting += 1
        admittingInputs[input.id] = input.sessionID
        if trackedSpeechFinal { admittingSpeechFinals.insert(input.id) }
        defer {
            admitting -= 1
            admittingInputs[input.id] = nil
            admittingSpeechFinals.remove(input.id)
            cancelledAdmissions.remove(input.id)
            if settlementAdmissions.contains(input.id) { drain() }
        }
        do {
            if semantic?.senderRole == .agent {
                try promptRegistry?.open(session: input.sessionID)
                try await contextRepository.update { context in
                    try context.beginWork(input.id, sessionID: input.sessionID)
                }
            } else {
                try await prepareSignal(input)
            }
        } catch {
            inputInteractions[input.id] = nil
            throw error
        }
        let userText: String?
        if case .text(let text) = input.payload {
            userText = text
        } else if case .transcript(let text, final: true)? = input.payload.perception {
            userText = text
        } else {
            userText = nil
        }
        if let userText {
            guard userText.utf8.count <= 16_384 else { throw CommunicationError.invalidPayload }
            do {
                _ = try await conversations.admitUserInput(id: input.id, user: userText, model: "Not started")
                if fullDuplex {
                    var evidence = AssistantInputCoordination(
                        source: input.metadata.source, capturedAt: String(input.metadata.capturedAt))
                    attachSpeechInterruption(to: input, evidence: &evidence)
                    coordination[input.id] = evidence
                    try await conversations.recordCoordination(evidence, for: input.id)
                }
            } catch {
                let admissionFailure = error
                do { try await contextRepository.update { try $0.transitionWork(input.id, to: .failed) } } catch {
                    emit(.control("agent.error: admission cleanup failed: \(error)"), for: input)
                }
                do {
                    try await conversations.finish(
                        input.id, state: .failed, error: String(describing: admissionFailure))
                } catch AssistantHistoryError.missingTurn {} catch {
                    emit(.control("agent.historyError: \(error)"), for: input)
                }
                throw admissionFailure
            }
        }
        guard lifecycle == .running || lifecycle == .paused else {
            inputInteractions[input.id] = nil
            throw HarnessError.notRunning
        }
        if !acceptsSpeechAfterStop(input) || (input.sessionID == speechSessionID && epoch != listeningInputEpoch) {
            inputInteractions[input.id] = nil
            coordination[input.id] = nil
            try await contextRepository.update { context in
                if context.work[input.id]?.state.terminal == false {
                    try context.transitionWork(input.id, to: .cancelled)
                }
            }
            try await conversations.finish(input.id, state: .cancelled)
            return
        }
        guard !cancelledAdmissions.contains(input.id),
            hostCancellationSession != input.sessionID
                || (preservingInterruptionSpeechAdmissions && trackedSpeechFinal)
        else {
            inputInteractions[input.id] = nil
            try await contextRepository.update { context in
                if context.work[input.id]?.state.terminal == false {
                    try context.transitionWork(input.id, to: .cancelled)
                }
            }
            throw CancellationError()
        }
        // Freeze context and target before enqueue can trigger this input's own reply.
        let occupied = arrival.hasReplyWork || arrival.isPlaying == true
        let turn = occupied ? arrival.turn.flatMap { $0.sessionID == input.sessionID ? $0 : nil } : nil
        let keywordInterrupted = hasKeywordInterruption(for: input)
        // Idle input skips interruption Decision and uses ordinary queue admission.
        let snapshot = (turn != nil && !keywordInterrupted && !awakened ? userText : nil).map { text in
            InputDecisionSnapshot(
                input: input, text: text,
                currentAssistantReply: turn?.assistant ?? "", receivedAt: arrival.instant)
        }
        try queue.admit(input, disposition: .enqueue(priority: 0))
        admitted = true
        if isUser { blockedSessions.remove(input.sessionID) }
        if isUser { replyInputs.insert(input.id) }
        if isUser, let inputDecision, let snapshot, let target = turn?.id,
            canRunInterruptDecision(target: target, sessionID: input.sessionID)
        {
            await submitInterruptDecision(snapshot, target: target, input: input, using: inputDecision)
        }
        if fullDuplex { await publishInputQueue() }
        if input.sessionID == speechSessionID, case .transcript(_, final: true)? = input.payload.perception,
            let turn = input.turn
        {
            speechEnded(turn.id)
        }
        if lifecycle == .running { drain() }
    }

    /// Rejects an input that would exceed the queue, live-work, text or source bounds.
    private func checkAdmissionCapacity(for input: AgentInput, semantic: AssistantInputMessage?) async throws {
        let ordinary = queue.inputs.filter { pending in
            !fullDuplex
                || (continuationRounds[pending.id] == nil
                    && !pendingRounds.values.contains { $0.input.id == pending.id })
        }
        let preparing = preparingBatchID.flatMap { batchMembers[$0] } ?? []
        let waitingMembers = ordinary.flatMap { batchMembers[$0.id] ?? [$0] } + preparing
        // Only a failed, full batch can borrow one slot, and only for a user who can retry it.
        let retry =
            fullDuplex && semantic == nil && AssistantInputMessage.isUser(input)
            && admitting == 0 && waitingMembers.count == capacity && ordinary.count == 1
            && ordinary[0].sessionID == input.sessionID && ordinary[0].taskScope?.id == input.taskScope?.id
            && batchMembers[ordinary[0].id]?.count == capacity && blockedSessions.contains(input.sessionID)
        guard waitingMembers.count + admitting < capacity || retry else {
            throw HarnessError.queueFull
        }
        if fullDuplex {
            let live = try await contextRepository.snapshot().work.values.filter { !$0.state.terminal }
            guard live.count + admitting < 64 else { throw HarnessError.queueFull }
            guard
                waitingMembers.reduce(
                    0,
                    { total, queued in total + (Self.inputText(queued)?.utf8.count ?? 0) })
                    + (Self.inputText(input)?.utf8.count ?? 0) <= 524_288 + (retry ? 16_384 : 0),
                Set(waitingMembers.map { $0.metadata.source } + [input.metadata.source]).count <= 32,
                semantic?.senderRole != .agent
                    || waitingMembers.filter({ semanticMessages[$0.id]?.senderRole == .agent }).count < 16
            else { throw CommunicationError.capacityExceeded }
        }
        if let text = Self.inputText(input), text.utf8.count > 16_384 {
            throw CapabilityError.invalidRequest("Agent input exceeds 16 KiB")
        }
    }

    /// A rejected submission leaves the input queued and records the failure in the Decision log.
    private func submitInterruptDecision(
        _ snapshot: InputDecisionSnapshot, target: UUID, input: AgentInput, using decision: AssistantInputDecision
    ) async {
        do {
            try await decisionQueue.submit(
                .init(
                    snapshot: snapshot, target: target,
                    interrupt: { [weak self] signal, session, route in
                        guard let self else { throw CommunicationError.unavailableTarget }
                        return try await self.admitInterrupt(
                            signal, sessionID: session, source: "decision", keyword: nil,
                            cause: .init(
                                inputID: input.id, source: input.metadata.source,
                                capturedAt: String(input.metadata.capturedAt), route: route.rawValue))
                    },
                    complete: { [weak self] snapshot, result, duration in
                        await self?.completeInputDecision(snapshot, outcome: result, duration: duration)
                    }, updated: { [weak self] in await self?.publishInputQueue() },
                    canClassify: { [weak self] in
                        await self?.canRunInterruptDecision(target: target, sessionID: input.sessionID) ?? false
                    }), using: decision)
        } catch {
            let failure = InputDecisionOutcome(
                route: .failed, modelResult: nil,
                interruptStatus: "decision_failed",
                reason: "Decision admission failed; input remains queued: \(error)",
                requests: [], failure: .model)
            emit(.control("decision.error: \(error)"), for: input)
            await decisionLog?(snapshot, failure, .zero)
        }
    }

    func interactionViews(sessionID: String) async throws -> [AssistantPeerReceipt] {
        let foreground = foregroundInteraction
        let views = try await contextRepository.snapshot().state.peerReceipts
        return views.values.filter {
            !$0.terminal && $0.scope.sessionID == sessionID && $0.stage == .waitingUser
                && ($0.scope.id == foreground || AgentTaskMessaging.isPeer($0.scope.executor))
        }
    }

    func handleText(_ incomingText: String, input: AgentInput) -> Bool {
        let text = batchTexts[input.id] ?? incomingText
        activeInput = input
        beginDecisionTurn(input)
        if immediateInputs.remove(input.id) != nil {
            worker = Task { await self.emitImmediate(text, for: input) }
            return true
        }
        worker = Task {
            do {
                let binding: any ChatCapability
                if let resumed = continuationRounds[input.id] {
                    binding = resumed.capability
                } else {
                    binding = try await chatProvider()
                    try Task.checkCancellation()
                }
                await self.generate(text, input: input, using: binding)
            } catch {
                do {
                    if try await retainPreparedBatch(input, error: error) {
                        activeInput = nil
                        worker = nil
                        drain()
                        return
                    }
                } catch { emit(.control("agent.error: batch retention failed: \(error)"), for: input) }
                if Task.isCancelled {
                    await finishFailedGeneration(
                        CancellationError(), input: input, recorded: true, cancelledParkedRound: false)
                    activeInput = nil
                    worker = nil
                    finishHostCancellation(input)
                    drain()
                    return
                }
                emitFailure(error, for: input)
                do { try await contextRepository.update { try $0.transitionWork(input.id, to: .failed) } } catch {
                    emit(.control("agent.error: context commit failed: \(error)"), for: input)
                }
                do {
                    try await failTask(session: input.sessionID, reason: String(describing: error))
                } catch { emit(.control("agent.error: task cleanup failed: \(error)"), for: input) }
                do { try await conversations.finish(input.id, state: .failed, error: String(describing: error)) } catch
                { emit(.control("agent.historyError: \(error)"), for: input) }
                if let scope = input.taskScope {
                    do {
                        try await reportFixedTask(
                            scope, input: input,
                            result: ToolResult(
                                callID: input.id,
                                value: String(describing: error), isError: true))
                    } catch { emit(.control("agent.error: task report failed: \(error)"), for: input) }
                }
                do { try await finishBatch(input, failure: String(describing: error)) } catch {
                    emit(.control("agent.historyError: batch cleanup failed: \(error)"), for: input)
                }
                inputInteractions[input.id] = nil
                activeInput = nil
                worker = nil
                finishHostCancellation(input)
                drain()
            }
        }
        return true
    }
    func makeSemanticMessage(
        input: AgentInput, role: AssistantInputMessage.Role, channel: String, content: String,
        time: Date? = nil
    ) throws -> AssistantInputMessage {
        guard semanticSequence < UInt64.max else { throw CommunicationError.capacityExceeded }
        semanticSequence += 1
        let received = Date()
        let captured = input.metadata.capturedAt
        let eventTime: Date
        if role == .user, captured.isFinite, captured >= 0, captured <= ProcessInfo.processInfo.systemUptime {
            eventTime = clockDate.addingTimeInterval(captured - clockUptime)
        } else {
            eventTime = received
        }
        return AssistantInputMessage(
            seq: semanticSequence, time: time ?? eventTime, senderRole: role, channel: channel, content: content)
    }

    /// A prepared batch remains bounded in memory. Only a new admitted user input retries it.
    func retainPreparedBatch(_ input: AgentInput, error: any Error) async throws -> Bool {
        guard fullDuplex, preparingBatchID == input.id, !Task.isCancelled, !(error is CancellationError),
            lifecycle == .running || lifecycle == .paused,
            !pendingRounds.values.contains(where: { $0.input.id == input.id }),
            semanticMessages[input.id] != nil
        else { return false }
        guard try await conversations.resetUndispatchedInput(input.id) else { return false }
        try await contextRepository.update { try $0.transitionWork(input.id, to: .queued) }
        guard !Task.isCancelled, preparingBatchID == input.id else { return false }
        if !queue.inputs.contains(where: { $0.id == input.id }) {
            try queue.admit(input, disposition: .enqueue(priority: 0))
        }
        preparingBatchID = nil
        batchTexts[input.id] = nil
        if !queue.inputs.contains(where: {
            $0.id != input.id && $0.sessionID == input.sessionID && $0.taskScope?.id == input.taskScope?.id
                && AssistantInputMessage.isUser($0)
        }) {
            blockedSessions.insert(input.sessionID)
        }
        emitFailure(error, for: input)
        if let members = batchMembers[input.id], members.count > capacity, let extra = members.last {
            batchMembers[input.id] = Array(members.dropLast())
            let reason = "input rejected: retry failed before dispatch, retained \(capacity) earlier inputs"
            emit(.control("agent.error: \(reason)"), for: extra)
            do {
                try await retireUndispatched([extra], failure: reason)
            } catch {
                emit(.control("agent.historyError: \(error)"), for: extra)
            }
        }
        await publishInputQueue()
        return true
    }

    static func inputText(_ input: AgentInput) -> String? {
        switch input.payload {
        case .text(let text): return text
        case .observation(let message):
            if case .transcript(let text, final: true)? = message.perception { return text }
            return nil
        default: return nil
        }
    }
    func drain() {
        guard worker == nil, lifecycle == .running, !hostCancellationInProgress, !triggerWorkActive else { return }
        if let index = readyRoundSettlements.firstIndex(where: { id in
            guard let pending = pendingRounds[id] else { return false }
            return !executionCancellationBarrier || pending.cancelled
        }), let pending = pendingRounds[readyRoundSettlements[index]] {
            let id = readyRoundSettlements.remove(at: index)
            pendingRounds[id]?.settling = true
            let input = pending.input
            // Finish admissions already in flight for the same batch before selecting the next model input.
            settlementAdmissions.formUnion(admittingInputs.filter { $0.value == input.sessionID }.keys)
            processed += 1
            activeInput = input
            beginDecisionTurn(input)
            worker = Task { await self.generate(pending.text, input: input, using: pending.chat, settlingRoundID: id) }
            return
        }
        guard !executionCancellationBarrier, pendingRounds.isEmpty else { return }
        settlementAdmissions.formIntersection(Set(admittingInputs.keys))
        guard settlementAdmissions.isEmpty else { return }
        while lifecycle == .running && !queue.isEmpty {
            var excluded = Set(
                queue.inputs.filter { queued in
                    blockedSessions.contains(queued.sessionID)
                        || (queued.sessionID == speechSessionID && interruptionWait != nil)
                }.map(\.id))
            let ordinarySpeech = queue.inputs.filter {
                $0.sessionID == speechSessionID && !excluded.contains($0.id)
            }
            if ordinarySpeech.contains(where: { !isAfterSpeechWindow($0) }) {
                excluded.formUnion(ordinarySpeech.filter { isAfterSpeechWindow($0) }.map(\.id))
            }
            guard let entry = queue.take(excluding: excluded) else { return }
            let input = entry.input
            processed += 1
            let resuming = continuationRounds[input.id] != nil
            if fullDuplex || resuming, !immediateInputs.contains(input.id), let original = Self.inputText(input) {
                // Keep the originating round as owner. Only new arrivals belong in this request's user message.
                let eligible = queue.inputs.filter {
                    $0.sessionID == input.sessionID && !excluded.contains($0.id)
                        && $0.taskScope?.id == input.taskScope?.id && continuationRounds[$0.id] == nil
                        && !immediateInputs.contains($0.id) && Self.inputText($0) != nil
                }
                let entries = (resuming ? [] : [input]) + eligible
                var seen: Set<String> = []
                let members = entries.flatMap { batchMembers[$0.id] ?? [$0] }.filter { seen.insert($0.id).inserted }
                do {
                    if !members.isEmpty {
                        let text: String
                        if fullDuplex {
                            let values = try members.map { member in
                                guard let value = semanticMessages[member.id] else {
                                    throw CommunicationError.invalidPayload
                                }
                                return value
                            }
                            let retained = Set(entries.flatMap { batchMembers[$0.id] ?? [] }.map(\.id))
                            let failed = Set(
                                zip(members, values).compactMap { retained.contains($0.id) ? $1.seq : nil })
                            text = try AssistantInputBatch(messages: values).text(
                                previouslyFailed: failed, language: AgentPrompts.normalizedLanguage(language()))
                        } else {
                            text = members.compactMap(Self.inputText).joined(separator: "\n")
                        }
                        for entry in eligible {
                            queue.remove(id: entry.id)
                            batchMembers[entry.id] = nil
                            batchTexts[entry.id] = nil
                        }
                        if resuming {
                            continuationRounds[input.id]?.joinedIDs = members.map(\.id)
                            batchMembers[input.id, default: [input]] += members
                        } else {
                            batchMembers[input.id] = members
                            if fullDuplex { preparingBatchID = input.id }
                        }
                        batchTexts[input.id] = text
                    }
                    if handleText(original, input: input) {
                        if input.sessionID == speechSessionID { interruptionBatchStartedAt = nil }
                        return
                    }
                } catch {
                    blockedSessions.insert(input.sessionID)
                    do { try queue.admit(input, disposition: .enqueue(priority: entry.priority)) } catch {
                        emitFailure(error, for: input)
                    }
                    emitFailure(error, for: input)
                    return
                }
            }
            switch input.payload {
            case .text(let text):
                if handleText(text, input: input) { return }
            case .observation(let message):
                switch message.perception {
                case .some(.transcript(let text, final: true)):
                    if handleText(text, input: input) { return }
                default: break
                }
            // Unsupported input is rejected by the descriptor; receipts are handled before this switch.
            case .image, .audio, .event: break
            }
        }
        if lifecycle == .running,
            let index = peerNotices.firstIndex(where: {
                interruptionWait == nil || $0.input.sessionID != speechSessionID
            })
        {
            let notice = peerNotices.remove(at: index)
            activePeerTaskNoticeID = notice.input.id
            activeInput = notice.input
            worker = Task { await playPeerTaskNotice(notice) }
        }
    }
    func beginReplyTurn(_ input: AgentInput) throws {
        guard input.turn != nil else { return }
        if begunTurn == input.turn, begunSession == input.sessionID, begunRoundID == roundID, begunInputID == input.id {
            return
        }
        let call = ActionCall(Avatar.beginReplyTurn())
        if roundID != nil {
            guard generationCalls < ActionCallLimits.callsPerScope else { throw GenerationError.limitExceeded }
            generationCalls += 1
        }
        guard try emitAction(call, for: input) else { throw HarnessError.queueFull }
        begunInputID = input.id
        begunSession = input.sessionID
        begunTurn = input.turn
        begunRoundID = roundID
    }
}
