import Foundation
import FunctionContracts

final class CameraExecution: Sendable {
    private let read: @MainActor @Sendable () -> CameraExecutionFacts
    init(read: @escaping @MainActor @Sendable () -> CameraExecutionFacts) { self.read = read }

    func current() async throws -> MultimodalContextSnapshot {
        try Task.checkCancellation()
        return try await ActionStateProjection.snapshot(read())
    }
}

@State(fields: .reflected)
public struct CameraExecutionFacts: ActionStateReflecting {
    public let foreground: Bool
    public let workerActive: Bool
    public let recordingBlocksPhoto: Bool
    public let visionConnected: Bool
    public let problem: String?
    public init(
        foreground: Bool, workerActive: Bool, recordingBlocksPhoto: Bool, visionConnected: Bool, problem: String?
    ) {
        self.foreground = foreground
        self.workerActive = workerActive
        self.recordingBlocksPhoto = recordingBlocksPhoto
        self.visionConnected = visionConnected
        self.problem = problem
    }
}
