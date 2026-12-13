import Foundation

package enum SpeechSignalClock {
    private static let origin = ContinuousClock.now
    package static func offset(at instant: ContinuousClock.Instant) -> Duration { origin.duration(to: instant) }
}

/// Voice-activity facts from one capture generation.
public struct SpeechActivity: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case captureStarted, captureStopped, onsetStarted, onsetCleared, onsetConfirmed, vadProgress, energyChanged
    }

    public enum Energy: String, Codable, Sendable { case low, medium, high }

    public static let progressWindowCount = 64

    public let kind: Kind
    public let generation: String
    public let utterance: String?
    public let lastRecognitionWindow: UInt64?
    public let sequence: UInt64?
    public let energy: Energy?
    /// Capture time of the oldest of the latest 64 complete VAD windows.
    public let oldestWindow: Duration?
    /// For an onset, the oldest of the 64 complete windows preceding its first candidate.
    public let oldestWindowBeforeOnset: Duration?

    public init(
        _ kind: Kind, generation: String, utterance: String? = nil,
        sequence: UInt64? = nil, lastRecognitionWindow: UInt64? = nil, oldestWindow: Duration? = nil,
        oldestWindowBeforeOnset: Duration? = nil, energy: Energy? = nil
    ) {
        self.kind = kind
        self.generation = generation
        self.utterance = utterance
        self.lastRecognitionWindow = lastRecognitionWindow
        self.sequence = sequence
        self.energy = energy
        self.oldestWindow = oldestWindow
        self.oldestWindowBeforeOnset = oldestWindowBeforeOnset
    }

}

/// A keyword match in captured speech, correlated to the same utterance as VAD and ASR.
public struct SpeechKeywordMatch: Codable, Sendable, Equatable {

    public struct Detection: Codable, Sendable, Equatable {
        public let modelID: String
        public let modelName: String?
        public let inferenceDuration: Duration
        public let completedAt: Duration

        public init(modelID: String, modelName: String?, inferenceDuration: Duration, completedAt: Duration) {
            self.modelID = modelID
            self.modelName = modelName
            self.inferenceDuration = inferenceDuration
            self.completedAt = completedAt
        }
    }

    public let generation: String
    public let utterance: String
    public let label: String
    public let keyword: String
    public let onset: Duration
    public let matchedAt: Duration
    public let wakeProfileRevision: UUID?
    public let detection: Detection?

    public init(
        generation: String, utterance: String, label: String, keyword: String, onset: Duration, matchedAt: Duration,
        detection: Detection? = nil, wakeProfileRevision: UUID? = nil
    ) {
        self.generation = generation
        self.utterance = utterance
        self.label = label
        self.keyword = keyword
        self.onset = onset
        self.matchedAt = matchedAt
        self.wakeProfileRevision = wakeProfileRevision
        self.detection = detection
    }

}

/// One dominant direction in the captured ACN/SN3D sound field, never a device command.
public struct SoundSourceObservation: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable { case active, inactive, uncertain, unavailable }
    public enum CoordinateFrame: String, Codable, Sendable { case ambisonicXFrontYLeftZUp }
    public struct Direction: Codable, Sendable, Equatable {
        public let x: Double
        public let y: Double
        public let z: Double
        public let azimuth: Double
        public let elevation: Double
        /// Angles are radians, azimuth positive toward Y (left).
        public init(x: Double, y: Double, z: Double) {
            self.x = x
            self.y = y
            self.z = z
            azimuth = atan2(y, x)
            elevation = atan2(z, hypot(x, y))
        }
    }
    public let state: State
    public let direction: Direction?
    /// Correlation quality, not a calibrated probability.
    public let quality: Double
    public let rms: Double
    public let timestamp: TimeInterval
    public let duration: TimeInterval
    public let coordinateFrame: CoordinateFrame
    public init(
        state: State, direction: Direction? = nil, quality: Double = 0, rms: Double = 0,
        timestamp: TimeInterval, duration: TimeInterval
    ) {
        self.state = state
        self.direction = direction
        self.quality = quality
        self.rms = rms
        self.timestamp = timestamp
        self.duration = duration
        coordinateFrame = .ambisonicXFrontYLeftZUp
    }
    public func validate() throws {
        guard quality.isFinite, (0...1).contains(quality), rms.isFinite, rms >= 0,
            timestamp.isFinite, timestamp >= 0, duration.isFinite, (0...0.101).contains(duration),
            (state == .active) == (direction != nil)
        else { throw SoundSourceValidationError.invalidObservation }
        if let direction {
            let length = direction.x * direction.x + direction.y * direction.y + direction.z * direction.z
            guard length.isFinite, abs(length - 1) < 0.000001,
                direction.azimuth.isFinite, direction.elevation.isFinite,
                abs(direction.azimuth - atan2(direction.y, direction.x)) < 0.000001,
                abs(direction.elevation - atan2(direction.z, hypot(direction.x, direction.y))) < 0.000001
            else { throw SoundSourceValidationError.invalidObservation }
        }
    }
}
public enum SoundSourceValidationError: Error, Sendable { case invalidObservation }
