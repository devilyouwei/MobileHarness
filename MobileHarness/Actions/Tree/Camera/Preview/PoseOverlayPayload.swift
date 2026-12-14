import Foundation

/// Camera output wire contract for the showPose operation. Integer coordinates use 1/10000 image units.
struct PoseOverlayPayload: Encodable, Sendable {
    let sequence: UInt64
    let timestamp: TimeInterval
    let rotation: Int
    /// At most six people in confidence order, each with all 17 COCO joints.
    let people: [[Joint]]
    let statistics: Statistics?
    init(
        sequence: UInt64, timestamp: TimeInterval, rotation: Int, people: [[Joint]],
        statistics: Statistics? = nil
    ) {
        self.sequence = sequence
        self.timestamp = timestamp
        self.rotation = rotation
        self.people = people
        self.statistics = statistics
    }
    /// Measurements end when the pose result returns, before UI rendering.
    struct Statistics: Encodable, Sendable {
        let queueMilliseconds: Double?
        let inferenceMilliseconds: Double
        let totalMilliseconds: Double?
        let framesPerSecond: Double?
        let replacements: Int
        let detectionIntervalMilliseconds: Double?
        let imageMotion: Double?
        init(
            queueMilliseconds: Double?, inferenceMilliseconds: Double, totalMilliseconds: Double?,
            framesPerSecond: Double?, replacements: Int, detectionIntervalMilliseconds: Double? = nil,
            imageMotion: Double? = nil
        ) {
            self.queueMilliseconds = queueMilliseconds
            self.inferenceMilliseconds = inferenceMilliseconds
            self.totalMilliseconds = totalMilliseconds
            self.framesPerSecond = framesPerSecond
            self.replacements = replacements
            self.detectionIntervalMilliseconds = detectionIntervalMilliseconds
            self.imageMotion = imageMotion
        }
    }

    struct Joint: Encodable, Sendable {
        let x: Int
        let y: Int
        let confidence: Int
        func encode(to encoder: any Encoder) throws {
            var values = encoder.unkeyedContainer()
            try values.encode(x)
            try values.encode(y)
            try values.encode(confidence)
        }
    }
}

extension PoseOverlayPayload {
    static func encode(_ image: PoseObservation, statistics: Statistics) throws -> String {
        let people = try image.people.prefix(6).map { person in
            guard person.count == 17 else { throw VisionInputError.invalidFrame }
            return try person.map { point in
                guard point.x.isFinite, point.y.isFinite,
                    point.confidence.isFinite, (0...1).contains(point.confidence)
                else { throw VisionInputError.invalidFrame }
                let x = Double(point.x) / Double(image.width)
                let y = Double(point.y) / Double(image.height)
                // Bounded off-image transport; invisible points stay low confidence.
                let visible = (0...1).contains(x) && (0...1).contains(y)
                return PoseOverlayPayload.Joint(
                    x: Int((max(-1, min(2, x)) * 10000).rounded()),
                    y: Int((max(-1, min(2, y)) * 10000).rounded()),
                    confidence: visible ? Int((point.confidence * 1000).rounded()) : 0)
            }
        }
        let overlay = PoseOverlayPayload(
            sequence: image.sequence, timestamp: image.timestamp, rotation: image.rotation, people: people,
            statistics: statistics)
        let data = try JSONEncoder().encode(overlay)
        guard data.count <= 3000, let json = String(data: data, encoding: .utf8) else {
            throw VisionInputError.invalidFrame
        }
        return json
    }
}
