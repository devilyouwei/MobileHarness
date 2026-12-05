import Foundation
import FunctionContracts
import PlatformKit

final class CameraHardware: Sendable {
    private let vision: VisionContainer
    init(vision: VisionContainer) { self.vision = vision }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let telemetry = vision.currentCameraTelemetry
            let value = telemetry ?? CameraHardwareSnapshot()
            return try ActionStateProjection.snapshot(
                CameraHardwareFacts(
                    created: telemetry != nil, phase: value.phase.rawValue, running: value.running,
                    facing: value.facing.map { $0 == .front ? "front" : "back" }, photoWidth: value.photoWidth,
                    photoHeight: value.photoHeight, zoom: value.zoom, recording: value.recording,
                    importingMedia: vision.isImportingMedia))
        }
    }
}

@State(fields: .reflected)
struct CameraHardwareFacts: ActionStateReflecting {
    let created: Bool
    let phase: String
    let running: Bool
    let facing: String?
    let photoWidth: Int?
    let photoHeight: Int?
    let zoom: Double?
    let recording: Bool
    let importingMedia: Bool
}
