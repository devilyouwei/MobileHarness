import AgentCore
import Foundation
import ModelKit
import StorageChat

extension AssistantChatWorker {
    /// Host control bypasses ordinary admission, including when the queue is full or paused.
    func receiveHostSessionControl(
        _ control: AssistantChatControl, message: AgentMessage, input: AgentInput
    ) async throws {
        guard input.metadata.contract == message.contract, input.metadata.version == 1,
            input.metadata.origin == .local, input.metadata.source == "runtime",
            input.metadata.incarnation == nil
        else { throw CommunicationError.unauthorized }
        try input.validate(message)
        let closesSession = control == .close
        if closesSession {
            if decisionTurn?.sessionID == input.sessionID { decisionTurn = nil }
            peerNotices.removeAll { $0.input.sessionID == input.sessionID }
            if input.sessionID == speechSessionID {
                cancelInterruptionWait()
                clearSpeechUtterances()
            }
        }
        guard !hostCancellationInProgress else { throw HarnessError.invalidTransition }
        hostCancellationInProgress = true
        hostCancellationSession = input.sessionID
        cancelledAdmissions.formUnion(
            admittingInputs.keys.filter {
                admittingInputs[$0] == input.sessionID
                    && (!preservingInterruptionSpeechAdmissions || !admittingSpeechFinals.contains($0))
            })
        defer {
            hostCancellationInProgress = false
            hostCancellationSession = nil
            drain()
        }
        reportHostCancellationFailure = false
        let cancelledActive = activeInput.flatMap { $0.sessionID == input.sessionID ? $0 : nil }
        let cancelledRound = cancelledActive == nil ? nil : roundID
        if let cancelledActive {
            hostCancelledInput = (cancelledActive.id, cancelledRound)
            worker?.cancel()
        }
        let oldIDs = Set(
            pendingRounds.values.filter { $0.input.sessionID == input.sessionID }.map { $0.input.id }
        )
        .union(
            continuationRounds.keys.filter { id in
                queue.inputs.contains { $0.id == id && $0.sessionID == input.sessionID }
            }
        )
        .union(cancelledActive.map { [$0.id] } ?? [])
        for key in pendingRounds.keys where pendingRounds[key]?.input.sessionID == input.sessionID {
            pendingRounds[key]?.cancelled = true
        }
        let cancelledSpeech = oldIDs.union(activeInterruption.map { [$0.replyInputID] } ?? [])
        for id in cancelledSpeech {
            await speechOutput?.cancel(
                input: AgentInput(id: id, sessionID: input.sessionID, payload: .text("")))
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
            closesSession && candidate.sessionID == input.sessionID && candidate.id != cancelledActive?.id
                && !pendingRounds.values.contains(where: { $0.input.id == candidate.id })
        }
        if closesSession { await decisionQueue.remove(sessionID: input.sessionID) }
        let controlRecord = try AgentContext<State>.Record(
            taskID: input.id, kind: input.metadata.contract, data: message.encodedContent())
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
        if closesSession { blockedSessions.remove(input.sessionID) }
        if activeInput?.sessionID == input.sessionID {
            let task = worker
            task?.cancel()
            await task?.value
        }
        let routing = routingWorkers.filter { routingSessions[$0.key] == input.sessionID }
        for task in routing.values { task.cancel() }
        for task in routing.values { await task.value }
        let views = (try await contextRepository.snapshot()).state.taskViews ?? [:]
        for view in views.values
        where !view.terminal && view.scope.sessionID == input.sessionID
            && view.scope.requester == descriptor.id && view.scope.execution != .background
        {
            let signal = try AgentTaskContent(text: "Listening closed").signal(.cancel, scope: view.scope)
            let report = try await communicate(signal.message(), parent: input, to: view.scope.executor)
            guard report.failure == nil, report.rejected.isEmpty, report.delivered.contains(view.scope.executor)
            else { throw CommunicationError.unavailableTarget }
        }
        try await contextRepository.update { context in
            let inputs = Set(
                context.work.filter {
                    $0.value.sessionID == input.sessionID && (closesSession || oldIDs.contains($0.key))
                }.map(\.key))
            try context.state.taskState?.interruptSession(input.sessionID, inputs: inputs)
            context.state.reconcileTaskCompressions()
        }
        if let tasks = try await contextRepository.snapshot().state.taskState {
            await publishTaskState(tasks)
        }
        if let cancelledActive { finishHostCancellation(cancelledActive, force: true) }
        for pending in cancelledQueued {
            guard emit(.control("agent.cancelled"), for: pending) else { throw HarnessError.queueFull }
        }
        try await conversations.checkpoint()
        if closesSession {
            defer { actionSessions?.close(session: input.sessionID) }
            try await closeScheduledSession?(input.sessionID)
        }
        if reportHostCancellationFailure { throw HarnessError.queueFull }
    }
}
