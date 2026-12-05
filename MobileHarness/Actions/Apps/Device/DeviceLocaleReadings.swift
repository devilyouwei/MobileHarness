import Foundation
import FunctionContracts
import PlatformKit

public final class DeviceLocale: Sendable {
    private let native: any NativeDeviceCapabilities
    private let applicationLanguage: @Sendable () -> String?
    public init(native: any NativeDeviceCapabilities, applicationLanguage: @escaping @Sendable () -> String? = { nil })
    {
        self.native = native
        self.applicationLanguage = applicationLanguage
    }

    func current() async throws -> MultimodalContextSnapshot {
        let value = try await native.readLocale()
        return try ActionStateProjection.snapshot(
            LocaleFacts(
                identifier: value.identifier, preferredLanguage: value.preferredLanguages.first, region: value.region))
    }

    var selectedLanguage: String? { applicationLanguage() }
}

@State(fields: .reflected)
struct LocaleFacts: ActionStateReflecting {
    let identifier: String
    let preferredLanguage: String?
    let region: String?
}
