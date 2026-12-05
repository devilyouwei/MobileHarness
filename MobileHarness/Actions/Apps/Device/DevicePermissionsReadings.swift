import Foundation
import FunctionContracts
import PlatformKit

public final class DevicePermissions: Sendable {
    private let native: any NativeDeviceCapabilities
    public init(native: any NativeDeviceCapabilities) {
        self.native = native
    }

    func current() async throws -> MultimodalContextSnapshot {
        let value = try await native.readPermissions()
        return try ActionStateProjection.snapshot(
            PermissionFacts(
                camera: value.camera, photosAddOnly: value.photosAddOnly, photosReadWrite: value.photosReadWrite,
                microphone: value.microphone, bluetooth: value.bluetooth))
    }
}

@State(fields: .reflected)
struct PermissionFacts: ActionStateReflecting {
    let camera: String
    let photosAddOnly: String
    let photosReadWrite: String
    let microphone: String
    let bluetooth: String
}
