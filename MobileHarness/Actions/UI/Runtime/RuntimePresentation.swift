import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import PlatformKit
import StorageCore
import UI

/// A whole role binds atomically. Closures in the handler registry never own session resources.
@MainActor
public final class RuntimePresentation: UIPresentationCapability, UIUpdateCapability,
    PosePresentationCapability, UIFeedbackCapability,
    BluetoothStatusPresentationCapability, LoadingExpressionPresentationCapability
{
    private var waitingPublisher: (incarnation: String?, sequence: UInt64)?
    private let rootSessionID: String
    private let homeBluetooth: any BluetoothConnectionPresenting
    private let deviceBluetooth: any BluetoothConnectionPresenting
    public func presentBluetoothHome(
        _ phase: BluetoothPresentationPhase, revision: UInt64, invocation: any FunctionInput
    ) async throws {
        try validateApplicationControl(invocation)
        guard let status = BluetoothConnectionStatus(rawValue: phase.rawValue),
            homeBluetooth.presentBluetoothConnection(status, revision: revision)
        else { throw UIContainerError.stale }
    }
    public func presentBluetoothSettings(
        _ phase: BluetoothPresentationPhase, revision: UInt64, invocation: any FunctionInput
    ) async throws {
        try validateApplicationControl(invocation)
        guard let status = BluetoothConnectionStatus(rawValue: phase.rawValue),
            deviceBluetooth.presentBluetoothConnection(status, revision: revision)
        else { throw UIContainerError.stale }
    }
    private func validateApplicationControl(_ invocation: any FunctionInput) throws {
        try Task.checkCancellation()
        guard invocation.context.sessionID == rootSessionID,
            invocation.context.allowsSessionControl
        else { throw ActionHostError.unauthorized }
    }
    public func setLoadingExpression(_ enabled: Bool, revision: UInt64, invocation: any FunctionInput) async throws {
        try validateApplicationControl(invocation)
        switch expressions.setLoading(enabled, revision: revision) {
        case .applied, .superseded: return
        case .rejected: throw UIContainerError.stale
        }
    }
    public weak var feedback: (any UIFeedbackCapability & AnyObject)?
    public let homeEffects: any HomeEffectsPresenting
    public let expressions: any ExpressionPresenting
    public init(
        rootSessionID: String,
        effects: any HomeEffectsPresenting, expressions: any ExpressionPresenting,
        homeBluetooth: any BluetoothConnectionPresenting, deviceBluetooth: any BluetoothConnectionPresenting
    ) {
        self.homeBluetooth = homeBluetooth
        self.deviceBluetooth = deviceBluetooth
        homeEffects = effects
        self.expressions = expressions
        self.rootSessionID = rootSessionID
    }
    private weak var voice: (any VoicePresentationHandling)?
    private weak var camera: (any CameraOutputHandling)?
    public func bindVoice(_ value: any VoicePresentationHandling) throws {
        guard voice == nil else { throw ActionHostError.scopeClosed }
        voice = value
    }
    public func unbindVoice(_ value: any VoicePresentationHandling) {
        if voice === value {
            homeEffects.stop()
            voice = nil
        }
    }
    public func bindCamera(_ value: any CameraOutputHandling) throws {
        guard camera == nil else { throw ActionHostError.scopeClosed }
        camera = value
    }
    public func unbindCamera(_ value: any CameraOutputHandling) {
        if camera === value { camera = nil }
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
        guard let voice else { throw ActionHostError.scopeClosed }
        try voice.present(text, invocation: invocation)
    }
    public func presentTranscript(_ text: String, invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try voice.presentTranscript(text, invocation: invocation)
    }
    public func finishTranscript(invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try voice.finishTranscript(invocation: invocation)
    }
    public func setReplyWaiting(_ enabled: Bool, requestID: String, invocation: any FunctionInput) async throws {
        try validateApplicationControl(invocation)
        let incarnation = invocation.executionOwner?.incarnation
        let sequence = invocation.context.sequence
        guard sequence > 0 else { throw ActionHostError.unauthorized }
        if let waitingPublisher, waitingPublisher.incarnation == incarnation, sequence <= waitingPublisher.sequence {
            return
        }
        try expressions.setRequestWaiting(enabled, requestID: requestID)
        waitingPublisher = (incarnation, sequence)
    }
    public func beginReplyTurn(invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try voice.beginReplyTurn(invocation: invocation)
    }
    public func presentVoiceState(_ state: UIActions.VoiceState, invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try voice.presentVoiceState(state, invocation: invocation)
    }
    public func presentExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try await voice.presentExpression(emotion, invocation: invocation)
    }
    public func restoreExpression(invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try await voice.restoreExpression(invocation: invocation)
    }
    public func setExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        try voice.setExpression(emotion, invocation: invocation)
    }
    public func present(_ target: UIActions.Gaze, invocation: any FunctionInput) async throws {
        guard let camera else { throw ActionHostError.scopeClosed }
        try camera.present(target, invocation: invocation)
    }
    public func present(_ overlay: Actions.PoseOverlay, sessionID: String) async throws {
        guard let camera else { throw ActionHostError.scopeClosed }
        try camera.present(overlay, frame: nil, sessionID: sessionID)
    }
    public func present(_ overlay: Actions.PoseOverlay, invocation: any FunctionInput) async throws {
        guard let camera else { throw ActionHostError.scopeClosed }
        try camera.present(
            overlay, frame: invocation.attachment as? CameraFrame, sessionID: invocation.context.sessionID)
    }

    public func observeTranscript(_ text: String, sessionID: String) throws {
        guard let voice else { throw ActionHostError.scopeClosed }
        voice.observeTranscript(text, sessionID: sessionID)
    }
    public func output(_ envelope: ActionOutputObservation) async {
        await voice?.show(envelope)
    }
}
