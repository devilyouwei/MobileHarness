import Foundation
import FunctionContracts

public final class NexArmManual: Sendable {
    private let device: any DeviceControlCapability
    public init(device: any DeviceControlCapability) { self.device = device }

    public func control(invocation: any FunctionInput)
        async throws
        -> String
    {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["operation", "id", "value", "action", "fence"])
        guard
            let operation = DeviceControlRequest.Operation(
                rawValue: try args.requiredString("operation", maximumUTF8Bytes: 32)),
            !operation.isConnectionOperation
        else { throw DeviceControlError.invalidRequest }
        let id = operation == .motorVelocity ? invocation.call.parameters["id"] : nil
        let value = operation == .motorVelocity ? invocation.call.parameters["value"].flatMap(Double.init) : nil
        let action = operation == .preset ? invocation.call.parameters["action"] : nil
        switch operation {
        case .motorVelocity:
            guard id.flatMap(Int.init).map({ (1...6).contains($0) }) == true, let value, value.isFinite,
                (-1...1).contains(value)
            else { throw DeviceControlError.invalidRequest }
        case .preset:
            guard let action, NexArmManualAction(rawValue: action) != nil else {
                throw DeviceControlError.invalidRequest
            }
        default: break
        }
        if let fence = invocation.call.parameters["fence"], UUID(uuidString: fence) == nil {
            throw DeviceControlError.invalidRequest
        }
        try Task.checkCancellation()
        _ = try await device.control(
            .init(
                operation: operation, id: id, value: value, action: action, fence: invocation.call.parameters["fence"]),
            invocation: invocation)
        return "{\"status\":\"accepted\",\"operation\":\"\(operation.rawValue)\"}"
    }
}
