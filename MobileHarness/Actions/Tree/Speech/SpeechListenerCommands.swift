import Foundation
import FunctionContracts

public final class SpeechListener: Sendable {
    private let listening: (any SpeechListeningCapability)?
    public init(listening: (any SpeechListeningCapability)? = nil) { self.listening = listening }

    public func update(_ input: any FunctionInput) async throws {
        guard let listening else { throw SpeechActionError.listeningUnavailable }
        try await SpeechListeningOperation.update(invocation: input) { enabled, ticket, feedback in
            try await listening.updateListening(
                enabled: enabled, ticket: ticket,
                feedback: feedback, invocation: input)
        }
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
        using apply: @escaping @Sendable (Bool?, UUID, SpeechActions.ListeningFeedback) async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        let arguments = ActionArguments(invocation.call.parameters)
        try arguments.validateAllowedKeys([
            "intent", "ticket", "cue", "volume", "hapticStyle", "hapticIntensity",
        ])
        let intent = try arguments.requiredString("intent", maximumUTF8Bytes: 6)
        let rawTicket = try arguments.requiredString("ticket", maximumUTF8Bytes: 36)
        guard ["true", "false", "toggle"].contains(intent), let ticket = UUID(uuidString: rawTicket)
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
        try await apply(Bool(intent), ticket, feedback)
    }
}

// Public intent takes only an enabled flag. Only Speech assigns the committed revision.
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
