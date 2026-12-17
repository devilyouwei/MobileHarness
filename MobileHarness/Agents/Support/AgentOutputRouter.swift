import Actions
import AgentCore
import Foundation
import FunctionContracts
import Gateway
import StorageTasks

/// Only the authenticated producer may supply its own services. No model field selects a target.
protocol ChannelDependenciesProviding: Sendable {
    func channelBindings(session: String) async throws -> ChannelBindings
    func recordCommand(
        _ call: ActionCall, envelope: OutputEnvelope, started: Date,
        result: Result<ActionCompletion, any Error>) async
}

/// Only the authenticated producer can explicitly supply ports for one native invocation.
protocol DirectDependenciesProviding: Sendable {
    func commitTask(_ change: TaskMutation, scope: AgentTaskScope, input: any FunctionInput) async throws
    func directDependencies(for call: NodeInvocation, scope: AgentTaskScope, inputID: String)
        -> ActionShell.Dependencies?
}

struct OwnerStateAccess: Sendable {
    let credential: @Sendable (String) async throws -> OwnerCredential
    private weak var owners: OwnerRegistry?
    private let agent: AgentID
    private let incarnation: String

    init(
        owners: OwnerRegistry, agent: AgentID, incarnation: String,
        credential: @escaping @Sendable (String) async throws -> OwnerCredential
    ) {
        self.owners = owners
        self.agent = agent
        self.incarnation = incarnation
        self.credential = credential
    }

    func invalidate<N, T>(_ key: StateKey<N, T>, session: String) async {
        await owners?.invalidateSample(
            key, for: ExecutionOwner(agent: agent, incarnation: incarnation, sessionID: session))
    }
}

protocol OwnerStateConsumer: AnyObject, Sendable {
    func bindStateAccess(_ access: OwnerStateAccess) async
    func persistence(session: String) async -> OwnerPersistence
}

public struct AgentOutputBinding: Sendable {
    public let execution: AgentExecutionPort
    public let peer: AgentPeerOutputPort

    @discardableResult
    public func route(_ envelope: OutputEnvelope) async throws -> OutputExecutionResult {
        if case .communication = envelope.output { return try await peer.send(envelope) }
        return try await execution.execute(envelope)
    }
}

private enum OutputProducerBinding {
    struct Identity: Sendable {
        let agent: AgentID
        let incarnation: String
    }
    @TaskLocal static var identity: Identity?
}

private enum OutputDispatchOwnership {
    @TaskLocal static var current: String?
}

struct AgentActionPorts: Sendable {
    let catalog: ActionCatalogSnapshot
    let owners: OwnerRegistry
    let shell: ActionShell?
    let direct: any DirectNodeExecuting & ActionExecutionManagement
}

/// Coordinates bound output identities, execution scopes, cancellation and diagnostics.
public actor AgentOutputRouter {
    private var invocationEvidence: (any InvocationEvidenceRepository)?
    public func bindInvocationEvidence(_ repository: any InvocationEvidenceRepository) throws {
        guard invocationEvidence == nil || invocationEvidence?.storageScope == repository.storageScope else {
            throw CommunicationError.invalidPayload
        }
        invocationEvidence = repository
    }
    var communications: (any AgentMessageRepository)?
    public typealias Sink = @Sendable (OutputEnvelope) async -> Void
    private var failures: [OutputFailureRecord] = []
    private var failureRevision: UInt64 = 0
    private var evictedFailures: UInt64 = 0
    private var failureObservers: [String: AsyncStream<OutputFailureSnapshot>.Continuation] = [:]
    var closed = false
    public enum ObservationError: Error { case capacityExceeded }
    public func observeFailures() throws -> AsyncStream<OutputFailureSnapshot> {
        guard failureObservers.count < 8 else { throw ObservationError.capacityExceeded }
        let id = UUID().uuidString
        let pair = AsyncStream<OutputFailureSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        pair.continuation.yield(failureSnapshot())
        if closed {
            pair.continuation.finish()
        } else {
            failureObservers[id] = pair.continuation
            pair.continuation.onTermination = { [weak self] _ in
                Task { await self?.removeFailureObserver(id) }
            }
        }
        return pair.stream
    }
    private func removeFailureObserver(_ id: String) { failureObservers.removeValue(forKey: id) }
    private func failureSnapshot() -> OutputFailureSnapshot {
        .init(revision: failureRevision, records: failures, evictedCount: evictedFailures)
    }
    private func recordFailure(_ envelope: OutputEnvelope, message: String, code: ActionExecutionFailureCode?) {
        let title: String
        switch envelope.output {
        case .nodeRequest(let call): title = call.path
        case .actionCall(let call): title = call.actionPath.description
        case .actionControl: title = "Action control"
        case .rejectedCall(let rejection): title = rejection.alias
        default: title = "Output"
        }
        recordFailure(
            .init(
                source: envelope.source, title: envelope.failure?.category.rawValue ?? title,
                message: envelope.failure?.detail ?? message, failureCode: envelope.failure?.code ?? code?.rawValue,
                inputID: envelope.inputID, diagnostic: envelope.failure,
                sessionID: envelope.sessionID, roundID: envelope.roundID))
    }

    private func recordFailure(_ record: OutputFailureRecord) {
        if failures.count == 100 {
            failures.removeFirst()
            evictedFailures &+= 1
        }
        failures.append(record)
        failureRevision &+= 1
        let snapshot = failureSnapshot()
        for observer in failureObservers.values { observer.yield(snapshot) }
    }
    private struct OutputScope: Hashable, Sendable {
        let source: AgentID
        let session: String
        let input: String
        init(_ envelope: OutputEnvelope) {
            source = envelope.source
            session = envelope.sessionID
            input = envelope.inputID
        }
    }
    private struct ProducerSession: Hashable {
        let source: AgentID
        let session: String
    }
    private struct DirectExecution {
        let scope: OutputScope
        let interruption: Bool
        let task: Task<ToolResponse?, any Error>
    }
    // Same bounded lifetime as admitted input transport; retire only at its terminal boundary.
    private var outputScopes: [OutputScope: UUID] = [:]
    private var cancelledScopes: Set<OutputScope> = []
    private var cancellingProducers: [ProducerSession: ExecutionEnd.Reason] = [:]
    private var directExecutions: [String: DirectExecution] = [:]
    private struct RoundKey: Hashable {
        let owner: ExecutionOwner
        let id: String
    }
    private struct ActiveRound: Sendable {
        let envelope: OutputEnvelope
        let handle: Round
        var admissionFailure: String?
    }
    private struct SkippedAction: Error, CustomStringConvertible {
        let description: String
    }
    private var opening: Set<RoundKey> = []
    private var openRounds: [RoundKey: ActiveRound] = [:]
    private var endingRounds: [RoundKey: (token: UUID, reason: ExecutionEnd.Reason, task: Task<Void, Error>)] = [:]
    private func isCancelled(_ scope: OutputScope) -> Bool {
        cancelledScopes.contains(scope)
            || cancellingProducers[.init(source: scope.source, session: scope.session)] != nil
    }
    private static func isCleanupCommunication(_ output: AgentOutput) -> Bool {
        guard case .communication(let call) = output,
            let task = call.message.content(as: AgentTaskSignal.self)
        else { return false }
        return task.kind == .cancel || task.kind == .result
    }
    private static func isInterruption(_ envelope: OutputEnvelope) -> Bool {
        guard envelope.inputMetadata.origin == .local, envelope.inputMetadata.source == "runtime",

            case .communication(let communication) = envelope.output,
            communication.message.content(as: AgentTaskSignal.self)?.kind == .cancel
        else { return false }
        return true
    }
    private func dispatchOwned(_ envelope: OutputEnvelope) async throws -> ToolResponse? {
        switch envelope.output {
        case .actionCall, .actionControl, .nodeRequest, .communication:
            guard directExecutions.count < 128 else { throw HarnessError.queueFull }
            let id = UUID().uuidString
            let task = Task {
                try await OutputDispatchOwnership.$current.withValue(id) {
                    try await self.dispatch(envelope)
                }
            }
            directExecutions[id] = .init(
                scope: OutputScope(envelope),
                interruption: Self.isInterruption(envelope) || Self.isCleanupCommunication(envelope.output), task: task)
            defer { directExecutions[id] = nil }
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        default: return try await dispatch(envelope)
        }
    }
    private var roundFailures: [RoundKey: String] = [:]
    private var outputResults: [OutputExecutionResult] = []
    private var evictedOutputs: UInt64 = 0
    let admission: GatewayAdmission?
    let requests: AgentPeerTransport
    nonisolated let feedback: AgentExecutionFeedbackDelivery
    let policy: CommunicationPolicy?
    let observeEvent: (@Sendable (AgentInput) async throws -> Void)?
    let observedContracts: Set<String>
    var sequences: [AgentID: UInt64] = [:]
    var emitting: [AgentID: Int] = [:]
    let manager: AgentManager
    private let shell: ActionShell?
    private let tools: ToolDispatcher?
    private let execution: (any ActionExecutionManagement)?
    private let owners: OwnerRegistry?
    private let sink: Sink
    private let lifecycleObserverID = UUID().uuidString
    private var lifecycleBound = false

    init(
        manager: AgentManager, requests: AgentPeerTransport, actions: AgentActionPorts?,
        policy: CommunicationPolicy? = nil,
        observedContracts: Set<String> = [],
        observeEvent: (@Sendable (AgentInput) async throws -> Void)? = nil,
        admission: GatewayAdmission? = nil, sink: @escaping Sink
    ) {
        self.admission = admission
        self.requests = requests
        let feedback = AgentExecutionFeedbackDelivery(manager: manager)
        self.feedback = feedback
        self.owners = actions?.owners
        self.execution = actions?.direct
        self.shell = actions?.shell
        self.tools = actions.map { ToolDispatcher(catalog: $0.catalog, executor: $0.direct, feedback: feedback) }
        self.policy = policy
        self.observedContracts = observedContracts
        self.observeEvent = observeEvent
        self.manager = manager
        self.sink = sink
    }

    private static func stateCredential(
        for owner: ExecutionOwner, consumer: (any OwnerStateConsumer)?,
        manager: isolated AgentManager, owners: OwnerRegistry
    ) async throws -> OwnerCredential {
        try manager.validate(owner.agent, incarnation: owner.incarnation, sessionID: owner.sessionID)
        let backing = await consumer?.persistence(session: owner.sessionID) ?? .init()
        // A stop during persistence lookup must win before a grant can be issued.
        try manager.validate(owner.agent, incarnation: owner.incarnation, sessionID: owner.sessionID)
        return try owners.issue(for: owner, persistence: backing)
    }

    private func bindStateAccess(_ producer: any Agent, incarnation: String) async {
        guard let owners, let consumer = producer as? any OwnerStateConsumer else { return }
        let id = producer.descriptor.id
        await consumer.bindStateAccess(
            OwnerStateAccess(owners: owners, agent: id, incarnation: incarnation) {
                [weak consumer, weak owners, weak manager] session in
                guard let consumer, let owners, let manager else { throw CommunicationError.scopeClosed }
                let owner = ExecutionOwner(agent: id, incarnation: incarnation, sessionID: session)
                return try await Self.stateCredential(for: owner, consumer: consumer, manager: manager, owners: owners)
            })
    }

    public func bindOutput(for producer: any Agent) async throws -> AgentOutputBinding {
        let id = producer.descriptor.id
        let incarnation = try await manager.outputIdentity(for: producer)
        try await bindLifecycle()
        await bindStateAccess(producer, incarnation: incarnation)
        try await requests.bindEndpoint(producer, incarnation: incarnation)
        if policy?.agents[id] != nil { try await producer.bindMessaging(try await messaging(for: id)) }
        let submit = submission(for: producer, incarnation: incarnation)
        let peer = AgentPeerOutputPort(
            submit: { try await submit($0, .protocolFeedback) },
            retireTask: { [self] terminal in
                try await retireTask(
                    terminal, owner: .init(agent: id, incarnation: incarnation, sessionID: terminal.scope.sessionID))
            },
            authorizeReceivedTask: { [manager] scope, input in
                guard scope.executor == id, scope.sessionID == input.sessionID, scope.id == input.id,
                    scope.execution == .background, scope.parentID == nil,
                    input.metadata.origin == .agent, input.metadata.source == scope.requester.rawValue,
                    let sender = input.metadata.incarnation, case .observation(let message) = input.payload,
                    let content = message.content(as: AgentTaskRequest.self), content.id == input.id,
                    content.replyTo == nil
                else { throw CommunicationError.unauthorized }
                try await manager.validate(id, incarnation: incarnation, sessionID: input.sessionID)
                let token = try await manager.grantReceivedTask(scope, sender: sender)
                return { _ = await manager.retireTask(scope.id, admissionID: token) }
            })
        return AgentOutputBinding(execution: AgentExecutionPort(consume: submit), peer: peer)
    }
    public func bindExecution(for producer: any Agent) async throws -> AgentExecutionPort {
        let incarnation = try await manager.outputIdentity(for: producer)
        try await bindLifecycle()
        await bindStateAccess(producer, incarnation: incarnation)
        return AgentExecutionPort(consume: submission(for: producer, incarnation: incarnation))
    }

    private func submission(for producer: any Agent, incarnation: String)
        -> @Sendable (OutputEnvelope, AgentExecutionMode) async throws -> OutputExecutionResult
    {
        let id = producer.descriptor.id
        let internalTools = Set(producer.descriptor.capabilities.internalTools.map(\.path))
        return {
            [self] envelope, mode in
            guard envelope.source == id else { throw CommunicationError.unauthorized }
            try await manager.validate(id, incarnation: incarnation, sessionID: envelope.sessionID)
            if mode == .direct(.caller) {
                guard case .nodeRequest = envelope.output else {
                    throw AgentExecutionPort.AdmissionError.toolCallRequired
                }
            }
            let isInternal = mode == .direct(.internalCompletion) || mode == .direct(.internalIfAvailable)
            if isInternal {
                guard envelope.roundID == nil, case .nodeRequest(let call) = envelope.output,
                    internalTools.contains(call.path)
                else { throw AgentExecutionPort.AdmissionError.internalCallRequired }
            }
            return try await AgentToolFeedbackDelivery.$returnsToCaller.withValue(
                mode != .protocolFeedback
            ) {
                try await OutputProducerBinding.$identity.withValue(.init(agent: id, incarnation: incarnation)) {
                    try await execute(envelope, busyReturnsToCaller: mode == .direct(.internalIfAvailable))
                }
            }
        }
    }

    private func sourceIdentity(_ envelope: OutputEnvelope) async throws -> String {
        if let bound = OutputProducerBinding.identity {
            guard bound.agent == envelope.source else { throw CommunicationError.unauthorized }
            try await manager.validate(bound.agent, incarnation: bound.incarnation, sessionID: envelope.sessionID)
            return bound.incarnation
        }
        return try await manager.identity(envelope.source)
    }

    private func bindLifecycle() async throws {
        guard !lifecycleBound else { return }
        let execution = self.execution
        let requests = self.requests
        try await manager.observeStops(id: lifecycleObserverID) { [weak self] agent, incarnation, terminations in
            for id in terminations { await self?.cancelTaskCalls(id) }
            await requests.retireEndpoint(agent, incarnation: incarnation)
            async let jobs = execution?.cancel(agent: agent, incarnation: incarnation)
            async let direct: Void? = self?.cancelDirectProducer(agent)
            do { try await execution?.closeResources(agent: agent, incarnation: incarnation) } catch {
                await self?.recordResourceFailure(error, source: agent)
            }
            await direct
            _ = await jobs
            await self?.retireOwners { $0.endpoint == agent.rawValue && $0.incarnation == incarnation }
        }
        lifecycleBound = true
    }

    private func recordResourceFailure(_ error: any Error, source: AgentID) {
        recordFailure(
            .init(
                source: source, title: "Resource cleanup", message: String(describing: error),
                failureCode: ActionReport.Entry.Code.cleanupUnconfirmed.rawValue))
    }

    private func cancelDirectProducer(_ agent: AgentID) async {
        cancelledScopes.formUnion(outputScopes.keys.filter { $0.source == agent })
        let selected = directExecutions.values.filter { $0.scope.source == agent }
        for execution in selected { execution.task.cancel() }
        // A handler may retire its own producer. Its enclosing transport still owns the join.
        for (id, execution) in directExecutions
        where execution.scope.source == agent
            && id != OutputDispatchOwnership.current
        {
            _ = await execution.task.result
        }
        outputScopes = outputScopes.filter { $0.key.source != agent }
        cancelledScopes = cancelledScopes.filter { $0.source != agent }
    }

    private var taskCalls: [String: [String: Task<ToolResponse?, any Error>]] = [:]
    private var taskTerminationFailures: [String: String] = [:]
    private var taskTerminationOrder: [String] = []
    private func retainTaskFailure(_ id: String, message: String) {
        if taskTerminationFailures[id] == nil {
            if taskTerminationOrder.count == 32 { taskTerminationFailures[taskTerminationOrder.removeFirst()] = nil }
            taskTerminationOrder.append(id)
        }
        taskTerminationFailures[id] = message
    }
    public func terminationFailures() -> [String: String] { taskTerminationFailures }
    func joinTaskCompletion(
        _ scope: AgentTaskScope, owner: ExecutionOwner, schedulingScopes: Set<ExecutionScope>, succeeded: Bool
    ) async throws {
        let calls = taskCalls[scope.id] ?? [:]
        if !succeeded {
            for id in schedulingScopes { await execution?.cancel(scope: id, source: .endpoint(owner)) }
            for call in calls.values { call.cancel() }
            for call in calls.values { _ = await call.result }
        }
        for id in schedulingScopes {
            do { try await execution?.finish(scope: id, source: .endpoint(owner)) } catch {
                if succeeded { throw error }
                try Task.checkCancellation()
            }
        }
        if succeeded { for call in calls.values { _ = try await call.value } }
    }

    private func retireTask(_ terminal: AgentTaskSignal, owner: ExecutionOwner) async throws {
        guard terminal.kind == .result, let status = terminal.status else { throw CommunicationError.invalidPayload }
        let scope = terminal.scope
        try terminal.validate()
        guard !closed else { throw CommunicationError.scopeClosed }
        try Task.checkCancellation()
        try await bindLifecycle()
        guard !closed else { throw CommunicationError.scopeClosed }
        guard
            let completion = try await manager.beginTaskCompletionIfPresent(
                scope, executor: owner.agent, incarnation: owner.incarnation)
        else { return }
        do {
            try await joinTaskCompletion(
                scope, owner: completion.owner, schedulingScopes: completion.schedulingScopes,
                succeeded: status == .succeeded)
            if await manager.retireTask(scope.id, admissionID: completion.admissionID) {
                await requests.recordTaskRetirement(terminal, owner: owner)
            }
        } catch {
            await failTaskCompletion(
                scope, owner: owner, reason: String(describing: error), admissionID: completion.admissionID)
            throw error
        }
    }

    private func failTaskCompletion(
        _ scope: AgentTaskScope, owner: ExecutionOwner, reason: String, admissionID: String? = nil
    ) async {
        do {
            let scopes = try await manager.failTask(
                scope, executor: owner.agent, incarnation: owner.incarnation, reason: reason, admissionID: admissionID)
            for id in scopes { await execution?.cancel(scope: id, source: .endpoint(owner)) }
            await cancelTaskCalls(scope.id)
            retainTaskFailure(scope.id, message: reason)
        } catch CommunicationError.scopeClosed {
            // Concurrent lifecycle retirement already owns joined cleanup.
        } catch CommunicationError.staleIncarnation {
            // The stopped owner's cleanup carries its captured recipient incarnation.
        } catch {
            retainTaskFailure(
                scope.id, message: "Task completion cleanup rejected: " + String(String(describing: error).prefix(512)))
        }
    }
    private func cancelTaskCalls(_ taskID: String) async {
        let calls = taskCalls.removeValue(forKey: taskID) ?? [:]
        for call in calls.values { call.cancel() }
        for call in calls.values { _ = await call.result }
    }
    private func executionOwner(_ envelope: OutputEnvelope) async throws -> ExecutionOwner {
        try await bindLifecycle()
        let identity = try await sourceIdentity(envelope)
        try await manager.validate(envelope.source, incarnation: identity, sessionID: envelope.sessionID)
        if let scope = envelope.taskScope, envelope.output.terminalReason == nil {
            try await manager.validateTaskInput(scope, agent: envelope.source)
        }
        return ExecutionOwner(agent: envelope.source, incarnation: identity, sessionID: envelope.sessionID)
    }

    public func resourceControl(for source: AgentID, sessionID: String) async throws -> ResourceControl {
        try await bindLifecycle()
        let owner = ExecutionOwner(agent: source, incarnation: try await manager.identity(source), sessionID: sessionID)
        try await manager.validate(source, incarnation: owner.incarnation, sessionID: sessionID)
        let manager = self.manager
        guard let execution else { throw ActionSchedulingError.unavailable }
        return ResourceControl(
            acquire: { ids, duration in
                try await manager.validate(source, incarnation: owner.incarnation, sessionID: sessionID)
                let lease = try await execution.acquireLease(resources: ids, owner: owner, duration: duration)
                do {
                    try Task.checkCancellation()
                    try await manager.validate(source, incarnation: owner.incarnation, sessionID: sessionID)
                    return lease
                } catch let primary {
                    do { try await execution.releaseLease(lease, owner: owner) } catch {
                        throw NativeCleanupFailure(errors: [primary, error])
                    }
                    throw primary
                }
            },
            renew: { lease, duration in
                try await manager.validate(source, incarnation: owner.incarnation, sessionID: sessionID)
                return try await execution.renewLease(lease, owner: owner, duration: duration)
            },
            release: { lease in try await execution.releaseLease(lease, owner: owner) })
    }

    /// Trusted host interruption can preempt a round seal waiting for playback completion.
    public func cancelCalls(for producer: any Agent, sessionID: String, interruptionID: String? = nil) async throws {
        guard !closed else { throw CommunicationError.scopeClosed }
        let id = producer.descriptor.id
        let incarnation = try await manager.outputIdentity(for: producer)
        try await manager.validate(id, incarnation: incarnation, sessionID: sessionID)
        let producer = ProducerSession(source: id, session: sessionID)
        guard cancellingProducers[producer] == nil else { throw HarnessError.invalidTransition }
        let reason: ExecutionEnd.Reason = interruptionID == nil ? .cancelled : .interrupted
        cancellingProducers[producer] = reason
        cancelledScopes.formUnion(outputScopes.keys.filter { $0.source == id && $0.session == sessionID })
        let owner = ExecutionOwner(agent: id, incarnation: incarnation, sessionID: sessionID)
        let rounds = openRounds.filter { $0.key.owner == owner }.values.map(\.envelope)
        let ending = endingRounds.filter { key, _ in
            key.owner == owner && openRounds[key] == nil
        }.values
        async let started: Void = publishInterruptionStart(interruptionID, owner: owner)
        let direct = directExecutions.values.filter {
            $0.scope.source == id && $0.scope.session == sessionID && !$0.interruption
        }
        for execution in direct { execution.task.cancel() }
        async let scheduled = execution?.cancel(agent: id, incarnation: incarnation, sessionID: sessionID)
        var failure: String?
        for execution in direct {
            switch await execution.task.result {
            case .success(let result) where result?.completion?.cleanupConfirmed == false:
                failure = result?.value ?? "Direct execution cleanup was not confirmed"
            case .failure(let error as NativeCleanupFailure):
                failure = String(describing: error)
            default: break
            }
        }
        if await scheduled == false { failure = failure ?? "Scheduled Action cleanup was not confirmed" }
        await retireOwners { $0 == owner }
        do { try await started } catch { failure = String(describing: error) }
        for transition in ending {
            do { try await transition.task.value } catch { failure = String(describing: error) }
        }
        for envelope in rounds {
            guard let round = envelope.roundID else { continue }
            do {
                try await closeRound(round, envelope: envelope, owner: owner, reason: reason)
            } catch {
                failure = String(describing: error)
            }
        }
        cancellingProducers[producer] = nil
        if let interruptionID {
            try await feedback.deliverExecutionFeedback(
                .interruptionFinished(
                    .init(id: interruptionID, reason: .interrupted, cleanupConfirmed: failure == nil, failure: failure)),
                owner: owner, causality: .root(id: interruptionID))
        }
        if let failure { throw NativeCleanupFailure(errors: [AgentExecutionCleanupError(reason: failure)]) }
    }

    private struct AgentExecutionCleanupError: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    private func publishInterruptionStart(_ id: String?, owner: ExecutionOwner) async throws {
        guard let id else { return }
        try await feedback.deliverExecutionFeedback(.interruptionStarted(id), owner: owner, causality: .root(id: id))
    }

    private func closeRound(
        _ id: String, envelope: OutputEnvelope, owner: ExecutionOwner, reason: ExecutionEnd.Reason
    ) async throws {
        let key = RoundKey(owner: owner, id: id)
        if let ending = endingRounds[key] {
            guard reason != .completed, ending.reason == .completed, openRounds[key] != nil else {
                return try await ending.task.value
            }
            ending.task.cancel()
            endingRounds[key] = nil
        }
        guard let active = openRounds[key] else { return }
        guard active.handle.inputID == envelope.inputID else { throw CommunicationError.invalidPayload }
        if reason == .completed, isCancelled(OutputScope(envelope)) { throw CancellationError() }
        let token = UUID()
        let task = Task {
            let recorded = roundFailures.removeValue(forKey: key)
            var failure = active.admissionFailure ?? recorded
            var cleanupConfirmed = true
            var actions: [ActionResult]
            if reason == .completed && active.admissionFailure == nil {
                do {
                    let settlement = try await active.handle.end()
                    actions = try await settlement.results().executions.map(\.agentValue)
                } catch {
                    failure = failure ?? String(describing: error)
                    cleanupConfirmed = false
                    actions = active.handle.completedExecutions.map(\.agentValue)
                }
            } else {
                // Release the round boundary retained during endpoint/session interruption.
                do {
                    try await active.handle.cancel()
                } catch {
                    cleanupConfirmed = false
                    failure = [failure, String(describing: error)].compactMap { $0 }.joined(separator: "; ")
                }
                actions = active.handle.completedExecutions.map(\.agentValue)
            }
            if reason == .completed, Task.isCancelled || isCancelled(OutputScope(envelope)) { return }
            guard openRounds.removeValue(forKey: key) != nil else { return }
            let causality = ExecutionCausality(envelope: envelope)
            let end = ExecutionEnd(
                id: id, reason: reason == .completed && failure != nil ? .failed : reason,
                cleanupConfirmed: cleanupConfirmed, failure: failure)
            try await feedback.deliverExecutionFeedback(
                .roundFinished(end), owner: owner, causality: causality, roundActions: actions)
            if !cleanupConfirmed {
                throw AgentExecutionCleanupError(reason: failure ?? "Round cleanup unconfirmed")
            }
        }
        endingRounds[key] = (token, reason, task)
        defer { if endingRounds[key]?.token == token { endingRounds[key] = nil } }
        try await task.value
    }

    public func cancel(sessionID: String) async throws {
        cancelledScopes.formUnion(outputScopes.keys.filter { $0.session == sessionID })
        let direct = directExecutions.values.filter { $0.scope.session == sessionID }
        for execution in direct { execution.task.cancel() }
        async let cancelled: Void? = execution?.cancel(sessionID: sessionID)
        async let cleanup: Void? = execution?.closeResources(sessionID: sessionID)
        for execution in direct { _ = await execution.task.result }
        _ = await cancelled
        await retireOwners { $0.sessionID == sessionID }
        _ = try await cleanup
    }

    private func retireOwners(where matches: @Sendable (ExecutionOwner) -> Bool) async {
        guard let revoked = owners?.retire(where: matches), !revoked.isEmpty else { return }
        await shell?.retire(revoked)
    }

    private func retireChannels(closeResources: Bool) async {
        guard let execution else { return }
        for descriptor in await manager.descriptors() {
            let id = descriptor.id
            guard let identity = try? await manager.identity(id) else { continue }
            await execution.cancel(agent: id, incarnation: identity)
            await retireOwners { $0.endpoint == id.rawValue && $0.incarnation == identity }
            if closeResources {
                do { try await execution.closeResources(agent: id, incarnation: identity) } catch {
                    recordResourceFailure(error, source: id)
                }
            }
        }
    }

    func suspend() async {
        let direct = directExecutions.values.filter { !$0.interruption }
        for execution in direct { execution.task.cancel() }
        await retireChannels(closeResources: false)
        async let publications: Void = requests.suspend()
        for execution in direct { _ = await execution.task.result }
        await publications
    }

    public func shutdown() async {
        closed = true
        let direct = Array(directExecutions.values)
        for execution in direct { execution.task.cancel() }
        for execution in direct { _ = await execution.task.result }
        outputScopes.removeAll()
        cancelledScopes.removeAll()
        for ending in endingRounds.values { ending.task.cancel() }
        for ending in Array(endingRounds.values) { _ = await ending.task.result }
        endingRounds.removeAll()
        openRounds.removeAll()
        roundFailures.removeAll()
        await retireChannels(closeResources: true)
        for observer in failureObservers.values { observer.finish() }
        failureObservers.removeAll()
        await feedback.close()
        await requests.shutdown()
        await manager.removeStopObserver(lifecycleObserverID)
    }

    private func captureInvocation(_ envelope: OutputEnvelope) async throws -> ActionInvocationSnapshot? {
        let request: FunctionRequest
        switch envelope.output {
        case .actionCall(let call): request = call.functionRequest
        case .nodeRequest(let call):
            request = call.functionRequest
        default: return nil
        }
        guard request.actionPath.isValid else { return nil }
        let snapshot = try ActionInvocationSnapshot(request)
        if snapshot.encodedBytes <= ActionInvocationSnapshot.inlineBytes { return snapshot }
        guard let invocationEvidence else { throw ActionInvocationSnapshot.InvalidSnapshot.missingArchive }
        _ = try await sourceIdentity(envelope)
        let reference = UUID().uuidString
        try await invocationEvidence.archiveInvocationEvidence(
            reference, ownerContext: envelope.inputID, data: JSONEncoder().encode(snapshot))
        return try snapshot.archived(at: reference)
    }

    /// Production consumers isolate ordinary output failures; explicit cancellation still joins cleanup.
    private func checkAdmission(_ output: AgentOutput) throws {
        guard !closed else { throw CommunicationError.scopeClosed }
        switch output {
        case .communication:
            if !Self.isCleanupCommunication(output) { try admission?.check() }
        case .control, .rejectedCall: break
        case .nodeRequest:
            guard tools != nil, owners != nil else { throw ActionSchedulingError.unavailable }
        case .actionCall, .actionControl, .roundStarted, .actionsSubmitted, .roundFinished, .roundAborted:
            guard shell != nil else { throw ActionSchedulingError.unavailable }
        }
    }

    private func recordRoundFailure(
        _ failure: String, code: ActionExecutionFailureCode?, envelope: OutputEnvelope, roundID: String
    ) async throws {
        // Keep the local output failure even if the producer has already retired.
        guard let incarnation = try? await sourceIdentity(envelope) else { return }
        let key = RoundKey(
            owner: .init(agent: envelope.source, incarnation: incarnation, sessionID: envelope.sessionID), id: roundID)
        guard openRounds[key] != nil || envelope.callID != nil else { return }
        guard roundFailures.count < 128 || roundFailures[key] != nil else { throw HarnessError.queueFull }
        if code == .deliveryFailed {
            roundFailures[key] = failure
        } else if let callID = envelope.callID {
            do {
                let owner = try await executionOwner(envelope)
                switch envelope.output {
                case .actionCall(let call):
                    let cancelled = code == .cancelled
                    let report = try ActionReport(entries: [
                        .init(
                            path: call.actionPath.description, status: cancelled ? .cancelled : .failed,
                            code: cancelled ? .cancelled : .handlerFailed,
                            details: ["failureDescription": failure])
                    ])
                    let receipt = ActionResult(
                        executionID: nil, owner: owner, path: call.actionPath,
                        causality: ExecutionCausality(envelope: envelope),
                        status: cancelled ? .cancelled : .failed, effect: .notStarted,
                        completion: .report(report.agentValue),
                        failure: cancelled ? .cancelled : .handlerFailed,
                        callID: callID,
                        roundID: roundID, invocation: envelope.invocation)
                    guard await feedback.deliverActionResult(receipt) == .accepted else {
                        throw CommunicationError.scopeClosed
                    }
                case .nodeRequest where !AgentToolFeedbackDelivery.returnsToCaller:
                    try await feedback.deliverToolResult(
                        .init(
                            callID: callID, value: failure, isError: true,
                            failureCode: code?.rawValue ?? "handlerFailed", roundID: roundID,
                            invocation: envelope.invocation), owner: owner,
                        envelope: envelope)
                default: break
                }
            } catch {
                try Task.checkCancellation()
                roundFailures[key] = "Execution feedback failed: \(error)"
            }
        } else if case .rejectedCall = envelope.output {
            // Parser-local rejections are already terminal observations in the Agent.
        } else {
            roundFailures[key] = failure
        }
    }

    @discardableResult
    public func execute(_ submitted: OutputEnvelope) async throws -> OutputExecutionResult {
        return try await execute(submitted, busyReturnsToCaller: false)
    }

    private func execute(_ submitted: OutputEnvelope, busyReturnsToCaller: Bool) async throws -> OutputExecutionResult {
        var envelope = submitted
        try checkAdmission(envelope.output)
        let failure: String?
        var code: ActionExecutionFailureCode?
        var tool: ToolResponse?
        var unconfirmedActionAdmission = false
        var skipped = false
        let scope = OutputScope(envelope)
        let terminal = envelope.output.terminalReason != nil
        defer {
            if terminal {
                outputScopes[scope] = nil
                cancelledScopes.remove(scope)
            }
        }
        do {
            if !terminal {
                guard !isCancelled(scope) || Self.isInterruption(envelope)
                else { throw CancellationError() }
                let tracksAction: Bool
                if case .actionCall = envelope.output { tracksAction = true } else { tracksAction = false }
                if envelope.roundID != nil || tracksAction {
                    if outputScopes[scope] == nil {
                        guard outputScopes.count < 128 else { throw HarnessError.queueFull }
                        outputScopes[scope] = UUID()
                    }
                }
            }
            let generation = outputScopes[scope]
            envelope.invocation = try await captureInvocation(envelope)
            if case .actionCall = envelope.output {
                guard generation == outputScopes[scope], !isCancelled(scope) else { throw CancellationError() }
            }
            tool = try await dispatchOwned(envelope)
            failure = tool?.deliveryFailure
            code = failure == nil ? nil : .deliveryFailed
        } catch {
            try Task.checkCancellation()
            if error is CancellationError {
                if isCancelled(scope) { throw error }
                switch envelope.output {
                case .actionsSubmitted, .roundFinished: throw error
                default: break
                }
            }
            if error is SkippedAction {
                skipped = true
                code = .cancelled
            } else if error as? SignalTransportError == .expired {
                code = .deliveryFailed
                if case .actionCall = envelope.output { unconfirmedActionAdmission = true }
            } else if error is CancellationError || ActionReport.failureReport(for: error).isCancellationOnly {
                code = .cancelled
            } else if let producer = error as? any ActionExecutionFailureProviding {
                code = producer.executionFailureCode
            } else if let producer = error as? any ActionReportFailureProviding {
                code = .init(rawValue: producer.actionExecutionFailure.rawValue)
            } else if error as? CommunicationError == .unauthorized {
                code = .permissionDenied
            } else if let harness = error as? HarnessError,
                [HarnessError.forbiddenOutput, .forbiddenFunction, .forbiddenTool].contains(harness)
            {
                code = .permissionDenied
            } else {
                code = .handlerFailed
            }
            failure = String(
                ((error as? any LocalizedError)?.errorDescription ?? String(describing: error)).prefix(512))
        }
        if let roundID = envelope.roundID, let failure, !unconfirmedActionAdmission, !isCancelled(scope) {
            try await recordRoundFailure(failure, code: code, envelope: envelope, roundID: roundID)
        }
        let result = OutputExecutionResult(
            source: envelope.source, inputID: envelope.inputID,
            sequence: envelope.sequence, tool: tool, failure: failure, failureCode: code,
            invocation: envelope.invocation)
        let retained = result.invocation?.retainedBytes ?? 0
        while !outputResults.isEmpty
            && (outputResults.count >= 256
                || outputResults.reduce(0, { $0 + ($1.invocation?.retainedBytes ?? 0) }) + retained > 32 * 1024 * 1024)
        {
            outputResults.removeFirst()
            evictedOutputs += 1
        }
        outputResults.append(result)
        if result.isError && !skipped && !(busyReturnsToCaller && result.isResourceBusy) {
            let reasons = [tool?.isError == true ? tool?.value : nil, failure].compactMap { $0 }
            recordFailure(
                envelope, message: reasons.isEmpty ? "Execution failed" : reasons.joined(separator: "\n"),
                code: code ?? tool?.failureCode)
        }
        try Task.checkCancellation()
        return result
    }
    public func executionResults(source: AgentID? = nil, inputID: String? = nil) async -> OutputExecutionSnapshot {
        let snapshot =
            await execution?.executionSnapshot()
            ?? ActionExecutionSnapshot(revision: 0, records: [], evictedCount: 0)
        let matchingOutputs = outputResults.filter {
            (source == nil || $0.source == source) && (inputID == nil || $0.inputID == inputID)
        }
        let matchingActions = snapshot.records.filter {
            (source == nil || $0.source == source?.rawValue) && (inputID == nil || $0.inputID == inputID)
        }
        return OutputExecutionSnapshot(
            outputs: matchingOutputs,
            actions: ActionExecutionSnapshot(
                revision: snapshot.revision, records: matchingActions, evictedCount: snapshot.evictedCount),
            evictedOutputs: evictedOutputs)
    }

    private func invalidateSchedule(_ envelope: OutputEnvelope, owner: ExecutionOwner, cause: any Error) async {
        // An interrupt already owns endpoint cancellation and the terminal receipt.
        if cause is CancellationError, isCancelled(OutputScope(envelope)) { return }
        if let id = envelope.roundID {
            let key = RoundKey(owner: owner, id: id)
            guard openRounds[key]?.handle.inputID == envelope.inputID, openRounds[key]?.admissionFailure == nil else {
                return
            }
            // Fence the ordered producer before yielding to cancellation. Round closure joins cleanup.
            openRounds[key]?.admissionFailure = String(String(describing: cause).prefix(512))
        }
        await execution?.cancel(scope: envelope.schedulingScope, source: .endpoint(owner))
    }

    /// Admission is not playback completion. The terminal control joins accepted actions.
    @discardableResult
    public func dispatch(_ envelope: OutputEnvelope) async throws -> ToolResponse? {
        try checkAdmission(envelope.output)
        var toolResult: ToolResponse?
        try Task.checkCancellation()
        let identity = try await sourceIdentity(envelope)
        try await manager.validate(envelope.source, incarnation: identity, sessionID: envelope.sessionID)
        let owner = ExecutionOwner(agent: envelope.source, incarnation: identity, sessionID: envelope.sessionID)
        let producer = try await manager.agent(envelope.source)
        let descriptor = producer.descriptor
        let dependencySource = producer as? any ChannelDependenciesProviding
        if let id = envelope.roundID, let round = openRounds[RoundKey(owner: owner, id: id)] {
            guard round.handle.inputID == envelope.inputID else { throw CommunicationError.invalidPayload }
            if case .actionCall = envelope.output, let failure = round.admissionFailure {
                throw SkippedAction(description: failure)
            }
        }
        try Task.checkCancellation()
        do {
            var validationDescriptor = descriptor
            var allowContext = false
            switch envelope.output {
            case .actionCall, .nodeRequest:
                if let roundID = envelope.roundID,
                    let effective = try await producer.effectiveCapabilities(for: roundID)
                {
                    allowContext = dependencySource != nil && openRounds[RoundKey(owner: owner, id: roundID)] != nil
                    validationDescriptor = AgentDescriptor(
                        category: descriptor.category,
                        id: descriptor.id, name: descriptor.name, version: descriptor.version,
                        inputs: descriptor.inputs, outputs: descriptor.outputs, capabilities: effective)
                }
            default: break
            }
            try OutputValidator.validate(envelope.output, descriptor: validationDescriptor, allowContext: allowContext)
        } catch {
            // Only a rejected Action can invalidate the scheduled scope (for example, a paired opening).
            if case .actionCall = envelope.output {
                await invalidateSchedule(envelope, owner: owner, cause: error)
            }
            throw error
        }
        try checkAdmission(envelope.output)
        if let access = envelope.executionAttachment as? AgentPromptRegistry.ModelAccess {
            guard let id = envelope.roundID,
                openRounds[RoundKey(owner: owner, id: id)]?.handle.inputID == envelope.inputID
            else { throw CancellationError() }
            try access.apply(owner: owner, grants: descriptor.capabilities)
        }
        switch envelope.output {
        case .rejectedCall(let rejection):
            guard rejection.kind == .tool else { throw rejection }
            return ToolResponse(
                callID: rejection.callID ?? UUID().uuidString,
                value: "\(rejection.reason): \(rejection.alias)", isError: true,
                failureCode: rejection.reason == .invalidParameters ? .invalidArguments : .unknownTool)
        case .communication(let call):
            try await bindLifecycle()
            let owner = ExecutionOwner(
                agent: envelope.source, incarnation: try await sourceIdentity(envelope), sessionID: envelope.sessionID)
            try await manager.validate(owner.agent, incarnation: owner.incarnation, sessionID: owner.sessionID)
            let report: DeliveryReport
            do {
                report = try await emit(
                    call.message,
                    parent: AgentInput(
                        id: envelope.inputID,
                        sessionID: envelope.sessionID, payload: .observation(call.message),
                        metadata: envelope.inputMetadata, turn: envelope.turn), source: envelope.source,
                    incarnation: owner.incarnation, target: call.target, messageID: call.id)
            } catch is CancellationError {
                if let task = call.message.content(as: AgentTaskSignal.self) {
                    if task.kind == .result {
                        await failTaskCompletion(
                            task.scope, owner: owner, reason: "Final task report cancelled")
                    }
                }
                throw CancellationError()
            } catch {
                if let task = call.message.content(as: AgentTaskSignal.self) {
                    if task.kind == .result {
                        await failTaskCompletion(task.scope, owner: owner, reason: String(describing: error))
                    }
                }
                report = DeliveryReport(
                    rejected: call.target.map { [$0: String(describing: error)] } ?? [:],
                    failure: String(describing: error))
            }
            guard report.failure == nil, report.rejected.isEmpty else { throw CommunicationError.unavailableTarget }

        case .actionCall(let token):
            guard descriptor.executionContracts.contains(ExecutionFeedback.contract), let id = envelope.roundID else {
                throw HarnessError.forbiddenOutput
            }
            let key = RoundKey(owner: owner, id: id)
            guard let active = openRounds[key], active.handle.inputID == envelope.inputID else {
                throw CancellationError()
            }
            do {
                try Task.checkCancellation()
                if let scope = envelope.taskScope {
                    try await manager.registerExecution(envelope.schedulingScope, scope: scope, agent: envelope.source)
                }
                try Task.checkCancellation()
                guard !isCancelled(OutputScope(envelope)), openRounds[key] != nil else { throw CancellationError() }
                let started = Date()
                if let result = try await active.handle.push(
                    ScheduledAction(envelope: envelope, owner: owner, feedback: .terminal))
                {
                    await dependencySource?.recordCommand(token, envelope: envelope, started: started, result: result)
                }
            } catch {
                // Invocation/availability failures reject only this call. Lifecycle and
                // structural scheduling failures still close the owning Action tree.
                if token.scope != nil || error is ActionSchedulingError || Task.isCancelled
                    || error is CommunicationError
                {
                    await invalidateSchedule(envelope, owner: owner, cause: error)
                }
                throw error
            }
        case .actionControl(let control):
            guard envelope.roundID == nil else {
                throw CommunicationError.unauthorized
            }
            let owner = try await executionOwner(envelope)
            guard let shell else { throw ActionSchedulingError.unavailable }
            if let receipt = try await shell.engine.control(control, owner: owner) {
                try await feedback.deliverExecutionFeedback(
                    .actionControlReceipt(receipt), owner: owner, causality: ExecutionCausality(envelope: envelope))
            }
        case .nodeRequest(let call):
            guard let tools else { throw ActionSchedulingError.unavailable }
            let owner = try await executionOwner(envelope)
            if let round = envelope.roundID, descriptor.executionContracts.contains(ExecutionFeedback.contract) {
                let key = RoundKey(owner: owner, id: round)
                guard let active = openRounds[key], active.handle.inputID == envelope.inputID,
                    endingRounds[key] == nil
                else { throw CancellationError() }
            }
            guard let owners else { throw ActionSchedulingError.unavailable }
            let credential = try await Self.stateCredential(
                for: owner, consumer: producer as? any OwnerStateConsumer,
                manager: manager, owners: owners)
            if let scope = envelope.taskScope {
                guard taskCalls.count < 32 || taskCalls[scope.id] != nil,
                    taskCalls[scope.id, default: [:]].count < 16
                else { throw CommunicationError.capacityExceeded }
                let dependencies = (producer as? any DirectDependenciesProviding)?
                    .directDependencies(for: call, scope: scope, inputID: envelope.inputID)
                let taskCommit: (@Sendable (TaskMutation, any FunctionInput) async throws -> Void)?
                if let provider = producer as? any DirectDependenciesProviding {
                    taskCommit = { change, input in try await provider.commitTask(change, scope: scope, input: input) }
                } else {
                    taskCommit = nil
                }
                let execution = Task {
                    try await tools.dispatch(
                        call, envelope: envelope, owner: owner, dependencies: dependencies?.bindDirect(),
                        credential: credential, task: taskCommit)
                }
                taskCalls[scope.id, default: [:]][call.id] = execution
                defer {
                    taskCalls[scope.id]?[call.id] = nil
                    if taskCalls[scope.id]?.isEmpty == true { taskCalls[scope.id] = nil }
                }
                toolResult = try await withTaskCancellationHandler {
                    try await execution.value
                } onCancel: {
                    execution.cancel()
                }
            } else {
                toolResult = try await tools.dispatch(call, envelope: envelope, owner: owner, credential: credential)
            }
        case .actionsSubmitted(let id):
            let owner = try await executionOwner(envelope)
            let key = RoundKey(owner: owner, id: id)
            guard envelope.roundID == id, let active = openRounds[key], active.handle.inputID == envelope.inputID,
                !isCancelled(OutputScope(envelope))
            else { throw CancellationError() }
            guard active.admissionFailure == nil else { return nil }
            _ = try await active.handle.end()
            guard openRounds[key] != nil, !isCancelled(OutputScope(envelope)) else { throw CancellationError() }
        case .roundStarted(let id):
            guard id == envelope.roundID, descriptor.executionContracts.contains(ExecutionFeedback.contract)
            else { throw CommunicationError.invalidPayload }
            let owner = try await executionOwner(envelope)
            let key = RoundKey(owner: owner, id: id)
            guard openRounds[key] == nil, endingRounds[key] == nil, openRounds.count + opening.count < 128,
                opening.insert(key).inserted
            else { throw HarnessError.queueFull }
            defer { opening.remove(key) }
            guard !isCancelled(OutputScope(envelope)) else { throw CancellationError() }
            do {
                guard let shell, let owners else { throw ActionSchedulingError.unavailable }
                let bindings =
                    try await dependencySource?.channelBindings(session: owner.sessionID) ?? ChannelBindings()
                let credential = try await Self.stateCredential(
                    for: owner, consumer: producer as? any OwnerStateConsumer,
                    manager: manager, owners: owners)
                let rootID = try await manager.acquireRootChannel(for: owner, execution: shell.engine)
                let channel = try await shell.install(credential: credential, id: rootID, bindings: bindings)
                let handle = try await channel.start(
                    roundID: id, context: envelope.executionContext,
                    batchID: ExecutionScope.batchID(forRound: id))
                guard !closed, !isCancelled(OutputScope(envelope)) else {
                    try await handle.cancel()
                    throw CancellationError()
                }
                openRounds[key] = ActiveRound(envelope: envelope, handle: handle)
                try await feedback.deliverExecutionFeedback(
                    .roundStarted(id), owner: owner, causality: ExecutionCausality(envelope: envelope))
            } catch {
                var primary = error
                if let active = openRounds.removeValue(forKey: key) {
                    do { try await active.handle.cancel() } catch {
                        primary = NativeCleanupFailure(errors: [primary, error])
                    }
                }
                let terminal = ExecutionEnd(
                    id: id, reason: primary is CancellationError ? .cancelled : .failed,
                    failure: String(describing: primary))
                try await feedback.deliverExecutionFeedback(
                    .roundFinished(terminal), owner: owner, causality: ExecutionCausality(envelope: envelope))
                throw primary
            }
        case .roundFinished(let roundID):
            guard envelope.roundID == roundID
            else {
                throw CommunicationError.invalidPayload
            }
            let owner = try await executionOwner(envelope)
            try await closeRound(roundID, envelope: envelope, owner: owner, reason: .completed)
        case .roundAborted(let id, let failure):
            guard descriptor.executionContracts.contains(ExecutionFeedback.contract), envelope.roundID == id else {
                throw CommunicationError.invalidPayload
            }
            let key = RoundKey(owner: owner, id: id)
            guard openRounds[key] != nil else { throw CommunicationError.scopeClosed }
            if let failure { roundFailures[key] = String(failure.prefix(512)) }
            try await closeRound(id, envelope: envelope, owner: owner, reason: .failed)
            return nil
        case .control(let value):
            if value.hasPrefix("agent.historyError:") { throw OutputRecordingError(description: value) }
            guard let reason = envelope.output.terminalReason else { break }
            if reason == .completed {
                do {
                    try await execution?.finish(scope: envelope.schedulingScope, source: .endpoint(owner))
                } catch {
                    await execution?.cancel(scope: envelope.schedulingScope, source: .endpoint(owner))
                    throw error
                }
                break
            }
            if reason == .failed { recordFailure(envelope, message: value, code: nil) }
            if let roundID = envelope.roundID, openRounds[RoundKey(owner: owner, id: roundID)] != nil {
                let scope = OutputScope(envelope)
                let producer = ProducerSession(source: scope.source, session: scope.session)
                cancelledScopes.insert(scope)
                try await closeRound(
                    roundID, envelope: envelope, owner: executionOwner(envelope),
                    reason: cancellingProducers[producer] ?? reason)
            } else if let roundID = envelope.roundID, let ending = endingRounds[RoundKey(owner: owner, id: roundID)] {
                try await ending.task.value
            } else {
                await execution?.cancel(scope: envelope.schedulingScope, source: .endpoint(owner))
            }
        }
        if Task.isCancelled, toolResult?.completion?.hasExecutionFailure == true { return toolResult }
        try Task.checkCancellation()
        await sink(envelope)
        return toolResult
    }
}
