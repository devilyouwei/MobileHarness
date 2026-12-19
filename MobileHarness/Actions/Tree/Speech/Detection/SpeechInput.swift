import Foundation
import FunctionContracts
import ModelKit
import PlatformKit

package enum SpeechPhase: String, Codable, Sendable { case listening, speaking, processing, empty }

package struct SpeechVocabulary: Sendable {
    package typealias Keyword = SpeechKeyword
    package static let defaultThreshold = SpeechKeyword.defaultThreshold
    package struct Entry: Sendable {
        let label: String
        let phrase: String
        let tokens: [String]
        let standalone: Bool
        package init(label: String, phrase: String, tokens: [String], standalone: Bool) {
            self.label = label
            self.phrase = phrase
            self.tokens = tokens
            self.standalone = standalone
        }
    }
    let entries: [Entry]
    package init(entries: [Entry]) { self.entries = entries }
    var phrases: [String] { entries.map(\.phrase) }
    package func keywords(threshold: Float) -> [SpeechKeyword] {
        entries.map { .init(label: $0.label, tokens: $0.tokens, standalone: $0.standalone, threshold: threshold) }
    }
    package func phrase(for label: String) -> String? { entries.first { $0.label == label }?.phrase }
}

/// Only correlation and semantic data leave the capture pipeline.
package struct SpeechInputContext: Sendable {
    package let sessionID: String
    package let generation: String
    package let sequence: UInt64
    package let turn: SpeechTurn?
    public let timestamp: TimeInterval
    public let capturedAt: ContinuousClock.Instant
    func assigning(turn: SpeechTurn?) -> Self {
        .init(
            sessionID: sessionID, generation: generation, sequence: sequence, turn: turn,
            timestamp: timestamp, capturedAt: capturedAt)
    }
}
package struct SpeechTurn: Sendable {
    package let id: String
    package let ordinal: UInt64
}
package struct SpeechTranscript: Sendable {
    package let generation: String?
    package let precedingWindow: Duration?
    package let name: SpeechKeywordMatch?
    package let nameOnly: Bool?
    package let interruption: SpeechKeywordMatch?
    package let text: String
    package let error: (any Error)?
}
package enum SpeechInputEvent: Sendable {
    case listening(SpeechActions.ListeningPolicy, userInitiated: Bool)
    case activity(SpeechActivity)
    case keyword(SpeechKeywordMatch, SpeechTurn)
    case direction(SoundSourceObservation, SpeechInputContext, ContinuousClock.Instant)
    case phase(SpeechPhase, SpeechInputContext, present: Bool)
    case preview(String, SpeechInputContext, String?)
    case result(SpeechTranscript, SpeechInputContext)
    case fault(any Error, SpeechInputContext)
}

package enum SpeechAdmissionError: Error { case notRunning, scopeClosed, outOfOrder, capacityExceeded }

@State(fields: .reflected)
public struct DetectionFeatures: ActionStateReflecting, Codable, Equatable, Sendable {
    public let voiceActivity: Bool
    public let keyword: Bool
    public let soundDirection: Bool
    public let spectrum: Bool
    public let enhancement: Bool
    public init(
        voiceActivity: Bool = true, keyword: Bool = true, soundDirection: Bool = true,
        spectrum: Bool = true, enhancement: Bool = false
    ) {
        self.voiceActivity = voiceActivity
        self.keyword = keyword
        self.soundDirection = soundDirection
        self.spectrum = spectrum
        self.enhancement = enhancement
    }
}

package typealias SpeechCaptureSource = any AudioCaptureObserving

/// Composition supplies shared providers. Only Speech opens streams and touches frames.
package struct SpeechInputResources: Sendable {
    private let recognition: any SpeechRecognitionCapability
    private let vad: any VoiceActivityCapability
    private let enhancement: any SpeechEnhancementCapability
    private let keywordSpotting: (any KeywordSpottingCapability)?
    private let endpoint: (any SpeechEndpointCapability)?
    private let source: SpeechCaptureSource
    package init(
        recognition: any SpeechRecognitionCapability, vad: any VoiceActivityCapability,
        enhancement: any SpeechEnhancementCapability, keywordSpotting: (any KeywordSpottingCapability)?,
        endpoint: (any SpeechEndpointCapability)?, source: SpeechCaptureSource
    ) {
        self.recognition = recognition
        self.vad = vad
        self.enhancement = enhancement
        self.keywordSpotting = keywordSpotting
        self.endpoint = endpoint
        self.source = source
    }

    package func live(
        events: SpeechEventNodes, spectrum: any SpectrumPresenting,
        vocabulary: SpeechVocabulary, enhancementEnabled: @escaping @Sendable () async throws -> Bool,
        keywords: @escaping @Sendable () async throws -> (enabled: Bool, threshold: Double),
        detection: @escaping @Sendable () async throws -> (windows: Int, threshold: Double)
    ) throws -> SpeechInputSession {
        try SpeechInputSession(
            recognition: recognition, vad: vad, enhancement: enhancement,
            speechEnhancementEnabled: enhancementEnabled, keywordSpotting: keywordSpotting,
            endpointConfirmation: endpoint,
            keywordDetection: keywords, sessionID: UUID().uuidString, detectsKeywords: true, residentListening: true,
            microphoneInput: source, microphoneSpectrum: spectrum, speechDetection: detection, events: events,
            vocabulary: vocabulary)
    }

    package func keywordTest(_ vocabulary: SpeechVocabulary, threshold: Float) async throws -> SpeechKeywordTest {
        try await SpeechKeywordTest.open(
            using: keywordSpotting, keywords: vocabulary.keywords(threshold: threshold), phrase: vocabulary.phrase(for:)
        )
    }

    package func wakeCapture(names: SpeechWakeNameNode, settings: (windows: Int, threshold: Double))
        async throws -> WakeNameCapture
    {
        guard case .available = await keywordSpotting?.availability else { throw WakeNameFailure.unavailable }
        let run = try await names.enrollment.activeRun()
        return try await WakeNameCapture(
            owner: names.enrollment, run: run, vad: vad, windows: settings.windows, threshold: settings.threshold)
    }

    @MainActor package func diagnostic(
        id: String, input: SpeechCaptureSource, keywordTest: SpeechKeywordTest?, wakeCapture: WakeNameCapture?,
        enhancementEnabled: @escaping @Sendable () async throws -> Bool,
        observe: @escaping @MainActor (AudioDetectionObservation) -> Void
    ) throws -> SpeechInputSession {
        let keywordAudio: (@Sendable ([Float]) async throws -> Void)?
        if let wakeCapture {
            keywordAudio = { try await wakeCapture.accept($0) }
        } else if let keywordTest {
            keywordAudio = { samples in
                let update = try await keywordTest.accept(samples)
                if let audio = update.audio {
                    await observe(.keywordAudio(samples: audio.samples, rms: audio.rms))
                }
                if let hit = update.hit {
                    await observe(.keyword(phrase: hit.phrase, silentTail: hit.silentTail))
                }
            }
        } else {
            keywordAudio = nil
        }
        return try SpeechInputSession(
            recognition: recognition, vad: vad, enhancement: enhancement,
            speechEnhancementEnabled: enhancementEnabled, sessionID: id,
            mode: keywordAudio == nil ? .soundSourceOnly : .keywordTest,
            microphoneInput: input,
            microphoneObservation: { observe(.microphone($0.layout, $0.sampleRate, $0.rms, $0.capturedAt)) },
            keywordTestAudio: keywordAudio)
    }
}
