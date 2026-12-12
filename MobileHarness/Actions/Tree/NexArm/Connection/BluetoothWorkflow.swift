import ExecutionRuntime
import Foundation
import FunctionContracts
import PlatformKit
import StorageDevices
import UI

#if os(iOS)
    @MainActor public protocol ActionsDeviceAccess: AnyObject {
        var snapshot: BluetoothViewSnapshot { get }
    }
    extension BluetoothWorkflow: ActionsDeviceAccess {}
#endif

/// Device service access and value snapshots for observation by ApplicationControl.
@MainActor public final class BluetoothWorkflow {
    public var state: NexArmConnectionState { service.state }
    public let service: NexArmControlService
    public init(
        link: any NexArmBluetoothLink,
        makeDeviceRepository: @escaping @Sendable () throws -> any DeviceRepository
    ) {
        service = NexArmControlService(
            state: NexArmConnectionState(), link: link, makeDeviceRepository: makeDeviceRepository)
    }
    public var trackingAvailable: Bool { service.trackingAvailable }
    public var lastManualFailure: NexArmControlFailure? { service.lastManualFailure }
    public var manualOrigin: NexArmControlOrigin? {
        get { service.manualOrigin }
        set { service.manualOrigin = newValue }
    }
    public var manualFailureReporter: (@Sendable (NexArmControlFailure) async -> Void)? {
        get { service.manualFailureReporter }
        set { service.manualFailureReporter = newValue }
    }
    func motorResources(controllers: Set<String>) -> [ResourceDefinition] {
        NexArmRegistration.motorPolicies(controllers: controllers).map { policy in
            ResourceDefinition(policy: policy, stop: { await self.stopAgentActions() })
        }
    }
    func bindMotorResources(to engine: ActionExecutionCoordinator) {
        withMotorResources = { motors, operation in
            let requested = Set(motors.map(NexArmRegistration.motorResource))
            try await engine.resources.runInCurrentContext(resources: requested, operation: operation)
        }
    }
    public var withMotorResources:
        (@Sendable (Set<Int>, @escaping @Sendable () async throws -> Void) async throws -> Void)?
    {
        get { service.withMotorResources }
        set { service.withMotorResources = newValue }
    }
    public var snapshot: BluetoothViewSnapshot {
        let source = service.state
        var snapshot = BluetoothViewSnapshot()
        switch source.availability {
        case .unknown: snapshot.availability = .unknown
        case .available: snapshot.availability = .available
        case .poweredOff: snapshot.availability = .poweredOff
        case .denied: snapshot.availability = .denied
        case .unsupported: snapshot.availability = .unsupported
        }
        switch source.phase {
        case .idle: snapshot.phase = .idle
        case .connecting: snapshot.phase = .connecting
        case .connected: snapshot.phase = .connected
        case .disconnecting: snapshot.phase = .disconnecting
        case .failed: snapshot.phase = .failed
        }
        snapshot.scanning = source.scanning
        snapshot.remembered = source.remembered.map { .init(id: $0.id, name: $0.name) }
        snapshot.nearby = source.nearby.map { .init(id: $0.id, name: $0.name) }
        snapshot.selected = source.selected.map { .init(id: $0.id, name: $0.name) }
        switch source.recoveryStage {
        case .idle: snapshot.recoveryStage = .idle
        case .cleaning: snapshot.recoveryStage = .cleaning
        case .waiting: snapshot.recoveryStage = .waiting
        case .connecting: snapshot.recoveryStage = .connecting
        case .waitingForBluetooth: snapshot.recoveryStage = .waitingForBluetooth
        case .suspended: snapshot.recoveryStage = .suspended
        case .failed: snapshot.recoveryStage = .failed
        }
        snapshot.recoveryDeviceID = source.recoveryDeviceID
        snapshot.recoveryAttempt = source.recoveryAttempt
        snapshot.transportIssue = source.transportIssue
        snapshot.error = source.error
        snapshot.notice = source.notice
        snapshot.jogging = source.jogging
        snapshot.joints = source.joints
        snapshot.pose = source.pose
        snapshot.sampledAt = source.sampledAt
        return snapshot
    }
    public func shutdown() async throws {
        try await service.shutdown()
    }
    public func run() async {
        await service.run()
    }
    public func waitUntilIdle() async {
        await service.waitUntilIdle()
    }
    public func setForeground(_ value: Bool) {
        service.setForeground(value)
    }
    public func validateControlAdmission(_ request: DeviceControlRequest) throws {
        try service.validateControlAdmission(request)
    }
    public func connect(_ id: String) {
        service.connect(id)
    }
    public func reconnect(_ id: String) {
        service.reconnect(id)
    }
    public func disconnect() {
        service.disconnect()
    }
    public func forget() {
        service.forget()
    }
    public func refreshDevice() async {
        await service.refreshDevice()
    }
    public func tryAction(_ action: BluetoothArmAction) {
        guard let value = NexArmManualAction(rawValue: action.rawValue) else { return }
        service.tryAction(value)
    }
    public func setMotorVelocity(id: Int, value: Double) {
        service.setMotorVelocity(id: id, value: value)
    }
    public func stopMotorControl() {
        service.stopMotorControl()
    }
    public func stopActions() async {
        await service.stopActions()
    }
    public func stopAgentActions() async {
        await service.stopAgentActions()
    }
    public func shakeBase(cycles: Int, recordReport: @escaping @Sendable (ActionReport) async throws -> Void = { _ in })
        async throws
    {
        try await service.shakeBase(cycles: cycles, recordReport: recordReport)
    }
    public func resetArm(
        speed: Int = NexArmDeviceLimits.defaultSpeed, acceleration: Int = NexArmDeviceLimits.defaultAcceleration,
        recordReport: @escaping @Sendable (ActionReport) async throws -> Void = { _ in }
    ) async throws {
        try await service.resetArm(speed: speed, acceleration: acceleration, recordReport: recordReport)
    }
    public func performGesture(
        _ gesture: NexArmGesture, repetitions: Int, speed: Int = NexArmDeviceLimits.defaultSpeed,
        acceleration: Int = NexArmDeviceLimits.defaultAcceleration,
        recordReport: @escaping @Sendable (ActionReport) async throws -> Void = { _ in }
    ) async throws {
        try await service.performGesture(
            gesture, repetitions: repetitions, speed: speed, acceleration: acceleration, recordReport: recordReport)
    }
    public func moveMotor(
        id: Int, target: Int?, deltaDegrees: Double? = nil, speed: Int, acceleration: Int,
        recordReport: @escaping @Sendable (ActionReport) async throws -> Void = { _ in }
    ) async throws {
        try await service.moveMotor(
            id: id, target: target, deltaDegrees: deltaDegrees, speed: speed, acceleration: acceleration,
            recordReport: recordReport)
    }
    public func aim(
        base: Double, pitch: Double, origin: NexArmControlOrigin? = nil,
        failed: @escaping @Sendable (NexArmControlFailure) async -> Void = { _ in }
    ) async throws {
        try await service.aim(base: base, pitch: pitch, origin: origin, failed: failed)
    }
}
