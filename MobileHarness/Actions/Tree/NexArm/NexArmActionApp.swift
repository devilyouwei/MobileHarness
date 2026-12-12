import Foundation
import FunctionContracts
import PlatformKit

@Node(path: "NexArm", doc: "NexArm")
public final class NexArmActionApp: CapabilityModule, CompiledActionApp {
    static let returningTools: ReturningTools = .only(["control"])

    static func bind(
        arm: NexArmControlService?,
        gesture: @escaping @Sendable (NexArmActions.GestureRequest, any FunctionInput) async throws -> Void,
        device: any DeviceControlCapability,
        shakeBase: @escaping @Sendable (Int, any FunctionInput) async throws -> Void,
        aim: @escaping @Sendable (Double, Double, any FunctionInput) async throws -> Void
    ) -> ActionAppBinding {
        .init(
            NexArmActionApp.self,
            [
                NexArmActionApp(
                    connection: arm.map { ArmConnection(service: $0) },
                    gestures: ArmGestures(perform: gesture),
                    manual: NexArmManual(device: device),
                    motion: NexArmMotion(perform: gesture, move: shakeBase),
                    tracking: NexArmTracking(send: aim), trackingService: arm)
            ])
    }

    private let connectionSource: ArmConnection?
    private let gesturesSource: ArmGestures?
    private let manualSource: NexArmManual?
    private let motionSource: NexArmMotion?
    private let trackingService: NexArmControlService?
    private let trackingSource: NexArmTracking?
    init(
        connection: ArmConnection? = nil,
        gestures: ArmGestures? = nil,
        manual: NexArmManual? = nil,
        motion: NexArmMotion? = nil,
        tracking: NexArmTracking? = nil, trackingService: NexArmControlService? = nil
    ) {
        self.connectionSource = connection
        self.gesturesSource = gestures
        self.manualSource = manual
        self.motionSource = motion
        self.trackingService = trackingService
        self.trackingSource = tracking
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { function in
            switch function.path.function {
            case "nodHead", "shakeHead", "waveWrist", "tiltWrist", "lookAround", "celebrate", "dance":
                return gesturesSource != nil
            case "control": return manualSource != nil
            case "reset", "shakeBase", "moveMotor", "resetMotor": return motionSource != nil
            case "setTracking": return trackingService != nil
            case "aim": return trackingSource != nil
            default: return false
            }
        }
    }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            switch state.declaration.path.function {
            case "connection": return connectionSource != nil
            default: return false
            }
        }
    }

    @State(name: "connection", type: ArmConnectionFacts.stateSchema)
    public func connection() async throws -> MultimodalContextSnapshot {
        guard let source = connectionSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @Action(
        name: "reset",
        parameters: [
            .init("speed", type: .integer, required: false), .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func reset(invocation: any FunctionInput) async throws {
        guard let source = motionSource else { throw ActionExecutionError.invalidInvocation }
        try await source.reset(invocation: invocation)
    }

    @Action(
        name: "shakeBase",
        parameters: [
            .init("cycles", type: .integer, required: true), .init("speed", type: .integer, required: false),
            .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func shakeBase(invocation: any FunctionInput) async throws {
        guard let source = motionSource else { throw ActionExecutionError.invalidInvocation }
        try await source.shakeBase(invocation: invocation)
    }

    @Action(
        name: "moveMotor",
        parameters: [
            .init("motor", type: .integer, required: true), .init("target", type: .integer, required: false),
            .init("deltaDegrees", type: .number, required: false), .init("speed", type: .integer, required: false),
            .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func moveMotor(invocation: any FunctionInput) async throws {
        guard let source = motionSource else { throw ActionExecutionError.invalidInvocation }
        try await source.moveMotor(invocation: invocation)
    }

    @Action(
        name: "resetMotor",
        parameters: [
            .init("motor", type: .integer, required: true), .init("speed", type: .integer, required: false),
            .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func resetMotor(invocation: any FunctionInput) async throws {
        guard let source = motionSource else { throw ActionExecutionError.invalidInvocation }
        try await source.resetMotor(invocation: invocation)
    }

    @Action(
        name: "nodHead",
        parameters: [
            .init("cycles", type: .integer, required: true), .init("speed", type: .integer, required: false),
            .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func nodHead(invocation: any FunctionInput) async throws {
        guard let source = gesturesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.nodHead(invocation: invocation)
    }

    @Action(
        name: "shakeHead",
        parameters: [
            .init("cycles", type: .integer, required: true), .init("speed", type: .integer, required: false),
            .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func shakeHead(invocation: any FunctionInput) async throws {
        guard let source = gesturesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.shakeHead(invocation: invocation)
    }

    @Action(
        name: "waveWrist",
        parameters: [
            .init("count", type: .integer, required: true), .init("speed", type: .integer, required: false),
            .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func waveWrist(invocation: any FunctionInput) async throws {
        guard let source = gesturesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.waveWrist(invocation: invocation)
    }

    @Action(
        name: "tiltWrist",
        parameters: [
            .init("direction", type: .string, required: true), .init("speed", type: .integer, required: false),
            .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func tiltWrist(invocation: any FunctionInput) async throws {
        guard let source = gesturesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.tiltWrist(invocation: invocation)
    }

    @Action(
        name: "lookAround",
        parameters: [
            .init("cycles", type: .integer, required: true), .init("speed", type: .integer, required: false),
            .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func lookAround(invocation: any FunctionInput) async throws {
        guard let source = gesturesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.lookAround(invocation: invocation)
    }

    @Action(
        name: "celebrate",
        parameters: [
            .init("cycles", type: .integer, required: true), .init("speed", type: .integer, required: false),
            .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func celebrate(invocation: any FunctionInput) async throws {
        guard let source = gesturesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.celebrate(invocation: invocation)
    }

    @Action(
        name: "dance",
        parameters: [
            .init("cycles", type: .integer, required: true), .init("speed", type: .integer, required: false),
            .init("acceleration", type: .integer, required: false),
        ], kind: .finite, resolvingResources: NexArmRegistration.resources, dynamicTimeout: NexArmRegistration.budget)
    public func dance(invocation: any FunctionInput) async throws {
        guard let source = gesturesSource else { throw ActionExecutionError.invalidInvocation }
        try await source.dance(invocation: invocation)
    }

    @Action(
        name: "control",
        parameters: [
            .init(
                "operation", type: .string, required: true,
                values: [
                    "refresh", "preset",
                    "motorVelocity", "stopMotorControl",
                ]), .init("id", type: .string, required: false), .init("value", type: .string, required: false),
            .init("action", type: .string, required: false), .init("fence", type: .string, required: false),
        ], timeout: .seconds(60))
    public func control(invocation: any FunctionInput) async throws -> String {
        guard let source = manualSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.control(invocation: invocation)
    }

    @Action(
        name: "setTracking",
        parameters: [
            .init("enabled", type: .boolean, required: true),
            .init("target", type: .string, required: false, values: ["person", "face", "hand"]),
        ])
    public func setTracking(invocation: any FunctionInput) async throws {
        guard let trackingService else { throw ActionExecutionError.invalidInvocation }
        let values = invocation.call.parameters
        try ActionArguments(values).validateAllowedKeys(["enabled", "target"])
        guard let raw = values["enabled"], let enabled = Bool(raw) else { throw NexArmExecutionError.invalidArguments }
        try await trackingService.setTracking(enabled: enabled, target: values["target"] ?? "person")
    }

    @Action(name: "aim")
    public func aim(invocation: any FunctionInput) async throws {
        guard let source = trackingSource else { throw ActionExecutionError.invalidInvocation }
        try await source.aim(invocation: invocation)
    }

}

#if os(iOS)
    import UI

    @MainActor extension NexArmActionApp {
        static func bind(
            bluetooth: BluetoothWorkflow, device: any DeviceControlCapability, activity: any ExecutionFailureReporting
        ) -> ActionAppBinding {
            bluetooth.service.personTrackingFailure = { [activity] failure in
                await activity.recordFailure(
                    title: "Person tracking failed", source: NexArmRegistration.trackingOwner,
                    message: failure.message, failureCode: failure.code,
                    context: .init(
                        workerID: failure.workerID, sessionID: failure.origin?.sessionID,
                        inputID: failure.origin?.inputID, callID: failure.origin?.callID))
            }
            let robot = NexArmBehaviorAdapter(bluetooth: bluetooth, activity: activity)
            return bind(
                arm: bluetooth.service, gesture: { value, input in try await robot.gesture(value, input) },
                device: device, shakeBase: { value, input in try await robot.shakeBase(value, input) },
                aim: { base, pitch, input in try await robot.aim(base, pitch, input) })
        }
    }
#endif
