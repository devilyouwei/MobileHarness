import Foundation
import FunctionContracts
import Synchronization
import UI

final class SpeechDetection: Sendable {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }

    func current() async throws -> SpeechDetectionFacts {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.diagnostics.audioDetection
            let s = source.snapshot
            let now = ContinuousClock.now
            let seconds = s.capturedAt.map { instant in
                let age = instant.duration(to: now).components
                return max(0, Double(age.seconds) + Double(age.attoseconds) / 1e18)
            }
            return SpeechDetectionFacts(
                phase: source.phase.rawValue,
                input: s.input.rawValue,
                signal: s.signal.rawValue,
                direction: s.direction.rawValue,
                level: s.level,
                azimuthDegrees: s.azimuthDegrees,
                elevationDegrees: s.elevationDegrees,
                permissionGranted: s.permissionGranted,
                sampleAgeSeconds: seconds,
                signalFresh: seconds.map { $0 <= 1 },
                directionFresh: s.direction == .active ? s.directionExpiresAt.map { now < $0 } : false,
                keyword: s.keywordHit?.phrase,
                keywordSilentTail: s.keywordHit?.silentTail,
                keywordInputSeconds: Double(s.keywordInputSamples) / 16000,
                keywordTest: s.keywordTest,
                support: s.support.rawValue,
                capture: s.capture.rawValue,
                sampleRate: s.sampleRate,
                fallback: s.fallback?.rawValue,
                available: source.isPresentationAvailable)
        }
    }
}

@State(fields: .reflected)
public struct SpeechDetectionFacts: ActionStateReflecting {
    public let phase: String
    public let input: String
    public let signal: String
    public let direction: String
    public let level: Double
    public let azimuthDegrees: Double?
    public let elevationDegrees: Double?
    public let permissionGranted: Bool?
    public let sampleAgeSeconds: Double?
    public let signalFresh: Bool?
    public let directionFresh: Bool?
    public let keyword: String?
    public let keywordSilentTail: Bool?
    public let keywordInputSeconds: Double
    public let keywordTest: Bool
    public let support: String
    public let capture: String
    public let sampleRate: Int
    public let fallback: String?
    public let available: Bool
}

@State(fields: .reflected)
struct SpeechActivityReading: ActionStateReflecting {
    let probability: Double
    let levelDB: Double
}

public struct VoiceActivity: Sendable {
    public let generation: String
    public let utteranceID: String
    public let probability: Double
    public let levelDB: Double
}

@State(fields: .reflected)
public struct SpeechDirection: ActionStateReflecting, Sendable {
    public let azimuth: Double
    public let elevation: Double
    public let confidence: Double
}

@Node(path: "Speech.Detection", doc: "Speech.Detection")
public final class SpeechDetectionNode: CapabilityModule {
    private struct Facts: Sendable {
        var source: SpeechDetection?
        var id: String?
        var activity: VoiceActivity?
        var level: Double?
        var direction: SpeechDirection?
        var features = DetectionFeatures()
        var measured: ContinuousClock.Instant?
    }
    private let facts = Mutex(Facts())
    private let runtime: SpeechRuntime
    init(source: SpeechDetection?, runtime: SpeechRuntime = .init()) {
        self.runtime = runtime
        bind(source)
    }
    func bind(_ source: SpeechDetection?) { facts.withLock { $0.source = source } }
    private var source: SpeechDetection? { facts.withLock { $0.source } }
    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] {
        nodeStates.filter { source != nil || $0.declaration.path != Self.statusState.declaration.path }
    }

    @Event("started") private var started: Event<String>
    @Event("stopped") private var stopped: Event<String>
    @Event("failed") private var failed: Event<SpeechCaptureFailure>
    @Event("voiceStarted") private var voiceStarted: Event<VoiceActivity>
    @Event("voiceUpdated", delivery: .latest) private var voiceUpdated: Event<VoiceActivity>
    @Event("voiceEnded") private var voiceEnded: Event<VoiceActivity>
    @Event("keywordDetected") private var keywordDetected: Event<SpeechKeywordMatch>
    @Event("directionChanged", delivery: .latest) private var directionChanged: Event<SoundSourceObservation>
    @Event("levelChanged", delivery: .latest) private var levelChanged: Event<Double>

    @State(name: "activity") var activity: SpeechActivityReading? {
        facts.withLock { $0.activity.map { .init(probability: $0.probability, levelDB: $0.levelDB) } }
    }
    @State(name: "level") var level: Double? { facts.withLock { $0.level } }
    @State(name: "direction") var directionValue: SpeechDirection? { facts.withLock { $0.direction } }
    @State(name: "features") var features: DetectionFeatures { facts.withLock { $0.features } }

    @Action(name: "start", native: true, timeout: .seconds(30))
    func start(
        _ input: any FunctionInput, voiceActivity: Bool?, keyword: Bool?, soundDirection: Bool?,
        spectrum: Bool?, enhancement: Bool?
    ) async throws -> String {
        let session = try runtime.input(input)
        return try await session.startDetection(
            capture: input.context.inputID, voiceActivity, keyword, soundDirection, spectrum, enhancement)
    }
    @Action(name: "configure", native: true, timeout: .seconds(30))
    func configure(
        _ input: any FunctionInput, detectionID: String, voiceActivity: Bool?, keyword: Bool?,
        soundDirection: Bool?, spectrum: Bool?, enhancement: Bool?
    ) async throws {
        try await runtime.input(input).configureDetection(
            detectionID, voiceActivity, keyword, soundDirection, spectrum, enhancement)
    }
    @Action(name: "stop", native: true, timeout: .seconds(30))
    func stop(_ input: any FunctionInput, detectionID: String) async throws {
        try await runtime.input(input).stopDetection(detectionID)
    }
    func open(_ id: String, features: DetectionFeatures) {
        facts.withLock {
            $0.id = id
            $0.features = features
        }
        runtime.update {
            $0.capturing = true
            $0.detecting = true
        }
        started.emit(id)
    }
    func configured(_ features: DetectionFeatures) { facts.withLock { $0.features = features } }
    func close(_ id: String) {
        guard
            facts.withLock({ state in
                guard state.id == id else { return false }
                state = Facts(source: state.source)
                return true
            })
        else { return }
        runtime.update {
            $0.capturing = false
            $0.detecting = false
        }
        stopped.emit(id)
    }
    func fail(_ id: String, error: any Error) {
        if !(error is CancellationError) {
            failed.emit(.init(detectionID: id, message: String(String(describing: error).prefix(512))))
        }
    }
    func direction(_ value: SoundSourceObservation) {
        facts.withLock { state in
            state.direction = value.direction.map {
                .init(azimuth: $0.azimuth, elevation: $0.elevation, confidence: value.quality)
            }
        }
        directionChanged.emit(value)
    }
    func measure(_ level: Float, generation: String, at time: ContinuousClock.Instant) {
        let updated = facts.withLock { state in
            guard state.id == generation, state.measured.map({ $0.duration(to: time) >= .milliseconds(100) }) ?? true
            else { return false }
            state.measured = time
            state.level = Double(level)
            return true
        }
        if updated { levelChanged.emit(Double(level)) }
    }
    func keyword(_ match: SpeechKeywordMatch) { keywordDetected.emit(match) }
    func voice(generation: String, utterance: String, probability: Float, energy: Float, started: Bool) {
        let value = VoiceActivity(
            generation: generation, utteranceID: utterance,
            probability: Double(probability), levelDB: Double(energy))
        facts.withLock { $0.activity = value }
        (started ? voiceStarted : voiceUpdated).emit(value)
    }
    func endVoice(_ utterance: String? = nil) {
        let value = facts.withLock { state -> VoiceActivity? in
            guard utterance == nil || state.activity?.utteranceID == utterance else { return nil }
            defer { state.activity = nil }
            return state.activity
        }
        if let value { voiceEnded.emit(value) }
    }

    @State(name: "status", type: SpeechDetectionFacts.stateSchema)
    public func status() async throws -> SpeechDetectionFacts {
        guard let source else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }
}

public struct SpeechCaptureFailure: Sendable {
    public let detectionID: String
    public let message: String
}
