import Foundation
import FunctionContracts

final class ArmConnection: Sendable {
    private let service: NexArmControlService
    init(service: NexArmControlService) { self.service = service }

    func current() async throws -> MultimodalContextSnapshot {
        try await ActionStateProjection.snapshot(service.observation())
    }
}

@State(fields: .reflected)
struct ArmConnectionFacts: ActionStateReflecting {
    let connected: Bool
    let controlAvailable: Bool
    let phase: String
    let nativePhase: String
    let power: String
    let scanning: Bool
    let revision: UInt64
    let nativeFault: Bool
    let positionsCounts: [Int]?
    let feedbackAgeSeconds: Double?
    let feedbackFresh: Bool
    let trackingTargetCounts: [Int]?
    let jogging: Bool
    let tracking: Bool
    let foreground: Bool
    let cleanupPending: Bool
    let recovery: String
    let connectionID: String
    let feedbackHealthy: Bool?
    let queriesQuarantined: Bool
    let problem: String?
    let motion: ArmMotionFacts?
}

@State(fields: .reflected)
struct ArmMotionFacts: ActionStateReflecting {
    let busy: Bool
    let lockedMotors: [Int]
    let resultRevision: UInt64
    let faulted: Bool
    let motors: [ArmMotorFacts]
}

@State(fields: .reflected)
struct ArmMotorFacts: ActionStateReflecting {
    let id: Int
    let targetCounts: Int?
    let lastTargetCounts: Int?
    let lastObservedCounts: Int?
    let lastResult: String?
    let lastFailure: String?
}
