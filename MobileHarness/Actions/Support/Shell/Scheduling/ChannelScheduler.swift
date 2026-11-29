import Foundation
import FunctionContracts

/// Shell-wide Channel FIFO with scoped wait groups and independent resource arbitration.
public actor ChannelScheduler {
    struct SchedulingKey: Hashable {
        let source: String
        let scope: ActionSchedulingScope
    }
    private enum CancellationScope: Hashable {
        case input(SchedulingKey)
        case session(String)
        case endpoint(String, incarnation: String, session: String?)
        case all

        func matches(_ key: SchedulingKey, session: String, incarnation: String?) -> Bool {
            switch self {
            case .input(let selected): key == selected
            case .session(let selected): session == selected
            case .endpoint(let endpoint, let identity, let selected):
                key.source == endpoint && incarnation == identity && (selected == nil || session == selected)
            case .all: true
            }
        }
    }
    enum Outcome: Sendable {
        case success(ActionCompletion)
        case failure(any Error)
        func get() throws { if case .failure(let error) = self { throw error } }
    }
    struct Job: Sendable {
        var id: String { invocation.executionID }
        let kind: ActionFunction.Kind
        let resources: Set<ResourceID>
        let invocation: ScheduledAction
        var inputKey: SchedulingKey {
            SchedulingKey(source: invocation.envelope.source, scope: invocation.envelope.schedulingScope)
        }
    }
    struct Running {
        let job: Job
        let task: Task<Void, Never>
    }
    private struct MainKey: Hashable {
        let source: String
        let incarnation: String?
    }
    private enum MainEntry {
        case action(Job)
        case directive(SchedulingKey, ExecutionSchedulingDirective)

        var key: SchedulingKey {
            switch self {
            case .action(let job): job.inputKey
            case .directive(let key, _): key
            }
        }
    }
    private final class MainChannel {
        var queue: [MainEntry] = []
        var released = 0
    }
    /// Reference state is owned exclusively by this actor; it never crosses an executor boundary.
    private final class InputState {
        let lifetime = UUID()
        let sessionID: String
        let completion: Task<Outcome, Never>
        let signal: AsyncStream<Outcome>.Continuation
        let mainKey: MainKey
        // Admission can read a closing tag before the main FIFO has executed its opening.
        var admittedDepth = 0
        var admittedGroups = 0
        var pendingDirectives = 0
        // The root and each entered wait track their unfinished business actions.
        var outstanding = [0]
        var acceptedActions = 0
        var pending = 0
        var failure: (any Error)?
        var cleanupConfirmed = true
        var finishing = false
        var cancelling = false
        var retainCancelledBoundary = false
        var timer: Task<Void, Never>?
        var acceptedIDs: Set<String> = []
        var pausedMilliseconds = 0
        var producerIncarnation: String?
        // Failed tasks remain fenced until their producer finishes or explicit cancellation joins them.
        var settled = false

        init(sessionID: String, mainKey: MainKey) {
            self.mainKey = mainKey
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
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleepUntil: @Sendable (ContinuousClock.Instant) async throws -> Void
    private let admission: ActionsAdmission?
    private let validateScope: @Sendable (FunctionInvocation, ExecutionOwner?) async throws -> Void
    private var preparingChannels: [String: Int] = [:]
    private var preparationCount = 0
    private var admissionWork: [UUID: (ScheduledAction, Task<String, any Error>)] = [:]
    private let executor: ActionsExecutionPort
    private let capacityPerChannel: Int
    private let maximumChannels: Int
    private let maximumTrackedInputs: Int
    private var inputs: [SchedulingKey: InputState] = [:]
    private var closingScopes: [CancellationScope: Int] = [:]
    private var channelCounts: [String: Int] = [:]
    private var isShutdown = false
    private var mains: [MainKey: MainChannel] = [:]
    private var lanes: [String: Channel] = [:]
    private var discards: [String: Task<Void, Never>] = [:]
    private var executionLedger = ActionExecutionLedger()
    private let onExecutionSnapshot: (@Sendable (ActionExecutionSnapshot) -> Void)?
    private var executionObservers: [String: AsyncStream<ActionExecutionSnapshot>.Continuation] = [:]
    public enum ObservationError: Error { case capacityExceeded }

    /// Full snapshots coalesce safely: a slow observer never blocks execution or needs delta replay.
    public func observeExecutions() throws -> AsyncStream<ActionExecutionSnapshot> {
        guard executionObservers.count < 8 else { throw ObservationError.capacityExceeded }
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
    private var resultLedger: ActionResultLedger
    private let deliverResult: @Sendable (ExecutionResult) async -> ActionResultDelivery
    private var controlRuntimes: [String: ActionControlRuntime] = [:]
    private var closingControls: [String: Task<Void, Never>] = [:]
    private var finishedControlOwners: [(executionID: String, owner: ExecutionOwner)] = []
    private let deliverControl: @Sendable (ActionControlFeedback) async -> ActionResultDelivery
    private let deliverStart: @Sendable (ExecutionStart) async -> ActionResultDelivery
    private var deliveryWorker: Task<Void, Never>?
    private var deliveryAttempt: Task<Void, Never>?
    private var deliveryAttemptID: String?

    public func finishRoundDelivery(_ roundID: String) async throws {
        while true {
            try Task.checkCancellation()
            let records = resultLedger.snapshot().filter { $0.roundID == roundID }
            if records.contains(where: { $0.state == .pending || $0.state == .reserved }) {
                try await Task.sleep(for: .milliseconds(10))
                continue
            }
            if records.contains(where: { $0.result?.completion?.cleanupConfirmed == false }) {
                throw NativeCleanupFailure(errors: [ActionSchedulingError.cleanupUnconfirmed])
            }
            if let failed = records.first(where: { $0.state == .closed || $0.state == .expired }) {
                throw ActionSchedulingError.resultDeliveryFailed(
                    executionID: failed.executionID,
                    path: failed.result?.path.description ?? "unknown", state: failed.state.rawValue)
            }
            return
        }
    }

    public func finishResultDelivery() async { await deliveryWorker?.value }

    public func resultSnapshot() -> [(executionID: String, result: ExecutionResult?, delivery: String)] {
        resultLedger.snapshot().map { ($0.executionID, $0.result, $0.state.rawValue) }
    }

    public nonisolated var resourceCoordinator: ResourceCoordinator? { resources }

    public func stateSnapshot() async throws -> ExecutionRuntimeFacts {
        try Task.checkCancellation()
        return ExecutionRuntimeFacts(
            path: "actions.scheduler",
            runtime: [
                "inputs": .count(inputs.count), "channels": .count(channelCounts.count),
                "preparing": .count(preparationCount), "trackedResults": .count(resultLedger.snapshot().count),
                "pausedScopes": .count(inputs.values.filter { $0.timer != nil }.count),
                "pendingDirectives": .count(inputs.values.reduce(0) { $0 + $1.pendingDirectives }),
                "expiredResults": .count(Int(clamping: resultLedger.expiredResults)),
                "closed": .flag(isShutdown),
            ])
    }
    public func diagnosticSnapshot() -> ActionDiagnostics.Snapshot { diagnostics.snapshot() }

    public init(
        executor: ActionsExecutionPort, capacityPerChannel: Int = 32, maximumTrackedInputs: Int = 64,
        maximumChannels: Int = 16, diagnosticCapacity: Int = 256,
        resources: ResourceCoordinator? = nil, resultCapacity: Int = 512,
        resultDeliveryTimeout: Duration = .seconds(60), admission: ActionsAdmission? = nil,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleepUntil: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void = {
            try await Task.sleep(until: $0, clock: .continuous)
        },
        validateScope: @escaping @Sendable (FunctionInvocation, ExecutionOwner?) async throws -> Void = { _, _ in },
        deliverResult: @escaping @Sendable (ExecutionResult) async -> ActionResultDelivery = { _ in .closed },
        onExecutionSnapshot: (@Sendable (ActionExecutionSnapshot) -> Void)? = nil,
        deliverStart: @escaping @Sendable (ExecutionStart) async -> ActionResultDelivery = { _ in .accepted },
        deliverControl: @escaping @Sendable (ActionControlFeedback) async -> ActionResultDelivery = { _ in .closed }
    ) {
        precondition(capacityPerChannel > 0 && maximumTrackedInputs > 0 && maximumChannels > 0)
        self.admission = admission
        self.now = now
        self.sleepUntil = sleepUntil
        self.validateScope = validateScope
        self.executor = executor
        self.resources = resources
        self.resultLedger = ActionResultLedger(capacity: resultCapacity, deliveryTimeout: resultDeliveryTimeout)
        self.deliverResult = deliverResult
        self.deliverStart = deliverStart
        self.deliverControl = deliverControl
        self.onExecutionSnapshot = onExecutionSnapshot
        self.diagnostics = ActionDiagnostics(capacity: diagnosticCapacity)
        self.capacityPerChannel = capacityPerChannel
        self.maximumTrackedInputs = maximumTrackedInputs
        self.maximumChannels = maximumChannels
    }
    private func state(for envelope: ExecutionEnvelope, owner: ExecutionOwner? = nil) throws -> InputState {
        try Task.checkCancellation()
        guard !isShutdown else { throw ActionSchedulingError.shutdown }
        try admission?.check()
        let key = SchedulingKey(source: envelope.source, scope: envelope.schedulingScope)
        guard
            !closingScopes.keys.contains(where: {
                $0.matches(key, session: envelope.sessionID, incarnation: owner?.incarnation)
            })
        else { throw CancellationError() }
        if let state = inputs[key] {
            guard state.sessionID == envelope.sessionID else { throw ActionSchedulingError.inputSessionMismatch }
            if let error = state.failure { throw error }
            guard !state.finishing && !state.cancelling else { throw ActionSchedulingError.inputClosing }
            if let incarnation = owner?.incarnation {
                guard state.producerIncarnation == nil || state.producerIncarnation == incarnation else {
                    throw ActionExecutionError.invalidInvocation
                }
                state.producerIncarnation = incarnation
            }
            return state
        }
        guard inputs.count < maximumTrackedInputs else { throw ActionSchedulingError.inputCapacityExceeded }
        let state = InputState(
            sessionID: envelope.sessionID, mainKey: MainKey(source: envelope.source, incarnation: owner?.incarnation))
        state.producerIncarnation = owner?.incarnation
        return state
    }
    /// Returns after admission, never after execution. All dormant jobs count toward capacity.
    @discardableResult
    public func enqueue(invocation submitted: ScheduledAction) async throws -> String {
        try admission?.check()
        let key = SchedulingKey(source: submitted.envelope.source, scope: submitted.envelope.schedulingScope)
        guard
            !closingScopes.keys.contains(where: {
                $0.matches(key, session: submitted.envelope.sessionID, incarnation: submitted.owner?.incarnation)
            })
        else {
            submitted.admissionTicket.revoke()
            throw CancellationError()
        }
        guard admissionWork.count < 128 else { throw ActionSchedulingError.inputCapacityExceeded }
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
        let state = inputs[key]
        if try request.admissionTicket.isRetry(in: state?.lifetime) {
            guard state?.acceptedIDs.contains(request.executionID) == true else {
                throw ActionExecutionError.invalidInvocation
            }
            _ = try self.state(for: request.envelope, owner: request.owner)
            return true
        }
        guard state?.acceptedIDs.contains(request.executionID) != true else {
            throw ActionExecutionError.invalidInvocation
        }
        return false
    }

    private func admit(_ submitted: ScheduledAction) async throws -> String {
        try Task.checkCancellation()
        guard !isShutdown else { throw ActionSchedulingError.shutdown }
        try admission?.check()
        guard !submitted.executionID.isEmpty, submitted.executionID.utf8.count <= 128,
            submitted.envelope.context.source == submitted.envelope.source,
            submitted.envelope.context.sessionID == submitted.envelope.sessionID,
            submitted.envelope.context.inputID == submitted.envelope.inputID
        else {
            throw ActionExecutionError.invalidInvocation
        }
        try await validateScope(submitted.execution, submitted.owner)
        try Task.checkCancellation()
        let key = SchedulingKey(source: submitted.envelope.source, scope: submitted.envelope.schedulingScope)
        if try acknowledged(submitted, key: key) { return submitted.executionID }
        if submitted.isWait {
            let parameters = submitted.call.parameters
            let delay = ExecutionSchedulingDirective.pauseMilliseconds(for: parameters)
            let directive: ExecutionSchedulingDirective
            switch submitted.scope {
            case .start:
                guard parameters.isEmpty || delay != nil else { throw ActionSchedulingError.invalidSchedule }
                directive = .beginWait
            case .end:
                guard parameters.isEmpty else { throw ActionSchedulingError.invalidSchedule }
                directive = .endWait
            case nil:
                guard let delay else { throw ActionSchedulingError.invalidPause }
                directive = .pause(milliseconds: delay)
            }
            try admitDirective(
                directive, openingDelay: submitted.scope == .start ? delay : nil,
                envelope: submitted.envelope, owner: submitted.owner, request: submitted)
            return submitted.executionID
        }
        guard submitted.scope == nil else { throw ActionSchedulingError.invalidSchedule }

        guard preparationCount < 128 else { throw ActionSchedulingError.inputCapacityExceeded }
        let channel = submitted.channel
        guard channelCounts[channel, default: 0] + preparingChannels[channel, default: 0] < capacityPerChannel else {
            throw ActionSchedulingError.channelCapacityExceeded(channel)
        }
        guard
            Set(channelCounts.keys).union(preparingChannels.keys).contains(channel)
                || Set(channelCounts.keys).union(preparingChannels.keys).count < maximumChannels
        else {
            throw ActionSchedulingError.channelCountExceeded
        }
        preparationCount += 1
        preparingChannels[channel, default: 0] += 1
        defer {
            preparationCount -= 1
            if preparingChannels[channel] == 1 {
                preparingChannels[channel] = nil
            } else {
                preparingChannels[channel, default: 0] -= 1
            }
        }
        let ticket = try await executor.prepare(submitted.execution, .action)
        do {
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
                return invocation.executionID
            }
            try resultLedger.checkCapacity(invocation)
            guard channelCounts[channel] != nil || channelCounts.count < maximumChannels else {
                throw ActionSchedulingError.channelCountExceeded
            }
            guard channelCounts[channel, default: 0] < capacityPerChannel else {
                throw ActionSchedulingError.channelCapacityExceeded(channel)
            }
            let state = try state(for: invocation.envelope, owner: invocation.owner)
            guard state.acceptedActions < 120 else { throw ActionSchedulingError.taskActionLimitExceeded }
            try invocation.admissionTicket.admit(in: state.lifetime)
            try resultLedger.reserve(invocation)
            inputs[key] = state
            state.acceptedIDs.insert(invocation.executionID)
            state.acceptedActions += 1
            state.pending += 1
            channelCounts[channel, default: 0] += 1
            let job = Job(kind: definition.kind, resources: required, invocation: invocation)
            append(.action(job), to: state.mainKey)
            executionLedger.admit(invocation, kind: definition.kind)
            publishExecutions()
            diagnostics.record(invocation, kind: definition.kind, phase: .admitted, effect: .notStarted)
            advance(state.mainKey)
            return invocation.executionID
        } catch {
            await executor.discard(ticket)
            throw error
        }
    }

    public static let maximumPauseMilliseconds = 120_000

    public func schedule(_ directive: ExecutionSchedulingDirective, envelope: ExecutionEnvelope) async throws {
        try admission?.check()
        try admitDirective(directive, envelope: envelope, owner: nil, request: nil)
    }

    private func admitDirective(
        _ directive: ExecutionSchedulingDirective, openingDelay: Int? = nil, envelope: ExecutionEnvelope,
        owner: ExecutionOwner?,
        request: ScheduledAction?
    ) throws {
        try Task.checkCancellation()
        let key = SchedulingKey(source: envelope.source, scope: envelope.schedulingScope)
        if case .pause(let milliseconds) = directive, !(1...60_000).contains(milliseconds) {
            throw ActionSchedulingError.pauseLimitExceeded
        }
        if directive == .endWait, inputs[key] == nil { throw ActionSchedulingError.invalidSchedule }

        // A paired close consumes the slot reserved at open, including under full timer pressure.
        let markerCount = openingDelay == nil ? 1 : 2
        let reserves = markerCount + (directive == .beginWait ? 1 : 0)
        if directive != .endWait {
            let used = inputs.values.reduce(0) { $0 + $1.pendingDirectives + $1.admittedDepth }
            guard used + reserves <= 256 else { throw ActionSchedulingError.inputCapacityExceeded }
        }
        let state = try state(for: envelope, owner: owner)
        let delay: Int
        if case .pause(let milliseconds) = directive { delay = milliseconds } else { delay = openingDelay ?? 0 }
        guard state.pausedMilliseconds + delay <= Self.maximumPauseMilliseconds else {
            throw ActionSchedulingError.pauseLimitExceeded
        }
        switch directive {
        case .beginWait where state.admittedGroups >= 32 || state.admittedDepth >= 8:
            throw ActionSchedulingError.waitGroupLimitExceeded
        case .endWait where state.admittedDepth == 0: throw ActionSchedulingError.invalidSchedule
        default: break
        }
        try request?.admissionTicket.admit(in: state.lifetime)
        inputs[key] = state
        switch directive {
        case .beginWait:
            state.admittedGroups += 1
            state.admittedDepth += 1
        case .endWait:
            state.admittedDepth -= 1
        case .pause: break
        }
        state.pausedMilliseconds += delay
        state.pendingDirectives += markerCount
        if let request { state.acceptedIDs.insert(request.executionID) }
        append(.directive(key, directive), to: state.mainKey)
        if let openingDelay { append(.directive(key, .pause(milliseconds: openingDelay)), to: state.mainKey) }
        advance(state.mainKey)
    }

    private func append(_ entry: MainEntry, to key: MainKey) {
        let main = mains[key] ?? MainChannel()
        main.queue.append(entry)
        mains[key] = main
    }

    /// Transfer each released job directly to its shared business FIFO on this actor.
    private func advance(_ mainKey: MainKey) {
        guard let main = mains[mainKey] else { return }
        defer {
            if main.queue.isEmpty && main.released == 0 { mains[mainKey] = nil }
        }
        while let head = main.queue.first, let state = inputs[head.key] {
            switch head {
            case .action(let job):
                main.queue.removeFirst()
                main.released += 1
                state.outstanding[state.outstanding.count - 1] += 1
                let channel = job.invocation.channel
                lanes[channel, default: Channel()].queued.append(job)
                startChannel(channel)
            case .directive(let key, let directive):
                switch directive {
                case .beginWait:
                    guard main.released == 0 else { return }
                    state.outstanding.append(0)
                case .endWait:
                    guard state.outstanding.last == 0 else { return }
                    state.outstanding.removeLast()
                case .pause(let milliseconds):
                    if state.timer == nil { armTimer(milliseconds, state: state, key: key) }
                    return
                }
                main.queue.removeFirst()
                state.pendingDirectives -= 1
                finalizeIfReady(key)
            }
        }
    }

    private func armTimer(_ milliseconds: Int, state: InputState, key: SchedulingKey) {
        let deadline = now().advanced(by: .milliseconds(milliseconds))
        state.timer = Task {
            let failure: (any Error)?
            do {
                try await sleepUntil(deadline)
                failure = nil
            } catch { failure = error }
            guard inputs[key] === state else { return }
            state.timer = nil
            // Cancellation already removed this marker and may have advanced a different scope.
            if state.failure == nil {
                if let failure {
                    state.failure = failure
                    cancelJobs(key: key)
                } else {
                    mains[state.mainKey]?.queue.removeFirst()
                    state.pendingDirectives -= 1
                }
            }
            advance(state.mainKey)
            finalizeIfReady(key)
        }
    }
    /// Seals the root group and joins all accepted work. Only one finish waiter is admitted.
    public func finish(scope: ActionSchedulingScope, source: String) async throws {
        let key = SchedulingKey(source: source, scope: scope)
        guard let state = inputs[key] else {
            try Task.checkCancellation()
            return
        }
        guard !state.finishing else { throw ActionSchedulingError.duplicateFinish }
        state.finishing = true
        if state.admittedDepth != 0 {
            state.failure = state.failure ?? ActionSchedulingError.invalidSchedule
            cancelJobs(key: key)
        }
        advance(state.mainKey)
        finalizeIfReady(key)
        let outcome = await withTaskCancellationHandler {
            await state.completion.value
        } onCancel: {
            Task { await self.cancel(scope: scope, source: source) }
        }
        try outcome.get()
        try Task.checkCancellation()
    }
    public func cancel(scope: ActionSchedulingScope, source: String) async {
        let key = SchedulingKey(source: source, scope: scope)
        await cancelSelected(.input(key))
    }
    public func cancel(sessionID: String) async {
        await cancelSelected(.session(sessionID))
        resultLedger.close(sessionID: sessionID)
    }
    func suspend() async {
        await cancelSelected(.all)
        // Pending retry evidence remains bounded and may be delivered after resume.
        await deliveryAttempt?.value
    }

    public func shutdown() async {
        isShutdown = true
        await cancelSelected(.all)
        for discard in Array(discards.values) { await discard.value }
        resultLedger.close()
        deliveryWorker?.cancel()
        deliveryAttempt?.cancel()
        await deliveryAttempt?.value
        await deliveryWorker?.value
        for observer in executionObservers.values { observer.finish() }
        executionObservers.removeAll()
    }

    @discardableResult public func cancel(endpoint: String, incarnation: String, sessionID: String? = nil)
        async -> Bool
    {
        await cancelSelected(
            .endpoint(endpoint, incarnation: incarnation, session: sessionID),
            retainBoundary: sessionID != nil)
    }

    @discardableResult
    private func cancelSelected(_ selection: CancellationScope, retainBoundary: Bool = false) async -> Bool {
        let selected = inputs.filter {
            selection.matches(
                $0.key, session: $0.value.sessionID,
                incarnation: $0.value.producerIncarnation)
        }
        let preparations = admissionWork.values.filter { request, _ in
            let key = SchedulingKey(source: request.envelope.source, scope: request.envelope.schedulingScope)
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
        for mainKey in Set(selected.values.map(\.mainKey)) { advance(mainKey) }
        for (_, task) in preparations { _ = await task.result }
        for state in selected.values { _ = await state.completion.value }
        return selected.values.allSatisfy(\.cleanupConfirmed)
    }

    public func cancel(resources revoked: Set<ResourceID>) async {
        var keys: Set<SchedulingKey> = []
        for main in mains.values {
            for case .action(let job) in main.queue where !job.resources.isDisjoint(with: revoked) {
                keys.insert(job.inputKey)
            }
        }
        for lane in lanes.values {
            for job in lane.queued where !job.resources.isDisjoint(with: revoked) { keys.insert(job.inputKey) }
            if let job = lane.running?.job, !job.resources.isDisjoint(with: revoked) { keys.insert(job.inputKey) }
        }
        let selected = inputs.filter { keys.contains($0.key) }
        for key in selected.keys { beginCancellation(key) }
        for mainKey in Set(selected.values.map(\.mainKey)) { advance(mainKey) }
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
        guard let running = lanes[job.invocation.channel]?.running,
            running.job.id == job.id
        else { return }
        executionTransition(job.id, to: .cancelling)
        running.task.cancel()
    }

    private func startChannel(_ channel: String) {
        guard admission?.isOpen != false, lanes[channel]?.running == nil,
            let job = lanes[channel]?.queued.first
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
        let task = Task {
            var outcome: Outcome
            var started = false
            do {
                try Task.checkCancellation()
                started = true
                self.executionTransition(job.id, to: .running)
                self.diagnostics.record(job.invocation, kind: job.kind, phase: .started, effect: .unknown)
                if !needsPauseRegistration || controlRuntime == nil {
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
                completion = try await ActionControlRegistration.$register.withValue(registration) {
                    if !job.resources.isEmpty, let resources {
                        return try await resources.run(
                            resources: job.resources, owner: job.invocation.owner, lease: job.invocation.lease
                        ) { try await executor.execute(ticket) }
                    }
                    return try await executor.execute(ticket)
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
                if self.finishedControlOwners.count == 256 { self.finishedControlOwners.removeFirst() }
                self.finishedControlOwners.append((job.id, controlRuntime.owner))
            }
            self.completed(job, outcome: outcome, started: started)
        }
        lanes[channel]?.running = Running(job: job, task: task)
    }
    private func completed(_ job: Job, outcome: Outcome, started: Bool) {
        guard let state = inputs[job.inputKey],
            lanes[job.invocation.channel]?.running?.job.id == job.id
        else { return }
        lanes[job.invocation.channel]?.running = nil
        finishReleased(state)
        releaseCapacity(on: job.invocation.channel)
        state.pending -= 1
        switch outcome {
        case .success(let completion):
            if !completion.cleanupConfirmed { state.cleanupConfirmed = false }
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
            if !report.cleanupConfirmed { state.cleanupConfirmed = false }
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
        if lanes[job.invocation.channel]?.count == 0 { lanes[job.invocation.channel] = nil }
        startChannel(job.invocation.channel)
        advance(state.mainKey)
        finalizeIfReady(job.inputKey)
        startResultDelivery()
    }
    private func beginCancellation(_ key: SchedulingKey, retainBoundary: Bool = false) {
        guard let state = inputs[key] else { return }
        state.retainCancelledBoundary = retainBoundary
        state.cancelling = true
        state.failure = state.failure ?? CancellationError()
        cancelJobs(key: key)
        finalizeIfReady(key)
    }
    private func releaseCapacity(on name: String) {
        let remaining = channelCounts[name, default: 0] - 1
        if remaining == 0 { channelCounts.removeValue(forKey: name) } else { channelCounts[name] = remaining }
    }
    private func finishReleased(_ state: InputState) {
        mains[state.mainKey]?.released -= 1
        state.outstanding[state.outstanding.count - 1] -= 1
    }
    private func cancelJobs(key: SchedulingKey) {
        guard let state = inputs[key] else { return }
        state.timer?.cancel()
        state.pendingDirectives = 0
        state.admittedDepth = 0
        var retired: [(job: Job, released: Bool)] = []
        mains[state.mainKey]?.queue.removeAll { entry in
            guard entry.key == key else { return false }
            if case .action(let job) = entry { retired.append((job, false)) }
            return true
        }
        for name in Array(lanes.keys) {
            lanes[name]?.queued.removeAll { job in
                guard job.inputKey == key else { return false }
                retired.append((job, true))
                return true
            }
            if let running = lanes[name]?.running, running.job.inputKey == key {
                executionTransition(running.job.id, to: .cancelling)
                if let runtime = controlRuntimes[running.job.id], closingControls[running.job.id] == nil {
                    closingControls[running.job.id] = Task { await runtime.close() }
                }
                running.task.cancel()
            }
            if lanes[name]?.count == 0 { lanes[name] = nil }
        }
        for (job, released) in retired {
            releaseCapacity(on: job.invocation.channel)
            let executor = self.executor
            discards[job.id] = Task {
                if let ticket = job.invocation.prepared { await executor.discard(ticket) }
                self.discardFinished(job, released: released)
            }
        }
        startResultDelivery()
    }
    private func discardFinished(_ job: Job, released: Bool) {
        discards[job.id] = nil
        guard let state = inputs[job.inputKey] else { return }
        if released { finishReleased(state) }
        state.pending -= 1
        executionTransition(job.id, to: .cancelled)
        resultLedger.complete(job.invocation, status: .cancelled, effect: .notStarted, failure: .cancelled)
        diagnostics.record(job.invocation, kind: job.kind, phase: .cancelled, effect: .notStarted)
        advance(state.mainKey)
        finalizeIfReady(job.inputKey)
        startResultDelivery()
    }

    private func finalizeIfReady(_ key: SchedulingKey) {
        guard let state = inputs[key], state.pending == 0, state.pendingDirectives == 0, state.timer == nil,
            state.finishing || state.cancelling || state.failure != nil
        else { return }
        if !state.settled {
            state.settled = true
            state.signal.yield(state.failure.map { .failure($0) } ?? .success(.completed))
            state.signal.finish()
        }
        if state.finishing || (state.cancelling && !state.retainCancelledBoundary) { inputs.removeValue(forKey: key) }
    }
}

extension ChannelScheduler {
    private func startResultDelivery() {
        guard !isShutdown, deliveryWorker == nil, resultLedger.hasPending else { return }
        deliveryWorker = Task { await self.deliverResults() }
    }

    private func deliverResults() async {
        defer { deliveryWorker = nil }
        while !Task.isCancelled, !isShutdown, resultLedger.hasPending {
            let next = resultLedger.ready()
            if let result = next, deliveryAttempt == nil {
                let pair = AsyncStream<ActionResultDelivery>.makeStream(bufferingPolicy: .bufferingOldest(1))
                let attemptID = UUID().uuidString
                deliveryAttemptID = attemptID
                deliveryAttempt = Task {
                    let outcome =
                        switch result {
                        case .started(let started): await deliverStart(started)
                        case .finished(let finished): await deliverResult(finished)
                        }
                    pair.continuation.yield(outcome)
                    pair.continuation.finish()
                    self.finishDeliveryAttempt(attemptID)
                }
                var iterator = pair.stream.makeAsyncIterator()
                let outcome = await iterator.next() ?? .closed
                resultLedger.delivered(result, outcome: outcome)
                if deliveryAttemptID == attemptID { deliveryAttempt?.cancel() }
            } else {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
    }

    private func finishDeliveryAttempt(_ id: String) {
        guard deliveryAttemptID == id else { return }
        deliveryAttempt = nil
        deliveryAttemptID = nil
        startResultDelivery()
    }
}
