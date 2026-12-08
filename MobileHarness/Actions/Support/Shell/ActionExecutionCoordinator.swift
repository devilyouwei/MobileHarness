import Foundation
import FunctionContracts
import Synchronization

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

    private let batches = ExecutionBatches()

    public func scopeBoundary(
        _ boundary: ExecutionBoundary, lane: CallLane, owner: ExecutionOwner
    ) async throws -> ExecutionSettlement? {
        try admission.check()
        let scheduler = scheduler
        let id = boundary.batchID
        return try await batches.boundary(
            boundary, lane: lane, owner: owner,
            open: { try await scheduler.openBatch(id, owner: owner) },
            abandon: { await scheduler.cancel(scope: .batch(id), source: .endpoint(owner)) },
            settle: { try await self.settleBatch(id, owner: owner) })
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
        await batches.cancel { _ in true }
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
        let key = try batches.beginCall(batchID: invocation.envelope.batchID, lane: .action, owner: invocation.owner)
        defer { batches.endCall(key) }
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
            await batches.cancel { $0.id == id && $0.owner == owner }
        }
        await scheduler.cancel(scope: scope, source: source)
    }
    public func cancel(sessionID: String) async {
        await batches.cancel { $0.owner.sessionID == sessionID }
        await scheduler.cancel(sessionID: sessionID)
    }
    @discardableResult public func cancel(endpoint: String, incarnation: String, sessionID: String?) async -> Bool {
        await batches.cancel {
            $0.owner.endpoint == endpoint && $0.owner.incarnation == incarnation
                && (sessionID == nil || $0.owner.sessionID == sessionID)
        }
        return await scheduler.cancel(endpoint: endpoint, incarnation: incarnation, sessionID: sessionID)
    }
    public func execute(_ input: FunctionInvocation, owner: ExecutionOwner) async throws -> ActionCompletion {
        guard input.context.source == owner.endpoint, input.context.sessionID == owner.sessionID else {
            throw ActionExecutionError.invalidInvocation
        }
        let key = try batches.beginCall(batchID: input.batchID, lane: .tool, owner: owner)
        defer { batches.endCall(key) }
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
