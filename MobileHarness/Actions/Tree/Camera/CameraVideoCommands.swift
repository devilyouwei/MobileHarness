import Foundation
import FunctionContracts

public final class CameraVideo: Sendable {
    private let camera: any CameraControlCapability
    public init(camera: any CameraControlCapability) { self.camera = camera }

    public func startRecording(invocation: any FunctionInput)
        async throws -> String
    {
        try ActionArguments(invocation.call.parameters).validateAllowedKeys(["durationSeconds"])
        let duration = try Self.recordingDuration(invocation.call.parameters)
        try Task.checkCancellation()
        let receipt = try await CameraCaptureWorkflow.run(
            invocation: invocation, camera: camera, capture: "startRecording", timeout: .seconds(60)
        ) { [camera] in
            try await camera.startRecording(durationSeconds: duration, invocation: invocation)
        }
        return String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self)
    }

    public func stopRecording(invocation: any FunctionInput)
        async throws -> String
    {
        let id = try recordingID(invocation)
        return String(
            decoding: try JSONEncoder().encode(await camera.stopRecording(id, invocation: invocation)), as: UTF8.self)
    }

    public func saveVideo(invocation: any FunctionInput) async throws
        -> String
    {
        let id = try recordingID(invocation)
        return String(
            decoding: try JSONEncoder().encode(await camera.saveVideo(id, invocation: invocation)), as: UTF8.self)
    }

    public func ignoreVideo(invocation: any FunctionInput)
        async throws -> String
    {
        let id = try recordingID(invocation)
        return String(
            decoding: try JSONEncoder().encode(await camera.ignoreVideo(id, invocation: invocation)), as: UTF8.self)
    }
    static func recordingDuration(_ parameters: [String: String]) throws -> Int? {
        guard parameters["durationSeconds"] != nil else { return nil }
        return try ActionArguments(parameters).requiredInt(
            "durationSeconds", range: CameraCaptureLimits.recordingDurationSeconds)
    }
    private func recordingID(_ invocation: any FunctionInput) throws -> String {
        let a = ActionArguments(invocation.call.parameters)
        try a.validateAllowedKeys(["recordingID"])
        let id = try a.requiredString("recordingID", maximumUTF8Bytes: 36)
        guard CameraVideoReceipt.isRecordingReference(id) else {
            throw ActionArguments.ValidationError.invalidValue("recordingID")
        }
        try Task.checkCancellation()
        return id
    }
}
