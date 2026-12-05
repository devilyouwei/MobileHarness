import Foundation
import FunctionContracts
import PlatformKit

public final class DeviceNetwork: Sendable {
    private let native: any NativeDeviceCapabilities
    public init(native: any NativeDeviceCapabilities) {
        self.native = native
    }

    func current() async throws -> MultimodalContextSnapshot {
        let value = try await native.readNetworkPath()
        return try ActionStateProjection.snapshot(
            NetworkFacts(
                status: value.status, interfaces: value.interfaces, expensive: value.expensive,
                constrained: value.constrained,
                observedAt: value.observedAt.map { ISO8601DateFormatter().string(from: $0) }))
    }
}

@State(fields: .reflected)
struct NetworkFacts: ActionStateReflecting {
    let status: String
    let interfaces: [String]
    let expensive: Bool?
    let constrained: Bool?
    let observedAt: String?
}
