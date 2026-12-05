import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import PlatformKit
import StorageCore
import UI

/// Expression-owned renderer coordination, independent of caption and camera presentation.
@MainActor final class ExpressionPresentation: ExpressionPresentationCapability, LoadingExpressionPresentationCapability
{
    private let rootSessionID: String
    let expressions: any ExpressionPresenting
    private let voice: @MainActor () throws -> any VoicePresentationHandling
    private var waitingPublisher: (incarnation: String?, sequence: UInt64)?
    init(
        rootSessionID: String, expressions: any ExpressionPresenting,
        voice: @escaping @MainActor () throws -> any VoicePresentationHandling
    ) {
        self.rootSessionID = rootSessionID
        self.expressions = expressions
        self.voice = voice
    }
    private func validateApplicationControl(_ invocation: any FunctionInput) throws {
        try Task.checkCancellation()
        guard invocation.context.sessionID == rootSessionID else { throw ActionHostError.unauthorized }
    }
    public func setLoadingExpression(_ enabled: Bool, revision: UInt64, invocation: any FunctionInput) async throws {
        try validateApplicationControl(invocation)
        switch expressions.setLoading(enabled, revision: revision) {
        case .applied, .superseded: return
        case .rejected: throw UIContainerError.stale
        }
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
