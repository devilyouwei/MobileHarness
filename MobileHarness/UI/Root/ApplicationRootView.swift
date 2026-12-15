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
                                    assembly.navigation.show(.settings)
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
                    assembly.navigation.registeredPage(destination)
                        .navigationContext(destination.contextPage, itemID: destination.contributedID)
                        .id(assembly.navigation.generation)
                }
                .background {
                    if scenePhase == .active, let notice = assembly.notices.visibleNotice {
                        RootToastHost(text: appCopy.text(notice.text), tone: notice.tone)
                            .allowsHitTesting(false)
                    }
                }
                .environment(\.settingsLanguagePreference, languagePreference)
                .environment(\.navigationContext, assembly.navigation)
                .onChange(of: assembly.navigation.path, initial: true) { _, path in
                    assembly.cameraState.windows = assembly.windows
                    assembly.cameraState.faceVisible = path.isEmpty
                    assembly.navigationChanged()
                }
                .onChange(of: container?.conversation.hasActiveInteraction) { _, _ in
                    assembly.interactionActivityChanged()
                }
                .background { IslandHost(state: assembly.island).allowsHitTesting(false) }
                .statusBarHidden(assembly.island.replacesSystemStatusBar)
                .onChange(of: assembly.cameraState.perceptionEnabled) { _, _ in
                    assembly.modelRequirementsChanged()
                }
                .onChange(of: keepsHomeScreenAwake, initial: true) { _, keepsAwake in
                    UIApplication.shared.isIdleTimerDisabled = keepsAwake
                }
                .background { assembly.startupOverlay() }
                .task {
                    await prepare()
                }
            }
        }

        private var windowOverlay: some View {
            WindowHost(
                state: assembly.windows, topBoundary: assembly.island.localFrame.map { Double($0.maxY) }
            ) { item in
                if let contributed = assembly.windows.contributedView(item) {
                    AnyView(contributed.environment(\.locale, appCopyLocale))
                } else {
                    AnyView(Text(appCopy.text("Window content unavailable")).foregroundStyle(.white))
                }
            }
            .ignoresSafeArea(.container)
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
                if !isDiagnostic, assembly.startupIssue == nil { await assembly.prepareStartupOverlay() }
            } catch is CancellationError {
                // A disappearing scene must not publish a partially prepared container.
            } catch { startupError = String(describing: error) }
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
                .overlay(alignment: container.conversation.isVoiceActive ? .bottomTrailing : .bottom) {
                    RuntimeLogView(state: assembly.runtimeLog)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                }
            }
        }

    }

#endif
