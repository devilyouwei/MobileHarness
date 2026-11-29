import Foundation
import FunctionContracts

/// Scheduler-owned bounded outbox: every feedback-producing admission reserves its terminal slot.
struct ActionResultLedger {
    enum DeliveryState: String, Sendable { case reserved, pending, accepted, closed, expired }
    struct Record: Sendable {
        let executionID: String
        let roundID: String?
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

    init(capacity: Int, deliveryTimeout: Duration = .seconds(60)) {
        precondition((1...1024).contains(capacity) && deliveryTimeout > .zero)
        self.capacity = capacity
        self.deliveryTimeout = deliveryTimeout
    }

    // Settlement has its own lifetime. Diagnostic history may evict a terminal before its owner seals the round.
    private struct Round {
        let source: String
        let session: String
        let incarnation: String?
        var pending = 0
        var retired = false
        var cleanupFailed = false
        var deliveryFailure: ActionSchedulingError?
    }
    private var rounds: [String: Round] = [:]
    private var collectedRounds: [String] = []

    mutating func openRound(_ id: String, owner: ExecutionOwner) throws {
        guard rounds[id] == nil else { throw ActionSchedulingError.invalidSchedule }
        try checkRoundCapacity()
        rounds[id] = Round(source: owner.endpoint, session: owner.sessionID, incarnation: owner.incarnation)
    }

    private func checkRoundCapacity() throws {
        guard rounds.count - collectedRounds.count < 1024 else { throw ActionSchedulingError.resultCapacityExceeded }
    }

    mutating func retireRounds(where matches: (String, String, String, String?) -> Bool) {
        let selected = rounds.filter { matches($0.key, $0.value.source, $0.value.session, $0.value.incarnation) }
        for (id, round) in selected {
            rounds[id]?.retired = true
            if round.pending == 0 { rememberCollected(id) }
        }
    }

    private mutating func settledOne(in id: String) {
        rounds[id]?.pending -= 1
        if let round = rounds[id], round.retired && round.pending == 0 { rememberCollected(id) }
    }

    private mutating func rememberCollected(_ id: String) {
        guard rounds[id] != nil, !collectedRounds.contains(id) else { return }
        if collectedRounds.count == 256 { rounds[collectedRounds.removeFirst()] = nil }
        collectedRounds.append(id)
    }

    mutating func roundDelivered(_ id: String) throws -> Bool {
        guard let round = rounds[id] else { throw ActionSchedulingError.invalidSchedule }
        guard round.pending == 0 else { return false }
        rememberCollected(id)
        if round.cleanupFailed {
            var errors: [any Error] = [ActionSchedulingError.cleanupUnconfirmed]
            if let failure = round.deliveryFailure { errors.append(failure) }
            throw NativeCleanupFailure(errors: errors)
        }
        if let failure = round.deliveryFailure { throw failure }
        return true
    }

    func retainsExecution(_ id: String) -> Bool {
        entries[id] != nil || history.contains { $0.executionID == id }
            || rounds.values.contains {
                if case .resultDeliveryFailed(let executionID, _, _) = $0.deliveryFailure { return executionID == id }
                return false
            }
    }

    func checkCapacity(_ invocation: ScheduledAction) throws -> ActionInvocationSnapshot? {
        if let id = invocation.envelope.roundID {
            if let round = rounds[id] {
                guard round.source == invocation.envelope.source, round.session == invocation.envelope.sessionID,
                    round.incarnation == invocation.owner?.incarnation, !round.retired, !collectedRounds.contains(id)
                else { throw ActionSchedulingError.invalidSchedule }
            } else {
                try checkRoundCapacity()
            }
        }
        guard invocation.feedback != .none else { return nil }
        guard invocation.owner != nil else { throw ActionExecutionError.invalidInvocation }
        let snapshot = try ActionInvocationSnapshot(invocation.call)
        let retained = entries.values.reduce(0) { $0 + $1.snapshot.retainedBytes }
        guard retained + snapshot.retainedBytes <= 32 * 1024 * 1024, entries.count < capacity else {
            throw ActionSchedulingError.resultCapacityExceeded
        }
        return snapshot
    }

    mutating func reserve(_ invocation: ScheduledAction, snapshot: ActionInvocationSnapshot?) {
        if let round = invocation.envelope.roundID {
            rounds[
                round,
                default: Round(
                    source: invocation.envelope.source, session: invocation.envelope.sessionID,
                    incarnation: invocation.owner?.incarnation)
            ].pending += 1
        }
        guard let snapshot else { return }
        order &+= 1
        entries[invocation.executionID] = Entry(invocation: invocation, order: order, snapshot: snapshot)
    }

    mutating func started(_ invocation: ScheduledAction) {
        guard invocation.feedback == .terminal,
            invocation.envelope.callID != nil || invocation.prepared?.descriptor.controlCapabilities.isEmpty == false
        else { return }
        entries[invocation.executionID]?.startedAt = .now
    }

    mutating func complete(
        _ invocation: ScheduledAction, status: ExecutionResult.Status, effect: ExecutionResult.Effect,
        completion: ActionCompletion? = nil, failure: ExecutionResult.Failure? = nil
    ) {
        let round = invocation.envelope.roundID
        if let round, completion?.cleanupConfirmed == false { rounds[round]?.cleanupFailed = true }
        if invocation.feedback == .none {
            if let round { settledOne(in: round) }
            return
        }
        guard var entry = entries[invocation.executionID], let owner = invocation.owner else { return }
        if invocation.feedback == .failuresOnly && status == .succeeded {
            entries[invocation.executionID] = nil
            if let round { settledOne(in: round) }
            return
        }
        entry.result = ExecutionResult(
            executionID: invocation.executionID, owner: owner, path: invocation.call.actionPath,
            envelope: invocation.envelope,
            status: status, effect: effect, completion: completion, failure: failure,
            invocation: entry.snapshot)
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

    var hasPending: Bool { entries.values.contains { $0.startedAt != nil || $0.result != nil } }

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
        entry.attempts = min(entry.attempts + 1, 10)
        entry.nextAttempt = .now.advanced(by: .milliseconds(100 * entry.attempts))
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
                    executionID: $0.invocation.executionID, roundID: $0.invocation.envelope.roundID, result: $0.result,
                    state: $0.result == nil ? .reserved : .pending)
            }
    }

    private mutating func finish(_ id: String, state: DeliveryState) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        if let round = entry.invocation.envelope.roundID {
            if state == .closed || state == .expired, rounds[round]?.deliveryFailure == nil {
                rounds[round]?.deliveryFailure = .resultDeliveryFailed(
                    executionID: id, path: entry.invocation.call.actionPath.description, state: state.rawValue)
            }
            settledOne(in: round)
        }
        if history.count == 256 {
            history.removeFirst()
        }
        history.append(
            Record(
                executionID: id, roundID: entry.invocation.envelope.roundID, result: entry.result, state: state))
        while history.reduce(0, { $0 + ($1.result?.invocation?.retainedBytes ?? 0) }) > 32 * 1024 * 1024 {
            history.removeFirst()
        }
    }
}
