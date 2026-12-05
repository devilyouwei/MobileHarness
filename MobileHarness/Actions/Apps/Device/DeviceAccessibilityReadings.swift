import Foundation
import FunctionContracts
import PlatformKit

public final class DeviceAccessibility: Sendable {
    private let native: any NativeDeviceCapabilities
    public init(native: any NativeDeviceCapabilities) {
        self.native = native
    }

    func current() async throws -> MultimodalContextSnapshot {
        let value = try await native.readAccessibility()
        return try ActionStateProjection.snapshot(
            AccessibilityFacts(
                voiceOver: value.voiceOver, reduceMotion: value.reduceMotion, closedCaptions: value.closedCaptions,
                monoAudio: value.monoAudio))
    }
}

@State(fields: .reflected)
struct AccessibilityFacts: ActionStateReflecting {
    let voiceOver: Bool?
    let reduceMotion: Bool?
    let closedCaptions: Bool?
    let monoAudio: Bool?
}
