import FunctionContracts

/// One production catalog organized by business domain, independent of invocation protocol.
public enum CapabilityModules {
    /// Module composition only; each module derives members from its own factory registrations.
    public static let declarations: [ActionDeclaration] = {
        let modules: [[ActionDeclaration]] = [
            ShellModule.declarations,
            UIModule.declarations,
            NavigationModule.declarations,
            WindowModule.declarations,
            WindowInteractionModule.declarations,
            AppPageModule.declarations,
            WebModule.declarations,
            ArtifactsModule.declarations,
            IslandModule.declarations,
            ResourcePresentationModule.declarations,
            SpeechModule.declarations,
            CameraModule.declarations, AlbumModule.declarations,
            HistoryModule.declarations,
            ModelResourcesModule.declarations,
            ProviderModule.declarations,
            DeviceModule.declarations,
            NexArmModule.declarations,
        ]
        return modules.flatMap { $0 }
    }()
    public static func builtIn(
        presentation: any UIPresentationCapability & UIUpdateCapability, playback: any SpeechPlaybackCapability,
        pose: any PosePresentationCapability, historyPresentation: any HistoryPresentationCapability,
        camera: any CameraControlCapability, history: any HistoryQueryCapability,
        historyMutations: any HistoryMutationCapability, fullHistory: (any HistoryFullReadCapability)? = nil,
        album: (any PhotoAlbumCapability)? = nil,
        albumWindow: AlbumWindowService? = nil,
        windows: (any WindowControlCapability)? = nil,
        presentationInteraction: PresentationInteraction? = nil,
        web: (any WebCapability)? = nil,
        artifacts: (any ArtifactCapability)? = nil,
        island: (any IslandControlCapability)? = nil,
        modelResources: any ModelResourceCapability,
        resourcePreferences: any ModelResourcePreferencesCapability,
        resourceInventory: any ModelResourceInventoryCapability,
        resourcePresentation: any ResourcePresentationCapability,
        providerDiscovery: any ProviderDiscoveryCapability,
        providerSettings: any ProviderSettingsCapability, device: any DeviceControlCapability,
        feedback: (any UIFeedbackCapability)? = nil,
        listening: (any SpeechListeningCapability)? = nil,
        listeningGesture: (any SpeechListeningGestureCapability)? = nil,
        detection: (any AudioDetectionCapability)? = nil,
        loading: (any LoadingExpressionPresentationCapability)? = nil,
        bluetoothStatus: (any BluetoothStatusPresentationCapability)? = nil,
        gesture: @escaping @Sendable (NexArmActions.GestureRequest, any FunctionInput) async throws -> Void,
        shakeBase: @escaping @Sendable (Int, any FunctionInput) async throws -> Void,
        aim: @escaping @Sendable (Double, Double, any FunctionInput) async throws -> Void
    ) -> [any CapabilityModule] {
        var modules: [any CapabilityModule] = [
            ShellModule(),
            UIModule(
                expression: presentation, pose: pose, updates: presentation, history: historyPresentation,
                feedback: feedback, loading: loading,
                bluetoothStatus: bluetoothStatus),
            ResourcePresentationModule(inventory: resourceInventory, presentation: resourcePresentation),
            SpeechModule(playback: playback, listening: listening, gesture: listeningGesture, detection: detection),
            CameraModule(camera: camera, album: album),
            HistoryModule(history: history, mutations: historyMutations, fullReads: fullHistory),
            ModelResourcesModule(
                resources: modelResources, preferences: resourcePreferences, inventory: resourceInventory),
            ProviderModule(discovery: providerDiscovery, settings: providerSettings), DeviceModule(device: device),
            NavigationModule(presentation: resourcePresentation),
            NexArmModule(perform: gesture, move: shakeBase, aim: aim),
        ]
        if let albumWindow { modules.append(AlbumModule(album: albumWindow)) }
        if let web { modules.append(WebModule(web: web)) }
        if let artifacts { modules.append(ArtifactsModule(artifacts: artifacts)) }
        if let windows { modules.append(WindowModule(windows: windows)) }
        if let presentationInteraction {
            modules.append(WindowInteractionModule(presentation: presentationInteraction))
            modules.append(AppPageModule(presentation: presentationInteraction))
        }
        if let island { modules.append(IslandModule(island: island)) }
        return modules
    }
}
