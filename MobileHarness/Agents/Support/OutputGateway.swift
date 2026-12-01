import AgentCore
import Foundation
import FunctionContracts
import Gateway
import StorageTasks

private enum GatewayOutputMode: Sendable {
    case protocolFeedback, returningFeedback, directReturn, internalCompletion, internalIfAvailable
}

/// A producer-bound port; the source cannot select or replace its registration identity.
public struct GatewayOutputConsumer: Sendable {
    public enum AdmissionError: Error, Equatable, CustomStringConvertible, LocalizedError {
        case returningFeedbackRequired, internalCallRequired
        public var description: String {
            switch self {
            case .returningFeedbackRequired: "Call requires returning feedback"
            case .internalCallRequired: "Internal completion requires a declared internal tool outside a model round"
            }
        }
        public var errorDescription: String? { description }
    }
    private let consume: @Sendable (OutputEnvelope, GatewayOutputMode) async throws -> OutputExecutionResult
    let retireTask: @Sendable (AgentTaskSignal) async throws -> Void
    let authorizeReceivedTask: @Sendable (AgentTaskScope, AgentInput) async throws -> (@Sendable () async -> Void)
    fileprivate init(
        consume: @escaping @Sendable (OutputEnvelope, GatewayOutputMode) async throws -> OutputExecutionResult,
        retireTask: @escaping @Sendable (AgentTaskSignal) async throws -> Void,
        authorizeReceivedTask:
            @escaping @Sendable (AgentTaskScope, AgentInput) async throws -> (
                @Sendable () async -> Void
            )
    ) {
        self.consume = consume
        self.retireTask = retireTask
        self.authorizeReceivedTask = authorizeReceivedTask
    }
    @discardableResult public func execute(_ envelope: OutputEnvelope) async throws -> OutputExecutionResult {
        try await consume(envelope, .protocolFeedback)
    }
    @discardableResult public func executeReturning(_ envelope: OutputEnvelope) async throws -> OutputExecutionResult {
        try await consume(envelope, .returningFeedback)
    }
    /// The caller consumes the native result; no ToolResult enters the Agent inbox.
    @discardableResult public func callTool(_ envelope: OutputEnvelope) async throws -> OutputExecutionResult {
        try await consume(envelope, .directReturn)
    }
    /// Gateway-authorized runtime presentation. Completion belongs to the caller, not the Agent inbox.
    @discardableResult public func callInternalTool(_ envelope: OutputEnvelope, ifAvailable: Bool = false) async throws
        -> OutputExecutionResult
    {
        try await consume(envelope, ifAvailable ? .internalIfAvailable : .internalCompletion)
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

/// Agents-side adapter for outgoing internal Signals: Agent–Action invocations and Agent–Agent messages. Validates, routes and dispatches output while preserving the existing execution contract.
public actor OutputGateway {
    private var communications: (any AgentMessageRepository)?
    public func bindCommunications(_ repository: any AgentMessageRepository) throws {
        if let communications {
            guard communications.storageScope == repository.storageScope else {
                throw CommunicationError.invalidPayload
            }
            return
        }
        communications = repository
    }
    public typealias Sink = @Sendable (OutputEnvelope) async -> Void
    private var failures: [OutputFailureRecord] = []
    private var failureRevision: UInt64 = 0
    private var evictedFailures: UInt64 = 0
    private var failureObservers: [String: AsyncStream<OutputFailureSnapshot>.Continuation] = [:]
    private var closed = false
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
        case .toolCall(let call): title = call.toolPath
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
    private var openRounds: [RoundKey: OutputEnvelope] = [:]
    private var endingRounds: [RoundKey: (token: UUID, reason: ExecutionEnd.Reason, task: Task<Void, Error>)] = [:]
    private func isCancelled(_ scope: OutputScope) -> Bool {
        cancelledScopes.contains(scope)
            || cancellingProducers[.init(source: scope.source, session: scope.session)] != nil
    }
    private static func isTerminal(_ output: AgentOutput) -> Bool {
        if case .control(let value) = output {
            return value == "agent.finished" || value == "assistant.finished" || value == "agent.cancelled"
                || value.hasPrefix("agent.error:") || value.hasPrefix("assistant.error:")
        }
        return false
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
        case .actionCall, .actionControl, .toolCall, .communication:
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
    private var branchSettlements: [RoundKey: [CallLane: ExecutionSettlement]] = [:]
    private var roundFailures: [RoundKey: String] = [:]
    private var outputResults: [OutputExecutionResult] = []
    private var evictedOutputs: UInt64 = 0
    private let admission: GatewayAdmission?
    private let requests: InputGateway
    private let policy: CommunicationPolicy?
    private let observeEvent: (@Sendable (AgentInput) async throws -> Void)?
    private let observedContracts: Set<String>
    private var sequences: [AgentID: UInt64] = [:]
    private var emitting: [AgentID: Int] = [:]
    private let manager: AgentManager
    private let actions: ActionDispatcher
    private let tools: ToolDispatcher
    private let sink: Sink
    private let execution: any ActionExecutionEngine
    private let actionFeedback: ActionFeedback
    private let lifecycleObserverID = UUID().uuidString
    private var lifecycleBound = false

    public init(
        manager: AgentManager, requests: InputGateway, catalog: ActionCatalogSnapshot,
        execution: any ActionExecutionEngine,
        policy: CommunicationPolicy? = nil,
        actionFeedback: ActionFeedback = .failuresOnly,
        observedContracts: Set<String> = [],
        observeEvent: (@Sendable (AgentInput) async throws -> Void)? = nil,
        admission: GatewayAdmission? = nil, sink: @escaping Sink
    ) {
        self.admission = admission
        self.requests = requests
        self.execution = execution
        self.actionFeedback = actionFeedback
        self.policy = policy
        self.observedContracts = observedContracts
        self.observeEvent = observeEvent
        self.manager = manager
        self.tools = ToolDispatcher(catalog: catalog, executor: execution, input: requests, admission: admission)
        self.actions = ActionDispatcher(executor: execution)
        self.sink = sink
    }

    public func consumer(for producer: any Agent) async throws -> GatewayOutputConsumer {
        let id = producer.descriptor.id
        let internalTools = Set(producer.descriptor.capabilities.internalTools.map(\.path))
        let incarnation = try await manager.outputIdentity(for: producer)
        try await bindLifecycle()
        try await requests.bindEndpoint(producer, incarnation: incarnation)
        if policy?.agents[id] != nil { try await producer.bindMessaging(try await messaging(for: id)) }
        return GatewayOutputConsumer { [self] envelope, mode in
            guard envelope.source == id else { throw CommunicationError.unauthorized }
            try await manager.validate(id, incarnation: incarnation, sessionID: envelope.sessionID)
            if mode == .returningFeedback || mode == .directReturn {
                guard case .toolCall(let call) = envelope.output else {
                    throw GatewayOutputConsumer.AdmissionError.returningFeedbackRequired
                }
                if mode == .returningFeedback {
                    guard await returnsToolResult(for: call) else {
                        throw GatewayOutputConsumer.AdmissionError.returningFeedbackRequired
                    }
                }
            }
            let isInternal = mode == .internalCompletion || mode == .internalIfAvailable
            if isInternal {
                guard envelope.roundID == nil, case .toolCall(let call) = envelope.output,
                    internalTools.contains(call.toolPath)
                else { throw GatewayOutputConsumer.AdmissionError.internalCallRequired }
            }
            return try await AgentToolFeedbackDelivery.$returnsToCaller.withValue(
                isInternal || mode == .directReturn
            ) {
                try await OutputProducerBinding.$identity.withValue(.init(agent: id, incarnation: incarnation)) {
                    try await execute(envelope, busyReturnsToCaller: mode == .internalIfAvailable)
                }
            }
        } retireTask: { [self] terminal in
            try await retireTask(
                terminal, owner: .init(agent: id, incarnation: incarnation, sessionID: terminal.scope.sessionID))
        } authorizeReceivedTask: { [manager] scope, input in
            guard scope.executor == id, scope.sessionID == input.sessionID, scope.id == input.id,
                scope.execution == .background, scope.parentID == nil,
                input.metadata.origin == .agent, input.metadata.source == scope.requester.rawValue,
                let sender = input.metadata.incarnation, case .observation(let message) = input.payload,
                let content = message.content(as: AgentTaskRequest.self), content.id == input.id, content.replyTo == nil
            else { throw CommunicationError.unauthorized }
            try await manager.validate(id, incarnation: incarnation, sessionID: input.sessionID)
            let token = try await manager.grantReceivedTask(scope, sender: sender)
            return { _ = await manager.retireTask(scope.id, admissionID: token) }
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

    public func messaging(for source: AgentID) async throws -> AgentMessaging {
        let incarnation = try await manager.identity(source)
        guard policy?.agents[source] != nil else { throw CommunicationError.unauthorized }
        return AgentMessaging(
            subscribe: { [weak self] filter in
                guard let self else { throw CommunicationError.scopeClosed }
                return try await self.requests.subscribe(filter, consumer: source, incarnation: incarnation)
            },
            operation: { [weak self] observation, parent, target in
                guard let self else { throw CommunicationError.scopeClosed }
                return try await self.emit(
                    observation, parent: parent, source: source, incarnation: incarnation, target: target)
            })
    }

    private func emit(
        _ observation: AgentMessage, parent: AgentInput, source: AgentID,
        incarnation: String, target: AgentID?, messageID: String? = nil
    ) async throws -> DeliveryReport {
        try await emit(
            observation, inputID: parent.id, sessionID: parent.sessionID,
            metadata: parent.metadata, turn: parent.turn, source: source, incarnation: incarnation, target: target,
            messageID: messageID)
    }

    private func emit(
        _ observation: AgentMessage, inputID: String, sessionID: String,
        metadata: InputMetadata, turn: AgentTurn?, source: AgentID, incarnation: String, target: AgentID?,
        messageID: String? = nil
    ) async throws -> DeliveryReport {
        var target = target ?? observation.eventOwner
        if target == nil, let reference = observation.eventScope,
            let record = try await communications?.agentMessage(reference)
        {
            guard record.receiver == source.rawValue else { throw CommunicationError.unauthorized }
            target = AgentID(rawValue: record.sender)
        }
        if let task = observation.content(as: AgentTaskSignal.self), task.kind == .cancel || task.kind == .result {
            guard !closed else { throw CommunicationError.scopeClosed }
        } else {
            guard !closed else { throw CommunicationError.scopeClosed }
            try admission?.check()
        }
        var issuedGrant: (String, String)?
        do {
            try Task.checkCancellation()
            guard let policy, let declaration = policy.agents[source] else {
                throw CommunicationError.unauthorized
            }
            guard emitting[source, default: 0] < 16 else { throw CommunicationError.capacityExceeded }
            emitting[source, default: 0] += 1
            defer { emitting[source, default: 1] -= 1 }
            try await manager.validate(source, incarnation: incarnation, sessionID: sessionID)
            _ = try policy.contracts.validatedSize(observation)
            guard let contract = policy.contracts[observation.contract] else {
                throw CommunicationError.unsupportedContract
            }
            let channel: String
            if contract.isPublication {
                guard let binding = declaration.publications.first(where: { $0.protocol == observation.contract })
                else {
                    throw CommunicationError.unauthorized
                }
                channel = binding.channel
            } else if let target {
                guard policy.agents[target] != nil else { throw CommunicationError.unknownTarget }
                guard policy.agents[target]?.requests.contains(observation.contract) == true else {
                    throw CommunicationError.unsupportedContract
                }
                guard let name = policy.sendChannel(for: observation.contract, from: source, to: target) else {
                    throw SignalTransportError.channelUnavailable(observation.contract)
                }
                channel = name
            } else {
                throw CommunicationError.unknownTarget
            }
            if let response = observation.content(as: AgentTaskResponse.self) {
                guard target != nil else { throw CommunicationError.unauthorized }
                if let signal = response.signal {
                    guard source == signal.scope.executor, target == signal.scope.requester,
                        sessionID == signal.scope.sessionID
                    else { throw CommunicationError.unauthorized }
                    if signal.kind == .progress {
                        try await manager.validateTask(signal.scope, agent: source, sessionID: sessionID)
                    }
                }
            }
            // These commands are newly produced work, not forwarded sensor observations. Their
            // admission deadline starts now; the accepted input may outlive its original routing TTL.
            let task = observation.content(as: AgentTaskSignal.self)
            if let task {
                try task.validate()
                let incoming = task.kind == .request || task.kind == .input || task.kind == .cancel
                guard incoming || source != .writer else { throw CommunicationError.unauthorized }
                guard sessionID == task.scope.sessionID,
                    source == (incoming ? task.scope.requester : task.scope.executor),
                    target == (incoming ? task.scope.executor : task.scope.requester)
                else { throw CommunicationError.unauthorized }
                if task.kind == .request {
                    let token = try await manager.grantTask(task.scope, sender: source)
                    issuedGrant = (task.scope.id, token)
                } else {
                    try await manager.validateTask(task.scope, agent: source, sessionID: sessionID)
                    if task.kind == .input { try await manager.validateTaskInput(task.scope, agent: source) }
                    if task.kind == .cancel { try await manager.cancelTask(task.scope, requester: source) }
                    if task.kind == .result {
                        let completion = try await manager.beginTaskCompletion(task.scope, executor: source)
                        try await joinTaskCompletion(
                            task.scope, owner: completion.owner, schedulingScopes: completion.schedulingScopes,
                            succeeded: task.status == .succeeded)
                    }
                }
            }
            let generatedCommand = contract.startsNewWork
            guard (0..<8).contains(metadata.hops) else { throw CommunicationError.hopLimitExceeded }
            guard generatedCommand || !metadata.expired else { throw CommunicationError.expired }
            sequences[source, default: 0] += 1
            let payload = InputPayload.observation(observation)
            var eventID = observation.id
            if eventID == nil, let signal = observation.content(as: AgentTaskResponse.self)?.signal {
                eventID = try AgentTaskContent.decode(signal).event?.eventID
                guard eventID != nil else { throw CommunicationError.invalidPayload }
            }
            let communicationID = task?.kind == .request ? task?.scope.id : eventID ?? messageID
            let durableID = communicationID ?? UUID().uuidString
            let input = AgentInput(
                id: durableID,
                sessionID: sessionID, payload: payload,
                metadata: InputMetadata(
                    payload: payload, source: source.rawValue, incarnation: incarnation, origin: .agent,
                    capturedAt: metadata.capturedAt, sequence: sequences[source]!, rootID: metadata.rootID,
                    parentID: inputID, hops: metadata.hops + 1,
                    deadline: generatedCommand ? nil : metadata.deadline, topic: channel),
                turn: turn,
                taskScope: task.flatMap {
                    ($0.kind == .request || $0.kind == .input || $0.kind == .cancel) ? $0.scope : nil
                })
            var report: DeliveryReport
            if contract.isPublication {
                if observation.content(as: AgentTaskResponse.self) != nil,
                    let reference = observation.eventScope,
                    let record = try await communications?.agentMessage(reference)
                {
                    guard record.sender == target?.rawValue, record.receiver == source.rawValue,
                        record.sourceSessionID == nil || record.sourceSessionID == sessionID
                    else { throw CommunicationError.unauthorized }
                }
                let observe: (@Sendable (AgentInput) async throws -> Void)? =
                    observedContracts.contains(observation.contract) ? observeEvent : nil
                report = try await requests.publishInternal(
                    input, observe: observe, scope: observation.eventScope,
                    audience: target.map { [$0] })
            } else {
                guard let target else { throw CommunicationError.unknownTarget }
                report = try await requests.sendInternal(input, targets: [(target, try await manager.identity(target))])
            }
            let unavailable: [AgentID: String] = [:]
            if let task {
                if task.kind == .result
                    || (task.kind == .request && (report.delivered.isEmpty || !report.rejected.isEmpty))
                {
                    await manager.retireTask(task.scope.id)
                }
            }
            return DeliveryReport(
                delivered: report.delivered, rejected: unavailable.merging(report.rejected) { _, new in new },
                reply: report.reply, publicationAccepted: report.publicationAccepted)
        } catch {
            if let issuedGrant { await manager.retireTask(issuedGrant.0, admissionID: issuedGrant.1) }
            throw error
        }
    }

    private func bindLifecycle() async throws {
        guard !lifecycleBound else { return }
        let scheduler = actions.executor
        let execution = self.execution
        let requests = self.requests
        try await manager.observeStops(id: lifecycleObserverID) { [weak self] agent, incarnation, terminations in
            for event in terminations {
                for schedulingScope in event.schedulingScopes {
                    await scheduler.cancel(scope: schedulingScope, source: .endpoint(event.executorOwner))
                }
                await self?.cancelTaskCalls(event.scope.id)
                let outcome = await requests.deliverTaskTermination(event)
                await self?.recordTaskTermination(event, outcome: outcome)
            }
            await requests.retireEndpoint(agent, incarnation: incarnation)
            async let jobs = scheduler.cancel(agent: agent, incarnation: incarnation)
            async let direct: Void? = self?.cancelDirectProducer(agent)
            do { try await execution.closeResources(agent: agent, incarnation: incarnation) } catch {
                await self?.recordResourceFailure(error, source: agent)
            }
            await direct
            _ = await jobs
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
    private func recordTaskTermination(_ event: AgentTaskTermination, outcome: ActionResultDelivery) {
        if case .accepted = outcome { return }
        retainTaskFailure(event.scope.id, message: "Task terminal delivery rejected")
    }

    private func joinTaskCompletion(
        _ scope: AgentTaskScope, owner: ExecutionOwner, schedulingScopes: Set<ExecutionScope>, succeeded: Bool
    ) async throws {
        let calls = taskCalls[scope.id] ?? [:]
        if !succeeded {
            for id in schedulingScopes { await actions.executor.cancel(scope: id, source: .endpoint(owner)) }
            for call in calls.values { call.cancel() }
            for call in calls.values { _ = await call.result }
        }
        for id in schedulingScopes {
            do { try await actions.executor.finish(scope: id, source: .endpoint(owner)) } catch {
                if succeeded { throw error }
                try Task.checkCancellation()
            }
        }
        if succeeded { for call in calls.values { _ = try await call.value } }
    }

    private func retireTask(_ terminal: AgentTaskSignal, owner: ExecutionOwner) async throws {
        guard terminal.kind == .result, let status = terminal.status else { throw CommunicationError.invalidPayload }
        let scope = terminal.scope
        let evidence = try terminal.message()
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
                await requests.recordTaskRetirement(evidence, owner: owner)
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
            let events = try await manager.failTask(
                scope, executor: owner.agent, incarnation: owner.incarnation, reason: reason, admissionID: admissionID)
            for event in events {
                for id in event.schedulingScopes {
                    await actions.executor.cancel(scope: id, source: .endpoint(event.executorOwner))
                }
                await cancelTaskCalls(event.scope.id)
                let outcome = await requests.deliverTaskTermination(event)
                recordTaskTermination(event, outcome: outcome)
            }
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
        let terminalControl: Bool
        if case .control(let value) = envelope.output {
            terminalControl =
                value == "agent.finished" || value == "agent.cancelled" || value.hasPrefix("agent.error:")
                || value == "assistant.finished" || value.hasPrefix("assistant.error:")
        } else {
            terminalControl = false
        }
        if let scope = envelope.taskScope, !terminalControl {
            try await manager.validateTaskInput(scope, agent: envelope.source)
        }
        return ExecutionOwner(agent: envelope.source, incarnation: identity, sessionID: envelope.sessionID)
    }

    public func resourceControl(for source: AgentID, sessionID: String) async throws -> ResourceControl {
        try await bindLifecycle()
        let owner = ExecutionOwner(agent: source, incarnation: try await manager.identity(source), sessionID: sessionID)
        try await manager.validate(source, incarnation: owner.incarnation, sessionID: sessionID)
        let manager = self.manager
        let execution = self.execution
        return ResourceControl(
            acquire: { ids, duration in
                try await manager.validate(source, incarnation: owner.incarnation, sessionID: sessionID)
                let lease = try await execution.acquireLease(resources: ids, owner: owner, duration: duration)
                do {
                    try Task.checkCancellation()
                    try await manager.validate(source, incarnation: owner.incarnation, sessionID: sessionID)
                    return lease
                } catch {
                    do { try await execution.releaseLease(lease, owner: owner) } catch {}
                    throw error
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
        let rounds = openRounds.filter { $0.key.owner == owner }.values
        let ending = endingRounds.filter { key, _ in
            key.owner == owner && openRounds[key] == nil
        }.values
        async let started: Void = publishInterruptionStart(interruptionID, owner: owner)
        let direct = directExecutions.values.filter {
            $0.scope.source == id && $0.scope.session == sessionID && !$0.interruption
        }
        for execution in direct { execution.task.cancel() }
        async let scheduled = actions.executor.cancel(agent: id, incarnation: incarnation, sessionID: sessionID)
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
        if !(await scheduled) { failure = failure ?? "Scheduled Action cleanup was not confirmed" }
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
            try await requests.deliverExecutionFeedback(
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
        try await requests.deliverExecutionFeedback(.interruptionStarted(id), owner: owner, causality: .root(id: id))
    }

    private func settleRoundBranch(
        _ roundID: String, lane: CallLane, owner: ExecutionOwner
    ) async -> ExecutionEnd {
        do {
            let existing = branchSettlements[RoundKey(owner: owner, id: roundID)]?[lane]
            let settlement: ExecutionSettlement?
            if let existing {
                settlement = existing
            } else {
                settlement = try await execution.scopeBoundary(
                    .init(batchID: ExecutionScope.batchID(forRound: roundID), scope: .end), lane: lane, owner: owner)
            }
            guard let settlement else { throw CommunicationError.invalidPayload }
            try await settlement.wait()
            return .init(id: roundID)
        } catch {
            await execution.cancel(scope: .batch(ExecutionScope.batchID(forRound: roundID)), source: .endpoint(owner))
            return .init(
                id: roundID, reason: .failed, cleanupConfirmed: false, failure: String(describing: error))
        }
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
        guard openRounds[key] != nil else { return }
        if reason == .completed, isCancelled(OutputScope(envelope)) { throw CancellationError() }
        let token = UUID()
        let task = Task {
            var failure = roundFailures.removeValue(forKey: key)
            var cleanupConfirmed = true
            var branchOutcomes: [(CallLane, ExecutionEnd)] = []
            if reason == .completed {
                async let action = settleRoundBranch(id, lane: .action, owner: owner)
                async let tool = settleRoundBranch(id, lane: .tool, owner: owner)
                branchOutcomes = await [(.action, action), (.tool, tool)]
                failure = failure ?? branchOutcomes.compactMap { $0.1.failure }.first
                cleanupConfirmed = branchOutcomes.allSatisfy { $0.1.cleanupConfirmed }
            } else {
                // Release the round boundary retained during endpoint/session interruption.
                await actions.cancel(envelope, owner: owner)
                do {
                    try await actions.executor.finishBatchDelivery(ExecutionScope.batchID(forRound: id), owner: owner)
                } catch {
                    cleanupConfirmed = false
                    failure = String(describing: error)
                }
            }
            branchSettlements[key] = nil
            if reason == .completed, Task.isCancelled || isCancelled(OutputScope(envelope)) { return }
            guard openRounds.removeValue(forKey: key) != nil else { return }
            let causality = SignalCausality(envelope: envelope)
            for (lane, outcome) in branchOutcomes {
                try await requests.deliverExecutionFeedback(
                    .roundBranchFinished(lane, outcome), owner: owner, causality: causality)
            }
            let end = ExecutionEnd(
                id: id, reason: reason == .completed && failure != nil ? .failed : reason,
                cleanupConfirmed: cleanupConfirmed, failure: failure)
            try await requests.deliverExecutionFeedback(.roundFinished(end), owner: owner, causality: causality)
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
        async let cancelled: Void = actions.cancel(sessionID: sessionID)
        async let cleanup: Void = execution.closeResources(sessionID: sessionID)
        for execution in direct { _ = await execution.task.result }
        await cancelled
        try await cleanup
    }
    func suspend() async {
        let direct = directExecutions.values.filter { !$0.interruption }
        for execution in direct { execution.task.cancel() }
        let sources = await manager.descriptors()
        for descriptor in sources {
            if let identity = try? await manager.identity(descriptor.id) {
                await actions.executor.cancel(agent: descriptor.id, incarnation: identity)
            }
        }
        async let publications: Void = requests.suspend()
        for execution in direct { _ = await execution.task.result }
        await publications
    }

    public func shutdown() async { await shutdown(closeResources: true) }

    func shutdown(closeResources: Bool) async {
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
        branchSettlements.removeAll()
        for descriptor in await manager.descriptors() {
            if let identity = try? await manager.identity(descriptor.id) {
                await actions.executor.cancel(agent: descriptor.id, incarnation: identity)
                do { try await execution.closeResources(agent: descriptor.id, incarnation: identity) } catch {
                    recordResourceFailure(error, source: descriptor.id)
                }
            }
        }
        for observer in failureObservers.values { observer.finish() }
        failureObservers.removeAll()
        await requests.shutdown()
        await manager.removeStopObserver(lifecycleObserverID)
    }

    /// Registration metadata for bounded consumers; does not authorize or execute a call.
    public func returnsToolResult(for call: ToolCall) async -> Bool {
        guard
            let descriptor = tools.catalog.entries.first(where: {
                $0.path.description == call.toolPath && $0.protocols.contains(.tool)
            })
        else {
            return true  // Unknown functions return explicit failure without executing effects.
        }
        return descriptor.directResultPolicy == .returning
    }

    private func captureInvocation(_ envelope: OutputEnvelope) async throws -> ActionInvocationSnapshot? {
        let request: FunctionRequest
        switch envelope.output {
        case .actionCall(let call): request = call.executionRequest.functionRequest
        case .toolCall(let call):
            request = FunctionInvocation(tool: call.executionRequest, context: envelope.executionContext).call
        default: return nil
        }
        guard request.actionPath.isValid else { return nil }
        let snapshot = try ActionInvocationSnapshot(request)
        if snapshot.encodedBytes <= ActionInvocationSnapshot.inlineBytes { return snapshot }
        guard let communications else { throw ActionInvocationSnapshot.InvalidSnapshot.missingArchive }
        _ = try await sourceIdentity(envelope)
        let reference = UUID().uuidString
        try await communications.archiveInvocationEvidence(
            reference, ownerContext: envelope.inputID, data: JSONEncoder().encode(snapshot))
        return try snapshot.archived(at: reference)
    }

    /// Production consumers isolate ordinary output failures; explicit cancellation still joins cleanup.
    private func checkAdmission(_ output: AgentOutput) throws {
        guard !closed else { throw CommunicationError.scopeClosed }
        if Self.isTerminal(output) { return }
        if case .roundFinished = output { return }
        if case .communication(let call) = output,
            let task = call.message.content(as: AgentTaskSignal.self),
            task.kind == .cancel || task.kind == .result
        {
            return
        }
        try admission?.check()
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
                        causality: SignalCausality(envelope: envelope),
                        status: cancelled ? .cancelled : .failed, effect: .notStarted,
                        completion: .report(report.agentValue),
                        failure: cancelled ? .cancelled : .handlerFailed,
                        callID: callID,
                        roundID: roundID, invocation: envelope.invocation)
                    guard await requests.deliverActionResult(receipt) == .accepted else {
                        throw CommunicationError.scopeClosed
                    }
                case .toolCall where !AgentToolFeedbackDelivery.returnsToCaller:
                    try await requests.deliverToolResult(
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
        let scope = OutputScope(envelope)
        let terminal = Self.isTerminal(envelope.output)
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
                case .roundBranchSealed, .roundFinished: throw error
                default: break
                }
            }
            if error as? SignalTransportError == .expired {
                code = .deliveryFailed
                if case .actionCall = envelope.output { unconfirmedActionAdmission = true }
            } else if error is CancellationError || ActionReport.failureReport(for: error).isCancellationOnly {
                code = .cancelled
            } else if let producer = error as? any ActionExecutionFailureProviding {
                code = producer.executionFailureCode
            } else if let producer = error as? any ActionReportFailureProviding {
                code = .init(rawValue: producer.actionExecutionFailure.rawValue)
            } else if let resource = error as? ResourceError {
                code = resource == .unauthorized ? .permissionDenied : .resourceUnavailable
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
        if result.isError && !(busyReturnsToCaller && result.isResourceBusy) {
            let reasons = [tool?.isError == true ? tool?.value : nil, failure].compactMap { $0 }
            recordFailure(
                envelope, message: reasons.isEmpty ? "Execution failed" : reasons.joined(separator: "\n"),
                code: code ?? tool?.failureCode)
        }
        try Task.checkCancellation()
        return result
    }
    public func executionResults(source: AgentID? = nil, inputID: String? = nil) async -> OutputExecutionSnapshot {
        let snapshot = await actions.executor.executionSnapshot()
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

    /// Admission is not playback completion. The terminal control joins accepted actions.
    @discardableResult
    public func dispatch(_ envelope: OutputEnvelope) async throws -> ToolResponse? {
        try checkAdmission(envelope.output)
        var toolResult: ToolResponse?
        try Task.checkCancellation()
        let identity = try await sourceIdentity(envelope)
        try await manager.validate(envelope.source, incarnation: identity, sessionID: envelope.sessionID)
        let owner = ExecutionOwner(agent: envelope.source, incarnation: identity, sessionID: envelope.sessionID)
        let descriptor = try await manager.agent(envelope.source).descriptor
        try Task.checkCancellation()
        do {
            var validationDescriptor = descriptor
            switch envelope.output {
            case .actionCall, .toolCall:
                if let roundID = envelope.roundID,
                    let effective = try await manager.agent(envelope.source).effectiveCapabilities(for: roundID)
                {
                    validationDescriptor = AgentDescriptor(
                        category: descriptor.category,
                        id: descriptor.id, name: descriptor.name, version: descriptor.version,
                        inputs: descriptor.inputs, outputs: descriptor.outputs, capabilities: effective)
                }
            default: break
            }
            try OutputValidator.validate(envelope.output, descriptor: validationDescriptor)
        } catch {
            await actions.cancel(envelope, owner: owner)
            throw error
        }
        if case .rejectedCall(let rejection) = envelope.output, rejection.kind == .tool {
            return ToolResponse(
                callID: rejection.callID ?? UUID().uuidString,
                value: "\(rejection.reason): \(rejection.alias)", isError: true,
                failureCode: rejection.reason == .invalidParameters ? .invalidArguments : .unknownTool)
        }
        try checkAdmission(envelope.output)
        switch try ExecutionRouter.route(envelope.output) {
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

        case .action(let token):
            do {
                try Task.checkCancellation()
                let owner = try await executionOwner(envelope)
                if let scope = envelope.taskScope {
                    try await manager.registerExecution(envelope.schedulingScope, scope: scope, agent: envelope.source)
                }
                try Task.checkCancellation()
                guard !isCancelled(OutputScope(envelope)) else { throw CancellationError() }
                if let round = envelope.roundID, descriptor.inputs.contains(.executionFeedback),
                    openRounds[RoundKey(owner: owner, id: round)] == nil
                {
                    throw CancellationError()
                }
                let feedback: ActionFeedback
                if descriptor.inputs.contains(.executionFeedback) {
                    feedback = .terminal
                } else if descriptor.inputs.contains(.actionResult) {
                    feedback = envelope.roundID == nil ? actionFeedback : .terminal
                } else {
                    feedback = .none
                }
                try await actions.dispatch(token, envelope: envelope, owner: owner, feedback: feedback)
            } catch {
                // Invocation/availability failures reject only this call. Lifecycle and
                // structural scheduling failures still close the owning Action tree.
                if token.scope != nil || error is ActionSchedulingError || Task.isCancelled
                    || error is CommunicationError
                {
                    await actions.cancel(envelope, owner: owner)
                }
                throw error
            }
        case .actionControl(let control):
            guard envelope.roundID == nil else {
                throw CommunicationError.unauthorized
            }
            let owner = try await executionOwner(envelope)
            if let receipt = try await execution.control(control, owner: owner) {
                try await requests.deliverExecutionFeedback(
                    .actionControlReceipt(receipt), owner: owner, causality: SignalCausality(envelope: envelope))
            }
        case .tool(let call):
            let owner = try await executionOwner(envelope)
            if let round = envelope.roundID, descriptor.inputs.contains(.executionFeedback),
                openRounds[RoundKey(owner: owner, id: round)] == nil
            {
                throw CancellationError()
            }
            if let scope = envelope.taskScope {
                guard taskCalls.count < 32 || taskCalls[scope.id] != nil,
                    taskCalls[scope.id, default: [:]].count < 16
                else { throw CommunicationError.capacityExceeded }
                let dispatcher = tools
                let execution = Task {
                    try await dispatcher.dispatch(call, envelope: envelope, owner: owner)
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
                toolResult = try await tools.dispatch(call, envelope: envelope, owner: owner)
            }
        case .roundBranchSealed(let lane, let id):
            let owner = try await executionOwner(envelope)
            let key = RoundKey(owner: owner, id: id)
            guard envelope.roundID == id, openRounds[key] != nil, !isCancelled(OutputScope(envelope)) else {
                throw CancellationError()
            }
            if branchSettlements[key]?[lane] == nil {
                let settlement = try await execution.scopeBoundary(
                    .init(batchID: ExecutionScope.batchID(forRound: id), scope: .end), lane: lane, owner: owner)
                guard openRounds[key] != nil, !isCancelled(OutputScope(envelope)) else { throw CancellationError() }
                branchSettlements[key, default: [:]][lane] = settlement
            }
        case .roundStarted:
            guard let id = envelope.roundID, case .roundStarted(let startedID) = envelope.output,
                id == startedID, descriptor.inputs.contains(.executionFeedback)
            else { throw CommunicationError.invalidPayload }
            let owner = try await executionOwner(envelope)
            let key = RoundKey(owner: owner, id: id)
            guard openRounds[key] == nil, openRounds.count < 128 else { throw HarnessError.queueFull }
            guard !isCancelled(OutputScope(envelope)) else { throw CancellationError() }
            let boundary = ExecutionBoundary(batchID: ExecutionScope.batchID(forRound: id), scope: .start)
            do {
                async let action = execution.scopeBoundary(boundary, lane: .action, owner: owner)
                async let tool = execution.scopeBoundary(boundary, lane: .tool, owner: owner)
                _ = try await (action, tool)
                guard !isCancelled(OutputScope(envelope)) else { throw CancellationError() }
            } catch {
                await actions.cancel(envelope, owner: owner)
                let terminal = ExecutionEnd(
                    id: id, reason: error is CancellationError ? .cancelled : .failed,
                    failure: String(describing: error))
                try await requests.deliverExecutionFeedback(
                    .roundFinished(terminal), owner: owner, causality: SignalCausality(envelope: envelope))
                throw error
            }
            openRounds[key] = envelope
            try await requests.deliverExecutionFeedback(
                .roundStarted(id), owner: owner, causality: SignalCausality(envelope: envelope))
        case .roundFinished:
            guard let roundID = envelope.roundID, case .roundFinished(let sealedID) = envelope.output,
                sealedID == roundID
            else {
                throw CommunicationError.invalidPayload
            }
            let owner = try await executionOwner(envelope)
            try await closeRound(roundID, envelope: envelope, owner: owner, reason: .completed)
        case .finish:
            do {
                try await actions.finish(envelope, owner: owner)
            } catch {
                await actions.cancel(envelope, owner: owner)
                throw error
            }
        case .cancel:
            var reason: ExecutionEnd.Reason = .cancelled
            if case .control(let value) = envelope.output,
                value.hasPrefix("agent.error:") || value.hasPrefix("assistant.error:")
            {
                recordFailure(envelope, message: value, code: nil)
                reason = .failed
            }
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
                await actions.cancel(envelope, owner: owner)
            }
        case .observe: break
        }
        if Task.isCancelled, toolResult?.completion?.hasExecutionFailure == true { return toolResult }
        try Task.checkCancellation()
        await sink(envelope)
        return toolResult
    }
}
