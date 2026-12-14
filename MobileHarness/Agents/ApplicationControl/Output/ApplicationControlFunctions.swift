import Actions
import AgentCore

/// Code-owned permissions, independent of model-callable JSON catalogs.
enum ApplicationControlFunctions {
    static let windows = [
        InternalTool(Nodes.UI.Members.window),
        InternalTool(Nodes.UI.Members.move),
    ]
    static let loadingExpression = InternalTool(Nodes.Expression.Members.setLoading)
    static let bluetoothHome = InternalTool(Nodes.Settings.Bluetooth.Members.showBluetoothHome)
    // Application interaction.
    static let deviceControl = InternalTool(Nodes.Settings.Bluetooth.Members.control)
    static let armControl = InternalTool(Nodes.NexArm.Members.control)
    // Model resources.
    static let download = InternalTool(Nodes.Settings.Models.Members.download)
    static let cancellation = InternalTool(Nodes.Settings.Models.Members.cancel)
    static let removal = InternalTool(Nodes.Settings.Models.Members.remove)

    // Provider configuration.
    static let providerRestoration = InternalTool(Nodes.Settings.Provider.Members.restoreSettings)
    static let providerSaving = InternalTool(Nodes.Settings.Provider.Members.saveSettings)
    static let providerDiscovery = InternalTool(Nodes.Settings.Provider.Members.discoverModels)
    // Resource inventory and preferences.
    static let inventory = InternalTool(Nodes.Settings.Models.Members.snapshotResources)
    static let restoration = InternalTool(Nodes.Settings.Models.Members.restoreSource)
    static let saving = InternalTool(Nodes.Settings.Models.Members.saveSource)
    static let speechBinding = InternalTool(Nodes.Settings.Models.Members.configureSpeech)

}
