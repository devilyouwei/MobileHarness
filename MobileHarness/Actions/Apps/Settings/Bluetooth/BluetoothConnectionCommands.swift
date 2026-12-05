import Foundation
import FunctionContracts
import StorageCore

public final class BluetoothConnection: Sendable {
    private let device: any DeviceControlCapability

    public init(device: any DeviceControlCapability) { self.device = device }

    public func control(invocation: any FunctionInput) async throws
        -> String
    {
        let arguments = ActionArguments(invocation.call.parameters)
        guard
            let op = DeviceControlRequest.Operation(
                rawValue: try arguments.requiredString("operation", maximumUTF8Bytes: 32)),
            op.isConnectionOperation
        else { throw DeviceControlError.invalidRequest }
        let id = op == .connect || op == .reconnect ? invocation.call.parameters["id"] : nil
        if op == .connect || op == .reconnect, id.flatMap(BusinessRecordID.parse) == nil {
            throw DeviceControlError.invalidRequest
        }
        let fence = invocation.call.parameters["fence"]
        if let fence, UUID(uuidString: fence) == nil { throw DeviceControlError.invalidRequest }
        try Task.checkCancellation()
        let outcome = try await device.control(.init(operation: op, id: id, fence: fence), invocation: invocation)
        switch outcome {
        case .discovered(let nearby): return try encode(ScanResult(nearby: nearby))
        case .accepted: return "{\"status\":\"accepted\",\"operation\":\"\(op.rawValue)\"}"
        }
    }

    public func readStatus(invocation: any FunctionInput) async throws
        -> String
    {
        let result = try await device.readStatus()
        return try encode(result)
    }

    private struct ScanResult: Encodable {
        let operation = "scan"
        let status = "completed"
        let nearby: [NexArmDeviceReference]
    }

    private func encode(_ value: some Encodable) throws -> String {
        let data = try JSONEncoder().encode(value)
        guard data.count <= 16_384 else { throw DeviceControlError.invalidRequest }
        return String(decoding: data, as: UTF8.self)
    }
}
