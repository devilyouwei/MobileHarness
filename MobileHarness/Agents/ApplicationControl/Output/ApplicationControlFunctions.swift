import Actions
import AgentCore

/// Code-owned permissions, independent of model-callable JSON catalogs.
enum ApplicationControlFunctions {
    static let windows = [
        InternalTool(System.UI.Members.window),
        InternalTool(System.UI.Members.move),
    ]
    static let bluetoothHome = InternalTool(System.Settings.Bluetooth.Members.showBluetoothHome)
    // Application interaction.
    static let deviceControl = InternalTool(System.Settings.Bluetooth.Members.control)
    static let armControl = InternalTool(NexArm.Members.control)
    // Model resources.
    static let download = InternalTool(System.Settings.Models.Members.download)
    static let cancellation = InternalTool(System.Settings.Models.Members.cancel)
    static let removal = InternalTool(System.Settings.Models.Members.remove)

    // Provider configuration.
    static let providerRestoration = InternalTool(System.Settings.Provider.Members.restoreSettings)
    static let providerSaving = InternalTool(System.Settings.Provider.Members.saveSettings)
    static let providerDiscovery = InternalTool(System.Settings.Provider.Members.discoverModels)
    // Resource inventory and preferences.
    static let inventory = InternalTool(System.Settings.Models.Members.snapshotResources)
    static let restoration = InternalTool(System.Settings.Models.Members.restoreSource)
    static let saving = InternalTool(System.Settings.Models.Members.saveSource)
    static let speechBinding = InternalTool(System.Settings.Models.Members.configureSpeech)

}
