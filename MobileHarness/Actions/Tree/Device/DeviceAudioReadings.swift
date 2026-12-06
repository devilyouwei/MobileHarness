import Foundation
import FunctionContracts
import PlatformKit

public final class DeviceAudio: Sendable {
    private let native: any NativeDeviceCapabilities
    public init(native: any NativeDeviceCapabilities) {
        self.native = native
    }

    func current() async throws -> MultimodalContextSnapshot {
        let value = try await native.readAudioRoute()
        return try ActionStateProjection.snapshot(
            AudioFacts(
                inputs: value.inputs, outputs: value.outputs, inputMuted: value.inputMuted,
                interrupted: value.interrupted))
    }
}

@State(fields: .reflected)
struct AudioFacts: ActionStateReflecting {
    let inputs: [String]
    let outputs: [String]
    let inputMuted: Bool?
    let interrupted: Bool?
}
