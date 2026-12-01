/// Single-image hand detection. Input geometry is upright and unmirrored.
public protocol HandCapability: Capability {
    func detectHands(_ request: VisionImageRequest) async throws -> HandDetectionResult
}

public enum HandSide: Sendable {
    case left, right
}

public struct HandLandmark: Sendable {
    public let point: ImagePoint
    /// Relative depth in the landmark model's crop coordinates.
    public let relativeDepth: Float

    public init(point: ImagePoint, relativeDepth: Float) {
        self.point = point
        self.relativeDepth = relativeDepth
    }
}

public struct DetectedHand: Sendable {
    public let bounds: ImageBounds
    public let presence: Float
    public let side: HandSide
    public let sideConfidence: Float
    /// MediaPipe's 21-landmark order, starting at the wrist.
    public let landmarks: [HandLandmark]

    public init(
        bounds: ImageBounds, presence: Float, side: HandSide, sideConfidence: Float, landmarks: [HandLandmark]
    ) {
        self.bounds = bounds
        self.presence = presence
        self.side = side
        self.sideConfidence = sideConfidence
        self.landmarks = landmarks
    }
}

public struct HandDetectionResult: Sendable {
    public let context: InferenceContext
    public let hands: [DetectedHand]

    public init(context: InferenceContext, hands: [DetectedHand]) {
        self.context = context
        self.hands = hands
    }
}
