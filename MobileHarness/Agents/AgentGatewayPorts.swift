import Actions
import AgentCore
import Foundation
import FunctionContracts
import Gateway

/// Composition inputs for peer delivery and role execution feedback.
public struct AgentGatewayConfiguration: Sendable {
    public let catalog: ActionCatalogSnapshot
    public let policy: CommunicationPolicy?
    public let signalSummary: @Sendable (AgentInput) -> String
    public let observedContracts: Set<String>
    public let observeEvent: (@Sendable (AgentInput) async throws -> Void)?
    public let publicationSettled: @Sendable (AgentInput, Set<AgentID>, [AgentID: String]) async -> Void
    public let sink: AgentOutputRouter.Sink
    public init(
        catalog: ActionCatalogSnapshot, policy: CommunicationPolicy? = nil,
        signalSummary: @escaping @Sendable (AgentInput) -> String = { _ in "" },
        observedContracts: Set<String> = [], observeEvent: (@Sendable (AgentInput) async throws -> Void)? = nil,
        publicationSettled: @escaping @Sendable (AgentInput, Set<AgentID>, [AgentID: String]) async -> Void = {
            _, _, _ in
        },
        sink: @escaping AgentOutputRouter.Sink = { _ in }
    ) {
        self.catalog = catalog
        self.policy = policy
        self.signalSummary = signalSummary
        self.observedContracts = observedContracts
        self.observeEvent = observeEvent
        self.publicationSettled = publicationSettled
        self.sink = sink
    }
}
public struct AgentGatewayCapabilities: Sendable {
    public let observations: AgentObservationAccess
    public let manager: AgentManager
    public let input: AgentPeerTransport
    public let output: AgentOutputRouter
    public let execution: any ActionExecutionEngine
    public let actions: ActionsContainer?

    init(
        observations: AgentObservationAccess, manager: AgentManager, input: AgentPeerTransport,
        output: AgentOutputRouter, execution: any ActionExecutionEngine, actions: ActionsContainer? = nil
    ) {
        self.observations = observations
        self.manager = manager
        self.input = input
        self.output = output
        self.execution = execution
        self.actions = actions
    }
}
public struct AgentObservationSession: Sendable {
    let scope: GatewayObservationSession
    public let capabilities: AgentGatewayCapabilities
}
public struct AgentObservationAccess: Sendable {
    let access: GatewayObservationAccess
}
