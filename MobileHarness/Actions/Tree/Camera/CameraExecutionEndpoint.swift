import Foundation
import FunctionContracts

/// Camera invocation admission and typed forwarding. Native ownership stays with CameraCoordinator.
@MainActor public final class CameraExecutionEndpoint: CameraControlCapability {
    public func videoSnapshot() async throws -> MultimodalContextSnapshot { try await camera.videoSnapshot() }
    public func previewSnapshot() async throws -> MultimodalContextSnapshot { try await camera.previewSnapshot() }
    private nonisolated let camera: any CameraControlCapability
    public init(camera: any CameraControlCapability) { self.camera = camera }
    public func startRecording(durationSeconds: Int?, invocation: any FunctionInput) async throws -> CameraVideoReceipt
    {
        try invocation.requireActiveCall()
        return try await camera.startRecording(durationSeconds: durationSeconds, invocation: invocation)
    }
    public func stopRecording(_ id: String, invocation: any FunctionInput) async throws -> CameraVideoReceipt {
        try invocation.requireActiveCall()
        return try await camera.stopRecording(id, invocation: invocation)
    }
    public func saveVideo(_ id: String, invocation: any FunctionInput) async throws -> CameraVideoReceipt {
        try invocation.requireActiveCall()
        return try await camera.saveVideo(id, invocation: invocation)
    }
    public func ignoreVideo(_ id: String, invocation: any FunctionInput) async throws -> CameraVideoReceipt {
        try invocation.requireActiveCall()
        return try await camera.ignoreVideo(id, invocation: invocation)
    }
    public func configureCapture(_ settings: CameraCaptureSettings.Update, invocation: any FunctionInput) async throws {
        try invocation.requireActiveCall()
        try await camera.configureCapture(settings, invocation: invocation)
    }
    public func setPerceptionEnabled(_ enabled: Bool, invocation: any FunctionInput) async throws {
        try invocation.requireActiveCall()
        try await camera.setPerceptionEnabled(enabled, invocation: invocation)
    }
    public func flipPerception(_ facing: CameraActions.Facing, invocation: any FunctionInput) async throws {
        try invocation.requireActiveCall()
        try await camera.flipPerception(facing, invocation: invocation)
    }
    public func savePhoto(_ id: String?, invocation: any FunctionInput) async throws -> CameraPhotoCommandReceipt {
        try invocation.requireActiveCall()
        return try await camera.savePhoto(id, invocation: invocation)
    }
    public func loadPreviewImage(_ id: String, invocation: any FunctionInput) async throws -> String {
        try invocation.requireActiveCall()
        return try await camera.loadPreviewImage(id, invocation: invocation)
    }
    public func loadPreviewImages(_ ids: [String], invocation: any FunctionInput) async throws -> String {
        try invocation.requireActiveCall()
        return try await camera.loadPreviewImages(ids, invocation: invocation)
    }
    public func saveAllPhotos(invocation: any FunctionInput) async throws -> CameraPhotoBatchReceipt {
        try invocation.requireActiveCall()
        return try await camera.saveAllPhotos(invocation: invocation)
    }
    public func unloadPreviewImage(_ id: String, invocation: any FunctionInput) async throws {
        try invocation.requireActiveCall()
        try await camera.unloadPreviewImage(id, invocation: invocation)
    }
    public func takePhoto(delaySeconds: Int?, invocation: any FunctionInput) async throws -> CameraPhotoReceipt {
        try invocation.requireActiveCall()
        return try await camera.takePhoto(delaySeconds: delaySeconds, invocation: invocation)
    }
    public func setEnabled(_ enabled: Bool, invocation: any FunctionInput) async throws {
        try invocation.requireActiveCall()
        try await camera.setEnabled(enabled, invocation: invocation)
    }
    public func flip(_ facing: CameraActions.Facing, invocation: any FunctionInput) async throws {
        try invocation.requireActiveCall()
        try await camera.flip(facing, invocation: invocation)
    }
    public func retry(invocation: any FunctionInput) async throws {
        try invocation.requireActiveCall()
        try await camera.retry(invocation: invocation)
    }
}
