/// Single-image face detection in upright, unmirrored, top-left pixel coordinates.
public protocol FaceCapability: Capability {
    func detectFaces(_ request: VisionImageRequest) async throws -> FaceDetectionResult
}

public struct FaceLandmarks: Sendable {
    /// Left and right describe sides of the image, matching the exported model order.
    public let leftEye: ImagePoint
    public let rightEye: ImagePoint
    public let nose: ImagePoint
    public let leftMouth: ImagePoint
    public let rightMouth: ImagePoint

    public init(
        leftEye: ImagePoint, rightEye: ImagePoint, nose: ImagePoint, leftMouth: ImagePoint, rightMouth: ImagePoint
    ) {
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.nose = nose
        self.leftMouth = leftMouth
        self.rightMouth = rightMouth
    }
}

public struct DetectedFace: Sendable {
    public let bounds: ImageBounds
    public let confidence: Float
    public let landmarks: FaceLandmarks

    public init(bounds: ImageBounds, confidence: Float, landmarks: FaceLandmarks) {
        self.bounds = bounds
        self.confidence = confidence
        self.landmarks = landmarks
    }
}

public struct FaceDetectionResult: Sendable {
    public let context: InferenceContext
    public let faces: [DetectedFace]

    public init(context: InferenceContext, faces: [DetectedFace]) {
        self.context = context
        self.faces = faces
    }
}
