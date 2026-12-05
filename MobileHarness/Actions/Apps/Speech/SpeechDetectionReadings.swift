import Foundation
import FunctionContracts
import UI

final class SpeechDetection: Sendable {
    private let ui: UIContainer
    init(ui: UIContainer) { self.ui = ui }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            let source = ui.diagnostics.audioDetection
            let s = source.snapshot
            let now = ContinuousClock.now
            let seconds = s.capturedAt.map { instant in
                let age = instant.duration(to: now).components
                return max(0, Double(age.seconds) + Double(age.attoseconds) / 1e18)
            }
            return try ActionStateProjection.snapshot(
                SpeechDetectionFacts(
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
                    available: source.isPresentationAvailable))
        }
    }
}

@State(fields: .reflected)
struct SpeechDetectionFacts: ActionStateReflecting {
    let phase: String
    let input: String
    let signal: String
    let direction: String
    let level: Double
    let azimuthDegrees: Double?
    let elevationDegrees: Double?
    let permissionGranted: Bool?
    let sampleAgeSeconds: Double?
    let signalFresh: Bool?
    let directionFresh: Bool?
    let keyword: String?
    let keywordSilentTail: Bool?
    let keywordInputSeconds: Double
    let keywordTest: Bool
    let support: String
    let capture: String
    let sampleRate: Int
    let fallback: String?
    let available: Bool
}

@Node(path: "Speech.Detection", doc: "Speech.Detection")
final class SpeechDetectionNode: CapabilityModule {
    private let source: SpeechDetection?

    init(source: SpeechDetection?) { self.source = source }

    var definitions: [ActionFunction] { [] }
    var appStates: [BoundAppState] { source == nil ? [] : nodeStates }

    @State(name: "status", type: SpeechDetectionFacts.stateSchema)
    func status() async throws -> MultimodalContextSnapshot {
        guard let source else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }
}
