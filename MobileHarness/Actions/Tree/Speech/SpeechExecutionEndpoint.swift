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
        try invocation.requireActiveCall()
        try await voice.prepareListening(pressed: pressed, invocation: invocation)
    }
    public func listeningPolicy() -> SpeechActions.ListeningPolicy { events.runtime.listening }

    public func setListening(enabled: Bool, invocation: any FunctionInput) async throws {
        let feedback = try SpeechActions.ListeningFeedback(
            cue: UIActions.CueRequest(cue: .wake, volume: 0.85),
            haptic: UIActions.HapticRequest(style: .heavy, intensity: 1))
        try await apply(enabled, ticket: nil, feedback: feedback, invocation: invocation)
    }

    public func updateListening(
        enabled: Bool?, ticket: UUID, feedback: SpeechActions.ListeningFeedback,
        invocation: any FunctionInput
    ) async throws {
        try await apply(enabled, ticket: ticket, feedback: feedback, invocation: invocation)
    }

    private func apply(
        _ enabled: Bool?, ticket: UUID?, feedback: SpeechActions.ListeningFeedback, invocation: any FunctionInput
    ) async throws {
        try invocation.requireActiveCall()
        try Task.checkCancellation()
        guard let voice else { throw ActionHostError.scopeClosed }
        let runtime = events.runtime
        if enabled ?? !runtime.listening.enabled { try voice.requireListeningStart() }
        let policy = try runtime.commit(enabled, ticket: ticket)
        // A slow observer must not delay native microphone shutdown.
        async let notification: Void = runtime.notify(policy, userInitiated: ticket != nil)
        if policy.enabled { await notification }
        guard self.voice === voice, runtime.listening.revision == policy.revision else { throw CancellationError() }
        try await voice.applyListening(policy, userInitiated: ticket != nil, feedback: feedback, invocation: invocation)
        await notification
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
