import Foundation
import FunctionContracts
import Synchronization
import UI

@Node(path: "Expression", doc: "Expression")
public final class ExpressionActionApp: CapabilityModule, CompiledActionApp {
    static let returningTools: ReturningTools = .only(["setLoading"])

    static func bind(
        presentation: any ExpressionPresentationCapability,
        loading: (any LoadingExpressionPresentationCapability)?,
        ui: UIContainer?
    ) -> ActionAppBinding {
        .init(ExpressionActionApp.self, [ExpressionActionApp(presentation: presentation, loading: loading, ui: ui)])
    }

    private let ui: UIContainer?
    private let presentation: any ExpressionPresentationCapability
    private let loading: (any LoadingExpressionPresentationCapability)?
    private let overrides = Mutex<[String: UIActions.Emotion]>([:])
    private static let maximumOverrides = 128

    public init(
        presentation: any ExpressionPresentationCapability,
        loading: (any LoadingExpressionPresentationCapability)? = nil, ui: UIContainer? = nil
    ) {
        self.ui = ui
        self.presentation = presentation
        self.loading = loading
    }
    public var definitions: [ActionFunction] { nodeFunctions }
    public var appStates: [BoundAppState] { nodeStates }

    @State(name: "current", type: .optional(ExpressionFacts.stateSchema))
    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            guard let ui else { return try ActionStateProjection.snapshot(Optional<ExpressionFacts>.none) }
            let value = ui.home.expressionRendering
            return try ActionStateProjection.snapshot(
                ExpressionFacts(
                    base: value.base, effective: value.effective, overridden: value.overridden,
                    transitioning: value.transitioning, loading: value.loading,
                    rendererAvailable: value.rendererAvailable))
        }
    }

    @Action(
        name: "express",
        parameters: [.init("emotion", values: UIActions.Emotion.allCases.filter { $0 != .clear }.map(\.rawValue))],
        start: Self.startExpress, end: Self.endExpress, timeout: .seconds(5))
    public func express(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let emotion = try transientEmotion(invocation)
        do {
            try await presentation.presentExpression(emotion, invocation: invocation)
            try Task.checkCancellation()
        } catch {
            let primary = error
            do { try await presentation.restoreExpression(invocation: invocation) } catch {
                throw UIActions.ExpressionCleanupFailure(primary: primary, cleanup: error)
            }
            throw primary
        }
        try await presentation.restoreExpression(invocation: invocation)
        try Task.checkCancellation()
    }

    private func startExpress(_ invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let emotion = try transientEmotion(invocation)
        guard let owner = ActionTagRuntime.current.owner else { throw ActionExecutionError.invalidInvocation }
        try overrides.withLock { values in
            guard values[owner] == nil, values.count < Self.maximumOverrides else {
                throw UIActions.PresentationError.invalidCall
            }
            values[owner] = emotion
        }
        do {
            try await presentation.presentExpression(emotion, invocation: invocation)
            try Task.checkCancellation()
        } catch {
            overrides.withLock { $0[owner] = nil }
            let primary = error
            do { try await presentation.restoreExpression(invocation: invocation) } catch {
                throw UIActions.ExpressionCleanupFailure(primary: primary, cleanup: error)
            }
            throw primary
        }
    }

    private func endExpress(_ invocation: any FunctionInput) async throws {
        // Closing cleanup must run even if its enclosing task has been cancelled.
        defer {
            if let owner = ActionTagRuntime.current.owner { overrides.withLock { $0[owner] = nil } }
        }
        try await presentation.restoreExpression(invocation: invocation)
    }

    /// Internal observation of this owner's lexical values; never a model mutation surface.
    var heldExpression: UIActions.Emotion? {
        let current = ActionTagRuntime.current
        let identities = [current.owner].compactMap { $0 } + current.ancestors.reversed()
        return overrides.withLock { values in identities.compactMap { values[$0] }.first }
    }

    @Action(
        name: "setExpression", parameters: [.init("emotion", values: UIActions.Emotion.allCases.map(\.rawValue))],
        kind: .state, timeout: .seconds(5))
    public func setExpression(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        try await presentation.setExpression(decode(invocation), invocation: invocation)
        try Task.checkCancellation()
    }

    @Action(
        name: "setReplyWaiting", parameters: [.init("enabled", type: .boolean), .init("requestID")],
        kind: .state, timeout: .seconds(5))
    public func setReplyWaiting(invocation: any FunctionInput) async throws {
        let args = ActionArguments(invocation.call.parameters)
        let enabled = try args.argument("enabled", as: Bool.self)
        let requestID = try args.requiredString("requestID", maximumUTF8Bytes: 128)
        try Task.checkCancellation()
        try await presentation.setReplyWaiting(enabled, requestID: requestID, invocation: invocation)
        try Task.checkCancellation()
    }

    @Action(
        name: "setLoading", parameters: [.init("enabled", type: .boolean), .init("revision", type: .integer)],
        kind: .state, timeout: .seconds(5))
    public func setLoading(invocation: any FunctionInput) async throws {
        guard let loading else { throw UIActions.PresentationError.invalidCall }
        let args = ActionArguments(invocation.call.parameters)
        let enabled = try args.argument("enabled", as: Bool.self)
        let raw = try args.requiredString("revision", maximumUTF8Bytes: 20)
        guard let revision = UInt64(raw), revision > 0 else { throw UIActions.PresentationError.invalidCall }
        try Task.checkCancellation()
        try await loading.setLoadingExpression(enabled, revision: revision, invocation: invocation)
    }

    private func decode(_ invocation: any FunctionInput) throws -> UIActions.Emotion {
        do {
            return try ActionArguments(invocation.call.parameters).requiredEnum("emotion", as: UIActions.Emotion.self)
        } catch { throw UIActions.ExpressionError.invalidEmotion }
    }
    private func transientEmotion(_ invocation: any FunctionInput) throws -> UIActions.Emotion {
        let emotion = try decode(invocation)
        guard emotion != .clear else { throw UIActions.ExpressionError.invalidEmotion }
        return emotion
    }
}

@State(fields: .reflected)
struct ExpressionFacts: ActionStateReflecting {
    let base: String
    let effective: String
    let overridden: Bool
    let transitioning: Bool
    let loading: Bool
    let rendererAvailable: Bool
}
