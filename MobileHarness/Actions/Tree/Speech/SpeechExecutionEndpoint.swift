import Foundation
import FunctionContracts

/// Stable speech capability port; the root-owned native session is bound weakly for its lifetime.
@MainActor
public final class SpeechExecutionEndpoint: SpeechPlaybackCapability, SpeechListeningCapability,
    SpeechListeningGestureCapability, AudioDetectionCapability, UIFeedbackCapability
{
    let events = SpeechEventNodes()
    private var targetVolume: Double = 1
    private weak var voice: (any VoiceOutputHandling)?
    public weak var audioDetection: AudioDetectionPresentation?
    public init() {}
    public func bind(_ value: any VoiceOutputHandling) throws {
        guard voice == nil else { throw ActionHostError.scopeClosed }
        voice = value
        value.setVolume(targetVolume)
    }
    public func unbind(_ value: any VoiceOutputHandling) {
        if voice === value { voice = nil }
    }
    public func prepareListening(pressed: Bool, invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try await voice.prepareListening(pressed: pressed, invocation: invocation)
    }
    public func listeningPolicy() throws -> SpeechActions.ListeningPolicy {
        guard let voice else { throw ActionHostError.scopeClosed }
        return try voice.listeningPolicy()
    }
    public func setListening(enabled: Bool, invocation: any FunctionInput) async throws {
        try invocation.requireActiveCall()
        guard let voice else { throw ActionHostError.scopeClosed }
        try await voice.setListening(enabled: enabled, invocation: invocation)
    }
    public func updateListening(
        enabled: Bool, paused: Bool, revision: UInt64, feedback: SpeechActions.ListeningFeedback,
        invocation: any FunctionInput
    ) async throws {
        try invocation.requireActiveCall()
        guard let voice else { throw ActionHostError.scopeClosed }
        try await voice.updateListening(
            enabled: enabled, paused: paused, revision: revision, feedback: feedback, invocation: invocation)
    }
    public func playCue(_ request: UIActions.CueRequest, invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try await voice.playCue(request, invocation: invocation)
    }
    public func vibrate(_ request: UIActions.HapticRequest, invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try await voice.vibrate(request, invocation: invocation)
    }
    public func play(source: SpeechPlaybackSource, invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try await voice.play(source: source, invocation: invocation)
    }
    public func setVolume(_ volume: Double) {
        targetVolume = volume
        voice?.setVolume(volume)
    }

    public func runDetection(invocation: any FunctionInput) async throws {
        try invocation.requireActiveCall()
        guard let audioDetection, let readiness = invocation.attachment as? AudioDetectionReadiness else {
            throw ActionHostError.scopeClosed
        }
        try await audioDetection.start(readiness: readiness)
    }
}
