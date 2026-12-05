import AgentCore

/// Code-owned permissions, independent of model-callable JSON catalogs.
enum ApplicationControlFunctions {
    static let windows = ["focus", "minimize", "maximize", "restore", "move", "close"].map {
        InternalTool(path: "UI." + $0, required: $0 == "move" ? ["windowID", "x", "y"] : ["windowID"])
    }
    static let loadingExpression = InternalTool(path: "Expression.setLoading", required: ["enabled", "revision"])
    static let bluetoothHome = InternalTool(
        path: "Settings.Bluetooth.showBluetoothHome", required: ["phase", "revision"])
    // Application interaction.
    static let deviceControl = InternalTool(
        path: "Settings.Bluetooth.control", required: ["operation"], optional: ["id", "fence"])
    static let armControl = InternalTool(
        path: "NexArm.control", required: ["operation"], optional: ["id", "value", "action", "fence"])
    // Model resources.
    static let download = InternalTool(
        path: "Settings.Models.download", required: ["id", "endpoint", "allowsCellular"])
    static let cancellation = InternalTool(path: "Settings.Models.cancel", required: ["id"])
    static let removal = InternalTool(path: "Settings.Models.remove", required: ["id"])

    // Provider configuration.
    static let providerRestoration = InternalTool(
        path: "Settings.Provider.restoreSettings", required: ["requestID"])
    static let providerSaving = InternalTool(path: "Settings.Provider.saveSettings", required: ["requestID"])
    static let providerDiscovery = InternalTool(path: "Settings.Provider.discoverModels", required: ["requestID"])
    // Resource inventory and preferences.
    static let inventory = InternalTool(path: "Settings.Models.snapshotResources")
    static let restoration = InternalTool(path: "Settings.Models.restoreSource")
    static let saving = InternalTool(
        path: "Settings.Models.saveSource", required: ["endpoint", "allowsCellular", "recognition", "synthesis"],
        optional: [
            "decision", "vadOnsetWindows", "vadThreshold", "enhancement", "keywordInterrupt", "speechModels",
            "synthesisVoice", "keywordThreshold",
        ])
    static let speechBinding = InternalTool(
        path: "Settings.Models.configureSpeech", required: ["recognition", "synthesis"],
        optional: ["speechModels", "synthesisVoice"])

}
