import Foundation
import FunctionContracts

/// Scheduled result delivery runs on the scheduler actor so ledger updates stay ordered with Channel updates.
extension ChannelScheduler {
    /// Only the delivery worker mutates its task handles, on the scheduler actor.
    struct ResultDelivery {
        fileprivate let deliverStart: @Sendable (ExecutionStart) async -> ActionResultDelivery
        fileprivate let deliverResult: @Sendable (ExecutionResult) async -> ActionResultDelivery
        fileprivate var worker: Task<Void, Never>?
        fileprivate var attempt: Task<ActionResultDelivery, Never>?
        fileprivate(set) var attemptID: String?
        /// The worker sleeps on this task until the next retry is due; new evidence cancels it.
        fileprivate var backoff: Task<Void, Never>?
        fileprivate var batchWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]

        init(
            deliverStart: @escaping @Sendable (ExecutionStart) async -> ActionResultDelivery,
            deliverResult: @escaping @Sendable (ExecutionResult) async -> ActionResultDelivery
        ) {
            self.deliverStart = deliverStart
            self.deliverResult = deliverResult
        }
    }

    public func openBatch(_ id: String, owner: ExecutionOwner) throws {
        guard !isShutdown else { throw ActionSchedulingError.shutdown }
        try resultLedger.openBatch(id, owner: owner)
    }

    /// Waits until every result of the batch has a delivery outcome.
    public func finishBatchDelivery(_ batchID: String, owner: ExecutionOwner) async throws {
        try Task.checkCancellation()
        while try !resultLedger.batchDelivered(batchID, owner: owner) {
            try Task.checkCancellation()
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { resultDelivery.batchWaiters[id] = $0 }
            } onCancel: {
                Task { await self.resumeBatchWaiter(id) }
            }
        }
    }

    private func resumeBatchWaiter(_ id: UUID) {
        resultDelivery.batchWaiters.removeValue(forKey: id)?.resume()
    }

    /// Wakes batch waiters after any ledger change that can settle a batch.
    func notifyBatchWaiters() {
        let waiters = resultDelivery.batchWaiters.values
        resultDelivery.batchWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    public func finishResultDelivery() async { await resultDelivery.worker?.value }

    public func resultSnapshot() -> [(executionID: String, result: ExecutionResult?, delivery: String)] {
        resultLedger.snapshot().map { ($0.executionID, $0.result, $0.state.rawValue) }
    }

    func joinDeliveryAttempt() async {
        _ = await resultDelivery.attempt?.value
    }

    func shutdownResultDelivery() async {
        resultLedger.close()
        notifyBatchWaiters()
        resultDelivery.worker?.cancel()
        resultDelivery.backoff?.cancel()
        resultDelivery.attempt?.cancel()
        _ = await resultDelivery.attempt?.value
        await resultDelivery.worker?.value
    }

    /// Starts the worker, or wakes it early when it is waiting for a later retry.
    func startResultDelivery() {
        guard !isShutdown, resultLedger.hasPending else { return }
        guard resultDelivery.worker == nil else {
            resultDelivery.backoff?.cancel()
            return
        }
        resultDelivery.worker = Task { await self.deliverResults() }
    }

    private func deliverResults() async {
        defer { resultDelivery.worker = nil }
        while !Task.isCancelled, !isShutdown, let due = resultLedger.nextDue() {
            guard let delivery = resultLedger.ready() else {
                let backoff = Task { _ = try? await Task.sleep(until: due, clock: .continuous) }
                resultDelivery.backoff = backoff
                await backoff.value
                resultDelivery.backoff = nil
                continue
            }
            let deliverStart = resultDelivery.deliverStart
            let deliverResult = resultDelivery.deliverResult
            let attempt = Task {
                switch delivery {
                case .started(let started): await deliverStart(started)
                case .finished(let finished): await deliverResult(finished)
                }
            }
            resultDelivery.attempt = attempt
            resultDelivery.attemptID = delivery.executionID
            let outcome = await attempt.value
            resultDelivery.attempt = nil
            resultDelivery.attemptID = nil
            resultLedger.delivered(delivery, outcome: outcome)
            notifyBatchWaiters()
        }
    }
}
