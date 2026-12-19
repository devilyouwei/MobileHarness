import Actions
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
            try Task.checkCancellation()
            guard try await !AgentTaskActionApp.hasWork(stateCredential), triggerTurnIsIdle,
                !inputAdmission.hasWaitingAdmissions, invocation.canStart()
            else { return .busy }
        }
        try await work(invocation)
        return .accepted
    }

    private var triggerTurnIsIdle: Bool {
        lifecycle == .running && !hostCancellationInProgress
            && !executionCancellationBarrier && worker == nil && activeInput == nil && queue.isEmpty && admitting == 0
            && pendingRounds.isEmpty && readyRoundSettlements.isEmpty
    }
}
