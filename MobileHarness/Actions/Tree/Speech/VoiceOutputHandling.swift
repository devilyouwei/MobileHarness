import Foundation

public enum SpeechPlaybackSource: Equatable, Sendable {
    case cached(String)
    case file(UUID)
}

@MainActor
public protocol VoiceOutputHandling: VoicePresentationHandling {
    func requireListeningStart() throws
    func applyListening(
        _ policy: SpeechActions.ListeningPolicy, userInitiated: Bool, feedback: SpeechActions.ListeningFeedback,
        invocation: any FunctionInput) async throws
    func playCue(_ request: UIActions.CueRequest, invocation: any FunctionInput) async throws
    func vibrate(_ request: UIActions.HapticRequest, invocation: any FunctionInput) async throws
    func play(source: SpeechPlaybackSource, invocation: any FunctionInput) async throws
    func setVolume(_ volume: Double)
}

extension VoiceOutputHandling {
    public func prepareListening(pressed: Bool, invocation: any FunctionInput) async throws {
        throw ActionHostError.unsupportedContract
    }
}
