import Foundation
import Observation

/// Display-only values; the App maps native capture facts and Agent observations here.
public struct AudioDetectionSnapshot: Sendable, Equatable {
    public enum Input: String, CaseIterable, Sendable { case unknown, builtInMicrophone, headset, external }
    public enum Support: String, CaseIterable, Sendable { case unknown, supported, unsupported, inputUnavailable }
    public enum Capture: String, CaseIterable, Sendable { case waiting, spatial, mono }
    public enum Fallback: String, CaseIterable, Sendable { case inputUnavailable, unsupported, startupFailed }
    public enum Signal: String, CaseIterable, Sendable { case waiting, receiving, noAudio }
    public enum Direction: String, CaseIterable, Sendable { case waiting, active, inactive, uncertain, unavailable }
    public struct KeywordHit: Sendable, Equatable {
        public let sequence: Int
        public let phrase: String
        public let silentTail: Bool
        public init(phrase: String, silentTail: Bool, sequence: Int = 0) {
            self.sequence = sequence
            self.phrase = phrase
            self.silentTail = silentTail
        }
    }
    public var keywordTest = false
    public var wakeNameRecording = false
    public var keywordHit: KeywordHit?
    public var keywordInputSamples = 0
    public var keywordInputLevel = 0.0
    public var permissionGranted: Bool?
    public var input: Input = .unknown
    public var support: Support = .unknown
    public var capture: Capture = .waiting
    public var fallback: Fallback?
    public var sampleRate = 0
    public var signal: Signal = .waiting
    public var level = 0.0
    public var direction: Direction = .waiting
    public var azimuthDegrees: Double?
    public var elevationDegrees: Double?
    public var capturedAt: ContinuousClock.Instant?
    public var directionExpiresAt: ContinuousClock.Instant?
    public init() {}
}

@MainActor
@Observable
public final class AudioDetectionState {
    public let interruptionKeywordRequests = UIRequests<InterruptionKeywordInput, [String]>(
        producer: "ui.settings.interruptionKeywords")
    public let wakeNameRequests = UIRequests<WakeNameInput, WakeNameViewValue>(producer: "ui.settings.wakeName")

    @ObservationIgnored var presentationAdmission: UIPresentationAdmission?
    public var isPresentationAvailable: Bool { presentationAdmission.map { $0.started && !$0.stopped } ?? true }

    public enum Phase: String, CaseIterable, Sendable {
        case idle, preparing, running, stopping, finished, stopped, failed
    }
    public internal(set) var phase: Phase = .idle
    public internal(set) var snapshot = AudioDetectionSnapshot()
    public internal(set) var error: String?
    public var isActive: Bool { phase == .preparing || phase == .running || phase == .stopping }
    public init() {}
    public func refresh(at now: ContinuousClock.Instant = .now) {
        guard presentationAdmission?.acceptsRetained() ?? true else { return }
        if let capturedAt = snapshot.capturedAt, capturedAt.duration(to: now) > .seconds(1) {
            snapshot.signal = .noAudio
            snapshot.level = 0
        }
        if let deadline = snapshot.directionExpiresAt, deadline <= now {
            if snapshot.direction == .active { clearDirection() } else { snapshot.directionExpiresAt = nil }
        }
    }
    public func clearDirection() {
        guard presentationAdmission?.acceptsRetained() ?? true else { return }
        if snapshot.direction != .unavailable { snapshot.direction = .waiting }
        snapshot.azimuthDegrees = nil
        snapshot.elevationDegrees = nil
        snapshot.directionExpiresAt = nil
    }

    @discardableResult
    public func present(_ update: AudioDetectionUpdate) -> Bool {
        guard presentationAdmission?.acceptsRetained() ?? true else { return false }
        apply(update)
        return true
    }
    func apply(_ update: AudioDetectionUpdate) {
        switch update {
        case .level(let value): snapshot.level = value
        case .phase(let value): phase = value
        case .snapshot(let value): snapshot = value
        case .error(let value): error = value
        }
    }
}

/// Whole diagnostic endpoint supplied by App; neither UI nor the workflow constructs an Agent/device.
@MainActor
public protocol AudioDetectionRunning: AnyObject {
    func run(update: @escaping @MainActor @Sendable (AudioDetectionSnapshot) -> Void) async throws
}

public enum AudioDetectionUpdate {
    case level(Double)
    case phase(AudioDetectionState.Phase)
    case snapshot(AudioDetectionSnapshot)
    case error(String?)
}

@MainActor
public protocol AudioDetectionPresenting: UIPresentationAccess {
    var phase: AudioDetectionState.Phase { get }
    var snapshot: AudioDetectionSnapshot { get }
    var error: String? { get }
    var isActive: Bool { get }
    @discardableResult
    func present(_ update: AudioDetectionUpdate) -> Bool
    func refresh(at now: ContinuousClock.Instant)
    func clearDirection()
}

extension AudioDetectionState: AudioDetectionPresenting {}

extension AudioDetectionPresenting {
    public func refresh() { refresh(at: .now) }
}

public enum AudioDetectionInput: Sendable, Equatable {
    case start, startKeywordTest
    case startWakeName(UUID)
    case stopWakeName(UUID)
    case stop
}

public enum InterruptionKeywordInput: Sendable {
    case list
    case save(previous: String?, phrase: String)
    case delete(String)
}

public enum WakeNameInput: Sendable {
    case setQuietTimeout(UUID, seconds: Int)
    case read
    case open(UUID)
    case close(UUID)
    case begin(UUID, run: UUID)
    case cancel(UUID, run: UUID)
    case save(UUID, String, wake: Bool, interrupt: Bool, replyText: String = "I'm here.")
    case delete(UUID)
}
public struct WakeNameProgress: Sendable {
    public var accepted = 0
    public var pending = 0
    public var speaking = false
    public var suggestion: String?
    public var error: String?
    public init() {}
}

public struct WakeNameViewValue: Sendable {
    public let name: String?
    public let wakeWhenCalled: Bool
    public let interruptWhenCalled: Bool
    public let updates: AsyncThrowingStream<WakeNameProgress, any Error>?
    public let replyText: String?
    public static let quietTimeoutOptions = [30, 60, 120, 300]
    public let quietTimeoutSeconds: Int
    public let needsNewRecordings: Bool
    public init(
        name: String?, wakeWhenCalled: Bool, interruptWhenCalled: Bool,
        updates: AsyncThrowingStream<WakeNameProgress, any Error>? = nil,
        needsNewRecordings: Bool = false, replyText: String? = nil, quietTimeoutSeconds: Int = 60
    ) {
        self.quietTimeoutSeconds = quietTimeoutSeconds
        self.replyText = replyText
        self.needsNewRecordings = needsNewRecordings
        self.name = name
        self.wakeWhenCalled = wakeWhenCalled
        self.interruptWhenCalled = interruptWhenCalled
        self.updates = updates
    }
}
