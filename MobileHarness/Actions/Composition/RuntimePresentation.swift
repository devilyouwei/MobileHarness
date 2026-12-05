import Foundation
import FunctionContracts
import UI

/// Cross-app attachment lifetime and forwarding only; feature owners implement the effects.
@MainActor
public final class RuntimePresentation: ExpressionPresentationCapability, AvatarPresentationCapability,
    PosePresentationCapability, UIFeedbackCapability, BluetoothStatusPresentationCapability,
    LoadingExpressionPresentationCapability
{
    private let connections: PresentationConnections
    private let expression: ExpressionPresentation
    private let avatar: AvatarPresentation
    private let bluetooth: BluetoothStatusPresenter
    private let pose: CameraPosePresenter
    public let homeEffects: any HomeEffectsPresenting
    public let expressions: any ExpressionPresenting
    public var feedback: (any UIFeedbackCapability & AnyObject)? {
        get { avatar.feedback }
        set { avatar.feedback = newValue }
    }
    public init(
        rootSessionID: String, effects: any HomeEffectsPresenting,
        expressions: any ExpressionPresenting, homeBluetooth: any BluetoothConnectionPresenting
    ) {
        let connections = PresentationConnections()
        self.connections = connections
        homeEffects = effects
        self.expressions = expressions
        expression = ExpressionPresentation(
            rootSessionID: rootSessionID, expressions: expressions,
            voice: { try connections.requireVoice() })
        avatar = AvatarPresentation(
            voice: { try connections.requireVoice() },
            gaze: { target, invocation in try connections.requireCamera().present(target, invocation: invocation) },
            output: { observation in await connections.voice?.show(observation) })
        bluetooth = BluetoothStatusPresenter(
            rootSessionID: rootSessionID, home: homeBluetooth)
        pose = CameraPosePresenter(camera: { try connections.requireCamera() })
    }
    public func bindVoice(_ value: any VoicePresentationHandling) throws {
        guard connections.voice == nil else { throw ActionHostError.scopeClosed }
        connections.voice = value
    }
    public func unbindVoice(_ value: any VoicePresentationHandling) {
        if connections.voice === value {
            homeEffects.stop()
            connections.voice = nil
        }
    }
    public func bindCamera(_ value: any CameraOutputHandling) throws {
        guard connections.camera == nil else { throw ActionHostError.scopeClosed }
        connections.camera = value
    }
    public func unbindCamera(_ value: any CameraOutputHandling) {
        if connections.camera === value { connections.camera = nil }
    }
    public func presentBluetoothHome(
        _ value: BluetoothPresentationPhase, revision: UInt64, invocation: any FunctionInput
    ) async throws {
        try await bluetooth.presentBluetoothHome(value, revision: revision, invocation: invocation)
    }
    public func setLoadingExpression(_ enabled: Bool, revision: UInt64, invocation: any FunctionInput) async throws {
        try await expression.setLoadingExpression(enabled, revision: revision, invocation: invocation)
    }
    public func setReplyWaiting(_ enabled: Bool, requestID: String, invocation: any FunctionInput) async throws {
        try await expression.setReplyWaiting(enabled, requestID: requestID, invocation: invocation)
    }
    public func presentExpression(_ value: UIActions.Emotion, invocation: any FunctionInput) async throws {
        try await expression.presentExpression(value, invocation: invocation)
    }
    public func restoreExpression(invocation: any FunctionInput) async throws {
        try await expression.restoreExpression(invocation: invocation)
    }
    public func setExpression(_ value: UIActions.Emotion, invocation: any FunctionInput) async throws {
        try await expression.setExpression(value, invocation: invocation)
    }
    public func playCue(_ value: UIActions.CueRequest, invocation: any FunctionInput) async throws {
        try await avatar.playCue(value, invocation: invocation)
    }
    public func vibrate(_ value: UIActions.HapticRequest, invocation: any FunctionInput) async throws {
        try await avatar.vibrate(value, invocation: invocation)
    }
    public func present(_ text: String, invocation: any FunctionInput) async throws {
        try await avatar.present(text, invocation: invocation)
    }
    public func presentTranscript(_ text: String, invocation: any FunctionInput) async throws {
        try await avatar.presentTranscript(text, invocation: invocation)
    }
    public func finishTranscript(invocation: any FunctionInput) async throws {
        try await avatar.finishTranscript(invocation: invocation)
    }
    public func beginReplyTurn(invocation: any FunctionInput) async throws {
        try await avatar.beginReplyTurn(invocation: invocation)
    }
    public func presentVoiceState(_ value: UIActions.VoiceState, invocation: any FunctionInput) async throws {
        try await avatar.presentVoiceState(value, invocation: invocation)
    }
    public func present(_ value: UIActions.Gaze, invocation: any FunctionInput) async throws {
        try await avatar.present(value, invocation: invocation)
    }
    public func present(_ value: PoseOverlay, sessionID: String) async throws {
        try await pose.present(value, sessionID: sessionID)
    }
    public func present(_ value: PoseOverlay, invocation: any FunctionInput) async throws {
        try await pose.present(value, invocation: invocation)
    }
    public func observeTranscript(_ text: String, sessionID: String) throws {
        try avatar.observeTranscript(text, sessionID: sessionID)
    }
    public func output(_ observation: ActionOutputObservation) async { await avatar.output(observation) }
}

@MainActor private final class PresentationConnections {
    weak var voice: (any VoicePresentationHandling)?
    weak var camera: (any CameraOutputHandling)?
    func requireVoice() throws -> any VoicePresentationHandling {
        guard let voice else { throw ActionHostError.scopeClosed }
        return voice
    }
    func requireCamera() throws -> any CameraOutputHandling {
        guard let camera else { throw ActionHostError.scopeClosed }
        return camera
    }
}
