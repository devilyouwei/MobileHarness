import Foundation
import FunctionContracts

/// Scheduler-owned bounded outbox: every feedback-producing admission reserves its terminal slot.
struct ActionResultLedger {
    enum DeliveryState: String, Sendable { case reserved, pending, accepted, closed, expired }
    struct Record: Sendable {
        let executionID: String
        let result: ExecutionResult?
        let state: DeliveryState
    }
    enum Delivery: Sendable {
        case started(ExecutionStart)
        case finished(ExecutionResult)

        var executionID: String {
            switch self {
            case .started(let value): value.executionID
            case .finished(let value): value.executionID
            }
        }
    }
    private struct Entry {
        let invocation: ScheduledAction
        let order: UInt64
        let snapshot: ActionInvocationSnapshot
        var result: ExecutionResult?
        var startedAt: ContinuousClock.Instant?
        var startFailure: DeliveryState?
        var completedAt: ContinuousClock.Instant?
        var attempts = 0
        var nextAttempt: ContinuousClock.Instant = .now
    }
    private var entries: [String: Entry] = [:]
    private var history: [Record] = []
    private var order: UInt64 = 0
    private(set) var expiredResults: UInt64 = 0
    let capacity: Int
    let deliveryTimeout: Duration

    init(capacity: Int, deliveryTimeout: Duration = ExecutionLimits.defaultResultDeliveryTimeout) {
        precondition(ExecutionLimits.Results.capacityRange.contains(capacity) && deliveryTimeout > .zero)
        self.capacity = capacity
        self.deliveryTimeout = deliveryTimeout
    }

    // Settlement has its own lifetime. Diagnostic history may evict a terminal before its owner seals the batch.
    struct BatchKey: Hashable {
        let id: String
        let source: ExecutionSource
        let sessionID: String
    }
    private func batchKey(_ invocation: ScheduledAction) -> BatchKey? {
        invocation.envelope.batchID.map {
            BatchKey(
                id: $0, source: .init(source: invocation.envelope.source, owner: invocation.owner),
                sessionID: invocation.envelope.sessionID)
        }
    }
    private struct Batch {
        var pending = 0
        var retired = false
        var cleanupFailed = false
        var deliveryFailure: ActionSchedulingError?
    }
    private var batches: [BatchKey: Batch] = [:]
    private var collectedBatches: [BatchKey] = []

    mutating func openBatch(_ id: String, owner: ExecutionOwner) throws {
        let key = BatchKey(id: id, source: .endpoint(owner), sessionID: owner.sessionID)
        guard batches[key] == nil else { throw ActionSchedulingError.invalidSchedule }
        try checkBatchCapacity()
        batches[key] = Batch()
    }

    private func checkBatchCapacity() throws {
        guard batches.count - collectedBatches.count < ExecutionLimits.Results.unsettledOrUncollectedBatches else {
            throw ActionSchedulingError.resultCapacityExceeded
        }
    }

    mutating func retireBatches(where matches: (BatchKey) -> Bool) {
        let selected = batches.filter { matches($0.key) }
        for (id, batch) in selected {
            batches[id]?.retired = true
            if batch.pending == 0 { rememberCollected(id) }
        }
    }

    private mutating func settledOne(in id: BatchKey) {
        batches[id]?.pending -= 1
        if let batch = batches[id], batch.retired && batch.pending == 0 { rememberCollected(id) }
    }

    private mutating func rememberCollected(_ id: BatchKey) {
        guard batches[id] != nil, !collectedBatches.contains(id) else { return }
        if collectedBatches.count == ExecutionLimits.Results.collectedBatchHistory {
            batches[collectedBatches.removeFirst()] = nil
        }
        collectedBatches.append(id)
    }

    mutating func batchDelivered(_ batchID: String, owner: ExecutionOwner) throws -> Bool {
        let id = BatchKey(id: batchID, source: .endpoint(owner), sessionID: owner.sessionID)
        guard let batch = batches[id] else { throw ActionSchedulingError.invalidSchedule }
        guard batch.pending == 0 else { return false }
        rememberCollected(id)
        if batch.cleanupFailed {
            var errors: [any Error] = [ActionSchedulingError.cleanupUnconfirmed]
            if let failure = batch.deliveryFailure { errors.append(failure) }
            throw NativeCleanupFailure(errors: errors)
        }
        if let failure = batch.deliveryFailure { throw failure }
        return true
    }

    func retainsExecution(_ id: String) -> Bool {
        entries[id] != nil || history.contains { $0.executionID == id }
            || batches.values.contains {
                if case .resultDeliveryFailed(let executionID, _, _) = $0.deliveryFailure { return executionID == id }
                return false
            }
    }

    func checkCapacity(_ invocation: ScheduledAction) throws -> ActionInvocationSnapshot? {
        if let id = batchKey(invocation) {
            if let batch = batches[id] {
                guard !batch.retired, !collectedBatches.contains(id)
                else { throw ActionSchedulingError.invalidSchedule }
            } else {
                try checkBatchCapacity()
            }
        }
        guard invocation.feedback != .none else { return nil }
        guard invocation.owner != nil else { throw ActionExecutionError.invalidInvocation }
        let snapshot = try ActionInvocationSnapshot(invocation.call)
        let retained = entries.values.reduce(0) { $0 + $1.snapshot.retainedBytes }
        guard retained + snapshot.retainedBytes <= ExecutionLimits.Results.pendingInvocationBytes,
            entries.count < capacity
        else {
            throw ActionSchedulingError.resultCapacityExceeded
        }
        return snapshot
    }

    mutating func reserve(_ invocation: ScheduledAction, snapshot: ActionInvocationSnapshot?) {
        if let batch = batchKey(invocation) {
            batches[batch, default: Batch()].pending += 1
        }
        guard let snapshot else { return }
        order &+= 1
        entries[invocation.executionID] = Entry(invocation: invocation, order: order, snapshot: snapshot)
    }

    mutating func started(_ invocation: ScheduledAction) {
        if let collector = invocation.roundResults, let owner = invocation.owner {
            collector.started(
                .init(
                    executionID: invocation.executionID, owner: owner,
                    envelope: invocation.envelope, path: invocation.call.actionPath,
                    controlCapabilities: invocation.prepared?.descriptor.controlCapabilities ?? []))
        }
        guard invocation.feedback == .terminal,
            invocation.envelope.callID != nil || invocation.prepared?.descriptor.controlCapabilities.isEmpty == false
        else { return }
        entries[invocation.executionID]?.startedAt = .now
    }

    mutating func complete(
        _ invocation: ScheduledAction, status: ExecutionResult.Status, effect: ExecutionResult.Effect,
        completion: ActionCompletion? = nil, failure: ExecutionResult.Failure? = nil
    ) {
        let batch = batchKey(invocation)
        if let batch, completion?.cleanupConfirmed == false { batches[batch]?.cleanupFailed = true }
        if invocation.feedback == .none, let batch { settledOne(in: batch) }
        guard invocation.feedback == .terminal || invocation.roundResults != nil, let owner = invocation.owner else {
            return
        }
        let reserved = entries[invocation.executionID]
        let result = ExecutionResult(
            executionID: invocation.executionID, owner: owner, path: invocation.call.actionPath,
            envelope: invocation.envelope, status: status, effect: effect, completion: completion, failure: failure,
            invocation: reserved?.snapshot ?? invocation.envelope.invocationSnapshot)
        invocation.roundResults?.finished(result)
        // Closing a session can retire the reservation before the worker finishes.
        guard var entry = reserved else { return }
        entry.result = result
        entry.completedAt = .now
        entries[invocation.executionID] = entry
    }

    func ready() -> Delivery? {
        guard
            let entry = entries.values.filter({ ($0.startedAt != nil || $0.result != nil) && $0.nextAttempt <= .now })
                .min(by: { $0.order < $1.order })
        else { return nil }
        if entry.startedAt != nil, let owner = entry.invocation.owner {
            return .started(
                .init(
                    executionID: entry.invocation.executionID, owner: owner, envelope: entry.invocation.envelope,
                    path: entry.invocation.call.actionPath,
                    controlCapabilities: entry.invocation.prepared?.descriptor.controlCapabilities ?? []))
        }
        return entry.result.map(Delivery.finished)
    }

    var hasPending: Bool { nextDue() != nil }

    /// Earliest attempt time among deliverable starts and terminals.
    func nextDue() -> ContinuousClock.Instant? {
        entries.values.filter { $0.startedAt != nil || $0.result != nil }.map(\.nextAttempt).min()
    }

    mutating func delivered(_ delivery: Delivery, outcome: ActionResultDelivery) {
        let id = delivery.executionID
        guard var entry = entries[id] else { return }
        if case .started = delivery, let startedAt = entry.startedAt {
            if outcome == .retry, startedAt.duration(to: .now) < deliveryTimeout {
                deferRetry(&entry)
            } else {
                if outcome != .accepted { entry.startFailure = outcome == .closed ? .closed : .expired }
                entry.startedAt = nil
                entry.attempts = 0
                entry.nextAttempt = .now
            }
            entries[id] = entry
            return
        }
        switch outcome {
        case .accepted: finish(id, state: entry.startFailure ?? .accepted)
        case .closed: finish(id, state: .closed)
        case .retry:
            // Retry covers temporary receiver pressure only; an unresolved result must end as a visible failure.
            if let completedAt = entry.completedAt, completedAt.duration(to: .now) >= deliveryTimeout {
                expiredResults &+= 1
                finish(id, state: .expired)
                return
            }
            deferRetry(&entry)
            entries[id] = entry
        }
    }

    private func deferRetry(_ entry: inout Entry) {
        entry.attempts = min(entry.attempts + 1, ExecutionLimits.Results.maximumRetrySteps)
        entry.nextAttempt = .now.advanced(
            by: .milliseconds(ExecutionLimits.Results.retryStepMilliseconds * entry.attempts))
    }

    mutating func close(sessionID: String? = nil) {
        let selected = entries.filter { sessionID == nil || $0.value.invocation.envelope.sessionID == sessionID }.map(
            \.key)
        for id in selected { finish(id, state: .closed) }
    }

    func snapshot() -> [Record] {
        history
            + entries.values.sorted { $0.order < $1.order }.map {
                Record(
                    executionID: $0.invocation.executionID, result: $0.result,
                    state: $0.result == nil ? .reserved : .pending)
            }
    }

    private mutating func finish(_ id: String, state: DeliveryState) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        if let batch = batchKey(entry.invocation) {
            if state == .closed || state == .expired, batches[batch]?.deliveryFailure == nil {
                batches[batch]?.deliveryFailure = .resultDeliveryFailed(
                    executionID: id, path: entry.invocation.call.actionPath.description, state: state.rawValue)
            }
            settledOne(in: batch)
        }
        if history.count == ExecutionLimits.Results.settledResultHistory {
            history.removeFirst()
        }
        history.append(
            Record(
                executionID: id, result: entry.result, state: state))
        while history.reduce(0, { $0 + ($1.result?.invocation?.retainedBytes ?? 0) })
            > ExecutionLimits.Results.historicalInvocationBytes
        {
            history.removeFirst()
        }
    }
}
