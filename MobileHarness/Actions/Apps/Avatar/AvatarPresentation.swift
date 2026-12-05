import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import PlatformKit
import StorageCore
import UI

/// Caption, voice indicator and feedback effects share one injected voice connection.
@MainActor final class AvatarPresentation: AvatarPresentationCapability, UIFeedbackCapability {
    private let voice: @MainActor () throws -> any VoicePresentationHandling
    private let gaze: @MainActor (UIActions.Gaze, any FunctionInput) throws -> Void
    private let observeOutput: @MainActor (ActionOutputObservation) async -> Void
    weak var feedback: (any UIFeedbackCapability & AnyObject)?
    init(
        voice: @escaping @MainActor () throws -> any VoicePresentationHandling,
        gaze: @escaping @MainActor (UIActions.Gaze, any FunctionInput) throws -> Void,
        output: @escaping @MainActor (ActionOutputObservation) async -> Void
    ) {
        self.voice = voice
        self.gaze = gaze
        observeOutput = output
    }
    public func playCue(_ request: UIActions.CueRequest, invocation: any FunctionInput) async throws {
        guard let feedback else { throw ActionHostError.scopeClosed }
        try await feedback.playCue(request, invocation: invocation)
    }
    public func vibrate(_ request: UIActions.HapticRequest, invocation: any FunctionInput) async throws {
        guard let feedback else { throw ActionHostError.scopeClosed }
        try await feedback.vibrate(request, invocation: invocation)
    }
    public func present(_ text: String, invocation: any FunctionInput) async throws {
        let voice = try self.voice()
        try voice.present(text, invocation: invocation)
    }
    public func presentTranscript(_ text: String, invocation: any FunctionInput) async throws {
        let voice = try self.voice()
        try voice.presentTranscript(text, invocation: invocation)
    }
    public func finishTranscript(invocation: any FunctionInput) async throws {
        let voice = try self.voice()
        try voice.finishTranscript(invocation: invocation)
    }
    public func beginReplyTurn(invocation: any FunctionInput) async throws {
        let voice = try self.voice()
        try voice.beginReplyTurn(invocation: invocation)
    }
    public func presentVoiceState(_ state: UIActions.VoiceState, invocation: any FunctionInput) async throws {
        let voice = try self.voice()
        try voice.presentVoiceState(state, invocation: invocation)
    }
    func present(_ target: UIActions.Gaze, invocation: any FunctionInput) async throws {
        try gaze(target, invocation)
    }
    func observeTranscript(_ text: String, sessionID: String) throws {
        try voice().observeTranscript(text, sessionID: sessionID)
    }
    func output(_ observation: ActionOutputObservation) async { await observeOutput(observation) }
}
