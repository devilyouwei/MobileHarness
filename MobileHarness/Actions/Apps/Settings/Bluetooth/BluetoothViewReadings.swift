import Foundation
import FunctionContracts

final class BluetoothView: Sendable {
    private let device: any DeviceControlCapability
    init(device: any DeviceControlCapability) { self.device = device }

    func current() async throws -> MultimodalContextSnapshot {
        try Task.checkCancellation()
        let status = try await device.readStatus()
        return try ActionStateProjection.snapshot(
            BluetoothViewFacts(
                phase: status.connection, scanning: status.scanning,
                recovery: status.recovery, available: status.availability == "available"))
    }
}

@State(fields: .reflected)
struct BluetoothViewFacts: ActionStateReflecting {
    let phase: String
    let scanning: Bool
    let recovery: String
    let available: Bool
}
