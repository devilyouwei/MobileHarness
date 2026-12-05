import Foundation
import FunctionContracts

/// Camera.Pose implementation over injected services; the App root owns self-description.
public final class PoseDisplay: Sendable {
    private let pose: any PosePresentationCapability
    public init(pose: any PosePresentationCapability) {
        self.pose = pose
    }

    /// Atomically replaces all displayed skeletons; an empty people list clears them.

    public func showPose(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        guard let payload = invocation.call.parameters["payload"], payload.utf8.count <= 3000,
            let overlay = try? JSONDecoder().decode(PoseOverlay.self, from: Data(payload.utf8)),
            overlay.timestamp.isFinite, overlay.timestamp >= 0, (0...3).contains(overlay.rotation),
            overlay.people.count <= 6, overlay.statistics?.isValid ?? true,
            overlay.people.allSatisfy({ person in
                person.count == 17
                    && person.allSatisfy {
                        (-10000...20000).contains($0.x) && (-10000...20000).contains($0.y)
                            && (0...1000).contains($0.confidence)
                    }
            })
        else { throw UIActions.PoseError.invalidPayload }
        try await pose.present(overlay, invocation: invocation)
        try Task.checkCancellation()
    }

}
