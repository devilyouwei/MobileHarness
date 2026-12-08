import FunctionContracts
import Synchronization

/// Batch boundaries of one coordinator: opening, active-call counting, sealing and cancellation.
final class ExecutionBatches: Sendable {
    struct Key: Hashable {
        let id: String
        let lane: CallLane
        let owner: ExecutionOwner
    }

    private enum State {
        case opening(Task<Void, any Error>)
        case open(active: Int)
        case sealed(ExecutionSettlement)
        case settled(ExecutionSettlement)
        case cancelled
    }

    private let states = Mutex<[Key: State]>([:])

    /// Opens or seals a batch. Action batches open and settle through the supplied scheduler operations.
    func boundary(
        _ boundary: ExecutionBoundary, lane: CallLane, owner: ExecutionOwner,
        open: @escaping @Sendable () async throws -> Void,
        abandon: @escaping @Sendable () async -> Void,
        settle: @escaping @Sendable () async throws -> Void
    ) async throws -> ExecutionSettlement? {
        guard (1...ExecutionLimits.Scheduling.batchIDBytes).contains(boundary.batchID.utf8.count) else {
            throw ActionExecutionError.invalidInvocation
        }
        let key = Key(id: boundary.batchID, lane: lane, owner: owner)
        var opening: Task<Void, any Error>?
        let result = try states.withLock { states -> ExecutionSettlement? in
            switch (boundary.scope, states[key]) {
            case (.start, .opening(let task)):
                opening = task
                return nil
            case (.start, .open), (.start, .sealed), (.start, .settled):
                return nil
            case (.start, nil):
                if states.count >= ExecutionLimits.Scheduling.batchBoundaryRecords {
                    states = states.filter { _, state in
                        switch state {
                        case .settled, .cancelled: false
                        case .opening, .open, .sealed: true
                        }
                    }
                }
                guard states.count < ExecutionLimits.Scheduling.batchBoundaryRecords else {
                    throw ActionSchedulingError.inputCapacityExceeded
                }
                guard lane == .action else {
                    states[key] = .open(active: 0)
                    return nil
                }
                let task = Task {
                    do {
                        try await open()
                    } catch {
                        self.states.withLock { if !Task.isCancelled, case .opening = $0[key] { $0[key] = nil } }
                        throw error
                    }
                    let opened = self.states.withLock {
                        guard !Task.isCancelled, case .opening = $0[key] else { return false }
                        $0[key] = .open(active: 0)
                        return true
                    }
                    if !opened {
                        await abandon()
                        throw CancellationError()
                    }
                }
                states[key] = .opening(task)
                opening = task
                return nil
            case (.end, .open(active: 0)):
                let task = Task {
                    defer {
                        self.states.withLock {
                            if case .sealed(let settlement) = $0[key] { $0[key] = .settled(settlement) }
                        }
                    }
                    if lane == .action { try await settle() }
                }
                let settlement = ExecutionSettlement(task: task)
                states[key] = .sealed(settlement)
                return settlement
            case (.end, .sealed(let settlement)), (.end, .settled(let settlement)):
                return settlement
            default:
                throw ActionSchedulingError.invalidSchedule
            }
        }
        try await opening?.value
        return result
    }

    /// Counts a call inside an open batch so the batch cannot seal under it.
    func beginCall(batchID: String?, lane: CallLane, owner: ExecutionOwner?) throws -> Key? {
        guard let batchID else { return nil }
        guard let owner else { throw ActionExecutionError.invalidInvocation }
        let key = Key(id: batchID, lane: lane, owner: owner)
        try states.withLock {
            guard case .open(let active) = $0[key] else { throw ActionSchedulingError.invalidSchedule }
            $0[key] = .open(active: active + 1)
        }
        return key
    }

    func endCall(_ key: Key?) {
        guard let key else { return }
        states.withLock {
            if case .open(let active) = $0[key] { $0[key] = .open(active: active - 1) }
        }
    }

    /// Cancels matching openings and open batches, joining openings in flight.
    func cancel(where predicate: (Key) -> Bool) async {
        let openings = states.withLock { states in
            var openings: [Task<Void, any Error>] = []
            for key in states.keys.filter(predicate) {
                switch states[key] {
                case .opening(let task):
                    task.cancel()
                    openings.append(task)
                    states[key] = .cancelled
                case .open: states[key] = .cancelled
                default: break
                }
            }
            return openings
        }
        for task in openings { _ = await task.result }
    }
}
