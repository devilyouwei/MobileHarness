import Foundation
import FunctionContracts
import PlatformKit

@Node(path: "Device", doc: "Device")
public final class DeviceActionApp: CapabilityModule, CompiledActionApp {
    static func bind(
        nativeDevice: (any NativeDeviceCapabilities)?,
        applicationLanguage: @escaping @Sendable () -> String?
    ) -> ActionAppBinding {
        .init(
            DeviceActionApp.self,
            [
                DeviceActionApp(
                    accessibility: nativeDevice.map { DeviceAccessibility(native: $0) },
                    audio: nativeDevice.map { DeviceAudio(native: $0) },
                    clock: nativeDevice.map { DeviceClock(native: $0) },
                    locale: nativeDevice.map {
                        DeviceLocale(native: $0, applicationLanguage: applicationLanguage)
                    },
                    network: nativeDevice.map { DeviceNetwork(native: $0) },
                    permissions: nativeDevice.map { DevicePermissions(native: $0) },
                    power: nativeDevice.map { DevicePower(native: $0) })
            ])
    }

    private let accessibilitySource: DeviceAccessibility?
    private let audioSource: DeviceAudio?
    private let clockSource: DeviceClock?
    private let localeSource: DeviceLocale?
    private let networkSource: DeviceNetwork?
    private let permissionsSource: DevicePermissions?
    private let powerSource: DevicePower?
    init(
        accessibility: DeviceAccessibility? = nil,
        audio: DeviceAudio? = nil,
        clock: DeviceClock? = nil,
        locale: DeviceLocale? = nil,
        network: DeviceNetwork? = nil,
        permissions: DevicePermissions? = nil,
        power: DevicePower? = nil
    ) {
        self.accessibilitySource = accessibility
        self.audioSource = audio
        self.clockSource = clock
        self.localeSource = locale
        self.networkSource = network
        self.permissionsSource = permissions
        self.powerSource = power
    }

    public var definitions: [ActionFunction] { nodeFunctions }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            switch state.declaration.path.function {
            case "accessibility": return accessibilitySource != nil
            case "audio": return audioSource != nil
            case "clock": return clockSource != nil
            case "locale", "applicationLanguage": return localeSource != nil
            case "network": return networkSource != nil
            case "permissions": return permissionsSource != nil
            case "battery", "thermal": return powerSource != nil
            default: return false
            }
        }
    }

    @State(name: "battery", type: BatteryFacts.stateSchema)
    public func battery() async throws -> MultimodalContextSnapshot {
        guard let source = powerSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.battery()
    }

    @State(name: "thermal", type: ThermalFacts.stateSchema)
    public func thermal() async throws -> MultimodalContextSnapshot {
        guard let source = powerSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.thermal()
    }

    @State(name: "locale", type: LocaleFacts.stateSchema)
    public func locale() async throws -> MultimodalContextSnapshot {
        guard let source = localeSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "applicationLanguage", type: Optional<String>.stateSchema)
    public func applicationLanguage() async throws -> MultimodalContextSnapshot {
        guard let source = localeSource else { throw ActionExecutionError.invalidInvocation }
        return try await ActionStateProjection.snapshot(source.selectedLanguage)
    }

    @State(name: "network", type: NetworkFacts.stateSchema)
    public func network() async throws -> MultimodalContextSnapshot {
        guard let source = networkSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "permissions", type: PermissionFacts.stateSchema)
    public func permissions() async throws -> MultimodalContextSnapshot {
        guard let source = permissionsSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "audio", type: AudioFacts.stateSchema)
    public func audio() async throws -> MultimodalContextSnapshot {
        guard let source = audioSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "accessibility", type: AccessibilityFacts.stateSchema)
    public func accessibility() async throws -> MultimodalContextSnapshot {
        guard let source = accessibilitySource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "clock", type: ClockFacts.stateSchema)
    public func clock() async throws -> MultimodalContextSnapshot {
        guard let source = clockSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

}
