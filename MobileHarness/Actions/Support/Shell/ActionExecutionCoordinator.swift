import Foundation
import FunctionContracts
import Synchronization

/// Closing admission does not assert native completion; cleanup is joined by the engine lifecycle.
public final class ActionsAdmission: Sendable {
    private let available = Mutex(false)
    public init() {}
    public var isOpen: Bool { available.withLock { $0 } }
    func setOpen(_ value: Bool) { available.withLock { $0 = value } }
    public func check() throws { guard isOpen else { throw ActionSchedulingError.unavailable } }
}

/// Actions-owned execution engine: Channel scheduling, direct Tool calls, resource arbitration and result feedback.
/// ActionsContainer owns this engine and its delivery callbacks.
public final class ActionExecutionCoordinator: ActionExecutionHost {
    private final class Binding: Sendable {
        private let value = Mutex<ActionExecutionFeedback?>(nil)
        func bind(_ binding: ActionExecutionFeedback) throws {
            try value.withLock {
                guard $0 == nil else { throw ActionSchedulingError.feedbackAlreadyBound }
                $0 = binding
            }
        }
        func validate(_ input: FunctionInvocation, _ owner: ExecutionOwner?) async throws {
            try await value.withLock { $0 }?.validate(input, owner)
        }
        func deliver(_ result: ExecutionResult) async -> ActionResultDelivery {
            guard let binding = value.withLock({ $0 }) else { return .closed }
            return await binding.deliver(result)
        }
        func deliverControl(_ feedback: ActionControlFeedback) async -> ActionResultDelivery {
            guard let binding = value.withLock({ $0 }) else { return .closed }
            return await binding.deliverControl(feedback)
        }
        func deliverStart(_ started: ExecutionStart) async -> ActionResultDelivery {
            guard let binding = value.withLock({ $0 }) else { return .closed }
            return await binding.deliverStart(started)
        }
    }
    /// Captures optional caller state before enqueue and returns work to run once after admission succeeds.
    public typealias AdmissionObserver = @Sendable (ScheduledAction) -> (@Sendable () -> Void)?

    public let admission: ActionsAdmission
    public let scheduler: ChannelScheduler
    public let direct: DirectExecutionDispatcher
    public let resources: ResourceCoordinator
    private let binding: Binding
    private let observeAdmission: AdmissionObserver?

    private struct BatchKey: Hashable {
        let id: String
        let lane: CallLane
        let owner: ExecutionOwner
    }

    private enum BatchState {
        case opening(Task<Void, any Error>)
        case open(active: Int)
        case sealed(ExecutionSettlement)
        case settled(ExecutionSettlement)
        case cancelled
    }

    private let batches = Mutex<[BatchKey: BatchState]>([:])

    public func scopeBoundary(
        _ boundary: ExecutionBoundary, lane: CallLane, owner: ExecutionOwner
    ) async throws -> ExecutionSettlement? {
        try admission.check()
        guard (1...ExecutionLimits.Scheduling.batchIDBytes).contains(boundary.batchID.utf8.count) else {
            throw ActionExecutionError.invalidInvocation
        }
        let key = BatchKey(id: boundary.batchID, lane: lane, owner: owner)
        var opening: Task<Void, any Error>?
        let result = try batches.withLock { states -> ExecutionSettlement? in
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
                if lane == .action {
                    let task = Task {
                        do {
                            try await scheduler.openBatch(key.id, owner: owner)
                        } catch {
                            batches.withLock { if !Task.isCancelled, case .opening = $0[key] { $0[key] = nil } }
                            throw error
                        }
                        let opened = batches.withLock {
                            guard !Task.isCancelled, case .opening = $0[key] else { return false }
                            $0[key] = .open(active: 0)
                            return true
                        }
                        if !opened {
                            await scheduler.cancel(scope: .batch(key.id), source: .endpoint(owner))
                            throw CancellationError()
                        }
                    }
                    states[key] = .opening(task)
                    opening = task
                } else {
                    states[key] = .open(active: 0)
                }
                return nil
            case (.end, .open(active: 0)):
                let task = Task {
                    defer {
                        batches.withLock {
                            if case .sealed(let settlement) = $0[key] { $0[key] = .settled(settlement) }
                        }
                    }
                    if lane == .action {
                        try await self.settleBatch(key.id, owner: owner)
                    }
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

    private func beginCall(batchID: String?, lane: CallLane, owner: ExecutionOwner?) throws -> BatchKey? {
        guard let batchID else { return nil }
        guard let owner else { throw ActionExecutionError.invalidInvocation }
        let key = BatchKey(id: batchID, lane: lane, owner: owner)
        try batches.withLock {
            guard case .open(let active) = $0[key] else { throw ActionSchedulingError.invalidSchedule }
            $0[key] = .open(active: active + 1)
        }
        return key
    }

    private func endCall(_ key: BatchKey?) {
        guard let key else { return }
        batches.withLock {
            if case .open(let active) = $0[key] { $0[key] = .open(active: active - 1) }
        }
    }

    private func cancelBatches(where predicate: (BatchKey) -> Bool) async {
        let openings = batches.withLock { states in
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

    public init(
        executor: ActionsExecutionPort, resources definitions: [ResourceDefinition],
        resultDeliveryTimeout: Duration = ExecutionLimits.defaultResultDeliveryTimeout,
        onExecutionSnapshot: (@Sendable (ActionExecutionSnapshot) -> Void)? = nil,
        observeAdmission: AdmissionObserver? = nil
    ) throws {
        let admission = ActionsAdmission()
        let binding = Binding()
        let resources = try ResourceCoordinator(definitions: definitions, admission: admission)
        self.admission = admission
        self.binding = binding
        self.observeAdmission = observeAdmission
        self.resources = resources
        scheduler = ChannelScheduler(
            executor: executor, resources: resources, resultDeliveryTimeout: resultDeliveryTimeout,
            admission: admission, validateScope: { try await binding.validate($0, $1) },
            deliverResult: { await binding.deliver($0) }, onExecutionSnapshot: onExecutionSnapshot,
            deliverStart: { await binding.deliverStart($0) }, deliverControl: { await binding.deliverControl($0) })
        direct = DirectExecutionDispatcher(
            executor: executor, resources: resources, admission: admission,
            validateScope: { try await binding.validate($0, $1) })
    }

    public func open() { admission.setOpen(true) }
    public func closeAdmission() { admission.setOpen(false) }

    /// Cancels and joins ordinary work and releases leases; the engine can reopen afterwards.
    public func suspend() async throws {
        await cancelBatches { _ in true }
        async let scheduled: Void = scheduler.suspend()
        async let directWork: Void = direct.suspend()
        var failure: (any Error)?
        do { try await resources.closeLifecycle(permanently: false) } catch { failure = error }
        _ = await (scheduled, directWork)
        if let failure { throw failure }
    }

    public func shutdown() async throws {
        admission.setOpen(false)
        var errors: [any Error] = []
        do { try await suspend() } catch { errors.append(error) }
        await scheduler.shutdown()
        await direct.shutdown()
        do { try await resources.closeLifecycle(permanently: true) } catch { errors.append(error) }
        if !errors.isEmpty { throw NativeCleanupFailure(errors: errors) }
    }

    public func bindFeedback(_ feedback: ActionExecutionFeedback) throws { try binding.bind(feedback) }

    public func control(_ control: ActionControl, owner: ExecutionOwner) async throws -> ActionControlReceipt? {
        try admission.check()
        guard UUID(uuidString: control.executionID) != nil, control.controlSequence > 0 else {
            throw ActionExecutionError.invalidInvocation
        }
        return await scheduler.control(control, owner: owner)
    }
    public func enqueue(invocation: ScheduledAction) async throws -> String {
        let key = try beginCall(batchID: invocation.envelope.batchID, lane: .action, owner: invocation.owner)
        defer { endCall(key) }
        let didAdmit = observeAdmission?(invocation)
        let id = try await scheduler.enqueue(invocation: invocation)
        if invocation.admissionTicket.claimAdmissionObservation() { didAdmit?() }
        return id
    }
    public func finish(scope: ExecutionScope, source: ExecutionSource) async throws {
        try await scheduler.finish(scope: scope, source: source)
    }
    public func cancel(scope: ExecutionScope, source: ExecutionSource) async {
        if case .batch(let id) = scope, case .endpoint(let owner) = source {
            await cancelBatches { $0.id == id && $0.owner == owner }
        }
        await scheduler.cancel(scope: scope, source: source)
    }
    public func cancel(sessionID: String) async {
        await cancelBatches { $0.owner.sessionID == sessionID }
        await scheduler.cancel(sessionID: sessionID)
    }
    @discardableResult public func cancel(endpoint: String, incarnation: String, sessionID: String?) async -> Bool {
        await cancelBatches {
            $0.owner.endpoint == endpoint && $0.owner.incarnation == incarnation
                && (sessionID == nil || $0.owner.sessionID == sessionID)
        }
        return await scheduler.cancel(endpoint: endpoint, incarnation: incarnation, sessionID: sessionID)
    }
    public func execute(_ input: FunctionInvocation, owner: ExecutionOwner) async throws -> ActionCompletion {
        guard input.context.source == owner.endpoint, input.context.sessionID == owner.sessionID else {
            throw ActionExecutionError.invalidInvocation
        }
        let key = try beginCall(batchID: input.batchID, lane: .tool, owner: owner)
        defer { endCall(key) }
        return try await direct.execute(input, owner: owner)
    }
    public func finishBatchDelivery(_ batchID: String, owner: ExecutionOwner) async throws {
        try await scheduler.finishBatchDelivery(batchID, owner: owner)
    }
    public func executionSnapshot() async -> ActionExecutionSnapshot { await scheduler.executionSnapshot() }

    public func lease(for owner: ExecutionOwner, resources requested: Set<ResourceID>) async -> ResourceLease? {
        await resources.lease(for: owner, resources: requested)
    }
    public func acquireLease(resources requested: Set<ResourceID>, owner: ExecutionOwner, duration: Duration)
        async throws -> ResourceLease
    {
        try await resources.acquire(resources: requested, owner: owner, duration: duration, cancelling: scheduler)
    }
    public func renewLease(_ lease: ResourceLease, owner: ExecutionOwner, duration: Duration) async throws
        -> ResourceLease
    {
        try await resources.renew(lease, owner: owner, duration: duration)
    }
    public func releaseLease(_ lease: ResourceLease, owner: ExecutionOwner) async throws {
        try await resources.release(lease, owner: owner)
    }
    public func closeResources(endpoint: String, incarnation: String) async throws {
        try await resources.close(endpoint: endpoint, incarnation: incarnation)
    }
    public func closeResources(sessionID: String) async throws { try await resources.close(sessionID: sessionID) }
}

// The Shell wires resource revocation to scheduled cancellation at its composition boundary.
extension ResourceCoordinator {
    public func acquire(
        resources: Set<ResourceID>, owner: ExecutionOwner, duration: Duration,
        cancelling scheduler: ChannelScheduler
    ) async throws -> ResourceLease {
        try await acquire(resources: resources, owner: owner, duration: duration) { resources in
            await scheduler.cancel(resources: resources)
        }
    }
}
