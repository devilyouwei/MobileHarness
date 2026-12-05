import Foundation
import FunctionContracts

public final class FeedbackControl: Sendable {
    private let feedback: (any UIFeedbackCapability)?
    public init(feedback: (any UIFeedbackCapability)? = nil) {
        self.feedback = feedback
    }

    public func playCue(invocation: any FunctionInput) async throws {
        guard let feedback else { throw UIActions.FeedbackError.unavailable }
        try Task.checkCancellation()
        let args = ActionArguments(invocation.call.parameters)

        let cue: UIActions.Cue =
            invocation.call.parameters["cue"] == nil ? .wake : try args.requiredEnum("cue", as: UIActions.Cue.self)
        let volume =
            invocation.call.parameters["volume"] == nil ? 0.85 : try args.requiredFiniteDouble("volume", range: 0...1)
        try await feedback.playCue(UIActions.CueRequest(cue: cue, volume: volume), invocation: invocation)
        try Task.checkCancellation()
    }

    public func vibrate(invocation: any FunctionInput) async throws {
        guard let feedback else { throw UIActions.FeedbackError.unavailable }
        try Task.checkCancellation()
        let args = ActionArguments(invocation.call.parameters)

        let style: UIActions.HapticStyle =
            invocation.call.parameters["style"] == nil
            ? .heavy : try args.requiredEnum("style", as: UIActions.HapticStyle.self)
        let intensity =
            invocation.call.parameters["intensity"] == nil
            ? 1 : try args.requiredFiniteDouble("intensity", range: 0...1)
        let count = invocation.call.parameters["count"] == nil ? 1 : try args.requiredInt("count", range: 1...3)
        let interval =
            invocation.call.parameters["intervalMS"] == nil ? 80 : try args.requiredInt("intervalMS", range: 40...250)
        try await feedback.vibrate(
            UIActions.HapticRequest(style: style, intensity: intensity, count: count, intervalMS: interval),
            invocation: invocation)
        try Task.checkCancellation()
    }

}
