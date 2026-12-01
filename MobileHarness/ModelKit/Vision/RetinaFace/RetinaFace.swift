import Foundation
@_spi(InferenceAdapter) import ModelKit
import ModelKitCoreML

public actor RetinaFace: FaceCapability {
    private let url: URL
    private let resource: ModelResource<CoreMLGraph>

    public init(context: ModelContext, artifacts: URL) throws {
        let url = artifacts.appendingPathComponent("retinaface.mlpackage")
        self.url = url
        resource = try context.resource {
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw CapabilityError.unavailable("RetinaFace is not installed")
            }
            return try await CoreMLGraph(contentsOf: url, compute: .cpuAndNeuralEngine)
        }
    }

    public var availability: CapabilityAvailability {
        FileManager.default.fileExists(atPath: url.path)
            ? .available : .unavailable(reason: "RetinaFace is not installed")
    }

    public func detectFaces(_ request: VisionImageRequest) async throws -> FaceDetectionResult {
        try await resource.withLease { graph in
            let letterbox = VisionLetterbox(image: request.image, size: 640, centeredRounding: .toNearestOrEven)
            let input = try request.image.planarRGB(
                size: 640, transform: letterbox.transform, scale: 1, bias: SIMD3(-123, -117, -104))
            let tensors = try await graph.run(["image": CoreMLTensor(shape: [1, 3, 640, 640], values: input)])
            let faces = try RetinaFaceDecoder.decode(tensors, letterbox: letterbox)
            return FaceDetectionResult(context: request.context, faces: faces)
        }
    }
}
