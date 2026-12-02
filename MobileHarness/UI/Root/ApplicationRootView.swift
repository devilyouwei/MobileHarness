#if os(iOS)
    import Foundation
    import SwiftUI
    import UIKit

    @MainActor
    public struct ApplicationRootView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        private let assembly: any ApplicationRootProviding
        private let languagePreference: Binding<AppLanguagePreference>?
        public init(services: any ApplicationRootProviding, languagePreference: Binding<AppLanguagePreference>? = nil) {
            assembly = services
            self.languagePreference = languagePreference
        }
        private var container: (any ApplicationSessionProviding)? { assembly.session }
        @Environment(\.scenePhase) private var scenePhase
        @State private var startupError: String?
        @State private var startupStatus = "Preparing…"
        @State private var showsWelcome = false
        @State private var opensModelsAfterWelcome = false
        @State private var welcomeRestoreError: String?
        @State private var restoringWelcome = false
        @State private var brainProviderDraft: [CloudSettingsDraft]?
        public var body: some View {
            Group {
                PersistentHomeNavigation(
                    path: Binding(get: { assembly.navigation.path }, set: { assembly.navigation.path = $0 })
                ) {
                    Group {
                        if isDiagnostic {
                            startupContent
                        } else {
                            CameraConversationSurface(
                                camera: assembly.cameraState, controls: assembly.cameraControls,
                                blocksNewActions: container == nil || assembly.startupIssue != nil,
                                openSettings: {
                                    assembly.navigate(.settings)
                                }
                            ) {
                                startupContent
                            }
                            .overlay {
                                if let session = container, session.conversation.showsModelRetry {
                                    HomeModelPreparationRetry(retry: assembly.retryHomePreparation)
                                }
                            }
                        }
                    }
                    .background {
                        LinearGradient(
                            colors: [Color(red: 0.08, green: 0.20, blue: 0.32), .black],
                            startPoint: .top, endPoint: .bottom
                        )
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .navigationContext(.home, content: .ready)
                    .overlay { windowOverlay }
                } destination: { destination in
                    destinationView(destination)
                        .navigationContext(destination.contextPage)
                        .id(assembly.navigation.generation)
                }
                .background {
                    if scenePhase == .active, let notice = assembly.notices.visibleNotice {
                        RootToastHost(text: appCopy.text(notice.text), tone: notice.tone)
                            .allowsHitTesting(false)
                    }
                }
                .environment(\.navigationContext, assembly.navigation)
                .background { PresentationWindowAnchor(navigation: assembly.navigation).allowsHitTesting(false) }
                .onChange(of: assembly.navigation.path, initial: true) { _, path in
                    if !path.contains(.language) { brainProviderDraft = nil }
                    assembly.cameraState.windows = assembly.windows
                    if !path.isEmpty { assembly.album.browser.suspend() }
                    assembly.cameraState.faceVisible = path.isEmpty
                    assembly.navigationChanged()
                }
                .onChange(of: container?.conversation.hasActiveInteraction) { _, _ in
                    assembly.interactionActivityChanged()
                }
                .background { IslandHost(state: assembly.island).allowsHitTesting(false) }
                .statusBarHidden(assembly.island.replacesSystemStatusBar)
                .onChange(of: assembly.cameraState.photoAspect) { _, aspect in
                    if let item = assembly.windows.windows.first(where: { $0.content == WindowContent.camera.rawValue })
                    {
                        assembly.windows.resizeContent(item.id, sizing: .image(aspect: aspect, controlsHeight: 0))
                    }
                }
                .onChange(of: assembly.cameraState.perceptionEnabled) { _, _ in
                    assembly.modelRequirementsChanged()
                }
                .onChange(of: keepsHomeScreenAwake, initial: true) { _, keepsAwake in
                    UIApplication.shared.isIdleTimerDisabled = keepsAwake
                }
                .sheet(
                    isPresented: $showsWelcome,
                    onDismiss: {
                        if opensModelsAfterWelcome {
                            opensModelsAfterWelcome = false
                            assembly.navigate(.language)
                        }
                    }
                ) {
                    WelcomeProviderView(
                        settings: assembly.settings,
                        save: { url, key in
                            let saved = await assembly.settingsControls.saveWelcomeProvider(url: url, key: key)
                            if saved {
                                opensModelsAfterWelcome = true
                                showsWelcome = false
                            }
                            return saved
                        }, skip: { showsWelcome = false })
                }
                .alert(
                    appCopy.text("Could not load model settings"),
                    isPresented: Binding(
                        get: { welcomeRestoreError != nil },
                        set: { if !$0 { welcomeRestoreError = nil } }
                    )
                ) {
                    Button(appCopy.text("Retry")) { Task { await prepareWelcome() } }
                    Button(appCopy.text("Later"), role: .cancel) {}
                } message: {
                    Text(welcomeRestoreError ?? appCopy.text("Try again later"))
                }
                .task {
                    await prepare()
                }
            }
        }

        private var windowOverlay: some View {
            WindowHost(
                state: assembly.windows, topBoundary: assembly.island.localFrame.map { Double($0.maxY) }
            ) { item in
                if item.content == WindowContent.camera.rawValue {
                    AnyView(
                        CameraWindowContent(
                            camera: assembly.cameraState, controls: assembly.cameraControls,
                            rendersPreview: !assembly.windows.isCovered(item.id)
                        ) { assembly.cameraPreview() })
                } else if item.content == WindowContent.album.rawValue {
                    AnyView(AlbumWindowView(album: assembly.album).environment(\.locale, appCopyLocale))
                } else if item.content == WindowContent.artifact.rawValue || item.content == WindowContent.web.rawValue
                {
                    AnyView(
                        Group {
                            if let page = assembly.web.sessions[item.id] {
                                WebPageView(page: page, subtitle: item.subtitle)
                            } else {
                                ProgressView()
                            }
                        })
                } else {
                    AnyView(Text(appCopy.text("Window content unavailable")).foregroundStyle(.white))
                }
            }
            .ignoresSafeArea(.container)
        }

        @ViewBuilder private func destinationView(_ destination: AppDestination) -> some View {
            switch destination {
            case .settings:
                SettingsView(bluetooth: assembly.bluetoothState, languagePreference: languagePreference) { page in
                    assembly.navigate(page)
                }
            case .language:
                LanguageModelSettingsView(
                    settings: assembly.settings, settingsControls: assembly.settingsControls,
                    modelResources: assembly.modelResources, modelResourceControls: assembly.modelResourceControls,
                    notices: assembly.notices, providerDraft: $brainProviderDraft, save: saveSettings,
                    navigate: { brain in
                        switch brain {
                        case .assistant: assembly.navigate(.assistantBrain)
                        case .writer: assembly.navigate(.writerBrain)
                        case .decision: assembly.navigate(.decision)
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
            case .album: AlbumView(album: assembly.album)
            case .assistantHistory, .writerHistory:
                let id = destination == .assistantHistory ? "assistant" : "writer"
                Group {
                    if let record = assembly.recordDestinations.first(where: { $0.id == id }) {
                        record.makeView().environment(\.recordContextID, id).navigationContext(
                            .agentRecords, itemID: id)
                    } else {
                        Text(appCopy.text("Records are temporarily unavailable"))
                    }
                }
            case .speech, .recognition, .synthesis, .vision:
                ModelResourcesView(
                    state: assembly.modelResources, controls: assembly.modelResourceControls,
                    group: destination == .vision ? .vision : .recognition,
                    audioDetection: destination == .vision ? nil : container?.audioDetectionState,
                    audioDetectionRequests: destination == .vision ? nil : container?.audioDetectionRequests)
            }
        }
        private func saveSettings(_ change: BrainSettingsChange) async -> Bool {
            let applied = await assembly.settingsControls.save(change)
            if applied, container == nil { assembly.retry() }
            return applied
        }

        private var keepsHomeScreenAwake: Bool {
            scenePhase == .active && !isDiagnostic
        }

        private var isDiagnostic: Bool {
            let arguments = ProcessInfo.processInfo.arguments
            #if DEBUG
                if arguments.contains("-gemma4-validation") { return true }
            #endif
            return arguments.contains("-moss-benchmark")
        }

        private var startupContent: some View {
            Group {
                if let issue = assembly.startupIssue {
                    ConversationStartupView(status: startupStatus, error: issue) { assembly.retry() }
                } else if let container {
                    content(container)
                } else {
                    ConversationStartupView(status: startupStatus, error: startupError) {
                        assembly.retry()
                    }
                }
            }
        }

        private func prepare() async {
            guard startupError == nil else { return }
            do {
                if container == nil { try await assembly.prepare { startupStatus = $0 } }
                await prepareWelcome()
            } catch is CancellationError {
                // A disappearing scene must not publish a partially prepared container.
            } catch { startupError = String(describing: error) }
        }
        private func prepareWelcome() async {
            guard !isDiagnostic, !restoringWelcome, assembly.startupIssue == nil else { return }
            restoringWelcome = true
            defer { restoringWelcome = false }
            do {
                try await assembly.settingsControls.restore()
                try Task.checkCancellation()
                welcomeRestoreError = nil
                showsWelcome = assembly.settingsControls.needsWelcome
            } catch is CancellationError {
            } catch { welcomeRestoreError = error.localizedDescription }
        }
        @ViewBuilder
        private func content(_ container: any ApplicationSessionProviding) -> some View {
            #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-gemma4-validation") {
                    container.chatValidationContent()
                } else {
                    standardContent(container)
                }
            #else
                standardContent(container)
            #endif
        }
        @ViewBuilder
        private func standardContent(_ container: any ApplicationSessionProviding) -> some View {
            if ProcessInfo.processInfo.arguments.contains("-moss-benchmark") {
                container.speechValidationContent()
            } else {
                ConversationView(
                    state: container.conversation,
                    listeningRequests: container.listeningRequests
                )
                .overlay(alignment: .bottom) {
                    RuntimeLogView(state: assembly.runtimeLog)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                }
            }
        }

    }

    @MainActor private struct PresentationWindowAnchor: UIViewRepresentable {
        let navigation: NavigationState
        func makeUIView(context: Context) -> Anchor { Anchor() }
        func updateUIView(_ view: Anchor, context: Context) {
            view.navigation = navigation
            view.bindWindow()
        }
        final class Anchor: UIView {
            weak var navigation: NavigationState?
            private weak var attached: UIWindow?
            override func didMoveToWindow() {
                super.didMoveToWindow()
                bindWindow()
            }
            func bindWindow() {
                if let window {
                    attached = window
                    navigation?.captureWindow = window
                } else if navigation?.captureWindow === attached {
                    navigation?.captureWindow = nil
                }
            }
        }
    }

#endif
