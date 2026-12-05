import Foundation

public enum SpeechPlaybackSource: Equatable, Sendable {
    case cached(String)
    case file(UUID)
}

@MainActor
public protocol VoiceOutputHandling: VoicePresentationHandling {
    @MainActor func listeningPolicy() throws -> SpeechActions.ListeningPolicy
    func setListening(enabled: Bool, invocation: any FunctionInput) async throws
    func prepareListening(pressed: Bool, invocation: any FunctionInput) async throws
    func validateCameraControl(invocation: any FunctionInput) throws
    func updateListening(
        enabled: Bool, paused: Bool, revision: UInt64, feedback: SpeechActions.ListeningFeedback,
        invocation: any FunctionInput) async throws
    func playCue(_ request: UIActions.CueRequest, invocation: any FunctionInput) async throws
    func vibrate(_ request: UIActions.HapticRequest, invocation: any FunctionInput) async throws
    func play(source: SpeechPlaybackSource, invocation: any FunctionInput) async throws
    func setVolume(_ volume: Double)
}

extension VoiceOutputHandling {
    @MainActor public func listeningPolicy() throws -> SpeechActions.ListeningPolicy {
        throw SpeechActionError.listeningUnavailable
    }

    public func setListening(enabled: Bool, invocation: any FunctionInput) async throws {
        throw SpeechActionError.listeningUnavailable
    }

    public func prepareListening(pressed: Bool, invocation: any FunctionInput) async throws {
        throw ActionHostError.unsupportedContract
    }
}
