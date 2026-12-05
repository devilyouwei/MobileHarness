import Foundation

extension AssistantChatWorker where State == AssistantContextState {
    func admitTrigger(
        _ invocation: AgentTriggerInvocation, work: AgentTriggerWork
    ) async throws -> AgentTriggerAdmission {
        try Task.checkCancellation()
        guard invocation.canStart(), !triggerWorkActive, triggerTurnIsIdle, inputAdmission.tryAcquireIfIdle()
        else { return .busy }
        triggerWorkActive = true
        defer {
            triggerWorkActive = false
            drain()
        }
        do {
            defer { inputAdmission.release() }
            let goal = try await contextRepository.snapshot().state.taskState?.activeTaskID
            try Task.checkCancellation()
            guard goal == nil, triggerTurnIsIdle, !inputAdmission.hasWaitingAdmissions, invocation.canStart()
            else { return .busy }
        }
        try await work(invocation)
        return .accepted
    }

    private var triggerTurnIsIdle: Bool {
        lifecycle == .running && !taskControlInProgress && !hostCancellationInProgress
            && !executionCancellationBarrier && worker == nil && activeInput == nil && queue.isEmpty && admitting == 0
            && pendingRounds.isEmpty && readyRoundSettlements.isEmpty
    }
}
