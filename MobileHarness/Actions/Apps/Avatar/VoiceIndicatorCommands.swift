import Foundation
import FunctionContracts

/// Avatar.VoiceState implementation over injected services; the App root owns self-description.
public final class VoiceIndicator: Sendable {
    private let updates: any AvatarPresentationCapability
    public init(updates: any AvatarPresentationCapability) {
        self.updates = updates
    }

    public func setVoiceState(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let state: UIActions.VoiceState
        do {
            let arguments = ActionArguments(invocation.call.parameters)

            state = try arguments.requiredEnum("state", as: UIActions.VoiceState.self)
        } catch { throw UIActions.PresentationError.invalidCall }
        try await updates.presentVoiceState(state, invocation: invocation)
        try Task.checkCancellation()
    }

}
