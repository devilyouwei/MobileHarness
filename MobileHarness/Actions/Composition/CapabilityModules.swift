import FunctionContracts
import PlatformKit
import UI

/// A source-built app publishes metadata without constructing its runtime services.
protocol CompiledActionApp: Sendable {
    static var id: String { get }
    static var summary: String { get }
    static func modules(using host: ActionAppHost) -> [any CapabilityModule]
    static var requiredModules: Set<String> { get }
    static var nodeDefinition: ActionNodeDefinition { get }
    static var childDefinitions: [ActionNodeDefinition] { get }
}

/// The execution root supplies the same service instances to each app's module factories.
struct ActionAppHost {
    let presentation: any ExpressionPresentationCapability & AvatarPresentationCapability
    let cameraActivity: CameraActivityState?
    let cameraExecution: (@MainActor @Sendable () -> CameraExecutionFacts)?
    let vision: VisionContainer?
    let arm: NexArmControlService?
    let ui: UIContainer?
    let diagnostics: DiagnosticsSources?
    let nativeDevice: (any NativeDeviceCapabilities)?
    let applicationLanguage: @Sendable () -> String?
    let modelResources: any ModelResourceCapability
    let resourcePreferences: any ModelResourcePreferencesCapability
    let resourceInventory: any ModelResourceInventoryCapability
    let providerDiscovery: any ProviderDiscoveryCapability
    let providerSettings: any ProviderSettingsCapability
    let playback: any SpeechPlaybackCapability
    let pose: any PosePresentationCapability
    let camera: any CameraControlCapability
    let history: any HistoryQueryCapability
    let historyMutations: any HistoryMutationCapability
    let fullHistory: (any HistoryFullReadCapability)?
    let album: (any PhotoAlbumCapability)?
    let albumWindow: AlbumWindowService?
    let windows: (any WindowControlCapability)?
    let presentationInteraction: PresentationInteraction?
    let web: (any WebCapability)?
    let workspaceRenderer: (any WorkspaceRendering)?
    let artifacts: (any ArtifactCapability)?
    let vim: VimService?
    let foregroundTasks: (any ForegroundTaskAccess)?
    let speaking: (any SpeakingPolicyAccess)?
    let island: (any IslandControlCapability)?
    let device: any DeviceControlCapability
    let feedback: (any UIFeedbackCapability)?
    let listening: (any SpeechListeningCapability)?
    let listeningGesture: (any SpeechListeningGestureCapability)?
    let detection: (any AudioDetectionCapability)?
    let loading: (any LoadingExpressionPresentationCapability)?
    let bluetoothStatus: (any BluetoothStatusPresentationCapability)?
    let gesture: @Sendable (NexArmActions.GestureRequest, any FunctionInput) async throws -> Void
    let shakeBase: @Sendable (Int, any FunctionInput) async throws -> Void
    let aim: @Sendable (Double, Double, any FunctionInput) async throws -> Void
}

/// Public catalog information for discovery and scoped instruction lookup.
public struct ActionAppDescription: Sendable {
    public let id: String
    public let summary: String
    public let actions: [ActionDeclaration]
}

public enum CapabilityModules {
    public static let apps = CompiledAppIndex.apps.map {
        ActionAppDescription(id: $0.id, summary: $0.summary, actions: $0.actions)
    }
    public static let declarations = SystemActionApp.commands + apps.flatMap(\.actions)

    /// Exact app or module workflow, falling back to the default language.
    public static func instructions(for path: String, language: String = "en") -> String? {
        let variants = CompiledAppIndex.instructions[path]
        return variants?[language] ?? variants?["en"]
    }

    public static func builtIn(
        foregroundTasks: (any ForegroundTaskAccess)? = nil, speaking: (any SpeakingPolicyAccess)? = nil,
        ui: UIContainer? = nil, diagnostics: DiagnosticsSources? = nil,
        vision: VisionContainer? = nil, arm: NexArmControlService? = nil,
        cameraActivity: CameraActivityState? = nil,
        cameraExecution: (@MainActor @Sendable () -> CameraExecutionFacts)? = nil,
        nativeDevice: (any NativeDeviceCapabilities)? = nil,
        applicationLanguage: @escaping @Sendable () -> String? = { nil },
        presentation: any ExpressionPresentationCapability & AvatarPresentationCapability,
        playback: any SpeechPlaybackCapability,
        pose: any PosePresentationCapability,
        camera: any CameraControlCapability, history: any HistoryQueryCapability,
        historyMutations: any HistoryMutationCapability, fullHistory: (any HistoryFullReadCapability)? = nil,
        album: (any PhotoAlbumCapability)? = nil,
        albumWindow: AlbumWindowService? = nil,
        windows: (any WindowControlCapability)? = nil,
        presentationInteraction: PresentationInteraction? = nil,
        web: (any WebCapability)? = nil,
        workspaceRenderer: (any WorkspaceRendering)? = nil,
        artifacts: (any ArtifactCapability)? = nil,
        vim: VimService? = nil,
        island: (any IslandControlCapability)? = nil,
        modelResources: any ModelResourceCapability,
        resourcePreferences: any ModelResourcePreferencesCapability,
        resourceInventory: any ModelResourceInventoryCapability,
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
        let host = ActionAppHost(
            presentation: presentation,
            cameraActivity: cameraActivity, cameraExecution: cameraExecution, vision: vision, arm: arm, ui: ui,
            diagnostics: diagnostics,
            nativeDevice: nativeDevice, applicationLanguage: applicationLanguage,
            modelResources: modelResources, resourcePreferences: resourcePreferences,
            resourceInventory: resourceInventory,
            providerDiscovery: providerDiscovery, providerSettings: providerSettings,
            playback: playback,
            pose: pose,
            camera: camera,
            history: history,
            historyMutations: historyMutations,
            fullHistory: fullHistory,
            album: album,
            albumWindow: albumWindow,
            windows: windows,
            presentationInteraction: presentationInteraction,
            web: web,
            workspaceRenderer: workspaceRenderer,
            artifacts: artifacts,
            vim: vim,
            foregroundTasks: foregroundTasks, speaking: speaking, island: island,
            device: device,
            feedback: feedback,
            listening: listening,
            listeningGesture: listeningGesture,
            detection: detection,
            loading: loading,
            bluetoothStatus: bluetoothStatus,
            gesture: gesture,
            shakeBase: shakeBase,
            aim: aim)
        return CompiledAppIndex.apps.flatMap { $0.modules(using: host) }
    }
}

extension CompiledActionApp {
    static var id: String { nodeDefinition.path }
    static var summary: String { nodeDefinition.summaries["en"] ?? id }
    static var actions: [ActionDeclaration] { ([nodeDefinition] + childDefinitions).flatMap { $0.declarations() } }
    static var requiredModules: Set<String> { [] }
}

extension CapabilityModules {
    /// Reflect only public declarations that have a handler in this host.
    public static func tree(for assembly: BehaviorAssembly, requiredApps: Set<String> = []) throws
        -> ActionCapabilityNode
    {
        var identities: Set<String> = [SystemActionApp.id]
        let statesByApp = Dictionary(grouping: assembly.appStates, by: { $0.declaration.path.domain })
        var installedDeclarations: [ActionDeclaration] = []
        let children = try CompiledAppIndex.apps.compactMap { app -> ActionCapabilityNode? in
            guard ActionIdentifier.validName(app.id, allowDots: false), identities.insert(app.id).inserted,
                app.actions.allSatisfy({ $0.path.domain == app.id })
            else { throw ActionCapabilityError.invalidNode(app.id) }
            let actions: [ActionDeclaration] = app.actions.compactMap { source in
                guard let declaration = assembly.functions.find(source.path)?.declaration else { return nil }
                if case nil = declaration.route {
                    return declaration.routed(.scheduled)
                }
                return declaration
            }
            installedDeclarations.append(contentsOf: actions)
            var docs: [String: [String: String]] = [:]
            var descriptions: [String: [String: String]] = [:]
            for node in [app.nodeDefinition] + app.childDefinitions {
                guard node.path == app.id || node.path.hasPrefix(app.id + "."),
                    docs[node.path] == nil, node.summaries["en"] != nil
                else { throw ActionCapabilityError.invalidNode(node.path) }
                docs[node.path] = node.summaries
                descriptions[node.path] = node.descriptions
            }
            let states = statesByApp[app.id] ?? []
            for address in actions.map(\.path) + states.map(\.declaration.path) {
                let owner = address.module.isEmpty ? app.id : app.id + "." + address.module
                guard docs[owner] != nil else { throw ActionCapabilityError.invalidNode(owner) }
            }
            let modules = try ActionCapabilityNode.modules(
                for: app.id, actions: actions, states: states,
                localizedSummaries: docs, descriptions: descriptions, instructions: CompiledAppIndex.instructions)
            guard !modules.isEmpty else { return nil }
            return try ActionCapabilityNode(
                path: app.id, summary: app.summary, localizedSummaries: app.nodeDefinition.summaries,
                descriptions: app.nodeDefinition.descriptions,
                instructions: CompiledAppIndex.instructions[app.id] ?? [:], children: modules,
                requiredChildren: app.requiredModules)
        }
        guard SystemActions.nodeDefinition.summaries["en"] != nil else {
            throw ActionCapabilityError.invalidNode("System")
        }
        let scheduled = SystemActionApp.commands.compactMap { assembly.functions.find($0.path)?.declaration }
        let rootActions = (SystemActionApp.sessionCommands + scheduled).sorted {
            $0.path.description < $1.path.description
        }
        let sessionState = SystemActionApp.sessionState
        let rootStates = SystemActions().nodeStates.filter { $0.declaration.path != sessionState.declaration.path }
        return try ActionCapabilityNode(
            path: "", summary: SystemActionApp.summary, localizedSummaries: SystemActions.nodeDefinition.summaries,
            descriptions: SystemActions.nodeDefinition.descriptions,
            actions: rootActions, states: rootStates,
            instructions: CompiledAppIndex.instructions[""] ?? [:], children: children,
            requiredChildren: requiredApps, sessionState: sessionState,
            actionTranslations: try ActionLocalization.translations(for: installedDeclarations + rootActions))
    }

}
