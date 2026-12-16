import AgentCore
import Foundation
import ModelKit
import OSLog
import StorageChat
import StorageCore
import StorageTasks
import UI

extension AssistantChatWorker {
    func hasReplyWork(sessionID: String) -> Bool {
        activeInput?.sessionID == sessionID
            || pendingRounds.values.contains { $0.input.sessionID == sessionID && !$0.cancelled }
    }

    func hasActiveReply(sessionID: String) async -> Bool {
        guard lifecycle == .running else { return false }
        if hasReplyWork(sessionID: sessionID) { return true }
        let playing = await speechOutput?.isPlaying(sessionID: sessionID)
        return lifecycle == .running && (hasReplyWork(sessionID: sessionID) || playing == true)
    }

    public func status() -> AgentStatus {
        AgentStatus(lifecycle: lifecycle, queuedInputs: queue.count, processedInputs: processed)
    }

    func contextSnapshot() async throws -> AgentContext<State> {
        try await contextRepository.snapshot()
    }

    func actionsLogSession() -> String? { activeInput?.sessionID ?? uiSessionID }

    public func start() async throws {
        guard lifecycle == .registered else { throw HarnessError.invalidTransition }
        let saved = try await contextRepository.snapshot()
        if let listening {
            let policy = saved.state.speakingPolicy
            try await listening.apply(policy.enabled, source: .model, wakeCondition: policy.wakeCondition)
        }
        try await AssistantHistoryContext.attach(repository: contextRepository, store: conversations)
        _ = try await conversations.readCurrent()
        lifecycle = .running
    }
    public func receiveRequest(_ request: AgentProtocolRequest) async throws -> AgentRequestReply {
        let input = request.input
        guard case .custom(let message) = request.body,
            message.contract == NewConversationRequest.contract, request.operation == .submit,
            message.content(as: NewConversationRequest.self) != nil,
            input.metadata.origin == .agent, input.metadata.incarnation != nil,
            input.metadata.source == AgentID.applicationControl.rawValue
        else { throw CommunicationError.unauthorized }
        guard !input.metadata.expired else { throw CommunicationError.expired }
        try await failTask(session: input.sessionID, reason: "Conversation replaced")
        return .init(requestID: input.id, reference: input.id)
    }
    public func pause() async throws {
        guard lifecycle == .running else { throw HarnessError.invalidTransition }
        lifecycle = .paused
        cancelInterruptionWait()
        clearSpeechUtterances()
        var cancellationFailure: (any Error)?
        if State.acceptsDirectedUserInput {
            do {
                let views = (try await contextRepository.snapshot()).state.peerReceipts
                for view in views.values
                where !view.terminal && view.stage == .running && !AgentTaskMessaging.isPeer(view.scope.executor) {
                    let anchor = AgentInput(
                        id: UUID().uuidString, sessionID: view.scope.sessionID,
                        payload: .event("inference.suspended"))
                    let signal = try AgentTaskContent(text: "Inference suspended").signal(.cancel, scope: view.scope)
                    let report = try await communicate(signal.message(), parent: anchor, to: view.scope.executor)
                    guard report.failure == nil, report.rejected.isEmpty, report.delivered.contains(view.scope.executor)
                    else {
                        throw CommunicationError.unavailableTarget
                    }
                }
            } catch { cancellationFailure = error }
        }
        let current = activeInput
        let currentRound = roundID
        await decisionQueue.cancelAndWait()
        let parked = pendingRounds
        var seen: Set<String> = []
        let pending =
            (queue.inputs
            + parked.values.map(\.input)
            + batchMembers.values.flatMap { $0 }).filter {
                $0.id != current?.id && seen.insert($0.id).inserted
            }
        decisionTurn = nil
        pendingRounds.removeAll()
        readyRoundSettlements.removeAll()
        settlementAdmissions.removeAll()
        batchMembers.removeAll()
        batchTexts.removeAll()
        coordination.removeAll()
        interruptedInputs.removeAll()
        semanticMessages.removeAll()
        blockedSessions.removeAll()
        queue.removeAll()
        worker?.cancel()
        if let current { await speechOutput?.cancel(input: current) }
        await worker?.value
        for input in pending + (current.map { [$0] } ?? []) {
            continuationRounds[input.id] = nil
            inputInteractions[input.id] = nil
            try await contextRepository.update {
                if $0.work[input.id]?.state.terminal == false { try $0.transitionWork(input.id, to: .cancelled) }
            }
            do {
                try await conversations.finish(input.id, state: .cancelled, error: "Inference suspended")
            } catch AssistantHistoryError.missingTurn {}
            replyInputs.remove(input.id)
            let terminalRound =
                input.id == current?.id ? currentRound : parked.first { $0.value.input.id == input.id }?.key
            emit(.control("agent.cancelled"), for: input, terminalRound: terminalRound)
            if let scope = input.taskScope,
                (try await contextRepository.snapshot()).state.peerReceipts[scope.id]?.terminal != true
            {
                try await reportFixedTask(
                    scope, input: input,
                    result: ToolResult(callID: input.id, value: "Inference suspended", isError: true),
                    status: .cancelled)
            }
        }
        await publishInputQueue()
        if let cancellationFailure { throw cancellationFailure }
    }
    public func resume() async throws {
        guard lifecycle == .paused else { throw HarnessError.invalidTransition }
        lifecycle = .running
        drain()
    }
    public func stop() async {
        lifecycle = .stopped
        let cleanup = keywordCleanup?.task
        cleanup?.cancel()
        retireExecutionInterruption()
        listening?.cancelJudgment()
        cancelInterruptionWait()
        clearSpeechUtterances()
        for reference in Array(trackedTasks.keys) { await stopTrackingTask(reference) }
        await decisionQueue.cancelAndWait()
        await inputDecision?.stop()
        decisionTurn = nil

        lifecycle = .stopped
        peerNotices.removeAll()
        var seen: Set<String> = []
        let queued =
            (queue.inputs + pendingRounds.values.map(\.input) + batchMembers.values.flatMap { $0 }).filter {
                seen.insert($0.id).inserted && $0.id != activeInput?.id
            }
        pendingRounds.removeAll()
        readyRoundSettlements.removeAll()
        settlementAdmissions.removeAll()
        batchMembers.removeAll()
        batchTexts.removeAll()
        coordination.removeAll()
        interruptedInputs.removeAll()
        semanticMessages.removeAll()
        blockedSessions.removeAll()
        queue.removeAll()
        for pending in queued {
            do {
                try await contextRepository.update { context in
                    if context.work[pending.id]?.state.terminal == false {
                        try context.transitionWork(pending.id, to: .interrupted)
                    }
                }
            } catch { emit(.control("agent.historyError: \(error)"), for: pending) }
            do {
                try await conversations.finish(pending.id, state: .interrupted, error: "Agent stopped")
            } catch AssistantHistoryError.missingTurn {} catch {
                emit(.control("agent.historyError: \(error)"), for: pending)
            }
        }
        continuationRounds.removeAll()
        worker?.cancel()
        for task in routingWorkers.values { task.cancel() }
        messaging = nil
        for task in routingWorkers.values { await task.value }
        routingWorkers.removeAll()
        await speechOutput?.stop()
        await worker?.value
        await cleanup?.value
        replyInputs.removeAll()
        await publishInputQueue()
        do { try await conversations.checkpoint() } catch {
            if let input = activeInput ?? queued.last {
                emit(.control("agent.historyError: \(error)"), for: input)
            } else {
                Logger(subsystem: "dev.mobileharness", category: "AssistantHistory").error(
                    "History checkpoint failed: \(String(describing: error), privacy: .private)")
            }
        }
        promptRegistry?.close()
        continuation.finish()
        for taskSession in taskSessions {
            do { try await failTask(session: taskSession, reason: "Agent stopped") } catch {
                Logger(subsystem: "dev.mobileharness", category: "AgentTask").error(
                    "Task cleanup failed: \(String(describing:error), privacy:.private)")
            }
        }
    }
}
