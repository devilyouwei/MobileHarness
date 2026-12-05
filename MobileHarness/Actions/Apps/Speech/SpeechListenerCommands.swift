import Foundation
import FunctionContracts

public final class SpeechListener: Sendable {
    private let listening: (any SpeechListeningCapability)?
    public init(listening: (any SpeechListeningCapability)? = nil) { self.listening = listening }

    public func update(_ input: any FunctionInput) async throws {
        guard let listening else { throw SpeechActionError.listeningUnavailable }
        try await SpeechListeningOperation.update(invocation: input) { enabled, paused, revision, feedback in
            try await listening.updateListening(
                enabled: enabled, paused: paused, revision: revision,
                feedback: feedback, invocation: input)
        }
    }

    public var updateFunction: ActionFunction {
        let path = SpeechActionApp.nodeDefinition.member("update")
        let doc: ActionDocTable = "Speech"
        return ActionFunction(
            path: path, displayName: ActionLocalization.title(path: path, table: doc),
            kind: .finite, completion: ActionLocalization.completion(path: path, table: doc), timeout: .seconds(90),
            handler: { input in try await self.update(input) })
    }

    @MainActor public func listeningPolicy() throws -> SpeechActions.ListeningPolicy {
        guard let listening else { throw SpeechActionError.listeningUnavailable }
        return try listening.listeningPolicy()
    }

    public func setListening(_ input: any FunctionInput) async throws {
        guard let listening else { throw SpeechActionError.listeningUnavailable }
        try await SpeechListeningOperation.setListening(invocation: input, using: listening)
    }

}

enum SpeechListeningOperation {
    /// SpeechPerception uses this fixed registered function; it is absent from model catalogs.

    public static func update(
        invocation: any FunctionInput,
        using apply: @escaping @Sendable (Bool, Bool, UInt64, SpeechActions.ListeningFeedback) async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        let arguments = ActionArguments(invocation.call.parameters)
        try arguments.validateAllowedKeys([
            "enabled", "paused", "revision", "cue", "volume", "hapticStyle", "hapticIntensity",
        ])
        let enabled = try arguments.requiredString("enabled", maximumUTF8Bytes: 5)
        let paused = try arguments.requiredString("paused", maximumUTF8Bytes: 5)
        let rawRevision = try arguments.requiredString("revision", maximumUTF8Bytes: 20)
        guard ["true", "false"].contains(enabled), ["true", "false"].contains(paused),
            let revision = UInt64(rawRevision), revision > 0
        else { throw ActionArguments.ValidationError.invalidValue("listening") }
        let cue: UIActions.Cue =
            invocation.call.parameters["cue"] == nil ? .wake : try arguments.requiredEnum("cue", as: UIActions.Cue.self)
        let volume =
            invocation.call.parameters["volume"] == nil
            ? 0.85 : try arguments.requiredFiniteDouble("volume", range: 0...1)
        let style: UIActions.HapticStyle =
            invocation.call.parameters["hapticStyle"] == nil
            ? .heavy : try arguments.requiredEnum("hapticStyle", as: UIActions.HapticStyle.self)
        let intensity =
            invocation.call.parameters["hapticIntensity"] == nil
            ? 1 : try arguments.requiredFiniteDouble("hapticIntensity", range: 0...1)
        let feedback = try SpeechActions.ListeningFeedback(
            cue: UIActions.CueRequest(cue: cue, volume: volume),
            haptic: UIActions.HapticRequest(style: style, intensity: intensity))
        try await apply(enabled == "true", paused == "true", revision, feedback)
    }
}

extension SpeechListeningOperation {
    public static func prepareListeningFunction(using capability: any SpeechListeningGestureCapability)
        -> ActionFunction
    {
        let path = SpeechActionApp.nodeDefinition.member("prepare")
        let doc: ActionDocTable = "Speech"
        return ActionFunction(
            path: path, displayName: ActionLocalization.title(path: path, table: doc),
            kind: .state, completion: ActionLocalization.completion(path: path, table: doc), timeout: .seconds(5),
            handler: { invocation in
                let arguments = ActionArguments(invocation.call.parameters)
                try arguments.validateAllowedKeys(["pressed"])
                let raw = try arguments.requiredString("pressed", maximumUTF8Bytes: 5)
                guard ["true", "false"].contains(raw) else {
                    throw ActionArguments.ValidationError.invalidValue("pressed")
                }
                let pressed = raw == "true"
                try await capability.prepareListening(pressed: pressed, invocation: invocation)
            })
    }
}

// Public intent takes only an enabled flag. The perception owner supplies the policy revision.
extension SpeechListeningOperation {
    public static func setListening(
        invocation: any FunctionInput, using listening: any SpeechListeningCapability
    ) async throws {
        let arguments = ActionArguments(invocation.call.parameters)
        try arguments.validateAllowedKeys(["enabled"])
        let enabled = try arguments.argument("enabled", as: Bool.self)
        try Task.checkCancellation()
        try await listening.setListening(enabled: enabled, invocation: invocation)
        try Task.checkCancellation()
    }
}
