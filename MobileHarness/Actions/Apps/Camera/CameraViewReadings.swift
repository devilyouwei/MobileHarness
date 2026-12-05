import Foundation
import FunctionContracts
import UI

final class CameraView: Sendable {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.camera
            let s = source.snapshot
            return try ActionStateProjection.snapshot(
                CameraViewFacts(
                    mode: s.settings.mode,
                    delaySeconds: s.settings.delaySeconds,
                    flash: s.settings.flash,
                    zoom: s.settings.zoom,
                    maximumZoom: s.settings.maximumZoom,
                    supportedFlash: s.settings.supportedFlash,
                    durationSeconds: s.settings.durationSeconds,
                    displayedPreviewID: s.previews.last?.id,
                    savedMediaID: s.savedMediaID,
                    countdown: s.countdown,
                    recordingPhase: s.recording.phase.rawValue,
                    recordingID: s.recording.id,
                    perceptionEnabled: s.perceptionEnabled,
                    lensOwner: s.lensOwner?.rawValue,
                    enabled: s.isEnabled,
                    visible: s.isVisible,
                    busy: s.isBusy || s.controlBusy || s.photoBusy,
                    facing: s.facing == .front ? "front" : "back",
                    needsSettings: s.needsSettings,
                    available: source.isAvailable))
        }
    }
}

@State(fields: .reflected)
struct CameraViewFacts: ActionStateReflecting {
    let mode: String
    let delaySeconds: Int
    let flash: String
    let zoom: Double
    let maximumZoom: Double
    let supportedFlash: [String]
    let durationSeconds: Int
    let displayedPreviewID: String?
    let savedMediaID: String?
    let countdown: Int?
    let recordingPhase: String
    let recordingID: String?
    let perceptionEnabled: Bool
    let lensOwner: String?
    let enabled: Bool
    let visible: Bool
    let busy: Bool
    let facing: String
    let needsSettings: Bool
    let available: Bool
}
