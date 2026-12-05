import Foundation
import FunctionContracts

public final class DiagnosticsAgents: Sendable {
    private let read: @MainActor @Sendable () async throws -> DiagnosticsAgentsFacts
    public init(read: @escaping @MainActor @Sendable () async throws -> DiagnosticsAgentsFacts) { self.read = read }

    func current() async throws -> MultimodalContextSnapshot { try await ActionStateProjection.snapshot(read()) }
}

@State(fields: .reflected)
public struct DiagnosticsAgentsFacts: ActionStateReflecting {
    public let available: Bool
    public let stopped: Bool
    public let foregroundRequested: Bool
    public let failureCode: String?
    public let roles: [DiagnosticAgentRole]
    public init(
        available: Bool, stopped: Bool, foregroundRequested: Bool, failureCode: String?, roles: [DiagnosticAgentRole]
    ) {
        self.available = available
        self.stopped = stopped
        self.foregroundRequested = foregroundRequested
        self.failureCode = failureCode
        self.roles = roles
    }
}

@State(fields: .reflected)
public struct DiagnosticAgentRole: ActionStateReflecting {
    public let id: String
    public let phase: String?
    public let queuedInputs: Int?
    public let processedInputs: Int?
    public let installed: Bool
    public let closed: Bool
    public init(id: String, phase: String?, queuedInputs: Int?, processedInputs: Int?, installed: Bool, closed: Bool) {
        self.id = id
        self.phase = phase
        self.queuedInputs = queuedInputs
        self.processedInputs = processedInputs
        self.installed = installed
        self.closed = closed
    }
}
