import AgentCore
import Foundation
import FunctionContracts
import Gateway

/// Addressed peer requests, publications and lifecycle notifications over Gateway.
public actor AgentPeerTransport {

    private var signalRecords: [SignalTraceRecord] = []
    private var signalRevision: UInt64 = 0
    private var signalEvictions: UInt64 = 0
    private var signalObservers: [String: AsyncStream<SignalTraceSnapshot>.Continuation] = [:]
    private var taskRecords: [AgentTaskDiagnostic] = []
    private var taskRevision: UInt64 = 0
    private var taskEvictions: UInt64 = 0
    private var taskObservers: [String: AsyncStream<AgentTaskDiagnosticsSnapshot>.Continuation] = [:]
    private let signalAggregation: @Sendable (AgentInput) -> Bool
    private let signalSummary: @Sendable (AgentInput) -> String
    private var eventFacility: SignalEventTransport?
    private var eventPublishers: [SignalEndpoint: [String: SignalEventPublisher<AgentInput>]] = [:]
    private var closed = false
    private let publicationFailure: @Sendable (AgentInput, AgentID?, String) async -> Void
    private let publicationSettled: @Sendable (AgentInput, Set<AgentID>, [AgentID: String]) async -> Void
    private var activeAdmissions = 0
    private var observationBytes = 0
    private let policy: CommunicationPolicy?
    private let admission: GatewayAdmission?
    private let manager: AgentManager
    private let requestImplementations: [AgentID: [AgentRequestImplementation]]
    private let eventImplementations: [AgentID: [AgentEventImplementation]]
    private let signals: SignalTransport
    public init(
        manager: AgentManager, policy: CommunicationPolicy? = nil, signals: SignalTransport,
        requestImplementations: [AgentID: [AgentRequestImplementation]] = [:],
        eventImplementations: [AgentID: [AgentEventImplementation]] = [:],
        signalAggregation: @escaping @Sendable (AgentInput) -> Bool = {
            [.audio, .image, .activityEvent].contains($0.payload.kind)
        },
        signalSummary: @escaping @Sendable (AgentInput) -> String = { _ in "" },
        publicationFailure: @escaping @Sendable (AgentInput, AgentID?, String) async -> Void = { _, _, _ in },
        publicationSettled: @escaping @Sendable (AgentInput, Set<AgentID>, [AgentID: String]) async -> Void = {
            _, _, _ in
        },
        admission: GatewayAdmission? = nil
    ) {
        self.requestImplementations = requestImplementations
        self.eventImplementations = eventImplementations
        self.signals = signals
        self.admission = admission
        self.signalAggregation = signalAggregation
        self.signalSummary = signalSummary
        self.publicationFailure = publicationFailure
        self.publicationSettled = publicationSettled
        self.policy = policy
        self.manager = manager
    }

    private var requestBindings: [AgentID: (SignalEndpoint, Task<Void, any Error>)] = [:]
    @discardableResult func bindEndpoint(_ agent: any Agent, incarnation: String) async throws -> SignalEndpoint {
        let id = agent.descriptor.id
        let port = try await signals.register(address: id.rawValue, incarnation: incarnation) {
            [weak self, manager] signal in
            guard let self else { throw CommunicationError.scopeClosed }
            guard let value = signal.payload as? AgentInput else { throw CommunicationError.invalidPayload }
            _ = try await self.validatePayload(value)
            let source = signal.source
            guard value.metadata.origin == .agent, value.metadata.source == source.address,
                value.metadata.incarnation == source.incarnation, value.metadata.topic == signal.envelope.channel,
                value.metadata.contract == signal.envelope.contract
            else { throw CommunicationError.unauthorized }
            try await manager.validate(
                .init(rawValue: source.address), incarnation: source.incarnation, sessionID: value.sessionID)
            try await manager.validate(id, incarnation: incarnation, sessionID: value.sessionID)
            guard agent.descriptor.inputs.contains(value.payload.kind) else { throw HarnessError.unsupportedInput }
            if value.metadata.origin == .agent,
                let implementation = self.eventImplementations[id]?.first(where: {
                    $0.protocolID == value.metadata.contract
                })
            {
                try await implementation.handle(agent, value)
            } else {
                try await agent.receive(value)
            }
        }
        if let existing = requestBindings[id], existing.0 == port {
            try await existing.1.value
            return port
        }
        let enabled = policy?.agents[id]?.requests ?? []
        let declaration = policy?.agents[id]
        let task = Task { [signals] in
            if let declaration {
                for (contract, channel) in declaration.sendChannels
                where !enabled.contains(contract) {
                    try await signals.registerSender(port, channel: channel, contract: contract)
                }
                for channel in Set(declaration.eventChannels.values) {
                    try await signals.declareChannel(channel, kind: .pubSub, endpoint: port)
                }
            }
            for protocolID in enabled {
                let descriptor = try Self.requestDescriptor(protocolID)
                try await signals.registerContextualRequest(
                    descriptor, endpoint: port, channel: declaration?.sendChannels[protocolID]
                ) { request, context in
                    let input = request.input
                    guard context.source.address == input.metadata.source,
                        context.source.incarnation == input.metadata.incarnation,
                        input.metadata.origin == .agent, input.metadata.contract == context.protocolID
                    else { throw CommunicationError.unauthorized }
                    _ = try await self.validatePayload(input)
                    try await self.manager.validate(
                        .init(rawValue: context.source.address), incarnation: context.source.incarnation,
                        sessionID: input.sessionID)
                    try await self.manager.validate(id, incarnation: incarnation, sessionID: input.sessionID)
                    if let implementation = self.requestImplementations[id]?.first(where: {
                        $0.protocolID == protocolID
                    }) {
                        return try await implementation.handle(agent, request)
                    }
                    return try await agent.receiveRequest(request)
                }
            }
            if let declaration {
                let bus = try await eventBus()
                for publication in declaration.publications {
                    let descriptor = try eventDescriptor(publication.protocol)
                    let publisher = try await bus.registerProducer(
                        endpoint: port, channel: EventChannel(publication.channel), using: descriptor)
                    eventPublishers[port, default: [:]][publication.channel] = publisher
                }
                for subscription in declaration.subscriptions {
                    _ = try await bus.subscribe(
                        endpoint: port, channel: EventChannel(subscription.channel),
                        using: eventDescriptor(subscription.protocol), sources: Set(subscription.sources),
                        variants: subscription.events.map(Set.init))
                }
            }
        }
        requestBindings[id] = (port, task)
        do { try await task.value } catch {
            await signals.unregister(port)
            if requestBindings[id]?.0 == port { requestBindings[id] = nil }
            eventPublishers[port] = nil
            throw error
        }
        return port
    }
    private func eventBus() async throws -> SignalEventTransport {
        if let eventFacility { return eventFacility }
        let bus = try await signals.events()
        eventFacility = bus
        return bus
    }
    private func eventDescriptor(_ protocolID: String) throws -> SignalEventProtocol<AgentInput> {
        guard let contracts = policy?.contracts, let definition = contracts[protocolID], definition.isPublication
        else {
            throw CommunicationError.unsupportedContract
        }
        return try .init(
            id: protocolID, variants: definition.events, maximumBytes: definition.maximumBytes,
            measure: { input in
                guard case .observation(let message) = input.payload, message.contract == protocolID else {
                    throw CommunicationError.invalidPayload
                }
                return try contracts.validatedSize(message)
            },
            variant: { input in
                if case .observation(let message) = input.payload { return message.event }
                return nil
            })
    }
    private static func requestDescriptor(_ protocolID: String) throws -> SignalRequestProtocol<
        AgentProtocolRequest, AgentRequestReply
    > {
        try .init(
            id: protocolID, maximumRequestBytes: 262_144, maximumReplyBytes: 4096,
            timeout: protocolID == MemoryHistoryIntent.requestContract ? .seconds(120) : .seconds(30),
            requestSize: { request in
                let input = request.input
                guard case .observation(let message) = input.payload else { throw CommunicationError.invalidPayload }
                return try message.validatedSize()
            }, replySize: { try JSONEncoder().encode($0).count })
    }
    func retireEndpoint(_ id: AgentID, incarnation: String) async {
        await signals.unregister(address: id.rawValue, incarnation: incarnation)
        if let binding = requestBindings[id], binding.0.incarnation == incarnation {
            eventPublishers[binding.0] = nil
            requestBindings[id] = nil
        }
    }

    public func observeSignals() throws -> AsyncStream<SignalTraceSnapshot> {
        guard signalObservers.count + taskObservers.count < 8 else { throw CommunicationError.capacityExceeded }
        let id = UUID().uuidString
        let pair = AsyncStream<SignalTraceSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        pair.continuation.yield(signalSnapshot())
        if closed {
            pair.continuation.finish()
        } else {
            signalObservers[id] = pair.continuation
            pair.continuation.onTermination = { [weak self] _ in
                Task { await self?.removeSignalObserver(id) }
            }
        }
        return pair.stream
    }
    /// Task protocol diagnostics only; ordinary input traffic never wakes these observers.
    public func observeTasks() throws -> AsyncStream<AgentTaskDiagnosticsSnapshot> {
        guard signalObservers.count + taskObservers.count < 8 else { throw CommunicationError.capacityExceeded }
        let id = UUID().uuidString
        let pair = AsyncStream<AgentTaskDiagnosticsSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        pair.continuation.yield(taskSnapshot())
        if closed {
            pair.continuation.finish()
        } else {
            taskObservers[id] = pair.continuation
            pair.continuation.onTermination = { [weak self] _ in
                Task { await self?.removeTaskObserver(id) }
            }
        }
        return pair.stream
    }
    private func removeTaskObserver(_ id: String) { taskObservers[id] = nil }
    private func taskSnapshot() -> AgentTaskDiagnosticsSnapshot {
        .init(revision: taskRevision, records: taskRecords, evictedCount: taskEvictions)
    }
    private func taskChanged(_ record: SignalTraceRecord) {
        if record.task != nil { taskChanged(.delivery(record)) }
    }
    private func taskChanged(_ record: AgentTaskDiagnostic) {
        if let index = taskRecords.firstIndex(where: { $0.id == record.id }) {
            taskRecords[index] = record
        } else {
            if taskRecords.count == 256 {
                taskRecords.removeFirst()
                taskEvictions &+= 1
            }
            taskRecords.append(record)
        }
        taskRevision &+= 1
        let snapshot = taskSnapshot()
        for observer in taskObservers.values { observer.yield(snapshot) }
    }
    private func removeSignalObserver(_ id: String) { signalObservers[id] = nil }
    private func signalSnapshot() -> SignalTraceSnapshot {
        .init(revision: signalRevision, records: signalRecords, evictedCount: signalEvictions)
    }
    private func signalChanged() {
        signalRevision &+= 1
        let snapshot = signalSnapshot()
        for observer in signalObservers.values { observer.yield(snapshot) }
    }
    private func beginSignal(_ input: AgentInput, mode: SignalTraceRecord.Mode, targets: [AgentID]) -> String {
        if signalRecords.contains(where: { $0.id == input.id }) { return input.id }
        if signalRecords.count == 256 {
            signalRecords.removeFirst()
            signalEvictions &+= 1
        }
        signalRecords.append(
            .init(
                input: input, mode: mode, targets: targets, summary: signalSummary(input),
                aggregates: signalAggregation(input)))
        taskChanged(signalRecords[signalRecords.count - 1])
        signalChanged()
        return input.id
    }

    /// Records joined execution cleanup for observers without admitting another Agent input.
    func recordTaskRetirement(_ terminal: AgentTaskSignal, owner: ExecutionOwner) {
        guard !closed, terminal.data.count <= 65_536 else { return }
        taskChanged(.retirement(id: UUID().uuidString, task: terminal, owner: owner))
    }
    private func finishSignal(
        _ id: String, phase: SignalTraceRecord.Phase? = nil, reason: String? = nil,
        report: DeliveryReport? = nil
    ) {
        if !signalRecords.contains(where: { $0.id == id }),
            case .delivery(let retained)? = taskRecords.first(where: { $0.id == id })
        {
            if signalRecords.count == 256 {
                signalRecords.removeFirst()
                signalEvictions &+= 1
            }
            signalRecords.append(retained)
        }
        guard let index = signalRecords.firstIndex(where: { $0.id == id }) else { return }
        if let report {
            let targets = Set(signalRecords[index].branches.map(\.target))
                .union(report.delivered).union(report.rejected.keys)
            signalRecords[index].branches = targets.sorted { $0.rawValue < $1.rawValue }.prefix(16).map { target in
                if let reason = report.rejected[target] {
                    return .init(
                        target: target, phase: reason == "inputBusy" ? .suppressed : .rejected, reason: reason)
                }
                return .init(target: target, phase: .accepted)
            }
            signalRecords[index].phase =
                report.rejected.isEmpty
                ? .accepted
                : (report.rejected.values.allSatisfy { $0 == "inputBusy" }
                    ? .suppressed : (report.delivered.isEmpty ? .rejected : .partial))
        } else if let phase {
            signalRecords[index].phase = phase
            signalRecords[index].reason = reason.map { String($0.prefix(512)) }
            signalRecords[index].branches = signalRecords[index].branches.map {
                .init(target: $0.target, phase: phase, reason: reason)
            }
        }
        signalRecords[index].updatedAt = .now
        let current = signalRecords[index]
        taskChanged(current)
        if current.aggregates,
            let prior = signalRecords[..<index].lastIndex(where: {
                $0.aggregates && $0.contract == current.contract && $0.source == current.source
                    && $0.mode == current.mode
                    && $0.sessionID == current.sessionID && $0.taskScope == current.taskScope
                    && $0.phase == current.phase && $0.branches == current.branches && $0.reason == current.reason
                    && current.updatedAt.timeIntervalSince($0.time) < 1
            })
        {
            signalRecords[prior].count += current.count
            signalRecords[prior].updatedAt = current.updatedAt
            signalRecords.remove(at: index)
        }
        signalChanged()
    }

    /// The requesting owner explicitly creates and retains this generic subscription handle.
    func subscribe(_ filter: AgentEventFilter, consumer: AgentID, incarnation: String) async throws
        -> AgentEventSubscription
    {
        guard !closed, let definition = policy?.contracts[filter.protocolID], definition.isPublication,
            policy?.permitsScopedSubscription(filter, consumer: consumer) == true,
            !filter.sources.isEmpty, !filter.sessionID.isEmpty
        else { throw CommunicationError.unsupportedContract }
        guard try await manager.identity(consumer) == incarnation else { throw CommunicationError.unauthorized }
        let role = try await manager.agent(consumer)
        let port = try await bindEndpoint(role, incarnation: incarnation)
        let bus = try await eventBus()
        let subscription = try await bus.subscribe(
            endpoint: port, channel: EventChannel(filter.channel),
            using: eventDescriptor(filter.protocolID), sources: Set(filter.sources.map(\.rawValue)),
            scope: filter.scope, sessionID: filter.sessionID)
        return AgentEventSubscription(cancel: { await bus.cancel(subscription) })
    }

    // Module-internal: only AgentOutputRouter supplies resolved targets and a bound source identity.
    func sendInternal(_ input: AgentInput, to target: AgentID, incarnation: String) async throws -> DeliveryReport {
        let trace = beginSignal(input, mode: .send, targets: [target])
        do {
            let reply = try await request(input, target: target, incarnation: incarnation)
            let report = DeliveryReport(delivered: [target], reply: reply)
            finishSignal(trace, report: report)
            return report
        } catch {
            finishSignal(trace, phase: .rejected, reason: String(describing: error))
            throw error
        }
    }
    private func validatePayload(_ input: AgentInput) throws -> Int {
        guard !closed else { throw CommunicationError.scopeClosed }
        guard !input.metadata.expired else { throw CommunicationError.expired }
        guard input.metadata.contract == InputMetadata(payload: input.payload, rootID: input.metadata.rootID).contract,
            input.metadata.version == 1, input.metadata.hops >= 0, input.metadata.hops <= 8,
            input.metadata.capturedAt.isFinite, input.metadata.capturedAt >= 0
        else { throw CommunicationError.invalidPayload }
        guard input.metadata.origin == .agent, input.metadata.incarnation != nil else {
            throw CommunicationError.unauthorized
        }
        switch input.payload {
        case .actionResult, .executionFeedback, .activityEvent, .toolResult:
            throw CommunicationError.unsupportedContract
        case .observation(let value): return try (policy?.contracts ?? .standard).validatedSize(value)
        case .text(let value):
            guard value.utf8.count <= 4096 else { throw CommunicationError.invalidPayload }
            return value.utf8.count
        case .event(let value):
            guard value.utf8.count <= 16384 else { throw CommunicationError.invalidPayload }
            return value.utf8.count
        default: break
        }
        return 0
    }
    /// Bound Agent publication retains one-way diagnostics without business acknowledgment.

    func publishInternal(
        _ input: AgentInput,
        observe: (@Sendable (AgentInput) async throws -> Void)? = nil, scope: String? = nil,
        audience: Set<AgentID>? = nil
    ) async throws -> DeliveryReport {
        let traceID = beginSignal(input, mode: .publish, targets: [])
        do {
            _ = try await publishEvent(
                input, observe: observe, scope: scope, audience: audience, traceID: traceID)
            return DeliveryReport(publicationAccepted: true)
        } catch {
            finishSignal(traceID, phase: .rejected, reason: String(describing: error))
            throw error
        }
    }
    private func publishEvent(
        _ input: AgentInput,
        observe: (@Sendable (AgentInput) async throws -> Void)? = nil,
        scope: String?, audience: Set<AgentID>?, traceID: String
    ) async throws -> SignalPublication {
        guard !closed else { throw CommunicationError.scopeClosed }
        try checkAdmission(input)
        try Task.checkCancellation()
        let bytes = try validatePayload(input)
        guard input.metadata.origin == .agent, let incarnation = input.metadata.incarnation,
            let channel = policy?.agents[.init(rawValue: input.metadata.source)]?.publications.first(where: {
                $0.protocol == input.metadata.contract
            })?.channel, input.metadata.topic == channel
        else { throw CommunicationError.unauthorized }
        let sourceID = AgentID(rawValue: input.metadata.source)
        try await manager.validate(sourceID, incarnation: incarnation, sessionID: input.sessionID)
        let source = try await manager.agent(sourceID)
        let sourcePort = try await bindEndpoint(source, incarnation: incarnation)
        let bus = try await eventBus()
        guard let publisher = eventPublishers[sourcePort]?[channel] else {
            throw CommunicationError.unauthorized
        }
        let initialFailures: [AgentID: String] = [:]
        let observer: (@Sendable () async throws -> Void)?
        if let observe { observer = { try await observe(input) } } else { observer = nil }
        let cleanup =
            {
                if case .observation(let message) = input.payload { return message.taskSignal?.kind == .result }
                return false
            }()
        return try await bus.publish(
            input, from: publisher,
            envelope: .init(
                id: input.id, sessionID: input.sessionID, contract: input.metadata.contract, channel: channel,
                version: input.metadata.version, hops: input.metadata.hops, payloadBytes: bytes,
                expiresAt: input.metadata.deadline, cleanup: cleanup,
                control: AgentContracts.isControlContract(input.metadata.contract)),
            scope: scope, audience: audience.map { Set($0.map(\.rawValue)) }, observer: observer
        ) { [self] results in
            await settlePublication(input, traceID: traceID, results: results, initialFailures: initialFailures)
        }
    }
    private func settlePublication(
        _ input: AgentInput, traceID: String, results: [SignalEventBranchResult], initialFailures: [AgentID: String]
    ) async {
        var delivered: [AgentID] = []
        var rejected = initialFailures
        for result in results {
            if result.target == "@observer" {
                if result.status != .accepted {
                    await publicationFailure(input, nil, result.reason ?? "Observer closed")
                }
            } else if result.status == .accepted {
                delivered.append(.init(rawValue: result.target))
            } else {
                rejected[.init(rawValue: result.target)] = result.reason ?? result.status.rawValue
            }
        }
        if delivered.isEmpty && rejected.isEmpty {
            finishSignal(traceID, phase: .unobserved)
        } else {
            finishSignal(traceID, report: .init(delivered: delivered, rejected: rejected))
        }
        for (target, reason) in rejected {
            if !["inputBusy", "notRunning"].contains(reason) || input.metadata.contract == "agent.interruption.v1"
                || {
                    if case .observation(let message) = input.payload { return message.event == "final" }
                    return false
                }()
            {
                await publicationFailure(input, target, reason)
            }
        }
        await publicationSettled(input, Set(delivered), rejected)
    }

    private func checkAdmission(_ input: AgentInput) throws {
        guard let admission, !admission.isOpen else { return }
        if case .observation(let message) = input.payload, let signal = message.taskSignal,
            signal.kind == .cancel || signal.kind == .result
        {
            return
        }
        try admission.check()
    }
    func suspend() async {
        await eventFacility?.cancelPublications(sources: Set(requestBindings.values.map { $0.0 }))
    }
    /// Runtime/test barrier; publication callers receive admission only.
    public func flushPublications() async { await eventFacility?.flush() }
    public func shutdown() async {
        closed = true
        await eventFacility?.cancelPublications(sources: Set(requestBindings.values.map { $0.0 }), includeCleanup: true)
        for observer in signalObservers.values { observer.finish() }
        signalObservers.removeAll()
        for observer in taskObservers.values { observer.finish() }
        taskObservers.removeAll()
    }

    private func request(_ input: AgentInput, target: AgentID, incarnation: String) async throws -> AgentRequestReply {
        try checkAdmission(input)
        try Task.checkCancellation()
        let bytes = try validatePayload(input)
        guard let sourceIncarnation = input.metadata.incarnation,
            policy?.accepts(input, target: target) == true
        else { throw CommunicationError.unsupportedContract }
        guard case .observation(let message) = input.payload, let operation = message.operation else {
            throw CommunicationError.invalidPayload
        }
        let control = AgentContracts.isControlContract(input.metadata.contract)
        guard activeAdmissions < (control ? 128 : 112),
            observationBytes + bytes <= 8 * 1024 * 1024 - (control ? 0 : 256 * 1024)
        else { throw CommunicationError.capacityExceeded }
        activeAdmissions += 1
        observationBytes += bytes
        defer {
            activeAdmissions -= 1
            observationBytes -= bytes
        }
        let source = AgentID(rawValue: input.metadata.source)
        try await manager.validate(source, incarnation: sourceIncarnation, sessionID: input.sessionID)
        try await manager.validate(target, incarnation: incarnation, sessionID: input.sessionID)
        let receiver = try await manager.agent(target)
        guard receiver.descriptor.inputs.contains(input.payload.kind) else { throw HarnessError.unsupportedInput }
        let targetPort = try await bindEndpoint(receiver, incarnation: incarnation)
        let sourcePort = try await bindEndpoint(manager.agent(source), incarnation: sourceIncarnation)
        try checkAdmission(input)
        let reply = try await signals.request(
            source: sourcePort, target: targetPort, using: Self.requestDescriptor(input.metadata.contract),
            request: try AgentProtocolRequest(input: input, operation: operation),
            envelope: SignalEnvelope(
                id: input.id, sessionID: input.sessionID, contract: input.metadata.contract,
                channel: input.metadata.topic, version: input.metadata.version, hops: input.metadata.hops,
                payloadBytes: bytes, expiresAt: input.metadata.deadline, control: operation == .cancel))
        guard reply.requestID == input.id else { throw CommunicationError.invalidPayload }
        return reply
    }
}
