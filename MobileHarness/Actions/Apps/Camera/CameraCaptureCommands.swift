import Foundation
import FunctionContracts
import StorageCore

/// Capture implementation over the shared camera owner; CameraActionApp owns self-description.
public final class CameraCapture: Sendable {
    private let camera: any CameraControlCapability
    public init(camera: any CameraControlCapability) { self.camera = camera }

    func preview() async throws -> MultimodalContextSnapshot {
        try await camera.previewSnapshot()
    }

    public func savePhoto(invocation: any FunctionInput) async throws
        -> String
    {
        guard let id = try selectedPreviewID(invocation) else { throw CameraControlError.photoUnavailable }
        try Task.checkCancellation()
        return String(
            decoding: try JSONEncoder().encode(await camera.savePhoto(id, invocation: invocation)), as: UTF8.self)
    }

    public func saveAllPhotos(invocation: any FunctionInput)
        async throws -> String
    {
        try ActionArguments(invocation.call.parameters).validateAllowedKeys([])
        try Task.checkCancellation()
        let receipt = try await camera.saveAllPhotos(invocation: invocation)
        return String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self)
    }

    private func selectedPreviewID(_ invocation: any FunctionInput) throws -> String? {
        let arguments = ActionArguments(invocation.call.parameters)
        try arguments.validateAllowedKeys(["previewID"])
        guard invocation.call.parameters["previewID"] != nil else { return nil }
        let raw = try arguments.requiredString("previewID", maximumUTF8Bytes: 64)
        guard let id = PreviewImageID(rawValue: raw) else {
            throw ActionArguments.ValidationError.invalidValue("previewID")
        }
        return id.rawValue
    }

    public func takePhoto(invocation: any FunctionInput) async throws
        -> String
    {
        let arguments = ActionArguments(invocation.call.parameters)
        try arguments.validateAllowedKeys(["delaySeconds"])
        let delaySeconds =
            invocation.call.parameters["delaySeconds"] == nil
            ? nil : try arguments.requiredInt("delaySeconds", range: CameraCaptureLimits.photoDelaySeconds)
        try Task.checkCancellation()
        let receipt = try await camera.takePhoto(delaySeconds: delaySeconds, invocation: invocation)
        return String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self)
    }

    public func retry(invocation: any FunctionInput) async throws {
        try ActionArguments(invocation.call.parameters).validateAllowedKeys([])
        try Task.checkCancellation()
        try await camera.retry(invocation: invocation)
    }

    public func open(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        try ActionArguments(invocation.call.parameters).validateAllowedKeys([])
        try await camera.setEnabled(true, invocation: invocation)
        try Task.checkCancellation()
    }

    public func close(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        try ActionArguments(invocation.call.parameters).validateAllowedKeys([])
        try await camera.setEnabled(false, invocation: invocation)
        try Task.checkCancellation()
    }

    public func flip(invocation: any FunctionInput) async throws
        -> String
    {
        try Task.checkCancellation()
        let arguments = ActionArguments(invocation.call.parameters)
        try arguments.validateAllowedKeys(["facing"])
        let facing = try arguments.requiredEnum("facing", as: CameraActions.Facing.self)
        try await camera.flip(facing, invocation: invocation)
        try Task.checkCancellation()
        return String(
            decoding: try JSONEncoder().encode(CameraCommandReceipt(operation: "flip", facing: facing)), as: UTF8.self)
    }

    public func configure(invocation: any FunctionInput) async throws {
        let a = ActionArguments(invocation.call.parameters)
        try a.validateAllowedKeys(["mode", "delaySeconds", "flash", "zoom", "durationSeconds"])
        let p = invocation.call.parameters
        let settings = CameraCaptureSettings.Update(
            mode: p["mode"] == nil ? nil : try a.requiredString("mode", maximumUTF8Bytes: 5),
            delaySeconds: p["delaySeconds"] == nil
                ? nil : try a.requiredInt("delaySeconds", range: CameraCaptureLimits.photoDelaySeconds),
            flash: p["flash"] == nil ? nil : try a.requiredString("flash", maximumUTF8Bytes: 4),
            zoom: p["zoom"] == nil ? nil : try a.requiredFiniteDouble("zoom", range: CameraCaptureLimits.zoom),
            durationSeconds: p["durationSeconds"] == nil
                ? nil : try a.requiredInt("durationSeconds", range: CameraCaptureLimits.recordingDurationSeconds))
        guard settings.mode.map({ ["photo", "video"].contains($0) }) ?? true,
            settings.flash.map({ ["off", "on", "auto"].contains($0) }) ?? true
        else { throw ActionArguments.ValidationError.invalidValue("captureSettings") }
        try Task.checkCancellation()
        try await camera.configureCapture(settings, invocation: invocation)
    }

    public func loadPreviewImage(invocation: any FunctionInput)
        async throws -> String
    {
        let parameters = invocation.call.parameters
        if parameters["previewIDs"] != nil {
            let arguments = ActionArguments(parameters)
            try arguments.validateAllowedKeys(["previewIDs"])
            let value = try arguments.requiredString("previewIDs", maximumUTF8Bytes: 512)
            guard let ids = try? JSONDecoder().decode([String].self, from: Data(value.utf8)),
                !ids.isEmpty,
                Set(ids).count == ids.count, ids.allSatisfy({ PreviewImageID(rawValue: $0) != nil })
            else { throw ActionArguments.ValidationError.invalidValue("previewIDs") }
            return try await camera.loadPreviewImages(ids, invocation: invocation)
        }
        guard let id = try selectedPreviewID(invocation) else { throw CameraControlError.photoUnavailable }
        return try await camera.loadPreviewImage(id, invocation: invocation)
    }

    public func unloadPreviewImage(invocation: any FunctionInput)
        async throws
    {
        guard let id = try selectedPreviewID(invocation) else { throw CameraControlError.photoUnavailable }
        try await camera.unloadPreviewImage(id, invocation: invocation)
    }
}
