import FunctionContracts
import PlatformKit

/// NexArm.Motion instance Action ownership and injected business effects.
public final class NexArmMotion: Sendable {
    private let perform: @Sendable (NexArmActions.GestureRequest, any FunctionInput) async throws -> Void
    private let move: @Sendable (Int, any FunctionInput) async throws -> Void
    public init(
        perform: @escaping @Sendable (NexArmActions.GestureRequest, any FunctionInput) async throws -> Void,
        move: @escaping @Sendable (Int, any FunctionInput) async throws -> Void
    ) {
        self.perform = perform
        self.move = move
    }

    public func reset(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        try ActionArguments(invocation.call.parameters).validateAllowedKeys(["speed", "acceleration"])
        try await perform(
            NexArmActions.GestureRequest(
                gesture: .reset, repetitions: 1,
                speed: try NexArmActions.motionValue(
                    "speed", invocation, default: NexArmDeviceLimits.defaultSpeed, range: NexArmDeviceLimits.speed),
                acceleration: try NexArmActions.motionValue(
                    "acceleration", invocation, default: NexArmDeviceLimits.defaultAcceleration,
                    range: NexArmDeviceLimits.acceleration)), invocation)
        try Task.checkCancellation()
    }

    public func shakeBase(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let cycles: Int
        do {
            let args = ActionArguments(invocation.call.parameters)
            try args.validateAllowedKeys(["cycles", "speed", "acceleration"])
            cycles = try args.requiredInt("cycles", range: 1...3)
        } catch { throw NexArmActions.ShakeError.invalidCycles }
        try await move(cycles, invocation)
        try Task.checkCancellation()
    }

    public func moveMotor(invocation: any FunctionInput) async throws {
        try await motor(invocation: invocation, reset: false, using: perform)
    }

    public func resetMotor(invocation: any FunctionInput) async throws {
        try await motor(invocation: invocation, reset: true, using: perform)
    }

    private func motor(
        invocation: any FunctionInput, reset: Bool,
        using perform: @escaping @Sendable (NexArmActions.GestureRequest, any FunctionInput) async throws -> Void
    ) async throws {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(
            reset ? ["motor", "speed", "acceleration"] : ["motor", "target", "deltaDegrees", "speed", "acceleration"])
        let motor = try args.requiredInt("motor", range: NexArmDeviceLimits.motorIDs)
        let hasTarget = invocation.call.parameters["target"] != nil
        let hasDelta = invocation.call.parameters["deltaDegrees"] != nil
        guard reset || hasTarget != hasDelta else { throw NexArmExecutionError.invalidArguments }
        let target =
            hasTarget ? try args.requiredInt("target", range: NexArmMotorCommands.positionLimits[motor - 1]) : nil
        let delta =
            hasDelta ? try args.requiredFiniteDouble("deltaDegrees", range: NexArmDeviceLimits.relativeDegrees) : nil
        let speed = try NexArmActions.motionValue(
            "speed", invocation, default: NexArmDeviceLimits.defaultSpeed, range: NexArmDeviceLimits.speed)
        let acceleration = try NexArmActions.motionValue(
            "acceleration", invocation, default: NexArmDeviceLimits.defaultAcceleration,
            range: NexArmDeviceLimits.acceleration)
        try await perform(
            .init(
                gesture: reset ? .resetMotor : .moveMotor, repetitions: 1, motor: motor,
                target: target, deltaDegrees: delta, speed: speed, acceleration: acceleration), invocation)
    }
}
