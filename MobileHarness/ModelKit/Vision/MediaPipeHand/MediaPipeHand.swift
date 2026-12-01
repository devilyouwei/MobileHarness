import Foundation
@_spi(InferenceAdapter) import ModelKit
import ModelKitCoreML

public actor MediaPipeHand: HandCapability {
    private struct Graphs: Sendable {
        let palms: CoreMLGraph
        let landmarks: CoreMLGraph
    }

    private let urls: [URL]
    private let resource: ModelResource<Graphs>

    public init(context: ModelContext, artifacts: URL) throws {
        let palms = artifacts.appendingPathComponent("hand_detector.mlpackage")
        let landmarks = artifacts.appendingPathComponent("hand_landmark_detector.mlpackage")
        let urls = [palms, landmarks]
        self.urls = urls
        resource = try context.resource {
            guard Self.installed(urls) else { throw CapabilityError.unavailable("MediaPipe Hand is not installed") }
            return try await Graphs(
                palms: CoreMLGraph(contentsOf: palms, compute: .cpuAndNeuralEngine),
                landmarks: CoreMLGraph(contentsOf: landmarks, compute: .cpuAndNeuralEngine))
        }
    }

    private static func installed(_ urls: [URL]) -> Bool {
        urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    public var availability: CapabilityAvailability {
        Self.installed(urls) ? .available : .unavailable(reason: "MediaPipe Hand is not installed")
    }

    public func detectHands(_ request: VisionImageRequest) async throws -> HandDetectionResult {
        try await resource.withLease { graphs in
            let size = 256
            let image = request.image
            let letterbox = VisionLetterbox(image: image, size: size, centeredRounding: .down)
            let pixels = try image.planarRGB(size: size, transform: letterbox.transform, scale: 1 / 255)
            let shape = [1, 3, size, size]
            let palmOutputs = try await graphs.palms.run(["image": CoreMLTensor(shape: shape, values: pixels)])
            let palms = try MediaPipePalmDecoder.decode(palmOutputs)
            var hands: [DetectedHand] = []
            for palm in palms {
                let crop = MediaPipeHandCrop(palm: palm, letterbox: letterbox.transform)
                let pixels = try image.planarRGB(size: size, transform: crop.transform, scale: 1 / 255)
                let outputs = try await graphs.landmarks.run(["image": CoreMLTensor(shape: shape, values: pixels)])
                if let hand = try crop.decode(outputs, image: image) { hands.append(hand) }
            }
            return HandDetectionResult(context: request.context, hands: hands)
        }
    }
}
