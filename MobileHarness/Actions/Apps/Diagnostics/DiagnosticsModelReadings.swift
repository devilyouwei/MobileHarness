import Foundation
import FunctionContracts

public final class DiagnosticsModel: Sendable {
    private let read: @MainActor @Sendable () async throws -> DiagnosticsModelFacts
    public init(read: @escaping @MainActor @Sendable () async throws -> DiagnosticsModelFacts) { self.read = read }

    func current() async throws -> MultimodalContextSnapshot { try await ActionStateProjection.snapshot(read()) }
}

@State(fields: .reflected)
public struct DiagnosticsModelFacts: ActionStateReflecting {
    public let started: Bool
    public let stopped: Bool
    public let cleanupJoined: Bool
    public let failureCode: String?
    public let assembled: Bool
    public let closed: Bool
    public let preparationWaiters: Int
    public let updating: Bool
    public let preferCustomRecognition: Bool
    public let preferCustomSynthesis: Bool
    public let resources: [DiagnosticModelResource]
    public let transfers: DiagnosticModelTransfers?
    public init(
        started: Bool, stopped: Bool, cleanupJoined: Bool, failureCode: String?, assembled: Bool, closed: Bool,
        preparationWaiters: Int, updating: Bool, preferCustomRecognition: Bool, preferCustomSynthesis: Bool,
        resources: [DiagnosticModelResource], transfers: DiagnosticModelTransfers?
    ) {
        self.started = started
        self.stopped = stopped
        self.cleanupJoined = cleanupJoined
        self.failureCode = failureCode
        self.assembled = assembled
        self.closed = closed
        self.preparationWaiters = preparationWaiters
        self.updating = updating
        self.preferCustomRecognition = preferCustomRecognition
        self.preferCustomSynthesis = preferCustomSynthesis
        self.resources = resources
        self.transfers = transfers
    }
}

@State(fields: .reflected)
public struct DiagnosticModelResource: ActionStateReflecting {
    public let id: String
    public let phase: String
    public let inferenceActive: Bool
    public init(id: String, phase: String, inferenceActive: Bool) {
        self.id = id
        self.phase = phase
        self.inferenceActive = inferenceActive
    }
}

@State(fields: .reflected)
public struct DiagnosticModelTransfers: ActionStateReflecting {
    public let restored: Bool
    public let queued: Int
    public let transfers: Int
    public let deleting: Int
    public let failures: Int
    public let closed: Bool
    public init(restored: Bool, queued: Int, transfers: Int, deleting: Int, failures: Int, closed: Bool) {
        self.restored = restored
        self.queued = queued
        self.transfers = transfers
        self.deleting = deleting
        self.failures = failures
        self.closed = closed
    }
}
