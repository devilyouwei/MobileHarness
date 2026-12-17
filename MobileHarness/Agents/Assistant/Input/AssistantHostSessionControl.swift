import AgentCore
import Foundation
import ModelKit
import StorageChat

extension AssistantChatWorker {
    /// Detach all members before awaiting storage so a subsequent admission cannot inherit them.
    func retireUndispatched(_ inputs: [AgentInput], failure: String? = nil) async throws {
        guard !inputs.isEmpty else { return }
        for input in inputs {
            inputInteractions[input.id] = nil
            coordination[input.id] = nil
            semanticMessages[input.id] = nil
            immediateInputs.remove(input.id)
            replyInputs.remove(input.id)
            settlementAdmissions.remove(input.id)
        }
        try await contextRepository.update { context in
            for input in inputs where context.work[input.id]?.state.terminal == false {
                try context.transitionWork(input.id, to: failure == nil ? .cancelled : .failed)
            }
        }
        var firstError: (any Error)?
        for input in inputs {
            do {
                try await conversations.finish(
                    input.id, state: failure == nil ? .cancelled : .failed, error: failure)
            } catch AssistantHistoryError.missingTurn {} catch { firstError = firstError ?? error }
        }
        if let firstError { throw firstError }
    }

    /// Host control bypasses ordinary admission, including when the queue is full or paused.
    func applySessionControl(
        _ control: AssistantSessionControl, sessionID: String, id: String = UUID().uuidString
    ) async throws {
        guard lifecycle == .running || lifecycle == .paused else { throw HarnessError.notRunning }
        let closesSession = control == .cancelSession
        if closesSession {
            if decisionTurn?.sessionID == sessionID { decisionTurn = nil }
            peerNotices.removeAll { $0.input.sessionID == sessionID }
            if sessionID == speechSessionID {
                cancelInterruptionWait()
                clearSpeechUtterances()
            }
        }
        guard !hostCancellationInProgress else { throw HarnessError.invalidTransition }
        hostCancellationInProgress = true
        hostCancellationSession = sessionID
        cancelledAdmissions.formUnion(
            admittingInputs.keys.filter {
                admittingInputs[$0] == sessionID
                    && (!preservingInterruptionSpeechAdmissions || !admittingSpeechFinals.contains($0))
            })
        defer {
            hostCancellationInProgress = false
            hostCancellationSession = nil
            drain()
        }
        reportHostCancellationFailure = false
        let cancelledActive = activeInput.flatMap { $0.sessionID == sessionID ? $0 : nil }
        let cancelledRound = cancelledActive == nil ? nil : roundID
        if let cancelledActive {
            hostCancelledInput = (cancelledActive.id, cancelledRound)
            worker?.cancel()
        }
        let oldIDs = Set(
            pendingRounds.values.filter { $0.input.sessionID == sessionID }.map { $0.input.id }
        )
        .union(
            continuationRounds.keys.filter { id in
                queue.inputs.contains { $0.id == id && $0.sessionID == sessionID }
            }
        )
        .union(cancelledActive.map { [$0.id] } ?? [])
        for key in pendingRounds.keys where pendingRounds[key]?.input.sessionID == sessionID {
            pendingRounds[key]?.cancelled = true
        }
        let cancelledSpeech = oldIDs.union(activeInterruption.map { [$0.replyInputID] } ?? [])
        for id in cancelledSpeech {
            await speechOutput?.cancel(
                input: AgentInput(id: id, sessionID: sessionID, payload: .text("")))
        }
        for id in oldIDs where continuationRounds[id] != nil {
            continuationRounds[id] = nil
            if let retired = queue.inputs.first(where: { $0.id == id }) {
                queue.remove(id: id)
                try await contextRepository.update { context in
                    if context.work[id]?.state.terminal == false {
                        try context.transitionWork(id, to: .cancelled)
                    }
                }
                try await conversations.finish(id, state: .cancelled, error: "Reply interrupted")
                try await finishBatch(retired, cancelled: true)
            }
        }
        let cancelledQueued = queue.inputs.filter { candidate in
            closesSession && candidate.sessionID == sessionID && candidate.id != cancelledActive?.id
                && !pendingRounds.values.contains(where: { $0.input.id == candidate.id })
        }
        if closesSession { await decisionQueue.remove(sessionID: sessionID) }
        let controlRecord = try AgentContext<State>.Record(
            taskID: id, kind: "assistant.control", data: JSONEncoder().encode(control))
        try await contextRepository.update { try $0.append(controlRecord, retainingLast: 4096) }
        for pending in cancelledQueued {
            replyInputs.remove(pending.id)
            continuationRounds[pending.id] = nil
            if pending.id != activeInput?.id {
                try await contextRepository.update { context in
                    if context.work[pending.id]?.state.terminal == false {
                        try context.transitionWork(pending.id, to: .cancelled)
                    }
                }
                do {
                    try await conversations.finish(pending.id, state: .cancelled)
                } catch AssistantHistoryError.missingTurn {} catch { throw error }
            }
        }
        for pending in cancelledQueued {
            queue.remove(id: pending.id)
            try await finishBatch(pending, cancelled: true)
        }
        if closesSession { blockedSessions.remove(sessionID) }
        if activeInput?.sessionID == sessionID {
            let task = worker
            task?.cancel()
            await task?.value
        }
        let routing = routingWorkers.filter { routingSessions[$0.key] == sessionID }
        for task in routing.values { task.cancel() }
        for task in routing.values { await task.value }
        let views = (try await contextRepository.snapshot()).state.peerReceipts
        for view in views.values
        where !view.terminal && view.scope.sessionID == sessionID
            && view.scope.requester == descriptor.id && view.scope.execution != .background
        {
            let signal = try AgentTaskContent(text: "Listening closed").signal(.cancel, scope: view.scope)
            let parent = AgentInput(id: id, sessionID: sessionID, payload: .event("task.cancel"))
            let report = try await communicate(signal.message(), parent: parent, to: view.scope.executor)
            guard report.failure == nil, report.rejected.isEmpty, report.delivered.contains(view.scope.executor)
            else { throw CommunicationError.unavailableTarget }
        }
        if closesSession { try await failTask(session: sessionID, reason: "Session closed") }
        if let cancelledActive { finishHostCancellation(cancelledActive, force: true) }
        for pending in cancelledQueued {
            guard emit(.control("agent.cancelled"), for: pending) else { throw HarnessError.queueFull }
        }
        try await conversations.checkpoint()
        if closesSession {
            defer { promptRegistry?.close(session: sessionID) }
            try await closeScheduledSession?(sessionID)
        }
        if reportHostCancellationFailure { throw HarnessError.queueFull }
    }
}
