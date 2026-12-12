import Actions
import AgentCore
import Foundation
import FunctionContracts
import Gateway

extension AgentObservationAccess {
    @MainActor public func open(
        policy: CommunicationPolicy, observedContracts: Set<String>,
        observeEvent: @escaping @Sendable (AgentInput) async throws -> Void
    ) throws -> AgentObservationSession {
        let manager = AgentManager()
        let scope = try access.open()
        let execution = DetachedActionExecution()
        let input = AgentPeerTransport(
            manager: manager, policy: policy, signals: scope.capabilities.signals,
            admission: scope.capabilities.admission)
        let emptyCatalog = ActionCatalogSnapshot(revision: UUID(), entries: [])
        let output = AgentOutputRouter(
            manager: manager, requests: input, catalog: emptyCatalog,
            execution: execution, policy: policy,
            observedContracts: observedContracts, observeEvent: observeEvent, admission: scope.capabilities.admission,
            sink: { _ in })
        return AgentObservationSession(
            scope: scope,
            capabilities: .init(
                observations: self, manager: manager,
                input: input, output: output, execution: execution))
    }
    @MainActor public func close(_ session: AgentObservationSession) async throws {
        for descriptor in await session.capabilities.manager.descriptors() {
            try await session.capabilities.manager.remove(descriptor.id)
        }
        await session.capabilities.output.shutdown(closeResources: false)
        try await access.close(session.scope)
    }
}

@MainActor public final class AgentGatewayAssembly {
    private let manager: AgentManager
    private let input: AgentPeerTransport
    private let cognitive: AgentGatewayConfiguration
    public init(
        signals: SignalTransport, admission: GatewayAdmission,
        configuration: AgentGatewayConfiguration
    ) {
        let manager = AgentManager()
        let input = AgentPeerTransport(
            manager: manager, policy: configuration.policy, signals: signals,
            requestImplementations: AgentContracts.requestImplementations,
            eventImplementations: AgentContracts.eventImplementations,
            signalSummary: configuration.signalSummary, publicationSettled: configuration.publicationSettled,
            admission: admission)
        self.manager = manager
        self.input = input
        self.cognitive = configuration
    }
    public func bind(
        ports: GatewayCapabilities, observations: GatewayObservationAccess, actions: ActionsContainer
    ) throws -> AgentGatewayCapabilities {
        guard let engine = actions.executionEngine else { throw ActionsContainerError.unavailable }
        let input = self.input
        let output = AgentOutputRouter(
            manager: manager, requests: input, catalog: cognitive.catalog,
            execution: engine, policy: cognitive.policy,
            actionFeedback: .terminal, observedContracts: cognitive.observedContracts,
            observeEvent: cognitive.observeEvent, admission: ports.admission, sink: cognitive.sink)
        let feedback = output.feedback
        try actions.bindFeedback(
            .init(
                validate: { [manager] invocation, owner in
                    guard let owner, invocation.context.source == owner.endpoint,
                        invocation.context.sessionID == owner.sessionID,
                        !owner.sessionID.isEmpty, owner.sessionID.utf8.count <= 128,
                        !invocation.context.inputID.isEmpty, invocation.context.inputID.utf8.count <= 128
                    else { throw ActionExecutionError.invalidInvocation }
                    try await manager.validate(owner.agent, incarnation: owner.incarnation, sessionID: owner.sessionID)
                },
                deliver: { result in
                    do {
                        try await feedback.receiveActionResult(result, deadline: nil)
                        return .accepted
                    } catch CommunicationError.capacityExceeded {
                        return .retry
                    } catch {
                        return .closed
                    }
                },
                deliverStart: { await feedback.deliverActionStart($0) },
                deliverControl: { await feedback.deliverActionControl($0) }))
        return .init(
            observations: .init(access: observations), manager: manager, input: input,
            output: output, execution: engine, actions: actions)
    }
}

/// Stand-in for isolated observation scopes that have no Actions attached: every invocation is rejected.
private struct DetachedActionExecution: ActionExecutionEngine {
    func acquireRootChannel(for owner: ExecutionOwner) throws -> UUID { throw ActionSchedulingError.unavailable }
    public init() {}
    public func enqueue(invocation: ScheduledAction) async throws -> String {
        throw ActionExecutionError.missingHandler(invocation.call.actionPath)
    }
    public func finish(scope: ExecutionScope, source: ExecutionSource) async throws {}
    public func cancel(scope: ExecutionScope, source: ExecutionSource) async {}
    public func cancel(sessionID: String) async {}
    @discardableResult public func cancel(endpoint: String, incarnation: String, sessionID: String?) async -> Bool {
        true
    }
    public func execute(_ input: FunctionInvocation, owner: ExecutionOwner) async throws -> ActionCompletion {
        throw ActionExecutionError.missingHandler(input.call.actionPath)
    }
    public func finishBatchDelivery(_ batchID: String, owner: ExecutionOwner) async throws {}
    public func executionSnapshot() async -> ActionExecutionSnapshot {
        ActionExecutionSnapshot(revision: 0, records: [], evictedCount: 0)
    }
    public func lease(for owner: ExecutionOwner, resources: Set<ResourceID>) async -> ResourceLease? { nil }
    public func acquireLease(resources: Set<ResourceID>, owner: ExecutionOwner, duration: Duration) async throws
        -> ResourceLease
    { throw ResourceError.unknownResource }
    public func renewLease(_ lease: ResourceLease, owner: ExecutionOwner, duration: Duration) async throws
        -> ResourceLease
    { throw ResourceError.unknownResource }
    public func releaseLease(_ lease: ResourceLease, owner: ExecutionOwner) async throws {
        throw ResourceError.unknownResource
    }
    public func closeResources(endpoint: String, incarnation: String) async {}
    public func closeResources(sessionID: String) async {}
}
