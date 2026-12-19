import Foundation
import FunctionContracts
import PlatformKit

public final class CameraVideo: Sendable {
    private let camera: any CameraControlCapability
    public init(camera: any CameraControlCapability) { self.camera = camera }

    func snapshot() async throws -> MultimodalContextSnapshot { try await camera.videoSnapshot() }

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

@State(fields: .reflected)
struct CameraVideoFrameFacts: ActionStateReflecting {
    let imageID: String
    let timeSeconds: Double
}

@State(fields: .reflected)
struct CameraVideoFacts: ActionStateReflecting {
    let recordingID: String
    let mimeType: String
    let byteCount: Int
    let durationSeconds: Double
    let width: Int
    let height: Int
    let nominalFPS: Double?
    let hasAudio: Bool
    let capturedAt: String
    let stopReason: String
    var mediaID: String?
    let visualInput: String
    let sampledFrames: [CameraVideoFrameFacts]
}

enum CameraFrameSelection {
    static let maximum = 4

    static func times(duration: Double) -> [Double] {
        guard duration.isFinite, duration > 0, duration <= 605 else { return [] }
        let count = min(24, max(4, Int(ceil(duration * 2))))
        let end = duration - min(0.1, duration * 0.05)
        return (0..<count).map { end * Double($0) / Double(count - 1) }
    }

    /// Start near the beginning. Prefer candidates unlike every selected frame, spread across the clip.
    static func indices(times: [Double], colors: [[UInt8]], duration: Double) -> [Int] {
        guard !times.isEmpty, times.count == colors.count, duration > 0 else { return [] }
        var selected = [0]
        while selected.count < maximum {
            var best: Int?
            var score = 0.0
            for index in times.indices where !selected.contains(index) {
                var difference = 1.0
                var distance = 1.0
                for chosen in selected {
                    let channels = zip(colors[index], colors[chosen])
                    let delta = channels.reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
                    difference = min(difference, Double(delta) / Double(max(1, colors[index].count) * 255))
                    distance = min(distance, abs(times[index] - times[chosen]) / duration)
                }
                // Avoid filling the budget with sensor noise or nearly identical static frames.
                guard difference >= 0.035 else { continue }
                let value = 0.7 * difference + 0.3 * distance
                if value > score {
                    score = value
                    best = index
                }
            }
            guard let best else { break }
            selected.append(best)
        }
        return selected.sorted()
    }

    struct Sample: Sendable {
        let seconds: Double
        let image: ContextImage
    }

    static func sample(file: URL, duration: Double, recordingID: String) async throws -> [Sample] {
        let frames = try await NativeAlbumMovie.frames(file, times: times(duration: duration))
        let selected = indices(times: frames.map(\.seconds), colors: frames.map(\.colors), duration: duration)
        return selected.enumerated().map { position, index in
            let frame = frames[index]
            return Sample(
                seconds: frame.seconds,
                image: ContextImage(
                    id: "\(recordingID)_frame_\(position + 1)", width: frame.width, height: frame.height,
                    data: frame.jpeg, source: recordingID,
                    description: "Sampled still from \(recordingID) at \(frame.seconds)s. No continuous video or audio."
                ))
        }
    }
}
