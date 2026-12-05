import Foundation
import FunctionContracts
import PlatformKit

public final class DevicePower: Sendable {
    private let native: any NativeDeviceCapabilities
    public init(native: any NativeDeviceCapabilities) {
        self.native = native
    }

    func battery() async throws -> MultimodalContextSnapshot {
        let value = try await native.readBattery()
        return try ActionStateProjection.snapshot(
            BatteryFacts(batteryLevel: value.level, batteryState: value.condition, lowPowerMode: value.lowPowerMode))
    }

    func thermal() async throws -> MultimodalContextSnapshot {
        let value = try await native.readThermalPressure()
        return try ActionStateProjection.snapshot(ThermalFacts(state: value))
    }
}

@State(
    fields: .reflected,
    limits: [
        "batteryLevel": .init(minimum: 0, maximum: 1),
        "batteryState": .init(values: ["unknown", "unplugged", "charging", "full"]),
    ])
struct BatteryFacts: ActionStateReflecting {
    let batteryLevel: Double?
    let batteryState: String
    let lowPowerMode: Bool
}

@State(fields: .reflected, limits: ["state": .init(values: ["unknown", "nominal", "fair", "serious", "critical"])])
struct ThermalFacts: ActionStateReflecting {
    let state: String
}
