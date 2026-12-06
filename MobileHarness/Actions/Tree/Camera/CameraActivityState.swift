import UI

/// Camera owns these transitions. Its UI projection, reflected State and Island share one lifetime.
@MainActor public final class CameraActivityState {
    private let presentation: any CameraPresenting
    private let island: IslandState?
    private var foreground = true
    var settings = CameraSettings() { didSet { presentation.present(.settings(settings)) } }
    var enabled = false { didSet { presentation.present(.isEnabled(enabled)) } }
    var perceptionEnabled = false { didSet { presentation.present(.perceptionEnabled(perceptionEnabled)) } }
    var facing: CameraDirection = .front { didSet { presentation.present(.facing(facing)) } }
    var needsSettings = false { didSet { presentation.present(.needsSettings(needsSettings)) } }
    var savedPreviewID: String? { didSet { presentation.present(.savedPreviewID(savedPreviewID)) } }
    var savedMediaID: String? { didSet { presentation.present(.savedMediaID(savedMediaID)) } }
    var workerBusy = false { didSet { presentation.present(.isBusy(workerBusy)) } }
    var controlBusy = false { didSet { presentation.present(.controlBusy(controlBusy)) } }
    var photoBusy = false {
        didSet {
            presentation.present(.photoBusy(photoBusy))
            refreshIsland()
        }
    }
    var countdown: Int? {
        didSet {
            presentation.present(.countdown(countdown))
            refreshIsland()
        }
    }
    var recording = CameraRecordingPresentation() {
        didSet {
            presentation.present(.recording(recording))
            refreshIsland()
        }
    }
    var pendingPhoto = false { didSet { refreshIsland() } }
    var busy: Bool { workerBusy || controlBusy || photoBusy }

    public init(presentation: any CameraPresenting, island: IslandState? = nil) {
        self.presentation = presentation
        self.island = island
    }
    func reportConfigurationFailure() {
        presentation.present(.message("Could not restore capture settings."))
    }
    func setForeground(_ value: Bool) {
        foreground = value
        refreshIsland()
    }
    private func refreshIsland() {
        guard let island, island.available else { return }
        do { try island.publishSlot(owner: "Camera", content: foreground ? content : nil) } catch {
            island.report(error)
        }
    }
    private var content: IslandContent? {
        if let remaining = countdown {
            return .init(
                title: "Photo countdown", subtitle: "\(remaining) s", primary: .symbol(name: "timer"),
                priority: .critical,
                secondary: .progress(1 / Double(max(1, remaining))),
                liveActivity: true, localizedLabels: true)
        }
        if photoBusy {
            return .init(
                title: "Processing photo", primary: .symbol(name: "camera.aperture"), priority: .critical,
                secondary: .loading, localizedLabels: true)
        }
        if recording.active {
            let title =
                recording.phase == .starting
                ? "Starting recording" : recording.phase == .finishing ? "Finalizing the recording" : "Recording"
            return .init(
                title: title, subtitle: "Listening paused", primary: .symbol(name: "video.fill"), tone: .recording,
                priority: .attention,
                secondary: recording.phase == .recording
                    ? .symbol(name: "record.circle.fill", effect: .pulse) : .loading,
                startedAt: recording.phase == .recording ? recording.startedAt : nil,
                liveActivity: true, localizedLabels: true)
        }
        if recording.phase == .ready {
            return .init(
                title: "Recording ready", subtitle: "Open the camera to save or discard",
                primary: .symbol(name: "video"),
                priority: .high, localizedLabels: true)
        }
        if pendingPhoto {
            return .init(
                title: "Photo ready to save", subtitle: "Open the camera to view or save",
                primary: .symbol(name: "photo"),
                priority: .high, localizedLabels: true)
        }
        return nil
    }
}
