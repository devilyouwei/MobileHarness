import Foundation
import FunctionContracts

public final class NexArmTracking: Sendable {
    private let send: @Sendable (Double, Double, any FunctionInput) async throws -> Void
    public init(send: @escaping @Sendable (Double, Double, any FunctionInput) async throws -> Void) {
        self.send = send
    }

    /// Publishes a latest target to the host-owned, resource-guarded worker.
    /// The publication itself holds no motor fence; it must remain available during tracking.

    public func aim(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let base: Double
        let pitch: Double
        do {
            let arguments = ActionArguments(invocation.call.parameters)
            try arguments.validateAllowedKeys(["base", "pitch"])
            let limit = 4 * Double.pi
            base = try arguments.requiredFiniteDouble("base", range: -limit...limit)
            pitch = try arguments.requiredFiniteDouble("pitch", range: -limit...limit)
        } catch {
            throw NexArmActions.AimError.invalidAngle
        }
        try await send(base, pitch, invocation)
        try Task.checkCancellation()
    }
}

enum NexArmTrackingTargetError: LocalizedError, ActionExecutionFailureProviding {
    case unsupported(String)
    var executionFailureCode: ActionExecutionFailureCode { .invalidArguments }
    var errorDescription: String? {
        switch self {
        case .unsupported(let target): "Tracking target is not supported: " + target
        }
    }
}
