import Foundation
import FunctionContracts
import UI

final class CameraView: Sendable {
    private let ui: UIContainer
    private let activity: CameraActivityState
    init(ui: UIContainer, activity: CameraActivityState) {
        self.ui = ui
        self.activity = activity
    }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.camera
            let s = source.snapshot
            return try ActionStateProjection.snapshot(
                CameraViewFacts(
                    mode: activity.settings.mode,
                    delaySeconds: activity.settings.delaySeconds,
                    flash: activity.settings.flash,
                    zoom: activity.settings.zoom,
                    maximumZoom: activity.settings.maximumZoom,
                    supportedFlash: activity.settings.supportedFlash,
                    durationSeconds: activity.settings.durationSeconds,
                    displayedPreviewID: s.previews.last?.id,
                    savedMediaID: activity.savedMediaID,
                    countdown: activity.countdown,
                    recordingPhase: activity.recording.phase.rawValue,
                    recordingID: activity.recording.id,
                    perceptionEnabled: activity.perceptionEnabled,
                    lensOwner: s.lensOwner?.rawValue,
                    enabled: activity.enabled,
                    visible: s.isVisible,
                    busy: activity.busy,
                    facing: activity.facing == .front ? "front" : "back",
                    needsSettings: activity.needsSettings,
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
