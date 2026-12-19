import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import PlatformKit
import StorageCore
import UI

@MainActor final class BluetoothStatusPresenter: BluetoothStatusPresentationCapability {
    private let homeBluetooth: any BluetoothConnectionPresenting
    init(home: any BluetoothConnectionPresenting) { homeBluetooth = home }
    public func presentBluetoothHome(
        _ phase: BluetoothPresentationPhase, revision: UInt64, invocation: any FunctionInput
    ) async throws {
        try invocation.requireActiveCall()
        guard let status = BluetoothConnectionStatus(rawValue: phase.rawValue),
            homeBluetooth.presentBluetoothConnection(status, revision: revision)
        else { throw UIContainerError.stale }
    }
}
