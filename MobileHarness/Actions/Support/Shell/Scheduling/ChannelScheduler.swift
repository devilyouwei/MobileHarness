import Foundation
import FunctionContracts

/// Per-source roots route eligible phases through shared Node-path Channels.
public actor ChannelScheduler {
    private struct SchedulingKey: Hashable {
        let source: ExecutionSource
        let scope: ExecutionScope

        init(source: ExecutionSource, scope: ExecutionScope) {
            self.source = source
            self.scope = scope
        }

        init(_ envelope: ExecutionEnvelope, owner: ExecutionOwner?) {
            self.init(source: .init(source: envelope.source, owner: owner), scope: envelope.schedulingScope)
        }
    }
    private enum CancellationScope: Hashable {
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
    enum Outcome: Sendable {
        case success(ActionCompletion)
        case failure(any Error)
        var failed: Bool {
            switch self {
            case .failure: true
            case .success(.report(let report)): report.status != .succeeded
            case .success: false
            }
        }
        var report: ActionReport {
            switch self {
            case .failure(let error): .failureReport(for: error)
            case .success(.report(let report)): report
            case .success: .empty
            }
        }
        func get() throws { if case .failure(let error) = self { throw error } }
    }
    private struct Job: Sendable {
        var id: String { invocation.executionID }
        let nodeID: UUID
        let route: [String]
        var lane: String { invocation.channel.isEmpty ? route[0] : invocation.channel }
        let boundary: CallScope?
        let ancestors: [String]
        let markerCost: Int
        let kind: ActionFunction.Kind
        let resources: Set<ResourceID>
        let invocation: ScheduledAction
        var scopeKey: SchedulingKey {
            SchedulingKey(invocation.envelope, owner: invocation.owner)
        }
    }
    private struct Running {
        let job: Job
        let task: Task<Void, Never>
    }
    private struct Channel {
        var queued: [Job] = []
        var running: Running?
        var forwarded: Set<UUID> = []
        var isIdle: Bool { queued.isEmpty && running == nil && forwarded.isEmpty }
    }
    private struct SourceKey: Hashable {
        let source: String
        let incarnation: String?
    }
    /// Eligibility and lexical dependencies before a phase enters its source root.
    private final class SourceOrder {
        let rootChannel = "#" + UUID().uuidString
        var queue: [Job] = []
        var unfinished: [UUID: Job] = [:]
        var dependencies: [UUID: Set<UUID>] = [:]
    }
    private struct Group {
        let close: Job
        var opened = false
        var openingFailure: Outcome?
    }
    /// Reference state is owned exclusively by this actor; it never crosses an executor boundary.
    private final class ScopeState {
        let lifetime = UUID()
        let sessionID: String
        let completion: Task<Outcome, Never>
        let signal: AsyncStream<Outcome>.Continuation
        let sourceKey: SourceKey
        var stack: [Job] = []
        var groups: [String: Group] = [:]
        var failedGroups: Set<String> = []
        var admittedGroups = 0
        var pendingMainAndGroupPhases = 0
        var acceptedActions = 0
        var pending = 0
        var failure: (any Error)?
        var cleanupErrors: [any Error] = []
        var finishing = false
        var cancelling = false
        var retainCancelledBoundary = false
        var admissionTickets: [String: ActionAdmissionTicket] = [:]
        // Failed scopes remain fenced until their producer finishes or explicit cancellation joins them.
        var settled = false

        init(sessionID: String, sourceKey: SourceKey) {
            self.sourceKey = sourceKey
            self.sessionID = sessionID
            let pair = AsyncStream<Outcome>.makeStream(bufferingPolicy: .bufferingOldest(1))
            signal = pair.continuation
            completion = Task {
                for await outcome in pair.stream { return outcome }
                return .failure(CancellationError())
            }
        }
        deinit { signal.finish() }
    }
    private let admission: ActionsAdmission?
    private let validateScope: @Sendable (FunctionInvocation, ExecutionOwner?) async throws -> Void
    private var preparingChannels: [String: Int] = [:]
    private var preparationCount = 0
    private var admissionWork: [UUID: (ScheduledAction, Task<String, any Error>)] = [:]
    private let executor: ActionsExecutionPort
    private let capacityPerChannel: Int
    private let maximumChannels: Int
    private let maximumTrackedScopes: Int
    private var scopes: [SchedulingKey: ScopeState] = [:]
    private var closingScopes: [CancellationScope: Int] = [:]
    private var channelCounts: [String: Int] = [:]
    private(set) var isShutdown = false
    private var sources: [SourceKey: SourceOrder] = [:]
    private var lanes: [String: Channel] = [:]
    private var activeBusinessChannels: Set<String> {
        Set(channelCounts.keys.flatMap(Self.businessRoute)).union(lanes.keys.filter { !$0.hasPrefix("#") })
    }
    private var discards: [String: Task<Void, Never>] = [:]
    private var executionLedger = ActionExecutionLedger()
    private let onExecutionSnapshot: (@Sendable (ActionExecutionSnapshot) -> Void)?
    private var executionObservers: [String: AsyncStream<ActionExecutionSnapshot>.Continuation] = [:]
    public enum ObservationError: Error { case capacityExceeded }

    /// Full snapshots coalesce safely: a slow observer never blocks execution or needs delta replay.
    public func observeExecutions() throws -> AsyncStream<ActionExecutionSnapshot> {
        guard executionObservers.count < ExecutionLimits.Observation.executionObservers else {
            throw ObservationError.capacityExceeded
        }
        let id = UUID().uuidString
        let pair = AsyncStream<ActionExecutionSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        pair.continuation.yield(executionLedger.snapshot())
        if isShutdown {
            pair.continuation.finish()
        } else {
            executionObservers[id] = pair.continuation
            pair.continuation.onTermination = { [weak self] _ in
                Task { await self?.removeExecutionObserver(id) }
            }
        }
        return pair.stream
    }
    public func executionSnapshot() -> ActionExecutionSnapshot { executionLedger.snapshot() }
    private func removeExecutionObserver(_ id: String) { executionObservers.removeValue(forKey: id) }
    private func publishExecutions() {
        guard onExecutionSnapshot != nil || !executionObservers.isEmpty else { return }
        let snapshot = executionLedger.snapshot()
        onExecutionSnapshot?(snapshot)
        for observer in executionObservers.values { observer.yield(snapshot) }
    }
    private func executionTransition(
        _ id: String, to phase: ActionExecutionRecord.Phase,
        completion: ActionCompletion? = nil, failure: ActionExecutionRecord.Failure? = nil,
        failureDescription: String? = nil
    ) {
        if executionLedger.transition(
            id, to: phase, completion: completion, failure: failure, failureDescription: failureDescription)
        {
            publishExecutions()
        }
    }

    private var diagnostics: ActionDiagnostics
    private let resources: ResourceCoordinator?
    var resultLedger: ActionResultLedger
    var resultDelivery: ResultDelivery
    private var controlRuntimes: [String: ActionControlRuntime] = [:]
    private var closingControls: [String: Task<Void, Never>] = [:]
    private var finishedControlOwners: [(executionID: String, owner: ExecutionOwner)] = []
    private let deliverControl: @Sendable (ActionControlFeedback) async -> ActionResultDelivery

    public nonisolated var resourceCoordinator: ResourceCoordinator? { resources }

    public func stateSnapshot() async throws -> ExecutionRuntimeFacts {
        try Task.checkCancellation()
        return ExecutionRuntimeFacts(
            path: "actions.scheduler",
            runtime: [
                "inputs": .count(scopes.count), "channels": .count(activeBusinessChannels.count),
                "preparing": .count(preparationCount), "trackedResults": .count(resultLedger.snapshot().count),
                "pendingMainAndGroupPhases": .count(scopes.values.reduce(0) { $0 + $1.pendingMainAndGroupPhases }),
                "expiredResults": .count(Int(clamping: resultLedger.expiredResults)),
                "closed": .flag(isShutdown),
            ])
    }
    public func diagnosticSnapshot() -> ActionDiagnostics.Snapshot { diagnostics.snapshot() }

    public init(
        executor: ActionsExecutionPort, capacityPerChannel: Int = ExecutionLimits.defaultPendingCallsPerChannel,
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
        precondition(capacityPerChannel > 0 && maximumTrackedScopes > 0 && maximumChannels > 0)
        self.admission = admission
        self.validateScope = validateScope
        self.executor = executor
        self.resources = resources
        self.resultLedger = ActionResultLedger(capacity: resultCapacity, deliveryTimeout: resultDeliveryTimeout)
        self.resultDelivery = ResultDelivery(deliverStart: deliverStart, deliverResult: deliverResult)
        self.deliverControl = deliverControl
        self.onExecutionSnapshot = onExecutionSnapshot
        self.diagnostics = ActionDiagnostics(capacity: diagnosticCapacity)
        self.capacityPerChannel = capacityPerChannel
        self.maximumTrackedScopes = maximumTrackedScopes
        self.maximumChannels = maximumChannels
    }
    private func state(for envelope: ExecutionEnvelope, owner: ExecutionOwner? = nil) throws -> ScopeState {
        try Task.checkCancellation()
        guard !isShutdown else { throw ActionSchedulingError.shutdown }
        try admission?.check()
        let key = SchedulingKey(envelope, owner: owner)
        guard
            !closingScopes.keys.contains(where: {
                $0.matches(key, session: envelope.sessionID, incarnation: owner?.incarnation)
            })
        else { throw CancellationError() }
        if let state = scopes[key] {
            guard state.sessionID == envelope.sessionID else { throw ActionSchedulingError.inputSessionMismatch }
            if let error = state.failure { throw error }
            guard !state.finishing && !state.cancelling else { throw ActionSchedulingError.inputClosing }
            return state
        }
        guard scopes.count < maximumTrackedScopes else { throw ActionSchedulingError.inputCapacityExceeded }
        return ScopeState(
            sessionID: envelope.sessionID,
            sourceKey: SourceKey(source: envelope.source, incarnation: owner?.incarnation))
    }
    /// Returns after admission, never after execution. All dormant jobs count toward capacity.
    @discardableResult
    public func enqueue(invocation submitted: ScheduledAction) async throws -> String {
        try admission?.check()
        let key = SchedulingKey(submitted.envelope, owner: submitted.owner)
        guard
            !closingScopes.keys.contains(where: {
                $0.matches(key, session: submitted.envelope.sessionID, incarnation: submitted.owner?.incarnation)
            })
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
    private func acknowledged(_ request: ScheduledAction, key: SchedulingKey) throws -> Bool {
        let state = scopes[key]
        if try request.admissionTicket.isRetry(in: state?.lifetime) {
            guard state?.admissionTickets[request.executionID] === request.admissionTicket else {
                throw ActionExecutionError.invalidInvocation
            }
            _ = try self.state(for: request.envelope, owner: request.owner)
            return true
        }
        let id = request.executionID
        guard !scopes.values.contains(where: { $0.admissionTickets[id] != nil }),
            !executionLedger.contains(id), !resultLedger.retainsExecution(id),
            resultDelivery.deliveryAttemptID != id, !finishedControlOwners.contains(where: { $0.executionID == id }),
            !diagnostics.contains(id)
        else {
            throw ActionExecutionError.invalidInvocation
        }
        return false
    }

    private func admit(_ submitted: ScheduledAction) async throws -> String {
        try Task.checkCancellation()
        guard !isShutdown else { throw ActionSchedulingError.shutdown }
        try admission?.check()
        guard !submitted.executionID.isEmpty,
            submitted.executionID.utf8.count <= ExecutionLimits.Scheduling.executionIDBytes
        else {
            throw ActionExecutionError.invalidInvocation
        }
        try await validateScope(submitted.execution, submitted.owner)
        try Task.checkCancellation()
        let key = SchedulingKey(submitted.envelope, owner: submitted.owner)
        if try acknowledged(submitted, key: key) { return submitted.executionID }
        if submitted.scope == .end {
            try close(submitted, key: key)
            return submitted.executionID
        }
        let prefixes = Self.businessRoute(submitted.channel)
        let liveNames = activeBusinessChannels.union(preparingChannels.keys)
        guard liveNames.union(prefixes).count <= maximumChannels else {
            throw ActionSchedulingError.channelCountExceeded
        }
        // Prefer the destination diagnostic when more than one prefix is saturated.
        for name in prefixes.reversed() {
            guard channelCounts[name, default: 0] + preparingChannels[name, default: 0] < capacityPerChannel else {
                throw ActionSchedulingError.channelCapacityExceeded(name)
            }
        }
        preparationCount += 1
        for name in prefixes { preparingChannels[name, default: 0] += 1 }
        defer {
            preparationCount -= 1
            for name in prefixes {
                preparingChannels[name, default: 0] -= 1
                if preparingChannels[name] == 0 { preparingChannels[name] = nil }
            }
        }
        let ticket = try await ActionTagRuntime.$current.withValue(.init(boundary: submitted.scope)) {
            try await executor.prepare(submitted.execution, .action)
        }
        var closingTicket: PreparedAction?
        do {
            let declaration = ticket.descriptor.declaration
            let form = declaration?.tagForm ?? .single
            guard submitted.scope != .start || form.acceptsPair else {
                throw ActionSchedulingError.invalidSchedule
            }
            if submitted.scope == .start {
                closingTicket = try await ActionTagRuntime.$current.withValue(.init(boundary: .end)) {
                    try await executor.prepare(submitted.execution, .action)
                }
            }
            var lease = submitted.lease
            let definition = ticket.descriptor
            let required = ticket.resources
            if !required.isEmpty {
                guard let resources else { throw ResourceError.unknownResource }
                if lease == nil, let owner = submitted.owner {
                    lease = await resources.lease(for: owner, resources: required)
                }
                try await resources.validateAdmission(resources: required, owner: submitted.owner, lease: lease)
            }
            let invocation = try submitted.preparing(ticket, lease: lease)
            // Recheck state after the resource actor hop, before reserving capacity.
            try Task.checkCancellation()
            guard !isShutdown else { throw ActionSchedulingError.shutdown }
            try admission?.check()
            try await validateScope(invocation.execution, invocation.owner)
            try Task.checkCancellation()
            let channel = invocation.channel
            if try acknowledged(invocation, key: key) {
                await executor.discard(ticket)
                if let closingTicket { await executor.discard(closingTicket) }
                return invocation.executionID
            }
            let snapshot = try resultLedger.checkCapacity(invocation)
            let state = try state(for: invocation.envelope, owner: invocation.owner)
            let isOpening = invocation.scope == .start
            let cost = isOpening || channel.isEmpty ? 1 : 0
            try validateCapacity(state, opening: isOpening, cost: cost)
            if state.acceptedActions >= ExecutionLimits.Scheduling.callsPerScope {
                throw ActionSchedulingError.scopeActionLimitExceeded
            }
            try invocation.admissionTicket.admit(in: state.lifetime)
            resultLedger.reserve(invocation, snapshot: snapshot)
            scopes[key] = state
            let order = sources[state.sourceKey] ?? SourceOrder()
            sources[state.sourceKey] = order
            let route = [order.rootChannel] + prefixes
            let job = Job(
                nodeID: UUID(), route: route, boundary: invocation.scope,
                ancestors: state.stack.map(\.id),
                markerCost: cost, kind: definition.kind, resources: required, invocation: invocation)
            if let closingTicket {
                let close = Job(
                    nodeID: UUID(), route: route, boundary: .end, ancestors: state.stack.map(\.id),
                    markerCost: 1, kind: definition.kind, resources: required,
                    invocation: try submitted.preparing(closingTicket, lease: lease))
                state.groups[job.id] = Group(close: close)
                state.stack.append(job)
                state.admittedGroups += 1
            }
            state.admissionTickets[invocation.executionID] = invocation.admissionTicket
            state.pendingMainAndGroupPhases += cost
            state.acceptedActions += 1
            state.pending += 1
            for name in prefixes { channelCounts[name, default: 0] += 1 }
            append(job, to: order)
            executionLedger.admit(invocation, kind: definition.kind)
            publishExecutions()
            diagnostics.record(invocation, kind: definition.kind, phase: .admitted, effect: .notStarted)
            advance(state.sourceKey)
            return invocation.executionID
        } catch {
            await executor.discard(ticket)
            if let closingTicket { await executor.discard(closingTicket) }
            throw error
        }
    }

    private static func businessRoute(_ path: String) -> [String] {
        var prefixes: [String] = []
        for part in path.split(separator: ".") {
            prefixes.append(prefixes.last.map { $0 + "." + part } ?? String(part))
        }
        return prefixes
    }

    private func validateCapacity(_ state: ScopeState, opening: Bool, cost: Int) throws {
        let used = scopes.values.reduce(0) { total, scope in
            total + scope.pendingMainAndGroupPhases + scope.stack.filter { !scope.failedGroups.contains($0.id) }.count
        }
        guard used + cost + (opening ? 1 : 0) <= ExecutionLimits.Scheduling.bufferedMainAndGroupPhases else {
            throw ActionSchedulingError.inputCapacityExceeded
        }
        guard
            !opening
                || (state.admittedGroups < ExecutionLimits.Scheduling.pairedGroupsPerScope
                    && state.stack.count < ExecutionLimits.Scheduling.pairedGroupDepth)
        else {
            throw ActionSchedulingError.groupLimitExceeded
        }
    }

    private func close(_ request: ScheduledAction, key: SchedulingKey) throws {
        let state = try state(for: request.envelope, owner: request.owner)
        guard request.call.parameters.isEmpty, let opening = state.stack.last,
            opening.invocation.call.actionPath == request.call.actionPath,
            opening.invocation.channel == request.channel
        else { throw ActionSchedulingError.invalidSchedule }
        try request.admissionTicket.admit(in: state.lifetime)
        state.admissionTickets[request.executionID] = request.admissionTicket
        state.stack.removeLast()
        if !state.failedGroups.contains(opening.id), let group = state.groups[opening.id],
            let order = sources[state.sourceKey]
        {
            state.pendingMainAndGroupPhases += 1
            append(group.close, to: order)
            advance(state.sourceKey)
        }
    }

    /// Snapshot only preceding unfinished phases. An open group has no pending end until its close arrives.
    private func append(_ job: Job, to order: SourceOrder) {
        let dependencies = order.unfinished.values.filter { earlier in
            if earlier.scopeKey != job.scopeKey && scopes[earlier.scopeKey]?.failure != nil { return false }
            if earlier.boundary == .start && job.ancestors.contains(earlier.id) { return true }
            return job.boundary == .end && (earlier.id == job.id || earlier.ancestors.contains(job.id))
        }
        order.dependencies[job.nodeID] = Set(dependencies.map(\.nodeID))
        order.unfinished[job.nodeID] = job
        order.queue.append(job)
    }

    /// Keep later routes through a blocked node in source order while releasing independent branches.
    private func advance(_ sourceKey: SourceKey) {
        guard let order = sources[sourceKey] else { return }
        var held: Set<String> = []
        var retained: [Job] = []
        for job in order.queue {
            guard let state = scopes[job.scopeKey] else { continue }
            if job.ancestors.contains(where: state.failedGroups.contains) {
                discard(job)
            } else if !held.isDisjoint(with: job.route)
                || !(order.dependencies[job.nodeID] ?? []).isDisjoint(with: order.unfinished.keys)
            {
                held.insert(job.lane)
                retained.append(job)
            } else {
                route(job)
            }
        }
        order.queue = retained
        if order.unfinished.isEmpty
            && !scopes.values.contains(where: { $0.sourceKey == sourceKey && !$0.groups.isEmpty })
        {
            sources[sourceKey] = nil
        }
    }

    private func retirePhase(_ job: Job, state: ScopeState) {
        sources[state.sourceKey]?.unfinished[job.nodeID] = nil
        sources[state.sourceKey]?.dependencies[job.nodeID] = nil
        state.pendingMainAndGroupPhases -= job.markerCost
    }
    /// Seals the root group and joins all accepted work. Only one finish waiter is admitted.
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
            cancelJobs(key: key)
        }
        advance(state.sourceKey)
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
        let key = SchedulingKey(source: source, scope: scope)
        await cancelSelected(.scope(key))
        if case .batch(let id) = scope {
            resultLedger.retireBatches { key in key.id == id && key.source == source }
        }
    }
    public func cancel(sessionID: String) async {
        await cancelSelected(.session(sessionID))
        resultLedger.close(sessionID: sessionID)
        resultLedger.retireBatches { key in key.sessionID == sessionID }
    }
    func suspend() async {
        await cancelSelected(.all)
        resultLedger.retireBatches { _ in true }
        // Pending retry evidence remains bounded and may be delivered after resume.
        await joinDeliveryAttempt()
    }

    public func shutdown() async {
        isShutdown = true
        await cancelSelected(.all)
        for discard in Array(discards.values) { await discard.value }
        await shutdownResultDelivery()
        for observer in executionObservers.values { observer.finish() }
        executionObservers.removeAll()
    }

    @discardableResult public func cancel(endpoint: String, incarnation: String, sessionID: String? = nil)
        async -> Bool
    {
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
        }
        return confirmed
    }

    @discardableResult
    private func cancelSelected(_ selection: CancellationScope, retainBoundary: Bool = false) async -> Bool {
        let selected = scopes.filter {
            selection.matches(
                $0.key, session: $0.value.sessionID,
                incarnation: $0.value.sourceKey.incarnation)
        }
        let preparations = admissionWork.values.filter { request, _ in
            let key = SchedulingKey(request.envelope, owner: request.owner)
            return selection.matches(key, session: request.envelope.sessionID, incarnation: request.owner?.incarnation)
        }
        guard !selected.isEmpty || !preparations.isEmpty else { return true }
        closingScopes[selection, default: 0] += 1
        defer {
            if closingScopes[selection] == 1 {
                closingScopes[selection] = nil
            } else {
                closingScopes[selection, default: 0] -= 1
            }
        }
        for (request, task) in preparations {
            request.admissionTicket.revoke()
            task.cancel()
        }
        for key in selected.keys { beginCancellation(key, retainBoundary: retainBoundary) }
        for sourceKey in Set(selected.values.map(\.sourceKey)) { advance(sourceKey) }
        for (_, task) in preparations { _ = await task.result }
        for state in selected.values { _ = await state.completion.value }
        return selected.values.allSatisfy { $0.cleanupErrors.isEmpty }
    }

    public func cancel(resources revoked: Set<ResourceID>) async {
        var keys: Set<SchedulingKey> = []
        for order in sources.values {
            for job in order.unfinished.values where !job.resources.isDisjoint(with: revoked) {
                keys.insert(job.scopeKey)
            }
        }
        for (key, state) in scopes
        where state.groups.values.contains(where: { !$0.close.resources.isDisjoint(with: revoked) }) {
            keys.insert(key)
        }
        let selected = scopes.filter { keys.contains($0.key) }
        for key in selected.keys { beginCancellation(key) }
        for sourceKey in Set(selected.values.map(\.sourceKey)) { advance(sourceKey) }
        for state in selected.values { _ = await state.completion.value }
    }

    public func control(_ control: ActionControl, owner: ExecutionOwner) async -> ActionControlReceipt? {
        if let runtime = controlRuntimes[control.executionID], runtime.owner == owner {
            if closingControls[control.executionID] != nil { return .init(control, status: .alreadyFinished) }
            return await runtime.submit(control)
        }
        if finishedControlOwners.contains(where: { $0.executionID == control.executionID && $0.owner == owner }) {
            return .init(control, status: .alreadyFinished)
        }
        let existing = lanes.values
            .compactMap(\.running).first { $0.job.id == control.executionID && $0.job.invocation.owner == owner }
        return .init(control, status: existing == nil ? .unavailable : .unsupported)
    }

    private func registerControl(_ pauseControl: any ActionPauseControl, runtime: ActionControlRuntime, job: Job)
        async throws
    {
        try await runtime.register(pauseControl)
        try Task.checkCancellation()
        resultLedger.started(job.invocation)
        startResultDelivery()
    }

    private func cancelExecution(_ job: Job) {
        guard let running = lanes[job.lane]?.running,
            running.job.id == job.id
        else { return }
        executionTransition(job.id, to: .cancelling)
        running.task.cancel()
    }

    private func route(_ job: Job) {
        let root = job.route[0]
        lanes[root, default: Channel()].queued.append(job)
        startChannel(root)
    }

    private func startChannel(_ channel: String) {
        while lanes[channel]?.running == nil, let job = lanes[channel]?.queued.first {
            if job.lane == channel {
                if job.boundary == .start, lanes[channel]?.forwarded.isEmpty == false { return }
                executeHead(on: channel)
                return
            }
            guard let position = job.route.firstIndex(of: channel) else {
                preconditionFailure("Queued phase outside its route")
            }
            let child = job.route[position + 1]
            lanes[channel]?.queued.removeFirst()
            lanes[channel]?.forwarded.insert(job.nodeID)
            if position > 0 && job.boundary != .end { releaseCapacity(on: channel) }
            lanes[child, default: Channel()].queued.append(job)
            startChannel(child)
        }
        if lanes[channel]?.isIdle == true { lanes[channel] = nil }
    }

    private func executeHead(on channel: String) {
        guard lanes[channel]?.running == nil,
            let job = lanes[channel]?.queued.first, admission?.isOpen != false || job.boundary == .end
        else { return }
        lanes[channel]?.queued.removeFirst()
        let capabilities = job.invocation.prepared?.descriptor.controlCapabilities ?? []
        let controlRuntime = job.invocation.owner.flatMap { owner in
            capabilities.isEmpty
                ? nil
                : ActionControlRuntime(
                    owner: owner, envelope: job.invocation.envelope, capabilities: capabilities,
                    deliver: deliverControl, cancelExecution: { [weak self] in await self?.cancelExecution(job) })
        }
        controlRuntimes[job.id] = controlRuntime
        let needsPauseRegistration =
            capabilities.contains(ActionControl.Command.pause.rawValue)
            || capabilities.contains(ActionControl.Command.resume.rawValue)
        guard let state = scopes[job.scopeKey] else { return }
        let prefix = state.lifetime.uuidString + "/"
        let phase = ActionTagRuntime(
            boundary: job.boundary, owner: prefix + job.id,
            ancestors: job.ancestors.map { prefix + $0 })
        let task = Task {
            var outcome: Outcome
            var started = false
            do {
                try Task.checkCancellation()
                started = true
                self.executionTransition(job.id, to: .running)
                if job.boundary != .end {
                    self.diagnostics.record(job.invocation, kind: job.kind, phase: .started, effect: .unknown)
                }
                if job.boundary != .end && (!needsPauseRegistration || controlRuntime == nil) {
                    self.resultLedger.started(job.invocation)
                    self.startResultDelivery()
                }
                let completion: ActionCompletion
                guard let ticket = job.invocation.prepared else { throw ActionExecutionError.invalidInvocation }
                let executor = self.executor
                let registration: (@Sendable (any ActionPauseControl) async throws -> Void)?
                if needsPauseRegistration, let controlRuntime {
                    registration = { try await self.registerControl($0, runtime: controlRuntime, job: job) }
                } else {
                    registration = nil
                }
                completion = try await ActionTagRuntime.$current.withValue(phase) {
                    try await ActionControlRegistration.$register.withValue(registration) {
                        if !job.resources.isEmpty, let resources {
                            return try await resources.run(
                                resources: job.resources, owner: job.invocation.owner,
                                lease: job.invocation.lease, scheduled: true
                            ) { try await executor.execute(ticket) }
                        }
                        return try await executor.execute(ticket)
                    }
                }
                if !completion.hasExecutionFailure { try Task.checkCancellation() }
                outcome = .success(completion)
            } catch {
                if let reported = error as? any ActionReportProviding {
                    outcome = .success(.report(reported.actionReport))
                } else {
                    outcome = .failure(error)
                }
            }
            if let report = await job.invocation.results.snapshot() {
                switch outcome {
                case .failure(let error):
                    outcome = .success(.report(report.recordingFailure(error)))
                case .success(.report(let terminal)):
                    // The executor already merged stored children with the terminal error/deadline.
                    // Re-reading the older store must not erase terminal entries or its captured cause.
                    outcome = .success(.report(terminal))
                case .success(.value) where !report.hasFailures && !report.isCancelled:
                    break  // Successful child evidence must not replace the final business receipt.
                case .success:
                    outcome = .success(.report(report))
                }
            }
            if let ticket = job.invocation.prepared { await self.executor.discard(ticket) }
            if let controlRuntime {
                await self.closingControls[job.id]?.value
                await controlRuntime.finish()
                self.closingControls[job.id] = nil
                self.controlRuntimes[job.id] = nil
                if self.finishedControlOwners.count == ExecutionLimits.Scheduling.finishedControlOwners {
                    self.finishedControlOwners.removeFirst()
                }
                self.finishedControlOwners.append((job.id, controlRuntime.owner))
            }
            self.completed(job, outcome: outcome, started: started)
        }
        lanes[channel]?.running = Running(job: job, task: task)
    }
    private func completed(_ job: Job, outcome: Outcome, started: Bool) {
        guard let state = scopes[job.scopeKey],
            lanes[job.lane]?.running?.job.id == job.id
        else { return }
        lanes[job.lane]?.running = nil
        retirePhase(job, state: state)
        var terminal = outcome
        if job.boundary == .start, var group = state.groups[job.id] {
            // A cancelled start may already have installed its effect. End owns idempotent cleanup.
            group.opened = true
            if outcome.failed {
                state.failedGroups.insert(job.id)
                group.openingFailure = outcome
                if state.failure == nil, let order = sources[state.sourceKey],
                    order.unfinished[group.close.nodeID] == nil
                {
                    state.pendingMainAndGroupPhases += 1
                    append(group.close, to: order)
                }
            }
            state.groups[job.id] = group
            pump(after: job, state: state)
            return
        }
        if job.boundary == .end {
            let openingFailure = state.groups.removeValue(forKey: job.id)?.openingFailure
            if outcome.failed {
                let cleanup = outcome.report
                let primary = openingFailure?.report
                terminal = .success(
                    .report(
                        (primary ?? cleanup).withExecutionFailure(
                            .cleanupUnconfirmed,
                            description: [primary?.failureDescription, cleanup.failureDescription].compactMap { $0 }
                                .joined(separator: " / "))))
            } else if let openingFailure {
                terminal = openingFailure
            } else if state.failure != nil {
                terminal = .failure(CancellationError())
            }
        }
        releaseCapacity(on: job.invocation.channel)
        state.pending -= 1
        switch terminal {
        case .success(let completion):
            if case .report(let report) = completion, !report.cleanupConfirmed {
                state.cleanupErrors.append(ActionReportedError(report))
            }
            let report: ActionReport?
            if case .report(let value) = completion { report = value } else { report = nil }
            let status = report?.status ?? .succeeded
            let phase: ActionExecutionRecord.Phase =
                status == .cancelled ? .cancelled : (status == .succeeded ? .succeeded : .failed)
            var issues =
                report?.entries.filter { $0.status == .failed }.map {
                    "\($0.path): \($0.code?.rawValue ?? "handlerFailed")"
                } ?? []
            if let failure = report?.executionFailure { issues.append("execution: \(failure.rawValue)") }
            let description = report?.failureDescription ?? issues.joined(separator: "; ")
            executionTransition(
                job.id, to: phase, completion: completion,
                failure: status == .succeeded || status == .cancelled ? nil : .operationFailed,
                failureDescription: description)
            resultLedger.complete(
                job.invocation, status: status.executionResultStatus,
                effect: status == .succeeded ? .contractCompleted : .unknown, completion: completion,
                failure: status == .succeeded ? nil : (status == .cancelled ? .cancelled : .handlerFailed))
            diagnostics.record(
                job.invocation, kind: job.kind,
                phase: status == .cancelled ? .cancelled : (status == .succeeded ? .succeeded : .failed),
                effect: status == .succeeded ? .contractCompleted : .unknown)
        case .failure(let error):
            let report = ActionReport.failureReport(for: error)
            if !report.cleanupConfirmed { state.cleanupErrors.append(error) }
            let cancelled = report.isCancellationOnly
            executionTransition(
                job.id, to: cancelled ? .cancelled : .failed, completion: .report(report),
                failure: cancelled
                    ? nil
                    : ((error as? any ActionReportFailureProviding).map {
                        ActionExecutionRecord.Failure(rawValue: $0.actionExecutionFailure.rawValue)
                    }
                        ?? (error is ResourceError ? .resourceUnavailable : .operationFailed)),
                failureDescription: cancelled ? nil : ActionReport.description(for: error))
            resultLedger.complete(
                job.invocation, status: cancelled ? .cancelled : .failed,
                effect: started ? .unknown : .notStarted, completion: .report(report),
                failure: cancelled
                    ? .cancelled : (error is ResourceError ? .resourceUnavailable : .handlerFailed))
            diagnostics.record(
                job.invocation, kind: job.kind, phase: cancelled ? .cancelled : .failed,
                effect: started ? .unknown : .notStarted)
        }
        pump(after: job, state: state)
    }

    private func pump(after job: Job, state: ScopeState) {
        finishRoute(job)
        if state.failure != nil { unwind(job.scopeKey) }
        advance(state.sourceKey)
        finalizeIfReady(job.scopeKey)
        startResultDelivery()
    }
    private func finishRoute(_ job: Job) {
        for name in job.route.dropLast() { lanes[name]?.forwarded.remove(job.nodeID) }
        for name in job.route.reversed() { startChannel(name) }
    }

    private func beginCancellation(_ key: SchedulingKey, retainBoundary: Bool = false) {
        guard let state = scopes[key] else { return }
        state.retainCancelledBoundary = retainBoundary
        state.cancelling = true
        state.failure = state.failure ?? CancellationError()
        cancelJobs(key: key)
        finalizeIfReady(key)
    }
    private func releaseCapacity(on name: String) {
        guard !name.isEmpty else { return }
        let remaining = channelCounts[name, default: 0] - 1
        if remaining == 0 { channelCounts.removeValue(forKey: name) } else { channelCounts[name] = remaining }
    }
    private func cancelJobs(key: SchedulingKey) {
        guard let state = scopes[key] else { return }
        state.stack.removeAll()
        if let order = sources[state.sourceKey] {
            let cancelled = Set(order.unfinished.values.filter { $0.scopeKey == key }.map(\.nodeID))
            for survivor in order.queue where survivor.scopeKey != key {
                order.dependencies[survivor.nodeID]?.subtract(cancelled)
            }
        }
        var retired: [Job] = []
        sources[state.sourceKey]?.queue.removeAll { job in
            if job.scopeKey == key {
                retired.append(job)
                return true
            }
            return false
        }
        for name in Array(lanes.keys) {
            lanes[name]?.queued.removeAll { job in
                if job.scopeKey == key {
                    retired.append(job)
                    return true
                }
                return false
            }
            if let running = lanes[name]?.running, running.job.scopeKey == key, running.job.boundary != .end {
                executionTransition(running.job.id, to: .cancelling)
                if let runtime = controlRuntimes[running.job.id], closingControls[running.job.id] == nil {
                    closingControls[running.job.id] = Task { await runtime.close() }
                }
                running.task.cancel()
            }
        }
        for job in retired {
            if job.boundary == .end {
                retirePhase(job, state: state)
                finishRoute(job)
            } else {
                discard(job)
            }
        }
        unwind(key)
        startResultDelivery()
    }

    /// Cleanup receives the reserved end credential, including when the model never emitted a close.
    private func unwind(_ key: SchedulingKey) {
        guard let state = scopes[key], let order = sources[state.sourceKey],
            !order.unfinished.values.contains(where: { $0.scopeKey == key }),
            let group = state.groups.values.filter(\.opened).max(by: {
                $0.close.ancestors.count < $1.close.ancestors.count
            })
        else { return }
        state.pendingMainAndGroupPhases += 1
        order.unfinished[group.close.nodeID] = group.close
        route(group.close)
    }

    private func discardClosingTicket(_ close: Job, state: ScopeState) {
        if sources[state.sourceKey]?.unfinished[close.nodeID] != nil {
            sources[state.sourceKey]?.queue.removeAll { $0.nodeID == close.nodeID }
            retirePhase(close, state: state)
        }
        state.groups[close.id] = nil
        guard let ticket = close.invocation.prepared else { return }
        state.pending += 1
        Task {
            await executor.discard(ticket)
            state.pending -= 1
            finalizeIfReady(close.scopeKey)
        }
    }

    private func discard(_ job: Job) {
        guard job.boundary != .end, discards[job.id] == nil else { return }
        for name in job.route.dropFirst() where lanes[name]?.forwarded.contains(job.nodeID) != true {
            releaseCapacity(on: name)
        }
        discards[job.id] = Task {
            if let ticket = job.invocation.prepared { await executor.discard(ticket) }
            guard let state = scopes[job.scopeKey] else { return }
            discards[job.id] = nil
            retirePhase(job, state: state)
            if job.boundary == .start, let group = state.groups[job.id] {
                state.failedGroups.insert(job.id)
                discardClosingTicket(group.close, state: state)
            }
            state.pending -= 1
            executionTransition(job.id, to: .cancelled)
            resultLedger.complete(job.invocation, status: .cancelled, effect: .notStarted, failure: .cancelled)
            diagnostics.record(job.invocation, kind: job.kind, phase: .cancelled, effect: .notStarted)
            finishRoute(job)
            if state.failure != nil { unwind(job.scopeKey) }
            advance(state.sourceKey)
            finalizeIfReady(job.scopeKey)
            startResultDelivery()
        }
    }

    private func finalizeIfReady(_ key: SchedulingKey) {
        guard let state = scopes[key], state.pending == 0, state.pendingMainAndGroupPhases == 0,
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
