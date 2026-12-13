import Foundation
import ModelKit
import PlatformKit

/// Owned by one capture controller. Copies retain the exact actors they were issued for,
/// so delayed cleanup never follows a replacement capture or a new turn.
package struct SpeechRecognitionPipeline: Sendable {
    private let recognition: any SpeechRecognitionCapability
    private let vad: any VoiceActivityCapability
    private let endpoint: (any SpeechEndpointCapability)?
    private let preparation: SpeechPCMPreparation
    private var segmenter: VoiceActivitySegmenter?
    private var turn: SpeechRecognitionTurn?

    package init(
        recognition: any SpeechRecognitionCapability, vad: any VoiceActivityCapability,
        enhancement: (any SpeechEnhancementCapability)?, endpoint: (any SpeechEndpointCapability)?
    ) throws {
        self.recognition = recognition
        self.vad = vad
        self.endpoint = endpoint
        preparation = try SpeechPCMPreparation(enhancement: enhancement)
    }

    func readiness() async -> (ready: Bool, buffered: Double) { await turn?.readiness ?? (false, 0) }
    func cancelTurn() async { await turn?.cancel() }
    func finishTurn() async throws -> String { try await turn?.finish() ?? "" }
    package var isOpen: Bool { segmenter != nil }

    package func open() async throws -> VoiceActivitySegmenter {
        try await VoiceActivitySegmenter.open(using: vad, endpointConfirmation: endpoint)
    }

    package mutating func install(_ session: VoiceActivitySegmenter) { segmenter = session }

    package mutating func beginTurn(
        sessionID: String, locale: String = "auto", preview: @escaping @Sendable (String) async throws -> Void
    ) {
        turn = SpeechRecognitionTurn(recognition: recognition, sessionID: sessionID, locale: locale, preview: preview)
    }

    package func configure(enabled: Bool) async throws { try await preparation.configure(enabled: enabled) }
    package func resetAudio() async { await preparation.reset() }
    package func resetLevelCalibration() async { await segmenter?.resetLevelCalibration() }
    package func reset(requireFreshOnset: Bool, acceptedTranscript: Bool) async throws {
        try await segmenter?.reset(requireFreshOnset: requireFreshOnset, acceptedTranscript: acceptedTranscript)
    }
    package func process(_ frame: MicrophoneFrame, timestamp: TimeInterval) async throws -> [AudioFrame] {
        try await preparation.process(frame, timestamp: timestamp)
    }

    package func cancel() async {
        await turn?.cancel()
        await segmenter?.cancel()
    }
    package mutating func clear() {
        turn = nil
        segmenter = nil
    }

    /// Segmentation precedes publication. Commit only after the caller rechecks capture admission.
    package struct Observation: Sendable {
        package let result: VoiceSegmentation
        package let onset: SpeechOnsetPolicy
        fileprivate let turn: SpeechRecognitionTurn
        package enum Endpoint { case speech, noText }

        package func commit() async throws -> Endpoint? {
            var events: [VoiceStreamEvent] = []
            for event in result.streamEvents {
                events.append(event)
                if case .end(let reason) = event, reason != .maximumDuration {
                    try await turn.enqueue(events)
                    return .speech
                }
            }
            try await turn.enqueue(events)
            return await turn.reachedNoTextEndpoint ? .noText : nil
        }

        package func finish(_ endpoint: Endpoint) async throws -> String {
            try await turn.finish(noTextGrace: endpoint == .noText ? .milliseconds(500) : nil)
        }
    }

    package func observe(
        _ frame: AudioFrame, windows: Int, threshold: Double, playing: Bool,
        useShortEndpoint: Bool
    ) async throws -> Observation {
        guard let segmenter, let turn else { throw CapabilityError.sessionClosed }
        let onset = SpeechOnsetPolicy(windows: windows, threshold: threshold, playing: playing)
        let result = try await segmenter.process(
            frame, threshold: onset.threshold, onsetWindows: onset.onsetWindows,
            useShortEndpoint: useShortEndpoint, onsetThreshold: onset.onsetThreshold, playing: playing)
        return Observation(result: result, onset: onset, turn: turn)
    }

    package static func transcribeRecording(
        _ pcm: [Float], using recognition: any SpeechRecognitionCapability, locale: String = "auto"
    )
        async throws
        -> String
    {
        let turn = SpeechRecognitionTurn(
            recognition: recognition, sessionID: UUID().uuidString, locale: locale, preview: { _ in })
        do {
            let format = try AudioFormat(sampleRate: 16000, channels: 1, encoding: .float32)
            for offset in stride(from: 0, to: pcm.count, by: 2048) {
                let chunk = Array(pcm[offset..<min(pcm.count, offset + 2048)])
                let frame = try AudioFrame(
                    floatSamples: chunk, format: format, sequence: UInt64(offset),
                    timestamp: Double(offset) / 16000)
                try await turn.enqueue([.audio([frame])])
            }
            let name = try await turn.finish(noTextGrace: .seconds(4))
            await turn.cancel()
            return name
        } catch {
            await turn.cancel()
            throw error
        }
    }
}
