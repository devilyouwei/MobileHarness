import Foundation
import FunctionContracts

/// Avatar.Caption implementation over injected services; the App root owns self-description.
public final class CaptionControl: Sendable {
    private let updates: any AvatarPresentationCapability
    public init(updates: any AvatarPresentationCapability) {
        self.updates = updates
    }

    public func beginReplyTurn(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        try await updates.beginReplyTurn(invocation: invocation)
        try Task.checkCancellation()
    }

    /// Replace the recognition caption; unlike UI.print, empty text is an explicit clear.

    public func setTranscript(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let text: String
        do {
            let arguments = ActionArguments(invocation.call.parameters)

            text = try arguments.requiredString("text", maximumUTF8Bytes: 4096, allowBlank: true)
        } catch { throw UIActions.PresentationError.invalidText }
        try await updates.presentTranscript(text, invocation: invocation)
        try Task.checkCancellation()
    }

    public func finishTranscript(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        try await updates.finishTranscript(invocation: invocation)
        try Task.checkCancellation()
    }

    public func print(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let text: String
        do {
            let arguments = ActionArguments(invocation.call.parameters)

            text = try arguments.requiredString("text", maximumUTF8Bytes: 2000, allowBlank: false)
        } catch { throw UIActions.PresentationError.invalidText }
        try await updates.present(text, invocation: invocation)
        try Task.checkCancellation()
    }

}
