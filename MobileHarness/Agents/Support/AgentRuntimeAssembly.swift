import Actions
import AgentCore
import Foundation
import FunctionContracts
import Gateway

/// A direct-only host needs the catalog, owner registry and executor from one installation.
extension AgentActionPorts {
    @MainActor init(_ actions: ActionsContainer, scheduling: Bool = true) throws {
        let ports = try actions.executionPorts
        self.init(
            catalog: try actions.catalog(), owners: ports.owners, shell: scheduling ? try actions.shell : nil,
            direct: ports.direct)
    }
}

extension AgentObservationAccess {
    @MainActor public func open(
        policy: CommunicationPolicy, observedContracts: Set<String>,
        observeEvent: @escaping @Sendable (AgentInput) async throws -> Void
    ) throws -> AgentObservationSession {
        let manager = AgentManager()
        let scope = try access.open()
        let input = AgentPeerTransport(
            manager: manager, policy: policy, signals: scope.capabilities.signals,
            admission: scope.capabilities.admission)
        let output = AgentOutputRouter(
            manager: manager, requests: input, actions: nil, policy: policy,
            observedContracts: observedContracts, observeEvent: observeEvent, admission: scope.capabilities.admission,
            sink: { _ in })
        return AgentObservationSession(
            scope: scope,
            capabilities: .init(
                observations: self, manager: manager,
                output: output))
    }
    @MainActor public func close(_ session: AgentObservationSession) async throws {
        for descriptor in await session.capabilities.manager.descriptors() {
            try await session.capabilities.manager.remove(descriptor.id)
        }
        await session.capabilities.output.shutdown()
        try await access.close(session.scope)
    }
}

@MainActor public final class AgentRuntimeAssembly {
    private let manager: AgentManager
    private let input: AgentPeerTransport
    private let admission: GatewayAdmission
    private let configuration: AgentRuntimeConfiguration
    public init(
        signals: SignalTransport, admission: GatewayAdmission,
        configuration: AgentRuntimeConfiguration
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
        self.admission = admission
        self.configuration = configuration
    }
    public func bind(
        observations: GatewayObservationAccess, actions: ActionsContainer
    ) throws -> AgentRuntimePorts {
        let output = AgentOutputRouter(
            manager: manager, requests: input, actions: try AgentActionPorts(actions), policy: configuration.policy,
            observedContracts: configuration.observedContracts,
            observeEvent: configuration.observeEvent, admission: admission, sink: configuration.sink)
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
            observations: .init(access: observations), manager: manager,
            output: output, actions: actions)
    }
}
