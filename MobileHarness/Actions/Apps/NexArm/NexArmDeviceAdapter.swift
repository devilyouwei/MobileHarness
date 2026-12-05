import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import StorageCore
import UI

/// Native device adaptation; typed command admission belongs to the canonical Device functions.
@MainActor public final class NexArmDeviceAdapter: DeviceControlCapability {
    public let bluetooth: BluetoothWorkflow
    public private(set) var fence = UUID().uuidString
    public var deliverActionResult: (@Sendable (DeferredActionFailure) async -> Bool)?
    public var activity: (any ExecutionFailureReporting)?
    public init(bluetooth: BluetoothWorkflow) { self.bluetooth = bluetooth }
    public func stopFence() -> String {
        fence = UUID().uuidString
        bluetooth.stopMotorControl()
        return fence
    }
    public func control(_ request: DeviceControlRequest, invocation: any FunctionInput) async throws
        -> DeviceControlOutcome
    {
        try Task.checkCancellation()
        if let expected = request.fence, expected != fence { throw DeviceControlError.stale }
        try bluetooth.validateControlAdmission(request)
        if request.operation == .preset || request.operation == .motorVelocity {
            let origin = NexArmControlOrigin(
                source: invocation.context.source, sessionID: invocation.context.sessionID,
                inputID: invocation.context.inputID, callID: invocation.executionID)
            bluetooth.manualOrigin = origin
            if let owner = ResourceExecutionContext.owner, let deliverActionResult, let activity {
                let executionID = invocation.executionID
                let path = invocation.call.actionPath
                let context = invocation.context
                bluetooth.manualFailureReporter = { failure in
                    await activity.recordFailure(
                        title: "Manual robot arm operation failed", source: origin.source, message: failure.message,
                        failureCode: failure.code,
                        context: .init(
                            workerID: failure.workerID, sessionID: origin.sessionID,
                            inputID: origin.inputID,
                            callID: origin.callID))
                    let result = DeferredActionFailure(
                        executionID: executionID, owner: owner, path: path,
                        context: context, report: failure.report)
                    let delivery = await deliverActionResult(result)
                    if !delivery {
                        await activity.recordFailure(
                            title: "Could not deliver device result", source: origin.source,
                            message: "The execution failure was retained; feedback was rejected",
                            failureCode: "device.feedback", context: nil)
                    }
                }
            }
        }
        switch request.operation {
        case .scan:
            return .discovered(
                try await bluetooth.service.scanDevices(owner: scanOwner(invocation, fence: request.fence)))
        case .stopScan: bluetooth.service.stopScan(owner: scanOwner(invocation, fence: request.fence))
        case .connect, .reconnect:
            guard let id = request.id.flatMap(BusinessRecordID.parse) else { throw DeviceControlError.invalidRequest }
            if request.operation == .reconnect {
                bluetooth.reconnect(id)
            } else {
                bluetooth.connect(id)
            }
        case .disconnect: bluetooth.disconnect()
        case .forget: bluetooth.forget()
        case .refresh:
            guard bluetooth.service.state.phase == .connected else { throw DeviceControlError.unavailable }
            await bluetooth.refreshDevice()
        case .preset:
            guard bluetooth.service.state.canControl, let name = request.action,
                let action = BluetoothArmAction(rawValue: name)
            else { throw DeviceControlError.unavailable }
            bluetooth.tryAction(action)
        case .motorVelocity:
            guard let id = request.id.flatMap(Int.init), let value = request.value,
                value == 0 || bluetooth.service.state.canControl
            else { throw DeviceControlError.unavailable }
            bluetooth.setMotorVelocity(id: id, value: value)
        case .stopMotorControl: bluetooth.stopMotorControl()
        }
        return .accepted
    }
    private func scanOwner(_ invocation: any FunctionInput, fence: String?) -> NexArmScanOwner {
        .init(session: invocation.context.sessionID, source: invocation.context.source, fence: fence)
    }

    public func readStatus() -> BluetoothDeviceStatus {
        let state = bluetooth.service.state
        return .init(
            connection: state.phase.rawValue, recovery: state.recoveryStage.rawValue,
            availability: state.availability.rawValue, scanning: state.scanning,
            issue: state.error ?? state.transportIssue ?? "", nearby: state.nearby)
    }
}
