import Foundation
import FunctionContracts

/// Avatar.Gaze implementation over injected services; the App root owns self-description.
public final class GazeControl: Sendable {
    private let updates: any AvatarPresentationCapability
    public init(updates: any AvatarPresentationCapability) {
        self.updates = updates
    }

    public func moveEyes(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let target: UIActions.Gaze
        do {
            let arguments = ActionArguments(invocation.call.parameters)

            target = try UIActions.Gaze(
                x: arguments.requiredFiniteDouble("x", range: -1...1),
                y: arguments.requiredFiniteDouble("y", range: -1...1))
        } catch { throw UIActions.GazeError.invalidTarget }
        try await updates.present(target, invocation: invocation)
        try Task.checkCancellation()
    }

}
