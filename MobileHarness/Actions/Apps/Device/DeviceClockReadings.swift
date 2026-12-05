import Foundation
import FunctionContracts
import PlatformKit

public final class DeviceClock: Sendable {
    private let native: any NativeDeviceCapabilities
    public init(native: any NativeDeviceCapabilities) {
        self.native = native
    }

    func current() async throws -> MultimodalContextSnapshot {
        let value = try await native.readClock()
        return try ActionStateProjection.snapshot(DeviceNativeProjection.clock(value))
    }
}

@State(fields: .reflected)
struct ClockFacts: ActionStateReflecting {
    let localDateTime: String
    let weekday: String
    let timeZone: String
}
