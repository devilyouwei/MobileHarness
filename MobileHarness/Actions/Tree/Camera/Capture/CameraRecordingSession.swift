import Foundation
import FunctionContracts
import PlatformKit
import StorageCore
import StorageMedia
import UI

/// One recording and one pending clip, owned independently of window rendering.
@MainActor final class CameraRecordingSession {
    private let camera: any CameraCapturing
    private let inspect: @Sendable (URL) async throws -> NativeMovieInfo
    private let sample: @Sendable (URL, Double, String) async throws -> [CameraFrameSelection.Sample]
    private let photos: MediaStore
    private let activityState: CameraActivityState
    private let presentation: any CameraPresenting
    private let foreground: @MainActor () -> Bool
    private let acquireAudio: @MainActor () async throws -> Void
    private let releaseAudio: @MainActor (Bool) async throws -> Void
    private let activity: @MainActor (String?) -> Void
    private var startTask: Task<CameraVideoReceipt, any Error>?
    private var completion: Task<CameraVideoReceipt, any Error>?
    private var recordingNumber: UInt64 = 0
    private var nativeID: String?
    private var audioHeld = false
    private var mayResumeAudio = true
    func invalidateForeground() { mayResumeAudio = false }
    private var mutating = false
    private struct Clip {
        let id: String
        let movie: CameraMovie
        let capturedAt: Date
        var info: NativeMovieInfo?
        var mediaID: String?
    }
    private var clip: Clip?
    private var video: CameraVideoFacts?
    private var images: [ContextImage] = []
    private var revision: UInt64 = 0
    func snapshot() throws -> MultimodalContextSnapshot {
        .init(facts: try JSONEncoder().encode(video), revision: revision, images: images)
    }
    private func clearPreview() {
        video = nil
        images.removeAll()
        revision &+= 1
    }
    private var saved: CameraVideoReceipt?
    var busy: Bool { startTask != nil || audioHeld || mutating || activityState.recording.active }
    var changing: Bool {
        startTask != nil || mutating || activityState.recording.phase == .finishing
    }
    func requirePhotoAccess() throws {
        guard !busy else {
            throw ActionExecutionFailure(code: .resourceBusy, message: "The camera is recording or finalizing a video.")
        }
    }
    var hasClip: Bool { clip != nil }
    var id: String? { clip?.id ?? (nativeID == nil ? nil : activityState.recording.id) }
    init(
        camera: any CameraCapturing, photos: MediaStore, presentation: any CameraPresenting,
        activityState: CameraActivityState,
        foreground: @escaping @MainActor () -> Bool,
        acquireAudio: @escaping @MainActor () async throws -> Void,
        releaseAudio: @escaping @MainActor (Bool) async throws -> Void,
        activity: @escaping @MainActor (String?) -> Void,
        sample: @escaping @Sendable (URL, Double, String) async throws -> [CameraFrameSelection.Sample] =
            CameraFrameSelection.sample,
        inspect: @escaping @Sendable (URL) async throws -> NativeMovieInfo = NativeAlbumMovie.inspect
    ) {
        self.activityState = activityState
        self.inspect = inspect
        self.sample = sample
        self.camera = camera
        self.photos = photos
        self.presentation = presentation
        self.foreground = foreground
        self.acquireAudio = acquireAudio
        self.releaseAudio = releaseAudio
        self.activity = activity
    }
    private func phase(_ phase: CameraRecordingPresentation.Phase, id: String? = nil) {
        var value = activityState.recording
        value.phase = phase
        if let id { value.id = id }
        if phase == .recording { value.startedAt = Date() }
        if phase == .idle { value = .init() }
        activityState.recording = value
        activity(phase == .recording ? "Recording" : phase == .finishing ? "Finalizing" : nil)
    }
    func start(duration: Int) async throws -> CameraVideoReceipt {
        guard CameraCaptureLimits.recordingDurationSeconds.contains(duration) else {
            throw ActionArguments.ValidationError.invalidValue("durationSeconds")
        }
        guard foreground() else { throw CameraControlError.notForeground }
        guard !busy, clip == nil else { throw CameraControlError.busy }
        mayResumeAudio = true
        phase(.idle)
        phase(.starting)
        presentation.present(.message(nil))
        presentation.present(.photoMessage(nil))
        var display = activityState.recording
        display.durationLimit = duration
        activityState.recording = display
        let task = Task<CameraVideoReceipt, any Error> {
            do {
                let current = activityState.settings
                if current.mode != "video" || current.flash != "off" || current.durationSeconds != duration {
                    try await CameraCaptureConfiguration.apply(
                        .init(
                            mode: "video", delaySeconds: current.delaySeconds, flash: "off", zoom: current.zoom,
                            durationSeconds: duration), camera: camera, activityState: activityState)
                }
                try Task.checkCancellation()
                guard foreground() else { throw CameraControlError.notForeground }
                audioHeld = true
                try await acquireAudio()
                try Task.checkCancellation()
                guard foreground() else { throw CameraControlError.notForeground }
                let rotation = try await presentation.waitForPhotoCaptureRotation()
                try Task.checkCancellation()
                guard foreground() else { throw CameraControlError.notForeground }
                guard recordingNumber < UInt64.max else { throw CameraControlError.unavailable }
                let native = try await camera.beginRecording(durationSeconds: duration, rotation: CGFloat(rotation))
                clearPreview()
                nativeID = native
                recordingNumber += 1
                let id = "recording_\(recordingNumber)"
                phase(.recording, id: id)
                let capturedAt = Date()
                completion = Task { try await finish(native: native, id: id, capturedAt: capturedAt) }
                if Task.isCancelled {
                    _ = try? await camera.stopRecording(native)
                    _ = await completion?.result
                    throw CancellationError()
                }
                return CameraVideoReceipt(recordingID: id, state: "recording")
            } catch {
                phase(.failed)
                presentation.present(
                    .message(recordingMessage(error, fallback: "Could not start recording. Try again.")))
                let original = error
                do { try await returnAudio() } catch {
                    throw CameraRecordingCleanupFailure(primary: original, cleanup: error)
                }
                throw original
            }
        }
        startTask = task
        defer { startTask = nil }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
    private func returnAudio() async throws {
        guard audioHeld else { return }
        defer { audioHeld = false }
        try await releaseAudio(mayResumeAudio && foreground())
    }
    private func finish(native: String, id: String, capturedAt: Date) async throws -> CameraVideoReceipt {
        do {
            let movie = try await camera.waitForRecording(native)
            nativeID = nil
            clip = Clip(id: id, movie: movie, capturedAt: capturedAt)
            phase(.finishing, id: id)
            let receipt = try await prepareClip()
            try await returnAudio()
            return receipt
        } catch {
            nativeID = nil
            phase(.failed, id: id)
            presentation.present(.message(recordingMessage(error, fallback: "Could not finish recording.")))
            let original = error
            do { try await returnAudio() } catch {
                throw CameraRecordingCleanupFailure(primary: original, cleanup: error)
            }
            throw original
        }
    }
    private func prepareClip() async throws -> CameraVideoReceipt {
        guard var selected = clip else { throw CameraControlError.unavailable }
        let info = try await inspect(selected.movie.file)
        guard let bytes = try selected.movie.file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            bytes > 0, bytes <= 512 * 1024 * 1024, info.duration.isFinite, (0...605).contains(info.duration),
            info.duration > 0
        else { throw CameraControlError.unavailable }
        selected.info = info
        clip = selected
        let samples: [CameraFrameSelection.Sample]
        do {
            samples = try await sample(selected.movie.file, info.duration, selected.id)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Decoding stills is independent of saving a validated movie. Surface missing frames to the caller.
            samples = []
        }
        images = samples.map(\.image)
        video = CameraVideoFacts(
            recordingID: selected.id, mimeType: "video/quicktime", byteCount: bytes,
            durationSeconds: info.duration, width: info.width, height: info.height, nominalFPS: info.frameRate,
            hasAudio: info.hasAudio, capturedAt: selected.capturedAt.ISO8601Format(),
            stopReason: selected.movie.stopReason,
            mediaID: nil,
            visualInput: samples.isEmpty
                ? "Frame extraction failed. Only video metadata is available."
                : "Sampled stills only. The full video, intervening events and audio are not provided.",
            sampledFrames: samples.map { .init(imageID: $0.image.id, timeSeconds: $0.seconds) })
        revision &+= 1
        presentation.present(.recordedVideo(.init(id: selected.id, file: selected.movie.file, duration: info.duration)))
        phase(.ready, id: selected.id)
        presentation.present(
            .message(
                selected.movie.stopReason == "sizeLimit"
                    ? "The recording reached the file size limit. Save or discard it." : nil))
        return CameraVideoReceipt(
            recordingID: selected.id, state: "ready",
            durationSeconds: info.duration, stopReason: selected.movie.stopReason)
    }
    func stop(_ id: String) async throws -> CameraVideoReceipt {
        guard self.id == id || activityState.recording.id == id, let completion else {
            throw CameraControlError.unavailable
        }
        if let nativeID {
            phase(.finishing)
            // The completion owner may win the native-finish race; its actual result remains authoritative.
            do { _ = try await camera.stopRecording(nativeID) } catch { return try await completion.value }
        }
        return try await completion.value
    }
    func background() async {
        startTask?.cancel()
        _ = await startTask?.result
        if let nativeID { _ = try? await camera.stopRecording(nativeID) }
        _ = await completion?.result
    }
    func save(_ id: String) async throws -> CameraVideoReceipt {
        if let saved, saved.recordingID == id { return saved }
        guard !busy, clip?.id == id else { throw CameraControlError.busy }
        mutating = true
        defer { mutating = false }
        if clip?.info == nil { _ = try await prepareClip() }
        guard var selected = clip, let info = selected.info else { throw CameraControlError.unavailable }
        if selected.mediaID == nil {
            let id = try await photos.saveVideo(
                selected.movie.file,
                metadata: .init(
                    mime: "video/quicktime", width: info.width,
                    height: info.height, capturedAt: selected.capturedAt, origin: "camera"))
            selected.mediaID = id
            clip = selected
            video?.mediaID = id
            revision &+= 1
        }
        guard let mediaID = selected.mediaID else { throw CameraControlError.unavailable }
        // A cleanup retry reuses the committed ID and never writes another copy.
        try removeTemporary(selected.movie.file)
        let receipt = CameraVideoReceipt(
            recordingID: id, state: "saved", mediaID: mediaID,
            durationSeconds: info.duration, stopReason: selected.movie.stopReason, fileName: mediaID + ".mov")
        saved = receipt
        clip = nil
        presentation.present(.recordedVideo(nil))
        phase(.idle)
        presentation.present(.photoMessage("Video saved in the app album."))
        return receipt
    }
    func ignore(_ id: String) async throws -> CameraVideoReceipt {
        guard !busy, let selected = clip, selected.id == id else { throw CameraControlError.busy }
        mutating = true
        defer { mutating = false }
        try removeTemporary(selected.movie.file)
        clearPreview()
        clip = nil
        presentation.present(.recordedVideo(nil))
        phase(.idle)
        return CameraVideoReceipt(recordingID: id, state: "ignored")
    }
    func clear() throws {
        guard !busy else { throw CameraControlError.busy }
        if let clip { try removeTemporary(clip.movie.file) }
        clip = nil
        saved = nil
        completion = nil
        clearPreview()
        presentation.present(.recordedVideo(nil))
        phase(.idle)
    }
    private func recordingMessage(_ error: any Error, fallback: String) -> String {
        if let native = error as? PlatformError {
            switch native {
            case .busy: return "The microphone is in use. Stop other audio operations and try again."
            case .unavailable, .stopped: return "Camera or audio session unavailable. Open the camera again."
            }
        }
        if error as? CameraError == .permissionDenied {
            return "Allow camera and microphone access in System Settings."
        }
        return fallback
    }
    private func removeTemporary(_ file: URL) throws {
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}

private struct CameraRecordingCleanupFailure: Error, LocalizedError {
    let primary: any Error
    let cleanup: any Error
    var errorDescription: String? { primary.localizedDescription + "; cleanup failed: " + cleanup.localizedDescription }
}

/// Shared native configuration transaction for explicit settings and recording preparation.
@MainActor enum CameraCaptureConfiguration {
    static func preparePhoto(camera: any CameraCapturing, activityState: CameraActivityState) async throws {
        let current = activityState.settings
        guard current.mode != "photo" else { return }
        try await apply(
            .init(
                mode: "photo", delaySeconds: current.delaySeconds, flash: current.flash,
                zoom: current.zoom, durationSeconds: current.durationSeconds),
            camera: camera, activityState: activityState)
    }
    static func applyUpdate(
        _ update: CameraCaptureSettings.Update, camera: any CameraCapturing, activityState: CameraActivityState
    ) async throws {
        let current = activityState.settings
        try await apply(
            .init(
                mode: update.mode ?? current.mode, delaySeconds: update.delaySeconds ?? current.delaySeconds,
                flash: update.flash ?? current.flash, zoom: update.zoom ?? current.zoom,
                durationSeconds: update.durationSeconds ?? current.durationSeconds),
            camera: camera, activityState: activityState)
    }
    static func apply(
        _ settings: CameraCaptureSettings, camera: any CameraCapturing, activityState: CameraActivityState
    ) async throws {
        try settings.validate()
        try Task.checkCancellation()
        let previous = activityState.settings
        let configured: CameraPhotoConfiguration
        do {
            try await camera.setVideoMode(settings.mode == "video")
            try Task.checkCancellation()
            configured = try await camera.configurePhoto(
                flash: CameraFlash(rawValue: settings.flash) ?? .off, zoom: settings.zoom)
            try Task.checkCancellation()
        } catch {
            let original = error
            // Configuration can partially commit. Join rollback with an uncancelled owner.
            let cleanup = Task {
                try await camera.setVideoMode(previous.mode == "video")
                _ = try await camera.configurePhoto(
                    flash: CameraFlash(rawValue: previous.flash) ?? .off, zoom: previous.zoom)
            }
            do { try await cleanup.value } catch {
                activityState.reportConfigurationFailure()
                throw NativeCleanupFailure(errors: [original, error])
            }
            throw original
        }
        var display = CameraSettings()
        display.mode = settings.mode
        display.delaySeconds = settings.delaySeconds
        display.flash = configured.flash.rawValue
        display.zoom = configured.zoom
        display.durationSeconds = settings.durationSeconds
        display.maximumZoom = configured.maximumZoom
        display.supportedFlash = configured.supportedFlash.map(\.rawValue)
        activityState.settings = display
    }
}
