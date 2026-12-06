import Foundation
import FunctionContracts

public final class DiagnosticsApplication: Sendable {
    private let read: @MainActor @Sendable () async throws -> DiagnosticsApplicationFacts
    public init(read: @escaping @MainActor @Sendable () async throws -> DiagnosticsApplicationFacts) {
        self.read = read
    }

    func current() async throws -> MultimodalContextSnapshot { try await ActionStateProjection.snapshot(read()) }
}

@State(fields: .reflected)
public struct DiagnosticsApplicationFacts: ActionStateReflecting {
    public let platformStarted: Bool
    public let platformAvailable: Bool
    public let platformStopped: Bool
    public let platformCleanupJoined: Bool
    public let platformFailureCode: String?
    public let audioOwner: String?
    public let audioInstances: Int
    public let uiStarted: Bool
    public let uiAvailable: Bool
    public let uiStopped: Bool
    public let uiCleanupJoined: Bool
    public let rejectedUIUpdates: UInt64
    public let actionsPhase: String
    public let preparedActions: Int
    public let executingActions: Int
    public let actionWorkers: Int
    public init(
        platformStarted: Bool, platformAvailable: Bool, platformStopped: Bool, platformCleanupJoined: Bool,
        platformFailureCode: String?, audioOwner: String?, audioInstances: Int, uiStarted: Bool, uiAvailable: Bool,
        uiStopped: Bool, uiCleanupJoined: Bool,
        rejectedUIUpdates: UInt64, actionsPhase: String, preparedActions: Int, executingActions: Int, actionWorkers: Int
    ) {
        self.platformStarted = platformStarted
        self.platformAvailable = platformAvailable
        self.platformStopped = platformStopped
        self.platformCleanupJoined = platformCleanupJoined
        self.platformFailureCode = platformFailureCode
        self.audioOwner = audioOwner
        self.audioInstances = audioInstances
        self.uiStarted = uiStarted
        self.uiAvailable = uiAvailable
        self.uiStopped = uiStopped
        self.uiCleanupJoined = uiCleanupJoined
        self.rejectedUIUpdates = rejectedUIUpdates
        self.actionsPhase = actionsPhase
        self.preparedActions = preparedActions
        self.executingActions = executingActions
        self.actionWorkers = actionWorkers
    }
}
