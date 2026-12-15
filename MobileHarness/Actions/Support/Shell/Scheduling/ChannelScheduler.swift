import Foundation
import FunctionContracts
import Synchronization

/// Routes admitted Action phases through the Channel Tree: each source incarnation owns a root Channel and every
/// source shares the business Channels of the Node path. Same Channel runs serially, different Channels in parallel.
public actor ChannelScheduler {
    private enum CancellationSelection: Hashable {
        case scope(SchedulingKey)
        case session(String)
        case endpoint(String, incarnation: String, session: String?)
        case all

        func matches(_ key: SchedulingKey, session: String, incarnation: String?) -> Bool {
            switch self {
            case .scope(let selected): key == selected
            case .session(let selected): session == selected
            case .endpoint(let endpoint, let identity, let selected):
                key.source.name == endpoint && incarnation == identity && (selected == nil || session == selected)
            case .all: true
            }
        }
    }
    struct Execution {
        let phase: ScheduledPhase
        let task: Task<Void, Never>
    }
    public enum ObservationError: Error { case capacityExceeded }

    let executor: ActionsExecutionPort
    let admission: ActionsAdmission?
    private let validateScope: @Sendable (FunctionInvocation, ExecutionOwner?) async throws -> Void
    private struct RootRegistration {
        let id = UUID()
        var retiring = 0
    }
    private struct RootPool {
        var registrations: [ExecutionOwner: RootRegistration] = [:]
        var closed = false
    }
    private let roots = Mutex(RootPool())
    private let fixedHostSources: Set<String>
    private let maximumRootLeases: Int
    private let rootCapacity: Int
    private let businessCapacity: Int
    private var capacityWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private let maximumChannels: Int
    private let maximumTrackedScopes: Int
    let resources: ResourceCoordinator?
    public nonisolated var resourceCoordinator: ResourceCoordinator? { resources }

    var tree = ChannelTree()
    var scopes: [SchedulingKey: ScopeState] = [:]
    var executions: [UUID: Execution] = [:]
    /// Credential disposal of phases removed before they ran.
    var disposals: [UUID: Task<Void, Never>] = [:]
    private var phaseSequence: UInt64 = 0
    private var preparationCount = 0
    private var preparingRoots: [SourceIdentity: Int] = [:]
    private var admissionWork: [UUID: (ScheduledAction, Task<String, any Error>)] = [:]
    private var closingSelections: [CancellationSelection: Int] = [:]
    private(set) var isShutdown = false

    var executionLedger = ActionExecutionLedger()
    var diagnostics: ActionDiagnostics
    let onExecutionSnapshot: (@Sendable (ActionExecutionSnapshot) -> Void)?
    var executionObservers: [String: AsyncStream<ActionExecutionSnapshot>.Continuation] = [:]
    var resultLedger: ActionResultLedger
    var resultDelivery: ResultDelivery

    var controlRuntimes: [String: ActionControlRuntime] = [:]
    var closingControls: [String: Task<Void, Never>] = [:]
    var finishedControlOwners: [(executionID: String, owner: ExecutionOwner)] = []
    let deliverControl: @Sendable (ActionControlFeedback) async -> ActionResultDelivery

    public init(
        fixedHostSources: Set<String> = [], maximumRootLeases: Int = ExecutionLimits.defaultRootLeases,
        executor: ActionsExecutionPort,
        capacityPerChannel: Int? = nil,
        maximumTrackedScopes: Int = ExecutionLimits.defaultTrackedScopes,
        maximumChannels: Int = ExecutionLimits.defaultNamedChannels,
        diagnosticCapacity: Int = ExecutionLimits.defaultDiagnosticCapacity,
        resources: ResourceCoordinator? = nil, resultCapacity: Int = ExecutionLimits.defaultResultCapacity,
        resultDeliveryTimeout: Duration = ExecutionLimits.defaultResultDeliveryTimeout,
        admission: ActionsAdmission? = nil,
        validateScope: @escaping @Sendable (FunctionInvocation, ExecutionOwner?) async throws -> Void = { _, _ in },
        deliverResult: @escaping @Sendable (ExecutionResult) async -> ActionResultDelivery = { _ in .closed },
        onExecutionSnapshot: (@Sendable (ActionExecutionSnapshot) -> Void)? = nil,
        deliverStart: @escaping @Sendable (ExecutionStart) async -> ActionResultDelivery = { _ in .accepted },
        deliverControl: @escaping @Sendable (ActionControlFeedback) async -> ActionResultDelivery = { _ in .closed }
    ) {
        precondition((capacityPerChannel ?? 1) > 0 && maximumTrackedScopes > 0 && maximumChannels > 0)
        precondition(maximumRootLeases > 0)
        self.fixedHostSources = fixedHostSources
        self.maximumRootLeases = maximumRootLeases
        self.admission = admission
        self.validateScope = validateScope
        self.executor = executor
        self.resources = resources
        self.resultLedger = ActionResultLedger(capacity: resultCapacity, deliveryTimeout: resultDeliveryTimeout)
        self.resultDelivery = ResultDelivery(deliverStart: deliverStart, deliverResult: deliverResult)
        self.deliverControl = deliverControl
        self.onExecutionSnapshot = onExecutionSnapshot
        self.diagnostics = ActionDiagnostics(capacity: diagnosticCapacity)
        // An explicit uniform ceiling is useful for constrained hosts.
        self.rootCapacity = capacityPerChannel ?? ExecutionLimits.rootChannelCapacity
        self.businessCapacity = capacityPerChannel ?? ExecutionLimits.businessChannelCapacity
        self.maximumTrackedScopes = maximumTrackedScopes
        self.maximumChannels = maximumChannels
    }

    // MARK: Snapshots

    public func stateSnapshot() async throws -> ExecutionRuntimeFacts {
        try Task.checkCancellation()
        return ExecutionRuntimeFacts(
            path: "actions.scheduler",
            runtime: [
                "inputs": .count(scopes.count), "channels": .count(tree.liveBusinessChannels.count),
                "rootLeases": .count(roots.withLock { $0.registrations.count }),
                "capacityWaiters": .count(capacityWaiters.count),
                "preparing": .count(preparationCount), "trackedResults": .count(resultLedger.snapshot().count),
                "pendingBoundaryPhases": .count(scopes.values.reduce(0) { $0 + $1.boundaryPhases }),
                "expiredResults": .count(Int(clamping: resultLedger.expiredResults)),
                "closed": .flag(isShutdown),
            ])
    }
    public func diagnosticSnapshot() -> ActionDiagnostics.Snapshot { diagnostics.snapshot() }

    public nonisolated func acquireRootChannel(for owner: ExecutionOwner) throws -> UUID {
        try roots.withLock { pool in
            guard !pool.closed else { throw ActionSchedulingError.shutdown }
            guard
                [owner.endpoint, owner.incarnation, owner.sessionID].allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 })
            else { throw ActionExecutionError.invalidInvocation }
            if let registration = pool.registrations[owner] {
                guard registration.retiring == 0 else { throw ActionSchedulingError.rootChannelUnavailable }
                return registration.id
            }
            guard pool.registrations.count < maximumRootLeases else {
                throw ActionSchedulingError.rootChannelCapacityExceeded
            }
            let registration = RootRegistration()
            pool.registrations[owner] = registration
            return registration.id
        }
    }

    /// Release only the drained lease. Direct calls for the same owner have independent lifetimes.
    package nonisolated func releaseRootChannel(_ owner: ExecutionOwner, id: UUID) {
        roots.withLock { pool in
            guard let registration = pool.registrations[owner], registration.id == id,
                registration.retiring == 0
            else { return }
            pool.registrations[owner] = nil
        }
    }

    private func checkRoot(_ request: ScheduledAction) throws {
        if let owner = request.owner {
            guard
                roots.withLock({ pool in
                    guard let registration = pool.registrations[owner] else { return false }
                    return registration.retiring == 0 && registration.id == request.rootChannelID
                })
            else { throw ActionSchedulingError.rootChannelUnavailable }
        } else if !fixedHostSources.contains(request.envelope.source) {
            throw ActionSchedulingError.rootChannelUnavailable
        }
    }

    private func retireRoots(where matches: (ExecutionOwner) -> Bool) -> [ExecutionOwner] {
        roots.withLock { pool in
            let owners = pool.registrations.keys.filter(matches)
            for owner in owners { pool.registrations[owner]?.retiring += 1 }
            return owners
        }
    }

    private func finishRetirement(_ owners: [ExecutionOwner]) {
        roots.withLock { pool in
            for owner in owners {
                pool.registrations[owner]?.retiring -= 1
                if pool.registrations[owner]?.retiring == 0 { pool.registrations[owner] = nil }
            }
        }
    }

    // MARK: Admission

    /// Returns after admission, never after execution. All dormant phases count toward capacity.
    @discardableResult
    public func enqueue(invocation submitted: ScheduledAction) async throws -> String {
        try checkOpen()
        try checkRoot(submitted)
        guard !isClosing(SchedulingKey(submitted), session: submitted.envelope.sessionID, owner: submitted.owner)
        else {
            submitted.admissionTicket.revoke()
            throw CancellationError()
        }
        guard admissionWork.count < ExecutionLimits.Scheduling.concurrentAdmissions else {
            throw ActionSchedulingError.inputCapacityExceeded
        }
        let id = UUID()
        let task = Task { try await self.admit(submitted) }
        admissionWork[id] = (submitted, task)
        defer { admissionWork[id] = nil }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func isClosing(_ key: SchedulingKey, session: String, owner: ExecutionOwner?) -> Bool {
        closingSelections.keys.contains { $0.matches(key, session: session, incarnation: owner?.incarnation) }
    }

    private func checkOpen() throws {
        try Task.checkCancellation()
        guard !isShutdown else { throw ActionSchedulingError.shutdown }
        try admission?.check()
    }

    private func state(for request: ScheduledAction) throws -> ScopeState {
        try checkOpen()
        let key = SchedulingKey(request)
        guard !isClosing(key, session: request.envelope.sessionID, owner: request.owner) else {
            throw CancellationError()
        }
        if let state = scopes[key] {
            guard state.sessionID == request.envelope.sessionID else {
                throw ActionSchedulingError.inputSessionMismatch
            }
            if let error = state.failure { throw error }
            guard !state.finishing && !state.cancelling else { throw ActionSchedulingError.inputClosing }
            return state
        }
        guard scopes.count < maximumTrackedScopes else { throw ActionSchedulingError.inputCapacityExceeded }
        return ScopeState(
            sessionID: request.envelope.sessionID,
            source: SourceIdentity(request))
    }

    /// A retry of an admitted ticket is acknowledged; any other reuse of a live execution ID is rejected.
    private func acknowledged(_ request: ScheduledAction, key: SchedulingKey) throws -> Bool {
        let state = scopes[key]
        if try request.admissionTicket.isRetry(in: state?.lifetime) {
            guard state?.admissionTickets[request.executionID] === request.admissionTicket else {
                throw ActionExecutionError.invalidInvocation
            }
            _ = try self.state(for: request)
            return true
        }
        let id = request.executionID
        guard !scopes.values.contains(where: { $0.admissionTickets[id] != nil }),
            !executionLedger.contains(id), !resultLedger.retainsExecution(id),
            resultDelivery.attemptID != id, !finishedControlOwners.contains(where: { $0.executionID == id }),
            !diagnostics.contains(id)
        else {
            throw ActionExecutionError.invalidInvocation
        }
        return false
    }

    // Only Round.push has a serialized producer and an owner that cancels pending admissions.
    // Wait before taking any Channel reservation or prepared credential.
    private func waitForCapacityChange(until deadline: ContinuousClock.Instant) async throws {
        let id = UUID()
        let timeout = Task {
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            wakeAdmission(id)
        }
        defer { timeout.cancel() }
        await withTaskCancellationHandler {
            await withCheckedContinuation { capacityWaiters[id] = $0 }
        } onCancel: {
            Task { await self.wakeAdmission(id) }
        }
        try checkOpen()
    }

    private func wakeAdmission(_ id: UUID) {
        capacityWaiters.removeValue(forKey: id)?.resume()
    }

    private func capacityDidChange() {
        guard !capacityWaiters.isEmpty else { return }
        let waiting = capacityWaiters.values
        capacityWaiters.removeAll()
        for waiter in waiting { waiter.resume() }
    }

    private func admit(_ submitted: ScheduledAction) async throws -> String {
        try checkOpen()
        guard !submitted.executionID.isEmpty,
            submitted.executionID.utf8.count <= ExecutionLimits.Scheduling.executionIDBytes
        else {
            throw ActionExecutionError.invalidInvocation
        }
        try await validateScope(submitted.execution, submitted.owner)
        try Task.checkCancellation()
        try checkRoot(submitted)
        let key = SchedulingKey(submitted)
        if try acknowledged(submitted, key: key) { return submitted.executionID }
        if submitted.scope == .end {
            try close(submitted, key: key)
            return submitted.executionID
        }
        let nodePath = submitted.channel
        let root = SourceIdentity(submitted)
        let deadline = ContinuousClock.now.advanced(by: ExecutionLimits.Scheduling.channelWaitTimeout)
        while true {
            do {
                try tree.checkCapacity(for: nodePath, perChannel: businessCapacity, channels: maximumChannels)
                guard tree.pending(atRoot: root) + preparingRoots[root, default: 0] < rootCapacity else {
                    throw ActionSchedulingError.channelCapacityExceeded(submitted.envelope.source)
                }
                break
            } catch let error as ActionSchedulingError {
                guard case .channelCapacityExceeded(let name) = error, submitted.roundResults != nil,
                    ContinuousClock.now < deadline
                else { throw error }
                // A pair holds its destination through close. Never wait for our own future closing tag.
                if let state = scopes[key],
                    state.stack.count(where: { $0.route.path.last == .node(name) }) >= businessCapacity
                {
                    throw error
                }
                try await waitForCapacityChange(until: deadline)
                try checkRoot(submitted)
                if try acknowledged(submitted, key: key) { return submitted.executionID }
                if scopes[key] != nil { _ = try state(for: submitted) }
            }
        }
        preparingRoots[root, default: 0] += 1
        preparationCount += 1
        tree.beginPreparation(for: nodePath)
        defer {
            preparingRoots[root, default: 1] -= 1
            if preparingRoots[root] == 0 { preparingRoots[root] = nil }
            preparationCount -= 1
            tree.endPreparation(for: nodePath)
            capacityDidChange()
        }
        let ticket = try await ActionTagRuntime.$current.withValue(.init(boundary: submitted.scope)) {
            try await executor.prepare(submitted.execution, .action)
        }
        var closingTicket: PreparedAction?
        do {
            let definition = ticket.descriptor
            guard submitted.scope != .start || (definition.declaration?.tagForm ?? .single).acceptsPair else {
                throw ActionSchedulingError.invalidSchedule
            }
            if submitted.scope == .start {
                closingTicket = try await ActionTagRuntime.$current.withValue(.init(boundary: .end)) {
                    try await executor.prepare(submitted.execution, .action)
                }
            }
            var lease = submitted.lease
            let required = ticket.resources
            if !required.isEmpty {
                guard let resources else { throw ResourceError.unknownResource }
                if lease == nil, let owner = submitted.owner {
                    lease = await resources.lease(for: owner, resources: required)
                }
                try await resources.validateAdmission(resources: required, owner: submitted.owner, lease: lease)
            }
            let invocation = try submitted.preparing(ticket, lease: lease)
            let close = try closingTicket.map { try submitted.preparing($0, lease: lease) }
            // Recheck state after the resource actor hop, before reserving capacity.
            try checkOpen()
            try await validateScope(invocation.execution, invocation.owner)
            try Task.checkCancellation()
            try checkRoot(invocation)
            if try acknowledged(invocation, key: key) {
                await executor.discard(ticket)
                if let closingTicket { await executor.discard(closingTicket) }
                return invocation.executionID
            }
            let snapshot = try resultLedger.checkCapacity(invocation)
            let state = try state(for: invocation)
            try checkBuffer(for: state, opening: close != nil, rootCall: nodePath.isEmpty)
            guard state.acceptedCalls < ExecutionLimits.Scheduling.callsPerScope else {
                throw ActionSchedulingError.scopeActionLimitExceeded
            }
            try invocation.admissionTicket.admit(in: state.lifetime)
            resultLedger.reserve(invocation, snapshot: snapshot)
            scopes[key] = state
            accept(invocation, close: close, kind: definition.kind, resources: required, key: key, state: state)
            return invocation.executionID
        } catch {
            await executor.discard(ticket)
            if let closingTicket { await executor.discard(closingTicket) }
            throw error
        }
    }

    /// Registers an admitted call in its scope and submits it to its source root.
    private func accept(
        _ invocation: ScheduledAction, close: ScheduledAction?, kind: ActionFunction.Kind,
        resources: Set<ResourceID>, key: SchedulingKey, state: ScopeState
    ) {
        let enclosing = state.stack.last
        let route = PhaseRoute(
            scope: key, source: state.source, path: ChannelID.path(from: state.source, to: invocation.channel),
            kind: kind, resources: resources, tagAncestors: state.stack.map(\.executionID))
        let frame = close.map {
            PairFrame(executionID: invocation.executionID, parent: enclosing, route: route, close: $0)
        }
        if let frame {
            state.stack.append(frame)
            state.frames.append(frame)
            state.admittedPairs += 1
        }
        let phase = ScheduledPhase(
            id: UUID(), sequence: nextSequence(), invocation: invocation, boundary: invocation.scope, route: route,
            enclosing: enclosing, frame: frame)
        enclosing?.openBody += 1
        state.admissionTickets[invocation.executionID] = invocation.admissionTicket
        state.acceptedCalls += 1
        state.unsettled += 1
        if phase.isBoundaryPhase { state.boundaryPhases += 1 }
        tree.reserve(phase)
        executionLedger.admit(invocation, kind: kind)
        publishExecutions()
        diagnostics.record(invocation, kind: kind, phase: .admitted, effect: .notStarted)
        if enclosing?.isDoomed == true {
            tree.releaseReservations(of: phase)
            discard(phase, in: state)
        } else {
            tree.submit(phase)
        }
        schedule()
    }

    private func checkBuffer(for state: ScopeState, opening: Bool, rootCall: Bool) throws {
        // An opening takes its own phase plus the reserved close.
        let added = opening ? 2 : (rootCall ? 1 : 0)
        let used = scopes.values.reduce(0) { $0 + $1.bufferedPhases }
        guard used + added <= ExecutionLimits.Scheduling.bufferedBoundaryPhases else {
            throw ActionSchedulingError.inputCapacityExceeded
        }
        guard
            !opening
                || (state.admittedPairs < ExecutionLimits.Scheduling.pairedGroupsPerScope
                    && state.stack.count < ExecutionLimits.Scheduling.pairedGroupDepth)
        else {
            throw ActionSchedulingError.groupLimitExceeded
        }
    }

    /// Matches a close to the innermost open pair and releases the reserved close phase.
    private func close(_ request: ScheduledAction, key: SchedulingKey) throws {
        let state = try state(for: request)
        guard request.call.parameters.isEmpty, let frame = state.stack.last,
            frame.close.call.actionPath == request.call.actionPath, frame.close.channel == request.channel
        else { throw ActionSchedulingError.invalidSchedule }
        try request.admissionTicket.admit(in: state.lifetime)
        state.admissionTickets[request.executionID] = request.admissionTicket
        state.stack.removeLast()
        releaseClose(of: frame, in: state)
        schedule()
    }

    private func nextSequence() -> UInt64 {
        phaseSequence &+= 1
        return phaseSequence
    }

    // MARK: Scheduling

    /// Starts every phase the Channel Tree and lexical frames allow.
    func schedule() {
        for phase in tree.drain(readiness: readiness) { run(phase) }
        capacityDidChange()
    }

    private func readiness(of phase: ScheduledPhase) -> ChannelTree.Readiness {
        if let frame = phase.frame, phase.boundary == .end {
            return frame.opening.isFinal && frame.openBody == 0 ? .ready : .waiting
        }
        if admission?.isOpen == false { return .stalled }
        guard let enclosing = phase.enclosing else { return .ready }
        if case .succeeded = enclosing.opening { return .ready }
        return .waiting
    }

    /// The close enters the source root once: when the model closes the pair, the opening fails, or the scope unwinds.
    func releaseClose(of frame: PairFrame, in state: ScopeState) {
        guard !frame.closeReleased, !frame.opening.isDiscarded else { return }
        frame.closeReleased = true
        state.boundaryPhases += 1
        tree.submit(
            ScheduledPhase(
                id: frame.closeID, sequence: nextSequence(), invocation: frame.close, boundary: .end,
                route: frame.route, enclosing: frame.parent, frame: frame))
    }

    /// After a failing scope has joined its running phases, releases every remaining close deepest first;
    /// frame readiness then orders the cleanup. Until then the closes stay out of the shared Channels.
    func unwind(_ state: ScopeState, key: SchedulingKey) {
        guard !executions.values.contains(where: { $0.phase.route.scope == key }) else { return }
        let pending = state.frames.enumerated().filter { !$0.element.closeReleased && !$0.element.opening.isDiscarded }
        for (_, frame) in pending.sorted(by: { ($0.element.depth, $1.offset) > ($1.element.depth, $0.offset) }) {
            releaseClose(of: frame, in: state)
        }
    }

    /// Removes queued phases inside failed or discarded openings.
    func discardDoomedPhases(in state: ScopeState, key: SchedulingKey) {
        let doomed = tree.remove {
            $0.route.scope == key && $0.boundary != .end && $0.enclosing?.isDoomed == true
        }
        for phase in doomed { discard(phase, in: state) }
    }

    // MARK: Finish and cancellation

    /// Seals the scope and joins all accepted work. Only one finish waiter is admitted.
    public func finish(scope: ExecutionScope, source: ExecutionSource) async throws {
        let key = SchedulingKey(source: source, scope: scope)
        guard let state = scopes[key] else {
            try Task.checkCancellation()
            return
        }
        guard !state.finishing else { throw ActionSchedulingError.duplicateFinish }
        state.finishing = true
        if !state.stack.isEmpty {
            state.failure = state.failure ?? ActionSchedulingError.invalidSchedule
            cancelPhases(of: key)
        }
        schedule()
        finalizeIfReady(key)
        let outcome = await withTaskCancellationHandler {
            await state.completion.value
        } onCancel: {
            Task { await self.cancel(scope: scope, source: source) }
        }
        try outcome.get()
        try Task.checkCancellation()
    }

    public func cancel(scope: ExecutionScope, source: ExecutionSource) async {
        await cancelSelected(.scope(SchedulingKey(source: source, scope: scope)))
        if case .batch(let id) = scope {
            resultLedger.retireBatches { key in key.id == id && key.source == source }
            notifyBatchWaiters()
        }
    }

    public func cancel(sessionID: String) async {
        let retired = retireRoots { $0.sessionID == sessionID }
        defer { finishRetirement(retired) }
        await cancelSelected(.session(sessionID))
        resultLedger.close(sessionID: sessionID)
        resultLedger.retireBatches { key in key.sessionID == sessionID }
        notifyBatchWaiters()
    }

    func suspend() async {
        await cancelSelected(.all)
        resultLedger.retireBatches { _ in true }
        notifyBatchWaiters()
        // Pending retry evidence remains bounded and may be delivered after resume.
        await joinDeliveryAttempt()
    }

    public func shutdown() async {
        roots.withLock {
            $0.closed = true
            $0.registrations.removeAll()
        }
        isShutdown = true
        await cancelSelected(.all)
        for disposal in Array(disposals.values) { await disposal.value }
        await shutdownResultDelivery()
        for observer in executionObservers.values { observer.finish() }
        executionObservers.removeAll()
    }

    @discardableResult public func cancel(endpoint: String, incarnation: String, sessionID: String? = nil)
        async -> Bool
    {
        let retired = retireRoots {
            $0.endpoint == endpoint && $0.incarnation == incarnation && (sessionID == nil || $0.sessionID == sessionID)
        }
        defer { finishRetirement(retired) }
        let confirmed = await cancelSelected(
            .endpoint(endpoint, incarnation: incarnation, session: sessionID),
            retainBoundary: sessionID != nil)
        if sessionID == nil {
            resultLedger.retireBatches { key in
                if case .endpoint(let owner) = key.source {
                    return owner.endpoint == endpoint && owner.incarnation == incarnation
                }
                return false
            }
            notifyBatchWaiters()
        }
        return confirmed
    }

    @discardableResult
    private func cancelSelected(_ selection: CancellationSelection, retainBoundary: Bool = false) async -> Bool {
        let selected = scopes.filter {
            selection.matches($0.key, session: $0.value.sessionID, incarnation: $0.value.source.incarnation)
        }
        let preparations = admissionWork.values.filter { request, _ in
            selection.matches(
                SchedulingKey(request), session: request.envelope.sessionID, incarnation: request.owner?.incarnation)
        }
        guard !selected.isEmpty || !preparations.isEmpty else { return true }
        closingSelections[selection, default: 0] += 1
        defer {
            let remaining = closingSelections[selection, default: 1] - 1
            closingSelections[selection] = remaining > 0 ? remaining : nil
        }
        for (request, task) in preparations {
            request.admissionTicket.revoke()
            task.cancel()
        }
        for key in selected.keys { beginCancellation(key, retainBoundary: retainBoundary) }
        schedule()
        for (_, task) in preparations { _ = await task.result }
        for state in selected.values { _ = await state.completion.value }
        return selected.values.allSatisfy { $0.cleanupErrors.isEmpty }
    }

    public func cancel(resources revoked: Set<ResourceID>) async {
        let affected = { (route: PhaseRoute) in !route.resources.isDisjoint(with: revoked) }
        var keys = Set(tree.queuedPhases.map(\.route).filter(affected).map(\.scope))
        keys.formUnion(executions.values.map(\.phase.route).filter(affected).map(\.scope))
        keys.formUnion(scopes.filter { $0.value.frames.contains { affected($0.route) } }.keys)
        let selected = scopes.filter { keys.contains($0.key) }
        for key in selected.keys { beginCancellation(key) }
        schedule()
        for state in selected.values { _ = await state.completion.value }
    }

    private func beginCancellation(_ key: SchedulingKey, retainBoundary: Bool = false) {
        guard let state = scopes[key] else { return }
        state.retainCancelledBoundary = retainBoundary
        state.cancelling = true
        state.failure = state.failure ?? CancellationError()
        cancelPhases(of: key)
        finalizeIfReady(key)
    }

    /// Discards queued work, cancels running work and releases the closes of every live pair.
    private func cancelPhases(of key: SchedulingKey) {
        guard let state = scopes[key] else { return }
        state.stack.removeAll()
        let removed = tree.remove { $0.route.scope == key }
        for phase in removed where phase.boundary == .end {
            phase.frame?.closeReleased = false
            state.boundaryPhases -= 1
        }
        for phase in removed where phase.boundary != .end { discard(phase, in: state) }
        for execution in executions.values
        where execution.phase.route.scope == key && execution.phase.boundary != .end {
            let id = execution.phase.executionID
            executionTransition(id, to: .cancelling)
            if let runtime = controlRuntimes[id], closingControls[id] == nil {
                closingControls[id] = Task { await runtime.close() }
            }
            execution.task.cancel()
        }
        unwind(state, key: key)
        startResultDelivery()
    }

    func finalizeIfReady(_ key: SchedulingKey) {
        guard let state = scopes[key], state.unsettled == 0, state.boundaryPhases == 0,
            state.finishing || state.cancelling || state.failure != nil
        else { return }
        if !state.settled {
            state.settled = true
            if state.cleanupErrors.isEmpty {
                state.signal.yield(state.failure.map { .failure($0) } ?? .success(.completed))
            } else {
                let primary = state.failure.map { [$0] } ?? []
                state.signal.yield(.failure(NativeCleanupFailure(errors: primary + state.cleanupErrors)))
            }
            state.signal.finish()
        }
        if state.finishing || (state.cancelling && !state.retainCancelledBoundary) { scopes.removeValue(forKey: key) }
    }
}
