import FunctionContracts

/// Forwards eye movements to the current voice presentation connection.
@MainActor final class ExpressionPresentation: ExpressionPresentationCapability {
    private let voice: @MainActor () throws -> any VoicePresentationHandling
    init(voice: @escaping @MainActor () throws -> any VoicePresentationHandling) {
        self.voice = voice
    }
    public func presentExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws {
        let voice = try self.voice()
        try await voice.presentExpression(emotion, invocation: invocation)
    }
    public func restoreExpression(invocation: any FunctionInput) async throws {
        let voice = try self.voice()
        try await voice.restoreExpression(invocation: invocation)
    }
    public func setExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws {
        let voice = try self.voice()
        try voice.setExpression(emotion, invocation: invocation)
    }
}
