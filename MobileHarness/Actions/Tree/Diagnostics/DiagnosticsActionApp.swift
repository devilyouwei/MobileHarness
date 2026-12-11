import Foundation
import FunctionContracts

@Node(path: "Diagnostics", doc: "Diagnostics")
public final class DiagnosticsActionApp: CapabilityModule, CompiledActionApp {
    static func bind(
        diagnostics: DiagnosticsSources?
    ) -> ActionAppBinding {
        .init(
            DiagnosticsActionApp.self,
            [
                DiagnosticsActionApp(
                    agents: diagnostics?.agents.map { DiagnosticsAgents(read: $0) },
                    application: diagnostics?.application.map { DiagnosticsApplication(read: $0) },
                    gateway: diagnostics?.gateway.map { DiagnosticsGateway(read: $0) },
                    model: diagnostics?.model.map { DiagnosticsModel(read: $0) },
                    storage: diagnostics?.storage.map { DiagnosticsStorage(read: $0) })
            ])
    }

    private let agentsSource: DiagnosticsAgents?
    private let applicationSource: DiagnosticsApplication?
    private let gatewaySource: DiagnosticsGateway?
    private let modelSource: DiagnosticsModel?
    private let storageSource: DiagnosticsStorage?
    init(
        agents: DiagnosticsAgents? = nil,
        application: DiagnosticsApplication? = nil,
        gateway: DiagnosticsGateway? = nil,
        model: DiagnosticsModel? = nil,
        storage: DiagnosticsStorage? = nil
    ) {
        self.agentsSource = agents
        self.applicationSource = application
        self.gatewaySource = gateway
        self.modelSource = model
        self.storageSource = storage
    }

    public var definitions: [ActionFunction] { nodeFunctions }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            switch state.declaration.path.function {
            case "agents": return agentsSource != nil
            case "application": return applicationSource != nil
            case "gateway": return gatewaySource != nil
            case "model": return modelSource != nil
            case "storage": return storageSource != nil
            default: return false
            }
        }
    }

    @State(name: "agents", type: DiagnosticsAgentsFacts.stateSchema)
    public func agents() async throws -> MultimodalContextSnapshot {
        guard let source = agentsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "storage", type: DiagnosticsStorageFacts.stateSchema)
    public func storage() async throws -> MultimodalContextSnapshot {
        guard let source = storageSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "model", type: DiagnosticsModelFacts.stateSchema)
    public func model() async throws -> MultimodalContextSnapshot {
        guard let source = modelSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "application", type: DiagnosticsApplicationFacts.stateSchema)
    public func application() async throws -> MultimodalContextSnapshot {
        guard let source = applicationSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "gateway", type: DiagnosticsGatewayFacts.stateSchema)
    public func gateway() async throws -> MultimodalContextSnapshot {
        guard let source = gatewaySource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

}
