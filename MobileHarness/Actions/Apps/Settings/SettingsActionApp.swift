import FunctionContracts

@Node(path: "Settings", doc: "Settings")
public final class SettingsActionApp: CapabilityModule, CompiledActionApp {

    static func modules(using host: ActionAppHost) -> [any CapabilityModule] {
        return [
            SettingsActionApp(
                view: host.ui.map { SettingsView(ui: $0) },
                speechCheck: host.ui.map { SettingsSpeechCheck(ui: $0) },
                children: [
                    SettingsBluetooth(
                        connection: BluetoothConnection(device: host.device),
                        indicator: BluetoothIndicator(presentation: host.bluetoothStatus),
                        view: BluetoothView(device: host.device)),
                    SettingsModels(
                        resources: ResourceModels(
                            resources: host.modelResources, preferences: host.resourcePreferences,
                            inventory: host.resourceInventory),
                        view: host.ui.map { SettingsResourcesView(ui: $0) }),
                    SettingsProvider(
                        provider: ProviderConfiguration(
                            provider: host.providerDiscovery, settings: host.providerSettings)),
                ])
        ]
    }

    private let viewSource: SettingsView?
    private let speechCheckSource: SettingsSpeechCheck?
    private let children: [any CapabilityModule]

    init(view: SettingsView? = nil, speechCheck: SettingsSpeechCheck? = nil, children: [any CapabilityModule] = []) {
        self.viewSource = view
        self.speechCheckSource = speechCheck
        self.children = children
    }

    public static var childDefinitions: [ActionNodeDefinition] {
        [SettingsBluetooth.nodeDefinition, SettingsModels.nodeDefinition, SettingsProvider.nodeDefinition]
    }
    public var definitions: [ActionFunction] { children.flatMap(\.definitions) }
    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            switch state.declaration.path {
            case Self.settingsState.declaration.path: return viewSource != nil
            case Self.speechCheckState.declaration.path: return speechCheckSource != nil
            default: return false
            }
        } + children.flatMap(\.appStates)
    }

    @State(name: "settings", type: SettingsViewFacts.stateSchema)
    public func settings() async throws -> MultimodalContextSnapshot {
        guard let source = viewSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @State(name: "speechCheck", type: SettingsSpeechCheckFacts.stateSchema)
    public func speechCheck() async throws -> MultimodalContextSnapshot {
        guard let source = speechCheckSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }
}
