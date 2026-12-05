import FunctionContracts
import PlatformKit

/// NexArm.Gesture instance Action ownership and injected business effects.
public final class ArmGestures: Sendable {
    private let perform: @Sendable (NexArmActions.GestureRequest, any FunctionInput) async throws -> Void
    public init(perform: @escaping @Sendable (NexArmActions.GestureRequest, any FunctionInput) async throws -> Void) {
        self.perform = perform
    }

    public func nodHead(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let cycles: Int
        do {
            let arguments = ActionArguments(invocation.call.parameters)
            try arguments.validateAllowedKeys(["cycles", "speed", "acceleration"])
            cycles = try arguments.requiredInt("cycles", range: 1...3)
        } catch { throw NexArmActions.NodHeadError.invalidRepetitions }
        try await perform(
            NexArmActions.GestureRequest(
                gesture: .nod, repetitions: cycles,
                speed: try NexArmActions.motionValue(
                    "speed", invocation, default: NexArmDeviceLimits.defaultSpeed, range: NexArmDeviceLimits.speed),
                acceleration: try NexArmActions.motionValue(
                    "acceleration", invocation, default: NexArmDeviceLimits.defaultAcceleration,
                    range: NexArmDeviceLimits.acceleration)), invocation)
        try Task.checkCancellation()
    }

    public func shakeHead(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let cycles: Int
        do {
            let arguments = ActionArguments(invocation.call.parameters)
            try arguments.validateAllowedKeys(["cycles", "speed", "acceleration"])
            cycles = try arguments.requiredInt("cycles", range: 1...3)
        } catch { throw NexArmActions.ShakeHeadError.invalidRepetitions }
        try await perform(
            NexArmActions.GestureRequest(
                gesture: .shakeHead, repetitions: cycles,
                speed: try NexArmActions.motionValue(
                    "speed", invocation, default: NexArmDeviceLimits.defaultSpeed, range: NexArmDeviceLimits.speed),
                acceleration: try NexArmActions.motionValue(
                    "acceleration", invocation, default: NexArmDeviceLimits.defaultAcceleration,
                    range: NexArmDeviceLimits.acceleration)), invocation)
        try Task.checkCancellation()
    }

    public func waveWrist(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let count: Int
        do {
            let arguments = ActionArguments(invocation.call.parameters)
            try arguments.validateAllowedKeys(["count", "speed", "acceleration"])
            count = try arguments.requiredInt("count", range: 1...3)
        } catch { throw NexArmActions.WaveWristError.invalidRepetitions }
        try await perform(
            NexArmActions.GestureRequest(
                gesture: .wave, repetitions: count,
                speed: try NexArmActions.motionValue(
                    "speed", invocation, default: NexArmDeviceLimits.defaultSpeed, range: NexArmDeviceLimits.speed),
                acceleration: try NexArmActions.motionValue(
                    "acceleration", invocation, default: NexArmDeviceLimits.defaultAcceleration,
                    range: NexArmDeviceLimits.acceleration)), invocation)
        try Task.checkCancellation()
    }

    public func tiltWrist(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let direction: NexArmActions.TiltDirection
        do {
            let arguments = ActionArguments(invocation.call.parameters)
            try arguments.validateAllowedKeys(["direction", "speed", "acceleration"])
            direction = try arguments.requiredEnum("direction", as: NexArmActions.TiltDirection.self)
        } catch { throw NexArmActions.TiltWristError.invalidDirection }
        try await perform(
            NexArmActions.GestureRequest(
                gesture: direction == .left ? .tiltLeft : .tiltRight, repetitions: 1,
                speed: try NexArmActions.motionValue(
                    "speed", invocation, default: NexArmDeviceLimits.defaultSpeed, range: NexArmDeviceLimits.speed),
                acceleration: try NexArmActions.motionValue(
                    "acceleration", invocation, default: NexArmDeviceLimits.defaultAcceleration,
                    range: NexArmDeviceLimits.acceleration)), invocation)
        try Task.checkCancellation()
    }

    public func lookAround(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let count: Int
        do {
            let arguments = ActionArguments(invocation.call.parameters)
            try arguments.validateAllowedKeys(["cycles", "speed", "acceleration"])
            count = try arguments.requiredInt("cycles", range: 1...3)
        } catch { throw NexArmActions.LookAroundError.invalidRepetitions }
        try await perform(
            NexArmActions.GestureRequest(
                gesture: .lookAround, repetitions: count,
                speed: try NexArmActions.motionValue(
                    "speed", invocation, default: NexArmDeviceLimits.defaultSpeed, range: NexArmDeviceLimits.speed),
                acceleration: try NexArmActions.motionValue(
                    "acceleration", invocation, default: NexArmDeviceLimits.defaultAcceleration,
                    range: NexArmDeviceLimits.acceleration)), invocation)
        try Task.checkCancellation()
    }

    public func celebrate(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let count: Int
        do {
            let arguments = ActionArguments(invocation.call.parameters)
            try arguments.validateAllowedKeys(["cycles", "speed", "acceleration"])
            count = try arguments.requiredInt("cycles", range: 1...3)
        } catch { throw NexArmActions.CelebrateError.invalidRepetitions }
        try await perform(
            NexArmActions.GestureRequest(
                gesture: .celebrate, repetitions: count,
                speed: try NexArmActions.motionValue(
                    "speed", invocation, default: NexArmDeviceLimits.defaultSpeed, range: NexArmDeviceLimits.speed),
                acceleration: try NexArmActions.motionValue(
                    "acceleration", invocation, default: NexArmDeviceLimits.defaultAcceleration,
                    range: NexArmDeviceLimits.acceleration)), invocation)
        try Task.checkCancellation()
    }

    public func dance(invocation: any FunctionInput) async throws {
        try Task.checkCancellation()
        let count: Int
        do {
            let arguments = ActionArguments(invocation.call.parameters)
            try arguments.validateAllowedKeys(["cycles", "speed", "acceleration"])
            count = try arguments.requiredInt("cycles", range: 1...3)
        } catch { throw NexArmActions.DanceError.invalidRepetitions }
        try await perform(
            NexArmActions.GestureRequest(
                gesture: .dance, repetitions: count,
                speed: try NexArmActions.motionValue(
                    "speed", invocation, default: NexArmDeviceLimits.defaultSpeed, range: NexArmDeviceLimits.speed),
                acceleration: try NexArmActions.motionValue(
                    "acceleration", invocation, default: NexArmDeviceLimits.defaultAcceleration,
                    range: NexArmDeviceLimits.acceleration)), invocation)
        try Task.checkCancellation()
    }
}
