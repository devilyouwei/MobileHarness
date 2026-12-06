import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import PlatformKit
import StorageCore
import UI

@MainActor final class BluetoothStatusPresenter: BluetoothStatusPresentationCapability {
    private let rootSessionID: String
    private let homeBluetooth: any BluetoothConnectionPresenting
    init(rootSessionID: String, home: any BluetoothConnectionPresenting) {
        self.rootSessionID = rootSessionID
        homeBluetooth = home
    }
    private func validateApplicationControl(_ invocation: any FunctionInput) throws {
        try Task.checkCancellation()
        guard invocation.context.sessionID == rootSessionID else { throw ActionHostError.unauthorized }
    }
    public func presentBluetoothHome(
        _ phase: BluetoothPresentationPhase, revision: UInt64, invocation: any FunctionInput
    ) async throws {
        try validateApplicationControl(invocation)
        guard let status = BluetoothConnectionStatus(rawValue: phase.rawValue),
            homeBluetooth.presentBluetoothConnection(status, revision: revision)
        else { throw UIContainerError.stale }
    }
}
