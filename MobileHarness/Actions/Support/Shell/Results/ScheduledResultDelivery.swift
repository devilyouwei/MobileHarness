import Foundation
import FunctionContracts

extension ChannelScheduler {
    /// Only the delivery worker mutates its task handles, on the scheduler actor.
    struct ResultDelivery {
        fileprivate let deliverStart: @Sendable (ExecutionStart) async -> ActionResultDelivery
        fileprivate let deliverResult: @Sendable (ExecutionResult) async -> ActionResultDelivery
        fileprivate var deliveryWorker: Task<Void, Never>?
        fileprivate var deliveryAttempt: Task<Void, Never>?
        fileprivate(set) var deliveryAttemptID: String?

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

    public func finishBatchDelivery(_ batchID: String, owner: ExecutionOwner) async throws {
        try Task.checkCancellation()
        while try !resultLedger.batchDelivered(batchID, owner: owner) {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    public func finishResultDelivery() async { await resultDelivery.deliveryWorker?.value }

    public func resultSnapshot() -> [(executionID: String, result: ExecutionResult?, delivery: String)] {
        resultLedger.snapshot().map { ($0.executionID, $0.result, $0.state.rawValue) }
    }

    func joinDeliveryAttempt() async {
        await resultDelivery.deliveryAttempt?.value
    }

    func shutdownResultDelivery() async {
        resultLedger.close()
        resultDelivery.deliveryWorker?.cancel()
        resultDelivery.deliveryAttempt?.cancel()
        await resultDelivery.deliveryAttempt?.value
        await resultDelivery.deliveryWorker?.value
    }

    func startResultDelivery() {
        guard !isShutdown, resultDelivery.deliveryWorker == nil, resultLedger.hasPending else { return }
        resultDelivery.deliveryWorker = Task { await self.deliverResults() }
    }

    private func deliverResults() async {
        defer { resultDelivery.deliveryWorker = nil }
        while !Task.isCancelled, !isShutdown, resultLedger.hasPending {
            let next = resultLedger.ready()
            if let result = next, resultDelivery.deliveryAttempt == nil {
                let pair = AsyncStream<ActionResultDelivery>.makeStream(bufferingPolicy: .bufferingOldest(1))
                let attemptID = result.executionID
                resultDelivery.deliveryAttemptID = attemptID
                resultDelivery.deliveryAttempt = Task {
                    let outcome =
                        switch result {
                        case .started(let started): await resultDelivery.deliverStart(started)
                        case .finished(let finished): await resultDelivery.deliverResult(finished)
                        }
                    pair.continuation.yield(outcome)
                    pair.continuation.finish()
                    self.finishDeliveryAttempt(attemptID)
                }
                var iterator = pair.stream.makeAsyncIterator()
                let outcome = await iterator.next() ?? .closed
                resultLedger.delivered(result, outcome: outcome)
                if resultDelivery.deliveryAttemptID == attemptID { resultDelivery.deliveryAttempt?.cancel() }
            } else {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
    }

    private func finishDeliveryAttempt(_ id: String) {
        guard resultDelivery.deliveryAttemptID == id else { return }
        resultDelivery.deliveryAttempt = nil
        resultDelivery.deliveryAttemptID = nil
        startResultDelivery()
    }
}
