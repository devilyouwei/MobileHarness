import Foundation

public struct NexArmDeviceReference: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}
public enum NexArmManualAction: String, Sendable {
    case shakeBase, nod, shakeHead, wave, tiltLeft, tiltRight, lookAround, celebrate, dance, reset
}
public enum NexArmAvailability: String, Sendable { case unknown, available, poweredOff, denied, unsupported }
public enum NexArmConnectionPhase: String, CaseIterable, Sendable {
    case idle, connecting, connected, disconnecting, failed
}
public enum NexArmRecoveryStage: String, CaseIterable, Sendable {
    case idle, cleaning, waiting, connecting, waitingForBluetooth, suspended, failed
    public var busy: Bool {
        switch self {
        case .cleaning, .waiting, .connecting: true
        default: false
        }
    }
}
public struct NexArmConnectionFacts: Sendable, Equatable {
    public let availability: NexArmAvailability
    public let phase: NexArmConnectionPhase
    public let recovery: NexArmRecoveryStage
    public init(availability: NexArmAvailability, phase: NexArmConnectionPhase, recovery: NexArmRecoveryStage) {
        self.availability = availability
        self.phase = phase
        self.recovery = recovery
    }
}

public struct DeviceControlRequest: Sendable {
    public enum Operation: String, Sendable {
        case scan, stopScan, connect, reconnect, disconnect, forget, refresh, preset, motorVelocity, stopMotorControl

        public var isConnectionOperation: Bool {
            switch self {
            case .scan, .stopScan, .connect, .reconnect, .disconnect, .forget: true
            case .refresh, .preset, .motorVelocity, .stopMotorControl: false
            }
        }
    }
    public let operation: Operation
    public let id: String?
    public let value: Double?
    public let action: String?
    public let fence: String?
    public init(
        operation: Operation, id: String? = nil, value: Double? = nil, action: String? = nil, fence: String? = nil
    ) {
        self.operation = operation
        self.id = id
        self.value = value
        self.action = action
        self.fence = fence
    }
}
public struct BluetoothDeviceStatus: Codable, Sendable {
    public let connection: String
    public let recovery: String
    public let availability: String
    public let scanning: Bool
    public let issue: String
    public let nearby: [NexArmDeviceReference]

    public init(
        connection: String, recovery: String, availability: String, scanning: Bool,
        issue: String, nearby: [NexArmDeviceReference]
    ) {
        self.connection = connection
        self.recovery = recovery
        self.availability = availability
        self.scanning = scanning
        self.issue = issue
        self.nearby = nearby
    }
}

public enum DeviceControlOutcome: Sendable {
    case accepted
    case discovered([NexArmDeviceReference])
}

public protocol DeviceControlCapability: Sendable {
    func control(_ request: DeviceControlRequest, invocation: any FunctionInput) async throws -> DeviceControlOutcome
    func readStatus() async throws -> BluetoothDeviceStatus
}
public enum DeviceControlError: String, Error, Sendable, ActionExecutionFailureProviding {
    case invalidRequest = "device.request"
    case unavailable = "device.unavailable"
    case stale = "device.stale"
    public var executionFailureCode: ActionExecutionFailureCode { .init(rawValue: rawValue) }
}
