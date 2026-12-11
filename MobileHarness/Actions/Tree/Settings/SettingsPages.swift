#if os(iOS)
    import Observation
    import SwiftUI
    import UI

    @MainActor public protocol SettingsPageProviding: AnyObject {
        var navigation: NavigationState { get }
        var notices: HomeNoticeState { get }
        var bluetoothState: BluetoothSettingsState { get }
        var bluetoothControls: any BluetoothControlling { get }
        var settings: SettingsState { get }
        var settingsControls: any SettingsControlling { get }
        var modelResources: ModelResourcesState { get }
        var modelResourceControls: any ModelResourcesControlling { get }
        var audioDetectionState: AudioDetectionState? { get }
        var audioDetectionRequests: UIRequests<AudioDetectionInput, Void>? { get }
        func settingsDidSave()
    }

    /// The host installs these manual pages before runtime startup so users can repair configuration.
    @MainActor @Observable public final class SettingsPages {
        var providers: [CloudSettingsDraft]?
        var showsWelcome = false
        var opensModelsAfterWelcome = false
        var welcomeRestoreError: String?
        private var restoringWelcome = false

        public func prepareWelcome(using host: any SettingsPageProviding) async {
            guard !restoringWelcome else { return }
            restoringWelcome = true
            defer { restoringWelcome = false }
            do {
                try await host.settingsControls.restore()
                try Task.checkCancellation()
                welcomeRestoreError = nil
                showsWelcome = host.settingsControls.needsWelcome
            } catch is CancellationError {
            } catch { welcomeRestoreError = error.localizedDescription }
        }

        public func startupOverlay(using host: any SettingsPageProviding) -> AnyView {
            AnyView(SettingsWelcomeOverlay(assembly: host, state: self))
        }

        public init() {}
        public func navigationChanged(_ path: [AppDestination]) {
            if !path.contains(.language) { providers = nil }
        }
        public func install(using host: any SettingsPageProviding) throws {
            let routes: [AppDestination] = [
                .settings, .language, .assistantBrain, .writerBrain, .decision, .bluetooth,
                .speech, .recognition, .synthesis, .vision,
            ]
            var added: [AppDestination] = []
            do {
                for route in routes {
                    try host.navigation.registerPage(route) { [weak host] in
                        if let host { SettingsPage(assembly: host, destination: route, draft: self) }
                    }
                    added.append(route)
                }
            } catch {
                for route in added.reversed() { try host.navigation.unregisterPage(route) }
                throw error
            }
        }
    }

    @MainActor private struct SettingsPage: View {
        let assembly: any SettingsPageProviding
        let destination: AppDestination
        @Bindable var draft: SettingsPages
        @Environment(\.settingsLanguagePreference) private var languagePreference
        @ViewBuilder var body: some View {
            switch destination {
            case .settings:
                SettingsMenuView(
                    bluetooth: assembly.bluetoothState, languagePreference: languagePreference,
                    pages: assembly.navigation.settingsPages
                ) { page in
                    assembly.navigation.show(page)
                }
            case .language:
                LanguageModelSettingsView(
                    settings: assembly.settings, settingsControls: assembly.settingsControls,
                    modelResources: assembly.modelResources, modelResourceControls: assembly.modelResourceControls,
                    notices: assembly.notices, providerDraft: $draft.providers, save: saveSettings,
                    navigate: { brain in
                        switch brain {
                        case .assistant: assembly.navigation.show(.assistantBrain)
                        case .writer: assembly.navigation.show(.writerBrain)
                        case .decision: assembly.navigation.show(.decision)
                        }
                    })
            case .assistantBrain, .writerBrain, .decision:
                if let brain = destination.agentBrain {
                    AgentBrainSettingsView(
                        brain: brain, settings: assembly.settings, controls: assembly.settingsControls,
                        resources: assembly.modelResources, resourceControls: assembly.modelResourceControls,
                        save: saveSettings)
                }
            case .bluetooth: BluetoothSettingsView(state: assembly.bluetoothState, controls: assembly.bluetoothControls)
            case .speech, .recognition, .synthesis, .vision:
                ModelResourcesView(
                    state: assembly.modelResources, controls: assembly.modelResourceControls,
                    group: destination == .vision ? .vision : .recognition,
                    audioDetection: destination == .vision ? nil : assembly.audioDetectionState,
                    audioDetectionRequests: destination == .vision ? nil : assembly.audioDetectionRequests)
            default:
                EmptyView()
            }
        }
        private func saveSettings(_ change: BrainSettingsChange) async -> Bool {
            let applied = await assembly.settingsControls.save(change)
            if applied { assembly.settingsDidSave() }
            return applied
        }

    }
#endif
