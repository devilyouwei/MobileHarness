import FunctionContracts

public enum DiagnosticsReadError: Error, Equatable, Sendable { case unavailable }

/// App-bound typed inputs. Only Actions creates State metadata, paths and serialized context.
public struct DiagnosticsSources: Sendable {
    public let model: (@MainActor @Sendable () async throws -> DiagnosticsModelFacts)?
    public let storage: (@MainActor @Sendable () async throws -> DiagnosticsStorageFacts)?
    public let gateway: (@MainActor @Sendable () async throws -> DiagnosticsGatewayFacts)?
    public let application: (@MainActor @Sendable () async throws -> DiagnosticsApplicationFacts)?
    public let agents: (@MainActor @Sendable () async throws -> DiagnosticsAgentsFacts)?
    public init(
        model: (@MainActor @Sendable () async throws -> DiagnosticsModelFacts)? = nil,
        storage: (@MainActor @Sendable () async throws -> DiagnosticsStorageFacts)? = nil,
        gateway: (@MainActor @Sendable () async throws -> DiagnosticsGatewayFacts)? = nil,
        application: (@MainActor @Sendable () async throws -> DiagnosticsApplicationFacts)? = nil,
        agents: (@MainActor @Sendable () async throws -> DiagnosticsAgentsFacts)? = nil
    ) {
        self.model = model
        self.storage = storage
        self.gateway = gateway
        self.application = application
        self.agents = agents
    }
}
